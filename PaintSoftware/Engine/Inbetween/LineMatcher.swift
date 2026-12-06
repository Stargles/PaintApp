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
        /// Added to `cut` for each end cut off that meets another line.
        static let joinedEndPrice: CGFloat = 0.6

        /// For each open line, whether its start and its end meet another line of the key (within
        /// three footprint cells of its ink): a corner, a joint.
        static func joinedEnds(_ lines: [InkLine]) -> [(start: Bool, end: Bool)] {
            var all: [CGPoint] = [], owner: [Int] = []
            for (i, l) in lines.enumerated() { all += l.footprint.pts; owner += Array(repeating: i, count: l.footprint.pts.count) }
            let cell = lines.first?.footprint.cell ?? 1
            let g = Grid(all, cell: cell * 3)
            return lines.enumerated().map { i, l in
                guard !l.closed, let s = l.curve.first, let e = l.curve.last else { return (false, false) }
                func meets(_ p: CGPoint) -> Bool { g.within(p, cell * 3).contains { owner[$0] != i } }
                return (meets(s), meets(e))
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

        /// Every candidate stretch pairing, cheapest first. `prior(i, p)` is where the prior motion
        /// takes point `p` of A's line `i`; `diag` is the drawing's size.
        static func candidates(_ la: [InkLine], _ lc: [InkLine], prior: (Int, CGPoint) -> CGPoint,
                               diag: CGFloat) -> [LinePair] {
            let m = samples
            let joinedA = joinedEnds(la), joinedC = joinedEnds(lc)
            var cands: [LinePair] = []
            for (i, A) in la.enumerated() {
                for (j, C) in lc.enumerated() {
                    // The artist's colour is the link: a line only ever becomes a line of its own colour.
                    if A.colour != C.colour { continue }
                    let ratio = A.length / max(C.length, 1e-3)
                    if ratio > 6 || ratio < 1 / 6 { continue }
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
                    if A.closed && C.closed {
                        for k in 0..<24 {
                            let sh = CGFloat(k) / 24
                            eval(0, 1, sh, sh + 1); eval(0, 1, sh + 1, sh)
                        }
                    } else if A.closed || C.closed {
                        continue
                    } else {
                        // Whole to whole, and the shorter against stretches of the longer.
                        eval(0, 1, 0, 1); eval(0, 1, 1, 0)
                        // Cutting a little off an end where the line meets another (a corner) costs more:
                        // an edge that only got shorter keeps its corners. A line that lost a third or
                        // more of itself (turned partly out of view) is cut at the ordinary price.
                        func cut(_ f: CGFloat, _ o: CGFloat, _ joined: (start: Bool, end: Bool)) -> CGFloat {
                            guard f >= 0.7 else { return abs(log(f)) }
                            return abs(log(f)) + (o > 0.02 && joined.start ? joinedEndPrice : 0) + (o + f < 0.98 && joined.end ? joinedEndPrice : 0)
                        }
                        if A.length > 1.1 * C.length {
                            let f = C.length / A.length
                            for k in 0...8 {
                                let o = (1 - f) * CGFloat(k) / 8, c = cut(f, o, joinedA[i])
                                eval(o, o + f, 0, 1, cut: c); eval(o, o + f, 1, 0, cut: c)
                            }
                        } else if C.length > 1.1 * A.length {
                            let f = A.length / C.length
                            for k in 0...8 {
                                let o = (1 - f) * CGFloat(k) / 8, c = cut(f, o, joinedC[j])
                                eval(0, 1, o, o + f, cut: c); eval(0, 1, o + f, o, cut: c)
                            }
                        }
                    }
                }
            }
            // Stable: equal costs keep their order, so the same keys always match the same way.
            return cands.enumerated().sorted { ($0.element.cost, $0.offset) < ($1.element.cost, $1.offset) }.map(\.element)
        }

        /// The matched stretches: greedy cheapest-first with coverage bookkeeping (32 bins a line), so a
        /// line can be split among several partners and part of a line can have none.
        static func match(_ la: [InkLine], _ lc: [InkLine], prior: (Int, CGPoint) -> CGPoint, diag: CGFloat) -> [LinePair] {
            let cands = candidates(la, lc, prior: prior, diag: diag)
            let B = 32
            var covA = la.map { _ in [Bool](repeating: false, count: B) }
            var covC = lc.map { _ in [Bool](repeating: false, count: B) }
            func bins(_ s0: CGFloat, _ s1: CGFloat, closed: Bool) -> [Int] {
                if closed && abs(s1 - s0) > 0.99 { return Array(0..<B) }
                let lo = min(s0, s1), hi = max(s0, s1)
                let first = Int(lo * CGFloat(B))
                return (first..<max(first + 1, Int(ceil(hi * CGFloat(B))))).map { min(max($0, 0), B - 1) }
            }
            var out: [LinePair] = []
            for p in cands where p.shp < 0.3 && p.len < 0.8 && p.pos < 0.6 {
                let ba = bins(p.a0, p.a1, closed: la[p.a].closed), bc = bins(p.c0, p.c1, closed: lc[p.c].closed)
                let usedA = CGFloat(ba.filter { covA[p.a][$0] }.count) / CGFloat(ba.count)
                let usedC = CGFloat(bc.filter { covC[p.c][$0] }.count) / CGFloat(bc.count)
                if usedA > 0.2 || usedC > 0.2 { continue }
                for b in ba { covA[p.a][b] = true }
                for b in bc { covC[p.c][b] = true }
                out.append(p)
            }
            // Second pass: a line nothing explained takes its best free partner if it sits in a
            // believable place, however much it has to bend to get there (an S becoming a C is still
            // the same line).
            for p in cands where p.pos < 0.4 && p.len < 0.7 && p.shp < 0.9 {
                if covA[p.a].contains(true) || covC[p.c].contains(true) { continue }
                let ba = bins(p.a0, p.a1, closed: la[p.a].closed), bc = bins(p.c0, p.c1, closed: lc[p.c].closed)
                for b in ba { covA[p.a][b] = true }
                for b in bc { covC[p.c][b] = true }
                out.append(p)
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
