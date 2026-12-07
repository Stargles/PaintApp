import Foundation

/// **How much free disk the machine has** — the one platform fact the bake's limit needs, behind a
/// seam so the engine asks a question and a test (or another OS) answers it.
nonisolated protocol DiskSpace: Sendable {
    /// Bytes an app may still write on the volume holding `url`, or nil when the volume cannot say.
    func freeBytes(at url: URL) -> Int?
}

/// **The disk limit for baked frames** — SCHEDULER_DESIGN.md §3 (d): `min(4 GiB, 10% of free disk)`,
/// and always 2 GiB left free. Read from the machine when a store opens and again when a write
/// fails, never assumed: the figures here are the policy, the disk is the input.
///
/// "Free disk" is what the volume has plus what this store already holds, so the limit does not
/// shrink as the bakes it counts fill the volume. Below the reserve the limit is 0: no bake is
/// written and the canvas draws from its layers as it did before there was a bake, which is a slower
/// canvas and never a wrong or a missing one.
nonisolated enum BakeDiskLimit {

    static let cap = 4 * 1024 * 1024 * 1024
    static let fractionDivisor = 10
    static let reserve = 2 * 1024 * 1024 * 1024

    /// The limit for a volume with `capacity` bytes available to bakes (free plus already held).
    static func bytes(capacity: Int) -> Int {
        guard capacity > reserve else { return 0 }
        return min(cap, capacity / fractionDivisor, capacity - reserve)
    }

    /// Who answers "how much is free". The app's is `AppleDisk`; a test substitutes a fixed answer
    /// and restores it.
    nonisolated(unsafe) static var disk: DiskSpace = AppleDisk()

    /// Capacity as read now: what the volume has free plus `held`. Nil when the volume cannot say —
    /// the caller then keeps the figure it had, or, with none, assumes the cap.
    static func capacity(at url: URL, held: Int) -> Int? {
        disk.freeBytes(at: existingAncestor(of: url)).map { $0 + held }
    }

    /// **The one disk limit** (TODO 9 (d)), for a volume holding `url`: the limit over free disk plus every byte the
    /// ledger's holders keep — bakes and spilled tiles count against one number, not one each. Nil when the volume
    /// cannot say.
    static func sharedLimit(at url: URL, ledger: DiskLedger = .shared) -> Int? {
        capacity(at: url, held: ledger.heldBytes()).map(bytes(capacity:))
    }

    /// A directory that exists, at or above `url`: a root not yet created still lives on a volume.
    private static func existingAncestor(of url: URL) -> URL {
        var candidate = url
        while !FileManager.default.fileExists(atPath: candidate.path), candidate.pathComponents.count > 1 {
            candidate.deleteLastPathComponent()
        }
        return candidate
    }
}

/// **Who holds the disk the one limit counts** (TODO 9 (d), VIEWPORT_RENDER §2.1): every bake directory
/// (`FrameBakeStore`) and every tile store that spills (`TileStore` given a ledger). A holder's room is the one
/// limit less what the *others* hold, so a frame bake and a spilled tile take from the same number. Holders are
/// held weakly and leave when they go; a holder's `held` is read with no lock of the ledger's held, so it may
/// take its own.
nonisolated final class DiskLedger: @unchecked Sendable {

    static let shared = DiskLedger()

    private final class Holder {
        weak var object: AnyObject?
        let held: () -> Int
        init(_ object: AnyObject, held: @escaping () -> Int) { self.object = object; self.held = held }
    }

    private let lock = NSLock()
    private var holders: [ObjectIdentifier: Holder] = [:]

    /// `object` keeps `held()` bytes on disk from now until it goes.
    func register(_ object: AnyObject, held: @escaping () -> Int) {
        lock.lock(); defer { lock.unlock() }
        holders = holders.filter { $0.value.object != nil }
        holders[ObjectIdentifier(object)] = Holder(object, held: held)
    }

    /// Bytes every live holder keeps, but `excluding`'s.
    func heldBytes(excluding: AnyObject? = nil) -> Int {
        lock.lock()
        let others = holders.filter { $0.value.object != nil && $0.key != excluding.map(ObjectIdentifier.init) }.map(\.value)
        lock.unlock()
        return others.reduce(0) { $0 + max(0, $1.held()) }
    }
}
