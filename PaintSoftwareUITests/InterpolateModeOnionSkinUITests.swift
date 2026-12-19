import XCTest
import UIKit

/// Dec 9: Interpolate keeps the timeline's ordinary onion skin throughout key drawing selection.
final class InterpolateModeOnionSkinUITests: PaintUITestCase {

    func testPickingTwoKeyDrawingsKeepsTheNeighbourOnTheCanvas() {
        let size = CGSize(width: 1024, height: 1024)
        let (app, canvas) = launchOwnersScene(size: size)
        app.buttons["timeline.stepForwardButton"].tap()
        app.buttons["timeline.stepForwardButton"].tap()
        enterInterpolateModeAndRetoggleTheOnionSkin(app)
        checkOnionAfterPickingKeyDrawings(app, canvas, paper: paperRect(in: canvas, canvasSize: size))
    }

    func testTheOnionSkinDrawsTheNeighbouringDrawingInInterpolateModeBeforeAnyReferenceIsPicked() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 2048, height: 2048),
                                       orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a new 2048² document at the owner's landscape window")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "setup: canvas.host exists")

        // Drawing A on frame 0 — what the ghost shows.
        drawLine(on: canvas, from: CGVector(dx: 0.30, dy: 0.50), to: CGVector(dx: 0.70, dy: 0.50))
        let probe = CGVector(dx: 0.50, dy: 0.50)
        XCTAssertNotNil(waitForPixel(canvas, at: probe, matches: { !self.isWhitish($0) }),
                        "setup: drawing A crosses the probe")

        // A blank drawing B after it; Add Drawing moves the playhead onto it.
        performDrag(app, identifier: "timeline.cel.0.0.rightHandle", totalDelta: -260)
        let shrunk = try XCTUnwrap(readCel(app, layerIndex: 0, celIndex: 0), "setup: the block reads after the shrink")
        XCTAssertLessThan(shrunk.length, 12, "setup: the drag leaves a gap to add a drawing into")
        let gapSlot = app.otherElements["timeline.cel.0.0"].coordinate(withNormalizedOffset:
            CGVector(dx: (Double(shrunk.length) + 2.0) / Double(shrunk.length), dy: 0.5))
        gapSlot.tap()
        gapSlot.tap()
        let addDrawing = app.buttons["Add Drawing"]
        XCTAssertTrue(addDrawing.waitForExistence(timeout: 5), "setup: a second tap on the empty slot opens its menu")
        addDrawing.tap()

        let toggle = app.buttons["timeline.onionSkinToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "setup: the timeline's onion-skin toggle")
        XCTAssertEqual(toggle.value as? String, "on", "setup: the onion skin ships on")
        XCTAssertNotNil(waitForPixel(canvas, at: probe, matches: { !self.isWhitish($0) }),
                        "PREMISE: outside interpolate mode the ghost of drawing A is on the blank drawing B "
                        + "(it reads \(self.probe(canvas, at: probe)))")

        // Interpolate mode, no key drawing picked — where he had been "playing around" — and the onion skin
        // turned off and on again, as on frame 1 of his recording.
        print("ONION-DIAG landscape toggle=\(toggle.frame) interpolate=\(app.buttons["timeline.interpolateButton"].frame) "
              + "window=\(app.windows.firstMatch.frame)")
        enterInterpolateModeAndRetoggleTheOnionSkin(app)
        print("ONION-DIAG in interpolate mode toggle=\(toggle.frame)")
        let shown = waitForPixel(canvas, at: probe, matches: { !self.isWhitish($0) })
        attachScreenshot(XCUIScreen.main, "onion-in-interpolate-mode-no-references")
        XCTAssertNotNil(shown, "In interpolate mode with no key drawing picked, the onion skin still draws the "
                        + "neighbouring drawing's ghost (it reads \(self.probe(canvas, at: probe)))")

        // Out of the mode, the same ghost.
        leaveInterpolateMode(app)
        XCTAssertNotNil(waitForPixel(canvas, at: probe, matches: { !self.isWhitish($0) }),
                        "out of interpolate mode the ghost of drawing A is still drawn")
    }
}
