import SwiftUI
import UIKit
import Combine

struct CanvasView: UIViewRepresentable {
    @ObservedObject var canvasManager: CanvasManager
    var activePanel: ActivePanel = .none
    /// Told when a canvas gesture opened an object's editor (Select → Tap), so the dock can be handed
    /// to the panel that editor lives in.
    var onEditorOpened: (EditableKind) -> Void = { _ in }
    /// How much of the canvas area's bottom lies under chrome drawn over it — the timeline and a
    /// docked panel (`BottomDock.coveredBottom`). The canvas host extends beneath both, so anything
    /// the host draws for the artist to *read* keeps clear of this much (`RotationReadoutView`).
    var coveredBottom: CGFloat = 0

    func makeUIView(context: Context) -> CanvasHostView {
        let host = CanvasHostView()
        host.backgroundColor = .black
        // **The clip is the canvas area's edge, and it is the only edge the canvas plane has** —
        // `CanvasPlaneView`. Everything inside the host is the plane, and every touch on it is
        // hit-tested into the container below, on the paper or off it.
        host.clipsToBounds = true
        host.isAccessibilityElement = true
        host.accessibilityIdentifier = "canvas.host"
        // Which rendering path the canvas is on, and how many times the mid-stroke one has been
        // entered — see `Coordinator.SandwichPresentation` and `midStrokeEntryCount`. Stated here as
        // well as in the `didSet` because a `didSet` never fires for the initial value; the two
        // formats have to stay identical or the test helpers parse one of them into nothing.
        host.accessibilityLabel = "sandwich:off entries:0 shape:none text:none"
        host.canvasManager = canvasManager

        // **The canvas plane's root, and the view every canvas recognizer lives on.** Its bounds are
        // the document (`hostBoundsDidChange`) and its transform is the artist's zoom, so a point in
        // it is a canvas point; being a `CanvasPlaneView`, it takes a touch anywhere the host shows,
        // not only on the paper. See `CanvasPlaneView` for the rule.
        //
        // `isMultipleTouchEnabled` for `StrokeCanvasView.init`'s argument: every view a canvas touch
        // can be hit-tested into needs it, and this is the one that takes the touch when the layer
        // hosts are interaction-disabled — which `reconcileLayers` does in five separate states.
        let container = CanvasPlaneView()
        container.backgroundColor = .clear
        container.isMultipleTouchEnabled = true
        host.addSubview(container)

        // **The angle a held rotate handle has its box at** (TODO (151)): one pill in the host's own
        // screen space, above the canvas plane, that whichever overlay's knob is held drives. Its text
        // is published on the host's label (`publishCanvasState`).
        let rotationReadout = RotationReadoutView()
        host.addSubview(rotationReadout)
        context.coordinator.handleAssist.readout = rotationReadout
        rotationReadout.onChanged = { [weak coordinator = context.coordinator] in
            coordinator?.rotationReadoutChanged()
        }

        // Light-grey backing for the drawable padding margin: shows through wherever the paper is
        // inset by `canvasPadding`. Never seen at padding 0.
        let paddingBackdrop = UIView()
        paddingBackdrop.backgroundColor = PaddingCoverView.marginGrey
        paddingBackdrop.isUserInteractionEnabled = false
        paddingBackdrop.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(paddingBackdrop)

        let paper = UIView()
        paper.backgroundColor = .white
        paper.isUserInteractionEnabled = false
        paper.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(paper)

        // TODO (133): the same margin, veiled, drawn over the ink instead of under it. Added here and
        // lifted by `updatePaddingCover` every pass, because the layer hosts are added after it.
        let paddingCover = PaddingCoverView()
        paddingCover.isHidden = true
        paddingCover.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(paddingCover)
        context.coordinator.paddingCoverView = paddingCover

        // §5.2's sandwich: the live pair's `below` and `above` with the hosts that draw between them,
        // each half drawn through window surfaces (`CanvasPictureView`), never handed to the render
        // server as a canvas-sized bitmap. Under them, the reduced whole frame the bake leaves for a
        // pinch to uncover (`showUnderPicture`). `reconcileLayers` lifts `above` over the layer hosts.
        // See `updateSandwich`.
        let sandwichBelow = Coordinator.makeSandwichView()
        container.addSubview(sandwichBelow)

        let belowHalf = Coordinator.makeHalfView()
        container.addSubview(belowHalf)
        let aboveHalf = Coordinator.makeHalfView()
        container.addSubview(aboveHalf)
        context.coordinator.sandwichBelowView = sandwichBelow
        context.coordinator.belowHalfView = belowHalf
        context.coordinator.aboveHalfView = aboveHalf

        // **The timing recorder's live trail** — KEYFRAMES.md §7 stage 10, and the one view in this
        // container that is not pinned to it: its frame is the live scratch's own window in canvas
        // points, exactly as `StrokeCanvasView.scratchView`'s is, and container coordinates *are*
        // canvas coordinates because every host is pinned edge to edge.
        //
        // **It is here rather than inside the active host because playback blanks every host**
        // (the canvas rests on the bake), and blanking is a `layer.mask`, which
        // covers a view's whole subtree. Drawing the trail in the host would have meant drawing it
        // nowhere. See `StrokeCanvasView.showOverlays`.
        let timingInk = Coordinator.makeTimingInkView()
        container.addSubview(timingInk)
        context.coordinator.timingInkView = timingInk

        // **One onion-skin view, above everything the artwork draws into, under both placements** —
        // the owner's ruling of 2026-09-06, and `OnionSkinClip` carries it in full. Behind is a mask
        // on this view rather than a slot lower in the stack, so there is no interleaving left to
        // maintain: `updateOnionSkin` fronts it once per pass and the chrome overlays below re-front
        // themselves over it. It used to be two views at two heights, with `reconcileLayers` owning
        // one of the orderings and `updateOnionSkin` the other.
        //
        // Above the composite means above the paper as well, which is what makes the ruling work:
        // EFFECT_BACKDROP.md §2.1's paper is a `UIView` *behind* the composite, so a `.value` layer
        // grading the paper reaches every pixel of the artwork and none of the ghost.
        //
        // Deliberately left on the default bilinear filter — nearest-neighbor made the onion-skin
        // ghost render as a distractingly pixelated overlay instead of a soft reference. That is
        // doubly true now: `OnionSkinBudget` can composite below canvas resolution on a large canvas,
        // and bilinear is what makes that invisible.
        let onionSkin = Coordinator.makeOnionSkinView()
        container.addSubview(onionSkin)

        let transformOverlay = ObjectTransformOverlayView()
        transformOverlay.isHidden = true
        transformOverlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(transformOverlay)

        // Puppet's pins (TODO 12): up in the box's place while Puppet is the Move's mode.
        let puppetOverlay = PuppetOverlayView()
        puppetOverlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(puppetOverlay)

        // Interpolation guides (INTERPOLATION_V2 §12 R4): drawn over everything, take no touch.
        let guideOverlay = InterpolationGuideOverlayView()
        guideOverlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(guideOverlay)

        let selectionOverlay = SelectionOverlayView()
        selectionOverlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(selectionOverlay)

        let floatingOverlay = FloatingPieceOverlayView()
        floatingOverlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(floatingOverlay)

        // FIGURE_3D.md §5.6: the 3D view's one-finger touches, pinned like the selection overlay.
        let scene3DTouch = Scene3DTouchView()
        scene3DTouch.translatesAutoresizingMaskIntoConstraints = false
        scene3DTouch.isUserInteractionEnabled = false
        container.addSubview(scene3DTouch)

        let shapeOverlay = ShapeOverlayView()
        shapeOverlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(shapeOverlay)
        context.coordinator.shapeOverlay = shapeOverlay
        shapeOverlay.assist = context.coordinator.handleAssist
        shapeOverlay.onPreviewDrawn = { [weak coordinator = context.coordinator] in
            coordinator?.publishCanvasState()
        }

        // The live picture of a primed object being dragged out (TODO (149)). Never interactive, so
        // where it sits in the stack decides nothing about who owns a touch.
        let placementPreview = PlacementPreviewView()
        placementPreview.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(placementPreview)
        context.coordinator.placementPreview = placementPreview

        // The live text editor (`ADD_TEXT.md` stage 1). Above the shape overlay because the text
        // overlay is the one the artist is looking at while a session is live, and because
        // `beginCanvasEdit` commits text *after* the shape for the same reason. It claims only its
        // own box and the move band around it — see `TextOverlayView.hitTest` — so being higher
        // costs the shape handles nothing.
        let textOverlay = TextOverlayView()
        textOverlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(textOverlay)
        context.coordinator.textOverlay = textOverlay
        textOverlay.onGlyphsRendered = { [weak coordinator = context.coordinator] in
            coordinator?.publishCanvasState()
        }
        textOverlay.onDragBegan = { [weak coordinator = context.coordinator] in
            coordinator?.canvasManager.beginTextFrameDrag()
        }
        textOverlay.onDragged = { [weak coordinator = context.coordinator] origin in
            coordinator?.canvasManager.dragTextFrame(toOrigin: origin)
        }
        textOverlay.onDragEnded = { [weak coordinator = context.coordinator] in
            coordinator?.canvasManager.endTextFrameDrag()
        }
        textOverlay.onTextChanged = { [weak coordinator = context.coordinator] string in
            coordinator?.canvasManager.updateTextString(string)
        }
        textOverlay.onFocusChanged = { [weak coordinator = context.coordinator] focused in
            coordinator?.canvasManager.textIsFocused = focused
            // **And re-run the overlay pass by hand, because `textIsFocused` is deliberately not
            // `@Published`** — it changes as the keyboard comes and goes and nothing was reading it
            // from a view until stage 5. `updateTextOverlay` now hides the nine grips while a
            // `.projective` box is being typed into (they would otherwise sit on a quad the artist
            // cannot see, inches from the flat editing box in front of it), and without this line
            // that would only take effect on whatever unrelated SwiftUI pass happened next.
            coordinator?.updateTextOverlay()
        }
        // The hooks the model holds to read a draft, drop the keyboard and route undo without knowing
        // what a first responder is. Weak on both sides: the manager outlives the view.
        context.coordinator.canvasManager.textFocusResigner = { [weak textOverlay] in
            textOverlay?.resignEditor()
        }
        context.coordinator.canvasManager.textDraftReader = { [weak textOverlay] in
            textOverlay?.currentDraftString()
        }
        context.coordinator.canvasManager.textEditUndoHandler = { [weak textOverlay] isRedo in
            textOverlay?.handleEditUndo(isRedo: isRedo) ?? false
        }

        // The text box's nine grips (`ADD_TEXT.md` §3 stage 4). A **sibling** of the editor rather
        // than a child of it — §1 "Handles live outside the warped layer" — and above it, so a touch
        // on a corner is a resize rather than a move: the grips' 44 pt targets overlap the editor's
        // move band by construction, and the more specific gesture has to win. It claims only those
        // targets, so the band and the canvas keep everything else.
        let textTransformOverlay = TextTransformOverlayView()
        textTransformOverlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(textTransformOverlay)
        context.coordinator.textTransformOverlay = textTransformOverlay
        textTransformOverlay.assist = context.coordinator.handleAssist
        textTransformOverlay.onHandleDragBegan = { [weak coordinator = context.coordinator] handle in
            coordinator?.canvasManager.beginTextHandleDrag(handle)
        }
        textTransformOverlay.onHandleDragged = { [weak coordinator = context.coordinator] point, snapsAngle in
            coordinator?.canvasManager.dragTextHandle(to: point, snapsRotation: snapsAngle)
        }
        textTransformOverlay.onHandleDragEnded = { [weak coordinator = context.coordinator] in
            coordinator?.canvasManager.endTextHandleDrag()
        }

        // Paper is inset by `canvasPadding` on each side; positive top/leading, negative
        // bottom/trailing so a larger padding shrinks the paper inward, revealing the grey margin.
        let paperTop = paper.topAnchor.constraint(equalTo: container.topAnchor)
        let paperBottom = paper.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        let paperLeading = paper.leadingAnchor.constraint(equalTo: container.leadingAnchor)
        let paperTrailing = paper.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        context.coordinator.paperInsetConstraints = (top: paperTop, bottom: paperBottom, leading: paperLeading, trailing: paperTrailing)

        NSLayoutConstraint.activate([
            paddingBackdrop.topAnchor.constraint(equalTo: container.topAnchor),
            paddingBackdrop.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            paddingBackdrop.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            paddingBackdrop.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            paperTop, paperBottom, paperLeading, paperTrailing,
            paddingCover.topAnchor.constraint(equalTo: container.topAnchor),
            paddingCover.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            paddingCover.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            paddingCover.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            onionSkin.topAnchor.constraint(equalTo: container.topAnchor),
            onionSkin.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            onionSkin.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            onionSkin.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            sandwichBelow.topAnchor.constraint(equalTo: container.topAnchor),
            sandwichBelow.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            sandwichBelow.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            sandwichBelow.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            belowHalf.topAnchor.constraint(equalTo: container.topAnchor),
            belowHalf.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            belowHalf.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            belowHalf.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            aboveHalf.topAnchor.constraint(equalTo: container.topAnchor),
            aboveHalf.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            aboveHalf.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            aboveHalf.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            transformOverlay.topAnchor.constraint(equalTo: container.topAnchor),
            transformOverlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            transformOverlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            transformOverlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            puppetOverlay.topAnchor.constraint(equalTo: container.topAnchor),
            puppetOverlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            puppetOverlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            puppetOverlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            guideOverlay.topAnchor.constraint(equalTo: container.topAnchor),
            guideOverlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            guideOverlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            guideOverlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scene3DTouch.topAnchor.constraint(equalTo: container.topAnchor),
            scene3DTouch.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            scene3DTouch.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scene3DTouch.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            selectionOverlay.topAnchor.constraint(equalTo: container.topAnchor),
            selectionOverlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            selectionOverlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            selectionOverlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            floatingOverlay.topAnchor.constraint(equalTo: container.topAnchor),
            floatingOverlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            floatingOverlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            floatingOverlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            shapeOverlay.topAnchor.constraint(equalTo: container.topAnchor),
            shapeOverlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            shapeOverlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            shapeOverlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            placementPreview.topAnchor.constraint(equalTo: container.topAnchor),
            placementPreview.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            placementPreview.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            placementPreview.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            textOverlay.topAnchor.constraint(equalTo: container.topAnchor),
            textOverlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            textOverlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            textOverlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            textTransformOverlay.topAnchor.constraint(equalTo: container.topAnchor),
            textTransformOverlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            textTransformOverlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            textTransformOverlay.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])

        context.coordinator.hostView = host
        context.coordinator.observeKeyboard()
        context.coordinator.observeBrushColor()
        context.coordinator.observeOnionSkin()
        context.coordinator.containerView = container
        host.canvasTouchReading = { [weak coordinator = context.coordinator] in coordinator?.canvasTouchReading() }
        host.canvasHears = { [weak coordinator = context.coordinator] in coordinator?.canvasTouches?.hears($0) ?? true }
        context.coordinator.onionSkinView = onionSkin
        context.coordinator.paperView = paper
        context.coordinator.transformOverlay = transformOverlay
        context.coordinator.puppetOverlay = puppetOverlay
        context.coordinator.guideOverlay = guideOverlay
        context.coordinator.selectionOverlay = selectionOverlay
        context.coordinator.floatingOverlay = floatingOverlay
        context.coordinator.scene3DTouch = scene3DTouch
        context.coordinator.setUpScene3DTouch(scene3DTouch)
        context.coordinator.setUpGestures(on: container)

        // KEYFRAMES.md §7 stage 10: the playhead moving under a live timing stroke has to reach the
        // stroke view *now*, not on the SwiftUI pass that follows — see
        // `CanvasManager.onTimingStrokeFrameAdvanced` for the measurement that makes it a closure.
        context.coordinator.canvasManager.onTimingStrokeFrameAdvanced = {
            [weak coordinator = context.coordinator] in
            coordinator?.timingStrokeFrameAdvanced()
        }
        // TODO (154), (157): a graph-node drag's tick and an adjustable fill's render reach the canvas
        // here, with no SwiftUI pass.
        context.coordinator.canvasManager.onHeldPictureMoved = { [weak coordinator = context.coordinator] in
            coordinator?.heldPictureMoved()
        }
        // A selected figure's live picture reaches its host here, with no SwiftUI pass (FIGURE_3D.md §4.5).
        context.coordinator.canvasManager.onScene3DPictureMoved = { [weak coordinator = context.coordinator] in
            coordinator?.updateScene3DLive()
        }
        context.coordinator.canvasManager.onLivePictureWillLand = { [weak coordinator = context.coordinator] landing in
            guard let coordinator else { return }
            switch landing {
            case .fill(let layerID, let celID, let preview, let render, let clip):
                coordinator.prepareLiveFillLanding(preview, render: render, clip: clip,
                                                   layerID: layerID, celID: celID)
            case .liquify(let edit):
                guard let host = coordinator.layerHosts[edit.layerID] else { return }
                coordinator.showLiveCelContentEdit(on: host, layerID: edit.layerID,
                                                   celID: edit.celID, landing: edit)
            case .vectorFloat(let float):
                for part in float.parts where part.isShown {
                    guard let host = coordinator.layerHosts[part.layerID],
                          let vector = coordinator.canvasManager.vectorCanvas(of: part),
                          host.strokeView.isShowingVectorFloat(for: vector, celID: part.celID) else { continue }
                    host.strokeView.holdVectorFloatUntilBaseLands(for: vector, celID: part.celID)
                    host.strokeView.endVectorFloat()
                }
            }
        }

        // One undo step per whole move/scale/rotate drag, not per intermediate value — see
        // `CanvasManager.beginStructureGesture`'s doc comment. (Covers object-layer transforms;
        // vector-layer whole-layer transforms mutate `VectorCanvas` in place and aren't captured
        // by this value-based snapshot — pre-existing gap, not introduced here.)
        // **The vector Move box answers the recorder too, and answers "no"** — KEYFRAMES.md §5.1. It
        // writes a cel pose channel, which a take cannot record (see `onBoxTouchDown`), and it looks
        // exactly as recordable as the transformation layer's box — so an armed artist landing on it is
        // told out loud rather than watching nothing happen. The decision is entirely the model's.
        transformOverlay.onBoxTouchDown = { [weak coordinator = context.coordinator] in
            coordinator?.moveBoxTouchDown()
        }
        transformOverlay.onBoxTouchUp = { [weak coordinator = context.coordinator] in
            coordinator?.moveBoxTouchUp()
        }
        // **A touch that joins a handle's drag makes it more precise** — slower on a move or a scale
        // (TODO (146)), a round angle on a turn (TODO (151)). The four overlays that have a handle to
        // hold share the one assist, so the rule has one source: the host's own touch counter.
        transformOverlay.assist = context.coordinator.handleAssist
        floatingOverlay.assist = context.coordinator.handleAssist
        transformOverlay.onHandleDragBegan = { [weak coordinator = context.coordinator] handle, point in
            coordinator?.beginObjectTransformDrag(handle, at: point)
        }
        transformOverlay.onHandleDragged = { [weak coordinator = context.coordinator] point, snapsAngle in
            coordinator?.objectTransformDragged(to: point, snapsRotation: snapsAngle)
        }
        transformOverlay.onHandleDragEnded = { [weak coordinator = context.coordinator] in
            coordinator?.endObjectTransformDrag()
        }
        // **Two fingers put down together on either box are the canvas's** (LASSO_MOVE.md §5.34): the
        // drag gives way, the box goes back where it found it, and the pair pans, zooms and turns.
        transformOverlay.onBoxGaveWay = { [weak coordinator = context.coordinator] in
            coordinator?.objectTransformDragGaveWay()
        }
        floatingOverlay.onBoxGaveWay = { [weak coordinator = context.coordinator] in
            coordinator?.canvasManager.moveBoxGaveWay()
        }
        // **A touch on the piece in Puppet is a canvas touch and one pin action** — not a Move-box touch:
        // `moveBoxTouched` would open the box's live transform edit over the bend's held windows, and a
        // take cannot record a pin.
        puppetOverlay.onTouchDown = { [weak coordinator = context.coordinator] in
            coordinator?.canvasManager.canvasInteractionBegan()
            coordinator?.canvasManager.puppetGestureBegan()
        }
        puppetOverlay.onTouchUp = { [weak coordinator = context.coordinator] in
            coordinator?.canvasManager.puppetGestureEnded()
            coordinator?.publishCanvasState()
        }
        puppetOverlay.onDrop = { [weak coordinator = context.coordinator] point in
            coordinator?.canvasManager.dropPuppetPin(at: point)
        }
        puppetOverlay.onDrag = { [weak coordinator = context.coordinator] id, point in
            coordinator?.canvasManager.dragPuppetPin(id, to: point)
        }
        puppetOverlay.onRemove = { [weak coordinator = context.coordinator] id in
            coordinator?.canvasManager.removePuppetPin(id)
        }
        // A raster piece's Puppet bend, as each one lands (PUPPET_WARP.md §3.5): one layer's contents, no pass.
        context.coordinator.canvasManager.onPuppetPicture = { [weak coordinator = context.coordinator] picture in
            coordinator?.floatingOverlay?.setBentPicture(picture)
            coordinator?.publishCanvasState()
        }
        // The ants follow a Puppet bend as each one lands (PUPPET_WARP.md §5): two layer paths, no pass.
        context.coordinator.canvasManager.onPuppetAnts = { [weak coordinator = context.coordinator] outline in
            coordinator?.selectionOverlay?.setBentOutline(outline)
            coordinator?.publishCanvasState()
        }
        // One lasso gesture, two destinations. `SelectionOverlayView` already captures a lasso with
        // the right touch-type gating, the right coordinate space and a live preview, so the fill
        // tool's lasso mode borrows it whole rather than growing a fourth lasso implementation —
        // see `updateSelectionOverlay`, which is what decides which of the two is armed.
        selectionOverlay.isTwoFingers = { [weak coordinator = context.coordinator] in coordinator?.isTwoFingers ?? false }
        floatingOverlay.isTwoFingers = { [weak coordinator = context.coordinator] in coordinator?.isTwoFingers ?? false }
        selectionOverlay.onFinishPath = { [weak coordinator = context.coordinator] path in
            guard let coordinator else { return }
            if coordinator.isLassoFilling {
                // Begin-then-end, the same pair a one-shot tap makes: the fill stays *adjustable*
                // afterwards, so the Fill panel's sliders re-run this loop live exactly as they
                // re-run a bucket fill, and the next canvas edit bakes it.
                coordinator.canvasManager.beginInteractiveLassoFill(path: path)
                coordinator.canvasManager.endInteractiveFill()
            } else {
                coordinator.canvasManager.finishSelection(path: path)
            }
        }
        // Freehand selection (TODO (184)): the model decides whether a stroke or tap closes the lasso
        // or leaves it open, and the overlay is told the answer in the same turn of the run loop, so
        // the preview never shows a lifted stroke between the lift and the pass that follows it.
        selectionOverlay.onLassoStroke = { [weak coordinator = context.coordinator] run, reach in
            coordinator?.canvasManager.liftLassoStroke(run, nodeReach: reach)
            coordinator?.updateSelectionOverlay()
        }
        selectionOverlay.onLassoTap = { [weak coordinator = context.coordinator] point, reach in
            coordinator?.canvasManager.tapLasso(at: point, nodeReach: reach)
            coordinator?.updateSelectionOverlay()
        }
        selectionOverlay.onAutomaticTap = { [weak coordinator = context.coordinator] point in
            coordinator?.canvasManager.finishAutomaticSelection(at: point)
        }
        // A tap that opened an object's editor hands the dock to it, as the Select panel's own Edit
        // entries do — the panel is the view's state (`DrawingView.activePanel`), not the model's.
        selectionOverlay.onObjectTap = { [weak coordinator = context.coordinator] point in
            guard let coordinator, let kind = coordinator.canvasManager.selectObject(at: point) else { return }
            coordinator.onEditorOpened(kind)
        }
        floatingOverlay.onPoseChange = { [weak coordinator = context.coordinator] transform, distortQuad in
            coordinator?.canvasManager.updateFloatingPose(transform: transform, distortQuad: distortQuad)
        }
        // **The Move box is §5's second recordable surface, and this line is all of what it
        // implements** — KEYFRAMES.md §5.1. The finger landing is the trigger; whether that becomes a
        // take is entirely the model's answer (`beginMoveBoxTake`), including the refusal it says out
        // loud for a box over lifted pixels or lassoed ink, neither of which poses a container.
        floatingOverlay.onBoxTouchDown = { [weak coordinator = context.coordinator] in
            coordinator?.moveBoxTouchDown()
        }
        floatingOverlay.onBoxTouchUp = { [weak coordinator = context.coordinator] in
            coordinator?.moveBoxTouchUp()
        }
        floatingOverlay.onRequestCommit = { [weak coordinator = context.coordinator] in
            coordinator?.canvasManager.commitFloatingPieceIfNeeded()
        }
        // Every shape write below tells the canvas itself (`onHeldPictureMoved`), which re-lays this
        // overlay — so a drag is the overlay's, with no SwiftUI pass behind it (TODO (179)).
        shapeOverlay.onEndpointDragged = { [weak coordinator = context.coordinator] point, endpoint in
            guard let coordinator else { return }
            switch endpoint {
            case .start: coordinator.canvasManager.updateInteractiveShape(startPoint: point)
            case .end: coordinator.canvasManager.updateInteractiveShape(endPoint: point)
            }
        }
        shapeOverlay.onRotationDragged = { [weak coordinator = context.coordinator] rotation in
            coordinator?.canvasManager.updateInteractiveShape(rotation: rotation)
        }
        // Both handle drags are pure geometry — see `ShapeGeometry.draggingCorner`/`draggingEdge`.
        // The whole resulting geometry is written back either way. `anchor` is the canvas point the
        // overlay latched at touch-down; passing nil would make the math recompute it every frame,
        // which jumps the instant a drag crosses its own anchor.
        shapeOverlay.onCornerDragged = { [weak coordinator = context.coordinator] point, corner, anchor in
            guard let coordinator, let shape = coordinator.canvasManager.activeShape else { return }
            coordinator.applyShapeDrag(shape.draggingCorner(corner, to: point, anchor: anchor))
        }
        shapeOverlay.onEdgeDragged = { [weak coordinator = context.coordinator] point, edge, anchor in
            guard let coordinator, let shape = coordinator.canvasManager.activeShape else { return }
            coordinator.applyShapeDrag(shape.draggingEdge(edge, to: point, anchor: anchor))
        }
        // The one callback that arrives already resolved. A body drag is measured from the geometry
        // latched at touch-down, which only the overlay saw, so re-deriving it from `activeShape`
        // here would measure each delta against the answer the previous one gave.
        shapeOverlay.onBodyDragged = { [weak coordinator = context.coordinator] geometry in
            coordinator?.applyShapeDrag(geometry)
        }

        host.onLayout = { [weak coordinator = context.coordinator] in
            coordinator?.hostBoundsDidChange()
        }

        context.coordinator.activePanel = activePanel
        context.coordinator.onEditorOpened = onEditorOpened
        context.coordinator.reconcileLayers()
        context.coordinator.updateTransformOverlay()
        context.coordinator.updateSelectionOverlay()
        // After the selection overlay, which re-fronts itself: a lasso move's box has to sit above
        // its own marching ants, and this is where it takes the front back.
        context.coordinator.updateVectorFloat()
        context.coordinator.updateFloatingOverlay()
        context.coordinator.updateShapeOverlay()
        context.coordinator.updateTextOverlay()
        context.coordinator.hostBoundsDidChange()

        return host
    }

    func updateUIView(_ uiView: CanvasHostView, context: Context) {
        PlaybackTrace.span(.updateUIView) { updateUIViewNow(uiView, context: context) }
    }

    private func updateUIViewNow(_ uiView: CanvasHostView, context: Context) {
        context.coordinator.passCount += 1
        context.coordinator.activePanel = activePanel
        context.coordinator.onEditorOpened = onEditorOpened
        context.coordinator.coveredBottom = coveredBottom
        PlaybackTrace.span(.overlays) { context.coordinator.updatePaper() }
        context.coordinator.reconcileLayers()
        // Immediately after `reconcileLayers`, and before every overlay that re-fronts itself: the
        // "In Front" placement fronts the onion-skin view over `sandwichAbove`, and everything below
        // this line then lands above it. Ordering, not preference — moved here when placement
        // arrived.
        PlaybackTrace.span(.onionSkin) {
            context.coordinator.updateLiveMask()
            context.coordinator.updateOnionSkin()
        }
        // Above the ghost and every layer host, below every chrome overlay: the margin covers what
        // was drawn, never the box the artist is moving it with.
        context.coordinator.updatePaddingCover()
        PlaybackTrace.span(.overlays) { context.coordinator.updateActiveLayerAndTool() }
        PlaybackTrace.span(.derivedPreview) { context.coordinator.updateInterpolationPreviews() }
        // **From here down the order is a hit-testing rule, not a drawing one.** Two of these views
        // are pinned to the whole container with no `hitTest` override — `SelectionOverlayView` while
        // it is capturing, `FloatingPieceOverlayView` while a piece floats — so every overlay that
        // claims only its own grips has to sit *above* both of them or its grips are unreachable:
        // UIKit gives the touch to one view, and it gives it to the top one. That is what
        // `CanvasTouchOwner.contenders(in:)` means by an overlay claim displacing the other views,
        // and until 2026-08-22 the guide overlay was on the wrong side of it — fronted first, so
        // opening the Select panel or floating a piece quietly took its grips away.
        // **Timed as one row, not eight.** They are one thing — the chrome — and no fix would move
        // one of them without the others; a phase per overlay would be eight rows of noise around a
        // number that is either large or is not. See `PlaybackTrace.Phase.overlays`.
        PlaybackTrace.span(.overlays) {
            context.coordinator.updateSelectionOverlay()
            context.coordinator.updateScene3DTouch()
            // Above the marching ants: a lasso move's box has to sit over its own selection outline,
            // and its grips over a capturing selection overlay. `updateVectorFloat` re-fronts it for
            // the first of those reasons and this pass covers the whole-layer transform, which has
            // no float.
            context.coordinator.updateTransformOverlay()
            context.coordinator.updateVectorFloat()
            context.coordinator.updateFloatingOverlay()
            context.coordinator.updateShapeOverlay()
            context.coordinator.updateTextOverlay()
            context.coordinator.updateGuideOverlay()
            context.coordinator.hostBoundsDidChange()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(canvasManager: canvasManager)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canvasManager: CanvasManager

        weak var hostView: CanvasHostView?
        weak var containerView: UIView?
        /// The ghost, at one height under both placements — over every layer host and over
        /// `sandwichAbove`, fronted by `updateOnionSkin`. Behind is a mask, not a slot: see
        /// `OnionSkinClip`.
        weak var onionSkinView: CanvasPictureView?
        weak var paperView: UIView?
        /// The padding drawn over the ink — `updatePaddingCover`.
        weak var paddingCoverView: PaddingCoverView?
        /// The four constraints pinning the paper to the container; constants are the
        /// `canvasPadding` inset on each side.
        var paperInsetConstraints: (top: NSLayoutConstraint, bottom: NSLayoutConstraint, leading: NSLayoutConstraint, trailing: NSLayoutConstraint)?
        weak var transformOverlay: ObjectTransformOverlayView?
        weak var puppetOverlay: PuppetOverlayView?
        weak var guideOverlay: InterpolationGuideOverlayView?
        /// The guide under the pen, pushed up from `StrokeCanvasView` per sample — straight to the
        /// overlay, never through a `@Published` write (a SwiftUI pass per touch sample).
        private var liveGuidePoints: [CGPoint] = []
        weak var selectionOverlay: SelectionOverlayView?
        weak var scene3DTouch: Scene3DTouchView?
        /// The 3D navigation's start: the pair's centroid (host points) and pinch scale when it began or was rebased.
        private var scene3DNavigationBase: (centroid: CGPoint, scale: CGFloat)?
        weak var floatingOverlay: FloatingPieceOverlayView?
        /// KEYFRAMES.md §7 stage 10's live trail — see `makeTimingInkView` and `updateTimingInk`.
        weak var timingInkView: UIImageView?
        var activePanel: ActivePanel = .none
        var onEditorOpened: (EditableKind) -> Void = { _ in }
        var layerHosts: [UUID: LayerHostView] = [:]

        weak var fillTapRecognizer: TouchTypePressRecognizer?
        /// Enabled when there are no layers or the active layer is hidden, so a drawing-tool touch
        /// raises a user-facing notice instead of being silently swallowed.
        weak var catchAllTapRecognizer: TouchTypePressRecognizer?
        /// The tap that puts the vector Move box down. Enabled only while that box is on screen —
        /// `CanvasTouchInputs.moveBoxCommitIsEnabled`. See `handleMoveBoxCommit`.
        weak var moveBoxCommitRecognizer: UITapGestureRecognizer?
        /// The eyedropper's tap. A third `TouchTypePressRecognizer` rather than a third mechanism —
        /// see `setUpGestures`.
        weak var eyedropperTapRecognizer: TouchTypePressRecognizer?
        /// **The picks, one composite in flight** — answers taking turns with the live pair, so a pick
        /// and a rebuild are never two canvas-sized composites held at once. A press made while one is
        /// compositing waits, replaced by any newer press, and is picked when it lands; the tool is
        /// reverted only once nothing is in flight or waiting (`finishEyedropperIfSettled`), so no pick
        /// lands after the revert.
        private lazy var eyedropperPicks = LatestWins(scheduler: .shared, key: JobKey("canvas.eyedropper", ObjectIdentifier(self)),
                                                      name: "eyedropper pick", group: Self.compositeGroup)
        /// True from the moment the eyedropper's recognizer begins until it ends or is cancelled —
        /// "a touch that came in through the eyedropper is still on the glass". Half of the join in
        /// `finishEyedropperIfSettled`; see `handleEyedropperPress` for what the join is for.
        var eyedropperTouchIsDown = false
        /// A resolved pick that still owes the tool revert. Set when the colour is applied, cleared
        /// when the revert actually happens. The other half of the join.
        var eyedropperRevertPending = false
        /// Hears every touch on the canvas plane and decides whose it is (`CanvasTouchCore`). The count a
        /// held finger is read from is the window's (`ModifierHold`), which also sees the touches outside it.
        weak var canvasTouches: CanvasTouchRecognizer?

        /// **What a touch that joins a handle's drag does to it, and the pill that reads a turn out** —
        /// shared by the four overlays with a handle to hold. The count it measures against is the
        /// window's (`ModifierHold`), the one every drag that takes a held finger reads.
        lazy var handleAssist: HandleDragAssist = {
            let assist = HandleDragAssist()
            assist.touchesDown = { [weak self] touch in
                self?.canvasManager.modifierHold.touchesDown(including: touch) ?? 0
            }
            assist.fingerLandings = { [weak self] touch in
                self?.canvasManager.modifierHold.fingerLandings(excluding: touch) ?? []
            }
            return assist
        }()

        /// **Whether a drag that a joined touch assists is live right now** — a Move box dragged by
        /// either overlay, or a text box's or a shape's rotate knob held (`PrecisionDrag`). A finger
        /// that lands while it is live is a hold (`ModifierHold`), unless it came down together with a
        /// Move-box drag's own, when the drag gives way and the pair navigates (LASSO_MOVE.md §5.34); a
        /// hand already resting before the drag began is the one thing left for this to refuse
        /// (`mayNavigate`).
        private var assistedDragIsLive: Bool {
            (transformOverlay?.isDragging ?? false) || (floatingOverlay?.isDragging ?? false)
                || (puppetOverlay?.isDragging ?? false)
                || (textTransformOverlay?.isTurning ?? false) || (shapeOverlay?.isTurning ?? false)
        }
        /// **Whether a drag that a held finger qualifies takes `landing`** — a handle drag
        /// (`assistedDragIsLive`) or a smart shape following the pen, the three things a finger beside the
        /// pen means more control of (`ModifierHold`). Not a finger that came down on a Move box together
        /// with its drag's own: the two are the canvas's (LASSO_MOVE.md §5.34).
        private func modifierDragTakesLanding(_ landing: ModifierHold.Landing) -> Bool {
            let vector = transformOverlay?.landsTogether(at: landing.time) == true
            let piece = floatingOverlay?.landsTogether(at: landing.time) == true
            let onBox = (vector && transformOverlay?.isOnBox(windowPoint: landing.point) == true)
                || (piece && floatingOverlay?.isOnBox(windowPoint: landing.point) == true)
            return ModifierHold.dragTakes(live: assistedDragIsLive || canvasManager.isShapeFollowingFinger,
                                          landsTogether: vector || piece, onBox: onBox)
        }

        /// A pair is about to move the view: a Move-box drag whose finger came down together with another
        /// gives way to the canvas gesture they are (LASSO_MOVE.md §5.34).
        private func moveDragsGiveWayToCanvasGestures() {
            transformOverlay?.giveWayIfCanvasGesture()
            floatingOverlay?.giveWayIfCanvasGesture()
        }
        /// Fingers already on the glass at the moment a shape started following the pen, against the
        /// window's count — so a *resting hand* cannot snap a shape nobody asked to snap. See
        /// `currentAccompanyingFingers()`.
        private var shapeFingers = JoinedTouches(baseline: 0)

        // Smart-shape overlay and detection state
        weak var shapeOverlay: ShapeOverlayView?
        /// The primed object as it is dragged out — see `handlePlacementPress`.
        weak var placementPreview: PlacementPreviewView?
        /// The live text editor. `ADD_TEXT.md` stage 1.
        weak var textOverlay: TextOverlayView?
        /// Its nine grips, in a sibling view above it. `ADD_TEXT.md` stage 4.
        weak var textTransformOverlay: TextTransformOverlayView?
        /// The text tool's placement tap. A fourth `TouchTypePressRecognizer`, not a fourth
        /// mechanism — see `setUpGestures`.
        weak var textTapRecognizer: TouchTypePressRecognizer?
        /// The placement tool's press-and-drag (TODO (149)) — a fifth `TouchTypePressRecognizer`, for
        /// the reasons the text tool's gives.
        weak var placementPressRecognizer: TouchTypePressRecognizer?
        /// True while the two-finger snap constraint is engaged. Owned here rather than by the
        /// overlay, since the engaging touches usually land on the canvas, not the overlay.
        private(set) var isShapeConstraintEngaged = false
        /// Debounces the snap so a quick two-finger tap-undo doesn't flash a snapped shape.
        private var shapeConstraintTimer: Timer?
        private static let shapeConstraintDelay: TimeInterval = 0.12
        /// Accumulated canvas-space stroke samples from the current stroke, for shape detection.
        private var shapeDetectionSamples: [VectorSample] = []
        /// Fixed-rate poll that asks `shapeHoldClock` whether the hold is done. The deadline does
        /// *not* live here — the clock owns it, measured on the pen's own timestamps, so this
        /// timer's firing time never enters the decision. See `ShapeHoldClock`.
        private var shapeHoldTimer: Timer?
        /// Owns the hold decision. Rebuilt at the start of every detection stroke.
        private var shapeHoldClock = ShapeHoldClock()
        private var shapeDetectionActive = false
        /// The stroke view that started the current detection stroke, to revert on shape found.
        private weak var shapeDetectionHost: LayerHostView?
        // Interactive-fill drag state, captured at press-down. The drag is sideways and adjusts Gap
        // Closing alone, relative to this baseline (`CanvasManager.fillDragGapClosing`).
        private var fillDragStartHost: CGPoint?
        private var fillDragStartGap: CGFloat = 0

        private var fitScale: CGFloat = 1
        private var baseCenter: CGPoint?

        /// The view of the canvas the artist has set, and what fingers are adding to it.
        private var navigation = CanvasViewNavigation()

        private var lastAppliedTransform: (scale: CGFloat, rotation: CGFloat, offset: CGSize)?

        /// Guards against reassigning the stroke view's tool settings on every SwiftUI re-render,
        /// including mid-stroke ones.
        private struct AppliedTool: Equatable {
            let tool: Tool
            let color: Color
            let profile: ToolProfile
            /// Must be in the cache key: without it, changing eraser mode leaves every other field
            /// equal and the guard silently does nothing.
            let vectorEraserMode: VectorEraserMode
            /// In the key for the same reason.
            let universalEraser: Bool
        }
        private var lastAppliedTool: [UUID: AppliedTool] = [:]
        private var lastOrderedLayerIDs: [UUID] = []

        init(canvasManager: CanvasManager) {
            self.canvasManager = canvasManager
        }

        // MARK: - Layer stack

        /// Whether the composite currently on screen already contains the canvas colour.
        ///
        /// **This is the "or it is applied twice" half of EFFECT_BACKDROP.md §6 step 3.** Once
        /// `full` and `below` carry the paper, a `paperView` still painting under them is a second
        /// copy of it. An opaque colour hides that completely — white over white is white — and a
        /// translucent one does not: two 50% sheets are 75%, and the artist's canvas quietly darkens
        /// the moment an effect layer engages the sandwich.
        ///
        /// **Gated on the composite being on screen**, which is not the first pass: `updateSandwich`'s "do not blank the hosts until the first
        /// composite has landed" trap returns early while the images are still being built, and
        /// hiding the paper in that window would flash the padding backdrop's grey across the canvas
        /// for the length of a rebuild. So `updateSandwich` sets this where it sets
        /// `sandwichPresentation`, and only after the images are actually installed.
        private var compositeCarriesThePaper = false

        /// The padding in whole canvas pixels — the paper's inset and the cover's, which are the same
        /// rect and so the same number.
        private var paddingInset: CGFloat { canvasManager.canvasPadding.rounded() }

        /// TODO (133) — shows the margin over the artwork's ink when the document asks for it
        /// (`isPaddingOnTop`, the default) and there is a margin to show. Fronted every pass the
        /// way `updateOnionSkin` fronts the ghost: a layer host added since the last pass sits above
        /// anything that was not.
        func updatePaddingCover() {
            guard let cover = paddingCoverView else { return }
            let inset = paddingInset
            let shown = canvasManager.isPaddingOnTop && inset > 0
            if cover.isHidden == shown { cover.isHidden = !shown }
            if cover.inset != inset { cover.inset = inset }
            if shown { cover.superview?.bringSubviewToFront(cover) }
        }

        func updatePaper() {
            guard let paperView else { return }
            paperView.backgroundColor = UIColor(canvasManager.canvasBackgroundColor)
            paperView.isHidden = !canvasManager.isCanvasBackgroundVisible || compositeCarriesThePaper
            // Inset the paper to the artwork rect; the grey backdrop shows through the margin.
            //
            // **Whole pixels, matching `RenderBackground.rect`.** The container's bounds are exactly
            // `canvasSize` (`hostBoundsDidChange`) and the composite is blitted into that same
            // container `.scaleToFill`, so one point here is one canvas pixel and the artwork rect
            // the compositor fills is this same integer inset. The two are shown in *alternation*,
            // never together (`isHidden` above), so a disagreement is not a double image — it is the
            // paper edge jumping by up to half a pixel the moment an adjustment layer engages the
            // sandwich. `CanvasManager+Fill` already spells the artwork rect this way; this is the
            // third consumer of the same rect and they now agree.
            //
            // Residual, and deliberately not chased: at 75%/50% the composite's inset is
            // `round(canvasPadding × scale) / scale`, up to a canvas pixel from this. At reduced
            // resolution the composite is magnified with `.linear` so its paper edge is soft anyway,
            // and `paperView` is hidden throughout.
            if let c = paperInsetConstraints {
                let p = paddingInset
                if c.top.constant != p { c.top.constant = p }
                if c.leading.constant != p { c.leading.constant = p }
                if c.bottom.constant != -p { c.bottom.constant = -p }
                if c.trailing.constant != -p { c.trailing.constant = -p }
            }
        }

        /// **The whole pass, timed as one row of a `PlaybackTrace` report.** The wrapper exists so
        /// that "what a frame flip spent inside this app" and "what it spent in Core Animation's
        /// commit" are two numbers rather than one — see `PlaybackTrace`, whose header explains why
        /// the second is the one that mattered on the device and was invisible on the Mac.
        func reconcileLayers() {
            PlaybackTrace.span(.reconcile) { reconcileLayersNow() }
        }

        private func reconcileLayersNow() {
            guard let container = containerView else { return }

            // Derived once per pass and threaded through: the ordering pass below has to know whether
            // the two sandwich views are in the stack, and `updateSandwich` needs the same tree for
            // its cache key. `renderTree` is O(layers × folders), the same order as the row generation
            // beside it, and deliberately not on the drawing path (§5.2).
            //
            // At `currentFrame` for the reason the value-layer swatch two hundred lines below already
            // gives: the frame is the argument a derivation asks for, and a live canvas pass is
            // always about the frame the playhead is on. Nothing in the tree varies with it yet.
            let tree = PlaybackTrace.span(.renderTree) {
                canvasManager.renderTree(atFrame: canvasManager.currentFrame)
            }

            // Derived once for the same reason, and used by both touch gates this function owns —
            // the active host's `isUserInteractionEnabled` and the catch-all recognizer's `isEnabled`.
            // They are two halves of one arrangement ("this touch is not the layer's; say why"), and
            // reading them off one value is what keeps them from drifting into the shapes
            // `CanvasTouchOwner`'s doc comment lists.
            let touch = canvasTouchInputs()

            let currentIDs = Set(canvasManager.layers.map(\.id))
            for (id, host) in layerHosts where !currentIDs.contains(id) {
                host.removeFromSuperview()
                layerHosts.removeValue(forKey: id)
                lastAppliedTool.removeValue(forKey: id)
            }

            for layer in canvasManager.layers where layerHosts[layer.id] == nil {
                let host = LayerHostView()
                host.strokeView.layerID = layer.id
                host.strokeView.canvasManager = canvasManager
                configure(host.strokeView.strokeRecognizer, forLayer: layer.id)
                host.strokeView.prepareStroke = { [weak self, weak host] frame in
                    guard let self, let host, let layerID = host.strokeView.layerID,
                          let index = self.canvasManager.layers.firstIndex(where: { $0.id == layerID })
                    else { return nil }
                    let waitingForTheRender = self.canvasManager.hasInteractiveStatePending
                    // A stroke of any tool may start while a Liquify lift computes, and lands after it (owner, Dec 6 for
                    // raster strokes, Dec 7 for vector-layer strokes and a second Liquify).
                    guard let settlement = self.canvasManager.prepareCanvasEdit(strokeBehindLift: true)
                    else { return nil }
                    let tree = self.canvasManager.renderTree(atFrame: frame)
                    var exposed = Set(self.canvasManager.layers.filter {
                        self.layerHosts[$0.id]?.isBlanked == false
                    }.map(\.id))
                    exposed.insert(layerID)
                    if let cut = self.livePicture?.cut.hostLayerIDs { exposed.formUnion(cut) }
                    let pictures: [UUID: HostSourcePictures]
                    switch self.prepareHostPictures(exposed, atFrame: frame, preparing: settlement.cels) {
                    case .success(let prepared): pictures = prepared
                    case .failure:
                        self.canvasManager.raise(.drawingSourceUnavailable)
                        return nil
                    }
                    let mask: CGImage?
                    switch self.resolveLiveMask(forLayerAt: index, atFrame: frame, preparing: settlement.cels) {
                    case .success(let prepared): mask = prepared
                    case .failure:
                        self.canvasManager.raise(.drawingSourceUnavailable)
                        return nil
                    }
                    let settle: () -> Bool = { [weak self] in
                        guard let self, settlement.commit() else { return false }
                        self.installHostPictures(pictures)
                        self.refreshAfterPreparedCanvasEdit(waitingForTheRender: waitingForTheRender)
                        return true
                    }
                    let begin: () -> Void = { [weak self, weak host] in
                        guard let self, let host else { return }
                        // The autosave waits for the lift — see CanvasManager.strokeIsLive.
                        self.canvasManager.strokeIsLive = true
                        // Drawing on a frame with no block spawns one, right here, before the stroke
                        // reaches for its content tier. `handleBegin` calls this and *then* reads
                        // `vectorCanvas`/`raster`, so attaching the new cel's tiers synchronously is
                        // what lets the very touch that created the block also draw into it — a
                        // deferred refresh would drop the first stroke on the floor.
                        self.attachSpawnedCelIfFrameIsEmpty(host: host)
                        // After the cel spawn, and conditional on there being a tier to stamp into:
                        // `StrokeCanvasView.handleBegin` returns without ever reaching `onStrokeEnded`
                        // when both tiers are nil (the eraser on a frame with no block is the reachable
                        // case, since `attachSpawnedCelIfFrameIsEmpty` excludes it), and a latch set
                        // before that check would never be cleared — leaving the canvas showing the
                        // mid-stroke approximation while idle.
                        self.sandwichStrokeBegan(host: host)
                        // After `sandwichStrokeBegan`, which latches the mid-stroke state this reads,
                        // and after the cel spawn, which is what decides whether there is a stroke at
                        // all. §6.4: resolved here, once, and static until lift.
                        self.liveMaskImage = mask
                        host.setContentMask(mask)
                        // Last, so it sees both the latch and the resolved mask. Without it the latch
                        // above is a variable nothing reads until some unrelated SwiftUI pass happens
                        // to come along — see `applySandwichPresentationNow`.
                        self.applySandwichPresentationNow()
                        self.startShapeDetection(host: host)
                    }
                    // A vector layer's eraser uses it only behind a lift (`StrokeCanvasView.erasingBehindLift`), and
                    // only the live picture: its own backdrop is the cel's display list.
                    let vectorSize = host.strokeView.raster == nil ? host.strokeView.vectorCanvas?.size : nil
                    let backdrop = host.strokeView.strokeTool == .eraser
                        ? self.eraserBackdrop(layerID: layerID,
                                              image: vectorSize == nil ? pictures[layerID]?.rasterImage : nil,
                                              size: host.strokeView.raster?.size ?? vectorSize) : nil
                    return (settle, begin, backdrop)
                }
                host.strokeView.onStrokeCancelled = { [weak self] in
                    guard let self else { return }
                    self.canvasManager.strokeIsLive = false
                    self.isSandwichStrokeLive = false
                    // The clear needs applying for the same reason the latch does, and a cancel is
                    // the case with no publish to rely on at all: it restores the pre-touch content,
                    // so nothing about the model has moved for SwiftUI to notice. The key is back
                    // where the cached images were built, so this snaps straight to `full`.
                    self.applySandwichPresentationNow()
                    self.cancelShapeDetection()
                    // A cancel has to release a following shape for the same reason a lift does, or
                    // the shape is stranded: `shapeFingerDown` stays true, `isShapeInAdjustableState`
                    // stays false, and `updateShapeOverlay` therefore draws the outline with **no
                    // handles** and no interaction — a pending shape the artist can see and cannot
                    // touch, with no gesture left that would ever release it. `StrokeCanvasView`'s
                    // three cancel paths currently route a shape-following touch to `onStrokeEnded`
                    // instead, so this is unreachable today; it is here because the two booleans live
                    // on different objects (`shapeFollowingTouch` on the stroke view,
                    // `shapeFingerDown` on the manager) and only one of the two exits was covered.
                    if self.canvasManager.shapeGestureActive {
                        self.canvasManager.endInteractiveShape()
                        self.updateShapeOverlay()
                    }
                    // The cancel path discards whatever the stroke had painted, by design (see
                    // `StrokeCanvasView.handleCancel`) — which from the artist's chair is "my stroke
                    // vanished". Nothing named it in a recording before this line.
                    ActionRecorder.ifRecording {
                        $0.note("stroke cancelled — partial stroke discarded, no undo step")
                    }
                    self.canvasManager.refreshUndoRedoState()
                }
                host.strokeView.onStrokeMoved = { [weak self, weak host] sample, penTime in
                    guard let self else { return }
                    if self.canvasManager.isShapeFollowingFinger {
                        // For lines, just move the endpoint. For rects & ovals, the finger angle
                        // sets rotation and the distance sets a uniform scale from centre — see
                        // `ShapeGeometry.following(_:from:)`.
                        let point = sample.point
                        if case .line? = self.canvasManager.activeShape?.kind {
                            self.canvasManager.updateInteractiveShape(endPoint: point)
                        } else if let shape = self.canvasManager.activeShape {
                            let frame = self.shapeFollowFrame ?? shape.followFrame(startingAt: point)
                            self.shapeFollowFrame = frame
                            self.applyShapeDrag(shape.following(point, from: frame))
                        }
                    } else {
                        self.handleStrokeMoved(sample, penTime: penTime, host: host)
                    }
                }
                host.strokeView.presenter = presenter
                host.onWindowShown = { [weak self] in self?.takeDownTheBakeOnceTheLiveHostsDraw() }
                host.strokeView.onRenderSettled = { [weak self] in self?.settlePresentation() }
                host.strokeView.onBaseHoleChanged = { [weak host] hole in
                    host?.setBackingReplacementHole(hole)
                }
                host.strokeView.onDisplayInkChanged = { [weak self] in self?.requestStreamDisplay() }
                host.strokeView.onLiveInkChanged = { [weak self] image, rect, alpha in
                    self?.updateTimingInk(image: image, rect: rect, alpha: alpha)
                }
                host.strokeView.onLiveGuide = { [weak self] points in
                    guard let self else { return }
                    self.liveGuidePoints = points
                    self.updateGuideOverlay()
                }
                host.strokeView.onStrokeEnded = { [weak self, weak host] in
                    guard let self else { return }
                    // Before the shape-following early return below: every path out of this closure
                    // is a lift, and a lift is what unfreezes the sandwich's cache key (see
                    // `makeSandwichKey`) so the canvas snaps back to the exact composite.
                    self.isSandwichStrokeLive = false
                    self.canvasManager.strokeIsLive = false
                    self.canvasManager.refreshUndoRedoState()
                    self.cancelShapeDetection()
                    // If the shape was being followed, lift transitions it to adjustable state; no
                    // stroke was committed (it was reverted), so skip the normal stroke-end path.
                    if self.canvasManager.shapeGestureActive {
                        self.canvasManager.endInteractiveShape()
                        self.updateShapeOverlay()
                        return
                    }
                    // `displayedCelIndex`, not `activeCelIndex`: under a Repeat layer the stroke
                    // landed in the *source* frame's cel (TRANSFORM_LAYER.md §5.5, ruling 13), and
                    // this is the call that dirties and bakes it — asked at the playhead's own frame
                    // it would find no cel and the lift would raise nothing, CLAUDE.md's silent
                    // stroke-lift trap by a new door.
                    guard let host, let layerID = host.strokeView.layerID,
                          let layerIndex = self.canvasManager.layers.firstIndex(where: { $0.id == layerID }),
                          let celIndex = self.canvasManager.displayedCelIndex(inLayer: layerIndex, atFrame: self.canvasManager.currentFrame) else { return }
                    self.canvasManager.strokeEnded(layerIndex: layerIndex, celIndex: celIndex)
                    self.updateShapeOverlay()
                }

                // **Born blanked** (SCHEDULER_DESIGN.md §6 S5): a layer is drawn by the merged pictures,
                // and its host draws itself only while it is in the live run (`updateSandwich`).
                host.setBlanked(true)
                host.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(host)
                NSLayoutConstraint.activate([
                    host.topAnchor.constraint(equalTo: container.topAnchor),
                    host.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                    host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    host.trailingAnchor.constraint(equalTo: container.trailingAnchor)
                ])
                layerHosts[layer.id] = host
            }

            let orderedIDs = canvasManager.layers.map(\.id)
            if orderedIDs != lastOrderedLayerIDs {
                // `below < hosts < above`, which is §5.2's sandwich in z-order. The ghost is not in
                // this list any more and that is TODO (40): it sits above every one of these, under
                // both placements, and `updateOnionSkin` — which runs immediately after this — is
                // its single owner. Everything else the old pass guaranteed still holds: the chrome
                // overlays re-front themselves later in `updateUIView`, so they end up above the
                // ghost. `updateFloatingOverlay`'s Move case inserts the overlay *below* a specific
                // host, which still lands it between the two sandwich views — correctly, since the
                // layers above the Move source are inside `above`.
                if let sandwichBelowView { container.bringSubviewToFront(sandwichBelowView) }
                if let belowHalfView { container.bringSubviewToFront(belowHalfView) }
                for layer in canvasManager.layers {
                    if let host = layerHosts[layer.id] {
                        container.bringSubviewToFront(host)
                    }
                }
                // A transform edit's middle bands, between the hosts (all blanked while they show)
                // and the upper view — `showMovingBands` inserts each new one there too.
                for view in bandViews { container.bringSubviewToFront(view) }
                if let aboveHalfView { container.bringSubviewToFront(aboveHalfView) }
                if let bakedFrameView { container.bringSubviewToFront(bakedFrameView) }
                keepInkOverTheBakeLifted()
                lastOrderedLayerIDs = orderedIDs
            }

            // **The per-layer sweep, extracted so it can be one row of a `PlaybackTrace`
            // report.** It runs once per layer on every SwiftUI pass and ends in
            // `refreshDisplayIfStale`, which is where a deferred vector re-render is kicked from,
            // so it is the row that answers *"does an edit cost more when the document has more
            // layers in it"* — half of the owner's own bar for TODO (56).
            PlaybackTrace.span(.layerHostRows, value: canvasManager.layers.count) {
                reconcileLayerRows(touch: touch)
            }

            // **RENDER.md §3.6's dirty sweep, at this pass's cadence and not on a hook** — see
            // `CanvasManager.syncFrameBake`, which carries the argument for why the pass *is* the
            // right clock. Before `updateSandwich`, so that a frame the baker already holds is asked
            // for after the sweep has had its say about whether it is still current.
            PlaybackTrace.span(.syncBake) { syncFrameBake() }
            // STREAM.md §5.3, on the same clock and for the same reason: the pass is when the set
            // of stream elements in the document may have changed. Nothing per tick goes through
            // here — see `ScreenStreamCoordinator` for the direct repaint the tick takes instead.
            syncStreamCoordinator()

            // After the per-layer loop, which owns `isHidden`/`alpha`/interaction — the sandwich's
            // blanking is a `layer.mask` and rides on top of all three (see `LayerHostView.setBlanked`).
            PlaybackTrace.span(.updateSandwich) { updateSandwich(tree: tree) }

            // Enable the catch-all gesture when no layers exist, the active layer is hidden — by its
            // own switch or by a group's gating it (§4.1), either reads as "hidden" here — or the
            // active layer has no drawing surface at all (`.value`), which `shouldInteract` above
            // has just as deliberately declined interaction for.
            //
            // The three cases are `CanvasTouchInputs.catchAllIsEnabled`, so this gate and
            // `shouldInteract` are now two readings of one value rather than two spellings that have
            // to be kept agreeing. **One state answers differently from the hand-spelled version it
            // replaces**: layers present but `currentLayerIndex` out of range used to fall to a bare
            // `else { false }`, and reads as "no active layer" here. `deleteLayer` is the only writer
            // that can park the index, it parks it at -1 only when the last layer goes (so
            // `layers.isEmpty` and both answers are `true`), and it clamps every other case — so the
            // difference is unreachable, and it is the reading the other thirteen gates already take.
            let needsCatch = touch.catchAllIsEnabled
            if catchAllTapRecognizer?.isEnabled != needsCatch {
                catchAllTapRecognizer?.isEnabled = needsCatch
            }

            // **Last, and on every pass, because the counts on that label move without anything
            // else about the canvas changing.** It used to be published only from the presentation's
            // `didSet`, `mintSandwichRebuild` and the two transform paths — so on a document that
            // never engages the compositor it was written *once*, and `rasterizes:` then read the
            // same stale number however many frames the artist stepped. An XCUITest comparing it
            // either side of an action would have compared one value with itself and passed
            // whatever the app did, which is the shape CLAUDE.md's "a green assertion is only as
            // good as its two operands" section is about. The write is guarded by a string compare;
            // see `publishCanvasState`.
            publishCanvasState()
        }

        /// Every picture needed for one host, retained together until the complete frame installs.
        private struct HostSourcePictures {
            let celID: UUID?
            let raster: RasterLayerTexture?
            let baked: RasterSource?
            let bakedImage: UIImage?
            let rasterImage: UIImage?
        }

        /// Admit every source that will be exposed before changing a host. Images in this value
        /// retain their provider leases through the complete install; a failed frame replaces none.
        private func prepareHostPictures(_ ids: Set<UUID>, atFrame frame: Int? = nil,
                                         preparing cels: [UUID: Cel] = [:])
            -> Result<[UUID: HostSourcePictures], RasterResidency.Failure> {
            let frame = frame ?? canvasManager.currentFrame
            let shownFrames = canvasManager.displayedFrames(atFrame: frame)
            var pictures: [UUID: HostSourcePictures] = [:]
            do {
                for (index, layer) in canvasManager.layers.enumerated()
                where ids.contains(layer.id) && canvasManager.isLayerEffectivelyVisible(index) {
                    let at = canvasManager.activeCelIndex(inLayer: index,
                        atFrame: shownFrames[index] ?? frame)
                    let cel = at.map { cels[layer.cels[$0].id] ?? layer.cels[$0] }
                    let baked = isFloatingMoveSource(layerIndex: index, celIndex: at)
                        ? bakedSourceToDisplay(layerIndex: index, celIndex: at) : cel?.bakedImage
                    let host = layerHosts[layer.id]
                    let bakedImage: UIImage?
                    if let host, host.displayedBakedSource === baked {
                        bakedImage = host.bakedImageView.image
                    } else { bakedImage = try baked?.resolveImage().get() }
                    let rasterImage: UIImage?
                    if isFloatingMoveSource(layerIndex: index, celIndex: at) || cel?.vector != nil {
                        rasterImage = nil
                    } else if let installed = host?.strokeView.retainedRasterPicture(ifCurrent: cel?.raster) {
                        rasterImage = installed.image
                    } else { rasterImage = try cel?.raster.renderIfNonEmpty().get() }
                    // A spanning Move's raster cel (TODO 15) is rewritten by each landing while its host
                    // shows hole + piece: bind no raster meanwhile, so the landed one is drawn fresh
                    // when the host shows it — never a blank picture recorded as that raster's.
                    let spanned = cel.map { canvasManager.rasterMoveShown(celID: $0.id) != nil } ?? false
                    pictures[layer.id] = HostSourcePictures(celID: cel?.id, raster: spanned ? nil : cel?.raster,
                        baked: baked, bakedImage: bakedImage, rasterImage: rasterImage)
                }
                return .success(pictures)
            } catch { return .failure(error) }
        }

        private func installHostPictures(_ pictures: [UUID: HostSourcePictures]) {
            for (id, picture) in pictures {
                guard let host = layerHosts[id] else { continue }
                installHostPicture(picture, on: host, layerID: id)
            }
        }

        /// Staging clones vector geometry privately. After settlement the host must edit the
        /// actual document owner, while installing the exact source images already admitted.
        private func installHostPicture(_ picture: HostSourcePictures, on host: LayerHostView, layerID: UUID) {
            let vector = canvasManager.layers.first(where: { $0.id == layerID })?
                .cels.first(where: { $0.id == picture.celID })?.vector
            host.installBaked(source: picture.baked, image: picture.bakedImage)
            host.strokeView.installContent(raster: picture.raster, vector: vector, rasterImage: picture.rasterImage)
        }

        private func reconcileLayerRows(touch: CanvasTouchInputs) {
            // §5.5's source frames, once for the whole loop: under a Repeat layer a host shows —
            // and a stroke lands in — the cel of the frame the layer is *showing*, not the
            // playhead's. Empty for every document with no Repeat layer, after one array scan.
            let shownFrames = canvasManager.displayedFrames(atFrame: canvasManager.currentFrame)
            let exposed = Set(canvasManager.layers.filter { layerHosts[$0.id]?.isBlanked == false }.map(\.id))
            let pictures: [UUID: HostSourcePictures]
            switch prepareHostPictures(exposed) {
            case .success(let prepared): pictures = prepared
            case .failure: canvasManager.raise(.drawingSourceUnavailable); return
            }
            for (index, layer) in canvasManager.layers.enumerated() {
                guard let host = layerHosts[layer.id] else { continue }
                if host.strokeView.pencilOnlyDrawing != canvasManager.pencilOnlyDrawing {
                    host.strokeView.pencilOnlyDrawing = canvasManager.pencilOnlyDrawing
                }
                // `layer.isVisible`/`.opacity` are the layer's own switches; whether it actually
                // reaches the canvas also folds in every enclosing group's (§4.1) — Core Animation
                // gets one flat sibling per layer, so these are where that folding has to happen
                // for the live canvas. See `isLayerEffectivelyVisible`/`effectiveOpacity`'s doc
                // comments — the latter is a documented approximation, not exact group opacity.
                let effectivelyVisible = canvasManager.isLayerEffectivelyVisible(index)
                if !effectivelyVisible, !host.isHidden { host.isHidden = true }
                let celIdx = canvasManager.activeCelIndex(inLayer: index,
                                                          atFrame: shownFrames[index] ?? canvasManager.currentFrame)
                if let prepared = pictures[layer.id] {
                    installHostPicture(prepared, on: host, layerID: layer.id)
                } else {
                    host.installBaked(source: nil, image: nil)
                    host.strokeView.bindContent(raster: celIdx.map { layer.cels[$0].raster },
                                                vector: celIdx.flatMap { layer.cels[$0].vector })
                }
                if host.isHidden != !effectivelyVisible { host.isHidden = !effectivelyVisible }
                // §6.5: while a mask-edit session is open, everything that isn't a legal source for
                // it dims — folded in here rather than as a separate overlay, since this is already
                // where every other per-layer canvas approximation (group opacity, visibility) gets
                // combined into the one number Core Animation takes. And the value layer's colour —
                // both in `showAlphaAndFill`, which an Opacity or colour tick runs alone.
                showAlphaAndFill(on: host, ofLayerAt: index, celIndex: celIdx)

                if let celIdx { host.strokeView.observeCelContent(canvasManager.layers[index].cels[celIdx]) }

                // While this cel's content is floating (lifted into a Move piece), its live strokes
                // are hidden so the content doesn't render twice. While the piece is set down only the
                // cel's own picture is: a stroke drawn meanwhile shows at once (`MoveSetDown`).
                let isFloatingSource = isFloatingMoveSource(layerIndex: index, celIndex: celIdx)
                let settingDown = isFloatingSource && canvasManager.moveSetDown != nil
                if host.strokeView.isHidden != (isFloatingSource && !settingDown) {
                    host.strokeView.isHidden = isFloatingSource && !settingDown
                }
                host.strokeView.baseIsHidden = settingDown
                if !isFloatingSource { host.strokeView.refreshDisplayIfStale() }
                let hostCelID = celIdx.map { canvasManager.layers[index].cels[$0].id }
                showLiveFill(on: host, layerID: layer.id, celID: hostCelID)
                showLiveCelContentEdit(on: host, layerID: layer.id, celID: hostCelID)
                // Disabling only strokeView.isUserInteractionEnabled isn't enough: each LayerHostView
                // fully covers the container, so an inactive host still swallows touches via UIView's
                // default hitTest, blocking an active layer underneath. Disabling the host itself
                // lets hit-testing fall through. Select/Move also disable drawing while engaged.
                //
                // Deliberately *not* gated on `celIdx != nil` any more: the active layer stays
                // drawable on a frame no block covers, and the first stroke spawns the block (see
                // `attachSpawnedCelIfFrameIsEmpty`). Gating it here was the outer half of the
                // blank-frame bug — the touch never even reached the stroke view to be acted on.
                // `.compositing` and `.value` excluded too: neither holds pixels for a stroke to land
                // in (`addEffectLayer`'s and `addValueLayer`'s docs), so their hosts decline
                // interaction the same way a vector layer mid-transform does, and the catch-all below
                // takes the touch instead.
                //
                // **The tool clause asks the tool rather than listing tools.** It read
                // `selectedTool != .fill`, and that hand-maintained exclusion is exactly what the
                // eyedropper fell through: the tool shipped, the list did not grow, so the host
                // stayed interactive with the eyedropper selected and the picking touch started a
                // brush stroke alongside the pick (owner, 2026-08-17). `Tool.paintsOnCanvas` is an
                // exhaustive switch with no `default:`, so the next tool added has to answer.
                //
                // The six clauses that follow "is this the active layer" are
                // `CanvasTouchInputs.activeHostIsInteractive`, which every other gate that needs
                // them reads too.
                let shouldInteract = (index == canvasManager.currentLayerIndex)
                    && touch.activeHostIsInteractive
                if host.isUserInteractionEnabled != shouldInteract {
                    host.isUserInteractionEnabled = shouldInteract
                }
                if host.strokeView.isUserInteractionEnabled != shouldInteract {
                    host.strokeView.isUserInteractionEnabled = shouldInteract
                }
            }
        }

        // MARK: - §5.2's sandwich — two merged pictures, always (SCHEDULER_DESIGN.md §6 S5)
        //
        // The canvas is never a row of layers each drawing itself. Every document is drawn by the
        // compositor, in two states over pictures from two producers:
        //
        //   at rest      the **baked frame**, through the window surfaces, every host blanked. One
        //                picture, exact for every mode and every nesting, byte-identical to the
        //                thumbnail, composited by `FrameBaker` on its own queue and read back off disk.
        //                A frame that is not baked yet is a miss, and a miss leaves the previous picture
        //                up (§2.10) — or, where the pair below is current, shows that instead.
        //   live         `composite(below)` | the live hosts | `composite(above)` — the active layer and
        //                whatever `liveHostRun` names — or, where a layer above blends or grades, one
        //                composite of everything but the live hosts with them drawn over it
        //                (`LivePairCut.overHost`). Kept warm at rest, so a stroke's first touch is an
        //                image swap.
        //
        // So the layer pictures the canvas holds are three at any layer count: the two merged halves
        // and the active layer's own. The mid-stroke picture is an approximation, deliberately: the
        // active layer's own mode degrades to normal because Core Animation is what draws that view
        // (`SandwichLogicTests` pins the deltas); a layer *above* that blends sends the hosts over one
        // exact picture of the rest instead (TODO (160)). Lift is what snaps it back to the baked frame.
        //
        // The halves are built here, by `mintSandwichRebuild`: a different product from the bake — cut
        // at the active leaf, wanted *now* on the artist's own gesture, never stored. What they must
        // share with the bake is a **size**, because `PixelOps.rasterize`'s memo is keyed on it;
        // `FrameBaker.recipe` is where that is arranged and argued.

        /// Which picture the canvas is showing right now (`SandwichPresentation`, chosen by its
        /// `next`) — and, since RENDER.md stage 4d, whether the bake for this frame has landed:
        /// `rest` is reached only when `sandwichFullKey` names the frame the artist is on, so an
        /// XCUITest reading "stroke" or "live" long after the canvas went quiet is reading a bake
        /// that never arrived.
        ///
        /// Published on `canvas.host` for the same reason `LayerStackCell` carries its markers: which
        /// of two rendering paths the canvas is on is not otherwise visible to an XCUITest, and "the
        /// picture happens to look the same either way" is exactly what the containment test has to
        /// be able to tell apart. On the *label* rather than the value because `CanvasHostView`
        /// already computes `accessibilityValue` as the vector gesture trace `VectorEraserUITests`
        /// reads, and a canvas has no user-facing label to collide with. `canvas.host` is an
        /// accessibility element in its own right, which hides any descendant from the tree, so a 1×1
        /// marker view of the kind the layer panel uses could not be found inside it.
        private var sandwichPresentation: SandwichPresentation = .rest {
            didSet {
                if sandwichPresentation == .midStroke, oldValue != .midStroke { midStrokeEntryCount += 1 }
                if sandwichPresentation == .rest, oldValue != .rest, sandwichKey != nil, sandwichFullKey != sandwichKey {
                    olderBakeEntryCount += 1
                }
                publishCanvasState()
            }
        }

        /// Publishes the Coordinator's own state on `canvas.host`'s accessibility label, for the same
        /// reason `SandwichPresentation` documents above: none of it is otherwise visible to an
        /// XCUITest. Space-separated fields, read by prefix —
        ///
        ///     sandwich:<rest|live|moving|stroke> entries:<n> rebuilds:<n> moves:<n> layers:<n>,<MiB>
        ///     rasterizes:<n>
        ///     shape:<none|following|adjustable> xform:<scale>,<rotation>,<dx>,<dy>
        ///     text:<none|box|editing> movebox:<none|x,y,w,h> readout:<none|23.72°>
        ///
        /// — read by `LayerUITests` (the first two), `BakeWiringUITests` and `PlaybackBakeUITests`
        /// (the three counts), `CanvasTransformFreezeUITests` (the rest) and `ImageMoveBoxUITests`
        /// (`movebox`).
        ///
        /// **`movebox` is the Move box as it is *drawn*, which nothing else exposes.**
        /// `ObjectTransformOverlayView` is `CALayer`s inside the host, so a test could see the ink a
        /// float carries and never the rectangle round it. The four numbers are that rectangle's
        /// axis-aligned hull in the host's own unit square — the units `inkProbe` reads the canvas
        /// in, so the two compare directly. It is refreshed whenever `updateTransformOverlay` runs
        /// and not per touch-move, so it describes the box at rest or at a drag's end.
        ///
        /// **The three counts are the three canvas-sized costs a frame can carry**, and they are
        /// separate because each was found on its own and none of them implies the others:
        /// `derived:` is a posed or interpolated picture (TODO 53), `rebuilds:` is a sandwich
        /// composite, and `rasterizes:` is a cel's own committed render — the one playback was
        /// actually spending, and the one no per-canvas counter could be read for from here.
        ///
        /// **`text` is here because `canvas.textEditor` cannot be queried, and a test that assumed it
        /// could passed while placing nothing.** `TextOverlayView`'s `UITextView` carries that
        /// identifier, but it is a descendant of `canvas.host`, and `canvas.host` is an accessibility
        /// element in its own right — which hides its whole subtree, exactly as the paragraph above
        /// says of a 1×1 marker view. So a text session is invisible to XCUITest by the same
        /// mechanism as everything else on this label, and it belongs on the same label. It
        /// distinguishes `box` from `editing` rather than collapsing to a bool for the reason `shape`
        /// splits `following` from `adjustable`: the owner's freeze report is specifically about
        /// being *"in the edit text keyboard menu"*, so whether the editor holds first responder is
        /// part of the state under test and not a detail.
        /// `xform` carries the *effective* transform, committed plus whatever a gesture is
        /// contributing live, so "a two-finger gesture moved the canvas" is a value comparison
        /// across the gesture rather than something only `container.transform` knows.
        ///
        /// `shape` is here because "did that gesture bake my shape?" and "is the shape stuck?" are
        /// both invisible otherwise — the overlay draws `CALayer`s, which carry no accessibility
        /// identity at all, so a test could see the ink a shape *became* but never the pending shape
        /// itself. It distinguishes `following` (pen still down) from `adjustable` (pen lifted,
        /// handles live) rather than collapsing to a bool, because a shape left in `following` with
        /// no pen on the glass is a stranded state, and telling the two apart is the whole diagnosis.
        fileprivate func publishCanvasState() {
            let scale = fitScale * navigation.scale
            // The one place the canvas's screen scale leaves this coordinator. Every transform pass
            // already lands here — including the ones `applyTransform`'s identity guard skips, which
            // is the reason this method is called above it — so the stamp preview tracks a pinch made
            // with the other hand while a slider is held. `record` is silent unless a preview is
            // actually up; see `CanvasDisplayScale` for why that matters on a path that runs inside
            // `updateUIView`.
            canvasManager.canvasDisplayScale.record(scale)
            let rotation = navigation.rotation
            let dx = navigation.offset.width
            let dy = navigation.offset.height
            let shapeState: String
            if canvasManager.isShapeFollowingFinger { shapeState = "following" }
            else if canvasManager.isShapeInAdjustableState { shapeState = "adjustable" }
            else { shapeState = "none" }
            let textState: String
            if !canvasManager.textGestureActive { textState = "none" }
            else if canvasManager.textIsFocused { textState = "editing" }
            else { textState = "box" }
            let state = "sandwich:\(sandwichPresentation.rawValue)"
                + " entries:\(midStrokeEntryCount)"
                + " older:\(olderBakeEntryCount)"
                + " rebuilds:\(sandwichRebuildCount)"
                + " moves:\(liveMoveCount)"
                // Strokes drawn over the bake for want of a pair, and why the last one could not be.
                + " inkOver:\(inkOverTheBakeCount),\(inkOverTheBakeRefusal),\(inkOverTheBakeRelifts)"
                // **The bake of what the canvas holds now is the picture on screen** — what `sandwich:rest`
                // stopped meaning when S5 made every document rest on the bake: rest is reached at once,
                // over the previous whole picture, and this turns 1 when this key's bake is drawn.
                + " baked:\(sandwichKey != nil && bakedFrameShownKey == sandwichKey ? 1 : 0)"
                // What is under the canvas's pictures: the frame the bake surface shows, whether the
                // reduced whole frame is under it, and whether a composite is said to carry the paper.
                + " surf:\(wholeShowsFrame.map(String.init) ?? "-"),\(sandwichBelowView?.image == nil ? 0 : 1),\(compositeCarriesThePaper ? 1 : 0),\(sandwichFullKey == sandwichKey ? 1 : 0),\(bakedFrameShownKey == sandwichKey ? 1 : 0),\(sandwichFullLevel.map { "\($0)" } ?? "-"),\(sandwichFullFrame.map(String.init) ?? "-"),\(awaitingHalves ? 1 : 0)\(halvesAreReady ? 1 : 0)\(presenter.isHolding ? 1 : 0)\(vectorFloatLatchInFlight ? 1 : 0)"
                // **The layer pictures the canvas holds** (SCHEDULER_DESIGN.md §6 S5's gate: ≤ 3 at rest
                // at any layer count) — see `layerPictureCensus`.
                + " layers:\(layerPictureCensus())"
                + " passes:\(passCount)"
                // **How many whole frames of a hold have landed** (TODO (179)) — a grade's, a channel's
                // or a flat colour's preview, which reaches the screen through a surface rather than a
                // pass, so a test that cannot look during its synchronous drag reads this after it.
                + " held:\(heldFrameCount)"
                // **Whether the live pair is held, or was taken by the budget for the bake** (TODO (18)
                // item 5) — the state a touch-down must survive without a vanished layer or a flash.
                + " pair:\(livePicture != nil ? "held" : pairWaitsForTheBake ? "taken" : "none")"
                // **How many pictures of an in-between under an interpolation drag have landed** (TODO
                // (179)), drawn off the main thread into its host's surface, across drags.
                + " heldInbetweens:\(StrokeCanvasView.heldDerivationCount)"
                // **What draws the whole frame, and at how many pixels** — the held frame while it is up
                // (half its size a side on a big scene, `DragPreviewDetail`), the bake at rest. A test
                // reads it straight after a lift to see the detail the finger was shown, and after the
                // bake to see the detail the lift landed (TODO (179)).
                + " picture:\(wholeFramePicture())"
                // **The third cost of a frame, and the one playback was actually spending.**
                // `derived:` counts posed and interpolated pictures and `rebuilds:` counts sandwich
                // composites; neither sees the cel's *own* committed render, which is what a layer
                // host asks for every time `reconcileLayers` hands it a new cel — one canvas-sized
                // walk per layer per flip, 67.1 MB at 4096². Process-wide rather than per document
                // because a flip is over before anything could enumerate the cels; monotonic, so a
                // test reads it either side of the thing it is timing. One atomic-ish load per pass.
                + " rasterizes:\(VectorCanvas.totalRasterizations)"
                // `rasterizes:` by whose walk, read at one instant: all, the pair's rebuilds started and
                // completed, the bake's, and the pair walks started between the last step and its frame on
                // screen (TODO (18)).
                + { let t = VectorCanvas.walkTally
                    return " walks:\(t.total),\(t.pairStarted),\(t.pairCompleted),\(t.bake),\(FrameStepCensus.pairWalksBeforeShownField)" }()
                // Pair rebuilds a step cancelled, and pairs of a frame already left that landed anyway.
                + " pairStale:\(pairRebuildsCancelled),\(pairRebuildsRunStale)"
                // Bands taken from the pair held (`LivePairRepair`): reused, repaired, composited whole.
                + { let c = LivePairRepair.counts; return " rp:\(c.reused),\(c.repaired),\(c.whole)" }()
                // **Why the bake is still over a live pair** (`takeDownTheBakeOnceTheLiveHostsDraw`): `down`, or
                // `g` + its four guards as 0/1, or `h` + each host not ready, `<layer index>:<pictureReadyWhy>`.
                + " tdb:\(takeDownBlock)"
                // **What the colour picker has evaluated** (TODO (183)) — ticks of a drag, panel bodies
                // and the Recent / palette sections, process-wide and monotonic like `rasterizes:`. The
                // sections moving at all across a drag is the picker rebuilding what a tick must not.
                + " pickerTicks:\(ColorPickerPasses.ticks)"
                + " pickerPanel:\(ColorPickerPasses.panel)"
                + " pickerSections:\(ColorPickerPasses.sections)"
                + " shape:\(shapeState)"
                // **How many pictures of a pending shape's ink have landed** (TODO (179)), across
                // shapes — drawn off the main thread into a surface, not through a pass, so a test reads
                // after its synchronous drag how often the preview kept up with it.
                + " shapeDraws:\(shapeOverlay?.previewDrawCount ?? 0)"
                + String(format: " xform:%.4f,%.4f,%.2f,%.2f", scale, rotation, dx, dy)
                + " text:\(textState)"
                // **How many glyph bitmaps of the text box have landed** (TODO (179)) — laid out off the
                // main thread, so a test reads after its synchronous drag how often the box kept up.
                + " glyphs:\(textOverlay?.glyphRenderCount ?? 0)"
                + " movebox:\(moveBoxHull())"
                // **Puppet's pins on the glass** (TODO 12): `none` with no session open, else the pins'
                // centres in the host's unit square, `x,y` joined by `;` (empty when every pin is gone).
                + " pins:\(puppetPinsInHost())"
                // **The marching ants as drawn** — a Puppet bend carries them (PUPPET_WARP.md §5).
                + " ants:\(antsHull())"
                + " textbox:\(textBoxHull())"
                // **The angle readout as it is drawn** (TODO (151)): the pill's own text, `none`
                // while it is hidden — the host hides the pill from XCUITest like every descendant.
                + " readout:\(handleAssist.readout?.text ?? "none")"
                + " readoutbox:\(rotationReadoutBox())"
                + " step:\(FrameStepCensus.field) zoom:\(FrameStepCensus.zoomField)"
                // **How many whole sets the presenter has put up** (SCHEDULER.md rule 10), and the
                // scheduler's late answers (rule 8) — both monotonic.
                + " presented:\(presenter.setsPresented)"
                + " draws:\(WindowSurfaceView.presentedTotal)"
                + " r1late:\(Scheduler.shared.stats.lateAnswers)"
                + " r1lateBy:\(Scheduler.shared.stats.lateField)"
                // Each kind's last late answer, `name=waitedMs/ranMs/landedMs` — whether its time went to the wait,
                // the work or main's turn to land it.
                + " r1lateLast:\(Scheduler.shared.stats.lastLateField)"
                // The last answer to land, `name,waitedMs,ranMs` (spaces as underscores) — what a timed
                // edit reads to say where its time went (TODO 190).
                + " r1last:\(Scheduler.shared.stats.lastAnswerField)"
                // **The last Liquify stroke's live pictures** (`StrokeCanvasView.lastLiquifyCadence`): when each
                // reached the screen after touch-down, then the lift, in ms — the cadence a UI test times.
                + " lqshown:\(StrokeCanvasView.lastLiquifyCadence)"
                // **Fill taps queued behind a fill still drawing** (owner ruling, Nov 26) — monotonic.
                + " fillsQueued:\(canvasManager.fillsQueued)"
                // **Canvas-sized mask work done on the main thread** (TODO (18), rule 1) — monotonic.
                + " maskMain:\(MaskResolver.mainThreadWork)"
                + " maskMainAt:\(MaskResolver.mainThreadWorkSite)"
                + " notices:\(canvasManager.noticesField)"
                // **The open lasso's size** (TODO (184)): how many points the Freehand lasso holds, or
                // `none` — the host hides the overlay's layers from XCUITest like every descendant.
                + " lasso:\(canvasManager.openLasso.map { String($0.points.count) } ?? "none")"
                // **The 3D session** (FIGURE_3D.md §10 A2): `none`, or `live` with `look` while the free view is not
                // the shot and `shown` while its picture is on the host; then the active 3D layer's shot yaw and
                // pitch (`-` on any other layer) — what a UI test reads to say the shot moved and came back.
                + " scene3D:\(scene3DField())"
                + " s3tap:\(scene3DTouch?.isUserInteractionEnabled == true ? 1 : 0),\(canvasManager.scene3DTapTrail.taps),\(canvasManager.scene3DTapTrail.last)"
                // **The joint dots as drawn** (FIGURE_3D.md §5.3, A3): `joint@x:y` in window points, `;`-separated
                // — the drawn place a UI test reads to say a hand moved and a pinned foot stayed — or `none`.
                + " s3dots:\(scene3DDotsField())"
                // **What the render server holds for this window** — `-uiTestContentsCensus` only.
                + (LayerContentsCensus.shared.map { " " + $0.field } ?? "")
                // **What the undo stack retains** — bytes its steps hold and how many steps, with the census.
                + (LayerContentsCensus.shared == nil ? "" : " undo:\(canvasManager.history.currentCost),\(canvasManager.history.undoStack.count)")
                + (InkContinuityProbe.isOn ? " ink:" + InkContinuityProbe.field : "")
            // **Compared before it is written, because this now runs on every pass.** Building the
            // string is a handful of interpolations against a `renderTree` derivation and a
            // whole-tree `==` on the same line, so it is free; assigning an accessibility label is
            // not necessarily, and a canvas at rest has a great many passes that change nothing.
            if let census = LayerContentsCensus.shared, let hostView {
                census.attach(to: hostView.window)
                census.onChange = { [weak self] in self?.publishCanvasState() }
            }
            if InkContinuityProbe.isOn { InkContinuityProbe.onChange = { [weak self] in self?.publishCanvasState() } }
            guard let hostView, state != lastPublishedCanvasState else { return }
            lastPublishedCanvasState = state
            hostView.accessibilityLabel = state
        }

        private func scene3DDotsField() -> String {
            guard let view = scene3DTouch, !view.shown.dots.isEmpty else { return "none" }
            return view.shown.dots.map { dot in
                let p = view.convert(dot.point, to: nil)
                return String(format: "%@@%.1f:%.1f", dot.joint, p.x, p.y)
            }.joined(separator: ";")
        }

        private func scene3DField() -> String {
            var state = canvasManager.scene3DSelection.map { $0.lookingAround ? "live,look" : "live" } ?? "none"
            if canvasManager.scene3DShown != nil { state += ",shown" }
            let index = canvasManager.currentLayerIndex
            guard canvasManager.layers.indices.contains(index),
                  let shot = canvasManager.layers[index].layerScene3D?.camera else { return state + ",-" }
            return state + String(format: ",%.1f,%.1f", shot.yaw, shot.pitch)
        }

        /// `layers:<pictures>,<cached>,<halves>` on `canvas.host` — the canvas-sized layer pictures the
        /// canvas holds for the screen: the memos a host shows or keeps for the next touch
        /// (`VectorRenderCache.pinnedCount`) and the live pair's halves. S5's gate is the first ≤ 3 at
        /// rest at any layer count. `cached` is every other memo, an ordinary entry the budget evicts.
        private func layerPictureCensus() -> String {
            let shown = VectorRenderCache.pinnedCount
            let halves = [livePicture?.below, livePicture?.above].compactMap { $0 }.count
            return "\(shown + halves),\(VectorRenderCache.entryCount - shown),\(halves)"
        }

        /// `picture:` on `canvas.host` — `held@<w>x<h>` while the held frame is on screen, `bake@<w>x<h>`
        /// at rest — with `+<w>x<h>@<x>,<y>` for the full-size part of it held for the window — otherwise what
        /// the canvas is drawn by (`hosts`, or `live` for the pair or bands).
        private func wholeFramePicture() -> String {
            func pixels(_ size: CGSize) -> String { "\(Int(size.width))x\(Int(size.height))" }
            if let surface = heldFrameSurface, !surface.isHidden { return "held@" + pixels(surface.surfaceWindow.size) }
            switch sandwichPresentation {
            case .rest:
                guard let full = sandwichFull else { return "none" }
                let part = windowPart(of: full)?.region.rect
                return "bake@" + pixels(full.size) + (part.map { "+\($0.width)x\($0.height)@\($0.x),\($0.y)" } ?? "")
            case .live, .midStroke, .moving: return "live"
            }
        }

        /// The last string `publishCanvasState` wrote, so an unchanged pass costs a comparison.
        private var lastPublishedCanvasState: String?

        /// How much of the host's bottom lies under chrome drawn over it — the timeline and the docked
        /// panel (`BottomDock.coveredBottom`). Set by `CanvasView` on every pass. What the angle pill and
        /// the text box's follow (`followTextBox`) both keep clear of.
        var coveredBottom: CGFloat = 0 {
            didSet { handleAssist.readout?.coveredBottom = coveredBottom }
        }

        /// How much of the host's bottom the keyboard covers. The keyboard moves nothing in the editor
        /// (`ContentView`), so this is only the text box's follow reading it: a box being typed into is
        /// panned clear of it.
        private var keyboardOverlap: CGFloat = 0
        private var keyboardSubscription: AnyCancellable?

        func observeKeyboard() {
            keyboardSubscription = KeyboardFrame.willChange.sink { [weak self] frame in
                guard let self, let host = self.hostView else { return }
                self.keyboardOverlap = host.keyboardOverlap(frame)
                self.followTextBox()
            }
        }

        private var brushColorSubscription: AnyCancellable?
        private var onionSkinSubscription: AnyCancellable?

        /// **The brush's colour reaches the canvas without a pass over the editor** — it is published on
        /// its own object (`BrushColorState`, TODO (179)), so a tick of its picker re-renders only the
        /// swatches that show it; this applies it to the active layer's stroke view, so the next stroke is
        /// drawn in it, and republishes the canvas's state, whose picker counters a test reads. After the
        /// write rather than at the publisher's `willSet`, whose value the manager does not hold yet.
        func observeBrushColor() {
            brushColorSubscription = canvasManager.brushColorState.$color
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.updateActiveLayerAndTool()
                    self?.publishCanvasState()
                }
        }

        /// Onion settings reach the canvas directly. In particular, opacity ticks redraw the ghost
        /// without making `CanvasManager` publish to the editor's SwiftUI view tree.
        func observeOnionSkin() {
            onionSkinSubscription = canvasManager.onionSkinState.$settings
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.updateOnionSkin()
                }
        }

        /// The pill's text changed: the host's label follows it now, not on the next SwiftUI pass.
        func rotationReadoutChanged() {
            publishCanvasState()
        }

        /// Where the angle pill stands, in the host's unit square as `x,y,w,h`, or `none` while it is
        /// hidden — the pill's frame as drawn, for a test to hold against the chrome it must clear.
        /// Current as of the last time the knob was let go (`RotationReadoutView.onChanged`).
        private func rotationReadoutBox() -> String {
            guard let pill = handleAssist.readout, pill.text != nil, let host = hostView,
                  host.bounds.width > 0, host.bounds.height > 0 else { return "none" }
            return String(format: "%.4f,%.4f,%.4f,%.4f", pill.frame.minX / host.bounds.width,
                          pill.frame.minY / host.bounds.height, pill.frame.width / host.bounds.width,
                          pill.frame.height / host.bounds.height)
        }

        private func puppetPinsInHost() -> String {
            guard let pins = canvasManager.puppet?.pins, let overlay = puppetOverlay, let host = hostView,
                  host.bounds.width > 0, host.bounds.height > 0 else { return "none" }
            return pins.map { pin in
                let p = overlay.convert(pin.point, to: host)
                return String(format: "%.4f,%.4f", p.x / host.bounds.width, p.y / host.bounds.height)
            }.joined(separator: ";")
        }

        /// The marching ants as drawn, their box in the host's unit square as `x,y,w,h`, or `none`.
        private func antsHull() -> String {
            guard let overlay = selectionOverlay, let box = overlay.shownAntsBounds else { return "none" }
            return hullInHost(of: [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                                   CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)])
        }

        /// The Move box's four corners' axis-aligned hull in the host's unit square, as `x,y,w,h` —
        /// or `none` when no box is up. Corners rather than the frame's size, so a turned or
        /// re-fitted box reads as the rectangle on the glass and not as a number in its own axes.
        private func moveBoxHull() -> String {
            guard let overlay = transformOverlay, overlay.isActive, let frame = overlay.frameModel else { return "none" }
            return hullInHost(of: frame.corners)
        }

        /// **The text box being typed in, as drawn** — its four corners' hull in the host's unit square,
        /// as `x,y,w,h`, or `none` while no session is up. Where the box stands on the glass is what the
        /// follow (`followTextBox`) is for, and the host hides the editor from XCUITest.
        private func textBoxHull() -> String {
            guard canvasManager.textGestureActive else { return "none" }
            return hullInHost(of: canvasManager.textFrame.corners)
        }

        /// The axis-aligned hull of `corners`, which are in the canvas's own space, as `x,y,w,h` in the
        /// host's unit square — the rectangle on the glass, whatever the canvas is turned or zoomed to.
        private func hullInHost(of corners: [CGPoint]) -> String {
            guard let container = containerView, let host = hostView,
                  host.bounds.width > 0, host.bounds.height > 0 else { return "none" }
            let onGlass = corners.map { container.convert($0, to: host) }
            let xs = onGlass.map(\.x), ys = onGlass.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { return "none" }
            return String(format: "%.4f,%.4f,%.4f,%.4f", minX / host.bounds.width,
                          minY / host.bounds.height, (maxX - minX) / host.bounds.width,
                          (maxY - minY) / host.bounds.height)
        }

        /// **How many pairs of half-composites this canvas has dispatched** — one per
        /// `mintSandwichRebuild` that got past its guards, so two calls to `Compositor.composite`
        /// each (`FrameRecipe.compositeHalves`).
        ///
        /// **A count, because the work is finished by the time a test can look, and a count can be
        /// asserted exactly where a wall clock cannot.** TODO (54) is the owner's report that *"the bake and
        /// cache seems to re-render each frame even though they are the same"*, and the bake half of
        /// that is answerable headlessly — `FrameBakerLogicTests` counts `Compositor.composite` with
        /// `CompositeProbe` and a nine-frame hold is one composite. The *cache* half is this
        /// coordinator, which is a `UIViewRepresentable` coordinator and unreachable from a logic
        /// test: `SandwichKey` is private to it and `CanvasView.swift` is not compiled into
        /// `PaintSoftwareUITests`. So the count is published where an XCUITest can read it, and
        /// stepping the playhead through a hold must not move it.
        ///
        /// Counted where the work is *started* rather than where it lands, because that is the
        /// expensive commitment: a rebuild whose result is discarded by `finishSandwichRebuild`'s key
        /// check has already paid for both composites.
        private var sandwichRebuildCount = 0

        /// How many times the canvas has *entered* the mid-stroke presentation, published beside the
        /// presentation itself.
        ///
        /// **The state alone is not observable at the moment that matters.** `sandwichPresentation`
        /// is only ever read by a test between gestures, and the whole mid-stroke half of §5.2 exists
        /// only while a touch is down — by the time XCUITest can look, lift has already put the
        /// canvas back to `.rest` whether or not a single frame of the mid-stroke picture was ever
        /// shown. Sampling during the gesture is not an option either: XCUITest synthesises events on
        /// the main thread and refuses to do it from anywhere else, so a test cannot drag and look at
        /// the same time. A latch is what closes that gap — a stroke that never entered `.midStroke`
        /// is exactly a stroke the artist watched produce no ink until they lifted.
        private var midStrokeEntryCount = 0

        /// **How many times the canvas has stepped from a live picture back onto a bake that is not of what
        /// it holds** — published as `older:`. A live picture is the edit on screen; a bake of an older key is
        /// the frame from before it, so the step shows the edit undone until the next picture lands: the
        /// owner's Dec 13–14 flicker under a layer above (an eraser stroke, a Liquify drag, a lasso Move's
        /// drop). It lasts a pair rebuild, too short for a screenshot to catch reliably, hence a latch.
        private var olderBakeEntryCount = 0

        /// The reduced whole frame under everything (`showUnderPicture`) — at rest only.
        weak var sandwichBelowView: UIImageView?
        /// The live pair's halves, drawn through window surfaces (`makeHalfView`).
        weak var belowHalfView: CanvasPictureView? { didSet { belowHalfView?.presenter = presenter } }
        weak var aboveHalfView: CanvasPictureView? { didSet { aboveHalfView?.presenter = presenter } }

        private var livePicture: LivePicture? {
            didSet { pairEntry.update(bytes: livePicture.map(Self.byteCount) ?? 0) }
        }

        /// **The live pair as the one budget sees it** (SCHEDULER.md rule 5: a feature states facts, only
        /// the manager evicts). Kept at rest so a touch-down finds a pair already drawn — but while it is
        /// hidden under a bake of the document as it is (`LivePairAtRest`) nothing shows it, and under a grade its two canvas-sized halves
        /// held the room the bake of every other frame needed (TODO (18) item 5, MEASURED pc3/pc4:
        /// `StripedComposite:344=190` in every red HSV census, the bake's cel pictures refused 74–216
        /// times). So it is `.unlikely` there — the bake may take it — and `.now` everywhere else.
        /// Uncharged: its pixels hold their own grants.
        private lazy var pairEntry: MemoryBudget.Entry = MemoryBudget.shared.entry(
            "LivePair", nextUse: .now, comesBack: .rebuild(ms: Self.pairRebuildMs), charged: false) { [weak self] in
            DispatchQueue.main.async { self?.pairTakenByTheBudget() }
        }
        /// What making the pair again costs, for the eviction order: two composites of the frame —
        /// INFERRED from the playcheck's pair rebuilds under a grade (hundreds of ms at 5000²).
        private static let pairRebuildMs: Double = 600
        /// The budget took the hidden pair for the bake: it is not made again at rest until the bake has
        /// nothing left (`bakerWentIdle`), or the bake would take it again — but at once for a stroke, an
        /// edit, a stream or a held piece, which show it.
        private var pairWaitsForTheBake = false

        private static func byteCount(_ picture: LivePicture) -> Int {
            picture.bands.reduce(0) { sum, band in
                guard let image = band?.cgImage else { return sum }
                return sum + image.bytesPerRow * image.height
            }
        }

        /// The budget took the pair. Let go of it if it is still hidden at rest; a pass since that put it
        /// back on screen keeps it, and says so to the budget again.
        private func pairTakenByTheBudget() {
            guard let picture = livePicture else { return }
            guard LivePairAtRest.budgetMayTakeIt(presentation: sandwichPresentation, bakedFrameIsUp: wholeShowsFrame != nil,
                                                 somethingLiveShowsIt: somethingLiveShowsThePair,
                                                 bakeHoldsTheDocument: bakeHoldsTheDocument) else {
                pairEntry.update(bytes: Self.byteCount(picture))
                return
            }
            pairWaitsForTheBake = true
            livePicture = nil
            applySandwichPresentationNow()
            publishCanvasState()
        }

        /// **UI-test seam: the budget takes the hidden pair at rest the moment it may, and the bake
        /// never goes idle to give it back** — the state a long bake under a grade leaves (pc8), made
        /// reproducible on a small scene so a stroke can be started inside it
        /// (`GuideOverStrokeUITests.testAStrokeStartedAfterTheBudgetTookThePairShowsEveryLayer`).
        private static let uiTestTakesThePairAtRest =
            ProcessInfo.processInfo.arguments.contains("-uiTestLivePairTakenAtRest")

        /// The bake already holds the frame on screen as the document has it now (by the store's inventory).
        private var bakeHoldsTheDocument: Bool {
            canvasManager.frameBaker.holdsPictureOfTheDocument(atFrame: canvasManager.currentFrame)
        }

        /// A stroke, an edit, a stream or a held piece is up — each shows the pair.
        private var somethingLiveShowsThePair: Bool {
            isSandwichStrokeLive || movingBandsEdit != nil || !canvasManager.onTopStreamLayerIndices().isEmpty
                || !canvasManager.heldHostLayerIndices.isEmpty
        }
        /// The key as of the last pass. What `makeSandwichKey` freezes the active layer against, and
        /// deliberately *not* the same thing as `livePicture`'s.
        private var sandwichKey: SandwichKey?

        /// The views a transform edit's bands between `below` and `above` are drawn in — moving runs
        /// and the static bands between them — bottom-to-top, made on demand and lifted under the
        /// upper sandwich view. Hidden in every other presentation.
        private var bandViews: [LiveBandView] = []

        /// **How many updates a transform edit's picture has followed** — one per pass that re-posed
        /// a moving band to a map it was not already at while the finger is down, and one per
        /// touch-move a floating piece's latch was moved under (`objectTransformDragged`). Published on
        /// `canvas.host` (`moves:`) for `midStrokeEntryCount`'s reason: XCUITest drags are
        /// synchronous, so a test cannot look *during* one, and a count taken after it is the only
        /// way to say the picture followed the finger rather than jumping at the end.
        private var liveMoveCount = 0

        /// **How many SwiftUI passes have reached the canvas** — one per `updateUIView`, which runs on
        /// every pass over the editor, since every view in it observes `CanvasManager`. Published on
        /// `canvas.host` (`passes:`) beside `moves:`, so a test can say a gesture's picture followed the
        /// finger *without* a pass per update: a graph-node drag holds its pose off the document
        /// (TODO (154)), and this count is what fails if a tick ever publishes it again.
        var passCount = 0

        /// The rest picture, from the baker (§3.6), wrapped once for the same identity reason.
        ///
        /// **A miss keeps this exactly where it is**, which is §2.10's *"playback may be visibly
        /// stale while the bake catches up"*: `sandwichFullKey` still names the older frame, the
        /// canvas goes on showing it, and `FrameBaker.onFrameFinished` brings the pass that replaces
        /// it. That pairing is why the key is stored beside the image rather than derived — "is what
        /// I am holding this frame's picture?" is the question both §2.10 and trap 2 below ask.
        private var sandwichFull: UIImage?
        /// The `SandwichKey` `sandwichFull` was fetched for, or nil when it is a miss away from
        /// current. Compared rather than the bake key itself so that this costs a comparison the
        /// pass has already made: `SandwichKey` carries strictly more than `FrameBakeKey` does
        /// (the active leaf, and the content of a layer the bake key folds into the tree), so a
        /// `SandwichKey` that has not moved is a `FrameBakeKey` that has not moved.
        private var sandwichFullKey: SandwichKey?
        /// The frame `sandwichFull` depicts — the M1 probe's (`FrameStepCensus`).
        private var sandwichFullFrame: Int?
        /// Which size of the bake `sandwichFull` is (`FrameBaker.BakedPicture`): a canvas zoomed in
        /// past what the half level can show asks for the full one and keeps this until it lands.
        private var sandwichFullLevel: BakeLevel?
        /// The bake file `sandwichFull` came from: a full-size part of the same file goes over it (`windowPart`).
        private var sandwichFullBakeKey: FrameBakeKey?

        /// **The one owner of when the canvas's pictures change** (SCHEDULER.md rule 10): every layer
        /// host's picture goes up through it, so a frame step, or the hosts taking over from the baked
        /// frame, swaps every layer at once or not at all — `settlePresentation`.
        private lazy var presenter: CanvasPresenter = {
            let presenter = CanvasPresenter()
            presenter.onPark = { [weak self] in self?.settlePresentation() }
            return presenter
        }()
        /// The frame the baked-frame surface has on screen, nil while it is down or has drawn nothing yet.
        private var wholeShowsFrame: Int?

        /// The rebuilds of the live picture, one in flight at a time — see `requestSandwichRebuild`.
        /// **An answer on the scheduler** (SCHEDULER.md R1, TODO 190): the picture an edit is shown in.
        /// On a queue of its own it was invisible to the scheduler, so the frame's bake (R3) walked the
        /// same layers beside it — the owner's hide took 8.45 s. As an answer, later work parks at its
        /// next checkpoint until it has landed (`Scheduler.parkWhileOutranked`). It takes turns with the
        /// eyedropper's pick (`compositeGroup`), as the two did on one queue.
        private lazy var sandwichRebuilds = LatestWins(scheduler: .shared, key: JobKey("canvas.livePair", ObjectIdentifier(self)),
                                                       name: "live pair", group: Self.compositeGroup)

        /// **The whole frame as the finger holds it** (TODO (179)), over everything the
        /// canvas draws and under the onion skin and the chrome — see `requestHeldFrame`. Made at the
        /// first tick and dropped when it lands, so its two canvas-sized surfaces exist only while a
        /// finger is down and a bake's length after.
        private var heldFrameSurface: WindowSurfaceView?
        /// Whether the held frame stays up — through the hold, and after it until the canvas's own
        /// picture of what the lift wrote is on screen (`HeldFrameLanding`).
        private var heldFrameLanding = HeldFrameLanding()
        /// The document frame the held frame was last minted at — a pass that finds the playhead
        /// elsewhere (a live take plays under the finger) asks for the frame it is on now.
        private var heldFrameMintedAt: Int?
        /// How many held frames have landed, ever — `held:` on `canvas.host`.
        private var heldFrameCount = 0
        /// True from the first touch of a stroke to its lift. The only input to this whole section
        /// that a *dab* moves, and it moves nothing else: see `makeSandwichKey`.
        private var isSandwichStrokeLive = false

        static func makeSandwichView() -> UIImageView {
            let view = UIImageView()
            // The reduced whole frame, stretched over the canvas: `.scaleToFill` resamples it, and
            // `updateSandwich` picks the magnification filter from its size. Mipmapped the other way,
            // for the reason `LayerHostView.init` measures: it is the *whole picture* where a pinch out
            // uncovers canvas, and an un-mipmapped minification loses thin ink out of all of it.
            view.contentMode = .scaleToFill
            view.layer.magnificationFilter = .nearest
            view.layer.minificationFilter = .trilinear
            view.isUserInteractionEnabled = false
            view.isHidden = true
            view.translatesAutoresizingMaskIntoConstraints = false
            return view
        }

        /// **A half of the live pair on screen.** A half is canvas-sized — 95 MiB at the owner's
        /// 5000² — and with the compositor always drawing the canvas (S5) every stroke and edit mints
        /// a new pair: handed to the render server as bitmaps on image views, two such pictures per
        /// stroke took the iPad 9 simulator's `backboardd` to 618 MiB in the playcheck (gate 450,
        /// 2026-11-28). Drawn as the hosts' and the bake's pictures are (`CanvasPictureView`), the
        /// server holds two window-sized surfaces per half whatever the canvas size.
        static func makeHalfView() -> CanvasPictureView {
            let view = CanvasPictureView()
            view.translatesAutoresizingMaskIntoConstraints = false
            return view
        }

        /// The timing recorder's live trail — KEYFRAMES.md §7 stage 10.
        ///
        /// **Identical to `StrokeCanvasView.scratchView` in every respect that decides how ink
        /// looks**, and deliberately so: this shows the very `UIImage` that view would have shown,
        /// so a difference in `contentMode` or in either filter would make the ink under the pen
        /// change appearance the moment a take starts: both are shown by `CanvasInk`, the rule the
        /// picture the trail lands in is drawn by.
        ///
        /// **`translatesAutoresizingMaskIntoConstraints` is left true**, unlike every other view in
        /// this container: its frame is the scratch's window rather than the whole canvas, so it is
        /// positioned rather than pinned.
        static func makeTimingInkView() -> UIImageView {
            let view = UIImageView()
            view.contentMode = .scaleToFill
            CanvasInk.configure(view.layer)
            view.isUserInteractionEnabled = false
            view.isHidden = true
            return view
        }

        /// Shows, moves or takes down the timing trail. The one writer of `timingInkView`.
        ///
        /// **Fronted on the edge into visibility rather than every call.** `reconcileLayers` re-fronts
        /// the hosts and `sandwichAbove` whenever the stack order or engagement changes, and both of
        /// those move during a take — the frames are flipping — so a trail added once at build time
        /// would sink under them. Re-fronting on every sample instead would be a subview reorder per
        /// touch sample; the edge is enough, because nothing re-fronts while the trail is up except
        /// a restack, which cannot happen with the pen down.
        func updateTimingInk(image: UIImage?, rect: CGRect, alpha: CGFloat) {
            guard let view = timingInkView else { return }
            guard let image, !rect.isNull, !rect.isEmpty else {
                if !view.isHidden || view.image != nil {
                    view.image = nil
                    view.isHidden = true
                }
                return
            }
            CanvasInk.show(image, in: rect, level: CanvasInk.level(in: view.superview ?? view), on: view)
            if view.alpha != alpha { view.alpha = alpha }
            if view.isHidden {
                view.isHidden = false
                containerView?.bringSubviewToFront(view)
            }
        }

        /// **The playhead moved under a live timing stroke** — routed to the active layer's own
        /// stroke view, which is the only one that can be holding a gesture.
        ///
        /// Resolved through `layerHosts` by id rather than kept as a reference to "the drawing view",
        /// for the reason every index in this file is re-resolved: the active layer is an index into
        /// an array that other things reorder.
        func timingStrokeFrameAdvanced() {
            let index = canvasManager.currentLayerIndex
            guard canvasManager.layers.indices.contains(index) else { return }
            layerHosts[canvasManager.layers[index].id]?.strokeView.timingStrokeFrameAdvanced()
        }

        /// Latches the mid-stroke state. Called from the prepared begin action *after* the cel spawn — see the
        /// comment there for why the condition is load-bearing rather than defensive.
        /// **A timing stroke is not a mid-stroke, and latching it as one freezes the animation** —
        /// KEYFRAMES.md §7.2, stage 10.
        ///
        /// The mid-stroke presentation wants the two halves, and `mintSandwichRebuild` deliberately
        /// declines to build them while the animation plays (*"a stroke cannot begin while the
        /// animation is playing"*, which stage 10 made false). So a take begun on a document that
        /// already has bakes would find `midStroke` true and no pair held, `updateSandwich`
        /// would return before touching `belowView` — and the artist would watch their animation
        /// stop dead the moment the pen landed, for the length of the take.
        ///
        /// Declining the latch puts the take on the **rest** presentation instead, which is the right
        /// one for it in its own terms as well as this one: `refreshBakedFull` is a lookup, so the
        /// frames keep flipping off the disk store at one decode each, and the trail the artist is
        /// drawing is above the whole composite anyway (`makeTimingInkView`).
        private func sandwichStrokeBegan(host: LayerHostView?) {
            guard let view = host?.strokeView, view.raster != nil || view.vectorCanvas != nil else { return }
            guard !canvasManager.timingStrokeIsLive else { return }
            isSandwichStrokeLive = true
        }

        /// Puts §5.2's presentation on screen right now, for the touch callbacks that move
        /// `isSandwichStrokeLive` outside a SwiftUI pass.
        ///
        /// **The latch is not the state change — `updateSandwich` is, and it runs only from
        /// `reconcileLayers`, which runs only from a SwiftUI pass.** A dab publishes nothing, on
        /// purpose and load-bearingly (§5.2), so touching down does not cause a pass either. The
        /// *first* stroke on a frame gets one for free because the cel spawn beside it publishes;
        /// every stroke after that gets none, and the active layer's host stays blanked for the
        /// whole gesture. The artist then draws into a view the sandwich is deliberately hiding and
        /// sees no ink at all until they lift, which is the bug this closes — and every existing
        /// assertion about the canvas is taken after lift, where `full` has the stroke and
        /// everything looks right.
        ///
        /// This is the same reasoning the prepared begin action already gives for resolving the mask at
        /// touch-down rather than leaving it to the next pass. Blanking needed it too.
        ///
        /// Deriving the tree is off `reconcileLayers`'s per-pass budget, but this is once per
        /// *stroke*, never per dab, and the prepared begin action on the same touch already builds a
        /// metadata recipe. It schedules no composite: `makeSandwichKey` freezes the active
        /// layer's content version for the dab's duration, so the key has not moved and the
        /// compositor stays off the drawing path.
        private func applySandwichPresentationNow() {
            let tree = canvasManager.renderTree(atFrame: canvasManager.currentFrame)
            updateSandwich(tree: tree)
        }

        /// The baker this coordinator has already given its callback to.
        ///
        /// **Weak and compared by identity rather than assigned once**, because `syncFrameBake`
        /// replaces the baker when the store's root moves — a different project, or the artist
        /// moving the Render Resolution knob. A callback installed once in `makeUIView` would be
        /// left on the discarded baker, and the canvas would stop being told its frames had landed
        /// the moment the knob was touched: §2.10 with no way out of it.
        private weak var observedFrameBaker: FrameBaker?

        /// Runs the sweep, starts the loop, and adopts whichever baker came out of it.
        ///
        /// Called from `reconcileLayers` — see `CanvasManager.syncFrameBake` for why that is the
        /// cadence rather than a hook.
        /// Installs the per-tick present closure once, then reconciles the clients.
        ///
        /// **A host present and not a SwiftUI pass** is the whole point of the closure: the tick
        /// runs thirty times a second while a laptop is streaming, and `objectWillChange` re-runs
        /// every view body observing the manager. `presentStreamFrame` draws the element's window
        /// off the main thread into a surface of its own and coalesces on its own — a frame that
        /// lands while one is drawing waits, replaced by any newer one, so the newest picture is
        /// always the one left up (`WindowSurfaceView`, `LatestWins`).
        /// While the Move box holds the element the surface rides inside the float, drawn from the
        /// lifted ids alone as the float shows them.
        private func syncStreamCoordinator() {
            let coordinator = canvasManager.streamCoordinator
            if coordinator.onStreamFrame == nil {
                coordinator.onStreamFrame = { [weak self] layerID, elementID in
                    guard let self, let host = self.layerHosts[layerID] else { return }
                    self.requestStreamDisplay()
                    if let part = self.canvasManager.vectorFloat?.part(carrying: elementID, onLayer: layerID),
                       let poses = self.canvasManager.latchedStreamSurfacePoses(for: part) {
                        host.strokeView.presentStreamFrame(elementID: elementID, isolating: part.insideIDs,
                                                           posedBy: poses)
                    } else {
                        host.strokeView.presentStreamFrame(elementID: elementID)
                    }
                }
            }
            coordinator.sync()
        }

        private func syncFrameBake() {
            canvasManager.syncFrameBake(suspended: isSandwichStrokeLive)
            let baker = canvasManager.frameBaker
            guard observedFrameBaker !== baker else { return }
            observedFrameBaker = baker
            baker.observeFrameFinished(self) { [weak self] frame, _ in
                self?.bakerDidFinish(frame: frame)
            }
            baker.observeIdle(self) { [weak self] in self?.bakerWentIdle() }
            baker.windowReader.landed = { [weak self] in self?.applySandwichPresentationNow() }
        }

        /// The bake has nothing left: a pair it took is made again, so a touch-down finds one drawn.
        private func bakerWentIdle() {
            guard pairWaitsForTheBake, !Self.uiTestTakesThePairAtRest else { return }
            pairWaitsForTheBake = false
            applySandwichPresentationNow()
        }

        /// **Whether the picture `presentation` shows is the current frame's current picture** — the bake for
        /// `rest`, the live pair's key for `live` and `stroke`, nothing for `moving`.
        private func pictureIsCurrent(for presentation: SandwichPresentation, key: SandwichKey) -> Bool {
            switch presentation {
            case .rest: return sandwichFullKey == key
            case .live, .midStroke: return livePicture?.key == key && halvesAreReady
            case .moving: return false
            }
        }

        /// Writes the canvas's presentation and whether its picture is current into a recording, when
        /// either changed (`ActionRecorder.noteCanvasState`). Called as every pass of `updateSandwich`
        /// ends; a comparison of four values when nothing moved.
        private func noteRecordedCanvasState() {
            ActionRecorder.ifRecordingInFull { recorder in
                let frame = canvasManager.currentFrame
                let current = sandwichKey.map { pictureIsCurrent(for: sandwichPresentation, key: $0) }
                    ?? false
                recorder.noteCanvasState(.init(presentation: sandwichPresentation.rawValue, bakeCurrent: current,
                                               frameBaked: canvasManager.frameBaker.isBaked(atFrame: frame),
                                               playing: canvasManager.isPlaying), frame: frame)
            }
        }

        /// Picks the presentation, schedules a rebuild when the key has moved, and applies both.
        ///
        /// Called at the end of `reconcileLayers` — so every host exists and has had its own
        /// `isHidden`/`alpha`/interaction settled — and again from the far end of each rebuild.
        private func updateSandwich(tree: [RenderNode]) {
            awaitingHalves = false
            defer { reconcileStreamDisplay() }
            defer { noteRecordedCanvasState() }
            defer { settlePresentation() }
            defer { frameOfTheLastPass = canvasManager.currentFrame }
            // The size the window needs is known from the first pass, not only once the canvas moves.
            updateBakeLevel()
            // **A step holds every layer's new picture for the set** (rule 10): the hosts were just
            // handed the new frame's cels, and what each draws waits — the frame left stays whole on
            // screen (owner Q1) — until the whole new frame is up, from the bake or from all of them.
            if let left = frameOfTheLastPass, left != canvasManager.currentFrame, !isSandwichStrokeLive {
                presenter.hold()
            }
            guard let belowView = sandwichBelowView, let belowHalf = belowHalfView, let aboveHalf = aboveHalfView
            else { return }

            /// Every exit from this function agrees with the view stack about who is painting the
            /// paper — see `compositeCarriesThePaper`. Cheap enough to call unconditionally: every
            /// write inside `updatePaper` is guarded by a read, so an idle pass costs comparisons.
            func paperIsNowPaintedBy(_ theComposite: Bool) {
                compositeCarriesThePaper = theComposite
                updatePaper()
            }

            let key = PlaybackTrace.span(.sandwichKey) { makeSandwichKey(tree: tree) }
            sandwichKey = key
            // **Where the live picture is cut this pass**: around the runs a transform edit moves while
            // one is live, around the hosts that draw otherwise. A rebuild is due when the key has
            // moved, or when the picture held is of the other kind of cut — beginning a drag moves the
            // cut before it moves any content. Not when a pair was merely cut at another frame: equal
            // keys are byte-identical halves (`LivePairFit`), which is what lets a hold step for free.
            //
            // **No cut is no pair**: with nothing a host draws — an effect layer selected, and no
            // stream or piece up — the picture is the bake's, and a pair held from the last cut is of
            // no use to it, so it goes rather than sit in memory for as long as the layer is selected.
            let edit = movingBandsEdit
            let cut = wantedLiveCut(for: edit, tree: tree)
            if pairWaitsForTheBake, somethingLiveShowsThePair { pairWaitsForTheBake = false }
            if let cut {
                // Not while a pair the bake took would only be hidden under its frame again — that is,
                // while the bake already holds this frame as it is now. An edit the bake has not caught up
                // with is answered by its pair (TODO 190: a blend mode, a grade's eye or an opacity waited
                // 3–14 s for the R3 bake because the budget had once taken the hidden pair).
                if liveRebuildIsDue(key: key, cut: cut),
                   LivePairAtRest.asksAgain(afterTheBudgetTookIt: pairWaitsForTheBake, bakeHoldsTheDocument: bakeHoldsTheDocument) {
                    requestSandwichRebuild(wanting: cut)
                }
            } else {
                livePicture = nil
            }
            // **The rest picture comes off the bake now** (§3.6), so this is a lookup and not a
            // composite: ring, then store, then a miss. A miss changes nothing on screen (§2.10) and
            // `FrameBaker.onFrameFinished` brings the pass that turns it into a hit.
            refreshBakedFull(for: key)
            if sandwichFullKey == key, sandwichFullLevel == .half, let bakeKey = sandwichFullBakeKey {
                askForTheWindowsPart(of: bakeKey)
            }

            // **Nearest-neighbour is right at full resolution and wrong below it.** `makeSandwichView`
            // chooses `.nearest` because the composite is exactly canvas-sized, so the only scaling is
            // the container's zoom transform and bilinear would blur pixels the host views keep crisp.
            // A reduced-resolution composite breaks that premise: the image is genuinely smaller than
            // the view, so *something* has to interpolate, and nearest turns one composite pixel into
            // a hard 2x2 block. That reads as a broken renderer rather than as a soft preview, which
            // is the difference between an artist using this setting and reporting it as a bug.
            //
            // **Asked of the image rather than of the setting, which is a correction.** The picker is
            // what the *next* composite will be sized by; this filter has to describe the image that
            // is on screen *now*, and those disagree for as long as a rebuild takes. Moving the knob
            // to Full leaves the previous position's halves displayed until the new pair lands, so
            // reading the picker would choose nearest for an image that genuinely needs
            // interpolating, and the blocky result would look like the bug the comment above exists
            // to prevent.
            // Either product answers: the bake and the live picture are minted at one size, which is
            // `FrameBaker.recipe`'s whole argument for `.liveComposite`.
            // **Which picture, as one pure choice** — `SandwichPresentation.next`, where the rules and
            // their reasons are written down. **Trap 2** is one of them: stay mid-stroke until this
            // frame's bake lands. On lift the key unfreezes, so the baker's key moves too and its
            // file does not exist yet, and flipping to rest right away would show the picture
            // composited *before* the stroke existed — the artist would watch their just-finished
            // stroke vanish and come back a beat later. Holding the pair is the *right* picture
            // meanwhile, not merely the older one: the stroke is committed to the cel, the active
            // host still draws it, and it sits between two halves that never contained it. `.live`
            // is the same wait reached by an edit that is not a stroke (TODO 145), and `.moving`'s
            // hold after the finger lifts is the same wait reached by a move (TODO 125).
            // The active layer's host draws itself. An effect layer's draws only the ink no picture
            // holds yet — the stroke in flight, a lifted one until its grade bakes — never its
            // committed ink (`StrokeCanvasView.inkIsOnlyAMask`, TODO (17)).
            let activeID = canvasManager.layers.indices.contains(canvasManager.currentLayerIndex)
                ? canvasManager.layers[canvasManager.currentLayerIndex].id : nil
            let presentation = SandwichPresentation.next(
                from: sandwichPresentation,
                live: .init(stroke: isSandwichStrokeLive, transformEdit: edit != nil,
                            stream: !canvasManager.onTopStreamLayerIndices().isEmpty,
                            held: !canvasManager.heldHostLayerIndices.isEmpty),
                held: .init(bakeIsCurrent: sandwichFullKey == key,
                            livePair: LivePairFit(held: livePicture.map { (key: $0.key, cut: $0.cut) },
                                                  key: key, cut: cut),
                            bandsOfThisFrame: livePicture?.holdsBands(of: canvasManager.currentFrame) ?? false))
            // A picture smaller than the canvas is magnified bilinear, or one of its pixels becomes a
            // hard block that reads as a broken renderer: the reduced whole frame under everything, and
            // the live pair at a Render Resolution below full. Asked of the image on hand, not of the
            // setting, which names the *next* composite's size.
            func isReduced(_ size: CGSize?) -> Bool {
                guard let size, size != .zero else { return false }
                return size != (canvasManager.canvasSize ?? size)
            }
            let filter: CALayerContentsFilter = isReduced(underPicture?.size) ? .linear : .nearest
            if belowView.layer.magnificationFilter != filter { belowView.layer.magnificationFilter = filter }
            let pairIsReduced = isReduced(livePicture?.below?.size)
            let live = presentation.activeHostDrawsItself
            var drawnByHosts = Set<UUID>()
            if live {
                if let ids = livePicture?.cut.hostLayerIDs { drawnByHosts.formUnion(ids) }
                if let activeID { drawnByHosts.insert(activeID) }
                switch prepareHostPictures(drawnByHosts) {
                case .success(let pictures): installHostPictures(pictures)
                case .failure:
                    canvasManager.raise(.drawingSourceUnavailable)
                    return paperIsNowPaintedBy(compositeCarriesThePaper)
                }
            }
            // What the canvas shows of `key` under a held frame, once this presentation is applied.
            // **The pair's pictures, on screen whenever there is a pair cut at the hosts** — at rest too,
            // hidden under the bake, so a touch-down shows a pair already drawn rather than waiting a
            // draw on the main thread's word (a touch outranks everything). Hidden only behind a bake
            // that is up, where the render server would composite them for nothing.
            let halves: (below: UIImage?, above: UIImage?)
            switch presentation {
            case .moving:
                halves = livePicture.map { ($0.below, $0.above) } ?? (nil, nil)
            case .rest, .live, .midStroke:
                halves = livePicture.flatMap { $0.cut.hostLayerIDs != nil ? ($0.below, $0.above) : nil } ?? (nil, nil)
            }
            // The held ink a picture holds comes down in the turn that picture goes up (`UnlandedInk.Basis`).
            let inkBases = halves.below != nil && halves.below === livePicture?.below ? livePicture?.inkBases ?? [:] : [:]
            showHalves(halves, smooth: pairIsReduced) { [weak self] in
                for (id, basis) in inkBases { self?.layerHosts[id]?.strokeView.pictureLanded(holding: basis) }
            }
            let halvesHidden = presentation == .rest && wholeShowsFrame != nil
            for view in [belowHalf, aboveHalf] where view.isHidden != halvesHidden { view.isHidden = halvesHidden }
            pairEntry.setNextUse(LivePairAtRest.budgetMayTakeIt(presentation: presentation, bakedFrameIsUp: wholeShowsFrame != nil,
                                                                somethingLiveShowsIt: somethingLiveShowsThePair,
                                                                bakeHoldsTheDocument: bakeHoldsTheDocument) ? .unlikely : .now)
            if Self.uiTestTakesThePairAtRest, halvesHidden, !somethingLiveShowsThePair, livePicture != nil {
                DispatchQueue.main.async { [weak self] in self?.pairTakenByTheBudget() }
            }
            let shownIsCurrent = pictureIsCurrent(for: presentation, key: key)
            landHeldFrame(key: key, pictureIsCurrent: shownIsCurrent)

            // **Trap 1: do not blank the hosts until there is something to blank them in favour
            // of.** On the very first engage nothing is cached, and blanking now would flash an
            // empty canvas for however long the composite takes. Asked of the presentation actually
            // about to be applied, because the pictures come from two places and either can be the
            // one that is missing.
            switch presentation {
            case .moving:
                guard let picture = livePicture, case .aroundRuns = picture.cut,
                      picture.below != nil else { return paperIsNowPaintedBy(false) }
                showMovingBands(picture, editIsLive: edit != nil)
                guard halvesAreReady, !vectorFloatLatchInFlight else { return awaitHalves() }
                dropUnderPicture(from: belowView)
                showBakedFrame(nil)
            case .live, .midStroke:
                // Around the hosts, `above` is the upper half; over them (`LivePairCut.overHost`) the
                // one picture is the whole rest of the frame and there is no upper half to show.
                guard let picture = livePicture, picture.cut.hostLayerIDs != nil, picture.below != nil else {
                    // **A stroke never waits for the pair** (SCHEDULER.md: a touch outranks
                    // everything): with none to show — the budget took it, or its rebuild is still
                    // running — the stroke's ink goes over the bake, where that is its true place.
                    if presentation == .midStroke { showInkOverTheBake(activeID: activeID, tree: tree) }
                    return paperIsNowPaintedBy(false)
                }
                handInkOverTheBakeToThePair()
                guard (halvesAreReady && !vectorFloatLatchInFlight) || isSandwichStrokeLive else {
                    // **An On Top stream draws over whatever is up while the pair is drawn**: it is
                    // above every layer, so over the bake it is the picture the pair will show, and
                    // a window draw is no reason for a live feed to vanish from the canvas.
                    for index in canvasManager.onTopStreamLayerIndices() {
                        layerHosts[canvasManager.layers[index].id]?.setBlanked(false)
                    }
                    return awaitHalves()
                }
                dropUnderPicture(from: belowView)
                // The bake stays over the pair until the hosts that now draw themselves are up
                // (`takeDownTheBakeOnceTheLiveHostsDraw`, asked as this pass settles).
            case .rest:
                guard let full = sandwichFull else { return paperIsNowPaintedBy(compositeCarriesThePaper) }
                // The bake reaches the screen through the window-sized surfaces, never as a
                // canvas-sized bitmap on `belowView` — see `BakedFrameWindow`. What `belowView` holds
                // is the whole frame at a fraction of that size, under the surface: where a zoom out
                // reveals canvas the surface has not been redrawn for yet, this is what shows.
                showUnderPicture(of: full, in: belowView)
                showBakedFrame(full)
            }
            // Emptied with the drag: a band holds a canvas-sized picture, and one held after its drag is
            // memory nothing on screen justifies.
            if presentation != .moving {
                for view in bandViews where view.isShowing { view.show(nil, cel: nil, smooth: false) }
            }
            if belowView.isHidden { belowView.isHidden = false }

            // The hosts the pair is cut around are its middle and the only ones that draw themselves —
            // the active layer, every stream's layer and every floating piece's, with whatever lies
            // between (`liveHostRun`); everything else is in the composite already, in one of the two
            // halves or, cut over them, in the one picture beneath them — which they draw over, every
            // other host being blanked. At rest even they are blanked, because `full` includes them,
            // and under a transform edit every host is, because every leaf is in one of the bands.
            //
            // A stroke clips with the mask it resolved at touch-down, and only the active layer's host
            // wears it. An edit's live pair draws its layers plain — no mask, as no blend mode or
            // grade — until its bake lands: the owner's ruling for the fast picture (TODO (125),
            // `SandwichPresentation.live`).
            let mask = presentation == .midStroke ? liveMaskImage : nil
            // At rest the bake draws the whole frame, but only once its surface has a picture up: until
            // then a host still drawing (the live pair's middle, a lift ago) keeps its picture, or the
            // lift would show the halves without it. A blanked host is never un-blanked for it — the
            // layers are in the merged pictures, never a row of hosts (S5).
            let wholeIsUp = wholeShowsFrame != nil || presentation != .rest
            // Ink drawn over the bake stays until the bake of this key is the picture on screen.
            // A host handed to the pair stays over the bake through the lift too (.live), until the bake comes down.
            if inkOverTheBakeHostID != nil, presentation != .rest, presentation != .midStroke,
               !(presentation == .live && inkOverTheBakeHandsOver) { releaseInkOverTheBake() }
            if let inkID = inkOverTheBakeHostID, presentation == .rest, bakedFrameShownKey == key || sandwichFull == nil {
                layerHosts[inkID]?.setBlanked(true)
                releaseInkOverTheBake()
            }
            for (id, host) in layerHosts {
                if id == inkOverTheBakeHostID, presentation == .rest { continue }
                let drawsItself = live && (id == activeID || drawnByHosts.contains(id))
                let wasBlanked = host.isBlanked
                host.setBlanked(!drawsItself && (wholeIsUp || host.isBlanked))
                // **A held picture taken down by a blanking comes back with the host.** A tick of a
                // live fill or element edit that arrived while the host was blanked (at rest, the
                // bake drawing it) was dropped — a masked host draws nothing — and the edit is held
                // off the document, so no SwiftUI pass re-shows it: the host would show the base
                // under the edit's hole forever, or the old colour, until the next tick.
                if wasBlanked && !host.isBlanked {
                    let fillCelID = canvasManager.liveFill?.layerID == id ? canvasManager.liveFill?.celID : nil
                    _ = showLiveFill(on: host, layerID: id, celID: fillCelID)
                    showLiveCelContentEdit(on: host, layerID: id,
                                           celID: canvasManager.liveCelContentEdit(onLayer: id)?.celID)
                }
                host.strokeView.keepsItsPicture = id == activeID
                // §6.4 rides on exactly the same predicate as blanking, which is the point: a host
                // drawing its own pixels is the one place a mask can be applied, and every other
                // host's pixels are inside a composite that has already been clipped. Tying
                // the two together is also what removes the flash at both ends — the clip arrives
                // the moment the host starts drawing itself and leaves the moment `full` takes over,
                // rather than on the touch events, which are a beat early and a beat late.
                host.setContentMask(drawsItself && id == activeID ? mask : nil)
            }
            // Trap 2 keeps a lifted stroke on `.midStroke` until the bake lift asked for lands, so
            // this is that landing, not the touch-up — releasing it any earlier would drop the clip
            // while the host is still the thing on screen.
            if presentation != .midStroke { liveMaskImage = nil }
            sandwichPresentation = presentation
            // Every presentation puts an image carrying the paper in `belowView` — `full` at rest,
            // `below` otherwise — so from here the `paperView` would be a second copy of it.
            paperIsNowPaintedBy(true)
        }

        /// The live transform edit the canvas draws as bands, or nil — a floating piece's edit draws
        /// its own picture (`LiveTransformEdit.movesBands`).
        private var movingBandsEdit: LiveTransformEdit? {
            canvasManager.liveTransformEdit.flatMap { $0.movesBands ? $0 : nil }
        }

        /// **Where the live picture should be cut this pass**: around the runs `edit` moves, by id,
        /// or at the hosts that draw (`hostCut`).
        private func wantedLiveCut(for edit: LiveTransformEdit?, tree: [RenderNode]? = nil) -> LivePairCut? {
            let frame = canvasManager.currentFrame
            if let edit {
                let layers = canvasManager.layers
                return .aroundRuns(canvasManager.liveTransformRuns(edit, atFrame: frame, tree: tree)
                    .map { run in run.map { layers[$0].id } })
            }
            return hostCut(in: tree ?? canvasManager.renderTree(atFrame: frame))?.cut
        }

        /// **The pair's cut at the hosts that draw themselves** (`CanvasManager.liveHostRun`) and the
        /// run it was made from: between two halves where the layers above them composite onto
        /// transparency exactly, over one picture of the rest of the frame where they do not
        /// (`CanvasManager.liveHostsSitBetweenTheHalves`, TODO (160)). Nil when no host draws.
        ///
        /// An effect layer that draws (`CanvasManager.liveMaskHosts`, TODO (17)) is never in `run`, the
        /// leaves the composite leaves out: its grade stays in the one picture under it and its host
        /// draws only the ink that picture does not hold yet, over it — so with one up the cut is over
        /// the hosts, the owner's *"rendering only the brush stroke without the compositing"*.
        ///
        /// `hidden` is the leaves the picture leaves out: the run around the hosts, and over them only
        /// those whose hosts draw their committed ink themselves (`CanvasManager.leavesLeftOutOfThePicture`,
        /// TODO 190) — a plain active layer stays in the picture, under the layers above it.
        private func hostCut(in tree: [RenderNode]) -> (cut: LivePairCut, run: [Int], hidden: [Int])? {
            let run = canvasManager.liveHostRun(tree: tree)
            let masks = canvasManager.liveMaskHosts(tree: tree)
            guard !run.isEmpty || !masks.isEmpty else { return nil }
            let frame = canvasManager.currentFrame
            let id = { (index: Int) in self.canvasManager.layers[index].id }
            let ids = (run + masks).map(id)
            if masks.isEmpty && canvasManager.liveHostsSitBetweenTheHalves(run, in: tree) {
                return (.aroundHost(frame: frame, layerIDs: ids), run, run)
            }
            let hidden = canvasManager.leavesLeftOutOfThePicture(run: run)
            return (.overHost(frame: frame, layerIDs: ids, hiding: hidden.map(id)), run, hidden)
        }

        /// **A transform edit's bands, on screen and re-posed to where the model has the edit now** —
        /// the whole per-update cost of TODO (125)'s drag on the main thread: one walk for the maps and
        /// one Core Animation transform per moving band. Each band then redraws the window it now covers
        /// off the main thread (`LiveBandView.move`), so the render server never holds a canvas-sized band.
        ///
        /// Each moving band was composited with its run's ink shown through `mintMaps`; the transform
        /// is the delta from there to the map the walk resolves now — `LiveLayerTransform.viewMap`,
        /// the vector float's own conjugation, so the projective case (a Distort box) is the same
        /// path. Static bands between runs are shown untransformed. Read from the model rather than
        /// from the gesture, so whatever writes the pose — the box, a take, an undo while the bands
        /// are still up — is what the band shows; and through the pose a graph-node drag holds off
        /// the document (`CanvasManager.livePose`), which is the one pose the model has not yet got.
        private func showMovingBands(_ picture: LivePicture, editIsLive: Bool) {
            guard let container = containerView, let edit = picture.edit,
                  case .aroundRuns(let ids) = picture.cut else { return }
            let middle = Array(picture.bands.dropFirst().dropLast())
            while bandViews.count < middle.count {
                let view = LiveBandView()
                view.presenter = presenter
                view.translatesAutoresizingMaskIntoConstraints = false
                container.insertSubview(view, belowSubview: aboveHalfView ?? view)
                NSLayoutConstraint.activate([
                    view.topAnchor.constraint(equalTo: container.topAnchor),
                    view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                    view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                ])
                bandViews.append(view)
            }
            let layers = canvasManager.layers
            let runs = ids.map { run in run.compactMap { id in layers.firstIndex { $0.id == id } } }
            let maps = canvasManager.liveTransformMaps(edit, runs: runs, atFrame: canvasManager.currentFrame,
                                                       holding: canvasManager.liveEdit)
            let size = canvasManager.canvasSize ?? .zero
            // Bands at a Render Resolution below full are magnified bilinear, as the halves are.
            let smooth = picture.below.map { $0.size != size } ?? false
            var moved = false
            for (index, view) in bandViews.enumerated() {
                let image = index < middle.count ? middle[index] : nil
                view.show(image, cel: index == 0 ? picture.celBand : nil, smooth: smooth)
                guard view.isShowing else { continue }
                // Band `index + 1` of the cut: odd bands are runs, run `index / 2`.
                var transform = CATransform3DIdentity
                if index % 2 == 0, index / 2 < maps.count, index / 2 < picture.mintMaps.count,
                   let delta = LiveLayerTransform.viewMap(from: picture.mintMaps[index / 2].homography,
                                                          to: maps[index / 2].homography,
                                                          inBoundsOfSize: size) {
                    transform = delta.catransform3D
                }
                if view.move(to: transform) { moved = true }
            }
            if moved, editIsLive {
                liveMoveCount += 1
                publishCanvasState()
            }
        }

        /// **A picture the document does not hold yet moved** — `CanvasManager.onHeldPictureMoved`: a
        /// graph-node drag's tick (TODO (154)), an adjustable fill's render (TODO (157)), a live
        /// element edit's tick (TODO (173)), or a grade's, a target channel's or a flat colour's (TODO
        /// (179)). Each is re-shown now, and that is the whole of its cost to the canvas: it is held off
        /// the document, so no SwiftUI pass comes. A grade changes the whole picture, so it is drawn whole
        /// (`requestHeldFrame`), and so is a channel or a colour wherever the compositor draws the canvas;
        /// where Core Animation does, an Opacity or a colour is a host's alpha or background, set here.
        ///
        /// The pose re-poses the bands on screen; before they land there is nothing to re-pose, and the
        /// pass that lands them reads the held pose. The fill is drawn by its own host, which the canvas
        /// keeps drawing while the fill is up (`CanvasManager.heldHostLayerIndices`).
        func heldPictureMoved() {
            defer { requestStreamDisplay() }
            if sandwichPresentation == .moving, let picture = livePicture, case .aroundRuns = picture.cut {
                showMovingBands(picture, editIsLive: true)
            }
            var moved = false
            for (layerID, host) in layerHosts {
                let celID = canvasManager.liveFill?.layerID == layerID ? canvasManager.liveFill?.celID : nil
                moved = showLiveFill(on: host, layerID: layerID, celID: celID) || moved
                let editedCelID = canvasManager.liveCelContentEdit(onLayer: layerID)?.celID
                moved = showLiveCelContentEdit(on: host, layerID: layerID, celID: editedCelID) || moved
            }
            if moved {
                liveMoveCount += 1
                publishCanvasState()
            }
            heldFrameLanding.update(held: heldDrawsWholeFrame)
            if heldFrameLanding.phase == .held {
                requestHeldFrame()
            } else if canvasManager.liveEdit?.channel != nil || canvasManager.liveEdit?.channelCurves != nil
                        || canvasManager.liveEdit?.valueFill != nil {
                showHostAlphasAndFills()
            }
            // A derivation the hold changes — an in-between under the Timing slider, or a cel an
            // animation group's graph drag poses: drawn by its host from the hold.
            if canvasManager.liveEdit?.interpolation != nil || canvasManager.liveEdit?.groupPose != nil {
                updateInterpolationPreviews()
            }
            // The drafts the canvas draws and the document does not hold either, whose ticks land here
            // too (TODO (179)): the text box (a keystroke, a panel tick, a drag of the box or a grip), a
            // pending smart shape, and a lifted bitmap's ants, which ride its box. The text box first,
            // so the state the shape's re-lay publishes has the box where it is now.
            updateTextOverlay()
            updateShapeOverlay()
            if canvasManager.floatingPiece?.kind == .move {
                selectionOverlay?.setLiveSelectionTransform(rasterFloatAntsTransform())
            }
        }

        /// **Transfers a committed fill's picture before `endLiveEdit` takes its surface down.** A
        /// vector base is rasterized asynchronously, so its exact visible preview joins the same
        /// `UnlandedInk` set as a finished stroke until that version lands. A raster base can be
        /// installed synchronously, so refresh it first and then let the fill surface go.
        func prepareLiveFillLanding(_ preview: FillPreview, render: CanvasManager.FillRenderResult,
                                    clip: CGPath?, layerID: UUID, celID: UUID) {
            guard let layerIndex = canvasManager.layers.firstIndex(where: { $0.id == layerID }),
                  let celIndex = canvasManager.layers[layerIndex].cels.firstIndex(where: { $0.id == celID }),
                  let host = layerHosts[layerID] else { return }

            let cel = canvasManager.layers[layerIndex].cels[celIndex]
            if let vectorCanvas = cel.vector {
                host.strokeView.vectorCanvas = vectorCanvas
                host.holdCommittedFill(preview, render: render, clip: clip, at: vectorCanvas.version)
            } else {
                host.strokeView.raster = cel.raster
            }
        }

        /// Whether what is held is drawn as the whole frame (`HeldEdit.drawsWholeFrame`).
        private var heldDrawsWholeFrame: Bool {
            canvasManager.liveEdit?.drawsWholeFrame ?? false
        }

        /// **Every host's alpha and flat colour, as the model shows them now** — `reconcileLayerRows`'
        /// own two lines, run on a tick of an Opacity slider or a colour picker (lane A): an approximation
        /// of group opacity Core Animation can draw, and a value layer's background.
        private func showHostAlphasAndFills() {
            let shownFrames = canvasManager.displayedFrames(atFrame: canvasManager.currentFrame)
            for (index, layer) in canvasManager.layers.enumerated() {
                guard let host = layerHosts[layer.id] else { continue }
                showAlphaAndFill(on: host, ofLayerAt: index,
                                 celIndex: canvasManager.activeCelIndex(
                                    inLayer: index, atFrame: shownFrames[index] ?? canvasManager.currentFrame))
            }
        }

        /// **Whether a picture, not this layer's host, draws its committed ink** — an effect layer's always
        /// (its ink is its grade's mask), and a host's over a live picture that holds its leaf (TODO 190,
        /// 20: `LivePairCut.inkOnlyLayerIDs`), where the picture draws the ink at its place in the stack,
        /// under the layers above it. Read off the pair held, not the one wanted, so the host and the
        /// picture on screen agree.
        private func pictureDrawsTheCommittedInk(ofLayerAt index: Int) -> Bool {
            let layer = canvasManager.layers[index]
            return layer.isAnEffectLayer || (livePicture?.cut.inkOnlyLayerIDs.contains(layer.id) ?? false)
        }

        /// One host's alpha and flat colour — `effectiveOpacity` (with group opacity folded in, and the
        /// mask-edit dim) and `valueFillAsShown`, both as the finger holds them where it holds them.
        private func showAlphaAndFill(on host: LayerHostView, ofLayerAt index: Int, celIndex: Int?) {
            // **An effect layer's host never draws its committed ink, on any path** (TODO (17),
            // EFFECT_BACKDROP.md §2.4): a graded vector layer's ink is only the mask of where its grade
            // applies, which the composite alone draws. What the host still shows is the ink no
            // picture holds yet — the live-stroke and pre-bake previews (owner, Dec 3).
            host.inkIsOnlyAMask = pictureDrawsTheCommittedInk(ofLayerAt: index)
                || (canvasManager.layers[index].id == inkOverTheBakeHostID && inkOverTheBakeIsOverABake
                    && !inkOverTheBakeHandsOver)
            let targetAlpha = CGFloat(canvasManager.effectiveOpacity(ofLayer: index))
                * canvasManager.maskEditCanvasDim(forLayerAt: index)
            if host.alpha != targetAlpha { host.alpha = targetAlpha }
            // §4.5's value layer on the live canvas: **a host with a background colour**, and
            // nothing else. Its three content views stay empty — the colour is not in a cel — so
            // the host's own background is what Core Animation draws, full-bleed, in stack order,
            // under `host.alpha` (which already folds in group opacity) and behind
            // `setBlanked`'s mask when the compositor takes over.
            //
            // **`needsCompositorOnCanvas` deliberately gains no clause for this**, and that is the
            // check rather than an omission: a value layer at Normal with no mask is an ordinary
            // opaque leaf, and a flat rect in a flat row of siblings is the one thing Core
            // Animation is good at — so it draws exactly what the compositor would. Give it a
            // blend mode or a mask and the *existing* clauses fire on it like any other leaf, and
            // the sandwich takes over with the resolved solid source. A clause here would have
            // pushed every document containing a flat colour onto the compositor for nothing.
            //
            // **This whole path is the *flat-colour* mode's, and `valueFill` is what confines it
            // there** — not a `kind` test, which is what it would have been if the accessor had
            // not been narrowed. A value layer in effect mode has no colour to paint: it grades
            // the backdrop beneath it, which is a thing one sibling view cannot do to another, so
            // it must be compositor-driven. `Layer.valueFill` answers nil the moment `effect` is
            // set (that is the mode discriminant), the `.map` below therefore yields nil, and the
            // line after it *assigns* that nil — which is the half worth stating, because the
            // failure this would otherwise be is silent: an `if let` here, or a "only write when
            // there is a colour" shortcut, would leave the flat colour the artist picked before
            // the flip painted over the grade for the rest of the session, and it would look like
            // the effect simply not working. The write is unconditional-when-different, so the
            // flip clears it on the same pass the mode changes.
            //
            // Nothing else is needed to make the grade appear: `needsCompositorOnCanvas`'s
            // *effect* clause (phase 9a) fires on the leaf, the sandwich engages, and `full` is
            // the graded composite. That clause reads `RenderNode.effect`, which the derivation
            // sets from the same `layerEffect` accessor, so the two answers cannot disagree —
            // "this host paints no colour" and "the compositor is on" are one condition read
            // twice, and `EffectLayerLogicTests` pins both halves.
            //
            // Resolved at `currentFrame` for `leafSnapshots`' reason: the frame is the argument a
            // later keyframe phase needs, and reading it here too keeps the live canvas and the
            // composite asking the same question. Gated on `celIdx` for the same reason the
            // snapshot is — a layer with no block at this frame contributes nothing at it.
            let fillColour = (celIndex == nil ? nil : canvasManager.valueFillAsShown(ofLayer: index)).map {
                PixelOps.uiColor(from: $0.resolvedColor(atFrame: canvasManager.currentFrame).color)
            }
            if host.backgroundColor != fillColour { host.backgroundColor = fillColour }
        }

        // MARK: Display-only streams, composited at their own layers (TODO (177))

        private var streamDisplaySurface: WindowSurfaceView?
        private var hasInPlaceStreams = false

        private func reconcileStreamDisplay() {
            let streams = canvasManager.inPlaceStreams()
            hasInPlaceStreams = !streams.isEmpty
            let byLayer = Dictionary(uniqueKeysWithValues: streams.map { (canvasManager.layers[$0.layerIndex].id, $0.ids) })
            for (id, host) in layerHosts { host.strokeView.streamIDsDrawnByComposite = byLayer[id] ?? [] }
            guard hasInPlaceStreams else {
                streamDisplaySurface?.removeFromSuperview()
                streamDisplaySurface = nil
                floatingOverlay?.setPictureComposited(false)
                return
            }
            requestStreamDisplay()
            frontStreamDisplay()
        }

        /// One O(1) request; the recipe and transient sources are read only when the worker frees.
        private func requestStreamDisplay() {
            guard hasInPlaceStreams, let container = containerView else { return }
            let surface: WindowSurfaceView
            if let existing = streamDisplaySurface { surface = existing }
            else {
                surface = WindowSurfaceView(queue: Coordinator.sandwichQueue)
                container.addSubview(surface)
                streamDisplaySurface = surface
            }
            surface.present { [weak self] in self?.mintStreamDisplay() }
        }

        /// Keep legacy On Top hosts over this display, and all chrome/ghosts over the artwork.
        private func frontStreamDisplay() {
            guard let surface = streamDisplaySurface, let container = containerView else { return }
            let chrome: [UIView?] = [onionSkinView, paddingCoverView, selectionOverlay,
                transformOverlay, puppetOverlay, guideOverlay, floatingOverlay, shapeOverlay, textOverlay, textTransformOverlay, timingInkView]
            let ids = Set(chrome.compactMap { $0 }.map(ObjectIdentifier.init))
            let orderedChrome = container.subviews.filter { ids.contains(ObjectIdentifier($0)) }
            container.bringSubviewToFront(surface)
            for index in canvasManager.onTopStreamLayerIndices() {
                if let host = layerHosts[canvasManager.layers[index].id] { container.bringSubviewToFront(host) }
            }
            floatingOverlay?.setPictureComposited(!surface.isHidden && canvasManager.shownFloatingPiece?.kind == .move)
            for overlay in orderedChrome { container.bringSubviewToFront(overlay) }
        }

        private typealias StreamLiquifySource = (gesture: UUID, layerIndex: Int, layerID: UUID, celID: UUID)

        /// Transient sources enter at their layer before every blend, mask, effect and Guide.
        /// These values are frozen at mint time; no view or mutable cel crosses to the worker.
        private func streamDisplaySources() -> (values: [UUID: PixelOps.CelDisplay], bounds: CGRect, liquify: StreamLiquifySource?) {
            var values: [UUID: PixelOps.CelDisplay] = [:]
            var bounds = CGRect.null
            var liquify: StreamLiquifySource?
            let size = canvasManager.canvasSize ?? .zero
            for (id, host) in layerHosts {
                if let source = host.strokeView.displaySource {
                    values[id] = source.value
                    bounds = bounds.union(source.bounds)
                }
            }
            for edit in canvasManager.liveCelContentEdits {
                guard let index = canvasManager.layers.firstIndex(where: { $0.id == edit.layerID }),
                      let celIndex = canvasManager.displayedCelIndex(inLayer: index, atFrame: canvasManager.currentFrame),
                      canvasManager.layers[index].cels[celIndex].id == edit.celID else { continue }
                var value = values[edit.layerID] ?? PixelOps.CelDisplay()
                let placement = canvasManager.celContentPlacement(forLayerID: edit.layerID)
                value.drawOverlays = edit.displaySource(placement: placement, canvasSize: size)
                values[edit.layerID] = value
                bounds = bounds.union(edit.displayedBounds(placement: placement))
                if let frame = edit.liquify { liquify = (frame.gesture, index, edit.layerID, edit.celID) }
            }
            if let fill = canvasManager.liveFill, let render = fill.render {
                var value = values[fill.layerID] ?? PixelOps.CelDisplay()
                let clip = fill.clip
                value.drawOverlays = { _, content in
                    guard let preview = render.preview(clippedTo: clip) else { return false }
                    let sx = content.width / size.width, sy = content.height / size.height
                    preview.image.draw(in: CGRect(x: content.minX + preview.rect.minX * sx,
                        y: content.minY + preview.rect.minY * sy,
                        width: preview.rect.width * sx, height: preview.rect.height * sy))
                    return true
                }
                values[fill.layerID] = value
                bounds = bounds.union(render.window.rect)
            }
            if let float = canvasManager.vectorFloat, float.wantsLatch {
                let pose = liveVectorFloatPose ?? Self.pose(of: float)
                let written = CanvasManager.floatPictureMap(of: float, transform: float.frame.transform,
                    aspect: float.frame.aspect, stretchAxis: float.frame.stretchAxis, distort: float.distort)
                let shown = CanvasManager.floatPictureMap(of: float, transform: pose.transform,
                    aspect: pose.aspect, stretchAxis: pose.stretchAxis, distort: pose.distort)
                let delta = written.inverse.map { PoseMap(shown * $0) } ?? PoseMap(CGAffineTransform.identity)
                for part in float.parts where part.isShown {
                    guard let vector = canvasManager.vectorCanvas(of: part) else { continue }
                    let mappings = canvasManager.celPoseMaps(vector.elements, layerID: part.layerID,
                        celID: part.celID, atFrame: canvasManager.currentFrame)
                    let elements = vector.elements.compactMap { element -> VectorElement? in
                        let map = part.insideIDs.contains(element.id) ? part.poses[element.id] : mappings[element.id]
                        let posed = map.flatMap { VectorCanvas.posing(element, through: $0) } ?? element
                        return part.insideIDs.contains(element.id) ? VectorCanvas.posing(posed, through: delta) : posed
                    }
                    let before = vector.elements.filter { part.insideIDs.contains($0.id) }
                    let after = elements.filter { part.insideIDs.contains($0.id) }
                    if let old = CanvasManager.localBounds(of: before) { bounds = bounds.union(old) }
                    if let new = CanvasManager.localBounds(of: after) { bounds = bounds.union(new) }
                    let refs = Set(vector.streams.filter(\.rendersInPlace).map(\.id))
                    var value = values[part.layerID] ?? PixelOps.CelDisplay()
                    value.vector = vector.freezeDisplay(referenceIDs: refs,
                        replacing: elements, unsuppressing: part.insideIDs)
                    values[part.layerID] = value
                }
            }
            if let piece = canvasManager.shownFloatingPiece, piece.kind == .move {
                var value = values[piece.sourceLayerID] ?? PixelOps.CelDisplay()
                value.replacingBase = piece.remainderPreview
                value.drawOverlays = { cg, content in
                    cg.saveGState()
                    cg.translateBy(x: content.minX, y: content.minY)
                    cg.scaleBy(x: content.width / size.width, y: content.height / size.height)
                    let completed = PixelOps.drawFloatingPiece(piece, into: cg, clippedTo: cg.boundingBoxOfClipPath)
                    cg.restoreGState()
                    return completed
                }
                values[piece.sourceLayerID] = value
                if liquify?.layerID == piece.sourceLayerID { liquify = nil }
                let original = CGRect(x: -piece.baseSize.width / 2, y: -piece.baseSize.height / 2,
                                      width: piece.baseSize.width, height: piece.baseSize.height)
                    .applying(piece.liftTransform.affineTransform)
                bounds = bounds.union(original).union(piece.canvasQuad.boundingBox)
            }
            for entry in canvasManager.inPlaceStreams() {
                let id = canvasManager.layers[entry.layerIndex].id
                if values[id]?.vector == nil {
                    var value = values[id] ?? PixelOps.CelDisplay()
                    value.vector = entry.vector.freezeDisplay(referenceIDs: entry.ids)
                    values[id] = value
                }
            }
            return (values, bounds, liquify)
        }

        private func mintStreamDisplay() -> WindowSurfaceView.Frame? {
            let sources = streamDisplaySources()
            guard hasInPlaceStreams, let size = canvasManager.canvasSize,
                  let display = canvasManager.makeStreamDisplayRecipe(display: sources.values,
                                                                       transientBounds: sources.bounds,
                    sizing: heldDrawsWholeFrame ? .dragPreview : .liveComposite)
            else { streamDisplaySurface?.isHidden = true; return nil }
            let scale = CGAffineTransform(scaleX: size.width / (display.recipe.window?.frameSize.width ?? size.width),
                                          y: size.height / (display.recipe.window?.frameSize.height ?? size.height))
            let budget = canvasManager.frameBaker.budgetBytes
            let canPresent: (@MainActor () -> Bool)?
            if let source = sources.liquify,
               let sourceDisplay = sources.values[source.layerID],
               case .cel(let cel)? = display.recipe.leaves[source.layerIndex]?.content,
               cel.identity.celID == source.celID, cel.display?.identity == sourceDisplay.identity {
                let project = canvasManager.projectID
                let frame = display.recipe.frame
                let layerID = source.layerID, celID = source.celID
                let gesture = source.gesture
                // A prepared tick can show while the same gesture requests a newer one.
                canPresent = { [weak self] in
                    guard let manager = self?.canvasManager, manager.projectID == project,
                          manager.currentFrame == frame,
                          let held = manager.heldLiquify, held.layerID == layerID, held.celID == celID,
                          held.gesture == gesture,
                          let layer = manager.layers.firstIndex(where: { $0.id == layerID }),
                          let index = manager.displayedCelIndex(inLayer: layer, atFrame: frame) else { return false }
                    return manager.layers[layer].cels[index].id == celID
                }
            } else {
                canPresent = nil
            }
            return WindowSurfaceView.Frame(window: display.core, placement: scale, draw: { cg in
                guard let image = display.recipe.composite(budgetBytes: budget) else { return nil }
                PaddingCoverView.marginGrey.setFill()
                cg.fill(CGRect(origin: .zero, size: display.core.size))
                UIImage(cgImage: image, scale: 1, orientation: .up).draw(in:
                    display.buffer.offsetBy(dx: -display.core.minX, dy: -display.core.minY))
                return display.core
            }, canPresent: canPresent, finished: { [weak self] shown in
                guard shown else { return }
                self?.frontStreamDisplay()
            })
        }

        // MARK: The held frame — a grade, a channel or a flat colour under the finger (TODO (179))

        /// **Asks for the whole frame as the finger holds it** — the document's own walk with the hold
        /// resolved in (`makeFrameRecipe(holding:)`), composited at the live size off the main
        /// thread and drawn into a canvas-sized surface pair (`WindowSurfaceView`). The surface's
        /// `LatestWins` keeps one composite in flight and mints the next against the newest value when
        /// it lands, so the preview runs exactly as fast as the device can composite the frame — and
        /// presenting into surfaces the render server has already mapped hands Core Animation nothing
        /// new per picture, which is what bounds `backboardd` (PERFORMANCE.md §29).
        ///
        /// On `sandwichQueue`, one draw at a time.
        private func requestHeldFrame() {
            guard let container = containerView else { return }
            let surface: WindowSurfaceView
            if let existing = heldFrameSurface {
                surface = existing
            } else {
                surface = WindowSurfaceView(queue: Coordinator.sandwichQueue)
                // Under the onion skin, the padding cover and the chrome — each fronts itself every pass
                // — and over everything the artwork is drawn in.
                if let onion = onionSkinView, onion.superview === container {
                    container.insertSubview(surface, belowSubview: onion)
                } else {
                    container.addSubview(surface)
                }
                heldFrameSurface = surface
            }
            surface.present { [weak self] in self?.mintHeldFrame() }
        }

        /// One held frame, minted when the surface is free: the recipe of the frame the playhead is on
        /// now, with whatever is held now. Nil before there is a canvas.
        ///
        /// **At half detail on a big scene** (`RenderSizing.dragPreview`, the owner's 2026-10-12 ruling):
        /// a quarter of the pixels to composite and a quarter of the surface, stretched over the canvas
        /// with a linear filter so it reads as soft rather than blocky — the reduced composite's rule in
        /// `updateSandwich`. The lift's picture is the bake, at full detail.
        ///
        /// **The picture replaces the canvas rather than covering it.** The composite carries the paper
        /// but not what is behind the paper — the margin's grey, which is also what shows through a
        /// document whose paper is off — so the surface is filled with that first. Drawn over the old
        /// picture with transparency left in it, the ink a grade had just faded out would still show.
        private func mintHeldFrame() -> WindowSurfaceView.Frame? {
            let frame = canvasManager.currentFrame
            let streamSources = hasInPlaceStreams ? streamDisplaySources().values : [:]
            guard let canvasSize = canvasManager.canvasSize,
                  let recipe = canvasManager.makeFrameRecipe(atFrame: frame, includeBackground: true,
                                                             sizing: .dragPreview,
                                                             holding: canvasManager.liveEdit, liveDisplay: streamSources)
            else { return nil }
            heldFrameMintedAt = frame
            let window = CGRect(origin: .zero, size: recipe.canvasSize)
            let placement = CGAffineTransform(scaleX: canvasSize.width / window.width,
                                              y: canvasSize.height / window.height)
            heldFrameSurface?.layer.magnificationFilter = window.size == canvasSize ? .nearest : .linear
            let budget = canvasManager.frameBaker.budgetBytes
            let backdrop = PaddingCoverView.marginGrey
            return WindowSurfaceView.Frame(window: window, placement: placement, draw: { cg in
                guard let image = PlaybackTrace.span(.heldFrameComposite, {
                    recipe.composite(budgetBytes: budget)
                }) else { return nil }
                backdrop.setFill()
                cg.fill(window)
                UIImage(cgImage: image, scale: 1, orientation: .up).draw(in: window)
                return window
            }, finished: { [weak self] shown in
                guard shown, let self else { return }
                self.heldFrameCount += 1
                self.publishCanvasState()
            })
        }

        /// **One pass's answer for the held frame**: `key` is the key the canvas is on (nil when the
        /// compositor is not drawing it), `pictureIsCurrent` whether what it shows under the held frame
        /// is of that key. Takes the frame down once it has landed, keeps it over everything else while
        /// it is up, and asks for the frame the playhead is on when a take has moved it.
        private func landHeldFrame(key: SandwichKey?, pictureIsCurrent: Bool) {
            heldFrameLanding.update(held: heldDrawsWholeFrame)
            heldFrameLanding.pass(key: key, pictureIsCurrent: pictureIsCurrent)
            guard heldFrameLanding.isUp else {
                guard let surface = heldFrameSurface else { return }
                surface.removeFromSuperview()
                heldFrameSurface = nil
                heldFrameMintedAt = nil
                publishCanvasState()
                return
            }
            // `reconcileLayers` may have fronted the hosts and the halves this pass; the onion skin,
            // the padding cover and the chrome front themselves after it.
            if let surface = heldFrameSurface { surface.superview?.bringSubviewToFront(surface) }
            if heldFrameLanding.phase == .held, heldFrameMintedAt != canvasManager.currentFrame {
                requestHeldFrame()
            }
        }

        /// Shows on `host` the adjustable fill's picture when it lands on `celID` of `layerID`, and
        /// nothing otherwise (`CanvasManager.liveFill`). Returns whether the host's picture changed.
        @discardableResult
        private func showLiveFill(on host: LayerHostView, layerID: UUID, celID: UUID?) -> Bool {
            let live = canvasManager.liveFill.flatMap { $0.layerID == layerID && $0.celID == celID ? $0 : nil }
            return host.showFill(live?.render, clip: live?.clip)
        }

        /// **What an eraser stroke shows its removal against: the layer's picture as the stroke will land on it.** That
        /// is the cel's own picture, except while this layer's Liquify lift computes: a stroke started then lands on the
        /// lift's pixels (owner, Dec 6), which only the live picture shows yet — so the removal is punched out of that
        /// (at the screen's resolution) until the lift lands, when the host rebinds and the scratch takes the lifted
        /// picture (`StrokeScratch.rebase`). A layer drawn through a pose keeps the cel's picture until then: the live
        /// picture is in canvas space, the scratch in the layer's.
        private func eraserBackdrop(layerID: UUID, image: UIImage?, size: CGSize?) -> CelContentPicture? {
            guard let size else { return nil }
            if let held = canvasManager.heldLiquify, held.lifting, held.layerID == layerID,
               let frame = held.shown?.liquify, frame.placement.ink == nil, frame.placement.backing == nil {
                return CelContentPicture(size: size, window: frame.picture.window, backing: nil,
                                         ink: .rendered(frame.picture.image))
            }
            return image.map {
                CelContentPicture(size: size, window: CGRect(origin: .zero, size: size), backing: nil, ink: .rendered($0))
            }
        }

        /// Shows on `host` the live element edit's window when it is on `celID` of `layerID`, and
        /// takes down whatever the host was showing otherwise (`CanvasManager.liveCelContentEdits`, TODO
        /// (173)). Returns whether the host's picture changed.
        @discardableResult
        fileprivate func showLiveCelContentEdit(on host: LayerHostView, layerID: UUID, celID: UUID?,
                                            landing: LiveCelContentEdit? = nil) -> Bool {
            let live = canvasManager.liveCelContentEdit(onLayer: layerID).flatMap {
                $0.celID == celID ? $0 : nil
            }
            // A lift's notification precedes SwiftUI reconciliation; observe the actual committed
            // cel before retiring its held window, including changed backing with unchanged ink.
            if let index = canvasManager.layers.firstIndex(where: { $0.id == layerID }),
               let at = canvasManager.displayedCelIndex(inLayer: index, atFrame: canvasManager.currentFrame) {
                let cel = canvasManager.layers[index].cels[at]
                host.strokeView.observeCelContent(cel)
                let expectedBaked = bakedSourceToDisplay(layerIndex: index, celIndex: at)
                if !host.isBlanked && !host.isHidden {
                    if host.displayedBakedSource !== expectedBaked || !host.strokeView.hasDisplayedRaster(cel.raster) {
                        switch prepareHostPictures([layerID]) {
                        case .success(let pictures): installHostPictures(pictures)
                        case .failure: canvasManager.raise(.drawingSourceUnavailable); return false
                        }
                    }
                } else {
                    host.installBaked(source: nil, image: nil)
                    host.strokeView.bindContent(raster: cel.raster, vector: cel.vector)
                }
            }
            return host.strokeView.showHeldEdit(live, landing: landing)
        }

        // MARK: §6.4's live mask

        /// The mask clipping the active layer, resolved at the current stroke's first touch and held
        /// unchanged until it lifts — **§6.4's "the mask is static for the duration of a stroke"**,
        /// stored rather than recomputed because that is the whole of the guarantee. Nil when nothing
        /// clips the active layer, which is almost every document.
        private var liveMaskImage: CGImage?

        /// The last coverage turned into an image, and the coverage it came from.
        ///
        /// **The cache is here rather than on `ResolvedMask`, deliberately.** One `ResolvedMask` is
        /// shared by every layer using it and is read from the pair's off-main rebuild, so a
        /// `lazy var` filled in on first access there is a data race — which is why
        /// `makeMaskImage()` is a method, and it must stay one.
        ///
        /// Identity is a sound key *because the entry retains the mask it keys on*: `MaskResolver`'s
        /// own cache hands back the same object for the same masks over the same content versions and
        /// a new one for anything else, so `===` answers "the same coverage" — but only while the old
        /// object cannot be deallocated and a new one land at its address. The same ABA hazard
        /// `LayerContentVersion` documents, closed the same way.
        private var liveMaskCache: (mask: ResolvedMask, image: CGImage)?

        /// What the current layer's live mask is this pass, as the main thread may know it.
        enum LiveMaskAnswer {
            /// Nothing clips the layer.
            case none
            case ready(CGImage)
            /// Being resolved off the main thread; whoever shows it keeps what it shows meanwhile.
            case pending
            case failed
        }

        /// The coverage the off-main resolve in flight is for, so a pass asking again does not restart it.
        private var liveMaskInFlight: AnyHashable?
        private var liveMaskJobKey: JobKey { JobKey("CanvasView.liveMask", ObjectIdentifier(self)) }

        /// **The current layer's live mask, never resolved on the main thread** (SCHEDULER.md rule 1,
        /// TODO (18)). Picking an effect on a vector layer clips it to its own ink (TODO (92)), and the
        /// ghost asked `resolveLiveMask` for that coverage every pass — a canvas-sized resolve and mask
        /// image on main, 22 s at 5000² in a Debug build (sampled). The cache answers on main; a miss
        /// goes to the scheduler as visible R2 work, the screen keeps the ghost it shows until the mask
        /// is whole, and the landing asks again, which is then a hit. Run every pass, onion skin or not,
        /// so the stroke's own start (`prepareStroke`) finds the coverage resolved.
        @discardableResult
        func updateLiveMask() -> LiveMaskAnswer {
            let index = canvasManager.currentLayerIndex, frame = canvasManager.currentFrame
            guard canvasManager.layers.indices.contains(index),
                  let masks = RenderNode.masksClipping(leafAt: index, in: canvasManager.renderTree(atFrame: frame)),
                  !masks.isEmpty else { return .none }
            guard let recipe = canvasManager.liveMaskRecipe(atFrame: frame, preparing: [:]) else { return .failed }
            guard let cached = MaskResolver.cachedCoverage(for: masks, of: recipe) else { return .none }
            if let hit = cached.hit, let held = liveMaskCache, held.mask === hit { return .ready(held.image) }
            guard liveMaskInFlight != cached.key else { return .pending }
            liveMaskInFlight = cached.key
            let key = cached.key
            Scheduler.shared.submit(Job(key: liveMaskJobKey, jobClass: .soon, name: "live mask", visible: true,
                                        work: { context -> (mask: ResolvedMask, image: CGImage)? in
                try context.checkpoint()
                guard case .success(let resolved?) = MaskResolver.coverage(for: masks, of: recipe) else { return nil }
                try context.checkpoint()
                return resolved.makeMaskImage().map { (resolved, $0) }
            }, land: { [weak self] made in
                guard let self, self.liveMaskInFlight == key else { return }
                self.liveMaskInFlight = nil
                guard let made else { return }
                self.liveMaskCache = made
                self.updateOnionSkin()
            }))
            return .pending
        }

        /// The coverage clipping one layer, as an image `CALayer.mask` can apply.
        ///
        /// **`makeFrameRecipe` is what makes this agree with the compositor rather than merely
        /// resemble it.** `MaskResolver.coverage` keys on the masks plus the content versions of the
        /// layers they read, and a request built here carries the same `maskStacks` (derived from the
        /// whole tree, not from a sandwich half) and the same `contentVersions` as the three the
        /// rebuild composites — so this call and the compositor's hit the same cache entry and get
        /// back the same object. Not an equal mask: the same one.
        ///
        /// **`RenderSizing.liveComposite` is the other half of that claim, and without it the
        /// sentence above was true only at Full.** `MaskResolver.CacheKey` carries width and height,
        /// so a native-size resolve here and a reduced one in `makeSandwichRecipe` are two entries —
        /// two `ResolvedMask`s over two
        /// disjoint sets of canvas-sized `PixelOps.rasterize` flattens, evicting each other inside one
        /// budget, on exactly the documents that have masks to resolve.
        ///
        /// The recipe lets the shared mask cache answer before any source pixels are resolved.
        /// A miss resolves only the mask's dependencies; unrelated leaves do no pixel work.
        private func resolveLiveMask(forLayerAt index: Int, atFrame frame: Int,
                                     preparing cels: [UUID: Cel] = [:]) -> Result<CGImage?, MaskResolver.Failure> {
            // The same frame the request below is built at, and it has to be: the two are compared
            // against each other by `MaskResolver`'s cache, so a tree derived at one frame and a
            // request at another would be a cache key describing a document that never existed.
            // **A grade's own-ink mask clips the grade, not the stroke** (`MaskSource.ink`, TODO (17)):
            // the stroke on an effect layer is its live preview in its own colour (owner, Dec 3), and
            // clipped by the ink already on the layer it would show nowhere new — the first stroke
            // nowhere at all. Every other mask still clips it.
            guard let masks = RenderNode.masksClipping(leafAt: index,
                                                       in: canvasManager.renderTree(atFrame: frame))?
                    .filter({ $0.sources.isEmpty || !$0.sources.allSatisfy { if case .ink = $0 { return true } else { return false } } }),
                  !masks.isEmpty else { return .success(nil) }
            guard let recipe = canvasManager.liveMaskRecipe(atFrame: frame, preparing: cels)
            else { return .failure(.sourceUnavailable) }
            return MaskResolver.coverage(for: masks, of: recipe).flatMap { resolved in
                // Deleted sources remain neutral under the existing mask contract.
                guard let resolved else { return .success(nil) }
                if let cached = liveMaskCache, cached.mask === resolved { return .success(cached.image) }
                guard let image = resolved.makeMaskImage() else { return .failure(.sourceUnavailable) }
                liveMaskCache = (mask: resolved, image: image)
                return .success(image)
            }
        }

        // MARK: The cache key

        // `LayerContentVersion` — one layer's pixels at one frame, by model identity — used to be
        // declared here. It moved to `RenderRequest.swift` in phase 6, unchanged, when
        // `MaskResolver`'s cache turned out to need exactly the same answer; the request carries it
        // for both. Its doc comment carries the reasoning this key exists at all.

        // What §5.2's cached composites depend on is `SandwichKey`, which lives in its own file so
        // that a logic test can reach it — see there for the field list, for why `frame` is not one
        // of them, and for the same rule that governs `InterpolationPreviewKey` above: every
        // evaluation input, and nothing that moves per dab. What this file still owns is the
        // *builder* below, because two of the fields it fills are coordinator state.

        /// The active layer's content version as of the first key built after a vector text edit
        /// opened, and the layer it belongs to. Nil whenever no such edit is live.
        ///
        /// **Latched forward, not backward, and that is the difference from `isSandwichStrokeLive`.**
        /// A dab publishes nothing, so holding the *previous* pass's version is exactly right for a
        /// stroke. Opening a text edit does the opposite: it sets `VectorCanvas.editingElementID`,
        /// which invalidates, so the previous pass's version is the one that still had the object in
        /// the flatten — freezing against it would leave the committed glyphs composited underneath
        /// the live editor, i.e. the artist would see their text twice. So the first key after the
        /// session opens is computed fresh and *then* held for the rest of it.
        private var textEditHeldContent: (layerIndex: Int, content: LayerContentVersion?)?

        /// The moving leaves' content versions as of the first key built after a transform edit
        /// began, and the edit they belong to. Nil whenever no edit is live.
        ///
        /// **Latched forward, as the text edit's is**, and for the same kind of reason: the edit's
        /// first pass has already been asked for its runs, so the versions are taken then and held
        /// for the rest of the gesture. Every tick of the drag moves a moving leaf's pose and so its
        /// version; held, the key stands still, no rebuild is queued per tick, and the bands minted
        /// once are re-posed instead (TODO (125)). A leaf that joins the runs later — a take crossing
        /// into another block — is latched when it joins.
        private var transformEditHeldContent: (edit: LiveTransformEdit, contents: [Int: LayerContentVersion?])?

        /// **The whole of this function is the states in which a layer's content version is held
        /// rather than read.** Everything else — the tree, every other layer's version, the
        /// resolution and the paper — is `CanvasManager.sandwichKey(atFrame:…)`, which lives beside
        /// `makeSandwichRecipe` so the key and the recipe cannot be built from different frames. `tree`
        /// is handed on rather than re-derived because `reconcileLayers` already has it.
        private func makeSandwichKey(tree: [RenderNode]) -> SandwichKey {
            let frame = canvasManager.currentFrame
            let active = canvasManager.currentLayerIndex
            // `ADD_TEXT.md` §4 rule 5, the belt to rule 4's braces: a text edit session bumps the
            // canvas exactly twice (open, commit) on its own, and this stops anything *else* — a
            // timeline tick is the case §4 names — moving the key mid-session and paying for the
            // 276 ms snapshot `RenderRequest` records as the expensive half of a composite.
            let textEditLive = canvasManager.isTextEditLive
            if !textEditLive { textEditHeldContent = nil }

            var held: [Int: LayerContentVersion?] = [:]
            // **The active layer's content version is in the key only while no stroke is in
            // progress, and that one clause is both halves of the contract.** During a dab the
            // version is held at whatever it was when the dab started, so stamping invalidates
            // nothing and the compositor stays off the drawing path (§2 forbids it being on it).
            // On lift it goes live again, the key moves, and the canvas snaps to the exact
            // composite. Held rather than elided so that *starting* a stroke does not move the key
            // either — the state switch has to be an image swap, not a rebuild.
            if isSandwichStrokeLive, let contents = sandwichKey?.contents, contents.indices.contains(active) {
                held[active] = contents[active]
            } else if textEditLive {
                // Latched forward: the first key of the session is computed fresh and then held. One
                // extra `contentVersion` for one layer, once per session, and it resolves its own
                // pose map because there is no loop here to hoist one out of.
                if let latch = textEditHeldContent, latch.layerIndex == active {
                    held[active] = latch.content
                } else {
                    let fresh = canvasManager.contentVersion(ofLayer: active, atFrame: frame)
                    textEditHeldContent = (active, fresh)
                    held[active] = fresh
                }
            }
            if let edit = movingBandsEdit {
                var latch = transformEditHeldContent?.edit == edit ? transformEditHeldContent!.contents : [:]
                for leaf in canvasManager.liveTransformRuns(edit, atFrame: frame, tree: tree).joined()
                where latch[leaf] == nil {
                    latch[leaf] = canvasManager.contentVersion(ofLayer: leaf, atFrame: frame)
                }
                transformEditHeldContent = (edit, latch)
                held.merge(latch) { current, _ in current }
            } else {
                transformEditHeldContent = nil
            }
            return canvasManager.sandwichKey(atFrame: frame, activeLayerIndex: active,
                                             holding: held, tree: tree)
        }

        // MARK: Rebuilding

        /// The window surfaces' draws that are not the baked frame's — the stream display and the held
        /// frame — off the main thread, one at a time. The live pair's rebuilds are scheduler answers
        /// (`sandwichRebuilds`), the whole of each off the main thread: `RenderRequest` is a pure value
        /// and `SandwichRecipe` the instruction for building one, so the only main-thread work left is
        /// minting the recipe — O(layers), no pixel — and the assignment on the way back.
        private static let sandwichQueue = DispatchQueue(label: "com.paintapp.CanvasView.sandwich",
                                                         qos: .userInitiated)
        /// The live pair's rebuilds and the eyedropper's picks take turns (`LatestWins`' group): two
        /// canvas-sized composites of one canvas are never in flight at once.
        static let compositeGroup = AnyHashable("canvas.composite")

        /// Asks the baker for this frame's finished picture, and holds it.
        ///
        /// **A miss leaves everything alone**, which is the whole of §2.10 in one line: the image and
        /// the key it belongs to move together or not at all, so a canvas holding frame 4's picture
        /// while the playhead sits on an unbaked frame 5 goes on showing frame 4 and *says* it is
        /// showing frame 4 — which is what trap 2 in `updateSandwich` reads to decide whether the
        /// rest presentation is ready.
        ///
        /// Gated on the key so that a hit is one dictionary comparison per pass rather than a mint
        /// and a digest. The mint behind `FrameBaker.image(atFrame:)` is O(layers) with no pixel
        /// work, but it is O(layers) on the main thread on every SwiftUI pass, and a canvas at rest
        /// has a great many passes that change nothing.
        private func refreshBakedFull(for key: SandwichKey) {
            let baker = canvasManager.frameBaker
            // Held at the size the window asks for: this frame's, at `displayLevel`. A half-size picture
            // held for a window that now needs the full one is fetched again, and kept until the full one
            // is resident; **a full one held for a window that is back at the half is let go for the
            // half** once that is resident — kept, it is 95 MiB at 5000² the screen does not need, and a
            // graded bake after a zoom could not fit beside it (TODO (18), the playcheck's HSV phase). One the
            // window still needs — play has just stopped, zoomed in — is what the window's part would only repeat.
            guard sandwichFullKey != key || (sandwichFullLevel != baker.displayLevel
                                             && !(sandwichFullLevel == .full && windowLevel == .full)) else { return }
            guard let picture = baker.picture(atFrame: canvasManager.currentFrame) else {
                // **§2.10 from a standing start**: the first engaged pass of a step or a play has no
                // picture held yet, and a frame not baked (or not resident) would leave the hosts
                // drawing — each swapping to its new cel as its render lands, a mix of two frames. The
                // frame the canvas is leaving is the last complete picture; it is held, unclaimed by
                // `sandwichFullKey`, until this frame's bake lands.
                if sandwichFull == nil, let left = frameOfTheLastPass, left != canvasManager.currentFrame,
                   let previous = baker.residentPicture(atFrame: left) {
                    sandwichFull = UIImage(cgImage: previous.image, scale: 1, orientation: .up)
                    sandwichFullFrame = left
                    sandwichFullLevel = previous.level
                    sandwichFullBakeKey = previous.key
                }
                return
            }
            // The ring may still answer the size already held (a full one it has not let go): nothing to swap.
            if sandwichFullKey == key, picture.level == sandwichFullLevel { return }
            // **An edit seen close up comes with its sharp part**: what shows the edit until then — the live pair, or
            // the last picture — is sharp, and the half alone would blur the canvas for the moment the part takes.
            // A frame step does not wait: its half is the new frame, and the frame left is not.
            if sandwichFullKey != nil, sandwichFullKey != key, sandwichFullFrame == canvasManager.currentFrame,
               picture.level == .half, askForTheWindowsPart(of: picture.key) == .reading { return }
            sandwichFull = PlaybackTrace.span(.bakeImageWrap) {
                UIImage(cgImage: picture.image, scale: 1, orientation: .up)
            }
            sandwichFullKey = key
            sandwichFullFrame = canvasManager.currentFrame
            sandwichFullLevel = picture.level
            sandwichFullBakeKey = picture.key
        }

        // MARK: The whole frame under the window

        /// The longest side of the picture under the window surface: 1024 px, a soft stand-in for the
        /// few hundred milliseconds before the surface is redrawn, and one picture of at most 4 MiB for
        /// the render server and the app however big the canvas is (1620 — the iPad 9's window at 2× —
        /// cost the playcheck +50 MiB at its undo peak, which the gate has 31 MiB of room for).
        private static let underPictureSide = 1024
        /// How long a frame stays on screen before its reduced picture is made: a burst of steps
        /// makes one, and playback none (a picture per flip is what filled the render server).
        private static let underPictureSettle: TimeInterval = 0.3

        /// **The whole frame, reduced, behind the window surface** (SCHEDULER_DESIGN.md §4, "Edges").
        /// The surface holds the host's pixels as of its last draw, off the main thread; a pinch out
        /// outruns it, and what the container uncovers has nothing under it until the redraw lands.
        /// This picture lives in `belowView`, which the container moves and scales with everything else
        /// in the same transaction, so the uncovered canvas shows this frame, soft, at once.
        private var underPicture: UIImage?
        /// The `SandwichKey` `underPicture` was made for: it stays under a sharper picture of the same
        /// frame (the level changing) and goes when the frame or its content moves.
        private var underPictureKey: SandwichKey?
        private var underPictureWork: (item: DispatchWorkItem, key: SandwichKey)?

        private func showUnderPicture(of full: UIImage, in belowView: UIImageView) {
            if let key = sandwichFullKey, key == underPictureKey, let under = underPicture {
                if belowView.image !== under { belowView.image = under }
                return
            }
            // Another frame's (or nothing yet): never show it under this one.
            if underPicture != nil { underPicture = nil; underPictureKey = nil }
            if belowView.image != nil { belowView.image = nil }
            guard let key = sandwichFullKey, !canvasManager.framesAreFlipping, let image = full.cgImage else { return }
            if let pending = underPictureWork {
                if pending.key == key { return }
                pending.item.cancel()
                underPictureWork = nil
            }
            let work = DispatchWorkItem { [weak self] in
                Coordinator.bakedFrameQueue.async {
                    let reduced = Coordinator.reduced(image, toLongestSide: Coordinator.underPictureSide)
                    DispatchQueue.main.async { self?.landUnderPicture(reduced, for: key) }
                }
            }
            underPictureWork = (work, key)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.underPictureSettle, execute: work)
        }

        private func landUnderPicture(_ reduced: CGImage?, for key: SandwichKey) {
            if underPictureWork?.key == key { underPictureWork = nil }
            guard let reduced, sandwichFullKey == key else {
                // The frame moved on while it was drawn: the pass that moved it asks again.
                if sandwichFullKey != key { applySandwichPresentationNow() }
                return
            }
            underPicture = UIImage(cgImage: reduced, scale: 1, orientation: .up)
            underPictureKey = key
            applySandwichPresentationNow()
        }

        private func dropUnderPicture(from belowView: UIImageView) {
            underPictureWork?.item.cancel()
            underPictureWork = nil
            underPicture = nil
            underPictureKey = nil
            if belowView.image != nil { belowView.image = nil }
        }

        // MARK: The live pair on screen

        /// **A live presentation waits for its halves** (SCHEDULER.md rule 10): chosen by a pass while
        /// the halves (or a transform edit's bands) it shows were still drawing, or a Move lift's piece
        /// was (`requestVectorFloatLatch`), it is applied — the hosts
        /// blanked or not, the bake taken down — by the pass their last draw brings
        /// (`settlePresentation`), in the turn the set goes up. Until then the screen keeps the last
        /// whole picture. Never for a stroke: ink is never held.
        private var awaitingHalves = false

        /// Every half and band on screen has its newest picture drawn — up, or parked for the set.
        private var halvesAreReady: Bool {
            (belowHalfView?.hasItsPictureReady ?? true) && (aboveHalfView?.hasItsPictureReady ?? true)
                && bandViews.allSatisfy(\.hasItsPictureReady)
        }

        /// A settle asked for from inside a `LatestWins` mint, which must not start a pass of its own.
        private func settleAfterThisTurn() {
            DispatchQueue.main.async { [weak self] in self?.settlePresentation() }
        }

        /// The pass stops here and keeps what is on screen; the halves' draws bring the pass that applies it.
        private func awaitHalves() {
            awaitingHalves = true
            updatePaper()
        }

        /// Hands the halves their pictures. A new picture holds the presenter, so the halves go up
        /// together, with whatever the hosts drew for the same pass — never one half of a pair beside
        /// the other half of the last.
        /// `landed` runs in the turn both are on screen, once per new pair.
        private func showHalves(_ halves: (below: UIImage?, above: UIImage?), smooth: Bool,
                                landed: (() -> Void)? = nil) {
            guard let belowHalf = belowHalfView, let aboveHalf = aboveHalfView,
                  belowHalf.image !== halves.below || aboveHalf.image !== halves.above else { return }
            presenter.hold()
            var waiting = 2
            for (view, image) in [(belowHalf, halves.below), (aboveHalf, halves.above)] {
                view.smoothWhenMagnified = smooth
                view.show(image) {
                    waiting -= 1
                    if waiting == 0 { landed?() }
                }
            }
        }

        /// `image` drawn into a context whose longest side is `side` pixels (never larger than the
        /// image), the aspect kept. Off the main thread.
        nonisolated private static func reduced(_ image: CGImage, toLongestSide side: Int) -> CGImage? {
            let longest = max(image.width, image.height)
            let scale = min(1, CGFloat(side) / CGFloat(longest))
            let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
            let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
            let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
            cg.interpolationQuality = .high
            cg.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return cg.makeImage()
        }

        // MARK: The baked frame on screen

        /// **Where the bake reaches the screen** — two surfaces the size of the host in pixels
        /// (`BakedFrameWindow`), drawn off the main thread and alternated, so the render server is
        /// handed the window once and nothing per frame however large the canvas. Above the hosts and
        /// the halves, under the held frame, the onion skin and the chrome. It shows the bake while
        /// the compositor rests on it (playback, a step, a document the flat row cannot draw), and
        /// covers the hosts with it while they render the cels a step or a stop handed them. Made on
        /// first use and dropped when nothing needs it, so its surfaces exist only while it shows.
        private var bakedFrameView: WindowSurfaceView?
        /// The picture `bakedFrameView` is showing or drawing; nil while it is down.
        private var bakedFramePicture: UIImage?
        /// The frame `bakedFramePicture` depicts — the M1 probe's (`FrameStepCensus`).
        private var bakedFramePictureFrame: Int?
        /// The window the picture was last asked for at, so a moved canvas asks again.
        private var bakedFrameWindow: BakedFrameWindow?
        /// The full-size part it was last asked for with, so a part that has just landed asks again.
        private var bakedFramePart: CGImage?
        /// The playhead's frame at the end of the last `updateSandwich` — the frame a step is leaving.
        private var frameOfTheLastPass: Int?
        /// The baked frame's own lane: a draw is a window-sized resample, and must never queue behind
        /// a canvas-sized composite.
        private static let bakedFrameQueue = DispatchQueue(label: "com.paintapp.CanvasView.bakedFrame",
                                                           qos: .userInitiated)

        /// Shows `picture` — a whole baked frame — through the window surfaces, or takes them down.
        private func showBakedFrame(_ picture: UIImage?) {
            guard let picture, let container = containerView else {
                bakedFramePicture = nil
                bakedFrameWindow = nil
                bakedFramePart = nil
                wholeShowsFrame = nil
                bakedFrameShownKey = nil
                guard let view = bakedFrameView else { return }
                view.removeFromSuperview()
                bakedFrameView = nil
                publishCanvasState()
                return
            }
            if bakedFrameView == nil {
                let view = WindowSurfaceView(queue: Coordinator.bakedFrameQueue)
                // One surface pixel is one screen pixel when drawn; between a zoom and the redraw it
                // asks for, bilinear rather than blocks. Minifying keeps the surface view's trilinear
                // filter, so thin ink survives a pinch out until then (`CanvasLayerFilterLogicTests`).
                view.layer.magnificationFilter = .linear
                // **Over the canvas's pictures and under everything drawn over them** — the held frame,
                // the onion skin and the chrome (a pending shape's line and knobs, the lasso, the Move
                // box). Added at the front, a surface made after the chrome last came forward covered it:
                // since S5 every document rests on the bake, so a pending shape drawn on the paper
                // vanished under the paper (`OutsideTheCanvasUITests`, `RotationSnapUITests`).
                if let above = aboveHalfView, above.superview === container {
                    container.insertSubview(view, aboveSubview: above)
                } else if let held = heldFrameSurface, held.superview === container {
                    container.insertSubview(view, belowSubview: held)
                } else if let onion = onionSkinView, onion.superview === container {
                    container.insertSubview(view, belowSubview: onion)
                } else {
                    container.addSubview(view)
                }
                bakedFrameView = view
                keepInkOverTheBakeLifted()
            }
            let window = currentBakedFrameWindow(), part = windowPart(of: picture)?.region.image
            guard picture !== bakedFramePicture || window != bakedFrameWindow
                    || (part != nil && part !== bakedFramePart) else { return }
            if picture !== bakedFramePicture {
                bakedFramePictureFrame = picture === sandwichFull ? sandwichFullFrame : canvasManager.currentFrame
            }
            bakedFramePicture = picture
            bakedFrameWindow = window
            bakedFramePart = part
            guard let view = bakedFrameView else { return }
            // **Drawn off the main thread, always** (rule 2). The hosts stay unblanked under a surface
            // that has nothing up yet (`wholeIsUp` in `updateSandwich`), so its first draw shows the
            // frame left rather than the paper, and its landing blanks them.
            view.present { [weak self] in self?.mintBakedFrame() }
        }

        /// **The layer whose stroke is drawn over the bake** while no live pair can show it — see
        /// `showInkOverTheBake`. Nil whenever the pair (or the bake that holds the stroke) is the picture.
        private var inkOverTheBakeHostID: UUID?
        /// Whether that host is lifted over a bake with a picture up (drawing only the ink no picture
        /// holds), or drawing its whole layer in its own place because nothing is up to draw over.
        private var inkOverTheBakeIsOverABake = false
        /// The live pair has landed while that host drew over the bake: the host keeps its place over the
        /// bake, now drawing its whole layer (so its base renders and is judged ready), until the turn
        /// `takeDownTheBakeOnceTheLiveHostsDraw` takes the bake down — and goes back in its place in that
        /// same turn (`handInkOverTheBakeToThePair`). Putting it under a bake that must stay up for a
        /// full walk made the stroke on screen vanish for 8-13 s at 5000² (Debug, MEASURED).
        private var inkOverTheBakeHandsOver = false
        /// The `SandwichKey` of the bake the surface last put on screen — what lets ink drawn over the bake
        /// go in the turn the picture holding it is up, not a frame before.
        private var bakedFrameShownKey: SandwichKey?
        /// Published on `canvas.host` (`inkOver:`): how many strokes have drawn over the bake, and why
        /// the last one that wanted to could not.
        private var inkOverTheBakeCount = 0
        private var inkOverTheBakeRefusal = "none"
        /// Times the lifted host had gone under the bake surface and was put back over it — `inkOver:`'s third.
        private var inkOverTheBakeRelifts = 0

        /// **A stroke with no live pair draws over the bake** (SCHEDULER.md: a touch outranks everything).
        /// The pair is the picture a stroke is shown in, but the budget may have taken it (it is
        /// `.unlikely` while hidden at rest under a bake) or its rebuild — two composites of the frame,
        /// hundreds of ms at 5000² — may still be running; waiting for it put no ink under the pen for that
        /// long, and for ever where the budget could not fit it again (`InteractionHitchUITests`).
        ///
        /// Only where the stroke's place in the stack is the top of it: the active layer is the last leaf
        /// of the tree, so nothing the bake holds is above it, and its host — lifted over the bake surface
        /// — draws the ink in its true place. Its committed ink is the bake's already, so the host draws
        /// only what no picture holds yet (`inkIsOnlyAMask`'s mode: the stroke in flight and the ink held
        /// past the lift), never its base twice. Anywhere lower, a layer above would be drawn under the
        /// stroke, so the stroke waits for the pair as before (`GuideOverStrokeUITests`).
        private func showInkOverTheBake(activeID: UUID?, tree: [RenderNode]) {
            let index = canvasManager.currentLayerIndex
            guard let activeID, let host = layerHosts[activeID] else { inkOverTheBakeRefusal = "noHost"; return }
            // **Nothing up to draw over** — a new document whose first bake has not landed: the screen
            // shows the paper and no picture of any layer, so the active host draws its whole layer in its
            // own place (its base, the stroke and the ink past the lift), and keeps it current — its
            // committed render is what an Undo of the next stroke restores at once
            // (`UnlandedInkUITests.testUndoClearsTheNewStrokeBeforeItsRenderCanLand`). A blanked host
            // here put the stroke on screen nowhere and asked for no render of it.
            guard let bake = bakedFrameView, bake.superview != nil, wholeShowsFrame != nil else {
                inkOverTheBakeRefusal = "noBake"
                if inkOverTheBakeHostID != activeID || inkOverTheBakeIsOverABake {
                    releaseInkOverTheBake()
                    inkOverTheBakeCount += 1
                    inkOverTheBakeHostID = activeID
                    inkOverTheBakeIsOverABake = false
                }
                host.setContentMask(liveMaskImage)
                host.setBlanked(false)
                return
            }
            guard canvasManager.layers.indices.contains(index), !canvasManager.layers[index].isAnEffectLayer,
                  canvasManager.liveHostsBesidesTheActive().isEmpty else { inkOverTheBakeRefusal = "notPlain"; return }
            guard tree.leafLayerIndices.last == index else { inkOverTheBakeRefusal = "notTop"; return }
            if inkOverTheBakeHostID != activeID || !inkOverTheBakeIsOverABake {
                releaseInkOverTheBake()
                inkOverTheBakeCount += 1
                inkOverTheBakeHostID = activeID
                inkOverTheBakeIsOverABake = true
                host.inkIsOnlyAMask = true
            } else if inkOverTheBakeHandsOver {
                // The pair is gone again: back to drawing only the ink no picture holds.
                inkOverTheBakeHandsOver = false
                host.inkIsOnlyAMask = true
            }
            keepInkOverTheBakeLifted()
            host.setContentMask(nil)
            host.setBlanked(false)
        }

        /// **The host drawing ink over the bake stays over it, whatever re-ordered the container since it
        /// was lifted** — the ordering pass brings the bake surface to the front whenever the layer list
        /// changes (a release resets it, so the very next pass does), and a new bake surface goes in over
        /// every host. Either put the stroke under the stale bake: drawn nowhere on screen, its lift and
        /// every stroke after it on that layer invisible until a bake of this key lands
        /// (`InteractionHitchUITests`, the playcheck's quick strokes: 0 of 6 on screen at their lift).
        private func keepInkOverTheBakeLifted() {
            guard inkOverTheBakeIsOverABake, let id = inkOverTheBakeHostID, let host = layerHosts[id],
                  let bake = bakedFrameView, let container = bake.superview, host.superview === container,
                  let hostAt = container.subviews.firstIndex(of: host),
                  let bakeAt = container.subviews.firstIndex(of: bake), hostAt < bakeAt else { return }
            container.insertSubview(host, aboveSubview: bake)
            inkOverTheBakeRelifts += 1
        }

        /// The pair or the bake holds the stroke now: the host leaves the top of the stack and draws as a
        /// host again; the next ordering pass puts it back in its place.
        /// The live pair has landed for the stroke that is drawn over the bake: keep the host over the
        /// bake with its whole layer drawing, and release it in the turn the bake comes down. Anywhere
        /// else (no bake under it) the host is released as before.
        private func handInkOverTheBakeToThePair() {
            guard inkOverTheBakeIsOverABake, let id = inkOverTheBakeHostID, let host = layerHosts[id],
                  let index = canvasManager.layers.firstIndex(where: { $0.id == id }) else {
                return releaseInkOverTheBake()
            }
            inkOverTheBakeHandsOver = true
            host.inkIsOnlyAMask = pictureDrawsTheCommittedInk(ofLayerAt: index)
            keepInkOverTheBakeLifted()
        }

        private func releaseInkOverTheBake() {
            guard let id = inkOverTheBakeHostID else { return }
            inkOverTheBakeHostID = nil
            inkOverTheBakeIsOverABake = false
            inkOverTheBakeHandsOver = false
            if let index = canvasManager.layers.firstIndex(where: { $0.id == id }) {
                layerHosts[id]?.inkIsOnlyAMask = pictureDrawsTheCommittedInk(ofLayerAt: index)
            }
            lastOrderedLayerIDs = []
        }

        /// The host's pixels in canvas points, now.
        private func currentBakedFrameWindow() -> BakedFrameWindow? {
            guard let host = hostView, let container = containerView else { return nil }
            let origin = container.convert(CGPoint.zero, from: host)
            let x = container.convert(CGPoint(x: 1, y: 0), from: host)
            let y = container.convert(CGPoint(x: 0, y: 1), from: host)
            let hostToCanvas = CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y,
                                                 c: y.x - origin.x, d: y.y - origin.y,
                                                 tx: origin.x, ty: origin.y)
            return BakedFrameWindow(hostSize: host.bounds.size, screenScale: host.traitCollection.displayScale,
                                    hostToCanvas: hostToCanvas)
        }

        /// One baked-frame draw, minted when the surface is free: the picture, its full-size part and the window as they
        /// are now. What the view, the document or play has left behind by the time it is drawn is refused at the swap
        /// (`BakedFrameWindow.mayGoUp`), and the last picture stays.
        private func mintBakedFrame() -> WindowSurfaceView.Frame? {
            guard let picture = bakedFramePicture, let image = picture.cgImage,
                  let canvasSize = canvasManager.canvasSize, let geometry = currentBakedFrameWindow() else { return nil }
            let backdrop = PaddingCoverView.marginGrey
            let pictureKey = picture === sandwichFull ? sandwichFullKey : nil
            let bakeKey = sandwichFullBakeKey
            // A new picture under a moving view goes up at once, whole: with a part it would wait for the view to stop.
            let waitsForTheView = pictureKey != nil && pictureKey == bakedFrameShownKey
            let part = viewIsMoving && !waitsForTheView ? nil : windowPart(of: picture)
            bakedFrameWindow = geometry
            bakedFramePart = part?.region.image
            return WindowSurfaceView.Frame(window: geometry.window, placement: geometry.placement, draw: { cg in
                let drawn = PlaybackTrace.span(.bakedFrameDraw) {
                    geometry.draw(ImagePictureSource(image), sharpened: part, canvasSize: canvasSize, backdrop: backdrop, in: cg)
                }
                return drawn ? geometry.window : nil
            }, canPresent: { [weak self] in
                guard let self, self.bakedFramePicture === picture else { return false }
                return BakedFrameWindow.mayGoUp(
                    usesAPart: part != nil, viewIsCurrent: geometry == self.currentBakedFrameWindow(),
                    pictureIsUp: pictureKey != nil && pictureKey == self.bakedFrameShownKey,
                    isPlaying: self.canvasManager.isPlaying,
                    documentIsCurrent: {
                        self.sandwichKey == pictureKey
                            && self.canvasManager.frameBaker.currentKey(atFrame: self.canvasManager.currentFrame) == bakeKey
                    })
            }, finished: { [weak self] shown in
                guard let self else { return }
                guard shown else { return self.bakedFrameWasRefused(picture, at: geometry, withAPart: part != nil) }
                if LayerContentsCensus.isArmed, geometry != self.currentBakedFrameWindow() {
                    FrameStepCensus.staleWindowShown()
                }
                let first = self.wholeShowsFrame == nil
                self.wholeShowsFrame = self.bakedFramePictureFrame
                self.bakedFrameShownKey = pictureKey
                if let frame = self.bakedFramePictureFrame { FrameStepCensus.shown(frame: frame) }
                // Its first picture is up: the hosts under it may blank now.
                if first || self.inkOverTheBakeHostID != nil { self.applySandwichPresentationNow() }
                self.settlePresentation()
                self.publishCanvasState()
            })
        }

        /// A draw was not shown. One the view has moved on from, or whose part play has let go, is drawn again as things
        /// are now; one refused for the document waits for the pass that brings the new picture, and one that could not
        /// be drawn at all is not tried again until something changes.
        private func bakedFrameWasRefused(_ picture: UIImage, at geometry: BakedFrameWindow, withAPart usedAPart: Bool) {
            guard bakedFramePicture === picture else { return }
            if usedAPart { bakedFramePart = nil }
            guard geometry != currentBakedFrameWindow() || (usedAPart && windowPart(of: picture) == nil) else { return }
            bakedFrameWindow = nil
            showBakedFrame(picture)
        }

        // MARK: The part of it the window shows

        /// The size of the bake the window needs (`BakedFrameWindow.bakeLevel`).
        private var windowLevel: BakeLevel = .full
        /// The end of the zoom, pan or turn under way, put off by every move; nil while the view is still.
        private var viewSettle: DispatchWorkItem?
        private var viewIsMoving: Bool { viewSettle != nil }
        /// How long the view must be still to have stopped: past the longest gap between two moves of a slow finger that
        /// is still moving, and short enough that the sharp picture is part of the stop.
        private static let viewSettleSeconds: TimeInterval = 0.1

        /// **Whether the window is drawn with a part of its own** (VIEWPORT_RENDER.md §4): stopped, on a canvas zoomed in
        /// past what the half level can show, whose whole full-size frame is not read for it.
        private var windowPartIsWanted: Bool {
            windowLevel == .full && !canvasManager.isPlaying && canvasManager.frameBaker.displayLevel == .half
        }

        /// The full-size part held for `picture`, if it is the bake on hand and the part is of the same file.
        private func windowPart(of picture: UIImage) -> BakedWindowPicture? {
            guard windowPartIsWanted, picture === sandwichFull, sandwichFullLevel == .half,
                  let held = canvasManager.frameBaker.windowReader.held, held.key == sandwichFullBakeKey else { return nil }
            return held.picture
        }

        /// Asks for the full-size pixels the window shows of the frame `key` names. Nothing is read while the view moves;
        /// what lands brings the pass that draws it (`syncFrameBake`).
        @discardableResult
        private func askForTheWindowsPart(of key: FrameBakeKey) -> BakedWindowReader.Answer {
            guard windowPartIsWanted, !viewIsMoving, let size = canvasManager.canvasSize,
                  let window = currentBakedFrameWindow() else { return .nothing }
            let full = canvasManager.renderResolution.renderSize(for: size)
            guard let part = window.fullSizePart(width: Int(full.width), height: Int(full.height), canvasSize: size)
            else { return .nothing }
            return canvasManager.frameBaker.windowReader.ask(key, for: part)
        }

        /// Settles which size of the bake the window needs and which size of whole frames is read for it
        /// (`BakedFrameWindow.wholeLevel`). A change of the latter brings the pass that picks the picture of the new
        /// size (`refreshBakedFull`).
        private func updateBakeLevel() {
            guard let size = canvasManager.canvasSize, size.width > 0, let window = currentBakedFrameWindow()
            else { return }
            let baker = canvasManager.frameBaker
            let full = canvasManager.renderResolution.renderSize(for: size)
            windowLevel = window.bakeLevel(from: windowLevel, fullWidth: Int(full.width), canvasWidth: size.width)
            let wanted = window.wholeLevel(needing: windowLevel, now: baker.displayLevel,
                                           fullBytes: Int(full.width) * Int(full.height) * 4,
                                           isPlaying: canvasManager.isPlaying, viewIsMoving: viewIsMoving)
            if wanted != baker.displayLevel {
                baker.displayLevel = wanted
                // After this transform pass, not inside it: the pass that picks the picture of the new
                // size rebuilds the presentation.
                DispatchQueue.main.async { [weak self] in self?.applySandwichPresentationNow() }
            }
            if !windowPartIsWanted { baker.windowReader.letGo() }
        }

        /// The view moved: a part being read for where it was is stale, and the next is read once it stops.
        private func viewMoved() {
            canvasManager.frameBaker.windowReader.stop()
            viewSettle?.cancel()
            let settle = DispatchWorkItem { [weak self] in self?.viewStopped() }
            viewSettle = settle
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.viewSettleSeconds, execute: settle)
        }

        private func viewStopped() {
            viewSettle = nil
            updateBakeLevel()
            if windowPartIsWanted { applySandwichPresentationNow() }
        }

        /// A pan, zoom or turn of the canvas moves which part of the bake, of every layer's picture, of
        /// the live pair and its bands and of the onion skin the window holds.
        private func redrawWindowPicturesForTheView() {
            viewMoved()
            updateBakeLevel()
            for host in layerHosts.values { host.windowMoved() }
            belowHalfView?.windowMoved()
            aboveHalfView?.windowMoved()
            for band in bandViews { band.windowMoved() }
            onionSkinView?.windowMoved()
            guard let picture = bakedFramePicture else { return }
            showBakedFrame(picture)
        }

        /// **SCHEDULER.md rule 10's one decision: whether the set the presenter holds goes up now.**
        ///
        /// - A stroke or edit under the pencil: at once — ink is never held for a set.
        /// - The bake drawing the canvas: once its surface shows this frame. It covers every host, so
        ///   what they parked goes up beneath it; until then the last whole picture stays (owner Q1).
        /// - The live pair or bands: the hosts that draw themselves are the edit's, and show at once.
        ///
        /// Asked after every pass, every host render and every park.
        private func settlePresentation() {
            // A Move lift's hole waits for its piece (`requestVectorFloatLatch`).
            if vectorFloatLatchInFlight { return }
            if awaitingHalves {
                // The pass that applies the presentation the halves were drawn for — its own settle
                // puts them up, in this turn.
                guard halvesAreReady else { return }
                return applySandwichPresentationNow()
            }
            takeDownTheBakeOnceTheLiveHostsDraw()
            guard presenter.isHolding else { return }
            if isSandwichStrokeLive || canvasManager.strokeIsLive { return presentSet(takingDownTheWhole: false) }
            switch sandwichPresentation {
            case .rest:
                if wholeShowsFrame == canvasManager.currentFrame { presentSet(takingDownTheWhole: false) }
            case .live, .midStroke, .moving:
                if halvesAreReady { presentSet(takingDownTheWhole: false) }
            }
        }

        /// **The bake comes off a live pair only once every host that now draws itself is up** (rule 10:
        /// the last whole picture stays until the new one is whole). Entering a stroke or an edit from
        /// rest un-blanks the active host, whose picture is drawn into its window surface off the main
        /// thread; taking the bake down in that same turn showed the canvas without the layer for the
        /// frames that draw took — every stroke's touch-down on a composited scene blinked the whole
        /// layer out (TODO.md queue (14), `InkContinuityUITests`). The stroke's first frames wait under
        /// the bake instead. Asked after every pass, every host render (`settlePresentation`) and every
        /// host draw that reaches the screen (`onWindowShown`).
        private func takeDownTheBakeOnceTheLiveHostsDraw() {
            guard sandwichPresentation.activeHostDrawsItself, !awaitingHalves, bakedFrameView != nil,
                  inkOverTheBakeHostID == nil || inkOverTheBakeHandsOver else {
                takeDownBlock = "g\(sandwichPresentation.activeHostDrawsItself ? 1 : 0)\(awaitingHalves ? 1 : 0)\(bakedFrameView != nil ? 1 : 0)\(inkOverTheBakeHostID == nil ? 1 : 0)"
                return }
            let drawing = layerHosts.values.filter { !$0.isBlanked && !$0.isHidden }
            guard drawing.allSatisfy({ $0.strokeView.hasItsPictureReady }) else {
                takeDownBlock = "h" + drawing.filter { !$0.strokeView.hasItsPictureReady }.map { host in
                    let i = canvasManager.layers.firstIndex { layerHosts[$0.id] === host } ?? -1
                    return "\(i):\(host.strokeView.pictureReadyWhy)" }.joined(separator: ";") + "|" + FrameBaker.censusLine
                return }
            takeDownBlock = "down"
            showBakedFrame(nil)
            if inkOverTheBakeHandsOver { releaseInkOverTheBake() }
        }

        /// The held set goes up in one Core Animation transaction.
        private func presentSet(takingDownTheWhole: Bool) {
            let wholeWasUp = wholeShowsFrame != nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            presenter.present(alongside: { if takingDownTheWhole { showBakedFrame(nil) } })
            CATransaction.commit()
            if !wholeWasUp || takingDownTheWhole { FrameStepCensus.shown(frame: canvasManager.currentFrame) }
            publishCanvasState()
        }

        /// The baker's *"this frame is ready"*, wired to the canvas that is showing the previous one.
        ///
        /// Installed once from `makeUIView` — §2.10's other half. Without it a frame that lands
        /// while nothing else is happening sits on disk until some unrelated pass comes along, which
        /// is the "a control that visibly does nothing" failure in its rendering costume: at rest
        /// there is no next pass, because a canvas nobody is touching publishes nothing.
        ///
        /// Both readinesses, deliberately: during playback `FrameBaker.image(for:)` declines to
        /// decode on the display thread, so a flip that misses the ring shows the previous picture
        /// until the top-up reports the frame `.resident` — and this is the pass that shows it.
        private func bakerDidFinish(frame: Int) {
            guard frame == canvasManager.currentFrame else { return }
            applySandwichPresentationNow()
        }

        /// What the rebuild renders for a layer it cuts at. Nil for a raster tier, which the edge
        /// that un-blanks the host reads synchronously, and for a vector host already on screen,
        /// which keeps its own committed render current (`refreshDisplayIfStale`).
        ///
        /// **Nil for a hidden layer** (`isLayerEffectivelyVisible`): its host draws nothing, blanked or
        /// not, so no edge will show this picture — un-hiding is an edit of its own, and
        /// `LayerHostView.isHidden`'s observer renders then. Pre-warmed anyway, every step over a
        /// hidden active layer rasterized its cel whole (`PlaybackBakeUITests`, TODO (58)): the memo
        /// it filled is let go with the frame the playhead leaves
        /// (`FrameBaker.letGoOfPicturesNobodyWants`), so stepping back walked it again.
        private func liveActivePicture(ofLayerAt index: Int, in walk: RenderWalk) -> LiveActivePicture? {
            let layer = canvasManager.layers[index]
            guard canvasManager.isLayerEffectivelyVisible(index),
                  let host = layerHosts[layer.id], let shown = shownCel(ofLayerAt: index, in: walk)
            else { return nil }
            if case .derived(let content) = shown.preview {
                return .derived(layerID: layer.id, content: content, covering: host.strokeView.captureContentCoverage(of: shown.cel,
                    placement: canvasManager.celContentPlacement(ofLayerAt: index, in: walk), derivation: content.identity))
            }
            guard host.isBlanked, let canvas = shown.cel.vector, canvas === host.strokeView.vectorCanvas
            else { return nil }
            return .committed(canvas, version: canvas.version)
        }

        /// **Whether the live picture held is not the one this key and cut want** — a rebuild is due when
        /// the key has moved, or when the picture held is of the other kind of cut. Asked by the pass that
        /// requests one, and again by the mint, which may run a rebuild later against a newer pass.
        private func liveRebuildIsDue(key: SandwichKey, cut: LivePairCut) -> Bool {
            guard let picture = livePicture, picture.cut.isSameKind(as: cut) else { return true }
            return key != picture.key && !heldInkIsTheWholeChange(from: picture, to: key)
        }

        /// **The picture held is still the frame when the only change is the active layer's, and its host draws all
        /// of it** — its leaf is in the picture (`LivePairCut.inkOnlyLayerIDs`) and what changed since the picture
        /// was minted is the ink it holds over it: a stroke, its Undo, its Redo (`UnlandedInk.isTheWholeChange`).
        /// The owner, Dec 7: an Undo 0.3 s after a stroke left the stroke up for 1.2 s, until the bake; a pair
        /// remade for it is two composites of the frame (~0.6 s on the iPad 9 at 5000²), and the picture it would
        /// make is the one on screen. The bake still joins the stroke down (`SandwichPresentation`), and once its
        /// picture of this key is up the held ink goes with the hosts' blanking, so the pair is remade then, at rest,
        /// for the next touch-down to find current (`LivePairAtRest`). Asked of the picture up (`sandwichFullKey`),
        /// never of the baker's store (`holdsPictureOfTheDocument` mints a whole frame recipe on every pass that asks).
        private func heldInkIsTheWholeChange(from picture: LivePicture, to key: SandwichKey) -> Bool {
            let active = key.activeLayerIndex
            guard sandwichFullKey != key, canvasManager.layers.indices.contains(active) else { return false }
            let id = canvasManager.layers[active].id
            guard picture.cut.inkOnlyLayerIDs.contains(id), let basis = picture.inkBases[id],
                  key.differsOnlyInVectorDocument(ofLayer: active, from: picture.key) else { return false }
            return layerHosts[id]?.strokeView.heldInkIsTheWholeChange(since: basis) ?? false
        }

        /// **Asks for the live picture of the key the canvas is on** — through `sandwichRebuilds`, so one
        /// rebuild is in flight and a request made during it waits, replaced by any newer one, and is
        /// minted against the model when the rebuild in flight has landed (`LatestWins`). It does *not*
        /// start a second composite per SwiftUI pass, which on a serial queue during a scrub would queue
        /// a rebuild per display frame and hand the artist a minutes-long backlog of pictures nobody
        /// will see; and a request arriving mid-rebuild is not lost either, which §3.6's *"reorders, it
        /// never discards"* asks of every producer here.
        private func requestSandwichRebuild(wanting cut: LivePairCut) {
            // SCHEDULER.md rule 4: a step or an edit cancels the pair it made stale (latest wins), at the
            // rebuild's next leaf or strip — `LivePairRebuild.isStale`.
            if let running = sandwichRebuildInFlight,
               running.rebuild.isStale(atFrame: canvasManager.currentFrame, key: sandwichKey, wantedCut: cut,
                                       somethingLiveShowsIt: somethingLiveShowsThePair) {
                running.token.cancel()
            }
            sandwichRebuilds.request { [weak self] in self?.mintSandwichRebuild() }
        }

        /// The pair rebuild running now, and its cancel switch.
        private var sandwichRebuildInFlight: (rebuild: LivePairRebuild, token: CancelToken)?
        /// Pair rebuilds a step cancelled, and pairs of a frame the canvas had left that landed — `pairStale:`.
        private var pairRebuildsCancelled = 0
        private var pairRebuildsRunStale = 0
        /// `tdb:` on `canvas.host` — what last kept the bake over a live pair.
        private var takeDownBlock = "-"

        /// One rebuild, minted on the main actor from the model as it is now — or nil when none is due
        /// any more: the pass that asked may be several passes old by the time the worker frees.
        private func mintSandwichRebuild() -> LatestWins.Work? {
            guard let key = sandwichKey else { return nil }
            // **The halves are a pre-warm for a stroke or an edit, and neither happens while the
            // animation is playing.** `SandwichKey` carries every layer's content version, so every
            // frame flip moves it — which queued *two canvas-sized composites per playback tick* for
            // a pair of images nothing on screen was ever going to show: at rest the presentation is
            // `.rest` and `sandwichFull` is the only image displayed. The two states that read
            // the halves are a stroke, and the touch that begins one stops playback
            // (`canvasInteractionBegan`: at once for a pencil, a moment later for a finger, which has
            // to be watched first — `CanvasTouchSettle`), and an edit's live pair, which is entered
            // only from halves minted for the key the canvas is on — that is, from here. PERFORMANCE.md §5
            // filed this as "every playback tick still computes the two halves nobody sees"; it is
            // this line, and it is the third of the three costs RENDER.md §2.2 forbids on this path.
            //
            // **A take is the one gesture that plays, and its bands are on screen** (TODO (125)): a
            // Move box dragged while recording moves the frame under the finger, and only the bands
            // follow it. Their key holds the moving leaves, so a flip that changes nothing else
            // re-mints nothing; one that does is one rebuild in flight, shown a frame stale.
            //
            // Nothing is left stale by declining: `isPlaying` is `@Published`, so stopping playback
            // raises the pass that warms them, and until then trap 1 keeps the canvas on the picture
            // it already has.
            let edit = movingBandsEdit
            guard !canvasManager.framesAreFlipping || edit != nil else { return nil }
            // Nil for a stale or non-leaf `activeLayerIndex`, runs that are not spans of this frame's
            // leaves, or a degenerate canvas — it does not fall back to `full`, deliberately, so that
            // a wrong cut is never composited. The canvas keeps showing whatever is cached (at most
            // one edit stale), or stays on Core Animation's path when nothing is cached yet. Both
            // windows are one SwiftUI pass long in practice: the index is only out of range between a
            // delete and the reselect that follows it, and the next pass schedules the rebuild this
            // one declined.
            let frame = canvasManager.currentFrame
            let mint: LivePictureMint
            if let edit {
                let runs = canvasManager.liveTransformRuns(edit, atFrame: frame)
                let cut = LivePairCut.aroundRuns(runs.map { run in run.map { canvasManager.layers[$0].id } })
                guard liveRebuildIsDue(key: key, cut: cut),
                      let recipe = canvasManager.makeSandwichRecipe(atFrame: frame, runs: runs) else { return nil }
                mint = LivePictureMint(
                    key: key, frame: frame, recipe: recipe, cut: cut,
                    edit: edit,
                    // On the main actor, from the same model state the recipe just froze — the two have
                    // to describe one moment, or the first update would jump by the difference.
                    mintMaps: canvasManager.liveTransformMaps(edit, runs: runs, atFrame: frame),
                    active: [])
            } else {
                let walk = canvasManager.renderTreeAndPoses(atFrame: frame)
                guard let host = hostCut(in: walk.tree), liveRebuildIsDue(key: key, cut: host.cut)
                else { return nil }
                let recipe: SandwichRecipe?
                if case .overHost = host.cut {
                    recipe = canvasManager.makeSandwichRecipe(atFrame: frame, over: host.hidden)
                } else {
                    recipe = canvasManager.makeSandwichRecipe(atFrame: frame, runs: [host.run])
                }
                guard let recipe else { return nil }
                // A host whose leaf is in the picture draws no committed picture of its own.
                var hostMint = LivePictureMint(
                    key: key, frame: frame, recipe: recipe, cut: host.cut, edit: nil, mintMaps: [],
                    active: host.hidden.compactMap { liveActivePicture(ofLayerAt: $0, in: walk) })
                // What the picture holds of each layer whose host draws only the ink no picture holds, read
                // with the recipe: its landing retires that ink (`showHalves`), and a change that is only that
                // ink is answered by the host alone (`liveRebuildIsDue`).
                for id in host.cut.inkOnlyLayerIDs {
                    hostMint.inkBases[id] = layerHosts[id]?.strokeView.pictureBasis()
                }
                hostMint.held = heldPair(of: host.cut)
                mint = hostMint
            }

            sandwichRebuildCount += 1
            let token = CancelToken(seam: .pairRebuild)
            sandwichRebuildInFlight = (LivePairRebuild(frame: frame, key: key, cut: mint.cut, isBands: mint.edit != nil), token)
            publishCanvasState()
            return {
                // **The flatten happens here, not on the main actor before the hop** — RENDER.md §3.2.
                // The picture that lands is the one the recipe named, which is at worst one edit stale
                // and is exactly what `finishSandwichRebuild`'s key check already tolerates. Run as a job
                // of the class it always had (an answer: nothing bound) so its walks stop when a step
                // cancels it (`requestSandwichRebuild`).
                let rendered = JobContext.$current.withValue(JobContext(token: token, jobClass: JobClass.current,
                                                                        scheduler: .shared)) { mint.render() }
                // Cancelled part-way, it is not a picture of anything the canvas wants: nothing lands.
                let cancelled = token.isCancelled
                let landing = cancelled ? LivePictureMint.Rendered(bands: nil, celBand: nil, activeImages: [])
                                        : rendered
                return { [weak self] in
                    guard let self else { return }
                    if self.sandwichRebuildInFlight?.token === token { self.sandwichRebuildInFlight = nil }
                    if cancelled { self.pairRebuildsCancelled += 1 }
                    // A pair of a frame the canvas has left, landing anyway — what the cancel exists to stop.
                    if mint.edit == nil, mint.frame != self.canvasManager.currentFrame, landing.bands != nil {
                        self.pairRebuildsRunStale += 1
                    }
                    self.finishSandwichRebuild(mint, landing)
                }
            }
        }

        /// **The pair held, when it is of this cut** — what the mint reuses, or repairs over the window an edit
        /// changed, band by band (`LivePairRepair`): an Undo at rest moves the key, and a pair composited again
        /// for it was a whole frame under a grade (`overHost`), 1.9–2.9 s at 5000² for a few hundred pixels of
        /// ink (PERFORMANCE §44.1). Never a transform edit's bands.
        private func heldPair(of cut: LivePairCut) -> LivePairRepair.Held? {
            guard let held = livePicture, held.edit == nil, held.cut == cut, let basis = held.basis else { return nil }
            return LivePairRepair.Held(basis: basis, pictures: held.bands.map { $0?.cgImage })
        }

        private func finishSandwichRebuild(_ mint: LivePictureMint, _ rendered: LivePictureMint.Rendered) {
            // A refused rebuild leaves the current presentation in place. Reconciling it would
            // request the same missing picture again. LatestWins can still start a request that
            // arrived during the render, and later canvas changes can request another rebuild.
            guard let bands = rendered.bands else { return }
            //
            // **Kept when it is for the cut the canvas wants, even if the key has moved on** — it is
            // still newer than anything the canvas holds, and `LivePairFit` calls it stale rather than
            // current, so it is only ever *kept* on screen, never entered from rest. A take needs
            // exactly this: the frame flips under every mint, and a mint discarded for it would leave
            // the bands nothing to show. **And never across the two kinds of cut**, whatever the key:
            // a pair minted before a drag began lands at the drag's held key, and must not take the
            // bands' place.
            let wanted = wantedLiveCut(for: movingBandsEdit)
            if let wanted, mint.cut == wanted || (mint.key == sandwichKey && mint.cut.isSameKind(as: wanted)) {
                livePicture = mint.picture(of: bands, celBand: rendered.celBand)
                for (picture, image) in zip(mint.active, rendered.activeImages) {
                    guard case .derived(let layerID, _, let covering) = picture else { continue }
                    guard let host = layerHosts[layerID],
                          host.strokeView.setRenderedInterpolationImage(image, covering: covering,
                            aimingAt: canvasManager.celContentPlacement(forLayerID: layerID)) else { continue }
                    host.contentPlacement = covering.placement
                    if let identity = host.strokeView.installedDerivationIdentity {
                        interpolationPreviewKeys[layerID] = InterpolationPreviewKey(identity: identity, preview: false)
                    }
                }
            }
            // The whole reconciliation rather than only the image swap: this result may be the first
            // one, and the first one is what unblocks blanking the hosts (trap 1 in `updateSandwich`).
            // A rebuild this pass asks for — this result was the stale one — waits for the landing to
            // return and is minted against the model then (`LatestWins`, clause 4).
            reconcileLayers()
        }

        // MARK: - Vector-layer transform overlay

        /// Drives `ObjectTransformOverlayView` from the lifted piece the Move tool is holding — the
        /// only remaining user of this overlay, and since TODO item (12) stage 2 its only arm.
        ///
        /// **A producer, not a consumer of `CanvasTouchOwner`.** What this feeds into the shared
        /// answer is `ObjectTransformOverlayView.claimsTouch(at:)`, via `canvasChrome(at:)`.
        ///
        /// **It does not consult layer visibility, deliberately** — see
        /// `CanvasTouchInputs.moveBoxIsUp`, which is this function restated and carries the ruling.
        /// The second arm it used to have, a whole vector layer mid-`isVectorTransforming`, did
        /// consult it; that arm and its flag are gone.
        func updateTransformOverlay() {
            guard let overlay = transformOverlay, let container = containerView else { return }
            if let float = canvasManager.vectorFloat,
               let anchor = float.parts.first?.layerID ?? float.rasterParts.first?.layerID,
               canvasManager.layerIndex(ofID: anchor) != nil {
                let pose = liveVectorFloatPose ?? Self.pose(of: float)
                // **In Puppet the pins have the piece and the box's grips are down** (owner: no rotate
                // handle; PUPPET_WARP.md §3.6). A piece Puppet refuses keeps its box, with the caption.
                if canvasManager.transformMode == .puppet, canvasManager.puppetUnavailableReason == nil {
                    overlay.deactivate()
                    puppetOverlay?.update(isActive: true,
                                          pieceCorners: CanvasManager.fittedFrame(of: float, at: pose).corners,
                                          pins: canvasManager.puppet?.pins ?? [],
                                          canvasScale: canvasContentScale)
                    if let pins = puppetOverlay { container.bringSubviewToFront(pins) }
                    publishCanvasState()
                    return
                }
                puppetOverlay?.deactivate()
                // **The box is fitted, not the lift's** — `CanvasManager.fittedFrame(of:at:)` hugs
                // the ink in the box's own turned frame (LASSO_MOVE.md §5.22). It returns a frame
                // and writes nothing, so the float's own `contentSize` stays the lift's.
                overlay.update(isActive: true,
                               frame: CanvasManager.fittedFrame(of: float, at: pose),
                               canvasScale: canvasContentScale,
                               distorting: canvasManager.vectorFloatIsDistort)
                container.bringSubviewToFront(overlay)
                publishCanvasState()
                return
            }
            deactivateTransformOverlay()
            publishCanvasState()
        }

        /// Hides the box, which ends any drag it was in the middle of
        /// (`ObjectTransformOverlayView.deactivate`): its `onHandleDragEnded` lands the drag's nudge,
        /// and its `onBoxTouchUp` ends the live edit.
        ///
        /// The drag's end is not belt and braces. A float can be settled out from under the artist's
        /// own finger — `rasterizeLayer` and `handleActiveContextChanged` both do it — and a live drag
        /// left latched on the stroke view would leave the piece showing a Core Animation transform
        /// nothing ever clears.
        /// **The interpolation guides** (INTERPOLATION_V2 §12 R4) — the playhead's span's, plus the one under
        /// the pen, fronted over every layer host (which `reconcileLayers` re-fronts). It takes no touch, so
        /// its place among the chrome is a drawing order only.
        func updateGuideOverlay() {
            guard let overlay = guideOverlay else { return }
            overlay.update(guides: canvasManager.guidesAtPlayhead.map(\.points), live: liveGuidePoints)
            if !overlay.isHidden { overlay.superview?.bringSubviewToFront(overlay) }
        }

        private func deactivateTransformOverlay() {
            transformOverlay?.deactivate()
            if !rasterPuppetIsUp && !canvasManager.drawingPuppetIsUp { puppetOverlay?.deactivate() }
        }

        /// Puppet is the Move's mode over a raster piece it can bend: the pins are up over the floating overlay.
        private var rasterPuppetIsUp: Bool {
            canvasManager.transformMode == .puppet && canvasManager.puppetBendsRasterPiece
                && canvasManager.puppetUnavailableReason == nil
        }

        // MARK: - The Move tool's floating piece

        /// The float's handle drag in flight. It used to have a sibling, `activeObjectTransform`, for
        /// the whole-layer arm; that arm is gone (TODO item (12) stage 2) and every Move drag on a
        /// vector layer — lassoed region or whole cel — is now this one latch.
        private var activeVectorFloatDrag: ObjectTransformDrag?

        /// Where the box is *right now*, while the finger is down — its similarity **and** its
        /// Freeform aspect, since the two together are the pose and either alone draws the box in a
        /// place the piece is not.
        ///
        /// **Held here rather than on the model, and that is the point.** `vectorFloat` is
        /// `@Published`, so writing the live value would put a whole SwiftUI pass on every touch-move
        /// of a gesture built specifically not to have one. The model learns the answer once, at the
        /// gesture's end, where it becomes one undo step.
        private var liveVectorFloatPose: ObjectTransformDrag.Pose?

        /// The pose a float is resting at — its box transform, its aspect and its hand-turned box
        /// angle, read as one value so no call site can pick up one and forget the others.
        ///
        /// The box angle joined for exactly that reason: it is the third field the box is drawn from,
        /// and a rebuild that read the other two would straighten a box the artist had turned on the
        /// first SwiftUI pass after the gesture ended.
        private static func pose(of float: VectorFloat) -> ObjectTransformDrag.Pose {
            ObjectTransformDrag.Pose(transform: float.frame.transform, aspect: float.frame.aspect,
                                     boxAngle: float.frame.boxAngle,
                                     stretchAxis: float.frame.stretchAxis,
                                     distort: float.distort)
        }

        /// Reconciles the layer host and the marching ants with `canvasManager.vectorFloat`, on every
        /// pass, the same self-healing shape as every other `update…` here.
        ///
        /// The latch is *armed* here rather than by the model, because arming it renders — and the
        /// model has no business rasterizing. `hasVectorFloat` is what keeps a pass that changes
        /// nothing free.
        func updateVectorFloat() {
            guard let float = canvasManager.vectorFloat, float.wantsLatch else {
                for host in layerHosts.values { host.strokeView.endVectorFloat() }
                updateRasterFloats()
                selectionOverlay?.setLiveSelectionTransform(rasterFloatAntsTransform())
                return
            }
            // **One latch per part, on that part's own host** — a folder Move (TODO (71)) carries
            // several layers under one box, and each layer's host shows its own share of the piece
            // under the one transform `showVectorFloat` writes to all of them. A part on another
            // frame (`isShown` false: a folder's All Frames Move, TODO (135)) has no host showing it.
            // Drawn off the main thread (`requestVectorFloatLatch`); until every part's picture is
            // drawn, the hosts show the ink where it lies.
            guard unlatchedParts(of: float).isEmpty else { return requestVectorFloatLatch() }
            showVectorFloat(float, at: liveVectorFloatPose ?? Self.pose(of: float))
            if let container = containerView, let overlay = transformOverlay {
                container.bringSubviewToFront(overlay)
            }
            if let container = containerView, let pins = puppetOverlay { container.bringSubviewToFront(pins) }
        }

        /// **The Move lift's pictures are drawn off the main thread** (SCHEDULER.md rules 1–2, TODO (5)) —
        /// each part's lifted ink alone (`VectorCanvas.renderIsolated`), one R1 job for the whole float,
        /// and latched on every part's host in one main turn once all of them are drawn: never one part
        /// ahead of the rest (rule 10).
        private lazy var vectorFloatLatches = LatestWins(scheduler: .shared, key: JobKey("move.lift", UUID()),
                                                         name: "move lift")
        private var vectorFloatLatchInFlight = false

        /// The shown parts of `float` whose hosts have no latched picture yet.
        private func unlatchedParts(of float: VectorFloat) -> [VectorFloatPart] {
            float.parts.filter { part in
                guard part.isShown, let host = layerHosts[part.layerID], !host.strokeView.hasVectorFloat else { return false }
                return canvasManager.vectorCanvas(of: part) != nil
            }
        }

        private func requestVectorFloatLatch() {
            guard !vectorFloatLatchInFlight else { return }
            vectorFloatLatchInFlight = true
            // **The hole waits for the piece** (rule 10): the lift took the ink out of the layer, and the
            // host's picture of that — the hole — is drawn while the piece is; shown first, the ink
            // would be missing from the screen until the latch. Held, the hole goes up with the
            // latched piece (`landVectorFloatLatch`), and until then the screen keeps the ink where it lay.
            presenter.hold()
            vectorFloatLatches.request { [weak self] in self?.mintVectorFloatLatch() }
        }

        /// One latch, minted from the float as it is now. `latchedFrameTransform`, not the lift's: a
        /// `mayDiverge` float drops its latch between gestures and re-arms against geometry that has
        /// since moved, so the bitmap and the base it is measured from describe the same moment.
        /// `posedBy` keeps the isolated picture in the same space as its source hole. An eraser-only
        /// piece draws a valid transparent picture, never a refusal.
        private func mintVectorFloatLatch() -> LatestWins.Work? {
            guard let float = canvasManager.vectorFloat, float.wantsLatch else {
                vectorFloatLatchInFlight = false
                settleAfterThisTurn()
                return nil
            }
            let parts = unlatchedParts(of: float).compactMap { part in
                canvasManager.vectorCanvas(of: part).map { (part: part, vector: $0) }
            }
            guard !parts.isEmpty else {
                vectorFloatLatchInFlight = false
                settleAfterThisTurn()
                return nil
            }
            let base = VectorCanvas.affine(from: float.latchedFrameTransform, aspect: float.latchedAspect,
                                           stretchAxis: float.latchedStretchAxis, pivot: float.pivot)
            return {
                let images = parts.map { $0.vector.renderIsolated(ids: $0.part.insideIDs, posedBy: $0.part.poses) }
                return { [weak self] in self?.landVectorFloatLatch(parts, images: images, base: base) }
            }
        }

        /// The drawn set goes up whole, or — when the float moved on while it was drawn (set down,
        /// lifted again, nudged) — not at all, and the pass asks for the float as it is now.
        private func landVectorFloatLatch(_ parts: [(part: VectorFloatPart, vector: VectorCanvas)], images: [UIImage?],
                                          base: CGAffineTransform) {
            vectorFloatLatchInFlight = false
            // The held set — the hole among it — goes up after the piece is latched, in this turn.
            defer { settlePresentation() }
            guard let float = canvasManager.vectorFloat, float.wantsLatch,
                  VectorCanvas.affine(from: float.latchedFrameTransform, aspect: float.latchedAspect,
                                      stretchAxis: float.latchedStretchAxis, pivot: float.pivot) == base,
                  parts.allSatisfy({ drawn in
                      float.parts.contains { $0.layerID == drawn.part.layerID && $0.insideIDs == drawn.part.insideIDs }
                          && unlatchedParts(of: float).contains { $0.layerID == drawn.part.layerID }
                          && canvasManager.vectorCanvas(of: drawn.part) === drawn.vector
                  }) else { return updateVectorFloat() }
            for (drawn, image) in zip(parts, images) {
                guard let image, let host = layerHosts[drawn.part.layerID],
                      host.strokeView.beginVectorFloat(image: image, base: base) else {
                    canvasManager.refuseVectorFloatPresentation()
                    // Parts latched earlier in this turn settle with the model too: the stale float
                    // must never reach `showVectorFloat`.
                    for host in layerHosts.values { host.strokeView.endVectorFloat() }
                    selectionOverlay?.setLiveSelectionTransform(rasterFloatAntsTransform())
                    return
                }
            }
            updateVectorFloat()
        }

        /// The raster Move's version of travelling ants: the one transform on the outline, read off the
        /// piece as its box shows it — the drag's travel, which the piece learns at the lift
        /// (`CanvasManager.boxNudge`), moved on each tick by `heldPictureMoved`.
        /// **A spanning Move's raster pieces** (TODO 15): each raster cel it carries shows its hole
        /// (`bakedSourceToDisplay`) under its piece — placed by the float's pose while the float is up,
        /// else where its pending landing goes — until the landed picture replaces both at once.
        private func updateRasterFloats(livePose: ObjectTransformDrag.Pose? = nil) {
            let shows = canvasManager.rasterMoveShows
            let shownLayers = Set(shows.values.map(\.part.layerID))
            for (id, host) in layerHosts where !shownLayers.contains(id) { host.endRasterFloat() }
            for show in shows.values {
                guard let host = layerHosts[show.part.layerID] else { continue }
                let map: Homography
                if let fixed = show.map {
                    map = fixed
                } else if let float = canvasManager.vectorFloat {
                    let pose = livePose ?? liveVectorFloatPose ?? Self.pose(of: float)
                    map = VectorFloat.rasterPieceMap(of: float, transform: pose.transform, aspect: pose.aspect,
                                                     stretchAxis: pose.stretchAxis, distort: pose.distort,
                                                     mirror: float.mirror)
                } else { continue }
                host.showRasterFloat(piece: show.part.piece, rect: show.part.pieceRect, map: map)
            }
        }

        private func rasterFloatAntsTransform() -> FloatingAntsMap {
            guard let piece = canvasManager.shownFloatingPiece, piece.kind == .move else {
                return .affine(.identity)
            }
            // `antsMap`, not the affine composition this used to spell inline: a distorted piece's
            // map is projective and a `CGAffineTransform` cannot hold one, so the ants were drawn
            // as an un-warped rectangle beside the overlay's correctly foreshortened dashes.
            return piece.antsMap
        }

        /// One delta's worth of display: a `UIView.transform` on the latched piece, and one
        /// `CALayer` transform on each of the two marching-ants layers. No allocation, no rasterize,
        /// no model write.
        private func showVectorFloat(_ float: VectorFloat, at pose: ObjectTransformDrag.Pose) {
            defer { requestStreamDisplay() }
            updateRasterFloats(livePose: pose)
            // **The projective arm, taken whenever either end of the delta carries a keystone.** Both
            // ends matter: a distorted float that is merely being *moved* has an affine delta and a
            // projective picture, and measuring that with the affine arm would show the piece
            // un-warped for the length of the drag.
            if pose.distort != nil || float.latchedDistort != nil {
                showDistortedVectorFloat(float, at: pose)
                return
            }
            let placement = VectorCanvas.affine(from: pose.transform, aspect: pose.aspect,
                                                stretchAxis: pose.stretchAxis, pivot: float.pivot)
            // The piece is measured from where its *bitmap* sits, which is the lift for an ordinary
            // float and the last nudge for a re-armed one — `latchedAspect` as well as
            // `latchedFrameTransform`, or a stretch already in the bitmap would be applied twice.
            // Every part's host takes the same transform: the box is one box, and each latched
            // bitmap was measured from the same base.
            for part in float.parts where part.isShown {
                layerHosts[part.layerID]?.strokeView.updateVectorFloat(placement)
            }
            // The ants are measured from where the *model's* selection path sits, which is the last
            // nudge. Identity between gestures, which is when the two are the same thing.
            let written = VectorCanvas.affine(from: float.frame.transform, aspect: float.frame.aspect,
                                              stretchAxis: float.frame.stretchAxis,
                                              pivot: float.pivot)
            selectionOverlay?.setLiveSelectionTransform(.affine(written.inverted().concatenating(placement)))
        }

        /// `showVectorFloat`'s projective twin — the same three writes, through `Homography` instead
        /// of `CGAffineTransform`, and no allocation or rasterize in either.
        ///
        /// The bitmap is measured from where it was *rendered* (`latched…`, which for a distort drag
        /// is always the gesture that ended last, since the latch drops whenever the quad changes) and
        /// the ants from where the *model's* selection path sits, which is the last nudge. Identical
        /// to the affine arm's two references; only the currency is wider.
        private func showDistortedVectorFloat(_ float: VectorFloat, at pose: ObjectTransformDrag.Pose) {
            let live = CanvasManager.floatPictureMap(of: float, transform: pose.transform,
                                                     aspect: pose.aspect,
                                                     stretchAxis: pose.stretchAxis,
                                                     distort: pose.distort)
            let latched = CanvasManager.floatPictureMap(of: float,
                                                        transform: float.latchedFrameTransform,
                                                        aspect: float.latchedAspect,
                                                        stretchAxis: float.latchedStretchAxis,
                                                        distort: float.latchedDistort)
            let size = canvasManager.canvasSize ?? .zero
            if let view = LiveLayerTransform.viewMap(from: latched, to: live, inBoundsOfSize: size) {
                for part in float.parts where part.isShown {
                    layerHosts[part.layerID]?.strokeView.updateVectorFloat(projective: view.catransform3D)
                }
            }
            let written = CanvasManager.floatPictureMap(of: float, transform: float.frame.transform,
                                                        aspect: float.frame.aspect,
                                                        stretchAxis: float.frame.stretchAxis,
                                                        distort: float.distort)
            guard let inverse = written.inverse else { return }
            selectionOverlay?.setLiveSelectionTransform(.warped(live * inverse))
        }

        func beginObjectTransformDrag(_ handle: ObjectTransformFrame.Handle, at point: CGPoint) {
            // **Without `beginStructureGesture()`**: `StructureSnapshot` captures `layers` by value
            // while `Cel.vector` is a class reference, so it would record a step that reverts
            // nothing. The float writes its own step per gesture end instead.
            guard let float = canvasManager.vectorFloat else { return }
            // **The mode is latched here, once**, with the rest of the drag — see
            // `ObjectTransformDrag.isFreeform`. The Move bar's picker stays live while a piece
            // floats, and reading it per delta would change what the finger already down means.
            activeVectorFloatDrag = CanvasManager.moveBoxDrag(of: float, handle: handle, at: point,
                                                              freeform: canvasManager.vectorFloatIsFreeform,
                                                              distort: canvasManager.vectorFloatIsDistort)
            // **A box-only turn never arms the latch.** `beginVectorFloatDrag` re-suppresses the
            // piece so a drag can be shown as a Core Animation transform on its own bitmap; this
            // gesture moves no ink, so there is nothing to show — and on a `mayDiverge` float, which
            // sits *un*-latched between gestures precisely so the artist is looking at the truth,
            // arming it would swap the truth for an approximation for the length of a gesture that
            // changes nothing about the drawing.
            if handle != .boxRotation { canvasManager.beginVectorFloatDrag() }
            // Synchronously, not on the next SwiftUI pass: the first delta can arrive before one.
            updateVectorFloat()
        }

        /// One delta. **The whole per-touch-move cost of a Move drag is this function**, so what is
        /// not in it matters as much as what is: no `render()`, no
        /// canvas-sized allocation. The model write is an affine assignment, the display is a
        /// `UIView.transform`, and the box redraws five `CALayer`s.
        func objectTransformDragged(to point: CGPoint, snapsRotation: Bool) {
            // **The float's delta writes nothing to the model.** The piece is a latched bitmap under a
            // Core Animation transform and the ants are two `CALayer` transforms; the geometry catches
            // up once, at the gesture's end.
            if let drag = activeVectorFloatDrag, let float = canvasManager.vectorFloat {
                let pose = drag.pose(draggedTo: point, snapsRotation: snapsRotation)
                liveVectorFloatPose = pose
                showVectorFloat(float, at: pose)
                liveMoveCount += 1
                publishCanvasState()
                // The re-fit is the one thing this function gained that is *not* free: it walks the
                // lifted ink's points once per touch-move. `MoveBoxInk` is why that is a pass over an
                // array of `CGPoint` rather than a walk of the display list, and
                // `PerfBaselineTests.testWhatOneFrameOfTheBoxKnobCosts` is the measurement.
                transformOverlay?.update(isActive: true,
                                         frame: CanvasManager.fittedFrame(of: float, at: pose),
                                         canvasScale: canvasContentScale,
                                         distorting: canvasManager.vectorFloatIsDistort)
            }
        }

        /// **The drag gave way to a canvas gesture** (LASSO_MOVE.md §5.34): what it moved is dropped
        /// unlanded — no nudge, so no step — the piece and its box are shown where the float has them,
        /// and the live edit ends as at a lift.
        func objectTransformDragGaveWay() {
            activeVectorFloatDrag = nil
            liveVectorFloatPose = nil
            updateVectorFloat()
            updateTransformOverlay()
            canvasManager.moveBoxGaveWay()
        }

        func endObjectTransformDrag() {
            guard let drag = activeVectorFloatDrag else { return }
            let pose = liveVectorFloatPose
            activeVectorFloatDrag = nil
            liveVectorFloatPose = nil
            if let pose {
                if drag.handle == .boxRotation {
                    // **The one gesture on this box that is not a nudge, and it is a ruling rather
                    // than an optimisation** (LASSO_MOVE.md §5.21): turning the box costs no undo
                    // step, so it must not go through `nudgeVectorFloat` — a zero-delta nudge is
                    // still a step, and were it the first one it would be the step carrying the
                    // pre-split display list, so one Undo would rejoin the cut stroke and dismiss
                    // the float. Only `boxAngle` is read out of the pose; `pose.transform` is the
                    // pose the drag started at, bit for bit.
                    canvasManager.turnVectorFloatBox(to: pose.boxAngle)
                } else {
                    // One gesture, one nudge, one undo step. No `commitStructureGesture` — see
                    // `beginObjectTransformDrag`.
                    canvasManager.nudgeVectorFloat(to: pose.transform, aspect: pose.aspect,
                                                   stretchAxis: pose.stretchAxis,
                                                   distort: .some(pose.distort))
                }
            }
            updateVectorFloat()
        }

        /// Spawns a block on the active layer when the stroke that is *just now beginning* landed on
        /// a frame no block covers, and hands its content tiers straight to the stroke view.
        ///
        /// Called from the prepared begin action, which `StrokeCanvasView.handleBegin` invokes before it reads
        /// `vectorCanvas`/`raster` — so the tiers assigned here are the ones this very stroke stamps
        /// into. Going through `reconcileLayers` instead would not do: it runs on the next SwiftUI
        /// render, by which time `handleBegin` has already given up on a nil raster and the stroke
        /// the artist drew to create the block would be the one stroke the block never receives.
        ///
        /// A no-op when the frame already has a block, which is the overwhelmingly common case.
        private func attachSpawnedCelIfFrameIsEmpty(host: LayerHostView?) {
            let index = canvasManager.currentLayerIndex
            // The eraser is excluded: it only ever takes content away, so a touch with it on an
            // empty frame has nothing to act on, and spawning a block would leave a blank one behind
            // plus an undo step for a gesture that changed nothing the artist can see.
            guard canvasManager.selectedTool != .eraser && canvasManager.selectedTool != .liquify else { return }
            // `displayedCelIndex`: under a Repeat the frame that has to be empty is the source
            // frame's, which is where `ensureCelAtCurrentFrame` spawns (§5.5, ruling 13).
            guard let host, canvasManager.layers.indices.contains(index),
                  host.strokeView.layerID == canvasManager.layers[index].id,
                  canvasManager.displayedCelIndex(inLayer: index, atFrame: canvasManager.currentFrame) == nil,
                  let celIdx = canvasManager.ensureCelAtCurrentFrame(layerIndex: index) else { return }

            let cel = canvasManager.layers[index].cels[celIdx]
            host.strokeView.observeCelContent(cel)
            host.installBaked(source: nil, image: nil)
            host.strokeView.bindContent(raster: cel.raster, vector: cel.vector)
            showLiveFill(on: host, layerID: canvasManager.layers[index].id, celID: cel.id)
            showLiveCelContentEdit(on: host, layerID: canvasManager.layers[index].id, celID: cel.id)
            host.installBaked(source: nil, image: nil)
        }

        /// What a layer's `bakedImageView` should show: the real `bakedImage`, or — while that cel's
        /// content is lifted into a Move piece — the transient "hole" preview computed at lift time.
        private func bakedSourceToDisplay(layerIndex: Int, celIndex: Int?) -> RasterSource? {
            guard let celIndex else { return nil }
            if let part = canvasManager.rasterMoveShown(celID: canvasManager.layers[layerIndex].cels[celIndex].id) {
                return part.remainder
            }
            if let piece = canvasManager.floatingPiece, piece.kind == .move,
               canvasManager.layers[layerIndex].id == piece.sourceLayerID,
               canvasManager.layers[layerIndex].cels[celIndex].id == piece.sourceCelID {
                return piece.remainderPreview
            }
            return canvasManager.layers[layerIndex].cels[celIndex].bakedImage
        }

        private func isFloatingMoveSource(layerIndex: Int, celIndex: Int?) -> Bool {
            guard let celIndex else { return false }
            if canvasManager.rasterMoveShown(celID: canvasManager.layers[layerIndex].cels[celIndex].id) != nil {
                return true
            }
            guard let piece = canvasManager.floatingPiece, piece.kind == .move else { return false }
            return canvasManager.layers[layerIndex].id == piece.sourceLayerID
                && canvasManager.layers[layerIndex].cels[celIndex].id == piece.sourceCelID
        }

        // MARK: - Who owns a canvas touch

        /// **The one value every gate on this canvas reads.** Fourteen decisions across three UIKit
        /// mechanisms used to spell their own predicate over these same inputs, and four defects —
        /// three of them inside one week — came out of two of those spellings disagreeing. They are
        /// stated once now, in `CanvasTouchOwner`, and this is the only place that gathers the inputs.
        ///
        /// **It takes them rather than reaching for them, and that is structural.** `activePanel` is
        /// `@State` on `DrawingView`, mirrored down to this coordinator; `selectedTool`,
        /// `floatingPiece` and the layer stack are on `CanvasManager`. No *object* can see all of it,
        /// which is why the answer could not live on either of them and why `CanvasTouchOwner` is a
        /// pure function over a value — the same argument, and the same testability, as
        /// `Tool.paintsOnCanvas`.
        ///
        /// `chrome` is the position-dependent half and is `.none` for every state-only gate. Pass
        /// `canvasChrome(at:)` when the question is about a particular point.
        func canvasTouchInputs(chrome: CanvasTouchChrome = .none) -> CanvasTouchInputs {
            let index = canvasManager.currentLayerIndex
            let layer = canvasManager.layers.indices.contains(index) ? canvasManager.layers[index] : nil
            // **Eight one-line reads and no decision, which is the point.** The one part of this that
            // had a decision in it — a layer's kind mapped to the kind the gates make of it — is
            // `CanvasActiveLayer.init(kind:)`, in the model, where a logic test can reach it. What is
            // left is eight fields, each the property it is named for, because this function is the
            // half of the arrangement nothing in the fast tier can link (see that initialiser's
            // comment, and `CanvasTouchInputs`' own, for the gap that leaves and what covers it).
            return CanvasTouchInputs(
                tool: canvasManager.selectedTool,
                fillMode: canvasManager.fillMode,
                panel: activePanel,
                hasFloatingPiece: canvasManager.floatingPieceHoldsTheCanvas,
                hasVectorFloat: canvasManager.vectorFloat != nil,
                activeLayer: CanvasActiveLayer(kind: layer?.kind),
                activeLayerIsOnScreen: layer != nil && canvasManager.isLayerEffectivelyVisible(index),
                chrome: chrome,
                scene3DSelected: canvasManager.scene3DSession != nil)
        }

        /// Which overlay's `hitTest` claims this point, in the order UIKit would ask them — the five
        /// `hitTest` overrides asked once, in one place, instead of by whoever remembers to.
        ///
        /// **Container coordinates.** Every one of these overlays is pinned to `containerView`, so a
        /// point in the container's space is a point in each of theirs; `handleTextPress` has relied
        /// on that since it grew its own hand-rolled version of this function.
        ///
        /// **The order is a stated precedence, not a reading of the view stack.** Every one of these
        /// five is `bringSubviewToFront`-ed by its own `update*` pass, so their real z-order depends
        /// on which pass ran last and is not something this function could ask. Only the first two
        /// are load-bearing today — `handleTextPress`, the one caller, asks whether the point is a
        /// live text box or one of its grips, and the text grips come first for the reason
        /// `makeUIView` gives where it adds them: a corner's target overlaps the move band, and the
        /// resize is the more specific gesture. A caller that needs a different tie-break between the
        /// other three should say so here rather than at its own site.
        func canvasChrome(at point: CGPoint) -> CanvasTouchChrome {
            if textTransformOverlay?.claimsTouch(at: point) == true { return .textHandle }
            if textOverlay?.claimsTouch(at: point) == true { return .textBoxOrBand }
            if puppetOverlay?.claimsTouch(at: point) == true { return .puppetPinOrPiece }
            if scene3DTouch?.claimsTouch(at: point) == true { return .jointDot }
            if transformOverlay?.claimsTouch(at: point) == true { return .transformBoxOrHandle }
            if shapeOverlay?.claimsTouch(at: point) == true { return .shapeHandleOrOutline }
            return .none
        }

        // MARK: - Select & Move overlays

        /// Whether the fill tool's lasso mode currently owns the selection overlay's lasso gesture.
        /// The predicate and the reasoning are `CanvasTouchInputs.isLassoFilling`'s.
        var isLassoFilling: Bool { canvasTouchInputs().isLassoFilling }

        // **`isEyedropperArmed` was here and is deleted**, because both of its readers now take
        // `eyedropperPressIsEnabled` and `selectionOverlayIsCapturing` off the shared value instead —
        // and a forwarding property nobody reads is the thing that drifts next. It was the 2026-08-22
        // pick-tool fix, this idea applied exactly once; the reasoning is now on
        // `CanvasTouchInputs.isEyedropperArmed`, which is where searches for the name should land.

        // MARK: - The 3D view (FIGURE_3D.md §5.6)

        func setUpScene3DTouch(_ view: Scene3DTouchView) {
            view.onTap = { [weak self] point in
                self?.canvasManager.scene3DTapped(at: point)
            }
            view.onOrbitBegan = { [weak self] in self?.canvasManager.beginScene3DOrbit() }
            view.onOrbit = { [weak self] travel in self?.canvasManager.orbitScene3D(by: travel) }
            view.onOrbitEnded = { [weak self] in self?.canvasManager.endScene3DOrbit() }
            view.dotAt = { [weak self] point, reach in self?.canvasManager.scene3DDot(at: point, reach: reach) }
            view.onDotTapped = { [weak self] joint in self?.canvasManager.selectScene3DJoint(joint) }
            view.onPoseBegan = { [weak self] joint, point in
                self?.canvasManager.beginScene3DPoseDrag(joint: joint, at: point)
            }
            view.onPoseMoved = { [weak self] point in self?.canvasManager.moveScene3DPoseDrag(to: point) }
            view.onPoseEnded = { [weak self] in self?.canvasManager.endScene3DPoseDrag() }
        }

        /// The 3D view takes one-finger touches exactly while `scene3DViewIsCapturing`, over every layer host.
        func updateScene3DTouch() {
            guard let view = scene3DTouch, let container = containerView else { return }
            let capturing = canvasTouchInputs().scene3DViewIsCapturing
            view.isUserInteractionEnabled = capturing
            if capturing { container.bringSubviewToFront(view) }
            updateScene3DLive()
        }

        /// The window on screen for the live picture, and the selected figure's picture on its host.
        func updateScene3DLive() {
            if let container = containerView, let hostView {
                let window = container.convert(hostView.bounds, from: hostView)
                let ppp = canvasContentScale * (container.window?.screen.scale ?? 2)
                let viewport = Scene3DViewport(window: window, pixelsPerPoint: ppp)
                if canvasManager.scene3DViewport != viewport { canvasManager.scene3DViewport = viewport }
            }
            let shown = canvasManager.scene3DShown
            for (id, host) in layerHosts where id != shown?.layerID && host.showsScene3DLive { host.endScene3DLive() }
            if let shown, let host = layerHosts[shown.layerID] { host.showScene3DLive(shown) }
            let session = canvasManager.scene3DSession
            scene3DTouch?.showDots(session == nil ? [] : shown?.dots ?? [], selected: session?.editor.joint,
                                   pinned: canvasManager.scene3DPinnedJoints)
            // The label's `s3dots:` follows the dots once no gesture holds them — never per frame of a drag.
            if canvasManager.liveEdit == nil { publishCanvasState() }
        }

        func updateSelectionOverlay() {
            guard let overlay = selectionOverlay, let container = containerView else { return }
            let touch = canvasTouchInputs()
            let lassoFilling = touch.isLassoFilling
            overlay.gesture = lassoFilling ? .closedLasso : SelectionOverlayView.Gesture(canvasManager.selectionMode)
            // Mirrored down every pass, same as `reconcileLayers` mirrors it to
            // `StrokeCanvasView.pencilOnlyDrawing` — see `SelectionOverlayView.pencilOnlyDrawing`'s
            // doc comment for why a selection drag needs this too. A lasso fill is a drawing edit by
            // the same test, so borrowing this recognizer also inherits the fix for free.
            overlay.pencilOnlyDrawing = canvasManager.pencilOnlyDrawing
            // `CanvasTouchInputs.selectionOverlayIsCapturing` — the same value
            // `updateActiveLayerAndTool` reads for the eyedropper's recognizer, which is the point:
            // its `!isEyedropperArmed` term is this overlay's half of the 2026-08-22 fix, and the two
            // sites disagreeing about it is what left the picking tap owned by nobody.
            overlay.isCapturingGestures = touch.selectionOverlayIsCapturing
            // The exterior hatch says "you cannot paint out there". While a piece is floating nobody
            // can paint anywhere — every host has declined interaction — so the stripes would be
            // stating a restriction that is not the live one, over artwork the artist is trying to
            // line the piece up against. The outline still shows, and travels with the piece.
            let floating = canvasManager.vectorFloat != nil || canvasManager.floatingPiece?.kind == .move
            overlay.updateSelection(canvasManager.selection,
                                    allowsOutsideInteraction: canvasManager.allowsPaintingOutsideSelection || floating)
            overlay.updateOpenLasso(canvasManager.openLasso)
            // LASSO_FILL.md §7.2/§7.4, pushed down the same way everything else here is: the overlay
            // decides whether this is new and owns the fade, so a pass that changes nothing costs a
            // UUID comparison. It is drawn here rather than over the layer stack because the tint has
            // to stay registered to the artwork when the artist zooms in to find their gap, and this
            // view is inside the transformed container.
            overlay.showLassoDiagnostic(canvasManager.lassoFillDiagnostic)
            // Layer hosts are added after this overlay, so without this the marching ants/hatch
            // render underneath layer content — bring it back to front when it has something to show.
            if overlay.isCapturingGestures || canvasManager.selection != nil
                || canvasManager.lassoFillDiagnostic != nil {
                container.bringSubviewToFront(overlay)
            }
        }

        func updateFloatingOverlay() {
            // Mirrored down every pass, same as `updateSelectionOverlay` mirrors it to
            // `SelectionOverlayView.pencilOnlyDrawing` — see that property's doc comment. Before
            // `.update(...)`: `handleTapOutside` can fire from the touch that this very pass is
            // reacting to, so the flag has to be current before the recognizer might ask for it.
            floatingOverlay?.pencilOnlyDrawing = canvasManager.pencilOnlyDrawing
            // The piece as its box shows it: a pass that lands mid-drag draws the box under the finger,
            // whose travel the piece learns only at the lift (`CanvasManager.boxNudge`).
            floatingOverlay?.setPictureComposited(hasInPlaceStreams && streamDisplaySurface?.isHidden == false
                                                  && canvasManager.shownFloatingPiece?.kind == .move)
            floatingOverlay?.update(canvasManager.shownFloatingPiece,
                                    isInteractive: canvasTouchInputs().floatingOverlayIsInteractive)
            guard let overlay = floatingOverlay, let container = containerView else { return }
            // **Puppet on a raster piece** (PUPPET_WARP.md P3): the pins over the piece, the box's grips down
            // (the overlay hides them in Puppet), and the live bend drawn at the screen's pixels per point.
            if canvasManager.drawingPuppetIsUp {
                canvasManager.puppetPicturePixelsPerPoint = canvasContentScale * (container.window?.screen.scale ?? 1)
                let size = container.bounds.size
                puppetOverlay?.update(isActive: true, pieceCorners: [.zero, CGPoint(x: size.width, y: 0),
                    CGPoint(x: size.width, y: size.height), CGPoint(x: 0, y: size.height)],
                    pins: canvasManager.puppet?.pins ?? [], canvasScale: canvasContentScale)
            } else if rasterPuppetIsUp, let piece = canvasManager.floatingPiece {
                canvasManager.puppetPicturePixelsPerPoint = canvasContentScale * (container.window?.screen.scale ?? 2)
                puppetOverlay?.update(isActive: true, pieceCorners: piece.canvasQuad.points,
                                      pins: canvasManager.puppet?.pins ?? [], canvasScale: canvasContentScale)
            } else if canvasManager.vectorFloat == nil {
                puppetOverlay?.deactivate()
            }

            // A piece lifted by the Move tool still belongs to its source layer, so it renders just
            // over that layer's host — the hole it came out of — rather than floating above everything
            // above it: between the halves that is the layer's stack position, and over the rest of the
            // frame (`LivePairCut.overHost`) it is over the picture with the host. Every other case puts
            // it back at the front, or the overlay would stay wedged below.
            if let piece = canvasManager.floatingPiece, piece.kind == .move,
               let sourceHost = layerHosts[piece.sourceLayerID] {
                container.insertSubview(overlay, aboveSubview: sourceHost)
            } else {
                container.bringSubviewToFront(overlay)
            }
            // The pins over the piece and its tap-away band, so a touch on the piece is the pins'.
            if rasterPuppetIsUp || canvasManager.drawingPuppetIsUp, let pins = puppetOverlay { container.bringSubviewToFront(pins) }
        }

        func updateShapeOverlay() {
            // First, and outside both guards: this is the funnel every shape-state transition already
            // goes through, so it is where the published `shape:` field stays honest even on the
            // passes that return early below.
            publishCanvasState()
            guard let overlay = shapeOverlay, let container = containerView else { return }
            guard canvasManager.shapeGestureActive, let shape = canvasManager.resolvedShape else {
                overlay.isActive = false
                return
            }
            let isAdjustable = canvasManager.isShapeInAdjustableState
            overlay.isActive = true
            // Set here as well as in `applyTransform`, so neither ordering of "transform changed" vs
            // "overlay appeared" can leave the handles the wrong size for a frame.
            overlay.canvasScale = canvasContentScale
            overlay.update(shape: shape, ink: canvasManager.shapeInk, showHandles: isAdjustable)
            // Above every layer host so it's visible and hit-testable; interaction is disabled
            // during shape following so touches pass through to the stroke view instead.
            //
            // **A producer, not a consumer of `CanvasTouchOwner`, and deliberately left one.**
            // `isShapeInAdjustableState` turns on `shapeGestureActive` and `resolvedShape` — state
            // none of that type's four inputs can see — so it cannot be an answer read back out of
            // it. What it feeds in is `ShapeOverlayView.claimsTouch(at:)`, which is the half of this
            // view's `hitTest` that *is* arbitration, and which `canvasChrome(at:)` asks.
            container.bringSubviewToFront(overlay)
            overlay.isUserInteractionEnabled = isAdjustable
        }

        /// Pushes the live text session down to the on-canvas editor, and nothing else. Cheap on
        /// every pass where nothing changed — `TextOverlayView.update` is written around that, since
        /// this runs on every SwiftUI pass like every other `update*` here.
        func updateTextOverlay() {
            guard let overlay = textOverlay, let container = containerView else { return }
            // However the function leaves: a box that has moved, grown or gone is what the follow reads.
            defer { followTextBox() }
            let active = canvasManager.textGestureActive
            overlay.update(isActive: active,
                           frame: canvasManager.textFrame,
                           recipe: canvasManager.textRecipe,
                           canvasScale: canvasContentScale)
            // Fed the same frame on the same pass, so the grips and the outline they grip cannot be
            // a frame apart. Handles stay up for the whole session, keyboard or not — an artist
            // sizing a wrap width does it while reading the text.
            //
            // **With one exception, added in stage 5: a `.projective` box being typed into.**
            // ADD_TEXT.md §1's unwarp-while-typing rule puts a *flat* box on screen there while the
            // model keeps the warped quad, so grips drawn from the model would sit on a quad the
            // artist cannot see, several inches from the box they are looking at. Illustrator hides
            // its envelope handles inside "edit contents" for the same reason. Tapping away restores
            // both the perspective and the grips.
            let flatEditing = canvasManager.textFrame.mode == .projective && canvasManager.textIsFocused
            textTransformOverlay?.update(isActive: active && !flatEditing,
                                         frame: canvasManager.textFrame,
                                         canvasScale: canvasContentScale,
                                         cornerMode: canvasManager.textCornerMode)
            guard active else { return }
            // Above every layer host so the box is visible and its band hit-testable. It claims only
            // the box and the band (`TextOverlayView.hitTest`), so everything else still falls
            // through to whatever is underneath.
            container.bringSubviewToFront(overlay)
            // And the grips above the editor, for the reason `makeUIView` states where they are
            // added: a corner's target overlaps the move band, and the resize is the more specific
            // gesture.
            if let textTransformOverlay { container.bringSubviewToFront(textTransformOverlay) }
        }

        /// **The canvas's own pan, kept in step with the text box being typed in** — `ViewportFollow`
        /// holds the rule and the session's bookkeeping; this is the one place it touches the view. A
        /// live session pans the canvas, by the same committed offset the artist's two fingers write, so
        /// that the box stands above the strip the timeline, the Text panel and the keyboard cover; the
        /// keyboard going gives back what only it needed, and the session's end pans the rest back.
        /// Animated, gently: the canvas is moving for the artist, not under them. The pan is the view's
        /// and never the document's: `canvasManager.viewTransform`, the saved record of the view, is
        /// written only when the artist's own fingers commit a gesture.
        ///
        /// Asked on every pass that can have moved the box or the strip — a typed character that grew it,
        /// the panel arriving, the keyboard rising or going — and idempotent, since a box that is where
        /// it should be asks for no pan. **Not while a finger holds the box or a grip** (`textFingerDown`): the
        /// drag is measured through the canvas's transform, and a canvas that moved under it would chase
        /// its own finger.
        func followTextBox() {
            guard let host = hostView, let container = containerView, !navigation.isFollowingFingers else { return }
            let pan: CGFloat
            if canvasManager.textGestureActive {
                guard !canvasManager.textFingerDown else { return }
                let visible = CGRect(x: 0, y: 0, width: host.bounds.width,
                                     height: max(0, host.bounds.height - max(coveredBottom, keyboardOverlap)))
                let box = container.convert(canvasManager.textFrame.boundingBox, to: host)
                pan = textFollow.follow(box: box, within: visible)
            } else {
                pan = textFollow.end()
            }
            guard pan != 0 else { return }
            navigation.pan(by: CGSize(width: 0, height: pan))
            UIView.animate(withDuration: 0.25, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
                self.applyTransform()
            }
        }

        /// The text session's pan, if one has been added — see `followTextBox`.
        private var textFollow = ViewportFollow()

        /// The prepared hosts are installed before the transient overlay comes off. Source
        /// admission and settlement share the same inputs, so this phase only updates the views.
        private func refreshAfterPreparedCanvasEdit(waitingForTheRender: Bool) {
            for host in layerHosts.values where !host.strokeView.hostIsBlanked {
                host.strokeView.refreshDisplayIfStale(waitingForTheRender: waitingForTheRender)
            }
            updateShapeOverlay()
            if !canvasManager.shapeGestureActive {
                shapeConstraintTimer?.invalidate()
                shapeConstraintTimer = nil
                isShapeConstraintEngaged = false
            }
        }

        func updateActiveLayerAndTool() {
            // **All four container recognizers, from one value, above the active-layer guard.**
            // Each of them used to carry its own spelling of the same four inputs, and the fill's
            // sat *below* the two guards further down — so with no layers, or with a layer whose
            // host had not been built yet, it was never re-evaluated and kept whatever value it last
            // held. `CanvasTouchInputs.fillPressIsEnabled` states the answer the assignment means,
            // which is why it moves up here with the other two; the live consequence is that Fill on
            // a document with no layers now dismisses an open menu and does nothing, instead of
            // being an inert tool whose recognizer was never switched on. `beginInteractiveFill`
            // guards the empty document itself.
            //
            // The reasoning that used to sit on each of the three lines now sits on the property it
            // moved into: `isEyedropperArmed` (why the Select panel is deliberately absent, and the
            // owner's bug of 2026-08-22), `textPressIsEnabled` (why text's Select clause is *not*
            // that bug in a different hat — `AddMenu.addTextRow` closes the panel on the way in,
            // and `SelectionAndMoveUITests.
            // testEnteringTextModeClosesTheSelectPanelSoTextsOwnGuardCannotBite` pins the order),
            // and `fillPressIsEnabled` (why lasso mode hands the drag to the selection overlay).
            let touch = canvasTouchInputs()
            eyedropperTapRecognizer?.isEnabled = touch.eyedropperPressIsEnabled
            textTapRecognizer?.isEnabled = touch.textPressIsEnabled
            placementPressRecognizer?.isEnabled = touch.placementPressIsEnabled
            fillTapRecognizer?.isEnabled = touch.fillPressIsEnabled
            // A drag cut short by the tool changing under it (a cancelled touch, a second finger)
            // leaves nothing on screen.
            if canvasManager.placementPlan == nil { placementPreview?.hide() }
            // A fourth alongside them, added with the Move box's tap-away commit — see
            // `handleMoveBoxCommit`. Above the active-layer guard with the other three, and for the
            // fill's reason: the states it has to switch *off* in include ones where that guard
            // returns early.
            moveBoxCommitRecognizer?.isEnabled = touch.moveBoxCommitIsEnabled

            guard canvasManager.layers.indices.contains(canvasManager.currentLayerIndex) else { return }
            let layer = canvasManager.layers[canvasManager.currentLayerIndex]
            guard let host = layerHosts[layer.id] else { return }

            // Also outside the AppliedTool guard: toggling "paint outside selection" doesn't touch
            // any of that struct's fields. Only applies to a cel the selection acts on.
            let celIdx = canvasManager.displayedCelIndex(inLayer: canvasManager.currentLayerIndex, atFrame: canvasManager.currentFrame)
            let celID = celIdx.map { layer.cels[$0].id }
            if let selection = canvasManager.selection, !canvasManager.allowsPaintingOutsideSelection,
               selection.acts(onLayer: layer.id, cel: celID) {
                host.strokeView.selectionClipPath = selection.path
            } else {
                host.strokeView.selectionClipPath = nil
            }

            // Each stroke tool draws with its own profile; a tool that lays no stroke leaves the
            // brush's in place for the next one that does.
            let strokeTool = canvasManager.selectedTool.strokeTool ?? .brush
            let profile = canvasManager.toolProfiles[strokeTool]

            // Only push new tool settings when something tool-relevant actually changed.
            let desired = AppliedTool(tool: canvasManager.selectedTool, color: canvasManager.brushColor, profile: profile, vectorEraserMode: canvasManager.vectorEraserMode, universalEraser: canvasManager.universalEraser)
            guard lastAppliedTool[layer.id] != desired else { return }
            lastAppliedTool[layer.id] = desired

            host.strokeView.brushColor = canvasManager.brushColor.resolvedUIColor(opacity: 1)
            host.strokeView.strokeTool = strokeTool
            host.strokeView.profile = profile
            host.strokeView.vectorEraserMode = canvasManager.vectorEraserMode
            host.strokeView.universalEraser = canvasManager.universalEraser
            // .fill is handled by fillTapRecognizer, not the stroke view.
        }

        /// What an interpolated frame's pixels depend on. Recomputing only when this changes makes
        /// the preview affordable: `updateUIView` runs every SwiftUI pass, and evaluating a recipe is
        /// two lattice embeddings, an ARAP solve and two canvas-sized renders.
        ///
        /// **It has no field list of its own, and that is the whole point of this type.** It used to
        /// enumerate the evaluation's inputs by hand — `celID`, `t`, `thicknessFade`, the reference
        /// versions, the local-edit ids — from a different file than the
        /// evaluation, and VECTOR_INTERPOLATION settled fact 11 records what that cost: *"It has
        /// bitten three times."* The failure is silent in the worst way — the canvas shows a stale
        /// frame forever, with every version number in sight looking right. The list was **still**
        /// three fields short when this was written: `mode`, `spacing` and the fitted lattices of the time
        /// were absent, and it survived only because today's UI happens to move a reference cel's
        /// `version` whenever it moves one of them. `.reproject`'s subject — the cel's *own* vector
        /// version, which is that mode's entire content — was a fourth.
        ///
        /// So the fix is not three more fields. `identity` is `DerivedCelContent.identity`, minted in
        /// `CanvasManager.derivedCelContent` **from the same locals as the render thunk, twenty lines
        /// apart**, which is the anti-drift property: an input added to the evaluation is added in
        /// front of the eyes of whoever is adding it to the identity. There is no longer anywhere here
        /// for a field to go missing from. What is left is the one input that is genuinely this
        /// caller's and not the derivation's:
        ///
        /// - `preview` — which *quality* to ask for. Deliberately not in the identity: a derivation
        ///   names the picture, and `render(_:)` takes the quality, so the same in-between at two
        ///   qualities is one identity and two entries here. That is the shape the memo in
        ///   `PixelOps.rasterize` relies on, and it must not be pushed down.
        private struct InterpolationPreviewKey: Equatable {
            let identity: AnyHashable
            let preview: Bool
        }

        private var interpolationPreviewKeys: [UUID: InterpolationPreviewKey] = [:]

        /// **The cel a layer's host shows at the current frame, and what goes in its derived slot** —
        /// one walk's answer, asked by `updateInterpolationPreviews` for every host and by the live
        /// pair for the one it cuts at, so the two cannot resolve a layer differently. The frame is
        /// §5.5's: a host under a Repeat shows the cel of the frame it is repeating, derived there.
        private func shownCel(ofLayerAt index: Int,
                              in walk: (tree: [RenderNode], poses: [Int: PoseMap], frames: [Int: Int]))
        -> (cel: Cel, preview: LiveCelPreview)? {
            let frame = walk.frames[index] ?? canvasManager.currentFrame
            guard let celIndex = canvasManager.activeCelIndex(inLayer: index, atFrame: frame) else { return nil }
            let cel = canvasManager.layers[index].cels[celIndex]
            return (cel, canvasManager.livePreview(forCel: cel, atFrame: frame, inheriting: walk.poses[index]))
        }

        /// Each host's derived picture: a hold's in-between drawn into the host that draws itself, the
        /// motion-group tint, and nothing where the layer derives nothing at the current frame.
        func updateInterpolationPreviews() {
            // §4.4's per-leaf poses, resolved once for the whole loop rather than per layer: the
            // accumulation is a walk of the tree, and asking it inside the loop would make this pass
            // quadratic in the layer count for a document nobody has posed.
            // …and §5.5's source frames off the same walk: a host under a Repeat previews the cel
            // of the frame it is showing, derived at that frame.
            let walk = canvasManager.renderTreeAndPoses(atFrame: canvasManager.currentFrame)
            for (layerIndex, layer) in canvasManager.layers.enumerated() {
                guard let host = layerHosts[layer.id] else { continue }
                // TODO (124): the pose the layer's own space is shown through, off the same walk, so
                // the live stroke and a raster layer's pixels sit where the composite puts them.
                let placement = canvasManager.celContentPlacement(ofLayerAt: layerIndex, in: walk)
                guard let shown = shownCel(ofLayerAt: layerIndex, in: walk) else {
                    host.contentPlacement = placement
                    interpolationPreviewKeys.removeValue(forKey: layer.id)
                    host.strokeView.showHeldDerivation(nil)
                    host.strokeView.setInterpolationImage(nil)
                    continue
                }
                // **A derivation a hold changes is drawn off the main thread** (TODO (179)) — an in-between
                // under an interpolation drag, a cel an animation group's graph drag poses: only the ones
                // the drag changes, at `.preview` quality, into the host's surface — and every other host
                // keeps the picture it has, at the quality it has it, so the drag's touch-down and lift
                // re-render nothing they do not change.
                let held = canvasManager.liveEdit.flatMap { $0.changesDerivation(of: shown.cel) ? $0 : nil }
                if held == nil { host.strokeView.showHeldDerivation(nil) }
                // **The whole per-layer decision is `LiveCelPreview`, and none of it is left here** —
                // read that type for why. What this loop used to do instead was ask
                // `cel.interpolation != nil` first, which is a test for *one* of the two derivation
                // sources, so a cel animated purely by a transform key took the no-recipe exit and
                // the canvas drew its resting ink at every frame of a move the export was animating.
                switch shown.preview {
                case .derived(let derived):
                    // **Only a hold's in-between is drawn here**, off the main thread into its host's
                    // surface (TODO (179)), and only on a host that draws itself: the layer a hold is on
                    // is in the live run (`HeldEdit.hostLayerID`). Every other derived picture is the
                    // merged pictures' — the bake at rest, which carries the pose and the in-between
                    // (`FrameBakeKey`), and the live pair's middle minted with the halves
                    // (`LiveActivePicture.derived`) — so none is rendered on the main actor (TODO (53),
                    // (145), (125); SCHEDULER.md rule 2).
                    guard held != nil, !host.isBlanked else { continue }
                    let key = InterpolationPreviewKey(identity: derived.identity, preview: true)
                    guard interpolationPreviewKeys[layer.id] != key else { continue }
                    interpolationPreviewKeys[layer.id] = key
                    host.strokeView.showHeldDerivation(derived, placement: placement)
                case .cleared:
                    host.contentPlacement = placement
                    // The seam's contract is that nil means "not yet" rather than "empty" — a recipe
                    // can be malformed while a reference is being re-picked — so the cel falls back
                    // to what it stores rather than keeping a stale in-between on screen.
                    interpolationPreviewKeys.removeValue(forKey: layer.id)
                    host.strokeView.setInterpolationImage(nil)
                }
            }
        }

        // MARK: - Onion skin

        /// The onion-skin view, over the whole container: a whole-canvas picture shown through the
        /// window (`CanvasPictureView`), so a ghost re-made on every frame step hands the render
        /// server nothing new. A ghost is artwork — neighbouring frames' drawings — so it is shrunk
        /// filtered like the layers' ink, and it is magnified bilinear on purpose (`makeUIView`): a
        /// soft ghost is what is wanted at both ends of the zoom, and `OnionSkinBudget` may make it
        /// well below canvas resolution.
        static func makeOnionSkinView() -> CanvasPictureView {
            let view = CanvasPictureView()
            view.smoothWhenMagnified = true
            view.translatesAutoresizingMaskIntoConstraints = false
            return view
        }

        /// What produced the image currently on screen. A hit means nothing the picture depends on
        /// has moved, and the composite — up to ten canvas-sized draws — is skipped entirely.
        ///
        /// Each ghost carries its cel's raster cache key. Keep the source cels and mask alive
        /// with the key so an address cannot be reused while it still identifies a picture.
        ///
        /// **Placement is not in it**, and used to be: the two placements were two views, so moving
        /// between them had to re-assign the image. There is one view now and one composite, and
        /// Behind differs only in the clip — which is `OnionSkinRenderKey.ink`'s business, not this
        /// key's. Leaving it here would rebuild the whole ghost stack on a setting that no longer
        /// changes a pixel of it.
        private struct OnionSkinKey: Equatable {
            let images: [OnionSkinRasterCache.Key]
            let opacities: [CGFloat]
            let tints: [UIColor?]
            let width: Int
            let height: Int
            let mask: ObjectIdentifier?

            init(frames: [OnionSkinGhost], size: CGSize, mask: CGImage?) {
                images = frames.map(\.key)
                opacities = frames.map(\.opacity)
                tints = frames.map(\.tint)
                width = Int(size.width.rounded())
                height = Int(size.height.rounded())
                self.mask = mask.map(ObjectIdentifier.init)
            }
        }

        /// Held only so `OnionSkinRenderKey`'s addresses cannot alias — never read. See the key's doc
        /// comment. Cleared whenever the key is, so nothing outlives the entry it protects.
        private var onionSkinKeyImages: [OnionSkinGhost] = []
        private var onionSkinKeyMask: CGImage?
        /// **Everything the ghost is made of, in one value the main thread can compare without
        /// drawing anything.** `ghosts` is the stack of neighbouring drawings; `ink` names the
        /// current layer's own picture that the Behind placement subtracts, unrendered; `inkOpacity`
        /// rides beside it because a layer-opacity drag changes the cut without changing which cel
        /// it is cut from.
        private struct OnionSkinRenderKey: Equatable {
            let ghosts: OnionSkinKey
            let ink: OnionSkinRasterCache.Key?
            let inkOpacity: CGFloat
        }

        /// **The onion skin renders off the main thread, exactly as the sandwich and the vector base
        /// already do** — RENDER.md §2.2, *"the main thread never composites"*, reaching the last
        /// path in the app that was exempt from it.
        ///
        /// MEASURED on the owner's iPad 9 in Release, per frame flip, before this queue existed:
        /// `OnionSkinFrame.composite` **13.5 ms at 2048², 41.1 at 3584², 49.0 at 4096²**, and
        /// `OnionSkinClip.mask` a further 1.8 / 5.4 / 7.3 — all of it inside `updateUIView`, on a
        /// 41.7 ms budget. On an *edit* the dominant term was `OnionSkinInkRequest.render` instead,
        /// at 21.5-35.8 ms twice per stroke or undo press. So the ghost was the largest single cost
        /// in all three symptoms the owner reported, and it is the only renderer here that had no
        /// queue of its own.
        ///
        /// Serial and `.userInitiated`, coalescing on the latest key through `onionRebuilds` — the live
        /// pair's contract, for its reasons: a scrub moves the key at display rate and every job is a
        /// skin-sized render nobody will see.
        private static let onionQueue = DispatchQueue(label: "com.paintapp.CanvasView.onion",
                                                      qos: .userInitiated)

        /// The ghost's rebuilds, one in flight: a key asked for mid-rebuild waits, replaced by any newer
        /// one, and is rendered when the rebuild in flight lands (`LatestWins`).
        private let onionRebuilds = LatestWins(queue: Coordinator.onionQueue)

        /// What a rebuild has been asked for. Compared against the key this pass derives, so a pass
        /// that changes nothing schedules nothing.
        private var onionRequestedKey: OnionSkinRenderKey?

        /// The finished ghost and its cut. Both nil until the first rebuild lands, which is one
        /// hop rather than a freeze — RENDER.md §2.13's ruling applied to the ghost.
        private var onionSkinComposite: UIImage?
        /// Nil is a legitimate answer (In Front, or no ink to subtract), so this is not a
        /// "have we built one yet" flag — `onionSkinComposite` is.
        private var onionSkinClipImage: CGImage?

        func updateOnionSkin() {
            guard let view = onionSkinView else { return }

            // **Above every layer host and above `sandwichAbove`, under both placements** — the
            // owner's ruling, and the one z-order statement left in the app now that
            // `reconcileLayers` no longer threads a ghost through the stack. Done here every pass —
            // `bringSubviewToFront` on a view already at the front is a no-op inside UIKit — and
            // before the guards below, so the ordering does not depend on whether there is a ghost
            // to show this pass. Everything `updateUIView` calls after this re-fronts itself, so the
            // chrome overlays still end up above it.
            view.superview?.bringSubviewToFront(view)

            // Every write below is guarded by a read, because this runs on every SwiftUI pass and
            // almost all of them change nothing — the same discipline `reconcileLayers` and
            // `LayerHostView.setContentMask` already keep, so an idle pass costs comparisons rather
            // than Core Animation traffic.
            func blank() {
                // The view holds nothing while it is off: a ghost left on a hidden view is still
                // resident, and on a 4K document that is the whole onion-skin budget parked where
                // nobody can see it.
                if !view.isHidden { view.isHidden = true }
                view.show(nil)
                onionSkinKeyImages = []
                onionSkinKeyMask = nil
                onionRequestedKey = nil
                onionRebuilds.cancel()
                onionSkinComposite = nil
                onionSkinClipImage = nil
            }

            guard canvasManager.isOnionSkinEnabled else { return blank() }

            guard let frames = PlaybackTrace.span(.onionFrames, {
                OnionSkinSettingsSource().visibleGhosts(for: canvasManager)
            })
            else { return blank() }
            guard !frames.isEmpty, let canvasSize = canvasManager.canvasSize else { return blank() }

            // Every ghost belongs to the current layer and shares its live mask. Keep the
            // previous picture until the pending mask lands and calls back here.
            let mask: CGImage?
            switch PlaybackTrace.span(.onionMask, { updateLiveMask() }) {
            case .none: mask = nil
            case .ready(let prepared): mask = prepared
            case .pending: return
            case .failed: return blank()
            }

            // The artist's resolution setting, applied here and carried into the cache key below —
            // so changing it rebuilds rather than reusing a composite at the old resolution.
            let size = OnionSkinBudget.compositeSize(for: canvasSize,
                                                     resolution: canvasManager.onionSkin.resolution)

            // **Behind, in one line: name the artist's own ink so the rebuild can subtract it, at
            // its own opacity.** `onionSkinInkRequest` is what reads the placement setting — In
            // Front answers nil and `OnionSkinClip.mask` hands §6.4's coverage straight back, so
            // that placement is byte-for-byte what it was before the ruling. No branch here: this
            // coordinator is not reachable from a headless test, so the decision lives where one
            // can hold it. `onionSkinInkOpacity` rides in the key separately because it changes the
            // cut without changing which cel the cut is made from.
            let ink = canvasManager.onionSkinInkRequest(at: size)
            let key = OnionSkinRenderKey(ghosts: OnionSkinKey(frames: frames, size: size, mask: mask),
                                         ink: ink?.key,
                                         inkOpacity: canvasManager.onionSkinInkOpacity)
            if key != onionRequestedKey {
                onionRequestedKey = key
                onionSkinKeyImages = frames
                onionSkinKeyMask = mask
                requestOnionRebuild(for: key, frames: frames, size: size, mask: mask, ink: ink,
                                    inkOpacity: canvasManager.onionSkinInkOpacity)
            }

            applyOnionSkin(to: view)
        }

        /// Puts whatever the last rebuild produced on screen. **The only place the ghost's three
        /// Core Animation properties are written**, so a rebuild landing between two SwiftUI passes
        /// shows up without one — the same reason `FrameBaker.onFrameFinished` exists for the
        /// composite.
        private func applyOnionSkin(to view: CanvasPictureView) {
            // **Nothing to show yet is hidden, not blanked.** `blank()` drops the pending request
            // too, so using it here would cancel the rebuild that is about to answer. One hop with
            // no ghost on the very first engage is RENDER.md §2.13's ruling reaching the ghost:
            // the previous picture stays and the main thread does not freeze, and on the first pass
            // there is no previous picture.
            guard let composite = onionSkinComposite else {
                if !view.isHidden { view.isHidden = true }
                view.show(nil)
                return
            }
            // The ghost and its cut together: the clip is drawn into the window with the ghost, so
            // neither is a picture of its own for the render server.
            view.show(composite, clip: onionSkinClipImage)
            // **Always 1, and this used to be a bug.** `OnionSkinFrame.composite` already draws
            // every frame at its own opacity, and the line here previously multiplied a single
            // frame's opacity in a second time — so the shipped one-skin default rendered at
            // 0.3 × 0.3 = 0.09 while the comment above it said the opposite was happening.
            if view.alpha != 1 { view.alpha = 1 }
            if view.isHidden { view.isHidden = false }
        }

        /// Renders the ghost and its cut on `onionQueue` and hands both back on the main actor.
        ///
        /// Everything crossing the boundary is a value or an already-finished image: `frames` holds
        /// `UIImage`s the reduced-source cache already produced, `mask` is the compositor's own
        /// shared coverage, and `ink` is an `OnionSkinInkRequest` — a cel and two sizes — whose
        /// `render()` goes through the same lock-protected store the main-thread spelling used.
        private func requestOnionRebuild(for key: OnionSkinRenderKey, frames ghosts: [OnionSkinGhost],
                                         size: CGSize, mask: CGImage?, ink: OnionSkinInkRequest?,
                                         inkOpacity: CGFloat) {
            onionRebuilds.request {
                return {
                    // R2 (SCHEDULER.md): the ghost's pictures ask the one budget in the `.soon` lane, which
                    // evicts only what is kept in case — a refusal draws nothing and the next pass asks again.
                    let picture = JobClass.$outsideAJob.withValue(.soon) { () -> (ghost: UIImage, clip: CGImage?)? in
                        // The ghosts' own pixels too are made here, never on the main thread (rule 2).
                        guard let frames = OnionSkinGhost.draw(ghosts) else { return nil }
                        // Behind's ink refused is no ghost either: shown without its cut it covers the drawing.
                        let inkImage = ink?.render()
                        guard ink == nil || inkImage != nil else { return nil }
                        return OnionSkinClip.ghost(frames, size: size, layerMask: mask, subtracting: inkImage,
                                                   opacity: inkOpacity)
                    }
                    let composite = picture?.ghost, clip = picture?.clip
                    return { [weak self] in
                        PlaybackTrace.span(.renderLanded) {
                            self?.finishOnionRebuild(key: key, composite: composite, clip: clip)
                        }
                    }
                }
            }
        }

        /// **Both or neither, and only if it is still the picture that was asked for** — the same
        /// two rules `finishSandwichRebuild` keeps, for the same reason: a ghost from this frame
        /// under a cut from the last one is a wrong picture rather than a stale one. A newer key asked
        /// for while this one rendered is minted when this landing returns (`LatestWins`).
        private func finishOnionRebuild(key: OnionSkinRenderKey, composite: UIImage?,
                                        clip: CGImage?) {
            guard key == onionRequestedKey else { return }
            guard let composite else {
                // Refused by the one budget — the ghost is R2 and yields to the answers holding it. The
                // picture up stays, and the ghost is asked for again once they have had their turn.
                onionRequestedKey = nil
                askForOnionSkinAgain()
                return
            }
            onionSkinComposite = composite
            onionSkinClipImage = clip
            // `showsOnionSkin` rather than `isOnionSkinEnabled`, and the difference is a real race
            // rather than tidiness: a rebuild in flight when the artist presses play would otherwise
            // put its ghost on screen *after* `blank()` had taken the last one off.
            if let view = onionSkinView, canvasManager.showsOnionSkin { applyOnionSkin(to: view) }
        }

        /// One deferred `updateOnionSkin` however many rebuilds the budget refuses meanwhile.
        private var onionRetryArmed = false

        private func askForOnionSkinAgain() {
            guard !onionRetryArmed else { return }
            onionRetryArmed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + TouchFlag.settle) { [weak self] in
                guard let self else { return }
                self.onionRetryArmed = false
                self.updateOnionSkin()
            }
        }

        // MARK: - Smart-shape detection (hold-to-detect: accumulate stroke points, fire after ~1s idle)

        private func startShapeDetection(host: LayerHostView) {
            guard canvasManager.selectedTool == .pen || canvasManager.selectedTool == .pencil else { return }
            guard !canvasManager.shapeGestureActive else { return }
            // **A held pen during a take is timing, not a request for a circle** — KEYFRAMES.md §7
            // stage 10. Smart-shape detection fires on the pen holding still, which is precisely
            // what an artist does to record a hold; leaving it armed would turn every pause in a
            // performance into a shape and throw the take's ink away with it.
            guard !canvasManager.timingStrokeIsLive else { return }
            shapeDetectionSamples.removeAll()
            shapeDetectionHost = host
            shapeDetectionActive = true
            shapeLastPoint = nil
            shapeFollowFrame = nil
            armShapeHoldTimer()
        }

        /// Starts the poll that asks `shapeHoldClock` whether the pen has been still long enough.
        ///
        /// The timer only *asks*; its own firing time is not an input to the answer, which is a
        /// subtraction between two `UITouch.timestamp`s. That is what makes a main-thread stall
        /// unable to manufacture a hold — see `ShapeHoldClock` for the full argument, and for why a
        /// wall-clock deadline (and then a tuned "was the app awake" threshold) were both wrong.
        ///
        /// A fixed-rate repeat rather than the old re-arm-per-sample: an Apple Pencil delivers ~120
        /// samples a second, so re-scheduling a one-shot `Timer` on every one of them allocated on
        /// the order of a hundred timers a second on the drawing hot path. Nothing needed the timer
        /// rebuilt; only the deadline moved, and the deadline no longer lives on the timer at all.
        private func armShapeHoldTimer() {
            shapeHoldTimer?.invalidate()
            shapeHoldClock = ShapeHoldClock()
            shapeHoldTimer = Timer.scheduledTimer(withTimeInterval: ShapeHoldClock.tickInterval,
                                                  repeats: true) { [weak self] timer in
                // `MainActor.assumeIsolated` rather than a `Task { @MainActor in }` hop: the timer
                // callback already runs on the main thread, so the hop was pure scheduling latency
                // between the tick and the answer.
                MainActor.assumeIsolated {
                    // A repeating timer is retained by the run loop, so unlike the one-shot it used
                    // to be it does not expire on its own — and a Coordinator torn down mid-stroke
                    // would leave it ticking for the life of the process. Every ordinary exit
                    // (`cancelShapeDetection`, `fireShapeDetection`) invalidates it; this covers the
                    // one that has no `self` left to do so.
                    guard let self else { timer.invalidate(); return }
                    guard self.shapeDetectionActive else { return }
                    if self.shapeHoldClock.isHoldComplete { self.fireShapeDetection() }
                }
            }
        }

        /// Last position that counted as movement — filters out Apple Pencil's sub-pixel micro-moves,
        /// which would otherwise mean the pen is never still and the hold could never complete.
        private var shapeLastPoint: CGPoint?

        /// Captured on the first sample of shape following: finger position relative to the shape's
        /// centre, its size, and its detected rotation. See `ShapeGeometry.FollowFrame`.
        private var shapeFollowFrame: ShapeGeometry.FollowFrame?

        /// Writes a dragged geometry back onto the pending shape, which repaints the overlay
        /// (`heldPictureMoved`).
        fileprivate func applyShapeDrag(_ geometry: ShapeGeometry) {
            canvasManager.updateInteractiveShape(startPoint: geometry.startPoint,
                                                 endPoint: geometry.endPoint,
                                                 rotation: geometry.rotation)
        }

        private func handleStrokeMoved(_ sample: VectorSample, penTime: TimeInterval, host: LayerHostView?) {
            guard shapeDetectionActive else { return }
            guard let host, host === shapeDetectionHost else { return }
            shapeDetectionSamples.append(sample)
            let point = sample.point
            // Only past 2pt does a sample count as movement — otherwise Pencil micro-moves would
            // mean the pen is never "still" and the hold could never complete.
            let moved: Bool
            if let last = shapeLastPoint {
                moved = hypot(point.x - last.x, point.y - last.y) > 2
            } else {
                moved = true
            }
            // **Every** sample is reported, moving or not: a sub-threshold sample is exactly what a
            // parked pen delivers, and it is what advances the "how long has it been still" end of
            // the subtraction. The old code returned here for those, which was fine when a wall-clock
            // Timer was counting and is the whole signal now that the pen's clock is.
            shapeHoldClock.sample(at: penTime, moved: moved)
            // Deliberately only on a real move, as before: a sub-threshold sample must accumulate
            // toward the 2pt threshold rather than resetting the reference under it, or a slow drag
            // made entirely of micro-moves would read as stillness.
            if moved { shapeLastPoint = point }
        }

        private func cancelShapeDetection() {
            shapeHoldTimer?.invalidate()
            shapeHoldTimer = nil
            shapeDetectionActive = false
            shapeDetectionSamples.removeAll()
            shapeDetectionHost = nil
        }

        private func fireShapeDetection() {
            // Mandatory now the tick repeats. A one-shot Timer that has fired is already off the run
            // loop, so dropping the reference used to be enough; a repeating one is retained by the
            // run loop and would keep calling into a Coordinator whose detection is over, forever.
            shapeHoldTimer?.invalidate()
            shapeHoldTimer = nil
            guard shapeDetectionActive else { return }
            shapeDetectionActive = false
            // Read before anything resets it: this is the quantity the whole fix turns on, and a
            // recording that shows it near 0 while wall clock jumped is the stall, stated.
            let stillOnFire = shapeHoldClock.stillDuration
            let samples = shapeDetectionSamples
            shapeDetectionSamples.removeAll()
            guard samples.count >= 3,
                  let host = shapeDetectionHost,
                  let layerID = host.strokeView.layerID,
                  canvasManager.layers.contains(where: { $0.id == layerID }) else {
                shapeDetectionHost = nil
                return
            }
            shapeDetectionHost = nil

            let points = samples.map(\.point)
            let shape = ShapeDetector.detect(from: points)
            // The one line a recording of this bug had no way to contain: the stall and the vanished
            // ink were both visible, but nothing said what joined them. Recording the `nil` outcome
            // is half the point — a hold that detected nothing silently kills shape detection for the
            // rest of the stroke (`shapeDetectionActive` is already false with no re-arm), which is
            // its own confusing behaviour and is otherwise invisible.
            ActionRecorder.ifRecording {
                $0.note("shapeHold fired after \(ShapeDetector.pathLength(points).rounded())pt, "
                        + "\(samples.count) samples, "
                        + String(format: "%.2fs still on the pen's clock", stillOnFire)
                        + " -> \(shape.map { String(describing: $0.kind) } ?? "none")")
            }
            guard let shape else { return }

            let mask = liveMaskImage
            // Revert the partial stroke painted during the hold period.
            host.strokeView.discardStrokeInProgress()

            canvasManager.beginInteractiveShape(shape, samples: samples)
            if canvasManager.shapeGestureActive, let mask, let canvasSize = canvasManager.canvasSize {
                shapeOverlay?.setInkMask(mask, canvasSize: canvasSize)
            }
            updateShapeOverlay()
            // Whatever is on the glass *now* is the hand that drew the shape, not a request to snap
            // it. This is the moment a finger that lands becomes a hold (`ModifierHold`), so it is
            // also the only moment at which "already resting" and "joined afterwards" are
            // distinguishable — see `currentAccompanyingFingers()`. Seeded before the refresh below,
            // which would otherwise engage the snap on a palm the instant the shape appeared.
            shapeFingers = JoinedTouches(baseline: canvasManager.modifierHold.fingers)
            refreshShapeConstraint()
        }

        // MARK: - Fit / transform

        func hostBoundsDidChange() {
            guard let host = hostView, let container = containerView,
                  let canvasSize = canvasManager.canvasSize,
                  canvasSize.width > 0, canvasSize.height > 0 else { return }

            if container.bounds.size != canvasSize {
                container.bounds = CGRect(origin: .zero, size: canvasSize)
            }

            let hostBounds = host.bounds
            guard hostBounds.width > 0, hostBounds.height > 0 else { return }
            fitScale = min(hostBounds.width / canvasSize.width, hostBounds.height / canvasSize.height)
            if baseCenter == nil {
                baseCenter = CGPoint(x: hostBounds.midX, y: hostBounds.midY)
                // The first time the canvas has a host is the one moment the saved view applies —
                // TODO (77). After it, the committed transform is the artist's and the record
                // follows it (`commitNavigation`), never the other way round.
                if let saved = canvasManager.viewTransform {
                    navigation = CanvasViewNavigation(saved)
                }
            }
            applyTransform()
            // A host that changed size — a turn, Split View — moves the strip a box is lost in.
            followTextBox()
        }

        /// What one canvas point measures on screen. The shape overlay divides its chrome by this so
        /// handles stay a fixed size in screen points however far the artist has zoomed.
        private var canvasContentScale: CGFloat { fitScale * navigation.scale }

        private func applyTransform() {
            // On every exit, including the no-op early return: the label has to track the transform
            // even on the passes that change nothing in Core Animation, or a test reads a stale
            // value — and **after the container's transform is written**, because `movebox:` is
            // read through it. See `publishCanvasState`.
            defer { publishCanvasState() }
            // Above the early return for exactly the reason stated for `publishCanvasState`: the
            // identity guard skips passes that change nothing in Core Animation, and anything
            // downstream that has to track the transform reads a stale value if it sits below.
            shapeOverlay?.canvasScale = canvasContentScale
            // The text box's outline and its move band are screen-point chrome for the same reason
            // the shape handles are, so the scale has to reach it on the same passes.
            textOverlay?.canvasScale = canvasContentScale
            // And its grips, which are the reason ADD_TEXT.md §1 forbids copying
            // `TransformHandleView`'s fixed 24×24: this is the push that keeps a handle 14 pt at
            // 0.3× zoom instead of 14 canvas points.
            textTransformOverlay?.canvasScale = canvasContentScale
            // And the Move tool's box, which carried the same defect until 2026-08-21 and is the
            // overlay ADD_TEXT.md §1 was pointing *at* when it said not to copy the fixed 24×24.
            transformOverlay?.canvasScale = canvasContentScale
            puppetOverlay?.canvasScale = canvasContentScale
            guideOverlay?.canvasScale = canvasContentScale
            // And the Freehand lasso's start node, whose size and reach are screen points too.
            selectionOverlay?.canvasScale = canvasContentScale
            guard let container = containerView, let baseCenter else { return }
            let scale = fitScale * navigation.scale
            let rotation = navigation.rotation
            let offset = navigation.offset

            // Reassigning .transform/.center to identical values still forces a Core Animation
            // update pass; guard it so unrelated renders (e.g. every point of a stroke) don't
            // perturb the active stroke's touch tracking.
            if let last = lastAppliedTransform, last.scale == scale, last.rotation == rotation, last.offset == offset {
                return
            }
            lastAppliedTransform = (scale, rotation, offset)

            // After the identity guard above, so the recording gets one line per *actual* change
            // rather than one per SwiftUI pass — the guard already thins this to the transitions a
            // reader cares about. Both halves go in: the committed baseline and the live gesture
            // contribution are folded together only when the gesture ends (`commitNavigation`), so a
            // recording that shows `live` never returning to identity is showing one that never did. A
            // recording only: one per frame of a pan is the rate `ifRecordingInFull` exists to keep out
            // of the flight ring.
            ActionRecorder.ifRecordingInFull {
                $0.transform(committedScale: navigation.committedScale,
                             committedRotation: navigation.committedRotation,
                             committedOffset: navigation.committedOffset,
                             liveScale: navigation.liveScale, liveRotation: navigation.liveRotation,
                             liveOffset: navigation.liveOffset,
                             appliedScale: scale, appliedRotation: rotation,
                             appliedOffset: CGSize(width: offset.width, height: offset.height))
            }

            container.transform = CGAffineTransform.identity.rotated(by: rotation).scaledBy(x: scale, y: scale)
            container.center = CGPoint(x: baseCenter.x + offset.width, y: baseCenter.y + offset.height)
            redrawWindowPicturesForTheView()
            if navigation.isFollowingFingers { navigationWrites += 1 }
        }

        // MARK: - Gestures

        /// How often the fingers' own gesture has moved the view — the canvas, or the selected 3D figure's free view
        /// when the pair is its (`CanvasTouchCore.NavigationTarget.scene3DView`) — and how often it was refused: what
        /// the flight recorder reads to say the canvas stopped following a hand (`CanvasTouchAudit`).
        private var navigationWrites = 0
        private var navigationRefusals = 0

        func canvasTouchReading() -> CanvasTouchAudit.Reading? {
            guard let container = containerView, let touches = canvasTouches else { return nil }
            return .init(source: ObjectIdentifier(container), count: touches.core.count,
                         fingers: touches.core.fingerCount, isAtRest: touches.core.isAtRest,
                         writes: navigationWrites, refusals: navigationRefusals)
        }

        /// **Everything this coordinator hangs on a layer's stroke recognizer**, when its host is built.
        /// The stroke view wires its own four callbacks (`StrokeCanvasView.installStrokeRecognizer`).
        private func configure(_ recognizer: StrokeGestureRecognizer, forLayer id: UUID) {
            // Debug-recorder name only (see `setUpGestures`), per layer because every layer has one.
            recognizer.name = "stroke.\(id.uuidString.prefix(8))"
            recognizer.mayDraw = { [weak self] touch, event in
                self?.canvasTouches?.mayDraw(touch, in: event) ?? false
            }
            // The canvas touch's one entry — see `CanvasManager.canvasInteractionBegan`.
            // **`mayContinueTake` is true here** (KEYFRAMES.md §7 stage 10): this is the entry that
            // can become a timing stroke, so it must not end the take it is part of. A finger is
            // watched before it counts (it may be the first of a two-finger pan); a pencil acts at once.
            recognizer.onSingleTouchBegan = { [weak self] touch in
                self?.canvasManager.canvasInteractionBegan(mayContinueTake: true,
                                                           mayBeATransform: touch.type != .pencil)
            }
        }

        /// **Which of these reject a finger while pencil-only drawing is on, and which must not.**
        /// The preference is `CanvasManager.pencilOnlyDrawing`, and the question is not "is this a
        /// touch?" but "would this input have drawn?" — pencil-only means *drawing* is the pen's job,
        /// never that the canvas stops listening to hands.
        ///
        ///  * `canvas.touches` — **never gated.** Two-finger navigation is the reason a hand is on the
        ///    glass at all in pencil-only mode, the undo and redo taps have no pen spelling, and a pencil
        ///    cannot supply a second contact; gating it would leave an artist holding a pen unable to pan
        ///    their own canvas or undo.
        ///  * `fillPress` — **gated,** in `handleFillPress`. A fill is a drawing edit: it replaces
        ///    pixels, pushes an undo entry, and `minimumPressDuration = 0` makes a stray palm tap a
        ///    completed flood. This was the second hole in pencil-only mode, reported by the owner.
        ///  * `catchAll` — **half gated,** in `handleCatchAllTap`: the notice it raises is gated, the
        ///    menu dismissal is not. See that handler for why those two split.
        ///  * `eyedropperPress` — **gated,** in `handleEyedropperPress`, and it is the one entry here
        ///    whose gating is not about protecting pixels. A pick edits nothing and pushes no undo
        ///    entry, so "would this input have drawn?" answers no. It is gated anyway because of what
        ///    a pick *leads to*: it replaces the brush colour and reverts the tool, so a resting palm
        ///    would leave the artist holding a different colour and a different tool than the one
        ///    they put down — a state they then paint with. Pencil-only mode is a promise that a hand
        ///    on the glass changes nothing about drawing, and the colour about to be drawn with is
        ///    part of that.
        ///  * `textPress` — **gated,** in `handleTextPress`, for the reason stated there: placing text
        ///    changes what the artist's next action does.
        ///  * `moveBoxCommit` — **gated since TODO (47),** in `handleMoveBoxCommit`, the same shape as
        ///    the eyedropper's: committing a float edits no pixels either, but it ends the piece's
        ///    adjustable state, which a resting hand must not decide. The raster tap-outside
        ///    (`FloatingPieceOverlayView.handleTapOutside`, not one of this view's own recognizers)
        ///    carries the identical gate for the identical reason.
        ///  * Both `textPress` and `moveBoxCommit` post-date this list and had gone unlisted here —
        ///    see each one's own doc comment rather than trusting this summary to stay current the
        ///    next time a recognizer is added.
        ///
        /// The per-layer stroke recognizer is not created here — `StrokeCanvasView` owns it and
        /// `reconcileLayers` mirrors the preference down to it. That was the *only* consumer of
        /// `pencilOnlyDrawing` before this pass, which is how the two holes above went unnoticed:
        /// every recognizer on this view was a stock UIKit type whose `@objc` action never sees a
        /// `UITouch`, so none of them *could* have asked. See `TouchTypePressRecognizer`.
        ///
        /// **`UIGestureRecognizer.name` is set on every recognizer here purely so `ActionRecorder`
        /// can name it in a recording** — the debug recorder discovers recognizers by walking the
        /// view hierarchy for named ones rather than having each register itself, which is what keeps
        /// it free when off (see `WindowEventTap.rescanRecognizers`). `name` is a debugging-only
        /// property; nothing in the app reads it, and setting it changes no behaviour.
        ///
        /// **Every one of them goes on the container**, the root of the canvas plane, which takes a
        /// touch anywhere the host shows (`CanvasPlaneView`) — so a two-finger pan, a fill tap or the
        /// Move box's tap-away that begins on the surround reaches exactly the recognizers it would
        /// have reached on the paper. `canvasTouches` reads its touches in the host, the view
        /// that does not move under them; the rest read `location(in: container)`, which is canvas
        /// points at any zoom.
        func setUpGestures(on view: UIView) {
            let touches = CanvasTouchRecognizer(target: nil, action: nil)
            touches.name = "canvas.touches"
            touches.space = hostView
            touches.onEvent = { [weak self] in self?.canvasTouched($0) }
            touches.mayNavigate = { [weak self] in self?.mayNavigate($0) ?? false }
            touches.navigationTarget = { [weak self] in self?.canvasTouchInputs().navigationTarget ?? .canvas }
            view.addGestureRecognizer(touches)
            canvasTouches = touches
            canvasManager.canvasTouchCountChanged(0)

            // The drags a held finger qualifies declare themselves to the hold, which tells the shape's
            // snap when a finger joined or lifted (`ModifierHold`).
            let hold = canvasManager.modifierHold
            hold.register(self) { [weak self] landing in self?.modifierDragTakesLanding(landing) ?? false }
            hold.onTouchesChanged = { [weak self] in self?.refreshShapeConstraint() }

            // One-finger press-drag driving the fill tool: press applies the fill, dragging adjusts
            // settings live. `minimumPressDuration = 0` makes a plain tap a one-shot fill. Disabled
            // except while the fill tool is selected, so it never competes with stroke capture.
            //
            // A `TouchTypePressRecognizer` for the same reason the catch-all below is one, and the
            // zero press duration is what makes it urgent here: a fill is applied on touch-down, so
            // there is no dwell in which a mistaken contact could be lifted before it did anything.
            let fillPress = TouchTypePressRecognizer(target: self, action: #selector(handleFillPress(_:)))
            fillPress.minimumPressDuration = 0
            fillPress.numberOfTouchesRequired = 1
            fillPress.delegate = self
            fillPress.cancelsTouchesInView = false
            fillPress.isEnabled = false
            fillPress.name = "canvas.fillPress"
            view.addGestureRecognizer(fillPress)
            fillTapRecognizer = fillPress

            // Catch-all for when no layers or the active layer is hidden: fires on any single touch
            // to surface a notice instead of silently swallowing it. Disabled by default — enabled in
            // reconcileLayers only when the canvas can't accept drawing input.
            //
            // A `TouchTypePressRecognizer` rather than a stock `UILongPressGestureRecognizer`: the
            // handler has to know whether the touch was a finger or the pencil, and a plain
            // recognizer's `@objc` action receives only the recognizer — `UIGestureRecognizer`
            // publishes `numberOfTouches` and `location(ofTouch:in:)` and nothing that reaches a
            // `UITouch`. See the subclass for why the delegate route was rejected.
            let catchAll = TouchTypePressRecognizer(target: self, action: #selector(handleCatchAllTap(_:)))
            catchAll.minimumPressDuration = 0
            catchAll.numberOfTouchesRequired = 1
            catchAll.delegate = self
            catchAll.cancelsTouchesInView = false
            catchAll.isEnabled = false
            catchAll.name = "canvas.catchAll"
            view.addGestureRecognizer(catchAll)
            catchAllTapRecognizer = catchAll

            // The eyedropper's tap. Disabled except while the eyedropper is selected, exactly as the
            // fill's press is — `reconcileLayers` flips both from `selectedTool`.
            //
            // **A third `TouchTypePressRecognizer`, not a third mechanism.** This is a canvas-touch
            // tool and so needs the same touch-type gate the fill and the lasso have, and the app now
            // has exactly two spellings of that gate: this subclass, and
            // `SelectionOverlayView`'s `TouchTypePan`/`TouchTypeTapGestureRecognizer` pair (both over
            // `resolvedLastTouchType`). A fourth would be a fourth place for the pencil test to drift.
            // This one is the right of the two here: the recognizer lives on the canvas host rather
            // than the selection overlay, and the shape wanted is the fill's — one touch, zero press
            // duration, a location read off the container.
            let eyedropperPress = TouchTypePressRecognizer(target: self, action: #selector(handleEyedropperPress(_:)))
            eyedropperPress.minimumPressDuration = 0
            eyedropperPress.numberOfTouchesRequired = 1
            eyedropperPress.delegate = self
            eyedropperPress.cancelsTouchesInView = false
            eyedropperPress.isEnabled = false
            eyedropperPress.name = "canvas.eyedropperPress"
            view.addGestureRecognizer(eyedropperPress)
            eyedropperTapRecognizer = eyedropperPress

            // The text tool's placement tap. A fourth `TouchTypePressRecognizer` for the reason the
            // eyedropper's comment above gives for the third: this is a canvas-touch tool and so
            // needs the same touch-type gate, and the app has exactly two spellings of that gate. A
            // fifth would be a fifth place for the pencil test to drift.
            //
            // `minimumPressDuration = 0` like the other two, but for the opposite reason to the
            // fill's: placing a box applies nothing and pushes no undo step, so there is nothing a
            // mistaken contact could do that tapping elsewhere does not undo by itself.
            let textPress = TouchTypePressRecognizer(target: self, action: #selector(handleTextPress(_:)))
            textPress.minimumPressDuration = 0
            textPress.numberOfTouchesRequired = 1
            textPress.delegate = self
            textPress.cancelsTouchesInView = false
            textPress.isEnabled = false
            textPress.name = "canvas.textPress"
            view.addGestureRecognizer(textPress)
            textTapRecognizer = textPress

            // The primed object's press-and-drag (TODO (149)): the press starts it, the drag sizes it
            // and the lift lays it down. A fifth `TouchTypePressRecognizer` for the same reason the
            // text tool's is the fourth, and with `minimumPressDuration = 0` because the press must
            // begin the instant the pen lands — a recognizer that waited would lose the first
            // millimetres of the drag, which is where the shape's size is decided. Nothing is applied
            // until the lift, so there is nothing a mistaken contact could do that cancelling does not
            // undo.
            let placementPress = TouchTypePressRecognizer(target: self, action: #selector(handlePlacementPress(_:)))
            placementPress.minimumPressDuration = 0
            placementPress.numberOfTouchesRequired = 1
            placementPress.delegate = self
            placementPress.cancelsTouchesInView = false
            placementPress.isEnabled = false
            placementPress.name = "canvas.placementPress"
            view.addGestureRecognizer(placementPress)
            placementPressRecognizer = placementPress

            // The tap **away** from the vector Move box, which puts the box down — the vector half of
            // what `FloatingPieceOverlayView`'s own tap-outside already does for a raster piece.
            //
            // **On the container rather than on `ObjectTransformOverlayView`, because that overlay
            // claims only its own grips**, deliberately: everywhere else it is transparent to touch
            // so the canvas keeps panning and pinching while the box is up. A tap recognizer added to
            // it would therefore never fire off the box, which is precisely the tap this is for.
            //
            // **A `TouchTypeTapGestureRecognizer`, not a plain `UITapGestureRecognizer` — TODO (47).**
            // This used to read the other way: settling a float writes nothing and records nothing
            // (every nudge is already its own undo step — LASSO_MOVE.md §5), so by "would this input
            // have drawn?" alone pencil-only mode has no stake here. The owner's report is the
            // eyedropper's exemption read from the other side: a pick edits nothing either and is
            // gated anyway because of what it *leads to* (`handleEyedropperPress`'s doc comment).
            // Committing a float ends its adjustable state the same way — a resting hand mid-Move
            // must not decide that a nudge is final. The raster tap-outside
            // (`FloatingPieceOverlayView.handleTapOutside`) carries the identical fix for the
            // identical reason, via its own mirrored `pencilOnlyDrawing` property.
            let moveBoxCommit = TouchTypeTapGestureRecognizer(target: self, action: #selector(handleMoveBoxCommit(_:)))
            moveBoxCommit.numberOfTouchesRequired = 1
            moveBoxCommit.delegate = self
            moveBoxCommit.cancelsTouchesInView = false
            // **`delaysTouchesEnded = false` is the one place this diverges from the raster tap**, and
            // the reason is where it is mounted. `UIGestureRecognizer` withholds a view's
            // `touchesEnded` until the recognizer settles; the raster tap lives on the floating
            // overlay, so that is one view, but this one lives on the container and is therefore an
            // ancestor of every overlay and every layer host. `ObjectTransformOverlayView` ends its
            // drag out of raw `touchesEnded` — and that is where the float's one undo step per nudge
            // is written — so a delay there would be a delay on the artist's own Move gesture.
            moveBoxCommit.delaysTouchesEnded = false
            moveBoxCommit.isEnabled = false
            moveBoxCommit.name = "canvas.moveBoxCommit"
            view.addGestureRecognizer(moveBoxCommit)
            moveBoxCommitRecognizer = moveBoxCommit
        }

        /// Settles the vector Move box when the artist taps away from it — owner's ruling, 2026-08-22.
        ///
        /// **What it is fixing:** `FloatingPieceOverlayView` covers the whole container and commits a
        /// raster piece the moment you tap outside it, while a vector float's
        /// `ObjectTransformOverlayView` claims only its own grips, so there was no tap-away commit at
        /// all. `CanvasTouchOwnerLogicTests` counted 122 reachable combinations in which the touch was
        /// owned by nobody because of it: mid-Move on a vector layer, or with a lassoed piece
        /// floating, a touch away from the box did nothing *and said nothing* — where a hidden layer
        /// would at least have raised a banner. The owner chose this over leaving it silent and over
        /// raising a notice.
        ///
        /// **One arm, where there were two.** A float settles through `commitVectorFloatIfNeeded()` —
        /// the branch `CanvasManager.toggleMove` already takes when Move is engaged, so tapping away and
        /// tapping the Move button are the same call. It records no step of its own: a float's nudges
        /// are already on the stack one apiece (LASSO_MOVE.md §5). The second arm settled a whole-layer
        /// transform with `isVectorTransforming = false`; TODO item (12) stage 2 deleted it, because
        /// Move with no selection lifts a float now and takes the first branch.
        ///
        /// **Whether the touch was a tap *away* is not asked here.** It is answered at touch-down, in
        /// `gestureRecognizer(_:shouldReceive:)`, and a touch that landed on the box's chrome never
        /// reaches this recognizer at all — see there for the two reports that put the question
        /// where it belongs.
        ///
        /// **Gated on pencil-only drawing since TODO (47)** — owner: *"when you are moving an object
        /// with pen only draw on and then tap somewhere else on the canvas with your hand, it bakes
        /// the move... it should only do that when the pen is tapped."* Read straight off
        /// `recognizer.lastTouchType`, the same `TouchTypeTapGestureRecognizer` spelling
        /// `SelectionOverlayView` uses, rather than a third copy of the flag.
        @objc func handleMoveBoxCommit(_ recognizer: TouchTypeTapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            // Before the pencil-only guard, as every canvas touch is: a tap away that this handler
            // declines still closes an open top-bar dropdown. A touch on the box itself never
            // arrives here — `moveBoxTouchDown` is its site.
            canvasManager.canvasInteractionBegan()
            guard !canvasManager.pencilOnlyDrawing || recognizer.lastTouchType == .pencil else { return }
            // The Done button's call: with Puppet's pins out it is the bend's commit (Q1).
            canvasManager.commitAnyFloatingPiece()
        }

        /// **A touch landed on a Move box** — the vector float's (`ObjectTransformOverlayView`) or
        /// the raster piece's (`FloatingPieceOverlayView`), a grip, the knob or the body alike.
        ///
        /// A touch on the box is a touch on the canvas, the take's surface and the live edit's start, in
        /// that order — `CanvasManager.moveBoxTouched`. The overlay calls this before its drag's latch
        /// and bracket (`ObjectTransformOverlayView.touchesBegan`), which keeps the take's the outer one.
        ///
        /// **This used to happen by accident, at the wrong end.** The box's chrome reached
        /// `moveBoxCommitRecognizer` as a tap, and `handleMoveBoxCommit` ran `canvasInteractionBegan`
        /// unconditionally at `.ended` before deciding not to commit — so a grip drag closed an open
        /// top-bar dropdown at *release*, which nothing had asked for and nothing tested.
        /// `gestureRecognizer(_:shouldReceive:)` now refuses the box's chrome to that tap at
        /// touch-down, which is what stopped a knob drag baking the float, and with the refusal went
        /// the only call that closed the dropdown; a review of that change found the gap.
        /// `MoveBoxCommitUITests.testDraggingAGripClosesAnOpenTopBarDropdown` pins it, at touch-down
        /// like every other canvas touch.
        func moveBoxTouchDown() {
            canvasManager.moveBoxTouched()
        }

        /// The finger on the Move box lifted — both overlays' `onBoxTouchUp`; `CanvasManager.moveBoxLifted`
        /// lands the drag and ends the live edit.
        func moveBoxTouchUp() {
            canvasManager.moveBoxLifted()
        }

        /// **Whether the Move tap-away or text-placement recognizer is offered this touch — decided
        /// where it lands, against the chrome and owner as they stand at that instant.**
        ///
        /// The owner, 2026-09-07: *"I click a node on the box to resize. When I let go of the node
        /// after I am done, the move unexpectedly bakes."* And again on 2026-09-15, twice recorded:
        /// a pencil goes down on `ObjectTransformOverlayView`, travels 27 pt, lifts —
        /// `canvas.moveBoxCommit` fires and the float is gone. The tap-away is a
        /// `UITapGestureRecognizer`, which does not fail on movement, so a grip drag arrives at it as
        /// a tap; and its handler used to ask *"was this touch on the box?"* at `.ended`, first of
        /// the release point and then — after the first report — of the touch-down point. Both are
        /// the wrong instant: by `.ended` the drag has **moved the chrome**, so the touch-down point
        /// is measured against a box that is no longer where the finger found it. A rotation knob
        /// dragged 27 pt along its arc is 27 pt from where it was grabbed, past the grip's 22 pt
        /// reach and 36 pt clear of the box's body, and `canvasChrome(at:)` answers `.none` — which
        /// this app spells "the artist tapped away".
        ///
        /// So the Move question is asked at touch-down through the shared `CanvasTouchOwner`, not at
        /// release against a box that has moved. The text recognizer uses the same owner gate: a tap
        /// inside a live text box belongs to its `UITextView`, which may still be processing
        /// selection after the canvas touch count reaches zero. Refusing it here keeps the live text
        /// interaction on its existing owner and leaves plain-canvas text placement available.
        ///
        /// The rest of the container recognizers keep their existing admission behavior. These two
        /// use the owner's position-dependent answer at touch-down; the text route must not start a
        /// canvas placement recognizer on the live editor's selection touch.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer === moveBoxCommitRecognizer || gestureRecognizer === textTapRecognizer,
                  let container = containerView else {
                return true
            }
            let canvasPoint = touch.location(in: container)
            let inputs = canvasTouchInputs(chrome: canvasChrome(at: canvasPoint))
            let owner = CanvasTouchOwner.owner(in: inputs)
            if gestureRecognizer === textTapRecognizer { return owner == .textPress }
            return owner == .moveBoxCommit
        }

        /// The text tool's tap on the canvas: with no box open, put one where the artist tapped and
        /// raise the keyboard; with one open, put it down and place nothing
        /// (`CanvasManager.textToolTapped(at:)`).
        ///
        /// A tap on the live box belongs to `TextOverlayView` and is refused by this recognizer's
        /// `shouldReceive` owner gate. Keep the action-time guard as well: the owner may change
        /// between touch-down and this callback, and a caret/selection tap must never put the text
        /// down.
        ///
        /// **Gated on pencil-only drawing** like the fill and the eyedropper, and for the same
        /// reason stated there: placing text changes what the artist's next action does, and a
        /// resting palm must not do that.
        @objc func handleTextPress(_ recognizer: TouchTypePressRecognizer) {
            guard recognizer.state == .began, let container = containerView else { return }
            // **Above the pencil-only guard, as every canvas touch is**, and through
            // `canvasInteractionBegan()` rather than the raw subject: a finger this handler is about
            // to refuse still has to close whatever popover or dropdown is sitting over the canvas.
            // This was the app's one bare `interactionBegan.send()` until 2026-08-26 — see that
            // function's own comment for how a clean merge produced it.
            canvasManager.canvasInteractionBegan(mayBeATransform: recognizer.lastTouchType != .pencil)
            guard !canvasManager.pencilOnlyDrawing || recognizer.lastTouchType == .pencil else { return }
            // container's bounds equal canvasSize, so `location(in:)` there is canvas-pixel space —
            // the same mapping `handleFillPress` uses.
            let canvasPoint = recognizer.location(in: container)
            // **The one handler in the app that defended itself, now asking the one function.** Both
            // text overlays are consulted, not just the editor: a grip sits *outside* the box, so
            // without the second test grabbing a corner handle would fall through to here and commit
            // the very session the artist was resizing — then open an empty box under their finger.
            // `canvasChrome(at:)` asks both (and the other three), and `contenders` is what encodes
            // the exemption, so the guard and the model cannot drift apart.
            //
            // **`owner` rather than `contenders` since 2026-08-22**, which is the whole of rule (i)
            // at this site: a guide grip or a shape handle under the finger used *not* to suppress
            // this tap — every container recognizer here sets `cancelsTouchesInView = false`, so
            // both acted — and the owner ruled that whatever chrome the artist grabbed wins. The
            // four sibling handlers now open with the same line. The `chrome` exemption for the two
            // text overlays stays inside `contenders`, because there this tap is not merely
            // outranked, it is wrong.
            //
            // **One clause did not survive the conversion, deliberately: `canvasManager.
            // textGestureActive`.** The guard used to read `if textGestureActive, hitTest != nil`,
            // and `claimsTouch` already carries the overlay's own `isActive` — which
            // `updateTextOverlay` mirrors from `textGestureActive` — so the model asks the *pushed*
            // copy where the old line also asked the live one. They differ for exactly one frame:
            // between a text session ending and the next `updateTextOverlay` pass hiding the editor,
            // a tap where the box still is used to place a **new** box on top of the one just
            // committed, and now places nothing. That is the better answer of the two (a tap that
            // lands on chrome the artist can still see should not act as if the chrome were gone),
            // it is one frame wide, and a second tap places the box — but it is a behaviour change
            // rather than a restatement, which is why it is written down here instead of being left
            // to be discovered.
            let touch = canvasTouchInputs(chrome: canvasChrome(at: canvasPoint))
            guard CanvasTouchOwner.owner(in: touch) == .textPress else { return }
            canvasManager.textToolTapped(at: canvasPoint)
            guard canvasManager.textGestureActive else { return }
            updateTextOverlay()
            // After `updateTextOverlay`, which is what un-hides the editor: `becomeFirstResponder`
            // on a hidden view is refused, and the refusal is silent — the box would appear with no
            // keyboard and no caret, and the artist would have to tap it a second time.
            textOverlay?.focusEditor()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            let alwaysConcurrent: [UIGestureRecognizer?] = [fillTapRecognizer, catchAllTapRecognizer, eyedropperTapRecognizer, textTapRecognizer, placementPressRecognizer, moveBoxCommitRecognizer]
            return alwaysConcurrent.contains { $0 === gestureRecognizer || $0 === otherGestureRecognizer }
        }

        // MARK: - Navigation

        private func canvasTouched(_ event: CanvasTouchCore.Event) {
            if !event.isContinuous {
                ActionRecorder.ifRecording { $0.model("canvas.touches", String(describing: event)) }
            }
            switch event {
            case .countChanged(let total):
                canvasManager.canvasTouchCountChanged(total)
            case .strokeRevoked(_, let reason):
                for host in layerHosts.values { host.strokeView.strokeRecognizer.giveUp(reason) }
            case .navigationBegan(let centroid) where canvasTouches?.core.navigationTarget == .scene3DView:
                scene3DNavigationBase = (centroid, 1)
                canvasManager.beginScene3DNavigation()
            case .navigationRebased(let centroid) where canvasTouches?.core.navigationTarget == .scene3DView:
                // A finger joined or left: measured afresh from here, at the pinch's scale so far.
                let scale = scene3DNavigationBase?.scale ?? 1
                scene3DNavigationBase = (centroid, scale)
                canvasManager.rebaseScene3DNavigation(scale: scale)
            case .navigationMoved(let centroid, let scale, _) where canvasTouches?.core.navigationTarget == .scene3DView:
                guard let base = scene3DNavigationBase else { return }
                // Host points to canvas points: the canvas itself does not move while a figure is selected.
                let k = 1 / max(canvasContentScale, 0.0001)
                // The pair moved the free view: answered, as a canvas pan is (`canvasTouchReading`'s `writes`).
                if canvasManager.navigateScene3D(pan: CGVector(dx: (centroid.x - base.centroid.x) * k,
                                                               dy: (centroid.y - base.centroid.y) * k), scale: scale) {
                    navigationWrites += 1
                }
                scene3DNavigationBase = (base.centroid, scale)
            case .navigationEnded where canvasTouches?.core.navigationTarget == .scene3DView:
                scene3DNavigationBase = nil
                canvasManager.endScene3DNavigation()
            case .navigationBegan(let centroid):
                canvasManager.cancelInteractiveFillDrag()
                // The artist took the view: a text session's follow leaves it where they put it.
                textFollow.artistNavigated()
                // Holds the content where the fingers are. **Always, a pending shape included**: moving
                // the view is not editing the canvas, so a pending smart shape survives it — only an edit
                // that changes content goes through `beginCanvasEdit` and bakes it.
                guard let container = containerView else { return }
                navigation.begin(fingersAt: centroid, contentOrigin: container.center)
            case .navigationRebased(let centroid):
                guard let container = containerView else { return }
                navigation.rebase(fingersAt: centroid, contentOrigin: container.center)
            case .navigationMoved(let centroid, let scale, let turn):
                navigation.move(fingersAt: centroid, scale: scale, turn: turn, at: CACurrentMediaTime())
                applyTransform()
            case .navigationEnded:
                commitNavigation()
                applyTransform()
            case .tapped(let fingers):
                // `undo()` itself resolves any in-flight fill first, so this does exactly one thing.
                if fingers == 2 { canvasManager.undo() } else { canvasManager.redo() }
            }
        }

        var isTwoFingers: Bool { canvasTouches?.core.hadPair ?? false }

        /// The tap away from the Move box is one finger's.
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            !(gestureRecognizer === moveBoxCommitRecognizer && isTwoFingers)
        }

        /// **The view does not follow fingers while a drag has hold of one of them.** An assisted drag is
        /// the pen on a handle with a hand resting beside it (TODO (146), (151)): without this a palm that
        /// drifts would move the canvas out from under the pen. Any other is a recognizer of an overlay's
        /// own that has begun — the lasso's, a floating piece's, the live text's. The presses on the
        /// container are not drags and share their touch with everything.
        ///
        /// **Unless the pair came down together with a Move-box drag's own finger** (LASSO_MOVE.md §5.34):
        /// that drag gives way first, and the pair is the canvas's.
        private func mayNavigate(_ touches: Set<UITouch>) -> Bool {
            guard let container = containerView else { return false }
            moveDragsGiveWayToCanvasGestures()
            let held = assistedDragIsLive || touches.contains { touch in
                (touch.gestureRecognizers ?? []).contains { recognizer in
                    guard recognizer.state == .began || recognizer.state == .changed,
                          let view = recognizer.view, view !== container else { return false }
                    return view.isDescendant(of: container)
                }
            }
            if held { navigationRefusals += 1 }
            return !held
        }

        /// Folds the gesture into the committed baseline as the last finger lifts.
        private func commitNavigation() {
            navigation.end()
            // The document's record of where the artist left the canvas — TODO (77). Written here,
            // on commit, rather than per frame of the gesture, because a save reads it and a
            // gesture's intermediate positions are nothing a reopened document should land on.
            canvasManager.viewTransform = navigation.record
            // The shape snap isn't released here: it follows the touches themselves, letting the pen lift
            // out of a snapped shape while the snapping finger is still down.
        }

        // MARK: - Two-finger snap constraint

        /// The one expression both the engage and the release predicates read, so they cannot drift
        /// apart — `releaseShapeConstraintAfterCurrentEvent` needs the exact negation of the engage
        /// test and used to restate it by hand.
        ///
        /// The window's count (`ModifierHold`) counts *all* of them, including a hand that was already
        /// resting when the shape formed. That hand is not the gesture; the gesture is "add a finger".
        /// Subtracting the count captured at `beginInteractiveShape` turns an absolute count into "how
        /// many joined since", which is what the owner actually describes.
        ///
        /// The baseline is `JoinedTouches`', the same rule a handle drag measures a joined touch by: it
        /// ratchets **down** and never up, or a palm that lifts mid-gesture would leave the real finger
        /// uncounted — a snap that silently stops working for the rest of the shape.
        private func currentAccompanyingFingers() -> Int {
            shapeFingers.joined(with: canvasManager.modifierHold.fingers)
        }

        /// A finger joining a shape the **pen is still drawing** means the snap constraint: rectangle
        /// to square, oval to circle, line to nearest 15°.
        ///
        /// The owner states the gesture as "keep the pen held down and put a finger on the canvas": a
        /// finger that lands while the shape follows the pen is a hold (`ModifierHold`), counted off
        /// the window's one counter, and it does nothing else. An undifferentiated `count >= 2` could
        /// not express that — it was satisfied by the two fingers of an ordinary canvas pan, which is
        /// why the owner saw the snap only *after* lifting the pen and pinching.
        ///
        /// Restricted to `isShapeFollowingFinger` (pen still down): without it a two-finger pan over a
        /// pending shape would snap it.
        private func refreshShapeConstraint() {
            let hold = canvasManager.modifierHold
            let fingers = currentAccompanyingFingers()
            // Not debug cruft; it is one of the flight recorder's low-rate lines.
            ActionRecorder.ifRecording {
                $0.model("shape.touches",
                         "counter:\(hold.counter?.activeCount ?? 0)/\(hold.fingers) base:\(shapeFingers.baseline) "
                         + "joined:\(fingers) following:\(canvasManager.isShapeFollowingFinger)")
            }
            guard canvasManager.isShapeFollowingFinger, fingers >= 1 else {
                shapeConstraintTimer?.invalidate()
                shapeConstraintTimer = nil
                releaseShapeConstraintAfterCurrentEvent()
                return
            }
            guard shapeConstraintTimer == nil, !isShapeConstraintEngaged else { return }
            shapeConstraintTimer = Timer.scheduledTimer(withTimeInterval: Self.shapeConstraintDelay,
                                                        repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.shapeConstraintTimer = nil
                    guard self.canvasManager.shapeGestureActive else { return }
                    self.setShapeConstraint(true)
                }
            }
        }

        /// Releases the snap one run-loop turn later rather than inline: the same touch event that
        /// ends the snapping gesture can also be the pen lifting, and `endInteractiveShape` is what
        /// makes a snap permanent. UIKit fires both recognizers in no defined order, so deferring
        /// lets the lift land first regardless of ordering; the signal is re-read so a finger that
        /// came straight back down doesn't lose its snap.
        ///
        /// The re-read predicate has to be the exact negation of `refreshShapeConstraint`'s engage
        /// predicate. When the two disagree the snap either sticks after the gesture is over or drops
        /// a frame early.
        private func releaseShapeConstraintAfterCurrentEvent() {
            guard isShapeConstraintEngaged else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let fingers = self.currentAccompanyingFingers()
                let stillSnapping = self.canvasManager.isShapeFollowingFinger && fingers >= 1
                guard !stillSnapping else { return }
                self.setShapeConstraint(false)
            }
        }

        private func setShapeConstraint(_ on: Bool) {
            guard isShapeConstraintEngaged != on else { return }
            isShapeConstraintEngaged = on
            guard canvasManager.shapeGestureActive else { return }
            canvasManager.updateInteractiveShape(isConstrained: on)
        }

        /// The touch the canvas cannot act on: no layers, the active layer hidden, or the active layer
        /// holding no pixels. Two separate jobs, and they are deliberately gated differently.
        ///
        /// **Dismissing the open menu is unconditional.** Touching the canvas with a single touch
        /// closes whatever top-bar dropdown is open — that is what
        /// `StrokeGestureRecognizer.onSingleTouchBegan` does on every layer that *can* be drawn on,
        /// fired before its own pencil-only gate for exactly this reason. On this path it did not
        /// happen at all: the notice states are precisely the states
        /// in which `reconcileLayers` turns the active host's interaction off, so that host's
        /// recognizer never sees the touch and neither signal ever runs, and nothing here sent the
        /// signal either. The result was that with the layer panel open, tapping the canvas to close
        /// it did nothing except produce a modal alert — the owner's report. The `send()` below is
        /// new behaviour, not a gate on existing behaviour.
        ///
        /// **Raising the notice is gated on the touch being one that could have drawn.** With
        /// pencil-only drawing on, a finger is not an input the canvas would have accepted anywhere,
        /// so telling the artist why their finger did not draw is answering a question they did not
        /// ask; `StrokeGestureRecognizer` fails such a touch silently on every ordinary layer and this
        /// path now matches it. The pencil is a drawing touch in both modes, so a pen tap on a value
        /// layer does both things: closes the menu *and* explains itself.
        @objc func handleCatchAllTap(_ recognizer: TouchTypePressRecognizer) {
            guard recognizer.state == .began else { return }
            // Before every other guard, including the tool check: any touch, any tool, any touch type.
            //
            // **`mayContinueTake` is the Move box's, and this is the second site to need it** —
            // KEYFRAMES.md §5, and a defect found by driving the feature rather than by reading it.
            // This recognizer fires on *every* touch on a layer with no drawing surface, which a
            // transformation layer is by definition (`catchAllIsEnabled`), so the very touch that
            // starts a Move-box take reached here a moment later and `stopPlayback` ended it — the
            // artist drags the box and is told "Nothing was recorded". `CanvasManager
            // .recordingOwnsMoveBox` is the narrow answer and carries the whole argument; the
            // menu-dismissing half below is untouched, because closing a dropdown mid-take is right.
            canvasManager.canvasInteractionBegan(
                mayContinueTake: canvasManager.recordingOwnsMoveBox,
                mayBeATransform: recognizer.lastTouchType != .pencil)
            // `Tool.paintsOnCanvas`, not a second spelling of the same three cases: this path exists
            // to explain why a touch that *would have drawn* did not, so it is asking `shouldInteract`'s
            // tool clause over again and must give the same answer. The fill and the eyedropper have
            // their own recognizers on this same view and are not owed an explanation — the
            // eyedropper in particular still picks with no layers at all, off the paper.
            guard canvasManager.selectedTool.paintsOnCanvas else { return }
            // **And a touch somebody else took is not owed one either** (rule (i), owner 2026-08-22).
            // `needsCatch` reads only the active layer's own state and never asks whether a floating
            // piece, the Select panel or a grabbed grip has taken the touch, so dragging a Move piece
            // over a hidden active layer raised "this layer is hidden" on every touch of the drag and
            // lassoing with no layers raised "no layers" on every drag. The notice is the last thing
            // in the precedence for exactly this reason: it explains a touch nobody acted on.
            if let container = containerView {
                let touch = canvasTouchInputs(chrome: canvasChrome(at: recognizer.location(in: container)))
                guard CanvasTouchOwner.owner(in: touch) == .catchAllNotice else { return }
            }
            // The same test `StrokeGestureRecognizer.touchesBegan` applies, read straight off the
            // source flag that `reconcileLayers` mirrors down to `StrokeCanvasView.pencilOnlyDrawing`
            // — not off a third copy of the preference, so the two paths cannot drift apart.
            guard !canvasManager.pencilOnlyDrawing || recognizer.lastTouchType == .pencil else { return }
            if canvasManager.layers.isEmpty {
                canvasManager.raise(.noLayers)
            } else if canvasManager.layers.indices.contains(canvasManager.currentLayerIndex),
                      !canvasManager.isLayerEffectivelyVisible(canvasManager.currentLayerIndex) {
                canvasManager.raise(.hiddenLayer)
            } else if canvasManager.layers.indices.contains(canvasManager.currentLayerIndex),
                      canvasManager.layers[canvasManager.currentLayerIndex].hasNoDrawingSurface {
                canvasManager.raise(canvasManager.layers[canvasManager.currentLayerIndex].kind == .scene3D
                                    ? .scene3DNotDrawable : .noDrawingSurface)
            }
        }

        /// The fill tool's press-drag, and pencil-only drawing's second hole (owner-reported): with
        /// the preference on, a finger tap flooded the artwork.
        ///
        /// **A fill is a drawing edit, so it answers to the drawing preference.** It replaces pixels
        /// and pushes an undo entry, which is what `StrokeGestureRecognizer.requiresPencilOnly` exists
        /// to keep a hand from doing; that the edit arrives through a press rather than a stroke is an
        /// implementation detail of the tool, not a difference the artist agreed to. And
        /// `minimumPressDuration = 0` makes it the worse of the two holes: the flood is applied on
        /// touch-down, so unlike a stroke there is no travel in which a mistaken contact does
        /// something small before it is noticed.
        ///
        /// **The gate is here and not in the recognizer**, which is the same split
        /// `handleCatchAllTap` makes and for the same reason — see `TouchTypePressRecognizer`. It sits
        /// *after* `canvasInteractionBegan()` deliberately: a rejected finger still closes whatever
        /// dropdown or popover is open, because closing a menu by tapping away from it is not drawing and
        /// every other canvas touch already does it. Beyond that the touch does nothing at all — no
        /// notice, no fill — matching what a finger does on an ordinary layer with the preference on.
        ///
        /// **Rejecting at `.began` has to bind the whole sequence, not just this callback.** UIKit
        /// goes on delivering `.changed` and `.ended` for a press this handler declined, and `.ended`
        /// used to call `endInteractiveFill()` unconditionally — which would have *committed the
        /// previous* adjustable fill, so a stray palm would have baked an edit the artist was still
        /// tuning. `fillDragStartHost` is the token that says "this sequence was accepted": it was
        /// already the guard on `.changed`, it is set only on an accepted `.began`, and the terminal
        /// cases now read it too. That is a no-op for every accepted press — a zero-duration long
        /// press always begins before it ends — and it is what makes the rejection total.
        @objc func handleFillPress(_ recognizer: TouchTypePressRecognizer) {
            guard let container = containerView, let host = hostView else { return }
            switch recognizer.state {
            case .began:
                // Continuing to fill dismisses whatever top-bar dropdown is open.
                canvasManager.canvasInteractionBegan(mayBeATransform: recognizer.lastTouchType != .pencil)
                // The same test `StrokeGestureRecognizer.touchesBegan` applies, read straight off the
                // source flag rather than off a third copy of the preference, so the fill path and the
                // stroke path cannot drift apart.
                guard !canvasManager.pencilOnlyDrawing || recognizer.lastTouchType == .pencil else { return }
                // **Rule (i): whatever chrome the artist grabbed wins.** This recognizer is on the
                // container with `cancelsTouchesInView = false`, so an overlay claiming the point
                // takes nothing away from it — dragging a guide grip, a smart shape's handle or a
                // vector Move box with Fill selected used to move the chrome *and* dump a flood fill
                // underneath it. Declining here binds the whole sequence for the reason the doc
                // comment gives: `fillDragStartHost` stays nil, so `.changed` and `.ended` are no-ops
                // and no adjustable fill is committed by a press this handler refused.
                // container's bounds equal canvasSize, so location(in:) there is canvas-pixel space.
                let canvasPoint = recognizer.location(in: container)
                guard CanvasTouchOwner.owner(in: canvasTouchInputs(chrome: canvasChrome(at: canvasPoint))) == .fillPress else { return }
                // The drag delta is measured in fixed screen (host) space so feel is zoom-independent.
                fillDragStartHost = recognizer.location(in: host)
                fillDragStartGap = canvasManager.fillSettings.gapClosing
                // Pressing back inside the current adjustable fill resumes drag-adjusting it. A
                // press elsewhere bakes it first via `beginInteractiveFill`'s `beginCanvasEdit`.
                if canvasManager.isFillInAdjustableState, canvasManager.isPointInPendingFill(at: canvasPoint) {
                    canvasManager.resumeInteractiveFillDrag()
                } else {
                    canvasManager.beginInteractiveFill(at: canvasPoint)
                }
            case .changed:
                guard let start = fillDragStartHost else { return }
                let dx = recognizer.location(in: host).x - start.x
                canvasManager.updateInteractiveFill(
                    gapClosing: CanvasManager.fillDragGapClosing(from: fillDragStartGap, travelled: dx))
            case .ended:
                // See the doc comment: `fillDragStartHost` is "this sequence was accepted", and a
                // declined press must not reach `endInteractiveFill` — which would commit whatever
                // fill was already adjustable.
                guard fillDragStartHost != nil else { return }
                canvasManager.endInteractiveFill()
                fillDragStartHost = nil
            case .cancelled, .failed:
                guard fillDragStartHost != nil else { return }
                canvasManager.cancelInteractiveFillDrag()
                fillDragStartHost = nil
            default:
                break
            }
        }

        /// **The primed object's press, drag and lift** (TODO (149)). The press anchors it, every pen
        /// position re-derives the plan the model holds, and the lift lays it down as one undo step.
        ///
        /// **The preview is pushed from here, not published.** The pen samples at the hardware's rate and
        /// a SwiftUI pass per sample (`updateUIView` is not cheap) would buy nothing the overlay does not
        /// already know — `placementPlan` is the model's own answer, which is also what the lift lays
        /// down, so what the artist watches grow is what lands.
        ///
        /// **Gated exactly as the fill's, the eyedropper's and the text tool's presses are**: the pencil-
        /// only test, then rule (i) — whatever chrome the artist grabbed wins — through the one
        /// `owner(in:)`. A press declined at `.began` leaves no drag, so `.changed` and `.ended` find
        /// nothing to continue or lay down.
        @objc func handlePlacementPress(_ recognizer: TouchTypePressRecognizer) {
            guard let container = containerView else { return }
            switch recognizer.state {
            case .began:
                canvasManager.canvasInteractionBegan(mayBeATransform: recognizer.lastTouchType != .pencil)
                guard !canvasManager.pencilOnlyDrawing || recognizer.lastTouchType == .pencil else { return }
                let canvasPoint = recognizer.location(in: container)
                guard CanvasTouchOwner.owner(in: canvasTouchInputs(chrome: canvasChrome(at: canvasPoint))) == .placementPress,
                      canvasManager.beginPlacement(at: canvasPoint) else { return }
                showPlacementPreview()
            case .changed:
                guard canvasManager.placementDrag != nil else { return }
                canvasManager.updatePlacement(to: recognizer.location(in: container))
                showPlacementPreview()
            case .ended:
                guard canvasManager.placementDrag != nil else { return }
                canvasManager.updatePlacement(to: recognizer.location(in: container))
                placementPreview?.hide()
                canvasManager.endPlacement(canvasScale: canvasContentScale)
            case .cancelled, .failed:
                guard canvasManager.placementDrag != nil else { return }
                canvasManager.cancelPlacement()
                placementPreview?.hide()
            default:
                break
            }
        }

        /// Draws what the pen has dragged out so far, in the brush colour a shape will land in.
        private func showPlacementPreview() {
            guard let plan = canvasManager.placementPlan, let container = containerView,
                  let preview = placementPreview else { return }
            container.bringSubviewToFront(preview)
            preview.show(plan, color: canvasManager.brushColor.resolvedUIColor(opacity: canvasManager.toolProfiles.brush.opacity))
        }

        /// The eyedropper's tap: take the colour under it as the brush colour, then go back to the
        /// tool that was selected before (`Tool.eyedropper`).
        ///
        /// **Gated on pencil-only drawing**, like `handleFillPress` and for the reason spelled out in
        /// `setUpGestures` — a pick edits nothing, but it changes the colour and the tool the artist's
        /// *next* stroke will use, and a resting palm must not do that.
        ///
        /// **The composite runs off the main thread.** `CanvasManager.pickColor` does all three steps
        /// in a row and is deliberately not what this calls: the middle step is a full-stack
        /// composite, which §11 measured at 84 ms against a 276 ms source snapshot on six layers at
        /// 2048², and doing that inline would freeze the canvas for the length of a tap on a large
        /// document. The split is the one `CanvasManager+Eyedropper.swift` is written around —
        /// `eyedropperProbe` on the main actor captures the document as a value, `sampledColor` is
        /// pure and states it is safe from any thread (the same contract `Compositor.composite`
        /// makes), and `applyEyedropperResult` comes back to the main actor to write the colour.
        ///
        /// **The pick lands on touch-down; the *revert* waits for touch-up, and the gap between them
        /// is deliberate.** `minimumPressDuration = 0` means `.began` is touch-down, which is where
        /// the colour should be read from — it is the pixel the artist aimed at. But the revert puts
        /// a *painting* tool back, and `reconcileLayers` makes the active layer's host interactive
        /// again on the next SwiftUI pass the moment it sees one (`Tool.paintsOnCanvas`). Doing that
        /// under a touch that is still on the glass re-opens the owner's bug from the other side: the
        /// picking touch itself is safe, since UIKit bound it to the container at hit-test time and
        /// never re-routes a live touch, but any *new* contact is hit-tested when it arrives — a
        /// palm, a steadying finger, the artist starting their next stroke a frame early — and that
        /// one would land in a stroke view that had no business being live yet. Holding the revert
        /// until the recognizer says the touch is gone means the tool the artist put their pen down
        /// with is the tool it is lifted from, and the next touch is the first that can paint. That
        /// is the behaviour the owner specified, in their words on 2026-08-17: *"the brush stroke
        /// only is initiated the next time the pencil taps."*
        ///
        /// The two facts are joined in `finishEyedropperIfSettled` rather than sequenced, because
        /// neither reliably comes second: on a flick the touch is gone long before an 84 ms composite
        /// returns, and on a deliberate press the composite returns first. Whichever arrives last
        /// performs the revert.
        ///
        /// `guard` order below is load-bearing: `eyedropperTouchIsDown` is set for *every* `.began`,
        /// before the pencil-only gate and before the in-flight gate, so a touch that is declined or
        /// swallowed still holds the revert off while it is down. The state is cleared unconditionally
        /// on `.ended`/`.cancelled`, so no path can strand the artist in the eyedropper.
        @objc func handleEyedropperPress(_ recognizer: TouchTypePressRecognizer) {
            switch recognizer.state {
            case .began:
                break
            case .ended, .cancelled, .failed:
                eyedropperTouchIsDown = false
                finishEyedropperIfSettled()
                return
            default:
                return
            }
            eyedropperTouchIsDown = true
            guard let container = containerView else { return }
            // Before the gate, as every canvas touch is: a declined finger still closes an open
            // top-bar dropdown, because closing a menu by tapping away from it is not drawing.
            canvasManager.canvasInteractionBegan(mayBeATransform: recognizer.lastTouchType != .pencil)
            guard !canvasManager.pencilOnlyDrawing || recognizer.lastTouchType == .pencil else { return }
            // **Rule (i)**, the same line the other four container recognizers now open with: with
            // the pick armed, dragging a guide grip or a shape handle used to move the chrome *and*
            // replace the brush colour and revert the tool — so the artist finished the drag holding
            // a different colour and a different tool than the one they started it with. Declining
            // here leaves `eyedropperRevertPending` false, so the `.ended` arm above has nothing to
            // settle and the tool is not disturbed.
            //
            // container's bounds are set to canvasSize (`applyTransform`) and it carries the
            // zoom/rotation as its own `transform`, so this single call *is* the view→canvas mapping
            // at any zoom and any rotation — UIKit inverts the transform. Same line `handleFillPress`
            // uses. See `Eyedropper`'s note on why the feature contains no transform arithmetic.
            let canvasPoint = recognizer.location(in: container)
            guard CanvasTouchOwner.owner(in: canvasTouchInputs(chrome: canvasChrome(at: canvasPoint))) == .eyedropper else { return }

            // **In the live pair's group, not on a lane of its own** (`eyedropperPicks`, `compositeGroup`):
            // a pick is one more composite of the whole stack. Beside the pair's rebuild it would hold
            // two canvas-sized results at once on a canvas where `CompositorBudget` is already cutting
            // one composite into strips to fit. The cost of taking turns is that a pick can wait a
            // rebuild out, which is tens of milliseconds on a deliberate tap. The probe is minted when
            // the group frees, so a press made during a pick samples the picture as it is then.
            eyedropperPicks.request { [weak self] in
                guard let self else { return nil }
                guard let probe = self.canvasManager.eyedropperProbe(atCanvasPoint: canvasPoint) else {
                    self.canvasManager.applyEyedropperResult(nil, revertTool: false)
                    self.eyedropperRevertPending = true
                    self.finishEyedropperIfSettled()
                    return nil
                }
                return {
                    let picked = CanvasManager.sampledColor(from: probe, atCanvasPoint: canvasPoint)
                    return { [weak self] in
                        guard let self else { return }
                        self.canvasManager.applyEyedropperResult(picked, revertTool: false)
                        self.eyedropperRevertPending = true
                        self.finishEyedropperIfSettled()
                    }
                }
            }
        }

        /// Leaves the eyedropper once a pick has resolved *and* the touch that made it is off the
        /// glass — the join `handleEyedropperPress` describes. Idempotent and cheap, so both sides
        /// call it unconditionally rather than deciding which of them is last.
        private func finishEyedropperIfSettled() {
            guard eyedropperRevertPending, !eyedropperTouchIsDown, !eyedropperPicks.isBusy else { return }
            eyedropperRevertPending = false
            canvasManager.leaveEyedropper()
        }

    }
}

/// A press recognizer that remembers what kind of touch started it.
///
/// It exists for one reason: `UIGestureRecognizer` gives an `@objc` action the recognizer and nothing
/// else, and its public surface (`numberOfTouches`, `location(ofTouch:in:)`, `state`) never reaches a
/// `UITouch`. So a plain `UILongPressGestureRecognizer` cannot tell a finger from the pencil, and
/// both of the canvas's press handlers have to: `handleCatchAllTap`, or pencil-only drawing goes on
/// announcing "this layer has no drawing surface" at every finger tap — including the taps whose only
/// purpose was to close the layer panel — and `handleFillPress`, or the fill tool floods the artwork
/// from a palm the artist did not know was touching down.
///
/// **Both press recognizers are this type, and the policy is deliberately not in here.** The first
/// version of this class was `CatchAllTapRecognizer`, named after its one caller, and the shape of the
/// generalisation is worth stating because the obvious one is wrong: this could take a
/// `shouldAccept: (UITouch) -> Bool` and fail the sequence itself, which would make the fill case a
/// one-liner — and would break the catch-all, whose whole contract is that a rejected finger tap
/// *still* recognizes far enough to dismiss the open menu (see `handleCatchAllTap`). The two consumers
/// want the same fact and opposite answers to "and then what", so the fact is what is shared. Recording
/// the touch type is a mechanism; refusing the touch is a policy, and it lives with the handler that
/// has the rest of the context — the selected tool, the layer state, the menu.
///
/// **`UIGestureRecognizerDelegate.gestureRecognizer(_:shouldReceive:)` was the alternative**, and it
/// does receive the `UITouch`. It was rejected because the `Coordinator` is the shared delegate of
/// every press and tap on the container, so the stash would be written by every
/// recognizer's touches and read by two — the readers would have to filter by identity, and would
/// still be leaning on an ordering between a delegate callback and an action dispatch that UIKit
/// does not document. A subclass owns its own field and cannot be written by anything else, and the
/// codebase already reaches for exactly this shape twice (`StrokeGestureRecognizer` for the same
/// pencil test, `TouchCountRecognizer` for a live touch count).
final class TouchTypePressRecognizer: UILongPressGestureRecognizer {
    /// The touch type of the most recent touch to land on this recognizer.
    ///
    /// Written before `super.touchesBegan`, which is what can drive the recognizer to `.began` and
    /// dispatch the action, so the handler always reads this sequence's own value and never the
    /// previous one. Not cleared in `reset()` for the same reason from the other side: `reset()` runs
    /// at the end of a sequence, after the action, and clearing there would only create a window in
    /// which the value could read as unset. It is overwritten on every touch-down instead.
    ///
    /// `.direct` is the initial value — the conservative one. Read before any touch has arrived, which
    /// cannot actually happen, it would suppress a notice rather than raise a spurious one, and a
    /// spurious notice is the bug this type was added to fix.
    private(set) var lastTouchType: UITouch.TouchType = .direct

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // A pencil among the touches wins. `numberOfTouchesRequired` is 1, but UIKit still delivers
        // extra touches here, and "the artist has the pen down" is the fact the handler wants — not
        // "the arbitrary first member of a Set was a finger".
        if let touch = touches.first(where: { $0.type == .pencil }) ?? touches.first {
            lastTouchType = touch.type
        }
        super.touchesBegan(touches, with: event)
    }
}
