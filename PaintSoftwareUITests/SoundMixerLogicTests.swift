import XCTest

/// FILM_AND_SOUND.md §4.2/§4.5: the mixer's sums, levels, fades and clip edges, to the sample.
final class SoundMixerLogicTests: XCTestCase {

    /// Voices hold their rings unretained, so the fixture owns them for as long as it mixes.
    private final class Fixture {
        let channels: Int
        let mixer: SoundMixer
        private(set) var rings: [SoundRing] = []
        var voices: [SoundVoice] = []

        init(channels: Int = 1, maximumFrames: Int = 512) {
            self.channels = channels
            mixer = SoundMixer(channels: channels, maximumFrames: maximumFrames)
        }

        /// A clip whose ring holds `samples` (interleaved) from clip offset `cursor`.
        @discardableResult
        func add(_ span: SoundSpan, samples: [Float], cursor: Int64 = 0, capacity: Int = 0) -> SoundRing {
            let ring = SoundRing(minimumCapacity: max(samples.count, capacity))
            write(samples, to: ring)
            rings.append(ring)
            voices.append(SoundVoice(span: span, ring: ring, cursor: cursor, channels: channels))
            return ring
        }

        func write(_ samples: [Float], to ring: SoundRing) {
            samples.withUnsafeBufferPointer { _ = ring.write($0.baseAddress!, count: $0.count) }
        }

        func render(from start: Int64, frames: Int) -> (samples: [Float], underrun: Int) {
            var out = [Float](repeating: .nan, count: frames * channels)
            let underrun = out.withUnsafeMutableBufferPointer { output in
                voices.withUnsafeBufferPointer { voices in
                    mixer.render(at: start, frames: frames, into: output.baseAddress!, voices: voices)
                }
            }
            return (out, underrun)
        }
    }

    private func span(at start: Int64, length: Int64, fadeIn: Int64 = 0, fadeOut: Int64 = 0,
                      gain: Float = 1) -> SoundSpan {
        SoundSpan(id: UUID(), timelineStart: start, sourceStart: 0, length: length, fadeIn: fadeIn, fadeOut: fadeOut,
                  gain: gain)
    }

    func testOneClipPlaysItsSamplesUnchanged() {
        let fixture = Fixture()
        fixture.add(span(at: 0, length: 4), samples: [0.1, -0.2, 0.3, -0.4])
        XCTAssertEqual(fixture.render(from: 0, frames: 4).samples, [0.1, -0.2, 0.3, -0.4])
    }

    func testOverlappingClipsSum() {
        let fixture = Fixture()
        fixture.add(span(at: 0, length: 4), samples: [0.25, 0.25, 0.25, 0.25])
        fixture.add(span(at: 2, length: 4), samples: [0.5, 0.5, 0.5, 0.5])
        XCTAssertEqual(fixture.render(from: 0, frames: 6).samples, [0.25, 0.25, 0.75, 0.75, 0.5, 0.5])
    }

    func testTheSumIsClippedToFullScale() {
        let fixture = Fixture()
        fixture.add(span(at: 0, length: 3), samples: [0.75, -0.75, 0.5])
        fixture.add(span(at: 0, length: 3), samples: [0.5, -0.5, 0.25])
        XCTAssertEqual(fixture.render(from: 0, frames: 3).samples, [1, -1, 0.75])
    }

    func testGainScalesEverySampleOfEveryChannel() {
        let fixture = Fixture(channels: 2)
        fixture.add(span(at: 0, length: 2, gain: 0.5), samples: [0.5, -1, 0.25, 1])
        XCTAssertEqual(fixture.render(from: 0, frames: 2).samples, [0.25, -0.5, 0.125, 0.5])
    }

    func testAClipStartsOnItsExactSample() {
        let fixture = Fixture(channels: 2)
        fixture.add(span(at: 37, length: 2), samples: [0.5, -0.5, 0.25, -0.25])
        let out = fixture.render(from: 0, frames: 64).samples
        XCTAssertEqual(Array(out[72..<78]), [0, 0, 0.5, -0.5, 0.25, -0.25], "frame 36 is silent, frame 37 is the first")
        XCTAssertEqual(out.filter { $0 != 0 }.count, 4)
    }

    func testAClipEndsOnItsExactSample() {
        let fixture = Fixture()
        fixture.add(span(at: 10, length: 3), samples: [0.5, 0.5, 0.5, 0.5, 0.5])
        let out = fixture.render(from: 8, frames: 8).samples
        XCTAssertEqual(out, [0, 0, 0.5, 0.5, 0.5, 0, 0, 0], "sample 13 is past the clip although the ring has more")
    }

    func testAClipAcrossTwoBlocksIsContinuous() {
        let fixture = Fixture()
        fixture.add(span(at: 3, length: 4), samples: [0.1, 0.2, 0.3, 0.4])
        XCTAssertEqual(fixture.render(from: 0, frames: 5).samples, [0, 0, 0, 0.1, 0.2])
        XCTAssertEqual(fixture.render(from: 5, frames: 5).samples, [0.3, 0.4, 0, 0, 0])
    }

    func testFadeInRampsUpFromSilence() {
        let fixture = Fixture()
        fixture.add(span(at: 0, length: 6, fadeIn: 4), samples: Array(repeating: 1, count: 6))
        XCTAssertEqual(fixture.render(from: 0, frames: 6).samples, [0, 0.25, 0.5, 0.75, 1, 1])
    }

    func testFadeOutRampsDownToSilence() {
        let fixture = Fixture()
        fixture.add(span(at: 0, length: 6, fadeOut: 4), samples: Array(repeating: 1, count: 6))
        XCTAssertEqual(fixture.render(from: 0, frames: 6).samples, [1, 1, 0.75, 0.5, 0.25, 0])
    }

    func testOverlappingFadesTakeTheLowerRampTimesTheGain() {
        let fixture = Fixture()
        fixture.add(span(at: 0, length: 5, fadeIn: 4, fadeOut: 4, gain: 0.5), samples: Array(repeating: 1, count: 5))
        XCTAssertEqual(fixture.render(from: 0, frames: 5).samples, [0, 0.125, 0.25, 0.125, 0])
    }

    func testTheMixDoesNotDependOnHowItIsCutIntoBlocks() {
        func mix(maximumFrames: Int, block: Int) -> [Float] {
            let fixture = Fixture(channels: 2, maximumFrames: maximumFrames)
            let a = (0..<200).map { Float($0 % 17) / 20 - 0.4 }
            let b = (0..<160).map { Float($0 % 11) / 15 - 0.3 }
            fixture.add(span(at: 13, length: 100, fadeIn: 9, fadeOut: 21, gain: 0.8), samples: a)
            fixture.add(span(at: 70, length: 80, fadeIn: 30, gain: 1.3), samples: b)
            var out: [Float] = []
            var at: Int64 = 0
            while at < 170 {
                let frames = min(block, Int(170 - at))
                out += fixture.render(from: at, frames: frames).samples
                at += Int64(frames)
            }
            return out
        }
        let whole = mix(maximumFrames: 512, block: 170)
        XCTAssertEqual(mix(maximumFrames: 512, block: 7), whole)
        XCTAssertEqual(mix(maximumFrames: 5, block: 170), whole, "a request past the buffer is mixed in pieces")
        XCTAssertGreaterThan(whole.filter { $0 != 0 }.count, 200, "the fixture mixes sound, not silence")
    }

    func testAnUnderrunIsSilenceAndTheLateSamplesAreDropped() {
        let fixture = Fixture()
        let source = (0..<40).map { Float($0) / 64 }
        let ring = fixture.add(span(at: 0, length: 40), samples: Array(source[0..<10]), capacity: 40)
        let first = fixture.render(from: 0, frames: 20)
        XCTAssertEqual(first.underrun, 10)
        XCTAssertEqual(first.samples, Array(source[0..<10]) + Array(repeating: 0, count: 10))
        fixture.write(Array(source[10..<30]), to: ring)
        let second = fixture.render(from: 20, frames: 20)
        XCTAssertEqual(second.underrun, 10, "frames 30–39 never arrived")
        XCTAssertEqual(second.samples, Array(source[20..<30]) + Array(repeating: 0, count: 10),
                       "frames 10–19 arrived late and are dropped; sound stays on its samples")
    }

    func testAVoiceStartedMidClipSkipsToThePlayhead() {
        let fixture = Fixture()
        let source = (0..<16).map { Float($0) / 16 }
        fixture.add(span(at: 100, length: 16), samples: source)
        let out = fixture.render(from: 110, frames: 6)
        XCTAssertEqual(out.samples, Array(source[10..<16]))
        XCTAssertEqual(out.underrun, 0)
    }

    func testADecodeThatStartsMidClipPlaysFromItsCursor() {
        let fixture = Fixture()
        let source = (0..<16).map { Float($0) / 16 }
        fixture.add(span(at: 100, length: 16), samples: Array(source[8..<16]), cursor: 8)
        XCTAssertEqual(fixture.render(from: 108, frames: 8).samples, Array(source[8..<16]))
    }
}
