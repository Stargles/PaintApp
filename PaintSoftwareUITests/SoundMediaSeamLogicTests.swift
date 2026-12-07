import XCTest

/// FILM_AND_SOUND.md §4.2/§5: the sound core end to end through the media seam's protocols, answered by
/// fakes — planner → decoder → ring → mixer → device, and the mixer offline into a movie.
final class SoundMediaSeamLogicTests: XCTestCase {
    /// What F3's transport will be, reduced to the render callback: the timeline sample it is at, and the
    /// voices it mixes.
    private final class Transport: @unchecked Sendable {
        let mixer: SoundMixer
        var voices: [SoundVoice]
        var rendered: Int64 = 0

        init(mixer: SoundMixer, voices: [SoundVoice]) {
            self.mixer = mixer
            self.voices = voices
        }

        func render(_ frames: Int, into samples: UnsafeMutablePointer<Float>) {
            _ = voices.withUnsafeBufferPointer {
                mixer.render(at: rendered, frames: frames, into: samples, voices: $0)
            }
            rendered += Int64(frames)
        }
    }

    private let format = SoundFormat(sampleRate: 48_000, channels: 2)
    private let file = URL(fileURLWithPath: "/fixture/tone.wav")

    private var decoder: FakeSoundDecoder {
        FakeSoundDecoder(files: [file: (frames: 48_000, sample: { frame, channel in
            Float(frame % 1000) / 1000 * (channel == 0 ? 1 : -1)
        })])
    }

    /// Decodes what the planner asks for into `ring`, as a decode-ahead job will (F3).
    private func decode(_ request: SoundDecodePlanner.Request, of span: SoundSpan, from source: any SoundSource,
                        into ring: SoundRing) throws {
        var buffer = [Float](repeating: 0, count: Int(request.offsets.count) * format.channels)
        let frames = try buffer.withUnsafeMutableBufferPointer {
            try source.read(from: span.sourceStart + request.offsets.lowerBound, count: Int(request.offsets.count),
                            into: $0.baseAddress!)
        }
        XCTAssertEqual(buffer.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: frames * format.channels) },
                       frames * format.channels)
    }

    func testAClipPlaysOnTheDeviceSampleForSampleFromItsFrame() throws {
        let clip = SoundClip(asset: SoundAssetID("tone.wav"), start: SourceTime(value: 1, timescale: 1),
                             sourceIn: SourceTime(value: 1, timescale: 4), sourceOut: SourceTime(value: 3, timescale: 4),
                             gain: 20 * log10(0.5))
        let span = clip.span(fps: 24, sampleRate: format.sampleRate, trackGain: 1)
        XCTAssertEqual(span.timelineStart, 2_000)
        let source = try decoder.open(file, as: format)
        let ring = SoundRing(minimumCapacity: SoundDecodePlanner.ringCapacity(sampleRate: format.sampleRate,
                                                                              channels: format.channels))
        let requests = SoundDecodePlanner.plan(spans: [span], playhead: 0, isPlaying: false, buffered: [],
                                               sampleRate: format.sampleRate, channels: format.channels)
        XCTAssertEqual(requests.map(\.offsets), [0..<24_000])
        try decode(requests[0], of: span, from: source, into: ring)

        let output = FakeSoundOutput(format: format, maximumFramesPerRender: 256, latencyFrames: 100)
        let transport = Transport(mixer: SoundMixer(channels: format.channels,
                                                    maximumFrames: output.maximumFramesPerRender),
                                  voices: [SoundVoice(span: span, ring: ring, channels: format.channels)])
        try withExtendedLifetime(ring) {
            try output.start { transport.render($0, into: $1) }
            for _ in 0..<12 { output.pull(256) }
        }
        XCTAssertEqual(output.presentedSampleTime, 12 * 256 - 100)
        let played = output.played
        XCTAssertEqual(Array(played[(1_999 * 2)..<(2_000 * 2)]), [0, 0], "frame 1 begins on sample 2 000")
        for frame in 2_000..<(12 * 256) {
            let sourceFrame = Int64(12_000 + frame - 2_000)
            XCTAssertEqual(played[frame * 2], 0.5 * Float(sourceFrame % 1000) / 1000, accuracy: 1e-6)
            XCTAssertEqual(played[frame * 2 + 1], -0.5 * Float(sourceFrame % 1000) / 1000, accuracy: 1e-6)
        }
    }

    func testPresentedTimeIsRenderedLessLatencyAndNilWhenStopped() throws {
        let output = FakeSoundOutput(format: format, maximumFramesPerRender: 512, latencyFrames: 7_200)
        XCTAssertNil(output.presentedSampleTime)
        try output.start { frames, samples in samples.update(repeating: 0, count: frames * 2) }
        output.pull(512)
        XCTAssertEqual(output.presentedSampleTime, 0, "still inside the latency")
        for _ in 0..<20 { output.pull(512) }
        XCTAssertEqual(output.presentedSampleTime, 21 * 512 - 7_200)
        XCTAssertEqual(output.outputLatency, 0.15, accuracy: 1e-12)
        var events: [SoundOutputEvent] = []
        output.onEvent = { events.append($0) }
        output.send(.interruptionBegan)
        output.stop()
        XCTAssertNil(output.presentedSampleTime)
        XCTAssertEqual(events, [.interruptionBegan])
    }

    func testAnUnreadableFileIsAFailureNotSilence() {
        XCTAssertThrowsError(try decoder.open(URL(fileURLWithPath: "/fixture/missing.wav"), as: format)) {
            XCTAssertEqual($0 as? SoundDecodeFailure, .unreadable("missing.wav"))
        }
    }

    func testTheOfflineMixWritesEverySampleOnceInOrder() throws {
        let ring = SoundRing(minimumCapacity: 4_800 * 2)
        let span = SoundSpan(id: UUID(), timelineStart: 1_000, sourceStart: 0, length: 4_800, fadeIn: 0, fadeOut: 0,
                             gain: 1)
        let source = try decoder.open(file, as: format)
        let request = SoundDecodePlanner.Request(clip: span.id, offsets: 0..<4_800, neededAt: 1_000, isPlaying: false,
                                                 bytes: 0)
        try decode(request, of: span, from: source, into: ring)
        let writer = FakeMovieWriter()
        try writer.begin(writingTo: URL(fileURLWithPath: "/fixture/film.mp4"),
                         format: MovieFormat(width: 64, height: 36, frameRate: 24, sound: format))
        let mixer = SoundMixer(channels: 2, maximumFrames: 1_024)
        let voices = [SoundVoice(span: span, ring: ring, channels: format.channels)]
        var block = [Float](repeating: 0, count: 1_024 * 2)
        let total: Int64 = 6 * 2_000   // six frames of 24 fps film
        var at: Int64 = 0
        try withExtendedLifetime(ring) {
            while at < total {
                let frames = Int(min(1_024, total - at))
                try block.withUnsafeMutableBufferPointer { out in
                    _ = voices.withUnsafeBufferPointer { mixer.render(at: at, frames: frames, into: out.baseAddress!, voices: $0) }
                    try writer.appendSound(out.baseAddress!, frames: frames, at: at)
                }
                at += Int64(frames)
            }
        }
        try writer.finish()
        XCTAssertEqual(writer.soundStarts, stride(from: 0, to: total, by: 1_024).map { $0 })
        XCTAssertEqual(writer.sound.count, Int(total) * 2)
        XCTAssertEqual(writer.sound[999 * 2], 0)
        XCTAssertEqual(writer.sound[1_001 * 2], 0.001, accuracy: 1e-7)
        XCTAssertEqual(writer.sound[(5_800 - 1) * 2 + 1], -Float(4_799 % 1000) / 1000, accuracy: 1e-7)
        XCTAssertEqual(writer.sound[5_800 * 2], 0, "the clip ends on its sample in the movie too")
        XCTAssertTrue(writer.finished)
    }
}
