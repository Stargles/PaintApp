import XCTest

/// FILM_AND_SOUND.md §4.2, F3: the transport through the media seam's fakes and a virtual scheduler — the
/// sound clock, decode-ahead as R1/R2 jobs, sample-exact clips, underruns, the loop, hold, stop, device events,
/// and the hand-off of voice tables to the device's thread.
final class SoundTransportLogicTests: XCTestCase {

    private let format = SoundFormat(sampleRate: 48_000, channels: 2)
    private let file = URL(fileURLWithPath: "/fixture/voice.wav")
    private var executor: VirtualExecutor!
    private var scheduler: Scheduler!
    private var output: FakeSoundOutput!
    private var outputsMade = 0
    private var events: [SoundTransport.Event] = []
    private var started: [JobClass] = []

    /// Each frame of the file is its own value, so a sample names the frame it came from.
    private static func source(_ frame: Int64, _ channel: Int) -> Float {
        Float(frame) / 1_000_000 * (channel == 0 ? 1 : -1)
    }

    private func transport(latency: Int64 = 0) -> SoundTransport {
        executor = VirtualExecutor()
        executor.onStart = { [unowned self] in started.append($0) }
        scheduler = Scheduler(executor: executor, machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4))
        output = FakeSoundOutput(format: format, maximumFramesPerRender: 512, latencyFrames: latency)
        let decoder = FakeSoundDecoder(files: [file: (frames: 480_000, sample: { Self.source($0, $1) })])
        let transport = SoundTransport(makeOutput: { [unowned self] in outputsMade += 1; return output },
                                       decoder: decoder, scheduler: scheduler)
        transport.resolveAsset = { [file] in $0.fileName == "voice.wav" ? file : nil }
        transport.onEvent = { [unowned self] in events.append($0) }
        return transport
    }

    /// One clip of `voice.wav` from `seconds` into it, on frame `frame`, `length` seconds long. Each call is a
    /// new clip (a new id): a score compares its tracks, so a test that means the same sound keeps one value.
    private func tracks(frame: Int64 = 0, from seconds: Int64 = 0, length: SourceTime = SourceTime(value: 4, timescale: 1),
                        asset: String = "voice.wav", muted: Bool = false) -> [SoundTrack] {
        let start = SourceTime(value: seconds, timescale: 1)
        let end = SourceTime(value: start.value * Int64(length.timescale) + length.value, timescale: length.timescale)
        return [SoundTrack(name: "Voice", isMuted: muted,
                           clips: [SoundClip(asset: SoundAssetID(asset), start: SourceTime(value: frame, timescale: 1),
                                             sourceIn: start, sourceOut: end)])]
    }

    private func score(_ tracks: [SoundTrack], entry: Int = 0, range: ClosedRange<Int> = 0...239,
                       looping: Bool = false, fps: Int = 24) -> SoundTransport.Score {
        SoundTransport.Score(tracks: tracks, fps: fps, entryFrame: entry, range: range, looping: looping)
    }

    /// Runs every started decode job and lands it.
    private func runJobs() {
        executor.drainMain()
        while !executor.workers.isEmpty {
            executor.runWorker()
            executor.drainMain()
        }
    }

    /// Plays on: a tick, the jobs it asked for, then one device callback, `times` times.
    private func play(_ transport: SoundTransport, pulls times: Int, of frames: Int = 512) {
        for _ in 0..<times {
            transport.tick()
            runJobs()
            output.pull(frames)
        }
    }

    private func played(_ frame: Int, _ channel: Int = 0) -> Float { output.played[frame * 2 + channel] }

    // MARK: - Nothing to hear

    func testNothingAudibleMakesNoDeviceAndLeavesTheWallClock() {
        let transport = transport()
        XCTAssertNil(transport.play(score([]), wallNow: 500))
        XCTAssertNil(transport.play(score(tracks(muted: true)), wallNow: 500))
        transport.park(score([]))
        XCTAssertEqual(outputsMade, 0, "no sound device is made for a document with nothing to hear")
        XCTAssertNil(transport.now())
        XCTAssertFalse(transport.isSounding)
        XCTAssertTrue(started.isEmpty, "and nothing is decoded")
    }

    // MARK: - The clock

    /// The player's clock is the time the device has **presented**: rendered less its latency, so the picture
    /// cannot run ahead of the sound reaching the listener.
    func testTheClockIsWhatTheDeviceHasPresented() {
        let transport = transport(latency: 4_800)
        XCTAssertEqual(transport.play(score(tracks()), wallNow: 500), 500, "the first frame is heard at the start")
        XCTAssertEqual(transport.now(), 500)
        output.pull(2_400)
        XCTAssertEqual(transport.now(), 500, "nothing has reached the listener inside the latency")
        output.pull(7_200)
        XCTAssertEqual(transport.now()!, 500.1, accuracy: 1e-9, "9 600 rendered less 4 800 latency is 0.1 s")
        XCTAssertEqual(transport.outputLatency!, 0.1, accuracy: 1e-9)
        transport.stop()
        XCTAssertNil(transport.now(), "stopped, the player goes back to the wall clock")
    }

    // MARK: - Decode-ahead on the scheduler

    func testParkedPrefetchIsR2AndPlayingDecodeIsR1() {
        let transport = transport()
        transport.park(score(tracks()))
        XCTAssertEqual(Set(started), [.soon], "parked: R2 prefetch")
        runJobs()
        started = []
        _ = transport.play(score(tracks()), wallNow: 0)
        XCTAssertEqual(Set(started), [.answer], "playing: R1 — a touch never holds it")
        transport.stop()
    }

    /// A clip on frame 1 at 24 fps begins on device sample 2 000, from its own source in-point, every sample
    /// in place.
    func testAClipIsHeardSampleForSampleFromItsFrame() {
        let transport = transport()
        _ = transport.play(score(tracks(frame: 1, from: 1)), wallNow: 0)
        play(transport, pulls: 12)
        XCTAssertEqual(Array(output.played[0..<4_000]), [Float](repeating: 0, count: 4_000), "silence before frame 1")
        for frame in 2_000..<(12 * 512) {
            XCTAssertEqual(played(frame), Self.source(Int64(48_000 + frame - 2_000), 0))
            XCTAssertEqual(played(frame, 1), Self.source(Int64(48_000 + frame - 2_000), 1))
        }
        XCTAssertEqual(transport.underruns, 0)
        transport.stop()
    }

    /// What parked prefetch decoded is what play starts with: the first second plays with no decode run at all.
    func testParkedPrefetchIsWhatPlayStartsWith() {
        let transport = transport()
        let voice = tracks()
        transport.park(score(voice))
        runJobs()
        _ = transport.play(score(voice), wallNow: 0)
        for _ in 0..<90 { output.pull(512) }   // nearly a second, and no job run
        XCTAssertEqual(transport.underruns, 0)
        XCTAssertEqual(played(45_000), Self.source(45_000, 0))
        transport.stop()
    }

    /// A clip whose out-point is past its file's end is silent there — not the last chunk read again — and
    /// counts no underrun: decode pads what the file does not have.
    func testPastTheFilesEndAClipIsSilent() {
        let transport = transport()
        let late = tracks(from: 9, length: SourceTime(value: 2, timescale: 1))   // the file is 10 s long
        transport.park(score(late))
        runJobs()
        _ = transport.play(score(late), wallNow: 0)
        play(transport, pulls: 100, of: 1_024)
        XCTAssertEqual(played(47_999), Self.source(479_999, 0), "the file's last frame")
        XCTAssertTrue(output.played[(48_000 * 2)..<(96_000 * 2)].allSatisfy { $0 == 0 }, "then silence")
        XCTAssertEqual(transport.underruns, 0)
        transport.stop()
    }

    /// **An underrun is counted, heard as silence, and the late samples are dropped**: sound stays on its
    /// samples rather than playing late.
    func testAnUnderrunIsCountedAndSoundStaysOnItsSamples() {
        let transport = transport()
        _ = transport.play(score(tracks()), wallNow: 0)
        output.pull(1_024)   // before decode has run
        XCTAssertEqual(transport.underruns, 1_024)
        XCTAssertEqual(Array(output.played[0..<2_048]), [Float](repeating: 0, count: 2_048))
        play(transport, pulls: 4)
        XCTAssertEqual(transport.underruns, 1_024, "decoded since: no more")
        for frame in 1_024..<(1_024 + 4 * 512) { XCTAssertEqual(played(frame), Self.source(Int64(frame), 0)) }
        transport.stop()
    }

    /// **The loop**: sound wraps with the picture — the clip is heard again from its start when the range
    /// starts again — with the outgoing pass ramping out across the seam.
    func testSoundLoopsWithThePictureAndCrossfadesAtTheSeam() {
        let transport = transport()
        // A 0.5 s clip from frame 0 in a 10-frame (20 000-sample) loop: cut by the loop's end every pass.
        let looped = score(tracks(length: SourceTime(value: 1, timescale: 2)), range: 0...9, looping: true)
        transport.park(looped)
        runJobs()
        _ = transport.play(looped, wallNow: 0)
        play(transport, pulls: 100)   // 51 200 samples: past two seams
        let fade = 240
        XCTAssertEqual(transport.underruns, 0)
        XCTAssertEqual(played(19_999), Self.source(19_999, 0), "pass 0 plays to the seam")
        for k in [0, 100, 239] {
            let outgoing = Self.source(Int64(20_000 + k), 0) * Float(fade - 1 - k) / Float(fade)
            XCTAssertEqual(played(20_000 + k), outgoing + Self.source(Int64(k), 0), accuracy: 1e-6,
                           "the loop's start, with the last pass ramping out over it")
        }
        XCTAssertEqual(played(20_000 + fade), Self.source(Int64(fade), 0), "then the loop's start alone")
        XCTAssertEqual(played(40_000 + 5_000), Self.source(5_000, 0), "and again on the next pass")
        transport.stop()
    }

    // MARK: - Hold, recue, stop

    /// A finger on the canvas silences sound with the device still running; the resume is cued a moment ahead,
    /// and the frame is heard exactly where the transport said it would be.
    func testHoldSilencesAndARecueIsHeardWhereItSaid() {
        let transport = transport()
        let voice = tracks()
        transport.park(score(voice))
        runJobs()
        _ = transport.play(score(voice), wallNow: 100)
        play(transport, pulls: 10)
        transport.hold()
        play(transport, pulls: 4)
        XCTAssertTrue(output.played[(10 * 512 * 2 + 1_024)...].allSatisfy { $0 == 0 }, "held: silence")
        XCTAssertTrue(transport.isSounding, "the device runs on, so the clock does")

        let rendered = Int64(14 * 512)
        let heard = transport.recue(score(voice, entry: 5))!
        let origin = rendered + 2_400   // `recueLead`, 50 ms
        XCTAssertEqual(heard, 100 + Double(origin) / 48_000, accuracy: 1e-9)
        play(transport, pulls: 20)
        // Frame 5 of the clip is sample 10 000; play resumed inside the clip, so it ramps in over 240.
        XCTAssertEqual(Array(output.played[(Int(rendered) * 2)..<(Int(origin) * 2)]),
                       [Float](repeating: 0, count: 4_800), "nothing before the cue")
        XCTAssertEqual(played(Int(origin) + 500), Self.source(10_500, 0))
        XCTAssertEqual(transport.underruns, 0)
        transport.stop()
    }

    func testStopLetsTheDeviceGoAndCancelsItsDecode() {
        let transport = transport()
        _ = transport.play(score(tracks()), wallNow: 0)
        XCTAssertFalse(executor.workers.isEmpty, "decode asked for")
        transport.stop()
        XCTAssertNil(output.presentedSampleTime, "the device is stopped")
        runJobs()
        XCTAssertEqual(scheduler.stats.landed, 0, "a stopped transport's decode never lands")
        XCTAssertGreaterThan(scheduler.stats.cancelled, 0)
        XCTAssertFalse(transport.isSounding)
    }

    /// `follow` cues again only when the timing changed under the cue — not because the playhead moved.
    func testFollowCuesAgainOnlyWhenTheTimingChanges() {
        let transport = transport()
        let voice = tracks()
        _ = transport.play(score(voice), wallNow: 0)
        XCTAssertNil(transport.follow(score(voice, entry: 30)), "the playhead moving is the cue playing")
        XCTAssertNotNil(transport.follow(score(voice, fps: 12)), "a new rate is a new cue")
        XCTAssertEqual(transport.cue?.fps, 12)
        XCTAssertNil(transport.follow(score(voice, entry: 7, fps: 12)))
        XCTAssertNotNil(transport.follow(score(voice, range: 0...9, looping: true, fps: 12)), "and a new loop")
        XCTAssertNotNil(transport.follow(score(tracks(), range: 0...9, looping: true, fps: 12)), "and a new clip")
        transport.stop()
    }

    // MARK: - Failures and device events

    func testAFileThatCannotBeFoundIsSaidOnceAndThePictureGoesOn() {
        let transport = transport()
        XCTAssertNotNil(transport.play(score(tracks(asset: "gone.wav")), wallNow: 0))
        play(transport, pulls: 3)
        XCTAssertEqual(events, [.failed("“gone.wav” is missing.")])
        transport.stop()
    }

    func testAFileTheDecoderRefusesIsSaidOnce() {
        let transport = transport()
        transport.resolveAsset = { URL(fileURLWithPath: "/fixture/\($0.fileName)") }
        _ = transport.play(score(tracks(asset: "noise.mp3")), wallNow: 0)
        play(transport, pulls: 3)
        XCTAssertEqual(events, [.failed("“noise.mp3” can't be read.")])
        XCTAssertTrue(executor.workers.isEmpty, "its clips left the cue: nothing more is asked of decode")
        transport.stop()
    }

    func testADeviceThatWillNotStartIsSaidAndThePictureKeepsTheWallClock() {
        let transport = SoundTransport(makeOutput: { RefusingSoundOutput() }, decoder: FakeSoundDecoder(files: [:]),
                                       scheduler: Scheduler(executor: VirtualExecutor(),
                                                            machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4)))
        var said: [SoundTransport.Event] = []
        transport.onEvent = { said.append($0) }
        transport.resolveAsset = { URL(fileURLWithPath: "/fixture/\($0.fileName)") }
        XCTAssertNil(transport.play(score(tracks()), wallNow: 0))
        XCTAssertEqual(said, [.failed("The sound device would not start (no route).")])
        XCTAssertNil(transport.now())
    }

    func testDeviceEventsBecomeThePlayersOnlyWhilePlaying() {
        let transport = transport()
        transport.park(score(tracks()))
        output.send(.interruptionBegan)
        XCTAssertEqual(events, [], "parked: nothing to stop")
        _ = transport.play(score(tracks()), wallNow: 0)
        output.send(.interruptionBegan)
        output.send(.routeChanged)
        output.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(events, [.stopRequested, .routeChanged], "an interruption's end resumes nothing")
        transport.stop()
    }

    /// A route change starts the device again on the **same** time line: the clock does not jump back.
    func testARouteChangeRestartsOnTheSameTimeLine() {
        let transport = transport()
        _ = transport.play(score(tracks()), wallNow: 500)
        play(transport, pulls: 10)
        let before = transport.now()!
        XCTAssertEqual(transport.restart(score(tracks(), entry: 3), wallNow: 9_999), before)
        XCTAssertEqual(transport.now(), before)
        transport.stop()
    }

    // MARK: - The hand-off

    /// The device takes a new voice table only after it has let go of the one before; main never waits — a
    /// refused table is kept and handed over on a later tick.
    func testTheDeviceTakesATableOnlyOnceItHasLetGoOfTheOldest() {
        let deck = SoundDeck(channels: 2, maximumFrames: 64)
        weak var first: SoundProgram?
        var out = [Float](repeating: .nan, count: 128)
        do {
            let a = SoundProgram(voices: [], rings: []), b = SoundProgram(voices: [], rings: [])
            first = a
            XCTAssertTrue(deck.publish(a))
            XCTAssertFalse(deck.publish(b), "the device has not taken the first yet")
            out.withUnsafeMutableBufferPointer { deck.render(64, into: $0.baseAddress!) }
            XCTAssertTrue(deck.publish(b))
            XCTAssertNotNil(first, "the device may still be mixing it")
            out.withUnsafeMutableBufferPointer { deck.render(64, into: $0.baseAddress!) }
            XCTAssertTrue(deck.publish(SoundProgram(voices: [], rings: [])))
        }
        XCTAssertNil(first, "let go once the device has moved two tables on")
        XCTAssertEqual(deck.rendered, 128)
        XCTAssertEqual(out, [Float](repeating: 0, count: 128))
    }
}

/// A sound device that will not start.
private final class RefusingSoundOutput: SoundOutput {
    let format = SoundFormat(sampleRate: 48_000, channels: 2)
    let maximumFramesPerRender = 512
    let outputLatency = 0.0
    var presentedSampleTime: Int64? { nil }
    var onEvent: ((SoundOutputEvent) -> Void)?
    func start(rendering: @escaping SoundRenderBlock) throws { throw SoundOutputFailure.couldNotStart("no route") }
    func stop() {}
}
