import UIKit

/// **A whole-canvas picture on screen, handed to the render server as the window and never as the
/// canvas** — every layer host's ink (`StrokeCanvasView`'s base), the onion skin, the live pair's
/// halves and a transform edit's bands (`CanvasView`'s `makeHalfView`, `LiveBandView`).
///
/// A layer's picture is the size of the canvas: 95 MiB at the owner's 5000². Shown as a bitmap on a
/// `UIImageView`, every picture is a fresh copy for `backboardd`, and on a five-layer scene that was
/// one per layer on entering the document, five more on every frame step that settled and one more
/// on every edit — 6.8 GiB handed over a five-minute routine on the iPad 9 simulator (`LayerContentsCensus`,
/// 2026-11-19), and the iPad's server was killed at its 1,850 MiB limit opening that scene
/// (2026-11-18 23:33), as it was killed by the bake's own canvas-sized pictures during playback
/// before `BakedFrameWindow`.
///
/// So the picture stays in the app's memory, and what the server sees is a pair of surfaces the size
/// of the window (`WindowSurfaceView`), into which the visible part of the picture is drawn off the
/// main thread at the screen's own resolution. The server maps each surface once; a new picture, a
/// pan or a zoom is a redraw into a surface it already has. **This view is canvas-sized and carries no
/// contents of its own**, so the pose transform and the base hole mask a caller puts on its layer keep
/// meaning what they meant on the image view it replaces.
///
/// A new picture reaches the screen one draw after it is shown — `landed` runs in the main-thread
/// turn it does, which is where a caller retires whatever was drawn over the old picture meanwhile.
final class CanvasPictureView: UIView {

    /// The picture, in this view's own space (its bounds are the canvas); nil when nothing is shown.
    private(set) var image: UIImage?
    /// An alpha cut drawn with the picture, over the same canvas — the onion skin's.
    private(set) var clip: CGImage?
    /// True once `image` is the picture on screen — false while its first draw is in flight.
    private(set) var isShowingImage = true
    /// **Its picture can go up now**: on screen, or drawn and parked with the presenter, current —
    /// what a set waiting on this view (the live pair's halves, `CanvasView`'s `halvesAreReady`) asks.
    var hasItsPictureReady: Bool { isShowingImage || surface.parkedPictureIsCurrent }
    /// **The presenter a layer's pictures go up through** (`WindowSurfaceView.presenter`): while it
    /// holds, this view's new picture waits, drawn, for the rest of its set.
    var presenter: CanvasPresenter? {
        get { surface.presenter }
        set { surface.presenter = newValue }
    }
    /// Runs on the main thread each time a draw of this view reaches the screen.
    var onShown: (() -> Void)?
    /// The onion skin's ghost is magnified bilinear; a layer's ink stays crisp (`LayerHostView.init`).
    var smoothWhenMagnified = false

    private let surface = WindowSurfaceView(queue: CanvasPictureView.drawQueue)
    /// What each shown picture asked to run when it reaches the screen, in the order shown.
    private var landings: [() -> Void] = []

    /// Concurrent, so the layers' draws after a pan run side by side; each view keeps one in flight.
    private static let drawQueue = DispatchQueue(label: "com.paintapp.CanvasPictureView.draw",
                                                 qos: .userInitiated, attributes: .concurrent)

    private let coversEdges: Bool
    private var edgeCover: BakedFrameWindow.EdgeCover?
    private var strips: [(clip: CALayer, preview: CALayer)] = []

    init(coversEdges: Bool = false) {
        self.coversEdges = coversEdges
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        surface.layer.magnificationFilter = .linear
        addSubview(surface)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Shows `image` — the whole canvas, at any resolution with the canvas's aspect — cut by `clip`'s
    /// alpha, or takes the picture down. `landed` runs when it is on screen: at once for nil or for
    /// the picture already up.
    func show(_ image: UIImage?, clip: CGImage? = nil, landed: (() -> Void)? = nil) {
        if image === self.image, clip === self.clip {
            if let landed { isShowingImage ? landed() : landings.append(landed) }
            return
        }
        self.image = image
        self.clip = image == nil ? nil : clip
        guard image != nil else {
            surface.takeDown()
            showEdges(nil, in: nil)
            isShowingImage = true
            let waiting = landings
            landings = []
            waiting.forEach { $0() }
            landed?()
            return
        }
        isShowingImage = false
        if let landed { landings.append(landed) }
        redraw()
    }

    /// The canvas moved under the window (a pan, a zoom, a turn, a pose): draw what is now visible.
    func windowMoved() {
        guard image != nil else { return }
        redraw()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        windowMoved()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        windowMoved()
    }

    private func redraw() {
        surface.present { [weak self] in self?.mint() }
    }

    /// The draw of the picture and window as they are now, minted when the surface is free.
    private func mint() -> WindowSurfaceView.Frame? {
        // A layer picture is repaired in place (`LayerPicture`): a draw of it reads it under its fence
        // and only while it is still the revision this view was handed (`ImagePictureSource.whileCurrent`).
        // A draw that finds it moved on presents nothing — the last picture stays up, and the new revision's
        // own wrapper, already on its way to `show`, draws next. So the screen never shows a repair before its
        // landing retires the ink drawn over the old picture (rule 10).
        guard let picture = image, let source = ImagePictureSource(whileCurrent: picture),
              let geometry = currentWindow() else { return nil }
        let canvasSize = bounds.size
        let smooth = smoothWhenMagnified, clip = clip
        let owed = landings.count
        let needsEdges = coversEdges && clip == nil
        // The existing surface queue owns this value until its successful swap.
        // A cancelled draw cannot change the front window or its edge coverage.
        var edges = edgeCover
        return WindowSurfaceView.Frame(window: geometry.window, placement: geometry.placement, draw: { cg in
            guard geometry.draw(source, canvasSize: canvasSize, backdrop: nil, smoothWhenMagnified: smooth,
                                clip: clip.map(ImagePictureSource.init), in: cg) else { return nil }
            if needsEdges {
                edges = .make(for: picture, source: source, canvasSize: canvasSize, window: geometry, previous: edges)
            }
            return geometry.window
        }, canPresent: { [weak self] in self?.image === picture && self?.clip === clip }, finished: { [weak self] shown in
            guard shown, let self else { return }
            if self.coversEdges { self.showEdges(needsEdges ? edges : nil, in: geometry) }
            self.isShowingImage = true
            let due = Array(self.landings.prefix(owed))
            self.landings.removeFirst(min(owed, self.landings.count))
            due.forEach { $0() }
            self.onShown?()
        })
    }

    /// All strips use the same small bitmap. An antialiased mask leaves a pale
    /// hairline at fractional scales. Clip at the sharp layer's own boundaries
    /// so no sample can miss both pictures or blend translucent ink twice.
    private func showEdges(_ cover: BakedFrameWindow.EdgeCover?, in geometry: BakedFrameWindow?) {
        edgeCover = cover
        guard let cover, let geometry else {
            strips.forEach { $0.clip.removeFromSuperlayer() }
            strips.removeAll()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let rects = geometry.uncoveredStrips(canvasSize: bounds.size)
        while strips.count > rects.count { strips.removeLast().clip.removeFromSuperlayer() }
        while strips.count < rects.count {
            let clip = CALayer(), preview = CALayer()
            clip.anchorPoint = .zero
            preview.anchorPoint = .zero
            clip.masksToBounds = true
            clip.addSublayer(preview)
            layer.insertSublayer(clip, below: surface.layer)
            strips.append((clip, preview))
        }
        let size = CGSize(width: cover.bitmap.width, height: cover.bitmap.height)
        let toWindow = CGAffineTransform(scaleX: bounds.width / size.width, y: bounds.height / size.height)
            .concatenating(geometry.placement.inverted())
        for (strip, rect) in zip(strips, rects) {
            WindowSurfaceView.placeLayer(strip.clip, in: rect, by: geometry.placement)
            strip.preview.contents = cover.bitmap
            let toStrip = toWindow.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            WindowSurfaceView.placeLayer(strip.preview, in: CGRect(origin: .zero, size: size), by: toStrip)
        }
    }

    /// The window's pixels in this view's points, now — through every transform above it.
    ///
    /// **Under a projective transform (a band posed by a Distort) no affine is the window**: the
    /// map read off the window's origin drifts away from the far corners, and the part of the picture
    /// shown there would go undrawn. Then the surface covers where all four window corners fall in
    /// this view instead (`projectiveCover`), and Core Animation's own transform puts it on screen.
    private func currentWindow() -> BakedFrameWindow? {
        guard let window, bounds.width > 0, bounds.height > 0 else { return nil }
        let origin = convert(CGPoint.zero, from: window)
        let x = convert(CGPoint(x: 1, y: 0), from: window)
        let y = convert(CGPoint(x: 0, y: 1), from: window)
        var windowToView = CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y,
                                             c: y.x - origin.x, d: y.y - origin.y, tx: origin.x, ty: origin.y)
        let size = window.bounds.size
        let far = [CGPoint(x: size.width, y: 0), CGPoint(x: size.width, y: size.height), CGPoint(x: 0, y: size.height)]
        let corners = [origin] + far.map { convert($0, from: window) }
        if zip(far, corners.dropFirst()).contains(where: { corner, actual in
            let predicted = corner.applying(windowToView)
            return !(hypot(predicted.x - actual.x, predicted.y - actual.y) <= 0.5)
        }) {
            guard let cover = Self.projectiveCover(corners: corners, within: bounds) else { return nil }
            windowToView = CGAffineTransform(a: cover.width / size.width, b: 0, c: 0, d: cover.height / size.height,
                                             tx: cover.minX, ty: cover.minY)
        }
        return BakedFrameWindow(hostSize: size, screenScale: window.traitCollection.displayScale,
                                hostToCanvas: windowToView)
    }

    /// **The part of `bounds` a projective view of it can show through the window**: the box round the
    /// window's four corners as they fall in the view, in order round the window. A projective map
    /// takes the window's edges to straight lines, so while the four make a convex quadrilateral
    /// turning the way the window does, the window's whole preimage is inside it. Anything else —
    /// the horizon crossing the window, a corner at infinity — and the whole of `bounds` may show.
    nonisolated static func projectiveCover(corners: [CGPoint], within bounds: CGRect) -> CGRect? {
        guard corners.count == 4 else { return nil }
        let finite = corners.allSatisfy { $0.x.isFinite && $0.y.isFinite }
        let turns = (0..<4).map { index -> CGFloat in
            let a = corners[index], b = corners[(index + 1) % 4], c = corners[(index + 2) % 4]
            return (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
        }
        let cover: CGRect
        if finite, turns.allSatisfy({ $0 > 0 }) {
            let xs = corners.map(\.x), ys = corners.map(\.y)
            cover = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                .intersection(bounds)
        } else {
            cover = bounds
        }
        guard !cover.isNull, cover.width > 0, cover.height > 0 else { return nil }
        return cover
    }
}
