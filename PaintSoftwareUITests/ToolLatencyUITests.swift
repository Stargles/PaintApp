import XCTest

/// **The timed tool sweep: every tool, from the touch to the correct picture, on a Test1-shaped scene.**
/// AGENTS.md bar 7 asks every install to time "every tool and every one-tap layer-stack edit" against the
/// installed build and the pre-scheduler base. `HideSceneUITests` times the stack edits; nothing timed the
/// tools, and the owner's first minute on `d2adfd87` found an undone stroke staying on screen ~1.2 s.
///
/// The scene, the probes, what counts as shown, settled, wrong and odd, and the table attached as
/// `TOOLSCENE.csv` are `ToolSceneUITestCase`'s. The `TOOLSCENE` table line at the end is what the batch's timed
/// sweep reads.
final class ToolLatencyUITests: ToolSceneUITestCase {

    func testEveryToolShowsTheRightPictureAndHowLongItTakes() throws {
        let app = XCUIApplication()
        app.launchArguments += toolSceneArguments()
        XCTAssertTrue(launchIntoEditor(app, size: Scene.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 5000×5000 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        turnTheOnionSkinOff(app)
        let bakeStarted = Date()
        let allBaked = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.sandwichState(app) == "rest" && self.bakeBarValue(app) == "" }, object: nil)], timeout: 600) == .completed
        print(String(format: "TOOLSCENE setup: every frame baked %@ in %.1f s; bar \"%@\"", allBaked ? "yes" : "NO",
                     Date().timeIntervalSince(bakeStarted), bakeBarValue(app)))
        XCTAssertTrue(frameSettled(app, Scene.currentFrame), "PREMISE: frame \(Scene.currentFrame + 1) baked; bar \(bakeBarValue(app))")
        let paper = paperRect(in: canvas, canvasSize: Scene.canvasSize)
        let undo = app.buttons["sideToolbar.undoButton"], redo = app.buttons["sideToolbar.redoButton"]
        let forward = app.buttons["timeline.stepForwardButton"], back = app.buttons["timeline.stepBackButton"]
        func at(_ x: Double, _ y: Double) -> CGVector { onHost(paper, x, y) }
        func exists(_ element: XCUIElement, _ what: String) -> XCUIElement {
            XCTAssertTrue(element.waitForExistence(timeout: 5), "setup: \(what)")
            return element
        }
        func row(_ layer: Int) -> XCUIElement { app.staticTexts["layerPanel.row.\(layer)"] }
        func currentFrame() -> Int { currentFrameIndex(app) }
        func waitSettled(_ timeout: TimeInterval = 40) { waitForFrameSettled(app, timeout) }

        let clock = Stopwatch(self, app, canvas: canvas, tag: "TOOLSCENE", previous: [:])
        let (before, beforeBlank) = clock.read()
        clock.previous = before
        attachScreenshot(XCUIScreen.main, "before")
        // Checked at the end, so a run whose probe is off still times every other action.
        let premise = code(before) == code(rest()) && beforeBlank == 0
        print("TOOLSCENE premise \(premise ? "ok" : "FAILED"): \(code(before)) blank \(beforeBlank)")

        // The layer stack and the tools: a selection and a tool switch change no picture.
        openLayerPanel(app)
        clock.time("layer-select-other", rest(), only: Self.leftProbes) { exists(row(2), "row 2").tap() }
        clock.time("layer-select-back", rest(), only: Self.leftProbes) { exists(row(Scene.activeLayer), "row 0").tap() }
        closeLayerRail(app)
        waitSettled()
        clock.time("tool-to-eraser", rest()) { exists(app.buttons["toolbar.eraserButton"], "Eraser").tap() }
        clock.time("tool-to-brush", rest()) { exists(app.buttons["toolbar.brushButton"], "Brush").tap() }

        // The pen: a stroke, its Undo, its Redo (the owner's first minute on d2adfd87).
        let inked = with(rest(), ["pen": .dark])
        clock.time("pen-stroke", inked) { drawLine(on: canvas, from: at(0.56, 0.37), to: at(0.86, 0.37)) }
        clock.time("pen-undo", rest()) { exists(undo, "Undo").tap() }
        clock.time("pen-redo", inked) { exists(redo, "Redo").tap() }

        // The eraser on the stroke just drawn — Cut, a new document's mode, with playcheck's wide nib — and
        // its Undo; then the stroke undone, and the Erase mode across the band (whose round ends would
        // close a Cut's gap) and its Undo.
        selectVectorEraserMode(app, "Cut")
        setBrushSize(app, tool: "eraser", normalized: 0.35)
        closeEraserPanel(app)
        waitSettled()
        clock.time("eraser-cut", rest()) { dragOnCanvas(app, from: at(0.71, 0.35), to: at(0.71, 0.39)) }
        clock.time("eraser-cut-undo", inked) { undo.tap() }
        undo.tap()
        waitSettled()
        selectVectorEraserMode(app, "Erase")
        waitSettled()
        clock.time("eraser-erase", with(rest(), ["erase": .white])) {
            dragOnCanvas(app, from: at(0.70, 0.45), to: at(0.70, 0.55))
        }
        clock.time("eraser-erase-undo", rest()) { undo.tap() }

        // A fill tap inside the ring, and its Undo.
        XCTAssertTrue(openFillPanel(app), "setup: the fill panel")
        app.buttons["toolbar.fillButton"].tap()
        waitSettled()
        clock.time("fill-tap", with(rest(), ["fill": .dark])) { canvas.coordinate(withNormalizedOffset: at(0.80, 0.60)).tap() }
        clock.time("fill-undo", rest()) { undo.tap() }

        // The rectangle selection around the block, Move, a drag a twelfth of the paper right, Done, Undo.
        exists(app.buttons["toolbar.selectButton"], "Select").tap()
        exists(app.buttons["selectPanel.mode.rectangle"], "the rectangle mode").tap()
        waitSettled()
        clock.time("select-rectangle", rest(), only: Self.aboveTheBand) {
            dragOnCanvas(app, from: at(0.57, 0.395), to: at(0.655, 0.445))
        }
        clock.time("move-lift", rest(), only: Self.aboveTheBand) {
            app.buttons["toolbar.moveButton"].tap()
            _ = app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5)
        }
        // A Move the app refuses for memory (5e5bf15a, the sweep's base, on the iPad) is four `refused` rows; the run goes on.
        let moveRefused = !app.buttons["moveBar.doneButton"].exists
            && clock.refusedForMemory(["move-lift", "move-drag", "move-done", "move-undo"])
        if !moveRefused {
            let moved = with(rest(), ["blockOld": .white, "blockNew": .red])
            clock.time("move-drag", moved, only: Self.aboveTheBand) {
                let grab = canvas.coordinate(withNormalizedOffset: at(0.61, 0.42))
                grab.press(forDuration: 0.5, thenDragTo: grab.withOffset(CGVector(dx: canvas.frame.width * paper.width * 0.08, dy: 0)),
                           withVelocity: .slow, thenHoldForDuration: 0.3)
            }
            clock.time("move-done", moved, only: Self.aboveTheBand) { exists(app.buttons["moveBar.doneButton"], "Done").tap() }
            clock.time("move-undo", rest(), only: Self.aboveTheBand) { undo.tap() }
        }
        // The selection is dropped, or Liquify below would act inside it alone.
        if !app.buttons["selectPanel.deselectButton"].exists { app.buttons["toolbar.selectButton"].tap() }
        let deselect = app.buttons["selectPanel.deselectButton"]
        if deselect.waitForExistence(timeout: 5), deselect.isEnabled { deselect.tap() }
        if app.buttons["selectPanel.mode.rectangle"].exists { app.buttons["toolbar.selectButton"].tap() }

        // Liquify: the grab stroke's end carried up off the paper's bare middle, and its Undo.
        exists(app.buttons["toolbar.liquifyButton"], "Liquify").tap()
        waitSettled()
        clock.time("liquify-drag", with(rest(), ["liquify": .red])) {
            canvas.coordinate(withNormalizedOffset: at(0.30, 0.60))
                .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: at(0.30, 0.57)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        clock.time("liquify-undo", rest()) { undo.tap() }
        clock.time("tool-liquify-to-brush", rest()) { app.buttons["toolbar.brushButton"].tap() }

        // A stroke on the top heavy layer (3,418 strokes on this frame), not the active one's.
        openLayerPanel(app)
        exists(row(Scene.upperLayer), "row 3").tap()
        closeLayerRail(app)
        waitSettled()
        clock.time("other-layer-stroke", with(rest(), ["pen2": .dark])) {
            drawLine(on: canvas, from: at(0.56, 0.56), to: at(0.74, 0.56))
        }
        clock.time("other-layer-undo", rest()) { undo.tap() }
        openLayerPanel(app)
        exists(row(Scene.activeLayer), "row 0").tap()
        closeLayerRail(app)
        waitSettled()

        // Frames: a step each way and a scrub along the ruler over two frames.
        clock.time("frame-next", rest(frame: Scene.currentFrame + 1), frameChanges: true) { exists(forward, "Step forward").tap() }
        clock.time("frame-previous", rest(), frameChanges: true) { exists(back, "Step back").tap() }
        let ruler = app.otherElements["timeline.ruler"]
        let celFrom = app.otherElements["timeline.cel.0.\(Scene.currentFrame)"]
        let celTo = app.otherElements["timeline.cel.0.\(Scene.currentFrame + 2)"]
        if ruler.waitForExistence(timeout: 5), celFrom.exists, celTo.exists {
            let start = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            clock.time("scrub-two-frames", rest(frame: Scene.currentFrame + 2), frameChanges: true) {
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
        clock.time("pan", rest(), followsView: true, blankEdge: true) { try? self.panAboveTheDock(app, canvas, stagger: 0) }
        clock.time("pan-back", rest(), followsView: true, blankEdge: true) {
            try? self.panAboveTheDock(app, canvas, stagger: 0, delta: CGVector(dx: -60, dy: -40))
        }
        clock.time("zoom-in", rest(), followsView: true, blankEdge: true) { try? self.pinchAboveTheDock(app, canvas, scale: 2.5) }
        clock.time("zoom-out", rest(), followsView: true, blankEdge: true) { try? self.pinchAboveTheDock(app, canvas, scale: 0.4) }

        func seconds(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "never" }
        print("TOOLSCENE table (act/shown/settled s, wrong, odd): " + clock.steps.map {
            "\($0.name)=\(String(format: "%.2f", $0.act))/\(seconds($0.shown))/\(seconds($0.settled)),w\($0.wrong.count),o\($0.odd)"
        }.joined(separator: " "))
        XCTAssertTrue(premise, "PREMISE: the scene at rest, every probe on screen and as drawn: \(code(before)) blank \(beforeBlank)")
        clock.finish()
    }
}
