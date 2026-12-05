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

    /// `count` sketchy strokes spread over the canvas in four colours; C is A turned 8° about the
    /// centre and moved, each stroke nudged on its own as a redrawing hand would.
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
        for index in 0..<count {
            let start = CGPoint(x: size.width * (0.15 + 0.7 * next()), y: size.height * (0.15 + 0.7 * next()))
            let heading = next() * 2 * .pi, length = size.width * (0.02 + 0.08 * next()), bend = (next() - 0.5) * 2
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

    func testGenerateAndScrubAt8_100_1000Strokes() throws {
        for count in [8, 100, 1000] {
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
}
