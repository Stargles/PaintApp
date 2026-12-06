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
        let p = body.proportions
        var parts = Content3D.PartBuilder(layout(p), unit: p.headHeight)
        switch look {
        case .wooden: parts.wooden(p)
        case .smooth: parts.smooth(p)
        case .blocks: parts.blocks(p)
        }
        return parts.builder.mesh
    }

    /// The mesh's id: body, look and `geometryVersion`, so the picture identity names the geometry.
    static func meshID(_ body: Body, _ look: Look) -> Engine3D.MeshID {
        Engine3D.MeshID("mannequin.\(body.rawValue).\(look.rawValue).g\(geometryVersion)")
    }
}

/// The looks' parts, in heads, on the body's joint frames.
nonisolated fileprivate extension Content3D.PartBuilder {
    typealias J = Mannequin.J
    typealias Proportions = Mannequin.Proportions

    // MARK: Pieces every look shares

    /// The face mark (§5.1): a nose, so the head's turn reads.
    mutating func nose(_ p: Proportions) {
        solid(J.head, 0.16, 0.42, r: 0.065, depth: 0.08, z: p.headDepth / 2 + 0.02)
    }

    /// Both hands (`Hand`'s parts on the figure's wrists).
    mutating func hands(_ p: Proportions, blocky: Bool) {
        for side in Side.allCases { hand(p.hand, side, blocky: blocky) }
    }

    /// Heel-to-ball foot and the toes, flat underneath on y = 0.
    mutating func feet(_ p: Proportions, blocky: Bool) {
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
                              squareness: 2.6, frame: Content3D.frame(origin: Vec3(x, halfHeight * h, heel), y: Vec3(0, 0, 1),
                                                                     toward: Vec3(0, 1, 0)), joint: index(ankle))
                builder.lathe(Profile.capsule(0, toeLength, 0.95 * w, 0.8 * w), aspect: (1, 0.55 * halfHeight / halfWidth),
                              squareness: 2.6, frame: Content3D.frame(origin: Vec3(x, 0.55 * halfHeight * h, ball), y: Vec3(0, 0, 1),
                                                                     toward: Vec3(0, 1, 0)), joint: index(toe))
            }
        }
    }

    // MARK: The looks

    mutating func wooden(_ p: Proportions) {
        let crown = Proportions.crownAboveHeadJoint
        solid(J.head, -0.2, crown, r: p.headWidth / 2, depth: p.headDepth / 2, z: 0.04, bulge: 0.35)
        nose(p)
        limb(J.neck, origin(J.neck) - Vec3(0, 0.08 * h, 0), origin(J.head) + Vec3(0, 0.12 * h, 0), p.neckRadius, p.neckRadius * 0.9)
        solid(J.chest, -0.08, p.chestToNeck - 0.02, r: p.chestHalfWidth, depth: p.chestDepth, bulge: 0.45, squareness: 2.4)
        solid(J.spine, -0.12, p.spineToChest + 0.1, r: p.waistHalfWidth * 0.92, depth: p.waistDepth * 0.92)
        solid(J.pelvis, -0.45, p.pelvisToSpine - 0.12, r: p.pelvisHalfWidth, depth: p.pelvisDepth, bulge: -0.35, squareness: 2.3)
        for side in Side.allCases {
            let (shoulder, elbow, wrist) = (J.shoulder(side), J.elbow(side), Hand.wrist(side))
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
        hands(p, blocky: false)
        feet(p, blocky: false)
    }

    mutating func smooth(_ p: Proportions) {
        let crown = Proportions.crownAboveHeadJoint
        solid(J.head, -0.2, crown, r: p.headWidth / 2, depth: p.headDepth / 2, z: 0.04, bulge: 0.3)
        nose(p)
        limb(J.neck, origin(J.neck) - Vec3(0, 0.3 * h, 0), origin(J.head) + Vec3(0, 0.15 * h, 0), p.neckRadius * 1.3, p.neckRadius)
        solid(J.chest, -0.25, p.chestToNeck + 0.02, r: p.chestHalfWidth * 1.04, depth: p.chestDepth, bulge: 0.35, squareness: 2.2)
        solid(J.spine, -0.35, p.spineToChest + 0.35, r: p.waistHalfWidth, depth: p.waistDepth)
        solid(J.pelvis, -0.5, p.pelvisToSpine - 0.05, r: p.pelvisHalfWidth * 1.03, depth: p.pelvisDepth * 1.05, bulge: -0.3,
              squareness: 2.2)
        for side in Side.allCases {
            let (shoulder, elbow, wrist) = (J.shoulder(side), J.elbow(side), Hand.wrist(side))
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
        hands(p, blocky: false)
        feet(p, blocky: false)
    }

    mutating func blocks(_ p: Proportions) {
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
            let (shoulder, elbow, wrist) = (J.shoulder(side), J.elbow(side), Hand.wrist(side))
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
        hands(p, blocky: true)
        feet(p, blocky: true)
    }
}

