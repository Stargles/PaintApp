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
                                       shrink, 0, 0, 1, 0, 0, to.bindMemory(to: UInt8.self).baseAddress, 20 * 4, 20, 0, 1, 0)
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
            let held = Self.shownAsInk(windowImage, at: (window.x, window.y), level: level,
                                       width: destination.width, height: destination.height, toSource: toSource)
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
            window.draw(ImagePictureSource(canvas), canvasSize: canvasSize, backdrop: nil, in: cg)
            UIGraphicsPopContext()
        }
        let level = try XCTUnwrap(CanvasFilter.level(sourcePixelsPerScreenPixel: window.canvasPointsPerPixel))
        let expected = Self.assemble(width: width, height: height) { deliver in
            CanvasFilter.resample(canvas, width: width, height: height,
                                  toSource: window.toSource(of: ImagePictureSource(canvas).wholeRegion, of: ImagePictureSource(canvas), canvasSize: canvasSize), level: level, strip: deliver)
        }
        XCTAssertGreaterThan(expected.filter { $0 > 0 }.count, 100, "PREMISE: the stroke is in the window")
        let worst = zip(surface, expected).map { abs(Int($0) - Int($1)) }.max() ?? 0
        XCTAssertLessThanOrEqual(worst, 1, "the surface is the filter's picture (worst \(worst) of 255)")
    }

    /// **A stroke's tiles changed a touch-move at a time are the tiles of the finished stroke, to the
    /// bit** — apron included — while the window grows under it, as `StrokeScratch` grows it. This is
    /// what lets the live stroke be boxed only where each move's dabs landed (SCHEDULER.md rule 2): a
    /// change region that missed a neighbouring tile's apron, or a box cut off the canvas's grid,
    /// leaves a stale texel here.
    func testTilesChangedAMoveAtATimeAreTheFinishedStrokesTiles() throws {
        let width = 2300, height = 1300
        let segments = 9
        let finished = try XCTUnwrap(Self.strokeCanvas(width: width, height: height, segments: segments))
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        for level in [1, 2] {
            var incremental = CanvasFilter.LevelTiles(level: level)
            var window = CGRect.null
            var drawn: [CGRect] = []
            for move in 1...segments {
                // Each move changes exactly its own dabs' rectangle: the finished stroke, shown only
                // inside the rectangles the moves so far have reached.
                let changed = Self.segmentBounds(move, of: segments, height: CGFloat(height)).integral
                drawn.append(changed)
                // The window grows by more than the dabs, to an odd corner, as the scratch's does.
                window = window.union(changed.insetBy(dx: -37, dy: -23)).integral.intersection(canvas)
                let image = try XCTUnwrap(Self.shown(finished, inside: drawn, cropped: window))
                let made = try XCTUnwrap(incremental.update(from: image, at: (Int(window.minX), Int(window.minY)),
                    changed: (Int(changed.minX), Int(changed.minY), Int(changed.width), Int(changed.height))))
                XCTAssertFalse(made.isEmpty, "PREMISE: move \(move) changed a tile")
            }
            let whole = CanvasFilter.LevelTiles.built(level: level, of: finished, at: (0, 0))
            let inked = whole.tiles.filter { Self.bytes(of: $0.value.image).contains { $0 > 0 } }
            XCTAssertGreaterThanOrEqual(inked.count, 3, "PREMISE: the stroke crosses tiles at level \(level)")
            for (key, tile) in inked {
                let mine = try XCTUnwrap(incremental.tiles[key], "level \(level): tile \(key) never made")
                let worst = zip(Self.bytes(of: mine.image), Self.bytes(of: tile.image)).map { abs(Int($0) - Int($1)) }.max()
                XCTAssertEqual(worst, 0, "level \(level), tile \(key): a texel the moves left stale")
            }
        }
    }

    /// **A change that starts on a tile's first texel reaches the apron of the tile before it** —
    /// the one texel that tile's bilinear reads past its own edge. Missed, the seam between the two
    /// shows the ink a frame late, or never.
    func testAChangeOnATilesFirstTexelReachesTheApronOfTheTileBefore() throws {
        for level in [1, 2] {
            let s = 1 << level, edge = CanvasFilter.LevelTiles.side * s   // canvas pixel of tile 1's first texel
            let blank = try XCTUnwrap(Self.context(width: edge * 2, height: 64)?.makeImage())
            let inked = try XCTUnwrap(Self.context(width: edge * 2, height: 64))
            inked.setFillColor(CGColor(srgbRed: 0.2, green: 0.1, blue: 0.7, alpha: 0.9))
            inked.fill(CGRect(x: edge, y: 20, width: 3 * s, height: 10))
            let image = try XCTUnwrap(inked.makeImage())
            var tiles = CanvasFilter.LevelTiles.built(level: level, of: blank, at: (0, 0))
            try XCTUnwrap(tiles.update(from: image, at: (0, 0), changed: (edge, 64 - 30, 3 * s, 10)))
            let whole = CanvasFilter.LevelTiles.built(level: level, of: image, at: (0, 0))
            let before = CanvasFilter.LevelTiles.Key(x: 0, y: 0)
            let expected = Self.bytes(of: try XCTUnwrap(whole.tiles[before]).image)
            XCTAssertTrue(expected.contains { $0 > 0 }, "PREMISE: the ink is in tile 0's apron at level \(level)")
            let mine = Self.bytes(of: try XCTUnwrap(tiles.tiles[before]).image)
            XCTAssertEqual(zip(mine, expected).map { abs(Int($0) - Int($1)) }.max(), 0,
                           "level \(level): tile 0's apron missed the change in tile 1")
        }
    }

    /// **A real stroke's images, followed change by change (`StrokeScratch.change(of:)`), give the
    /// finished image's level** — what `CanvasInk` shows the live stroke from — while the window grows
    /// under the pen, for ink and for an eraser over a picture (whose grown window shows the picture
    /// where it grew). A change the scratch forgot to record leaves a stale tile here.
    func testAStrokesImagesFollowedChangeByChangeGiveItsFinishedLevel() throws {
        let size = CGSize(width: 1600, height: 1000)
        let backdrop = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { context in
                for x in stride(from: 0, to: 1600, by: 40) {
                    UIColor(red: CGFloat(x) / 1600, green: 0.6, blue: 0.3, alpha: 1).setFill()
                    context.fill(CGRect(x: CGFloat(x), y: 0, width: 40, height: 1000))
                }
            }
        let roles: [(String, StrokeScratch.Role)] = [
            ("ink", .additive),
            ("eraser", .subtractive(backdrop: CelContentPicture(size: size, window: CGRect(origin: .zero, size: size),
                                                                backing: nil, ink: .rendered(backdrop)))),
        ]
        for (name, role) in roles {
            let scratch = StrokeScratch(canvasSize: size, role: role, opacity: 0.7)
            var tiles = CanvasFilter.LevelTiles(level: 1)
            var previous: UIImage?
            var last: (image: CGImage, origin: (x: Int, y: Int))?
            for move in 0..<12 {
                // Six dabs a move, each move further along, so the window grows several times.
                for dab in 0..<6 {
                    let t = CGFloat(move * 6 + dab)
                    scratch.stampCircle(at: CGPoint(x: 120 + t * 17.3, y: 300 + 220 * sin(t / 9)), radius: 9,
                                        color: .black, alpha: 0.8, hardness: 0.5, blendMode: .normal)
                }
                let image = try XCTUnwrap(scratch.image, "\(name): move \(move) shows nothing")
                let cg = try XCTUnwrap(image.cgImage)
                XCTAssertEqual(CGFloat(cg.width), scratch.windowRect.width, "PREMISE: one pixel a point")
                let origin = (x: Int(scratch.windowRect.minX), y: Int(scratch.windowRect.minY))
                if let previous {
                    let change = try XCTUnwrap(StrokeScratch.change(of: image), "\(name): move \(move) records no change")
                    XCTAssertTrue(change.basis === previous, "\(name): move \(move) changed from the image before it")
                    for rect in change.changed {
                        let r = rect.integral
                        XCTAssertNotNil(tiles.update(from: cg, at: origin,
                                                     changed: (Int(r.minX), Int(r.minY), Int(r.width), Int(r.height))))
                    }
                } else {
                    tiles = CanvasFilter.LevelTiles.built(level: 1, of: cg, at: origin)
                }
                previous = image
                last = (cg, origin)
            }
            let finished = try XCTUnwrap(last)
            XCTAssertGreaterThan(finished.image.width, 1000, "PREMISE: \(name)'s window grew across the canvas")
            let whole = CanvasFilter.LevelTiles.built(level: 1, of: finished.image, at: finished.origin)
            XCTAssertGreaterThanOrEqual(whole.tiles.count, 4, "PREMISE: \(name) crosses tiles")
            for (key, tile) in whole.tiles {
                let expected = Self.bytes(of: tile.image)
                guard let mine = tiles.tiles[key] else {
                    XCTAssertFalse(expected.contains { $0 > 0 }, "\(name): tile \(key) was never made")
                    continue
                }
                let worst = zip(Self.bytes(of: mine.image), expected).map { abs(Int($0) - Int($1)) }.max()
                XCTAssertEqual(worst, 0, "\(name), tile \(key): a change the stroke did not record")
            }
        }
    }

    /// `image`'s pixels inside `rects` and transparent elsewhere, cropped to `window` (top-left pixels).
    private static func shown(_ image: CGImage, inside rects: [CGRect], cropped window: CGRect) -> CGImage? {
        guard let cg = context(width: image.width, height: image.height) else { return nil }
        let h = CGFloat(image.height)
        cg.clip(to: rects.map { CGRect(x: $0.minX, y: h - $0.maxY, width: $0.width, height: $0.height) })
        cg.interpolationQuality = .none
        cg.setBlendMode(.copy)
        cg.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return cg.makeImage()?.cropping(to: window)
    }

    /// **A picture is drawn straight into a window surface's own memory** — the surface
    /// `WindowSurfaceView` makes (BGRA, device RGB, top row first), a picture laid out as a bake frame
    /// is — and over the backdrop already there, the pixels the strips drawn by CoreGraphics give. A
    /// pan redraws an unchanged picture this way: copying it and drawing strips through CoreGraphics
    /// were two thirds of a draw. If the direct path stopped engaging, this goes red, not slow.
    func testAPictureIsDrawnStraightIntoTheSurfaceOverItsBackdrop() throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let stroke = try XCTUnwrap(Self.strokeCanvas(width: 1024, height: 768))
        // The picture's bytes in a `Data`, as `DecodedFrame.makeImage` hands a bake frame over.
        let painted = try XCTUnwrap(CGContext(data: nil, width: 1024, height: 768, bitsPerComponent: 8, bytesPerRow: 4096,
                                              space: space, bitmapInfo: info))
        painted.draw(stroke, in: CGRect(x: 0, y: 0, width: 1024, height: 768))
        let bytes = Data(bytes: try XCTUnwrap(painted.data), count: 4096 * 768)
        let picture = try XCTUnwrap(CGImage(width: 1024, height: 768, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4096,
                                            space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
                                            provider: try XCTUnwrap(CGDataProvider(data: bytes as CFData)),
                                            decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let (width, height) = (700, 520)
        func surface() throws -> CGContext {
            let cg = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: space, bitmapInfo: info))
            cg.translateBy(x: 0, y: CGFloat(height))
            cg.scaleBy(x: 1, y: -1)
            cg.setFillColor(CGColor(gray: 0.5, alpha: 1))
            cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return cg
        }
        for (shrink, angle) in [(1.37, 0.0), (2.9, 0.0), (2.2, 0.5)] as [(CGFloat, CGFloat)] {
            let toSource = CGAffineTransform(translationX: 140.6, y: -20.2).rotated(by: angle).scaledBy(x: shrink, y: shrink)
            let level = try XCTUnwrap(CanvasFilter.level(sourcePixelsPerScreenPixel: shrink))
            let direct = try surface()
            XCTAssertTrue(CanvasFilter.draw(picture, into: direct, width: width, height: height, toSource: toSource,
                                            level: level, over: true),
                          "shrink \(shrink): a bake frame into a window surface is drawn straight, not through strips")
            let strips = try surface()
            UIGraphicsPushContext(strips)
            strips.interpolationQuality = .none
            CanvasFilter.resample(picture, width: width, height: height, toSource: toSource, level: level) { strip, rect in
                UIImage(cgImage: strip).draw(in: rect)
            }
            UIGraphicsPopContext()
            let a = UnsafeBufferPointer(start: try XCTUnwrap(direct.data).assumingMemoryBound(to: UInt8.self), count: width * height * 4)
            let b = UnsafeBufferPointer(start: try XCTUnwrap(strips.data).assumingMemoryBound(to: UInt8.self), count: width * height * 4)
            XCTAssertGreaterThan(zip(a, b).filter { $0.1 != 127 && $0.1 != 128 && $0.1 != 255 }.count, 100,
                                 "PREMISE: translucent ink over the grey at shrink \(shrink)")
            let worst = zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0
            XCTAssertLessThanOrEqual(worst, 1, "shrink \(shrink), turn \(angle): the direct draw is the strips' "
                                     + "picture over the backdrop (worst \(worst) of 255)")
        }
    }

    // MARK: - Ink as Core Animation shows it

    /// **`level` ink of `image` (top-left at canvas-grid pixel `origin`) as `CanvasInk` puts it on
    /// screen**: level 0 is the image sampled bilinearly; past it, each tile's image, apron included,
    /// sampled bilinearly and kept only where a destination pixel's centre falls in the tile's own
    /// square — the clip each tile's layer has. `toSource` maps destination pixels to canvas pixels.
    private static func shownAsInk(_ image: CGImage, at origin: (x: Int, y: Int), level: Int,
                                   width: Int, height: Int, toSource: CGAffineTransform) -> [UInt8] {
        guard level > 0 else {
            return assemble(width: width, height: height) { deliver in
                CanvasFilter.resample(image, width: width, height: height,
                                      toSource: toSource.concatenating(CGAffineTransform(translationX: -CGFloat(origin.x),
                                                                                         y: -CGFloat(origin.y))),
                                      level: 0, strip: deliver)
            }
        }
        let tiles = CanvasFilter.LevelTiles.built(level: level, of: image, at: origin)
        let side = CGFloat(1 << level)
        let toTexels = toSource.concatenating(CGAffineTransform(scaleX: 1 / side, y: 1 / side))
        var shown = [UInt8](repeating: 0, count: width * height * 4)
        for (key, tile) in tiles.tiles {
            let inner = CanvasFilter.LevelTiles.inner(of: key)
            let toTile = toTexels.concatenating(CGAffineTransform(translationX: -CGFloat(inner.x - 1), y: -CGFloat(inner.y - 1)))
            let sampled = assemble(width: width, height: height) { deliver in
                CanvasFilter.resample(tile.image, width: width, height: height, toSource: toTile, level: 0, strip: deliver)
            }
            for y in 0..<height {
                for x in 0..<width {
                    let centre = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5).applying(toTexels)
                    guard centre.x >= CGFloat(inner.x), centre.x < CGFloat(inner.x + inner.width),
                          centre.y >= CGFloat(inner.y), centre.y < CGFloat(inner.y + inner.height) else { continue }
                    let i = (y * width + x) * 4
                    shown[i..<(i + 4)] = sampled[i..<(i + 4)]
                }
            }
        }
        return shown
    }

    private static func bytes(of image: CGImage) -> [UInt8] {
        guard let data = image.dataProvider?.data as Data? else { return [] }
        return [UInt8](data)
    }

    // MARK: - Fixtures

    /// A transparent canvas with one curved, translucent, anti-aliased stroke on it — a layer's base.
    private static func strokeCanvas(width: Int, height: Int) -> CGImage? {
        guard let cg = context(width: width, height: height) else { return nil }
        let h = CGFloat(height)
        cg.move(to: CGPoint(x: 351.3, y: h - 311.7))
        cg.addCurve(to: CGPoint(x: 650.2, y: h - 330.9), control1: CGPoint(x: 450, y: h - 250),
                    control2: CGPoint(x: 550, y: h - 380))
        cg.strokePath()
        return cg.makeImage()
    }

    /// A long stroke of `count` straight segments across the canvas, each a touch-move's dabs.
    private static func strokeCanvas(width: Int, height: Int, segments count: Int) -> CGImage? {
        guard let cg = context(width: width, height: height) else { return nil }
        for i in 1...count {
            let (from, to) = segment(i, of: count, height: CGFloat(height))
            cg.move(to: from)
            cg.addLine(to: to)
        }
        cg.strokePath()
        return cg.makeImage()
    }

    /// Segment `i` (from 1) of the long stroke, in y-up context points.
    private static func segment(_ i: Int, of count: Int, height: CGFloat) -> (CGPoint, CGPoint) {
        func point(_ t: CGFloat) -> CGPoint {
            CGPoint(x: 101.7 + 2090 * t, y: height - (133.3 + 940 * t + 90 * sin(t * 9)))
        }
        return (point(CGFloat(i - 1) / CGFloat(count)), point(CGFloat(i) / CGFloat(count)))
    }

    /// The canvas pixels (top-left origin) segment `i` can change: its ends, outset past the line's
    /// width and round caps.
    private static func segmentBounds(_ i: Int, of count: Int, height: CGFloat) -> CGRect {
        let (from, to) = segment(i, of: count, height: height)
        return CGRect(x: min(from.x, to.x), y: height - max(from.y, to.y),
                      width: abs(to.x - from.x), height: abs(to.y - from.y)).insetBy(dx: -4, dy: -4)
    }

    /// A transparent sRGB canvas, y up, set to draw the stroke: translucent, 3 points, round caps.
    private static func context(width: Int, height: Int) -> CGContext? {
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.setStrokeColor(CGColor(srgbRed: 0.1, green: 0, blue: 0.4, alpha: 0.8))
        cg.setLineWidth(3)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        return cg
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
