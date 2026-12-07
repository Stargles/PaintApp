import CoreGraphics
import Foundation

/// **The 3D layers' picture table** — FIGURE_3D.md §2 ruling 3 and §4.2: outside editing a 3D layer is pictures,
/// not an engine. Each distinct look of a layer (a `RenderIdentity`: everything drawn, the canvas and the
/// resolution) has one picture; a hold or an unmoving camera shares one over every frame it covers.
///
/// **Built on the tile store** (`TileStore`, VIEWPORT_RENDER §2.1) rather than beside it: a picture is cut into
/// 256² tiles, each a `MemoryBudget` entry the manager alone evicts; the transparent ones — most of a figure's
/// canvas — are directory entries that cost nothing. A stored picture is stated `.unlikely` at once, so the
/// manager's R3 spiller writes it (LZ4) to the bake directory and lets its memory go; the canvas-sized picture a
/// leaf draws lives in the flatten memo (`PixelOps.rasterizeCache`), which is charged on its own. A picture whose
/// files are gone or damaged is missing, and is rendered again (§4.3's "the picture is gone from disk").
///
/// **One render per identity**: two askers for one missing picture (a frame read and a thumbnail) do not both
/// render — the second waits, off the main thread, for the first's picture, and renders itself only if the first
/// was cancelled or refused. **But never for a render of a lower class** (SCHEDULER.md rules 3 and 5, the memory
/// manager's rule too: an answer waits only for answers and R2 work, never for a bake): the bake's render parks at
/// its checkpoints while an answer runs, so an answer waiting on it would hold it parked for ever — a reopened 3D
/// document drew nothing, its live pair waiting on the bake's render of the same figure. An asker that outranks
/// every render in flight renders its own. Nothing here runs on the main thread except `storedPicture`'s
/// directory read.
nonisolated final class Scene3DPictures: @unchecked Sendable {

    /// A picture's key: its identity and its pixel size (the identity already hashes both; the size cuts tiles).
    struct Key: Hashable, Sendable {
        let identity: Engine3D.RenderIdentity
        let width: Int
        let height: Int
    }

    private let store: TileStore
    private let budget: MemoryBudget
    private let condition = NSCondition()
    // Guarded by `condition`.
    private var stored: Set<Key> = []
    /// The class of each render in flight, per key — more than one only when an asker outranked them all.
    private var rendering: [Key: [JobClass]] = [:]
    private var renderCount = 0

    /// About what one render costs, the budget's weight for keeping a tile rather than rendering it again
    /// (INFERRED: §4.4's 20–60 ms for a 5000² picture on the minimum machine).
    static let renderMs = 40.0

    init(budget: MemoryBudget = .shared, files: TileFiles, diskLimit: @escaping () -> Int) {
        self.budget = budget
        self.store = TileStore(budget: budget, files: files, diskLimit: diskLimit, name: "Scene3DPictures")
        // Q13 (owner, Dec 6): pictures are redrawn on open — nothing a previous launch wrote is read.
        files.removeAll()
    }

    /// Renders since this table was made — what the trigger tests count (§10 A1: one render a hold).
    var renders: Int { condition.lock(); defer { condition.unlock() }; return renderCount }

    /// Pictures the table holds (in memory or on disk) — the recorder's count, like the bake bar.
    var pictureCount: Int { condition.lock(); defer { condition.unlock() }; return stored.count }

    var counters: TileStore.Counters { store.counters }

    /// **The picture for `key`**, from the table, else made by `render` in the caller's job and stored. Nil when the
    /// render was cancelled or refused (the asker retries later, as for any leaf) or cannot be read back.
    func picture(_ key: Key, render: () throws -> Engine3D.RGBA8Image) -> CGImage? {
        let asker = JobClass.current
        condition.lock()
        // Wait only for a render this asker cannot hold parked: one of its own class or above.
        while rendering[key]?.contains(where: { $0 <= asker }) == true { condition.wait() }
        if stored.contains(key) {
            condition.unlock()
            if let image = assemble(key) { return image }
            condition.lock()
            stored.remove(key)          // a file gone or damaged: the picture is missing
        }
        rendering[key, default: []].append(asker)
        condition.unlock()
        defer {
            condition.lock()
            if let at = rendering[key]?.firstIndex(of: asker) { rendering[key]?.remove(at: at) }
            if rendering[key]?.isEmpty == true { rendering[key] = nil }
            condition.broadcast()
            condition.unlock()
        }
        guard let rendered = try? render(), rendered.width == key.width, rendered.height == key.height else { return nil }
        condition.lock()
        renderCount += 1
        condition.unlock()
        put(rendered, for: key)
        return Self.image(width: key.width, height: key.height, bytes: Data(rendered.bytes))
    }

    /// The picture only if the table already holds it — for a caller that must not render (the main thread).
    func storedPicture(_ key: Key) -> CGImage? {
        condition.lock()
        let held = stored.contains(key) && rendering[key] == nil
        condition.unlock()
        return held ? assemble(key) : nil
    }

    func contains(_ key: Key) -> Bool {
        condition.lock(); defer { condition.unlock() }
        return stored.contains(key)
    }

    /// Every picture and file — a document closing, or a test.
    func removeAll() {
        condition.lock()
        stored.removeAll()
        condition.unlock()
        store.removeAll()
    }

    // MARK: - Tiles

    private static let side = Tile.side

    private func tileKeys(_ key: Key) -> [(TileKey, x: Int, y: Int, width: Int, height: Int)] {
        let content = TileContentID { encoder in
            encoder.int(Int(Int64(bitPattern: key.identity.high)))
            encoder.int(Int(Int64(bitPattern: key.identity.low)))
            encoder.int(key.width)
            encoder.int(key.height)
        }
        var keys: [(TileKey, x: Int, y: Int, width: Int, height: Int)] = []
        for row in 0..<(key.height + Self.side - 1) / Self.side {
            for column in 0..<(key.width + Self.side - 1) / Self.side {
                let x = column * Self.side, y = row * Self.side
                keys.append((TileKey(content: content, level: 0, column: column, row: row), x, y,
                             min(Self.side, key.width - x), min(Self.side, key.height - y)))
            }
        }
        return keys
    }

    /// Cuts the picture into tiles and stores them, stated unlikely so they spill and leave memory.
    private func put(_ picture: Engine3D.RGBA8Image, for key: Key) {
        let rowBytes = key.width * 4
        for (tileKey, x, y, width, height) in tileKeys(key) {
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            picture.bytes.withUnsafeBufferPointer { source in
                bytes.withUnsafeMutableBufferPointer { target in
                    for line in 0..<height {
                        let from = (y + line) * rowBytes + x * 4
                        for k in 0..<width * 4 { target[line * width * 4 + k] = source[from + k] }
                    }
                }
            }
            guard let tile = Tile(width: width, height: height, bytes: bytes) else { continue }
            store.put(tile, for: tileKey, origin: .rebuildable(ms: Self.renderMs), nextUse: .unlikely)
        }
        condition.lock()
        stored.insert(key)
        condition.unlock()
    }

    /// The whole picture from its tiles (memory, else disk); nil if any tile is missing or will not decode.
    private func assemble(_ key: Key) -> CGImage? {
        let rowBytes = key.width * 4
        var pixels = Data(count: rowBytes * key.height)
        let complete = pixels.withUnsafeMutableBytes { raw -> Bool in
            let target = raw.bindMemory(to: UInt8.self)
            for (tileKey, x, y, width, height) in tileKeys(key) {
                switch store.tile(for: tileKey, nextUse: .unlikely) {
                case nil:
                    return false
                case .empty?:
                    continue
                case .solid(let pixel)?:
                    let colour = [UInt8(truncatingIfNeeded: pixel), UInt8(truncatingIfNeeded: pixel >> 8),
                                  UInt8(truncatingIfNeeded: pixel >> 16), UInt8(truncatingIfNeeded: pixel >> 24)]
                    for line in 0..<height {
                        for column in 0..<width {
                            for c in 0..<4 { target[(y + line) * rowBytes + (x + column) * 4 + c] = colour[c] }
                        }
                    }
                case .pixels(let tile)?:
                    for line in 0..<height {
                        let into = (y + line) * rowBytes + x * 4
                        for k in 0..<width * 4 { target[into + k] = tile.bytes[line * width * 4 + k] }
                    }
                }
            }
            return true
        }
        return complete ? Self.image(width: key.width, height: key.height, bytes: pixels) : nil
    }

    /// Premultiplied RGBA, rows top-down — the renderer's bytes, in the app's picture format.
    static func image(width: Int, height: Int, bytes: Data) -> CGImage? {
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
