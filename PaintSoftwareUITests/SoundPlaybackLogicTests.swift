import XCTest

/// FILM_AND_SOUND.md §4.2, F3 through the document player: `CanvasManager.playbackNow` is the sound device's
/// presented time while sound plays, so the picture follows the sound — no drift over ten minutes of a device
/// whose clock is not the wall's, the device's latency waited out, a finger's hold and resume, an interruption,
/// a route change, a rate or loop change mid-play. A simulated device: its clock moves only when the test pulls.
final class SoundPlaybackLogicTests: XCTestCase {

    private let format = SoundFormat(sampleRate: 48_000, channels: 2)
    private let file = URL(fileURLWithPath: "/fixture/music.wav")
    private var executor: VirtualExecutor!
    private var device: ClockedSoundOutput!
    private var outputsMade = 0
    private var started: [JobClass] = []
    private var wall: TimeInterval = 1_000

    /// A 48-frame looping scene at 24 fps with a transport over the simulated device installed, and — unless
    /// `silent` — a quarter-second sound on frame 10.
    private func manager(latency: Int64 = 0, silent: Bool = false) -> CanvasManager {
        let manager = CanvasFixture.manager()
        CanvasFixture.setCelLayout(manager, layerIndex: 0, [(start: 0, length: 48)])
        manager.fps = 24
        manager.wallClock = { [unowned self] in wall }
        executor = VirtualExecutor()
        executor.onStart = { [unowned self] in started.append($0) }
        device = ClockedSoundOutput(format: format, latencyFrames: latency)
        let decoder = FakeSoundDecoder(files: [file: (frames: 48_000, sample: { frame, _ in Float(frame % 100) / 200 })])
        manager.sound = SoundTransport(makeOutput: { [unowned self] in outputsMade += 1; return device },
                                       decoder: decoder,
                                       scheduler: Scheduler(executor: executor,
                                                            machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4)))
        manager.soundAssetURL = { [file] _ in file }
        if !silent {
            manager.soundTracks = [SoundTrack(name: "Music", clips: [
                SoundClip(asset: SoundAssetID("music.wav"), start: SourceTime(value: 10, timescale: 1),
                          sourceIn: .zero, sourceOut: SourceTime(value: 1, timescale: 4))])]
        }
        runJobs()
        return manager
    }

    private func runJobs() {
        executor.drainMain()
        while !executor.workers.isEmpty {
            executor.runWorker()
            executor.drainMain()
        }
    }

    /// One device callback of `frames`, then the player's tick and the decode it asked for.
    private func pull(_ manager: CanvasManager, _ frames: Int) {
        device.pull(frames)
        manager.tickPlayback()
        runJobs()
    }

    /// **No drift over ten minutes.** The wall clock runs 0.1 % fast against the device — on the wall clock the
    /// picture would be 14 frames ahead of the sound by the end — and every second the frame on screen is the
    /// one the device has presented, folded into the 48-frame loop.
    func testThePictureFollowsTheSoundClockForTenMinutesWithoutDrift() {
        let manager = manager(latency: 7_201)
        manager.currentFrame = 0
        manager.play()
        XCTAssertTrue(manager.sound.isSounding)
        for second in 1...600 {
            wall += 1.001
            pull(manager, 48_000)
            let presented = Int64(second) * 48_000 - 7_201
            XCTAssertEqual(manager.currentFrame, Int(presented * 24 / 48_000) % 48, "second \(second)")
            if manager.currentFrame != Int(presented * 24 / 48_000) % 48 { break }
        }
        XCTAssertEqual(manager.sound.underruns, 0, "decode-ahead kept up for ten minutes")
        manager.stopPlayback()
    }

    /// **The latency is applied**: the picture holds the first frame until its sound reaches the listener.
    func testThePictureWaitsOutTheDevicesLatency() {
        let manager = manager(latency: 7_200)   // 150 ms
        manager.currentFrame = 0
        manager.play()
        pull(manager, 7_200 + 1_999)
        XCTAssertEqual(manager.currentFrame, 0, "frame 1's sound has not reached the listener")
        pull(manager, 2)
        XCTAssertEqual(manager.currentFrame, 1)
        manager.stopPlayback()
    }

    /// A finger on the canvas holds the picture and silences sound; the resume is cued a moment ahead, and the
    /// picture waits for that cue to be heard rather than running ahead of it.
    func testAHoldSilencesSoundAndTheResumeWaitsForItToBeHeard() {
        let manager = manager()
        manager.currentFrame = 0
        manager.play()
        pull(manager, 10_500)
        XCTAssertEqual(manager.currentFrame, 5)
        manager.holdPlayback()
        pull(manager, 2_000)
        XCTAssertEqual(manager.currentFrame, 5, "held")
        manager.releasePlaybackHold()
        XCTAssertEqual(manager.sound.cue?.entryFrame, 5)
        XCTAssertEqual(manager.sound.cue?.origin, 12_500 + 2_400, "50 ms ahead of what the device has mixed")
        pull(manager, 2_400 + 1_999)
        XCTAssertEqual(manager.currentFrame, 5, "frame 6 is not heard yet")
        pull(manager, 2)
        XCTAssertEqual(manager.currentFrame, 6)
        manager.stopPlayback()
    }

    func testAnInterruptionStopsPlaybackAndTheDevice() {
        let manager = manager()
        manager.play()
        pull(manager, 4_800)
        device.send(.interruptionBegan)
        XCTAssertFalse(manager.isPlaying)
        XCTAssertFalse(manager.sound.isSounding)
        XCTAssertNil(device.presentedSampleTime)
    }

    /// A route change restarts the device from the playhead on the same time line: the picture neither jumps
    /// nor stalls, and the new device's clock drives it.
    func testARouteChangeRestartsTheDeviceFromThePlayhead() {
        let manager = manager()
        manager.currentFrame = 0
        manager.play()
        pull(manager, 10_500)
        XCTAssertEqual(manager.currentFrame, 5)
        device.send(.routeChanged)
        XCTAssertEqual(device.starts, 2)
        XCTAssertEqual(manager.sound.cue?.entryFrame, 5)
        pull(manager, 1_999)
        XCTAssertEqual(manager.currentFrame, 5)
        pull(manager, 2)
        XCTAssertEqual(manager.currentFrame, 6)
        manager.stopPlayback()
    }

    func testStoppingStopsTheDeviceAndParksPrefetchAtTheNextEntry() {
        let manager = manager()
        manager.play()
        pull(manager, 4_800)
        started = []
        manager.stopPlayback()
        XCTAssertFalse(manager.sound.isSounding)
        XCTAssertNil(device.presentedSampleTime)
        XCTAssertEqual(manager.playbackNow(), wall, "the wall clock again")
        XCTAssertEqual(Set(started), [.soon], "parked: R2 prefetch for the next play")
    }

    /// **A document with no sound is untouched**: no device is made, nothing is decoded, and the player's
    /// clock is the wall clock — playback exactly as before F3.
    func testWithoutSoundNoDeviceIsMadeAndTheWallClockPlays() {
        let manager = manager(silent: true)
        manager.currentFrame = 0
        manager.play()
        XCTAssertEqual(manager.playbackNow(), wall)
        wall += 2.5 / 24
        manager.tickPlayback()
        XCTAssertEqual(manager.currentFrame, 2)
        manager.stopPlayback()
        XCTAssertEqual(outputsMade, 0)
        XCTAssertTrue(started.isEmpty)
    }

    func testARateChangeMidPlayCuesSoundAtTheNewRate() {
        let manager = manager()
        manager.currentFrame = 0
        manager.play()
        pull(manager, 10_500)
        manager.fps = 12
        XCTAssertEqual(manager.sound.cue?.fps, 12)
        XCTAssertEqual(manager.sound.cue?.entryFrame, 5)
        manager.stopPlayback()
    }

    func testALoopMarkerMovedMidPlayIsFollowedOnTheNextTick() {
        let manager = manager()
        manager.currentFrame = 0
        manager.play()
        pull(manager, 4_100)
        manager.loopStartFrame = 2
        manager.loopEndFrame = 9
        pull(manager, 100)
        XCTAssertEqual(manager.sound.cue?.range, 2...9)
        XCTAssertEqual(manager.sound.cue?.looping, true)
        manager.stopPlayback()
    }

    func testSoundThatCannotPlayIsSaidAndThePictureGoesOn() {
        let manager = manager()
        manager.soundAssetURL = { _ in nil }
        manager.soundTracks = [SoundTrack(name: "Lost", clips: [
            SoundClip(asset: SoundAssetID("lost.wav"), start: .zero, sourceIn: .zero, sourceOut: SourceTime(value: 1, timescale: 1))])]
        manager.currentFrame = 0
        XCTAssertEqual(manager.notice?.kind, .soundUnavailable("“lost.wav” is missing."))
        manager.play()
        pull(manager, 2_100)
        XCTAssertEqual(manager.currentFrame, 1, "the picture plays on")
        manager.stopPlayback()
    }
}

/// **A sound device that keeps only its clock** — `FakeSoundOutput` keeps every sample, which ten minutes of
/// stereo would make 230 MB of.
private final class ClockedSoundOutput: SoundOutput {
    let format: SoundFormat
    let maximumFramesPerRender = 1_024
    let latencyFrames: Int64
    var onEvent: ((SoundOutputEvent) -> Void)?
    private(set) var starts = 0
    private var render: SoundRenderBlock?
    private var rendered: Int64 = 0
    private var scratch: [Float]

    init(format: SoundFormat, latencyFrames: Int64) {
        self.format = format
        self.latencyFrames = latencyFrames
        scratch = [Float](repeating: 0, count: 48_000 * format.channels)
    }

    var outputLatency: Double { Double(latencyFrames) / Double(format.sampleRate) }
    var presentedSampleTime: Int64? { render == nil ? nil : max(0, rendered - latencyFrames) }

    func start(rendering: @escaping SoundRenderBlock) throws {
        render = rendering
        rendered = 0
        starts += 1
    }

    func stop() { render = nil }

    func pull(_ frames: Int) {
        guard let render else { return }
        var done = 0
        while done < frames {
            let count = min(48_000, frames - done)
            scratch.withUnsafeMutableBufferPointer { render(count, $0.baseAddress!) }
            done += count
        }
        rendered += Int64(frames)
    }

    func send(_ event: SoundOutputEvent) { onEvent?(event) }
}
