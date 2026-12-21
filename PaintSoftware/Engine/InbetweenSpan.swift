import CoreGraphics
import Foundation

/// **One span of an in-between, from key A to key C, as the app holds it** — the bridge between the
/// document's display lists and `Inbetween.Engine` (docs/INTERPOLATION_V2.md §4.4, TODO 40 step 3).
///
/// Built once, off the main thread, by Generate (`InbetweenCache`); evaluated on every scrub tick by
/// `ink(at:)`, which is the engine's `frame(at:)` and nothing else: no matching, factorising or
/// embedding. A cache, never document truth (§4.3): it is keyed by the two keys' content versions and
/// thrown away when either moves, so nothing in the document refers to it.
///
/// **Thread-safe.** The engine's rigid-ink solve owns one sparse factorisation that must not be used by
/// two threads at once, so `ink(at:)` holds a lock around it. Only workers evaluate (the scrub's host,
/// the bake, Commit's job): the main thread never calls `ink(at:)`, so it never waits on the lock
/// (SCHEDULER.md rule 1).
nonisolated final class InbetweenSpan: @unchecked Sendable {

    /// The two keys' display lists, as the span was built from them.
    let keyA: [VectorElement]
    let keyC: [VectorElement]
    /// Nil when either key has no stroke: everything fades (A out, C in) where it was drawn.
    private let engine: Inbetween.Engine?
    /// Engine stroke → index into `keyA` / `keyC`.
    private let strokeElementsA: [Int], strokeElementsC: [Int]
    /// Anything but a stroke drawn identically in both keys (the same value, whatever its id — a fill
    /// redrawn in place is a new element): shown from A at full strength on every frame, C's copy never
    /// (R7's rule, for what the engine does not carry).
    private let stillA: Set<Int>, stillC: Set<Int>
    private let handover: Inbetween.Handover
    private let continuous: [ContinuousLine]
    /// **The order the in-between draws `ink(at:)` in**: indices into it (key A's elements, then key
    /// C's), each key's own order kept. A stroke or fill that is one object in both keys (held or still
    /// ink, a line drawn as one stroke matched only to its partner) is one place in this order, its A
    /// and C entries side by side, so it keeps its place against both keys' erasers and colour on every
    /// frame: under an eraser drawn after it in both keys, above colour drawn before it in both. What
    /// lies between two such places is key A's ink and then key C's. Where the keys order two objects
    /// differently, the most objects that agree keep one place and the rest are drawn where each key
    /// has them. Worked out once, by Generate.
    let drawOrder: [Int]
    private let lock = NSLock()

    /// Cache only positions for the last correction on this immutable pair of drawings. A new
    /// span after a redraw necessarily starts empty. Never hold the solve lock during a search.
    private typealias Matches = DrawingCorrection.Frame.Matches
    private var lastCorrection: (id: UUID, segment: Int, matches: Matches)?

    func matches(for id: UUID, segment: Int,
                 resolve: () -> DrawingCorrection.Frame.Matches) -> DrawingCorrection.Frame.Matches {
        let last = lock.withLock { lastCorrection }
        if let last, last.id == id, last.segment == segment { return last.matches }
        let found = resolve()
        lock.withLock { lastCorrection = (id, segment, found) }
        return found
    }

    /// **What the span holds, for the memory manager** (SCHEDULER.md rule 5). INFERRED, not measured:
    /// per stroke point the engine keeps the point, its carry (pair, u, d, ext) and its line's footprint
    /// share, ~96 bytes; plus a fixed allowance for lines, the matched samples and the factorisation.
    let bytes: Int

    /// Allow for at most one whole-line correspondence per stroke of the smaller drawing.
    static func estimatedBytes(_ a: [VectorElement], _ c: [VectorElement]) -> Int {
        let points = (a + c).reduce(0) { $0 + ($1.stroke?.samples.count ?? 0) }
        return 64 * 1024 + 96 * points + MemoryLayout<ContinuousLine>.stride * min(a.count, c.count)
    }

    /// The memory manager's grant for `bytes`, held as long as the span is (released with it).
    var grant: MemoryBudget.Grant?

    /// The colour key an eraser rides under: no paint colour has it (`Inbetween.colourKey` is ≥ 0), so
    /// erasers never join drawn lines and pair only with erasers (§12 R3's rule, applied to the composite).
    static let eraserColour = -1

    convenience init(keyA: [VectorElement], keyC: [VectorElement], guides: [Inbetween.Guide] = [],
                     handover: Inbetween.Handover = Inbetween.Handover()) {
        self.init(keyA: keyA, keyC: keyC, guides: guides, handover: handover, checkpoint: {})
    }

    /// `guides` are the span's (`InterpolationGuide`, §12 R4): each moves the object it attaches to along
    /// its path, at its pen's timing, after the solve.
    init(keyA: [VectorElement], keyC: [VectorElement], guides: [Inbetween.Guide] = [],
         handover: Inbetween.Handover = Inbetween.Handover(),
         checkpoint: () throws -> Void) rethrows {
        self.keyA = keyA
        self.keyC = keyC
        self.handover = handover
        let (strokesA, indexA) = Self.strokes(of: keyA)
        let (strokesC, indexC) = Self.strokes(of: keyC)
        strokeElementsA = indexA
        strokeElementsC = indexC
        if strokesA.isEmpty || strokesC.isEmpty {
            engine = nil
        } else {
            engine = try Inbetween.Engine(keyA: strokesA, keyC: strokesC, guides: guides, handover: handover,
                                          checkpoint: checkpoint)
        }
        continuous = engine.map { ContinuousLine.matches($0, keyA, keyC, indexA, indexC) } ?? []
        var stillA = Set<Int>(), stillC = Set<Int>()
        var same = engine?.counterparts().map { (a: indexA[$0.a], c: indexC[$0.c]) } ?? []
        var otherC = keyC.indices.filter { keyC[$0].stroke == nil }
        for (index, element) in keyA.enumerated() where element.stroke == nil {
            if let at = otherC.firstIndex(where: { element.withID(keyC[$0].id) == keyC[$0] }) {
                let j = otherC.remove(at: at)
                stillA.insert(index); stillC.insert(j)
                same.append((index, j))
            }
        }
        self.stillA = stillA
        self.stillC = stillC
        drawOrder = Self.drawOrder(countA: keyA.count, countC: keyC.count, same: same)
        bytes = Self.estimatedBytes(keyA, keyC)
    }

    /// Both keys' elements as one order (`drawOrder`): the longest run of `same` pairs in the same order
    /// in both keys (patience sorting, O(n log n)) each takes one place; between two places, key A's
    /// elements, then key C's.
    static func drawOrder(countA: Int, countC: Int, same: [(a: Int, c: Int)]) -> [Int] {
        let sorted = same.sorted { $0.a < $1.a }
        var tails: [Int] = [], previous = [Int](repeating: -1, count: sorted.count)
        for (k, pair) in sorted.enumerated() {
            var low = 0, high = tails.count
            while low < high {
                let mid = (low + high) / 2
                if sorted[tails[mid]].c < pair.c { low = mid + 1 } else { high = mid }
            }
            previous[k] = low > 0 ? tails[low - 1] : -1
            if low == tails.count { tails.append(k) } else { tails[low] = k }
        }
        var places: [(a: Int, c: Int)] = []
        var k = tails.last ?? -1
        while k >= 0 { places.append(sorted[k]); k = previous[k] }
        var order: [Int] = []
        order.reserveCapacity(countA + countC)
        var a = 0, c = 0
        for place in places.reversed() + [(a: countA, c: countC)] {
            order += a..<place.a
            order += (c..<place.c).map { countA + $0 }
            if place.a < countA { order += [place.a, countA + place.c] }
            a = place.a + 1; c = place.c + 1
        }
        return order
    }

    /// The engine's reading of a display list: every stroke's centre line and its colour (§12 R3).
    static func strokes(of elements: [VectorElement]) -> (strokes: [Inbetween.Stroke], elements: [Int]) {
        var strokes: [Inbetween.Stroke] = [], indices: [Int] = []
        for (index, element) in elements.enumerated() {
            guard case .stroke(let stroke) = element, !stroke.samples.isEmpty else { continue }
            let colour = stroke.composite == .erase ? eraserColour
                : Inbetween.colourKey(red: stroke.color.red, green: stroke.color.green, blue: stroke.color.blue)
            strokes.append(Inbetween.Stroke(points: stroke.samples.positions, colour: colour))
            indices.append(index)
        }
        return (strokes, indices)
    }

    /// **How ink in neither key rides from `tau` to `t`** (`Inbetween.ForeignCarrier`): an edit drawn at
    /// the in-between, or a Reproject's own drawing. Nil when the span has nothing matched (a key with no
    /// stroke, or no line paired): such ink stays where it was drawn.
    func foreignCarrier(from tau: CGFloat, to t: CGFloat) -> Inbetween.ForeignCarrier? {
        guard let engine else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return engine.foreignCarrier(from: min(max(tau, 0), 1), to: min(max(t, 0), 1))
    }

    /// **The span at `t ∈ 0…1`**: key A's elements, then key C's, each placed and with its strength —
    /// one opacity per sample for a stroke (the wipe, R1; unmatched ink's fade, R2), one for anything
    /// else; drawn in `drawOrder`. At 0 it is key A exactly and at 1 key C exactly, bit for bit: the
    /// endpoints are the keys' own elements, not a solve that lands near them.
    ///
    /// What the engine does not carry (fills, images, text; step 5 makes them ride) stays where it was
    /// drawn: still if drawn identically in both keys, else A's cross-fades into C's over the wipe's
    /// window, the two strengths adding to one so a fill never blinks out mid-span.
    func ink(at t: CGFloat) -> [InterpolationEvaluator.ShownInk] {
        if t <= 0 { return keyA.map { .init(element: $0, opacity: [1]) } + keyC.map { .init(element: $0, opacity: [0]) } }
        if t >= 1 { return keyA.map { .init(element: $0, opacity: [0]) } + keyC.map { .init(element: $0, opacity: [1]) } }
        return placedInk(at: t)
    }

    /// A correction also follows a matched stroke through the wipe, even on its unseen side.
    /// A separate line that only fades in later must stay untouched. At the endpoints the normal
    /// display list skips the solve, so place only the hidden partners back under the artist's pen.
    func prepareBend(_ ink: inout [InterpolationEvaluator.ShownInk], at t: CGFloat) -> Set<Int> {
        var partners = stillA.union(stillC.map { keyA.count + $0 })
        func include(_ rides: [Inbetween.Ride], _ indices: [Int], start: Int) {
            for (i, ride) in rides.enumerated() {
                switch ride {
                case .held: break
                case .carried(let points): guard points.contains(where: { !$0.loose }) else { continue }
                case .mapped(_, let phase, _): guard phase.contains(where: { $0 >= 0 }) else { continue }
                case .free: continue
                }
                partners.insert(start + indices[i])
            }
        }
        if let engine {
            include(engine.rideA, strokeElementsA, start: 0)
            include(engine.rideC, strokeElementsC, start: keyA.count)
        }
        var excluded = Set<Int>()
        var placed: [InterpolationEvaluator.ShownInk]?
        for i in ink.indices where !ink[i].opacity.contains(where: { $0 > 0 }) {
            guard partners.contains(i) else { excluded.insert(i); continue }
            if t == 0 || t == 1 {
                if placed == nil { placed = placedInk(at: t) }
                if let placed { ink[i].element = placed[i].element }
            }
        }
        return excluded
    }

    /// A whole open stroke matched to one stroke of the same pen can hand over in
    /// a single pass. A line assembled from several strokes, a partial match, a
    /// textured brush or a change of pen still needs the individual ink runs.
    private struct ContinuousLine {
        let a: Int, c: Int, reversed: Bool

        static func matches(_ engine: Inbetween.Engine, _ a: [VectorElement], _ c: [VectorElement],
                            _ indexA: [Int], _ indexC: [Int]) -> [Self] {
            func direction(_ ride: Inbetween.Ride, _ p: Inbetween.LinePair) -> Bool? {
                guard case .carried(let points) = ride, let start = points.first, let end = points.last,
                      points.allSatisfy({ point in
                          let pair = engine.pairs[point.pair]
                          return !point.loose && pair.a == p.a && pair.c == p.c
                      }) else { return nil }
                // Both sides use A's coordinate on their common stretches, even
                // when C's pen ran backwards. Loops have no unambiguous start.
                let from = engine.pairs[start.pair].sA(start.u)
                let to = engine.pairs[end.pair].sA(end.u)
                return abs(to - from) > 0.5 ? from < to : nil
            }

            var result = [Self]()
            for (i, ride) in engine.rideA.enumerated() {
                guard case .carried(let points) = ride, let first = points.first else { continue }
                let pair = engine.pairs[first.pair]
                let left = engine.linesA[pair.a], right = engine.linesC[pair.c]
                guard left.members.count == 1, right.members.count == 1, !left.closed, !right.closed,
                      let j = right.members.first, let x = a[indexA[i]].stroke, let y = c[indexC[j]].stroke,
                      x.brushRef == y.brushRef, x.color == y.color, x.size == y.size, x.opacity == y.opacity,
                      x.composite == .paint, y.composite == .paint, x.placement == nil, y.placement == nil,
                      x.lattice == nil, y.lattice == nil, x.restWalk == nil, y.restWalk == nil,
                      case .round = x.brush.tip, x.brush.texture == nil,
                      VectorEraser.supportsSplitting(strokeBrush: x.brush),
                      !x.brush.modulations.drives(.scatterAcross), !x.brush.modulations.drives(.scatterAlong),
                      let forward = direction(ride, pair), let other = direction(engine.rideC[j], pair) else { continue }
                result.append(Self(a: indexA[i], c: indexC[j], reversed: forward != other))
            }
            return result
        }
    }

    private func placedInk(at t: CGFloat) -> [InterpolationEvaluator.ShownInk] {
        let towardC = Inbetween.smooth((t - handover.wipe.lowerBound) / max(handover.wipe.upperBound - handover.wipe.lowerBound, 1e-6))
        var shownA = keyA.enumerated().map { index, element in
            InterpolationEvaluator.ShownInk(element: element, opacity: [stillA.contains(index) ? 1 : 1 - towardC])
        }
        var shownC = keyC.enumerated().map { index, element in
            InterpolationEvaluator.ShownInk(element: element, opacity: [stillC.contains(index) ? 0 : towardC])
        }
        if let engine {
            lock.lock()
            let frame = engine.frame(at: t)
            lock.unlock()
            for placed in frame {
                let index = placed.fromA ? strokeElementsA[placed.index] : strokeElementsC[placed.index]
                let source = placed.fromA ? keyA[index] : keyC[index]
                guard case .stroke(var stroke) = source else { continue }
                let element: VectorElement
                if placed.points == stroke.samples.positions {
                    // Not moved (held ink, R7): the key's own element, untouched.
                    element = source
                } else {
                    // A piece of a split stroke draws its parent's walk (`DabLattice`); the engine places
                    // only the piece's own samples, so the piece draws those.
                    stroke.lattice = nil
                    element = .stroke(VectorGeometryMap.stroke(stroke) { _ in placed.points })
                }
                let shown = InterpolationEvaluator.ShownInk(element: element, opacity: placed.opacity)
                if placed.fromA { shownA[index] = shown } else { shownC[index] = shown }
            }
        }
        // Keep both source entries intact so drawing corrections can still
        // follow both traces. The display list combines them after the correction.
        if towardC > 0, towardC < 1 {
            for line in continuous {
                let i = line.a, j = line.c
                if towardC <= 0.5 {
                    shownA[i].opacity = [1]
                    shownA[i].handover = .init(partner: keyA.count + j, reversed: line.reversed, weight: towardC)
                    shownC[j].opacity = [0]
                } else {
                    shownC[j].opacity = [1]
                    shownC[j].handover = .init(partner: i, reversed: line.reversed, weight: 1 - towardC)
                    shownA[i].opacity = [0]
                }
            }
        }
        return shownA + shownC
    }
}

/// **The in-between spans the document's recipes need, built off the main thread** — Generate as one
/// cancellable job per span on the scheduler (SCHEDULER.md rules 4 and 5; INTERPOLATION_V2 §4.4).
///
/// Keyed by the span's two keys **and their content versions** (`Key`): a key edit is a different key,
/// so the stale span is never shown, and a request for it supersedes the job still building the old
/// one (latest wins, by `Slot`: the same two cels). Main-thread only (the app's default isolation); the spans it hands out are safe on
/// any thread. A span's memory is admitted whole before it is built (`MemoryBudget.admit`) and held
/// with it; an R2 build the budget refuses is dropped holding nothing and asked for again by the next
/// Generate or key edit.
final class InbetweenCache {

    /// Which two keys: the cels each reads. A job for a slot supersedes the one before it.
    struct Slot: Hashable {
        let a: [CelRef]
        let c: [CelRef]
    }

    /// One referenced cel's content: its vector canvas and that canvas's version.
    struct Version: Hashable {
        let owner: UUID?
        let version: Int
    }

    /// Which two keys at which content, guided how: a slot, every referenced cel's version, and the
    /// span's guides (§12 R4) — a guide drawn or cleared is a different span, built afresh.
    struct Key: Hashable {
        let slot: Slot
        let versions: [Version]
        var guides: [Inbetween.Guide] = []
    }

    private enum State {
        case building(Key)
        case ready(Key, InbetweenSpan)
        case refused(Key)
    }

    private var states: [Slot: State] = [:]
    /// Most recently used last; ready spans past `capacity` are let go (their grants with them).
    private var recency: [Slot] = []
    /// How many ready spans are kept: the in-betweens on screen and around the playhead, not a scene.
    static let capacity = 24

    /// The lane every build and Commit runs on, one at a time in the order asked (`Job.group`): spans
    /// are never built two at once, and a Commit runs after the builds asked before it.
    static let group: AnyHashable = "inbetween"

    private let scheduler: Scheduler
    private let budget: MemoryBudget
    /// Called on the main thread when a span lands — the canvas re-resolves its derivations.
    var onLanded: () -> Void = {}

    /// Generates started (a build submitted), landed, and dropped as stale — what a test reads.
    private(set) var built = 0
    private(set) var landed = 0

    init(scheduler: Scheduler = .shared, budget: MemoryBudget = .shared) {
        self.scheduler = scheduler
        self.budget = budget
    }

    /// Whether any span is being built — what the bar's "working" state shows.
    var isBuilding: Bool { states.values.contains { if case .building = $0 { return true } else { return false } } }

    /// The ready span for `key`, or nil — and when it is not ready, a build is asked for (once per key:
    /// a building or refused key is not resubmitted unless `force`). `jobClass` is the build's class:
    /// an answer when the artist just pressed Generate, R2 when a render found a span missing.
    func span(for key: Key, keyA: @autoclosure () -> [VectorElement], keyC: @autoclosure () -> [VectorElement],
              jobClass: JobClass = .soon, force: Bool = false) -> InbetweenSpan? {
        touch(key.slot)
        switch states[key.slot] {
        case .ready(let k, let span) where k == key: return span
        case .building(let k) where k == key: return nil
        case .refused(let k) where k == key && !force: return nil
        default: break
        }
        submit(key, keyA: keyA(), keyC: keyC(), jobClass: jobClass)
        return nil
    }

    private func submit(_ key: Key, keyA: [VectorElement], keyC: [VectorElement], jobClass: JobClass) {
        states[key.slot] = .building(key)
        built += 1
        let budget = self.budget
        // Latest wins by slot: a build for the same two cels at older content is cancelled here (it stops
        // at its next stage, and its landing is dropped).
        scheduler.submit(Job(key: JobKey("inbetween", key.slot), jobClass: jobClass, name: "generate in-between",
                             visible: true, group: Self.group, work: { context -> InbetweenSpan? in
            try context.checkpoint()
            // The whole peak, asked for once before the build holds anything (rule 5).
            let estimate = InbetweenSpan.estimatedBytes(keyA, keyC)
            guard let grant = budget.admit(estimate, as: jobClass) else { return nil }
            let span = try InbetweenSpan(keyA: keyA, keyC: keyC, guides: key.guides, checkpoint: context.checkpoint)
            span.grant = grant
            return span
        }, land: { [weak self] span in
            MainActor.assumeIsolated { self?.land(key, span) }
        }))
    }

    private func land(_ key: Key, _ span: InbetweenSpan?) {
        guard case .building(let k) = states[key.slot], k == key else { return }
        states[key.slot] = span.map { .ready(key, $0) } ?? .refused(key)
        landed += 1
        trim()
        onLanded()
    }

    private func touch(_ slot: Slot) {
        if let index = recency.lastIndex(of: slot) { recency.remove(at: index) }
        recency.append(slot)
    }

    private func trim() {
        var ready = recency.filter { if case .ready = states[$0] { return true } else { return false } }
        while ready.count > Self.capacity {
            let slot = ready.removeFirst()
            states[slot] = nil
            recency.removeAll { $0 == slot }
        }
    }
}
