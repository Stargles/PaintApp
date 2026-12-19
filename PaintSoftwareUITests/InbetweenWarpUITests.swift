import XCTest

/// A new document containing two source drawings. The artist generates, corrects one drawing,
/// undoes, redoes, changes Timing and converts it, all with the Interpolate card still open.
final class InbetweenWarpUITests: PaintUITestCase {
    func testLiquify() throws { try correct("liquify") }
    func testPuppet() throws { try correct("puppet") }

    private func correct(_ tool: String) throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedInbetween", "smile"]
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 512, height: 512)), "new drawing")
        let canvas = app.otherElements["canvas.host"]
        let slider = app.sliders["interpolate.tSlider"]
        let button = app.buttons["interpolate." + tool]
        XCTAssertFalse(button.exists, "no correction before Generate")
        app.buttons["timeline.onionSkinToggle"].tap()
        app.buttons["timeline.collapseButton"].tap()
        app.buttons["interpolate.generate"].tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        func at(_ x: Double, _ y: Double) -> XCUICoordinate {
            canvas.coordinate(withNormalizedOffset: onHost(paper, x, y))
        }
        func assertMouth(_ x: Double, smiling: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
            let end = Date().addingTimeInterval(6)
            repeat {
                let probe = try inkProbe(canvas)
                func ink(_ y: Double) -> Bool {
                    stride(from: -0.018, through: 0.018, by: 0.002).contains { dy in
                        let p = onHost(paper, x, y + dy)
                        return probe(p.dx, p.dy)
                    }
                }
                if ink(0.42) == smiling && ink(0.35) != smiling { return }
            } while Date() < end
            attachScreenshot(XCUIScreen.main, "mouth-missing-\(tool)-\(line)")
            XCTFail("Expected the middle of the mouth at \(x), \(smiling ? 0.42 : 0.35)", file: file, line: line)
        }
        try assertMouth(0.50, smiling: false)
        attachScreenshot(XCUIScreen.main, "\(tool)-before")
        button.tap()
        if tool == "puppet" {
            XCTAssertTrue(app.sliders["sideToolbar.puppetStiffnessSlider"].waitForExistence(timeout: 5))
            try assertMouth(0.50, smiling: false)
            at(0.435, 0.25).tap()
            at(0.565, 0.25).tap()
            at(0.42, 0.33).tap()
            at(0.58, 0.33).tap()
        } else {
            XCTAssertTrue(app.sliders["sideToolbar.liquifyPowerSlider"].waitForExistence(timeout: 5))
        }
        at(0.50, 0.35).press(forDuration: 0.08, thenDragTo: at(0.50, 0.42))
        if tool == "puppet" {
            try assertMouth(0.50, smiling: true)
            attachScreenshot(XCUIScreen.main, "puppet-pins")
            app.buttons["interpolate.applyPuppet"].tap()
            XCTAssertTrue(slider.waitForExistence(timeout: 10), "Done finished and returned to Timing")
        }
        try assertMouth(0.50, smiling: true)
        attachScreenshot(XCUIScreen.main, "\(tool)-corrected")
        app.buttons["sideToolbar.undoButton"].tap()
        try assertMouth(0.50, smiling: false)
        app.buttons["sideToolbar.redoButton"].tap()
        try assertMouth(0.50, smiling: true)
        slider.adjust(toNormalizedSliderPosition: 0.80)
        try assertMouth(0.62, smiling: true)
        attachScreenshot(XCUIScreen.main, "\(tool)-timing")
        app.buttons["interpolate.convertToDrawing"].tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
        XCTAssertFalse(button.exists)
        try assertMouth(0.62, smiling: true)
    }
}
