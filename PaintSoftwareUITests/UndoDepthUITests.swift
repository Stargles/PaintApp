import XCTest

/// **Undo reaches back past the steps written to disk, and the picture is right** — TODO 10, MEMORY_AUDIT row 5.
/// Every step past the newest five writes its strokes to disk whatever its size (`UndoHistory`, `UndoPages`), so
/// this draws more strokes than that from a new document, then undoes and redoes through the written ones the
/// way the artist does — the toolbar's buttons — and reads each stroke's row off the screen after every leg.
final class UndoDepthUITests: PaintUITestCase {

    func testUndoAndRedoPastTheStepsWrittenToDiskDrawTheRightStrokes() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "setup: a new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        setBrushSize(app, normalized: 0.3)
        let paper = visiblePaperRect(app, in: canvas)
        let undo = app.buttons["sideToolbar.undoButton"], redo = app.buttons["sideToolbar.redoButton"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "setup: the undo button")

        // Twenty strokes, one row each — fifteen of them past the newest five, so written to disk.
        let count = 20
        let rows = (0..<count).map { 0.06 + Double($0) * 0.045 }
        for row in rows {
            drawLine(on: canvas, from: onHost(paper, 0.15, row), to: onHost(paper, 0.85, row))
        }
        func assertShows(strokes drawn: Int, _ leg: String) {
            for (index, row) in rows.enumerated() {
                let point = onHost(paper, 0.5, row)
                if index < drawn {
                    XCTAssertTrue(waitUntil(canvas, point, isInk, timeout: 15), "\(leg): stroke \(index) is on screen")
                } else {
                    XCTAssertTrue(waitUntil(canvas, point, isWhitish, timeout: 15), "\(leg): stroke \(index) is gone")
                }
            }
        }
        assertShows(strokes: count, "drawn")
        attachScreenshot(canvas, "1-twenty-strokes")

        // Back twelve: the last seven of those presses read their strokes back from disk.
        for _ in 0..<12 { undo.tap() }
        assertShows(strokes: 8, "twelve undone")
        attachScreenshot(canvas, "2-twelve-undone")

        // Forward again through the same steps.
        for _ in 0..<12 { redo.tap() }
        assertShows(strokes: count, "twelve redone")

        // All the way back to bare paper, then the first five forward.
        for _ in 0..<count { undo.tap() }
        assertShows(strokes: 0, "all undone")
        attachScreenshot(canvas, "3-all-undone")
        XCTAssertFalse(undo.isEnabled, "nothing is left to undo")
        for _ in 0..<5 { redo.tap() }
        assertShows(strokes: 5, "the first five redone")
        attachScreenshot(canvas, "4-first-five-redone")
    }
}
