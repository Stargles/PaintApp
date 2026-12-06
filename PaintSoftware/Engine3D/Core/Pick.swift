import Foundation

nonisolated extension Engine3D {
    /// Which object or joint a touch is on (§5.3), answered in closed form with no GPU read-back.
    enum Pick {
        struct Hit: Equatable, Sendable {
            var node: NodeID
            /// Along the ray, in world units.
            var distance: Float
        }

        /// The nearest triangle the ray crosses, either face, testing each draw's bounds first.
        static func object(_ ray: Ray, in scene: RenderScene) -> Hit? {
            var best: Hit?
            for draw in scene.draws {
                guard let entry = intersect(ray, draw.bounds), entry < (best?.distance ?? .infinity) else { continue }
                var t = 0
                while t + 2 < draw.indices.count {
                    if let d = intersect(ray, draw.positions[Int(draw.indices[t])], draw.positions[Int(draw.indices[t + 1])],
                                         draw.positions[Int(draw.indices[t + 2])]), d < (best?.distance ?? .infinity) {
                        best = Hit(node: draw.node, distance: d)
                    }
                    t += 3
                }
            }
            return best
        }

        /// The joint whose projected centre is nearest `canvasPoint` within `reach` canvas points (a dot's
        /// reach); of two at the same spot, the nearer the camera.
        static func joint(near canvasPoint: Vec2, reach: Float, in posed: PosedScene,
                          canvas: CanvasSize) -> (node: NodeID, joint: Int)? {
            var best: (node: NodeID, joint: Int, distance: Float, depth: Float)?
            for (n, node) in posed.scene.nodes.enumerated() {
                guard let joints = posed.jointModel[n] else { continue }
                for j in joints.indices {
                    let centre = posed.jointWorld(node: n, joint: j).transformPoint(.zero)
                    guard let p = posed.camera.project(centre, canvas: canvas) else { continue }
                    let d = ((p.point - canvasPoint) * (p.point - canvasPoint)).sum().squareRoot()
                    guard d <= reach else { continue }
                    if best == nil || d < best!.distance || (d == best!.distance && p.depth < best!.depth) {
                        best = (node.id, j, d, p.depth)
                    }
                }
            }
            return best.map { ($0.node, $0.joint) }
        }

        /// Where the ray enters the box (0 if it starts inside), or nil if it misses (the slab method).
        static func intersect(_ ray: Ray, _ box: Bounds) -> Float? {
            guard !box.isEmpty else { return nil }
            var near: Float = 0, far = Float.infinity
            for k in 0..<3 {
                let o = ray.origin[k], d = ray.direction[k]
                if d == 0 {
                    guard o >= box.min[k], o <= box.max[k] else { return nil }
                    continue
                }
                var t0 = (box.min[k] - o) / d, t1 = (box.max[k] - o) / d
                if t0 > t1 { swap(&t0, &t1) }
                near = max(near, t0)
                far = min(far, t1)
                guard near <= far else { return nil }
            }
            return near
        }

        /// Where the ray crosses the triangle, or nil (Möller–Trumbore, either face).
        static func intersect(_ ray: Ray, _ a: Vec3, _ b: Vec3, _ c: Vec3) -> Float? {
            let e1 = b - a, e2 = c - a
            let p = cross(ray.direction, e2)
            let det = dot(e1, p)
            guard abs(det) > 1e-12 else { return nil }
            let s = ray.origin - a
            let u = dot(s, p) / det
            guard u >= 0, u <= 1 else { return nil }
            let q = cross(s, e1)
            let v = dot(ray.direction, q) / det
            guard v >= 0, u + v <= 1 else { return nil }
            let t = dot(e2, q) / det
            return t >= 0 ? t : nil
        }
    }
}
