import Foundation

/// **One clip in samples at the output's rate** — what `SoundClip.span` makes on the model's side and the
/// mixer and planner read on theirs. Plain integers and one `Float`, so it crosses to the real-time thread
/// as a copy with nothing to retain.
nonisolated struct SoundSpan: Equatable, Sendable {
    /// The clip it came from.
    let id: UUID
    /// The timeline sample the clip's first sample plays on.
    let timelineStart: Int64
    /// The clip's first sample in the file, at the output's rate.
    let sourceStart: Int64
    /// Samples (per channel) the clip plays.
    let length: Int64
    /// Samples of linear ramp at the head and the tail.
    let fadeIn: Int64
    let fadeOut: Int64
    /// The clip's and its track's levels, multiplied, as a linear factor.
    let gain: Float

    /// The timeline sample just past the clip's last one.
    var timelineEnd: Int64 { timelineStart + length }

    /// **The clip's level at its `offset`-th sample**: `gain` times the lower of the two ramps. The head
    /// ramp is `offset / fadeIn` — silence on the first sample, full level `fadeIn` samples in — and the
    /// tail ramp mirrors it, silence on the last sample. Overlapping fades take the lower of the two.
    func level(atOffset offset: Int64) -> Float {
        var ramp: Float = 1
        if offset < fadeIn { ramp = Float(offset) / Float(fadeIn) }
        let remaining = length - 1 - offset
        if remaining < fadeOut { ramp = min(ramp, Float(remaining) / Float(fadeOut)) }
        return gain * ramp
    }
}

/// **A clip being played**: its span, the ring decode-ahead fills with its samples, and where the ring is.
///
/// `cursor` is the clip offset (in frames) of the next frame in the ring. Decode-ahead fills the ring from
/// the offset it is told (`SoundDecodePlanner`), and the voice is made with `cursor` at that offset. The
/// mixer only ever moves `cursor` forward, by reading or by discarding, so an underrun costs silence once
/// and the late samples are discarded when they land instead of playing late: sound stays sample-locked to
/// the timeline.
///
/// The ring is held unretained and reached through `withRing`, so the real-time thread does no reference
/// counting (FILM_AND_SOUND.md §7 risk 3); the transport that makes voices (F3) keeps each ring alive for as
/// long as its voice is in the table.
nonisolated struct SoundVoice {
    let span: SoundSpan
    private let ring: Unmanaged<SoundRing>
    var cursor: Int64

    init(span: SoundSpan, ring: SoundRing, cursor: Int64 = 0) {
        self.span = span
        self.ring = .passUnretained(ring)
        self.cursor = cursor
    }

    func withRing<Result>(_ body: (SoundRing) -> Result) -> Result {
        ring._withUnsafeGuaranteedRef(body)
    }
}

/// **Sums the playing clips into the output** — FILM_AND_SOUND.md §4.2, the code on the sound device's
/// real-time thread, and the same code export runs offline block by block (§4.5: what plays is what
/// exports).
///
/// `render` obeys SCHEDULER.md rule 1 on a thread that is not main: no lock, no allocation, no wait, no
/// disk. Its one buffer is made at `init`, sized for the most frames the device asks for at once
/// (`SoundOutput.maximumFramesPerRender`); a larger request is mixed in pieces of that size. Interleaved
/// `Float` samples, `channels` to a frame.
nonisolated final class SoundMixer: @unchecked Sendable {
    let channels: Int
    let maximumFrames: Int
    private let scratch: UnsafeMutablePointer<Float>

    init(channels: Int, maximumFrames: Int) {
        self.channels = max(channels, 1)
        self.maximumFrames = max(maximumFrames, 1)
        scratch = .allocate(capacity: self.channels * self.maximumFrames)
        scratch.initialize(repeating: 0, count: self.channels * self.maximumFrames)
    }

    deinit { scratch.deallocate() }

    /// **Writes `frames` frames of the mix starting at timeline sample `start` into `output`**, and returns
    /// how many clip frames were owed and not in their ring (underruns, heard as silence).
    ///
    /// Each voice contributes where its span overlaps the block: its ring is first brought up to the
    /// block's offset in the clip (discarding what a late or mid-clip start skipped), then read, then
    /// added at its level. The sum is clipped to [−1, 1].
    @discardableResult
    func render(at start: Int64, frames: Int, into output: UnsafeMutablePointer<Float>,
                voices: UnsafeMutableBufferPointer<SoundVoice>) -> Int {
        var underrun = 0
        var done = 0
        while done < frames {
            let piece = min(maximumFrames, frames - done)
            underrun += renderPiece(at: start + Int64(done), frames: piece,
                                    into: output + done * channels, voices: voices)
            done += piece
        }
        return underrun
    }

    private func renderPiece(at start: Int64, frames: Int, into output: UnsafeMutablePointer<Float>,
                             voices: UnsafeMutableBufferPointer<SoundVoice>) -> Int {
        output.update(repeating: 0, count: frames * channels)
        var underrun = 0
        let end = start + Int64(frames)
        for v in voices.indices {
            let span = voices[v].span
            let from = max(start, span.timelineStart)
            let to = min(end, span.timelineEnd)
            guard from < to else { continue }
            let wanted = from - span.timelineStart
            let count = Int(to - from)
            let channels = channels, scratch = scratch
            if voices[v].cursor < wanted {
                let behind = Int(wanted - voices[v].cursor)
                voices[v].cursor += Int64(voices[v].withRing { $0.discard(behind * channels) } / channels)
            }
            var got = 0
            if voices[v].cursor == wanted {
                got = voices[v].withRing { $0.read(into: scratch, count: count * channels) } / channels
                voices[v].cursor += Int64(got)
            }
            underrun += count - got
            let into = output + Int(from - start) * channels
            for frame in 0..<got {
                let level = span.level(atOffset: wanted + Int64(frame))
                for channel in 0..<channels {
                    into[frame * channels + channel] += scratch[frame * channels + channel] * level
                }
            }
        }
        Self.clip(output, count: frames * channels)
        return underrun
    }

    /// Holds every sample to [−1, 1] — the device's full scale; past it a converter wraps or distorts.
    static func clip(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count { samples[i] = min(1, max(-1, samples[i])) }
    }
}
