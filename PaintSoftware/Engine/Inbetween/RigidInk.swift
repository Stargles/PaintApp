import CoreGraphics
import Foundation

// Stage 3 of the in-between engine (docs/INTERPOLATION_V2.md §4.1 steps 5–6): pieces found by touch,
// still lines re-paired and pinned (§12 R7), and one rigid-as-possible solve over the matched
// centreline samples of the whole drawing, reusing `DeformFactorization` unchanged.

extension Inbetween {

    /// Lines of key A that touch each other form a piece (the ball, the ground, the arm): within 4 % of
    /// the drawing, or within a fifth of the shorter line's own length. Each piece
    /// moves on its own: what today's motion groups were for, found by geometry instead of by noise.
    struct Pieces {
        let pieceOfLine: [Int]
        let count: Int

        init(_ linesA: [InkLine], cell h: CGFloat, diag: CGFloat) {
            var parent = Array(linesA.indices)
            func find(_ x: Int) -> Int {
                var x = x
                while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
                return x
            }
            var all: [CGPoint] = [], lineOf: [Int] = []
            for (i, l) in linesA.enumerated() {
                all += l.footprint.pts
                lineOf += Array(repeating: i, count: l.footprint.pts.count)
            }
            // Touching is near for the drawing, or near for the two lines themselves: the two sides of
            // an arm run a fifth of their length apart and are one arm.
            let touch = max(h * 3.5, diag * 0.04)
            let reach = linesA.map { max(touch, 0.2 * $0.length) }
            let g = Grid(all, cell: max(touch, (reach.max() ?? touch) / 4))
            for (k, p) in all.enumerated() {
                for q in g.within(p, reach[lineOf[k]]) where lineOf[q] != lineOf[k]
                    && Inbetween.dist(p, all[q]) <= max(touch, 0.2 * min(linesA[lineOf[k]].length, linesA[lineOf[q]].length)) {
                    let x = find(lineOf[k]), y = find(lineOf[q])
                    if x != y { parent[x] = y }
                }
            }
            var index: [Int: Int] = [:]
            pieceOfLine = linesA.indices.map { i in
                let r = find(i)
                if let p = index[r] { return p }
                index[r] = index.count
                return index[r]!
            }
            count = index.count
        }
    }

    /// A smooth sheet over one piece, fitted from its matched-line samples only (no nearest-ink pulls).
    /// It is the second matching round's prior, and the motion of ink when nothing at all matched.
    struct PieceSheet {
        let rest: Lattice
        let fitted: Lattice

        init(ink: [CGPoint], src: [CGPoint], dst: [CGPoint], fallback: Similarity) {
            let b = Inbetween.bounds(ink + src)
            let rest = Lattice(covering: ink + src, targetCellSize: max(max(b.width, b.height) / 12, 8), padding: 2)
            self.rest = rest
            guard src.count >= 3 else {
                fitted = rest.withVertices(rest.vertices.map(fallback.applied(to:)))
                return
            }
            let sim = ARAPRegistration.similarity(from: src, to: dst, allowScale: true)
            let initial = rest.vertices.map(sim.applied(to:))
            var cur = rest.withVertices(initial)
            let emb = rest.embedInRest(src)
            let rows = src.indices.map { DeformDataRow(lattice: rest, embedding: emb, index: $0, weight: 1) }
            let w = 0.3 * CGFloat(rows.count) / CGFloat(rest.triangles.count * 3)
            if let fac = DeformFactorization(vertexCount: rest.vertexCount,
                                             edges: DeformFactorization.edgeTerms(topology: rest, source: rest.vertices, weight: w),
                                             dataRows: rows, anchorWeights: [CGFloat](repeating: 1e-6, count: rest.vertexCount)) {
                cur = rest.withVertices(ARAPSolve.solve(rest: rest, factorization: fac, start: initial,
                                                        iterations: 15, anchors: .fixed(initial)) { _ in dst }.vertices)
            }
            fitted = cur
        }

        /// Where the sheet takes `p` (a point of this piece in key A): `fitted.warp(rest.embedInRest([p]))`
        /// for one point, with the same arithmetic and no arrays (round 2 of matching asks it per sample).
        func map(_ p: CGPoint) -> CGPoint {
            let (cell, u, v) = place(p)
            let (i00, i10, i11, i01) = fitted.corners(ofCell: cell)
            let vs = fitted.vertices
            return Lattice.bilinear(p00: vs[i00], p10: vs[i10], p11: vs[i11], p01: vs[i01], u: u, v: v)
        }

        /// `p`'s cell of the rest lattice and its place in it, as `Lattice.embedInRest` finds them.
        private func place(_ p: CGPoint) -> (cell: Int, u: CGFloat, v: CGFloat) {
            let fx = (p.x - rest.restOrigin.x) / rest.restCellSize
            let fy = (p.y - rest.restOrigin.y) / rest.restCellSize
            let col = min(max(Int(fx.rounded(.down)), 0), rest.cols - 1)
            let row = min(max(Int(fy.rounded(.down)), 0), rest.rows - 1)
            return (min(max(row * rest.cols + col, 0), rest.cellCount - 1), fx - CGFloat(col), fy - CGFloat(row))
        }

        /// A box holding everywhere `map` takes `line`'s centreline (every point `at(s)` gives), or nil
        /// when part of it lies off the lattice. Inside a cell the map is a blend of the cell's four
        /// fitted corners with weights from 0 to 1, so a stretch of centreline lands inside the box of
        /// the corners of the cells its own box covers.
        func reach(of line: InkLine) -> Box? {
            let curve = line.curve, n = curve.count
            guard n > 0 else { return nil }
            let slack: CGFloat = 1e-6, cols = CGFloat(rest.cols), rows = CGFloat(rest.rows)
            var box: Box?
            for k in 0..<(line.closed ? n : max(n - 1, 1)) {
                let p = curve[k], q = curve[(k + 1) % n]
                let x0 = (min(p.x, q.x) - rest.restOrigin.x) / rest.restCellSize - slack
                let x1 = (max(p.x, q.x) - rest.restOrigin.x) / rest.restCellSize + slack
                let y0 = (min(p.y, q.y) - rest.restOrigin.y) / rest.restCellSize - slack
                let y1 = (max(p.y, q.y) - rest.restOrigin.y) / rest.restCellSize + slack
                guard x0 >= 0, y0 >= 0, x1 < cols, y1 < rows else { return nil }
                for row in Int(y0.rounded(.down))...Int(y1.rounded(.down)) {
                    for col in Int(x0.rounded(.down))...Int(x1.rounded(.down)) {
                        let (i00, i10, i11, i01) = fitted.corners(ofCell: row * rest.cols + col)
                        for v in [i00, i10, i11, i01] {
                            let at = fitted.vertices[v]
                            if box == nil { box = Box(minX: at.x, minY: at.y, maxX: at.x, maxY: at.y) } else { box!.add(at) }
                        }
                    }
                }
            }
            return box
        }
    }

    /// The rigid-ink solve (§4.1 step 6). The matched centreline samples of the whole drawing are the
    /// vertices of one graph: edges run along each line, and to the nearest samples of other lines in
    /// the same piece at full strength (so an arm keeps its thickness), and at a tenth of the strength
    /// to the nearest samples of other pieces (so the eyes keep their place in the face: the owner's
    /// "the position of the strokes relative to the other strokes defines the shape"). Each vertex
    /// turns and scales as its own line does between A and C; at any *t* it turns by *t* of that, and
    /// one sparse least-squares solve reconciles them all. The residual at *t* = 1 is added in
    /// linearly, so both keys are reproduced exactly. Pinned pairs (still lines, R7) do not move.
    ///
    /// Not safe to evaluate from two threads at once: it owns a `DeformFactorization`.
    struct RigidInk {
        /// Samples per matched stretch.
        let m: Int
        /// Each pair's `m` samples in key A and key C, pair after pair.
        let a: [CGPoint], c: [CGPoint]
        let theta: [CGFloat], scale: [CGFloat]
        /// C − (the solve at t = 1): added in linearly so t = 1 lands exactly on key C.
        private(set) var residual: [CGPoint]
        let pinnedPairs: Set<Int>
        private let factorization: DeformFactorization?

        /// A local similarity field already solved the motion during Generate. Its samples
        /// carry guides and edits along the same short paths as the visible strokes.
        var isDirect: Bool { residual.isEmpty }

        init(landmarks: [CurveRegistration.Landmark], samples m: Int) {
            self.m = m
            a = landmarks.flatMap { Inbetween.resample($0.a, count: m) }
            c = landmarks.flatMap { Inbetween.resample($0.c, count: m) }
            theta = []; scale = []; residual = []; pinnedPairs = []; factorization = nil
        }

        init(pairs: [LinePair], linesA: [InkLine], linesC: [InkLine], pairPiece: [Int], pieceCount: Int,
             samples m: Int, diag: CGFloat, cell h: CGFloat) {
            self.m = m
            var A: [CGPoint] = [], C: [CGPoint] = [], piece: [Int] = []
            for (k, p) in pairs.enumerated() {
                for i in 0..<m {
                    let u = CGFloat(i) / CGFloat(m - 1)
                    A.append(linesA[p.a].at(p.sA(u))); C.append(linesC[p.c].at(p.sC(u))); piece.append(pairPiece[k])
                }
            }
            a = A; c = C
            let n = A.count
            guard n > 0 else {
                theta = []; scale = []; residual = []; pinnedPairs = []; factorization = nil
                return
            }
            // Each piece's samples, in order, and its size.
            var ofPiece = [[Int]](repeating: [], count: pieceCount)
            for i in 0..<n { ofPiece[piece[i]].append(i) }
            let pieceSize = ofPiece.map { ix -> CGFloat in
                guard let b = Box(ix.map { A[$0] }) else { return 0 }
                return max(b.maxX - b.minX, b.maxY - b.minY)
            }
            var w: [Edge: CGFloat] = [:]
            for l in 0..<(n - 1) where (l + 1) % m != 0 { w[Edge(l, l + 1)] = 1 }
            // Each sample is tied to its ten nearest samples of its own piece within a fifth of the piece
            // (at full strength) and to its three nearest of other pieces (at a tenth), within 15 % of the
            // drawing; equally near samples are taken lowest index first.
            let ties = Neighbours(A, cell: max(0.15 * diag / 8, 1e-3))
            let otherPieces = ofPiece.filter { !$0.isEmpty }.count > 1
            for l in 0..<n {
                let rIn = max(0.2 * pieceSize[piece[l]], 4 * h)
                let (inside, outside) = ties.nearest(to: l, within: max(rIn, 0.15 * diag), same: 10, ownWithin: rIn,
                                                     other: otherPieces ? 3 : 0) { piece[$0] == piece[l] }
                for j in inside { let e = Edge(l, j); w[e] = max(w[e] ?? 0, 1) }
                for j in outside { let e = Edge(l, j); w[e] = max(w[e] ?? 0, 0.1) }
            }
            let edges = w.sorted { ($0.key.i, $0.key.j) < ($1.key.i, $1.key.j) }
            var strongAlongLine = [[Int]](repeating: [], count: n)
            for (e, wt) in edges where wt >= 1 && e.i / m == e.j / m {
                strongAlongLine[e.i].append(e.j); strongAlongLine[e.j].append(e.i)
            }
            // Each piece's overall turn, to unwrap each sample's angle against.
            var pieceTurn = [CGFloat](repeating: 0, count: pieceCount)
            for (pi, ix) in ofPiece.enumerated() {
                guard !ix.isEmpty else { continue }
                let ca = Inbetween.centroid(ix.map { A[$0] }), cc = Inbetween.centroid(ix.map { C[$0] })
                var sx: CGFloat = 0, sy: CGFloat = 0
                for i in ix { let x = A[i] - ca, y = C[i] - cc; sx += Inbetween.dot(x, y); sy += Inbetween.cross(x, y) }
                pieceTurn[pi] = atan2(sy, sx)
            }
            // A sample turns and scales as its own line does there (its strong neighbours along the
            // line), never averaged with another line's samples (that mixes two edges' turns at a corner).
            var theta = [CGFloat](repeating: 0, count: n), scale = [CGFloat](repeating: 1, count: n)
            for l in 0..<n {
                var sx: CGFloat = 0, sy: CGFloat = 0, na: CGFloat = 0, nc: CGFloat = 0
                for j in strongAlongLine[l] {
                    let x = A[j] - A[l], y = C[j] - C[l]
                    sx += Inbetween.dot(x, y); sy += Inbetween.cross(x, y); na += Inbetween.dot(x, x); nc += Inbetween.dot(y, y)
                }
                let tg = pieceTurn[piece[l]]
                var d = atan2(sy, sx) - tg
                while d > .pi { d -= 2 * .pi }
                while d < -.pi { d += 2 * .pi }
                theta[l] = tg + d
                scale[l] = na > 1e-9 ? min(max((nc / na).squareRoot(), 0.25), 4) : 1
            }
            var terms: [DeformEdgeTerm] = []
            terms.reserveCapacity(edges.count * 2)
            for (e, wt) in edges {
                terms.append(DeformEdgeTerm(i: e.i, j: e.j, triangle: e.i, restDelta: A[e.j] - A[e.i], weight: wt))
                terms.append(DeformEdgeTerm(i: e.j, j: e.i, triangle: e.j, restDelta: A[e.i] - A[e.j], weight: wt))
            }
            // The owner's rule (R7): what is in the same place in both keys does not move in between. A
            // matched stretch whose every sample is within sketch noise of where it was is pinned (a
            // strong anchor on its straight A→C path, no turn), so moving neighbours cannot drag it
            // through the layout ties.
            var anchorWeights = [CGFloat](repeating: 1e-3, count: n)
            var pinned = Set<Int>()
            let still = RigidInk.stillDistance(diag: diag, cell: h)
            for k in 0..<(n / m) where (0..<m).allSatisfy({ Inbetween.dist(A[k * m + $0], C[k * m + $0]) < still }) {
                for i in 0..<m { anchorWeights[k * m + i] = 1e4; theta[k * m + i] = 0; scale[k * m + i] = 1 }
                pinned.insert(k)
            }
            self.theta = theta; self.scale = scale; pinnedPairs = pinned
            factorization = DeformFactorization(vertexCount: n, edges: terms, dataRows: [], anchorWeights: anchorWeights)
            residual = [CGPoint](repeating: .zero, count: n)
            residual = zip(C, solve(at: 1)).map { $0 - $1 }
        }

        /// "Still" (R7): every matched sample within 2 footprint cells or 0.6 % of the drawing's size.
        static func stillDistance(diag: CGFloat, cell h: CGFloat) -> CGFloat { max(2 * h, 0.006 * diag) }

        /// The solve alone at `t`, before the residual.
        private func solve(at t: CGFloat) -> [CGPoint] {
            var anchors = [CGPoint](repeating: .zero, count: a.count)
            for i in a.indices { anchors[i] = Inbetween.lerp(a[i], c[i], t) }
            guard let factorization else { return anchors }
            let ms = theta.indices.map { i -> Matrix2x2 in
                let r = Matrix2x2.rotation(t * theta[i]), k = (1 - t) + t * scale[i]
                return Matrix2x2(a: r.a * k, b: r.b * k, c: r.c * k, d: r.d * k)
            }
            return factorization.solve(transforms: ms, dataTargets: [], anchors: anchors) ?? anchors
        }

        /// Every matched sample's position at `t` (`a` at 0, `c` at 1, exactly).
        func positions(at t: CGFloat) -> [CGPoint] {
            var p = solve(at: t)
            for i in residual.indices { p[i] = p[i] + residual[i] * t }
            return p
        }

        /// A line drawn in the same place in both keys (sketched twice, so its stretch ends differ a
        /// little) must not slide along itself: re-pair it point to point by projection over the
        /// stretch both keys drew, so the still test in `init` sees it and pins it (R7).
        ///
        /// Only the still stretch is re-paired. What the match held on either side of it stays matched
        /// as its own stretch, when both keys drew enough of it: an arm still at the shoulder and bent
        /// at the elbow is one line whose upper half is pinned and whose forearm still turns. Cut down
        /// to the still half, the forearm had no partner and cross-faded in place (R2) instead of bending.
        static func repairStill(_ pairs: [LinePair], linesA: [InkLine], linesC: [InkLine],
                                samples m: Int, diag: CGFloat, cell h: CGFloat) -> [LinePair] {
            let still = stillDistance(diag: diag, cell: h)
            var out = pairs.map { [$0] }
            for k in pairs.indices where !linesA[pairs[k].a].closed && !linesC[pairs[k].c].closed {
                let p = pairs[k], la = linesA[p.a], lc = linesC[p.c]
                // Where along A's stretch does A's ink lie on C's line (inside it, not past its ends)?
                let N = 33
                let on = (0..<N).map { i -> (on: Bool, sa: CGFloat, sc: CGFloat) in
                    let sa = p.sA(CGFloat(i) / CGFloat(N - 1)), pa = la.at(sa), sc = lc.nearestS(pa)
                    // A nearest point at the tip usually means an overhang. When
                    // both tips coincide, keep the whole stationary end in the pair.
                    if la.members.count == 1, lc.members.count == 1, i == 0 || i == N - 1 {
                        let end = i == 0 ? p.c0 : p.c1
                        if abs(sc - end) < 0.003, Inbetween.dist(pa, lc.at(end)) < still {
                            return (true, sa, end)
                        }
                    }
                    return (sc > 0.003 && sc < 0.997 && Inbetween.dist(pa, lc.at(sc)) < still, sa, sc)
                }
                var best = (0, -1), run = 0
                for i in 0..<N {
                    run = on[i].on ? run + 1 : 0
                    if run > best.1 - best.0 + 1 { best = (i - run + 1, i) }
                }
                guard best.1 >= 0, best.1 - best.0 + 1 >= N * 2 / 5 else { continue }
                var q = p
                q.a0 = on[best.0].sa; q.a1 = on[best.1].sa; q.c0 = on[best.0].sc; q.c1 = on[best.1].sc
                guard la.length * abs(q.a1 - q.a0) >= 4 * h, abs(q.c1 - q.c0) > 1e-3 else { continue }
                guard (0..<m).allSatisfy({ i in
                    let u = CGFloat(i) / CGFloat(m - 1)
                    return Inbetween.dist(la.at(q.sA(u)), lc.at(q.sC(u))) < still
                }) else { continue }
                // The match before and after the still stretch, kept where it is a real stretch in both
                // keys running the match's way (a sketch's overhang past one key's end is not).
                var before = p, after = p
                before.a1 = q.a0; before.c1 = q.c0
                after.a0 = q.a1; after.c0 = q.c1
                func moving(_ r: LinePair) -> Bool {
                    let lA = la.length * abs(r.a1 - r.a0), lC = lc.length * abs(r.c1 - r.c0)
                    return lA >= 4 * h && lC >= 4 * h && abs(log(lA / lC)) < 0.8
                        && (r.a1 - r.a0) * (p.a1 - p.a0) > 0 && (r.c1 - r.c0) * (p.c1 - p.c0) > 0
                }
                out[k] = (moving(before) ? [before] : []) + [q] + (moving(after) ? [after] : [])
            }
            return out.flatMap { $0 }
        }

        /// The nearest samples to a sample, by rings of a grid: what sorting every sample within reach
        /// by distance and taking the first few gives, without the sort.
        struct Neighbours {
            let points: [CGPoint], cell: CGFloat
            private let origin: CGPoint, cols: Int, rows: Int
            private let buckets: [[Int]]

            init(_ points: [CGPoint], cell: CGFloat) {
                self.points = points
                let b = Box(points) ?? Box(minX: 0, minY: 0, maxX: 0, maxY: 0)
                // At most 256 cells a side.
                let size = max(cell, (b.maxX - b.minX) / 256, (b.maxY - b.minY) / 256)
                self.cell = size
                origin = CGPoint(x: b.minX, y: b.minY)
                cols = Int((b.maxX - b.minX) / size) + 1
                rows = Int((b.maxY - b.minY) / size) + 1
                var lists = [[Int]](repeating: [], count: cols * rows)
                for (i, p) in points.enumerated() {
                    let at = Self.slot(p, origin: origin, cell: size, cols: cols, rows: rows)
                    lists[at.row * cols + at.col].append(i)
                }
                buckets = lists
            }

            private static func slot(_ p: CGPoint, origin: CGPoint, cell: CGFloat, cols: Int, rows: Int) -> (col: Int, row: Int) {
                (min(max(Int(((p.x - origin.x) / cell).rounded(.down)), 0), cols - 1),
                 min(max(Int(((p.y - origin.y) / cell).rounded(.down)), 0), rows - 1))
            }

            /// Among the other samples within `reach` of sample `l` (`Grid.within`'s test), the `same`
            /// nearest for which `isOwn` holds that also lie within `ownWithin`, and the `other` nearest for
            /// which it does not; nearest first, equally near lowest index first.
            func nearest(to l: Int, within reach: CGFloat, same: Int, ownWithin: CGFloat, other: Int,
                         isOwn: (Int) -> Bool) -> (own: [Int], other: [Int]) {
                let p = points[l], r2 = reach * reach
                var own: [(d: CGFloat, j: Int)] = [], far: [(d: CGFloat, j: Int)] = []
                func keep(_ list: inout [(d: CGFloat, j: Int)], _ x: (d: CGFloat, j: Int), _ cap: Int) {
                    guard cap > 0 else { return }
                    if list.count == cap {
                        guard (x.d, x.j) < (list[cap - 1].d, list[cap - 1].j) else { return }
                        list.removeLast()
                    }
                    let at = list.firstIndex { (x.d, x.j) < ($0.d, $0.j) } ?? list.count
                    list.insert(x, at: at)
                }
                let (c0, r0) = Self.slot(p, origin: origin, cell: cell, cols: cols, rows: rows)
                for ring in 0... {
                    // Every sample not yet seen is at least this far (less a hair for rounding).
                    let unseen = CGFloat(ring - 1) * cell - 1e-6
                    let ownDone = unseen > ownWithin || (own.count == same && own[same - 1].d < unseen)
                    let otherDone = other == 0 || unseen > reach || (far.count == other && far[other - 1].d < unseen)
                    if ownDone && otherDone { break }
                    if c0 - ring < 0 && r0 - ring < 0 && c0 + ring >= cols && r0 + ring >= rows { break }
                    for row in max(r0 - ring, 0)...min(r0 + ring, rows - 1) {
                        let edge = row == r0 - ring || row == r0 + ring
                        for col in max(c0 - ring, 0)...min(c0 + ring, cols - 1) where edge || col == c0 - ring || col == c0 + ring {
                            for j in buckets[row * cols + col] where j != l {
                                let q = points[j] - p
                                guard q.x * q.x + q.y * q.y <= r2 else { continue }
                                let d = Inbetween.dist(points[j], p)
                                if isOwn(j) {
                                    if d <= ownWithin { keep(&own, (d, j), same) }
                                } else {
                                    keep(&far, (d, j), other)
                                }
                            }
                        }
                    }
                }
                return (own.map(\.j), far.map(\.j))
            }
        }

        /// An undirected edge, stored low index first.
        private struct Edge: Hashable {
            let i: Int, j: Int
            init(_ x: Int, _ y: Int) { i = min(x, y); j = max(x, y) }
        }
    }
}
