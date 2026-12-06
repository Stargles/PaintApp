import AVFoundation
import Foundation

/// **`MovieWriter` on Apple platforms**: H.264 in `.mp4` through `AVAssetWriter`, with an AAC sound track when
/// the format has sound (FILM_AND_SOUND.md §4.5, §5; RENDER.md §3.9). It was `VideoFrameWriter`, in
/// `FrameExport.swift`, before the media seam.
///
/// **Not on main, ever.** Every append is canvas-area work — a row copy into a `CVPixelBuffer`, then the
/// encoder — so an export calls it from its own queue (SCHEDULER.md rule 2).
///
/// **It reports, never fakes**: when VideoToolbox refuses a size — and it will, well below the 16383² canvas
/// maximum — `begin` throws `couldNotStart` naming the size rather than writing a smaller movie (RENDER §2.12).
/// The container is H.264 because every phone, editor and web page reads it; it carries no alpha, so a frame
/// is written over black (`FrameExport.opaqueBGRA`).
nonisolated final class AppleMovieWriter: MovieWriter {

    /// How long one append may wait for the encoder to take data before the export is told it stalled.
    /// Generous: one 4K frame encodes in tens of milliseconds; this exists for an encoder that never answers.
    var deadline: TimeInterval = 30

    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var sound: AVAssetWriterInput?
    private var soundDescription: CMAudioFormatDescription?
    private var format: MovieFormat?
    private var appended = 0

    /// How many frames have been written.
    var frameCount: Int { appended }

    init() {}

    func begin(writingTo url: URL, format: MovieFormat) throws {
        let refused = "The encoder refused a \(format.width)×\(format.height) movie."
        try? FileManager.default.removeItem(at: url)
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: url, fileType: .mp4) }
        catch { throw MovieWriteFailure.couldNotStart(error.localizedDescription) }

        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: format.width,
            AVVideoHeightKey: format.height
        ])
        // False, and it must be: a file-to-file write has no clock in it. Real-time mode lets the encoder
        // drop frames to keep up, which for an export is data loss.
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: format.width,
            kCVPixelBufferHeightKey as String: format.height
        ])
        guard writer.canAdd(video) else { throw MovieWriteFailure.couldNotStart(refused) }
        writer.add(video)

        if let soundFormat = format.sound {
            let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: soundFormat.sampleRate,
                AVNumberOfChannelsKey: soundFormat.channels,
                AVEncoderBitRateKey: 64_000 * soundFormat.channels
            ])
            sound.expectsMediaDataInRealTime = false
            guard writer.canAdd(sound) else {
                throw MovieWriteFailure.couldNotStart("The encoder refused \(soundFormat.channels)-channel sound "
                                                      + "at \(soundFormat.sampleRate) Hz.")
            }
            writer.add(sound)
            self.sound = sound
            soundDescription = try Self.floatDescription(soundFormat)
        }

        guard writer.startWriting() else {
            throw MovieWriteFailure.couldNotStart(writer.error?.localizedDescription ?? refused)
        }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.video = video
        self.adaptor = adaptor
        self.format = format
        appended = 0
    }

    /// Frame `index` is at `index / frameRate` seconds as an exact rational (`CMTime(value: index, timescale:
    /// frameRate)`), never a `Double`: at 24 fps a `Double` accumulates an error that shows as a movie one
    /// frame short on a long export.
    func appendFrame(_ frame: DecodedFrame, at index: Int) throws {
        guard let format, let video, let adaptor else { throw MovieWriteFailure.couldNotAppend(frame: index) }
        let expected = CGSize(width: format.width, height: format.height)
        let got = CGSize(width: frame.width, height: frame.height)
        guard got == expected, let opaque = FrameExport.opaqueBGRA(frame) else {
            throw MovieWriteFailure.wrongFrameSize(expected: expected, got: got)
        }
        guard let pool = adaptor.pixelBufferPool else { throw MovieWriteFailure.noPixelBuffer }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let pixelBuffer = buffer else { throw MovieWriteFailure.noPixelBuffer }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { throw MovieWriteFailure.noPixelBuffer }
        // Row by row: the pool's stride is aligned to whatever the hardware wants and is routinely wider than
        // `width * 4`, so one memcpy of the whole buffer shears the picture progressively down the frame.
        let destinationStride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        opaque.withUnsafeBytes { source in
            guard let src = source.bindMemory(to: UInt8.self).baseAddress else { return }
            let dst = base.assumingMemoryBound(to: UInt8.self)
            for y in 0..<frame.height {
                memcpy(dst + y * destinationStride, src + y * frame.bytesPerRow, frame.width * 4)
            }
        }

        try waitUntilReady(video)
        let time = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(format.frameRate))
        guard adaptor.append(pixelBuffer, withPresentationTime: time) else {
            throw MovieWriteFailure.couldNotAppend(frame: index)
        }
        appended += 1
    }

    /// Sample `start` is at `start / sampleRate` seconds, exact — sound is timed by sample count, never by
    /// accumulated seconds, so it cannot drift from the picture over an episode (§4.5).
    func appendSound(_ samples: UnsafePointer<Float>, frames: Int, at start: Int64) throws {
        guard let sound, let soundDescription, let soundFormat = format?.sound, frames > 0 else {
            throw MovieWriteFailure.couldNotAppendSound(sample: start)
        }
        let bytes = frames * soundFormat.channels * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes,
                                                 blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == noErr, let block,
              CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: block, offsetIntoDestination: 0,
                                            dataLength: bytes) == noErr else {
            throw MovieWriteFailure.couldNotAppendSound(sample: start)
        }
        var sampleBuffer: CMSampleBuffer?
        let time = CMTime(value: start, timescale: CMTimeScale(soundFormat.sampleRate))
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block, formatDescription: soundDescription, sampleCount: frames,
                presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &sampleBuffer) == noErr,
              let sampleBuffer else {
            throw MovieWriteFailure.couldNotAppendSound(sample: start)
        }
        try waitUntilReady(sound)
        guard sound.append(sampleBuffer) else { throw MovieWriteFailure.couldNotAppendSound(sample: start) }
    }

    /// Closes the file and returns once it is complete — a caller on its own queue wants exactly that. A movie
    /// with no frames is refused rather than written empty.
    func finish() throws {
        guard let writer, let video, appended > 0 else {
            writer?.cancelWriting()
            throw MovieWriteFailure.couldNotFinish("No frames were written.")
        }
        video.markAsFinished()
        sound?.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else {
            throw MovieWriteFailure.couldNotFinish(writer.error?.localizedDescription ?? "The movie would not close.")
        }
    }

    // MARK: -

    /// A non-real-time input still has a bounded queue, so the first ask can find it full: wait for room rather
    /// than drop data, but not forever.
    private func waitUntilReady(_ input: AVAssetWriterInput) throws {
        let giveUp = Date().addingTimeInterval(deadline)
        while !input.isReadyForMoreMediaData {
            if writer?.status == .failed || Date() > giveUp { throw MovieWriteFailure.stalled }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    /// Interleaved 32-bit float at the movie's rate — what the mixer renders and `appendSound` is handed.
    private static func floatDescription(_ format: SoundFormat) throws -> CMAudioFormatDescription {
        let bytesPerFrame = UInt32(format.channels * MemoryLayout<Float>.size)
        var stream = AudioStreamBasicDescription(
            mSampleRate: Double(format.sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytesPerFrame, mFramesPerPacket: 1, mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: UInt32(format.channels), mBitsPerChannel: 32, mReserved: 0)
        var description: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &stream, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                             formatDescriptionOut: &description) == noErr,
              let description else {
            throw MovieWriteFailure.couldNotStart("\(format.channels)-channel sound at \(format.sampleRate) Hz "
                                                  + "has no description.")
        }
        return description
    }
}
