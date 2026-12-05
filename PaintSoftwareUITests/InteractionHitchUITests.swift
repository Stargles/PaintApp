import XCTest

/// Scratch repro of the owner's November 17 reports: strokes and pans on a 5000² document of five
/// vector layers, with the action recorder's main-thread measurement on.
final class InteractionHitchUITests: PaintUITestCase {

    private let canvasSize = CGSize(width: 5000, height: 5000)

    /// The owner's scene shape, Rough Ink in hand, with the recorder running.
    private func openOwnersScene(brush normalized: CGFloat) -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        return (app, openOwnersScene(brush: normalized, app: app))
    }

    private func openOwnersScene(brush normalized: CGFloat, app: XCUIApplication) -> XCUIElement {
        app.launchArguments += ["-uiTestTextureBudgetBytes", "201326592"]
        XCTAssertTrue(launchIntoEditor(app, size: canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        openBrushLibrary(app)
        let inking = app.buttons["brushPanel.group.Inking"]
        XCTAssertTrue(inking.waitForExistence(timeout: 5))
        tapWhenHittable(inking, "Inking group")
        let rough = app.buttons["brushPanel.brush.Rough Ink"]
        XCTAssertTrue(rough.waitForExistence(timeout: 5))
        if !rough.isSelected { tapWhenHittable(rough, "Rough Ink") }
        setBrushSize(app, normalized: normalized)
        app.buttons["toolbar.brushButton"].tap()

        let visible = visiblePaperRect(app, in: canvas, canvasSize: canvasSize)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(visible, dx, dy) }
        for layer in 0..<5 {
            if layer > 0 { addVectorLayer(app) }
            for s in 0..<6 {
                let y = 0.10 + Double(s) * 0.14
                drawLine(on: canvas, from: at(0.05 + Double(layer) * 0.02, y), to: at(0.95, y + 0.05))
            }
        }
        Thread.sleep(forTimeInterval: 3)

        let settings = app.buttons["toolbar.settingsButton"]
        settings.tap()
        let toggle = app.buttons["recorder.toggle"]
        scrollSettings(app, to: toggle)
        tapWhenHittable(toggle, "Record my actions")
        settings.tap()
        return canvas
    }

    private func stopRecording(_ app: XCUIApplication) {
        let settings = app.buttons["toolbar.settingsButton"]
        settings.tap()
        let toggle = app.buttons["recorder.toggle"]
        scrollSettings(app, to: toggle)
        tapWhenHittable(toggle, "Stop recording actions")
    }

    /// Screen points for fractions of the paper between the toolbar and the dock, worked out once so
    /// nothing during a burst asks the app for an accessibility snapshot — those run on the app's
    /// main thread and would be measured as stalls.
    private func paperPoints(_ app: XCUIApplication, _ canvas: XCUIElement) -> (Double, Double) -> CGPoint {
        let host = canvas.frame
        let top = toolbarBottom(app, hostFrame: host) + 0.04, bottom = dockTop(app, hostFrame: host) - 0.04
        return { x, y in
            CGPoint(x: host.minX + host.width * x, y: host.minY + host.height * (top + (bottom - top) * y))
        }
    }

    func testStrokesAndPansOnFiveVectorLayersAtTheOwnersSize() throws {
        let (app, canvas) = openOwnersScene(brush: 5.0 / 199)
        defer { XCUIDevice.shared.orientation = .portrait }
        let pt = paperPoints(app, canvas)
        print("HITCH-BURST-START \(Date().timeIntervalSince1970)")
        for i in 0..<12 {
            let y = 0.15 + Double(i % 6) * 0.13
            let points = (0...40).map { k -> CGPoint in
                let t = Double(k) / 40
                return pt(0.15 + 0.6 * t, y + 0.05 * sin(t * 9))
            }
            try fingerStroke(through: points, interval: 1.0 / 60)
            let d: CGFloat = i % 2 == 0 ? 80 : -80
            let a = pt(0.3, 0.45), b = pt(0.45, 0.55)
            try twoFingerGesture(from: (a, b), to: (CGPoint(x: a.x + d, y: a.y + d / 2), CGPoint(x: b.x + d, y: b.y + d / 2)),
                                 stagger: 0.02, duration: 0.5, steps: 30)
        }
        print("HITCH-BURST-END \(Date().timeIntervalSince1970)")
        Thread.sleep(forTimeInterval: 2)
        stopRecording(app)
    }

    /// **A lifted stroke never leaves the screen on its way into the layer's picture.** Strokes in
    /// quick succession, each watched by screenshot from its lift until well after its base lands.
    func testAFinishedStrokeStaysOnScreenUntilItsBaseLands() throws {
        let (app, canvas) = openOwnersScene(brush: 0.4)
        defer { XCUIDevice.shared.orientation = .portrait }
        let pt = paperPoints(app, canvas)
        var report: [String] = []
        var worst = 1.0
        var judged = 0
        func shot() -> ScreenshotPixels? { ScreenshotPixels(XCUIScreen.main.screenshot().image) }
        func probeBox(at y: Double) -> [CGPoint] {
            let middle = pt(0.5, y)
            return stride(from: -40.0, through: 40.0, by: 2).flatMap { dx in
                stride(from: -8.0, through: 8.0, by: 2).map { CGPoint(x: middle.x + dx, y: middle.y + $0) }
            }
        }
        func isPaper(_ px: ScreenshotPixels.RGBA?) -> Bool { px.map { Int($0.r) + Int($0.g) + Int($0.b) > 600 } ?? false }
        var lastY = 0.0
        for i in 0..<6 {
            // What the paper looked like before the stroke. **The stroke goes where its probes are bare
            // paper**: the fixture's thick lines (five layers at the same heights) cover whole bands, and
            // black ink landing on black changes no probe — stroke 5 at a fixed height read 0 of 369
            // probes changed because all 369 were already ink (MEASURED, v10/f1: paper=0/369).
            guard let before = shot() else { return XCTFail("no screenshot") }
            let candidates = stride(from: lastY + 0.06, through: 0.95, by: 0.005)
            guard let y = candidates.first(where: { y in
                let box = probeBox(at: y)
                return box.filter { isPaper(before.pixel(at: $0)) }.count * 10 >= box.count * 9
            }) else {
                return XCTFail("PREMISE: no bare paper left below \(lastY) for stroke \(i)")
            }
            lastY = y
            let probes = probeBox(at: y)
            let baseline = probes.map { before.pixel(at: $0) }
            let paper = baseline.filter(isPaper).count
            func changed(_ now: ScreenshotPixels) -> Int {
                zip(probes, baseline).filter { point, old in
                    guard let a = now.pixel(at: point), let b = old else { return false }
                    return abs(Int(a.r) - Int(b.r)) + abs(Int(a.g) - Int(b.g)) + abs(Int(a.b) - Int(b.b)) > 90
                }.count
            }
            try fingerStroke(through: (0...20).map { pt(0.30 + 0.4 * Double($0) / 20, y) }, interval: 1.0 / 60)
            let lifted = Date()
            var counts: [(Double, Int)] = []
            while Date().timeIntervalSince(lifted) < 2.5 {
                guard let now = shot() else { continue }
                counts.append((Date().timeIntervalSince(lifted), changed(now)))
            }
            let final = counts.last?.1 ?? 0
            // **Judged by the most ink it showed, not by what is left at the end** — a stroke that was on
            // screen and then left it for good ends at 0 and, judged by its end, was left out as one the
            // probes "barely see" (TODO 18: the ink over the bake gone under the stale bake surface).
            let peak = counts.map(\.1).max() ?? 0
            // What the canvas says it is drawing with, after the watch, for the report.
            print("FLICKER-STATE \(i) \(canvas.label)")
            // **Only the samples from the first one that shows the stroke on.** A big brush stamps its
            // live dabs on the main thread (the 'mainStall's in the recording: `DabImageCache.stamp`,
            // ~380 ms), so the stroke is simply not drawn yet for a screenshot taken just after the
            // finger lifted — that is first-appearance latency, a different thing from a stroke that
            // was on screen leaving it. A dip is a sample below half of the landed ink *after* one at
            // or above it.
            let firstShown = counts.firstIndex { peak > 0 && $0.1 * 2 >= peak } ?? counts.count
            let shown = Array(counts.dropFirst(firstShown))
            let low = shown.min { $0.1 < $1.1 } ?? (0.0, 0)
            let share = peak > 0 ? (shown.isEmpty ? 0 : Double(low.1) / Double(peak)) : 0
            // Every stroke is on bare paper, so every one counts: one whose ink the probes barely see was
            // never shown, and fails the count below.
            if peak > 20 { worst = min(worst, share); judged += 1 }
            if peak <= 20 {
                let after = XCUIScreen.main.screenshot()
                let a = XCTAttachment(screenshot: after); a.name = "stroke-\(i)-after"; a.lifetime = .keepAlways; add(a)
            }
            report.append("stroke \(i): paper=\(paper)/\(probes.count) final=\(final) peak=\(peak) min=\(low.1) at +\(String(format: "%.2f", low.0))s "
                          + "samples=\(counts.count) [\(counts.map { String(format: "%.2f:%d", $0.0, $0.1) }.joined(separator: " "))]")
            if peak <= 20 { report.append("NOT SHOWN: stroke \(i) changed only \(peak) of \(paper) bare-paper probes") }
        }
        print("FLICKER " + report.joined(separator: "\nFLICKER "))
        stopRecording(app)
        XCTAssertEqual(judged, 6, "a stroke drawn on bare paper never showed its ink:\n" + report.joined(separator: "\n"))
        XCTAssertGreaterThanOrEqual(worst, 0.5, "a finished stroke left the screen between its lift and its base:\n"
                                    + report.joined(separator: "\n"))
    }

    /// **A frame step never shows a mix of two frames** (owner, 2026-11-18: parts of the layer being
    /// drawn on showed over the other layers for up to a second). Two layers, two frames, a colour of
    /// its own on each layer of each frame: green and yellow on the bottom layer's frames A and B, red
    /// and blue on the top (active) layer's. Stepping A -> B -> A with the layer render slowed to the
    /// iPad's pace, every screenshot must be wholly A or wholly B.
    func testSteppingFramesNeverShowsAMixOfTwoFrames() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestTextureBudgetBytes", "201326592", "-uiTestSlowVectorRenderMillis", "700"]
        XCTAssertTrue(launchIntoEditor(app, size: canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft))
        defer { XCUIDevice.shared.orientation = .portrait }
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let onion = app.buttons["timeline.onionSkinToggle"]
        if onion.waitForExistence(timeout: 5), onion.value as? String == "on" { onion.tap() }
        setBrushSize(app, normalized: 0.3)
        let visible = visiblePaperRect(app, in: canvas, canvasSize: canvasSize)
        func at(_ dx: Double, _ dy: Double) -> CGVector { onHost(visible, dx, dy) }
        let host = canvas.frame
        func pt(_ x: Double, _ y: Double) -> CGPoint {
            let v = at(x, y)
            return CGPoint(x: host.minX + host.width * v.dx, y: host.minY + host.height * v.dy)
        }
        func line(_ hex: String, _ y: Double) {
            setBrushColor(app, hex: hex)
            drawLine(on: canvas, from: at(0.1, y), to: at(0.9, y))
        }
        let toStart = app.buttons["timeline.toStartButton"]
        let forward = app.buttons["timeline.stepForwardButton"]
        let back = app.buttons["timeline.stepBackButton"]
        // Bottom layer: green on frame A, then cut at frame 2 and yellow on B.
        line("00C000", 0.25)
        splitDrawing(app, layerIndex: 0, celIndex: 0, atFrame: 1)
        line("FFE000", 0.40)
        // Top layer: blue on B (the playhead is on frame 2), red on A.
        addVectorLayer(app)
        splitDrawing(app, layerIndex: 1, celIndex: 0, atFrame: 1)
        line("0000FF", 0.75)
        toStart.tap()
        line("FF0000", 0.60)

        let probes = (green: pt(0.5, 0.25), yellow: pt(0.5, 0.40), red: pt(0.5, 0.60), blue: pt(0.5, 0.75))
        func shot() -> ScreenshotPixels? { ScreenshotPixels(XCUIScreen.main.screenshot().image) }
        func near(_ p: ScreenshotPixels, _ at: CGPoint, _ rgb: (Int, Int, Int)) -> Bool {
            guard let c = p.pixel(at: at) else { return false }
            return abs(Int(c.r) - rgb.0) + abs(Int(c.g) - rgb.1) + abs(Int(c.b) - rgb.2) < 120
        }
        /// "A", "B", or what is on screen when the pair disagrees.
        func reading(_ p: ScreenshotPixels) -> String {
            let top = near(p, probes.blue, (0, 0, 255)) ? "B" : near(p, probes.red, (255, 0, 0)) ? "A" : "-"
            let bottom = near(p, probes.yellow, (255, 224, 0)) ? "B" : near(p, probes.green, (0, 192, 0)) ? "A" : "-"
            return top + bottom
        }
        func settle(_ want: String) {
            let end = Date().addingTimeInterval(8)
            while Date() < end { if let p = shot(), reading(p) == want { return }; Thread.sleep(forTimeInterval: 0.2) }
        }
        settle("AA")
        guard let rest = shot() else { return XCTFail("no screenshot") }
        attachScreenshot(app, "frame-A-at-rest")
        XCTAssertEqual(reading(rest), "AA", "PREMISE: frame A is red over green; probes \(probes)")
        var report: [String] = []
        var mixes = 0
        for (index, step) in [forward, back, forward, back].enumerated() {
            let want = index % 2 == 0 ? "BB" : "AA"
            step.tap()
            let tapped = Date()
            var seen: [String] = []
            while Date().timeIntervalSince(tapped) < 1.8 {
                guard let p = shot() else { continue }
                let r = reading(p)
                seen.append(String(format: "%.2f:%@", Date().timeIntervalSince(tapped), r))
                if r != "AA" && r != "BB" { mixes += 1 }
            }
            report.append("step \(index + 1) -> \(want): " + seen.joined(separator: " "))
            if index == 0 { attachScreenshot(app, "frame-B-after-step") }
        }
        print("FRAMESTEP " + report.joined(separator: "\nFRAMESTEP "))
        XCTAssertEqual(mixes, 0, "a frame step showed one frame's active layer over the other frame's layers:\n"
                       + report.joined(separator: "\n"))
    }

    /// **What the screen shows live stays until the base that matches it is up** — quick strokes,
    /// then one eraser pass across all of them, at the owner's shape with the layer render slowed to
    /// the iPad's pace. Every screenshot from the first stroke to well after the erase is read; ink
    /// that dips and comes back, or erased ink that comes back and goes, fails.
    func testLiveInkAndErasedInkHoldUntilTheMatchingBaseLands() throws {
        try liveInkAndErasedInk(brush: 0.15)
    }

    /// The same pass with a pen thinner than the 20 px eraser, so the cut leaves a gap the probes can
    /// see — at 0.15 the stroke's end caps close the cut and the erase changes no pixel (by design).
    func testErasedGapStaysErasedWhileTheMatchingBaseLands() throws {
        try liveInkAndErasedInk(brush: 0.03)
    }

    private func liveInkAndErasedInk(brush: CGFloat) throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSlowVectorRenderMillis", "300"]
        let canvas = openOwnersScene(brush: brush, app: app)
        defer { XCUIDevice.shared.orientation = .portrait }
        let pt = paperPoints(app, canvas)
        func shot() -> ScreenshotPixels? { ScreenshotPixels(XCUIScreen.main.screenshot().image) }
        let rows = [0.2, 0.35, 0.5, 0.65]
        let probes = rows.map { y in stride(from: 0.40, through: 0.60, by: 0.01).map { pt($0, y) } }
        guard let before = shot() else { return XCTFail("no screenshot") }
        let baseline = probes.map { $0.map { before.pixel(at: $0) } }
        func inked(_ now: ScreenshotPixels) -> [Int] {
            zip(probes, baseline).map { row, old in
                zip(row, old).filter { point, was in
                    guard let a = now.pixel(at: point), let b = was else { return false }
                    return abs(Int(a.r) - Int(b.r)) + abs(Int(a.g) - Int(b.g)) + abs(Int(a.b) - Int(b.b)) > 90
                }.count
            }
        }
        var timeline: [(String, [Int])] = []
        func watch(_ label: String, for seconds: TimeInterval) {
            let start = Date()
            repeat { if let now = shot() { timeline.append((label, inked(now))) } }
            while Date().timeIntervalSince(start) < seconds
        }
        for (i, y) in rows.enumerated() {
            try fingerStroke(through: (0...16).map { pt(0.30 + 0.4 * Double($0) / 16, y) }, interval: 1.0 / 60)
            watch("stroke \(i)", for: 0.35)
        }
        watch("strokes settle", for: 2.0)
        app.buttons["toolbar.eraserButton"].tap()
        let erase = stride(from: 0.0, through: 1.0, by: 1.0 / 24).map { t in pt(0.5 + 0.02 * sin(t * 20), 0.12 + 0.66 * t) }
        try fingerStroke(through: erase, interval: 1.0 / 60)
        watch("erase", for: 2.5)
        let shotAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shotAttachment.name = "after-erase"; shotAttachment.lifetime = .keepAlways
        add(shotAttachment)
        stopRecording(app)

        let lines = timeline.map { "\($0.0): \($0.1.map(String.init).joined(separator: ","))" }
        print("HANDOFF " + lines.joined(separator: "\nHANDOFF "))
        // A row is "up" at >= half its settled ink, "down" below a fifth of it.
        var failures: [String] = []
        for row in rows.indices {
            let settled = timeline.last { $0.0 == "strokes settle" }?.1[row] ?? 0
            guard settled > 4 else { failures.append("PREMISE: row \(row) never inked (\(settled))"); continue }
            let series = timeline.prefix { $0.0 != "erase" }.map { $0.1[row] }
            if let up = series.firstIndex(where: { $0 * 2 >= settled }),
               let gap = series[up...].firstIndex(where: { $0 * 5 < settled }) {
                failures.append("row \(row): ink was up, then gone at sample \(gap), then back")
            }
            let erased = timeline.drop { $0.0 != "erase" }.map { $0.1[row] }
            if let gone = erased.firstIndex(where: { $0 * 5 < settled }),
               let back = erased[gone...].firstIndex(where: { $0 * 2 >= settled }) {
                failures.append("row \(row): erased ink came back at erase sample \(back)")
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n") + "\n" + lines.joined(separator: "\n"))
    }

    private func scrollSettings(_ app: XCUIApplication, to control: XCUIElement) {
        let menu = app.scrollViews.containing(.staticText, identifier: "Settings").firstMatch
        for _ in 0..<8 where !control.isHittable && menu.exists {
            let frame = menu.frame
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: frame.minX + 6, dy: frame.midY + frame.height * 0.35))
                .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: frame.minX + 6, dy: frame.midY - frame.height * 0.35)))
        }
    }
}
