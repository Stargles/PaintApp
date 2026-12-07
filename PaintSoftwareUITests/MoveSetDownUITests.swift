import XCTest
import CoreGraphics

/// **A raster Move is set down off main, and the canvas stays live meanwhile** (BUGS.md Dec 6, SCHEDULER.md rules 1–2;
/// the Liquify lift's rules, LIQUIFY.md §8.3): the set-down is held on its lane by a UI-test argument, as a large canvas
/// would hold it; the artist picks the brush and draws, sees the stroke at once with no notice and the moved piece where
/// it was put, both land, and Undo takes the stroke, then the Move.
final class MoveSetDownUITests: PaintUITestCase {
    private func dark(_ pixel: RGBA?) -> Bool {
        guard let pixel else { return false }
        // Ink is grey to black; the box's blue grips and rotate handle are not ink.
        return pixel.r < 210 && pixel.g < 210 && pixel.b < 210
    }

    func testAStrokeDrawnWhileTheMoveSetsDownLandsAfterItThenUndoesStrokeThenMove() throws {
        let app = XCUIApplication()
        let hold: TimeInterval = 6
        app.launchArguments += ["-uiTestHoldMoveSetDown", String(Int(hold))]
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 256, height: 256)))
        addRasterLayer(app)
        let canvas = app.otherElements["canvas.host"], paper = paperRect(in: canvas)
        drawLine(on: canvas, from: onHost(paper, 0.3, 0.15), to: onHost(paper, 0.7, 0.15))
        commitPendingShape(on: app)
        // Everything is kept in the paper's upper half: below it the Move bar and the timeline cover the paper.
        let original = paperPatch(canvas, paper, x: 0.35...0.65, y: 0.12...0.18)
        // XCUITest's drags undershoot by a timing-dependent amount (`dragElement`), so where the piece lands is a band.
        // Rows 0.015 apart, as in `original`: a patch reads five rows, and a wider one steps over the line.
        let landing = [0.24...0.30, 0.30...0.36, 0.36...0.42].flatMap { paperPatch(canvas, paper, x: 0.35...0.65, y: $0) }
        let stroke = paperPatch(canvas, paper, x: 0.06...0.14, y: 0.30...0.48)
        let probes = original + landing + stroke
        func ink(_ read: [Bool], _ range: Range<Int>) -> Int { read[range].filter { $0 }.count }
        let o = 0..<original.count, l = original.count..<(original.count + landing.count)
        let s = (original.count + landing.count)..<probes.count
        let drawnLine = readScreenNow(probes).map(dark)
        XCTAssertGreaterThan(ink(drawnLine, o), 5, "PREMISE: the line to move was drawn")

        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 10), "the lift lands and the box comes up")
        // A raster piece's box is not in `movebox:` (that is the object box's); the piece is the line, so drag it there.
        dragOnCanvas(app, from: onHost(paper, 0.5, 0.15), to: onHost(paper, 0.5, 0.35))
        // The moved picture, once it is up (a read straight after the drag can still show the piece where it was).
        var shownMove = readScreenNow(probes).map(dark)
        let shown = Date().addingTimeInterval(5)
        while ink(shownMove, o) > 1 || ink(shownMove, l) <= 5, Date() < shown {
            Thread.sleep(forTimeInterval: 0.3)
            shownMove = readScreenNow(probes).map(dark)
        }
        attachScreenshot(XCUIScreen.main, "move-dragged")
        XCTAssertLessThanOrEqual(ink(shownMove, o), 1, "PREMISE: the piece left its place (\(ink(shownMove, o)) dark)")
        XCTAssertGreaterThan(ink(shownMove, l), 5, "PREMISE: the piece is shown lower down (\(ink(shownMove, l)) dark)")

        // Picking the brush puts the piece down; the set-down is held on its lane.
        app.buttons["toolbar.brushButton"].tap()
        let settingDown = Date()
        drawLine(on: canvas, from: onHost(paper, 0.1, 0.28), to: onHost(paper, 0.1, 0.50))
        let drawn = readScreenNow(probes).map(dark)
        attachScreenshot(XCUIScreen.main, "move-stroke-during-set-down")
        XCTAssertLessThan(Date().timeIntervalSince(settingDown), hold, "PREMISE: the stroke was drawn while the set-down was held")
        XCTAssertFalse(app.staticTexts["canvasNotice"].exists, "the brush and the stroke are not refused")
        XCTAssertGreaterThan(ink(drawn, s), 5, "the stroke is drawn at once, before the piece lands")
        XCTAssertGreaterThan(ink(drawn, l), 5, "the piece stays up where it was put")
        XCTAssertLessThanOrEqual(ink(drawn, o), 1, "with the hole it left")

        // Both land; the picture does not change. Reads are compared as ink per probe row (an anti-aliased edge flips a
        // probe a pixel either way from read to read; LIQUIFY.md §8.3).
        Thread.sleep(forTimeInterval: max(0, hold + 0.5 - Date().timeIntervalSince(settingDown)))
        func inkPerRow(_ read: [Bool]) -> [CGFloat: Int] {
            Dictionary(grouping: zip(probes, read), by: { $0.0.y }).mapValues { $0.filter { $0.1 }.count }
        }
        func rowsOff(_ read: [Bool], from reference: [Bool]) -> [String] {
            let want = inkPerRow(reference)
            return inkPerRow(read).filter { abs($0.value - (want[$0.key] ?? 0)) > 2 }
                .map { "y \($0.key): \($0.value) dark, want \(want[$0.key] ?? 0)" }.sorted()
        }
        func settles(on reference: [Bool], within seconds: TimeInterval) -> [String] {
            var read = readScreenNow(probes).map(dark)
            let deadline = Date().addingTimeInterval(seconds)
            while !rowsOff(read, from: reference).isEmpty, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.5); read = readScreenNow(probes).map(dark)
            }
            return rowsOff(read, from: reference)
        }
        // The floating piece wears the marching ants, which go when it lands: compare where the ink is, not each row.
        func inkSettles(original: ClosedRange<Int>, landing: ClosedRange<Int>, stroke: ClosedRange<Int>,
                        within seconds: TimeInterval) -> (Int, Int, Int) {
            var read = readScreenNow(probes).map(dark)
            let deadline = Date().addingTimeInterval(seconds)
            while !(original.contains(ink(read, o)) && landing.contains(ink(read, l)) && stroke.contains(ink(read, s))),
                  Date() < deadline {
                Thread.sleep(forTimeInterval: 0.5); read = readScreenNow(probes).map(dark)
            }
            return (ink(read, o), ink(read, l), ink(read, s))
        }
        let strokeInk = ink(drawn, s), pieceInk = ink(drawn, l)
        let landed = inkSettles(original: 0...1, landing: (pieceInk / 2)...Int.max,
                                stroke: (strokeInk - 3)...(strokeInk + 3), within: 10)
        attachScreenshot(XCUIScreen.main, "move-stroke-landed")
        XCTAssertFalse(app.staticTexts["canvasNotice"].exists, "nothing was refused or lost")
        XCTAssertFalse(app.buttons["moveBar.doneButton"].exists, "the piece is down")
        XCTAssertLessThanOrEqual(landed.0, 1, "the hole stays empty")
        XCTAssertGreaterThanOrEqual(landed.1, pieceInk / 2, "the piece landed where it was put")
        XCTAssertLessThanOrEqual(abs(landed.2 - strokeInk), 3, "the stroke landed as drawn")

        app.buttons["sideToolbar.undoButton"].tap()
        let afterUndo = inkSettles(original: 0...1, landing: (pieceInk / 2)...Int.max, stroke: 0...1, within: 20)
        XCTAssertLessThanOrEqual(afterUndo.2, 1, "Undo takes the stroke…")
        XCTAssertGreaterThanOrEqual(afterUndo.1, pieceInk / 2, "…leaving the Move")
        XCTAssertLessThanOrEqual(afterUndo.0, 1)
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertEqual(settles(on: drawnLine, within: 20), [], "the next Undo takes the Move back")
        attachScreenshot(XCUIScreen.main, "move-two-undos")
    }
}
