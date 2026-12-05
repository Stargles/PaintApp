import CoreGraphics
import Foundation

/// **The rotating cube and the bending arm TODO 40's in-betweens are judged by**, as hand-drawn
/// polylines on a canvas of a given size (docs/INTERPOLATION_V2.md §7 step 3). One geometry for both
/// consumers: `UITestSeeds.seedInbetweenIfRequested` (`-uiTestSeedInbetween cube|arm`, photographed by
/// `InbetweenPicturesBench`) turns each polyline into a stroke, and `InbetweenEngineLogicTests` feeds
/// the same points to the engine, so the logic tier sees exactly the drawing the pictures show.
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
        default: return nil
        }
    }

    /// A hand's line through `points`: 3 samples per 1 % of the canvas, with a slight wobble across it.
    static func hand(_ points: [CGPoint], canvas size: CGSize) -> [CGPoint] {
        var samples: [CGPoint] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let length = max(1, hypot(b.x - a.x, b.y - a.y))
            let count = max(6, Int(hypot(b.x - a.x, b.y - a.y) / size.width * 300))
            for i in 0..<count {
                let f = CGFloat(i) / CGFloat(count)
                let wobble = sin(f * 7 + a.x) * size.width * 0.0015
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
