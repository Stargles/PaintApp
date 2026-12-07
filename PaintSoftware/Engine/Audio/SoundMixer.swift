import Foundation

/// **One clip in samples at the output's rate** — what `SoundClip.span` makes on the model's side and the
/// mixer and planner read on theirs. Plain integers and one `Float`, so it crosses to the real-time thread
/// as a copy with nothing to retain.
///
/// A span can also be **a part of a clip** (`part`): the transport cuts a clip at the loop range's edges and
/// places each pass's part on the device's own time line (`SoundCue`). A part keeps the whole clip's fades —
/// `clipOffset` and `clipTail` say how much of the clip lies before and after it — and adds its own short
/// ramps where it was cut (`seamIn`, `seamOut`), so a loop's seam does not click.
nonisolated struct SoundSpan: Equatable, Sendable {
    /// The clip it came from (the transport renames a part after itself).
    var id: UUID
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
    /// For a part: samples of the whole clip before it and after it (0 for a whole clip).
    var clipOffset: Int64 = 0
    var clipTail: Int64 = 0
    /// For a part: samples of linear ramp where it was cut, at its head and its tail.
    var seamIn: Int64 = 0
    var seamOut: Int64 = 0

    /// The timeline sample just past the clip's last one.
    var timelineEnd: Int64 { timelineStart + length }

    /// **The clip's level at its `offset`-th sample**: `gain` times the lowest of the ramps. The head
    /// ramp is `offset / fadeIn` — silence on the first sample, full level `fadeIn` samples in — and the
    /// tail ramp mirrors it, silence on the last sample. Overlapping fades take the lower of the two. A
    /// part reads the whole clip's ramps at its place in the clip, and its seams' ramps at its own ends.
    func level(atOffset offset: Int64) -> Float {
        var ramp: Float = 1
        let inClip = clipOffset + offset
        if inClip < fadeIn { ramp = Float(inClip) / Float(fadeIn) }
        let remaining = length - 1 - offset
        let remainingInClip = remaining + clipTail
        if remainingInClip < fadeOut { ramp = min(ramp, Float(remainingInClip) / Float(fadeOut)) }
        if offset < seamIn { ramp = min(ramp, Float(offset) / Float(seamIn)) }
        if remaining < seamOut { ramp = min(ramp, Float(remaining) / Float(seamOut)) }
        return gain * ramp
    }

    /// **Samples `offsets` of this span, played from timeline sample `start`**, as a span of its own with
    /// the id `id`: the source and the fades follow the cut, and `seamIn`/`seamOut` ramp its cut ends.
    func part(_ offsets: Range<Int64>, at start: Int64, id: UUID, seamIn: Int64 = 0, seamOut: Int64 = 0) -> SoundSpan {
        SoundSpan(id: id, timelineStart: start, sourceStart: sourceStart + offsets.lowerBound,
                  length: Int64(offsets.count), fadeIn: fadeIn, fadeOut: fadeOut, gain: gain,
                  clipOffset: clipOffset + offsets.lowerBound, clipTail: clipTail + (length - offsets.upperBound),
                  seamIn: seamIn, seamOut: seamOut)
    }
}

/// **A clip being played**: its span, and the ring decode-ahead fills with its samples from clip offset
/// `start` on.
///
/// A plain value with no state of its own: where the voice is — `cursor`, the clip offset of the next
/// frame in the ring — is `start` plus what the ring's consumer has taken from it. So the transport can copy
/// a voice into each new voice table it hands the device (`SoundDeck`) while the device goes on reading it.
/// The mixer only ever moves the cursor forward, by reading or by discarding, so an underrun costs silence
/// once and the late samples are discarded when they land instead of playing late: sound stays
/// sample-locked to the timeline.
///
/// The ring is held unretained and reached through `withRing`, so the real-time thread does no reference
/// counting (FILM_AND_SOUND.md §7 risk 3); the transport keeps each ring alive for as long as a voice table
/// that holds it may be read (`SoundProgram`).
nonisolated struct SoundVoice {
    let span: SoundSpan
    private let ring: Unmanaged<SoundRing>
    /// The clip offset of the ring's first sample.
    let start: Int64
    private let channels: Int

    init(span: SoundSpan, ring: SoundRing, cursor start: Int64 = 0, channels: Int) {
        self.span = span
        self.ring = .passUnretained(ring)
        self.start = start
        self.channels = max(channels, 1)
    }

    /// The clip offset of the next frame the ring will give. Exact on the ring's consumer's thread.
    var cursor: Int64 { start + Int64(withRing { $0.samplesRead } / channels) }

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
                voices: UnsafeBufferPointer<SoundVoice>) -> Int {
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
                             voices: UnsafeBufferPointer<SoundVoice>) -> Int {
        output.update(repeating: 0, count: frames * channels)
        var underrun = 0
        let end = start + Int64(frames)
        for voice in voices {
            let span = voice.span
            let from = max(start, span.timelineStart)
            let to = min(end, span.timelineEnd)
            guard from < to else { continue }
            let wanted = from - span.timelineStart
            let count = Int(to - from)
            let channels = channels, scratch = scratch
            let cursor = voice.cursor
            if cursor < wanted {
                voice.withRing { _ = $0.discard(Int(wanted - cursor) * channels) }
            }
            var got = 0
            if voice.cursor == wanted {
                got = voice.withRing { $0.read(into: scratch, count: count * channels) } / channels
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
