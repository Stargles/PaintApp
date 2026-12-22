import CoreGraphics
import Foundation

/// **The part of a baked frame a window shows, at full size** — whole tiles of one bake file (`FrameBakeStore.readWindow`),
/// placed in the frame they were cut from. It answers a read only when it holds every pixel asked for, so it is never
/// taken for the whole frame: a reader that wants more is answered nothing and draws from the whole one it has.
///
/// It is not a `DecodedFrame`, which is what the ring holds, play shows and export writes — so a part cannot reach them.
nonisolated struct BakedWindowPicture: PictureSource {
    /// The tiles' pixels, and which of the frame's they are.
    let region: PictureRegion
    /// The whole frame's size.
    let width: Int
    let height: Int

    /// Whether every one of these full-size pixels is held.
    func covers(_ rect: PixelRect) -> Bool { region.rect.contains(rect) }

    func read<T>(_ rect: PixelRect, level: Int, _ body: (PictureRegion) -> T) -> T? {
        guard let asked = rect.atFullSize(from: max(0, level), width: width, height: height), covers(asked) else { return nil }
        return body(region)
    }
}

/// **Reads the sharp part of the frame on screen** — VIEWPORT_RENDER.md §4, V4's first milestone. A stopped canvas
/// zoomed in on a big frame needs the full size of the tiles its window shows and of no others: the baker's ring stays
/// at the half level, and this holds one window's worth beside it, read as an answer off the main thread.
///
/// **One read in flight, the newest asked for** (SCHEDULER.md rule 4): asking again for what is being read joins it, a
/// moved view (`stop`) or another frame cancels it, and it stops between two rows of tiles. `landed` runs once a read,
/// whatever came of it and however many frames hold the picture.
@MainActor
final class BakedWindowReader {

    /// What `ask` found.
    enum Answer {
        /// `held` has it.
        case held
        /// It is on its way; `landed` says when.
        case reading
        /// There is no file yet, or no memory for it: what is on screen stays.
        case nothing
    }

    /// The last part read, and the frame it is of.
    private(set) var held: (key: FrameBakeKey, picture: BakedWindowPicture)?
    private var reading: (key: FrameBakeKey, rect: PixelRect)?
    /// What was declined for memory: not asked for again by every pass, only once the view or the frame changes.
    private var declined: (key: FrameBakeKey, rect: PixelRect)?

    /// A read ended: `held` may be new.
    var landed: (() -> Void)?
    /// A file could not be read; it is gone from the store, and its frames want baking again.
    var fileWasUnreadable: ((FrameBakeKey) -> Void)?

    private let store: FrameBakeStore
    private let scheduler: Scheduler
    private var jobKey: JobKey { JobKey("BakedWindowReader", ObjectIdentifier(self)) }

    init(store: FrameBakeStore, scheduler: Scheduler = .shared) {
        self.store = store
        self.scheduler = scheduler
    }

    /// Asks for `rect`, in full-size pixels, of the frame `key` names.
    func ask(_ key: FrameBakeKey, for rect: PixelRect) -> Answer {
        if let held, held.key == key, held.picture.covers(rect) {
            stop()
            return .held
        }
        if let reading, reading.key == key, reading.rect.contains(rect) { return .reading }
        if let declined, declined.key == key, declined.rect == rect { return .nothing }
        stop()
        guard store.contains(key) else { return .nothing }
        reading = (key, rect)
        let store = store
        scheduler.submit(Job(key: jobKey, jobClass: .answer, name: "window read", visible: true, work: { context in
            try store.readWindow(key, covering: rect, checkpoint: { try context.checkpoint() })
        }, land: { [weak self] (result: FrameBakeStore.WindowRead) in
            self?.land(result, key: key, rect: rect)
        }))
        return .reading
    }

    /// The view moved, or nothing wants the part now: a read in flight is stale work. What is held stays.
    func stop() {
        declined = nil
        guard reading != nil else { return }
        reading = nil
        scheduler.cancel(key: jobKey)
    }

    /// The part is not wanted at all — back at fit, or playing: its memory goes too.
    func letGo() {
        stop()
        held = nil
    }

    private func land(_ result: FrameBakeStore.WindowRead, key: FrameBakeKey, rect: PixelRect) {
        reading = nil
        switch result {
        case .decoded(let picture): held = (key, picture)
        case .unavailable: fileWasUnreadable?(key)
        case .declined: declined = (key, rect)
        }
        landed?()
    }
}
