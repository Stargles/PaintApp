import Foundation

nonisolated extension Engine3D.JointRole {
    /// A finger's joint: posed by the hand's presets and curl sliders, never by a dot of its own (§13 Q7).
    var isFinger: Bool {
        let raw = rawValue
        return raw.contains("Proximal") || raw.contains("Intermediate") || raw.contains("Distal")
    }
}

nonisolated extension Engine3D {
    /// **Posing with joint dots** (FIGURE_3D.md §5.3; owner Q5, Q6): which joints carry a dot, what a drag from each
    /// does, and the drag itself — the rig's solvers (`Rig`) driven by a point the finger moves, with pins held.
    /// General: it reads roles (§3.4) and the skeleton's tree, never a body, so the same dots pose an imported rig.
    enum Posing {
        /// What a drag from a dot does.
        enum Action: Equatable, Sendable {
            /// A hand or a foot: the limb follows by two-bone IK (closed form, the bend side kept).
            case limb(RoleChain)
            /// An elbow or a knee: the limb's plane swings about the shoulder–wrist (hip–ankle) line.
            case swivel(RoleChain)
            /// The chest dot (where the neck meets the chest) or the head: FABRIK through the spine, limits kept.
            case chain(RoleChain)
            /// The root (the pelvis): the whole figure moves, as far as every pin can still be reached.
            case moveRoot
            /// Any other joint: its bone turns so that the point the finger grabbed — the bone's far end, or for a
            /// joint at the end of a line the joint itself — follows the finger.
            case aim(Chain)
        }

        /// The joints that carry a dot: every joint but the fingers'.
        static func dots(_ skeleton: Skeleton) -> [Int] {
            skeleton.joints.indices.filter { skeleton.joints[$0].role?.isFinger != true }
        }

        /// The joint's first child, or nil for the end of a line.
        static func firstChild(of joint: Int, in skeleton: Skeleton) -> Int? {
            skeleton.joints.indices.first { skeleton.joints[$0].parent == joint }
        }

        /// What a drag from `joint`'s dot does, or nil when it has no dot or nothing it could turn.
        static func action(for joint: Int, in rig: Rig) -> Action? {
            let skeleton = rig.skeleton
            guard skeleton.joints.indices.contains(joint), dots(skeleton).contains(joint) else { return nil }
            if skeleton.joints[joint].parent == nil { return .moveRoot }
            for chain in RoleChain.allCases {
                guard let found = rig.chain(chain) else { continue }
                switch chain {
                case .armL, .armR, .legL, .legR:
                    if found.effector == joint { return .limb(chain) }
                    if found.joints.count == 2, found.joints[1] == joint { return .swivel(chain) }
                case .spine, .head:
                    if found.effector == joint { return .chain(chain) }
                }
            }
            if let child = firstChild(of: joint, in: skeleton), let chain = rig.chain(from: joint, to: child) {
                return .aim(chain)
            }
            if let parent = skeleton.joints[joint].parent, let chain = rig.chain(from: parent, to: joint) {
                return .aim(chain)
            }
            return nil
        }

        /// The limb a pin on `joint` holds — a hand or a foot (§5.3: *"a pinned hand or foot"*) — or nil.
        static func pinnedLimb(at joint: Int, in rig: Rig) -> RoleChain? {
            if case .limb(let chain) = action(for: joint, in: rig) { return chain }
            return nil
        }

        /// **One drag from a dot** (§5.3): made when the finger goes down, from the pose then; then each move of
        /// the finger answers a new placement and pose. Main never holds one — it lives in the live lane.
        struct Drag: Sendable {
            let rig: Rig
            let joint: Int
            let action: Action
            /// The node's placement and the pose when the drag began.
            let placement: Placement
            let start: [JointAngles]
            /// The pins that hold during this drag, in the space the placement lives in: every pinned limb except
            /// one the drag itself moves (a pin on the limb under the finger follows it, re-anchored next drag).
            let pins: [Pin]
            /// The point the finger moves, in the space the placement lives in: the dot, or the aimed bone's end.
            let grabbed: Vec3
            /// The last answer, so a limb keeps the bend side it went in on (§12 "IK pops").
            private(set) var pose: [JointAngles]
            /// Where the finger last put `grabbed`: a move shorter than `continuousStep` from it continues the last
            /// answer (`Rig.solve`'s `continuing`), a longer one is solved afresh.
            private var lastTarget: Vec3
            /// The longest move of the finger, in the placement's units (metres), that still continues the last
            /// answer. The owner's Dec 7 drag moved at most 0.09 a step; a target set across the body is ~0.9.
            static let continuousStep: Float = 0.25

            /// Nil when `joint` has no dot.
            init?(_ skeleton: Skeleton, placement: Placement, pose: [JointAngles], joint: Int,
                  pinned: Set<RoleChain>) {
                let rig = Rig(skeleton)
                guard let action = Posing.action(for: joint, in: rig) else { return nil }
                let start = skeleton.clamped(pose)
                let model = skeleton.forwardKinematics(start)
                let toWorld = placement.matrix
                let moved: [Int]
                switch action {
                case .limb(let chain), .swivel(let chain), .chain(let chain):
                    moved = rig.chain(chain).map { $0.joints + [$0.effector] } ?? []
                case .aim(let chain): moved = chain.joints + [chain.effector]
                case .moveRoot: moved = []
                }
                self.rig = rig
                self.joint = joint
                self.action = action
                self.placement = placement
                self.start = start
                self.pose = start
                pins = pinned.sorted { $0.rawValue < $1.rawValue }.compactMap { limb in
                    guard let chain = rig.chain(limb), !(chain.joints + [chain.effector]).contains(where: moved.contains)
                    else { return nil }
                    return Pin(chain: chain, point: toWorld.transformPoint(rig.effector(chain, start)))
                }
                if case .aim(let chain) = action {
                    grabbed = toWorld.transformPoint(rig.effector(chain, start))
                } else {
                    grabbed = toWorld.transformPoint(model[joint].transformPoint(.zero))
                }
                lastTarget = grabbed
            }

            /// The finger has carried the grabbed point by `delta` since the drag began (the space the placement
            /// lives in): the placement and pose that follow. Every angle inside its box; every pin held where it
            /// can be reached.
            mutating func moved(by delta: Vec3) -> (placement: Placement, pose: [JointAngles]) {
                let target = grabbed + delta
                let continuing = length(target - lastTarget) <= Self.continuousStep
                lastTarget = target
                if case .moveRoot = action {
                    let answer = rig.movingRoot(placement, to: placement.position + delta, pose: start, pins: pins)
                    pose = answer.pose
                    return answer
                }
                let toModel = placement.matrix.inverse
                let goal = toModel.transformPoint(target)
                var solved: [JointAngles]
                switch action {
                case .limb(let role), .chain(let role):
                    guard let chain = rig.chain(role) else { return (placement, pose) }
                    solved = rig.solve(chain, to: goal, from: pose, continuing: continuing)
                case .swivel(let role):
                    guard let chain = rig.chain(role) else { return (placement, pose) }
                    solved = rig.swivel(chain, toward: goal, from: pose)
                case .aim(let chain):
                    solved = rig.solve(chain, to: goal, from: pose, continuing: continuing)
                case .moveRoot:
                    solved = pose
                }
                if !pins.isEmpty {
                    solved = rig.solve(pins.map { Goal(chain: $0.chain, target: toModel.transformPoint($0.point)) },
                                       from: solved)
                }
                pose = solved
                return (placement, solved)
            }
        }
    }
}
