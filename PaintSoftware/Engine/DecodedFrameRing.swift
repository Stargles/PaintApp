import Foundation
import CoreGraphics

/// One decoded baked frame: tightly packed BGRA rows, premultiplied, alpha first.
///
/// RENDER §3.5 fixes the layout, and it is the layout for a reason rather than a taste: **BGRA
/// premultiplied-first is what Core Animation wants**, so a frame handed to a layer in it is
/// displayed with no conversion at all. The convert that costs a hitch per stroke-lift today
/// (BUGS.md) happens once, off-main, at bake time instead. The store writes these bytes and this
/// type is what comes back out of the decoder.
///
/// A value type, and deliberately: it crosses out of `DecodedFrameRing`'s lock as a copy, so
/// `makeImage()` — the expensive half — runs with no lock held while the baker keeps inserting.
/// `Data` is copy-on-write, so "a copy" is a retain.
struct DecodedFrame {

    let width: Int
    let height: Int

    /// Row stride. Kept as its own field rather than assumed to be `width * 4`: the decoder writes
    /// back whatever stride the encoder recorded in the store's header, and a texture readback can
    /// legitimately be padded.
    let bytesPerRow: Int

    /// The pixels, `bytesPerRow * height` of them at minimum.
    let pixels: Data

    var byteCount: Int { pixels.count }

    init(width: Int, height: Int, bytesPerRow: Int, pixels: Data) {
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
    }

    /// Tightly packed, `width * 4` bytes a row.
    init(width: Int, height: Int, pixels: Data) {
        self.init(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)
    }

    /// The frame cut to `rect`, in whole pixels from the top-left, tightly packed — the artwork out of
    /// a canvas that carries padding (TODO (127)). Self when `rect` is the whole frame, so cutting
    /// nothing copies nothing.
    ///
    /// Nil when `rect` is empty or reaches outside the frame, or the buffer disagrees with the
    /// dimensions: a cut that silently clamped would hand back a picture of a different size than
    /// the one the caller sized a movie for.
    func cropped(to rect: CGRect) -> DecodedFrame? {
        let x = Int(rect.minX), y = Int(rect.minY)
        let cutWidth = Int(rect.width), cutHeight = Int(rect.height)
        guard CGFloat(x) == rect.minX, CGFloat(y) == rect.minY,
              CGFloat(cutWidth) == rect.width, CGFloat(cutHeight) == rect.height,
              x >= 0, y >= 0, cutWidth > 0, cutHeight > 0,
              x + cutWidth <= width, y + cutHeight <= height,
              bytesPerRow >= width * 4, pixels.count >= bytesPerRow * height else { return nil }
        if x == 0, y == 0, cutWidth == width, cutHeight == height { return self }
        var out = Data(count: cutWidth * cutHeight * 4)
        out.withUnsafeMutableBytes { destination in
            pixels.withUnsafeBytes { source in
                guard let dst = destination.baseAddress, let src = source.baseAddress else { return }
                for row in 0..<cutHeight {
                    memcpy(dst + row * cutWidth * 4, src + (y + row) * bytesPerRow + x * 4, cutWidth * 4)
                }
            }
        }
        return DecodedFrame(width: cutWidth, height: cutHeight, pixels: out)
    }

    /// The frame as a `CGImage`, **without copying the pixels**: the provider is built over the
    /// `Data` itself, so this is a retain and a header rather than a `bytesPerRow * height` memcpy.
    /// At 2048² that is 16.8 MB not moved, per displayed frame, at 24 fps.
    ///
    /// Callable from any thread and off the ring's lock — nothing here touches the ring.
    ///
    /// Nil rather than a malformed image when the dimensions and the buffer disagree, which is the
    /// shape a truncated or corrupt store file arrives in. `shouldInterpolate: false` matches every
    /// other `CGImage` this app mints from a provider (`Compositor.makeImage`,
    /// `MetalCompositor.readBack`, `MaskResolver`), and `PixelOps.deviceRGBColorSpace` is the one
    /// spelling of the space they all share.
    func makeImage() -> CGImage? {
        guard width > 0, height > 0, bytesPerRow >= width * 4 else { return nil }
        guard pixels.count >= bytesPerRow * height else { return nil }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: PixelOps.deviceRGBColorSpace,
                       bitmapInfo: bitmapInfo, provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// The frames just ahead of the playhead, decoded and resident, under a **byte** budget.
///
/// RENDER §3.5: *"A small decoded ring holds the frames just ahead of the playhead, under a byte
/// budget rather than a count. Play never decodes on the display thread."* The scheduler decodes
/// ahead into this on its own queue; the playback tick reads out of it and displays. A miss is not
/// an error — it is §2.10, the previous picture staying up while the bake catches up.
///
/// ## Bytes, not a count
///
/// A count is not a budget when a frame's size is the artist's own knob: at the Render Resolution
/// slider's extremes one frame is 0.1 MB or 16.8 MB, so "hold eight frames" is 1 MB on one document
/// and 134 MB on another. The whole feature exists because the iPad has little memory (§1), so the
/// ceiling has to be the thing that is actually scarce.
///
/// ## Keyed by the bake key's digest, not by frame number
///
/// A hold's nine frames share one key and are therefore **one entry** — which is the entire reason
/// RENDER §3.3 leaves `frame` out of the key, and a ring keyed by frame number would throw that
/// away nine times over. It also makes staleness impossible to express: an edit moves the key, so
/// a resident entry can never be served for a frame whose key has changed. There is no invalidation
/// path in this type because there is nothing to invalidate — that is the property, not an omission.
///
/// ## Eviction is LRU by last access, with a kept set the caller names
///
/// LRU is "drop the frame furthest behind the playhead" without this type knowing what a playhead
/// is — the scheduler decodes ahead in playhead order and the tick reads in playhead order, so
/// recency of access *is* proximity to the playhead — **for as long as the ring is wider than the
/// window being walked.** It is the wrong answer the moment it is not: filling the frame two ahead
/// of the playhead into a ring that holds two evicts the frame *one* ahead, because that one was
/// inserted earlier, and the next flip then misses on the very frame the top-up was for. MEASURED
/// on the owner's iPad 9 and on the simulator alike, a 3-frame loop at 4096² (the ring holds two
/// such frames) decoded on the display thread on 80% of its flips that way.
///
/// So `insert(_:for:keeping:)` takes the digests the caller knows are nearer than the one it is
/// inserting, and evicts LRU only among the rest — refusing, rather than displacing a kept entry,
/// when the frame would not otherwise fit. The ring still knows nothing about frames or playheads;
/// it knows which of its entries the caller would rather keep than the one arriving.
///
/// ## Thread safety
///
/// The baker inserts on its own queue while the display thread reads, so every operation is taken
/// under one `NSLock` held for its whole body — the same bargain `CompositorMetalEngine` makes
/// (RENDER §4). Nothing expensive happens inside it: `frame(for:)` returns a value type and
/// `DecodedFrame.makeImage()` runs outside.
nonisolated final class DecodedFrameRing {

    private let lock = NSLock()

    private var frames: [String: DecodedFrame] = [:]

    /// Each resident frame's charge in the one budget (`MemoryBudget`), which may evict it.
    private var charges: [String: MemoryBudget.Entry] = [:]

    /// The name and next use this ring's frames carry in the one budget.
    /// What a frame let go costs to get back: one decode of its level off disk — 5.9 ms for a 4096²
    /// half level in a Debug build, MEASURED in S2; the order of magnitude is what the order reads.
    static let reloadMs = 10.0
    static let defaultBudgetName = "DecodedFrameRing"

    private let budgetName: String
    private var budgetNextUse: MemoryBudget.NextUse

    /// Digests least-recently-used first. An array rather than a heap or a linked list because the
    /// ring holds `byteBudget / frameBytes` entries — single digits to low tens at any realistic
    /// budget and frame size — so the O(n) touch is a handful of pointer moves and the alternative
    /// is bookkeeping that costs more than it saves.
    private var recency: [String] = []

    private var residentBytes = 0

    private var budget: Int

    /// - Parameter byteBudget: the ceiling. Clamped at zero; a zero budget is a legal, working
    ///   ring that holds nothing, which is what a device under memory pressure should be able to
    ///   ask for without the caller needing a second code path.
    /// `charged: false` when the frames' pixels hold their own grant (`FrameBakeStore`'s decoder
    /// admits each one for its lifetime), so the ring's entries only name what an eviction frees.
    init(byteBudget: Int, budgetName: String = DecodedFrameRing.defaultBudgetName, nextUse: MemoryBudget.NextUse = .soon(rank: 0),
         charged: Bool = true) {
        budget = max(byteBudget, 0)
        self.budgetName = budgetName
        budgetNextUse = nextUse
        self.charged = charged
    }

    private let charged: Bool

    /// The ceiling, in bytes. **Lowering it evicts immediately** rather than at the next insert:
    /// the reason to lower it is that the memory is needed now.
    var byteBudget: Int {
        get {
            lock.lock()
            defer { lock.unlock() }
            return budget
        }
        set {
            lock.lock()
            budget = max(newValue, 0)
            let released = evictLocked()
            lock.unlock()
            released.forEach { $0.update(bytes: 0) }
        }
    }

    /// How many bytes are resident.
    /// **What the ring's frames are worth to the one budget.** While the animation plays they are
    /// the next frames on screen (`.current`, which only an R1 answer may evict); stopped, they are
    /// kept in case (`.cache`), so a bake of a frame nobody has seen yet can take their room — the
    /// ring refills ahead of the playhead when play starts (`FrameBaker.topUpRing`).
    var nextUse: MemoryBudget.NextUse {
        get { lock.lock(); defer { lock.unlock() }; return budgetNextUse }
        set {
            lock.lock()
            budgetNextUse = newValue
            let held = Array(charges.values)
            lock.unlock()
            held.forEach { $0.setNextUse(newValue) }
        }
    }

    var byteCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return residentBytes
    }

    /// How many frames are resident. Diagnostics and tests — the budget is bytes.
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return frames.count
    }

    /// Takes `frame` in under `digest`, evicting least-recently-used entries — other than `kept` —
    /// to stay under budget.
    ///
    /// - Parameter kept: digests that must survive this insert: the frames the caller knows play
    ///   will want *before* the one arriving. When the frame cannot fit without displacing one of
    ///   them, nothing is stored and nothing is evicted.
    /// - Returns: false when the frame was **not** stored, which happens for two reasons: it is
    ///   larger than the whole budget, or it would have displaced a kept entry. The first is refused
    ///   rather than admitted over the ceiling, because the ring is an optimisation and the store is
    ///   the truth — a frame too big to cache is decoded per display instead, which is slow, where
    ///   blowing the ceiling is a crash on the device this feature exists to fit inside. The second
    ///   is what keeps a top-up from evicting the frame the next flip needs. A frame that merely
    ///   does not fit *right now* is stored and something older leaves.
    @discardableResult
    func insert(_ frame: DecodedFrame, for digest: String, keeping kept: Set<String> = []) -> Bool {
        lock.lock()
        guard frame.byteCount <= budget else { lock.unlock(); return false }
        let alreadyResident = frames[digest]?.byteCount ?? 0
        var shortfall = residentBytes - alreadyResident + frame.byteCount - budget
        var evicting: [String] = []
        for candidate in recency where shortfall > 0 && candidate != digest && !kept.contains(candidate) {
            evicting.append(candidate)
            shortfall -= frames[candidate]?.byteCount ?? 0
        }
        guard shortfall <= 0 else { lock.unlock(); return false }
        var released = evicting.compactMap { removeLocked($0) }
        if let replaced = removeLocked(digest) { released.append(replaced) }
        frames[digest] = frame
        recency.append(digest)
        residentBytes += frame.byteCount
        let owner = MemoryBudget.EntryRef()
        let charge = MemoryBudget.shared.entry(budgetName, nextUse: budgetNextUse,
                                               comesBack: .disk(ms: Self.reloadMs), charged: charged) { [weak self] in
            self?.evicted(digest, charge: owner.entry)
        }
        owner.entry = charge
        charges[digest] = charge
        lock.unlock()
        released.forEach { $0.update(bytes: 0) }
        charge.update(bytes: frame.byteCount)
        MemoryBudget.shared.settle(keeping: charge)
        return true
    }

    /// The one budget took `digest`'s frame back to make room.
    private func evicted(_ digest: String, charge: MemoryBudget.Entry?) {
        lock.lock()
        let released = charge != nil && charges[digest] === charge ? removeLocked(digest) : nil
        lock.unlock()
        released?.update(bytes: 0)
    }

    func frame(for digest: String) -> DecodedFrame? {
        lock.lock()
        defer { lock.unlock() }
        guard let frame = frames[digest] else { return nil }
        if let index = recency.firstIndex(of: digest), index != recency.count - 1 {
            recency.remove(at: index)
            recency.append(digest)
        }
        charges[digest]?.touch()
        return frame
    }

    /// Whether `digest` is resident, **without** touching its recency — so a caller can ask what
    /// is warm (the timeline's baked-frame indication, RENDER §3.7) without reordering eviction.
    func contains(_ digest: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return frames[digest] != nil
    }

    /// Drops everything. The document closing, or the store being dumped.
    func removeAll() {
        lock.lock()
        let released = Array(charges.values)
        frames.removeAll()
        charges.removeAll()
        recency.removeAll()
        residentBytes = 0
        lock.unlock()
        released.forEach { $0.update(bytes: 0) }
    }

    // MARK: - Under the lock

    /// Returns the charges of what it evicted, to be released with the lock dropped.
    private func evictLocked() -> [MemoryBudget.Entry] {
        var released: [MemoryBudget.Entry] = []
        while residentBytes > budget, let oldest = recency.first {
            guard frames[oldest] != nil else { recency.removeFirst(); continue }
            if let charge = removeLocked(oldest) { released.append(charge) }
        }
        return released
    }

    /// Removes `digest` and returns its charge, to be released with the lock dropped.
    @discardableResult
    private func removeLocked(_ digest: String) -> MemoryBudget.Entry? {
        guard let frame = frames.removeValue(forKey: digest) else { return nil }
        residentBytes -= frame.byteCount
        if let index = recency.firstIndex(of: digest) { recency.remove(at: index) }
        return charges.removeValue(forKey: digest)
    }
}
