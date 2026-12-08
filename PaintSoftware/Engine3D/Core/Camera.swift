import Foundation

nonisolated extension Engine3D {
    /// The canvas the camera fills (§5.4): its frame *is* the canvas rectangle, in canvas points.
    struct CanvasSize: Hashable, Codable, Sendable {
        var width: Float
        var height: Float
    }

    /// A rectangle of the canvas in canvas points (origin top-left, y down) — a whole frame, a RENDER.md
    /// §3.8 strip or a viewport tile. The renderer draws exactly this window (§2 ruling 8).
    struct CanvasWindow: Equatable, Sendable {
        var x: Float, y: Float, width: Float, height: Float

        static func whole(_ canvas: CanvasSize) -> CanvasWindow {
            CanvasWindow(x: 0, y: 0, width: canvas.width, height: canvas.height)
        }
    }

    /// A camera as orbit numbers (§2 ruling 11), each a channel: a pivot it looks at, yaw, pitch and roll
    /// in degrees, a distance from the pivot and a 35 mm-equivalent lens. A camera's node is a root with
    /// the identity placement; these numbers are in world space.
    ///
    /// The lens is measured on the frame's **height** (a 24 mm film frame), so the vertical field is kept
    /// when the canvas is resized or padded (§5.4). An orthographic camera shows the same height at the
    /// pivot as the perspective one would, so switching keeps the subject's size.
    struct Camera: Hashable, Codable, Sendable {
        enum Projection: String, Codable, Sendable {
            case perspective, orthographic
        }

        var projection: Projection = .perspective
        var pivot: Vec3 = .zero
        /// Degrees about +Y; 0 looks from +Z toward −Z.
        var yaw: Float = 0
        /// Degrees; positive looks down from above.
        var pitch: Float = 0
        /// Degrees about the line of sight.
        var roll: Float = 0
        var distance: Float = 5
        /// Focal length in millimetres, 35 mm-equivalent on the frame's height.
        var lens: Float = 50

        /// Half the frame's height at unit distance: `tan(vertical field / 2)`.
        var halfHeightPerDistance: Float { 12 / lens }

        /// Near and far planes, scaled with the distance so depth precision follows the subject.
        var near: Float { distance / 100 }
        var far: Float { distance * 100 }

        /// The camera's frame in world space: its rotation, then its position on the orbit.
        var worldMatrix: Mat4 {
            let rotation = Quat.yawPitchRoll(yaw, -pitch, roll)
            return Mat4.translation(pivot + rotation.rotate(Vec3(0, 0, distance))) * rotation.matrix
        }

        var position: Vec3 { worldMatrix.transformPoint(.zero) }

        var viewMatrix: Mat4 { worldMatrix.inverse }

        /// The camera's turn as one rotation (its frame in world space, before the orbit's distance).
        var orientation: Quat { Quat.yawPitchRoll(yaw, -pitch, roll) }

        /// **The camera turned to `q`** about its pivot, its distance kept: `q` read back as yaw, pitch and roll —
        /// of the two readings every turn has (pitch within ±90°, or past it with yaw and roll half a turn round),
        /// the one nearest this camera's numbers, each moved by whole turns next to its own. So a view orbited
        /// over the top keeps numbers that change smoothly, and a keyed camera eases the short way.
        func oriented(_ q: Quat) -> Camera {
            let back = q.rotate(Vec3(0, 0, 1)), right = q.rotate(Vec3(1, 0, 0)), up = q.rotate(Vec3(0, 1, 0))
            let degrees: (Float) -> Float = { $0 * 180 / .pi }
            let pitchUp = degrees(asin(min(max(back.y, -1), 1)))
            var readings: [(yaw: Float, pitch: Float, roll: Float)]
            if (back.x * back.x + back.z * back.z).squareRoot() < 1e-4 {
                // Straight up or down: yaw and roll turn about one line; roll keeps its value.
                let level = q * Quat(axis: Vec3(0, 0, 1), degrees: -roll)
                let x = level.rotate(Vec3(1, 0, 0))
                readings = [(degrees(atan2(-x.z, x.x)), pitchUp, roll)]
            } else {
                let yaw = degrees(atan2(back.x, back.z)), turn = degrees(atan2(right.y, up.y))
                readings = [(yaw, pitchUp, turn), (yaw + 180, 180 - pitchUp, turn + 180)]
            }
            func near(_ angle: Float, _ to: Float) -> Float { angle + 360 * ((to - angle) / 360).rounded() }
            let best = readings.map { (near($0.yaw, yaw), near($0.pitch, pitch), near($0.roll, roll)) }
                .min { abs($0.0 - yaw) + abs($0.1 - pitch) + abs($0.2 - roll)
                    < abs($1.0 - yaw) + abs($1.1 - pitch) + abs($1.2 - roll) }!
            var c = self
            (c.yaw, c.pitch, c.roll) = best
            return c
        }

        /// The same framing of the pivot with another lens: the distance moves with the focal length so
        /// the subject keeps its size on screen (a dolly zoom, §5.4).
        func withLens(_ newLens: Float) -> Camera {
            var c = self
            c.distance = distance * newLens / lens
            c.lens = newLens
            return c
        }

        /// The view rectangle a canvas window covers: on the near plane for a perspective camera, at any
        /// depth for an orthographic one. Canvas (0, 0) is the frame's top-left.
        private func viewRect(_ window: CanvasWindow, canvas: CanvasSize) -> (l: Float, r: Float, b: Float, t: Float) {
            let halfH = halfHeightPerDistance * (projection == .perspective ? near : distance)
            let halfW = halfH * canvas.width / canvas.height
            let x = { (cx: Float) in -halfW + 2 * halfW * cx / canvas.width }
            let y = { (cy: Float) in halfH - 2 * halfH * cy / canvas.height }
            return (x(window.x), x(window.x + window.width), y(window.y + window.height), y(window.y))
        }

        /// Projection for one window of the canvas — an off-centre frustum — so tiles of a frame render
        /// with no seam: the window's edges map to clip x, y = ±1.
        func projectionMatrix(window: CanvasWindow, canvas: CanvasSize) -> Mat4 {
            let v = viewRect(window, canvas: canvas)
            switch projection {
            case .perspective:
                return .frustum(left: v.l, right: v.r, bottom: v.b, top: v.t, near: near, far: far)
            case .orthographic:
                return .orthographic(left: v.l, right: v.r, bottom: v.b, top: v.t, near: near, far: far)
            }
        }

        /// Where a world point lands on the canvas, in canvas points, with its 0…1 depth; nil when it is
        /// not in front of the camera.
        func project(_ point: Vec3, canvas: CanvasSize) -> (point: Vec2, depth: Float)? {
            project(point, window: .whole(canvas), canvas: canvas)
        }

        /// As `project`, through one window's projection (what a tile render does).
        func project(_ point: Vec3, window: CanvasWindow, canvas: CanvasSize) -> (point: Vec2, depth: Float)? {
            let clip = projectionMatrix(window: window, canvas: canvas) * viewMatrix * Vec4(point.x, point.y, point.z, 1)
            guard clip.w > 0 else { return nil }
            let ndc = Vec3(clip.x, clip.y, clip.z) / clip.w
            return (Vec2(window.x + (ndc.x + 1) / 2 * window.width, window.y + (1 - ndc.y) / 2 * window.height), ndc.z)
        }

        /// The ray from the eye through a canvas point (for picking, §5.3).
        func ray(through canvasPoint: Vec2, canvas: CanvasSize) -> Ray {
            let v = viewRect(.whole(canvas), canvas: canvas)
            let u = canvasPoint.x / canvas.width, w = canvasPoint.y / canvas.height
            let onRect = Vec3(v.l + (v.r - v.l) * u, v.t + (v.b - v.t) * w, -near)
            let world = worldMatrix
            switch projection {
            case .perspective:
                return Ray(origin: position, direction: normalize(world.transformDirection(onRect)))
            case .orthographic:
                return Ray(origin: world.transformPoint(onRect), direction: normalize(world.transformDirection(Vec3(0, 0, -1))))
            }
        }
    }
}
