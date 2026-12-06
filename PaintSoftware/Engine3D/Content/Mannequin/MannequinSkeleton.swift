import Foundation

nonisolated extension Mannequin {
    /// Every joint of a body at rest — standing, arms down, palms in, thumbs forward, the figure facing +Z
    /// with its feet on y = 0 — parents first: 21 body joints and 15 a hand (§5.2), each with its role
    /// (§3.4) and limit box. A bone runs along its joint's +Y and a positive Bend turns it the way the
    /// body bends most: trunk, neck and limbs forward, knees back, ankles pointing the toes, toes up,
    /// clavicles up, wrists and fingers toward the palm. The right side is the left mirrored, so its Side
    /// and Twist run the other way (`mirrored`): a pose mirrors by negating them.
    static func layout(_ p: Proportions) -> [JointSpec] {
        let h = p.headHeight
        func v(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { Vec3(x, y, z) * h }
        let up = Vec3(0, 1, 0), down = Vec3(0, -1, 0), forward = Vec3(0, 0, 1), back = Vec3(0, 0, -1)
        let hipY = p.hipHeight, spineY = hipY + p.pelvisToSpine, chestY = spineY + p.spineToChest
        let neckY = chestY + p.chestToNeck, headY = neckY + p.neckToHead

        var specs = [JointSpec]()
        func add(_ name: String, _ parent: String?, at: Vec3, end: Vec3, toward: Vec3,
                 _ limits: Engine3D.LimitBox, _ role: String) {
            specs.append(JointSpec(name: name, parent: parent, frame: frame(origin: at, y: end - at, toward: toward),
                                   limits: limits, role: Engine3D.JointRole(rawValue: role)!, end: end))
        }
        // Tuned in E3 with pictures (§5.2): the lower back bends more and turns little, the chest turns
        // more; the neck and head each take half the neck's range.
        let lowerBack = limits((-25, 40), (-20, 20), (-10, 10)), upperBack = limits((-20, 30), (-20, 20), (-30, 30))
        let neck = limits((-30, 25), (-20, 20), (-40, 40))
        add(J.pelvis, nil, at: v(0, hipY + 0.1, 0), end: v(0, spineY, 0), toward: forward, .free, "hips")
        add(J.spine, J.pelvis, at: v(0, spineY, 0), end: v(0, chestY, 0), toward: forward, lowerBack, "spine")
        add(J.chest, J.spine, at: v(0, chestY, 0), end: v(0, neckY, 0), toward: forward, upperBack, "chest")
        add(J.neck, J.chest, at: v(0, neckY, 0), end: v(0, headY, 0), toward: forward, neck, "neck")
        add(J.head, J.neck, at: v(0, headY, 0), end: v(0, headY + Proportions.crownAboveHeadJoint, 0), toward: forward,
            neck, "head")

        for side in Side.allCases {
            let s = side.sign, m = side == .right, r = side.rawValue
            let shoulder = v(s * p.shoulderHalfWidth, neckY - p.shoulderDrop, 0)
            let elbow = shoulder - v(0, p.upperArm, 0), wrist = elbow - v(0, p.forearm, 0)
            add(J.clavicle(side), J.chest, at: v(s * 0.1, neckY - 0.12, 0.04), end: shoulder, toward: up,
                limits((-10, 30), (-20, 20), nil, mirrored: m), "shoulder" + r)
            add(J.shoulder(side), J.clavicle(side), at: shoulder, end: elbow, toward: forward,
                limits((-50, 180), (-45, 180), (-90, 90), mirrored: m), "upperArm" + r)
            add(J.elbow(side), J.shoulder(side), at: elbow, end: wrist, toward: forward,
                limits((0, 150), nil, (-90, 90), mirrored: m), "lowerArm" + r)
            let palmar = Vec3(-s, 0, 0)
            add(J.wrist(side), J.elbow(side), at: wrist, end: wrist - v(0, p.palm, 0), toward: palmar,
                limits((-70, 80), (-30, 20), nil, mirrored: m), "hand" + r)

            let phalanx = ["Proximal", "Intermediate", "Distal"]
            for finger in Finger.allCases {
                let l = finger.layout
                var at: Vec3, direction: Vec3, toward: Vec3, lengths: [Float], boxes: [Engine3D.LimitBox]
                if finger == .thumb {
                    at = wrist + v(-s * 0.3 * p.palmThickness, -p.palm * l.knuckle, l.across * p.palmWidth)
                    direction = Engine3D.normalize(Vec3(-s * 0.12, -0.88, 0.42))
                    toward = Vec3(-s * 0.8, 0, -0.6)
                    lengths = [0.55 * p.palm, 0.5 * p.finger * l.length, 0.4 * p.finger * l.length]
                    boxes = [limits((-20, 50), (-30, 30), nil, mirrored: m), limits((0, 60), nil, nil),
                             limits((-10, 80), nil, nil)]
                } else {
                    at = wrist + v(0, -p.palm * l.knuckle, l.across * p.palmWidth)
                    direction = down
                    toward = palmar
                    lengths = Finger.segments.map { $0 * p.finger * l.length }
                    boxes = [limits((-20, 90), (-20, 20), nil, mirrored: m), limits((0, 110), nil, nil),
                             limits((0, 80), nil, nil)]
                }
                for segment in 1...3 {
                    let end = at + direction * lengths[segment - 1] * h
                    add(J.finger(finger, segment, side), segment == 1 ? J.wrist(side) : J.finger(finger, segment - 1, side),
                        at: at, end: end, toward: toward, boxes[segment - 1], finger.rawValue + phalanx[segment - 1] + r)
                    at = end
                }
            }

            let hip = v(s * p.hipHalfWidth, hipY, 0)
            let knee = hip - v(0, p.thighShare * (hipY - p.ankleHeight), 0)
            let ankle = v(s * p.hipHalfWidth, p.ankleHeight, 0), toe = v(s * p.hipHalfWidth, 0.08, 0.52 * p.footLength)
            add(J.hip(side), J.pelvis, at: hip, end: knee, toward: forward,
                limits((-20, 120), (-30, 45), (-40, 45), mirrored: m), "upperLeg" + r)
            add(J.knee(side), J.hip(side), at: knee, end: ankle, toward: back, limits((0, 150), nil, nil), "lowerLeg" + r)
            add(J.ankle(side), J.knee(side), at: ankle, end: toe, toward: down,
                limits((-20, 50), (-20, 20), nil, mirrored: m), "foot" + r)
            add(J.toe(side), J.ankle(side), at: toe, end: toe + v(0, 0, 0.26 * p.footLength), toward: up,
                limits((-30, 60), nil, nil), "toes" + r)
        }
        return specs
    }

    /// A limit box from (lower, upper) degrees; nil is a fixed axis. `mirrored` negates Side and Twist.
    static func limits(_ bend: (Float, Float)?, _ side: (Float, Float)?, _ twist: (Float, Float)?,
                       mirrored: Bool = false) -> Engine3D.LimitBox {
        func axis(_ range: (Float, Float)?, _ flip: Bool) -> Engine3D.AxisLimit {
            guard let range else { return .fixed }
            return flip ? .range(lower: -range.1, upper: -range.0) : .range(lower: range.0, upper: range.1)
        }
        return Engine3D.LimitBox(bend: axis(bend, false), side: axis(side, mirrored), twist: axis(twist, mirrored))
    }

    /// The body's skeleton: each joint's rest is its frame in its parent's.
    static func skeleton(_ body: Body) -> Engine3D.Skeleton {
        let specs = layout(body.proportions)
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
}
