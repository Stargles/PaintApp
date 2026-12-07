import Synchronization

/// **One voice table the device mixes from** — the voices of every part heard soon, in memory made once on
/// the main thread and only read on the device's. It keeps the rings its voices reach unretained alive for as
/// long as it lives (`SoundVoice`), and `SoundDeck` keeps it alive for as long as the device may read it.
nonisolated final class SoundProgram: @unchecked Sendable {
    let voices: UnsafeMutableBufferPointer<SoundVoice>
    private let rings: [SoundRing]

    init(voices: [SoundVoice], rings: [SoundRing]) {
        self.voices = .allocate(capacity: voices.count)
        _ = self.voices.initialize(from: voices)
        self.rings = rings
    }

    deinit {
        voices.deinitialize()
        voices.deallocate()
    }
}

/// **The real-time side of the transport** — FILM_AND_SOUND.md §4.2: what the sound device's callback runs,
/// and the hand-off of voice tables to it.
///
/// The callback (`render`) obeys SCHEDULER.md rule 1 on a thread that is not main: it loads the newest voice
/// table, mixes it (`SoundMixer`, whose one buffer was made at `init`), and counts — atomics only, no lock, no
/// allocation, no wait.
///
/// **The hand-off** is two slots and two counters. The main thread writes a table into the slot the device
/// is not reading and releases `published`; the callback acquires it and releases `taken` before it reads
/// the slot. Main publishes again only once `taken` has caught up — the device has moved off the older slot,
/// so the table in it can be let go — and otherwise keeps the table and tries again on its next tick
/// (`SoundTransport`): main never waits. A table is let go on main, never on the device's thread.
///
/// The device's time line is `rendered`: frames the callback has mixed since the deck was made, which is
/// the time line `SoundCue` places parts on.
nonisolated final class SoundDeck: @unchecked Sendable {
    let channels: Int
    private let mixer: SoundMixer
    private let slots: UnsafeMutablePointer<Unmanaged<SoundProgram>?>
    private let published = Atomic<Int>(0)
    private let taken = Atomic<Int>(0)
    private let renderedFrames = Atomic<Int64>(0)
    private let underrunFrames = Atomic<Int64>(0)

    init(channels: Int, maximumFrames: Int) {
        self.channels = max(channels, 1)
        mixer = SoundMixer(channels: channels, maximumFrames: maximumFrames)
        slots = .allocate(capacity: 2)
        slots.initialize(repeating: nil, count: 2)
    }

    deinit {
        for slot in 0..<2 { slots[slot]?.release() }
        slots.deinitialize(count: 2)
        slots.deallocate()
    }

    /// **The device's callback**: `frames` frames of the newest table's mix into `samples`.
    func render(_ frames: Int, into samples: UnsafeMutablePointer<Float>) {
        let generation = published.load(ordering: .acquiring)
        taken.store(generation, ordering: .releasing)
        let start = renderedFrames.load(ordering: .relaxed)
        var underrun = 0
        if let program = slots[generation & 1] {
            underrun = program._withUnsafeGuaranteedRef {
                mixer.render(at: start, frames: frames, into: samples, voices: UnsafeBufferPointer($0.voices))
            }
        } else {
            samples.update(repeating: 0, count: frames * channels)
        }
        renderedFrames.store(start + Int64(frames), ordering: .releasing)
        if underrun > 0 { underrunFrames.add(Int64(underrun), ordering: .relaxed) }
    }

    /// Frames mixed since the deck was made — the next frame the device will ask for.
    var rendered: Int64 { renderedFrames.load(ordering: .acquiring) }

    /// Frames a voice owed and its ring did not hold, heard as silence (`SoundMixer.render`).
    var underruns: Int64 { underrunFrames.load(ordering: .relaxed) }

    /// **Main thread.** Hands the device `program`. False, with nothing changed, while the device has not yet
    /// taken the table published before — try again later.
    @discardableResult
    func publish(_ program: SoundProgram) -> Bool {
        let current = published.load(ordering: .relaxed)
        guard taken.load(ordering: .acquiring) == current else { return false }
        let next = current + 1
        slots[next & 1]?.release()
        slots[next & 1] = .passRetained(program)
        published.store(next, ordering: .releasing)
        return true
    }
}
