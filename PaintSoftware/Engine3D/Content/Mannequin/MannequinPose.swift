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
                a[joint(.right)] = Content3D.mirror(angles)
            }
            func left(_ joint: (Side) -> String, _ angles: Angles) { a[joint(.left)] = angles }
            func right(_ joint: (Side) -> String, _ angles: Angles) { a[joint(.right)] = Content3D.mirror(angles) }
            switch self {
            case .stand:
                both(J.shoulder, Angles(bend: 3, side: 7))
                both(J.elbow, Angles(bend: 12))
                both(Hand.wrist, Angles(bend: 4))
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
                right(J.shoulder, Angles(bend: 150, side: 15)); right(J.elbow, Angles(bend: 8)); right(Hand.wrist, Angles(bend: -15))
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
}
