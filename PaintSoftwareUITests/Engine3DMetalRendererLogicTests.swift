import Metal
import XCTest

/// FIGURE_3D.md E4: the Metal backend (`Engine3D/Metal/MetalRenderer.swift`) held to the CPU reference
/// (E2) — parity on fixtures and on the mannequin, strips and tiles equal to the whole frame, every tile a
/// checkpoint, the job admitted at its peak and handing it all back, the tile read from the machine — and
/// §4's cost measured (an attachment, never asserted: no wall clock in the fast tier).
final class Engine3DMetalRendererLogicTests: XCTestCase {
    typealias E = Engine3D
    typealias F = Engine3DFixtures

    private func metal(samples: Int = 4, tileEdge: Int? = nil) throws -> E.MetalRenderer {
        try XCTUnwrap(E.MetalRenderer(samples: samples, tileEdge: tileEdge), "the GPU backend and its e3d* functions must load")
    }

    private func cpu(_ scene: E.RenderScene, window: E.CanvasWindow? = nil, pixelsPerPoint: Float = 1,
                     sampling: E.CPURenderer.Sampling = .four) throws -> E.RGBA8Image {
        try E.CPURenderer(sampling: sampling).render(scene, window: window ?? .whole(scene.canvas), pixelsPerPoint: pixelsPerPoint,
                                                     cancel: { false })
    }

    private func gpu(_ renderer: E.MetalRenderer, _ scene: E.RenderScene, window: E.CanvasWindow? = nil,
                     pixelsPerPoint: Float = 1) throws -> E.RGBA8Image {
        try renderer.render(scene, window: window ?? .whole(scene.canvas), pixelsPerPoint: pixelsPerPoint, cancel: { false })
    }

    // MARK: Parity — the oracle

    /// How a GPU picture stands against the reference's, pixel by pixel:
    /// - **away from edges** — no step of more than 12 levels in any channel within two pixels — a pixel is
    ///   within 1 level, or, on a seam too faint to count as an edge (two overlapping parts meeting), within
    ///   one sample's share of the step around it (`1 + range/4` over its 3×3);
    /// - **at an edge**, MSAA's tolerance: in linear light, within one sample of four's share of the
    ///   contrast around it (a quarter of its 5×5 range, or of its own colour) plus a level — rarely two
    ///   samples, where an edge runs along two sample positions or a toon terminator turns slowly.
    struct Parity: CustomStringConvertible {
        var smooth = 0, smoothOverOne = 0, smoothWorst = 0, smoothBeyondSeam = 0
        var edges = 0, edgesOverOne = 0, edgeWorst = 0, edgesBeyondOneSample = 0, edgesBeyondTwoSamples = 0

        var description: String {
            "away from edges: \(smooth) px, worst \(smoothWorst), \(smoothOverOne) over 1 level, \(smoothBeyondSeam) beyond a seam's sample; "
                + "edges: \(edges) px, worst \(edgeWorst), \(edgesOverOne) over 1 level, \(edgesBeyondOneSample) beyond one sample, \(edgesBeyondTwoSamples) beyond two"
        }
    }

    static func linear(_ byte: UInt8, alpha: UInt8) -> Float {
        guard alpha > 0 else { return 0 }
        let a = Float(alpha) / 255, e = min(1, Float(byte) / 255 / a)
        let decoded = e <= 0.040_45 ? e / 12.92 : pow((e + 0.055) / 1.055, 2.4)
        return decoded * a
    }

    static func parity(_ reference: E.RGBA8Image, _ picture: E.RGBA8Image) -> Parity {
        precondition(reference.width == picture.width && reference.height == picture.height)
        let w = reference.width, h = reference.height
        /// Premultiplied linear light a channel (alpha as it is).
        func linearImage(_ image: E.RGBA8Image) -> [Float] {
            (0..<(w * h * 4)).map { i in
                i % 4 == 3 ? Float(image.bytes[i]) / 255 : Self.linear(image.bytes[i], alpha: image.bytes[i - i % 4 + 3])
            }
        }
        let refLinear = linearImage(reference), picLinear = linearImage(picture)
        /// One level up from `byte`, in linear light.
        let level = (0...255).map { b in max(Self.linear(UInt8(min(255, b + 1)), alpha: 255) - Self.linear(UInt8(b), alpha: 255), 1 / 255) }
        var result = Parity()
        var range5 = [Int](repeating: 0, count: 4), range3 = [Int](repeating: 0, count: 4), lin5 = [Float](repeating: 0, count: 4)
        for y in 0..<h {
            for x in 0..<w {
                for c in 0..<4 {
                    var lo = 255, hi = 0, lo3 = 255, hi3 = 0, llo = Float.infinity, lhi = -Float.infinity
                    for yy in max(0, y - 2)...min(h - 1, y + 2) {
                        for xx in max(0, x - 2)...min(w - 1, x + 2) {
                            let i = (yy * w + xx) * 4 + c
                            let v = Int(reference.bytes[i])
                            lo = min(lo, v); hi = max(hi, v)
                            if abs(xx - x) <= 1, abs(yy - y) <= 1 { lo3 = min(lo3, v); hi3 = max(hi3, v) }
                            llo = min(llo, refLinear[i]); lhi = max(lhi, refLinear[i])
                        }
                    }
                    range5[c] = hi - lo; range3[c] = hi3 - lo3; lin5[c] = lhi - llo
                }
                let isEdge = range5.contains { $0 > 12 }
                var worst = 0
                for c in 0..<4 {
                    let i = (y * w + x) * 4 + c
                    let r = Int(reference.bytes[i]), d = abs(r - Int(picture.bytes[i]))
                    worst = max(worst, d)
                    if isEdge {
                        // One sample's share of the contrast it flips between: what the 5×5 shows, or this pixel's own
                        // colour un-premultiplied (a line thinner than the window never shows whole).
                        let a = max(1e-6, refLinear[i - c + 3]), b = max(1e-6, picLinear[i - c + 3])
                        let contrast = c == 3 ? 1 : max(lin5[c], refLinear[i] / a, picLinear[i] / b)
                        let off = abs(refLinear[i] - picLinear[i]) - level[r] - 1e-4
                        if off > contrast / 4 { result.edgesBeyondOneSample += 1 }
                        if off > contrast / 2 { result.edgesBeyondTwoSamples += 1 }
                    } else if d > 1 + range3[c] / 4 {
                        result.smoothBeyondSeam += 1
                    }
                }
                if isEdge {
                    result.edges += 1
                    result.edgeWorst = max(result.edgeWorst, worst)
                    if worst > 1 { result.edgesOverOne += 1 }
                } else {
                    result.smooth += 1
                    result.smoothWorst = max(result.smoothWorst, worst)
                    if worst > 1 { result.smoothOverOne += 1 }
                }
            }
        }
        return result
    }

    /// The E4 bar: at most 1 in 10,000 pixels away from edges over a level, each on a seam; at most 1 % of
    /// edge pixels over a level, 0.2 % beyond one sample and none beyond two.
    private func assertParity(_ reference: E.RGBA8Image, _ picture: E.RGBA8Image, _ what: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(picture.width, reference.width, what, file: file, line: line)
        XCTAssertEqual(picture.height, reference.height, what, file: file, line: line)
        guard picture.width == reference.width, picture.height == reference.height else { return }
        let p = Self.parity(reference, picture)
        XCTAssertGreaterThan(p.smooth, 0, "\(what): the picture must have an inside", file: file, line: line)
        XCTAssertEqual(p.smoothBeyondSeam, 0, "\(what): \(p)", file: file, line: line)
        XCTAssertLessThanOrEqual(p.smoothOverOne * 10_000, p.smooth, "\(what): \(p)", file: file, line: line)
        XCTAssertEqual(p.edgesBeyondTwoSamples, 0, "\(what): \(p)", file: file, line: line)
        XCTAssertLessThanOrEqual(p.edgesBeyondOneSample * 500, max(p.edges, 1000), "\(what): \(p)", file: file, line: line)
        XCTAssertLessThanOrEqual(p.edgesOverOne * 100, max(p.edges, 100), "\(what): \(p)", file: file, line: line)
    }

    // MARK: Parity with E2

    /// Every shading model — toon in two and three tones, flat, shaded, line only — with and without the
    /// outline, through a perspective and an orthographic camera, at one and two pixels a point: the GPU's
    /// four samples against the reference's four, its one against the reference's one.
    func testEveryShadingModelMatchesTheCPUReference() throws {
        let canvas = E.CanvasSize(width: 96, height: 64)
        let renderer = try metal(), single = try metal(samples: 1)
        XCTAssertEqual(single.sampleCount, 1)
        let looks: [(String, [(E.Mesh, E.Material)])] = [
            ("flat cube", [(F.cube(0.7), F.material(.flat))]),
            ("toon + line", [(F.sphere(0.9), F.material(.toon, line: 2)), (F.cube(0.45), F.material(.toon, line: 2))]),
            ("three tones", [(F.sphere(0.9), F.material(.toon, bands: 3))]),
            ("shaded + line", [(F.sphere(0.9), F.material(.shaded, line: 1.5)), (F.cube(0.5), F.material(.shaded))]),
            ("line only before a cube", [(F.sphere(0.9), F.material(.lineOnly, line: 2)), (F.cube(1.2), F.material(.flat))]),
        ]
        let cameras = [E.Camera(yaw: 35, pitch: 25, distance: 4, lens: 40),
                       E.Camera(projection: .orthographic, yaw: -20, pitch: 10, distance: 4, lens: 35)]
        for (name, meshes) in looks {
            for (c, camera) in cameras.enumerated() where OracleSweep.includes(debug: c == 0) {
                let scene = try F.renderScene(meshes, camera: camera, canvas: canvas)
                for ppp: Float in [1, 2] {
                    assertParity(try cpu(scene, pixelsPerPoint: ppp), try gpu(renderer, scene, pixelsPerPoint: ppp),
                                 "\(name), camera \(c), \(ppp) px/pt, four samples")
                }
                assertParity(try cpu(scene, sampling: .single), try gpu(single, scene), "\(name), camera \(c), one sample")
            }
        }
        // Two suns of different brightness: the toon terminator weighs each by it, shaded light sums them.
        let suns: [E.Light] = [.ambient(E.Light.Ambient(strength: 0.15)),
                               .sun(E.Light.Sun(azimuth: 70, elevation: 20, color: E.RGB(r: 1, g: 0.8, b: 0.5), strength: 1.2)),
                               .sun(E.Light.Sun(azimuth: -60, elevation: 50, color: E.RGB(r: 0.4, g: 0.5, b: 1), strength: 0.4))]
        for material in [F.material(.toon, line: 1, bands: 3), F.material(.toon), F.material(.shaded)] {
            let scene = try F.renderScene([(F.sphere(0.9), material), (F.cube(0.4), material)], camera: cameras[0], canvas: canvas, lights: suns)
            assertParity(try cpu(scene), try gpu(renderer, scene), "\(material.shading) under two suns")
        }
    }

    /// The owner's figure (§13 Q1/Q2: Clip Studio's look) at his 1080×810: the smooth man Shaded and in
    /// Toon with an outline, running, and the other looks and styles — half the points at two pixels each,
    /// so the outline's pixels scale too.
    func testTheMannequinMatchesTheCPUReference() throws {
        let canvas = E.CanvasSize(width: 540, height: 405)
        let renderer = try metal()
        let figures: [(String, Mannequin.Figure)] = [
            ("smooth, shaded, run", Mannequin.Figure(look: .smooth, style: .shaded, pose: .run, hands: .relaxed, placement: E.Placement(yaw: 38))),
            ("smooth, toon + line, stand", Mannequin.Figure(look: .smooth, style: .twoTone, pose: .stand, hands: .relaxed, placement: E.Placement(yaw: -28))),
            ("wooden, two-tone, reach", Mannequin.Figure(look: .wooden, style: .twoTone, pose: .reach, hands: .open, placement: E.Placement(yaw: 15))),
            ("blocks, blue line, sit", Mannequin.Figure(look: .blocks, style: .blueLine, pose: .sit, hands: .fist, placement: E.Placement(yaw: -50))),
        ]
        for (name, figure) in figures where OracleSweep.includes(debug: name == figures[0].0) {
            let (scene, meshes) = Mannequin.shot([(E.NodeID("fig1"), figure)], canvas: canvas)
            let render = try E.RenderScene(posed: scene.posed(atFrame: 0, channels: E.ChannelValues()), canvas: canvas, meshes: meshes)
            assertParity(try cpu(render, pixelsPerPoint: 2), try gpu(renderer, render, pixelsPerPoint: 2), name)
        }
    }

    // MARK: Windows and tiles

    /// RENDER.md §3.8 and §2 ruling 8: a strip and a tile of the canvas render the same pixels as the whole
    /// frame's rows, and a frame cut into many tiles inside one render is the frame in one tile — byte for
    /// byte, fill, tones and outline alike.
    func testAStripAndATileEqualTheWholeFramesRows() throws {
        let canvas = E.CanvasSize(width: 96, height: 64)
        let scene = try F.renderScene([(F.sphere(0.9), F.material(.toon, line: 2)), (F.cube(0.45), F.material(.shaded, line: 2))],
                                      camera: E.Camera(yaw: 25, pitch: 15, distance: 3.2, lens: 35), canvas: canvas)
        let renderer = try metal(tileEdge: 4096), tiled = try metal(tileEdge: 64)
        for ppp: Float in [1, 2] {
            let whole = try gpu(renderer, scene, pixelsPerPoint: ppp)
            XCTAssertEqual(renderer.tiles(width: whole.width, height: whole.height).count, 1)
            XCTAssertGreaterThan(tiled.tiles(width: whole.width, height: whole.height).count, 1)
            XCTAssertEqual(try gpu(tiled, scene, pixelsPerPoint: ppp).bytes, whole.bytes, "cut into 64-pixel tiles at \(ppp) px/pt")
            for window in [E.CanvasWindow(x: 0, y: 0, width: 96, height: 40), E.CanvasWindow(x: 0, y: 40, width: 96, height: 24),
                           E.CanvasWindow(x: 30, y: 9, width: 41, height: 30)] {
                let part = try gpu(renderer, scene, window: window, pixelsPerPoint: ppp)
                let x0 = Int(window.x * ppp), y0 = Int(window.y * ppp)
                var differing = 0
                for y in 0..<part.height {
                    for x in 0..<(part.width * 4) where part.bytes[y * part.width * 4 + x] != whole.bytes[((y0 + y) * whole.width + x0) * 4 + x] {
                        differing += 1
                    }
                }
                XCTAssertEqual(differing, 0, "window \(window) at \(ppp) px/pt")
            }
        }
    }

    /// SCHEDULER.md rule 3: the render polls before its geometry and before every tile, and a cancel stops
    /// it at the next tile.
    func testEachTileIsACheckpointAndACancelStopsAtTheNext() throws {
        let canvas = E.CanvasSize(width: 96, height: 64)
        let scene = try F.renderScene([(F.sphere(0.9), F.material(.toon, line: 2))], camera: E.Camera(distance: 3.2), canvas: canvas)
        let renderer = try metal(tileEdge: 32)
        let tiles = renderer.tiles(width: 96, height: 64)
        XCTAssertEqual(tiles.count, 6)
        XCTAssertEqual(tiles.last, E.MetalRenderer.Tile(x: 64, y: 32, width: 32, height: 32))
        var polls = 0
        _ = try renderer.render(scene, window: .whole(canvas), pixelsPerPoint: 1, cancel: { polls += 1; return false })
        XCTAssertEqual(polls, 1 + tiles.count, "once before the geometry, once before each tile")
        polls = 0
        XCTAssertThrowsError(try renderer.render(scene, window: .whole(canvas), pixelsPerPoint: 1, cancel: { polls += 1; return polls == 3 })) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(polls, 3, "stopped before the second tile")
    }

    /// SCHEDULER.md rule 5, FIGURE_3D §4.2: the job is admitted for its peak — the picture, the geometry
    /// and one tile — before it holds anything, holds exactly that while every tile runs, and hands all of
    /// it back however it ends; a later job that does not fit is refused whole before its first checkpoint,
    /// an answer never.
    func testTheJobIsAdmittedAtItsPeakAndGivesItAllBack() throws {
        let canvas = E.CanvasSize(width: 96, height: 64)
        let sphere = F.sphere(0.9)
        let scene = try F.renderScene([(sphere, F.material(.toon, line: 2))], camera: E.Camera(distance: 3.2), canvas: canvas)
        let renderer = try metal(tileEdge: 32)
        let peak = renderer.peakBytes(scene, window: .whole(canvas), pixelsPerPoint: 1)
        let tileBytes = 32 * 32 * E.MetalRenderer.tileBytesPerPixel(samples: renderer.sampleCount, memoryless: renderer.memoryless)
        XCTAssertEqual(peak, 96 * 64 * 4 + sphere.positions.count * 56 + sphere.indices.count * 4 + tileBytes)

        let budget = MemoryBudget(totalBytes: 64 << 20)
        var held = [Int]()
        let picture = try renderer.render(scene, window: .whole(canvas), pixelsPerPoint: 1, budget: budget, as: .later) {
            held.append(budget.inFlightBytes)
        }
        XCTAssertEqual(picture.width, 96)
        XCTAssertEqual(held, Array(repeating: peak, count: 7), "the peak, held whole at every checkpoint")
        XCTAssertEqual(budget.inFlightBytes, 0, "all of it back")

        var checkpoints = 0
        XCTAssertThrowsError(try renderer.render(scene, window: .whole(canvas), pixelsPerPoint: 1, budget: budget, as: .later) {
            checkpoints += 1
            if checkpoints == 3 { throw JobCancelled() }
        }) { XCTAssertTrue($0 is JobCancelled, "the job's own cancel comes back out") }
        XCTAssertEqual(budget.inFlightBytes, 0, "a cancelled render hands it back")

        budget.totalBytes = peak / 2
        checkpoints = 0
        XCTAssertThrowsError(try renderer.render(scene, window: .whole(canvas), pixelsPerPoint: 1, budget: budget, as: .later) {
            checkpoints += 1
        }) { XCTAssertEqual($0 as? E.MetalRenderer.Refused, E.MetalRenderer.Refused(bytes: peak)) }
        XCTAssertEqual(checkpoints, 0, "refused before it began")
        XCTAssertEqual(budget.inFlightBytes, 0)
        XCTAssertNoThrow(try renderer.render(scene, window: .whole(canvas), pixelsPerPoint: 1, budget: budget, as: .answer) {},
                         "an answer is never refused")
        XCTAssertEqual(budget.inFlightBytes, 0)
    }

    /// The machine-independent rule: the tile is the largest power of two whose working set fits 1/256 of
    /// the machine's memory, within its largest texture — 1024² on the iPad 9's 3 GB — and this machine's
    /// renderer reads its own.
    func testTheTileIsReadFromTheMachine() throws {
        let memoryless = E.MetalRenderer.tileBytesPerPixel(samples: 4, memoryless: true)
        XCTAssertEqual(memoryless, 12)
        XCTAssertEqual(E.MetalRenderer.tileBytesPerPixel(samples: 4, memoryless: false), 60)
        let gib: UInt64 = 1 << 30
        XCTAssertEqual(E.MetalRenderer.tileEdge(memoryBytes: 3 * gib, maxTextureDimension: 16_384, bytesPerPixel: 12), 1024)
        XCTAssertEqual(E.MetalRenderer.tileEdge(memoryBytes: 16 * gib, maxTextureDimension: 16_384, bytesPerPixel: 12), 2048)
        XCTAssertEqual(E.MetalRenderer.tileEdge(memoryBytes: 3 * gib, maxTextureDimension: 16_384, bytesPerPixel: 60), 256)
        XCTAssertEqual(E.MetalRenderer.tileEdge(memoryBytes: 1 << 40, maxTextureDimension: 8_192, bytesPerPixel: 12), 8192)
        XCTAssertEqual(E.MetalRenderer.tileEdge(memoryBytes: 1 << 20, maxTextureDimension: 16_384, bytesPerPixel: 12), 64)

        let renderer = try metal()
        XCTAssertEqual(renderer.tileEdge, E.MetalRenderer.tileEdge(
            memoryBytes: ProcessInfo.processInfo.physicalMemory, maxTextureDimension: E.MetalRenderer.maxTextureDimension(renderer.device),
            bytesPerPixel: E.MetalRenderer.tileBytesPerPixel(samples: renderer.sampleCount, memoryless: renderer.memoryless)))
    }

    // MARK: §4's cost

    /// FIGURE_3D §4.4 and §5.5's figures, measured on the machine the test runs on (MEASURED there;
    /// INFERRED for any other): the q12 man at 1080×810 through E2 and E4, and a 5000² picture through E4
    /// at this machine's tile and at the iPad 9's 1024² — each render's wall time, its slowest tile (the
    /// checkpoint interval) and its admitted peak. Attached to the result, never asserted.
    func testTheCostOfARender() throws {
        let renderer = try metal(), ipadTiles = try metal(tileEdge: 1024)
        var lines = ["device \(renderer.device.name), samples \(renderer.sampleCount), memoryless \(renderer.memoryless), "
                     + "tile \(renderer.tileEdge)², physical memory \(ProcessInfo.processInfo.physicalMemory >> 20) MiB"]
        let figure = Mannequin.Figure(look: .smooth, style: .shaded, pose: .run, hands: .relaxed, placement: E.Placement(yaw: 38))
        for (canvas, ppp) in [(E.CanvasSize(width: 1080, height: 810), Float(1)), (E.CanvasSize(width: 5000, height: 5000), Float(1))] {
            let (scene, meshes) = Mannequin.shot([(E.NodeID("fig1"), figure)], canvas: canvas)
            let render = try E.RenderScene(posed: scene.posed(atFrame: 0, channels: E.ChannelValues()), canvas: canvas, meshes: meshes)
            let triangles = render.draws.reduce(0) { $0 + $1.indices.count / 3 }
            if canvas.width < 2000 {
                let start = Date()
                _ = try cpu(render, pixelsPerPoint: ppp)
                lines.append(String(format: "E2 %.0f×%.0f, 4 samples, %d triangles: %.1f ms", canvas.width, canvas.height, triangles,
                                    Date().timeIntervalSince(start) * 1000))
            }
            for (name, r) in [("E4", renderer), ("E4 at 1024² tiles", ipadTiles)] {
                _ = try gpu(r, render, pixelsPerPoint: ppp)   // warm: pipelines and the shader cache
                var times = [Double](), slowest = 0.0
                for _ in 0..<3 {
                    var last = Date(), first = true
                    let start = last
                    let picture = try r.render(render, window: .whole(canvas), pixelsPerPoint: ppp, cancel: {
                        let now = Date()
                        if !first { slowest = max(slowest, now.timeIntervalSince(last)) }
                        first = false; last = now
                        return false
                    })
                    slowest = max(slowest, Date().timeIntervalSince(last))
                    times.append(Date().timeIntervalSince(start))
                    XCTAssertEqual(picture.width, Int(canvas.width * ppp))
                }
                let peak = r.peakBytes(render, window: .whole(canvas), pixelsPerPoint: ppp)
                lines.append(String(format: "%@ %.0f×%.0f, %d tiles: best %.1f ms, median %.1f ms, slowest tile %.1f ms, peak %.1f MiB",
                                    name, canvas.width, canvas.height, r.tiles(width: Int(canvas.width * ppp), height: Int(canvas.height * ppp)).count,
                                    times.min()! * 1000, times.sorted()[1] * 1000, slowest * 1000, Double(peak) / 1_048_576))
            }
        }
        let attachment = XCTAttachment(string: lines.joined(separator: "\n"))
        attachment.name = "e4-cost"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
