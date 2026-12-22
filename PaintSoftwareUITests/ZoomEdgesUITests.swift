import XCTest

/// **Zooming out never reveals an empty edge** — SCHEDULER_DESIGN.md §6's S2 proof, on the artist's path:
/// the owner's Test1 shape opened cold (5000², five layers, baked), zoomed in on a corner, then pinched out
/// to the whole canvas. The owner's report: *"the revealed edges appear late after zooming out."*
///
/// The window surface the bake is drawn through holds the screen's pixels as of its last draw, and a pinch
/// out outruns it: the canvas the container uncovers has nothing under it until the redraw lands. With the
/// window draw slowed (`-uiTestSlowWindowDrawMillis`, simulator-only) that gap is seconds wide and a
/// screenshot taken the instant the fingers lift reads it — the margin's grey where the paper should be.
/// Every sample is taken **before** the redraw can land.
final class ZoomEdgesUITests: PaintUITestCase {

    private func zoomCounts(_ app: XCUIApplication) throws -> (full: Int, main: Int, stale: Int) {
        let fields = readField(app, "zoom:").split(separator: ",").compactMap { Int($0) }
        return try XCTUnwrap(fields.count == 3 ? (fields[0], fields[1], fields[2]) : nil,
                             "the screen must report its reads and stale draws")
    }

    /// Samples across the visible paper: the fraction of a 9×7 grid that is paper-white or ink.
    private func paperFraction(_ app: XCUIApplication, _ canvas: XCUIElement) -> (fraction: Double, grey: [String]) {
        let paper = paperRect(in: canvas, canvasSize: OwnersScene.canvasSize)
        let visible = visiblePaperRect(app, in: canvas, canvasSize: OwnersScene.canvasSize)
        guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return (0, ["no screenshot"]) }
        var inside = 0, total = 0
        var grey: [String] = []
        for column in 0..<9 {
            for row in 0..<7 {
                let x = 0.04 + 0.92 * Double(column) / 8
                // Rows over the visible band only: the toolbar and the dock are not the picture.
                let y = Double(visible.minY) + (Double(visible.height) - 0.02) * (0.01 + 0.98 * Double(row) / 6)
                let point = CGVector(dx: paper.minX + paper.width * x, dy: y)
                guard point.dy > visible.minY, point.dy < visible.maxY else { continue }
                total += 1
                let px = pixels.pixel(normalizedX: point.dx, normalizedY: point.dy)
                if isWhitish(px) || isInk(px) { inside += 1 } else { grey.append("(\(column),\(row))=\(px)") }
            }
        }
        return (total == 0 ? 0 : Double(inside) / Double(total), grey)
    }

    func testPinchingOutFromACornerNeverLeavesAnEmptyEdge() throws {
        let (app, canvas) = launchOwnersScene(["-uiTestSlowWindowDrawMillis", "2500"])
        waitForEveryFrameBaked(app)
        // The reduced whole picture is made once the frame has been still for 0.3 s; the slowed draw
        // of the window surface itself is long over by the time a pinch is made.
        Thread.sleep(forTimeInterval: 6)
        let pictureAtFit = readField(app, "picture:")
        let start = try zoomCounts(app)
        print("ZOOMEDGES picture at fit: \(pictureAtFit)")
        let fit = paperFraction(app, canvas)
        XCTAssertTrue(framesShown(app, canvas).allSatisfy { $0 == "0" }, "PREMISE: the frame's ink shows at fit")
        XCTAssertGreaterThan(fit.fraction, 0.95, "PREMISE: at fit the visible paper is all paper: \(fit.grey)")

        try pinchAboveTheDock(app, canvas, scale: 3)
        Thread.sleep(forTimeInterval: 8)
        let zoomed = readField(app, "xform:")
        let pictureZoomed = readField(app, "picture:")
        let end = try zoomCounts(app)
        print("ZOOMREAD \(pictureAtFit) -> \(pictureZoomed), before \(start), after \(end)")
        attachScreenshot(XCUIScreen.main, "zoom-edges-sharp")
        XCTAssertEqual(end.full, start.full, "zooming in on part of the frame must not read whole full levels")
        XCTAssertEqual(end.main, 0, "no file decode on the drawing thread")
        XCTAssertEqual(end.stale, start.stale, "a draw the zoom has left cannot replace the current picture")
        // A tile is ~249 points across at 3x fit on the artist's iPad. Cross one and turn
        // around the same point, then reverse both before the delayed draw can replace the front.
        let centre = logicalAppPoint(in: canvas.frame, normalizedOffset: CGVector(dx: 0.35, dy: 0.32))
        func pair(_ dx: CGFloat, _ turn: CGFloat) -> (CGPoint, CGPoint) {
            func finger(_ d: CGFloat) -> CGPoint {
                CGPoint(x: centre.x + dx + d * cos(turn), y: centre.y + d * sin(turn))
            }
            return (finger(-60), finger(60))
        }
        let a = pair(0, 0), b = pair(285, 0.23)
        try twoFingerGesture(from: a, to: b, stagger: 0, duration: 0.4)
        let turned = readTransform(app)
        XCTAssertGreaterThan(abs(Double(turned.split(separator: ",").dropFirst().first ?? "") ?? 0), 0.1,
                             "the turn must reach the drawing")
        try twoFingerGesture(from: b, to: a, stagger: 0, duration: 0.4)
        Thread.sleep(forTimeInterval: 6)
        let reversed = try zoomCounts(app)
        print("ZOOMREVERSE \(zoomed) -> \(turned) -> \(readTransform(app)), \(reversed)")
        XCTAssertEqual(reversed.stale, start.stale, "a superseded window must not land after reversing a pan")
        XCTAssertEqual(reversed.full, start.full, "a new window still needs only its part of the file")
        try pinchAboveTheDock(app, canvas, scale: 1.0 / 3)
        // The fingers have just lifted: the surface's redraw is 2.5 s away.
        let revealed = paperFraction(app, canvas)
        attachScreenshot(XCUIScreen.main, "zoom-edges-after-pinch-out")
        print("ZOOMEDGES xform zoomed \(zoomed) -> out \(readField(app, "xform:")); paper fraction \(revealed.fraction); grey \(revealed.grey.prefix(6))")
        XCTAssertGreaterThan(revealed.fraction, 0.95,
                             "every canvas pixel the pinch out revealed shows the frame, not the margin: \(revealed.grey)")
        // Paper is white whether or not the frame is drawn there, so the probe that matters reads the
        // frame's own ink: every visible layer's stroke, at two columns, in the first frame after the pinch.
        for x in [0.5, 0.8] {
            let shown = framesShown(app, canvas, x: x)
            XCTAssertFalse(shown.isEmpty, "PREMISE: layer rows are above the dock")
            XCTAssertTrue(shown.allSatisfy { $0 == "0" },
                          "the revealed canvas shows the frame's ink at column \(x) before the window redraw lands: \(shown)")
        }
        // **Back at fit the screen lets the full-size bake go for the half it holds at fit** (TODO (18)):
        // kept, it is a canvas-sized picture (95 MiB at 5000²) the screen does not need, and a graded bake
        // after a zoom could not fit beside it.
        XCTAssertNotEqual(pictureZoomed, pictureAtFit, "PREMISE: zoomed in, the screen holds the full-size bake")
        let backToFit = NSPredicate { _, _ in self.readField(app, "picture:") == pictureAtFit }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: backToFit, object: nil)], timeout: 10),
                       .completed, "back at fit the screen still holds \(readField(app, "picture:")), not \(pictureAtFit)")
    }

    /// The frames whose ink shows on the zoomed canvas: which of the seeded rows on screen at a column clear of the
    /// rails are inked, by frame — and which frames have a row there at all. `fit` is `xform:` before the zoom.
    private func framesShownZoomed(_ app: XCUIApplication, _ canvas: XCUIElement, fit: [Double]) -> (inked: Set<Int>, whole: Set<Int>) {
        let now = readTransform(app).split(separator: ",").compactMap { Double($0) }
        guard fit.count == 4, now.count == 4, let pixels = ScreenshotPixels(canvas.screenshot().image) else { return ([], []) }
        let paper = paperRect(in: canvas, canvasSize: OwnersScene.canvasSize)
        let height = Double(canvas.frame.height), ratio = now[0] / fit[0]
        let top = toolbarBottom(app, canvas) + 0.02, bottom = dockTop(app, canvas) - 0.02
        var rows: [Int: [Bool]] = [:]
        for layer in 0..<OwnersScene.layers {
            for frame in 0..<OwnersScene.frames {
                let atFit = Double(paper.minY) + Double(paper.height) * OwnersScene.row(layer: layer, frame: frame)
                let y = 0.5 + now[3] / height + ratio * (atFit - 0.5 - fit[3] / height)
                guard y > top, y < bottom else { continue }
                rows[frame, default: []].append(isInk(pixels.pixel(normalizedX: 0.6, normalizedY: y)))
            }
        }
        return (Set(rows.filter { $0.value.contains(true) }.keys), Set(rows.filter { $0.value.allSatisfy { $0 } }.keys))
    }

    private func settles(_ app: XCUIApplication, _ canvas: XCUIElement, fit: [Double], onFrame frame: Int, _ what: String) {
        var shown = framesShownZoomed(app, canvas, fit: fit)
        let end = Date().addingTimeInterval(10)
        while Date() < end, shown.inked != [frame] || shown.whole != [frame] { shown = framesShownZoomed(app, canvas, fit: fit) }
        XCTAssertEqual(shown.inked, [frame], "\(what): frames with ink on screen")
        XCTAssertEqual(shown.whole, [frame], "\(what): frames with all their ink on screen")
    }

    /// **Play, zoomed in, shows the frames it plays** — whole full-size ones, never a part and never two mixed — and
    /// stopping leaves the frame it stopped on, sharp.
    func testPlayingZoomedInShowsItsFramesAndStopsSharp() throws {
        let (app, canvas) = launchOwnersScene()
        waitForEveryFrameBaked(app)
        let fit = readTransform(app).split(separator: ",").compactMap { Double($0) }
        try pinchAboveTheDock(app, canvas, scale: 3)
        settles(app, canvas, fit: fit, onFrame: 0, "zoomed in")
        let play = app.buttons["timeline.playButton"]
        play.tap()
        var pictures = Set<String>(), seen: [Set<Int>] = []
        let end = Date().addingTimeInterval(12)
        while Date() < end {
            pictures.insert(readField(app, "picture:"))
            seen.append(framesShownZoomed(app, canvas, fit: fit).inked)
        }
        play.tap()
        print("ZOOMPLAY pictures \(pictures.sorted()) samples \(seen.map { $0.sorted() })")
        XCTAssertTrue(seen.allSatisfy { $0.count <= 1 }, "playing never mixes frames: \(seen)")
        XCTAssertGreaterThanOrEqual(Set(seen.flatMap { $0 }).count, 3, "play shows the frames it plays: \(seen.map { $0.sorted() })")
        XCTAssertFalse(pictures.contains { $0.contains("+") }, "no part of a frame is played: \(pictures.sorted())")
        let stopped = try XCTUnwrap(readFrameLabel(app)?.current) - 1
        settles(app, canvas, fit: fit, onFrame: stopped, "stopped")
        let sharp = NSPredicate { _, _ in
            ["bake@5000x5000", "bake@2500x2500+"].contains { self.readField(app, "picture:").hasPrefix($0) }
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: sharp, object: nil)], timeout: 10), .completed,
                       "stopped, the zoom is sharp: \(readField(app, "picture:"))")
    }

    /// **A stopped zoom is sharp through everything done to it** — VIEWPORT_RENDER.md §4, V4's acceptance on the artist's
    /// path: the 5000² scene zoomed three times into a corner, stepped and drawn on. Each time it settles, the screen
    /// holds the part of the frame it shows at full size (`picture:`'s `+<w>x<h>`), without one whole full-size read, and
    /// never the wrong frame or a lost stroke.
    func testAStoppedZoomIsSharpAgainAfterAStepAndAStroke() throws {
        let (app, canvas) = launchOwnersScene()
        waitForEveryFrameBaked(app)
        let fit = readTransform(app).split(separator: ",").compactMap { Double($0) }
        let start = try zoomCounts(app)
        func settlesSharp(_ what: String, timeout: TimeInterval = 10) {
            let sharp = NSPredicate { _, _ in self.readField(app, "picture:").hasPrefix("bake@2500x2500+") }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: sharp, object: nil)], timeout: timeout),
                           .completed, "\(what): the screen holds \(readField(app, "picture:"))")
        }

        try pinchAboveTheDock(app, canvas, scale: 3)
        settlesSharp("zoomed in")
        settles(app, canvas, fit: fit, onFrame: 0, "zoomed in")
        attachScreenshot(XCUIScreen.main, "stopped-zoom-sharp")

        app.buttons["timeline.stepForwardButton"].tap()
        settles(app, canvas, fit: fit, onFrame: 1, "stepped")
        settlesSharp("stepped")
        let stepped = try zoomCounts(app)
        XCTAssertEqual(stepped.full, start.full, "a zoom and a step read no whole full-size frame")

        // The gap between two rows, found on screen: a stroke there is this test's and no seeded one's.
        let pixels = try XCTUnwrap(ScreenshotPixels(canvas.screenshot().image))
        let top = toolbarBottom(app, canvas) + 0.06, bottom = dockTop(app, canvas) - 0.06
        let y = try XCTUnwrap(stride(from: top, to: bottom, by: 0.01).first { y in
            stride(from: y - 0.04, through: y + 0.04, by: 0.004).allSatisfy {
                isWhitish(pixels.pixel(normalizedX: 0.6, normalizedY: $0))
            }
        }, "PREMISE: a clear band to draw in")
        let drawn = CGVector(dx: 0.6, dy: y), beforeStroke = try zoomCounts(app)
        drawLine(on: canvas, from: CGVector(dx: 0.45, dy: y), to: CGVector(dx: 0.75, dy: y))
        XCTAssertTrue(waitUntil(canvas, drawn, isInk, timeout: 10), "the stroke shows")
        var lost = 0
        let settle = Date().addingTimeInterval(60)
        while Date() < settle, !readField(app, "picture:").hasPrefix("bake@2500x2500+") || !bakeBarValue(app).isEmpty {
            if !isInk(ScreenshotPixels(canvas.screenshot().image)?.pixel(normalizedX: drawn.dx, normalizedY: drawn.dy)) { lost += 1 }
        }
        XCTAssertEqual(lost, 0, "the stroke never leaves the screen while its frame is baked")
        settlesSharp("drawn on")
        XCTAssertTrue(waitUntil(canvas, drawn, isInk, timeout: 5), "the stroke is in the sharp picture")
        attachScreenshot(XCUIScreen.main, "stopped-zoom-drawn-on")
        let after = try zoomCounts(app)
        print("ZOOMSTAYS start \(start) stepped \(stepped) before the stroke \(beforeStroke) after \(after)")
        XCTAssertEqual(after.full, beforeStroke.full, "an edit reads its part, not the whole frame")
        XCTAssertEqual(after.main, 0, "no file decode on the drawing thread")
        XCTAssertEqual(after.stale, start.stale, "nothing drawn for another view was shown")
    }
}
