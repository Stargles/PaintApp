import CoreGraphics
import Foundation

// The guide engine (docs/INTERPOLATION_V2.md §4.1 step 8, §12 R4): one stroke drawn from an object in
// key A to where it is in key C sets the object's path and, by how fast the pen moved, its easing.
// It attaches by geometry when Generate runs, never by stroke ids, and moves the guided pieces by one
// offset after the rigid-ink solve, so scrub cost is unchanged and everything else still comes from
// the keys (the ball still squashes, pieces the guide does not hold stay put).

extension Inbetween {

    /// A guide as the artist drew it: canvas points, and the stylus's timestamps (seconds) when kept.
    /// Hashable because the app keys a span on its guides (`InbetweenCache.Key`): a guide drawn or
    /// cleared is a different span.
    struct Guide: Hashable, Sendable {
        var points: [CGPoint]
        var times: [CGFloat]?

        init(points: [CGPoint], times: [CGFloat]? = nil) {
            self.points = points
            self.times = times
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(points.count)
            for p in points { hasher.combine(p.x); hasher.combine(p.y) }
            hasher.combine(times)
        }

        /// How far along the guide (0…1 of its arc length) the object is at `t`: `t` itself with no
        /// timestamps; otherwise where the pen was at that fraction of its drawing time, so where the
        /// pen went slowly the object lingers. Monotone, 0 at 0 and 1 at 1.
        func arcFraction(at t: CGFloat) -> CGFloat {
            guard let tm = times, tm.count == points.count, tm.count >= 2,
                  let first = tm.first, let last = tm.last, last > first else { return t }
            let arc = Inbetween.cumulativeArc(points)
            let L = max(arc[arc.count - 1], 1e-6)
            let want = first + t * (last - first)
            let i = min(max(tm.firstIndex { $0 >= want } ?? tm.count - 1, 1), tm.count - 1)
            let f = (want - tm[i - 1]) / max(tm[i] - tm[i - 1], 1e-9)
            return (arc[i - 1] + (arc[i] - arc[i - 1]) * min(max(f, 0), 1)) / L
        }
    }

    /// A guide attached to the drawing: which pieces it moves and where their centre is in each key.
    struct GuideAttachment: Equatable {
        let guide: Guide
        /// The pieces it moves: the object and everything drawn inside its box.
        let pieces: Set<Int>
        /// The matched samples of those pieces (indices into `RigidInk.a`).
        let samples: [Int]
        /// The pieces' centre in key A and in key C.
        let centreA: CGPoint, centreC: CGPoint
        private let arc: [CGFloat]

        /// Attach `guide` to the piece whose key-A box (of its matched samples) is the smallest holding
        /// the guide's start, else the piece of the matched sample nearest it; plus every piece drawn
        /// inside that box (a ball takes its highlight, a face its eyes). `nil` with no matched ink.
        init?(_ guide: Guide, samplesA: [CGPoint], samplesC: [CGPoint], pieceOfSample: [Int]) {
            guard guide.points.count >= 2, !samplesA.isEmpty else { return nil }
            let start = guide.points[0]
            var box: [Int: CGRect] = [:]
            for (i, p) in samplesA.enumerated() {
                let r = CGRect(origin: p, size: .zero)
                box[pieceOfSample[i]] = box[pieceOfSample[i]].map { $0.union(r) } ?? r
            }
            func area(_ r: CGRect) -> CGFloat { r.width * r.height }
            let byPiece = box.sorted { $0.key < $1.key }
            let holding = byPiece.filter { $0.value.insetBy(dx: -2, dy: -2).contains(start) }
            let piece = holding.min { area($0.value) < area($1.value) }?.key
                ?? pieceOfSample[samplesA.indices.min { Inbetween.dist(samplesA[$0], start) < Inbetween.dist(samplesA[$1], start) }!]
            let outer = box[piece]!
            let held = Set(byPiece.filter {
                $0.key == piece || (outer.contains(CGPoint(x: $0.value.midX, y: $0.value.midY)) && area($0.value) < area(outer))
            }.map(\.key))
            let mine = samplesA.indices.filter { held.contains(pieceOfSample[$0]) }
            pieces = held
            samples = mine
            centreA = Inbetween.centroid(mine.map { samplesA[$0] })
            centreC = Inbetween.centroid(mine.map { samplesC[$0] })
            self.guide = guide
            arc = Inbetween.cumulativeArc(guide.points)
        }

        /// The offset that puts the guided pieces' centre on the guide at `t`, given every matched
        /// sample's solved position at `t`. The guide's ends snap to the object's own centres in the two
        /// keys (a hand-drawn guide never starts or ends exactly on it), so the offset is zero at 0 and 1.
        func offset(at t: CGFloat, solved: [CGPoint]) -> CGPoint {
            let now = Inbetween.centroid(samples.map { solved[$0] })
            let f = guide.arcFraction(at: t)
            let onGuide = Inbetween.point(on: guide.points, arc: arc, at: f * max(arc[arc.count - 1], 1e-6))
            let snapped = onGuide + Inbetween.lerp(centreA - guide.points[0], centreC - guide.points[guide.points.count - 1], f)
            return snapped - now
        }
    }
}
