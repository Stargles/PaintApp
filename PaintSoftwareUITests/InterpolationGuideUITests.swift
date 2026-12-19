import XCTest
import UIKit

/// **A guide drawn on the canvas moves the in-between along it, at the pen's pace** (TODO 40 step 6,
/// docs/INTERPOLATION_V2.md §12 R4 and §8's XCUITest scene 5).
///
/// The ball is seeded (`-uiTestSeedInbetween ball`: key A high on the left, key C landed on the ground on
/// the right, the in-between generated at `t` 0.5 on a layer of its own, the interpolate bar up). From
/// there it is the artist's path: the bar's Path button, then one stroke on the canvas from the ball in
/// key A, up and over, to where it lands — a curved, timed stroke (`fingersAlong`), so the pen's speed is
/// the one the app records. What is asserted is what is drawn: where the ball's ink is, and the guide on
/// the overlay.
///
/// Then the same arc drawn slowly towards its end, after Clear Paths: at half time the ball is further
/// along, nearer the ground (the scene's "spacing closes up towards the ground").
///
/// Pictures for the owner: attached, and also written to `PAINTAPP_GUIDE_SHOTS` (a host folder;
/// `TEST_RUNNER_` on the command line) when it is set.
final class InterpolationGuideUITests: PaintUITestCase {

    /// The paper row (a fraction of the paper's height) the ball is looked for from: below the top toolbar,
    /// whose black ground reads as ink where a landscape iPad's paper reaches under it. Set once the editor is up.
    private var ballScanTop = 0.0

    func testAGuideDrawnOnTheCanvasMovesTheInBetweenAlongItAtThePensPace() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedInbetween", "ball"]
        // 2048², the owner's document size, where the ball's outline once vanished mid-way (R8).
        let side = CGSize(width: 2048, height: 2048)
        XCTAssertTrue(launchIntoEditor(app, size: side), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders["interpolate.tSlider"].waitForExistence(timeout: 10),
                      "PREMISE: the interpolate bar is up on the in-between")
        let paper = paperRect(in: canvas, canvasSize: side)
        ballScanTop = max(0, (toolbarBottom(app, canvas) - Double(paper.minY)) / Double(paper.height))
        let unit = CGSize(width: 1, height: 1)
        let guide = InbetweenBenchScenes.ballGuide(canvas: unit)

        // The skin draws the two keys (tinted) under the in-between: off while the ball's ink is read,
        // on while a guide is drawn, as the artist would have it.
        setOnionSkin(app, on: false)
        let straight = InbetweenBenchScenes.ballCentre(0.5, canvas: unit)
        let unguided = try XCTUnwrap(settledBall(canvas, paper), "the in-between draws the ball")
        shoot(app, "guide-0-unguided")
        XCTAssertLessThan(distance(unguided, straight), 0.03,
                          "PREMISE: unguided, the ball is half way along the straight path — \(unguided) vs \(straight)")

        // The Path button arms the next drag; it says so.
        let guideButton = app.buttons["interpolate.path"]
        XCTAssertTrue(guideButton.waitForExistence(timeout: 5), "the bar offers Path on an in-between")
        guideButton.tap()
        XCTAssertEqual(guideButton.value as? String, "on", "Path is armed")

        // Drawn with the onion skin on, from the ball in key A to where it lands, at an even pace.
        setOnionSkin(app, on: true)
        try drawGuide(guide, on: canvas, paper: paper, pace: { $0 })
        // The canvas host is one accessibility element, so the overlay is read off the screen: dashed
        // teal along the stroke, and the bar now offers to clear it.
        XCTAssertTrue(app.buttons["interpolate.clearPaths"].waitForExistence(timeout: 5),
                      "the span has a guide, so the bar offers Clear Paths")
        XCTAssertGreaterThan(try tealAlong(guide, canvas, paper), guide.count / 3,
                             "the guide is drawn on the canvas, dashed, along the stroke")
        shoot(app, "guide-1-drawn-onion-skin-on")

        setOnionSkin(app, on: false)
        let expected = onGuide(guide, 0.5)
        let even = try XCTUnwrap(settledBall(canvas, paper, awayFrom: unguided), "the guided in-between draws the ball")
        XCTAssertLessThan(distance(even, expected), 0.035,
                          "the ball is on its guide, half way along it — \(even) vs \(expected)")
        XCTAssertGreaterThan(distance(even, unguided), 0.08, "the guide moved the ball off the straight path")
        shoot(app, "guide-2-result-even-pen")

        // Clear Paths, then the same arc drawn slowing down towards the end.
        let clear = app.buttons["interpolate.clearPaths"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "the span has a guide, so the bar offers Clear Paths")
        clear.tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout: 5), "cleared: nothing left to clear")
        XCTAssertLessThan(try tealAlong(guide, canvas, paper), 3, "cleared: the guide is off the canvas")
        let back = try XCTUnwrap(settledBall(canvas, paper, awayFrom: even))
        XCTAssertLessThan(distance(back, unguided), 0.02, "cleared, the ball goes straight again")

        // Pen at arc fraction s after s² of the time: slow at the end, so at half time it is ~0.71 along.
        setOnionSkin(app, on: true)
        try drawGuide(guide, on: canvas, paper: paper, pace: { $0 * $0 })
        setOnionSkin(app, on: false)
        let slow = try XCTUnwrap(settledBall(canvas, paper, awayFrom: back))
        XCTAssertLessThan(distance(slow, onGuide(guide, 0.71)), 0.045,
                          "a pen slowing at the end puts the ball ~0.71 along at half time — \(slow)")
        XCTAssertGreaterThan(slow.y, even.y + 0.03, "the ball's spacing closes up towards the ground")
        shoot(app, "guide-3-result-pen-slowing")

        // Liquify uses a separate settings button action. A tap must still take it back from Path.
        let liquify = app.buttons["toolbar.liquifyButton"]
        liquify.tap()
        guideButton.tap()
        liquify.tap()
        XCTAssertTrue(liquify.isSelected, "one tap returns to Liquify from Path")
    }

    // MARK: - Helpers

    /// One stroke along `points` (paper fractions), arc fraction `s` reached at `pace⁻¹`: the finger is at
    /// fraction `s` after `pace(s)` of 1.2 s.
    private func drawGuide(_ points: [CGPoint], on canvas: XCUIElement, paper: CGRect,
                           pace: (Double) -> Double) throws {
        let frame = canvas.frame
        var length = [0.0]
        for (a, b) in zip(points, points.dropFirst()) { length.append(length.last! + hypot(b.x - a.x, b.y - a.y)) }
        let samples = zip(points, length).map { point, s in
            FingerSample(at: 0.05 + 1.2 * pace(s / length.last!),
                         point: CGPoint(x: frame.minX + frame.width * (paper.minX + paper.width * point.x),
                                        y: frame.minY + frame.height * (paper.minY + paper.height * point.y)))
        }
        try fingersAlong([samples])
    }

    /// Where the ball's middle belongs `f` of the way along `guide` (paper fractions): the guide's point
    /// there, its ends snapped onto the ball's centres in the two keys, as the engine does.
    private func onGuide(_ guide: [CGPoint], _ f: Double) -> CGPoint {
        var length = [0.0]
        for (a, b) in zip(guide, guide.dropFirst()) { length.append(length.last! + hypot(b.x - a.x, b.y - a.y)) }
        let want = f * length.last!
        let i = max(1, length.firstIndex { $0 >= want } ?? guide.count - 1)
        let u = (want - length[i - 1]) / max(length[i] - length[i - 1], 1e-9)
        let on = CGPoint(x: guide[i - 1].x + (guide[i].x - guide[i - 1].x) * u, y: guide[i - 1].y + (guide[i].y - guide[i - 1].y) * u)
        let unit = CGSize(width: 1, height: 1)
        let a = InbetweenBenchScenes.ballCentre(0, canvas: unit), c = InbetweenBenchScenes.ballCentre(1, canvas: unit)
        let first = guide[0], last = guide[guide.count - 1]
        return CGPoint(x: on.x + (a.x - first.x) * (1 - f) + (c.x - last.x) * f,
                       y: on.y + (a.y - first.y) * (1 - f) + (c.y - last.y) * f)
    }

    private func setOnionSkin(_ app: XCUIApplication, on: Bool) {
        let toggle = app.buttons["timeline.onionSkinToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "setup: the timeline's onion-skin toggle")
        if (toggle.value as? String == "on") != on { toggle.tap() }
        XCTAssertEqual(toggle.value as? String, on ? "on" : "off", "setup: onion skin \(on ? "on" : "off")")
    }

    /// How many of `guide`'s points (paper fractions) have the overlay's teal within a few points.
    private func tealAlong(_ guide: [CGPoint], _ canvas: XCUIElement, _ paper: CGRect) throws -> Int {
        let pixel = try pixelProbe(canvas)
        let dx = 4 / canvas.frame.width, dy = 4 / canvas.frame.height
        return guide.dropFirst().dropLast().filter { point in
            let x = paper.minX + paper.width * point.x, y = paper.minY + paper.height * point.y
            return [(0.0, 0.0), (dx, 0), (-dx, 0), (0, dy), (0, -dy)].contains { ox, oy in
                let p = pixel(x + ox, y + oy)
                return p.b > 150 && p.g > 130 && p.r < 130
            }
        }.count
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    /// The middle of the dark ink above the ground line, in paper fractions — the ball, read off the
    /// screen (the guide overlay is teal, not ink). Nil when there is none.
    private func ball(_ canvas: XCUIElement, _ paper: CGRect) throws -> CGPoint? {
        let pixel = try pixelProbe(canvas)
        let ground = InbetweenBenchScenes.ball(at: 0, canvas: CGSize(width: 1, height: 1))[2][0].y
        var box = CGRect.null
        for y in stride(from: ballScanTop, through: ground - 0.015, by: 0.004) {
            for x in stride(from: 0.02, through: 0.98, by: 0.004)
            where isInk(pixel(paper.minX + paper.width * x, paper.minY + paper.height * y)) {
                box = box.union(CGRect(x: x, y: y, width: 0, height: 0))
            }
        }
        return box.isNull ? nil : CGPoint(x: box.midX, y: box.midY)
    }

    /// The ball once the canvas has stopped changing: two readings that agree — and, when `awayFrom` is
    /// given, once it has left there (the guided span lands off the main thread a moment after the lift).
    private func settledBall(_ canvas: XCUIElement, _ paper: CGRect, awayFrom old: CGPoint? = nil) throws -> CGPoint? {
        let deadline = Date().addingTimeInterval(20)
        var reading = try ball(canvas, paper)
        while Date() < deadline {
            usleep(200_000)
            let next = try ball(canvas, paper)
            let moved = old.map { o in next.map { hypot($0.x - o.x, $0.y - o.y) > 0.015 } ?? false } ?? true
            if next == reading, moved { return next }
            reading = next
        }
        return reading
    }

    private func shoot(_ app: XCUIApplication, _ name: String) {
        attachScreenshot(app, name)
        guard let folder = ProcessInfo.processInfo.environment["PAINTAPP_GUIDE_SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
