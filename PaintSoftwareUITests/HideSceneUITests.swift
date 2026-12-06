import XCTest

/// **TODO 190, cold start: hiding a layer on the owner's Test1 shows the right picture at once, in order.**
/// The owner, Dec 5, on the installed TODO 18 build: *"hiding a layer … took a few seconds to render and
/// then it displayed the current layer on top for a second and then rendered properly … Clicking the hide
/// button is a user action that changes something on the canvas so it should be classified into high
/// priority."* His recording: the eye of an HSV Shift layer above the active one, in a folder under two
/// layers of ~7k strokes; the old picture stayed 8.5 s, then the active layer drew over the layers above
/// it (TODO 20), then the bake.
///
/// The scene is `UITestSeeds.seedHideSceneIfRequested` (`Scene` mirrors its layout). The test taps the
/// graded layer's eye the way he did and watches the screen until the band under the grade is red again
/// (the edit is on screen) and asserts, on every screenshot from the tap on, that the band under the
/// top layer's blue post is never red (the active layer never drawn over the layers above it).
final class HideSceneUITests: PaintUITestCase {

    /// `UITestSeeds.HideScene`, which this target does not compile.
    private enum Scene {
        static let canvasSize = CGSize(width: 5000, height: 5000)
        static let frames = 3
        static let gradedLayer = 1
        static let bandY = 0.5
        static let gradeX = 0.19
        static let postX = 0.38
    }

    private func isRedBand(_ pixel: ScreenshotPixels.RGBA?) -> Bool {
        guard let pixel else { return false }
        return pixel.r > 150 && pixel.g < 90 && pixel.b < 90
    }

    private func isBluePost(_ pixel: ScreenshotPixels.RGBA?) -> Bool {
        guard let pixel else { return false }
        return pixel.b > 150 && pixel.r < 90 && pixel.g < 90
    }

    /// The two probes of one whole-screen screenshot: under the grade, and under the post.
    private func probe(_ canvas: XCUIElement, paper: CGRect) -> (grade: ScreenshotPixels.RGBA?, post: ScreenshotPixels.RGBA?) {
        guard let pixels = ScreenshotPixels(XCUIScreen.main.screenshot().image) else { return (nil, nil) }
        let frame = canvas.frame
        func screen(_ x: Double) -> CGPoint {
            let at = onHost(paper, x, Scene.bandY)
            return CGPoint(x: frame.minX + at.dx * frame.width, y: frame.minY + at.dy * frame.height)
        }
        return (pixels.pixel(at: screen(Scene.gradeX)), pixels.pixel(at: screen(Scene.postX)))
    }

    func testHidingAGradedLayerShowsTheRightPictureAtOnceAndInOrder() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedHideScene",
                                "-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes),
                                "-uiTestContentsCensus"]
        XCTAssertTrue(launchIntoEditor(app, size: Scene.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 5000×5000 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        waitForEveryFrameBaked(app)
        let paper = paperRect(in: canvas, canvasSize: Scene.canvasSize)

        openLayerPanel(app)
        let eye = app.buttons["layerPanel.row.\(Scene.gradedLayer).visibility"]
        XCTAssertTrue(eye.waitForExistence(timeout: 5), "setup: the graded layer's eye in the layer panel")
        // The panel's opening is a layout pass; the scene must be at rest, baked and graded, before the tap.
        let before = probe(canvas, paper: paper)
        XCTAssertTrue(isBluePost(before.post), "PREMISE: the post is drawn over the band: \(String(describing: before.post))")
        XCTAssertFalse(isRedBand(before.grade), "PREMISE: the band under the grade is graded: \(String(describing: before.grade))")
        attachScreenshot(XCUIScreen.main, "hide-before")

        eye.tap()
        let tapped = Date()
        var shown: TimeInterval?
        var outOfOrder: [String] = []
        var samples: [String] = []
        // Watched past the moment the edit shows, for as long as the bake may take to replace the pair,
        // so a wrong order drawn on the way (the pair) or after it (the bake) is caught.
        while Date().timeIntervalSince(tapped) < 20 {
            let reading = probe(canvas, paper: paper)
            let seconds = Date().timeIntervalSince(tapped)
            let state = sandwichState(app)
            samples.append(String(format: "%.2f:%@:%@%@", seconds, state,
                                  isRedBand(reading.grade) ? "R" : "g", isBluePost(reading.post) ? "B" : (isRedBand(reading.post) ? "R" : "?")))
            if isRedBand(reading.post) {
                outOfOrder.append(String(format: "%.2f s %@", seconds, state))
                attachScreenshot(XCUIScreen.main, String(format: "hide-out-of-order-%.2f", seconds))
            }
            if shown == nil, isRedBand(reading.grade), isBluePost(reading.post) {
                shown = seconds
                attachScreenshot(XCUIScreen.main, "hide-shown")
            }
            if shown != nil, state == "rest", bakeBarValue(app) == "" { break }
        }
        print("HIDESCENE shown \(shown.map { String(format: "%.2f", $0) } ?? "never") s; bar \"\(bakeBarValue(app))\"; "
              + "samples \(samples.joined(separator: " ")); budget \(readField(app, "budget:")) refusedBy \(readField(app, "refusedBy:"))")
        XCTAssertEqual(outOfOrder, [], "the active layer was drawn over the layers above it")
        XCTAssertNotNil(shown, "the hidden grade never left the screen within 20 s: \(samples)")
    }
}
