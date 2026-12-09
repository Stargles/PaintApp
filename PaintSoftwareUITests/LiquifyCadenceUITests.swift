import XCTest

/// **Dec 7, on build d2adfd87: Liquify on the owner's Test1 "updates about once every 2 s" while he drags.** His
/// recording: a 400 px Round Soft grab on 'Layer 6' (3,987 strokes) in a folder with an HSV Shift layer, at 5000²;
/// main was idle through the drag. This drives the same thing cold: `UITestSeeds.seedHideSceneIfRequested`'s Test1
/// shape, the top heavy layer selected (its cel holds 4,140 strokes), Liquify, and three slow drags across the
/// scribbles. After each lift it reads `lqshown:` (`StrokeCanvasView.lastLiquifyCadence`: when each live picture
/// reached the screen after touch-down) and prints one `LIQUIFYCADENCE` line — the first picture's wait and the
/// gaps between pictures, p50/p95/max — which the A/B against the pre-scheduler base reads.
///
/// What it asserts always: each drag put live pictures on screen before its lift (the preview ran). The real-time
/// bar (SCHEDULER.md R1: the first picture and every gap ≤ 100 ms) is wall clock, so it is asserted only under
/// `PAINTAPP_BENCH` (TESTING.md: no wall-clock assertions in a clone run); the line is printed either way.
final class LiquifyCadenceUITests: PaintUITestCase {

    /// `UITestSeeds.HideScene`, which this target does not compile.
    private enum Scene {
        static let canvasSize = CGSize(width: 5000, height: 5000)
        /// The top heavy layer — 6,900 × 3/5 strokes on its cel, the owner's Layer 6 — above the graded layer.
        static let heavyLayer = 3
        /// Its scribbles fill the paper's top third.
        static let rows = [0.12, 0.20, 0.28]
        /// The seed's current frame.
        static let currentFrame = 1
    }

    /// One drag's `lqshown:`, `ms,ms,…/lift/touchDown`: the pictures' times after touch-down, the lift's, and how long
    /// the touch-down picture took on the lane (-1 when none was made, absent on a build without it).
    private struct Cadence {
        let shown: [Int]
        let lift: Int
        let touchDown: Int?
        /// `filter` or `cut` (the layer's own picture), or `walk-<why>`.
        let route: String
        init?(_ field: String) {
            let parts = field.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2 || parts.count == 3, let lift = Int(parts[1]) else { return nil }
            self.shown = parts[0].split(separator: ",").compactMap { Int($0) }
            self.lift = lift
            let last = parts.count == 3 ? parts[2].split(separator: ":") : []
            self.touchDown = last.first.flatMap { Int($0) }
            self.route = last.count > 1 ? String(last[1]) : "?"
        }
        /// The waits the artist sees: touch-down to the first picture, then picture to picture.
        var intervals: [Int] { zip([0] + shown, shown).map { $1 - $0 } }
    }

    /// HideSceneUITests' test of the bake bar: whether `value`'s spans (`a-b|c`) hold `frame`.
    private func barCovers(_ value: String, _ frame: Int) -> Bool {
        value.split(separator: "|").contains { span in
            let ends = span.split(separator: "-").compactMap { Int($0.filter(\.isNumber)) }
            guard let first = ends.first else { return false }
            return (first ... (ends.last ?? first)).contains(frame)
        }
    }

    /// The frame on screen (the seed's frame 1) baked and the canvas at rest.
    private func currentFrameSettled(_ app: XCUIApplication) -> Bool {
        sandwichState(app) == "rest" && !barCovers(bakeBarValue(app), Scene.currentFrame)
    }

    private func percentile(_ values: [Int], _ p: Double) -> Int {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return -1 }
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))]
    }

    func testLiquifyLivePicturesFollowASlowDragOnTest1() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedHideScene",
                                "-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes)]
        XCTAssertTrue(launchIntoEditor(app, size: Scene.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 5000×5000 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        // `sandwich:rest` comes before the scene is drawn (a Debug run dragged over blank paper); the frame on screen
        // settled is what HideSceneUITests waits for, and the pictures are drawn by then.
        let drawn = NSPredicate { _, _ in self.currentFrameSettled(app) }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: drawn, object: nil)], timeout: 400),
                       .completed, "PREMISE: the frame on screen settled and at rest; bar \(bakeBarValue(app))")
        openLayerPanel(app)
        let row = app.staticTexts["layerPanel.row.\(Scene.heavyLayer)"]
        // A Debug build drawing the scene can drop the first tap on the button (a run saw the panel stay shut).
        if !row.waitForExistence(timeout: 10), !app.buttons["toolbar.layersButton"].isSelected { openLayerPanel(app) }
        XCTAssertTrue(row.waitForExistence(timeout: 20), "setup: the heavy layer's row")
        row.tap()
        closeLayerRail(app)
        let liquify = app.buttons["toolbar.liquifyButton"]
        XCTAssertTrue(liquify.waitForExistence(timeout: 5), "setup: Liquify")
        liquify.tap()
        let paper = paperRect(in: canvas, canvasSize: Scene.canvasSize)
        func point(_ x: Double, _ y: Double) -> XCUICoordinate {
            // `paperRect` is in the host's normalized coordinates.
            canvas.coordinate(withNormalizedOffset: CGVector(dx: paper.minX + paper.width * x,
                                                             dy: paper.minY + paper.height * y))
        }
        let bench = ProcessInfo.processInfo.environment["PAINTAPP_BENCH"]?.isEmpty == false
        var all: [Int] = []
        for (stroke, y) in Scene.rows.enumerated() {
            let before = readField(app, "lqshown:"), walksBefore = readField(app, "walks:")
            // About 2.7 s across the scribbles, as the owner's drag was.
            point(0.2, y).press(forDuration: 0.05, thenDragTo: point(0.8, y),
                                withVelocity: XCUIGestureVelocity(canvas.frame.width * paper.width * 0.6 / 2.7), thenHoldForDuration: 0)
            // A field that cannot be read (the label mid-update) is not a new cadence: wait for one that parses.
            let lifted = NSPredicate { _, _ in
                let now = self.readField(app, "lqshown:")
                return now != before && Cadence(now) != nil
            }
            let waited = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: lifted, object: nil)], timeout: 90)
            if waited != .completed {
                attachScreenshot(XCUIScreen.main, "stroke \(stroke): no cadence")
                print("LIQUIFYCADENCE stroke=\(stroke) label=\(canvas.label)")
            }
            XCTAssertEqual(waited, .completed, "stroke \(stroke): the lift reported its cadence")
            let field = readField(app, "lqshown:")
            let cadence = try XCTUnwrap(Cadence(field), "stroke \(stroke): lqshown:\(field)")
            let intervals = cadence.intervals
            all += intervals
            print("LIQUIFYCADENCE stroke=\(stroke) pictures=\(cadence.shown.count) first=\(cadence.shown.first ?? -1)"
                  + " p50=\(percentile(intervals, 0.5)) p95=\(percentile(intervals, 0.95)) max=\(intervals.max() ?? -1)"
                  + " lift=\(cadence.lift) touchDown=\(cadence.touchDown.map(String.init) ?? "?"):\(cadence.route) walks=\(walksBefore)->\(readField(app, "walks:")) intervals=\(intervals.map(String.init).joined(separator: ","))")
            XCTAssertGreaterThan(cadence.shown.count, 1, "stroke \(stroke): the live picture moved during the drag")
            if bench {
                XCTAssertLessThanOrEqual(cadence.shown.first ?? .max, 100, "stroke \(stroke): the first picture within R1")
                XCTAssertLessThanOrEqual(percentile(intervals, 0.95), 100, "stroke \(stroke): p95 gap within R1")
            }
            // The lift lands before the next touch-down, so each drag starts from rest.
            // The lift lands, and the frame settles again, before the next touch-down — the artist pausing between
            // strokes. How long that took is printed: it bounds what a quicker next stroke would meet.
            let settling = Date()
            let landed = NSPredicate { _, _ in self.currentFrameSettled(app) }
            let settled = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: landed, object: nil)], timeout: 180)
            print("LIQUIFYCADENCE stroke=\(stroke) settledAfter=\(Int(Date().timeIntervalSince(settling) * 1000))ms \(settled == .completed ? "" : "NOT ")settled")
        }
        print("LIQUIFYCADENCE all n=\(all.count) p50=\(percentile(all, 0.5)) p95=\(percentile(all, 0.95)) max=\(all.max() ?? -1)")
        attachScreenshot(XCUIScreen.main, "after three drags")
    }
}
