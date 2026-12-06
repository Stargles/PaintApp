import AVFoundation
import Foundation

/// **`SoundDecoder` on Apple platforms**: `AVAudioFile` reads the file (mp3, m4a/aac, wav, aiff, caf) and
/// `AVAudioConverter` turns it into the output's rate and channel count, interleaved float — so the engine
/// never sees a file's own format past `sourceFormat` (FILM_AND_SOUND.md §5).
nonisolated struct AppleSoundDecoder: SoundDecoder {
    func open(_ file: URL, as format: SoundFormat) throws -> any SoundSource {
        try AppleSoundSource(file, as: format)
    }
}

/// **One open sound file.** Read on a decode-ahead worker (R1 playing, R2 parked), one reader at a time —
/// never on the device's thread, so allocating here is allowed.
///
/// Reads are usually sequential (the planner tops a ring up from where it stopped), so the converter keeps its
/// resampler state between them; a read from anywhere else seeks the file and starts the converter afresh.
nonisolated final class AppleSoundSource: SoundSource {
    let sourceFormat: SoundFormat
    let format: SoundFormat
    let frameCount: Int64

    private let feed: Feed
    private let converter: AVAudioConverter
    private let output: AVAudioFormat
    /// The output frame the next sequential read starts at.
    private var position: Int64 = 0

    init(_ url: URL, as format: SoundFormat) throws {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) }
        catch { throw SoundDecodeFailure.unreadable(url.lastPathComponent) }
        let processing = file.processingFormat
        let fileRate = Int(processing.sampleRate.rounded())
        guard fileRate > 0, processing.channelCount > 0, format.sampleRate > 0, format.channels > 0,
              let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(format.sampleRate),
                                         channels: AVAudioChannelCount(format.channels), interleaved: true),
              let converter = AVAudioConverter(from: processing, to: output),
              let input = AVAudioPCMBuffer(pcmFormat: processing, frameCapacity: Feed.chunk) else {
            throw SoundDecodeFailure.unsupportedFormat(url.lastPathComponent)
        }
        // Mono is heard in both ears, not only the left.
        if processing.channelCount == 1, format.channels > 1 {
            converter.channelMap = [NSNumber](repeating: 0, count: format.channels)
        }
        sourceFormat = SoundFormat(sampleRate: fileRate, channels: Int(processing.channelCount))
        self.format = format
        feed = Feed(file: file, input: input)
        self.converter = converter
        self.output = output
        // Exact: the file's length at the output's rate, rounded to the nearest frame.
        let length = Int64(file.length)
        frameCount = (length * Int64(format.sampleRate) + Int64(fileRate) / 2) / Int64(fileRate)
    }

    func read(from start: Int64, count: Int, into samples: UnsafeMutablePointer<Float>) throws -> Int {
        let wanted = Int(max(0, min(Int64(count), frameCount - start)))
        guard wanted > 0 else { return 0 }
        if start != position { seek(to: start) }

        var done = 0
        let feed = self.feed
        while done < wanted {
            guard let block = AVAudioPCMBuffer(pcmFormat: output,
                                               frameCapacity: AVAudioFrameCount(wanted - done)) else {
                throw SoundDecodeFailure.unsupportedFormat(feed.file.url.lastPathComponent)
            }
            var conversionError: NSError?
            let status = converter.convert(to: block, error: &conversionError) { _, inputStatus in
                feed.next(inputStatus)
            }
            if status == .error || conversionError != nil || feed.failed {
                throw SoundDecodeFailure.unreadable(feed.file.url.lastPathComponent)
            }
            let got = Int(block.frameLength)
            if got > 0, let data = block.floatChannelData?[0] {
                (samples + done * format.channels).update(from: data, count: got * format.channels)
                done += got
            }
            if status == .endOfStream || got == 0 { break }
        }
        position = start + Int64(done)
        return done
    }

    /// Moves the file to the source frame under output frame `start` and forgets the resampler's history.
    private func seek(to start: Int64) {
        converter.reset()
        feed.drained = false
        feed.file.framePosition = start * Int64(sourceFormat.sampleRate) / Int64(format.sampleRate)
        position = start
    }

    /// **The converter's input**: the file, read a chunk per pull. Its own object because the converter's
    /// input block is `@Sendable`; it is only ever called synchronously inside `convert`, on the reader's thread.
    private final class Feed: @unchecked Sendable {
        /// File frames handed to the converter per pull.
        static let chunk: AVAudioFrameCount = 4096

        let file: AVAudioFile
        let input: AVAudioPCMBuffer
        /// The file has handed the converter its last frame since the last seek.
        var drained = false
        /// The file refused a read: the converter is told the stream ended and the reader throws.
        var failed = false

        init(file: AVAudioFile, input: AVAudioPCMBuffer) {
            self.file = file
            self.input = input
        }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            failed = false
            // Checked first: `AVAudioFile` throws, rather than reading nothing, at its end.
            if !drained, file.framePosition < file.length {
                do { try file.read(into: input, frameCount: Self.chunk) }
                catch { failed = true }
                drained = failed || input.frameLength == 0
            } else {
                drained = true
            }
            guard !drained else {
                status.pointee = .endOfStream
                return nil
            }
            status.pointee = .haveData
            return input
        }
    }
}
