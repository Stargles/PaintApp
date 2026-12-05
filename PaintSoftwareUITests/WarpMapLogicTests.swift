import XCTest
import UIKit

/// The shared warp stage (LIQUIFY.md §4, step L1): `warpThroughMap` on the GPU measured against its CPU
/// oracle — today's sampler, `ImageWarp.warp(…inverseTexelMap:)` reading the same `WarpMap` — and the vector
/// seam, `VectorWarp.mapping` through any `PointWarp`.
///
/// What each agreement test compares: the Metal kernel against the Swift oracle, both reading the identical
/// Float source point per texel (`WarpMap.source(at:)` is the kernel's arithmetic to the bit). Where the
/// sample lands on a texel centre both copy that texel, so the bytes must be **exact**; elsewhere the two
/// round a bilinear blend with different machinery (Swift half-away-from-zero in Double, the GPU's unorm
/// write in float) and may differ by **one level**, never more. Each exact test also checks the oracle
/// against an independent statement of what the map means, so a green test is not two copies of one bug.
final class WarpMapLogicTests: XCTestCase {

    private var engine: MetalWarpEngine!

    override func setUpWithError() throws {
        engine = try XCTUnwrap(MetalWarpEngine.shared, "the simulator has Metal; without it this suite measures nothing")
        XCTAssertNotNil(engine.mapState, "warpThroughMap must be in the test bundle's metallib")
    }

    // MARK: - Fixtures

    /// Premultiplied RGBA8 with every channel ≤ alpha, deterministic, no two neighbours alike.
    private func picture(width: Int, height: Int, seed: UInt64 = 7) -> [UInt8] {
        var state = seed
        func next() -> UInt8 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return UInt8(truncatingIfNeeded: state >> 56)
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let a = Int(next())
            for c in 0..<3 { bytes[i + c] = UInt8(Int(next()) % (a + 1)) }
            bytes[i + 3] = UInt8(a)
        }
        return bytes
    }

    /// The GPU's answer, waited for here — a test thread, not a lane.
    private func gpuWarp(_ map: WarpMap, source: [UInt8], sourceRect: CGRect, destination: CGRect,
                         cancel: CancelToken? = nil) throws -> WarpOutcome {
        let done = expectation(description: "warpThroughMap completes")
        var outcome: WarpOutcome?
        map.warp(source: source, sourceRect: sourceRect, destination: destination, cancel: cancel, engine: engine) {
            outcome = $0; done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return try XCTUnwrap(outcome)
    }

    private struct NoPixels: Error { let outcome: String }
    private func pixels(_ outcome: WarpOutcome, _ message: String) throws -> [UInt8] {
        guard case .pixels(let bytes) = outcome else { throw NoPixels(outcome: "\(message): \(outcome)") }
        return bytes
    }

    private struct Difference { let largest: Int; let differing: Int }
    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Difference {
        var largest = 0, differing = 0
        for (x, y) in zip(a, b) where x != y { largest = max(largest, abs(Int(x) - Int(y))); differing += 1 }
        return Difference(largest: largest, differing: differing)
    }

    // MARK: - Agreement

    /// Integer displacements on part of the map — across a tile seam — and the base everywhere else: every
    /// sample lands on a texel centre, so both backends copy texels and must agree to the byte, and both
    /// must equal the source shifted by hand.
    func testIntegerDisplacementsAgreeToTheByteAndMoveTheTexelsTheyName() throws {
        let sourceRect = CGRect(x: 0, y: 0, width: 700, height: 600)
        let source = picture(width: 700, height: 600)
        let map = try XCTUnwrap(WarpMap(rect: CGRect(x: 0, y: 0, width: 700, height: 600)))
        let moved = CGRect(x: 380, y: 100, width: 300, height: 400)   // crosses x = 512, not y = 512
        XCTAssertTrue(map.writeDisplacements(over: moved) { x, _ in SIMD2(x < 512 ? 37 : -41, -23) })
        XCTAssertEqual(map.tiles.count, 2, "only the two cells the write touched hold memory")
        let destination = CGRect(x: 0, y: 0, width: 700, height: 600)

        let gpu = try pixels(try gpuWarp(map, source: source, sourceRect: sourceRect, destination: destination), "GPU")
        let cpu = try XCTUnwrap(map.referenceWarp(source: source, sourceRect: sourceRect, destination: destination))
        XCTAssertEqual(difference(gpu, cpu).differing, 0, "texel-centre samples are exact in both backends")

        var expected = [UInt8](repeating: 0, count: source.count)
        for y in 0..<600 { for x in 0..<700 {
            let inside = moved.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5))
            let sx = x + (inside ? (x < 512 ? 37 : -41) : 0), sy = y + (inside ? -23 : 0)
            guard sx >= 0, sx < 700, sy >= 0, sy < 600 else { continue }
            for c in 0..<4 { expected[(y * 700 + x) * 4 + c] = source[(sy * 700 + sx) * 4 + c] }
        } }
        XCTAssertEqual(difference(cpu, expected).differing, 0, "the map means: ink at y comes from y + d")
    }

    /// A swirl of fractional displacements, thousands of texels long in places (the RG32Float reason), over
    /// a destination window that is not the map's origin and a source crop that is not the canvas's: every
    /// texel within one level, and differing at all only where a blend rounds near a half.
    func testFractionalDisplacementsAgreeWithinOneLevel() throws {
        let canvas = CGRect(x: 0, y: 0, width: 3200, height: 900)
        let sourceRect = CGRect(x: 40, y: 30, width: 3100, height: 820)
        let source = picture(width: 3100, height: 820, seed: 11)
        let map = try XCTUnwrap(WarpMap(rect: canvas))
        let region = CGRect(x: 2600, y: 100, width: 560, height: 700)
        XCTAssertTrue(map.writeDisplacements(over: region) { x, y in
            let u = Float(x - 2600) / 560, v = Float(y - 100) / 700
            return SIMD2(-2400.37 * u + 3.3 * sin(9 * v), 17.71 * sin(6 * u) - 40.123 * v)
        })
        let destination = CGRect(x: 2500, y: 64, width: 700, height: 760)
        let gpu = try pixels(try gpuWarp(map, source: source, sourceRect: sourceRect, destination: destination), "GPU")
        let cpu = try XCTUnwrap(map.referenceWarp(source: source, sourceRect: sourceRect, destination: destination))
        let d = difference(gpu, cpu)
        print("WARP MAP AGREEMENT fractional largest=\(d.largest) differing=\(d.differing)/\(gpu.count)")
        XCTAssertLessThanOrEqual(d.largest, 1, "a bilinear blend rounded two ways differs by one level at most")
        XCTAssertLessThan(Double(d.differing) / Double(gpu.count), 0.02, "differing must be rare, not a drift everywhere")
        XCTAssertGreaterThan(cpu.filter { $0 != 0 }.count, cpu.count / 4,
                             "the window must hold ink — an empty agreement proves nothing")
    }

    /// A map at half the source's resolution (Liquify's live map at display scale over a full-size source):
    /// the base alone carries destination texel centres onto source texel centres, exactly.
    func testAScaledBaseReadsTheFullResolutionGridExactly() throws {
        let source = picture(width: 800, height: 640, seed: 3)
        let sourceRect = CGRect(x: 0, y: 0, width: 800, height: 640)
        let base = WarpMap.Base(scaleX: 2, scaleY: 2, offsetX: -0.5, offsetY: -0.5)
        let map = try XCTUnwrap(WarpMap(rect: CGRect(x: 0, y: 0, width: 400, height: 320), base: base))
        let destination = CGRect(x: 0, y: 0, width: 400, height: 320)
        let gpu = try pixels(try gpuWarp(map, source: source, sourceRect: sourceRect, destination: destination), "GPU")
        let cpu = try XCTUnwrap(map.referenceWarp(source: source, sourceRect: sourceRect, destination: destination))
        XCTAssertEqual(difference(gpu, cpu).differing, 0)
        var expected = [UInt8](repeating: 0, count: 400 * 320 * 4)
        for y in 0..<320 { for x in 0..<400 { for c in 0..<4 {
            expected[(y * 400 + x) * 4 + c] = source[((2 * y) * 800 + 2 * x) * 4 + c]
        } } }
        XCTAssertEqual(difference(cpu, expected).differing, 0, "texel (x, y) reads source texel (2x, 2y)")
        XCTAssertTrue(map.tiles.isEmpty, "an unwritten map holds no memory")
    }

    // MARK: - Memory and dispatch

    /// A map over a 5000² canvas that moved one brush's worth holds the cells that brush touched — its memory
    /// follows what was written, not the rectangle — and a write outside the rectangle allocates nothing.
    func testAMapHoldsOnlyTheTilesItsWritesTouch() throws {
        let map = try XCTUnwrap(WarpMap(rect: CGRect(x: 0, y: 0, width: 5000, height: 5000)))
        XCTAssertTrue(map.writeDisplacements(over: CGRect(x: 1100, y: 1100, width: 100, height: 100)) { _, _ in SIMD2(1, 1) })
        XCTAssertEqual(map.tiles.count, 1)
        XCTAssertEqual(map.heldBytes, 512 * 512 * 8)
        XCTAssertTrue(map.writeDisplacements(over: CGRect(x: 6000, y: 6000, width: 50, height: 50)) { _, _ in SIMD2(1, 1) })
        XCTAssertEqual(map.tiles.count, 1, "outside the rectangle is the base; nothing is held for it")
        XCTAssertNil(map.writableTile(map.tileIndex(x: 6000, y: 6000)), "no tile is ever made outside the rectangle")
        XCTAssertEqual(map.tiles.count, 1)
        XCTAssertEqual(map.source(at: CGPoint(x: 1100.5, y: 1199.5)), SIMD2(1101.5, 1200.5))
        XCTAssertEqual(map.source(at: CGPoint(x: 1200.5, y: 1100.5)), SIMD2(1200.5, 1100.5), "just past the write")
    }

    /// SCHEDULER.md rule 1: the result comes from the GPU's completion, never from the caller blocking on it
    /// — so it is delivered on another thread than the one that asked.
    func testTheResultArrivesFromTheGPUCompletionNotFromAWait() throws {
        let map = try XCTUnwrap(WarpMap(rect: CGRect(x: 0, y: 0, width: 64, height: 64)))
        let source = picture(width: 64, height: 64)
        let done = expectation(description: "delivered")
        let caller = Thread.current
        var deliveredOnCaller: Bool?
        map.warp(source: source, sourceRect: CGRect(x: 0, y: 0, width: 64, height: 64),
                 destination: CGRect(x: 0, y: 0, width: 64, height: 64), engine: engine) { outcome in
            deliveredOnCaller = Thread.current == caller
            if case .pixels(let bytes) = outcome { XCTAssertEqual(bytes, source, "the identity map copies") }
            else { XCTFail("expected pixels, got \(outcome)") }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(deliveredOnCaller, false, "a caller that waited would have delivered on its own thread")
    }

    /// SCHEDULER.md rule 4: stale work set to cancel before its encode delivers `.cancelled`, nothing else.
    func testACancelledWarpDeliversCancelled() throws {
        let map = try XCTUnwrap(WarpMap(rect: CGRect(x: 0, y: 0, width: 32, height: 32)))
        let token = CancelToken()
        token.cancel()
        let outcome = try gpuWarp(map, source: picture(width: 32, height: 32), sourceRect: CGRect(x: 0, y: 0, width: 32, height: 32),
                                  destination: CGRect(x: 0, y: 0, width: 32, height: 32), cancel: token)
        guard case .cancelled = outcome else { return XCTFail("expected cancelled, got \(outcome)") }
    }

    // MARK: - The vector seam

    /// Any `PointWarp` — Puppet's lattice as much as Liquify's field — moves ink through `VectorWarp.mapping`:
    /// points inside the changed bounds move, the element stays the same element (id, colour, brush, width),
    /// ink outside is byte-identical, and nothing is added (owner, Dec 4).
    func testAnyPointWarpMovesInkPointsAndAddsNothing() throws {
        struct Lift: PointWarp {
            let changedBounds = CGRect(x: 0, y: 0, width: 200, height: 200)
            let isIdentity = false
            func map(_ point: CGPoint) -> CGPoint {
                changedBounds.contains(point) ? CGPoint(x: point.x, y: point.y - 10) : point
            }
        }
        let black = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
        func stroke(_ points: [CGPoint]) -> VectorStroke {
            VectorStroke(brush: TestBrushes.hardRound, color: black, size: 5, opacity: 1,
                         samples: StrokeSamples(points.map { VectorSample(point: $0) }, channels: .pressureOnly))
        }
        let inside = stroke([CGPoint(x: 20, y: 100), CGPoint(x: 120, y: 100)])
        let outside = stroke([CGPoint(x: 400, y: 400), CGPoint(x: 500, y: 400)])
        let result = VectorWarp.mapping([.stroke(inside), .stroke(outside)], through: Lift())
        XCTAssertEqual(result.count, 2, "a warp never adds or removes an element")
        guard case .stroke(let moved) = result[0], case .stroke(let kept) = result[1] else { return XCTFail("strokes stay strokes") }
        XCTAssertEqual(moved.id, inside.id)
        XCTAssertEqual(moved.size, inside.size)
        XCTAssertEqual(moved.color, inside.color)
        XCTAssertTrue(moved.samples.positions.allSatisfy { abs($0.y - 90) < 0.001 }, "every point moved up by ten")
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(kept), try encoder.encode(outside), "ink outside the changed bounds is untouched")
        XCTAssertEqual(try encoder.encode(VectorWarp.mapping([.stroke(inside)], through: Lift(), selectedIDs: []).first?.stroke),
                       try encoder.encode(inside), "an unselected element is untouched")
    }
}
