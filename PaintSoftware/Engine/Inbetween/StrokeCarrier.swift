import CoreGraphics
import Foundation

// Stage 4 of the in-between engine (docs/INTERPOLATION_V2.md §4.1 step 7): every stroke sample rides
// its matched stretch at its own offset; held strokes (R7), the wipe hand-over (R1) and the staggered
// fades of unmatched ink (R2).

extension Inbetween {

    /// Where one stroke sample rides: matched stretch `pair`, `u` along it, `d` across it (along its
    /// normal), and `ext` along its tangent (past an end, or rigidly off the line).
    struct Carry: Equatable {
        var pair: Int
        var u: CGFloat
        var d: CGFloat
        var ext: CGFloat = 0
        /// On ink no match covers: it rides rigidly along, but fades like unmatched ink (R2).
        var loose = false
    }

    /// How one stroke is drawn in between.
    enum Ride: Equatable {
        /// Drawn identically in both keys: shown as drawn on every frame, once (R7). A's copy shows at
        /// full strength; C's copy is never shown.
        case held
        /// Every sample rides a matched stretch.
        case carried([Carry])
        /// Nothing in the whole drawing matched: rides its piece's sheet (`free`: piece, embedding) and fades.
        case free(piece: Int, embedding: LatticeEmbedding)
    }

    enum StrokeCarrier {

        /// Strokes copied unchanged from key A into key C (same point count, every point within half a
        /// pixel): A's index set and C's (§12 R7).
        static func heldStrokes(_ a: [Stroke], _ c: [Stroke]) -> (a: Set<Int>, c: Set<Int>) {
            var heldA = Set<Int>(), heldC = Set<Int>()
            func bucket(_ p: CGPoint, _ dx: Int = 0, _ dy: Int = 0) -> Int {
                (Int(p.x / 4) + dx) &* 7919 &+ (Int(p.y / 4) + dy)
            }
            var byStart = [Int: [Int]]()
            for (j, s) in c.enumerated() where !s.points.isEmpty { byStart[bucket(s.points[0]), default: []].append(j) }
            for (i, s) in a.enumerated() where !s.points.isEmpty {
                var cands: [Int] = []
                for dx in -1...1 { for dy in -1...1 { cands += byStart[bucket(s.points[0], dx, dy)] ?? [] } }
                if let j = cands.sorted().first(where: { j in
                    !heldC.contains(j) && c[j].points.count == s.points.count
                        && zip(c[j].points, s.points).allSatisfy { Inbetween.dist($0, $1) < 0.5 }
                }) {
                    heldA.insert(i); heldC.insert(j)
                }
            }
            return (heldA, heldC)
        }

        /// The point, unit tangent and normal of matched stretch `pair` at `u`, on key A's line or C's.
        static func frame(_ pr: LinePair, _ line: InkLine, _ u: CGFloat, inA: Bool) -> (point: CGPoint, tangent: CGPoint, normal: CGPoint) {
            let du: CGFloat = 0.01
            let t = Inbetween.unit(line.at(pr.s(min(u + du, 1), inA: inA)) - line.at(pr.s(max(u - du, 0), inA: inA)))
            return (line.at(pr.s(u, inA: inA)), t, Inbetween.normal(t))
        }

        /// Every stroke of one key onto the matched stretches. `lineOfStroke`/`lines` are that key's;
        /// `samples` is the matched samples per stretch (for the nearest-matched-ink fallback).
        static func carries(_ strokes: [Stroke], lineOfStroke: [Int], lines: [InkLine], pairs: [LinePair],
                            inA: Bool, samples m: Int, cell h: CGFloat) -> [[Carry]?] {
            guard !pairs.isEmpty else { return strokes.map { _ in nil } }
            let grids = lines.map { Grid($0.footprint.pts, cell: h * 2) }
            var pairsOfLine = [[Int]](repeating: [], count: lines.count)
            for (k, pr) in pairs.enumerated() { pairsOfLine[inA ? pr.a : pr.c].append(k) }
            // Every matched sample in this key, so ink with no partner can ride the nearest of them.
            var samplePts: [CGPoint] = [], sampleAt: [(pair: Int, u: CGFloat)] = []
            for (k, pr) in pairs.enumerated() {
                let line = lines[inA ? pr.a : pr.c]
                for i in 0..<m {
                    let u = CGFloat(i) / CGFloat(m - 1)
                    samplePts.append(line.at(pr.s(u, inA: inA))); sampleAt.append((k, u))
                }
            }
            let sampleGrid = Grid(samplePts, cell: h * 4)
            func lineOf(_ pr: LinePair) -> InkLine { lines[inA ? pr.a : pr.c] }
            func range(_ pr: LinePair) -> (CGFloat, CGFloat) { inA ? (pr.a0, pr.a1) : (pr.c0, pr.c1) }

            return strokes.enumerated().map { si, s -> [Carry]? in
                let li = lineOfStroke[si], line = lines[li], fp = line.footprint, g = grids[li]
                var cs: [Carry?] = []
                cs.reserveCapacity(s.points.count)
                for (i, p) in s.points.enumerated() {
                    let dir = Inbetween.unit(s.points[min(i + 1, s.points.count - 1)] - s.points[max(i - 1, 0)])
                    // The footprint spot this sample draws: near, and running the same way.
                    var best = -1, bs = CGFloat.infinity
                    for q in g.within(p, h * 2.5) {
                        let sc = Inbetween.dist(fp.pts[q], p) / h + 2 * (1 - Inbetween.orient(dir, fp.dirs[q]))
                        if sc < bs { bs = sc; best = q }
                    }
                    if best < 0 { best = g.nearest(p)?.index ?? 0 }
                    let sv = line.sOf[best]
                    // Overshoots past the matched stretch ride the stretch's own extension.
                    var nearest: (pair: Int, u: CGFloat, px: CGFloat)?
                    if !line.closed {
                        for pk in pairsOfLine[li] {
                            let (lo, hi) = range(pairs[pk])
                            let u = (sv - lo) / (hi - lo)
                            let over = u < 0 ? u : (u > 1 ? u - 1 : 0)
                            let px = over * abs(hi - lo) * line.length
                            if nearest == nil || abs(px) < abs(nearest!.px) { nearest = (pk, min(max(u, 0), 1), px) }
                        }
                    }
                    var found: Carry?
                    for pk in pairsOfLine[li] {
                        let pr = pairs[pk]
                        var ext: CGFloat = 0
                        var uOpt = inA ? pr.uOfA(sv) : pr.uOfC(sv, closed: line.closed)
                        if uOpt == nil, let n = nearest, n.pair == pk, abs(n.px) < 0.25 * line.length + 4 * h {
                            uOpt = n.u; ext = n.px
                        }
                        guard let u = uOpt else { continue }
                        let (cp, t, nrm) = frame(pr, line, u, inA: inA)
                        let dv = p - cp
                        // Past the stretch's end: keep the point's true offset in the end's frame (a rigid
                        // tail), not its arc length laid out straight, which turned corners into spikes.
                        found = Carry(pair: pk, u: u, d: Inbetween.dot(dv, nrm),
                                      ext: ext == 0 ? 0 : Inbetween.dot(dv, t), loose: abs(ext) > 4 * h)
                        break
                    }
                    cs.append(found)
                }
                let on = cs.indices.filter { cs[$0] != nil }
                if on.isEmpty {
                    // Ink no match covers at all (a cube face turning away, an ear appearing) rides, as a
                    // whole stroke, rigidly with the nearest matched sample: one motion for all its ink.
                    guard let (j, _) = sampleGrid.nearest(Inbetween.centroid(s.points)) else { return nil }
                    let (k, u) = sampleAt[j]
                    let (cp, t, nrm) = frame(pairs[k], lineOf(pairs[k]), u, inA: inA)
                    return s.points.map { p in
                        let dv = p - cp
                        return Carry(pair: k, u: u, d: Inbetween.dot(dv, nrm), ext: Inbetween.dot(dv, t), loose: true)
                    }
                }
                // A stroke partly on its line and partly off it (a tail past where the line was matched)
                // must not be split between two motions, which stretches it across the page: off-line
                // points ride rigidly with the stroke's nearest on-line point, in that point's frame.
                return cs.indices.map { i -> Carry in
                    if let c = cs[i] { return c }
                    let j = on.min { abs($0 - i) < abs($1 - i) }!
                    let cj = cs[j]!
                    let (cp, t, nrm) = frame(pairs[cj.pair], line, cj.u, inA: inA)
                    let dv = s.points[i] - cp
                    return Carry(pair: cj.pair, u: cj.u, d: Inbetween.dot(dv, nrm), ext: Inbetween.dot(dv, t), loose: true)
                }
            }
        }
    }

    /// When key A's texture hands over to key C's, and when ink with no partner leaves and arrives.
    /// Tunable on the iPad (§7 step 8); the defaults are the Dec 4 rulings.
    struct Handover: Equatable, Sendable {
        /// R1: each matched line wipes from A's strokes to C's along its length inside this window.
        var wipe: ClosedRange<CGFloat> = 0.4...0.6
        /// The wipe's soft seam, as a fraction of the line.
        var seam: CGFloat = 0.03
        /// R2: A's unmatched ink fades out over this window…
        var fadeOut: ClosedRange<CGFloat> = 0.2...0.45
        /// …and C's fades in over this one, so the two are never half-visible together.
        var fadeIn: ClosedRange<CGFloat> = 0.55...0.8

        /// How much of key C's texture shows at `u` along a matched stretch, at `t` (A's is 1 − this).
        /// Every bit of a line is one key's ink at full strength, except inside the moving seam.
        func showC(at u: CGFloat, t: CGFloat) -> CGFloat {
            let front = wipeFront(t)
            return Inbetween.smooth((front - u) / seam + 0.5)
        }

        /// Where the wipe's seam is along every line at `t` (just before 0 at the window's start, just
        /// past 1 at its end, so the keys are whole outside it).
        func wipeFront(_ t: CGFloat) -> CGFloat {
            Inbetween.smooth((t - wipe.lowerBound) / max(wipe.upperBound - wipe.lowerBound, 1e-6)) * (1 + seam) - seam / 2
        }

        /// Opacity of key A's unmatched ink at `t`.
        func unmatchedA(_ t: CGFloat) -> CGFloat {
            1 - Inbetween.smooth((t - fadeOut.lowerBound) / max(fadeOut.upperBound - fadeOut.lowerBound, 1e-6))
        }

        /// Opacity of key C's unmatched ink at `t`.
        func unmatchedC(_ t: CGFloat) -> CGFloat {
            Inbetween.smooth((t - fadeIn.lowerBound) / max(fadeIn.upperBound - fadeIn.lowerBound, 1e-6))
        }
    }
}
