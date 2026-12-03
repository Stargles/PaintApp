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
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(paper, dx, dy) }

        // 1. Ink on two kinds of layer.
        setBrushSize(app, normalized: 0.12)
        setBrushColor(app, hex: "FF0000")
        let red = at(0.20, 0.20), blue = at(0.20, 0.26)
        drawLine(on: canvas, from: at(0.10, 0.20), to: at(0.30, 0.20))
        XCTAssertTrue(waitUntil(canvas, red, isRed), "PREMISE: the red line is on the vector layer")
        addRasterLayer(app)
        setBrushColor(app, hex: "0000FF")
        drawLine(on: canvas, from: at(0.10, 0.26), to: at(0.30, 0.26))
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
        assertAboveTheDock(app, canvas, dy: at(0.20, 0.50).dy, "The loop, the lines and the landing band")
        assertBelowTheToolbar(app, canvas, dy: at(0.20, 0.12).dy, "The loop's top edge")
        dragOnCanvas(app, from: at(0.04, 0.12), to: at(0.46, 0.32))

        // 3. Move, one drag down, Done.
        app.buttons["toolbar.moveButton"].tap()
        let done = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Move lifted what the loop holds on both layers")
        dragOnCanvas(app, from: red, to: at(0.20, 0.40))
        attachScreenshot(app, "dragged-both-layers")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "the move is put down")
        attachScreenshot(app, "set-down")

        XCTAssertTrue(waitUntil(canvas, red, isWhitish), "the vector layer's red left where it was drawn")
        XCTAssertTrue(waitUntil(canvas, blue, isWhitish), "the raster layer's blue left where it was drawn")
        let redLanded = stride(from: 0.34, through: 0.46, by: 0.01)
            .first { isRed(rgbaPixel(of: canvas, at: at(0.20, $0))) }
        let blueLanded = stride(from: 0.40, through: 0.52, by: 0.01)
            .first { isBlue(rgbaPixel(of: canvas, at: at(0.20, $0))) }
        XCTAssertNotNil(redLanded, "the red (vector) landed lower down")
        XCTAssertNotNil(blueLanded, "the blue (raster) landed lower down, with the red")
        if let redLanded, let blueLanded {
            XCTAssertEqual(blueLanded - redLanded, 0.06, accuracy: 0.03,
                           "the two travelled together: still 0.06 apart")
        }
        attachScreenshot(app, "moved-both-layers")

        // 4. One Undo brings both back.
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(waitUntil(canvas, red, isRed), "one Undo draws the red back where it was")
        XCTAssertTrue(waitUntil(canvas, blue, isBlue), "the same Undo draws the blue back too")
        if let redLanded { XCTAssertFalse(isRed(rgbaPixel(of: canvas, at: at(0.20, redLanded))), "red left its landing") }
        if let blueLanded { XCTAssertFalse(isBlue(rgbaPixel(of: canvas, at: at(0.20, blueLanded))), "blue left its landing") }

        // 5. The owner's view: Redo, then the iPad 9's landscape (1080 × 810).
        let redo = app.buttons["sideToolbar.redoButton"]
        XCTAssertTrue(redo.isEnabled, "Redo is offered after the Undo")
        redo.tap()
        // The redone selection is up again, so the paper outside it is hatched rather than white.
        XCTAssertTrue(waitUntil(canvas, red, { !self.isRed($0) }), "Redo moves the red again")
        XCTAssertTrue(waitUntil(canvas, blue, { !self.isBlue($0) }), "…and the blue with it")
        if let redLanded { XCTAssertTrue(waitUntil(canvas, at(0.20, redLanded), isRed), "red is back at its landing") }
        if let blueLanded { XCTAssertTrue(waitUntil(canvas, at(0.20, blueLanded), isBlue), "blue is back at its landing") }
        attachScreenshot(app, "after-redo")
        XCUIDevice.shared.orientation = .landscapeLeft
        let window = app.windows.firstMatch
        let turned = NSPredicate { _, _ in window.frame.width > window.frame.height }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: turned, object: nil)], timeout: 10),
                       .completed, "the editor turns to landscape")
        Thread.sleep(forTimeInterval: 2)   // let the rotation's relayout settle before the picture
        attachScreenshot(app, "landscape-1080x810-after-redo")
    }
}
