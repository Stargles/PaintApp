import Foundation

/// **The posable figure** (FIGURE_3D.md §5): the first *content* on the 3D engine — a builder that turns a
/// few numbers (a body, a look, a pose, a style) into engine objects: a skeleton whose joints carry roles,
/// one rigidly skinned mesh of smooth parts, and materials. Nothing here is saved but those numbers; the
/// triangles are a pure function of them and `geometryVersion` (§2 ruling 6). Plain Swift over
/// `Foundation`, like the core, so a port keeps it.
nonisolated enum Mannequin {
    /// Bumped whenever any builder's triangles change: it is part of every mesh's id, so the picture
    /// identity (§2 ruling 4) moves with the geometry. `MannequinLogicTests` pins each mesh's bytes to it.
    static let geometryVersion = 1
}

nonisolated extension Mannequin {
    /// The four ready-made bodies (owner, Q8 option 1): drawing-canon proportions in heads tall.
    enum Body: String, CaseIterable, Sendable {
        case man, woman, child, stylised

        var proportions: Proportions {
            switch self {
            case .man: return .man
            case .woman: return .woman
            case .child: return .child
            case .stylised: return .stylised
            }
        }
    }

    /// A body's numbers. Lengths are in **heads** (`headHeight` metres each, chin to crown) except
    /// `headHeight` itself; the legs take whatever height the trunk and head leave, so a body is exactly
    /// `headsTall` heads from sole to crown.
    struct Proportions: Sendable {
        var headsTall: Float
        var headHeight: Float
        /// The head's width and depth.
        var headWidth: Float, headDepth: Float
        /// Hip joints → spine → chest → neck → head joint (the skull's base, ⅕ head above the chin).
        var pelvisToSpine: Float, spineToChest: Float, chestToNeck: Float, neckToHead: Float
        var ankleHeight: Float, thighShare: Float, footLength: Float
        var hipHalfWidth: Float, shoulderHalfWidth: Float, shoulderDrop: Float
        var upperArm: Float, forearm: Float, palm: Float, finger: Float
        var palmWidth: Float, palmThickness: Float, fingerRadius: Float
        var chestHalfWidth: Float, chestDepth: Float, waistHalfWidth: Float, waistDepth: Float
        var pelvisHalfWidth: Float, pelvisDepth: Float
        /// Radii at the limb's upper and lower ends.
        var neckRadius: Float, upperArmRadius: (Float, Float), forearmRadius: (Float, Float)
        var thighRadius: (Float, Float), shinRadius: (Float, Float)

        /// Crown above the head joint, in heads.
        static let crownAboveHeadJoint: Float = 0.8

        var hipHeight: Float {
            headsTall - Self.crownAboveHeadJoint - (pelvisToSpine + spineToChest + chestToNeck + neckToHead)
        }

        /// Adult man, 7½ heads, 1.78 m.
        static let man = Proportions(
            headsTall: 7.5, headHeight: 1.78 / 7.5, headWidth: 0.68, headDepth: 0.86,
            pelvisToSpine: 0.45, spineToChest: 0.8, chestToNeck: 1.25, neckToHead: 0.35,
            ankleHeight: 0.32, thighShare: 0.52, footLength: 1.1,
            hipHalfWidth: 0.4, shoulderHalfWidth: 0.86, shoulderDrop: 0.28,
            upperArm: 1.38, forearm: 1.15, palm: 0.46, finger: 0.4,
            palmWidth: 0.38, palmThickness: 0.13, fingerRadius: 0.042,
            chestHalfWidth: 0.62, chestDepth: 0.44, waistHalfWidth: 0.5, waistDepth: 0.36,
            pelvisHalfWidth: 0.6, pelvisDepth: 0.4,
            neckRadius: 0.2, upperArmRadius: (0.2, 0.15), forearmRadius: (0.17, 0.11),
            thighRadius: (0.3, 0.19), shinRadius: (0.21, 0.12))

        /// Adult woman, 7½ heads, 1.66 m: narrower shoulders, wider hips, slimmer limbs.
        static let woman: Proportions = {
            var p = man
            p.headHeight = 1.66 / 7.5
            p.headWidth = 0.66
            p.footLength = 1.02
            p.hipHalfWidth = 0.44; p.shoulderHalfWidth = 0.76
            p.upperArm = 1.34; p.forearm = 1.1; p.palm = 0.43; p.finger = 0.38
            p.palmWidth = 0.34; p.fingerRadius = 0.036
            p.chestHalfWidth = 0.55; p.chestDepth = 0.42; p.waistHalfWidth = 0.42; p.waistDepth = 0.32
            p.pelvisHalfWidth = 0.66; p.pelvisDepth = 0.42
            p.neckRadius = 0.17; p.upperArmRadius = (0.17, 0.13); p.forearmRadius = (0.14, 0.095)
            p.thighRadius = (0.31, 0.18); p.shinRadius = (0.19, 0.11)
            return p
        }()

        /// A child, 5 heads, 1.10 m: a big head, a short trunk and short legs.
        static let child = Proportions(
            headsTall: 5, headHeight: 1.10 / 5, headWidth: 0.78, headDepth: 0.9,
            pelvisToSpine: 0.32, spineToChest: 0.55, chestToNeck: 0.82, neckToHead: 0.25,
            ankleHeight: 0.22, thighShare: 0.5, footLength: 0.76,
            hipHalfWidth: 0.33, shoulderHalfWidth: 0.62, shoulderDrop: 0.2,
            upperArm: 0.92, forearm: 0.76, palm: 0.32, finger: 0.27,
            palmWidth: 0.3, palmThickness: 0.11, fingerRadius: 0.034,
            chestHalfWidth: 0.5, chestDepth: 0.4, waistHalfWidth: 0.47, waistDepth: 0.4,
            pelvisHalfWidth: 0.5, pelvisDepth: 0.38,
            neckRadius: 0.16, upperArmRadius: (0.16, 0.13), forearmRadius: (0.14, 0.1),
            thighRadius: (0.24, 0.17), shinRadius: (0.18, 0.12))

        /// A stylised (anime) body, 6½ heads, 1.62 m: a bigger head, long slim legs.
        static let stylised = Proportions(
            headsTall: 6.5, headHeight: 1.62 / 6.5, headWidth: 0.8, headDepth: 0.9,
            pelvisToSpine: 0.38, spineToChest: 0.62, chestToNeck: 0.98, neckToHead: 0.3,
            ankleHeight: 0.26, thighShare: 0.51, footLength: 0.84,
            hipHalfWidth: 0.36, shoulderHalfWidth: 0.68, shoulderDrop: 0.22,
            upperArm: 1.1, forearm: 0.94, palm: 0.36, finger: 0.31,
            palmWidth: 0.29, palmThickness: 0.1, fingerRadius: 0.03,
            chestHalfWidth: 0.5, chestDepth: 0.34, waistHalfWidth: 0.37, waistDepth: 0.28,
            pelvisHalfWidth: 0.5, pelvisDepth: 0.34,
            neckRadius: 0.13, upperArmRadius: (0.14, 0.11), forearmRadius: (0.12, 0.085),
            thighRadius: (0.24, 0.14), shinRadius: (0.16, 0.095))
    }

    /// The fingers, thumb first, and how each sits across the palm.
    enum Finger: String, CaseIterable, Sendable {
        case thumb, index, middle, ring, little

        /// Across the palm toward the thumb (+) in palm widths, the knuckle's distance down the palm, and
        /// the finger's length, both as a share of the body's `palm` and `finger`.
        var layout: (across: Float, knuckle: Float, length: Float) {
            switch self {
            case .thumb: return (0.45, 0.2, 0.85)
            case .index: return (0.375, 0.97, 0.93)
            case .middle: return (0.125, 1, 1)
            case .ring: return (-0.125, 0.97, 0.95)
            case .little: return (-0.375, 0.9, 0.76)
            }
        }

        /// Each segment's share of the finger: proximal, intermediate, distal.
        static let segments: [Float] = [0.45, 0.3, 0.25]
    }

    enum Side: String, CaseIterable, Sendable {
        case left = "L", right = "R"

        /// +1 on the figure's left (+X: the figure faces +Z), −1 on its right.
        var sign: Float { self == .left ? 1 : -1 }
    }

    /// One joint of the layout: its place and frame in the figure's space at rest (standing, arms down,
    /// palms in, thumbs forward), with its limits and role. `MannequinSkeleton` turns these into an
    /// `Engine3D.Skeleton`.
    struct JointSpec {
        var name: String
        var parent: String?
        var frame: Mat4
        var limits: Engine3D.LimitBox
        var role: Engine3D.JointRole
        /// Where the bone ends: the child it points at, or the fingertip.
        var end: Vec3
    }

    /// The joint names, so presets and parts never spell them twice.
    enum J {
        static let pelvis = "pelvis", spine = "spine", chest = "chest", neck = "neck", head = "head"
        static func clavicle(_ s: Side) -> String { "clavicle" + s.rawValue }
        static func shoulder(_ s: Side) -> String { "shoulder" + s.rawValue }
        static func elbow(_ s: Side) -> String { "elbow" + s.rawValue }
        static func wrist(_ s: Side) -> String { "wrist" + s.rawValue }
        static func hip(_ s: Side) -> String { "hip" + s.rawValue }
        static func knee(_ s: Side) -> String { "knee" + s.rawValue }
        static func ankle(_ s: Side) -> String { "ankle" + s.rawValue }
        static func toe(_ s: Side) -> String { "toe" + s.rawValue }
        /// `segment` 1…3: proximal, intermediate, distal.
        static func finger(_ f: Finger, _ segment: Int, _ s: Side) -> String { f.rawValue + "\(segment)" + s.rawValue }
    }
}
