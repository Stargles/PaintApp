import Foundation

/// **What a save writes of a shot's preview**, frozen with the scene on the main actor (`CanvasManager
/// .shotPreviewSnapshot`): the frames the baker held clean and the bake files that depict them.
struct ShotPreviewSnapshot: @unchecked Sendable {
    let frames: [(frame: Int, source: URL)]
    /// The shot's frames, `0..<frameCount` (`CanvasManager.contentEndFrame`).
    let frameCount: Int
    let level: ShotPreviewLevel
}

/// **The preview write, as R3 work** (SCHEDULER.md §2, rule 3): a save's (`ProjectStore`, once its package has landed)
/// and the headless render's (`ShotPreviewRenderer`). One at a time (`group`), parked at every picture while a touch is
/// down or an answer is waiting or running, admitted for its peak (rule 5), and dropped when the package is saved
/// again before it lands (latest wins by package for a save's; the token check before the rename for both).
nonisolated enum ShotPreviewWriter {

    /// Every preview job runs one at a time.
    static let group: AnyHashable = "shot previews"

    /// **A save's preview write**: `snapshot`'s frames cut into `package`'s set for `token`. A newer save of the same
    /// shot cancels this one (`JobKey` by project).
    @discardableResult
    static func submit(_ snapshot: ShotPreviewSnapshot, package: URL, token: String, projectID: UUID,
                       scheduler: Scheduler = .shared) -> CancelToken {
        ShotPreviewTally.shared.note { $0.submitted += 1 }
        return scheduler.submit(Job(key: JobKey("shot preview save", projectID), jobClass: .later, name: "shot preview save",
                                    group: group, work: { context -> ShotPreviews.SetRecord? in
            let started = ShotPreviewTally.now()
            ShotPreviewTally.shared.note { $0.started += 1 }
            defer { ShotPreviewTally.shared.note { $0.runNanos += ShotPreviewTally.now() - started } }
            let record = try write(snapshot.frames, frameCount: snapshot.frameCount, level: snapshot.level,
                                   package: package, token: token, checkpoint: {
                let parked = ShotPreviewTally.now(), outranked = scheduler.laterWorkIsOutranked
                defer {
                    let stillOutranked = outranked && scheduler.laterWorkIsOutranked
                    ShotPreviewTally.shared.note {
                        $0.parkNanos += ShotPreviewTally.now() - parked
                        if stillOutranked { $0.unparkedWhileOutranked += 1 }
                    }
                }
                try context.checkpoint()
            })
            if record != nil { ShotPreviewTally.shared.note { $0.landed += 1 } }
            return record
        }, land: { _ in }))
    }

    /// **The write itself**, in the calling R3 job: admitted for the most one picture holds while it is cut (the level
    /// raw, read and written — `ShotPreviewFile.make` copies the payload once), declined whole when R3 has no room, and
    /// within the disk room the one limit leaves (`ShotPreviewLedger.room`).
    static func write(_ frames: [(frame: Int, source: URL)], frameCount: Int, level: ShotPreviewLevel,
                      package: URL, token: String, checkpoint: () throws -> Void,
                      stillCurrent: () -> Bool = { true }) throws -> ShotPreviews.SetRecord? {
        try checkpoint()
        guard let first = frames.first?.source, let header = bakeHeader(at: first) else { return nil }
        let size = level.size(width: header.fullWidth, height: header.fullHeight)
        return try MemoryBudget.shared.withPeak(2 * size.width * size.height * 4, as: .later) { admitted in
            guard admitted else { return nil }
            return try ShotPreviews.write(frames, frameCount: frameCount, level: level, package: package, token: token,
                                          room: ShotPreviewLedger.shared.room(for: package), checkpoint: checkpoint,
                                          stillCurrent: { KeptBakes.token(ofPackageAt: package) == token && stillCurrent() })
        }
    }

    private static func bakeHeader(at url: URL) -> BakeFile.Header? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: FrameBakeStore.headerBytes)).flatMap(BakeFile.Header.parse)
    }
}

/// **What a headless bake of a shot hands back**: the bake files of its frames, and how to let everything go.
struct ShotBakeResult {
    let frames: [(frame: Int, source: URL)]
    let frameCount: Int
    /// Lets go of the manager, the baker and their bake files. Called exactly once.
    let release: () -> Void
}

/// **Bakes a closed shot without the editor** — the seam the renderer is tested through.
@MainActor
protocol ShotPreviewBaking: AnyObject {
    /// Bakes every frame of the package at `package`, as it is saved under `token`, and calls `completion` once on the
    /// main actor: the frames, or nil when it was cancelled (`cancel`), the package moved on, or it could not be made.
    func bake(package: URL, token: String, cancel: CancelToken, completion: @escaping (ShotBakeResult?) -> Void)
}

/// **The R3 headless re-render of stale shots** (FILM_AND_SOUND §4.1, Q6A) — a shot whose preview is missing or stale
/// (never saved with this build, saved before its frames were baked, edited elsewhere) is rendered **one at a time**:
/// load the package without the editor, bake its frames, write the preview, let everything go. Every step is later
/// work: the check and the write are R3 scheduler jobs, the bake is the baker's own loop (which starts no frame while a
/// touch is down or an answer is waiting or running, SCHEDULER rule 3) and the load's decode an R3 job of its own.
/// `shotChanged` — a save of that shot — cancels its render at the next frame, and a render whose package was saved
/// again by any route is dropped by the token check before its rename: a stale picture never lands.
///
/// The film screen (F7) asks for the shots it shows; nothing else does, so R3 here never runs under the canvas.
@MainActor
final class ShotPreviewRenderer {

    static let shared = ShotPreviewRenderer()

    private final class Render {
        let package: URL
        let cancel = CancelToken()
        init(package: URL) { self.package = package }
    }

    private let scheduler: Scheduler
    private let baking: ShotPreviewBaking
    private var queue: [URL] = []
    private var current: Render?
    /// A cancelled render still letting go of what it made — the next starts only once it has (one at a time).
    private var winding: Render?

    /// Previews that landed, and renders cancelled or dropped before landing.
    private(set) var rendered = 0
    private(set) var cancelled = 0
    /// Called on the main actor with each package whose preview landed.
    var onLanded: ((URL) -> Void)?

    init(scheduler: Scheduler = .shared, baking: ShotPreviewBaking? = nil) {
        self.scheduler = scheduler
        self.baking = baking ?? HeadlessShotBake(scheduler: scheduler)
    }

    /// Shots queued or rendering — what the film screen counts as "rendering N shots".
    var pendingCount: Int { queue.count + (current == nil ? 0 : 1) }

    /// Whether the renderer has nothing queued, running or winding down.
    var isIdle: Bool { queue.isEmpty && current == nil && winding == nil }

    /// **Render `package`'s preview if it is not ready** — queued behind the others; a package already queued or
    /// rendering is not queued twice.
    func request(_ package: URL) {
        let key = ShotPreviewLedger.key(package)
        guard current.map({ ShotPreviewLedger.key($0.package) != key }) ?? true,
              !queue.contains(where: { ShotPreviewLedger.key($0) == key }) else { return }
        queue.append(package)
        pump()
    }

    /// **`package` was saved again** (or is open in the editor, whose own saves write its preview): its render, if
    /// one is running, is cancelled, and it leaves the queue. The film asks again for what it still shows.
    func shotChanged(_ package: URL) {
        let key = ShotPreviewLedger.key(package)
        queue.removeAll { ShotPreviewLedger.key($0) == key }
        guard let render = current, ShotPreviewLedger.key(render.package) == key else { return }
        render.cancel.cancel()
        cancelled += 1
        current = nil
        winding = render
    }

    private func pump() {
        guard current == nil, winding == nil, !queue.isEmpty else { return }
        let render = Render(package: queue.removeFirst())
        current = render
        let package = render.package
        scheduler.submit(Job(key: JobKey("shot preview check", ShotPreviewLedger.key(package)), jobClass: .later,
                             name: "shot preview check", group: ShotPreviewWriter.group, work: { context -> ShotPreviews.Status in
            try context.checkpoint()
            return ShotPreviews.status(of: package)
        }, land: { [weak self] status in self?.checked(render, status) }))
    }

    private func checked(_ render: Render, _ status: ShotPreviews.Status) {
        guard current === render, !render.cancel.isCancelled else { return finish(render) }
        guard !status.isReady, let token = status.token else { return finish(render) }
        baking.bake(package: render.package, token: token, cancel: render.cancel) { [weak self] result in
            self?.baked(render, token: token, result)
        }
    }

    private func baked(_ render: Render, token: String, _ result: ShotBakeResult?) {
        guard let result, current === render, !render.cancel.isCancelled else {
            result?.release()
            if current === render, result == nil { cancelled += 1 }
            return finish(render)
        }
        let package = render.package, cancel = render.cancel
        scheduler.submit(Job(key: JobKey("shot preview render", ShotPreviewLedger.key(package)), jobClass: .later,
                             name: "shot preview render", group: ShotPreviewWriter.group, work: { context -> ShotPreviews.SetRecord? in
            // Never thrown out of: the landing must run to let the bake go.
            try? ShotPreviewWriter.write(result.frames, frameCount: result.frameCount, level: .monitor,
                                         package: package, token: token, checkpoint: {
                if cancel.isCancelled { throw JobCancelled() }
                try context.checkpoint()
            }, stillCurrent: { !cancel.isCancelled })
        }, land: { [weak self] record in
            result.release()
            guard let self else { return }
            if self.current === render {
                if let record, record.isComplete || !record.frames.isEmpty {
                    self.rendered += 1
                    self.onLanded?(package)
                } else {
                    self.cancelled += 1
                }
            }
            self.finish(render)
        }))
    }

    private func finish(_ render: Render) {
        if current === render { current = nil }
        if winding === render { winding = nil }
        pump()
    }
}

/// **The real headless bake** (FILM_AND_SOUND §4.1, risk 2): the package decoded as an R3 job
/// (`ProjectStore.decodeHeadless`) admitted for a canvas-sized frame's peak, assembled on the main actor as any open
/// is, then a `FrameBaker` of its own — on a bake directory of its own, so it never shares a store with an open
/// document — bakes every frame (each frame admitted by the baker as the editor's are). Kept full frames of that save
/// (`KeptBakes`, *All Frames*) are adopted rather than baked. Cancelled between frames; everything is let go in
/// `release`.
@MainActor
final class HeadlessShotBake: ShotPreviewBaking {

    private let scheduler: Scheduler

    /// The frames ahead of the playhead the headless baker's ring may hold: none — nothing plays it.
    static let ringBytes = 0

    init(scheduler: Scheduler = .shared) { self.scheduler = scheduler }

    /// Where headless bakes go: among the working bakes (so the launch's purge of them takes any a crash left), one
    /// directory a render, removed in `release`.
    static func bakeRoot() -> URL {
        FrameBakeStore.bakesRootDirectory.appendingPathComponent("headless-" + UUID().uuidString, isDirectory: true)
    }

    func bake(package: URL, token: String, cancel: CancelToken, completion: @escaping (ShotBakeResult?) -> Void) {
        scheduler.submit(Job(key: JobKey("shot preview load", ShotPreviewLedger.key(package)), jobClass: .later,
                             name: "shot preview load", group: ShotPreviewWriter.group, work: { context -> ProjectStore.HeadlessDecode? in
            try context.checkpoint()
            guard !cancel.isCancelled, KeptBakes.token(ofPackageAt: package) == token else { return nil }
            let decoded = ProjectStore.decodeHeadless(from: package)
            try context.checkpoint()
            return decoded
        }, land: { [weak self] decoded in
            guard let self, let decoded, !cancel.isCancelled,
                  let manager = ProjectStore.assembleHeadless(decoded) else { return completion(nil) }
            self.run(manager, token: token, cancel: cancel, completion: completion)
        }))
    }

    private func run(_ manager: CanvasManager, token: String, cancel: CancelToken,
                     completion: @escaping (ShotBakeResult?) -> Void) {
        manager.renderResolution = AppSettings.standard.renderResolution
        let root = Self.bakeRoot()
        let store = FrameBakeStore(root: root)
        let baker = FrameBaker(manager: manager, store: store,
                               ring: DecodedFrameRing(byteBudget: Self.ringBytes, nextUse: .unlikely, charged: false))
        baker.ringLookahead = 0
        if let package = manager.projectURL, AppSettings.standard.keptFrames.keepsFullFrames {
            baker.adopt(root: KeptBakes.root(package: package, renderResolution: manager.renderResolution), token: token)
        }
        var released = false
        let release = {
            guard !released else { return }
            released = true
            baker.close()
            store.purgeAll()
            try? FileManager.default.removeItem(at: root)
            _ = manager
        }
        var settled = false
        let owner = NSObject()
        func settle(_ result: ShotBakeResult?) {
            guard !settled else { return }
            settled = true
            baker.stopObservingFrameFinished(owner)
            baker.onIdle = nil
            if result == nil { release() }
            completion(result)
        }
        baker.observeFrameFinished(owner) { _, _ in
            if cancel.isCancelled { settle(nil) }
        }
        baker.onIdle = {
            guard !cancel.isCancelled else { return settle(nil) }
            settle(ShotBakeResult(frames: baker.cleanFramesOnDisk(), frameCount: manager.contentEndFrame, release: release))
        }
        // The sweep that marks every frame dirty, then the loop — the editor's own first signal.
        baker.noteDocumentChanged()
    }
}

/// **What the shot previews cost, since launch** (SCHEDULER rule 8: every job named and measured) — `spv:` on
/// `canvas.host`, read by `HideSceneUITests` either side of its sweep. `field` is, comma-separated: snapshots taken on
/// main, their main time in all and at most (ms), save writes submitted, started and landed, pictures cut and cloned,
/// KiB cut, the writes' run time and time parked at their checkpoints (ms), and checkpoints that returned while later
/// work was still outranked (a give-back the write did not honour).
nonisolated final class ShotPreviewTally: @unchecked Sendable {

    static let shared = ShotPreviewTally()

    struct Counts: Equatable {
        var snapshots = 0, snapshotNanos: UInt64 = 0, snapshotMaxNanos: UInt64 = 0
        var submitted = 0, started = 0, landed = 0
        var cut = 0, cloned = 0, cutBytes = 0
        var runNanos: UInt64 = 0, parkNanos: UInt64 = 0, unparkedWhileOutranked = 0
    }

    private let lock = NSLock()
    private var counts = Counts()

    var current: Counts { lock.lock(); defer { lock.unlock() }; return counts }

    func note(_ change: (inout Counts) -> Void) {
        lock.lock(); defer { lock.unlock() }
        change(&counts)
    }

    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    var field: String {
        let c = current
        func ms(_ nanos: UInt64) -> String { String(format: "%.1f", Double(nanos) / 1e6) }
        return [String(c.snapshots), ms(c.snapshotNanos), String(format: "%.2f", Double(c.snapshotMaxNanos) / 1e6),
                String(c.submitted), String(c.started), String(c.landed), String(c.cut), String(c.cloned),
                String(c.cutBytes >> 10), ms(c.runNanos), ms(c.parkNanos), String(c.unparkedWhileOutranked)]
            .joined(separator: ",")
    }
}
