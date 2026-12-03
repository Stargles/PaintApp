import XCTest

/// TODO (15) — the All visible layers switch, driven cold the way the artist reaches it.
final class SelectionLayerScopeUITests: PaintUITestCase {

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        try super.tearDownWithError()
    }

    /// The setup every test here starts from, cold: the owner's iPad 9 held landscape (1080 × 810); red
    /// ink on the vector layer the document is born with, blue ink on a raster layer added over it; the
    /// Select panel on Rectangle with All Layers on; one loop round both lines.
    private struct TwoLayers {
        let app: XCUIApplication
        let canvas: XCUIElement
        let paper: CGRect
        let red: CGVector, blue: CGVector
        func at(_ dx: Double, _ dy: Double) -> CGVector {
            CGVector(dx: paper.minX + paper.width * dx, dy: paper.minY + paper.height * dy)
        }
    }

    private func startWithTwoLayersLooped() throws -> TwoLayers {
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
        return TwoLayers(app: app, canvas: canvas, paper: paper, red: red, blue: blue)
    }

    /// **Stage 2, from a new document**: the two lines looped, Move, one drag. Both layers' ink must be
    /// *drawn* lower down — and one Undo must draw both back.
    func testAllLayersMoveCarriesTheVectorAndTheRasterLayersInkAndOneUndoBringsBoth() throws {
        let setup = try startWithTwoLayersLooped()
        let (app, canvas, red, blue) = (setup.app, setup.canvas, setup.red, setup.blue)
        func at(_ dx: Double, _ dy: Double) -> CGVector { setup.at(dx, dy) }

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

    /// The y (as a fraction of the paper) of the first pixel down a column that `test` accepts.
    private func firstDown(_ setup: TwoLayers, column dx: Double, from: Double, to: Double,
                           _ test: (RGBA?) -> Bool) -> Double? {
        stride(from: from, through: to, by: 0.01)
            .first { test(rgbaPixel(of: setup.canvas, at: setup.at(dx, $0))) }
    }

    /// **Stage 3, Duplicate**: both lines looped, Duplicate, one drag. The copies — one per layer — go
    /// where they are dragged and the originals stay drawn where they were; two Undos take the drag and
    /// then the copies away.
    func testAllLayersDuplicateCopiesBothLayersMovesTheCopiesAndLeavesTheOriginals() throws {
        let setup = try startWithTwoLayersLooped()
        let (app, canvas, red, blue) = (setup.app, setup.canvas, setup.red, setup.blue)
        func at(_ dx: Double, _ dy: Double) -> CGVector { setup.at(dx, dy) }
        let duplicate = app.buttons["selectPanel.duplicateButton"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5), "Duplicate is offered with All Layers on")
        duplicate.tap()
        let done = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "the copies are lifted into a Move box")
        dragOnCanvas(app, from: red, to: at(0.20, 0.30))
        attachScreenshot(app, "duplicate-dragged-both-copies")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "the copies are put down")

        XCTAssertTrue(waitUntil(canvas, red, isRed), "the vector original is still drawn where it was")
        XCTAssertTrue(waitUntil(canvas, blue, isBlue), "the raster original is still drawn where it was")
        let redCopy = firstDown(setup, column: 0.20, from: 0.25, to: 0.36, { self.isRed($0) })
        let blueCopy = firstDown(setup, column: 0.20, from: 0.29, to: 0.41, { self.isBlue($0) })
        XCTAssertNotNil(redCopy, "a red copy was drawn lower down")
        XCTAssertNotNil(blueCopy, "a blue copy was drawn lower down, with the red one")
        if let redCopy, let blueCopy {
            XCTAssertEqual(blueCopy - redCopy, 0.05, accuracy: 0.03, "the two copies travelled together")
        }
        attachScreenshot(app, "landscape-1080x810-duplicate-set-down")

        app.buttons["sideToolbar.undoButton"].tap()   // the drag
        app.buttons["sideToolbar.undoButton"].tap()   // the copies
        XCTAssertTrue(waitUntil(canvas, at(0.20, 0.30), { !self.isRed($0) && !self.isBlue($0) }),
                      "two Undos draw both copies away")
        XCTAssertTrue(waitUntil(canvas, red, isRed), "the originals are untouched")
        XCTAssertTrue(waitUntil(canvas, blue, isBlue), "both of them")
    }

    /// **Stage 3, To New Layer**: both lines looped, To New Layer. One Undo takes both new layers away and
    /// Redo makes them again; then, each line lives on a layer of its own: hide the two source layers and
    /// both lines are still drawn; hide the two new ones and they are gone.
    func testAllLayersToNewLayerGivesEachLineItsOwnLayerAndOneUndoPutsThemBack() throws {
        let setup = try startWithTwoLayersLooped()
        let (app, canvas, red, blue) = (setup.app, setup.canvas, setup.red, setup.blue)
        let toNewLayer = app.buttons["selectPanel.moveToNewLayerButton"]
        XCTAssertTrue(toNewLayer.waitForExistence(timeout: 5), "To New Layer is offered with All Layers on")
        toNewLayer.tap()
        openLayerPanel(app)
        XCTAssertTrue(app.buttons["layerPanel.row.3.visibility"].waitForExistence(timeout: 10),
                      "two new layers: the stack grew from two layers to four")
        XCTAssertFalse(app.buttons["layerPanel.row.4.visibility"].exists, "one new layer per source layer, no more")
        attachScreenshot(app, "landscape-1080x810-to-new-layer-four-layers")

        // One Undo takes both new layers away and gives each line back to its source; Redo makes them again.
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(app.buttons["layerPanel.row.2.visibility"].waitForNonExistence(timeout: 10),
                      "one Undo took both new layers away: two layers again")
        closeLayerRail(app)
        XCTAssertTrue(waitUntil(canvas, red, isRed), "the red is on its source again")
        XCTAssertTrue(waitUntil(canvas, blue, isBlue), "and the blue on its")
        app.buttons["sideToolbar.redoButton"].tap()
        openLayerPanel(app)
        XCTAssertTrue(app.buttons["layerPanel.row.3.visibility"].waitForExistence(timeout: 10), "Redo makes both again")

        // Layers 0 and 2 are the sources (each new layer sits directly above its own).
        for row in [0, 2] { app.buttons["layerPanel.row.\(row).visibility"].tap() }
        closeLayerRail(app)
        XCTAssertTrue(waitUntil(canvas, red, isRed), "with the vector source hidden the red is still drawn: it lives on the new layer")
        XCTAssertTrue(waitUntil(canvas, blue, isBlue), "and so is the blue: the raster source is hidden too")
        attachScreenshot(app, "landscape-1080x810-sources-hidden")
        openLayerPanel(app)
        for row in [0, 2] { app.buttons["layerPanel.row.\(row).visibility"].tap() }
        for row in [1, 3] { app.buttons["layerPanel.row.\(row).visibility"].tap() }
        closeLayerRail(app)
        XCTAssertTrue(waitUntil(canvas, red, { !self.isRed($0) }), "with the new layers hidden the red is gone from its source")
        XCTAssertTrue(waitUntil(canvas, blue, { !self.isBlue($0) }), "and the blue: the sources were emptied")
    }

    /// **Stage 3, Copy**: both lines looped, Copy, Paste from the Actions menu. The pasted picture is
    /// the lines as seen — the red (vector) one above the blue (raster) one, merged into one picture.
    func testAllLayersCopyPastesTheTwoLayersMergedIntoOnePicture() throws {
        let setup = try startWithTwoLayersLooped()
        let (app, canvas) = (setup.app, setup.canvas)
        let copy = app.buttons["selectPanel.copyButton"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "Copy is offered with All Layers on")
        UIPasteboard.general.items = [["public.utf8-plain-text": "clipboard-test-sentinel"]]
        copy.tap()
        Thread.sleep(forTimeInterval: 1.5)   // the merged composite is made off the main thread
        app.buttons["toolbar.actionsButton"].tap()
        let paste = app.buttons["actions.pasteRow"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "Actions exposes Paste")
        paste.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow Paste"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        app.buttons["toolbar.actionsButton"].tap()
        attachScreenshot(app, "landscape-1080x810-copy-pasted")

        // The picture is pasted at the middle of the canvas, below both originals (y 0.10…0.27).
        let col = 0.5
        XCTAssertTrue(waitUntil(canvas, setup.at(col, 0.5), { _ in
            self.firstDown(setup, column: col, from: 0.32, to: 0.95, { self.isRed($0) }) != nil
        }), "the pasted picture holds the vector layer's red")
        let redAt = firstDown(setup, column: col, from: 0.32, to: 0.95, { self.isRed($0) })
        let blueAt = firstDown(setup, column: col, from: 0.32, to: 0.95, { self.isBlue($0) })
        XCTAssertNotNil(redAt, "the pasted picture holds the red")
        XCTAssertNotNil(blueAt, "and the raster layer's blue, merged into the same picture")
        if let redAt, let blueAt { XCTAssertLessThan(redAt, blueAt, "as seen: the red line above the blue one") }
    }
}
