import Foundation

/// **The edits a shot's sound rows take** — FILM_AND_SOUND.md §3.3, step F4b: move, crop either edge, split,
/// delete, and a clip's volume and fades, each a pure function from the rows to the rows.
///
/// Plain Swift over `SoundTrack`/`SoundClip` (§5), so the fast tier pins every rule here; `CanvasManager`'s
/// sound verbs only call these and record the before and after as one undo step.
///
/// **Times.** A clip's `start` is in frames and its length is real time (§2.3), so its end on the timeline is
/// `start + (sourceOut − sourceIn) × fps`. The timeline hands whole frames (a drag snaps to frames, §3.2's
/// "frame-exact"), and every result is exact: rationals are carried as `Int128` fractions and only become a
/// `SourceTime` at the end.
///
/// **Rules a standard editor keeps, chosen here (F4b's decisions):**
/// - Clips on one row never overlap: a move or a crop stops at the neighbour's edge, the gap the clip sits in.
/// - A crop never runs past the file: the head stops at the file's first sample, the tail at its last (when
///   the file's length is known; until it is, the tail only shortens).
/// - A clip is never shorter than one frame.
/// - A split leaves no click: the first half keeps the fade in and the second the fade out; the cut itself
///   gets none (§2.3's fades are linear ramps from silence, which a cut does not want).
/// - Deleting a row's last clip removes the row: rows are made by an import and there is no empty row to keep.
nonisolated enum SoundEdit {

    /// Where a clip is: its row and its place in the row.
    struct Place: Equatable {
        let track: Int
        let clip: Int
    }

    static func locate(_ id: UUID, in tracks: [SoundTrack]) -> Place? {
        for (t, track) in tracks.enumerated() {
            if let c = track.clips.firstIndex(where: { $0.id == id }) { return Place(track: t, clip: c) }
        }
        return nil
    }

    static func clip(_ id: UUID, in tracks: [SoundTrack]) -> SoundClip? {
        locate(id, in: tracks).map { tracks[$0.track].clips[$0.clip] }
    }

    /// Every file the rows name — what a save must keep in `audio/`.
    static func assets(_ tracks: [SoundTrack]) -> Set<SoundAssetID> {
        Set(tracks.lazy.flatMap(\.clips).map(\.asset))
    }

    // MARK: - Where a clip is on the timeline

    /// The frame the clip ends on, exact (`start + length × fps`).
    static func endFrame(of clip: SoundClip, fps: Int) -> SourceTime {
        (Q(clip.start) + length(of: clip) * Q(Int128(max(fps, 1)))).sourceTime
    }

    /// The clip's length in frames, as a `Double`, for drawing.
    static func frameLength(of clip: SoundClip, fps: Int) -> Double {
        (length(of: clip) * Q(Int128(max(fps, 1)))).double
    }

    // MARK: - Move

    /// **Moves the clip so it starts on `frame`**, kept inside the gap between its neighbours on its row and
    /// never before frame 0. Unchanged when the clip is not there.
    static func moving(_ id: UUID, toStartFrame frame: Int, in tracks: [SoundTrack], fps: Int) -> [SoundTrack] {
        guard let place = locate(id, in: tracks) else { return tracks }
        let clip = tracks[place.track].clips[place.clip]
        let span = length(of: clip) * Q(Int128(max(fps, 1)))
        let room = gap(around: place, in: tracks, fps: fps)
        guard let latest = room.upper.map({ $0 - span }) else {
            return replacing(place, in: tracks) { $0.start = max(Q(Int128(frame)), room.lower).sourceTime }
        }
        guard latest >= room.lower else { return tracks }
        let start = min(max(Q(Int128(frame)), room.lower), latest)
        return replacing(place, in: tracks) { $0.start = start.sourceTime }
    }

    // MARK: - Crop

    /// **Crops the head so the clip starts on `frame`**: the sound under the rest of the clip stays where it
    /// was, so the file's in-point moves with the edge. Stops at the file's first sample, the left neighbour,
    /// frame 0 and one frame short of the clip's end.
    static func croppingHead(_ id: UUID, toStartFrame frame: Int, in tracks: [SoundTrack], fps: Int) -> [SoundTrack] {
        guard let place = locate(id, in: tracks) else { return tracks }
        let clip = tracks[place.track].clips[place.clip]
        let rate = Q(Int128(max(fps, 1)))
        let start = Q(clip.start), end = start + length(of: clip) * rate
        let fileStart = start - Q(clip.sourceIn) * rate
        let lower = max(gap(around: place, in: tracks, fps: fps).lower, fileStart)
        let upper = end - Q(1)
        guard upper >= lower else { return tracks }
        let newStart = min(max(Q(Int128(frame)), lower), upper)
        return replacing(place, in: tracks) {
            $0.sourceIn = (Q(clip.sourceIn) + (newStart - start) / rate).sourceTime
            $0.start = newStart.sourceTime
            clampFades(&$0)
        }
    }

    /// **Crops the tail so the clip ends on `frame`.** Stops at the right neighbour, one frame after the
    /// clip's start, and the file's last sample: `fileDuration` when it is known, else the clip's own end
    /// (a crop can then only shorten — the file's length arrives with its waveform).
    static func croppingTail(_ id: UUID, toEndFrame frame: Int, in tracks: [SoundTrack], fps: Int,
                             fileDuration: SourceTime?) -> [SoundTrack] {
        guard let place = locate(id, in: tracks) else { return tracks }
        let clip = tracks[place.track].clips[place.clip]
        let rate = Q(Int128(max(fps, 1)))
        let start = Q(clip.start)
        let fileEnd = start + (Q(fileDuration ?? clip.sourceOut) - Q(clip.sourceIn)) * rate
        var upper = fileEnd
        if let neighbour = gap(around: place, in: tracks, fps: fps).upper { upper = min(upper, neighbour) }
        let lower = start + Q(1)
        guard upper >= lower else { return tracks }
        let newEnd = min(max(Q(Int128(frame)), lower), upper)
        return replacing(place, in: tracks) {
            $0.sourceOut = (Q(clip.sourceIn) + (newEnd - start) / rate).sourceTime
            clampFades(&$0)
        }
    }

    // MARK: - Split and delete

    /// Whether a split at `frame` lands strictly inside the clip — VIDEO §2.7's rule for a cel.
    static func canSplit(_ id: UUID, atFrame frame: Int, in tracks: [SoundTrack], fps: Int) -> Bool {
        guard let clip = clip(id, in: tracks) else { return false }
        let at = Q(Int128(frame))
        return at > Q(clip.start) && at < Q(endFrame(of: clip, fps: fps))
    }

    /// **Splits the clip at `frame` into two that play exactly what it did**: the second, `newID`, starts on
    /// `frame` from the file's sample under it. The first keeps the fade in, the second the fade out.
    static func splitting(_ id: UUID, atFrame frame: Int, in tracks: [SoundTrack], fps: Int,
                          newID: UUID = UUID()) -> [SoundTrack] {
        guard canSplit(id, atFrame: frame, in: tracks, fps: fps), let place = locate(id, in: tracks) else { return tracks }
        let clip = tracks[place.track].clips[place.clip]
        let cut = (Q(clip.sourceIn) + (Q(Int128(frame)) - Q(clip.start)) / Q(Int128(max(fps, 1)))).sourceTime
        var head = clip
        head.sourceOut = cut
        head.fadeOut = .zero
        clampFades(&head)
        var tail = SoundClip(id: newID, asset: clip.asset, start: SourceTime(value: Int64(frame), timescale: 1),
                             sourceIn: cut, sourceOut: clip.sourceOut, gain: clip.gain,
                             fadeIn: .zero, fadeOut: clip.fadeOut, anchor: clip.anchor)
        clampFades(&tail)
        var out = tracks
        out[place.track].clips[place.clip] = head
        out[place.track].clips.insert(tail, at: place.clip + 1)
        return out
    }

    /// **Removes the clip**, and its row with it when it was the row's last clip.
    static func deleting(_ id: UUID, in tracks: [SoundTrack]) -> [SoundTrack] {
        guard let place = locate(id, in: tracks) else { return tracks }
        var out = tracks
        out[place.track].clips.remove(at: place.clip)
        if out[place.track].clips.isEmpty { out.remove(at: place.track) }
        return out
    }

    // MARK: - Volume and fades

    /// The volume slider's range, in dB: silence-ish to twice as loud (+6 dB), 0 = as recorded.
    static let gainRange: ClosedRange<Double> = -40...6

    static func settingGain(_ id: UUID, to dB: Double, in tracks: [SoundTrack]) -> [SoundTrack] {
        guard let place = locate(id, in: tracks) else { return tracks }
        let clamped = min(max(dB, gainRange.lowerBound), gainRange.upperBound)
        return replacing(place, in: tracks) { $0.gain = clamped }
    }

    /// **Sets the fades, in seconds**, each kept to the clip's length and the two together never longer than
    /// it (the fade in has the first claim). Rounded to milliseconds: a slider's `Double` is not a rational.
    static func settingFades(_ id: UUID, fadeIn: Double, fadeOut: Double, in tracks: [SoundTrack]) -> [SoundTrack] {
        guard let place = locate(id, in: tracks) else { return tracks }
        return replacing(place, in: tracks) {
            $0.fadeIn = milliseconds(fadeIn)
            $0.fadeOut = milliseconds(fadeOut)
            clampFades(&$0)
        }
    }

    // MARK: - Helpers

    private static func milliseconds(_ seconds: Double) -> SourceTime {
        SourceTime(value: Int64(max(0, (seconds * 1000).rounded())), timescale: 1000)
    }

    /// The fades fitted to the clip: each no longer than it, and the two together no longer than it.
    private static func clampFades(_ clip: inout SoundClip) {
        let length = length(of: clip)
        let fadeIn = min(Q(clip.fadeIn), length)
        let fadeOut = min(Q(clip.fadeOut), length - fadeIn)
        if fadeIn != Q(clip.fadeIn) { clip.fadeIn = fadeIn.sourceTime }
        if fadeOut != Q(clip.fadeOut) { clip.fadeOut = fadeOut.sourceTime }
    }

    /// The clip's length in seconds.
    private static func length(of clip: SoundClip) -> Q { max(Q(clip.sourceOut) - Q(clip.sourceIn), Q(0)) }

    /// **The gap the clip at `place` sits in**, in frames: from the latest end of a clip that starts before
    /// it (else frame 0) to the earliest start of one that starts after it (else open).
    private static func gap(around place: Place, in tracks: [SoundTrack], fps: Int) -> (lower: Q, upper: Q?) {
        let clips = tracks[place.track].clips
        let me = clips[place.clip]
        let start = Q(me.start)
        var lower = Q(0)
        var upper: Q?
        for (i, other) in clips.enumerated() where i != place.clip {
            let otherStart = Q(other.start)
            if otherStart < start || (otherStart == start && i < place.clip) {
                lower = max(lower, Q(endFrame(of: other, fps: fps)))
            } else {
                upper = upper.map { min($0, otherStart) } ?? otherStart
            }
        }
        return (lower, upper)
    }

    private static func replacing(_ place: Place, in tracks: [SoundTrack], _ edit: (inout SoundClip) -> Void) -> [SoundTrack] {
        var out = tracks
        edit(&out[place.track].clips[place.clip])
        return out
    }

    /// **An exact fraction**, `Int128` over a positive `Int128`, kept reduced: the arithmetic `SourceTime`
    /// does not have.
    struct Q: Comparable {
        let n: Int128
        let d: Int128

        init(_ n: Int128, _ d: Int128 = 1) {
            let sign: Int128 = d < 0 ? -1 : 1
            let g = Int128(SourceTime.gcd(UInt128(n.magnitude), UInt128(d.magnitude)))
            let divisor = g == 0 ? 1 : g
            self.n = sign * n / divisor
            self.d = sign * d / divisor
        }

        init(_ time: SourceTime) { self.init(Int128(time.value), Int128(time.timescale)) }

        static func + (a: Q, b: Q) -> Q { Q(a.n * b.d + b.n * a.d, a.d * b.d) }
        static func - (a: Q, b: Q) -> Q { Q(a.n * b.d - b.n * a.d, a.d * b.d) }
        static func * (a: Q, b: Q) -> Q { Q(a.n * b.n, a.d * b.d) }
        static func / (a: Q, b: Q) -> Q { Q(a.n * b.d, a.d * b.n) }
        static func < (a: Q, b: Q) -> Bool { a.n * b.d < b.n * a.d }

        var double: Double { Double(n) / Double(d) }

        /// As a `SourceTime`; a denominator past `Int32` (never met with a file's rate and a frame rate) is
        /// rounded up to a 1/7 056 000 s grid, which every common sample and frame rate divides.
        var sourceTime: SourceTime {
            if d <= Int128(Int32.max), n.magnitude <= UInt128(Int64.max) {
                return SourceTime(value: Int64(n), timescale: Int32(d))
            }
            let grid: Int128 = 7_056_000
            let scaled = n * grid
            let up = scaled / d + (scaled % d > 0 ? 1 : 0)
            return SourceTime(value: Int64(clamping: up), timescale: Int32(grid))
        }
    }
}
