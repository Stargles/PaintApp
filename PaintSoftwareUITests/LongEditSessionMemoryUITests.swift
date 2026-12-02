import XCTest

/// **A long editing session raises no memory notice, and Undo reaches back past what memory holds**
/// (TODO.md queue (9)(h), owner, Nov 29: *"errors that keep popping up is infuriating when you are just
/// trying to work"*). Cold start on the owner's scene (`OwnersScene`: 5000², five vector layers, six
/// frames), baked, then sixty edits the way he works — twelve boxes of four pen strokes each, every box
/// filled — and then Undo down the history, far past the steps the memory manager keeps in memory
/// (`UndoHistory.residentSteps`), asserting at the pixels that each step undid what it should.
///
/// **What is asserted is what the artist sees**: no memory banner was ever raised in the session
/// (`notices:` on `canvas.host` tallies every raise, since a banner dismisses itself), every fill landed
/// whole (five points inside each box are ink), and the screen after each Undo shows the drawing as it
/// stood that many edits ago.
final class LongEditSessionMemoryUITests: PaintUITestCase {

    /// What the session's own undos and redos report — the only notices ordinary work may raise.
    private static let reports = ["historyUndo", "historyRedo"]

    /// Twelve boxes in the two bands of open paper between frame 1's rows of layers 1–3, each `side` wide.
    private struct Box {
        let minX: Double, minY: Double, maxX: Double, maxY: Double
        var centre: (Double, Double) { ((minX + maxX) / 2, (minY + maxY) / 2) }
        /// Five points well inside the box: what a whole fill inks.
        var inside: [(Double, Double)] {
            let (cx, cy) = centre, dx = (maxX - minX) * 0.25, dy = (maxY - minY) * 0.25
            return [(cx, cy), (cx - dx, cy - dy), (cx + dx, cy - dy), (cx - dx, cy + dy), (cx + dx, cy + dy)]
        }
        /// A point on the box's left side, halfway down — inked by its first stroke.
        var leftSide: (Double, Double) { (minX, (minY + maxY) / 2) }
    }

    private func boxes() -> [Box] {
        let first = OwnersScene.row(layer: 0, frame: 0), second = OwnersScene.row(layer: 1, frame: 0)
        let third = OwnersScene.row(layer: 2, frame: 0)
        let bands = [(first, second), (second, third)].map { ($0.0 + ($0.1 - $0.0) * 0.2, $0.0 + ($0.1 - $0.0) * 0.8) }
        return bands.flatMap { band in
            stride(from: 0.06, to: 0.9, by: 0.145).map { x in Box(minX: x, minY: band.0, maxX: x + 0.09, maxY: band.1) }
        }
    }

    /// Selects a tool and leaves its panel shut, so the canvas is clear to draw or tap on.
    private func choose(_ app: XCUIApplication, _ button: String, panel: XCUIElement) {
        app.buttons[button].tap()
        if panel.waitForExistence(timeout: 1.5) {
            app.buttons[button].tap()
            XCTAssertTrue(panel.waitForNonExistence(timeout: 5), "\(button)'s panel shuts, leaving the canvas clear")
        }
    }

    /// Every notice raised this session other than an undo's or a redo's report (TODO.md queue (13): the
    /// gate fails on any notice).
    private func noticesRaised(_ app: XCUIApplication) -> [String] {
        let field = readField(app, "notices:")
        XCTAssertFalse(field.hasPrefix("?("), "PREMISE: canvas.host publishes notices:")
        guard field != "none" else { return [] }
        return field.split(separator: ";").map(String.init).filter { entry in
            !Self.reports.contains { entry.hasPrefix($0 + "=") }
        }
    }

    func testSixtyEditsWithFillsRaiseNoMemoryNoticeAndUndoReachesPastMemory() throws {
        let (app, canvas) = launchOwnersScene()
        waitForEveryFrameBaked(app)
        let paper = paperRect(in: canvas, canvasSize: OwnersScene.canvasSize)
        func at(_ point: (Double, Double)) -> CGVector { onHost(paper, point.0, point.1) }
        let boxes = boxes()
        XCTAssertEqual(boxes.count, 12, "PREMISE: twelve boxes, sixty edits")
        for box in boxes {
            assertAboveTheDock(app, canvas, dy: at((box.minX, box.maxY)).dy, "a box's bottom edge")
            assertBelowTheToolbar(app, canvas, dy: at((box.minX, box.minY)).dy, "a box's top edge")
        }

        setBrushSize(app, tool: "brush", normalized: 0.3)
        app.buttons["toolbar.brushButton"].tap()
        let brushPanel = app.scrollViews["brushPanel.groupList"]
        XCTAssertTrue(brushPanel.waitForNonExistence(timeout: 5), "PREMISE: the brushes menu closes")
        let fillPanel = app.sliders["fillPanel.edgeOverlapSlider"]
        let overshoot = 0.012
        for (index, box) in boxes.enumerated() {
            if index > 0 { choose(app, "toolbar.brushButton", panel: brushPanel) }
            let sides: [((Double, Double), (Double, Double))] = [
                ((box.minX, box.minY - overshoot), (box.minX, box.maxY + overshoot)),
                ((box.minX - overshoot, box.maxY), (box.maxX + overshoot, box.maxY)),
                ((box.maxX, box.maxY + overshoot), (box.maxX, box.minY - overshoot)),
                ((box.maxX + overshoot, box.minY), (box.minX - overshoot, box.minY)),
            ]
            for side in sides { drawLine(on: canvas, from: at(side.0), to: at(side.1)) }
            XCTAssertTrue(waitUntil(canvas, at(box.leftSide), isInk, timeout: 20), "box \(index)'s strokes are drawn")
            choose(app, "toolbar.fillButton", panel: fillPanel)
            canvas.coordinate(withNormalizedOffset: at(box.centre)).tap()
            XCTAssertTrue(waitUntil(canvas, at(box.centre), isInk, timeout: 20), "box \(index)'s fill is drawn")
            print("LONGEDIT box \(index): notices=\(readField(app, "notices:")) budget=\(readField(app, "budget:"))"
                  + " heldBy=\(readField(app, "heldBy:")) grants=\(readField(app, "grantsBy:"))"
                  + " refusedBy=\(readField(app, "refusedBy:")) overdrafts=\(readField(app, "overdrafts:"))")
        }
        // Setting the fill down: a tool switch commits the adjustable fill.
        choose(app, "toolbar.brushButton", panel: brushPanel)
        attachScreenshot(XCUIScreen.main, "long-edit-session-done")

        for (index, box) in boxes.enumerated() {
            for point in box.inside {
                XCTAssertTrue(waitUntil(canvas, at(point), isInk, timeout: 10),
                              "box \(index)'s fill landed whole: \(point) inside it is ink")
            }
        }
        XCTAssertEqual(noticesRaised(app), [], "no notice in sixty edits — notices: \(readField(app, "notices:"))")

        // Undo all but the first box's five edits: fifty-five presses, nearly all of them past the
        // steps the manager keeps in memory. After each box's five, that box is gone and the one
        // before it is whole.
        let undo = app.buttons["sideToolbar.undoButton"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        for index in stride(from: boxes.count - 1, through: 1, by: -1) {
            for _ in 0..<5 { undo.tap() }
            XCTAssertTrue(waitUntil(canvas, at(boxes[index].leftSide), { !self.isInk($0) }, timeout: 20),
                          "five undos took box \(index) away")
            if index % 4 == 1 || index == boxes.count - 1 {
                XCTAssertTrue(waitUntil(canvas, at(boxes[index - 1].centre), isInk, timeout: 20),
                              "box \(index - 1) is still filled after undoing box \(index)")
            }
        }
        attachScreenshot(XCUIScreen.main, "long-edit-session-undone-to-box-0")
        // The first box's fill, then its strokes — the oldest steps of the session.
        undo.tap()
        XCTAssertTrue(waitUntil(canvas, at(boxes[0].centre), { !self.isInk($0) }, timeout: 20),
                      "the oldest fill comes off with one more undo")
        XCTAssertTrue(waitUntil(canvas, at(boxes[0].leftSide), isInk, timeout: 20), "its box's strokes stay")
        let redo = app.buttons["sideToolbar.redoButton"]
        XCTAssertTrue(redo.waitForExistence(timeout: 5))
        redo.tap()
        XCTAssertTrue(waitUntil(canvas, at(boxes[0].centre), isInk, timeout: 20), "redo puts the oldest fill back")
        XCTAssertEqual(noticesRaised(app), [], "no notice through the undos — notices: \(readField(app, "notices:"))")
        print("LONGEDIT end: notices=\(readField(app, "notices:")) budget=\(readField(app, "budget:"))"
              + " heldBy=\(readField(app, "heldBy:"))")
    }

    /// **Move and fill on the owner's scene with the iPad nearly full complete whole, and say nothing**
    /// (TODO.md queue (13), owner, Dec 2: *"ipad out of memory, cant perform action … Happens when I fill
    /// or move things"*). The simulator runs as an iPad 9 (`-uiTestAppLimitMiB 1850`: the budget sized
    /// from it and the device valve live, the limit less the app's own footprint), with ballast standing
    /// in for what the device spends that the simulator does not count in the app (GPU textures, the
    /// screen's surfaces) — so the app sits as near its limit as the owner's does. Cold start: frame 1's
    /// stroke on layer 1 is lassoed with the Select tool's rectangle, lifted with Move, dragged right and
    /// set down; then the open paper is filled, which redraws the whole layer. Asserted at the pixels: the
    /// stroke left where it was and arrived where it was dragged, the fill reaches every corner of the
    /// paper; and no notice of any kind was raised.
    func testMoveAndFillWithTheiPadNearlyFullCompleteWholeAndRaiseNoNotice() throws {
        let ballast = ProcessInfo.processInfo.environment["PAINTAPP_BALLAST_MIB"] ?? "850"
        let (app, canvas) = launchOwnersScene(["-uiTestAppLimitMiB", "1850", "-uiTestBallastMiB", ballast])
        // Not the whole bake: with the device this full the bake waits for room (R3 work may wait), and
        // the artist works on the frame in front of him meanwhile.
        let shown = NSPredicate { _, _ in
            let frames = self.framesShown(app, canvas, x: 0.8)
            return frames.count >= 3 && frames.allSatisfy { $0 == "0" }
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 60),
                       .completed, "PREMISE: frame 1 is drawn: \(framesShown(app, canvas, x: 0.8))")
        let paper = paperRect(in: canvas, canvasSize: OwnersScene.canvasSize)
        func at(_ x: Double, _ y: Double) -> CGVector { onHost(paper, x, y) }
        func census(_ what: String) {
            print("PRESSURE \(what): notices=\(readField(app, "notices:")) budget=\(readField(app, "budget:"))"
                  + " gap=\(readField(app, "gap:")) heldBy=\(readField(app, "heldBy:"))"
                  + " refusedBy=\(readField(app, "refusedBy:")) overdrafts=\(readField(app, "overdrafts:"))")
        }
        census("frame 1 shown")

        // Move: the stroke runs 0.15–0.85 of the paper; the rectangle takes all of it, and it goes a
        // twentieth of the paper right.
        let row = OwnersScene.row(layer: 0, frame: 0)
        XCTAssertTrue(waitUntil(canvas, at(0.17, row), isInk, timeout: 20), "PREMISE: the stroke starts at 0.15")
        XCTAssertTrue(waitUntil(canvas, at(0.88, row), { !self.isInk($0) }, timeout: 20), "PREMISE: and ends at 0.85")
        app.buttons["toolbar.selectButton"].tap()
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5))
        rectangle.tap()
        dragOnCanvas(app, from: at(0.1, row - OwnersScene.rowStep / 2), to: at(0.9, row + OwnersScene.rowStep / 2))
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move lifted the loop into a box")
        census("lifted")
        let grab = canvas.coordinate(withNormalizedOffset: at(0.5, row))
        grab.press(forDuration: 0.5, thenDragTo: grab.withOffset(CGVector(dx: canvas.frame.width * paper.width * 0.05, dy: 0)),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
        app.buttons["moveBar.doneButton"].tap()
        XCTAssertTrue(waitUntil(canvas, at(0.17, row), { !self.isInk($0) }, timeout: 20), "the stroke left where it was")
        XCTAssertTrue(waitUntil(canvas, at(0.88, row), isInk, timeout: 20), "and is set down where it was dragged")
        attachScreenshot(XCUIScreen.main, "moved-nearly-full")
        census("set down")

        // Fill: the open paper above the rows, which runs round every stroke to every edge.
        choose(app, "toolbar.fillButton", panel: app.sliders["fillPanel.edgeOverlapSlider"])
        canvas.coordinate(withNormalizedOffset: at(0.5, 0.08)).tap()
        let between = (row + OwnersScene.row(layer: 1, frame: 0)) / 2
        assertAboveTheDock(app, canvas, dy: at(0.5, between).dy, "the fill's lowest probe")
        for point in [(0.5, 0.08), (0.03, 0.15), (0.97, 0.15), (0.03, between), (0.5, between), (0.97, between)] {
            XCTAssertTrue(waitUntil(canvas, at(point.0, point.1), isInk, timeout: 20),
                          "the fill reached \(point) — the whole of the open paper")
        }
        attachScreenshot(XCUIScreen.main, "filled-nearly-full")
        census("filled")
        XCTAssertEqual(noticesRaised(app), [], "no notice of any kind through the Move and the fill")
    }
}
