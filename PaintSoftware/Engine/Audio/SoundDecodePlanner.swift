import Foundation

/// **What to decode next, and how urgently** — FILM_AND_SOUND.md §4.2's decode-ahead.
///
/// A pure function of the clips, the playhead and what each clip's ring already holds. Every clip that
/// sounds between the playhead and `window` after it needs its samples from where it is first heard up to
/// the window's end (or its own end); the planner subtracts what is buffered and asks for the rest.
///
/// - **Playing** (`window` = `Windows.playing`, 4 s): requests are R1 (`JobClass.answer`). An underrun is an
///   audible click and the artist just pressed play, so SCHEDULER.md rule 3 says a touch never holds them.
/// - **Parked** (`Windows.parked`, 2 s): requests are R2 (`JobClass.soon`), the prefetch that lets play
///   start at once.
///
/// A request smaller than `Windows.minimumRequest` is not made unless it reaches the clip's end, so a
/// playing clip is topped up in chunks rather than every callback. Requests come most urgent first: the
/// earliest timeline sample they are needed at. The caller admits each one's `bytes` through the memory
/// manager (rule 5) before decoding.
nonisolated enum SoundDecodePlanner {
    /// Lookahead lengths, in seconds.
    struct Windows: Sendable {
        var playing: Double = 4
        var parked: Double = 2
        var minimumRequest: Double = 0.5
    }

    /// Samples one clip's ring holds: clip offsets `buffered`, contiguous from where it was told to start.
    struct Buffered: Equatable, Sendable {
        let clip: UUID
        let offsets: Range<Int64>
    }

    /// One decode job: clip offsets `offsets` of clip `clip` (frames at the output rate).
    struct Request: Equatable, Sendable {
        let clip: UUID
        let offsets: Range<Int64>
        /// The timeline sample the first requested frame plays on.
        let neededAt: Int64
        let isPlaying: Bool
        let bytes: Int

        /// R1 while playing, R2 parked.
        var jobClass: JobClass { isPlaying ? .answer : .soon }
    }

    static func plan(spans: [SoundSpan], playhead: Int64, isPlaying: Bool, buffered: [Buffered],
                     sampleRate: Int, channels: Int, windows: Windows = Windows()) -> [Request] {
        let window = Int64((isPlaying ? windows.playing : windows.parked) * Double(sampleRate))
        let minimum = Int64(windows.minimumRequest * Double(sampleRate))
        let horizon = playhead + window
        var requests: [Request] = []
        for span in spans where span.length > 0 && span.timelineStart < horizon && span.timelineEnd > playhead {
            let first = max(playhead, span.timelineStart) - span.timelineStart
            let last = min(horizon, span.timelineEnd) - span.timelineStart
            var from = first
            if let held = buffered.first(where: { $0.clip == span.id })?.offsets, held.contains(first) {
                from = held.upperBound
            }
            guard from < last else { continue }
            guard last - from >= minimum || last == span.length else { continue }
            requests.append(Request(clip: span.id, offsets: from..<last, neededAt: span.timelineStart + from,
                                    isPlaying: isPlaying,
                                    bytes: Int(last - from) * channels * MemoryLayout<Float>.size))
        }
        return requests.sorted { ($0.neededAt, $0.clip.uuidString) < ($1.neededAt, $1.clip.uuidString) }
    }

    /// Samples a voice's ring must hold for the playing window plus one minimum request, so a top-up
    /// always fits.
    static func ringCapacity(sampleRate: Int, channels: Int, windows: Windows = Windows()) -> Int {
        Int(((windows.playing + windows.minimumRequest) * Double(sampleRate)).rounded(.up)) * channels
    }
}
