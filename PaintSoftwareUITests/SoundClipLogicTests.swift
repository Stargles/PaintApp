import XCTest

/// FILM_AND_SOUND.md §2.3: a sound clip's rational times become samples exactly, and a track's mute, solo
/// and level decide what is heard.
final class SoundClipLogicTests: XCTestCase {
    private let asset = SoundAssetID("bang.wav")

    private func clip(start: SourceTime = .zero, sourceIn: SourceTime = .zero,
                      sourceOut: SourceTime = SourceTime(value: 1, timescale: 1), gain: Double = 0,
                      fadeIn: SourceTime = .zero, fadeOut: SourceTime = .zero) -> SoundClip {
        SoundClip(asset: asset, start: start, sourceIn: sourceIn, sourceOut: sourceOut, gain: gain,
                  fadeIn: fadeIn, fadeOut: fadeOut)
    }

    func testAClipOnAFrameStartsOnThatFramesFirstSample() {
        XCTAssertEqual(clip(start: SourceTime(value: 37, timescale: 1)).span(fps: 24, sampleRate: 48_000, trackGain: 1)
            .timelineStart, 74_000)
        XCTAssertEqual(clip(start: SourceTime(value: 1, timescale: 1)).span(fps: 30, sampleRate: 44_100, trackGain: 1)
            .timelineStart, 1_470)
        XCTAssertEqual(clip(start: SourceTime(value: 37, timescale: 1)).span(fps: 12, sampleRate: 48_000, trackGain: 1)
            .timelineStart, 148_000, "the same drawing at half the rate is twice as late in real time")
    }

    func testASubFrameStartBeginsOnTheFirstSampleAtOrAfterIt() {
        // Frame 37⅓ at 24 fps is 74 666.67 samples at 48 kHz.
        XCTAssertEqual(clip(start: SourceTime(value: 112, timescale: 3)).span(fps: 24, sampleRate: 48_000, trackGain: 1)
            .timelineStart, 74_667)
    }

    func testSourceTimesBecomeSamplesAtTheOutputRate() {
        let span = clip(sourceIn: SourceTime(value: 1, timescale: 2), sourceOut: SourceTime(value: 5, timescale: 4))
            .span(fps: 24, sampleRate: 48_000, trackGain: 1)
        XCTAssertEqual(span.sourceStart, 24_000)
        XCTAssertEqual(span.length, 36_000)
        XCTAssertEqual(span.timelineEnd, 36_000)
    }

    func testAFileSplitAtOneInstantPlaysEverySourceSampleOnce() {
        let cut = SourceTime(value: 1, timescale: 7)   // 6 857.14 samples at 48 kHz
        let head = clip(sourceIn: .zero, sourceOut: cut).span(fps: 24, sampleRate: 48_000, trackGain: 1)
        let tail = clip(sourceIn: cut, sourceOut: SourceTime(value: 1, timescale: 1))
            .span(fps: 24, sampleRate: 48_000, trackGain: 1)
        XCTAssertEqual(head.length, 6_858)
        XCTAssertEqual(tail.sourceStart, head.sourceStart + head.length)
        XCTAssertEqual(head.length + tail.length, 48_000)
    }

    func testFadesBecomeSamples() {
        let span = clip(fadeIn: SourceTime(value: 1, timescale: 100), fadeOut: SourceTime(value: 1, timescale: 4))
            .span(fps: 24, sampleRate: 48_000, trackGain: 1)
        XCTAssertEqual(span.fadeIn, 480)
        XCTAssertEqual(span.fadeOut, 12_000)
    }

    func testClipAndTrackLevelsMultiply() {
        XCTAssertEqual(SoundLevel.linear(dB: 0), 1)
        XCTAssertEqual(SoundLevel.linear(dB: -20), 0.1, accuracy: 1e-12)
        XCTAssertEqual(SoundLevel.linear(dB: 20 * log10(0.5)), 0.5, accuracy: 1e-12)
        XCTAssertEqual(clip(gain: -20).span(fps: 24, sampleRate: 48_000, trackGain: 0.5).gain, 0.05, accuracy: 1e-7)
    }

    func testMuteSilencesAndSoloSilencesTheOthers() {
        let plain = SoundTrack(name: "plain", volume: -20)
        let muted = SoundTrack(name: "muted", isMuted: true)
        XCTAssertEqual(SoundTrack.audibleGains([plain, muted])[0], 0.1, accuracy: 1e-12)
        XCTAssertEqual(SoundTrack.audibleGains([plain, muted])[1], 0)
        let solo = SoundTrack(name: "solo", isSolo: true)
        let soloMuted = SoundTrack(name: "solo muted", isMuted: true, isSolo: true)
        XCTAssertEqual(SoundTrack.audibleGains([plain, solo, soloMuted]), [0, 1, 0], "mute wins over solo")
    }

    func testSilentTracksContributeNoSpans() {
        let heard = SoundTrack(name: "heard", clips: [clip(), clip()])
        let muted = SoundTrack(name: "muted", isMuted: true, clips: [clip()])
        let spans = SoundTrack.spans([heard, muted], fps: 24, sampleRate: 48_000)
        XCTAssertEqual(spans.map(\.id), heard.clips.map(\.id))
    }

    func testAClipRoundTripsThroughJSON() throws {
        var attached = clip(start: SourceTime(value: 5, timescale: 2), gain: -3)
        attached.anchor = .attached(clip: UUID(), offset: SourceTime(value: 3, timescale: 1))
        let track = SoundTrack(name: "dialogue", volume: -1.5, isSolo: true, clips: [attached, clip()])
        let data = try JSONEncoder().encode(track)
        XCTAssertEqual(try JSONDecoder().decode(SoundTrack.self, from: data), track)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"asset\":\"bang.wav\""), "an asset is stored as its bare file name: \(json)")
    }
}
