import CoreGraphics
import UIKit

/// **A canvas-sized picture, read a rectangle at a time at a level of detail** — VIEWPORT_RENDER.md §2.2, step V2.
///
/// Every reader of a canvas-sized picture (the window draw, a strip's band, a mask's alpha, the fill's reference,
/// the eyedropper's pixel, a thumbnail) says which pixels it needs: `rect` of level `level`, where level 0 is
/// the picture's own pixels and level ℓ is level 0 box-halved ℓ times (`ceil(n / 2^ℓ)` a side — the pyramid of
/// `TilePyramid` and of `CanvasFilter`'s box levels, one rule). What answers is a `PictureRegion`: pixels that
/// cover *at least* that, at that level or a finer one, and where they sit.
///
/// Today the one answer is `ImagePictureSource`: the whole picture at level 0, so a reader runs exactly the
/// arithmetic it ran when it held the `CGImage` itself. A tiled source (V3's vector leaves, V5's raster cels)
/// answers the asked tiles assembled into one region instead — the readers do not change again, because each
/// already places what it is handed by the region's `rect` and `level`.
nonisolated protocol PictureSource {
    /// Level 0's size, in pixels.
    var width: Int { get }
    var height: Int { get }
    /// Runs `body` with pixels covering at least `rect` of `level` (clamped to that level), valid only inside
    /// `body`. Nil, with `body` not run, when nothing of `rect` is on the picture or the picture has moved on
    /// since it was handed out (`ImagePictureSource.whileCurrent`).
    func read<T>(_ rect: PixelRect, level: Int, _ body: (PictureRegion) -> T) -> T?
}

/// **What a read hands back**: an image and which pixels of which level it holds.
nonisolated struct PictureRegion {
    /// The pixels — valid only inside the read that handed them out.
    let image: CGImage
    /// The level `image` is at: never coarser than the level asked; a finer one leaves the rest of the
    /// reduction to the reader (`levelsLeft(toReach:)`).
    let level: Int
    /// Which pixels of `level` `image` holds — its size is the image's.
    let rect: PixelRect

    /// The halvings still to do to bring these pixels to `level`.
    func levelsLeft(toReach wanted: Int) -> Int { max(0, wanted - level) }

    /// **Whether this is the source's whole level 0** — the case in which a reader's arithmetic is the one it
    /// ran on the picture itself, so it takes that path unchanged (byte-identical by construction).
    func isWhole(of source: PictureSource) -> Bool {
        level == 0 && rect == PixelRect(x: 0, y: 0, width: source.width, height: source.height)
    }

    /// Maps level-0 pixel coordinates of the source into this image's pixels.
    var fromLevelZero: CGAffineTransform {
        let side = CGFloat(1 << level)
        return CGAffineTransform(scaleX: 1 / side, y: 1 / side)
            .concatenating(CGAffineTransform(translationX: -CGFloat(rect.x), y: -CGFloat(rect.y)))
    }

    /// Where this image falls in a space in which the source's level 0 spans `whole` (a canvas rect, a buffer).
    func placement(in whole: CGRect, of source: PictureSource) -> CGRect {
        let side = CGFloat(1 << level)
        let sx = whole.width / CGFloat(source.width), sy = whole.height / CGFloat(source.height)
        return CGRect(x: whole.minX + CGFloat(rect.x) * side * sx, y: whole.minY + CGFloat(rect.y) * side * sy,
                      width: CGFloat(rect.width) * side * sx, height: CGFloat(rect.height) * side * sy)
    }
}

extension PictureSource {

    /// Level `level`'s size: `ceil(n / 2^level)` a side.
    func size(of level: Int) -> (width: Int, height: Int) {
        ((width + (1 << level) - 1) >> level, (height + (1 << level) - 1) >> level)
    }

    /// The whole of level 0.
    var whole: PixelRect { PixelRect(x: 0, y: 0, width: width, height: height) }

    /// The whole of level `level`.
    func whole(at level: Int) -> PixelRect {
        let size = size(of: level)
        return PixelRect(x: 0, y: 0, width: size.width, height: size.height)
    }

    /// `rect`, a rectangle in a space where level 0 spans `space`, as the whole level-`level` pixels it touches —
    /// clamped to the level; nil when it misses.
    func pixelRect(of rect: CGRect, in space: CGSize, level: Int = 0) -> PixelRect? {
        guard space.width > 0, space.height > 0, rect.width.isFinite, rect.height.isFinite else { return nil }
        let level = size(of: level)
        let sx = CGFloat(level.width) / space.width, sy = CGFloat(level.height) / space.height
        let minX = max(0, Int((rect.minX * sx).rounded(.down))), minY = max(0, Int((rect.minY * sy).rounded(.down)))
        let maxX = min(level.width, Int((rect.maxX * sx).rounded(.up))), maxY = min(level.height, Int((rect.maxY * sy).rounded(.up)))
        guard maxX > minX, maxY > minY else { return nil }
        return PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// **`rect` of level 0 in the app's byte layout** — device RGB, premultiplied last, row 0 at the top:
    /// `CoreGraphicsCompositor.premultipliedBytes`'s conversion, drawn at the region's place. A working copy
    /// of `rect`'s size, counted by its caller's grant as that one is.
    func premultipliedBytes(_ rect: PixelRect) -> [UInt8]? {
        read(rect, level: 0) { region -> [UInt8]? in
            guard region.level == 0 else { return nil }
            return CoreGraphicsCompositor.premultipliedBytes(region.image, width: rect.width, height: rect.height,
                                                             at: region.offset(within: rect))
        } ?? nil
    }

    /// `rect` of level 0's alpha alone, a byte a pixel — `CoreGraphicsCompositor.premultipliedAlpha`, at the
    /// region's place.
    func premultipliedAlpha(_ rect: PixelRect) -> [UInt8]? {
        read(rect, level: 0) { region -> [UInt8]? in
            guard region.level == 0 else { return nil }
            return CoreGraphicsCompositor.premultipliedAlpha(region.image, width: rect.width, height: rect.height,
                                                             at: region.offset(within: rect))
        } ?? nil
    }
}

extension PixelRect {
    /// Whether every pixel of `other` is one of these.
    nonisolated func contains(_ other: PixelRect) -> Bool {
        other.x >= x && other.y >= y && other.x + other.width <= x + width && other.y + other.height <= y + height
    }

    /// The level-0 pixels under this rectangle of `level`, on a picture `width`×`height` at level 0 — nil when it
    /// misses the picture.
    nonisolated func atFullSize(from level: Int, width: Int, height: Int) -> PixelRect? {
        let side = 1 << level
        let x0 = max(0, x * side), y0 = max(0, y * side)
        let x1 = min(width, (x + self.width) * side), y1 = min(height, (y + self.height) * side)
        guard x1 > x0, y1 > y0 else { return nil }
        return PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

extension PictureRegion {
    /// This image's top-left inside `target`, in pixels (top-down) — `(0, 0)` when it starts where `target` does.
    func offset(within target: PixelRect) -> (x: Int, y: Int) { (rect.x - target.x, rect.y - target.y) }
}

/// **The one adapter today: a picture that is one `CGImage`** — a layer's `LayerPicture`, a baked frame, a
/// composite. Answers every read with the whole image at level 0, so nothing is copied, cut or reduced for it
/// (SCHEDULER.md rule 2: no canvas-sized work is added by asking).
nonisolated struct ImagePictureSource: PictureSource {
    let image: CGImage
    /// The repaired-in-place picture this was handed from, and the revision it showed — reads run under its
    /// fence and only while it still shows that revision.
    private let fence: (picture: LayerPicture, revision: Int)?

    var width: Int { image.width }
    var height: Int { image.height }

    /// The image as it is. A `LayerPicture`'s image is still read through its fence per draw, as any draw of it is.
    init(_ image: CGImage) {
        self.image = image
        fence = nil
    }

    /// **`image` only while it still shows what it showed now** — a `LayerPicture` wrapper is read with the
    /// fence held across the whole read and answers nil once the picture has been written since (`LayerPicture
    /// .isCurrent`); any other image is read as it is. Nil without a `CGImage`.
    init?(whileCurrent image: UIImage) {
        guard let cg = image.cgImage else { return nil }
        self.image = cg
        fence = LayerPicture.of(image)
    }

    /// What every read of this source is handed.
    var wholeRegion: PictureRegion { PictureRegion(image: image, level: 0, rect: whole) }

    func read<T>(_ rect: PixelRect, level: Int, _ body: (PictureRegion) -> T) -> T? {
        let extent = size(of: max(0, level))
        guard rect.width > 0, rect.height > 0, rect.x < extent.width, rect.y < extent.height,
              rect.x + rect.width > 0, rect.y + rect.height > 0 else { return nil }
        let region = wholeRegion
        guard let fence else { return body(region) }
        return fence.picture.read { $0 == fence.revision ? body(region) : nil }
    }
}
