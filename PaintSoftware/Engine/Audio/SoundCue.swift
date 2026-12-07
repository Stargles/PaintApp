import Foundation

/// **Where each clip is heard on the sound device's own time line** — FILM_AND_SOUND.md §4.2, the loop.
///
/// The device counts samples from when it started, straight on; the picture folds frames into the loop range
/// (`CanvasManager.advancePlayback`). A cue says how the one becomes the other, the same way the picture
/// does it, so the two cannot disagree: from device sample `origin` the timeline plays from `entryFrame` to
/// the end of `range` (pass 0), then — looping — the whole range again and again (passes 1, 2, …). A clip is
/// cut at the passes' edges into **parts**, each placed on the device's time line (`SoundSpan.part`).
///
/// **Every pass starts on the sample of an exact frame count**, `origin + ceil(frames × rate ÷ fps)`, worked
/// from the frames since `origin` each time and never summed pass by pass, so at 44.1 kHz and 24 fps (1 837.5
/// samples a frame) the thousandth loop is still on its frame: rounding never accumulates.
///
/// **The seam does not click**: a part cut at its head ramps in over `seamFade`, and a part cut at its tail
/// by a loop's end plays on `seamFade` past it, ramping out — a few-millisecond linear crossfade between the
/// loop's end and its start. A part cut at its head by play starting mid-clip ramps in the same way.
///
/// Plain integers and frame numbers: no clock, no device (§5).
nonisolated struct SoundCue: Equatable, Sendable {
    let fps: Int
    let sampleRate: Int
    /// The frame heard first, at `origin`.
    let entryFrame: Int
    /// The frames playback runs through, inclusive — `playbackStartFrame…playbackEndFrame`.
    let range: ClosedRange<Int>
    /// Whether the range repeats; otherwise the cue ends after pass 0 (playback stops there).
    let looping: Bool
    /// The device sample `entryFrame` is heard on.
    let origin: Int64

    /// The crossfade at a loop's seam, and the ramp where play starts inside a clip.
    static let seamFadeSeconds = SourceTime(value: 5, timescale: 1000)

    /// One piece of a clip in one pass.
    struct Part: Equatable, Sendable {
        /// The clip (`SoundSpan.id` of the whole clip) and the pass it plays in.
        let clip: UUID
        let pass: Int
        /// The part, placed on the device's time line; its `id` is the whole clip's.
        let span: SoundSpan
    }

    /// The sample frame `frame` begins on, on the timeline.
    func sample(ofFrame frame: Int64) -> Int64 {
        SoundSamples.ceiling(frames: SourceTime(value: frame, timescale: 1), fps: fps, sampleRate: sampleRate)
    }

    var seamFade: Int64 { SoundSamples.ceiling(seconds: Self.seamFadeSeconds, sampleRate: sampleRate) }

    /// Frames in one pass of the loop.
    private var period: Int64 { Int64(range.upperBound - range.lowerBound + 1) }

    /// Frames pass 0 plays: from the entry through the range's end — or, from past the end, the one frame the
    /// picture shows before it snaps to the start (`advancePlayback`).
    private var firstPassFrames: Int64 {
        entryFrame <= range.upperBound ? Int64(range.upperBound + 1 - entryFrame) : 1
    }

    /// Frames played before pass `pass` begins.
    private func framesBefore(pass: Int) -> Int64 {
        pass == 0 ? 0 : firstPassFrames + Int64(pass - 1) * period
    }

    /// **The device sample pass `pass` begins on.**
    func start(ofPass pass: Int) -> Int64 {
        origin + sample(ofFrame: framesBefore(pass: pass))
    }

    /// The timeline frames pass `pass` plays, start inclusive, end exclusive.
    private func frames(ofPass pass: Int) -> Range<Int64> {
        let first = Int64(pass == 0 ? entryFrame : range.lowerBound)
        return first..<(first + (pass == 0 ? firstPassFrames : period))
    }

    /// Frames played by device sample `deviceSample`: `floor((sample − origin) × fps ÷ rate)`, the count the
    /// picture's clock derives from the same time (`PlaybackClock.framesDue`).
    private func framesElapsed(at deviceSample: Int64) -> Int64 {
        let elapsed = Int128(max(0, deviceSample - origin)) * Int128(max(fps, 1)) / Int128(max(sampleRate, 1))
        return Int64(clamping: elapsed)
    }

    /// **The pass playing at `deviceSample`**, or nil once a cue that does not loop has ended.
    func pass(at deviceSample: Int64) -> Int? {
        let elapsed = framesElapsed(at: deviceSample)
        if elapsed < firstPassFrames { return 0 }
        guard looping else { return nil }
        return 1 + Int((elapsed - firstPassFrames) / period)
    }

    /// **The frame on screen while `deviceSample` is heard** — the picture's own fold of the same elapsed
    /// frames, for checking the two against each other. Nil once a cue that does not loop has ended.
    func frame(at deviceSample: Int64) -> Int? {
        guard let pass = pass(at: deviceSample) else { return nil }
        return Int(frames(ofPass: pass).lowerBound + framesElapsed(at: deviceSample) - framesBefore(pass: pass))
    }

    /// **The parts of `spans` (whole clips on the timeline) heard between device samples `from` and `to`**,
    /// pass by pass, each placed on the device's time line.
    func parts(of spans: [SoundSpan], from: Int64, to: Int64) -> [Part] {
        guard from < to, var index = pass(at: max(from, origin)) else { return [] }
        let fade = seamFade
        var parts: [Part] = []
        while start(ofPass: index) < to {
            let window = frames(ofPass: index)
            let first = sample(ofFrame: window.lowerBound), last = sample(ofFrame: window.upperBound)
            let shift = start(ofPass: index) - first
            let continues = looping
            for span in spans {
                let lo = max(span.timelineStart, first), hi = min(span.timelineEnd, last)
                guard lo < hi else { continue }
                let cutHead = lo > span.timelineStart
                // Cut by a loop's end: play on past the seam, ramping out, while the next pass ramps in.
                let tail = continues && hi < span.timelineEnd ? min(fade, span.timelineEnd - hi) : 0
                let offsets = (lo - span.timelineStart)..<(hi - span.timelineStart + tail)
                let placed = span.part(offsets, at: lo + shift, id: span.id, seamIn: cutHead ? fade : 0, seamOut: tail)
                guard placed.timelineStart < to, placed.timelineEnd > from else { continue }
                parts.append(Part(clip: span.id, pass: index, span: placed))
            }
            guard looping else { break }
            index += 1
        }
        return parts
    }
}
