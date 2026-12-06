import XCTest

/// FIGURE_3D.md E2: the reference rasterizer (`Engine3D/Core/CPURenderer.swift`) pinned on small
/// fixtures — a cube's silhouette to the pixel, the outline's width in pixels, strips and tiles equal to
/// the whole frame, the sun moving the terminator, each shading model, the z-buffer and the inner contour.
final class Engine3DCPURendererLogicTests: XCTestCase {
    typealias E = Engine3D

    // MARK: Fixtures

    /// A cube of half-size `h` at the origin: six faces with their own normals, counter-clockwise outside.
    private func cube(_ h: Float) -> E.Mesh {
        var positions = [E.Vec3](), normals = [E.Vec3](), indices = [UInt32]()
        let faces: [(n: E.Vec3, u: E.Vec3, v: E.Vec3)] = [
            (E.Vec3(1, 0, 0), E.Vec3(0, 1, 0), E.Vec3(0, 0, 1)), (E.Vec3(-1, 0, 0), E.Vec3(0, 0, 1), E.Vec3(0, 1, 0)),
            (E.Vec3(0, 1, 0), E.Vec3(0, 0, 1), E.Vec3(1, 0, 0)), (E.Vec3(0, -1, 0), E.Vec3(1, 0, 0), E.Vec3(0, 0, 1)),
            (E.Vec3(0, 0, 1), E.Vec3(1, 0, 0), E.Vec3(0, 1, 0)), (E.Vec3(0, 0, -1), E.Vec3(0, 1, 0), E.Vec3(1, 0, 0)),
        ]
        for face in faces {
            let base = UInt32(positions.count)
            for (su, sv) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                positions.append(h * (face.n + su * face.u + sv * face.v))
                normals.append(face.n)
            }
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        return E.Mesh(positions: positions, normals: normals, indices: indices)
    }

    /// A smooth sphere of radius `r` about `centre`.
    private func sphere(_ r: Float, centre: E.Vec3 = .zero, rings: Int = 48, segments: Int = 96) -> E.Mesh {
        var positions = [E.Vec3](), normals = [E.Vec3](), indices = [UInt32]()
        for i in 0...rings {
            let theta = Float.pi * Float(i) / Float(rings)
            for j in 0..<segments {
                let phi = 2 * Float.pi * Float(j) / Float(segments)
                let n = E.Vec3(sin(theta) * cos(phi), -cos(theta), sin(theta) * sin(phi))
                positions.append(centre + r * n)
                normals.append(n)
            }
        }
        for i in 0..<rings {
            for j in 0..<segments {
                let a = UInt32(i * segments + j), b = UInt32(i * segments + (j + 1) % segments)
                let c = a + UInt32(segments), d = b + UInt32(segments)
                indices += [a, c, d, a, d, b]
            }
        }
        return E.Mesh(positions: positions, normals: normals, indices: indices)
    }

    /// A square of half-size `h` in the plane z = `z`, facing `facing` (+1 toward +Z, −1 away).
    private func square(_ h: Float, z: Float, facing: Float = 1, centre: E.Vec2 = .zero) -> E.Mesh {
        let corners = [E.Vec2(-h, -h), E.Vec2(h, -h), E.Vec2(h, h), E.Vec2(-h, h)].map { $0 + centre }
        let positions = corners.map { E.Vec3($0.x, $0.y, z) }
        return E.Mesh(positions: positions, normals: Array(repeating: E.Vec3(0, 0, facing), count: 4),
                      indices: facing > 0 ? [0, 1, 2, 0, 2, 3] : [0, 2, 1, 0, 3, 2])
    }

    private func material(_ shading: E.ShadingModel, line: Float = 0, bands: Int = 2,
                          base: E.RGB = E.linearRGB(sRGB: 200, 120, 60)) -> E.Material {
        E.Material(shading: shading, base: base, shadow: E.linearRGB(sRGB: 60, 70, 110),
                   line: E.linearRGB(sRGB: 20, 30, 40), lineWidthPixels: line, toonBands: bands)
    }

    /// A scene of `meshes` (each on its own node, drawn in this order) under `camera`, lit by `lights`.
    private func renderScene(_ meshes: [(E.Mesh, E.Material)], camera: E.Camera, canvas: E.CanvasSize,
                             lights: [E.Light] = [.ambient(E.Light.Ambient(strength: 0.2)), .sun(E.Light.Sun())]) throws -> E.RenderScene {
        var nodes = [E.Node(id: E.NodeID("cam"), camera: camera)]
        for (i, light) in lights.enumerated() { nodes.append(E.Node(id: E.NodeID("light\(i)"), light: light)) }
        var table = [E.MeshID: E.Mesh]()
        for (i, (mesh, material)) in meshes.enumerated() {
            table[E.MeshID("m\(i)")] = mesh
            nodes.append(E.Node(id: E.NodeID("n\(i)"), meshes: [E.MeshInstance(mesh: E.MeshID("m\(i)"), material: material)]))
        }
        let posed = try E.Scene(nodes: nodes, camera: E.NodeID("cam")).posed(atFrame: 0, channels: E.ChannelValues())
        return try E.RenderScene(posed: posed, canvas: canvas, meshes: table)
    }

    private func render(_ scene: E.RenderScene, window: E.CanvasWindow? = nil, pixelsPerPoint: Float = 1,
                        sampling: E.CPURenderer.Sampling = .single) throws -> E.RGBA8Image {
        try E.CPURenderer(sampling: sampling).render(scene, window: window ?? .whole(scene.canvas),
                                                     pixelsPerPoint: pixelsPerPoint, cancel: { false })
    }

    private func pixel(_ image: E.RGBA8Image, _ x: Int, _ y: Int) -> [UInt8] {
        let i = (y * image.width + x) * 4
        return Array(image.bytes[i..<(i + 4)])
    }

    private func alpha(_ image: E.RGBA8Image, _ x: Int, _ y: Int) -> UInt8 { pixel(image, x, y)[3] }

    private func bytes(_ c: E.RGB) -> [UInt8] {
        [c.r, c.g, c.b].map { E.CPURenderer.Target.byte(E.CPURenderer.Target.encode($0)) } + [255]
    }

    // MARK: Coverage

    /// The E2 gate: a turned cube under a perspective camera covers exactly the pixels whose centres lie
    /// inside the convex hull of its eight projected corners — worked out from `Camera.project`, not the
    /// rasterizer. Only a centre within 1e-3 px of the hull's edge may go either way.
    func testACubesSilhouetteIsItsProjectedOutlineToThePixel() throws {
        let canvas = E.CanvasSize(width: 96, height: 64)
        let camera = E.Camera(yaw: 35, pitch: 25, distance: 4, lens: 40)
        let flat = material(.flat)
        let image = try render(renderScene([(cube(0.7), flat)], camera: camera, canvas: canvas))

        var corners = [E.Vec2]()
        for x in [-0.7, 0.7] as [Float] { for y in [-0.7, 0.7] as [Float] { for z in [-0.7, 0.7] as [Float] {
            corners.append(try XCTUnwrap(camera.project(E.Vec3(x, y, z), canvas: canvas)).point)
        } } }
        let hull = convexHull(corners)
        var inside = 0, ambiguous = 0
        for y in 0..<64 {
            for x in 0..<96 {
                let centre = E.Vec2(Float(x) + 0.5, Float(y) + 0.5)
                let distance = signedDistance(centre, hull)
                if abs(distance) < 1e-3 { ambiguous += 1; continue }
                if distance > 0 {
                    inside += 1
                    XCTAssertEqual(pixel(image, x, y), bytes(flat.base), "(\(x), \(y)) is inside the cube's outline")
                } else {
                    XCTAssertEqual(pixel(image, x, y), [0, 0, 0, 0], "(\(x), \(y)) is outside the cube's outline")
                }
            }
        }
        XCTAssertGreaterThan(inside, 600, "the cube must fill a fair part of the frame")
        XCTAssertLessThan(ambiguous, 3)
    }

    /// RENDER.md §3.8 and §2 ruling 8: a strip and a tile render the same pixels as the whole frame —
    /// fill, toon tones and outline alike — so a frame can be cut anywhere.
    func testAStripAndATileEqualTheWholeFramesPixels() throws {
        let canvas = E.CanvasSize(width: 96, height: 64)
        let scene = try renderScene([(sphere(0.9), material(.toon, line: 2)), (cube(0.45), material(.toon, line: 2))],
                                    camera: E.Camera(yaw: 25, pitch: 15, distance: 3.2, lens: 35), canvas: canvas)
        for ppp: Float in [1, 2] {
            let whole = try render(scene, pixelsPerPoint: ppp)
            for window in [E.CanvasWindow(x: 0, y: 0, width: 96, height: 40), E.CanvasWindow(x: 0, y: 40, width: 96, height: 24),
                           E.CanvasWindow(x: 30, y: 9, width: 41, height: 30)] {
                let part = try render(scene, window: window, pixelsPerPoint: ppp)
                let x0 = Int(window.x * ppp), y0 = Int(window.y * ppp)
                var differing = 0
                for y in 0..<part.height { for x in 0..<part.width where pixel(part, x, y) != pixel(whole, x0 + x, y0 + y) {
                    differing += 1
                } }
                XCTAssertEqual(differing, 0, "window \(window) at \(ppp) px/pt")
            }
        }
    }

    // MARK: Lines

    /// The E2 gate: the outline is `lineWidthPixels` wide however far the camera stands (the sphere
    /// shrinks, the line does not), and scales with the render resolution.
    func testTheOutlinesWidthIsSetInPixelsNotByTheCamera() throws {
        let canvas = E.CanvasSize(width: 120, height: 80)
        for (distance, ppp, expected) in [(5, 1, 3), (9, 1, 3), (5, 2, 6)] as [(Float, Float, Int)] {
            let image = try render(renderScene([(sphere(1), material(.lineOnly, line: 3))],
                                               camera: E.Camera(distance: distance, lens: 50), canvas: canvas),
                                   pixelsPerPoint: ppp)
            let row = image.height / 2
            let opaque = (0..<image.width).filter { alpha(image, $0, row) == 255 }
            let left = try XCTUnwrap(opaque.first)
            let run = (left..<image.width).prefix { alpha(image, $0, row) == 255 }.count
            XCTAssertEqual(run, expected, "line run at distance \(distance), \(ppp) px/pt")
            XCTAssertEqual(alpha(image, image.width / 2, row), 0, "line only: the inside stays clear")
        }
    }

    /// Where a part passes in front of another, the front one's outline lands on the one behind: the
    /// inner contour line-only drawing needs. Without the front part, no line crosses the inside.
    func testAPartInFrontDrawsAnInnerContourOnThePartBehind() throws {
        let canvas = E.CanvasSize(width: 120, height: 80)
        let camera = E.Camera(distance: 6, lens: 50)
        let line = material(.lineOnly, line: 2)
        let alone = try render(renderScene([(sphere(1.2), line)], camera: camera, canvas: canvas))
        let both = try render(renderScene([(sphere(1.2), line), (sphere(0.4, centre: E.Vec3(0.3, 0, 1.4)), line)],
                                          camera: camera, canvas: canvas))
        let row = 40
        let aloneInside = (45..<75).filter { alpha(alone, $0, row) > 0 }
        XCTAssertEqual(aloneInside, [], "no line inside a lone sphere")
        let behindRegion = (45..<75).filter { alpha(both, $0, row) > 0 }
        XCTAssertFalse(behindRegion.isEmpty, "the small sphere's contour is drawn over the big one")
    }

    // MARK: Light and shading

    /// The E2 gate: the toon terminator follows the sun. Sun from +X: the right of the sphere is the light
    /// tone and the left the shadow; from −X, the other way round.
    func testTheSunsDirectionMovesTheTerminator() throws {
        let canvas = E.CanvasSize(width: 80, height: 80)
        let toon = material(.toon)
        for (azimuth, rightLit) in [(90, true), (-90, false)] as [(Float, Bool)] {
            let image = try render(renderScene([(sphere(1), toon)], camera: E.Camera(projection: .orthographic, distance: 5, lens: 50),
                                               canvas: canvas, lights: [.sun(E.Light.Sun(azimuth: azimuth, elevation: 0))]))
            let right = pixel(image, 56, 40), left = pixel(image, 24, 40)
            XCTAssertEqual(right, bytes(rightLit ? toon.base : toon.shadow), "sun azimuth \(azimuth)")
            XCTAssertEqual(left, bytes(rightLit ? toon.shadow : toon.base), "sun azimuth \(azimuth)")
        }
    }

    /// Each model draws what §5.5 says: flat is one colour; shaded is brighter facing the sun and only the
    /// ambient where it faces away; three toon bands give exactly three tones; line only fills nothing.
    func testEachShadingModelDrawsWhatItSays() throws {
        let canvas = E.CanvasSize(width: 80, height: 80)
        let camera = E.Camera(projection: .orthographic, distance: 5, lens: 50)
        let lights: [E.Light] = [.ambient(E.Light.Ambient(strength: 0.25)), .sun(E.Light.Sun(azimuth: 90, elevation: 0))]

        let flat = material(.flat)
        let flatImage = try render(renderScene([(sphere(1), flat)], camera: camera, canvas: canvas, lights: lights))
        var colours = Set<[UInt8]>()
        for y in 0..<80 { for x in 0..<80 where alpha(flatImage, x, y) > 0 { colours.insert(pixel(flatImage, x, y)) } }
        XCTAssertEqual(colours, [bytes(flat.base)])

        let shaded = material(.shaded)
        let shadedImage = try render(renderScene([(sphere(1), shaded)], camera: camera, canvas: canvas, lights: lights))
        let lit = pixel(shadedImage, 60, 40), away = pixel(shadedImage, 20, 40)
        XCTAssertGreaterThan(lit[0], away[0])
        let ambientOnly = E.RGB(r: shaded.base.r * 0.25, g: shaded.base.g * 0.25, b: shaded.base.b * 0.25)
        XCTAssertEqual(away, bytes(ambientOnly), "facing away, only the ambient lights it")

        let toon3 = material(.toon, bands: 3)
        let toonImage = try render(renderScene([(sphere(1), toon3)], camera: camera, canvas: canvas, lights: lights))
        colours = []
        for y in 0..<80 { for x in 0..<80 where alpha(toonImage, x, y) > 0 { colours.insert(pixel(toonImage, x, y)) } }
        XCTAssertEqual(colours.count, 3, "light, mid and shadow")

        let lineOnly = try render(renderScene([(sphere(1), material(.lineOnly))], camera: camera, canvas: canvas, lights: lights))
        XCTAssertTrue(lineOnly.bytes.allSatisfy { $0 == 0 }, "no line width, no fill: nothing")
    }

    // MARK: Depth, facing, clipping

    /// The z-buffer: the nearer square wins where they overlap, whichever is drawn first.
    func testTheNearerSurfaceWinsInEitherDrawOrder() throws {
        let canvas = E.CanvasSize(width: 64, height: 64)
        let camera = E.Camera(distance: 5, lens: 50)
        let far = (square(0.8, z: 0, centre: E.Vec2(-0.3, 0)), material(.flat, base: E.linearRGB(sRGB: 255, 0, 0)))
        let near = (square(0.8, z: 0.5, centre: E.Vec2(0.3, 0)), material(.flat, base: E.linearRGB(sRGB: 0, 0, 255)))
        let a = try render(renderScene([far, near], camera: camera, canvas: canvas))
        let b = try render(renderScene([near, far], camera: camera, canvas: canvas))
        XCTAssertEqual(a.bytes, b.bytes)
        XCTAssertEqual(pixel(a, 32, 32), [0, 0, 255, 255], "the overlap shows the nearer square")
        XCTAssertEqual(pixel(a, 14, 32), [255, 0, 0, 255], "the farther square shows where it is alone")
    }

    /// Only front faces fill: a square turned away from the camera draws nothing.
    func testAFaceTurnedAwayIsNotFilled() throws {
        let canvas = E.CanvasSize(width: 32, height: 32)
        let camera = E.Camera(distance: 5, lens: 50)
        let toward = try render(renderScene([(square(1, z: 0), material(.flat))], camera: camera, canvas: canvas))
        let away = try render(renderScene([(square(1, z: 0, facing: -1), material(.flat))], camera: camera, canvas: canvas))
        XCTAssertEqual(alpha(toward, 16, 16), 255)
        XCTAssertTrue(away.bytes.allSatisfy { $0 == 0 })
    }

    /// A floor running from in front of the camera to behind it is clipped at the near plane, not
    /// dropped or smeared: it covers the bottom rows and leaves the sky above the horizon clear.
    func testAFloorRunningBehindTheCameraIsClippedAtTheNearPlane() throws {
        let canvas = E.CanvasSize(width: 64, height: 48)
        let floor = E.Mesh(positions: [E.Vec3(-50, -1, 50), E.Vec3(50, -1, 50), E.Vec3(50, -1, -50), E.Vec3(-50, -1, -50)],
                           normals: Array(repeating: E.Vec3(0, 1, 0), count: 4), indices: [0, 1, 2, 0, 2, 3])
        let image = try render(renderScene([(floor, material(.flat))], camera: E.Camera(distance: 5, lens: 30), canvas: canvas))
        for x in [0, 31, 63] {
            XCTAssertEqual(alpha(image, x, 47), 255, "the floor at the bottom, column \(x)")
            XCTAssertEqual(alpha(image, x, 0), 0, "the sky at the top, column \(x)")
        }
    }

    // MARK: Determinism, sampling, cancel

    /// The E2 gate: the same scene gives the same bytes; four samples soften the edge and keep the inside
    /// solid.
    func testFourSamplesSoftenEdgesAndRepeatByteForByte() throws {
        let canvas = E.CanvasSize(width: 64, height: 48)
        let scene = try renderScene([(sphere(0.9), material(.toon, line: 2)), (cube(0.5), material(.shaded, line: 1.5))],
                                    camera: E.Camera(yaw: 40, pitch: 20, distance: 3.5, lens: 35), canvas: canvas)
        let first = try render(scene, sampling: .four)
        let second = try render(scene, sampling: .four)
        XCTAssertEqual(first.bytes, second.bytes)
        let alphas = stride(from: 3, to: first.bytes.count, by: 4).map { first.bytes[$0] }
        XCTAssertTrue(alphas.contains { $0 > 0 && $0 < 255 }, "an edge pixel is part covered")
        XCTAssertEqual(alpha(first, 32, 24), 255, "the inside is solid")
        let single = try render(scene)
        XCTAssertFalse(stride(from: 3, to: single.bytes.count, by: 4).contains { single.bytes[$0] > 0 && single.bytes[$0] < 255 },
                       "one sample a pixel never part-covers")
    }

    func testACancelledRenderThrows() throws {
        let scene = try renderScene([(cube(0.5), material(.flat))], camera: E.Camera(), canvas: E.CanvasSize(width: 16, height: 16))
        XCTAssertThrowsError(try E.CPURenderer().render(scene, window: .whole(scene.canvas), pixelsPerPoint: 1, cancel: { true })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    // MARK: Geometry helpers (the oracle)

    /// Andrew's monotone chain; counter-clockwise in y-down canvas space read as y-up.
    private func convexHull(_ points: [E.Vec2]) -> [E.Vec2] {
        let p = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        func cross(_ o: E.Vec2, _ a: E.Vec2, _ b: E.Vec2) -> Float { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower = [E.Vec2](), upper = [E.Vec2]()
        for q in p { while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], q) <= 0 { lower.removeLast() }; lower.append(q) }
        for q in p.reversed() { while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], q) <= 0 { upper.removeLast() }; upper.append(q) }
        return Array(lower.dropLast() + upper.dropLast())
    }

    /// Positive inside the convex polygon, negative outside: the distance to the nearest edge line.
    private func signedDistance(_ q: E.Vec2, _ hull: [E.Vec2]) -> Float {
        var d = Float.infinity
        for k in hull.indices {
            let a = hull[k], b = hull[(k + 1) % hull.count]
            let e = b - a
            let side = (e.x * (q.y - a.y) - e.y * (q.x - a.x)) / (e * e).sum().squareRoot()
            d = min(d, side)
        }
        return d
    }
}
