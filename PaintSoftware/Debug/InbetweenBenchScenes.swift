import CoreGraphics
import Foundation

/// **The rotating cube, the bending arm and the falling ball TODO 40's in-betweens are judged by**, as
/// hand-drawn polylines on a canvas of a given size (docs/INTERPOLATION_V2.md §7 steps 3 and 6). One
/// geometry for every consumer: `UITestSeeds.seedInbetweenIfRequested` (`-uiTestSeedInbetween
/// cube|arm|ball`, photographed by `InbetweenPicturesBench`, guided by `InterpolationGuideUITests`) turns
/// each polyline into a stroke, and the logic tier and `InbetweenScrubBench` feed the same points to the
/// engine, so they see exactly the drawing the pictures show.
///
/// Every edge is a sketchy polyline, as a hand would leave it, not a two-point segment.
enum InbetweenBenchScenes {

    /// The cube's three keys turn 30° each about its vertical axis; the arm's two keys bend the elbow
    /// by this much while the shoulder (and so the whole upper arm) holds.
    static let armBend: CGFloat = 1.4

    /// Each key's strokes (each stroke its sample positions), in time order; nil for an unknown scene.
    static func keys(_ scene: String, canvas size: CGSize) -> [[[CGPoint]]]? {
        switch scene {
        case "cube": return [0, CGFloat.pi / 6, .pi / 3].map { cube(turn: 0.25 + $0, canvas: size).map { hand($0, canvas: size) } }
        case "arm": return [0, armBend].map { arm(bend: $0, canvas: size).map { hand($0, canvas: size) } }
        case "ball": return [0, 1].map { ball(at: $0, canvas: size).map { hand($0, canvas: size) } }
        case "ballMoved", "ballTurned":
            let turn = scene == "ballTurned" ? ballTurn : 0
            return [0, 1].map { k in movedBall(key: k, turn: turn, canvas: size).map { hand($0, canvas: size, phase: CGFloat(k) * 1.7) } }
        case "smile": return [CGFloat(0.3), 0.7].map { faceForWarp(x: $0, canvas: size) }
        case "face": return [0, 1].map { face(turn: $0, canvas: size).map { hand($0, canvas: size) } }
        default: return ownerKeys(scene)
        }
    }

    static func faceForWarp(x: CGFloat, canvas size: CGSize) -> [[CGPoint]] {
        func point(_ dx: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: (x + dx) * size.width, y: y * size.height)
        }
        func circle(_ dx: CGFloat, _ y: CGFloat, _ r: CGFloat) -> [CGPoint] {
            (0...96).map { i in
                let angle = CGFloat(i) * .pi / 48
                return point(dx + r * cos(angle), y + r * sin(angle))
            }
        }
        let mouth = (-40...40).map { i in
            let t = CGFloat(i) / 40
            return point(t * 0.08, 0.35 - 0.02 * t * t)
        }
        return [circle(0, 0.31, 0.17), circle(-0.065, 0.265, 0.017),
                circle(0.065, 0.265, 0.017), mouth]
    }

    /// The scenes the in-between engine is judged by (docs/INTERPOLATION_V2.md §12 R8's acceptance set).
    static let names = ["ball", "ballMoved", "ballTurned", "cube", "arm", "face"]

    /// A hand's line through `points`: 3 samples per 1 % of the canvas, with a slight wobble across it
    /// (`phase` shifts the wobble, as a second drawing of the same line would).
    static func hand(_ points: [CGPoint], canvas size: CGSize, phase: CGFloat = 0) -> [CGPoint] {
        var samples: [CGPoint] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let length = max(1, hypot(b.x - a.x, b.y - a.y))
            let count = max(6, Int(hypot(b.x - a.x, b.y - a.y) / size.width * 300))
            for i in 0..<count {
                let f = CGFloat(i) / CGFloat(count)
                let wobble = sin(f * 7 + a.x + phase) * size.width * 0.0015
                samples.append(CGPoint(x: a.x + (b.x - a.x) * f - (b.y - a.y) / length * wobble,
                                       y: a.y + (b.y - a.y) * f + (b.x - a.x) / length * wobble))
            }
        }
        if let last = points.last { samples.append(last) }
        return samples
    }

    /// A unit cube about its centre, turned `angle` about the vertical, seen from slightly above: its
    /// twelve edges as two-point lines. In the top half of the paper, which the interpolate bar does
    /// not cover at fit zoom.
    static func cube(turn angle: CGFloat, canvas size: CGSize) -> [[CGPoint]] {
        let corners: [(CGFloat, CGFloat, CGFloat)] = [(-1, -1, -1), (1, -1, -1), (1, -1, 1), (-1, -1, 1),
                                                      (-1, 1, -1), (1, 1, -1), (1, 1, 1), (-1, 1, 1)]
        let tilt: CGFloat = 0.45
        let projected = corners.map { x, y, z -> CGPoint in
            let rx = x * cos(angle) + z * sin(angle), rz = -x * sin(angle) + z * cos(angle)
            let ry = y * cos(tilt) - rz * sin(tilt)
            return CGPoint(x: size.width * (0.5 + rx * 0.11), y: size.height * (0.24 + ry * 0.11))
        }
        let edges = [(0, 1), (1, 2), (2, 3), (3, 0), (4, 5), (5, 6), (6, 7), (7, 4), (0, 4), (1, 5), (2, 6), (3, 7)]
        return edges.map { [projected[$0.0], projected[$0.1]] }
    }

    /// Where the ball's centre is in key A (`t` 0) and key C (`t` 1), and on the straight path between.
    static func ballCentre(_ t: CGFloat, canvas size: CGSize) -> CGPoint {
        CGPoint(x: size.width * (0.22 + 0.44 * t), y: size.height * (0.16 + 0.20 * t))
    }

    /// A ball (outline and a highlight inside it) high on the left in key A, landed and squashed on the
    /// ground on the right in key C; the ground line does not move and the ball touches it only in C.
    static func ball(at t: CGFloat, canvas size: CGSize) -> [[CGPoint]] {
        let c = ballCentre(t, canvas: size), r = size.width * 0.055
        let rx = r * (1 + 0.38 * t), ry = r * (1 - 0.28 * t)
        let outline = (0...72).map { i -> CGPoint in
            let a = CGFloat(i) / 72 * 2 * .pi
            return CGPoint(x: c.x + rx * cos(a), y: c.y + ry * sin(a))
        }
        let shine = (0...12).map { i -> CGPoint in
            let a = 3.4 + 0.9 * CGFloat(i) / 12
            return CGPoint(x: c.x + 0.62 * rx * cos(a), y: c.y + 0.62 * ry * sin(a))
        }
        let groundY = ballCentre(1, canvas: size).y + r * 0.72
        let ground = [CGPoint(x: size.width * 0.08, y: groundY), CGPoint(x: size.width * 0.92, y: groundY)]
        return [outline, shine, ground]
    }

    /// How far `ballTurned` turns its ball between the keys (radians).
    static let ballTurn: CGFloat = 0.9

    /// **The ball moved, not squashed** (R8's acceptance scene): key C is the same ball further along
    /// and lower, drawn again by hand — its outline started elsewhere and run the other way, overshooting
    /// its start, a little larger, the highlight and a seam line placed a little differently — and turned
    /// by `turn` about its centre. The ground does not move and the ball never touches it.
    static func movedBall(key k: Int, turn: CGFloat, canvas size: CGSize) -> [[CGPoint]] {
        let t = CGFloat(k), c = ballCentre(t * 0.8, canvas: size), r = size.width * 0.055 * (1 + 0.03 * t)
        let start = t * 1.9, sweep: CGFloat = t == 0 ? 2 * .pi : -2.15 * .pi
        func at(_ a: CGFloat, _ f: CGFloat) -> CGPoint {
            CGPoint(x: c.x + f * r * cos(a + turn * t), y: c.y + f * r * sin(a + turn * t))
        }
        let outline = (0...72).map { at(start + sweep * CGFloat($0) / 72, 1) }
        let shine = (0...12).map { at(3.4 + 0.05 * t + (0.9 - 0.1 * t) * CGFloat($0) / 12, 0.62) }
        let seam = (0...16).map { i -> CGPoint in
            let u = CGFloat(i) / 16
            return at(0.35 + 1.9 * u, 0.8 - 0.3 * sin(.pi * u) + 0.02 * t)
        }
        let groundY = ballCentre(1, canvas: size).y + r * 0.72
        let ground = [CGPoint(x: size.width * 0.08, y: groundY), CGPoint(x: size.width * 0.92, y: groundY)]
        return [outline, shine, seam, ground]
    }

    /// **A head turning a little** (R8's acceptance scene, and the case the owner names: several
    /// features, and parts that turn out of view): the head outline, two eyes, a nose, a mouth and an
    /// ear. Between the keys the face turns to its right — the features slide across the head and the
    /// far eye narrows — and the left ear turns out of view while the right one turns in.
    static func face(turn k: Int, canvas size: CGSize) -> [[CGPoint]] {
        let t = CGFloat(k), w = size.width
        let c = CGPoint(x: w * (0.45 + 0.04 * t), y: size.height * 0.26), rx = w * 0.12, ry = w * 0.15
        let psi = -0.28 + 0.62 * t
        func sp(_ lam: CGFloat, _ beta: CGFloat) -> CGPoint {
            CGPoint(x: c.x + rx * cos(beta) * sin(lam + psi), y: c.y - ry * sin(beta))
        }
        var lines: [[CGPoint]] = [(0...64).map { i in
            let a = CGFloat(i) / 64 * 2 * .pi + 0.6 * t
            return CGPoint(x: c.x + rx * cos(a), y: c.y + ry * sin(a))
        }]
        for side: CGFloat in [-1, 1] {
            lines.append((0...20).map { i in
                let a = CGFloat(i) / 20 * 2 * .pi
                return sp(side * 0.42 + 0.13 * cos(a), 0.18 + 0.07 * sin(a))
            })
        }
        lines.append((0...8).map { sp(0.03 * CGFloat($0) / 8, 0.1 - 0.3 * CGFloat($0) / 8) })
        lines.append((0...12).map { i in sp(-0.3 + 0.6 * CGFloat(i) / 12, -0.42 - 0.07 * sin(.pi * CGFloat(i) / 12)) })
        let earSide: CGFloat = k == 0 ? -1 : 1
        let ear = CGPoint(x: c.x + earSide * rx, y: c.y)
        lines.append((0...12).map { i in
            let a = -1.2 + 2.4 * CGFloat(i) / 12
            return CGPoint(x: ear.x + earSide * w * 0.025 * cos(a), y: ear.y + w * 0.04 * sin(a))
        })
        return lines
    }

    /// **A guide for the ball, as a hand would draw it** (§12 R4): an arc up and over to the right, from
    /// near the ball's centre in key A to near where it lands in key C (each end misses by ~1 % of the
    /// canvas), `count` points, evenly spaced along the curve's parameter.
    static func ballGuide(canvas size: CGSize, count: Int = 40) -> [CGPoint] {
        let a = ballCentre(0, canvas: size) + CGPoint(x: size.width * 0.012, y: -size.width * 0.008)
        let c = ballCentre(1, canvas: size) + CGPoint(x: -size.width * 0.010, y: size.width * 0.009)
        let control = CGPoint(x: size.width * 0.62, y: size.height * 0.02)
        return (0..<count).map { i in
            let u = CGFloat(i) / CGFloat(count - 1)
            return a * ((1 - u) * (1 - u)) + control * (2 * u * (1 - u)) + c * (u * u)
        }
    }

    /// Shoulder, elbow, wrist and a three-finger hand, the elbow bent by `bend`: each side of the arm
    /// is one line from shoulder to wrist, each finger one line. At `bend` × t it is the arm's true
    /// in-between (the forearm turns rigidly about the elbow).
    static func arm(bend: CGFloat, canvas size: CGSize) -> [[CGPoint]] {
        let shoulder = CGPoint(x: size.width * 0.25, y: size.height * 0.12)
        let upper = size.width * 0.22, fore = size.width * 0.18, w = size.width * 0.03
        let a0: CGFloat = 0.15, a1 = a0 + bend
        let elbow = CGPoint(x: shoulder.x + upper * cos(a0), y: shoulder.y + upper * sin(a0))
        let wrist = CGPoint(x: elbow.x + fore * cos(a1), y: elbow.y + fore * sin(a1))
        func side(_ p: CGPoint, _ angle: CGFloat, _ s: CGFloat) -> CGPoint {
            CGPoint(x: p.x - sin(angle) * w * s, y: p.y + cos(angle) * w * s)
        }
        var lines = [[side(shoulder, a0, 1), side(elbow, a0, 1), side(elbow, a1, 1), side(wrist, a1, 0.8)],
                     [side(shoulder, a0, -1), side(elbow, a0, -1), side(elbow, a1, -1), side(wrist, a1, -0.8)]]
        for finger in [-0.35, 0.0, 0.35] as [CGFloat] {
            let base = side(wrist, a1, finger * 1.6)
            lines.append([base, CGPoint(x: base.x + cos(a1 + finger) * w * 2.2, y: base.y + sin(a1 + finger) * w * 2.2)])
        }
        return lines
    }
}
