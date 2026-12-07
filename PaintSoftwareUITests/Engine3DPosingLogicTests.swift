import XCTest

/// FIGURE_3D.md A3: posing with joint dots (`Engine3D/Core/Posing.swift`) — which joints carry a dot and what a drag
/// from each does, the drag's IK reaching and stopping at full stretch inside every box, pins holding while the
/// pelvis or the trunk moves, and a pin on the dragged limb following it. The oracle is forward kinematics: every
/// target is a point some legal pose puts the joint at, or one placed beyond the limb's closed-form reach.
final class Engine3DPosingLogicTests: XCTestCase {
    typealias E = Engine3D
    typealias M = Mannequin

    private let skeleton = M.skeleton(.man)
    private var rig: E.Rig { E.Rig(skeleton) }
    private let placement = E.Placement(position: E.Vec3(0.3, 0, -0.2), yaw: 25)
    private var stand: [E.JointAngles] { M.Figure(pose: .stand).angles(for: skeleton) }

    private func joint(_ name: String) throws -> Int { try XCTUnwrap(skeleton.index(named: name), name) }

    /// Where `joint` is in the world for `pose`, at `placement`.
    private func world(_ joint: Int, _ pose: [E.JointAngles], _ placement: E.Placement) -> E.Vec3 {
        placement.matrix.transformPoint(skeleton.forwardKinematics(pose)[joint].transformPoint(.zero))
    }

    private func assertInsideBoxes(_ pose: [E.JointAngles], _ message: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        for (joint, angles) in zip(skeleton.joints, pose) {
            let box = joint.limits
            for (axis, value, limit) in [("bend", angles.bend, box.bend), ("side", angles.side, box.side),
                                         ("twist", angles.twist, box.twist)] {
                if case .range(let lower, let upper) = limit {
                    XCTAssert(value >= lower - 1e-3 && value <= upper + 1e-3,
                              "\(message): \(joint.name).\(axis) \(value) outside \(lower)…\(upper)", file: file, line: line)
                }
            }
        }
    }

    // MARK: The dots

    /// **Every body joint carries a dot and no finger does** (Q7: fingers are posed by preset and curl), and each
    /// dot's drag is the one §5.3 names: a hand or foot drags its limb, an elbow or knee swings it, the chest dot
    /// (the neck's base) and the head bend the spine, the pelvis moves the figure, and any other joint turns its bone.
    ///
    /// Mutation: dropping the `.swivel` arm turns the elbow's dot into an aim of the forearm, failing its row.
    func testEachDotDoesWhatItsJointNames() throws {
        let dots = E.Posing.dots(skeleton)
        XCTAssertEqual(dots.count, 21, "21 body joints, no finger")
        XCTAssertTrue(dots.allSatisfy { skeleton.joints[$0].role?.isFinger == false })
        func action(_ name: String) throws -> E.Posing.Action? { E.Posing.action(for: try joint(name), in: rig) }
        for side in M.Side.allCases {
            let s = side == .left ? "L" : "R"
            XCTAssertEqual(try action(Hand.wrist(side)), .limb(E.RoleChain(rawValue: "arm" + s)!))
            XCTAssertEqual(try action(M.J.ankle(side)), .limb(E.RoleChain(rawValue: "leg" + s)!))
            XCTAssertEqual(try action(M.J.elbow(side)), .swivel(E.RoleChain(rawValue: "arm" + s)!))
            XCTAssertEqual(try action(M.J.knee(side)), .swivel(E.RoleChain(rawValue: "leg" + s)!))
            XCTAssertEqual(try action(M.J.shoulder(side)),
                           .aim(try XCTUnwrap(rig.chain(from: try joint(M.J.shoulder(side)), to: try joint(M.J.elbow(side))))),
                           "the upper arm turns so the elbow follows")
            XCTAssertEqual(try action(M.J.toe(side)),
                           .aim(try XCTUnwrap(rig.chain(from: try joint(M.J.ankle(side)), to: try joint(M.J.toe(side))))),
                           "a joint at the end of a line turns its parent")
            XCTAssertEqual(E.Posing.pinnedLimb(at: try joint(Hand.wrist(side)), in: rig), E.RoleChain(rawValue: "arm" + s))
            XCTAssertNil(E.Posing.pinnedLimb(at: try joint(M.J.elbow(side)), in: rig), "only a hand or a foot is pinned")
        }
        XCTAssertEqual(try action(M.J.pelvis), .moveRoot)
        XCTAssertEqual(try action(M.J.neck), .chain(.spine), "the chest dot")
        XCTAssertEqual(try action(M.J.head), .chain(.head))
        XCTAssertNil(try action(Hand.joint(.index, 2, .left)), "no dot on a finger")
    }

    // MARK: Reach and limits

    /// **A hand dot dragged to a point the arm can reach puts the hand there** (within 0.01 of the target), the
    /// shoulder stays where it was, and every angle is inside its box — for targets some legal pose reaches.
    ///
    /// Mutation: `moved(by:)` solving from `start` with the delta dropped (target = grabbed) fails the reach.
    func testAHandDotDraggedWithinReachPutsTheHandThere() throws {
        var generator = Engine3DFixtures.Seeded(seed: 31)
        for side in M.Side.allCases {
            let hand = try joint(Hand.wrist(side)), shoulder = try joint(M.J.shoulder(side))
            let chain = try XCTUnwrap(rig.chain(side == .left ? .armL : .armR))
            for _ in 0..<60 {
                var goal = stand
                for j in chain.joints {
                    let box = skeleton.joints[j].limits
                    func pick(_ l: E.AxisLimit) -> Float {
                        if case .range(let lo, let hi) = l { return lo == hi ? lo : .random(in: lo...hi, using: &generator) }
                        return 0
                    }
                    goal[j] = E.JointAngles(bend: pick(box.bend), side: pick(box.side), twist: pick(box.twist))
                }
                var drag = try XCTUnwrap(E.Posing.Drag(skeleton, placement: placement, pose: stand, joint: hand, pinned: []))
                let target = world(hand, goal, placement)
                let answer = drag.moved(by: target - drag.grabbed)
                assertNear(world(hand, answer.pose, answer.placement), target, accuracy: 0.01, "\(side) hand reaches")
                assertNear(world(shoulder, answer.pose, answer.placement), world(shoulder, stand, placement),
                           accuracy: 1e-5, "\(side) shoulder stays")
                XCTAssertEqual(answer.placement, placement, "a hand's drag does not move the figure")
                assertInsideBoxes(answer.pose, "\(side)")
            }
        }
    }

    /// **Out of reach, the hand stops at full stretch, pointing at the finger**, inside every box — the arm never
    /// tears.
    func testAHandDraggedOutOfReachStopsAtFullStretch() throws {
        let hand = try joint(Hand.wrist(.right)), shoulder = try joint(M.J.shoulder(.right))
        let chain = try XCTUnwrap(rig.chain(.armR))
        var drag = try XCTUnwrap(E.Posing.Drag(skeleton, placement: .identity, pose: stand, joint: hand, pinned: []))
        let base = world(shoulder, stand, .identity)
        let far = base + E.Vec3(-3, 0.4, 1)
        let answer = drag.moved(by: far - drag.grabbed)
        let reached = world(hand, answer.pose, answer.placement)
        XCTAssertEqual(E.length(reached - base), rig.reach(chain, answer.pose).upperBound, accuracy: 0.01, "full stretch")
        XCTAssertGreaterThan(E.dot(E.normalize(reached - base), E.normalize(far - base)), 0.99, "toward the finger")
        assertInsideBoxes(answer.pose, "out of reach")
    }

    /// **The aimed bone's end follows the finger**: the shoulder's dot drags the elbow where the upper arm can turn it.
    func testAShoulderDotTurnsTheUpperArmSoTheElbowFollows() throws {
        let shoulder = try joint(M.J.shoulder(.left)), elbow = try joint(M.J.elbow(.left))
        var drag = try XCTUnwrap(E.Posing.Drag(skeleton, placement: placement, pose: stand, joint: shoulder, pinned: []))
        XCTAssertEqual(drag.grabbed, world(elbow, stand, placement), "the grabbed point is the bone's far end")
        var raised = stand
        raised[shoulder].bend = 80
        let target = world(elbow, raised, placement)
        let answer = drag.moved(by: target - drag.grabbed)
        assertNear(world(elbow, answer.pose, answer.placement), target, accuracy: 0.01, "the elbow follows")
        assertNear(world(shoulder, answer.pose, answer.placement), world(shoulder, stand, placement), accuracy: 1e-5,
                   "the shoulder itself stays")
    }

    // MARK: Pins

    /// **Pin both feet and drag the pelvis down: the feet stay and the knees bend** (§5.3, Q6) — the owner's
    /// example, through the dot's drag. Unpinned, the feet go down with the pelvis.
    ///
    /// Mutation: `Drag` holding no pins (`pins = []`) fails "the feet stay".
    func testPinnedFeetStayWhileThePelvisIsDraggedDown() throws {
        let pelvis = try joint(M.J.pelvis)
        let feet = try M.Side.allCases.map { try joint(M.J.ankle($0)) }
        let knee = try joint(M.J.knee(.left))
        var pinned = try XCTUnwrap(E.Posing.Drag(skeleton, placement: placement, pose: stand, joint: pelvis,
                                                 pinned: [.legL, .legR]))
        let down = E.Vec3(0, -0.3, 0.05)
        let answer = pinned.moved(by: down)
        assertNear(answer.placement.position, placement.position + down, accuracy: 1e-4, "the pelvis went down")
        for foot in feet {
            assertNear(world(foot, answer.pose, answer.placement), world(foot, stand, placement), accuracy: 1e-3,
                       "\(skeleton.joints[foot].name) stays")
        }
        XCTAssertGreaterThan(answer.pose[knee].bend, stand[knee].bend + 20, "the knees bent")
        assertInsideBoxes(answer.pose, "crouch")

        var free = try XCTUnwrap(E.Posing.Drag(skeleton, placement: placement, pose: stand, joint: pelvis, pinned: []))
        let loose = free.moved(by: down)
        assertNear(world(feet[0], loose.pose, loose.placement), world(feet[0], stand, placement) + down, accuracy: 1e-4,
                   "unpinned, the feet go with the pelvis")
    }

    /// **A pinned hand stays while the chest bends** — the arm, hanging from the chest, is re-solved to its pin after
    /// the spine — and the other hand, unpinned, goes with the chest.
    func testAPinnedHandStaysWhileTheChestDotBendsTheSpine() throws {
        let neck = try joint(M.J.neck)
        let left = try joint(Hand.wrist(.left)), right = try joint(Hand.wrist(.right))
        var bent = stand
        bent[try joint(M.J.elbow(.left))].bend = 60
        var drag = try XCTUnwrap(E.Posing.Drag(skeleton, placement: placement, pose: bent, joint: neck, pinned: [.armL]))
        let forward = placement.matrix.transformDirection(E.Vec3(0, -0.05, 0.2))
        let answer = drag.moved(by: forward)
        assertNear(world(left, answer.pose, answer.placement), world(left, bent, placement), accuracy: 1e-3,
                   "the pinned hand stays")
        XCTAssertGreaterThan(E.length(world(right, answer.pose, answer.placement) - world(right, bent, placement)), 0.05,
                             "the free hand went with the chest")
        XCTAssertGreaterThan(E.length(world(neck, answer.pose, answer.placement) - world(neck, bent, placement)), 0.05,
                             "the chest bent")
        assertInsideBoxes(answer.pose, "lean")
    }

    /// **A pin on the limb under the finger follows it**: dragging a pinned hand moves it (the pin is re-anchored at
    /// the next drag's start).
    func testAPinOnTheDraggedLimbFollowsTheFinger() throws {
        let hand = try joint(Hand.wrist(.left))
        var drag = try XCTUnwrap(E.Posing.Drag(skeleton, placement: placement, pose: stand, joint: hand, pinned: [.armL]))
        XCTAssertTrue(drag.pins.isEmpty, "the dragged limb's own pin does not hold it")
        let answer = drag.moved(by: E.Vec3(0, 0.2, 0.15))
        XCTAssertGreaterThan(E.length(world(hand, answer.pose, answer.placement) - world(hand, stand, placement)), 0.1)
    }
}
