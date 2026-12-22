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
        guard let shown = visibleRect(width: source.width, height: source.height, canvasSize: canvasSize, level: level ?? 0)
        else { return true }
        return source.read(shown, level: level ?? 0) { region -> Bool in
            if let clip {
                let clipLevel = CanvasFilter.level(sourcePixelsPerScreenPixel: canvasPointsPerPixel * CGFloat(clip.width) / canvasSize.width)
                guard let clipShown = visibleRect(width: clip.width, height: clip.height, canvasSize: canvasSize, level: clipLevel ?? 0) else {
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

    /// **Draws a baked frame with the part of it that is at hand at full size** (`BakedWindowPicture`). A part that holds
    /// all the window shows is drawn alone, exactly as the whole full-size frame would be. While a moved view has left
    /// some of it behind, `whole` — the frame at the size the ring holds — fills the window and the part lies over it.
    /// False when nothing was drawn.
    func draw(_ whole: PictureSource, sharpened part: BakedWindowPicture?, canvasSize: CGSize, backdrop: UIColor,
              in cg: CGContext) -> Bool {
        if let part, draw(part, canvasSize: canvasSize, backdrop: backdrop, in: cg) { return true }
        guard draw(whole, canvasSize: canvasSize, backdrop: backdrop, in: cg) else { return false }
        guard let part else { return true }
        // The softer pixels under the part go first, or see-through ink would be laid over its own copy — all but two
        // screen pixels at the rim, where the part's edge blends into them.
        let rim = 2 * canvasPointsPerPixel
        let under = part.region.placement(in: CGRect(origin: .zero, size: canvasSize), of: part).insetBy(dx: rim, dy: rim)
        guard !under.isNull, !under.isEmpty else { return true }
        let level = CanvasFilter.level(sourcePixelsPerScreenPixel: canvasPointsPerPixel * CGFloat(part.width) / canvasSize.width)
        draw(part.region, of: part, clip: nil, level: level, canvasSize: canvasSize, backdrop: backdrop, backdropIn: under,
             smoothWhenMagnified: false, in: cg)
        return true
    }

    // MARK: - Which pixels of the bake

    /// The full-size pixels of a `width`×`height` bake that this window is drawn from; nil when it shows none of it.
    func fullSizePart(width: Int, height: Int, canvasSize: CGSize) -> PixelRect? {
        guard placement.a * placement.d - placement.b * placement.c != 0, canvasSize.width > 0, canvasSize.height > 0
        else { return nil }
        let level = CanvasFilter.level(sourcePixelsPerScreenPixel: canvasPointsPerPixel * CGFloat(width) / canvasSize.width) ?? 0
        return visibleRect(width: width, height: height, canvasSize: canvasSize, level: level)?
            .atFullSize(from: level, width: width, height: height)
    }

    /// **Which size of the bake the window needs**: the half level while one of its pixels is at least one surface
    /// pixel (fit zoom on a big canvas), the full level once the half would be magnified. Going to the full level at
    /// 1.0 and back at 1.25 keeps a pinch that hovers at the boundary from changing its mind on every tick.
    func bakeLevel(from now: BakeLevel, fullWidth: Int, canvasWidth: CGFloat) -> BakeLevel {
        let halfWidth = BakeLevel.half.size(fullWidth: fullWidth, fullHeight: 1).width
        let halfPixelsPerSurfacePixel = canvasPointsPerPixel * CGFloat(halfWidth) / canvasWidth
        switch now {
        case .half: return halfPixelsPerSurfacePixel < 1 ? .full : .half
        case .full: return halfPixelsPerSurfacePixel >= 1.25 ? .half : .full
        }
    }

    /// A window's part of a level is up to four surfaces of pixels (VIEWPORT_RENDER.md §2.2): a whole frame no bigger
    /// is worth holding whole.
    static let surfacesAWholeFrameMayTake = 4

    /// **Which size of whole frames is read for a window that needs `needed`** — the ring's, and the picture the canvas
    /// holds. Full when the window needs it and the frames flip (a part is of one frame and is never played) or when a
    /// whole frame of `fullBytes` is no bigger than a part may be. Otherwise the half, and the window's part is read
    /// beside it (`BakedWindowReader`). **Never raised while the view is moving**: a pinch decodes no full frame.
    func wholeLevel(needing needed: BakeLevel, now: BakeLevel, fullBytes: Int, isPlaying: Bool, viewIsMoving: Bool) -> BakeLevel {
        guard needed == .full, isPlaying || fullBytes <= Self.surfacesAWholeFrameMayTake * surfaceBytes else { return .half }
        return viewIsMoving ? now : .full
    }

    /// **Whether a finished draw may replace what is on screen.** One that used a part must be of the view and of the
    /// document as they are now, and stopped. A whole one of the picture already up must be of the view as it is now;
    /// one of a new picture goes up wherever the view has got to, because the old picture is wrong everywhere.
    static func mayGoUp(usesAPart: Bool, viewIsCurrent: Bool, pictureIsUp: Bool, isPlaying: Bool,
                        documentIsCurrent: () -> Bool) -> Bool {
        if usesAPart { return viewIsCurrent && !isPlaying && documentIsCurrent() }
        return viewIsCurrent || !pictureIsUp
    }

    /// The pixels of `level` the window shows, of a picture `width`×`height` at level 0: the box round the window's
    /// four corners mapped into the picture, grown by a pixel for the resampler's reach — clamped; nil when the window
    /// shows none of it.
    private func visibleRect(width: Int, height: Int, canvasSize: CGSize, level: Int) -> PixelRect? {
        let toLevelZero = placement.concatenating(CGAffineTransform(scaleX: CGFloat(width) / canvasSize.width,
                                                                    y: CGFloat(height) / canvasSize.height))
        let box = window.applying(toLevelZero)
        let side = CGFloat(1 << level)
        let levelSize = (width: (width + (1 << level) - 1) >> level, height: (height + (1 << level) - 1) >> level)
        let minX = max(0, Int((box.minX / side).rounded(.down)) - 1), minY = max(0, Int((box.minY / side).rounded(.down)) - 1)
        let maxX = min(levelSize.width, Int((box.maxX / side).rounded(.up)) + 1)
        let maxY = min(levelSize.height, Int((box.maxY / side).rounded(.up)) + 1)
        guard box.minX.isFinite, box.maxX.isFinite, box.minY.isFinite, box.maxY.isFinite,
              maxX > minX, maxY > minY else { return nil }
        return PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// One read's draw: the arithmetic the picture itself was drawn with, placed by the region. `backdropIn`, in canvas
    /// points, is where the backdrop goes under it — the whole canvas when nil.
    private func draw(_ region: PictureRegion, of source: PictureSource,
                      clip: (region: PictureRegion, source: PictureSource, level: Int?)?, level: Int?,
                      canvasSize: CGSize, backdrop: UIColor?, backdropIn: CGRect? = nil, smoothWhenMagnified: Bool,
                      in cg: CGContext) {
        let canvas = CGRect(origin: .zero, size: canvasSize)
        let image = region.image
        // Where the region falls on the canvas, and how a surface pixel maps into its pixels.
        let drawn = region.isWhole(of: source) ? canvas : region.placement(in: canvas, of: source)
        let clipDrawn = clip.map { $0.region.isWhole(of: $0.source) ? canvas : $0.region.placement(in: canvas, of: $0.source) }
        if let backdrop {
            cg.saveGState()
            cg.concatenate(placement.inverted())
            backdrop.setFill()
            cg.fill(backdropIn ?? canvas)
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
