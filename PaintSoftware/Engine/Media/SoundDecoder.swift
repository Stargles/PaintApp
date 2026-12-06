import Foundation

/// **The platform's media layer, part 2 of 3: reading sound files** — FILM_AND_SOUND.md §5.
///
/// Opens a file the package holds (mp3, m4a/aac, wav, aiff, caf; later a video's sound track) and hands
/// back float samples already converted to the output's rate and channel count, so the engine never sees a
/// file's own format past `sourceFormat`.
nonisolated protocol SoundDecoder {
    /// Opens `file` for reading in `format`. Throws `SoundDecodeFailure` for a file it cannot read.
    func open(_ file: URL, as format: SoundFormat) throws -> any SoundSource
}

/// **One open sound file**, read on a decode-ahead worker (R1 playing, R2 parked), never on the device's
/// thread.
nonisolated protocol SoundSource: AnyObject {
    /// The file's own rate and channels, for display; samples come out in `format`.
    var sourceFormat: SoundFormat { get }
    /// The format `read` delivers.
    var format: SoundFormat { get }
    /// The file's length in frames at `format.sampleRate`.
    var frameCount: Int64 { get }
    /// Reads up to `count` interleaved frames starting at frame `start` into `samples`; returns how many
    /// were read, fewer only at the end of the file.
    func read(from start: Int64, count: Int, into samples: UnsafeMutablePointer<Float>) throws -> Int
}

/// Why a file could not be read — said to the artist, never read as silence.
nonisolated enum SoundDecodeFailure: Error, Equatable {
    case unreadable(String)
    case unsupportedFormat(String)
}
