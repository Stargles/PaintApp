import ObjectiveC
import UIKit

/// **How ink at canvas resolution reaches Core Animation: by `CanvasFilter`'s rule, run by the render
/// server** — the stroke under the pen (`StrokeCanvasView.scratchView`), the strokes held until their
/// base lands (`UnlandedInk`) and a take's trail (`CanvasView.updateTimingInk`). Each is shown over a
/// picture `BakedFrameWindow.draw` made by the same rule, and is replaced by it when the base or the
/// bake lands, so the two must be the same pixels (`CanvasFilter`'s comment has the measurement).
///
/// The layer samples bilinearly (`.linear`), never trilinearly: Core Animation's mipmap blend is a
/// third resampler no picture path can reproduce, and was the 20-of-255 edge every stroke changed by
/// at its landing on the iPad 9. Shrunk past half, bilinear alone would read one texel in four and
/// thin ink would vanish at fit zoom — so the layer is handed the ink's box level instead
/// (`CanvasFilter.level(_:of:at:)`), cut on the canvas's grid, and its frame grows to the level's
/// aligned cells. (Main-actor by the app's default isolation; not marked, so the logic tests can
/// compile `UnlandedInk`, which uses it, in their nonisolated target.)
enum CanvasInk {

    /// The filters every ink layer carries: crisp magnified, bilinear shrunk.
    static func configure(_ layer: CALayer) {
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .linear
    }

    /// **Canvas points per screen pixel where `view`'s own points are on screen now**, through every
    /// transform above it; nil off screen.
    static func canvasPointsPerScreenPixel(in view: UIView) -> CGFloat? {
        guard let window = view.window else { return nil }
        let origin = view.convert(CGPoint.zero, from: window)
        let x = view.convert(CGPoint(x: 1, y: 0), from: window)
        let y = view.convert(CGPoint(x: 0, y: 1), from: window)
        let determinant = (x.x - origin.x) * (y.y - origin.y) - (x.y - origin.y) * (y.x - origin.x)
        let scale = window.traitCollection.displayScale
        guard determinant.isFinite, determinant != 0, scale > 0 else { return nil }
        return sqrt(abs(determinant)) / scale
    }

    /// The box level ink at one pixel a point is shown from in `view` now — 0 when it is not shrunk
    /// past half, the same answer `BakedFrameWindow.draw` reaches for the picture under it.
    static func level(in view: UIView) -> Int {
        canvasPointsPerScreenPixel(in: view).flatMap { CanvasFilter.level(sourcePixelsPerScreenPixel: $0) } ?? 0
    }

    /// **Shows `image` — ink covering `rect`, in the points of `view`'s superview — at box level
    /// `level`**: the image itself in `rect` at level 0, its level cut on the canvas's grid in the
    /// level's aligned cells otherwise. The level is made once for each image and level the view is
    /// handed (a stroke's every touch-move hands it a new image; a pan hands it the same one).
    static func show(_ image: UIImage?, in rect: CGRect, level: Int, on view: UIImageView) {
        guard let image, !rect.isNull, rect.width > 0, rect.height > 0 else {
            view.image = nil
            setShown(nil, on: view)
            return
        }
        if let current = shownState(of: view), current.source === image, current.level == level,
           current.rect == rect, view.image === current.displayed {
            return
        }
        var displayed = image
        var frame = rect
        if level > 0, let cgImage = image.cgImage, image.size.width > 0 {
            // The image's own pixels a point; the grid is the canvas's at that density.
            let density = CGFloat(cgImage.width) / rect.width
            let origin = (x: Int((rect.minX * density).rounded()), y: Int((rect.minY * density).rounded()))
            if let made = CanvasFilter.level(level, of: cgImage, at: origin) {
                let cell = CGFloat(1 << level) / density
                displayed = UIImage(cgImage: made.image)
                frame = CGRect(x: CGFloat(made.levelX) * cell, y: CGFloat(made.levelY) * cell,
                               width: CGFloat(made.image.width) * cell, height: CGFloat(made.image.height) * cell)
            }
        }
        if view.frame != frame { view.frame = frame }
        view.image = displayed
        setShown(Shown(source: image, level: level, rect: rect, displayed: displayed), on: view)
    }

    /// What a view was last handed and shows, so a repeat of the same image at the same level makes
    /// nothing. Kept on the view itself, so it goes with it.
    private final class Shown {
        weak var source: UIImage?
        let level: Int
        let rect: CGRect
        weak var displayed: UIImage?

        init(source: UIImage, level: Int, rect: CGRect, displayed: UIImage) {
            self.source = source
            self.level = level
            self.rect = rect
            self.displayed = displayed
        }
    }
    private static var shownKey: UInt8 = 0

    private static func shownState(of view: UIView) -> Shown? {
        withUnsafePointer(to: &shownKey) { objc_getAssociatedObject(view, $0) as? Shown }
    }

    private static func setShown(_ state: Shown?, on view: UIView) {
        withUnsafePointer(to: &shownKey) { objc_setAssociatedObject(view, $0, state, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}
