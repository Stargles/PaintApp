import Darwin
import Foundation
import Metal

/// **What the app holds that `MemoryBudget` does not know about, read at one instant.**
///
/// The install gate reads the app's `phys_footprint` from the Mac once a second, and the budget's
/// own figure from the canvas label when a phase ends — two readings at two moments, so their
/// difference is an inference. TODO (9)(g) asked what the ~300 MiB between them is; a figure
/// subtracted across two instants cannot say. This thread reads both together every millisecond and
/// keeps the instants that matter: the footprint's highest reading with what the budget held then,
/// and the widest gap the run ever showed, with what Metal and malloc held at that instant — the two
/// allocators most of the app's uncounted bytes would come from.
///
/// Armed only with `LayerContentsCensus` (`-uiTestContentsCensus`, simulator): `gap:` on `canvas.host`.
nonisolated final class FootprintGapSampler: @unchecked Sendable {

    static let shared: FootprintGapSampler? = LayerContentsCensus.isArmed ? FootprintGapSampler() : nil

    /// One reading of the four figures, in bytes.
    struct Reading: Equatable {
        var footprint = 0
        var held = 0
        var metal = 0
        var malloc = 0
        var gap: Int { footprint - held }
    }

    private let lock = NSLock()
    // Guarded by `lock`.
    private var atPeak = Reading()
    private var widest = Reading()
    /// Who held the budget at the footprint's peak (`MemoryBudget.holdersField`) — `gapBy:`.
    private var peakHolders = "none"

    private init() {
        MemoryBudget.attributesPeaks = true
        let device = MTLCreateSystemDefaultDevice()
        let thread = Thread { [weak self] in
            while let self {
                self.sample(device: device)
                Thread.sleep(forTimeInterval: 0.001)
            }
        }
        thread.name = "FootprintGapSampler"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func sample(device: MTLDevice?) {
        let footprint = MemoryBudget.residentFootprintBytes()
        let held = MemoryBudget.shared.heldBytesUnlocked
        lock.lock()
        let isPeak = footprint > atPeak.footprint
        let isWidest = footprint - held > widest.gap
        lock.unlock()
        guard isPeak || isWidest else { return }
        var reading = Reading(footprint: footprint, held: held, metal: device.map { Int($0.currentAllocatedSize) } ?? 0)
        var zones = malloc_statistics_t()
        malloc_zone_statistics(nil, &zones)
        reading.malloc = Int(zones.size_in_use)
        let holders = isPeak ? MemoryBudget.shared.holdersField : nil
        lock.lock()
        if isPeak { atPeak = reading; peakHolders = holders ?? peakHolders }
        if isWidest { widest = reading }
        lock.unlock()
    }

    /// `gap:<footprint peak>,<held at that instant>,<widest gap>,<its footprint>,<its Metal>,<its malloc>`
    /// in MiB, all since launch; then `gapBy:`, who held the budget at that peak.
    var field: String {
        lock.lock(); defer { lock.unlock() }
        return "gap:\(atPeak.footprint >> 20),\(atPeak.held >> 20),\(widest.gap >> 20),\(widest.footprint >> 20),"
            + "\(widest.metal >> 20),\(widest.malloc >> 20) gapBy:\(peakHolders)"
    }

    /// The figures as they stand, so the census republishes when one moves.
    var figures: [Int] {
        lock.lock(); defer { lock.unlock() }
        return [atPeak.footprint >> 20, widest.gap >> 20]
    }
}
