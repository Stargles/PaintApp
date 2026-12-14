import XCTest

/// **The Move box's tap-away commit, from both sides.** The owner, 2026-09-07:
///
/// > *"Sometimes I am using the move tool and I click a node on the box to resize. When I let go of
/// > the node after I am done, the move unexpectedly bakes. This is not intended behaviour, it is
/// > not supposed to bake when the pen is lifted."*
///
/// And again on 2026-09-15, recorded twice: a pencil on the rotation knob, 27 pt of travel, the
/// float gone on release (`recording-20260915-040910`, `recording-20260915-215123`).
///
/// The tap-away is a `UITapGestureRecognizer`, which does not fail on movement, so a grip drag
/// arrives at it as a tap. The 2026-09-08 fix read the touch-down point instead of the release
/// point — and still read it at `.ended`, against chrome the drag had just moved. The fix is that
/// whether a touch is a tap *away* is decided at touch-down, in
/// `CanvasView.Coordinator.gestureRecognizer(_:shouldReceive:)`, and a touch that lands on the box's
/// chrome is never offered to the recognizer at all.
///
/// **`testDraggingTheRotationKnobLeavesTheBoxUp` is the defect.** The knob sits 36 pt clear of the
/// body on a circle about the box's centre and follows the finger round it, so a sideways drag
/// leaves the touch-down point past the grip's 22 pt reach and on no chrome — the one grip whose
/// drag cannot be mistaken for a tap that stayed on the box. The 2026-09-08 pass concluded the
/// defect was unreachable from XCUITest after sweeping *corner* drags, which grow the box over the
/// touch-down point and so never commit; the knob is what makes it reachable, and this goes red
/// with the touch-down decision removed.
///
/// **`testAFlickThatBeginsOnBarePaperStillSettlesTheBox` is the other direction**, which is the
/// risk the fix itself carries: deciding at touch-down could have stopped the tap-away working at
/// all, and that would be the worse bug — the artist would have no way to put a move down but the
/// Move button.
///
/// A small class on purpose — CLAUDE.md's cost model distributes per test *class*, and the file is
/// named for the class so a triage selector built from either name resolves.
final class MoveBoxCommitUITests: PaintUITestCase {

    /// A drag short and quick enough that `UITapGestureRecognizer` still calls it a tap.
    ///
    /// **`PaintUITestCase.dragOnCanvas` cannot be used for this**: it presses 0.15 s, travels at
    /// `.slow` (100 pt/s) and holds 0.1 s — the better part of a second, which no tap recognizer
    /// accepts.
    private func flickOnCanvas(_ app: XCUIApplication, from: CGVector, to: CGVector) {
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "no canvas to flick on")
        canvas.coordinate(withNormalizedOffset: from)
            .press(forDuration: 0.02,
                   thenDragTo: canvas.coordinate(withNormalizedOffset: to),
                   withVelocity: .fast,
                   thenHoldForDuration: 0)
    }

    /// **A touch that begins on bare paper still settles the box, and it still does so when it
    /// moves.** Both halves matter. The commit is a `UITapGestureRecognizer`, so it fires on a touch
    /// that travelled as well as on a still one, and the fix changes which end of that travel the
    /// decision is read from — so a fix that read the begin point *wrongly* (a stale latch, a
    /// coordinate converted from the wrong view) would leave the artist unable to put a move down by
    /// tapping away. Only this says it did not.
    func testAFlickThatBeginsOnBarePaperStillSettlesTheBox() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        dragOnCanvas(app, from: CGVector(dx: 0.500, dy: 0.22), to: CGVector(dx: 0.530, dy: 0.78))
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5),
                      "Move raised no box, so there is nothing here to settle")

        // Well away from the box, which hugs a stroke drawn down the middle of the paper.
        let host = canvas.frame
        let start = CGVector(dx: 0.30, dy: 0.45)
        flickOnCanvas(app, from: start, to: CGVector(dx: start.dx + 35 / host.width, dy: start.dy))

        // `waitForExistence` is the wrong tool for a disappearance — it returns true at once for an
        // element that is still on screen. This waits for the absence.
        wait(for: [expectation(for: NSPredicate(format: "exists == false"),
                               evaluatedWith: app.buttons["moveBar.doneButton"])],
             timeout: 5)
    }

    /// THE DEFECT. Grab the green rotation knob, drag it sideways a little, let go: the box stays up.
    func testDraggingTheRotationKnobLeavesTheBoxUp() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // A stroke straight down the middle: its box is tall and narrow, and its rotation knob
        // sits `ObjectTransformOverlayView.rotationHandleScreenOffset` (36 pt) above the box's
        // top edge, on the stroke's own x. The box's top is the stroke's top plus half a brush
        // width, so landing a few points below the knob's nominal place keeps the touch inside
        // the knob's 22 pt reach and well clear of the top-middle grip 36 pt below it.
        let strokeTop: CGFloat = 0.30
        dragOnCanvas(app, from: CGVector(dx: 0.5, dy: strokeTop), to: CGVector(dx: 0.5, dy: 0.70))
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5),
                      "Move raised no box, so there is no knob to drag")

        let host = canvas.frame
        let knob = CGVector(dx: 0.5, dy: strokeTop - 32 / host.height)
        flickOnCanvas(app, from: knob, to: CGVector(dx: knob.dx + 40 / host.width, dy: knob.dy))

        // The commit's own animation stands the bar down inside a fraction of a second; a bar that
        // is still there after a whole one was never committed.
        let stillUp = expectation(for: NSPredicate(format: "exists == false"),
                                  evaluatedWith: app.buttons["moveBar.doneButton"])
        stillUp.isInverted = true
        wait(for: [stillUp], timeout: 1.5)
        XCTAssertTrue(app.buttons["moveBar.doneButton"].exists,
                      "THE DEFECT: letting go of the rotation knob baked the move")
    }

    /// **A touch on the box is a touch on the canvas, and closes an open top-bar dropdown the way
    /// every other one does.** Before the touch-down decision above, the box's chrome reached the
    /// tap-away as a tap and `handleMoveBoxCommit` closed the dropdown at *release*, by accident;
    /// refusing the chrome to the tap took that with it, and a review of the change found the
    /// dropdown standing over the canvas through a whole grip drag. `Coordinator.moveBoxTouchDown`
    /// closes it at touch-down now, and the box stays up — the other test's guarantee, re-checked
    /// here because the closing call and the commit used to be the same line.
    func testDraggingAGripClosesAnOpenTopBarDropdown() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        let strokeTop: CGFloat = 0.30
        dragOnCanvas(app, from: CGVector(dx: 0.5, dy: strokeTop), to: CGVector(dx: 0.5, dy: 0.70))

        // **The dropdown first, the box second, and that order is the only one that keeps both.**
        // Opening a top-bar dropdown runs `toggle(_:)` -> `commitAllInteractiveState()`, which
        // commits a float — so raising the box first and the dropdown second bakes the box. Tapping
        // Move runs `toggleMove`, which does not touch `activePanel`, so raising the box while the
        // dropdown is already open leaves the dropdown standing over a live box, which is the state
        // the finding needs.
        app.buttons["toolbar.actionsButton"].tap()
        let dropdownRow = app.buttons["actions.exportRow"]
        XCTAssertTrue(dropdownRow.waitForExistence(timeout: 5), "PREMISE: the Actions dropdown has to be open")

        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5),
                      "Move raised no box, so there is no grip to drag")
        XCTAssertTrue(dropdownRow.exists,
                      "PREMISE: raising the box must have left the dropdown open (it is a top-row dropdown)")

        // Grab a grip and let go without moving far — a touch that lands on the box, which is what
        // has to close the dropdown. (A knob flick would also do, but this keeps to a plain grip.)
        let host = canvas.frame
        let topGrip = CGVector(dx: 0.5, dy: strokeTop)
        flickOnCanvas(app, from: topGrip, to: CGVector(dx: topGrip.dx + 12 / host.width, dy: topGrip.dy))

        wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: dropdownRow)],
             timeout: 3)
        XCTAssertFalse(dropdownRow.exists,
                       "THE GAP: touching the Move box with the Actions dropdown open left the dropdown standing")
        XCTAssertTrue(app.buttons["moveBar.doneButton"].exists,
                      "closing the dropdown must not have baked the move")
    }

    /// **Dragging a corner of a lassoed piece moves that corner and leaves the one across where it is** —
    /// the owner, Dec 14: *"clicking and dragging the nodes scales from the center and not just that node."*
    /// Both corners' places are read off the box as it is drawn, in Uniform and then in Freeform.
    func testDraggingACornerOfALassoedPieceHoldsTheCornerAcross() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        dragOnCanvas(app, from: CGVector(dx: 0.40, dy: 0.25), to: CGVector(dx: 0.55, dy: 0.40))
        app.buttons["toolbar.selectButton"].tap()
        let rectangleMode = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangleMode.waitForExistence(timeout: 5))
        rectangleMode.tap()
        dragOnCanvas(app, from: CGVector(dx: 0.30, dy: 0.15), to: CGVector(dx: 0.65, dy: 0.50))
        app.buttons["toolbar.moveButton"].tap()
        let picker = app.segmentedControls["moveBar.modePicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "Move raised no bar")
        picker.buttons["Uniform"].tap()

        /// The host-normalized place a movebox corner is on the glass.
        func corner(_ box: CGRect, right: Bool, bottom: Bool) -> CGVector {
            CGVector(dx: right ? box.maxX : box.minX, dy: bottom ? box.maxY : box.minY)
        }
        /// A tolerance in the box's own units: about three screen points.
        let slack = 3 / canvas.frame.width

        let first = try XCTUnwrap(settledMoveBox(app), "PREMISE: the lassoed ink is in a box")
        dragOnCanvas(app, from: corner(first, right: true, bottom: true),
                     to: CGVector(dx: first.maxX + 0.08, dy: first.maxY + 0.08))
        let uniform = try XCTUnwrap(settledMoveBox(app))
        attachScreenshot(XCUIScreen.main, "corner-uniform")
        XCTAssertGreaterThan(uniform.maxX, first.maxX + 0.04, "the grabbed corner goes with the finger")
        XCTAssertEqual(uniform.minX, first.minX, accuracy: slack, "the corner across stays — x")
        XCTAssertEqual(uniform.minY, first.minY, accuracy: slack, "the corner across stays — y")
        XCTAssertEqual(uniform.width / uniform.height, first.width / first.height, accuracy: 0.05,
                       "and Uniform keeps the proportions")

        picker.buttons["Freeform"].tap()
        let before = try XCTUnwrap(settledMoveBox(app))
        dragOnCanvas(app, from: corner(before, right: false, bottom: false),
                     to: CGVector(dx: before.minX - 0.08, dy: before.minY))
        let freeform = try XCTUnwrap(settledMoveBox(app))
        attachScreenshot(XCUIScreen.main, "corner-freeform")
        XCTAssertLessThan(freeform.minX, before.minX - 0.04, "the top-left corner goes with the finger")
        XCTAssertEqual(freeform.maxX, before.maxX, accuracy: slack, "the bottom-right corner stays — x")
        XCTAssertEqual(freeform.maxY, before.maxY, accuracy: slack, "the bottom-right corner stays — y")
        XCTAssertTrue(app.buttons["moveBar.doneButton"].exists, "neither drag put the piece down")
    }

    /// **The Move bar's Duplicate stamps the piece and keeps it up, and Clear deletes what the box holds** — the
    /// owner, Dec 14: *"the move menu should also have a clear button and duplicate button like the select menu."*
    /// A short line is lassoed, stamped, dragged, stamped, dragged and put down; three lines are on the paper.
    /// Undo takes them back one at a time. Then Clear on a lassoed one deletes it.
    func testDuplicateStampsCopiesAndClearDeletesTheHeldPiece() throws {
        try duplicateAndClear(onAPixelLayer: false)
    }

    /// The same on a pixel layer, where the piece is a lifted bitmap drawn into its cel off main.
    func testDuplicateAndClearOnAPixelLayer() throws {
        try duplicateAndClear(onAPixelLayer: true)
    }

    private func duplicateAndClear(onAPixelLayer raster: Bool) throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        if raster { addRasterLayer(app) }
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        /// The columns the line is expected in: where it was drawn, one drag right, two drags right.
        let columns = [0.30, 0.45, 0.60]
        dragOnCanvas(app, from: CGVector(dx: columns[0], dy: 0.28), to: CGVector(dx: columns[0], dy: 0.40))

        /// Which of the three places have a line, read off one screenshot: any dark pixel across a short span.
        func lines() throws -> [Bool] {
            let pixel = try pixelProbe(canvas)
            return columns.map { x in
                stride(from: -0.012, through: 0.012, by: 0.002).contains { offset in
                    let colour = pixel(x + offset, 0.34)
                    return Int(colour.r) + Int(colour.g) + Int(colour.b) < 300
                }
            }
        }
        func lassoAndMove(around x: Double) {
            app.buttons["toolbar.selectButton"].tap()
            let rectangleMode = app.buttons["selectPanel.mode.rectangle"]
            XCTAssertTrue(rectangleMode.waitForExistence(timeout: 5))
            rectangleMode.tap()
            dragOnCanvas(app, from: CGVector(dx: x - 0.06, dy: 0.22), to: CGVector(dx: x + 0.06, dy: 0.46))
            app.buttons["toolbar.moveButton"].tap()
            XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 10), "Move raised no bar")
        }
        func boxIsUp(_ message: String) {
            // A pixel layer's box is not in `movebox:` (that is the object box's); its bar says it is up.
            if raster { XCTAssertTrue(app.buttons["moveBar.doneButton"].exists, message) }
            else { XCTAssertNotNil(settledMoveBox(app), message) }
        }
        func dragThePiece(from x: Double, to next: Double) {
            dragOnCanvas(app, from: CGVector(dx: x, dy: 0.34), to: CGVector(dx: next, dy: 0.34))
            boxIsUp("the box is still up after the drag")
        }

        lassoAndMove(around: columns[0])
        let duplicate = app.buttons["moveBar.duplicateButton"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5), "the Move bar has no Duplicate")
        XCTAssertTrue(app.buttons["moveBar.clearButton"].exists, "the Move bar has no Clear")
        attachScreenshot(XCUIScreen.main, "move-bar-\(raster)")

        duplicate.tap()
        boxIsUp("Duplicate keeps the piece up")
        dragThePiece(from: columns[0], to: columns[1])
        duplicate.tap()
        dragThePiece(from: columns[1], to: columns[2])
        dragOnCanvas(app, from: CGVector(dx: 0.80, dy: 0.20), to: CGVector(dx: 0.80, dy: 0.20))
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForNonExistence(timeout: 5), "a tap away puts it down")
        attachScreenshot(XCUIScreen.main, "three-copies-\(raster)")
        XCTAssertEqual(try lines(), [true, true, true], "three copies on the paper")

        // Back one at a time. A lassoed drawing's drags are steps of their own; a lifted bitmap's travel is written
        // when it is stamped or put down.
        let steps: [(lines: [Bool], what: String)] = raster
            ? [([true, true, false], "the put-down"),
               ([true, false, false], "the second stamp"),
               ([true, false, false], "the first stamp, which lay where the line was drawn")]
            : [([true, true, false], "the last drag"),
               ([true, true, false], "the second stamp, which lay under the piece"),
               ([true, false, false], "the first drag")]
        let undo = app.buttons["sideToolbar.undoButton"]
        for step in steps {
            undo.tap()
            XCTAssertEqual(try lines(), step.lines, step.what)
        }
        let redo = app.buttons["sideToolbar.redoButton"]
        redo.tap()
        redo.tap()
        redo.tap()
        XCTAssertEqual(try lines(), [true, true, true])

        app.buttons["toolbar.selectButton"].tap()
        let deselect = app.buttons["selectPanel.deselectButton"]
        if deselect.waitForExistence(timeout: 3), deselect.isEnabled { deselect.tap() }
        lassoAndMove(around: columns[2])
        app.buttons["moveBar.clearButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForNonExistence(timeout: 5), "Clear takes the box down")
        attachScreenshot(XCUIScreen.main, "cleared-\(raster)")
        XCTAssertEqual(try lines(), [true, true, false], "the held line is gone, the others are not")
        undo.tap()
        XCTAssertEqual(try lines(), [true, true, true], "and Undo brings it back")
    }
}
