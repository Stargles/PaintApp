import XCTest

/// **The owner's first five minutes on a new build, on his Test1-shaped scene: every step's picture right, and how
/// long it took.** The owner, Dec 8: *"The last thing i want is to hop on a new version of the app, and be met with
/// regressions and bugs in the first 5 minuites"* — every install so far met him with one (a hide taking 11 s, an
/// undone stroke held on screen 1.2 s). This is what he does on opening a build, in his order, from a cold start:
/// open the project; draw, undo, redo; erase in both modes; fill and undo; lasso, Move, drag, Done, undo; Liquify
/// and undo; hide, show, fade and reorder the layer under the HSV grade; add and delete a layer; step frames; play
/// and stop; scrub; pan, zoom and rotate; then save, close, reopen cold and find his stroke there.
///
/// Every step is judged on the screen's pixels at the scene's probes (`ToolSceneUITestCase`): the right picture,
/// no wrong one on the way, within the step's bound (a hang fails, not only a wrong picture). The touch-to-picture
/// times are attached as `FIRSTFIVE.csv` with the build's commit on its first line — `tools/ship-gate.sh` reads it from
/// the xcresult of the iPad's Release run. It writes nothing to Photos and touches only its own gallery.
final class FirstFiveMinutesUITests: ToolSceneUITestCase {

    /// The bounds, in seconds from the touch's return to the right picture: generous for Debug on a busy
    /// simulator, so only a hang or a picture that never comes trips them.
    private enum Bound {
        static let tap: TimeInterval = 15
        static let edit: TimeInterval = 30
        static let open: TimeInterval = 120
    }

    func testTheOwnersFirstFiveMinutesShowTheRightPictureEveryStep() throws {
        let app = XCUIApplication()

        // The scene saved as a project, as his is: made in a session of its own, baked, closed.
        app.launchArguments += toolSceneArguments()
        XCTAssertTrue(launchIntoEditor(app, size: Scene.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 5000×5000 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        turnTheOnionSkinOff(app)
        let baked = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.sandwichState(app) == "rest" && self.bakeBarValue(app) == "" }, object: nil)], timeout: 300) == .completed
        print("FIRSTFIVE setup: every frame baked before the first close: \(baked ? "yes" : "NO, bar \(bakeBarValue(app))")")
        // The probes' geometry, read from the editor at fit in landscape: the same window after every open.
        let clock = Stopwatch(self, app, canvas: canvas, tag: "FIRSTFIVE", previous: [:])
        let (seeded, _) = clock.read()
        clock.previous = seeded
        XCTAssertEqual(code(seeded), code(rest()), "PREMISE: the seeded scene at rest, every probe on screen and as drawn")
        // The gallery shows once the save has landed (`ContentView.returnToGallery`): only then may the app end.
        app.buttons["toolbar.galleryButton"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "Untitled")).firstMatch
            .waitForExistence(timeout: Bound.open), "setup: the scene saved and its tile in the gallery")
        // The commit, from the test bundle's stamp or else the gallery's label (`Build <sha>[+] · <when>`).
        let galleryLabel = app.staticTexts["galleryBuildLabel"]
        let build = Self.stampedBuild != "unknown" ? Self.stampedBuild
            : (galleryLabel.waitForExistence(timeout: 10) ? galleryLabel.label.split(separator: " ").dropFirst().first.map(String.init) : nil)
            ?? "unknown"
        print("FIRSTFIVE build: \(build)")

        let paper = clock.paper
        let undo = app.buttons["sideToolbar.undoButton"], redo = app.buttons["sideToolbar.redoButton"]
        let forward = app.buttons["timeline.stepForwardButton"], back = app.buttons["timeline.stepBackButton"]
        func at(_ x: Double, _ y: Double) -> CGVector { onHost(paper, x, y) }
        func exists(_ element: XCUIElement, _ what: String) -> XCUIElement {
            XCTAssertTrue(element.waitForExistence(timeout: 5), "setup: \(what)")
            return element
        }
        func row(_ layer: Int) -> XCUIElement { app.staticTexts["layerPanel.row.\(layer)"] }
        func settle() { waitForFrameSettled(app) }
        func goToFrame(_ frame: Int) {
            for _ in 0..<(2 * Scene.frames) where currentFrameIndex(app) != frame {
                (currentFrameIndex(app) < frame ? forward : back).tap()
            }
            settle()
        }

        /// Closed to the gallery (which saves), the process ended, launched cold and the project opened from its
        /// tile — the clock starts at the tile's tap. `act` covers the tap to the editor up.
        func openCold(_ name: String, expect: @escaping () -> Reading) {
            app.terminate()
            app.launchArguments = toolSceneArguments().filter { $0 != "-resetGallery" && $0 != "-uiTestSeedToolScene" }
            app.launch()
            rotateDevice(app, to: .landscapeLeft)
            let tile = app.staticTexts.matching(NSPredicate(format: "label == %@", "Untitled")).firstMatch
            XCTAssertTrue(tile.waitForExistence(timeout: 30), "setup: the saved project's tile in the gallery")
            // Blank paper while the project loads is not yet shown, not wrong; a part of the scene without the rest is.
            clock.time(name, anyOf: { [expect()] }, limit: Bound.open, wrongIf: { looked in
                !looked.values.allSatisfy { $0 == .white }
                    && self.layerOrderWrong(looked, flag: "flag\(Scene.currentFrame)")
            }) {
                tile.tap()
                XCTAssertTrue(canvas.waitForExistence(timeout: Bound.open), "\(name): the editor opened")
                turnTheOnionSkinOff(app)
            }
            print("FIRSTFIVE \(name): opened on frame \(currentFrameIndex(app) + 1), view \(viewTransform(app))")
        }

        // 1. Open the project, cold.
        openCold("open-cold", expect: { self.rest() })
        settle()

        // 2. A stroke, its Undo and its Redo.
        let inked = with(rest(), ["pen": .dark])
        clock.time("pen-stroke", inked, limit: Bound.edit) { drawLine(on: canvas, from: at(0.56, 0.37), to: at(0.86, 0.37)) }
        clock.time("pen-undo", rest(), limit: Bound.edit) { exists(undo, "Undo").tap() }
        clock.time("pen-redo", inked, limit: Bound.edit) { exists(redo, "Redo").tap() }

        // 3. Both erasers: Cut across the stroke just drawn and its Undo; the stroke undone; Erase across the band
        // and its Undo.
        selectVectorEraserMode(app, "Cut")
        setBrushSize(app, tool: "eraser", normalized: 0.35)
        closeEraserPanel(app)
        settle()
        clock.time("eraser-cut", rest(), limit: Bound.edit) { dragOnCanvas(app, from: at(0.71, 0.35), to: at(0.71, 0.39)) }
        clock.time("eraser-cut-undo", inked, limit: Bound.edit) { undo.tap() }
        clock.time("pen-undo-again", rest(), limit: Bound.edit) { undo.tap() }
        selectVectorEraserMode(app, "Erase")
        settle()
        clock.time("eraser-erase", with(rest(), ["erase": .white]), limit: Bound.edit) {
            dragOnCanvas(app, from: at(0.70, 0.45), to: at(0.70, 0.55))
        }
        clock.time("eraser-erase-undo", rest(), limit: Bound.edit) { undo.tap() }

        // 4. A fill inside the ring, and its Undo.
        XCTAssertTrue(openFillPanel(app), "setup: the fill panel")
        app.buttons["toolbar.fillButton"].tap()
        settle()
        clock.time("fill-tap", with(rest(), ["fill": .dark]), limit: Bound.edit) {
            canvas.coordinate(withNormalizedOffset: at(0.80, 0.60)).tap()
        }
        clock.time("fill-undo", rest(), limit: Bound.edit) { undo.tap() }

        // 5. A freehand lasso round the block, Move, a drag a twelfth of the paper right, Done, Undo.
        exists(app.buttons["toolbar.selectButton"], "Select").tap()
        exists(app.buttons["selectPanel.mode.lasso"], "the Freehand mode").tap()
        settle()
        clock.time("lasso", rest(), only: Self.aboveTheBand, limit: Bound.edit) {
            try? drawFreehandLoop(app, from: at(0.57, 0.395), to: at(0.655, 0.445))
        }
        clock.time("move-lift", rest(), only: Self.aboveTheBand, limit: Bound.edit) {
            app.buttons["toolbar.moveButton"].tap()
            _ = app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5)
        }
        let moved = with(rest(), ["blockOld": .white, "blockNew": .red])
        clock.time("move-drag", moved, only: Self.aboveTheBand, limit: Bound.edit) {
            let grab = canvas.coordinate(withNormalizedOffset: at(0.61, 0.42))
            grab.press(forDuration: 0.5, thenDragTo: grab.withOffset(CGVector(dx: clock.host.width * paper.width * 0.08, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        clock.time("move-done", moved, only: Self.aboveTheBand, limit: Bound.edit) {
            exists(app.buttons["moveBar.doneButton"], "Done").tap()
        }
        clock.time("move-undo", rest(), only: Self.aboveTheBand, limit: Bound.edit) { undo.tap() }
        // The selection dropped, or Liquify would act inside it alone.
        if !app.buttons["selectPanel.deselectButton"].exists { app.buttons["toolbar.selectButton"].tap() }
        let deselect = app.buttons["selectPanel.deselectButton"]
        if deselect.waitForExistence(timeout: 5), deselect.isEnabled { deselect.tap() }
        if app.buttons["selectPanel.mode.lasso"].exists { app.buttons["toolbar.selectButton"].tap() }

        // 6. Liquify: the grab stroke's end carried up off the paper's bare middle, and its Undo.
        exists(app.buttons["toolbar.liquifyButton"], "Liquify").tap()
        settle()
        clock.time("liquify-drag", with(rest(), ["liquify": .red]), limit: Bound.edit) {
            canvas.coordinate(withNormalizedOffset: at(0.30, 0.60))
                .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: at(0.30, 0.57)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        clock.time("liquify-undo", rest(), limit: Bound.edit) { undo.tap() }
        clock.time("tool-to-brush", rest(), limit: Bound.tap) { app.buttons["toolbar.brushButton"].tap() }

        // 7. The layer under the grade (the active one, the owner's Dec 5 hide): hidden and shown, faded out and
        // in, dragged above the grade and back by Undo; then a layer added and deleted. The rail stands over the
        // paper's right half, so only the probes left of it are read.
        openLayerPanel(app)
        let left = Self.leftProbes
        let flag = "flag\(Scene.currentFrame)"
        // With the active layer hidden the band and this frame's flag are gone, and the layers above stay.
        let hidden: Reading = ["post": .blue, "mark": .green, "bare": .white, flag: .white]
        let layersAboveWrong: (Reading) -> Bool = { $0["post"] == .red || ($0["mark"].map { $0 != .green } ?? false) }
        let eye = app.buttons["layerPanel.row.\(Scene.activeLayer).visibility"]
        clock.time("hide-layer", hidden, only: Set(hidden.keys), limit: Bound.tap, wrongIf: layersAboveWrong) {
            exists(eye, "row 0's eye").tap()
        }
        clock.time("show-layer", rest(), only: left, limit: Bound.tap) { exists(eye, "row 0's eye").tap() }
        let opacity = app.sliders["layerPanel.row.\(Scene.activeLayer).opacity"]
        func slide(from: CGFloat, to: CGFloat) {
            let slider = exists(opacity, "row 0's Opacity")
            slider.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)))
        }
        clock.time("opacity-down", hidden, only: Set(hidden.keys), limit: Bound.tap, wrongIf: layersAboveWrong) {
            slide(from: 0.97, to: -0.05)
        }
        clock.time("opacity-up", rest(), only: left, limit: Bound.tap) { slide(from: 0.03, to: 1.05) }
        // Above the grade, the band under the grade's stroke is no longer turned: it reads red.
        clock.time("reorder", with(rest(), ["grade": .red]), only: left, limit: Bound.tap) {
            dragRow(layerCell(app, layerIndex: Scene.activeLayer), onto: layerCell(app, layerIndex: Scene.gradedLayer),
                    dropDY: 0.05)
        }
        clock.time("reorder-undo", rest(), only: left, limit: Bound.tap) { exists(undo, "Undo").tap() }
        let rowsBefore = (0..<8).map { row($0) }.filter(\.exists).map(\.label)
        clock.time("layer-add", rest(), only: left, limit: Bound.tap) { addVectorLayerFromOpenPanel(app) }
        let added = (0..<8).first { row($0).exists && !rowsBefore.contains(row($0).label) }
        XCTAssertNotNil(added, "layer-add: a new row in the panel (rows before \(rowsBefore))")
        if let added {
            // The delete selects the graded layer, whose settings bar then covers the probes: the active row is
            // tapped once the clock has started, as HideSceneUITests does after its Undo.
            clock.time("layer-delete", rest(), only: left, limit: Bound.tap,
                       then: { self.tapWhenHittable(row(Scene.activeLayer), "row 0") }) {
                swipeDeleteLayerRow(app, layerIndex: added)
            }
            XCTAssertEqual((0..<8).filter { row($0).exists }.count, rowsBefore.count, "layer-delete: the panel's rows as before")
        }
        tapWhenHittable(row(Scene.activeLayer), "row 0")
        closeLayerRail(app)
        settle()

        // 8. A step each way.
        clock.time("frame-next", rest(frame: Scene.currentFrame + 1), limit: Bound.tap, frameChanges: true) {
            exists(forward, "Step forward").tap()
        }
        clock.time("frame-previous", rest(), limit: Bound.tap, frameChanges: true) { exists(back, "Step back").tap() }
        settle()

        // 9. Play — another frame whole on screen — and Stop on a whole frame.
        let play = exists(app.buttons["timeline.playButton"], "Play")
        let whole = Set(["bare", "post", "mark"] + (0..<Scene.frames).map { "flag\($0)" })
        clock.time("play", anyOf: { (0..<Scene.frames).filter { $0 != Scene.currentFrame }.map { self.rest(frame: $0) } },
                   only: whole, limit: Bound.tap, frameChanges: true, waitsToSettle: false) { play.tap() }
        clock.time("stop", anyOf: { [self.rest(frame: self.currentFrameIndex(app))] }, only: whole, limit: Bound.edit,
                   frameChanges: true) { play.tap() }
        goToFrame(Scene.currentFrame)

        // 10. A scrub along the ruler over two frames.
        let ruler = app.otherElements["timeline.ruler"]
        let celFrom = app.otherElements["timeline.cel.0.\(Scene.currentFrame)"]
        let celTo = app.otherElements["timeline.cel.0.\(Scene.currentFrame + 2)"]
        XCTAssertTrue(ruler.waitForExistence(timeout: 5) && celFrom.exists && celTo.exists,
                      "setup: the ruler and the cels to scrub between")
        let start = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        clock.time("scrub-two-frames", rest(frame: Scene.currentFrame + 2), limit: Bound.tap, frameChanges: true) {
            start.withOffset(CGVector(dx: celFrom.frame.midX - ruler.frame.minX, dy: 0))
                .press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: celTo.frame.midX - ruler.frame.minX, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        goToFrame(Scene.currentFrame)

        // 11. Pan, zoom and rotate, and back: the picture where the view puts it, no blank paper, from the lift.
        clock.time("pan", rest(), limit: Bound.tap, followsView: true, blankEdge: true) {
            try? self.panAboveTheDock(app, canvas, stagger: 0)
        }
        clock.time("pan-back", rest(), limit: Bound.tap, followsView: true, blankEdge: true) {
            try? self.panAboveTheDock(app, canvas, stagger: 0, delta: CGVector(dx: -60, dy: -40))
        }
        clock.time("zoom-in", rest(), limit: Bound.tap, followsView: true, blankEdge: true) {
            try? self.pinchAboveTheDock(app, canvas, scale: 2.5)
        }
        clock.time("zoom-out", rest(), limit: Bound.tap, followsView: true, blankEdge: true) {
            try? self.pinchAboveTheDock(app, canvas, scale: 0.4)
        }
        clock.time("rotate", rest(), limit: Bound.tap, followsView: true, blankEdge: true) {
            canvas.rotate(0.5, withVelocity: 1)
        }
        print("FIRSTFIVE rotate: view from fit \(clock.viewFromFit())")
        clock.time("rotate-back", rest(), limit: Bound.tap, followsView: true, blankEdge: true) {
            canvas.rotate(-0.5, withVelocity: -1)
        }

        // 12. A stroke kept, the project closed to the gallery (which saves it), the app ended and the project
        // reopened cold: the stroke is there, on the frame he left.
        clock.time("keep-stroke", inked, limit: Bound.edit) { drawLine(on: canvas, from: at(0.56, 0.37), to: at(0.86, 0.37)) }
        let closing = Date()
        app.buttons["toolbar.galleryButton"].tap()
        let closed = app.staticTexts.matching(NSPredicate(format: "label == %@", "Untitled")).firstMatch
            .waitForExistence(timeout: Bound.edit)
        let closeSeconds = Date().timeIntervalSince(closing)
        print(String(format: "FIRSTFIVE save-close: the gallery in %.2f s", closeSeconds))
        clock.record(Step(name: "save-close", act: closeSeconds, shown: closed ? 0 : nil, settled: nil, wrong: [], odd: 0,
                          bound: Bound.edit))
        openCold("reopen-cold", expect: { inked })

        clock.finish(build: build)
    }
}
