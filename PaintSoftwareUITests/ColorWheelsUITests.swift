import XCTest

/// TODO (63)'s Colour Wheels, driven from a fresh document the way an artist reaches them —
/// CLAUDE.md's "drive it" rule, and the one test in this feature that asserts what is **drawn** and
/// what is **on screen** rather than what is stored.
///
/// `ColorWheelsEffectLogicTests` owns the kernel's arithmetic in bytes and both backends. What only
/// this can say is that the effect is reachable with no prior state (a value layer, a menu entry, a
/// bar), that **four real wheels are on the bar at once** — a dot, a disc, two sliders and a reset
/// each, by identifier — that a drag on a dot repaints the canvas (a dark stroke moves toward blue
/// under a Shadows push and a light stroke does not), that a double-tap on the dot brings the picture
/// back, and that one undo after a drag is one undo. The composite is on the sandwich view, and a
/// green fast tier says nothing about any of it.
///
/// One test, on purpose (CLAUDE.md's cost model: per test *class*, and this class drives a
/// full-screen editor for every step).
final class ColorWheelsUITests: PaintUITestCase {

    /// **The whole feature, cold, from an empty document**, in the order the artist meets it:
    ///
    /// 1. A dark grey stroke (`1A1A1A`, Oklab `L` ≈ 0.22, Shadows weight ≈ 0.6) and a light grey
    ///    stroke (`E6E6E6`, `L` ≈ 0.92, Shadows weight exactly 0), thick enough that every probe
    ///    below lands inside them.
    /// 2. `+` → Value Layer → its row → Blend Mode → **Colour Wheels** (pages down the menu; the
    ///    tap scrolls to it) → Effect Settings.
    /// 3. **Four wheels are on the bar at once**: for each of Shadows, Midtones, Highlights and
    ///    Global a disc, a dot, a luminance slider, a strength slider and a reset, each by its own
    ///    identifier. The title reads "Colour Wheels".
    /// 4. **The Shadows dot dragged to the bottom of its disc** — hue 270°, saturation 1, the blue
    ///    direction — and the dot's accessibility value says so.
    /// 5. **On the canvas**: the dark stroke's pixel is markedly bluer than it was; the light
    ///    stroke's is not, to within noise. That is the brief's "a Shadows push toward blue changes
    ///    a dark pixel and leaves a bright one" read off the composite rather than off the model.
    /// 6. **Double-tap the dot**: the wheel resets and the dark pixel reads as it did before.
    /// 7. **Drag again, then one undo**: the dark pixel is back to before — the drag was one step.
    ///
    /// MEASURED by mutation, each run live on 2026-09-13: with the drag's `onEditBegan`/`onEditEnded`
    /// removed from `ColorWheelsEditor`, step 7 still reads blue after one undo (blueness 51 against
    /// the 10 allowed) and goes red; with the disc's `.gesture` removed, step 4 reads `0.00|0.0000`;
    /// with the double-tap's `reset` removed, step 6 reads `-90.00|1.0000`. Reasoned, not run:
    /// `Effect.input` answering `.ink` for the wheels would leave every assertion here green — both
    /// strokes are ink — which is why `EffectLayerLogicTests`' input table carries that row instead.
    func testAnArtistCanReachTheWheelsAndAShadowsPushMovesADarkStrokeAndLeavesALightOne() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "The canvas host")

        // 1. Where the two strokes lie and where they are read: high on the paper, both of them, because the
        // wheels' bar is the tallest there is — on an upright iPad 9 its top is over a third of the way up
        // the host from the paper's own top. `assertAboveTheDock` says so once the bar is up.
        let paper = paperRect(in: canvas)
        // Landscape: the paper's top 7 % is under the top toolbar (to ~0.075 of the host) and the wheels' bar tops out
        // near 0.3, so the two strokes are 0.115 and 0.21 of the way down.
        let landscape = canvas.frame.width > canvas.frame.height
        let darkY = Double(paper.minY + paper.height * (landscape ? 0.115 : 0.07))
        let lightY = Double(paper.minY + paper.height * (landscape ? 0.21 : 0.24))
        setBrushSize(app, normalized: 0.9)
        setBrushColor(app, hex: "1A1A1A")
        drawLine(on: canvas, from: CGVector(dx: 0.3, dy: darkY), to: CGVector(dx: 0.7, dy: darkY))
        XCTAssertTrue(waitUntilFilled(canvas, dx: 0.5, dy: darkY), "The dark stroke landed")
        setBrushColor(app, hex: "E6E6E6")
        drawLine(on: canvas, from: CGVector(dx: 0.3, dy: lightY), to: CGVector(dx: 0.7, dy: lightY))
        XCTAssertTrue(waitUntilFilled(canvas, dx: 0.5, dy: lightY), "The light stroke landed")

        let darkBefore = settled { probe(canvas, dx: 0.5, dy: darkY) }
        let lightBefore = settled { probe(canvas, dx: 0.5, dy: lightY) }
        XCTAssertLessThan(darkBefore.r + darkBefore.g + darkBefore.b, 150,
                          "PREMISE: dark ink at the dark probe before any effect: \(darkBefore)")
        XCTAssertGreaterThan(lightBefore.r + lightBefore.g + lightBefore.b, 600,
                             "PREMISE: light ink at the light probe before any effect: \(lightBefore)")
        XCTAssertLessThan(abs(darkBefore.blueness), 12, "PREMISE: the dark stroke is grey: \(darkBefore)")
        attachScreenshot(app, "1-two-strokes")

        // 2.
        openLayerPanel(app)
        addValueLayerFromAddMenu(app)
        let row = app.staticTexts["layerPanel.row.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The value layer landed above the drawing")
        row.tap()
        app.buttons["layerOptions.blendModeButton"].tap()
        let item = app.buttons["layerOptions.blendMode.colourwheels"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The Blend Mode menu must list Colour Wheels")
        item.tap()

        let title = app.staticTexts["layerOptions.subMenuTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The effect bar is up the moment the grade is picked, with no extra tap")
        closeLayerRail(app)
        XCTAssertEqual(title.label, "Colour Wheels")
        assertAboveTheDock(app, canvas, dy: lightY, "The wheels' probes")

        // 3.
        let any = app.descendants(matching: .any)
        for wheel in ["shadows", "midtones", "highlights", "global"] {
            let prefix = "effectSettings.colorWheels.\(wheel)"
            XCTAssertTrue(any["\(prefix).disc"].waitForExistence(timeout: 5), "The \(wheel) disc is on the bar")
            XCTAssertTrue(any["\(prefix).dot"].exists, "The \(wheel) dot is on the bar")
            XCTAssertTrue(app.sliders["\(prefix).luminance"].exists, "The \(wheel) luminance slider is on the bar")
            XCTAssertTrue(app.sliders["\(prefix).strength"].exists, "The \(wheel) strength slider is on the bar")
            XCTAssertTrue(app.buttons["\(prefix).reset"].exists, "The \(wheel) reset is on the bar")
            XCTAssertEqual(any["\(prefix).dot"].value as? String, "0.00|0.0000",
                           "Every wheel arrives at rest")
        }
        // All four discs are laid out side by side — one row, the layout this bar was sized for.
        let discs = ["shadows", "midtones", "highlights", "global"].map { any["effectSettings.colorWheels.\($0).disc"].frame }
        for (left, right) in zip(discs, discs.dropFirst()) {
            XCTAssertLessThan(left.maxX, right.minX + 1, "Discs run left to right in one row: \(discs)")
            XCTAssertEqual(left.midY, right.midY, accuracy: 2, "…on one line: \(discs)")
        }
        attachScreenshot(app, "2-four-wheels-at-rest")

        // 4. The bottom of the Shadows disc is hue 270°, the blue direction.
        let shadowsDisc = any["effectSettings.colorWheels.shadows.disc"]
        let shadowsDot = any["effectSettings.colorWheels.shadows.dot"]
        func dragShadowsDotToBlue() {
            shadowsDot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1,
                       thenDragTo: shadowsDisc.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96)))
        }
        dragShadowsDotToBlue()
        let dragged = shadowsDot.value as? String ?? ""
        let parts = dragged.split(separator: "|").compactMap { Double($0) }
        XCTAssertEqual(parts.count, 2, "The dot reports hue|saturation: \(dragged)")
        if parts.count == 2 {
            // The stored hue is continuous from where the dot started (`continuedHue`), so a drag
            // straight down from rest stores −90; on the disc that is 270, the blue direction.
            let onTheDisc = parts[0].truncatingRemainder(dividingBy: 360)
            XCTAssertEqual(onTheDisc < 0 ? onTheDisc + 360 : onTheDisc, 270, accuracy: 12,
                           "The dot sits at the blue direction: \(dragged)")
            XCTAssertGreaterThan(parts[1], 0.85, "…at the rim: \(dragged)")
        }
        attachScreenshot(app, "3-shadows-dot-dragged-toward-blue")

        // 5.
        let darkAfter = settled { probe(canvas, dx: 0.5, dy: darkY) }
        XCTAssertGreaterThan(darkAfter.blueness - darkBefore.blueness, 30, """
            The dark stroke must move markedly toward blue under a Shadows push: before \
            \(darkBefore), after \(darkAfter). The model may hold the wheel while the compositor never \
            applied it — this is the assertion on what is drawn.
            """)
        let lightAfter = settled { probe(canvas, dx: 0.5, dy: lightY) }
        XCTAssertLessThan(abs(lightAfter.blueness - lightBefore.blueness), 10, """
            The light stroke has no Shadows weight and must not move: before \(lightBefore), after \
            \(lightAfter).
            """)

        // 6.
        shadowsDot.doubleTap()
        XCTAssertEqual(shadowsDot.value as? String, "0.00|0.0000", "A double-tap resets the wheel")
        let darkReset = settled { probe(canvas, dx: 0.5, dy: darkY) }
        XCTAssertLessThan(abs(darkReset.blueness - darkBefore.blueness), 10,
                          "After the reset the dark stroke reads as it did before: \(darkBefore) vs \(darkReset)")
        attachScreenshot(app, "4-after-double-tap-reset")

        // 7.
        dragShadowsDotToBlue()
        let darkAgain = settled { probe(canvas, dx: 0.5, dy: darkY) }
        XCTAssertGreaterThan(darkAgain.blueness - darkBefore.blueness, 30, "PREMISE: the second drag pushed too: \(darkAgain)")
        let undo = app.buttons["sideToolbar.undoButton"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "The undo button")
        undo.tap()
        let darkUndone = settled { probe(canvas, dx: 0.5, dy: darkY) }
        XCTAssertLessThan(abs(darkUndone.blueness - darkBefore.blueness), 10, """
            One undo after one drag restores the picture: before \(darkBefore), after undo \
            \(darkUndone). Two steps for one drag would leave it blue here.
            """)
        XCTAssertEqual(shadowsDot.value as? String, "0.00|0.0000", "…and the dot is back at the centre")
        attachScreenshot(app, "5-after-one-undo")
    }
}

private extension PaintUITestCase.RGB {
    /// How blue against red — the axis a push toward blue moves along.
    var blueness: Int { b - r }
}
