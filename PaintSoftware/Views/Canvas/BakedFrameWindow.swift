import UIKit

/// **Where a whole-canvas picture is drawn for the screen: the host's own pixels, wherever the canvas
/// sits under them** — so the picture Core Animation is handed is the size of the screen, never the
/// size of the canvas. The bake's (below) and, through `CanvasPictureView`, every layer's and the
/// onion skin's.
///
/// The bake is a whole frame at the canvas's size: 95 MiB at the owner's 5000². Handed to a layer as a
/// bitmap, every frame shown is a fresh picture of that size for the render server to copy and keep,
/// and during playback that is one per flip — the iPad 9's `backboardd` was killed at its 1,850 MiB
/// limit seconds into playing Test1 (2026-11-18), the third time a canvas-sized picture per frame has
/// killed playback there. Drawn instead into a `WindowSurfaceView` sized by this type, the render
/// server is handed two surfaces of the window's size once and nothing new per frame: at 1080×810
/// points on a 2× screen, 13.3 MiB each, whatever the canvas size, zoom or rotation.
///
/// Pure geometry plus the draw, so the bound and the mapping are pinned where the fast tier reaches.
struct BakedFrameWindow: Equatable {

    /// The surface's pixel rectangle: the host's size in device pixels, at the origin.
    let window: CGRect
    /// Maps a surface pixel to the container's points — canvas points, since every view the canvas
    /// draws in is pinned edge to edge in the container. What the surface's layer applies.
    let placement: CGAffineTransform

    /// - Parameters:
    ///   - hostSize: the canvas host's bounds, in points — what the artist can see of the canvas.
    ///   - screenScale: device pixels per point.
    ///   - hostToCanvas: maps a host point to a container (canvas) point — the inverse of the pan,
    ///     zoom and rotation the container is shown under.
    init?(hostSize: CGSize, screenScale: CGFloat, hostToCanvas: CGAffineTransform) {
        let width = (hostSize.width * screenScale).rounded(.up)
        let height = (hostSize.height * screenScale).rounded(.up)
        guard screenScale > 0, width > 0, height > 0, width.isFinite, height.isFinite else { return nil }
        window = CGRect(x: 0, y: 0, width: width, height: height)
        placement = CGAffineTransform(scaleX: 1 / screenScale, y: 1 / screenScale).concatenating(hostToCanvas)
    }

    /// The bytes one surface of this window holds, 4 a pixel.
    var surfaceBytes: Int { Int(window.width) * Int(window.height) * 4 }

    /// Canvas points per surface pixel: above 1 the draw shrinks the canvas, below 1 it magnifies.
    var canvasPointsPerPixel: CGFloat { sqrt(abs(placement.a * placement.d - placement.b * placement.c)) }

    /// Draws `source` — the whole canvas at whatever resolution it was made — into a UIKit context
    /// whose origin is the window's top-left (`WindowSurfaceView`'s draw), the canvas filled with
    /// `backdrop` first when there is one: the bake carries the paper but not what is behind it, and
    /// the surface is cleared between frames. A layer's picture has no backdrop.
    ///
    /// **It asks the picture for what the window shows** (`PictureSource`, VIEWPORT_RENDER §2.2): the part of
    /// the picture under the window, at the level `CanvasFilter` shrinks it to. A region that starts at the
    /// picture's corner at level 0 — every source today — is drawn exactly as the picture itself was.
    /// False when the picture would not be read (moved on since it was handed out): nothing is drawn.
    ///
    /// **Shrinking goes through `CanvasFilter`, the one resampler the ink over this picture is shown
    /// with too**, so a stroke reads the same before its render lands and after. Magnifying stays
    /// crisp, as the ink's nearest-neighbour filter keeps it, unless `smoothWhenMagnified` — the onion
    /// skin's soft ghost, which may be made well below canvas resolution (`OnionSkinBudget`). `clip`'s
    /// alpha, over the same canvas, cuts the picture (the onion skin's `OnionSkinClip`).
    @discardableResult
    func draw(_ source: PictureSource, canvasSize: CGSize, backdrop: UIColor?, smoothWhenMagnified: Bool = false,
              clip: PictureSource? = nil, in cg: CGContext) -> Bool {
        guard placement.a * placement.d - placement.b * placement.c != 0,
              canvasSize.width > 0, canvasSize.height > 0 else { return true }
        let level = CanvasFilter.level(sourcePixelsPerScreenPixel: canvasPointsPerPixel * CGFloat(source.width) / canvasSize.width)
        guard let shown = visibleRect(of: source, canvasSize: canvasSize, level: level ?? 0) else { return true }
        return source.read(shown, level: level ?? 0) { region -> Bool in
            if let clip {
                let clipLevel = CanvasFilter.level(sourcePixelsPerScreenPixel: canvasPointsPerPixel * CGFloat(clip.width) / canvasSize.width)
                guard let clipShown = visibleRect(of: clip, canvasSize: canvasSize, level: clipLevel ?? 0) else {
                    return true
                }
                return clip.read(clipShown, level: clipLevel ?? 0) { clipRegion in
                    draw(region, of: source, clip: (clipRegion, clip, clipLevel), level: level, canvasSize: canvasSize,
                         backdrop: backdrop, smoothWhenMagnified: smoothWhenMagnified, in: cg)
                    return true
                } ?? false
            }
            draw(region, of: source, clip: nil, level: level, canvasSize: canvasSize, backdrop: backdrop,
                 smoothWhenMagnified: smoothWhenMagnified, in: cg)
            return true
        } ?? false
    }

    /// The picture's pixels of `level` the window shows: the box round the window's four corners mapped into
    /// the picture, grown by a pixel for the resampler's reach — clamped; nil when the window shows none of it.
    func visibleRect(of source: PictureSource, canvasSize: CGSize, level: Int) -> PixelRect? {
        let toLevelZero = placement.concatenating(CGAffineTransform(scaleX: CGFloat(source.width) / canvasSize.width,
                                                                    y: CGFloat(source.height) / canvasSize.height))
        let box = window.applying(toLevelZero)
        let side = CGFloat(1 << level)
        let levelSize = source.size(of: level)
        let minX = max(0, Int((box.minX / side).rounded(.down)) - 1), minY = max(0, Int((box.minY / side).rounded(.down)) - 1)
        let maxX = min(levelSize.width, Int((box.maxX / side).rounded(.up)) + 1)
        let maxY = min(levelSize.height, Int((box.maxY / side).rounded(.up)) + 1)
        guard box.minX.isFinite, box.maxX.isFinite, box.minY.isFinite, box.maxY.isFinite,
              maxX > minX, maxY > minY else { return nil }
        return PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// One read's draw: the arithmetic the picture itself was drawn with, placed by the region.
    private func draw(_ region: PictureRegion, of source: PictureSource,
                      clip: (region: PictureRegion, source: PictureSource, level: Int?)?, level: Int?,
                      canvasSize: CGSize, backdrop: UIColor?, smoothWhenMagnified: Bool, in cg: CGContext) {
        let canvas = CGRect(origin: .zero, size: canvasSize)
        let image = region.image
        // Where the region falls on the canvas, and how a surface pixel maps into its pixels.
        let drawn = region.isWhole(of: source) ? canvas : region.placement(in: canvas, of: source)
        let clipDrawn = clip.map { $0.region.isWhole(of: $0.source) ? canvas : $0.region.placement(in: canvas, of: $0.source) }
        if let backdrop {
            cg.saveGState()
            cg.concatenate(placement.inverted())
            backdrop.setFill()
            cg.fill(canvas)
            cg.restoreGState()
        }
        guard let level else {
            cg.saveGState()
            cg.concatenate(placement.inverted())
            cg.interpolationQuality = smoothWhenMagnified ? .low : .none
            UIImage(cgImage: image, scale: 1, orientation: .up).draw(in: drawn)
            if let clip, let clipDrawn {
                UIImage(cgImage: clip.region.image, scale: 1, orientation: .up).draw(in: clipDrawn, blendMode: .destinationIn, alpha: 1)
            }
            cg.restoreGState()
            return
        }
        let width = Int(window.width), height = Int(window.height)
        let mapping = toSource(of: region, of: source, canvasSize: canvasSize)
        let reduce = region.levelsLeft(toReach: level)
        // Straight from the picture's bytes into the surface's, on every core — what a pan's redraw of
        // an unchanged picture costs. Through strips only when the two are not laid out alike, or
        // there is an alpha cut to apply after.
        if clip == nil, CanvasFilter.draw(image, into: cg, width: width, height: height, toSource: mapping,
                                          level: reduce, over: backdrop != nil) {
            return
        }
        // Held until the draw returns: the strips' working memory, when the budget had room for it.
        let grant = MemoryBudget.shared.admitFromFree(CanvasFilter.stripWorkingBytes)
        defer { grant?.release() }
        let sourcePixels = grant == nil ? CanvasFilter.refusedStripSourcePixels : CanvasFilter.stripSourcePixels
        cg.saveGState()
        cg.interpolationQuality = .none
        CanvasFilter.resample(image, width: width, height: height, toSource: mapping,
                              level: reduce, maxSourcePixels: sourcePixels) { strip, rect in
            UIImage(cgImage: strip, scale: 1, orientation: .up).draw(in: rect)
        }
        if let clip, let clipLevel = clip.level {
            CanvasFilter.resample(clip.region.image, width: width, height: height,
                                  toSource: toSource(of: clip.region, of: clip.source, canvasSize: canvasSize),
                                  level: clip.region.levelsLeft(toReach: clipLevel), maxSourcePixels: sourcePixels) { strip, rect in
                UIImage(cgImage: strip, scale: 1, orientation: .up).draw(in: rect, blendMode: .destinationIn, alpha: 1)
            }
        } else if let clip, let clipDrawn {
            cg.concatenate(placement.inverted())
            UIImage(cgImage: clip.region.image, scale: 1, orientation: .up).draw(in: clipDrawn, blendMode: .destinationIn, alpha: 1)
        }
        cg.restoreGState()
    }

    /// Maps a surface pixel to a read region's own pixels — to the picture's level 0 when the region is it.
    func toSource(of region: PictureRegion, of source: PictureSource, canvasSize: CGSize) -> CGAffineTransform {
        let toLevelZero = placement.concatenating(CGAffineTransform(scaleX: CGFloat(source.width) / canvasSize.width,
                                                                    y: CGFloat(source.height) / canvasSize.height))
        return region.isWhole(of: source) ? toLevelZero : toLevelZero.concatenating(region.fromLevelZero)
    }

}

extension BakedFrameWindow {
    /// `image` drawn into a context whose longest side is `side` pixels (never larger than the
    /// image), the aspect kept. Off the main thread.
    nonisolated static func reduced(_ image: CGImage, toLongestSide side: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        let scale = min(1, CGFloat(side) / CGFloat(longest))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        cg.interpolationQuality = .high
        cg.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return cg.makeImage()
    }

    /// A partial live window and its soft edges land together. Only the uncovered part
    /// of this image is shown, so a translucent layer is never blended with itself.
    struct EdgeCover {
        let bitmap: CGImage
        private let grant: MemoryBudget.Grant
        private weak var image: UIImage?
        private weak var layer: LayerPicture?
        private var revision: Int
        private var changed: CGRect = .null

        /// A stroke normally repairs a patch *inside* the sharp window. Reuse the
        /// rest of the picture until a new window would expose any of those repairs.
        /// A different picture or skipped revision cannot make that promise.
        static func make(for image: UIImage, source: ImagePictureSource, canvasSize: CGSize,
                         window: BakedFrameWindow, previous: Self?, budget: MemoryBudget = .shared) -> Self? {
            guard !window.covers(CGRect(origin: .zero, size: canvasSize)) else { return nil }
            let owner = LayerPicture.of(image)
            return source.read(source.whole, level: 0) { region -> Self? in
                if let previous, previous.image === image, window.covers(previous.changed) { return previous }
                if var held = previous, let owner, held.layer === owner.picture {
                    held.changed = held.changed.union(owner.picture.damage(since: held.revision))
                    if window.covers(held.changed) {
                        held.image = image
                        held.revision = owner.revision
                        return held
                    }
                }
                // At most one MiB per partial picture. Never displace a drawing for
                // a preview. The sharp window can still land when admission fails.
                let side = min(512, max(source.width, source.height))
                guard let grant = budget.admitFromFree(4 * side * side),
                      let bitmap = BakedFrameWindow.reduced(region.image, toLongestSide: side) else { return nil }
                return Self(bitmap: bitmap, grant: grant, image: image, layer: owner?.picture,
                            revision: owner?.revision ?? 0)
            } ?? nil
        }
    }

    /// Inverse-map the test box, not the window. A turned window's bounding box
    /// includes corners it cannot draw.
    func covers(_ rect: CGRect) -> Bool {
        rect.isNull || (!rect.isInfinite && window.contains(rect.applying(placement.inverted())))
    }

    /// At most four disjoint strips around the sharp rectangle, expressed in its
    /// own axes. Hard clips meet the window at the very same pixel, even on a turn.
    func uncoveredStrips(canvasSize: CGSize) -> [CGRect] {
        let box = CGRect(origin: .zero, size: canvasSize).applying(placement.inverted())
        let inside = box.intersection(window)
        if inside.isEmpty { return [box] }
        let (left, remainder) = box.divided(atDistance: inside.minX - box.minX, from: .minXEdge)
        let (right, middle) = remainder.divided(atDistance: box.maxX - inside.maxX, from: .maxXEdge)
        let (top, _) = middle.divided(atDistance: inside.minY - box.minY, from: .minYEdge)
        let (bottom, _) = middle.divided(atDistance: box.maxY - inside.maxY, from: .maxYEdge)
        return [left, right, top, bottom].filter { !$0.isEmpty }
    }
}
