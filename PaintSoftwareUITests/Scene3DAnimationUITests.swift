import XCTest

/// **A figure animated from a new document** — FIGURE_3D.md §10 A4, driven the way the artist drives it: Add → 3D
/// Figure; Add Keys on frames 1 and 12 from the cel menu; at frame 12 select the figure and drag its head's dot; then
/// scrub to frame 6 — the head is drawn **between** where it was on 1 and where it was put on 12 (the dots,
/// `canvas.host`'s `s3dots:` field, in window points); after Done the paper itself shows three different figures on
/// 1, 6 and 12 (the screen's pixels). A screenshot at the owner's 1080 × 810.
final class Scene3DAnimationUITests: PaintUITestCase {

    func testPrimeOneAndTwelvePoseAtTwelveScrubToSixIsAnInBetween() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetGallery"]
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "Gallery → New Canvas → Create must land in the editor")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "PREMISE: the canvas is up")

        let paper = paperPoints(canvas)
        XCTAssertGreaterThan(paper.count, Self.samples * Self.samples / 8, "PREMISE: the paper is on screen")

        app.buttons["toolbar.addButton"].tap()
        let row = app.buttons["add.figure3DRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "3D Figure is a row of the Add menu")
        row.tap()
        let standing = waitForFigure(canvas, paper, timeout: 45)
        XCTAssertGreaterThan(standing.count, Self.figureFloor, "PREMISE: the figure is drawn (\(standing.count))")

        // Add Keys on frames 1 and 12 of the figure's block (12 frames: the whole scene); the playhead stays on 12.
        prime(app, frame: 0)
        prime(app, frame: 11)

        app.buttons["toolbar.selectButton"].tap()
        XCTAssertTrue(app.buttons["selectPanel.copyButton"].waitForExistence(timeout: 5), "PREMISE: Select is open")
        canvas.coordinate(withNormalizedOffset: centroid(standing)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["scene3D.figureName"].waitForExistence(timeout: 10),
                      "tapping the figure selects it")
        // The head's dot: the top of the figure stands clear of the 3D bar's card with the timeline open.
        let rest = try XCTUnwrap(dot(app, "head"), "the head's dot is drawn: \(readField(app, "s3dots:"))")
        let card = app.otherElements["bottomDock.card"].frame.insetBy(dx: -24, dy: -24)
        XCTAssertFalse(card.contains(rest), "PREMISE: the head's dot \(rest) is clear of the bar's card \(card)")

        // At frame 12, drag the head's dot to the side: the figure bends at the neck and back, and a pose on one of two
        // primed frames keys what it changed on both.
        at(app, rest).press(forDuration: 0.05, thenDragTo: at(app, rest).withOffset(CGVector(dx: -160, dy: 40)),
                            withVelocity: .slow, thenHoldForDuration: 0.2)
        let posed = try XCTUnwrap(waitForDot(app, "head") { self.distance($0, rest) > 40 })
        XCTAssertGreaterThan(distance(posed, rest), 40, "the head moved on frame 12: \(posed) from \(rest)")
        XCTAssertTrue(app.buttons["scene3D.stepMenu"].waitForExistence(timeout: 5),
                      "the figure is animated: the bar offers ones, twos and threes")
        // The step opens as the app's own menu over the canvas (`CanvasMenu`), never a UIKit one, and a choice sets the
        // step and closes it. Twos, then back to ones so the frames below are timed as before.
        let stepMenu = app.buttons["scene3D.stepMenu"]
        for n in [2, 1] {
            stepMenu.tap()
            XCTAssertTrue(canvasMenu(app, "scene3DStepMenu").waitForExistence(timeout: 5),
                          "the step opens the app's menu over the canvas")
            let row = app.buttons["scene3D.step.\(n)"]
            XCTAssertTrue(row.waitForExistence(timeout: 5), "On \(n)s is a row of the step menu")
            row.tap()
            XCTAssertTrue(canvasMenu(app, "scene3DStepMenu").waitForNonExistence(timeout: 5), "a choice closes the menu")
            XCTAssertTrue(waitFor { stepMenu.value as? String == "\(n)" },
                          "the bar reads On \(n)s: \(String(describing: stepMenu.value))")
        }

        // Scrub: frame 1 shows the head where it was, frame 6 between.
        scrub(app, frame: 0)
        let first = try XCTUnwrap(waitForDot(app, "head") { self.distance($0, rest) < 3 },
                                  "frame 1 keeps the old pose: \(readField(app, "s3dots:")) — \(readField(app, "scene3D:"))")
        XCTAssertLessThan(distance(first, rest), 3, "frame 1 keeps the old pose")
        scrub(app, frame: 5)
        let middle = try XCTUnwrap(waitForDot(app, "head") { self.distance($0, rest) > 10 && self.distance($0, posed) > 10 },
                                   "frame 6: \(readField(app, "s3dots:"))")
        let span = distance(rest, posed)
        XCTAssertGreaterThan(distance(middle, rest), 10, "frame 6 is not frame 1: \(middle)")
        XCTAssertGreaterThan(distance(middle, posed), 10, "frame 6 is not frame 12: \(middle)")
        XCTAssertLessThan(distance(middle, rest), span, "frame 6 lies between: \(middle) from \(rest) to \(posed)")
        XCTAssertLessThan(distance(middle, posed), span, "…from both ends")
        attachScreenshot(XCUIScreen.main, "A4-in-between-live-1080x810")

        // Done: the paper itself shows the three poses.
        app.buttons["scene3D.doneButton"].tap()
        XCTAssertTrue(waitFor { self.readField(app, "scene3D:").hasPrefix("none") }, "the engine is offloaded")
        app.buttons["toolbar.selectButton"].tap()
        XCTAssertTrue(app.buttons["selectPanel.copyButton"].waitForNonExistence(timeout: 5), "PREMISE: Select closed")
        var drawn: [Int: Set<Int>] = [:]
        for frame in [0, 11, 3, 5] {
            scrub(app, frame: frame)
            drawn[frame] = waitForSettledFigure(canvas, paper)
            XCTAssertGreaterThan(drawn[frame]?.count ?? 0, Self.figureFloor,
                                 "frame \(frame + 1) draws the figure after Done (\(drawn[frame]?.count ?? 0)): \(readField(app, "scene3D:")) \(readField(app, "step:")) \(readField(app, "r1last:")) — \(canvas.label)")
        }
        attachScreenshot(XCUIScreen.main, "A4-frame-6-1080x810")
        let one = try XCTUnwrap(drawn[0]), six = try XCTUnwrap(drawn[5]), twelve = try XCTUnwrap(drawn[11])
        XCTAssertGreaterThan(one.symmetricDifference(twelve).count, 6, "PREMISE: frames 1 and 12 differ on screen")
        XCTAssertGreaterThan(six.symmetricDifference(one).count, 2, "frame 6 is drawn unlike frame 1")
        XCTAssertGreaterThan(six.symmetricDifference(twelve).count, 2, "frame 6 is drawn unlike frame 12")
    }

    // MARK: - The timeline

    private func cel(_ app: XCUIApplication) -> XCUIElement {
        let cel = app.otherElements["timeline.cel.1.0"]
        XCTAssertTrue(cel.waitForExistence(timeout: 5), "the figure's block is on the timeline")
        return cel
    }

    private func frameOffset(_ frame: Int) -> CGVector { CGVector(dx: (Double(frame) + 0.5) / 12, dy: 0.5) }

    /// Moves the playhead to `frame` with a tap on the block, raises its menu with a second, and Add Keys.
    private func prime(_ app: XCUIApplication, frame: Int) {
        let target = cel(app).coordinate(withNormalizedOffset: frameOffset(frame))
        target.tap()
        target.tap()
        let add = app.buttons["timeline.menu.Add Keys"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "the second tap raises the cel menu")
        add.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: 5))
    }

    private func scrub(_ app: XCUIApplication, frame: Int) {
        cel(app).coordinate(withNormalizedOffset: frameOffset(frame)).tap()
    }

    /// The figure once two reads a second apart agree.
    private func waitForSettledFigure(_ canvas: XCUIElement, _ paper: [Int], timeout: TimeInterval = 20) -> Set<Int> {
        let deadline = Date().addingTimeInterval(timeout)
        var last = figure(canvas, paper)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 1)
            let now = figure(canvas, paper)
            if now == last, now.count > Self.figureFloor { return now }
            last = now
        }
        return last
    }

    // MARK: - Dots

    /// Where each joint's dot is drawn, in window points, off `s3dots:`.
    private func dots(_ app: XCUIApplication) -> [String: CGPoint] {
        var out: [String: CGPoint] = [:]
        for item in readField(app, "s3dots:").split(separator: ";") {
            let parts = item.split(separator: "@")
            guard parts.count == 2 else { continue }
            let xy = parts[1].split(separator: ":").compactMap { Double($0) }
            if xy.count == 2 { out[String(parts[0])] = CGPoint(x: xy[0], y: xy[1]) }
        }
        return out
    }

    private func dot(_ app: XCUIApplication, _ joint: String, timeout: TimeInterval = 10) -> CGPoint? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let point = dots(app)[joint] { return point }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return nil
    }

    private func waitFor(timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func at(_ app: XCUIApplication, _ point: CGPoint) -> XCUICoordinate {
        let canvas = app.otherElements["canvas.host"], origin = canvas.frame.origin
        return canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x - origin.x,
                                                                                  dy: point.y - origin.y))
    }

    /// Waits for `joint`'s dot to satisfy `condition`, answering where it is then (or last seen).
    private func waitForDot(_ app: XCUIApplication, _ joint: String, timeout: TimeInterval = 10,
                            _ condition: (CGPoint) -> Bool) -> CGPoint? {
        let deadline = Date().addingTimeInterval(timeout)
        var last: CGPoint?
        while Date() < deadline {
            last = dots(app)[joint]
            if let last, condition(last) { return last }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return last
    }

    private func waitForLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, element.label.contains(label) { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    // MARK: - Reading the figure off the screen (A1's sampling)

    private static let samples = 60
    private static let figureFloor = 25

    private func grid() -> [CGPoint] {
        (0..<Self.samples).flatMap { yi in (0..<Self.samples).map { xi in
            CGPoint(x: (Double(xi) + 0.5) / Double(Self.samples), y: (Double(yi) + 0.5) / Double(Self.samples))
        } }
    }

    private func paperPoints(_ canvas: XCUIElement) -> [Int] {
        guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return [] }
        let points = grid()
        return points.indices.filter { index in
            let p = pixels.pixel(normalizedX: points[index].x, normalizedY: points[index].y)
            return min(p.r, p.g, p.b) > 246
        }
    }

    private func figure(_ canvas: XCUIElement, _ paper: [Int]) -> Set<Int> {
        guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return [] }
        let points = grid()
        return Set(paper.filter { index in
            let p = pixels.pixel(normalizedX: points[index].x, normalizedY: points[index].y)
            let (r, g, b) = (Int(p.r), Int(p.g), Int(p.b))
            let high = max(r, g, b), low = min(r, g, b)
            return high - low < 24 && high < 246 && high > 50
        })
    }

    private func waitForFigure(_ canvas: XCUIElement, _ paper: [Int], timeout: TimeInterval = 15) -> Set<Int> {
        let deadline = Date().addingTimeInterval(timeout)
        var points = figure(canvas, paper)
        while Date() < deadline, points.count <= Self.figureFloor {
            Thread.sleep(forTimeInterval: 0.5)
            points = figure(canvas, paper)
        }
        Thread.sleep(forTimeInterval: 1)
        return figure(canvas, paper)
    }

    private func waitForChange(_ canvas: XCUIElement, _ paper: [Int], from: Set<Int>,
                               timeout: TimeInterval = 15) -> Set<Int> {
        let deadline = Date().addingTimeInterval(timeout)
        var points = figure(canvas, paper)
        while Date() < deadline, points == from || points.count <= Self.figureFloor {
            Thread.sleep(forTimeInterval: 0.5)
            points = figure(canvas, paper)
        }
        Thread.sleep(forTimeInterval: 1)
        return figure(canvas, paper)
    }

    private func overlap(_ a: Set<Int>, _ b: Set<Int>) -> Double {
        let union = a.union(b).count
        return union == 0 ? 1 : Double(a.intersection(b).count) / Double(union)
    }

    private func centroid(_ indices: Set<Int>) -> CGVector {
        let points = grid(), n = Double(max(indices.count, 1))
        return CGVector(dx: indices.reduce(0) { $0 + points[$1].x } / n, dy: indices.reduce(0) { $0 + points[$1].y } / n)
    }
}
