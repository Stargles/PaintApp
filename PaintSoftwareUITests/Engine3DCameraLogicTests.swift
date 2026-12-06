import XCTest

/// FIGURE_3D.md E1: the camera's orbit numbers, lens, projection of a window and picking rays
/// (`Engine3D/Core/Camera.swift`).
final class Engine3DCameraLogicTests: XCTestCase {
    typealias E = Engine3D
    private let canvas = Engine3DFixtures.canvas    // 1000 × 500 points

    /// A 50 mm lens shows 24/50 of the distance from top to bottom: at distance 5 the frame is 2.4 units
    /// tall and (2:1 canvas) 4.8 wide. So (0, 0.6, 0) is a quarter of the height above the centre and
    /// (1.2, 0, 0) a quarter of the width right of it.
    func testAKnownPointLandsWhereTheLensPutsIt() throws {
        let camera = E.Camera(distance: 5, lens: 50)
        XCTAssertEqual(camera.halfHeightPerDistance, 0.24, accuracy: 1e-7)
        let up = try XCTUnwrap(camera.project(E.Vec3(0, 0.6, 0), canvas: canvas))
        XCTAssertEqual(up.point.x, 500, accuracy: 1e-3)
        XCTAssertEqual(up.point.y, 125, accuracy: 1e-3)
        let right = try XCTUnwrap(camera.project(E.Vec3(1.2, 0, 0), canvas: canvas))
        XCTAssertEqual(right.point.x, 750, accuracy: 1e-3)
        XCTAssertEqual(right.point.y, 250, accuracy: 1e-3)
    }

    /// The pivot is always at the canvas centre, however the camera orbits, rolls or zooms.
    func testThePivotStaysAtTheCanvasCentre() throws {
        for (yaw, pitch, roll, lens) in [(0, 0, 0, 50), (135, 40, 0, 24), (-60, -75, 30, 200)] as [(Float, Float, Float, Float)] {
            let camera = E.Camera(pivot: E.Vec3(3, -1, 2), yaw: yaw, pitch: pitch, roll: roll, distance: 7, lens: lens)
            let p = try XCTUnwrap(camera.project(camera.pivot, canvas: canvas))
            XCTAssertEqual(p.point.x, 500, accuracy: 1e-2)
            XCTAssertEqual(p.point.y, 250, accuracy: 1e-2)
        }
    }

    /// Yaw turns about the world's up from +Z toward +X; positive pitch looks down from above.
    func testOrbitNumbersPlaceTheCamera() {
        assertNear(E.Camera(distance: 5).position, E.Vec3(0, 0, 5), accuracy: 1e-5)
        assertNear(E.Camera(yaw: 90, distance: 5).position, E.Vec3(5, 0, 0), accuracy: 1e-5)
        assertNear(E.Camera(pitch: 30, distance: 4).position, E.Vec3(0, 2, 4 * cos(Float.pi / 6)), accuracy: 1e-5)
        // The pivot projects in front of the camera, so it looks toward the pivot.
        XCTAssertNotNil(E.Camera(yaw: 200, pitch: 50, distance: 3).project(.zero, canvas: canvas))
    }

    /// The E1 gate: a window's projection tiles the whole frame with no seam. Uneven tiles; a point
    /// inside any tile projects through that tile's projection to the same canvas point as through the
    /// whole frame's, and a point on a shared edge to that edge from both sides.
    func testWindowsTileTheFrameWithNoSeam() throws {
        let xs: [Float] = [0, 137, 512.5, 1000], ys: [Float] = [0, 333, 500]
        var tiles = [E.CanvasWindow]()
        for i in 0..<3 { for j in 0..<2 {
            tiles.append(E.CanvasWindow(x: xs[i], y: ys[j], width: xs[i + 1] - xs[i], height: ys[j + 1] - ys[j]))
        } }
        for projection in [E.Camera.Projection.perspective, .orthographic] {
            let camera = E.Camera(projection: projection, pivot: E.Vec3(0, 1, 0), yaw: 25, pitch: 15, roll: 5, distance: 6, lens: 35)
            var checked = 0
            var g = Engine3DFixtures.Seeded(seed: 31)
            for _ in 0..<400 {
                let world = E.Vec3(.random(in: -3...3, using: &g), .random(in: -2...4, using: &g), .random(in: -3...3, using: &g))
                guard let whole = camera.project(world, canvas: canvas),
                      (0..<canvas.width).contains(whole.point.x), (0..<canvas.height).contains(whole.point.y) else { continue }
                let tile = try XCTUnwrap(tiles.first {
                    whole.point.x >= $0.x && whole.point.x < $0.x + $0.width && whole.point.y >= $0.y && whole.point.y < $0.y + $0.height
                })
                let viaTile = try XCTUnwrap(camera.project(world, window: tile, canvas: canvas))
                XCTAssertEqual(viaTile.point.x, whole.point.x, accuracy: 2e-3, "\(projection)")
                XCTAssertEqual(viaTile.point.y, whole.point.y, accuracy: 2e-3, "\(projection)")
                XCTAssertEqual(viaTile.depth, whole.depth, accuracy: 1e-5, "\(projection)")
                checked += 1
            }
            XCTAssertGreaterThan(checked, 100, "the sample must land on the canvas")

            // A world point on the edge x = 137 (found through the inverse of the whole projection) is on
            // that edge in the tile to its left and the tile to its right.
            let ray = camera.ray(through: E.Vec2(137, 200), canvas: canvas)
            let onEdge = ray.at(camera.distance)
            for tile in tiles where tile.y == 0 && (tile.x == 0 || tile.x == 137) {
                let p = try XCTUnwrap(camera.project(onEdge, window: tile, canvas: canvas))
                XCTAssertEqual(p.point.x, 137, accuracy: 2e-3, "\(projection) tile at \(tile.x)")
            }
        }
    }

    /// The tile's own clip space spans exactly −1…1 over the tile: its corners are the frustum's corners.
    func testAWindowsCornersAreItsClipCorners() throws {
        let camera = E.Camera(yaw: -30, pitch: 20, distance: 4, lens: 85)
        let tile = E.CanvasWindow(x: 250, y: 100, width: 300, height: 200)
        for (canvasPoint, ndc) in [(E.Vec2(250, 100), E.Vec2(-1, 1)), (E.Vec2(550, 300), E.Vec2(1, -1))] {
            let world = camera.ray(through: canvasPoint, canvas: canvas).at(3)
            let clip = camera.projectionMatrix(window: tile, canvas: canvas) * camera.viewMatrix * E.Vec4(world.x, world.y, world.z, 1)
            XCTAssertEqual(clip.x / clip.w, ndc.x, accuracy: 1e-4)
            XCTAssertEqual(clip.y / clip.w, ndc.y, accuracy: 1e-4)
        }
    }

    /// Changing the lens keeps the pivot's framing (a dolly zoom): a point in the pivot's plane stays put.
    func testADollyZoomKeepsTheSubjectsSize() throws {
        let camera = E.Camera(pivot: E.Vec3(0, 1, 0), distance: 5, lens: 50)
        let subject = E.Vec3(0.8, 1.9, 0)
        let before = try XCTUnwrap(camera.project(subject, canvas: canvas))
        for lens: Float in [14, 24, 200] {
            let zoomed = camera.withLens(lens)
            XCTAssertEqual(zoomed.lens, lens)
            XCTAssertEqual(zoomed.distance, 5 * lens / 50, accuracy: 1e-5)
            let after = try XCTUnwrap(zoomed.project(subject, canvas: canvas))
            XCTAssertEqual(after.point.x, before.point.x, accuracy: 1e-2)
            XCTAssertEqual(after.point.y, before.point.y, accuracy: 1e-2)
        }
    }

    /// An orthographic camera frames the pivot's plane as the perspective one does.
    func testOrthographicFramesThePivotPlaneAsPerspectiveDoes() throws {
        var camera = E.Camera(distance: 5, lens: 50)
        let perspective = try XCTUnwrap(camera.project(E.Vec3(1.2, 0.6, 0), canvas: canvas))
        camera.projection = .orthographic
        let orthographic = try XCTUnwrap(camera.project(E.Vec3(1.2, 0.6, 0), canvas: canvas))
        XCTAssertEqual(orthographic.point.x, perspective.point.x, accuracy: 1e-3)
        XCTAssertEqual(orthographic.point.y, perspective.point.y, accuracy: 1e-3)
        // Depth does not shrink an orthographic picture.
        let deeper = try XCTUnwrap(camera.project(E.Vec3(1.2, 0.6, -3), canvas: canvas))
        XCTAssertEqual(deeper.point.x, orthographic.point.x, accuracy: 1e-3)
    }

    /// The picking ray through a canvas point passes through every world point that lands there.
    func testThePickingRayPassesThroughWhatProjectsThere() throws {
        for projection in [E.Camera.Projection.perspective, .orthographic] {
            let camera = E.Camera(projection: projection, pivot: E.Vec3(1, 0, -2), yaw: 70, pitch: -20, roll: 10, distance: 8, lens: 30)
            let world = E.Vec3(1.7, 0.4, -1.1)
            let p = try XCTUnwrap(camera.project(world, canvas: canvas))
            let ray = camera.ray(through: p.point, canvas: canvas)
            let t = E.dot(world - ray.origin, ray.direction)
            assertNear(ray.at(t), world, accuracy: 1e-3, "\(projection)")
            XCTAssertEqual(E.length(ray.direction), 1, accuracy: 1e-5)
        }
    }

    func testAPointBehindTheCameraDoesNotProject() {
        XCTAssertNil(E.Camera(distance: 5).project(E.Vec3(0, 0, 6), canvas: canvas))
    }
}
