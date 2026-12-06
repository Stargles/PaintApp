import XCTest

/// FIGURE_3D.md C1: the posable figure (`Engine3D/Content/Mannequin`) — the four bodies' proportions, a
/// role on every joint, the joint conventions, the rigid skin, the pose presets inside their limits, mesh
/// bytes pinned to `geometryVersion`, and a shot that frames the figure through the CPU renderer. Its
/// hands are `Hand`'s (`HandLogicTests`).
final class MannequinLogicTests: XCTestCase {
    typealias E = Engine3D
    typealias M = Mannequin

    /// The joints' transforms in the figure's space for `angles` by name (the rest elsewhere).
    private func pose(_ body: M.Body, _ angles: [String: E.JointAngles] = [:]) -> (E.Skeleton, [String: E.Mat4]) {
        let skeleton = M.skeleton(body)
        let model = skeleton.forwardKinematics(skeleton.joints.map { angles[$0.name] ?? .zero })
        return (skeleton, Dictionary(uniqueKeysWithValues: zip(skeleton.joints.map(\.name), model)))
    }

    private func point(_ m: E.Mat4?) -> E.Vec3 { m!.transformPoint(.zero) }

    // MARK: Bodies

    /// The C1 gate: each body, in each look, is its heads tall within 2 % — measured on the mesh, sole to
    /// crown over the head part's own chin-to-crown height.
    func testEachBodyIsItsHeadsTall() {
        for body in M.Body.allCases {
            let skeleton = M.skeleton(body)
            let head = UInt16(skeleton.index(of: .head)!)
            for look in M.Look.allCases {
                let mesh = M.mesh(body, look)
                guard case .rigid(let joints) = mesh.skin else { return XCTFail("the figure is rigidly skinned") }
                let all = mesh.bounds
                let headBounds = E.Bounds(points: zip(mesh.positions, joints).filter { $0.1 == head }.map(\.0))
                let heads = (all.max.y - all.min.y) / (headBounds.max.y - headBounds.min.y)
                XCTAssertEqual(heads, body.proportions.headsTall, accuracy: 0.02 * body.proportions.headsTall, "\(body) \(look)")
                XCTAssertEqual(all.min.y, 0, accuracy: 0.01, "\(body) \(look) stands on the floor")
                XCTAssertEqual(headBounds.max.y - headBounds.min.y, body.proportions.headHeight,
                               accuracy: 0.02 * body.proportions.headHeight, "\(body) \(look)")
            }
        }
    }

    /// The C1 gate: every joint carries its role, each role once — 21 body joints and 15 a hand — so the
    /// rig, presets and graph groups find every part by role (§3.4).
    func testEveryJointHasItsRole() throws {
        for body in M.Body.allCases {
            let skeleton = M.skeleton(body)
            try skeleton.validate()
            XCTAssertEqual(skeleton.joints.count, 21 + 2 * 15)
            XCTAssertEqual(Set(skeleton.joints.compactMap(\.role)), Set(E.JointRole.allCases), "\(body)")
            XCTAssertEqual(skeleton.joints.compactMap(\.role).count, skeleton.joints.count, "\(body)")
        }
    }

    // MARK: Joint conventions

    /// A bone runs along its joint's +Y: a joint with one child has that child straight up its own axis.
    func testEveryBoneRunsAlongItsJointsY() {
        let skeleton = M.skeleton(.woman)
        for (i, joint) in skeleton.joints.enumerated() {
            let children = skeleton.joints.filter { $0.parent == i }
            guard children.count == 1, let child = children.first else { continue }
            let t = child.rest.translation
            XCTAssertEqual(t.x, 0, accuracy: 1e-5, "\(joint.name) → \(child.name)")
            XCTAssertEqual(t.z, 0, accuracy: 1e-5, "\(joint.name) → \(child.name)")
            XCTAssertGreaterThan(t.y, 0, "\(joint.name) → \(child.name)")
        }
    }

    /// A positive Bend turns each bone the way the body bends most (§5.2's limits read that way), and a
    /// positive Side on the left takes the limb outward.
    func testAPositiveBendBendsTheWayTheBodyBends() {
        let body = M.Body.man
        let (_, rest) = pose(body)
        func moved(_ joint: String, _ angles: E.JointAngles, _ watched: String) -> E.Vec3 {
            let (_, posed) = pose(body, [joint: angles])
            return point(posed[watched]) - point(rest[watched])
        }
        XCTAssertGreaterThan(moved(M.J.elbow(.left), E.JointAngles(bend: 90), Hand.wrist(.left)).z, 0.1, "the forearm comes forward")
        XCTAssertLessThan(moved(M.J.knee(.right), E.JointAngles(bend: 90), M.J.ankle(.right)).z, -0.1, "the shin swings back")
        XCTAssertGreaterThan(moved(M.J.hip(.left), E.JointAngles(bend: 90), M.J.knee(.left)).z, 0.1, "the thigh comes forward")
        XCTAssertGreaterThan(moved(M.J.spine, E.JointAngles(bend: 20), M.J.head).z, 0.05, "the trunk leans forward")
        XCTAssertGreaterThan(moved(M.J.shoulder(.left), E.JointAngles(side: 90), M.J.elbow(.left)).x, 0.1, "the left arm goes out")
        XCTAssertGreaterThan(moved(M.J.clavicle(.left), E.JointAngles(bend: 30), M.J.shoulder(.left)).y, 0.01, "the shoulder lifts")
        XCTAssertLessThan(moved(M.J.ankle(.left), E.JointAngles(bend: 40), M.J.toe(.left)).y, -0.01, "the toes point down")
    }

    /// The right side is the left mirrored: the left's angles, with Side and Twist negated, put every
    /// right joint at the mirror image of its left twin.
    func testTheRightSideMirrorsTheLeft() {
        let skeleton = M.skeleton(.stylised)
        var angles = [String: E.JointAngles]()
        var generator = Engine3DFixtures.Seeded(seed: 7)
        for joint in skeleton.joints where joint.name.hasSuffix("L") {
            let a = E.JointAngles(bend: .random(in: -30...30, using: &generator), side: .random(in: -20...20, using: &generator),
                                  twist: .random(in: -20...20, using: &generator))
            angles[joint.name] = a
            angles[String(joint.name.dropLast()) + "R"] = Content3D.mirror(a)
        }
        let (_, posed) = pose(.stylised, angles)
        var pairs = 0
        for joint in skeleton.joints where joint.name.hasSuffix("L") {
            let left = point(posed[joint.name]), right = point(posed[String(joint.name.dropLast()) + "R"])
            assertNear(right, E.Vec3(-left.x, left.y, left.z), accuracy: 1e-4, joint.name)
            pairs += 1
        }
        XCTAssertEqual(pairs, 8 + 15)
    }

    // MARK: Presets

    /// Every pose preset names real joints and sits inside every limit box: §2 ruling 10's in-betweens
    /// stay legal only if the keys are. (The hand's presets: `HandLogicTests`.)
    func testEveryPresetStaysInsideItsLimits() {
        let skeleton = M.skeleton(.man)
        for (name, angles) in M.PosePreset.allCases.map({ ($0.rawValue, $0.angles) }) {
            XCTAssertFalse(angles.isEmpty, name)
            for (joint, a) in angles {
                guard let i = skeleton.index(named: joint) else { XCTFail("\(name) names no joint \(joint)"); continue }
                XCTAssertEqual(skeleton.joints[i].limits.clamp(a), a, "\(name): \(joint)")
            }
        }
    }

    // MARK: Mesh

    /// The skin is rigid and the skeleton wired as a body: bending the left elbow moves the vertices on
    /// the left elbow, wrist and fingers — named here, not walked from the skeleton — and not one other.
    func testBendingAnElbowMovesOnlyTheForearmAndHand() throws {
        let skeleton = M.skeleton(.man)
        var expected: Set<String> = [M.J.elbow(.left), Hand.wrist(.left)]
        for finger in Hand.Finger.allCases { for segment in 1...3 { expected.insert(Hand.joint(finger, segment, .left)) } }
        let mesh = M.mesh(.man, .wooden)
        try mesh.validate()
        guard case .rigid(let joints) = mesh.skin else { return XCTFail("rigid") }
        let rest = try deformed(mesh, skeleton, [:])
        let bent = try deformed(mesh, skeleton, [M.J.elbow(.left): E.JointAngles(bend: 80)])
        var moved = Set<String>(), still = 0
        for i in mesh.positions.indices {
            let name = skeleton.joints[Int(joints[i])].name
            if bent[i] != rest[i] { moved.insert(name) } else { still += 1 }
        }
        XCTAssertEqual(moved, expected)
        XCTAssertGreaterThan(still, mesh.positions.count / 2)
    }

    private func deformed(_ mesh: E.Mesh, _ skeleton: E.Skeleton, _ angles: [String: E.JointAngles]) throws -> [E.Vec3] {
        let model = skeleton.forwardKinematics(skeleton.joints.map { angles[$0.name] ?? .zero })
        let matrices = zip(model, skeleton.inverseBind).map { $0 * $1 }
        return try E.Skin.deform(mesh, matrices: matrices).positions
    }

    /// The C1 gate: a mesh's bytes are a pure function of body, look and `geometryVersion`. They repeat,
    /// and they match the pins below — a change to any builder must bump `Mannequin.geometryVersion` (the
    /// picture identity names the mesh by it, §2 ruling 4) and re-pin.
    func testMeshBytesArePinnedToTheGeometryVersion() {
        XCTAssertEqual(M.geometryVersion, 2, "re-pin the hashes below for the new version")
        let pins: [String: String] = [
            "man.wooden": "810f8459f7f1c333a03e210726912535",
            "man.smooth": "6d3aca511511f14cc34a3308bce27d50",
            "man.blocks": "50e7be61985a56597c51c8e527e000d3",
            "woman.wooden": "e5b2603ecf12e101f1ba744d71c9cdc0",
            "woman.smooth": "21d9f1013762b261d76540451b20b632",
            "woman.blocks": "88394af8bc5302a02cac915aff02312a",
            "child.wooden": "898b3cd166720b7928bc5d61eebbc88b",
            "child.smooth": "dd39604ae39c590b2d35558824e7889f",
            "child.blocks": "dfd69d3815a62f487539735b008d1389",
            "stylised.wooden": "56d015d72e4f663ab4ea67e06b70e2b0",
            "stylised.smooth": "e30efe0ab9a06d17eb0ad561528aa274",
            "stylised.blocks": "aeb7475bb0d60b110f6c2abc89e753fb",
        ]
        for body in M.Body.allCases {
            for look in M.Look.allCases {
                let first = hash(M.mesh(body, look)), second = hash(M.mesh(body, look))
                XCTAssertEqual(first, second, "\(body) \(look) repeats")
                XCTAssertEqual(first, pins["\(body).\(look)"], "\(body) \(look): bump geometryVersion and re-pin")
            }
        }
        XCTAssertEqual(M.meshID(.man, .wooden).rawValue, "mannequin.man.wooden.g2")
    }

    private func hash(_ mesh: E.Mesh) -> String {
        var h = E.StableHasher()
        mesh.positions.forEach { h.combine($0) }
        mesh.normals.forEach { h.combine($0) }
        mesh.indices.forEach { h.combine(UInt64($0)) }
        if case .rigid(let joints) = mesh.skin { joints.forEach { h.combine(UInt64($0)) } }
        return String(format: "%016llx%016llx", h.high, h.low)
    }

    // MARK: Through the renderer

    /// §5.7: a new figure stands in the middle, framed head to toe. Rendered by the CPU renderer at half
    /// the owner's 1080×810, it fills most of the height with a margin above and below, no part reaches
    /// past `fill` of the frame, and it sits across the middle.
    func testTheShotFramesTheFigureHeadToToe() throws {
        // Big enough that the step-back's few percent show in whole pixels; shaded, so no outline widens it.
        let canvas = E.CanvasSize(width: 540, height: 405), fill: Float = 0.86
        for body in M.Body.allCases {
            let (scene, meshes) = M.shot([(E.NodeID("fig1"), M.Figure(body: body, style: .shaded))], canvas: canvas, fill: fill)
            let render = try E.RenderScene(posed: scene.posed(atFrame: 0, channels: E.ChannelValues()), canvas: canvas, meshes: meshes)
            let image = try E.CPURenderer().render(render, window: .whole(canvas), pixelsPerPoint: 1, cancel: { false })
            let rows = (0..<image.height).filter { y in (0..<image.width).contains { image.bytes[(y * image.width + $0) * 4 + 3] > 0 } }
            let columns = (0..<image.width).filter { x in (0..<image.height).contains { image.bytes[($0 * image.width + x) * 4 + 3] > 0 } }
            let top = try XCTUnwrap(rows.first), bottom = try XCTUnwrap(rows.last)
            XCTAssertGreaterThan(top, 2, "\(body): a margin above the head")
            XCTAssertLessThan(bottom, image.height - 3, "\(body): a margin below the feet")
            XCTAssertGreaterThan(Float(bottom - top + 1), 0.78 * Float(image.height), "\(body) fills the height")
            let half = Float(image.height) / 2
            XCTAssertLessThanOrEqual(max(half - Float(top), Float(bottom + 1) - half), fill * half + 1,
                                     "\(body): no part reaches past `fill` of the frame (the bounds' nearer corners included)")
            let middle = Float(columns.first! + columns.last!) / 2
            XCTAssertEqual(middle, Float(image.width) / 2, accuracy: 4, "\(body) stands in the middle")
        }
    }
}
