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

    func testTimingDrag191748() throws { try dragTiming("owner191748") }
    func testTimingDragHeadTurn() throws { try dragTiming("ownerHeadTurn") }
    func testTimingDrag191913() throws { try dragTiming("owner191913") }

    /// Sweep through the middle in one touch. Sample only the drawing above the dock, so the moving
    /// thumb and percentage cannot count as animation. A frozen preview followed by a jump fails even
    /// if the renderer reports many pictures. Screenshot sampling gives a lower bound, not a frame rate.
    private func dragTiming(_ scene: String) throws {
        let app = XCUIApplication()
        let settledLoss = try launchHisInBetween(app, scene: scene)
        let canvas = app.otherElements["canvas.host"]
        let paper = paperRect(in: canvas, canvasSize: CGSize(width: 2048, height: 1024))
        let probes = paperPatch(canvas, paper, x: 0.12...0.88, y: 0.06...0.20)
                   + paperPatch(canvas, paper, x: 0.12...0.88, y: 0.23...0.37)
        func ink(_ pixels: [RGBA?]) -> Set<Int> {
            Set(pixels.indices.filter { isInk(pixels[$0]) })
        }
        func count(_ field: String) throws -> Int { try XCTUnwrap(Int(readField(app, field))) }

        let slider = app.sliders["interpolate.tSlider"]
        if scene == "ownerHeadTurn" {
            // The generated drawing opens exactly halfway. The strand crosses
            // both rows then, but leaves the lower row clear on its way down.
            func checkFringe(atMiddle: Bool) throws {
                _ = try settledLoss()
                shootInterpolation(atMiddle ? "ownerHeadTurn-halfway" : "ownerHeadTurn-fringe")
                let pixel = try pixelProbe(canvas)
                func strand(_ y: Double) -> Bool {
                    (934...964).contains { x in
                        let point = onHost(paper, Double(x) / 2048, y / 1024)
                        return isInk(pixel(point.dx, point.dy))
                    }
                }
                XCTAssertTrue(strand(279) && strand(342) == atMiddle,
                              "The fringe should reach down from the upper outline, halfway: \(atMiddle)")
            }
            XCTAssertEqual(slider.normalizedSliderPosition, 0.5, accuracy: 0.01)
            try checkFringe(atMiddle: true)
            // XCUITest's own `adjust` does not check where the thumb stood (the system slider's dead zone
            // left it short, Dec 19), so the fringe and the sweep below would have tested another drawing.
            adjustSlider(slider, to: 0.46, tolerance: 0.005)
            try checkFringe(atMiddle: false)
        }
        // The sweep lands on the thumb at the start of the track, so the thumb has to be there.
        adjustSlider(slider, to: 0, tolerance: 0.005)
        _ = try settledLoss()
        let start = ink(readScreenNow(probes))
        XCTAssertFalse(start.isEmpty, "The first drawing is visible")
        let pictures = try count("heldInbetweens:")
        let passes = try count("passes:")
        let width = slider.frame.width
        let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: 15 / width, dy: 0.5))
        let end = slider.coordinate(withNormalizedOffset: CGVector(dx: 1.05, dy: 0.5))
        let held = samplesDuring(probes, scene) {
            thumb.press(forDuration: 0.3, thenDragTo: end, withVelocity: XCUIGestureVelocity(width / 4),
                        thenHoldForDuration: 3)
        }
        let landed = try count("heldInbetweens:") - pictures
        let updates = try count("passes:") - passes
        _ = try settledLoss()
        let finalInk = ink(readScreenNow(probes))
        shootInterpolation("\(scene)-lift")
        XCTAssertFalse(finalInk.isEmpty, "The drawing remains visible after release")
        let movement = start.symmetricDifference(finalInk).count
        XCTAssertGreaterThan(movement, 20, "The sweep moved the ink")
        // Ignore small antialiasing differences between the live surface and the committed drawing.
        let noise = max(5, movement / 10)
        let preview = ink(try XCTUnwrap(held.last).pixels)
        var distinct = [start, preview, finalInk]
        var changes: [Int] = []
        for (index, sample) in held.enumerated() {
            let picture = ink(sample.pixels)
            guard !picture.isEmpty,
                  distinct.allSatisfy({ $0.symmetricDifference(picture).count > noise }) else { continue }
            distinct.append(picture)
            changes.append(index)
        }
        print("TIMINGDRAG \(scene) landed=\(landed) passes=\(updates) samples=\(held.count) intermediateSamples=\(changes)")
        XCTAssertGreaterThanOrEqual(changes.count, 3, "Several different drawings must appear between the endpoints before lift")
        // The preview uses simpler ink than the released drawing. Require it to be at least
        // twice as close to the released endpoint as to the starting one.
        XCTAssertLessThan(2 * preview.symmetricDifference(finalInk).count, preview.symmetricDifference(start).count,
                          "Release must keep the last drawing shown under the finger")
        XCTAssertGreaterThanOrEqual(landed, 4, "The live renderer must deliver the intermediate drawings and endpoint")
        XCTAssertLessThanOrEqual(updates, 3, "The drag should only write the document on release")
        if scene == "owner191748" {
            // Inspect the first profile while the newly drawn teeth are becoming visible.
            slider.adjust(toNormalizedSliderPosition: 0.65)
            _ = try settledLoss()
            shootInterpolation("owner191748-teeth")
        }
        if scene == "owner191913" || scene == "ownerHeadTurn" {
            try scrubToTheMiddle(app)
            _ = try settledLoss()
            shootInterpolation("\(scene)-t0.50")
            if scene == "ownerHeadTurn" {
                // Get the dark dock out of the scan before checking the nose against white paper.
                leaveInterpolateMode(app)
                _ = try settledLoss()
                shootInterpolation("\(scene)-face")
                // A's nose crosses row 500 at x 867, C's at 785. At the middle,
                // moving the two copies independently left this whole area blank.
                let pixel = try pixelProbe(canvas)
                for y in stride(from: 490, through: 510, by: 5) {
                    let visible = (810...844).contains { x in
                        let point = onHost(paper, Double(x) / 2048, Double(y) / 1024)
                        return isInk(pixel(point.dx, point.dy))
                    }
                    XCTAssertTrue(visible, "The nose must remain connected at row \(y) during the turn")
                }
            }
        }
    }

    /// At 57% the new point of hair is just starting to appear. The old contour
    /// must still be dark. Dismiss the dock because it covers the new point.
    func testNewPointOfHairDoesNotFlashOnDuringTheTurn() throws {
        let app = XCUIApplication()
        let settled = try launchHisInBetween(app, scene: "ownerHeadTurn")
        app.sliders["interpolate.tSlider"].adjust(toNormalizedSliderPosition: 0.57)
        _ = try settled()
        leaveInterpolateMode(app)
        _ = try settled()
        shootInterpolation("ownerHeadTurn-temple")
        let canvas = app.otherElements["canvas.host"]
        let paper = paperRect(in: canvas, canvasSize: CGSize(width: 2048, height: 1024))
        let pixel = try pixelProbe(canvas)
        func dark(_ columns: ClosedRange<Int>) -> Bool {
            columns.contains { x in
                let p = onHost(paper, Double(x) / 2048, 439.0 / 1024)
                return isInk(pixel(p.dx, p.dy))
            }
        }
        XCTAssertTrue(dark(1105...1134) && !dark(1147...1177),
                      "Expected only the existing contour to be dark beside the eye")
    }

    func testHisKeysInBetweenKeepsTheNeckAndCollarAtTheMiddle() throws {
        let app = XCUIApplication()
        let lost = try launchHisInBetween(app, scene: "owner191748")
        let slider = app.sliders["interpolate.tSlider"]
        slider.adjust(toNormalizedSliderPosition: 0.05)
        shootInterpolation("owner191748-t0.05")
        try scrubToTheMiddle(app)
        let share = try lost()
        shootInterpolation("owner191748-t0.50")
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
        let inkC: [CGPoint] = keys[1].flatMap { $0 }
        let inkA: [CGPoint] = keys[0].flatMap { $0 }
        var both: [CGPoint] = []
        for k in stride(from: 0, to: inkA.count, by: 3) {
            let p = inkA[k]
            guard p.x >= 0, p.y >= 0, p.x <= side.width, p.y <= side.height else { continue }
            let shared = inkC.contains { (q: CGPoint) -> Bool in
                let dx: Double = q.x - p.x, dy: Double = q.y - p.y
                return dx * dx + dy * dy <= 900
            }
            if shared { both.append(p) }
        }
        XCTAssertGreaterThan(both.count, 200, "PREMISE: his keys share ink on the page")
        // Probes within 30 px of a point, every 10 px.
        var ring: [CGVector] = []
        for i in -3...3 {
            for j in -3...3 where i * i + j * j <= 9 { ring.append(CGVector(dx: Double(i) * 10, dy: Double(j) * 10)) }
        }
        let probes = ring
        func reading() throws -> Double {
            let pixel = try pixelProbe(canvas)
            var gone = 0
            for p in both {
                let drawn = probes.contains { (o: CGVector) -> Bool in
                    let x: Double = paper.minX + paper.width * (p.x + o.dx) / side.width
                    let y: Double = paper.minY + paper.height * (p.y + o.dy) / side.height
                    return isInk(pixel(x, y))
                }
                if !drawn { gone += 1 }
            }
            return Double(gone) / Double(both.count)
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

    func shootInterpolation(_ name: String) {
        attachScreenshot(XCUIScreen.main, name)
        guard let folder = ProcessInfo.processInfo.environment["PAINTAPP_INTERP_SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
