import Foundation

/// **A sound file the owning package holds** — FILM_AND_SOUND.md §2.3: imported files are copied whole into
/// the package's `audio/` folder (VIDEO §6's rule), and a clip names one by its file name there. A plain
/// name, never a `URL`: resolving it to a file is the package layer's job (F4a), not the model's (§5).
nonisolated struct SoundAssetID: Codable, Hashable, Sendable {
    let fileName: String

    init(_ fileName: String) { self.fileName = fileName }

    init(from decoder: Decoder) throws { fileName = try decoder.singleValueContainer().decode(String.self) }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(fileName)
    }
}

/// **One piece of a sound file placed on a timeline** — FILM_AND_SOUND.md §2.3, the one type for a shot's
/// sound rows and a film's sound tracks.
///
/// **`start` is in frames, the length is in real time.** A sound sits on a drawing (the bang on frame 37),
/// so a shot changed from 24 to 12 fps keeps the bang on the same drawing, while the sound itself is never
/// stretched or pitched: `sourceIn`/`sourceOut` are seconds into the file. All four times are `SourceTime`
/// rationals (VIDEO §4.1), so a split or a trim is exact; samples appear only in `span`.
nonisolated struct SoundClip: Codable, Equatable, Identifiable {
    /// Where a film's sound clip hangs — §2.4. A shot's own clips are always `.free`.
    enum Anchor: Codable, Equatable {
        /// Stays at its time on the timeline.
        case free
        /// Moves with the shot clip `clip`, starting `offset` frames after that clip's start (Q4).
        case attached(clip: UUID, offset: SourceTime)
    }

    let id: UUID
    var asset: SoundAssetID
    /// Where the clip begins, in frames of the owning timeline (sub-frame allowed).
    var start: SourceTime
    /// The part of the file that plays, in seconds into the file.
    var sourceIn: SourceTime
    var sourceOut: SourceTime
    /// The clip's own level, in dB (0 = as recorded).
    var gain: Double
    /// Linear ramps from silence at the head and to silence at the tail, in seconds.
    var fadeIn: SourceTime
    var fadeOut: SourceTime
    var anchor: Anchor

    init(id: UUID = UUID(), asset: SoundAssetID, start: SourceTime, sourceIn: SourceTime, sourceOut: SourceTime,
         gain: Double = 0, fadeIn: SourceTime = .zero, fadeOut: SourceTime = .zero, anchor: Anchor = .free) {
        self.id = id
        self.asset = asset
        self.start = start
        self.sourceIn = sourceIn
        self.sourceOut = sourceOut
        self.gain = gain
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.anchor = anchor
    }

    /// **The clip in samples at the output's rate**, for the mixer and the decode-ahead planner.
    ///
    /// Every instant becomes the first sample at or after it (`SoundSamples.ceiling`), and the length is
    /// `ceil(sourceOut) − ceil(sourceIn)`, so a file split at one instant into two clips covers every source
    /// sample exactly once. Integer arithmetic throughout: a clip on frame 37 at 24 fps starts on sample
    /// 74 000 at 48 kHz, never 73 999.
    func span(fps: Int, sampleRate: Int, trackGain: Double) -> SoundSpan {
        let sourceFirst = SoundSamples.ceiling(seconds: sourceIn, sampleRate: sampleRate)
        let sourceEnd = SoundSamples.ceiling(seconds: sourceOut, sampleRate: sampleRate)
        return SoundSpan(id: id,
                         timelineStart: SoundSamples.ceiling(frames: start, fps: fps, sampleRate: sampleRate),
                         sourceStart: sourceFirst,
                         length: max(0, sourceEnd - sourceFirst),
                         fadeIn: SoundSamples.ceiling(seconds: fadeIn, sampleRate: sampleRate),
                         fadeOut: SoundSamples.ceiling(seconds: fadeOut, sampleRate: sampleRate),
                         gain: Float(SoundLevel.linear(dB: gain) * trackGain))
    }
}

/// **A row of sound clips** with its own level, mute and solo — FILM_AND_SOUND.md §2.3.
nonisolated struct SoundTrack: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    /// The track's level, in dB.
    var volume: Double
    var isMuted: Bool
    var isSolo: Bool
    var clips: [SoundClip]

    init(id: UUID = UUID(), name: String, volume: Double = 0, isMuted: Bool = false, isSolo: Bool = false,
         clips: [SoundClip] = []) {
        self.id = id
        self.name = name
        self.volume = volume
        self.isMuted = isMuted
        self.isSolo = isSolo
        self.clips = clips
    }

    /// **Each track's linear gain as heard**: while any track is soloed only soloed tracks sound, and a
    /// muted track is silent even when soloed (mute wins, as on a mixing desk).
    static func audibleGains(_ tracks: [SoundTrack]) -> [Double] {
        let soloing = tracks.contains { $0.isSolo }
        return tracks.map { track in
            if track.isMuted || (soloing && !track.isSolo) { return 0 }
            return SoundLevel.linear(dB: track.volume)
        }
    }

    /// Every audible clip of `tracks` in samples, for one mix. Silent tracks contribute nothing.
    static func spans(_ tracks: [SoundTrack], fps: Int, sampleRate: Int) -> [SoundSpan] {
        zip(tracks, audibleGains(tracks)).flatMap { track, gain in
            gain == 0 ? [] : track.clips.map { $0.span(fps: fps, sampleRate: sampleRate, trackGain: gain) }
        }
    }
}

/// Decibels to a linear factor: `10^(dB/20)`, so 0 dB is 1, −6.02 dB is ½ and −20 dB is 0.1.
nonisolated enum SoundLevel {
    static func linear(dB: Double) -> Double { pow(10, dB / 20) }
}

/// **Rational times to sample indices**, exact: the first sample at or after the instant.
nonisolated enum SoundSamples {
    /// `seconds × sampleRate`, rounded up.
    static func ceiling(seconds time: SourceTime, sampleRate: Int) -> Int64 {
        divideRoundingUp(Int128(time.value) * Int128(sampleRate), by: Int128(time.timescale))
    }

    /// `frames ÷ fps × sampleRate`, rounded up: where frame `frames` begins in samples.
    static func ceiling(frames time: SourceTime, fps: Int, sampleRate: Int) -> Int64 {
        divideRoundingUp(Int128(time.value) * Int128(sampleRate), by: Int128(time.timescale) * Int128(max(fps, 1)))
    }

    private static func divideRoundingUp(_ numerator: Int128, by denominator: Int128) -> Int64 {
        let quotient = numerator / denominator
        let up = numerator % denominator > 0 ? quotient + 1 : quotient
        return Int64(clamping: up)
    }
}
