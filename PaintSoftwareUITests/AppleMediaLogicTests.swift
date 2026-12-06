import XCTest
import AVFoundation

/// **The media seam's Apple answers against real files and the real device** — FILM_AND_SOUND.md §5, F2.
///
/// The logic tier tests the sound core with fakes (`SoundMediaFakes.swift`); this class is where the fakes'
/// promises are held to what `Platform/` actually does: a bundled 1 s, 44.1 kHz mono 440 Hz sine at half scale
/// (`Fixtures/sound-sine440-1s.wav`, 16-bit, and the same encoded as AAC in `.m4a`) decodes to its length and
/// its samples at the device's rates, and a movie written with sound reads back through `AVAssetReader` with
/// every frame and its sound's full length.
final class AppleMediaLogicTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppleMediaLogicTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - AppleSoundDecoder

    /// **The wav at its own rate is the sine itself**: 44 100 frames, every one within 16-bit quantisation
    /// (1/32 768) of `0.5 · sin(2π · 440 · i / 44 100)`. Exact enough that a frame read one place off, or a
    /// gain applied twice, fails here.
    func testAWavDecodesAtItsOwnRateToItsLengthAndItsSamples() throws {
        let source = try AppleSoundDecoder().open(try fixture("wav"), as: SoundFormat(sampleRate: 44_100, channels: 1))
        XCTAssertEqual(source.sourceFormat, SoundFormat(sampleRate: 44_100, channels: 1))
        XCTAssertEqual(source.frameCount, 44_100, "One second at 44.1 kHz.")
        let samples = try readAll(source)
        XCTAssertEqual(samples.count, 44_100, "Every frame is read, and none past the end.")
        guard samples.count == 44_100 else { return }
        for (index, sample) in samples.enumerated() {
            XCTAssertEqual(sample, Self.sine(index, rate: 44_100), accuracy: 1.0 / 32_768 + 1e-6,
                           "Frame \(index) is the fixture's sample.")
        }
    }

    /// **Converted to the device's format**: the same second is 48 000 frames at 48 kHz, the mono file is heard
    /// in both ears (not the left alone), and the resampled wave is still the 440 Hz sine.
    func testAWavDecodesToTheDevicesRateAndChannels() throws {
        let format = SoundFormat(sampleRate: 48_000, channels: 2)
        let source = try AppleSoundDecoder().open(try fixture("wav"), as: format)
        XCTAssertEqual(source.format, format)
        XCTAssertEqual(source.sourceFormat, SoundFormat(sampleRate: 44_100, channels: 1),
                       "The file's own format is reported as it is.")
        XCTAssertEqual(source.frameCount, 48_000, "One second at 48 kHz.")
        let samples = try readAll(source)
        XCTAssertEqual(samples.count, 48_000 * 2)
        guard samples.count == 48_000 * 2 else { return }
        for frame in 0..<48_000 {
            XCTAssertEqual(samples[frame * 2], samples[frame * 2 + 1], "Frame \(frame): mono plays in both ears.")
            if frame > 64, frame < 48_000 - 64 {
                XCTAssertEqual(samples[frame * 2], Self.sine(frame, rate: 48_000), accuracy: 1e-3,
                               "Frame \(frame) is the sine resampled.")
            }
        }
    }

    /// **AAC decodes to the same second**: the encoder's 2 112 priming frames and its padding are dropped, so
    /// the length is one second and the wave lines up with the sine (lossy, so within 0.05 of half scale).
    func testAnM4aDecodesToItsLengthWithItsPrimingDropped() throws {
        let source = try AppleSoundDecoder().open(try fixture("m4a"), as: SoundFormat(sampleRate: 48_000, channels: 2))
        XCTAssertEqual(source.sourceFormat, SoundFormat(sampleRate: 44_100, channels: 1))
        XCTAssertEqual(source.frameCount, 48_000, "One second at 48 kHz, priming and padding excluded.")
        let samples = try readAll(source)
        XCTAssertEqual(samples.count, 48_000 * 2)
        guard samples.count == 48_000 * 2 else { return }
        var energy = 0.0
        for frame in 2_000..<46_000 {
            XCTAssertEqual(samples[frame * 2], Self.sine(frame, rate: 48_000), accuracy: 0.05,
                           "Frame \(frame) is the sine, in time.")
            energy += Double(samples[frame * 2] * samples[frame * 2])
        }
        XCTAssertEqual(sqrt(energy / 44_000), 0.5 / 2.0.squareRoot(), accuracy: 0.01, "Half-scale sine RMS.")
    }

    /// **A read from anywhere** — the planner tops up from where a clip starts, not only from the file's head —
    /// gives the frames a sequential read gives at the same place.
    func testAReadFromTheMiddleIsTheSameFramesAsASequentialRead() throws {
        let format = SoundFormat(sampleRate: 44_100, channels: 1)
        let whole = try readAll(try AppleSoundDecoder().open(try fixture("wav"), as: format))
        let source = try AppleSoundDecoder().open(try fixture("wav"), as: format)
        var first = [Float](repeating: 0, count: 100)
        _ = try first.withUnsafeMutableBufferPointer { try source.read(from: 0, count: 100, into: $0.baseAddress!) }
        var middle = [Float](repeating: .nan, count: 300)
        let read = try middle.withUnsafeMutableBufferPointer {
            try source.read(from: 30_000, count: 300, into: $0.baseAddress!)
        }
        XCTAssertEqual(read, 300)
        XCTAssertEqual(middle, Array(whole[30_000..<30_300]), "A seek lands on the frame it names.")
        var tail = [Float](repeating: .nan, count: 500)
        let last = try tail.withUnsafeMutableBufferPointer {
            try source.read(from: 44_000, count: 500, into: $0.baseAddress!)
        }
        XCTAssertEqual(last, 100, "A read past the end returns only what exists.")
    }

    /// A file that is not there, or not sound, is said to be unreadable — never read as silence.
    func testAFileThatIsNotSoundIsUnreadable() throws {
        let missing = directory.appendingPathComponent("missing.wav")
        XCTAssertThrowsError(try AppleSoundDecoder().open(missing, as: SoundFormat(sampleRate: 48_000, channels: 2))) {
            XCTAssertEqual($0 as? SoundDecodeFailure, .unreadable("missing.wav"))
        }
        let text = directory.appendingPathComponent("notes.m4a")
        try Data("not sound".utf8).write(to: text)
        XCTAssertThrowsError(try AppleSoundDecoder().open(text, as: SoundFormat(sampleRate: 48_000, channels: 2))) {
            XCTAssertEqual($0 as? SoundDecodeFailure, .unreadable("notes.m4a"))
        }
    }

    // MARK: - AppleMovieWriter

    /// **A movie with sound round-trips**: 24 frames at 24 fps with a 440 Hz sine under them, appended frame by
    /// frame with each frame's 2 000 samples beside it (the order §4.5's offline mix will use), reads back as 24
    /// frames and one second of sound — within one frame — that is still the sine.
    func testAMovieWithSoundReadsBackEveryFrameAndItsSound() async throws {
        let url = directory.appendingPathComponent("sound.mp4")
        let rate = 24, sampleRate = 48_000, side = 32
        let writer = AppleMovieWriter()
        try writer.begin(writingTo: url, format: MovieFormat(width: side, height: side, frameRate: rate,
                                                             sound: SoundFormat(sampleRate: sampleRate, channels: 2)))
        let perFrame = sampleRate / rate
        for index in 0..<rate {
            try writer.appendFrame(CanvasFixture.greyDecodedFrame(UInt8(40 + index * 8), side: side),
                                   at: index)
            var sound = [Float](repeating: 0, count: perFrame * 2)
            for frame in 0..<perFrame {
                let sample = Self.sine(index * perFrame + frame, rate: sampleRate) / 2
                sound[frame * 2] = sample
                sound[frame * 2 + 1] = sample
            }
            try sound.withUnsafeBufferPointer {
                try writer.appendSound($0.baseAddress!, frames: perFrame, at: Int64(index * perFrame))
            }
        }
        try writer.finish()

        let asset = AVURLAsset(url: url)
        let reader = try AVAssetReader(asset: asset)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let soundTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let soundTrack = try XCTUnwrap(soundTracks.first, "The movie carries a sound track.")
        let video = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        let sound = AVAssetReaderTrackOutput(track: soundTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2])
        reader.add(video)
        reader.add(sound)
        XCTAssertTrue(reader.startReading())
        var frames = 0
        while video.copyNextSampleBuffer() != nil { frames += 1 }
        var decoded: [Float] = []
        var soundEnd = CMTime.zero
        while let buffer = sound.copyNextSampleBuffer() {
            soundEnd = CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(buffer), CMSampleBufferGetDuration(buffer))
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var floats = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
            floats.withUnsafeMutableBytes {
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            decoded += floats
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertEqual(frames, rate, "Every frame is in the movie.")
        guard decoded.count >= 44_000 else { return XCTFail("The sound track is too short to read.") }
        let seconds = Double(decoded.count / 2) / Double(sampleRate)
        XCTAssertEqual(seconds, 1.0, accuracy: 1.0 / Double(rate), "The sound lasts as long as the picture.")
        XCTAssertEqual(soundEnd.seconds, 1.0, accuracy: 1.0 / Double(rate),
                       "The sound ends with the picture: it is timed by sample count at its own rate.")
        let pictureRange = try await videoTrack.load(.timeRange)
        let soundRange = try await soundTrack.load(.timeRange)
        XCTAssertEqual(pictureRange.duration.seconds, 1.0, accuracy: 1e-9,
                       "24 frames at 24 fps are exactly one second: frame i is at i / 24.")
        XCTAssertEqual(soundRange.duration.seconds, pictureRange.duration.seconds, accuracy: 1.0 / Double(rate),
                       "The sound track is as long as the picture, within one frame.")
        let energy = stride(from: 4_000, to: 44_000, by: 2).reduce(0.0) { $0 + Double(decoded[$1] * decoded[$1]) }
        XCTAssertEqual(sqrt(energy / 20_000), 0.25 / 2.0.squareRoot(), accuracy: 0.02,
                       "The sound is the sine that was written, not silence.")
    }

    // MARK: - AppleSoundOutput

    /// **The device pulls and its clock runs**: the format is read from the hardware, the render block is
    /// called, and the presented sample time — the clock §4.2 drives the picture with — exists only while
    /// started and moves forward.
    func testTheSoundDevicePullsAndItsClockRunsOnlyWhileStarted() throws {
        let output = AppleSoundOutput()
        XCTAssertGreaterThan(output.format.sampleRate, 0, "The rate is read from the hardware.")
        XCTAssertGreaterThan(output.format.channels, 0)
        XCTAssertGreaterThan(output.maximumFramesPerRender, 0)
        XCTAssertNil(output.presentedSampleTime, "No clock while stopped.")
        let pulled = Pulled()
        let channels = output.format.channels
        try output.start { frames, samples in
            samples.update(repeating: 0, count: frames * channels)
            pulled.add(frames)
        }
        defer { output.stop() }
        let tenth = Int64(output.format.sampleRate / 10)
        let deadline = Date().addingTimeInterval(5)
        while (output.presentedSampleTime ?? 0) < tenth, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        let first = try XCTUnwrap(output.presentedSampleTime, "The clock runs while started.")
        XCTAssertGreaterThanOrEqual(first, tenth, "A tenth of a second has reached the listener.")
        XCTAssertGreaterThanOrEqual(pulled.total, first, "Nothing is presented that was not rendered.")
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertGreaterThan(try XCTUnwrap(output.presentedSampleTime), first, "The clock moves forward.")
        output.stop()
        XCTAssertNil(output.presentedSampleTime, "No clock once stopped.")
    }

    // MARK: -

    private final class Pulled: @unchecked Sendable {
        private let lock = NSLock()
        private var frames: Int64 = 0
        func add(_ count: Int) { lock.lock(); frames += Int64(count); lock.unlock() }
        var total: Int64 { lock.lock(); defer { lock.unlock() }; return frames }
    }

    private static func sine(_ index: Int, rate: Int) -> Float {
        Float(0.5 * sin(2 * Double.pi * 440 * Double(index) / Double(rate)))
    }

    private func fixture(_ pathExtension: String) throws -> URL {
        try XCTUnwrap(Bundle(for: AppleMediaLogicTests.self).url(forResource: "sound-sine440-1s",
                                                                 withExtension: pathExtension),
                      "The fixture must be in the test bundle's resources (project.pbxproj)")
    }

    /// Every frame of `source`, read in uneven pieces as a planner would.
    private func readAll(_ source: any SoundSource) throws -> [Float] {
        let channels = source.format.channels
        var samples = [Float](repeating: .nan, count: Int(source.frameCount) * channels + 4_096 * channels)
        var done = 0
        while true {
            let read = try samples.withUnsafeMutableBufferPointer {
                try source.read(from: Int64(done), count: 1_000 + done % 7, into: $0.baseAddress! + done * channels)
            }
            if read == 0 { break }
            done += read
        }
        return Array(samples[0..<(done * channels)])
    }
}
