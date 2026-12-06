import Foundation

nonisolated extension Mannequin {
    typealias Angles = Engine3D.JointAngles

    /// The pose presets on the 3D bar (§5.3). Each is joint angles by name; a joint it leaves out rests at
    /// zero. Every angle sits inside its joint's limit box.
    enum PosePreset: String, CaseIterable, Sendable {
        case stand, walk, run, reach, sit

        var angles: [String: Angles] {
            var a = [String: Angles]()
            /// The same angles on both sides, mirrored.
            func both(_ joint: (Side) -> String, _ angles: Angles) {
                a[joint(.left)] = angles
                a[joint(.right)] = mirror(angles)
            }
            func left(_ joint: (Side) -> String, _ angles: Angles) { a[joint(.left)] = angles }
            func right(_ joint: (Side) -> String, _ angles: Angles) { a[joint(.right)] = mirror(angles) }
            switch self {
            case .stand:
                both(J.shoulder, Angles(bend: 3, side: 7))
                both(J.elbow, Angles(bend: 12))
                both(J.wrist, Angles(bend: 4))
                left(J.hip, Angles(bend: 3, side: 3)); right(J.hip, Angles(side: 2))
                left(J.knee, Angles(bend: 6))
                a[J.head] = Angles(bend: 2)
            case .walk:
                left(J.hip, Angles(bend: 24)); left(J.knee, Angles(bend: 8)); left(J.ankle, Angles(bend: -8))
                right(J.hip, Angles(bend: -14)); right(J.knee, Angles(bend: 22)); right(J.ankle, Angles(bend: 18))
                right(J.toe, Angles(bend: 25))
                left(J.shoulder, Angles(bend: -18, side: 6)); left(J.elbow, Angles(bend: 12))
                right(J.shoulder, Angles(bend: 22, side: 6)); right(J.elbow, Angles(bend: 28))
                a[J.spine] = Angles(twist: 4); a[J.chest] = Angles(twist: -6); a[J.head] = Angles(bend: 3)
            case .run:
                left(J.hip, Angles(bend: 75)); left(J.knee, Angles(bend: 95)); left(J.ankle, Angles(bend: -10))
                right(J.hip, Angles(bend: -18)); right(J.knee, Angles(bend: 55)); right(J.ankle, Angles(bend: 30))
                right(J.toe, Angles(bend: 30))
                left(J.shoulder, Angles(bend: -45, side: 10)); left(J.elbow, Angles(bend: 95))
                right(J.shoulder, Angles(bend: 55, side: 10)); right(J.elbow, Angles(bend: 90))
                a[J.spine] = Angles(bend: 12, twist: -6); a[J.chest] = Angles(bend: 6, twist: 8)
                a[J.neck] = Angles(bend: -10); a[J.head] = Angles(bend: -8)
            case .reach:
                right(J.shoulder, Angles(bend: 150, side: 15)); right(J.elbow, Angles(bend: 8)); right(J.wrist, Angles(bend: -15))
                left(J.shoulder, Angles(bend: 25, side: 10)); left(J.elbow, Angles(bend: 35))
                left(J.hip, Angles(bend: 8)); left(J.knee, Angles(bend: 12))
                a[J.spine] = Angles(side: -8); a[J.chest] = Angles(side: -6, twist: -10)
                a[J.neck] = Angles(bend: -10); a[J.head] = Angles(bend: -20)
            case .sit:
                both(J.hip, Angles(bend: 88, side: 4)); both(J.knee, Angles(bend: 90))
                both(J.shoulder, Angles(bend: 25, side: 6)); both(J.elbow, Angles(bend: 65))
                a[J.spine] = Angles(bend: 6); a[J.head] = Angles(bend: 4)
            }
            return a
        }
    }

    /// The left side's angles as the right side's: Side and Twist run the other way there (`layout`).
    static func mirror(_ a: Angles) -> Angles { Angles(bend: a.bend, side: -a.side, twist: -a.twist) }

    /// A hand's shape (owner, Q7 option 1): how far each finger curls, 0 open to 1 closed — the curl
    /// sliders — and how far the fingers spread. A preset is a set of these numbers.
    struct HandShape: Equatable, Sendable {
        var curl: [Finger: Float]
        var spread: Float

        init(thumb: Float, index: Float, middle: Float, ring: Float, little: Float, spread: Float) {
            curl = [.thumb: thumb, .index: index, .middle: middle, .ring: ring, .little: little]
            self.spread = spread
        }

        init(_ preset: HandPreset) {
            switch preset {
            case .open: self.init(thumb: 0, index: 0, middle: 0, ring: 0, little: 0, spread: 0.6)
            case .relaxed: self.init(thumb: 0.25, index: 0.22, middle: 0.3, ring: 0.36, little: 0.42, spread: 0.15)
            case .fist: self.init(thumb: 0.85, index: 1, middle: 1, ring: 1, little: 1, spread: 0)
            case .point: self.init(thumb: 0.7, index: 0, middle: 1, ring: 1, little: 1, spread: 0)
            case .grip: self.init(thumb: 0.45, index: 0.6, middle: 0.6, ring: 0.6, little: 0.6, spread: 0.1)
            }
        }

        /// Each finger joint's angles on `side`. A finger curls at all three joints together, the last
        /// joint ⅔ of the middle one as real fingers do (§8); the thumb across its base.
        func angles(_ side: Side) -> [String: Angles] {
            var a = [String: Angles]()
            for finger in Finger.allCases {
                let c = min(max(curl[finger] ?? 0, 0), 1)
                let joints: [Angles]
                if finger == .thumb {
                    joints = [Angles(bend: 35 * c, side: 15 * c), Angles(bend: 45 * c), Angles(bend: 30 * c)]
                } else {
                    let fan: Float = [.index: 1, .middle: 0.25, .ring: -0.5, .little: -1][finger]!
                    joints = [Angles(bend: 85 * c, side: 15 * fan * spread), Angles(bend: 100 * c), Angles(bend: 100 * c * 2 / 3)]
                }
                for (k, angles) in joints.enumerated() {
                    a[J.finger(finger, k + 1, side)] = side == .left ? angles : mirror(angles)
                }
            }
            return a
        }
    }

    enum HandPreset: String, CaseIterable, Sendable {
        case open, relaxed, fist, point, grip
    }
}
