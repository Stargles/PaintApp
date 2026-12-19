import CoreGraphics
import Foundation

// Stage 2 of the in-between engine (docs/INTERPOLATION_V2.md §4.1 steps 3–4): every line of key A
// against every line of key C, whole to whole and the shorter against stretches of the longer, scored
// on position, shape, bend, length and turn; colour is a hard rule (§12 R3).

extension Inbetween {

    /// "This stretch of A's line `a` becomes that stretch of C's line `c`." `u ∈ 0…1` along the stretch
    /// gives the position on each line (`c1 < c0` when it runs backwards; a closed pair's C range spans
    /// one full turn).
    struct LinePair: Equatable {
        var a: Int, c: Int
        var a0: CGFloat, a1: CGFloat
        var c0: CGFloat, c1: CGFloat
        var cost: CGFloat
        var pos: CGFloat = 0, shp: CGFloat = 0, len: CGFloat = 0

        func sA(_ u: CGFloat) -> CGFloat { a0 + (a1 - a0) * u }
        func sC(_ u: CGFloat) -> CGFloat { c0 + (c1 - c0) * u }
        func s(_ u: CGFloat, inA: Bool) -> CGFloat { inA ? sA(u) : sC(u) }

        /// Where a point at `s` along A's line falls on this stretch, if on it (2 % slack).
        func uOfA(_ s: CGFloat) -> CGFloat? {
            let u = (s - a0) / (a1 - a0)
            return (u >= -0.02 && u <= 1.02) ? min(max(u, 0), 1) : nil
        }

        /// Where a point at `s` along C's line falls on this stretch, if on it.
        func uOfC(_ s: CGFloat, closed: Bool) -> CGFloat? {
            var u = (s - c0) / (c1 - c0)
            if closed { u -= floor(u); return u }
            return (u >= -0.02 && u <= 1.02) ? min(max(u, 0), 1) : nil
        }
    }

    enum LineMatcher {

        /// Weight of the price for a stretch turning away from where the prior says it points.
        static let turnWeight: CGFloat = 0.3
        /// Weight of the price for leaving part of a line unmatched (per log of the share left out), a
        /// little above the price for stretching a whole line (0.35): an edge that only got shorter (a
        /// cube's edge turning in depth) is matched whole, so its corners stay joined (R8), while a line
        /// that lost much of itself still matches a stretch.
        static let cutWeight: CGFloat = 0.45
        /// Added to `cut` for each end cut off short of a corner, away from any junction.
        static let joinedEndPrice: CGFloat = 0.6

        /// Where the lines of one key meet each other: whether another line's ink lies within three
        /// footprint cells of a point along a line.
        struct Junctions {
            let lines: [InkLine], grid: Grid, owner: [Int], reach: CGFloat
            let ends: [(CGPoint, CGPoint)]

            init(_ lines: [InkLine]) {
                var all: [CGPoint] = [], owner: [Int] = []
                for (i, l) in lines.enumerated() { all += l.footprint.pts; owner += Array(repeating: i, count: l.footprint.pts.count) }
                self.lines = lines; self.owner = owner
                // Smoothing a centreline pulls its ends inwards. Read a pen stroke's
                // actual footprint there. A retraced line has several different ends.
                ends = lines.map { line in
                    guard line.members.count == 1,
                          let first = line.sOf.firstIndex(of: 0), let last = line.sOf.firstIndex(of: 1)
                    else { return (line.at(0), line.at(1)) }
                    return (line.footprint.pts[first], line.footprint.pts[last])
                }
                reach = 3 * (lines.first?.footprint.cell ?? 1)
                grid = Grid(all, cell: reach)
            }

            func meets(_ i: Int, at s: CGFloat) -> Bool {
                let p = s == 0 ? ends[i].0 : s == 1 ? ends[i].1 : lines[i].at(s)
                return grid.within(p, reach).contains { owner[$0] != i }
            }
        }

        /// Samples per stretch when comparing.
        static let samples = 16

        /// Mean distance between two sample runs after the best rotation and uniform scale about their
        /// centroids, as a fraction of their size (shape only: position and length are priced on their
        /// own, and an edge that only got shorter is the same shape), and that rotation.
        static func shapeFit(_ p: ArraySlice<CGPoint>, _ q: ArraySlice<CGPoint>) -> (error: CGFloat, angle: CGFloat) {
            let n = CGFloat(p.count)
            let cp = p.reduce(CGPoint.zero, +) * (1 / n), cq = q.reduce(CGPoint.zero, +) * (1 / n)
            var sxx: CGFloat = 0, sxy: CGFloat = 0, norm: CGFloat = 0
            for (a, b) in zip(p, q) {
                let x = a - cp, y = b - cq
                sxx += Inbetween.dot(x, y); sxy += Inbetween.cross(x, y); norm += Inbetween.dot(x, x)
            }
            let th = atan2(sxy, sxx)
            let k = norm > 1e-9 ? (sxx * sxx + sxy * sxy).squareRoot() / norm : 1
            var e: CGFloat = 0, size: CGFloat = 0
            for (a, b) in zip(p, q) {
                let x = Inbetween.rotated(a - cp, by: th) * k, y = b - cq
                e += Inbetween.dist(x, y); size += 2 * Inbetween.len(y)
            }
            return (e / max(size / 2, 1), th)
        }

        /// How far one stretch is from the other's *shape*, letting it bend once in the middle (an
        /// elbow, a knee) for a price: each half compared rigidly, plus a cost for how much the halves
        /// turn against each other. The owner's "cost for how much they warp".
        static func shapeCost(_ p: [CGPoint], _ q: [CGPoint]) -> CGFloat {
            let h = p.count / 2
            let (e1, t1) = shapeFit(p[0...h], q[0...h])
            let (e2, t2) = shapeFit(p[h...], q[h...])
            var d = abs(t1 - t2)
            if d > .pi { d = 2 * .pi - d }
            return (e1 + e2) / 2 + 0.08 * d
        }

        /// Where the prior motion takes the points of key A's lines (`map(i, p)` for a point `p` of line
        /// `i`), and a box holding everywhere it can take each line's centreline (`reach(i)`; nil when it
        /// cannot say). The box is what lets matching leave unscored a pair of lines too far apart for
        /// any of their stretches ever to be matched or traded.
        struct Prior {
            var map: (Int, CGPoint) -> CGPoint
            var reach: (Int) -> Box?

            /// A prior with no bound on where it takes a line.
            init(_ map: @escaping (Int, CGPoint) -> CGPoint, reach: @escaping (Int) -> Box? = { _ in nil }) {
                self.map = map
                self.reach = reach
            }
        }

        /// The candidate stretches of every pair of lines, scored only when asked for, and a lower bound
        /// on any of a pair's costs that needs no scoring. Matching visits candidates cheapest first; a
        /// pair whose bound lies past every line it could still take is never scored, so the work follows
        /// the lines near each other rather than every line against every line.
        struct Scorer {
            let la: [InkLine], lc: [InkLine], prior: Prior, diag: CGFloat
            private let meetsA: Junctions, meetsC: Junctions
            private let neighboursA: [Bool], neighboursC: [Bool]
            /// Each line's centreline box (A, C) and where the prior can take A's (nil: anywhere).
            private let boxA: [Box], boxC: [Box], reachA: [Box?]
            private var scored: [Int: [LinePair]] = [:]

            init(_ la: [InkLine], _ lc: [InkLine], prior: Prior, diag: CGFloat) {
                self.la = la; self.lc = lc; self.prior = prior; self.diag = diag
                meetsA = Junctions(la); meetsC = Junctions(lc)
                neighboursA = Self.similarNeighbours(la)
                neighboursC = Self.similarNeighbours(lc)
                // Grown past any rounding of the arithmetic that places a sample in them.
                func grown(_ b: Box) -> Box {
                    b.outset(1e-6 + 1e-9 * max(abs(b.minX), abs(b.maxX), abs(b.minY), abs(b.maxY)))
                }
                let unit = Box(minX: 0, minY: 0, maxX: 0, maxY: 0)
                boxA = la.map { grown(Box($0.curve) ?? unit) }
                boxC = lc.map { grown(Box($0.curve) ?? unit) }
                reachA = la.indices.map { prior.reach($0).map(grown) }
            }

            /// Nearby marks that look alike at the footprint's resolution. Their relative
            /// positions distinguish them better than the scale-free fit of tiny pen wobbles.
            /// Require both ends to be close in either direction, within the shorter line's
            /// length. A solitary mark still needs its shape to find a distant partner.
            private static func similarNeighbours(_ lines: [InkLine]) -> [Bool] {
                let straight = lines.indices.filter { i in
                    let line = lines[i]
                    guard !line.closed, let a = line.curve.first, let b = line.curve.last else { return false }
                    let steps = CGFloat(max(1, line.curve.count - 1))
                    return line.curve.indices.allSatisfy { k in
                        let chord = Inbetween.lerp(a, b, CGFloat(k) / steps)
                        return Inbetween.dist(line.curve[k], chord) <= line.footprint.cell
                    }
                }
                var result = Array(repeating: false, count: lines.count)
                guard straight.count > 1 else { return result }
                let ends = straight.flatMap { [lines[$0].at(0), lines[$0].at(1)] }
                let longest = straight.map { lines[$0].length }.max() ?? 0
                let grid = Grid(ends, cell: max(longest / 8, lines[0].footprint.cell))
                for (k, i) in straight.enumerated() {
                    let a = lines[i], p = ends[2 * k], q = ends[2 * k + 1]
                    for n in grid.within(p, a.length) {
                        let j = straight[n / 2]
                        guard i < j, a.colour == lines[j].colour else { continue }
                        let r = min(a.length, lines[j].length)
                        if Inbetween.dist(p, ends[n]) < r && Inbetween.dist(q, ends[n ^ 1]) < r {
                            result[i] = true; result[j] = true
                        }
                    }
                }
                return result
            }

            /// Whether two lines can be matched at all: one colour, lengths within 6×, both closed or both open.
            func admissible(_ i: Int, _ j: Int) -> Bool {
                let A = la[i], C = lc[j]
                guard A.colour == C.colour, A.closed == C.closed else { return false }
                let ratio = A.length / max(C.length, 1e-3)
                return !(ratio > 6 || ratio < 1 / 6)
            }

            /// No candidate of lines `i` and `j` has `pos` below `pos` or a cost below `cost` (infinite for
            /// a pair that has none). Each sample's distance is at least its two boxes' distance, so the
            /// mean is too; the cover term is least for the longest stretches; two lines of different
            /// lengths pay for it whole to whole (`len`) or, more dearly, for cutting the longer (`cut`).
            /// A hair under, for rounding.
            func bound(_ i: Int, _ j: Int) -> (pos: CGFloat, cost: CGFloat) {
                guard admissible(i, j) else { return (.infinity, .infinity) }
                let pos = reachA[i].map { $0.distance(to: boxC[j]) / diag } ?? 0
                let raw = boxA[i].distance(to: boxC[j]) / diag
                let cover = 0.15 / (1 + (la[i].length + lc[j].length) / (0.15 * diag))
                let len = 0.35 * abs(log(max(la[i].length, 1) / max(lc[j].length, 1)))
                let under: CGFloat = 1 - 1e-9
                return (pos * under - 1e-12, (2.5 * pos + 0.4 * raw + cover + len) * under - 1e-12)
            }

            /// Every candidate stretch pairing of A's line `i` with C's line `j`, in a fixed order.
            mutating func candidates(_ i: Int, _ j: Int) -> [LinePair] {
                let key = i * lc.count + j
                if let done = scored[key] { return done }
                let made = admissible(i, j) ? score(i, j) : []
                scored[key] = made
                return made
            }

            private func score(_ i: Int, _ j: Int) -> [LinePair] {
                let m = samples, A = la[i], C = lc[j], diag = diag, prior = prior.map
                var cands: [LinePair] = []
                func eval(_ a0: CGFloat, _ a1: CGFloat, _ c0: CGFloat, _ c1: CGFloat, cut: CGFloat = 0) {
                    let pa = (0..<m).map { A.at(a0 + (a1 - a0) * CGFloat($0) / CGFloat(m - 1)) }
                    let pc = (0..<m).map { C.at(c0 + (c1 - c0) * CGFloat($0) / CGFloat(m - 1)) }
                    let pp = pa.map { prior(i, $0) }
                    var posPrior: CGFloat = 0, raw: CGFloat = 0
                    for k in 0..<m { posPrior += Inbetween.dist(pp[k], pc[k]); raw += Inbetween.dist(pa[k], pc[k]) }
                    posPrior /= CGFloat(m) * diag
                    // Where the stretches sit with no prior at all: breaks the end-for-end tie a
                    // straight line has (it matches itself reversed exactly) towards "did not spin".
                    // Position itself is read only in the rigidly aligned frame (R8): a part that
                    // stayed put was aligned where it is, and the page's nearest ink is not a match.
                    raw /= CGFloat(m) * diag
                    let shp = neighboursA[i] && neighboursC[j] ? 0 : shapeCost(pa, pc)
                    let pos = posPrior
                    let lA = A.length * abs(a1 - a0), lC = C.length * abs(c1 - c0)
                    let len = abs(log(max(lA, 1) / max(lC, 1)))
                    // Prefer explaining more ink: long stretches are cheaper per unit of what they explain.
                    let cover = 1 / (1 + (lA + lC) / (0.15 * diag))
                    // How far the stretch turns from where the prior says it points: shape cannot see
                    // it (a straight edge matches any straight edge), and a short stretch near a corner
                    // barely moves, so a horizontal edge could become a vertical one for free.
                    let dp = pp[m - 1] - pp[0], dc = pc[m - 1] - pc[0]
                    let cosT = Inbetween.dot(dp, dc) / max(Inbetween.len(dp) * Inbetween.len(dc), 1e-9)
                    let turnCost = turnWeight * (1 - cosT) / 2
                    cands.append(LinePair(a: i, c: j, a0: a0, a1: a1, c0: c0, c1: c1,
                                          cost: 2.5 * pos + 0.4 * raw + 1.2 * shp + 0.35 * len + cutWeight * cut + 0.15 * cover + turnCost,
                                          pos: pos, shp: shp, len: len))
                }
                if A.closed {
                    for k in 0..<24 {
                        let sh = CGFloat(k) / 24
                        eval(0, 1, sh, sh + 1); eval(0, 1, sh + 1, sh)
                    }
                    return cands
                }
                // Whole to whole, and the shorter against stretches of the longer.
                eval(0, 1, 0, 1); eval(0, 1, 1, 0)
                // A stretch stops where its line ends or meets another line. Cutting a line short
                // of an end where it meets another (a corner), anywhere but at a junction, costs
                // more: an edge that only got shorter or longer in depth keeps its corners (R8),
                // while a sketch that overshoots a corner is cut there at the ordinary price. A line
                // cut to less than half of itself (turned partly out of view) is cut freely.
                func cut(_ f: CGFloat, _ o: CGFloat, _ k: Int, _ junctions: Junctions, _ other: InkLine) -> CGFloat {
                    guard f >= 0.5 else { return abs(log(f)) }
                    func dangling(_ s: CGFloat, end: CGFloat) -> Bool {
                        guard abs(s - end) > 0.02 else { return false }
                        // A stationary tip anchors a single stroke just like a corner.
                        // Otherwise a cut avoided at one end can take the opposite end instead.
                        let line = junctions.lines[k]
                        if line.members.count == 1, other.members.count == 1 {
                            let p = line.at(end)
                            let still = RigidInk.stillDistance(diag: diag, cell: line.footprint.cell)
                            if min(Inbetween.dist(p, other.at(0)), Inbetween.dist(p, other.at(1))) < still { return true }
                        }
                        return junctions.meets(k, at: end) && !junctions.meets(k, at: s)
                    }
                    return abs(log(f)) + (dangling(o, end: 0) ? joinedEndPrice : 0) + (dangling(o + f, end: 1) ? joinedEndPrice : 0)
                }
                if A.length > 1.1 * C.length {
                    let f = C.length / A.length
                    for k in 0...8 {
                        let o = (1 - f) * CGFloat(k) / 8, c = cut(f, o, i, meetsA, C)
                        eval(o, o + f, 0, 1, cut: c); eval(o, o + f, 1, 0, cut: c)
                    }
                } else if C.length > 1.1 * A.length {
                    let f = A.length / C.length
                    for k in 0...8 {
                        let o = (1 - f) * CGFloat(k) / 8, c = cut(f, o, j, meetsC, A)
                        eval(0, 1, o, o + f, cut: c); eval(0, 1, o + f, o, cut: c)
                    }
                }
                return cands
            }
        }

        /// The matched stretches: greedy cheapest-first with coverage bookkeeping (32 bins a line), so a
        /// line can be split among several partners and part of a line can have none.
        ///
        /// Candidates are visited in one fixed order, cheapest first (ties by line A, line C, then the
        /// stretch's place in `Scorer.candidates`). A pair of lines is scored only when that order
        /// reaches its bound and neither line is yet wholly taken (a wholly taken line refuses every
        /// later stretch), so the result is what scoring every pair first and sorting gives.
        static func match(_ la: [InkLine], _ lc: [InkLine], prior: Prior, diag: CGFloat) -> [LinePair] {
            var scorer = Scorer(la, lc, prior: prior, diag: diag)
            let B = 32
            var covA = la.map { _ in [Bool](repeating: false, count: B) }
            var covC = lc.map { _ in [Bool](repeating: false, count: B) }
            var takenA = [Int](repeating: 0, count: la.count), takenC = [Int](repeating: 0, count: lc.count)
            func bins(_ s0: CGFloat, _ s1: CGFloat, closed: Bool) -> [Int] {
                if closed && abs(s1 - s0) > 0.99 { return Array(0..<B) }
                let lo = min(s0, s1), hi = max(s0, s1)
                let first = Int(lo * CGFloat(B))
                return (first..<max(first + 1, Int(ceil(hi * CGFloat(B))))).map { min(max($0, 0), B - 1) }
            }
            func take(_ p: LinePair, _ ba: [Int], _ bc: [Int]) {
                for b in ba where !covA[p.a][b] { covA[p.a][b] = true; takenA[p.a] += 1 }
                for b in bc where !covC[p.c][b] { covC[p.c][b] = true; takenC[p.c] += 1 }
            }
            var out: [LinePair] = []
            // First pass: every pair that can hold a candidate it accepts, by its bound.
            var pending: [(bound: CGFloat, i: Int, j: Int)] = []
            for i in la.indices {
                for j in lc.indices {
                    let b = scorer.bound(i, j)
                    if b.pos < 0.6 { pending.append((b.cost, i, j)) }
                }
            }
            pending.sort { ($0.bound, $0.i, $0.j) < ($1.bound, $1.i, $1.j) }
            var queue = CandidateQueue(), next = 0
            while true {
                while next < pending.count, queue.cheapest.map({ pending[next].bound <= $0 }) ?? true {
                    let (_, i, j) = pending[next]
                    next += 1
                    if takenA[i] == B || takenC[j] == B { continue }
                    for (k, p) in scorer.candidates(i, j).enumerated() where p.shp < 0.3 && p.len < 0.8 && p.pos < 0.6 {
                        queue.push(p, order: k)
                    }
                }
                guard let p = queue.pop() else { break }
                let ba = bins(p.a0, p.a1, closed: la[p.a].closed), bc = bins(p.c0, p.c1, closed: lc[p.c].closed)
                let usedA = CGFloat(ba.filter { covA[p.a][$0] }.count) / CGFloat(ba.count)
                let usedC = CGFloat(bc.filter { covC[p.c][$0] }.count) / CGFloat(bc.count)
                if usedA > 0.2 || usedC > 0.2 { continue }
                take(p, ba, bc)
                out.append(p)
            }
            // Second pass: a line nothing explained takes its best free partner if it sits in a
            // believable place, however much it has to bend to get there (an S becoming a C is still
            // the same line).
            let freeA = la.indices.filter { takenA[$0] == 0 }, freeC = lc.indices.filter { takenC[$0] == 0 }
            var second: [(p: LinePair, k: Int)] = []
            for i in freeA {
                for j in freeC where scorer.bound(i, j).pos < 0.4 {
                    for (k, p) in scorer.candidates(i, j).enumerated() where p.pos < 0.4 && p.len < 0.7 && p.shp < 0.9 {
                        second.append((p, k))
                    }
                }
            }
            second.sort { ($0.p.cost, $0.p.a, $0.p.c, $0.k) < ($1.p.cost, $1.p.a, $1.p.c, $1.k) }
            for (p, _) in second {
                if takenA[p.a] > 0 || takenC[p.c] > 0 { continue }
                take(p, bins(p.a0, p.a1, closed: la[p.a].closed), bins(p.c0, p.c1, closed: lc[p.c].closed))
                out.append(p)
            }
            return exchanged(out, &scorer)
        }

        /// Candidates waiting to be visited, cheapest first; ties by line A, line C and `order`, the
        /// candidate's place among its pair's.
        struct CandidateQueue {
            private var items: [(p: LinePair, k: Int)] = []

            private static func before(_ x: (p: LinePair, k: Int), _ y: (p: LinePair, k: Int)) -> Bool {
                (x.p.cost, x.p.a, x.p.c, x.k) < (y.p.cost, y.p.a, y.p.c, y.k)
            }

            var cheapest: CGFloat? { items.first?.p.cost }

            mutating func push(_ p: LinePair, order k: Int) {
                items.append((p, k))
                var i = items.count - 1
                while i > 0 {
                    let parent = (i - 1) / 2
                    guard Self.before(items[i], items[parent]) else { break }
                    items.swapAt(i, parent); i = parent
                }
            }

            mutating func pop() -> LinePair? {
                guard !items.isEmpty else { return nil }
                items.swapAt(0, items.count - 1)
                let top = items.removeLast()
                var i = 0
                while true {
                    let l = 2 * i + 1, r = l + 1
                    var m = i
                    if l < items.count && Self.before(items[l], items[m]) { m = l }
                    if r < items.count && Self.before(items[r], items[m]) { m = r }
                    if m == i { break }
                    items.swapAt(i, m); i = m
                }
                return top.p
            }
        }

        /// What leaving a line unmatched is priced at when trading partners, per line: about the
        /// dearest match the second pass still takes.
        static let unmatchedPrice: CGFloat = 1

        /// Trades of partners, repeated until none pays, among lines that matched once or not at all.
        /// Cheapest-first can take a partner a hair cheaper than the right one and leave the line it
        /// belonged to a contorted match or none (a cube's edge reversed end for end). Two matches swap
        /// partners when the two trades cost less together; a match gives its partner to an unmatched
        /// line of its partner's key and takes an unmatched line of the other key itself when the two
        /// cost less than it plus the two lines left unmatched. A trade whose two pairs' bounds already
        /// cost more than it would save is passed over without scoring them.
        static func exchanged(_ pairs: [LinePair], _ scorer: inout Scorer) -> [LinePair] {
            let countA = scorer.la.count, countC = scorer.lc.count
            /// Each pair of lines' cheapest stretch the second pass would take, if any.
            var cheapest: [Int: LinePair?] = [:]
            func best(_ a: Int, _ c: Int) -> LinePair? {
                let key = a * countC + c
                if let done = cheapest[key] { return done }
                var found: LinePair?
                if scorer.bound(a, c).pos < 0.4 {
                    for p in scorer.candidates(a, c) where p.pos < 0.4 && p.len < 0.7 && p.shp < 0.9 {
                        if found == nil || p.cost < found!.cost { found = p }
                    }
                }
                cheapest[key] = found
                return found
            }
            var out = pairs
            // The matches each match could ever swap partners with (later ones only): those whose two
            // swapped pairs' bounds cost less than the two matches. Only a changed match changes them.
            func maySwap(_ i: Int, _ j: Int) -> Bool {
                let p = out[i], q = out[j]
                guard p.a != q.a, p.c != q.c else { return false }
                return p.cost + q.cost - scorer.bound(p.a, q.c).cost - scorer.bound(q.a, p.c).cost > 1e-6
            }
            var swaps = out.indices.map { i in ((i + 1)..<out.count).filter { maySwap(i, $0) } }
            func changed(_ k: Int) {
                if k == swaps.count { swaps.append([]) } else { swaps[k] = ((k + 1)..<out.count).filter { maySwap(k, $0) } }
                for i in 0..<k {
                    let at = swaps[i].firstIndex { $0 >= k } ?? swaps[i].count, has = at < swaps[i].count && swaps[i][at] == k
                    switch (has, maySwap(i, k)) {
                    case (false, true): swaps[i].insert(k, at: at)
                    case (true, false): swaps[i].remove(at: at)
                    default: break
                    }
                }
            }
            for _ in 0..<(countA + countC) {
                let timesA = Dictionary(grouping: out, by: \.a).mapValues(\.count)
                let timesC = Dictionary(grouping: out, by: \.c).mapValues(\.count)
                let freeA = (0..<countA).filter { timesA[$0] == nil }, freeC = (0..<countC).filter { timesC[$0] == nil }
                var trade: (i: Int, j: Int?, x: LinePair, y: LinePair, gain: CGFloat)?
                func offer(_ i: Int, _ j: Int?, _ x: (a: Int, c: Int), _ y: (a: Int, c: Int), _ before: CGFloat) {
                    let most = before - scorer.bound(x.a, x.c).cost - scorer.bound(y.a, y.c).cost
                    guard most > 1e-6 && most > trade?.gain ?? 0 else { return }
                    guard let x = best(x.a, x.c), let y = best(y.a, y.c) else { return }
                    let gain = before - x.cost - y.cost
                    if gain > 1e-6 && gain > trade?.gain ?? 0 { trade = (i, j, x, y, gain) }
                }
                for i in out.indices where timesA[out[i].a] == 1 && timesC[out[i].c] == 1 {
                    let p = out[i]
                    for j in swaps[i] where timesA[out[j].a] == 1 && timesC[out[j].c] == 1 {
                        let q = out[j]
                        offer(i, j, (p.a, q.c), (q.a, p.c), p.cost + q.cost)
                    }
                    // Giving the partner away: only free lines whose bounds leave room for a gain, with the
                    // other side's least bound (the gain falls as either bound grows).
                    let before = p.cost + 2 * unmatchedPrice
                    let toC = freeC.map { scorer.bound(p.a, $0).cost }, toA = freeA.map { scorer.bound($0, p.c).cost }
                    guard let leastC = toC.min(), let leastA = toA.min() else { continue }
                    let keepA = freeA.indices.filter { before - leastC - toA[$0] > 1e-6 }
                    let keepC = freeC.indices.filter { before - toC[$0] - leastA > 1e-6 }
                    for a in keepA { for c in keepC {
                        offer(i, nil, (p.a, freeC[c]), (freeA[a], p.c), before)
                    } }
                }
                guard let t = trade else { break }
                out[t.i] = t.x
                if let j = t.j { out[j] = t.y } else { out.append(t.y) }
                changed(t.i)
                changed(t.j ?? out.count - 1)
            }
            return out
        }

        /// The colour prior's hints (§12 R3): for each colour drawn in both keys — when the drawing has
        /// more than one colour — its ink centre in A and its ink centre in C.
        static func colourHints(_ la: [InkLine], _ lc: [InkLine]) -> [(a: CGPoint, c: CGPoint)] {
            let colours = Set(la.map(\.colour) + lc.map(\.colour))
            guard colours.count > 1 else { return [] }
            let shared = Set(la.map(\.colour)).intersection(lc.map(\.colour)).sorted()
            return shared.map { col in
                (Inbetween.centroid(la.filter { $0.colour == col }.flatMap(\.curve)),
                 Inbetween.centroid(lc.filter { $0.colour == col }.flatMap(\.curve)))
            }
        }
    }
}
