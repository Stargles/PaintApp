import XCTest

/// **Playcheck's fill, cold, on its own** — the install gate's *"the fill landed where it was tapped"*, red three runs of
/// three on main (BUGS.md, Dec 8). The owner's scene (`launchOwnersScene`: 5000², five vector layers, six frames, the
/// iPad 9's budget), baked, on frame 4, a Flood fill tapped on the paper between layer 1's rows — what
/// `PlaycheckGateUITests` does at its fill phase, in red — asserting the fill is **drawn** where it was tapped, the
/// layers above it still drawn over it, and no new live pair minted for it (the active host draws it).
final class FillOnTheOwnersSceneUITests: PaintUITestCase {

    func testAFillTappedOnTheOwnersSceneIsDrawnWhereItWasTapped() throws {
        let (app, canvas) = launchOwnersScene(["-uiTestInkProbe", "-uiTestSeedSound"])
        waitForEveryFrameBaked(app)
        let paper = paperRect(in: canvas, canvasSize: OwnersScene.canvasSize)
        let forward = app.buttons["timeline.stepForwardButton"]
        for _ in 0..<OwnersScene.frames {
            guard let current = readFrameLabel(app)?.current, current < 4 else { break }
            forward.tap()
        }
        XCTAssertEqual(readFrameLabel(app)?.current, 4, "PREMISE: on frame 4, as playcheck's fill is")
        // Playcheck's erasers, each on its own frame's stroke of the active layer, ending on frame 4.
        for (mode, frame, x) in [("To Cross", 5, 0.3), ("Cut", 6, 0.45), ("Erase", 4, 0.6)] {
            while let current = readFrameLabel(app)?.current, current != frame {
                (current < frame ? forward : app.buttons["timeline.stepBackButton"]).tap()
            }
            selectVectorEraserMode(app, mode)
            setBrushSize(app, tool: "eraser", normalized: 0.35)
            closeEraserPanel(app)
            let row = OwnersScene.row(layer: 0, frame: frame - 1)
            dragOnCanvas(app, from: onHost(paper, x, row - 0.04), to: onHost(paper, x, row + 0.04))
            XCTAssertTrue(waitUntil(canvas, onHost(paper, x, row), { !self.isInk($0) }, timeout: 20),
                          "setup: the \(mode) eraser took the ink it crossed off frame \(frame)")
        }

        // A red fill, so the black ink of the layers above it can be told from it.
        setBrushColor(app, hex: "FF0000")
        XCTAssertTrue(openFillPanel(app), "setup: the fill panel")
        app.buttons["toolbar.fillButton"].tap()
        let fillPoint = onHost(paper, 0.5, OwnersScene.row(layer: 0, frame: 3) + OwnersScene.rowStep / 2)
        let above = onHost(paper, 0.8, OwnersScene.row(layer: 1, frame: 3))
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: fillPoint)), "PREMISE: paper where the fill is tapped")
        XCTAssertTrue(waitUntil(canvas, above, isInk), "PREMISE: layer 2's stroke on frame 4")
        let pairsBefore = Int(readField(app, "rebuilds:")) ?? -1
        canvas.coordinate(withNormalizedOffset: fillPoint).tap()
        // The bound is the Debug build's: a flood of the open paper at 5000² re-runs as its window grows, 22–25 s
        // in Debug on this simulator and 7–8 s in Release (BUGS.md, Dec 8). What is asserted is that it is drawn.
        let landed = waitUntil(canvas, fillPoint, isRed, timeout: 45)
        attachScreenshot(XCUIScreen.main, "fill-owners-scene")
        XCTAssertTrue(landed, "the fill is drawn where it was tapped (read "
                      + "\(String(describing: rgbaPixel(of: canvas, at: fillPoint)))) — "
                      + "notices=\(readField(app, "notices:")) r1lateBy=\(readField(app, "r1lateBy:"))")
        XCTAssertTrue(waitUntil(canvas, above, isInk), "the layers above the fill are still drawn over it")
        // A fill on the active layer draws its preview through the active host, so the pair the canvas holds is
        // still the picture: no new pair is minted beside the fill's own render.
        XCTAssertEqual(Int(readField(app, "rebuilds:")) ?? -1, pairsBefore,
                       "a fill on the active layer mints no live pair — rebuilds \(pairsBefore) -> \(readField(app, "rebuilds:"))")
    }
}
