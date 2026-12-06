import XCTest

/// FIGURE_3D.md E1: channels and the evaluator (`Engine3D/Core/Channels.swift`, `Evaluate.swift`) —
/// every animatable number named once, the source's value or the stored one, world transforms through
/// the tree, and a scene the engine cannot pose refused.
final class Engine3DEvaluateLogicTests: XCTestCase {
    typealias E = Engine3D
    private let f = Engine3DFixtures.figure

    /// The fixture's channels, exactly: the camera's eight numbers, the sun's three, the ambient's
    /// strength, the figure's seven placement numbers, the free arm joint's three angles and the elbow
    /// hinge's one (its fixed Side and Twist are not channels).
    func testTheSceneNamesEveryAnimatableNumberOnce() {
        let expected = ["cam.pivotX", "cam.pivotY", "cam.pivotZ", "cam.yaw", "cam.pitch", "cam.roll", "cam.distance", "cam.lens",
                        "sun.azimuth", "sun.elevation", "sun.strength",
                        "amb.strength",
                        "fig1.root.x", "fig1.root.y", "fig1.root.z", "fig1.root.yaw", "fig1.root.pitch", "fig1.root.roll", "fig1.root.scale",
                        "fig1.upper.bend", "fig1.upper.side", "fig1.upper.twist",
                        "fig1.elbow.bend"]
        XCTAssertEqual(Engine3DFixtures.scene().channels.map(\.rawValue), expected)
    }

    /// Each channel the scene lists is the one the evaluator writes: a distinct in-range value given for
    /// every channel comes back on exactly that number of the posed scene.
    func testEveryListedChannelIsWrittenWhereItIsRead() throws {
        let scene = Engine3DFixtures.scene()
        var values = [E.ChannelID: Float]()
        for (k, id) in scene.channels.enumerated() { values[id] = Float(k + 1) }
        let posed = try Engine3DFixtures.posed(scene, values)
        for node in posed.scene.nodes {
            for slot in node.channelSlots {
                XCTAssertEqual(slot.read(node), values[slot.id], "\(slot.id)")
            }
        }
        let fig = posed.scene[f]!
        XCTAssertEqual(fig.placement.position, E.Vec3(13, 14, 15))
        XCTAssertEqual(fig.skeleton!.pose[1], E.JointAngles(bend: 23))
        XCTAssertEqual(posed.camera.lens, 8)
        guard case .sun(let sun)? = posed.scene[Engine3DFixtures.sunNode]!.light else { return XCTFail("sun") }
        XCTAssertEqual([sun.azimuth, sun.elevation, sun.strength], [9, 10, 11])
    }

    /// A source with a value for one channel from frame 10 on.
    private struct Ramp: E.ChannelSource {
        let id: E.ChannelID
        init(_ id: E.ChannelID) { self.id = id }
        func value(of channel: E.ChannelID, atFrame frame: Double) -> Float? {
            channel == id && frame >= 10 ? Float(frame) : nil
        }
    }

    /// A channel the source has no value for keeps the stored number; one it has replaces it, at that
    /// frame only.
    func testTheSourceWinsAndNilKeepsTheStoredValue() throws {
        let scene = Engine3DFixtures.scene()
        let bend = E.ChannelID.joint(f, "upper", .bend)
        let before = try scene.posed(atFrame: 4, channels: Ramp(bend))
        XCTAssertEqual(before.scene[f]!.skeleton!.pose[0].bend, 10, "stored")
        let after = try scene.posed(atFrame: 12.5, channels: Ramp(bend))
        XCTAssertEqual(after.scene[f]!.skeleton!.pose[0].bend, 12.5)
        XCTAssertEqual(after.scene[f]!.skeleton!.pose[0].side, 5, "an unkeyed angle keeps its stored value")
        XCTAssertEqual(scene.nodes[3].skeleton!.pose[0].bend, 10, "evaluation leaves the scene alone")
    }

    /// World transforms compose down the tree: a child placed 2 along its parent's +X, under a parent
    /// at (0, 1, 0) yawed 90°, sits at (0, 1, −2).
    func testWorldTransformsComposeThroughParents() throws {
        var scene = Engine3DFixtures.scene()
        scene.nodes.append(E.Node(id: E.NodeID("parent"), placement: E.Placement(position: E.Vec3(0, 1, 0), yaw: 90)))
        scene.nodes.append(E.Node(id: E.NodeID("child"), parent: E.NodeID("parent"), placement: E.Placement(position: E.Vec3(2, 0, 0))))
        let posed = try Engine3DFixtures.posed(scene)
        assertNear(posed.world[5].transformPoint(.zero), E.Vec3(0, 1, -2), accuracy: 1e-5)
        // The elbow is one up the arm, which is bent 10° and turned 5° to the side, on a node at x = 0.5.
        let elbow = posed.jointWorld(node: 3, joint: 1).transformPoint(.zero)
        let expected = E.Vec3(0.5, 0, 0) + E.JointAngles(bend: 10, side: 5).rotation.rotate(E.Vec3(0, 1, 0))
        assertNear(elbow, expected, accuracy: 1e-6)
    }

    func testANonFiniteValueIsRefused() {
        XCTAssertThrowsError(try Engine3DFixtures.posed(Engine3DFixtures.scene(), [E.ChannelID.camera(Engine3DFixtures.cameraNode, .yaw): .nan])) {
            XCTAssertEqual($0 as? E.EngineError, .notFinite)
        }
    }

    /// Every refusal `Scene.validate` makes, each on a scene that differs from a valid one in one way.
    func testASceneTheEngineCannotPoseIsRefused() {
        typealias Edit = (inout E.Scene) -> Void
        let cases: [(Edit, E.EngineError)] = [
            ({ $0.nodes[3].id = E.NodeID("fig.1") }, .badID("fig.1")),
            ({ $0.nodes.append($0.nodes[3]) }, .duplicateNode("fig1")),
            ({ $0.nodes[3].parent = E.NodeID("nobody") }, .missingNode("nobody")),
            ({ $0.nodes.insert(E.Node(id: E.NodeID("kid"), parent: E.NodeID("fig1")), at: 0) }, .parentOrder("kid")),
            ({ $0.nodes[1].meshes = $0.nodes[3].meshes }, .componentConflict("sun")),
            ({ $0.nodes[0].light = .ambient(E.Light.Ambient()) }, .componentConflict("cam")),
            ({ $0.nodes[0].placement.yaw = 3 }, .lightOrCameraPlacement("cam")),
            ({ $0.nodes[2].parent = E.NodeID("cam") }, .lightOrCameraPlacement("amb")),
            ({ $0.nodes[3].skeleton!.pose.removeLast() }, .poseCount("fig1")),
            ({ $0.nodes[3].meshes[1].skin = E.NodeID("cam") }, .skinWithoutSkeleton("fig1 → cam")),
            ({ $0.camera = E.NodeID("sun") }, .missingNode("sun")),
        ]
        XCTAssertNoThrow(try Engine3DFixtures.scene().validate())
        for (edit, expected) in cases {
            var scene = Engine3DFixtures.scene()
            edit(&scene)
            XCTAssertThrowsError(try scene.posed(atFrame: 0, channels: E.ChannelValues()), "\(expected)") {
                XCTAssertEqual($0 as? E.EngineError, expected)
            }
        }
    }

    /// A render scene needs every mesh the scene names; a missing one is refused, not drawn as nothing.
    func testAMissingMeshIsRefused() throws {
        let posed = try Engine3DFixtures.posed()
        var meshes = Engine3DFixtures.meshes
        meshes[E.MeshID("plate.v1")] = nil
        XCTAssertThrowsError(try E.RenderScene(posed: posed, canvas: Engine3DFixtures.canvas, meshes: meshes)) {
            XCTAssertEqual($0 as? E.EngineError, .missingMesh("plate.v1"))
        }
        let render = try E.RenderScene(posed: posed, canvas: Engine3DFixtures.canvas, meshes: Engine3DFixtures.meshes)
        XCTAssertEqual(render.draws.map(\.node), [f, f])
        XCTAssertEqual(render.lights.count, 2)
        guard case .directional(let direction, _) = render.lights[0] else { return XCTFail("the sun comes first") }
        let az = Float.pi / 6, el = Float.pi / 4
        assertNear(direction, E.Vec3(cos(el) * sin(az), sin(el), cos(el) * cos(az)), accuracy: 1e-6)
    }
}
