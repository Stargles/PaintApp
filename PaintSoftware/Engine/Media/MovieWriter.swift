import Foundation

/// **The platform's media layer, part 3 of 3: writing a movie with sound** — FILM_AND_SOUND.md §4.5, §5.
/// The Apple answer is `Platform/AppleMovieWriter` (F2: what was `VideoFrameWriter`, given an audio input).

/// What a movie is made of: its frame size and rate, and its sound if it has any.
nonisolated struct MovieFormat: Equatable, Sendable {
    let width: Int
    let height: Int
    /// Frames per second. Frame `i` is at exactly `i / frameRate` seconds — a rational, no drift.
    let frameRate: Int
    /// The sound track's format, or nil for a silent movie.
    let sound: SoundFormat?
}

/// **Writes one movie, frame by frame and sample by sample.** Called from an export job (R3), never main.
///
/// **Picture and sound go in together, in time order**: the sound under frame `i` is appended beside frame `i`
/// (the offline mixer renders block by block, §4.5), never all of one and then all of the other — a muxer
/// interleaves its tracks and stops taking one that runs far ahead of the other. A writer that waits longer
/// than its deadline for the encoder throws `MovieWriteFailure.stalled` rather than hanging the export.
nonisolated protocol MovieWriter: AnyObject {
    /// Starts a movie at `url`, replacing any file there. Throws if the platform refuses the format (an
    /// H.264 encoder's size cap, for one) — reported, never faked.
    func begin(writingTo url: URL, format: MovieFormat) throws
    /// Appends picture `frame` as frame number `index`.
    func appendFrame(_ frame: DecodedFrame, at index: Int) throws
    /// Appends `frames` interleaved frames of sound starting at sample `start` of the movie.
    func appendSound(_ samples: UnsafePointer<Float>, frames: Int, at start: Int64) throws
    /// Closes the movie; the file is complete when this returns.
    func finish() throws
}

/// What can go wrong writing a movie, in the artist's terms — every platform's writer throws these, so the
/// export sheet has one set of sentences (`FrameExportSession`).
nonisolated enum MovieWriteFailure: Error, Equatable {
    /// The writer would not start — almost always the pixel dimensions: H.264 encoders have a hard ceiling
    /// well below this app's canvas maximum (RENDER §2.12: reported, never a silent downscale).
    case couldNotStart(String)
    /// A frame would not encode.
    case couldNotAppend(frame: Int)
    /// A block of sound would not encode.
    case couldNotAppendSound(sample: Int64)
    /// The encoder took no data for longer than the writer's deadline.
    case stalled
    /// A frame's bytes do not describe a picture of the size the movie was begun at.
    case wrongFrameSize(expected: CGSize, got: CGSize)
    /// The file would not close.
    case couldNotFinish(String)
    /// No pixel buffer — the encoder refused the format.
    case noPixelBuffer
}
