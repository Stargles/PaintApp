import CoreGraphics
import Foundation

/// **A figure's pose as numbers the bar and the dots edit** (FIGURE_3D.md §5.3, A3): the joint sliders (FK), the
/// pose presets, the hands' presets and curls, and Reset Pose — each a pure function of a `Scene3DFigure`, so a
/// logic test reaches every rule and the manager's one write per edit is one undo step. A drag's IK is the
/// engine's (`Engine3D.Posing.Drag`), solved on the live lane; its answer comes back through `posing(_:)`.
nonisolated extension Scene3DFigure {
    /// The figure's skeleton, built once per body for the process (a pure function of the body's numbers).
    var skeleton: Engine3D.Skeleton { Self.skeletons[body]! }

    static let skeletons: [Mannequin.Body: Engine3D.Skeleton] =
        Dictionary(uniqueKeysWithValues: Mannequin.Body.allCases.map { ($0, Mannequin.skeleton($0)) })

    /// The pose one angle set per joint, in the skeleton's order.
    var poseAngles: [Engine3D.JointAngles] { skeleton.joints.map { pose[$0.name] ?? .zero } }

    /// The figure with `angles` (the skeleton's order) and `placement`: a joint at rest is left out, as stored.
    func posing(_ angles: [Engine3D.JointAngles], placement: Engine3D.Placement) -> Scene3DFigure {
        var figure = self
        figure.placement = placement
        figure.pose = [:]
        for (joint, value) in zip(skeleton.joints, angles) where value != .zero { figure.pose[joint.name] = value }
        return figure
    }

    /// **A joint slider** (§5.3's exact angles): `joint` set to `angles`, clamped to its box. Nil for a name the
    /// skeleton does not have.
    func setting(_ joint: String, to angles: Engine3D.JointAngles) -> Scene3DFigure? {
        guard let index = skeleton.index(named: joint) else { return nil }
        let rig = Engine3D.Rig(skeleton)
        return posing(rig.setting(index, to: angles, in: poseAngles), placement: placement)
    }

    /// **A pose preset** (§5.3: stand, sit, walk, run, reach): every joint but the fingers takes the preset's angle
    /// (rest where it names none), the hands keep their shape, and the figure stands on the floor where it is
    /// (FIGURE_3D §2 ruling 14).
    func applying(_ preset: Mannequin.PosePreset) -> Scene3DFigure {
        let named = preset.angles
        var figure = self
        for joint in skeleton.joints where joint.role?.isFinger != true {
            figure.pose[joint.name] = named[joint.name] ?? .zero
            if figure.pose[joint.name] == .zero { figure.pose[joint.name] = nil }
        }
        figure.placement.position.y = 0
        return figure
    }

    /// **A hand preset** (§5.3: open, relaxed, fist, point, grip) on one hand, or both when `side` is nil.
    func applying(_ preset: Hand.Preset, to side: Content3D.Side?) -> Scene3DFigure {
        var figure = self
        let shape = Hand.Shape(preset)
        for s in side.map({ [$0] }) ?? Content3D.Side.allCases {
            for (joint, value) in shape.angles(s) { figure.pose[joint] = value == .zero ? nil : value }
        }
        return figure
    }

    /// The `side` hand's curl sliders as they stand, thumb first (Q7).
    func curls(_ side: Content3D.Side) -> [Float] {
        Hand.Finger.allCases.map { Hand.curl(of: $0, side, in: pose) }
    }

    /// **A curl slider** (Q7): one finger of one hand curled to `curl`, 0 open to 1 closed.
    func curling(_ finger: Hand.Finger, _ side: Content3D.Side, to curl: Float) -> Scene3DFigure {
        var figure = self
        figure.pose = Hand.curling(finger, side, to: curl, in: pose).filter { $0.value != .zero }
        return figure
    }

    /// **Reset Pose** (§5.3): the pose a new figure stands in (`defaultPose`), on the floor where it is (§2 ruling 14).
    func resettingPose() -> Scene3DFigure {
        var figure = self
        figure.pose = Self.defaultPose
        figure.placement.position.y = 0
        return figure
    }
}

/// **A joint as the bar shows it** (§5.3's sliders): its name, the angles it moves freely with their ranges, the limb
/// a pin on it holds (a hand or a foot) and, for a hand, its side (the curl sliders').
struct Scene3DJointInfo: Equatable {
    /// One slider: which angle, its range in degrees, and its value.
    struct Axis: Equatable {
        enum Name: String, CaseIterable { case bend = "Bend", side = "Side", twist = "Twist" }
        let name: Name
        let range: ClosedRange<Float>
        let value: Float
    }

    let joint: String
    let title: String
    let axes: [Axis]
    /// The limb a pin on this joint holds; nil when it cannot be pinned.
    let limb: Engine3D.RoleChain?
    /// The hand this joint is the wrist of, when it is one.
    let hand: Content3D.Side?

    /// Nil for a joint with no dot (a finger) or a name the figure's skeleton lacks.
    init?(_ joint: String, of figure: Scene3DFigure) {
        let skeleton = figure.skeleton
        guard let index = skeleton.index(named: joint), Engine3D.Posing.dots(skeleton).contains(index) else { return nil }
        let rig = Engine3D.Rig(skeleton), limits = skeleton.joints[index].limits
        let angles = figure.pose[joint] ?? .zero
        func axis(_ name: Axis.Name, _ limit: Engine3D.AxisLimit, _ value: Float) -> Axis? {
            switch limit {
            case .free: return Axis(name: name, range: -180 ... 180, value: value)
            case .range(let lower, let upper):
                return lower == upper ? nil : Axis(name: name, range: lower ... upper, value: value)
            }
        }
        self.joint = joint
        title = Self.title(joint)
        axes = [axis(.bend, limits.bend, angles.bend), axis(.side, limits.side, angles.side),
                axis(.twist, limits.twist, angles.twist)].compactMap { $0 }
        limb = Engine3D.Posing.pinnedLimb(at: index, in: rig)
        hand = Content3D.Side.allCases.first { Hand.wrist($0) == joint }
    }

    /// "Right elbow" from `elbowR`: the side spelled out, the joint's own word after it.
    static func title(_ joint: String) -> String {
        var stem = joint, side = ""
        if let last = joint.last, last == "L" || last == "R", joint.count > 1 {
            stem = String(joint.dropLast())
            side = last == "L" ? "Left " : "Right "
        }
        let word = ["wrist": "hand", "ankle": "foot", "pelvis": "hips", "spine": "lower back", "chest": "upper back"][stem]
            ?? stem
        let titled = side.isEmpty ? word.prefix(1).uppercased() + word.dropFirst() : side + word
        return titled
    }
}

/// **A joint dot on the canvas** (§5.3): where a joint of the selected figure lands in the free view, in canvas
/// points — drawn by the 3D view's chrome (never into the layer), landed with the picture it belongs to (rule 10).
struct Scene3DJointDot: Equatable {
    let joint: String
    let point: CGPoint
}

/// **A dot drag as main holds it** (§4.5): numbers only — which joint, where the finger went down and where it is
/// now, in canvas points — and a count of moves, so the lift can tell when the lane's answer is the last one.
struct Scene3DPoseDrag: Equatable {
    let id: UUID
    let joint: String
    let start: CGPoint
    var now: CGPoint
    var moves = 0
    var lifted = false
}

/// **What the live lane draws in place of the document's figure** while a gesture holds one (§4.5): a dot drag the
/// lane solves, or a figure main already holds (a slider or a curl under the finger — clamped numbers, no solve).
enum Scene3DHeldPose: Equatable {
    case drag(Scene3DPoseDrag)
    case figure(Scene3DFigure)
}
