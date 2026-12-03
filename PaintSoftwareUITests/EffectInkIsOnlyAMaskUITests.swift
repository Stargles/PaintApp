import XCTest

/// TODO (17) — *"the stuff on the hsv layer acts as a mask for where the effect gets applied … sometimes
/// … it just plainly overlays what is on the layer on top"*. On a vector layer carrying an effect the
/// committed ink is **only** the mask of where the effect applies (EFFECT_BACKDROP.md §2.4): never drawn
/// as ink, for every effect and every setting — an identity setting such as hue 0 grades nothing, it
/// does not show the ink.
///
/// **The owner's Dec 3 ruling for the stroke being drawn**: *"when you draw the stroke it appears in its
/// original color, then when it bakes it bakes to the hsv"* — the live-stroke / pre-bake preview every
/// layer has, and nothing more: the stroke just drawn shows in its colour until its graded result
/// lands, while the strokes committed before it show only as the grade.
///
/// `-uiTestSlowBakeMillis` holds the edit-to-bake window open the way the owner's iPad does (seconds),
/// so the reads straight after a lift are inside it.
final class EffectInkIsOnlyAMaskUITests: PaintUITestCase {

    /// One screenshot, the column under each `dx`, through the band and the paper about `cy`.
    private func columns(_ canvas: XCUIElement, _ dxs: [Double], about cy: Double) throws -> [[RGB]] {
        let probe = try pixelProbe(canvas)
        return dxs.map { dx in
            stride(from: cy - 0.12, through: cy + 0.12, by: 0.01).map {
                let p = probe(dx, $0)
                return RGB(r: Int(p.r), g: Int(p.g), b: Int(p.b))
            }
        }
    }

    private func column(_ canvas: XCUIElement, dx: Double, about cy: Double) throws -> [RGB] {
        try columns(canvas, [dx], about: cy)[0]
    }

    /// Screenshots of the columns for `seconds` from now, failing on any that shows the ink's red —
    /// a committed stroke is only ever its grade — and answering the last.
    @discardableResult
    private func neverShowsTheInk(_ canvas: XCUIElement, _ dxs: [Double], about cy: Double, for seconds: TimeInterval,
                                  _ what: String, line: UInt = #line) throws -> [[RGB]] {
        let deadline = Date().addingTimeInterval(seconds)
        var last: [[RGB]] = []
        var reads = 0
        repeat {
            last = try columns(canvas, dxs, about: cy)
            reads += 1
            for (dx, column) in zip(dxs, last) {
                XCTAssertFalse(column.contains(where: \.isInkRed),
                               "\(what): committed ink is drawn at x \(dx) (read \(reads)): \(column)", line: line)
            }
        } while Date() < deadline
        XCTAssertGreaterThan(reads, 2, "PREMISE: \(what) was read inside the bake's window", line: line)
        return last
    }

    /// Waits for the bake to grade the stroke at `dx`: the red is gone from every column and stays gone.
    private func waitForTheGrade(_ canvas: XCUIElement, _ dxs: [Double], about cy: Double, _ what: String,
                                 line: UInt = #line) throws -> [[RGB]] {
        let deadline = Date().addingTimeInterval(15)
        var last = try columns(canvas, dxs, about: cy)
        while Date() < deadline && last.contains(where: { $0.contains(where: \.isInkRed) }) {
            usleep(200_000)
            last = try columns(canvas, dxs, about: cy)
        }
        XCTAssertFalse(last.contains(where: { $0.contains(where: \.isInkRed) }),
                       "\(what): once the bake lands the stroke is only its grade: \(last)", line: line)
        // And it stays that way: no later picture puts the ink back.
        return try neverShowsTheInk(canvas, dxs, about: cy, for: 1.5, "\(what), after the bake", line: line)
    }

    /// Draws a red stroke across the band at `dx`, and reads the canvas **straight after the lift**,
    /// inside the bake's window: the stroke just drawn is in its own colour (the live preview), and every
    /// column in `committed` — strokes drawn before it — has no red.
    private func drawAndSeeItInItsColour(_ app: XCUIApplication, _ canvas: XCUIElement, dx: Double, about cy: Double,
                                         committed: [Double], _ what: String, line: UInt = #line) throws {
        drawLine(on: canvas, from: CGVector(dx: dx, dy: cy - 0.12), to: CGVector(dx: dx, dy: cy + 0.12))
        let read = try columns(canvas, [dx] + committed, about: cy)
        let state = canvas.label.components(separatedBy: " ").filter { $0.hasPrefix("sandwich") || $0.hasPrefix("picture") }.joined(separator: " ")
        attachScreenshot(app, "\(what)-just-drawn")
        XCTAssertTrue(read[0].contains(where: \.isInkRed),
                      "\(what): the stroke just drawn shows in its own colour until its grade bakes (\(state)): \(read[0])",
                      line: line)
        for (x, column) in zip(committed, read.dropFirst()) {
            XCTAssertFalse(column.contains(where: \.isInkRed),
                           "\(what): a committed stroke at x \(x) shows only its grade: \(column)", line: line)
        }
    }

    private func setHue(_ app: XCUIApplication, normalized: CGFloat) -> Double {
        let hue = app.sliders["effectSettings.hue"]
        XCTAssertTrue(hue.waitForExistence(timeout: 5), "The HSV bar's Hue slider")
        hue.adjust(toNormalizedSliderPosition: normalized)
        return Double(hue.value as? String ?? "") ?? .nan
    }

    /// **Cold, from a new document**: a green band on a raster layer; a vector layer above it set to
    /// HSV Shift from its own Blend Mode menu. At hue 0 a red stroke shows red the moment it lifts and
    /// is gone once its bake lands, the band under it green as beside it; at ±3° nothing is red at any
    /// moment; at +120° the band under the first stroke is blue, and a second stroke shows red just
    /// drawn while the first shows only blue, and then is only blue too.
    func testAnHSVLayersInkIsOnlyItsGradeOnceBaked() throws {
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

        // A vector layer above it, HSV Shift from its row's Blend Mode menu. The new layer is active, so
        // one tap on its row opens its options; the options sheet animates in, so the button is waited
        // for before it is tapped.
        addVectorLayer(app)
        openLayerPanel(app)
        let row = app.staticTexts["layerPanel.row.2"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The vector layer landed above the band")
        row.tap()
        let modeButton = app.buttons["layerOptions.blendModeButton"]
        XCTAssertTrue(modeButton.waitForExistence(timeout: 5), "The vector layer's options offer Blend Mode")
        let hsvItem = app.buttons["layerOptions.blendMode.hsvshift"]
        let menuDeadline = Date().addingTimeInterval(10)
        repeat {
            if modeButton.isHittable { modeButton.tap() }
        } while !hsvItem.waitForExistence(timeout: 2) && Date() < menuDeadline
        XCTAssertTrue(hsvItem.exists, "A vector layer's Blend Mode menu lists HSV Shift")
        hsvItem.tap()
        let title = app.staticTexts["layerOptions.subMenuTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The effect bar is up")
        closeLayerRail(app)
        XCTAssertEqual(title.label, "HSV Shift")
        assertAboveTheDock(app, canvas, dy: cy + 0.12, "The probe columns")
        // The rail's close animates over the canvas: read once it has gone.
        var beside = try column(canvas, dx: 0.6, about: cy)
        let besideDeadline = Date().addingTimeInterval(5)
        while Date() < besideDeadline && !beside.contains(where: \.isBandGreen) {
            usleep(200_000)
            beside = try column(canvas, dx: 0.6, about: cy)
        }
        XCTAssertTrue(beside.contains(where: \.isBandGreen) && beside.contains { $0.sum > 700 },
                      "PREMISE: the column crosses the band and the paper: \(beside)")

        // Hue 0 — the identity. Just drawn, the stroke is red; baked, it grades nothing and is not drawn.
        setBrushColor(app, hex: "FF0000")
        try drawAndSeeItInItsColour(app, canvas, dx: 0.4, about: cy, committed: [], "1-hue-0")
        let atZero = try waitForTheGrade(canvas, [0.4], about: cy, "hue 0")[0]
        attachScreenshot(app, "2-hue-0-baked")
        XCTAssertEqual(atZero.map(\.isBandGreen), beside.map(\.isBandGreen),
                       "At hue 0 the picture under the stroke is the picture beside it: \(atZero) vs \(beside)")

        // ±3°, where the owner saw it: a slider tick is an edit, and the committed stroke is never ink.
        for position in [CGFloat(0.508), 0.492] {
            let hue = setHue(app, normalized: position)
            XCTAssertLessThan(abs(hue), 6, "PREMISE: the slider landed near 0°, at \(hue)")
            let near = try neverShowsTheInk(canvas, [0.4], about: cy, for: 3.5, "hue \(hue)")[0]
            XCTAssertEqual(near.map(\.isBandGreen), beside.map(\.isBandGreen), "At hue \(hue) the band stays green: \(near)")
        }

        // +120°: green turns blue under the stroke, and only there.
        let hue = setHue(app, normalized: 0.8333)
        XCTAssertEqual(hue, 120, accuracy: 15, "PREMISE: the slider landed near +120°")
        try neverShowsTheInk(canvas, [0.4], about: cy, for: 3.5, "hue \(hue)")
        var graded = try column(canvas, dx: 0.4, about: cy)
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline && !graded.contains(where: \.isBandBlue) {
            usleep(250_000)
            graded = try column(canvas, dx: 0.4, about: cy)
        }
        attachScreenshot(app, "3-hue-120")
        XCTAssertTrue(graded.contains(where: \.isBandBlue) && !graded.contains(where: \.isBandGreen),
                      "Under the stroke the band is graded green → blue: \(graded)")
        XCTAssertEqual(try column(canvas, dx: 0.6, about: cy).map(\.isBandGreen), beside.map(\.isBandGreen),
                       "Beside the stroke nothing is graded")

        // A second stroke at +120°: red just drawn while the first is only blue; then only blue.
        try drawAndSeeItInItsColour(app, canvas, dx: 0.3, about: cy, committed: [0.4], "4-second-stroke")
        let baked = try waitForTheGrade(canvas, [0.3, 0.4], about: cy, "the second stroke at hue \(hue)")
        attachScreenshot(app, "5-second-stroke-baked")
        XCTAssertTrue(baked[0].contains(where: \.isBandBlue) && !baked[0].contains(where: \.isBandGreen),
                      "Baked, the second stroke grades the band under it blue: \(baked[0])")
    }
}

private extension PaintUITestCase.RGB {
    /// The stroke is painted pure red; the green band graded by any hue near 0 is not red, and paper is
    /// grey under any hue shift.
    var isInkRed: Bool { r > 150 && g < 100 && b < 100 }
    var isBandGreen: Bool { g > r + 80 && g > b + 80 }
    var isBandBlue: Bool { b > r + 80 && b > g + 80 }
}
