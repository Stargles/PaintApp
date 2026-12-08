import XCTest

/// **Every tool's Undo, tapped with the canvas at rest, shows the undone picture at once** — on a Test1-shaped scene,
/// timed. TODO's slowdowns item (owner, Dec 7: *"everything is slow"*), the sweep's Undo row: on main and on the held-ink
/// fix alike an Undo tapped once the bake has landed took ~2 s for every tool (PERFORMANCE §44.1, BUGS "Undo of held
/// ink" case 2), against 0.29 s on the pre-scheduler base 5e5bf15a — each such Undo remade the live pair.
///
/// The scene is `UITestSeeds.seedHideSceneIfRequested` (`StrokeUndoSceneUITests.Scene`): the active layer's red band at
/// the bottom of a folder, an HSV Shift above it, two heavy layers of 6,900 scribbles above that. Each tool makes its
/// edit on bare paper between the band and the scribbles, the frame is let come to rest on its bake, and Undo is
/// tapped: **shown** is the first screenshot from the tap whose probes read as they did before the edit, with the band
/// red and the post blue on every screenshot (no layer out of its place). `UNDOREST` lines carry each Undo's time, the
/// live pairs asked before it showed (`rebuilds:`) and the cel walks it cost (`rasterizes:`).
/// An adjustable fill keeps the canvas live until the next edit (main too), so its Undo is tapped with the fill up.
final class UndoAtRestUITests: PaintUITestCase {

    private enum Scene {
        static let canvasSize = CGSize(width: 5000, height: 5000)
        static let currentFrame = 1
        static let upperLayer = 3
        static let bandY = 0.5
        static let postX = 0.38
        static let bareX = 0.45
        /// Bare paper between the top heavy layer's scribbles (to ~0.34) and the band (from 0.47).
        static let laneY = 0.405
        /// Bare paper between the band (to 0.53) and the bottom heavy layer's scribbles (from ~0.66).
        static let lowerLaneY = 0.595
    }

    /// The seconds an at-rest Undo may take to show — 5e5bf15a's pen Undo was 0.29 s (Release, simulator), main's
    /// ~2 s. `UNDOREST_BOUND` overrides it for a bench.
    private static var bound: Double {
        ProcessInfo.processInfo.environment["UNDOREST_BOUND"].flatMap(Double.init) ?? 1.0
    }

    private struct Probe { let x: Double; let y: Double }

    /// Ink (dark) at each probe, plus the band red at the bare point and the post blue.
    private struct Reading: Equatable {
        var ink: [Bool]; var bandRed: Bool; var postBlue: Bool
        var code: String {
            ink.map { $0 ? "I" : "." }.joined() + (bandRed ? ",red" : ",NOTred") + (postBlue ? ",blue" : ",NOTblue")
        }
    }

    private func read(_ canvas: XCUIElement, _ paper: CGRect, _ probes: [Probe]) -> Reading {
        let pixels = ScreenshotPixels(XCUIScreen.main.screenshot().image)
        let frame = canvas.frame
        func point(_ x: Double, _ y: Double) -> CGPoint {
            let p = onHost(paper, x, y)
            return CGPoint(x: frame.minX + p.dx * frame.width, y: frame.minY + p.dy * frame.height)
        }
        // A pen line is a few points wide at fit zoom: a short column around each probe.
        let ink = probes.map { probe -> Bool in
            let centre = point(probe.x, probe.y)
            return (-3...3).contains { isInk(pixels?.pixel(at: CGPoint(x: centre.x, y: centre.y + CGFloat($0)))) }
        }
        return Reading(ink: ink, bandRed: isRed(pixels?.pixel(at: point(Scene.bareX, Scene.bandY))),
                       postBlue: isBlue(pixels?.pixel(at: point(Scene.postX, Scene.bandY))))
    }

    private func atRest(_ app: XCUIApplication) -> Bool {
        guard sandwichState(app) == "rest" else { return false }
        return !bakeBarValue(app).split(separator: "|").contains { span in
            let ends = span.split(separator: "-").compactMap { Int($0.filter(\.isNumber)) }
            guard let first = ends.first else { return false }
            return (first ... (ends.last ?? first)).contains(Scene.currentFrame)
        }
    }

    private func comesToRest(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.atRest(app) }, object: nil)],
                       timeout: timeout) == .completed
    }

    /// How long an edit is given to come to rest — 5e5bf15a never brings this scene to rest after a stroke (its bake
    /// stays on the frame), so there an Undo is tapped when this runs out and the end of the test says so.
    /// `UNDOREST_REST_TIMEOUT` overrides it.
    private static var restTimeout: TimeInterval {
        ProcessInfo.processInfo.environment["UNDOREST_REST_TIMEOUT"].flatMap(Double.init) ?? 150
    }

    /// Waits for rest; says so when it never came. `hard` makes that a failure (the seeded frame).
    @discardableResult
    private func waitSettled(_ app: XCUIApplication, _ what: String, hard: Bool = false) -> Bool {
        let rested = comesToRest(app, timeout: hard ? 400 : Self.restTimeout)
        if !rested { print("UNDOREST not at rest: \(what); bar \(bakeBarValue(app)) \(sandwichState(app))") }
        if hard { XCTAssertTrue(rested, "PREMISE: \(what) at rest; bar \(bakeBarValue(app)) \(sandwichState(app))") }
        return rested
    }

    private struct Timing {
        let name: String; let shown: Double?; let wrong: [String]
        /// Live pairs asked from the tap until the undone picture was on screen.
        let pairsBeforeShown: Int
        let tappedAt: String
        /// Whether the edit came to rest before the tap — an adjustable fill never does (on main too), nor any edit on
        /// 5e5bf15a, whose bake never lands on this scene: those are tapped when the wait runs out.
        var rested = true
    }

    /// Taps Undo (or `button`) at rest and watches the screen until `probes` read `expected`.
    private func timeAtRest(_ app: XCUIApplication, _ canvas: XCUIElement, _ paper: CGRect, _ name: String,
                            probes: [Probe], expected: Reading, button: XCUIElement, limit: TimeInterval = 30) -> Timing {
        XCTAssertTrue(button.waitForExistence(timeout: 5), "setup: \(name)'s button")
        let tappedAt = sandwichState(app)
        let rebuildsBefore = Int(readField(app, "rebuilds:")) ?? 0
        let walksBefore = readField(app, "rasterizes:")
        let stateBefore = ["pair:", "picture:", "layers:", "walks:", "rp:"].map { "\($0)\(readField(app, $0))" }.joined(separator: " ")
        button.tap()
        let tapped = Date()
        var shown: Double?, wrong: [String] = [], samples: [String] = [], pairs = 0
        while Date().timeIntervalSince(tapped) < limit {
            let reading = read(canvas, paper, probes)
            let seconds = Date().timeIntervalSince(tapped)
            let fields = canvas.label.split(separator: " ")
            func field(_ prefix: String) -> String {
                fields.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) } ?? "?"
            }
            samples.append(String(format: "%.2f:%@:%@", seconds, field("sandwich:"), reading.code))
            if !reading.bandRed || !reading.postBlue || (shown != nil && reading != expected) {
                wrong.append(String(format: "%.2f %@", seconds, reading.code))
                if wrong.count <= 2 { attachScreenshot(XCUIScreen.main, String(format: "%@-wrong-%.2f", name, seconds)) }
            }
            if shown == nil, reading == expected {
                shown = seconds
                pairs = (Int(field("rebuilds:")) ?? rebuildsBefore) - rebuildsBefore
                // Two more reads: the picture stays.
                continue
            }
            if shown != nil, samples.count >= 3, seconds - (shown ?? 0) > 0.5 { break }
        }
        print(String(format: "UNDOREST %@ tappedAt %@ [%@] shown %@ s wrong %ld pairsBeforeShown %ld rasterizes %@ -> %@ walks %@ rp %@ r1last %@; samples %@",
                     name, tappedAt, stateBefore, shown.map { String(format: "%.2f", $0) } ?? "never", wrong.count, pairs,
                     walksBefore, readField(app, "rasterizes:"), readField(app, "walks:"), readField(app, "rp:"),
                     readField(app, "r1last:"),
                     samples.prefix(14).joined(separator: " ")))
        attachScreenshot(XCUIScreen.main, "\(name)-shown")
        return Timing(name: name, shown: shown, wrong: wrong, pairsBeforeShown: pairs, tappedAt: tappedAt)
    }

    func testEveryToolsUndoAtRestShowsAtOnce() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedHideScene",
                                "-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes)]
        XCTAssertTrue(launchIntoEditor(app, size: Scene.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 5000×5000 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        waitSettled(app, "the seeded frame", hard: true)
        let paper = paperRect(in: canvas, canvasSize: Scene.canvasSize)
        let undo = app.buttons["sideToolbar.undoButton"], redo = app.buttons["sideToolbar.redoButton"]
        func at(_ x: Double, _ y: Double) -> CGVector { onHost(paper, x, y) }
        func tool(_ id: String) {
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "setup: \(id)")
            button.tap()
        }
        // A pen wide enough to read at fit zoom on a 5000² paper, and to close a ring for the fill.
        setBrushSize(app, normalized: 0.3)
        var timings: [Timing] = []

        /// Edits that did not stay on screen until rest, said at the end so every other tool is still timed.
        var lostEdits: [String] = []

        /// One edit made, seen on screen, let come to rest, then undone at rest and timed to the picture before the
        /// edit. An edit that never shows, or shows and is gone once the canvas is at rest, is a wrong picture: it is
        /// recorded, undone untimed, and the next tool goes on.
        func editThenUndoAtRest(_ name: String, probes: [Probe], edit: () -> Void) {
            let before = read(canvas, paper, probes)
            XCTAssertTrue(before.bandRed && before.postBlue, "PREMISE \(name): the band and post in place (\(before.code))")
            edit()
            let edited = Date()
            var shown: Double?
            while shown == nil, Date().timeIntervalSince(edited) < 20 {
                if read(canvas, paper, probes).ink != before.ink { shown = Date().timeIntervalSince(edited) }
            }
            let rested = waitSettled(app, "\(name) made")
            let after = read(canvas, paper, probes)
            guard after.ink != before.ink else {
                let what = "\(name): the edit \(shown.map { String(format: "showed at %.2f s, then was gone", $0) } ?? "never showed") "
                    + "\(rested ? "at rest" : "(never at rest)") (\(after.code))"
                print("UNDOREST \(name) EDIT-LOST \(what) label \(canvas.label)")
                attachScreenshot(XCUIScreen.main, "\(name)-edit-lost")
                lostEdits.append(what)
                undo.tap()
                waitSettled(app, "\(name) undone (untimed)")
                return
            }
            var timing = timeAtRest(app, canvas, paper, "\(name)-undo", probes: probes, expected: before, button: undo)
            timing.rested = rested
            timings.append(timing)
            waitSettled(app, "\(name) undone")
        }

        // The pen: a stroke along the upper lane, its Undo and its Redo at rest.
        let penProbes = [Probe(x: 0.14, y: Scene.laneY), Probe(x: 0.19, y: Scene.laneY), Probe(x: 0.24, y: Scene.laneY)]
        editThenUndoAtRest("pen", probes: penProbes) {
            drawLine(on: canvas, from: at(0.08, Scene.laneY), to: at(0.30, Scene.laneY))
        }
        let bare = read(canvas, paper, penProbes)
        timings.append(timeAtRest(app, canvas, paper, "pen-redo", probes: penProbes,
                                  expected: Reading(ink: [true, true, true], bandRed: true, postBlue: true), button: redo))
        waitSettled(app, "the stroke redone")
        XCTAssertNotEqual(read(canvas, paper, penProbes).ink, bare.ink, "PREMISE: the stroke is back")

        // The eraser across the stroke — Erase, then Cut — each undone at rest.
        let erased = [Probe(x: 0.19, y: Scene.laneY)]
        selectVectorEraserMode(app, "Erase")
        setBrushSize(app, tool: "eraser", normalized: 0.35)
        closeEraserPanel(app)
        editThenUndoAtRest("eraser-erase", probes: erased) {
            dragOnCanvas(app, from: at(0.19, Scene.laneY - 0.04), to: at(0.19, Scene.laneY + 0.04))
        }
        selectVectorEraserMode(app, "Cut")
        editThenUndoAtRest("eraser-cut", probes: [Probe(x: 0.24, y: Scene.laneY)]) {
            dragOnCanvas(app, from: at(0.24, Scene.laneY - 0.04), to: at(0.24, Scene.laneY + 0.04))
        }

        // A ring of four pen strokes on the right of the lane, and a fill inside it, undone at rest.
        tool("toolbar.brushButton")
        let (left, right, top, bottom) = (0.60, 0.76, Scene.laneY - 0.04, Scene.laneY + 0.04)
        // Each side runs past its corners, so the ring is closed.
        for (from, to) in [((left - 0.01, top), (right + 0.01, top)), ((right, top - 0.01), (right, bottom + 0.01)),
                           ((right + 0.01, bottom), (left - 0.01, bottom)), ((left, bottom + 0.01), (left, top - 0.01))] {
            drawLine(on: canvas, from: at(from.0, from.1), to: at(to.0, to.1))
        }
        waitSettled(app, "the ring drawn")
        XCTAssertTrue(openFillPanel(app), "setup: the fill panel")
        // The panel stands over the ring's right half: closed, with the Fill tool still chosen.
        let fillPanel = app.sliders["fillPanel.edgeOverlapSlider"]
        if fillPanel.exists { tool("toolbar.fillButton") }
        XCTAssertTrue(fillPanel.waitForNonExistence(timeout: 5), "setup: the fill panel closed, the ring clear")
        let inside = [Probe(x: 0.66, y: Scene.laneY), Probe(x: 0.70, y: Scene.laneY)]
        editThenUndoAtRest("fill", probes: inside) {
            canvas.coordinate(withNormalizedOffset: at(0.68, Scene.laneY)).tap()
        }

        // The ring lifted with a rectangle selection, moved right with Move, Done, and undone at rest.
        tool("toolbar.selectButton")
        tool("selectPanel.mode.rectangle")
        let ringEdges = [Probe(x: left, y: Scene.laneY), Probe(x: right + 0.08, y: Scene.laneY)]
        dragOnCanvas(app, from: at(left - 0.02, top - 0.02), to: at(right + 0.02, bottom + 0.02))
        // The select panel stands over the band and the post at the owner's landscape size: closed, the selection kept.
        let rectangleMode = app.buttons["selectPanel.mode.rectangle"]
        if rectangleMode.exists { tool("toolbar.selectButton") }
        XCTAssertTrue(rectangleMode.waitForNonExistence(timeout: 5), "setup: the select panel closed, the band clear")
        editThenUndoAtRest("move", probes: ringEdges) {
            tool("toolbar.moveButton")
            _ = app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5)
            let grab = canvas.coordinate(withNormalizedOffset: at((left + right) / 2, top))
            grab.press(forDuration: 0.5, thenDragTo: grab.withOffset(CGVector(dx: canvas.frame.width * paper.width * 0.08, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            tool("moveBar.doneButton")
        }
        if !app.buttons["selectPanel.deselectButton"].exists { tool("toolbar.selectButton") }
        let deselect = app.buttons["selectPanel.deselectButton"]
        if deselect.waitForExistence(timeout: 5), deselect.isEnabled { deselect.tap() }
        if app.buttons["selectPanel.mode.rectangle"].exists { tool("toolbar.selectButton") }

        // Liquify: the ring's left side pushed left onto bare paper, undone at rest.
        tool("toolbar.liquifyButton")
        // Its controls open over the canvas as the select panel does: closed, the tool kept.
        let liquifyModes = app.segmentedControls["liquifyPanel.modePicker"]
        if liquifyModes.waitForExistence(timeout: 2) { tool("toolbar.liquifyButton") }
        XCTAssertTrue(liquifyModes.waitForNonExistence(timeout: 5), "setup: the Liquify controls closed, the band clear")
        let pushed = [Probe(x: left - 0.03, y: Scene.laneY), Probe(x: left - 0.05, y: Scene.laneY)]
        editThenUndoAtRest("liquify", probes: pushed) {
            canvas.coordinate(withNormalizedOffset: at(left + 0.01, Scene.laneY))
                .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: at(left - 0.07, Scene.laneY)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }

        // A stroke on the top heavy layer, not the active one, undone at rest.
        tool("toolbar.brushButton")
        openLayerPanel(app)
        let upper = app.staticTexts["layerPanel.row.\(Scene.upperLayer)"]
        XCTAssertTrue(upper.waitForExistence(timeout: 5), "setup: row \(Scene.upperLayer)")
        upper.tap()
        closeLayerRail(app)
        waitSettled(app, "the upper layer selected")
        editThenUndoAtRest("other-layer", probes: [Probe(x: 0.66, y: Scene.lowerLaneY), Probe(x: 0.72, y: Scene.lowerLaneY)]) {
            drawLine(on: canvas, from: at(0.60, Scene.lowerLaneY), to: at(0.80, Scene.lowerLaneY))
        }

        print("UNDOREST table (shown s, pairs before shown): " + timings.map {
            "\($0.name)=\($0.shown.map { String(format: "%.2f", $0) } ?? "never")/\($0.pairsBeforeShown)"
        }.joined(separator: " "))
        XCTAssertEqual(lostEdits, [], "an edit left the screen")
        for t in timings {
            if t.rested { XCTAssertEqual(t.tappedAt, "rest", "PREMISE \(t.name): its edit came to rest, the tap did not") }
            XCTAssertEqual(t.wrong, [], "\(t.name): a wrong picture on screen")
            XCTAssertNotNil(t.shown, "\(t.name): the undone picture never showed")
            XCTAssertLessThanOrEqual(t.shown ?? .infinity, Self.bound,
                                     "\(t.name): the Undo took \(t.shown.map { String(format: "%.2f", $0) } ?? "never") s to show")
        }
    }
}
