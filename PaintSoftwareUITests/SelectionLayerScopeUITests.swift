import XCTest

/// TODO (15) — the All visible layers switch, driven cold the way the artist reaches it.
final class SelectionLayerScopeUITests: PaintUITestCase {

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        try super.tearDownWithError()
    }

    /// **Stage 2, from a new document**: red ink on the vector layer the document is born with, blue
    /// ink on a raster layer added over it, the switch turned on, one Rectangle loop round both, Move,
    /// one drag. Both layers' ink must be *drawn* lower down — and one Undo must draw both back.
    func testAllLayersMoveCarriesTheVectorAndTheRasterLayersInkAndOneUndoBringsBothBack() throws {
        // The owner's iPad 9, held landscape: 1080 × 810.
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height, "PREMISE: the app is in landscape (\(window))")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(paper, dx, dy) }

        // 1. Ink on two kinds of layer.
        setBrushSize(app, normalized: 0.12)
        setBrushColor(app, hex: "FF0000")
        let red = at(0.20, 0.16), blue = at(0.20, 0.21)
        drawLine(on: canvas, from: at(0.10, 0.16), to: at(0.30, 0.16))
        XCTAssertTrue(waitUntil(canvas, red, isRed), "PREMISE: the red line is on the vector layer")
        addRasterLayer(app)
        setBrushColor(app, hex: "0000FF")
        drawLine(on: canvas, from: at(0.10, 0.21), to: at(0.30, 0.21))
        XCTAssertTrue(waitUntil(canvas, blue, isBlue), "PREMISE: the blue line is on the raster layer")

        // 2. Select, Rectangle, All Layers on, one loop round both lines.
        app.buttons["toolbar.selectButton"].tap()
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5), "the Select panel opens")
        rectangle.tap()
        let allLayers = app.buttons["selectPanel.allLayersToggle"]
        XCTAssertTrue(allLayers.waitForExistence(timeout: 5), "the All Layers switch is in the Select panel")
        XCTAssertFalse(allLayers.isSelected, "a new document starts on This layer")
        allLayers.tap()
        XCTAssertTrue(allLayers.isSelected, "the switch turns on")
        assertAboveTheDock(app, canvas, dy: at(0.20, 0.42).dy, "The loop, the lines and the landing band")
        assertBelowTheToolbar(app, canvas, dy: at(0.20, 0.10).dy, "The loop's top edge")
        dragOnCanvas(app, from: at(0.04, 0.10), to: at(0.46, 0.27))

        // 3. Move, one drag down, Done.
        app.buttons["toolbar.moveButton"].tap()
        let done = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Move lifted what the loop holds on both layers")
        dragOnCanvas(app, from: red, to: at(0.20, 0.30))
        attachScreenshot(app, "dragged-both-layers")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "the move is put down")
        attachScreenshot(app, "set-down")

        XCTAssertTrue(waitUntil(canvas, red, isWhitish), "the vector layer's red left where it was drawn")
        XCTAssertTrue(waitUntil(canvas, blue, isWhitish), "the raster layer's blue left where it was drawn")
        let redLanded = stride(from: 0.25, through: 0.36, by: 0.01)
            .first { isRed(rgbaPixel(of: canvas, at: at(0.20, $0))) }
        let blueLanded = stride(from: 0.29, through: 0.41, by: 0.01)
            .first { isBlue(rgbaPixel(of: canvas, at: at(0.20, $0))) }
        XCTAssertNotNil(redLanded, "the red (vector) landed lower down")
        XCTAssertNotNil(blueLanded, "the blue (raster) landed lower down, with the red")
        if let redLanded, let blueLanded {
            XCTAssertEqual(blueLanded - redLanded, 0.05, accuracy: 0.03,
                           "the two travelled together: still 0.05 apart")
        }
        attachScreenshot(app, "moved-both-layers")

        // 4. One Undo brings both back.
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(waitUntil(canvas, red, isRed), "one Undo draws the red back where it was")
        XCTAssertTrue(waitUntil(canvas, blue, isBlue), "the same Undo draws the blue back too")
        if let redLanded { XCTAssertFalse(isRed(rgbaPixel(of: canvas, at: at(0.20, redLanded))), "red left its landing") }
        if let blueLanded { XCTAssertFalse(isBlue(rgbaPixel(of: canvas, at: at(0.20, blueLanded))), "blue left its landing") }

        // 5. Redo moves both again.
        let redo = app.buttons["sideToolbar.redoButton"]
        XCTAssertTrue(redo.isEnabled, "Redo is offered after the Undo")
        redo.tap()
        // The redone selection is up again, so the paper outside it is hatched rather than white.
        XCTAssertTrue(waitUntil(canvas, red, { !self.isRed($0) }), "Redo moves the red again")
        XCTAssertTrue(waitUntil(canvas, blue, { !self.isBlue($0) }), "…and the blue with it")
        if let redLanded { XCTAssertTrue(waitUntil(canvas, at(0.20, redLanded), isRed), "red is back at its landing") }
        if let blueLanded { XCTAssertTrue(waitUntil(canvas, at(0.20, blueLanded), isBlue), "blue is back at its landing") }
        attachScreenshot(app, "landscape-1080x810-after-redo")
    }
}
