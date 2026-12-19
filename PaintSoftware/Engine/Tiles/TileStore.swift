import Foundation

/// **Whether a tile can be made again**, which decides what leaving memory costs it.
nonisolated enum TileOrigin: Equatable, Sendable {
    /// A leaf tile a walk or composite makes again in about `ms`. Leaving memory without a file just drops it.
    case rebuildable(ms: Double)
    /// The artist's pixels (a raster cel's tile, an undo step's): no rebuild. They leave memory only for the
    /// disk, written first — never dropped.
    case irreplaceable
}

/// How a missing tile is made again — the store's third tier.
nonisolated struct TileRebuild {
    /// About how long `make` takes: what the budget weighs a resident copy's worth by.
    let ms: Double
    let make: () -> Tile?
}

/// Where the store holds a tile now.
nonisolated enum TileState: Equatable, Sendable {
    /// A directory entry only: no memory charged, no file.
    case empty, solid
    case resident(alsoOnDisk: Bool)
    case onDisk
}

/// **The tile store: three tiers behind one lookup** — VIEWPORT_RENDER.md §2.1. A tile is in memory
/// (a `MemoryBudget` entry), on disk (one LZ4 file, `TileCodec`) or gone and **rebuilt** by the caller's
/// closure. `tile(for:rebuild:)` walks the tiers in that order.
///
/// - **Empty and single-colour tiles are directory entries** (owner, Dec 6: *"most of it is probably going to
///   be just white"*): no budget bytes, no file, no decode — the answer is `.empty` or `.solid(colour)` and
///   the compositor fills.
/// - **Memory is the one budget's** (`MemoryBudget`): each resident tile is an entry that states how soon it
///   is wanted (`nextUse`) and what getting it back costs (`.rebuild`, `.disk` or `.never`), and the
///   manager's one eviction order picks the victim. The store never decides *which* tile goes, only *how*:
///   a victim is written first if the artist's data (`irreplaceable`) or if a spill was asked (stated
///   `.unlikely`: R3 writes it, so a later read is a decode and not a walk); otherwise it is dropped.
/// - **Disk is bounded** by `diskLimit`, a closure the caller answers from the machine — with a `DiskLedger`, the
///   one limit bakes and every spilling store share (TODO 9 (d)), less what the others hold. A rebuildable tile
///   that does not fit is dropped. A tile that cannot be rebuilt stays charged until a retry succeeds
///   or its owner lets go. New edits must wait for that space (`admitEdit`).
/// - **A key names its tile's content** (`TileKey`), so a tile is immutable under its key; an edit is a new
///   key, and `put` under an existing key replaces the old slot and deletes its file.
///
/// Locking: one lock guards the directory and is **never held across the budget, a file or a rebuild** —
/// the budget calls back (`evict`, `spill`) into this store, so calling it under the lock would deadlock a
/// synchronous spiller. Nothing here uses Dispatch or UIKit (SCHEDULER.md's seam).
nonisolated final class TileStore: @unchecked Sendable {

    /// What a read cost, for the gate (§2.8: the gate counts R1 tile reads) and the tests.
    struct Counters: Equatable, Sendable {
        var residentHits = 0
        var diskReads = 0
        var diskWrites = 0
        var rebuilds = 0
        /// Resident pixels let go (dropped or written out).
        var evictions = 0
        /// Files that did not decode — the tile is treated as missing.
        var corruptFiles = 0
        /// An irreplaceable tile that could not be written: kept in memory, over the budget.
        var failedWrites = 0
    }

    /// About what reading a tile back from disk costs, per tile: a 256 KiB LZ4 decode (INFERRED from
    /// PERFORMANCE §10.2's ~1.5 ms per 8 MiB of cel art, with headroom for the read).
    static let diskReadMs = 0.5

    private enum Kind { case empty, solid(UInt32), pixels }

    private final class Slot {
        let id: UInt64
        let origin: TileOrigin
        let kind: Kind
        var resident: Tile?
        var file: (name: String, bytes: Int)?
        var entry: MemoryBudget.Entry?
        init(id: UInt64, origin: TileOrigin, kind: Kind, resident: Tile?) {
            self.id = id
            self.origin = origin
            self.kind = kind
            self.resident = resident
        }
        var isRebuildable: Bool { if case .rebuildable = origin { true } else { false } }
    }

    private let budget: MemoryBudget
    private let files: TileFiles
    private let diskLimit: () -> Int
    private let name: String

    private let lock = NSLock()
    private var slots: [TileKey: Slot] = [:]
    private var nextSlotID: UInt64 = 0
    private var nextFileSerial: UInt64 = 0
    private var heldDiskBytes = 0
    /// A file already admitted counts while its write runs with the lock released.
    private var writingBytes = 0
    private var blocked: [UInt64: MemoryBudget.Entry] = [:]
    private var retryQueued = false
    private var stored = Counters()

    /// The ledger this store's disk counts in, when it shares the one limit with others.
    private let ledger: DiskLedger?

    /// `name` is the budget's name for this store's entries (the census groups by it). With a `ledger`, `diskLimit`
    /// is the one limit the ledger's holders share (TODO 9 (d)) and this store's room is it less what the others
    /// hold; without, it is this store's own.
    init(budget: MemoryBudget, files: TileFiles, diskLimit: @escaping () -> Int, ledger: DiskLedger? = nil,
         name: String = "Tile") {
        self.budget = budget
        self.files = files
        self.diskLimit = diskLimit
        self.ledger = ledger
        self.name = name
        ledger?.register(self) { [weak self] in self?.diskBytes ?? 0 }
    }

    // MARK: - Reading

    var counters: Counters { lock.lock(); defer { lock.unlock() }; return stored }
    var diskBytes: Int { lock.lock(); defer { lock.unlock() }; return heldDiskBytes + writingBytes }
    var tileCount: Int { lock.lock(); defer { lock.unlock() }; return slots.count }

    /// The last spill failed. Keep the picture readable, ask the usual background writer to try
    /// again, and decline a new edit while it is outstanding. No volume queries on a touch.
    func admitEdit() -> Bool {
        lock.lock()
        guard !blocked.isEmpty else { lock.unlock(); return true }
        guard !retryQueued else { lock.unlock(); return false }
        retryQueued = true
        lock.unlock()
        budget.spiller { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let retry = Array(self.blocked.values)
            self.lock.unlock()
            for entry in retry { entry.setNextUse(.unlikely) }
            self.lock.lock()
            self.retryQueued = false
            self.lock.unlock()
        }
        lock.lock(); defer { lock.unlock() }
        return blocked.isEmpty
    }

    func state(of key: TileKey) -> TileState? {
        lock.lock(); defer { lock.unlock() }
        guard let slot = slots[key] else { return nil }
        switch slot.kind {
        case .empty: return .empty
        case .solid: return .solid
        case .pixels: return slot.resident != nil ? .resident(alsoOnDisk: slot.file != nil) : .onDisk
        }
    }

    /// **The tile, from the first tier that has it**: the directory (empty, one colour), memory, disk, then
    /// `rebuild`. Nil when no tier has it and there is no rebuild (or it answered nil). A tile read is stated
    /// wanted as `nextUse`; a tile that comes back from disk or a rebuild is charged to the budget again.
    func tile(for key: TileKey, nextUse: MemoryBudget.NextUse = .now, rebuild: TileRebuild? = nil) -> TileContent? {
        lock.lock()
        let slot = slots[key]
        if let slot {
            switch slot.kind {
            case .empty: lock.unlock(); return .empty
            case .solid(let pixel): lock.unlock(); return .solid(pixel)
            case .pixels:
                if let tile = slot.resident {
                    stored.residentHits += 1
                    let entry = slot.entry
                    lock.unlock()
                    entry?.setNextUse(nextUse)
                    entry?.touch()
                    return .pixels(tile)
                }
            }
        }
        let file = slot?.file
        lock.unlock()
        if let slot, let file {
            if let tile = loadFromDisk(slot, key: key, file: file, nextUse: nextUse) { return .pixels(tile) }
        }
        guard let rebuild else { return nil }
        lock.lock(); stored.rebuilds += 1; lock.unlock()
        guard let made = rebuild.make() else { return nil }
        put(made, for: key, origin: .rebuildable(ms: rebuild.ms), nextUse: nextUse)
        return made.content
    }

    private func loadFromDisk(_ slot: Slot, key: TileKey, file: (name: String, bytes: Int), nextUse: MemoryBudget.NextUse) -> Tile? {
        let tile = files.read(name: file.name).flatMap(TileCodec.decode)
        lock.lock()
        stored.diskReads += 1
        guard slots[key] === slot else { lock.unlock(); return tile }
        guard let tile else {
            // The file is gone or damaged: the tile is missing, and an irreplaceable one is lost loudly
            // (the counter), never read as empty.
            stored.corruptFiles += 1
            slots.removeValue(forKey: key)
            heldDiskBytes -= file.bytes
            lock.unlock()
            files.remove(name: file.name)
            slot.entry?.update(bytes: 0)
            return nil
        }
        let kept = slot.resident ?? tile
        slot.resident = kept
        var entry = slot.entry
        lock.unlock()
        if entry == nil {
            // A tile written straight to disk (`putOnDisk`) has no entry until it is first read back.
            let id = slot.id
            let made = budget.entry(name, nextUse: nextUse, comesBack: .disk(ms: Self.diskReadMs),
                                    spill: { [weak self] in self?.spill(key, id: id) ?? false },
                                    evict: { [weak self] in self?.evict(key, id: id) })
            lock.lock()
            if slots[key] === slot, slot.entry == nil { slot.entry = made; entry = made }
            lock.unlock()
        }
        // Stated before it is charged: an entry still `.unlikely` from its spill would be spilled again the
        // moment it holds bytes.
        entry?.setNextUse(nextUse)
        entry?.setComesBack(.disk(ms: Self.diskReadMs))
        entry?.update(bytes: kept.byteCount)
        budget.settle(keeping: entry)
        return kept
    }

    // MARK: - Writing

    /// **Stores `tile` under `key`**, replacing what the key held (its file is deleted). An empty or
    /// single-colour tile becomes a directory entry and costs nothing; any other is resident and charged.
    func put(_ tile: Tile, for key: TileKey, origin: TileOrigin, nextUse: MemoryBudget.NextUse = .soon(rank: 0)) {
        put(content: tile.content, for: key, origin: origin, nextUse: nextUse, settle: true)
    }

    /// A raster landing charges its entire edit here and schedules one settlement for the batch.
    func put(content: TileContent, for key: TileKey, origin: TileOrigin,
             nextUse: MemoryBudget.NextUse, settle: Bool) {
        let kind: Kind, resident: Tile?
        switch content {
        case .empty: kind = .empty; resident = nil
        case .solid(let pixel): kind = .solid(pixel); resident = nil
        case .pixels(let tile): kind = .pixels; resident = tile
        }
        lock.lock()
        nextSlotID += 1
        let slot = Slot(id: nextSlotID, origin: origin, kind: kind, resident: resident)
        let replaced = slots.updateValue(slot, forKey: key)
        lock.unlock()
        if let replaced { discard(replaced) }
        guard let resident else { return }

        let id = slot.id
        let entry = budget.entry(name, nextUse: nextUse, comesBack: origin.comesBack,
                                 spill: { [weak self] in self?.spill(key, id: id) ?? false },
                                 evict: { [weak self] in self?.evict(key, id: id) })
        lock.lock()
        if slots[key] === slot { slot.entry = entry }
        lock.unlock()
        entry.update(bytes: resident.byteCount)
        if settle { budget.settle(keeping: entry) }
    }

    /// States how soon the tile is next used — the budget's first eviction key. `.unlikely` also asks the budget
    /// to write it out (R3) and let its bytes go.
    /// **Stores `tile` straight on disk**, never resident — a background writer handing over pixels it already holds
    /// elsewhere (a leaf tile cut from a layer picture, R3), so the budget never has to spill them a second time.
    /// Empty and single-colour tiles are directory entries as `put` makes them. False, with nothing stored, when the
    /// write was declined (over the disk limit) or failed — the tile is simply not kept.
    @discardableResult
    func putOnDisk(_ tile: Tile, for key: TileKey, origin: TileOrigin) -> Bool {
        let kind: Kind
        switch tile.content {
        case .empty: kind = .empty
        case .solid(let pixel): kind = .solid(pixel)
        case .pixels: kind = .pixels
        }
        var file: (name: String, bytes: Int)?
        if case .pixels = kind {
            guard case .written(let name, let bytes) = persist(tile, origin: origin) else { return false }
            file = (name, bytes)
        }
        lock.lock()
        nextSlotID += 1
        let slot = Slot(id: nextSlotID, origin: origin, kind: kind, resident: nil)
        slot.file = file
        if let file { writingBytes -= file.bytes; heldDiskBytes += file.bytes }
        let replaced = slots.updateValue(slot, forKey: key)
        lock.unlock()
        if let replaced { discard(replaced) }
        return true
    }

    func setNextUse(_ nextUse: MemoryBudget.NextUse, for key: TileKey) {
        lock.lock()
        let entry = slots[key]?.entry
        lock.unlock()
        entry?.setNextUse(nextUse)
    }

    func remove(_ key: TileKey) {
        lock.lock()
        let slot = slots.removeValue(forKey: key)
        lock.unlock()
        if let slot { discard(slot) }
    }

    /// Everything: every entry released, every file deleted.
    func removeAll() {
        lock.lock()
        let all = Array(slots.values)
        slots.removeAll()
        blocked.removeAll()
        heldDiskBytes = 0
        lock.unlock()
        all.forEach { $0.entry?.update(bytes: 0) }
        files.removeAll()
    }

    /// A slot that left the directory: its file goes and its entry stops being charged.
    private func discard(_ slot: Slot) {
        lock.lock()
        let file = slot.file
        blocked[slot.id] = nil
        slot.file = nil
        slot.resident = nil
        if let file { heldDiskBytes -= file.bytes }
        lock.unlock()
        if let file { files.remove(name: file.name) }
        slot.entry?.update(bytes: 0)
    }

    // MARK: - Leaving memory

    private enum Persisted { case written(name: String, bytes: Int), declined, failed }

    /// Reserve space before releasing the lock to write. Declining a rebuildable tile drops it.
    /// A failed write of irreplaceable pixels, including lack of space, must keep its resident copy.
    private func persist(_ tile: Tile, origin: TileOrigin) -> Persisted {
        let data = TileCodec.encode(tile)
        let limit = diskLimit() - (ledger?.heldBytes(excluding: self) ?? 0)
        lock.lock()
        guard heldDiskBytes + writingBytes + data.count <= limit else {
            lock.unlock()
            return origin == .irreplaceable ? .failed : .declined
        }
        writingBytes += data.count
        nextFileSerial += 1
        let fileName = String(nextFileSerial, radix: 16) + ".tile"
        lock.unlock()
        let written = files.write(data, name: fileName)
        lock.lock()
        guard written else { writingBytes -= data.count; lock.unlock(); return .failed }
        stored.diskWrites += 1
        lock.unlock()
        return .written(name: fileName, bytes: data.count)
    }

    /// Lets go of a slot's resident pixels (the lock is held): a tile with a file stays in the directory,
    /// one without is gone — only a rebuildable tile ever reaches here without a file.
    private func dropResidentLocked(_ slot: Slot, key: TileKey) {
        slot.resident = nil
        stored.evictions += 1
        if slot.file == nil { slots.removeValue(forKey: key) }
    }

    /// **The budget took this entry** (its charge is already off). Dropped if it can come back; written first
    /// if it is the artist's and has no file yet.
    private func evict(_ key: TileKey, id: UInt64) {
        lock.lock()
        guard let slot = slots[key], slot.id == id, let tile = slot.resident else { lock.unlock(); return }
        if slot.file != nil || slot.isRebuildable {
            dropResidentLocked(slot, key: key)
            lock.unlock()
            return
        }
        lock.unlock()
        let result = persist(tile, origin: slot.origin)
        lock.lock()
        if case .written(_, let bytes) = result { writingBytes -= bytes }
        guard slots[key] === slot, slot.file == nil else {
            lock.unlock()
            if case .written(let written, _) = result { files.remove(name: written) }
            return
        }
        if case .written(let written, let bytes) = result {
            slot.file = (written, bytes)
            blocked[id] = nil
            heldDiskBytes += bytes
            dropResidentLocked(slot, key: key)
            lock.unlock()
        } else {
            // It could not be written, and the artist's pixels are not dropped: held in memory and charged
            // again, stated `.now` so the budget does not take it again in a loop it cannot win. The next
            // read states it wanted as it likes, and the next eviction tries the write again.
            stored.failedWrites += 1
            blocked[id] = slot.entry
            let entry = slot.entry
            lock.unlock()
            entry?.setNextUse(.now)
            entry?.update(bytes: tile.byteCount)
        }
    }

    /// **The budget asks for this entry's bytes on disk** (it is `.unlikely`): write, then drop the pixels.
    /// False keeps them — a write that failed, or a tile wanted again meanwhile.
    private func spill(_ key: TileKey, id: UInt64) -> Bool {
        lock.lock()
        guard let slot = slots[key], slot.id == id, let tile = slot.resident else { lock.unlock(); return false }
        if slot.file != nil {
            dropResidentLocked(slot, key: key)
            lock.unlock()
            return true
        }
        let entry = slot.entry
        lock.unlock()
        let result = persist(tile, origin: slot.origin)
        let wanted = entry?.nextUse != .unlikely
        lock.lock()
        if case .written(_, let bytes) = result { writingBytes -= bytes }
        guard slots[key] === slot, slot.file == nil else {
            lock.unlock()
            if case .written(let written, _) = result { files.remove(name: written) }
            return false
        }
        switch result {
        case .written(let written, let bytes):
            slot.file = (written, bytes)
            blocked[id] = nil
            heldDiskBytes += bytes
            if wanted { lock.unlock(); entry?.setComesBack(.disk(ms: Self.diskReadMs)); return false }
            dropResidentLocked(slot, key: key)
            lock.unlock()
            return true
        case .declined:
            // Rebuildable and the disk is full: it is simply not kept.
            if wanted { lock.unlock(); return false }
            dropResidentLocked(slot, key: key)
            lock.unlock()
            return true
        case .failed:
            if slot.origin == .irreplaceable {
                stored.failedWrites += 1
                blocked[id] = slot.entry
            }
            lock.unlock()
            return false
        }
    }
}

private extension TileOrigin {
    var comesBack: MemoryBudget.ComesBack {
        switch self {
        case .rebuildable(let ms): .rebuild(ms: ms)
        case .irreplaceable: .never
        }
    }
}
