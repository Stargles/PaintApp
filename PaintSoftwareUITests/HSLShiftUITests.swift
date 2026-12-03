import XCTest

/// TODO 19 — *"theres an hsv but no hsl so add that"*. HSL Shift is the HSV Shift family's second colour
/// model, picked from the same menu, on an adjustment (value) layer and on an effect vector layer.
///
/// **What tells HSL from HSV on screen: lightness.** A pure green band at Lightness 1.5 (the slider's
/// 0…2 travel, identity 1, above 1 toward white): HSL lifts it toward white — red and blue come up to
/// about 128 — where HSV's Value is already at its ceiling for a pure green and leaves it exactly
/// green. So a drawn pixel with red and blue well off zero is HSL's answer and cannot be HSV's.
final class HSLShiftUITests: PaintUITestCase {

    private func setLightness(_ app: XCUIApplication, normalized: CGFloat) {
        let slider = app.sliders["effectSettings.value"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "HSL Shift's Lightness slider (effectSettings.value)")
        slider.adjust(toNormalizedSliderPosition: normalized)
    }

    private func pixel(_ canvas: XCUIElement, dx: Double, dy: Double) throws -> RGB {
        let p = try pixelProbe(canvas)(dx, dy)
        return RGB(r: Int(p.r), g: Int(p.g), b: Int(p.b))
    }

    /// Reads `dx, dy` until `isLifted` holds or the deadline passes (a bake or a slider write is async).
    private func waitForLift(_ canvas: XCUIElement, dx: Double, dy: Double) throws -> RGB {
        var read = try pixel(canvas, dx: dx, dy: dy)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && !read.isLifted {
            usleep(250_000)
            read = try pixel(canvas, dx: dx, dy: dy)
        }
        return read
    }

    /// **Adjustment layer, cold start**: a green band on the first layer, a value layer above it set to
    /// HSL Shift from its Blend Mode menu, Lightness dragged up. The band turns light green (HSL), not
    /// pure green (what HSV would leave); the paper stays white.
    func testHSLShiftOnAnAdjustmentLayerLiftsPureGreenTowardWhite() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 1080, height: 810), orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 1080×810 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "The canvas host")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height, "PREMISE: the app is up in landscape: \(window)")
        let cy = rowAboveTheDock(canvas)

        setBrushColor(app, hex: "00FF00")
        setBrushSize(app, normalized: 0.9)
        drawLine(on: canvas, from: CGVector(dx: 0.15, dy: cy), to: CGVector(dx: 0.85, dy: cy))
        XCTAssertTrue(waitUntilFilled(canvas, dx: 0.5, dy: cy), "The band landed")

        openLayerPanel(app)
        addEffectLayerFromAddMenu(app, slug: "hslshift")
        let title = app.staticTexts["layerOptions.subMenuTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The effect bar is up")
        closeLayerRail(app)
        XCTAssertEqual(title.label, "HSL Shift")
        XCTAssertTrue(app.staticTexts["Lightness"].exists, "The third knob is labelled Lightness, not Value")

        // Identity first: the band is as drawn.
        let before = try pixel(canvas, dx: 0.5, dy: cy)
        XCTAssertTrue(before.isPureGreen, "PREMISE: at the identity the band is pure green: \(before)")

        setLightness(app, normalized: 0.75)
        let after = try waitForLift(canvas, dx: 0.5, dy: cy)
        attachScreenshot(app, "hsl-adjustment-lightness-up")
        XCTAssertTrue(after.isLifted, "HSL lightness up lifts pure green toward white (HSV would leave it green): \(after)")
        XCTAssertGreaterThan(after.g, 200, "Green stays the strongest channel: \(after)")
    }

    /// **Effect vector layer, cold start**: a green band on a raster layer, a vector layer above it set to
    /// HSL Shift, Lightness up, a stroke across the band. Under the stroke the band is light green; beside
    /// it, pure green; and the stroke's own red ink is never drawn once its bake lands.
    func testHSLShiftOnAnEffectVectorLayerGradesOnlyUnderTheStroke() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 1080, height: 810), orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 1080×810 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "The canvas host")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height, "PREMISE: the app is up in landscape: \(window)")
        let cy = rowAboveTheDock(canvas)

        addRasterLayer(app)
        setBrushColor(app, hex: "00FF00")
        setBrushSize(app, normalized: 0.9)
        drawLine(on: canvas, from: CGVector(dx: 0.15, dy: cy), to: CGVector(dx: 0.85, dy: cy))
        XCTAssertTrue(waitUntilFilled(canvas, dx: 0.5, dy: cy), "The band landed")

        addVectorLayer(app)
        openLayerPanel(app)
        let row = app.staticTexts["layerPanel.row.2"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The vector layer landed above the band")
        row.tap()
        let modeButton = app.buttons["layerOptions.blendModeButton"]
        XCTAssertTrue(modeButton.waitForExistence(timeout: 5), "The vector layer's options offer Blend Mode")
        let item = app.buttons["layerOptions.blendMode.hslshift"]
        let menuDeadline = Date().addingTimeInterval(10)
        repeat {
            if modeButton.isHittable { modeButton.tap() }
        } while !item.waitForExistence(timeout: 2) && Date() < menuDeadline
        XCTAssertTrue(item.exists, "A vector layer's Blend Mode menu lists HSL Shift")
        item.tap()
        let title = app.staticTexts["layerOptions.subMenuTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The effect bar is up")
        closeLayerRail(app)
        XCTAssertEqual(title.label, "HSL Shift")
        setLightness(app, normalized: 0.75)

        setBrushColor(app, hex: "FF0000")
        drawLine(on: canvas, from: CGVector(dx: 0.4, dy: cy - 0.12), to: CGVector(dx: 0.4, dy: cy + 0.12))
        let under = try waitForLift(canvas, dx: 0.4, dy: cy)
        attachScreenshot(app, "hsl-vector-under-stroke")
        let beside = try pixel(canvas, dx: 0.6, dy: cy)
        XCTAssertTrue(under.isLifted, "Under the stroke the band is lifted toward white by HSL: \(under)")
        XCTAssertTrue(beside.isPureGreen, "Beside the stroke the band is untouched: \(beside)")
        XCTAssertFalse(under.r > 150 && under.g < 100, "The stroke's own red ink is never drawn: \(under)")
    }
}

private extension PaintUITestCase.RGB {
    var isPureGreen: Bool { g > 200 && r < 60 && b < 60 }
    /// HSL's answer at Lightness ≈ 1.5 on pure green: about (128, 255, 128). HSV leaves r and b at 0.
    var isLifted: Bool { g > 200 && r > 70 && b > 70 }
}
