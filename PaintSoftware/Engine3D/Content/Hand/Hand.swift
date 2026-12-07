import Foundation

/// **The hand** (FIGURE_3D.md §8, H1): a wrist and five fingers of three joints — 16 joints, each with its
/// role and limit box — a palm and finger segments as one rigid mesh, and the preset shapes with a curl
/// slider a finger (owner, Q7 option 1). The figure's two hands are built by it (`Mannequin.layout`,
/// `Mannequin.mesh`), and so is a hand standing on its own in a 3D layer (§8's hand from a photo, Q12):
/// one hand, two users.
///
/// At rest the hand hangs down −Y from its wrist, the palm toward the body's middle (−X for a left hand,
/// +X for a right) and the thumb forward (+Z), as a standing body's hands do. A positive Bend curls a
/// finger toward the palm; the right hand is the left mirrored (`Content3D.mirror`).
nonisolated enum Hand {
    typealias Vec3 = Engine3D.Vec3
    typealias Side = Content3D.Side
    typealias Angles = Engine3D.JointAngles

    /// Bumped whenever the hand's triangles change: a standalone hand's mesh id carries it. The figure's
    /// hands are the same parts, so such a change moves the mannequin's mesh bytes too, and
    /// `MannequinLogicTests` asks for `Mannequin.geometryVersion` to be bumped with it.
    static let geometryVersion = 2
}

nonisolated extension Hand {
    /// The fingers, thumb first, and how each sits across the palm.
    enum Finger: String, CaseIterable, Sendable {
        case thumb, index, middle, ring, little

        /// Across the palm toward the thumb (+) in palm widths, the knuckle's distance down the palm, and
        /// the finger's length, both as a share of the hand's `palm` and `finger`. The thumb's "knuckle" is
        /// its root by the wrist, inside the palm's thumb side, and its segments are `thumbSegments`.
        var layout: (across: Float, knuckle: Float, length: Float) {
            switch self {
            case .thumb: return (0.42, 0.1, 1)
            case .index: return (0.375, 0.97, 0.93)
            case .middle: return (0.125, 1, 1)
            case .ring: return (-0.125, 0.97, 0.95)
            case .little: return (-0.375, 0.9, 0.76)
            }
        }

        /// Each segment's share of the finger: proximal, intermediate, distal.
        static let segments: [Float] = [0.45, 0.3, 0.25]

        /// The thumb's metacarpal and two phalanges as shares of the palm (a Loomis hand): laid along the
        /// palm from its root by the wrist, its tip comes to the index finger's knuckle.
        static let thumbSegments: [Float] = [0.42, 0.3, 0.24]
    }

    /// A hand's size, in units of `unit` metres (a body's head height, so a hand scales with its body).
    struct Dimensions: Equatable, Sendable {
        var palm: Float, finger: Float
        var palmWidth: Float, palmThickness: Float, fingerRadius: Float
        var unit: Float
    }

    static func wrist(_ s: Side) -> String { "wrist" + s.rawValue }

    /// `segment` 1…3: proximal, intermediate, distal.
    static func joint(_ f: Finger, _ segment: Int, _ s: Side) -> String { f.rawValue + "\(segment)" + s.rawValue }

    /// The hand's 16 joints, wrist first: the wrist at `wrist` (in the body's space) under `parent` — the
    /// elbow on a figure, nothing for a hand on its own — then each finger's three, knuckle to tip.
    static func layout(_ d: Dimensions, _ side: Side, wrist: Vec3, parent: String?) -> [Content3D.JointSpec] {
        let h = d.unit
        func v(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { Vec3(x, y, z) * h }
        let s = side.sign, m = side == .right, r = side.rawValue, down = Vec3(0, -1, 0)
        let limits = Content3D.limits
        var specs = [Content3D.JointSpec]()
        func add(_ name: String, _ parent: String?, at: Vec3, end: Vec3, toward: Vec3, _ box: Engine3D.LimitBox, _ role: String) {
            specs.append(Content3D.JointSpec(name: name, parent: parent, frame: Content3D.frame(origin: at, y: end - at, toward: toward),
                                             limits: box, role: Engine3D.JointRole(rawValue: role)!, end: end))
        }
        let palmar = Vec3(-s, 0, 0)
        add(Hand.wrist(side), parent, at: wrist, end: wrist - v(0, d.palm, 0), toward: palmar,
            limits((-70, 80), (-30, 20), nil, m), "hand" + r)
        let phalanx = ["Proximal", "Intermediate", "Distal"]
        for finger in Finger.allCases {
            let l = finger.layout
            var at: Vec3, direction: Vec3, toward: Vec3, lengths: [Float], boxes: [Engine3D.LimitBox]
            if finger == .thumb {
                // Rooted low on the palm's thumb side, a little in front of it; open, it splays 40–60° out
                // from the index with the web between them, turned 30° palmward off the palm's plane. It
                // bends across the palm toward the little finger.
                at = wrist + v(-s * 0.25 * d.palmThickness, -d.palm * l.knuckle, l.across * d.palmWidth)
                direction = Engine3D.normalize(Vec3(-s * 0.5, -0.45, 0.75))
                toward = Vec3(s * 0.3, 0, -1)
                lengths = Finger.thumbSegments.map { $0 * d.palm }
                boxes = [limits((-20, 50), (-30, 30), nil, m), limits((0, 60), nil, nil, false),
                         limits((-10, 80), nil, nil, false)]
            } else {
                at = wrist + v(0, -d.palm * l.knuckle, l.across * d.palmWidth)
                direction = down
                toward = palmar
                lengths = Finger.segments.map { $0 * d.finger * l.length }
                boxes = [limits((-20, 90), (-20, 20), nil, m), limits((0, 110), nil, nil, false),
                         limits((0, 80), nil, nil, false)]
            }
            for segment in 1...3 {
                let end = at + direction * lengths[segment - 1] * h
                add(joint(finger, segment, side), segment == 1 ? Hand.wrist(side) : joint(finger, segment - 1, side),
                    at: at, end: end, toward: toward, boxes[segment - 1], finger.rawValue + phalanx[segment - 1] + r)
                at = end
            }
        }
        return specs
    }

    // MARK: Shapes

    /// A hand's shape (owner, Q7 option 1): how far each finger curls, 0 open to 1 closed — the curl
    /// sliders — and how far the fingers spread. A preset is a set of these numbers.
    struct Shape: Equatable, Sendable {
        var curl: [Finger: Float]
        var spread: Float

        init(thumb: Float, index: Float, middle: Float, ring: Float, little: Float, spread: Float) {
            curl = [.thumb: thumb, .index: index, .middle: middle, .ring: ring, .little: little]
            self.spread = spread
        }

        init(_ preset: Preset) {
            switch preset {
            case .open: self.init(thumb: 0, index: 0, middle: 0, ring: 0, little: 0, spread: 0.6)
            case .relaxed: self.init(thumb: 0.05, index: 0.22, middle: 0.3, ring: 0.36, little: 0.42, spread: 0.15)
            case .fist: self.init(thumb: 1, index: 1, middle: 1, ring: 1, little: 1, spread: 0)
            case .point: self.init(thumb: 1, index: 0, middle: 1, ring: 1, little: 1, spread: 0)
            case .grip: self.init(thumb: 0.7, index: 0.6, middle: 0.6, ring: 0.6, little: 0.6, spread: 0.1)
            }
        }

        /// Each finger joint's angles on `side`. A finger curls at all three joints together, the last
        /// joint ⅔ of the middle one as real fingers do (§8). The thumb swings in from its splay at the base
        /// and curls its tip: fully curled it lies over the index and middle fingers' middle segments.
        func angles(_ side: Side) -> [String: Angles] {
            var a = [String: Angles]()
            for finger in Finger.allCases {
                let fan: Float = [.thumb: 0, .index: 1, .middle: 0.25, .ring: -0.5, .little: -1][finger]!
                let joints = Self.joints(finger, curl: curl[finger] ?? 0, side: 15 * fan * spread)
                for (k, angles) in joints.enumerated() {
                    a[Hand.joint(finger, k + 1, side)] = side == .left ? angles : Content3D.mirror(angles)
                }
            }
            return a
        }

        /// One finger's three joints (left hand) at `curl`, its knuckle turned `side` across the palm. The thumb's
        /// swing across the palm comes with its curl, so its `side` is not asked.
        static func joints(_ finger: Finger, curl: Float, side: Float) -> [Angles] {
            let c = min(max(curl, 0), 1)
            if finger == .thumb {
                return [Angles(bend: 45 * c, side: 20 * c), Angles(bend: 30 * c), Angles(bend: 70 * c)]
            }
            return [Angles(bend: 85 * c, side: side), Angles(bend: 100 * c), Angles(bend: 100 * c * 2 / 3)]
        }
    }

    /// The presets on the 3D bar (§5.3).
    enum Preset: String, CaseIterable, Sendable {
        case open, relaxed, fist, point, grip
    }

    // MARK: Curls of a posed hand (the curl sliders, Q7)

    /// How far `finger` of the `side` hand is curled in `pose` (joint name → angles), 0 open to 1 closed: its
    /// knuckle's bend as a share of a full curl's.
    static func curl(of finger: Finger, _ side: Side, in pose: [String: Angles]) -> Float {
        let full = Shape.joints(finger, curl: 1, side: 0)[0].bend
        return min(max((pose[joint(finger, 1, side)]?.bend ?? 0) / full, 0), 1)
    }

    /// `pose` with `finger` of the `side` hand curled to `curl` at all three joints, its spread across the palm
    /// kept.
    static func curling(_ finger: Finger, _ side: Side, to curl: Float, in pose: [String: Angles]) -> [String: Angles] {
        var pose = pose
        let knuckle = pose[joint(finger, 1, side)] ?? .zero
        let spread = side == .left ? knuckle.side : -knuckle.side
        for (k, angles) in Shape.joints(finger, curl: curl, side: spread).enumerated() {
            pose[joint(finger, k + 1, side)] = side == .left ? angles : Content3D.mirror(angles)
        }
        return pose
    }

    // MARK: A hand on its own

    /// A hand standing alone: its 16-joint skeleton, the wrist the root at the node's origin.
    static func skeleton(_ d: Dimensions, _ side: Side) -> Engine3D.Skeleton {
        Content3D.skeleton(layout(d, side, wrist: .zero, parent: nil))
    }

    /// A hand's mesh alone — palm and fingers, `blocky` as boxes — in its node's space at rest.
    static func mesh(_ d: Dimensions, _ side: Side, blocky: Bool) -> Engine3D.Mesh {
        var parts = Content3D.PartBuilder(layout(d, side, wrist: .zero, parent: nil), unit: d.unit)
        parts.hand(d, side, blocky: blocky)
        return parts.builder.mesh
    }

    /// The mesh's id: side, shape, the dimensions' numbers and `geometryVersion`, so the picture identity
    /// names the geometry.
    static func meshID(_ d: Dimensions, _ side: Side, blocky: Bool) -> Engine3D.MeshID {
        var hasher = Engine3D.StableHasher()
        [d.palm, d.finger, d.palmWidth, d.palmThickness, d.fingerRadius, d.unit].forEach { hasher.combine($0) }
        return Engine3D.MeshID(String(format: "hand.%@.%@.%016llx.g%d", side.rawValue, blocky ? "blocks" : "smooth",
                                      hasher.low, geometryVersion))
    }

    /// A hand's node: its skeleton in `shape`, its one mesh skinned to it.
    static func node(_ id: Engine3D.NodeID, _ d: Dimensions, _ side: Side, shape: Shape, blocky: Bool = false,
                     material: Engine3D.Material, placement: Engine3D.Placement = .identity) -> Engine3D.Node {
        let skeleton = skeleton(d, side)
        let named = shape.angles(side)
        return Engine3D.Node(id: id, placement: placement,
                             meshes: [Engine3D.MeshInstance(mesh: meshID(d, side, blocky: blocky), material: material, skin: id)],
                             skeleton: Engine3D.SkeletonInstance(skeleton: skeleton, pose: skeleton.joints.map { named[$0.name] ?? .zero }))
    }
}

nonisolated extension Content3D.PartBuilder {
    /// The palm on the wrist and three segments a finger, on a layout that holds the hand's joints — a
    /// figure's or a hand's own. `blocky` draws them as boxes.
    mutating func hand(_ d: Hand.Dimensions, _ side: Content3D.Side, blocky: Bool) {
        let wrist = Hand.wrist(side)
        if blocky {
            block(wrist, centre: Vec3(0, d.palm / 2, 0), half: Vec3(d.palmWidth / 2, d.palm / 2, d.palmThickness / 2))
        } else {
            let w = d.palmWidth / 2 * h, l = d.palm * h
            typealias P = ProfilePoint
            builder.lathe([P(y: 0, r: 0), P(y: 0, r: 0.72 * w), P(y: 0.3 * l, r: w), P(y: 0.9 * l, r: w), P(y: 1.02 * l, r: 0.8 * w),
                           P(y: 1.02 * l, r: 0)],
                          aspect: (1, d.palmThickness / d.palmWidth), squareness: 4, frame: frame(wrist), joint: index(wrist))
        }
        for finger in Hand.Finger.allCases {
            for segment in 1...3 {
                let joint = Hand.joint(finger, segment, side)
                // The thumb's metacarpal is the fat wedge of the ball of the thumb, narrowing into it.
                let thick: Float = (finger == .thumb ? [blocky ? 1.6 : 2.0, 1.3, 1.15] : [1, 0.92, 0.84])[segment - 1]
                    * (finger == .little ? 0.86 : 1) * d.fingerRadius
                let taper: Float = finger == .thumb && segment == 1 ? 0.6 : 0.92
                if blocky {
                    let length = Engine3D.length(end(joint) - origin(joint)) / h
                    block(joint, centre: Vec3(0, length / 2, 0), half: Vec3(thick, length / 2 + thick * 0.3, thick))
                } else {
                    // Each segment overlaps the next by most of its radius, so a finger reads as one piece
                    // with knuckles, not a chain of beads; the tip ends where the bone does.
                    let a = origin(joint), b = end(joint), along = Engine3D.normalize(b - a)
                    limb(joint, a - along * (0.8 * thick * h), b + along * (segment == 3 ? 0 : 0.8 * thick * taper * h),
                         thick, thick * taper, segments: 10)
                }
            }
        }
    }
}
