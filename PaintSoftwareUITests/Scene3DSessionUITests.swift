import XCTest

/// **Cold-start reachability for posing's first half: looking around a figure (FIGURE_3D.md §10 A2).** From a new
/// document: Add → 3D Figure, open Select, tap the figure — the 3D bar takes the Select panel's place — drag one
/// finger across it and the figure turns while Camera View lights (greyed out on the shot; no badge, owner Dec 7);
/// **Camera to View** keeps the angle; **Done** puts the figure down and the paper shows the new angle; one Undo
/// brings the old one back. Every "it turned" is read off the screen's pixels, beside the label's numbers.
///
/// Owner, Dec 7 (A5a), each from a new document: a tap on the paper never leaves (only Done does); one finger orbits
/// as CAD does, over the top with no stop; two fingers turning roll the view.
///
/// What the artist does next, at every step: with the figure on the paper, tap Select (the top bar's lasso), then
/// tap the figure; the bottom bar now reads "Figure 1 · Camera View · Camera to View · Done". Drag across the
/// figure to look around it (two fingers pan, pinch moves closer); tap Camera to View to make that the picture, or
/// Camera View to jump back; Done to finish. Posing (joint dots) is A3.
final class Scene3DSessionUITests: PaintUITestCase {

    /// Add → 3D Figure, open Select and tap the figure: the 3D session is live. Returns the canvas, its paper samples
    /// and the figure as first drawn.
    private func selectANewFigure(_ app: XCUIApplication) throws -> (canvas: XCUIElement, paper: [Int], standing: Set<Int>) {
        app.launchArguments = ["-resetGallery"]
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "Gallery → New Canvas → Create must land in the editor")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "PREMISE: the canvas is up")
        let paper = paperPoints(canvas)
        app.buttons["toolbar.addButton"].tap()
        let row = app.buttons["add.figure3DRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "3D Figure is a row of the Add menu")
        row.tap()
        let standing = waitForFigure(canvas, paper, timeout: 45)
        XCTAssertGreaterThan(standing.count, Self.figureFloor, "PREMISE: the figure is drawn (\(standing.count))")
        app.buttons["toolbar.selectButton"].tap()
        XCTAssertTrue(app.buttons["selectPanel.copyButton"].waitForExistence(timeout: 5), "PREMISE: Select is open")
        canvas.coordinate(withNormalizedOffset: centroid(standing)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["scene3D.figureName"].waitForExistence(timeout: 10),
                      "PREMISE: tapping the figure selects it")
        XCTAssertTrue(waitForField(app, "scene3D:", prefix: "live"), "PREMISE: the engine is live")
        return (canvas, paper, standing)
    }

    /// The free view's yaw, pitch and roll off `canvas.host`'s `s3view:` field.
    private func freeView(_ app: XCUIApplication) -> (yaw: Double, pitch: Double, roll: Double)? {
        let parts = readField(app, "s3view:").split(separator: ",").compactMap { Double($0) }
        return parts.count >= 3 ? (parts[0], parts[1], parts[2]) : nil
    }

    private func waitForFreeView(_ app: XCUIApplication, timeout: TimeInterval = 10,
                                 _ condition: ((yaw: Double, pitch: Double, roll: Double)) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let view = freeView(app), condition(view) { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    /// **A tap on the paper never leaves the 3D session; Done does** (owner, Dec 7: *"tapping the screen must not exit
    /// … Done does that"*). Taps on empty paper and on the figure away from its dots: the bar stays up, the engine
    /// stays live.
    ///
    /// Mutation: a tap on empty paper calling `leaveScene3D(.deselect)` again fails "still live".
    func testATapOnThePaperNeverLeavesOnlyDoneDoes() throws {
        let app = XCUIApplication()
        let (canvas, _, _) = try selectANewFigure(app)
        let name = app.descendants(matching: .any)["scene3D.figureName"]
        for corner in [CGVector(dx: 0.08, dy: 0.1), CGVector(dx: 0.9, dy: 0.15)] {
            canvas.coordinate(withNormalizedOffset: corner).tap()
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertTrue(name.exists, "a tap on empty paper leaves the bar up")
            XCTAssertTrue(readField(app, "scene3D:").hasPrefix("live"), "…and the engine still live: \(readField(app, "scene3D:"))")
        }
        app.buttons["scene3D.doneButton"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5), "Done puts the figure down")
        XCTAssertTrue(waitForField(app, "scene3D:", prefix: "none"), "the engine is offloaded")
    }

    /// **One finger orbits as CAD does** (owner, Dec 7: *"viewport-based rotation"*, not a gimbal about the world's
    /// up): a drag down turns the view about the screen's right — the pitch rises with the finger and goes over the
    /// top, where the old turntable stopped at 85° — and a drag across then turns it about the screen's up, which
    /// leaves the roll it had.
    ///
    /// Mutation: the turntable back fails "over the top".
    func testOneFingerOrbitsAboutTheScreensAxesOverTheTop() throws {
        let app = XCUIApplication()
        let (canvas, paper, standing) = try selectANewFigure(app)
        let start = try XCTUnwrap(freeView(app), "the free view is on the label: \(readField(app, "s3view:"))")
        let from = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.12))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 320)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(waitForFreeView(app) { $0.pitch > 95 },
                      "a drag down tilts the view over the top: \(readField(app, "s3view:")) from \(start)")
        let tilted = try XCTUnwrap(freeView(app))
        XCTAssertGreaterThan(tilted.pitch, start.pitch + 60, "…by about 0.4° a point")
        let turned = waitForChange(canvas, paper, from: standing)
        XCTAssertLessThan(overlap(turned, standing), 0.85, "the figure is drawn from above and beyond")
        attachScreenshot(XCUIScreen.main, "A5a-cad-orbit-over-the-top-1080x810")
    }

    /// **Two fingers turning roll the view** (owner, Dec 7: *"two fingers also roll the camera, as they rotate the
    /// canvas in Move Canvas"*): the free view's roll follows the turn, the canvas itself does not turn, and the shot
    /// stays where it was.
    ///
    /// Mutation: `navigated` ignoring `turn` fails "the view rolled".
    func testTwoFingersTurningRollTheView() throws {
        let app = XCUIApplication()
        let (canvas, paper, standing) = try selectANewFigure(app)
        let shot = shotAngles(app)
        let xform = readField(app, "xform:")
        canvas.rotate(.pi / 4, withVelocity: 1)
        let afterRotate = "s3view \(readField(app, "s3view:")) xform \(readField(app, "xform:")) scene3D \(readField(app, "scene3D:"))"
        attachScreenshot(XCUIScreen.main, "A5a-roll-after-rotate")
        if !waitForFreeView(app, timeout: 5, { abs($0.roll) > 20 }) {
            // A tap on the paper never leaves (ruling 24) and republishes the label: tells a stale label from no roll.
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        }
        XCTAssertTrue(waitForFreeView(app) { abs($0.roll) > 20 },
                      "the view rolled: \(readField(app, "s3view:")) — right after the turn: \(afterRotate)")
        XCTAssertEqual(readField(app, "xform:"), xform, "the canvas itself did not turn")
        XCTAssertEqual(shotAngles(app), shot, "the shot did not move")
        let rolled = waitForChange(canvas, paper, from: standing)
        XCTAssertLessThan(overlap(rolled, standing), 0.9, "the figure is drawn turned")
        attachScreenshot(XCUIScreen.main, "A5a-roll-1080x810")
    }

    func testOrbitCameraToViewDoneDrawsTheNewAngleAndUndoRestoresIt() throws {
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
        // The cold first render waits behind the new layer's bake; on a loaded Mac that has taken over 15 s.
        let standing = waitForFigure(canvas, paper, timeout: 45)
        XCTAssertGreaterThan(standing.count, Self.figureFloor, "PREMISE: the figure is drawn (\(standing.count))")
        let shot = shotAngles(app)

        // Select, then tap the figure: the 3D bar in the Select panel's place.
        app.buttons["toolbar.selectButton"].tap()
        XCTAssertTrue(app.buttons["selectPanel.copyButton"].waitForExistence(timeout: 5), "PREMISE: Select is open")
        let body = centroid(standing)
        canvas.coordinate(withNormalizedOffset: body).tap()
        let name = app.descendants(matching: .any)["scene3D.figureName"]
        let touchLayer = app.otherElements["canvas.scene3DTouch"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "tapping the figure selects it: the 3D bar is up "
                      + "(canvas \(canvas.label); touch view \(touchLayer.exists ? "\(touchLayer.frame)" : "absent"); tapped \(body))")
        XCTAssertFalse(app.buttons["selectPanel.copyButton"].exists, "…in the Select panel's place")
        XCTAssertTrue(readField(app, "scene3D:").hasPrefix("live"), "the engine is live: \(readField(app, "scene3D:"))")
        let cameraView = app.buttons["scene3D.cameraViewButton"]
        XCTAssertFalse(cameraView.isEnabled, "on the shot, Camera View is greyed out (owner, Dec 7)")
        XCTAssertFalse(app.descendants(matching: .any)["scene3D.badge"].exists, "no badge (owner, Dec 7)")

        // One finger on the paper orbits the free view — beside the figure, as a drag from one of its joint dots
        // poses it instead (A3, owner Q5).
        let from = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 220, dy: 0)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(waitForField(app, "scene3D:", prefix: "live,look"), "looking around, off the shot")
        XCTAssertTrue(waitForEnabled(cameraView), "looking around, Camera View lights")
        XCTAssertFalse(app.descendants(matching: .any)["scene3D.badge"].exists, "…and no badge covers the canvas")
        let turned = waitForChange(canvas, paper, from: standing)
        XCTAssertLessThan(overlap(turned, standing), 0.85,
                          "the figure is drawn from the new angle while looking around")
        XCTAssertEqual(shotAngles(app), shot, "the shot itself has not moved")
        attachScreenshot(XCUIScreen.main, "A2-looking-around-1080x810")
        // The dock card with the 3D bar covers the canvas's foot while a figure is selected; after Done the paper
        // there shows again. The two pictures are compared only above the card.
        let card = app.otherElements["bottomDock.card"].frame.minY - 12
        let frame = canvas.frame, cells = grid()
        // While the figure is selected the camera's outline and the joint dots (A3) are drawn over it, and not after
        // Done: samples under either are left out too.
        let overlaid = overlay(canvas, paper)
        let clear = Set(paper.filter { frame.minY + cells[$0].y * frame.height < card }).subtracting(overlaid)

        app.buttons["scene3D.cameraToViewButton"].tap()
        XCTAssertTrue(waitForField(app, "scene3D:", prefix: "live") && !readField(app, "scene3D:").hasPrefix("live,look"),
                      "Camera to View: the view is the shot")
        XCTAssertTrue(waitForEnabled(cameraView, false), "…and Camera View greys out again")
        let kept = shotAngles(app)
        XCTAssertNotEqual(kept, shot, "the shot took the new angle (\(String(describing: kept)))")

        app.buttons["scene3D.doneButton"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5), "Done puts the figure down")
        XCTAssertTrue(waitForField(app, "scene3D:", prefix: "none"), "the engine is offloaded")
        // Done leaves the Select panel open, and its card covers more of the canvas than the bar did: close it to
        // read the paper.
        XCTAssertTrue(app.buttons["selectPanel.copyButton"].waitForExistence(timeout: 5), "Done gives Select its panel back")
        app.buttons["toolbar.selectButton"].tap()
        XCTAssertTrue(app.buttons["selectPanel.copyButton"].waitForNonExistence(timeout: 5), "PREMISE: Select closed")
        let drawn = waitForFigure(canvas, paper)
        XCTAssertLessThan(overlap(drawn, standing), 0.85, "after Done the paper shows the new angle")
        XCTAssertGreaterThan(overlap(drawn.intersection(clear), turned.intersection(clear)), 0.8,
                             "…the angle the artist looked from (above the 3D bar's card; \(drawn.intersection(clear).count) vs \(turned.intersection(clear).count) samples) — \(canvas.label)")
        attachScreenshot(XCUIScreen.main, "A2-new-angle-after-done-1080x810")

        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(waitForShot(app, shot), "one Undo puts the shot back (\(String(describing: shotAngles(app))))")
        _ = waitForChange(canvas, paper, from: drawn)
        // The undo's own toast sits over the canvas for a moment; read the paper once it has gone.
        let toast = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Undid'")).firstMatch
        XCTAssertTrue(toast.waitForNonExistence(timeout: 10), "PREMISE: the undo toast clears")
        let restored = waitForFigure(canvas, paper)
        XCTAssertGreaterThan(overlap(restored, standing), 0.9, "…and the paper shows the old angle again")
    }

    /// The free view's lens and distance, and whether it is orthographic, off `s3view:`.
    private func lens(_ app: XCUIApplication) -> (lens: Double, distance: Double, orthographic: Bool)? {
        let parts = readField(app, "s3view:").split(separator: ",").map(String.init)
        guard parts.count == 6, let lens = Double(parts[3]), let distance = Double(parts[4]) else { return nil }
        return (lens, distance, parts[5] == "o")
    }

    /// **The left rail's dolly zoom, ∞ and cardinal views** (owner, Dec 7: *"dolly zoom control in place of the left
    /// sliders: hold it and move the finger up/down"*; *"infinite focal length"*; *"cardinal views … as in Blender"*).
    /// The rail shows the control in place of the size and opacity sliders; holding it and moving up lengthens the
    /// lens and backs the camera away together (the figure keeps its size on screen); ∞ makes the view orthographic;
    /// Top looks straight down; and looking around, the shot's camera is drawn as a pyramid.
    ///
    /// Mutation: `dollyZoomed` changing the lens alone fails "the camera backs away with it".
    func testTheLeftRailDollyZoomsAndSnapsToCardinalViews() throws {
        let app = XCUIApplication()
        let (canvas, paper, standing) = try selectANewFigure(app)
        XCTAssertFalse(app.descendants(matching: .any)["sideToolbar.brushSizeSlider"].exists, "the size slider gave the rail up")
        let control = app.descendants(matching: .any)["scene3D.dollyZoom"]
        XCTAssertTrue(control.waitForExistence(timeout: 5), "the dolly-zoom control is on the left rail")
        XCTAssertLessThan(control.frame.midX, 60, "…at the screen's left edge")
        let start = try XCTUnwrap(lens(app), "the lens is on the label: \(readField(app, "s3view:"))")
        let held = control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        held.press(forDuration: 0.3, thenDragTo: held.withOffset(CGVector(dx: 0, dy: -90)), withVelocity: .slow,
                   thenHoldForDuration: 0.2)
        XCTAssertTrue(waitForCondition { (self.lens(app)?.lens ?? 0) > start.lens * 1.5 },
                      "moving up lengthens the lens: \(readField(app, "s3view:")) from \(start)")
        let zoomed = try XCTUnwrap(lens(app))
        XCTAssertEqual(zoomed.distance / start.distance, zoomed.lens / start.lens, accuracy: 0.01,
                       "the camera backs away with it, so the figure keeps its size")
        let same = waitForChange(canvas, paper, from: standing)
        XCTAssertGreaterThan(overlap(same, standing), 0.5, "the figure keeps about its size on screen")
        XCTAssertTrue(app.staticTexts["scene3D.lensCaption"].label.hasSuffix("mm"), "the rail reads the lens in mm")
        attachScreenshot(XCUIScreen.main, "A5b-dolly-zoom-rail-1080x810")

        app.buttons["scene3D.view.top"].tap()
        XCTAssertTrue(waitForFreeView(app) { abs($0.pitch - 90) < 0.1 && abs($0.roll) < 0.1 }, "Top looks straight down")
        app.buttons["scene3D.orthographicButton"].tap()
        XCTAssertTrue(waitForCondition { self.lens(app)?.orthographic == true }, "∞ makes the view orthographic")
        app.buttons["scene3D.view.front"].tap()
        XCTAssertTrue(waitForFreeView(app) { abs($0.pitch) < 0.1 && abs($0.yaw) < 0.1 }, "Front faces the figure")
        Thread.sleep(forTimeInterval: 1.5)
        attachScreenshot(XCUIScreen.main, "A5b-front-orthographic-with-camera-gizmo-1080x810")
        let gizmo = gizmoPixels(canvas)
        XCTAssertGreaterThan(gizmo, 8, "looking around, the shot's camera is drawn (orange pyramid): \(gizmo) samples")
    }

    private func waitForCondition(timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    /// Screen pixels in the camera gizmo's orange over the canvas, sampled on a fine grid.
    private func gizmoPixels(_ canvas: XCUIElement) -> Int {
        guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return 0 }
        var count = 0
        for yi in 0..<200 { for xi in 0..<200 {
            let p = pixels.pixel(normalizedX: (Double(xi) + 0.5) / 200, normalizedY: (Double(yi) + 0.5) / 200)
            if Int(p.r) > 200, Int(p.g) > 100, Int(p.g) < 190, Int(p.b) < 80 { count += 1 }
        } }
        return count
    }

    // MARK: - Reading the figure off the screen (A1's sampling)

    private static let samples = 60
    private static let figureFloor = 25

    private func grid() -> [CGPoint] {
        (0..<Self.samples).flatMap { yi in (0..<Self.samples).map { xi in
            CGPoint(x: (Double(xi) + 0.5) / Double(Self.samples), y: (Double(yi) + 0.5) / Double(Self.samples))
        } }
    }

    /// The grid's indices that read as white paper.
    private func paperPoints(_ canvas: XCUIElement) -> [Int] {
        guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return [] }
        let points = grid()
        return points.indices.filter { index in
            let p = pixels.pixel(normalizedX: points[index].x, normalizedY: points[index].y)
            return min(p.r, p.g, p.b) > 246
        }
    }

    /// The paper's grid indices that read as the figure's grey.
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

    /// The paper's samples the selection's blue overlay (the camera's outline, the joint dots) covers.
    private func overlay(_ canvas: XCUIElement, _ paper: [Int]) -> Set<Int> {
        guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return [] }
        let points = grid()
        return Set(paper.filter { index in
            let p = pixels.pixel(normalizedX: points[index].x, normalizedY: points[index].y)
            return Int(p.b) - max(Int(p.r), Int(p.g)) > 40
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

    /// Waits for the drawn figure to differ from `from`, then for it to settle.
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

    /// Shared points over all points of the two (1 for the same silhouette).
    private func overlap(_ a: Set<Int>, _ b: Set<Int>) -> Double {
        let union = a.union(b).count
        return union == 0 ? 1 : Double(a.intersection(b).count) / Double(union)
    }

    private func centroid(_ indices: Set<Int>) -> CGVector {
        let points = grid(), n = Double(max(indices.count, 1))
        return CGVector(dx: indices.reduce(0) { $0 + points[$1].x } / n, dy: indices.reduce(0) { $0 + points[$1].y } / n)
    }

    // MARK: - The label

    /// The active 3D layer's shot yaw and pitch, off `canvas.host`'s `scene3D:` field.
    private func shotAngles(_ app: XCUIApplication) -> [String]? {
        let parts = readField(app, "scene3D:").split(separator: ",").map(String.init)
        return parts.count >= 2 ? Array(parts.suffix(2)) : nil
    }

    private func waitForShot(_ app: XCUIApplication, _ angles: [String]?, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if shotAngles(app) == angles { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    /// Waits for `element` to be enabled (or not).
    private func waitForEnabled(_ element: XCUIElement, _ enabled: Bool = true, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, element.isEnabled == enabled { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    private func waitForField(_ app: XCUIApplication, _ field: String, prefix: String,
                              timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if readField(app, field).hasPrefix(prefix) { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }
}
