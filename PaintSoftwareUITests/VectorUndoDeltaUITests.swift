import XCTest

/// **The artist's own route through a vector layer's history, undone and redone end to end** — TODO 16.
/// An undo step holds what its edit changed (`VectorElementsDelta`), so a press *rebuilds* the cel's list;
/// the logic tests compare the lists, and this asserts what is **drawn**: from a new document in the
/// owner's landscape, draw lines, erase one with To Cross, lasso the end of another and Move it (which
/// splits the stroke in two), then undo every step and redo every step, reading the canvas at each end.
///
/// What the artist does next, at every step: draw four lines; pick the eraser's To Cross and sweep one
/// line; tap Select, Rectangle, drag a loop over the end of the long line; tap Move and drag the box; tap
/// Done; then press Undo until the drawing is gone and Redo until it is back.
final class VectorUndoDeltaUITests: PaintUITestCase {

    /// Undo steps on the stack, which the census adds to `canvas.host`'s label (`undo:<bytes>,<steps>`).
    private func undoSteps(_ app: XCUIApplication) -> Int {
        Int(readField(app, "undo:").split(separator: ",").last ?? "") ?? -1
    }

    func testDrawEraseToCrossAndMoveALassoSplitThenUndoAllAndRedoAllDrawTheSameInk() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestContentsCensus")
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let window = app.windows.firstMatch.frame.size
        XCTAssertGreaterThan(window.width, window.height, "The artist's route is landscape")
        let collapse = app.buttons["timeline.collapseButton"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 5), "PREMISE: the expanded timeline can be collapsed")
        collapse.tap()
        XCTAssertTrue(collapse.waitForNonExistence(timeout: 5), "PREMISE: the timeline finished collapsing")
        addVectorLayer(app)

        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ x: Double, _ y: Double) -> CGVector { onHost(paper, x, y) }
        let baseline = undoSteps(app)
        XCTAssertGreaterThanOrEqual(baseline, 1, "setup: the census reports the stack (the layer is a step)")

        // 1. Four lines: three upright and one long one across the bottom.
        setBrushSize(app, normalized: 0.12)
        for x in [0.3, 0.5, 0.7] { drawLine(on: canvas, from: at(x, 0.2), to: at(x, 0.5)) }
        drawLine(on: canvas, from: at(0.2, 0.7), to: at(0.8, 0.7))
        XCTAssertEqual(vectorMarkerViaPanel(app, layerIndex: 1)?.strokes, 4, "Setup: four lines")
        XCTAssertEqual(undoSteps(app), baseline + 4, "a step for each line")
        let drawn: [(String, CGVector)] = [("first upright", at(0.3, 0.35)), ("second upright", at(0.5, 0.35)),
                                           ("third upright", at(0.7, 0.35)), ("long line, left", at(0.3, 0.7)),
                                           ("long line, right end", at(0.74, 0.7))]
        for (name, point) in drawn { XCTAssertTrue(waitUntil(canvas, point, isInk), "PREMISE: the \(name) is drawn") }

        // 2. To Cross sweeps the first upright away.
        selectVectorEraserMode(app, "To Cross")
        setBrushSize(app, tool: "eraser", normalized: 0.2)
        closeEraserPanel(app)
        dragOnCanvas(app, from: at(0.2, 0.35), to: at(0.38, 0.35))
        XCTAssertTrue(waitUntilBlank(canvas, dx: at(0.3, 0.35).dx, dy: at(0.3, 0.35).dy, timeout: 10),
                      "To Cross took the first upright")
        XCTAssertEqual(vectorMarkerViaPanel(app, layerIndex: 1)?.strokes, 3, "three lines are left")
        XCTAssertEqual(undoSteps(app), baseline + 5, "one step for the sweep")

        // 3. A loop over the right end of the long line, then Move: the line is cut at the loop's edge
        //    and the inside piece travels.
        app.buttons["toolbar.selectButton"].tap()
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5))
        rectangle.tap()
        dragOnCanvas(app, from: at(0.6, 0.6), to: at(0.92, 0.8))
        app.buttons["toolbar.moveButton"].tap()
        let done = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Move lifts the lassoed end of the long line")
        let box = try XCTUnwrap(settledMoveBox(app), "the Move box is up")
        dragAcross(canvas, from: CGVector(dx: box.midX, dy: box.midY), paperDX: 0.1, paper: paper)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertEqual(vectorMarkerViaPanel(app, layerIndex: 1)?.strokes, 4,
                       "the long line is two strokes now: the Move split it")
        let moved = undoSteps(app)
        XCTAssertGreaterThan(moved, baseline + 5, "the Move recorded a step")
        let vacated = at(0.665, 0.7), arrived = at(0.88, 0.7)
        XCTAssertTrue(waitUntilBlank(canvas, dx: vacated.dx, dy: vacated.dy, timeout: 10), "the piece left its place")
        XCTAssertTrue(waitUntil(canvas, arrived, isInk), "…and is drawn where it was put")
        XCTAssertTrue(isInk(rgbaPixel(of: canvas, at: at(0.3, 0.7))), "the other half of the line stayed")
        attachScreenshot(XCUIScreen.main, "undo-delta-before-undo")

        // 4. Undo every step the artist made on this layer.
        let undo = app.buttons["sideToolbar.undoButton"]
        var presses = 0
        while undoSteps(app) > baseline, presses < 20 { undo.tap(); presses += 1 }
        XCTAssertEqual(undoSteps(app), baseline, "every step is undone")
        XCTAssertEqual(vectorMarkerViaPanel(app, layerIndex: 1)?.strokes, 0, "no line is left on the layer")
        for (name, point) in drawn {
            XCTAssertTrue(waitUntil(canvas, point, isWhitish), "undo all: the \(name) is gone")
        }
        XCTAssertTrue(waitUntilBlank(canvas, dx: arrived.dx, dy: arrived.dy, timeout: 10), "undo all: the moved piece is gone")
        attachScreenshot(XCUIScreen.main, "undo-delta-after-undo-all")

        // 5. Redo every step: the drawing is what it was.
        let redo = app.buttons["sideToolbar.redoButton"]
        presses = 0
        while undoSteps(app) < moved, presses < 20 { redo.tap(); presses += 1 }
        XCTAssertEqual(undoSteps(app), moved, "every step is redone")
        XCTAssertEqual(vectorMarkerViaPanel(app, layerIndex: 1)?.strokes, 4, "redo all: four strokes, the long line in two")
        XCTAssertTrue(waitUntilBlank(canvas, dx: at(0.3, 0.35).dx, dy: at(0.3, 0.35).dy, timeout: 10),
                      "redo all: the swept upright is gone")
        XCTAssertTrue(waitUntil(canvas, at(0.5, 0.35), isInk), "redo all: the second upright is back")
        XCTAssertTrue(waitUntil(canvas, at(0.7, 0.35), isInk), "redo all: the third upright is back")
        XCTAssertTrue(waitUntil(canvas, at(0.3, 0.7), isInk), "redo all: the left half of the long line is back")
        XCTAssertTrue(waitUntilBlank(canvas, dx: vacated.dx, dy: vacated.dy, timeout: 10), "redo all: the piece is not where it was")
        XCTAssertTrue(waitUntil(canvas, arrived, isInk), "redo all: the piece is where it was put")
        attachScreenshot(XCUIScreen.main, "undo-delta-after-redo-all")
    }
}

extension VectorUndoDeltaUITests {
    /// Both drawings must come through the gallery reader before editing. Drawing
    /// B is the independent control when a cut on A is undone from another frame.
    func testColdReopenScrubEraseAndRestoreSavedInk() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-resetGallery")
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let middle = CGVector(dx: 0.5, dy: 0.5)
        setBrushSize(app, normalized: 0.15)
        app.buttons["toolbar.brushButton"].tap()
        XCTAssertTrue(app.scrollViews["brushPanel.groupList"].waitForNonExistence(timeout: 5))
        drawLine(on: canvas, from: CGVector(dx: 0.3, dy: 0.5), to: CGVector(dx: 0.7, dy: 0.5))
        XCTAssertTrue(waitUntil(canvas, middle, isInk), "The first drawing has a line")
        splitDrawing(app, atFrame: 6)
        XCTAssertTrue(waitForTile(app, layerIndex: 0, celIndex: 1))
        saveEditorAndReturnToGallery(app)
        app.terminate()
        app.launchArguments.removeAll { $0 == "-resetGallery" }
        app.launch()
        rotateDevice(app, to: .landscapeLeft)
        let project = app.staticTexts.matching(NSPredicate(format: "label == %@", "Untitled")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        project.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        let onion = app.buttons["timeline.onionSkinToggle"]
        if onion.value as? String == "on" { onion.tap() }
        func showDrawing(_ index: Int) {
            let block = app.otherElements["timeline.cel.0.\(index)"]
            XCTAssertTrue(block.waitForExistence(timeout: 5))
            block.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
            let frames = index == 0 ? (1...6) : (7...12)
            XCTAssertTrue(frames.contains(readFrameLabel(app)?.current ?? -1))
        }
        showDrawing(0)
        XCTAssertTrue(waitUntil(canvas, middle, isInk), "Saved ink is visible on A")
        selectVectorEraserMode(app, "To Cross")
        dragOnCanvas(app, from: CGVector(dx: 0.5, dy: 0.4), to: CGVector(dx: 0.5, dy: 0.6))
        XCTAssertTrue(waitUntilBlank(canvas, dx: 0.5, dy: 0.5, timeout: 10), "Erase removed A's line")
        showDrawing(1)
        XCTAssertTrue(waitUntil(canvas, middle, isInk), "B kept its original ink")
        app.buttons["sideToolbar.undoButton"].tap()
        showDrawing(0)
        XCTAssertTrue(waitUntil(canvas, middle, isInk), "Undo brought back the reopened line on A")
        attachScreenshot(XCUIScreen.main, "saved-ink-after-off-frame-undo")
    }
}
