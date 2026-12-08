import CoreGraphics
import Foundation

/// **A vector cel's picture as leaf tiles** — VIEWPORT_RENDER.md §2.3, step V3. One `TileStore` for every vector
/// cel in the app: level-0 tiles of a cel revision, in the layer picture's own byte layout (premultiplied BGRA,
/// `LayerPicture`), content-keyed and spilled to disk, so **a cel revision is walked once**: a memo the budget lets
/// go of comes back as a decode (`VectorCanvas`'s assembly), and a strip with no room for the whole picture reads
/// its band's tiles, walking only the tiles nobody has (`VectorCanvas.Frozen.draw`).
///
/// **The content key** is the canvas (`residencyID`), the quality, the suppressed set, the size and the tile's
/// **stamp** — the canvas version at which that tile's pixels last changed. A picture repaired in place moves only
/// the stamps of the tiles its patch covers (`VectorCanvas.LeafStamps`), so the other tiles keep their keys and are
/// not written again; a new picture stamps every tile with its version. A stamp is a version of one canvas, and
/// versions only grow, so a key never names two contents.
///
/// Coarser levels are not stored here: V4 reads levels and derives them from level 0 (`TilePyramid.reduce`, exact).
/// Walking a coarse level at the level is §6 Q3's two-step, which the owner allowed only where side-by-side
/// pictures show no difference — not measured yet, so not built.
nonisolated final class VectorLeafTiles: @unchecked Sendable {

    static let shared: VectorLeafTiles = {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VectorLeafTiles", isDirectory: true)
        // The disk is read, not assumed: the one limit bakes and every spilling store share (TODO 9 (d)).
        return VectorLeafTiles(budget: .shared, files: DirectoryTileFiles(directory: directory),
                               diskLimit: { BakeDiskLimit.sharedLimit(at: directory) ?? 0 }, ledger: .shared)
    }()

    /// The budget's name for a resident leaf tile.
    static let budgetName = "VectorLeafTile"
    /// About what walking one tile again costs — the budget's weight for keeping it resident (INFERRED: a
    /// 5000² layer's 3–4 s walk over its ~400 tiles, MEASURED sim, TODO 190 run7).
    static let walkMs = 10.0

    /// Whether `VectorCanvas.Frozen.draw` reads a 1:1 band through the tiles. Always true in the app; a bench turns it
    /// off to time the whole walk against the tiled one in one process.
    nonisolated(unsafe) static var drawsThroughTiles = true

    let store: TileStore
    private let lock = NSLock()
    private var walked = 0
    private var assembled = 0

    init(budget: MemoryBudget, files: TileFiles, diskLimit: @escaping () -> Int, ledger: DiskLedger? = nil) {
        store = TileStore(budget: budget, files: files, diskLimit: diskLimit, ledger: ledger, name: Self.budgetName)
        // A previous launch's files are never read: a canvas's `residencyID` is new every launch.
        files.removeAll()
    }

    /// **What a tile's pixels are a picture of**, less its stamp.
    struct Revision: Hashable, Sendable {
        let canvas: UUID
        let quality: RenderQuality
        /// Sorted, so one set has one encoding.
        let suppressed: [UUID]
        let width: Int
        let height: Int

        init(canvas: UUID, quality: RenderQuality, suppressed: Set<UUID>, width: Int, height: Int) {
            self.canvas = canvas
            self.quality = quality
            self.suppressed = suppressed.sorted { $0.uuidString < $1.uuidString }
            self.width = width
            self.height = height
        }

        /// The tile grid of this revision's level 0.
        var columns: Int { (width + Tile.side - 1) / Tile.side }
        var rows: Int { (height + Tile.side - 1) / Tile.side }

        /// Level 0's tile at (`column`, `row`), clamped to the picture.
        func rect(column: Int, row: Int) -> PixelRect {
            let x = column * Tile.side, y = row * Tile.side
            return PixelRect(x: x, y: y, width: min(Tile.side, width - x), height: min(Tile.side, height - y))
        }

        /// The level-0 tiles `rect` touches, row by row.
        func tiles(touching rect: PixelRect) -> [(column: Int, row: Int)] {
            let minX = max(0, rect.x), minY = max(0, rect.y)
            let maxX = min(width, rect.x + rect.width), maxY = min(height, rect.y + rect.height)
            guard maxX > minX, maxY > minY else { return [] }
            var touched: [(column: Int, row: Int)] = []
            for row in (minY / Tile.side)...((maxY - 1) / Tile.side) {
                for column in (minX / Tile.side)...((maxX - 1) / Tile.side) { touched.append((column, row)) }
            }
            return touched
        }

        /// **The canonical key** (`BakeKeyEncoder`, no `default:`): a discriminator per field, the stamp last.
        func key(stamp: Int, column: Int, row: Int) -> TileKey {
            let content = TileContentID { encoder in
                encoder.tag(1)   // format of this producer's bytes
                encoder.string(canvas.uuidString)
                switch quality {
                case .full: encoder.tag(0)
                case .preview: encoder.tag(1)
                }
                encoder.array(suppressed) { $0.string($1.uuidString) }
                encoder.int(width)
                encoder.int(height)
                encoder.int(stamp)
            }
            return TileKey(content: content, level: 0, column: column, row: row)
        }
    }

    /// **Which stamp each level-0 tile of one picture carries** — the stamps of a revision whose pixels a layer
    /// picture holds. `all` for every tile not moved since the picture was made; `moved` for the ones a repair
    /// in place rewrote since.
    struct Stamps: Equatable, Sendable {
        let all: Int
        var moved: [Int: Int] = [:]

        func stamp(column: Int, row: Int, columns: Int) -> Int { moved[row * columns + column] ?? all }

        /// The tiles under `rect` (level-0 pixels) now show `version`.
        mutating func move(_ rect: PixelRect, to version: Int, in revision: Revision) {
            for tile in revision.tiles(touching: rect) { moved[tile.row * revision.columns + tile.column] = version }
        }
    }

    // MARK: - Reading

    /// Tile walks and assemblies since launch — what "never walk a cel revision twice" is checked by.
    var tileWalks: Int { lock.lock(); defer { lock.unlock() }; return walked }
    var assemblies: Int { lock.lock(); defer { lock.unlock() }; return assembled }

    /// Whether every tile of `revision` under `stamps` is held (in memory, on disk or as a directory entry).
    func holdsEveryTile(of revision: Revision, stamps: Stamps) -> Bool {
        for row in 0..<revision.rows {
            for column in 0..<revision.columns {
                let stamp = stamps.stamp(column: column, row: row, columns: revision.columns)
                if store.state(of: revision.key(stamp: stamp, column: column, row: row)) == nil { return false }
            }
        }
        return true
    }

    /// Whether the store holds this one tile (resident or on disk).
    func holds(_ revision: Revision, stamp: Int, column: Int, row: Int) -> Bool {
        store.state(of: revision.key(stamp: stamp, column: column, row: row)) != nil
    }

    /// **One tile, from the store or walked** — nil when it is not held and `walk` is nil or refuses. A walked tile
    /// is stored `.unlikely`, which the budget spills to disk (R3), so a second reader decodes it.
    func tile(_ revision: Revision, stamp: Int, column: Int, row: Int, walk: (() -> Tile?)?) -> TileContent? {
        let key = revision.key(stamp: stamp, column: column, row: row)
        var walkedHere = false
        let rebuild = walk.map { make in
            TileRebuild(ms: Self.walkMs) { [weak self] in
                let made = make()
                if made != nil, let self { self.lock.lock(); self.walked += 1; self.lock.unlock(); walkedHere = true }
                return made
            }
        }
        let content = store.tile(for: key, nextUse: .unlikely, rebuild: rebuild)
        if walkedHere { retire(revision, stamp: stamp, column: column, row: row) }
        return content
    }

    /// **Writes a tile cut from a layer picture straight to disk** (R3) — nothing walked it here.
    func write(_ tile: Tile, _ revision: Revision, stamp: Int, column: Int, row: Int) {
        let key = revision.key(stamp: stamp, column: column, row: row)
        guard store.state(of: key) == nil,
              store.putOnDisk(tile, for: key, origin: .rebuildable(ms: Self.walkMs)) else { return }
        lock.lock(); scheduled += 1; lock.unlock()
        retire(revision, stamp: stamp, column: column, row: row)
    }

    // MARK: - One tile a position

    /// The newest stamp held at each tile of each revision — what keeps the store to **one tile a position**: a
    /// stroke's new tile retires the one it replaces, so a long session's strokes do not pile files up against the
    /// disk limit the bakes share.
    private var newest: [Revision: [Int: Int]] = [:]
    private var scheduled = 0

    private var queued = 0
    /// R3 cut jobs queued since launch — one per stamped picture of a shown canvas.
    var cutJobs: Int { lock.lock(); defer { lock.unlock() }; return queued }
    func noteCutQueued() { lock.lock(); queued += 1; lock.unlock() }

    /// Tiles written straight to disk since launch — R3's cuts.
    var writes: Int { lock.lock(); defer { lock.unlock() }; return scheduled }

    /// `stamp` is now held at (`column`, `row`): an older stamp there is removed; a newer one already there makes
    /// this one the stale one (a band of an older revision), removed instead.
    private func retire(_ revision: Revision, stamp: Int, column: Int, row: Int) {
        let index = row * revision.columns + column
        lock.lock()
        let held = newest[revision]?[index]
        if held == nil || held! < stamp { newest[revision, default: [:]][index] = stamp }
        lock.unlock()
        guard let held, held != stamp else { return }
        store.remove(revision.key(stamp: min(held, stamp), column: column, row: row))
    }

    /// Whether any tile of `canvas` is held — what a canvas going away asks before it queues `forget`.
    func holdsTiles(of canvas: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return newest.keys.contains { $0.canvas == canvas }
    }

    /// **A canvas is gone**: its tiles leave memory and disk. Called as R3 work (file deletes).
    func forget(canvas: UUID) {
        lock.lock()
        let gone = newest.filter { $0.key.canvas == canvas }
        for revision in gone.keys { newest.removeValue(forKey: revision) }
        reachTables.removeAll { $0.revision.canvas == canvas }
        lock.unlock()
        for (revision, stamps) in gone {
            for (index, stamp) in stamps {
                store.remove(revision.key(stamp: stamp, column: index % revision.columns, row: index / revision.columns))
            }
        }
    }

    func noteAssembled() { lock.lock(); assembled += 1; lock.unlock() }

    // MARK: - Where a revision's strokes paint

    /// Where one stroke paints and the side of its largest dab — what a tile walk skips and widens by.
    struct Reach: Sendable {
        let bounds: CGRect
        let largestDab: CGFloat
        /// Drawn whole or not at all: a fill, image, text or video, whose pixels depend on how much of it is drawn.
        let whole: Bool
    }

    private var reachTables: [(revision: Revision, version: Int, reach: [UUID: Reach])] = []
    /// How many revisions' tables are kept: the cels of a frame being banded, a handful at once.
    private static let reachTableLimit = 8

    /// **The strokes' reach of `revision` at `version`**, made by `make` the first time a tile of it is walked and
    /// kept for the next — one geometry walk a stroke a revision, not one a band.
    func reaches(_ revision: Revision, version: Int, make: () -> [UUID: Reach]) -> [UUID: Reach] {
        lock.lock()
        if let held = reachTables.first(where: { $0.revision == revision && $0.version == version }) {
            lock.unlock()
            return held.reach
        }
        lock.unlock()
        let made = make()
        lock.lock()
        reachTables.append((revision, version, made))
        if reachTables.count > Self.reachTableLimit { reachTables.removeFirst() }
        lock.unlock()
        return made
    }

    /// Forgets every tile — for tests.
    func removeAll() {
        store.removeAll()
        lock.lock(); walked = 0; assembled = 0; scheduled = 0; queued = 0; reachTables.removeAll(); newest.removeAll(); lock.unlock()
    }
}

extension TileContent {
    /// **Copies this tile's pixels into `rect` of a buffer** of `bytesPerRow` — zero, one colour or the bytes.
    nonisolated func copy(into buffer: UnsafeMutableRawPointer, bytesPerRow: Int, at rect: PixelRect) {
        let rowBytes = rect.width * 4
        switch self {
        case .empty:
            for row in 0..<rect.height { memset(buffer + (rect.y + row) * bytesPerRow + rect.x * 4, 0, rowBytes) }
        case .solid(let pixel):
            var value = UInt32(littleEndian: pixel)
            for row in 0..<rect.height {
                memset_pattern4(buffer + (rect.y + row) * bytesPerRow + rect.x * 4, &value, rowBytes)
            }
        case .pixels(let tile):
            precondition(tile.width == rect.width && tile.height == rect.height, "a tile fills its own rect")
            tile.bytes.withUnsafeBytes { source in
                for row in 0..<rect.height {
                    memcpy(buffer + (rect.y + row) * bytesPerRow + rect.x * 4, source.baseAddress! + row * rowBytes, rowBytes)
                }
            }
        }
    }
}
