import Synchronization

/// **A lock-free single-producer, single-consumer ring of samples** — FILM_AND_SOUND.md §4.2: decode-ahead
/// fills it on a worker, the sound device's real-time callback drains it.
///
/// One thread writes, one thread reads, and neither ever waits, locks or allocates: the storage is made once
/// at `init`, and the two positions are monotonic counters (samples ever written, samples ever read) in
/// atomics. The writer publishes samples with a releasing store of `written` after copying them in; the
/// reader acquires `written` before copying them out, and releases `read` after, which the writer acquires
/// before reusing that room. The counters never wrap in practice (2⁶³ samples is three million years at
/// 96 kHz), so `written − read` is always the fill.
///
/// Units are `Float` samples, not frames; the producer writes whole interleaved frames, so the fill is
/// always a whole number of frames.
nonisolated final class SoundRing: @unchecked Sendable {
    /// Samples it can hold: the requested capacity rounded up to a power of two, so a position becomes an
    /// index with one mask.
    let capacity: Int
    private let mask: Int
    private let storage: UnsafeMutablePointer<Float>
    private let writePosition = Atomic<Int>(0)
    private let readPosition = Atomic<Int>(0)

    init(minimumCapacity: Int) {
        var size = 1
        while size < max(minimumCapacity, 1) { size <<= 1 }
        capacity = size
        mask = size - 1
        storage = .allocate(capacity: size)
        storage.initialize(repeating: 0, count: size)
    }

    deinit { storage.deallocate() }

    /// Samples waiting to be read. Exact on the consumer's thread; a lower bound anywhere else.
    var availableToRead: Int {
        writePosition.load(ordering: .acquiring) - readPosition.load(ordering: .relaxed)
    }

    /// Samples ever read or discarded — where the consumer is. Exact on the consumer's thread; a lower bound
    /// anywhere else.
    var samplesRead: Int { readPosition.load(ordering: .acquiring) }

    /// Samples ever written — where the producer is. Exact on the producer's thread; a lower bound anywhere
    /// else.
    var samplesWritten: Int { writePosition.load(ordering: .acquiring) }

    /// Room for samples. Exact on the producer's thread; a lower bound anywhere else.
    var availableToWrite: Int {
        capacity - (writePosition.load(ordering: .relaxed) - readPosition.load(ordering: .acquiring))
    }

    /// **Producer only.** Copies up to `count` samples in; returns how many fit.
    @discardableResult
    func write(_ source: UnsafePointer<Float>, count: Int) -> Int {
        let head = writePosition.load(ordering: .relaxed)
        let room = capacity - (head - readPosition.load(ordering: .acquiring))
        let n = min(max(count, 0), room)
        guard n > 0 else { return 0 }
        let index = head & mask
        let first = min(n, capacity - index)
        (storage + index).update(from: source, count: first)
        if n > first { storage.update(from: source + first, count: n - first) }
        writePosition.store(head + n, ordering: .releasing)
        return n
    }

    /// **Consumer only.** Copies up to `count` samples out, oldest first; returns how many there were.
    @discardableResult
    func read(into destination: UnsafeMutablePointer<Float>, count: Int) -> Int {
        let tail = readPosition.load(ordering: .relaxed)
        let n = min(max(count, 0), writePosition.load(ordering: .acquiring) - tail)
        guard n > 0 else { return 0 }
        let index = tail & mask
        let first = min(n, capacity - index)
        destination.update(from: storage + index, count: first)
        if n > first { (destination + first).update(from: storage, count: n - first) }
        readPosition.store(tail + n, ordering: .releasing)
        return n
    }

    /// **Consumer only.** Drops up to `count` of the oldest samples; returns how many there were.
    @discardableResult
    func discard(_ count: Int) -> Int {
        let tail = readPosition.load(ordering: .relaxed)
        let n = min(max(count, 0), writePosition.load(ordering: .acquiring) - tail)
        guard n > 0 else { return 0 }
        readPosition.store(tail + n, ordering: .releasing)
        return n
    }
}
