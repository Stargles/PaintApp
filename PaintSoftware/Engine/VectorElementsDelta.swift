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
    struct Hunk {
        let anchor: UUID?
        let removed: [VectorElement]
        let inserted: [VectorElement]
    }

    /// Which way a delta is applied.
    enum Direction {
        /// Back to the old list.
        case undo
        /// Forward to the new list.
        case redo
    }

    private(set) var hunks: [Hunk] = []
    /// Every removed element, hunk by hunk — what the old list had that the new one does not.
    let removed: [VectorElement]
    /// Every inserted element, hunk by hunk.
    let inserted: [VectorElement]
    private let removedIDs: Set<UUID>
    private let insertedIDs: Set<UUID>

    var isEmpty: Bool { hunks.isEmpty }

    /// What changed turning `old` into `new`.
    init(from old: [VectorElement], to new: [VectorElement]) {
        let hunks = Self.hunks(from: old, to: new)
        self.hunks = hunks
        removed = hunks.flatMap(\.removed)
        inserted = hunks.flatMap(\.inserted)
        removedIDs = Set(removed.lazy.map(\.id))
        insertedIDs = Set(inserted.lazy.map(\.id))
    }

    /// The list a press leaves: `list` with the elements the step did not leave there swapped for the
    /// ones it did. `list` is the list the step was recorded against, in the other state.
    func applied(_ direction: Direction, to list: [VectorElement]) -> [VectorElement] {
        let leaving = direction == .undo ? insertedIDs : removedIDs
        func arriving(_ hunk: Hunk) -> [VectorElement] { direction == .undo ? hunk.removed : hunk.inserted }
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

    private static func hunks(from old: [VectorElement], to new: [VectorElement]) -> [Hunk] {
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
            hunks.append(Hunk(anchor: anchor,
                              removed: Array(oldMiddle[(oldMiddle.startIndex + oldNext)..<(oldMiddle.startIndex + oldEnd)]),
                              inserted: Array(newMiddle[(newMiddle.startIndex + newNext)..<(newMiddle.startIndex + newEnd)])))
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
