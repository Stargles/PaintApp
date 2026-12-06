/// **The platform's media layer, part 1 of 3: the sound device** — FILM_AND_SOUND.md §5.
///
/// The engine's sound code (`Engine/Audio/`) is plain Swift; everything that talks to a sound card, a
/// decoder or a movie muxer sits behind the three protocols in `Engine/Media/`, answered on Apple platforms
/// by one file each in `Platform/` (F2) the way `Executor` is answered by `AppleExecutor`, and on another
/// platform by its own (AAudio/Oboe, WASAPI). `tools/check-media-seam.py` keeps the media frameworks out of
/// everything but `Platform/`. Logic tests answer all three with fakes (`SoundMediaFakes.swift`).

/// The output's sample rate and channel count, read from the device and never assumed.
nonisolated struct SoundFormat: Equatable, Sendable {
    let sampleRate: Int
    let channels: Int
}

/// Things the device tells the transport, on the main thread.
nonisolated enum SoundOutputEvent: Equatable, Sendable {
    /// Headphones in or out, a Bluetooth route; the latency and possibly the format changed.
    case routeChanged
    /// Another app or a call took the device; playback must stop.
    case interruptionBegan
    /// The device is back; `shouldResume` is the system's advice.
    case interruptionEnded(shouldResume: Bool)
}

/// **Fills the device's next buffer**: `frames` interleaved frames of `SoundFormat.channels` samples into
/// `samples`. Called on the device's real-time thread, so it must not lock, allocate, wait or touch disk
/// (SCHEDULER.md rule 1) — in practice it is `SoundMixer.render`.
typealias SoundRenderBlock = @Sendable (_ frames: Int, _ samples: UnsafeMutablePointer<Float>) -> Void

/// **A sound device that pulls samples** — §4.2. While started it calls the render block every few
/// milliseconds; its presented time is the clock that drives the picture.
nonisolated protocol SoundOutput: AnyObject {
    /// The format the render block is asked for.
    var format: SoundFormat { get }
    /// The most frames one render call asks for, so the mixer's buffer is made once.
    var maximumFramesPerRender: Int { get }
    /// Seconds between a sample being rendered and it reaching the listener (Bluetooth: 150–300 ms).
    var outputLatency: Double { get }
    /// Samples that have reached the listener since `start` (rendered minus the latency), or nil while
    /// stopped. The sound clock: §4.2's `playbackNow` reads it while sound plays.
    var presentedSampleTime: Int64? { get }
    /// Route and interruption events, delivered on the main thread.
    var onEvent: ((SoundOutputEvent) -> Void)? { get set }

    /// Starts pulling. Throws `SoundOutputFailure` when the device will not start.
    func start(rendering: @escaping SoundRenderBlock) throws
    func stop()
}

/// Why the sound device would not start — said to the artist, and playback goes on silent.
nonisolated enum SoundOutputFailure: Error, Equatable {
    case couldNotStart(String)
}

