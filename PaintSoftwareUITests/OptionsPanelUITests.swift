import XCTest

/// **The bottom options panels, on screen** — TODO item (49). `BottomDockLogicTests` owns the
/// arithmetic; what only a running app can say is whether the dock and the timeline, which are
/// sibling layers of a `ZStack` that were never told about each other, actually end up where the
/// arithmetic says.
///
/// > *"the options panel that pops up on the bottom of the screen in lasso, move, add text, effect
/// > settings for compositor effects (that type of options panel UI) is too tall and obstructs your
/// > view. Make all of them wider and flatter. Additionally, make it move with the timeline
/// > expansion … the move menu for example blocks my timeline graphs when I want to edit the move's
/// > keyframe."*
///
/// `bottomDock.floor` is a one-point invisible marker on the dock's bottom edge — SwiftUI containers
/// are not accessibility elements, so the column's own frame is not otherwise queryable. Its
/// counterpart is `timeline.collapseButton`, which lives in the timeline's mini toolbar at the top
/// of the panel and so is the highest thing the timeline draws.
///
/// A small class on purpose (CLAUDE.md's cost model: `xcodebuild` distributes per test *class*).
final class OptionsPanelUITests: PaintUITestCase {

    /// Raises the Move menu the owner named, on a document with something to move.
    private func openMovePanel(_ app: XCUIApplication) {
        dragOnCanvas(app, from: CGVector(dx: 0.35, dy: 0.40), to: CGVector(dx: 0.65, dy: 0.55))
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5),
                      "Move raised no menu")
    }

    /// **The dock rides on the timeline's top edge, and moves with it one-for-one.**
    ///
    /// Two heights, three assertions: the panel clears the timeline at the resting height, it clears
    /// it again once the timeline has been dragged taller, and the distance it moved is the distance
    /// the timeline grew. Before this the dock was pinned 100 points off the bottom of the canvas
    /// area against a 250-point timeline, so the first assertion failed by 150 points and the third
    /// by the whole of the drag.
    func testTheMovePanelRidesTheTimelineRatherThanSittingInIt() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        openMovePanel(app)

        let floor = app.otherElements["bottomDock.floor"]
        XCTAssertTrue(floor.waitForExistence(timeout: 5))
        let timelineTop = { app.buttons["timeline.collapseButton"].frame.minY }

        attachScreenshot(app, "01-move-panel-timeline-resting")
        let restingFloor = floor.frame.maxY
        let restingTop = timelineTop()
        XCTAssertLessThanOrEqual(restingFloor, restingTop,
                                 String(format: "the Move menu is inside the timeline by %.0f points",
                                        restingFloor - restingTop))

        let grew = dragTimelineGrabHandle(app, by: 220)
        XCTAssertGreaterThan(grew, 60, "the grab handle drag did not grow the timeline")
        attachScreenshot(app, "02-move-panel-timeline-expanded")

        let raisedFloor = floor.frame.maxY
        XCTAssertLessThanOrEqual(raisedFloor, timelineTop(),
                                 String(format: "the taller timeline slid under the Move menu by %.0f points",
                                        raisedFloor - timelineTop()))
        XCTAssertEqual(restingFloor - raisedFloor, grew, accuracy: 2,
                       String(format: "the timeline rose %.0f and the menu rose %.0f",
                              grew, restingFloor - raisedFloor))
    }

    /// **The same anchor with the graph editor open**, which is the case that motivated the ask —
    /// *"the move menu for example blocks my timeline graphs when I want to edit the move's
    /// keyframe."* The graph band grows the row it opens under rather than the panel, so what has to
    /// hold is that the band is *reachable*: the timeline is dragged to full height with the band
    /// open, and the menu still sits above every point of it.
    func testTheMovePanelStaysAboveTheTimelineWithTheGraphEditorOpen() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let graphButton = app.buttons["timeline.graphEditorButton"]
        XCTAssertTrue(graphButton.waitForExistence(timeout: 5), "no graph editor button to open")
        graphButton.tap()
        openMovePanel(app)

        let floor = app.otherElements["bottomDock.floor"]
        XCTAssertTrue(floor.waitForExistence(timeout: 5))
        dragTimelineGrabHandle(app, by: 400)
        attachScreenshot(app, "03-move-panel-graph-editor-full-height")

        let top = app.buttons["timeline.collapseButton"].frame.minY
        XCTAssertLessThanOrEqual(floor.frame.maxY, top,
                                 String(format: "the Move menu covers the graph band by %.0f points",
                                        floor.frame.maxY - top))
    }

    /// **Flatter is a reflow, not a smaller font** — the Move menu's mode picker used to be a line of
    /// its own beneath the icon row and is beside it now, which is what took a row out of the panel.
    /// Asserted as an overlap of the two frames' vertical extents, so it reds if anything re-stacks
    /// them and cannot be satisfied by a constant.
    func testTheMoveMenusModePickerSharesARowWithItsButtons() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        openMovePanel(app)

        let done = app.buttons["moveBar.doneButton"]
        let uniform = app.buttons["Uniform"]
        XCTAssertTrue(uniform.waitForExistence(timeout: 5))
        XCTAssertLessThan(uniform.frame.minY, done.frame.maxY,
                          "the mode picker is stacked under the button row rather than beside it")
        XCTAssertGreaterThan(uniform.frame.maxY, done.frame.minY)
        // And wider than it is tall by a good margin, which is what the whole panel now is.
        let floor = app.otherElements["bottomDock.floor"]
        XCTAssertTrue(floor.waitForExistence(timeout: 5))
        let panelHeight = floor.frame.maxY - done.frame.minY
        XCTAssertLessThan(panelHeight, done.frame.maxX - uniform.frame.minX,
                          String(format: "the Move menu is %.0f points tall", panelHeight))
    }

    /// The Select panel's own reflow: the mode tabs and the membership picker used to be two bands
    /// separated by a divider and share a row now.
    func testTheSelectPanelsModeTabsShareARowWithTheMembershipPicker() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        app.buttons["toolbar.selectButton"].tap()

        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5))
        let membership = app.segmentedControls["selectPanel.membershipPicker"]
        XCTAssertTrue(membership.waitForExistence(timeout: 5))
        attachScreenshot(app, "04-select-panel")
        XCTAssertLessThan(membership.frame.minY, rectangle.frame.maxY,
                          "the membership picker is stacked under the mode tabs rather than beside them")
        XCTAssertGreaterThan(membership.frame.minX, rectangle.frame.maxX,
                             "the two are on the same row but not side by side")
        assertPanelIsDockedAndFlat(app, topControl: rectangle, "the Select panel")
    }

    /// **The Select panel's measured height** — TODO (59), the owner 2026-09-10: *"the lasso fill
    /// menu is way too tall. Try to compact the height. You can expand it horizontally."*
    ///
    /// `selectPanel.top` and `bottomDock.floor` are the card's own two edges, so this is the
    /// panel's height rather than the distance from some control inside it — which is what
    /// `assertPanelIsDockedAndFlat` measures and is why that helper could not answer this ask.
    ///
    /// MEASURED on an iPad Pro 13-inch (M4) at `BottomDock.preferredWidth`: **261.5 points before
    /// the compaction and 162.5 after**, and **117.5 once TODO (137) took the rule's heading and the
    /// no-selection hint out** — the owner's *"takes too much vertical space"*, answered by a number.
    /// The cap below is the measured number with a little headroom, so a row added back without a
    /// thought goes red here rather than in a month.
    ///
    /// **It also asserts what the compaction *is*, not only that a number came down**: the
    /// paint-outside switch is on the first row beside the mode tabs rather than owning one, and the
    /// Animation Group band is not up with the graph editor closed. Either of those coming back
    /// would push the height over the cap anyway, but a failure that says which one is the one worth
    /// having.
    func testTheSelectPanelIsCompact() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        app.buttons["toolbar.selectButton"].tap()
        XCTAssertTrue(app.buttons["selectPanel.mode.rectangle"].waitForExistence(timeout: 5))

        let cardTop = app.otherElements["selectPanel.top"]
        let floor = app.otherElements["bottomDock.floor"]
        XCTAssertTrue(cardTop.waitForExistence(timeout: 5), "the Select panel's card has no top probe")
        XCTAssertTrue(floor.waitForExistence(timeout: 5), "the dock has no floor probe")
        attachScreenshot(app, "07-select-panel-height")

        let height = floor.frame.maxY - cardTop.frame.minY
        XCTAssertGreaterThan(height, 0, "the panel measured no height at all")
        XCTAssertLessThanOrEqual(height, 125,
                                 String(format: "the Select panel is %.0f points tall against a card %.0f wide "
                                        + "— it was 262 before TODO (59) and 163 before TODO (137)",
                                        height, BottomDock.preferredWidth))

        // The switch shares the rule row: same row as the mode tabs, to the right of them.
        let toggle = app.buttons["selectPanel.allowOutsideToggle"]
        let modeTab = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the paint-outside switch is gone")
        XCTAssertLessThan(toggle.frame.minY, modeTab.frame.maxY,
                          "the paint-outside switch is stacked under the mode tabs rather than beside them")
        XCTAssertGreaterThan(toggle.frame.minX, modeTab.frame.maxX,
                             "…and it is to their right, on the same row")

        // The picker is what the row's width is taken from: narrower than this and its segments read
        // "Encl…" and "Touc…" with the line under them wrapping, which an upright iPad 9 drew.
        let picker = app.segmentedControls["selectPanel.membershipPicker"].frame
        XCTAssertGreaterThanOrEqual(picker.width, 210, "the membership picker is cut off at \(picker.width) points")
        XCTAssertLessThan(app.staticTexts["selectPanel.membershipCaption"].frame.height, 20,
                          "the selected rule's line of explanation wraps")

        // And the Animation Group band is not up, because the graph editor is not.
        XCTAssertFalse(app.staticTexts["selectPanel.animationGroupReadout"].exists,
                       "the Animation Group band is up with the graph editor closed")
        app.buttons["timeline.graphEditorButton"].tap()
        XCTAssertTrue(app.staticTexts["selectPanel.animationGroupReadout"].waitForExistence(timeout: 5),
                      "…and opening the graph editor is what brings it back, which is where both of "
                      + "KEYFRAMES §2.29's refusal sentences now send the artist")
    }

    /// **The anchor is the dock's, so all four panels take it** — asserted on the other two rather
    /// than assumed, because the four are four separate views and only the column they sit in is
    /// shared. The text panel, which is the one with a fixed height ceiling of its own.
    func testTheTextPanelRidesTheTimelineToo() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        // TODO (103): Add Text is a row of the "Add" menu, its own top-bar icon since.
        app.buttons["toolbar.addButton"].tap()
        let addText = app.buttons["add.addTextRow"]
        XCTAssertTrue(addText.waitForExistence(timeout: 5))
        addText.tap()
        XCTAssertTrue(app.otherElements["panel.textSettings"].waitForExistence(timeout: 5)
                      || app.scrollViews["panel.textSettings"].waitForExistence(timeout: 5),
                      "Add Text raised no panel")
        attachScreenshot(app, "05-text-panel")
        assertPanelIsDockedAndFlat(app, topControl: app.sliders["textPanel.sizeSlider"], "the text panel")
    }

    /// And the compositor effect settings, which is the one the owner asked to be shortened first.
    func testTheEffectSettingsBarRidesTheTimelineToo() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        openLayerPanel(app)
        addEffectLayerFromAddMenu(app)
        XCTAssertTrue(app.sliders["effectSettings.contrast"].waitForExistence(timeout: 5),
                      "the knobs are not on screen the moment the effect layer is current")
        attachScreenshot(app, "06-effect-settings-bar")
        assertPanelIsDockedAndFlat(app, topControl: app.staticTexts["layerOptions.subMenuTitle"],
                                   "the effect settings bar")
    }

    /// The two things every docked panel owes: it clears the timeline, and it is **wider than it is
    /// tall**.
    ///
    /// **The second assertion exists because its absence let a broken panel through.** The Select
    /// panel's new first row put a `Rectangle` divider between two columns with a width and no
    /// height; a shape given one dimension is greedy in the other, so the card grew to 1,580 points
    /// — floor to ceiling over the artwork — and every assertion about where its *bottom* edge sat
    /// stayed green, because the bottom edge was exactly where it belonged. Height is measured from
    /// the panel's topmost control to the dock's floor, and compared against the card's own shipped
    /// width, which is the literal reading of *"wider and flatter"*.
    private func assertPanelIsDockedAndFlat(_ app: XCUIApplication, topControl: XCUIElement,
                                            _ what: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
        let floor = app.otherElements["bottomDock.floor"]
        XCTAssertTrue(floor.waitForExistence(timeout: 5), "\(what) is not in the dock", file: file, line: line)
        let top = app.buttons["timeline.collapseButton"].frame.minY
        XCTAssertLessThanOrEqual(floor.frame.maxY, top,
                                 String(format: "%@ is inside the timeline by %.0f points",
                                        what, floor.frame.maxY - top),
                                 file: file, line: line)

        XCTAssertTrue(topControl.waitForExistence(timeout: 5), "\(what)'s top control", file: file, line: line)
        let height = floor.frame.maxY - topControl.frame.minY
        XCTAssertGreaterThan(height, 0, "\(what) measured no height at all", file: file, line: line)
        XCTAssertLessThan(height, BottomDock.preferredWidth,
                          String(format: "%@ is %.0f points tall against a card %.0f wide",
                                 what, height, BottomDock.preferredWidth),
                          file: file, line: line)
    }

    // MARK: - TODO (60): a slider and a swatch that must actually reach the render

    /// Reads `canvas.host` once and hands back a closure over its raw bytes — `DistortUITests
    /// .inkProbe`'s shape, restated here rather than shared, for the same per-class-helper reason
    /// every fixture function in this suite is duplicated instead of factored out.
    private func canvasBytes(_ canvas: XCUIElement) throws -> (width: Int, height: Int, bytes: [UInt8]) {
        let image = try XCTUnwrap(canvas.screenshot().image.uprightCGImage)
        let width = image.width, height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &buffer, width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (width, height, buffer)
    }

    /// How far above and below the stroke's row (`rowAboveTheDock`) the Sobel and Bloom tests scan — a
    /// few strokes' widths either side, short enough that the scan's lowest row is still above the card
    /// on the 9th-generation iPad, where the Bloom card is the tallest.
    private static let scanReach = 0.05

    /// The brightest red channel byte in a vertical strip at `dx`, over `dyRange` — a *scan* rather
    /// than one exact point, because neither Sobel's edge nor Bloom's glow lands at a pixel this file
    /// can compute in advance (stroke width and glow radius are both screen-scale-dependent). Sobel's
    /// output is `(m, m, m, a)`, so the red channel alone already carries the whole edge magnitude.
    private func maxRedChannel(_ canvas: XCUIElement, dx: Double, dyRange: ClosedRange<Double>,
                               samples: Int = 40) throws -> UInt8 {
        let (width, height, buffer) = try canvasBytes(canvas)
        let x = min(max(Int(dx * Double(width)), 0), width - 1)
        var best: UInt8 = 0
        for i in 0...samples {
            let dy = dyRange.lowerBound
                + (dyRange.upperBound - dyRange.lowerBound) * Double(i) / Double(samples)
            let y = min(max(Int(dy * Double(height)), 0), height - 1)
            best = max(best, buffer[(y * width + x) * 4])
        }
        return best
    }

    /// The largest (red − green) found in the same kind of scan — "how red is the reddest pixel here,
    /// net of any grey it is riding on". Bloom's white default tints nothing, so this reads near zero
    /// under it; a red tint should not.
    private func maxRedness(_ canvas: XCUIElement, dx: Double, dyRange: ClosedRange<Double>,
                            samples: Int = 40) throws -> Int {
        let (width, height, buffer) = try canvasBytes(canvas)
        let x = min(max(Int(dx * Double(width)), 0), width - 1)
        var best = Int.min
        for i in 0...samples {
            let dy = dyRange.lowerBound
                + (dyRange.upperBound - dyRange.lowerBound) * Double(i) / Double(samples)
            let y = min(max(Int(dy * Double(height)), 0), height - 1)
            let offset = (y * width + x) * 4
            best = max(best, Int(buffer[offset]) - Int(buffer[offset + 1]))
        }
        return best
    }

    /// **TODO (60), cold start: Sobel's new Gain slider actually changes the picture.** A model
    /// assertion on `Effect.Sobel.gain` proves nothing about whether an artist can reach or see it
    /// (CLAUDE.md's "prove the artist can use it" rule). Sobel is always `.backdrop` with no control
    /// of its own, so a plain stroke against the default white paper already gives it an edge to
    /// draw — no brush colour needs picking first, unlike the Bloom test below.
    func testChangingSobelsGainChangesWhatIsDrawn() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        // **On a row the Sobel card will not stand over**, and read there: the card is docked over the lower
        // paper, and a scan that reaches under it reads the card's own white title and slider — the same
        // 255 for both gains. (A 4 pt change to the timeline's height moved the title under the scan on
        // the 9th-generation iPad.)
        let row = rowAboveTheDock(canvas)
        drawLine(on: canvas, from: CGVector(dx: 0.3, dy: row), to: CGVector(dx: 0.7, dy: row))

        openLayerPanel(app)
        addEffectLayerFromAddMenu(app)
        app.buttons["layerOptions.blendModeButton"].tap()
        let sobelItem = app.buttons["layerOptions.blendMode.sobel"]
        XCTAssertTrue(sobelItem.waitForExistence(timeout: 5), "The Blend Mode menu should list Sobel")
        sobelItem.tap()

        let gainSlider = app.sliders["effectSettings.gain"]
        XCTAssertTrue(gainSlider.waitForExistence(timeout: 5),
                      "Sobel's Gain slider did not open — the artist cannot reach it")
        assertAboveTheDock(app, canvas, dy: row + Self.scanReach, "The scan's lowest row")
        gainSlider.adjust(toNormalizedSliderPosition: 0.0)   // gain 0.25, the dimmest on offer
        app.buttons["layerOptions.close"].tap()
        openLayerPanel(app)   // close the panel so the canvas is clear
        let dim = try settled { try maxRedChannel(canvas, dx: 0.5, dyRange: (row - Self.scanReach)...(row + Self.scanReach)) }
        attachScreenshot(app, "sobel-gain-dim")

        openLayerPanel(app)
        app.staticTexts["layerPanel.row.1"].tap()
        XCTAssertTrue(gainSlider.waitForExistence(timeout: 5), "Reopening should show the same Gain slider")
        gainSlider.adjust(toNormalizedSliderPosition: 1.0)   // gain 8, the brightest
        app.buttons["layerOptions.close"].tap()
        openLayerPanel(app)
        let bright = try settled { try maxRedChannel(canvas, dx: 0.5, dyRange: (row - Self.scanReach)...(row + Self.scanReach)) }
        attachScreenshot(app, "sobel-gain-bright")

        XCTAssertGreaterThan(bright, dim, """
            Dragging Sobel's Gain slider must change the edge it draws. Dim (gain 0.25) read \(dim), \
            bright (gain 8) read \(bright) — equal or close readings mean the slider is not reaching \
            the render.
            """)
    }

    /// **TODO (60), cold start: Bloom's new Colour swatch actually changes the picture.** Same
    /// argument as the Sobel test above, aimed at the other new knob. Bright ink is needed first
    /// because Bloom's threshold gates on *luminance* and the default black brush never crosses it —
    /// `Lum(black) == 0` clears no positive threshold — so this test sets the brush colour through the
    /// toolbar's own colour panel before drawing, `SandwichCompositingUITests.setBrushColor`'s pattern
    /// restated here rather than shared across files.
    func testChangingBloomsColourChangesWhatIsDrawn() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let colorButton = app.buttons["toolbar.colorButton"]
        XCTAssertTrue(colorButton.waitForExistence(timeout: 5))
        colorButton.tap()
        let brushHex = app.textFields["colorPanel.hexField"]
        XCTAssertTrue(brushHex.waitForExistence(timeout: 5))
        setHexField(app, brushHex, to: "FFFFFF")
        colorButton.tap()

        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        // Above the Bloom card, which is read for what the canvas draws and not for the card's own pixels
        // (see the Sobel test).
        let row = rowAboveTheDock(canvas)
        drawLine(on: canvas, from: CGVector(dx: 0.3, dy: row), to: CGVector(dx: 0.7, dy: row))

        openLayerPanel(app)
        addEffectLayerFromAddMenu(app)
        app.buttons["layerOptions.blendModeButton"].tap()
        let bloomItem = app.buttons["layerOptions.blendMode.bloom"]
        XCTAssertTrue(bloomItem.waitForExistence(timeout: 5), "The Blend Mode menu should list Bloom")
        bloomItem.tap()

        let radiusSlider = app.sliders["effectSettings.radius"]
        XCTAssertTrue(radiusSlider.waitForExistence(timeout: 5), "Bloom's settings did not open")
        assertAboveTheDock(app, canvas, dy: row + Self.scanReach, "The scan's lowest row")
        radiusSlider.adjust(toNormalizedSliderPosition: 1.0)                        // the widest glow
        app.sliders["effectSettings.intensity"].adjust(toNormalizedSliderPosition: 1.0)  // the strongest

        app.buttons["layerOptions.close"].tap()
        openLayerPanel(app)   // close the panel so the canvas is clear
        let beforeRedness = try settled { try maxRedness(canvas, dx: 0.5, dyRange: (row - Self.scanReach)...(row + Self.scanReach)) }
        attachScreenshot(app, "bloom-colour-before")

        openLayerPanel(app)
        app.staticTexts["layerPanel.row.1"].tap()
        let colorSwatch = app.buttons["effectSettings.color"]
        XCTAssertTrue(colorSwatch.waitForExistence(timeout: 5),
                      "Bloom's Colour swatch did not open — the artist cannot reach it")
        // Bloom's fifth row — `EffectSettingsBar`'s own rows sit in a real `ScrollView` capped at
        // `BottomDock.maxScrollHeight` (`ContentHeightCap`), and TODO (60) is what pushed Bloom's row
        // count from four to five; the swatch can now land below the visible card exactly the way
        // Curves' and a many-stop Gradient Map's later rows already do. `exists` is true the moment the
        // row is laid out, whether or not it is presently scrolled into view, so wait for `isHittable`
        // and nudge the scroll view first.
        if !colorSwatch.isHittable {
            app.scrollViews.containing(.slider, identifier: "effectSettings.intensity").firstMatch.swipeUp()
        }
        XCTAssertTrue(colorSwatch.isHittable, "Bloom's Colour swatch exists but never scrolls into reach")
        colorSwatch.tap()
        let tintHex = app.textFields["colorPanel.hexField"]
        XCTAssertTrue(tintHex.waitForExistence(timeout: 5), "The swatch must open ColorPickerPanel")
        setHexField(app, tintHex, to: "FF0000")
        // Dismiss the picker with a touch that does nothing else (`tapAway`): the touch that closes
        // it goes on to whatever is under it, and the bar's title is not hit-testable — a tap there
        // reaches the canvas and closes the bar with the picker.
        tapAway(app)

        app.buttons["layerOptions.close"].tap()
        openLayerPanel(app)
        let afterRedness = try settled { try maxRedness(canvas, dx: 0.5, dyRange: (row - Self.scanReach)...(row + Self.scanReach)) }
        attachScreenshot(app, "bloom-colour-after")

        XCTAssertGreaterThan(afterRedness, beforeRedness + 15, """
            Changing Bloom's Colour swatch to red must change what is drawn. Redness before \
            \(beforeRedness), after \(afterRedness) — close readings mean the swatch is not reaching \
            the render.
            """)
    }

    /// A new effect layer, set to Gradient Map — its settings card (the stop rows) is up when this returns.
    private func openGradientMapSettings(_ app: XCUIApplication) {
        openLayerPanel(app)
        addEffectLayerFromAddMenu(app)
        app.buttons["layerOptions.blendModeButton"].tap()
        let gradientItem = app.buttons["layerOptions.blendMode.gradientmap"]
        XCTAssertTrue(gradientItem.waitForExistence(timeout: 5),
                      "The Blend Mode menu should list Gradient Map")
        gradientItem.tap()
        XCTAssertTrue(app.buttons["effectSettings.gradientStop.0.color"].waitForExistence(timeout: 5),
                      "Gradient Map's first stop did not open")
    }

    /// **Every stop's row is on the glass, in either orientation, on the owner's iPad.** A swatch the
    /// artist cannot reach is a gradient they cannot edit, and a row can be in the tree, correct, and
    /// hanging off the window's edge: `OptionsPanelUITests` on the 9th-generation simulator once found
    /// stop 0's swatch at x = -32.
    private func assertEveryGradientStopControlIsOnScreen(_ app: XCUIApplication, _ orientation: String) {
        let window = app.windows.firstMatch.frame
        attachScreenshot(app, "gradient-stops-\(orientation)-\(Int(window.width))x\(Int(window.height))")
        let card = app.descendants(matching: .any)["bottomDock.card"].firstMatch
        XCTAssertTrue(card.exists, "the settings card is up (\(orientation))")
        XCTAssertTrue(window.contains(card.frame), "the card is at \(card.frame), outside the \(window) window (\(orientation))")
        for stop in 0..<2 {
            for part in ["color", "position", "remove"] {
                let control = app.descendants(matching: .any)["effectSettings.gradientStop.\(stop).\(part)"]
                XCTAssertTrue(control.exists, "stop \(stop)'s \(part) is in the card (\(orientation))")
                XCTAssertTrue(window.contains(control.frame),
                              "stop \(stop)'s \(part) is at \(control.frame), outside the \(window) window (\(orientation))")
            }
            XCTAssertTrue(app.buttons["effectSettings.gradientStop.\(stop).color"].isHittable,
                          "stop \(stop)'s swatch is on screen but cannot be tapped (\(orientation))")
        }
    }

    func testEveryGradientStopControlIsOnScreenInLandscape() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        openGradientMapSettings(app)
        assertEveryGradientStopControlIsOnScreen(app, "landscape")
    }

    func testEveryGradientStopControlIsOnScreenInPortrait() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        openGradientMapSettings(app)
        assertEveryGradientStopControlIsOnScreen(app, "portrait")
    }

    /// **Small-defects batch, 2026-09-11: the gradient-stop colour swatch's popover was unreachable
    /// by name.** `EffectSection.stopRow` wrapped its `ColorPickerPanel` in its own
    /// `.accessibilityIdentifier("effectSettings.gradientStop.\(index).picker")` — the same
    /// `colorRow` bug (`06e4e2e`) reached through a second door: the popover opened, but every one of
    /// `ColorPickerPanel`'s own identifiers, `colorPanel.hexField` included, was shadowed by that one
    /// string on the view containing them. Reaches the panel through the stop-0 swatch and types a
    /// hex, `LayerUITests.testTheCanvasColourRowOpensTheSamePickerTheBrushUses`'s proof of the same
    /// shape.
    ///
    /// Watched failing with the identifier put back on `stopRow`'s `ColorPickerPanel`:
    /// `colorPanel.hexField` never appears, though the popover visibly opens.
    func testTheGradientStopColourSwatchOpensAReachableColourPicker() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        openGradientMapSettings(app)

        let stopSwatch = app.buttons["effectSettings.gradientStop.0.color"]
        XCTAssertTrue(stopSwatch.waitForExistence(timeout: 5), "Gradient Map's first stop did not open")
        XCTAssertEqual(stopSwatch.value as? String, "000000", "Premise: the default gradient starts black")
        stopSwatch.tap()

        let hex = app.textFields["colorPanel.hexField"]
        XCTAssertTrue(hex.waitForExistence(timeout: 5), """
            The swatch must open `ColorPickerPanel` reachably by name — an `.accessibilityIdentifier` \
            on the popover itself shadows this field with its own string, and the popover then opens \
            with nothing inside it findable.
            """)
        setHexField(app, hex, to: "3366CC")
        // Dismiss the picker with a touch that does nothing else — `testChangingBloomsColourChanges
        // WhatIsDrawn` says why not on the bar's title.
        tapAway(app)

        XCTAssertEqual(stopSwatch.value as? String, "3366CC", "the pick reached the model")
    }

    // MARK: - TODO (60): Dither, the menu entry this item adds. (Hue Colorize was the other one,
    // until TODO (65) folded it into HSV Shift's own entry — see this file's Hue Colorize test below.)

    /// The red-channel byte values over a small grid inside `dxRange`×`dyRange`, **excluding anything
    /// implausibly close to white paper** — a grey stroke's R, G and B bytes move together, so the red
    /// channel alone already says how many distinct output levels are present. `Effect.Screen`'s own
    /// `testTheOrderedScreenBreaksAFlatColourIntoTwoQuantizerSteps` proved the underlying claim at the
    /// model layer; this drives it through the real menu and the real render, `CLAUDE.md`'s "prove the
    /// artist can use it" rule.
    ///
    /// **The `< 200` filter exists because the grid's edges can land on paper rather than ink.** A
    /// first version required every sample to be one exact value and read `[255, 92]` — a stray
    /// background pixel at the patch's own edge, not a dither defect; the fix is not a wider margin
    /// (this app's actual painted-stroke width is not this file's to assume) but excluding what is
    /// obviously paper from a measurement about ink.
    private func inkRedValues(_ canvas: XCUIElement, dxRange: ClosedRange<Double>,
                              dyRange: ClosedRange<Double>, samplesPerAxis: Int = 16) throws -> [UInt8] {
        let (width, height, buffer) = try canvasBytes(canvas)
        var values: [UInt8] = []
        for i in 0...samplesPerAxis {
            let dx = dxRange.lowerBound + (dxRange.upperBound - dxRange.lowerBound) * Double(i) / Double(samplesPerAxis)
            let x = min(max(Int(dx * Double(width)), 0), width - 1)
            for j in 0...samplesPerAxis {
                let dy = dyRange.lowerBound + (dyRange.upperBound - dyRange.lowerBound) * Double(j) / Double(samplesPerAxis)
                let y = min(max(Int(dy * Double(height)), 0), height - 1)
                let red = buffer[(y * width + x) * 4]
                if red < 200 { values.append(red) }
            }
        }
        return values
    }

    /// Every displayed pixel in an interior ink patch, using the shared orientation-aware reader.
    /// No paper filter: the fixture must prove the whole patch is painted before it is graded.
    private func effectPatchReds(_ canvas: XCUIElement, x: ClosedRange<Double>, row: Double) throws -> [Int] {
        let picture = try XCTUnwrap(ScreenshotPixels(canvas.screenshot().image))
        let lowX = max(Int(x.lowerBound * Double(picture.width)), 0)
        let highX = min(Int(x.upperBound * Double(picture.width)), picture.width - 1)
        let lowY = max(Int((row - 0.003) * Double(picture.height)), 0)
        let highY = min(Int((row + 0.003) * Double(picture.height)), picture.height - 1)
        return (lowY...highY).flatMap { py in
            (lowX...highX).map { px in
                Int(picture.pixel(normalizedX: (Double(px) + 0.5) / Double(picture.width),
                                  normalizedY: (Double(py) + 0.5) / Double(picture.height)).r)
            }
        }
    }

    func testScreenPickerCommitsBeforeUndoAndSurvivesRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetGallery"]
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 2048, height: 1024),
                                      orientationBeforeCreatingCanvas: .landscapeLeft))
        XCTAssertEqual(app.windows.firstMatch.frame.size, CGSize(width: 1080, height: 810),
                       "PREMISE: the Screen picker is driven at the owner's landscape size")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let row = rowAboveTheDock(canvas)
        // Five lines 0.006 of the host apart are one solid patch only if the brush is wider than that
        // (4.7 pt on the owner's 810 pt window, 9.5 canvas pixels here): the default is not.
        setBrushSize(app, normalized: CGFloat(24) / 199)
        openColorPanel(app)
        setHexField(app, app.textFields["colorPanel.hexField"], to: "6A6A6A")
        closeColorPanel(app)
        for offset in [-0.012, -0.006, 0, 0.006, 0.012] {
            drawLine(on: canvas, from: CGVector(dx: 0.2, dy: row + offset),
                     to: CGVector(dx: 0.8, dy: row + offset))
        }
        let ungraded = try settled { try effectPatchReds(canvas, x: 0.4...0.6, row: row) }
        XCTAssertGreaterThan(ungraded.count, 100, "PREMISE: the patch contains real screenshot pixels")
        XCTAssertTrue(ungraded.allSatisfy { abs($0 - 106) <= 8 }, "PREMISE: the entire patch is painted grey")
        openLayerPanel(app)
        addEffectLayerFromAddMenu(app)
        app.buttons["layerOptions.blendModeButton"].tap()
        app.buttons["layerOptions.blendMode.dither"].tap()
        closeLayerRail(app)
        let title = app.staticTexts["layerOptions.subMenuTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Dither")
        assertAboveTheDock(app, canvas, dy: row + 0.003, "The Screen picker's measured ink patch")
        let dithered = try settled { try effectPatchReds(canvas, x: 0.4...0.6, row: row) }
        attachScreenshot(XCUIScreen.main, "screen-picker-original-dither-owner-landscape")
        XCTAssertGreaterThan(try XCTUnwrap(dithered.max()) - XCTUnwrap(dithered.min()), 50,
                             "PREMISE: Dither paints a real pattern before the Screen pick")

        app.buttons["effectSettings.screenButton"].tap()
        app.buttons["effectSettings.screen.none"].tap()
        let flat = try settled { try effectPatchReds(canvas, x: 0.4...0.6, row: row) }
        attachScreenshot(XCUIScreen.main, "screen-picker-none-before-history-owner-landscape")
        XCTAssertEqual(title.label, "Posterize")
        XCTAssertLessThan(try XCTUnwrap(flat.max()) - XCTUnwrap(flat.min()), 20, "None removes the drawn screen")
        XCTAssertTrue(flat.allSatisfy { $0 < 200 }, "The flat patch is ink, not exposed white paper")

        // History comes before saving: a later finalizer must not hide a missing picker release.
        app.buttons["sideToolbar.undoButton"].tap()
        let restored = try settled { try effectPatchReds(canvas, x: 0.4...0.6, row: row) }
        attachScreenshot(XCUIScreen.main, "screen-picker-one-undo-restores-dither-owner-landscape")
        XCTAssertEqual(title.label, "Dither", "One Undo must undo this Screen pick, not the earlier catalogue pick")
        XCTAssertGreaterThan(try XCTUnwrap(restored.max()) - XCTUnwrap(restored.min()), 50,
                             "One Undo restores the actual pattern")
        app.buttons["sideToolbar.redoButton"].tap()
        let redone = try settled { try effectPatchReds(canvas, x: 0.4...0.6, row: row) }
        attachScreenshot(XCUIScreen.main, "screen-picker-one-redo-restores-none-owner-landscape")
        XCTAssertEqual(title.label, "Posterize")
        XCTAssertLessThan(try XCTUnwrap(redone.max()) - XCTUnwrap(redone.min()), 20, "Redo restores flat ink")

        saveEditorAndReturnToGallery(app)
        app.terminate()
        app.launchArguments = []
        app.launch()
        let tile = app.staticTexts.matching(NSPredicate(format: "label == %@", "Untitled")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 15))
        tile.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        openLayerPanel(app)
        app.staticTexts["layerPanel.row.1"].tap()
        closeLayerRail(app)
        let reopened = try settled { try effectPatchReds(canvas, x: 0.4...0.6, row: row) }
        attachScreenshot(XCUIScreen.main, "screen-picker-saved-none-reopened-owner-landscape")
        XCTAssertEqual(app.buttons["effectSettings.screenButton"].value as? String, "None")
        XCTAssertLessThan(try XCTUnwrap(reopened.max()) - XCTUnwrap(reopened.min()), 20,
                          "The saved Screen pick remains flat after relaunch")
    }

    func testAnArtistDrawnToneCurvePeakAndTroughStayInsideTheirChosenBounds() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 2048, height: 1024),
                                      orientationBeforeCreatingCanvas: .landscapeLeft))
        XCTAssertEqual(app.windows.firstMatch.frame.size, CGSize(width: 1080, height: 810),
                       "PREMISE: Curves is driven at the owner's landscape size")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let row = rowAboveTheDock(canvas)
        // Five lines 0.006 of the host apart are one solid patch only if the brush is wider than that
        // (4.7 pt on the owner's 810 pt window, 9.5 canvas pixels here): the default is not.
        setBrushSize(app, normalized: CGFloat(24) / 199)
        for (hex, start, end) in [("333333", 0.2, 0.45), ("CCCCCC", 0.55, 0.8)] {
            openColorPanel(app)
            setHexField(app, app.textFields["colorPanel.hexField"], to: hex)
            closeColorPanel(app)
            for offset in [-0.012, -0.006, 0, 0.006, 0.012] {
                drawLine(on: canvas, from: CGVector(dx: start, dy: row + offset),
                         to: CGVector(dx: end, dy: row + offset))
            }
        }
        let originalDark = try settled { try effectPatchReds(canvas, x: 0.3...0.4, row: row) }
        let originalLight = try settled { try effectPatchReds(canvas, x: 0.6...0.7, row: row) }
        XCTAssertGreaterThan(originalDark.count, 100, "PREMISE: the peak-side patch contains real pixels")
        XCTAssertGreaterThan(originalLight.count, 100, "PREMISE: the trough-side patch contains real pixels")
        XCTAssertTrue(originalDark.allSatisfy { abs($0 - 51) <= 6 }, "PREMISE: the peak-side patch is solid 51 grey")
        XCTAssertTrue(originalLight.allSatisfy { abs($0 - 204) <= 6 }, "PREMISE: the trough-side patch is solid 204 grey")
        openLayerPanel(app)
        addEffectLayerFromAddMenu(app)
        app.buttons["layerOptions.blendModeButton"].tap()
        app.buttons["layerOptions.blendMode.curves"].tap()
        closeLayerRail(app)
        let graph = app.otherElements["effectSettings.curveGraph"]
        XCTAssertTrue(graph.waitForExistence(timeout: 5), "The artist can reach the actual curve graph")
        assertAboveTheDock(app, canvas, dy: row + 0.003, "Both graded ink patches")
        graph.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.2)).tap()
        graph.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.8)).tap()
        graph.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.2))
            .press(forDuration: 0.1, thenDragTo: graph.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)))
        graph.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.8))
            .press(forDuration: 0.1, thenDragTo: graph.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)))
        let chosenKnots = graph.value as? String
        XCTAssertEqual(chosenKnots, "0.00,0.00;0.10,0.90;0.90,0.10;1.00,1.00",
                       "PREMISE: real taps and drags placed the intended peak and trough")
        let peakSide = try settled { try effectPatchReds(canvas, x: 0.3...0.4, row: row) }
        let troughSide = try settled { try effectPatchReds(canvas, x: 0.6...0.7, row: row) }
        attachScreenshot(XCUIScreen.main, "curve-artist-peak-and-trough-drawn-owner-landscape")
        XCTAssertTrue(peakSide.allSatisfy { (26...233).contains($0) }, "Drawn ink must not overshoot the .9 peak")
        XCTAssertTrue(troughSide.allSatisfy { (23...230).contains($0) }, "Drawn ink must not undershoot the .1 trough")
        XCTAssertGreaterThan(try XCTUnwrap(peakSide.min()), 180, "The curve actually grades the dark ink")
        XCTAssertLessThan(try XCTUnwrap(troughSide.max()), 70, "The curve actually grades the light ink")
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertNotEqual(graph.value as? String, chosenKnots, "One Undo takes back the last actual handle drag")
        app.buttons["sideToolbar.redoButton"].tap()
        XCTAssertEqual(graph.value as? String, chosenKnots, "Redo restores the artist's exact knots")
        let redonePeak = try settled { try effectPatchReds(canvas, x: 0.3...0.4, row: row) }
        let redoneTrough = try settled { try effectPatchReds(canvas, x: 0.6...0.7, row: row) }
        attachScreenshot(XCUIScreen.main, "curve-artist-peak-and-trough-redone-owner-landscape")
        XCTAssertEqual(redonePeak, peakSide, "Redo restores the drawn peak-side ink")
        XCTAssertEqual(redoneTrough, troughSide, "Redo restores the drawn trough-side ink")
    }

    /// **TODO (60), cold start: Dither is reachable from the menu, shows its Screen Strength slider,
    /// and actually breaks a flat stroke into a pattern — the same claim
    /// `RecolorEffectLogicTests`-style model tests make, driven through the real app.** `0x6A6A6A`
    /// is chosen so `Posterize`'s own quantizer (`levels: 4`, the catalogue's default) lands the value
    /// safely mid-step rather than on a step boundary — `c·3 ≈ 1.25`, a quarter of the way between two
    /// integers in either direction — so a flat `Posterize` reads one level everywhere and the ordered
    /// screen's ±0.47-wide swing around 0.5 still crosses into the next one for roughly half the
    /// dither matrix. See `Effect.Posterize`'s doc for the formula this arithmetic is checking.
    func testPickingDitherRevealsItsControlsAndBreaksAFlatGreyIntoAPattern() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let colorButton = app.buttons["toolbar.colorButton"]
        XCTAssertTrue(colorButton.waitForExistence(timeout: 5))
        colorButton.tap()
        let brushHex = app.textFields["colorPanel.hexField"]
        XCTAssertTrue(brushHex.waitForExistence(timeout: 5))
        setHexField(app, brushHex, to: "6A6A6A")
        colorButton.tap()

        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        // Several parallel strokes rather than one, so the painted band's width is this test's own
        // to name rather than a guess about the default brush's — a single line left the sampled
        // patch straddling the stroke's edge and picking up white paper (255) alongside the ink,
        // which mutation testing caught as a fixture premise failure rather than a real dither defect.
        // Rows 0.22–0.34 and read at 0.26–0.30: the effect cards stand from host row ~0.4–0.49 on a landscape iPad.
        for dy in stride(from: 0.22, through: 0.34, by: 0.02) {
            drawLine(on: canvas, from: CGVector(dx: 0.2, dy: dy), to: CGVector(dx: 0.8, dy: dy))
        }

        openLayerPanel(app)
        addEffectLayerFromAddMenu(app)
        app.buttons["layerOptions.blendModeButton"].tap()
        let posterizeItem = app.buttons["layerOptions.blendMode.posterize"]
        XCTAssertTrue(posterizeItem.waitForExistence(timeout: 5), "The menu should list Posterize")
        posterizeItem.tap()
        app.buttons["layerOptions.close"].tap()
        openLayerPanel(app)
        let flat = try settled { try inkRedValues(canvas, dxRange: 0.3...0.7, dyRange: 0.26...0.30) }
        attachScreenshot(app, "posterize-flat")

        openLayerPanel(app)
        app.staticTexts["layerPanel.row.1"].tap()
        app.buttons["layerOptions.blendModeButton"].tap()
        let ditherItem = app.buttons["layerOptions.blendMode.dither"]
        XCTAssertTrue(ditherItem.waitForExistence(timeout: 5), "The menu should list Dither")
        ditherItem.tap()

        let strengthSlider = app.sliders["effectSettings.screenStrength"]
        XCTAssertTrue(strengthSlider.waitForExistence(timeout: 5),
                      "Dither's Screen Strength slider did not open — the artist cannot reach it")
        app.buttons["layerOptions.close"].tap()
        openLayerPanel(app)
        let dithered = try settled { try inkRedValues(canvas, dxRange: 0.3...0.7, dyRange: 0.26...0.30) }
        attachScreenshot(app, "posterize-dithered")

        XCTAssertGreaterThan(flat.count, 10, "Fixture premise: the patch must be mostly ink. Got \(flat)")
        XCTAssertGreaterThan(dithered.count, 10, "Fixture premise: the patch must be mostly ink. Got \(dithered)")

        // **Range, not exact uniformity** — the anti-aliased seam between painted passes and the
        // screenshot's own resampling both add a few bytes of noise even where every sample is ink
        // (measured: an 89–92 spread under plain Posterize on this fixture), so requiring one exact
        // value is a claim about the compositing pipeline this test does not need to make. A dither
        // pattern crosses a whole quantizer step — about 85 of 255 here — which dwarfs that noise by
        // an order of magnitude, so the two are still unmistakable apart.
        let flatRange = Int(flat.max()!) - Int(flat.min()!)
        let ditheredRange = Int(dithered.max()!) - Int(dithered.min()!)
        XCTAssertLessThan(flatRange, 20,
                          "A flat Posterize patch should read as one level plus noise. Got \(flat)")
        XCTAssertGreaterThan(ditheredRange, flatRange + 30, """
            Dither must break the same flat grey across a wider spread than Posterize's own noise. \
            Posterize range \(flatRange) (\(flat)), Dither range \(ditheredRange) (\(dithered)).
            """)
    }

    /// **TODO (65), cold start: Hue Colorize is a toggle on the single HSV Shift menu entry, not a
    /// second row.** The owner: *"I'm not sure why HSV Shift and Hue Colorize are two different
    /// options. Make them one with just a toggle (toggle is already implemented)."* — so this test
    /// picks HSV Shift, flips the Colorize toggle that was already there, and pins the two claims
    /// that make the merge real rather than cosmetic: the second menu row is gone, and a colorized
    /// effect still ticks the one row that remains (`EffectCatalog.isCurrent`'s special case for
    /// `.hsvShift` — see its own doc). The rest is `testReachingHueColorizeFromAFreshDocumentChanged
    /// TheStrokesHue`'s original claim, unchanged: Hue/Saturation are reachable and dragging Hue
    /// actually changes the colour a grey stroke takes on. Grey rather than black or white so
    /// `EffectReference`'s colorize branch has a non-degenerate `Lum` to preserve —
    /// `Effect.HSVShift.colorize`'s doc names why the two extremes are special cases. −180° and 0°
    /// are chosen for maximum contrast on the "redness" readout `maxRedness` already uses for Bloom
    /// above: −180°≡180° is cyan-ish (green+blue, low R−G) and 0° is red (high R−G).
    func testHueColorizeIsAToggleOnTheSingleHSVShiftMenuEntryAndChangesTheStrokesHue() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let colorButton = app.buttons["toolbar.colorButton"]
        XCTAssertTrue(colorButton.waitForExistence(timeout: 5))
        colorButton.tap()
        let brushHex = app.textFields["colorPanel.hexField"]
        XCTAssertTrue(brushHex.waitForExistence(timeout: 5))
        setHexField(app, brushHex, to: "808080")
        colorButton.tap()

        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        drawLine(on: canvas, from: CGVector(dx: 0.3, dy: 0.25), to: CGVector(dx: 0.7, dy: 0.25))   // above the HSV card (top ~0.35 on a landscape iPad)

        openLayerPanel(app)
        addEffectLayerFromAddMenu(app)
        app.buttons["layerOptions.blendModeButton"].tap()
        XCTAssertFalse(app.buttons["layerOptions.blendMode.huecolorize"].exists,
                       "TODO (65): Hue Colorize must no longer be a separate menu entry")
        let hsvShiftItem = app.buttons["layerOptions.blendMode.hsvshift"]
        XCTAssertTrue(hsvShiftItem.waitForExistence(timeout: 5), "The menu should list HSV Shift")
        hsvShiftItem.tap()

        let title = app.staticTexts["layerOptions.subMenuTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The effect bar is up")
        XCTAssertEqual(title.label, "HSV Shift", "Picking the merged entry must land on the shift, not the colorize, reading")
        let hueSlider = app.sliders["effectSettings.hue"]
        XCTAssertTrue(hueSlider.waitForExistence(timeout: 5),
                      "HSV Shift's Hue slider did not open — the artist cannot reach it")
        XCTAssertTrue(app.sliders["effectSettings.saturation"].exists, "…nor Saturation")
        let colorizeToggle = app.switches["effectSettings.colorize"]
        XCTAssertTrue(colorizeToggle.exists, "…nor the Colorize toggle the owner said was already there")
        XCTAssertEqual(colorizeToggle.value as? String, "0", "HSV Shift's own identity has Colorize off")

        // The toggle, not the label — a SwiftUI `Toggle`'s label does not flip it (`LayerUITests`'
        // own finding).
        colorizeToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(colorizeToggle.value as? String, "1", "The toggle is what turns Colorize on now")
        XCTAssertEqual(title.label, "Hue Colorize", "The settings bar's own title still says which mode is live")

        // Back to the Blend Mode menu: re-picking the one HSV Shift row while colorized must be the
        // no-op `EffectCatalog.resolve` promises, not a reset to the shift identity — which is the
        // behavioural proof that `isCurrent` ticks that row for a colorized effect too (its doc
        // argues this; nothing here reaches the checkmark glyph itself —
        // `tools/check-ui-identifiers.py`'s rule). Were `isCurrent` still keyed on `displayName`
        // alone, a colorized effect would read as *not* current, and re-picking the row would
        // `resolve` to the bare prototype and silently turn Colorize back off.
        // `toolbar.layersButton` toggles `activePanel`, and closing the settings bar leaves the
        // layers panel itself open (`onClose: { layerOptionsID = nil }` never touches it) — so this
        // is `close, then reopen`, the same two-call shape the reachability test below already uses.
        app.buttons["layerOptions.close"].tap()
        openLayerPanel(app)
        openLayerPanel(app)
        app.staticTexts["layerPanel.row.1"].tap()
        app.buttons["layerOptions.blendModeButton"].tap()
        XCTAssertFalse(app.buttons["layerOptions.blendMode.huecolorize"].exists,
                       "A colorized effect must not resurrect a second menu entry")
        // The same lazily-realised menu as above: a row past the blend-mode groups and their
        // headers is not in the tree until the menu is scrolled to it, so a bare
        // `waitForExistence` here read as "the entry vanished" when it was merely off-screen.
        let hsvShiftRow = app.buttons["layerOptions.blendMode.hsvshift"]
        XCTAssertTrue(hsvShiftRow.waitForExistence(timeout: 5),
                      "The merged HSV Shift entry must still be in the menu while colorized")
        hsvShiftRow.tap()
        XCTAssertEqual(colorizeToggle.value as? String, "1",
                       "Re-picking the one HSV Shift row while colorized must not reset Colorize off")

        hueSlider.adjust(toNormalizedSliderPosition: 0.0)   // −180°, cyan-ish
        app.buttons["layerOptions.close"].tap()
        openLayerPanel(app)
        let cyanish = try settled { try maxRedness(canvas, dx: 0.5, dyRange: 0.2...0.3) }
        attachScreenshot(app, "hue-colorize-cyan")

        openLayerPanel(app)
        app.staticTexts["layerPanel.row.1"].tap()
        XCTAssertTrue(hueSlider.waitForExistence(timeout: 5), "Reopening should show the same Hue slider")
        // 0°, red — and ±0.1 of the track is ±36°, where red − green is still above 100 (yellow, at 58°,
        // reads 9).
        adjustSlider(hueSlider, to: 0.5, tolerance: 0.1)
        app.buttons["layerOptions.close"].tap()
        openLayerPanel(app)
        let reddish = try settled { try maxRedness(canvas, dx: 0.5, dyRange: 0.2...0.3) }
        attachScreenshot(app, "hue-colorize-red")

        XCTAssertGreaterThan(reddish, cyanish + 15, """
            Dragging Hue Colorize's Hue slider from −180° to 0° must change the colour it paints. \
            Cyan-ish reading \(cyanish), red reading \(reddish) — close readings mean the slider is \
            not reaching the render.
            """)
    }
}
