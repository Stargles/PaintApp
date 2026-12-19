import XCTest

/// **A raster stroke's Undo and Redo are its tiles, driven the way the artist does it** (VIEWPORT_RENDER §2.4, V5;
/// TODO 6). From a new 5000² document: add a raster layer, draw two strokes far apart (different 256² tiles), then
/// Undo twice and Redo twice from the side toolbar. A raster undo step now keeps only the tiles a stroke replaced
/// and wrote, and Undo writes them back over a copy of the picture, so what is asserted is what is **drawn** at each
/// press: the undone stroke's ink is gone, the other stroke's ink is still there, and Redo brings back exactly the
/// stroke it names.
///
/// What the artist does next at each step: Layers → hold + → Raster Layer; draw; tap Undo; tap Redo.
final class RasterStrokeUndoUITests: PaintUITestCase {

    func testUndoAndRedoOfTwoRasterStrokesOnA5000CanvasShowEachStrokeComingAndGoing() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 5000, height: 5000)))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        addRasterLayer(app)

        let paper = visiblePaperRect(app, in: canvas, canvasSize: CGSize(width: 5000, height: 5000))
        // Two horizontal strokes, a quarter of the paper apart: different tiles at any zoom.
        let first = (from: onHost(paper, 0.25, 0.35), to: onHost(paper, 0.45, 0.35), mid: onHost(paper, 0.35, 0.35))
        let second = (from: onHost(paper, 0.55, 0.65), to: onHost(paper, 0.75, 0.65), mid: onHost(paper, 0.65, 0.65))
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: first.mid)) && isWhitish(rgbaPixel(of: canvas, at: second.mid)),
                      "PREMISE: both places start on blank paper")

        drawLine(on: canvas, from: first.from, to: first.to)
        XCTAssertTrue(waitUntil(canvas, first.mid, isMarked), "the first stroke lands: \(probe(canvas, at: first.mid))")
        drawLine(on: canvas, from: second.from, to: second.to)
        XCTAssertTrue(waitUntil(canvas, second.mid, isMarked), "the second stroke lands: \(probe(canvas, at: second.mid))")
        app.buttons["toolbar.layersButton"].tap()
        XCTAssertEqual(readLayerStrokeCount(app, layerIndex: 1), 2, "PREMISE: both strokes are on the raster layer")
        app.buttons["toolbar.layersButton"].tap()

        let undo = app.buttons["sideToolbar.undoButton"], redo = app.buttons["sideToolbar.redoButton"]
        undo.tap()
        XCTAssertTrue(waitUntil(canvas, second.mid, isWhitish), "Undo takes the second stroke off: \(probe(canvas, at: second.mid))")
        XCTAssertTrue(isMarked(rgbaPixel(of: canvas, at: first.mid)), "…and leaves the first: \(probe(canvas, at: first.mid))")
        undo.tap()
        XCTAssertTrue(waitUntil(canvas, first.mid, isWhitish), "Undo again takes the first off: \(probe(canvas, at: first.mid))")
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: second.mid)), "…and the second stays off")
        let blank = XCUIScreen.main.screenshot()
        let shot = XCTAttachment(screenshot: blank); shot.name = "raster-undo-both"; shot.lifetime = .keepAlways; add(shot)

        redo.tap()
        XCTAssertTrue(waitUntil(canvas, first.mid, isMarked), "Redo brings the first stroke back: \(probe(canvas, at: first.mid))")
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: second.mid)), "…and only the first")
        redo.tap()
        XCTAssertTrue(waitUntil(canvas, second.mid, isMarked), "Redo again brings the second back: \(probe(canvas, at: second.mid))")
        XCTAssertTrue(isMarked(rgbaPixel(of: canvas, at: first.mid)), "…with the first still there")
        let shotBack = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shotBack.name = "raster-redo-both"
        shotBack.lifetime = .keepAlways; add(shotBack)
    }

    /// Five Undo steps are kept in memory. Drawing a sixth sends the first to disk. When the disk
    /// cannot take it, the next stroke must leave the paper as it was and say why. Undo stays available.
    func testWhenAnUndoTileCannotSpillTheNextStrokeIsRefusedOutLoud() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestNoSpillSpace")
        let size = CGSize(width: 2048, height: 2048)
        XCTAssertTrue(launchIntoEditor(app, size: size))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        addRasterLayer(app)
        let paper = visiblePaperRect(app, in: canvas, canvasSize: size)
        func point(_ row: Int, _ x: Double = 0.45) -> CGVector {
            onHost(paper, x, 0.20 + 0.10 * Double(row))
        }
        for row in 0..<6 {
            drawLine(on: canvas, from: point(row, 0.30), to: point(row, 0.60))
            XCTAssertTrue(waitUntil(canvas, point(row), isMarked), "precondition: stroke \(row + 1) landed")
        }
        app.buttons["toolbar.layersButton"].tap()
        XCTAssertEqual(readLayerStrokeCount(app, layerIndex: 1), 6)
        app.buttons["toolbar.layersButton"].tap()
        drawLine(on: canvas, from: point(6, 0.30), to: point(6, 0.60))
        let banner = app.staticTexts["canvasNotice"]
        if banner.waitForExistence(timeout: 3) {
            XCTAssertEqual(banner.value as? String, "rasterStorageFull")
        } else {
            XCTFail("the stroke refusal should explain how to continue")
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "raster-storage-refusal"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: point(6))), "the refused stroke left the paper blank")
        XCTAssertTrue(isMarked(rgbaPixel(of: canvas, at: point(0))), "the oldest ink survived")
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(waitUntil(canvas, point(5), isWhitish), "Undo still takes the last accepted stroke")
        XCTAssertTrue(isMarked(rgbaPixel(of: canvas, at: point(4))), "Undo leaves the previous stroke intact")
    }

    /// Clearly darker than the paper: the default brush's stroke reads mid-grey (r 110, MEASURED Dec 9), above
    /// `isInk`'s bound, and a removed stroke reads `isWhitish`.
    private func isMarked(_ pixel: RGBA?) -> Bool {
        guard let pixel else { return false }
        return pixel.r < 180 && pixel.g < 180 && pixel.b < 180
    }
}
