import XCTest

/// **Distort, driven the way the artist drives it** — LASSO_MOVE.md §3 stage 5.
///
/// `DistortLogicTests` owns the geometry: that the preview matrix and the bake matrix are one map,
/// that a corner drag moves one corner, that an invalid quad is refused. Three things it cannot say,
/// and all three are what this file is for:
///
///  * the **Distort segment is reachable** on the Move bar and selecting it does not disable the
///    piece — the failure mode a mode picker has when only its model half is built;
///  * a **corner handle actually takes the drag**, rather than the touch falling through to the move
///    band or the canvas underneath. Nothing in the model can tell you which view claimed a touch;
///  * the **caption says who is refused**, which is the whole of what replaced
///    `TransformMode.isImplemented` — and it has to be absent on a raster piece, or Distort would
///    read as unbuilt on the one tier that has it.
///
/// A small class on purpose (CLAUDE.md's cost model: `xcodebuild` distributes per test *class*, so a
/// short one lands on a free clone and lengthens nothing).
final class DistortUITests: PaintUITestCase {

    /// **Pull the top-left corner of a floating raster piece and the bake foreshortens.**
    ///
    /// The gesture is the real one: fill a rectangle, select it, Move, tap Distort, drag the corner
    /// handle, Done. The two operands are two rows of the committed canvas — the top of the piece and
    /// its bottom — and the assertion is that the first is narrower, which the affine arm cannot
    /// produce however far the corner is dragged.
    ///
    /// **The grip is found by measuring the block, not by aiming at the coordinate the selection was
    /// asked for** — see `inkTopLeft`, which carries why, and which is a symptom of the
    /// already-filed shrink-with-zoom defect rather than a fix for it.
    func testDraggingACornerInDistortForeshortensTheCommittedPiece() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        // A raster layer: on a vector one Move lifts geometry instead, which Distort declines — see
        // the caption test below.
        addRasterLayer(app)

        app.buttons["toolbar.selectButton"].tap()
        let rectangleMode = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangleMode.waitForExistence(timeout: 5))
        rectangleMode.tap()
        // On the paper the Select menu's bar leaves visible. `region` is where the loop is asked for with
        // room for the drag's undershoot and for what the later steps move: every measurement below
        // looks only in it.
        let visible = visiblePaperRect(app, in: canvas)
        let loopTop = onHost(visible, 0.55, 0.12), loopBottom = onHost(visible, 0.80, 0.52)
        let region = CGRect(x: loopTop.dx - 0.05, y: loopTop.dy - 0.03,
                            width: loopBottom.dx - loopTop.dx + 0.15, height: loopBottom.dy - loopTop.dy + 0.18)
        dragOnCanvas(app, from: loopTop, to: loopBottom)
        let fillButton = app.buttons["selectPanel.fillButton"]
        XCTAssertTrue(fillButton.waitForExistence(timeout: 5))
        fillButton.tap()

        // Where the block actually landed, which is not where the drag asked for it.
        //
        // **The loop is not re-drawn, and that is what makes the aim exact**: Fill leaves the
        // selection standing, so Move lifts the same rectangle that was just painted and the box's
        // top-left grip sits on the ink's own top-left. Drawing a second loop would have put a
        // second, differently-undershot rectangle between the measurement and the grip.
        let filledProbe = try settledProbe(canvas, window: region)
        let filled = try inkTopLeft(filledProbe, in: region)
        // How tall the block landed, down a column just inside its left edge — the two rows read after
        // Done are placed by it rather than at fixed offsets, because the block is a share of the paper
        // the Select bar leaves visible, and that share is much smaller on an upright iPad 9 than on a 13".
        let blockHeight = inkedHeight(filledProbe, column: filled.x + 0.02, from: region.minY, to: region.maxY)
        XCTAssertGreaterThan(blockHeight, 0.05, "PREMISE: the filled block is tall enough to read two rows of")
        app.buttons["toolbar.moveButton"].tap()

        let doneButton = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5), "Move should float the filled block")
        let distort = app.buttons["Distort"]
        XCTAssertTrue(distort.waitForExistence(timeout: 5), "the mode picker offers Distort")
        distort.tap()
        XCTAssertFalse(app.staticTexts["moveBar.modeCaption"].exists,
                       "Distort on a raster piece is not refused, so the bar has nothing to caption")

        // The top-left grip sits on the block's own top-left. Pull it most of the way across the block (a fifth of the
        // canvas on an upright iPad, where the block is about that wide; on a landscape one the block is 0.18 of the host
        // and a fifth would carry the grip past its far side, leaving no top edge to read).
        let blockWidth = inkedWidth(filledProbe, row: filled.y + blockHeight / 2, from: region.minX, to: region.maxX)
        let pull = min(0.20, 0.7 * blockWidth)
        dragOnCanvas(app, from: CGVector(dx: filled.x, dy: filled.y),
                     to: CGVector(dx: filled.x + pull, dy: filled.y))
        XCTAssertTrue(app.buttons["moveBar.resetButton"].isEnabled,
                      "a pulled corner is a change Reset has to be able to put back")

        // **A distorted box is still draggable by its band**, which is the one thing the preview's
        // change of mechanism could plausibly have broken: while a piece is distorted the outline and
        // the artwork are shown under a `CATransform3D` with the layer's anchor point moved to its
        // origin, so UIKit has to invert a *projective* layer transform to decide the touch is on the
        // band. Nothing in the model can say whether it did.
        let held = try inkTopLeft(try settledProbe(canvas, window: region), in: region)
        dragOnCanvas(app, from: CGVector(dx: filled.x + 0.16, dy: filled.y + 0.09),
                     to: CGVector(dx: filled.x + 0.16, dy: filled.y + 0.15))
        let moved = try inkTopLeft(try settledProbe(canvas, window: region), in: region)
        XCTAssertGreaterThan(moved.y, held.y + 0.02,
                             "the move band still takes a touch through the perspective transform")

        doneButton.tap()
        XCTAssertTrue(rectangleMode.waitForExistence(timeout: 5), "the piece baked and the Select menu came back")

        // Two rows of the committed canvas, near the top of the piece and near its bottom — measured
        // from where the band drag left it, not from where it was lifted. The window is wide enough
        // to hold the whole block at either row, so what separates them is the map and nothing else.
        let after = try settledProbe(canvas, window: region)
        let top = inkedWidth(after, row: moved.y + blockHeight * 0.15, from: region.minX, to: region.maxX)
        let bottom = inkedWidth(after, row: moved.y + blockHeight * 0.85, from: region.minX, to: region.maxX)
        XCTAssertGreaterThan(bottom, 0.12, "the bottom edge of the piece is still its full width")
        XCTAssertLessThan(top, bottom - 0.06,
                          "the committed piece is a trapezoid, which no affine transform of a "
                          + String(format: "rectangle can be — top %.3f, bottom %.3f", top, bottom))
    }

    /// **A lassoed *drawing* can be distorted now, and the canvas shows the keystone.**
    ///
    /// This test used to assert the opposite. It said a vector float was refused, and it was right
    /// until KEYFRAMES.md §8 stage 4 — the rest-space dab bake — merged on 2026-09-02 and made the
    /// refusal's own argument false; the sentence in the shipped source outlived it by four days.
    /// TODO item (12).
    ///
    /// **What only a running app can say, and why this is the test rather than another logic one.**
    /// `InkDistortLogicTests` owns the geometry and the per-dab width. Three things it cannot reach:
    /// that the Distort segment is offered on a *vector* float at all rather than captioned as
    /// refused; that a corner grip on `ObjectTransformOverlayView` — a different overlay from the
    /// raster tier's — takes the drag rather than letting it fall through to the move band; and that
    /// the ink on the canvas is a **wedge** afterwards. The last one is the whole feature: a
    /// horizontal line of constant width becomes one that is visibly thicker at one end, which no
    /// affine map of it can produce.
    func testDistortingALassoedDrawingKeystonesTheInkOnTheCanvas() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // The default layer is a vector one, so this stroke lifts as geometry rather than as pixels. On
        // `rowAboveTheDock`, above the Select and Move bars.
        let row = rowAboveTheDock(canvas)
        dragOnCanvas(app, from: CGVector(dx: 0.25, dy: row), to: CGVector(dx: 0.80, dy: row))
        let drawn = try settledProbe(canvas)
        let leftBefore = inkedHeight(drawn, column: 0.35, from: 0.09, to: 0.45)
        let rightBefore = inkedHeight(drawn, column: 0.70, from: 0.09, to: 0.45)
        XCTAssertGreaterThan(leftBefore, 0.001, "setup: there is a line on the canvas")
        XCTAssertEqual(leftBefore, rightBefore, accuracy: 0.006,
                       "setup: and it is the same width at both ends before anything distorts it")

        app.buttons["toolbar.selectButton"].tap()
        let rectangleMode = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangleMode.waitForExistence(timeout: 5))
        rectangleMode.tap()
        dragOnCanvas(app, from: CGVector(dx: 0.15, dy: row - 0.12), to: CGVector(dx: 0.85, dy: row + 0.12))   // inside the paper: its right edge is at host x ~0.89 on a landscape iPad
        app.buttons["toolbar.moveButton"].tap()

        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5),
                      "Move floats the lassoed drawing")
        let caption = app.staticTexts["moveBar.modeCaption"]
        XCTAssertFalse(caption.exists, "Uniform is the mode it lifts in, and Uniform is not refused")

        let distort = app.buttons["Distort"]
        XCTAssertTrue(distort.waitForExistence(timeout: 5), "the mode picker offers Distort")
        distort.tap()
        XCTAssertFalse(caption.waitForExistence(timeout: 2),
                       "and a drawing is no longer one of the things Distort declines")

        // The box hugs the ink, so its top-left grip sits a little above the line's left end. Pull it
        // up and left: the left edge of the box grows and the right edge does not, which is a
        // keystone and not any affine of a rectangle.
        let box = try inkTopLeft(drawn, in: CGRect(x: 0.15, y: row - 0.12, width: 0.70, height: 0.24))
        dragOnCanvas(app, from: CGVector(dx: box.x, dy: box.y),
                     to: CGVector(dx: box.x - 0.06, dy: box.y - 0.14))
        XCTAssertTrue(app.buttons["moveBar.resetButton"].isEnabled,
                      "a pulled corner is a change Reset has to be able to put back")

        app.buttons["moveBar.doneButton"].tap()
        XCTAssertTrue(rectangleMode.waitForExistence(timeout: 5), "the piece baked")

        let after = try settledProbe(canvas)
        let leftAfter = inkedHeight(after, column: 0.35, from: 0.09, to: 0.45)
        let rightAfter = inkedHeight(after, column: 0.70, from: 0.09, to: 0.45)
        // The picture, saved so a person can open it. `xcresulttool export attachments` pulls it out
        // of the run's bundle.
        attachScreenshot(canvas, "distorted-ink")

        XCTAssertGreaterThan(leftAfter, 0.001, "the line is still on the canvas after the bake")
        XCTAssertGreaterThan(leftAfter, rightAfter + 0.008,
                             "the committed line is a wedge, which no affine map of a constant-width "
                             + String(format: "line can be — left %.4f, right %.4f", leftAfter, rightAfter))
    }
}
