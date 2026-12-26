import XCTest

/// TODO 20. A real row tap changes the drawing target. The same blue line must still run
/// under the red post, including the interval between the tap and the next accessibility read.
final class LayerOrderUITests: PaintUITestCase {
    func testBakedVector() { checkOrder(raster: false, baked: true) }
    func testBakedRaster() { checkOrder(raster: true, baked: true) }
    func testUnbakedVector() { checkOrder(raster: false, baked: false) }
    func testUnbakedRaster() { checkOrder(raster: true, baked: false) }
    func testUnbakedVectorUnderMultiply() { checkOrder(raster: false, baked: false, multiply: true) }
    func testUnbakedRasterUnderMultiply() { checkOrder(raster: true, baked: false, multiply: true) }

    func testUnbakedVectorUnderAnAdjustment() { checkOrder(raster: false, baked: false, adjustment: true) }
    func testUnbakedRasterUnderAnAdjustment() { checkOrder(raster: true, baked: false, adjustment: true) }

    private func checkOrder(raster: Bool, baked: Bool, multiply: Bool = false, adjustment: Bool = false) {
        let app = XCUIApplication()
        // A blend or grade previews the new stroke plain until the bake joins it down.
        // Leave that bake running so the test sees both the preview and the joined stroke.
        let composited = multiply || adjustment
        if !baked { app.launchArguments += ["-uiTestSlowBakeMillis", composited ? "14000" : "600000"] }
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        let lower = raster ? 1 : 0
        let upper = lower + 1
        if raster { addRasterLayer(app) }
        setBrushSize(app, normalized: 0.45)
        setBrushColor(app, hex: "0000FF")
        drawLine(on: canvas, from: onHost(paper, 0.2, 0.4), to: onHost(paper, 0.7, 0.4))
        if raster { addRasterLayer(app) } else { addVectorLayer(app) }
        setBrushColor(app, hex: "FF0000")
        drawLine(on: canvas, from: onHost(paper, 0.45, 0.2), to: onHost(paper, 0.45, 0.7))
        setBrushColor(app, hex: "0000FF")
        if adjustment {
            openLayerPanel(app)
            addValueLayerFromAddMenu(app)
            closeLayerRail(app)
            pickLayerBlendMode(app, layerIndex: upper + 1, "hsvshift")
            // Dismiss the floating controls covering the probes by returning to the upper
            // drawing. Make an edit clear of both crossings so the tap starts on a dirty frame.
            openLayerPanel(app)
            app.staticTexts["layerPanel.row.\(upper)"].tap()
            closeLayerRail(app)
            drawLine(on: canvas, from: onHost(paper, 0.22, 0.22), to: onHost(paper, 0.30, 0.22))
        }
        if multiply { setBlendMode(app, layerIndex: upper, to: "multiply") }

        // Prove both colours are visible separately. Red multiplied over blue is black.
        func crossing(_ p: RGBA?) -> Bool { multiply ? isInk(p) : isRed(p) }
        if baked { waitForTheBakeOnScreen(app) }
        XCTAssertTrue(waitUntil(canvas, onHost(paper, 0.45, 0.4), crossing), "Initial overlap")
        let frame = canvas.frame
        func point(_ x: Double, _ y: Double) -> CGPoint {
            let offset = onHost(paper, x, y)
            return CGPoint(x: frame.minX + frame.width * offset.dx, y: frame.minY + frame.height * offset.dy)
        }
        let points = [point(0.45, 0.4), point(0.30, 0.4), point(0.45, 0.29),
                      point(0.45, 0.56), point(0.30, 0.56)]
        func check(_ pixels: [RGBA?], _ phase: String, line: UInt = #line) {
            guard pixels.count == points.count else { return XCTFail("No picture at \(phase)", line: line) }
            XCTAssertTrue(crossing(pixels[0]) && isBlue(pixels[1]) && isRed(pixels[2]),
                          "\(phase) — old crossing, lower only, upper only, new crossing, new ink: \(pixels)", line: line)
        }
        func select(_ index: Int, _ phase: String) {
            let samples = selectAcrossInk(app, index, phase, points: points, crossing: crossing)
            for sample in samples { check(sample.pixels, phase) }
            check(readScreenNow(points), "\(phase), selected")
            closeLayerRail(app)
            check(readScreenNow(points), "\(phase), rail closed")
        }

        openLayerPanel(app)
        XCTAssertTrue(app.images["layerPanel.row.\(upper).current"].waitForExistence(timeout: 5))
        check(readScreenNow(points), "Upper selected")
        select(lower, "Tap lower")
        XCTAssertEqual(readField(app, "baked:"), baked ? "1" : "0", "Frame before drawing")
        let start = canvas.coordinate(withNormalizedOffset: onHost(paper, 0.2, 0.56))
        let end = canvas.coordinate(withNormalizedOffset: onHost(paper, 0.7, 0.56))
        let held = samplesDuring(points, "Drawing on the lower layer") {
            start.press(forDuration: 0.3, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 4)
        }
        for sample in held {
            check(sample.pixels, "Pen down")
            // A blend previews only the new ink ungraded. Existing ink stays composited.
            if !composited { XCTAssertTrue(isRed(sample.pixels[3]), "New ink crossed above the red post") }
        }
        XCTAssertTrue(held.contains { isBlue($0.pixels[4]) }, "Saw the new blue stroke under the pen")
        check(readScreenNow(points), "Lifted")
        if baked || composited { waitForTheBakeOnScreen(app) }
        XCTAssertTrue(waitUntil(canvas, onHost(paper, 0.45, 0.56), crossing), "New crossing after lift")
        let landed = readScreenNow(points)
        check(landed, "Landed")
        XCTAssertTrue(isBlue(landed.last ?? nil), "New stroke landed")
        attachScreenshot(XCUIScreen.main, "Landed")
        openLayerPanel(app)
        select(upper, "Tap upper again")
    }
}

extension PaintUITestCase {
    func selectAcrossInk(_ app: XCUIApplication, _ index: Int, _ phase: String, points: [CGPoint],
                         crossing: @escaping (RGBA?) -> Bool) -> [MidGestureSampler.Sample] {
        let row = app.staticTexts["layerPanel.row.\(index)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        var wrong: XCUIScreenshot?
        let sampler = MidGestureSampler(points: points, interval: 0) { sample, shot in
            if wrong == nil && !crossing(sample.pixels[0]) { wrong = shot }
        }
        sampler.start()
        row.tap()
        XCTAssertTrue(app.images["layerPanel.row.\(index).current"].waitForExistence(timeout: 5))
        // Keep watching through the selected state and the end of the panel animation.
        attachScreenshot(XCUIScreen.main, phase)
        let samples = sampler.stop()
        if let wrong {
            let attachment = XCTAttachment(screenshot: wrong)
            attachment.name = "First wrong crossing — " + phase
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertFalse(samples.isEmpty, "No samples during \(phase)")
        return samples
    }
}
