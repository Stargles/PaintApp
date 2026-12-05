import XCTest

/// **TODO (18), cold start: a layer's effect switched on and back off, and the canvas and the bake bars
/// settle.** The owner, Dec 3: *"when i switch back from hsv to normal, my canvas does not properly
/// update. On the bottom I can see that the yellow bars on the frames are taking forever to load."* His
/// scene's shape (`launchOwnersScene`: 5000², five vector layers, the iPad 9's budget), baked, then the
/// path he took — the layer row, Blend Mode, HSV Shift, and later Blend Mode, Normal — asserting what is
/// drawn (each visible layer's ink row for the frame on screen) and what the timeline shows (the bake
/// bar's string, `""` once every frame is baked), each within a bound.
final class EffectSwitchSettleUITests: PaintUITestCase {

    /// The whole scene baked from cold takes 1–8 s on this simulator (SCHEDULER_DESIGN.md S4's gate);
    /// a switch dirties every frame, so it may take that again, twice over for a busy machine.
    private let bakeBound: TimeInterval = 30
    /// **The bake bound is a wall clock, so it is opt-in** (docs/TESTING.md: no wall-clock assertion in a
    /// four-clone run or the fast tier; `DabCostBench`'s `PAINTAPP_PADCAP` is the pattern). The seconds are
    /// printed on every run (`EFFECTSWITCH … bars … s`); `TEST_RUNNER_PAINTAPP_BAKEBOUND=1` asserts them. The
    /// Release playcheck owns the owner's HSV-settle bar (`tools/playcheck.sh`, "under HSV").
    private let assertsTheBakeBound = ProcessInfo.processInfo.environment["PAINTAPP_BAKEBOUND"] != nil
    /// A switch is an answer (SCHEDULER.md R1): the canvas shows the switched scene well inside this.
    private let canvasBound: TimeInterval = 5

    /// `framesShown`'s reading — which frame's ink row each layer shows, 0.8 across the paper — taken
    /// from a screenshot of the whole screen: with the effect bar up, `canvas.host`'s own screenshot is
    /// refused ("does not exist") although the element resolves. Layers whose rows sit under the dock
    /// (`visible`, read once before any panel opens), under an effect's bar or off the screen are left out.
    /// Each reading is `"<layer>:<frame>"`, or `"<layer>:-"` where the row shows no single frame's ink.
    private func rowsShown(_ app: XCUIApplication, _ canvas: XCUIElement, paper: CGRect, visible: CGRect) -> [String] {
        let frame = canvas.frame
        // An effect's settings bar stays up over the lower canvas while its layer is current.
        let bar = app.staticTexts["layerOptions.subMenuTitle"]
        let barTop = bar.exists ? bar.frame.minY - 24 : .infinity
        guard let pixels = ScreenshotPixels(XCUIScreen.main.screenshot().image), frame.height > 0 else { return [] }
        return (0..<OwnersScene.layers).compactMap { layer -> String? in
            let points = (0..<OwnersScene.frames).map { index -> CGPoint in
                let at = onHost(paper, 0.8, OwnersScene.row(layer: layer, frame: index))
                return CGPoint(x: frame.minX + at.dx * frame.width, y: frame.minY + at.dy * frame.height)
            }
            let rows = (0..<OwnersScene.frames).map { OwnersScene.row(layer: layer, frame: $0) }
            guard rows.allSatisfy({ onHost(paper, 0.8, $0).dy > visible.minY && onHost(paper, 0.8, $0).dy < visible.maxY })
            else { return nil }
            let samples = points.map { pixels.pixel(at: $0) }
            guard samples.allSatisfy({ $0 != nil }), points.allSatisfy({ $0.y < barTop }) else { return nil }
            let inked = samples.indices.filter { isInk(samples[$0]) }
            return "\(layer):" + (inked.count == 1 ? String(inked[0]) : "-")
        }
    }

    /// Seconds until `condition` holds, or nil past `bound`.
    private func secondsUntil(_ bound: TimeInterval, _ condition: @escaping () -> Bool) -> TimeInterval? {
        let start = Date()
        let met = NSPredicate { _, _ in condition() }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: met, object: nil)], timeout: bound)
        return result == .completed ? Date().timeIntervalSince(start) : nil
    }

    func testSwitchingALayersEffectOnAndOffSettlesTheCanvasAndTheBakeBars() throws {
        let (app, canvas) = launchOwnersScene()
        waitForEveryFrameBaked(app)
        let paper = paperRect(in: canvas, canvasSize: OwnersScene.canvasSize)
        let visible = visiblePaperRect(app, in: canvas, canvasSize: OwnersScene.canvasSize)
        // **Under a grade, layer 1's ink is only the grade's mask** (TODO (17), EFFECT_BACKDROP.md §2.4): an
        // HSV Shift at its identity setting grades the paper under that ink to itself, so its row shows
        // nothing while every other layer's shows the frame. The grade's settings bar covers every row but
        // that layer's, so under it one row is all there is to read — and it reads only once the graded
        // bake has landed, since until then the canvas keeps the last whole picture (SCHEDULER.md rule 10).
        let shown = { (frame: Int, graded: Bool) -> Bool in
            let rows = self.rowsShown(app, canvas, paper: paper, visible: visible)
            return rows.count > (graded ? 0 : 1) && rows.allSatisfy { row in
                let layer = row.prefix { $0 != ":" }
                return row == (graded && layer == "0" ? "0:-" : "\(layer):\(frame)")
            }
        }
        XCTAssertNotNil(secondsUntil(30, { shown(0, false) }), "PREMISE: frame 1 is drawn once baked: \(rowsShown(app, canvas, paper: paper, visible: visible))")

        // Both directions are measured before either is judged, so a red names every one that failed.
        var unsettled: [String] = []
        var shownPictures: [String: Int] = [:]
        let maskMainBefore = readField(app, "maskMain:")
        print("EFFECTSWITCH before: maskMain=\(maskMainBefore)@\(readField(app, "maskMainAt:"))")
        for (step, item) in [(0, "hsvshift"), (1, "normal")] {
            pickLayerBlendMode(app, layerIndex: 0, item)
            let canvasSeconds = secondsUntil(canvasBound) { shown(0, item == "hsvshift") }
            let barSeconds = secondsUntil(bakeBound) { self.bakeBarValue(app) == "" }
            let state = "canvas \(rowsShown(app, canvas, paper: paper, visible: visible)) bar \"\(bakeBarValue(app))\" "
                + readField(app, "budget:") + " sandwich=\(sandwichState(app))"
                + " grantsBy=\(readField(app, "grantsBy:")) heldBy=\(readField(app, "heldBy:"))"
                + " waitFail=\(readField(app, "waitFail:")) refusedBy=\(readField(app, "refusedBy:"))"
                + " overdrafts=\(readField(app, "overdrafts:"))" + " bake=\(readField(app, "bake:")) maskMain=\(readField(app, "maskMain:"))@\(readField(app, "maskMainAt:"))"
            print(String(format: "EFFECTSWITCH %@: canvas %@ s, bars %@ s — %@", item,
                         canvasSeconds.map { String(format: "%.2f", $0) } ?? "never",
                         barSeconds.map { String(format: "%.2f", $0) } ?? "never", state))
            attachScreenshot(XCUIScreen.main, "effect-switch-\(step)-\(item)")
            // `layers:` is <pictures + halves>,<cached>,<halves>: the layer pictures a host holds for the screen.
            let layers = readField(app, "layers:").split(separator: ",").compactMap { Int($0) }
            shownPictures[item] = layers.count == 3 ? layers[0] - layers[2] : -1
            if canvasSeconds == nil { unsettled.append("after \(item) the canvas did not show frame 1's ink within \(canvasBound) s — \(state)") }
            if barSeconds == nil, assertsTheBakeBound { unsettled.append("after \(item) the frames were not all baked again within \(bakeBound) s — \(state)") }
        }
        print("EFFECTSWITCH bake bound \(assertsTheBakeBound ? "asserted" : "measured only (PAINTAPP_BAKEBOUND unset)")")
        XCTAssertEqual(unsettled, [], "the switched scene must settle:\n" + unsettled.joined(separator: "\n"))
        // **Under a grade the layer's ink is only a mask, and its host keeps no picture of it** (TODO (18)):
        // its picture is never drawn there, and held it is a canvas-sized picture (95 MiB at 5000²) only
        // the bake reads — the room a graded bake waits for. Back at Normal the active layer's picture is
        // kept again for the next touch (`StrokeCanvasView.keepsItsPicture`).
        XCTAssertEqual(shownPictures["hsvshift"], 0, "under HSV the active layer's host held a picture: \(shownPictures)")
        XCTAssertEqual(shownPictures["normal"], 1, "PREMISE: at Normal the active layer's picture is kept: \(shownPictures)")
        // SCHEDULER.md rule 1: the layer's own-ink mask an effect brings (TODO (92)) is resolved off the
        // main thread — the ghost keeps its picture until the mask is whole.
        XCTAssertEqual(readField(app, "maskMain:"), maskMainBefore,
                       "picking an effect must not resolve a canvas-sized mask on the main thread")

        // What the artist does next: steps. The switched scene steps like any other.
        app.buttons["timeline.stepForwardButton"].tap()
        XCTAssertNotNil(secondsUntil(canvasBound) { shown(1, false) },
                        "a step after the switch shows frame 2: \(rowsShown(app, canvas, paper: paper, visible: visible))")
    }
}
