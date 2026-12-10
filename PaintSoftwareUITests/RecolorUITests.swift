import XCTest

/// TODO (60)'s recolour, driven from a fresh document the way an artist reaches it — CLAUDE.md's
/// "drive it" rule, and the one test in this feature that asserts what is **drawn** rather than what
/// is stored.
///
/// `RecolorEffectLogicTests` owns the kernel's four rulings in bytes and the eyedropper's model half.
/// What only this can say is that the feature is *reachable* with no prior state (a value layer, a
/// menu entry, an Add button, an eyedropper beside each swatch), that a pick lands with the panel
/// still up, and that the compositor actually repaints the canvas — the composite is on the sandwich
/// view, and a green fast tier says nothing about it.
final class RecolorUITests: PaintUITestCase {

    private func channels(_ hex: String?) -> (r: Int, g: Int, b: Int)? {
        guard let hex, hex.count >= 6,
              let r = Int(hex.prefix(2), radix: 16),
              let g = Int(hex.dropFirst(2).prefix(2), radix: 16),
              let b = Int(hex.dropFirst(4).prefix(2), radix: 16) else { return nil }
        return (r, g, b)
    }

    /// Paints one line across the upper canvas in `hex`, through the colour panel's hex field, and
    /// waits for the panel to be gone before touching the canvas (the panel is a dropdown over the
    /// right of the canvas, and the stroke runs straight under it — see
    /// `EraserAndPersistenceUITests.testTheSidebarEyedropperPicksTheColourUnderTheTapAndRevertsTheTool`).
    private func paintLine(_ app: XCUIApplication, hex: String, at dy: Double) {
        setBrushColor(app, hex: hex)

        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "The canvas host")
        drawLine(on: canvas, from: CGVector(dx: 0.3, dy: dy), to: CGVector(dx: 0.7, dy: dy))
    }

    /// **The whole feature, cold, from an empty document**, in the order the artist meets it:
    ///
    /// 1. Draw a red line and a green line.
    /// 2. Add a value layer, open its options, pick **Recolour** from the mode menu — it is in the
    ///    catalogue — and open Effect Settings. The bar says to add a colour.
    /// 3. Add Colour. A pair appears, grey → grey, with an eyedropper beside each swatch.
    /// 4. Tap the from-eyedropper, tap the red line. The from swatch reads red **and the panel is
    ///    still up** — the pick did not cost a trip back into the layer options.
    /// 5. Tap the to-eyedropper, tap the green line. The to swatch reads green.
    /// 6. **The red line on the canvas is now green** — the compositor applied it — the green line
    ///    is still green, and the paper is still white.
    /// 7. Add a second pair and tap its from-eyedropper on the red line, which now *looks* green:
    ///    the swatch reads **red**, because the from end samples under the effect.
    ///
    /// Every step's "what does the artist do next" is answered by something on screen, which is the
    /// bar this test is held to.
    func testAnArtistCanRecolourARedLineGreenFromAFreshDocument() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        // 1.
        // Both above the Recolour card, whose top is ~0.35 of the host on a landscape iPad (and below the toolbar, ~0.075).
        let onRed = CGVector(dx: 0.5, dy: 0.15), onGreen = CGVector(dx: 0.5, dy: 0.26)
        paintLine(app, hex: "FF0000", at: onRed.dy)
        paintLine(app, hex: "00FF00", at: onGreen.dy)
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertNotNil(waitForPixel(canvas, at: onRed) { $0.r > 200 && $0.g < 80 },
                        "PREMISE: the red line is on the canvas, got \(probe(canvas, at: onRed))")
        XCTAssertNotNil(waitForPixel(canvas, at: onGreen) { $0.g > 200 && $0.r < 80 },
                        "PREMISE: the green line is on the canvas, got \(probe(canvas, at: onGreen))")

        // 2.
        openLayerPanel(app)
        addValueLayerFromAddMenu(app)
        let row = app.staticTexts["layerPanel.row.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The add menu created a second layer")
        row.tap()
        let modeButton = app.buttons["layerOptions.blendModeButton"]
        XCTAssertTrue(modeButton.waitForExistence(timeout: 5), "A value layer's Blend Mode row chooses its mode")
        modeButton.tap()
        // Recolour is far down the catalogue; the tap scrolls the menu to it.
        let recolourItem = app.buttons["layerOptions.blendMode.recolour"]
        XCTAssertTrue(recolourItem.waitForExistence(timeout: 5),
                      "Recolour is in the effect catalogue, so it is in the mode menu")
        recolourItem.tap()

        let title = app.staticTexts["layerOptions.subMenuTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The effect bar is up the moment the grade is picked, with no extra tap")
        closeLayerRail(app)
        XCTAssertEqual(title.label, "Recolour")

        // 3.
        let addColour = app.buttons["effectSettings.recolorAddEntry"]
        XCTAssertTrue(addColour.waitForExistence(timeout: 5), "An empty list offers Add Colour — the artist's next step")
        addColour.tap()
        let fromSwatch = app.buttons["effectSettings.recolorEntry.0.from"]
        let toSwatch = app.buttons["effectSettings.recolorEntry.0.to"]
        XCTAssertTrue(fromSwatch.waitForExistence(timeout: 5), "Add Colour puts a pair on the list")
        XCTAssertTrue(toSwatch.exists)
        XCTAssertEqual(fromSwatch.value as? String, "808080", "A new pair starts grey…")
        XCTAssertEqual(toSwatch.value as? String, "808080", "…at both ends")
        XCTAssertTrue(app.sliders["effectSettings.recolorEntry.0.tolerance"].exists, "…with its tolerance")
        XCTAssertTrue(app.sliders["effectSettings.recolorEntry.0.softness"].exists, "…and softness")
        XCTAssertTrue(app.switches["effectSettings.preserveShading"].exists
                      || app.otherElements["effectSettings.preserveShading"].exists,
                      "…and the Preserve Shading toggle")

        // 4.
        let fromEyedropper = app.buttons["effectSettings.recolorEntry.0.fromEyedropper"]
        XCTAssertTrue(fromEyedropper.exists, "Each swatch has an eyedropper beside it")
        fromEyedropper.tap()
        XCTAssertTrue(fromEyedropper.isSelected, "The armed eyedropper is highlighted so the artist knows which swatch the tap is for")
        canvas.coordinate(withNormalizedOffset: onRed).tap()

        expectation(for: NSPredicate(format: "value != %@", "808080"), evaluatedWith: fromSwatch)
        waitForExpectations(timeout: 10)
        guard let from = channels(fromSwatch.value as? String) else {
            return XCTFail("Expected a hex on the from swatch, got \(String(describing: fromSwatch.value))")
        }
        XCTAssertGreaterThan(from.r, 200, "The from swatch took the red line's colour, got \(from)")
        XCTAssertLessThan(from.g, 80, "…got \(from)")
        XCTAssertTrue(title.exists, """
            The canvas tap closed the effect bar. A pick made *for* the recolour panel must return \
            to it — `DrawingView`'s `interactionBegan` exception for `picksIntoAnOpenPanel` — or \
            assigning four pairs costs four trips back into the layer options.
            """)
        XCTAssertEqual(title.label, "Recolour")
        XCTAssertFalse(fromEyedropper.isSelected, "The pick is done; the eyedropper hands back")
        XCTAssertTrue(app.buttons["toolbar.brushButton"].isSelected,
                      "…to the brush, which was the tool before the eyedropper was armed")

        // 5.
        let toEyedropper = app.buttons["effectSettings.recolorEntry.0.toEyedropper"]
        toEyedropper.tap()
        XCTAssertTrue(toEyedropper.isSelected)
        canvas.coordinate(withNormalizedOffset: onGreen).tap()
        expectation(for: NSPredicate(format: "value != %@", "808080"), evaluatedWith: toSwatch)
        waitForExpectations(timeout: 10)
        guard let to = channels(toSwatch.value as? String) else {
            return XCTFail("Expected a hex on the to swatch, got \(String(describing: toSwatch.value))")
        }
        XCTAssertGreaterThan(to.g, 200, "The to swatch took the green line's colour, got \(to)")
        XCTAssertLessThan(to.r, 80, "…got \(to)")
        XCTAssertTrue(title.exists, "…and the bar is still up after the second pick")

        // 6.
        XCTAssertNotNil(waitForPixel(canvas, at: onRed) { $0.g > 150 && $0.r < 100 }, """
            The red line did not turn green on the canvas: \(probe(canvas, at: onRed)). The model may hold \
            the pair while the compositor never applied it — this is the assertion on what is drawn.
            """)
        XCTAssertNotNil(waitForPixel(canvas, at: onGreen) { $0.g > 200 && $0.r < 80 },
                        "The green line is still green: nothing else matched red, got \(probe(canvas, at: onGreen))")
        let paper = rgbaPixel(of: canvas, dx: 0.15, dy: onRed.dy)
        XCTAssertTrue(isWhitish(paper), "The paper is still white: white is nowhere near red in Oklab, got \(String(describing: paper))")

        addColour.tap()
        let secondFrom = app.buttons["effectSettings.recolorEntry.1.from"]
        XCTAssertTrue(secondFrom.waitForExistence(timeout: 5), "A second pair")
        app.buttons["effectSettings.recolorEntry.1.fromEyedropper"].tap()
        canvas.coordinate(withNormalizedOffset: onRed).tap()
        expectation(for: NSPredicate(format: "value != %@", "808080"), evaluatedWith: secondFrom)
        waitForExpectations(timeout: 10)
        guard let under = channels(secondFrom.value as? String) else {
            return XCTFail("Expected a hex on the second from swatch, got \(String(describing: secondFrom.value))")
        }
        XCTAssertGreaterThan(under.r, 200, """
            The second pair's from swatch read \(under) off the *screen*, where the first pair has \
            already painted the red line green. The from end must sample what is under the effect \
            — the layer's own red — or the mapping names a colour the artist's own list has already \
            replaced, and does nothing.
            """)
        XCTAssertLessThan(under.g, 80, "…got \(under)")

        attachScreenshot(app, "recolour-red-line-green")
    }

    /// **Small-defects batch, 2026-09-11: the recolour swatch's popover was unreachable by name.**
    /// `swatch(_:_:)` wrapped its `ColorPickerPanel` in its own
    /// `.accessibilityIdentifier("effectSettings.recolorEntry.\(index).\(end)Picker")` — the same
    /// `colorRow` bug (`06e4e2e`) found a third time in `EffectSection.swift`. The test above only
    /// ever reaches a swatch's colour through its *eyedropper*, so it never drove this door; this one
    /// taps the swatch itself and types into the panel that opens.
    ///
    /// Watched failing with the identifier put back on `swatch`'s `ColorPickerPanel`:
    /// `colorPanel.hexField` never appears, though the popover visibly opens over the swatch.
    func testTheFromSwatchOpensAReachableColourPicker() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        openLayerPanel(app)
        addValueLayerFromAddMenu(app)
        let row = app.staticTexts["layerPanel.row.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["layerOptions.blendModeButton"].tap()
        // Recolour is far down the catalogue; the tap scrolls the menu to it.
        let recolourItem = app.buttons["layerOptions.blendMode.recolour"]
        XCTAssertTrue(recolourItem.waitForExistence(timeout: 5), "Recolour should be reachable in the menu")
        recolourItem.tap()

        let addColour = app.buttons["effectSettings.recolorAddEntry"]
        XCTAssertTrue(addColour.waitForExistence(timeout: 5))
        addColour.tap()
        let fromSwatch = app.buttons["effectSettings.recolorEntry.0.from"]
        XCTAssertTrue(fromSwatch.waitForExistence(timeout: 5))
        XCTAssertEqual(fromSwatch.value as? String, "808080", "Premise: a new pair starts grey")
        fromSwatch.tap()

        let hex = app.textFields["colorPanel.hexField"]
        XCTAssertTrue(hex.waitForExistence(timeout: 5), """
            The swatch must open `ColorPickerPanel` reachably by name — an `.accessibilityIdentifier` \
            on the popover itself shadows this field with its own string, and the popover then opens \
            with nothing inside it findable.
            """)
        setHexField(app, hex, to: "3366CC")
        tapAway(app)   // dismiss with a touch that does nothing else — see `OptionsPanelUITests`' Bloom test

        XCTAssertEqual(fromSwatch.value as? String, "3366CC", "the pick reached the model")
    }

    /// **The owner's hair (TODO 3a), at his size, cold**: landscape, a thick light-lavender stroke for
    /// the hair and a blue one for the coat, the **fill tool** selected as it was in his screenshot,
    /// then Recolour — pick the hair with the from-eyedropper, choose red for the target — and *the
    /// hair on the canvas changes colour while the coat does not*. His from swatch stayed the grey a new
    /// pair starts with: the pick that fills it never landed. Asserts the swatch left grey for the
    /// hair's own colour, the tool handed back to fill, and the pixels drawn.
    func testAnArtistRecoloursLavenderHairRedInLandscapeWithTheFillToolSelected() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height, "PREMISE: the app is in landscape (\(window))")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(paper, dx, dy) }

        // The picture: hair (light lavender) over the top, a coat (blue) under it, thick strokes.
        setBrushSize(app, normalized: 0.12)
        setBrushColor(app, hex: "D2C9CC")
        let hair = at(0.50, 0.15)
        drawLine(on: canvas, from: at(0.30, 0.15), to: at(0.70, 0.15))
        setBrushColor(app, hex: "4F78A0")
        let coat = at(0.50, 0.32)
        drawLine(on: canvas, from: at(0.30, 0.32), to: at(0.70, 0.32))
        XCTAssertNotNil(waitForPixel(canvas, at: hair) { abs(Int($0.r) - 0xD2) < 12 && abs(Int($0.b) - 0xCC) < 12 },
                        "PREMISE: the hair is lavender on the canvas, got \(probe(canvas, at: hair))")
        XCTAssertNotNil(waitForPixel(canvas, at: coat) { Int($0.b) > Int($0.r) + 40 },
                        "PREMISE: the coat is blue on the canvas, got \(probe(canvas, at: coat))")

        // The owner had the fill tool selected when he opened Recolour.
        app.buttons["toolbar.fillButton"].tap()
        XCTAssertTrue(app.buttons["toolbar.fillButton"].isSelected, "PREMISE: the fill tool is selected")

        openLayerPanel(app)
        addValueLayerFromAddMenu(app)
        let row = app.staticTexts["layerPanel.row.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The add menu created a second layer")
        row.tap()
        app.buttons["layerOptions.blendModeButton"].tap()
        let recolourItem = app.buttons["layerOptions.blendMode.recolour"]
        XCTAssertTrue(recolourItem.waitForExistence(timeout: 5))
        recolourItem.tap()
        XCTAssertTrue(app.staticTexts["layerOptions.subMenuTitle"].waitForExistence(timeout: 5))
        closeLayerRail(app)

        app.buttons["effectSettings.recolorAddEntry"].tap()
        let fromSwatch = app.buttons["effectSettings.recolorEntry.0.from"]
        let toSwatch = app.buttons["effectSettings.recolorEntry.0.to"]
        XCTAssertTrue(fromSwatch.waitForExistence(timeout: 5))

        // Pick the hair.
        let fromEyedropper = app.buttons["effectSettings.recolorEntry.0.fromEyedropper"]
        fromEyedropper.tap()
        canvas.coordinate(withNormalizedOffset: hair).tap()
        expectation(for: NSPredicate(format: "value != %@", "808080"), evaluatedWith: fromSwatch)
        waitForExpectations(timeout: 10)
        guard let from = channels(fromSwatch.value as? String) else {
            return XCTFail("Expected a hex on the from swatch, got \(String(describing: fromSwatch.value))")
        }
        XCTAssertEqual(from.r, 0xD2, accuracy: 6, "The from swatch is the hair's lavender, got \(from)")
        XCTAssertEqual(from.g, 0xC9, accuracy: 6, "…got \(from)")
        XCTAssertEqual(from.b, 0xCC, accuracy: 6, "…got \(from)")
        XCTAssertTrue(app.buttons["toolbar.fillButton"].isSelected,
                      "The pick hands back to the fill tool the artist had")

        // Choose red as the target.
        toSwatch.tap()
        let hex = app.textFields["colorPanel.hexField"]
        XCTAssertTrue(hex.waitForExistence(timeout: 5))
        setHexField(app, hex, to: "FF0000")
        tapAway(app)
        XCTAssertEqual(toSwatch.value as? String, "FF0000")

        XCTAssertNotNil(waitForPixel(canvas, at: hair) { Int($0.r) > Int($0.g) + 60 && Int($0.r) > Int($0.b) + 60 }, """
            The hair did not turn red on the canvas: \(probe(canvas, at: hair)). The pair holds the hair's \
            colour and a red target, so the compositor must have recoloured it.
            """)
        XCTAssertNotNil(waitForPixel(canvas, at: coat) { Int($0.b) > Int($0.r) + 40 },
                        "The coat is still blue — only the hair's colour was claimed, got \(probe(canvas, at: coat))")
        attachScreenshot(app, "recolour-lavender-hair-red-landscape")
    }
}
