import XCTest

/// **TODO 190, cold start: every one-tap edit of the layer stack on the owner's Test1 shows the right
/// picture, in order, and the time it takes.** The owner, Dec 5, on the installed TODO 18 build: *"hiding a
/// layer … took a few seconds to render and then it displayed the current layer on top for a second and then
/// rendered properly … Clicking the hide button is a user action that changes something on the canvas so it
/// should be classified into high priority."* His recording: the eye of an HSV Shift layer above the active
/// one, in a folder under two layers of ~7k strokes; the old picture stayed 8.5 s, then the active layer drew
/// over the layers above it (TODO 20), then the bake.
///
/// The scene is `UITestSeeds.seedHideSceneIfRequested` (`Scene` mirrors its layout). The test makes the
/// edits the way he does — eyes, a row tap, Undo and Redo, an Opacity tap, a blend mode, an effect off and
/// on, a row dragged — and after each one watches the screen at four points of the red band: under the
/// grade, under the top layer's blue post, under the lower heavy layer's green mark, and bare. On **every** screenshot from
/// the tap on, the post is never red (the active layer drawn over the layers above it) and the bare band
/// is red (the active layer never missing); the edit is **shown** at the first screenshot where all four
/// read as the edit leaves them, and **settled** once the canvas is at rest on the current frame's bake.
/// Each edit's times are printed as one `HIDESCENE` line — AGENTS.md bar 7's timed sweep reads them.
final class HideSceneUITests: PaintUITestCase {

    /// `UITestSeeds.HideScene`, which this target does not compile.
    private enum Scene {
        static let canvasSize = CGSize(width: 5000, height: 5000)
        static let currentFrame = 1
        static let activeLayer = 0
        static let gradedLayer = 1
        static let markLayer = 2
        static let postLayer = 3
        static let bandY = 0.5
        static let gradeX = 0.19
        static let postX = 0.38
        static let markX = 0.5
        static let bareX = 0.45
        /// The frame's layers, each one picture: active, graded and the two heavy ones.
        static let leaves = 4
    }

    /// What a probe reads: the band's red, the grade's turned hue, the grey stroke ungraded, the post's
    /// blue, the mark's green, or the post over the band under Multiply (dark).
    private enum Ink: String { case red, graded, grey, blue, green, dark, other }

    private func ink(_ pixel: ScreenshotPixels.RGBA?) -> Ink {
        guard let p = pixel else { return .other }
        let (r, g, b) = (Int(p.r), Int(p.g), Int(p.b))
        if r > 150 && g < 90 && b < 90 { return .red }
        if b > 150 && r < 90 && g < 90 { return .blue }
        if g > 120 && r < 90 && b < 90 { return .green }
        if r < 70 && g < 70 && b < 70 { return .dark }
        if abs(r - g) < 25 && abs(g - b) < 25 && r > 70 && r < 200 { return .grey }
        if r < 120 && (g > 120 || b > 120) { return .graded }
        return .other
    }

    private struct Reading: Equatable {
        var grade: Ink, post: Ink, mark: Ink, bare: Ink
        var code: String { [grade, post, mark, bare].map { String($0.rawValue.prefix(2)) }.joined(separator: ",") }
    }

    private func read(_ canvas: XCUIElement, paper: CGRect) -> Reading {
        let pixels = ScreenshotPixels(XCUIScreen.main.screenshot().image)
        let frame = canvas.frame
        func at(_ x: Double) -> Ink {
            let p = onHost(paper, x, Scene.bandY)
            return ink(pixels?.pixel(at: CGPoint(x: frame.minX + p.dx * frame.width, y: frame.minY + p.dy * frame.height)))
        }
        return Reading(grade: at(Scene.gradeX), post: at(Scene.postX), mark: at(Scene.markX), bare: at(Scene.bareX))
    }

    /// Whether the bake bar (`TimelineBakeBar.encode`: `a|b-c`) still marks `frame` unbaked.
    private func barCovers(_ value: String, _ frame: Int) -> Bool {
        value.split(separator: "|").contains { span in
            let ends = span.split(separator: "-").compactMap { Int($0.filter(\.isNumber)) }
            guard let first = ends.first else { return false }
            return (first ... (ends.last ?? first)).contains(frame)
        }
    }

    private func currentFrameSettled(_ app: XCUIApplication) -> Bool {
        sandwichState(app) == "rest" && !barCovers(bakeBarValue(app), Scene.currentFrame)
    }

    private struct Timing {
        let name: String; let shown: Double?; let settled: Double?; let wrong: [String]
        /// Canvas-sized walks the live pairs made while the edit was watched (`walks:`' third count), and
        /// how many pairs were asked for (`rebuilds:`).
        let pairWalks: Int; let pairsAsked: Int
    }

    /// `walks:` is `all,pairStarted,pairCompleted,bake,…`.
    private func pairWalksCompleted(_ field: String) -> Int {
        let counts = field.split(separator: ",").compactMap { Int($0) }
        return counts.count > 2 ? counts[2] : 0
    }

    /// Makes one edit (`act` ends with the tap that makes it, and the clock starts there) and watches the
    /// screen until it is shown and settled, or `limit` seconds.
    /// `then` runs after the clock has started — a tap that only clears the screen for the probes.
    private func timeEdit(_ app: XCUIApplication, _ canvas: XCUIElement, paper: CGRect, _ name: String,
                          expect: Reading, limit: TimeInterval = 40, act: () -> Void,
                          then: (() -> Void)? = nil) -> Timing {
        let walksBefore = readField(app, "walks:")
        let rebuildsBefore = Int(readField(app, "rebuilds:")) ?? 0
        act()
        let tapped = Date()
        then?()
        var shown: Double?, settled: Double?
        var wrong: [String] = [], samples: [String] = []
        while Date().timeIntervalSince(tapped) < limit {
            let reading = read(canvas, paper: paper)
            let seconds = Date().timeIntervalSince(tapped)
            let state = sandwichState(app)
            samples.append(String(format: "%.2f:%@:%@", seconds, state, reading.code))
            if reading.post == .red || reading.bare != .red {
                wrong.append(String(format: "%.2f s %@ %@", seconds, state, reading.code))
                if wrong.count <= 3 { attachScreenshot(XCUIScreen.main, String(format: "%@-wrong-%.2f", name, seconds)) }
            }
            if shown == nil, reading == expect { shown = seconds }
            if shown != nil, currentFrameSettled(app) {
                settled = Date().timeIntervalSince(tapped)
                // One more look after the bake is up: the picture it shows must be the edit's too.
                let last = read(canvas, paper: paper)
                if last != expect { wrong.append("settled on \(last.code)") }
                break
            }
        }
        // `walks:` all,pairStarted,pairCompleted,bake — before and after: a walk of the ~7k strokes done
        // twice for one edit shows here. `r1last:` the last answer's name, wait and run in ms.
        print(String(format: "HIDESCENE %@ shown %@ s settled %@ s wrong %d; walks %@ -> %@ rebuilds %ld -> %@ r1last %@ pairStale %@ tdb %@; samples %@; budget %@ refusedBy %@",
                     name, shown.map { String(format: "%.2f", $0) } ?? "never",
                     settled.map { String(format: "%.2f", $0) } ?? "never", wrong.count,
                     walksBefore, readField(app, "walks:"), rebuildsBefore, readField(app, "rebuilds:"), readField(app, "r1last:"),
                     readField(app, "pairStale:"), readField(app, "tdb:"), samples.joined(separator: " "), readField(app, "budget:"), readField(app, "refusedBy:")))
        attachScreenshot(XCUIScreen.main, "\(name)-end")
        return Timing(name: name, shown: shown, settled: settled, wrong: wrong,
                      pairWalks: pairWalksCompleted(readField(app, "walks:")) - pairWalksCompleted(walksBefore),
                      pairsAsked: (Int(readField(app, "rebuilds:")) ?? 0) - rebuildsBefore)
    }

    func testEveryOneTapStackEditShowsTheRightPictureInOrder() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedHideScene",
                                "-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes),
                                "-uiTestContentsCensus"]
        XCTAssertTrue(launchIntoEditor(app, size: Scene.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 5000×5000 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        // Only the frame on screen: the pre-scheduler base cannot bake all three in 300 s.
        let baked = NSPredicate { _, _ in self.currentFrameSettled(app) }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: baked, object: nil)], timeout: 400),
                       .completed, "PREMISE: frame \(Scene.currentFrame) baked; bar \(bakeBarValue(app))")
        let paper = paperRect(in: canvas, canvasSize: Scene.canvasSize)
        openLayerPanel(app)
        let rest = Reading(grade: .graded, post: .blue, mark: .green, bare: .red)
        let before = read(canvas, paper: paper)
        attachScreenshot(XCUIScreen.main, "before")
        XCTAssertEqual(before.code, rest.code, "PREMISE: the scene at rest, graded, in order")

        func row(_ layer: Int) -> XCUIElement { app.staticTexts["layerPanel.row.\(layer)"] }
        func eye(_ layer: Int) -> XCUIElement { app.buttons["layerPanel.row.\(layer).visibility"] }
        func exists(_ element: XCUIElement, _ what: String) -> XCUIElement {
            XCTAssertTrue(element.waitForExistence(timeout: 5), "setup: \(what)")
            return element
        }
        var timings: [Timing] = []
        func edit(_ name: String, _ expect: Reading, then: (() -> Void)? = nil, _ act: () -> Void) {
            timings.append(timeEdit(app, canvas, paper: paper, name, expect: expect, act: act, then: then))
        }
        var graded = rest
        graded.grade = .red

        // TODO 20's at rest: the selection alone never reorders the stack.
        edit("select-other", rest) { exists(row(Scene.markLayer), "row 2").tap() }
        edit("select-active", rest) { exists(row(Scene.activeLayer), "row 0").tap() }
        // The grade visible: a live pair over the hosts (an effect above the active layer).
        var markHidden = rest
        markHidden.mark = .red
        edit("hide-layer", markHidden) { exists(eye(Scene.markLayer), "row 2's eye").tap() }
        edit("show-layer", rest) { exists(eye(Scene.markLayer), "row 2's eye").tap() }
        // The owner's: the grade hidden, and back.
        edit("hide-grade", graded) { exists(eye(Scene.gradedLayer), "row 1's eye").tap() }
        edit("undo-hide", rest) { exists(app.buttons["sideToolbar.undoButton"], "Undo").tap() }
        edit("redo-hide", graded) { exists(app.buttons["sideToolbar.redoButton"], "Redo").tap() }
        edit("show-grade", rest) { exists(eye(Scene.gradedLayer), "row 1's eye").tap() }
        // Opacity: the slider's thumb pulled to its low end, then back; the clock starts at the release.
        let opacity = app.sliders["layerPanel.row.\(Scene.markLayer).opacity"]
        func slide(from: CGFloat, to: CGFloat) {
            let slider = exists(opacity, "row 2's Opacity")
            slider.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)))
        }
        edit("opacity-down", markHidden) { slide(from: 0.97, to: -0.05) }
        edit("opacity-up", rest) { slide(from: 0.03, to: 1.05) }
        // A blend mode on the top layer: the blue post multiplied over the red band.
        func closeOptions() {
            let close = app.buttons["layerOptions.close"].firstMatch
            if close.waitForExistence(timeout: 3) { close.tap() }
        }
        func blend(_ layer: Int, _ item: String) {
            if !row(layer).exists { openLayerPanel(app) }
            let r = exists(row(layer), "row \(layer)")
            r.tap()
            r.tap()
            exists(app.buttons["layerOptions.blendModeButton"], "the Blend Mode menu").tap()
            exists(app.buttons["layerOptions.blendMode.\(item)"], "the menu's \(item)").tap()
            // The options panel covers the paper: closed inside the edit, so its time includes the close.
            closeOptions()
        }
        // Opening a row's options selects it: the owner's active layer is selected again between edits,
        // untimed, so every edit is made with the stack the scene describes (and the selected graded
        // layer's settings bar, which opens over the paper, stays closed).
        func reselectActive() {
            if !row(Scene.activeLayer).exists { openLayerPanel(app) }
            tapWhenHittable(row(Scene.activeLayer), "row \(Scene.activeLayer)")
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                self.currentFrameSettled(app) }, object: nil)], timeout: 40)
        }
        var multiplied = rest
        multiplied.post = .dark
        edit("blend-multiply", multiplied) { blend(Scene.postLayer, "multiply") }
        reselectActive()
        edit("blend-normal", rest) { blend(Scene.postLayer, "normal") }
        reselectActive()
        // The grade's effect off (Normal) and on again — TODO 18's switch.
        var ungraded = rest
        ungraded.grade = .grey
        edit("effect-off", ungraded) { blend(Scene.gradedLayer, "normal") }
        reselectActive()
        // Back on by Undo: picking HSV Shift again would start it from its defaults, not the half turn. The
        // Undo selects the graded layer again, whose settings bar then covers the probes: the active row is
        // tapped once the clock has started.
        edit("effect-on-undo", rest, then: { self.tapWhenHittable(row(Scene.activeLayer), "row 0") }) {
            exists(app.buttons["sideToolbar.undoButton"], "Undo").tap()
        }
        // Reorder: the active layer dragged above the graded one leaves the grade only the paper to turn, so
        // the band under it is red; Undo puts it back. The clock starts at the drop.
        edit("reorder", graded) {
            dragRow(layerCell(app, layerIndex: Scene.activeLayer), onto: layerCell(app, layerIndex: Scene.gradedLayer),
                    dropDY: 0.05)
        }
        edit("reorder-undo", rest) { exists(app.buttons["sideToolbar.undoButton"], "Undo").tap() }

        let table = timings.map { t in
            "\(t.name)=\(t.shown.map { String(format: "%.2f", $0) } ?? "never")/\(t.settled.map { String(format: "%.2f", $0) } ?? "never")"
        }
        print("HIDESCENE table (shown/settled s): \(table.joined(separator: " "))")
        // The same table for tools/ship-gate.sh's sweep (the edit is a tap: its act is not timed apart).
        app.buttons["toolbar.galleryButton"].tap()
        ToolSceneUITestCase.attachSweepTable(self, tag: "HIDESCENE", build: ToolSceneUITestCase.galleryBuildLabel(app),
                                             steps: timings.map {
            ToolSceneUITestCase.Step(name: $0.name, act: 0, shown: $0.shown, settled: $0.settled, wrong: $0.wrong, odd: 0,
                                     bound: 40)
        })
        for t in timings {
            XCTAssertEqual(t.wrong, [], "\(t.name): a wrong picture on screen (the active layer over the layers above it, or missing)")
            XCTAssertNotNil(t.shown, "\(t.name): the edit never showed")
            // One edit walks each of the frame's four layers at most once: a pair that walked one twice
            // had its own strips evict the pictures it had just made (`VectorRenderCache.pinning`).
            XCTAssertLessThanOrEqual(t.pairWalks, Scene.leaves,
                                     "\(t.name): the live pairs walked \(t.pairWalks) layer pictures for one edit")
        }
        // An edit the bake has not caught up with is answered by a live pair, not left to the bake (R3):
        // these four waited 3–14 s for it once the budget had taken the hidden pair.
        for t in timings where ["hide-grade", "opacity-down", "blend-multiply", "effect-off"].contains(t.name) {
            XCTAssertGreaterThan(t.pairsAsked, 0, "\(t.name): no live pair was asked for; the edit waited for the bake")
        }
    }
}
