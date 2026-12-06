/// One column of a waveform: the lowest and highest sample over its frames, across every channel.
nonisolated struct SoundPeak: Equatable, Sendable {
    var low: Float
    var high: Float
}

/// **Builds a waveform's peaks from decoded samples** — FILM_AND_SOUND.md §3.2's waveforms, built off main
/// (R2) and cached in a package's `peaks/` (§2.6).
///
/// Fed in blocks of any size as decode delivers them; a block boundary never shifts a column, because a
/// column that is not full yet carries over to the next block. `finish` closes the last, short column.
/// Coarser zoom levels come from `halved`, so the file is decoded once for every zoom.
nonisolated struct SoundPeakBuilder: Sendable {
    let framesPerPeak: Int
    let channels: Int
    private(set) var peaks: [SoundPeak] = []
    private var open = SoundPeak(low: .infinity, high: -.infinity)
    private var openFrames = 0

    init(framesPerPeak: Int, channels: Int) {
        self.framesPerPeak = max(framesPerPeak, 1)
        self.channels = max(channels, 1)
    }

    /// Adds interleaved samples, a whole number of frames.
    mutating func append(_ samples: UnsafeBufferPointer<Float>) {
        let frames = samples.count / channels
        for frame in 0..<frames {
            for channel in 0..<channels {
                let sample = samples[frame * channels + channel]
                open.low = min(open.low, sample)
                open.high = max(open.high, sample)
            }
            openFrames += 1
            if openFrames == framesPerPeak { close() }
        }
    }

    /// Every column, the last one possibly covering fewer frames.
    mutating func finish() -> [SoundPeak] {
        if openFrames > 0 { close() }
        return peaks
    }

    private mutating func close() {
        peaks.append(open)
        open = SoundPeak(low: .infinity, high: -.infinity)
        openFrames = 0
    }

    /// The next coarser level: each column covers two of `peaks`, an odd last one alone.
    static func halved(_ peaks: [SoundPeak]) -> [SoundPeak] {
        stride(from: 0, to: peaks.count, by: 2).map { i in
            guard i + 1 < peaks.count else { return peaks[i] }
            return SoundPeak(low: min(peaks[i].low, peaks[i + 1].low), high: max(peaks[i].high, peaks[i + 1].high))
        }
    }
}
