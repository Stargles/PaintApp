import XCTest
import AVFoundation
import Combine
import CoreGraphics
import ImageIO
import UIKit

/// RENDER.md §5 stage 6's pin on the **driver** — the `ObservableObject` the sheet drives.
///
/// `FrameExportLogicTests` owns the pure half: which frames the arithmetic picks, what the bytes
/// become, what an `AVAssetWriter` holds when it is read back. None of it touches
/// `FrameExportSession`, which is the loop that joins that arithmetic to the baker, and which is
/// where every way an export can go wrong actually lives. This file owns five things:
///
///  1. **§2.1, and it is the one this file exists for** — *"a background baker that composites
///     frames to disk, and an export that reads those files. Export re-renders nothing."*
///     `testExportingAWarmDocumentCompositesNothingAtAll` is that sentence as an executable claim,
///     counted with `CompositeProbe` rather than with a proxy for it.
///  2. **the frame walk** — that the movie holds the frames playback would show, in that order,
///     which is asserted off the pixels the movie decodes back rather than off a range value the
///     session also computed;
///  3. **the virtual playhead's hand-back** (§3.9, `FrameBaker.exportFocus`) — an export is a
///     scrub, so the session plants a focus and *must* give it back: on success, on cancel and on
///     failure alike, because a focus left behind leaves the baker ordering its work around a
///     playhead the artist is no longer standing on;
///  4. **the phases** — that the bar the sheet draws only ever runs forwards;
///  5. **the failures** — every one of them: the two that must not be a hang, and the one that was
///     a *crash* until this file was written. `testAnExportOutlivingItsDocumentStopsInsteadOfTaking-
///     TheProcessWithIt` is the pin on that, and it is the most valuable test here: an export task
///     unwinding after the artist has closed the document read an `unowned` `CanvasManager` and
///     aborted the process.
///
/// **Every "the focus was handed back" assertion is on a fixture where the focus was actually
/// planted**, which took arranging and is the whole reason `suspendedExport` exists below. On a
/// warm document `bakedFrame` finds its file on the first probe and never calls `requestExport` at
/// all, so `exportFocus` is nil at the end because it was never set — an assertion that would pass
/// with `endExport()` deleted from the shipped code. That is CLAUDE.md's "a green assertion is only
/// as good as its two operands", reached through the fixture rather than through the assertion.
///
/// Fixtures are on a temp `cachesDirectoryOverride` and a temp `outputDirectoryOverride`, force
/// `.coreGraphics` in `setUp` and restore `Compositor.defaultBackend` — not the literal — in
/// `tearDown`, for the reason `ChunkedCompositeLogicTests` writes out.
@MainActor
final class FrameExportSessionLogicTests: XCTestCase {

    private var caches: URL!
    private var outputs: URL!
    private var cancellables: Set<AnyCancellable> = []

    override func setUp() {
        super.setUp()
        Compositor.backend = .coreGraphics
        MaskResolver.clearCache()
        let temporary = FileManager.default.temporaryDirectory
        caches = temporary.appendingPathComponent("FrameExportSessionLogicTests-caches-" + UUID().uuidString,
                                                  isDirectory: true)
        outputs = temporary.appendingPathComponent("FrameExportSessionLogicTests-out-" + UUID().uuidString,
                                                   isDirectory: true)
        FrameBakeStore.cachesDirectoryOverride = caches
        FrameExportSession.outputDirectoryOverride = outputs
    }

    override func tearDown() {
        cancellables.removeAll()
        FrameBakeStore.cachesDirectoryOverride = nil
        FrameExportSession.outputDirectoryOverride = nil
        try? FileManager.default.removeItem(at: caches)
        try? FileManager.default.removeItem(at: outputs)
        Compositor.backend = Compositor.defaultBackend
        MaskResolver.clearCache()
        CompositeProbe.end()
        super.tearDown()
    }

    // MARK: - Fixtures

    /// The grey frame `frame` is painted. Distinct per frame and well clear of one H.264 BT.709
    /// round trip's error, so a decoded movie can say **which** frame it is holding rather than
    /// only how many — which is what turns "three frames came back" into "frames 1, 2 and 3 came
    /// back, in that order".
    private static func greyLevel(_ frame: Int) -> UInt8 { UInt8(40 + frame * 35) }

    /// A document whose every frame is a **different flat grey**, one one-frame cel per frame.
    ///
    /// Different pictures, for `FrameBakerLogicTests`' reason — a document made of holds resolves
    /// many frames to one file by design (§3.3), so it cannot count frames. Flat rather than a
    /// rectangle, because the movie is read back a pixel at a time and a flat frame makes any pixel
    /// the right one to read.
    private func greyDocument(frames: Int) -> CanvasManager {
        let manager = CanvasFixture.manager(layerCount: 1)
        CanvasFixture.setCelLayout(manager, layerIndex: 0, (0..<frames).map { (start: $0, length: 1) })
        for frame in 0..<frames {
            let level = CGFloat(Self.greyLevel(frame)) / 255
            CanvasFixture.setBakedContent(
                manager, layerIndex: 0, frame: frame,
                CanvasFixture.solidImage(UIColor(white: level, alpha: 1),
                                         rect: CGRect(origin: .zero, size: CanvasFixture.canvasSize)))
        }
        return manager
    }

    /// Bakes the whole document, so the export that follows is the warm case: every frame already
    /// has its file and the export is a walk over the store.
    private func warm(_ manager: CanvasManager) async {
        let baker = manager.frameBaker
        baker.noteDocumentChanged()
        await drain(baker)
    }

    /// Runs the baker to a stop. `onIdle` is the loop's own "nothing left", so waiting on it waits
    /// on exactly the thing under test rather than on a second, test-only spelling of the loop.
    private func drain(_ baker: FrameBaker, timeout: TimeInterval = 60) async {
        var settled = false
        let idle = expectation(description: "the bake queue drains and the loop stops")
        baker.onIdle = {
            guard !settled else { return }
            settled = true
            idle.fulfill()
        }
        baker.kick()
        await fulfillment(of: [idle], timeout: timeout)
        baker.onIdle = nil
    }

    /// Polls until the session stops running, and answers with the phase it stopped in.
    @discardableResult
    private func settle(_ session: FrameExportSession, timeout: TimeInterval = 120,
                        until predicate: (FrameExportSession.Phase) -> Bool = { !$0.isRunning })
        async -> FrameExportSession.Phase {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate(session.phase) { return session.phase }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        return session.phase
    }

    /// Gives a cancelled export's task the turns of the main actor it needs to unwind, so that what
    /// it does on the way out happens **inside** the test rather than after it.
    private func unwind() async {
        for _ in 0..<3 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    /// Polls an arbitrary condition. The export's own work is a `Task` on this actor, so sleeping
    /// here is what lets it run.
    private func settle(until predicate: () -> Bool, timeout: TimeInterval = 30) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return true }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        return predicate()
    }

    /// **An export stopped at the moment it has planted its virtual playhead and can go no
    /// further**, which is the only state from which "the focus was handed back" is a claim about
    /// anything.
    ///
    /// `isSuspended` is what stops it: the loop is held (§3.6 — it suspends the *loop*, it does not
    /// discard the request), so `requestExport` sets `exportFocus` and marks the frame and then
    /// nothing bakes. The caller either releases the baker and lets the export finish, or cancels.
    private func suspendedExport(_ manager: CanvasManager, timeout: TimeInterval = 10)
        async -> (session: FrameExportSession, baker: FrameBaker) {
        let baker = manager.frameBaker
        baker.isSuspended = true
        let session = FrameExportSession(manager: manager)
        session.bakeTimeout = timeout
        session.exportVideo()
        let planted = await settle(until: { baker.exportFocus != nil })
        XCTAssertTrue(planted,
                      "PREMISE: a blocked export has to ask the baker for the frame it is stuck on, "
                      + "or nothing below is a statement about handing the focus back.")
        return (session, baker)
    }

    // MARK: - §2.1: an export re-renders nothing

    /// **RENDER §2.1, as an executable claim.**
    ///
    /// > *"A background baker that composites frames to disk, and an export that reads those files.
    /// > Export re-renders nothing."*
    ///
    /// The whole of stages 1–5 exists so that this number is zero. `CompositeProbe` counts calls to
    /// `Compositor.composite` and therefore counts **chunks, not frames** (CLAUDE.md), which is
    /// exactly why the assertion here is zero rather than an arithmetic on the frame count: zero is
    /// the one figure that means the same thing under any chunking.
    ///
    /// **The frame count is what stops the zero being vacuous.** An export that fell over
    /// immediately, or wrote an empty movie, would also composite nothing; the four frames read back
    /// out of the file say the zero was earned by a walk that delivered.
    func testExportingAWarmDocumentCompositesNothingAtAll() async throws {
        let manager = greyDocument(frames: 4)
        await warm(manager)
        XCTAssertEqual(manager.frameBaker.bakedCount, 4, "Setup: every frame is on disk already.")

        let session = FrameExportSession(manager: manager)
        CompositeProbe.begin()
        session.exportVideo()
        let phase = await settle(session)
        let composited = CompositeProbe.end().count

        guard case .finished(let exportedUrl) = phase else {
            return XCTFail("The export must finish, and it stopped at \(phase).")
        }
        let url = exportedUrl.url
        XCTAssertEqual(composited, 0,
                       "§2.1: an export reads the bake. A composite here is the export re-rendering "
                       + "a frame the store already holds.")
        let levels = try await Self.greyLevels(of: url)
        XCTAssertEqual(levels.count, 4,
                       "…and it delivered every frame, so the zero above is a walk that read files "
                       + "rather than an export that did nothing.")

        // …and the session can be used again, which is the sheet's "Export Something Else".
        session.reset()
        XCTAssertEqual(session.phase, .idle)
    }

    func testARejectedDisposableBakeIsRebuiltAndExportsItsDrawnPNG() async throws {
        let manager = greyDocument(frames: 1)
        await warm(manager)
        let baker = manager.frameBaker
        let key = try XCTUnwrap(baker.keyByFrame[0])
        let expected = try XCTUnwrap(baker.store.loadDecoded(key))
        baker.ring.removeAll()
        try Data([0x50]).write(to: baker.store.url(for: key))
        // Store recovery is asserted before export: a hanging export is not this test's primary
        // corruption oracle. The baker test independently pins one-request drawn recovery.
        XCTAssertNil(baker.store.loadDecoded(key))
        XCTAssertFalse(baker.store.contains(key))
        XCTAssertFalse(baker.isBaked(atFrame: 0))

        let session = FrameExportSession(manager: manager)
        CompositeProbe.begin()
        session.exportFrame(0)
        let phase = await settle(session)
        let count = CompositeProbe.end().count
        guard case .finished(let exportedUrl) = phase else {
            session.cancel()
            return XCTFail("The repaired cache must export its PNG; stopped at \(phase).")
        }
        let url = exportedUrl.url
        XCTAssertEqual(count, 1, "The shared baker regenerates the missing frame once.")
        XCTAssertTrue(baker.isBaked(atFrame: 0))
        XCTAssertEqual(baker.keyByFrame[0], key)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let pixels = try XCTUnwrap(FrameBakeStore.bgraBytes(image))
        XCTAssertEqual(pixels.bytes, Array(expected.pixels), "The exported PNG holds the actual repaired drawing.")
        XCTAssertEqual(Array(pixels.bytes.prefix(4)), [40, 40, 40, 255])
    }

    func testDecodeAllocationRefusalIsTerminalAndKeepsTheReadableBakeIntact() async throws {
        let manager = greyDocument(frames: 1)
        await warm(manager)
        let baker = manager.frameBaker
        let key = try XCTUnwrap(baker.keyByFrame[0])
        let readable = try XCTUnwrap(baker.store.loadDecoded(key))
        let bytes = baker.store.totalBytes
        let reads = baker.store.fileReadCount
        CompositeProbe.begin()
        // Exercise the exact typed decision the export read calls. A real malloc failure is not
        // forced: the result is a value, so the terminal decision needs no allocation stress.
        XCTAssertThrowsError(try FrameExportSession.frame(from: .allocationRefused, at: 0)) { error in
            XCTAssertEqual(error as? FrameExportSession.Failure, .readAllocationRefused(frame: 0))
        }
        XCTAssertNil(try FrameExportSession.frame(from: .unavailable, at: 0))
        let delivered = try XCTUnwrap(FrameExportSession.frame(from: .decoded(readable), at: 0))
        XCTAssertEqual(delivered.pixels, readable.pixels)
        XCTAssertEqual(CompositeProbe.end().count, 0)
        XCTAssertEqual(baker.store.fileReadCount, reads, "The terminal decision neither rereads nor waits on a bake.")
        XCTAssertEqual(baker.store.totalBytes, bytes)
        XCTAssertTrue(baker.store.contains(key))
        XCTAssertTrue(baker.isBaked(atFrame: 0))
        XCTAssertNil(baker.exportFocus)
        XCTAssertEqual(baker.bakeQueue.pendingCount, 0)
        XCTAssertEqual(baker.store.loadDecoded(key)?.pixels, readable.pixels,
                       "Allocation refusal is not damage: the valid cached drawing survives.")
    }

    // MARK: - The walk

    /// **The movie holds the frames pressing play would show, in that order** — and it says so in
    /// pixels rather than in the range the session also computed.
    ///
    /// Loop markers are intent (§3.9): an artist who set them said *this is my shot*. Six frames are
    /// laid out and marked 1…3, so the file must be three frames long **and start at frame 1's own
    /// grey**. A walk that took the whole scene would be six frames; one that walked the right
    /// count from the wrong place would be three frames of the wrong greys; one that walked it
    /// backwards would be the right greys in the wrong order. Only reading the pixels back
    /// separates those three from the right answer.
    func testTheVideoHoldsTheFramesPlaybackWouldShowInTheOrderItWouldShowThem() async throws {
        let manager = greyDocument(frames: 6)
        manager.loopStartFrame = 1
        manager.loopEndFrame = 3
        XCTAssertEqual(manager.playbackStartFrame, 1, "Setup: the markers are what playback reads.")
        XCTAssertEqual(manager.playbackEndFrame, 3)
        await warm(manager)

        let session = FrameExportSession(manager: manager)
        session.exportVideo()
        let phase = await settle(session)
        guard case .finished(let exportedUrl) = phase else {
            return XCTFail("The export must finish, and it stopped at \(phase).")
        }
        let url = exportedUrl.url
        XCTAssertEqual(session.frames, 1...3, "The session covers the marked shot and nothing else.")

        let levels = try await Self.greyLevels(of: url)
        XCTAssertEqual(levels.count, 3, "Three marked frames are three frames of video.")
        for (index, frame) in (1...3).enumerated() {
            XCTAssertEqual(Double(levels[index]), Double(Self.greyLevel(frame)), accuracy: 16,
                           "Video frame \(index) must be the document's frame \(frame).")
        }
    }

    /// **The export writes through the `MovieWriter` it is handed** (FILM_AND_SOUND.md §5, F2): a silent movie
    /// at the document's rate, every frame of the walk in order, then closed.
    /// The session names only the protocol, so another platform's writer drops in here.
    func testTheVideoIsWrittenThroughTheMovieWriterItIsHanded() async throws {
        let manager = greyDocument(frames: 3)
        await warm(manager)
        let writer = FakeMovieWriter()
        let session = FrameExportSession(manager: manager, makeMovieWriter: { writer })
        session.exportVideo()
        let phase = await settle(session)
        guard case .finished = phase else { return XCTFail("The export must finish, and it stopped at \(phase).") }
        let format = try XCTUnwrap(writer.format, "The movie is begun before a frame is appended.")
        XCTAssertEqual(format.frameRate, manager.fps, "The document's rate.")
        XCTAssertNil(format.sound, "A single-shot export is silent until F8 gives it the shot's sound.")
        XCTAssertGreaterThan(format.width, 0, "The size is the cut's (pinned against a real file by the padding test).")
        XCTAssertGreaterThan(format.height, 0)
        XCTAssertEqual(writer.frameIndices, [0, 1, 2], "Every frame of the walk, in order.")
        XCTAssertTrue(writer.finished, "The movie is closed before the file is handed on.")
    }

    /// A writer that refuses the movie fails the export with the encoder's sentence — never a silent
    /// downscale or a hang (RENDER §2.12).
    func testAMovieWriterThatRefusesTheSizeFailsTheExportSayingSo() async throws {
        let manager = greyDocument(frames: 2)
        await warm(manager)
        let session = FrameExportSession(manager: manager, makeMovieWriter: { RefusingMovieWriter() })
        session.exportVideo()
        let phase = await settle(session)
        guard case .failed(let sentence) = phase else { return XCTFail("The export must fail, and it is \(phase).") }
        XCTAssertTrue(sentence.hasPrefix("The video encoder refused this size."), sentence)
    }

    /// One frame as a PNG, and **that** frame: `exportFrame(_:)` takes a frame number and the
    /// argument has to reach the file. The picture is the proof — a session that exported the
    /// playhead's frame instead would write a valid PNG of the wrong drawing, with no error
    /// anywhere.
    ///
    /// The size is derived from `liveCompositeSize` rather than written out, because §2.8 makes the
    /// export the Render Resolution knob's size and there is one account of that number.
    func testExportingOneFrameWritesThatFramesPNGAndCompositesNothing() async throws {
        let manager = greyDocument(frames: 4)
        await warm(manager)
        manager.currentFrame = 0

        let session = FrameExportSession(manager: manager)
        CompositeProbe.begin()
        session.exportFrame(2)
        let phase = await settle(session)
        let composited = CompositeProbe.end().count

        guard case .finished(let exportedUrl) = phase else {
            return XCTFail("The export must finish, and it stopped at \(phase).")
        }
        let url = exportedUrl.url
        XCTAssertEqual(composited, 0, "§2.1 covers the image path as well as the video one.")
        XCTAssertEqual(url.pathExtension, "png")
        XCTAssertTrue(url.lastPathComponent.contains("-frame-2"),
                      "The file names the frame it holds (\(url.lastPathComponent)).")

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let expected = manager.liveCompositeSize(of: manager.renderTree(atFrame: 2),
                                                 canvasSize: CanvasFixture.canvasSize)
        XCTAssertEqual(CGSize(width: image.width, height: image.height), expected,
                       "The PNG is the baked frame's own pixels, so it is the knob's size (§2.8).")

        let level = try XCTUnwrap(Self.firstGrey(image))
        XCTAssertEqual(Double(level), Double(Self.greyLevel(2)), accuracy: 2,
                       "PNG is lossless, so frame 2's grey must come back as itself — reading "
                       + "\(Self.greyLevel(0)) here is the playhead's frame written instead.")
    }

    func testAnOutOfSceneFrameExportWritesTheClampedFramesPictureAndFilename() async throws {
        for (requested, expectedFrame) in [(12, 2), (-4, 0)] {
            let manager = greyDocument(frames: 3)
            let baker = manager.frameBaker
            let key = try XCTUnwrap(baker.currentKey(atFrame: expectedFrame))
            XCTAssertFalse(baker.store.contains(key),
                           "PREMISE: frame \(expectedFrame) must be baked for this cold export")
            let session = FrameExportSession(manager: manager)
            defer { session.cancel() }
            session.bakeTimeout = 1
            session.exportFrame(requested)
            let phase = await settle(session, timeout: 15)
            guard case .finished(let file) = phase else {
                return XCTFail("A cold out-of-scene request \(requested) must finish with the clamped frame; stopped at \(phase).")
            }
            XCTAssertTrue(file.url.lastPathComponent.hasSuffix("-frame-\(expectedFrame).png"),
                          "The PNG filename names the clamped frame actually exported")
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(file.url as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let level = try XCTUnwrap(Self.firstGrey(image))
            XCTAssertEqual(Double(level), Double(Self.greyLevel(expectedFrame)), accuracy: 2,
                           "The PNG holds the clamped scene-boundary drawing, not an out-of-scene blank")
            let baked = try XCTUnwrap(baker.store.loadDecoded(key))
            let pixels = try XCTUnwrap(FrameBakeStore.bgraBytes(image))
            XCTAssertEqual(pixels.bytes, Array(baked.pixels),
                           "The complete PNG pixels equal the baked clamped frame")
        }
    }

    // MARK: - The virtual playhead (§3.9)

    /// **A finished export hands the baker back to the artist's playhead.**
    ///
    /// The focus is a *substitution*: while it is set, every band of `BakeQueue`, the store's
    /// eviction distance and the ring's lookahead are all computed around the export's cursor
    /// instead of the artist's frame. Leaving it behind is not a leak that shows up as a crash — it
    /// is a baker that spends the rest of the session prebaking a range the artist has walked away
    /// from, with nothing anywhere to say why.
    ///
    /// **The fixture blocks the export first on purpose.** On a warm document the walk never calls
    /// `requestExport`, so `exportFocus` ends nil because it was never set, and the assertion below
    /// would hold with `endExport()` deleted. Here the focus is planted, checked, and only then is
    /// the baker released.
    func testAFinishedExportHandsTheBakerBackToTheArtistsPlayhead() async throws {
        let manager = greyDocument(frames: 3)
        let (session, baker) = await suspendedExport(manager)
        XCTAssertEqual(baker.exportFocus, FrameBaker.ExportFocus(frame: 0, range: 0...2),
                       "The virtual playhead stands on the frame the export is blocked on, and "
                       + "carries the export's own range rather than the document's loop markers.")
        XCTAssertTrue(baker.bakeQueue.isPending(0),
                      "…and it marks that frame, or band 1 has nothing to answer with.")

        baker.isSuspended = false
        baker.kick()
        let phase = await settle(session)
        guard case .finished = phase else {
            return XCTFail("The export must finish once the baker is released, and it stopped at \(phase).")
        }
        XCTAssertNil(baker.exportFocus,
                     "A finished export gives the baker back. It did not.")
        XCTAssertEqual(baker.bakedCount, 3,
                       "…and the frames it waited for were baked by the baker, which is the only "
                       + "thing in this design that composites.")
    }

    /// **Cancelling mid-walk stops the export and hands the baker back**, synchronously — the sheet
    /// calls this from `onDisappear`, so an artist who swipes the sheet away is back to drawing on
    /// the next line and the baker has to be back on their playhead by then.
    func testCancellingMidWalkStopsTheExportAndHandsTheBakerBack() async throws {
        let manager = greyDocument(frames: 4)
        let (session, baker) = await suspendedExport(manager)
        XCTAssertTrue(session.phase.isRunning, "PREMISE: there is something to cancel.")
        XCTAssertNotNil(baker.exportFocus)

        session.cancel()
        XCTAssertEqual(session.phase, .idle, "A cancelled export is idle, not failed.")
        XCTAssertNil(baker.exportFocus, "Cancel hands the baker back, on the line that cancels.")

        // And it stays cancelled: releasing the baker must not resurrect the walk.
        baker.isSuspended = false
        baker.kick()
        await drain(baker)
        XCTAssertEqual(session.phase, .idle, "A cancelled export does not finish later.")
        XCTAssertNil(baker.exportFocus)
    }

    /// Owed PNG I/O from a dismissed sheet must not release the reopened sheet's cold-frame focus.
    func testCancelledIOCannotPublishOrClearAReplacementExportsFocus() async throws {
        let manager = greyDocument(frames: 2)
        await warm(manager)
        let baker = manager.frameBaker
        baker.isSuspended = true
        defer { baker.isSuspended = false }
        let coldKey = try XCTUnwrap(baker.currentKey(atFrame: 1))
        try FileManager.default.removeItem(at: baker.store.url(for: coldKey))

        let old = FrameExportSession(manager: manager)
        let replacement = FrameExportSession(manager: manager)
        defer { old.cancel(); replacement.cancel() }
        let queue = old.workQueue
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let held = expectation(description: "old PNG queue is held before its write")
        var didHold = false
        var afterCancel = false
        var latePhases: [FrameExportSession.Phase] = []
        old.$phase.sink { phase in
            if afterCancel { latePhases.append(phase) }
            guard phase == .writing(done: 0, total: 1), !didHold else { return }
            didHold = true
            queue.async {
                held.fulfill()
                _ = release.wait(timeout: .now() + 30)
            }
        }.store(in: &cancellables)
        old.exportFrame(0)
        await fulfillment(of: [held], timeout: 30)
        let owed = try XCTUnwrap(old.task)
        XCTAssertTrue(old.phase.isRunning, "PREMISE: cancellation interrupts an actual export")
        old.cancel()
        afterCancel = true
        XCTAssertEqual(old.phase, .idle)

        replacement.exportFrame(1)
        let planted = await settle(until: { baker.exportFocus?.frame == 1 })
        XCTAssertTrue(planted, "PREMISE: the replacement is waiting for its missing frame")
        XCTAssertEqual(baker.exportFocus?.range, 1...1)
        XCTAssertTrue(replacement.phase.isRunning)
        release.signal()
        await owed.value

        XCTAssertTrue(latePhases.isEmpty, "Cancelled I/O published \(latePhases)")
        XCTAssertEqual(baker.exportFocus?.frame, 1, "The old unwind released the new sheet's focus")
        XCTAssertEqual(baker.exportFocus?.range, 1...1)
        XCTAssertTrue(replacement.phase.isRunning)
        baker.isSuspended = false
        baker.kick()
        let phase = await settle(replacement)
        guard case .finished(let exportedUrl) = phase else { return XCTFail("Replacement stopped at \(phase)") }
        let url = exportedUrl.url
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let grey = try XCTUnwrap(Self.firstGrey(image))
        XCTAssertEqual(Double(grey), Double(Self.greyLevel(1)), accuracy: 2,
                       "The replacement must deliver its requested drawing")
        XCTAssertNil(baker.exportFocus)
    }

    func testAVanishedDocumentEndsAnUncancelledExportAsIdle() async throws {
        var manager: CanvasManager? = greyDocument(frames: 1)
        weak var document = manager
        let session = FrameExportSession(manager: try XCTUnwrap(manager))
        session.exportFrame()
        let owed = try XCTUnwrap(session.task)
        manager = nil
        await owed.value
        XCTAssertNil(document, "PREMISE: the export did not retain its document")
        XCTAssertFalse(owed.isCancelled, "A vanished weak document is distinct from cancelling the Task")
        XCTAssertEqual(session.phase, .idle)
    }

    /// **An export that outlives its document stops, rather than taking the process with it.**
    ///
    /// This is not a fixture-lifetime nicety. `ExportSheet.onDisappear` calls `cancel()`, and
    /// `cancel()` only *asks*: a `withCheckedContinuation` is not interrupted by cancellation, so a
    /// walk suspended inside `offMain` runs to the end of whatever it is doing and only then unwinds
    /// through `run` into `endFocus`. `ContentView` holds the document in a `@State` it **replaces**
    /// on `openProject` and `startNewProject` — the artist swipes the sheet away, taps the gallery
    /// and taps a project, and the last strong reference to the `CanvasManager` the export was
    /// walking is gone while that unwind is still owed.
    ///
    /// With `manager` declared `unowned` that unwind aborted the process:
    /// `swift_abortRetainUnowned` ← `endFocus` ← `run` ← `start`'s closure, MEASURED 2026-09-03 in
    /// this suite's own first run, where it took the runner down and re-ran half the file. There is
    /// no assertion for "the process is still alive"; the test *is* the assertion, because the
    /// alternative is not a red line but a crash report.
    ///
    /// **The `ghost` check is what stops this being vacuous**: if anything still retained the
    /// document, the weak reference would still be live and this would exercise nothing.
    func testAnExportOutlivingItsDocumentStopsInsteadOfTakingTheProcessWithIt() async throws {
        var manager: CanvasManager? = greyDocument(frames: 3)
        weak var ghost = manager
        let baker = manager!.frameBaker            // outlives its owner; its own back-pointer is weak
        let session = FrameExportSession(manager: manager!)
        session.bakeTimeout = 10
        baker.isSuspended = true
        session.exportVideo()
        let planted = await settle(until: { baker.exportFocus != nil })
        XCTAssertTrue(planted, "PREMISE: the export is mid-walk, with an unwind owed to it.")

        session.cancel()                            // `ExportSheet.onDisappear`
        manager = nil                               // `ContentView.openProject`
        XCTAssertNil(ghost,
                     "PREMISE: the document really did go away, or the unwind below reads a live "
                     + "object and this test is about nothing.")

        await unwind()
        XCTAssertEqual(session.phase, .idle,
                       "The export stops the way a cancel stops it — there is nobody left to hand a "
                       + "file to.")
    }

    /// **A failed export hands the baker back too**, which is the arm that is easiest to leave out:
    /// the success path and the cancel path are both obvious, and a `catch` that forgot it would
    /// leave the baker following a dead export for the rest of the session.
    ///
    /// A baker that is suspended never answers, which is exactly the case `bakeTimeout` exists for —
    /// its own doc comment says so: *"a baker that is suspended, torn down, or without a canvas and
    /// will never answer at all."*
    func testAnExportTheBakerNeverAnswersFailsRatherThanWaitingForEverAndStillHandsItBack() async throws {
        let manager = greyDocument(frames: 3)
        let (session, baker) = await suspendedExport(manager, timeout: 0.25)

        let phase = await settle(session, timeout: 30)
        XCTAssertEqual(phase, .failed(FrameExportSession.Failure.bakeStalled(frame: 0).sentence),
                       "Two waits in which nothing anywhere finished is a baker that is not running.")
        XCTAssertNil(baker.exportFocus, "A failed export gives the baker back. It did not.")
        XCTAssertFalse(session.phase.isRunning)
    }

    /// **The frame the baker gave up on, which must not be a wait that never ends.**
    ///
    /// `finish` marks a failed frame clean and forgets its key, so *"not pending and unrecorded,
    /// after we asked"* is precisely that state — and it is the one condition under which the store
    /// will never fill and no number of further rounds will change it. Without that check the export
    /// spins until `bakeTimeout` twice over and reports a stall, which is the wrong sentence: the
    /// artist is told to try again when what they need to be told is that the disk refused.
    ///
    /// The disk is made to refuse by rooting the store under a path whose ancestor is a **file**, so
    /// `createDirectory` fails with `ENOTDIR` and every write returns `.couldNotWrite`. Nothing is
    /// mocked: this is `FrameBakeStore`'s real write path meeting a real filesystem error.
    func testAFrameTheBakerGaveUpOnFailsTheExportInsteadOfWaitingForEver() async throws {
        let blocker = caches.deletingLastPathComponent()
            .appendingPathComponent("FrameExportSessionLogicTests-blocked-" + UUID().uuidString)
        try Data("not a directory".utf8).write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        // Set before the manager exists: `frameBaker` is lazy and reads `defaultRoot` when it is
        // first touched, so a later override would not reach the store under test.
        FrameBakeStore.cachesDirectoryOverride = blocker.appendingPathComponent("caches", isDirectory: true)

        let manager = greyDocument(frames: 2)
        let session = FrameExportSession(manager: manager)
        session.bakeTimeout = 20
        session.exportVideo()
        let phase = await settle(session, timeout: 60)

        XCTAssertEqual(phase, .failed(FrameExportSession.Failure
            .bakeFailed(frame: 0, reason: .couldNotWrite).sentence),
                       "The store refused the write, so the artist is told about the disk — not "
                       + "told to try again, which is what a stall would have said.")
        XCTAssertGreaterThan(manager.frameBaker.failedCount, 0,
                             "PREMISE: the baker really did try and really did fail.")
        XCTAssertNil(manager.frameBaker.exportFocus)
    }

    // MARK: - The phases the sheet draws

    /// **The bar only ever runs forwards**, which is the property the sheet's own doc comment claims
    /// — *"the two phases share one bar, because from the artist's side they are one wait"* — and
    /// the one an artist can see is broken without knowing why.
    ///
    /// **A cold document, because that is the only place the two phases interleave.** The video loop
    /// is `bake frame, write frame, bake frame, write frame…`, not `bake everything, write
    /// everything`, so on a cold export the phase alternates all the way down and any formula that
    /// treats them as two consecutive halves of the export runs the bar backwards on every frame.
    /// A warm document never publishes a `.baking` phase after the first and cannot see it.
    ///
    /// Nothing is baked and nothing is swept here: every frame misses its first probe, so the
    /// alternation is guaranteed rather than raced for.
    func testTheProgressBarOnlyEverRunsForwards() async throws {
        let manager = greyDocument(frames: 3)
        let session = FrameExportSession(manager: manager)

        var seen: [FrameExportSession.Phase] = []
        session.$phase.sink { seen.append($0) }.store(in: &cancellables)

        session.exportVideo()
        let phase = await settle(session)
        guard case .finished = phase else {
            return XCTFail("The export must finish, and it stopped at \(phase).")
        }

        var baking = 0, writing = 0
        for entry in seen {
            switch entry {
            case .baking: baking += 1
            case .writing: writing += 1
            default: break
            }
        }
        XCTAssertGreaterThan(baking, 1,
                             "PREMISE: a cold export waits on the baker for every frame, so the "
                             + "phases interleave. Without that this test cannot see the defect.")
        XCTAssertGreaterThan(writing, 1, "PREMISE: and it writes each of them.")

        let fractions = seen.compactMap(\.fraction)
        XCTAssertGreaterThan(fractions.count, 3, "PREMISE: there is a bar to look at.")
        for (index, fraction) in fractions.enumerated() where index > 0 {
            XCTAssertGreaterThanOrEqual(fraction, fractions[index - 1], """
                The bar ran backwards, from \(fractions[index - 1]) to \(fraction), at step \(index) \
                of \(fractions). An artist reads that as work being undone. The phases: \(seen)
                """)
        }
        XCTAssertEqual(fractions.first, 0, "It starts at the beginning…")
        XCTAssertEqual(fractions.last, 1, "…and ends at the end.")
    }

    /// The phases arrive in the order the sheet switches on, and `.finished` is the last of them.
    /// Stated separately from the bar because a sequence can be monotone and still never reach the
    /// state that offers the file.
    func testThePhasesRunFromBakingThroughWritingToAFileOnDisk() async throws {
        let manager = greyDocument(frames: 2)
        let session = FrameExportSession(manager: manager)
        var seen: [FrameExportSession.Phase] = []
        session.$phase.sink { seen.append($0) }.store(in: &cancellables)

        session.exportVideo()
        let phase = await settle(session)

        XCTAssertEqual(seen.first, .idle, "The sheet opens on the choices.")
        guard case .baking(let done, let total) = seen.dropFirst().first else {
            return XCTFail("The first thing an export does is wait on the baker: \(seen)")
        }
        XCTAssertEqual(done, 0)
        XCTAssertEqual(total, 2, "…for as many frames as it is going to walk.")

        let firstWriting = seen.firstIndex { if case .writing = $0 { return true } else { return false } }
        let firstBaking = seen.firstIndex { if case .baking = $0 { return true } else { return false } }
        XCTAssertNotNil(firstWriting)
        XCTAssertLessThan(firstBaking ?? .max, firstWriting ?? .min,
                          "Nothing is written before something is baked.")

        guard case .finished(let exportedUrl) = phase else {
            return XCTFail("The export must end holding a file: \(phase)")
        }
        let url = exportedUrl.url
        XCTAssertEqual(seen.last, .finished(exportedUrl), "…and that is the last thing published.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "The file is really there.")
        let directory = url.deletingLastPathComponent()
        XCTAssertEqual(directory.deletingLastPathComponent().path, outputs.path,
                       "…in an exclusive immediate child of the export directory.")
        let directoryName = directory.lastPathComponent, prefix = "PaintAppExport-"
        XCTAssertTrue(directoryName.hasPrefix(prefix)
                      && UUID(uuidString: String(directoryName.dropFirst(prefix.count))) != nil,
                      "The export owns a UUID-named directory, not a shared output path.")
    }

    // MARK: - The refusals

    /// A document that lays out no frames has nothing to export, and says so instead of starting a
    /// walk over an empty range.
    func testADocumentWithNoFramesRefusesInsteadOfRunning() async throws {
        // No layers at all, so no cels, so no scene — `contentEndFrame` is 0 and there is nothing
        // to walk. Under the old stored field this needed an assignment to say so.
        let manager = CanvasManager()
        manager.canvasSize = CanvasFixture.canvasSize

        let session = FrameExportSession(manager: manager)
        session.exportVideo()

        XCTAssertEqual(session.phase, .failed(FrameExportSession.Failure.nothingToExport.sentence),
                       "…and it refuses on the line that asked, with no task and no wait.")
        XCTAssertNil(manager.frameBaker.exportFocus)
    }

    /// A document with no canvas size cannot mint a key, so there is nothing to read a file for.
    /// The distinction from the stall above is the whole point: this is answered immediately and
    /// with a different sentence, rather than waited on twice for nothing.
    func testADocumentWithNoCanvasSaysSoRatherThanWaiting() async throws {
        let manager = greyDocument(frames: 3)
        manager.canvasSize = nil

        let session = FrameExportSession(manager: manager)
        session.bakeTimeout = 30   // long: reaching this would be the failure, not the pass
        session.exportVideo()
        let phase = await settle(session, timeout: 20)

        XCTAssertEqual(phase, .failed(FrameExportSession.Failure.noCanvas.sentence))
        XCTAssertNil(manager.frameBaker.exportFocus)
    }

    /// **One export at a time.** The sheet shows the two product buttons only while the phase is
    /// idle, so this is not reachable by tapping — but `exportVideo()`/`exportFrame(_:)` are the
    /// session's API and a second caller must not be able to repoint a walk that is already
    /// carrying a `AppleMovieWriter` and the baker's focus.
    func testASecondExportWhileOneIsRunningIsIgnored() async throws {
        let manager = greyDocument(frames: 4)
        let (session, baker) = await suspendedExport(manager)
        let phaseBefore = session.phase

        session.exportFrame(2)

        XCTAssertEqual(session.frames, 0...3, "The running video export still owns the session.")
        XCTAssertEqual(session.phase, phaseBefore)
        XCTAssertEqual(baker.exportFocus?.range, 0...3, "…and the baker is still following it.")
        session.cancel()
        await unwind()
    }

    // MARK: - Include Padding (TODO (127))

    /// A 64×64 canvas with 8 pt of padding, so a 48×48 artwork, whose every frame is a flat grey over
    /// **the artwork rect only** — the margin is left transparent, which is what lets a test tell a
    /// file that carries it from one that does not by a pixel and not only by a size.
    private func paddedDocument() -> CanvasManager {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.canvasPadding = 8
        let artwork = manager.artworkRect ?? .zero
        CanvasFixture.setBakedContent(
            manager, layerIndex: 0,
            CanvasFixture.solidImage(UIColor(white: 0.5, alpha: 1), rect: artwork))
        return manager
    }

    /// The PNG at `url`, and the alpha of the pixel at `(x, y)` — 0 where the margin is, 255 where the
    /// artwork is, so the pixel says which of the two the file is a picture of.
    private static func png(at url: URL) throws -> (width: Int, height: Int, alpha: (Int, Int) -> UInt8) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(data: &buffer, width: image.width, height: image.height,
                                              bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let width = image.width
        return (image.width, image.height, { x, y in buffer[(y * width + x) * 4 + 3] })
    }

    /// **The export is the artwork unless the artist asks for the padding** — one baked frame, two
    /// answers, and no second bake between them. Pinned in the file's own pixels: the default is a
    /// 48×48 picture whose corner is artwork, and with the padding it is the whole 64×64 canvas whose
    /// corner is the transparent margin and whose artwork sits where the padding says.
    func testAFrameExportIsCutToTheArtworkUnlessThePaddingIsAskedFor() async throws {
        let manager = paddedDocument()
        XCTAssertEqual(manager.artworkRect, CGRect(x: 8, y: 8, width: 48, height: 48), "Setup: the artwork rect.")
        await warm(manager)

        let session = FrameExportSession(manager: manager)
        XCTAssertFalse(session.includePadding, "The padding is off until the artist turns it on.")
        CompositeProbe.begin()
        session.exportFrame(0)
        guard case .finished(let exportedWithout) = await settle(session) else {
            return XCTFail("The export must finish, and it stopped at \(session.phase).")
        }
        let without = exportedWithout.url
        let cut = try Self.png(at: without)
        XCTAssertEqual([cut.width, cut.height], [48, 48], "Without the padding the file is the artwork alone.")
        XCTAssertEqual(cut.alpha(0, 0), 255, "…so its first pixel is artwork, not margin.")

        session.reset()
        session.includePadding = true
        session.exportFrame(0)
        guard case .finished(let exportedWith) = await settle(session) else {
            return XCTFail("The export must finish, and it stopped at \(session.phase).")
        }
        let with = exportedWith.url
        XCTAssertEqual(CompositeProbe.end().count, 0, "The option cuts the bake; it re-renders nothing.")
        let whole = try Self.png(at: with)
        XCTAssertEqual([whole.width, whole.height], [64, 64], "With the padding the file is the whole canvas.")
        XCTAssertEqual(whole.alpha(0, 0), 0, "…its corner is the transparent margin")
        XCTAssertEqual(whole.alpha(8, 8), 255, "…and the artwork starts where the padding ends.")
        XCTAssertEqual(whole.alpha(7, 32), 0, "…one pixel short of it is still margin.")
    }

    /// The movie is cut the way the image is, and its **size** is the cut's — a movie opened at the
    /// whole canvas and fed artwork-sized frames would be refused as a size change, and one opened at
    /// the artwork and fed whole frames the same.
    func testAMovieIsTheSizeOfWhatThePaddingOptionLeaves() async throws {
        let manager = paddedDocument()
        await warm(manager)
        let session = FrameExportSession(manager: manager)

        session.exportVideo()
        guard case .finished(let exportedWithout) = await settle(session) else {
            return XCTFail("The export must finish, and it stopped at \(session.phase).")
        }
        let without = exportedWithout.url
        let artworkSize = try await Self.movieSize(without)
        XCTAssertEqual(artworkSize, CGSize(width: 48, height: 48))

        session.reset()
        session.includePadding = true
        session.exportVideo()
        guard case .finished(let exportedWith) = await settle(session) else {
            return XCTFail("The export must finish, and it stopped at \(session.phase).")
        }
        let with = exportedWith.url
        let wholeSize = try await Self.movieSize(with)
        XCTAssertEqual(wholeSize, CGSize(width: 64, height: 64))
    }

    /// **The edge is the paper's edge, in every resolution** — `exportRect`'s artwork is, pixel for
    /// pixel, the rect the compositor filled the paper into, because both come out of one derivation.
    /// A cut that disagreed with the paper by a pixel would carry a sliver of margin or lose a column
    /// of artwork at exactly the sizes (the Half and Quarter knobs) nobody looks at.
    func testTheCutIsTheRectThePaperIsFilledInto() throws {
        let manager = paddedDocument()
        for side in [64.0, 48.0, 32.0, 17.0] {
            let size = CGSize(width: side, height: side)
            let paper = try XCTUnwrap(manager.canvasBackground(renderedInto: size)).rect
            XCTAssertEqual(manager.exportRect(renderedInto: size, includingPadding: false), paper,
                           "At \(Int(side)) px the artwork cut and the paper rect are one rect.")
            XCTAssertEqual(manager.exportRect(renderedInto: size, includingPadding: true),
                           CGRect(origin: .zero, size: size), "With the padding it is the whole render.")
        }
        XCTAssertEqual(manager.exportRect(renderedInto: CGSize(width: 32, height: 32), includingPadding: false),
                       CGRect(x: 4, y: 4, width: 24, height: 24), "Half size: the inset halves with the canvas.")
    }

    // MARK: - Save to Photos (TODO (126))

    /// What the library would answer, and what it was asked, without a library or a permission prompt.
    private final class FakePhotos: PhotosDestination, @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [PhotosSaveResult]
        private var asked: [(file: URL, kind: FrameExport.Kind)] = []
        private var held: CheckedContinuation<Void, Never>?
        private var holding: Bool

        init(answers: [PhotosSaveResult], holding: Bool = false) {
            self.answers = answers
            self.holding = holding
        }

        var calls: [(file: URL, kind: FrameExport.Kind)] { lock.withLock { asked } }

        func save(_ file: URL, as kind: FrameExport.Kind) async -> PhotosSaveResult {
            lock.withLock { asked.append((file, kind)) }
            if lock.withLock({ holding }) {
                await withCheckedContinuation { continuation in lock.withLock { held = continuation } }
            }
            return lock.withLock { answers.isEmpty ? .saved : answers.removeFirst() }
        }

        /// Lets a held save answer.
        func release() {
            let continuation = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                holding = false
                defer { held = nil }
                return held
            }
            continuation?.resume()
        }
    }

    private func finishedFrameExport(_ manager: CanvasManager) async -> (FrameExportSession, URL)? {
        await warm(manager)
        let session = FrameExportSession(manager: manager)
        session.exportFrame(0)
        guard case .finished(let exportedUrl) = await settle(session) else { return nil }
        let url = exportedUrl.url
        return (session, url)
    }

    /// **The file the sheet is showing is the file Photos is handed, and as the right kind** — a PNG
    /// goes in as an image, an `.mp4` as a video — and a save that worked leaves the session saying so.
    func testSavingAFinishedExportHandsPhotosThatFileAsItsKind() async throws {
        let manager = greyDocument(frames: 2)
        let finished = await finishedFrameExport(manager)
        let (session, still) = try XCTUnwrap(finished)
        let library = FakePhotos(answers: [.saved])

        session.saveToPhotos(using: library)
        XCTAssertEqual(session.photosState, .saving, "The button is busy the moment it is tapped.")
        _ = await settle(until: { session.photosState != .saving })

        XCTAssertEqual(session.photosState, .saved)
        XCTAssertEqual(library.calls.map(\.file), [still])
        XCTAssertEqual(library.calls.map(\.kind), [.image], "A frame is a PNG, and Photos files a PNG as an image.")

        session.reset()
        XCTAssertEqual(session.photosState, .idle, "Exporting something else starts the destination over.")
        session.exportVideo()
        guard case .finished(let exportedMovie) = await settle(session) else {
            return XCTFail("The export must finish, and it stopped at \(session.phase).")
        }
        let movie = exportedMovie.url
        session.saveToPhotos(using: library)
        _ = await settle(until: { session.photosState != .saving })
        XCTAssertEqual(library.calls.last?.file, movie)
        XCTAssertEqual(library.calls.last?.kind, .video, "…and an `.mp4` goes in as a video.")
    }

    /// There is nothing to save until an export has finished, and a second tap while one is running is
    /// ignored rather than queued — two assets for one tap is the defect.
    func testPhotosIsNotAskedBeforeAnExportIsFinishedNorTwiceForOneTap() async throws {
        let manager = greyDocument(frames: 2)
        let idle = FrameExportSession(manager: manager)
        let never = FakePhotos(answers: [.saved])
        idle.saveToPhotos(using: never)
        XCTAssertEqual(idle.photosState, .idle)
        XCTAssertTrue(never.calls.isEmpty, "No finished export, no save.")

        let finished = await finishedFrameExport(manager)
        let (session, _) = try XCTUnwrap(finished)
        let slow = FakePhotos(answers: [.saved], holding: true)
        session.saveToPhotos(using: slow)
        session.saveToPhotos(using: slow)
        _ = await settle(until: { slow.calls.count >= 1 })
        XCTAssertEqual(slow.calls.count, 1, "The second tap was ignored while the first was in flight.")
        slow.release()
        _ = await settle(until: { session.photosState != .saving })
        XCTAssertEqual(session.photosState, .saved)
    }

    /// **A refusal says which kind it is.** Denied is the one the artist can fix and the sheet says how;
    /// a failure is the library's own sentence. Neither locks the button: after allowing access in
    /// Settings the same file goes in on the next tap.
    func testADeniedOrFailedSaveCanBeTriedAgain() async throws {
        let manager = greyDocument(frames: 2)
        let finished = await finishedFrameExport(manager)
        let (session, _) = try XCTUnwrap(finished)
        let library = FakePhotos(answers: [.denied, .failed("Photos would not take the file."), .saved])

        session.saveToPhotos(using: library)
        _ = await settle(until: { session.photosState != .saving })
        XCTAssertEqual(session.photosState, .denied)

        session.saveToPhotos(using: library)
        _ = await settle(until: { session.photosState != .saving })
        XCTAssertEqual(session.photosState, .failed("Photos would not take the file."))

        session.saveToPhotos(using: library)
        _ = await settle(until: { session.photosState != .saving })
        XCTAssertEqual(session.photosState, .saved, "The third tap went through, for the same file.")
        XCTAssertEqual(Set(library.calls.map(\.file)).count, 1)
    }

    /// An answer that arrives after the sheet has moved on is about a file it has let go of, and must
    /// not mark the next export as saved.
    func testASaveAnsweringAfterTheSheetWasResetIsDropped() async throws {
        let manager = greyDocument(frames: 2)
        let finished = await finishedFrameExport(manager)
        let (session, _) = try XCTUnwrap(finished)
        let slow = FakePhotos(answers: [.saved], holding: true)

        session.saveToPhotos(using: slow)
        _ = await settle(until: { slow.calls.count == 1 })
        session.reset()
        slow.release()
        await unwind()

        XCTAssertEqual(session.photosState, .idle, "The late answer was dropped.")
    }

    /// Resetting the sheet does not make an older Photos answer the replacement file's answer.
    func testAnOlderPhotosAnswerCannotFinishAReplacementSave() async throws {
        let manager = paddedDocument()
        await warm(manager)
        let session = FrameExportSession(manager: manager)
        let firstPhotos = FakePhotos(answers: [.saved], holding: true)
        let replacementPhotos = FakePhotos(answers: [.failed("The replacement was refused.")], holding: true)
        defer { firstPhotos.release(); replacementPhotos.release(); session.cancel() }

        session.exportFrame(0)
        guard case .finished(let exportedFirst) = await settle(session) else {
            return XCTFail("The first export must finish, and it stopped at \(session.phase).")
        }
        let first = exportedFirst.url
        let firstPNG = try Self.png(at: first)
        XCTAssertEqual([firstPNG.width, firstPNG.height], [48, 48], "Premise: A is the actual artwork cut.")
        XCTAssertEqual(firstPNG.alpha(0, 0), 255, "Premise: A contains opaque artwork.")
        let firstAttachment = XCTAttachment(data: try Data(contentsOf: first), uniformTypeIdentifier: "public.png")
        firstAttachment.name = "export-photos-first-artwork"
        firstAttachment.lifetime = .keepAlways
        add(firstAttachment)
        session.saveToPhotos(using: firstPhotos)
        let firstHeld = await settle(until: { firstPhotos.calls.count == 1 })
        XCTAssertTrue(firstHeld, "Premise: Photos is actually holding the first export.")
        XCTAssertEqual(firstPhotos.calls.map(\.file), [first])

        session.reset()
        session.includePadding = true
        session.exportFrame(0)
        guard case .finished(let exportedReplacement) = await settle(session) else {
            return XCTFail("The replacement export must finish, and it stopped at \(session.phase).")
        }
        let replacement = exportedReplacement.url
        let replacementPNG = try Self.png(at: replacement)
        XCTAssertEqual([replacementPNG.width, replacementPNG.height], [64, 64],
                       "Premise: B is a different actual output of the same frame.")
        XCTAssertEqual(replacementPNG.alpha(0, 0), 0, "Premise: B carries the transparent margin.")
        XCTAssertEqual(replacementPNG.alpha(8, 8), 255, "Premise: B also contains the artwork.")
        let replacementAttachment = XCTAttachment(data: try Data(contentsOf: replacement),
                                                  uniformTypeIdentifier: "public.png")
        replacementAttachment.name = "export-photos-replacement-padding"
        replacementAttachment.lifetime = .keepAlways
        add(replacementAttachment)
        session.saveToPhotos(using: replacementPhotos)
        let replacementHeld = await settle(until: { replacementPhotos.calls.count == 1 })
        XCTAssertTrue(replacementHeld, "Premise: the replacement Photos request is independently held.")
        XCTAssertEqual(replacementPhotos.calls.map(\.file), [replacement])
        XCTAssertEqual(session.photosState, .saving, "Premise: B is waiting for its own answer.")

        firstPhotos.release()
        await unwind()
        XCTAssertEqual(session.photosState, .saving,
                       "An older file's Photos result cannot finish the replacement save.")
        replacementPhotos.release()
        _ = await settle(until: { session.photosState != .saving })
        XCTAssertEqual(session.photosState, .failed("The replacement was refused."),
                       "The replacement publishes its own answer, not the earlier file's answer.")
    }

    /// A consumer holding A's URL must still read A after another export of the same frame finishes.
    func testReexportingTheSameFrameDoesNotReplaceAConsumersPNG() async throws {
        let manager = paddedDocument()
        await warm(manager)
        let session = FrameExportSession(manager: manager)
        let photos = FakePhotos(answers: [.saved], holding: true)
        defer { photos.release(); session.cancel() }

        session.exportFrame(0)
        guard case .finished(let exportedFirst) = await settle(session) else {
            return XCTFail("The first export must finish, and it stopped at \(session.phase).")
        }
        let first = exportedFirst.url
        let firstBytes = try Data(contentsOf: first)
        let firstPNG = try Self.png(at: first)
        XCTAssertEqual([firstPNG.width, firstPNG.height], [48, 48], "Premise: A is the artwork cut.")
        XCTAssertEqual(firstPNG.alpha(0, 0), 255, "Premise: A's corner contains opaque artwork.")
        let firstAttachment = XCTAttachment(data: firstBytes, uniformTypeIdentifier: "public.png")
        firstAttachment.name = "export-file-first-artwork"
        firstAttachment.lifetime = .keepAlways
        add(firstAttachment)
        session.saveToPhotos(using: photos)
        let held = await settle(until: { photos.calls.count == 1 })
        XCTAssertTrue(held, "Premise: a real destination request still holds A's handed URL.")
        let handedURL = try XCTUnwrap(photos.calls.first?.file)
        XCTAssertEqual(handedURL, first)

        session.reset()
        session.includePadding = true
        session.exportFrame(0)
        guard case .finished(let exportedReplacement) = await settle(session) else {
            return XCTFail("The replacement export must finish, and it stopped at \(session.phase).")
        }
        let replacement = exportedReplacement.url
        let replacementBytes = try Data(contentsOf: replacement)
        let replacementPNG = try Self.png(at: replacement)
        XCTAssertEqual([replacementPNG.width, replacementPNG.height], [64, 64],
                       "Premise: B exports the same frame with its padding.")
        XCTAssertEqual(replacementPNG.alpha(0, 0), 0, "Premise: B's corner is transparent margin.")
        XCTAssertEqual(replacementPNG.alpha(8, 8), 255, "Premise: B contains the same artwork.")
        XCTAssertNotEqual(replacementBytes, firstBytes, "Premise: the two actual PNG products differ.")
        let replacementAttachment = XCTAttachment(data: replacementBytes, uniformTypeIdentifier: "public.png")
        replacementAttachment.name = "export-file-replacement-padding"
        replacementAttachment.lifetime = .keepAlways
        add(replacementAttachment)

        let retainedBytes = try Data(contentsOf: handedURL)
        XCTAssertEqual(retainedBytes, firstBytes,
                       "A pending consumer's original URL must still name A's PNG bytes after B finishes.")
        photos.release()
        await unwind()
    }

    func testPhotosKeepsItsOriginalFileThroughResetAndRetiresItAfterTheAnswer() async throws {
        let manager = paddedDocument()
        let finished = await finishedFrameExport(manager)
        let (session, url) = try XCTUnwrap(finished)
        let bytes = try Data(contentsOf: url)
        let photos = FakePhotos(answers: [.saved], holding: true)
        defer { photos.release(); session.cancel() }
        session.saveToPhotos(using: photos)
        let held = await settle(until: { photos.calls.count == 1 })
        XCTAssertTrue(held, "Premise: the real destination call is still pending.")
        session.reset()
        XCTAssertEqual(try Data(contentsOf: url), bytes,
                       "Reset cannot retire the source a pending Photos request still needs.")
        photos.release()
        await unwind()
        XCTAssertEqual(session.photosState, .idle, "The old answer does not republish after reset.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path),
                       "The last destination releases its own completed product directory.")
    }

    func testOldSendProgressAndCompletionCannotPublishIntoAReplacementExport() async throws {
        let manager = paddedDocument()
        let endpoint = StreamEndpoint(host: "laptop", port: 47301)
        manager.streamCoordinator.documentEndpointOverride = endpoint
        manager.streamCoordinator.sync()
        let client = try XCTUnwrap(manager.streamCoordinator.client(for: endpoint))
        manager.streamCoordinator.stateChanged(.connected, at: endpoint)
        defer { client.stop() }
        let finished = await finishedFrameExport(manager)
        let (session, firstURL) = try XCTUnwrap(finished)
        let firstBytes = try Data(contentsOf: firstURL)
        let firstChunk = expectation(description: "first actual send chunk is held")
        let secondChunk = expectation(description: "replacement actual send chunk is held")
        let firstEnd = expectation(description: "first actual file ended")
        let secondEnd = expectation(description: "replacement actual file ended")
        var chunks: [(Error?) -> Void] = []
        var begins: [StreamFileBegin] = []
        var ends = 0
        client.writeFrameOverride = { type, payload, completed in
            if type == .fileBegin, let begin = StreamJSON.decode(StreamFileBegin.self, from: payload) {
                begins.append(begin)
            }
            if type == .fileChunk {
                chunks.append(completed)
                if chunks.count == 1 { firstChunk.fulfill() }
                if chunks.count == 2 { secondChunk.fulfill() }
            } else {
                if type == .fileEnd {
                    ends += 1
                    if ends == 1 { firstEnd.fulfill() }
                    if ends == 2 { secondEnd.fulfill() }
                }
                completed(nil)
            }
        }
        session.sendToComputer()
        await fulfillment(of: [firstChunk], timeout: 5)
        XCTAssertEqual(chunks.count, 1, "Premise: one real chunk is stalled, not its session callback.")
        session.reset()
        session.includePadding = true
        session.exportFrame(0)
        guard case .finished(let replacement) = await settle(session) else {
            return XCTFail("Replacement export must finish.")
        }
        XCTAssertEqual(try Data(contentsOf: firstURL), firstBytes,
                       "A queued/in-flight sender still owns its original immutable source.")
        let releaseFirst = try XCTUnwrap(chunks.first)
        releaseFirst(nil)
        await fulfillment(of: [firstEnd], timeout: 5)
        await unwind()
        XCTAssertEqual(session.sendState, .idle, "Old send progress cannot reappear after reset.")
        guard session.sendState == .idle else { return }
        let firstID = try XCTUnwrap(begins.first?.id)
        client.handle(StreamFrame(.fileResult, payload: StreamJSON.encode(
            StreamFileResult(id: firstID, ok: true, reason: nil))))
        // The client's FIFO retires A before admitting B; A's main callback arrives while B is busy.
        session.sendToComputer()
        await fulfillment(of: [secondChunk], timeout: 5)
        XCTAssertEqual(session.sendState, .sending(bytesSent: 0, totalBytes: 0),
                       "A's terminal result cannot finish B's independently pending send.")
        guard session.sendState == .sending(bytesSent: 0, totalBytes: 0) else { return }
        XCTAssertEqual(begins.count, 2, "Premise: B was actually admitted after A, not refused.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstURL.deletingLastPathComponent().path),
                       "A's real terminal callback retires A after reset.")
        let releaseSecond = try XCTUnwrap(chunks.dropFirst().first)
        releaseSecond(nil)
        await fulfillment(of: [secondEnd], timeout: 5)
        await unwind()
        let replacementSize = try Data(contentsOf: replacement.url).count
        XCTAssertEqual(session.sendState, .sending(bytesSent: replacementSize, totalBytes: replacementSize),
                       "The current file still reports its own actual chunk progress.")
        let secondID = try XCTUnwrap(begins.last?.id)
        client.handle(StreamFrame(.fileResult, payload: StreamJSON.encode(
            StreamFileResult(id: secondID, ok: false, reason: "B was refused."))))
        let answered = await settle(until: { session.sendState == .failed("B was refused.") })
        XCTAssertTrue(answered, "B must publish its own actual receiver result.")
        XCTAssertEqual(session.sendState, .failed("B was refused."))
        let stopped = expectation(description: "sender queue joined")
        client.stop { stopped.fulfill() }
        await fulfillment(of: [stopped], timeout: 5)
    }

    func testAQueuedPNGWriteFailureRetiresOnlyItsPartialProductDirectory() async throws {
        let manager = paddedDocument()
        await warm(manager)
        let session = FrameExportSession(manager: manager)
        let gate = DispatchSemaphore(value: 0)
        let firstWriting = session.$phase.first { $0 == .writing(done: 0, total: 1) }.sink { _ in
            session.workQueue.async { gate.wait() }
        }
        defer { firstWriting.cancel(); gate.signal(); session.cancel() }
        session.exportFrame(0)
        let writing = await settle(session, until: { $0 == .writing(done: 0, total: 1) })
        XCTAssertEqual(writing, .writing(done: 0, total: 1),
                       "Premise: the real bake read completed before the PNG work was gated.")
        guard writing == .writing(done: 0, total: 1) else { return }
        let products = try FileManager.default.contentsOfDirectory(at: outputs,
            includingPropertiesForKeys: nil)
        XCTAssertEqual(products.count, 1, "Premise: the actual product owns one exclusive directory.")
        guard products.count == 1 else { return }
        let directory = try XCTUnwrap(products.first)
        let isDirectory = try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory
        XCTAssertEqual(isDirectory, true, "Premise: the queued PNG's actual owned path is a directory.")
        guard isDirectory == true else { return }
        let target = directory.appendingPathComponent(FrameExport.safeStem(manager.projectName) + "-frame-0.png")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        gate.signal()
        let result = await settle(session)
        guard case .failed = result else { return XCTFail("The real PNG write must refuse a directory target.") }
        await unwind()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path),
                       "Failed queued work retires its own directory and partial products.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputs.path),
                      "Failure never removes the surrounding test/export root.")
    }

    func testStartupExportSweepRemovesOnlyAbandonedUUIDDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: outputs, withIntermediateDirectories: true)
        let abandoned = outputs.appendingPathComponent("PaintAppExport-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: abandoned, withIntermediateDirectories: false)
        try Data([1, 2, 3]).write(to: abandoned.appendingPathComponent("old.mp4"))
        let neighbor = outputs.appendingPathComponent("outside-neighbor", isDirectory: true)
        try fm.createDirectory(at: neighbor, withIntermediateDirectories: false)
        let neighborFile = neighbor.appendingPathComponent("keep.png")
        let neighborBytes = Data([9, 8, 7])
        try neighborBytes.write(to: neighborFile)
        let malformed = outputs.appendingPathComponent("PaintAppExport-not-a-uuid", isDirectory: true)
        try fm.createDirectory(at: malformed, withIntermediateDirectories: false)
        let ordinaryFile = outputs.appendingPathComponent("PaintAppExport-" + UUID().uuidString)
        try neighborBytes.write(to: ordinaryFile)
        let link = outputs.appendingPathComponent("PaintAppExport-" + UUID().uuidString)
        try fm.createSymbolicLink(at: link, withDestinationURL: neighbor)
        FrameExportFile.cleanupAbandoned(in: outputs)
        XCTAssertFalse(fm.fileExists(atPath: abandoned.path), "Startup retires an abandoned owned export.")
        XCTAssertEqual(try Data(contentsOf: neighborFile), neighborBytes, "Outside data is untouched.")
        XCTAssertTrue(fm.fileExists(atPath: malformed.path), "Malformed names do not grant ownership.")
        XCTAssertEqual(try Data(contentsOf: ordinaryFile), neighborBytes, "An owned-looking regular file stays.")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), neighbor.path,
                       "An owned-looking symlink is not traversed or removed.")
    }

    /// This exercises the actual controller factory's capture, not UIKit's activity dispatch.
    func testShareControllerRetainsTheProductThroughItsCompletionWiring() async throws {
        let manager = paddedDocument()
        for completed in [false, true] {
            let finished = await finishedFrameExport(manager)
            let (session, url) = try XCTUnwrap(finished)
            let original = try Data(contentsOf: url)
            var controller: UIActivityViewController?
            var completions = 0
            var existedInCompletion = false
            if case .finished(let file) = session.phase {
                controller = FrameExportSession.shareController(for: file) {
                    completions += 1
                    existedInCompletion = FileManager.default.fileExists(atPath: url.path)
                }
            }
            XCTAssertNotNil(controller?.completionWithItemsHandler, "Premise: this is the real factory path.")
            session.reset()
            XCTAssertEqual(try Data(contentsOf: url), original,
                           "The actual activity controller pins the product independently of the session.")
            controller?.completionWithItemsHandler?(nil, completed, nil, nil)
            XCTAssertEqual(completions, 1, "Both completion and cancellation finish the same owner scope.")
            XCTAssertTrue(existedInCompletion, "The product remains alive through the completion callback.")
            // UIKit clears this copied property after activity completion or dismissal. Model
            // that boundary without assuming its unpresented controller retires synchronously.
            controller?.completionWithItemsHandler = nil
            withExtendedLifetime(controller) {
                XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path),
                               "After the controller releases its callback the product has no remaining owner.")
            }
        }
    }

    // MARK: - Readback

    /// The movie's pixel size, as the file declares it.
    private static func movieSize(_ url: URL) async throws -> CGSize {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        return try await track.load(.naturalSize)
    }

    /// Every frame of the movie, as the grey level of its top-left pixel.
    ///
    /// A local copy of `FrameExportLogicTests`' reader rather than a shared one: that file's is
    /// `private` to a suite whose subject is the container, and a helper hoisted into
    /// `CanvasManagerTestSupport` would put an `AVFoundation` decoder in the file that exists to
    /// build `CanvasManager` fixtures.
    private static func greyLevels(of url: URL) async throws -> [UInt8] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        reader.startReading()

        var levels: [UInt8] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                levels.append(base.assumingMemoryBound(to: UInt8.self)[0])
            }
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        return levels
    }

    /// The image's first pixel's grey level, normalised by **the layout the image reports** rather
    /// than by this suite's idea of it — the same discipline `FrameExportLogicTests` applies to the
    /// PNG round trip, minus the un-premultiply, which is the identity on an opaque fixture.
    private static func firstGrey(_ image: CGImage) -> UInt8? {
        guard let data = image.dataProvider?.data as Data?, data.count >= 4 else { return nil }
        var bytes = [data[0], data[1], data[2], data[3]]
        if image.bitmapInfo.contains(.byteOrder32Little) { bytes.reverse() }
        switch image.alphaInfo {
        case .premultipliedFirst, .first, .noneSkipFirst: return bytes[1]   // A R G B
        default: return bytes[0]                                           // R G B A
        }
    }
}

/// A platform writer that will not write this movie.
private final class RefusingMovieWriter: MovieWriter {
    func begin(writingTo url: URL, format: MovieFormat) throws { throw MovieWriteFailure.couldNotStart("Too big.") }
    func appendFrame(_ frame: DecodedFrame, at index: Int) throws {}
    func appendSound(_ samples: UnsafePointer<Float>, frames: Int, at start: Int64) throws {}
    func finish() throws {}
}
