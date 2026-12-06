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
/// `minificationFilter = .linear` whose contents are the ink's level `k` (`LevelTiles`). This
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

    // MARK: - Ink: the level in tiles, remade where it changed

    /// **Box level `k` of ink kept in tiles on the canvas's grid, so a change costs what it touches.**
    /// The live stroke's window changes under a few dabs a touch-move while the window itself can grow
    /// to the canvas; boxing the whole window each move was canvas-sized work on the main thread
    /// (9.4 ms a move for a 5000² stroke, MEASURED, macOS, 2026-12-05). Here only the level texels
    /// over the changed pixels are boxed again, and only the tiles holding them are made anew: 0.1 ms a
    /// move whether the window is 1500² or 5000² (MEASURED, the same Mac and day, against 1.1 and 16 ms).
    ///
    /// Tile `(i, j)` holds level texels `[i·side, (i+1)·side)` across and down, plus a one-texel
    /// apron on every side copied from its neighbours: a bilinear sample near a tile's edge reads
    /// one texel past it, and with the apron in its own image it reads the texel the whole level
    /// would have given it (`CanvasInk` clips each tile to its inner square). Every texel is the box
    /// of its own aligned `2^k` block, so the texels do not depend on which image of the same ink,
    /// or which change, made them (`CanvasFilterLogicTests`).
    ///
    /// Tiles are immutable once made, so a set of them can be shown in one place and kept in
    /// another while a newer set replaces some of them (the stroke under the pen and the same
    /// stroke held after the lift share them).
    struct LevelTiles {
        /// Level texels along a tile's inner edge: a tile is a quarter of a mebibyte, so a
        /// touch-move remakes a few, and a level over a 16384² canvas has at most 1,024.
        static let side = 256

        struct Key: Hashable {
            let x: Int
            let y: Int
        }

        final class Tile {
            /// The tile's texels, `side + 2` square, apron included; never written once imaged.
            fileprivate let pixels: Pixels
            let image: CGImage

            fileprivate init?(pixels: Pixels) {
                guard let image = pixels.image() else { return nil }
                self.pixels = pixels
                self.image = image
            }
        }

        let level: Int
        private(set) var tiles: [Key: Tile] = [:]
        /// The colour space and layout the tiles hold, set by the first image; another image's
        /// pixels are never mixed into them (`update` refuses).
        private var format: (space: CGColorSpace, info: UInt32)?

        init(level: Int) {
            precondition(level > 0, "level 0 is the image itself")
            self.level = level
        }

        /// The level texels tile `key` shows, apron excluded: `(x, y, width, height)`.
        static func inner(of key: Key) -> (x: Int, y: Int, width: Int, height: Int) {
            (key.x * side, key.y * side, side, side)
        }

        /// **Boxes again the level texels over `changed`** — canvas-grid pixels — from `image`, whose
        /// top-left pixel is canvas-grid pixel `origin`; pixels outside `image` count as transparent.
        /// Answers the tiles it made anew, or nil, changing nothing, when `image` is held in another
        /// colour space or layout than the tiles (the caller builds afresh).
        @discardableResult
        mutating func update(from image: CGImage, at origin: (x: Int, y: Int),
                             changed: (x: Int, y: Int, width: Int, height: Int)) -> [Key]? {
            let space = CanvasFilter.workingSpace(of: image), info = CanvasFilter.workingFormat(of: image)
            if let format {
                guard format.info == info, format.space == space else { return nil }
            } else {
                format = (space, info)
            }
            guard changed.width > 0, changed.height > 0 else { return [] }
            let s = 1 << level, side = Self.side
            let lx0 = CanvasFilter.floorDivide(changed.x, s), ly0 = CanvasFilter.floorDivide(changed.y, s)
            let lx1 = CanvasFilter.floorDivide(changed.x + changed.width + s - 1, s)
            let ly1 = CanvasFilter.floorDivide(changed.y + changed.height + s - 1, s)
            var made: [Key] = []
            // Every tile whose texels, apron included, meet the changed ones.
            for ty in CanvasFilter.floorDivide(ly0 - 1, side)...CanvasFilter.floorDivide(ly1, side) {
                for tx in CanvasFilter.floorDivide(lx0 - 1, side)...CanvasFilter.floorDivide(lx1, side) {
                    let ax = tx * side - 1, ay = ty * side - 1
                    let rx0 = max(lx0, ax), rx1 = min(lx1, ax + side + 2)
                    let ry0 = max(ly0, ay), ry1 = min(ly1, ay + side + 2)
                    guard rx1 > rx0, ry1 > ry0,
                          var boxed = CanvasFilter.pixels(of: image, x: rx0 * s - origin.x, y: ry0 * s - origin.y,
                                                          width: (rx1 - rx0) * s, height: (ry1 - ry0) * s)
                    else { continue }
                    for _ in 0..<level { boxed = CanvasFilter.halved(boxed) }
                    let key = Key(x: tx, y: ty)
                    let pixels = Pixels(width: side + 2, height: side + 2, colorSpace: space, bitmapInfo: info)
                    if let old = tiles[key] { memcpy(pixels.data, old.pixels.data, pixels.bytesPerRow * pixels.height) }
                    let rowBytes = (rx1 - rx0) * 4
                    for row in 0..<(ry1 - ry0) {
                        memcpy(pixels.data + (ry0 - ay + row) * pixels.bytesPerRow + (rx0 - ax) * 4,
                               boxed.data + row * boxed.bytesPerRow, rowBytes)
                    }
                    guard let tile = Tile(pixels: pixels) else { continue }
                    tiles[key] = tile
                    made.append(key)
                }
            }
            return made
        }

        /// The level of all of `image`, top-left at canvas-grid pixel `origin`: every tile it reaches.
        static func built(level: Int, of image: CGImage, at origin: (x: Int, y: Int)) -> LevelTiles {
            var tiles = LevelTiles(level: level)
            tiles.update(from: image, at: origin, changed: (origin.x, origin.y, image.width, image.height))
            return tiles
        }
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
                               out.data, out.bytesPerRow, Int32(width), 0, Int32(rows.count), 0)
        return out.image()
    }

    // MARK: - Pictures drawn straight into the surface

    /// **Draws `image` into `cg`'s own memory**, `width` x `height` pixels from its top-left, where
    /// `toSource` maps a destination point (top-left origin, pixels) to the image's pixels, from box
    /// level `level` — `resample`'s pixels, with nothing copied on the way: the image's bytes are read
    /// where they are (a layer's picture and a bake frame both hand theirs over without a copy) and
    /// each pixel is written once, where it is shown. `over` composites onto what `cg` holds (the
    /// bake over its backdrop); otherwise the pixels are stored. The rows are cut into bands drawn
    /// side by side on every core (SCHEDULER.md rule 6).
    ///
    /// Copying the picture's visible part, and drawing each finished strip into the surface through
    /// CoreGraphics, were two thirds of a draw, and a redraw of an unchanged picture — a pan — paid
    /// them every time where CoreGraphics' `.medium` drew from its cached mip in 1.4–1.5 ms. A full
    /// 2160×1620 window, MEASURED on an 8-core Mac 2026-12-05 (60–70 % idle, two runs): 1.5 ms for a
    /// 2500² picture at level 0 and 2.2 ms for a 5000² one at level 1, against 8.3–8.5 and 13.0–13.4
    /// through strips; the same pixels to the bit.
    ///
    /// Answers false, drawing nothing, when either side is not laid out for it — `image` and `cg`
    /// in different colour spaces or byte orders, `cg` not a bitmap drawn top row first, the image's
    /// bytes not at hand — or the budget has no room for a band's boxes; the caller draws through
    /// `resample` then.
    static func draw(_ image: CGImage, into cg: CGContext, width: Int, height: Int, toSource: CGAffineTransform,
                     level k: Int, over: Bool) -> Bool {
        let format = workingFormat(of: image)
        guard width > 0, height > 0, let base = cg.data, cg.bitsPerPixel == 32, cg.bitsPerComponent == 8,
              cg.width >= width, cg.height >= height,
              cg.ctm == CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(cg.height)),
              image.bitsPerPixel == 32, image.bitsPerComponent == 8,
              format == image.alphaInfo.rawValue | image.bitmapInfo.intersection(.byteOrderMask).rawValue,
              context(cg, holds: format), let space = image.colorSpace, let surfaceSpace = cg.colorSpace,
              sameColours(space, surfaceSpace),
              let data = image.dataProvider?.data, CFDataGetLength(data) >= image.bytesPerRow * image.height,
              let bytes = CFDataGetBytePtr(data)
        else { return false }
        let side = 1 << k
        let levelWidth = (image.width + side - 1) / side, levelHeight = (image.height + side - 1) / side
        // Bands: at least one a core, and at level k past 0 none reading more than a strip's source.
        let cores = max(1, min(ProcessInfo.processInfo.activeProcessorCount, 8))
        var bands: [(rows: Range<Int>, region: (x: Int, y: Int, width: Int, height: Int))] = []
        var row = 0
        var rows = max(1, (height + cores - 1) / cores)
        while row < height {
            rows = min(rows, height - row)
            let box = CGRect(x: 0, y: row, width: width, height: rows).applying(toSource)
            let x0 = max(0, Int((box.minX / CGFloat(side) - 0.5).rounded(.down)))
            let y0 = max(0, Int((box.minY / CGFloat(side) - 0.5).rounded(.down)))
            let x1 = min(levelWidth, Int((box.maxX / CGFloat(side) + 0.5).rounded(.up)) + 1)
            let y1 = min(levelHeight, Int((box.maxY / CGFloat(side) + 0.5).rounded(.up)) + 1)
            if k > 0, rows > 1, (x1 - x0) * (y1 - y0) * side * side > stripSourcePixels {
                rows = max(1, rows / 2)
                continue
            }
            if x1 > x0, y1 > y0 { bands.append((row..<(row + rows), (x0, y0, x1 - x0, y1 - y0))) }
            row += rows
        }
        // A band's boxes at level k: a third of its source again at most, held by a core at a time.
        let grant = k == 0 ? nil : MemoryBudget.shared.admitFromFree(min(cores, bands.count) * stripSourcePixels * 4 / 3)
        guard k == 0 || grant != nil else { return false }
        defer { grant?.release() }
        let destination = UInt(bitPattern: base)
        let stride = cg.bytesPerRow
        let source = UInt(bitPattern: bytes), sourceStride = image.bytesPerRow
        let imageWidth = image.width, imageHeight = image.height
        let finished = withExtendedLifetime(data) {
            Scheduler.fanOut(iterations: bands.count) { index in
                let band = bands[index]
                let out = UnsafeMutablePointer<UInt8>(bitPattern: destination)!
                let from = UnsafePointer<UInt8>(bitPattern: source)!
                guard k > 0 else {
                    canvas_filter_bilinear(from, sourceStride, Int32(imageWidth), Int32(imageHeight),
                                           Double(toSource.a), Double(toSource.b), Double(toSource.c), Double(toSource.d),
                                           Double(toSource.tx), Double(toSource.ty), out, stride, Int32(width),
                                           Int32(band.rows.lowerBound), Int32(band.rows.upperBound), over ? 1 : 0)
                    return
                }
                // The band's region boxed from the picture where it lies; past its right or bottom edge
                // transparent, as `pixels(of:)` reads it.
                let region = band.region
                let sx = region.x * side, sy = region.y * side
                let readWidth = min(region.width * side, imageWidth - sx), readHeight = min(region.height * side, imageHeight - sy)
                var level = Pixels(width: (region.width * side + 1) / 2, height: (region.height * side + 1) / 2,
                                   colorSpace: space, bitmapInfo: format)
                canvas_filter_halve(from + sy * sourceStride + sx * 4, sourceStride, Int32(readWidth), Int32(readHeight),
                                    level.data, level.bytesPerRow)
                for _ in 1..<k { level = halved(level) }
                let scale = 1 / CGFloat(side)
                let map = toSource.concatenating(CGAffineTransform(scaleX: scale, y: scale))
                    .concatenating(CGAffineTransform(translationX: -CGFloat(region.x), y: -CGFloat(region.y)))
                canvas_filter_bilinear(level.data, level.bytesPerRow, Int32(region.width), Int32(region.height),
                                       Double(map.a), Double(map.b), Double(map.c), Double(map.d), Double(map.tx), Double(map.ty),
                                       out, stride, Int32(width), Int32(band.rows.lowerBound), Int32(band.rows.upperBound),
                                       over ? 1 : 0)
            }
        }
        return finished
    }

    /// Whether `cg`'s pixels are laid out as `format` names (alpha placement and byte order).
    private static func context(_ cg: CGContext, holds format: UInt32) -> Bool {
        let info = cg.bitmapInfo
        let alpha = CGImageAlphaInfo(rawValue: info.rawValue & CGBitmapInfo.alphaInfoMask.rawValue)
        guard alpha == .premultipliedFirst || alpha == .premultipliedLast else { return false }
        return (alpha!.rawValue | info.intersection(.byteOrderMask).rawValue) == format
    }

    /// Whether a picture in `space` drawn into a surface in `surfaceSpace` keeps its bytes: the same
    /// space, or sRGB and device RGB, which are the same on the iPad (CoreGraphics matches nothing
    /// between them there; the bake is device RGB, a layer's picture sRGB, a window surface device RGB).
    private static func sameColours(_ space: CGColorSpace, _ surfaceSpace: CGColorSpace) -> Bool {
        if space == surfaceSpace { return true }
        let device = CGColorSpaceCreateDeviceRGB()
        let both = [space, surfaceSpace]
        return both.allSatisfy { $0 == device || $0.name == CGColorSpace.sRGB }
    }

    fileprivate static func floorDivide(_ value: Int, _ divisor: Int) -> Int {
        value >= 0 ? value / divisor : -((-value + divisor - 1) / divisor)
    }
}
