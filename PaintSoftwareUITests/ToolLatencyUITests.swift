import XCTest

/// **The timed tool sweep: every tool, from the touch to the correct picture, on a Test1-shaped scene.**
/// AGENTS.md bar 7 asks every install to time "every tool and every one-tap layer-stack edit" against the
/// installed build and the pre-scheduler base. `HideSceneUITests` times the stack edits; nothing timed the
/// tools, and the owner's first minute on `d2adfd87` found an undone stroke staying on screen ~1.2 s.
///
/// The scene is `ToolSceneSeed` (`-uiTestSeedToolScene`; `Scene` mirrors its layout): 5000², one folder of
/// the active layer, an HSV-graded layer over it and two heavy layers with the owner's per-frame stroke
/// counts (6,900 in all), five frames, baked before the first action. Each action is made the artist's
/// way (a finger path where the pencil cannot be synthesised) and the screen is then read at the probes
/// the scene draws; the action is **shown** at the first screenshot where every probe reads as the action
/// leaves it, and **settled** once the canvas is at rest on the frame's bake. `act` is how long the
/// gesture itself took to return (XCUITest waits for the app's main thread, so a main-thread stall inside
/// the gesture shows there). A reading with the post red or the bare band not red is **wrong** (the active
/// layer drawn over the layers above it, or missing); one that is neither the picture before nor the one
/// expected is **odd** (a half-made picture). Each action prints one `TOOLSCENE` line with the app's own
/// counters before and after; the table line at the end is what the batch's timed sweep reads.
final class ToolLatencyUITests: PaintUITestCase {

    /// `ToolSceneSeed.ToolScene`, which this target does not compile.
    private enum Scene {
        static let canvasSize = CGSize(width: 5000, height: 5000)
        static let frames = 5
        /// 0-based, as the seed and the bake bar count.
        static let currentFrame = 2
        static let activeLayer = 0
        static let upperLayer = 3
        static func flagX(_ frame: Int) -> Double { 0.07 + 0.05 * Double(frame) }
        static let flagY = 0.40
    }

    private enum Ink: String { case red, graded, grey, blue, green, dark, white, other }

    private func ink(_ pixel: ScreenshotPixels.RGBA?) -> Ink {
        guard let p = pixel else { return .other }
        let (r, g, b) = (Int(p.r), Int(p.g), Int(p.b))
        if r > 235 && g > 235 && b > 235 { return .white }
        if r > 150 && g < 90 && b < 90 { return .red }
        if b > 150 && r < 90 && g < 90 { return .blue }
        if g > 120 && r < 90 && b < 90 { return .green }
        if r < 70 && g < 70 && b < 70 { return .dark }
        if abs(r - g) < 25 && abs(g - b) < 25 && r > 70 && r < 200 { return .grey }
        if r < 120 && (g > 120 || b > 120) { return .graded }
        return .other
    }

    /// A point of the paper the scene draws something known at. `thin`: a pen line of the default nib,
    /// read as dark if any of seven screen rows around the point is.
    private struct Probe { let name: String; let x: Double; let y: Double; var thin = false }

    private static let probes: [Probe] = [
        Probe(name: "grade", x: 0.19, y: 0.5), Probe(name: "post", x: 0.38, y: 0.5),
        Probe(name: "mark", x: 0.5, y: 0.5), Probe(name: "bare", x: 0.45, y: 0.5),
        Probe(name: "erase", x: 0.70, y: 0.5),
        Probe(name: "pen", x: 0.71, y: 0.37, thin: true), Probe(name: "pen2", x: 0.65, y: 0.56, thin: true),
        Probe(name: "fill", x: 0.80, y: 0.60),
        Probe(name: "blockOld", x: 0.61, y: 0.42), Probe(name: "blockNew", x: 0.69, y: 0.42),
        Probe(name: "liquify", x: 0.30, y: 0.575),
    ] + (0..<Scene.frames).map { Probe(name: "flag\($0)", x: Scene.flagX($0), y: Scene.flagY) }

    /// The probes above Select's panel and the Move bar, which stand over the band while they are up
    /// (the first frame's flag is under the left rail Select's sliders stand on).
    private static let aboveTheBand = Set(["pen", "blockOld", "blockNew"] + (1..<Scene.frames).map { "flag\($0)" })

    /// The probes clear of the layer rail, for an action made with it open.
    private static let leftProbes = Set(probes.filter { $0.x <= 0.5 }.map(\.name))

    private typealias Reading = [String: Ink]

    private func code(_ reading: Reading, _ names: Set<String>? = nil) -> String {
        Self.probes.filter { names?.contains($0.name) ?? true }.compactMap { probe in
            reading[probe.name].map { "\(probe.name)=\($0.rawValue.prefix(2))" }
        }.joined(separator: ",")
    }

    /// The scene at rest on `frame`: what every probe reads with no tool's mark on it.
    private func rest(frame: Int = Scene.currentFrame) -> Reading {
        var reading: Reading = ["grade": .graded, "post": .blue, "mark": .green, "bare": .red, "erase": .red,
                                "pen": .white, "pen2": .white, "fill": .white, "blockOld": .red,
                                "blockNew": .white, "liquify": .white]
        for f in 0..<Scene.frames { reading["flag\(f)"] = f == frame ? .red : .white }
        if frame != Scene.currentFrame {
            // The ring, the block and the grab's stroke are the current frame's alone.
            reading["blockOld"] = .white
        }
        return reading
    }

    /// The canvas view's transform as `xform:` publishes it — the display scale and the offset in points
    /// about the host's centre — or identity where the field is missing.
    private func transform(_ app: XCUIApplication) -> (scale: Double, dx: Double, dy: Double) {
        let parts = readField(app, "xform:").split(separator: ",").compactMap { Double($0) }
        return parts.count == 4 && parts[0] > 0 ? (parts[0], parts[2], parts[3]) : (1, 0, 0)
    }

    /// One screenshot, read at every probe where the probe is on the visible canvas.
    private func read(_ app: XCUIApplication, _ canvas: XCUIElement, paper: CGRect,
                      view: (scale: Double, dx: Double, dy: Double), band: ClosedRange<Double>) -> (Reading, Double) {
        let pixels = ScreenshotPixels(XCUIScreen.main.screenshot().image)
        let frame = canvas.frame
        func screen(_ x: Double, _ y: Double) -> CGPoint? {
            let p = onHost(paper, x, y)
            let fx = 0.5 + (Double(p.dx) - 0.5) * view.scale + view.dx / Double(frame.width)
            let fy = 0.5 + (Double(p.dy) - 0.5) * view.scale + view.dy / Double(frame.height)
            guard fx > 0.06, fx < 0.90, band.contains(fy) else { return nil }
            return CGPoint(x: frame.minX + fx * frame.width, y: frame.minY + fy * frame.height)
        }
        var reading: Reading = [:]
        for probe in Self.probes {
            guard let point = screen(probe.x, probe.y) else { continue }
            if probe.thin {
                // The default nib at fit is about a point wide and reads anti-aliased grey.
                let inks = (-3...3).map { ink(pixels?.pixel(at: CGPoint(x: point.x, y: point.y + CGFloat($0)))) }
                reading[probe.name] = inks.contains(where: { $0 == .dark || $0 == .grey }) ? .dark : inks[3]
            } else {
                reading[probe.name] = ink(pixels?.pixel(at: point))
            }
        }
        // The blank edge: two rows of bare paper above and below the probes, white wherever on screen.
        var blank = 0, seen = 0
        for y in [0.37, 0.63] {
            for column in 0...18 {
                guard let point = screen(0.05 + 0.05 * Double(column), y) else { continue }
                seen += 1
                if ink(pixels?.pixel(at: point)) != .white { blank += 1 }
            }
        }
        return (reading, seen == 0 ? 0 : Double(blank) / Double(seen))
    }

    /// Whether the bake bar (`TimelineBakeBar.encode`: `a|b-c`) still marks `frame` unbaked.
    private func barCovers(_ value: String, _ frame: Int) -> Bool {
        value.split(separator: "|").contains { span in
            let ends = span.split(separator: "-").compactMap { Int($0.filter(\.isNumber)) }
            guard let first = ends.first else { return false }
            return (first ... (ends.last ?? first)).contains(frame)
        }
    }

    private func frameSettled(_ app: XCUIApplication, _ frame: Int) -> Bool {
        sandwichState(app) == "rest" && !barCovers(bakeBarValue(app), frame)
    }

    /// A counter field, or `-` on a build that does not publish it.
    private func field(_ app: XCUIApplication, _ prefix: String) -> String {
        let value = readField(app, prefix)
        return value.hasPrefix("?(") ? "-" : value
    }

    private struct Timing {
        let name: String; let act: Double; let shown: Double?; let settled: Double?
        let wrong: [String]; let odd: Int
    }

    func testEveryToolShowsTheRightPictureAndHowLongItTakes() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedToolScene",
                                "-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes),
                                "-uiTestContentsCensus"]
        XCTAssertTrue(launchIntoEditor(app, size: Scene.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 5000×5000 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        // The owner's Test1 has the onion skin off (his Dec 7 recording); a new document has it on.
        let onion = app.buttons["timeline.onionSkinToggle"]
        if onion.waitForExistence(timeout: 5), (onion.value as? String) == "on" { onion.tap() }
        let bakeStarted = Date()
        let allBaked = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.sandwichState(app) == "rest" && self.bakeBarValue(app) == "" }, object: nil)], timeout: 600) == .completed
        print(String(format: "TOOLSCENE setup: every frame baked %@ in %.1f s; bar \"%@\"", allBaked ? "yes" : "NO",
                     Date().timeIntervalSince(bakeStarted), bakeBarValue(app)))
        XCTAssertTrue(frameSettled(app, Scene.currentFrame), "PREMISE: frame \(Scene.currentFrame + 1) baked; bar \(bakeBarValue(app))")
        let paper = paperRect(in: canvas, canvasSize: Scene.canvasSize)
        let band = Double(toolbarBottom(app, canvas)) + 0.01 ... Double(dockTop(app, canvas)) - 0.01
        let fit = (scale: 1.0, dx: 0.0, dy: 0.0)
        let undo = app.buttons["sideToolbar.undoButton"], redo = app.buttons["sideToolbar.redoButton"]
        let forward = app.buttons["timeline.stepForwardButton"], back = app.buttons["timeline.stepBackButton"]
        func at(_ x: Double, _ y: Double) -> CGVector { onHost(paper, x, y) }
        func exists(_ element: XCUIElement, _ what: String) -> XCUIElement {
            XCTAssertTrue(element.waitForExistence(timeout: 5), "setup: \(what)")
            return element
        }
        func row(_ layer: Int) -> XCUIElement { app.staticTexts["layerPanel.row.\(layer)"] }
        func currentFrame() -> Int { (readFrameLabel(app)?.current ?? Scene.currentFrame + 1) - 1 }
        func waitSettled(_ timeout: TimeInterval = 40) {
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                self.frameSettled(app, currentFrame()) }, object: nil)], timeout: timeout)
        }

        let (before, beforeBlank) = read(app, canvas, paper: paper, view: fit, band: band)
        attachScreenshot(XCUIScreen.main, "before")
        // Checked at the end, so a run whose probe is off still times every other action.
        let premise = code(before) == code(rest()) && beforeBlank == 0
        print("TOOLSCENE premise \(premise ? "ok" : "FAILED"): \(code(before)) blank \(beforeBlank)")

        var timings: [Timing] = []
        var previous = before
        /// Makes one action (`act` ends with the touch that makes it; the clock starts as it returns) and
        /// watches the screen until `expect` shows and the frame settles, or `limit` seconds.
        func time(_ name: String, _ expect: Reading, only names: Set<String>? = nil, limit: TimeInterval = 30,
                  frameChanges: Bool = false,
                  view: (() -> (scale: Double, dx: Double, dy: Double))? = nil, blankEdge: Bool = false,
                  _ act: () -> Void) {
            let counters = ["rasterizes:", "walks:", "rebuilds:", "r1late:", "presented:", "fillsQueued:"]
            let countersBefore = counters.map { field(app, $0) }
            let currentFrameBefore = currentFrame()
            let started = Date()
            act()
            let tapped = Date()
            let actSeconds = tapped.timeIntervalSince(started)
            let viewNow = view?() ?? fit
            let wanted = names ?? Set(expect.keys)
            var shown: Double?, settled: Double?
            var wrong: [String] = [], samples: [String] = []
            var odd = 0, lastAt = 0.0, maxGap = 0.0
            var reading = previous
            while Date().timeIntervalSince(tapped) < limit {
                let (now, blank) = read(app, canvas, paper: paper, view: viewNow, band: band)
                reading = now
                let seconds = Date().timeIntervalSince(tapped)
                maxGap = max(maxGap, seconds - lastAt)
                lastAt = seconds
                let state = sandwichState(app)
                let looked = now.filter { wanted.contains($0.key) }
                let right = looked.allSatisfy { expect[$0.key] == $0.value } && !looked.isEmpty
                    && (!blankEdge || blank == 0)
                samples.append(String(format: "%.2f:%@:%@%@", seconds, state, right ? "ok" : code(now, wanted),
                                      blankEdge ? String(format: ":b%.2f", blank) : ""))
                // Wrong: the active layer over the layers above it (the post red), or missing (the bare
                // band, or this frame's flag, not red).
                let flag = "flag\(currentFrameBefore)"
                if looked["post"] == .red || (looked["bare"].map { $0 != .red } ?? false)
                    || (!frameChanges && (looked[flag].map { $0 != .red } ?? false)) {
                    wrong.append(String(format: "%.2f s %@ %@", seconds, state, code(now, wanted)))
                    if wrong.count <= 2 { attachScreenshot(XCUIScreen.main, String(format: "%@-wrong-%.2f", name, seconds)) }
                } else if !right, looked.contains(where: { previous[$0.key] != $0.value }) {
                    odd += 1
                }
                if shown == nil, right { shown = seconds }
                if shown != nil, frameSettled(app, currentFrame()) {
                    settled = Date().timeIntervalSince(tapped)
                    break
                }
            }
            let after = counters.map { field(app, $0) }
            print(String(format: "TOOLSCENE %@ act %.2f s shown %@ s settled %@ s wrong %d odd %d maxGap %.2f s; %@; r1last %@ r1lateBy %@ budget %@ refusedBy %@; samples %@",
                         name, actSeconds, shown.map { String(format: "%.2f", $0) } ?? "never",
                         settled.map { String(format: "%.2f", $0) } ?? "never", wrong.count, odd, maxGap,
                         zip(counters, zip(countersBefore, after)).map { "\($0.0)\($0.1.0)->\($0.1.1)" }.joined(separator: " "),
                         field(app, "r1last:"), field(app, "r1lateBy:"), field(app, "budget:"), field(app, "refusedBy:"),
                         samples.joined(separator: " ")))
            attachScreenshot(XCUIScreen.main, "\(name)-end")
            timings.append(Timing(name: name, act: actSeconds, shown: shown, settled: settled, wrong: wrong, odd: odd))
            previous = reading
        }
        func with(_ base: Reading, _ changes: [String: Ink]) -> Reading { base.merging(changes) { $1 } }

        // The layer stack and the tools: a selection and a tool switch change no picture.
        openLayerPanel(app)
        time("layer-select-other", rest(), only: Self.leftProbes) { exists(row(2), "row 2").tap() }
        time("layer-select-back", rest(), only: Self.leftProbes) { exists(row(Scene.activeLayer), "row 0").tap() }
        closeLayerRail(app)
        waitSettled()
        time("tool-to-eraser", rest()) { exists(app.buttons["toolbar.eraserButton"], "Eraser").tap() }
        time("tool-to-brush", rest()) { exists(app.buttons["toolbar.brushButton"], "Brush").tap() }

        // The pen: a stroke, its Undo, its Redo (the owner's first minute on d2adfd87).
        let inked = with(rest(), ["pen": .dark])
        time("pen-stroke", inked) { drawLine(on: canvas, from: at(0.56, 0.37), to: at(0.86, 0.37)) }
        time("pen-undo", rest()) { exists(undo, "Undo").tap() }
        time("pen-redo", inked) { exists(redo, "Redo").tap() }

        // The eraser on the stroke just drawn — Cut, a new document's mode, with playcheck's wide nib — and
        // its Undo; then the stroke undone, and the Erase mode across the band (whose round ends would
        // close a Cut's gap) and its Undo.
        selectVectorEraserMode(app, "Cut")
        setBrushSize(app, tool: "eraser", normalized: 0.35)
        closeEraserPanel(app)
        waitSettled()
        time("eraser-cut", rest()) { dragOnCanvas(app, from: at(0.71, 0.35), to: at(0.71, 0.39)) }
        time("eraser-cut-undo", inked) { undo.tap() }
        undo.tap()
        waitSettled()
        selectVectorEraserMode(app, "Erase")
        waitSettled()
        time("eraser-erase", with(rest(), ["erase": .white])) {
            dragOnCanvas(app, from: at(0.70, 0.45), to: at(0.70, 0.55))
        }
        time("eraser-erase-undo", rest()) { undo.tap() }

        // A fill tap inside the ring, and its Undo.
        XCTAssertTrue(openFillPanel(app), "setup: the fill panel")
        app.buttons["toolbar.fillButton"].tap()
        waitSettled()
        time("fill-tap", with(rest(), ["fill": .dark])) { canvas.coordinate(withNormalizedOffset: at(0.80, 0.60)).tap() }
        time("fill-undo", rest()) { undo.tap() }

        // The rectangle selection around the block, Move, a drag a twelfth of the paper right, Done, Undo.
        exists(app.buttons["toolbar.selectButton"], "Select").tap()
        exists(app.buttons["selectPanel.mode.rectangle"], "the rectangle mode").tap()
        waitSettled()
        time("select-rectangle", rest(), only: Self.aboveTheBand) {
            dragOnCanvas(app, from: at(0.57, 0.395), to: at(0.655, 0.445))
        }
        time("move-lift", rest(), only: Self.aboveTheBand) {
            app.buttons["toolbar.moveButton"].tap()
            _ = app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5)
        }
        let moved = with(rest(), ["blockOld": .white, "blockNew": .red])
        time("move-drag", moved, only: Self.aboveTheBand) {
            let grab = canvas.coordinate(withNormalizedOffset: at(0.61, 0.42))
            grab.press(forDuration: 0.5, thenDragTo: grab.withOffset(CGVector(dx: canvas.frame.width * paper.width * 0.08, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        time("move-done", moved, only: Self.aboveTheBand) { exists(app.buttons["moveBar.doneButton"], "Done").tap() }
        time("move-undo", rest(), only: Self.aboveTheBand) { undo.tap() }
        // The selection is dropped, or Liquify below would act inside it alone.
        if !app.buttons["selectPanel.deselectButton"].exists { app.buttons["toolbar.selectButton"].tap() }
        let deselect = app.buttons["selectPanel.deselectButton"]
        if deselect.waitForExistence(timeout: 5), deselect.isEnabled { deselect.tap() }
        if app.buttons["selectPanel.mode.rectangle"].exists { app.buttons["toolbar.selectButton"].tap() }

        // Liquify: the grab stroke's end carried up off the paper's bare middle, and its Undo.
        exists(app.buttons["toolbar.liquifyButton"], "Liquify").tap()
        waitSettled()
        time("liquify-drag", with(rest(), ["liquify": .red])) {
            canvas.coordinate(withNormalizedOffset: at(0.30, 0.60))
                .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: at(0.30, 0.57)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        time("liquify-undo", rest()) { undo.tap() }
        time("tool-liquify-to-brush", rest()) { app.buttons["toolbar.brushButton"].tap() }

        // A stroke on the top heavy layer (3,418 strokes on this frame), not the active one's.
        openLayerPanel(app)
        exists(row(Scene.upperLayer), "row 3").tap()
        closeLayerRail(app)
        waitSettled()
        time("other-layer-stroke", with(rest(), ["pen2": .dark])) {
            drawLine(on: canvas, from: at(0.56, 0.56), to: at(0.74, 0.56))
        }
        time("other-layer-undo", rest()) { undo.tap() }
        openLayerPanel(app)
        exists(row(Scene.activeLayer), "row 0").tap()
        closeLayerRail(app)
        waitSettled()

        // Frames: a step each way and a scrub along the ruler over two frames.
        time("frame-next", rest(frame: Scene.currentFrame + 1), frameChanges: true) { exists(forward, "Step forward").tap() }
        time("frame-previous", rest(), frameChanges: true) { exists(back, "Step back").tap() }
        let ruler = app.otherElements["timeline.ruler"]
        let celFrom = app.otherElements["timeline.cel.0.\(Scene.currentFrame)"]
        let celTo = app.otherElements["timeline.cel.0.\(Scene.currentFrame + 2)"]
        if ruler.waitForExistence(timeout: 5), celFrom.exists, celTo.exists {
            let start = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            time("scrub-two-frames", rest(frame: Scene.currentFrame + 2), frameChanges: true) {
                start.withOffset(CGVector(dx: celFrom.frame.midX - ruler.frame.minX, dy: 0))
                    .press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: celTo.frame.midX - ruler.frame.minX, dy: 0)),
                           withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            print("TOOLSCENE scrub landed on frame \(currentFrame() + 1)")
        } else {
            print("TOOLSCENE scrub-two-frames not timed: ruler \(ruler.exists) cels \(celFrom.exists),\(celTo.exists)")
        }
        while currentFrame() != Scene.currentFrame {
            (currentFrame() < Scene.currentFrame ? forward : back).tap()
        }
        waitSettled()

        // Pan and zoom: the picture where it should be and no blank paper, from the fingers' lift.
        let atFit = transform(app)
        let viewNow = { () -> (scale: Double, dx: Double, dy: Double) in
            let now = self.transform(app)
            return (now.scale / atFit.scale, now.dx - atFit.dx, now.dy - atFit.dy)
        }
        time("pan", rest(), view: viewNow, blankEdge: true) { try? self.panAboveTheDock(app, canvas, stagger: 0) }
        time("pan-back", rest(), view: viewNow, blankEdge: true) {
            try? self.panAboveTheDock(app, canvas, stagger: 0, delta: CGVector(dx: -60, dy: -40))
        }
        time("zoom-in", rest(), view: viewNow, blankEdge: true) { try? self.pinchAboveTheDock(app, canvas, scale: 2.5) }
        time("zoom-out", rest(), view: viewNow, blankEdge: true) { try? self.pinchAboveTheDock(app, canvas, scale: 0.4) }

        func seconds(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "never" }
        print("TOOLSCENE table (act/shown/settled s, wrong, odd): " + timings.map {
            "\($0.name)=\(String(format: "%.2f", $0.act))/\(seconds($0.shown))/\(seconds($0.settled)),w\($0.wrong.count),o\($0.odd)"
        }.joined(separator: " "))
        XCTAssertTrue(premise, "PREMISE: the scene at rest, every probe on screen and as drawn: \(code(before)) blank \(beforeBlank)")
        for t in timings {
            XCTAssertEqual(t.wrong, [], "\(t.name): a wrong picture on screen (the active layer over the layers above it, or missing)")
            XCTAssertNotNil(t.shown, "\(t.name): the right picture never showed")
        }
    }
}
