import XCTest
import UIKit

/// **`CanvasFilter`: the one resampler a stroke is shown by before its render lands and after.**
///
/// The landing is the moment held ink (Core Animation, `CanvasInk`) is replaced by the base or the
/// bake that contains it (a window surface, `BakedFrameWindow.draw`). Core Animation cannot run in a
/// logic test, so these pin the two properties the screen depends on, with the ink executor stood in
/// for by the same bilinear (MEASURED 2026-12-05: Core Animation's `.linear` and this bilinear agree
/// to 1 of 255 on the iPad 9 simulator — `UnlandedInkUITests` is that measurement, held):
///
/// 1. **A stroke's window, shown from its level, is the canvas it lands in, shown from its level** —
///    exactly, at every zoom and turn. That needs the box cut on the canvas's grid and a resampler
///    that does not care where an image's corner is; CoreGraphics' `.medium` is not that (worst 34-97
///    of 255 between the same pixels as a window and as part of the canvas, MEASURED the same day).
/// 2. **The picture path is that resampler**: `BakedFrameWindow.draw` shrinks through `CanvasFilter`
///    and nothing else.
final class CanvasFilterLogicTests: XCTestCase {

    // MARK: - The rule

    /// The level is the floor of log2 of the shrink; not shrunk is nearest (nil). A zoom of exactly 1:2
    /// is level 1 on both executors, whatever float noise the two transforms carry.
    func testTheLevelIsTheFloorOfTheShrinksLog() {
        XCTAssertNil(CanvasFilter.level(sourcePixelsPerScreenPixel: 1))
        XCTAssertNil(CanvasFilter.level(sourcePixelsPerScreenPixel: 0.5))
        XCTAssertEqual(CanvasFilter.level(sourcePixelsPerScreenPixel: 1 / 0.736), 0, "the iPad 9's new document")
        XCTAssertEqual(CanvasFilter.level(sourcePixelsPerScreenPixel: 2 - 1e-9), 1)
        XCTAssertEqual(CanvasFilter.level(sourcePixelsPerScreenPixel: 2), 1)
        XCTAssertEqual(CanvasFilter.level(sourcePixelsPerScreenPixel: 5000.0 / 1620), 1, "the owner's 5000² at fit")
        XCTAssertEqual(CanvasFilter.level(sourcePixelsPerScreenPixel: 4), 2)
    }

    /// The box: each level pixel the rounded mean of the 2x2 block under it, a block half past the
    /// edge averaged with transparency — so a level is linear in the premultiplied pixels.
    func testTheBoxIsTheRoundedMeanOfEachAlignedBlock() throws {
        let (width, height) = (7, 5)
        var source = [UInt8](repeating: 0, count: width * height * 4)
        for index in source.indices { source[index] = UInt8((index * 37 + 11) % 256) }
        var half = [UInt8](repeating: 0, count: 4 * 3 * 4)
        source.withUnsafeBytes { from in
            half.withUnsafeMutableBytes { to in
                canvas_filter_halve(from.bindMemory(to: UInt8.self).baseAddress, width * 4, Int32(width), Int32(height),
                                    to.bindMemory(to: UInt8.self).baseAddress, 4 * 4)
            }
        }
        for y in 0..<3 {
            for x in 0..<4 {
                for channel in 0..<4 {
                    var sum = 0
                    for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] where 2 * x + dx < width && 2 * y + dy < height {
                        sum += Int(source[((2 * y + dy) * width + 2 * x + dx) * 4 + channel])
                    }
                    XCTAssertEqual(Int(half[(y * 4 + x) * 4 + channel]), (sum + 2) / 4, "(\(x), \(y)) channel \(channel)")
                }
            }
        }
    }

    /// **Bilinear at pixel centres, to 1/256 of a pixel** — the GPU's precision. CoreGraphics' and
    /// vImage's bilinear both land on quarter pixels (MEASURED: 8.25 where the centre is 8.33), and
    /// that alone was 30 of 255 against Core Animation; a ramp reads the position straight back.
    func testTheBilinearSamplesEachPixelsCentreToA256thOfAPixel() {
        let width = 64
        var ramp = [UInt8](repeating: 0, count: width * 4)
        for x in 0..<width { for channel in 0..<4 { ramp[x * 4 + channel] = UInt8(x * 4) } }
        let shrink = 1 / 0.736
        var out = [UInt8](repeating: 0, count: 20 * 4)
        ramp.withUnsafeBytes { from in
            out.withUnsafeMutableBytes { to in
                canvas_filter_bilinear(from.bindMemory(to: UInt8.self).baseAddress, width * 4, Int32(width), 1,
                                       shrink, 0, 0, 1, 0, 0, to.bindMemory(to: UInt8.self).baseAddress, 20 * 4, 20, 0, 1)
            }
        }
        // The ramp is 4 a texel, so the value read is 4·u: within rounding of it (0.5, and 4/512 for the
        // weight) when the position is exact; quarter-pixel positions miss by up to half a step more.
        var worst = 0.0
        for x in 2..<20 {
            let u: Double = (Double(x) + 0.5) * shrink - 0.5
            let read = Double(out[x * 4 + 3])
            worst = max(worst, abs(read - 4 * u))
        }
        XCTAssertLessThanOrEqual(worst, 0.6, "within rounding of the exact position (worst \(worst) of a level)")
    }

    // MARK: - The landing, at every zoom

    /// **The stroke's window shown from its level is, pixel for pixel, the canvas it lands in shown
    /// from its level** — at the iPad 9's new-document zoom (0.736, level 0), at the owner's 5000² fit
    /// (level 1), further out (level 2), and turned. The window's corner is deliberately odd, so a
    /// level cut on the window's own corner rather than the canvas's grid fails at level 1 and 2.
    func testAStrokesWindowAndTheCanvasItLandsInShowTheSamePixels() throws {
        let canvasSize = (width: 1024, height: 768)
        let canvas = try XCTUnwrap(Self.strokeCanvas(width: canvasSize.width, height: canvasSize.height))
        let window = (x: 343, y: 245, width: 317, height: 141)
        let windowImage = try XCTUnwrap(canvas.cropping(to: CGRect(x: window.x, y: window.y,
                                                                   width: window.width, height: window.height)))
        let destination = (width: 810, height: 1080)
        for (shrink, angle) in [(1 / 0.736, 0.0), (5000.0 / 1620, 0.0), (5.2, 0.0), (1 / 0.736, 0.4), (2.6, 0.7)]
            as [(CGFloat, CGFloat)] {
            let toSource = CGAffineTransform(translationX: 60.3, y: 40.7).rotated(by: angle).scaledBy(x: shrink, y: shrink)
            let level = try XCTUnwrap(CanvasFilter.level(sourcePixelsPerScreenPixel: shrink))
            let picture = Self.assemble(width: destination.width, height: destination.height) { deliver in
                CanvasFilter.resample(canvas, width: destination.width, height: destination.height,
                                      toSource: toSource, level: level, strip: deliver)
            }
            let ink = try XCTUnwrap(CanvasFilter.level(level, of: windowImage, at: (window.x, window.y)))
            let side = CGFloat(1 << level)
            let toInk = toSource.concatenating(CGAffineTransform(scaleX: 1 / side, y: 1 / side))
                .concatenating(CGAffineTransform(translationX: -CGFloat(ink.levelX), y: -CGFloat(ink.levelY)))
            let held = Self.assemble(width: destination.width, height: destination.height) { deliver in
                CanvasFilter.resample(ink.image, width: destination.width, height: destination.height,
                                      toSource: toInk, level: 0, strip: deliver)
            }
            let inked = picture.filter { $0 > 0 }.count
            XCTAssertGreaterThan(inked, 40, "PREMISE: the stroke is on screen at shrink \(shrink), turn \(angle)")
            let worst = zip(picture, held).map { abs(Int($0) - Int($1)) }.max() ?? 0
            XCTAssertEqual(worst, 0, "shrink \(shrink), turn \(angle), level \(level): the landing changes "
                           + "the stroke's pixels by up to \(worst) of 255")
        }
    }

    /// **The window surfaces are drawn through `CanvasFilter`** — a bake drawn by `BakedFrameWindow`
    /// at the iPad 9's 0.736 is the filter's own picture over the backdrop, so the picture path cannot
    /// quietly go back to a CoreGraphics filter the ink does not share.
    func testTheWindowDrawShrinksThroughTheFilter() throws {
        let canvas = try XCTUnwrap(Self.strokeCanvas(width: 1024, height: 768))
        let canvasSize = CGSize(width: 1024, height: 768)
        let zoom: CGFloat = 0.736 // screen pixels a canvas pixel, the iPad 9's fit to a new document
        let hostToCanvas = CGAffineTransform(translationX: 30, y: 20).scaledBy(x: zoom, y: zoom).inverted()
        let window = try XCTUnwrap(BakedFrameWindow(hostSize: CGSize(width: 810, height: 1080), screenScale: 1,
                                                    hostToCanvas: hostToCanvas))
        let width = Int(window.window.width), height = Int(window.window.height)
        var surface = [UInt8](repeating: 0, count: width * height * 4)
        surface.withUnsafeMutableBytes { buffer in
            guard let cg = Self.topLeftContext(buffer, width: width, height: height) else { return }
            UIGraphicsPushContext(cg)
            window.draw(canvas, canvasSize: canvasSize, backdrop: nil, in: cg)
            UIGraphicsPopContext()
        }
        let level = try XCTUnwrap(CanvasFilter.level(sourcePixelsPerScreenPixel: window.canvasPointsPerPixel))
        let expected = Self.assemble(width: width, height: height) { deliver in
            CanvasFilter.resample(canvas, width: width, height: height,
                                  toSource: window.toSource(of: canvas, canvasSize: canvasSize), level: level, strip: deliver)
        }
        XCTAssertGreaterThan(expected.filter { $0 > 0 }.count, 100, "PREMISE: the stroke is in the window")
        let worst = zip(surface, expected).map { abs(Int($0) - Int($1)) }.max() ?? 0
        XCTAssertLessThanOrEqual(worst, 1, "the surface is the filter's picture (worst \(worst) of 255)")
    }

    // MARK: - Fixtures

    /// A transparent canvas with one curved, translucent, anti-aliased stroke on it — a layer's base.
    private static func strokeCanvas(width: Int, height: Int) -> CGImage? {
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let h = CGFloat(height)
        cg.setStrokeColor(CGColor(srgbRed: 0.1, green: 0, blue: 0.4, alpha: 0.8))
        cg.setLineWidth(3)
        cg.setLineCap(.round)
        cg.move(to: CGPoint(x: 351.3, y: h - 311.7))
        cg.addCurve(to: CGPoint(x: 650.2, y: h - 330.9), control1: CGPoint(x: 450, y: h - 250),
                    control2: CGPoint(x: 550, y: h - 380))
        cg.strokePath()
        return cg.makeImage()
    }

    /// Premultiplied RGBA bytes, top row first, of a destination the strips are drawn into in order.
    private static func assemble(width: Int, height: Int,
                                 _ draw: ((CGImage, CGRect) -> Void) -> Void) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let cg = topLeftContext(buffer, width: width, height: height) else { return }
            cg.interpolationQuality = .none
            UIGraphicsPushContext(cg)
            draw { strip, rect in UIImage(cgImage: strip).draw(in: rect) }
            UIGraphicsPopContext()
        }
        return bytes
    }

    private static func topLeftContext(_ buffer: UnsafeMutableRawBufferPointer, width: Int, height: Int) -> CGContext? {
        guard let cg = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                 bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.translateBy(x: 0, y: CGFloat(height))
        cg.scaleBy(x: 1, y: -1)
        return cg
    }
}
