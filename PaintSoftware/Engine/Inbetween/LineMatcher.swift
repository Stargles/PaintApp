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

            init(_ lines: [InkLine]) {
                var all: [CGPoint] = [], owner: [Int] = []
                for (i, l) in lines.enumerated() { all += l.footprint.pts; owner += Array(repeating: i, count: l.footprint.pts.count) }
                self.lines = lines; self.owner = owner
                reach = 3 * (lines.first?.footprint.cell ?? 1)
                grid = Grid(all, cell: reach)
            }

            func meets(_ i: Int, at s: CGFloat) -> Bool {
                grid.within(lines[i].at(s), reach).contains { owner[$0] != i }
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
        ///
        /// `slack` is how far the prior may leave a line from its true partner, in the line's own size
        /// (`Scorer.believable`). A piece laid on rigidly carries none of its bends (an elbow moves the
        /// hand off by about its own length); a sheet fitted to the matches carries them, so what is
        /// still far from its partner after it moved against its own neighbours.
        struct Prior {
            var map: (Int, CGPoint) -> CGPoint
            var reach: (Int) -> Box?
            var slack: CGFloat

            /// A prior with no bound on where it takes a line.
            init(_ map: @escaping (Int, CGPoint) -> CGPoint, reach: @escaping (Int) -> Box? = { _ in nil }, slack: CGFloat) {
                self.map = map
                self.reach = reach
                self.slack = slack
            }

            /// The slack of a piece's rigid landing (round 1): the bench arm's hand, bent 80° at the elbow,
            /// lies 1.3–1.4 of its length off; the owner's wrong pairs (Dec 9), a hair strand or a dot
            /// taken across the head, 2–190.
            static let rigidSlack: CGFloat = 1.75
            /// The slack of a fitted sheet (round 2): every bench scene's matches lie within 0.2 of their
            /// length of it.
            static let fittedSlack: CGFloat = 0.75
        }

        /// The candidate stretches of every pair of lines, scored only when asked for, and a lower bound
        /// on any of a pair's costs that needs no scoring. Matching visits candidates cheapest first; a
        /// pair whose bound lies past every line it could still take is never scored, so the work follows
        /// the lines near each other rather than every line against every line.
        struct Scorer {
            let la: [InkLine], lc: [InkLine], prior: Prior, diag: CGFloat, cell: CGFloat
            private let meetsA: Junctions, meetsC: Junctions
            /// Each line's centreline box (A, C) and where the prior can take A's (nil: anywhere).
            private let boxA: [Box], boxC: [Box], reachA: [Box?]
            private var scored: [Int: [LinePair]] = [:]

            init(_ la: [InkLine], _ lc: [InkLine], prior: Prior, diag: CGFloat, cell: CGFloat) {
                self.la = la; self.lc = lc; self.prior = prior; self.diag = diag; self.cell = cell
                meetsA = Junctions(la); meetsC = Junctions(lc)
                // Grown past any rounding of the arithmetic that places a sample in them.
                func grown(_ b: Box) -> Box {
                    b.outset(1e-6 + 1e-9 * max(abs(b.minX), abs(b.maxX), abs(b.minY), abs(b.maxY)))
                }
                let unit = Box(minX: 0, minY: 0, maxX: 0, maxY: 0)
                boxA = la.map { grown(Box($0.curve) ?? unit) }
                boxC = lc.map { grown(Box($0.curve) ?? unit) }
                reachA = la.indices.map { prior.reach($0).map(grown) }
            }

            /// Whether two lines can be matched at all: one colour, lengths within 6×, both closed or both open.
            func admissible(_ i: Int, _ j: Int) -> Bool {
                let A = la[i], C = lc[j]
                guard A.colour == C.colour, A.closed == C.closed else { return false }
                let ratio = A.length / max(C.length, 1e-3)
                return !(ratio > 6 || ratio < 1 / 6)
            }

            /// The size a stretch's position is judged against: its length, but never below the few
            /// footprint cells under which a line has no shape of its own to be told apart by (a dot).
            func scale(_ length: CGFloat) -> CGFloat { max(length, 4 * cell) }

            /// Whether a stretch sits where its partner could believably be: after the prior, no farther
            /// from it on average than the prior's slack times the stretch's size. Judged on the line, not
            /// the page: on a drawing of many lines, a look-alike a head away is near on the page's scale.
            func believable(_ p: LinePair) -> Bool {
                let lA = la[p.a].length * abs(p.a1 - p.a0), lC = lc[p.c].length * abs(p.c1 - p.c0)
                return p.pos * diag < prior.slack * scale((lA + lC) / 2)
            }

            /// Whether any stretch of lines `i` and `j` can be believable: their bound against the
            /// largest size a stretch of theirs can have.
            func mayBelieve(_ i: Int, _ j: Int) -> Bool {
                bound(i, j).pos * diag < prior.slack * scale(max(la[i].length, lc[j].length))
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

            /// The same within the stretch `ra` of A's line and `rc` of C's (an open line's ink no match
            /// explained yet; a closed line only whole).
            func candidates(_ i: Int, _ ra: ClosedRange<CGFloat>, _ j: Int, _ rc: ClosedRange<CGFloat>) -> [LinePair] {
                guard la[i].colour == lc[j].colour, la[i].closed == lc[j].closed else { return [] }
                let ratio = la[i].length * (ra.upperBound - ra.lowerBound) / max(lc[j].length * (rc.upperBound - rc.lowerBound), 1e-3)
                return ratio > 6 || ratio < 1 / 6 ? [] : score(i, j, ra, rc)
            }

            private func score(_ i: Int, _ j: Int, _ ra: ClosedRange<CGFloat> = 0...1, _ rc: ClosedRange<CGFloat> = 0...1) -> [LinePair] {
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
                    let shp = shapeCost(pa, pc)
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
                // Whole to whole, and the shorter against stretches of the longer (whole: the stretches
                // `ra` and `rc` given).
                let (a0, a1, c0, c1) = (ra.lowerBound, ra.upperBound, rc.lowerBound, rc.upperBound)
                eval(a0, a1, c0, c1); eval(a0, a1, c1, c0)
                // A stretch stops where its line ends or meets another line. Cutting a line short
                // of an end where it meets another (a corner), anywhere but at a junction, costs
                // more: an edge that only got shorter or longer in depth keeps its corners (R8),
                // while a sketch that overshoots a corner is cut there at the ordinary price. A line
                // cut to less than half of itself (turned partly out of view) is cut freely.
                func cut(_ f: CGFloat, _ o: CGFloat, _ w: CGFloat, _ r: ClosedRange<CGFloat>, _ k: Int, _ junctions: Junctions) -> CGFloat {
                    guard f >= 0.5 else { return abs(log(f)) }
                    func dangling(_ s: CGFloat, end: CGFloat) -> Bool {
                        abs(s - end) > 0.02 && junctions.meets(k, at: end) && !junctions.meets(k, at: s)
                    }
                    return abs(log(f)) + (dangling(o, end: r.lowerBound) ? joinedEndPrice : 0)
                        + (dangling(o + f * w, end: r.upperBound) ? joinedEndPrice : 0)
                }
                let wA = a1 - a0, wC = c1 - c0, lenA = A.length * wA, lenC = C.length * wC
                if lenA > 1.1 * lenC {
                    let f = lenC / lenA
                    for k in 0...8 {
                        let o = a0 + wA * (1 - f) * CGFloat(k) / 8, c = cut(f, o, wA, ra, i, meetsA)
                        eval(o, o + f * wA, c0, c1, cut: c); eval(o, o + f * wA, c1, c0, cut: c)
                    }
                } else if lenC > 1.1 * lenA {
                    let f = lenA / lenC
                    for k in 0...8 {
                        let o = c0 + wC * (1 - f) * CGFloat(k) / 8, c = cut(f, o, wC, rc, j, meetsC)
                        eval(a0, a1, o, o + f * wC, cut: c); eval(a0, a1, o + f * wC, o, cut: c)
                    }
                }
                return cands
            }
        }

        /// The matched stretches: greedy cheapest-first with coverage bookkeeping (`bins` a line), so a
        /// line can be split among several partners and part of a line can have none.
        ///
        /// Candidates are visited in one fixed order, cheapest first (ties by line A, line C, then the
        /// stretch's place in `Scorer.candidates`). A pair of lines is scored only when that order
        /// reaches its bound and neither line is yet wholly taken (a wholly taken line refuses every
        /// later stretch), so the result is what scoring every pair first and sorting gives.
        static func match(_ la: [InkLine], _ lc: [InkLine], prior: Prior, diag: CGFloat, cell: CGFloat) -> [LinePair] {
            var scorer = Scorer(la, lc, prior: prior, diag: diag, cell: cell)
            var cover = Coverage(la, lc)
            var out: [LinePair] = []
            // First pass: every pair that can hold a candidate it accepts, by its bound.
            var pending: [(bound: CGFloat, i: Int, j: Int)] = []
            for i in la.indices {
                for j in lc.indices {
                    if scorer.mayBelieve(i, j) { pending.append((scorer.bound(i, j).cost, i, j)) }
                }
            }
            pending.sort { ($0.bound, $0.i, $0.j) < ($1.bound, $1.i, $1.j) }
            var queue = CandidateQueue(), next = 0
            while true {
                while next < pending.count, queue.cheapest.map({ pending[next].bound <= $0 }) ?? true {
                    let (_, i, j) = pending[next]
                    next += 1
                    if cover.whole(a: i) || cover.whole(c: j) { continue }
                    for (k, p) in scorer.candidates(i, j).enumerated() where p.shp < 0.3 && p.len < 0.8 && scorer.believable(p) {
                        queue.push(p, order: k)
                    }
                }
                guard let p = queue.pop() else { break }
                let (usedA, usedC) = cover.used(p)
                if usedA > 0.2 || usedC > 0.2 { continue }
                cover.take(p)
                out.append(p)
            }
            out = filled(out, &scorer, cover: &cover)
            return exchanged(out, &scorer)
        }

        /// `pairs` and, after them, the ink they leave free matched: a whole line, or the stretch of a
        /// line the first pass or a still line's re-pairing left (the two keys split the same ink into
        /// lines differently: a neck and collar drawn as one line in key A and two in key C), takes its
        /// best free partner if it sits in a believable place, however much it has to bend to get there
        /// (an S becoming a C is still the same ink). Repeated on what is still free, so a line that took
        /// part of its partner can then give its own remainder to another.
        static func filled(_ pairs: [LinePair], prior: Prior, linesA la: [InkLine], linesC lc: [InkLine],
                           diag: CGFloat, cell: CGFloat) -> [LinePair] {
            var scorer = Scorer(la, lc, prior: prior, diag: diag, cell: cell)
            var cover = Coverage(la, lc)
            for p in pairs { cover.take(p) }
            return filled(pairs, &scorer, cover: &cover)
        }

        private static func filled(_ pairs: [LinePair], _ scorer: inout Scorer, cover: inout Coverage) -> [LinePair] {
            let la = scorer.la, lc = scorer.lc
            var out = pairs
            for _ in 0..<fillRounds {
                let runsA = la.indices.flatMap { i in free(cover.a[i], line: la[i]).map { (i, $0) } }
                let runsC = lc.indices.flatMap { j in free(cover.c[j], line: lc[j]).map { (j, $0) } }
                var found: [(p: LinePair, k: Int)] = []
                for (i, ra) in runsA {
                    for (j, rc) in runsC where scorer.mayBelieve(i, j) {
                        for (k, p) in scorer.candidates(i, ra, j, rc).enumerated() where p.len < 0.7 && p.shp < 0.9 && scorer.believable(p) {
                            found.append((p, k))
                        }
                    }
                }
                found.sort { ($0.p.cost, $0.p.a, $0.p.c, $0.k) < ($1.p.cost, $1.p.a, $1.p.c, $1.k) }
                var took = false
                for (p, _) in found where cover.used(p) == (0, 0) {
                    cover.take(p)
                    out.append(p)
                    took = true
                }
                if !took { break }
            }
            return out
        }

        /// At most this many rounds of `filled`, each on the ink the ones before left free.
        static let fillRounds = 4

        /// Which stretch of each line the matches cover, in `bins` equal bins along it.
        struct Coverage {
            static let bins = 32
            let closedA: [Bool], closedC: [Bool]
            private(set) var a: [[Bool]], c: [[Bool]]
            private var takenA: [Int], takenC: [Int]

            init(_ la: [InkLine], _ lc: [InkLine]) {
                closedA = la.map(\.closed); closedC = lc.map(\.closed)
                a = la.map { _ in [Bool](repeating: false, count: Self.bins) }
                c = lc.map { _ in [Bool](repeating: false, count: Self.bins) }
                takenA = [Int](repeating: 0, count: la.count); takenC = [Int](repeating: 0, count: lc.count)
            }

            /// The bins a stretch from `s0` to `s1` spans (a closed line's full turn: all of them).
            static func span(_ s0: CGFloat, _ s1: CGFloat, closed: Bool) -> [Int] {
                if closed && abs(s1 - s0) > 0.99 { return Array(0..<bins) }
                let lo = min(s0, s1), hi = max(s0, s1)
                let first = Int(lo * CGFloat(bins))
                return (first..<max(first + 1, Int(ceil(hi * CGFloat(bins))))).map { min(max($0, 0), bins - 1) }
            }

            func whole(a i: Int) -> Bool { takenA[i] == Self.bins }
            func whole(c j: Int) -> Bool { takenC[j] == Self.bins }

            /// The share of each of the pair's two stretches already covered.
            func used(_ p: LinePair) -> (a: CGFloat, c: CGFloat) {
                let ba = Self.span(p.a0, p.a1, closed: closedA[p.a]), bc = Self.span(p.c0, p.c1, closed: closedC[p.c])
                return (CGFloat(ba.filter { a[p.a][$0] }.count) / CGFloat(ba.count),
                        CGFloat(bc.filter { c[p.c][$0] }.count) / CGFloat(bc.count))
            }

            mutating func take(_ p: LinePair) {
                for b in Self.span(p.a0, p.a1, closed: closedA[p.a]) where !a[p.a][b] { a[p.a][b] = true; takenA[p.a] += 1 }
                for b in Self.span(p.c0, p.c1, closed: closedC[p.c]) where !c[p.c][b] { c[p.c][b] = true; takenC[p.c] += 1 }
            }
        }

        /// The stretches of a line no match covers (`covered`: its bins), each as a range along it: an
        /// open line's runs of free bins at least `minRun` bins and two footprint cells long (shorter is
        /// a seam between two matches), a closed line only when wholly free.
        static func free(_ covered: [Bool], line: InkLine) -> [ClosedRange<CGFloat>] {
            let B = covered.count
            if !covered.contains(true) { return [0...1] }
            guard !line.closed else { return [] }
            var runs: [ClosedRange<CGFloat>] = [], start: Int?
            for b in 0...B {
                if b < B && !covered[b] { if start == nil { start = b }; continue }
                if let s = start, b - s >= minRun, line.length * CGFloat(b - s) / CGFloat(B) >= 2 * line.footprint.cell {
                    runs.append(CGFloat(s) / CGFloat(B)...CGFloat(b) / CGFloat(B))
                }
                start = nil
            }
            return runs
        }

        /// The fewest bins a free stretch of a partly matched line spans to be matched on its own.
        static let minRun = 3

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
                if scorer.mayBelieve(a, c) {
                    for p in scorer.candidates(a, c) where p.len < 0.7 && p.shp < 0.9 && scorer.believable(p) {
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
