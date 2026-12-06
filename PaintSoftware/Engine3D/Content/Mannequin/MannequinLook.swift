import Foundation

nonisolated extension Mannequin {
    /// What the figure is made of (owner question Q1). Every look is rigid parts on the same skeleton, so
    /// a pose, a preset or a pin works on all three alike.
    enum Look: String, CaseIterable, Sendable {
        /// An artist's wooden mannequin: separate smooth egg-shaped parts with round ball joints (§5.1).
        case wooden
        /// A smooth body: fuller, muscle-shaped parts that overlap, with no visible joints.
        case smooth
        /// Construction blocks: box head, chest and pelvis; cylinder limbs; ball joints.
        case blocks
    }

    /// The body's mesh in a look, in the figure node's space at rest, each part rigidly on its joint.
    static func mesh(_ body: Body, _ look: Look) -> Engine3D.Mesh {
        var parts = Parts(body.proportions)
        switch look {
        case .wooden: parts.wooden()
        case .smooth: parts.smooth()
        case .blocks: parts.blocks()
        }
        return parts.builder.mesh
    }

    /// The mesh's id: body, look and `geometryVersion`, so the picture identity names the geometry.
    static func meshID(_ body: Body, _ look: Look) -> Engine3D.MeshID {
        Engine3D.MeshID("mannequin.\(body.rawValue).\(look.rawValue).g\(geometryVersion)")
    }

    /// The part builders, in heads (`h` metres each), on the layout's joint frames.
    struct Parts {
        let p: Proportions
        let h: Float
        let specs: [String: (index: Int, spec: JointSpec)]
        var builder = MeshBuilder()

        init(_ p: Proportions) {
            self.p = p
            h = p.headHeight
            var specs = [String: (Int, JointSpec)]()
            for (i, spec) in layout(p).enumerated() { specs[spec.name] = (i, spec) }
            self.specs = specs
        }

        private func index(_ joint: String) -> Int { specs[joint]!.index }
        private func frame(_ joint: String) -> Mat4 { specs[joint]!.spec.frame }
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
            builder.lathe(profile, segments: segments, frame: Mannequin.frame(origin: a, y: b - a, toward: axis(joint, 2)),
                          joint: index(joint))
        }

        /// A solid on `joint`'s own axes from `y0` to `y1` heads along its bone, shifted `z` heads toward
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

        /// A box on `joint`'s axes: `centre` and `half` in heads.
        mutating func block(_ joint: String, centre: Vec3, half: Vec3) {
            builder.box(centre: centre * h, half: half * h, frame: frame(joint), joint: index(joint))
        }

        /// A point `t` of the way from joint `a`'s origin to its bone's end.
        func along(_ joint: String, _ t: Float) -> Vec3 { origin(joint) + t * (end(joint) - origin(joint)) }

        // MARK: Pieces every look shares

        /// The face mark (§5.1): a nose, so the head's turn reads.
        mutating func nose() {
            solid(J.head, 0.16, 0.42, r: 0.065, depth: 0.08, z: p.headDepth / 2 + 0.02)
        }

        /// Palm and fingers. `blocky` draws them as boxes.
        mutating func hands(blocky: Bool) {
            for side in Side.allCases {
                let wrist = J.wrist(side)
                if blocky {
                    block(wrist, centre: Vec3(0, p.palm / 2, 0), half: Vec3(p.palmWidth / 2, p.palm / 2, p.palmThickness / 2))
                } else {
                    let w = p.palmWidth / 2 * h, l = p.palm * h
                    builder.lathe([ProfilePoint(y: 0, r: 0), ProfilePoint(y: 0, r: 0.72 * w), ProfilePoint(y: 0.3 * l, r: w),
                                   ProfilePoint(y: 0.9 * l, r: w), ProfilePoint(y: 1.02 * l, r: 0.8 * w), ProfilePoint(y: 1.02 * l, r: 0)],
                                  aspect: (1, p.palmThickness / p.palmWidth), squareness: 4, frame: frame(wrist), joint: index(wrist))
                }
                for finger in Finger.allCases {
                    for segment in 1...3 {
                        let joint = J.finger(finger, segment, side)
                        let thick: Float = (finger == .thumb ? [1.55, 1.2, 1.05] : [1, 0.92, 0.84])[segment - 1]
                            * (finger == .little ? 0.86 : 1) * p.fingerRadius
                        if blocky {
                            let length = Engine3D.length(end(joint) - origin(joint)) / h
                            block(joint, centre: Vec3(0, length / 2, 0), half: Vec3(thick, length / 2 + thick * 0.3, thick))
                        } else {
                            limb(joint, origin(joint), end(joint), thick, thick * 0.92, segments: 10)
                        }
                    }
                }
            }
        }

        /// Heel-to-ball foot and the toes, flat underneath on y = 0.
        mutating func feet(blocky: Bool) {
            for side in Side.allCases {
                let ankle = J.ankle(side), toe = J.toe(side)
                let x = origin(ankle).x, heel = -0.22 * p.footLength * h, ball = origin(toe).z
                let halfWidth = 0.19 * p.footLength, halfHeight = 0.5 * p.ankleHeight
                let toeLength = Engine3D.length(end(toe) - origin(toe))
                if blocky {
                    builder.box(centre: Vec3(x, halfHeight * h, (heel + ball) / 2), half: Vec3(halfWidth * h, halfHeight * h, (ball - heel) / 2),
                                frame: .identity, joint: index(ankle))
                    builder.box(centre: Vec3(x, 0.3 * halfHeight * h, ball + toeLength / 2),
                                half: Vec3(halfWidth * 0.95 * h, 0.3 * halfHeight * h, toeLength / 2), frame: .identity, joint: index(toe))
                } else {
                    let w = halfWidth * h
                    builder.lathe(Profile.capsule(0, ball - heel + 0.04 * h, 0.75 * w, w), aspect: (1, halfHeight / halfWidth),
                                  squareness: 2.6, frame: Mannequin.frame(origin: Vec3(x, halfHeight * h, heel), y: Vec3(0, 0, 1),
                                                                         toward: Vec3(0, 1, 0)), joint: index(ankle))
                    builder.lathe(Profile.capsule(0, toeLength, 0.95 * w, 0.8 * w), aspect: (1, 0.55 * halfHeight / halfWidth),
                                  squareness: 2.6, frame: Mannequin.frame(origin: Vec3(x, 0.55 * halfHeight * h, ball), y: Vec3(0, 0, 1),
                                                                         toward: Vec3(0, 1, 0)), joint: index(toe))
                }
            }
        }

        // MARK: The looks

        mutating func wooden() {
            let crown = Proportions.crownAboveHeadJoint
            solid(J.head, -0.2, crown, r: p.headWidth / 2, depth: p.headDepth / 2, z: 0.04, bulge: 0.35)
            nose()
            limb(J.neck, origin(J.neck) - Vec3(0, 0.08 * h, 0), origin(J.head) + Vec3(0, 0.12 * h, 0), p.neckRadius, p.neckRadius * 0.9)
            solid(J.chest, -0.08, p.chestToNeck - 0.02, r: p.chestHalfWidth, depth: p.chestDepth, bulge: 0.45, squareness: 2.4)
            solid(J.spine, -0.12, p.spineToChest + 0.1, r: p.waistHalfWidth * 0.92, depth: p.waistDepth * 0.92)
            solid(J.pelvis, -0.45, p.pelvisToSpine - 0.12, r: p.pelvisHalfWidth, depth: p.pelvisDepth, bulge: -0.35, squareness: 2.3)
            for side in Side.allCases {
                let (shoulder, elbow, wrist) = (J.shoulder(side), J.elbow(side), J.wrist(side))
                let (hip, knee, ankle) = (J.hip(side), J.knee(side), J.ankle(side))
                let balls = (shoulder: p.upperArmRadius.0 * 1.12, elbow: p.forearmRadius.0 * 1.02, wrist: p.forearmRadius.1 * 1.0,
                             hip: p.thighRadius.0 * 0.85, knee: p.shinRadius.0 * 1.05, ankle: p.shinRadius.1 * 1.15)
                ball(shoulder, at: origin(shoulder), balls.shoulder)
                limb(shoulder, gap(shoulder, balls.shoulder, from: true), gap(shoulder, balls.elbow, from: false),
                     p.upperArmRadius.0, p.upperArmRadius.1)
                ball(elbow, at: origin(elbow), balls.elbow)
                limb(elbow, gap(elbow, balls.elbow, from: true), gap(elbow, balls.wrist, from: false),
                     p.forearmRadius.0, p.forearmRadius.1)
                ball(wrist, at: origin(wrist), balls.wrist)
                ball(hip, at: origin(hip), balls.hip)
                limb(hip, gap(hip, balls.hip, from: true), gap(hip, balls.knee, from: false), p.thighRadius.0, p.thighRadius.1)
                ball(knee, at: origin(knee), balls.knee)
                limb(knee, gap(knee, balls.knee, from: true), gap(knee, balls.ankle * 0.6, from: false),
                     p.shinRadius.0, p.shinRadius.1)
                ball(ankle, at: origin(ankle), balls.ankle)
            }
            hands(blocky: false)
            feet(blocky: false)
        }

        mutating func smooth() {
            let crown = Proportions.crownAboveHeadJoint
            solid(J.head, -0.2, crown, r: p.headWidth / 2, depth: p.headDepth / 2, z: 0.04, bulge: 0.3)
            nose()
            limb(J.neck, origin(J.neck) - Vec3(0, 0.3 * h, 0), origin(J.head) + Vec3(0, 0.15 * h, 0), p.neckRadius * 1.3, p.neckRadius)
            solid(J.chest, -0.25, p.chestToNeck + 0.02, r: p.chestHalfWidth * 1.04, depth: p.chestDepth, bulge: 0.35, squareness: 2.2)
            solid(J.spine, -0.35, p.spineToChest + 0.35, r: p.waistHalfWidth, depth: p.waistDepth)
            solid(J.pelvis, -0.5, p.pelvisToSpine - 0.05, r: p.pelvisHalfWidth * 1.03, depth: p.pelvisDepth * 1.05, bulge: -0.3,
                  squareness: 2.2)
            for side in Side.allCases {
                let (shoulder, elbow, wrist) = (J.shoulder(side), J.elbow(side), J.wrist(side))
                let (hip, knee, ankle) = (J.hip(side), J.knee(side), J.ankle(side))
                solid(shoulder, -0.16, 0.6, r: p.upperArmRadius.0 * 1.22, depth: p.upperArmRadius.0 * 1.15)
                limb(shoulder, origin(shoulder), origin(elbow), p.upperArmRadius.0, p.upperArmRadius.1, muscle: (0.12, 0.4))
                ball(elbow, at: origin(elbow), (p.upperArmRadius.1 + p.forearmRadius.0) / 2)
                limb(elbow, origin(elbow), origin(wrist), p.forearmRadius.0, p.forearmRadius.1, muscle: (0.22, 0.22))
                ball(wrist, at: origin(wrist), p.forearmRadius.1)
                limb(hip, origin(hip) + Vec3(0, 0.22 * h, 0), origin(knee), p.thighRadius.0 * 1.05, p.thighRadius.1, muscle: (0.08, 0.3))
                ball(knee, at: origin(knee), (p.thighRadius.1 + p.shinRadius.0) / 2)
                limb(knee, origin(knee), origin(ankle), p.shinRadius.0, p.shinRadius.1, muscle: (0.32, 0.28))
                ball(ankle, at: origin(ankle), p.shinRadius.1 * 1.05)
            }
            hands(blocky: false)
            feet(blocky: false)
        }

        mutating func blocks() {
            let crown = Proportions.crownAboveHeadJoint
            block(J.head, centre: Vec3(0, (crown - 0.2) / 2, 0.03), half: Vec3(p.headWidth / 2, (crown + 0.2) / 2, p.headDepth / 2))
            block(J.head, centre: Vec3(0, 0.3, p.headDepth / 2 + 0.02), half: Vec3(0.05, 0.11, 0.05))
            limb(J.neck, origin(J.neck) - Vec3(0, 0.1 * h, 0), origin(J.head) + Vec3(0, 0.1 * h, 0), p.neckRadius, p.neckRadius,
                 flatEnds: true)
            block(J.chest, centre: Vec3(0, p.chestToNeck / 2 - 0.02, 0), half: Vec3(p.chestHalfWidth, p.chestToNeck / 2 + 0.04, p.chestDepth))
            block(J.spine, centre: Vec3(0, p.spineToChest / 2, 0), half: Vec3(p.waistHalfWidth * 0.85, p.spineToChest / 2 + 0.05, p.waistDepth * 0.85))
            let pelvisTop = p.pelvisToSpine - 0.12
            block(J.pelvis, centre: Vec3(0, (pelvisTop - 0.42) / 2, 0), half: Vec3(p.pelvisHalfWidth, (pelvisTop + 0.42) / 2, p.pelvisDepth))
            for side in Side.allCases {
                let (shoulder, elbow, wrist) = (J.shoulder(side), J.elbow(side), J.wrist(side))
                let (hip, knee, ankle) = (J.hip(side), J.knee(side), J.ankle(side))
                ball(shoulder, at: origin(shoulder), p.upperArmRadius.0)
                limb(shoulder, origin(shoulder), origin(elbow), p.upperArmRadius.0, p.upperArmRadius.1, flatEnds: true)
                ball(elbow, at: origin(elbow), p.upperArmRadius.1)
                limb(elbow, origin(elbow), origin(wrist), p.forearmRadius.0, p.forearmRadius.1, flatEnds: true)
                ball(wrist, at: origin(wrist), p.forearmRadius.1)
                ball(hip, at: origin(hip), p.thighRadius.0)
                limb(hip, origin(hip), origin(knee), p.thighRadius.0, p.thighRadius.1, flatEnds: true)
                ball(knee, at: origin(knee), p.thighRadius.1)
                limb(knee, origin(knee), origin(ankle), p.shinRadius.0, p.shinRadius.1, flatEnds: true)
                ball(ankle, at: origin(ankle), p.shinRadius.1)
            }
            hands(blocky: true)
            feet(blocky: true)
        }

        /// The point on `joint`'s bone just clear of a ball of radius `r` (heads) at its start (`from`) or
        /// at its end.
        private func gap(_ joint: String, _ r: Float, from: Bool) -> Vec3 {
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
