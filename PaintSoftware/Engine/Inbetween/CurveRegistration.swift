import CoreGraphics
import Foundation

extension Inbetween {
    /// When many long curves agree on a small motion, they constrain the movement of all the detail
    /// nearby. In particular, a branched drawing (lips, teeth, chin) need not be flattened into one
    /// centreline. Shared motion keeps meeting points together when nearby lines cross.
    struct CurveRegistration {
        struct Landmark {
            let i: Int, j: Int
            let a: [CGPoint], c: [CGPoint]
            var cost: CGFloat
            let precise: Bool
            var independent = false
        }

        let matches: [Landmark]
        let forward: Field, backward: Field

        init?(_ a: [Stroke], _ c: [Stroke], source: Footprint, target: Footprint,
              lineA: [Int], lineC: [Int]) {
            let h = source.cell
            // A link colour overrides proximity. Leave distinct colour motions to the piece matcher.
            guard let colour = a.first?.colour, a.allSatisfy({ $0.colour == colour }),
                  c.allSatisfy({ $0.colour == colour }) else { return nil }
            let matches = Self.landmarks(a, c, cell: h)
            let grouped = matches.filter { !$0.independent }
            // Require independent evidence on both drawings. Six retraces of one line are
            // still one line. Skip the field if the motion would mostly be extrapolated.
            guard Set(grouped.map { lineA[$0.i] }).count >= 6,
                  Set(grouped.map { lineC[$0.j] }).count >= 6 else { return nil }
            func covered(_ ink: Footprint, by points: [CGPoint]) -> Bool {
                let grid = Grid(points, cell: 6 * h)
                var missed = 0
                for p in ink.pts where grid.within(p, 6 * h).isEmpty {
                    missed += 1
                    if 5 * missed > ink.pts.count { return false }
                }
                return true
            }
            guard covered(source, by: matches.flatMap(\.a)), covered(target, by: matches.flatMap(\.c)) else { return nil }
            self.matches = matches
            forward = Field(matches, cell: h, inA: true)
            backward = Field(matches, cell: h, inA: false)
        }

        /// A long curve carries a measurable direction and shape. Compare both orientations by
        /// arc length, charging for how far the middle travelled, change in rotation and scale,
        /// and the worst departure from a similarity fit.
        private static func landmarks(_ a: [Stroke], _ c: [Stroke], cell h: CGFloat) -> [Landmark] {
            struct Curve {
                let index: Int, length: CGFloat, points: [CGPoint]
            }
            func curves(_ strokes: [Stroke]) -> [Curve] {
                // A cell's longest mark represents repeated ink there. Bound matching by
                // features rather than stroke count even in a heavily retraced sketch.
                var cells = [Int: Curve]()
                for (i, stroke) in strokes.enumerated() {
                    let length = Inbetween.arcLength(stroke.points)
                    guard length > 2.5 * h else { continue }
                    let points = Inbetween.resample(stroke.points, count: 9)
                    let key = Int(floor(points[4].x / h)) &* 400009 &+ Int(floor(points[4].y / h))
                    if let seen = cells[key], seen.length >= length { continue }
                    cells[key] = Curve(index: i, length: length, points: points)
                }
                return Array(cells.values.sorted { ($0.length, $0.index) > ($1.length, $1.index) }.prefix(128))
            }
            let aa = curves(a), cc = curves(c)
            let grid = Grid(cc.map { $0.points[4] }, cell: 18 * h)
            var candidates = [Landmark]()
            func square(_ x: CGFloat) -> CGFloat { x * x }
            for u in aa {
                let p = u.points
                for k in grid.within(p[4], 18 * h) {
                    let v = cc[k]
                    guard max(u.length, v.length) < 2 * min(u.length, v.length) else { continue }
                    let distance = Inbetween.dist(p[4], v.points[4])
                    for q in [v.points, Array(v.points.reversed())] {
                        let fit = ARAPRegistration.similarity(from: p, to: q)
                        let change = hypot(cos(fit.angle) * fit.scale - 1, sin(fit.angle) * fit.scale)
                        guard change < 0.75 else { continue }
                        let error = zip(p, q).map { Inbetween.dist(fit.applied(to: $0), $1) }.max()!
                        let cost = square(error / (0.06 * u.length + 0.25 * h)) + square(distance / (18 * h)) + square(change / 0.58)
                        if cost < 2.5 {
                            candidates.append(Landmark(i: u.index, j: v.index, a: p, c: q, cost: cost,
                                                       precise: error < 0.25 * h && change < 0.4))
                        }
                    }
                }
            }
            // At most six votes for each of 128 curves, even in heavily retraced ink.
            // Rank a match by how many nearby curves could move the same way.
            // A short parallel stroke may be the cheapest match, but its neighbours
            // provide independent evidence for a larger displacement.
            let pool = Dictionary(grouping: candidates, by: \.i)
            let votes = aa.flatMap { curve in
                (pool[curve.index] ?? []).sorted { $0.cost < $1.cost }.prefix(6)
            }
            // An accurately matched mark can move against its surroundings, but only
            // independently if no other stroke ends at either of its tips.
            func freeTips(_ strokes: [Stroke]) -> (Int) -> Bool {
                let tips = strokes.flatMap { [$0.points.first ?? .zero, $0.points.last ?? .zero] }
                let grid = Grid(tips, cell: h)
                return { i in grid.within(tips[2 * i], h).count == 1 && grid.within(tips[2 * i + 1], h).count == 1 }
            }
            let freeA = freeTips(a), freeC = freeTips(c)
            let ranked = votes.compactMap { m -> Landmark? in
                let p = m.a[4], displacement = m.c[4] - p
                var support: CGFloat = 0
                for other in votes where other.i != m.i && other.j != m.j {
                    let delta = other.a[4] - p
                    let error = (other.c[4] - other.a[4]) - displacement
                    let spatial = 1 + Inbetween.dot(delta, delta) / square(12 * h)
                    let motion = 1 + Inbetween.dot(error, error) / square(1.5 * h)
                    support += 1 / ((0.3 + other.cost) * spatial * square(motion))
                }
                var match = m
                if support < 0.2 && Inbetween.len(displacement) > 6 * h {
                    guard m.precise, freeA(m.i), freeC(m.j) else { return nil }
                    match.independent = true
                }
                match.cost = (0.1 + m.cost) / (0.3 + support)
                return match
            }
            var picked = [Landmark](), takenA = Set<Int>(), takenC = Set<Int>()
            for p in ranked.sorted(by: { $0.cost < $1.cost })
                where !takenA.contains(p.i) && !takenC.contains(p.j) {
                takenA.insert(p.i); takenC.insert(p.j)
                picked.append(p)
                if picked.count == 80 { break }
            }
            return picked
        }

        /// Moving least squares. Nearby samples count more, and each refinement discounts samples
        /// that disagree with their neighbours. Evaluate once on the occupied cells during Generate.
        struct Field {
            struct Anchor {
                let p: CGPoint, q: CGPoint
                let weight: CGFloat
            }

            let anchors: [Anchor]
            let targets: [Int: ([CGPoint], [CGPoint])]
            let paths: [Int: Similarity]
            let h: CGFloat
            let inA: Bool

            init(_ matches: [Landmark], cell h: CGFloat, inA: Bool) {
                self.h = h
                self.inA = inA
                var paths = [Int: Similarity]()
                for m in matches where m.independent {
                    paths[inA ? m.i : m.j] = ARAPRegistration.similarity(from: inA ? m.a : m.c, to: inA ? m.c : m.a)
                }
                self.paths = paths
                targets = Dictionary(uniqueKeysWithValues: matches.map { inA ? ($0.i, ($0.a, $0.c)) : ($0.j, ($0.c, $0.a)) })
                anchors = matches.filter { !$0.independent }.flatMap { m -> [Anchor] in
                    let w = min(Inbetween.arcLength(m.a), 20 * h) / (0.12 + m.cost)
                    return stride(from: 0, through: 8, by: 2).map { k in
                        Anchor(p: inA ? m.a[k] : m.c[k], q: inA ? m.c[k] : m.a[k], weight: w)
                    }
                }
            }

            func map(_ p: CGPoint) -> CGPoint {
                var w = anchors.map { a -> CGFloat in
                    let v = p - a.p, d = 1 + Inbetween.dot(v, v) / (16 * h * h)
                    return a.weight / (d * d)
                }
                var result = p
                for pass in 0..<3 {
                    var x = CGPoint.zero, y = CGPoint.zero, sum: CGFloat = 0
                    for i in anchors.indices {
                        x = x + anchors[i].p * w[i]
                        y = y + anchors[i].q * w[i]
                        sum += w[i]
                    }
                    x = x * (1 / sum); y = y * (1 / sum)
                    var dot: CGFloat = 0, cross: CGFloat = 0, squared: CGFloat = 0
                    for i in anchors.indices {
                        let u = anchors[i].p - x, v = anchors[i].q - y
                        dot += w[i] * Inbetween.dot(u, v)
                        cross += w[i] * Inbetween.cross(u, v)
                        squared += w[i] * Inbetween.dot(u, u)
                    }
                    guard squared > 1e-9 else { return p + (y - x) }
                    let a = dot / squared, b = cross / squared
                    func mapped(_ q: CGPoint) -> CGPoint {
                        let u = q - x
                        return y + CGPoint(x: a * u.x - b * u.y, y: b * u.x + a * u.y)
                    }
                    result = mapped(p)
                    if pass < 2 {
                        for i in anchors.indices {
                            let r = mapped(anchors[i].p) - anchors[i].q
                            w[i] /= 1 + Inbetween.dot(r, r) / (4 * h * h)
                        }
                    }
                }
                return result
            }

            /// A shared correction across nearby lines. The coarse pass ignores sub-cell
            /// noise in a long projection. Once both drawings are in the same pose, only
            /// small offsets between nearly parallel lines should survive instead.
            private func correction(_ source: Footprint, _ target: Footprint,
                                    project: ((CGPoint) -> CGPoint)? = nil) -> (CGPoint) -> CGPoint {
                let fine = project == nil
                let reach = (fine ? 1.5 : 6) * h
                let radius = (fine ? 2 : 4) * h
                let grid = Grid(source.pts, cell: radius)
                let other = Grid(target.pts, cell: h * 2)
                let residual = source.pts.enumerated().map { i, p -> CGPoint in
                    let q = project?(p) ?? p
                    var best = reach, normal = CGPoint.zero
                    for j in other.within(q, reach) {
                        let v = target.dirs[j]
                        let edge = 1 - abs(Inbetween.dot(source.dirs[i], v))
                        let d = target.pts[j] - q
                        let cost = Inbetween.len(d) + (fine ? 4 : 6) * h * edge
                        if cost < best {
                            best = cost
                            normal = d - v * Inbetween.dot(d, v)
                        }
                    }
                    if fine {
                        let weight = 1 - best * best / (reach * reach)
                        return normal * (weight * weight)
                    }
                    return normal * Inbetween.smooth(Inbetween.len(normal) / h)
                }
                return { p in
                    var d = CGPoint.zero, sum: CGFloat = 0
                    for k in grid.within(p, radius) {
                        let v = source.pts[k] - p
                        let r = 1 - Inbetween.dot(v, v) / (radius * radius)
                        let w = r * r
                        sum += w
                        d = d + residual[k] * w
                    }
                    return sum > 0 ? d * (1 / sum) : .zero
                }
            }

            func midpoints(_ strokes: [Stroke], source: Footprint, target: Footprint, held: Set<Int>) -> [[CGPoint]] {
                var cache = [Int: CGPoint]()
                func corner(_ x: Int, _ y: Int) -> CGPoint {
                    let i = x &* 400009 &+ y
                    if let q = cache[i] { return q }
                    let q = map(CGPoint(x: CGFloat(x) * h, y: CGFloat(y) * h))
                    cache[i] = q
                    return q
                }
                func projected(_ p: CGPoint) -> CGPoint {
                    let u = p.x / h, v = p.y / h
                    let x = Int(floor(u)), y = Int(floor(v))
                    return Lattice.bilinear(p00: corner(x, y), p10: corner(x+1, y), p11: corner(x+1, y+1),
                                            p01: corner(x, y+1), u: u-CGFloat(x), v: v-CGFloat(y))
                }
                let adjust = correction(source, target, project: projected)
                return strokes.enumerated().map { i, stroke in
                    if held.contains(i) { return stroke.points }
                    let target = targets[i], fit = paths[i]
                    let arc = target == nil ? [] : Inbetween.cumulativeArc(stroke.points)
                    let reverse = target.map { from, _ in
                        Inbetween.dist(stroke.points[0], from[0]) > Inbetween.dist(stroke.points[0], from[8])
                    } ?? false
                    return stroke.points.enumerated().map { index, p in
                        var q = fit?.applied(to: p) ?? (projected(p) + adjust(p))
                        if let (from, line) = target, let length = arc.last, length > 8 * h {
                            // Both tips have a four-cell neighbourhood. When these touch, the
                            // shared motion already constrains the whole stroke. Otherwise
                            // pull across the partner at the same arc fraction. Sliding to the
                            // nearest segment can switch sides at a corner. Keep endpoints on
                            // the shared motion so adjoining lines still meet.
                            let t = arc[index] / length
                            let u = (reverse ? 1 - t : t) * 8
                            let k = min(Int(u), 7)
                            let shift = Inbetween.lerp(line[k] - from[k], line[k + 1] - from[k + 1], u - CGFloat(k))
                            let v = Inbetween.unit(line[min(8, k + 2)] - line[max(0, k - 1)])
                            let delta = p + shift - q
                            let normal = delta - v * Inbetween.dot(v, delta)
                            let taper = Inbetween.smooth(4 * min(t, 1 - t))
                            q = q + normal * (taper * Inbetween.smooth(Inbetween.len(normal) / (2 * h)))
                        }
                        return Inbetween.lerp(p, q, 0.5)
                    }
                }
            }

            /// A row of new marks can sit right on a lip or a hat brim. Proximity
            /// alone would wipe the entire row in with the outline. Only treat it as
            /// extra detail where a longer matched curve already spans the area.
            /// Stay away from its tips, where a short mark might close a corner.
            private func extraDetail(_ ink: [[CGPoint]], opposite: [[CGPoint]]) -> Set<Int> {
                struct Mark {
                    let index: Int, centre: CGPoint, length: CGFloat
                }
                let radius = 4 * h
                func shortMarks(_ lines: [[CGPoint]]) -> [Mark] {
                    lines.enumerated().compactMap { i, points in
                        guard let a = points.first, let b = points.last,
                              Inbetween.arcLength(points) <= radius else { return nil }
                        return Mark(index: i, centre: (a + b) * 0.5, length: Inbetween.dist(a, b))
                    }
                }
                let curves = targets.keys.compactMap { i -> [CGPoint]? in
                    let points = ink[i]
                    guard let a = points.first, let b = points.last, Inbetween.dist(a, b) > radius else { return nil }
                    return Inbetween.resample(points, step: h)
                }
                let detail = shortMarks(ink).filter { mark in
                    curves.contains { line in
                        let a = line[0], b = line[line.count - 1], p = mark.centre
                        let t = Inbetween.unit(b - a)
                        return Inbetween.dot(p - a, t) >= h && Inbetween.dot(b - p, t) >= h
                            && abs(Inbetween.cross(p - a, t)) < 2 * h
                            && line.contains { Inbetween.dist(p, $0) < 2 * h }
                    }
                }
                guard detail.count >= 3 else { return [] }
                // Dots and retraces ride the surrounding marks but cannot turn a
                // lone stroke into a cluster. Bound the vote by occupied cells.
                func centres(_ marks: [Mark]) -> Grid {
                    var seen = Set<Int>()
                    let points = marks.compactMap { m -> CGPoint? in
                        let p = m.centre
                        let key = Int(floor(4 * p.x / h)) &* 400009 &+ Int(floor(4 * p.y / h))
                        return m.length >= h / 2 && seen.insert(key).inserted ? p : nil
                    }
                    return Grid(points, cell: radius)
                }
                let own = centres(detail), other = centres(shortMarks(opposite))
                func weight(_ grid: Grid, at p: CGPoint) -> CGFloat {
                    grid.within(p, radius).reduce(0) { sum, i in
                        let d = grid.points[i] - p
                        return sum + (1 - Inbetween.dot(d, d) / (radius * radius))
                    }
                }
                return Set(detail.compactMap { mark in
                    let p = mark.centre
                    guard other.within(p, h / 2).isEmpty,
                          weight(own, at: p) >= 2.5 * max(1, weight(other, at: p)) else { return nil }
                    return mark.index
                })
            }

            /// If one end of a new stroke meets the other drawing head-on,
            /// find its farthest other crossing. Measure both the direction
            /// and distance along the line independently of the pen speed.
            private func crossing(_ points: [CGPoint], fromStart: Bool, opposite: Grid, directions: [CGPoint]) -> CGFloat? {
                let samples = Inbetween.resample(points, step: h)
                let end = samples.count - 1, tip = fromStart ? 0 : end
                func crosses(_ i: Int) -> Bool {
                    let tangent = Inbetween.unit(samples[min(i + 1, end)] - samples[max(i - 1, 0)])
                    return opposite.within(samples[i], h).contains {
                        Inbetween.orient(tangent, directions[$0]) < 0.5
                    }
                }
                guard crosses(tip) else { return nil }
                let interior = 1..<end
                let hit = fromStart ? interior.last(where: crosses) : interior.first(where: crosses)
                guard let i = hit, Inbetween.dist(samples[i], samples[tip]) > 4 * h else { return nil }
                return CGFloat(i) / CGFloat(end)
            }

            /// Two long strokes meeting well away from the other drawing make a new
            /// corner, even when each spends much of its length close to older ink.
            /// Look along the arc, so a pause of the pen cannot supply extra votes.
            /// A shared stretch, a crossing or a retrace is not a new corner.
            private func newMarks(_ ink: [[CGPoint]], source: Footprint, target: Footprint)
                -> (corners: Set<Int>, crossings: [Int: CGFloat]) {
                let reach = 4 * h
                let opposite = Grid(target.pts, cell: reach)
                lazy var own = Grid(source.pts, cell: h)
                var crossings = [Int: CGFloat]()
                var sides = [Int: [(index: Int, tip: CGPoint, direction: CGPoint)]]()
                for (i, points) in ink.enumerated() where targets[i] == nil {
                    guard let a = points.first, let b = points.last, Inbetween.arcLength(points) > reach else { continue }
                    let atA = !opposite.within(a, h).isEmpty, atB = !opposite.within(b, h).isEmpty
                    guard !atA || !atB else { continue }
                    let samples = Inbetween.resample(points, count: 9)
                    guard samples.filter({ !opposite.within($0, h).isEmpty }).count < 5 else { continue }
                    if atA != atB {
                        crossings[i] = crossing(points, fromStart: atA, opposite: opposite, directions: target.dirs)
                    }
                    // Use occupied cells as meeting places, so even a dense pile of
                    // retraces is visited once per tip, never compared pairwise.
                    func add(_ tip: CGPoint, toward p: CGPoint) {
                        let direction = Inbetween.unit(p - tip)
                        for cell in own.within(tip, h) {
                            sides[cell, default: []].append((i, tip, direction))
                        }
                    }
                    if opposite.within(a, reach).isEmpty { add(a, toward: samples[2]) }
                    if opposite.within(b, reach).isEmpty { add(b, toward: samples[6]) }
                }
                var corners = Set<Int>()
                for pair in sides.values where pair.count == 2 {
                    let a = pair[0], b = pair[1]
                    // At least a 45° change of course, ignoring the pen direction.
                    guard a.index != b.index, Inbetween.dist(a.tip, b.tip) <= h,
                          Inbetween.orient(a.direction, b.direction) < 0.5 else { continue }
                    corners.insert(a.index)
                    corners.insert(b.index)
                }
                return (corners, crossings)
            }

            /// Reconcile the two independently predicted outlines where the wipe crosses
            /// them. Each side moves half the residual at the middle, hence a full
            /// residual at its destination. No extra work when scrubbing.
            func rides(_ strokes: [Stroke], midpoints: [[CGPoint]], opposite: [[CGPoint]],
                       source: Footprint, target: Footprint,
                       destination: Footprint, held: Set<Int>, bounds: CGRect, pieces: [Int]) -> [Ride] {
                let adjust = correction(source, target)
                let marks = newMarks(midpoints, source: source, target: target)
                let extra = extraDetail(midpoints, opposite: opposite).union(marks.corners)
                let g = Grid(destination.pts, cell: h * 2)
                return strokes.enumerated().map { i, stroke in
                    if held.contains(i) { return .held }
                    var hits = 0, phase = [CGFloat](), to = [CGPoint]()
                    for (p, mid) in zip(stroke.points, midpoints[i]) {
                        let q = mid + (mid - p) + adjust(mid)
                        to.append(q)
                        let t = ((p.x + q.x) / 2 - bounds.minX) / max(bounds.width, 1)
                        if !g.within(q, 4 * h).isEmpty { hits += 1 }
                        phase.append(min(1, max(0, t)))
                    }
                    // Fade unsupported marks as a whole. Classifying each sample separately
                    // tears holes in otherwise continuous lines during the handover.
                    if hits * 2 < to.count || extra.contains(i) {
                        phase = Array(repeating: -1, count: to.count)
                    } else if let fraction = marks.crossings[i] {
                        // Move out along both arms until each tip meets its usual
                        // handover. This changes only the precomputed wipe order.
                        let arc = Inbetween.cumulativeArc(midpoints[i])
                        let length = arc.last!, pivot = fraction * length
                        let start = phase.first!, end = phase.last!
                        for j in phase.indices {
                            let ratio = arc[j] < pivot ? (pivot - arc[j]) / pivot : (arc[j] - pivot) / (length - pivot)
                            let tip = arc[j] < pivot ? start : end
                            phase[j] = inA ? 1 - ratio * (1 - tip) : ratio * tip
                        }
                    }
                    return .mapped(to, phase, pieces[i])
                }
            }
        }
    }
}
