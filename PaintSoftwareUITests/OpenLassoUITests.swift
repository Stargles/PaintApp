import XCTest

/// **The Freehand lasso takes taps as corners and closes on its start node** — TODO (184), driven from a
/// new document the way the artist drives it: the Select tool in Freehand, the pen tapping the four
/// corners of a square, a tap on the first corner's node, and then a loop drawn in one stroke.
///
/// Two readings of every step, because either alone would let the other lie: the **host's published
/// `lasso:` field** (how many points the open lasso holds, `none` when closed), which the model owns,
/// and **what is drawn** — a pixel probe for the start node's blue ring, and the ink the panel's Clear
/// takes, which is the selection's own shape.
///
/// What the artist does next, at every step: tap Select (Freehand is the default mode); tap a corner —
/// a node appears there; tap the next corner — the outline jumps to it; tap the last corner, then the
/// first corner's node — the lasso closes into a selection; or draw one stroke round something and lift
/// where it began.
final class OpenLassoUITests: PaintUITestCase {

    /// The node's ring is the ants' blue; the scan reads along a row for it. The disc is white (paper
    /// white) and the ring is the only part that tells it from bare paper.
    private func isNodeRing(_ pixel: RGBA) -> Bool {
        pixel.b > 200 && pixel.r < 90 && pixel.g < 170
    }

    /// Whether the ring of a node centred on `point` (screen points) is drawn: a scan from 8 to 13 points
    /// out, over the quarter-circle to the upper left, for a blue pixel. **That quarter and no other**,
    /// because the lasso's own outline — and the ants of the square it closes into — run to the right
    /// and downward from the node, and their blue shadow would read as a ring.
    private func nodeIsDrawn(_ canvas: XCUIElement, at point: CGPoint) throws -> Bool {
        let frame = canvas.frame
        let probe = try pixelProbe(canvas)
        for radius in stride(from: 8.0, through: 13.0, by: 0.5) {
            for degrees in stride(from: 185.0, through: 265.0, by: 5.0) {
                let angle = degrees * .pi / 180
                let x = (Double(point.x) + radius * cos(angle) - Double(frame.minX)) / Double(frame.width)
                let y = (Double(point.y) + radius * sin(angle) - Double(frame.minY)) / Double(frame.height)
                if isNodeRing(probe(x, y)) { return true }
            }
        }
        return false
    }

    private func hostPoint(_ canvas: XCUIElement, _ offset: CGVector) -> CGPoint {
        let frame = canvas.frame
        return CGPoint(x: frame.minX + frame.width * offset.dx, y: frame.minY + frame.height * offset.dy)
    }

    func testFourTapsAndATapOnTheNodeSelectASquareAndAOneStrokeLoopStillCloses() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(paper, dx, dy) }

        // 1. Three red marks on the default vector layer: one at the middle of the square the taps will
        //    outline, one in its bottom-left corner — inside the square, outside the triangle the first
        //    three corners make, so only a fourth corner takes it — and one well outside.
        setBrushColor(app, hex: "FF0000")
        setBrushSize(app, normalized: 0.12)
        let centre = at(0.35, 0.24), bottomLeft = at(0.22, 0.33), outside = at(0.75, 0.24)
        drawLine(on: canvas, from: at(0.30, 0.24), to: at(0.40, 0.24))
        drawLine(on: canvas, from: at(0.19, 0.33), to: at(0.25, 0.33))
        drawLine(on: canvas, from: at(0.68, 0.24), to: at(0.82, 0.24))
        for (name, mark) in [("middle", centre), ("bottom-left", bottomLeft), ("outside", outside)] {
            XCTAssertTrue(waitUntil(canvas, mark, isRed), "PREMISE: the \(name) mark is on screen")
        }

        // 2. Select, Freehand (the default mode, picked anyway so the test does not lean on it).
        app.buttons["toolbar.selectButton"].tap()
        let freehand = app.buttons["selectPanel.mode.lasso"]
        XCTAssertTrue(freehand.waitForExistence(timeout: 5), "the Select panel offers Freehand")
        freehand.tap()
        let deselect = app.buttons["selectPanel.deselectButton"]
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))
        XCTAssertFalse(deselect.isEnabled, "PREMISE: nothing is selected")
        XCTAssertEqual(readField(app, "lasso:"), "none", "PREMISE: no lasso is open")

        // 3. Four taps, at the corners of a square. The first drops the node; the others are corners.
        let corners = [at(0.15, 0.12), at(0.55, 0.12), at(0.55, 0.38), at(0.15, 0.38)]
        assertAboveTheDock(app, canvas, dy: corners[2].dy, "The square's bottom corners")
        assertBelowTheToolbar(app, canvas, dy: corners[0].dy, "The square's top corners")
        let node = hostPoint(canvas, corners[0])
        XCTAssertFalse(try nodeIsDrawn(canvas, at: node), "PREMISE: no node before the first tap")
        for (index, corner) in corners.enumerated() {
            canvas.coordinate(withNormalizedOffset: corner).tap()
            XCTAssertTrue(settledField(app, "lasso:", equals: "\(index + 1)"),
                          "corner \(index + 1) joined the open lasso (it holds \(readField(app, "lasso:")))")
            XCTAssertEqual(deselect.isEnabled, index >= 2,
                           "two corners enclose nothing; from the third the open lasso acts as the closed one (§5.29)")
        }
        XCTAssertTrue(try nodeIsDrawn(canvas, at: node), "the start node is drawn where the first tap landed")
        attachScreenshot(app, "open-lasso-four-corners")

        // 4. The tap on the node closes it, and the selection is the square.
        canvas.coordinate(withNormalizedOffset: corners[0]).tap()
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "the tap on the node closed the lasso")
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))
        XCTAssertTrue(deselect.isEnabled, "…into a selection")
        XCTAssertFalse(try nodeIsDrawn(canvas, at: node), "…and the node is gone")
        attachScreenshot(app, "square-selected")

        let clear = app.buttons["selectPanel.clearButton"]
        clear.tap()
        XCTAssertTrue(waitUntil(canvas, centre, isWhitish), "Clear took the mark in the middle of the square")
        XCTAssertTrue(waitUntil(canvas, bottomLeft, isWhitish),
                      "…and the one in its fourth corner: the selection is the square, not the triangle of the first three taps")
        XCTAssertTrue(waitUntil(canvas, outside, isRed), "…and left the mark outside it")

        // 5. The previous behaviour stays: one stroke round the last mark, lifted where it began, closes.
        deselect.tap()
        XCTAssertFalse(deselect.isEnabled, "PREMISE: the square is put away")
        try drawFreehandLoop(app, from: at(0.62, 0.14), to: at(0.90, 0.34))
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "a stroke that ends where it began closes on lift")
        XCTAssertTrue(deselect.isEnabled, "…into a selection")
        clear.tap()
        XCTAssertTrue(waitUntil(canvas, outside, isWhitish), "the loop's Clear took the mark inside it")
        attachScreenshot(app, "one-stroke-loop-cleared")
    }

    func testMoveClosesAnOpenFreehandUAndMovesOnlyTheInkInside() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        let exposed = visiblePaperRect(app, in: canvas)
        let top = exposed.minY + exposed.height * 0.12
        let row = exposed.minY + exposed.height * 0.26
        let bottom = exposed.minY + exposed.height * 0.39
        func at(_ x: Double, _ y: Double) -> CGVector {
            CGVector(dx: paper.minX + paper.width * x, dy: y)
        }

        setBrushColor(app, hex: "FF0000")
        setBrushSize(app, normalized: 0.12)
        let inside = at(0.36, row), outside = at(0.73, row)
        drawLine(on: canvas, from: at(0.30, row), to: at(0.42, row))
        drawLine(on: canvas, from: at(0.67, row), to: at(0.79, row))
        XCTAssertTrue(waitUntil(canvas, inside, isRed), "the ink inside the U is drawn")
        XCTAssertTrue(waitUntil(canvas, outside, isRed), "the ink outside the U is drawn")

        app.buttons["toolbar.selectButton"].tap()
        let freehand = app.buttons["selectPanel.mode.lasso"]
        XCTAssertTrue(freehand.waitForExistence(timeout: 5))
        freehand.tap()
        assertBelowTheToolbar(app, canvas, dy: top, "The open end of the U")
        assertAboveTheDock(app, canvas, dy: bottom, "The bottom of the U")
        let corners = [at(0.23, top), at(0.23, bottom), at(0.50, bottom), at(0.50, top)]
            .map { hostPoint(canvas, $0) }
        let points = zip(corners, corners.dropFirst()).flatMap { a, b in
            (0..<10).map { step in
                let t = Double(step) / 10
                return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
        }
        try fingerStroke(through: points + [corners[3]])
        XCTAssertTrue(try nodeIsDrawn(canvas, at: corners[0]), "the lifted U still has its open start node")
        XCTAssertTrue(app.buttons["selectPanel.deselectButton"].isEnabled, "the open U already acts as a closed loop")
        attachScreenshot(XCUIScreen.main, "open-u-before-move")

        app.buttons["toolbar.moveButton"].tap()
        let done = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "one Move tap lifts the enclosed ink")
        let box = try XCTUnwrap(settledMoveBox(app))
        XCTAssertTrue(box.contains(CGPoint(x: inside.dx, y: inside.dy)))
        XCTAssertLessThan(box.maxX, at(0.50, row).dx, "the Move box fits only the enclosed stroke")
        let probe = try pixelProbe(canvas)
        let blueEdge = (-3...3).contains { offset in
            isNodeRing(probe(box.midX, box.minY + Double(offset) / canvas.frame.height))
        }
        XCTAssertTrue(blueEdge, "the blue Move box is drawn over the ink")
        XCTAssertFalse(try nodeIsDrawn(canvas, at: corners[0]), "the open start node has gone")
        attachScreenshot(XCUIScreen.main, "open-u-move-box")

        let destination = row + exposed.height * 0.19
        assertAboveTheDock(app, canvas, dy: destination, "The moved stroke")
        dragOnCanvas(app, from: CGVector(dx: box.midX, dy: box.midY),
                     to: CGVector(dx: box.midX, dy: box.midY + destination - row))
        let moved = try XCTUnwrap(settledMoveBox(app))
        XCTAssertGreaterThan(moved.midY - box.midY, exposed.height * 0.09, "dragging the Move box moves the ink")
        done.tap()

        let landed = CGVector(dx: inside.dx + moved.midX - box.midX, dy: inside.dy + moved.midY - box.midY)
        XCTAssertTrue(waitUntil(canvas, landed, isRed), "the moved stroke is drawn at its new position")
        XCTAssertTrue(waitUntil(canvas, inside, isWhitish), "the moved stroke left its old position")
        XCTAssertTrue(waitUntil(canvas, outside, isRed), "the ink outside the U stayed where it was")
        attachScreenshot(XCUIScreen.main, "open-u-moved-ink")
    }

    /// **A stroke lifted anywhere else leaves the lasso open**, and Undo takes it back — then a mode
    /// switch puts an open lasso down. The straight drag is `dragOnCanvas`: it lifts nowhere near where
    /// it landed, which used to select the diagonal's bounding box and now selects nothing.
    func testAStrokeLiftedAwayLeavesTheLassoOpenUndoTakesItBackAndAModeSwitchPutsItDown() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(paper, dx, dy) }

        app.buttons["toolbar.selectButton"].tap()
        let freehand = app.buttons["selectPanel.mode.lasso"]
        XCTAssertTrue(freehand.waitForExistence(timeout: 5))
        freehand.tap()
        let deselect = app.buttons["selectPanel.deselectButton"]
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))

        assertAboveTheDock(app, canvas, dy: at(0.55, 0.36).dy, "The open lasso's stroke and tap")
        dragOnCanvas(app, from: at(0.15, 0.12), to: at(0.55, 0.30))
        let held = readField(app, "lasso:")
        XCTAssertNotEqual(held, "none", "the stroke lifted away from where it landed leaves the lasso open")
        XCTAssertTrue(deselect.isEnabled, "…and acts as the closed loop its straight edge back to the node makes")
        XCTAssertTrue(try nodeIsDrawn(canvas, at: hostPoint(canvas, at(0.15, 0.12))),
                      "…with its node where the pen landed")
        attachScreenshot(app, "open-lasso-after-a-stroke")

        // A tap joins it as a corner.
        canvas.coordinate(withNormalizedOffset: at(0.55, 0.36)).tap()
        XCTAssertTrue(settledField(app, "lasso:", differsFrom: held), "a tap adds a corner to the open lasso")

        // Undo takes the corner back, then the stroke.
        let undo = app.buttons["sideToolbar.undoButton"]
        undo.tap()
        XCTAssertTrue(settledField(app, "lasso:", equals: held), "undo took the corner back")
        undo.tap()
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "…and the next press the stroke, which was the lasso")
        XCTAssertFalse(deselect.isEnabled, "…and the selection it made goes with it")

        // A mode switch puts an open lasso down.
        canvas.coordinate(withNormalizedOffset: at(0.20, 0.15)).tap()
        XCTAssertTrue(settledField(app, "lasso:", equals: "1"), "PREMISE: a tap dropped a node")
        app.buttons["selectPanel.mode.rectangle"].tap()
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "another selection mode puts the open lasso down")
        XCTAssertFalse(try nodeIsDrawn(canvas, at: hostPoint(canvas, at(0.20, 0.15))), "…and its node with it")
    }

    /// **A colour picked in the middle of a lasso leaves the corners where they are** — TODO (187), the
    /// owner, 2026-10-12. From a new document: two taps in Freehand, the sidebar's eyedropper armed, a
    /// red mark tapped to take its colour, two more taps and a tap on the node — and the selection is
    /// the quadrilateral all four corners make.
    ///
    /// Two readings of every step: the host's `lasso:` field (the open lasso's point count) and the
    /// start node's blue ring, drawn; and at the end the ink Clear takes, which is the selection's own
    /// shape — a mark in the fourth corner's region goes only if the corner placed after the pick is
    /// part of the loop.
    ///
    /// What the artist does next, at every step: tap two corners; tap Pick, then a colour on the canvas
    /// — the swatch turns that colour and the Select tool is still where it was, with its node and its
    /// outline; tap the rest of the corners and the node.
    func testAColourPickedMidLassoLeavesTheCornersAndTheLassoClosesIntoTheQuadrilateral() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(paper, dx, dy) }

        // 1. Red marks as in the square test, then a blue brush so that a pick has something to change.
        setBrushColor(app, hex: "FF0000")
        setBrushSize(app, normalized: 0.12)
        let centre = at(0.35, 0.24), bottomLeft = at(0.22, 0.33), outside = at(0.75, 0.24)
        drawLine(on: canvas, from: at(0.30, 0.24), to: at(0.40, 0.24))
        drawLine(on: canvas, from: at(0.19, 0.33), to: at(0.25, 0.33))
        drawLine(on: canvas, from: at(0.68, 0.24), to: at(0.82, 0.24))
        for (name, mark) in [("middle", centre), ("bottom-left", bottomLeft), ("outside", outside)] {
            XCTAssertTrue(waitUntil(canvas, mark, isRed), "PREMISE: the \(name) mark is on screen")
        }
        setBrushColor(app, hex: "0000FF")
        let pick = app.buttons["sideToolbar.eyedropperButton"]
        XCTAssertTrue(pick.waitForExistence(timeout: 5))
        XCTAssertEqual(pick.value as? String, "0000FF", "PREMISE: the brush is blue")

        // 2. Freehand, and two corners of the square.
        app.buttons["toolbar.selectButton"].tap()
        let freehand = app.buttons["selectPanel.mode.lasso"]
        XCTAssertTrue(freehand.waitForExistence(timeout: 5), "the Select panel offers Freehand")
        freehand.tap()
        let deselect = app.buttons["selectPanel.deselectButton"]
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))
        let corners = [at(0.15, 0.12), at(0.55, 0.12), at(0.55, 0.38), at(0.15, 0.38)]
        assertAboveTheDock(app, canvas, dy: corners[2].dy, "The square's bottom corners")
        assertBelowTheToolbar(app, canvas, dy: corners[0].dy, "The square's top corners")
        let node = hostPoint(canvas, corners[0])
        for index in 0..<2 {
            canvas.coordinate(withNormalizedOffset: corners[index]).tap()
            XCTAssertTrue(settledField(app, "lasso:", equals: "\(index + 1)"), "corner \(index + 1) joined the open lasso")
        }
        XCTAssertTrue(try nodeIsDrawn(canvas, at: node), "PREMISE: the start node is drawn")

        // 3. Arm the eyedropper: the lasso is still open, and the node still drawn.
        pick.tap()
        XCTAssertTrue(pick.isSelected, "the eyedropper is armed")
        XCTAssertEqual(readField(app, "lasso:"), "2", "arming it did not put the lasso down")
        XCTAssertTrue(try nodeIsDrawn(canvas, at: node), "…its node is still drawn")

        // 4. Pick the red mark: the swatch turns red, the tool is handed back, the lasso is still open.
        canvas.coordinate(withNormalizedOffset: outside).tap()
        let picked = expectation(for: NSPredicate(format: "value == %@", "FF0000"), evaluatedWith: pick)
        XCTAssertEqual(XCTWaiter().wait(for: [picked], timeout: 10), .completed, "the pick took the red")
        let handedBack = expectation(for: NSPredicate(format: "isSelected == false"), evaluatedWith: pick)
        XCTAssertEqual(XCTWaiter().wait(for: [handedBack], timeout: 10), .completed, "…and handed the canvas back")
        XCTAssertEqual(readField(app, "lasso:"), "2", "the pick did not put the lasso down")
        XCTAssertTrue(try nodeIsDrawn(canvas, at: node), "…and its node is still drawn")
        XCTAssertFalse(deselect.isEnabled, "an open lasso selects nothing yet")
        attachScreenshot(app, "open-lasso-after-the-pick")

        // 5. The other two corners, and the node: the lasso closes into the square.
        for index in 2..<4 {
            canvas.coordinate(withNormalizedOffset: corners[index]).tap()
            XCTAssertTrue(settledField(app, "lasso:", equals: "\(index + 1)"),
                          "corner \(index + 1) joined the lasso the pick had left open (it holds \(readField(app, "lasso:")))")
        }
        canvas.coordinate(withNormalizedOffset: corners[0]).tap()
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "the tap on the node closed the lasso")
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))
        XCTAssertTrue(deselect.isEnabled, "…into a selection")
        attachScreenshot(app, "quadrilateral-selected")

        app.buttons["selectPanel.clearButton"].tap()
        XCTAssertTrue(waitUntil(canvas, centre, isWhitish), "Clear took the mark in the middle of the square")
        XCTAssertTrue(waitUntil(canvas, bottomLeft, isWhitish),
                      "…and the one in its fourth corner: the corners placed before and after the pick made one shape")
        XCTAssertTrue(waitUntil(canvas, outside, isRed), "…and left the mark outside it")
    }

    // MARK: - An open lasso acts as closed for every action (§5.29)

    /// Two red marks on a fresh landscape document, an OPEN freehand U drawn round the left one and
    /// lifted away from where it began. Returns the canvas, both marks, and the U's start node.
    private func openUAroundTheLeftMark(_ app: XCUIApplication) throws
        -> (canvas: XCUIElement, inside: CGVector, outside: CGVector, node: CGPoint) {
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        let exposed = visiblePaperRect(app, in: canvas)
        let top = exposed.minY + exposed.height * 0.12
        let row = exposed.minY + exposed.height * 0.26
        let bottom = exposed.minY + exposed.height * 0.39
        func at(_ x: Double, _ y: Double) -> CGVector { CGVector(dx: paper.minX + paper.width * x, dy: y) }

        setBrushColor(app, hex: "FF0000")
        setBrushSize(app, normalized: 0.12)
        let inside = at(0.36, row), outside = at(0.73, row)
        drawLine(on: canvas, from: at(0.30, row), to: at(0.42, row))
        drawLine(on: canvas, from: at(0.67, row), to: at(0.79, row))
        XCTAssertTrue(waitUntil(canvas, inside, isRed), "PREMISE: the mark inside the U is drawn")
        XCTAssertTrue(waitUntil(canvas, outside, isRed), "PREMISE: the mark outside it is drawn")

        app.buttons["toolbar.selectButton"].tap()
        let freehand = app.buttons["selectPanel.mode.lasso"]
        XCTAssertTrue(freehand.waitForExistence(timeout: 5))
        freehand.tap()
        assertBelowTheToolbar(app, canvas, dy: top, "The open end of the U")
        assertAboveTheDock(app, canvas, dy: bottom, "The bottom of the U")
        XCTAssertFalse(app.buttons["selectPanel.clearButton"].isEnabled, "PREMISE: nothing is selected")
        let corners = [at(0.23, top), at(0.23, bottom), at(0.50, bottom), at(0.50, top)]
            .map { hostPoint(canvas, $0) }
        let points = zip(corners, corners.dropFirst()).flatMap { a, b in
            (0..<10).map { step in
                let t = Double(step) / 10
                return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
        }
        try fingerStroke(through: points + [corners[3]])
        XCTAssertNotEqual(readField(app, "lasso:"), "none", "PREMISE: the U is still open")
        XCTAssertTrue(try nodeIsDrawn(canvas, at: corners[0]), "PREMISE: its start node is drawn")
        return (canvas, inside, outside, corners[0])
    }

    /// **The whole bottom bar works on a lasso nobody closed** — the owner, 2026-11-17: *"even if the
    /// lasso is open, it should still treat it as a closed one."* Copy, To New Layer (the ink is on a
    /// new layer) and Clear (the area is empty) each act on the U's closed shape, and Move too.
    func testAnOpenLassoIsTheClosedOneForCopyToNewLayerAndClear() throws {
        let app = XCUIApplication()
        let (canvas, inside, outside, node) = try openUAroundTheLeftMark(app)
        for id in ["copyButton", "duplicateButton", "moveToNewLayerButton", "fillButton", "clearButton", "deselectButton"] {
            XCTAssertTrue(app.buttons["selectPanel.\(id)"].isEnabled, "\(id) is live with the lasso still open")
        }
        attachScreenshot(XCUIScreen.main, "open-u-bar-live")

        app.buttons["selectPanel.copyButton"].tap()
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "Copy took the open lasso as the loop it acts as")
        XCTAssertTrue(app.buttons["selectPanel.clearButton"].isEnabled, "…and the selection stands")

        app.buttons["selectPanel.moveToNewLayerButton"].tap()
        let done = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "the enclosed ink comes up in the Move box on its new layer")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitUntil(canvas, inside, isRed), "the ink is still on the canvas")
        XCTAssertTrue(waitUntil(canvas, outside, isRed), "…and so is the ink outside the U")
        XCTAssertFalse(try nodeIsDrawn(canvas, at: node), "the node went with the open lasso")
        openLayerPanel(app)
        let moved = try XCTUnwrap(readVectorMarker(app, layerIndex: 1), "To New Layer made a second layer")
        XCTAssertEqual(moved.strokes, 1, "…holding the stroke inside the U and not the one outside")
        XCTAssertEqual(readVectorMarker(app, layerIndex: 0)?.strokes, 1, "the original kept the outside stroke")
    }

    func testAnOpenLassoIsTheClosedOneForClear() throws {
        let app = XCUIApplication()
        let (canvas, inside, outside, _) = try openUAroundTheLeftMark(app)
        app.buttons["selectPanel.clearButton"].tap()
        XCTAssertTrue(waitUntil(canvas, inside, isWhitish), "Clear emptied the area the open U encloses")
        XCTAssertTrue(waitUntil(canvas, outside, isRed), "…and left the ink outside it")
        attachScreenshot(XCUIScreen.main, "open-u-cleared")
    }

    // MARK: - Opening an editor puts an open lasso down (TODO (188))

    /// Select, Freehand, and the pen tapped onto each of `corners`: the lasso is open with that many
    /// points, and its node is drawn where the first tap landed.
    private func openALasso(_ app: XCUIApplication, _ canvas: XCUIElement, corners: [CGVector]) throws {
        let freehand = app.buttons["selectPanel.mode.lasso"]
        XCTAssertTrue(freehand.waitForExistence(timeout: 5), "the Select panel offers Freehand")
        freehand.tap()
        assertBelowTheToolbar(app, canvas, dy: corners[0].dy, "The lasso's corners")
        for (index, corner) in corners.enumerated() {
            canvas.coordinate(withNormalizedOffset: corner).tap()
            XCTAssertTrue(settledField(app, "lasso:", equals: "\(index + 1)"), "corner \(index + 1) joined the open lasso")
        }
        XCTAssertTrue(try nodeIsDrawn(canvas, at: hostPoint(canvas, corners[0])), "PREMISE: the start node is drawn")
    }

    /// **Add Text puts an open lasso down** — TODO (188). Two corners placed in Freehand, then the Add
    /// menu and its Add Text row: the lasso is gone and its node with it, and the Undo that follows has
    /// no corner to take back. (The Add icon is what takes the Select panel's place, and it puts the
    /// lasso down on the way in like every toolbar icon; this pins that the text tool never meets one.)
    ///
    /// What the artist does next, at every step: tap two corners; tap Add, then Add Text — the text
    /// panel is up and the Select tool's lasso is not on the canvas.
    func testAddTextPutsAnOpenLassoDownAndUndoTakesNoCornerBack() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(paper, dx, dy) }

        app.buttons["toolbar.selectButton"].tap()
        let corners = [at(0.15, 0.12), at(0.45, 0.12)]
        try openALasso(app, canvas, corners: corners)
        attachScreenshot(app, "open-lasso-before-add-text")

        app.buttons["toolbar.addButton"].tap()
        let addText = app.buttons["add.addTextRow"]
        XCTAssertTrue(addText.waitForExistence(timeout: 5), "PREMISE: the Add menu lists Add Text")
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "opening the Add menu put the lasso down")
        addText.tap()
        XCTAssertTrue(app.buttons["textPanel.fontButton"].waitForExistence(timeout: 5), "PREMISE: the text panel is up")
        XCTAssertEqual(readField(app, "lasso:"), "none", "Add Text met no open lasso")
        XCTAssertFalse(try nodeIsDrawn(canvas, at: hostPoint(canvas, corners[0])), "…and its node is not on the canvas")
        attachScreenshot(app, "add-text-no-lasso")

        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "Undo has no corner to take back")
        XCTAssertFalse(try nodeIsDrawn(canvas, at: hostPoint(canvas, corners[0])), "…and draws none")
    }

    /// Select → Tap with Add chosen, and a tap on `point` (screen points): the object under it joins the
    /// selection and opens no editor, so the Select panel's Edit entry is what opens it.
    private func addToTheSelectionByTap(_ app: XCUIApplication, at point: CGPoint) {
        app.buttons["toolbar.selectButton"].tap()
        let tap = app.buttons["selectPanel.mode.tap"]
        XCTAssertTrue(tap.waitForExistence(timeout: 5), "the Select panel's mode picker has a Tap mode")
        tap.tap()
        let picker = app.segmentedControls["selectPanel.tapCompositionPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.buttons["Add"].tap()
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
    }

    /// **Edit Text, opened from the Select panel with a lasso half drawn, puts the lasso down** — the
    /// real way for an editor to meet one: the words are selected (by a tap in Tap), the mode is switched
    /// to Freehand and two corners are placed over the selection that is still up, and the panel's Edit
    /// Text entry takes the dock. The corners must not stay drawn under the text editor, and the Undo
    /// pressed in it must not take one back.
    ///
    /// What the artist does next, at every step: tap the words; switch to Freehand and tap two corners;
    /// tap Edit Text — the text panel and the words' box are up and the lasso is gone.
    func testEditTextFromTheSelectPanelPutsAnOpenLassoDown() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let host = canvas.frame
        let paper = paperRect(in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(paper, dx, dy) }

        let boxTopLeft = writeWords("Hello", app, canvas)
        app.buttons["toolbar.brushButton"].tap()
        XCTAssertTrue(waitForTextState(app, "none"), "PREMISE: the brush puts the words down (text:\(readTextState(app)))")
        waitForTheKeyboardToLeave(app)

        addToTheSelectionByTap(app, at: CGPoint(x: boxTopLeft.x + 0.05 * host.width, y: boxTopLeft.y + 0.02 * host.height))
        let edit = app.buttons["selectPanel.editTextButton"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "PREMISE: the tap selected the words, so Edit Text is offered")
        XCTAssertFalse(app.buttons["textPanel.fontButton"].exists, "PREMISE: Add opened no editor")

        let corners = [at(0.10, 0.12), at(0.30, 0.12)]
        try openALasso(app, canvas, corners: corners)
        XCTAssertTrue(edit.exists, "the selection is still up under the corners, so Edit Text still is offered")
        attachScreenshot(app, "open-lasso-over-a-selection")

        edit.tap()
        XCTAssertTrue(app.buttons["textPanel.fontButton"].waitForExistence(timeout: 5), "Edit Text brought up the text panel")
        XCTAssertTrue(waitForTextState(app, "box", "editing"), "…with the words' box on the canvas (text:\(readTextState(app)))")
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "the open lasso was put down (it holds \(readField(app, "lasso:")))")
        XCTAssertFalse(try nodeIsDrawn(canvas, at: hostPoint(canvas, corners[0])), "…and its node is not on the canvas")
        attachScreenshot(app, "edit-text-no-lasso")

        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "Undo has no corner to take back")
    }

    /// **And Edit Gradient**, whose card the model raises with no panel for the Select one to give way
    /// to: the gradient is tapped into the selection, two corners are placed, Edit Gradient opens the card
    /// — and the lasso is gone. (The node's blue ring cannot be told from a gradient's own colours, so
    /// the host's `lasso:` field is the reading.)
    func testEditGradientFromTheSelectPanelPutsAnOpenLassoDown() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(paper, dx, dy) }

        placeFromTheAddMenu(app, row: "add.linearGradientRow", primedName: "gradient",
                            from: at(0.1, 0.25), to: at(0.9, 0.25))   // above the Select card (host row ~0.47 on a landscape iPad)
        let done = app.buttons["gradientPanel.doneButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "PREMISE: the gradient's card is up")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "PREMISE: …and closed")

        // The app's own (logical) window points: `XCUICoordinate.screenPoint` is the rotated portrait point once the
        // device is landscape, and `addToTheSelectionByTap` taps through `app.coordinate`.
        let centre = logicalAppPoint(in: canvas.frame, normalizedOffset: at(0.5, 0.25))
        addToTheSelectionByTap(app, at: centre)
        let edit = app.buttons["selectPanel.editGradientButton"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "PREMISE: the tap selected the gradient, so Edit Gradient is offered")

        let freehand = app.buttons["selectPanel.mode.lasso"]
        freehand.tap()
        assertBelowTheToolbar(app, canvas, dy: at(0.15, 0.12).dy, "The lasso's corners")
        for (index, corner) in [at(0.15, 0.12), at(0.45, 0.12)].enumerated() {
            canvas.coordinate(withNormalizedOffset: corner).tap()
            XCTAssertTrue(settledField(app, "lasso:", equals: "\(index + 1)"), "corner \(index + 1) joined the open lasso")
        }

        edit.tap()
        XCTAssertTrue(app.sliders["gradientPanel.angleSlider"].waitForExistence(timeout: 5), "Edit Gradient opened the card")
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "the open lasso was put down (it holds \(readField(app, "lasso:")))")
        attachScreenshot(app, "edit-gradient-no-lasso")

        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(settledField(app, "lasso:", equals: "none"), "Undo has no corner to take back")
    }

    /// `readField` until it says `wanted` (or, with `differsFrom`, anything else) — the label is
    /// written on the pass that follows the model.
    private func settledField(_ app: XCUIApplication, _ prefix: String, equals wanted: String? = nil,
                              differsFrom other: String? = nil, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let value = readField(app, prefix)
            if let wanted, value == wanted { return true }
            if let other, value != other, value != "none" { return true }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return false
    }
}
