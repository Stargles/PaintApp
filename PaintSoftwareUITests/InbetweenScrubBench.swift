import XCTest
import UIKit
import CoreGraphics

/// **What Generate and one scrub step cost in the app, at 8, 100 and 1,000 strokes a key** (TODO 40
/// step 3; the owner's bar: scrubbing an unbaked in-between near real time, Generate fast and not
/// scaling much with stroke count).
///
/// Through `CanvasManager`, not only the engine: Generate is `interpolate(mode: .generate)` until the
/// span lands; a scrub step is what the slider's drag does a tick — mint the derivation on the main
/// thread (`derivedCelContent(overridingT:)`), then draw it off it (`render(.preview)`). The engine's
/// own share (`InbetweenSpan` build, `ink(at:)`) is printed beside it.
///
/// Opt-in behind `PAINTAPP_BENCH` (`TEST_RUNNER_` on the command line) and named `…Bench`, so the fast
/// tier does not run it. Read the `INBETWEEN |` lines.
@MainActor
final class InbetweenScrubBench: XCTestCase {

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PAINTAPP_BENCH"] != nil,
                          "InbetweenScrubBench is opt-in; set PAINTAPP_BENCH=1 to re-measure.")
    }

    private static let canvas = CGSize(width: 2048, height: 2048)
    private static let pointsPerStroke = 60

    /// `count` sketchy strokes in four colours, one to a cell of a grid over the canvas, so each stays a
    /// line of its own (random strokes at 1,000 overlap into a few big lines and measure an easier
    /// drawing); C is A turned 8° about the centre and moved, each stroke nudged on its own as a
    /// redrawing hand would.
    private func keys(_ count: Int) -> (a: [VectorStroke], c: [VectorStroke]) {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(Double((state >> 33) & 0xFF_FFFF) / Double(0xFF_FFFF))
        }
        let colours = [CodableColor(red: 0, green: 0, blue: 0, alpha: 1), CodableColor(red: 0.8, green: 0, blue: 0, alpha: 1),
                       CodableColor(red: 0, green: 0.4, blue: 0.8, alpha: 1), CodableColor(red: 0.1, green: 0.6, blue: 0.1, alpha: 1)]
        let size = Self.canvas, centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let angle: CGFloat = 8 * .pi / 180
        var a: [VectorStroke] = [], c: [VectorStroke] = []
        let side = Int(CGFloat(count).squareRoot().rounded(.up)), cell = size.width * 0.7 / CGFloat(side)
        for index in 0..<count {
            let heading = next() * 2 * .pi, length = cell * (0.45 + 0.2 * next()), bend = (next() - 0.5) * 1.2
            let middle = CGPoint(x: size.width * 0.15 + (CGFloat(index % side) + 0.5) * cell,
                                 y: size.height * 0.15 + (CGFloat(index / side) + 0.5) * cell)
            let start = CGPoint(x: middle.x - cos(heading) * length / 2, y: middle.y - sin(heading) * length / 2)
            let points = (0..<Self.pointsPerStroke).map { i -> CGPoint in
                let f = CGFloat(i) / CGFloat(Self.pointsPerStroke - 1)
                let h = heading + bend * f
                return CGPoint(x: start.x + cos(h) * length * f, y: start.y + sin(h) * length * f)
            }
            let nudge = CGPoint(x: (next() - 0.5) * 6, y: (next() - 0.5) * 6)
            let moved = points.map { p -> CGPoint in
                let d = CGPoint(x: p.x - centre.x, y: p.y - centre.y)
                return CGPoint(x: centre.x + d.x * cos(angle) - d.y * sin(angle) + 90 + nudge.x,
                               y: centre.y + d.x * sin(angle) + d.y * cos(angle) + 40 + nudge.y)
            }
            let colour = colours[index % colours.count]
            func stroke(_ points: [CGPoint]) -> VectorStroke {
                VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: colour, size: 8, opacity: 1,
                             samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                                    channels: .pressureOnly))
            }
            a.append(stroke(points))
            c.append(stroke(moved))
        }
        return (a, c)
    }

    private func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

    private func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    /// Where Generate's time goes, by the engine's own stages (the gaps between its checkpoints):
    /// lines A, lines C, pieces and the rough fit, matching round 1, round 2 with the still repair and the
    /// rigid-ink factorisation, carry A, carry C and the rest.
    func testWhereGenerateSpendsItsTime() throws {
        let names = ["lines A", "lines C", "pieces+fit", "match 1", "match 2+rigid", "carry A", "carry C+rest"]
        for count in [100, 1000] {
            let (a, c) = keys(count)
            var marks: [Double] = []
            _ = InbetweenSpan(keyA: a.map { .stroke($0) }, keyC: c.map { .stroke($0) }, checkpoint: { marks.append(self.now()) })
            marks.append(now())
            let stages = zip(names, zip(marks, marks.dropFirst()).map { $1 - $0 })
                .map { String(format: "%@ %.0f", $0, $1) }.joined(separator: ", ")
            print("INBETWEEN STAGES | strokes \(count)/key | ms: \(stages)")
        }
    }

    func testGenerateAndScrubAt8_100_1000Strokes() throws {
        for count in [8, 100, 1000, 8, 100, 1000] {
            let manager = CanvasManager()
            manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
            manager.canvasSize = Self.canvas
            manager.streamCoordinator.startsClients = false
            manager.addVectorLayer()
            let layer = manager.currentLayerIndex
            let cels = (0..<3).map { i in
                Cel(id: UUID(), startFrame: i * 4, frameCount: 4, raster: .empty(size: Self.canvas),
                    vector: .empty(size: Self.canvas))
            }
            manager.layers[layer].cels = cels
            let (a, c) = keys(count)
            for s in a { cels[0].vector?.addStroke(s) }
            for s in c { cels[2].vector?.addStroke(s) }
            manager.enterInterpolateMode()
            for cel in [cels[0], cels[2]] {
                manager.toggleInterpolationReference(celID: cel.id, inLayer: manager.layers[layer].id)
            }

            // Generate: the press (main), then until the span lands.
            let pressed = now()
            XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: layer, celIndex: 1))
            let pressMain = now() - pressed
            let deadline = Date().addingTimeInterval(120)
            while manager.inbetweens.isBuilding && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.0005)) }
            let generate = now() - pressed
            XCTAssertFalse(manager.inbetweens.isBuilding, "the span landed")

            // The engine's own build, the same keys, nothing else.
            let built = now()
            let span = InbetweenSpan(keyA: a.map { .stroke($0) }, keyC: c.map { .stroke($0) })
            let engineBuild = now() - built

            // Scrub: twenty ticks across the span.
            var mint: [Double] = [], render: [Double] = [], ink: [Double] = []
            let cel = manager.layers[layer].cels[1]
            for step in 0..<20 {
                let t = 0.025 + 0.95 * CGFloat(step) / 19
                let m0 = now()
                let content = try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: cel.startFrame, overridingT: t))
                mint.append(now() - m0)
                XCTAssertFalse(content.isProvisional)
                let r0 = now()
                XCTAssertNotNil(content.render(.preview))
                render.append(now() - r0)
                let i0 = now()
                _ = span.ink(at: t)
                ink.append(now() - i0)
            }
            let points = count * Self.pointsPerStroke * 2
            print(String(format: "INBETWEEN | strokes %4d/key | points %6d | generate %8.1f ms (press on main %6.2f) | engine build %8.1f ms | scrub step: mint on main %6.3f ms, render off main %7.1f ms, engine frame %6.2f ms (medians of 20)",
                         count, points, generate, pressMain, engineBuild, median(mint), median(render), median(ink)))
        }
    }


    /// **What a guide costs (TODO 40 step 6, §12 R4), on the bench scenes**: the ball with its hand-drawn
    /// arc; every other scene (`InbetweenBenchScenes.names`) with an arc from key A's middle to key C's,
    /// bowed up. For each: the
    /// engine's build without and with the guide, a scrub step's engine frame without and with it (medians
    /// of 20), and through the manager the guide's own Generate — `recordGuide` until the guided span
    /// lands — and a scrub step on the guided in-between (mint on main, render off it). Read the
    /// `INBETWEEN GUIDE |` lines.
    func testGenerateAndScrubWithAGuideOnTheBenchScenes() throws {
        let size = Self.canvas
        for scene in InbetweenBenchScenes.names + InbetweenBenchScenes.names {
            let keys = try XCTUnwrap(InbetweenBenchScenes.keys(scene, canvas: size))
            let black = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
            let strokes = keys.prefix(2).map { key in
                key.map { points in
                    VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: black, size: 8, opacity: 1,
                                 samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                                        channels: .pressureOnly))
                }
            }
            let guidePoints: [CGPoint]
            if scene == "ball" {
                guidePoints = InbetweenBenchScenes.ballGuide(canvas: size)
            } else {
                let a = Inbetween.centroid(keys[0].flatMap { $0 }), c = Inbetween.centroid(keys[1].flatMap { $0 })
                let bow = CGPoint(x: (a.x + c.x) / 2, y: (a.y + c.y) / 2 - size.height * 0.15)
                guidePoints = (0..<40).map { i in
                    let u = CGFloat(i) / 39
                    return a * ((1 - u) * (1 - u)) + bow * (2 * u * (1 - u)) + c * (u * u)
                }
            }
            let times = Inbetween.cumulativeArc(guidePoints).map { $0 / 800 }
            let guide = Inbetween.Guide(points: guidePoints, times: times)
            let a = strokes[0].map { VectorElement.stroke($0) }, c = strokes[1].map { VectorElement.stroke($0) }

            func build(_ guides: [Inbetween.Guide]) -> (Double, InbetweenSpan) {
                var best = Double.infinity, made: InbetweenSpan!
                for _ in 0..<3 {
                    let t0 = now()
                    made = InbetweenSpan(keyA: a, keyC: c, guides: guides)
                    best = min(best, now() - t0)
                }
                return (best, made)
            }
            func frames(_ span: InbetweenSpan) -> Double {
                median((0..<20).map { step in
                    let t = 0.025 + 0.95 * CGFloat(step) / 19
                    let t0 = now()
                    _ = span.ink(at: t)
                    return now() - t0
                })
            }
            let (plainBuild, plain) = build([])
            let (guidedBuild, guided) = build([guide])

            // Through the manager: the guide drawn on an in-between that has landed.
            let manager = CanvasManager()
            manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
            manager.canvasSize = size
            manager.streamCoordinator.startsClients = false
            manager.addVectorLayer()
            let layer = manager.currentLayerIndex
            let cels = (0..<3).map { i in
                Cel(id: UUID(), startFrame: i * 4, frameCount: 4, raster: .empty(size: size), vector: .empty(size: size))
            }
            manager.layers[layer].cels = cels
            for s in strokes[0] { cels[0].vector?.addStroke(s) }
            for s in strokes[1] { cels[2].vector?.addStroke(s) }
            manager.enterInterpolateMode()
            for cel in [cels[0], cels[2]] { manager.toggleInterpolationReference(celID: cel.id, inLayer: manager.layers[layer].id) }
            XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: layer, celIndex: 1))
            manager.currentFrame = 4
            XCTAssertTrue(manager.settleInbetweens(timeout: 120))
            let drawn = now()
            XCTAssertTrue(manager.recordGuide(points: guidePoints, times: times))
            let pressMain = now() - drawn
            XCTAssertTrue(manager.settleInbetweens(timeout: 120))
            let generate = now() - drawn
            var mint: [Double] = [], render: [Double] = []
            let cel = manager.layers[layer].cels[1]
            for step in 0..<20 {
                let t = 0.025 + 0.95 * CGFloat(step) / 19
                let m0 = now()
                let content = try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: cel.startFrame, overridingT: t))
                mint.append(now() - m0)
                XCTAssertFalse(content.isProvisional)
                let r0 = now()
                XCTAssertNotNil(content.render(.preview))
                render.append(now() - r0)
            }
            let points = (strokes[0] + strokes[1]).reduce(0) { $0 + $1.samples.count }
            print(String(format: "INBETWEEN GUIDE | %@ | strokes %d+%d | points %5d | engine build %6.1f ms → %6.1f with the guide | engine frame %5.2f ms → %5.2f | guide drawn: generate %6.1f ms (main %5.2f) | scrub step, guided: mint on main %5.3f ms, render off main %6.1f ms (medians of 20)",
                         scene, strokes[0].count, strokes[1].count, points, plainBuild, guidedBuild, frames(plain), frames(guided),
                         generate, pressMain, median(mint), median(render)))
        }
    }
}
