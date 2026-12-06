import Foundation

nonisolated extension Mannequin {
    typealias Vec3 = Engine3D.Vec3
    typealias Mat4 = Engine3D.Mat4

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

    /// Gathers parts into one rigidly skinned mesh in the figure node's space at the bind pose: every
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
}
