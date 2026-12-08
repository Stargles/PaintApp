import UIKit

/// Renders the live `FloatingPiece` as a PowerPoint/Keynote-style transform box — a dashed outline
/// you drag anywhere on to move, corner + edge handles to resize, and one rotate handle above the
/// top edge — rather than multi-touch gestures. Lives in `CanvasView`'s `container` above
/// `SelectionOverlayView`, so its coordinate space matches canvas points exactly (same placement and
/// handle-drag technique as the object-layer work's `ObjectTransformOverlayView`).
final class FloatingPieceOverlayView: TransformOverlayView, UIGestureRecognizerDelegate {
    /// **One callback carrying both halves of the pose**, not two — see
    /// `CanvasManager.updateFloatingPose(transform:distortQuad:)`. The quad is nil from every arm
    /// that does not distort, which is how "this gesture left the corners alone" is said.
    var onPoseChange: ((FloatingTransform, Quad?) -> Void)?
    var onRequestCommit: (() -> Void)?

    /// **A finger landed on the box** — KEYFRAMES.md §5.1 step 1, the Move box's whole implementation
    /// of the recordable-surface contract.
    ///
    /// Fired from every grip (the outline, the four corners, the four edges, the rotate knob) at
    /// **touch-down**, not at the pan's `.began`, which is what `TouchDownPanGestureRecognizer` exists
    /// for. Whether that becomes a take is entirely the model's answer
    /// (`CanvasManager.beginMoveBoxTake`), including the refusal it says out loud for a box that poses
    /// nothing a curve can drive — this file is not compiled into `PaintSoftwareUITests`, so nothing
    /// here decides anything.
    ///
    /// **Before the gesture's own `.began` latch**, which is the ordering §5.1 calls load-bearing: a
    /// box's gesture opens no undo bracket of its own — it records its one step when it settles at
    /// `onBoxTouchUp` — so the take's bracket is the only one either way, but the take must start
    /// before the first `apply()` or its first sample is not the pose the artist started from.
    var onBoxTouchDown: (() -> Void)?

    /// **The finger that landed on the box has lifted, or its gesture was cancelled** — the end of
    /// the live transform edit `onBoxTouchDown` began (TODO (125)), which is what lets the baker
    /// bake the result, and where a box that poses or grades lands its drag
    /// (`CanvasManager.moveBoxLifted`). Fired once per claimed touch sequence, from the pan that
    /// claimed it.
    var onBoxTouchUp: (() -> Void)?

    /// **The drag gave way to a canvas gesture** — a second finger came down together with its own
    /// (`HandleDrag.isCanvasGesture`, LASSO_MOVE.md §5.34). In place of `onBoxTouchUp`, with this view
    /// already laid out where the drag found the piece: the consumer puts the box back there too, drops
    /// the gesture with no step and ends the live edit (`CanvasManager.moveBoxGaveWay`).
    var onBoxGaveWay: (() -> Void)?

    /// What a touch that joins a drag does to it, and the pill that says what angle the rotate knob
    /// has the piece at — pushed down by `CanvasView`. A touch that joins mid-drag slows the drag or
    /// snaps a turn to a round angle (`PrecisionDrag`, TODO (146), (151)), and a take over a
    /// transformation layer's box records the slowed or snapped poses because they are the ones
    /// `apply` reports.
    var assist = HandleDragAssist()

    /// Whether one of the box's pans owns a touch — **from touch-down, not from the pan's `.began`**,
    /// which is a slop's travel later. While it does, the box owns every other touch: a second finger
    /// on another grip starts no second drag, a finger away from the box commits nothing when it
    /// lifts, and the canvas's own navigation stands down
    /// (`CanvasView.Coordinator.mayNavigate`). Touch-down matters because the finger
    /// that makes a drag precise is often already there when the pen starts to move, and the canvas's
    /// two-finger pan would otherwise begin in the same breath as the pan that is meant to win.
    var isDragging: Bool { drag != nil }

    /// Whether two fingers have been down on the canvas since the first of them landed, so no lift of
    /// either is a tap outside (`CanvasTouchCore.hadPair`).
    var isTwoFingers: (() -> Bool)?

    /// Mirrors `CanvasManager.pencilOnlyDrawing`, pushed down every `updateFloatingOverlay()` call —
    /// the same pattern `SelectionOverlayView.pencilOnlyDrawing`'s doc comment describes. TODO (47):
    /// the tap-outside commit below used to run unconditionally, on the theory that settling a float
    /// writes nothing so pencil-only mode had no stake in it. The owner's report is the eyedropper's
    /// exemption read the other way — committing ends the piece's adjustable state, and a resting
    /// hand mid-Move must not decide that for the artist.
    var pencilOnlyDrawing: Bool = false

    private var piece: FloatingPiece?
    /// A raster Puppet bend drawn in the piece's place (`CanvasManager.puppetPicture`), or nil.
    private var bent: (image: CGImage, frame: CGRect)?

    /// **The piece as Puppet bends it** (PUPPET_WARP.md §3.5): the lane's picture over the shown rectangle it
    /// covers, in place of the lifted picture under its pose; nil gives the piece back. One layer's contents.
    func setBentPicture(_ picture: (image: CGImage, frame: CGRect)?) {
        bent = picture
        layoutFromPiece()
    }

    private let pieceImageView = UIImageView()
    /// Keep the grips and outline while the In Place display draws the bitmap at its layer.
    func setPictureComposited(_ composited: Bool) { pieceImageView.isHidden = composited }

    private let outlineView = UIView()
    private let outlineDashLayer = CAShapeLayer()
    private let corners: [TransformHandleView] = (0..<4).map { _ in TransformHandleView(kind: .scale, cornerRadius: 4) }
    private let edges: [TransformHandleView] = (0..<4).map { _ in TransformHandleView(kind: .scale, cornerRadius: 4) }
    private let rotateHandle = TransformHandleView(kind: .rotate)
    private let rotateLine = UIView()

    private var dragStartTransform: FloatingTransform = .identity
    private var dragStartTouch: CGPoint = .zero
    /// The pan that owns the touch in flight, and the point it is read through — see `isDragging`.
    private var drag: HandleDrag<UIPanGestureRecognizer>?
    /// The piece's pose when the drag took its touch — where it goes back to if the drag gives way.
    private var claimedPose: (transform: FloatingTransform, distortQuad: Quad?)?
    /// Where the finger came down — the origin the Move arm's translation is measured from.
    private var dragOrigin: CGPoint = .zero
    /// The Uniform/Freeform corner or edge drag in flight, latched at touch-down so the resize
    /// anchors on the opposite corner/edge instead of on the piece's centre. Nil for every other
    /// gesture, and nil for a corner drag in Distort — see `FloatingResizeDrag`.
    private var resizeDrag: FloatingResizeDrag?
    /// The Distort corner drag in flight, latched at touch-down. Nil for every other gesture, and
    /// nil for a corner drag in Uniform or Freeform — the mode is read once, at `.began`, so
    /// switching the picker under a finger already down cannot change what that finger means
    /// (`ObjectTransformDrag.isFreeform`'s own rule).
    private var distortDrag: FloatingDistortDrag?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isHidden = true

        pieceImageView.isUserInteractionEnabled = false
        // The piece is the artist's own ink, lifted at canvas resolution, so it is minified onto the
        // screen like every other artwork view and loses thin lines the same way without a mipmap
        // chain — `LayerHostView.init` carries the measurement. Ink that vanishes while it is being
        // dragged and comes back on commit is the sharpest form of that defect.
        //
        // Only the minification half. This view carries the artist's own resize drag as a
        // `CGAffineTransform` on top of the container's zoom, so what it is magnified by is a
        // deliberate scale of the content rather than the zoom the layer hosts' `.nearest` contract
        // is written about — a question this line does not answer and does not need to.
        pieceImageView.layer.minificationFilter = .trilinear
        addSubview(pieceImageView)

        outlineView.backgroundColor = .clear
        outlineDashLayer.fillColor = UIColor.clear.cgColor
        outlineDashLayer.strokeColor = UIColor.white.cgColor
        outlineDashLayer.lineWidth = 1.5
        outlineDashLayer.lineDashPattern = [5, 4]
        outlineView.layer.addSublayer(outlineDashLayer)
        addSubview(outlineView)

        rotateLine.backgroundColor = UIColor.white.withAlphaComponent(0.85)
        addSubview(rotateLine)

        for corner in corners { addSubview(corner) }
        for edge in edges { addSubview(edge) }
        addSubview(rotateHandle)

        // **All ten pans report touch-down** — see `onBoxTouchDown`. `TouchDownPanGestureRecognizer` is
        // a `UIPanGestureRecognizer` that calls `super` first and adds one closure call, so every arm
        // below behaves exactly as it did; `reportingPan` is the one place the wiring is spelled, so a
        // grip added later cannot be the one grip a take cannot start from.
        outlineView.addGestureRecognizer(reportingPan(#selector(handleMovePan(_:))))

        for (index, corner) in corners.enumerated() {
            corner.tag = index
            corner.addGestureRecognizer(reportingPan(#selector(handleCornerPan(_:))))
        }
        for (index, edge) in edges.enumerated() {
            edge.tag = index
            edge.addGestureRecognizer(reportingPan(#selector(handleEdgePan(_:))))
        }

        rotateHandle.addGestureRecognizer(reportingPan(#selector(handleRotatePan(_:))))

        // `TouchTypeTapGestureRecognizer`, not a plain `UITapGestureRecognizer` — see
        // `handleTapOutside` and `pencilOnlyDrawing`'s doc comment (TODO 47). Its delegate is what
        // decides, at touch-down, whether a touch is outside the piece at all — see
        // `gestureRecognizer(_:shouldReceive:)`.
        // A view hears of one touch at a time unless told otherwise — UIKit drops a second that lands on
        // it, from the canvas's own recognizers too — and the second of two fingers that land here is the
        // canvas's to hear of. So is the second of two put down together on the piece itself, the band
        // (LASSO_MOVE.md §5.34); its pan still takes one touch (`reportingPan`). The grips keep one touch
        // each: a pan's location is the centroid of every touch it hears, so a second contact on the knob
        // would swing the turn it reads.
        for view in [self, outlineView] { view.isMultipleTouchEnabled = true }
        let tap = TouchTypeTapGestureRecognizer(target: self, action: #selector(handleTapOutside(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// One of the box's ten pans, wired to report its own touch-down into `onBoxTouchDown`.
    ///
    /// `maximumNumberOfTouches = 1` is carried from the ten hand-rolled recognizers this replaced and
    /// is not a new rule: a second finger on a transform grip has never meant anything here.
    private func reportingPan(_ action: Selector) -> TouchDownPanGestureRecognizer {
        let pan = TouchDownPanGestureRecognizer(target: self, action: action)
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.onTouchDown = { [weak self, weak pan] in
            guard let self, let pan, self.claim(with: pan) else { return }
            self.onBoxTouchDown?()
        }
        pan.onSequenceEnded = { [weak self, weak pan] in
            guard let self, let pan, let ended = self.drag, ended.handle === pan else { return }
            self.drag = nil
            self.claimedPose = nil
            ended.finish()
            self.onBoxTouchUp?()
        }
        return pan
    }

    /// **`claimsTouch` is not asked and there is no `hitTest` override, so this is a total claim.**
    /// The view is pinned to the whole container, so the moment a piece is floating every touch
    /// inside the canvas is its — including the tap outside the piece that commits it.
    ///
    /// A lassoed *vector* piece reaches the same behaviour by a different route, because
    /// `ObjectTransformOverlayView` claims only its own grips: its tap-away rides a container
    /// recognizer instead (`CanvasView.Coordinator.handleMoveBoxCommit`, `CanvasTouchOwner`'s
    /// `.moveBoxCommit`). Until 2026-08-22 it had no tap-away commit at all, and that asymmetry was
    /// the whole of defect (j) — a touch away from a vector box did nothing and said nothing.
    ///
    /// `isInteractive` is handed in rather than derived from `newPiece` here: it is
    /// `CanvasTouchInputs.floatingOverlayIsInteractive`, one of the fourteen gates, and the whole
    /// point of the conversion is that a gate is read from the shared answer instead of spelled
    /// again wherever the view happens to be updated.
    func update(_ newPiece: FloatingPiece?, isInteractive: Bool) {
        piece = newPiece
        isHidden = newPiece == nil
        isUserInteractionEnabled = isInteractive
        guard newPiece != nil else {
            // **A piece settled out from under a touch ends its drag here**, `onBoxTouchUp` and all —
            // the sequence's own end, a moment later, finds no claim and says nothing, so this is the
            // only touch-up that drag gets, and the live transform edit's hold on the baker ends with it.
            if let ended = drag {
                drag = nil
                claimedPose = nil
                ended.abandon()
                onBoxTouchUp?()
            }
            return
        }
        layoutFromPiece()
    }

    private func layoutFromPiece() {
        guard let piece else { return }
        // **`outlineDashLayer` is a bare `CAShapeLayer`, not a view's backing layer, so it gets no
        // automatic action suppression and `path`/`frame` are both animatable.** Set outside a
        // transaction they picked up Core Animation's default 0.25 s implicit animation while
        // `pieceImageView.layer.transform` — a backing layer, where UIKit returns a null action
        // outside an animation block — moved on the same frame the finger did. The artwork tracked
        // the drag and the dashes swam after it, worst under Distort where the path changes shape
        // on every delta rather than merely translating. `SelectionOverlayView` already does this
        // around its own ants layers and says why; nothing in this file did until now.
        //
        // Around the whole body rather than the two assignments: every layer this function touches
        // is being placed to match a pose that is already on screen, and none of it is ever meant to
        // animate.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        pieceImageView.image = piece.pieceImage
        let t = piece.transform
        let quad = piece.canvasQuad
        // **In Puppet the pins have the piece** (PUPPET_WARP.md §3.6): no grips, no rotate knob, no band.
        let puppet = piece.mode == .puppet
        for view in corners + edges + [rotateHandle, rotateLine, outlineView] as [UIView] { view.alpha = puppet ? 0 : 1 }

        // **The whole of the live Distort preview, and it rasterizes nothing** — LASSO_MOVE.md §4
        // rule 2, which a re-warp per touch-move would break outright. A 2D homography *is* what a
        // `CATransform3D`'s `m14`/`m24` express, so the same matrix the bake warps through carries the
        // drag on the GPU for free; `Homography.catransform3D` owns the row-vector transposition that
        // makes it come out as foreshortening rather than as a shear.
        //
        // **Anchor point and position are zero and the bounds origin is zero**, which is what makes
        // the layer's whole layer-to-superlayer map that one matrix — the contract
        // `Homography.catransform3D`'s doc states. Both are put back on the affine arm below, so a
        // piece that stops being distorted (Reset) goes straight back to the `center`-based layout.
        if piece.distortQuad != nil, let homography = piece.homography {
            pieceImageView.transform = .identity
            pieceImageView.bounds = CGRect(origin: .zero, size: piece.baseSize)
            pieceImageView.layer.anchorPoint = .zero
            pieceImageView.layer.position = .zero
            pieceImageView.layer.transform = homography.catransform3D

            // **The outline stays an ordinary axis-aligned view, and that is a fix rather than a
            // simplification.** A projective `CATransform3D` draws correctly and **hit-tests
            // unreliably**: UIKit inverts a layer's transform to decide whether a touch is inside it,
            // and with `m14`/`m24` live that inversion stops answering. This view carries the move
            // band's pan recognizer, so putting the matrix on it silently took the band away the
            // moment a piece was distorted — the piece could be reshaped and then not dragged.
            // `DistortUITests` caught it; nothing in the model could have.
            //
            // So the band claims the quad's **bounding box** while the dashes are drawn along the
            // quad itself. The band over-claims at the corners by however much the quad is
            // foreshortened, which is bounded and benign: the four grips are later subviews and are
            // therefore hit first, so the only touches the difference changes are ones that would
            // otherwise have fallen through to the tap-away commit.
            let outline = quad.boundingBox
            outlineView.layer.transform = CATransform3DIdentity
            outlineView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            outlineView.transform = .identity
            outlineView.bounds = CGRect(origin: .zero, size: outline.size)
            outlineView.center = CGPoint(x: outline.midX, y: outline.midY)
            outlineDashLayer.frame = outlineView.bounds
            let path = CGMutablePath()
            path.addLines(between: quad.points.map {
                CGPoint(x: $0.x - outline.minX, y: $0.y - outline.minY)
            })
            path.closeSubpath()
            outlineDashLayer.path = path
        } else {
            let affine = CGAffineTransform.identity
                .rotated(by: t.rotation)
                .scaledBy(x: t.scaleX * (t.flipH ? -1 : 1), y: t.scaleY * (t.flipV ? -1 : 1))

            for view in [pieceImageView, outlineView] {
                view.layer.transform = CATransform3DIdentity
                view.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            }
            pieceImageView.bounds = CGRect(origin: .zero, size: piece.baseSize)
            pieceImageView.transform = affine
            pieceImageView.center = t.position

            outlineView.bounds = pieceImageView.bounds
            outlineView.transform = affine
            outlineView.center = t.position
            outlineDashLayer.frame = outlineView.bounds
            outlineDashLayer.path = CGPath(rect: outlineView.bounds, transform: nil)
        }

        let hw = piece.baseSize.width / 2, hh = piece.baseSize.height / 2
        let edgeLocal = [CGPoint(x: 0, y: -hh), CGPoint(x: hw, y: 0), CGPoint(x: 0, y: hh), CGPoint(x: -hw, y: 0)]

        // **The grips read `FloatingPiece.canvasQuad`, the same value the outline, the tap-away
        // bounds and the bake's warp read**, so a handle cannot sit anywhere but on the corner it
        // drags. For an undistorted piece this is the same four points `t.projected` gave, through
        // the same `affineTransform` `transformedBounds` has always used.
        for i in 0..<4 { corners[i].center = quad[i] }
        // Edge (single-axis) handles only make sense in Freeform — Uniform and Distort have no
        // single-axis gesture, the first because it scales both axes together and the second because
        // a corner already moves freely.
        let showEdgeHandles = piece.mode == .freeform && piece.distortQuad == nil
        for (i, local) in edgeLocal.enumerated() {
            edges[i].center = t.projected(local)
            edges[i].isHidden = !showEdgeHandles
        }
        for grip in corners + [rotateHandle] as [UIView] { grip.isHidden = puppet }
        rotateLine.isHidden = puppet
        if let bent {
            pieceImageView.layer.transform = CATransform3DIdentity
            pieceImageView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            pieceImageView.transform = .identity
            pieceImageView.image = UIImage(cgImage: bent.image)
            pieceImageView.bounds = CGRect(origin: .zero, size: bent.frame.size)
            pieceImageView.center = CGPoint(x: bent.frame.midX, y: bent.frame.midY)
        }

        // Midway along the quad's own top edge, so the knob stays over the edge it belongs to under
        // a foreshortening as well as under a rotation. `(p0 + p1) / 2` is `t.projected(0, -hh)`
        // exactly whenever the quad is the plain box, since an affine carries midpoints to midpoints.
        let topCenter = CGPoint(x: (quad.p0.x + quad.p1.x) / 2, y: (quad.p0.y + quad.p1.y) / 2)
        placeRotateHandle(rotateHandle, line: rotateLine, topCenter: topCenter, rotation: t.rotation)
        showReadoutIfTurning()
    }

    /// While the rotate knob is held, the angle the piece is at, beside the knob. Read off the piece's
    /// own transform, which every arm writes through `apply`, so the pill says the angle the piece
    /// has — snap included — and never the finger's.
    private func showReadoutIfTurning() {
        guard let piece, let drag, drag.turns else { return }
        drag.showAngle(piece.transform.rotation, knob: rotateHandle.center,
                       centre: piece.transform.position, in: self)
    }

    // MARK: - Move (drag anywhere on the outline)

    @objc private func handleMovePan(_ recognizer: UIPanGestureRecognizer) {
        guard piece != nil else { return }
        switch recognizer.state {
        case .began:
            dragStartTransform = piece!.transform
        case .changed:
            let point = precisePoint(recognizer)
            var updated = dragStartTransform
            updated.position = CGPoint(x: dragStartTransform.position.x + point.x - dragOrigin.x,
                                       y: dragStartTransform.position.y + point.y - dragOrigin.y)
            apply(updated)
        default:
            break
        }
    }

    // MARK: - The drag's point (TODO (146))

    /// **Takes the box's touch at touch-down** and latches the drag's precision there: the origin is
    /// where the finger came down — which is where the Move arm has always measured its translation
    /// from, and not where the pan *began*, a slop later — and the baseline is the touches on the
    /// canvas at that instant, so a finger that is already down by the time the pen moves is a finger
    /// that joined the drag. The first pan to be touched keeps the claim; the others wait for it.
    ///
    /// **No claim for a finger that came down together with one already on the glass** (LASSO_MOVE.md
    /// §5.34): the two are the canvas's. Returns whether the box has a drag now — this one or the one
    /// that already had the claim.
    private func claim(with pan: UIPanGestureRecognizer) -> Bool {
        guard drag == nil else { return true }
        let landed = HandleDrag(pan, touch: (pan as? TouchDownPanGestureRecognizer)?.landedTouch,
                                at: pan.location(in: self),
                                precision: pan.view === rotateHandle ? .snapsAngle : .slowsPoint, assist: assist)
        guard let piece, !landed.isCanvasGesture else { return false }
        drag = landed
        claimedPose = (piece.transform, piece.distortQuad)
        dragOrigin = pan.location(in: self)
        showReadoutIfTurning()
        return true
    }

    /// **The drag gives way if a finger on the glass came down together with its own** — asked by
    /// `CanvasView` as a pair of fingers begins to move the view (`mayNavigate`). The pan is cancelled, so its touch is a canvas finger
    /// with nothing of this view's holding it (`CanvasView.Coordinator.mayNavigate`), and the piece goes
    /// back to where the drag found it.
    func giveWayIfCanvasGesture() {
        guard let given = drag, given.isCanvasGesture else { return }
        drag = nil
        given.abandon()
        given.handle.isEnabled = false
        given.handle.isEnabled = true
        distortDrag = nil
        resizeDrag = nil
        if let claimedPose, piece != nil {
            piece?.transform = claimedPose.transform
            piece?.distortQuad = claimedPose.distortQuad
            layoutFromPiece()
        }
        claimedPose = nil
        onBoxGaveWay?()
    }

    /// Whether a finger landing at `time` would come down together with the drag's own — so it is not a
    /// hold (`ModifierHold`) but the second finger of a canvas gesture.
    func landsTogether(at time: TimeInterval) -> Bool {
        drag?.landsTogether(at: time) ?? false
    }

    /// Whether a point in window coordinates is on the piece — its band, a grip or the knob, every one a
    /// subview — rather than on the rest of this total-claim view, for a finger that lands together with
    /// a drag's (LASSO_MOVE.md §5.34, `ModifierHold.dragTakes`).
    func isOnBox(windowPoint: CGPoint) -> Bool {
        guard let hit = hitTest(convert(windowPoint, from: nil), with: nil) else { return false }
        return hit !== self
    }

    /// The point every arm reads for its gesture's current position: the pen's own while the pen is
    /// alone, a fifth of its travel while another touch is down — except on the rotate knob, which
    /// always gets the pen's own and snaps its angle instead (`PrecisionDrag.snapsAngle`).
    private func precisePoint(_ recognizer: UIPanGestureRecognizer) -> CGPoint {
        guard var current = drag, current.handle === recognizer else { return recognizer.location(in: self) }
        let point = current.advance(to: recognizer.location(in: self))
        drag = current
        return point
    }

    // MARK: - Rotate handle

    @objc private func handleRotatePan(_ recognizer: UIPanGestureRecognizer) {
        guard let piece else { return }
        switch recognizer.state {
        case .began:
            dragStartTransform = piece.transform
            dragStartTouch = precisePoint(recognizer)
        case .changed:
            let center = dragStartTransform.position
            let startAngle = atan2(dragStartTouch.y - center.y, dragStartTouch.x - center.x)
            let current = precisePoint(recognizer)
            let currentAngle = atan2(current.y - center.y, current.x - center.x)
            var updated = dragStartTransform
            updated.rotation = dragStartTransform.rotation + (currentAngle - startAngle)
            if drag?.snapsAngle == true { updated.rotation = RotationAngle.snapped(updated.rotation) }
            apply(updated)
        default:
            break
        }
    }

    // MARK: - Corner / edge resize (anchor-preserving: the opposite corner/edge stays put)

    @objc private func handleCornerPan(_ recognizer: UIPanGestureRecognizer) {
        guard let piece, let handle = recognizer.view else { return }
        let index = handle.tag // 0=TL, 1=TR, 2=BR, 3=BL
        switch recognizer.state {
        case .began:
            dragStartTransform = piece.transform
            // Latched at touch-down with everything else on this gesture, so flipping the Move bar's
            // picker mid-drag cannot change what the finger already down means. A kind that refuses
            // Distort (`FloatingPieceKind.acceptsDistort` — the effect box) takes the scaling arm
            // instead, with the bar's caption saying why, rather than a corner that does nothing.
            distortDrag = piece.mode == .distort && piece.kind.acceptsDistort
                ? FloatingDistortDrag(piece: piece, corner: index) : nil
            // **The anchor is the *quad's* opposite corner, not the box's** — see
            // `FloatingResizeDrag`, which is where the whole of this arm's arithmetic now lives and
            // where the reduction to the old box expression is pinned. Latching the box corner is
            // what made a distorted piece jump the instant a Uniform or Freeform corner drag began,
            // because the grip the finger was on is drawn from `canvasQuad` in every mode and
            // `distortQuad` outlives a mode switch.
            resizeDrag = FloatingResizeDrag(piece: piece, corner: index)
        case .changed:
            let point = precisePoint(recognizer)
            if let distortDrag {
                // A delta that would make an undrawable quad is refused rather than clamped, so the
                // handle sticks and the piece stays exactly where the last valid one put it.
                guard let quad = distortDrag.quad(draggedTo: point) else { return }
                apply(dragStartTransform, distortQuad: quad)
                return
            }
            guard let resizeDrag else { return }
            apply(resizeDrag.transform(draggedTo: point))
        default:
            distortDrag = nil
            resizeDrag = nil
        }
    }

    @objc private func handleEdgePan(_ recognizer: UIPanGestureRecognizer) {
        // The same condition `layoutFromPiece`'s `showEdgeHandles` uses, so a hidden grip cannot be
        // dragged: a distorted box's edges have no single axis for this arm to move along.
        guard let piece, piece.mode == .freeform, piece.distortQuad == nil,
              let handle = recognizer.view else { return }
        let index = handle.tag // 0=top, 1=right, 2=bottom, 3=left
        switch recognizer.state {
        case .began:
            dragStartTransform = piece.transform
            resizeDrag = FloatingResizeDrag(piece: piece, edge: index)
        case .changed:
            guard let resizeDrag else { return }
            apply(resizeDrag.transform(draggedTo: precisePoint(recognizer)))
        default:
            resizeDrag = nil
        }
    }

    // MARK: - Commit (tap outside the box)

    /// **Gated on pencil-only drawing since TODO (47)** — owner: *"when you are moving an object with
    /// pen only draw on and then tap somewhere else on the canvas with your hand, it bakes the
    /// move... it should only do that when the pen is tapped."* Read straight off
    /// `recognizer.lastTouchType`, ahead of the bounds check: a finger elsewhere on the canvas must do
    /// whatever a finger does outside a Move (nothing, here — the piece stays exactly as adjustable as
    /// it was), not commit.
    @objc private func handleTapOutside(_ recognizer: TouchTypeTapGestureRecognizer) {
        guard piece != nil else { return }
        guard !pencilOnlyDrawing || recognizer.lastTouchType == .pencil else { return }
        // Whether the touch was outside the piece was settled at touch-down, in
        // `gestureRecognizer(_:shouldReceive:)`; a touch that reaches here was.
        onRequestCommit?()
    }

    /// **The tap-outside is offered only a touch that lands outside the piece, decided at touch-down
    /// against the piece as it stands at that instant** — the raster twin of
    /// `CanvasView.Coordinator.gestureRecognizer(_:shouldReceive:)`, and the same defect: a handle
    /// drag arrives at a tap recognizer as a tap (it does not fail on movement), and by `.ended` the
    /// drag has moved the piece, so any point measured then — the release point, or the touch-down
    /// point against the moved bounds — can read as "outside" for a touch that began on a grip.
    ///
    /// Two tests, both about where the finger landed: on one of the box's own views — a grip, the
    /// outline, the rotate knob, which UIKit's hit test has already given the touch to — or inside
    /// the piece's bounds with the 8 pt slack the edge grabs have always had. Either is a drag's
    /// touch, and the tap never sees it.
    ///
    /// **And never while a drag is in flight** (TODO (146)): a finger pressed to make the drag precise
    /// lands away from the box and lifts as a tap, which would otherwise commit the piece it was
    /// steadying. The ten pans share this delegate and are not the tap's business.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer is TouchTypeTapGestureRecognizer else { return true }
        guard let piece, touch.view === self, !isDragging else { return false }
        return !piece.transformedBounds.insetBy(dx: -8, dy: -8).contains(touch.location(in: self))
    }

    /// **One drag at a time**: a second finger on another grip would start a second pan beside the
    /// pen's and fight it for the piece. The pan that owns the drag begins; every other waits — and so
    /// does one that claimed nothing, a finger that came down together with another (`claim(with:)`).
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer is TouchDownPanGestureRecognizer else {
            return isTwoFingers?() != true && super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        return drag?.handle === gestureRecognizer
    }

    /// **The one funnel every arm writes through**, so no gesture can update the model and the layout
    /// out of step. The affine arms — move, rotate, corner scale, edge scale — never name
    /// `distortQuad`, and carry whatever the piece already had; only the Distort corner passes one.
    ///
    /// No arm *clears* it, which is why the parameter is a plain `Quad?` rather than a
    /// distinguish-nil-from-absent double optional: Reset is the only thing that takes a distort
    /// back, and it does so on the model (`CanvasManager.resetFloating`) where it belongs beside the
    /// transform it is putting back at the same time.
    private func apply(_ updated: FloatingTransform, distortQuad: Quad? = nil) {
        let quad = distortQuad ?? piece?.distortQuad
        piece?.transform = updated
        piece?.distortQuad = quad
        layoutFromPiece()
        onPoseChange?(updated, quad)
    }
}
