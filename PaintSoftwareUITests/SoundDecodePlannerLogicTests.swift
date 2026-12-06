import XCTest

/// FILM_AND_SOUND.md §4.2: decode-ahead's lookahead — 4 s at R1 while playing, 2 s at R2 parked.
final class SoundDecodePlannerLogicTests: XCTestCase {
    private let rate = 48_000
    private let second: Int64 = 48_000

    private func span(at start: Int64, length: Int64, id: UUID = UUID()) -> SoundSpan {
        SoundSpan(id: id, timelineStart: start, sourceStart: 0, length: length, fadeIn: 0, fadeOut: 0, gain: 1)
    }

    private func plan(_ spans: [SoundSpan], playhead: Int64, playing: Bool,
                      buffered: [SoundDecodePlanner.Buffered] = []) -> [SoundDecodePlanner.Request] {
        SoundDecodePlanner.plan(spans: spans, playhead: playhead, isPlaying: playing, buffered: buffered,
                                sampleRate: rate, channels: 2)
    }

    func testPlayingAsksForFourSecondsAheadAtR1() {
        let clip = span(at: 0, length: 60 * second)
        let requests = plan([clip], playhead: 10 * second, playing: true)
        XCTAssertEqual(requests.map(\.offsets), [(10 * second)..<(14 * second)])
        XCTAssertEqual(requests.first?.jobClass, .answer)
        XCTAssertEqual(requests.first?.neededAt, 10 * second)
        XCTAssertEqual(requests.first?.bytes, Int(4 * second) * 2 * 4)
    }

    func testParkedPrefetchesTwoSecondsAtR2() {
        let clip = span(at: 0, length: 60 * second)
        let requests = plan([clip], playhead: 10 * second, playing: false)
        XCTAssertEqual(requests.map(\.offsets), [(10 * second)..<(12 * second)])
        XCTAssertEqual(requests.first?.jobClass, .soon)
    }

    func testAClipAheadIsFetchedFromItsStartOnceHalfASecondOfItIsInTheWindow() {
        let at = { (start: Int64) in self.plan([self.span(at: start, length: 10 * self.second)], playhead: 0, playing: true) }
        XCTAssertEqual(at(4 * second), [], "the window ends before 4 s")
        XCTAssertEqual(at(4 * second - second * 4 / 10), [], "0.4 s in the window waits for the next tick")
        XCTAssertEqual(at(4 * second - second / 2).map(\.offsets), [0..<(second / 2)])
        XCTAssertEqual(at(4 * second - second / 2).first?.neededAt, 4 * second - second / 2)
    }

    func testAShortClipIsFetchedWhole() {
        let requests = plan([span(at: second, length: second / 10)], playhead: 0, playing: true)
        XCTAssertEqual(requests.map(\.offsets), [0..<(second / 10)])
    }

    func testAClipThatHasEndedIsNotFetched() {
        XCTAssertEqual(plan([span(at: 0, length: second)], playhead: second, playing: true), [])
    }

    func testWhatIsBufferedIsNotAskedForAgain() {
        let clip = span(at: 0, length: 60 * second)
        let held = [SoundDecodePlanner.Buffered(clip: clip.id, offsets: 0..<(3 * second))]
        XCTAssertEqual(plan([clip], playhead: second, playing: true, buffered: held).map(\.offsets),
                       [(3 * second)..<(5 * second)])
    }

    func testATopUpWaitsUntilHalfASecondIsMissing() {
        let clip = span(at: 0, length: 60 * second)
        let nearlyFull = [SoundDecodePlanner.Buffered(clip: clip.id, offsets: 0..<(5 * second - second * 4 / 10))]
        XCTAssertEqual(plan([clip], playhead: second, playing: true, buffered: nearlyFull), [])
        let halfShort = [SoundDecodePlanner.Buffered(clip: clip.id, offsets: 0..<(5 * second - second / 2))]
        XCTAssertEqual(plan([clip], playhead: second, playing: true, buffered: halfShort).map(\.offsets),
                       [(5 * second - second / 2)..<(5 * second)])
    }

    func testTheLastPieceOfAClipIsFetchedEvenWhenShort() {
        let clip = span(at: 0, length: 3 * second)
        let held = [SoundDecodePlanner.Buffered(clip: clip.id, offsets: 0..<(3 * second - 100))]
        XCTAssertEqual(plan([clip], playhead: second, playing: true, buffered: held).map(\.offsets),
                       [(3 * second - 100)..<(3 * second)])
    }

    func testAfterASeekTheOldBufferIsIgnored() {
        let clip = span(at: 0, length: 60 * second)
        let stale = [SoundDecodePlanner.Buffered(clip: clip.id, offsets: 0..<(2 * second))]
        XCTAssertEqual(plan([clip], playhead: 30 * second, playing: false, buffered: stale).map(\.offsets),
                       [(30 * second)..<(32 * second)])
    }

    func testRequestsComeMostUrgentFirst() {
        let later = span(at: 3 * second, length: second)
        let now = span(at: 0, length: 10 * second)
        let soon = span(at: second, length: second)
        XCTAssertEqual(plan([later, now, soon], playhead: 0, playing: true).map(\.clip), [now.id, soon.id, later.id])
    }

    func testARingHoldsThePlayingWindowAndOneTopUp() {
        XCTAssertEqual(SoundDecodePlanner.ringCapacity(sampleRate: rate, channels: 2), Int(4.5 * Double(rate)) * 2)
    }
}
