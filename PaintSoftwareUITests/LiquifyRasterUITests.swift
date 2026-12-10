import XCTest
import CoreGraphics

final class LiquifyRasterUITests: PaintUITestCase {
    private func dark(_ pixel: RGBA?) -> Bool {
        guard let pixel else { return false }
        return pixel.r < 210 || pixel.g < 210 || pixel.b < 210
    }
    private func red(_ pixel: RGBA?) -> Bool {
        guard let pixel else { return false }
        return Int(pixel.r) > Int(pixel.g) + 45 && Int(pixel.r) > Int(pixel.b) + 45
    }
    private func restoreEventually(_ points: [CGPoint], _ expected: [Bool]) {
        let restored = NSPredicate { _, _ in self.readScreenNow(points).map(self.dark) == expected }
        wait(for: [XCTNSPredicateExpectation(predicate: restored, object: nil)], timeout: 20)
    }

    func testColdRasterPaintMovesUnderFingerOneUndoAndColdReopenPreserveThePicture() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 256, height: 256)))
        let window = rotateDevice(app, to: .landscapeLeft)
        XCTAssertGreaterThan(window.width, window.height, "the owner-size evidence must settle in landscape")
        addRasterLayer(app)
        let canvas = app.otherElements["canvas.host"], paper = paperRect(in: canvas)
        assertAboveTheDock(app, canvas, dy: Double(onHost(paper, 0, 0.47).dy),
                           "the complete raster stroke and measurement patch")
        drawLine(on: canvas, from: onHost(paper, 0.2, 0.30), to: onHost(paper, 0.8, 0.30))
        commitPendingShape(on: app)
        let points = paperPatch(canvas, paper, x: 0.3...0.7, y: 0.25...0.47)
        let before = readScreenNow(points).map(dark)
        XCTAssertGreaterThan(before.filter { $0 }.count, 10, "PREMISE: ordinary raster pixels were drawn")
        attachScreenshot(XCUIScreen.main, "liquify-raster-before")
        app.buttons["toolbar.liquifyButton"].tap()
        assertAboveTheDock(app, canvas, dy: Double(onHost(paper, 0, 0.47).dy),
                           "the held raster Push and measurement patch")
        // The nib ring (LIQUIFY.md §7, §9.4): a circle the dab's size at the finger's full pressure, around the finger.
        let liftAt = onHost(paper, 0.5, 0.46)
        let lift = canvas.coordinate(withNormalizedOffset: liftAt)
        // The ring's centre in the app's own (landscape) points, as the patch is: `XCUICoordinate.screenPoint` is in
        // the device's portrait frame, so probes around it read another part of a landscape screenshot.
        let finger = CGPoint(x: canvas.frame.minX + canvas.frame.width * liftAt.dx,
                             y: canvas.frame.minY + canvas.frame.height * liftAt.dy)
        let screenPerPoint = Double(canvas.frame.width * paper.width) / 256
        let dab = 2 * Double(StrokeGeometry.stampRadius(forPressure: 1, brush: BrushLibrary.roundSoft,
                                                        size: ToolProfiles().liquify.size))
        let ring = (0..<96).flatMap { step -> [CGPoint] in
            let angle = Double(step) * .pi / 48
            return [-0.5, 0, 0.5].map { inset in
                let r = dab * screenPerPoint / 2 + inset
                return CGPoint(x: finger.x + r * cos(angle), y: finger.y + r * sin(angle))
            }
        }
        func ringBlue(_ pixels: ArraySlice<RGBA?>) -> Int {
            pixels.compactMap { $0 }.filter { Int($0.b) > Int($0.r) + 80 && Int($0.b) > Int($0.g) + 30 }.count
        }
        let held = samplesDuring(points + ring, "raster Liquify") {
            canvas.coordinate(withNormalizedOffset: onHost(paper, 0.5, 0.30))
                .press(forDuration: 0.05, thenDragTo: lift,
                       withVelocity: XCUIGestureVelocity(100), thenHoldForDuration: 3)
        }
        XCTAssertTrue(held.contains { zip($0.pixels.prefix(points.count).map(self.dark), before).filter { $0 != $1 }.count > 10 }, "the drawn raster line must move before lift")
        XCTAssertTrue(held.contains { ringBlue($0.pixels.dropFirst(points.count)) > 24 },
                      "the size circle is drawn around the held finger at the dab's size (\(dab) points)")
        let trace = try XCTUnwrap(gestureTrace(canvas), "the raster Liquify left a gesture trace")
        XCTAssertEqual(Double(trace.ringDiameter), dab * screenPerPoint, accuracy: 1.5,
                       "the ring's diameter on screen is the dab's")
        let moved = NSPredicate { _, _ in zip(self.readScreenNow(points).map(self.dark), before).filter { $0 != $1 }.count > 10 }
        wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 20)
        XCTAssertEqual(ringBlue(readScreenNow(ring)[...]), 0, "the size circle is gone once the finger lifts")
        let after = readScreenNow(points).map(dark)
        attachScreenshot(XCUIScreen.main, "liquify-raster-after")
        app.buttons["sideToolbar.undoButton"].tap()
        restoreEventually(points, before)
        attachScreenshot(XCUIScreen.main, "liquify-raster-one-undo")
        app.buttons["sideToolbar.redoButton"].tap()
        restoreEventually(points, after)
        let name = "Raster " + UUID().uuidString.prefix(8)
        let field = app.textFields["timeline.projectNameField"]
        field.tap(); field.typeText(name + "\n")
        app.buttons["toolbar.galleryButton"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", name)).firstMatch.waitForExistence(timeout: 15))
        app.terminate(); app.launchArguments = []; app.launch()
        let tile = app.staticTexts.matching(NSPredicate(format: "label == %@", name)).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 15)); tile.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        let reopenedWindow = rotateDevice(app, to: .landscapeLeft)
        XCTAssertGreaterThan(reopenedWindow.width, reopenedWindow.height, "the reopened evidence must remain landscape")
        assertAboveTheDock(app, canvas, dy: Double(onHost(paperRect(in: canvas), 0, 0.47).dy),
                           "the reopened raster measurement patch")
        let reopenedPoints = paperPatch(canvas, paperRect(in: canvas), x: 0.3...0.7, y: 0.25...0.47)
        restoreEventually(reopenedPoints, after)
        attachScreenshot(XCUIScreen.main, "liquify-raster-cold-reopen")
    }

    /// **A stroke drawn while the lift computes is drawn at once and lands after it** (owner, Dec 6), the artist's way:
    /// liquify a line, pick the brush and draw while the lift is still computing (held 6 s on its lane by a UI-test
    /// argument, as a large canvas would), see the stroke at once with no notice, see both land, then Undo takes the
    /// stroke and the next Undo the Liquify.
    func testAStrokeDrawnWhileTheLiftComputesLandsAfterItThenUndoesStrokeThenLiquify() throws {
        try drawWhileTheLiftComputes(eraser: false)
    }

    /// The same with the eraser across the liquified line: the removal shows at once against the Liquify's picture as
    /// it will land (the live picture is punched, not only the base), and stays when the lift lands under it.
    func testAnEraseWhileTheLiftComputesShowsOnTheLiquifiedLineAndLandsAfterIt() throws {
        try drawWhileTheLiftComputes(eraser: true)
    }

    /// The same two on a vector layer (owner, Dec 7: allowed as on raster). The brush stroke's geometry is written once
    /// the lift has landed; the eraser (Cut, a new document's mode) shows its removal over the live Liquify picture and
    /// cuts the geometry the lift left.
    func testAVectorStrokeDrawnWhileTheLiftComputesLandsAfterItThenUndoesStrokeThenLiquify() throws {
        try drawWhileTheLiftComputes(eraser: false, vector: true)
    }

    func testAVectorEraseWhileTheLiftComputesShowsOnTheLiquifiedLineAndLandsAfterIt() throws {
        try drawWhileTheLiftComputes(eraser: true, vector: true)
    }

    /// **A second Liquify while the first one's lift computes** (owner, Dec 7: allowed, never refused). On a vector layer,
    /// a second grab at the line's left end drawn while the first lift is held: no notice; once the first lands the
    /// second reads its result and lifts (held too); both land; Undo takes the second, the next Undo the first.
    func testASecondLiquifyWhileTheLiftComputesLandsAfterItThenUndoesItThenTheFirst() throws {
        let app = XCUIApplication()
        let hold: TimeInterval = 4
        app.launchArguments += ["-uiTestHoldLiquifyLift", String(Int(hold))]
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 256, height: 256)))
        let canvas = app.otherElements["canvas.host"], paper = paperRect(in: canvas)
        drawLine(on: canvas, from: onHost(paper, 0.2, 0.30), to: onHost(paper, 0.8, 0.30))
        commitPendingShape(on: app)
        // Where each grab pulls the line to: below its middle, above its left end. Empty before.
        let first = paperPatch(canvas, paper, x: 0.42...0.58, y: 0.36...0.47)
        let second = paperPatch(canvas, paper, x: 0.08...0.24, y: 0.12...0.24)
        XCTAssertEqual(readScreenNow(first + second).filter(dark).count, 0, "PREMISE: the line is drawn at 0.30 only")
        app.buttons["toolbar.liquifyButton"].tap()
        canvas.coordinate(withNormalizedOffset: onHost(paper, 0.5, 0.30))
            .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: onHost(paper, 0.5, 0.46)))
        let lifted = Date()
        canvas.coordinate(withNormalizedOffset: onHost(paper, 0.15, 0.30))
            .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: onHost(paper, 0.15, 0.14)))
        XCTAssertLessThan(Date().timeIntervalSince(lifted), hold, "PREMISE: the second was drawn while the lift was held")
        XCTAssertFalse(app.staticTexts["canvasNotice"].exists, "the second Liquify is not refused")
        attachScreenshot(XCUIScreen.main, "liquify-second-during-lift")
        func inked(_ points: [CGPoint]) -> Int { readScreenNow(points).filter(dark).count }
        let landed = NSPredicate { _, _ in inked(first) > 3 && inked(second) > 3 }
        wait(for: [XCTNSPredicateExpectation(predicate: landed, object: nil)], timeout: 2 * hold + 20)
        // The second's lift is held as long as the first's: wait it out before reading what landed.
        Thread.sleep(forTimeInterval: max(0, 2 * hold + 1 - Date().timeIntervalSince(lifted)))
        XCTAssertFalse(app.staticTexts["canvasNotice"].exists, "nothing was refused or lost")
        attachScreenshot(XCUIScreen.main, "liquify-second-landed")
        app.buttons["sideToolbar.undoButton"].tap()
        let secondUndone = NSPredicate { _, _ in inked(second) == 0 && inked(first) > 3 }
        wait(for: [XCTNSPredicateExpectation(predicate: secondUndone, object: nil)], timeout: 20)
        attachScreenshot(XCUIScreen.main, "liquify-second-one-undo")
        app.buttons["sideToolbar.undoButton"].tap()
        let firstUndone = NSPredicate { _, _ in inked(first + second) == 0 }
        wait(for: [XCTNSPredicateExpectation(predicate: firstUndone, object: nil)], timeout: 20)
    }

    private func drawWhileTheLiftComputes(eraser: Bool, vector: Bool = false) throws {
        let app = XCUIApplication()
        let hold: TimeInterval = 6
        app.launchArguments += ["-uiTestHoldLiquifyLift", String(Int(hold))]
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 256, height: 256)))
        if !vector { addRasterLayer(app) }
        let canvas = app.otherElements["canvas.host"], paper = paperRect(in: canvas)
        drawLine(on: canvas, from: onHost(paper, 0.2, 0.30), to: onHost(paper, 0.8, 0.30))
        commitPendingShape(on: app)
        let liquified = paperPatch(canvas, paper, x: 0.3...0.7, y: 0.25...0.47)
        // The brush draws beside the Liquify; the eraser across the line's two liquified arms.
        let stroke = eraser ? paperPatch(canvas, paper, x: 0.3...0.7, y: 0.37...0.39)
                            : paperPatch(canvas, paper, x: 0.06...0.14, y: 0.18...0.42)
        let before = readScreenNow(liquified).map(dark)
        XCTAssertGreaterThan(before.filter { $0 }.count, 10, "PREMISE: the line to liquify was drawn")
        app.buttons["toolbar.liquifyButton"].tap()
        canvas.coordinate(withNormalizedOffset: onHost(paper, 0.5, 0.30))
            .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: onHost(paper, 0.5, 0.46)))
        let lifted = Date()
        // The Liquify as shown, once two reads agree.
        var shownLiquify = readScreenNow(liquified + stroke).map(dark)
        for _ in 0..<6 {
            Thread.sleep(forTimeInterval: 0.2)
            let again = readScreenNow(liquified + stroke).map(dark)
            if again == shownLiquify { break }
            shownLiquify = again
        }
        let inkUnderStroke = shownLiquify.suffix(stroke.count).filter { $0 }.count
        if eraser { XCTAssertGreaterThan(inkUnderStroke, 2, "PREMISE: the liquified line crosses where the eraser goes") }
        else { XCTAssertEqual(inkUnderStroke, 0, "PREMISE: nothing where the stroke goes") }
        app.buttons[eraser ? "toolbar.eraserButton" : "toolbar.brushButton"].tap()
        if eraser {
            drawLine(on: canvas, from: onHost(paper, 0.25, 0.38), to: onHost(paper, 0.75, 0.38))
        } else {
            drawLine(on: canvas, from: onHost(paper, 0.1, 0.15), to: onHost(paper, 0.1, 0.45))
        }
        let drawn = readScreenNow(liquified + stroke).map(dark)
        let kind = (vector ? "vector-" : "") + (eraser ? "erase" : "stroke")
        attachScreenshot(XCUIScreen.main, "liquify-\(kind)-during-lift")
        XCTAssertLessThan(Date().timeIntervalSince(lifted), hold, "PREMISE: the stroke was drawn while the lift was held")
        XCTAssertFalse(app.staticTexts["canvasNotice"].exists, "the stroke is not refused")
        let strokeInk = drawn.suffix(stroke.count).filter { $0 }.count
        if eraser { XCTAssertLessThanOrEqual(strokeInk, 1, "the erase shows at once on the liquified line, before the lift lands") }
        else { XCTAssertGreaterThan(strokeInk, 5, "the stroke is drawn at once, before the lift lands") }
        XCTAssertGreaterThan(zip(drawn.prefix(liquified.count), before).filter { $0 != $1 }.count, 10,
                             "over the Liquify as it will land")
        // Both land: the held lift's seconds pass, then the stroke is written over it — the picture does not change.
        Thread.sleep(forTimeInterval: max(0, hold + 0.5 - Date().timeIntervalSince(lifted)))
        // Reads are compared as ink per probe row: a row on an anti-aliased edge's step reads that edge a pixel either
        // way from read to read (MEASURED: two identical screenshots, eight probes flipped on one row).
        let probes = liquified + stroke
        // Rows keyed by patch too: the stroke's patch and the Liquify's can share a row.
        let patchOf = Array(repeating: "liquify", count: liquified.count) + Array(repeating: "stroke", count: stroke.count)
        func inkPerRow(_ read: [Bool]) -> [String: Int] {
            Dictionary(grouping: zip(zip(patchOf, probes), read), by: { "\($0.0.0) y \($0.0.1.y)" })
                .mapValues { $0.filter { $0.1 }.count }
        }
        func rowsOff(_ read: [Bool], from reference: [Bool]) -> [String] {
            let want = inkPerRow(reference)
            return inkPerRow(read).filter { abs($0.value - (want[$0.key] ?? 0)) > 2 }
                .map { "\($0.key): \($0.value) dark, want \(want[$0.key] ?? 0)" }.sorted()
        }
        func settles(on reference: [Bool], within seconds: TimeInterval) -> [String] {
            var read = readScreenNow(probes).map(dark)
            let deadline = Date().addingTimeInterval(seconds)
            while !rowsOff(read, from: reference).isEmpty, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.5); read = readScreenNow(probes).map(dark)
            }
            return rowsOff(read, from: reference)
        }
        // On a vector layer the lift draws the Liquify's ink crisp where the live picture was a pixel warp (owner, Dec 5:
        // "Fine as is"), and an eraser behind a lift previews as Mode 1 where Cut leaves a capped end: one row of the
        // Liquify's patch may change at the landing (MEASURED: 4 and 13 probes on one row). The stroke's own patch may not.
        let off = settles(on: drawn, within: 10)
        if vector {
            XCTAssertEqual(off.filter { $0.hasPrefix("stroke") }, [], "both landed and the stroke's picture did not change")
            // Two rows, not one: a line has two edges, and where the screenshot's pixel grid falls on them (landscape:
            // 28 dark against 24, on the rows at both of a line's edges) each may step.
            XCTAssertLessThanOrEqual(off.count, 2, "at most the two edge rows of the Liquify redrawn crisp: \(off)")
        } else {
            XCTAssertEqual(off, [], "both landed and the picture did not change")
        }
        XCTAssertFalse(app.staticTexts["canvasNotice"].exists, "nothing was refused or lost")
        attachScreenshot(XCUIScreen.main, "liquify-\(kind)-landed")
        app.buttons["sideToolbar.undoButton"].tap()
        // Undo takes the stroke: the Liquify's picture is back as it was shown before the stroke.
        let undone = settles(on: shownLiquify, within: 20)
        if vector {
            XCTAssertEqual(undone.filter { $0.hasPrefix("stroke") }, [], "Undo takes the stroke")
            XCTAssertLessThanOrEqual(undone.count, 2, "leaving the Liquify as it was shown, but for the two edge rows drawn crisp: \(undone)")
        } else {
            XCTAssertEqual(undone, [], "Undo takes the stroke, leaving the Liquify as it was shown")
        }
        attachScreenshot(XCUIScreen.main, "liquify-\(kind)-one-undo")
        app.buttons["sideToolbar.undoButton"].tap()
        restoreEventually(liquified, before)
    }

    func testPosedBackingMatchesPixelOpsAndMovesThroughStreamDisplay() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestSeedLiquifyBacking")
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 256, height: 256)))
        let canvas = app.otherElements["canvas.host"]
        func probes() -> [CGPoint] {
            let paper = paperRect(in: canvas)
            return stride(from: 0.12, through: 0.7, by: 0.025).flatMap { paperRow(canvas, paper, x: 0.1...0.8, y: $0) }
        }
        let actualPoints = probes(), actual = readScreenNow(actualPoints).map(red)
        XCTAssertGreaterThan(actual.filter { $0 }.count, 50, "PREMISE: the mixed cel's painted red backing is visible")
        let initialRed = zip(actualPoints, actual).filter { $0.1 }.map { $0.0 }
        let initial = try XCTUnwrap(initialRed.isEmpty ? nil : initialRed, "visible backing must supply a finite restoration probe")
        let restorationProbe = CGVector(
            dx: (initial.map(\.x).reduce(0, +) / CGFloat(initial.count) - canvas.frame.minX) / canvas.frame.width,
            dy: (initial.map(\.y).reduce(0, +) / CGFloat(initial.count) - canvas.frame.minY) / canvas.frame.height)
        attachScreenshot(app, "liquify-mixed-posed-host")
        openLayerPanel(app)
        XCTAssertTrue(tapWhenHittable(app.buttons["layerPanel.row.0.visibility"]))
        XCTAssertTrue(tapWhenHittable(app.buttons["layerPanel.row.2.visibility"]))
        openLayerPanel(app)
        _ = try XCTUnwrap(waitForPixel(canvas, at: restorationProbe, timeout: 20) { self.red($0) },
            "the reference picture must be visible before comparing its pixels")
        let reference = readScreenNow(probes()).map(red)
        XCTAssertGreaterThan(reference.filter { $0 }.count, 50, "PREMISE: PixelOps reference is visible")
        let differences = zip(actual, reference).filter { $0 != $1 }.count
        XCTAssertLessThanOrEqual(differences, max(4, reference.filter { $0 }.count / 20), "displayed translation/rotation/scale must agree with the ordinary PixelOps picture")
        attachScreenshot(app, "liquify-mixed-pixelops-reference")
        openLayerPanel(app)
        XCTAssertTrue(tapWhenHittable(app.buttons["layerPanel.row.2.visibility"]))
        XCTAssertTrue(tapWhenHittable(app.buttons["layerPanel.row.0.visibility"]))
        openLayerPanel(app)
        _ = try XCTUnwrap(waitForPixel(canvas, at: restorationProbe, timeout: 20) { self.red($0) },
            "restored painted backing must be visible before choosing a gesture target")
        let points = probes(), before = readScreenNow(points).map(red)
        let painted = zip(points, before).filter { $0.1 }.map { $0.0 }
        let redPoints = try XCTUnwrap(painted.count > 50 ? painted : nil,
            "restored backing needs nonempty painted probes before synthesizing a gesture")
        let centre = CGPoint(x: redPoints.map(\.x).reduce(0, +) / CGFloat(redPoints.count),
                             y: redPoints.map(\.y).reduce(0, +) / CGFloat(redPoints.count))
        guard centre.x.isFinite, centre.y.isFinite else { return XCTFail("the painted gesture target must be finite") }
        let a = canvas.coordinate(withNormalizedOffset: CGVector(dx: (centre.x - canvas.frame.minX) / canvas.frame.width,
                                                                 dy: (centre.y - canvas.frame.minY) / canvas.frame.height))
        let b = canvas.coordinate(withNormalizedOffset: CGVector(dx: (centre.x - canvas.frame.minX) / canvas.frame.width + 0.08,
                                                                 dy: (centre.y - canvas.frame.minY) / canvas.frame.height))
        app.buttons["toolbar.liquifyButton"].tap()
        let held = samplesDuring(points, "posed backing in stream display") {
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: XCUIGestureVelocity(70), thenHoldForDuration: 3)
        }
        XCTAssertTrue(held.contains { zip($0.pixels.map(self.red), before).filter { $0 != $1 }.count > 10 }, "the held painted backing must move in shown coordinates while the stream display is active")
        attachScreenshot(app, "liquify-mixed-stream-held-and-landed")
        app.buttons["sideToolbar.undoButton"].tap()
        let undone = NSPredicate { _, _ in self.readScreenNow(points).map(self.red) == before }
        wait(for: [XCTNSPredicateExpectation(predicate: undone, object: nil)], timeout: 20)
        attachScreenshot(app, "liquify-mixed-stream-one-undo")
        rotateDevice(app, to: .landscapeLeft)
        openLayerPanel(app); closeLayerRail(app)
        attachScreenshot(app, "liquify-mixed-stream-one-undo-landscape")
    }

    func testTranslatedVectorEraserKeepsStationaryBackingOnHost() throws {
        try translatedEraserBacking(stream: false)
    }

    func testTranslatedVectorEraserKeepsStationaryBackingInStream() throws {
        try translatedEraserBacking(stream: true)
    }

    private func translatedEraserBacking(stream: Bool) throws {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestSeedEraserBacking")
        if stream { app.launchArguments.append("-uiTestSeedEraserStream") }
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 256, height: 256)))
        let canvas = app.otherElements["canvas.host"], paper = paperRect(in: canvas)
        selectVectorEraserMode(app, "Erase")
        let probe = onHost(paper, 0.5, 80.0 / 256)
        _ = try XCTUnwrap(waitForPixel(canvas, at: probe, timeout: 15) {
            $0.r < 80 && $0.g < 80 && $0.b < 80
        }, "PREMISE: the translated black stroke is visibly beneath the gesture")
        // The vector eraser never edits the red stored pixel tier. Keep the probes clear of black
        // ink, so the complete red pattern is an independent invariant during and after the cut.
        let points = paperPatch(canvas, paper, x: 0.20...0.78, y: 0.15...0.26)
        let before = readScreenNow(points).map(red)
        XCTAssertGreaterThan(before.filter { $0 }.count, 30, "PREMISE: nonuniform stationary backing is drawn")
        attachScreenshot(app, "eraser-\(stream ? "stream" : "host")-before")
        let inkPoint = CGPoint(x: canvas.frame.minX + probe.dx * canvas.frame.width,
                               y: canvas.frame.minY + probe.dy * canvas.frame.height)
        let held = samplesDuring(points + [inkPoint], "translated vector eraser \(stream ? "stream" : "host")") {
            canvas.coordinate(withNormalizedOffset: onHost(paper, 0.5, 0.20))
                .press(forDuration: 0.05,
                    thenDragTo: canvas.coordinate(withNormalizedOffset: onHost(paper, 0.5, 0.40)),
                    withVelocity: XCUIGestureVelocity(100), thenHoldForDuration: 4)
        }
        let differences = held.map { zip($0.pixels.dropLast().map(self.red), before).filter { $0 != $1 }.count }
        // Not zero on the stream display in landscape: the held frames show the stripes' edge pixels (a probe within a
        // pixel of a stripe's side) one pixel either way from the still frame — 5 of the patch's probes, the same 5 in
        // every held frame (MEASURED, 1080x810: the stream display resamples the 3.16x-scaled 256 pt canvas with another
        // phase than the host display's). A stripe that moved or went would flip dozens: the two stripes in the patch
        // are 50 pt wide and the patch is five rows of probes. Stationary means within the edge probes.
        let edgeProbes = 8
        XCTAssertTrue(differences.allSatisfy { $0 <= edgeProbes },
            "the cel-channel erase must keep every stationary backing stripe during the gesture: \(differences)")
        XCTAssertTrue(held.contains { self.isWhitish($0.pixels.last ?? nil) },
            "the held eraser gap must be drawn at the translated ink position")
        let restored = NSPredicate { _, _ in self.readScreenNow(points).map(self.red) == before }
        wait(for: [XCTNSPredicateExpectation(predicate: restored, object: nil)], timeout: 15)
        attachScreenshot(app, "eraser-\(stream ? "stream" : "host")-landed")
        _ = try XCTUnwrap(waitForPixel(canvas, at: probe, timeout: 15) { self.red($0) || self.isWhitish($0) },
            "the vector stroke actually lost ink at the translated gesture")
        if !stream {
            rotateDevice(app, to: .landscapeLeft)
            openLayerPanel(app); closeLayerRail(app)
            attachScreenshot(app, "eraser-host-landed-landscape")
        }
    }


    func testTranslatedAdditiveStrokeStaysUnderTheFingerInStream() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedEraserBacking", "-uiTestSeedEraserStream"]
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 256, height: 256)))
        let canvas = app.otherElements["canvas.host"], paper = paperRect(in: canvas)
        let probe = onHost(paper, 0.69, 0.46)
        let point = CGPoint(x: canvas.frame.minX + probe.dx * canvas.frame.width,
                            y: canvas.frame.minY + probe.dy * canvas.frame.height)
        func black(_ pixel: RGBA?) -> Bool {
            guard let pixel else { return false }
            return pixel.r < 80 && pixel.g < 80 && pixel.b < 80
        }
        XCTAssertFalse(black(readScreenNow([point]).first ?? nil), "PREMISE: no black ink occupies the new stroke target")
        let held = samplesDuring([point], "translated additive stream stroke") {
            canvas.coordinate(withNormalizedOffset: onHost(paper, 0.44, 0.46))
                .press(forDuration: 0.05,
                    thenDragTo: canvas.coordinate(withNormalizedOffset: onHost(paper, 0.74, 0.46)),
                    withVelocity: XCUIGestureVelocity(100), thenHoldForDuration: 4)
        }
        XCTAssertTrue(held.contains { black($0.pixels.first ?? nil) },
            "the live brush stroke must follow the cel ink pose and remain under the finger")
        _ = try XCTUnwrap(waitForPixel(canvas, at: probe, timeout: 15) { black($0) },
            "the committed stroke must keep the same shown position")
        attachScreenshot(app, "additive-stream-translated-landed")
    }

}
