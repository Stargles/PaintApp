import XCTest
import UIKit

/// A new document containing two source drawings. The artist generates, corrects one drawing,
/// undoes, redoes, changes Timing and reopens it before converting.
final class InbetweenWarpUITests: PaintUITestCase {
    func testLiquify() throws { try correct("liquify") }
    func testPuppet() throws { try correct("puppet") }

    /// Recording 191913. The lower lip is stroke 14 in the first drawing and stroke 12 in the
    /// second, drawn backwards. Read its lower edge over three columns at each end and the seam.
    func testCorrectedLowerLipStaysBentThroughTheProfileTurn() throws {
        let app = XCUIApplication()
        let ready = try launchHisInBetween(app, scene: "owner191913")
        _ = try ready()
        app.buttons["timeline.collapseButton"].tap()
        let canvas = app.otherElements["canvas.host"]
        let paper = paperRect(in: canvas, canvasSize: CGSize(width: 2048, height: 1024))
        let slider = app.sliders["interpolate.tSlider"]
        func location(_ x: Int, _ y: Int) -> CGVector { onHost(paper, Double(x) / 2048, Double(y) / 1024) }
        var pictures: [String: UIImage] = [:]
        func edge(_ x: Int, _ y: Int, _ name: String) throws -> Int {
            let corner = location(x - 100, y - 80)
            let probe = try settledProbe(canvas, window: CGRect(x: corner.dx, y: corner.dy,
                width: paper.width * 200 / 2048, height: paper.height * 160 / 1024))
            var bottom: [Int] = []
            for col in [x - 3, x, x + 3] {
                let row = ((y - 24)...(y + 65)).last { row in
                    let point = location(col, row)
                    return probe(point.dx, point.dy)
                }
                bottom.append(try XCTUnwrap(row, "Missing lip at \(name)"))
            }
            pictures[name] = canvas.screenshot().image
            if name == "bent-middle" { shootInterpolation("profile-lip-on-screen") }
            return bottom.sorted()[1]
        }
        slider.adjust(toNormalizedSliderPosition: 0)
        let start = try edge(1500, 265, "start")
        slider.adjust(toNormalizedSliderPosition: 1)
        let end = try edge(1560, 218, "end")
        try scrubToTheMiddle(app)
        let middle = try edge(1530, 242, "middle")
        XCTAssertEqual(start, 270, accuracy: 10)
        XCTAssertEqual(end, 223, accuracy: 10)
        XCTAssertEqual(middle, 247, accuracy: 12)

        app.buttons["interpolate.liquify"].tap()
        let lip = canvas.coordinate(withNormalizedOffset: location(1530, middle - 5))
        lip.press(forDuration: 0.08, thenDragTo: canvas.coordinate(withNormalizedOffset: location(1530, middle + 37)))
        let bentMiddle = try edge(1530, 242, "bent-middle")
        slider.adjust(toNormalizedSliderPosition: 0)
        let bentStart = try edge(1500, 265, "bent-start")

        func count(_ name: String) throws -> Int { try XCTUnwrap(Int(readField(app, name))) }
        let previous = try count("heldInbetweens:")
        let passes = try count("passes:")
        let width = slider.frame.width
        slider.coordinate(withNormalizedOffset: CGVector(dx: 15 / width, dy: 0.5)).press(
            forDuration: 0.3, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 1.05, dy: 0.5)),
            withVelocity: XCUIGestureVelocity(width / 4), thenHoldForDuration: 1)
        let landed = try count("heldInbetweens:") - previous
        let updates = try count("passes:") - passes
        let bentEnd = try edge(1560, 218, "bent-end")
        let offsets = [bentStart - start, bentMiddle - middle, bentEnd - end]
        print("CORRECTED PROFILE offsets=\(offsets) pictures=\(landed) passes=\(updates)")
        // Same screen region before and after, from start to end of the Timing drag.
        let crop = CGRect(x: paper.minX + paper.width * 1080 / 2048, y: paper.minY,
                          width: paper.width * 920 / 2048, height: paper.height * 570 / 1024)
        let strip = UIGraphicsImageRenderer(size: CGSize(width: 1380, height: 570)).image { context in
            for (i, name) in ["start", "middle", "end", "bent-start", "bent-middle", "bent-end"].enumerated() {
                let box = CGRect(x: i % 3 * 460, y: i / 3 * 285, width: 460, height: 285)
                context.cgContext.saveGState()
                context.cgContext.clip(to: box)
                pictures[name]?.draw(in: CGRect(x: box.minX - box.width * crop.minX / crop.width,
                    y: box.minY - box.height * crop.minY / crop.height,
                    width: box.width / crop.width, height: box.height / crop.height))
                context.cgContext.restoreGState()
            }
        }
        let image = XCTAttachment(image: strip)
        image.name = "profile-lip-before-and-after"
        image.lifetime = .keepAlways
        add(image)
        for offset in offsets {
            XCTAssertEqual(offset, 42, accuracy: 14, "the corrected lip followed the turn")
        }
        XCTAssertGreaterThanOrEqual(landed, 4)
        XCTAssertLessThanOrEqual(updates, 3)
    }

    private func reopenSavedScene(_ app: XCUIApplication, named name: String) {
        saveEditorAndReturnToGallery(app, named: name)
        app.terminate(); app.launchArguments = []; app.launch()
        let tile = app.staticTexts.matching(NSPredicate(format: "label == %@", name)).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "the saved scene")
        tile.tap()
        XCTAssertTrue(app.otherElements["canvas.host"].waitForExistence(timeout: 15), "the saved scene opens")
        app.buttons["timeline.interpolateButton"].tap()
        XCTAssertTrue(app.sliders["interpolate.tSlider"].waitForExistence(timeout: 5), "Interpolate exposes the saved link")
    }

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
        var paper = paperRect(in: canvas)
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
        let name = "Smile " + UUID().uuidString.prefix(8)
        let nameField = app.textFields["timeline.projectNameField"]
        nameField.tap()
        nameField.typeText(name + "\n")
        reopenSavedScene(app, named: name)
        paper = paperRect(in: canvas)
        try assertMouth(0.62, smiling: true)
        attachScreenshot(XCUIScreen.main, "\(tool)-reopened")
        app.buttons["interpolate.convertToDrawing"].tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
        XCTAssertFalse(button.exists)
        try assertMouth(0.62, smiling: true)
    }
}
