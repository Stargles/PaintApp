import XCTest

/// **The film's edit operations** (FILM_AND_SOUND.md §3.2, F5): every operation's invariants — the picture
/// track stays magnetic, a failed edit changes nothing — sound that sticks to its shot through a reorder
/// (owner, Q4A), and a shot that grows pushing everything after it (Q3A).
final class FilmEditLogicTests: XCTestCase {
    private typealias F = FilmFixtures

    private func start(_ film: FilmEdit, _ id: UUID) -> SourceTime? { F.sounds(film)[id]?.start }

    // MARK: Picture

    func testInsertRipplesLaterClipsAndTheSoundStuckToThem() throws {
        let a = F.clip(F.shot(10)), b = F.clip(F.shot(20)), c = F.clip(F.shot(5))
        var film = F.film([a, b])
        let s = F.sound(at: F.frames(13))
        try film.insertSound(s, intoTrack: film.sound[0].id)
        XCTAssertEqual(F.sounds(film)[s.id]?.anchor, .attached(clip: b.id, offset: F.frames(3)))

        try film.insertClip(c, at: 1)
        XCTAssertEqual(film.picture.map(\.id), [a.id, c.id, b.id])
        XCTAssertEqual(film.timeMap.span(of: b.id)?.start, 15)
        XCTAssertEqual(start(film, s.id), F.frames(18), "the sound moved with B")
        F.assertSettled(film)

        let before = film
        XCTAssertThrowsError(try film.insertClip(c, at: 0)) { XCTAssertEqual($0 as? FilmEdit.EditError, .duplicateID(c.id)) }
        XCTAssertThrowsError(try film.insertClip(F.clip(F.shot(3)), at: 4)) { XCTAssertEqual($0 as? FilmEdit.EditError, .indexOutOfRange(4)) }
        XCTAssertThrowsError(try film.insertClip(F.clip(F.shot(0)), at: 0)) { XCTAssertEqual($0 as? FilmEdit.EditError, .emptyClip) }
        XCTAssertEqual(film, before, "a refused insert changes nothing")
    }

    /// **Sound sticks to the shot it starts under across a reorder** (owner, Dec 6, Q4A) — including an
    /// L-cut that runs over the cut after its shot — and a free sound keeps its time.
    func testStickySoundTravelsWithItsShotThroughAReorder() throws {
        let a = F.clip(F.shot(10)), b = F.clip(F.shot(20)), c = F.clip(F.shot(5))
        var film = F.film([a, b, c])
        let track = film.sound[0].id
        let onB = F.sound(at: F.frames(12)), free = F.sound(at: F.frames(12))
        let lCut = F.sound(at: SourceTime(value: 17, timescale: 2), seconds: 3)   // frame 8.5 under A, runs over the cut
        try film.insertSound(onB, intoTrack: track)
        try film.insertSound(free, intoTrack: track, attach: false)
        try film.insertSound(lCut, intoTrack: track)
        XCTAssertEqual(F.sounds(film)[lCut.id]?.anchor, .attached(clip: a.id, offset: SourceTime(value: 17, timescale: 2)))
        XCTAssertEqual(F.sounds(film)[free.id]?.anchor, .free)

        try film.moveClip(b.id, to: 0)                       // B A C
        XCTAssertEqual(film.picture.map(\.id), [b.id, a.id, c.id])
        XCTAssertEqual(start(film, onB.id), F.frames(2))
        XCTAssertEqual(start(film, lCut.id), SourceTime(value: 57, timescale: 2), "A now starts at 20: 20 + 8.5")
        XCTAssertEqual(start(film, free.id), F.frames(12), "a free sound keeps its time on the film")
        F.assertSettled(film)

        try film.moveClip(a.id, to: 2)                       // B C A
        XCTAssertEqual(film.picture.map(\.id), [b.id, c.id, a.id])
        XCTAssertEqual(start(film, lCut.id), SourceTime(value: 67, timescale: 2))
        XCTAssertEqual(start(film, onB.id), F.frames(2))
        F.assertSettled(film)

        XCTAssertThrowsError(try film.moveClip(a.id, to: 3)) { XCTAssertEqual($0 as? FilmEdit.EditError, .indexOutOfRange(3)) }
        XCTAssertThrowsError(try film.moveClip(UUID(), to: 0))
    }

    func testRippleTrimsCloseUpTheCutAndUntrimmedTailsStayUntrimmed() throws {
        let a = F.clip(F.shot(10)), b = F.clip(F.shot(20))
        var film = F.film([a, b])
        let onB = F.sound(at: F.frames(18))                 // B's drawing 8
        try film.insertSound(onB, intoTrack: film.sound[0].id)

        try film.trimClipTail(a.id, to: 6)
        XCTAssertEqual(film.picture[0].sourceOut, 6)
        XCTAssertEqual(film.timeMap.span(of: b.id)?.start, 6)
        XCTAssertEqual(start(film, onB.id), F.frames(14))
        F.assertSettled(film)

        try film.trimClipTail(a.id, to: 10)
        XCTAssertNil(film.picture[0].sourceOut, "a tail dragged to the shot's end is untrimmed again, and grows with it")

        try film.trimClipHead(b.id, to: 5)
        XCTAssertEqual(film.timeMap.span(of: b.id)?.length, 15)
        XCTAssertEqual(F.sounds(film)[onB.id]?.anchor, .attached(clip: b.id, offset: F.frames(3)),
                       "the sound stays on drawing 8, now 3 frames into the clip")
        XCTAssertEqual(start(film, onB.id), F.frames(13))
        F.assertSettled(film)

        let before = film
        XCTAssertThrowsError(try film.trimClipHead(b.id, to: 20)) { XCTAssertEqual($0 as? FilmEdit.EditError, .trimOutOfRange(20)) }
        XCTAssertThrowsError(try film.trimClipHead(b.id, to: -1))
        XCTAssertThrowsError(try film.trimClipTail(b.id, to: 5)) { XCTAssertEqual($0 as? FilmEdit.EditError, .trimOutOfRange(5)) }
        XCTAssertEqual(film, before)
    }

    /// A head trim of a 12 fps shot in a 24 fps film moves its sound by two film frames per drawing.
    func testAHeadTrimKeepsSoundOnItsDrawingAtAnotherRate() throws {
        let a = F.clip(F.shot(10, fps: 12))
        var film = F.film([a])
        XCTAssertEqual(film.timeMap.duration, 20)
        let s = F.sound(at: F.frames(7))                    // inside drawing 3 (film frames 6–7)
        try film.insertSound(s, intoTrack: film.sound[0].id)
        try film.trimClipHead(a.id, to: 2)
        XCTAssertEqual(F.sounds(film)[s.id]?.anchor, .attached(clip: a.id, offset: F.frames(3)))
        XCTAssertEqual(FilmTimeMap.sourceFrame(of: film.picture[0], local: 3, filmRate: 24), 3, "still on drawing 3")
        F.assertSettled(film)
    }

    func testRippleDeleteClosesTheCutAndTakesTheSoundStuckToIt() throws {
        let a = F.clip(F.shot(10)), b = F.clip(F.shot(20)), c = F.clip(F.shot(5))
        var film = F.film([a, b, c])
        let track = film.sound[0].id
        let onB = F.sound(at: F.frames(12)), onC = F.sound(at: F.frames(31)), free = F.sound(at: F.frames(15))
        try film.insertSound(onB, intoTrack: track)
        try film.insertSound(onC, intoTrack: track)
        try film.insertSound(free, intoTrack: track, attach: false)

        try film.deleteClip(b.id)
        XCTAssertEqual(film.picture.map(\.id), [a.id, c.id])
        XCTAssertNil(F.sounds(film)[onB.id], "B's sound went with B")
        XCTAssertEqual(start(film, onC.id), F.frames(11))
        XCTAssertEqual(start(film, free.id), F.frames(15))
        F.assertSettled(film)
        XCTAssertThrowsError(try film.deleteClip(b.id)) { XCTAssertEqual($0 as? FilmEdit.EditError, .noSuchClip(b.id)) }
    }

    func testSplitKeepsTheCutsTimingAndHandsLaterSoundToTheRightHalf() throws {
        let a = F.clip(F.shot(10)), b = F.clip(F.shot(20))
        var film = F.film([a, b])
        let track = film.sound[0].id
        let early = F.sound(at: F.frames(12)), late = F.sound(at: F.frames(22))
        try film.insertSound(early, intoTrack: track)
        try film.insertSound(late, intoTrack: track)

        let right = try film.splitClip(b.id, atFilmFrame: 18)
        XCTAssertEqual(film.picture.map(\.id), [a.id, b.id, right])
        XCTAssertEqual(film.picture[1].sourceIn, 0)
        XCTAssertEqual(film.picture[1].sourceOut, 8)
        XCTAssertEqual(film.picture[2].sourceIn, 8)
        XCTAssertNil(film.picture[2].sourceOut, "the untrimmed tail stays untrimmed on the right half")
        XCTAssertEqual(film.timeMap.duration, 30)
        XCTAssertEqual(F.sounds(film)[early.id]?.anchor, .attached(clip: b.id, offset: F.frames(2)))
        XCTAssertEqual(F.sounds(film)[late.id]?.anchor, .attached(clip: right, offset: F.frames(4)))
        XCTAssertEqual(start(film, late.id), F.frames(22), "a split moves nothing in time")
        F.assertSettled(film)

        let before = film
        XCTAssertThrowsError(try film.splitClip(b.id, atFilmFrame: 10)) { XCTAssertEqual($0 as? FilmEdit.EditError, .splitNotInsideClip(10)) }
        XCTAssertThrowsError(try film.splitClip(b.id, atFilmFrame: 25))
        XCTAssertThrowsError(try film.splitClip(a.id, atFilmFrame: 5, newID: right)) { XCTAssertEqual($0 as? FilmEdit.EditError, .duplicateID(right)) }
        XCTAssertEqual(film, before)

        var slow = F.film([F.clip(F.shot(10, fps: 12))])
        XCTAssertThrowsError(try slow.splitClip(slow.picture[0].id, atFilmFrame: 1), "inside the first drawing there is nothing to cut")
        try slow.splitClip(slow.picture[0].id, atFilmFrame: 3)
        XCTAssertEqual(slow.picture.map(\.sourceIn), [0, 1])
        XCTAssertEqual(slow.timeMap.duration, 20)
    }

    // MARK: Sound

    func testAttachDetachAndMovingSoundAcrossACut() throws {
        let a = F.clip(F.shot(10)), b = F.clip(F.shot(20))
        var film = F.film([a, b])
        let s = F.sound(at: F.frames(4))
        try film.insertSound(s, intoTrack: film.sound[0].id, attach: false)
        try film.attachSound(s.id)
        XCTAssertEqual(F.sounds(film)[s.id]?.anchor, .attached(clip: a.id, offset: F.frames(4)))

        try film.moveSound(s.id, to: F.frames(16))
        XCTAssertEqual(F.sounds(film)[s.id]?.anchor, .attached(clip: b.id, offset: F.frames(6)), "it sticks to the shot it now starts under")

        try film.detachSound(s.id)
        XCTAssertEqual(F.sounds(film)[s.id]?.anchor, .free)
        try film.moveClip(b.id, to: 0)
        XCTAssertEqual(start(film, s.id), F.frames(16), "a detached sound stays put")

        try film.attachSound(s.id)
        try film.moveSound(s.id, to: F.frames(40))
        XCTAssertEqual(F.sounds(film)[s.id]?.anchor, .free, "past the picture there is nothing to stick to")
        XCTAssertThrowsError(try film.attachSound(s.id)) { XCTAssertEqual($0 as? FilmEdit.EditError, .noClipUnderSound(s.id)) }

        try film.deleteSound(s.id)
        XCTAssertTrue(film.sound[0].clips.isEmpty)
        XCTAssertThrowsError(try film.insertSound(s, intoTrack: UUID()))
        XCTAssertThrowsError(try film.detachSound(s.id)) { XCTAssertEqual($0 as? FilmEdit.EditError, .noSuchSound(s.id)) }
        F.assertSettled(film)
    }

    // MARK: Sources

    /// **A shot that grows pushes every later clip, and the sound stuck to them, later** (owner, Dec 6,
    /// Q3A); a trimmed tail keeps its trim, and a shot shortened past a trim shortens the clip.
    func testAShotGrowingPushesLaterClipsAndTheirSound() throws {
        let shotA = F.shot(10), shotB = F.shot(20)
        let a = F.clip(shotA), b = F.clip(shotB)
        var film = F.film([a, b])
        let onB = F.sound(at: F.frames(11)), free = F.sound(at: F.frames(15))
        try film.insertSound(onB, intoTrack: film.sound[0].id)
        try film.insertSound(free, intoTrack: film.sound[0].id, attach: false)

        film.refreshShot(shotA.projectID, frames: 14, fps: 24)
        XCTAssertEqual(film.timeMap.span(of: b.id)?.start, 14)
        XCTAssertEqual(start(film, onB.id), F.frames(15))
        XCTAssertEqual(start(film, free.id), F.frames(15))
        XCTAssertEqual(film.timeMap.duration, 34)
        F.assertSettled(film)

        try film.trimClipTail(a.id, to: 8)
        film.refreshShot(shotA.projectID, frames: 30, fps: 24)
        XCTAssertEqual(film.timeMap.span(of: a.id)?.length, 8, "a trimmed tail stays where the artist put it")
        film.refreshShot(shotA.projectID, frames: 5, fps: 24)
        XCTAssertEqual(film.timeMap.span(of: a.id)?.length, 5, "a shot shortened past the trim shortens the clip")
        XCTAssertEqual(start(film, onB.id), F.frames(6))
        F.assertSettled(film)
    }

    /// A shot changed from 24 to 12 fps keeps each attached sound on its drawing.
    func testARateChangeKeepsStuckSoundOnItsDrawing() throws {
        let shot = F.shot(10)
        var film = F.film([F.clip(shot)])
        let s = F.sound(at: F.frames(4))
        try film.insertSound(s, intoTrack: film.sound[0].id)
        film.refreshShot(shot.projectID, frames: 10, fps: 12)
        XCTAssertEqual(film.timeMap.duration, 20)
        XCTAssertEqual(start(film, s.id), F.frames(8))
        F.assertSettled(film)
    }

    func testANewFilmIsItsShotsAtTheirCommonRate() {
        let twelve = FilmEdit.seeded(name: "S", shots: [F.shot(4, fps: 12), F.shot(6, fps: 12)])
        XCTAssertEqual(twelve.rate, 12)
        XCTAssertEqual(twelve.picture.map(\.sourceFrames), [4, 6])
        XCTAssertTrue(twelve.picture.allSatisfy { $0.sourceIn == 0 && $0.sourceOut == nil })
        XCTAssertEqual(FilmEdit.seeded(name: "S", shots: [F.shot(4, fps: 12), F.shot(6, fps: 30)]).rate, FilmEdit.defaultRate)
        XCTAssertEqual(FilmEdit.seeded(name: "S", shots: []).rate, FilmEdit.defaultRate)
    }
}
