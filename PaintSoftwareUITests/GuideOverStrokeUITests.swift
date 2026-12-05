import XCTest

/// **A layer above a live stroke stays on the canvas while the pen is down** — TODO (160)(b). The
/// owner, 2026-10-10: *"If i also have my drawing guide over the drawing and draw, it again disappears
/// but when I am drawing brushstrokes … There's also the solution of rendering only the brush stroke
/// without the compositing, and once the stroke ends, it joins down. That is an acceptable fix."*
///
/// While a stroke is down the canvas shows the live pair, with the stroke's host in its middle. Cut
/// around the host, the layers above it are composited onto transparency — exact for plain layers, and
/// for the drawing Guide (an effect: lines drawn over whatever it sits on) nothing at all, which is the
/// report. Where a layer above blends or grades the host is drawn over one picture of everything else
/// (`LivePairCut.overHost`): the guide stays exactly as it is at rest, the stroke is drawn over it, and
/// when the stroke's bake lands it joins down under the guide's lines.
///
/// **Cold start, the artist's way**, and what is asserted is **drawn**, read by a second thread while the
/// pen is held still at the end of the stroke (`MidGestureSampler` — the press is synchronous).
final class GuideOverStrokeUITests: PaintUITestCase {

    /// The stroke drawn from `from` to `to` (paper fractions), held four seconds at its end while the
    /// screen is read at `points`; returns the samples taken with the pen certainly down.
    private func strokeHolding(_ canvas: XCUIElement, _ paper: CGRect, from: (Double, Double), to: (Double, Double),
                               reading points: [CGPoint], _ what: String) -> [MidGestureSampler.Sample] {
        let start = canvas.coordinate(withNormalizedOffset: onHost(paper, from.0, from.1))
        let end = canvas.coordinate(withNormalizedOffset: onHost(paper, to.0, to.1))
        return samplesDuring(points, what) {
            start.press(forDuration: 0.3, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 4.0)
        }
    }

    /// **The owner's report**: the Guide over the drawing, a stroke held on the drawing. The grid stays
    /// on the paper for the whole stroke; under the pen the stroke is drawn over the guide's lines — the
    /// owner's *"rendering only the brush stroke without the compositing"* — and once its bake lands the
    /// lines are drawn over it again: it has joined down into its place under the guide.
    ///
    /// What the artist does next, at every step: draw on Layer 1, add the Guide over it (`+` → Value
    /// Layer → Guide), choose Layer 1 again, draw — the grid stays — lift, and the stroke settles under
    /// the grid like the rest of the drawing.
    func testAGuideAboveStaysOnTheCanvasThroughAStrokeAndTheStrokeJoinsDownUnderIt() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        setBrushSize(app, normalized: 0.2)
        addDrawingGuide(app, landingAt: 1)
        openLayerPanel(app)
        let drawing = app.staticTexts["layerPanel.row.0"]
        XCTAssertTrue(drawing.waitForExistence(timeout: 5))
        drawing.tap()
        closeLayerRail(app)
        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 30, "PREMISE: the Guide engages the compositor and its bake lands"))

        let guide = paperPatch(canvas, paper, x: 0.55...0.85, y: 0.12...0.2)
        let stroke = paperRow(canvas, paper, x: 0.2...0.4, y: 0.3)
        assertAboveTheDock(app, canvas, dy: onHost(paper, 0, 0.3).dy, "the stroke's row")
        let before = readScreenNow(guide).filter(isGuideBlue).count
        XCTAssertGreaterThan(before, 10, "PREMISE: the grid is on the paper (\(before) of \(guide.count) probes)")

        let held = strokeHolding(canvas, paper, from: (0.15, 0.3), to: (0.45, 0.3), reading: guide + stroke, "guide above")
        for sample in held {
            let shown = sample.pixels.prefix(guide.count).filter(isGuideBlue).count
            XCTAssertGreaterThan(shown, before / 3, "the guide over the drawing left the canvas while the pen was down "
                                 + "(\(shown) of \(guide.count) probes blue, \(before) before the stroke)")
        }
        // The samples from the hold at the stroke's end, where the stroke covers the whole row.
        let drawn = held.filter { $0.pixels.suffix(stroke.count).filter(isInk).count * 10 >= stroke.count * 9 }
        XCTAssertFalse(drawn.isEmpty, "the stroke never covered its row under the pen")
        for sample in drawn {
            XCTAssertEqual(sample.pixels.suffix(stroke.count).filter(isGuideBlue).count, 0,
                           "under the pen the stroke is drawn over the guide's lines, without the compositing — "
                           + "the owner's ruling — not graded by the guide on every dab")
        }

        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 30, "the stroke's bake lands"))
        let after = readScreenNow(guide + stroke)
        let joined = after.suffix(stroke.count)
        attachScreenshot(app, "stroke-joined-down-under-the-guide")
        XCTAssertGreaterThan(joined.filter(isInk).count, stroke.count / 3, "the stroke is still drawn")
        XCTAssertGreaterThan(joined.filter(isGuideBlue).count, 0,
                             "once its bake lands the guide's lines cross the stroke: it joined down into its place under the guide")
        XCTAssertGreaterThan(after.prefix(guide.count).filter(isGuideBlue).count, before / 3, "and the grid is still on the paper")
    }

    /// **A plain layer over the drawing is exact, and stays so**: the stroke's host sits between the two
    /// halves, under the red line above it, for the whole stroke and after — the case that never needed
    /// the picture over the host, pinned so that a document with a plain guide does not start drawing
    /// the stroke on top. The Guide is under the drawing here, which is what engages the compositor and
    /// stays on the canvas through the stroke too.
    func testAPlainLayerAboveStaysOverAStrokeWhileThePenIsDown() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        setBrushSize(app, normalized: 0.2)
        addDrawingGuide(app, landingAt: 1)
        openLayerPanel(app)
        addVectorLayerFromOpenPanel(app)
        addVectorLayerFromOpenPanel(app)
        closeLayerRail(app)
        setBrushColor(app, hex: "FF0000")
        drawLine(on: canvas, from: onHost(paper, 0.3, 0.2), to: onHost(paper, 0.3, 0.4))
        returnTheBrushToBlack(app)
        openLayerPanel(app)
        let drawing = app.staticTexts["layerPanel.row.2"]
        XCTAssertTrue(drawing.waitForExistence(timeout: 5))
        drawing.tap()
        closeLayerRail(app)
        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 30, "PREMISE: the Guide engages the compositor and its bake lands"))

        let crossing = CGPoint(x: canvas.frame.minX + canvas.frame.width * onHost(paper, 0.3, 0.3).dx,
                               y: canvas.frame.minY + canvas.frame.height * onHost(paper, 0.3, 0.3).dy)
        let guide = paperPatch(canvas, paper, x: 0.55...0.85, y: 0.12...0.2)
        let before = readScreenNow(guide + [crossing])
        XCTAssertTrue(isRed(before.last ?? nil), "PREMISE: the red line above is where the stroke will cross it")
        let blue = before.prefix(guide.count).filter(isGuideBlue).count
        XCTAssertGreaterThan(blue, 10, "PREMISE: the grid below is on the paper")

        let held = strokeHolding(canvas, paper, from: (0.15, 0.3), to: (0.45, 0.3), reading: guide + [crossing], "plain above")
        for sample in held {
            XCTAssertTrue(isRed(sample.pixels.last ?? nil),
                          "the red layer above was not over the stroke while the pen was down: \(String(describing: sample.pixels.last ?? nil))")
            XCTAssertGreaterThan(sample.pixels.prefix(guide.count).filter(isGuideBlue).count, blue / 3,
                                 "the guide below left the canvas while the pen was down")
        }
        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 30, "the stroke's bake lands"))
        XCTAssertTrue(isRed(readScreenNow([crossing]).first ?? nil), "and the red line is over the stroke at rest")
    }

    /// **A stroke started after the budget took the live pair** (TODO (18) item 5): at rest under a
    /// grade the hidden pair is `.unlikely` and the bake may take it; a touch-down then finds no pair.
    /// Every layer must stay where it is through the whole stroke — the guide below on the paper, the
    /// red line above over the stroke, no frame of paper where a layer was — and the stroke must still
    /// show while the pen is down. `-uiTestLivePairTakenAtRest` takes the pair the moment it is hidden
    /// and keeps the bake from giving it back, the state pc8's long bake left, on a small scene.
    func testAStrokeStartedAfterTheBudgetTookThePairShowsEveryLayer() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestLivePairTakenAtRest")
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        setBrushSize(app, normalized: 0.2)
        addDrawingGuide(app, landingAt: 1)
        openLayerPanel(app)
        addVectorLayerFromOpenPanel(app)
        addVectorLayerFromOpenPanel(app)
        closeLayerRail(app)
        setBrushColor(app, hex: "FF0000")
        drawLine(on: canvas, from: onHost(paper, 0.3, 0.2), to: onHost(paper, 0.3, 0.4))
        returnTheBrushToBlack(app)
        openLayerPanel(app)
        let drawing = app.staticTexts["layerPanel.row.2"]
        XCTAssertTrue(drawing.waitForExistence(timeout: 5))
        drawing.tap()
        closeLayerRail(app)
        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 30, "PREMISE: the Guide engages the compositor and its bake lands"))
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !canvas.label.contains(" pair:taken") { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertTrue(canvas.label.contains(" pair:taken"), "PREMISE: the budget took the hidden pair (\(canvas.label.prefix(200)))")

        let crossing = CGPoint(x: canvas.frame.minX + canvas.frame.width * onHost(paper, 0.3, 0.3).dx,
                               y: canvas.frame.minY + canvas.frame.height * onHost(paper, 0.3, 0.3).dy)
        let guide = paperPatch(canvas, paper, x: 0.55...0.85, y: 0.12...0.2)
        let stroke = paperRow(canvas, paper, x: 0.36...0.42, y: 0.3)
        let before = readScreenNow(guide + [crossing])
        XCTAssertTrue(isRed(before.last ?? nil), "PREMISE: the red line above is where the stroke will cross it")
        let blue = before.prefix(guide.count).filter(isGuideBlue).count
        XCTAssertGreaterThan(blue, 10, "PREMISE: the grid below is on the paper")

        let held = strokeHolding(canvas, paper, from: (0.15, 0.3), to: (0.45, 0.3),
                                 reading: guide + [crossing] + stroke, "pair taken")
        XCTAssertFalse(held.isEmpty, "PREMISE: the screen was read while the pen was down")
        for sample in held {
            let crossingPixel = sample.pixels[guide.count]
            XCTAssertTrue(isRed(crossingPixel),
                          "with the pair taken, the red layer above was not over the stroke while the pen was down: \(String(describing: crossingPixel))")
            XCTAssertGreaterThan(sample.pixels.prefix(guide.count).filter(isGuideBlue).count, blue / 3,
                                 "with the pair taken, the guide below left the canvas while the pen was down")
        }
        let inked = held.filter { $0.pixels.suffix(stroke.count).filter(isInk).count * 10 >= stroke.count * 9 }
        XCTAssertFalse(inked.isEmpty, "with the pair taken, the stroke never showed under the pen "
                       + "(\(held.count) samples over the hold)")
        if let last = held.last {
            XCTAssertGreaterThanOrEqual(last.pixels.suffix(stroke.count).filter(isInk).count * 10, stroke.count * 9,
                                        "the stroke must be on screen by the end of a four-second hold")
        }
        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 30, "the stroke's bake lands"))
        XCTAssertTrue(isRed(readScreenNow([crossing]).first ?? nil), "and the red line is over the stroke at rest")
        XCTAssertGreaterThan(readScreenNow(stroke).filter(isInk).count * 10, stroke.count * 9, "and the stroke stays")
    }

    /// **How long the first ink of a stroke takes to reach the screen on the owner's scene** (TODO (18),
    /// SCHEDULER.md: a touch outranks everything) — opt-in (`PAINTAPP_FIRSTINK=1`), a measurement, not a
    /// gate: no wall clock is asserted (docs/TESTING.md). `PAINTAPP_FIRSTINK_TAKE=1` launches with
    /// `-uiTestLivePairTakenAtRest`, the state a long bake leaves, so the touch-down finds no pair.
    /// The stroke runs down the paper's left margin, clear of the scene's rows; the probes sit where
    /// it begins, and the reading is the first screenshot after the press that shows ink there.
    func testFirstInkOnTheOwnersSceneMeasured() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["PAINTAPP_FIRSTINK"] == "1" else { throw XCTSkip("opt-in: PAINTAPP_FIRSTINK=1") }
        let take = env["PAINTAPP_FIRSTINK_TAKE"] == "1"
        let (app, canvas) = launchOwnersScene(take ? ["-uiTestLivePairTakenAtRest"] : [])
        waitForEveryFrameBaked(app)
        Thread.sleep(forTimeInterval: 3)
        if take {
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline, !canvas.label.contains(" pair:taken") { Thread.sleep(forTimeInterval: 0.1) }
            XCTAssertTrue(canvas.label.contains(" pair:taken"), "PREMISE: the budget took the hidden pair")
        }
        let paper = paperRect(in: canvas, canvasSize: OwnersScene.canvasSize)
        let frame = canvas.frame
        func screen(_ x: Double, _ y: Double) -> CGPoint {
            let v = onHost(paper, x, y)
            return CGPoint(x: frame.minX + frame.width * v.dx, y: frame.minY + frame.height * v.dy)
        }
        let probes = stride(from: 0.30, through: 0.34, by: 0.005).flatMap { y in
            [-0.004, 0.0, 0.004].map { screen(0.07 + $0, y) }
        }
        let before = readScreenNow(probes)
        XCTAssertEqual(before.filter(isInk).count, 0, "PREMISE: the margin is paper where the stroke begins")
        let start = canvas.coordinate(withNormalizedOffset: onHost(paper, 0.07, 0.30))
        let end = canvas.coordinate(withNormalizedOffset: onHost(paper, 0.07, 0.60))
        let sampler = MidGestureSampler(points: probes, interval: 0.02)
        let pressed = CFAbsoluteTimeGetCurrent()
        sampler.start()
        start.press(forDuration: 0.3, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 1.0)
        let samples = sampler.stop()
        let first = samples.first { $0.pixels.contains(where: isInk) }
        let state = canvas.label
        let line = String(format: "FIRSTINK take=%d first ink %@ after the press (%d samples, %.0f ms apart on average); %@",
                          take ? 1 : 0, first.map { String(format: "%.0f ms", ($0.finished - pressed) * 1000) } ?? "never",
                          samples.count,
                          samples.count > 1 ? (samples.last!.finished - samples.first!.finished) * 1000 / Double(samples.count - 1) : 0,
                          String(state.prefix(400)))
        print(line)
        let note = XCTAttachment(string: line)
        note.lifetime = .keepAlways
        add(note)
        XCTAssertNotNil(first, "the stroke never showed under the pen")
    }
}
