import XCTest

/// FIGURE_3D.md E1: rigid and weighted skins (`Engine3D/Core/Skin.swift`) and the skinning matrices
/// a posed scene hands them.
final class Engine3DSkinLogicTests: XCTestCase {
    typealias E = Engine3D

    private func mesh(_ positions: [E.Vec3], _ skin: E.SkinWeights) -> E.Mesh {
        E.Mesh(positions: positions, normals: positions.map { _ in E.Vec3(0, 0, 1) }, indices: [], skin: skin)
    }

    /// The E1 gate: a vertex weighted 0.5/0.5 between a joint that stays and one that moves lands halfway;
    /// 0.75/0.25 lands a quarter of the way.
    func testAHalfAndHalfVertexLandsHalfway() throws {
        let m = mesh([E.Vec3(0, 1, 0)], .weighted(joints: [SIMD4(0, 1, 0, 0)], weights: [SIMD4(0.5, 0.5, 0, 0)]))
        let moved = try E.Skin.deform(m, matrices: [.identity, .translation(E.Vec3(2, 0, -4))])
        assertNear(moved.positions[0], E.Vec3(1, 1, -2), accuracy: 1e-6)
        // Uneven weights pull it a quarter or three quarters of the way.
        let uneven = mesh([E.Vec3(0, 1, 0), E.Vec3(0, 1, 0)],
                          .weighted(joints: [SIMD4(0, 1, 0, 0), SIMD4(0, 1, 0, 0)], weights: [SIMD4(0.75, 0.25, 0, 0), SIMD4(0.25, 0.75, 0, 0)]))
        let pulled = try E.Skin.deform(uneven, matrices: [.identity, .translation(E.Vec3(2, 0, -4))])
        assertNear(pulled.positions[0], E.Vec3(0.5, 1, -1), accuracy: 1e-6)
        assertNear(pulled.positions[1], E.Vec3(1.5, 1, -3), accuracy: 1e-6)
        // Normals blend by the same weights: (0, 0, 1) at rest and (0, −1, 0) bent 90° about +X, 3 : 1.
        let bent = try E.Skin.deform(uneven, matrices: [.identity, E.Quat(axis: E.Vec3(1, 0, 0), degrees: 90).matrix])
        assertNear(bent.normals[0], E.normalize(E.Vec3(0, -0.25, 0.75)), accuracy: 1e-6)
    }

    /// The same through a posed skeleton: two joints at the origin, the second twisted 90° about +Y.
    /// (1, 0, 0) goes to (0, 0, −1) on the twisted joint, so half and half lands at (0.5, 0, −0.5).
    func testAHalfAndHalfVertexOnAPosedSkeletonLandsHalfway() throws {
        let skeleton = E.Skeleton(joints: [E.Joint(name: "a", parent: nil, rest: .identity),
                                           E.Joint(name: "b", parent: nil, rest: .identity)])
        let node = E.NodeID("obj")
        let scene = E.Scene(nodes: [
            E.Node(id: Engine3DFixtures.cameraNode, camera: E.Camera()),
            E.Node(id: node, meshes: [E.MeshInstance(mesh: E.MeshID("v"), material: Engine3DFixtures.toon, skin: node)],
                   skeleton: E.SkeletonInstance(skeleton: skeleton, pose: [.zero, E.JointAngles(twist: 90)])),
        ], camera: Engine3DFixtures.cameraNode)
        let v = mesh([E.Vec3(1, 0, 0)], .weighted(joints: [SIMD4(0, 1, 0, 0)], weights: [SIMD4(0.5, 0.5, 0, 0)]))
        let render = try E.RenderScene(posed: try scene.posed(atFrame: 0, channels: E.ChannelValues()),
                                       canvas: Engine3DFixtures.canvas, meshes: [E.MeshID("v"): v])
        assertNear(render.draws[0].positions[0], E.Vec3(0.5, 0, -0.5), accuracy: 1e-6)
    }

    /// A rigid vertex follows its own joint wholly and no other.
    func testARigidVertexFollowsOnlyItsJoint() throws {
        let m = mesh([E.Vec3(1, 0, 0), E.Vec3(1, 0, 0)], .rigid(joints: [0, 1]))
        let moved = try E.Skin.deform(m, matrices: [.translation(E.Vec3(0, 5, 0)),
                                                    E.Quat(axis: E.Vec3(0, 0, 1), degrees: 90).matrix])
        assertNear(moved.positions[0], E.Vec3(1, 5, 0), accuracy: 1e-6)
        assertNear(moved.positions[1], E.Vec3(0, 1, 0), accuracy: 1e-6)
        assertNear(moved.normals[1], E.Vec3(0, 0, 1), accuracy: 1e-6)
    }

    /// At the rest pose every skinning matrix is the identity, so a skinned mesh draws where it was
    /// modelled (in the skeleton node's space, then the node's placement): the fixture's forearm square
    /// at rest sits at its modelled place moved by the figure's (0.5, 0, 0).
    func testAtTheRestPoseASkinnedMeshStaysWhereItWasModelled() throws {
        var scene = Engine3DFixtures.scene()
        scene.nodes[3].skeleton!.pose = [.zero, .zero]
        let render = try E.RenderScene(posed: try Engine3DFixtures.posed(scene), canvas: Engine3DFixtures.canvas,
                                       meshes: Engine3DFixtures.meshes)
        let modelled = Engine3DFixtures.square(joint: 1, centre: E.Vec3(0, 1.5, 0)).positions
        for (drawn, p) in zip(render.draws[0].positions, modelled) {
            assertNear(drawn, p + E.Vec3(0.5, 0, 0), accuracy: 1e-6)
        }
    }

    /// The forearm square is rigid on the elbow: bending the elbow 90° swings it about the elbow (at
    /// (0.5, 1, 0) in the world) from straight up to pointing along +Z.
    func testBendingTheElbowSwingsTheForearm() throws {
        var scene = Engine3DFixtures.scene()
        scene.nodes[3].skeleton!.pose = [.zero, E.JointAngles(bend: 90)]
        let render = try E.RenderScene(posed: try Engine3DFixtures.posed(scene), canvas: Engine3DFixtures.canvas,
                                       meshes: Engine3DFixtures.meshes)
        // Modelled corner (−0.5, 1, 0) is 0 up the elbow and 0.5 to its −X: it stays at the elbow's height.
        assertNear(render.draws[0].positions[0], E.Vec3(0, 1, 0), accuracy: 1e-6)
        // Modelled corner (0.5, 2, 0) is 1 up the elbow: bent 90° about +X it is 1 along +Z.
        assertNear(render.draws[0].positions[2], E.Vec3(1, 1, 1), accuracy: 1e-6)
        assertNear(render.draws[0].normals[0], E.Vec3(0, -1, 0), accuracy: 1e-6)
    }

    func testASkinOrMeshThatDoesNotFitIsRefused() {
        let tooFar = mesh([.zero], .rigid(joints: [2]))
        XCTAssertThrowsError(try E.Skin.deform(tooFar, matrices: [.identity, .identity])) {
            XCTAssertEqual($0 as? E.EngineError, .skinJointRange("joint 2 of 2"))
        }
        let unbalanced = mesh([.zero], .weighted(joints: [SIMD4(0, 1, 0, 0)], weights: [SIMD4(0.5, 0.4, 0, 0)]))
        XCTAssertThrowsError(try unbalanced.validate()) { XCTAssertEqual($0 as? E.EngineError, .skinWeights) }
        let short = E.Mesh(positions: [.zero, .zero], normals: [.zero], indices: [])
        XCTAssertThrowsError(try short.validate()) { XCTAssertEqual($0 as? E.EngineError, .meshStreamLength) }
        let badIndex = E.Mesh(positions: [.zero], normals: [.zero], indices: [0, 0, 1])
        XCTAssertThrowsError(try badIndex.validate()) { XCTAssertEqual($0 as? E.EngineError, .meshIndex) }
    }
}
