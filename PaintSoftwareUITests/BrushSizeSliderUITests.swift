import XCTest

/// **Cold-start reachability for the brush/eraser size/opacity percentage readouts** — TODO item
/// (79), and CLAUDE.md's rule that a model change is not finished until something is driven and
/// looked at: a green `BrushSizePercentLogicTests` proves the log curve's arithmetic and nothing about
/// whether the artist can see a percentage, whether it stays off the screen until they ask for it
/// (79b), whether lifting a finger actually takes it away again (79c), or whether dragging the rail's
/// slider still draws a bigger stroke.
///
/// From the gallery: New Canvas → Create (2048×2048, TODO (79)'s canvas for "100% is the shorter
/// side") lands on the brush tool by default, so the rail's Size/Opacity sliders are on screen with no
/// further navigation.
final class BrushSizeSliderUITests: PaintUITestCase {

    /// The rail's Size/Opacity sliders are a `Slider` rotated **-90°** (`SideToolbar.VerticalSlider`),
    /// and two things had to be found by actually driving one rather than assumed:
    /// `XCUIElement.adjust(toNormalizedSliderPosition:)` does not move it, and neither does a touch
    /// starting from the middle of its frame — a SwiftUI `Slider`'s drag gesture only engages when the
    /// touch-down lands on (or very near) the thumb itself, not anywhere on the track the way a
    /// `UISlider` tap-to-jump would. `sizeSlider.frame` printed from inside a running test confirmed
    /// the frame itself is already the correct rotated (tall, narrow) rectangle, so the miss was never
    /// about coordinates being wrong — it was about starting from a point with no thumb under it. Both
    /// facts came from a debug test that dumped the frame and tried several gestures on the simulator
    /// before this helper was written — CLAUDE.md's "drive it and look" applied to the harness itself.
    ///
    /// So every caller must say where the thumb **already is** (`from`) as well as where it should end
    /// up (`to`), both normalized dy in the rotated frame: **0 is the visual top** (maximum — the
    /// rotation swaps what a plain horizontal `Slider` would call trailing for visual top) and **1 is
    /// the bottom** (minimum).
    private func dragVerticalSlider(_ slider: XCUIElement, fromNormalizedDy from: CGFloat, toNormalizedDy to: CGFloat,
                                    hold: TimeInterval = 0.3) {
        let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
        let end = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to))
        start.press(forDuration: 0.4, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: hold)
    }

    /// **TODO (144): the left rail is slim, and everything on it still fits.** The owner: *"The left
    /// side menu (with the size, opacity adjusters) I think could be made a lot slimmer for more space
    /// efficiency."*
    ///
    /// The rail's width is read off the canvas, which begins where the rail ends (the 12 points of
    /// padding before it included), so it is how much of the screen the rail actually takes. It was 76
    /// points; the cap below is the 44-point rail and that padding with a point or two of slack. A rail
    /// that narrow is only a gain if nothing on it is cut off, so every control and caption is
    /// asserted to lie inside it — on the brush's two sliders and, with three captions to fit in the
    /// width, on the fill tool's three.
    func testTheRailIsSlimAndEveryControlOnItStillFitsInside() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        let railRight = canvas.frame.minX
        XCTAssertLessThanOrEqual(railRight, 58, "the rail and its padding take \(railRight) points; it took 76")
        XCTAssertGreaterThan(railRight, 40, "PREMISE: there is a rail at all")

        func assertInsideTheRail(_ element: XCUIElement, _ what: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(element.waitForExistence(timeout: 5), "\(what) is on the rail", file: file, line: line)
            XCTAssertGreaterThanOrEqual(element.frame.minX, 0, "\(what) is cut off on the left", file: file, line: line)
            XCTAssertLessThanOrEqual(element.frame.maxX, railRight + 0.5,
                                     "\(what) is wider than the rail: it ends at \(element.frame.maxX), the rail at \(railRight)",
                                     file: file, line: line)
        }
        for identifier in ["sideToolbar.brushSizeSlider", "sideToolbar.brushOpacitySlider"] {
            let slider = app.sliders[identifier]
            assertInsideTheRail(slider, identifier)
            XCTAssertGreaterThanOrEqual(slider.frame.height, 100,
                                        "\(identifier) keeps a long track to drag along")
            XCTAssertTrue(slider.isHittable, "\(identifier) can be touched")
            assertInsideTheRail(app.staticTexts["\(identifier).caption"], "\(identifier)'s caption")
        }
        assertInsideTheRail(app.buttons["sideToolbar.eyedropperButton"], "the eyedropper")
        assertInsideTheRail(app.buttons["sideToolbar.undoButton"], "Undo")
        assertInsideTheRail(app.buttons["sideToolbar.redoButton"], "Redo")
        attachScreenshot(app, "rail-brush")

        app.buttons["toolbar.fillButton"].tap()
        for identifier in ["sideToolbar.gapClosingSlider", "sideToolbar.thresholdSlider", "sideToolbar.edgeOverlapSlider"] {
            assertInsideTheRail(app.sliders[identifier], identifier)
            XCTAssertTrue(app.sliders[identifier].isHittable, "\(identifier) can be touched")
            assertInsideTheRail(app.staticTexts["\(identifier).caption"], "\(identifier)'s caption")
        }
        attachScreenshot(app, "rail-fill")
    }

    /// **TODO (79)(b): no permanent percentage badge exists at rest, on either tool's sliders.** The
    /// rail used to overlay one on the brush's own Size/Opacity icons at all times; now the plain
    /// "Size"/"Opacity" captions are what is on screen with no finger down, on the brush *and* the
    /// eraser (which never had a badge to begin with, but is checked anyway since TODO (79)(a) gave
    /// it the same curve and the same pop-up).
    func testNoPercentageBadgeIsPermanentAtRestOnEitherToolsSliders() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "Gallery → New Canvas → Create must land in the editor")

        let sizeSlider = app.sliders["sideToolbar.brushSizeSlider"]
        XCTAssertTrue(sizeSlider.waitForExistence(timeout: 5), "the brush tool is the default, so its slider is up with no extra tap")
        XCTAssertFalse(app.otherElements["sideToolbar.brushSizeReadout"].exists, "the permanent badge is gone")
        XCTAssertFalse(app.otherElements["sideToolbar.brushOpacityReadout"].exists, "…on Opacity too")
        XCTAssertEqual(app.staticTexts["sideToolbar.brushSizeSlider.caption"].label, "Size")
        XCTAssertEqual(app.staticTexts["sideToolbar.brushOpacitySlider.caption"].label, "Opacity")
        XCTAssertFalse(app.otherElements["sideToolbar.brushSizeSlider.percent"].exists,
                       "the pop-up's own percent element does not exist at all while nothing is held")

        app.buttons["toolbar.eraserButton"].tap()
        let eraserSizeSlider = app.sliders["sideToolbar.eraserSizeSlider"]
        XCTAssertTrue(eraserSizeSlider.waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["sideToolbar.eraserSizeSlider.percent"].exists)
        XCTAssertFalse(app.otherElements["sideToolbar.eraserOpacitySlider.percent"].exists)
        XCTAssertEqual(app.staticTexts["sideToolbar.eraserSizeSlider.caption"].label, "Size")
        XCTAssertEqual(app.staticTexts["sideToolbar.eraserOpacitySlider.caption"].label, "Opacity")

        attachScreenshot(app, "1-no-badges-at-rest")
    }

    /// Dragging the Size slider to each end must raise the real-size pop-up (and, inside it, the
    /// percent — TODO (79)(b)) and clear both again on lift, at *both* the floor and the ceiling —
    /// not only somewhere in the middle.
    ///
    /// **Read with the outlived counter, not a live query.** `ToolsAndSelectionUITests`'
    /// `testPressingTheBrushSizeSliderRaisesTheRealSizeStampPreview` already established why:
    /// `press(forDuration:thenDragTo:…)` is one synchronous call with no gap in this thread's own
    /// control flow to slot a query into, and — measured here directly — querying the element tree
    /// from a *second* thread while the first is still inside that call does not merely fail to see
    /// the pop-up, it crashes the whole test runner (`XCActivityRecord` assertion, "Activity cannot
    /// be used after its scope has completed"). `SizePreviewRaiseCount` is what survives the gesture
    /// to be read afterward, exactly as it does for the brush editor's own Size slider; the exact
    /// percentage text at each end is `BrushSizePercentLogicTests`' job, not this one's.
    func testDraggingTheSizeSliderToEachEndRaisesThePopUpAndClearsItOnLift() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let sizeSlider = app.sliders["sideToolbar.brushSizeSlider"]
        XCTAssertTrue(sizeSlider.waitForExistence(timeout: 5))
        let raiseCount = app.staticTexts["sizePreview.raiseCount"]
        XCTAssertTrue(raiseCount.waitForExistence(timeout: 5))
        let percent = app.otherElements["sideToolbar.brushSizeSlider.percent"]
        let window = app.otherElements["sizePreview.window"]

        // The default (5pt / 2048pt = 0.2%) sits near, not exactly at, the bottom edge — close enough
        // for the drag's touch-down to land on the thumb (see `dragVerticalSlider`'s doc comment).
        var before = Int(raiseCount.label) ?? -1
        dragVerticalSlider(sizeSlider, fromNormalizedDy: 1.0, toNormalizedDy: 0.0)
        XCTAssertGreaterThan(Int(raiseCount.label) ?? -1, before, "dragging to the top raised the pop-up")
        XCTAssertFalse(percent.exists, "…and lifting takes the percent away again")
        XCTAssertFalse(window.exists, "…and the pop-up with it")

        // `fromNormalizedDy: 0.02` rather than the exact `0.0` the thumb is actually sitting at: a
        // touch-down exactly on the frame's own top edge missed in practice (measured by running this
        // test before this two-point inset existed), where the same edge as a *destination* did not —
        // the concern is specific to where a gesture's touch-down lands, not where it ends.
        before = Int(raiseCount.label) ?? -1
        dragVerticalSlider(sizeSlider, fromNormalizedDy: 0.02, toNormalizedDy: 1.0)
        XCTAssertGreaterThan(Int(raiseCount.label) ?? -1, before, "dragging to the bottom raised it again")
        XCTAssertFalse(percent.exists, "…and lifting takes it away at the floor too")
        XCTAssertFalse(window.exists)

        attachScreenshot(app, "2-size-slider-at-its-floor")
    }

    /// **TODO (194): the slider's bottom is one pixel, and the pop-up says so.** Drag the rail's Size to its
    /// floor on the 2048² canvas and hold: the screen read mid-hold shows the pop-up (attached — it reads
    /// "1 px", not "0.0%"); a stroke is drawn at that size; and the brush editor, opened on the same
    /// size, reads 1 — the old 0.1% floor read 2 here. The editor's own range starts at the same pixel.
    func testTheSizeSliderFloorIsOnePixelAndTheEditorAgrees() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let sizeSlider = app.sliders["sideToolbar.brushSizeSlider"]
        XCTAssertTrue(sizeSlider.waitForExistence(timeout: 5))

        // `adjustSlider` walks the thumb to the true bottom (a plain drag from the default's place answers
        // only part of the finger's travel and stops short); the next press then starts on the thumb,
        // which at the bottom is centred one thumb-inset above the frame's lower edge, and holds there.
        adjustSlider(sizeSlider, to: 0, tolerance: 0.01)
        let thumbAtFloor = 1 - 18 / sizeSlider.frame.height
        var shots: [(finished: CFAbsoluteTime, screenshot: XCUIScreenshot)] = []
        let sampler = MidGestureSampler(points: [], interval: 0.3) { sample, shot in
            shots.append((sample.finished, shot))
        }
        sampler.start()
        dragVerticalSlider(sizeSlider, fromNormalizedDy: thumbAtFloor, toNormalizedDy: 1.0, hold: 4)
        let returned = CFAbsoluteTimeGetCurrent()
        _ = sampler.stop()
        let held = try XCTUnwrap(shots.last { $0.finished < returned - 2.0 },
                                 "a screen read with the finger still down")
        let attachment = XCTAttachment(screenshot: held.screenshot)
        attachment.name = "brush-size-floor-popup-held"
        attachment.lifetime = .keepAlways
        add(attachment)

        dragOnCanvas(app, from: CGVector(dx: 0.3, dy: 0.5), to: CGVector(dx: 0.7, dy: 0.5))
        attachScreenshot(app, "brush-size-floor-one-pixel-stroke")

        openBrushEditor(app)
        let value = app.staticTexts["brushPanel.sizeSlider.value"]
        XCTAssertTrue(value.waitForExistence(timeout: 5), "the editor prints the brush's size")
        XCTAssertEqual(value.label, "1", "the rail's bottom is one pixel of the 2048² canvas")
        closeBrushEditor(app)
    }

    /// **TODO (79)(b)+(c), and the task's own repro shape**: drag the eraser's Size slider — reachable
    /// at all only because (79)(a) gave the eraser the brush's own curve and preview — and the
    /// pop-up (with the percent inside it) must clear on lift, exactly as the brush's own does.
    /// `testDraggingTheSizeSliderToEachEndRaisesThePopUpAndClearsItOnLift`'s doc comment has the full
    /// account of why this reads the outlived raise counter rather than the live element tree.
    func testDraggingTheErasersSizeSliderRaisesThePopUpAndClearsItOnLift() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        app.buttons["toolbar.eraserButton"].tap()
        let eraserSizeSlider = app.sliders["sideToolbar.eraserSizeSlider"]
        XCTAssertTrue(eraserSizeSlider.waitForExistence(timeout: 5))
        let raiseCount = app.staticTexts["sizePreview.raiseCount"]
        XCTAssertTrue(raiseCount.waitForExistence(timeout: 5))

        let percent = app.otherElements["sideToolbar.eraserSizeSlider.percent"]
        let window = app.otherElements["sizePreview.window"]
        XCTAssertFalse(percent.exists, "PREMISE: nothing is held yet")
        XCTAssertFalse(window.exists)

        let before = Int(raiseCount.label) ?? -1
        dragVerticalSlider(eraserSizeSlider, fromNormalizedDy: 1.0, toNormalizedDy: 0.3)

        XCTAssertGreaterThan(Int(raiseCount.label) ?? -1, before,
                             "holding the eraser's own Size slider must raise the pop-up too")
        XCTAssertFalse(percent.exists, "TODO (79)(c): lifting must take the percent away…")
        XCTAssertFalse(window.exists, "…and the pop-up with it — neither may strand on screen")

        attachScreenshot(app, "3-eraser-percent-gone-after-lift")
    }

    /// **What actually gets drawn, not only the number in the badge.** A hairline at the slider's
    /// floor leaves a point 40pt away untouched; a stroke at the slider's ceiling — a brush as wide
    /// as the whole 2048pt canvas is short — reaches the same point easily. If the slider only moved
    /// a label and never touched `brushSize`, this is the assertion that would catch it.
    func testTheDrawnStrokeGetsVisiblyThickerAtTheTopOfTheSliderThanAtTheBottom() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let sizeSlider = app.sliders["sideToolbar.brushSizeSlider"]
        XCTAssertTrue(sizeSlider.waitForExistence(timeout: 5))

        // A point offset from the stroke's own line, close enough that even a fairly small brush at
        // the low end of the log curve should still miss it, far enough that the near-100%-of-canvas
        // brush at the top certainly will not.
        let offPoint = CGVector(dx: 0.5, dy: 0.52)

        adjustSlider(sizeSlider, to: 0, tolerance: 0.02)
        dragOnCanvas(app, from: CGVector(dx: 0.3, dy: 0.5), to: CGVector(dx: 0.7, dy: 0.5))
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, dx: offPoint.dx, dy: offPoint.dy)),
                     "a hairline at the slider's floor should not reach 2% of the canvas away from its own line")

        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(waitUntilBlank(canvas, dx: offPoint.dx, dy: offPoint.dy), "PREMISE: undo cleared the hairline")

        adjustSlider(sizeSlider, to: 1, tolerance: 0.02)
        dragOnCanvas(app, from: CGVector(dx: 0.3, dy: 0.5), to: CGVector(dx: 0.7, dy: 0.5))
        XCTAssertFalse(isWhitish(rgbaPixel(of: canvas, dx: offPoint.dx, dy: offPoint.dy)),
                       "a brush as wide as the canvas is short must ink a point 2% away from its line")

        attachScreenshot(app, "3-a-canvas-wide-stroke-at-100-percent")
    }

    // MARK: - TODO (79)(c)'s own repro: not attempted here, and why

    // The owner's bug is a second touch (a Pencil stroke on the canvas) interrupting a held rail
    // slider. XCUITest cannot synthesise a Pencil at all, and a stand-in second *finger* fares no
    // better: two concurrently-injected gestures need two threads each driving an `XCUIElement`
    // interaction, and MEASURED directly (an earlier version of this file), that crashes the whole
    // test runner — `XCActivityRecord` assertion, "Activity cannot be used after its scope has
    // completed" — not merely fails to reproduce the bug. `PaintUITestCase.MidGestureSampler`'s
    // own concurrent-thread technique is safe only because it reads `XCUIScreen.main.screenshot()`,
    // which touches the device rather than an element; nothing in this app's XCUITest surface offers
    // an equivalent safe way to *inject* a second touch. The fix is proven instead by
    // `BrushEngineLogicTests.testSizePreviewClearsOnABareFalseWithNoPrecedingDragOrRepeatedTrue` (the
    // state machine's contract) and by the two tests above (that lifting a normal, uninterrupted hold
    // always clears the indicator) — see the task report for the full account.
}
