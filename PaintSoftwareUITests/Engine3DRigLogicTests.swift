import XCTest

/// FIGURE_3D.md E3: the rig solver (`Engine3D/Core/Rig.swift`) — two-bone IK that keeps its bend side,
/// FABRIK with limit boxes, pins held while the root moves, chains by role, FK clamped to the boxes. The
/// oracle is forward kinematics: every target is a point some legal pose puts the effector at, or one
/// placed beyond the closed-form reach.
final class Engine3DRigLogicTests: XCTestCase {
    typealias E = Engine3D
    typealias M = Mannequin

    private let skeleton = M.skeleton(.man)
    private var rig: E.Rig { E.Rig(skeleton) }

    /// A legal pose: each of `joints` at a random angle inside its box (a free axis within ±`free`°),
    /// every other joint at `base`'s angles.
    private func randomPose(_ joints: [Int], _ generator: inout Engine3DFixtures.Seeded, base: [E.JointAngles]? = nil,
                            skeleton: E.Skeleton? = nil, free: Float = 60) -> [E.JointAngles] {
        let skeleton = skeleton ?? self.skeleton
        var pose = base ?? Array(repeating: .zero, count: skeleton.joints.count)
        func pick(_ limit: E.AxisLimit) -> Float {
            switch limit {
            case .free: return .random(in: -free...free, using: &generator)
            case .range(let lower, let upper): return lower == upper ? lower : .random(in: lower...upper, using: &generator)
            }
        }
        for j in joints {
            let box = skeleton.joints[j].limits
            pose[j] = E.JointAngles(bend: pick(box.bend), side: pick(box.side), twist: pick(box.twist))
        }
        return pose
    }

    private func assertInsideBoxes(_ pose: [E.JointAngles], _ skeleton: E.Skeleton, _ message: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        for (joint, angles) in zip(skeleton.joints, pose) {
            let box = joint.limits
            for (axis, value, limit) in [("bend", angles.bend, box.bend), ("side", angles.side, box.side), ("twist", angles.twist, box.twist)] {
                if case .range(let lower, let upper) = limit {
                    XCTAssert(value >= lower - 1e-3 && value <= upper + 1e-3,
                              "\(message): \(joint.name).\(axis) \(value) outside \(lower)…\(upper)", file: file, line: line)
                }
            }
        }
    }

    // MARK: Readings

    /// The solver's one conversion: a rotation read back as Bend · Side · Twist — both readings, near the
    /// gimbal too — gives the same rotation.
    func testEveryReadingOfARotationIsThatRotation() {
        var generator = Engine3DFixtures.Seeded(seed: 1)
        var cases = (0..<300).map { _ in
            E.JointAngles(bend: .random(in: -180...180, using: &generator), side: .random(in: -180...180, using: &generator),
                          twist: .random(in: -180...180, using: &generator))
        }
        cases += [E.JointAngles(bend: 30, side: 90, twist: 20), E.JointAngles(bend: -40, side: -90, twist: 70)]
        for angles in cases {
            let q = angles.rotation
            let readings = E.JointAngles.readings(of: q, near: angles)
            XCTAssertFalse(readings.isEmpty)
            for reading in readings {
                for axis in [E.Vec3(1, 0, 0), E.Vec3(0, 1, 0), E.Vec3(0, 0, 1)] {
                    assertNear(reading.rotation.rotate(axis), q.rotate(axis), accuracy: 1e-4, "\(angles) read as \(reading)")
                }
            }
        }
    }

    // MARK: Chains by role

    /// The C1 skeleton carries every role chain, each a parent line ending on its effector's role; a
    /// skeleton without the roles has none, and a role-less chain is walked between any two joints.
    func testRoleChainsFindTheirJoints() throws {
        let names = { (chain: E.Chain) in chain.joints.map { self.skeleton.joints[$0].name } + [self.skeleton.joints[chain.effector].name] }
        XCTAssertEqual(names(try XCTUnwrap(rig.chain(.armL))), [M.J.shoulder(.left), M.J.elbow(.left), Hand.wrist(.left)])
        XCTAssertEqual(names(try XCTUnwrap(rig.chain(.legR))), [M.J.hip(.right), M.J.knee(.right), M.J.ankle(.right)])
        XCTAssertEqual(names(try XCTUnwrap(rig.chain(.head))), [M.J.spine, M.J.chest, M.J.neck, M.J.head])
        for role in E.RoleChain.allCases { XCTAssertNotNil(rig.chain(role), "\(role)") }

        let tail = Self.tail
        XCTAssertNil(E.Rig(tail).chain(.armL), "no roles, no role chain")
        let walked = try XCTUnwrap(E.Rig(tail).chain(from: 1, to: 4))
        XCTAssertEqual(walked.joints, [1, 2, 3])
        XCTAssertNil(E.Rig(tail).chain(from: 3, to: 1), "the start must be above the effector")

        // Roles that are not one parent line (a forearm hung from the chest) make no chain.
        var broken = skeleton
        broken.joints[try XCTUnwrap(broken.index(of: .lowerArmL))].parent = try XCTUnwrap(broken.index(of: .chest))
        XCTAssertNil(E.Rig(broken).chain(.armL))
        XCTAssertNotNil(E.Rig(broken).chain(.armR))
    }

    // MARK: Two bones

    /// The E3 gate: a target some legal pose reaches is reached within 0.01 units — for both arms and
    /// both legs, from a different start pose each time.
    func testTwoBoneReachesAReachableTarget() throws {
        var generator = Engine3DFixtures.Seeded(seed: 2)
        for role in [E.RoleChain.armL, .armR, .legL, .legR] {
            let chain = try XCTUnwrap(rig.chain(role))
            var worst: Float = 0
            for _ in 0..<150 {
                let goal = randomPose(chain.joints, &generator)
                let target = rig.effector(chain, goal)
                let start = randomPose(chain.joints, &generator)
                let solved = rig.solve(chain, to: target, from: start)
                worst = max(worst, E.length(rig.effector(chain, solved) - target))
                assertInsideBoxes(solved, skeleton, "\(role)")
            }
            XCTAssertLessThan(worst, 0.01, "\(role): worst miss")
        }
        // A hand whose point is off the forearm's axis (a fingertip), with the forearm turned: the hinge
        // holds the turn it is given and lands the point anywhere that turn can reach.
        var joints = Engine3DFixtures.armSkeleton.joints
        joints[1].limits.twist = .range(lower: -90, upper: 90)
        joints.append(E.Joint(name: "hand", parent: 1, rest: E.RigidTransform(translation: E.Vec3(0, 1, 0), rotation: .identity)))
        let arm = E.Skeleton(joints: joints), armRig = E.Rig(arm)
        let chain = try XCTUnwrap(armRig.chain(from: 0, to: 2, offset: E.Vec3(0.3, 0.2, 0)))
        XCTAssertTrue(armRig.isTwoBone(chain))
        for _ in 0..<100 {
            let goal = randomPose([0, 1], &generator, skeleton: arm)
            let target = armRig.effector(chain, goal)
            var start = randomPose([0, 1], &generator, skeleton: arm)
            start[1].twist = goal[1].twist
            let solved = armRig.solve(chain, to: target, from: start)
            XCTAssertLessThan(E.length(armRig.effector(chain, solved) - target), 0.01)
            XCTAssertEqual(solved[1].twist, start[1].twist, accuracy: 1e-4, "the forearm's turn is held")
        }
    }

    /// The E3 gate: out of reach, the effector goes to the nearest point the limb can reach — straight
    /// toward a far target at full stretch, and toward a target at the shoulder at the elbow's tightest fold.
    func testAnUnreachableTargetGivesTheNearestReachablePoint() throws {
        var generator = Engine3DFixtures.Seeded(seed: 3)
        for role in [E.RoleChain.armL, .legR] {
            let chain = try XCTUnwrap(rig.chain(role))
            let reach = rig.reach(chain, Array(repeating: .zero, count: skeleton.joints.count))
            for _ in 0..<40 {
                // A direction a legal pose points the straight limb in, then a target three reaches away.
                var straight = randomPose([chain.joints[0]], &generator)
                straight[chain.joints[1]] = .zero
                let model = skeleton.forwardKinematics(straight)
                let base = model[chain.joints[0]].transformPoint(.zero)
                let direction = E.normalize(rig.effector(chain, straight) - base)
                let solved = rig.solve(chain, to: base + 3 * reach.upperBound * direction, from: randomPose(chain.joints, &generator))
                assertNear(rig.effector(chain, solved), base + reach.upperBound * direction, accuracy: 0.01, "\(role) far")
            }
            // Too near: the shoulder-to-hand distance can go no lower than the fold's.
            let base = skeleton.forwardKinematics(Array(repeating: .zero, count: skeleton.joints.count))[chain.joints[0]].transformPoint(.zero)
            let folded = rig.solve(chain, to: base + E.Vec3(0, 0, 0.001), from: Array(repeating: .zero, count: skeleton.joints.count))
            XCTAssertEqual(E.length(rig.effector(chain, folded) - base), reach.lowerBound, accuracy: 0.01, "\(role) near")
            XCTAssertGreaterThan(reach.lowerBound, 0.05, "\(role): the fold's limit keeps the hand off the shoulder")
        }
    }

    /// The E3 gate: no elbow flip across a 100-step drag sweep. The hand is dragged across the body, up
    /// past the head and out to full stretch and back; the elbow never jumps — it moves no more than the
    /// geometry needs from one step to the next — and its plane never turns over.
    func testNoElbowFlipAcrossADragSweep() throws {
        let chain = try XCTUnwrap(rig.chain(.armR))
        var pose = Array(repeating: E.JointAngles.zero, count: skeleton.joints.count)
        pose[chain.joints[1]].bend = 30
        let shoulder = skeleton.forwardKinematics(pose)[chain.joints[0]].transformPoint(.zero)
        let reach = rig.reach(chain, pose).upperBound
        var lastElbow: E.Vec3?, lastNormal: E.Vec3?
        for step in 0...100 {
            let t = Float(step) / 100 * 2 * .pi
            // A loop in front of the body, out to 1.1 reaches at its widest.
            let target = shoulder + reach * E.Vec3(-0.5 + 0.6 * cos(t), 0.6 * sin(t), 0.5 + 0.6 * abs(sin(t / 2)))
            let previousHand = rig.effector(chain, pose)
            pose = rig.solve(chain, to: target, from: pose)
            let model = skeleton.forwardKinematics(pose)
            let elbow = model[chain.joints[1]].transformPoint(.zero), hand = rig.effector(chain, pose)
                        if let lastElbow {
                XCTAssertLessThan(E.length(elbow - lastElbow), 4 * E.length(hand - previousHand) + 0.01, "step \(step): the elbow jumped")
            }
            // The arm's plane (shoulder, elbow, hand) keeps facing the same way.
            let normal = E.cross(elbow - shoulder, hand - shoulder)
            if E.length(normal) > 1e-3 {
                if let lastNormal { XCTAssertGreaterThan(E.dot(E.normalize(normal), lastNormal), 0.5, "step \(step): the plane flipped") }
                lastNormal = E.normalize(normal)
            }
            lastElbow = elbow
        }
    }

    /// A hinge with no limit on its Bend keeps the side it bends to: dragged out to straight and back in, a chain
    /// bent the negative way stays negative — the tie at straight breaks toward the side it came from.
    func testAFreeHingeKeepsItsBendSide() throws {
        var joints = Engine3DFixtures.armSkeleton.joints
        joints[1].limits.bend = .free
        joints.append(E.Joint(name: "hand", parent: 1, rest: E.RigidTransform(translation: E.Vec3(0, 1, 0), rotation: .identity)))
        let arm = E.Skeleton(joints: joints)
        let rig = E.Rig(arm)
        let chain = try XCTUnwrap(rig.chain(from: 0, to: 2))
        // From straight there is no side yet: it bends the positive way, the way the body bends.
        let fromStraight = rig.solve(chain, to: E.Vec3(0, 1.5, 0.3), from: Array(repeating: .zero, count: 3))
        XCTAssertGreaterThan(fromStraight[1].bend, 1)
        var pose = [E.JointAngles(), E.JointAngles(bend: -40), E.JointAngles()]
        for step in 0...100 {
            // Out past full stretch (2) and back.
            let target = E.Vec3(0, 1.2 + 0.95 * sin(Float(step) / 100 * .pi), 0.3)
            pose = rig.solve(chain, to: target, from: pose)
            XCTAssertLessThan(pose[1].bend, 0, "step \(step): the hinge flipped to the other side")
            XCTAssertLessThan(E.length(rig.effector(chain, pose) - target), max(E.length(target) - 2, 0) + 0.01, "step \(step)")
        }
        // A knee-like hinge whose box ends a hair past straight: out of reach from just inside that end,
        // keeping the side would leave the box, so it goes straight instead.
        var knee = joints
        knee[1].limits.bend = .range(lower: -150, upper: 0.3)
        let kneeRig = E.Rig(E.Skeleton(joints: knee))
        let stretched = kneeRig.solve(chain, to: E.Vec3(0, 3, 0.1), from: [E.JointAngles(), E.JointAngles(bend: 0.2), E.JointAngles()])
        assertInsideBoxes(stretched, E.Skeleton(joints: knee), "past straight")
        XCTAssertEqual(stretched[1].bend, 0, accuracy: 1e-3, "straight")
    }

    /// The kept side gives way only when it cannot reach: a free hinge under a first joint that may bend
    /// only 0…10°, bent the positive way, reaches a target that needs it bent the negative way.
    func testTheOtherSideIsTakenOnlyWhenTheKeptOneCannotReach() throws {
        let arm = E.Skeleton(joints: [
            E.Joint(name: "upper", parent: nil, rest: .identity,
                    limits: E.LimitBox(bend: .range(lower: 0, upper: 10), side: .fixed, twist: .fixed)),
            E.Joint(name: "elbow", parent: 0, rest: E.RigidTransform(translation: E.Vec3(0, 1, 0), rotation: .identity),
                    limits: E.LimitBox(bend: .free, side: .fixed, twist: .fixed)),
            E.Joint(name: "hand", parent: 1, rest: E.RigidTransform(translation: E.Vec3(0, 1, 0), rotation: .identity)),
        ])
        let rig = E.Rig(arm)
        let chain = try XCTUnwrap(rig.chain(from: 0, to: 2))
        let start = [E.JointAngles(), E.JointAngles(bend: 30), E.JointAngles()]
        let kept = rig.effector(chain, [E.JointAngles(bend: 5), E.JointAngles(bend: 60), E.JointAngles()])
        XCTAssertGreaterThan(rig.solve(chain, to: kept, from: start)[1].bend, 0, "reachable on its side: kept")
        let other = rig.effector(chain, [E.JointAngles(bend: 5), E.JointAngles(bend: -60), E.JointAngles()])
        let solved = rig.solve(chain, to: other, from: start)
        XCTAssertLessThan(E.length(rig.effector(chain, solved) - other), 0.01)
        XCTAssertEqual(solved[1].bend, -60, accuracy: 0.01)
    }

    /// The elbow dot (§5.3) swings the arm's plane about the shoulder–hand line: the hand does not move,
    /// and the elbow comes round toward the dot's point.
    func testTheElbowDotSwingsThePlaneAndLeavesTheHand() throws {
        let chain = try XCTUnwrap(rig.chain(.armL))
        var generator = Engine3DFixtures.Seeded(seed: 5)
        var swung = 0
        for _ in 0..<40 {
            var pose = randomPose(chain.joints, &generator)
            pose[chain.joints[1]].bend = .random(in: 40...120, using: &generator)
            let model = skeleton.forwardKinematics(pose)
            let shoulder = model[chain.joints[0]].transformPoint(.zero), elbow = model[chain.joints[1]].transformPoint(.zero)
            let hand = rig.effector(chain, pose)
            let point = elbow + 0.3 * E.normalize(E.cross(hand - shoulder, elbow - shoulder))
            let after = rig.swivel(chain, toward: point, from: pose)
            assertNear(rig.effector(chain, after), hand, accuracy: 1e-4, "the hand stays")
            assertInsideBoxes(after, skeleton, "swivel")
            let newElbow = skeleton.forwardKinematics(after)[chain.joints[1]].transformPoint(.zero)
            XCTAssertLessThanOrEqual(E.length(newElbow - point), E.length(elbow - point) + 1e-4, "the elbow does not go away")
            if E.length(newElbow - elbow) > 0.01 { swung += 1 }
            // The hand dragged on from there keeps the plane the dot set: the shoulder turns the least
            // from where it is, not from rest.
            let dragged = rig.solve(chain, to: hand + E.Vec3(0.002, -0.001, 0.001), from: after)
            let draggedElbow = skeleton.forwardKinematics(dragged)[chain.joints[1]].transformPoint(.zero)
            XCTAssertLessThan(E.length(draggedElbow - newElbow), 0.01, "a drag after a swivel keeps the swivel")
        }
        XCTAssertGreaterThan(swung, 20, "most swings are legal and move the elbow")
    }

    // MARK: FABRIK

    /// The E3 gate: a chain with no roles — a five-joint tail — is solved by FABRIK: every target a legal
    /// pose reaches is reached within 0.01, inside every box.
    func testARoleLessChainSolvesByFABRIK() throws {
        let tail = Self.tail
        let rig = E.Rig(tail)
        let chain = try XCTUnwrap(rig.chain(from: 0, to: 4))
        var generator = Engine3DFixtures.Seeded(seed: 6)
        var worst: Float = 0
        for _ in 0..<100 {
            let target = rig.effector(chain, randomPose(chain.joints, &generator, skeleton: tail))
            let solved = rig.solve(chain, to: target, from: randomPose(chain.joints, &generator, skeleton: tail))
            worst = max(worst, E.length(rig.effector(chain, solved) - target))
            assertInsideBoxes(solved, tail, "tail")
        }
        XCTAssertLessThan(worst, 0.01)
        // An effector off the bone on a joint whose Side turns one way only: pointing it takes the other
        // of the two Side readings that line it up.
        let lopsided = E.Skeleton(joints: [
            E.Joint(name: "j", parent: nil, rest: .identity,
                    limits: E.LimitBox(bend: .range(lower: -30, upper: 30), side: .range(lower: -150, upper: -60), twist: .fixed)),
            E.Joint(name: "e", parent: 0, rest: E.RigidTransform(translation: E.Vec3(0, 1, 0), rotation: .identity))])
        let one = E.Rig(lopsided)
        let offAxis = try XCTUnwrap(one.chain(from: 0, to: 1, offset: E.Vec3(1, 0, 0)))
        for _ in 0..<40 {
            let target = one.effector(offAxis, randomPose([0], &generator, skeleton: lopsided))
            let solved = one.solve(offAxis, to: target, from: Array(repeating: .zero, count: 2))
            XCTAssertLessThan(E.length(one.effector(offAxis, solved) - target), 0.01, "off-axis")
            assertInsideBoxes(solved, lopsided, "off-axis")
        }
    }

    /// The head and chest dots bend the trunk through its tight boxes (§5.2): reachable targets are
    /// reached within 0.01, and the spine stays inside its boxes.
    func testTheTrunkChainsReachWithinTheirBoxes() throws {
        var generator = Engine3DFixtures.Seeded(seed: 7)
        for role in [E.RoleChain.spine, .head] {
            let chain = try XCTUnwrap(rig.chain(role))
            var worst: Float = 0
            for _ in 0..<OracleSweep.count(release: 100, debug: 20) {
                let target = rig.effector(chain, randomPose(chain.joints, &generator))
                let solved = rig.solve(chain, to: target, from: randomPose(chain.joints, &generator))
                worst = max(worst, E.length(rig.effector(chain, solved) - target))
                assertInsideBoxes(solved, skeleton, "\(role)")
            }
            XCTAssertLessThan(worst, 0.01, "\(role)")
        }
        // A drag of the head dot round a loop never winds a twist into the back: the trunk bends and
        // leans, and every joint keeps the turn it started with.
        let head = try XCTUnwrap(rig.chain(.head))
        let start = Array(repeating: E.JointAngles.zero, count: skeleton.joints.count)
        let top = rig.effector(head, start)
        var pose = start
        for step in 0...100 {
            let t = Float(step) / 100 * 2 * .pi
            pose = rig.solve(head, to: top + E.Vec3(0.35 * sin(t), -0.1, 0.35 * cos(t)), from: pose)
            for j in head.joints { XCTAssertEqual(pose[j].twist, 0, accuracy: 1e-3, "step \(step): \(skeleton.joints[j].name) twisted") }
        }
    }

    // MARK: Boxes

    /// The E3 gate: no angle ever leaves its box — whatever the target (anywhere, reachable or not), for
    /// every chain, the swivel, several goals at once and the FK sliders.
    func testNoAngleEverLeavesItsBox() throws {
        var generator = Engine3DFixtures.Seeded(seed: 8)
        let chains = try E.RoleChain.allCases.map { try XCTUnwrap(rig.chain($0)) }
        var pose = Array(repeating: E.JointAngles.zero, count: skeleton.joints.count)
        for trial in 0..<200 {
            let chain = chains[trial % chains.count]
            let target = E.Vec3(.random(in: -3...3, using: &generator), .random(in: -1...4, using: &generator),
                                .random(in: -3...3, using: &generator))
            pose = rig.solve(chain, to: target, from: pose)
            assertInsideBoxes(pose, skeleton, "solve \(trial)")
            if rig.isTwoBone(chain) {
                pose = rig.swivel(chain, toward: E.Vec3(target.x, 0, target.z), from: pose)
                assertInsideBoxes(pose, skeleton, "swivel \(trial)")
            }
        }
        let goals = chains.map { E.Goal(chain: $0, target: E.Vec3(0.5, 3, -2)) }
        assertInsideBoxes(rig.solve(goals, from: pose), skeleton, "all goals")
        // FK: the sliders clamp; an out-of-box start is clamped before any solve uses it.
        let shoulder = try XCTUnwrap(skeleton.index(named: M.J.shoulder(.left)))
        let set = rig.setting(shoulder, to: E.JointAngles(bend: 999, side: -999, twist: 45), in: pose)
        XCTAssertEqual(set[shoulder], E.JointAngles(bend: 180, side: -45, twist: 45))
        let wild = Array(repeating: E.JointAngles(bend: 500, side: 500, twist: 500), count: skeleton.joints.count)
        assertInsideBoxes(rig.solve(chains[0], to: E.Vec3(0, 1, 1), from: wild), skeleton, "wild start")
    }

    // MARK: Pins

    /// The E3 gate: pins hold within 1e-4 while the root moves. Both feet and the left hand are pinned
    /// where they stand; the figure is dragged down into a crouch, sideways and turned; after every step
    /// each pinned effector is on its pin.
    func testPinsHoldWhileTheRootMoves() throws {
        let legs = try [E.RoleChain.legL, .legR].map { try XCTUnwrap(rig.chain($0)) }
        let hand = try XCTUnwrap(rig.chain(.armL))
        var pose = M.Figure(pose: .stand).angles(for: skeleton)
        var placement = E.Placement(position: E.Vec3(0.2, 0, -0.1), yaw: 15)
        let pins = (legs + [hand]).map { chain in E.Pin(chain: chain, point: placement.matrix.transformPoint(rig.effector(chain, pose))) }
        let start = placement.position
        for step in 1...60 {
            let t = Float(step) / 60
            let wanted = start + E.Vec3(0.12 * sin(t * 3), -0.35 * t, 0.08 * t)
            (placement, pose) = rig.movingRoot(placement, to: wanted, pose: pose, pins: pins)
            assertNear(placement.position, wanted, accuracy: 1e-5, "step \(step): a crouch is in reach")
            for pin in pins {
                assertNear(placement.matrix.transformPoint(rig.effector(pin.chain, pose)), pin.point, accuracy: 1e-4,
                           "step \(step): \(skeleton.joints[pin.chain.effector].name)")
            }
            assertInsideBoxes(pose, skeleton, "step \(step)")
        }
        let knee = try XCTUnwrap(skeleton.index(named: M.J.knee(.left)))
        XCTAssertGreaterThan(pose[knee].bend, 30, "the knees bent")
    }

    /// Several goals solve root first (§5.3): the head pulled forward and the left hand pinned — the
    /// spine bends, and the arm, which hangs from the chest, is solved after it, so the hand stays on its
    /// pin, whatever order the goals came in.
    func testGoalsSolveTheTrunkBeforeTheLimbs() throws {
        let head = try XCTUnwrap(rig.chain(.head)), arm = try XCTUnwrap(rig.chain(.armL))
        let rest = Array(repeating: E.JointAngles.zero, count: skeleton.joints.count)
        var bent = rest
        bent[arm.joints[1]].bend = 50
        let pin = E.Goal(chain: arm, target: rig.effector(arm, bent))
        let lean = E.Goal(chain: head, target: rig.effector(head, rest) + E.Vec3(0, -0.05, 0.25))
        for goals in [[pin, lean], [lean, pin]] {
            let solved = rig.solve(goals, from: bent)
            XCTAssertLessThan(E.length(rig.effector(arm, solved) - pin.target), 1e-4, "the hand stays pinned")
            XCTAssertGreaterThan(solved[head.joints[0]].bend + solved[head.joints[1]].bend, 10, "the trunk leaned")
        }
    }

    /// Out of reach, the root stops at full stretch rather than tearing a leg: lifted a metre with both
    /// feet pinned, it rises only until a leg is straight, and the feet stay on their pins.
    func testTheRootStopsAtFullStretch() throws {
        let legs = try [E.RoleChain.legL, .legR].map { try XCTUnwrap(rig.chain($0)) }
        var pose = M.Figure(pose: .stand).angles(for: skeleton)
        for side in M.Side.allCases { pose[try XCTUnwrap(skeleton.index(named: M.J.knee(side)))].bend = 40 }
        var placement = E.Placement.identity
        let pins = legs.map { E.Pin(chain: $0, point: rig.effector($0, pose)) }
        (placement, pose) = rig.movingRoot(placement, to: E.Vec3(0, 1, 0), pose: pose, pins: pins)
        XCTAssertGreaterThan(placement.position.y, 0.02, "it rose")
        XCTAssertLessThan(placement.position.y, 0.3, "and stopped")
        var straightest: Float = .infinity
        for (chain, pin) in zip(legs, pins) {
            assertNear(placement.matrix.transformPoint(rig.effector(chain, pose)), pin.point, accuracy: 1e-4, "the foot stays")
            let base = placement.matrix.transformPoint(skeleton.forwardKinematics(pose)[chain.joints[0]].transformPoint(.zero))
            straightest = min(straightest, rig.reach(chain, pose).upperBound - E.length(pin.point - base))
        }
        XCTAssertEqual(straightest, 0, accuracy: 1e-3, "one leg is at full stretch")
        // A move back down from there is free again.
        let lower = placement.position - E.Vec3(0, 0.1, 0)
        XCTAssertEqual(rig.movingRoot(placement, to: lower, pose: pose, pins: pins).placement.position, lower)

        // Down through the floor it stops too, where a knee folds no further, the feet still on their pins.
        let crouched = rig.movingRoot(placement, to: E.Vec3(0, -2, 0), pose: pose, pins: pins)
        XCTAssertGreaterThan(crouched.placement.position.y, -0.9, "it stopped before the floor")
        XCTAssertLessThan(crouched.placement.position.y, -0.3, "after a deep crouch")
        for (chain, pin) in zip(legs, pins) {
            assertNear(crouched.placement.matrix.transformPoint(rig.effector(chain, crouched.pose)), pin.point, accuracy: 1e-3, "the foot stays")
        }
        assertInsideBoxes(crouched.pose, skeleton, "crouch")

        // A pin already out of reach does not freeze the root: it moves as far as no pin goes further out.
        let arm = try XCTUnwrap(rig.chain(.armL))
        let far = E.Pin(chain: arm, point: rig.effector(arm, pose) + E.Vec3(0, 0, 2))
        let toward = E.Placement.identity.position + E.Vec3(0, 0, 0.2)
        XCTAssertEqual(rig.movingRoot(.identity, to: toward, pose: pose, pins: [far]).placement.position, toward)
    }

    // MARK: Fixtures

    /// A five-joint chain with no roles, one unit a bone up +Y, each joint ±35° on Bend and Side and ±20°
    /// Twist — a tail on an imported model.
    static var tail: E.Skeleton {
        let box = E.LimitBox(bend: .range(lower: -35, upper: 35), side: .range(lower: -35, upper: 35), twist: .range(lower: -20, upper: 20))
        return E.Skeleton(joints: (0..<5).map { i in
            E.Joint(name: "t\(i)", parent: i == 0 ? nil : i - 1,
                    rest: E.RigidTransform(translation: E.Vec3(0, i == 0 ? 0 : 1, 0), rotation: .identity),
                    limits: i == 4 ? .free : box)
        })
    }
}
