import Foundation

/// **The 3D engine** (FIGURE_3D.md §3). Everything in `Engine3D/Core` is plain Swift over `Foundation`
/// (§2 ruling 7): no UIKit, CoreGraphics, Metal, Vision or `simd`, so the core builds with any Swift
/// toolchain and a port is a translation. `Engine3DSeamLogicTests` scans the folder for that rule.
///
/// The engine knows scenes, nodes, meshes, materials, skeletons, skins, cameras, lights, channels and
/// renderers — never a figure, a hand or the paint app (§2 ruling 1). Its types live in this namespace
/// because the app is one module and SwiftUI already owns names such as `Scene`.
///
/// Conventions, fixed for every file:
/// - world space is right-handed, **+Y up**; a camera looks down its own −Z;
/// - angles that are channels (joint Bend/Side/Twist, placements, the camera, the sun) are **degrees**;
/// - canvas space is in canvas points, origin at the top-left, **y down**;
/// - clip-space depth runs 0 (near) … 1 (far).
nonisolated enum Engine3D {}

nonisolated extension Engine3D {
    typealias Vec2 = SIMD2<Float>
    typealias Vec3 = SIMD3<Float>
    typealias Vec4 = SIMD4<Float>

    static func dot(_ a: Vec3, _ b: Vec3) -> Float { (a * b).sum() }

    static func cross(_ a: Vec3, _ b: Vec3) -> Vec3 {
        Vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    static func length(_ v: Vec3) -> Float { dot(v, v).squareRoot() }

    /// `v` scaled to unit length; the zero vector stays zero rather than becoming NaN.
    static func normalize(_ v: Vec3) -> Vec3 {
        let l = length(v)
        return l > 0 ? v / l : .zero
    }

    static func radians(_ degrees: Float) -> Float { degrees * .pi / 180 }

    /// A rotation, as a unit quaternion (x, y, z the vector part, w the scalar part).
    struct Quat: Equatable, Codable, Sendable {
        var x: Float, y: Float, z: Float, w: Float

        static let identity = Quat(x: 0, y: 0, z: 0, w: 1)

        init(x: Float, y: Float, z: Float, w: Float) {
            self.x = x; self.y = y; self.z = z; self.w = w
        }

        /// A turn of `degrees` about `axis`, right-handed (counter-clockwise looking down the axis).
        init(axis: Vec3, degrees: Float) {
            let half = radians(degrees) / 2
            let a = normalize(axis) * sin(half)
            self.init(x: a.x, y: a.y, z: a.z, w: cos(half))
        }

        /// `a * b` turns by `b` first, then by `a`.
        static func * (a: Quat, b: Quat) -> Quat {
            Quat(x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
                 y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
                 z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
                 w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z)
        }

        var conjugate: Quat { Quat(x: -x, y: -y, z: -z, w: w) }

        func rotate(_ v: Vec3) -> Vec3 {
            let q = Vec3(x, y, z)
            let t = 2 * cross(q, v)
            return v + w * t + cross(q, t)
        }

        var matrix: Mat4 {
            let xx = x * x, yy = y * y, zz = z * z
            let xy = x * y, xz = x * z, yz = y * z, wx = w * x, wy = w * y, wz = w * z
            return Mat4(columns: (
                Vec4(1 - 2 * (yy + zz), 2 * (xy + wz), 2 * (xz - wy), 0),
                Vec4(2 * (xy - wz), 1 - 2 * (xx + zz), 2 * (yz + wx), 0),
                Vec4(2 * (xz + wy), 2 * (yz - wx), 1 - 2 * (xx + yy), 0),
                Vec4(0, 0, 0, 1)))
        }

        /// **This turn read back as `yawPitchRoll`** — of the two readings every turn has (pitch within ±90°, or past
        /// it with yaw and roll half a turn round), the one nearest `last`, each angle moved by whole turns next to its
        /// own; so numbers read off a turn that keeps going (an orbit over the top, a ring dragged round) change
        /// smoothly and a key eases the short way. Shared by the free view (`Camera.oriented`) and the gizmo's rings.
        func yawPitchRoll(nearest last: (yaw: Float, pitch: Float, roll: Float)) -> (yaw: Float, pitch: Float, roll: Float) {
            Quat.yawPitchRoll(right: rotate(Vec3(1, 0, 0)), up: rotate(Vec3(0, 1, 0)), back: rotate(Vec3(0, 0, 1)),
                              nearest: last)
        }

        /// As `yawPitchRoll(nearest:)`, for the turn whose frame's x, y and z axes are `right`, `up` and `back`.
        static func yawPitchRoll(right: Vec3, up: Vec3, back: Vec3,
                                 nearest last: (yaw: Float, pitch: Float, roll: Float)) -> (yaw: Float, pitch: Float, roll: Float) {
            let degrees: (Float) -> Float = { $0 * 180 / .pi }
            let pitch = degrees(asin(min(max(-back.y, -1), 1)))
            var readings: [(yaw: Float, pitch: Float, roll: Float)]
            if (back.x * back.x + back.z * back.z).squareRoot() < 1e-4 {
                // Straight up or down: yaw and roll turn about one line; roll keeps its value.
                let r = radians(last.roll)
                let x = right * cos(r) - up * sin(r)
                readings = [(degrees(atan2(-x.z, x.x)), pitch, last.roll)]
            } else {
                let yaw = degrees(atan2(back.x, back.z)), roll = degrees(atan2(right.y, up.y))
                readings = [(yaw, pitch, roll), (yaw + 180, 180 - pitch, roll + 180)]
            }
            func near(_ angle: Float, _ to: Float) -> Float { angle + 360 * ((to - angle) / 360).rounded() }
            return readings.map { (near($0.yaw, last.yaw), near($0.pitch, last.pitch), near($0.roll, last.roll)) }
                .min { abs($0.0 - last.yaw) + abs($0.1 - last.pitch) + abs($0.2 - last.roll)
                    < abs($1.0 - last.yaw) + abs($1.1 - last.pitch) + abs($1.2 - last.roll) }!
        }

        /// `Ry(yaw) · Rx(pitch) · Rz(roll)`: a vector is rolled about +Z first, then pitched about +X,
        /// then yawed about +Y.
        static func yawPitchRoll(_ yaw: Float, _ pitch: Float, _ roll: Float) -> Quat {
            Quat(axis: Vec3(0, 1, 0), degrees: yaw) * Quat(axis: Vec3(1, 0, 0), degrees: pitch)
                * Quat(axis: Vec3(0, 0, 1), degrees: roll)
        }
    }

    /// A 4×4 matrix, column-major, acting on column vectors (`m * v`).
    struct Mat4: Equatable, Sendable {
        var c0: Vec4, c1: Vec4, c2: Vec4, c3: Vec4

        static let identity = Mat4(columns: (Vec4(1, 0, 0, 0), Vec4(0, 1, 0, 0), Vec4(0, 0, 1, 0), Vec4(0, 0, 0, 1)))

        init(columns: (Vec4, Vec4, Vec4, Vec4)) {
            (c0, c1, c2, c3) = columns
        }

        /// Built from rows, the way the matrices are written on paper.
        init(rows r0: Vec4, _ r1: Vec4, _ r2: Vec4, _ r3: Vec4) {
            c0 = Vec4(r0.x, r1.x, r2.x, r3.x)
            c1 = Vec4(r0.y, r1.y, r2.y, r3.y)
            c2 = Vec4(r0.z, r1.z, r2.z, r3.z)
            c3 = Vec4(r0.w, r1.w, r2.w, r3.w)
        }

        static func translation(_ t: Vec3) -> Mat4 {
            Mat4(columns: (Vec4(1, 0, 0, 0), Vec4(0, 1, 0, 0), Vec4(0, 0, 1, 0), Vec4(t.x, t.y, t.z, 1)))
        }

        static func scale(_ s: Float) -> Mat4 {
            Mat4(columns: (Vec4(s, 0, 0, 0), Vec4(0, s, 0, 0), Vec4(0, 0, s, 0), Vec4(0, 0, 0, 1)))
        }

        static func * (m: Mat4, v: Vec4) -> Vec4 {
            m.c0 * v.x + m.c1 * v.y + m.c2 * v.z + m.c3 * v.w
        }

        static func * (a: Mat4, b: Mat4) -> Mat4 {
            Mat4(columns: (a * b.c0, a * b.c1, a * b.c2, a * b.c3))
        }

        func transformPoint(_ p: Vec3) -> Vec3 {
            let r = self * Vec4(p.x, p.y, p.z, 1)
            return Vec3(r.x, r.y, r.z)
        }

        func transformDirection(_ d: Vec3) -> Vec3 {
            let r = self * Vec4(d.x, d.y, d.z, 0)
            return Vec3(r.x, r.y, r.z)
        }

        /// The general inverse by cofactors; a singular matrix gives non-finite entries.
        var inverse: Mat4 {
            let m = [c0.x, c0.y, c0.z, c0.w, c1.x, c1.y, c1.z, c1.w,
                     c2.x, c2.y, c2.z, c2.w, c3.x, c3.y, c3.z, c3.w]
            var inv = [Float](repeating: 0, count: 16)
            inv[0] = m[5] * m[10] * m[15] - m[5] * m[11] * m[14] - m[9] * m[6] * m[15] + m[9] * m[7] * m[14] + m[13] * m[6] * m[11] - m[13] * m[7] * m[10]
            inv[4] = -m[4] * m[10] * m[15] + m[4] * m[11] * m[14] + m[8] * m[6] * m[15] - m[8] * m[7] * m[14] - m[12] * m[6] * m[11] + m[12] * m[7] * m[10]
            inv[8] = m[4] * m[9] * m[15] - m[4] * m[11] * m[13] - m[8] * m[5] * m[15] + m[8] * m[7] * m[13] + m[12] * m[5] * m[11] - m[12] * m[7] * m[9]
            inv[12] = -m[4] * m[9] * m[14] + m[4] * m[10] * m[13] + m[8] * m[5] * m[14] - m[8] * m[6] * m[13] - m[12] * m[5] * m[10] + m[12] * m[6] * m[9]
            inv[1] = -m[1] * m[10] * m[15] + m[1] * m[11] * m[14] + m[9] * m[2] * m[15] - m[9] * m[3] * m[14] - m[13] * m[2] * m[11] + m[13] * m[3] * m[10]
            inv[5] = m[0] * m[10] * m[15] - m[0] * m[11] * m[14] - m[8] * m[2] * m[15] + m[8] * m[3] * m[14] + m[12] * m[2] * m[11] - m[12] * m[3] * m[10]
            inv[9] = -m[0] * m[9] * m[15] + m[0] * m[11] * m[13] + m[8] * m[1] * m[15] - m[8] * m[3] * m[13] - m[12] * m[1] * m[11] + m[12] * m[3] * m[9]
            inv[13] = m[0] * m[9] * m[14] - m[0] * m[10] * m[13] - m[8] * m[1] * m[14] + m[8] * m[2] * m[13] + m[12] * m[1] * m[10] - m[12] * m[2] * m[9]
            inv[2] = m[1] * m[6] * m[15] - m[1] * m[7] * m[14] - m[5] * m[2] * m[15] + m[5] * m[3] * m[14] + m[13] * m[2] * m[7] - m[13] * m[3] * m[6]
            inv[6] = -m[0] * m[6] * m[15] + m[0] * m[7] * m[14] + m[4] * m[2] * m[15] - m[4] * m[3] * m[14] - m[12] * m[2] * m[7] + m[12] * m[3] * m[6]
            inv[10] = m[0] * m[5] * m[15] - m[0] * m[7] * m[13] - m[4] * m[1] * m[15] + m[4] * m[3] * m[13] + m[12] * m[1] * m[7] - m[12] * m[3] * m[5]
            inv[14] = -m[0] * m[5] * m[14] + m[0] * m[6] * m[13] + m[4] * m[1] * m[14] - m[4] * m[2] * m[13] - m[12] * m[1] * m[6] + m[12] * m[2] * m[5]
            inv[3] = -m[1] * m[6] * m[11] + m[1] * m[7] * m[10] + m[5] * m[2] * m[11] - m[5] * m[3] * m[10] - m[9] * m[2] * m[7] + m[9] * m[3] * m[6]
            inv[7] = m[0] * m[6] * m[11] - m[0] * m[7] * m[10] - m[4] * m[2] * m[11] + m[4] * m[3] * m[10] + m[8] * m[2] * m[7] - m[8] * m[3] * m[6]
            inv[11] = -m[0] * m[5] * m[11] + m[0] * m[7] * m[9] + m[4] * m[1] * m[11] - m[4] * m[3] * m[9] - m[8] * m[1] * m[7] + m[8] * m[3] * m[5]
            inv[15] = m[0] * m[5] * m[10] - m[0] * m[6] * m[9] - m[4] * m[1] * m[10] + m[4] * m[2] * m[9] + m[8] * m[1] * m[6] - m[8] * m[2] * m[5]
            let det = m[0] * inv[0] + m[1] * inv[4] + m[2] * inv[8] + m[3] * inv[12]
            let s = 1 / det
            return Mat4(columns: (Vec4(inv[0], inv[1], inv[2], inv[3]) * s, Vec4(inv[4], inv[5], inv[6], inv[7]) * s,
                                  Vec4(inv[8], inv[9], inv[10], inv[11]) * s, Vec4(inv[12], inv[13], inv[14], inv[15]) * s))
        }

        /// An off-centre perspective frustum on the near plane (view space looks down −Z). It maps the
        /// rectangle `left…right × bottom…top` at depth `near` to x, y ∈ −1…1 and depth `near…far` to 0…1.
        static func frustum(left l: Float, right r: Float, bottom b: Float, top t: Float, near n: Float, far f: Float) -> Mat4 {
            Mat4(rows: Vec4(2 * n / (r - l), 0, (r + l) / (r - l), 0),
                 Vec4(0, 2 * n / (t - b), (t + b) / (t - b), 0),
                 Vec4(0, 0, f / (n - f), n * f / (n - f)),
                 Vec4(0, 0, -1, 0))
        }

        /// The orthographic twin of `frustum`: `left…right × bottom…top` at any depth.
        static func orthographic(left l: Float, right r: Float, bottom b: Float, top t: Float, near n: Float, far f: Float) -> Mat4 {
            Mat4(rows: Vec4(2 / (r - l), 0, 0, -(r + l) / (r - l)),
                 Vec4(0, 2 / (t - b), 0, -(t + b) / (t - b)),
                 Vec4(0, 0, 1 / (n - f), n / (n - f)),
                 Vec4(0, 0, 0, 1))
        }
    }

    /// A rotation then a translation, with no scale: a joint's rest offset from its parent.
    struct RigidTransform: Equatable, Codable, Sendable {
        var translation: Vec3
        var rotation: Quat

        static let identity = RigidTransform(translation: .zero, rotation: .identity)

        var matrix: Mat4 { Mat4.translation(translation) * rotation.matrix }
    }

    /// Where a node sits in its parent: a position, a turn (yaw, pitch, roll in degrees, composed as
    /// `Quat.yawPitchRoll`) and a uniform scale. Every number is a channel (§2 ruling 11), so a turn is
    /// stored as three angles rather than a quaternion.
    struct Placement: Hashable, Codable, Sendable {
        var position: Vec3 = .zero
        var yaw: Float = 0
        var pitch: Float = 0
        var roll: Float = 0
        var scale: Float = 1

        static let identity = Placement()

        init(position: Vec3 = .zero, yaw: Float = 0, pitch: Float = 0, roll: Float = 0, scale: Float = 1) {
            self.position = position; self.yaw = yaw; self.pitch = pitch; self.roll = roll; self.scale = scale
        }

        /// The placement whose turn is `rotation`: its yaw, pitch and roll read off `Ry · Rx · Rz`.
        init(position: Vec3, rotation: Quat, scale: Float = 1) {
            let m = rotation.matrix
            let degrees: (Float) -> Float = { $0 * 180 / .pi }
            self.init(position: position, yaw: degrees(atan2(m.c2.x, m.c2.z)), pitch: degrees(asin(min(max(-m.c2.y, -1), 1))),
                      roll: degrees(atan2(m.c0.y, m.c1.y)), scale: scale)
        }

        var matrix: Mat4 {
            Mat4.translation(position) * Quat.yawPitchRoll(yaw, pitch, roll).matrix * Mat4.scale(scale)
        }
    }

    /// An axis-aligned box. `empty` is the identity of `union`.
    struct Bounds: Equatable, Sendable {
        var min: Vec3
        var max: Vec3

        static let empty = Bounds(min: Vec3(repeating: .infinity), max: Vec3(repeating: -.infinity))

        init(min: Vec3, max: Vec3) {
            self.min = min; self.max = max
        }

        init<S: Sequence>(points: S) where S.Element == Vec3 {
            var b = Bounds.empty
            for p in points {
                b.min = pointwiseMin(b.min, p)
                b.max = pointwiseMax(b.max, p)
            }
            self = b
        }

        var isEmpty: Bool { min.x > max.x || min.y > max.y || min.z > max.z }
    }

    /// A ray: `origin + t · direction`, `t ≥ 0`, with `direction` of unit length.
    struct Ray: Equatable, Sendable {
        var origin: Vec3
        var direction: Vec3

        func at(_ t: Float) -> Vec3 { origin + t * direction }
    }
}
