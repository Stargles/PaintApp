import XCTest

/// **Cold-start reachability for posing (FIGURE_3D.md §10 A3).** From a new document: Add → 3D Figure, open Select,
/// tap the figure — joint dots appear on it — drag the right hand's dot 200 pt: the hand moves on screen and the
/// shoulder does not; tap the left foot's dot, tap **Pin**, drag the hips' dot down: the pinned foot stays where it
/// was and the hips go down; one Undo puts the hips back, and another the hand. The dots are read where they are drawn
/// (`canvas.host`'s `s3dots:` field, window points) and the figure's change off the screen's pixels.
///
/// What the artist does next, at every step: with the figure selected (Select, then tap it), blue dots sit on its
/// joints. Drag a hand or a foot dot and the limb follows; an elbow or knee dot swings the limb; the hips' dot moves
/// the whole figure. Tap a dot to see its angles as sliders on the bar; tap a hand or a foot dot, then Pin, to keep
/// it where it is (it turns into an orange ring). The bar's Pose and Hands menus set a whole pose or a hand; Reset
/// Pose stands the figure up again. Each drag, slider, preset or reset is one Undo.
final class Scene3DPoseUITests: PaintUITestCase {

    func testDragAHandDotPinAFootDragTheHipsAndUndo() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetGallery"]
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "Gallery → New Canvas → Create must land in the editor")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "PREMISE: the canvas is up")
        app.buttons["timeline.collapseButton"].tap()
        Thread.sleep(forTimeInterval: 1)
        let paper = paperPoints(canvas)
        XCTAssertGreaterThan(paper.count, Self.samples * Self.samples / 8, "PREMISE: the paper is on screen")

        app.buttons["toolbar.addButton"].tap()
        let row = app.buttons["add.figure3DRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "3D Figure is a row of the Add menu")
        row.tap()
        let standing = waitForFigure(canvas, paper, timeout: 45)
        XCTAssertGreaterThan(standing.count, Self.figureFloor, "PREMISE: the figure is drawn (\(standing.count))")

        // Select, then tap the figure. The timeline was folded away first, so the 3D bar's card sits between the hand
        // and the feet rather than over the hand.
        app.buttons["toolbar.selectButton"].tap()
        XCTAssertTrue(app.buttons["selectPanel.copyButton"].waitForExistence(timeout: 5), "PREMISE: Select is open")
        canvas.coordinate(withNormalizedOffset: centroid(standing)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["scene3D.figureName"].waitForExistence(timeout: 10),
                      "tapping the figure selects it")
        XCTAssertNotNil(dot(app, "wristR"), "the right hand's dot is drawn: \(readField(app, "s3dots:"))")
        // The bar's card covers the canvas's foot: orbit to look down on the figure (one finger on the paper beside
        // it, A2's orbit) so its feet stand above the card.
        let beside = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3))
        let feetBefore = dots(app)["ankleL"]
        beside.press(forDuration: 0.05, thenDragTo: beside.withOffset(CGVector(dx: 0, dy: 160)),
                     withVelocity: .slow, thenHoldForDuration: 0.1)
        _ = waitForDot(app, "ankleL") { $0 != feetBefore }
        Thread.sleep(forTimeInterval: 1)
        let card = app.otherElements["bottomDock.card"].frame.insetBy(dx: -24, dy: -24)
        for joint in ["wristR", "shoulderR", "pelvis", "ankleL"] {
            let at = try XCTUnwrap(dots(app)[joint], "PREMISE: \(joint)'s dot is drawn")
            XCTAssertFalse(card.contains(at), "PREMISE: \(joint)'s dot \(at) is clear of the bar's card \(card): \(readField(app, "s3dots:")) from \(String(describing: feetBefore))")
            XCTAssertTrue(canvas.frame.contains(at), "PREMISE: \(joint)'s dot \(at) is on the canvas \(canvas.frame)")
        }

        // Joint dots on the selected figure.
        let handAt = try XCTUnwrap(dot(app, "wristR"), "the right hand's dot is drawn: \(readField(app, "s3dots:"))")
        let shoulderAt = try XCTUnwrap(dots(app)["shoulderR"], "the right shoulder's dot is drawn")
        let before = figure(canvas, paper)

        // Drag the hand's dot 200 pt up and out.
        at(app, handAt).press(forDuration: 0.05, thenDragTo: at(app, handAt).withOffset(CGVector(dx: -120, dy: -160)),
                              withVelocity: .slow, thenHoldForDuration: 0.2)
        let moved = try XCTUnwrap(waitForDot(app, "wristR") { self.distance($0, handAt) > 100 })
        XCTAssertGreaterThan(distance(moved, handAt), 100, "the hand moved on screen: \(moved) from \(handAt) — \(readField(app, "scene3D:"))")
        XCTAssertLessThan(distance(try XCTUnwrap(dots(app)["shoulderR"]), shoulderAt), 2, "the shoulder did not")
        XCTAssertTrue(waitForLabel(app.descendants(matching: .any)["scene3D.jointName"], "Right hand"),
                      "the dragged joint's sliders are on the bar")
        let posed = waitForChange(canvas, paper, from: before)
        XCTAssertLessThan(overlap(posed, before), 0.97, "the figure is drawn in the new pose")

        // Pin the left foot, then drag the hips down.
        let footAt = try XCTUnwrap(dots(app)["ankleL"], "PREMISE: the foot's dot is drawn")
        let hipsAt = try XCTUnwrap(dots(app)["pelvis"], "PREMISE: the hips' dot is drawn")
        at(app, footAt).tap()
        XCTAssertTrue(waitForLabel(app.descendants(matching: .any)["scene3D.jointName"], "Left foot"),
                      "tapping the foot's dot selects it")
        app.buttons["scene3D.pinButton"].tap()
        XCTAssertTrue(waitForLabel(app.buttons["scene3D.pinButton"], "Unpin"), "the foot is pinned")
        at(app, hipsAt).press(forDuration: 0.05, thenDragTo: at(app, hipsAt).withOffset(CGVector(dx: 0, dy: 60)),
                              withVelocity: .slow, thenHoldForDuration: 0.2)
        let hipsDown = try XCTUnwrap(waitForDot(app, "pelvis") { $0.y > hipsAt.y + 25 })
        XCTAssertGreaterThan(hipsDown.y, hipsAt.y + 25, "the hips went down: \(hipsDown) from \(hipsAt)")
        let footNow = try XCTUnwrap(dots(app)["ankleL"])
        XCTAssertLessThan(distance(footNow, footAt), 2, "the pinned foot stayed: \(footNow) vs \(footAt)")
        attachScreenshot(XCUIScreen.main, "A3-posed-figure-1080x810")

        // One Undo restores the pose before the hips' drag; another, the hand.
        app.buttons["sideToolbar.undoButton"].tap()
        let hipsBack = try XCTUnwrap(waitForDot(app, "pelvis") { self.distance($0, hipsAt) < 2 })
        XCTAssertLessThan(distance(hipsBack, hipsAt), 2, "one Undo puts the hips back")
        XCTAssertLessThan(distance(try XCTUnwrap(dots(app)["wristR"]), moved), 2, "…and leaves the hand's pose")
        app.buttons["sideToolbar.undoButton"].tap()
        let handBack = try XCTUnwrap(waitForDot(app, "wristR") { self.distance($0, handAt) < 2 })
        XCTAssertLessThan(distance(handBack, handAt), 2, "another puts the hand back")

        // The Pose presets open as the app's own menu over the canvas (`CanvasMenu`), never a UIKit one, and a
        // choice poses the figure and closes it.
        let standingAgain = figure(canvas, paper)
        app.buttons["scene3D.poseMenu"].tap()
        XCTAssertTrue(canvasMenu(app, "scene3DPresetMenu").waitForExistence(timeout: 5),
                      "Pose opens the app's menu over the canvas")
        let run = app.buttons["scene3D.pose.run"]
        XCTAssertTrue(run.waitForExistence(timeout: 5), "Run is a row of the Pose menu")
        run.tap()
        XCTAssertTrue(canvasMenu(app, "scene3DPresetMenu").waitForNonExistence(timeout: 5), "a choice closes the menu")
        let running = waitForChange(canvas, paper, from: standingAgain)
        XCTAssertLessThan(overlap(running, standingAgain), 0.97, "the figure is drawn in the Run pose")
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
