import XCTest

/// The Dec 25 drawing was still live when the artist zoomed out. The baked control
/// makes the same four edits, but waits for their bake before making the same pinches.
final class LiveZoomUITests: PaintUITestCase {
    func testZoomOutAfterFourStrokes() throws { try driveLiveZoom(.live) }
    func testZoomOutAfterThoseStrokesBake() throws { try driveLiveZoom(.baked) }
}

extension PaintUITestCase {
    enum LiveZoomRun { case live, baked, gate }

    func driveLiveZoom(_ run: LiveZoomRun) throws {
        let baked = run == .baked
        let app = XCUIApplication()
        // Widen the two independent windows on the simulator. Never assume that a
        // delay worked: check the live/baked presentation after the first picture.
        app.launchArguments += ["-resetGallery", "-uiTestSeedLiveZoom",
                                "-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes),
                                "-uiTestSlowWindowDrawMillis", "1500"]
        if !baked { app.launchArguments += ["-uiTestSlowBakeMillis", "6700"] }
        if run == .gate { app.launchArguments.append("-uiTestLiveZoomLineOnly") }
        let size = run == .gate ? CGSize(width: 2048, height: 2048) : OwnersScene.canvasSize
        guard launchIntoEditor(app, size: size, orientationBeforeCreatingCanvas: .landscapeLeft),
              waitForTheBakeOnScreen(app) else { return XCTFail("No initial drawing") }
        let canvas = app.otherElements["canvas.host"]
        let host = canvas.frame
        // All probes are in drawing coordinates, projected using the actual gesture result.
        func projection() throws -> CGAffineTransform {
            let raw = readTransform(app).split(separator: ",").compactMap { Double($0) }
            let values = try XCTUnwrap(raw.count == 4 ? raw : nil, "Missing canvas transform")
            return CGAffineTransform(translationX: host.midX + values[2], y: host.midY + values[3])
                .rotated(by: values[1]).scaledBy(x: size.width * values[0], y: size.height * values[0])
                .translatedBy(x: -0.5, y: -0.5)
        }
        let fit = try projection()
        let far = CGPoint(x: 0.25, y: 0.46)
        let near = CGPoint(x: 0.64, y: 0.46)
        let marks = (0..<4).map { CGPoint(x: 0.64, y: 0.48 + Double($0) * 0.017) }
        // The timeline covers the bottom of canvas.host. Bring the right-side ink
        // into the exposed band during the initial zoom, then start each inward
        // pinch in that band too. Both fingers must land on the drawing.
        let top = host.minY + host.height * toolbarBottom(app, hostFrame: host)
        let bottom = host.minY + host.height * dockTop(app, hostFrame: host)
        let anchor = CGPoint(x: 0.64, y: 0.5).applying(fit)
        let centre = CGPoint(x: anchor.x, y: (top + bottom) / 2)
        func pinch(_ scale: CGFloat, span: CGFloat, from origin: CGPoint, shift: CGSize = .zero) throws {
            func ends(_ half: CGFloat, _ delta: CGSize) -> (CGPoint, CGPoint) {
                let x = origin.x + delta.width, y = origin.y + delta.height
                return (CGPoint(x: x, y: y - half), CGPoint(x: x, y: y + half))
            }
            // CanvasTouchCore starts measuring scale after the fingers have moved
            // through zoomSlop in total. Start half that distance earlier per finger,
            // keeping the endpoints and the recorded effective zoom unchanged.
            let start = span + (scale < 1 ? 1 : -1) * CanvasTouchCore.zoomSlop / 2
            let first = ends(start, .zero), last = ends(span * scale, shift)
            XCTAssertTrue([first.0, first.1, last.0, last.1].allSatisfy { top < $0.y && $0.y < bottom },
                          "Pinch crosses chrome outside \(top)...\(bottom)")
            try twoFingerGesture(from: first, to: last,
                                 stagger: 0, duration: 0.24)
        }
        func pixels(_ shot: XCUIScreenshot) throws -> ScreenshotPixels {
            try XCTUnwrap(ScreenshotPixels(shot.image))
        }
        func blueLineAppears(at point: CGPoint) -> Bool {
            waitUntil(canvas, CGVector(dx: (point.x - host.minX) / host.width,
                                        dy: (point.y - host.minY) / host.height), isBlue)
        }
        XCTAssertTrue(blueLineAppears(at: far.applying(fit)), "Blue line missing before zoom")
        try pinch(5.56, span: 31, from: anchor, shift: CGSize(width: 0, height: centre.y - anchor.y))
        let close = try projection()
        XCTAssertEqual(close.a / fit.a, 5.56, accuracy: 0.3)
        XCTAssertFalse(host.contains(far.applying(close)), "Landmark must leave the viewport")
        XCTAssertTrue(blueLineAppears(at: near.applying(close)), "Close-up misses the blue line")
        let closeUp = XCUIScreen.main.screenshot()
        let setup = XCTAttachment(screenshot: closeUp)
        setup.name = "zoom-before-drawing"
        add(setup)
        let before = try pixels(closeUp)
        print("LIVEZOOM host=\(host) fit=\(fit) close=\(close) marks=\(marks.map { $0.applying(close) })")
        XCTAssertTrue(marks.allSatisfy { isWhitish(before.pixel(at: $0.applying(close))) },
                      "Drawing area was not clear")
        try fingersGesture(marks.enumerated().map { index, point in
            let p = point.applying(close)
            let start = Double(index) * 0.37
            return GestureFinger(from: CGPoint(x: p.x - 85, y: p.y), to: CGPoint(x: p.x + 85, y: p.y),
                                 lands: start, travels: start...(start + 0.24), lifts: start + 0.26)
        })
        if baked { guard waitForTheBakeOnScreen(app) else { return } }
        func redCount(_ image: ScreenshotPixels, _ transform: CGAffineTransform) -> Int {
            marks.filter { isRed(image.pixel(at: $0.applying(transform))) }.count
        }
        // Start on a real close-up of the edited cel. A baked picture from before
        // the strokes or a blank window cannot satisfy this prerequisite.
        let deadline = Date().addingTimeInterval(10)
        while true {
            let shot = try pixels(XCUIScreen.main.screenshot())
            if redCount(shot, close) == 4 && isBlue(shot.pixel(at: near.applying(close))) { break }
            guard Date() < deadline else {
                attachScreenshot(XCUIScreen.main, "zoom-missing-close-up")
                return XCTFail("Close-up shows \(redCount(shot, close)) red marks. \(canvas.label.prefix(240))")
            }
        }
        try pinch(0.78, span: 165, from: centre)
        try pinch(0.235, span: 180, from: centre, shift: CGSize(width: -54, height: -24))
        let release = XCUIScreen.main.screenshot()
        let whole = try projection()
        let state = sandwichState(app)
        let bar = bakeBarValue(app)
        XCTAssertEqual(whole.a / fit.a, 1.02, accuracy: 0.12)
        XCTAssertTrue(baked ? state == "rest" : ["live", "stroke"].contains(state),
                      "Wrong presentation at fit: \(state)")
        XCTAssertTrue(baked ? bar.isEmpty : (!bar.isEmpty && bar != "?"), "Unexpected bake bar: \(bar)")
        // PaintUITestCase stops at the first failure. Collect both transition
        // pictures and the recovered picture before asserting what they showed.
        var missing = [String]()
        func check(_ shot: XCUIScreenshot, _ transform: CGAffineTransform, _ phase: String) throws -> Bool {
            let image = try pixels(shot)
            let blue = isBlue(image.pixel(at: far.applying(transform)))
            let red = redCount(image, transform)
            let paper = isWhitish(image.pixel(at: CGPoint(x: far.x, y: 0.52).applying(transform)))
            // The paper is solid white between the far probe and the four edits.
            // Check every device pixel along that row. A one-pixel gap between a
            // window and its preview survives neither sparse probes nor settling.
            let left = CGPoint(x: far.x, y: 0.52).applying(transform)
            let right = CGPoint(x: 0.58, y: 0.52).applying(transform)
            let row = Int(left.y * image.scale)
            let span = Int(left.x * image.scale)...Int(right.x * image.scale)
            if row >= 0, row < image.height, span.lowerBound >= 0, span.upperBound < image.width,
               let gap = span.first(where: { image.read(column: $0, row: row).r < 250 }) {
                missing.append("\(phase): gap in white paper at pixel \(gap),\(row)")
            }
            if !paper { missing.append("\(phase): distant paper is missing") }
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = "zoom-\(phase)-blue-\(blue)-red-\(red)"
            attachment.lifetime = .keepAlways
            add(attachment)
            if !blue { missing.append("\(phase): distant end of the line is missing") }
            if red != 4 { missing.append("\(phase): only \(red) of four fresh strokes visible") }
            return paper && blue && red == 4
        }
        if run == .gate {
            _ = try check(release, whole, "gate")
            XCTAssertEqual(missing, [])
            return
        }
        try pinch(0.69, span: 155, from: centre, shift: CGSize(width: -36, height: 15))
        let belowFit = XCUIScreen.main.screenshot()
        let small = try projection()
        print("LIVEZOOM whole=\(whole) small=\(small) state=\(state) bar=\(bar)")
        XCTAssertEqual(small.a / fit.a, 0.70, accuracy: 0.09)
        let first = try check(release, whole, "fit")
        let second = try check(belowFit, small, "below-fit")
        var sample = 2
        var firstCorrect: Int? = first ? 1 : (second ? 2 : nil)
        let end = Date().addingTimeInterval(15)
        while firstCorrect == nil && Date() < end {
            let next = XCUIScreen.main.screenshot()
            let image = try pixels(next)
            sample += 1
            if isBlue(image.pixel(at: far.applying(small))) && redCount(image, small) == 4
                && isWhitish(image.pixel(at: CGPoint(x: far.x, y: 0.52).applying(small))) {
                _ = try check(next, small, "recovered")
                firstCorrect = sample
            }
        }
        print("LIVEZOOM baked=\(baked) state=\(state) first correct sample=\(firstCorrect.map(String.init) ?? "none")")
        guard waitForTheBakeOnScreen(app) else { return }
        _ = try check(XCUIScreen.main.screenshot(), small, "settled")
        XCTAssertEqual(missing, [])
    }
}
