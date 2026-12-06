import UIKit

/// On-canvas marching-ants rendering for the current `Selection`, plus gesture capture for creating
/// a new one. Lives inside `CanvasView`'s transformed `container`, so its own coordinate space
/// matches canvas points exactly (same placement pattern as the object-layer work's
/// `ObjectTransformOverlayView`).
final class SelectionOverlayView: CanvasPlaneView {
    /// A loop the gesture itself closed: a rectangle, and a lasso fill's freehand stroke.
    var onFinishPath: ((CGPath) -> Void)?
    /// Freehand selection (`Gesture.openLasso`): a stroke lifted, and a tap — each with how close to
    /// the start node counts as on it, in canvas points. The model decides what they mean
    /// (`CanvasManager.liftLassoStroke`, `tapLasso`).
    var onLassoStroke: (([CGPoint], _ nodeReach: CGFloat) -> Void)?
    var onLassoTap: ((CGPoint, _ nodeReach: CGFloat) -> Void)?
    var onAutomaticTap: ((CGPoint) -> Void)?
    var onObjectTap: ((CGPoint) -> Void)?

    /// Whether two fingers have been down on the canvas since the first of them landed — a pair moves the
    /// view or taps undo (`CanvasTouchCore.hadPair`), and neither finger of it draws a loop or taps a corner.
    var isTwoFingers: (() -> Bool)?

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        isTwoFingers?() != true && super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// What a drag or a tap on this view does.
    enum Gesture {
        /// A freehand stroke closed on lift — the fill tool's lasso, which borrows this view's lasso
        /// whole (see `CanvasView.updateSelectionOverlay`).
        case closedLasso
        /// Freehand selection: strokes and taps build a lasso that closes on its start node
        /// (TODO (184)).
        case openLasso
        case rectangle
        case wand
        case tap

        init(_ mode: SelectionMode) {
            switch mode {
            case .lasso: self = .openLasso
            case .rectangle: self = .rectangle
            case .automatic: self = .wand
            case .tap: self = .tap
            }
        }
    }

    var gesture: Gesture = .openLasso {
        didSet {
            guard oldValue != gesture, oldValue == .openLasso else { return }
            // Leaving Freehand takes its half-drawn lasso and its node with it.
            lassoPoints = []
            openLasso = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            liveShadowLayer.path = nil
            liveLayer.path = nil
            nodeShadowLayer.isHidden = true
            nodeLayer.isHidden = true
            CATransaction.commit()
        }
    }

    /// What one canvas point measures on screen — pushed by `CanvasView.Coordinator.applyTransform`,
    /// like the other overlays whose chrome is a fixed size in screen points however far the artist has
    /// zoomed. The start node and its reach are that kind of chrome.
    var canvasScale: CGFloat = 1 {
        didSet {
            guard canvasScale != oldValue, canvasScale > 0 else { return }
            refreshLassoPreview()
        }
    }

    /// The start node's drawn radius and how near it a pen counts as on it, in screen points. The reach
    /// is the 44 pt minimum touch target's radius: a fingertip or a pencil's tip finds the node it
    /// is aiming at without hunting, and a loop drawn by hand closes when it comes back round to it.
    static let nodeScreenRadius: CGFloat = 9
    static let nodeScreenReach: CGFloat = 22

    /// How near the node counts as on it, in canvas points — what the model is handed with each stroke
    /// and tap.
    var nodeReach: CGFloat { Self.nodeScreenReach / max(canvasScale, 0.01) }

    /// Whether this view should currently intercept touches to create a selection — true only while
    /// the Select tool is active and nothing is floating (a pending move/duplicate takes priority).
    var isCapturingGestures: Bool = false {
        didSet { isUserInteractionEnabled = isCapturingGestures }
    }

    /// Mirrors `CanvasManager.pencilOnlyDrawing`, pushed down every `updateSelectionOverlay()` call
    /// the same way `reconcileLayers` mirrors it to `StrokeCanvasView.pencilOnlyDrawing`. Selection
    /// is a drawing-type edit under the "would this input have drawn" test in `CanvasView`'s gesture
    /// doc comment — it replaces what a later fill/paint sees as paintable — so a finger must be
    /// rejected here exactly as it is for a stroke, but `handlePan`/`handleTap` are stock recognizer
    /// actions that never see a `UITouch` to ask; see `TouchTypePanGestureRecognizer` below.
    var pencilOnlyDrawing: Bool = false

    /// A solid blue shadow directly under `antsLayer`'s white dashes: the blue shows through the gaps,
    /// giving a white & blue dotted line readable against both light and dark canvas content.
    private let antsShadowLayer = CAShapeLayer()
    private let antsLayer = CAShapeLayer()
    /// Solid blue shadow beneath the live lasso/rectangle preview — same white-on-blue technique
    /// so the in-progress outline is visible against the white canvas background.
    private let liveShadowLayer = CAShapeLayer()
    private let liveLayer = CAShapeLayer() // in-progress lasso/rectangle preview, while dragging
    /// Diagonal-stripe fill covering everything *outside* the current selection (even-odd: full view
    /// bounds minus the selection path), matching Procreate's "outside the selection is off-limits"
    /// treatment. Shown only while a selection exists and outside interaction is denied — see
    /// `updateSelection`.
    private let hatchLayer = CAShapeLayer()

    /// LASSO_FILL.md §7.2's collar tint: the reached set of a lasso fill that enclosed nothing, drawn
    /// registered to the artwork. Contents are a canvas-resolution image and this view's bounds *are*
    /// the canvas (`CanvasView` sets `container.bounds` to `canvasSize`), so it maps one to one.
    private let collarLayer = CALayer()
    /// §7.4's redraw of the loop, in the same white-on-blue dashes the artist watched themselves
    /// draw. Separate layers from `liveLayer`/`liveShadowLayer` rather than a reuse of them, because
    /// these fade out under an animation and the live pair must be instantly usable by the next
    /// gesture — a loop drawn during the fade would otherwise inherit an opacity on its way to zero.
    private let diagnosticLoopShadowLayer = CAShapeLayer()
    private let diagnosticLoopLayer = CAShapeLayer()
    /// The diagnostic currently on screen, so a repeated `updateSelectionOverlay` pass — there are
    /// many, and most change nothing — does not restart the fade from the top every time.
    private var shownDiagnosticID: UUID?
    /// Where the shown collar sits, in the view's points (canvas pixels) — the window its fill worked
    /// in, so a resize mid-fade can put the frame back where it belongs.
    private var shownCollarRect: CGRect = .zero

    /// The Freehand stroke under the pen, from where it landed.
    private var lassoPoints: [CGPoint] = []
    /// The open lasso as the model has it, drawn behind the stroke under the pen.
    private var openLasso: OpenLasso?
    /// Its start node: a white disc ringed in the ants' blue, filled blue while the pen is where a lift
    /// would close the lasso.
    private let nodeShadowLayer = CAShapeLayer()
    private let nodeLayer = CAShapeLayer()
    private var rectStart: CGPoint?
    private var currentSelectionPath: CGPath?
    private var hatchIsEnabled: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false

        hatchLayer.fillColor = Self.makeHatchPattern().cgColor
        hatchLayer.fillRule = .evenOdd
        hatchLayer.isHidden = true
        layer.addSublayer(hatchLayer)

        // Under the marching ants and under the live preview: the tint is a wash over the artwork,
        // and an outline drawn on top of it stays readable where one drawn under it would not.
        collarLayer.isHidden = true
        collarLayer.opacity = 0
        // Nearest-neighbour so a zoomed-in canvas shows the collar's actual pixel boundary. The
        // artist is being asked to find a gap in their line; a bilinear smear over the very pixels
        // they are hunting for would defeat the whole point of showing it.
        collarLayer.magnificationFilter = .nearest
        collarLayer.minificationFilter = .nearest
        layer.addSublayer(collarLayer)

        antsShadowLayer.fillColor = UIColor.clear.cgColor
        antsShadowLayer.strokeColor = UIColor.systemBlue.cgColor
        antsShadowLayer.lineWidth = 2.5
        antsShadowLayer.isHidden = true
        layer.addSublayer(antsShadowLayer)

        antsLayer.fillColor = UIColor.clear.cgColor
        antsLayer.strokeColor = UIColor.white.cgColor
        antsLayer.lineWidth = 1.5
        antsLayer.lineDashPattern = [6, 4]
        antsLayer.isHidden = true
        layer.addSublayer(antsLayer)

        liveShadowLayer.fillColor = UIColor.clear.cgColor
        liveShadowLayer.strokeColor = UIColor.systemBlue.cgColor
        liveShadowLayer.lineWidth = 2.5
        // No `isHidden` here, unlike `antsShadowLayer`/`antsLayer` above: those sit under an
        // optional *committed* selection and need a flag because a nil path there means "no
        // selection yet" and "selection just got cleared" alike. This pair's path is only ever nil
        // between gestures (handlePan's `.ended`/default cases null it), and a `CAShapeLayer` with
        // `path == nil` already draws nothing — so `path` alone is the single source of truth for
        // visibility. A previous version hid this layer unconditionally at init and never un-hid it,
        // which left only `liveLayer`'s 1.5pt white dash visible while dragging: invisible over white
        // paper and the wrong colour over line art. Do not reintroduce an `isHidden` toggle in
        // `handleLassoPan`/`handleRectanglePan` — that would be a second mechanism racing the path
        // assignment to control the same thing.
        layer.addSublayer(liveShadowLayer)

        liveLayer.fillColor = UIColor.white.withAlphaComponent(0.12).cgColor
        liveLayer.strokeColor = UIColor.white.cgColor
        liveLayer.lineWidth = 1.5
        liveLayer.lineDashPattern = [6, 4]
        layer.addSublayer(liveLayer)

        nodeShadowLayer.fillColor = UIColor.systemBlue.cgColor
        nodeShadowLayer.isHidden = true
        layer.addSublayer(nodeShadowLayer)
        nodeLayer.fillColor = UIColor.white.cgColor
        nodeLayer.isHidden = true
        layer.addSublayer(nodeLayer)

        // Styled exactly as the live preview, because it *is* the live preview brought back: §7.4
        // asks the artist to compare the fence they drew with the fence they thought they drew, and a
        // second visual vocabulary for the same curve would be a third thing to interpret. No dash
        // animation on these — a marching outline reads as "still working", which it is not.
        diagnosticLoopShadowLayer.fillColor = UIColor.clear.cgColor
        diagnosticLoopShadowLayer.strokeColor = UIColor.systemBlue.cgColor
        diagnosticLoopShadowLayer.lineWidth = 2.5
        diagnosticLoopShadowLayer.opacity = 0
        diagnosticLoopShadowLayer.isHidden = true
        layer.addSublayer(diagnosticLoopShadowLayer)

        diagnosticLoopLayer.fillColor = UIColor.clear.cgColor
        diagnosticLoopLayer.strokeColor = UIColor.white.cgColor
        diagnosticLoopLayer.lineWidth = 1.5
        diagnosticLoopLayer.lineDashPattern = [6, 4]
        diagnosticLoopLayer.opacity = 0
        diagnosticLoopLayer.isHidden = true
        layer.addSublayer(diagnosticLoopLayer)

        // A view hears of one touch at a time unless told otherwise, and the second of two fingers that
        // land here is the canvas's to hear of.
        isMultipleTouchEnabled = true
        let pan = TouchTypePanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)

        let tap = TouchTypeTapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)

        // Shared by `antsLayer` (the committed selection) and `liveLayer` (the in-progress preview),
        // so the outline marches identically whether the artist is still dragging or has lifted the
        // pen. `CABasicAnimation` conforms to `NSCopying` and `CALayer.add(_:forKey:)` copies what it
        // is given, so adding the one instance to two layers is safe — each layer owns its own copy
        // and they free-run independently (their phases can drift apart over a long drag, which is
        // invisible at 0.6s/cycle and not worth synchronising).
        //
        // Added here, at init, exactly once — NEVER from inside `handleLassoPan`/`handleRectanglePan`.
        // Those run on every `.changed` event of an active gesture, and `add(_:forKey:)` restarts the
        // animation from `fromValue` each time it's called for a given key; re-adding per-event resets
        // the phase every touch move, so under a fast stylus the dashes stutter or appear frozen
        // instead of marching. Set the path in the gesture handlers; leave the animation alone.
        let animation = CABasicAnimation(keyPath: "lineDashPhase")
        animation.fromValue = 0
        animation.toValue = 10
        animation.duration = 0.6
        animation.repeatCount = .infinity
        antsLayer.add(animation, forKey: "marchingAnts")
        liveLayer.add(animation, forKey: "marchingAnts")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        refreshHatchPath() // the "outside" rect tracks the view's own bounds, which can change on rotation/resize
        // Same reason, and the collar is the one layer here with a frame rather than a path: its
        // contents cover its fill's window of the canvas, so its frame has to stay that window.
        // Inside a `CATransaction` with actions off, or a resize mid-fade animates the frame as well
        // as the opacity.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        collarLayer.frame = shownCollarRect
        CATransaction.commit()
    }

    // MARK: - The empty lasso fill's diagnostic (LASSO_FILL.md §7.2, §7.4)

    /// Shows `diagnostic` — the tinted collar and the loop that produced it — held at full strength
    /// and then faded out over `LassoFillDiagnostic.duration`. Nil takes whatever is up straight back
    /// off; a diagnostic already on screen is left to finish its fade rather than restarted.
    ///
    /// **The view owns the timing**, exactly as `DrawingView` owns the notice banner's: how long a
    /// transient stays up is a presentation decision, and driving it from Core Animation rather than
    /// from a model timer means a fade cannot be left half-finished by a state change elsewhere.
    ///
    /// The fade holds first and then falls (`holdFraction`), rather than easing out from frame one:
    /// the artist's eye has to arrive at the canvas before the picture is worth anything, and a
    /// linear fade spends its most legible moment on a screen nobody is looking at yet.
    func showLassoDiagnostic(_ diagnostic: LassoFillDiagnostic?) {
        guard let diagnostic else {
            if shownDiagnosticID != nil { clearLassoDiagnostic() }
            return
        }
        guard diagnostic.id != shownDiagnosticID else { return }
        shownDiagnosticID = diagnostic.id

        let duration = LassoFillDiagnostic.duration
        let hold = NSNumber(value: LassoFillDiagnostic.holdFraction)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shownCollarRect = diagnostic.collar?.rect ?? .zero
        collarLayer.frame = shownCollarRect
        collarLayer.contents = diagnostic.collar?.image.cgImage
        collarLayer.isHidden = diagnostic.collar == nil
        diagnosticLoopShadowLayer.path = diagnostic.loop
        diagnosticLoopLayer.path = diagnostic.loop
        diagnosticLoopShadowLayer.isHidden = false
        diagnosticLoopLayer.isHidden = false
        // The model value is the *end* state, so when the animation finishes the presentation already
        // matches it — no `fillMode = .forwards` and no removal flicker to reason about.
        collarLayer.opacity = 0
        diagnosticLoopShadowLayer.opacity = 0
        diagnosticLoopLayer.opacity = 0
        CATransaction.commit()

        for target in [collarLayer, diagnosticLoopShadowLayer, diagnosticLoopLayer] {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, hold, 1]
            fade.duration = duration
            fade.timingFunctions = [CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeIn)]
            target.add(fade, forKey: "lassoDiagnosticFade")
        }

        // Releases the canvas-sized image once it is invisible. Guarded on the id so a *newer*
        // diagnostic raised inside the window is not torn down by the older one's deadline — the same
        // stale-timer trap `DrawingView`'s `.task(id:)` avoids for the banner.
        let id = diagnostic.id
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.shownDiagnosticID == id else { return }
            self.clearLassoDiagnostic()
        }
    }

    private func clearLassoDiagnostic() {
        shownDiagnosticID = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for target in [collarLayer, diagnosticLoopShadowLayer, diagnosticLoopLayer] {
            target.removeAnimation(forKey: "lassoDiagnosticFade")
            target.opacity = 0
            target.isHidden = true
        }
        collarLayer.contents = nil
        diagnosticLoopShadowLayer.path = nil
        diagnosticLoopLayer.path = nil
        CATransaction.commit()
    }

    /// - Parameter allowsOutsideInteraction: when false (the default "deny" state) and a selection
    ///   exists, the exterior hatch is shown to signal that painting/erasing/filling outside the
    ///   selection is blocked; when true, the hatch is hidden since nothing outside is actually
    ///   restricted.
    func updateSelection(_ selection: Selection?, allowsOutsideInteraction: Bool) {
        currentSelectionPath = selection?.path
        antsShadowLayer.isHidden = selection == nil
        antsLayer.isHidden = selection == nil
        refreshAntsPath()
        hatchIsEnabled = selection != nil && !allowsOutsideInteraction
        refreshHatchPath()
    }

    /// The live projective warp, or nil while the map is affine — see `refreshAntsPath`.
    private var liveWarp: Homography?

    /// The selection's outline as a Puppet bend carries it (`CanvasManager.puppetAnts`), or nil.
    private var bentOutline: CGPath?
    /// The affine arm of the live map (`setLiveSelectionTransform`) — the layers' transform while no bend shows.
    private var liveAffine: CGAffineTransform = .identity

    /// The path in the two ants layers: a Puppet bend's outline, else the selection's own or its image
    /// under `liveWarp`.
    ///
    /// **Only the projective case pays this.** An affine map rides the layers' own transform for
    /// free and this leaves the stored path alone, which is what the two-case
    /// `FloatingPiece.antsMap` is for.
    ///
    /// **A bend's outline is already where it is shown**, so the layers carry no transform under it: a raster
    /// piece moved by Freeform before Puppet keeps its lifted path under `antsMap`'s affine, and the bent
    /// outline under that affine again was drawn offset by the move.
    private func refreshAntsPath() {
        let bent = bentOutline.flatMap { currentSelectionPath == nil ? nil : $0 }
        let path = bent
            ?? liveWarp.flatMap { warp in currentSelectionPath.flatMap { warp.mapped($0) } }
            ?? currentSelectionPath
        antsShadowLayer.path = path
        antsLayer.path = path
        applyAntsTransform()
    }

    private func applyAntsTransform() {
        let transform = bentOutline != nil && currentSelectionPath != nil ? .identity : liveAffine
        antsLayer.setAffineTransform(transform)
        antsShadowLayer.setAffineTransform(transform)
    }

    /// **The ants bend with a Puppet piece** (PUPPET_WARP.md §5): `outline` is the selection's path as
    /// the bend carries it, in shown space, made off main on Puppet's lane; nil gives the ants back to the
    /// selection under the live map.
    func setBentOutline(_ outline: CGPath?) {
        guard outline !== bentOutline else { return }
        bentOutline = outline
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        refreshAntsPath()
        CATransaction.commit()
    }

    /// The ants as drawn — their path's box under the layers' transform, in this view's points — or nil
    /// while they are hidden. The canvas publishes it for the UI tests.
    var shownAntsBounds: CGRect? {
        guard !antsLayer.isHidden, let path = antsLayer.path else { return nil }
        return path.boundingBoxOfPath.applying(antsLayer.affineTransform())
    }

    /// **The ants travel with a floating piece** (LASSO_MOVE.md §5.6 and its prior art: Photoshop and
    /// Illustrator both move the outline with the content), and this is how they do it while the
    /// finger is still down.
    ///
    /// A drag writes nothing to the model — that is the whole design of the float — so writing a
    /// moved `selection.path` per touch-move would put a `@Published` change, and therefore a whole
    /// SwiftUI pass, on every delta of a gesture built specifically not to have one. Two `CALayer`
    /// transforms cost nothing and land on the same frame the piece does. At the gesture's end the
    /// model catches up with the real path and this goes back to the identity, so the value on screen
    /// and the value in the document are the same thing at every rest state.
    ///
    /// The exterior hatch is hidden rather than transformed: it is "the view's bounds minus the
    /// selection", so moving it would drag its own outer edge into the canvas and leave an unhatched
    /// margin. It comes back, correct, when the moved path is written.
    /// **A distorted raster piece takes the `.warped` arm**, where there is no layer transform to
    /// ride: the path itself is re-mapped (`Homography.mapped`) and the layers are left at the
    /// identity. That arm cannot be an affine, which is the whole reason `antsMap` has two cases —
    /// see it for what the ants used to do instead.
    func setLiveSelectionTransform(_ map: FloatingAntsMap) {
        var isIdentity = false
        var warp: Homography?
        var affine = CGAffineTransform.identity
        switch map {
        case .affine(let transform):
            affine = transform
            isIdentity = transform.isIdentity
        case .warped(let homography):
            warp = homography
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        liveAffine = affine
        if liveWarp != warp {
            liveWarp = warp
            refreshAntsPath()
        } else { applyAntsTransform() }
        hatchLayer.isHidden = !isIdentity || !hatchIsEnabled || hatchLayer.path == nil
        CATransaction.commit()
    }

    private func refreshHatchPath() {
        guard hatchIsEnabled, let selectionPath = currentSelectionPath, bounds.width > 0, bounds.height > 0 else {
            hatchLayer.isHidden = true
            return
        }
        let combined = CGMutablePath()
        combined.addRect(bounds)
        combined.addPath(selectionPath)
        hatchLayer.path = combined
        hatchLayer.isHidden = false
    }

    /// A small tile with one diagonal line, tiled via `UIColor(patternImage:)`: because each tile's
    /// line connects seamlessly with its neighbors' (a single line at slope -1 per tile repeats into a
    /// continuous 45° hatch), this produces the full diagonal-stripe fill without hand-tiling a wider
    /// image.
    private static func makeHatchPattern() -> UIColor {
        let tile: CGFloat = 14
        let format = PixelOps.transparentFormat(scale: UIScreen.main.scale)
        let image = UIGraphicsImageRenderer(size: CGSize(width: tile, height: tile), format: format).image { ctx in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: -2, y: tile + 2))
            path.addLine(to: CGPoint(x: tile + 2, y: -2))
            path.lineWidth = 1.5
            UIColor.black.withAlphaComponent(0.22).setStroke()
            path.stroke()
        }
        return UIColor(patternImage: image)
    }

    @objc private func handlePan(_ recognizer: TouchTypePanGestureRecognizer) {
        guard isCapturingGestures else { return }
        guard !pencilOnlyDrawing || recognizer.lastTouchType == .pencil else { return }
        switch gesture {
        case .closedLasso, .openLasso: handleLassoPan(recognizer)
        case .rectangle: handleRectanglePan(recognizer)
        case .wand, .tap: break // the wand and Tap select by a tap, not a drag
        }
    }

    private func handleLassoPan(_ recognizer: TouchTypePanGestureRecognizer) {
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            // **From where the pen landed, not from where the recognizer woke up** — a pan begins once
            // the touch has travelled its slop, and the node belongs where the artist put the pen down.
            lassoPoints = [recognizer.touchDownLocation(in: self) ?? location, location]
            refreshLassoPreview()
        case .changed:
            lassoPoints.append(location)
            refreshLassoPreview()
        case .ended:
            lassoPoints.append(location)
            let stroke = lassoPoints
            lassoPoints = []
            if gesture == .openLasso {
                // The model answers by closing the lasso or leaving it open, and the coordinator
                // pushes that answer back to `updateOpenLasso` before this turn of the run loop ends.
                onLassoStroke?(stroke, nodeReach)
                refreshLassoPreview()
            } else {
                refreshLassoPreview()
                guard stroke.count > 2 else { return }
                let path = CGMutablePath()
                path.addLines(between: stroke)
                path.closeSubpath()
                onFinishPath?(path)
            }
        default:
            lassoPoints = []
            refreshLassoPreview()
        }
    }

    // MARK: - The open lasso (TODO (184))

    /// Shows the lasso the model holds — its polyline from the start node to the open end, and the node
    /// — or takes it down. Ignored outside Freehand selection.
    func updateOpenLasso(_ lasso: OpenLasso?) {
        let shown = gesture == .openLasso ? lasso : nil
        guard shown != openLasso else { return }
        openLasso = shown
        refreshLassoPreview()
    }

    /// Redraws the lasso preview: the open lasso and the stroke under the pen as one polyline, filled
    /// as the region they would close to, and the start node — blue while the pen is where a lift
    /// would close the lasso.
    ///
    /// **Actions disabled**, same reason and same fix as `ShapeOverlayView.update` and
    /// `GuideOverlayView.redraw`: this runs on every touch-moved event of an active drag, and without
    /// it each `path` assignment picks up CALayer's default ~0.25 s animation, so the preview lags the
    /// stylus instead of tracking it.
    private func refreshLassoPreview() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard gesture == .openLasso || gesture == .closedLasso else { return }

        // The lasso as it would stand if the stroke under the pen were lifted now. The first stroke of
        // a lasso shows its node while it is drawn: the node is where the pen landed.
        let standing: OpenLasso?
        if lassoPoints.isEmpty {
            standing = openLasso
        } else if var lasso = openLasso {
            lasso.append(lassoPoints)
            standing = lasso
        } else {
            standing = OpenLasso(startingWith: lassoPoints)
        }
        let drawn = standing?.points ?? lassoPoints
        if drawn.count > 1 {
            let path = CGMutablePath()
            path.addLines(between: drawn)
            liveShadowLayer.path = path
            liveLayer.path = path
        } else {
            liveShadowLayer.path = nil
            liveLayer.path = nil
        }

        guard gesture == .openLasso, let standing else {
            nodeShadowLayer.isHidden = true
            nodeLayer.isHidden = true
            return
        }
        placeNode(at: standing.start,
                  closing: !lassoPoints.isEmpty && standing.closes(at: standing.end, within: nodeReach))
    }

    private func placeNode(at point: CGPoint, closing: Bool) {
        let scale = max(canvasScale, 0.01)
        let radius = Self.nodeScreenRadius / scale
        let ring = 2.5 / scale
        nodeShadowLayer.path = CGPath(ellipseIn: CGRect(x: point.x - radius - ring, y: point.y - radius - ring,
                                                        width: 2 * (radius + ring), height: 2 * (radius + ring)),
                                      transform: nil)
        nodeLayer.path = CGPath(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                  width: 2 * radius, height: 2 * radius), transform: nil)
        nodeLayer.fillColor = (closing ? UIColor.systemBlue : UIColor.white).cgColor
        nodeShadowLayer.isHidden = false
        nodeLayer.isHidden = false
    }

    private func handleRectanglePan(_ recognizer: UIPanGestureRecognizer) {
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            rectStart = location
        case .changed:
            guard let start = rectStart else { return }
            let path = CGPath(rect: rect(from: start, to: location), transform: nil)
            liveShadowLayer.path = path
            liveLayer.path = path
        case .ended:
            defer { rectStart = nil; liveShadowLayer.path = nil; liveLayer.path = nil }
            guard let start = rectStart else { return }
            let rect = rect(from: start, to: location)
            guard rect.width > 2, rect.height > 2 else { return }
            onFinishPath?(CGPath(rect: rect, transform: nil))
        default:
            rectStart = nil
            liveShadowLayer.path = nil
            liveLayer.path = nil
        }
    }

    private func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    @objc private func handleTap(_ recognizer: TouchTypeTapGestureRecognizer) {
        guard isCapturingGestures, !pencilOnlyDrawing || recognizer.lastTouchType == .pencil else { return }
        let point = recognizer.location(in: self)
        switch gesture {
        case .wand: onAutomaticTap?(point)
        case .tap: onObjectTap?(point)
        case .openLasso: onLassoTap?(point, nodeReach)
        case .closedLasso, .rectangle: break
        }
    }
}

// `TouchTypePanGestureRecognizer` and `TouchTypeTapGestureRecognizer` moved to
// `TouchTypeResolution.swift` (TODO 47): `FloatingPieceOverlayView` needed the tap recognizer too,
// and that file — not this one — is the app source already shared into `PaintSoftwareUITests`'s
// compilation for exactly this reason. See its doc comment.
