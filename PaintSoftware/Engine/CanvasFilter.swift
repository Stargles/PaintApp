import CoreGraphics
import Foundation

/// **The one resampler that puts canvas pixels on the screen** — the layer pictures and the bake
/// drawn into their window surfaces (`BakedFrameWindow.draw`), and every piece of ink Core Animation
/// shows over them (the stroke under the pen, ink held until its base lands, a lifted float:
/// `CanvasInk`). A stroke leaves one and appears in the other at the landing, so the two must draw
/// the same pixels at every zoom, or the edge of every lifted stroke visibly changes when its render
/// lands (`UnlandedInkUITests.testBothStrokesSurviveTheRenderLanding`, red 20 of 255 on the iPad 9's
/// fit zoom of 0.736 while the ink was Core Animation's trilinear and the picture CoreGraphics'
/// `.medium`).
///
/// **The rule.** A picture shown at `r` source pixels a screen pixel (`r` above 1: shrunk) is shown
/// from its box level `k = floor(log2 r)` — the mean of each aligned `2^k`-pixel square, the squares
/// counted from the *canvas's* origin — sampled bilinearly at each screen pixel's centre with weights
/// to 1/256, which is what a GPU's bilinear sampler does. At `r` of 1 or less it is nearest, as
/// before. Shrunk by less than half (`k` = 0) it is plain bilinear; a stroke of thin ink at a
/// quarter of the size is still the box's average of it, so nothing vanishes at fit zoom
/// (`CanvasLayerFilterLogicTests`).
///
/// **Two executors, one definition.** Core Animation runs it for ink: a layer with
/// `minificationFilter = .linear` whose contents are the ink's level `k` (`level(_:of:at:)`). This
/// type runs it for pictures (`resample`), with the bilinear in `CanvasFilterKernels.c`. MEASURED
/// 2026-12-05 on the iPad 9 simulator: the two agree to 1 of 255 at one pixel of a landed stroke,
/// where trilinear against `.medium` differed by 20. Neither half could be CoreGraphics or vImage:
/// both quantize bilinear positions to quarter pixels (worst 30 against the GPU), and `.medium`'s
/// prefilter is not shift-invariant — the same pixels drawn as a window and as part of the canvas
/// differed by up to 97 (MEASURED, macOS CoreGraphics, the same day).
///
/// **Why it is exact and not merely close.** Both the box and the bilinear are linear in the
/// premultiplied pixels, so the level of a stroke's window, placed where it sits on the canvas, is
/// the level of the canvas's new ink — as long as both are cut on the same grid. That is why a level
/// is always aligned to the canvas's `2^k` grid and never to the picture's own corner.
nonisolated enum CanvasFilter {

    /// Absorbs float noise in a ratio read off two transforms, so a zoom of exactly 1:2 is level 1 on
    /// both executors rather than level 1 on one and level 0 on the other.
    static let tolerance: CGFloat = 1e-6

    /// The box level a picture shown at `sourcePixelsPerScreenPixel` is drawn from, or nil when it is
    /// not shrunk (nearest).
    static func level(sourcePixelsPerScreenPixel r: CGFloat) -> Int? {
        guard r.isFinite, r > 1 + tolerance else { return nil }
        return max(0, Int((log2(r) + tolerance).rounded(.down)))
    }

    // MARK: - Pixels

    /// Premultiplied 8-bit pixels this type owns, top row first, in the colour space and channel order
    /// of the picture they were read from — so nothing is converted on the way through (a conversion
    /// each way was a third of a draw, MEASURED), and what CoreGraphics composites at the end is what
    /// it would have composited from the picture itself. The kernels treat every channel alike.
    final class Pixels {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let colorSpace: CGColorSpace
        let bitmapInfo: UInt32
        let data: UnsafeMutablePointer<UInt8>

        init(width: Int, height: Int, colorSpace: CGColorSpace, bitmapInfo: UInt32 = Pixels.bitmapInfo) {
            self.width = width
            self.height = height
            self.bytesPerRow = width * 4
            self.colorSpace = colorSpace
            self.bitmapInfo = bitmapInfo
            // calloc, not `initialize(repeating:)`: the app's UI suites run a Debug build, where that is
            // a Swift loop a byte at a time over every strip's buffer.
            data = calloc(max(1, width * height * 4), 1)!.assumingMemoryBound(to: UInt8.self)
        }

        deinit { free(data) }

        /// Big-endian RGBA, for a picture whose own layout is not one of `workingFormat`'s.
        static let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue

        /// A context over these bytes, y up as CoreGraphics draws.
        func context() -> CGContext? {
            CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                      space: colorSpace, bitmapInfo: bitmapInfo)
        }

        /// An image of these bytes as they are now (copied, so the buffer stays this type's).
        func image() -> CGImage? {
            guard width > 0, height > 0 else { return nil }
            return context()?.makeImage()
        }
    }

    /// The colour space pixels read from `image` are held in: its own when it is an RGB one.
    static func workingSpace(of image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb { return space }
        return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    /// The layout pixels read from `image` are held in: its own when it is premultiplied 8-bit RGBA
    /// in either order (the bake and every window surface are BGRA), so the copy is a copy.
    static func workingFormat(of image: CGImage) -> UInt32 {
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.colorSpace?.model == .rgb else {
            return Pixels.bitmapInfo
        }
        let alpha = image.alphaInfo
        guard alpha == .premultipliedFirst || alpha == .premultipliedLast else { return Pixels.bitmapInfo }
        let order = image.bitmapInfo.intersection(.byteOrderMask)
        guard order == .byteOrder32Little || order == .byteOrder32Big || order == [] else { return Pixels.bitmapInfo }
        return alpha.rawValue | order.rawValue
    }

    /// `image`'s pixels in columns `[x, x + width)` and rows `[y, y + height)` (top row 0), copied
    /// 1:1 — transparent wherever that reaches past the image.
    static func pixels(of image: CGImage, x: Int, y: Int, width: Int, height: Int) -> Pixels? {
        guard width > 0, height > 0 else { return nil }
        let pixels = Pixels(width: width, height: height, colorSpace: workingSpace(of: image),
                            bitmapInfo: workingFormat(of: image))
        guard let context = pixels.context() else { return nil }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        // Only the part inside the picture is drawn, cropped first: a strip reads its own rows, never
        // the whole picture (drawing the whole picture clipped cost a strip as much as a window).
        let inside = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            .intersection(CGRect(x: x, y: y, width: width, height: height))
        guard !inside.isNull, inside.width > 0, inside.height > 0, let crop = image.cropping(to: inside) else { return pixels }
        // The crop's top-left at (inside.minX - x, inside.minY - y) in a top-left frame, y up.
        context.draw(crop, in: CGRect(x: inside.minX - CGFloat(x), y: CGFloat(y + height) - inside.maxY,
                                      width: inside.width, height: inside.height))
        return pixels
    }

    /// One box level down (`canvas_filter_halve`).
    static func halved(_ pixels: Pixels) -> Pixels {
        let half = Pixels(width: (pixels.width + 1) / 2, height: (pixels.height + 1) / 2,
                          colorSpace: pixels.colorSpace, bitmapInfo: pixels.bitmapInfo)
        canvas_filter_halve(pixels.data, pixels.bytesPerRow, Int32(pixels.width), Int32(pixels.height),
                            half.data, half.bytesPerRow)
        return half
    }

    // MARK: - Ink: what Core Animation is handed

    /// **Box level `k` of `image`, whose top-left pixel sits at canvas-grid pixel `(x, y)`**, cut on the
    /// canvas's grid: the result's top-left pixel is level-`k` pixel `(levelX, levelY)` of the canvas,
    /// and it covers every level pixel the image touches. Level 0 is the image itself.
    static func level(_ k: Int, of image: CGImage, at origin: (x: Int, y: Int))
        -> (image: CGImage, levelX: Int, levelY: Int)? {
        guard k > 0 else { return (image, origin.x, origin.y) }
        let side = 1 << k
        let levelX = floorDivide(origin.x, side), levelY = floorDivide(origin.y, side)
        let levelRight = floorDivide(origin.x + image.width + side - 1, side)
        let levelBottom = floorDivide(origin.y + image.height + side - 1, side)
        let alignedX = levelX * side, alignedY = levelY * side
        guard var pixels = pixels(of: image, x: alignedX - origin.x, y: alignedY - origin.y,
                                  width: (levelRight - levelX) * side, height: (levelBottom - levelY) * side)
        else { return nil }
        for _ in 0..<k { pixels = halved(pixels) }
        guard let shown = pixels.image() else { return nil }
        return (shown, levelX, levelY)
    }

    // MARK: - Pictures: what the window surfaces are drawn with

    /// The most source pixels one strip reads at level 0 — what bounds a draw's working memory, which
    /// is never the size of the canvas or of the window.
    static let stripSourcePixels = 1 << 20
    /// What a draw holds at most while it runs (`BakedFrameWindow.draw` asks the budget for it): the
    /// strip's source read, its box levels (a third as much again) and the strip it makes.
    static let stripWorkingBytes = stripSourcePixels * 4 * 2
    /// The strip a draw makes do with when the budget has no room for `stripWorkingBytes`: about a
    /// mebibyte of working memory, an eighth of a full strip, so the picture is still drawn by the same
    /// rule. Not thinner: each strip costs a crop, two buffers and an image of its own, and at 16 K
    /// pixels (two rows of a window) a window took twice as long as with full strips — long enough that
    /// playback's draws never finished inside a flip (MEASURED, macOS, 2026-12-05: 27 against 12 ms
    /// for the 2500² bake; at 128 K, 10-11 ms, as with full strips).
    static let refusedStripSourcePixels = 1 << 17

    /// **Draws `image` into a destination `width` x `height` pixels**, where `toSource` maps a
    /// destination point (top-left origin, pixels) to the image's pixels, from box level `level`.
    /// The result is handed over in horizontal strips, each an image and its rectangle in destination
    /// pixels, top to bottom; each strip reads only the part of the image it shows.
    static func resample(_ image: CGImage, width: Int, height: Int, toSource: CGAffineTransform, level k: Int,
                         maxSourcePixels: Int = stripSourcePixels, strip deliver: (CGImage, CGRect) -> Void) {
        guard width > 0, height > 0 else { return }
        let side = 1 << k
        let levelWidth = (image.width + side - 1) / side, levelHeight = (image.height + side - 1) / side
        var row = 0
        var rows = height
        while row < height {
            rows = min(rows, height - row)
            let box = CGRect(x: 0, y: row, width: width, height: rows).applying(toSource)
            // The texels the bilinear can reach at level k: one either side of the box's corners.
            let x0 = max(0, Int((box.minX / CGFloat(side) - 0.5).rounded(.down)))
            let y0 = max(0, Int((box.minY / CGFloat(side) - 0.5).rounded(.down)))
            let x1 = min(levelWidth, Int((box.maxX / CGFloat(side) + 0.5).rounded(.up)) + 1)
            let y1 = min(levelHeight, Int((box.maxY / CGFloat(side) + 0.5).rounded(.up)) + 1)
            if rows > 1, (x1 - x0) * (y1 - y0) * side * side > maxSourcePixels {
                rows = max(1, rows / 2)
                continue
            }
            if x1 > x0, y1 > y0,
               let out = draw(image, level: k, region: (x0, y0, x1 - x0, y1 - y0), toSource: toSource,
                              width: width, rows: row..<(row + rows)) {
                deliver(out, CGRect(x: 0, y: row, width: width, height: rows))
            }
            row += rows
        }
    }

    /// One strip: the level region read and boxed, then sampled into the strip's rows.
    private static func draw(_ image: CGImage, level k: Int, region: (x: Int, y: Int, width: Int, height: Int),
                             toSource: CGAffineTransform, width: Int, rows: Range<Int>) -> CGImage? {
        let side = 1 << k
        guard var source = pixels(of: image, x: region.x * side, y: region.y * side,
                                  width: region.width * side, height: region.height * side) else { return nil }
        for _ in 0..<k { source = halved(source) }
        let out = Pixels(width: width, height: rows.count, colorSpace: source.colorSpace, bitmapInfo: source.bitmapInfo)
        // Destination rows `rows` are the strip's rows 0..<count: shift the map down by the first row,
        // then into level k's texels and to the region's corner.
        let scale = 1 / CGFloat(side)
        let map = CGAffineTransform(translationX: 0, y: CGFloat(rows.lowerBound))
            .concatenating(toSource)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: -CGFloat(region.x), y: -CGFloat(region.y)))
        canvas_filter_bilinear(source.data, source.bytesPerRow, Int32(source.width), Int32(source.height),
                               Double(map.a), Double(map.b), Double(map.c), Double(map.d), Double(map.tx), Double(map.ty),
                               out.data, out.bytesPerRow, Int32(width), 0, Int32(rows.count))
        return out.image()
    }

    private static func floorDivide(_ value: Int, _ divisor: Int) -> Int {
        value >= 0 ? value / divisor : -((-value + divisor - 1) / divisor)
    }
}
