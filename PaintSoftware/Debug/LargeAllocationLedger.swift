import Darwin
import Foundation

/// **Who holds the memory `MemoryBudget` does not know about, named by call stack.**
///
/// `FootprintGapSampler` says how wide the gap between the footprint and the budget is; this says
/// what is in it. It hooks libmalloc's logger (the hook Instruments' allocation tracking uses) and
/// keeps every live allocation of `minimumBytes` or more with the return addresses of the code that
/// made it. On every such allocation it reads the footprint and what the budget holds, both without
/// a lock, and when the gap is the widest yet it copies the live table aside. The sampler's thread
/// writes that copy, symbolized, to `gap-ledger.txt` in the app's temporary folder, where the Mac
/// reads it after a gate run. Nothing inside the hook allocates: the table and the copy are made at
/// start, and only allocations of at least `minimumBytes` (page-aligned, which is how libmalloc
/// serves them) take the lock.
///
/// Armed with `-uiTestAllocationLedger` on a simulator — a diagnostic, never an ordinary launch.
nonisolated enum LargeAllocationLedger {

    static let isArmed: Bool = {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("-uiTestAllocationLedger")
        #else
        return false
        #endif
    }()

    static let minimumBytes = 1 << 20
    static let capacity = 4096
    static let depth = 24

    fileprivate struct Slot {
        var address: UInt = 0
        var bytes = 0
        var frames: (UInt, UInt, UInt, UInt, UInt, UInt, UInt, UInt, UInt, UInt, UInt, UInt,
                     UInt, UInt, UInt, UInt, UInt, UInt, UInt, UInt, UInt, UInt, UInt, UInt) =
            (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    fileprivate nonisolated(unsafe) static var lock = os_unfair_lock()
    fileprivate nonisolated(unsafe) static let live = UnsafeMutablePointer<Slot>.allocate(capacity: capacity)
    fileprivate nonisolated(unsafe) static let widest = UnsafeMutablePointer<Slot>.allocate(capacity: capacity)
    fileprivate nonisolated(unsafe) static var widestFigures = (footprint: 0, held: 0, gap: 0, generation: 0)
    fileprivate nonisolated(unsafe) static var written = 0

    /// Installs the hook once.
    static func start() {
        guard isArmed, !started else { return }
        started = true
        live.initialize(repeating: Slot(), count: capacity)
        widest.initialize(repeating: Slot(), count: capacity)
        // Every path the hook takes, once, before it is installed: their metadata is resolved now.
        insert(1 << 14, minimumBytes)
        remove(1 << 14)
        writeIfNew()
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger") else { return }
        let hook = symbol.assumingMemoryBound(to: Optional<Logger>.self)
        hook.pointee = { type, _, arg2, arg3, result, _ in LargeAllocationLedger.logged(type, arg2, arg3, result) }
        let thread = Thread {
            while true {
                Thread.sleep(forTimeInterval: 1)
                LargeAllocationLedger.writeIfNew()
            }
        }
        thread.name = "LargeAllocationLedger"
        thread.start()
    }

    private nonisolated(unsafe) static var started = false

    typealias Logger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void

    private static let allocate: UInt32 = 2, deallocate: UInt32 = 4

    private static func logged(_ type: UInt32, _ arg2: UInt, _ arg3: UInt, _ result: UInt) {
        if type & deallocate != 0 {
            // free: arg2 is the pointer; realloc: arg2 the old pointer, arg3 the new size.
            if arg2 & 0x3FFF == 0 { remove(arg2) }
        }
        if type & allocate != 0 {
            let bytes = type & deallocate != 0 ? Int(arg3) : Int(arg2)
            if bytes >= minimumBytes, result != 0 { insert(result, bytes) }
        }
    }

    private static func index(_ address: UInt) -> Int { Int((address >> 14) % UInt(capacity)) }

    /// The thread inside the lock, so an allocation the runtime makes while it is held (resolving a
    /// type's metadata the first time) re-enters the hook and leaves instead of deadlocking.
    private nonisolated(unsafe) static var owner: pthread_t?

    private static func enter() -> Bool {
        if let owner, pthread_equal(owner, pthread_self()) != 0 { return false }
        os_unfair_lock_lock(&lock)
        owner = pthread_self()
        return true
    }

    private static func leave() {
        owner = nil
        os_unfair_lock_unlock(&lock)
    }

    private static func remove(_ address: UInt) {
        guard enter() else { return }
        var i = index(address)
        for _ in 0..<capacity {
            if live[i].address == address { live[i] = Slot(); break }
            i = (i + 1) % capacity
        }
        leave()
    }

    private static func insert(_ address: UInt, _ bytes: Int) {
        var slot = Slot(address: address, bytes: bytes)
        withUnsafeMutableBytes(of: &slot.frames) { raw in
            let frames = raw.bindMemory(to: UnsafeMutableRawPointer?.self)
            _ = backtrace(frames.baseAddress, Int32(depth))
        }
        let footprint = MemoryBudget.residentFootprintBytes()
        let held = MemoryBudget.shared.heldBytesUnlocked
        guard enter() else { return }
        var i = index(address)
        for _ in 0..<capacity {
            if live[i].address == 0 || live[i].address == address { live[i] = slot; break }
            i = (i + 1) % capacity
        }
        if footprint - held > widestFigures.gap {
            widest.update(from: live, count: capacity)
            widestFigures = (footprint, held, footprint - held, widestFigures.generation + 1)
        }
        leave()
    }

    /// Writes the widest gap's table, largest callers first, when it has moved since the last write.
    private static func writeIfNew() {
        let copy = UnsafeMutablePointer<Slot>.allocate(capacity: capacity)
        defer { copy.deallocate() }
        guard enter() else { return }
        let figures = widestFigures
        copy.update(from: widest, count: capacity)
        leave()
        guard figures.generation != written else { return }
        written = figures.generation
        var bySite: [String: (bytes: Int, count: Int)] = [:]
        var sizes: [String: String] = [:]
        for i in 0..<capacity where copy[i].address != 0 {
            var slot = copy[i]
            let names = withUnsafeBytes(of: &slot.frames) { raw in
                raw.bindMemory(to: UInt.self).compactMap { $0 == 0 ? nil : symbol($0) }
            }
            // The frames after libmalloc's own are the caller's.
            let caller = names.lastIndex { $0.contains("malloc") }.map { $0 + 1 } ?? 0
            let site = names.dropFirst(caller).prefix(12).joined(separator: " < ")
            sizes[site, default: ""] += " \(slot.bytes)"
            bySite[site, default: (0, 0)].bytes += slot.bytes
            bySite[site, default: (0, 0)].count += 1
        }
        let total = bySite.values.reduce(0) { $0 + $1.bytes }
        var text = "footprint \(figures.footprint >> 20) MiB, budget held \(figures.held >> 20), gap \(figures.gap >> 20); "
            + "live allocations >= 1 MiB: \(total >> 20) MiB\n"
        for (site, figure) in bySite.sorted(by: { $0.value.bytes > $1.value.bytes }) {
            text += "\(figure.bytes >> 20) MiB in \(figure.count) [\(sizes[site] ?? "")]: \(site)\n"
        }
        try? text.write(toFile: NSTemporaryDirectory() + "gap-ledger.txt", atomically: true, encoding: .utf8)
    }

    private static func symbol(_ address: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let name = info.dli_sname else {
            return String(address, radix: 16)
        }
        return String(cString: name)
    }
}
