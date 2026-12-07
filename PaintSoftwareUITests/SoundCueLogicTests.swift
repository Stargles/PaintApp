import XCTest

/// FILM_AND_SOUND.md §4.2: where each clip is heard on the device's own time line — the loop's passes on
/// exact frame counts, the frame the picture shows at each sample, the seam's crossfade.
final class SoundCueLogicTests: XCTestCase {

    private func cue(fps: Int = 24, rate: Int = 48_000, entry: Int = 0, range: ClosedRange<Int> = 0...9,
                     looping: Bool = true, origin: Int64 = 0) -> SoundCue {
        SoundCue(fps: fps, sampleRate: rate, entryFrame: entry, range: range, looping: looping, origin: origin)
    }

    private func span(at start: Int64, length: Int64, fadeIn: Int64 = 0, fadeOut: Int64 = 0) -> SoundSpan {
        SoundSpan(id: UUID(), timelineStart: start, sourceStart: 1_000, length: length, fadeIn: fadeIn, fadeOut: fadeOut,
                  gain: 1)
    }

    /// **The picture's own fold**, written out frame by frame the way `CanvasManager.advancePlayback` walks
    /// it: from the entry to the range's end, then — looping — the range again; past the end, one step snaps
    /// to the start.
    private func pictureFrame(entry: Int, range: ClosedRange<Int>, looping: Bool, after frames: Int) -> Int? {
        var frame = entry
        for _ in 0..<frames {
            if frame < range.upperBound { frame += 1 } else if looping { frame = range.lowerBound } else { return nil }
        }
        return frame
    }

    func testPassZeroRunsFromTheEntryAndEachLoopStartsOnItsExactFrame() {
        let cue = cue(entry: 4, range: 2...9, origin: 777)
        XCTAssertEqual(cue.start(ofPass: 0), 777)
        XCTAssertEqual(cue.start(ofPass: 1), 777 + 6 * 2_000, "frames 4–9, then the loop")
        XCTAssertEqual(cue.start(ofPass: 2), 777 + 14 * 2_000, "eight frames a pass")
        XCTAssertEqual(cue.pass(at: 777 + 6 * 2_000 - 1), 0)
        XCTAssertEqual(cue.pass(at: 777 + 6 * 2_000), 1)
    }

    /// **No drift over ten minutes** at a rate where a frame is not a whole number of samples (44.1 kHz at
    /// 24 fps is 1 837.5): every pass starts on the ceiling of its exact frame count, never on a sum of
    /// rounded passes, and the frame heard there is the loop's first.
    func testTenMinutesOfLoopsAtFractionalSamplesPerFrameStayOnTheirFrames() {
        let cue = cue(rate: 44_100, entry: 3, range: 1...7)   // 7 frames a pass, 5 in pass 0
        var pass = 1
        while cue.start(ofPass: pass) < 600 * 44_100 {
            let frames = Int64(5 + (pass - 1) * 7)
            XCTAssertEqual(cue.start(ofPass: pass), (frames * 44_100 + 23) / 24, "pass \(pass)")
            XCTAssertEqual(cue.frame(at: cue.start(ofPass: pass)), 1)
            XCTAssertEqual(cue.frame(at: cue.start(ofPass: pass) - 1), 7)
            pass += 1
        }
        XCTAssertGreaterThan(pass, 2_000, "ten minutes is over two thousand loops")
    }

    /// The frame `frame(at:)` names for a sample is the frame the picture's clock shows at the same instant
    /// (`floor(t × fps)` frames after the entry, folded the picture's way) — for every sample position that
    /// matters, across entries inside, before and past the range.
    func testTheFrameHeardIsTheFrameThePictureShows() {
        for (entry, looping) in [(0, true), (5, true), (9, true), (12, true), (3, false), (12, false)] {
            let cue = cue(fps: 24, rate: 44_100, entry: entry, range: 2...9, looping: looping, origin: 100)
            for elapsed in 0..<40 {
                let at = 100 + (Int64(elapsed) * 44_100 + 23) / 24   // the first sample of the elapsed frame
                let expected = pictureFrame(entry: entry, range: 2...9, looping: looping, after: elapsed)
                XCTAssertEqual(cue.frame(at: at), expected, "entry \(entry) looping \(looping) after \(elapsed)")
                if at > 100 {
                    XCTAssertEqual(cue.frame(at: at - 1),
                                   pictureFrame(entry: entry, range: 2...9, looping: looping, after: elapsed - 1),
                                   "the sample before belongs to the frame before")
                }
            }
        }
    }

    func testAClipInsideTheRangeIsHeardOncePerPassAtItsPlace() {
        let cue = cue(range: 0...9)
        let clip = span(at: 4_000, length: 2_000)   // frame 2, one frame long
        let parts = cue.parts(of: [clip], from: 0, to: 3 * 20_000)
        XCTAssertEqual(parts.map(\.pass), [0, 1, 2])
        XCTAssertEqual(parts.map(\.span.timelineStart), [4_000, 24_000, 44_000])
        XCTAssertEqual(parts.map(\.span.sourceStart), [1_000, 1_000, 1_000])
        XCTAssertEqual(parts.map(\.span.length), [2_000, 2_000, 2_000])
        XCTAssertTrue(parts.allSatisfy { $0.span.seamIn == 0 && $0.span.seamOut == 0 }, "a clip not cut has no seam")
    }

    /// **The seam crossfades**: a clip running across the loop's end plays on `seamFade` past it, ramping out,
    /// while the clip that is cut by the loop's start ramps in over the same samples.
    func testAClipAcrossTheLoopEndCrossfadesIntoTheLoopStart() {
        let cue = cue(range: 0...9)   // 20 000 samples a pass
        let fade = cue.seamFade
        XCTAssertEqual(fade, 240, "5 ms at 48 kHz")
        let clip = span(at: 0, length: 40_000)   // runs from frame 0 past the end
        let parts = cue.parts(of: [clip], from: 0, to: 40_000)
        XCTAssertEqual(parts.count, 2)
        let (out, into) = (parts[0].span, parts[1].span)
        XCTAssertEqual(out.timelineStart, 0)
        XCTAssertEqual(out.length, 20_000 + fade, "plays on past the seam")
        XCTAssertEqual(out.seamOut, fade)
        XCTAssertEqual(out.level(atOffset: 19_999), 1, accuracy: 0.01, "full level up to the seam")
        XCTAssertEqual(out.level(atOffset: 20_000 + fade - 1), 0, "silent at the end of the crossfade")
        XCTAssertEqual(into.timelineStart, 20_000)
        XCTAssertEqual(into.seamIn, 0, "the clip begins at the loop start: not cut, not ramped")
        for offset: Int64 in [0, 60, 120, 239] {
            XCTAssertEqual(out.level(atOffset: 20_000 + offset) + Float(offset) / Float(fade), 1, accuracy: 0.01,
                           "the tail ramps out as a head cut at the seam ramps in: a linear crossfade")
        }
    }

    func testAClipCutByTheLoopStartRampsIn() {
        let cue = cue(range: 2...9)
        let clip = span(at: 0, length: 10 * 2_000)   // from frame 0: begins before the loop
        let parts = cue.parts(of: [clip], from: 0, to: 30_000)
        let second = parts.first { $0.pass == 1 }!.span
        XCTAssertEqual(second.timelineStart, 20_000, "pass 1 starts after frames 0–9")
        XCTAssertEqual(second.sourceStart, 1_000 + 4_000, "frame 2 of the clip")
        XCTAssertEqual(second.seamIn, cue.seamFade)
        XCTAssertEqual(second.level(atOffset: 0), 0, "the cut head ramps in from silence")
    }

    func testPlayStartingInsideAClipRampsIn() {
        let cue = cue(entry: 3, range: 0...9, looping: false)
        let parts = cue.parts(of: [span(at: 0, length: 20_000)], from: 0, to: 100_000)
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts[0].span.sourceStart, 1_000 + 6_000)
        XCTAssertEqual(parts[0].span.seamIn, cue.seamFade)
        XCTAssertEqual(parts[0].span.seamOut, 0, "not looping: nothing follows the end")
        XCTAssertEqual(parts[0].span.length, 14_000)
    }

    /// A part keeps the whole clip's fades: the head fade is read at the part's place in the clip.
    func testAPartKeepsTheWholeClipsFades() {
        let clip = span(at: 0, length: 1_000, fadeIn: 400, fadeOut: 400)
        let part = clip.part(100..<900, at: 0, id: UUID())
        XCTAssertEqual(part.level(atOffset: 0), clip.level(atOffset: 100))
        XCTAssertEqual(part.level(atOffset: 799), clip.level(atOffset: 899))
        XCTAssertEqual(part.level(atOffset: 400), clip.level(atOffset: 500))
    }

    func testACueThatDoesNotLoopEndsAfterItsFirstPass() {
        let cue = cue(entry: 5, range: 0...9, looping: false)
        // Frames 5–9 are five frames of device time from the origin.
        XCTAssertEqual(cue.pass(at: 5 * 2_000 - 1), 0)
        XCTAssertEqual(cue.frame(at: 5 * 2_000 - 1), 9)
        XCTAssertNil(cue.pass(at: 5 * 2_000), "past frame 9: playback has stopped")
        XCTAssertNil(cue.frame(at: 5 * 2_000))
        XCTAssertEqual(cue.parts(of: [span(at: 0, length: 20_000)], from: 0, to: 1_000_000).count, 1)
    }

    func testFromPastTheEndOneFrameThenTheLoopStart() {
        let cue = cue(entry: 12, range: 2...9)
        XCTAssertEqual(cue.frame(at: 0), 12)
        XCTAssertEqual(cue.frame(at: 2_000), 2)
        XCTAssertEqual(cue.start(ofPass: 1), 2_000)
    }
}
