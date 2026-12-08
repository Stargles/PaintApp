import XCTest
import UIKit

/// **What a raster stroke's landing costs at the owner's canvas** (VIEWPORT_RENDER §2.4, step V5's A/B): a painted
/// 5000² cel, a short stroke stamped into a `StrokeScratch`, timed from the lift's commit (`StrokeScratch.commit`)
/// to the cel holding the ink — the work a lift does before Undo can be recorded. The same file runs on the build
/// before and after, through the one API both have. Prints `RASTERLAND` lines; asserts nothing about time (a bench in
/// the full suite), only that the ink landed.
final class RasterLandingBench: XCTestCase {

    func testWhatLandingAStrokeOnAPaintedCelCosts() throws {
        let size = CGSize(width: 5000, height: 5000)
        let residency = RasterResidency(budgetBytes: 1 << 32, makeRoom: { _ in true })
        let painted = try RasterSource.render(size: size, using: residency) { context in
            context.setFillColor(UIColor.red.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            return true
        }.get()
        let raster = RasterLayerTexture(size: size, source: painted, strokeCount: 1, residency: residency)
        // The display holds the cel's version between strokes, as the canvas does.
        var shown = raster.snapshot()
        var samples: [Double] = []
        for index in 0..<12 {
            try autoreleasepool {
                let scratch = StrokeScratch(canvasSize: size, role: .additive, residency: residency)
                let x = CGFloat(400 + (index % 6) * 700), y = CGFloat(600 + (index / 6) * 1800)
                for step in 0..<40 {
                    scratch.stampCircle(at: CGPoint(x: x + CGFloat(step) * 4, y: y + CGFloat(step) * 2), radius: 12,
                                        color: .blue, alpha: 1, hardness: 1, blendMode: .normal)
                }
                try scratch.lastMutationResult.get()
                let start = CFAbsoluteTimeGetCurrent()
                try scratch.commit(into: raster).get()
                shown = raster.snapshot()
                samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            }
        }
        withExtendedLifetime(shown) {}
        let image = try XCTUnwrap(raster.renderToUIImage().get().cgImage)
        let rgba = try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(image, width: 1, height: 1, at: (-400, -600)))
        XCTAssertEqual(rgba, [0, 0, 255, 255], "the first stroke's ink landed")
        let sorted = samples.dropFirst().sorted()
        print(String(format: "RASTERLAND 5000² land ms: median %.2f p90 %.2f max %.2f (n=%d, first %.2f)",
                     sorted[sorted.count / 2], sorted[sorted.count * 9 / 10], sorted.last ?? 0, sorted.count, samples[0]))
        print("RASTERLAND residency pixelBytes=\(residency.usage.pixelBytes) highWater=\(residency.usage.highWaterBytes)")
    }
}
