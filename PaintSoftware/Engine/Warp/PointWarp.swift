import CoreGraphics
import Foundation

/// **The vector half of the warp stage** (LIQUIFY.md §4): a map that moves points, and the region outside
/// which it moves none.
///
/// Liquify's field and Puppet's lattice are both this (PUPPET_WARP.md §3.4), so vector ink has one deform
/// path whichever feature bends it — `VectorWarp.mapping`. A conformer only moves points: it never adds or
/// removes ink (owner, Dec 4: *"A liquify should never add more data to a scene, because it just changes the
/// positions of stuff"*).
nonisolated protocol PointWarp {
    /// Where the point at `point` goes. The identity for every point outside `changedBounds`.
    func map(_ point: CGPoint) -> CGPoint
    /// The region whose points this map may move, in the same space as `map`'s input. Null when it moves
    /// nothing.
    var changedBounds: CGRect { get }
    /// True when the map moves no point at all — mapping through it returns the elements untouched.
    var isIdentity: Bool { get }
}

/// **Vector ink carried through a `PointWarp`** — strokes and fills move point by point: every stored sample,
/// control point and gradient end goes where the map sends it, and **no point is added** (owner, Dec 4). A
/// stroke or fill the map moves nowhere is returned as it was. Images, videos, streams and text are not ink and
/// stay where they are.
nonisolated enum VectorWarp {
    /// `elements` with every selected stroke and fill moved through `warp`.
    ///
    /// `warp` works in *shown* space. An element with an entry in `poses` is stored in its own rest space
    /// and shown through that pose, so its points are carried out through the pose, moved, and carried back
    /// — the element stays stored in rest space. `selectedIDs` nil means every element.
    static func mapping(_ elements: [VectorElement], through warp: PointWarp,
                        selectedIDs: Set<UUID>? = nil, poses: [UUID: PoseMap] = [:]) -> [VectorElement] {
        guard !warp.isIdentity else { return elements }
        let box = warp.changedBounds
        guard !box.isNull else { return elements }
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                       CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
        return elements.map { element in
            guard selectedIDs?.contains(element.id) ?? true else { return element }
            let pose = poses[element.id]
            let pulled = pose?.inverse.map { inverse in corners.map { inverse.applied(to: $0) ?? $0 } } ?? corners
            let active = pulled.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: CGSize(width: 0.001, height: 0.001))) }
            func move(_ points: [CGPoint]) -> [CGPoint] {
                points.map { point in
                    let shown = pose?.applied(to: point) ?? point
                    let moved = warp.map(shown)
                    return pose?.inverse?.applied(to: moved) ?? moved
                }
            }
            switch element {
            case .stroke(let stroke):
                let moved = VectorGeometryMap.stroke(stroke, by: move)
                guard moved.samples.positions != stroke.samples.positions
                        || moved.lattice?.samples.positions != stroke.lattice?.samples.positions else { return element }
                return .stroke(moved)
            case .fill(let fill):
                guard let path = fill.cgPath, path.boundingBoxOfPath.intersects(active) else { return element }
                let moved = VectorGeometryMap.fill(fill, keepingUnreachedCurves: true, by: move)
                guard moved.cgPath != path || moved.paint != fill.paint else { return element }
                return .fill(moved)
            case .image, .video, .stream, .text: return element
            }
        }
    }
}
