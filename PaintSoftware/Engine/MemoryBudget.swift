import Foundation
import os
import Synchronization

/// **The memory manager: the one admission point for every canvas-sized allocation, and the only
/// thing that decides what is let go** — SCHEDULER.md rule 5, SCHEDULER_DESIGN.md §3.
///
/// Before the one budget, each cache owned its own ceiling and the app reached 1.9–2.5 GB against the
/// iPad 9's 1,850 MiB limit (TODO.md queue (1)). Now there is one number, and two kinds of thing are
/// charged against it:
///
/// - **Entries** — memory a feature keeps between jobs: a layer's picture, a memoized flatten, a
///   decoded frame, an undo step. **A feature states facts about each and never frees on its own**
///   (design §3, item 9 (a)): how soon it is next used (`NextUse`), and what it costs to get back
///   (`ComesBack`). The manager alone decides when, in one order across every feature (`victims`).
/// - **Grants** — memory a job is about to allocate and will give back (`admit`): asked once at its
///   peak and granted whole or not at all, so nothing is refused part-way and no job holding memory
///   waits for more.
///
/// **Who may take what** (item 9 (b), (c)):
/// - R1 (`JobClass.answer`, the answer to what the artist just did) may evict anything not on screen,
///   and is the only class that may take the **reserve** (`answerReserveBytes`: one picture and a half
///   at the open canvas, at most a fifth of the budget) or go below a feature's **floor**.
/// - R2 and R3 evict only what is `.unlikely` to be used and can be rebuilt or reloaded — never a
///   `.never` entry (user data: an undo step), never below a floor, never into the reserve. What does
///   not fit is refused at once; the job keeps what it had and asks again later, holding nothing.
/// - Victims go by `NextUse` (least needed first), then **cost to get back per byte freed, cheapest
///   first** (a decoded frame reloads from disk in milliseconds; a layer's walk takes half a second;
///   an undo step never comes back), then least recently used.
///
/// **The device's own valve is inside this, not beside it.** On a device `os_proc_available_memory()`
/// is the bytes left before jetsam, and it moves for reasons the app does not control. Admission also
/// requires that reading to exceed twice the request. The reading is 0 on the simulator and in tests,
/// where it means "no information" and the valve stays open.
nonisolated final class MemoryBudget: @unchecked Sendable {

    /// How soon an entry is next used — the first key of the eviction order.
    nonisolated enum NextUse: Comparable, Sendable {
        /// Nobody is expected to ask for it: a memo kept in case.
        case unlikely
        /// Wanted soon — rank 0 is the next frame to be played or the picture next to the one shown;
        /// a higher rank is further away and goes first.
        case soon(rank: Int)
        /// On screen or in use now. Never evicted: it frees nothing, the display holds it.
        case now

        private var order: (Int, Int) {
            switch self {
            case .unlikely: (0, 0)
            case .soon(let rank): (1, -rank)
            case .now: (2, 0)
            }
        }

        static func < (a: NextUse, b: NextUse) -> Bool { a.order < b.order }
    }

    /// What an entry costs to get back once let go — the second key of the eviction order.
    nonisolated enum ComesBack: Sendable {
        /// Made again by the walk or composite that made it, taking about `ms`.
        case rebuild(ms: Double)
        /// Read back from a file that exists, taking about `ms`.
        case disk(ms: Double)
        /// Gone for good: the artist's data. R2 and R3 may never take it.
        case never

        /// Milliseconds per MiB, `infinity` for `.never`.
        fileprivate func cost(perBytes bytes: Int) -> Double {
            let mib = Double(max(bytes, 1)) / Double(1 << 20)
            switch self {
            case .rebuild(let ms), .disk(let ms): return ms / mib
            case .never: return .infinity
            }
        }
    }

    // MARK: - The number

    /// The app's own limit on the reference device: the iPad 9 (3 GB) kills the app at 1,850 MiB,
    /// MEASURED on the device (PERFORMANCE.md §15.5).
    static let referenceAppLimitBytes = 1850 * 1024 * 1024

    /// **The share of the app's limit that canvas-sized memory may hold, and how it is derived** —
    /// two MEASURED bounds from the install gate's routine (iPad 9 simulator, 5000² × five vector
    /// layers, 2026-11-21), on the reference iPad's 1,850 MiB:
    /// - **from below**: what the scene holds on screen with the bake idle — five layer pictures and
    ///   the frame's other pictures, 667 MiB — plus a bake's peak of two frames (191 MiB). Below
    ///   **858 MiB** the bake can never start and the scene never bakes.
    /// - **from above**: the gate allows the whole app 0.63 of the limit (`CanvasManager
    ///   .gradedWorkingSetBudgetFraction`, 1,165 MiB), less what this budget is not asked about. That
    ///   is the process itself — code, its data, small allocations, Core Animation: ~100 MiB of the
    ///   footprint at the gate, MEASURED by region with `footprint` (2026-11-27) — and nothing else
    ///   canvas-sized since S4 (TODO (9)(g), SCHEDULER_DESIGN.md "S4 as built"). Above **~1,060 MiB**
    ///   the gate has no margin.
    /// 0.48 of the limit is **888 MiB**, inside both. A heavier scene moves the first bound, not the
    /// number: more or larger layers than fit refuse their pictures through the notices, and the
    /// bake waits — which is the budget doing its job rather than the app being killed.
    static let canvasFraction = 0.48

    /// The budget for a process whose limit is `appLimitBytes`.
    static func totalBytes(appLimitBytes: Int) -> Int {
        Int(Double(max(0, appLimitBytes)) * canvasFraction)
    }

    /// The limit this process runs under: on a device, what is left before jetsam plus what the
    /// process already holds, read once; elsewhere (the simulator answers 0) the reference iPad's.
    static var appLimitBytes: Int {
        let available = Int(os_proc_available_memory())
        guard available > 0 else { return referenceAppLimitBytes }
        return available + residentFootprintBytes()
    }

    /// The process's `phys_footprint` — what jetsam counts.
    static func residentFootprintBytes() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// The budget this device runs under — what `shared` starts at, and what the shares of it
    /// (`RasterResidency.shared`, the ring) are sized from, so a test narrowing `shared` cannot
    /// resize them.
    static let deviceTotalBytes = totalBytes(appLimitBytes: appLimitBytes)

    /// The one budget the app runs under. A memory warning lets go of half of what can be got back
    /// (`MemoryPressurePolicy`) and leaving the foreground all of it; a refused allocation trims like
    /// a warning. What is on screen stays, and so does what cannot be got back.
    static let shared: MemoryBudget = {
        let budget = MemoryBudget(totalBytes: deviceTotalBytes)
        MemoryPressure.startObservingSystemEvents()
        budget.pressureToken = MemoryPressure.register("MemoryBudget") { [weak budget] level in
            budget?.trim(for: level)
        }
        return budget
    }()

    private var pressureToken: MemoryPressure.Token?
    private static let log = Logger(subsystem: "Starg.PaintSoftware", category: "MemoryBudget")

    /// `budget:<held>,<grants>,<now>,<soon>,<unlikely>,<refusals>,<peak held>,<reserve>,<evictions>`
    /// in MiB (counts as counts) — the census line's field.
    var censusField: String {
        lockState(); defer { condition.unlock() }
        let live = entries.values.compactMap(\.entry)
        func sum(_ test: (NextUse) -> Bool) -> Int {
            live.filter { test($0.storedNextUse) }.reduce(0) { $0 + $1.storedBytes } >> 20
        }
        let soon = sum { if case .soon = $0 { true } else { false } }
        return "budget:\(residentBytes >> 20),\(grantedBytes >> 20),\(sum { $0 == .now }),\(soon),"
            + "\(sum { $0 == .unlikely }),\(refusalCount),\(peakHeld >> 20),\(reserve >> 20),\(evictionCount)"
    }

    /// The most this budget has held at once since launch.
    var peakHeldBytes: Int { lockState(); defer { condition.unlock() }; return peakHeld }
    private var peakHeld = 0

    /// **The answer to memory pressure** (`MemoryPressurePolicy`): a warning or a refusal lets go of
    /// half of everything not on screen, in the eviction order — so pictures that can be made again go
    /// first and undo steps only after them; leaving the foreground lets go of everything that can be
    /// got back and keeps what cannot (the artist's undo history survives a trip to another app).
    func trim(for level: MemoryPressure.Level) {
        lockState()
        let keepsNever = level.trims == .background
        let held = entries.values.compactMap(\.entry)
            .filter { $0.storedNextUse != .now && !(keepsNever && $0.isNever) }.reduce(0) { $0 + $1.storedBytes }
        let target = MemoryPressurePolicy.budget(level, normalBytes: held)
        let victims = victimsLocked(need: held - target, asker: keepsNever ? .later : .answer,
                                    ignoringFloors: true, keeping: nil)
        condition.unlock()
        victims.forEach { $0.evict() }
    }

    /// Whether the device's valve lets `bytes` be allocated with `available` bytes left before jetsam
    /// — twice the request, see the type's comment. `available <= 0` is "no information".
    static func valveAllows(_ bytes: Int, available: Int) -> Bool {
        guard available > 0 else { return true }
        return available > bytes * 2
    }

    // MARK: - State

    private let condition = NSCondition()
    private var total: Int
    private var available: Int?
    private var reserve = 0
    private var floors: [String: Int] = [:]
    private var entries: [ObjectIdentifier: Weak] = [:]
    private var residentBytes = 0 { didSet { held.store(residentBytes + grantedBytes, ordering: .relaxed) } }
    private var grantedBytes = 0 { didSet { held.store(residentBytes + grantedBytes, ordering: .relaxed) } }
    /// `residentBytes + grantedBytes`, mirrored for `heldBytesUnlocked`.
    private let held = Atomic<Int>(0)
    private var clock: UInt64 = 0
    private var refusalCount = 0
    private var evictionCount = 0
    private var roomWaiters: [() -> Void] = []

    private nonisolated struct Weak { weak var entry: Entry? }

    init(totalBytes: Int) {
        total = max(0, totalBytes)
    }

    /// The budget, in bytes. Settable for a test, or for the gate's simulated device.
    var totalBytes: Int {
        get { lockState(); defer { condition.unlock() }; return total }
        set { lockState(); total = max(0, newValue); condition.unlock(); roomReturned() }
    }

    /// Bytes the device valve reads as available, imposed by a test, or nil for the process's own
    /// `os_proc_available_memory()` — the seam that lets a test drive a nearly-full iPad's refusal.
    var availableOverrideBytes: Int? {
        get { lockState(); defer { condition.unlock() }; return available }
        set { lockState(); available = newValue; condition.unlock(); roomReturned() }
    }

    /// **The R1 reserve** (design §3, "Reservation"): bytes only an answer may be granted, so the
    /// result of what the artist just did is never refused because background work filled the
    /// budget first. Sized from the open canvas — one picture, a layer's render — and capped at a fifth
    /// of the budget, so a huge canvas cannot hand R2 and R3 nothing. Not the design's one and a half
    /// (§3): MEASURED on the playcheck, 1.5 pictures (143 MiB at 5000²) beside five shown layers left
    /// the bake's two-frame wait 149 MiB of the 190 it needs, and the scene never baked. S6's bands
    /// (≤ 96 MiB a bake) make room for the half. Set when a document opens or its canvas changes size.
    func reserveForAnswers(pictureBytes: Int) {
        lockState()
        reserve = min(max(0, pictureBytes), total / 5)
        condition.unlock()
    }

    var answerReserveBytes: Int { lockState(); defer { condition.unlock() }; return reserve }

    /// **A feature's floor** (design §3, arbitration 4): what entries named `name` may always keep
    /// against R2 and R3. R1 and a memory warning go below it.
    func setFloor(_ bytes: Int, for name: String) {
        lockState(); floors[name] = max(0, bytes); condition.unlock()
    }

    /// Everything charged: entries plus grants in flight.
    var heldBytes: Int { lockState(); defer { condition.unlock() }; return residentBytes + grantedBytes }
    /// `heldBytes` without the lock, before the charges of entries that died since the last locked
    /// operation are settled — for a sampler that may run inside an allocation on any thread.
    var heldBytesUnlocked: Int { held.load(ordering: .relaxed) }
    /// What is left before the budget is full, or before the device valve closes if that is sooner.
    var freeBytes: Int {
        lockState(); defer { condition.unlock() }
        let free = total - residentBytes - grantedBytes
        let device = available ?? Int(os_proc_available_memory())
        return device > 0 ? min(free, device / 2) : free
    }
    /// What the device valve reads: the bytes left before jetsam, or 0 where that is not known.
    var deviceAvailableBytes: Int {
        lockState(); defer { condition.unlock() }
        return available ?? Int(os_proc_available_memory())
    }
    /// Entries alone.
    var entryBytes: Int { lockState(); defer { condition.unlock() }; return residentBytes }
    /// Grants in flight.
    var inFlightBytes: Int { lockState(); defer { condition.unlock() }; return grantedBytes }
    /// What admissions this budget has refused since launch.
    var refusals: Int { lockState(); defer { condition.unlock() }; return refusalCount }
    /// Entries evicted to make room since launch.
    var evictions: Int { lockState(); defer { condition.unlock() }; return evictionCount }

    /// Bytes held by entries named `name`, and of `nextUse` if given — for tests and the census.
    func entryBytes(named name: String, nextUse: NextUse? = nil) -> Int {
        lockState(); defer { condition.unlock() }
        return entries.values.compactMap(\.entry)
            .filter { $0.name == name && (nextUse == nil || $0.storedNextUse == nextUse) }
            .reduce(0) { $0 + $1.storedBytes }
    }

    // MARK: - Entries

    /// Something a feature keeps between jobs. Created with no bytes; `update(bytes:)` charges it.
    /// Dies with its owner: an entry nothing holds is no longer charged.
    nonisolated final class Entry: @unchecked Sendable {
        let name: String
        fileprivate let budget: MemoryBudget
        fileprivate let evict: () -> Void
        // Guarded by `budget.condition`.
        fileprivate var storedBytes = 0
        /// False when the memory is already charged by the grant of the buffer it lives in
        /// (`PixelOps.drawImage`) — the entry is then only the handle that frees it.
        fileprivate let charged: Bool
        fileprivate var storedNextUse: NextUse
        fileprivate var storedComesBack: ComesBack
        fileprivate var lastUsed: UInt64 = 0
        fileprivate var isNever: Bool { if case .never = storedComesBack { true } else { false } }

        fileprivate init(name: String, budget: MemoryBudget, nextUse: NextUse, comesBack: ComesBack,
                         charged: Bool, evict: @escaping () -> Void) {
            self.name = name
            self.charged = charged
            self.budget = budget
            self.storedNextUse = nextUse
            self.storedComesBack = comesBack
            self.evict = evict
        }

        deinit { budget.forget(self) }

        /// Charges `bytes` (0 removes the charge) and marks it used. Never evicts, so it is safe
        /// under any lock; call `MemoryBudget.settle()` when none is held.
        func update(bytes: Int) { budget.set(self, bytes: bytes, touching: true) }
        /// Marks it used without changing its bytes — the order eviction reads.
        func touch() { budget.set(self, bytes: nil, touching: true) }
        /// States how soon it is next used — a picture going on or off screen, a frame about to play.
        func setNextUse(_ nextUse: NextUse) { budget.set(self, bytes: nil, nextUse: nextUse, touching: false) }
        /// States what it costs to get back — a measured walk, a file written.
        func setComesBack(_ comesBack: ComesBack) { budget.set(self, bytes: nil, comesBack: comesBack, touching: false) }
        var bytes: Int { budget.read { storedBytes } }
        var nextUse: NextUse { budget.read { storedNextUse } }
    }

    /// A weak handle to an entry, for an `evict` closure that must know which entry it is — made
    /// before the entry, filled in after.
    nonisolated final class EntryRef: @unchecked Sendable {
        weak var entry: Entry?
        init() {}
    }

    /// A new entry for the feature `name`, evicted by calling `evict` (with no budget lock held), which
    /// must free the memory — the manager has already taken the charge off.
    ///
    /// `charged: false` for memory a buffer grant already counts (`PixelOps.drawImage`): the entry then
    /// adds nothing to what is held and only names what an eviction would free — so a picture
    /// evicted from a cache while a job still draws from it stays counted until it is really gone.
    func entry(_ name: String, nextUse: NextUse, comesBack: ComesBack, charged: Bool = true,
               evict: @escaping () -> Void) -> Entry {
        Entry(name: name, budget: self, nextUse: nextUse, comesBack: comesBack, charged: charged, evict: evict)
    }

    /// Evicts until what is held fits the budget again, as an answer would — what a feature calls
    /// after charging an entry it could not ask for in advance (the picture was made by someone else).
    /// Must be called with no lock held that an eviction could take.
    func settle(keeping kept: Entry? = nil) {
        lockState()
        let victims = victimsLocked(need: residentBytes + grantedBytes - total, asker: .answer,
                                    ignoringFloors: false, keeping: kept)
        condition.unlock()
        victims.forEach { $0.evict() }
    }

    // MARK: - Grants

    /// Memory a job is about to allocate. Give it back with `release()`, or by letting it go.
    nonisolated final class Grant: @unchecked Sendable {
        let bytes: Int
        private weak var budget: MemoryBudget?
        private var released = false
        private let lock = NSLock()

        fileprivate init(bytes: Int, budget: MemoryBudget?) {
            self.bytes = bytes
            self.budget = budget
        }

        func release() {
            lock.lock()
            let wasReleased = released
            released = true
            lock.unlock()
            guard !wasReleased else { return }
            budget?.returnGrant(bytes)
        }

        deinit { release() }
    }

    /// How long an R3 job blocks for room before giving up and retrying later (`waitForRoom`).
    static let longestWait: TimeInterval = 10

    /// **Asks once for `bytes` — a job's peak** — in the class of the asking job: evicts what that
    /// class may, then grants all of it or nothing, at once. Nil is a refusal; the caller keeps what
    /// it had. Every sub-allocation the job makes is drawn from the grant it holds.
    func admit(_ bytes: Int, as asker: JobClass = .current) -> Grant? {
        guard bytes > 0 else { return Grant(bytes: 0, budget: nil) }
        return reserve(bytes, asker: asker, waiting: false, cancelled: { false }) ? Grant(bytes: bytes, budget: self) : nil
    }

    /// **Asks for `bytes` of the room nobody holds**, outside the answers' reserve and evicting nothing
    /// — for work that has a cheaper way to go on when refused (a window draw filters without its
    /// working copy, `BakedFrameWindow.shrinkFilter`), so a transient never pushes a kept picture out.
    func admitFromFree(_ bytes: Int) -> Grant? {
        guard bytes > 0 else { return Grant(bytes: 0, budget: nil) }
        lockState()
        guard roomLocked(for: bytes, asker: .soon) else { condition.unlock(); return nil }
        grantedBytes += bytes
        peakHeld = max(peakHeld, residentBytes + grantedBytes)
        condition.unlock()
        return Grant(bytes: bytes, budget: self)
    }

    /// **The bake worker's wait before it starts** — the one R3 producer still on a thread of its own
    /// (SCHEDULER_DESIGN.md §6 S6 moves it onto the scheduler's tiles). Blocks that thread, holding
    /// nothing, until `bytes` fit as R3 or `cancelled`, or `longestWait` passes; woken when bytes are
    /// returned, never by a poll. False on main at once (rule 1). Holds nothing afterwards: the job's
    /// own allocations are admitted as they happen.
    func waitForRoom(_ bytes: Int, cancelled: () -> Bool = { false }) -> Bool {
        guard bytes > 0 else { return true }
        guard !Thread.isMainThread else { return false }
        let deadline = Date().addingTimeInterval(Self.longestWait)
        while true {
            if fits(bytes, asker: .later) { return true }
            if cancelled() || Date() >= deadline { return false }
            condition.lock()
            condition.wait(until: min(deadline, Date().addingTimeInterval(1)))
            condition.unlock()
        }
    }

    /// Whether `bytes` can be allocated now as an answer — evicting what an answer may — without
    /// holding them: for work that measures as it goes (the mend meter, a fill's list) and checks each
    /// step against what is left. A job that knows its size up front holds a `Grant` instead.
    func makeRoom(for bytes: Int) -> Bool {
        guard bytes > 0 else { return true }
        return fits(bytes, asker: .answer)
    }

    /// Whether `bytes` fit as `asker` now, evicting what it may, without holding them.
    private func fits(_ bytes: Int, asker: JobClass) -> Bool {
        lockState()
        while true {
            if roomLocked(for: bytes, asker: asker) { condition.unlock(); return true }
            let victims = victimsLocked(need: max(bytes - freeLocked(asker), 1), asker: asker, ignoringFloors: false, keeping: nil)
            guard !victims.isEmpty else { condition.unlock(); return false }
            condition.unlock()
            victims.forEach { $0.evict() }
            lockState()
        }
    }

    /// Free bytes as `asker` sees them: R2 and R3 cannot reach into the answer reserve.
    private func freeLocked(_ asker: JobClass) -> Int {
        total - (asker == .answer ? 0 : reserve) - residentBytes - grantedBytes
    }

    private func roomLocked(for bytes: Int, asker: JobClass) -> Bool {
        bytes <= freeLocked(asker) && Self.valveAllows(bytes, available: available ?? Int(os_proc_available_memory()))
    }

    private func reserve(_ bytes: Int, asker: JobClass, waiting: Bool, cancelled: () -> Bool) -> Bool {
        lockState()
        while true {
            if roomLocked(for: bytes, asker: asker) {
                grantedBytes += bytes
                peakHeld = max(peakHeld, residentBytes + grantedBytes)
                condition.unlock()
                return true
            }
            // A picture evicted while a job still draws from it stays counted (its pixels hold their
            // grant), so this can take more than `need` before the room appears — which is right: the
            // room is needed, and a cache is what gives it.
            let victims = victimsLocked(need: max(bytes - freeLocked(asker), 1), asker: asker,
                                        ignoringFloors: false, keeping: nil)
            if !victims.isEmpty {
                condition.unlock()
                victims.forEach { $0.evict() }
                lockState()
                continue
            }
            refusalCount += 1
            let state = "held \(residentBytes >> 20)+\(grantedBytes >> 20) of \(total >> 20) MiB, reserve \(reserve >> 20)"
            condition.unlock()
            Self.log.notice("refused \(bytes >> 20, privacy: .public) MiB to R\(asker.rawValue + 1, privacy: .public): \(state, privacy: .public)")
            return false
        }
    }

    // MARK: - Internals

    private func read<T>(_ body: () -> T) -> T {
        lockState(); defer { condition.unlock() }
        return body()
    }

    private func returnGrant(_ bytes: Int) {
        lockState()
        grantedBytes -= bytes
        condition.unlock()
        roomReturned()
    }

    /// Bytes came back: wake the bake worker's wait.
    private func roomReturned() {
        condition.lock()
        condition.broadcast()
        condition.unlock()
    }

    private func set(_ entry: Entry, bytes: Int?, nextUse: NextUse? = nil, comesBack: ComesBack? = nil, touching: Bool) {
        lockState()
        let key = ObjectIdentifier(entry)
        let tracked = entries[key]?.entry === entry
        if let nextUse { entry.storedNextUse = nextUse }
        if let comesBack { entry.storedComesBack = comesBack }
        if touching { clock += 1; entry.lastUsed = clock }
        var shrank = false
        if let bytes {
            let newBytes = max(0, bytes)
            let oldBytes = tracked ? entry.storedBytes : 0
            if entry.charged { residentBytes += newBytes - oldBytes }
            entry.storedBytes = newBytes
            if newBytes > 0 { entries[key] = Weak(entry: entry) } else if tracked { entries.removeValue(forKey: key) }
            shrank = newBytes < oldBytes
            if entry.charged { peakHeld = max(peakHeld, residentBytes + grantedBytes) }
        }
        condition.unlock()
        if shrank { roomReturned() }
    }

    /// **An entry has died.** Called from its `deinit`, which can run anywhere — including inside
    /// this budget's own lock, when a snapshot taken under it held the last reference — so it takes
    /// only `forgetLock` and leaves the charge to be dropped by the next locked operation.
    private func forget(_ entry: Entry) {
        forgetLock.lock()
        forgotten.append((ObjectIdentifier(entry), entry.charged ? entry.storedBytes : 0))
        forgetLock.unlock()
    }

    private let forgetLock = NSLock()
    private var forgotten: [(key: ObjectIdentifier, bytes: Int)] = []

    /// Takes the lock and settles the charges of entries that died since. Every locked path starts here.
    private func lockState() {
        condition.lock()
        forgetLock.lock()
        let dead = forgotten
        forgotten.removeAll()
        forgetLock.unlock()
        for (key, bytes) in dead where entries[key] != nil && entries[key]?.entry == nil {
            entries.removeValue(forKey: key)
            residentBytes -= bytes
        }
        if !dead.isEmpty { condition.broadcast() }
    }

    /// **The one eviction order** (design §3, arbitration): of what `asker` may take, least needed
    /// first, then cheapest to get back per byte, then least recently used — until `need` bytes are
    /// freed. Takes their charge off and returns them for their owners to free with no lock held.
    /// Caller holds the lock.
    private func victimsLocked(need: Int, asker: JobClass, ignoringFloors: Bool, keeping kept: Entry?) -> [Entry] {
        guard need > 0 else { return [] }
        let candidates = entries.values.compactMap(\.entry).filter { entry in
            guard entry !== kept, entry.storedNextUse != .now else { return false }
            if asker == .answer { return true }
            // R2 and R3: only what nobody expects to use, and only what can be got back.
            return entry.storedNextUse == .unlikely && !entry.isNever
        }.sorted { a, b in
            if a.storedNextUse != b.storedNextUse { return a.storedNextUse < b.storedNextUse }
            let costA = a.storedComesBack.cost(perBytes: a.storedBytes), costB = b.storedComesBack.cost(perBytes: b.storedBytes)
            if costA != costB { return costA < costB }
            return a.lastUsed < b.lastUsed
        }
        var kept: [String: Int] = [:]
        if asker != .answer, !ignoringFloors, !floors.isEmpty {
            for entry in entries.values.compactMap(\.entry) where floors[entry.name] != nil {
                kept[entry.name, default: 0] += entry.storedBytes
            }
        }
        var freed = 0
        var victims: [Entry] = []
        for entry in candidates where freed < need {
            if let floor = floors[entry.name], let left = kept[entry.name] {
                guard left - entry.storedBytes >= floor else { continue }
                kept[entry.name] = left - entry.storedBytes
            }
            freed += entry.storedBytes
            if entry.charged { residentBytes -= entry.storedBytes }
            entry.storedBytes = 0
            entries.removeValue(forKey: ObjectIdentifier(entry))
            victims.append(entry)
        }
        evictionCount += victims.count
        return victims
    }
}
