import Foundation

nonisolated extension Engine3D {
    /// What a joint *is*, so rig solving, presets and graph groups work on any skeleton that carries roles
    /// (§3.4; Unity's humanoid mapping is the precedent). The mannequin's builder assigns them; an imported
    /// rig gets them from a name map or from the artist, once.
    enum JointRole: String, Codable, Sendable, CaseIterable {
        case hips, spine, chest, neck, head
        case shoulderL, upperArmL, lowerArmL, handL, upperLegL, lowerLegL, footL, toesL
        case shoulderR, upperArmR, lowerArmR, handR, upperLegR, lowerLegR, footR, toesR
        case thumbProximalL, thumbIntermediateL, thumbDistalL
        case indexProximalL, indexIntermediateL, indexDistalL
        case middleProximalL, middleIntermediateL, middleDistalL
        case ringProximalL, ringIntermediateL, ringDistalL
        case littleProximalL, littleIntermediateL, littleDistalL
        case thumbProximalR, thumbIntermediateR, thumbDistalR
        case indexProximalR, indexIntermediateR, indexDistalR
        case middleProximalR, middleIntermediateR, middleDistalR
        case ringProximalR, ringIntermediateR, ringDistalR
        case littleProximalR, littleIntermediateR, littleDistalR
    }

    /// A joint's rotation as three named angles in degrees (§2 ruling 10), each its own channel.
    /// In the joint's frame the bone runs along +Y: **Bend** turns about +X, **Side** about +Z and
    /// **Twist** about the bone itself, composed `Bend · Side · Twist` (twist applied first).
    struct JointAngles: Equatable, Codable, Sendable {
        var bend: Float = 0
        var side: Float = 0
        var twist: Float = 0

        static let zero = JointAngles()

        var rotation: Quat {
            Quat(axis: Vec3(1, 0, 0), degrees: bend) * Quat(axis: Vec3(0, 0, 1), degrees: side)
                * Quat(axis: Vec3(0, 1, 0), degrees: twist)
        }
    }

    /// One angle's allowed range. `free` is unlimited; `fixed` is the range 0…0 (a hinge's other axes).
    enum AxisLimit: Equatable, Codable, Sendable {
        case free
        case range(lower: Float, upper: Float)

        static let fixed = AxisLimit.range(lower: 0, upper: 0)

        func clamp(_ value: Float) -> Float {
            switch self {
            case .free: return value
            case .range(let lower, let upper): return min(max(value, lower), upper)
            }
        }

        var isFixed: Bool { self == .fixed }
    }

    /// A joint's box of limits (§2 ruling 10). A box is convex, so a clamped-tangent in-between of two
    /// legal poses stays legal.
    struct LimitBox: Equatable, Codable, Sendable {
        var bend: AxisLimit = .free
        var side: AxisLimit = .free
        var twist: AxisLimit = .free

        static let free = LimitBox()

        func clamp(_ a: JointAngles) -> JointAngles {
            JointAngles(bend: bend.clamp(a.bend), side: side.clamp(a.side), twist: twist.clamp(a.twist))
        }
    }

    struct Joint: Equatable, Codable, Sendable {
        /// Unique in its skeleton and stable: it names the joint's channels (`fig1.elbowR.bend`).
        var name: String
        /// An earlier joint's index, or nil for a root (child of the skeleton's node).
        var parent: Int?
        /// The joint's frame in its parent's at zero angles: the rest (bind) pose.
        var rest: RigidTransform
        var limits: LimitBox
        var role: JointRole?

        init(name: String, parent: Int?, rest: RigidTransform, limits: LimitBox = .free, role: JointRole? = nil) {
            self.name = name
            self.parent = parent
            self.rest = rest
            self.limits = limits
            self.role = role
        }
    }

    /// A tree of joints, parents before children. Forward kinematics only; rig solving over roles is
    /// `Rig` (E3).
    struct Skeleton: Equatable, Codable, Sendable {
        var joints: [Joint]

        /// Names are non-empty, carry no `.`, are not the reserved `root`, and are unique; each parent
        /// comes earlier; each role is used once.
        func validate() throws {
            var names = Set<String>(), roles = Set<JointRole>()
            for (i, joint) in joints.enumerated() {
                guard ChannelID.isValidComponent(joint.name), joint.name != ChannelID.placementComponent else {
                    throw EngineError.badJointName(joint.name)
                }
                guard names.insert(joint.name).inserted else { throw EngineError.duplicateJointName(joint.name) }
                if let p = joint.parent, !(0..<i).contains(p) { throw EngineError.jointParentOrder(joint.name) }
                if let role = joint.role, !roles.insert(role).inserted { throw EngineError.duplicateRole(role.rawValue) }
            }
        }

        func index(named name: String) -> Int? { joints.firstIndex { $0.name == name } }

        func index(of role: JointRole) -> Int? { joints.firstIndex { $0.role == role } }

        /// Each joint's transform in the skeleton node's space for `angles` (one per joint):
        /// `parent · rest · rotation(angles)`. Angles are taken as given; `clamped` applies the limits.
        func forwardKinematics(_ angles: [JointAngles]) -> [Mat4] {
            var model = [Mat4]()
            model.reserveCapacity(joints.count)
            for (i, joint) in joints.enumerated() {
                let local = joint.rest.matrix * angles[i].rotation.matrix
                model.append(joint.parent.map { model[$0] * local } ?? local)
            }
            return model
        }

        /// The bind pose's inverse transforms: the rest pose (all angles zero), inverted.
        var inverseBind: [Mat4] {
            forwardKinematics(Array(repeating: .zero, count: joints.count)).map(\.inverse)
        }

        func clamped(_ angles: [JointAngles]) -> [JointAngles] {
            zip(joints, angles).map { $0.limits.clamp($1) }
        }
    }

    /// A skeleton on a node, with its pose: one set of angles per joint.
    struct SkeletonInstance: Equatable, Codable, Sendable {
        var skeleton: Skeleton
        var pose: [JointAngles]

        init(skeleton: Skeleton, pose: [JointAngles]? = nil) {
            self.skeleton = skeleton
            self.pose = pose ?? Array(repeating: .zero, count: skeleton.joints.count)
        }
    }
}
