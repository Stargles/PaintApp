import XCTest

/// **The owner's November 18 crash, on a simulator that counts what the iPad's render server is
/// handed**: Test1's shape — 5000², five ordinary vector layers — played and stepped at the owner's
/// 1080×810 landscape window, under the iPad 9's memo budget (`-uiTestTextureBudgetBytes`, the seam of
/// `024b954d`; the simulator otherwise reads the Mac's memory).
///
/// On the iPad, `backboardd` was killed at its 1,850 MiB limit seconds into playback (two jetsam
/// events, 2026-11-18 20:47 and 20:48) while the app itself sat at 643–679 MiB. A simulator enforces
/// no such limit, which is why no test ever went red: what has to be counted is what the app hands
/// the render server, not the app's own memory. `LayerContentsCensus` counts it from the layer tree
/// (`handedMiB:` — a bitmap each time a new one appears, a surface once).
///
/// The seed (`UITestSeeds.seedPlainAnimationIfRequested`, `5x6`) gives every layer a distinct cel on
/// each of six frames, so every flip is a different picture and nothing can dedupe it; layer `L`'s
/// stroke on frame `F` is the row `L * 6 + F`, which is how a screenshot says which frame is up.
final class PlaybackSurfaceUITests: PaintUITestCase {

    /// **The bound, and why it is this number.** A frame shown from the bake reaches the screen
    /// through a pair of surfaces no larger than the window (`BakedFrameWindow`): at 1080×810 points
    /// on a 2× screen that is 2 × 13.3 MiB, made once and re-presented every flip at no cost to the
    /// server. 64 MiB is that pair twice over — room for one re-sizing — and is less than one
    /// canvas-sized picture (95 MiB at 5000²), so a single bitmap per flip cannot fit under it
    /// however short the run. On `e88cba87` every played frame was a fresh 95 MiB bitmap.
    private let playbackHandedMiBBound = 64

    /// The owner's scene, onion skin off, every frame baked before anything is measured.
    private func launchBakedOwnersScene(_ extra: [String] = []) -> (XCUIApplication, XCUIElement) {
        let (app, canvas) = launchOwnersScene(extra)
        let onion = app.buttons["timeline.onionSkinToggle"]
        if onion.waitForExistence(timeout: 5), onion.value as? String == "on" { onion.tap() }
        waitForEveryFrameBaked(app)
        return (app, canvas)
    }

    /// **Playing the owner's scene hands the render server a bounded amount, however long it plays.**
    func testPlayingAFiveLayer5000SceneHandsTheRenderServerABoundedAmount() throws {
        let (app, canvas) = launchBakedOwnersScene()
        let play = app.buttons["timeline.playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        let before = handedMiB(app)
        let frameBefore = readFrameLabel(app)?.current
        play.tap()
        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 30, "playback never reached the baked frame"))
        // Twelve seconds: at 24 fps that is ~290 flips of six distinct frames, ~48 laps.
        var seen = Set<String>()
        let end = Date().addingTimeInterval(12)
        while Date() < end {
            let shown = framesShown(app, canvas)
            if let first = shown.first, shown.allSatisfy({ $0 == first }) { seen.insert(first) }
            Thread.sleep(forTimeInterval: 0.3)
        }
        let during = handedMiB(app)
        attachScreenshot(XCUIScreen.main, "playing-the-owners-scene")
        let census = readField(app, "census:")
        play.tap()
        print("PLAYBACK-SURFACE handedMiB before=\(before) during=\(during) census=\(census) framesSeen=\(seen.sorted()) frameBefore=\(String(describing: frameBefore))")
        XCTAssertGreaterThanOrEqual(seen.count, 2,
                                    "PREMISE: playback drew at least two different whole frames; saw \(seen.sorted())")
        XCTAssertLessThanOrEqual(during - before, playbackHandedMiBBound,
                                 "twelve seconds of playback handed the render server \(during - before) MiB — "
                                 + "the iPad 9's backboardd dies at 1,850 MiB")
    }

    /// **A step on a baked scene shows the baked frame before a single layer has re-rendered** — the
    /// owner: *"frames are already baked, so a step should show the baked frame at once."* The layer
    /// renders are slowed to the iPad's pace (`-uiTestSlowVectorRenderMillis`), and the walks are read the
    /// moment the new frame is first on screen: a canvas that waits for its layers (the hold of
    /// `e88cba87`, or no hold at all) cannot show it before they have rendered.
    ///
    /// **Whose walks, told apart** (`walks:`, TODO (18)): S5 keeps the live pair warm at rest, so a step
    /// also rebuilds the pair for the new frame — walks `rasterizes:` counted beside the hosts' own. The
    /// hosts' renders (`rasterizes:` less the pair's and the bake's) are what the bound is about; the pair
    /// must not start before the baked frame is up (`walks:`' last term, frozen by the app when it is);
    /// and stepping on before a pair lands cancels it (SCHEDULER.md rule 4) rather than letting it run.
    func testAStepOnABakedSceneShowsTheBakedFrameBeforeAnyLayerRenders() throws {
        let (app, canvas) = launchBakedOwnersScene(["-uiTestSlowVectorRenderMillis", "700"])
        let forward = app.buttons["timeline.stepForwardButton"]
        XCTAssertTrue(forward.waitForExistence(timeout: 5))
        let settled = NSPredicate { _, _ in self.framesShown(app, canvas).allSatisfy { $0 == "0" } }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settled, object: nil)], timeout: 30),
                       .completed, "PREMISE: frame 1 at rest; reads \(framesShown(app, canvas))")
        XCTAssertGreaterThanOrEqual(framesShown(app, canvas).count, 3, "PREMISE: three layers' rows are above the dock")
        /// `walks:` — every walk, pair walks started, pair walks completed, bake walks, pair walks started
        /// before the last step's frame was on screen ("-" until it is) — one instant's reading.
        typealias Walks = (all: Int, pairStarted: Int, pairCompleted: Int, bake: Int, beforeShown: String)
        func walks() -> Walks {
            let parts = readField(app, "walks:").split(separator: ",").map(String.init)
            XCTAssertEqual(parts.count, 5, "PREMISE: canvas.host publishes walks:")
            guard parts.count == 5 else { return (0, 0, 0, 0, "?") }
            return (Int(parts[0]) ?? 0, Int(parts[1]) ?? 0, Int(parts[2]) ?? 0, Int(parts[3]) ?? 0, parts[4])
        }
        let handedBefore = handedMiB(app)
        var report: [String] = []
        for step in 1...3 {
            let want = String(step)
            let walksBefore = walks()
            forward.tap()
            var shownAt: Walks?
            var mixes = 0, blanks = 0
            let end = Date().addingTimeInterval(8)
            while Date() < end {
                let shown = framesShown(app, canvas)
                if shown.allSatisfy({ $0 == want }) {
                    shownAt = walks()
                    break
                }
                if Set(shown).count > 1 { mixes += 1 }
                if shown.allSatisfy({ $0 == "-" }) { blanks += 1 }
            }
            let hostRenders = shownAt.map { ($0.all - walksBefore.all) - ($0.pairCompleted - walksBefore.pairCompleted)
                - ($0.bake - walksBefore.bake) }
            report.append("step \(step): walks before=\(walksBefore.all) shown=\(String(describing: shownAt?.all)) "
                          + "hostRenders=\(String(describing: hostRenders)) pairWalks=\(shownAt.map { $0.pairCompleted - walksBefore.pairCompleted } ?? -1) "
                          + "pairBeforeShown=\(shownAt?.beforeShown ?? "?") mixes=\(mixes) blanks=\(blanks)")
            if step == 1 { attachScreenshot(XCUIScreen.main, "first-step-shows-frame-2") }
            XCTAssertEqual(mixes, 0, "step \(step) showed two frames at once: \(report.last!)")
            XCTAssertEqual(blanks, 0, "step \(step) showed no frame at all for a moment: \(report.last!)")
            guard let hostRenders else {
                XCTFail("step \(step) never showed frame \(step + 1) whole: \(framesShown(app, canvas))")
                continue
            }
            XCTAssertLessThan(hostRenders, OwnersScene.layers,
                              "step \(step)'s frame appeared only after \(hostRenders) layer renders — "
                              + "the baked frame was not what the step showed: \(report.last!)")
            // Frozen by the app the moment the frame went up, so a late read cannot blur the order.
            XCTAssertEqual(walks().beforeShown, "0",
                           "step \(step)'s pair began walking before the baked frame was on screen: \(report.last!)")
            // Let the layers land before the next step, so every step starts from the hosts.
            Thread.sleep(forTimeInterval: Double(OwnersScene.layers) * 0.7 + 1)
        }

        // **Stepping on before the pair lands** — latest wins: the pair of a frame stepped past is
        // cancelled at its next leaf or stage (or replaced before it starts), and none lands. The first
        // step's pair is still drawing its slowed active picture when the second tap comes.
        func pairStale() -> (cancelled: Int, ranStale: Int) {
            let parts = readField(app, "pairStale:").split(separator: ",").compactMap { Int($0) }
            XCTAssertEqual(parts.count, 2, "PREMISE: canvas.host publishes pairStale:")
            return parts.count == 2 ? (parts[0], parts[1]) : (0, 0)
        }
        let staleBefore = pairStale(), walksBeforeRapid = walks()
        forward.tap()
        forward.tap()
        let last = String(OwnersScene.frames - 1)
        let landed = NSPredicate { _, _ in self.framesShown(app, canvas).allSatisfy { $0 == last } }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: landed, object: nil)], timeout: 10),
                       .completed, "PREMISE: two quick steps reach frame \(OwnersScene.frames): \(framesShown(app, canvas))")
        Thread.sleep(forTimeInterval: Double(OwnersScene.layers) * 0.7 + 1)
        let staleAfter = pairStale(), walksAfterRapid = walks()
        report.append("rapid: cancelled=\(staleAfter.cancelled - staleBefore.cancelled) ranStale=\(staleAfter.ranStale - staleBefore.ranStale) "
                      + "pairWalks started=\(walksAfterRapid.pairStarted - walksBeforeRapid.pairStarted) "
                      + "completed=\(walksAfterRapid.pairCompleted - walksBeforeRapid.pairCompleted)")
        XCTAssertEqual(staleAfter.ranStale - staleBefore.ranStale, 0,
                       "the pair of a frame stepped past landed: \(report.last!)")

        let handed = handedMiB(app) - handedBefore
        print("FRAME-STEP " + report.joined(separator: " | ") + " handedMiB=\(handed)")
    }
}
