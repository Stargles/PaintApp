import XCTest

/// FIGURE_3D.md E1: picking (`Engine3D/Core/Pick.swift`) — which object, which joint dot a touch is on.
final class Engine3DPickLogicTests: XCTestCase {
    typealias E = Engine3D
    private let canvas = Engine3DFixtures.canvas

    /// Two unit squares facing the default camera, one in front of the other and offset: a touch where
    /// both overlap picks the near one, a touch on the far one's free part picks it, and a touch beside
    /// both picks nothing.
    func testATouchPicksTheNearestObjectUnderIt() throws {
        let near = E.NodeID("near"), far = E.NodeID("far")
        let scene = E.Scene(nodes: [
            E.Node(id: Engine3DFixtures.cameraNode, camera: E.Camera(distance: 5)),
            E.Node(id: far, placement: E.Placement(position: E.Vec3(0.6, 0, -1)),
                   meshes: [E.MeshInstance(mesh: E.MeshID("sq"), material: Engine3DFixtures.toon)]),
            E.Node(id: near, placement: E.Placement(position: E.Vec3(0, 0, 1)),
                   meshes: [E.MeshInstance(mesh: E.MeshID("sq"), material: Engine3DFixtures.toon)]),
        ], camera: Engine3DFixtures.cameraNode)
        let posed = try scene.posed(atFrame: 0, channels: E.ChannelValues())
        let render = try E.RenderScene(posed: posed, canvas: canvas, meshes: [E.MeshID("sq"): Engine3DFixtures.square()])
        let camera = posed.camera

        let both = try XCTUnwrap(camera.project(E.Vec3(0.3, 0, 1), canvas: canvas)).point
        let hitBoth = try XCTUnwrap(E.Pick.object(camera.ray(through: both, canvas: canvas), in: render))
        XCTAssertEqual(hitBoth.node, near)
        XCTAssertEqual(hitBoth.distance, E.length(camera.position - E.Vec3(0.3, 0, 1)), accuracy: 1e-4)

        let farOnly = try XCTUnwrap(camera.project(E.Vec3(1.0, 0, -1), canvas: canvas)).point
        XCTAssertEqual(E.Pick.object(camera.ray(through: farOnly, canvas: canvas), in: render)?.node, far)

        XCTAssertNil(E.Pick.object(camera.ray(through: E.Vec2(20, 20), canvas: canvas), in: render))
    }

    /// A touch within a dot's reach picks that joint; the nearer of two dots wins; beyond the reach,
    /// nothing.
    func testATouchPicksTheJointDotWithinReach() throws {
        let posed = try Engine3DFixtures.posed()
        let elbow = try XCTUnwrap(posed.camera.project(posed.jointWorld(node: 3, joint: 1).transformPoint(.zero), canvas: canvas)).point
        let shoulder = try XCTUnwrap(posed.camera.project(posed.jointWorld(node: 3, joint: 0).transformPoint(.zero), canvas: canvas)).point
        XCTAssertGreaterThan(E.length(E.Vec3(elbow.x - shoulder.x, elbow.y - shoulder.y, 0)), 60, "the dots must be apart")

        let nearElbow = elbow + E.Vec2(5, -3)
        let picked = try XCTUnwrap(E.Pick.joint(near: nearElbow, reach: 22, in: posed, canvas: canvas))
        XCTAssertEqual(picked.node, Engine3DFixtures.figure)
        XCTAssertEqual(picked.joint, 1)
        XCTAssertEqual(E.Pick.joint(near: shoulder, reach: 22, in: posed, canvas: canvas)?.joint, 0)
        XCTAssertNil(E.Pick.joint(near: elbow + E.Vec2(23, 0), reach: 22, in: posed, canvas: canvas))
    }

    func testRayAgainstBoxAndTriangle() {
        let box = E.Bounds(min: E.Vec3(-1, -1, -1), max: E.Vec3(1, 1, 1))
        let down = E.Ray(origin: E.Vec3(0, 5, 0), direction: E.Vec3(0, -1, 0))
        XCTAssertEqual(E.Pick.intersect(down, box), 4)
        XCTAssertEqual(E.Pick.intersect(E.Ray(origin: .zero, direction: E.Vec3(1, 0, 0)), box), 0, "starting inside")
        XCTAssertNil(E.Pick.intersect(E.Ray(origin: E.Vec3(2, 5, 0), direction: E.Vec3(0, -1, 0)), box))
        XCTAssertNil(E.Pick.intersect(E.Ray(origin: E.Vec3(0, 5, 0), direction: E.Vec3(0, 1, 0)), box), "pointing away")
        XCTAssertNil(E.Pick.intersect(down, .empty))

        let a = E.Vec3(-1, 0, -1), b = E.Vec3(1, 0, -1), c = E.Vec3(0, 0, 1)
        XCTAssertEqual(E.Pick.intersect(down, a, b, c), 5)
        XCTAssertEqual(E.Pick.intersect(E.Ray(origin: E.Vec3(0, -2, 0), direction: E.Vec3(0, 1, 0)), a, b, c), 2, "the back face")
        XCTAssertNil(E.Pick.intersect(E.Ray(origin: E.Vec3(0.9, 5, 0.9), direction: E.Vec3(0, -1, 0)), a, b, c))
        XCTAssertNil(E.Pick.intersect(E.Ray(origin: E.Vec3(0, 5, 0), direction: E.Vec3(1, 0, 0)), a, b, c), "parallel")
        XCTAssertNil(E.Pick.intersect(E.Ray(origin: E.Vec3(0, 5, 0), direction: E.Vec3(0, 1, 0)), a, b, c), "behind the ray")
    }
}
