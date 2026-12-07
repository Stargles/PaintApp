import XCTest

/// **Cold-start reachability for the 3D layer (FIGURE_3D.md §10 A1).** From a new document: Add → 3D Figure
/// puts a standing figure on the canvas — read off the pixels, not the layer list — one Undo takes it away and
/// Redo brings it back, and it is still drawn after the app is killed and the document reopened (the scene is
/// in the manifest; the picture is redrawn on open, §13 Q13).
///
/// What the artist does next, at every step: tap Add (the top bar's +), tap **3D Figure**; a light-grey
/// figure stands in the middle of the paper on a layer of its own named "3D 1". A brush there shows the
/// notice to add a layer above to trace (`Scene3DLayerLogicTests`); posing it is A2's.
///
/// The screenshots it attaches are the owner's look check (§13 Q1/Q2: Clip Studio's smooth light-grey
/// drawing figure, Shaded). Pull them with `xcrun xcresulttool export attachments`.
final class Scene3DLayerUITests: PaintUITestCase {

    func testA3DFigureIsAddedDrawnUndoneAndReopened() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetGallery"]
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "Gallery → New Canvas → Create must land in the editor")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "PREMISE: the canvas is up")
        // The paper is read off the screen, not computed: in landscape the timeline covers part of the
        // host, and a sample on its chrome would read as grey. Only points that are white paper now count.
        let paper = paperPoints(canvas)
        XCTAssertGreaterThan(paper.count, Self.samples * Self.samples / 8, "PREMISE: the paper is on screen")
        XCTAssertEqual(figurePixels(canvas, paper), 0, "PREMISE: a new document's paper holds no figure")

        app.buttons["toolbar.addButton"].tap()
        let row = app.buttons["add.figure3DRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "3D Figure is a row of the Add menu")
        XCTAssertTrue(row.isEnabled, "…available on a fresh document")
        row.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "choosing it closes the Add menu")

        let drawn = waitForFigure(canvas, paper)
        XCTAssertGreaterThan(drawn, Self.figureFloor,
                             "the figure is drawn on the paper (figure-grey samples: \(drawn))")
        XCTAssertLessThan(drawn, paper.count / 2,
                          "…as a figure standing on the paper, not a grey sheet over it")
        attachScreenshot(XCUIScreen.main, "A1-3D-figure-shaded-1080x810")

        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(waitForFigure(canvas, paper, gone: true) == 0, "one Undo removes the 3D layer and its figure")
        app.buttons["sideToolbar.redoButton"].tap()
        XCTAssertGreaterThan(waitForFigure(canvas, paper), Self.figureFloor, "Redo brings it back")

        _ = saveEditorAndReturnToGallery(app)
        sleep(2)
        app.terminate()
        app.launchArguments = []
        app.launch()
        let tile = app.staticTexts.matching(NSPredicate(format: "label == %@", "Untitled")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 15), "the saved document is in the gallery after a relaunch")
        tile.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "tapping the tile reopens it")
        let reopened = waitForFigure(canvas, paper, timeout: 20)
        XCTAssertGreaterThan(reopened, Self.figureFloor,
                             "the figure is drawn again after a kill and a reopen (samples: \(reopened))")
        attachScreenshot(XCUIScreen.main, "A1-3D-figure-reopened-1080x810")
    }

    // MARK: - Reading the figure off the screen

    private static let samples = 60
    /// A standing figure covers a few percent of the paper; well above stray anti-aliasing.
    private static let figureFloor = 25

    /// The points of a 60 × 60 grid over the canvas host that read as white paper.
    private func paperPoints(_ canvas: XCUIElement) -> [CGPoint] {
        guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return [] }
        return grid().filter { point in
            let p = pixels.pixel(normalizedX: point.x, normalizedY: point.y)
            return min(p.r, p.g, p.b) > 246
        }
    }

    private func grid() -> [CGPoint] {
        (0..<Self.samples).flatMap { yi in (0..<Self.samples).map { xi in
            CGPoint(x: (Double(xi) + 0.5) / Double(Self.samples), y: (Double(yi) + 0.5) / Double(Self.samples))
        } }
    }

    /// How many of the paper's points now read as the figure's grey: neutral, darker than paper, lighter
    /// than ink. The Shaded body is very light, so "darker than paper" is a few levels.
    private func figurePixels(_ canvas: XCUIElement, _ paper: [CGPoint]) -> Int {
        guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return -1 }
        return paper.filter { point in
            let p = pixels.pixel(normalizedX: point.x, normalizedY: point.y)
            let (r, g, b) = (Int(p.r), Int(p.g), Int(p.b))
            let high = max(r, g, b), low = min(r, g, b)
            return high - low < 24 && high < 246 && high > 50
        }.count
    }

    /// Waits for the figure to come (or, with `gone`, to go): a render lands off main a moment after the
    /// model changes. Returns the last count read.
    private func waitForFigure(_ canvas: XCUIElement, _ paper: [CGPoint], gone: Bool = false,
                               timeout: TimeInterval = 15) -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        var count = figurePixels(canvas, paper)
        while Date() < deadline {
            if gone ? count == 0 : count > Self.figureFloor { return count }
            Thread.sleep(forTimeInterval: 0.5)
            count = figurePixels(canvas, paper)
        }
        return count
    }
}
