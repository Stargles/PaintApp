import Foundation

/// **Where small undo payloads go on disk: a few shared page files, not one file per step** (MEMORY_AUDIT
/// row 5). Every step past the newest few writes its elements out whatever their size, so a million strokes
/// would otherwise be a million files. Payloads are appended to the current page until it reaches
/// `pageBytes`; a payload larger than that gets a page of its own.
///
/// **A page lives while any of its payloads does.** Each written payload is a `Blob` holding its page, so
/// ARC counts the page's live payloads: the store lets go of a page once it is full, and the last `Blob`
/// to go deletes the file. Payloads are immutable once written, so a step read back keeps its `Blob` and
/// goes to disk again later with no second write.
///
/// What a page wastes is bounded by the page: a step dropped from the middle of a live page (a redo stack
/// cleared by a new stroke) leaves its bytes until the page's last payload goes.
nonisolated final class UndoPages: @unchecked Sendable {
    /// One written payload: where it sits, and the page it keeps alive.
    final class Blob: @unchecked Sendable {
        fileprivate let page: Page
        fileprivate let offset: UInt64
        let length: Int
        fileprivate init(page: Page, offset: UInt64, length: Int) {
            self.page = page
            self.offset = offset
            self.length = length
            page.store?.count(length)
        }
        deinit { page.store?.count(-length) }
    }

    fileprivate final class Page: @unchecked Sendable {
        let url: URL
        var size: UInt64 = 0
        weak var store: UndoPages?
        init(url: URL, store: UndoPages) { self.url = url; self.store = store }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    /// The pages every undo step shares.
    static let shared = UndoPages(directory: URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("UndoElementRuns"))

    /// How big a page grows before the next one starts.
    static let pageBytes = 4 << 20

    private let directory: URL
    private let lock = NSLock()
    private var current: Page?
    /// Bytes of every payload still alive. Its own lock: a payload can die inside `write`'s.
    private let countLock = NSLock()
    private var liveBytes = 0

    /// What the live payloads hold on disk — the elements' share of the history's disk limit. Counted by
    /// payload, not by page file, so a step the limit drops frees its share at once: a page's dead space
    /// (at most one page per page still live) never makes the limit drop more steps.
    var diskBytes: Int { countLock.lock(); defer { countLock.unlock() }; return liveBytes }

    private func count(_ bytes: Int) { countLock.lock(); liveBytes += bytes; countLock.unlock() }

    init(directory: URL) { self.directory = directory }

    /// Appends `data` to a page. Nil when the write failed, and the caller keeps its payload in memory.
    func write(_ data: Data) -> Blob? {
        lock.lock(); defer { lock.unlock() }
        do {
            if current == nil || current!.size > 0 && current!.size + UInt64(data.count) > UInt64(Self.pageBytes) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let page = Page(url: directory.appendingPathComponent(UUID().uuidString), store: self)
                guard FileManager.default.createFile(atPath: page.url.path, contents: nil) else { return nil }
                current = page
            }
            let page = current!
            let handle = try FileHandle(forWritingTo: page.url)
            defer { try? handle.close() }
            try handle.seek(toOffset: page.size)
            try handle.write(contentsOf: data)
            let blob = Blob(page: page, offset: page.size, length: data.count)
            page.size += UInt64(data.count)
            return blob
        } catch {
            // A page that failed mid-write is not appended to again.
            current = nil
            return nil
        }
    }

    /// Reads a payload back. Nil when its page could not be read.
    func read(_ blob: Blob) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: blob.page.url) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: blob.offset)) != nil,
              let data = try? handle.read(upToCount: blob.length), data.count == blob.length else { return nil }
        return data
    }

    /// The page files on disk now — for tests.
    var pageFiles: [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    }
}
