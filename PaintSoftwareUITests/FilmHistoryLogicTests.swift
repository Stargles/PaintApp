import XCTest

/// **The film's undo: one whole-film snapshot per gesture** (FILM_AND_SOUND.md §3.2, F5) — every operation
/// undoes to exactly the film before it and redoes to exactly the film after.
final class FilmHistoryLogicTests: XCTestCase {
    private typealias F = FilmFixtures

    func testEveryOperationUndoesAndRedoesExactly() throws {
        let shotA = F.shot(10), b = F.clip(F.shot(20)), c = F.clip(F.shot(5))
        let a = F.clip(shotA)
        var history = FilmHistory(film: F.film([a, b]))
        let track = history.film.sound[0].id
        let s = F.sound(at: F.frames(12))
        var states = [history.film]
        let steps: [(inout FilmEdit) throws -> Void] = [
            { try $0.insertClip(c, at: 1) },
            { try $0.insertSound(s, intoTrack: track) },
            { try $0.moveClip(b.id, to: 0) },
            { try $0.trimClipTail(a.id, to: 7) },
            { try $0.trimClipHead(b.id, to: 3) },
            { _ = try $0.splitClip(b.id, atFilmFrame: 5) },
            { try $0.detachSound(s.id) },
            { $0.refreshShot(shotA.projectID, frames: 3, fps: 24) },
            { try $0.deleteClip(c.id) },
            { try $0.deleteSound(s.id) },
        ]
        for step in steps {
            try history.perform(step)
            XCTAssertNotEqual(history.film, states.last, "PREMISE: each step changes the film")
            states.append(history.film)
        }
        XCTAssertEqual(history.undoStack.count, steps.count)
        for expected in states.dropLast().reversed() {
            XCTAssertTrue(history.undo())
            XCTAssertEqual(history.film, expected)
        }
        XCTAssertFalse(history.undo())
        for expected in states.dropFirst() {
            XCTAssertTrue(history.redo())
            XCTAssertEqual(history.film, expected)
        }
        XCTAssertFalse(history.redo())
    }

    func testARefusedOrEmptyEditIsNotAStep() throws {
        let a = F.clip(F.shot(10))
        var history = FilmHistory(film: F.film([a]))
        let before = history.film
        XCTAssertThrowsError(try history.perform { try $0.trimClipHead(a.id, to: 99) })
        XCTAssertEqual(history.film, before)
        XCTAssertFalse(history.canUndo)
        try history.perform { try $0.trimClipTail(a.id, to: nil) }
        XCTAssertFalse(history.canUndo, "an edit that changes nothing records nothing")
    }

    func testANewEditClearsRedoAndTheOldestStepGoesPastTheLimit() throws {
        let a = F.clip(F.shot(10))
        var history = FilmHistory(film: F.film([a]), limit: 2)
        for out in [9, 8, 7] { try history.perform { try $0.trimClipTail(a.id, to: out) } }
        XCTAssertEqual(history.undoStack.map { $0.picture[0].sourceOut }, [9, 8])
        history.undo()
        XCTAssertTrue(history.canRedo)
        try history.perform { try $0.trimClipTail(a.id, to: 5) }
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.film.picture[0].sourceOut, 5)
    }
}
