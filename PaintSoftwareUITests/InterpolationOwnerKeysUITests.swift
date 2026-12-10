import XCTest
import UIKit

/// **His own key drawings, interpolated in the app, keep the ink both keys draw** (TODO 40, the owner's
/// Dec 9 recordings). From a new document his two keys of recording 191748 are seeded exactly as he drew
/// them (`-uiTestSeedInbetween owner191748`: `InbetweenBenchScenes.ownerKeys`, his 2048×1024 page, the
/// in-between generated on a layer of its own, the keys' layer hidden). Then the artist's path: the
/// interpolate bar's Timing slider dragged to the start and back to the middle, where he saw the neck and
/// collar vanish. What is asserted is what is drawn: of key A's ink that key C also draws (within 30 px),
/// the share with no dark ink near it on the screen. origin/main: 11 % at the middle (the neck and collar).
///
/// Pictures for the owner: attached, and also written to `PAINTAPP_INTERP_SHOTS` (a host folder;
/// `TEST_RUNNER_` on the command line) when it is set.
final class InterpolationOwnerKeysUITests: PaintUITestCase {

    func testHisKeysInBetweenKeepsTheNeckAndCollarAtTheMiddle() throws {
        let app = XCUIApplication()
        let lost = try launchHisInBetween(app, scene: "owner191748")
        let slider = app.sliders["interpolate.tSlider"]
        slider.adjust(toNormalizedSliderPosition: 0.05)
        shootInterpolation(app, "owner191748-t0.05")
        try scrubToTheMiddle(app)
        let share = try lost()
        shootInterpolation(app, "owner191748-t0.50")
        XCTAssertLessThan(share, 0.05, "at the middle, \(Int(share * 100)) % of the ink both keys draw is not drawn")
    }
}

extension PaintUITestCase {

    /// Launches a new 2048×1024 document with one of his key pairs seeded and generated, the playhead on
    /// the in-between and the onion skin off, and returns a reading of the ink lost: of key A's ink on
    /// the page that key C also draws within 30 px, the share with no dark pixel within 30 px on the
    /// screen, read once the canvas has stopped changing.
    func launchHisInBetween(_ app: XCUIApplication, scene: String) throws -> () throws -> Double {
        app.launchArguments += ["-uiTestSeedInbetween", scene]
        let side = CGSize(width: 2048, height: 1024)
        XCTAssertTrue(launchIntoEditor(app, size: side), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders["interpolate.tSlider"].waitForExistence(timeout: 20),
                      "PREMISE: the interpolate bar is up on the in-between")
        let toggle = app.buttons["timeline.onionSkinToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "setup: the timeline's onion-skin toggle")
        if toggle.value as? String == "on" { toggle.tap() }
        let paper = paperRect(in: canvas, canvasSize: side)
        let keys = try XCTUnwrap(InbetweenBenchScenes.ownerKeys(scene))
        let inkC = keys[1].flatMap { $0 }
        let both = keys[0].flatMap { $0 }.enumerated().filter { k, p in
            k % 3 == 0 && p.x >= 0 && p.y >= 0 && p.x <= side.width && p.y <= side.height
                && inkC.contains { hypot($0.x - p.x, $0.y - p.y) <= 30 }
        }.map(\.element)
        XCTAssertGreaterThan(both.count, 200, "PREMISE: his keys share ink on the page")
        func reading() throws -> Double {
            let pixel = try pixelProbe(canvas)
            let ring = (-3...3).flatMap { i in (-3...3).map { j in (Double(i) * 10, Double(j) * 10) } }
                .filter { hypot($0.0, $0.1) <= 30 }
            let gone = both.filter { p in
                !ring.contains { dx, dy in
                    isInk(pixel(paper.minX + paper.width * (p.x + dx) / side.width,
                                paper.minY + paper.height * (p.y + dy) / side.height))
                }
            }
            return Double(gone.count) / Double(both.count)
        }
        return {
            // The span is built off the main thread: read until two readings 0.5 s apart agree.
            let deadline = Date().addingTimeInterval(30)
            var last = try reading()
            while Date() < deadline {
                usleep(500_000)
                let next = try reading()
                if next == last && next < 1 { return next }
                last = next
            }
            return last
        }
    }

    /// The Timing slider dragged to the middle of the in-between, and checked there.
    func scrubToTheMiddle(_ app: XCUIApplication) throws {
        let slider = app.sliders["interpolate.tSlider"]
        slider.adjust(toNormalizedSliderPosition: 0.5)
        let text = try XCTUnwrap(slider.value as? String, "the Timing slider reads its value")
        let number = try XCTUnwrap(Double(text.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)),
                                   "the Timing slider's value \(text)")
        XCTAssertEqual(text.contains("%") ? number / 100 : number, 0.5, accuracy: 0.06, "PREMISE: the Timing slider is at the middle (\(text))")
    }

    func shootInterpolation(_ app: XCUIApplication, _ name: String) {
        attachScreenshot(app, name)
        guard let folder = ProcessInfo.processInfo.environment["PAINTAPP_INTERP_SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
