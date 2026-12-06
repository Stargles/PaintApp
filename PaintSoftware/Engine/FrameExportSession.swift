import Foundation
import Combine
import SwiftUI
import UIKit

/// One immutable export. Consumers retain this handle until their actual completion.
nonisolated final class FrameExportFile: Sendable, Equatable, Identifiable {
    private static let prefix = "PaintAppExport-"
    let url: URL
    private let directory: URL
    var id: URL { url }

    init(root: URL, stem: String, pathExtension: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let directory = root.appendingPathComponent(Self.prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        self.directory = directory
        url = directory.appendingPathComponent(stem + "." + pathExtension)
    }

    static func == (lhs: FrameExportFile, rhs: FrameExportFile) -> Bool { lhs === rhs }

    deinit { try? FileManager.default.removeItem(at: directory) }

    /// Only the existing startup gate calls this, before any export/consumer can exist.
    /// Interrupted exports are disposable; this is not a durable sharing queue.
    static func cleanupAbandoned(in root: URL = FileManager.default.temporaryDirectory) {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let children = try? FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: Array(keys)) else { return }
        for child in children {
            let name = child.lastPathComponent
            guard name.hasPrefix(prefix),
                  UUID(uuidString: String(name.dropFirst(prefix.count))) != nil,
                  let values = try? child.resourceValues(forKeys: keys),
                  values.isDirectory == true, values.isSymbolicLink != true else { continue }
            try? FileManager.default.removeItem(at: child)
        }
    }
}

// MARK: - The export driver (RENDER.md §3.9)
//
// `FrameExport` is the arithmetic and a `MovieWriter` is the container; this is the loop that
// joins them to the baker, and it is where §3.9's one hard sentence lives: *"Both wait for missing
// bakes with visible progress and neither composites anything."*
//
// ## How an export asks for frames in its own order without fighting the scheduler
//
// The baker's queue is ordered around the **playhead** (§3.6): the frame the artist is on, then
// ahead in the play direction, then outward. An export walks 1..N, which is a different order, and
// the obvious way to get it — a second queue, or a per-frame priority flag — would be a second
// scheduler beside the one that exists, which §2.15 forbids outright.
//
// It is not needed, because `BakeQueue.next` is **a pure function of the playhead it is handed**
// and re-derives the whole order on every call. Its own doc comment makes the point about
// scrubbing: *"An artist scrubbing the timeline therefore reorders the whole queue at no cost."* An
// export is a scrub. So the export reorders nothing: it moves a **virtual playhead** to the frame it
// wants next (`FrameBaker.exportFocus`), and the three bands that already exist then answer
//
//  1. that frame, because band 1 is *"the frame the artist is on"*, and
//  2. the frames after it inside the export's own range, because band 2 is *"ahead in the play
//     direction"* — free readahead for exactly the frames the export asks for next.
//
// Two more things fall out of that rather than being built. `FrameBakeStore`'s eviction is *"the
// files farthest from the playhead go first"* and reads the same local `playhead` the loop hands
// down, so a long export evicts behind itself instead of evicting the frames it is about to reach.
// And `topUpRing` warms the decoded ring around the focus. **Nothing about the interactive
// path changed**: the focus is nil unless an export is live, and the artist is not drawing while one
// is.
//
// ## What this is not
//
// It never calls a compositor. The only pixel source is `FrameBakeStore.loadDecoded`, and the only
// way a frame gets into that store is the baker. If this file ever needs a `FrameRecipe`, §2.1 has
// been broken.

/// One export, from the artist pressing the row to the file being ready to share.
///
/// `ObservableObject` because the progress is the feature: §3.9 says both paths *wait with visible
/// progress*, and §2.10's permission for playback to be stale explicitly does not extend to an
/// export — a video quietly missing the frames the bake had not reached would be a wrong file with
/// no error.
@MainActor
final class FrameExportSession: ObservableObject {

    /// What the artist asked for.
    enum Product: Equatable {
        /// The animation as one `.mp4` (§3.9).
        case video
        /// One frame as a PNG.
        case frame(Int)
    }

    /// Where the export has got to. The view reads this and nothing else.
    enum Phase: Equatable {
        case idle
        /// Waiting on the baker. `done` frames of `total` have a file.
        case baking(done: Int, total: Int)
        /// Writing the container. `done` frames of `total` are in it.
        case writing(done: Int, total: Int)
        /// The file is on disk and ready to share.
        case finished(FrameExportFile)
        /// Something refused. The string is the artist's sentence, not an `NSError` description.
        case failed(String)

        var isRunning: Bool {
            switch self {
            case .baking, .writing: return true
            case .idle, .finished, .failed: return false
            }
        }

        /// 0…1, or nil when there is nothing to show a bar for.
        ///
        /// **The two phases share one bar**, because from the artist's side they are one wait: the
        /// bake is most of it on a cold document and none of it on a warm one, and a bar that
        /// restarted at zero halfway through would read as a stall.
        ///
        /// **`done` is frames *complete* in both cases, and the phase is which half of the next one
        /// is under way** — so a frame is two steps of `1 / 2N` and the bar advances through both of
        /// them. The obvious spelling, `baking` filling the first half of the bar and `writing` the
        /// second, is wrong here and visibly so: the video loop bakes *and* writes each frame before
        /// it touches the next, so the phase alternates all the way down and a bar built that way
        /// jumps forward to the halfway mark on the first frame and then back again on the second,
        /// once per frame, for the length of the export.
        var fraction: Double? {
            switch self {
            case .baking(let done, let total):
                guard total > 0 else { return nil }
                return min(max(Double(done) / Double(total), 0), 1)
            case .writing(let done, let total):
                guard total > 0 else { return nil }
                return min(max(Double(done * 2 + 1) / Double(total * 2), 0), 1)
            case .idle, .finished, .failed:
                return nil
            }
        }
    }

    @Published private(set) var phase: Phase = .idle

    /// TODO (127) — whether the export carries the canvas padding around the artwork, for every kind
    /// of export. Off by default, and an export is then cut to the artwork rect; on, it is the whole
    /// canvas buffer, the margin transparent. The sheet's toggle writes it and an export reads it
    /// once, when it starts walking.
    @Published var includePadding = false

    /// STREAM.md §5.8: what "Send to Computer" is doing, once there is a file to send. Separate
    /// from `phase` because it can only ever apply on top of `.finished` — the sheet keeps `phase`'s
    /// own share/again/done row and adds this beside it, rather than inventing a sixth `Phase` case
    /// every other switch over `Phase` would have to grow an arm for.
    enum SendState: Equatable {
        case idle
        /// Bytes sent so far, and the total — for the button's own progress text.
        case sending(bytesSent: Int, totalBytes: Int)
        /// The laptop's own HELLO name, for "Saved on <name>".
        case succeeded(String)
        /// The laptop's `reason`, or a local one ("Not connected to a computer.").
        case failed(String)
    }

    @Published private(set) var sendState: SendState = .idle

    /// TODO (126): what "Save to Photos" is doing, once there is a file to save. Beside `sendState`
    /// for the same reason it is: it only ever applies on top of `.finished`, so it is not a `Phase`
    /// case every other switch over `Phase` would have to grow an arm for.
    enum PhotosState: Equatable {
        case idle
        case saving
        case saved
        /// The artist has not allowed this app to add to Photos. The sheet says where to allow it.
        case denied
        /// The library refused the file; the string is the artist's sentence.
        case failed(String)
    }

    @Published private(set) var photosState: PhotosState = .idle

    /// The frames the current or last export covers — for the sheet's caption and for a test.
    private(set) var frames: ClosedRange<Int>?

    /// The document being exported. **Weak, and a `nil` here is a *cancellation* rather than a
    /// failure**: the document went away, so there is nobody left to hand a file to and the walk
    /// stops exactly as `cancel()` stops it.
    ///
    /// ## It was `unowned`, and that was a live crash rather than a tightening
    ///
    /// `start` dispatches a `Task` that outlives the sheet. `ExportSheet.onDisappear` calls
    /// `cancel()`, which only *asks* the walk to stop — a `withCheckedContinuation` is not
    /// interrupted by cancellation, so a task suspended inside `offMain` runs to the end of whatever
    /// it is doing first, and `MovieWriter.finish()` on a long document is seconds of that.
    /// `ContentView` holds the `CanvasManager` in a `@State` it **replaces** on `openProject` and
    /// `startNewProject`, which is two taps from the sheet the artist just dismissed; that drops the
    /// last strong reference, and the unwinding task then reads it in `endFocus`. MEASURED
    /// 2026-09-03 as `swift_abortRetainUnowned` in `endFocus` ← `run` ← `start`'s closure, taking
    /// the whole process down — which on the artist's iPad is the app disappearing while they
    /// export.
    ///
    /// ## Strong is the other answer, and it is the wrong one here
    ///
    /// An export that retained the document would keep every cel, the bake store's bookkeeping and a
    /// 96 MiB decoded ring resident after the artist closed it — on the device this whole feature
    /// exists to fit inside (§2, §3.5). It would also invert the ownership the rest of the feature
    /// is built on: `FrameBaker.manager` is weak, and says so, *"because `CanvasManager` owns this"*.
    private weak var manager: CanvasManager?

    let workQueue = DispatchQueue(label: "com.paintapp.FrameExportSession", qos: .userInitiated)
    private(set) var task: Task<Void, Never>?

    /// How long one wait for the baker may go with **no frame anywhere** finishing before the export
    /// gives up. Generous on purpose: one frame of a hundred-layer document at 4096² is seconds of
    /// compositing, so this is not a performance bound. The case it exists for is a baker that is
    /// suspended, torn down, or without a canvas and will never answer at all.
    var bakeTimeout: TimeInterval = 45

    /// Makes the container each video export writes into — the platform's (`AppleMovieWriter`) unless a test
    /// hands in its own (FILM_AND_SOUND.md §5: the export names only the `MovieWriter` protocol).
    private let makeMovieWriter: () -> any MovieWriter

    init(manager: CanvasManager, makeMovieWriter: @escaping () -> any MovieWriter = { AppleMovieWriter() }) {
        self.manager = manager
        self.makeMovieWriter = makeMovieWriter
    }

    // MARK: - Entry points

    /// Exports the animation as H.264 in `.mp4` (§3.9).
    func exportVideo() { start(.video) }

    /// Exports one frame as a PNG. `frame` defaults to the playhead.
    func exportFrame(_ frame: Int? = nil) { start(.frame(frame ?? manager?.currentFrame ?? 0)) }

    /// STREAM.md §5.8 — sends the finished export to whatever laptop is connected. A no-op while
    /// nothing is finished, while a send is already running (a second tap is ignored, not queued),
    /// or while no client is connected (the sheet already disables the button then, but this is the
    /// real guard `StreamFileSendLogicTests` drives).
    func sendToComputer() {
        guard case .finished(let file) = phase else { return }
        let url = file.url
        if case .sending = sendState { return }
        guard let manager else {
            sendState = .failed("No document is open on the iPad")
            return
        }
        let coordinator = manager.streamCoordinator
        guard let endpoint = coordinator.connectedEndpointForSending,
              let client = coordinator.client(for: endpoint) else {
            sendState = .failed("Not connected to a computer.")
            return
        }
        let kind = FrameExport.Kind(pathExtension: url.pathExtension).rawValue
        sendState = .sending(bytesSent: 0, totalBytes: 0)
        client.sendFile(url: url, kind: kind, onProgress: { [weak self] sent, total in
            guard let self, case .finished(let current) = self.phase, current === file,
                  case .sending = self.sendState else { return }
            self.sendState = .sending(bytesSent: sent, totalBytes: total)
        }, completion: { [weak self] outcome in
            guard let self, case .finished(let current) = self.phase, current === file,
                  case .sending = self.sendState else { return }
            if outcome.ok {
                self.sendState = .succeeded(client.remoteName ?? endpoint.host)
            } else {
                self.sendState = .failed(outcome.reason ?? "Could not send the file.")
            }
        })
    }

    /// TODO (126) — puts the finished export in the Photos library, so it is in the camera roll and
    /// in whatever syncs the camera roll (Google Photos) without a trip through the share sheet. A
    /// no-op while nothing is finished or while a save is already running.
    ///
    /// Authorization and library access stay in the destination: the sheet passes
    /// `PhotoLibraryDestination`, while tests supply a held destination without using Photos.
    func saveToPhotos(using destination: any PhotosDestination) {
        guard case .finished(let file) = phase, photosState != .saving else { return }
        let url = file.url
        photosState = .saving
        let kind = FrameExport.Kind(pathExtension: url.pathExtension)
        Task { [weak self] in
            let result = await destination.save(url, as: kind)
            guard let self, case .finished(let current) = self.phase, current === file,
                  self.photosState == .saving else { return }
            switch result {
            case .saved: self.photosState = .saved
            case .denied: self.photosState = .denied
            case .failed(let sentence): self.photosState = .failed(sentence)
            }
        }
    }

    /// UIKit owns the copied completion until the selected activity ends or is canceled.
    /// Capture the file independently of the sheet/session, without retaining the controller back.
    static func shareController(for file: FrameExportFile,
                                onCompletion: @escaping () -> Void) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            withExtendedLifetime(file) { onCompletion() }
        }
        return controller
    }

    /// The document, or the cancellation that its absence means. See `manager`.
    ///
    /// **Read afresh at every use rather than hoisted into a local for the length of the walk**,
    /// because a local is a strong reference and holding one across the export would be the retain
    /// this property is weak in order to avoid.
    private func liveDocument() throws -> CanvasManager {
        guard let manager else { throw CancellationError() }
        return manager
    }

    /// Abandons whatever is running and puts the baker back on the artist's playhead.
    func cancel() {
        task?.cancel()
        task = nil
        endFocus()
        if phase.isRunning { phase = .idle }
    }

    /// Clears a finished or failed result so the sheet can be used again.
    func reset() {
        cancel()
        phase = .idle
        sendState = .idle
        photosState = .idle
    }

    private func start(_ product: Product) {
        guard !phase.isRunning else { return }
        task?.cancel()
        // No document is nothing to export, and it is the honest sentence for it. Unreachable from
        // the sheet, which holds the manager itself; here so that `manager` being weak costs no
        // force-unwrap.
        guard let manager else {
            phase = .failed(Failure.nothingToExport.sentence)
            return
        }
        let range: ClosedRange<Int>?
        switch product {
        case .video:
            range = FrameExport.frameRange(playbackStart: manager.playbackStartFrame,
                                           playbackEnd: manager.playbackEndFrame,
                                           contentEndFrame: manager.contentEndFrame)
        case .frame(let frame):
            // One frame goes through the same clamp, so a playhead parked out past the end of the
            // scene cannot ask for a frame `BakeQueue` would silently refuse to hold — which is a
            // wait that never ends rather than an error.
            range = FrameExport.frameRange(playbackStart: frame, playbackEnd: frame,
                                           contentEndFrame: manager.contentEndFrame)
        }
        guard let range else {
            phase = .failed(Failure.nothingToExport.sentence)
            return
        }
        frames = range
        sendState = .idle
        photosState = .idle
        phase = .baking(done: 0, total: range.count)
        task = Task { [weak self] in await self?.run(product, range) }
    }

    // MARK: - The walk

    private func run(_ product: Product, _ range: ClosedRange<Int>) async {
        do {
            let file = try await produce(product, range)
            guard !Task.isCancelled else { return }
            endFocus()
            phase = .finished(file)
        } catch {
            // cancel() already released this run's wait and focus. A replacement may own them now.
            guard !Task.isCancelled else { return }
            endFocus()
            switch error {
            case is CancellationError: phase = .idle // The weak document vanished without cancel().
            case let failure as MovieWriteFailure: phase = .failed(Self.sentence(for: failure))
            case let failure as Failure: phase = .failed(failure.sentence)
            default: phase = .failed(error.localizedDescription)
            }
        }
    }

    private func produce(_ product: Product, _ range: ClosedRange<Int>) async throws -> FrameExportFile {
        switch product {
        case .frame:
            let frame = range.lowerBound
            let decoded = try await bakedFrame(frame, within: range, index: 0, of: 1)
            phase = .writing(done: 0, total: 1)
            let cut = try delivered(of: decoded, includingPadding: includePadding)
            let stem = FrameExport.safeStem(try liveDocument().projectName) + "-frame-\(frame)"
            let file = try outputFile(stem: stem, pathExtension: "png")
            try await offMain {
                guard let picture = decoded.cropped(to: cut), let png = FrameExport.pngData(picture) else {
                    throw Failure.unreadableFrame(frame)
                }
                do { try png.write(to: file.url, options: .atomic) }
                catch { throw Failure.couldNotWrite(error.localizedDescription) }
            }
            phase = .writing(done: 1, total: 1)
            return file

        case .video:
            let total = range.count
            let file = try outputFile(stem: FrameExport.safeStem(try liveDocument().projectName),
                                      pathExtension: "mp4")
            let fps = try liveDocument().fps
            let includingPadding = includePadding
            var writer: (any MovieWriter)?
            for (index, frame) in range.enumerated() {
                try Task.checkCancellation()
                let decoded = try await bakedFrame(frame, within: range, index: index, of: total)
                phase = .writing(done: index, total: total)
                let cut = try delivered(of: decoded, includingPadding: includingPadding)
                if writer == nil {
                    // **The movie's size is the first baked frame's own size**, cut the way every
                    // frame is cut — never a second computation of what the knob means. §2.8 makes
                    // the export the knob's resolution, and the store's pixels already *are* that;
                    // recomputing it here would be a second account of one number, which is how the
                    // two come to differ.
                    let format = MovieFormat(width: Int(cut.width.rounded()), height: Int(cut.height.rounded()), frameRate: max(fps, 1),
                                             sound: nil)
                    let opened = makeMovieWriter()
                    try await offMain { try opened.begin(writingTo: file.url, format: format) }
                    writer = opened
                }
                guard let live = writer else { throw Failure.couldNotWrite("The movie would not open.") }
                try await offMain {
                    guard let picture = decoded.cropped(to: cut) else { throw Failure.unreadableFrame(frame) }
                    try live.appendFrame(picture, at: index)
                }
            }
            guard let live = writer else { throw Failure.nothingToExport }
            try await offMain { try live.finish() }
            phase = .writing(done: total, total: total)
            return file
        }
    }

    /// The part of a baked frame this export hands on — `CanvasManager.exportRect`, read against the
    /// frame's own pixel size so it is the knob's resolution that decides where the artwork's edge
    /// falls, exactly as it did when the baker laid the paper down.
    private func delivered(of decoded: DecodedFrame, includingPadding: Bool) throws -> CGRect {
        try liveDocument().exportRect(renderedInto: CGSize(width: decoded.width, height: decoded.height),
                                      includingPadding: includingPadding)
    }

    /// A decode allocation refusal is terminal for this export attempt. Asking the baker cannot
    /// repair a valid file whose decoded buffer does not fit, and would only repeat dedupe progress.
    static func frame(from read: FrameBakeStore.ReadResult, at frame: Int) throws -> DecodedFrame? {
        switch read {
        case .decoded(let decoded): return decoded
        case .unavailable: return nil
        case .allocationRefused: throw Failure.readAllocationRefused(frame: frame)
        }
    }

    /// One frame's pixels out of the store, waiting on the baker for as long as it takes.
    ///
    /// **The key is minted fresh every round rather than remembered**, which is §3.3's rule for the
    /// display path and is load-bearing here for the same reason: an edit that lands while an
    /// export is waiting moves the key, and a remembered one would name a file holding the picture
    /// from before the edit. A mint is O(layers) with no pixel work.
    private func bakedFrame(_ frame: Int, within range: ClosedRange<Int>,
                            index: Int, of total: Int) async throws -> DecodedFrame {
        var requested = false
        var deadlines = 0
        while true {
            try Task.checkCancellation()
            // A document that has gone away throws `CancellationError` here, which is exactly what
            // it is: nobody is waiting for this file any more. See `manager`.
            let baker = try liveDocument().frameBaker
            guard let key = baker.currentKey(atFrame: frame) else { throw Failure.noCanvas }
            let store = baker.store
            // No phase is published on the way out, and that is the counterpart to `fraction`'s
            // rule that `done` counts frames *complete*: this frame is baked and not yet written,
            // which is the state `produce`'s `.writing(done: index, …)` on the very next line says.
            // Claiming `index + 1` here would be claiming a frame that has not been written.
            let read = try await offMain({ store.read(key) })
            if let decoded = try Self.frame(from: read, at: frame) { return decoded }
            // The baker tried this frame and gave up on it. `finish` marks a failed frame clean and
            // forgets its key, so "not pending and unrecorded, *after* we asked" is exactly that
            // state — and it is the one thing that must never be waited on forever.
            if requested, !baker.bakeQueue.isPending(frame), baker.keyByFrame[frame] == nil {
                throw Failure.bakeFailed(frame: frame, reason: baker.lastWriteFailure)
            }
            phase = .baking(done: index, total: total)
            baker.requestExport(frame: frame, within: range)
            requested = true
            if await waitForBakeProgress() {
                deadlines = 0
            } else {
                deadlines += 1
                // Two consecutive waits in which nothing anywhere finished: the baker is not
                // running, and no number of further rounds will change that.
                if deadlines >= 2 { throw Failure.bakeStalled(frame: frame) }
            }
        }
    }

    // MARK: - Waiting

    private var pendingWait: CheckedContinuation<Bool, Never>?
    private var waitGeneration = 0

    /// Suspends until any frame finishes baking, or until `bakeTimeout`. True if a frame finished.
    ///
    /// **Any frame, not this one.** A finish is the signal that the loop went round; the caller
    /// re-checks the store rather than trusting the frame number, which it has to, because a hold
    /// resolves many frames to one file — so baking frame 3 can be what makes frame 6 readable.
    private func waitForBakeProgress() async -> Bool {
        // No document is no baker to wait on. False rather than a throw because the caller's next
        // round throws for it, in the one place that decides what a missing document means.
        guard let baker = manager?.frameBaker else { return false }
        waitGeneration += 1
        let generation = waitGeneration
        let timeout = bakeTimeout
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            pendingWait = continuation
            baker.observeFrameFinished(self) { [weak self] _, readiness in
                guard readiness == .baked else { return }
                self?.resumeWait(generation: generation, finished: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                MainActor.assumeIsolated { self?.resumeWait(generation: generation, finished: false) }
            }
        }
    }

    private func resumeWait(generation: Int, finished: Bool) {
        guard generation == waitGeneration, let continuation = pendingWait else { return }
        pendingWait = nil
        waitGeneration += 1
        manager?.frameBaker.stopObservingFrameFinished(self)
        continuation.resume(returning: finished)
    }

    /// Releases the baker back to the artist's playhead and unblocks anything still suspended.
    private func endFocus() {
        resumeWait(generation: waitGeneration, finished: false)
        // **The crash site.** This runs on every path out of `run`, including the one an unwinding
        // task takes after `cancel()` — long after the sheet is gone, and possibly after the
        // document with it. A document that has gone away has no baker to hand back to, and there
        // is nothing to put right: `FrameBaker` died with its owner, taking the focus with it.
        guard let baker = manager?.frameBaker else { return }
        baker.stopObservingFrameFinished(self)
        baker.endExport()
    }

    // MARK: - Off the main actor

    /// Runs `body` on the export's own queue and comes back. **Every canvas-area step goes through
    /// this** — the LZ4 decode, the premultiply arithmetic, the encoder — because §3.1's rule is
    /// that nothing proportional to canvas area runs on the main thread, and an export is that work
    /// several hundred times over.
    @discardableResult
    private nonisolated func offMain<T>(_ body: @escaping () throws -> T) async throws -> T {
        let result: T = try await withCheckedThrowingContinuation { continuation in
            workQueue.async {
                do { continuation.resume(returning: try body()) }
                catch { continuation.resume(throwing: error) }
            }
        }
        // A continuation waits for owed I/O even after cancellation. Fence its later publications.
        try Task.checkCancellation()
        return result
    }

    // MARK: - Failures

    enum Failure: Error, Equatable {
        case nothingToExport
        case noCanvas
        case unreadableFrame(Int)
        case readAllocationRefused(frame: Int)
        case bakeFailed(frame: Int, reason: FrameBakeStore.WriteFailure?)
        case bakeStalled(frame: Int)
        case couldNotWrite(String)

        var sentence: String {
            switch self {
            case .nothingToExport:
                return "There is nothing to export — this document has no frames yet."
            case .noCanvas:
                return "This document has no canvas size yet, so there is nothing to render."
            case .unreadableFrame(let frame):
                return "Frame \(frame + 1) could not be read back from the render cache."
            case .readAllocationRefused(let frame):
                return "There is not enough memory to read frame \(frame + 1). "
                     + "Lower the Render Resolution and try again."
            case .bakeFailed(let frame, let reason):
                switch reason {
                case .exceedsCeiling:
                    return "Frame \(frame + 1) is too large for the render cache. "
                         + "Lower the Render Resolution and try again."
                case .couldNotWrite:
                    return "Frame \(frame + 1) could not be saved — the device may be out of space."
                case .notAdmitted:
                    return "There is not enough memory to save frame \(frame + 1) right now. Try again."
                case .unreadableImage, .malformedKey, .none:
                    return "Frame \(frame + 1) could not be rendered."
                }
            case .bakeStalled(let frame):
                return "Rendering frame \(frame + 1) did not finish. Close this and try again."
            case .couldNotWrite(let detail):
                return "The file could not be written: \(detail)"
            }
        }
    }

    private static func sentence(for failure: MovieWriteFailure) -> String {
        switch failure {
        case .couldNotStart(let detail):
            return "The video encoder refused this size. \(detail) "
                 + "Lower the Render Resolution and try again."
        case .couldNotAppend(let frame):
            return "Frame \(frame + 1) would not encode."
        case .couldNotAppendSound:
            return "The sound would not encode."
        case .stalled:
            return "The video encoder stopped answering. Close this and try again."
        case .wrongFrameSize(let expected, let got):
            return "The frame size changed mid-export (\(Int(expected.width))×\(Int(expected.height)) "
                 + "then \(Int(got.width))×\(Int(got.height))). Try again without editing while it runs."
        case .couldNotFinish(let detail):
            return "The video could not be finished: \(detail)"
        case .noPixelBuffer:
            return "The video encoder would not accept this frame size."
        }
    }

    // MARK: - Where the file goes

    /// Overridable so logic tests write into their own temp directory instead of the app's.
    nonisolated(unsafe) static var outputDirectoryOverride: URL?

    private func outputFile(stem: String, pathExtension: String) throws -> FrameExportFile {
        do {
            return try FrameExportFile(root: Self.outputDirectoryOverride ?? FileManager.default.temporaryDirectory,
                                       stem: stem, pathExtension: pathExtension)
        } catch { throw Failure.couldNotWrite(error.localizedDescription) }
    }
}

// MARK: - The Photos library (TODO (126))

/// Where "Save to Photos" puts a finished export. The app's is `PhotoLibraryDestination`, which asks
/// for add-only access and writes the file as a new asset; `FrameExportSessionLogicTests` hands the
/// session one of its own, so the states the sheet shows are driven without a library or a prompt.
protocol PhotosDestination: Sendable {
    func save(_ file: URL, as kind: FrameExport.Kind) async -> PhotosSaveResult
}

enum PhotosSaveResult: Equatable {
    case saved
    /// Add-only access is refused or restricted — the artist said no once and the system will not
    /// ask again, so the only way back is Settings.
    case denied
    case failed(String)
}
