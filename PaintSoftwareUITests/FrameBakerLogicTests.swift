import XCTest
import UIKit
import SwiftUI

/// RENDER.md §5 stage 4c's pin on the **loop** — the serial worker that joins the key, the store,
/// the queue, the ring and the recipe.
///
/// **The acceptance test is §2.16 in the owner's own words**, and it is
/// `testEditingInsideACelSpanningTwoToSixRecompositesExactlyThoseFiveFrames`:
///
/// > *"If I had frame 1 through 10 and I edited something inside a cel which spanned frames 2 to 6,
/// > then only frames 2 to 6 would need to get re-rendered."*
///
/// **Composites are counted with `CompositeProbe`, never with a proxy for them.** The baker keeps
/// counters of its own (`bakedCount`, `dedupedCount`) and they are asserted too, but they are the
/// baker's own account of what it did — a probe inside `Compositor.composite` is the only thing that
/// can say a composite did or did not *happen*, which is the whole claim §2.16 makes.
///
/// **Every fixture is on a temp root** (`FrameBakeStore(root:)`) and forces `.coreGraphics` in
/// `setUp`, restoring `Compositor.defaultBackend` — not the literal — in `tearDown`, for the reason
/// `ChunkedCompositeLogicTests` writes out: restoring the literal is how one suite silently switches
/// every later suite in the process off the shipped backend.
@MainActor
final class FrameBakerLogicTests: XCTestCase {

    private var root: URL!

    override func setUp() {
        super.setUp()
        Compositor.backend = .coreGraphics
        MaskResolver.clearCache()
        // The ceiling is the one disk limit less every other holder's bytes: a shown cel's leaf tiles an earlier test
        // left behind (VIEWPORT_RENDER V3) are one of them.
        VectorLeafTiles.shared.removeAll()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FrameBakerLogicTests-" + UUID().uuidString, isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        FrameBakeStore.cachesDirectoryOverride = nil
        Compositor.backend = Compositor.defaultBackend
        MaskResolver.clearCache()
        CompositeProbe.end()
        FrameBaker.compositeFails = false
        Scene3DPictures.rendersFail = false
        super.tearDown()
    }

    // MARK: - Fixtures

    private func makeBaker(_ manager: CanvasManager,
                           ceiling: Int = 512 * 1024 * 1024,
                           ringBytes: Int = 32 * 1024 * 1024) -> FrameBaker {
        FrameBaker(manager: manager,
                   store: FrameBakeStore(root: root, byteCeiling: ceiling),
                   ring: DecodedFrameRing(byteBudget: ringBytes))
    }

    /// Runs the loop to a stop and returns the frames it visited, **in the order it visited them**.
    ///
    /// The loop is asynchronous by construction — main actor, serial queue, hop back — so there is no
    /// synchronous drain and deliberately none added: a second, test-only spelling of the loop would
    /// be a suite pinning something the app does not run (§2.15, and CLAUDE.md's banner-versus-count
    /// trap wearing a third costume). `onIdle` is the loop's own "nothing left", so waiting on it
    /// waits on exactly the thing under test.
    @discardableResult
    private func drain(_ baker: FrameBaker, timeout: TimeInterval = 60) -> [Int] {
        var order: [Int] = []
        var settled = false
        let idle = expectation(description: "the bake queue drains and the loop stops")
        baker.observeFrameFinished(self) { frame, readiness in
            if readiness == .baked { order.append(frame) }
        }
        baker.onIdle = {
            guard !settled else { return }
            settled = true
            idle.fulfill()
        }
        baker.kick()
        wait(for: [idle], timeout: timeout)
        baker.onIdle = nil
        baker.stopObservingFrameFinished(self)
        return order
    }

    /// **What the canvas gets for `frame`**: a hit at once, or the answer read (R1, off the main thread)
    /// it asks for, waited for through the frame-finished observers the canvas itself listens on. Nil
    /// when nothing lands within `timeout`. A read never decodes on the main thread, so a test that
    /// wants the picture waits for it the way the canvas does.
    private func awaitImage(_ baker: FrameBaker, atFrame frame: Int, timeout: TimeInterval = 10) -> CGImage? {
        if let hit = baker.picture(atFrame: frame)?.image { return hit }
        let listener = NSObject()
        let landed = expectation(description: "frame \(frame) is read")
        landed.assertForOverFulfill = false
        baker.observeFrameFinished(listener) { finished, readiness in
            if finished == frame, readiness == .resident { landed.fulfill() }
        }
        defer { baker.stopObservingFrameFinished(listener) }
        guard XCTWaiter.wait(for: [landed], timeout: timeout) == .completed else { return nil }
        return baker.picture(atFrame: frame)?.image
    }

    /// A document whose every frame is a **different picture**, so every frame is its own bake key.
    ///
    /// One one-frame cel per frame on layer 0, each carrying its own content. That matters more than
    /// it looks: a document made of holds resolves many frames to one file by design (§3.3), which is
    /// exactly right for the app and useless for counting *which* frames were re-rendered. Where a
    /// test wants to count frames, the fixture has to make frames countable.
    private func perFrameDocument(frames: Int, extraLayers: Int = 0) -> CanvasManager {
        let manager = CanvasFixture.manager(layerCount: 1 + extraLayers)
        CanvasFixture.setCelLayout(manager, layerIndex: 0, (0..<frames).map { (start: $0, length: 1) })
        // Every extra layer is trimmed to the same length, because the scene is now however far the
        // *cels* reach: `CanvasFixture.manager` gives each layer a block spanning a new document's
        // twelve frames, so leaving one untrimmed would make a ten-frame fixture a twelve-frame scene.
        for layer in 0..<extraLayers {
            CanvasFixture.setCelLayout(manager, layerIndex: layer + 1, [(start: 0, length: frames)])
        }
        for frame in 0..<frames {
            CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: frame,
                                          CanvasFixture.solidImage(.red, rect: CGRect(x: frame * 2, y: 0,
                                                                                      width: 10, height: 10)))
        }
        return manager
    }

    /// Every frame index this manager lays out.
    private func allFrames(_ manager: CanvasManager) -> [Int] { Array(0..<manager.contentEndFrame) }

    private func pending(_ baker: FrameBaker, _ manager: CanvasManager) -> [Int] {
        allFrames(manager).filter { baker.bakeQueue.isPending($0) }
    }

    private func fileCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))?.count ?? 0
    }

    /// Composites recorded while `body` runs. `CompositeProbe` counts calls to
    /// `Compositor.composite`, so a frame cut into several chunks would count several times — every
    /// fixture here is a 64×64 canvas under the default budget, which `ChunkedCompositor` plans as
    /// exactly one chunk, and `testABakeOfOneFrameIsExactlyOneComposite` pins that so the arithmetic
    /// in every other test below is not a hope.
    private func composites(_ body: () -> Void) -> Int {
        CompositeProbe.begin()
        body()
        return CompositeProbe.end().count
    }

    // MARK: - The unit of measurement

    /// **The premise every count below rests on**: one frame is one call to `Compositor.composite`.
    ///
    /// If the fixture ever grew past one chunk this would go to 2 and every "5 composites" assertion
    /// in this file would be measuring chunks rather than frames. Stated as its own test so that
    /// failure names itself instead of arriving as five unrelated ones.
    func testABakeOfOneFrameIsExactlyOneComposite() {
        let manager = perFrameDocument(frames: 1)
        let baker = makeBaker(manager)
        let count = composites {
            baker.noteDocumentChanged()
            drain(baker)
        }
        XCTAssertEqual(count, 1, "A 64×64 frame under the default budget is one chunk, so one composite.")
        XCTAssertEqual(baker.bakedCount, 1)
        XCTAssertEqual(fileCount(), 1)
    }

    // MARK: - Disposable frame recovery and worker ownership

    private func recoveryDocument() -> CanvasManager {
        let manager = perFrameDocument(frames: 1)
        CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: 0,
                                      CanvasFixture.solidImage(.red,
                                          rect: CGRect(origin: .zero, size: CanvasFixture.canvasSize)))
        return manager
    }

    /// Pin the actual painted picture, rather than accepting a clean bit as proof of recovery.
    private func drawnBytes(_ baker: FrameBaker, frame: Int = 0,
                            file: StaticString = #filePath, line: UInt = #line) throws -> [UInt8] {
        let image = try XCTUnwrap(awaitImage(baker, atFrame: frame), file: file, line: line)
        let pixels = try XCTUnwrap(FrameBakeStore.bgraBytes(image), file: file, line: line)
        let offset = (5 * pixels.width + 5) * 4
        XCTAssertEqual(Array(pixels.bytes[offset..<(offset + 4)]), [0, 0, 255, 255],
                       "The red drawing is visible after recovery.", file: file, line: line)
        return pixels.bytes
    }

    func testUnreadableDisposableBakeIsRebuiltOnceForAnExportRequest() throws {
        let manager = recoveryDocument()
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        let key = try XCTUnwrap(baker.keyByFrame[0])
        let expected = try drawnBytes(baker)
        baker.ring.removeAll()
        try Data([0x50]).write(to: baker.store.url(for: key))

        XCTAssertNil(baker.store.loadDecoded(key), "Premise: the current key names a one-byte invalid bake.")
        XCTAssertFalse(baker.store.contains(key), "A rejected disposable file cannot dedupe as ready.")
        XCTAssertEqual(baker.store.totalBytes, 0, "Rejection also removes its formerly accounted bytes.")
        XCTAssertFalse(baker.isBaked(atFrame: 0))
        let count = composites {
            baker.requestExport(frame: 0, within: 0...0)
            drain(baker)
        }
        XCTAssertEqual(count, 1, "One request must rebuild the one missing picture.")
        XCTAssertTrue(baker.isBaked(atFrame: 0))
        XCTAssertEqual(baker.keyByFrame[0], key, "Recovery does not invent a new content key.")
        XCTAssertEqual(try drawnBytes(baker), expected)
        let decoded = try XCTUnwrap(baker.store.loadDecoded(key))
        XCTAssertEqual(Array(decoded.pixels), expected, "The replacement is readable on disk too.")
    }

    func testAnUnreadableCleanBakeIsRecoveredByPlaybackWithoutAnExport() throws {
        let manager = recoveryDocument()
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        let key = try XCTUnwrap(baker.keyByFrame[0])
        let expected = try drawnBytes(baker)
        baker.ring.removeAll()
        try Data([0x50]).write(to: baker.store.url(for: key))
        try assertPlaybackRecovery(baker, manager: manager, expected: expected)
    }

    func testReadinessUsesOnlyInventoryUntilActualPlaybackDemandDetectsExternalLoss() throws {
        let manager = recoveryDocument()
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        let expected = try drawnBytes(baker)
        let key = try XCTUnwrap(baker.keyByFrame[0])
        let reads = baker.store.fileReadCount
        baker.ring.removeAll()
        try FileManager.default.removeItem(at: baker.store.url(for: key))
        var allReady = true
        for _ in 0..<1000 { allReady = baker.isBaked(atFrame: 0) && allReady }
        XCTAssertTrue(allReady, "Ruler checks read owned inventory without polling external file changes.")
        XCTAssertEqual(baker.store.fileReadCount, reads, "A thousand readiness queries perform zero file reads.")
        try assertPlaybackRecovery(baker, manager: manager, expected: expected)
        XCTAssertGreaterThan(baker.store.fileReadCount, reads, "Only real frame demand performs the recovery read.")
    }

    func testAnEvictedCleanBakeBecomesUnreadyAndPlaybackRebuildsIt() throws {
        let manager = recoveryDocument()
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        let expected = try drawnBytes(baker)
        baker.ring.removeAll()
        XCTAssertGreaterThan(baker.store.evict(toFree: baker.store.ceiling, playhead: 0,
                                             frames: baker.framesByDigest), 0)
        XCTAssertFalse(baker.isBaked(atFrame: 0), "Eviction must not leave the timeline claiming ready.")
        try assertPlaybackRecovery(baker, manager: manager, expected: expected)
    }

    private func assertPlaybackRecovery(_ baker: FrameBaker, manager: CanvasManager, expected: [UInt8],
                                        file: StaticString = #filePath, line: UInt = #line) throws {
        let key = try XCTUnwrap(baker.keyByFrame[0], file: file, line: line)
        manager.wallClock = { 0 }
        manager.play()
        defer { manager.stopPlayback() }
        let count = composites {
            XCTAssertNil(baker.picture(atFrame: 0)?.image, "A playback miss never decodes on the display thread.",
                         file: file, line: line)
            drain(baker)
        }
        XCTAssertEqual(count, 1, "The ordinary resident walk rebuilds the missing or invalid clean file once.",
                       file: file, line: line)
        XCTAssertEqual(baker.keyByFrame[0], key, file: file, line: line)
        XCTAssertTrue(baker.isBaked(atFrame: 0), file: file, line: line)
        XCTAssertEqual(try drawnBytes(baker), expected, file: file, line: line)
    }

    func testRingBudgetRefusalKeepsAReadableBakeCleanWithoutRecompositing() throws {
        let manager = recoveryDocument()
        let baker = makeBaker(manager, ringBytes: 0)
        baker.noteDocumentChanged()
        drain(baker)
        let key = try XCTUnwrap(baker.keyByFrame[0])
        let decoded = try XCTUnwrap(baker.store.loadDecoded(key))
        XCTAssertEqual(baker.ring.count, 0, "Premise: a valid picture cannot enter this ring.")
        manager.wallClock = { 0 }
        manager.play()
        defer { manager.stopPlayback() }
        let count = composites {
            XCTAssertNil(baker.picture(atFrame: 0)?.image)
            drain(baker)
        }
        XCTAssertEqual(count, 0, "Ring admission refusal is not a corrupt or missing file.")
        XCTAssertTrue(baker.isBaked(atFrame: 0))
        XCTAssertEqual(baker.keyByFrame[0], key)
        XCTAssertEqual(baker.ring.count, 0)
        manager.stopPlayback()
        XCTAssertEqual(try drawnBytes(baker), Array(decoded.pixels))
    }

    func testCloseCancelsAnInFlightBakeLandingAndDropsItsConsumers() throws {
        let manager = recoveryDocument()
        let queue = DispatchQueue(label: "FrameBakerLogicTests.close-bake")
        let gate = DispatchSemaphore(value: 0)
        queue.async { gate.wait() }
        defer { gate.signal() }
        let baker = FrameBaker(manager: manager, store: FrameBakeStore(root: root),
                               ring: DecodedFrameRing(byteBudget: 1024 * 1024), workQueue: queue)
        let key = try XCTUnwrap(baker.currentKey(atFrame: 0))
        var notifications = 0
        baker.observeFrameFinished(self) { _, _ in notifications += 1 }
        baker.onIdle = { notifications += 1 }
        baker.requestExport(frame: 0, within: 0...0)
        XCTAssertTrue(baker.isBaking, "Premise: the frozen bake is queued before close.")
        baker.close()
        waitForWorker(queue, releasing: gate)

        XCTAssertTrue(baker.isClosed)
        XCTAssertFalse(baker.isBaking)
        XCTAssertTrue(baker.keyByFrame.isEmpty)
        XCTAssertTrue(baker.framesByDigest.isEmpty)
        XCTAssertEqual(baker.bakeQueue.pendingCount, 0)
        XCTAssertEqual(baker.ring.byteCount, 0, "A canceled landing cannot repopulate the released ring.")
        XCTAssertEqual(baker.bakedCount, 0)
        XCTAssertEqual(notifications, 0, "Closed UI consumers must receive no late bake/idle callbacks.")
        XCTAssertNil(baker.exportFocus)
        XCTAssertNil(baker.picture(for: key, atFrame: 0))
        let completed = try XCTUnwrap(baker.store.loadDecoded(key))
        let offset = (5 * completed.width + 5) * 4
        XCTAssertEqual(Array(completed.pixels[offset..<(offset + 4)]), [0, 0, 255, 255],
                       "The frozen worker actually completed; only its canceled landing was discarded.")
    }

    func testResetCancelsAnInFlightReadAndAllowsTheExistingOwnerToResume() throws {
        let manager = recoveryDocument()
        let baker = FrameBaker(manager: manager, store: FrameBakeStore(root: root),
                               ring: DecodedFrameRing(byteBudget: 1024 * 1024))
        baker.noteDocumentChanged()
        drain(baker)
        let expected = try drawnBytes(baker)
        baker.ring.removeAll()
        manager.wallClock = { 0 }
        manager.play()
        defer { manager.stopPlayback() }
        XCTAssertNil(baker.picture(atFrame: 0)?.image, "Premise: a miss, so the frame's answer read is in flight.")
        baker.reset()
        // Whatever the read did off the main thread, its landing was cancelled with it.
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(baker.ring.count, 0)
        XCTAssertTrue(baker.keyByFrame.isEmpty)
        XCTAssertEqual(baker.bakeQueue.pendingCount, 0)
        XCTAssertFalse(baker.isClosed)
        manager.stopPlayback()
        let count = composites {
            baker.noteDocumentChanged()
            drain(baker)
        }
        XCTAssertEqual(count, 0, "Reset permits reuse and dedupes the still-readable file.")
        XCTAssertEqual(try drawnBytes(baker), expected)
    }

    func testGalleryCloseRetiresTheBakerAndReopeningUsesItsReadableStore() throws {
        FrameBakeStore.cachesDirectoryOverride = root
        let manager = recoveryDocument()
        let retired = manager.frameBaker
        retired.noteDocumentChanged()
        drain(retired)
        let expected = try drawnBytes(retired)
        manager.closeFrameBaker()
        XCTAssertTrue(retired.isClosed, "Gallery close must cancel the actual document's owner.")
        XCTAssertEqual(retired.ring.count, 0)
        let count = composites {
            manager.syncFrameBake(suspended: false)
            drain(manager.frameBaker)
        }
        XCTAssertFalse(manager.frameBaker === retired, "Reopening requires a fresh live owner.")
        XCTAssertEqual(count, 0, "Closing releases residency, not the still-readable disk pictures.")
        XCTAssertEqual(try drawnBytes(manager.frameBaker), expected)
    }

    /// A FIFO barrier after the real queued job also follows its main-thread landing. No delay,
    /// allocation stress or product fault flag is needed to expose the reset/close interleaving.
    private func waitForWorker(_ queue: DispatchQueue, releasing gate: DispatchSemaphore) {
        let returned = expectation(description: "the frozen worker and its landing have completed")
        queue.async { DispatchQueue.main.async { returned.fulfill() } }
        gate.signal()
        wait(for: [returned], timeout: 10)
    }

    // MARK: - §2.16, the acceptance test

    /// **RENDER §2.16, in the owner's own words, as an executable claim.**
    ///
    /// > *"If I had frame 1 through 10 and I edited something inside a cel which spanned frames 2 to
    /// > 6, then only frames 2 to 6 would need to get re-rendered."*
    ///
    /// Ten frames; layer 0 gives each of them its own picture so that frames are countable; layer 1
    /// holds one cel spanning `[2, 7)`, which is frames 2 through 6 inclusive — `Cel.endFrame` is one
    /// past the last frame covered, which is the same half-open shape `BakeQueue.markDirty` takes.
    ///
    /// Three assertions, and they are three because any one of them alone can pass for the wrong
    /// reason. The dirty set says the *scheduler* reached exactly those five. The probe says exactly
    /// five composites *happened*. The keys say the five that moved are the five that changed picture
    /// and the other five kept the file they had — which is §3.3's claim that the key, not the dirty
    /// bit, is the proof.
    func testEditingInsideACelSpanningTwoToSixRecompositesExactlyThoseFiveFrames() {
        let manager = perFrameDocument(frames: 10, extraLayers: 1)
        CanvasFixture.setCelLayout(manager, layerIndex: 1, [(start: 2, length: 5)])
        XCTAssertEqual(manager.layers[1].cels.map { ($0.startFrame, $0.endFrame) }.map(\.0), [2])
        XCTAssertEqual(manager.layers[1].cels[0].endFrame, 7,
                       "The cel must cover frames 2 through 6 inclusive — that is what §2.16 says.")

        let baker = makeBaker(manager)
        let firstPass = composites {
            baker.noteDocumentChanged()
            drain(baker)
        }
        XCTAssertEqual(firstPass, 10, "Ten distinct pictures is ten composites the first time.")
        let before = baker.keyByFrame
        XCTAssertEqual(before.count, 10)

        // The edit: one image into the cel that spans 2…6. Frame 4 is inside it, and
        // `setBakedContent` resolves the cel covering that frame rather than an index.
        CanvasFixture.setBakedContent(manager, layerIndex: 1, frame: 4,
                                      CanvasFixture.solidImage(.blue, rect: CGRect(x: 4, y: 4, width: 30, height: 30)))

        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), [2, 3, 4, 5, 6],
                       "Only the frames the edited cel spans may be scheduled.")

        let secondPass = composites { drain(baker) }
        XCTAssertEqual(secondPass, 5, "Exactly five frames may be re-rendered, and no more.")
        XCTAssertEqual(baker.bakedCount, 15, "Ten the first time, five the second.")
        XCTAssertEqual(baker.dedupedCount, 0)

        let after = baker.keyByFrame
        for frame in [2, 3, 4, 5, 6] {
            XCTAssertNotEqual(before[frame], after[frame],
                              "Frame \(frame) is inside the edited cel and its key must have moved.")
        }
        for frame in [0, 1, 7, 8, 9] {
            XCTAssertEqual(before[frame], after[frame],
                           "Frame \(frame) is outside the edited cel and must keep the file it had.")
        }
    }

    /// The same edit again, and the second time it costs **nothing** — the change did not move, so
    /// nothing did. This is the difference between "only the frames that matter are rebaked" and
    /// "the frames that matter are rebaked, repeatedly".
    func testASweepThatFindsNothingSchedulesNothing() {
        let manager = perFrameDocument(frames: 10)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)

        let again = composites {
            baker.syncDirty()
            XCTAssertEqual(pending(baker, manager), [], "An unchanged document schedules no frame at all.")
            drain(baker)
        }
        XCTAssertEqual(again, 0)
    }

    // MARK: - The half of a cel's picture `LayerContentVersion` cannot see

    /// The box every pose in this file is read off, and the one the bar sits inside.
    private var posedBox: CGRect { CGRect(x: 4, y: 6, width: 16, height: 8) }

    /// Ten countable frames, plus a vector cel over `[2, 7)` holding one bar, posed by a whole-cel
    /// channel with keys at cel-local 0 (resting) and 4 (slid 20 right).
    private func posedDocument() -> (manager: CanvasManager, layerID: UUID, celID: UUID) {
        let manager = perFrameDocument(frames: 10)
        manager.addVectorLayer()
        let cel = Cel(id: UUID(), startFrame: 2, frameCount: 5,
                      raster: .empty(size: CanvasFixture.canvasSize),
                      vector: .empty(size: CanvasFixture.canvasSize))
        cel.vector?.addStroke(VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                                           color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                           size: 6, opacity: 1,
                                           samples: [VectorSample(x: 6, y: 10, pressure: 1),
                                                     VectorSample(x: 18, y: 10, pressure: 1)]))
        manager.layers[1].cels = [cel]
        let layerID = manager.layers[1].id
        CanvasFixture.setPoseTrack(manager, layerID: layerID, celID: cel.id,
                                   CanvasFixture.poseTrack(box: posedBox, [
                                       (0, PoseQuad(restingIn: posedBox)),
                                       (4, PoseQuad(box: posedBox, mappedBy: CGAffineTransform(translationX: 20, y: 0)))]))
        return (manager, layerID, cel.id)
    }

    /// The graph editor's write: the X row of the whole-cel channel, its key at cel-local 4 (document
    /// frame 6) moved to `dx` right of rest — one undo step, through the funnel the band uses.
    private func dragPoseKey(_ manager: CanvasManager, layerID: UUID, to dx: CGFloat) {
        let rest = Double(posedBox.midX)
        XCTAssertTrue(manager.setPoseChannelTrack(.layer(id: layerID),
                                                  parameterID: PoseChannelID.cel(.cel).parameterID(.x),
                                                  to: AnimationCurve(keys: [.init(frame: 2, value: rest),
                                                                            .init(frame: 6, value: rest + Double(dx))])),
                      "Fixture: the edit reached the document")
    }

    /// **Dragging a pose keyframe dirties the span of the cel it poses** — KEYFRAMES.md stage 5's
    /// channel meeting §3.6's sweep.
    ///
    /// `Cel.transformTracks` is the one thing a cel's picture depends on that `LayerContentVersion`
    /// cannot supply. A pose is a *derivation*: the identity naming it reaches
    /// `LayerContentVersion.derived` only where a caller resolves the derivation, and the sweep
    /// deliberately does not. Nothing else moves either — `commitCelPoseState` writes the track,
    /// schedules a thumbnail and publishes, and bumps no tier's version counter — so a `CelStamp` that
    /// does not carry the tracks sees an unchanged document, schedules nothing, and leaves the artist
    /// looking at the picture from before the edit until something else dirties that span.
    ///
    /// **Three assertions, and they are three because any one of them can pass for the wrong reason.**
    /// The dirty set says the scheduler reached the span. The keys say the picture actually moved on
    /// the four frames whose resolved pose changed — which is also the only thing that can prove the
    /// pose reaches the bake *key*, not merely the dirty bit. The composite count says frame 2, inside
    /// the span but resolving to the resting pose it already had, cost one mint and no render, which
    /// is §3.3's claim that over-marking is cheap by construction.
    func testEditingAPoseKeyframeDirtiesTheCelsSpan() {
        let (manager, layerID, _) = posedDocument()
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        let before = baker.keyByFrame
        XCTAssertEqual(before.count, 10)

        // The edit: the key at cel-local 4 — frame 6 — dragged further right. Frames 3 through 6
        // resolve to a new map; frame 2 is the resting key and resolves to the one it had.
        dragPoseKey(manager, layerID: layerID, to: 34)

        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), [2, 3, 4, 5, 6],
                       "A pose edit must dirty the span of the cel it posed.")

        let second = composites { drain(baker) }
        XCTAssertEqual(second, 4, "Four frames changed picture; frame 2 keeps the resting pose it had.")

        let after = baker.keyByFrame
        for frame in [3, 4, 5, 6] {
            XCTAssertNotEqual(before[frame], after[frame],
                              "Frame \(frame) resolves to a new pose, so its key must have moved.")
        }
        for frame in [0, 1, 2, 7, 8, 9] {
            XCTAssertEqual(before[frame], after[frame],
                           "Frame \(frame) shows what it showed, so it must keep the file it had.")
        }
    }

    /// **Undoing the pose edit dirties the span again.** The sweep is what makes undo work at all
    /// here — nothing in the stored undo closure reaches the baker, and `applyCelPoseState` is the one
    /// mutation both directions go through — so a stamp that misses the tracks misses the undo too,
    /// and this is the half an artist notices first.
    func testUndoingAPoseKeyframeEditDirtiesTheCelsSpanAgain() {
        let (manager, layerID, _) = posedDocument()
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        let before = baker.keyByFrame

        dragPoseKey(manager, layerID: layerID, to: 34)
        baker.syncDirty()
        drain(baker)

        manager.undo()
        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), [2, 3, 4, 5, 6],
                       "Undoing a pose edit must dirty the span the edit dirtied.")

        let back = composites { drain(baker) }
        XCTAssertEqual(back, 0, "Every frame is back to a picture the store already holds.")
        XCTAssertEqual(baker.keyByFrame, before,
                       "An undone edit must leave every frame naming the file it named before it.")
    }

    /// **An edit that lands while a bake is in flight is not swallowed by that bake's completion.**
    ///
    /// The race is real and reachable from the loop's own shape: `kick` mints the key on the main
    /// actor and hops to `workQueue`, `BakeQueue.next` does not consume, and `syncDirty` marking an
    /// already-dirty frame is a no-op — so a sweep between the mint and the hop back does its job and
    /// leaves no trace of having done it. A `finish` that clears the bit regardless discards it.
    ///
    /// **The fixture is deterministic rather than timed**, and that is what makes it worth having:
    /// everything between `kick()` and the next suspension point runs while this test holds the main
    /// actor, so the composite's `Task { @MainActor in }` hop *cannot* land in the middle of it. The
    /// edit is therefore guaranteed to be the mid-flight one.
    func testAnEditLandingDuringABakeIsNotClearedByIt() {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()

        // Synchronous: mints frame 0's key and dispatches its composite. Nothing can hop back yet.
        baker.kick()
        CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: 0,
                                      CanvasFixture.solidImage(.blue, rect: CGRect(x: 1, y: 1, width: 20, height: 20)))
        baker.syncDirty()

        drain(baker)
        XCTAssertEqual(pending(baker, manager), [],
                       "The loop must settle — the edit is baked, not merely re-marked forever.")
        XCTAssertEqual(baker.keyByFrame[0], baker.currentKey(atFrame: 0),
                       "Frame 0 must end up naming the file for the picture the document actually has.")
    }

    /// **TODO (18): a bake that fails for a key the artist has already moved away from leaves the frame
    /// dirty.** HSV Shift on, then Normal: the graded frame's composite, minted before the switch, came
    /// back nil, and the loop marked the frame clean — the bar stayed on it for ever. A failure under
    /// the key that is still current is marked clean (an unwritable disk must not spin); a failure
    /// under a stale one is cancelled work, and the frame bakes under the key it has now.
    func testAFailureOfAStaleBakeLeavesTheFrameDirtyAndItIsBakedUnderItsCurrentKey() {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager)
        // The mint this first kick makes is frame 0's, and it is the one that fails.
        FrameBaker.compositeFails = true
        baker.noteDocumentChanged()
        FrameBaker.compositeFails = false
        CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: 0,
                                      CanvasFixture.solidImage(.blue, rect: CGRect(x: 1, y: 1, width: 20, height: 20)))
        baker.syncDirty()

        drain(baker)
        XCTAssertEqual(pending(baker, manager), [], "The loop must settle.")
        XCTAssertEqual(baker.keyByFrame[0], baker.currentKey(atFrame: 0),
                       "Frame 0 must be baked under the key it has now, not left clean with no file.")
        XCTAssertTrue(baker.isBaked(atFrame: 0), "The bar must clear on frame 1.")
        XCTAssertEqual(baker.failedCount, 0, "A superseded bake is cancelled, not failed.")
    }

    // MARK: - The two stamps' other blind spots

    /// **A folder's animated grade dirties the document.** A folder's effect is carried by no
    /// `LayerContentVersion` — it is not a cel's content — and `renderTree(atFrame: 0)` sees only what
    /// the grade resolves to at frame 0, so a curve edited to change frame 2 and not frame 0 is
    /// visible in exactly one place: the tracks the structural stamp holds.
    func testAnAnimatedFolderGradeIsAStructuralChange() throws {
        let manager = perFrameDocument(frames: 3)
        let folder = try XCTUnwrap(manager.addFolder(name: "Graded"))
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [])

        let index = try? XCTUnwrap(manager.folders.firstIndex { $0.id == folder })
        guard let index else { return XCTFail("The folder just added must be in `folders`.") }
        // Frame 0 is deliberately left where it was: a stamp reading the tree at frame 0 alone
        // cannot tell this apart from no edit, which is the whole reason the tracks are stamped.
        manager.folders[index].effectTracks["bloom.intensity"] =
            AnimationCurve(keys: [AnimationCurve.Key(frame: 0, value: 0),
                                  AnimationCurve.Key(frame: 2, value: 1)])

        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), [0, 1, 2],
                       "§3.6 rules a structural edit dirties every frame, and a folder's grade is one.")
    }

    /// **Retiming an in-between dirties its span**, which no other tier of the sweep can do for it.
    ///
    /// Tier 3 exists for an in-between whose *referenced* cel moved and is gated on `touchedACel`;
    /// a retime moves no cel at all, so that gate is shut. The recipe is stamped in `CelStamp`
    /// instead, and tier 1 marks exactly this cel's own span — which is tighter than tier 3 would
    /// have been anyway.
    func testRetimingAnInBetweenDirtiesItsOwnSpanAndNothingElse() {
        let manager = perFrameDocument(frames: 6)
        CanvasFixture.setCelLayout(manager, layerIndex: 0,
                                   [(start: 0, length: 2), (start: 2, length: 2), (start: 4, length: 2)])
        for (index, frame) in [0, 2, 4].enumerated() {
            CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: frame,
                                          CanvasFixture.solidImage(.red, rect: CGRect(x: index * 6, y: 0,
                                                                                      width: 10, height: 10)))
        }
        let cels = manager.layers[0].cels
        manager.layers[0].cels[1].interpolation = InterpolationRecipe(
            references: [InterpolationReference(layerID: manager.layers[0].id, celID: cels[0].id),
                         InterpolationReference(layerID: manager.layers[0].id, celID: cels[2].id)],
            t: 0.5)

        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [])

        // The whole of a retime: `setInterpolationT` writes this field and nothing else — no cel is
        // touched, no tier object's version moves.
        manager.layers[0].cels[1].interpolation?.t = 0.25

        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), [2, 3],
                       "Only the in-between's own span, and it must not be empty.")
    }

    // MARK: - §3.3, the dedupe the whole key design was built for

    /// **A nine-frame hold is one file and one composite**, end to end.
    ///
    /// This is the claim `FrameBakeKey` leaves `frame` out of the key to make: a hold is one `Cel`,
    /// so every frame of it has byte-identical leaf versions and an identical tree, and the nine
    /// frames resolve to one digest. Eight of the nine cost one O(layers) mint and one `stat`.
    func testANineFrameHoldIsOneFileAndOneComposite() {
        let manager = CanvasFixture.manager(layerCount: 1)
        CanvasFixture.setCelLayout(manager, layerIndex: 0, [(start: 0, length: 9)])
        CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: 0,
                                      CanvasFixture.solidImage(.green, rect: CGRect(x: 8, y: 8, width: 40, height: 40)))

        let baker = makeBaker(manager)
        let count = composites {
            baker.noteDocumentChanged()
            drain(baker)
        }

        XCTAssertEqual(count, 1, "Nine frames of one hold are one picture, so one composite.")
        XCTAssertEqual(fileCount(), 1, "…and one file.")
        XCTAssertEqual(baker.bakedCount, 1)
        XCTAssertEqual(baker.dedupedCount, 8, "The other eight found the file the first one wrote.")
        XCTAssertEqual(Set(baker.keyByFrame.keys), Set(0..<9), "Every frame must resolve to something.")
        XCTAssertEqual(baker.framesByDigest.count, 1, "One digest…")
        XCTAssertEqual(baker.framesByDigest.values.first, Set(0..<9), "…named by all nine frames.")
    }

    /// **Scrubbing through a hold costs zero composites**, however coarsely it is marked.
    ///
    /// The playhead walks all nine frames of the hold and every frame is marked dirty at every step —
    /// the coarsest hint the scheduler can be given, and far coarser than a scrub actually produces.
    /// Nothing composites, because §3.3's exact test is the key and the key has a file. That is what
    /// makes dirty marking safe to be sloppy about.
    func testAScrubThroughAHoldCostsNoComposites() {
        let manager = CanvasFixture.manager(layerCount: 1)
        CanvasFixture.setCelLayout(manager, layerIndex: 0, [(start: 0, length: 9)])
        CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: 0,
                                      CanvasFixture.solidImage(.green, rect: CGRect(x: 4, y: 4, width: 20, height: 20)))

        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        let bakedBefore = baker.bakedCount

        let count = composites {
            for frame in 0..<9 {
                manager.currentFrame = frame
                baker.markEverythingDirty()
                drain(baker)
            }
        }
        XCTAssertEqual(count, 0, "Every frame of the hold already has its file.")
        XCTAssertEqual(baker.bakedCount, bakedBefore, "Nothing was written either.")
        XCTAssertEqual(fileCount(), 1)
    }

    // MARK: - §2.10, the order

    /// **The frame the artist is on is baked first**, so they can keep drawing (§2.10).
    ///
    /// The whole document is marked dirty with the playhead parked on 5, and 5 is what comes back
    /// first — ahead of frame 0, which a queue that simply walked the document would have taken.
    func testThePlayheadsFrameIsBakedFirst() {
        let manager = perFrameDocument(frames: 10)
        manager.currentFrame = 5

        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        let order = drain(baker)

        XCTAssertEqual(order.count, 10, "Every frame must be visited exactly once.")
        XCTAssertEqual(order.first, 5, "§2.10: the frame the artist is on goes first.")
        guard let indexOfZero = order.firstIndex(of: 0) else { return XCTFail("Frame 0 must be baked.") }
        XCTAssertGreaterThan(indexOfZero, 0, "Frame 0 must not beat the playhead's own frame.")
        XCTAssertEqual(Set(order), Set(0..<10))
    }

    // MARK: - §3.6, structural edits

    /// A structural edit dirties every frame — §3.6 rules it outright, and layer opacity is the
    /// shortest thing that is one.
    func testAStructuralEditDirtiesEveryFrame() {
        let manager = perFrameDocument(frames: 10)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [])

        manager.layers[0].opacity = 0.5
        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), Array(0..<10),
                       "Opacity is not confined to a cel's span, so it reaches every frame.")

        let count = composites { drain(baker) }
        XCTAssertEqual(count, 10, "A different opacity is a different picture at every frame.")
        XCTAssertEqual(fileCount(), 20, "Ten new files beside the ten the first pass wrote.")
    }

    /// **A sound edit dirties no frame** — FILM_AND_SOUND.md §2.6 and §7 risk 7, F4a's pin. Sound reaches no
    /// pixel, so importing a clip, changing its level, muting its track and undoing the import must leave every
    /// baked frame clean; otherwise every volume nudge would re-bake the whole shot. The edits go through the
    /// artist's own verbs (`placeImportedSound`, undo), and a fake device and decoder keep the test silent.
    func testASoundEditDirtiesNoFrame() throws {
        let manager = perFrameDocument(frames: 10)
        manager.sound = SoundTransport(makeOutput: { FakeSoundOutput(format: SoundFormat(sampleRate: 48_000, channels: 2),
                                                                     maximumFramesPerRender: 512) },
                                       decoder: FakeSoundDecoder(files: [:]),
                                       scheduler: Scheduler(executor: VirtualExecutor(),
                                                            machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4)))
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [])

        let staged = SoundImport.Staged(asset: SoundAssetID("bang.wav"), file: URL(fileURLWithPath: "/nonexistent/bang.wav"),
                                        duration: SourceTime(value: 2, timescale: 1))
        XCTAssertTrue(manager.placeImportedSound(staged, at: 3))
        XCTAssertEqual(manager.soundTracks.count, 1, "PREMISE: the import placed a track")
        XCTAssertFalse(baker.syncDirty(), "an imported sound marks nothing")
        manager.soundTracks[0].clips[0].gain = -12
        manager.soundTracks[0].isMuted = true
        XCTAssertFalse(baker.syncDirty(), "a level and a mute mark nothing")
        manager.undo()
        XCTAssertEqual(manager.soundTracks, [], "PREMISE: undo took the import back")
        XCTAssertFalse(baker.syncDirty(), "undoing an import marks nothing")
        XCTAssertEqual(pending(baker, manager), [], "every frame stays baked")
    }

    /// **The gap a single probe frame cannot see, and the field that closes it.**
    ///
    /// `StructuralStamp` reads `renderTree(atFrame: 0)` — one probe frame, fixed so that scrubbing
    /// does not read as a structural change. An animation curve on an effect parameter is invisible
    /// there whenever it does not move frame 0, and `effectTracks` is the field in the stamp that
    /// catches it anyway.
    ///
    /// The test proves its own premise rather than assuming it: the tree at the probe frame is
    /// asserted **identical** either side of the edit, so a green result cannot come from the tree
    /// having noticed. Deleting `effectTracks` from `StructuralStamp` takes this test red and no
    /// other.
    ///
    /// It marks every frame for a track that reaches no pixel on this raster layer, and that is
    /// deliberate over-marking rather than a bug: §3.3 makes it cost one mint and no composite, and
    /// the alternative — asking whether the track reaches a pixel — is the "which field did I
    /// forget" hazard that a content-addressed store punishes with a wrong picture and no error.
    func testAnEffectTrackEditIsCaughtEvenThoughTheProbeFrameCannotSeeIt() {
        let manager = perFrameDocument(frames: 10)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [])

        let treeBefore = manager.renderTree(atFrame: 0)
        manager.layers[0].effectTracks["intensity"] =
            AnimationCurve(keys: [.init(frame: 0, value: 1), .init(frame: 7, value: 0.25)])
        XCTAssertEqual(manager.renderTree(atFrame: 0), treeBefore,
                       "The premise: the probe frame's tree must be unchanged, or this test proves nothing.")

        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), Array(0..<10),
                       "An animated effect parameter must dirty the document even when frame 0 is unmoved.")
    }

    /// **The same gap, on TODO (21)'s second channel kind** — a keyframed layer opacity.
    ///
    /// `Layer.opacity(atFrame:)` is a third frame-dependent term in the tree beside the two effect
    /// resolvers, so an opacity curve that leaves frame 0 where it was is invisible at the probe
    /// frame in exactly the way the test above describes. Without `channelTracks` in
    /// `StructuralStamp` the baker keeps every frame it has and the artist's fade never appears in
    /// playback — a permanent miss with nothing to explain it, which is this section's own
    /// description of a missing stamp field.
    ///
    /// The premise is proved rather than assumed, as above: the curve's first key holds the value
    /// the layer already stores, so the probe frame's tree is asserted identical either side of the
    /// edit and a green result cannot come from the tree having noticed.
    func testAnOpacityCurveEditIsCaughtEvenThoughTheProbeFrameCannotSeeIt() {
        let manager = perFrameDocument(frames: 10)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [])

        let treeBefore = manager.renderTree(atFrame: 0)
        manager.layers[0].channelTracks[TargetChannel.opacity.id] =
            AnimationCurve(keys: [.init(frame: 0, value: manager.layers[0].opacity),
                                  .init(frame: 7, value: 0.25)])
        XCTAssertEqual(manager.renderTree(atFrame: 0), treeBefore,
                       "The premise: the probe frame's tree must be unchanged, or this test proves nothing.")

        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), Array(0..<10),
                       "An animated opacity must dirty the document even when frame 0 is unmoved.")
    }

    /// **The six fields of `StructuralStamp` no fixture reached, one test each.**
    ///
    /// They share a shape, and it is the shape that makes them dangerous: none is a cel's content,
    /// so the cel diff sees an unchanged document and marks nothing, while every one of them moves
    /// the picture the bake key names. A field missing from the stamp is therefore not a frame baked
    /// twice — it is a document whose every frame is a **permanent miss**, served the picture from
    /// before the edit with nothing anywhere to explain why.
    ///
    /// `paperColor` is the sharpest. `FrameBakeKey` encodes `recipe.background`, so a paper-colour
    /// change re-mints every frame's key on the display path the instant it happens; with the field
    /// gone from the stamp, nothing ever schedules the bake that would fill those keys.
    ///
    /// One test per field rather than one table, because `syncDirty` is a state machine over the
    /// previous sweep: a table's second row would be measuring what its first row left behind.
    private func assertIsAStructuralEdit(_ why: String,
                                         file: StaticString = #filePath, line: UInt = #line,
                                         _ edit: (CanvasManager) -> Void) {
        let manager = perFrameDocument(frames: 6)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [],
                       "Setup: the sweep must start settled, or nothing below is attributable.",
                       file: file, line: line)

        edit(manager)
        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), Array(0..<6),
                       "§3.6 rules a structural edit dirties every frame, and \(why).",
                       file: file, line: line)
    }

    func testThePaperColourIsAStructuralEdit() {
        assertIsAStructuralEdit("the paper is an input to every frame's picture") {
            $0.canvasBackgroundColor = .blue
        }
    }

    func testHidingThePaperIsAStructuralEdit() {
        assertIsAStructuralEdit("paper hidden is a different picture from paper white") {
            $0.isCanvasBackgroundVisible = false
        }
    }

    func testCanvasPaddingIsAStructuralEdit() {
        assertIsAStructuralEdit("padding insets the paper's rect, which the key encodes") {
            $0.canvasPadding = 6
        }
    }

    func testTheCanvasSizeIsAStructuralEdit() {
        assertIsAStructuralEdit("every frame then composites into a different buffer") {
            $0.canvasSize = CGSize(width: 48, height: 48)
        }
    }

    func testAKeyframeMarkIsAStructuralEdit() {
        assertIsAStructuralEdit("a mark is what commits an edit made between two of them") {
            $0.layers[0].keyframeMarks = [0, 3]
        }
    }

    /// **A 3D layer's scene is a field of its own (FIGURE_3D §10 A1).** A block that starts after frame 0
    /// is in no probe-frame tree, and a scene edit changes no cel — the camera, the light and every figure
    /// live on the layer — so without `StructuralStamp.scenes3D` the baker keeps serving the old figure.
    func testA3DLayersSceneIsAStructuralEdit() {
        let manager = perFrameDocument(frames: 6, extraLayers: 1)
        manager.layers[1].kind = .scene3D
        manager.layers[1].scene3D = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 64, height: 64))
        CanvasFixture.setCelLayout(manager, layerIndex: 1, [(start: 3, length: 3)])
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [], "Setup: the sweep must start settled.")

        manager.layers[1].scene3D?.figures[0].toon = true
        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), Array(0..<6),
                       "§3.6 rules a structural edit dirties every frame, and a figure's look is one.")
    }

    /// **A 3D layer's curves and step reach the stamp (FIGURE_3D §10 A4).** A key on a figure's knee changes no cel
    /// and no stored pose — the curve lives in `Scene3DLayer.tracks` — and putting the layer on twos changes only the
    /// curves' step; each must dirty every frame, or the baker serves the figure as it was keyed before.
    /// **A frame whose 3D picture failed is baked once the picture lands** (BUGS.md's blank 3D layer). A render that
    /// comes back nil for a reason other than the budget fails the whole composite, and the frame is marked clean so
    /// it does not spin — so nobody asked for it again while its key stood, and the canvas showed the frame without
    /// its figure. The picture table's landing (`Scene3DPictures.landed`) re-queues exactly those frames.
    func testAFrameWhose3DPictureFailedIsBakedOnceThePictureLands() throws {
        let manager = perFrameDocument(frames: 2, extraLayers: 1)
        manager.layers[1].kind = .scene3D
        manager.layers[1].scene3D = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 64, height: 64))
        CanvasFixture.setCelLayout(manager, layerIndex: 1, [(start: 0, length: 2)])
        let baker = makeBaker(manager)
        Scene3DPictures.rendersFail = true
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertGreaterThanOrEqual(baker.failedCount, 2, "PREMISE: both frames failed with their 3D picture")
        XCTAssertEqual(pending(baker, manager), [], "PREMISE: a failed frame is marked clean, so it does not spin")
        XCTAssertNil(baker.picture(atFrame: 0), "PREMISE: nothing was baked")

        // The picture lands in the table, as the leave's R1 render or the session puts it there — off main.
        Scene3DPictures.rendersFail = false
        let content = try XCTUnwrap(manager.scene3DCelContent(for: manager.layers[1].cels[0], atFrame: 0))
        // Main keeps turning while it renders (the render may hop to main), and the landing reaches the baker there.
        let rendered = expectation(description: "the 3D picture is rendered off main")
        DispatchQueue.global(qos: .userInitiated).async { _ = content.render(.full); rendered.fulfill() }
        wait(for: [rendered], timeout: 60)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        drain(baker)
        XCTAssertNotNil(awaitImage(baker, atFrame: 0, timeout: 3), "frame 1 is baked once its 3D picture exists")
        XCTAssertNotNil(awaitImage(baker, atFrame: 1, timeout: 3), "…and frame 2, which holds the same picture")
    }

    func testA3DLayersKeysAndStepAreStructuralEdits() {
        let manager = perFrameDocument(frames: 6, extraLayers: 1)
        manager.layers[1].kind = .scene3D
        manager.layers[1].scene3D = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 64, height: 64))
        CanvasFixture.setCelLayout(manager, layerIndex: 1, [(start: 0, length: 6)])
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [], "Setup: the sweep must start settled.")

        manager.layers[1].scene3D?.tracks["fig1.kneeL.bend"] = AnimationCurve(keys: [.init(frame: 0, value: 0),
                                                                                    .init(frame: 5, value: 90)])
        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), Array(0..<6), "a 3D key is a structural edit")
        drain(baker)

        manager.layers[1].scene3D?.tracks["fig1.kneeL.bend"]?.step = 2
        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), Array(0..<6), "so is the step")
    }

    /// **A container pose reaches no tree, so it needs a field of its own — and it did not have one.**
    ///
    /// KEYFRAMES §4.4 emits a transform layer's pose *alongside* the tree so it never reaches the
    /// compositor; `StructuralStamp` reads the tree, so a box moved after the first sweep dirtied
    /// nothing and every frame was a permanent miss on the display path. Found by
    /// `TransformLayerModesUITests` on the canvas rather than here: a Rotate layer at 15°/frame,
    /// six frames in, drew the ink unturned. Four fields, one test each, the premise proved as the
    /// two tests above prove theirs — the probe frame's tree is asserted identical either side.
    private func assertIsAStructuralEditOfATransformLayer(
        _ why: String, file: StaticString = #filePath, line: UInt = #line,
        setup: (CanvasManager, Int) -> Void = { _, _ in },
        _ edit: (CanvasManager, Int) -> Void) {
        let manager = perFrameDocument(frames: 6)
        manager.addTransformLayer()
        let mover = manager.layers.count - 1
        CanvasFixture.setCelLayout(manager, layerIndex: mover, [(start: 0, length: 6)])
        setup(manager, mover)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [],
                       "Setup: the sweep must start settled, or nothing below is attributable.",
                       file: file, line: line)

        let treeBefore = manager.renderTree(atFrame: 0)
        edit(manager, mover)
        XCTAssertEqual(manager.renderTree(atFrame: 0), treeBefore,
                       "The premise: a container pose never reaches the tree, or this test proves nothing.",
                       file: file, line: line)
        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), Array(0..<6),
                       "§3.6 rules a structural edit dirties every frame, and \(why).",
                       file: file, line: line)
    }

    func testMovingATransformLayersBoxIsAStructuralEdit() {
        assertIsAStructuralEditOfATransformLayer("the box poses every leaf beneath it at every frame") { manager, mover in
            manager.layers[mover].transform?.pose = PoseQuad(
                box: CGRect(origin: .zero, size: CanvasFixture.canvasSize),
                mappedBy: CGAffineTransform(translationX: 8, y: 0))
        }
    }

    func testSwitchingATransformLayersModeIsAStructuralEdit() {
        // The speed is stored first and is inert in Move, so the mode is the one thing that moves.
        assertIsAStructuralEditOfATransformLayer("Rotate and Move pose the same box differently",
                                                 setup: { manager, mover in manager.layers[mover].rotateSpeed = 15 }) { manager, mover in
            manager.layers[mover].transform?.mode = .rotate
        }
    }

    func testATransformLayersRotateSpeedIsAStructuralEdit() {
        // The mode is in place first with a speed of 0, so the speed is the one thing that moves.
        assertIsAStructuralEditOfATransformLayer("a constant speed re-poses every frame with no track to be seen",
                                                 setup: { manager, mover in manager.layers[mover].transform?.mode = .rotate }) { manager, mover in
            manager.layers[mover].rotateSpeed = 15
        }
    }

    func testATypedParallaxShareIsAStructuralEdit() {
        assertIsAStructuralEditOfATransformLayer("a typed share is a stored number the tree cannot see",
                                                 setup: { manager, mover in manager.layers[mover].transform?.mode = .parallax }) { manager, _ in
            manager.layers[0].parallaxShare = 0.4
        }
    }

    /// **Stage 4's three: a re-rolled seed, a changed period and a typed amplitude each re-pose
    /// every frame with nothing in the tree to say so** — TRANSFORM_LAYER.md §5.4, the noise being
    /// a pure function of `(seed, period, amplitude, frame)`. Drop `shakeSeed` or `shakePeriod`
    /// from `ContainerPoseStamp`, or the amplitudes from the stamp, and the matching test goes red:
    /// the display path would serve the old shake off the store forever.
    func testReRollingAShakeLayersSeedIsAStructuralEdit() {
        assertIsAStructuralEditOfATransformLayer("a new seed is a new jolt on every frame",
                                                 setup: { manager, mover in
                                                     manager.layers[mover].transform?.mode = .shake
                                                     manager.layers[mover].transform?.shakeSeed = 1
                                                     manager.layers[mover].shakeX = 10
                                                 }) { manager, mover in
            manager.layers[mover].transform?.shakeSeed = 2
        }
    }

    func testAShakeLayersPeriodIsAStructuralEdit() {
        assertIsAStructuralEditOfATransformLayer("the period decides which beat each frame reads",
                                                 setup: { manager, mover in
                                                     manager.layers[mover].transform?.mode = .shake
                                                     manager.layers[mover].transform?.shakeSeed = 1
                                                     manager.layers[mover].shakeX = 10
                                                 }) { manager, mover in
            manager.layers[mover].transform?.shakePeriod = 4
        }
    }

    /// **Stage 5's: the repeat period decides which source frame every frame beneath shows, and the
    /// tree at the probe frame cannot say so** — the premise assertion holds because frame 0 is its
    /// own source under any period. Drop `repeatPeriod` from `ContainerPoseStamp` and this goes red.
    func testARepeatLayersPeriodIsAStructuralEdit() {
        assertIsAStructuralEditOfATransformLayer("the period decides which frame each frame beneath shows",
                                                 setup: { manager, mover in
                                                     manager.layers[mover].transform?.mode = .repeat
                                                     manager.layers[mover].transform?.repeatPeriod = 2
                                                 }) { manager, mover in
            manager.layers[mover].transform?.repeatPeriod = 3
        }
    }

    func testAShakeLayersAmplitudeIsAStructuralEdit() {
        assertIsAStructuralEditOfATransformLayer("a typed amplitude scales every frame's jolt with no track to be seen",
                                                 setup: { manager, mover in
                                                     manager.layers[mover].transform?.mode = .shake
                                                     manager.layers[mover].transform?.shakeSeed = 1
                                                 }) { manager, mover in
            manager.layers[mover].shakeRotation = 6
        }
    }

    /// A cel that **slid** dirties where it was as well as where it is. Both halves, because the
    /// frames it left show something else now.
    func testACelThatMovedDirtiesBothItsOldSpanAndItsNew() {
        let manager = CanvasFixture.manager(layerCount: 2)
        CanvasFixture.setCelLayout(manager, layerIndex: 0, (0..<10).map { (start: $0, length: 1) })
        CanvasFixture.setCelLayout(manager, layerIndex: 1, [(start: 1, length: 2)])

        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [])

        manager.layers[1].cels[0].startFrame = 6
        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), [1, 2, 6, 7],
                       "Where it was and where it is, and nothing in between.")
    }

    /// A deleted cel dirties the span it used to cover. Nothing else knows those frames changed —
    /// the cel is gone, so a sweep that only looked at what is there would see nothing at all.
    func testADeletedCelDirtiesTheSpanItUsedToCover() {
        let manager = CanvasFixture.manager(layerCount: 2)
        CanvasFixture.setCelLayout(manager, layerIndex: 0, (0..<10).map { (start: $0, length: 1) })
        CanvasFixture.setCelLayout(manager, layerIndex: 1, [(start: 3, length: 3)])

        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)

        manager.layers[1].cels.removeAll()
        baker.syncDirty()
        XCTAssertEqual(pending(baker, manager), [3, 4, 5])
    }

    // MARK: - The loop itself

    /// **It drains and stops rather than spinning**, and a kick against a drained queue composites
    /// nothing. `isBaking` false at rest is the other half: a loop that stopped while still holding
    /// its own mutual-exclusion flag would never start again.
    func testTheLoopDrainsAndStops() {
        let manager = perFrameDocument(frames: 6)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)

        XCTAssertEqual(baker.bakeQueue.pendingCount, 0)
        XCTAssertFalse(baker.isBaking, "The loop must not still hold its own lock at rest.")

        let idle = composites { drain(baker) }
        XCTAssertEqual(idle, 0, "Kicking a drained queue composites nothing.")
        XCTAssertEqual(baker.bakedCount, 6)
    }

    /// **Never two composites at once.** The loop is serial by construction — one job is in flight
    /// at a time and `finish` is what starts the next — so a second kick landing mid-bake must not
    /// dispatch a second job. Ten kicks in a row are one job.
    func testKickingRepeatedlyDoesNotStartASecondComposite() {
        let manager = perFrameDocument(frames: 8)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        XCTAssertTrue(baker.isBaking, "The first kick must have a job in flight.")

        let count = composites {
            for _ in 0..<10 { baker.kick() }
            drain(baker)
        }
        XCTAssertEqual(count, 8, "Eight frames, eight composites — the extra kicks bought nothing.")
        XCTAssertEqual(baker.bakedCount, 8)
    }

    // MARK: - §3.5, a write failure is a bake failure

    /// **Disk full leaves the document untouched and the loop running** (§3.5, §2.10).
    ///
    /// A ceiling of eight bytes is smaller than the 64-byte header, so every write is refused with
    /// `exceedsCeiling` before a byte is written. What must survive that: every frame is still
    /// visited (the loop did not stop at the first refusal), nothing is left pending (it did not spin
    /// either), the store holds nothing, and the model is exactly as it was.
    func testAStoreThatCannotWriteLeavesTheDocumentUntouchedAndTheLoopRunning() {
        let manager = perFrameDocument(frames: 10)
        let celCount = manager.layers[0].cels.count
        let firstCelHasContent = manager.layers[0].cels[0].bakedImage != nil

        let baker = makeBaker(manager, ceiling: 8)
        baker.noteDocumentChanged()
        let order = drain(baker)

        XCTAssertEqual(order.count, 10, "Every frame must still be visited — the loop continues.")
        XCTAssertEqual(baker.failedCount, 10)
        XCTAssertEqual(baker.bakedCount, 0)
        XCTAssertEqual(baker.bakeQueue.pendingCount, 0,
                       "A spent hint is not re-raised, or the loop would spin on an unwritable disk.")
        XCTAssertEqual(baker.store.totalBytes, 0)
        XCTAssertEqual(fileCount(), 0)
        XCTAssertTrue(baker.keyByFrame.isEmpty, "Nothing may claim a file that was never written.")
        XCTAssertTrue(baker.framesByDigest.isEmpty)
        if case .exceedsCeiling = baker.lastWriteFailure {} else {
            XCTFail("The refusal must be the ceiling one: \(String(describing: baker.lastWriteFailure))")
        }

        XCTAssertEqual(manager.layers.count, 1, "The document is untouched.")
        XCTAssertEqual(manager.layers[0].cels.count, celCount)
        XCTAssertEqual(manager.layers[0].cels[0].bakedImage != nil, firstCelHasContent)
        XCTAssertEqual(manager.contentEndFrame, 10)
    }

    /// A refused frame is a **miss** on the read path, not a wrong picture. §2.10's "the previous
    /// picture stays" is only safe because the frame that was never written reads back as nil.
    func testAFrameThatCouldNotBeWrittenReadsBackAsAMiss() {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager, ceiling: 8)
        baker.noteDocumentChanged()
        drain(baker)

        for frame in 0..<3 {
            XCTAssertNil(baker.picture(atFrame: frame)?.image, "Frame \(frame) was never written.")
            XCTAssertFalse(baker.isBaked(atFrame: frame))
        }
    }

    // MARK: - The read path stage 4d wires

    /// Ring, then store, then nothing — and what comes back is the frame that was baked.
    func testTheReadPathAnswersWithTheFrameThatWasBaked() {
        let manager = perFrameDocument(frames: 4)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)

        for frame in 0..<4 {
            XCTAssertTrue(baker.isBaked(atFrame: frame))
            guard let image = awaitImage(baker, atFrame: frame) else {
                return XCTFail("Frame \(frame) is on disk and must come back.")
            }
            // **The live canvas's size, not the canvas's** — stage 4d mints the bake at
            // `.liveComposite` so the bake and the two mid-stroke halves share one
            // `PixelOps.rasterize` memo (`FrameBaker.recipe`). The two agree on any document the
            // knob has not been moved on, which is every fixture here; derived rather than written
            // out so that this states the coupling instead of hiding it behind a coincidence.
            XCTAssertEqual(CGSize(width: image.width, height: image.height),
                           manager.liveCompositeSize(of: manager.renderTree(atFrame: frame),
                                                     canvasSize: CanvasFixture.canvasSize))
        }
    }

    /// **`currentKey` is minted from the model, not looked up.** §3.3: the display path computes the
    /// current frame's key to find its file, and a key with no file shows the previous picture. A
    /// lookup in `keyByFrame` would answer with what the baker last saw — which is exactly the stale
    /// answer that section forbids.
    func testTheDisplayPathsKeyMovesWithTheModelRatherThanWithTheBaker() {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)

        let recorded = baker.keyByFrame[1]
        XCTAssertEqual(baker.currentKey(atFrame: 1), recorded)

        // An edit the baker has not been told about at all.
        CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: 1,
                                      CanvasFixture.solidImage(.blue, rect: CGRect(x: 2, y: 2, width: 20, height: 20)))

        XCTAssertNotEqual(baker.currentKey(atFrame: 1), recorded,
                          "The key is derived from the model, so it moved the moment the model did.")
        XCTAssertNil(baker.picture(atFrame: 1)?.image,
                     "A key with no file is a miss — §2.10's previous picture, never a stale one.")
        XCTAssertEqual(baker.keyByFrame[1], recorded,
                       "The baker's own record is what is stale, which is why nothing reads it for a picture.")
    }

    /// **The ring is filled ahead of the playhead** (§3.5), and stopped one frame behind it as well
    /// (`testStoppedTheRingAlsoHoldsTheFrameBehindThePlayhead`).
    ///
    /// Lookahead 3 with the playhead on 0 of a looping scene admits frames 0, 1, 2 and 3, and 9 behind
    /// it across the loop, and nothing else — the frames further out are not what a step or play is
    /// about to want.
    func testTheRingIsFilledAheadOfThePlayhead() {
        let manager = perFrameDocument(frames: 10)
        manager.currentFrame = 0

        let baker = makeBaker(manager)
        baker.ringLookahead = 3
        baker.noteDocumentChanged()
        drain(baker)

        XCTAssertEqual(baker.ring.count, 5, "The playhead's frame, the three ahead of it and — stopped, on a loop — the one behind.")
        for frame in [0, 1, 2, 3, 9] {
            guard let key = baker.keyByFrame[frame] else { return XCTFail("Frame \(frame) must be baked.") }
            XCTAssertTrue(baker.ring.contains(key.fileName), "Frame \(frame) is inside the lookahead.")
        }
        for frame in 4..<9 {
            guard let key = baker.keyByFrame[frame] else { return XCTFail("Frame \(frame) must be baked.") }
            XCTAssertFalse(baker.ring.contains(key.fileName),
                           "Frame \(frame) is past the lookahead and belongs on disk only.")
        }
    }

    /// **Stopped, the frame behind the playhead is held too** — a step goes either way, and the frame
    /// it lands on must already be in memory for the whole frame to be up on the next display frame
    /// (the owner, 2026-11-25: stepping a baked scene showed "a slight delay"). Playing, only ahead.
    func testStoppedTheRingAlsoHoldsTheFrameBehindThePlayhead() {
        let manager = perFrameDocument(frames: 10)
        manager.currentFrame = 5
        let baker = makeBaker(manager)
        baker.ringLookahead = 2
        baker.noteDocumentChanged()
        drain(baker)
        let held = (0..<10).filter { baker.keyByFrame[$0].map { baker.ring.contains($0.fileName) } ?? false }
        XCTAssertEqual(held, [4, 5, 6, 7], "the playhead, two ahead, and one behind")
    }

    /// A hold is one entry in the ring as well as one file — the ring is keyed by digest for the same
    /// reason the store is, and nine frames of a hold must not be nine copies of one picture in
    /// memory on a device this feature exists to fit inside.
    func testAHoldIsOneRingEntryForAllOfItsFrames() {
        let manager = CanvasFixture.manager(layerCount: 1)
        CanvasFixture.setCelLayout(manager, layerIndex: 0, [(start: 0, length: 9)])
        CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: 0,
                                      CanvasFixture.solidImage(.green, rect: CGRect(x: 1, y: 1, width: 30, height: 30)))

        let baker = makeBaker(manager)
        baker.ringLookahead = 100
        baker.noteDocumentChanged()
        drain(baker)

        XCTAssertEqual(baker.ring.count, 1, "Nine frames, one digest, one resident frame.")
        let composited = manager.liveCompositeSize(of: manager.renderTree(atFrame: 0),
                                                   canvasSize: CanvasFixture.canvasSize)
        XCTAssertEqual(baker.ring.byteCount, Int(composited.width * composited.height) * 4)
    }

    /// **A ring that holds two frames plays a three-frame loop from memory on every flip** — the
    /// owner's 2026-09-16 playback recording, reduced to its arithmetic.
    ///
    /// Recording #4 is a 3-frame scene at 4096², where the ring is sized by the test to hold
    /// exactly two frames, and it reads `ringHit:6 ringMiss:10`, `storeDecode … n=20 main=10`: half
    /// the flips decoded on the display thread. The top-up walked out to distance 2 and inserted
    /// that frame LRU-first, which evicted the frame at distance 1 — the one the next flip needed —
    /// and the walk never wrapped at the end of the loop, so the first frame of every lap missed as
    /// well. The same fixture on the simulator's probe read 149 display-thread decodes in 187 flips.
    ///
    /// Each flip below does what a tick does — read the playhead's frame, then let the loop settle —
    /// and asserts the *next* flip's frame is already resident before that flip reads it. The first
    /// read is a rest read, which is allowed to decode; every one after it must be a hit.
    func testARingTwoFramesWideServesAThreeFrameLoopFromMemoryOnEveryFlip() {
        let manager = perFrameDocument(frames: 3)
        manager.isLoopEnabled = true
        let composited = manager.liveCompositeSize(of: manager.renderTree(atFrame: 0),
                                                   canvasSize: CanvasFixture.canvasSize)
        let frameBytes = Int(composited.width * composited.height) * 4
        let baker = makeBaker(manager, ringBytes: 2 * frameBytes)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(baker.ring.count, 2, "PREMISE: the ring holds exactly two of the three frames.")

        var flips = 0
        for playhead in [0, 1, 2, 0, 1, 2, 0, 1, 2] {
            manager.currentFrame = playhead
            guard let key = baker.keyByFrame[playhead] else { return XCTFail("Frame \(playhead) must be baked.") }
            if flips > 0 {
                XCTAssertTrue(baker.ring.contains(key.fileName),
                              "Flip \(flips) to frame \(playhead) missed the ring — play would decode on the display thread.")
            }
            XCTAssertNotNil(flips == 0 ? awaitImage(baker, atFrame: playhead) : baker.picture(atFrame: playhead)?.image)
            drain(baker)
            flips += 1
        }
    }

    /// **Play never decodes on the display thread** (§3.5), taken literally: while the animation
    /// plays, a frame the ring does not hold is a miss — §2.10's previous picture — and the top-up
    /// that lands it announces it through the frame-finished observers, the way a baked frame is
    /// announced. At rest it is the same: a miss asks for the frame as an answer (R1) and the canvas
    /// is told when it lands — never a decode on the main thread (SCHEDULER_DESIGN.md S1).
    func testPlayNeverDecodesOnTheDisplayThreadAndTheTopUpAnnouncesTheFrame() {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        guard let key = baker.keyByFrame[1] else { return XCTFail("Frame 1 must be baked.") }

        // A clock that never advances: playback is on and the playhead stays where `play()` put it.
        manager.wallClock = { 0 }
        manager.play()
        defer { manager.stopPlayback() }
        manager.currentFrame = 1
        baker.ring.removeAll()

        XCTAssertNil(baker.picture(atFrame: 1)?.image,
                     "A miss during playback is a miss; nothing is decoded on the display thread.")
        XCTAssertFalse(baker.ring.contains(key.fileName), "Nothing was decoded on the read's behalf.")

        let listener = NSObject()
        var resident: [Int] = []
        baker.observeFrameFinished(listener) { frame, readiness in
            if readiness == .resident { resident.append(frame) }
        }
        drain(baker)
        XCTAssertTrue(baker.ring.contains(key.fileName), "The top-up decoded it off the main thread.")
        XCTAssertTrue(resident.contains(1),
                      "The canvas showing the previous picture is told the moment this frame is resident.")
        XCTAssertNotNil(baker.picture(atFrame: 1)?.image, "And the next read is a hit.")

        manager.stopPlayback()
        baker.ring.removeAll()
        guard let stepped = baker.keyByFrame[2] else { return XCTFail("Frame 2 must be baked.") }
        manager.currentFrame = 2
        XCTAssertNil(baker.picture(atFrame: 2)?.image, "At rest a miss is a miss too: the display thread decodes nothing.")
        XCTAssertNotNil(awaitImage(baker, atFrame: 2), "The answer read lands the frame the step landed on.")
        XCTAssertTrue(baker.ring.contains(stepped.fileName), "And rings it on the way past.")
    }

    // MARK: - The two levels (SCHEDULER_DESIGN.md §6, S2)

    private func frameSize(_ manager: CanvasManager) -> (width: Int, height: Int) {
        let composited = manager.liveCompositeSize(of: manager.renderTree(atFrame: 0), canvasSize: CanvasFixture.canvasSize)
        return (Int(composited.width), Int(composited.height))
    }

    /// **A canvas at fit zoom is served the half-size frame**: the top-up decodes the half level into the
    /// ring (under its own name, beside the full one's), and the picture the canvas is handed is half the
    /// width and height, which is a quarter of the bytes to decode, hold and draw.
    func testAHalfLevelBakerRingsAndServesTheHalfSizeFrame() throws {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager)
        baker.displayLevel = .half
        baker.noteDocumentChanged()
        drain(baker)
        let key = try XCTUnwrap(baker.keyByFrame[0])
        XCTAssertTrue(baker.ring.contains(key.fileName + BakeLevel.half.ringSuffix), "the half level is what the ring holds")
        XCTAssertFalse(baker.ring.contains(key.fileName), "and the full one is not decoded at all")
        let picture = try XCTUnwrap(baker.picture(atFrame: 0))
        let full = frameSize(manager)
        XCTAssertEqual(picture.level, .half)
        XCTAssertEqual([picture.image.width, picture.image.height], [(full.width + 1) / 2, (full.height + 1) / 2])
    }

    /// **A canvas that needs the full level is never handed the half one**: zoomed in, a half-size picture
    /// magnified is the soft frame the artist would see for as long as the full level took. A miss keeps
    /// the picture the canvas has, and the answer read brings the full one.
    func testAFullLevelIsNeverAnsweredByTheHalfOne() throws {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager)
        baker.displayLevel = .half
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertNotNil(baker.picture(atFrame: 0), "premise: the half level is resident")

        baker.displayLevel = .full
        XCTAssertNil(baker.picture(atFrame: 0)?.image, "the half level does not stand in for the full one")
        let arrived = try XCTUnwrap(awaitImage(baker, atFrame: 0))
        let full = frameSize(manager)
        XCTAssertEqual([arrived.width, arrived.height], [full.width, full.height])
        XCTAssertEqual(baker.picture(atFrame: 0)?.level, .full)
    }

    /// Changing detail starts the ring and asks for the displayed frame in the same main turn.
    /// One file serves the whole hold, even if the playhead moves before the answer arrives.
    func testOneReadAndOneCurrentFrameNotificationWhenMagnifyingAHold() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        CanvasFixture.setCelLayout(manager, layerIndex: 0, [(start: 0, length: 1_000)])
        CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: 0,
                                     CanvasFixture.solidImage(.green, rect: CGRect(x: 8, y: 8, width: 40, height: 40)))
        let baker = makeBaker(manager)
        baker.displayLevel = .half
        baker.noteDocumentChanged()
        drain(baker)
        let digest = try XCTUnwrap(baker.keyByFrame[0])
        XCTAssertEqual(baker.keyByFrame[999], digest)
        XCTAssertEqual(baker.picture(atFrame: 0)?.level, .half)

        let listener = NSObject()
        var announced: [Int] = []
        baker.observeFrameFinished(listener) { frame, readiness in
            if readiness == .resident { announced.append(frame) }
        }
        defer { baker.stopObservingFrameFinished(listener) }
        let before = baker.store.fileReadCount
        baker.displayLevel = .full
        XCTAssertNil(baker.picture(atFrame: 0), "the full level starts cold")
        manager.currentFrame = 999
        drain(baker)
        print("ZOOMHOLD reads \(baker.store.fileReadCount - before) callbacks \(announced.count)")
        XCTAssertEqual(baker.store.fileReadCount - before, 1, "the ring and the display share one read")
        XCTAssertEqual(announced.count, 1, "one callback per displayed picture, independent of hold length")
        XCTAssertEqual(announced.first, 999, "follow the playhead across a hold")
        XCTAssertEqual(baker.picture(atFrame: 999)?.level, .full)
    }

    /// **The ring reads on past the frame the canvas is reading, without waiting for it.** Each flip of play cancels
    /// the canvas's read of the frame before, so a ring that waited for one to land stood still for as long as the
    /// scene played: zoomed in on a 5000² one, where the ring holds a frame at a time, play froze on one picture.
    /// Nothing lands in this test — the main thread never gets a turn — so the second read is the ring's own.
    func testTheRingReadsOnWithoutWaitingForTheCanvassRead() {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        baker.ring.removeAll()
        manager.currentFrame = 1
        let reads = baker.store.fileReadCount
        XCTAssertNil(baker.picture(atFrame: 1), "PREMISE: the canvas's read is under way")
        baker.kick()
        let end = Date().addingTimeInterval(5)
        while baker.store.fileReadCount - reads < 2, Date() < end { usleep(1000) }
        XCTAssertEqual(baker.store.fileReadCount - reads, 2, "the frame on screen, once, and the next one")
        drain(baker)
    }

    /// **The ring reads no picture of a frame waiting to be baked again**: the file is of the document before the
    /// edit, so nothing will ask for it, and reading it took a decoded frame of the room the re-bake had just
    /// planned its strips in — a hide's bake was refused part-way for it (`BakeStripWalkLogicTests`). Each frame
    /// comes into the ring as it is baked.
    func testTheRingReadsNoPictureOfAFrameWaitingToBeBakedAgain() {
        let manager = perFrameDocument(frames: 3)
        let queue = DispatchQueue(label: "FrameBakerLogicTests.bake")
        let baker = FrameBaker(manager: manager, store: FrameBakeStore(root: root, byteCeiling: 512 * 1024 * 1024),
                               ring: DecodedFrameRing(byteBudget: 32 * 1024 * 1024), workQueue: queue)
        baker.noteDocumentChanged()
        drain(baker)
        baker.ring.removeAll()
        let reads = baker.store.fileReadCount
        queue.suspend()
        manager.layers[0].opacity = 0.5
        baker.noteDocumentChanged()
        XCTAssertEqual(pending(baker, manager), [0, 1, 2], "PREMISE: the edit reaches every frame, and no bake runs")
        // R2 work asked after the ring's would be done after it.
        let later = expectation(description: "the scheduler has been through its read-ahead")
        Scheduler.shared.submit(Job(key: JobKey("FrameBakerLogicTests.after", UUID()), jobClass: .soon, name: "after",
                                    work: { _ in usleep(50_000) }, land: { _ in later.fulfill() }))
        wait(for: [later], timeout: 10)
        XCTAssertEqual(baker.store.fileReadCount, reads, "the ring read files of the document before the edit")
        queue.resume()
        drain(baker)
        XCTAssertEqual(baker.ring.count, 3, "and holds the frames once they are baked")
    }

    /// Asks the baker's window reader for `rect` of `frame` and waits for the landing.
    private func readWindow(_ baker: FrameBaker, atFrame frame: Int, _ rect: PixelRect) throws {
        let landed = expectation(description: "the window's part lands")
        baker.windowReader.landed = { landed.fulfill() }
        defer { baker.windowReader.landed = nil }
        XCTAssertEqual(baker.windowReader.ask(try XCTUnwrap(baker.keyByFrame[frame]), for: rect), .reading)
        wait(for: [landed], timeout: 10)
    }

    /// **The part a zoomed-in window shows stays out of the ring**, which is what play flips and an export is served
    /// from: the ring and the frame it answers are the same with a part held as without.
    func testAWindowsPartNeverEntersTheRing() throws {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager)
        baker.displayLevel = .half
        baker.noteDocumentChanged()
        drain(baker)
        let size = frameSize(manager), resident = baker.ring.count, bytes = baker.ring.byteCount
        try readWindow(baker, atFrame: 0, PixelRect(x: 0, y: 0, width: 8, height: 8))
        XCTAssertNotNil(baker.windowReader.held, "PREMISE: the part is held")
        XCTAssertEqual([baker.ring.count, baker.ring.byteCount], [resident, bytes])
        let shown = try XCTUnwrap(baker.picture(atFrame: 0))
        XCTAssertEqual(shown.level, .half)
        XCTAssertEqual(shown.image.width, (size.width + 1) / 2)
        XCTAssertEqual(shown.key, baker.windowReader.held?.key, "and names the file the part is of")
        baker.reset()
        XCTAssertNil(baker.windowReader.held, "a reset lets the part go with everything else")
    }

    /// **A file found damaged by the window's read is baked again**, as one found by a whole read is.
    func testAFileTheWindowCannotReadIsBakedAgain() throws {
        let manager = recoveryDocument()
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        let key = try XCTUnwrap(baker.keyByFrame[0]), baked = baker.bakedCount
        try Data([0x50]).write(to: baker.store.url(for: key))
        try readWindow(baker, atFrame: 0, PixelRect(x: 0, y: 0, width: 8, height: 8))
        XCTAssertNil(baker.windowReader.held)
        drain(baker)
        XCTAssertEqual(baker.bakedCount, baked + 1, "one frame composited again")
        try readWindow(baker, atFrame: 0, PixelRect(x: 0, y: 0, width: 8, height: 8))
        XCTAssertNotNil(baker.windowReader.held, "and its part reads")
    }

    /// **A full frame already in memory answers a half-level request**: sharper, never less, and no read.
    func testAHalfRequestIsAnsweredByAResidentFullFrame() throws {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        baker.displayLevel = .half
        // Settle the walk the level change started before looking, so a half decode cannot muddy it.
        let picture = try XCTUnwrap(baker.picture(atFrame: 0))
        XCTAssertEqual(picture.level, .full, "the full frame in the ring is served for a half request")
    }

    // MARK: - Kept frames

    private func secondSessionBaker(_ manager: CanvasManager) -> FrameBaker {
        FrameBaker(manager: manager, store: FrameBakeStore(root: root.appendingPathComponent("second"), byteCeiling: 512 * 1024 * 1024),
                   ring: DecodedFrameRing(byteBudget: 32 * 1024 * 1024))
    }

    /// **A frame the saved package depicts is made from its kept file, with no composite** — and the
    /// picture is the one that was kept.
    func testKeptFramesAreAdoptedInsteadOfBaked() throws {
        let manager = perFrameDocument(frames: 3)
        let first = makeBaker(manager)
        first.noteDocumentChanged()
        drain(first)
        let before = try (0..<3).map { try XCTUnwrap(FrameBakeStore.bgraBytes(try XCTUnwrap(awaitImage(first, atFrame: $0))), "frame \($0)").bytes }
        let kept = root.appendingPathComponent("kept")
        XCTAssertEqual(KeptBakes.promote(first.cleanFramesOnDisk(), playhead: 0, root: kept, token: "t", limit: .max / 2), 3)

        let second = secondSessionBaker(manager)
        second.adopt(root: kept, token: "t")
        second.noteDocumentChanged()
        drain(second)
        XCTAssertEqual(second.adoptedCount, 3, "all three come from kept files")
        XCTAssertEqual(second.bakedCount, 0, "and nothing was composited")
        for frame in 0..<3 {
            let image = try XCTUnwrap(awaitImage(second, atFrame: frame))
            XCTAssertEqual(FrameBakeStore.bgraBytes(image)?.bytes, before[frame], "frame \(frame) is the kept picture")
        }
    }

    /// **A frame edited since the package opened is baked, never adopted** — the stale kept picture of it
    /// is exactly what must never reach the screen.
    func testAFrameEditedAfterOpeningIsBakedNotAdopted() throws {
        let manager = perFrameDocument(frames: 3)
        let first = makeBaker(manager)
        first.noteDocumentChanged()
        drain(first)
        let kept = root.appendingPathComponent("kept")
        KeptBakes.promote(first.cleanFramesOnDisk(), playhead: 0, root: kept, token: "t", limit: .max / 2)

        let second = secondSessionBaker(manager)
        second.adopt(root: kept, token: "t")
        second.isSuspended = true
        second.noteDocumentChanged()     // the first sweep: the document as opened
        CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: 1,
                                      CanvasFixture.solidImage(.blue, rect: CGRect(x: 0, y: 0, width: 10, height: 10)))
        second.noteDocumentChanged()     // the sweep that sees the edit
        second.isSuspended = false
        drain(second)
        XCTAssertEqual(second.adoptedCount, 2, "the two untouched frames are adopted")
        XCTAssertEqual(second.bakedCount, 1, "the edited one is composited")
        let image = try XCTUnwrap(awaitImage(second, atFrame: 1))
        let pixels = try XCTUnwrap(FrameBakeStore.bgraBytes(image))
        let offset = (5 * pixels.width + 5) * 4
        XCTAssertEqual(Array(pixels.bytes[offset..<(offset + 4)]), [255, 0, 0, 255], "the new content (blue, BGRA), not the kept red")
    }

    // MARK: - The disk limit

    private struct FixedDisk: DiskSpace {
        let free: Int
        func freeBytes(at url: URL) -> Int? { free }
    }

    /// **The store's ceiling comes from the machine**: `min(4 GiB, 10% of free)` and 2 GiB left over,
    /// read when the store opens and again when a write fails.
    func testTheStoresCeilingIsReadFromTheDisk() {
        let gib = 1024 * 1024 * 1024
        let saved = BakeDiskLimit.disk
        defer { BakeDiskLimit.disk = saved }
        BakeDiskLimit.disk = FixedDisk(free: 20 * gib)
        XCTAssertEqual(FrameBakeStore(root: root).ceiling, 2 * gib, "10% of 20 GiB")
        BakeDiskLimit.disk = FixedDisk(free: 100 * gib)
        let big = root.appendingPathComponent("big", isDirectory: true)
        XCTAssertEqual(FrameBakeStore(root: big).ceiling, 4 * gib, "capped at 4 GiB")
        BakeDiskLimit.disk = FixedDisk(free: gib)
        let full = root.appendingPathComponent("full", isDirectory: true)
        XCTAssertEqual(FrameBakeStore(root: full).ceiling, 0, "under the 2 GiB reserve nothing is written")
        XCTAssertEqual(FrameBakeStore(root: full, byteCeiling: 77).ceiling, 77, "a test's own ceiling stands")
    }

    /// **A write the limit refuses is a bake failure, not a crash — and the limit is read again after it.**
    func testAFullDiskRefusesTheWriteAndTheLimitIsReadAgain() throws {
        let gib = 1024 * 1024 * 1024
        let saved = BakeDiskLimit.disk
        defer { BakeDiskLimit.disk = saved }
        BakeDiskLimit.disk = FixedDisk(free: gib)
        let store = FrameBakeStore(root: root)
        guard case .failure(.exceedsCeiling(_, let ceiling)) = store.store(pixels: ([UInt8](repeating: 9, count: 64), 4, 4),
                                                                           for: FrameBakeKey(rawDigest: Data(repeating: 3, count: 32)))
        else { return XCTFail("a disk under the reserve refuses every bake") }
        XCTAssertEqual(ceiling, 0)
    }

    // MARK: - Bookkeeping

    /// The digest→frames map is the baker's alone, and it must stay in step in **both** directions —
    /// the store's playhead-distance eviction reads it to answer "how far is the nearest frame that
    /// still wants this file", and a stale entry there evicts the wrong file.
    func testTheDigestToFramesMapFollowsTheFramesItNames() {
        let manager = perFrameDocument(frames: 4)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)

        XCTAssertEqual(baker.framesByDigest.count, 4)
        for (frame, key) in baker.keyByFrame {
            XCTAssertEqual(baker.framesByDigest[key.fileName], [frame])
        }

        let oldKey = baker.keyByFrame[2]!
        CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: 2,
                                      CanvasFixture.solidImage(.blue, rect: CGRect(x: 1, y: 1, width: 40, height: 40)))
        baker.noteDocumentChanged()
        drain(baker)

        XCTAssertNil(baker.framesByDigest[oldKey.fileName],
                     "The file frame 2 used to name is named by nothing now.")
        XCTAssertEqual(baker.framesByDigest[baker.keyByFrame[2]!.fileName], [2])
        XCTAssertEqual(baker.framesByDigest.count, 4)
    }

    /// `reset()` forgets everything the baker believes and leaves the store alone — purging is
    /// §2.11's own call, made by the app, not a side effect of dropping bookkeeping.
    func testResetForgetsTheBookkeepingAndNotTheStore() {
        let manager = perFrameDocument(frames: 4)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(fileCount(), 4)

        baker.reset()
        XCTAssertTrue(baker.keyByFrame.isEmpty)
        XCTAssertTrue(baker.framesByDigest.isEmpty)
        XCTAssertEqual(baker.bakeQueue.pendingCount, 0)
        XCTAssertEqual(baker.ring.count, 0)
        XCTAssertEqual(baker.bakedCount, 0)
        XCTAssertEqual(fileCount(), 4, "The files on disk are not the baker's to throw away.")

        // And the store is still the truth: everything comes back as a dedupe, not a re-bake.
        let count = composites {
            baker.noteDocumentChanged()
            drain(baker)
        }
        XCTAssertEqual(count, 0)
        XCTAssertEqual(baker.dedupedCount, 4)
    }

    /// **A scene that grows re-marks the frames it just admitted, including the empty ones.**
    ///
    /// The other half of the shrink test below, and it needs saying separately because the cel diff
    /// alone does not cover it: adding a block at frame 12 changes exactly one `CelStamp`, so the
    /// diff marks 12…14 and nothing else — while frames 6…12, which were outside `BakeQueue`'s
    /// universe a moment ago and are inside it now, hold nothing and would never be asked for. What
    /// covers them is the scene's length being a field of `StructuralStamp`, which turns "the scene
    /// grew" into `markAllDirty()`.
    ///
    /// **Hard-coding that field passed the whole suite** when it was tried as a mutation, which is
    /// what this test exists to stop: the shrink direction was pinned and the grow direction was not.
    func testASceneThatGrowsMarksTheFramesItJustAdmitted() {
        let manager = perFrameDocument(frames: 6)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(pending(baker, manager), [], "Setup: the six-frame scene is fully baked.")

        XCTAssertTrue(manager.addCel(layerIndex: 0, startFrame: 12, frameCount: 2),
                      "A block out past the end grows the scene to fourteen frames")
        baker.syncDirty()

        XCTAssertEqual(baker.bakeQueue.frameCount, 14, "The queue's universe followed the scene…")
        XCTAssertEqual(pending(baker, manager), Array(0..<14),
                       "…and every frame of it is asked for, not only the two the new block covers")
    }

    /// A scene that shrinks must not leave the baker asking for frames the document no longer has.
    func testASceneThatShrinksDropsTheFramesItNoLongerHas() {
        let manager = perFrameDocument(frames: 10)
        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)

        // Shortened the only way a scene can be shortened now: by taking the cels away. Under the
        // stored high-water mark this was one assignment, and that was the bug (TODO 50).
        CanvasFixture.setCelLayout(manager, layerIndex: 0, (0..<4).map { (start: $0, length: 1) })
        baker.syncDirty()
        XCTAssertEqual(baker.bakeQueue.frameCount, 4)
        XCTAssertEqual(pending(baker, manager), Array(0..<4),
                       "The scene length is in the structural stamp, so the shorter scene is a re-bake…")
        for frame in 4..<9 {
            XCTAssertFalse(baker.bakeQueue.isPending(frame), "…and frame \(frame) is not in it.")
        }
    }

    // MARK: - §3.7, what the timeline's baked-frame indication reads

    /// **`isBaked` before, during and after** — a frame the baker has never reached, the same frame
    /// once it has, and the whole document once the loop has drained.
    func testIsBakedIsFalseUntilTheLoopHasActuallyReachedTheFrame() {
        let manager = perFrameDocument(frames: 4)
        let baker = makeBaker(manager)

        for frame in 0..<4 {
            XCTAssertFalse(baker.isBaked(atFrame: frame),
                           "Nothing has been baked yet, so nothing may claim to be.")
        }

        baker.noteDocumentChanged()
        for frame in 0..<4 {
            XCTAssertFalse(baker.isBaked(atFrame: frame),
                           "The sweep has scheduled frame \(frame); scheduling is not baking.")
        }

        drain(baker)
        for frame in 0..<4 {
            XCTAssertTrue(baker.isBaked(atFrame: frame), "Frame \(frame) has a file now.")
        }
        XCTAssertFalse(baker.isBaked(atFrame: 4),
                       "Frame 4 is past the end of a four-frame scene and was never baked.")
    }

    /// **The load-bearing half: an edit un-bakes the frames it reaches, and the file it had is still
    /// sitting there.**
    ///
    /// `keyByFrame` is not cleared by an edit — entries are only forgotten on a *failure* — so the
    /// five keys covering the edited cel still name five real files that still exist on disk. They
    /// are the picture from *before* the edit. An `isBaked` that answered from `keyByFrame` alone
    /// would therefore report every one of them baked, and the timeline would say a stretch was
    /// ready to play while showing the artist's own edit missing from it. The pending check is what
    /// makes that impossible, and this test is the pin on it: delete `!bakeQueue.isPending(frame) &&`
    /// from `FrameBaker.isBaked` and the middle block below goes green-to-red.
    func testAnEditUnbakesTheFramesItReachesThoughTheirOldFilesRemain() {
        let manager = perFrameDocument(frames: 10, extraLayers: 1)
        CanvasFixture.setCelLayout(manager, layerIndex: 1, [(start: 2, length: 5)])

        let baker = makeBaker(manager)
        baker.noteDocumentChanged()
        drain(baker)
        let filesBefore = fileCount()
        XCTAssertEqual(allFrames(manager).filter { baker.isBaked(atFrame: $0) }, Array(0..<10),
                       "Setup: the whole scene is baked.")

        CanvasFixture.setBakedContent(manager, layerIndex: 1, frame: 4,
                                      CanvasFixture.solidImage(.blue,
                                                               rect: CGRect(x: 4, y: 4, width: 30, height: 30)))
        baker.syncDirty()

        XCTAssertEqual(allFrames(manager).filter { !baker.isBaked(atFrame: $0) }, [2, 3, 4, 5, 6],
                       "The five frames the edit reached are no longer ready to play…")
        XCTAssertEqual(allFrames(manager).filter { baker.isBaked(atFrame: $0) }, [0, 1, 7, 8, 9],
                       "…and the five it did not reach still are.")
        for frame in [2, 3, 4, 5, 6] {
            XCTAssertNotNil(baker.keyByFrame[frame],
                            "Frame \(frame) still has a recorded key — that is exactly the trap: it "
                            + "names a real file holding the picture from before the edit.")
        }
        XCTAssertEqual(fileCount(), filesBefore, "And that file is still on disk, unchanged.")

        drain(baker)
        XCTAssertEqual(allFrames(manager).filter { baker.isBaked(atFrame: $0) }, Array(0..<10),
                       "Once the loop has caught up, the whole scene is ready again.")
    }

    // MARK: - The observer registry

    /// **Two consumers, one event.** Stage 4d gave the single `onFrameFinished` slot to the canvas;
    /// §3.7's indication is the second listener, and the registry is what lets both have it without
    /// a second callback beside the first (§2.15).
    ///
    /// Delete either `observer.body(frame)` call site's loop in `notifyFrameFinished` — or reduce it
    /// to a single stored closure — and one of these two arrays comes back empty.
    func testEveryObserverIsToldAboutEveryFrame() {
        let manager = perFrameDocument(frames: 3)
        let baker = makeBaker(manager)
        let canvas = NSObject()
        let timeline = NSObject()
        var heardByCanvas: [Int] = []
        var heardByTimeline: [Int] = []
        baker.observeFrameFinished(canvas) { frame, _ in heardByCanvas.append(frame) }
        baker.observeFrameFinished(timeline) { frame, _ in heardByTimeline.append(frame) }

        baker.noteDocumentChanged()
        let visited = drain(baker)

        XCTAssertEqual(heardByCanvas.sorted(), visited.sorted())
        XCTAssertEqual(heardByTimeline.sorted(), visited.sorted())
        XCTAssertEqual(heardByCanvas.count, 3)
    }

    /// Registering twice from one owner replaces rather than stacks, which is what lets both callers
    /// install unconditionally on every pass; and an owner that has gone away is dropped rather than
    /// kept forever.
    func testAnOwnerRegistersOnceAndAnOwnerThatDiesIsForgotten() {
        let manager = perFrameDocument(frames: 2)
        let baker = makeBaker(manager)
        let owner = NSObject()
        var first = 0
        var second = 0
        baker.observeFrameFinished(owner) { _, _ in first += 1 }
        baker.observeFrameFinished(owner) { _, _ in second += 1 }

        var ghostCalls = 0
        // Released explicitly rather than by scope, so the test does not rest on where the optimiser
        // chooses to end a `let`'s lifetime.
        var transient: NSObject? = NSObject()
        baker.observeFrameFinished(transient!) { _, _ in ghostCalls += 1 }
        transient = nil

        baker.noteDocumentChanged()
        drain(baker)

        XCTAssertEqual(first, 0, "The second registration from one owner replaces the first.")
        XCTAssertEqual(second, 2, "…and it is the one that hears both frames.")
        XCTAssertEqual(ghostCalls, 0, "An observer whose owner is gone is not called.")
    }

    // MARK: - TODO (18): what a bake and a move of the playhead leave in memory

    /// `layers` vector layers of one one-frame cel per frame, each cel its own stroke — the owner's
    /// probe scene in small, where every frame's pictures are its own.
    private func vectorDocument(layers: Int, frames: Int) -> CanvasManager {
        let canvas = CGSize(width: 256, height: 256)
        let manager = CanvasManager()
        manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
        manager.canvasSize = canvas
        for layerIndex in 0..<layers {
            manager.addVectorLayer()
            manager.layers[layerIndex].cels = (0..<frames).map { frame in
                let cel = Cel(id: UUID(), startFrame: frame, frameCount: 1,
                              raster: .empty(size: canvas), vector: .empty(size: canvas))
                let y = 16 + CGFloat(layerIndex * frames + frame) * 8
                cel.vector?.addStroke(VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                                                   color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                                   size: 6, opacity: 1,
                                                   samples: StrokeSamples([VectorSample(x: 16, y: y, pressure: 1),
                                                                           VectorSample(x: 240, y: y, pressure: 1)],
                                                                          channels: .pressureOnly)))
                return cel
            }
        }
        manager.currentLayerIndex = 0
        manager.currentFrame = 0
        return manager
    }

    /// The frames whose cels hold a canvas-sized picture.
    private func framesHoldingPictures(_ manager: CanvasManager) -> Set<Int> {
        Set(manager.layers.flatMap { layer in
            layer.cels.filter { $0.vector?.holdsFullResolutionPicture == true }.map(\.startFrame)
        })
    }

    /// **A bake keeps no picture of a frame nobody is on** (TODO (18), MEASURED on the owner's iPad 9 at
    /// 5000² × 5 layers × 6 frames: the bake left the last frame it walked — five pictures, 476 MiB — in
    /// memory through the whole of the play and scrub after it, steady play 936 MiB against the
    /// pre-scheduler build's 747). The frame on screen keeps its own: the live pair and the re-bake after
    /// the next edit read them.
    func testABakeKeepsNoPictureOfAFrameNobodyIsOn() {
        FrameBakeStore.cachesDirectoryOverride = root
        VectorRenderCache.removeAll()
        defer { VectorRenderCache.removeAll() }
        let manager = vectorDocument(layers: 2, frames: 4)
        let baker = manager.frameBaker
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(baker.bakedCount, 4, "PREMISE: every frame was baked")
        XCTAssertEqual(framesHoldingPictures(manager), [0],
                       "only the frame on screen keeps its layers' pictures once the bake has moved on")
    }

    /// **Moving the playhead lets go of the frame it left** — the pass a frame change runs
    /// (`syncFrameBake`, `reconcileLayers`' own), so a scrub does not leave a picture of every frame it
    /// passed through until something else needs the room.
    func testMovingThePlayheadLetsGoOfThePicturesOfTheFrameItLeft() {
        FrameBakeStore.cachesDirectoryOverride = root
        VectorRenderCache.removeAll()
        defer { VectorRenderCache.removeAll() }
        let manager = vectorDocument(layers: 2, frames: 4)
        manager.syncFrameBake(suspended: false)
        drain(manager.frameBaker)
        XCTAssertEqual(framesHoldingPictures(manager), [0], "PREMISE: the frame on screen holds its pictures")

        manager.currentFrame = 2
        // What the live pair's rebuild walks at the frame the playhead reached.
        for layer in manager.layers { _ = layer.cels[2].vector?.render() }
        manager.syncFrameBake(suspended: true)
        XCTAssertEqual(framesHoldingPictures(manager), [2], "the frame left behind keeps no canvas-sized picture")
    }
}
