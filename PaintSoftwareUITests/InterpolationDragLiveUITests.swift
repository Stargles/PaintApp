import XCTest

/// **An in-between dragged with no SwiftUI pass a tick, drawn under the finger off the main thread** —
/// TODO (179): the Timing slider. Each tick used to write the document — a pass
/// over the editor, a new bake key, and the in-between re-evaluated on the main thread and handed to
/// Core Animation as a fresh canvas-sized image. Now the drag holds the recipe
/// (`HeldInterpolation`), the in-between's host draws it into a surface off the main thread, and the
/// lift writes it once.
///
/// The document is seeded (`-uiTestSeedGuidedIntervals`: two generated intervals of an L moving right,
/// the playhead on the second in-between, interpolate mode on — five cels and two Generates); the drags are the artist's. What
/// the artist sees under the finger is read from another thread while the finger holds still
/// (`samplesDuring`), and what the drag cost off `canvas.host` after it: `passes:` and
/// `heldInbetweens:`, the in-between pictures that landed.
final class InterpolationDragLiveUITests: PaintUITestCase {

    private func count(_ app: XCUIApplication, _ field: String) throws -> Int {
        try XCTUnwrap(Int(readField(app, field)), "the canvas publishes `\(field)`")
    }

    /// How many of `pixels` are painted — anything but the white paper: the L's arms are black and red.
    private func inked(_ pixels: [RGBA?]) -> Int { pixels.filter { painted($0) }.count }

    private func painted(_ pixel: RGBA?) -> Bool { pixel != nil && !isWhitish(pixel) }

    /// Hide neighbouring drawings so only the in-between can colour the probes.
    private func seededEditor() throws -> (XCUIApplication, XCUIElement, CGRect) {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedGuidedIntervals"]
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let slider = app.sliders["interpolate.tSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 10), "PREMISE: the interpolate bar is up on an in-between")
        app.buttons["timeline.onionSkinToggle"].tap()
        return (app, canvas, paperRect(in: canvas))
    }

    /// Sweep the bending arm back to halfway, where a bad match folds two fingers into one.
    /// Count dark runs across the hand well past the wrist, clear of the edges of the arm.
    func testTimingKeepsThreeFingersVisibleHalfwayThroughTheTurn() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedInbetween", "arm"]
        let size = CGSize(width: 1024, height: 1024)
        XCTAssertTrue(launchIntoEditor(app, size: size, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        let slider = app.sliders["interpolate.tSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 15))
        let onion = app.buttons["timeline.onionSkinToggle"]
        if onion.value as? String == "on" { onion.tap() }
        slider.adjust(toNormalizedSliderPosition: 0)
        try scrubToTheMiddle(app)
        let paper = paperRect(in: canvas, canvasSize: size)
        let middle = InbetweenBenchScenes.arm(bend: InbetweenBenchScenes.armBend / 2, canvas: size)[3]
        let centre = Inbetween.lerp(middle[0], middle[1], 0.7)
        let across = Inbetween.normal(Inbetween.unit(middle[1] - middle[0]))
        let fingers = try settled {
            let pixel = try pixelProbe(canvas)
            var count = 0, lastInk = -100
            for offset in -60...60 {
                let p = centre + across * CGFloat(offset)
                let at = onHost(paper, p.x / size.width, p.y / size.height)
                if isInk(pixel(at.dx, at.dy)) {
                    // Ignore a speck of paper from antialiasing or the texture seam.
                    if offset - lastInk > 4 { count += 1 }
                    lastInk = offset
                }
            }
            return count
        }
        shootInterpolation("arm-halfway")
        // The two soft ends can just touch and still leave a bright notch.
        // Compare the thinnest column of the inside edge with its usual width.
        let pixel = try pixelProbe(canvas)
        let widths = (540...850).map { column in
            (290...410).count { row in
                let p = onHost(paper, CGFloat(column) / (2 * size.width), CGFloat(row) / (2 * size.height))
                return isInk(pixel(p.dx, p.dy))
            }
        }.sorted()
        XCTAssertGreaterThan(widths[0], widths[widths.count / 2] * 2 / 3,
                             "The inside edge narrows from \(widths[widths.count / 2]) to \(widths[0])")
        XCTAssertEqual(fingers, 3, "Three distinct fingers should be visible during the turn")
    }

    func testSelectionFillAndClearKeepTheLinkedPictureAndTellTheArtistToChooseAHandDrawnFrame() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedGuidedIntervals"]
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        XCTAssertEqual(app.windows.firstMatch.frame.size, CGSize(width: 1080, height: 810))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders["interpolate.tSlider"].waitForExistence(timeout: 10), "a linked generated in-between is open")
        app.buttons["timeline.onionSkinToggle"].tap()
        app.buttons["toolbar.selectButton"].tap()
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5))
        rectangle.tap()
        let paper = paperRect(in: canvas)
        canvas.coordinate(withNormalizedOffset: onHost(paper, 0.1, 0.12)).press(forDuration: 0.1,
            thenDragTo: canvas.coordinate(withNormalizedOffset: onHost(paper, 0.96, 0.72)))
        let patch = paperPatch(canvas, paper, x: 0.22...0.93, y: 0.24...0.64)
        func picture() -> [[UInt8]] {
            readScreenNow(patch).map { $0.map { [$0.r, $0.g, $0.b, $0.a] } ?? [] }
        }
        let before = picture()
        XCTAssertTrue(before.allSatisfy { $0.count == 4 }, "every picture probe is on screen")
        XCTAssertGreaterThan(inked(readScreenNow(patch)), 0, "the loop contains the generated drawing")
        for action in ["fill", "clear"] {
            app.buttons["selectPanel.\(action)Button"].tap()
            let notice = app.staticTexts["canvasNotice"]
            XCTAssertTrue(notice.waitForExistence(timeout: 5), "the refused action explains what to do")
            XCTAssertEqual(notice.label, "This frame is a linked in-between — choose a hand-drawn frame to change the selected drawing.")
            XCTAssertEqual(picture(), before, "\(action) leaves the actual generated picture exact")
            XCTAssertTrue(app.buttons["selectPanel.deselectButton"].isEnabled, "the same selection remains available")
            attachScreenshot(XCUIScreen.main, "linked-selection-\(action)-refused-owner-landscape")
        }
        // Select has the dock while it is open (TODO 191); closing it gives the dock back to the interpolate bar.
        app.buttons["toolbar.selectButton"].tap()
        XCTAssertTrue(app.sliders["interpolate.tSlider"].waitForExistence(timeout: 5), "the generated link still exposes its Timing control")
        attachScreenshot(XCUIScreen.main, "linked-selection-link-preserved-owner-landscape")
    }

    /// **The Timing slider, dragged to its end and held: the in-between is drawn at the held `t` under the
    /// finger, with no pass a tick, and the lift is one step.** At `t` 1 the second interval's L stands on
    /// its last keyframe, whose red arm is at 0.9 of the paper — blank while `t` is 0.5. What the artist
    /// does next: let go, scrub, or draw on the in-between.
    func testDraggingTheTimingSliderDrawsTheInBetweenUnderTheFingerWithNoPassATick() throws {
        let (app, canvas, paper) = try seededEditor()
        let arm = paperPatch(canvas, paper, x: 0.89...0.91, y: 0.32...0.42)   // above the bar: its card tops out at host row ~0.45 in landscape
        XCTAssertEqual(inked(readScreenNow(arm)), 0, "PREMISE: at t 0.5 the in-between's red arm is not at 0.9")
        attachScreenshot(app, "timing-1-before")

        let slider = app.sliders["interpolate.tSlider"]
        let picturesBefore = try count(app, "heldInbetweens:")
        let passesBefore = try count(app, "passes:")
        let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = slider.coordinate(withNormalizedOffset: CGVector(dx: 1.05, dy: 0.5))
        let held = samplesDuring(arm, "timing drag") {
            thumb.press(forDuration: 0.3, thenDragTo: end, withVelocity: XCUIGestureVelocity(80),
                        thenHoldForDuration: 3.0)
        }
        attachScreenshot(app, "timing-2-after-the-lift")
        XCTAssertTrue(held.contains { inked($0.pixels) > arm.count / 3 },
                      "while the finger held the slider the in-between never reached t 1 — "
                      + "\(held.map { inked($0.pixels) }) of \(arm.count) inked")
        let pictures = try count(app, "heldInbetweens:") - picturesBefore
        XCTAssertGreaterThan(pictures, 1, "the in-between was drawn \(pictures) times across the drag")
        let passes = try count(app, "passes:") - passesBefore
        XCTAssertLessThanOrEqual(passes, 3, "\(passes) SwiftUI passes reached the canvas across the drag and its lift — "
                                 + "a tick that writes the document is one pass each")
        XCTAssertGreaterThan(inked(readScreenNow(arm)), arm.count / 3, "the lift left the in-between at t 1")

        app.buttons["sideToolbar.undoButton"].tap()
        let back = NSPredicate { _, _ in self.inked(self.readScreenNow(arm)) == 0 }
        wait(for: [XCTNSPredicateExpectation(predicate: back, object: nil)], timeout: 10)
        attachScreenshot(app, "timing-3-undone")
    }
}
