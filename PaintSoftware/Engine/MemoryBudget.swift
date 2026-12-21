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
/// - R1 (`JobClass.answer`, the answer to what the artist just did) may evict anything not on screen
///   that can be made again, read back or written out first, and is the only class that may take the
///   **reserve** (`answerReserveBytes`: one picture at the open canvas, at most a fifth of the budget) or
///   go below a feature's **floor**. **An answer is never refused** (`makeRoomLocked`): what eviction
///   cannot free is granted past the budget, and background work waits until it is handed back.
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
        /// Gone for good: the artist's data. Nothing takes it unless it can be written out first
        /// (`entry(spill:)`), and then only an answer or the system's pressure — never R2 or R3.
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
        if let emulatedAppLimitBytes { return emulatedAppLimitBytes }
        let available = Int(os_proc_available_memory())
        guard available > 0 else { return referenceAppLimitBytes }
        return available + residentFootprintBytes()
    }

    /// **A device limit the simulator runs under as if it were the device** (`-uiTestAppLimitMiB`,
    /// `UITestSeeds.applyDeviceLimitIfRequested`): the simulator's `os_proc_available_memory()` answers
    /// 0, so the valve never closes there and every consequence of a nearly full iPad is invisible off
    /// the device. Set, the valve reads this limit less the process's own `phys_footprint`, live —
    /// what the device's call answers. Set before `shared` is first read; nil on every ordinary launch.
    nonisolated(unsafe) static var emulatedAppLimitBytes: Int?

    /// What the device has left before jetsam: `os_proc_available_memory()`, or the emulated limit
    /// less the footprint. 0 is "no information".
    static func deviceAvailableNow() -> Int {
        if let emulatedAppLimitBytes { return max(1, emulatedAppLimitBytes - residentFootprintBytes()) }
        return Int(os_proc_available_memory())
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
    /// (`MemoryPressurePolicy`) and leaving the foreground all of it. What is on screen stays, and so
    /// does what cannot be got back.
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
            + " grantsBy:" + (grantsBySite.filter { $0.value >= 1 << 20 }.sorted { $0.value > $1.value }
                .map { "\($0.key)=\($0.value >> 20)" }.joined(separator: ";")) + ",waitsFailed=\(failedRoomWaits),answerWaits=\(answerWaitCount)"
            + " waitFail:" + lastWaitFailure
            + " heldBy:" + Dictionary(grouping: live, by: \.name)
                .mapValues { $0.reduce(0) { $0 + $1.storedBytes } }.filter { $0.value >= 1 << 20 }
                .sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value >> 20)" }.joined(separator: ";")
            + " refusedBy:" + refusalsBySite.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }
                .joined(separator: ";") + " overdrafts:" + (overdraftsBySize.isEmpty ? "none"
                : overdraftsBySize.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";"))
            + " peakBy:" + peakAttribution + " overdraftBy:" + lastOverdraft
            + " mainAsks:" + (mainAsks.isEmpty ? "none" : mainAsks.sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value.count)@\($0.value.stack)" }.joined(separator: ";"))
    }

    /// **Who held the budget at its highest** — `peakBy:` in the census: the grants by site and the
    /// charged entries by name (with their `NextUse`) at the instant `peakHeld` last rose, ≥ 1 MiB.
    /// Taken only while the census is armed, since it walks every entry at each new peak.
    private var peakAttribution = "none"
    /// **Canvas-sized asks made on the main thread** (SCHEDULER.md rule 2) — `mainAsks:` in the census:
    /// by site, how many, and the call stack of the first, so the next gate names the caller rather than
    /// the shared helper it went through (TODO (18): `PixelOps:652+23@882[main]`). Only while armed.
    private var mainAsks: [String: (count: Int, stack: String)] = [:]

    private func noteMainThreadAsk(_ bytes: Int, site: String) {
        guard Self.attributesPeaks, bytes >= 1 << 20, Thread.isMainThread else { return }
        lockState(); defer { condition.unlock() }
        if let seen = mainAsks[site] { mainAsks[site] = (seen.count + 1, seen.stack); return }
        // The app's own frames only, outermost-last, each cut to its function's name.
        let frames = Thread.callStackSymbols.dropFirst(2).filter { $0.contains("PaintSoftware") }.prefix(10)
            .map { line -> String in
                let symbol = line.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).first.map(String.init) ?? line
                return String(symbol.prefix(90))
            }
        mainAsks[site] = (1, frames.joined(separator: "<"))
    }

    /// The last answer granted past the budget — `overdraftBy:`: its site and size, then what held the
    /// budget that no eviction could take (on-screen entries, unspillable data, grants in flight).
    private var lastOverdraft = "none"
    nonisolated(unsafe) static var attributesPeaks = false

    private func notePeakLocked() {
        let now = residentBytes + grantedBytes
        guard now > peakHeld else { return }
        peakHeld = now
        guard Self.attributesPeaks else { return }
        peakAttribution = "\(now >> 20)=" + holdersLocked()
    }

    /// Grants by site and charged entries by name and `NextUse`, ≥ 1 MiB, largest first. Caller holds the lock.
    private func holdersLocked() -> String {
        var by: [String: Int] = [:]
        for (site, bytes) in grantsBySite where bytes >= 1 << 20 { by["g." + site] = bytes }
        for entry in entries.values.compactMap(\.entry) where entry.charged {
            let use: String = switch entry.storedNextUse { case .now: "now"; case .soon: "soon"; case .unlikely: "unl" }
            by["e." + entry.name + "." + use + (entry.isNever ? (entry.spill == nil ? ".never" : ".spill") : ""),
               default: 0] += entry.storedBytes
        }
        return by.filter { $0.value >= 1 << 20 }.sorted { $0.value > $1.value }
            .map { "\($0.key)=\($0.value >> 20)" }.joined(separator: ";")
    }
    /// Grants by site and charged entries, ≥ 1 MiB, largest first — `holdersLocked` under the lock, for a
    /// reader outside the budget (`FootprintGapSampler`'s footprint peak).
    var holdersField: String { lockState(); defer { condition.unlock() }; return holdersLocked() }
    /// Refusals by asking site and class since launch, `File:line/R1..R3=n;…` — what a recording writes.
    var refusalSitesField: String {
        lockState(); defer { condition.unlock() }
        return refusalsBySite.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
    }
    private var grantsBySite: [String: Int] = [:]
    /// Refusals by asking site and class, since launch — `refusedBy:` in the census.
    private var refusalsBySite: [String: Int] = [:]
    private var failedRoomWaits = 0
    /// Why the last failed `waitForRoom` failed — `waitFail:` in the census: what was asked, free as R3
    /// sees it, reachable, and what R3 could have taken (`.unlikely`, not `.never`) by name.
    private var lastWaitFailure = "none"
    private func waitFailureLocked(_ bytes: Int) -> String {
        let live = entries.values.compactMap(\.entry)
        var takeable: [String: Int] = [:]
        for entry in live where entry.storedNextUse == .unlikely && !entry.isNever {
            takeable[entry.name, default: 0] += entry.storedBytes
        }
        let names: [String] = takeable.keys.sorted().map { name in "\(name)=\(takeable[name]! >> 20)" }
        let free: Int = freeLocked(.later) >> 20, reach: Int = reachableByAnAnswerLocked() >> 20
        return "ask\(bytes >> 20)/free\(free)/reach\(reach)/" + names.joined(separator: "/")
    }
    private static func siteName(_ file: StaticString, _ line: UInt) -> String {
        "\(("\(file)" as NSString).lastPathComponent.replacingOccurrences(of: ".swift", with: "")):\(line)"
    }

    /// The most this budget has held at once since launch.
    var peakHeldBytes: Int { lockState(); defer { condition.unlock() }; return peakHeld }
    private var peakHeld = 0

    /// **The answer to memory pressure** (`MemoryPressurePolicy`): the system's warning lets go of half
    /// of everything not on screen that can be got back, in the eviction order — so pictures that can be
    /// made again go first; leaving the foreground lets go of all of it.
    ///
    /// **No pressure drops an undo step** (owner, TODO.md (9)(h), (13)): its pictures are written to disk
    /// on the way out, and what its closures hold stays.
    func trim(for level: MemoryPressure.Level) {
        lockState()
        let held = entries.values.compactMap(\.entry)
            .filter { $0.storedNextUse != .now && $0.canBeTakenByAnAnswer }.reduce(0) { $0 + $1.storedBytes }
        let target = MemoryPressurePolicy.budget(level, normalBytes: held)
        let victims = victimsLocked(need: held - target, asker: .answer, ignoringFloors: true, keeping: nil)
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
    /// of the budget, so a huge canvas cannot hand R2 and R3 nothing. Room an answer can reach by
    /// evicting counts toward it (`freeLocked`). Not the design's one and a half (§3): MEASURED on the
    /// playcheck, five shown layers and the frame's other pictures hold 619 MiB, so R3's ceiling is
    /// 888 − 619 + 23 reachable − reserve, and the bake's two-frame peak (190) needs reserve ≤ 102 —
    /// one picture (95) fits, a picture and a half (143) does not. S6's bands (≤ 96 MiB a bake) make
    /// room for the half. Set when a document opens or its canvas changes size.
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
        let device = available ?? Self.deviceAvailableNow()
        return device > 0 ? min(free, device / 2) : free
    }
    /// What the device valve reads: the bytes left before jetsam, or 0 where that is not known.
    var deviceAvailableBytes: Int {
        lockState(); defer { condition.unlock() }
        return available ?? Self.deviceAvailableNow()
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
        /// The artist's data is taken only by writing it out: an answer (or pressure) may take anything
        /// that comes back, and a `.never` entry only if it has a `spill`. Nothing ever drops undo.
        fileprivate var canBeTakenByAnAnswer: Bool { !isNever || spill != nil }
        /// How the entry's bytes go to disk, nil when they cannot (design §3, `encode`). Run by the
        /// manager, never the feature, once the entry is `.unlikely`.
        fileprivate let spill: (() -> Bool)?
        /// A spill is queued or running — guarded by `budget.condition`.
        fileprivate var spilling = false

        fileprivate init(name: String, budget: MemoryBudget, nextUse: NextUse, comesBack: ComesBack,
                         charged: Bool, spill: (() -> Bool)?, evict: @escaping () -> Void) {
            self.name = name
            self.charged = charged
            self.budget = budget
            self.storedNextUse = nextUse
            self.storedComesBack = comesBack
            self.spill = spill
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
    ///
    /// **`spill`: how the bytes go to disk** (design §3 (a), "how it spills"). A feature that can write
    /// its bytes out says how; **when** is the manager's: an entry with a spill that is stated
    /// `.unlikely` is written out as R3 work (`spiller`) and, written, leaves the manager — its bytes
    /// are no longer memory. Stated wanted again, a feature charges it again (`update(bytes:)`), and
    /// it is spilled again the next time it is `.unlikely`. A spill that answers false (busy, or the
    /// write failed) keeps the bytes, and the entry is tried again the next time it is stated.
    func entry(_ name: String, nextUse: NextUse, comesBack: ComesBack, charged: Bool = true,
               spill: (() -> Bool)? = nil, evict: @escaping () -> Void) -> Entry {
        Entry(name: name, budget: self, nextUse: nextUse, comesBack: comesBack, charged: charged, spill: spill,
              evict: evict)
    }

    /// **Where spills run**: R3 on the scheduler — off main, parked while a touch is down (rule 3:
    /// writes stop under a touch). A test hands its own (synchronous) runner.
    var spiller: (@escaping () -> Void) -> Void = { write in
        Scheduler.shared.submit(Job(key: JobKey("MemoryBudget.spill", UUID()), jobClass: .later, name: "spill",
                                    work: { context in try context.checkpoint(); write() }, land: { _ in }))
    }

    /// Entries written to disk since launch.
    var spills: Int { lockState(); defer { condition.unlock() }; return spillCount }
    private var spillCount = 0

    /// Starts `entry`'s spill if it has one, is `.unlikely`, holds bytes and is not already spilling.
    /// Caller holds the lock; the spill is handed to `spiller` after it is released.
    private func spillDueLocked(_ entry: Entry) -> Bool {
        guard entry.spill != nil, !entry.spilling, entry.storedNextUse == .unlikely, entry.storedBytes > 0,
              entries[ObjectIdentifier(entry)]?.entry === entry else { return false }
        entry.spilling = true
        return true
    }

    private func startSpill(_ entry: Entry) {
        spiller { [weak entry] in
            guard let entry, let spill = entry.spill else { return }
            let written = spill()
            self.lockState()
            entry.spilling = false
            // Written while still unwanted: its bytes are on disk, so the manager lets go of the entry.
            // Wanted again meanwhile, the feature has restated it and it stays.
            let release = written && entry.storedNextUse == .unlikely
            if release { self.spillCount += 1 }
            self.condition.unlock()
            if release { entry.update(bytes: 0) }
        }
    }

    /// Evicts until what is held fits the budget again, as an answer would — what a feature calls
    /// after charging an entry it could not ask for in advance (the picture was made by someone else).
    /// Must be called with no lock held that an eviction could take.
    ///
    /// Repeats until it fits or nothing is left to take: a picture whose pixels a job still draws from
    /// stays counted after its eviction (`charged: false`), so one pass can free less than it named.
    /// Undo pictures are written out, never dropped; what nothing can take stays held past the budget.
    func settle(keeping kept: Entry? = nil) {
        while true {
            lockState()
            let victims = victimsLocked(need: residentBytes + grantedBytes - total, asker: .answer,
                                        ignoringFloors: false, keeping: kept)
            condition.unlock()
            guard !victims.isEmpty else { return }
            victims.forEach { $0.evict() }
        }
    }

    /// **A feature states that nobody will ask for these again** — not "unlikely", which keeps them in
    /// case until room is needed, but no use foreseen at all: a layer picture of a frame that is neither
    /// on screen nor next for the bake (`VectorRenderCache.letGo`). The manager lets them go now, in the
    /// one way it lets anything go (`evict`, no lock held), so what nobody needs never sits in the budget
    /// waiting for pressure. Never an entry on screen (`.now`) or one that cannot come back.
    func letGo(_ unwanted: [Entry]) {
        lockState()
        let victims = unwanted.filter { entry in
            guard entries[ObjectIdentifier(entry)]?.entry === entry, entry.storedNextUse != .now, !entry.isNever
            else { return false }
            if entry.charged { residentBytes -= entry.storedBytes }
            entry.storedBytes = 0
            entries.removeValue(forKey: ObjectIdentifier(entry))
            return true
        }
        letGoCount += victims.count
        condition.unlock()
        victims.forEach { $0.evict() }
        if !victims.isEmpty { roomReturned() }
    }

    /// Entries let go because nobody would ask for them again (`letGo`) since launch.
    var entriesLetGo: Int { lockState(); defer { condition.unlock() }; return letGoCount }
    private var letGoCount = 0

    // MARK: - Grants

    /// Memory a job is about to allocate. Give it back with `release()`, or by letting it go.
    nonisolated final class Grant: @unchecked Sendable {
        let bytes: Int
        fileprivate let site: String
        /// The work that asked (`WorkLedger`) — whose later asks may not wait for room while this is
        /// held and the work runs.
        fileprivate let ledger: WorkLedger?
        /// The admitted peak it was drawn from, which it goes back to while that work runs (`withPeak`).
        fileprivate let pool: Peak?
        private weak var budget: MemoryBudget?
        private var released = false
        private let lock = NSLock()

        fileprivate init(bytes: Int, budget: MemoryBudget?, site: String = "", ledger: WorkLedger? = nil,
                         pool: Peak? = nil) {
            self.bytes = bytes
            self.site = site
            self.ledger = ledger
            self.pool = pool
            self.budget = budget
        }

        func release() {
            lock.lock()
            let wasReleased = released
            released = true
            lock.unlock()
            guard !wasReleased else { return }
            budget?.returnGrant(bytes, site: site, ledger: ledger, pool: pool)
        }

        deinit { release() }
    }

    // MARK: - A job's peak, admitted once (SCHEDULER.md rule 5)

    /// **The bytes a piece of work was admitted for, before it held anything** — drawn from by every ask
    /// inside it (`admit`, `admitFromFree`, `makeRoom`), so a walk that asks for a picture, then a patch,
    /// then a copy as it goes is never refused, and never waits, part-way. Guarded by the budget's lock.
    final class Peak {
        fileprivate weak var budget: MemoryBudget?
        fileprivate let site: String
        /// The enclosing peak it was drawn from, or nil when it was admitted from the budget.
        fileprivate let parent: Peak?
        /// The work the budget counts these bytes in flight in — the one that admitted them from it.
        fileprivate let ledger: WorkLedger
        fileprivate var remaining: Int
        fileprivate var open = true

        fileprivate init(budget: MemoryBudget, site: String, parent: Peak?, ledger: WorkLedger, remaining: Int) {
            self.budget = budget
            self.site = site
            self.parent = parent
            self.ledger = ledger
            self.remaining = remaining
        }
    }

    /// **Runs `body` as one piece of work admitted for its whole peak** (SCHEDULER.md rule 5): `bytes`
    /// are asked for once, before the work holds anything, so whatever wait that takes is taken holding
    /// nothing (`makeRoomLocked`), and every ask inside draws from them. Inside a peak that still has
    /// them, they are drawn from it instead. `admitted` is false when R2/R3 were refused — the work
    /// should decline whole, holding nothing; an answer is always admitted. When `body` returns, what it
    /// did not use goes back, and what it keeps (a picture it installed) has landed: it stops counting as
    /// work in flight that an answer may wait for, exactly as when a job ends.
    func withPeak<Result>(_ bytes: Int, as asker: JobClass = .current, file: StaticString = #fileID,
                          line: UInt = #line, _ body: (_ admitted: Bool) throws -> Result) rethrows -> Result {
        let site = Self.siteName(file, line)
        let ledger = WorkLedger(jobClass: asker, parent: WorkLedger.current)
        defer { ledger.end() }
        return try WorkLedger.$current.withValue(ledger) {
            let peak = admitPeak(max(0, bytes), asker: asker, site: site, ledger: ledger)
            defer { if let peak { close(peak) } }
            return try body(peak != nil)
        }
    }

    private func admitPeak(_ bytes: Int, asker: JobClass, site: String, ledger: WorkLedger) -> Peak? {
        lockState()
        if bytes > 0, let enclosing = openPeakLocked(ledger.parent, fitting: bytes) {
            enclosing.remaining -= bytes
            grantsBySite[enclosing.site, default: 0] -= bytes
            grantsBySite[site, default: 0] += bytes
            let peak = Peak(budget: self, site: site, parent: enclosing, ledger: enclosing.ledger, remaining: bytes)
            ledger.peak = peak
            condition.unlock()
            return peak
        }
        condition.unlock()
        var source: Peak?
        if bytes > 0 {
            switch reserve(bytes, asker: asker, site: site, ledger: ledger) {
            case .budget: break
            case .peak(let enclosing): source = enclosing
            case .refused: return nil
            }
        }
        lockState()
        let peak = Peak(budget: self, site: site, parent: source, ledger: source?.ledger ?? ledger, remaining: bytes)
        ledger.peak = peak
        condition.unlock()
        return peak
    }

    /// The work ended: what it did not use goes back; what it keeps stays granted until let go.
    private func close(_ peak: Peak) {
        lockState()
        peak.open = false
        let unused = peak.remaining
        peak.remaining = 0
        let returned = unused > 0 && giveBackLocked(unused, site: peak.site, ledger: peak.ledger, to: peak.parent)
        condition.unlock()
        if returned { roomReturned() }
    }

    /// `bytes` drawn from the innermost admitted peak of the work running now that has them, or nil.
    private func drawFromPeak(_ bytes: Int, site: String) -> Grant? {
        guard let ledger = WorkLedger.current else { return nil }
        lockState()
        defer { condition.unlock() }
        guard let peak = openPeakLocked(ledger, fitting: bytes) else { return nil }
        peak.remaining -= bytes
        grantsBySite[peak.site, default: 0] -= bytes
        grantsBySite[site, default: 0] += bytes
        return Grant(bytes: bytes, budget: self, site: site, ledger: peak.ledger, pool: peak)
    }

    /// The innermost open peak of this budget on `ledger`'s chain with `bytes` left. Caller holds the lock.
    private func openPeakLocked(_ ledger: WorkLedger?, fitting bytes: Int) -> Peak? {
        var work = ledger
        while let current = work {
            if let peak = current.peak, peak.budget === self, peak.open, peak.remaining >= bytes { return peak }
            work = current.parent
        }
        return nil
    }

    /// **What the work running now has left of its admitted peak** — the innermost open one's, 0 outside
    /// any: room it may plan to use (a batch of leaves) without asking again.
    var peakRoom: Int {
        guard let ledger = WorkLedger.current else { return 0 }
        lockState(); defer { condition.unlock() }
        var work: WorkLedger? = ledger
        while let current = work {
            if let peak = current.peak, peak.budget === self, peak.open { return peak.remaining }
            work = current.parent
        }
        return 0
    }

    /// Whether `ledger`'s work, or any work it runs inside, holds bytes in flight. Caller holds the lock.
    private func holdsLocked(_ ledger: WorkLedger) -> Bool {
        var work: WorkLedger? = ledger
        while let current = work {
            if (inFlightByLedger[ObjectIdentifier(current)] ?? 0) > 0 { return true }
            work = current.parent
        }
        return false
    }

    /// Whether `ledger`'s work runs inside an admitted peak of this budget. Caller holds the lock.
    private func insidePeakLocked(_ ledger: WorkLedger) -> Bool {
        var work: WorkLedger? = ledger
        while let current = work {
            if let peak = current.peak, peak.budget === self { return true }
            work = current.parent
        }
        return false
    }

    /// How long an R3 job blocks for room before giving up and retrying later (`waitForRoom`).
    static let longestWait: TimeInterval = 10

    /// **Asks once for `bytes` — a job's peak** — in the class of the asking job: evicts what that
    /// class may, then grants all of it or nothing, at once. Nil is a refusal; the caller keeps what
    /// it had. Every sub-allocation the job makes is drawn from the grant it holds.
    func admit(_ bytes: Int, as asker: JobClass = .current, file: StaticString = #fileID, line: UInt = #line) -> Grant? {
        guard bytes > 0 else { return Grant(bytes: 0, budget: nil) }
        let site = Self.siteName(file, line)
        noteMainThreadAsk(bytes, site: site)
        if let drawn = drawFromPeak(bytes, site: site) { return drawn }
        let ledger = WorkLedger.current
        switch reserve(bytes, asker: asker, site: site, ledger: ledger) {
        case .budget: return Grant(bytes: bytes, budget: self, site: site, ledger: ledger)
        case .peak(let peak): return Grant(bytes: bytes, budget: self, site: site, ledger: peak.ledger, pool: peak)
        case .refused: return nil
        }
    }

    /// **Asks for `bytes` of the room nobody holds**, outside the answers' reserve and evicting nothing
    /// — for work that has a cheaper way to go on when refused (a window draw shrinks in thinner strips,
    /// `BakedFrameWindow.draw`), so a transient never pushes a kept picture out.
    func admitFromFree(_ bytes: Int, file: StaticString = #fileID, line: UInt = #line) -> Grant? {
        guard bytes > 0 else { return Grant(bytes: 0, budget: nil) }
        let site = Self.siteName(file, line)
        noteMainThreadAsk(bytes, site: site)
        if let drawn = drawFromPeak(bytes, site: site) { return drawn }
        lockState()
        guard roomLocked(for: bytes, asker: .soon) else { condition.unlock(); return nil }
        grantedBytes += bytes
        grantsBySite[site, default: 0] += bytes
        let ledger = WorkLedger.current
        chargeLedgerLocked(ledger, bytes)
        notePeakLocked()
        condition.unlock()
        return Grant(bytes: bytes, budget: self, site: site, ledger: ledger)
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
            if read({ soonWaiters == 0 }), fits(bytes, asker: .later) { return true }
            if cancelled() || Date() >= deadline {
                lockState(); failedRoomWaits += 1; lastWaitFailure = waitFailureLocked(bytes); condition.unlock()
                return false
            }
            condition.lock()
            condition.wait(until: min(deadline, Date().addingTimeInterval(1)))
            condition.unlock()
        }
    }

    /// Whether `bytes` can be allocated now in the asking job's class — evicting what that class may —
    /// without holding them: for work that measures as it goes (the mend meter, a fill's list) and
    /// checks each step against what is left. A job that knows its size up front holds a `Grant`
    /// instead. **Always true for an answer** (`makeRoomLocked`).
    ///
    /// **A false is a refusal, and is counted as one** (`refusals`, `refusedBy:` by site): every caller
    /// reads it as "refused for memory" and gives up its work, exactly as on a nil `admit`. Uncounted, a
    /// bake whose GPU composite was declined here (`MetalCompositor.attempt`, `.underPressure`) read as
    /// a composite that cannot be made and was failed for good — TODO (18), every graded frame
    /// `compositeFailed` — where a refusal is a retry when there is room.
    func makeRoom(for bytes: Int, as asker: JobClass = .current, file: StaticString = #fileID, line: UInt = #line) -> Bool {
        guard bytes > 0 else { return true }
        if peakRoom >= bytes { return true }
        guard fits(bytes, asker: asker) else {
            lockState()
            noteRefusalLocked(bytes, asker: asker, site: Self.siteName(file, line))
            condition.unlock()
            return false
        }
        return true
    }

    /// **What background work (R3) could hold now** — exactly what its admission would grant: the free room
    /// and everything R3 may evict (`chosenLocked`), whether charged here or held by its picture's grant (a
    /// layer's memo, a resolved mask), less what the answers' reserve keeps. So a job that can shape its
    /// working set (the bake's strips, `FrameBaker`) sizes it to the machine as it is, rather than ask for a
    /// ceiling and be refused half-way through it. `keeping` is what the job itself draws from: evicting
    /// those would only make it walk them again, so they are not room.
    ///
    /// Counted from charged entries alone, the room left out every other frame's layer pictures, which an
    /// R3 admission does take: MEASURED (`BakeStripWalkLogicTests`, a hide's bake at the iPad 9's
    /// proportions), the second frame was planned in 1.0 frame of room beside 3 frames of the first frame's
    /// pictures, cut at the quarter-frame floor, and walked its layers 269 times against 110 — and which it
    /// was depended on which pictures happened to stand.
    func roomForLaterWork(keeping kept: [Entry] = []) -> Int {
        lockState(); defer { condition.unlock() }
        let free = total - residentBytes - grantedBytes
        let takeable = chosenLocked(need: .max, asker: .later, ignoringFloors: false,
                                    keeping: Set(kept.map(ObjectIdentifier.init))).freed
        // Evicting moves bytes an answer could reach into free room, so R3's bound is the free room and
        // all that is reachable, less the reserve (`withinTheReserveLocked`).
        let outsideTheReserve = reserve > 0 ? free + reachableByAnAnswerLocked() - reserve : Int.max
        return max(0, min(free + takeable, outsideTheReserve))
    }

    /// Whether `bytes` fit as `asker` now, evicting what it may, without holding them.
    private func fits(_ bytes: Int, asker: JobClass) -> Bool {
        lockState()
        while true {
            if roomLocked(for: bytes, asker: asker) || makeRoomLocked(bytes, asker: asker, ledger: WorkLedger.current) {
                condition.unlock(); return true
            }
            guard withinTheReserveLocked(bytes, asker: asker) else { condition.unlock(); return false }
            let victims = victimsLocked(need: max(bytes - freeLocked(asker), 1), asker: asker, ignoringFloors: false,
                                        keeping: nil, wholeOrNothing: true)
            guard !victims.isEmpty else { condition.unlock(); return false }
            condition.unlock()
            victims.forEach { $0.evict() }
            lockState()
        }
    }

    /// Free bytes as `asker` sees them: R2 and R3 cannot reach into the answer reserve.
    ///
    /// **The reserve is room an answer can reach, not room nobody holds.** An answer may evict every
    /// picture not on screen, so the bytes it can always get are the free ones plus those pictures;
    /// R2 and R3 are held back only by what that falls short of the reserve. Undo steps are not counted
    /// as reachable: an answer takes them last, and counting them would let background work push an
    /// answer into the artist's history. MEASURED on the playcheck (2026-11-27): five shown layers and
    /// the frame's other pictures held 619 MiB of 888, so keeping a 95 MiB reserve *free* left the bake
    /// 174 MiB for its 190 MiB two-frame peak and the scene never baked — while 23 MiB of what was held
    /// was a picture any answer could have let go. Counted as reachable, the bake gets 197 and the
    /// reserve still holds: an answer during the bake finds 79 free and 23 it may evict.
    private func freeLocked(_ asker: JobClass) -> Int {
        let free = total - residentBytes - grantedBytes
        guard asker != .answer, reserve > 0 else { return free }
        return free - max(0, reserve - reachableByAnAnswerLocked())
    }

    /// Whether `bytes` could ever be granted to `asker` without the reserve falling short, whatever it
    /// evicts — evicting a picture an answer could reach moves it from reachable to free, which gives
    /// R2 and R3 nothing, so a request past this bound is refused before anything is let go.
    private func withinTheReserveLocked(_ bytes: Int, asker: JobClass) -> Bool {
        guard asker != .answer, reserve > 0 else { return true }
        return bytes <= total - residentBytes - grantedBytes + reachableByAnAnswerLocked() - reserve
    }

    /// Bytes an answer could evict without reaching an undo step: every entry not on screen that can
    /// be got back. Caller holds the lock.
    private func reachableByAnAnswerLocked() -> Int {
        entries.values.reduce(0) { sum, weak in
            guard let entry = weak.entry, entry.storedNextUse != .now, !entry.isNever else { return sum }
            return sum + entry.storedBytes
        }
    }

    private func roomLocked(for bytes: Int, asker: JobClass) -> Bool {
        bytes <= freeLocked(asker) && Self.valveAllows(bytes, available: available ?? Self.deviceAvailableNow())
    }

    /// Where `reserve` found the bytes.
    private enum Reserved { case budget, peak(Peak), refused }

    private func reserve(_ bytes: Int, asker: JobClass, site: String, ledger: WorkLedger?) -> Reserved {
        lockState()
        let soonDeadline = Date().addingTimeInterval(Self.longestWait)
        var waitingAsSoon = false
        // Every return below leaves the lock held for this, then unlocks.
        func stopWaitingLocked() {
            guard waitingAsSoon else { return }
            soonWaiters -= 1
            waitingAsSoon = false
            if soonWaiters == 0 { condition.broadcast() }   // R3's `waitForRoom` may ask again
        }
        while true {
            // What this work's own pictures give back as it evicts returns to its admitted peak while it
            // runs (`giveBackLocked`), so the peak may have the room now: drawn from there.
            if let ledger, let peak = openPeakLocked(ledger, fitting: bytes) {
                peak.remaining -= bytes
                grantsBySite[peak.site, default: 0] -= bytes
                grantsBySite[site, default: 0] += bytes
                stopWaitingLocked()
                condition.unlock()
                return .peak(peak)
            }
            if roomLocked(for: bytes, asker: asker) || makeRoomLocked(bytes, asker: asker, site: site, ledger: ledger) {
                grantedBytes += bytes
                grantsBySite[site, default: 0] += bytes
                chargeLedgerLocked(ledger, bytes)
                notePeakLocked()
                stopWaitingLocked()
                condition.unlock()
                return .budget
            }
            // A picture evicted while a job still draws from it stays counted (its pixels hold their
            // grant), so this can take more than `need` before the room appears — which is right: the
            // room is needed, and a cache is what gives it.
            let victims = !withinTheReserveLocked(bytes, asker: asker) ? []
                : victimsLocked(need: max(bytes - freeLocked(asker), 1), asker: asker,
                                ignoringFloors: false, keeping: nil, wholeOrNothing: true)
            if !victims.isEmpty {
                condition.unlock()
                victims.forEach { $0.evict() }
                lockState()
                continue
            }
            // **R2 outranks R3** (SCHEDULER.md §2): what a bake holds in flight comes back when its frame
            // lands, so R2 work holding nothing waits for it — queued, as rule 5 says — and R3 asks no
            // more while it does (`waitForRoom`). MEASURED on the iPad (TODO 18, Dec 4, fill at 5000² × 5):
            // refused instead, the onion ghost asked again every settle and lost to the bake's next frame
            // 6–12 times, each counted as a refusal, before it was drawn.
            if asker == .soon, soonMayWaitLocked(ledger, until: soonDeadline) {
                if !waitingAsSoon { soonWaiters += 1; soonWaitCount += 1; waitingAsSoon = true }
                condition.wait(until: soonDeadline)
                continue
            }
            stopWaitingLocked()
            noteRefusalLocked(bytes, asker: asker, site: site)
            condition.unlock()
            return .refused
        }
    }

    /// Whether R2 work refused room now may wait for R3 work to hand it back: off main (rule 1), holding
    /// nothing of its own (rule 5 — no two waiters each hold what the other needs), not cancelled, before
    /// its deadline, and only while R3 work holds bytes in flight that will come back. Caller holds the lock.
    private func soonMayWaitLocked(_ ledger: WorkLedger?, until deadline: Date) -> Bool {
        guard !Thread.isMainThread, Date() < deadline, !(JobContext.current?.token.isCancelled ?? false) else { return false }
        if let ledger, holdsLocked(ledger) { return false }
        return inFlightByLedger.contains { !waitableLedgers.contains($0.key) && $0.value > 0 }
    }

    /// R2 work waiting for R3 to hand back room; R3 asks for none while any does (`waitForRoom`).
    private var soonWaiters = 0
    /// R2 asks that waited for R3 since launch, rather than being refused.
    var soonWaits: Int { lockState(); defer { condition.unlock() }; return soonWaitCount }
    private var soonWaitCount = 0

    /// **Refusals made on the calling thread since it started** — so a walk that asks for memory part-way
    /// (a mask's resolve, a grade's copies, a group's buffer) can tell that a piece of it was refused and
    /// decline whole (`CoreGraphicsCompositor.composite`), rather than hand back a picture with the piece
    /// missing that a bake would keep as the frame. Per thread because a walk runs on one, and another
    /// thread's refusal says nothing about it.
    static var refusalsOnThisThread: Int { (Thread.current.threadDictionary[refusalsKey] as? Int) ?? 0 }
    private static let refusalsKey = "MemoryBudget.refusalsOnThisThread"

    /// Counts one refusal of `bytes` to `asker` at `site`, and logs it. Caller holds the lock.
    private func noteRefusalLocked(_ bytes: Int, asker: JobClass, site: String) {
        Thread.current.threadDictionary[Self.refusalsKey] = Self.refusalsOnThisThread + 1
        refusalCount += 1
        refusalsBySite["\(site)/R\(asker.rawValue + 1)", default: 0] += 1
        let state = "held \(residentBytes >> 20)+\(grantedBytes >> 20) of \(total >> 20) MiB, reserve \(reserve >> 20)"
        Self.log.notice("refused \(bytes >> 20, privacy: .public) MiB to R\(asker.rawValue + 1, privacy: .public): \(state, privacy: .public)")
    }

    /// **An answer is never refused for memory** (TODO.md queue (13), owner, Dec 2: *"Why would I ever
    /// want to be denied an action i made?"*). When `bytes` do not fit, everything an answer may take
    /// goes first, in the one order (`victimsLocked`) — pictures that can be made again, memos, kept
    /// pixels, undo pictures written to disk on the way out (`UndoHistory.pictures`) — until both the
    /// budget and the device's valve have room, or nothing is left to take. Then the bytes are granted
    /// anyway: the budget is the share of the app's limit planned for (`canvasFraction`), not the limit,
    /// and an answer is one bounded piece of work — a picture, a fill's window, a patch — that hands its
    /// bytes back when it lands. R2 and R3 see the overdraft as a full budget and wait, holding nothing,
    /// until it is returned (`roomReturned`). False, with nothing changed, for R2 and R3. Caller holds the
    /// lock; it is released while victims are evicted.
    private func makeRoomLocked(_ bytes: Int, asker: JobClass, site: String = "", ledger: WorkLedger?) -> Bool {
        // More than the whole app may hold is not memory pressure but an impossible ask (a corrupt header,
        // a 2³¹-pixel row): refused as before, and it costs nobody a picture on the way.
        guard asker == .answer, Double(bytes) <= Double(total) / Self.canvasFraction else { return false }
        let deadline = Date().addingTimeInterval(Self.answerWait)
        var waited = false
        while !roomLocked(for: bytes, asker: .answer) {
            let available = available ?? Self.deviceAvailableNow()
            let valveShort = available > 0 ? bytes * 2 - available + 1 : 0
            let victims = victimsLocked(need: max(bytes - freeLocked(.answer), valveShort, 1), asker: .answer,
                                        ignoringFloors: false, keeping: nil)
            if !victims.isEmpty {
                condition.unlock()
                victims.forEach { $0.evict() }
                lockState()
                continue
            }
            // **Nothing left to take: wait for what other work in flight hands back** — another
            // answer's picture, a rebuild's pair, the ghost's pictures are handed back when that work
            // lands or is cancelled (the old pair a new one replaces goes at its landing, just after
            // the work ends: `landingGrace`), so waiting for them bounds what the app holds where
            // granting past the budget stacked every answer running at once on top of it (TODO (18):
            // six layer pictures and two merged pairs at an Undo, 1,096 of 888 MiB). Only work that
            // holds nothing of its own waits, so no two waiters each hold what the other needs; main
            // never waits (rule 1); a bake is never waited for (it would hold an answer for seconds);
            // and the wait is bounded — past it the answer is granted anyway, as before, and counted.
            let now = Date()
            // Later work parked holding memory is waited for too, because it does not keep it: asked at its
            // checkpoint while this answer waits, it gives back what it holds (`laterWorkMustGiveBack`).
            // A bake still walking is not — it would hold the answer until its next checkpoint.
            let waitable = inFlightWaitableLocked() + parkedLaterBytesLocked(at: now)
            guard !Thread.isMainThread, let ledger, ledger.isOpen, !holdsLocked(ledger),
                  waitable > 0 || now < landingGraceUntil, now < deadline else { break }
            if !waited { answerWaitCount += 1; waited = true }
            answersWaitingForRoom += 1
            condition.wait(until: waitable > 0 ? deadline : min(deadline, landingGraceUntil))
            answersWaitingForRoom -= 1
            settleForgottenLocked()
        }
        if !roomLocked(for: bytes, asker: .answer) {
            // Why it did not wait: main, no work of its own, memory already held in its work, the wait
            // ran out, or nothing in flight to wait for — `overdrafts:` counts by size and reason.
            // `pastPeak`: work admitted for its peak asked for more than it said (rule 5's estimate was short).
            let why = Thread.isMainThread ? "main" : ledger.map { ledger -> String in
                holdsLocked(ledger) ? (insidePeakLocked(ledger) ? "pastPeak" : "holds")
                    : waited ? "waited" : "nothingInFlight"
            } ?? "noWork"
            overdraftCount += 1
            overdraftsBySize["\(site)+\(bytes >> 20)MiB/\(why)", default: 0] += 1
            if Self.attributesPeaks {
                lastOverdraft = "\(site)+\(bytes >> 20)@\((residentBytes + grantedBytes) >> 20)[\(why)]=" + holdersLocked()
            }
        }
        return true
    }

    /// How long an answer with nothing to take waits for other work's grants to come back before it is
    /// granted past the budget — long enough for a picture's walk or a pair's composite to land under
    /// load, short enough that a wait that will not end costs the artist less than a second.
    static let answerWait: TimeInterval = 1

    /// Answers that waited for room since launch — `answerWaits` in the census.
    var answerWaits: Int { lockState(); defer { condition.unlock() }; return answerWaitCount }
    private var answerWaitCount = 0
    /// How long after work ends with memory it kept an answer still waits for the landing that
    /// follows it on main to hand back what it replaces (an old pair, an old picture).
    static let landingGrace: TimeInterval = 0.25
    private var landingGraceUntil = Date.distantPast
    /// Bytes granted inside each piece of work still running, with its class — what is *in flight*.
    private var inFlightByLedger: [ObjectIdentifier: Int] = [:]
    private var waitableLedgers: Set<ObjectIdentifier> = []

    /// Bytes in flight in answers and R2 work — what an answer may wait for. Caller holds the lock.
    private func inFlightWaitableLocked() -> Int {
        waitableLedgers.reduce(0) { $0 + (inFlightByLedger[$1] ?? 0) }
    }

    /// Bytes held by later work parked at its checkpoint now — what it gives back at once while an answer
    /// waits (`laterWorkMustGiveBack`): work that asked within the last few park intervals. Caller holds the lock.
    private func parkedLaterBytesLocked(at now: Date) -> Int {
        parkedLater.values.reduce(0) { $0 + (now.timeIntervalSince($1.asked) < Self.parkedLaterFreshness ? $1.bytes : 0) }
    }
    /// Later work parked at its checkpoint, by its work: what it held when it last asked, and when.
    private var parkedLater: [ObjectIdentifier: (bytes: Int, asked: Date)] = [:]
    /// How recently parked work must have asked to count as parked — a few of its park intervals.
    private static let parkedLaterFreshness: TimeInterval = 0.1

    /// Bytes `ledger`'s work and the work it runs inside have in flight. Caller holds the lock.
    private func heldInFlightLocked(_ ledger: WorkLedger) -> Int {
        var work: WorkLedger? = ledger, bytes = 0
        while let current = work {
            bytes += inFlightByLedger[ObjectIdentifier(current)] ?? 0
            work = current.parent
        }
        return bytes
    }

    /// Answers waiting for room now (`makeRoomLocked`) — what later work at its checkpoint gives way to.
    private var answersWaitingForRoom = 0

    /// **Whether later work parked at its checkpoint must give back what it holds** — SCHEDULER.md rule 5:
    /// R2/R3 stay queued holding nothing, and no job holding memory waits for more. A bake parks while an
    /// answer runs (rule 3); parked holding its frame, it kept 95 MiB out of the answer's reach for as long
    /// as the answer ran, and the answer was granted past the budget on top of it (the install gate, Dec 7:
    /// `FrameBaker:862=95` among the holders at the Move lift's 1,266 MiB). True while an answer waits for
    /// room and the asking later work holds memory of its own: counted as a refusal, so the work declines
    /// whole as it does when refused (`FrameBaker`'s `.deferred`: the frame stays dirty and is tried again).
    /// Asked at every turn of the park (`Scheduler.parkWhileOutranked`), so the asking is also what says
    /// the work is parked: an answer waits only for later work that will give back at once.
    func laterWorkMustGiveBack() -> Bool {
        guard JobClass.current == .later, let ledger = WorkLedger.current else { return false }
        lockState(); defer { condition.unlock() }
        let key = ObjectIdentifier(ledger), held = heldInFlightLocked(ledger), now = Date()
        parkedLater = parkedLater.filter { $0.key != key && now.timeIntervalSince($0.value.asked) < Self.parkedLaterFreshness }
        guard held > 0 else { return false }
        guard answersWaitingForRoom > 0 else {
            parkedLater[key] = (held, now)
            return false
        }
        givenBackCount += 1
        noteRefusalLocked(0, asker: .later, site: "giveBack")
        return true
    }

    /// Later work that gave back what it held to an answer waiting for room, since launch.
    var givenBack: Int { lockState(); defer { condition.unlock() }; return givenBackCount }
    private var givenBackCount = 0

    /// Counts `bytes` as in flight in `ledger`'s work, while it runs. Caller holds the lock.
    private func chargeLedgerLocked(_ ledger: WorkLedger?, _ bytes: Int) {
        guard let ledger else { return }
        let key = ObjectIdentifier(ledger)
        if let held = inFlightByLedger[key] { inFlightByLedger[key] = held + bytes; return }
        guard ledger.whenEnded({ [weak self] ended in self?.workEnded(ended) }) else { return }
        inFlightByLedger[key] = bytes
        if ledger.jobClass != .later { waitableLedgers.insert(key) }
    }

    /// The work ended: what it kept is no longer in flight. A waiting answer looks again.
    private func workEnded(_ ledger: WorkLedger) {
        lockState()
        let key = ObjectIdentifier(ledger)
        if let kept = inFlightByLedger.removeValue(forKey: key), kept > 0, waitableLedgers.contains(key) {
            landingGraceUntil = Date().addingTimeInterval(Self.landingGrace)
        }
        waitableLedgers.remove(key)
        condition.broadcast()
        condition.unlock()
    }

    /// Answers granted past what eviction could free since launch — `overdrafts:` in the census.
    var overdrafts: Int { lockState(); defer { condition.unlock() }; return overdraftCount }
    private var overdraftCount = 0
    private var overdraftsBySize: [String: Int] = [:]

    // MARK: - Internals

    private func read<T>(_ body: () -> T) -> T {
        lockState(); defer { condition.unlock() }
        return body()
    }

    private func returnGrant(_ bytes: Int, site: String, ledger: WorkLedger?, pool: Peak?) {
        lockState()
        let returned = giveBackLocked(bytes, site: site, ledger: ledger, to: pool)
        condition.unlock()
        if returned { roomReturned() }
    }

    /// Hands `bytes` back to the innermost admitted peak still open on `pool`'s chain — the work still
    /// runs, so they stay its — or else to the budget. True when the budget got them. Caller holds the lock.
    private func giveBackLocked(_ bytes: Int, site: String, ledger: WorkLedger?, to pool: Peak?) -> Bool {
        var open = pool
        while let peak = open, !peak.open { open = peak.parent }
        grantsBySite[site, default: 0] -= bytes
        if let peak = open {
            peak.remaining += bytes
            grantsBySite[peak.site, default: 0] += bytes
            return false
        }
        grantedBytes -= bytes
        if let ledger, let held = inFlightByLedger[ObjectIdentifier(ledger)] {
            inFlightByLedger[ObjectIdentifier(ledger)] = held - bytes
        }
        return true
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
        var spillNow = false
        defer { if spillNow { startSpill(entry) } }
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
            if entry.charged { notePeakLocked() }
        }
        spillNow = spillDueLocked(entry)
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
        settleForgottenLocked()
    }

    /// Drops the charges of entries that died since the last look. Caller holds the lock.
    private func settleForgottenLocked() {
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
    /// `wholeOrNothing` (an admission): when everything `asker` may take would not free `need`, takes
    /// nothing — a request that will be refused anyway must not cost the artist an undo step or a
    /// picture on the way (MEASURED in the fast tier: a fill render the size of 2³¹ pixels emptied the
    /// history before it was refused). Caller holds the lock.
    private func victimsLocked(need: Int, asker: JobClass, ignoringFloors: Bool, keeping kept: Entry?,
                               wholeOrNothing: Bool = false) -> [Entry] {
        guard need > 0 else { return [] }
        let (victims, freed) = chosenLocked(need: need, asker: asker, ignoringFloors: ignoringFloors,
                                            keeping: kept.map { [ObjectIdentifier($0)] } ?? [])
        if wholeOrNothing && freed < need { return [] }
        for entry in victims {
            if entry.charged { residentBytes -= entry.storedBytes }
            entry.storedBytes = 0
            entries.removeValue(forKey: ObjectIdentifier(entry))
        }
        evictionCount += victims.count
        return victims
    }

    /// **What `asker` may evict, in the one order, until `need` bytes are named** — chosen, nothing taken:
    /// `victimsLocked` takes them, `roomForLaterWork` counts them. Caller holds the lock.
    private func chosenLocked(need: Int, asker: JobClass, ignoringFloors: Bool,
                              keeping kept: Set<ObjectIdentifier>) -> (victims: [Entry], freed: Int) {
        let candidates = entries.values.compactMap(\.entry).filter { entry in
            guard !kept.contains(ObjectIdentifier(entry)), entry.storedNextUse != .now else { return false }
            // An answer takes the artist's data only by writing it out (an entry with a `spill`).
            if asker == .answer { return entry.canBeTakenByAnAnswer }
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
            victims.append(entry)
        }
        return (victims, freed)
    }
}
