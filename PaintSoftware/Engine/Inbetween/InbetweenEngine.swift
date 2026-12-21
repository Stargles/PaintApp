import CoreGraphics
import Foundation

extension Inbetween {

    /// The in-betweens of one span, from key A to key C (docs/INTERPOLATION_V2.md §4.1). `init` is
    /// Generate: lines, matching, the rigid-ink factorisation and every sample's carry, worked out
    /// once. `frame(at:)` is a scrub tick: one back-substitution and a few multiply-adds per stroke
    /// sample, with no matching, factorising or embedding.
    ///
    /// A cache, never document truth (§4.3): rebuilt whenever either key changes. Not safe to evaluate
    /// from two threads at once (the rigid-ink solve owns a `DeformFactorization`).
    struct Engine {

        /// Samples per matched stretch in the solve and the carry.
        static let samplesPerPair = 33

        let keyA: [Stroke], keyC: [Stroke]
        /// The footprint cell and the drawing's size, which set every threshold.
        let cell: CGFloat, diag: CGFloat
        let linesA: [InkLine], linesC: [InkLine]
        let lineOfStrokeA: [Int], lineOfStrokeC: [Int]
        let pieces: Pieces
        /// The matched stretches, after still lines were re-paired (R7).
        let pairs: [LinePair]
        let pairPiece: [Int]
        let rigid: RigidInk
        let rideA: [Ride], rideC: [Ride]
        /// Each stroke drawn identically in both keys, with its copy (`Ride.held`).
        let held: [(a: Int, c: Int)]
        let guides: [GuideAttachment]
        var handover: Handover
        /// Each piece's sheet and its interpolation, only when nothing matched (`Ride.free`).
        private let freeMotion: [(sheet: PieceSheet, interpolator: ARAPInterpolation.Interpolator?)]

        /// `checkpoint` is called between the stages (SCHEDULER.md rule 4: a Generate made stale by a key
        /// edit stops there); it throws to stop.
        init(keyA a: [Stroke], keyC c: [Stroke], guides: [Guide] = [], handover: Handover = Handover()) {
            self.init(keyA: a, keyC: c, guides: guides, handover: handover, checkpoint: {})
        }

        init(keyA a: [Stroke], keyC c: [Stroke], guides: [Guide] = [], handover: Handover = Handover(),
             checkpoint: () throws -> Void) rethrows {
            keyA = a; keyC = c
            self.handover = handover
            let m = Self.samplesPerPair
            let (h, fa, fc) = Footprint.cell(for: a.map(\.points), c.map(\.points))
            cell = h
            let pairsHeld = StrokeCarrier.heldStrokes(a, c)
            held = pairsHeld
            let heldA = Set(pairsHeld.map(\.a)), heldC = Set(pairsHeld.map(\.c))
            try checkpoint()
            (linesA, lineOfStrokeA) = InkLines.build(a, cell: h)
            try checkpoint()
            (linesC, lineOfStrokeC) = InkLines.build(c, cell: h)
            try checkpoint()
            let b = Inbetween.bounds(fa.pts + fc.pts)
            diag = max(b.width, b.height, 50)
            let pieces = Pieces(linesA, cell: h, diag: diag)
            self.pieces = pieces

            if linesA.count >= 6, linesC.count >= 6,
               let fit = CurveRegistration(a, c, source: fa, target: fc, lineA: lineOfStrokeA, lineC: lineOfStrokeC) {
                let la = lineOfStrokeA, lc = lineOfStrokeC
                let pairs = fit.matches.map { LinePair(a: la[$0.i], c: lc[$0.j], a0: 0, a1: 1, c0: 0, c1: 1, cost: $0.cost) }
                self.pairs = pairs
                let pp = pairs.map { pieces.pieceOfLine[$0.a] }
                pairPiece = pp
                let solver = RigidInk(landmarks: fit.matches, samples: m)
                rigid = solver
                freeMotion = []
                let ga = la.map { pieces.pieceOfLine[$0] }
                let gc = Grid(solver.c, cell: h * 4)
                let cp = c.map { pp[(gc.nearest(Inbetween.centroid($0.points))?.index ?? 0) / m] }
                try checkpoint()
                let ma = fit.forward.midpoints(a, source: fa, target: fc, held: heldA)
                try checkpoint()
                let mc = fit.backward.midpoints(c, source: fc, target: fa, held: heldC)
                try checkpoint()
                let pa = Footprint(ma, cell: h), pc = Footprint(mc, cell: h)
                rideA = fit.forward.rides(a, midpoints: ma, opposite: mc, source: pa, target: pc, destination: fc,
                                          held: heldA, bounds: b, pieces: ga)
                try checkpoint()
                rideC = fit.backward.rides(c, midpoints: mc, opposite: ma, source: pc, target: pa, destination: fa,
                                           held: heldC, bounds: b, pieces: cp)
                let pieceOfSample = solver.a.indices.map { pp[$0 / m] }
                self.guides = guides.compactMap { GuideAttachment($0, samplesA: solver.a, samplesC: solver.c, pieceOfSample: pieceOfSample) }
                return
            }

            // Round 1, rigid first (R8): each piece laid onto key C as rigidly as it fits, so lines are
            // matched where their places relative to each other agree; steered by the colours drawn in
            // both keys (each point moves like the colour centres near it, R3). Round 2: each piece's
            // own sheet, fitted from round 1's matches.
            let sim = ARAPRegistration.similarityICP(source: fa.pts, target: PointCloudIndex(fc.pts), restarts: 1, allowScale: false)
            let aligned = PieceAlignment.fit(linesA: linesA, pieces: pieces, linesC: linesC, whole: sim, cell: h, diag: diag)
            let hints = LineMatcher.colourHints(linesA, linesC)
            let pieceOfLine = pieces.pieceOfLine, lines = linesA
            // Round 1's prior, and where it can take each line: its aligned centreline, moved by any mix
            // of the colour hints' offsets (each point moves by a weighted mean of them).
            var prior = LineMatcher.Prior({ i, p in
                let s = aligned[pieceOfLine[i]]
                guard !hints.isEmpty else { return s.applied(to: p) }
                var w: CGFloat = 0, d = CGPoint.zero
                for (q, c) in hints {
                    let wk = 1 / max(Inbetween.dist(q, p) * Inbetween.dist(q, p), 25)
                    w += wk; d = d + (c - s.applied(to: q)) * wk
                }
                return s.applied(to: p) + d * (1 / w)
            }, reach: { i in
                let s = aligned[pieceOfLine[i]]
                guard let line = Box(lines[i].curve.map(s.applied(to:))) else { return nil }
                guard !hints.isEmpty else { return line }
                return Box(hints.map { q, c in c - s.applied(to: q) }).map(line.sum)
            })
            var pairs: [LinePair] = []
            for round in 0..<2 {
                try checkpoint()
                pairs = LineMatcher.match(linesA, linesC, prior: prior, diag: diag)
                if round == 0 {
                    let fitted = Self.sheets(pairs, linesA: linesA, linesC: linesC, pieces: pieces, aligned: aligned)
                    prior = LineMatcher.Prior({ i, p in fitted[pieceOfLine[i]].map(p) },
                                              reach: { i in fitted[pieceOfLine[i]].reach(of: lines[i]) })
                }
            }
            // Round 2's matches, before still lines are re-paired: what each piece's sheet is fitted to
            // when some ink rides no match at all (`Ride.free`).
            let matched = pairs
            pairs = RigidInk.repairStill(pairs, linesA: linesA, linesC: linesC, samples: m, diag: diag, cell: h)
            self.pairs = pairs
            pairPiece = pairs.map { pieces.pieceOfLine[$0.a] }
            rigid = RigidInk(pairs: pairs, linesA: linesA, linesC: linesC, pairPiece: pairPiece,
                             pieceCount: pieces.count, samples: m, diag: diag, cell: h)

            try checkpoint()
            let carryA = StrokeCarrier.carries(a, lineOfStroke: lineOfStrokeA, lines: linesA, pairs: pairs, inA: true, samples: m, cell: h)
            try checkpoint()
            let carryC = StrokeCarrier.carries(c, lineOfStroke: lineOfStrokeC, lines: linesC, pairs: pairs, inA: false, samples: m, cell: h)
            let needsFree = !(carryA + carryC).allSatisfy { $0 != nil }
            freeMotion = needsFree
                ? Self.sheets(matched, linesA: linesA, linesC: linesC, pieces: pieces, aligned: aligned)
                    .map { ($0, ARAPInterpolation.Interpolator(from: $0.rest, to: $0.fitted)) }
                : []
            let fm = freeMotion, lineOfA = lineOfStrokeA
            func ride(_ s: Stroke, _ i: Int, _ carry: [Carry]?, isHeld: Bool, inA: Bool) -> Ride {
                if isHeld { return .held }
                if let carry { return .carried(carry) }
                if inA {
                    let piece = pieceOfLine[lineOfA[i]]
                    return .free(piece: piece, embedding: fm[piece].sheet.rest.embedInRest(s.points))
                }
                let mid = s.points[s.points.count / 2]
                let piece = fm.indices.min { k, l in
                    fm[k].sheet.fitted.vertices.map { Inbetween.dist($0, mid) }.min()! < fm[l].sheet.fitted.vertices.map { Inbetween.dist($0, mid) }.min()!
                } ?? 0
                return .free(piece: piece, embedding: fm[piece].sheet.fitted.embedInCurrent(s.points))
            }
            rideA = a.indices.map { ride(a[$0], $0, carryA[$0], isHeld: heldA.contains($0), inA: true) }
            rideC = c.indices.map { ride(c[$0], $0, carryC[$0], isHeld: heldC.contains($0), inA: false) }

            let pairPiece = self.pairPiece, (sa, sc) = (rigid.a, rigid.c)
            let pieceOfSample = sa.indices.map { pairPiece[$0 / m] }
            self.guides = guides.compactMap { GuideAttachment($0, samplesA: sa, samplesC: sc, pieceOfSample: pieceOfSample) }
        }

        /// Each piece's smooth sheet, fitted from its matched stretches (16 samples each).
        private static func sheets(_ pairs: [LinePair], linesA: [InkLine], linesC: [InkLine], pieces: Pieces,
                                   aligned: [Similarity]) -> [PieceSheet] {
            (0..<pieces.count).map { pi in
                var src: [CGPoint] = [], dst: [CGPoint] = []
                for p in pairs where pieces.pieceOfLine[p.a] == pi {
                    for k in 0..<16 {
                        let u = CGFloat(k) / 15
                        src.append(linesA[p.a].at(p.sA(u))); dst.append(linesC[p.c].at(p.sC(u)))
                    }
                }
                let ink = linesA.indices.filter { pieces.pieceOfLine[$0] == pi }.flatMap { linesA[$0].curve }
                return PieceSheet(ink: ink, src: src, dst: dst, fallback: aligned[pi])
            }
        }

        /// **Strokes that are one object in both keys**, each A index with its C index: held ink, and a
        /// line drawn as one stroke in each key and matched to nothing else. Each A and C index appears
        /// at most once. The in-between draws each such pair in one place (`InbetweenSpan.drawOrder`).
        func counterparts() -> [(a: Int, c: Int)] {
            var result = held
            var usedA = Set(held.map(\.a)), usedC = Set(held.map(\.c))
            var partnersA = [Int: Set<Int>](), partnersC = [Int: Set<Int>]()
            for p in pairs {
                partnersA[p.a, default: []].insert(p.c)
                partnersC[p.c, default: []].insert(p.a)
            }
            for (la, cs) in partnersA.sorted(by: { $0.key < $1.key }) {
                guard cs.count == 1, let lc = cs.first, partnersC[lc] == [la],
                      linesA[la].members.count == 1, linesC[lc].members.count == 1 else { continue }
                let i = linesA[la].members[0], j = linesC[lc].members[0]
                guard !usedA.contains(i), !usedC.contains(j) else { continue }
                usedA.insert(i); usedC.insert(j)
                result.append((i, j))
            }
            return result
        }

        // MARK: - Evaluation

        /// Every matched sample at `t`: the rigid-ink solve, then the guides' offsets. What `frame(at:)`
        /// places every stroke on, and what ink in neither key rides (`foreignCarrier`).
        func solved(at t: CGFloat) -> [CGPoint] {
            solution(at: t).samples
        }

        private func solution(at t: CGFloat) -> (samples: [CGPoint], offsets: [Int: CGPoint]) {
            let m = Self.samplesPerPair
            var solved = rigid.positions(at: t)
            var offset = [Int: CGPoint]()
            // Guides move each guided piece so its centre is on the guide at t, after the solve, so the
            // piece still turns and squashes by itself and pieces the guide does not hold stay put.
            if !guides.isEmpty {
                for g in guides {
                    let o = g.offset(at: t, solved: solved)
                    for pc in g.pieces { offset[pc] = o }
                }
                for i in solved.indices { if let o = offset[pairPiece[i / m]] { solved[i] = solved[i] + o } }
            }
            return (solved, offset)
        }

        /// **How ink in neither key rides from `tau` to `t`** (§4.3, TODO 40 step 5): an edit drawn at an
        /// in-between (born at the `t` it was drawn at) or a Reproject's own drawing (born at key A).
        /// Nil when nothing matched — such ink then stays where it was drawn.
        func foreignCarrier(from tau: CGFloat, to t: CGFloat) -> ForeignCarrier? {
            guard !pairs.isEmpty else { return nil }
            let m = Self.samplesPerPair
            let from = solved(at: tau), to = solved(at: t)
            return ForeignCarrier(from: from, fromNormals: StrokeCarrier.normals(from, samplesPerPair: m),
                                  to: to, toNormals: StrokeCarrier.normals(to, samplesPerPair: m))
        }


        /// One stroke at `t`: its points and a per-point opacity (1 = full strength).
        struct PlacedStroke: Equatable {
            /// Which key the stroke comes from, and its index there.
            var fromA: Bool
            var index: Int
            var points: [CGPoint]
            var opacity: [CGFloat]
        }

        /// The drawing at `t ∈ 0…1`: every stroke of key A, then every stroke of key C, each placed and
        /// with its opacity. At 0 it is key A exactly (C's strokes invisible), at 1 key C exactly.
        func frame(at t: CGFloat) -> [PlacedStroke] {
            let m = Self.samplesPerPair
            let (solved, offsets) = solution(at: t)
            let normals = rigid.isDirect ? [] : StrokeCarrier.normals(solved, samplesPerPair: m)
            func place(_ cr: Carry) -> CGPoint {
                let (p, tangent, n) = StrokeCarrier.frame(solved, normals, pair: cr.pair, u: cr.u, samplesPerPair: m)
                return p + n * cr.d + tangent * cr.ext
            }
            let lattices = freeMotion.map { $0.interpolator?.lattice(at: t) ?? $0.sheet.rest }
            let goneA = handover.unmatchedA(t), goneC = handover.unmatchedC(t)
            func placed(_ s: Stroke, _ i: Int, _ ride: Ride, inA: Bool) -> PlacedStroke {
                switch ride {
                case .held:
                    return PlacedStroke(fromA: inA, index: i, points: s.points,
                                        opacity: [CGFloat](repeating: inA ? 1 : 0, count: s.points.count))
                case .mapped(let to, let phase, let piece):
                    let offset = offsets[piece] ?? .zero
                    let points = s.points.indices.map { Inbetween.lerp(s.points[$0], to[$0], inA ? t : 1 - t) + offset }
                    return PlacedStroke(fromA: inA, index: i, points: points, opacity: phase.map { u in
                        if u < 0 { return inA ? goneA : goneC }
                        // Overlap a quarter of the soft seam. Even for a perfectly
                        // registered curve the pen samples can straddle the front.
                        let overlap = handover.seam / 4
                        let c = handover.showC(at: min(1, max(0, u + (inA ? overlap : -overlap))), t: t)
                        return inA ? 1 - c : c
                    })
                case .carried(let cs):
                    return PlacedStroke(fromA: inA, index: i, points: cs.map(place), opacity: cs.map { cr in
                        if cr.loose { return inA ? goneA : goneC }
                        let c = handover.showC(at: cr.u, t: t)
                        return inA ? 1 - c : c
                    })
                case .free(let piece, let embedding):
                    return PlacedStroke(fromA: inA, index: i, points: lattices[piece].warp(embedding),
                                        opacity: [CGFloat](repeating: inA ? goneA : goneC, count: s.points.count))
                }
            }
            return keyA.indices.map { placed(keyA[$0], $0, rideA[$0], inA: true) }
                + keyC.indices.map { placed(keyC[$0], $0, rideC[$0], inA: false) }
        }
    }

    /// **The motion one piece of foreign ink rides** — ink in neither key, carried the way the engine
    /// carries key ink no match covers (`StrokeCarrier.carries`): as a whole, rigidly with the matched
    /// sample nearest it when it was drawn, in that sample's frame (point, tangent, normal). The sample
    /// moves with its piece's rigid-ink solve, so the ink turns and travels with the line it was drawn
    /// beside, and comes back exactly where it was drawn at the `t` it was drawn at.
    ///
    /// A value: the two solves are done when it is made (under the span's lock), and it is safe on
    /// any thread after.
    struct ForeignCarrier: Sendable {
        let from: [CGPoint], fromNormals: [CGPoint]
        let to: [CGPoint], toNormals: [CGPoint]

        /// The rigid motion, from `tau` to `t`, of the matched sample nearest `point` at `tau`.
        func motion(near point: CGPoint) -> CGAffineTransform {
            let m = Engine.samplesPerPair
            guard !from.isEmpty, from.count == to.count else { return .identity }
            var j = 0, best = CGFloat.infinity
            for (i, q) in from.enumerated() {
                let d = (q.x - point.x) * (q.x - point.x) + (q.y - point.y) * (q.y - point.y)
                if d < best { best = d; j = i }
            }
            let pair = j / m, u = CGFloat(j % m) / CGFloat(m - 1)
            let (p0, t0, n0) = StrokeCarrier.frame(from, fromNormals, pair: pair, u: u, samplesPerPair: m)
            let (p1, t1, n1) = StrokeCarrier.frame(to, toNormals, pair: pair, u: u, samplesPerPair: m)
            // x ↦ p1 + R (x − p0), R = t1 t0ᵀ + n1 n0ᵀ: the offset read in the frame at τ (`ext` along the
            // tangent, `d` along the normal, as `Carry` stores it) and put back in the frame at t.
            let a = t1.x * t0.x + n1.x * n0.x, c = t1.x * t0.y + n1.x * n0.y
            let b = t1.y * t0.x + n1.y * n0.x, d = t1.y * t0.y + n1.y * n0.y
            return CGAffineTransform(a: a, b: b, c: c, d: d,
                                     tx: p1.x - (a * p0.x + c * p0.y), ty: p1.y - (b * p0.x + d * p0.y))
        }
    }
}
