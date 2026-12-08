import CoreGraphics
import Foundation

/// **One 256² cell of a raster version** — VIEWPORT_RENDER.md §2.4, step V5. Immutable pixels, shared by every
/// version that shows them: a new version of a cel keeps the tiles of the cells it did not touch, so two versions
/// differ by exactly the tiles an edit replaced, and an undo step keeps those tiles and nothing else (TODO 6).
///
/// A tile's pixels have one **home**:
/// - **a view** — its cell of an immutable native RGBA8 buffer (a `RasterSource`'s lease, the version's resident
///   picture). No bytes of its own: the resident picture *is* its pixels, so a cel costs one picture, not two.
/// - **the store** — the residency's `TileStore`, as an `.irreplaceable` tile (the artist's pixels: written before
///   they leave memory, never dropped). Empty and single-colour tiles are directory entries there and cost nothing.
///
/// **The invariant that makes a view safe to let go**: a tile homed in a view belongs to that view's version's grid.
/// A version made from another hands it the cells it kept (`rehome`), and a tile it replaced is copied into the
/// store before the old view can go (`materialize`) — work in proportion to the damage, never to the canvas.
nonisolated final class RasterTile {
    let column: Int
    let row: Int
    let width: Int
    let height: Int

    private enum Home {
        case view(RasterPixelBuffer.ReadLease)
        case stored(TileKey, TileStore)
    }

    /// Homes move between views and into the store under one lock: a pointer swap, never held across a copy,
    /// the store or the budget.
    private static let homes = NSLock()
    private var home: Home

    private init(column: Int, row: Int, width: Int, height: Int, home: Home) {
        self.column = column; self.row = row; self.width = width; self.height = height; self.home = home
    }

    /// Cell `column`, `row` of `lease`, whose bytes are its pixels. The lease must be native RGBA8.
    static func viewing(_ lease: RasterPixelBuffer.ReadLease, column: Int, row: Int) -> RasterTile {
        let rect = RasterTileGrid.cellRect(column: column, row: row, width: lease.descriptor.width,
                                           height: lease.descriptor.height)
        return RasterTile(column: column, row: row, width: rect.width, height: rect.height, home: .view(lease))
    }

    deinit {
        if case .stored(let key, let store) = home { store.remove(key) }
    }

    var byteCount: Int { width * height * Tile.bytesPerPixel }

    /// Whether the store holds this tile (rather than a view).
    var isStored: Bool {
        Self.homes.lock(); defer { Self.homes.unlock() }
        if case .stored = home { return true }
        return false
    }

    /// Whether this tile's pixels are `lease`'s.
    func isHomed(in lease: RasterPixelBuffer.ReadLease) -> Bool {
        Self.homes.lock(); defer { Self.homes.unlock() }
        if case .view(let held) = home { return held === lease }
        return false
    }

    /// **The same pixels in another view** — `lease`, a newer version's picture that holds this cell unchanged.
    /// A stored tile stays stored (its file or resident copy is already its own).
    func rehome(to lease: RasterPixelBuffer.ReadLease) {
        Self.homes.lock(); defer { Self.homes.unlock() }
        if case .view = home { home = .view(lease) }
    }

    /// **Into the store** (the view's residency's): the pixels copied out of the view they borrow, so that view can
    /// be let go. `nextUse` is what the budget is told — `.unlikely` asks it to write the tile out (R3). A stored
    /// tile is only restated.
    func materialize(nextUse: MemoryBudget.NextUse = .soon(rank: 0)) {
        Self.homes.lock()
        let current = home
        Self.homes.unlock()
        switch current {
        case .stored(let key, let held):
            held.setNextUse(nextUse, for: key)
        case .view(let lease):
            let store = lease.residency.tileStore
            var bytes = [UInt8](repeating: 0, count: byteCount)
            bytes.withUnsafeMutableBytes { copyFromView(lease, into: $0.baseAddress!, rowBytes: width * Tile.bytesPerPixel) }
            guard let tile = Tile(width: width, height: height, bytes: bytes) else { return }
            let key = Self.newKey(column: column, row: row)
            store.put(tile, for: key, origin: .irreplaceable, nextUse: nextUse)
            Self.homes.lock()
            let won: Bool
            if case .view = home { home = .stored(key, store); won = true } else { won = false }
            Self.homes.unlock()
            if !won { store.remove(key) }
        }
    }

    /// **Writes this tile's pixels into `destination`**, whose rows are `rowBytes` apart and whose first byte is
    /// this tile's top-left. False when the store has lost the tile (a damaged file) — never read as empty.
    func copyPixels(into destination: UnsafeMutableRawPointer, rowBytes: Int) -> Bool {
        Self.homes.lock()
        let current = home
        Self.homes.unlock()
        switch current {
        case .view(let lease):
            copyFromView(lease, into: destination, rowBytes: rowBytes)
            return true
        case .stored(let key, let store):
            guard let content = store.tile(for: key, nextUse: .now) else { return false }
            let tileRow = width * Tile.bytesPerPixel
            switch content {
            case .empty:
                for y in 0..<height { (destination + y * rowBytes).initializeMemory(as: UInt8.self, repeating: 0, count: tileRow) }
            case .solid(let pixel):
                var colour = pixel.littleEndian
                for y in 0..<height {
                    let line = destination + y * rowBytes
                    for x in 0..<width { (line + x * Tile.bytesPerPixel).copyMemory(from: &colour, byteCount: Tile.bytesPerPixel) }
                }
            case .pixels(let tile):
                tile.bytes.withUnsafeBytes { raw in
                    for y in 0..<height {
                        (destination + y * rowBytes).copyMemory(from: raw.baseAddress! + y * tileRow, byteCount: tileRow)
                    }
                }
            }
            return true
        }
    }

    private func copyFromView(_ lease: RasterPixelBuffer.ReadLease, into destination: UnsafeMutableRawPointer, rowBytes: Int) {
        let sourceRow = lease.descriptor.bytesPerRow, tileRow = width * Tile.bytesPerPixel
        let origin = row * Tile.side * sourceRow + column * Tile.side * Tile.bytesPerPixel
        lease.withBytes { raw in
            for y in 0..<height {
                (destination + y * rowBytes).copyMemory(from: raw.baseAddress! + origin + y * sourceRow, byteCount: tileRow)
            }
        }
    }

    /// A raster tile's content key: a serial of its own (a tile is immutable, so one serial names its pixels for life)
    /// and its cell. Never its size — the §3.8 trap.
    private static let serials = NSLock()
    private static var nextSerial = 0
    private static func newKey(column: Int, row: Int) -> TileKey {
        serials.lock(); nextSerial += 1; let serial = nextSerial; serials.unlock()
        return TileKey(content: TileContentID { $0.tag(Self.contentTag); $0.int(serial) }, level: 0, column: column, row: row)
    }
    /// The first byte of a raster tile's content id, so it can never equal another producer's.
    static let contentTag: UInt8 = 0x52
}

/// An undo step keeps the tiles an edit replaced and the tiles it wrote: written out past the newest steps
/// (`UndoHistory.restatePictures`) and read back by the store when an Undo reaches them.
extension RasterTile: UndoSpillable {
    var spillableBytes: Int { byteCount }
    func spill() -> Bool {
        materialize(nextUse: .unlikely)
        return true
    }
}

/// **A raster version's cells** — `columns × rows` 256² cells over a `width × height` picture, edge cells holding
/// only the picture's own pixels (as `TilePyramid` cuts level 0). A nil cell is blank (every pixel zero).
nonisolated struct RasterTileGrid {
    let width: Int
    let height: Int
    let columns: Int
    let rows: Int
    private(set) var cells: [RasterTile?]

    /// A grid with every cell blank.
    init(width: Int, height: Int) {
        self.width = width; self.height = height
        columns = (width + Tile.side - 1) / Tile.side
        rows = (height + Tile.side - 1) / Tile.side
        cells = Array(repeating: nil, count: columns * rows)
    }

    /// Every cell of `lease` (native RGBA8), each a tile homed in it.
    static func homed(in lease: RasterPixelBuffer.ReadLease) -> RasterTileGrid {
        var grid = RasterTileGrid(width: lease.descriptor.width, height: lease.descriptor.height)
        for index in grid.cells.indices {
            grid.cells[index] = .viewing(lease, column: index % grid.columns, row: index / grid.columns)
        }
        return grid
    }

    /// The pixels cell (`column`, `row`) covers in a `width × height` picture.
    static func cellRect(column: Int, row: Int, width: Int, height: Int) -> PixelRect {
        let x = column * Tile.side, y = row * Tile.side
        return PixelRect(x: x, y: y, width: min(Tile.side, width - x), height: min(Tile.side, height - y))
    }

    func rect(ofCell index: Int) -> PixelRect {
        Self.cellRect(column: index % columns, row: index / columns, width: width, height: height)
    }

    /// `rect(ofCell:)` as a rectangle in the picture's pixel space (top-down).
    func bounds(ofCell index: Int) -> CGRect {
        let rect = rect(ofCell: index)
        return CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }

    /// The cells `rect` (pixels, top-down) touches, in row order — none when it misses the picture.
    func cells(touching rect: CGRect) -> [Int] {
        let clipped = rect.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return [] }
        let minColumn = Int(clipped.minX.rounded(.down)) / Tile.side
        let maxColumn = (Int(clipped.maxX.rounded(.up)) - 1) / Tile.side
        let minRow = Int(clipped.minY.rounded(.down)) / Tile.side
        let maxRow = (Int(clipped.maxY.rounded(.up)) - 1) / Tile.side
        return (minRow...maxRow).flatMap { row in (minColumn...maxColumn).map { row * columns + $0 } }
    }

    subscript(index: Int) -> RasterTile? { cells[index] }

    /// This grid with `indices` holding `tiles` instead.
    func replacing(_ indices: [Int], with tiles: [RasterTile?]) -> RasterTileGrid {
        precondition(indices.count == tiles.count)
        var grid = self
        for (index, tile) in zip(indices, tiles) { grid.cells[index] = tile }
        return grid
    }

    /// The tiles this grid holds (no blanks), each once.
    var tiles: [RasterTile] {
        var seen = Set<ObjectIdentifier>()
        return cells.compactMap { $0 }.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    /// **Writes every cell into `destination`** (`width × height`, native RGBA8, rows `rowBytes` apart): blank
    /// cells are skipped when `skippingBlank` (a zeroed buffer), else zeroed; `only`, when given, limits it to
    /// those cells. False when a tile could not be read.
    func write(into destination: UnsafeMutableRawPointer, rowBytes: Int, only: [Int]? = nil, skippingBlank: Bool) -> Bool {
        for index in only ?? Array(cells.indices) {
            let rect = rect(ofCell: index)
            let first = destination + rect.y * rowBytes + rect.x * Tile.bytesPerPixel
            if let tile = cells[index] {
                guard tile.copyPixels(into: first, rowBytes: rowBytes) else { return false }
            } else if !skippingBlank {
                for y in 0..<rect.height {
                    (first + y * rowBytes).initializeMemory(as: UInt8.self, repeating: 0, count: rect.width * Tile.bytesPerPixel)
                }
            }
        }
        return true
    }
}

/// **What one raster edit changed, tile by tile** — the cells it touched, the tiles there before and after. This
/// is a raster stroke's whole undo step: Undo writes `before` back, Redo `after`, each a blit of those cells into
/// a copy-on-write copy of the picture (`RasterLayerTexture.version(replacing:with:)`), never a canvas-sized draw.
nonisolated struct RasterTileEdit {
    let cells: [Int]
    let before: [RasterTile?]
    let after: [RasterTile?]

    /// The tiles the step keeps, each once.
    var kept: [RasterTile] {
        var seen = Set<ObjectIdentifier>()
        return (before + after).compactMap { $0 }.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }
}

/// **What an undo step's raster versions keep, priced in tiles** — the tiles one side holds and the other does not.
/// Versions that share cells (a fill that left most of the cel as it was, a Move's hole and piece) cost only the
/// cells they differ in (TODO 6: a step is priced by its damage, not by two canvases).
enum RasterUndoCost {
    typealias Sources = [UUID: RasterSource]
    static func sources(rasters: [RasterLayerTexture] = [], baked: [RasterSource?] = [],
                        elements: [[VectorElement]] = []) -> Sources {
        var result: Sources = [:]
        func include(_ source: RasterSource?) {
            guard let source else { return }
            result[source.residencyID] = source
        }
        // A cel's version is read with its grid, so cells it shares with its own earlier versions are seen as shared.
        for raster in rasters { include(raster.versionWithTiles()) }
        for source in baked { include(source) }
        for list in elements {
            for element in list { if case .image(let image) = element { include(image.source) } }
        }
        return result
    }
    static func sources(in layers: [Layer]) -> Sources {
        let cels = layers.flatMap(\.cels)
        return sources(rasters: cels.map(\.raster), baked: cels.map(\.bakedImage),
                       elements: cels.compactMap { $0.vector?.elements })
    }

    /// **What the step alone keeps alive**: of the versions in `from` or `to` but not both, the tiles no version on
    /// the other side holds — and, for a version with no tiles (a placed picture in a foreign layout), the version.
    /// The `from` side is what the step took off the document, so its versions give up their resident pictures
    /// here: a cell they share with the `to` side moves to that side's picture, the rest goes into the store.
    static func kept(from: Sources, to: Sources) -> [any UndoSpillable] {
        let removed = from.filter { to[$0.key] == nil }.map(\.value)
        let added = to.filter { from[$0.key] == nil }.map(\.value)
        var addedTiles: [ObjectIdentifier: RasterSource] = [:]
        var kept: [any UndoSpillable] = []
        for version in added {
            guard let grid = version.tileGrid else { kept.append(version); continue }
            for tile in grid.tiles { addedTiles[ObjectIdentifier(tile)] = version }
        }
        var removedTiles = Set<ObjectIdentifier>()
        for version in removed {
            // A version sharing no cell with the other side is all damage (a deleted layer): kept whole, and written
            // out tile by tile when the step spills (`RasterSource.spill`). Taking its tiles apart here would copy the
            // whole picture on the press for nothing.
            guard let grid = version.tileGrid, grid.tiles.contains(where: { addedTiles[ObjectIdentifier($0)] != nil }) else {
                kept.append(version); continue
            }
            for tile in grid.tiles where removedTiles.insert(ObjectIdentifier(tile)).inserted {
                if let holder = addedTiles[ObjectIdentifier(tile)] { holder.adopt(tile) } else { kept.append(tile) }
            }
            version.giveUpPicture()
        }
        for version in added {
            guard let grid = version.tileGrid else { continue }
            kept += grid.tiles.filter { tile in
                !removedTiles.contains(ObjectIdentifier(tile)) && addedTiles[ObjectIdentifier(tile)] === version
            } as [any UndoSpillable]
        }
        return kept
    }
}
