import Foundation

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

/// **A sound file's waveform as the timeline draws it** — FILM_AND_SOUND.md §3.2's waveforms, step F4b: the
/// file's peaks at `peaksPerSecond` columns a second of the file, and its length, read together in one pass
/// off main (R2) and kept in memory per file (`CanvasManager.soundWaveforms`).
///
/// The length is the file's own (`SoundImport.duration`), so a crop can run a clip's tail out to the file's
/// last sample once this has arrived (`SoundEdit.croppingTail`).
nonisolated struct SoundWaveform: Equatable, Sendable {
    /// Columns a second of the file: 400, about a point each at the timeline's default zoom (100 drew visible
    /// steps there, MEASURED on the F4b screenshot); an hour of sound is 11 MB of peaks.
    static let peaksPerSecond = 400
    /// The rate the file is read at for its peaks.
    static let format = SoundFormat(sampleRate: 48_000, channels: 2)

    let duration: SourceTime
    let peaks: [SoundPeak]

    /// **The loudest the file is between two instants**, in seconds into the file — one drawn column. A
    /// column narrower than a peak reads the peak under it.
    func peak(fromSecond start: Double, toSecond end: Double) -> SoundPeak? {
        guard !peaks.isEmpty else { return nil }
        let first = max(0, Int((start * Double(Self.peaksPerSecond)).rounded(.down)))
        let last = min(peaks.count - 1, max(first, Int((end * Double(Self.peaksPerSecond)).rounded(.up)) - 1))
        guard first < peaks.count else { return nil }
        var out = peaks[first]
        if last > first {
            for peak in peaks[(first + 1)...last] {
                out.low = min(out.low, peak.low)
                out.high = max(out.high, peak.high)
            }
        }
        return out
    }

    /// **Reads `file` whole into peaks**, a quarter second at a time with `checkpoint` between reads, so a
    /// long recording's scan stops when its job is cancelled. Throws what the decoder throws.
    static func read(_ file: URL, decoder: any SoundDecoder, checkpoint: () throws -> Void) throws -> SoundWaveform {
        let duration = try SoundImport.duration(of: file, decoder: decoder)
        let source = try decoder.open(file, as: format)
        let channels = source.format.channels
        var builder = SoundPeakBuilder(framesPerPeak: source.format.sampleRate / peaksPerSecond, channels: channels)
        let chunk = source.format.sampleRate / 4
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: chunk * channels)
        defer { scratch.deallocate() }
        var at: Int64 = 0
        while at < source.frameCount {
            try checkpoint()
            let got = try source.read(from: at, count: chunk, into: scratch)
            guard got > 0 else { break }
            builder.append(UnsafeBufferPointer(start: scratch, count: got * channels))
            at += Int64(got)
        }
        return SoundWaveform(duration: duration, peaks: builder.finish())
    }

    /// The bytes a read holds at its peak: the scratch block and the peaks — what the job asks the budget for.
    static func peakBytes(duration seconds: Double) -> Int {
        let scratch = format.sampleRate / 4 * format.channels * MemoryLayout<Float>.size
        return scratch + Int(max(seconds, 1) * Double(peaksPerSecond)) * MemoryLayout<SoundPeak>.stride
    }
}
