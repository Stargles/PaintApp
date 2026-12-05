import XCTest
import UIKit

/// **What the new in-between engine draws, in the app: a rotating cube and a bending arm** (TODO 40
/// step 3, docs/INTERPOLATION_V2.md §7). The scenes are seeded (`-uiTestSeedInbetween cube|arm`), then
/// driven through the interpolate bar's Timing slider the way the artist scrubs, and the canvas is
/// photographed at `t` 0.25, 0.5 and 0.75.
///
/// Opt-in behind `PAINTAPP_INBETWEEN_SHOTS` (a host folder; `TEST_RUNNER_` on the command line) and
/// named `…Bench`: it makes pictures for someone to look at, and asserts only that each is a drawing.
final class InbetweenPicturesBench: PaintUITestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let path = ProcessInfo.processInfo.environment["PAINTAPP_INBETWEEN_SHOTS"]
        try XCTSkipUnless(path != nil, "InbetweenPicturesBench is opt-in; set TEST_RUNNER_PAINTAPP_INBETWEEN_SHOTS=<folder>.")
        folder = URL(fileURLWithPath: path!, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func testTheCubeTurns() throws { try photograph("cube") }

    func testTheArmBends() throws { try photograph("arm") }

    private func photograph(_ scene: String) throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedInbetween", scene]
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let slider = app.sliders["interpolate.tSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 10), "PREMISE: the interpolate bar is up on the in-between")
        // The skin draws every reference; the picture is the in-between alone.
        app.buttons["timeline.onionSkinToggle"].tap()
        for t in [0.25, 0.5, 0.75] {
            slider.adjust(toNormalizedSliderPosition: CGFloat(t))
            let shot = settled(canvas)
            let name = String(format: "%@-t%.2f", scene, t)
            try shot.pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name + " (slider \(slider.value ?? "?"))"
            attachment.lifetime = .keepAlways
            add(attachment)
            let pixels = try XCTUnwrap(ScreenshotPixels(shot.image))
            let inked = stride(from: 0.1, through: 0.9, by: 0.02).flatMap { x in
                stride(from: 0.1, through: 0.9, by: 0.02).map { y in pixels.pixel(normalizedX: x, normalizedY: y) }
            }.filter { isInk($0) }.count
            XCTAssertGreaterThan(inked, 5, "\(name): the in-between is a drawing, not blank paper")
        }
    }

    /// The canvas once two looks a second apart agree: the span builds off the main thread and the
    /// frame lands a moment after the slider moves.
    private func settled(_ canvas: XCUIElement, timeout: TimeInterval = 15) -> XCUIScreenshot {
        let deadline = Date().addingTimeInterval(timeout)
        var last = canvas.screenshot()
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 1)
            let next = canvas.screenshot()
            if next.pngRepresentation == last.pngRepresentation { return next }
            last = next
        }
        return last
    }
}
