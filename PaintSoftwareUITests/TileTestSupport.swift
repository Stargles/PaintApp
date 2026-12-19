import Foundation

/// **Fixtures for the tile store's logic tests** (VIEWPORT_RENDER.md V1): deterministic pixels, a key
/// shorthand, and a `TileFiles` that lives in memory and counts what the store asked of it.
enum TileFixtures {

    /// Pixels that do not compress: a seeded xorshift stream, never uniform.
    static func noise(width: Int = 16, height: Int = 16, seed: UInt64 = 1) -> Tile {
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for index in bytes.indices {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            bytes[index] = UInt8(truncatingIfNeeded: state >> 24)
        }
        if bytes.count > 4, bytes[0] == bytes[4] { bytes[0] ^= 1 }   // never one colour (a 1×1 tile cannot help it)
        return Tile(width: width, height: height, bytes: bytes)!
    }

    /// Pixels LZ4 shrinks but that are not one colour: a flat field with a stripe across it.
    static func stripe(width: Int = 16, height: Int = 16, field: UInt32 = 0xFFFF_FFFF, ink: UInt32 = 0xFF00_00FF) -> Tile {
        var tile = Tile(solid: field, width: width, height: height)
        var bytes = tile.bytes
        let row = height / 2
        for column in 0..<width {
            let at = (row * width + column) * 4
            for channel in 0..<4 { bytes[at + channel] = UInt8(truncatingIfNeeded: ink >> (8 * UInt32(channel))) }
        }
        tile = Tile(width: width, height: height, bytes: bytes)!
        return tile
    }

    static func content(_ bytes: UInt8...) -> TileContentID { TileContentID(canonicalBytes: Data(bytes)) }

    static func key(_ content: UInt8 = 1, level: Int = 0, column: Int = 0, row: Int = 0) -> TileKey {
        TileKey(content: Self.content(content), level: level, column: column, row: row)
    }
}

/// A folder of tile files held in memory. Counts every read, write and removal; `failWrites` makes a write
/// answer false, which is a full disk.
final class TileMemoryFiles: TileFiles, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private(set) var reads = 0
    private(set) var writes = 0
    private(set) var removals = 0
    var failWrites = false
    /// Deterministic overlap: a second write starts after the first was admitted, before it finishes.
    var beforeFirstWrite: (() -> Void)?

    var fileCount: Int { lock.lock(); defer { lock.unlock() }; return files.count }
    var totalBytes: Int { lock.lock(); defer { lock.unlock() }; return files.values.reduce(0) { $0 + $1.count } }
    var names: [String] { lock.lock(); defer { lock.unlock() }; return files.keys.sorted() }

    func write(_ data: Data, name: String) -> Bool {
        lock.lock()
        let first = beforeFirstWrite
        beforeFirstWrite = nil
        lock.unlock()
        first?()
        lock.lock(); defer { lock.unlock() }
        guard !failWrites else { return false }
        files[name] = data
        writes += 1
        return true
    }

    func read(name: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        reads += 1
        return files[name]
    }

    func remove(name: String) {
        lock.lock(); defer { lock.unlock() }
        if files.removeValue(forKey: name) != nil { removals += 1 }
    }

    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        files.removeAll()
    }

    /// Overwrites a file's bytes as they are on disk — a damaged file.
    func corrupt(name: String, with data: Data) {
        lock.lock(); defer { lock.unlock() }
        files[name] = data
    }
}
