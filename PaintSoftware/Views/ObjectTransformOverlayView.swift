import UIKit

/// The Move tool's on-canvas box for the whole active vector layer: an outline you drag to move, a
/// grip at each corner to size it from the corner across, a green knob above the top edge to turn the box
/// and the drawing together about that centre, and a **yellow knob below the bottom edge that turns
/// the box alone** and leaves the drawing exactly where it is (LASSO_MOVE.md §5.19–21, stage 3b).
///
/// **The second knob cost this file nothing in hit testing**, which is the property that made it
/// cheap and is worth stating because it is easy to assume rather than check: `claimsTouch` and
/// `target(at:)` both delegate to `ObjectTransformFrame.target(at:reach:rotationOffset:)`,
/// which reads `handleLayout` — the one function that grew the entry. Both knobs take the same
/// `rotationOffset`, so not even the signature moved.
///
/// **This is `TextTransformOverlayView`'s pattern, ported.** It was the last overlay drawing its
/// chrome at a fixed 24×24 inside the transformed `container`, which `ADD_TEXT.md` §1 "Handles live
/// outside the warped layer" names as the bug to avoid rather than to copy — and on 2026-08-21 the
/// owner hit it on their iPad: *"the move nodes' size doesn't stay constant to the screen, and right
/// now they don't seem to respond to touch."* Those are one defect, not two. A 24-canvas-point grip
/// on a 2048×1024 canvas fitted to an iPad 9 draws at roughly 14 screen points, and its touch target
/// shrank with it — a target no fingertip can find. The sizes below are screen points divided by
/// `canvasScale`, so a grip is 14 pt at 0.3× zoom and at 8×, and its reach is 22 pt at both.
///
/// The disciplines are `TextTransformOverlayView`'s, each for its own reason:
///
///  * **Every dimension is `screenPoints / canvasScale`**, with `canvasScale` pushed down by
///    `CanvasView.Coordinator.applyTransform` on every transform change.
///  * **Nearest-within-reach hit testing**, not first-match: at 22 pt of reach and a 36 pt knob
///    offset, a box scaled down to a thumbnail has all five grips under one finger.
///  * **Raw `touchesBegan/Moved/Ended`**, not a `UIPanGestureRecognizer`, so a drag takes effect on
///    the first pixel rather than after the recognizer's ~10 pt of slop. The old handles carried
///    that slop, and on a scale grip it is visible as a jump.
///  * **The starting transform and the anchor are latched at touch-down** (`ObjectTransformDrag`),
///    so a mid-drag pinch-zoom cannot move the reference frame under the gesture.
///  * **The geometry is on `ObjectTransformFrame`**, not here, which is the only reason
///    `ObjectTransformLogicTests` can assert any of it.
///
/// **It claims only its own targets.** Everywhere else it is transparent to touch, so the canvas's
/// pan/pinch keep working while the box is up. That is safe rather than merely tidy: the active
/// layer's host is already non-interactive while a piece is floating
/// (`CanvasView.swift`'s `shouldInteract`, restated as `CanvasTouchInputs.activeHostIsInteractive`),
/// so nothing underneath can paint.
///
/// **The one thing that costs is the tap *away* from the box**, which settles it — a raster piece
/// gets that free from `FloatingPieceOverlayView`'s total claim, and a tap recognizer added here
/// would never fire off-target. So it lives on the container instead
/// (`CanvasView.Coordinator.handleMoveBoxCommit`) and is arbitrated against this view's own claim by
/// `CanvasTouchOwner`: a touch on a grip is `.objectTransformOverlay` and a touch away from it is
/// `.moveBoxCommit`. Owner's ruling, 2026-08-22 — before it, a touch away from a vector Move box did
/// nothing at all.
final class ObjectTransformOverlayView: CanvasPlaneView {

    // MARK: - Callbacks

    /// Touch-down on a grip or on the move band, with the canvas point the finger landed on. The
    /// consumer latches an `ObjectTransformDrag` from both and opens the undo bracket here — one step
    /// for the whole gesture, not one per delta. The point travels with the handle because this
    /// overlay's drags are measured from where the finger *started*, unlike `TextFrameDrag`'s, whose
    /// anchor is derivable from the quad alone.
    var onHandleDragBegan: ((ObjectTransformFrame.Handle, CGPoint) -> Void)?
    /// A drag in progress, in canvas space (this view's own coordinates are canvas coordinates).
    /// `snapsAngle` is true while a touch has joined a knob's drag: the turn lands on a round angle
    /// (`PrecisionDrag`, TODO (151)). A drag on any other handle never asks for it.
    var onHandleDragged: ((_ point: CGPoint, _ snapsAngle: Bool) -> Void)?
    var onHandleDragEnded: (() -> Void)?

    /// **A finger landed on this box** — KEYFRAMES.md §5.1 step 1, the same hook
    /// `FloatingPieceOverlayView.onBoxTouchDown` carries and for the same reason.
    ///
    /// A lassoed or whole-cel vector float writes a **cel** pose channel, which a take cannot record:
    /// its `.key` arm takes the bake back and its ink is out of the display list for the length of the
    /// float, so a take over it would have to drive that bake from the recorder. It is not built. The
    /// hook is wired anyway, and that is the whole point — this box looks exactly as recordable as the
    /// transformation layer's, so an armed artist landing on it has to be **told**, not ignored. The
    /// refusal and the arm surviving it are both `CanvasManager.beginMoveBoxTake`'s answer.
    var onBoxTouchDown: (() -> Void)?

    /// The drag `onBoxTouchDown` began is over — `FloatingPieceOverlayView.onBoxTouchUp`'s twin, and
    /// the end of the live transform edit (TODO (125)). After `onHandleDragEnded`, so the nudge it
    /// writes is what the baker bakes.
    var onBoxTouchUp: (() -> Void)?

    /// **The drag gave way to a canvas gesture** — a second finger came down together with its own
    /// (`HandleDrag.isCanvasGesture`, LASSO_MOVE.md §5.34). In place of `onHandleDragEnded` and
    /// `onBoxTouchUp`: the consumer drops what the drag moved, so the box is where the drag found it and
    /// no step is made, and ends the live edit.
    var onBoxGaveWay: (() -> Void)?

    /// What a touch that joins a drag does to it, and the pill that reads a held knob out — pushed down
    /// by `CanvasView` (`PrecisionDrag`, TODO (146), (151)).
    var assist = HandleDragAssist()

    // MARK: - Chrome, in screen points

    private static let handleScreenSize: CGFloat = 14
    private static let rotationHandleScreenSize: CGFloat = 14
    private static let rotationHandleScreenOffset: CGFloat = 36
    /// Radius of the touch target — half of the 44 pt HIG minimum. The drawn dot and the target are
    /// deliberately different sizes, for `ShapeOverlayView`'s stated reason: a 44 pt dot would cover
    /// the very corner it marks, and a 14 pt target is unhittable with a fingertip.
    private static let handleScreenReach: CGFloat = 22
    private static let handleScreenBorderWidth: CGFloat = 2
    private static let outlineScreenWidth: CGFloat = 1.5

    /// Screen points per canvas point, pushed down by `CanvasView.Coordinator` on every transform
    /// change. Everything above is divided by this to land at its screen size.
    var canvasScale: CGFloat = 1 {
        didSet {
            guard canvasScale != oldValue, canvasScale > 0 else { return }
            applyScaleDependentGeometry()
        }
    }

    private var safeScale: CGFloat { max(canvasScale, 0.01) }
    private var handleSize: CGFloat { Self.handleScreenSize / safeScale }
    private var rotationHandleSize: CGFloat { Self.rotationHandleScreenSize / safeScale }
    /// How far a knob stands off its edge, in canvas points — the green one above the top, the
    /// yellow one below the bottom. Handed to `ObjectTransformFrame.handleLayout` so the geometry
    /// owns the direction and the view owns the constant. **One constant for both**, so the box
    /// reads as symmetric and the layout signature stayed what it was.
    var rotationOffset: CGFloat { Self.rotationHandleScreenOffset / safeScale }
    var handleReach: CGFloat { Self.handleScreenReach / safeScale }
    private var handleBorderWidth: CGFloat { Self.handleScreenBorderWidth / safeScale }
    private var outlineWidth: CGFloat { Self.outlineScreenWidth / safeScale }

    // MARK: - State

    private(set) var isActive = false
    private(set) var frameModel: ObjectTransformFrame?
    private let outlineLayer = CAShapeLayer()
    private let handleHost = CALayer()
    private var handles: [(handle: ObjectTransformFrame.Handle, layer: CALayer)] = []
    /// The drag in flight: which target the finger is on, the one touch that owns it — a second touch
    /// on this view (a finger resting inside a big box) neither starts another drag nor moves this
    /// one — and the point it is read through. Latched here only so `touchesMoved` knows where to send
    /// the point; the starting transform and the anchor are latched in the model, on
    /// `ObjectTransformDrag`.
    private var drag: HandleDrag<ObjectTransformFrame.Handle>?
    /// Whether a drag is in flight. The canvas's own pan, pinch and rotate stand down while it is
    /// (`CanvasView.Coordinator.gestureRecognizerShouldBegin`), as does the tap away that commits.
    var isDragging: Bool { drag?.isLive ?? false }
    /// Whether a corner grip currently means Distort — the Move bar's mode, pushed down so the four
    /// corners can say on the canvas what the picker says in the bar. Chrome only: nothing here reads
    /// it but the dot's colour, and the geometry is `ObjectTransformFrame`'s throughout.
    private(set) var distorting = false

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isHidden = true
        isUserInteractionEnabled = false
        // A view hears of one touch at a time unless told otherwise, and UIKit drops a second that lands
        // on it — from the canvas's own recognizers too. Two fingers put down together on the box are the
        // canvas's to hear of (LASSO_MOVE.md §5.34); the drag still follows only its own touch.
        isMultipleTouchEnabled = true
        outlineLayer.fillColor = nil
        outlineLayer.strokeColor = UIColor.systemBlue.cgColor
        layer.addSublayer(outlineLayer)
        layer.addSublayer(handleHost)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Pins both hosted layers to the view's own bounds, so the canvas coordinates the geometry
    /// works in are the coordinates the layers draw in. `TextOverlayView.layoutSubviews` does the
    /// same for its outline, and the actions are disabled for the reason every layer write here is:
    /// an implicit animation on a device rotation would slide the chrome across the canvas.
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outlineLayer.frame = bounds
        handleHost.frame = bounds
        CATransaction.commit()
    }

    // MARK: - Driving it

    /// The whole of the view's public surface, called from
    /// `CanvasView.Coordinator.updateTransformOverlay` on every SwiftUI pass — so, like
    /// `TextTransformOverlayView.update`, it has to be cheap when nothing changed.
    func update(isActive: Bool, frame: ObjectTransformFrame, canvasScale: CGFloat,
                distorting: Bool) {
        self.canvasScale = canvasScale
        guard isActive, !frame.isEmpty else {
            deactivate()
            return
        }
        if !self.isActive {
            self.isActive = true
            isHidden = false
            isUserInteractionEnabled = true
        }
        let sameShape = frameModel == frame && self.distorting == distorting
        frameModel = frame
        self.distorting = distorting
        showReadoutIfTurning()
        // Rebuild only when the box moved; otherwise leave the layers alone. Tearing sublayers down
        // and re-adding them on every pass is what made the shape overlay's handles blink.
        if sameShape, !handles.isEmpty { return }
        rebuild()
    }

    func deactivate() {
        guard isActive else { return }
        // **A drag the box stands down under ends here, as every drag ends** — `onBoxTouchUp`
        // included, which is what ends the live transform edit and with it the baker's hold. Dropped
        // without it, a box that vanished mid-drag left `FrameBaker.isSuspended` held until some later
        // box gesture happened to end.
        endDrag(.abandoned)
        isActive = false
        isHidden = true
        isUserInteractionEnabled = false
        frameModel = nil
        distorting = false
        clearHandles()
        outlineLayer.path = nil
    }

    // MARK: - Handles

    private func clearHandles() {
        handles.forEach { $0.layer.removeFromSuperlayer() }
        handles.removeAll()
    }

    /// Re-applies everything sized in screen points after `canvasScale` moves.
    ///
    /// A full rebuild rather than a reposition, for the reason `ShapeOverlayView` records: a
    /// reposition re-reads each layer's *existing* `bounds.size` instead of the constant, so a scale
    /// change taken through it would re-centre the handles at their old size and the zoom-invariance
    /// would appear to work only on the passes that happened to rebuild anyway.
    ///
    /// A pinch can land mid-drag, so the drag's identity is carried across: it is the same drag, and
    /// only the chrome around it changed size. The starting transform is untouched by any of this —
    /// it is latched in `ObjectTransformDrag` — which is exactly ADD_TEXT.md §1's "a mid-drag
    /// pinch-zoom cannot move the reference frame under the gesture".
    private func applyScaleDependentGeometry() {
        guard isActive, frameModel != nil else { return }
        rebuild()
    }

    private func rebuild() {
        guard let frameModel else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let corners = frameModel.corners
        let path = CGMutablePath()
        path.addLines(between: corners)
        path.closeSubpath()
        // A tether from an edge to its knob, so a knob reads as belonging to this box rather than as
        // a stray dot floating beside it. Drawn only when there *is* that knob: no box withholds
        // either grip today (both the whole-cel arm and the lasso float offer all seven), but
        // `ObjectTransformFrame.allowedHandles` is the filter every future handle set comes through,
        // and a tether to nothing is a line sticking out of the artwork for no reason.
        if frameModel.allowedHandles.contains(.rotation) {
            let topCentre = CGPoint(x: (corners[0].x + corners[1].x) / 2, y: (corners[0].y + corners[1].y) / 2)
            path.move(to: topCentre)
            path.addLine(to: frameModel.rotationHandlePosition(offset: rotationOffset))
        }
        // **The box knob's tether hangs off the *bottom* edge**, and the outline is one path, so it
        // is drawn here in the outline's own blue rather than in the knob's yellow. The dot carries
        // the colour; the tether carries the attachment. Placement, not decoration, is what
        // distinguishes the two knobs under a finger — see `ObjectTransformFrame.Handle`.
        if frameModel.allowedHandles.contains(.boxRotation) {
            let bottomCentre = CGPoint(x: (corners[2].x + corners[3].x) / 2,
                                       y: (corners[2].y + corners[3].y) / 2)
            path.move(to: bottomCentre)
            path.addLine(to: frameModel.boxRotationHandlePosition(offset: rotationOffset))
        }
        outlineLayer.path = path
        outlineLayer.lineWidth = outlineWidth

        clearHandles()
        for entry in frameModel.handleLayout(rotationOffset: rotationOffset) {
            // **Yellow for the box-only knob, and the two colours already taken are why.** Green is
            // the knob that turns the ink, and `systemOrange` already means "distort corner" on a
            // text box (`TextTransformOverlayView.rebuildHandles`), so a third meaning for it would
            // be one colour saying two things across two overlays.
            //
            // **Orange for a corner that distorts**, which is the third meaning that paragraph said
            // orange already had and is now the *same* meaning reaching a second overlay:
            // `TextTransformOverlayView.rebuildHandles` paints a text box's distort corners orange,
            // and this is the same gesture on a different box. A corner that scales stays white, so
            // the picker's setting is legible on the canvas rather than only in the bar.
            let colour: UIColor
            switch entry.handle {
            case .rotation:    colour = .systemGreen
            case .boxRotation: colour = .systemYellow
            default:           colour = distorting ? .systemOrange : .white
            }
            let isKnob = entry.handle.turns
            let size = isKnob ? rotationHandleSize : handleSize
            let dot = CALayer()
            dot.backgroundColor = colour.cgColor
            dot.borderColor = isKnob ? UIColor.white.cgColor : UIColor.systemBlue.cgColor
            dot.borderWidth = handleBorderWidth
            dot.cornerRadius = size / 2
            dot.frame = CGRect(x: entry.position.x - size / 2, y: entry.position.y - size / 2,
                               width: size, height: size)
            handleHost.addSublayer(dot)
            handles.append((entry.handle, dot))
        }
    }

    // MARK: - Hit testing

    /// Claims **only** its own targets — the five grips and the box's interior — wherever they are in
    /// the canvas plane, on the paper or past its edge (`CanvasPlaneView`). Everywhere else this view
    /// is transparent to touch, so the canvas's pan and pinch keep receiving everything they did
    /// before instead of being swallowed by a container-sized overlay. `bounds` is never consulted;
    /// `target(at:)` is the whole test.
    ///
    /// **The ownership half of `hitTest`, asked on its own.** `hitTest` answers two questions at
    /// once — *is this touch mine* and *which view of mine is hit* — and only the first is the
    /// arbitration this canvas gets wrong. Split out, it is what `CanvasView.Coordinator.canvasChrome(at:)`
    /// asks to build `CanvasTouchInputs.chrome`, so the five overlays' claims reach the one function
    /// that says who owns a touch instead of each being re-derived by whoever needs to know. The
    /// geometry stays here, untouched.
    func claimsTouch(at point: CGPoint) -> Bool {
        isActive && !isHidden && isUserInteractionEnabled && target(at: point) != nil
    }

    /// Whether a point in window coordinates is on the box — a grip or the band — for a finger that
    /// lands together with a drag's (LASSO_MOVE.md §5.34, `ModifierHold.dragTakes`).
    func isOnBox(windowPoint: CGPoint) -> Bool {
        claimsTouch(at: convert(windowPoint, from: nil))
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard claimsTouch(at: point) else { return nil }
        return self
    }

    /// The **nearest** grip within reach, else the move band, delegated to `ObjectTransformFrame` so
    /// the same answer is available headlessly.
    func target(at point: CGPoint) -> ObjectTransformFrame.Handle? {
        frameModel?.target(at: point, reach: handleReach, rotationOffset: rotationOffset)
    }

    // MARK: - Dragging

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        // A drag whose touch is gone without having said so (released by UIKit mid-sequence) is over:
        // settle it rather than leave the box deaf to the next touch.
        if let drag, !drag.isLive { endDrag() }
        guard drag == nil, let touch = touches.first else { return }
        let point = touch.location(in: self)
        guard let handle = target(at: point) else { return }
        let landed = HandleDrag(handle, touch: touch, at: point,
                                precision: handle.turns ? .snapsAngle : .slowsPoint, assist: assist)
        // A finger already down that came down with this one: the two are the canvas's, not a drag.
        guard !landed.isCanvasGesture else { return }
        drag = landed
        showReadoutIfTurning()
        // **Before the drag's own latch and its undo bracket**, which is §5.1's load-bearing ordering:
        // the take's bracket has to be the outer one or the undo step takes the inner surface's label.
        onBoxTouchDown?()
        onHandleDragBegan?(handle, point)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        guard var drag, let touch = drag.touch(in: touches) else { return }
        // The pen's point as the drag is to read it — slowed while another touch is down.
        let point = drag.advance(to: touch.location(in: self))
        self.drag = drag
        onHandleDragged?(point, drag.snapsAngle)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        guard drag?.ends(with: touches) == true else { return }
        endDrag()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        guard drag?.ends(with: touches) == true else { return }
        endDrag()
    }

    /// **The drag gives way if a finger on the glass came down together with its own** — asked by
    /// `CanvasView` as a pair of fingers begins to move the view (`mayNavigate`). The touch stays on this
    /// view and moves nothing more.
    func giveWayIfCanvasGesture() {
        guard drag?.isCanvasGesture == true else { return }
        endDrag(.gaveWay)
    }

    /// Whether a finger landing at `time` would come down together with the drag's own — so it is not a
    /// hold (`ModifierHold`) but the second finger of a canvas gesture.
    func landsTogether(at time: TimeInterval) -> Bool {
        drag?.landsTogether(at: time) ?? false
    }

    private enum DragEnd { case lifted, abandoned, gaveWay }

    /// **The one way a drag ends** — lifted, cancelled, `abandoned` by the box standing down under it, or
    /// given way to a canvas gesture — so `onBoxTouchDown` is answered by exactly one `onBoxTouchUp` or
    /// `onBoxGaveWay` whichever happened.
    private func endDrag(_ end: DragEnd = .lifted) {
        guard let ended = drag else { return }
        drag = nil
        end == .lifted ? ended.finish() : ended.abandon()
        guard end != .gaveWay else {
            onBoxGaveWay?()
            return
        }
        onHandleDragEnded?()
        onBoxTouchUp?()
    }

    /// While a knob is held, the angle the box is drawn at, beside that knob. Read off `frameModel`,
    /// which the consumer re-fits on every delta (`CanvasView.Coordinator.objectTransformDragged`), so
    /// the pill follows the box's own angle — snap included — and never the finger's.
    private func showReadoutIfTurning() {
        guard let drag, drag.turns, let frameModel else { return }
        let knob = drag.handle == .rotation
            ? frameModel.rotationHandlePosition(offset: rotationOffset)
            : frameModel.boxRotationHandlePosition(offset: rotationOffset)
        drag.showAngle(frameModel.drawnAngle, knob: knob, centre: frameModel.centre, in: self)
    }

    // MARK: - Test seam

    /// The chrome as it actually sits on screen, in canvas points: every handle's drawn frame and
    /// the outline's stroke width.
    ///
    /// `ObjectTransformLogicTests` multiplies these back up by `canvasScale` and asserts the *screen*
    /// figures, so the zoom-invariance claim is checked against the layers that ship rather than
    /// against the constants they were computed from. The defect this replaces would have passed a
    /// test written against the constants: `TransformHandleView` set a perfectly correct 24 and then
    /// drew it in the wrong space.
    var drawnChrome: (handles: [(handle: ObjectTransformFrame.Handle, frame: CGRect)], outlineWidth: CGFloat) {
        (handles.map { ($0.handle, $0.layer.frame) }, outlineLayer.lineWidth)
    }
}
