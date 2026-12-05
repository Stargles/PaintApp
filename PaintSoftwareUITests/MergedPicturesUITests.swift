import XCTest

/// **Two merged pictures, always** (SCHEDULER_DESIGN.md §6 S5), from a cold start on the artist's path:
/// an eight-layer scene, entered, drawn on layer 2 and then layer 7, an Undo, and a Move — every step
/// asserted at the pixels on screen, and the layer pictures the canvas holds read at rest after each.
///
/// The fixture is `-uiTestSeedPlainAnimation`'s shape at 8×1: one black stroke per layer across the paper
/// (x 0.15–0.85) at its own row. New ink goes outside that span so each probe names one stroke.
final class MergedPicturesUITests: PaintUITestCase {

    private static let layers = 8
    private static let canvasSize = CGSize(width: 2048, height: 2048)
    private static let rowStep = 0.6 / Double(layers - 1)
    private static func row(_ layer: Int) -> Double { 0.2 + rowStep * Double(layer) }

    func testEightLayersEnterDrawOnTwoLayersUndoAndMoveAllDrawnByTheMergedPictures() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedPlainAnimation",
                                "-uiTestSeedAnimationShape", "\(Self.layers)x1"]
        XCTAssertTrue(launchIntoEditor(app, size: Self.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 2048² document in landscape, the owner's orientation")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        // In landscape the paper runs on under the timeline, and the lower rows with it: a probe there
        // reads the timeline's black as ink and a drag there scrubs the timeline. Collapsed, every row
        // is on the paper the artist sees.
        let collapse = app.buttons["timeline.collapseButton"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 5), "setup: the timeline's collapse chevron")
        collapse.tap()
        XCTAssertTrue(collapse.waitForNonExistence(timeout: 5), "setup: the timeline collapses to its bar")
        let paper = paperRect(in: canvas, canvasSize: Self.canvasSize)
        XCTAssertLessThan(canvas.frame.minY + canvas.frame.height * (paper.minY + paper.height * Self.row(Self.layers - 1)),
                          app.otherElements["timeline.panel"].frame.minY - 20,
                          "setup: the lowest layer's stroke is above the timeline")
        func at(_ x: Double, _ y: Double) -> CGVector { onHost(paper, x, y) }

        // Enter: every layer's stroke is drawn, by the bake, with three layer pictures held at most.
        waitForSandwichState(app, "rest", timeout: 60, "the scene's bake reaches the screen")
        for layer in 0..<Self.layers {
            XCTAssertTrue(waitUntil(canvas, at(0.5, Self.row(layer)), isInk, timeout: 20),
                          "layer \(layer + 1)'s stroke is drawn on entry")
        }
        assertThreeLayerPicturesAtMost(app, "on entry")
        attachScreenshot(XCUIScreen.main, "s5-01-entered")

        // Draw on layer 2, then layer 7: each lands where the pen went and stays once it lifts.
        selectLayer(app, 1)
        let onTwo = at(0.92, Self.row(1))
        drawLine(on: canvas, from: at(0.92, Self.row(1) - 0.05), to: at(0.92, Self.row(1) + 0.05))
        XCTAssertTrue(waitUntil(canvas, onTwo, isInk, timeout: 20), "the stroke on layer 2 is drawn")
        selectLayer(app, 6)
        let onSeven = at(0.95, Self.row(6))
        drawLine(on: canvas, from: at(0.95, Self.row(6) - 0.05), to: at(0.95, Self.row(6) + 0.05))
        XCTAssertTrue(waitUntil(canvas, onSeven, isInk, timeout: 20), "the stroke on layer 7 is drawn")
        XCTAssertTrue(waitUntil(canvas, onTwo, isInk, timeout: 5),
                      "layer 2's stroke is still drawn with layer 7 active — it is in the merged picture below")
        waitForSandwichState(app, "rest", timeout: 30, "the two strokes' bake lands")
        for layer in 0..<Self.layers {
            XCTAssertTrue(waitUntil(canvas, at(0.5, Self.row(layer)), isInk, timeout: 10),
                          "layer \(layer + 1)'s stroke is still drawn after the two strokes")
        }
        assertThreeLayerPicturesAtMost(app, "after drawing on layers 2 and 7")
        attachScreenshot(XCUIScreen.main, "s5-02-drawn-on-2-and-7")

        // Undo takes layer 7's stroke back and leaves layer 2's.
        let undo = app.buttons["sideToolbar.undoButton"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(waitUntil(canvas, onSeven, { !self.isInk($0) }, timeout: 20), "Undo took layer 7's stroke off the screen")
        XCTAssertTrue(waitUntil(canvas, onTwo, isInk, timeout: 5), "…and left layer 2's")
        waitForSandwichState(app, "rest", timeout: 30, "the Undo's bake lands")
        assertThreeLayerPicturesAtMost(app, "after Undo")
        attachScreenshot(XCUIScreen.main, "s5-03-undone")

        // Move layer 7's stroke down half a row: it is drawn where it was put, and not where it was.
        app.buttons["toolbar.moveButton"].tap()
        let done = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Move lifts layer 7")
        let shift = Self.rowStep / 2
        dragOnCanvas(app, from: at(0.5, Self.row(6)), to: at(0.5, Self.row(6) + shift))
        XCTAssertTrue(waitUntil(canvas, at(0.5, Self.row(6) + shift), isInk, timeout: 20),
                      "the Move box carries layer 7's stroke to where the finger left it")
        attachScreenshot(XCUIScreen.main, "s5-04-moving")
        done.tap()
        XCTAssertTrue(waitUntil(canvas, at(0.5, Self.row(6) + shift), isInk, timeout: 20),
                      "set down, the stroke is drawn where it was put")
        XCTAssertTrue(waitUntil(canvas, at(0.5, Self.row(6)), { !self.isInk($0) }, timeout: 20),
                      "…and no longer where it was")
        XCTAssertTrue(waitUntil(canvas, at(0.5, Self.row(5)), isInk, timeout: 5)
                      && waitUntil(canvas, at(0.5, Self.row(7)), isInk, timeout: 5),
                      "its neighbours above and below are still drawn")
        waitForSandwichState(app, "rest", timeout: 30, "the Move's bake lands")
        assertThreeLayerPicturesAtMost(app, "after the Move")
        attachScreenshot(XCUIScreen.main, "s5-05-moved")
    }

    private func selectLayer(_ app: XCUIApplication, _ index: Int) {
        openLayerPanel(app)
        let row = app.staticTexts["layerPanel.row.\(index)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "layer \(index + 1)'s row")
        row.tap()
        closeLayerRail(app)
    }

    /// `layers:` on `canvas.host` — the canvas-sized layer pictures held — read once the canvas is at rest.
    private func assertThreeLayerPicturesAtMost(_ app: XCUIApplication, _ when: String,
                                                file: StaticString = #filePath, line: UInt = #line) {
        let field = readField(app, "layers:")
        let count = Int(field.split(separator: ",").first ?? "") ?? Int.max
        XCTAssertLessThanOrEqual(count, 3, "\(when) the canvas holds \(field) layer pictures (pictures,cached,halves)",
                                 file: file, line: line)
    }
}
