import XCTest

/// FIGURE_3D.md E1: forward kinematics, limit boxes and roles (`Engine3D/Core/Skeleton.swift`).
final class Engine3DSkeletonLogicTests: XCTestCase {
    typealias E = Engine3D

    private func joint(_ name: String, _ parent: Int?, _ t: E.Vec3, _ r: E.Quat = .identity,
                       limits: E.LimitBox = .free, role: E.JointRole? = nil) -> E.Joint {
        E.Joint(name: name, parent: parent, rest: E.RigidTransform(translation: t, rotation: r), limits: limits, role: role)
    }

    /// The E1 gate: FK of a known chain to 1e-5, against positions worked by hand.
    ///
    /// `base` at (1, 2, 3), twisted 90° (about +Y); `mid` 2 up it, bent 90° (about +X); `tip` 1 up `mid`
    /// with a rest turn of 90° about +Z. So `mid` sits at (1, 4, 3); `tip` at (1, 4, 3) + Ry·Rx·(0, 1, 0)
    /// = (2, 4, 3); and a point 1 up `tip` at (2, 4, 3) + Ry·Rx·Rz·(0, 1, 0) = (2, 4, 4).
    func testForwardKinematicsOfAKnownChainToTheHundredThousandth() {
        let skeleton = E.Skeleton(joints: [
            joint("base", nil, E.Vec3(1, 2, 3)),
            joint("mid", 0, E.Vec3(0, 2, 0)),
            joint("tip", 1, E.Vec3(0, 1, 0), E.Quat(axis: E.Vec3(0, 0, 1), degrees: 90)),
        ])
        let model = skeleton.forwardKinematics([E.JointAngles(twist: 90), E.JointAngles(bend: 90), .zero])
        assertNear(model[0].transformPoint(.zero), E.Vec3(1, 2, 3), accuracy: 1e-5)
        assertNear(model[1].transformPoint(.zero), E.Vec3(1, 4, 3), accuracy: 1e-5)
        assertNear(model[2].transformPoint(.zero), E.Vec3(2, 4, 3), accuracy: 1e-5)
        assertNear(model[2].transformPoint(E.Vec3(0, 1, 0)), E.Vec3(2, 4, 4), accuracy: 1e-5)
    }

    /// Bend · Side · Twist, twist first: (0, 1, 0) with Side 90 goes to (−1, 0, 0), which Bend 90 about
    /// +X leaves where it is. With Bend 90 and Twist 90, (1, 0, 0) is twisted to (0, 0, −1) first and
    /// then bent to (0, 1, 0); twisting last would give (0, 0, −1).
    func testJointAnglesComposeBendSideTwistWithTwistFirst() {
        let a = E.JointAngles(bend: 90, side: 90, twist: 0)
        assertNear(a.rotation.rotate(E.Vec3(0, 1, 0)), E.Vec3(-1, 0, 0), accuracy: 1e-6)
        let b = E.JointAngles(bend: 90, side: 0, twist: 90)
        assertNear(b.rotation.rotate(E.Vec3(1, 0, 0)), E.Vec3(0, 1, 0), accuracy: 1e-6)
    }

    func testALimitBoxClampsEachAxisAlone() {
        let box = E.LimitBox(bend: .range(lower: 0, upper: 150), side: .fixed, twist: .range(lower: -90, upper: 90))
        XCTAssertEqual(box.clamp(E.JointAngles(bend: 170, side: 12, twist: -100)), E.JointAngles(bend: 150, side: 0, twist: -90))
        XCTAssertEqual(box.clamp(E.JointAngles(bend: -5, side: -3, twist: 45)), E.JointAngles(bend: 0, side: 0, twist: 45))
        XCTAssertEqual(E.LimitBox.free.clamp(E.JointAngles(bend: 720, side: -400, twist: 9)),
                       E.JointAngles(bend: 720, side: -400, twist: 9))
    }

    /// Posing clamps: a channel past the elbow's box lands on its edge, and the stored pose is clamped too.
    func testPosingClampsEveryAngleToItsBox() throws {
        let f = Engine3DFixtures.figure
        let over = try Engine3DFixtures.posed(Engine3DFixtures.scene(), [E.ChannelID.joint(f, "elbow", .bend): 200])
        XCTAssertEqual(over.scene[f]!.skeleton!.pose[1].bend, 150)
        let under = try Engine3DFixtures.posed(Engine3DFixtures.scene(), [E.ChannelID.joint(f, "elbow", .bend): -10])
        XCTAssertEqual(under.scene[f]!.skeleton!.pose[1].bend, 0)

        var stored = Engine3DFixtures.scene()
        stored.nodes[3].skeleton!.pose[1] = E.JointAngles(bend: 40, side: 30, twist: -20)
        XCTAssertEqual(try Engine3DFixtures.posed(stored).scene[f]!.skeleton!.pose[1], E.JointAngles(bend: 40))
    }

    func testRolesFindTheirJoints() throws {
        let skeleton = Engine3DFixtures.armSkeleton
        XCTAssertNoThrow(try skeleton.validate())
        XCTAssertEqual(skeleton.index(of: .upperArmL), 0)
        XCTAssertEqual(skeleton.index(of: .lowerArmL), 1)
        XCTAssertNil(skeleton.index(of: .handL))
        XCTAssertEqual(skeleton.index(named: "elbow"), 1)
    }

    func testValidationRefusesWhatCannotBeNamedOrPosed() {
        let cases: [([E.Joint], E.EngineError)] = [
            ([joint("a.b", nil, .zero)], .badJointName("a.b")),
            ([joint("", nil, .zero)], .badJointName("")),
            ([joint("root", nil, .zero)], .badJointName("root")),
            ([joint("a", nil, .zero), joint("a", 0, .zero)], .duplicateJointName("a")),
            ([joint("a", 1, .zero), joint("b", nil, .zero)], .jointParentOrder("a")),
            ([joint("a", 0, .zero)], .jointParentOrder("a")),
            ([joint("a", nil, .zero, role: .head), joint("b", 0, .zero, role: .head)], .duplicateRole("head")),
        ]
        for (joints, expected) in cases {
            XCTAssertThrowsError(try E.Skeleton(joints: joints).validate(), "\(expected)") {
                XCTAssertEqual($0 as? E.EngineError, expected)
            }
        }
    }

    /// The inverse bind pose undoes the rest pose: a joint's rest transform times its inverse bind is
    /// the identity, wherever the rest offsets put it.
    func testInverseBindUndoesTheRestPose() {
        let skeleton = E.Skeleton(joints: [
            joint("a", nil, E.Vec3(0.3, -1, 2), E.Quat(axis: E.Vec3(1, 1, 0), degrees: 40)),
            joint("b", 0, E.Vec3(0, 1.5, 0), E.Quat(axis: E.Vec3(0, 0, 1), degrees: -25)),
        ])
        let rest = skeleton.forwardKinematics([.zero, .zero])
        for (m, inverse) in zip(rest, skeleton.inverseBind) {
            assertNear((m * inverse).transformPoint(E.Vec3(4, 5, 6)), E.Vec3(4, 5, 6), accuracy: 1e-5)
        }
    }
}

