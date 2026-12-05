import XCTest
import Metal

/// What `warpThroughMap` costs at the owner's canvas size, 5000² (LIQUIFY.md §6). Prints only — no
/// wall-clock assertion (docs/TESTING.md); not in the fast tier. Each figure is four samples, warm.
///
/// - **full**: one 5000² destination resampled through a map written everywhere (100 tiles, the worst
///   case), GPU time from the command buffer's own clock and wall time from commit to completion.
/// - **lift tile**: one 512² region through one written tile — §5's lift unit.
/// - **bytes**: `WarpMap.warp(source:…)` end to end at 5000², upload and readback included.
final class WarpThroughMapBench: XCTestCase {

    func testWarpThroughMapAt5000Squared() throws {
        let engine = try XCTUnwrap(MetalWarpEngine.shared)
        let side = 5000
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let map = try XCTUnwrap(WarpMap(rect: rect))
        XCTAssertTrue(map.writeDisplacements(over: rect) { x, y in
            SIMD2(7.25 * sin(Float(y) / 97), 5.5 * cos(Float(x) / 131))
        }, "100 tiles must be admitted")
        let source = try XCTUnwrap(engine.makeTexture(width: side, height: side, usage: [.shaderRead]))
        let result = try XCTUnwrap(engine.makeTexture(width: side, height: side, usage: [.shaderWrite]))
        let tileResult = try XCTUnwrap(engine.makeTexture(width: 512, height: 512, usage: [.shaderWrite]))

        func run(_ destination: CGRect, into texture: MTLTexture) throws -> (gpu: Double, wall: Double) {
            let commands = try XCTUnwrap(engine.queue.makeCommandBuffer())
            XCTAssertTrue(engine.encodeWarpThroughMap(map, source: source, sourceOrigin: (0, 0), destination: destination,
                                                      into: texture, at: (0, 0), commands: commands))
            let done = expectation(description: "gpu")
            let start = CFAbsoluteTimeGetCurrent()
            var wall = 0.0
            commands.addCompletedHandler { _ in wall = CFAbsoluteTimeGetCurrent() - start; done.fulfill() }
            commands.commit()
            wait(for: [done], timeout: 60)
            return ((commands.gpuEndTime - commands.gpuStartTime) * 1000, wall * 1000)
        }
        _ = try run(rect, into: result)
        for sample in 1...4 {
            let full = try run(rect, into: result)
            let tile = try run(CGRect(x: 2048, y: 2048, width: 512, height: 512), into: tileResult)
            print(String(format: "WARP BENCH sample %d full5000 gpu=%.2fms wall=%.2fms tile512 gpu=%.3fms wall=%.3fms",
                         sample, full.gpu, full.wall, tile.gpu, tile.wall))
        }

        let bytes = [UInt8](repeating: 128, count: side * side * 4)
        for sample in 1...4 {
            let done = expectation(description: "bytes")
            let start = CFAbsoluteTimeGetCurrent()
            var outcome = "none"
            map.warp(source: bytes, sourceRect: rect, destination: rect, engine: engine) {
                if case .pixels = $0 { outcome = "pixels" } else { outcome = "\($0)" }
                done.fulfill()
            }
            let returned = CFAbsoluteTimeGetCurrent() - start
            wait(for: [done], timeout: 60)
            print(String(format: "WARP BENCH sample %d bytes5000 call-returned=%.2fms delivered=%.2fms outcome=%@",
                         sample, returned * 1000, (CFAbsoluteTimeGetCurrent() - start) * 1000, outcome))
        }
    }
}
