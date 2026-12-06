import XCTest
import UIKit

/// **What the new in-between engine draws, in the app** (TODO 40, docs/INTERPOLATION_V2.md §7 and §12
/// R8): the acceptance scenes — the ball squashed, moved and redrawn, moved and turned, a cube turning in
/// depth, a bending arm, a head turning. Each is seeded (`-uiTestSeedInbetween <scene>`), then driven
/// through the interpolate bar's Timing slider the way the artist scrubs, and the canvas is photographed
/// at `t` 0, 0.25, 0.5, 0.75 and 1.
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

    func testTheBallSquashes() throws { try photograph("ball") }

    func testTheBallMovesRedrawn() throws { try photograph("ballMoved") }

    func testTheBallMovesAndTurns() throws { try photograph("ballTurned") }

    func testTheCubeTurns() throws { try photograph("cube") }

    func testTheArmBends() throws { try photograph("arm") }

    func testTheHeadTurns() throws { try photograph("face") }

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
        for t in [0, 0.25, 0.5, 0.75, 1] {
            slider.adjust(toNormalizedSliderPosition: CGFloat(t))
            // The frame lands off the main thread a moment after the slider moves: two reads that agree.
            let png = settled(timeout: 15) { canvas.screenshot().pngRepresentation }
            let name = String(format: "%@-t%.2f", scene, t)
            try png.write(to: folder.appendingPathComponent(name + ".png"))
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name + " (slider \(slider.value ?? "?"))"
            attachment.lifetime = .keepAlways
            add(attachment)
            let pixels = try XCTUnwrap(ScreenshotPixels(try XCTUnwrap(UIImage(data: png))))
            let inked = stride(from: 0.1, through: 0.9, by: 0.02).flatMap { x in
                stride(from: 0.1, through: 0.9, by: 0.02).map { y in pixels.pixel(normalizedX: x, normalizedY: y) }
            }.filter { isInk($0) }.count
            XCTAssertGreaterThan(inked, 5, "\(name): the in-between is a drawing, not blank paper")
        }
    }
}
