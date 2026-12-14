import XCTest

/// **An edit under a layer above never steps back to the picture from before it** — the owner, Dec 13–14,
/// on his iPad: *"fbd36 is eraser + liquify, screen flickers. f16e7 screen also flickers during move. Both
/// happen when there is a layer above the current."*
///
/// With an effect above the active layer (the drawing Guide here, as in both recordings) the live pair is
/// cut over the hosts (`LivePairCut.overHost`). While an eraser stroke, a Liquify edit or a lasso float is
/// up, its picture leaves the active layer out and the host draws all of it; once the edit lands the cut
/// wants the layer back in the picture. The held pair was taken for no pair at all, and the canvas fell
/// back onto the frame's previous bake — the picture from *before* the edit — until a new pair landed:
/// the erase, the warp or the moved piece undone for a rebuild, then back. `older:` on `canvas.host`
/// counts those steps (a latch: the step lasts a rebuild, which a screenshot rarely catches on a small
/// scene); a second thread reads the edited spot too, from the edit to the bake of its result.
///
/// **Cold start, the artist's way**: a line on Layer 1, `+` → Value Layer → Guide, Layer 1 chosen again,
/// then the eraser, Liquify, or Select → Rectangle → Move → drag → Done → Undo. `SandwichPresentationLogicTests`
/// pins the choice (`testAPictureLeavingMoreOutStandsInForOneLeavingLessOut`).
final class EditUnderALayerAboveUITests: PaintUITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    private func olderBakes(_ app: XCUIApplication) -> Int {
        Int(readField(app, "older:")) ?? -1
    }

    private func screenPoint(_ canvas: XCUIElement, _ paper: CGRect, _ px: Double, _ py: Double) -> CGPoint {
        let frame = canvas.frame
        return CGPoint(x: frame.minX + frame.width * (paper.minX + paper.width * px),
                       y: frame.minY + frame.height * (paper.minY + paper.height * py))
    }

    /// A line on Layer 1 across `0.15…0.4` at `y = 0.27`, the Guide added over it, Layer 1 chosen again and
    /// the bake of it all on screen. Returns the guide's patch and how many of its probes read blue.
    private func lineUnderAGuide(_ app: XCUIApplication, _ canvas: XCUIElement, _ paper: CGRect)
        -> (guide: [CGPoint], blue: Int) {
        setBrushSize(app, normalized: 0.15)
        drawLine(on: canvas, from: onHost(paper, 0.15, 0.27), to: onHost(paper, 0.4, 0.27))
        addDrawingGuide(app, landingAt: 1)
        openLayerPanel(app)
        let drawing = app.staticTexts["layerPanel.row.0"]
        XCTAssertTrue(drawing.waitForExistence(timeout: 5))
        drawing.tap()
        closeLayerRail(app)
        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 30, "PREMISE: the Guide engages the compositor"))
        waitForTheBakeOnScreen(app, "PREMISE: the bake of the line under the Guide lands")
        let guide = paperPatch(canvas, paper, x: 0.55...0.85, y: 0.15...0.35)
        assertAboveTheDock(app, canvas, dy: onHost(paper, 0, 0.45).dy, "the probes")
        let blue = readScreenNow(guide).filter(isGuideBlue).count
        XCTAssertGreaterThan(blue, 10, "PREMISE: the Guide's grid is on the paper (\(blue) of \(guide.count) probes)")
        return (guide, blue)
    }

    /// **Runs `edit` and reads the screen from just before it to the bake of its result.** Asserts the canvas
    /// never stepped back onto an older bake (`older:`), and that once a sample shows the edit (`shows`), no
    /// later sample shows the picture from before it (`showsBefore`) — and the guide in every sample.
    private func watchEdit(_ what: String, _ app: XCUIApplication, probes: [CGPoint], guide: [CGPoint], blue: Int,
                           shows: @escaping ([RGBA?]) -> Bool, showsBefore: @escaping ([RGBA?]) -> Bool,
                           _ edit: () -> Void) {
        let olderBefore = olderBakes(app)
        XCTAssertGreaterThanOrEqual(olderBefore, 0, "PREMISE: canvas.host publishes older:")
        let sampler = MidGestureSampler(points: probes + guide, interval: 0.02)
        sampler.start()
        edit()
        _ = waitForSandwichState(app, "rest", timeout: 30, "\(what): the canvas settles")
        waitForTheBakeOnScreen(app, "\(what): the bake of the result lands")
        let taken = sampler.stop()
        let first = taken.first?.finished ?? 0
        let trace = XCTAttachment(string: taken.map {
            String(format: "%+.3fs edit=%d before=%d guide=%d", $0.finished - first,
                   shows(Array($0.pixels.prefix(probes.count))) ? 1 : 0,
                   showsBefore(Array($0.pixels.prefix(probes.count))) ? 1 : 0,
                   $0.pixels.suffix(guide.count).filter(isGuideBlue).count)
        }.joined(separator: "\n") + "\n\(app.otherElements["canvas.host"].label)")
        trace.name = "\(what): samples from the edit to its bake"
        trace.lifetime = .keepAlways
        add(trace)

        XCTAssertEqual(olderBakes(app), olderBefore,
                       "\(what): the canvas stepped from the edit's live picture back onto the bake from before it")
        let shownAt = taken.firstIndex { shows(Array($0.pixels.prefix(probes.count))) }
        XCTAssertNotNil(shownAt, "\(what): no sample showed the edit (\(taken.count) taken)")
        if let shownAt {
            let back = taken[shownAt...].filter { showsBefore(Array($0.pixels.prefix(probes.count))) }
            XCTAssertEqual(back.count, 0, "\(what): \(back.count) samples after the edit was on screen showed the picture "
                           + "from before it — the flicker")
        }
        for sample in taken {
            let shown = sample.pixels.suffix(guide.count).filter(isGuideBlue).count
            XCTAssertGreaterThan(shown, blue / 3, "\(what): the Guide above left the canvas (\(shown) blue, \(blue) before)")
        }
        XCTAssertTrue(shows(readScreenNow(probes)), "\(what): the edit is on the canvas once its bake lands")
        attachScreenshot(XCUIScreen.main, "\(what)-after-the-bake")
    }

    /// **fbd36's eraser**: an eraser stroke along the line, under the Guide. The artist erases, lifts, and the
    /// line stays erased — never back for a beat — while the grid stays on the paper.
    func testAnEraserStrokeUnderAGuideNeverShowsTheInkItErasedAgain() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 512, height: 512)))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        let (guide, blue) = lineUnderAGuide(app, canvas, paper)
        let row = (0...20).map { screenPoint(canvas, paper, 0.2 + 0.01 * Double($0), 0.27) }
        let inked = readScreenNow(row).filter(isInk).count
        XCTAssertGreaterThan(inked, row.count / 2, "PREMISE: the line is drawn (\(inked) of \(row.count))")
        app.buttons["toolbar.eraserButton"].tap()
        watchEdit("eraser", app, probes: row, guide: guide, blue: blue,
                  shows: { $0.filter(self.isInk).count <= row.count / 5 },
                  showsBefore: { $0.filter(self.isInk).count >= inked * 2 / 3 }) {
            drawLine(on: canvas, from: onHost(paper, 0.1, 0.27), to: onHost(paper, 0.45, 0.27))
        }
    }

    /// **fbd36's Liquify**: a push across the line under the Guide bends it down; the bent line stays bent.
    func testALiquifyDragUnderAGuideNeverShowsTheLineUnbentAgain() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 512, height: 512)))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        let (guide, blue) = lineUnderAGuide(app, canvas, paper)
        let row = (0...6).map { screenPoint(canvas, paper, 0.26 + 0.005 * Double($0), 0.27) }
        let inked = readScreenNow(row).filter(isInk).count
        XCTAssertGreaterThan(inked, row.count / 2, "PREMISE: the line is drawn where the push starts (\(inked) of \(row.count))")
        app.buttons["toolbar.liquifyButton"].tap()
        watchEdit("liquify", app, probes: row, guide: guide, blue: blue,
                  shows: { $0.filter(self.isInk).count <= 1 },
                  showsBefore: { $0.filter(self.isInk).count >= inked - 1 }) {
            let start = canvas.coordinate(withNormalizedOffset: onHost(paper, 0.275, 0.27))
            let end = canvas.coordinate(withNormalizedOffset: onHost(paper, 0.275, 0.42))
            start.press(forDuration: 0.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    /// **f16e7's Move**: the line lassoed, Move, dragged a tenth of the paper right, Done — the line is set
    /// down where it was dragged and never jumps back for a beat — then Undo puts it back, without a flicker
    /// on the way either.
    func testALassoMoveAndItsUndoUnderAGuideNeverShowThePieceAtItsOldPlaceAgain() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 512, height: 512)))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        let (guide, blue) = lineUnderAGuide(app, canvas, paper)
        // Where the line's left end is now (ink until the drop) and where it lands (paper until the drop).
        let left = (0...4).map { screenPoint(canvas, paper, 0.16 + 0.01 * Double($0), 0.27) }
        let moved = (0...4).map { screenPoint(canvas, paper, 0.44 + 0.01 * Double($0), 0.27) }
        XCTAssertGreaterThan(readScreenNow(left).filter(isInk).count, 3, "PREMISE: the line's left end is drawn")
        XCTAssertEqual(readScreenNow(moved).filter(isInk).count, 0, "PREMISE: paper where it will be dragged to")
        app.buttons["toolbar.selectButton"].tap()
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5))
        rectangle.tap()
        dragOnCanvas(app, from: onHost(paper, 0.1, 0.17), to: onHost(paper, 0.45, 0.37))
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move lifted the loop into a box")

        let isMoved: ([RGBA?]) -> Bool = { pixels in
            pixels.prefix(left.count).filter(self.isInk).count <= 1 && pixels.suffix(moved.count).filter(self.isInk).count >= 4
        }
        let isAtItsOldPlace: ([RGBA?]) -> Bool = { pixels in
            pixels.prefix(left.count).filter(self.isInk).count >= 4 && pixels.suffix(moved.count).filter(self.isInk).count <= 1
        }
        watchEdit("lasso move", app, probes: left + moved, guide: guide, blue: blue,
                  shows: isMoved, showsBefore: isAtItsOldPlace) {
            let start = canvas.coordinate(withNormalizedOffset: onHost(paper, 0.27, 0.27))
            let end = start.withOffset(CGVector(dx: canvas.frame.width * paper.width * 0.1, dy: 0))
            start.press(forDuration: 0.5, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
            app.buttons["moveBar.doneButton"].tap()
        }
        watchEdit("lasso move's undo", app, probes: left + moved, guide: guide, blue: blue,
                  shows: isAtItsOldPlace, showsBefore: isMoved) {
            app.buttons["sideToolbar.undoButton"].tap()
        }
    }
}
