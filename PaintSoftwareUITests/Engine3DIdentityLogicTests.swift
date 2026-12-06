import XCTest

/// FIGURE_3D.md E1 (§2 ruling 4): the picture's identity changes with each input and not otherwise, and
/// the scene's numbers round-trip through Codable.
final class Engine3DIdentityLogicTests: XCTestCase {
    typealias E = Engine3D
    private let f = Engine3DFixtures.figure
    private let canvas = Engine3DFixtures.canvas

    private func identity(_ scene: E.Scene, frame: Double = 0, _ values: [E.ChannelID: Float] = [:],
                          canvas: E.CanvasSize? = nil, pixelsPerPoint: Float = 2) throws -> E.RenderIdentity {
        E.RenderIdentity(posed: try Engine3DFixtures.posed(scene, frame: frame, values),
                         canvas: canvas ?? self.canvas, pixelsPerPoint: pixelsPerPoint)
    }

    /// Each input alone gives a new identity, and no two of them share one: the geometry id, every
    /// material number, the node's placement, a joint angle (skinned) and the root joint (which carries
    /// the skin), every camera number and the projection, every light number, the canvas size and the
    /// resolution.
    func testTheIdentityChangesWithEachInput() throws {
        typealias Edit = (inout E.Scene) -> Void
        let material: (@escaping (inout E.Material) -> Void) -> Edit = { change in
            { scene in for k in scene.nodes[3].meshes.indices { change(&scene.nodes[3].meshes[k].material) } }
        }
        let camera: (@escaping (inout E.Camera) -> Void) -> Edit = { change in { change(&$0.nodes[0].camera!) } }
        let edits: [String: Edit] = [
            "mesh id": { $0.nodes[3].meshes[1].mesh = E.MeshID("plate.v2") },
            "material shading": material { $0.shading = .shaded },
            "material base": material { $0.base.g = 0.7 },
            "material shadow": material { $0.shadow.b = 0.2 },
            "material line": material { $0.line.r = 0.1 },
            "material line width": material { $0.lineWidthPixels = 3 },
            "material bands": material { $0.toonBands = 3 },
            "placement x": { $0.nodes[3].placement.position.x = 0.6 },
            "placement roll": { $0.nodes[3].placement.roll = 1 },
            "placement scale": { $0.nodes[3].placement.scale = 1.1 },
            "elbow bend": { $0.nodes[3].skeleton!.pose[1].bend = 41 },
            "arm twist": { $0.nodes[3].skeleton!.pose[0].twist = 1 },
            "joint rest": { $0.nodes[3].skeleton!.skeleton.joints[1].rest.translation.y = 1.1 },
            "camera projection": camera { $0.projection = .orthographic },
            "camera pivot": camera { $0.pivot.z = 0.1 },
            "camera yaw": camera { $0.yaw = 21 },
            "camera pitch": camera { $0.pitch = 11 },
            "camera roll": camera { $0.roll = 1 },
            "camera distance": camera { $0.distance = 6.5 },
            "camera lens": camera { $0.lens = 35 },
            "sun azimuth": { $0.nodes[1].light = .sun(E.Light.Sun(azimuth: 31, elevation: 45)) },
            "sun elevation": { $0.nodes[1].light = .sun(E.Light.Sun(azimuth: 30, elevation: 46)) },
            "sun strength": { $0.nodes[1].light = .sun(E.Light.Sun(azimuth: 30, elevation: 45, strength: 0.9)) },
            "sun colour": { $0.nodes[1].light = .sun(E.Light.Sun(azimuth: 30, elevation: 45, color: E.RGB(r: 1, g: 0.9, b: 0.8))) },
            "ambient strength": { $0.nodes[2].light = .ambient(E.Light.Ambient(strength: 0.3)) },
            "ambient colour": { $0.nodes[2].light = .ambient(E.Light.Ambient(color: E.RGB(r: 0.9, g: 0.9, b: 1), strength: 0.25)) },
        ]
        let base = try identity(Engine3DFixtures.scene())
        var seen = [E.RenderIdentity: String]()
        for (name, edit) in edits {
            var scene = Engine3DFixtures.scene()
            edit(&scene)
            let id = try identity(scene)
            XCTAssertNotEqual(id, base, name)
            if let other = seen[id] { XCTFail("\(name) collides with \(other)") }
            seen[id] = name
        }
        for (name, id) in [("canvas width", try identity(Engine3DFixtures.scene(), canvas: E.CanvasSize(width: 1001, height: 500))),
                           ("canvas height", try identity(Engine3DFixtures.scene(), canvas: E.CanvasSize(width: 1000, height: 501))),
                           ("resolution", try identity(Engine3DFixtures.scene(), pixelsPerPoint: 1))] {
            XCTAssertNotEqual(id, base, name)
            XCTAssertNil(seen[id], name)
            seen[id] = name
        }
        XCTAssertEqual(seen.count, edits.count + 3)
    }

    /// What is not drawn does not change it: the frame of a hold, a channel valued at its stored number,
    /// names, limits and roles that leave the clamped pose alone, an angle clamped back to the same
    /// edge, −0 for +0, and an empty node.
    func testTheIdentityIgnoresWhatIsNotDrawn() throws {
        let base = try identity(Engine3DFixtures.scene())
        XCTAssertEqual(try identity(Engine3DFixtures.scene(), frame: 48), base, "a hold is one picture")
        XCTAssertEqual(try identity(Engine3DFixtures.scene(), [E.ChannelID.joint(f, "elbow", .bend): 40]), base,
                       "a key at the stored value")

        var renamed = Engine3DFixtures.scene()
        let figA = E.NodeID("figA")
        renamed.nodes[3].id = figA
        for k in renamed.nodes[3].meshes.indices where renamed.nodes[3].meshes[k].skin != nil { renamed.nodes[3].meshes[k].skin = figA }
        renamed.nodes[3].skeleton!.skeleton.joints[1].name = "forearm"
        renamed.nodes[3].skeleton!.skeleton.joints[1].role = nil
        renamed.nodes[3].skeleton!.skeleton.joints[0].limits.bend = .range(lower: -90, upper: 90)
        XCTAssertEqual(try identity(renamed), base, "node and joint names, roles and limits that do not move a joint")

        let atEdge = try identity(Engine3DFixtures.scene(), [E.ChannelID.joint(f, "elbow", .bend): 150])
        XCTAssertEqual(try identity(Engine3DFixtures.scene(), [E.ChannelID.joint(f, "elbow", .bend): 400]), atEdge,
                       "an angle clamped to the edge draws the edge")

        var negativeZero = Engine3DFixtures.scene()
        negativeZero.nodes[0].camera!.roll = -0.0
        XCTAssertEqual(try identity(negativeZero), base, "−0 draws as +0")

        var empty = Engine3DFixtures.scene()
        empty.nodes.append(E.Node(id: E.NodeID("group"), placement: E.Placement(position: E.Vec3(9, 9, 9))))
        XCTAssertEqual(try identity(empty), base, "a node with nothing to draw")
    }

    /// The scene's numbers round-trip through JSON: equal values, the same identity.
    func testTheScenesNumbersRoundTrip() throws {
        var scene = Engine3DFixtures.scene()
        scene.nodes[0].camera!.projection = .orthographic
        scene.nodes[3].skeleton!.skeleton.joints[0].rest.rotation = E.Quat(axis: E.Vec3(0, 1, 1), degrees: 33)
        scene.nodes[3].skeleton!.skeleton.joints[0].limits = E.LimitBox(bend: .range(lower: -20, upper: 120), side: .free, twist: .fixed)
        scene.nodes[3].meshes[0].material.shading = .lineOnly
        let data = try JSONEncoder().encode(scene)
        let decoded = try JSONDecoder().decode(E.Scene.self, from: data)
        XCTAssertEqual(decoded, scene)
        XCTAssertEqual(try identity(decoded), try identity(scene))
    }

    /// The decoder knows only the current format and fails loudly: a missing number or an unknown style
    /// is an error, never a default.
    func testAnUnreadableSceneFailsToDecode() throws {
        let json = try XCTUnwrap(String(data: try JSONEncoder().encode(Engine3DFixtures.scene()), encoding: .utf8))
        let noLens = json.replacingOccurrences(of: "\"lens\":50,", with: "").replacingOccurrences(of: ",\"lens\":50", with: "")
        XCTAssertNotEqual(noLens, json)
        XCTAssertThrowsError(try JSONDecoder().decode(E.Scene.self, from: Data(noLens.utf8)))
        let unknownStyle = json.replacingOccurrences(of: "\"toon\"", with: "\"watercolour\"")
        XCTAssertNotEqual(unknownStyle, json)
        XCTAssertThrowsError(try JSONDecoder().decode(E.Scene.self, from: Data(unknownStyle.utf8)))
    }
}
