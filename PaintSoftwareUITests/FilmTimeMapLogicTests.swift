import XCTest

/// **Film frame → what is shown** (FILM_AND_SOUND.md §4.3–§4.4, F5): frame-for-frame across cuts, shots
/// at other rates at their own speed (Q8bA), and an episode's film as its scenes' films back to back
/// (owner, Dec 6, Q10A) — nested time maps, down to the drawing.
final class FilmTimeMapLogicTests: XCTestCase {
    private typealias F = FilmFixtures

    func testSameRateMapsFrameForFrameAcrossACut() {
        let shotA = F.shot(10), shotB = F.shot(8)
        let a = F.clip(shotA, in: 2, out: 5), b = F.clip(shotB, in: 4)
        let map = F.film([a, b]).timeMap
        XCTAssertEqual(map.spans.map(\.length), [3, 4])
        XCTAssertEqual(map.duration, 7)
        XCTAssertEqual(map.locate(0), .init(clips: [a.id], content: .shot(shotA, frame: 2)))
        XCTAssertEqual(map.locate(2), .init(clips: [a.id], content: .shot(shotA, frame: 4)))
        XCTAssertEqual(map.locate(3), .init(clips: [b.id], content: .shot(shotB, frame: 4)))
        XCTAssertEqual(map.locate(6), .init(clips: [b.id], content: .shot(shotB, frame: 7)))
        XCTAssertNil(map.locate(7))
        XCTAssertNil(map.locate(-1))
    }

    /// A 12 fps shot holds each drawing two film frames; a 30 fps shot drops one drawing in five; the
    /// clip's length is every film frame that still shows one of its drawings.
    func testAShotAtAnotherRatePlaysAtItsOwnSpeed() {
        let twelve = F.shot(5, fps: 12), thirty = F.shot(7, fps: 30)
        let map = F.film([F.clip(twelve), F.clip(thirty)]).timeMap
        XCTAssertEqual(map.spans.map(\.length), [10, 6], "ceil(5·24/12), ceil(7·24/30)")
        XCTAssertEqual((0..<10).map { frame -> Int in
            guard case .shot(_, let drawing)? = map.locate(frame)?.content else { return -1 }
            return drawing
        }, [0, 0, 1, 1, 2, 2, 3, 3, 4, 4])
        XCTAssertEqual((10..<16).map { frame -> Int in
            guard case .shot(_, let drawing)? = map.locate(frame)?.content else { return -1 }
            return drawing
        }, [0, 1, 2, 3, 5, 6], "drawing 4 falls between film frames")
    }

    func testAGapIsBlackAndAnEmptyClipShowsNothing() {
        let shot = F.shot(3)
        let gap = ShotClip(source: .gap(frames: 2)), empty = F.clip(shot, in: 3)
        let after = F.clip(shot)
        let map = F.film([gap, empty, after]).timeMap
        XCTAssertEqual(map.locate(1), .init(clips: [gap.id], content: .gap))
        XCTAssertEqual(map.locate(2)?.clips, [after.id], "the zero-length clip is skipped")
        XCTAssertEqual(map.duration, 5)
    }

    /// **An episode's film is its scenes' films back to back** (Q10A), each mapped at its own rate and cut,
    /// down to the shot's drawing; the frames past a scene film's current end are black.
    func testAnEpisodeMapsThroughItsScenesFilmsToTheDrawing() {
        let shotA = F.shot(10), shotB = F.shot(6, fps: 12)
        let a = F.clip(shotA), gap = ShotClip(source: .gap(frames: 2)), b = F.clip(shotB)
        let scene1 = F.film([a, gap]), scene2 = F.film([b], rate: 12)
        let ref1 = FilmRef(filmID: scene1.id, pathHint: "Scene 1/Film.paintfilm", frames: 12, rate: 24)
        let ref2 = FilmRef(filmID: scene2.id, pathHint: "Scene 2/Film.paintfilm", frames: 6, rate: 12)
        let c1 = ShotClip(source: .film(ref1)), c2 = ShotClip(source: .film(ref2), sourceIn: 2)
        let episode = F.film([c1, c2])
        let scenes = [scene1.id: scene1, scene2.id: scene2]
        let map = FilmTimeMap(film: episode) { scenes[$0.filmID] }

        XCTAssertEqual(map.duration, 12 + 8)
        XCTAssertEqual(map.locate(3), .init(clips: [c1.id, a.id], content: .shot(shotA, frame: 3)))
        XCTAssertEqual(map.locate(11), .init(clips: [c1.id, gap.id], content: .gap))
        XCTAssertEqual(map.locate(12), .init(clips: [c2.id, b.id], content: .shot(shotB, frame: 2)))
        XCTAssertEqual(map.locate(15), .init(clips: [c2.id, b.id], content: .shot(shotB, frame: 3)))
        XCTAssertEqual(map.locate(19), .init(clips: [c2.id, b.id], content: .shot(shotB, frame: 5)))

        var shorter = scene1
        shorter.picture.removeLast()
        let stale = FilmTimeMap(film: episode) { $0.filmID == scene1.id ? shorter : scenes[$0.filmID] }
        XCTAssertEqual(stale.locate(11), .init(clips: [c1.id], content: .gap), "past the scene's current end is black")
    }

    func testAFilmThatContainsItselfOrCannotBeFoundIsAMissingCard() {
        var episode = F.film([])
        var scene = F.film([])
        let toScene = FilmRef(filmID: scene.id, pathHint: "S/Film.paintfilm", frames: 4, rate: 24)
        let toEpisode = FilmRef(filmID: episode.id, pathHint: "../Film.paintfilm", frames: 4, rate: 24)
        let outer = ShotClip(source: .film(toScene)), inner = ShotClip(source: .film(toEpisode))
        episode.picture = [outer]
        scene.picture = [inner]
        let films = [episode.id: episode, scene.id: scene]
        let map = FilmTimeMap(film: episode) { films[$0.filmID] }
        XCTAssertEqual(map.locate(0), .init(clips: [outer.id, inner.id], content: .missingFilm(toEpisode)))
        XCTAssertEqual(FilmTimeMap(film: episode).locate(1), .init(clips: [outer.id], content: .missingFilm(toScene)),
                       "a scene film that cannot be read keeps its length as a missing card")
        XCTAssertEqual(FilmTimeMap(film: episode).duration, 4)
    }
}
