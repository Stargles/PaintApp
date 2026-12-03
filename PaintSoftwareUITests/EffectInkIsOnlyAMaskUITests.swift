import XCTest

/// TODO (17) — *"the stuff on the hsv layer acts as a mask for where the effect gets applied … sometimes
/// … it just plainly overlays what is on the layer on top"*. On a vector layer carrying an effect the ink
/// is **only** the mask of where the effect applies (EFFECT_BACKDROP.md §2.4): never drawn as ink, for
/// every effect and every setting — an identity setting such as hue 0 grades nothing, it does not show
/// the ink.
///
/// The cause was not the hue: the active layer's host drew its ink plain whenever the canvas was on an
/// edit's live picture (a stroke on the layer, a slider tick) until that edit's bake landed — on the
/// owner's iPad, seconds. `-uiTestSlowBakeMillis` holds that window open the way the iPad does, so the
/// screenshots below are taken inside it.
final class EffectInkIsOnlyAMaskUITests: PaintUITestCase {

    /// One screenshot: the column under the stroke at `dx`, through the band and the paper about it.
    private func column(_ canvas: XCUIElement, dx: Double, about cy: Double) throws -> [RGB] {
        let probe = try pixelProbe(canvas)
        return stride(from: cy - 0.12, through: cy + 0.12, by: 0.01).map {
            let p = probe(dx, $0)
            return RGB(r: Int(p.r), g: Int(p.g), b: Int(p.b))
        }
    }

    /// Screenshots of the column for `seconds` from now — the window an edit's bake takes to land —
    /// failing on any that shows the ink's red, and answering the last.
    @discardableResult
    private func neverShowsTheInk(_ canvas: XCUIElement, dx: Double, about cy: Double, for seconds: TimeInterval,
                                  _ what: String, line: UInt = #line) throws -> [RGB] {
        let deadline = Date().addingTimeInterval(seconds)
        var last: [RGB] = []
        var reads = 0
        repeat {
            last = try column(canvas, dx: dx, about: cy)
            reads += 1
            XCTAssertFalse(last.contains(where: \.isInkRed), "\(what): the ink is drawn on the canvas (read \(reads)): \(last)",
                           line: line)
        } while Date() < deadline
        XCTAssertGreaterThan(reads, 2, "PREMISE: \(what) was read inside the bake's window", line: line)
        return last
    }

    private func setHue(_ app: XCUIApplication, normalized: CGFloat) -> Double {
        let hue = app.sliders["effectSettings.hue"]
        XCTAssertTrue(hue.waitForExistence(timeout: 5), "The HSV bar's Hue slider")
        hue.adjust(toNormalizedSliderPosition: normalized)
        return Double(hue.value as? String ?? "") ?? .nan
    }

    /// **Cold, from a new document**: a green band on a raster layer; a vector layer above it set to
    /// HSV Shift from its own Blend Mode menu; a red stroke across the band on it. At hue 0 and at
    /// small hues either side of it the stroke's red is never on the canvas and the band under it
    /// stays green; at +120° the band under the stroke turns blue and beside it stays green — and a
    /// second stroke drawn at +120° is never red either.
    func testAnHSVLayersInkIsNeverDrawnAtAnyHue() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSlowBakeMillis", "2000"]
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "The canvas host")
        let cy = rowAboveTheDock(canvas)

        // A raster layer with colour.
        addRasterLayer(app)
        setBrushColor(app, hex: "00FF00")
        setBrushSize(app, normalized: 0.9)
        drawLine(on: canvas, from: CGVector(dx: 0.15, dy: cy), to: CGVector(dx: 0.85, dy: cy))
        XCTAssertTrue(waitUntilFilled(canvas, dx: 0.5, dy: cy), "The band landed")

        // A vector layer above it, HSV Shift from its row's Blend Mode menu.
        addVectorLayer(app)
        openLayerPanel(app)
        let row = app.staticTexts["layerPanel.row.2"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The vector layer landed above the band")
        row.tap()
        app.buttons["layerOptions.blendModeButton"].tap()
        let hsvItem = app.buttons["layerOptions.blendMode.hsvshift"]
        XCTAssertTrue(hsvItem.waitForExistence(timeout: 5), "A vector layer's Blend Mode menu lists HSV Shift")
        hsvItem.tap()
        let title = app.staticTexts["layerOptions.subMenuTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The effect bar is up")
        closeLayerRail(app)
        XCTAssertEqual(title.label, "HSV Shift")
        assertAboveTheDock(app, canvas, dy: cy + 0.12, "The probe columns")
        let beside = try column(canvas, dx: 0.6, about: cy)
        XCTAssertTrue(beside.contains(where: \.isBandGreen) && beside.contains { $0.sum > 700 },
                      "PREMISE: the column crosses the band and the paper: \(beside)")

        // Hue 0 — the identity: the stroke grades nothing and is not drawn.
        setBrushColor(app, hex: "FF0000")
        drawLine(on: canvas, from: CGVector(dx: 0.4, dy: cy - 0.12), to: CGVector(dx: 0.4, dy: cy + 0.12))
        let atZero = try neverShowsTheInk(canvas, dx: 0.4, about: cy, for: 3.5, "hue 0 after the stroke")
        attachScreenshot(app, "1-hue-0")
        XCTAssertEqual(atZero.map(\.isBandGreen), beside.map(\.isBandGreen),
                       "At hue 0 the picture under the stroke is the picture beside it: \(atZero) vs \(beside)")

        // Small hues either side of 0, where the owner saw it.
        for position in [CGFloat(0.508), 0.492] {
            let hue = setHue(app, normalized: position)
            XCTAssertLessThan(abs(hue), 10, "PREMISE: the slider landed near 0°, at \(hue)")
            let near = try neverShowsTheInk(canvas, dx: 0.4, about: cy, for: 3.5, "hue \(hue)")
            XCTAssertEqual(near.map(\.isBandGreen), beside.map(\.isBandGreen), "At hue \(hue) the band stays green: \(near)")
        }

        // +120°: green turns blue under the stroke, and only there.
        let hue = setHue(app, normalized: 0.8333)
        XCTAssertEqual(hue, 120, accuracy: 15, "PREMISE: the slider landed near +120°")
        try neverShowsTheInk(canvas, dx: 0.4, about: cy, for: 3.5, "hue \(hue)")
        var graded = try column(canvas, dx: 0.4, about: cy)
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline && !graded.contains(where: \.isBandBlue) {
            usleep(250_000)
            graded = try column(canvas, dx: 0.4, about: cy)
        }
        attachScreenshot(app, "2-hue-120")
        XCTAssertTrue(graded.contains(where: \.isBandBlue) && !graded.contains(where: \.isBandGreen),
                      "Under the stroke the band is graded green → blue: \(graded)")
        XCTAssertEqual(try column(canvas, dx: 0.6, about: cy).map(\.isBandGreen), beside.map(\.isBandGreen),
                       "Beside the stroke nothing is graded")

        // A second stroke at +120°, read from the moment it lifts.
        drawLine(on: canvas, from: CGVector(dx: 0.3, dy: cy - 0.12), to: CGVector(dx: 0.3, dy: cy + 0.12))
        try neverShowsTheInk(canvas, dx: 0.3, about: cy, for: 3.5, "a stroke drawn at hue \(hue)")
        attachScreenshot(app, "3-second-stroke")
    }
}

private extension PaintUITestCase.RGB {
    /// The stroke is painted pure red; the green band graded by any hue near 0 is not red, and paper is
    /// grey under any hue shift.
    var isInkRed: Bool { r > 150 && g < 100 && b < 100 }
    var isBandGreen: Bool { g > r + 80 && g > b + 80 }
    var isBandBlue: Bool { b > r + 80 && b > g + 80 }
}
