import CoreGraphics
import Foundation

// Stage 1 of the in-between engine (docs/INTERPOLATION_V2.md §4.1 steps 1–2): strokes gathered into
// the lines they draw, by geometry alone, and each line's ink ordered into a centreline.

extension Inbetween {

    /// One line of ink in one key, however many strokes drew it: a centreline (`curve`, evenly spaced
    /// by arc length), whether it closes on itself, its strokes, and its footprint with each footprint
    /// point's position `s ∈ 0…1` along the line.
    struct InkLine {
        var curve: [CGPoint]
        var closed: Bool
        var length: CGFloat
        /// Indices of the key's strokes that drew this line.
        var members: [Int]
        /// The line's own ink, de-duplicated (`Footprint`).
        var footprint: Footprint
        /// Footprint point index → position along the line, 0…1.
        var sOf: [CGFloat]
        /// The colour all its strokes share (lines never join across colours).
        var colour: Int

        var centroid: CGPoint { Inbetween.centroid(curve) }

        /// The point `s` of the way along the line (wrapping when closed, clamped when open).
        func at(_ s: CGFloat) -> CGPoint {
            let n = curve.count
            guard n > 1 else { return curve.first ?? .zero }
            var u = s
            if closed { u -= floor(u) } else { u = min(max(u, 0), 1) }
            let x = u * CGFloat(closed ? n : n - 1)
            let i = Int(floor(x)) % n, f = x - floor(x)
            let j = closed ? (i + 1) % n : min(i + 1, n - 1)
            return Inbetween.lerp(curve[i], curve[j], f)
        }

        /// The parameter of the point of the (open) line nearest to `p`.
        func nearestS(_ p: CGPoint) -> CGFloat {
            let n = curve.count
            guard n > 1 else { return 0 }
            var best: CGFloat = 0, bd = CGFloat.infinity
            for i in 0..<(n - 1) {
                let a = curve[i], ab = curve[i + 1] - a
                let f = min(max(Inbetween.dot(p - a, ab) / max(Inbetween.dot(ab, ab), 1e-9), 0), 1)
                let d = Inbetween.dist(Inbetween.lerp(a, curve[i + 1], f), p)
                if d < bd { bd = d; best = (CGFloat(i) + f) / CGFloat(n - 1) }
            }
            return best
        }
    }

    enum InkLines {

        /// Lines of one key, and each stroke's line. `cell` is the footprint grid (`Footprint.cell(for:_:)`).
        static func build(_ strokes: [Stroke], cell h: CGFloat) -> (lines: [InkLine], lineOfStroke: [Int]) {
            var lineOfStroke = [Int](repeating: 0, count: strokes.count)
            let lines = group(strokes, cell: h).enumerated().map { li, members -> InkLine in
                for m in members { lineOfStroke[m] = li }
                let fp = Footprint(members.map { strokes[$0].points }, cell: h)
                return order(fp, members: members, colour: strokes[members[0]].colour)
            }
            return (lines, lineOfStroke)
        }

        /// Strokes → groups of strokes, one per line. A stroke joins every line that a good part (30 %)
        /// of it runs along, the same way, within ~2 cells (or that it covers 30 % of, for a short line).
        /// Touching is not overlapping: a ball resting on the ground stays two lines. Strokes of
        /// different colours never join (§12 R3). Each grid cell remembers which lines already pass
        /// through it and in which direction, de-duplicated, so a spot covered by 300 strokes costs what a
        /// spot covered by one does: linear in ink, not in overlap.
        static func group(_ strokes: [Stroke], cell h: CGFloat) -> [[Int]] {
            var parent = Array(strokes.indices), size = [Int](repeating: 0, count: strokes.count)
            func find(_ x: Int) -> Int {
                var x = x
                while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
                return x
            }
            struct Mark { var stroke: Int; var p: CGPoint; var dir: CGPoint }
            var grid: [Int64: [Mark]] = [:]
            func key(_ x: Int, _ y: Int) -> Int64 { (Int64(x) << 32) | Int64(UInt32(bitPattern: Int32(truncatingIfNeeded: y))) }
            let reach = h * 2.2, sameWay: CGFloat = 0.6
            for (si, s) in strokes.enumerated() {
                let r = Inbetween.resample(s.points, step: h)
                guard !r.isEmpty else { continue }
                let dirs = r.indices.map { i in Inbetween.unit(r[min(i + 1, r.count - 1)] - r[max(i - 1, 0)]) }
                var hits: [Int: Int] = [:]
                var seen: [Int] = []
                for i in r.indices {
                    let cx = Int(floor(r[i].x / h)), cy = Int(floor(r[i].y / h))
                    seen.removeAll(keepingCapacity: true)
                    for dx in -2...2 {
                        for dy in -2...2 {
                            guard let ms = grid[key(cx + dx, cy + dy)] else { continue }
                            for m in ms where strokes[m.stroke].colour == s.colour
                                && Inbetween.dist(m.p, r[i]) <= reach && Inbetween.orient(m.dir, dirs[i]) > sameWay {
                                let root = find(m.stroke)
                                if !seen.contains(root) { seen.append(root) }
                            }
                        }
                    }
                    for root in seen { hits[root, default: 0] += 1 }
                }
                size[si] = r.count
                // Fixed order, so the same keys always build the same lines.
                for (root, n) in hits.sorted(by: { $0.key < $1.key }) {
                    let rr = find(root)
                    if CGFloat(n) / CGFloat(max(1, min(r.count, size[rr]))) > 0.3 {
                        let x = find(si)
                        if x != rr { parent[x] = rr; size[rr] += size[x] }
                    }
                }
                // Paint: one mark per line, per direction, per cell.
                let me = find(si)
                for i in r.indices {
                    let k = key(Int(floor(r[i].x / h)), Int(floor(r[i].y / h)))
                    var ms = grid[k] ?? []
                    if ms.count >= 8 || ms.contains(where: { find($0.stroke) == me && Inbetween.orient($0.dir, dirs[i]) > 0.9 }) { continue }
                    ms.append(Mark(stroke: si, p: r[i], dir: dirs[i]))
                    grid[k] = ms
                }
            }
            var groups: [Int: [Int]] = [:]
            for i in strokes.indices { groups[find(i), default: []].append(i) }
            return groups.keys.sorted().map { groups[$0]! }
        }

        /// Order one line's footprint along its length and fit its centreline: a shortest-path walk
        /// from the far end, cut open at that end so loops work, binned into a smooth curve.
        static func order(_ fp: Footprint, members: [Int], colour: Int) -> InkLine {
            let h = fp.cell
            if fp.pts.count < 3 {
                let c = fp.pts.first ?? .zero, d = (fp.dirs.first ?? CGPoint(x: 1, y: 0)) * (h * 0.7)
                return InkLine(curve: [c - d, c + d], closed: false, length: 1.4 * h, members: members,
                               footprint: fp, sOf: fp.pts.map { _ in 0.5 }, colour: colour)
            }
            let n = fp.pts.count
            let g = Grid(fp.pts, cell: h * 2)
            var nb: [[Int]] = (0..<n).map { i in g.within(fp.pts[i], h * 2.3).filter { $0 != i } }
            func dijkstra(_ src: Int) -> [CGFloat] {
                var dist = [CGFloat](repeating: .infinity, count: n)
                dist[src] = 0
                var heap = Heap()
                heap.push(0, src)
                while let (dd, k) = heap.pop() {
                    if dd > dist[k] { continue }
                    for j in nb[k] {
                        let nd = dd + Inbetween.dist(fp.pts[k], fp.pts[j])
                        if nd < dist[j] { dist[j] = nd; heap.push(nd, j) }
                    }
                }
                return dist
            }
            let d0 = dijkstra(0)
            let a = d0.indices.filter { d0[$0].isFinite }.max { d0[$0] < d0[$1] } ?? 0
            // Cut across the line at `a`: opens a loop there; an open line, whose end `a` is, loses nothing.
            // The cut runs across the line's own course there, read from where its ink lies over a few
            // cells: one cell's stroke direction is the pen's jitter, and a cut along the line instead of
            // across it left a 2048² ball's outline read as a short open line, gone mid-way (R8).
            let pa = fp.pts[a], ta = Self.course(of: fp.pts, near: pa, radius: h * 3) ?? fp.dirs[a]
            func side(_ k: Int) -> Bool { Inbetween.dot(fp.pts[k] - pa, ta) >= 0 }
            let fwd = nb[a].filter { side($0) }.count >= nb[a].filter { !side($0) }.count
            for k in 0..<n where Inbetween.dist(fp.pts[k], pa) < h * 4 {
                nb[k] = nb[k].filter { j in
                    if k == a { return side(j) == fwd }
                    if j == a { return side(k) == fwd }
                    return Inbetween.dist(fp.pts[j], pa) >= h * 4 || side(j) == side(k)
                }
            }
            let ds = dijkstra(a)
            let fin = ds.indices.filter { ds[$0].isFinite }
            let L = max(fin.map { ds[$0] }.max() ?? 0, 1e-3)
            let far = fin.max { ds[$0] < ds[$1] } ?? a
            let closed = L > 12 * h && Inbetween.dist(fp.pts[far], pa) < 4 * h
            let bins = max(2, Int(L / (1.5 * h)))
            var acc = [CGPoint](repeating: .zero, count: bins), cnt = [CGFloat](repeating: 0, count: bins)
            for k in fin {
                let b = min(Int(ds[k] / L * CGFloat(bins)), bins - 1)
                acc[b] = acc[b] + fp.pts[k]; cnt[b] += 1
            }
            var pts: [CGPoint] = []
            for b in 0..<bins where cnt[b] > 0 { pts.append(acc[b] * (1 / cnt[b])) }
            for _ in 0..<2 where pts.count > 2 {
                var nx = pts
                for i in 0..<pts.count {
                    let p = i > 0 ? pts[i - 1] : (closed ? pts[pts.count - 1] : pts[i])
                    let q = i < pts.count - 1 ? pts[i + 1] : (closed ? pts[0] : pts[i])
                    nx[i] = (p + pts[i] * 2 + q) * 0.25
                }
                pts = nx
            }
            if pts.count < 2 { pts = [fp.pts[a], fp.pts[far]] }
            let loop = closed ? pts + [pts[0]] : pts
            let len = Inbetween.arcLength(loop)
            var curve = Inbetween.resample(loop, count: max(8, min(64, Int(len / (2 * h)))))
            if closed { curve.removeLast() }
            // A spot the walk could not reach (cut off at the opening, or a gap in the ink) takes the
            // place along the line of its nearest reached spot: never the middle of the line by default.
            let reached = Grid(fin.map { fp.pts[$0] }, cell: h * 2)
            let sOf = (0..<n).map { k -> CGFloat in
                if ds[k].isFinite { return min(max(ds[k] / L, 0), 1) }
                return reached.nearest(fp.pts[k]).map { min(max(ds[fin[$0.index]] / L, 0), 1) } ?? 0.5
            }
            return InkLine(curve: curve, closed: closed, length: len, members: members,
                           footprint: fp, sOf: sOf, colour: colour)
        }

        /// The sign-free direction the ink runs near `p`: the main axis of the points within `radius`
        /// (nil with fewer than three).
        static func course(of pts: [CGPoint], near p: CGPoint, radius: CGFloat) -> CGPoint? {
            let near = pts.filter { Inbetween.dist($0, p) <= radius }
            guard near.count >= 3 else { return nil }
            let c = Inbetween.centroid(near)
            var sxx: CGFloat = 0, sxy: CGFloat = 0, syy: CGFloat = 0
            for q in near { let d = q - c; sxx += d.x * d.x; sxy += d.x * d.y; syy += d.y * d.y }
            let angle = atan2(2 * sxy, sxx - syy) / 2
            return CGPoint(x: cos(angle), y: sin(angle))
        }

        /// A binary min-heap of (distance, vertex) for the walk.
        private struct Heap {
            private var items: [(CGFloat, Int)] = []
            mutating func push(_ d: CGFloat, _ v: Int) {
                items.append((d, v))
                var i = items.count - 1
                while i > 0 {
                    let p = (i - 1) / 2
                    guard items[i].0 < items[p].0 else { break }
                    items.swapAt(i, p); i = p
                }
            }
            mutating func pop() -> (CGFloat, Int)? {
                guard !items.isEmpty else { return nil }
                items.swapAt(0, items.count - 1)
                let top = items.removeLast()
                var i = 0
                while true {
                    let l = 2 * i + 1, r = l + 1
                    var m = i
                    if l < items.count && items[l].0 < items[m].0 { m = l }
                    if r < items.count && items[r].0 < items[m].0 { m = r }
                    if m == i { break }
                    items.swapAt(i, m); i = m
                }
                return top
            }
        }
    }
}
