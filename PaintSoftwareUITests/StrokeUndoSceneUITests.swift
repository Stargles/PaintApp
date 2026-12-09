import XCTest

/// **A stroke placed and undone leaves the screen at once, and comes back at once on Redo — on a Test1-shaped
/// scene, timed.** The owner, Dec 7, his first minute on d2adfd87: a pencil stroke on 'Layer 3' (in a folder
/// whose sibling 'Layer 7' carries an HSV Shift, hidden, under 'Vector 3' and 'Layer 6' of ~7k strokes),
/// undone 0.3 s after its lift with a two-finger tap — and the stroke stayed on screen 1.2 s, until the frame's
/// bake landed (his recording: `ink held rev=6` at the lift, `ink dropped rev=7 "graded by the composite"` at
/// the bake).
///
/// The scene is `UITestSeeds.seedHideSceneIfRequested` (HideSceneUITests' `Scene`): the active layer at the
/// bottom of a folder, an HSV Shift above it, two heavy layers above that. The stroke is drawn with a finger and
/// the pen on bare paper, away from every other layer's ink; then Undo, then Redo, each timed from the tap
/// to the first screenshot that shows the right picture (**shown**) and to the frame at rest on its bake
/// (**settled**) — once with the grade shown, once hidden (the owner's state). On **every** screenshot from the
/// tap on, the band stays red and the top layer's post blue (no layer drawn out of its place), and once the
/// stroke is shown gone (or back) it never flickers the other way. One `UNDOSTROKE` line per edit — AGENTS.md
/// bar 7's timed sweep reads them.
final class StrokeUndoSceneUITests: PaintUITestCase {

    /// `UITestSeeds.HideScene`, which this target does not compile.
    private enum Scene {
        static let canvasSize = CGSize(width: 5000, height: 5000)
        static let currentFrame = 1
        static let gradedLayer = 1
        static let bandY = 0.5
        static let postX = 0.38
        static let bareX = 0.45
        /// The stroke: on paper above the band, left of the posts, below the grade's reach (its ends' caps).
        static let strokeY = 0.41
        static let strokeFrom = 0.08
        static let strokeTo = 0.30
    }

    private struct Reading: Equatable {
        /// Ink at the stroke's probes (any of them dark), the band red at the bare probe, the post blue.
        var stroke: Bool, bandRed: Bool, postBlue: Bool
        var code: String { "\(stroke ? "ink" : "paper"),\(bandRed ? "red" : "NOTred"),\(postBlue ? "blue" : "NOTblue")" }
    }

    private func read(_ canvas: XCUIElement, paper: CGRect) -> Reading {
        let pixels = ScreenshotPixels(XCUIScreen.main.screenshot().image)
        let frame = canvas.frame
        func point(_ x: Double, _ y: Double) -> CGPoint {
            let p = onHost(paper, x, y)
            return CGPoint(x: frame.minX + p.dx * frame.width, y: frame.minY + p.dy * frame.height)
        }
        // The stroke is a few points wide at fit zoom: a short column at three places along it.
        var stroke = false
        for x in [0.14, 0.19, 0.24] {
            let centre = point(x, Scene.strokeY)
            for dy in stride(from: -3.0, through: 3.0, by: 1.0)
            where isInk(pixels?.pixel(at: CGPoint(x: centre.x, y: centre.y + dy))) { stroke = true }
        }
        return Reading(stroke: stroke, bandRed: isRed(pixels?.pixel(at: point(Scene.bareX, Scene.bandY))),
                       postBlue: isBlue(pixels?.pixel(at: point(Scene.postX, Scene.bandY))))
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

    private func waitSettled(_ app: XCUIApplication, _ what: String, timeout: TimeInterval = 400) {
        // A trace every 30 s, so a settle that never comes shows what the canvas did meanwhile.
        let start = Date()
        var traced = start
        let settled = NSPredicate { _, _ in
            if Date().timeIntervalSince(traced) >= 30 {
                traced = Date()
                print("UNDOSTROKE settle \(what) +\(Int(traced.timeIntervalSince(start)))s bar \(self.bakeBarValue(app)); "
                      + app.otherElements["canvas.host"].label.prefix(400))
            }
            return self.currentFrameSettled(app)
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settled, object: nil)], timeout: timeout),
                       .completed, "PREMISE: \(what); bar \(bakeBarValue(app)); \(app.otherElements["canvas.host"].label)")
    }

    private struct Timing {
        let name: String; let shown: Double?; let settled: Double?; let wrong: [String]
        /// The canvas state at the first right screenshot: "rest" there means the edit waited for the bake.
        let shownAt: String
        /// Live pairs asked for from the tap until the canvas came to rest (`rebuilds:`) — at rest the pair is
        /// remade for the next touch-down, which is not this edit's.
        let pairsAsked: Int
        /// The canvas state at the tap. "rest" means the bake had landed first and retired the held ink, so the
        /// edit is the at-rest case (a pair is remade; BUGS, "Undo of held ink: two cases…"), not the held-ink one.
        let tappedAt: String
    }

    /// Taps `button` and watches the screen until the stroke reads `strokeShown` and the frame is at rest.
    private func timeEdit(_ app: XCUIApplication, _ canvas: XCUIElement, paper: CGRect, _ name: String,
                          strokeShown: Bool, button: XCUIElement, limit: TimeInterval = 40) -> Timing {
        XCTAssertTrue(button.waitForExistence(timeout: 5), "setup: \(name)'s button")
        let rebuildsBefore = Int(readField(app, "rebuilds:")) ?? 0
        let tappedAt = readField(app, "sandwich:")
        button.tap()
        let tapped = Date()
        var shown: Double?, settled: Double?, shownAt = "never"
        var wrong: [String] = [], samples: [String] = []
        var rebuildsBeforeRest = rebuildsBefore
        while Date().timeIntervalSince(tapped) < limit {
            let reading = read(canvas, paper: paper)
            let seconds = Date().timeIntervalSince(tapped)
            // State and pair count off one read of the label.
            let fields = canvas.label.split(separator: " ")
            func field(_ prefix: String) -> String {
                fields.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) } ?? "?"
            }
            let state = field("sandwich:")
            if state != "rest", let rebuilds = Int(field("rebuilds:")) { rebuildsBeforeRest = rebuilds }
            samples.append(String(format: "%.2f:%@:%@", seconds, state, reading.code))
            // A layer out of its place, or the edit shown and then taken back (a flicker), is a wrong picture.
            if !reading.bandRed || !reading.postBlue || (shown != nil && reading.stroke != strokeShown) {
                wrong.append(String(format: "%.2f s %@ %@", seconds, state, reading.code))
                if wrong.count <= 3 { attachScreenshot(XCUIScreen.main, String(format: "%@-wrong-%.2f", name, seconds)) }
            }
            if shown == nil, reading.stroke == strokeShown {
                shown = seconds
                shownAt = state
            }
            if shown != nil, currentFrameSettled(app) {
                settled = Date().timeIntervalSince(tapped)
                let last = read(canvas, paper: paper)
                if last.stroke != strokeShown || !last.bandRed || !last.postBlue { wrong.append("settled on \(last.code)") }
                break
            }
        }
        print(String(format: "UNDOSTROKE %@ tappedAt %@ shown %@ s settled %@ s wrong %d shownAt %@; rebuilds %ld -> %ld (%@ at the end) r1last %@ tdb %@; samples %@",
                     name, tappedAt, shown.map { String(format: "%.2f", $0) } ?? "never",
                     settled.map { String(format: "%.2f", $0) } ?? "never", wrong.count, shownAt,
                     rebuildsBefore, rebuildsBeforeRest, readField(app, "rebuilds:"), readField(app, "r1last:"), readField(app, "tdb:"),
                     (samples.prefix(12) + (samples.count > 12 ? ["… \(samples.count) in all"] : [])).joined(separator: " ")))
        attachScreenshot(XCUIScreen.main, "\(name)-end")
        return Timing(name: name, shown: shown, settled: settled, wrong: wrong, shownAt: shownAt,
                      pairsAsked: rebuildsBeforeRest - rebuildsBefore, tappedAt: tappedAt)
    }

    func testAStrokeUndoneAndRedoneShowsTheRightPictureAtOnce() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedHideScene",
                                "-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes)]
        XCTAssertTrue(launchIntoEditor(app, size: Scene.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 5000×5000 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        waitSettled(app, "frame \(Scene.currentFrame) baked")
        let paper = paperRect(in: canvas, canvasSize: Scene.canvasSize)
        let undo = app.buttons["sideToolbar.undoButton"], redo = app.buttons["sideToolbar.redoButton"]
        // A pen wide enough to read at fit zoom on a 5000² paper (InteractionHitchUITests' width).
        setBrushSize(app, normalized: 0.3)

        var timings: [Timing] = []
        func strokeUndoRedo(_ suffix: String) {
            let before = read(canvas, paper: paper)
            XCTAssertEqual(before, Reading(stroke: false, bandRed: true, postBlue: true),
                           "PREMISE\(suffix): bare paper where the stroke goes, the band and post in place")
            drawLine(on: canvas, from: onHost(paper, Scene.strokeFrom, Scene.strokeY),
                     to: onHost(paper, Scene.strokeTo, Scene.strokeY))
            let lifted = read(canvas, paper: paper)
            attachScreenshot(XCUIScreen.main, "lifted\(suffix)")
            XCTAssertTrue(lifted.stroke, "PREMISE\(suffix): the stroke is on screen at its lift (\(lifted.code))")
            // The owner's: Undo a moment after the lift, while the frame's picture is still being made.
            timings.append(timeEdit(app, canvas, paper: paper, "undo\(suffix)", strokeShown: false, button: undo))
            timings.append(timeEdit(app, canvas, paper: paper, "redo\(suffix)", strokeShown: true, button: redo))
            // Back to the scene as it started, untimed.
            undo.tap()
            waitSettled(app, "the stroke undone again\(suffix)")
        }
        strokeUndoRedo("")
        // The owner's state: the HSV Shift above the active layer hidden.
        openLayerPanel(app)
        let eye = app.buttons["layerPanel.row.\(Scene.gradedLayer).visibility"]
        XCTAssertTrue(eye.waitForExistence(timeout: 5), "setup: row 1's eye")
        eye.tap()
        waitSettled(app, "the grade hidden")
        strokeUndoRedo("-gradeHidden")

        let table = timings.map { t in
            "\(t.name)=\(t.shown.map { String(format: "%.2f", $0) } ?? "never")/\(t.settled.map { String(format: "%.2f", $0) } ?? "never")"
        }
        print("UNDOSTROKE table (shown/settled s): \(table.joined(separator: " "))")
        for t in timings {
            XCTAssertEqual(t.wrong, [], "\(t.name): a wrong picture on screen")
            XCTAssertNotNil(t.shown, "\(t.name): the edit never showed")
            // The owner's defect: the undone stroke stayed up until the bake brought the canvas to rest.
            XCTAssertNotEqual(t.shownAt, "rest", "\(t.name): the edit was shown only once the bake landed")
            // The picture under the held ink is the frame without the stroke: the held ink alone answers both.
            // In Release the bake can land between Undo and Redo; a Redo tapped at rest has no held ink left.
            if t.tappedAt != "rest" { XCTAssertEqual(t.pairsAsked, 0, "\(t.name): a live pair was remade for ink the active layer's host draws") }
        }
    }

    // MARK: - The eraser on a stroke whose picture has not landed (BUGS, "Held stroke cut by the eraser")

    /// **A stroke the eraser cuts a moment after its lift keeps the ink outside the eraser's path on screen, on every
    /// frame** — Cut (a new document's mode) and Erase, each across one end of a stroke drawn a moment before, while
    /// its held picture is still up (the active layer under the grade: the held ink stays until the bake lands). On
    /// 7c194258 the cut pieces' fresh ids took the stroke's whole held picture down at the eraser's lift, and the rest of
    /// the stroke was off the screen until the next picture landed. Read two ways: the in-app probe on every committed
    /// frame at the stroke's middle (`InkContinuityProbe`, `ink:` dips — the eraser crosses the stroke's far end, clear
    /// of the middle), and screenshots at two points outside the eraser's path until the frame is at rest.
    func testAStrokeErasedBeforeItsPictureLandsKeepsItsUncutInkOnScreen() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedHideScene", "-uiTestInkProbe",
                                "-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes)]
        XCTAssertTrue(launchIntoEditor(app, size: Scene.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 5000×5000 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        waitSettled(app, "frame \(Scene.currentFrame) baked")
        let paper = paperRect(in: canvas, canvasSize: Scene.canvasSize)
        let undo = app.buttons["sideToolbar.undoButton"]
        setBrushSize(app, normalized: 0.3)
        // The tool sweep's eraser: wide enough that a synthesized drag cuts the stroke full width.
        setBrushSize(app, tool: "eraser", normalized: 0.35)
        closeEraserPanel(app)
        /// The eraser's path: across the stroke's far end, clear of the probe at its middle and of the outer probes.
        let eraserX = 0.27, outer = [0.11, 0.16]

        func uncutInkShown() -> Bool {
            let pixels = ScreenshotPixels(XCUIScreen.main.screenshot().image)
            let frame = canvas.frame
            return outer.allSatisfy { x in
                let p = onHost(paper, x, Scene.strokeY)
                let centre = CGPoint(x: frame.minX + p.dx * frame.width, y: frame.minY + p.dy * frame.height)
                return stride(from: -3.0, through: 3.0, by: 1.0).contains { dy in
                    isInk(pixels?.pixel(at: CGPoint(x: centre.x, y: centre.y + dy)))
                }
            }
        }

        for mode in ["Cut", "Erase"] {
            selectVectorEraserMode(app, mode)
            app.buttons["toolbar.brushButton"].tap()
            let dipsBefore = Int(readField(app, "ink:").split(separator: ",").last ?? "") ?? -1
            drawLine(on: canvas, from: onHost(paper, Scene.strokeFrom, Scene.strokeY),
                     to: onHost(paper, Scene.strokeTo, Scene.strokeY))
            XCTAssertTrue(uncutInkShown(), "PREMISE \(mode): the stroke is on screen at its lift")
            app.buttons["toolbar.eraserButton"].tap()
            drawLine(on: canvas, from: onHost(paper, eraserX, Scene.strokeY - 0.04),
                     to: onHost(paper, eraserX, Scene.strokeY + 0.04))
            let erasedAt = readField(app, "sandwich:")
            var wrong: [String] = []
            let lifted = Date()
            while Date().timeIntervalSince(lifted) < 40 {
                let seconds = Date().timeIntervalSince(lifted)
                if !uncutInkShown() {
                    wrong.append(String(format: "%.2f s %@", seconds, readField(app, "sandwich:")))
                    if wrong.count <= 2 { attachScreenshot(XCUIScreen.main, String(format: "%@-uncut-gone-%.2f", mode, seconds)) }
                }
                if seconds > 4, currentFrameSettled(app) { break }
            }
            let ink = readField(app, "ink:")
            let dipsAfter = Int(ink.split(separator: ",").last ?? "") ?? -1
            print("ERASEHELD \(mode) erasedAt \(erasedAt) wrong \(wrong.count) \(wrong.prefix(6)) ink \(ink) inkdip \(readField(app, "inkdip:")) trace \(canvas.value ?? "")")
            attachScreenshot(XCUIScreen.main, "\(mode)-end")
            // Exercised only while the stroke's picture had not landed: at rest the held ink was already retired.
            XCTAssertNotEqual(erasedAt, "rest", "PREMISE \(mode): the eraser lifted before the stroke's picture landed")
            XCTAssertEqual(dipsAfter, dipsBefore, "\(mode): a committed frame lost the stroke's uncut ink (\(ink))")
            XCTAssertEqual(wrong, [], "\(mode): the ink outside the eraser's path left the screen")
            // Back to the scene as it started: the erase, then the stroke.
            undo.tap(); undo.tap()
            waitSettled(app, "the stroke and its erase undone (\(mode))")
        }
    }
}
