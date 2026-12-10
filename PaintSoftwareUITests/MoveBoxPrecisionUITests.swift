import XCTest

/// **A touch beside the dragging pen makes the Move box a fifth as fast, on the real overlays** —
/// TODO (146). XCUITest cannot synthesise a Pencil, so a finger stands in for the pen and a second
/// finger for the one the owner presses: the rule is touch-type-agnostic on purpose
/// (`PrecisionDrag`), and `MoveBoxPrecisionLogicTests` owns the rule itself and the take. What this
/// file asserts is what only the overlays can: **the touch counter reaches the drag**, **the drag does
/// not jump**, **the finger that makes a drag precise
/// does not also pan the canvas or put the box down when it lifts**, and **the same holds on the
/// raster Move box**, whose pans are a different mechanism from the vector box's raw touches.
///
/// **What this cannot drive, and says so:** the pen. Whether a real Pencil's `UITouch` reaches the
/// window's `TouchCountRecognizer` while it rests on the overlay is the one link left unproven by a
/// finger — the shape snap's own capture says it does (`counter:1/0`), and nothing here contradicts
/// it. A device check is a pen on a box and a finger beside it.
final class MoveBoxPrecisionUITests: PaintUITestCase {

    /// **The picture's box, dragged three times: alone, with a finger landing beside it 0.4 s after the
    /// drag's own — past `PrecisionDrag.joinDelay`, so it is the precision finger and not the second of
    /// two put down together (LASSO_MOVE.md §5.34) — and drifting as a resting finger does, and with one
    /// that rests perfectly still.** The first
    /// is the control — and the proof that the baseline is read correctly, since a count that is off by
    /// one would slow it. The second is the owner's gesture, and a drift is what a two-finger pan is
    /// made of. The third lifts as a tap, which is what commits a box when nothing is dragging it.
    ///
    /// **A finger already down when the drag begins (a resting palm) is not driven here**, and not for
    /// want of trying: the event synthesiser re-issues a touch's identity when a second finger lands
    /// first, so the dragging touch is replaced mid-drag and what the overlay sees is not what a hand
    /// does. That rule — the baseline, and its ratchet — is `MoveBoxPrecisionLogicTests`'.
    func testAFingerPressedBesideAVectorBoxDragMakesItAFifthAsFarAndLeavesTheCanvasAlone() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedImage"]
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let start = try XCTUnwrap(settledMoveBox(app), "the import lifts the picture into a Move box")
        let transform = readTransform(app)

        // **Up** from the box's centre, 150 points on a host that is about a thousand high. Up, because the
        // picture's box starts at 0.43 of the host and the docked timeline covers its lower part on an
        // iPad 9 (the owner's size): a drag down puts the next drag's start under the dock, where the pen
        // grabs the dock and not the box, and the finger beside it is then a plain tap away that puts the
        // box down — which is the app being right and this test asking the dock for a drag.
        let centre = CGVector(dx: start.midX, dy: start.midY)
        let drag = CGVector(dx: 0, dy: -150)
        let aside = CGVector(dx: 0.12, dy: 0.20)
        let drift = CGVector(dx: 30, dy: 20)

        // 1. Control: nothing beside the drag.
        try dragWithAFingerHeldBeside(canvas, from: centre, delta: drag, holding: nil)
        let afterControl = try XCTUnwrap(settledMoveBox(app), "the control drag leaves the box up")
        let controlTravel = start.minY - afterControl.minY
        XCTAssertGreaterThan(controlTravel, 0.10,
                             "PREMISE: an unaccompanied drag is not slowed (it travelled \(controlTravel))")

        // 2. A finger lands beside the drag after it began, and drifts as a resting finger does.
        let from = CGVector(dx: afterControl.midX, dy: afterControl.midY)
        try dragWithAFingerHeldBeside(canvas, from: from, delta: drag, holding: aside, holdDrift: drift)
        attachScreenshot(XCUIScreen.main, "vector-after-the-precise-drag")
        let afterPrecise = try XCTUnwrap(settledMoveBox(app),
                                         "the box is still up: the finger that lifted away from it did not commit it")
        let preciseTravel = afterControl.minY - afterPrecise.minY
        XCTAssertEqual(readTransform(app), transform,
                       "the finger that slowed the drag did not pan the canvas: it is where it was (\(canvas.label))")
        XCTAssertEqual(preciseTravel / controlTravel, 0.2, accuracy: 0.06, canvas.label +
                       " the same drag with a finger beside it moves the box a fifth as far "
                       + "(\(preciseTravel) against \(controlTravel))")
        XCTAssertEqual(afterPrecise.width, afterControl.width, accuracy: 0.002,
                       "…and it is still the same box")
        XCTAssertEqual(readTransform(app), transform,
                       "…and the finger that slowed the drag did not pan the canvas: it is where it was")


        // 3. The same, with the second finger resting perfectly still and lifting as a tap — the case
        // that would put the box down under the pen if the tap-away were still offered the touch.
        let third = CGVector(dx: afterPrecise.midX, dy: afterPrecise.midY)
        try dragWithAFingerHeldBeside(canvas, from: third, delta: drag, holding: aside)
        let afterStill = try XCTUnwrap(settledMoveBox(app),
                                       "the box is still up: a finger that lifts as a tap away from it did not commit it")
        XCTAssertEqual((afterPrecise.minY - afterStill.minY) / controlTravel, 0.2, accuracy: 0.06,
                       "…and it was slowed just the same")
        attachScreenshot(XCUIScreen.main, "vector-box-after-the-three-drags")
    }

    /// **The same on the raster Move box**, which is the recordable one's mechanism: ten pans on a
    /// total-claim overlay rather than raw touches. A filled block is selected and lifted, and its
    /// ink is measured off the canvas before and after each drag — the box has no published frame,
    /// but the piece it carries is drawn where the box is.
    func testAFingerPressedBesideARasterBoxDragMakesItAFifthAsFar() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        // `DistortUITests`' own set-up, so the geometry is the one that already drives this box.
        let filled = try liftAFilledBlockIntoTheRasterMoveBox(app, on: canvas)
        attachScreenshot(XCUIScreen.main, "raster-before-the-drags")

        // Inside the paper: in landscape its right edge is at host x ~0.89 and the black beyond it reads as ink.
        let window = CGRect(x: 0.40, y: 0.16, width: 0.46, height: 0.30)
        func top() throws -> CGPoint {
            try inkTopLeft(try settledProbe(canvas, window: window), in: window)
        }
        let start = try top()
        let transform = readTransform(app)
        // Inside the block, the way `DistortUITests` grabs its band.
        let centre = CGVector(dx: filled.x + 0.16, dy: filled.y + 0.09)
        let drag = CGVector(dx: 0, dy: 150)

        try dragWithAFingerHeldBeside(canvas, from: centre, delta: drag, holding: nil)
        attachScreenshot(XCUIScreen.main, "raster-after-the-control-drag")
        let afterControl = try top()
        let controlTravel = afterControl.y - start.y
        XCTAssertGreaterThan(controlTravel, 0.05,
                             "PREMISE: an unaccompanied drag moves the piece (it travelled \(controlTravel))")

        try dragWithAFingerHeldBeside(canvas, from: CGVector(dx: centre.dx, dy: centre.dy + controlTravel),
                                      delta: drag, holding: CGVector(dx: 0.20, dy: 0.60),
                                      holdDrift: CGVector(dx: 30, dy: 20))
        let afterPrecise = try top()
        let preciseTravel = afterPrecise.y - afterControl.y
        XCTAssertEqual(preciseTravel / controlTravel, 0.2, accuracy: 0.07,
                       "with a finger beside it the piece moves a fifth as far "
                       + "(\(preciseTravel) against \(controlTravel))")
        XCTAssertTrue(app.buttons["moveBar.doneButton"].exists,
                      "the finger that lifted away from the box did not bake the piece")
        XCTAssertEqual(readTransform(app), transform, "…and it did not pan the canvas")

        // The finger that rests perfectly still lifts as a tap: with nothing dragging the piece that
        // is what bakes it.
        try dragWithAFingerHeldBeside(canvas,
                                      from: CGVector(dx: centre.dx, dy: centre.dy + controlTravel + preciseTravel),
                                      delta: drag, holding: CGVector(dx: 0.20, dy: 0.60))
        XCTAssertTrue(app.buttons["moveBar.doneButton"].exists,
                      "a still finger lifting as a tap away from the box did not bake the piece")
        attachScreenshot(XCUIScreen.main, "raster-box-after-the-three-drags")
    }

    // MARK: - Two fingers put down together (LASSO_MOVE.md §5.34)

    /// The canvas's `xform:` translation, in host points.
    private func canvasOffset(_ app: XCUIApplication) throws -> CGVector {
        let parts = readTransform(app).split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(parts.count, 4, "xform: is scale,rotation,dx,dy")
        guard parts.count == 4 else { throw XCTSkip("no xform: field") }
        return CGVector(dx: parts[2], dy: parts[3])
    }

    /// **Two fingers put down together on the placed picture pan the canvas, and the picture stays where
    /// it was on the paper** — the owner, Dec 7: *"when moving a big image, sometimes i like to move
    /// around my canvas too. However pressing down two fingers automatically activates the slow movement
    /// feature so i cant."* Both fingers land on the box's body 20 ms apart, as a hand puts two down, and
    /// travel together. The canvas moves under them; the box moves on the glass by exactly what the canvas
    /// moved — had the first finger dragged it too, it would have gone twice as far, and had the pair been
    /// a hold, the canvas would not have moved at all.
    func testTwoFingersPutDownTogetherOnAPlacedPicturePanTheCanvasAndLeaveThePictureWhereItWas() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedImage"]
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let start = try XCTUnwrap(settledMoveBox(app), "the import lifts the picture into a Move box")
        let offset = try canvasOffset(app)
        let host = canvas.frame

        let pan = CGVector(dx: 60, dy: 30)
        func onTheBox(_ x: CGFloat) -> CGPoint {
            logicalAppPoint(in: host, normalizedOffset: CGVector(dx: start.minX + start.width * x, dy: start.midY))
        }
        let a = onTheBox(0.3), b = onTheBox(0.7)
        func moved(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + pan.dx, y: p.y + pan.dy) }
        try twoFingerGesture(from: (a, b), to: (moved(a), moved(b)), stagger: 0.02, duration: 0.6)
        attachScreenshot(XCUIScreen.main, "placed-picture-after-two-fingers-together")

        let after = try XCTUnwrap(settledMoveBox(app), "the box is still up: two fingers did not put it down")
        let panned = try canvasOffset(app)
        let canvasTravel = CGVector(dx: panned.dx - offset.dx, dy: panned.dy - offset.dy)
        XCTAssertGreaterThan(hypot(canvasTravel.dx, canvasTravel.dy), 30,
                             "two fingers put down together on the box panned the canvas (\(readTransform(app)))")
        XCTAssertEqual(after.minX - start.minX, canvasTravel.dx / host.width, accuracy: 0.004,
                       "the box moved across the glass only with the canvas: it is where it was on the paper")
        XCTAssertEqual(after.minY - start.minY, canvasTravel.dy / host.height, accuracy: 0.004,
                       "…on both axes")
        XCTAssertEqual(after.width, start.width, accuracy: 0.002, "…and it is the same size")

        // **And one finger dragging with a second 0.4 s later is still the precision drag.**
        let control = try XCTUnwrap(settledMoveBox(app))
        // A quarter of the way down the box, not its middle: the pan carried the middle down under the Move bar
        // on a landscape iPad, where a drag grabs the bar and not the box.
        func grab(_ box: CGRect) -> CGVector { CGVector(dx: box.midX, dy: box.minY + box.height * 0.25) }
        let centre = grab(control)
        let up = CGVector(dx: 0, dy: -150)
        try dragWithAFingerHeldBeside(canvas, from: centre, delta: up, holding: nil)
        let alone = try XCTUnwrap(settledMoveBox(app))
        let fullTravel = control.minY - alone.minY
        XCTAssertGreaterThan(fullTravel, 0.10, "PREMISE: one finger alone drags the box (\(fullTravel))")
        let beforePrecise = try canvasOffset(app)
        try dragWithAFingerHeldBeside(canvas, from: grab(alone), delta: up,
                                      holding: CGVector(dx: 0.12, dy: 0.20), holdLandsAt: 0.4)
        let precise = try XCTUnwrap(settledMoveBox(app))
        XCTAssertEqual((alone.minY - precise.minY) / fullTravel, 0.2, accuracy: 0.06,
                       "a second finger 0.4 s after the first slows the drag to a fifth")
        XCTAssertEqual(try canvasOffset(app), beforePrecise, "…and does not pan the canvas")
    }

    /// **The same on the raster Move box**, the floating piece's ten pans on a total-claim overlay: two
    /// fingers put down together on the lifted block pan the canvas, the piece's ink moves on the glass by
    /// exactly what the canvas moved, and the piece is still up — the pair neither dragged nor baked it.
    func testTwoFingersPutDownTogetherOnARasterPiecePanTheCanvasAndLeaveThePieceWhereItWas() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let filled = try liftAFilledBlockIntoTheRasterMoveBox(app, on: canvas)
        // Below the paper's top edge even once the canvas has come down and above the Move bar: the
        // surround and the bar are dark, and a window that reached either would find "ink" at its edge.
        let window = CGRect(x: 0.45, y: 0.19, width: 0.41, height: 0.30)
        func top() throws -> CGPoint {
            try inkTopLeft(try settledProbe(canvas, window: window), in: window)
        }
        let start = try top()
        let offset = try canvasOffset(app)
        let host = canvas.frame

        let pan = CGVector(dx: 40, dy: 30)
        let a = logicalAppPoint(in: host, normalizedOffset: CGVector(dx: filled.x + 0.06, dy: filled.y + 0.09))
        let b = logicalAppPoint(in: host, normalizedOffset: CGVector(dx: filled.x + 0.16, dy: filled.y + 0.09))
        func moved(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + pan.dx, y: p.y + pan.dy) }
        try twoFingerGesture(from: (a, b), to: (moved(a), moved(b)), stagger: 0.02, duration: 0.6)
        attachScreenshot(XCUIScreen.main, "raster-piece-after-two-fingers-together")

        let after = try top()
        let panned = try canvasOffset(app)
        let canvasTravel = CGVector(dx: panned.dx - offset.dx, dy: panned.dy - offset.dy)
        XCTAssertGreaterThan(hypot(canvasTravel.dx, canvasTravel.dy), 20,
                             "two fingers put down together on the piece panned the canvas (\(readTransform(app)))")
        XCTAssertEqual(after.x - start.x, canvasTravel.dx / host.width, accuracy: 0.006,
                       "the piece moved across the glass only with the canvas: it is where it was on the paper")
        XCTAssertEqual(after.y - start.y, canvasTravel.dy / host.height, accuracy: 0.006, "…on both axes")
        XCTAssertTrue(app.buttons["moveBar.doneButton"].exists, "…and the piece is still up, unbaked")
    }
}
