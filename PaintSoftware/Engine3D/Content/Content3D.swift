import Foundation

/// What every content builder shares (FIGURE_3D.md §3.1): joints laid out in a body's space and turned
/// into a skeleton, left and right sides mirrored, and smooth rigid parts gathered into one mesh. The
/// mannequin (`Content/Mannequin`) and the hand (`Content/Hand`) are built with it. Plain Swift over
/// `Foundation`, like the core.
nonisolated enum Content3D {}

nonisolated extension Content3D {
    typealias Vec3 = Engine3D.Vec3
    typealias Mat4 = Engine3D.Mat4

    enum Side: String, CaseIterable, Sendable {
        case left = "L", right = "R"

        /// +1 on the body's left (+X: a body faces +Z), −1 on its right.
        var sign: Float { self == .left ? 1 : -1 }
    }

    /// One joint of a layout: its place and frame in the body's space at rest, with its limits and role.
    /// `skeleton(_:)` turns a layout into an `Engine3D.Skeleton`.
    struct JointSpec {
        var name: String
        var parent: String?
        var frame: Mat4
        var limits: Engine3D.LimitBox
        var role: Engine3D.JointRole
        /// Where the bone ends: the child it points at, or the fingertip.
        var end: Vec3
    }

    /// A limit box from (lower, upper) degrees; nil is a fixed axis. `mirrored` negates Side and Twist:
    /// a right side is its left mirrored, so its Side and Twist run the other way.
    static func limits(_ bend: (Float, Float)?, _ side: (Float, Float)?, _ twist: (Float, Float)?,
                       mirrored: Bool = false) -> Engine3D.LimitBox {
        func axis(_ range: (Float, Float)?, _ flip: Bool) -> Engine3D.AxisLimit {
            guard let range else { return .fixed }
            return flip ? .range(lower: -range.1, upper: -range.0) : .range(lower: range.0, upper: range.1)
        }
        return Engine3D.LimitBox(bend: axis(bend, false), side: axis(side, mirrored), twist: axis(twist, mirrored))
    }

    /// The left side's angles as the right side's: Side and Twist run the other way there.
    static func mirror(_ a: Engine3D.JointAngles) -> Engine3D.JointAngles {
        Engine3D.JointAngles(bend: a.bend, side: -a.side, twist: -a.twist)
    }

    /// A layout's skeleton: each joint's rest is its frame in its parent's.
    static func skeleton(_ specs: [JointSpec]) -> Engine3D.Skeleton {
        var frames = [String: Mat4]()
        var index = [String: Int]()
        var joints = [Engine3D.Joint]()
        for (i, spec) in specs.enumerated() {
            let local = spec.parent.map { frames[$0]!.inverse * spec.frame } ?? spec.frame
            let rest = Engine3D.RigidTransform(translation: Vec3(local.c3.x, local.c3.y, local.c3.z), rotation: rotation(of: local))
            joints.append(Engine3D.Joint(name: spec.name, parent: spec.parent.map { index[$0]! }, rest: rest,
                                         limits: spec.limits, role: spec.role))
            frames[spec.name] = spec.frame
            index[spec.name] = i
        }
        return Engine3D.Skeleton(joints: joints)
    }

    /// A point of a lathe profile: height along the shape's axis and radius there. `crease` doubles the
    /// ring so the faces on either side keep their own normals (a cylinder's rim, a box's edge).
    struct ProfilePoint {
        var y: Float
        var r: Float
        var crease = false
    }

    /// Profiles of the closed shapes the looks are made of, each running from `y0` to `y1` along +Y.
    enum Profile {
        /// Round ends of radius `r0` and `r1` joined by a straight taper: a limb.
        static func capsule(_ y0: Float, _ y1: Float, _ r0: Float, _ r1: Float, capRings: Int = 5) -> [ProfilePoint] {
            let r0 = min(r0, (y1 - y0) / 2), r1 = min(r1, (y1 - y0) / 2)
            var points = [ProfilePoint]()
            for k in 0...capRings {
                let a = Float.pi / 2 * (Float(k) / Float(capRings) - 1)
                points.append(ProfilePoint(y: y0 + r0 + r0 * sin(a), r: r0 * cos(a)))
            }
            for k in 0...capRings {
                let a = Float.pi / 2 * Float(k) / Float(capRings)
                points.append(ProfilePoint(y: y1 - r1 + r1 * sin(a), r: r1 * cos(a)))
            }
            return points
        }

        /// A rounded solid of greatest radius `r`; `bulge` > 0 makes the upper end the fuller one (a
        /// skull, a rib cage), < 0 the lower (a pelvis).
        static func egg(_ y0: Float, _ y1: Float, _ r: Float, bulge: Float = 0, rings: Int = 16) -> [ProfilePoint] {
            (0...rings).map { k in
                let t = (1 - cos(Float.pi * Float(k) / Float(rings))) / 2
                return ProfilePoint(y: y0 + t * (y1 - y0), r: r * 2 * (t * (1 - t)).squareRoot() * (1 + bulge * (t - 0.5)))
            }
        }

        /// A limb with a muscle: radius `r0` at the bottom, `r1` at the top, swelling by `swell` × the
        /// larger radius around `at` (0…1 of the length) — a calf, a forearm, a thigh.
        static func muscle(_ y0: Float, _ y1: Float, _ r0: Float, _ r1: Float, swell: Float, at: Float,
                           rings: Int = 14) -> [ProfilePoint] {
            let caps = capsule(y0, y1, r0, r1)
            let half = caps.count / 2
            let a = caps[half - 1].y, b = caps[half].y
            var points = Array(caps[..<half])
            for k in 1..<rings {
                let t = Float(k) / Float(rings)
                let bump = exp(-pow((t - at) / 0.28, 2)) * swell * max(r0, r1)
                points.append(ProfilePoint(y: a + t * (b - a), r: caps[half - 1].r + t * (caps[half].r - caps[half - 1].r) + bump))
            }
            return points + caps[half...]
        }

        /// Flat ends with a hard rim: a cylinder, or a tapered drum.
        static func cylinder(_ y0: Float, _ y1: Float, _ r0: Float, _ r1: Float) -> [ProfilePoint] {
            [ProfilePoint(y: y0, r: 0), ProfilePoint(y: y0, r: r0, crease: true),
             ProfilePoint(y: y1, r: r1, crease: true), ProfilePoint(y: y1, r: 0)]
        }
    }

    /// A frame whose +Y runs along `y` and whose +Z leans toward `toward` (made perpendicular), placed at
    /// `origin`: a joint's frame, where a positive Bend turns the bone toward `toward`.
    static func frame(origin: Vec3, y: Vec3, toward: Vec3) -> Mat4 {
        let yAxis = Engine3D.normalize(y)
        let zAxis = Engine3D.normalize(toward - Engine3D.dot(toward, yAxis) * yAxis)
        let xAxis = Engine3D.cross(yAxis, zAxis)
        return Mat4(columns: (Engine3D.Vec4(xAxis.x, xAxis.y, xAxis.z, 0), Engine3D.Vec4(yAxis.x, yAxis.y, yAxis.z, 0),
                              Engine3D.Vec4(zAxis.x, zAxis.y, zAxis.z, 0), Engine3D.Vec4(origin.x, origin.y, origin.z, 1)))
    }

    /// A rotation matrix's quaternion (Shepperd's method).
    static func rotation(of m: Mat4) -> Engine3D.Quat {
        let (m00, m11, m22) = (m.c0.x, m.c1.y, m.c2.z)
        let trace = m00 + m11 + m22
        let q: Engine3D.Quat
        if trace > 0 {
            let s = (trace + 1).squareRoot() * 2
            q = Engine3D.Quat(x: (m.c1.z - m.c2.y) / s, y: (m.c2.x - m.c0.z) / s, z: (m.c0.y - m.c1.x) / s, w: s / 4)
        } else if m00 > m11 && m00 > m22 {
            let s = (1 + m00 - m11 - m22).squareRoot() * 2
            q = Engine3D.Quat(x: s / 4, y: (m.c1.x + m.c0.y) / s, z: (m.c2.x + m.c0.z) / s, w: (m.c1.z - m.c2.y) / s)
        } else if m11 > m22 {
            let s = (1 + m11 - m00 - m22).squareRoot() * 2
            q = Engine3D.Quat(x: (m.c1.x + m.c0.y) / s, y: s / 4, z: (m.c2.y + m.c1.z) / s, w: (m.c2.x - m.c0.z) / s)
        } else {
            let s = (1 + m22 - m00 - m11).squareRoot() * 2
            q = Engine3D.Quat(x: (m.c2.x + m.c0.z) / s, y: (m.c2.y + m.c1.z) / s, z: s / 4, w: (m.c0.y - m.c1.x) / s)
        }
        let n = (q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w).squareRoot()
        return Engine3D.Quat(x: q.x / n, y: q.y / n, z: q.z / n, w: q.w / n)
    }

    /// Gathers parts into one rigidly skinned mesh in the body node's space at the bind pose: every
    /// vertex of a part follows the one joint the part is on (§5.1).
    struct MeshBuilder {
        private(set) var positions = [Vec3]()
        private(set) var normals = [Vec3]()
        private(set) var indices = [UInt32]()
        private(set) var joints = [UInt16]()

        /// A solid of revolution about the frame's +Y with `profile`, its cross-section a superellipse
        /// (`squareness` 2 is an ellipse, larger is boxier) stretched by `aspect` along the frame's X and Z.
        /// Smooth normals, counter-clockwise outside.
        mutating func lathe(_ profile: [ProfilePoint], aspect: (x: Float, z: Float) = (1, 1), squareness: Float = 2,
                            segments: Int = 24, frame: Mat4, joint: Int) {
            let ring = (0..<segments).map { j -> (Float, Float) in
                let phi = 2 * Float.pi * Float(j) / Float(segments)
                let e = 2 / squareness
                func sp(_ v: Float) -> Float { v == 0 ? 0 : (v < 0 ? -1 : 1) * pow(abs(v), e) }
                return (aspect.x * sp(cos(phi)), aspect.z * sp(sin(phi)))
            }
            // Rings of local vertices; a pole (r = 0) is one vertex, a crease two rings.
            var local = [Vec3](), rings = [(below: [Int], above: [Int])]()
            for point in profile {
                if point.r == 0 {
                    local.append(Vec3(0, point.y, 0))
                    let pole = Array(repeating: local.count - 1, count: segments)
                    rings.append((pole, pole))
                    continue
                }
                func makeRing() -> [Int] {
                    ring.map { c in local.append(Vec3(c.0 * point.r, point.y, c.1 * point.r)); return local.count - 1 }
                }
                let first = makeRing()
                rings.append((first, point.crease ? makeRing() : first))
            }
            var faces = [(Int, Int, Int)]()
            for i in 0..<(rings.count - 1) {
                let lower = rings[i].above, upper = rings[i + 1].below
                for j in 0..<segments {
                    let k = (j + 1) % segments
                    let (p00, p01, p10, p11) = (lower[j], lower[k], upper[j], upper[k])
                    if p00 != p10 && p10 != p11 { faces.append((p00, p10, p11)) }
                    if p00 != p01 && p11 != p01 { faces.append((p00, p11, p01)) }
                }
            }
            var localNormals = [Vec3](repeating: .zero, count: local.count)
            for (a, b, c) in faces {
                let n = Engine3D.cross(local[b] - local[a], local[c] - local[a])
                localNormals[a] += n; localNormals[b] += n; localNormals[c] += n
            }
            append(local, localNormals, faces, frame: frame, joint: joint)
        }

        /// A box of half-extents `half` about `centre` in the frame, each face flat.
        mutating func box(centre: Vec3, half: Vec3, frame: Mat4, joint: Int) {
            var local = [Vec3](), localNormals = [Vec3](), faces = [(Int, Int, Int)]()
            let axes: [(n: Vec3, u: Vec3, v: Vec3)] = [
                (Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)), (Vec3(-1, 0, 0), Vec3(0, 0, 1), Vec3(0, 1, 0)),
                (Vec3(0, 1, 0), Vec3(0, 0, 1), Vec3(1, 0, 0)), (Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1)),
                (Vec3(0, 0, 1), Vec3(1, 0, 0), Vec3(0, 1, 0)), (Vec3(0, 0, -1), Vec3(0, 1, 0), Vec3(1, 0, 0)),
            ]
            for face in axes {
                let base = local.count
                for (su, sv) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                    local.append(centre + half * (face.n + su * face.u + sv * face.v))
                    localNormals.append(face.n)
                }
                faces += [(base, base + 1, base + 2), (base, base + 2, base + 3)]
            }
            append(local, localNormals, faces, frame: frame, joint: joint)
        }

        private mutating func append(_ local: [Vec3], _ localNormals: [Vec3], _ faces: [(Int, Int, Int)],
                                     frame: Mat4, joint: Int) {
            let base = UInt32(positions.count)
            positions += local.map(frame.transformPoint)
            normals += localNormals.map { Engine3D.normalize(frame.transformDirection($0)) }
            joints += Array(repeating: UInt16(joint), count: local.count)
            for (a, b, c) in faces { indices += [base + UInt32(a), base + UInt32(b), base + UInt32(c)] }
        }

        var mesh: Engine3D.Mesh {
            Engine3D.Mesh(positions: positions, normals: normals, indices: indices, skin: .rigid(joints: joints))
        }
    }

    /// Parts placed on a layout's joint frames, in units of `unit` metres (a body's head height), gathered
    /// by `builder` into one rigid mesh.
    struct PartBuilder {
        // Short names for the builders that extend this one in other files (the looks, the hand).
        typealias Vec3 = Engine3D.Vec3
        typealias Side = Content3D.Side
        typealias Profile = Content3D.Profile
        typealias ProfilePoint = Content3D.ProfilePoint

        let h: Float
        let specs: [String: (index: Int, spec: JointSpec)]
        var builder = MeshBuilder()

        init(_ layout: [JointSpec], unit: Float) {
            h = unit
            var specs = [String: (Int, JointSpec)]()
            for (i, spec) in layout.enumerated() { specs[spec.name] = (i, spec) }
            self.specs = specs
        }

        func index(_ joint: String) -> Int { specs[joint]!.index }
        func frame(_ joint: String) -> Mat4 { specs[joint]!.spec.frame }
        func origin(_ joint: String) -> Vec3 { frame(joint).transformPoint(.zero) }
        func end(_ joint: String) -> Vec3 { specs[joint]!.spec.end }
        private func axis(_ joint: String, _ k: Int) -> Vec3 {
            let c = [frame(joint).c0, frame(joint).c1, frame(joint).c2][k]
            return Vec3(c.x, c.y, c.z)
        }

        /// A tapered limb on `joint` from `a` to `b` (metres), its cross-section on the joint's axes.
        mutating func limb(_ joint: String, _ a: Vec3, _ b: Vec3, _ r0: Float, _ r1: Float,
                           muscle: (swell: Float, at: Float)? = nil, flatEnds: Bool = false, segments: Int = 24) {
            let length = Engine3D.length(b - a)
            let profile = flatEnds ? Profile.cylinder(0, length, r0 * h, r1 * h)
                : muscle.map { Profile.muscle(0, length, r0 * h, r1 * h, swell: $0.swell, at: $0.at) }
                ?? Profile.capsule(0, length, r0 * h, r1 * h)
            builder.lathe(profile, segments: segments, frame: Content3D.frame(origin: a, y: b - a, toward: axis(joint, 2)),
                          joint: index(joint))
        }

        /// A solid on `joint`'s own axes from `y0` to `y1` units along its bone, shifted `z` units toward
        /// its +Z: radius `r` across its X, `depth` across its Z.
        mutating func solid(_ joint: String, _ y0: Float, _ y1: Float, r: Float, depth: Float, z: Float = 0,
                            bulge: Float = 0, squareness: Float = 2) {
            builder.lathe(Profile.egg(y0 * h, y1 * h, r * h, bulge: bulge), aspect: (1, depth / r), squareness: squareness,
                          frame: frame(joint) * Mat4.translation(Vec3(0, 0, z * h)), joint: index(joint))
        }

        mutating func ball(_ joint: String, at centre: Vec3, _ r: Float) {
            builder.lathe(Profile.egg(-r * h, r * h, r * h, rings: 12), segments: 18,
                          frame: Mat4.translation(centre) * frame(joint).rotationOnly, joint: index(joint))
        }

        /// A box on `joint`'s axes: `centre` and `half` in units.
        mutating func block(_ joint: String, centre: Vec3, half: Vec3) {
            builder.box(centre: centre * h, half: half * h, frame: frame(joint), joint: index(joint))
        }

        /// A point `t` of the way from joint `a`'s origin to its bone's end.
        func along(_ joint: String, _ t: Float) -> Vec3 { origin(joint) + t * (end(joint) - origin(joint)) }

        /// The point on `joint`'s bone just clear of a ball of radius `r` (units) at its start (`from`) or
        /// at its end.
        func gap(_ joint: String, _ r: Float, from: Bool) -> Vec3 {
            let a = origin(joint), b = end(joint)
            let d = Engine3D.normalize(b - a) * (r * 0.75 * h)
            return from ? a + d : b - d
        }
    }
}

nonisolated fileprivate extension Engine3D.Mat4 {
    /// This matrix with its translation removed.
    var rotationOnly: Engine3D.Mat4 {
        Engine3D.Mat4(columns: (c0, c1, c2, Engine3D.Vec4(0, 0, 0, 1)))
    }
}
