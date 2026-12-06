import Foundation

/// **Test answers to the media seam's three protocols** (FILM_AND_SOUND.md §5) — the logic tier's stand-ins
/// for `Platform/`'s Apple answers, the way `VirtualExecutor` stands in for `AppleExecutor`.

/// A sound device whose clock the test moves: `pull` is one hardware callback.
final class FakeSoundOutput: SoundOutput {
    let format: SoundFormat
    let maximumFramesPerRender: Int
    let latencyFrames: Int64
    var onEvent: ((SoundOutputEvent) -> Void)?
    private var render: SoundRenderBlock?
    private var rendered: Int64 = 0
    /// Every sample the device has been given, in order.
    private(set) var played: [Float] = []

    init(format: SoundFormat, maximumFramesPerRender: Int, latencyFrames: Int64 = 0) {
        self.format = format
        self.maximumFramesPerRender = maximumFramesPerRender
        self.latencyFrames = latencyFrames
    }

    var outputLatency: Double { Double(latencyFrames) / Double(format.sampleRate) }

    var presentedSampleTime: Int64? { render == nil ? nil : max(0, rendered - latencyFrames) }

    func start(rendering: @escaping SoundRenderBlock) throws {
        render = rendering
        rendered = 0
    }

    func stop() { render = nil }

    /// One callback asking for `frames` frames.
    func pull(_ frames: Int) {
        guard let render else { return }
        var buffer = [Float](repeating: .nan, count: frames * format.channels)
        buffer.withUnsafeMutableBufferPointer { render(frames, $0.baseAddress!) }
        played += buffer
        rendered += Int64(frames)
    }

    func send(_ event: SoundOutputEvent) { onEvent?(event) }
}

/// A decoder over files that exist only in the test: each is a length and a sample generator.
struct FakeSoundDecoder: SoundDecoder {
    let files: [URL: (frames: Int64, sample: @Sendable (Int64, Int) -> Float)]

    func open(_ file: URL, as format: SoundFormat) throws -> any SoundSource {
        guard let entry = files[file] else { throw SoundDecodeFailure.unreadable(file.lastPathComponent) }
        return FakeSoundSource(format: format, frameCount: entry.frames, sample: entry.sample)
    }
}

final class FakeSoundSource: SoundSource {
    let format: SoundFormat
    let frameCount: Int64
    let sample: @Sendable (Int64, Int) -> Float
    var sourceFormat: SoundFormat { format }

    init(format: SoundFormat, frameCount: Int64, sample: @escaping @Sendable (Int64, Int) -> Float) {
        self.format = format
        self.frameCount = frameCount
        self.sample = sample
    }

    func read(from start: Int64, count: Int, into samples: UnsafeMutablePointer<Float>) throws -> Int {
        let n = Int(max(0, min(Int64(count), frameCount - start)))
        for frame in 0..<n {
            for channel in 0..<format.channels {
                samples[frame * format.channels + channel] = sample(start + Int64(frame), channel)
            }
        }
        return n
    }
}

/// A movie writer that keeps what it was given.
final class FakeMovieWriter: MovieWriter {
    private(set) var format: MovieFormat?
    private(set) var frameIndices: [Int] = []
    private(set) var sound: [Float] = []
    private(set) var soundStarts: [Int64] = []
    private(set) var finished = false

    func begin(writingTo url: URL, format: MovieFormat) throws { self.format = format }

    func appendFrame(_ frame: DecodedFrame, at index: Int) throws { frameIndices.append(index) }

    func appendSound(_ samples: UnsafePointer<Float>, frames: Int, at start: Int64) throws {
        soundStarts.append(start)
        sound += UnsafeBufferPointer(start: samples, count: frames * (format?.sound?.channels ?? 1))
    }

    func finish() throws { finished = true }
}
