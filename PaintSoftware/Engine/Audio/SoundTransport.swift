import Foundation

/// **The document player's sound** — FILM_AND_SOUND.md §4.2, step F3: plays a timeline's sound tracks in
/// step with the picture, and is the clock the picture follows while it does.
///
/// - **The clock.** While the device plays, `now()` is the time the device has *presented* — samples that
///   reached the listener, after its reported output latency — on the player's own time line (`anchor`, the
///   wall time the device started, plus presented samples ÷ rate). `CanvasManager.playbackNow` returns it, and
///   `PlaybackClock` derives the frame from it as it derived it from the wall clock, so a late tick skips a
///   picture and sound and picture cannot drift. Every cue returns the moment its first frame is *heard*;
///   the player starts its clock there, so the picture waits out the device's latency (Bluetooth: 150–300 ms)
///   instead of running ahead of the sound.
/// - **The loop** is `SoundCue`'s: the device's time runs straight on and each pass of the range is placed
///   on it, crossfaded at the seam.
/// - **Decode-ahead** runs as scheduler jobs (SCHEDULER.md): **R1** while playing — an underrun is an audible
///   click and the artist just pressed play, so a touch never holds it — and **R2** parked, the first two
///   seconds of every clip at the playhead so play starts at once. `SoundDecodePlanner` says what; each job
///   is admitted its peak by the memory manager (rule 5), reads in quarter-second chunks with a checkpoint
///   between (rule 3), and writes into the part's ring as it goes. Jobs of one file run one at a time (one
///   reader per file, one producer per ring); a part dropped (stop, hold, a new cue) cancels its jobs (rule 4).
/// - **Stop, hold, interruption.** `stop` stops the device. `hold` (a finger on the canvas) silences it and
///   keeps it running, so the clock goes on and `recue` resumes from the playhead without starting the device
///   again. A call or another app taking the device asks the player to stop (`Event.stopRequested`); a route
///   change (headphones, Bluetooth) stops the device, and the player restarts it from the playhead
///   (`Event.routeChanged` → `restart`), with the new route's latency.
///
/// Main thread only, except the device's callback (`SoundDeck.render`) and the jobs' work. With no audible
/// clip nothing is made: no device is started, and the wall clock stays the player's clock.
final class SoundTransport {

    /// **What to play, as the player sees it** — the tracks, the rate, where play starts and the frames it
    /// runs through (`CanvasManager.playbackStartFrame…playbackEndFrame`), and whether they loop.
    struct Score: Equatable {
        var tracks: [SoundTrack]
        var fps: Int
        var entryFrame: Int
        var range: ClosedRange<Int>
        var looping: Bool

        /// The same timing from another frame: what the player compares on each tick to learn that sound must
        /// be cued again (a rate, a loop marker, a track changed under it).
        func plays(like other: Score) -> Bool {
            tracks == other.tracks && fps == other.fps && range == other.range && looping == other.looping
        }
    }

    /// What the transport asks of the player, on the main thread.
    enum Event: Equatable {
        /// Another app or a call took the device: playback stops.
        case stopRequested
        /// The route changed and the device stopped itself: play on from the playhead (`restart`).
        case routeChanged
        /// Sound cannot play — the device would not start, or a file cannot be read. Said to the artist; the
        /// picture plays on (silent, or without that file).
        case failed(String)
    }

    var onEvent: ((Event) -> Void)?
    /// Where a clip's file is: the package's `audio/` folder, or an import's staged copy (`CanvasManager.soundFileURL`).
    var resolveAsset: (SoundAssetID) -> URL? = { _ in nil }

    /// How far ahead a cue made while the device runs is placed: the device may mix a block or two before it
    /// takes the new voices, and the first decode needs a moment.
    static let recueLead = 0.05
    /// Frames a decode job reads between checkpoints — a quarter of a second.
    static let chunkSeconds = 0.25

    let windows: SoundDecodePlanner.Windows
    private let makeOutput: () -> any SoundOutput
    private let decoder: any SoundDecoder
    private let scheduler: Scheduler
    private let budget: MemoryBudget
    private var output: (any SoundOutput)?

    /// The running device: its callback's deck, the format it plays, and where its time line sits on the
    /// player's.
    private struct Device {
        let deck: SoundDeck
        let format: SoundFormat
        let anchor: TimeInterval
        var held = false
    }
    private var device: Device?
    /// Underruns of decks already stopped.
    private var pastUnderruns: Int64 = 0

    private(set) var score: Score?
    private(set) var cue: SoundCue?
    private var format: SoundFormat?
    /// The cue's whole clips at its rate, each `SoundSpan.id` its clip's.
    private var spans: [SoundSpan] = []
    private var assetByClip: [UUID: SoundAssetID] = [:]
    private var readers: [SoundAssetID: SoundAssetReader] = [:]
    private var unreadable: Set<SoundAssetID> = []

    /// One clip's piece in one pass, with its ring once the first decode has made it.
    private final class Part {
        let id: UUID
        let key: Key
        let span: SoundSpan
        let asset: SoundAssetID
        var ring: SoundRing?
        var grant: MemoryBudget.Grant?
        /// The clip offset of the ring's first sample, and the end of what has been asked of decode.
        var start: Int64 = 0
        var planned: Int64?
        var jobs: [JobKey] = []

        init(key: Key, span: SoundSpan, asset: SoundAssetID) {
            let id = UUID()
            self.id = id
            self.key = key
            var placed = span
            placed.id = id
            self.span = placed
            self.asset = asset
        }
    }
    private struct Key: Hashable { let clip: UUID; let pass: Int }
    private var parts: [Key: Part] = [:]

    /// What the device was last handed, and a table it has not taken yet.
    private var publishedVoices: [String] = []
    private var pendingProgram: SoundProgram?
    /// The ring a voice without one reads: always empty, so its silence counts as an underrun.
    private let silence = SoundRing(minimumCapacity: 1)

    init(makeOutput: @escaping () -> any SoundOutput, decoder: any SoundDecoder, scheduler: Scheduler,
         budget: MemoryBudget = .shared, windows: SoundDecodePlanner.Windows = .init()) {
        self.makeOutput = makeOutput
        self.decoder = decoder
        self.scheduler = scheduler
        self.budget = budget
        self.windows = windows
    }

    // MARK: - The clock

    /// Whether the device is running: the player's clock is `now()`.
    var isSounding: Bool { device != nil }

    /// **The presented time on the player's time line**, or nil while the device is not running.
    func now() -> TimeInterval? {
        guard let device, let presented = output?.presentedSampleTime else { return nil }
        return device.anchor + Double(presented) / Double(device.format.sampleRate)
    }

    /// Samples the device has presented since it started, or nil while it is not running.
    var presentedSamples: Int64? { device == nil ? nil : output?.presentedSampleTime }

    /// The device's reported output latency while it plays — for the recorder (F7).
    var outputLatency: Double? { device == nil ? nil : output?.outputLatency }

    /// Frames owed to the device and not decoded in time, since the transport was made.
    var underruns: Int64 { pastUnderruns + (device?.deck.underruns ?? 0) }

    /// Whether `tracks` hold a clip that would be heard.
    static func isAudible(_ tracks: [SoundTrack]) -> Bool {
        zip(tracks, SoundTrack.audibleGains(tracks)).contains { $1 > 0 && !$0.clips.isEmpty }
    }

    // MARK: - Transport

    /// **Parked**: prefetches the first seconds of what play from `score` would hear (R2). Nothing while the
    /// device runs.
    func park(_ score: Score) {
        guard device == nil else { return }
        guard Self.isAudible(score.tracks) else { return reset() }
        let output = self.output ?? makeOutput()
        self.output = output
        let cue = cueFor(score, format: output.format, origin: 0)
        guard cue != self.cue || score != self.score || output.format != format else { return }
        cueUp(score, cue: cue, format: output.format)
        refresh()
    }

    /// **Starts the device** with `score` from its entry frame, `wallNow` being the player's time now. Returns
    /// the moment that frame is heard — where the player's clock starts — or nil when nothing is audible or the
    /// device would not start (then the picture plays on the wall clock).
    func play(_ score: Score, wallNow: TimeInterval) -> TimeInterval? {
        stopDevice()
        guard Self.isAudible(score.tracks) else { reset(); return nil }
        let output = self.output ?? makeOutput()
        self.output = output
        output.onEvent = { [weak self] in self?.deviceEvent($0) }
        let format = output.format
        let cue = cueFor(score, format: format, origin: 0)
        // A parked prefetch from the same frame is the start of this play.
        if cue != self.cue || score != self.score || format != self.format { cueUp(score, cue: cue, format: format) }
        let deck = SoundDeck(channels: format.channels, maximumFrames: max(output.maximumFramesPerRender, 1))
        device = Device(deck: deck, format: format, anchor: wallNow)
        // The first voices go to the deck before the device can ask for a sample.
        refresh()
        do {
            try output.start { frames, samples in deck.render(frames, into: samples) }
        } catch {
            device = nil
            reset()
            onEvent?(.failed(Self.describe(error)))
            return nil
        }
        return wallNow
    }

    /// **Cues `score` again while the device runs** — from the playhead after a hold, a rate change, a loop
    /// marker or a track changed. The device keeps running; the new cue begins a moment ahead of what it has
    /// mixed (`recueLead`). Returns the moment the entry frame is heard, or nil when the device is not running.
    func recue(_ score: Score) -> TimeInterval? {
        guard var device else { return nil }
        dropParts()
        device.held = false
        self.device = device
        let lead = Int64((Self.recueLead * Double(device.format.sampleRate)).rounded(.up))
        let origin = device.deck.rendered + max(lead, Int64(output?.maximumFramesPerRender ?? 0))
        cueUp(score, cue: cueFor(score, format: device.format, origin: origin), format: device.format)
        refresh()
        return device.anchor + Double(origin) / Double(device.format.sampleRate)
    }

    /// **Cues again only if `score` plays differently** from the cue (`Score.plays(like:)`): the player asks
    /// on each tick. Returns the new cue's start, or nil when nothing changed or nothing is playing.
    func follow(_ score: Score) -> TimeInterval? {
        guard let device, !device.held, let current = self.score, !score.plays(like: current) else { return nil }
        return recue(score)
    }

    /// **A finger on the canvas**: silence, with the device and its clock running, until `recue` or `stop`.
    func hold() {
        guard var device else { return }
        device.held = true
        self.device = device
        dropParts()
        score = nil
        cue = nil
        refresh()
    }

    /// **The route changed** under a playing device: starts it again from `score`, on the same time line.
    func restart(_ score: Score, wallNow: TimeInterval) -> TimeInterval? {
        let anchor = now() ?? wallNow
        return play(score, wallNow: anchor)
    }

    /// Stops the device and lets everything go.
    func stop() {
        stopDevice()
        reset()
    }

    /// **The player's tick while playing**: tops decode up, retires what has been heard, and hands the device
    /// the voices it will need. Cheap: a walk over the clips near the playhead.
    func tick() {
        guard device != nil else { return }
        refresh()
    }

    // MARK: - Cues and parts

    private func cueFor(_ score: Score, format: SoundFormat, origin: Int64) -> SoundCue {
        SoundCue(fps: score.fps, sampleRate: format.sampleRate, entryFrame: score.entryFrame, range: score.range,
                 looping: score.looping, origin: origin)
    }

    private func cueUp(_ score: Score, cue: SoundCue, format: SoundFormat) {
        dropParts()
        if format != self.format { readers = [:] }
        self.score = score
        self.cue = cue
        self.format = format
        var heard: [SoundTrack] = score.tracks
        for index in heard.indices { heard[index].clips.removeAll { unreadable.contains($0.asset) } }
        spans = SoundTrack.spans(heard, fps: score.fps, sampleRate: format.sampleRate)
        assetByClip = Dictionary(score.tracks.flatMap { $0.clips.map { ($0.id, $0.asset) } }, uniquingKeysWith: { a, _ in a })
    }

    private func dropParts() {
        for part in parts.values { part.jobs.forEach(scheduler.cancel(key:)) }
        parts = [:]
    }

    private func reset() {
        dropParts()
        score = nil
        cue = nil
        spans = []
        assetByClip = [:]
    }

    private func stopDevice() {
        guard let device else { return }
        output?.stop()
        pastUnderruns += device.deck.underruns
        self.device = nil
        pendingProgram = nil
        publishedVoices = []
    }

    /// Makes the parts heard in the window, retires those heard out, asks decode for what is missing, and
    /// hands the device the voices.
    private func refresh() {
        defer { publish() }
        guard let cue, let format, !(device?.held ?? false) else { return }
        let isPlaying = device != nil
        let playhead = device.map { max($0.deck.rendered, cue.origin) } ?? cue.origin
        let window = Int64(((isPlaying ? windows.playing : windows.parked) * Double(format.sampleRate)).rounded(.up))

        for (key, part) in parts {
            let heardOut = part.span.timelineEnd <= playhead
            // Behind: the device has gone past everything asked of decode — the ring can never catch up, so
            // the part is made again from where the device is.
            let first = max(playhead, part.span.timelineStart) - part.span.timelineStart
            let behind = part.planned.map { $0 < first } ?? false
            if heardOut || behind {
                part.jobs.forEach(scheduler.cancel(key:))
                parts[key] = nil
            }
        }
        for piece in cue.parts(of: spans, from: playhead, to: playhead + window) {
            let key = Key(clip: piece.clip, pass: piece.pass)
            guard parts[key] == nil, let asset = assetByClip[piece.clip], !unreadable.contains(asset),
                  piece.span.timelineEnd > playhead else { continue }
            parts[key] = Part(key: key, span: piece.span, asset: asset)
        }

        let byID = Dictionary(uniqueKeysWithValues: parts.values.map { ($0.id, $0) })
        let buffered = parts.values.compactMap { part in
            part.planned.map { SoundDecodePlanner.Buffered(clip: part.id, offsets: part.start..<$0) }
        }
        let requests = SoundDecodePlanner.plan(spans: parts.values.map(\.span), playhead: playhead,
                                               isPlaying: isPlaying, buffered: buffered,
                                               sampleRate: format.sampleRate, channels: format.channels,
                                               windows: windows)
        for request in requests {
            guard let part = byID[request.clip] else { continue }
            submit(request, for: part, format: format)
        }
    }

    // MARK: - Decode-ahead

    private enum Decoded {
        case written(SoundRing, MemoryBudget.Grant?)
        /// R2 refused memory: nothing was held; asked again on a later tick.
        case declined
        /// The ring is not where this request starts (an earlier one wrote short): the part is made again.
        case misaligned
        case failed(String)
    }

    private func submit(_ request: SoundDecodePlanner.Request, for part: Part, format: SoundFormat) {
        if part.planned == nil { part.start = request.offsets.lowerBound }
        part.planned = request.offsets.upperBound
        guard let url = resolveAsset(part.asset) else { return markUnreadable(part.asset, "“\(part.asset.fileName)” is missing.") }
        let reader = readers[part.asset] ?? SoundAssetReader(url: url, format: format, decoder: decoder)
        readers[part.asset] = reader
        let key = JobKey("sound.decode", UUID())
        part.jobs.append(key)

        let ring = part.ring, start = part.start, sourceStart = part.span.sourceStart, budget = budget
        let channels = format.channels, jobClass = request.jobClass
        let capacity = max(1, min(SoundDecodePlanner.ringCapacity(sampleRate: format.sampleRate, channels: channels,
                                                                   windows: windows),
                                  Int(part.span.length) * channels))
        let chunk = max(1, Int(Self.chunkSeconds * Double(format.sampleRate)))
        let ringBytes = ring == nil ? capacity * MemoryLayout<Float>.size : 0
        let peak = ringBytes + chunk * channels * MemoryLayout<Float>.size
        let partID = part.id, partKey = part.key
        scheduler.submit(Job(key: key, jobClass: jobClass, name: "sound decode", group: AnyHashable(ObjectIdentifier(reader)),
                             work: { context -> Decoded in
            try context.checkpoint()
            return try budget.withPeak(peak, as: jobClass) { admitted -> Decoded in
                guard admitted else { return .declined }
                let grant = ring == nil ? budget.admit(ringBytes, as: jobClass) : nil
                let target = ring ?? SoundRing(minimumCapacity: capacity)
                guard Int64(target.samplesWritten / channels) + start == request.offsets.lowerBound else { return .misaligned }
                let scratch = UnsafeMutablePointer<Float>.allocate(capacity: chunk * channels)
                defer { scratch.deallocate() }
                var at = request.offsets.lowerBound
                while at < request.offsets.upperBound {
                    try context.checkpoint()
                    let count = Int(min(Int64(chunk), request.offsets.upperBound - at))
                    let got: Int
                    do { got = try reader.read(from: sourceStart + at, count: count, into: scratch) }
                    catch { return .failed(Self.describe(error)) }
                    // Past the file's end the clip is silent, and the ring stays on its samples.
                    if got < count { (scratch + got * channels).update(repeating: 0, count: (count - got) * channels) }
                    target.write(scratch, count: count * channels)
                    at += Int64(count)
                }
                return .written(target, grant)
            }
        }, land: { [weak self] (result: Decoded) in
            self?.landed(result, part: partID, key: partKey, request: request)
        }))
    }

    private func landed(_ result: Decoded, part id: UUID, key: Key, request: SoundDecodePlanner.Request) {
        guard let part = parts[key], part.id == id else { return }
        switch result {
        case .written(let ring, let grant):
            if part.ring == nil {
                part.ring = ring
                part.grant = grant
            }
            publish()
        case .declined:
            if part.ring == nil { part.planned = nil } else { part.planned = min(part.planned ?? 0, request.offsets.lowerBound) }
        case .misaligned:
            part.jobs.forEach(scheduler.cancel(key:))
            parts[key] = nil
            tick()
        case .failed(let message):
            markUnreadable(part.asset, message)
        }
    }

    /// A file that cannot be read is said once, and its clips leave the cue.
    private func markUnreadable(_ asset: SoundAssetID, _ message: String) {
        guard !unreadable.contains(asset) else { return }
        unreadable.insert(asset)
        for (key, part) in parts where part.asset == asset {
            part.jobs.forEach(scheduler.cancel(key:))
            parts[key] = nil
        }
        spans.removeAll { assetByClip[$0.id] == asset }
        onEvent?(.failed(message))
    }

    // MARK: - The hand-off

    /// Hands the device the current voices if they changed, or the table it has not taken yet.
    private func publish() {
        guard let device else { return }
        // Held, there are no parts (`hold` drops them and `refresh` makes none): the table is silence.
        let voices = parts.values.sorted { $0.span.timelineStart < $1.span.timelineStart }
        let signature = voices.map { "\($0.id)/\($0.ring.map { "\(ObjectIdentifier($0))" } ?? "-")" }
        if signature != publishedVoices {
            let channels = device.format.channels
            pendingProgram = SoundProgram(
                voices: voices.map { SoundVoice(span: $0.span, ring: $0.ring ?? silence, cursor: $0.start, channels: channels) },
                rings: voices.compactMap(\.ring) + [silence])
            publishedVoices = signature
        }
        if let program = pendingProgram, device.deck.publish(program) { pendingProgram = nil }
    }

    // MARK: - Device events

    private func deviceEvent(_ event: SoundOutputEvent) {
        guard device != nil else { return }
        switch event {
        case .interruptionBegan: onEvent?(.stopRequested)
        case .routeChanged: onEvent?(.routeChanged)
        case .interruptionEnded: break   // play stopped when it began; the artist presses play
        }
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case SoundOutputFailure.couldNotStart(let reason): return "The sound device would not start (\(reason))."
        case SoundDecodeFailure.unreadable(let name): return "“\(name)” can't be read."
        case SoundDecodeFailure.unsupportedFormat(let name): return "“\(name)” is in a format that can't be played."
        default: return error.localizedDescription
        }
    }
}

/// **One sound file, opened once for every part that reads it.** Touched only by decode jobs of its own
/// group, which the scheduler runs one at a time, so it needs no lock.
private final class SoundAssetReader: @unchecked Sendable {
    let url: URL
    let format: SoundFormat
    private let decoder: any SoundDecoder
    private var source: (any SoundSource)?

    init(url: URL, format: SoundFormat, decoder: any SoundDecoder) {
        self.url = url
        self.format = format
        self.decoder = decoder
    }

    func read(from start: Int64, count: Int, into samples: UnsafeMutablePointer<Float>) throws -> Int {
        let source = try self.source ?? decoder.open(url, as: format)
        self.source = source
        return try source.read(from: start, count: count, into: samples)
    }
}
