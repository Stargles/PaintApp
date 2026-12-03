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

    /// **Fill with All Layers on fills the active layer only** (owner, Dec 3: *"one fill on the selected
    /// layer, same as before"*). Both lines looped, Fill offered; the raster layer (blue) is active. The
    /// paper in the loop beside the lines turns blue; hide the raster layer and that paper is bare (the
    /// vector layer was not filled); show it and hide the vector layer and the paper is still blue.
    /// One Undo takes the fill away, and Redo brings it back.
    func testAllLayersFillFillsTheActiveLayerOnly() throws {
        let setup = try startWithTwoLayersLooped()
        let (app, canvas) = (setup.app, setup.canvas)
        let spot = setup.at(0.40, 0.15)   // inside the loop, clear of both lines
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: spot)), "PREMISE: bare paper at the spot")
        let fill = app.buttons["selectPanel.fillButton"]
        XCTAssertTrue(fill.waitForExistence(timeout: 5), "Fill is offered with All Layers on")
        fill.tap()
        XCTAssertTrue(waitUntil(canvas, spot, isBlue), "Fill painted the loop in the brush colour")
        attachScreenshot(app, "landscape-1080x810-filled-all-layers-on")

        // One Undo takes the whole fill away (before any layer-visibility step joins the history); Redo brings it back.
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(waitUntil(canvas, spot, isWhitish), "one Undo draws the paper bare again")
        app.buttons["sideToolbar.redoButton"].tap()
        XCTAssertTrue(waitUntil(canvas, spot, isBlue), "Redo paints the fill again")

        // The raster layer (row 1, active) holds the fill; the vector layer (row 0) does not.
        openLayerPanel(app)
        app.buttons["layerPanel.row.1.visibility"].tap()
        closeLayerRail(app)
        XCTAssertTrue(waitUntil(canvas, spot, isWhitish), "with the raster layer hidden the spot is bare: the vector layer was not filled")
        XCTAssertTrue(waitUntil(canvas, setup.red, isRed), "the vector layer's red line is still drawn")
        attachScreenshot(app, "landscape-1080x810-raster-layer-hidden")
        openLayerPanel(app)
        app.buttons["layerPanel.row.1.visibility"].tap()
        app.buttons["layerPanel.row.0.visibility"].tap()
        closeLayerRail(app)
        XCTAssertTrue(waitUntil(canvas, spot, isBlue), "with only the raster layer showing the fill is there")
        attachScreenshot(app, "landscape-1080x810-vector-layer-hidden")
        openLayerPanel(app)
        app.buttons["layerPanel.row.0.visibility"].tap()
        closeLayerRail(app)
    }

    /// **Stage 4, the Edit band across layers**, from a new document in landscape: a red line on the vector
    /// layer the document is born with, a blue line on a second vector layer, All Layers on, one loop
    /// round both. Colour picked green turns **both** lines green; Size dragged up and held widens both
    /// **while the finger is still down** (sampled from another thread) and after lift; one Undo draws
    /// both lines thin again, a second draws the red and the blue back.
    func testAllLayersEditBandRecoloursAndWidensTheInkOnBothVectorLayersLiveAndOneUndoRestoresBoth() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height, "PREMISE: the app is in landscape (\(window))")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(paper, dx, dy) }
        func isGreen(_ pixel: RGBA?) -> Bool {
            guard let pixel else { return false }
            return pixel.g > 150 && pixel.r < 100 && pixel.b < 100
        }

        // 1. Thin ink on two vector layers: red on the first, blue on a second added over it.
        setBrushSize(app, normalized: 0.05)
        setBrushColor(app, hex: "FF0000")
        let redMid = at(0.20, 0.14), blueMid = at(0.20, 0.24)
        drawLine(on: canvas, from: at(0.10, 0.14), to: at(0.30, 0.14))
        XCTAssertTrue(waitUntil(canvas, redMid, isRed), "PREMISE: the red line is on the first vector layer")
        addVectorLayer(app)
        setBrushColor(app, hex: "0000FF")
        drawLine(on: canvas, from: at(0.10, 0.24), to: at(0.30, 0.24))
        XCTAssertTrue(waitUntil(canvas, blueMid, isBlue), "PREMISE: the blue line is on the second vector layer")
        let redAbove = at(0.20, 0.14 - 0.008), blueAbove = at(0.20, 0.24 - 0.008)
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: redAbove)), "PREMISE: paper just above the thin red line")
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: blueAbove)), "PREMISE: paper just above the thin blue line")

        // 2. Select, Rectangle, All Layers on, one loop round both lines, the Edit band unfolded.
        app.buttons["toolbar.selectButton"].tap()
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5), "the Select panel opens")
        rectangle.tap()
        let allLayers = app.buttons["selectPanel.allLayersToggle"]
        XCTAssertTrue(allLayers.waitForExistence(timeout: 5), "the All Layers switch is in the Select panel")
        allLayers.tap()
        XCTAssertTrue(allLayers.isSelected, "the switch turns on")
        dragOnCanvas(app, from: at(0.04, 0.08), to: at(0.46, 0.31))
        openSelectionEditBand(app)
        XCTAssertTrue(app.buttons["selectPanel.applyBrushButton"].waitForExistence(timeout: 5),
                      "the Edit band is offered with All Layers on")
        XCTAssertTrue(app.buttons["selectPanel.fillButton"].exists, "Fill is offered while spanning")
        XCTAssertFalse(app.buttons["selectPanel.editTextButton"].exists, "Edit Text stays hidden while spanning")
        XCTAssertFalse(app.buttons["selectPanel.editGradientButton"].exists, "Edit Gradient stays hidden while spanning")
        let swatch = app.buttons["selectPanel.colourSwatch"]
        XCTAssertTrue(swatch.waitForExistence(timeout: 5) && swatch.isEnabled, "the Colour swatch is live")
        XCTAssertTrue((swatch.value as? String ?? "").hasSuffix("mixed"),
                      "red on one layer and blue on the other read Mixed: \(swatch.value ?? "nil")")
        attachScreenshot(app, "landscape-1080x810-1-both-lines-looped-edit-band")

        // 3. Colour: pick green. What the artist does next: tap the swatch, type a colour, tap away.
        swatch.tap()
        let hexField = app.textFields["colorPanel.hexField"]
        XCTAssertTrue(hexField.waitForExistence(timeout: 5), "the swatch opens the colour picker")
        setHexField(app, hexField, to: "00FF00")
        tapAway(app)
        XCTAssertTrue(hexField.waitForNonExistence(timeout: 5), "tapping outside closes the picker")
        XCTAssertTrue(waitUntil(canvas, redMid, isGreen), "the first layer's red line is drawn green")
        XCTAssertTrue(waitUntil(canvas, blueMid, isGreen), "the second layer's blue line is drawn green")
        attachScreenshot(app, "landscape-1080x810-2-both-lines-green")

        // 4. Size: drag up and hold, sampling the screen while the finger is down.
        let slider = app.sliders["selectPanel.sizeSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5) && slider.isEnabled, "the Size slider is live")
        let readout = slider.value as? String ?? ""
        let sizeBefore = Double(readout.replacingOccurrences(of: " pt", with: "").replacingOccurrences(of: "Mixed · ", with: "")) ?? 0
        XCTAssertTrue(sizeBefore > 0 && sizeBefore < 25, "PREMISE: the lines are thin (\(readout))")
        let fraction = max(0, min(1, (sizeBefore - 1) / 49))
        let track = slider.frame
        let thumbX = track.minX + 14 + CGFloat(fraction) * (track.width - 28)
        let thumb = slider.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: thumbX - track.minX, dy: track.height / 2))
        let target = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        let frame = canvas.frame
        func screenPoint(_ v: CGVector) -> CGPoint {
            CGPoint(x: frame.minX + frame.width * v.dx, y: frame.minY + frame.height * v.dy)
        }
        let sampler = MidGestureSampler(points: [screenPoint(redAbove), screenPoint(blueAbove)])
        sampler.start()
        thumb.press(forDuration: 0.4, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 5.0)
        let returned = CFAbsoluteTimeGetCurrent()
        let taken = sampler.stop()
        let samples = taken.filter { $0.finished < returned - 2.0 }.map(\.pixels)
        XCTAssertNotEqual(slider.value as? String ?? "", readout, "the drag moved the slider")
        XCTAssertTrue(samples.count > 0, "the screen was sampled while the finger was down")
        XCTAssertTrue(samples.contains { isGreen($0[0]) && isGreen($0[1]) },
                      "while the finger was still down both lines had widened on screen (\(samples.count) samples)")
        attachScreenshot(app, "landscape-1080x810-3-both-lines-fat")
        XCTAssertTrue(waitUntil(canvas, redAbove, isGreen), "after lift the first layer's line is wider")
        XCTAssertTrue(waitUntil(canvas, blueAbove, isGreen), "after lift the second layer's line is wider")

        // 5. One Undo draws both lines thin again (still green); a second brings back red and blue.
        let undo = app.buttons["sideToolbar.undoButton"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(waitUntil(canvas, redAbove, isWhitish), "one Undo drew the first layer's line thin again")
        XCTAssertTrue(waitUntil(canvas, blueAbove, isWhitish), "the same Undo drew the second layer's line thin too")
        XCTAssertTrue(isGreen(rgbaPixel(of: canvas, at: redMid)) && isGreen(rgbaPixel(of: canvas, at: blueMid)),
                      "the colour is its own step: both lines are still green")
        undo.tap()
        XCTAssertTrue(waitUntil(canvas, redMid, isRed), "a second Undo draws the red line back")
        XCTAssertTrue(waitUntil(canvas, blueMid, isBlue), "and the blue line with it")
        attachScreenshot(app, "landscape-1080x810-4-undone")
    }
}
