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
/// A tile reaches its view through a `RasterTileHome`, so a cel's next version takes over every cell it kept by moving
/// that one home (`RasterTileHome.move`), and a tile it replaced is copied into the store before the home moves
/// (`materialize`) — work in proportion to the damage, never to the canvas.
nonisolated final class RasterTile {
    let column: Int
    let row: Int
    let width: Int
    let height: Int

    private enum Home {
        case view(RasterTileHome)
        case stored(TileKey, TileStore)
    }

    /// Homes move between views and into the store, and views between pictures, under one lock: a pointer swap, never
    /// held across a copy, the store or the budget.
    fileprivate static let homes = NSLock()
    private var home: Home

    /// **Tiles moved into another view one at a time** since launch (`rehome`) — what a cel does once when it takes over
    /// a grid it did not settle itself, and never when it lands an edit (its home moves instead).
    static var movedOneByOne: Int { homes.lock(); defer { homes.unlock() }; return moves }
    private static var moves = 0

    private init(column: Int, row: Int, width: Int, height: Int, home: Home) {
        self.column = column; self.row = row; self.width = width; self.height = height; self.home = home
    }

    /// Cell `column`, `row` of the picture `view` reads, whose bytes are its pixels.
    static func viewing(_ view: RasterTileHome, column: Int, row: Int) -> RasterTile {
        let rect = RasterTileGrid.cellRect(column: column, row: row, width: view.width, height: view.height)
        return RasterTile(column: column, row: row, width: rect.width, height: rect.height, home: .view(view))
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
        if case .view(let held) = home { return held.lease === lease }
        return false
    }

    /// **The same pixels in another view** — `view`, whose picture holds this cell unchanged. A stored tile stays
    /// stored (its file or resident copy is already its own).
    func rehome(to view: RasterTileHome) {
        Self.homes.lock(); defer { Self.homes.unlock() }
        guard case .view(let held) = home, held !== view else { return }
        home = .view(view)
        Self.moves += 1
    }

    /// **Keeps reading the picture it reads now, whatever its view does next** — `held`, a home of that picture alone
    /// (`RasterTileHome.holding`), which never moves — so its view can move to a newer picture before this tile is
    /// stored (`storeIfViewed`, off the lift). A stored tile stays stored.
    func keep(_ held: RasterTileHome) {
        Self.homes.lock(); defer { Self.homes.unlock() }
        if case .view = home { home = .view(held) }
    }

    /// Stores this tile (`materialize`) if it is still in a view; a stored tile is left as it is.
    func storeIfViewed() {
        if case .picture = pixels { materialize() }
    }

    /// Where this tile's pixels are now: the picture its view reads, or the store.
    private enum Pixels {
        case picture(RasterPixelBuffer.ReadLease)
        case stored(TileKey, TileStore)
    }
    private var pixels: Pixels {
        Self.homes.lock(); defer { Self.homes.unlock() }
        switch home {
        case .view(let view): return .picture(view.lease)
        case .stored(let key, let store): return .stored(key, store)
        }
    }

    /// **Into the store** (the view's residency's): the pixels copied out of the view they borrow, so that view can
    /// be let go. `nextUse` is what the budget is told — `.unlikely` asks it to write the tile out (R3). A stored
    /// tile is only restated.
    func materialize(nextUse: MemoryBudget.NextUse = .soon(rank: 0)) {
        switch pixels {
        case .stored(let key, let held):
            held.setNextUse(nextUse, for: key)
        case .picture(let lease):
            let store = lease.residency.tileStore
            // Every byte is written by the copy: no fill first.
            let bytes = [UInt8](unsafeUninitializedCapacity: byteCount) { buffer, count in
                copyFromView(lease, into: buffer.baseAddress!, rowBytes: width * Tile.bytesPerPixel)
                count = byteCount
            }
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
        switch pixels {
        case .picture(let lease):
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

/// **The picture a set of view tiles reads** — one indirection between a tile and its view, so that moving every tile
/// of a version into the next version's picture is one swap (`move`), never a pass over the grid (VIEWPORT_RENDER
/// §2.4: a landing's work follows its damage, not the canvas).
///
/// **Only its owner moves it, and only over its own tiles**: a cel (`RasterLayerTexture`) owns one home, and every tile
/// homed in it is a cell of that cel's settled grid, so a move changes the picture of no tile anyone else holds at a
/// cell that differs. A version's own grid (`RasterSource.tileGrid`, a fill's `sharingCells`) and a tile adopted into a
/// version get a home of that version's picture, which never moves.
nonisolated final class RasterTileHome {
    fileprivate var lease: RasterPixelBuffer.ReadLease
    let width: Int
    let height: Int

    /// A home reading `lease` (native RGBA8).
    init(_ lease: RasterPixelBuffer.ReadLease) {
        self.lease = lease
        width = lease.descriptor.width; height = lease.descriptor.height
    }

    /// A home reading what this one reads now, which never moves (`RasterTile.keep`).
    func holding() -> RasterTileHome {
        RasterTile.homes.lock(); defer { RasterTile.homes.unlock() }
        return RasterTileHome(lease)
    }

    /// Whether this home reads `lease` now.
    func reads(_ lease: RasterPixelBuffer.ReadLease) -> Bool {
        RasterTile.homes.lock(); defer { RasterTile.homes.unlock() }
        return self.lease === lease
    }

    /// **Every tile homed here reads `lease` from now on** — the same size, holding every one of their cells unchanged:
    /// the caller has stored (`RasterTile.materialize`) each tile whose cell `lease` holds differently.
    func move(to lease: RasterPixelBuffer.ReadLease) {
        precondition(lease.descriptor.width == width && lease.descriptor.height == height, "a home moves to a picture of its size")
        RasterTile.homes.lock(); defer { RasterTile.homes.unlock() }
        self.lease = lease
    }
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

    /// Every cell of the picture `view` reads, each a tile homed in it.
    static func homed(in view: RasterTileHome) -> RasterTileGrid {
        var grid = RasterTileGrid(width: view.width, height: view.height)
        for index in grid.cells.indices {
            grid.cells[index] = .viewing(view, column: index % grid.columns, row: index / grid.columns)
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
