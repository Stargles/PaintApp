import CoreGraphics
import Foundation

/// The Dec 4 prototype's five procedural scenes (docs/INTERPOLATION_V2.md §3), ported draw for draw
/// from `~/PaintWork/dec4-interp-research/proto/Drawings.swift` so the engine's scores here are the
/// prototype's (`docs/interpolation-v2/scores.tsv`). Each scene has two hand-drawn-looking keys made
/// from its true lines at t = 0 and 1 with independent sketchiness (different stroke counts,
/// directions, overshoots, re-traces, shuffled order), and its true in-between at every t.
enum InbetweenSceneFixtures {

    struct Scene {
        var name: String
        var truth: (CGFloat) -> [[CGPoint]]
        var keyA: [Inbetween.Stroke]
        var keyC: [Inbetween.Stroke]
    }

    /// The prototype's default ink colour and its four link colours, as colour keys.
    static let ink = Inbetween.colourKey(red: 0.08, green: 0.08, blue: 0.1)
    static let linkColours = [(0.15, 0.35, 0.85), (0.85, 0.2, 0.2), (0.1, 0.6, 0.3), (0.6, 0.3, 0.75)]
        .map { Inbetween.colourKey(red: $0.0, green: $0.1, blue: $0.2) }

    // MARK: - Deterministic sketching

    struct RNG {
        var state: UInt64
        init(_ seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
        mutating func next() -> UInt64 {
            state = state &+ 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func uniform() -> CGFloat { CGFloat(next() >> 11) / CGFloat(1 << 53) }
        mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * uniform() }
        mutating func gauss() -> CGFloat {
            let u = max(uniform(), 1e-12), v = uniform()
            return sqrt(-2 * log(u)) * cos(2 * .pi * v)
        }
        mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(n, 1))) }
        mutating func shuffle<T>(_ a: inout [T]) {
            guard a.count > 1 else { return }
            for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, int(i + 1)) }
        }
    }

    /// How one true line gets drawn by hand.
    struct Sketch {
        var strokesPerLine: ClosedRange<Int> = 2...3
        var wobble: CGFloat = 1.6
        var overshoot: CGFloat = 0.08
        var partial: CGFloat = 0.25
        var spread: CGFloat = 0
        var step: CGFloat = 3
    }

    static func sketch(_ line: [CGPoint], _ s: Sketch, _ rng: inout RNG, closed: Bool = false, count: Int? = nil) -> [Inbetween.Stroke] {
        let n = count ?? (s.strokesPerLine.lowerBound + rng.int(s.strokesPerLine.count))
        let dense = Inbetween.resample(line, count: max(16, Int(Inbetween.arcLength(line) / 2)))
        let m = dense.count
        var out: [Inbetween.Stroke] = []
        for _ in 0..<n {
            var a: CGFloat, b: CGFloat
            if closed {
                a = rng.range(0, 1); b = a + rng.range(0.85, 1.15)
            } else {
                a = rng.range(-s.overshoot, s.partial); b = 1 - rng.range(-s.overshoot, s.partial)
            }
            let offset = s.spread == 0 ? 0 : rng.range(-s.spread, s.spread)
            let ph1 = rng.range(0, 6.28), ph2 = rng.range(0, 6.28), f1 = rng.range(1, 2.5), f2 = rng.range(2.5, 5)
            let amp = s.wobble
            func at(_ u: CGFloat) -> CGPoint {
                var uu = u
                if closed { uu -= floor(uu) }
                let x = uu * CGFloat(m - 1)
                let i = min(max(Int(floor(x)), 0), m - 2)
                let f = x - CGFloat(i)
                let p = Inbetween.lerp(dense[i], dense[i + 1], f)
                let tan = Inbetween.unit(dense[i + 1] - dense[i])
                let w = offset + amp * (sin(f1 * 6.28 * u + ph1) + 0.5 * sin(f2 * 6.28 * u + ph2))
                return p + Inbetween.normal(tan) * w
            }
            let samples = Int(max(4, abs(b - a) * Inbetween.arcLength(line) / s.step))
            var pts = (0...samples).map { at(a + (b - a) * CGFloat($0) / CGFloat(samples)) }
            pts = pts.map { $0 + CGPoint(x: rng.gauss() * 0.3, y: rng.gauss() * 0.3) }
            if rng.uniform() < 0.4 { pts.reverse() }
            out.append(Inbetween.Stroke(points: pts, colour: ink))
        }
        return out
    }

    static func makeKeys(_ truth: (CGFloat) -> [[CGPoint]], closedLines: Set<Int> = [], style: Sketch,
                         seedA: UInt64, seedC: UInt64, countsA: [Int]? = nil, countsC: [Int]? = nil)
        -> ([Inbetween.Stroke], [Inbetween.Stroke]) {
        var ra = RNG(seedA), rc = RNG(seedC)
        var a: [Inbetween.Stroke] = [], c: [Inbetween.Stroke] = []
        for (i, l) in truth(0).enumerated() {
            a += sketch(l, style, &ra, closed: closedLines.contains(i), count: countsA?[i % countsA!.count])
        }
        for (i, l) in truth(1).enumerated() {
            c += sketch(l, style, &rc, closed: closedLines.contains(i), count: countsC?[i % countsC!.count])
        }
        // Artists do not draw in a consistent order between keys.
        ra.shuffle(&a); rc.shuffle(&c)
        return (a, c)
    }

    static func path(_ f: (CGFloat) -> CGPoint, from a: CGFloat = 0, to b: CGFloat = 1, n: Int = 64) -> [CGPoint] {
        (0..<n).map { f(a + (b - a) * CGFloat($0) / CGFloat(n - 1)) }
    }

    // MARK: - The scenes' true lines

    /// A cube turning +58° about its vertical axis, seen from a little above: the left face turns
    /// away, the right face turns in.
    static func cubeLines(_ t: CGFloat) -> [[CGPoint]] { cubeEdges(degrees: -28 + 58 * t).map(\.1) }
    /// The same two keys read as the other turn: a cube looks the same every 90°.
    static func cubeLinesShortWay(_ t: CGFloat) -> [[CGPoint]] { cubeEdges(degrees: -28 - 32 * t).map(\.1) }

    static func cubeEdges(degrees: CGFloat) -> [([Int], [CGPoint])] {
        let theta = degrees * .pi / 180, tilt: CGFloat = 24 * .pi / 180
        let v: [(CGFloat, CGFloat, CGFloat)] = [(-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1),
                                                (-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)]
        func xf(_ p: (CGFloat, CGFloat, CGFloat)) -> (CGFloat, CGFloat, CGFloat) {
            let x1 = p.0 * cos(theta) + p.2 * sin(theta), z1 = -p.0 * sin(theta) + p.2 * cos(theta)
            let y2 = p.1 * cos(tilt) - z1 * sin(tilt), z2 = p.1 * sin(tilt) + z1 * cos(tilt)
            return (x1, y2, z2)
        }
        let w = v.map(xf)
        func proj(_ p: (CGFloat, CGFloat, CGFloat)) -> CGPoint {
            let s = 92 * 5 / (5 - p.2)
            return CGPoint(x: 200 + p.0 * s, y: 215 - p.1 * s)
        }
        let faces: [([Int], (CGFloat, CGFloat, CGFloat))] = [
            ([4, 5, 6, 7], (0, 0, 1)), ([0, 1, 2, 3], (0, 0, -1)), ([1, 5, 6, 2], (1, 0, 0)),
            ([0, 4, 7, 3], (-1, 0, 0)), ([3, 2, 6, 7], (0, 1, 0)), ([0, 1, 5, 4], (0, -1, 0))]
        var edges = Set<[Int]>()
        for (f, n) in faces where xf(n).2 > 0.02 {
            for k in 0..<4 { let a = f[k], b = f[(k + 1) % 4]; edges.insert([min(a, b), max(a, b)]) }
        }
        return edges.sorted { $0[0] * 10 + $0[1] < $1[0] * 10 + $1[1] }.map { e in
            (e, path({ Inbetween.lerp(proj(w[e[0]]), proj(w[e[1]]), $0) }, n: 24))
        }
    }

    /// A ball high on the left, squashed on the ground on the right; the ground never moves.
    static func ballLines(_ t: CGFloat) -> [[CGPoint]] {
        ballLines(t, centre: Inbetween.lerp(CGPoint(x: 120, y: 110), CGPoint(x: 275, y: 300), t))
    }
    static func ballLines(_ t: CGFloat, centre c: CGPoint) -> [[CGPoint]] {
        let rx = 58 + 22 * t, ry = 58 - 16 * t
        let outline = path({ u in CGPoint(x: c.x + rx * cos(6.2832 * u), y: c.y + ry * sin(6.2832 * u)) }, n: 72)
        let shine = path({ u in
            let a = 3.4 + 0.9 * u
            return CGPoint(x: c.x + 0.62 * rx * cos(a), y: c.y + 0.62 * ry * sin(a))
        }, n: 16)
        let ground = path({ CGPoint(x: 30 + 340 * $0, y: 342) }, n: 32)
        return [outline, shine, ground]
    }

    /// An arm bending at the elbow, attached to a torso edge that does not move (line 3).
    static func armLines(_ t: CGFloat) -> [[CGPoint]] {
        let sh = CGPoint(x: 95, y: 130)
        let a1 = (12 + 18 * t) * .pi / 180, bend = (8 + 112 * t) * .pi / 180
        let el = sh + CGPoint(x: cos(a1), y: sin(a1)) * 140
        let a2 = a1 - bend
        let wr = el + CGPoint(x: cos(a2), y: sin(a2)) * 125
        func off(_ a: CGFloat, _ d: CGFloat) -> CGPoint { CGPoint(x: -sin(a), y: cos(a)) * d }
        func meet(_ p: CGPoint, _ da: CGPoint, _ q: CGPoint, _ db: CGPoint) -> CGPoint {
            let den = da.x * db.y - da.y * db.x
            if abs(den) < 1e-6 { return Inbetween.lerp(p, q, 0.5) }
            return p + da * (((q.x - p.x) * db.y - (q.y - p.y) * db.x) / den)
        }
        let d1 = CGPoint(x: cos(a1), y: sin(a1)), d2 = CGPoint(x: cos(a2), y: sin(a2))
        let w1: CGFloat = 20, w2: CGFloat = 16
        let topS = sh + off(a1, -w1), topW = wr + off(a2, -w2)
        let topE = meet(topS, d1, topW, d2)
        let botS = sh + off(a1, w1), botW = wr + off(a2, w2)
        let botE1 = el + off(a1, w1), botE2 = el + off(a2, w2)
        var outer = path({ Inbetween.lerp(botS, botE1, $0) }, n: 20)
        let aStart = atan2(botE1.y - el.y, botE1.x - el.x), aEnd = atan2(botE2.y - el.y, botE2.x - el.x)
        var da = aEnd - aStart
        while da > .pi { da -= 2 * .pi }
        while da < -.pi { da += 2 * .pi }
        let r = (w1 + w2) / 2
        outer += path({ el + CGPoint(x: cos(aStart + da * $0), y: sin(aStart + da * $0)) * r }, n: 10)
        outer += path({ Inbetween.lerp(botE2, botW, $0) }, n: 20)
        let inner = path({ Inbetween.lerp(topS, topE, $0) }, n: 20) + path({ Inbetween.lerp(topE, topW, $0) }, n: 20)
        let hc = wr + d2 * 20
        let hand = path({ u in hc + CGPoint(x: cos(6.2832 * u), y: sin(6.2832 * u)) * 22 }, n: 40)
        let torso = path({ CGPoint(x: 70 + 8 * sin(3 * $0), y: 60 + 300 * $0) }, n: 40)
        return [inner, outer, hand, torso]
    }

    /// A head turning a little: features slide across the sphere, one ear turns away, the other in.
    /// Lines 1 and 3 are the eyes.
    static func faceLines(_ t: CGFloat) -> [[CGPoint]] {
        let psi = (-16 + 36 * t) * .pi / 180
        let c = CGPoint(x: 200, y: 205), r: CGFloat = 105
        func sp(_ lam: CGFloat, _ beta: CGFloat) -> CGPoint {
            CGPoint(x: c.x + r * cos(beta) * sin(lam + psi), y: c.y - r * sin(beta))
        }
        var lines: [[CGPoint]] = []
        lines.append(path({ u in CGPoint(x: c.x + r * cos(6.2832 * u), y: c.y + r * 1.12 * sin(6.2832 * u)) }, n: 80))
        for side: CGFloat in [-1, 1] {
            lines.append(path({ u in sp(side * 0.42 + 0.17 * cos(6.2832 * u), 0.16 + 0.07 * sin(6.2832 * u)) }, n: 28))
            lines.append(path({ u in sp(side * 0.42 + 0.22 * (u - 0.5), 0.34 + 0.04 * sin(3.1416 * u)) }, n: 12))
        }
        lines.append(path({ u in u < 0.75 ? sp(0.02 * u, 0.12 - 0.36 * u) : sp(0.015 + 0.5 * (u - 0.75), -0.15 - 0.05 * (u - 0.75) * 4) }, n: 20))
        lines.append(path({ u in sp(-0.3 + 0.6 * u, -0.42 - 0.06 * sin(3.1416 * u)) }, n: 20))
        for side: CGFloat in [-1, 1] {
            let lam = side * 1.42
            if cos(lam + psi) > 0.12 {
                lines.append(path({ u in sp(lam + side * 0.12 * sin(3.1416 * u), 0.2 - 0.42 * u) }, n: 16))
            }
        }
        return lines
    }

    /// One thick line bending from an S into a C.
    static func thickLines(_ t: CGFloat) -> [[CGPoint]] {
        [path({ u in
            let y = 60 + 290 * u
            return CGPoint(x: 200 + 55 * sin(6.2832 * u) * (1 - t) + 90 * sin(3.1416 * u) * t - 30 * t, y: y)
        }, n: 80)]
    }

    // MARK: - Scenes

    static func scene(_ name: String) -> Scene {
        let s = Sketch()
        switch name {
        case "cube":
            let (a, c) = makeKeys(cubeLines, style: s, seedA: 11, seedC: 12)
            return Scene(name: name, truth: cubeLines, keyA: a, keyC: c)
        case "ball":
            let (a, c) = makeKeys(ballLines, closedLines: [0], style: s, seedA: 21, seedC: 22)
            return Scene(name: name, truth: ballLines, keyA: a, keyC: c)
        case "arm":
            let (a, c) = makeKeys(armLines, closedLines: [2], style: s, seedA: 31, seedC: 32)
            return Scene(name: name, truth: armLines, keyA: a, keyC: c)
        case "face":
            var st = s; st.wobble = 1.2; st.strokesPerLine = 1...2
            let (a, c) = makeKeys(faceLines, closedLines: [0, 1, 3], style: st, seedA: 41, seedC: 42)
            return Scene(name: name, truth: faceLines, keyA: a, keyC: c)
        case "thick":
            var st = s; st.spread = 6; st.wobble = 1.2; st.partial = 0.6; st.overshoot = 0.03
            let (a, c) = makeKeys(thickLines, style: st, seedA: 51, seedC: 52, countsA: [24], countsC: [24])
            return Scene(name: name, truth: thickLines, keyA: a, keyC: c)
        default:
            fatalError("no scene \(name)")
        }
    }

    /// The scaling scene: the arm drawn with roughly `n` strokes in each key.
    static func scalingScene(strokes n: Int) -> Scene {
        var st = Sketch(); st.partial = 0.7; st.overshoot = 0.05
        let per = max(1, n / armLines(0).count)
        let (a, c) = makeKeys(armLines, closedLines: [2], style: st, seedA: 900 + UInt64(n), seedC: 901 + UInt64(n),
                              countsA: [per], countsC: [per])
        return Scene(name: "arm\(n)", truth: armLines, keyA: a, keyC: c)
    }

    /// The colours of `gridKeys`' strokes, stroke `k` in colour `k % 4`: black, red, blue, green.
    static let gridColours: [(red: CGFloat, green: CGFloat, blue: CGFloat)] = [(0, 0, 0), (0.8, 0, 0), (0, 0.4, 0.8), (0.1, 0.6, 0.1)]

    /// **The stroke-count scene** (`InbetweenScrubBench`, the scaling tests): `count` sketchy strokes, one
    /// to a cell of a grid over a 2048² canvas, so each stays a line of its own (random strokes at 1,000
    /// overlap into a few big lines and measure an easier drawing); key C is key A turned 8° about the
    /// centre and moved, each stroke nudged on its own as a redrawing hand would. Seeded: the same
    /// strokes every run.
    static func gridKeys(_ count: Int) -> (a: [[CGPoint]], c: [[CGPoint]]) {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(Double((state >> 33) & 0xFF_FFFF) / Double(0xFF_FFFF))
        }
        let size: CGFloat = 2048, centre = CGPoint(x: size / 2, y: size / 2), pointsPerStroke = 60
        let angle: CGFloat = 8 * .pi / 180
        var a: [[CGPoint]] = [], c: [[CGPoint]] = []
        let side = Int(CGFloat(count).squareRoot().rounded(.up)), cell = size * 0.7 / CGFloat(side)
        for index in 0..<count {
            let heading = next() * 2 * .pi, length = cell * (0.45 + 0.2 * next()), bend = (next() - 0.5) * 1.2
            let middle = CGPoint(x: size * 0.15 + (CGFloat(index % side) + 0.5) * cell,
                                 y: size * 0.15 + (CGFloat(index / side) + 0.5) * cell)
            let start = CGPoint(x: middle.x - cos(heading) * length / 2, y: middle.y - sin(heading) * length / 2)
            let points = (0..<pointsPerStroke).map { i -> CGPoint in
                let f = CGFloat(i) / CGFloat(pointsPerStroke - 1)
                let h = heading + bend * f
                return CGPoint(x: start.x + cos(h) * length * f, y: start.y + sin(h) * length * f)
            }
            let nudge = CGPoint(x: (next() - 0.5) * 6, y: (next() - 0.5) * 6)
            a.append(points)
            c.append(points.map { p -> CGPoint in
                let d = p - centre
                return CGPoint(x: centre.x + d.x * cos(angle) - d.y * sin(angle) + 90 + nudge.x,
                               y: centre.y + d.x * sin(angle) + d.y * cos(angle) + 40 + nudge.y)
            })
        }
        return (a, c)
    }

    /// `gridKeys` as the engine reads them, each stroke in its colour.
    static func gridScene(strokes count: Int) -> (keyA: [Inbetween.Stroke], keyC: [Inbetween.Stroke]) {
        let (a, c) = gridKeys(count)
        func strokes(_ key: [[CGPoint]]) -> [Inbetween.Stroke] {
            key.enumerated().map { k, points in
                let rgb = gridColours[k % gridColours.count]
                return Inbetween.Stroke(points: points, colour: Inbetween.colourKey(red: rgb.red, green: rgb.green, blue: rgb.blue))
            }
        }
        return (strokes(a), strokes(c))
    }

    /// A key drawn half-way through the cube's turn (the artist's breakdown).
    static func cubeMiddleKey() -> [Inbetween.Stroke] {
        var rb = RNG(13)
        var mid: [Inbetween.Stroke] = []
        for l in cubeLines(0.5) { mid += sketch(l, Sketch(), &rb) }
        rb.shuffle(&mid)
        return mid
    }

    /// Each stroke takes the link colour of the truth line it was sketched from, if that line has one.
    static func coloured(_ d: [Inbetween.Stroke], truth: [[CGPoint]], colourOf: (Int) -> Int?) -> [Inbetween.Stroke] {
        d.map { s in
            var s = s
            func md(_ l: [CGPoint]) -> CGFloat { s.points.reduce(0) { acc, p in acc + l.map { Inbetween.dist($0, p) }.min()! } }
            let best = truth.indices.min { md(truth[$0]) < md(truth[$1]) }!
            if let k = colourOf(best) { s.colour = linkColours[k % linkColours.count] }
            return s
        }
    }

    /// The face with each eye in its own colour in both keys (§12 R3).
    static func faceColoured() -> Scene {
        var o = scene("face")
        let col: (Int) -> Int? = { [1: 0, 3: 1][$0] }
        o.keyA = coloured(o.keyA, truth: faceLines(0), colourOf: col)
        o.keyC = coloured(o.keyC, truth: faceLines(1), colourOf: col)
        return o
    }

    // MARK: - Scoring

    /// The sheet's in-betweens.
    static let sheetTs: [CGFloat] = [0.2, 0.4, 0.6, 0.8]

    /// Distance in px between what the engine drew and the truth, both ways, opacity-weighted: ink
    /// drawn where nothing should be is penalised, and so is truth with no ink near it.
    static func score(_ frame: [Inbetween.Engine.PlacedStroke], truth: [[CGPoint]]) -> CGFloat {
        let tp = truth.flatMap { Inbetween.resample($0, step: 2) }
        let tg = Inbetween.Grid(tp, cell: 8)
        var ink: [(CGPoint, CGFloat)] = []
        for st in frame {
            for (i, p) in st.points.enumerated() where st.opacity[i] > 0.02 { ink.append((p, st.opacity[i])) }
        }
        guard !ink.isEmpty else { return 999 }
        var wsum: CGFloat = 0, dsum: CGFloat = 0
        for (p, a) in ink { dsum += a * min(tg.nearest(p)?.distance ?? 100, 100); wsum += a }
        let ig = Inbetween.Grid(ink.filter { $0.1 > 0.25 }.map(\.0), cell: 8)
        var t2: CGFloat = 0
        for p in tp { t2 += min(ig.nearest(p)?.distance ?? 100, 100) }
        return (dsum / max(wsum, 1e-6) + t2 / CGFloat(tp.count)) / 2
    }

    /// The scene's score over the sheet's four in-betweens.
    static func meanScore(_ frame: (CGFloat) -> [Inbetween.Engine.PlacedStroke], truth: (CGFloat) -> [[CGPoint]]) -> CGFloat {
        sheetTs.map { score(frame($0), truth: truth($0)) }.reduce(0, +) / CGFloat(sheetTs.count)
    }

    /// Of the ink that shows at all (opacity > 0.15), the share drawn at half strength (below 0.85):
    /// what reads as faint or doubled (§12 R1's measure).
    static func faintShare(_ frame: [Inbetween.Engine.PlacedStroke]) -> CGFloat {
        var part: CGFloat = 0, visible: CGFloat = 0
        for st in frame where st.points.count > 1 {
            for i in 1..<st.points.count {
                let a = (st.opacity[i] + st.opacity[i - 1]) / 2, l = Inbetween.dist(st.points[i], st.points[i - 1])
                if a > 0.15 { visible += l; if a < 0.85 { part += l } }
            }
        }
        return part / max(visible, 1e-9)
    }
}
