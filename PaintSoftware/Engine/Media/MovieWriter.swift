import Foundation

/// **The platform's media layer, part 3 of 3: writing a movie with sound** — FILM_AND_SOUND.md §4.5, §5.
/// The Apple answer is today's `VideoFrameWriter`, moved to `Platform/` and given an audio input (F2).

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
