import XCTest

/// **Puppet, driven the way the artist drives it** — TODO 12, PUPPET_WARP.md §7.4.
///
/// `PuppetWarpLogicTests` and `PuppetRigLogicTests` own the bend, the pin undo and the commit's one step.
/// What only the running app can say, and what this class is for:
///
///  * the **Puppet segment is reachable** on the Move bar, and picking it takes the box's grips down and
///    gives the piece to the pins (the published `movebox:` and `pins:` fields);
///  * a **tap on the drawing drops a pin and a drag bends the drawing on screen** while the pins are out —
///    the held window drawn and the float's latched picture stood down, read off the canvas's pixels;
///  * **Undo and Redo step the pin actions back and forth** before the commit; **Done commits** the bend,
///    and one Undo after it gives the straight arm back;
///  * a piece Puppet cannot bend **says so** in the bar's caption.
final class PuppetWarpUITests: PaintUITestCase {

    /// The pins on the glass, in `canvas.host`'s unit square — nil while no session is open.
    private func pins(_ app: XCUIApplication) -> [CGVector]? {
        let field = readField(app, "pins:")
        guard field != "none" else { return nil }
        guard !field.hasPrefix("?") else {
            XCTFail("no pins: field on the canvas label")
            return nil
        }
        return field.split(separator: ";").compactMap { pair in
            let xy = pair.split(separator: ",").compactMap { Double($0) }
            return xy.count == 2 ? CGVector(dx: xy[0], dy: xy[1]) : nil
        }
    }

    /// The pins once their count is `count` — the overlay publishes on the touch's lift and on the lane's
    /// answer, so a read straight after a tap can be one pass early.
    private func waitForPins(_ app: XCUIApplication, count: Int, timeout: TimeInterval = 5) -> [CGVector]? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let now = pins(app), now.count == count { return now }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return pins(app)
    }

    /// Whether any ink is within `reach` (host units) of `point`.
    private func inked(_ probe: (Double, Double) -> Bool, near point: CGVector, reach: Double = 0.012) -> Bool {
        // Under a point of the glass apart, whatever the reach, and through the point itself: a hairline's
        // dark core is about a point thick, and a coarser grid or one that skips the point steps over
        // it (a 0.005 step missed the bent arm and a grid off the row the straight one, Dec 5).
        func offsets(_ step: Double) -> [Double] {
            let n = Int(reach / step)
            return (-n...n).map { Double($0) * step }
        }
        return offsets(0.0008).contains { dy in
            offsets(0.0012).contains { dx in
                probe(point.dx + dx, point.dy + dy)
            }
        }
    }

    /// The reach for ink where a drag left a pin: XCUITest's drag ends a few points off the coordinate
    /// it was given, so a probe at the target looks a little wider (a pin's pink ring is not ink to `isInk`).
    private let pinReach = 0.02

    private func tap(_ canvas: XCUIElement, at point: CGVector) {
        canvas.coordinate(withNormalizedOffset: point).tap()
    }

    /// **Draw an arm, Move → Puppet, tap three pins, drag the end one: the arm bends on screen; Undo puts
    /// the pin back and Redo bends it again; Done commits; one Undo straightens the arm, Redo bends it.**
    func testThreePinsAndADragBendTheArmAndTheCommitIsOneUndoStep() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // The default layer is a vector one: Puppet bends drawn ink.
        let row = rowAboveTheDock(canvas)
        let left = CGVector(dx: 0.25, dy: row), middle = CGVector(dx: 0.50, dy: row)
        let end = CGVector(dx: 0.74, dy: row)
        dragOnCanvas(app, from: CGVector(dx: 0.22, dy: row), to: CGVector(dx: 0.77, dy: row))
        let drawn = try settledProbe(canvas)
        XCTAssertTrue(inked(drawn, near: end), "setup: the arm reaches its end")
        let bentEnd = CGVector(dx: end.dx, dy: row + 0.14)
        // Where the arm lives, straight or bent: the canvas is at rest when this stops changing.
        let arm = CGRect(x: 0.18, y: row - 0.06, width: 0.64, height: 0.24)
        XCTAssertFalse(inked(drawn, near: bentEnd), "setup: nothing is where the end will be pulled")

        // Move with nothing selected lifts the whole cel; pick Puppet.
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move floats the drawing")
        XCTAssertNotNil(moveBox(app), "PREMISE: the Move box is up before Puppet is picked")
        let puppet = app.buttons["Puppet"]
        XCTAssertTrue(puppet.waitForExistence(timeout: 5), "the mode picker offers Puppet")
        puppet.tap()
        XCTAssertFalse(app.staticTexts["moveBar.modeCaption"].exists, "a drawing is not refused")
        XCTAssertNil(moveBox(app), "no box, no corner handles and no rotate handle in Puppet")
        XCTAssertTrue(app.sliders["sideToolbar.puppetStiffnessSlider"].waitForExistence(timeout: 5),
                      "the left rail is the one Stiffness slider (Q4)")
        XCTAssertFalse(app.sliders["sideToolbar.brushSizeSlider"].exists, "the brush's sliders made way for it")
        XCTAssertNil(pins(app), "picking the mode opens no session")

        // Three pins on the arm.
        for point in [left, middle, end] { tap(canvas, at: point) }
        let three = try XCTUnwrap(waitForPins(app, count: 3), "three taps on the arm are three pins")
        XCTAssertEqual(three.count, 3)

        // Drag the end pin down: the arm bends on screen, the held pins stay.
        canvas.coordinate(withNormalizedOffset: end)
            .press(forDuration: 0.15, thenDragTo: canvas.coordinate(withNormalizedOffset: bentEnd),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        let dragged = try XCTUnwrap(waitForPins(app, count: 3))
        XCTAssertTrue(dragged.contains { abs($0.dx - bentEnd.dx) < 0.02 && abs($0.dy - bentEnd.dy) < 0.02 },
                      "the end pin went with the finger: \(dragged)")
        let bent = try settledProbe(canvas, window: arm)
        attachScreenshot(app, "puppet-pins-and-bend")
        XCTAssertTrue(inked(bent, near: bentEnd, reach: pinReach), "the arm's end is drawn where the pin was pulled, pins still out")
        XCTAssertFalse(inked(bent, near: end), "and not where it was — the unbent piece is not shown over the bend")
        XCTAssertTrue(inked(bent, near: left, reach: pinReach), "the held end stayed")

        // Undo steps the drag back (Q3); Redo takes it again.
        let undo = app.buttons["sideToolbar.undoButton"], redo = app.buttons["sideToolbar.redoButton"]
        undo.tap()
        let back = try XCTUnwrap(waitForPins(app, count: 3))
        XCTAssertTrue(back.contains { abs($0.dx - end.dx) < 0.02 && abs($0.dy - end.dy) < 0.02 },
                      "Undo put the pin back: \(back)")
        let unbent = try settledProbe(canvas, window: arm)
        attachScreenshot(app, "puppet-undo-drag")
        XCTAssertTrue(inked(unbent, near: end, reach: pinReach), "and the arm straight")
        XCTAssertTrue(redo.isEnabled, "the drag can be taken again")
        redo.tap()
        let rebent = try settledProbe(canvas, window: arm)
        XCTAssertTrue(inked(rebent, near: bentEnd, reach: pinReach), "Redo bent it again")

        // Done: the bend is written and the piece put down (Q1).
        app.buttons["moveBar.doneButton"].tap()
        XCTAssertFalse(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 2) &&
                       app.buttons["moveBar.doneButton"].isHittable, "the Move ended")
        let deadline = Date().addingTimeInterval(5)
        while pins(app) != nil, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertNil(pins(app), "the commit closed the session")
        let committed = try settledProbe(canvas, window: arm)
        attachScreenshot(app, "puppet-committed")
        XCTAssertTrue(inked(committed, near: bentEnd), "the committed arm is bent")
        XCTAssertFalse(inked(committed, near: end))

        // One Undo after the commit gives back the straight arm; Redo the bend.
        undo.tap()
        let straight = try settledProbe(canvas, window: arm)
        XCTAssertTrue(inked(straight, near: end), "one Undo straightens the arm")
        XCTAssertFalse(inked(straight, near: bentEnd))
        redo.tap()
        let redone = try settledProbe(canvas, window: arm)
        XCTAssertTrue(inked(redone, near: bentEnd), "Redo bends it again")
    }

    /// The marching ants as drawn, their box in `canvas.host`'s unit square — nil while none show.
    private func ants(_ app: XCUIApplication) -> CGRect? {
        let parts = readField(app, "ants:").split(separator: ",").compactMap { Double($0) }
        guard parts.count == 4 else { return nil }
        return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
    }

    /// The ants once `holds` is true of them, or as they are when `timeout` runs out.
    private func waitForAnts(_ app: XCUIApplication, timeout: TimeInterval = 5,
                             until holds: (CGRect) -> Bool) -> CGRect? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let now = ants(app), holds(now) { return now }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return ants(app)
    }

    /// **The ants bend with the piece while the pins are out** (§5), and **switching Move mode mid-bend
    /// writes the bend as one undo step and keeps the piece selected in the new mode** (owner, Dec 5, Q6:
    /// *"Write the bend, stay up"*): a rectangle round the arm, Puppet, a drag — the outline bends before
    /// any commit; Freeform — the box is up round the bent arm, the pins gone; one Undo, the arm is straight.
    func testTheAntsBendLiveAndSwitchingModeMidBendWritesOneStepAndStaysUp() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let row = rowAboveTheDock(canvas)
        let left = CGVector(dx: 0.25, dy: row), end = CGVector(dx: 0.74, dy: row)
        let bentEnd = CGVector(dx: end.dx, dy: row + 0.14)
        let arm = CGRect(x: 0.18, y: row - 0.06, width: 0.64, height: 0.24)
        dragOnCanvas(app, from: CGVector(dx: 0.22, dy: row), to: CGVector(dx: 0.77, dy: row))
        _ = try settledProbe(canvas, window: arm)

        // A rectangle round the arm, lifted by Move.
        app.buttons["toolbar.selectButton"].tap()
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5))
        rectangle.tap()
        dragOnCanvas(app, from: CGVector(dx: 0.17, dy: row - 0.04), to: CGVector(dx: 0.82, dy: row + 0.04))
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move lifted the rectangle")
        let straight = try XCTUnwrap(waitForAnts(app) { _ in true }, "the ants are up round the piece")
        XCTAssertLessThan(straight.maxY, row + 0.06, "PREMISE: the loop is the thin rectangle: \(straight)")

        app.buttons["Puppet"].tap()
        tap(canvas, at: left)
        tap(canvas, at: end)
        XCTAssertEqual(waitForPins(app, count: 2)?.count, 2)
        canvas.coordinate(withNormalizedOffset: end)
            .press(forDuration: 0.15, thenDragTo: canvas.coordinate(withNormalizedOffset: bentEnd),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        let bent = try XCTUnwrap(waitForAnts(app) { $0.maxY > straight.maxY + 0.08 },
                                 "the ants are up while the pins are out")
        XCTAssertGreaterThan(bent.maxY, straight.maxY + 0.08,
                             "the ants went down with the arm's end before any commit: \(straight) → \(bent)")
        XCTAssertLessThan(abs(bent.minY - straight.minY), 0.03, "and stayed where the held end holds them")
        XCTAssertNotNil(pins(app), "the pins are still out: this is the live bend, not a commit")
        _ = try settledProbe(canvas, window: arm)
        attachScreenshot(app, "puppet-ants-bend-live")

        // Freeform mid-bend: the bend is written, the piece stays up in the new mode.
        app.buttons["Freeform"].tap()
        let deadline = Date().addingTimeInterval(5)
        while pins(app) != nil, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertNil(pins(app), "leaving Puppet closed the pins")
        let box = try XCTUnwrap(settledMoveBox(app), "the piece is still selected, with its box, in Freeform")
        XCTAssertGreaterThan(box.maxY, row + 0.08, "the box hugs the bent arm: \(box)")
        XCTAssertTrue(app.buttons["moveBar.doneButton"].isHittable, "the Move is still on")
        let written = try XCTUnwrap(ants(app), "the ants stay up")
        XCTAssertGreaterThan(written.maxY, straight.maxY + 0.08, "as the bent outline: \(written)")
        let switched = try settledProbe(canvas, window: arm)
        attachScreenshot(app, "puppet-switched-to-freeform")
        XCTAssertTrue(inked(switched, near: bentEnd, reach: pinReach), "the bend was kept")
        XCTAssertFalse(inked(switched, near: end))

        // One Undo: the straight arm.
        app.buttons["sideToolbar.undoButton"].tap()
        let undone = try settledProbe(canvas, window: arm)
        XCTAssertTrue(inked(undone, near: end), "one Undo gives back the unbent arm")
        XCTAssertFalse(inked(undone, near: bentEnd, reach: pinReach))
    }

    /// **A tap on a pin removes it, and Undo puts it back** — the pin count is what the overlay publishes.
    func testATapOnAPinRemovesItAndUndoPutsItBack() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let row = rowAboveTheDock(canvas)
        dragOnCanvas(app, from: CGVector(dx: 0.22, dy: row), to: CGVector(dx: 0.77, dy: row))
        _ = try settledProbe(canvas)
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5))
        app.buttons["Puppet"].tap()

        let a = CGVector(dx: 0.30, dy: row), b = CGVector(dx: 0.65, dy: row)
        tap(canvas, at: a)
        tap(canvas, at: b)
        let two = try XCTUnwrap(waitForPins(app, count: 2))
        XCTAssertEqual(two.count, 2)

        // **A pin is a hollow ring** (owner, Dec 5, Q7): the line it holds shows through its middle. The
        // probe looks within 2 pt of each pin's centre, inside the ring's 12-pt clear middle.
        let host = canvas.frame.size
        let held = try settledProbe(canvas, window: CGRect(x: 0.2, y: row - 0.05, width: 0.6, height: 0.1))
        attachScreenshot(app, "puppet-hollow-pins")
        for pin in two {
            XCTAssertTrue(inked(held, near: pin, reach: 2 / Double(host.width)),
                          "the line shows through the pin at \(pin) — the pin's middle is see-through")
        }
        tap(canvas, at: b)
        XCTAssertEqual(waitForPins(app, count: 1)?.count, 1, "a tap on a pin removes it")
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertEqual(waitForPins(app, count: 2)?.count, 2, "Undo puts the removed pin back")

        // A tap off the drawing puts the piece down — §5.12's tap-away, after the pins.
        // Below the arm and above the Move bar, which docks over the paper's lower part.
        tap(canvas, at: CGVector(dx: 0.5, dy: row + 0.12))
        let deadline = Date().addingTimeInterval(5)
        while pins(app) != nil, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertNil(pins(app), "the tap away ended the Move")
    }

    /// **Raster Puppet (P3)**: an arm drawn on a raster layer, Move → Puppet, three pins, the end one dragged —
    /// the pixels bend on screen while the pins are out (the live picture off main), Undo steps the drag back,
    /// Done writes the bend, and one Undo gives back the straight arm.
    func testThreePinsBendARasterArmLiveAndTheCommitIsOneUndoStep() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        addRasterLayer(app)
        let row = rowAboveTheDock(canvas)
        let left = CGVector(dx: 0.25, dy: row), middle = CGVector(dx: 0.50, dy: row)
        let end = CGVector(dx: 0.74, dy: row)
        dragOnCanvas(app, from: CGVector(dx: 0.22, dy: row), to: CGVector(dx: 0.77, dy: row))
        let drawn = try settledProbe(canvas)
        XCTAssertTrue(inked(drawn, near: end), "setup: the raster arm reaches its end")
        let bentEnd = CGVector(dx: end.dx, dy: row + 0.14)
        let arm = CGRect(x: 0.18, y: row - 0.06, width: 0.64, height: 0.24)
        XCTAssertFalse(inked(drawn, near: bentEnd), "setup: nothing is where the end will be pulled")

        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move lifts the raster drawing")
        app.buttons["Puppet"].tap()
        XCTAssertFalse(app.staticTexts["moveBar.modeCaption"].waitForExistence(timeout: 1), "a raster piece is not refused")
        XCTAssertTrue(app.sliders["sideToolbar.puppetStiffnessSlider"].waitForExistence(timeout: 5),
                      "the left rail is the one Stiffness slider (Q4)")

        for point in [left, middle, end] { tap(canvas, at: point) }
        XCTAssertNotNil(waitForPins(app, count: 3), "three taps on the raster arm are three pins")
        canvas.coordinate(withNormalizedOffset: end)
            .press(forDuration: 0.15, thenDragTo: canvas.coordinate(withNormalizedOffset: bentEnd),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        let dragged = try XCTUnwrap(waitForPins(app, count: 3))
        XCTAssertTrue(dragged.contains { abs($0.dx - bentEnd.dx) < 0.02 && abs($0.dy - bentEnd.dy) < 0.02 },
                      "the end pin went with the finger: \(dragged)")
        let bent = try settledProbe(canvas, window: arm)
        attachScreenshot(app, "puppet-raster-live")
        XCTAssertTrue(inked(bent, near: bentEnd, reach: pinReach), "the raster arm's end is drawn where the pin was pulled")
        XCTAssertFalse(inked(bent, near: end), "and not where it was — neither the unbent piece nor the hole shows ink")
        XCTAssertTrue(inked(bent, near: left, reach: pinReach), "the held end stayed")

        // Undo steps the drag back (Q3).
        let undo = app.buttons["sideToolbar.undoButton"], redo = app.buttons["sideToolbar.redoButton"]
        undo.tap()
        let unbent = try settledProbe(canvas, window: arm)
        XCTAssertTrue(inked(unbent, near: end, reach: pinReach), "Undo straightened the raster arm")
        redo.tap()
        XCTAssertTrue(inked(try settledProbe(canvas, window: arm), near: bentEnd, reach: pinReach), "Redo bent it again")

        // Done writes the bend at canvas resolution and puts the piece down (Q1).
        app.buttons["moveBar.doneButton"].tap()
        let deadline = Date().addingTimeInterval(5)
        while pins(app) != nil, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertNil(pins(app), "the commit closed the session")
        let committed = try settledProbe(canvas, window: arm)
        attachScreenshot(app, "puppet-raster-committed")
        XCTAssertTrue(inked(committed, near: bentEnd), "the committed raster arm is bent")
        XCTAssertFalse(inked(committed, near: end))

        // One Undo: the straight arm.
        undo.tap()
        let straight = try settledProbe(canvas, window: arm)
        XCTAssertTrue(inked(straight, near: end), "one Undo straightens the raster arm")
        XCTAssertFalse(inked(straight, near: bentEnd))
    }

    /// **The ants of a raster piece moved before Puppet bend where the piece is** (§5): the raster Move keeps the
    /// lifted loop under the piece's map while it floats, and the bend's outline is already where it is shown —
    /// drawn under that map again it sat off by the Freeform move. A rectangle round a raster arm, Move, a drag
    /// right, Puppet, a bend: the drawn ants start where the moved piece starts and go down with its end.
    func testTheAntsOfARasterPieceMovedBeforePuppetBendWhereThePieceIs() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        addRasterLayer(app)
        let row = rowAboveTheDock(canvas)
        dragOnCanvas(app, from: CGVector(dx: 0.22, dy: row), to: CGVector(dx: 0.62, dy: row))
        _ = try settledProbe(canvas)

        app.buttons["toolbar.selectButton"].tap()
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5))
        rectangle.tap()
        dragOnCanvas(app, from: CGVector(dx: 0.17, dy: row - 0.04), to: CGVector(dx: 0.67, dy: row + 0.04))
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move lifted the rectangle")
        let lifted = try XCTUnwrap(waitForAnts(app) { _ in true }, "the ants are up round the piece")

        // Freeform: the piece dragged right by `shift`; the ants go with it.
        let shift = 0.12
        app.buttons["Freeform"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: row))
            .press(forDuration: 0.15, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.42 + shift, dy: row)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        let moved = try XCTUnwrap(waitForAnts(app) { abs($0.minX - (lifted.minX + shift)) < 0.02 },
                                  "the ants went with the piece")
        XCTAssertEqual(moved.minX, lifted.minX + shift, accuracy: 0.02, "PREMISE: the piece moved right: \(lifted) → \(moved)")

        app.buttons["Puppet"].tap()
        let left = CGVector(dx: 0.25 + shift, dy: row), end = CGVector(dx: 0.59 + shift, dy: row)
        let bentEnd = CGVector(dx: end.dx, dy: row + 0.12)
        tap(canvas, at: left)
        tap(canvas, at: end)
        XCTAssertEqual(waitForPins(app, count: 2)?.count, 2, "two pins on the moved raster arm")
        canvas.coordinate(withNormalizedOffset: end)
            .press(forDuration: 0.15, thenDragTo: canvas.coordinate(withNormalizedOffset: bentEnd),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        let bent = try XCTUnwrap(waitForAnts(app) { $0.maxY > moved.maxY + 0.06 }, "the ants are up while the pins are out")
        attachScreenshot(app, "puppet-raster-ants-after-freeform")
        XCTAssertGreaterThan(bent.maxY, moved.maxY + 0.06, "the ants went down with the arm's end: \(moved) → \(bent)")
        XCTAssertEqual(bent.minX, moved.minX, accuracy: 0.03,
                       "the bent ants start where the moved piece starts, not a second move further: \(moved) → \(bent)")
        app.buttons["moveBar.doneButton"].tap()
    }

    /// **The owner's iPad 9 in landscape**: the four-segment picker and the bar fit, and the evidence
    /// picture of pins on a bend is taken at his size.
    func testTheMoveBarFitsInLandscapeWithPuppetPicked() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let row = rowAboveTheDock(canvas)
        dragOnCanvas(app, from: CGVector(dx: 0.30, dy: row), to: CGVector(dx: 0.70, dy: row))
        _ = try settledProbe(canvas)
        app.buttons["toolbar.moveButton"].tap()
        let done = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        app.buttons["Puppet"].tap()
        for name in ["Freeform", "Uniform", "Distort", "Puppet"] {
            let segment = app.buttons[name]
            XCTAssertTrue(segment.isHittable, "\(name) is on screen")
            XCTAssertGreaterThan(segment.frame.width, 40, "\(name) is not squeezed")
        }
        XCTAssertTrue(done.isHittable, "Done is on screen beside the picker")
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(done.frame.maxX, window.maxX, "Done is not pushed off the bar")
        tap(canvas, at: CGVector(dx: 0.33, dy: row))
        tap(canvas, at: CGVector(dx: 0.67, dy: row))
        XCTAssertEqual(waitForPins(app, count: 2)?.count, 2)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.67, dy: row))
            .press(forDuration: 0.15, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.60, dy: row - 0.15)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        _ = try settledProbe(canvas)
        attachScreenshot(app, "puppet-landscape-ipad9")
    }
}
