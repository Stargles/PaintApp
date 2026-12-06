import AVFoundation
import Foundation
import Synchronization

/// **`SoundOutput` on Apple platforms**: an `AVAudioEngine` pulling an `AVAudioSourceNode` (FILM_AND_SOUND.md
/// §4.2, §5), with the session set to `.playback` so sound plays with the ring/silent switch on.
///
/// The format is the output hardware's own rate and channel count, read when asked and fixed at `start`. The
/// engine takes only non-interleaved float from a source node (an interleaved one is refused at `connect`), so
/// the render block fills a scratch buffer made once at `start` and the callback spreads it into the device's
/// channel buffers: nothing is allocated, locked or waited on on the real-time thread (SCHEDULER.md rule 1,
/// FILM §7 risk 3) — the work there besides the block is that copy and one atomic add.
///
/// Driven from the main thread (start, stop, events); the device's thread touches only `counter` and the scratch
/// buffer, so the observers' main-queue closures may hold it.
nonisolated final class AppleSoundOutput: SoundOutput, @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var started: SoundFormat?
    private let counter = RenderedFrames()
    private var observers: [NSObjectProtocol] = []

    var onEvent: ((SoundOutputEvent) -> Void)?

    init() {
        let center = NotificationCenter.default
        func observe(_ name: Notification.Name, _ object: AnyObject?,
                     _ event: @escaping (Notification) -> SoundOutputEvent?) {
            observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
                guard let self, let event = event(note) else { return }
                self.onEvent?(event)
            })
        }
        // The engine stops itself when the hardware's format changes; the transport restarts it.
        observe(.AVAudioEngineConfigurationChange, engine) { _ in .routeChanged }
        #if !os(macOS)
        observe(AVAudioSession.routeChangeNotification, nil) { _ in .routeChanged }
        observe(AVAudioSession.interruptionNotification, nil) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return nil }
            switch type {
            case .began: return .interruptionBegan
            case .ended:
                let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                    .map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
                return .interruptionEnded(shouldResume: options.contains(.shouldResume))
            @unknown default: return nil
            }
        }
        #endif
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        stop()
    }

    var format: SoundFormat {
        if let started { return started }
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        return SoundFormat(sampleRate: Int(hardware.sampleRate.rounded()), channels: Int(hardware.channelCount))
    }

    var maximumFramesPerRender: Int { Int(engine.outputNode.auAudioUnit.maximumFramesToRender) }

    var outputLatency: Double {
        #if os(macOS)
        engine.outputNode.presentationLatency
        #else
        AVAudioSession.sharedInstance().outputLatency + AVAudioSession.sharedInstance().ioBufferDuration
        #endif
    }

    var presentedSampleTime: Int64? {
        guard let started else { return nil }
        let latency = Int64((outputLatency * Double(started.sampleRate)).rounded())
        return max(0, counter.frames.load(ordering: .relaxed) - latency)
    }

    func start(rendering: @escaping SoundRenderBlock) throws {
        stop()
        #if !os(macOS)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { throw SoundOutputFailure.couldNotStart(error.localizedDescription) }
        #endif
        let format = self.format
        guard format.sampleRate > 0, format.channels > 0,
              let planar = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(format.sampleRate),
                                         channels: AVAudioChannelCount(format.channels), interleaved: false) else {
            throw SoundOutputFailure.couldNotStart("The sound device reports no output.")
        }
        let counter = self.counter
        counter.frames.store(0, ordering: .relaxed)
        let scratch = Scratch(frames: max(maximumFramesPerRender, 1), channels: format.channels)
        let source = AVAudioSourceNode(format: planar) { _, _, frameCount, bufferList in
            scratch.render(Int(frameCount), into: UnsafeMutableAudioBufferListPointer(bufferList), with: rendering)
            counter.frames.add(Int64(frameCount), ordering: .relaxed)
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: planar)
        engine.prepare()
        do { try engine.start() }
        catch {
            engine.detach(source)
            throw SoundOutputFailure.couldNotStart(error.localizedDescription)
        }
        self.source = source
        started = format
    }

    func stop() {
        guard let source else { return }
        engine.stop()
        engine.detach(source)
        self.source = nil
        started = nil
        #if !os(macOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

/// Frames the device has pulled since `start`: written on the real-time thread, read anywhere.
nonisolated private final class RenderedFrames: Sendable {
    let frames = Atomic<Int64>(0)
}

/// **The mixer's interleaved buffer, made once at `start`** and touched only by the device's thread.
nonisolated private final class Scratch: @unchecked Sendable {
    private let samples: UnsafeMutablePointer<Float>
    private let capacity: Int
    private let channels: Int

    init(frames: Int, channels: Int) {
        capacity = frames
        self.channels = channels
        samples = .allocate(capacity: frames * channels)
    }

    deinit { samples.deallocate() }

    /// Renders `frames` interleaved frames in pieces of at most `capacity` and spreads each into the device's
    /// one-buffer-per-channel list.
    func render(_ frames: Int, into buffers: UnsafeMutableAudioBufferListPointer, with block: SoundRenderBlock) {
        var done = 0
        while done < frames {
            let count = min(capacity, frames - done)
            block(count, samples)
            for (channel, buffer) in buffers.enumerated() where channel < channels {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for frame in 0..<count { data[done + frame] = samples[frame * channels + channel] }
            }
            done += count
        }
    }
}
