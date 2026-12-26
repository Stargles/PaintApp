import XCTest

/// **The owner's playcheck, run before every install without the iPad** (AGENTS.md, "The install gate
/// runs without the iPad", 2026-11-18): his five-minute routine on Test1's shape — enter the scene,
/// let it bake, play, step quickly and slowly, the onion skin in interpolate mode, erase with To Cross, Cut and Normal, fill, undo, Move (the rest of the layer drawn while its box is up), lay six
/// quick translucent strokes, a Liquify grab, pan and zoom — on an iPad 9 simulator at his 1080×810 landscape window, **judged on the real memory of
/// the two processes the iPad 9 kills**: the simulator's own `backboardd` and the app, as
/// `phys_footprint` sampled from the Mac (`SimFootprint`). Run it through `tools/playcheck.sh`, which
/// erases the device so the server's peak is this run's, and starts the sampler; run any other way — the
/// full UI suite — it is skipped, because without the samples it would measure nothing (TESTING.md: an
/// opt-in suite gates on its environment variable, so the full suite's red means a regression).
///
/// **Why not the census.** `LayerContentsCensus` counts the pictures the app knows it hands the render
/// server — a proxy, and it was green while `2891caad` crashed the iPad on Play (2026-11-20): what the
/// census cannot see is the app's own memory. MEASURED on this routine at `40c8c005`: the server never
/// passed 202 MiB, and the app reached **2,071 MiB** — every layer's canvas-sized picture, the memos
/// and the bake's flatten at once, over the iPad 9's 1,850 MiB limit for an app.
///
/// **The two budgets, and how they are derived.**
/// - `backboardd`: the iPad 9 kills it at 1,850 MiB. At `a893eccb` — the code that killed it entering
///   Test1 on 2026-11-18 23:33 — the simulator's `backboardd` peaked at 706 MiB entering this scene and
///   951 over the routine, so the device spends at least 1,850 / 706 ≈ 2.6 times what the simulator
///   shows. Half again for margin: 1,850 / (2.6 × 1.5) ≈ 474, so **450 MiB**.
/// - the app: the iPad 9 kills it at 1,850 MiB too (PERFORMANCE.md §15.5, measured on the device). Its
///   bitmaps and buffers are the same bytes on the simulator, so the ratio is taken as 1, and the
///   allowance is the share of that limit the app already designs canvases against,
///   `CanvasManager.gradedWorkingSetBudgetFraction` (0.63): **1,165 MiB**, the margin for a real scene
///   heavier than this synthetic one (placed pictures, more frames).
///
/// Both are the kernel's peaks since launch, asserted after every phase, so a red names the first phase
/// that went over. Takes about four minutes, building aside.
final class PlaycheckGateUITests: PaintUITestCase {
    /// One seeded line, four direct strokes, first picture at fit before their bake.
    func testFreshStrokesAndDistantInkAppearTogetherAfterZoomOut() throws {
        try driveLiveZoom(.gate)
    }


    private let backboarddBudgetMiB = 450.0
    private let appBudgetMiB = 1165.0

    private var phases: [String] = []

    /// Records a phase's measured footprints and asserts the app is still up and both budgets hold.
    private func phase(_ app: XCUIApplication, _ name: String) {
        guard let sample = SimFootprint.read() else {
            XCTFail("no footprint sample — run this gate through tools/playcheck.sh (\(SimFootprint.environmentKey))")
            return
        }
        let line = String(format: "%@: backboardd=%.0f peak=%.0f app=%.0f peak=%.0f MiB", name,
                          sample.backboarddMiB, sample.backboarddPeakMiB, sample.appMiB, sample.appPeakMiB)
            + " census=\(readField(app, "census:")) by=\(readField(app, "handedBy:")) budget=\(readField(app, "budget:"))"
            + " draws=\(readField(app, "draws:")) r1late=\(readField(app, "r1late:")) r1lateBy=\(readField(app, "r1lateBy:"))"
            + " gap=\(readField(app, "gap:")) gapBy=\(readField(app, "gapBy:")) grants=\(readField(app, "grantsBy:"))"
            + " undo=\(readField(app, "undo:")) peakBy=\(readField(app, "peakBy:")) overdraftBy=\(readField(app, "overdraftBy:"))"
            + " overdrafts=\(readField(app, "overdrafts:")) mainAsks=\(readField(app, "mainAsks:"))"
        phases.append(line)
        print("PLAYCHECK " + line)
        XCTAssertEqual(app.state, .runningForeground, "the app left the foreground during \(name)")
        XCTAssertLessThanOrEqual(sample.backboarddPeakMiB, backboarddBudgetMiB,
                                 "by \(name) the render server had reached \(Int(sample.backboarddPeakMiB)) MiB — "
                                 + "the iPad 9's backboardd dies at 1,850; by phase:\n" + phases.joined(separator: "\n"))
        XCTAssertLessThanOrEqual(sample.appPeakMiB, appBudgetMiB,
                                 "by \(name) the app had reached \(Int(sample.appPeakMiB)) MiB — the iPad 9 kills it "
                                 + "at 1,850; by phase:\n" + phases.joined(separator: "\n"))
    }

    /// Steps until the frame label reads `frame` (1-based).
    private func goToFrame(_ app: XCUIApplication, _ frame: Int) {
        let forward = app.buttons["timeline.stepForwardButton"], back = app.buttons["timeline.stepBackButton"]
        for _ in 0..<(OwnersScene.frames * 2) {
            guard let current = readFrameLabel(app)?.current, current != frame else { return }
            (current < frame ? forward : back).tap()
        }
    }

    /// **His own key drawings' in-between keeps the ink both keys draw** (TODO 40, owner's Dec 9 recordings:
    /// the neck and collar of 191748 were gone at the middle). Cheap — one launch, no scene to bake — and
    /// not gated on the memory sampler: `InterpolationOwnerKeysUITests` drives the same path in full.
    func testHisKeyDrawingsInBetweenKeepsTheInkBothDraw() throws {
        let app = XCUIApplication()
        let lost = try launchHisInBetween(app, scene: "owner191748")
        try scrubToTheMiddle(app)
        let share = try lost()
        XCTAssertLessThan(share, 0.05, "\(Int(share * 100)) % of the ink both of his keys draw is not drawn at the middle")

        // Dec 9: Path owns the highlight and stays on the card after leaving the in-between.
        let path = app.buttons["interpolate.path"]
        XCTAssertTrue(brushIsSelected(app), "the brush starts selected")
        path.tap()
        XCTAssertFalse(brushIsSelected(app), "Path takes the highlight from the brush")
        app.buttons["interpolate.remove"].tap()
        XCTAssertTrue(app.sliders["interpolate.tSlider"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(path.exists && !path.isEnabled, "Path stays visible but dimmed without a span")
        XCTAssertTrue(brushIsSelected(app), "on a plain drawing the brush takes strokes again")
    }

    func testTappingTheLowerRasterKeepsMultiplyAbove() {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedRasterCross", "-uiTestSlowBakeMillis", "600000"]
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        let paper = paperRect(in: canvas)
        setBlendMode(app, layerIndex: 2, to: "multiply")
        XCTAssertTrue(waitUntil(canvas, onHost(paper, 0.46, 0.40), isInk), "The two bands cross in black")
        openLayerPanel(app)
        let points = paperRow(canvas, paper, x: 0.45...0.48, y: 0.40)
        let samples = selectAcrossInk(app, 1, "Tap lower raster", points: points, crossing: isInk)
        XCTAssertTrue(samples.allSatisfy { $0.pixels.allSatisfy(isInk) },
                      "The selected raster covered the Multiply layer above it")
    }

    func testTheOwnersPlaycheckStaysInsideTheiPad9sMemory() throws {
        guard ProcessInfo.processInfo.environment[SimFootprint.environmentKey] != nil else {
            throw XCTSkip("the install gate runs through tools/playcheck.sh, which samples the memory it judges "
                          + "(\(SimFootprint.environmentKey) is unset)")
        }
        // With a sound (FILM_AND_SOUND F4a): the owner's scene plays to the sound device's clock from here on.
        let (app, canvas) = launchOwnersScene(["-uiTestInkProbe", "-uiTestSeedSound"])
        phase(app, "enter the scene")
        let bakeStarted = Date()
        waitForEveryFrameBaked(app)
        // TODO.md queue (5) reads these: whole-scene bake time and one settled step, end to end as the
        // artist sees them (a pixel probe polls the screen, so a step reads to ~0.3 s).
        print(String(format: "PLAYCHECK timing: %d frames baked in %.1f s (%.2f s a frame)", OwnersScene.frames,
                     Date().timeIntervalSince(bakeStarted), Date().timeIntervalSince(bakeStarted) / Double(OwnersScene.frames)))
        let paper = paperRect(in: canvas, canvasSize: OwnersScene.canvasSize)
        func at(_ x: Double, layer: Int, frame: Int) -> CGVector { onHost(paper, x, OwnersScene.row(layer: layer, frame: frame)) }
        let settled = { (frame: Int) -> Bool in
            let wanted = NSPredicate { _, _ in self.framesShown(app, canvas, x: 0.8).allSatisfy { $0 == String(frame) } }
            return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wanted, object: nil)], timeout: 30) == .completed
        }
        XCTAssertTrue(settled(0), "frame 1 is drawn once baked: \(framesShown(app, canvas, x: 0.8))")
        XCTAssertGreaterThanOrEqual(framesShown(app, canvas, x: 0.8).count, 3, "PREMISE: three layers' rows are above the dock")
        attachScreenshot(XCUIScreen.main, "playcheck-baked")
        phase(app, "bake")

        let play = app.buttons["timeline.playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap()
        Thread.sleep(forTimeInterval: 12)
        // F4a: the scene's sound plays with it — the device's presented samples (the play button's value) are
        // past eleven seconds' worth at the end of twelve.
        let sounding = (play.value as? String).flatMap { $0.hasPrefix("sound ") ? Int64($0.dropFirst(6)) : nil }
        play.tap()
        XCTAssertGreaterThan(sounding ?? -1, 11 * 44_100, "the scene's sound played for the 12 s of play (value \(String(describing: sounding)))")
        phase(app, "play 12 s")

        let forward = app.buttons["timeline.stepForwardButton"], back = app.buttons["timeline.stepBackButton"]
        for index in 0..<12 { (index % 6 < 3 ? forward : back).tap() }
        phase(app, "12 quick steps")
        goToFrame(app, 1)
        for _ in 0..<4 {
            forward.tap()
            Thread.sleep(forTimeInterval: 1.5)
        }
        XCTAssertEqual(readFrameLabel(app)?.current, 5, "PREMISE: four slow steps from frame 1")
        XCTAssertTrue(settled(4), "a settled step shows frame 5 whole: \(framesShown(app, canvas, x: 0.8))")
        let stepStarted = Date()
        back.tap()
        XCTAssertTrue(settled(3), "a step back shows frame 4 whole: \(framesShown(app, canvas, x: 0.8))")
        // The app's own clock (`step:`, `FrameStepCensus`): tap to the whole frame on screen. The screen
        // probe's figure beside it is bounded below by the predicate's polling (about a second) and the
        // screenshots, so it times the probe more than the step (SCHEDULER_DESIGN.md §0).
        let census = readField(app, "step:").split(separator: ",")
        print(String(format: "PLAYCHECK timing: one step to a whole frame in %@ ms (app clock); screen probe %.2f s",
                     census.count == 4 ? String(census[2]) : "?", Date().timeIntervalSince(stepStarted)))
        forward.tap()
        phase(app, "4 slow steps")

        // Dec 9 (bar 6): the onion skin draws in interpolate mode before any key drawing is picked — it drew
        // nothing there on d2adfd87 ("turned it on and it doesn't work"). On frame 3, the ghost of frame 2's
        // stroke of the active layer, which no phase below edits; read along its middle in one screenshot.
        goToFrame(app, 3)
        let ghostShown = { () -> Bool in
            let ghost = NSPredicate { _, _ in
                guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return false }
                return stride(from: 0.4, through: 0.6, by: 0.05).contains { x in
                    let p = at(x, layer: 0, frame: 1)
                    return !self.isWhitish(pixels.pixel(normalizedX: p.dx, normalizedY: p.dy))
                }
            }
            return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ghost, object: nil)], timeout: 15) == .completed
        }
        XCTAssertTrue(ghostShown(), "PREMISE: on frame 3 the onion skin draws frame 2's stroke")
        enterInterpolateModeAndRetoggleTheOnionSkin(app)
        XCTAssertTrue(ghostShown(), "in interpolate mode with no key drawing picked the onion skin still draws frame 2's stroke")
        attachScreenshot(XCUIScreen.main, "playcheck-onion-in-interpolate-mode")
        checkOnionAfterPickingKeyDrawings(app, canvas, paper: paper)
        leaveInterpolateMode(app)
        phase(app, "onion skin in interpolate mode")

        // Each eraser on its own frame's stroke of the active layer (layer 1, the lowest rows).
        for (mode, frame, x) in [("To Cross", 5, 0.3), ("Cut", 6, 0.45), ("Erase", 4, 0.6)] {
            goToFrame(app, frame)
            selectVectorEraserMode(app, mode)
            // A wide nib, as `VectorEraserUITests`' Mode 3 test sets it: a synthesized drag's samples
            // are far apart, and a line is acted on only where a sample lands within the nib of it.
            setBrushSize(app, tool: "eraser", normalized: 0.35)
            closeEraserPanel(app)
            let row = OwnersScene.row(layer: 0, frame: frame - 1)
            dragOnCanvas(app, from: onHost(paper, x, row - 0.04), to: onHost(paper, x, row + 0.04))
            let erased = waitUntil(canvas, at(x, layer: 0, frame: frame - 1), { !self.isInk($0) }, timeout: 20)
            attachScreenshot(XCUIScreen.main, "playcheck-erase-\(mode)")
            XCTAssertTrue(erased, "the \(mode) eraser took the ink it crossed off frame \(frame)")
            if mode != "To Cross" {
                XCTAssertTrue(waitUntil(canvas, at(0.85, layer: 0, frame: frame - 1), isInk),
                              "the \(mode) eraser left the rest of the stroke on frame \(frame)")
            }
            phase(app, "erase \(mode)")
        }

        XCTAssertTrue(openFillPanel(app))
        app.buttons["toolbar.fillButton"].tap()
        let fillPoint = onHost(paper, 0.5, OwnersScene.row(layer: 0, frame: 3) + OwnersScene.rowStep / 2)
        let pairsBeforeTheFill = Int(readField(app, "rebuilds:")) ?? -1
        canvas.coordinate(withNormalizedOffset: fillPoint).tap()
        XCTAssertTrue(waitUntil(canvas, fillPoint, isInk, timeout: 20),
                      "the fill landed where it was tapped (read \(String(describing: rgbaPixel(of: canvas, at: fillPoint))) "
                      + "at \(fillPoint) of a host \(canvas.frame), paper \(paper))")
        // Dec 8: a fill on the active layer is drawn by the active host — it mints no new live pair beside its
        // own render (the tool sweep's fill drew the active layer over the layers above it, and the pair's strip
        // was granted 190 MiB past the budget here).
        XCTAssertEqual(Int(readField(app, "rebuilds:")) ?? -1, pairsBeforeTheFill,
                       "a fill on the active layer mints no live pair — rebuilds \(pairsBeforeTheFill) -> \(readField(app, "rebuilds:"))")
        phase(app, "fill")

        let undo = app.buttons["sideToolbar.undoButton"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        for _ in 0..<4 { undo.tap() }
        goToFrame(app, 5)
        XCTAssertTrue(waitUntil(canvas, at(0.8, layer: 0, frame: 4), isInk, timeout: 20),
                      "four undos bring back the stroke To Cross took")
        XCTAssertEqual(readFrameLabel(app)?.total, OwnersScene.frames, "the undos stayed inside this session's edits")
        phase(app, "4 undos")

        // Move: frame 5's stroke of layer 1, lassoed with the rectangle, lifted, dragged right and set down.
        // Under Multiply, so the canvas rests on a picture that keeps layer 1's leaf and its host draws only the
        // ink no picture holds (TODO 190/20) — the state a lift on the owner's Test1 starts from (the tool sweep,
        // Dec 7: the rest of the layer vanished while the box was up). Back to Normal once it is set down.
        setBlendMode(app, layerIndex: 0, to: "multiply")
        let row = OwnersScene.row(layer: 0, frame: 4)
        app.buttons["toolbar.selectButton"].tap()
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5))
        rectangle.tap()
        dragOnCanvas(app, from: onHost(paper, 0.05, row - 0.03), to: onHost(paper, 0.5, row + 0.03))
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move lifted the loop into a box")
        XCTAssertTrue(waitUntil(canvas, at(0.85, layer: 0, frame: 4), isInk, timeout: 10),
                      "the stroke outside the loop is drawn while the Move box is up")
        let grab = canvas.coordinate(withNormalizedOffset: at(0.3, layer: 0, frame: 4))
        grab.press(forDuration: 0.5, thenDragTo: grab.withOffset(CGVector(dx: canvas.frame.width * paper.width * 0.1, dy: 0)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(waitUntil(canvas, at(0.85, layer: 0, frame: 4), isInk, timeout: 10),
                      "the stroke outside the loop is drawn while the dragged box is up")
        app.buttons["moveBar.doneButton"].tap()
        // The stroke runs 0.15–0.85 of the paper; the loop took 0.15–0.5 of it, now 0.25–0.6.
        XCTAssertTrue(waitUntil(canvas, at(0.19, layer: 0, frame: 4), { !self.isInk($0) }, timeout: 20),
                      "the moved piece left where it was")
        XCTAssertTrue(waitUntil(canvas, at(0.3, layer: 0, frame: 4), isInk, timeout: 20),
                      "and is set down a tenth of the paper right")
        XCTAssertTrue(waitUntil(canvas, at(0.85, layer: 0, frame: 4), isInk, timeout: 20),
                      "and the stroke outside the loop stayed")
        attachScreenshot(XCUIScreen.main, "playcheck-moved")
        setBlendMode(app, layerIndex: 0, to: "normal")
        phase(app, "move")

        // TODO.md queue (14): the owner's quick translucent strokes, one after another — every one on
        // screen at its lift and on every committed frame after it (`InkContinuityProbe`), so a build
        // whose strokes flicker as they are set down cannot pass the gate. Here, with the canvas still at fit
        // and the edits above done: the brush it leaves half-opaque would make the fill above half-opaque.
        let strokes = layQuickTranslucentStrokes(app, canvas)
        XCTAssertEqual(strokes.watched, 6, "a stroke was not on screen at its lift: \(strokes.state)")
        XCTAssertEqual(strokes.dips, 0, "a committed frame lacked a lifted stroke, drew it twice, or spilled it: \(strokes.state)")
        phase(app, "6 quick strokes")

        // BUGS, "Held stroke cut by the eraser": one more stroke, cut across its end by Cut a moment after its lift while
        // its picture is still being made; the probe reads its middle, clear of the eraser, on every committed frame.
        selectVectorEraserMode(app, "Cut")
        app.buttons["toolbar.brushButton"].tap()
        drawLine(on: canvas, from: onHost(paper, 0.30, 0.12), to: onHost(paper, 0.60, 0.12))
        app.buttons["toolbar.eraserButton"].tap()
        drawLine(on: canvas, from: onHost(paper, 0.56, 0.09), to: onHost(paper, 0.56, 0.15))
        let cutWhile = readField(app, "sandwich:")
        Thread.sleep(forTimeInterval: 4)
        let cutInk = readField(app, "ink:").split(separator: ",").compactMap { Int($0) }
        print("PLAYCHECK stroke cut while held: erased at \(cutWhile), ink \(readField(app, "ink:"))")
        XCTAssertEqual(cutInk.count == 2 ? cutInk[1] : -1, strokes.dips,
                       "the stroke the eraser cut lost its uncut ink on a committed frame: \(canvas.label)")
        app.buttons["toolbar.brushButton"].tap()
        phase(app, "stroke cut while held")

        // TODO 11 (LIQUIFY.md §9.5): a short Liquify grab carries the ink under the finger to where it lifts — the
        // grab at 100 % on the owner's scene, its live lane and its lift — with no answer late (rule 8) and no notice
        // (checked below). Taken on the end point of frame 5's stroke, a point Liquify can move (it moves points only).
        let lateBefore = readField(app, "r1lateBy:")
        app.buttons["toolbar.liquifyButton"].tap()
        let grabFrom = at(0.85, layer: 0, frame: 4)
        let grabTo = onHost(paper, 0.85, row + 0.025)
        XCTAssertTrue(waitUntil(canvas, grabFrom, isInk), "PREMISE: the stroke's end is under the finger")
        XCTAssertTrue(waitUntil(canvas, grabTo, { !self.isInk($0) }), "PREMISE: no ink where the finger lifts")
        canvas.coordinate(withNormalizedOffset: grabFrom)
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: grabTo),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(waitUntil(canvas, grabTo, isInk, timeout: 20), "Liquify carried the grabbed ink to where the finger lifted")
        attachScreenshot(XCUIScreen.main, "playcheck-liquify")
        let lateLiquify = readField(app, "r1lateBy:").split(separator: ",").filter { $0.hasPrefix("liquify") }
        XCTAssertEqual(lateLiquify, lateBefore.split(separator: ",").filter { $0.hasPrefix("liquify") },
                       "no Liquify picture or lift answered late — r1lateBy: \(readField(app, "r1lateBy:")) "
                       + "r1lateLast: \(readField(app, "r1lateLast:")) lqshown: \(readField(app, "lqshown:"))")
        print("PLAYCHECK liquify: lqshown=\(readField(app, "lqshown:")) r1lateLast=\(readField(app, "r1lateLast:"))")
        app.buttons["toolbar.brushButton"].tap()
        phase(app, "liquify grab")

        try panAboveTheDock(app, canvas, stagger: 0)
        Thread.sleep(forTimeInterval: 1)
        phase(app, "pan")
        try pinchAboveTheDock(app, canvas, scale: 2.5)
        Thread.sleep(forTimeInterval: 1)
        try pinchAboveTheDock(app, canvas, scale: 0.4)
        Thread.sleep(forTimeInterval: 2)
        attachScreenshot(XCUIScreen.main, "playcheck-zoomed")
        phase(app, "zoom in and out")

        // TODO (18): an effect switched on and back off on the current layer — the owner's HSV → Normal.
        // The canvas answers each pick (nothing canvas-sized on the main thread: `maskMain:`), and under
        // the grade and back at Normal every frame is baked again within the bound.
        let maskMainBefore = readField(app, "maskMain:")
        pickLayerBlendMode(app, layerIndex: 0, "hsvshift")
        let gradedStart = Date()
        let gradedSettled = XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in self.bakeBarValue(app) == "" }, object: nil)], timeout: 30) == .completed
        print(String(format: "PLAYCHECK effect: under HSV, bars %@ in %.1f s — bar \"%@\" bake=%@ budget=%@ grantsBy=%@ heldBy=%@ refusedBy=%@",
                     gradedSettled ? "settled" : "NOT settled", Date().timeIntervalSince(gradedStart),
                     bakeBarValue(app), readField(app, "bake:"), readField(app, "budget:"), readField(app, "grantsBy:"),
                     readField(app, "heldBy:"), readField(app, "refusedBy:")))
        attachScreenshot(XCUIScreen.main, "playcheck-hsv")
        if !gradedSettled {
            // How late, not only that it was: the bound is asserted below, the rest is evidence for the triage.
            let late = XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in self.bakeBarValue(app) == "" }, object: nil)], timeout: 60) == .completed
            print(String(format: "PLAYCHECK effect: under HSV, bars %@ by %.1f s", late ? "settled" : "still NOT settled",
                         Date().timeIntervalSince(gradedStart)))
        }
        XCTAssertTrue(gradedSettled, "under HSV every frame is baked again within 30 s — bar \"\(bakeBarValue(app))\" "
                      + "bake=\(readField(app, "bake:")) budget=\(readField(app, "budget:")) refusedBy=\(readField(app, "refusedBy:"))")
        pickLayerBlendMode(app, layerIndex: 0, "normal")
        let started = Date()
        let settledBars = NSPredicate { _, _ in self.bakeBarValue(app) == "" }
        let barsSettled = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settledBars, object: nil)],
                                         timeout: 30) == .completed
        print(String(format: "PLAYCHECK effect: back at Normal, bars %@ in %.1f s — bar \"%@\" bake=%@",
                     barsSettled ? "settled" : "NOT settled", Date().timeIntervalSince(started),
                     bakeBarValue(app), readField(app, "bake:")))
        attachScreenshot(XCUIScreen.main, "playcheck-effect-off")
        XCTAssertTrue(barsSettled, "back at Normal every frame is baked again within 30 s — bar \"\(bakeBarValue(app))\" "
                      + "bake=\(readField(app, "bake:")) budget=\(readField(app, "budget:")) waitFail=\(readField(app, "waitFail:"))")
        XCTAssertEqual(readField(app, "maskMain:"), maskMainBefore,
                       "an effect's mask is resolved off the main thread — last at \(readField(app, "maskMainAt:"))")
        phase(app, "effect on and off")

        // TODO 190: a layer's eye is an answer. Hiding a layer the bake has never drawn that way is shown by
        // the live pair (R1) rather than left to the bake, and the pair walks each layer's picture at most
        // once — the owner's hide took 10 s while one pair walked the same layers again for every strip.
        openLayerPanel(app)
        let eye = app.buttons["layerPanel.row.2.visibility"]
        XCTAssertTrue(eye.waitForExistence(timeout: 5), "setup: layer 3's eye")
        let walksBefore = readField(app, "walks:"), rebuildsBefore = Int(readField(app, "rebuilds:")) ?? 0
        eye.tap()
        let hiddenAt = Date()
        let hideSettled = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settledBars, object: nil)],
                                         timeout: 30) == .completed
        let pairWalks = { (field: String) -> Int in
            let counts = field.split(separator: ",").compactMap { Int($0) }
            return counts.count > 2 ? counts[2] : 0
        }
        let walked = pairWalks(readField(app, "walks:")) - pairWalks(walksBefore)
        let pairs = (Int(readField(app, "rebuilds:")) ?? 0) - rebuildsBefore
        print(String(format: "PLAYCHECK hide: bars %@ in %.1f s, %d pairs walked %d layer pictures — walks %@ -> %@",
                     hideSettled ? "settled" : "NOT settled", Date().timeIntervalSince(hiddenAt), pairs, walked,
                     walksBefore, readField(app, "walks:")))
        XCTAssertGreaterThan(pairs, 0, "a hidden layer is answered by the live pair, not left to the bake")
        XCTAssertLessThanOrEqual(walked, OwnersScene.layers,
                                 "the live pair walked \(walked) layer pictures for one hide of \(OwnersScene.layers) layers")
        eye.tap()
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settledBars, object: nil)], timeout: 30)
        phase(app, "hide and show a layer")

        // TODO.md queue (13): nothing in the routine may raise a notice but an undo's own report.
        let notices = readField(app, "notices:").split(separator: ";").map(String.init)
            .filter { $0 != "none" && !$0.hasPrefix("historyUndo=") && !$0.hasPrefix("historyRedo=") }
        XCTAssertEqual(notices, [], "no notice in the routine — notices: \(readField(app, "notices:"))")

        let attachment = XCTAttachment(string: phases.joined(separator: "\n"))
        attachment.name = "Measured footprints by phase"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
