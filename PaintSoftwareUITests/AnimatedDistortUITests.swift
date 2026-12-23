import XCTest

/// **An animated Distort, driven the way the artist drives it** — KEYFRAMES.md §8 stage 5b.
///
/// `AnimatedDistortLogicTests` owns the arithmetic: that the key stores a keystone, that both render
/// reads answer a projective map, that the blend carries the perspective row. Three things it cannot
/// say, and all three are what this file is for:
///
///  * that the **Distort segment is offered** on a float raised over a cel that carries pose keys —
///    the caption arm has been wrong about a whole tier twice now (a lassoed drawing until
///    2026-09-06, a transformation layer until stage 5b), and only a running bar can answer it;
///  * that **the keyframe workflow and the Move box meet** — mark, scrub, Move, Distort, Done, mark.
///    Every step is a different view and the model cannot see whether an artist can get from one to
///    the next;
///  * that a **scrubbed in-between shows a keystone on the canvas**. That is the whole feature, and
///    the measurement is one an affine cannot fake: two lines of the same length end up **different
///    lengths**, which every affine map there is leaves equal. If the blend dropped the perspective
///    row, or if a render read went back to the linearisation, the in-between would show two lines
///    of one length and this goes red.
///
/// A small class on purpose (CLAUDE.md's cost model: `xcodebuild` distributes per test *class*).
final class AnimatedDistortUITests: PaintUITestCase {

    /// The part of the host the fingerprint samples while waiting for the canvas to settle — the
    /// whole width of the paper's upper half, where every drawing this file makes lives.
    private let inkWindow = CGRect(x: 0.15, y: 0.10, width: 0.75, height: 0.40)

    /// **Every inked row of the canvas, as `(y, leftmost x, width)`** — one scan, and the only
    /// geometry this file measures.
    ///
    /// **A row that spans essentially the whole window is the letterbox, not ink.** The canvas is
    /// centred inside a black `canvas.host`, so the bands around it read as ink to a darkness probe —
    /// seven solid rows across the top, measured. Skipping them by width rather than by a hardcoded
    /// margin is what stops the scan reporting the *window's own corner*, which is what a not-ink
    /// answer looks like and what cost `DistortUITests` two runs through the same door.
    ///
    /// **Every row, not every third.** A single brush stroke here is about **0.002** of the
    /// screenshot's height, so a three-row stride steps straight over it and the scan reports an
    /// empty canvas with a line plainly on it. That cost this file two runs of its own. On an upright
    /// iPad 9 the stroke is **two pixels** dark of a 2,120-pixel host (MEASURED), so the row step has
    /// to stay under a pixel there too: 1,500 rows over 0.73 of the host is 1.0 px on it.
    private func inkedRows(_ probe: (Double, Double) -> Bool,
                           from y0: Double = 0.02, to y1: Double = 0.75)
        -> [(y: Double, left: Double, width: Double)] {
        let rowSteps = 1500, columnSteps = 320
        // Columns read: the whole width on a portrait iPad (where the paper fills it), the paper alone on a
        // landscape one — beside it is the black surround, which a dark-pixel probe reads as ink on every row.
        let window = XCUIApplication().windows.firstMatch.frame
        let landscape = window.width > window.height
        let (colLo, colSpan) = landscape ? (0.18, 0.70) : (0.05, 0.90)
        // …and rows: the toolbar's lower edge (to ~0.07) and the timeline (from ~0.63) are anti-aliased dark rows too,
        // which would join the lines' clusters.
        let (y0, y1) = landscape ? (max(y0, 0.09), min(y1, 0.55)) : (y0, y1)
        var rows: [(y: Double, left: Double, width: Double)] = []
        for i in 0...rowSteps {
            let y = y0 + (y1 - y0) * Double(i) / Double(rowSteps)
            let hits = (0...columnSteps).filter { probe(colLo + colSpan * Double($0) / Double(columnSteps), y) }
            guard let first = hits.first, let last = hits.last else { continue }
            let width = colSpan * Double(last - first) / Double(columnSteps)
            guard width < 0.95 * colSpan else { continue }   // a solid row is the letterbox
            rows.append((y, colLo + colSpan * Double(first) / Double(columnSteps), width))
        }
        return rows
    }

    /// **The two drawn lines, each as its full horizontal extent** — the only geometry this file
    /// measures.
    ///
    /// Two lines the same length become two lines of *different* lengths under a foreshortening and
    /// stay the same length under every affine there is, so the ratio between these two numbers is
    /// the whole assertion.
    ///
    /// **The extent across a cluster's rows, not the widest single row.** A scrubbed in-between sits
    /// a fraction of a degree off level — MEASURED at 0.5-0.7° on this pair of keys, which is the
    /// factored blend's own arithmetic and not a defect — and a line one stroke thick that is tilted
    /// by a degree occupies **no single row of the screenshot**: the per-row reading collapsed a
    /// 0.47-long line into fifteen 0.03-long slices and read as a drawing that had gone. Taking the
    /// cluster's min-left to max-right is level-tolerant and reads the same number on a level line.
    ///
    /// The rows fall into two clusters because the drawing is two lines; the gap between them is by
    /// far the largest gap in the list, so splitting there needs no threshold.
    private func inkLines(_ probe: (Double, Double) -> Bool)
        -> (top: (y: Double, left: Double, width: Double),
            bottom: (y: Double, left: Double, width: Double))? {
        let rows = inkedRows(probe)
        guard rows.count > 1 else { return nil }
        var split = 1
        var widest = 0.0
        for i in 1..<rows.count where rows[i].y - rows[i - 1].y > widest {
            widest = rows[i].y - rows[i - 1].y
            split = i
        }
        func line(_ cluster: ArraySlice<(y: Double, left: Double, width: Double)>)
            -> (y: Double, left: Double, width: Double)? {
            guard let left = cluster.map(\.left).min(),
                  let right = cluster.map({ $0.left + $0.width }).max(),
                  let y = cluster.map(\.y).min() else { return nil }
            return (y, left, right - left)
        }
        guard let top = line(rows[..<split]), let bottom = line(rows[split...]) else { return nil }
        return (top, bottom)
    }

    /// Moves the playhead by tapping the cel block, and raises its menu with a second tap.
    private func markKeyframe(_ app: XCUIApplication, onCelAt dx: Double) {
        let cel = app.otherElements["timeline.cel.0.0"]
        XCTAssertTrue(cel.waitForExistence(timeout: 5))
        let target = cel.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5))
        target.tap()
        target.tap()
        let add = app.buttons["timeline.menu.Add Keys"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "The second tap raises the cel menu")
        add.tap()
    }

    private func scrub(_ app: XCUIApplication, toCelFraction dx: Double) {
        let cel = app.otherElements["timeline.cel.0.0"]
        XCTAssertTrue(cel.waitForExistence(timeout: 5))
        cel.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).tap()
    }

    /// **Mark, scrub, Move, Distort, Done, mark — and every frame between the two marks shows a
    /// keystone.**
    ///
    /// The gesture is §2.26/§2.27's own workflow with a Distort in the middle of it, and the
    /// assertion is on the *in-between*, not on either key: a constant-width line drawn flat becomes
    /// visibly thicker at one end at frame 6, which no affine map of it can be. That is
    /// simultaneously a test of the writer (the key kept the keystone), the blend (the perspective
    /// row survived) and the render read (the channel handed the renderer a homography), and it fails
    /// if any one of the three flattens.
    ///
    /// **The wedge at the in-between is also strictly milder than at the key**, which is what stops
    /// this passing for the wrong reason: a track that simply held keyframe B's pose everywhere would
    /// satisfy the first assertion and not the second.
    func testAKeyedDistortShowsAKeystoneAtEveryFrameBetweenTheTwoMarks() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // **Two parallel lines the same length**, on the default vector layer so they lift as
        // geometry rather than as pixels. Two lines rather than one because the measurement is their
        // *lengths*: a foreshortening makes the far one shorter and every affine there is leaves them
        // equal, so the pair is an operand no affine can fake. (A single line's *thickness* would do
        // the same job in principle and not in practice — a stroke is about 0.002 of this
        // screenshot's height, which is four samples to measure a change in.)
        dragOnCanvas(app, from: CGVector(dx: 0.20, dy: 0.20), to: CGVector(dx: 0.85, dy: 0.20))
        dragOnCanvas(app, from: CGVector(dx: 0.20, dy: 0.42), to: CGVector(dx: 0.85, dy: 0.42))
        let drawn = try settledProbe(canvas, window: inkWindow)
        let flat = try XCTUnwrap(inkLines(drawn), "setup: there is ink on the canvas")
        attachScreenshot(canvas, "1-two-flat-lines-at-frame-0")
        XCTAssertGreaterThan(flat.top.width, 0.30, "setup: the top line is most of the way across")
        XCTAssertEqual(flat.top.width, flat.bottom.width, accuracy: 0.03,
                       String(format: "setup: and the two are the same length before anything "
                              + "distorts them — top %.3f, bottom %.3f",
                              flat.top.width, flat.bottom.width))

        // Keyframe A: a bare mark at the first frame — §2.26's first step.
        markKeyframe(app, onCelAt: 0.04)
        let markers = app.otherElements["timeline.keyMarkers.0"]
        XCTAssertTrue(markers.waitForExistence(timeout: 5),
                      "the mark is on the timeline where the artist can see it")
        XCTAssertEqual(markers.value as? String, "0p", "one mark at the first frame, holding no pose yet")

        // Scrub to the far end of the block, raise the Move box, and pick Distort.
        scrub(app, toCelFraction: 0.95)
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5),
                      "Move with no selection floats the whole drawing")
        // The caption's one line answers for the picked mode first and for Duplicate after it, so on a
        // keyframed drawing it says why Duplicate is off — and goes on saying exactly that in Distort,
        // because a mode that declined the piece would take the line over.
        let caption = app.staticTexts["moveBar.modeCaption"]
        let duplicateIsOff = "Duplicate can't stamp a keyframed drawing yet."
        XCTAssertTrue(caption.waitForExistence(timeout: 5), "the bar says why Duplicate is off")
        XCTAssertEqual(caption.label, duplicateIsOff, "in Uniform, the mode the drawing lifts in")
        XCTAssertFalse(app.buttons["moveBar.duplicateButton"].isEnabled, "and Duplicate is off, as it says")
        let distort = app.buttons["Distort"]
        XCTAssertTrue(distort.waitForExistence(timeout: 5), "the mode picker offers Distort")
        distort.tap()
        XCTAssertTrue(distort.isSelected, "Distort is the picked mode")
        XCTAssertEqual(caption.label, duplicateIsOff,
                       "a drawing on a keyframed cel is not one of the things Distort declines")
        attachScreenshot(XCUIScreen.main, "distort-picked-on-a-keyframed-drawing")

        // Pull the box's top-left grip inward along the top edge. The top line shortens and the
        // bottom one does not, which is a keystone and not any affine of two parallel lines.
        let top = try XCTUnwrap(inkLines(try settledProbe(canvas, window: inkWindow))?.top,
                                "the box hugs the ink, so its top grips are on the top line's own "
                                + "ends — measured, because a synthetic drag undershoots and the "
                                + "grip is under ten screen points across")
        // **Both top corners, inward by the same amount — a *symmetric* keystone.** Pulling one
        // corner alone is a keystone too, and it was the first thing this test tried; the trouble is
        // what it does to the in-between rather than to the key. An asymmetric quad's affine factor
        // carries a shear, `Matrix2x2.polar` reports a shear as a rotation (which
        // `PoseComponentsLogicTests` pins in as many words), and §4.3's factored blend therefore
        // *turns* the drawing on its way between the two keys — MEASURED as a 43-row diagonal streak
        // where two horizontal lines were expected. That is the shipped blend behaving as §4.3 says
        // it should, and it makes "how long is each line" the wrong ruler. A symmetric pull has a
        // pure scale for its affine factor, so the in-between stays level and the only thing moving
        // is the foreshortening this test is about.
        dragOnCanvas(app, from: CGVector(dx: top.left, dy: top.y),
                     to: CGVector(dx: top.left + 0.09, dy: top.y))
        dragOnCanvas(app, from: CGVector(dx: top.left + top.width, dy: top.y),
                     to: CGVector(dx: top.left + top.width - 0.09, dy: top.y))
        XCTAssertTrue(app.buttons["moveBar.resetButton"].isEnabled,
                      "a pulled corner is a change Reset has to be able to put back")
        app.buttons["moveBar.doneButton"].tap()

        let keyed = try XCTUnwrap(inkLines(try settledProbe(canvas, window: inkWindow)))
        let atB = (top: keyed.top.width, bottom: keyed.bottom.width)
        attachScreenshot(canvas, "2-keystone-at-keyframe-B")
        XCTAssertLessThan(atB.top, atB.bottom - 0.05, String(format: """
            setup: the committed drawing is a keystone — top %.3f, bottom %.3f
            """, atB.top, atB.bottom))

        // Keyframe B: the second mark commits §2.27's held pose and makes the pair an animation.
        markKeyframe(app, onCelAt: 0.95)
        XCTAssertEqual(markers.value as? String, "0|11", "both ends of the block hold a written key")

        // …and the frame halfway between them is a *partial* keystone: the top line is shorter than
        // the bottom one, and by less than at B.
        scrub(app, toCelFraction: 0.5)
        let between = try XCTUnwrap(inkLines(try settledProbe(canvas, window: inkWindow)))
        let mid = (top: between.top.width, bottom: between.bottom.width)
        attachScreenshot(canvas, "3-in-between-at-the-midpoint")

        XCTAssertGreaterThan(mid.bottom, 0.20, "the drawing is still on the canvas at the in-between")
        XCTAssertLessThan(mid.top, mid.bottom - 0.02, String(format: """
            The scrubbed in-between shows two lines of one length, so the keystone was flattened \
            somewhere between the key and the canvas — top %.3f, bottom %.3f
            """, mid.top, mid.bottom))
        // MEASURED on this document: the two lines differ by **0.112** of the canvas at the
        // midpoint and by **0.197** at keyframe B, against **0.000** where the artist drew them. A
        // track that held B's pose everywhere would read 0.197 at both, and one that flattened the
        // keystone would read 0.000 at both.
        XCTAssertLessThan(mid.bottom - mid.top, atB.bottom - atB.top, String(format: """
            The in-between is exactly as keystoned as keyframe B, so the track is holding B's pose \
            rather than blending toward it — mid %.3f, B %.3f
            """, mid.bottom - mid.top, atB.bottom - atB.top))

        // Undo, back at B: the first press takes the pair of keys off and leaves the drawing as it was
        // put down, and one press for each corner pulled puts the two lines back to one length.
        scrub(app, toCelFraction: 0.95)
        let undo = app.buttons["sideToolbar.undoButton"]
        undo.tap()
        let unkeyed = try XCTUnwrap(inkLines(try settledProbe(canvas, window: inkWindow)))
        XCTAssertEqual(markers.value as? String, "0p", "the keys are gone and the first mark is not")
        XCTAssertEqual(unkeyed.top.width, atB.top, accuracy: 0.01, "undoing the keys leaves the keystone")
        undo.tap()
        undo.tap()
        let restored = try XCTUnwrap(inkLines(try settledProbe(canvas, window: inkWindow)))
        attachScreenshot(canvas, "4-undone")
        XCTAssertEqual(restored.top.width, flat.top.width, accuracy: 0.01, "both corners are back")
        XCTAssertEqual(restored.bottom.width, flat.bottom.width, accuracy: 0.01, "and the far line never moved")
    }
}
