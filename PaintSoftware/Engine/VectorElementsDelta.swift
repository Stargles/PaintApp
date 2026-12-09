import Foundation

/// **An edit to a display list, as what it changed and nothing else** — TODO 16. An undo step used to
/// hold the whole `[VectorElement]` on each side of its edit, so its memory grew with the cel (~1.15 MB a
/// step on a 2,000-stroke cel, INFERRED) instead of with the edit. A delta holds only the elements the
/// edit removed and the ones it inserted, each where it was, so a step costs what the artist changed.
///
/// **The shape.** Elements the two lists share, equal in value, are survivors and are not held. Everything
/// else is a removal from the old list and an insertion into the new one — a recolour or a nudge is the
/// old element removed and the new one inserted at the same place, a z-order move is the same element
/// removed from one place and inserted at another. Between two consecutive survivors the old list has a
/// run of removed elements and the new list a run of inserted ones; that pair is a `Hunk`, named by the
/// survivor in front of it (nil at the head). One representation therefore serves both directions: Undo
/// swaps each hunk's inserted run for its removed run, Redo the reverse.
///
/// **Why values and not declared ids.** A caller's "rewritten" set can under-declare; comparing the elements
/// cannot. `VectorElement` is `Equatable` for this: an array compared with itself is one storage check, so an
/// element that was only copied costs a handful of field compares, and only an element whose buffers really
/// differ is read sample by sample. (Comparing the structs' bytes was tried first and is wrong: a copy leaves
/// its padding unspecified, so equal elements read as different — MEASURED, every slot of a copied array.)
/// Survivors are chosen by longest increasing subsequence of their position in the new list, so a reorder
/// keeps the elements that did not move and holds the ones that did.
///
/// **Applying costs one pass over the list it is applied to**, the same order as the whole-list swap it
/// replaces, and holds nothing afterwards. It applies to whatever the canvas holds, so it needs the stack's
/// own discipline (the list is the one the step was recorded against); a hunk whose anchor is not there
/// is put at the end rather than lost.
///
/// Element ids must be unique within a list, as the canvas already requires.
struct VectorElementsDelta {
    /// The elements between two survivors: `removed` stood there in the old list, `inserted` stand
    /// there in the new one. `anchor` is the survivor before them, nil at the head.
    struct Hunk: Codable {
        let anchor: UUID?
        /// Where this hunk's removed and inserted elements sit in `removed` and `inserted`.
        let removed: Range<Int>
        let inserted: Range<Int>
    }

    /// Which way a delta is applied.
    enum Direction {
        /// Back to the old list.
        case undo
        /// Forward to the new list.
        case redo
    }

    /// The hunks and the elements themselves, in one object so an undo step can write all of it to disk and
    /// read it back (`ElementStorage`): a step past the newest few keeps only this reference in memory.
    let storage: ElementStorage
    /// Where each run sits.
    var hunks: [Hunk] { storage.hunks }
    /// Every removed element, hunk by hunk — what the old list had that the new one does not.
    var removed: [VectorElement] { storage.removed }
    /// Every inserted element, hunk by hunk.
    var inserted: [VectorElement] { storage.inserted }

    let isEmpty: Bool

    /// What changed turning `old` into `new`; `pages` is where it goes on disk past the newest steps.
    init(from old: [VectorElement], to new: [VectorElement], pages: UndoPages = .shared) {
        var removed: [VectorElement] = [], inserted: [VectorElement] = []
        let hunks = Self.hunks(from: old, to: new, removed: &removed, inserted: &inserted)
        isEmpty = hunks.isEmpty
        storage = ElementStorage(hunks: hunks, removed: removed, inserted: inserted, pages: pages)
    }

    /// Brings the elements back from disk if they were written out, ready for a press. False when they
    /// could not be read, and the press must not happen.
    func prepare() -> Bool { storage.load() }

    /// The list a press leaves: `list` with the elements the step did not leave there swapped for the
    /// ones it did. `list` is the list the step was recorded against, in the other state.
    func applied(_ direction: Direction, to list: [VectorElement]) -> [VectorElement] {
        let (hunks, removed, inserted) = storage.contents
        // Derived here rather than kept: the press already walks the list, and a step in the history then
        // holds no per-element memory once its storage is on disk.
        let leaving = Set((direction == .undo ? inserted : removed).lazy.map(\.id))
        func arriving(_ hunk: Hunk) -> ArraySlice<VectorElement> {
            direction == .undo ? removed[hunk.removed] : inserted[hunk.inserted]
        }
        var byAnchor: [UUID: Hunk] = [:]
        var head: Hunk?
        for hunk in hunks {
            if let anchor = hunk.anchor { byAnchor[anchor] = hunk } else { head = hunk }
        }
        var result: [VectorElement] = []
        result.reserveCapacity(list.count + inserted.count)
        if let head { result.append(contentsOf: arriving(head)) }
        for element in list where !leaving.contains(element.id) {
            result.append(element)
            if let hunk = byAnchor.removeValue(forKey: element.id) { result.append(contentsOf: arriving(hunk)) }
        }
        // An anchor that is not in the list means the list is not the one this was recorded against.
        // Dropping the hunk would lose ink; the end of the list keeps it.
        for hunk in hunks where hunk.anchor.map({ byAnchor[$0] != nil }) == true {
            result.append(contentsOf: arriving(hunk))
        }
        return result
    }

    // MARK: Building

    private static func hunks(from old: [VectorElement], to new: [VectorElement],
                              removed: inout [VectorElement], inserted: inout [VectorElement]) -> [Hunk] {
        // The common head and tail first: a stroke added, or a cut that touched one stretch, leaves the
        // rest of the cel in them, and this is all the work such an edit needs.
        let shortest = min(old.count, new.count)
        var head = 0
        while head < shortest, old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < shortest - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        let oldMiddle = old[head..<(old.count - tail)], newMiddle = new[head..<(new.count - tail)]
        let headAnchor = head > 0 ? old[head - 1].id : nil
        if oldMiddle.isEmpty, newMiddle.isEmpty { return [] }

        var newIndex: [UUID: Int] = [:]
        newIndex.reserveCapacity(newMiddle.count)
        for (offset, element) in newMiddle.enumerated() { newIndex[element.id] = offset }
        // Candidates to stay: in both middles and unchanged, as (old offset, new offset), in old order.
        var candidates: [(old: Int, new: Int)] = []
        for (offset, element) in oldMiddle.enumerated() {
            guard let at = newIndex[element.id], element == newMiddle[newMiddle.startIndex + at] else { continue }
            candidates.append((offset, at))
        }
        let survivors = longestIncreasing(candidates.map(\.new)).map { candidates[$0] }

        var hunks: [Hunk] = []
        var anchor = headAnchor
        var oldNext = 0, newNext = 0
        func close(oldEnd: Int, newEnd: Int) {
            guard oldEnd > oldNext || newEnd > newNext else { return }
            let gone = oldMiddle[(oldMiddle.startIndex + oldNext)..<(oldMiddle.startIndex + oldEnd)]
            let came = newMiddle[(newMiddle.startIndex + newNext)..<(newMiddle.startIndex + newEnd)]
            hunks.append(Hunk(anchor: anchor,
                              removed: removed.count..<(removed.count + gone.count),
                              inserted: inserted.count..<(inserted.count + came.count)))
            removed.append(contentsOf: gone)
            inserted.append(contentsOf: came)
        }
        for survivor in survivors {
            close(oldEnd: survivor.old, newEnd: survivor.new)
            anchor = oldMiddle[oldMiddle.startIndex + survivor.old].id
            oldNext = survivor.old + 1
            newNext = survivor.new + 1
        }
        close(oldEnd: oldMiddle.count, newEnd: newMiddle.count)
        return hunks
    }

    /// The indices of a longest strictly increasing subsequence of `values`.
    private static func longestIncreasing(_ values: [Int]) -> [Int] {
        guard !values.isEmpty else { return [] }
        var tails: [Int] = []          // tails[k]: index of the smallest tail of an increasing run of k + 1
        var previous = [Int](repeating: -1, count: values.count)
        for (index, value) in values.enumerated() {
            var low = 0, high = tails.count
            while low < high {
                let mid = (low + high) / 2
                if values[tails[mid]] < value { low = mid + 1 } else { high = mid }
            }
            if low > 0 { previous[index] = tails[low - 1] }
            if low == tails.count { tails.append(index) } else { tails[low] = index }
        }
        var result: [Int] = []
        var at = tails.last
        while let index = at { result.append(index); at = previous[index] >= 0 ? previous[index] : nil }
        return result.reversed()
    }
}

extension VectorCanvas {
    /// Puts an undo step's edit back (or forward) on the canvas as it stands, through the one seam every
    /// list swap comes through — see `restoreElements(_:changedInk:rewriting:)` for what the two
    /// arguments mean.
    func restoreElements(_ direction: VectorElementsDelta.Direction, of delta: VectorElementsDelta,
                         changedInk: CGRect?, rewriting rewritten: Set<UUID> = []) {
        restoreElements(delta.applied(direction, to: elements), changedInk: changedInk, rewriting: rewritten)
    }
}

/// **A delta's elements, in one object that can go to disk** — TODO 16's spill. Removing every stroke of a
/// 4,000-stroke cel is one step of about 8 MiB (MEASURED), and the owner's rule is that memory never
/// refuses: it spills. Its strokes and text are written as one binary property list and read back on the next press (see
/// `spillsToDisk` for why nothing is written through the lossy project format); a placed picture, video or
/// stream stays in memory, since its pixels spill on their own through `RasterSource`.
///
/// Reading is by `load()`, which a step's prepare hook calls before the press, so the press itself never
/// finds the elements gone.
final class ElementStorage: UndoSpillable {
    private let lock = NSLock()
    private var heldHunks: [VectorElementsDelta.Hunk]?
    private var removedElements: [VectorElement]?
    private var insertedElements: [VectorElement]?
    private let removedCount: Int, insertedCount: Int
    /// What stayed in memory while the rest was on disk, by position in `removed + inserted`.
    private var stayed: [Int: VectorElement] = [:]
    /// Where the payload sits in the shared pages once written (`UndoPages`). Kept after a read: the payload
    /// never changes, so writing it out again only lets the memory go.
    private var blob: UndoPages.Blob?
    private let pages: UndoPages
    /// Whether there is anything to write: strokes and text. The rest stays put.
    let canSpill: Bool

    init(hunks: [VectorElementsDelta.Hunk], removed: [VectorElement], inserted: [VectorElement],
         pages: UndoPages = .shared) {
        heldHunks = hunks
        removedElements = removed
        insertedElements = inserted
        canSpill = (removed + inserted).contains(where: Self.spillsToDisk)
        removedCount = removed.count
        insertedCount = inserted.count
        self.pages = pages
    }

    /// The hunks and both runs, read back first if they are on disk.
    var contents: (hunks: [VectorElementsDelta.Hunk], removed: [VectorElement], inserted: [VectorElement]) {
        lock.lock(); defer { lock.unlock() }
        _ = loadLocked()
        return (heldHunks ?? [], removedElements ?? [], insertedElements ?? [])
    }
    var hunks: [VectorElementsDelta.Hunk] { contents.hunks }
    var removed: [VectorElement] { contents.removed }
    var inserted: [VectorElement] { contents.inserted }

    /// Whether the elements are in memory now.
    var isResident: Bool { lock.lock(); defer { lock.unlock() }; return removedElements != nil }
    /// Bytes this holds on disk, 0 while in memory.
    var diskBytes: Int { lock.lock(); defer { lock.unlock() }; return removedElements == nil ? (blob?.length ?? 0) : 0 }
    var spillableBytes: Int { diskBytes }

    /// **Only what comes back bit for bit goes to disk.** A saved project is lossy on purpose (a pressure is
    /// one byte, a coordinate a quarter pixel), so a stroke is not written through its own `Codable`: its
    /// samples, and its lattice's, go as full-precision numbers beside the rest of it. A stroke carrying a
    /// posed rest walk (runtime-only, not `Codable`) stays in memory, and so do fills, whose archives are
    /// the artist's few big objects and are not what a Clear of strokes is made of. Text is its own
    /// persisted form and goes whole.
    private static func spillsToDisk(_ element: VectorElement) -> Bool {
        switch element {
        case .stroke(let stroke): return stroke.restWalk == nil
        case .text: return true
        default: return false
        }
    }

    private struct ExactSamples: Codable {
        var channels: UInt8
        /// x, y, pressure, delta time, tilt altitude, tilt azimuth, per sample.
        var values: [Double]

        init(_ samples: StrokeSamples) {
            channels = samples.channels.rawValue
            values = []
            values.reserveCapacity(samples.count * 6)
            for sample in samples {
                values.append(contentsOf: [sample.x, sample.y, sample.pressure, sample.deltaTime,
                                           sample.tiltAltitude, sample.tiltAzimuth].map(Double.init))
            }
        }

        var samples: StrokeSamples {
            var result = StrokeSamples(channels: SampleChannelSet(rawValue: channels))
            result.reserveCapacity(values.count / 6)
            for base in stride(from: 0, to: values.count - 5, by: 6) {
                result.append(VectorSample(x: CGFloat(values[base]), y: CGFloat(values[base + 1]),
                                           pressure: CGFloat(values[base + 2]), deltaTime: CGFloat(values[base + 3]),
                                           tiltAltitude: CGFloat(values[base + 4]), tiltAzimuth: CGFloat(values[base + 5])))
            }
            return result
        }
    }

    private struct SpilledStroke: Codable {
        /// The stroke with its samples and lattice taken out, which ride beside it at full precision.
        var shell: VectorStroke
        var samples: ExactSamples
        var latticeSamples: ExactSamples?
        var latticeParameters: [Double]
        var latticePrecise: Bool
        var precise: Bool

        init(_ stroke: VectorStroke) {
            var shell = stroke
            shell.samples = StrokeSamples(channels: stroke.samples.channels)
            shell.lattice = nil
            self.shell = shell
            samples = ExactSamples(stroke.samples)
            latticeSamples = stroke.lattice.map { ExactSamples($0.samples) }
            latticeParameters = stroke.lattice?.parameters.map(Double.init) ?? []
            latticePrecise = stroke.lattice?.precise ?? false
            precise = stroke.precise
        }

        var stroke: VectorStroke {
            var stroke = shell
            stroke.samples = samples.samples
            stroke.precise = precise
            stroke.lattice = latticeSamples.map {
                DabLattice(samples: $0.samples, parameters: latticeParameters.map { CGFloat($0) }, precise: latticePrecise)
            }
            return stroke
        }
    }

    private enum Persisted: Codable {
        case stroke(SpilledStroke), text(VectorTextElement)
        var element: VectorElement {
            switch self {
            case .stroke(let value): return .stroke(value.stroke)
            case .text(let value): return .text(value)
            }
        }
    }

    /// The page payload: the hunks, and the strokes and text in order.
    private struct Page: Codable {
        var hunks: [VectorElementsDelta.Hunk]
        var items: [Persisted]
    }

    /// Writes the hunks, strokes and text out and lets their memory go. True when written (or when there
    /// is nothing to write); false when the write failed, and everything stays.
    func spill() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let removedElements, let insertedElements, let heldHunks, canSpill else { return true }
        var items: [Persisted] = [], stay: [Int: VectorElement] = [:]
        for (position, element) in (removedElements + insertedElements).enumerated() {
            switch element {
            case .stroke(let value) where Self.spillsToDisk(element): items.append(.stroke(SpilledStroke(value)))
            case .text(let value): items.append(.text(value))
            default: stay[position] = element
            }
        }
        if blob == nil {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            guard let data = try? encoder.encode(Page(hunks: heldHunks, items: items)),
                  let written = pages.write(data) else { return false }
            blob = written
        }
        stayed = stay
        self.heldHunks = nil
        self.removedElements = nil
        self.insertedElements = nil
        return true
    }

    /// Reads the elements back if they are on disk. False if the page could not be read.
    func load() -> Bool { lock.lock(); defer { lock.unlock() }; return loadLocked() }

    private func loadLocked() -> Bool {
        guard removedElements == nil, let blob else { return removedElements != nil }
        guard let data = pages.read(blob),
              let page = try? PropertyListDecoder().decode(Page.self, from: data) else { return false }
        var all: [VectorElement] = []
        all.reserveCapacity(removedCount + insertedCount)
        var next = page.items.makeIterator()
        for position in 0..<(removedCount + insertedCount) {
            if let element = stayed[position] { all.append(element) } else if let item = next.next() { all.append(item.element) }
        }
        guard all.count == removedCount + insertedCount else { return false }
        heldHunks = page.hunks
        removedElements = Array(all[0..<removedCount])
        insertedElements = Array(all[removedCount...])
        stayed = [:]
        return true
    }
}
