import CoreGraphics
import Foundation

/// **The selection's outline carried by a Puppet bend** — the marching ants bend with the piece
/// (PUPPET_WARP.md §5).
///
/// The lattice covers the ink, not the loop drawn around it, and only its inked cells carry the bend
/// (§3.2), so the lattice's own map (`LatticeWarp`) leaves most of a loop where it was while the ink inside
/// it moves away. The outline is carried by the ink it surrounds instead: a point on an inked cell goes
/// where the lattice takes it; any other point moves by the inverse-distance blend of the displacements of
/// its `neighbours` nearest inked-cell vertices. Both are fixed at rest when the session's mesh is built,
/// so each bend costs one bilinear blend or one short weighted sum per outline point — lane work, never
/// main's (SCHEDULER.md rules 1–2).
///
/// The outline is densified at rest to half a cell, so a straight edge of a loop bends rather than staying
/// a chord between its two corners.
nonisolated struct LatticeOutline {
    /// How many inked-cell vertices a point off the ink is carried by.
    static let neighbours = 8
    /// The most points an outline is densified to; a longer loop takes a longer step instead.
    static let maximumPoints = 4096

    private struct Subpath {
        let range: Range<Int>
        let closed: Bool
    }

    private let subpaths: [Subpath]
    /// The densified outline at rest.
    let restPoints: [CGPoint]
    /// The points on inked cells, embedded in the rest lattice, and their slots in `restPoints`.
    private let onInk: LatticeEmbedding
    private let onInkSlots: [Int]
    /// The points off the ink: their slot, and the vertices that carry them with normalised weights.
    private let offInk: [(slot: Int, carriers: [(vertex: Int, weight: CGFloat)])]
    private let rest: Lattice

    init(_ path: CGPath, rest lattice: Lattice) {
        let rest = lattice.restConfiguration
        self.rest = rest
        let flattened = Self.densify(path, step: rest.restCellSize / 2)
        restPoints = flattened.points
        subpaths = flattened.subpaths

        let cells = rest.activeCells.isEmpty ? Set(0..<rest.cellCount) : rest.activeCells
        var inkedVertices = Set<Int>()
        for cell in cells {
            let (a, b, c, d) = rest.corners(ofCell: cell)
            inkedVertices.formUnion([a, b, c, d])
        }
        let carriers = inkedVertices.sorted().map { ($0, rest.restVertex(at: $0)) }

        let embedding = rest.embedInRest(restPoints)
        var onInk = LatticeEmbedding(), onInkSlots: [Int] = [], offInk: [(Int, [(Int, CGFloat)])] = []
        let bounds = rest.restBounds
        // A point this close to a vertex is that vertex's: the weight would otherwise divide by nothing.
        let floor = (rest.restCellSize * 1e-3) * (rest.restCellSize * 1e-3)
        for (slot, point) in restPoints.enumerated() {
            if bounds.contains(point), cells.contains(embedding.cellIndex[slot]) {
                onInk.cellIndex.append(embedding.cellIndex[slot])
                onInk.u.append(embedding.u[slot])
                onInk.v.append(embedding.v[slot])
                onInkSlots.append(slot)
                continue
            }
            var nearest: [(vertex: Int, distance: CGFloat)] = []
            for (vertex, at) in carriers {
                let d = (at.x - point.x) * (at.x - point.x) + (at.y - point.y) * (at.y - point.y)
                guard nearest.count < Self.neighbours || d < nearest[nearest.count - 1].distance else { continue }
                let index = nearest.firstIndex { $0.distance > d } ?? nearest.count
                nearest.insert((vertex, d), at: index)
                if nearest.count > Self.neighbours { nearest.removeLast() }
            }
            let weights = nearest.map { 1 / max($0.distance, floor) }
            let total = weights.reduce(0, +)
            guard total > 0 else { continue }
            offInk.append((slot, zip(nearest, weights).map { ($0.vertex, $1 / total) }))
        }
        self.onInk = onInk
        self.onInkSlots = onInkSlots
        self.offInk = offInk
    }

    /// The outline as `bent` carries it; `bent` shares the rest lattice's topology.
    func carried(by bent: Lattice) -> CGPath {
        precondition(rest.sharesTopology(with: bent), "a bend of another lattice")
        var points = restPoints
        for (slot, moved) in zip(onInkSlots, bent.warp(onInk)) { points[slot] = moved }
        for (slot, carriers) in offInk {
            var dx: CGFloat = 0, dy: CGFloat = 0
            for (vertex, weight) in carriers {
                let from = rest.restVertex(at: vertex), to = bent.vertices[vertex]
                dx += weight * (to.x - from.x)
                dy += weight * (to.y - from.y)
            }
            points[slot].x += dx
            points[slot].y += dy
        }
        let out = CGMutablePath()
        for subpath in subpaths where !subpath.range.isEmpty {
            out.move(to: points[subpath.range.lowerBound])
            for index in subpath.range.dropFirst() { out.addLine(to: points[index]) }
            if subpath.closed { out.closeSubpath() }
        }
        return out
    }

    // MARK: - Densifying

    /// `path` as polylines whose segments are at most `step` long (longer when the outline would pass
    /// `maximumPoints`), curves flattened, one range of points per subpath.
    private static func densify(_ path: CGPath, step requested: CGFloat) -> (points: [CGPoint], subpaths: [Subpath]) {
        // The first walk measures, the second places points: a long loop takes a longer step.
        var length: CGFloat = 0
        walk(path) { from, to in length += hypot(to.x - from.x, to.y - from.y) } onMove: { _ in } onClose: {}
        let step = max(requested, length / CGFloat(maximumPoints), 1e-3)

        var points: [CGPoint] = [], subpaths: [Subpath] = []
        var start = 0
        func finish(closed: Bool) {
            if points.count > start { subpaths.append(Subpath(range: start..<points.count, closed: closed)) }
            start = points.count
        }
        walk(path) { from, to in
            let n = max(Int((hypot(to.x - from.x, to.y - from.y) / step).rounded(.up)), 1)
            for i in 1...n {
                let t = CGFloat(i) / CGFloat(n)
                points.append(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            }
        } onMove: { point in
            finish(closed: false)
            points.append(point)
        } onClose: {
            finish(closed: true)
        }
        finish(closed: false)
        return (points, subpaths)
    }

    /// Walks `path` as straight pieces: lines as they are, curves flattened into sixteen chords each (the
    /// chords are densified again by the caller). The closing edge back to a subpath's start is a piece too.
    private static func walk(_ path: CGPath, onSegment: (CGPoint, CGPoint) -> Void,
                             onMove: (CGPoint) -> Void, onClose: () -> Void) {
        var current = CGPoint.zero, start = CGPoint.zero
        path.applyWithBlock { raw in
            let element = raw.pointee
            switch element.type {
            case .moveToPoint:
                current = element.points[0]
                start = current
                onMove(current)
            case .addLineToPoint:
                onSegment(current, element.points[0])
                current = element.points[0]
            case .addQuadCurveToPoint:
                let c = element.points[0], p = element.points[1], from = current
                for i in 1...16 {
                    let t = CGFloat(i) / 16, s = 1 - t
                    let q = CGPoint(x: s * s * from.x + 2 * s * t * c.x + t * t * p.x,
                                    y: s * s * from.y + 2 * s * t * c.y + t * t * p.y)
                    onSegment(current, q)
                    current = q
                }
            case .addCurveToPoint:
                let c1 = element.points[0], c2 = element.points[1], p = element.points[2], from = current
                for i in 1...16 {
                    let t = CGFloat(i) / 16, s = 1 - t
                    let a = s * s * s, b = 3 * s * s * t, c = 3 * s * t * t, d = t * t * t
                    let q = CGPoint(x: a * from.x + b * c1.x + c * c2.x + d * p.x,
                                    y: a * from.y + b * c1.y + c * c2.y + d * p.y)
                    onSegment(current, q)
                    current = q
                }
            case .closeSubpath:
                if current != start { onSegment(current, start) }
                current = start
                onClose()
            @unknown default:
                break
            }
        }
    }
}
