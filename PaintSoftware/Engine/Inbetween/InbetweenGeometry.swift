import CoreGraphics
import Foundation

/// TODO 40's in-between engine, "matched lines" (docs/INTERPOLATION_V2.md §4): strokes are gathered
/// into the lines they draw (`InkLines`), lines are matched between the two keys (`LineMatcher`),
/// the matched centrelines move as rigidly as possible (`RigidInk`), and every stroke rides its line at
/// its own offset (`StrokeCarrier`). Guides (§12 R4) move whole objects after the solve
/// (`InbetweenGuide`). `Inbetween.Engine` ties the stages together: everything is worked out once
/// (`init`, what Generate does) and `frame(at:)` is evaluation only (what a scrub tick costs).
///
/// Pure value code: no UI, scheduler or memory calls. Ported from the Dec 4 prototype
/// (`~/PaintWork/dec4-interp-research/proto/Lines.swift`), whose scores are the reference
/// (`docs/interpolation-v2/scores.tsv`).
enum Inbetween {

    /// One stroke of a key as the engine reads it: its centre line, and the artist's colour (quantised
    /// by `colourKey`). Colour is the link (§12 R3): strokes of different colours never join into one
    /// line, and a line only matches a line of its own colour.
    struct Stroke: Equatable, Sendable {
        var points: [CGPoint]
        var colour: Int = 0

        init(points: [CGPoint], colour: Int = 0) {
            self.points = points
            self.colour = colour
        }
    }

    /// The artist's colour, quantised to 5 bits a channel: two strokes the eye reads as one colour link.
    static func colourKey(red: CGFloat, green: CGFloat, blue: CGFloat) -> Int {
        func q(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 31).rounded()) }
        return (q(red) << 10) | (q(green) << 5) | q(blue)
    }
}

// MARK: - Vector arithmetic

/// The engine's point arithmetic. CGPoint has none of its own in this module; these are the only
/// operators on it, kept minimal.
extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, s: CGFloat) -> CGPoint { CGPoint(x: a.x * s, y: a.y * s) }
}

extension Inbetween {

    @inline(__always) static func len(_ p: CGPoint) -> CGFloat { (p.x * p.x + p.y * p.y).squareRoot() }
    @inline(__always) static func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
    @inline(__always) static func dot(_ a: CGPoint, _ b: CGPoint) -> CGFloat { a.x * b.x + a.y * b.y }
    @inline(__always) static func cross(_ a: CGPoint, _ b: CGPoint) -> CGFloat { a.x * b.y - a.y * b.x }
    @inline(__always) static func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { a + (b - a) * t }
    @inline(__always) static func unit(_ p: CGPoint) -> CGPoint { p * (1 / max(len(p), 1e-6)) }
    @inline(__always) static func normal(_ t: CGPoint) -> CGPoint { CGPoint(x: -t.y, y: t.x) }
    static func rotated(_ p: CGPoint, by a: CGFloat) -> CGPoint {
        CGPoint(x: p.x * cos(a) - p.y * sin(a), y: p.x * sin(a) + p.y * cos(a))
    }
    /// 1 when two sign-free directions agree, 0 when perpendicular.
    @inline(__always) static func orient(_ a: CGPoint, _ b: CGPoint) -> CGFloat { let d = dot(a, b); return d * d }
    /// Hermite ease of `x` clamped to 0…1.
    @inline(__always) static func smooth(_ x: CGFloat) -> CGFloat { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }

    static func centroid(_ p: [CGPoint]) -> CGPoint {
        p.reduce(CGPoint.zero, +) * (1 / CGFloat(max(p.count, 1)))
    }

    static func arcLength(_ p: [CGPoint]) -> CGFloat {
        var total: CGFloat = 0
        for i in p.indices.dropFirst() { total += dist(p[i], p[i - 1]) }
        return total
    }

    /// Cumulative arc length at each point (`[0, …, total]`).
    static func cumulativeArc(_ p: [CGPoint]) -> [CGFloat] {
        var arc = [CGFloat](repeating: 0, count: p.count)
        for i in p.indices.dropFirst() { arc[i] = arc[i - 1] + dist(p[i], p[i - 1]) }
        return arc
    }

    /// `count` points evenly spaced by arc length.
    static func resample(_ p: [CGPoint], count: Int) -> [CGPoint] {
        guard p.count >= 2, count >= 2 else { return p }
        let cum = cumulativeArc(p)
        let total = cum[cum.count - 1]
        guard total > 0 else { return Array(repeating: p[0], count: count) }
        var out: [CGPoint] = []
        out.reserveCapacity(count)
        var j = 0
        for k in 0..<count {
            let s = total * CGFloat(k) / CGFloat(count - 1)
            while j < p.count - 2 && cum[j + 1] < s { j += 1 }
            let seg = cum[j + 1] - cum[j]
            let u = seg > 0 ? (s - cum[j]) / seg : 0
            out.append(lerp(p[j], p[j + 1], min(max(u, 0), 1)))
        }
        return out
    }

    /// Spacing-based resample, as a stylus reporting a point every `step` px would.
    static func resample(_ p: [CGPoint], step: CGFloat) -> [CGPoint] {
        resample(p, count: max(2, Int((arcLength(p) / step).rounded()) + 1))
    }

    static func bounds(_ pts: [CGPoint]) -> CGRect {
        guard let f = pts.first else { return .zero }
        var minX = f.x, minY = f.y, maxX = f.x, maxY = f.y
        for p in pts {
            minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// An axis-aligned box that bounds where points can be: what lets a pair loop skip pairs too far
    /// apart to matter without measuring them (`LineMatcher.Scorer.bound`).
    struct Box {
        var minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat

        /// The box of `points` (nil when empty).
        init?(_ points: [CGPoint]) {
            guard let f = points.first else { return nil }
            self.init(minX: f.x, minY: f.y, maxX: f.x, maxY: f.y)
            for p in points.dropFirst() { add(p) }
        }

        init(minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat) {
            self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY
        }

        mutating func add(_ p: CGPoint) {
            minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y)
        }

        func union(_ o: Box) -> Box {
            Box(minX: min(minX, o.minX), minY: min(minY, o.minY), maxX: max(maxX, o.maxX), maxY: max(maxY, o.maxY))
        }

        /// Every sum of a point of this box and a point of `o`.
        func sum(_ o: Box) -> Box {
            Box(minX: minX + o.minX, minY: minY + o.minY, maxX: maxX + o.maxX, maxY: maxY + o.maxY)
        }

        /// Grown by `r` every way: covers the rounding of whatever arithmetic put a point inside.
        func outset(_ r: CGFloat) -> Box { Box(minX: minX - r, minY: minY - r, maxX: maxX + r, maxY: maxY + r) }

        /// The least distance between a point of this box and a point of `o` (0 when they meet).
        func distance(to o: Box) -> CGFloat {
            let dx = max(0, max(minX - o.maxX, o.minX - maxX)), dy = max(0, max(minY - o.maxY, o.minY - maxY))
            return (dx * dx + dy * dy).squareRoot()
        }
    }

    /// The point `f` of the way along a polyline whose cumulative arc lengths are `arc`.
    static func point(on p: [CGPoint], arc: [CGFloat], at length: CGFloat) -> CGPoint {
        guard p.count > 1 else { return p.first ?? .zero }
        let i = min(max(arc.firstIndex { $0 >= length } ?? p.count - 1, 1), p.count - 1)
        let f = (length - arc[i - 1]) / max(arc[i] - arc[i - 1], 1e-9)
        return lerp(p[i - 1], p[i], min(max(f, 0), 1))
    }
}

// MARK: - Spatial hash

extension Inbetween {

    /// Uniform spatial hash over a fixed point set, for radius and nearest queries.
    struct Grid {
        let cell: CGFloat
        let points: [CGPoint]
        private var buckets: [Int: [Int]] = [:]

        init(_ points: [CGPoint], cell: CGFloat) {
            self.cell = cell
            self.points = points
            for (i, p) in points.enumerated() { buckets[key(p), default: []].append(i) }
        }

        private func key(_ p: CGPoint) -> Int { key(Int(floor(p.x / cell)), Int(floor(p.y / cell))) }
        private func key(_ i: Int, _ j: Int) -> Int { (i &+ 100_000) &* 400_009 &+ (j &+ 100_000) }

        /// Indices of the points within `r` of `p`.
        func within(_ p: CGPoint, _ r: CGFloat) -> [Int] {
            let i0 = Int(floor((p.x - r) / cell)), i1 = Int(floor((p.x + r) / cell))
            let j0 = Int(floor((p.y - r) / cell)), j1 = Int(floor((p.y + r) / cell))
            var out: [Int] = []
            let r2 = r * r
            for i in i0...i1 {
                for j in j0...j1 {
                    guard let b = buckets[key(i, j)] else { continue }
                    for k in b {
                        let d = points[k] - p
                        if d.x * d.x + d.y * d.y <= r2 { out.append(k) }
                    }
                }
            }
            return out
        }

        /// The nearest point and its distance, by expanding rings (brute force past `maxRing`).
        func nearest(_ p: CGPoint, maxRing: Int = 12) -> (index: Int, distance: CGFloat)? {
            guard !points.isEmpty else { return nil }
            let ci = Int(floor(p.x / cell)), cj = Int(floor(p.y / cell))
            var best: (index: Int, distance: CGFloat)?
            for ring in 0...maxRing {
                for i in (ci - ring)...(ci + ring) {
                    for j in (cj - ring)...(cj + ring) {
                        if ring > 0 && abs(i - ci) != ring && abs(j - cj) != ring { continue }
                        guard let b = buckets[key(i, j)] else { continue }
                        for k in b {
                            let d = dist(points[k], p)
                            if best == nil || d < best!.distance { best = (k, d) }
                        }
                    }
                }
                if let b = best, b.distance <= CGFloat(ring) * cell { return b }
            }
            if best == nil {
                for (k, q) in points.enumerated() {
                    let d = dist(q, p)
                    if best == nil || d < best!.distance { best = (k, d) }
                }
            }
            return best
        }
    }
}

// MARK: - The ink footprint

extension Inbetween {

    /// One drawing's ink, de-duplicated on a grid: every occupied cell is one point with the ink's
    /// (sign-free) direction there. Twenty strokes laid over one line are the same points as one, so
    /// overlap never counts as more ink, and the point count follows the drawing's size, not its strokes.
    struct Footprint {
        var pts: [CGPoint] = []
        var dirs: [CGPoint] = []
        let cell: CGFloat

        init(_ strokes: [[CGPoint]], cell: CGFloat) {
            self.cell = cell
            var acc: [Int: (CGPoint, CGFloat, CGFloat, CGFloat)] = [:]   // Σ position·w, Σ w, Σ cos 2θ·w, Σ sin 2θ·w
            func key(_ p: CGPoint) -> Int { Int(floor(p.x / cell)) &* 100_003 &+ Int(floor(p.y / cell)) }
            for p in strokes where p.count > 1 {
                for i in 0..<(p.count - 1) {
                    let a = p[i], b = p[i + 1]
                    let l = dist(a, b)
                    guard l > 1e-6 else { continue }
                    let ang = atan2(b.y - a.y, b.x - a.x)
                    let n = max(1, Int(ceil(l / (cell * 0.5))))
                    let w = l / CGFloat(n)
                    for k in 0..<n {
                        let q = lerp(a, b, (CGFloat(k) + 0.5) / CGFloat(n))
                        var e = acc[key(q)] ?? (.zero, 0, 0, 0)
                        e.0 = e.0 + q * w; e.1 += w; e.2 += cos(2 * ang) * w; e.3 += sin(2 * ang) * w
                        acc[key(q)] = e
                    }
                }
            }
            for (_, e) in acc.sorted(by: { $0.key < $1.key }) {
                pts.append(e.0 * (1 / e.1))
                let a = atan2(e.3, e.2) / 2
                dirs.append(CGPoint(x: cos(a), y: sin(a)))
            }
        }

        /// The cell size for a pair of keys: 1/160 of the drawing, coarsened until neither key's
        /// footprint has more than `cap` points, so line building is bounded by size, not stroke count.
        static func cell(for a: [[CGPoint]], _ c: [[CGPoint]], cap: Int = 1500) -> (cell: CGFloat, a: Footprint, c: Footprint) {
            let b = bounds(a.flatMap { $0 } + c.flatMap { $0 })
            var h = max(3, max(b.width, b.height) / 160)
            while true {
                let fa = Footprint(a, cell: h), fc = Footprint(c, cell: h)
                if max(fa.pts.count, fc.pts.count) <= cap || h > 64 { return (h, fa, fc) }
                h *= 1.25
            }
        }
    }
}
