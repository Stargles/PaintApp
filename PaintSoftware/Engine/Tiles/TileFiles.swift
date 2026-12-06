import Foundation

/// **Where a store's tile files live** — the one file seam of `Engine/Tiles/`, so a test (or another OS)
/// answers it without a disk. A name is the store's own: it never names content (the directory in memory
/// maps a `TileKey` to it), so a stale file in the folder is never read.
nonisolated protocol TileFiles: Sendable {
    /// False when the file could not be written (disk full, folder gone).
    func write(_ data: Data, name: String) -> Bool
    /// Nil when there is no such file or it cannot be read.
    func read(name: String) -> Data?
    func remove(name: String)
    /// Every file this folder holds.
    func removeAll()
}

/// The device's: one file a tile in `directory`, created on the first write.
nonisolated struct DirectoryTileFiles: TileFiles {
    let directory: URL

    init(directory: URL) { self.directory = directory }

    func write(_ data: Data, name: String) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func read(name: String) -> Data? { try? Data(contentsOf: directory.appendingPathComponent(name)) }

    func remove(name: String) { try? FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }

    func removeAll() { try? FileManager.default.removeItem(at: directory) }
}
