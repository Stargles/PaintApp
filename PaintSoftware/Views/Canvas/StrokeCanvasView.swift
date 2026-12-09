import UIKit

/// Drawing surface replacing PencilKit's `PKCanvasView`: captures raw touches via
/// `StrokeGestureRecognizer`, smooths them through a `StrokeStabilizer`, and stamps the active
/// `Brush` directly into the active cel's `RasterLayerTexture` for native-resolution raster
/// strokes. Square/custom brushes are tiled round dabs (`stampApproximateSquare`), since
/// `RasterLayerTexture` only exposes a circular stamp.
///
/// **BRUSH.md §12 stage 8 closed the flow-versus-opacity gap this comment used to record.** Stamps
/// still composite `.normal` against each other — that is what build-up *is* — but they do it inside
/// the stroke's own window, which merges once at the stroke's opacity (`StrokeScratch.commit`). So a
/// stroke that crosses itself darkens toward its opacity and stops there, and an eraser at 50% takes
/// away 50% however many times it crosses back over itself.
///
/// The older form of that note claimed "a slow stroke reads darker than a fast one", and it is worth
/// recording that the measurement does not support the obvious reading of it. Dab emission is not
/// timed: `BrushStamper.LiveWalk` marches the pen's path by arc length and places nothing until it
/// has travelled a spacing, so a pencil held still lays **one** dab, not one per sample, and a 400pt
/// line drawn over 10 seconds gets the same 50 dabs per 100pt as the same line flicked in 0.3 s. What
/// is left is second order and comes from hand tremor, not from the clock: at a slow speed the path
/// between two dabs carries proportionally more of it, so the dab chain wanders and lays a few
/// percent more ink over the same ground. Measured on a 400pt line, dabs per 100pt from 800pt/s down
/// to 40pt/s: 100.0 → 106.0 at 0.4pt of tremor, 100.5 → 149.2
/// at a shaky 0.8pt. That residue is a stabilizer question, not a sampling one, and it is a *raster*
/// number: on a vector layer the stored path is a refit at a fixed tolerance (`StrokePathFit`), so
/// the walk no longer follows the tremor that produced it.
final class StrokeCanvasView: CanvasPlaneView {
    /// Undo/redo registrations go through the single global `CanvasManager.history`, not a
    /// per-view stack.
    weak var canvasManager: CanvasManager?

    var layerID: UUID?
    private var isBindingContent = false
    var raster: RasterLayerTexture? {
        didSet { if !isBindingContent { refreshDisplay() } }
    }
    var brushColor: UIColor = .black
    /// Which tool's stroke this view lays — the brush's paint or the eraser's removal — and so which
    /// profile `profile` is.
    var strokeTool: StrokeTool = .brush
    /// The preset, size and opacity of `strokeTool` (`CanvasManager.toolProfiles`).
    var profile = ToolProfiles().brush {
        didSet { stabilizer.stabilization = profile.preset.stroke.stabilization }
    }
    /// Which of the vector-eraser behaviours applies. Only consulted while erasing and while this
    /// view drives a `vectorCanvas`; a raster layer's eraser has no modes.
    var vectorEraserMode: VectorEraserMode = .default
    /// `CanvasManager.universalEraser`, pushed down beside the mode: the lift then hands the gesture
    /// to `CanvasManager.commitUniversalErase` instead of this view's own canvas alone.
    var universalEraser = false
    var pencilOnlyDrawing: Bool = false {
        didSet { strokeRecognizer.requiresPencilOnly = pencilOnlyDrawing }
    }
    /// When non-nil, a completed stroke is clipped to this path — pixels painted/erased outside it
    /// revert to their pre-stroke state. Enforced only at stroke-end, not per-dab, so a stroke can
    /// still be seen crossing the boundary mid-drag before snapping back on lift.
    var selectionClipPath: CGPath?

    /// Called once per completed stroke (touch up) and once per undo/redo — hooks back into
    /// `CanvasManager.strokeEnded` for thumbnail regen / undo-button refresh.
    var onStrokeEnded: (() -> Void)?

    /// Prepares required drawing inputs without changing the document. Nil refuses the touch.
    /// Settlement precedes the recording baseline; begin runs after playback enters the planned
    /// frame and may spawn its cel. The retained backdrop was admitted with every other source.
    var prepareStroke: (Int) -> (settle: () -> Bool, begin: () -> Void, rasterBackdrop: CelContentPicture?)? = {
        _ in ({ true }, {}, nil)
    }
    /// Called when a stroke is abandoned *and rolled back* — `StrokeGiveUp.handedOver` only. An
    /// interrupted stroke commits instead and reports through `onStrokeEnded`, so this stays what it
    /// always was: "the layer is back where it started".
    var onStrokeCancelled: (() -> Void)?
    /// Called for each coalesced touch sample during a stroke, in canvas coordinates — where a smart
    /// shape is detected and shown, which is not the layer's own space when a pose carries it.
    ///
    /// The second argument is `UITouch.timestamp` — the pen's own hardware clock, which a
    /// main-thread stall cannot affect. Carried alongside the sample rather than inside it for the
    /// reason `StrokeInput.timestamp` gives at length: `VectorSample` is in every saved project and
    /// on the hot path, so a timestamp there is a `Codable` migration and eight bytes a sample for a
    /// field nothing persisted reads. `ShapeHoldClock` is the consumer.
    var onStrokeMoved: ((VectorSample, TimeInterval) -> Void)?
    /// True after the smart-shape detector has reverted this stroke and begun a shape: subsequent
    /// moves/ends must not stamp (the raster was reset) but still route through `onStrokeMoved`/
    /// `onStrokeEnded` so the coordinator can follow the shape to its adjustable state on lift.
    var shapeFollowingTouch = false

    /// The interpolated cel this gesture is editing, when non-nil — the finished stroke becomes a
    /// `LocalEdit` on that cel's recipe instead of content in `vectorCanvas`.
    ///
    /// Resolved once at touch-down and held for the whole gesture rather than re-asked at lift, so a
    /// playhead move mid-drag can't silently switch which target the stroke commits to.
    private var inBetweenCelID: UUID?

    /// **The guide under the pen** (INTERPOLATION_V2 §12 R4): canvas points and stylus timestamps, non-nil
    /// exactly while a guide gesture is in flight. Every handler branches on this rather than re-reading
    /// `isDrawingGuide`, so the bar toggled mid-drag cannot strand half a guide.
    private var liveGuide: (points: [CGPoint], times: [CGFloat])?
    /// Live feedback while a guide is drawn — the coordinator hands the points to the guide overlay.
    /// Empty means the gesture ended or was dropped.
    var onLiveGuide: (([CGPoint]) -> Void)?
    /// Throws the in-progress stroke away so the shape overlay can replace it, on either tier —
    /// used when the hold timer detects a smart shape part-way through a drag.
    ///
    /// **One method for both tiers because there is nothing left to tell them apart.** Neither tier
    /// touches the layer's own pixels before lift, so dropping the scratch *is* the revert; what
    /// remains tier-specific is only the gesture bookkeeping a vector stroke carries.
    func discardStrokeInProgress() {
        guard scratch != nil else { return }
        endScratch()
        // A held pen during a take is *timing*, so `CanvasView.startShapeDetection` declines to arm
        // at all while one is live and this is unreachable from there. It is here because "the
        // scratch is dropped and the gesture becomes something else" is exactly the state a timing
        // stroke must not be left half-in — see `cancelTimingStroke`.
        cancelTimingStroke()
        if vectorCanvas != nil {
            currentVectorSamples = []
            vectorElementsBeforeSnapshot = nil
            inBetweenCelID = nil
            gestureIsUniversal = false
            universalCutSessions = []
        }
        refreshDisplay()
        shapeFollowingTouch = true
    }

    /// Hears every touch on this view and draws with the one the canvas allows (`CanvasTouchCore`).
    let strokeRecognizer = StrokeGestureRecognizer(target: nil, action: nil)
    private let imageView = CanvasPictureView()

    /// **Hides this layer's own picture and keeps the ink drawn over it** — while a Move's piece is set down
    /// (`CanvasManager.MoveSetDown`) the host shows the hole and the piece, and a stroke drawn meanwhile shows over them.
    var baseIsHidden: Bool {
        get { imageView.isHidden }
        set { if imageView.isHidden != newValue { imageView.isHidden = newValue } }
    }

    /// The live vector-stroke preview, in a layer of its own directly above `imageView` — item 11's
    /// whole change, and the reason `VectorPreviewPlan` has no way to say "composited".
    ///
    /// Empty and hidden except during an `.overlay` gesture, which is the only role that shows ink
    /// the canvas render does not already contain. `.replacement` puts its punched copy in
    /// `imageView` (it *is* the display, not an addition to it) and `.none` draws no preview at all,
    /// so both keep the single canvas-sized render they had before this view existed.
    ///
    /// **Two sibling layers are not an approximation of the composite they replace.** Core Animation
    /// composites siblings source-over, which is exactly what `scratch.draw(in:)` over `base` was
    /// doing on the CPU — the difference is only where it happens and how often. The one place they
    /// can disagree is *minification*: filtering each layer and then compositing is not identical to
    /// compositing and then filtering, so an anti-aliased stroke edge can differ by a fraction of a
    /// pixel while the canvas is zoomed out mid-stroke, and the difference disappears at lift when
    /// the stroke commits to the vector canvas and this view empties. `LayerHostView` already stacks
    /// three sibling views for the same layer's pixels (baked, fill, ink) under one `host.alpha`, so
    /// this is the arrangement the canvas is already built on rather than a new premise. Group
    /// opacity keeps layer opacity exact for the same reason.
    ///
    /// Kept as a stored `let` rather than created per stroke: `refreshDisplay` runs on every SwiftUI
    /// pass for every layer, and a view allocated on the first touch of each stroke would be an
    /// allocation and an autolayout pass at the worst possible moment.
    private let scratchView = UIImageView()
    /// The picture `scratchView` was handed — the scratch's own canvas-resolution ink, whatever level of
    /// it the view shows (`CanvasInk`) — and that level.
    private var scratchImage: UIImage?
    private var scratchLevel = 0

    /// **Where `unlandedInk` reaches the screen** — one view per held picture, stacked in
    /// commit order, between the base and the live stroke.
    ///
    /// A container rather than a single view because the held set has more than one member whenever
    /// an artist finishes two strokes inside one render, and because each picture carries its own
    /// alpha: a group opacity over the pair would be a different number from either of them, which
    /// is BRUSH.md §2.11's cap applied to the wrong operand. Core Animation composites the siblings
    /// source-over, which is what `renderLocalContent` does to the same strokes when the base
    /// eventually replaces them — the same argument `scratchView` already stands on.
    ///
    /// **It holds no pixels of its own.** Its subviews show the `UIImage`s the live scratch was
    /// already showing, so the ink on screen costs what it cost a moment before pen-up and the
    /// `StrokeScratch` behind it is released instead of held.
    private let heldInkView = UIView()

    /// The lasso move's floating piece: the lifted ink, rendered once and shown through Core Animation
    /// while the artist drags it. Sits **above** `scratchView` and so above this layer's own content,
    /// and below every layer stacked on top of this one — which is z-correct by construction, and is
    /// the thing `CanvasView.updateFloatingOverlay` has to do by hand for the raster piece.
    private let floatView = UIImageView()

    /// **This layer's own space, shown through the pose the canvas draws the layer with** — TODO
    /// (124): *"Make it so the stroke the user lays down is properly transformed so whatever they
    /// draw accurately reflects the position the stroke gets set in."*
    ///
    /// Ink is stored in the layer's space and shown through its cel's channels and the
    /// transformation layers above it (`CanvasManager.inkPose(forLayerID:)`), so a gesture read in
    /// canvas points stored every mark where the pen was and showed it a pose away. This view is the
    /// layer's space with that pose as its Core Animation transform, which makes the whole fix two
    /// facts UIKit already keeps: a touch read *in* it is in the layer's space, by the same inverse
    /// the container's zoom gets, and what the gesture draws *into* it — the live scratch, the ink
    /// held until the render lands, Mode 3's ring — is shown through the pose, under the pen. Every
    /// tool this view runs (paint and all four eraser modes, on either tier) therefore works in the
    /// space its geometry is stored in, and nothing downstream needed to learn about poses.
    ///
    /// The identity for every layer nothing poses, which is every layer of most documents. Laid out
    /// by hand with its anchor at the origin, so the transform is the pose and not the pose
    /// conjugated about the view's centre.
    private let poseSpace = UIView()
    /// **The pose the canvas shows this layer through now**, pushed by `CanvasView.Coordinator` on
    /// every pass — what `poseSpace` and a raster layer's own pixels carry between gestures, so the
    /// layer is drawn where the composite draws it whenever the host is the thing on screen. A
    /// gesture reads the model itself at touch-down instead (`beginGesture(in:at:)`), because a take
    /// moves the playhead in the same turn the pen lands.
    var contentPlacement = CelContentPlacement.identity {
        didSet {
            guard contentPlacement != oldValue, !gestureIsLive else { return }
            applyPose(shownPose)
            presentHeldEdit()
            showOverlays(scratch)
        }
    }
    var shownPose: PoseMap? { contentPlacement.ink }
    /// Whether a gesture holds `poseSpace` — from `beginGesture` to `endGesture`, which `endScratch`
    /// calls on every exit from a stroke.
    private var gestureIsLive = false
    /// The pose `poseSpace` is showing — `shownPose`, or the gesture's own while one is live. What
    /// the base's hole is mapped through (`setBaseHole`).
    private var poseSpacePose: PoseMap?
    /// `brushSize`, which is in canvas points, in the layer's space: divided by the pose's local
    /// scale where the gesture lands, so the mark comes out at the size the artist chose.
    private var gestureBrushSize: CGFloat = 5
    /// `selectionClipPath`, which is in canvas points, in the layer's space.
    private var gestureClipPath: CGPath?

    /// The vector eraser's nib, outlined on the canvas under the finger while the gesture is live.
    /// Created on first use, so every other tool pays nothing for it. See `updateEraserFootprint`.
    private var nibRingLayer: CAShapeLayer?
    /// **The live tier's walk for the gesture in flight** — `BrushStamper.LiveWalk`, which lays down
    /// evenly-spaced dabs between input samples rather than one dot per sample (otherwise a fast
    /// drag draws a gappy line that a bucket fill can leak through) and carries its rhythm, its
    /// arc length and the sample it is stamping from across the per-sample calls. Minted with the
    /// gesture's seed at pen-down. For a brush that follows the stroke's direction it also holds back
    /// the last margin of the pen's path until it knows which way the stroke ends — the lift flushes it
    /// (`StrokeHeading`), so every path that ends the gesture must call `finish`.
    private var liveWalk = BrushStamper.LiveWalk(seed: 0)
    private var liquifySession: LiquifySession?
    private let liquifyCollector = BrushStamper.CollectingDabTarget(tracksSites: true)

    /// **The random field this gesture's dabs are drawn from** — BRUSH.md §4, minted at pen-down
    /// rather than at commit.
    ///
    /// Live drawing used to roll its jitter off an unseeded generator on the reasoning that raster
    /// dabs are baked as they land and never replayed. True of the raster tier, and beside the point
    /// on the vector one: the scratch shows the artist a scattering stroke under the pen and the
    /// stored stroke re-rolled it at lift, so the ink visibly resettled the moment they let go. With
    /// the seed in hand from the first dab, the two address the same field and the only difference
    /// left is the refit's 0.25 pt.
    private var strokeSeed: UInt64 = DabRandom.freshSeed()

    /// Mode 2's preview walks the gesture one **increment** at a time — the previously stored sample
    /// to the one just admitted — so each touch sample asks about the footprint it has just added
    /// rather than about the whole gesture so far. Without that, every new sample would repeat the
    /// probe walk over all the samples that came before it.
    ///
    /// A capsule chain over the whole gesture is exactly the union of the chains over its
    /// increments (consecutive capsules share their endpoints), so punching increment by increment
    /// covers the same ink the lift's single whole-gesture sweep will.
    private var lastPreviewSample: VectorSample?
    /// Mode 2's preview, per stroke the gesture has reached: every span of it the gesture has cut,
    /// and every span it has touched, in that stroke's own parametric domain. Empty except mid-drag.
    ///
    /// **The preview needs the whole gesture's cut even though it is applied one increment at a
    /// time.** A cut piece is drawn with a round end cap at the boundary, and the boundary walks
    /// outward with the eraser; pieces therefore have to be rebuilt from the complete accumulated
    /// cut and touched spans before the ordered list is presented. It is a few ranges per stroke,
    /// not per sample.
    private var previewCuts: [UUID: VectorCanvas.CutPreviewProgress] = [:]
    /// Mode 4's preview: the strokes the gesture has removed from the ordered display list, so each
    /// is walked once. Empty except mid-drag.
    private var previewDoomed: Set<UUID> = []
    /// Smooths raw touch positions into a trailing "follow" point before `stampPath`. Reset to the
    /// raw touch-down position at the start of every stroke so the first stamp lands under the
    /// touch rather than smoothing in from an earlier stroke's trailing point.
    private var stabilizer = StrokeStabilizer(stabilization: 0.2)
    /// Decides which touch samples become stored geometry on a vector layer. **Reset per stroke, not
    /// re-armed**: its thresholds are fixed geometry and owe nothing to the brush, which is the whole
    /// of BRUSH.md §5.3. See `StrokePathFit`; the raster path does not use it (see `stampPath`).
    private var pathFit = StrokePathFit()

    /// When non-nil, this is a vector layer: strokes are recorded as geometry into this
    /// `VectorCanvas` rather than stamped into `raster`.
    var vectorCanvas: VectorCanvas? {
        didSet {
            // A rasterize in flight belongs to the canvas that asked for it; a different canvas at
            // the same version number is a coincidence, not a match. Cleared here so
            // `finishVectorRender`'s pending test can be a plain integer comparison.
            pendingVectorRender = nil
            // **And held ink belongs to the canvas it was drawn on, for the same reason and one that
            // is worse.** Two cels' `version` counters are independent and can be equal by
            // coincidence, so a picture kept across a layer, cel or frame change could be retired by
            // an unrelated number — or, worse, drawn over the *new* cel's base until it was. A layer
            // switch mid-render is exactly when that happens.
            if oldValue !== vectorCanvas {
                updateDisplayPin()
                vectorRenders.cancel()
                dropUnlandedInk("a different canvas")
                // What a derived picture contains is a version of the canvas it was derived from.
                interpolationPresentation.invalidateCoverage()
                // The ordering guard for an intermediate frame is about *this* canvas's counter.
                displayedVectorVersion = StrokeCanvasView.nothingDisplayed
                shownVectorVersion = StrokeCanvasView.nothingDisplayed
                baseDocumentVersion = StrokeCanvasView.nothingDisplayed
                // A stream surface shows a window of the canvas it was drawn from, at that
                // canvas's element's rectangle; the next tick presents the new cel's own.
                removeStreamSurfaces()
                // A live edit's window shows the canvas it was drawn from; the next pass presents
                // the new cel's own, if it has one — and a held in-between, the cel it was derived for.
                takeDownHeldEdit(landing: false)
                showHeldDerivation(nil)
            }
            if !isBindingContent { refreshDisplay() }
        }
    }

    /// Bind the two editable identities together. Hidden/blanked hosts do not resolve source pixels.
    func bindContent(raster: RasterLayerTexture?, vector: VectorCanvas?) {
        bindContentIdentities(raster: raster, vector: vector)
        refreshDisplay()
    }

    /// The coordinator already admitted every host in the new frame. Install that exact retained
    /// image instead of resolving the same source a second time after another source was admitted.
    func installContent(raster: RasterLayerTexture?, vector: VectorCanvas?, rasterImage: UIImage?) {
        // A removal in progress is shown against the layer's picture as it is now: a Liquify lift landing under an
        // eraser stroke drawn behind it (owner, Dec 6) changes the pixels the stroke will land on.
        if let raster, raster !== self.raster, let scratch, let rasterImage {
            scratch.rebase(backdrop: CelContentPicture(size: raster.size, window: CGRect(origin: .zero, size: raster.size),
                                                       backing: nil, ink: .rendered(rasterImage)))
        }
        bindContentIdentities(raster: raster, vector: vector)
        if vector == nil { installRasterImage(rasterImage) }
        else if !hostIsBlanked { refreshDisplay() }
    }

    private func bindContentIdentities(raster: RasterLayerTexture?, vector: VectorCanvas?) {
        isBindingContent = true
        if self.raster !== raster { self.raster = raster }
        if vectorCanvas !== vector { vectorCanvas = vector }
        isBindingContent = false
    }

    private func installRasterImage(_ image: UIImage?) {
        let covered = contentRevisions.current
        imageView.show(image) { [weak self] in self?.retireUnlandedInk(coveredByRevision: covered, base: "raster picture") }
        displayedRasterVersion = raster?.version ?? Self.nothingDisplayed
        baseDocumentVersion = Self.nothingDisplayed
        showOverlays(scratch)
    }

    func hasDisplayedRaster(_ texture: RasterLayerTexture?) -> Bool {
        raster === texture && displayedRasterVersion == (texture?.version ?? Self.nothingDisplayed)
    }

    /// Borrow the exact installed source picture during the coordinator's next admission pass.
    /// Its provider remains the lifetime owner; a cache eviction must not force a duplicate decode
    /// while this host still pins the same version. Outer nil means this host cannot supply it.
    func retainedRasterPicture(ifCurrent texture: RasterLayerTexture?) -> (image: UIImage?, version: Int)? {
        guard vectorCanvas == nil, !hostIsBlanked, hasDisplayedRaster(texture) else { return nil }
        return (imageView.image, displayedRasterVersion)
    }
    /// The `VectorCanvas.version` last shown, so the coordinator can detect in-place vector edits
    /// (transform, image add) and refresh.
    ///
    /// **Never set to a version that is not actually on screen.** It is what
    /// `refreshDisplayIfStale` compares, so claiming a version early — for instance when a
    /// background rasterize of it has merely been *started* — stops the view repainting and freezes
    /// the canvas on whatever was up. See `DeferredVectorRender`.
    private var displayedVectorVersion: Int = StrokeCanvasView.nothingDisplayed

    /// The `VectorCanvas.version` of the picture actually in the base slot — `displayedVectorVersion`
    /// when a current render landed, and the *stale* version when an intermediate frame did
    /// (`DeferredVectorRender.Landing.showAsIntermediate`, TODO (42)). The two differ exactly while a
    /// drag is outrunning the renderer; this one is the ordering guard for the next stale frame and
    /// the other is what `refreshDisplayIfStale` compares. Never claimed early, for the same reason.
    private var shownVectorVersion: Int = StrokeCanvasView.nothingDisplayed

    /// **No version of anything is on screen** — the value `displayedVectorVersion` and
    /// `displayedRasterVersion` take before the first refresh and whenever a refresh deliberately
    /// declines to produce a picture (`DeferredVectorRender.Step.blankedByTheComposite`).
    ///
    /// Named rather than spelled `-1` in five places because it is load-bearing in one of them: a
    /// version counter starts at 0 and only rises, so this is the one value `refreshDisplayIfStale`
    /// can never mistake for "already showing that".
    static let nothingDisplayed = -1

    /// **Whether nothing this view draws reaches the screen** — the host is blanked because the
    /// composite is drawing this layer (`LayerHostView.isBlanked`), or hidden because the artist
    /// turned the layer off. Pushed down rather than read up, because a `UIView` reaching into its
    /// superview for state is the kind of coupling that survives exactly until someone reparents it.
    ///
    /// **The two causes are one answer here on purpose.** They arrive from different places and mean
    /// different things to everything else in the app, but to *this* view they are the same
    /// instruction: do not spend a canvas-sized rasterize on pixels nobody will see. The hidden half
    /// is the owner's TODO (58) — *"this is even after hiding all layers so that the canvas is pretty
    /// much a blank white sheet"* — where `reconcileLayers` sets `host.isHidden` and then, four lines
    /// later, hands the same host its new cel and the view rasterizes it anyway.
    ///
    /// Set by `LayerHostView.hostContentVisibilityChanged`, which is the only writer and also asks
    /// for the repaint on the edge that comes back. Read by `refreshDisplay` through
    /// `DeferredVectorRender.step`.
    private(set) var hostIsBlanked = false

    /// **This layer's committed ink is only the mask of its grade** — TODO (17): an effect vector layer,
    /// whose ink the composite alone draws, as the grade. The base slot then shows nothing (and nothing
    /// is rasterized for it); the live stroke (`scratchView`) and the ink held past the lift
    /// (`unlandedInk`) still show, in their own colour, as on any layer — the owner's Dec 3 ruling:
    /// *"when you draw the stroke it appears in its original color, then when it bakes it bakes to the
    /// hsv"*. No base lands to retire the held ink: a live pair whose picture holds this layer's leaf retires
    /// what it contains when it goes up (`pictureLanded`), and only that — **not the composite taking the host
    /// over** (`hostBlankingChanged`). A normal host comes back from a blanking to its own base, rendered from the
    /// document; this one comes back to the live pair, which a stroke's lift does not remake (`UnlandedInk
    /// .isTheWholeChange`: the held ink is that change). Dropped at the blanking, the stroke was in neither when a
    /// touch-down un-blanked the host before the pair remade at rest landed — off the screen for ~0.3 s (Dec 9,
    /// `StrokeUndoSceneUITests`' eraser test, 1 in 2–8 Release runs: the bake landed 2.0 s after the lift, the eraser
    /// touched down 85 ms later). Blanked, the host's held ink is masked with it; the pair remade at rest retires it.
    /// Ink an Undo took out of the document is not drawn meanwhile (`UnlandedInk.inDocument`) — the owner's Dec 7
    /// stroke stayed up 1.2 s after its Undo.
    var inkIsOnlyAMask = false {
        didSet {
            guard inkIsOnlyAMask != oldValue else { return }
            updateDisplayPin()
            if inkIsOnlyAMask {
                imageView.show(nil)
                pendingVectorRender = nil
                displayedVectorVersion = Self.nothingDisplayed
                shownVectorVersion = Self.nothingDisplayed
                baseDocumentVersion = Self.nothingDisplayed
            } else {
                refreshDisplayIfStale()
            }
        }
    }

    /// Called by `LayerHostView` on every change of "does anything this view draws reach the
    /// screen?".
    ///
    /// **The edge that comes back repaints and the edge that goes away does not.** Going away costs
    /// nothing to defer — the pixels are masked or hidden either way — while coming back has to
    /// repaint, because `refreshDisplay` may have declined a rasterize meanwhile and nothing else
    /// will necessarily ask again: `updateSandwich`'s disengage branch un-blanks every host and
    /// returns, and un-hiding a layer moves no cel and no version.
    func hostBlankingChanged(to blanked: Bool) {
        guard hostIsBlanked != blanked else { return }
        hostIsBlanked = blanked
        updateDisplayPin()
        if blanked {
            imageView.show(nil)
            // A render already running for this canvas would land into a masked view: a canvas-sized
            // picture handed to the render server for pixels nobody sees — at the owner's 5000², one
            // 95 MiB picture per host at the start of every play. Nothing awaits it now; it is
            // memoised on the canvas, so the edge that comes back shows it with no second render.
            pendingVectorRender = nil
            displayedRasterVersion = Self.nothingDisplayed
            displayedVectorVersion = Self.nothingDisplayed
            shownVectorVersion = Self.nothingDisplayed
            baseDocumentVersion = Self.nothingDisplayed
            // A surface nobody can see is not worth a window draw per frame, and a base under one
            // is not refreshed for stream frames — so the surfaces go, and the edge that comes back
            // repaints the base with the element's newest frame in it.
            removeStreamSurfaces()
            takeDownHeldEdit(landing: false)
            showHeldDerivation(nil)
            // A mask's held ink stays (`inkIsOnlyAMask`): the host comes back to the live pair, not to a base
            // of its own, and the pair it comes back to may be older than the ink.
        } else {
            refreshDisplayIfStale()
        }
    }

    /// The background rasterize this host is waiting for, always about `vectorCanvas`.
    private var pendingVectorRender: DeferredVectorRender.Revision?

    /// `hasItsPictureReady`'s inputs as 0/1, for `tdb:` on `canvas.host`: a render pending, nothing shown,
    /// the base view ready, ink only a mask, a vector canvas held, a render requested; then the walk turn.
    var pictureReadyWhy: String {
        "\(pendingVectorRender != nil ? 1 : 0)\(shownVectorVersion == Self.nothingDisplayed ? 1 : 0)\(imageView.hasItsPictureReady ? 1 : 0)\(inkIsOnlyAMask ? 1 : 0)\(vectorCanvas == nil ? 0 : 1)\(vectorRenders.isBusy ? 1 : 0)/\(vectorCanvas?.walkTurnField ?? "-")"
    }

    /// **Whether this layer's picture of what it now holds is ready for the canvas's next set** — on
    /// screen, or drawn and parked with the presenter (SCHEDULER.md rule 10). Not while a different
    /// canvas has been handed over and its render is still off main (the base slot holds the
    /// *previous* frame's cel after a step); a stroke's re-render of a canvas already shown does not
    /// count, since the picture up is of this canvas — and nor does one an intermediate render of it has
    /// landed for (`shownVectorVersion`, not `displayedVectorVersion`): that is a picture of this canvas
    /// with the ink it lacks held over it. Read as `displayedVectorVersion`, a host whose walk takes longer
    /// than the artist's next stroke was never ready while strokes kept coming, and the bake stayed over
    /// the live pair - and over every stroke drawn under it (TODO 18, MEASURED in Debug at 5000²: renders
    /// of 9-13 s, only intermediates landing while strokes came every 3 s, the full one 15 s after the last).
    var hasItsPictureReady: Bool {
        !(pendingVectorRender != nil && shownVectorVersion == Self.nothingDisplayed) && imageView.hasItsPictureReady
    }

    /// The presenter this layer's pictures go up through.
    var presenter: CanvasPresenter? {
        get { imageView.presenter }
        set { imageView.presenter = newValue }
    }

    /// A pan, zoom or turn of the canvas: the base draws what the window now shows of it.
    /// The canvas moved under the window. The base redraws what is now visible; the ink over it is
    /// shown again only when the zoom crossed into another box level (`CanvasInk`), which a pan never
    /// does — Core Animation carries ink through a pan at the level it has.
    func windowMoved() {
        imageView.windowMoved()
        let level = CanvasInk.level(in: self)
        for surface in inkSurfaces { surface.inkLevel = level }
        if (scratchImage != nil && level != scratchLevel) || (!unlandedInk.isEmpty && level != heldInkLevel) {
            showOverlays(scratch)
        }
    }

    /// The window surfaces of this layer's own pixels: live edits and stream windows.
    private var inkSurfaces: [WindowSurfaceView] {
        Array(streamSurfaces.values) + [heldEditSurface, heldDerivationSurface].compactMap { $0 }
    }

    /// Runs when a draw of the base reaches the screen.
    var onWindowShown: (() -> Void)? {
        get { imageView.onShown }
        set { imageView.onShown = newValue }
    }

    /// Called on the main thread after any off-main render of this view's canvas has been settled
    /// (shown, superseded or refused), so `CanvasView` can re-ask whether the frame is complete.
    var onRenderSettled: (() -> Void)?

    /// This host's canvas-sized renders (`startVectorRender`): one in flight, and an edit made while it
    /// runs replaces any request still waiting — so an Undo storm is as many pictures as the render
    /// takes, never one per Undo.
    private let vectorRenders = DeferredVectorRender.lane("layer picture")

    /// Holds `vectorCanvas`'s memo out of eviction while it is wanted now (`VectorRenderCache.pin`) —
    /// while this view draws it, or while it is the active layer's (`keepsItsPicture`). Every other
    /// layer is in the merged pictures, so its memo is an ordinary cache entry (SCHEDULER_DESIGN.md §6
    /// S5: a pin per host held every layer's 95 MiB picture at 5000² whether or not it was drawn).
    /// Never a mask's (`inkIsOnlyAMask`): its base is never drawn, so a pin would hold 95 MiB at 5000²
    /// that only the bake reads — the very room a graded bake waits for (TODO (18)).
    private var displayPin: VectorRenderCache.DisplayPin?

    /// **The active layer's picture is kept while the host is blanked at rest** — it is the live pair's
    /// middle, the picture the next touch shows (`CanvasView.Coordinator.updateSandwich` sets it).
    var keepsItsPicture = false {
        didSet { if keepsItsPicture != oldValue { updateDisplayPin() } }
    }

    private func updateDisplayPin() {
        let kept = inkIsOnlyAMask || (hostIsBlanked && !keepsItsPicture) ? nil : vectorCanvas
        guard displayPin?.canvas !== kept else { return }
        displayPin = kept.map(VectorRenderCache.DisplayPin.init)
    }

    /// **The ink that is on screen but not in the base slot** — every stroke committed since the
    /// base was rasterized, shown above it until a render that contains them lands. See
    /// `UnlandedInk`, which is where the invariant and the reasoning live.
    ///
    /// **This replaced a `Bool`, and the `Bool` is the whole of BUGS.md's 2026-09-04 defect.** It
    /// was `scratchIsHeldForRerender`: true between a commit and its re-render landing, while the
    /// finished stroke's own scratch stood in for ink the base did not contain yet. That works for
    /// one stroke and cannot work for two — there is a single `scratchView`, so beginning the next
    /// stroke put its pixels where the finished one's were, and the finished one was on screen
    /// nowhere at all until its render arrived. A count, not a flag, is what the situation actually
    /// is.
    private var unlandedInk = UnlandedInk()

    /// The id the next held picture takes. Monotonic; see `UnlandedInk.Picture.id`.
    private var nextUnlandedInkID = 0

    /// The ids `heldInkView`'s subviews were last built from, so the rebuild happens when the held
    /// set changes rather than on every SwiftUI pass — `refreshDisplay` runs once per layer per
    /// pass, and rebuilding a view hierarchy there is the cost `scratchView`'s stored `let` exists
    /// to avoid.
    private var heldInkIDsOnScreen: [Int] = []
    /// A live replacement can move without changing any committed picture ID.
    private var heldInkCoveringPaths: [CGPath] = []
    private var heldInkPlacement: CelContentPlacement?
    /// The box level the held pictures on screen were made at (`CanvasInk`).
    private var heldInkLevel = 0
    private var heldInkBaseHole: CGPath?
    /// The `RasterLayerTexture.version` last shown — the raster twin of `displayedVectorVersion`.
    /// Both texture types are reference types mutated in place, so a content change alone never
    /// triggers a SwiftUI repaint; without this guard a baked shape or undone fill stays stale
    /// on screen until an unrelated edit happens to call `refreshDisplay()`.
    private var displayedRasterVersion: Int = StrokeCanvasView.nothingDisplayed
    /// The in-progress stroke's own drawing surface, on either tier (nil except mid-stroke).
    ///
    /// **Windowed, not canvas-sized** — see `StrokeScratch`, which is where the 16k-canvas crash
    /// was. Both tiers stamp into this and neither touches the layer's own pixels until lift: a
    /// vector stroke commits as geometry, a raster stroke as one `commit(into:)` of the window.
    ///
    /// **Clearing this clears the scratch layer, and that is enforced here rather than left to
    /// callers.** `scratchView` holds a `UIImage` rendered from this scratch, so a path that dropped
    /// it without also emptying the view would leave the last preview frame on screen with
    /// nothing left to update or remove it — a ghost stroke sitting over the committed art, immune
    /// to undo, until some unrelated edit happened to refresh the layer. Every release currently
    /// goes through `endScratch` and every one of those is followed by `refreshDisplay()`, so
    /// this is belt and braces; it is here because the failure it prevents is silent, permanent, and
    /// looks to the artist like corrupted artwork rather than like a bug in a preview.
    ///
    /// **A new scratch no longer ends anything.** It used to release the previous stroke's hold,
    /// because there was one overlay and the incoming stroke needed it; the finished stroke moves to
    /// `unlandedInk` at pen-up now and keeps its own picture until a base containing it lands.
    private var scratch: StrokeScratch? {
        didSet {
            if scratch == nil { showOverlays(nil) }
        }
    }

    /// How `scratch` relates to the canvas's own render, which differs per tool and — for the
    /// eraser — per mode. Set once in `beginVectorStroke` and read by `refreshDisplay` through
    /// `VectorPreviewPlan`, where the three roles' behaviour and the tests that pin it live.
    private var vectorScratchRole: VectorScratchRole = .overlay

    /// Count of nonnil live-preview images published before lift. `.replacement` and `.overlay`
    /// count when their image reaches the display; `.none` and raster strokes do not. Timing ink
    /// counts each nonnil payload delivered to its sibling view, without claiming unique images.
    private var livePreviewFrames = 0

    /// What the last finished vector gesture did about live preview, as `"<role>,<frames>"` — read
    /// back through `CanvasHostView.accessibilityValue` by `VectorEraserUITests`.
    ///
    /// A live preview is only observable while a finger is down, and XCUITest's
    /// `press(forDuration:thenDragTo:)` blocks the main thread for the gesture's whole duration, so
    /// any screenshot it takes is necessarily post-lift and proves nothing about the live path. This
    /// records what the test can't watch: `frames > 1` means the preview reached its image view
    /// repeatedly during the drag, not just once at lift. It shows the live path ran, not that any
    /// pixel was actually clear — that's `RasterVectorParityLogicTests`' job.
    ///
    /// Since 2026-08-20 that is a claim about `.overlay` as well as `.replacement`, and for
    /// `.overlay` it is the *only* claim available: its ink now reaches the screen through
    /// `scratchView` rather than through a bitmap flattened into `imageView`, and nothing else an
    /// XCUITest can reach distinguishes "the scratch layer is being updated" from "the scratch layer
    /// is stuck on the touch-down frame".
    ///
    /// Static because exactly one gesture is ever in flight, across every layer's stroke view.
    static private(set) var lastVectorGestureTrace = "none,0,0,0,0"

    /// **When the last Liquify stroke's live pictures reached the screen** — `ms,ms,…/lift/touchDown:route:advance+image`,
    /// each time in ms after touch-down, then the lift's, then the first answer's touch-down picture, its route and its
    /// first tick on the lane (`LiquifyTouchDownClock`; `none` before any stroke). The `lqshown:` field of `canvas.host`: the live cadence
    /// a UI test times (SCHEDULER.md R1 — the picture follows the pen), which no screenshot can see while XCUITest's
    /// drag holds the main thread. Static for the same reason as `lastVectorGestureTrace`.
    static private(set) var lastLiquifyCadence = "none"
    /// The Liquify stroke's touch-down, and its pictures' times after it (ms), for `lastLiquifyCadence`.
    private var liquifyTouchDownAt: CFTimeInterval = 0
    private var liquifyShownMs: [Int] = []

    /// The rest of the trace, per gesture: whole-layer base renders started while the finger was down,
    /// how many times the picture on screen went back to an older revision of the cel than one it had
    /// already shown (erased ink coming back), and the eraser ring's on-screen diameter in points.
    private var gestureBaseRenders = 0
    private var gestureRegressions = 0
    private var gestureShownRevision: Int?
    private var gestureRingDiameter: CGFloat = 0
    /// The revision of the live window picture on screen over the base, or nil while none is.
    private var shownWindowRevision: Int?

    /// Mode 3's cut-on-entry latch, reset at touch-down. The rule lives in
    /// `VectorEraser.IntersectionDriver`, covered by headless logic tests; this view only pumps
    /// positions through it.
    private var intersectionDriver = VectorEraser.IntersectionDriver()

    /// **Whether the gesture in flight is a universal erase** — TODO (82) — latched at touch-down
    /// from `universalEraser`, so a switch flipped mid-gesture cannot commit under a different rule
    /// from the one it began under. Never true at an in-between, where every mode is a local edit
    /// of one derived cel.
    private var gestureIsUniversal = false
    /// The universal Mode 3 gesture's per-cel sessions — `CanvasManager.UniversalCutSession`, one
    /// per visible vector layer, each with its own latch and snapshot. Empty except mid-drag.
    private var universalCutSessions: [CanvasManager.UniversalCutSession] = []

    /// Whether this vector gesture actually changed the display list, so a drag that cut/drew
    /// nothing doesn't register an undo step that undoes nothing. Needed especially for Mode 3,
    /// which commits during the drag, so "did anything happen" can't be inferred at lift.
    private var vectorContentChanged = false

    /// The knots `StrokePathFit` has committed for this gesture, carrying every channel the
    /// digitiser gave — BRUSH.md §5.1. `compacted()` at commit drops the ones that turned out to hold
    /// nothing but neutrals, which is how a finger-drawn stroke ends up storing no tilt at all.
    private var currentVectorSamples = StrokeSamples(channels: .captured)
    /// `UITouch.timestamp` of the previous sample offered, for `SampleChannel.deltaTime`. Nil at
    /// pen-down, where the first sample's interval is zero by definition.
    ///
    /// **Shared by both tiers since §12 stage 7**, because the raster walk reads `velocity` now and
    /// `StrokeInput.sample(at:secondsSincePrevious:)` is the one place a reading becomes a channel.
    private var lastSampleTime: TimeInterval?
    /// The whole display list before this gesture — `[VectorElement]`, not `[VectorStroke]`, so
    /// undo restores z-position exactly rather than collapsing through the kind-filtered `strokes`
    /// accessor.
    private var vectorElementsBeforeSnapshot: [VectorElement]?

    /// **Where this gesture has changed the canvas, so its undo can repair a rectangle instead of
    /// re-walking the cel** — the running union of every `VectorCanvas.Damage.region` the gesture's
    /// own edits declared, and `nil` once one of them declares something that cannot be bounded.
    ///
    /// A gesture is many edits: Mode 3 cuts per sample all the way down the drag, and a stroke
    /// clipped by a selection commits one run per piece. The union of what they each declared is what
    /// bounds the whole gesture, and `restoreElements(_:changedInk:)` is what spends it.
    ///
    /// `.null` — the value a gesture starts at — is the identity for `union`, and it also happens to
    /// be the right answer for a gesture whose every edit removed something and added nothing.
    private var vectorGestureDamage: CGRect? = .null
    /// **An eraser started behind a Liquify lift** that rewrites what it erases — the cel the lift is on, or any cel
    /// under the universal eraser (owner, Dec 7: allowed, never refused). It shows Mode 1's removal coverage over the
    /// live Liquify picture and cuts nothing while the lift computes; at pen-up the gesture is written, in the mode the
    /// artist chose, once the lift has landed (`landVectorGestureAfterLiquify`). Set in `beginVectorStroke`.
    private var erasingBehindLift = false
    /// The eraser mode the live picture shows: Mode 1 at an in-between (a derived frame has no geometry to cut) and
    /// behind a lift (the geometry is about to be rewritten), the artist's otherwise.
    private var previewEraserMode: VectorEraserMode {
        inBetweenCelID != nil || erasingBehindLift ? .erase : vectorEraserMode
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // **A canvas touch hit-tests to this view, and `UIView` defaults this to `false`, which means
        // "only the first touch of a multitouch sequence".** That is the whole of the pen-plus-finger
        // snap bug: the owner's capture shows the finger reaching `UIWindow.sendEvent` and landing on
        // this class, and then reaching no gesture recognizer anywhere in the chain — not the stroke
        // recognizer here, not the touch counter on the container four views up. A touch arriving in a
        // *later* event than the one already down is exactly the case the default drops, and it is why
        // two fingers put down together pan the canvas perfectly while a finger added to a held pen
        // does nothing at all.
        //
        // **This does not weaken palm rejection — it is what makes it explicit rather than accidental.**
        // A palm landing mid-stroke arrives, and the canvas refuses it by *type*: a finger can never
        // interrupt a pencil stroke (`CanvasTouchCore`).
        isMultipleTouchEnabled = true
        // The artist's own finished ink reaches the screen through `imageView` as the window, drawn
        // crisp when magnified and filtered when shrunk (`BakedFrameWindow.draw`) — which decides
        // whether a stroke on a 4096² canvas seen at fit zoom exists at all (`LayerHostView.init`).
        // Laid out by hand with `poseSpace`, for its reason: on a raster layer this *is* the
        // layer's own pixels, and they are shown through the pose exactly as the scratch over them
        // is (`adoptPose`).
        imageView.layer.anchorPoint = .zero
        addSubview(imageView)
        poseSpace.isUserInteractionEnabled = false
        poseSpace.layer.anchorPoint = .zero
        addSubview(poseSpace)
        // **Above the base and below the live stroke**, which is the z-order the two things mean:
        // held ink is finished ink the base does not have yet, and the stroke under the pen is
        // newer than all of it. The common shown space lets complete cel windows keep native ink
        // and backing placements separate; legacy stroke views carry their local transform inside.
        heldInkView.isUserInteractionEnabled = false
        heldInkView.isHidden = true
        heldInkView.translatesAutoresizingMaskIntoConstraints = false
        insertSubview(heldInkView, belowSubview: poseSpace)
        // `.scaleToFill` with a frame set to the scratch's own window rect — which is integral in
        // the layer's points, and `poseSpace`'s coordinates *are* the layer's points — puts the
        // window on the same sample grid as the layer's pixels, which is what makes "filter each,
        // then composite" agree
        // with "composite, then filter" under magnification. `.nearest` is the same crispness
        // contract the rest of the canvas keeps (see `LayerHostView`) — a bilinear scratch over a
        // nearest base would show the live stroke softening at high zoom and then snapping sharp on
        // lift.
        //
        // **Frame-positioned rather than pinned to the edges like its siblings, and that is the
        // display half of `StrokeScratch`.** The scratch is the size of the stroke, not of the
        // canvas, so it is shown where the stroke is.
        scratchView.contentMode = .scaleToFill
        scratchView.isUserInteractionEnabled = false
        // **The live stroke is shown by the rule the base under it is drawn by** (`CanvasInk`), so the
        // ink the artist watches under the pen is, pixel for pixel, the ink the base shows when its
        // render lands. Shrunk past half the view is handed the window's box level, which is what keeps
        // thin ink from vanishing at fit zoom ("the brushstroke disappears when you draw"); it is made
        // over the *window*, which `StrokeScratch` bounds to the stroke's own box, once a touch-move.
        CanvasInk.configure(scratchView.layer)
        scratchView.isHidden = true
        poseSpace.addSubview(scratchView)
        // The same sample grid and crispness contract as `scratchView`, added after it so the lifted
        // piece floats over the hole it came out of. Mipmapped rather than shown by `CanvasInk`: the
        // piece is carried by a transform the base it lands in is re-rendered through, not resampled
        // through, so no filter makes the drop exact, and the mipmap keeps its thin ink while it moves.
        floatView.contentMode = .scaleToFill
        floatView.isUserInteractionEnabled = false
        floatView.layer.magnificationFilter = .nearest
        floatView.layer.minificationFilter = .trilinear
        floatView.isHidden = true
        floatView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(floatView)
        NSLayoutConstraint.activate([
            floatView.topAnchor.constraint(equalTo: topAnchor),
            floatView.bottomAnchor.constraint(equalTo: bottomAnchor),
            floatView.leadingAnchor.constraint(equalTo: leadingAnchor),
            floatView.trailingAnchor.constraint(equalTo: trailingAnchor),
            heldInkView.topAnchor.constraint(equalTo: topAnchor),
            heldInkView.bottomAnchor.constraint(equalTo: bottomAnchor),
            heldInkView.leadingAnchor.constraint(equalTo: leadingAnchor),
            heldInkView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        installStrokeRecognizer()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for view in [imageView, poseSpace] {
            view.bounds = bounds
            view.layer.position = .zero
        }
    }

    /// `poseSpace` shown through `pose`, and a raster layer's own pixels with it. A vector layer's
    /// base is not: it is the cel's posed render (`setInterpolationImage`), already in canvas points.
    /// A pose with no inverse is shown as the identity — it has collapsed the layer to a line, and
    /// there is nothing under the pen to read into.
    private func applyPose(_ pose: PoseMap?) {
        let pose = pose.flatMap { $0.inverse == nil ? nil : $0 }
        poseSpacePose = pose
        let transform = pose?.layerTransform ?? CATransform3DIdentity
        if !CATransform3DEqualToTransform(poseSpace.layer.transform, transform) {
            poseSpace.layer.transform = transform
        }
        let base = vectorCanvas == nil ? transform : CATransform3DIdentity
        if !CATransform3DEqualToTransform(imageView.layer.transform, base) {
            imageView.layer.transform = base
            imageView.windowMoved()
        }
    }

    /// **Puts the gesture about to start in the space it draws in** — the layer's own, through the
    /// model's `inkPose(forLayerID:)` at this instant, or canvas points when `inCanvasPoints` (a
    /// universal erase, which reaches every layer each through its own pose, and a take, whose runs
    /// each land at their own frame's) — and converts the two canvas-point settings the gesture
    /// reads once, so no sample has to be.
    ///
    /// `canvasPoint` is where the gesture lands, which is where a keystoned pose's local scale is
    /// read for the brush size: a projective pose magnifies differently across the plane, and the
    /// size the artist chose is the size they see under the pen.
    private func beginGesture(inCanvasPoints: Bool, at canvasPoint: CGPoint) {
        let pose = inCanvasPoints ? nil
            : layerID.flatMap { canvasManager?.inkPose(forLayerID: $0) }.flatMap { $0.inverse == nil ? nil : $0 }
        gestureIsLive = true
        applyPose(pose)
        let scale = pose.flatMap {
            $0.homography.localScale(at: CanvasManager.layerSpacePoint(canvasPoint, shownThrough: $0))
        } ?? 1
        gestureBrushSize = scale > 0 ? profile.size / scale : profile.size
        gestureClipPath = selectionClipPath.map { CanvasManager.layerSpacePath($0, shownThrough: pose) }
    }

    /// The gesture is over: the space goes back to the one the canvas shows the layer in.
    private func endGesture() {
        guard gestureIsLive else { return }
        gestureIsLive = false
        applyPose(shownPose)
    }

    /// Installs the stroke recognizer on this view, wired to its four callbacks.
    private func installStrokeRecognizer() {
        strokeRecognizer.requiresPencilOnly = pencilOnlyDrawing
        strokeRecognizer.onBegin = { [weak self] touch in self?.handleBegin(touch) }
        strokeRecognizer.onMove = { [weak self] touch, event in self?.handleMove(touch, event) }
        strokeRecognizer.onEnd = { [weak self] touch in self?.handleEnd(touch) }
        strokeRecognizer.onGiveUp = { [weak self] reason in self?.handleGiveUp(reason) }
        addGestureRecognizer(strokeRecognizer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Repaints only when the backing content has moved on from what's displayed. Called once per
    /// layer on every SwiftUI pass, making in-place mutations self-healing — see
    /// `displayedRasterVersion`.
    @discardableResult
    func refreshDisplayIfStale(waitingForTheRender wait: Bool = false) -> Bool {
        if let vectorCanvas {
            guard displayedVectorVersion != vectorCanvas.version else { return true }
            return refreshDisplay(waitingForTheRender: wait)
        } else if let raster, displayedRasterVersion != raster.version {
            return refreshDisplay()
        }
        return true
    }

    // MARK: - A live stream's window

    /// One `WindowSurfaceView` per stream element this host is presenting live, keyed by element
    /// id — see that class. Removed whenever the picture they cover changes shape under them: a
    /// cel switch, a blanked host, a derived base, the Move box lifting or landing.
    private var streamSurfaces: [UUID: WindowSurfaceView] = [:]

    /// `VectorCanvas.documentVersion` when the base slot was last refreshed — what
    /// `refreshDisplayIfStale` compares to tell a stream frame's `version` move from an edit's.
    private var baseDocumentVersion = StrokeCanvasView.nothingDisplayed

    /// **Presents one stream element's newest frame** — `ScreenStreamCoordinator.onStreamFrame`'s
    /// half of the tick, and `refreshDisplay`'s way of keeping a surface current when the ink
    /// around the element changes. Draws the element's window (`VectorCanvas.drawStreamWindow`)
    /// into the element's surface off the main thread and shows it over the base; nothing
    /// canvas-sized is allocated, rasterized or uploaded.
    ///
    /// `isolating`/`posedBy` are the Move box's case: the surface goes inside `floatView`, so it
    /// rides the box's transform, and the window is the lifted ids alone as the float shows them.
    /// Refused — and any surface dropped — while nothing this view draws reaches the screen, or
    /// while a derived picture owns the base slot (a posed cel is drawn without its stream, which
    /// is reference and in no picture the document keeps — `CanvasManager.StreamNote.hiddenByAPose`).
    /// In Place references are presented by the canvas's display composite, including mid-stroke.
    var streamIDsDrawnByComposite: Set<UUID> = [] {
        didSet {
            for id in streamIDsDrawnByComposite { removeStreamSurface(id) }
        }
    }

    private var streamHasDisplayOwner: Bool {
        guard !streamSurfaces.isEmpty else { return false }
        return vectorCanvas?.streamFramesAreCovered(by: streamSurfaces.compactMapValues {
            $0.presentedWindow
        }) == true
    }

    func presentStreamFrame(elementID: UUID, isolating ids: Set<UUID>? = nil,
                            posedBy: [UUID: PoseMap] = [:]) {
        guard !streamIDsDrawnByComposite.contains(elementID),
              let vectorCanvas, !hostIsBlanked, interpolationImage == nil,
              (ids != nil) == (vectorFloatBase != nil),
              let window = vectorCanvas.streamWindow(id: elementID, posedBy: posedBy[elementID]) else {
            removeStreamSurface(elementID)
            return
        }
        let surface: WindowSurfaceView
        if let existing = streamSurfaces[elementID] {
            surface = existing
        } else {
            surface = WindowSurfaceView(queue: WindowSurfaceView.onTopStreamQueue)
            surface.inkLevel = CanvasInk.level(in: self)
            surface.isStreamWindow = true
            if ids != nil {
                floatView.addSubview(surface)
            } else {
                insertSubview(surface, aboveSubview: imageView)
            }
            streamSurfaces[elementID] = surface
        }
        surface.present(window: window, placement: .identity) { cg in
            vectorCanvas.drawStreamWindow(id: elementID, into: cg, isolating: ids, posedBy: posedBy)
        }
    }

    private func removeStreamSurface(_ elementID: UUID) {
        streamSurfaces.removeValue(forKey: elementID)?.removeFromSuperview()
    }

    private func removeStreamSurfaces() {
        for surface in streamSurfaces.values { surface.removeFromSuperview() }
        streamSurfaces.removeAll()
    }

    // MARK: - A complete cel-content replacement window

    private var heldEditSurface: WindowSurfaceView?
    private var heldEdit: LiveCelContentEdit?
    private var heldEditHole: CGPath?
    private var heldEditPresentedTick: Int?
    private var heldEditBaseRevision = 0
    private let contentRevisions = CelContentRevisions()
    private var celPixelSnapshot: CelPixelSnapshot?
    var onBaseHoleChanged: ((CGPath?) -> Void)?

    /// Observed before a held window is released, including object replacements at version zero.
    func observeCelContent(_ cel: Cel) {
        let before = contentRevisions.current
        contentRevisions.observe(cel)
        if contentRevisions.current != before { celPixelSnapshot = CelPixelSnapshot(cel: cel) }
    }

    @discardableResult
    func showHeldEdit(_ edit: LiveCelContentEdit?, landing: LiveCelContentEdit? = nil) -> Bool {
        if let landing, landing.celID == contentRevisions.celID,
           landing.vectorCanvas === vectorCanvas, vectorCanvas != nil, !hostIsBlanked {
            return takeDownHeldEdit(landing: true, committedEdit: landing)
        }
        guard let edit, edit.celID == contentRevisions.celID,
              edit.vectorCanvas === vectorCanvas, !hostIsBlanked else {
            return takeDownHeldEdit(landing: edit == nil)
        }
        if heldEditSurface != nil, heldEdit?.tick == edit.tick { return false }
        if heldEdit == nil { heldEditBaseRevision = contentRevisions.current }
        heldEdit = edit
        presentHeldEdit()
        return true
    }

    private func presentHeldEdit() {
        guard let edit = heldEdit, edit.vectorCanvas === vectorCanvas else { return }
        let surface: WindowSurfaceView
        if let existing = heldEditSurface { surface = existing }
        else {
            surface = WindowSurfaceView(draws: DeferredVectorRender.lane("edit picture"))
            surface.inkLevel = CanvasInk.level(in: self)
            // Beneath held ink: what that held ink shows older than the edit is cut under the edit's footprint, and a
            // stroke drawn while a Liquify lift computes is newer than it (`UnlandedInk.displayPlan`'s `heldEdit`).
            insertSubview(surface, belowSubview: heldInkView)
            heldEditSurface = surface
        }
        let placement = contentPlacement
        let footprint = edit.replacementFootprint(placement: placement)
        let finished = { [weak self] (shown: Bool) in
            guard let self, shown, self.heldEditSurface === surface else { return }
            self.heldEditPresentedTick = edit.tick
            if edit.liquify != nil {
                self.livePreviewFrames += 1
                self.liquifyShownMs.append(Int(((CACurrentMediaTime() - self.liquifyTouchDownAt) * 1000).rounded()))
            }
            // **A held window over a floating piece draws the piece itself** (a Puppet bend rewrites the
            // lifted ink — `LiveCelContentEdit.contentPicture`), so the latched picture of it stands down
            // from the moment the window is on screen, never before: the piece is never missing.
            if self.vectorFloatBase != nil { self.floatView.isHidden = true }
            if self.heldEditHole != footprint {
                self.heldEditHole = footprint
                self.showOverlays(self.scratch)
            }
        }
        // A Liquify tick's picture is screen-sized (LIQUIFY.md §3 rule 6): the surface is its grid, placed back over
        // the region by `1 / scale`, so its size never follows the canvas.
        if let liquify = edit.liquify {
            guard liquify.placement == placement else { return }
            let window = liquify.surfaceWindow
            let image = liquify.picture.image
            surface.present(window: window, placement: CGAffineTransform(scaleX: 1 / liquify.scale, y: 1 / liquify.scale),
                            draw: { _ in
                image.draw(in: CGRect(origin: .zero, size: window.size))
                return window
            }, finished: finished)
            return
        }
        let canvas = CGRect(origin: .zero, size: vectorCanvas?.size ?? raster?.size ?? bounds.size)
        let window = edit.displayedBounds(placement: placement).integral.intersection(canvas)
        surface.present(window: window, placement: .identity, draw: { cg in
            edit.drawWindow(into: cg, placement: placement)
        }, finished: finished)
    }

    @discardableResult
    private func takeDownHeldEdit(landing: Bool, committedEdit: LiveCelContentEdit? = nil) -> Bool {
        guard heldEdit != nil || heldEditSurface != nil || committedEdit != nil else { return false }
        // Only an explicit Liquify landing can name the picture written to the cel. A
        // cancellation or unrelated cel revision must never promote the last preview.
        let edit = committedEdit ?? heldEdit.flatMap { $0.liquify == nil ? $0 : nil }
        let surface = heldEditSurface
        let footprint = heldEditHole
        let presentedTick = heldEditPresentedTick
        heldEdit = nil
        heldEditHole = nil
        heldEditPresentedTick = nil
        heldEditSurface?.removeFromSuperview()
        heldEditSurface = nil
        // The window went: a latch still standing shows the piece again (`presentHeldEdit`).
        if vectorFloatBase != nil, floatView.image != nil { floatView.isHidden = false }
        if landing, let edit, edit.celID == contentRevisions.celID,
           committedEdit != nil || contentRevisions.current > heldEditBaseRevision {
            let revision = contentRevisions.current
            if edit.liquify != nil, presentedTick == edit.tick, let frozen = surface?.freezePresented(),
               let footprint {
                // In canvas points: a Liquify surface is its grid, placed back by its own placement.
                unlandedInk.hold(UnlandedInk.Picture(id: nextUnlandedInkID, version: revision,
                    windowRect: frozen.window.applying(frozen.placement), replacing: footprint, contents: .surface(frozen)))
                nextUnlandedInkID += 1
            } else {
                var final = edit
                if edit.liquify == nil {
                    final.elements = vectorCanvas?.elements ?? []
                    final.pixelSnapshot = celPixelSnapshot
                }
                if let rendered = final.presentation(placement: contentPlacement) {
                    unlandedInk.hold(UnlandedInk.Picture(id: nextUnlandedInkID, version: revision,
                        windowRect: rendered.window, replacing: rendered.footprint,
                        contents: .image(rendered.image)))
                    nextUnlandedInkID += 1
                }
            }
            refreshDisplay()
        }
        showOverlays(scratch)
        return true
    }

    // MARK: - A held in-between

    /// **Where an in-between under an interpolation drag reaches the screen** — `HeldInterpolation`, TODO
    /// (179). One canvas-sized `WindowSurfaceView` over the base, in shown canvas space,
    /// drawn off the main thread from the derivation as the finger holds it — one evaluation in flight,
    /// the newest tick's minted when it lands — and the base hidden under it once it has a picture. A tick
    /// used to evaluate the in-between on the main thread and hand Core Animation a fresh canvas-sized
    /// image; now it hands it nothing.
    private var heldDerivationSurface: WindowSurfaceView?
    /// The canvas, once the surface has put a picture over it — the hole the base is punched out by.
    private var heldDerivationHole: CGPath?
    /// **How many held in-between pictures have landed**, across drags — `heldInbetweens:` on
    /// `canvas.host`.
    private(set) static var heldDerivationCount = 0

    /// **Shows `derived` — the in-between as an interpolation drag holds it — in place of the base, or
    /// takes the held picture down** for nil. Drawn at `.preview` quality, the drag's; the lift's
    /// full-quality render goes into the base (`setInterpolationImage`) on the pass that takes this down.
    func showHeldDerivation(_ derived: DerivedCelContent?, placement: CelContentPlacement = .identity) {
        guard let derived, !hostIsBlanked, let size = vectorCanvas?.size else {
            guard heldDerivationSurface != nil else { return }
            heldDerivationSurface?.removeFromSuperview()
            heldDerivationSurface = nil
            heldDerivationHole = nil
            showOverlays(scratch)
            return
        }
        let surface: WindowSurfaceView
        if let existing = heldDerivationSurface {
            surface = existing
        } else {
            surface = WindowSurfaceView(draws: DeferredVectorRender.lane("edit picture"))
            surface.inkLevel = CanvasInk.level(in: self)
            insertSubview(surface, belowSubview: poseSpace)
            heldDerivationSurface = surface
        }
        let window = CGRect(origin: .zero, size: size)
        let picture = CelContentPicture(size: size, window: window, backing: celPixelSnapshot,
            ink: .derived(derived, .preview))
        let footprint = picture.footprint(placement: placement)
        surface.present(window: window, placement: .identity, draw: { cg in
            guard picture.draw(into: cg, content: window, placement: placement) else { return nil }
            return window
        }, finished: { [weak self] shown in
            guard shown, let self, self.heldDerivationSurface === surface else { return }
            Self.heldDerivationCount += 1
            guard self.heldDerivationHole != footprint else { return }
            self.heldDerivationHole = footprint
            self.showOverlays(self.scratch)
        })
    }

    /// A derived frame to show in place of this cel's own content — an in-between, or the cel's
    /// ink posed. Not stored in `vectorCanvas`: it is derived, never persisted.
    /// `CanvasView.Coordinator` recomputes and pushes it.
    private var interpolationPresentation = DerivedCelPresentation()
    var interpolationImage: UIImage? { interpolationPresentation.image }

    /// Captured on main beside the immutable derivation, before rendering or an async hop.
    func captureContentCoverage(of cel: Cel, placement: CelContentPlacement, derivation: AnyHashable) -> CelContentCoverage {
        observeCelContent(cel)
        return CelContentCoverage(celID: cel.id, revision: contentRevisions.current,
                                  placement: placement, derivation: derivation)
    }

    func captureDisplayedContentCoverage(of cel: Cel, bakedSource: RasterSource?, placement: CelContentPlacement,
                                         derivation: AnyHashable) -> CelContentCoverage? {
        let before = contentRevisions.current
        let coverage = contentRevisions.captureDisplayedCoverage(of: cel, bakedSource: bakedSource,
            raster: raster, rasterVersion: displayedRasterVersion, placement: placement, derivation: derivation)
        if contentRevisions.current != before { celPixelSnapshot = CelPixelSnapshot(cel: cel) }
        return coverage
    }

    var installedDerivationIdentity: AnyHashable? { interpolationPresentation.coverage?.derivation }


    @discardableResult
    func setInterpolationImage(_ image: UIImage?, covering coverage: CelContentCoverage? = nil,
                               aimingAt placement: CelContentPlacement? = nil) -> Bool {
        finishDerivedInstallation(interpolationPresentation.install(image, covering: coverage,
            on: contentRevisions.celID, aimingAt: placement,
            preservingPendingThrough: unlandedInk.pictures.map(\.version).max()))
    }

    @discardableResult
    func setRenderedInterpolationImage(_ image: UIImage?, covering coverage: CelContentCoverage,
                                       aimingAt placement: CelContentPlacement) -> Bool {
        finishDerivedInstallation(interpolationPresentation.installRendered(image, covering: coverage,
            on: contentRevisions.celID, aimingAt: placement,
            preservingPendingThrough: unlandedInk.pictures.map(\.version).max()))
    }

    private func finishDerivedInstallation(_ result: DerivedCelPresentation.Installation) -> Bool {
        switch result {
        case .rejected: return false
        case .unchanged: return true
        case .changed:
            refreshDisplay()
            return true
        }
    }

    /// **One canvas-sized render per refresh, in every role.** What this used to do on the
    /// `.overlay` path — allocate a fresh canvas-sized bitmap per touch-move and flatten the
    /// committed render and the live scratch into it — is [PERFORMANCE.md](PERFORMANCE.md) item 11,
    /// and `VectorPreviewPlan`'s doc comment carries the measurement and the reasoning. The short
    /// version: Core Animation composites the two layers anyway, so doing it first on the CPU once
    /// per pen sample cost 64 MiB of allocation and two full-canvas blits a dab at 4096², for a
    /// result Core Animation would have produced for free.
    ///
    /// The decision of what goes where is `VectorPreviewPlan.forVectorLayer` — pure, and tested
    /// headlessly across all twelve inputs, because this file is not in the UI-test target and the
    /// only other way to check the three roles is a 22-minute suite.
    ///
    /// **The committed render is rasterized off the main thread when it is not already memoized**
    /// (RENDER.md §2.13, stage 2): the base slot keeps the picture it is holding, the finished
    /// stroke's own scratch stays over it, and the new base lands when it lands. What decides which
    /// of those happens is `DeferredVectorRender`, pure and headless for this function's own reason.
    ///
    /// - Parameter waitingForTheRender: block until the render is in hand. `beginVectorFloat`
    ///   requires this because the picture *is* the thing the whole drag is expressed
    ///   against: the lasso latch shows the lifted piece over the hole it came out of, and a base
    ///   one frame behind is the layer with the piece still in it, so the artist would see their ink
    ///   twice for the first frames of the move. Committing transients also waits so its overlay and
    ///   baked picture change together; ordinary refreshes permit a stale base for one frame.
    /// - Returns: whether a current base was installed or was already available.
    @discardableResult
    func refreshDisplay(waitingForTheRender: Bool = false) -> Bool {
        // A Move needs the vector hole even while the composite still covers this host.
        // Ordinary hidden-host refreshes and unadmitted raster reads remain suppressed.
        guard !hostIsBlanked || (waitingForTheRender && vectorCanvas != nil) else { return false }
        // While the Move tool is dragging a lifted piece, Core Animation is already showing every
        // delta (see `beginVectorFloat`) and a rasterize here would be the redundant work
        // [PERFORMANCE.md](PERFORMANCE.md) item 11 removed from the stroke path: the moved ids are
        // suppressed from the source for the float's life, so the source's pixels genuinely do not
        // change across nudges and a rasterize here would produce the image already on screen.
        // `displayedVectorVersion` is deliberately left stale, so the first `refreshDisplayIfStale`
        // after the drag repaints even if `endVectorFloat` were never reached.
        //
        // A second latch, `liveLayerTransformBase`, guarded this line until TODO item (12) stage 2:
        // the Move tool used to write a whole-layer affine per touch-move and show it the same way.
        // Move with no selection lifts a float now, so there is one latch for both.
        // **Unless the base slot shows nothing** (`DeferredVectorRender.floatKeepsTheBase`): a host that
        // was ink-only at the lift, or blanked since, has no hole up, and it draws it here.
        guard !DeferredVectorRender.floatKeepsTheBase(floatIsLatched: vectorFloatBase != nil,
                                                      baseIsEmpty: shownVectorVersion == Self.nothingDisplayed)
        else { return false }
        if vectorCanvas != nil { displayedRasterVersion = raster?.version ?? Self.nothingDisplayed }
        guard let vectorCanvas else {
            // `renderIfNonEmpty` rather than `renderToUIImage`: a blank tier's canvas-sized sheet of
            // transparency is 1 GiB at 16383², and Core Animation skips a nil contents outright.
            let result = PlaybackTrace.span(.vectorRasterize) { raster?.renderIfNonEmpty() ?? .success(nil) }
            let base: UIImage?
            switch result {
            case .success(let image): base = image
            case .failure:
                canvasManager?.raise(.drawingSourceUnavailable)
                return false
            }
            installRasterImage(base)
            return true
        }
        let documentVersion = vectorCanvas.documentVersion
        let currentRevision = contentRevisions.committed(vectorCanvas)
        let plan = VectorPreviewPlan.forVectorLayer(role: vectorScratchRole,
                                                    hasScratch: scratch != nil,
                                                    hasInterpolationImage: interpolationImage != nil)
        // A mask's base slot stays empty: its committed ink is drawn by the composite alone, as the
        // grade (`inkIsOnlyAMask`, TODO (17)); only the previews show, and nothing is rasterized.
        if inkIsOnlyAMask {
            pendingVectorRender = nil
            showOverlays(plan.showsScratchLayer ? scratch : nil)
            return true
        }
        // Source installation, stroke refreshes and async retries all enter here. The stream's
        // window owns new reference pixels while the committed base stays current.
        if plan.base == .committedRender, !waitingForTheRender, streamHasDisplayOwner,
           baseDocumentVersion == documentVersion {
            showOverlays(plan.showsScratchLayer ? scratch : nil)
            return true
        }
        // A committed change under a live stream is in the window too. Redraw it from the same
        // list as the base, or remove it when the host switches to a derived picture.
        for elementID in streamSurfaces.keys { presentStreamFrame(elementID: elementID) }
        // At an in-between the cel's own canvas is empty, so the interpolated frame wins the base
        // slot — and it must, or an in-between would display as nothing now that an empty canvas
        // renders to nil rather than to a transparent sheet. It is already an image, so there is
        // nothing to rasterize and nothing to defer.
        let base: UIImage?
        /// Coverage is the actual content frozen for the base, independent of display-only ticks.
        var installedRevision: Int?
        var renderedSynchronously = false
        switch plan.base {
        case .interpolation:
            baseDocumentVersion = Self.nothingDisplayed
            displayedVectorVersion = vectorCanvas.version
            shownVectorVersion = vectorCanvas.version
            base = interpolationImage
            installedRevision = interpolationPresentation.coverage?.revision
            if installedRevision == nil, heldEdit == nil { dropUnlandedInk("derived base") }
        case .committedRender:
            // **A single-cel To Cross drag is shown by its live window alone, never by a new base.**
            // Each cut changes the document under the pen, and a base for it is the whole layer
            // re-rendered (150-170 ms at 5000² on the iPad 9, every 0.25 s) — and while that base
            // stood in for the window it was older than cuts the window had already shown, so
            // erased ink came back (owner, Nov 18). Until the window's first picture lands the
            // touch-down base stays, which is only the cut not shown yet; the lift hands the
            // window to `unlandedInk` until the base that contains every cut lands.
            if usesSingleCelIntersectionWindow, scratch != nil {
                showOverlays(scratch)
                return false
            }
            let cached = vectorCanvas.cachedRender()
            let revision = DeferredVectorRender.Revision(display: cached.version, document: documentVersion)
            let streamHasWindow = streamHasDisplayOwner
            switch DeferredVectorRender.step(for: cached, at: revision, pending: pendingVectorRender,
                                             streamHasWindow: streamHasWindow,
                                             hostIsBlanked: hostIsBlanked,
                                             waitingForTheRender: waitingForTheRender) {
            case .blankedByTheComposite:
                // Nothing this view draws reaches the screen, so the canvas-sized rasterize would be
                // thrown away. `displayedVectorVersion` goes to "nothing shown" rather than staying
                // where it is, because the two are not the same claim once the *canvas* has changed
                // underneath: two cels' versions are independent counters and can be equal by
                // coincidence, and a stale-but-matching version would leave the previous cel's
                // picture on this layer for good the moment the host un-blanks.
                // `LayerHostView.setBlanked` is what asks for the repaint on that edge.
                pendingVectorRender = nil
                displayedVectorVersion = StrokeCanvasView.nothingDisplayed
                shownVectorVersion = StrokeCanvasView.nothingDisplayed
                // Nothing held can reach the screen either, and the pass that un-blanks the host
                // repaints from the canvas — so the pictures would be bytes nobody can see, held
                // against a base that is deliberately not being kept current.
                dropUnlandedInk("blanked by the composite")
                showOverlays(plan.showsScratchLayer ? scratch : nil)
                return false
            case .showNow(let version):
                pendingVectorRender = nil
                displayedVectorVersion = version
                shownVectorVersion = version
                base = cached.image
                installedRevision = currentRevision
            case .rasterize(let version):
                if waitingForTheRender {
                    pendingVectorRender = nil
                    guard let rendered = PlaybackTrace.span(.vectorRasterize, { vectorCanvas.render() }) else {
                        showOverlays(plan.showsScratchLayer ? scratch : nil)
                        return false
                    }
                    displayedVectorVersion = version
                    shownVectorVersion = version
                    base = rendered
                    installedRevision = currentRevision
                    renderedSynchronously = true
                } else {
                    pendingVectorRender = revision
                    startVectorRender(of: vectorCanvas, at: revision, streamHasWindow: streamHasWindow)
                    // The base slot keeps what it has, and so does the held ink — which is the
                    // whole of this defect's fix: the picture the base is missing stays up until the
                    // render that contains it lands.
                    showOverlays(plan.showsScratchLayer ? scratch : nil)
                    return false
                }
            case .wait:
                showOverlays(plan.showsScratchLayer ? scratch : nil)
                return false
            }
        }
        // **In the main-thread turn the base reaches the screen** (`CanvasPictureView.show`'s
        // `landed`), so Core Animation commits the new base and the removal of the ink it now
        // contains together — otherwise the artist sees one frame with the stroke drawn twice, once
        // in each, or one with it in neither. `show` is identity-checked: the committed render is
        // memoized on the canvas's `version` and an `.overlay` stroke does not touch the canvas until
        // lift, so every touch-move of a paint stroke hands back the *same* image and draws nothing.
        let baseName = renderedSynchronously ? "synchronous render" : "\(plan.base) memo"
        let covered = installedRevision
        imageView.show(base) { [weak self] in
            self?.retireUnlandedInk(coveredByRevision: covered, base: baseName)
        }
        if plan.base == .committedRender { baseDocumentVersion = documentVersion }
        showOverlays(plan.showsScratchLayer ? scratch : nil)
        if PlaybackTrace.isOn, plan.base == .committedRender {
            let source: PlaybackTrace.UndoPictureSource = renderedSynchronously ? .synchronous
                : (base == nil ? .empty : .cached)
            traceCommittedBase(of: vectorCanvas, documentVersion: documentVersion, source: source)
        }
        return true
    }

    /// Asks for the requested base to be rasterized as an R1 job and handed back on main.
    ///
    /// The required revision makes a superseded request cheap: a drag that invalidates faster
    /// than this can rasterize gets one lock acquisition per abandoned request. When a stream
    /// has its own window, a new reference frame leaves the requested document revision valid.
    ///
    /// It is also the call that keeps the memo *shared*. The composite's snapshot asks the same
    /// canvas for the same version through `VectorCanvas.Frozen`, so whichever of the two arrives
    /// first fills `cachedImage` and the other reads it — which is the arrangement the synchronous
    /// code had for free and the one thing this change could quietly have thrown away.
    private func startVectorRender(of canvas: VectorCanvas, at revision: DeferredVectorRender.Revision,
                                   streamHasWindow: Bool) {
        let coverage = contentRevisions.committed(canvas)
        let requirement = revision.requirement(streamHasWindow: streamHasWindow)
        if scratch != nil { gestureBaseRenders += 1 }
        vectorRenders.request { [weak self] in
            guard let self, self.vectorCanvas === canvas else { return nil }
            return { [weak self] in
                // **Zero on every ordinary launch** — `-uiTestSlowVectorRenderMillis` and nothing else,
                // simulator only. See `UITestSeeds.slowVectorRenderDelay` for why the defect this file's
                // `unlandedInk` closes needs a seam to be reachable from a test at all.
                if UITestSeeds.slowVectorRenderDelay > 0 {
                    Thread.sleep(forTimeInterval: UITestSeeds.slowVectorRenderDelay)
                }
                // The flat row's per-layer, per-flip cost, and the one the composite path exists to stop
                // paying — so it is a named row in a `PlaybackTrace` report rather than something a
                // reader has to infer from `VectorCanvas.totalRasterizations` moving.
                let image = PlaybackTrace.span(.vectorRasterize) {
                    canvas.render(quality: .full, requiring: requirement)
                }
                return { [weak self] in
                    PlaybackTrace.span(.renderLanded) {
                        self?.finishVectorRender(image, of: canvas, at: revision, covering: coverage,
                                                 streamHadWindow: streamHasWindow)
                    }
                }
            }
        }
    }

    private func finishVectorRender(_ image: UIImage?, of canvas: VectorCanvas,
                                    at revision: DeferredVectorRender.Revision, covering coverage: Int,
                                    streamHadWindow: Bool) {
        // A different canvas is a different layer; this view has moved on and owes it nothing.
        guard canvas === vectorCanvas else { return }
        defer { onRenderSettled?() }
        // Nil is a superseded or refused rasterize; neither can replace the displayed picture.
        // The same plan `refreshDisplay` reads: while a derived picture owns the base slot this
        // render has nowhere to land; `DeferredVectorRender.landing`'s `baseIsDerived` preserves it.
        let plan = VectorPreviewPlan.forVectorLayer(role: vectorScratchRole,
                                                    hasScratch: scratch != nil,
                                                    hasInterpolationImage: interpolationImage != nil)
        let current = DeferredVectorRender.Revision(display: canvas.version, document: canvas.documentVersion)
        let streamHasWindow = streamHasDisplayOwner
        let landing: DeferredVectorRender.Landing = image == nil ? .refuse
            : DeferredVectorRender.landing(rendered: revision, current: current, pending: pendingVectorRender,
                                           streamHasWindow: streamHasWindow,
                                           shown: shownVectorVersion, hostIsBlanked: hostIsBlanked,
                                           baseIsDerived: plan.base == .interpolation)
        guard let image, landing != .refuse else {
            // Ask again for newer content or when a first stream window superseded an exact
            // request. An allocation refusal for a still-current base waits for a natural refresh.
            if pendingVectorRender == revision {
                pendingVectorRender = nil
                if !revision.covers(current, streamHasWindow: streamHasWindow)
                    || (!streamHadWindow && current.display != revision.display) {
                    refreshDisplayIfStale()
                }
            }
            return
        }
        if landing == .show { pendingVectorRender = nil }
        // **In the main-thread turn the base reaches the screen**, so Core Animation commits the new
        // base and the removal of the ink it now contains together. One turn apart is one frame
        // with the stroke drawn twice. Right for an intermediate frame too: it is a base rasterized
        // at `version`, so everything held up to `version` is in it and everything held after stays
        // drawn over it.
        let baseName = landing == .show ? "render" : "intermediate render"
        imageView.show(image) { [weak self] in
            self?.retireUnlandedInk(coveredByRevision: coverage, base: baseName)
            self?.onRenderSettled?()
        }
        noteInk("base", revision: coverage, detail: landing == .show ? "render landed" : "intermediate render landed")
        baseDocumentVersion = revision.document
        shownVectorVersion = revision.display
        // **Recorded as displayed only when it is the canvas's own version.** An intermediate frame
        // (`DeferredVectorRender.landing`, TODO (42)) leaves `displayedVectorVersion` stale on
        // purpose: it is what `refreshDisplayIfStale` compares, and the newer render this frame is
        // standing in for has to be asked for again if it is ever dropped.
        if landing == .show { displayedVectorVersion = revision.display }
        noteShownRevision()
        // **The raw scratch rather than a `VectorPreviewPlan`'s**, and it is the same answer: the one
        // role the plan would filter out is `.none`, which stamps nothing into its window, so its
        // `image` is nil and its `replacesBase` is false. Both branches below are then the no-ops
        // their identity guards make them. This is a landing render, so it is the held ink that has
        // just changed and the scratch that has not.
        showOverlays(scratch)
        if PlaybackTrace.isOn, landing == .show {
            traceCommittedBase(of: canvas, documentVersion: revision.document, source: .deferred)
        }
    }

    private func traceCommittedBase(of canvas: VectorCanvas, documentVersion: Int,
                                    source: PlaybackTrace.UndoPictureSource) {
        guard !hostIsBlanked, !isHidden, let layerID, let celID = contentRevisions.celID else { return }
        PlaybackTrace.shared.committedBaseAssigned(layerID: layerID, celID: celID,
            vectorID: canvas.residencyID, documentVersion: documentVersion, source: source)
    }

    // MARK: - The lasso move's floating piece

    /// The live placement affine the float's image was rendered at, latched for the float's life. Nil at all
    /// other times; set, it suppresses `refreshDisplay` while the hole is up (`DeferredVectorRender.floatKeepsTheBase`).
    private var vectorFloatBase: CGAffineTransform?

    /// Whether a lasso move's piece is currently latched over this layer — read by `CanvasView` so it
    /// can leave the latch standing across a SwiftUI pass rather than re-arming it every frame.
    var hasVectorFloat: Bool { vectorFloatBase != nil }

    /// Start showing a lifted piece over this layer, with the source already showing the hole it came
    /// out of. `image` is canvas-space (`VectorCanvas.renderIsolated(ids:)`), `base` its live placement affine at the latch.
    ///
    /// **This latch is the whole performance story of a Move.** Three canvas-sized renders for
    /// the entire move — the hole, the float, and the bake — independent of how many times the artist
    /// nudges it, against re-minting a preview per nudge. It is
    /// [PERFORMANCE.md](PERFORMANCE.md) item 11's lesson applied to the other per-input-event path on
    /// a vector layer: a move drag used to spend, per touch-move, two full-canvas rasterizations of
    /// every stroke in the layer plus a canvas-sized alpha scan — the owner measured 5 fps on their
    /// iPad on 2026-08-21 — and the fix was not a faster re-render but *no* re-render, because Core
    /// Animation was compositing the result anyway.
    @discardableResult
    func beginVectorFloat(image: UIImage, base: CGAffineTransform) -> Bool {
        // Before the latch, or a stale hole would be the picture the whole drag is expressed
        // against — and **synchronously**, which is the one place RENDER.md §2.13's "the previous
        // picture for a split second" is not good enough: the previous picture here is the layer
        // with the lifted piece still in it, under a float showing the same piece again.
        guard refreshDisplayIfStale(waitingForTheRender: true) else { return false }
        // The current hole and the isolated picture are both ready before held ink is retired.
        dropUnlandedInk("move float latched")
        _ = showHeldInk(covering: [], heldEdit: nil)
        vectorFloatBase = base
        floatView.transform = .identity
        floatView.image = image
        // Eraser-only pieces have a valid transparent image and still carry editable geometry. A held
        // window already on screen draws the piece itself (`presentHeldEdit`).
        floatView.isHidden = heldEditPresentedTick != nil
        // A lifted stream is presented inside `floatView` from the next tick; a surface over the
        // base would show it at the rest position under a box that has moved on.
        removeStreamSurfaces()
        return true
    }

    /// Shows the piece under a **projective** map without rasterizing anything — a lasso Distort's
    /// live drag. Costs one `CALayer.transform`.
    ///
    /// **A `CATransform3D`'s `m14`/`m24` express exactly the projective divide `Homography.map`
    /// performs**, which is what makes the raster tier's preview and bake agree at 0.0 rather than
    /// merely closely. The same identity holds here for the *centre line*: the finger and the geometry
    /// see one map. What this preview cannot show is the **dab**, and that is the honest gap — Core
    /// Animation foreshortens the whole bitmap, so a round stamp is drawn as an ellipse, where the
    /// bake keeps it round at `DabPose.scale(at:)` per dab. `applyToVectorFloat` drops the latch at
    /// every gesture end for exactly that reason, so the error is one gesture's worth and the artist
    /// is looking at the truth between drags. It is LASSO_MOVE.md §5.17's bounded approximation, one
    /// tier over.
    ///
    /// `UIView.transform` is the affine half of this same storage, so the two arms cannot both be
    /// live and `endVectorFloat` clears either.
    func updateVectorFloat(projective current: CATransform3D) {
        guard vectorFloatBase != nil else { return }
        floatView.layer.transform = current
    }

    /// Shows the piece at `current` without rasterizing anything. Costs one `UIView.transform`.
    func updateVectorFloat(_ current: CGAffineTransform) {
        guard let base = vectorFloatBase else { return }
        // `UIView.transform` applies about the view's centre, so the size is load-bearing rather than
        // incidental: taken as zero it would conjugate about the origin and put a visible offset in
        // every scale and every rotation. `bounds` is the canvas rect once the host has been laid
        // out; the canvas's own size is the same number, and is the answer before then.
        let size = bounds.width > 0 && bounds.height > 0 ? bounds.size : (vectorCanvas?.size ?? .zero)
        floatView.transform = LiveLayerTransform.viewTransform(from: base, to: current,
                                                               inBoundsOfSize: size)
    }

    /// Drops the latch and rasterizes once, at whatever the layer holds now.
    ///
    /// **Idempotent**, and it has to be: a float ends by commit,
    /// by cancel, by an undo, or by the artist leaving the layer, and a view left holding a Core
    /// Animation transform with no matching latch shows its content permanently doubly-transformed.
    func endVectorFloat() {
        guard vectorFloatBase != nil else { return }
        vectorFloatBase = nil
        floatView.transform = .identity
        floatView.image = nil
        floatView.isHidden = true
        // The surfaces inside the float went with its picture; the base is about to be rasterized
        // with the element landed, and the next tick presents it over that.
        removeStreamSurfaces()
        refreshDisplay()
    }

    /// Transfers the exact already-shown Move picture before the model latch is removed. The image
    /// and transform are retained as-is; On Top stream children transfer their presented surfaces
    /// by reference, in their current subview order. In Place references remain owned by the global
    /// composite and are deliberately not captured here.
    func isShowingVectorFloat(for canvas: VectorCanvas, celID: UUID) -> Bool {
        vectorCanvas === canvas && contentRevisions.celID == celID && !floatView.isHidden
    }

    func holdVectorFloatUntilBaseLands(for canvas: VectorCanvas, celID: UUID) {
        guard isShowingVectorFloat(for: canvas, celID: celID), let image = floatView.image else { return }
        var streams: [WindowSurfaceView.FrozenWindow] = []
        for child in floatView.subviews {
            guard let surface = child as? WindowSurfaceView else { continue }
            if let frozen = surface.freezePresented() { streams.append(frozen) }
            surface.removeFromSuperview()
        }
        let revision = contentRevisions.committed(canvas)
        unlandedInk.hold(UnlandedInk.Picture(id: nextUnlandedInkID, version: revision,
            windowRect: bounds, alpha: 1, replacesBase: false,
            contents: .transformedGroup(image: image, canvasSize: bounds.size,
                                        transform: floatView.layer.transform, windows: streams)))
        nextUnlandedInkID += 1
        showOverlays(scratch)
    }

    /// **Puts both overlays above the base where this refresh wants them** — the live stroke's
    /// scratch at its own window rect, and every held picture `unlandedInk` still owns.
    ///
    /// One function rather than two because the two share the base hole below and are the same
    /// question — *what is on screen that the base does not contain* — asked about the stroke under
    /// the pen and the strokes just finished. Both are windowed, both are composited by Core
    /// Animation, and a caller that updated one without the other would leave the hole naming a
    /// window nothing is drawing into.
    ///
    /// Hidden rather than merely emptied so Core Animation skips the layer outright, and
    /// identity-guarded so the overwhelmingly common call — `nil` when it is already nil, once per
    /// layer per SwiftUI pass — is a pointer comparison.
    ///
    /// **A scratch that replaces the base stands in for the layer's picture inside its window, so
    /// the base is punched out under it.** An erase lowers alpha, and Core Animation composites siblings
    /// source-over: left showing through, the layer's own ink would fill the punch straight back in
    /// and the artist would drag the eraser across their line and see nothing happen. The
    /// alternative — punching a canvas-sized copy of the render and showing that instead — is 1 GiB
    /// at 16383² for a stroke a few hundred points long, which is the defect this window closed.
    /// The already drawn scratch, owned by the next display recipe until its composite lands.
    var displaySource: (value: PixelOps.CelDisplay, bounds: CGRect)? {
        guard let scratch, let image = scratchImage, let size = canvasManager?.canvasSize else { return nil }
        if let shown = scratch.renderedCelContent {
            var value = PixelOps.CelDisplay()
            value.drawOverlays = { cg, content in
                shown.draw(into: cg, content: content, canvasSize: size)
                return true
            }
            return (value, shown.footprint.boundingBoxOfPath)
        }
        guard scratch.celContent == nil else { return nil }
        let ink = PixelOps.InkWindow(image: image, rect: scratch.windowRect, canvasSize: size,
            opacity: scratch.replacesBase ? 1 : scratch.opacity, replacesBase: scratch.replacesBase,
            pose: poseSpacePose)
        return (PixelOps.CelDisplay(windows: [ink]), ink.displayedBounds)
    }

    /// Counts a live gesture's picture going back to an older revision of the cel than it showed.
    private func noteShownRevision() {
        guard scratch != nil, vectorCanvas != nil else { return }
        let shown = shownWindowRevision ?? baseDocumentVersion
        if let previous = gestureShownRevision, shown < previous { gestureRegressions += 1 }
        gestureShownRevision = shown
    }

    /// Direct display invalidation, separate from the playback trail and from SwiftUI publishing.
    var onDisplayInkChanged: (() -> Void)?

    private func showOverlays(_ scratch: StrokeScratch?) {
        let shown = scratch?.renderedCelContent
        guard scratch?.celContent == nil || shown != nil else { return }
        defer { onDisplayInkChanged?() }
        var covering: [CGPath] = []
        if timingStroke == nil, let scratch, scratch.replacesBase {
            let local = CGPath(rect: scratch.windowRect, transform: nil)
            covering.append(shown?.footprint ?? poseSpacePose?.mapped(local) ?? local)
        }
        if let heldDerivationHole { covering.append(heldDerivationHole) }
        let baseHole = showHeldInk(covering: covering, heldEdit: heldEditHole)
        // **A timing stroke's trail is drawn by a sibling of this host, never by this view** —
        // KEYFRAMES.md §7 stage 10, and it is the one thing about stage 10 that is not a partition.
        //
        // While the frames flip the canvas is the baked composite and every host is blanked by a
        // `layer.mask`. A mask covers a view's whole subtree, so `scratchView`
        // is inside it: an artist drawing during a take would have watched their pen leave no mark
        // at all. The trail therefore goes to a view that is *not* in any host — see
        // `CanvasView.updateTimingInk`.
        //
        // **Routed there for the whole gesture rather than only while the sandwich is engaged**, so
        // that a take which ends mid-stroke (the scene ran out) does not un-blank the host and leave
        // the same pixels drawn twice — which for a semi-transparent brush is visibly darker ink
        // under the pen than the ink that lands. One rule, one drawer.
        if timingStroke != nil {
            let image = scratch?.image
            onLiveInkChanged?(image, scratch?.windowRect ?? .null,
                              scratch.map { $0.replacesBase ? 1 : $0.opacity } ?? 1)
            if image != nil, onLiveInkChanged != nil, vectorCanvas != nil, vectorScratchRole != .none {
                livePreviewFrames += 1
            }
            if scratchView.image != nil {
                scratchImage = nil
                CanvasInk.show(nil, in: .null, level: 0, on: scratchView)
                scratchView.isHidden = true
            }
            // A timing stroke is never an eraser (`beginTimingTakeIfArmed` refuses one), so the live
            // window never replaces the base — but held ink from an earlier eraser stroke can still
            // be up, and it owns the hole. The same call the ordinary path makes with `liveHole` nil.
            setBaseHole(baseHole)
            return
        }
        let image = shown?.image ?? scratch?.image
        shownWindowRevision = scratch?.replacesBase == true && image != nil ? scratch?.shownRevision : nil
        noteShownRevision()
        if shown != nil {
            if scratchView.superview !== self { insertSubview(scratchView, aboveSubview: poseSpace) }
        } else if scratchView.superview !== poseSpace { poseSpace.addSubview(scratchView) }
        setBaseHole(baseHole)
        // **BRUSH.md §2.11's cap, on the display side.** An `.additive` window holds the stroke's
        // ink at full flow and is shown at the stroke's own opacity, which is exactly what
        // `StrokeScratch.commit` will do to it at lift — so what the artist watches build up under
        // the pen is what lands. The other two roles have already applied the cap inside their own
        // pixels (`.subtractive` punches its captured display; `.replacing` is a full-opacity
        // native display-list render), so those are shown at 1.
        let alpha = (scratch?.replacesBase ?? true) ? 1 : (scratch?.opacity ?? 1)
        if scratchView.alpha != alpha { scratchView.alpha = alpha }
        let level = CanvasInk.level(in: scratchView.superview ?? self)
        guard scratchImage !== image || scratchLevel != level else { return }
        scratchImage = image
        scratchLevel = level
        CanvasInk.show(image, in: scratch.map { shown?.window ?? $0.windowRect } ?? .null, level: level, on: scratchView)
        scratchView.isHidden = image == nil
        if image != nil, scratch != nil, vectorCanvas != nil, vectorScratchRole != .none {
            livePreviewFrames += 1
        }
    }

    /// **Moves the finished stroke's picture from the live overlay to the held one** — the pen-up
    /// half of `UnlandedInk`'s invariant, and RENDER.md §2.13's cost in one place.
    ///
    /// The commit above put this stroke's ink in the display list and invalidated the render, so
    /// the base slot is now a picture the stroke is *not* in; the rasterize that puts it back
    /// happens off the main thread — MEASURED at 14.4 ms on the owner's own Test1 at 4096² and
    /// 27.3 ms at 6000², `StrokeHandoffBench`. Showing nothing for that long is worse than the
    /// freeze it replaces, so the picture stays up. What is *not* kept is the `StrokeScratch`: only
    /// its display image is, which is the bitmap the artist was already looking at.
    ///
    /// Nothing is held for an edit that did not reach this cel's own `VectorCanvas` — an in-between
    /// records a `LocalEdit` and the base there is a derived frame with a version of its own, so
    /// `retire(upTo:)`'s arithmetic does not apply to it and the picture could never be released.
    private func holdUnlandedInk(from scratch: StrokeScratch?, at version: Int) {
        // SCHEDULER rule 2: a replacement window's last render may still be running at pen-up, and
        // drawing it here on main cost 757 ms at 5000² x 5 layers in Debug. Hold the last finished
        // picture now and swap the newest in when it lands; if none has landed yet, the base stays
        // up and the picture is held when the first one does (unless a base has covered it by then).
        // A Mode 1 window's newest coverage is asked for first, so it is pending or already shown.
        scratch?.requestCelContentIfStale()
        if let scratch, scratch.hasPendingRender, let canvas = vectorCanvas, canvas.version == version {
            let revision = contentRevisions.committed(canvas)
            var heldID: Int?
            if let stale = scratch.renderedCelContent {
                heldID = nextUnlandedInkID
                unlandedInk.hold(.init(id: nextUnlandedInkID, version: revision, windowRect: stale.window,
                    replacing: stale.footprint, contents: .image(stale.image)))
                nextUnlandedInkID += 1
                noteInk("held", revision: revision, detail: "cel content, newest render pending")
            } else {
                noteInk("notHeld", revision: revision, detail: "first render pending; held on landing")
            }
            scratch.onRenderLanded = { [weak self, scratch] in
                scratch.onRenderLanded = nil
                guard let self, let latest = scratch.renderedCelContent else { return }
                if let heldID {
                    guard self.unlandedInk.replace(id: heldID, window: latest.window,
                                                   footprint: latest.footprint, image: latest.image) else { return }
                } else {
                    guard self.installedInkRevision < revision, self.vectorCanvas === canvas else { return }
                    self.unlandedInk.hold(.init(id: self.nextUnlandedInkID, version: revision,
                        windowRect: latest.window, replacing: latest.footprint, contents: .image(latest.image)))
                    self.nextUnlandedInkID += 1
                    self.noteInk("held", revision: revision, detail: "cel content, landed after lift")
                }
                self.showOverlays(self.scratch)
            }
            return
        }
        scratch?.settleCelContent()
        guard let scratch, !scratch.windowRect.isNull else {
            noteInk("notHeld", revision: contentRevisions.current, detail: "no scratch window")
            return
        }
        if let shown = scratch.renderedCelContent, let canvas = vectorCanvas, canvas.version == version {
            let revision = contentRevisions.committed(canvas)
            unlandedInk.hold(.init(id: nextUnlandedInkID, version: revision, windowRect: shown.window,
                replacing: shown.footprint, contents: .image(shown.image)))
            nextUnlandedInkID += 1
            noteInk("held", revision: revision, detail: "cel content")
            return
        }
        guard scratch.celContent == nil, let image = scratch.image else {
            noteInk("notHeld", revision: contentRevisions.current,
                    detail: scratch.celContent == nil ? "no scratch image" : "cel content not rendered")
            return
        }
        // Exactly the three fields `showOverlays` reads off a live scratch, so the picture does
        // not change when it changes hands.
        let alpha = scratch.replacesBase ? 1 : scratch.opacity
        holdUnlandedPicture(.image(image), rect: scratch.windowRect, alpha: alpha,
                            replacesBase: scratch.replacesBase, at: version,
                            ink: scratch.replacesBase ? [] : appendedInk())
    }

    /// **The elements this gesture appended to the canvas**, in order — the held picture's `UnlandedInk.Picture.ink`.
    /// Empty unless the canvas now is the list the gesture began on with elements added after it (a paint stroke);
    /// anything else (a cut, a rewrite) is not one run of appended ink.
    private func appendedInk() -> [UUID] {
        guard let before = vectorElementsBeforeSnapshot, let canvas = vectorCanvas else { return [] }
        let now = canvas.elements
        guard now.count > before.count, now.prefix(before.count).lazy.map(\.id).elementsEqual(before.lazy.map(\.id))
        else { return [] }
        return now.dropFirst(before.count).map(\.id)
    }

    /// Holds a committed fill's preview window in the same set as finished stroke and edit
    /// pictures. The vector base lands asynchronously; `refreshDisplay` retires this when its version
    /// arrives, exactly as it does for every other unlanded picture.
    func holdUnlandedWindow(_ contents: UnlandedInk.Picture.Contents, rect: CGRect, at version: Int) {
        guard vectorCanvas != nil, !rect.isNull else { return }
        holdUnlandedPicture(contents, rect: rect, alpha: 1, replacesBase: false, at: version)
        showOverlays(scratch)
    }

    private func holdUnlandedPicture(_ contents: UnlandedInk.Picture.Contents, rect: CGRect, alpha: CGFloat,
                                    replacesBase: Bool, at version: Int, ink: [UUID] = []) {
        guard let canvas = vectorCanvas, canvas.version == version else {
            noteInk("notHeld", revision: contentRevisions.current, detail: "canvas moved past the stroke")
            return
        }
        let revision = contentRevisions.committed(canvas)
        var picture = UnlandedInk.Picture(id: nextUnlandedInkID, version: revision, windowRect: rect, alpha: alpha,
                                          replacesBase: replacesBase, contents: contents)
        picture.ink = ink
        // The document as this picture's ink went into it, so the next change is read against it (`observeDocument`).
        if !ink.isEmpty { observeDocument(canvas) }
        unlandedInk.hold(picture)
        nextUnlandedInkID += 1
        noteInk("held", revision: revision, detail: "picture")
    }

    /// `base` names the picture that took the ink over, for the recorder's handoff line.
    private var installedInkRevision = -1

    /// **Takes the covered pictures off the screen in the turn the base that contains them reaches it** —
    /// the model retires them *and the view that draws them goes with it*, so Core Animation commits the
    /// new base and the removal of the ink together. Retiring the model alone left `heldInkView` up
    /// until some later pass rebuilt it (the thumbnail's, a few hundred ms on), and for that long the
    /// stroke was drawn twice: twice as dark for a translucent brush, then snapping back — the flicker
    /// the owner saw on a lift (`InkContinuityUITests`).
    private func retireUnlandedInk(coveredByRevision revision: Int?, base: String) {
        if let revision { installedInkRevision = max(installedInkRevision, revision) }
        guard let revision, !unlandedInk.isEmpty else { return }
        let before = unlandedInk.pictures.count
        unlandedInk.retire(upTo: revision)
        guard unlandedInk.pictures.count != before else { return }
        noteInk("retired", revision: revision, detail: base)
        showOverlays(scratch)
    }

    /// Drops every held picture — `UnlandedInk.removeAll`'s four cases — and says which one.
    private func dropUnlandedInk(_ reason: String) {
        guard !unlandedInk.isEmpty else { return }
        unlandedInk.removeAll()
        noteInk("dropped", revision: contentRevisions.current, detail: reason)
    }

    /// The recorder's line for one step of the lift-to-base handoff (`ActionRecorder.inkHandoff`).
    private func noteInk(_ step: String, revision: Int, detail: String) {
        ActionRecorder.ifRecording {
            $0.inkHandoff(step, layer: layerID, revision: revision, held: unlandedInk.pictures.count, detail: detail)
        }
    }

    /// Rebuilds views only when pictures change; a moved live replacement updates their clipping
    /// without replacing their image/surface storage. The common empty case allocates no plan.
    private func showHeldInk(covering: [CGPath], heldEdit: CGPath?) -> CGPath? {
        let covering = covering + (heldEdit.map { [$0] } ?? [])
        if unlandedInk.isEmpty, heldInkIDsOnScreen.isEmpty, covering.isEmpty {
            heldInkCoveringPaths = []
            heldInkBaseHole = nil
            punchHeldEdit(nil)
            return nil
        }
        let shown = unlandedInkInDocument()
        let ids = shown.pictures.map(\.id)
        let level = CanvasInk.level(in: heldInkView)
        let picturesChanged = ids != heldInkIDsOnScreen || contentPlacement != heldInkPlacement
            || level != heldInkLevel
        guard picturesChanged || covering != heldInkCoveringPaths else { return heldInkBaseHole }
        let plan = shown.displayPlan(placement: contentPlacement, coveringPaths: Array(covering.dropLast(heldEdit == nil ? 0 : 1)),
                                           heldEdit: heldEdit)
        punchHeldEdit(plan.heldEditHole)
        heldInkIDsOnScreen = ids
        heldInkCoveringPaths = covering
        heldInkPlacement = contentPlacement
        heldInkLevel = level
        heldInkBaseHole = plan.baseHole
        if picturesChanged {
            // The views going are taken down after the new ones are made: a picture they show is then
            // still found by its image, and shown from the same tiles rather than boxed again (`CanvasInk`).
            let going = heldInkView.subviews
            defer { for subview in going { subview.removeFromSuperview() } }
            for visible in plan.pictures {
                let picture = visible.picture
                let size = vectorCanvas?.size ?? raster?.size ?? bounds.size
                let view = picture.makeCanvasView(size: size, placement: contentPlacement, level: level)
                heldInkView.addSubview(view)
            }
        }
        for (visible, view) in zip(plan.pictures, heldInkView.subviews) { visible.applyClip(to: view) }
        heldInkView.isHidden = shown.isEmpty
        return plan.baseHole
    }

    /// The held pictures whose ink the canvas holds now (`UnlandedInk.inDocument`). The canvas's ids are read once
    /// per canvas version, and only while a held picture knows its ink.
    private func unlandedInkInDocument() -> UnlandedInk {
        guard let canvas = vectorCanvas, unlandedInk.pictures.contains(where: { !$0.ink.isEmpty }) else { return unlandedInk }
        observeDocument(canvas)
        let ids = documentIDs?.ids ?? []
        return unlandedInk.inDocument { ids.contains($0) }
    }

    /// **The canvas's ids at its version now, and what changed since the last read** — told to the held set
    /// (`UnlandedInk.documentChanged`), so ink an edit rewrote under new ids keeps its picture until a base lands.
    private func observeDocument(_ canvas: VectorCanvas) {
        guard documentIDs?.canvas !== canvas || documentIDs?.version != canvas.version else { return }
        let ids = Set(canvas.elements.lazy.map(\.id))
        if let before = documentIDs, before.canvas === canvas {
            unlandedInk.documentChanged(departed: before.ids.subtracting(ids), arrived: ids.subtracting(before.ids))
        }
        documentIDs = (canvas, canvas.version, ids)
    }

    /// The canvas's element ids at one version, for `unlandedInkInDocument`.
    private var documentIDs: (canvas: VectorCanvas, version: Int, ids: Set<UUID>)?

    // MARK: The picture an ink-only host draws over

    /// **What a picture of this layer made now holds** — the live pair's mint asks, for a host whose leaf is in its
    /// picture (`LivePairCut.inkOnlyLayerIDs`). Nil off a vector canvas.
    func pictureBasis() -> UnlandedInk.Basis<VectorElement>? {
        guard let canvas = vectorCanvas else { return nil }
        return UnlandedInk.Basis(canvas: ObjectIdentifier(canvas), revision: contentRevisions.committed(canvas),
                                 elements: canvas.elements)
    }

    /// **A picture holding `basis` of this layer is on screen**, in this turn: the held ink it contains comes down
    /// with it, as it does when a base lands (`retireUnlandedInk`). Only while this host draws over that picture.
    func pictureLanded(holding basis: UnlandedInk.Basis<VectorElement>) {
        guard inkIsOnlyAMask, let canvas = vectorCanvas, basis.canvas == ObjectIdentifier(canvas) else { return }
        retireUnlandedInk(coveredByRevision: basis.revision, base: "live pair")
    }

    /// **Whether every change to this layer since a picture holding `basis` is ink this host draws** — then that
    /// picture with the held ink is the layer, and the live pair needs no new picture for it (`UnlandedInk
    /// .isTheWholeChange`).
    func heldInkIsTheWholeChange(since basis: UnlandedInk.Basis<VectorElement>) -> Bool {
        guard inkIsOnlyAMask, let canvas = vectorCanvas, basis.canvas == ObjectIdentifier(canvas) else { return false }
        return unlandedInk.isTheWholeChange(to: canvas.elements, since: basis)
    }

    /// **What is newer than the held edit's picture shows through it**: the live eraser window, and an eraser stroke
    /// drawn while a Liquify lift computes (owner, Dec 6), are cut out of the Liquify's picture as they are out of the
    /// base — each draws the removal over its own backdrop, which is that picture.
    private func punchHeldEdit(_ hole: CGPath?) {
        guard let surface = heldEditSurface else { return }
        guard let hole else {
            if surface.layer.mask != nil { surface.layer.mask = nil }
            return
        }
        // The surface's layer is placed at its window's origin and scaled to it (`WindowSurfaceView.present`); its mask
        // is in that layer's own space.
        let layer = surface.layer
        let toLocal = CGAffineTransform(translationX: -layer.position.x, y: -layer.position.y)
            .concatenating(layer.affineTransform().inverted())
        let path = CGMutablePath()
        path.addRect(layer.bounds)
        path.addPath(hole, transform: toLocal)
        let mask = (layer.mask as? CAShapeLayer) ?? {
            let created = CAShapeLayer()
            created.fillRule = .evenOdd
            created.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
            layer.mask = created
            return created
        }()
        mask.frame = layer.bounds
        mask.path = path
    }

    /// Cuts the union of live and held replacement windows out of the base. The union is already
    /// normalized, so overlapping windows cannot cancel each other under the even-odd fill rule.
    ///
    /// **The window's edge is a seam and it is a sub-pixel one.** The base is masked to fractional
    /// alpha along a boundary the window then draws over at full alpha, so semi-transparent ink can
    /// read a shade darker on the one screen pixel where they meet, at zoom levels that do not put
    /// the boundary on a pixel edge. It is the same class of difference the two sibling layers
    /// already accept under minification (see `scratchView`), it lives in the growth margin rather
    /// than under the eraser, and it is gone at lift.
    private func setBaseHole(_ hole: CGPath?) {
        // Both base tiers use the same shown-space hole, mapped back at their own image slot.
        onBaseHoleChanged?(hole)
        guard let hole else {
            // Guarded because this runs once per layer per SwiftUI pass with nothing to punch, and
            // assigning a layer property is not free even when the value does not change.
            if imageView.layer.mask != nil { imageView.layer.mask = nil }
            return
        }
        let canvas = CGRect(origin: .zero, size: vectorCanvas?.size ?? raster?.size ?? bounds.size)
        let path = CGMutablePath()
        path.addRect(canvas)
        // Vector base images are already in shown space. Raster base images still live at rest,
        // so their mask reads the same shown hole through the inverse of their actual placement.
        let inverse = vectorCanvas == nil ? poseSpacePose?.inverse : nil
        path.addPath(inverse?.mapped(hole) ?? hole)
        let mask = (imageView.layer.mask as? CAShapeLayer) ?? {
            let created = CAShapeLayer()
            created.fillRule = .evenOdd
            // No implicit animation: the hole must be under the eraser, not chasing it.
            created.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
            imageView.layer.mask = created
            return created
        }()
        mask.frame = canvas
        mask.path = path
    }

    private func beginLiquifyGesture(_ touch: UITouch) {
        guard let prepared = prepareStroke(canvasManager?.currentFrame ?? 0), prepared.settle() else { return }
        prepared.begin()
        strokeSeed = DabRandom.freshSeed()
        liveWalk = BrushStamper.LiveWalk(seed: strokeSeed)
        lastSampleTime = nil
        _ = liquifyCollector.drain()
        beginGesture(inCanvasPoints: false, at: touch.location(in: self))
        guard let manager = canvasManager, let layerID,
              let session = manager.beginLiquify(layerID: layerID, profile: profile,
                  size: gestureBrushSize, seed: strokeSeed, screen: liquifyScreen()) else {
            endGesture(); onStrokeCancelled?(); return
        }
        liquifySession = session
        livePreviewFrames = 0
        liquifyTouchDownAt = CACurrentMediaTime()
        liquifyShownMs = []
        LiquifyTouchDownClock.record(-1)
        gestureRingDiameter = 0
        let input = StrokeInput(touch: touch, in: poseSpace)
        appendLiquifySample(liveSample(input, at: input.position))
    }

    private func moveLiquifyGesture(_ touch: UITouch, _ event: UIEvent) {
        for touch in event.coalescedTouches(for: touch) ?? [touch] {
            let input = StrokeInput(touch: touch, in: poseSpace)
            appendLiquifySample(liveSample(input, at: input.position))
        }
    }

    /// **What the artist sees at touch-down** — the window's bounds in canvas points and how many screen pixels a
    /// canvas point covers, read from the machine (LIQUIFY.md §3 rule 6). Nil off screen.
    private func liquifyScreen() -> (visible: CGRect, pixelsPerPoint: CGFloat)? {
        guard let window else { return nil }
        let origin = convert(CGPoint.zero, to: nil), unit = convert(CGPoint(x: 1, y: 0), to: nil)
        return (convert(window.bounds, from: nil),
                hypot(unit.x - origin.x, unit.y - origin.y) * window.screen.scale)
    }

    private func appendLiquifySample(_ sample: VectorSample) {
        guard var session = liquifySession else { return }
        updateNibRing(at: sample.point, pressure: sample.pressure)
        session.samples.append(sample)
        liveWalk.stamp(to: sample, into: liquifyCollector, brush: profile.preset,
                       color: .white, brushSize: gestureBrushSize)
        updateLiquifyWindow(&session)
        canvasManager?.holdLiquify(&session)
        liquifySession = session
    }

    private func updateLiquifyWindow(_ session: inout LiquifySession) {
        session.include(liquifyCollector.drain())
    }

    private func finishLiquifyGesture(_ touch: UITouch?) {
        if let touch {
            let input = StrokeInput(touch: touch, in: poseSpace)
            appendLiquifySample(liveSample(input, at: input.position))
        }
        guard var session = liquifySession else { return }
        liveWalk.finish(into: liquifyCollector, brush: profile.preset, color: .white, brushSize: gestureBrushSize)
        updateLiquifyWindow(&session)
        canvasManager?.holdLiquify(&session)
        liquifySession = nil
        canvasManager?.commitLiquify(session)
        Self.lastVectorGestureTrace = "liquify,\(livePreviewFrames),0,0,\(Int(gestureRingDiameter.rounded()))"
        Self.lastLiquifyCadence = liquifyShownMs.map(String.init).joined(separator: ",")
            + "/\(Int(((CACurrentMediaTime() - liquifyTouchDownAt) * 1000).rounded()))/\(LiquifyTouchDownClock.last):\(LiquifyTouchDownClock.route):\(LiquifyTouchDownClock.firstTick)"
        updateNibRing(at: nil)
        endGesture(); refreshDisplay(); onStrokeEnded?()
    }

    private func handleBegin(_ touch: UITouch) {
        if beginGuideIfArmed(touch) { return }
        if strokeTool == .liquify { beginLiquifyGesture(touch); return }
        // Prepare against the frame playback will enter, without changing the recorder. Only an
        // admitted touch starts the take; playback must still precede the begin action's cel spawn
        // so a take rewinding from the end creates its cel on the frame the artist will draw.
        let timing = timingTakeStart()
        guard let prepared = prepareStroke(timing?.frame ?? canvasManager?.currentFrame ?? 0),
              prepared.settle() else { return }
        let timingCelsBefore = beginTimingTakeIfArmed(timing)
        prepared.begin()
        // Only the brush's ink is watched: the eraser's own path is meant to lose what it crosses (see the probe).
        if strokeTool == .brush { InkContinuityProbe.strokeBegan(at: touch.location(in: nil), in: window) }
        // BRUSH.md §4: the field exists from the first dab, so what the pen lays down and what the
        // stored stroke replays are drawn from the same randomness.
        strokeSeed = DabRandom.freshSeed()
        liveWalk = BrushStamper.LiveWalk(seed: strokeSeed)
        // The interval clock belongs to the gesture, not to the app: a stale reading would hand the
        // first segment of this stroke the pause since the *previous* one, and `velocity` would read
        // it as a dead stop. Reset here rather than in either tier's own begin, because both walks
        // measure Δt off it now.
        lastSampleTime = nil
        if vectorCanvas != nil {
            beginVectorStroke(touch, timingCelsBefore: timingCelsBefore, liftBackdrop: prepared.rasterBackdrop); return
        }
        // **A take was started and this gesture cannot contribute to it**, which is reachable only
        // when the cel spawn above failed on a vector layer. The flag is set at the arm because
        // the prepared begin action reads it — `startShapeDetection` declines while a timing stroke is live —
        // so it is set before there is a `TimingStroke` to prove it, and it must not outlive the one
        // touch that could have made one. A latch nobody clears is the failure `endTimingStroke`
        // exists to describe, reached before the state it clears was ever built.
        if timingCelsBefore != nil { canvasManager?.timingStrokeIsLive = false }
        guard let raster else { return }
        shapeFollowingTouch = false
        // The eraser's window needs the cel's own pixels to *show* the removal against and to decide
        // whether there is anything to remove; a paint stroke's holds its own ink and nothing else.
        // The backdrop is the already-resident render, never a second one, and **nil** for a tier
        // with no bitmap — `renderToUIImage()` would answer with the shared 1×1, which is the right
        // thing to draw and the wrong thing to seed a window from, and an erase over nothing has
        // nothing to take away anyway. While a Liquify lift computes it is the live picture the stroke
        // will land on (`CanvasView`'s `eraserBackdrop`).
        // BRUSH.md §2.11: the window is this stroke's own, and the stroke's opacity is the cap it
        // merges under rather than something each dab carries. An eraser's window holds removal
        // *coverage* (`.subtractive`); a brush's holds ink.
        let backdropPicture = prepared.rasterBackdrop
        let scratch = StrokeScratch(canvasSize: raster.size,
                                    role: strokeTool == .eraser ? .subtractive(backdrop: backdropPicture)
                                                   : .additive,
                                    opacity: CGFloat(profile.opacity),
                                    blendMode: strokeTool == .eraser ? .normal : profile.preset.stroke.blendMode.cgBlendMode,
                                    // BRUSH.md §2.25 — the live walk is ungrouped, so the paper is
                                    // the scratch's and is applied where the window merges.
                                    texture: profile.preset.texture, residency: raster.residency)
        self.scratch = scratch
        beginGesture(inCanvasPoints: false, at: touch.location(in: self))
        let input = StrokeInput(touch: touch, in: poseSpace)
        stabilizer.reset(to: input.position)
        stampPath(to: liveSample(input, at: input.position), into: scratch)
        refreshDisplay()
    }

    private func handleMove(_ touch: UITouch, _ event: UIEvent) {
        if liveGuide != nil { moveGuide(touch, event); return }
        InkContinuityProbe.strokeMoved(to: touch.location(in: nil))
        if liquifySession != nil { moveLiquifyGesture(touch, event); return }
        if vectorCanvas != nil {
            if shapeFollowingTouch {
                // Shape detected on a vector layer; just forward positions to `onStrokeMoved`.
                for sample in event.coalescedTouches(for: touch) ?? [touch] {
                    let input = StrokeInput(touch: sample, in: self)
                    onStrokeMoved?(VectorSample(x: input.position.x, y: input.position.y, pressure: input.pressure), input.timestamp)
                }
                return
            }
            moveVectorStroke(touch, event); return
        }
        // Reverted by smart-shape detection: don't stamp, but still fan out to `onStrokeMoved`.
        if shapeFollowingTouch {
            for sample in event.coalescedTouches(for: touch) ?? [touch] {
                let input = StrokeInput(touch: sample, in: self)
                onStrokeMoved?(VectorSample(x: input.position.x, y: input.position.y, pressure: input.pressure), input.timestamp)
            }
            return
        }
        guard let scratch else { return }
        for sample in event.coalescedTouches(for: touch) ?? [touch] {
            let input = StrokeInput(touch: sample, in: poseSpace)
            let smoothed = stabilizer.update(rawPoint: input.position)
            stampPath(to: liveSample(input, at: smoothed), into: scratch)
            // Canvas points, not the layer's: a smart shape is detected and shown on the canvas.
            let shown = StrokeInput(touch: sample, in: self)
            onStrokeMoved?(VectorSample(x: shown.position.x, y: shown.position.y, pressure: shown.pressure), shown.timestamp)
        }
        refreshDisplay()
    }

    private func handleEnd(_ touch: UITouch) {
        if liveGuide != nil { endGuide(touch); return }
        if liquifySession != nil { finishLiquifyGesture(touch); return }
        InkContinuityProbe.strokeLifting()
        if vectorCanvas != nil { endVectorStroke(touch); return }
        // Shape detected and reverted: skip stroke-end bookkeeping, just notify the coordinator.
        if shapeFollowingTouch {
            shapeFollowingTouch = false
            onStrokeEnded?()
            return
        }
        let input = StrokeInput(touch: touch, in: poseSpace)
        commitRasterStroke(finalSample: liveSample(input, at: input.position))
    }

    /// Bakes the stroke into the layer and registers its undo step. **Split out of `handleEnd` so
    /// that a stroke which never reaches its lift can still be committed** — see `handleInterrupted`.
    ///
    /// - Parameter finalSample: the raw lift point, or nil when there was no lift. When present it is
    ///   stamped through bypassing the stabilizer, so a lagging trailing point doesn't drop the last
    ///   segment — e.g. leaving gaps at a traced square's corners that a bucket fill would leak
    ///   through. When absent, the stroke simply ends at the last sample that arrived, which is the
    ///   honest answer: nothing here can recover samples UIKit never delivered.
    private func commitRasterStroke(finalSample: VectorSample?) {
        guard let raster, let scratch else { return }
        if let finalSample {
            stampPath(to: finalSample, into: scratch)
        }
        // A tap's one dab — `LiveWalk.finish`.
        liveWalk.finish(into: scratch, brush: profile.preset, color: brushColor, brushSize: gestureBrushSize)
        if let clipPath = gestureClipPath {
            // Drop what the stroke put outside the selection before it reaches the cel, so undo/redo
            // only ever sees the already-clipped result — in the scratch's own window, since the
            // clip cannot reach anything the stroke did not touch.
            scratch.clip(to: clipPath)
        }
        let tool = strokeTool
        // **A stroke drawn while a Liquify lift computes lands after it** (owner, Dec 6: drawn at once, never refused):
        // its picture stays up and it is written, into the cel it was drawn on, once the lift has landed — so the
        // Liquify is one undo step and this stroke the next. Main never waits (`CanvasManager.landAfterLiquify`). A raster
        // Move's set-down is held the same way.
        if let manager = canvasManager, manager.heldLiquify?.lifting == true || manager.moveSetDown != nil, let layerID,
           let layer = manager.layers.firstIndex(where: { $0.id == layerID }),
           let cel = manager.displayedCelIndex(inLayer: layer, atFrame: manager.currentFrame) {
            let celID = manager.layers[layer].cels[cel].id
            let held = holdWaitingStroke(scratch)
            waitingStrokes += 1
            let landing: () -> Void = { [weak self, weak manager] in
                guard let self else { return }
                self.waitingStrokes -= 1
                if let held { self.unlandedInk.remove(id: held) }
                if let target = manager?.layers.first(where: { $0.id == layerID })?.cels
                    .first(where: { $0.id == celID })?.raster {
                    self.landRasterStroke(scratch, into: target, tool: tool)
                }
                self.refreshDisplay()
                self.showOverlays(self.scratch)
                // The stroke's lift, for the canvas: once nothing else this view drew is live or waiting.
                if self.scratch == nil, self.waitingStrokes == 0 { self.onStrokeEnded?() }
            }
            // A raster Move's set-down is the same case (`CanvasManager.landAfterMoveSetDown`): the piece lands first.
            _ = manager.landAfterLiquify(landing) || manager.landAfterMoveSetDown(landing)
            endScratch()
            refreshDisplay()
            return
        }
        let landed = landRasterStroke(scratch, into: raster, tool: tool)
        endScratch()
        refreshDisplay()
        if landed { onStrokeEnded?() } else { onStrokeCancelled?() }
    }

    /// Strokes this view drew that wait for a Liquify lift to land before they do (`commitRasterStroke`).
    private var waitingStrokes = 0

    /// **A finished stroke's picture, held on screen until the stroke is written** — `unlandedInk`, which retires it
    /// by id when it lands (`UnlandedInk.Picture.landsByID`), never by a base: the base the Liquify lift installs
    /// beneath it does not contain it.
    private func holdWaitingStroke(_ scratch: StrokeScratch) -> Int? {
        guard let image = scratch.image, !scratch.windowRect.isNull else { return nil }
        let id = nextUnlandedInkID
        nextUnlandedInkID += 1
        unlandedInk.hold(UnlandedInk.Picture(id: id, version: UnlandedInk.Picture.landsByID,
                                             windowRect: scratch.windowRect,
                                             alpha: scratch.replacesBase ? 1 : scratch.opacity,
                                             replacesBase: scratch.replacesBase, contents: .image(image)))
        noteInk("held", revision: contentRevisions.current, detail: "stroke waiting for the Liquify lift")
        return id
    }

    /// **Writes a finished raster stroke into `raster` and registers its undo step** — the stroke's window over the
    /// pixels there now. True when it landed or had nothing to land; false when the cel's pixels could not be read
    /// (the notice is raised). Touches neither the live scratch nor the display.
    @discardableResult
    private func landRasterStroke(_ scratch: StrokeScratch, into raster: RasterLayerTexture, tool: StrokeTool) -> Bool {
        let beforeCount = raster.strokeCount
        // The rect the stroke touched, outset by a pixel so fractional dab edges aren't lost, and
        // read from the *scratch* — the cel's own dirty rect stays empty because no dab was ever
        // stamped into it. Clamped here rather than inside the crop, because this same rect is the
        // patches' origin when undo puts them back, and an off-edge stroke would restore offset.
        let dirty = scratch.dirtyRect?.insetBy(dx: -1, dy: -1).integral
            .intersection(CGRect(origin: .zero, size: raster.size))
        guard let dirty, dirty.width >= 1, dirty.height >= 1 else { return true }
        if tool == .eraser, !raster.hasContent { return true }
        let before: RasterSource
        let after: RasterSource
        do {
            guard let patch = try raster.copiedPatch(in: dirty).get() else { return true }
            before = patch
            after = try scratch.preparedPatch(over: before, in: dirty).get()
            let image = try after.resolveImage().get()
            try raster.restore(patch: image, at: dirty.origin).get()
        } catch {
            canvasManager?.raise(.drawingSourceUnavailable)
            return false
        }
        raster.setStrokeCount(beforeCount + 1)
        registerRasterUndo(raster: raster, in: dirty, before: before, after: after,
                           fromCount: beforeCount, toCount: raster.strokeCount, tool: tool)
        return true
    }

    /// The one entry point for "this stroke is not going to reach its lift", routed by *why*.
    ///
    /// **`StrokeGiveUp.inkSurvives` is the whole decision and it lives on the enum**, not here, so
    /// that a third reason added later cannot inherit an answer — the `switch` behind it is
    /// exhaustive with no `default:`, in `Tool.paintsOnCanvas`'s image. This function is the wiring.
    private func handleGiveUp(_ reason: StrokeGiveUp) {
        // A guide lands only at its lift: one that never lifts is dropped, whatever the reason (it is not
        // ink, and it is two seconds to redraw).
        if liveGuide != nil { dropGuide(); return }
        if reason.inkSurvives { handleInterrupted() } else { handleCancel() }
    }

    // MARK: - Guides (INTERPOLATION_V2 §12 R4)

    /// **Guide capture.** In interpolate mode with the bar's Guide toggle lit, a drag on the current
    /// layer's canvas draws a guide instead of ink, timestamped because the pen's speed is the easing.
    /// Asked before anything that would spawn a cel or open a stroke: a guide is not a drawing.
    private func beginGuideIfArmed(_ touch: UITouch) -> Bool {
        guard let manager = canvasManager, manager.isInterpolateMode, manager.isDrawingGuide,
              manager.layers.indices.contains(manager.currentLayerIndex),
              manager.layers[manager.currentLayerIndex].id == layerID else { return false }
        let input = StrokeInput(touch: touch, in: self)
        liveGuide = ([input.position], [CGFloat(input.timestamp)])
        onLiveGuide?([input.position])
        return true
    }

    private func moveGuide(_ touch: UITouch, _ event: UIEvent) {
        guard var guide = liveGuide else { return }
        for sample in event.coalescedTouches(for: touch) ?? [touch] {
            let input = StrokeInput(touch: sample, in: self)
            guide.points.append(input.position)
            guide.times.append(CGFloat(input.timestamp))
        }
        liveGuide = guide
        onLiveGuide?(guide.points)
    }

    private func endGuide(_ touch: UITouch) {
        guard var guide = liveGuide else { return }
        let input = StrokeInput(touch: touch, in: self)
        if input.position != guide.points.last {
            guide.points.append(input.position)
            guide.times.append(CGFloat(input.timestamp))
        }
        dropGuide()
        canvasManager?.recordGuide(points: guide.points, times: guide.times)
    }

    private func dropGuide() {
        liveGuide = nil
        onLiveGuide?([])
    }

    /// The sequence stopped reaching this view without ever lifting — a presentation torn down over
    /// the canvas, the app going to the background, the system taking the touch. **Commit what was
    /// painted**, with an undo step, exactly as a lift would have.
    ///
    /// This is the artist-facing half of the 2026-08-18 report. Before it, a stroke interrupted this
    /// way was left painted into the live buffer but never baked: visible, un-undoable, and destroyed
    /// the moment the next touch landed and took `handleCancel` below. "The stroke goes for only a
    /// certain amount and then stops responding... when the user then starts another stroke, the
    /// first stroke disappears" is that sentence, in the owner's words.
    ///
    /// The stroke is shorter than the artist intended, and nothing here can fix that — the samples
    /// were never delivered. A short stroke they can undo, or draw over, is the best answer available.
    private func handleInterrupted() {
        if liquifySession != nil { finishLiquifyGesture(nil); return }
        if shapeFollowingTouch {
            // Already reverted when the shape was detected; the shape itself is what survives, and
            // a lift is how it reaches its adjustable state.
            shapeFollowingTouch = false
            onStrokeEnded?()
            return
        }
        if vectorCanvas != nil { commitVectorStroke(finalSample: nil); return }
        commitRasterStroke(finalSample: nil)
    }

    /// Rolls the abandoned stroke back to where the canvas was before it started. Nothing is
    /// committed and no undo step is registered — as far as the document is concerned this stroke
    /// never happened.
    ///
    /// **Reached only for `StrokeGiveUp.handedOver` now**, which is the case it was always written
    /// for: a second finger landed and the canvas transform is taking the sequence, so the dab or two
    /// already down is an artefact of how that gesture starts rather than a mark anyone drew. It used
    /// to be reached for every abandonment, including the interruptions `handleInterrupted` above now
    /// takes, and that is how a stroke the artist drew on purpose came to vanish when they started
    /// the next one.
    private func handleCancel() {
        if let session = liquifySession {
            liquifySession = nil; _ = liquifyCollector.drain(); updateNibRing(at: nil)
            canvasManager?.cancelLiquify(session); endGesture(); onStrokeCancelled?(); return
        }
        if shapeFollowingTouch {
            // Already reverted when the shape was detected; hand off as a normal lift does.
            shapeFollowingTouch = false
            onStrokeEnded?()
            return
        }
        // KEYFRAMES.md §7 stage 10: nothing of a timing gesture has been committed to any canvas —
        // the runs are recorded and spent at pen-up — so the only trace is a block the take may have
        // spawned for it, and putting that back is the whole rollback.
        cancelTimingStroke()
        if let vectorCanvas {
            // Mode 3 commits during the drag, so it can already have changed the document by the
            // time the second finger lands. Roll the display list back to the touch-down snapshot —
            // every cel's, under the universal eraser, whose sessions hold every snapshot.
            if !universalCutSessions.isEmpty {
                canvasManager?.cancelUniversalIntersectionCut(universalCutSessions)
                universalCutSessions = []
            } else if vectorContentChanged, let before = vectorElementsBeforeSnapshot {
                // The same rollback an undo of this gesture would perform, so it is bounded the same
                // way: `vectorGestureDamage` is exactly what the cuts already made declared.
                vectorCanvas.restoreElements(before, changedInk: vectorGestureDamage)
            }
            gestureIsUniversal = false
            currentVectorSamples = []
            vectorElementsBeforeSnapshot = nil
            vectorContentChanged = false
            // A local edit is only recorded at lift, which a cancel never reaches.
            inBetweenCelID = nil
        }
        // Dropping the scratch *is* the rollback on both tiers: the cel's pixels were never
        // touched. No `endStroke()` either — that would count a stroke being thrown away.
        endScratch()
        refreshDisplay()
        onStrokeCancelled?()
    }

    /// Registers one step on the global `CanvasManager.history`, storing only the region the stroke
    /// touched rather than two whole-canvas images — on a 4000×4000 canvas that used to cost
    /// ~128 MB per stroke against a 300 MB budget, i.e. two undoable strokes total. Patches replace
    /// pixels via `.copy` blend, not composite, since undo must be able to remove ink.
    ///
    /// **There is no whole-image fallback, and none is missing.** Both patches are cropped from the
    /// cel around a rect the scratch always has once a dab has landed, and a stroke with no dirty
    /// rect drew nothing and has nothing to undo.
    ///
    /// Labelled `.erase` rather than `.brushStroke` while erasing, matching the vector path's own
    /// `registerVectorUndo` — both are the same drag gesture through `BrushStamper`, so the raster
    /// side undoing an erase and reporting "brush stroke" would be exactly the label mismatch
    /// `HistoryActionLabel`'s doc warns a `String` parameter can't catch.
    private func registerRasterUndo(raster: RasterLayerTexture, in rect: CGRect,
                                    before: RasterSource, after: RasterSource,
                                    fromCount: Int, toCount: Int, tool: StrokeTool) {
        let origin = rect.origin
        var preparedUndo: Result<RasterSource?, RasterResidency.Failure>?
        var preparedRedo: Result<RasterSource?, RasterResidency.Failure>?
        canvasManager?.recordUndo(label: tool == .eraser ? .erase : .brushStroke, spillables: [before, after],
            prepareUndo: { [weak self] in
                let result = raster.replacingPatch(with: before, at: origin)
                preparedUndo = result
                switch result {
                case .success: return true
                case .failure: self?.canvasManager?.raise(.drawingSourceUnavailable); return false
                }
            }, prepareRedo: { [weak self] in
                let result = raster.replacingPatch(with: after, at: origin)
                preparedRedo = result
                switch result {
                case .success: return true
                case .failure: self?.canvasManager?.raise(.drawingSourceUnavailable); return false
                }
            }, undo: { [weak self] in
            guard case .some(.success(let source)) = preparedUndo else {
                preconditionFailure("Raster undo requires successful source admission")
            }
            raster.reset(toSource: source, strokeCount: fromCount)
            preparedUndo = nil
            self?.refreshDisplay()
            self?.onStrokeEnded?()
        }, redo: { [weak self] in
            guard case .some(.success(let source)) = preparedRedo else {
                preconditionFailure("Raster redo requires successful source admission")
            }
            raster.reset(toSource: source, strokeCount: toCount)
            preparedRedo = nil
            self?.refreshDisplay()
            self?.onStrokeEnded?()
        })
    }

    /// Lays down stamps from the previous sample up to `sample` into `target` — `liveWalk`, the
    /// engine's own walk, so live drawing and the vector replay are compared against the real thing.
    private func stampPath(to sample: VectorSample, into target: DabTarget) {
        liveWalk.stamp(to: sample, into: target, brush: profile.preset, color: brushColor, brushSize: gestureBrushSize)
    }

    /// One `StrokeInput` as a stored-shape sample, with its interval taken off the shared clock.
    /// The one place a live reading becomes a `VectorSample` for the raster tier, mirroring what
    /// `recordVectorSample` does for the vector one.
    private func liveSample(_ input: StrokeInput, at point: CGPoint) -> VectorSample {
        let seconds = lastSampleTime.map { input.timestamp - $0 } ?? 0
        lastSampleTime = input.timestamp
        return input.sample(at: point, secondsSincePrevious: seconds)
    }

    // MARK: - The timing recorder — KEYFRAMES.md §7, stage 10

    /// Everything one timing stroke needs that an ordinary stroke does not — non-nil for exactly as
    /// long as the pen is down on a take.
    ///
    /// **The runs are recorded and not committed**, which is the whole cost model of this feature:
    /// see `TimingStrokeCut`. What is kept per run is only what the commit at pen-up cannot recover
    /// afterwards — which canvas it belongs to, that canvas's display list as it was, and the random
    /// seed the live walk drew it with.
    private struct TimingStroke {
        let layerID: UUID
        let target: KeyframeTarget
        /// The layer's blocks as the pen landed, so one undo press takes back the blocks the take
        /// had to make as well as the ink. Captured *before* the prepared begin action spawns one.
        let celsBefore: [Cel]
        /// Ascending indices into `currentVectorSamples`; each is shared by the run it ends and the
        /// run it begins. `TimingStrokeCut.split` is what spends them.
        var boundaries: [Int] = []
        /// One per run slot — `canvases.count == boundaries.count + 1` always, because a boundary is
        /// only recorded together with the canvas it opens.
        var canvases: [VectorCanvas]
        /// The cel each run's canvas belongs to, by id — what a thumbnail is asked for by, and what
        /// the ordinary stroke-end path only ever asks for the cel under the playhead.
        var celIDs: [UUID]
        /// Each run's canvas's elements before this gesture touched it.
        var befores: [[VectorElement]]
        /// The seed the live walk used for each run, so the stored stroke replays the field the
        /// artist watched — BRUSH.md §4, applied per run because each run is its own stroke.
        var seeds: [UInt64]
        /// The pose each run's frame shows the layer through (`CanvasManager.inkPose`), read when the
        /// run opens. A take is drawn in canvas points across frames a keyed pose may move the layer
        /// between, so each run is pulled back through its own frame's pose as it is committed.
        var poses: [PoseMap?]
    }

    private var timingStroke: TimingStroke?

    /// **Where a timing stroke's live trail is drawn** — the picture, its window in canvas points,
    /// and the alpha to show it at, or `(nil, .null, 1)` for "nothing".
    ///
    /// Called only while a timing stroke is live, and always at least once as one ends, so the view
    /// on the other end never has to guess. See `showOverlays` for why the trail cannot live in this
    /// host at all, and `CanvasView.updateTimingInk` for what receives it.
    var onLiveInkChanged: ((UIImage?, CGRect, CGFloat) -> Void)?

    /// **Starts a take if the recorder is armed and this landing can contribute ink** — §5.1 step 1,
    /// the third surface.
    ///
    /// **`isRecordable` is passed rather than filtered on**, which is §5.1's own instruction and is
    /// what stops the eraser and the raster tier failing silently: an artist who arms the recorder
    /// and puts the pen on a raster layer gets the refusal's sentence and keeps the arm, instead of
    /// drawing an ordinary stroke and wondering why nothing was recorded. The gate is only crossed at
    /// all when the recorder is armed or already running, so nothing an unarmed artist does reaches
    /// this.
    ///
    /// - Returns: the active layer's blocks as they are right now when a take is running on this
    ///   layer, or nil when this is an ordinary stroke.
    private typealias TimingTakeStart = (target: KeyframeTarget, isRecordable: Bool, frame: Int)

    /// Plan the frame before any arm, clock, undo bracket or ink-touch mutation. The same playback
    /// entry rule used by `startRecording` chooses which frozen mask the admitted stroke needs.
    private func timingTakeStart() -> TimingTakeStart? {
        guard let manager = canvasManager, let layerID,
              manager.isRecordingArmed || manager.isRecording,
              manager.layers.indices.contains(manager.currentLayerIndex) else { return nil }
        let index = manager.currentLayerIndex
        guard manager.layers[index].id == layerID,
              let target = manager.keyframeTarget(layerIndex: index) else { return nil }
        // Asked of `LayerKind` rather than of `vectorCanvas != nil`, for `handleBegin`'s own reason:
        // on a frame with no block yet the canvas is nil and the layer is a vector layer all the
        // same. The eraser is refused because a take records what was *drawn* during each cel, and
        // an in-between because its ink is a `LocalEdit` on a derived frame rather than content in a
        // cel's own canvas — neither is a cut this feature knows how to make.
        let canRecord = manager.layers[index].kind == .vector && strokeTool != .eraser
            && manager.inBetweenCelID(inLayer: layerID) == nil
        let entersPlayback = manager.isRecordingArmed && !manager.isRecording && !manager.isPlaying
            && canRecord && manager.playbackEndFrame > manager.playbackStartFrame
        return (target, canRecord, entersPlayback ? manager.playbackEntryFrame() : manager.currentFrame)
    }

    private func beginTimingTakeIfArmed(_ start: TimingTakeStart?) -> [Cel]? {
        guard let start, let manager = canvasManager,
              manager.layers.indices.contains(manager.currentLayerIndex),
              manager.beginArmedTake(on: start.target, isRecordable: start.isRecordable) else { return nil }
        // At pen-down rather than at the commit, because a take ends at the end of the scene — very
        // often while the pen is still down — and the take that ended would then have reported
        // `.nothingCaptured` over a canvas the artist had just drawn across. Putting the pen on the
        // canvas during a take *is* touching a control, which is the question that refusal asks.
        manager.noteRecordedInk(on: start.target)
        manager.timingStrokeIsLive = true
        return manager.layers[manager.currentLayerIndex].cels
    }

    /// **The playhead has moved under a live timing stroke — cut here.** Called synchronously from
    /// `CanvasManager.currentFrame`'s `didSet` through `onTimingStrokeFrameAdvanced`, so the cut
    /// lands between the tick and the next touch sample rather than on the SwiftUI pass after it.
    ///
    /// Three things happen and they are three different kinds of thing:
    ///
    ///  * **The stream is marked.** `pathFit.finish(nil)` flushes whatever knots the fit was holding
    ///    so the boundary is a knot that exists, and its index goes in `boundaries` — shared by both
    ///    runs, which is the seam (see `TimingStrokeCut`).
    ///  * **The display starts again.** The scratch holds every dab this gesture has laid down, and
    ///    the cel it laid them on is not the one on screen any more, so keeping it would draw the
    ///    outgoing cel's arc over the incoming cel. A fresh scratch costs nothing until its first
    ///    dab — `StrokeScratch`'s window is `.null` until then — so this is not an allocation per
    ///    frame in any sense that matters.
    ///  * **The walk starts again**, seed and arc length included, so the live preview and the stored
    ///    stroke address the same field. A run is a stroke, and `stampStroke` restarts both for
    ///    every stroke it replays.
    ///
    /// A no-op when the frame's cel is the one already being drawn on, which is the ordinary case:
    /// a block covering five frames takes five ticks and one run.
    func timingStrokeFrameAdvanced() {
        guard var timing = timingStroke, let manager = canvasManager,
              let surface = manager.timingStrokeSurface(),
              surface.canvas !== timing.canvases.last else { return }
        for knot in pathFit.finish(nil) { currentVectorSamples.append(knot) }
        pathFit.reset()
        let boundary = max(currentVectorSamples.count - 1, 0)
        let shared = currentVectorSamples.isEmpty ? nil : currentVectorSamples[boundary]
        timing.boundaries.append(boundary)
        timing.canvases.append(surface.canvas)
        timing.celIDs.append(surface.celID)
        timing.befores.append(surface.canvas.elements)
        strokeSeed = DabRandom.freshSeed()
        timing.seeds.append(strokeSeed)
        timing.poses.append(manager.inkPose(forLayerID: timing.layerID))
        timingStroke = timing
        restartTimingScratch(at: shared, canvasSize: surface.canvas.size)
        // Last, because its `didSet` refreshes the display and the scratch above is what that refresh
        // should show. Assigned here rather than left to the SwiftUI pass so that the very next touch
        // sample stamps into the right cel's window; `reconcileLayers` finds the same instance and
        // does nothing.
        vectorCanvas = surface.canvas
    }

    /// Opens the next run's scratch and seeds its walk at the shared boundary sample — exactly the
    /// three lines `beginVectorStroke` opens a gesture with, which is the point: a run is a stroke.
    private func restartTimingScratch(at shared: VectorSample?, canvasSize: CGSize) {
        liveWalk = BrushStamper.LiveWalk(seed: strokeSeed)
        let fresh = StrokeScratch(canvasSize: canvasSize, role: .additive,
                                  opacity: CGFloat(profile.opacity),
                                  blendMode: profile.preset.stroke.blendMode.cgBlendMode,
                                  texture: profile.preset.texture)
        scratch = fresh
        // The boundary dab, so the incoming run's preview starts where the outgoing one ended rather
        // than at wherever the pen has reached by the next sample.
        if let shared { stampPath(to: shared, into: fresh) }
    }

    /// Commits one timing gesture: one stroke per cel it crossed, one undo step over all of them.
    ///
    /// **The selection clip is applied inside each run, not across the gesture**, which falls out of
    /// the ordering rather than being a decision: a run already belongs to one canvas, and
    /// `StrokeGeometry.splitRuns` then does to it exactly what it does to a single-cel stroke.
    private func commitTimingStroke() {
        guard let timing = timingStroke, let manager = canvasManager else { return }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        brushColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        let colour = CodableColor(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))

        var edits: [CanvasManager.TimingStrokeEdit] = []
        for run in TimingStrokeCut.split(currentVectorSamples, at: timing.boundaries) {
            guard timing.canvases.indices.contains(run.slot) else { continue }
            let canvas = timing.canvases[run.slot]
            let pieces: [StrokeSamples]
            if let clipPath = gestureClipPath {
                pieces = StrokeGeometry.splitRuns(run.samples) { clipPath.contains($0) }
                    .map { run.samples.replacingSamples($0) }
            } else {
                pieces = [run.samples]
            }
            var damage: CGRect? = .null
            var changed = false
            for piece in pieces where !piece.isEmpty {
                let drawn = VectorStroke(brush: profile.preset, color: colour, size: gestureBrushSize,
                                         opacity: profile.opacity, samples: piece,
                                         seed: timing.seeds[run.slot])
                guard case .stroke(let stroke)? = CanvasManager.inLayerSpace(.stroke(drawn),
                                                                             shownThrough: timing.poses[run.slot])
                else { continue }
                canvas.addStroke(stroke)
                changed = true
                // `foldGestureDamage`'s rule against this run's own accumulator rather than the
                // gesture-wide one: each canvas is restored on its own, so each carries its own
                // bound, and an unbounded one must not make its neighbours unbounded too.
                if let running = damage, case .region(let rect) = canvas.lastDamage {
                    damage = running.union(rect)
                } else {
                    damage = nil
                }
            }
            guard changed else { continue }
            edits.append(CanvasManager.TimingStrokeEdit(celID: timing.celIDs[run.slot],
                                                        canvas: canvas,
                                                        delta: VectorElementsDelta(from: timing.befores[run.slot],
                                                                                   to: canvas.elements),
                                                        changedInk: damage))
            if canvas === vectorCanvas {
                // The cel on screen: `refreshDisplay` and the coordinator's own `strokeEnded` keep
                // its picture and its block up to date, exactly as for a single-cel stroke.
                vectorContentChanged = true
            } else {
                // **Every other cel this gesture inked, and nothing else would ask.** The
                // coordinator's `onStrokeEnded` regenerates one thumbnail — the cel at the playhead
                // — so without this the artist looks at the timeline after a take and sees a row of
                // blocks with none of the ink they just drew into them.
                canvasManager?.celContentChangedOutsideStroke(layerID: timing.layerID,
                                                              celID: timing.celIDs[run.slot])
            }
        }

        let celsAfter = manager.layerIndex(ofID: timing.layerID)
            .map { manager.layers[$0].cels } ?? timing.celsBefore
        manager.recordTimingStrokeUndo(layerID: timing.layerID, celsBefore: timing.celsBefore,
                                       celsAfter: celsAfter, edits: edits)
    }

    /// Drops a timing stroke without committing it, putting back any block the take spawned for it.
    ///
    /// Reached from `handleCancel` (a second finger took the sequence) and from the smart-shape
    /// revert. Nothing has been written to any canvas — the runs are recorded, not committed — so the
    /// blocks are the only trace, and they would otherwise be un-undoable: the take's own bracket is
    /// cancelled at the end of an ink-only take, deliberately, because the stroke's step is what owns
    /// them.
    private func cancelTimingStroke() {
        guard let timing = timingStroke, let manager = canvasManager else { return }
        if let index = manager.layerIndex(ofID: timing.layerID) {
            manager.layers[index].cels = timing.celsBefore
        }
        endTimingStroke()
    }

    private func endTimingStroke() {
        guard timingStroke != nil else { return }
        timingStroke = nil
        canvasManager?.timingStrokeIsLive = false
        // Said here rather than left to the next `refreshDisplay`, because the cancel path clears
        // the state *before* refreshing and the report is gated on the state — the trail would stay
        // on screen with nothing left to take it down.
        onLiveInkChanged?(nil, .null, 1)
    }

    /// `commitVectorStroke`'s tail for a timing gesture — the same five things a single-cel lift
    /// does, minus the one it cannot do (`registerVectorUndo` names one canvas, and
    /// `recordTimingStrokeUndo` has already covered every canvas this gesture touched).
    ///
    /// **Held ink is kept for the cel on screen and no other**, which is `UnlandedInk`'s invariant
    /// read literally: the overlay contains exactly the ink that is not yet in the installed base,
    /// and the base is this one cel's render. The earlier runs' cels are not being displayed, and
    /// `vectorCanvas`'s own `didSet` cleared the overlay at each cut precisely so that nothing held
    /// against one cel's version can be retired by another's.
    private func finishTimingStroke(on canvas: VectorCanvas) {
        if vectorContentChanged { holdUnlandedInk(from: scratch, at: canvas.version) }
        endScratch()
        currentVectorSamples = StrokeSamples(channels: .captured)
        lastSampleTime = nil
        refreshDisplay()
        vectorElementsBeforeSnapshot = nil
        vectorContentChanged = false
        endTimingStroke()
        onStrokeEnded?()
    }

    // MARK: - Vector-layer drawing

    /// On a vector layer, a stroke is recorded as geometry (`VectorStroke` samples) instead of
    /// stamped into a raster. A scratch raster gives live feedback; on lift the samples become a
    /// `VectorStroke` added to the cel's `VectorCanvas` (or, for the eraser, split existing
    /// strokes), and the display switches back to the canvas's own render.
    private func beginVectorStroke(_ touch: UITouch, timingCelsBefore: [Cel]? = nil,
                                   liftBackdrop: CelContentPicture? = nil) {
        guard let vectorCanvas else { return }
        vectorElementsBeforeSnapshot = vectorCanvas.elements
        // KEYFRAMES.md §7 stage 10. After the guard, because the first run's canvas is this one, and
        // after `handleBegin` minted the seed, because the first run replays with it.
        if let timingCelsBefore {
            if let layerID, let manager = canvasManager,
               let target = manager.keyframeTarget(layerIndex: manager.currentLayerIndex) {
                let celID = manager.displayedCelIndex(inLayer: manager.currentLayerIndex,
                                                      atFrame: manager.currentFrame)
                    .map { manager.layers[manager.currentLayerIndex].cels[$0].id }
                timingStroke = TimingStroke(layerID: layerID, target: target,
                                            celsBefore: timingCelsBefore,
                                            canvases: [vectorCanvas],
                                            celIDs: [celID ?? UUID()],
                                            befores: [vectorCanvas.elements],
                                            seeds: [strokeSeed],
                                            poses: [manager.inkPose(forLayerID: layerID)])
            } else {
                // The arm set the flag before this state existed — see `handleBegin`. Nothing here
                // can be recovered, so the latch goes rather than outliving the touch.
                canvasManager?.timingStrokeIsLive = false
            }
        }
        vectorGestureDamage = .null
        vectorContentChanged = false
        inBetweenCelID = layerID.flatMap { canvasManager?.inBetweenCelID(inLayer: $0) }
        // Fresh driver so Mode 3's first sample cuts immediately rather than resolving on lift.
        intersectionDriver = VectorEraser.IntersectionDriver()
        gestureIsUniversal = strokeTool == .eraser && universalEraser && inBetweenCelID == nil
        erasingBehindLift = strokeTool == .eraser && inBetweenCelID == nil && timingStroke == nil
            && canvasManager.map { manager in
                manager.liquifyLiftPending
                    && (gestureIsUniversal || contentRevisions.celID.map { manager.liquifyWillRewrite(celID: $0) } == true)
            } == true
        universalCutSessions = gestureIsUniversal && previewEraserMode == .cutToIntersection
            ? (canvasManager?.beginUniversalIntersectionCut() ?? []) : []
        beginGesture(inCanvasPoints: gestureIsUniversal || timingStroke != nil, at: touch.location(in: self))
        // At an in-between the eraser is always Mode 1: Modes 2/3 edit stored geometry, and an
        // in-between has none (it's derived). Mode 1 is itself a stroke, so it rides `localEdits`
        // like any other.
        vectorScratchRole = Self.scratchRole(tool: strokeTool)
        if gestureIsUniversal && previewEraserMode == .cutToIntersection {
            vectorScratchRole = .none
        }
        // The vector scratch freezes the displayed list by value so reference frames and editable
        // ink keep their captured order, while backing pixels remain on their independent pose.
        scratch = {
            if case .replacement = vectorScratchRole {
                let shown = poseSpacePose == nil ? interpolationImage : nil
                let elements = vectorCanvas.elements
                let references = Set(elements.compactMap { $0.stream }.filter(\.rendersInPlace).map(\.id))
                let displayInk: CelContentPicture.Ink = shown.map(CelContentPicture.Ink.rendered)
                    ?? .ordinary(source: vectorCanvas.freezeDisplay(referenceIDs: references),
                                 elements: elements, rewriting: [])
                let backdrop = CelContentPicture(size: vectorCanvas.size,
                    window: CGRect(origin: .zero, size: vectorCanvas.size), backing: nil,
                    ink: displayInk)
                let celContent = StrokeScratch.CelContent(backing: celPixelSnapshot, ink: displayInk,
                    placement: CelContentPlacement(ink: poseSpacePose, backing: contentPlacement.backing))
                // Mode 1 holds removal coverage. Modes 2 and 4 present updated ordered native element
                // lists through the same bounded content window and do not allocate a raster scratch.
                let isModeOne = previewEraserMode == .erase
                // Behind a lift the removal shows over the live Liquify picture the gesture will land on.
                let removalBackdrop = erasingBehindLift ? liftBackdrop ?? backdrop : backdrop
                return isModeOne
                    ? StrokeScratch(canvasSize: vectorCanvas.size, role: .subtractive(backdrop: removalBackdrop),
                                    opacity: CGFloat(profile.opacity), texture: profile.preset.texture,
                                    celContent: celContent)
                    : StrokeScratch(canvasSize: vectorCanvas.size,
                                    role: .replacing(liveWindowPresentation(canvasSize: vectorCanvas.size)),
                                    celContent: celContent)
            }
            return StrokeScratch(canvasSize: vectorCanvas.size, role: .additive,
                                 opacity: CGFloat(profile.opacity),
                                 blendMode: profile.preset.stroke.blendMode.cgBlendMode,
                                 texture: profile.preset.texture)
        }()
        currentVectorSamples = StrokeSamples(channels: .captured)
        guard scratch != nil else { handleCancel(); return }
        // A replacement scratch draws its window off main; swap each finished picture in.
        scratch?.onRenderLanded = { [weak self] in
            guard let self, let scratch = self.scratch else { return }
            self.showOverlays(scratch)
        }
        lastSampleTime = nil
        lastPreviewSample = nil
        previewCuts = [:]
        previewDoomed = []
        livePreviewFrames = 0
        gestureBaseRenders = 0
        gestureRegressions = 0
        gestureShownRevision = nil
        gestureRingDiameter = 0
        shownWindowRevision = nil
        pathFit.reset()
        let input = StrokeInput(touch: touch, in: poseSpace)
        stabilizer.reset(to: input.position)
        recordVectorSample(input, at: input.position)
        refreshDisplay()
    }

    /// The part of this cel the artist can see now and the screen's pixels a canvas point there —
    /// what a live replacement window is drawn within (`StrokeScratch.Presentation`). In `poseSpace`,
    /// the space the gesture and the window are in, so the canvas transform and the layer's pose are
    /// both in it.
    private func liveWindowPresentation(canvasSize: CGSize) -> StrokeScratch.Presentation {
        guard let window else { return .fullResolution }
        let cel = CGRect(origin: .zero, size: canvasSize)
        let visible = poseSpace.convert(window.bounds, from: window).integral.intersection(cel)
        let origin = poseSpace.convert(CGPoint.zero, to: window)
        let unit = poseSpace.convert(CGPoint(x: 1, y: 0), to: window)
        let pointsPerCanvasPoint = hypot(unit.x - origin.x, unit.y - origin.y)
        return StrokeScratch.Presentation(visible: visible,
                                          scale: min(1, pointsPerCanvasPoint * traitCollection.displayScale))
    }

    /// Which preview strategy a gesture on a vector layer uses — see `VectorScratchRole`.
    ///
    /// **Modes 1–4 use `.replacement` on a single cel.** Mode 1 shows removal coverage, Modes 2/4
    /// show an ordered native display list without mutating the document, and ordinary Mode 3 shows
    /// each committed cut through its measured damage window. Universal Mode 3 remains `.none`
    /// because its mutations span cels and this view owns only one cel's captured content.
    private static func scratchRole(tool: StrokeTool) -> VectorScratchRole {
        switch tool {
        case .brush: return .overlay
        case .liquify: return .replacement
        case .eraser: return .replacement
        }
    }

    private func moveVectorStroke(_ touch: UITouch, _ event: UIEvent) {
        guard scratch != nil else { return }
        for sample in event.coalescedTouches(for: touch) ?? [touch] {
            let input = StrokeInput(touch: sample, in: poseSpace)
            // Smoothing is per mode, not per tool: a cut belongs exactly where the finger passed,
            // but Mode 1 is a brush stroke and wants the same smoothing paint gets. See
            // `VectorEraserMode.isStabilized`.
            let raw = strokeTool == .eraser && !vectorEraserMode.isStabilized
            let point = raw ? input.position : stabilizer.update(rawPoint: input.position)
            recordVectorSample(input, at: point)
            // Canvas points, not the layer's: a smart shape is detected and shown on the canvas.
            let shown = poseSpacePose.flatMap { $0.applied(to: point) } ?? point
            onStrokeMoved?(VectorSample(x: shown.x, y: shown.y, pressure: input.pressure), input.timestamp)
        }
        refreshDisplay()
    }

    /// Mode 3's incremental commit, called once per touch sample. The cut-on-entry rule lives in
    /// `VectorEraser.IntersectionDriver`; this resolves one position against the canvas and feeds
    /// the outcome back to it.
    ///
    /// No pressure passed: Mode 3's footprint is a selection radius fixed at the brush size, not a
    /// dab that thins under a light pencil — see `VectorCanvas.cutToIntersection(atCanvasPoint:…)`.
    private func resolveIntersectionCut(at point: CGPoint, in canvas: VectorCanvas) {
        let resolved = canvas.cutToIntersection(atCanvasPoint: point, brush: profile.preset,
                                                size: gestureBrushSize,
                                                suppressing: intersectionDriver.suppressed)
        intersectionDriver.accept(resolved.outcome, underTip: resolved.underTip)
        if case .cut = resolved.outcome {
            vectorContentChanged = true
            foldGestureDamage(canvas)
            if !gestureIsUniversal { updateIntersectionWindow(in: canvas) }
        }
    }

    /// A single-cel To Cross gesture shows its cuts through the bounded replacement window.
    private var usesSingleCelIntersectionWindow: Bool {
        strokeTool == .eraser && previewEraserMode == .cutToIntersection && !gestureIsUniversal
    }

    /// Admits the cuts so far into the live window: the gesture's measured damage, or the whole cel
    /// when a cut could not be measured — either way no more than the artist can see
    /// (`StrokeScratch.Presentation`).
    private func updateIntersectionWindow(in canvas: VectorCanvas) {
        guard usesSingleCelIntersectionWindow, let scratch else { return }
        let damage = vectorGestureDamage ?? CGRect(origin: .zero, size: canvas.size)
        _ = scratch.replaceVectorDisplay(elements: canvas.elements, rewriting: [], damage: damage,
                                         revision: canvas.documentVersion)
    }

    /// `resolveIntersectionCut` under the universal eraser: every session's cel, each with its own
    /// latch. `vectorContentChanged` is about *this* view's canvas — the picture it holds and the
    /// held ink it retires — so it is set only when that one cut; the other cels are the manager's,
    /// and so is the undo.
    private func resolveUniversalIntersectionCut(at point: CGPoint, own canvas: VectorCanvas) {
        guard let canvasManager else { return }
        let cut = canvasManager.resolveUniversalIntersectionCut(at: point, brush: profile.preset, size: gestureBrushSize,
                                                                sessions: &universalCutSessions)
        if cut.contains(where: { $0 === canvas }) { vectorContentChanged = true }
    }

    /// Folds what `canvas` declared for the edit just made into `vectorGestureDamage`.
    ///
    /// Reads `lastDamage` rather than taking a rectangle as an argument, because the mutating methods
    /// compute it from footprints only they can see (`regionDamage(replacing:)` is private to the
    /// canvas) and already publish it. Called immediately after the edit, so nothing else can have
    /// invalidated in between.
    ///
    /// Anything that is not a region — an append, or a `.everything` — makes the gesture unbounded.
    /// An append is the honest case rather than a missed one: what an *undone* append vacates is
    /// measured, so `restoreElements` bounds that direction itself, and what a *redone* one puts back
    /// has never been drawn, so nothing here or there can bound it.
    private func foldGestureDamage(_ canvas: VectorCanvas) {
        vectorGestureDamage = Self.folding(vectorGestureDamage, canvas.lastDamage)
    }

    /// `running` with `damage` folded in: unbounded (nil) once anything is not a region.
    private static func folding(_ running: CGRect?, _ damage: VectorCanvas.Damage) -> CGRect? {
        guard let running, case .region(let rect) = damage else { return nil }
        return running.union(rect)
    }

    private func endVectorStroke(_ touch: UITouch) {
        commitVectorStroke(finalSample: StrokeInput(touch: touch, in: poseSpace))
    }

    /// The vector half of `commitRasterStroke`, and split out for the same reason: `finalSample` is
    /// nil for a stroke that was interrupted rather than lifted.
    private func commitVectorStroke(finalSample: StrokeInput?) {
        if shapeFollowingTouch {
            shapeFollowingTouch = false
            onStrokeEnded?()
            return
        }
        guard let vectorCanvas, scratch != nil else {
            // Nothing to commit — the cel or the window went away under the gesture. A timing stroke
            // left live here would have the *next* playhead move cut a gesture that is over, so it
            // is rolled back (which is only ever a block the take spawned; the runs are recorded and
            // not committed).
            cancelTimingStroke()
            return
        }
        // The lift point bypasses the stabilizer (`handleEnd` explains why) and closes the fit.
        // Artists decelerate into the end of a stroke, so its last samples each fail the deviation
        // test on their own; without this the stroke would stop short of where the pen did.
        //
        // **An interrupted stroke still has to close the fit**, with no lift point to close it on: a
        // knot is committed only once the sample after it proves it was needed, so whatever arrived
        // since the last one is held, and dropping it would end the stroke up to a whole
        // `StrokePathFit.maximumKnotSpacing` short of the last position UIKit delivered.
        if let finalSample {
            recordVectorSample(finalSample, at: finalSample.position, force: true)
        } else {
            for knot in pathFit.finish(nil) { currentVectorSamples.append(knot) }
        }
        // A tap's one dab in the scratch, so the picture held until the render lands shows it —
        // `LiveWalk.finish`. Only the gestures the walk draws: a brush stroke, or the eraser in
        // Mode 1, which an in-between forces whatever the picker says (`beginVectorStroke`).
        if let scratch, strokeTool != .eraser || previewEraserMode == .erase {
            liveWalk.finish(into: scratch, brush: profile.preset, color: brushColor, brushSize: gestureBrushSize)
        }
        // BRUSH.md §5.5: a channel that turned out to hold nothing but its neutral is dropped, because
        // the funnel answers the same value for an absent channel and an absent one costs no bytes.
        // A finger reports π/2 and 0 for tilt, so this is where a finger-drawn stroke stops paying
        // for a sensor it never had.
        currentVectorSamples = currentVectorSamples.compacted()

        // **KEYFRAMES.md §7 stage 10, and it is an early branch on purpose.** Everything below this
        // line is the single-cel path exactly as it shipped — one `before`, one canvas, one undo
        // step — and a timing gesture satisfies none of those three. Sharing the tail by widening
        // each of them into an array would have put the multi-cel case inside every stroke the app
        // draws; the arm below is the only thing that pays for it.
        if timingStroke != nil {
            commitTimingStroke()
            finishTimingStroke(on: vectorCanvas)
            return
        }

        let before = vectorElementsBeforeSnapshot ?? vectorCanvas.elements

        // Selection clip: a stroke that exits the selection and re-enters must become two pieces,
        // not one bridged across the excluded gap — filtering to a single surviving array (the old
        // behaviour) still connects the samples on either side with a straight line, because nothing
        // downstream knows a gap was there. `StrokeGeometry.splitRuns` produces the separate inside
        // runs instead, each committed as its own stroke/erase/local-edit below. See its doc comment
        // for the sample-granularity-vs-pixel-exact trade-off against the raster path's
        // `StrokeScratch.clip(to:)`.
        // `replacingSamples` puts the gesture's own channel set back on each clipped run — the split
        // hands back `VectorSample`s, which carry every channel, and the *set* is this gesture's.
        let sampleRuns: [StrokeSamples]
        if let clipPath = gestureClipPath {
            sampleRuns = StrokeGeometry.splitRuns(currentVectorSamples) { clipPath.contains($0) }
                .map { currentVectorSamples.replacingSamples($0) }
        } else {
            sampleRuns = [currentVectorSamples]
        }

        // **Behind a Liquify lift** (owner, Dec 7): a brush stroke on the cel the lift is rewriting, and an eraser started
        // behind a lift that rewrites what it erases (`erasingBehindLift`), are written once the lift has landed — onto
        // the geometry it left. On any other cel the stroke is written now and only its undo step waits for the lift's.
        if let manager = canvasManager, inBetweenCelID == nil, let layerID, let celID = contentRevisions.celID {
            if erasingBehindLift {
                landVectorEraseAfterLiquify(runs: sampleRuns, layerID: layerID, celID: celID, manager: manager)
                return
            }
            if strokeTool == .brush, manager.liquifyLiftPending, manager.liquifyWillRewrite(celID: celID) {
                landVectorStrokeAfterLiquify(runs: sampleRuns, layerID: layerID, celID: celID, manager: manager)
                return
            }
        }

        if let celID = inBetweenCelID {
            // An in-between's edit registers its own step: behind a lift (or a Move's set-down) it is recorded after it.
            let record: () -> Void = { [weak self] in
                for run in sampleRuns where !run.isEmpty { self?.recordLocalEdit(forCel: celID, samples: run) }
            }
            if canvasManager?.landAfterLiquify(record) != true, canvasManager?.landAfterMoveSetDown(record) != true { record() }
        } else if gestureIsUniversal {
            // TODO (82): every visible vector layer's shown cel, this one included, and the undo step
            // is the manager's — one for all of them. What is left to this view is its own picture:
            // `vectorContentChanged` says whether the cel it shows was among those the gesture
            // landed on, and it is read below by the held-ink and refresh path exactly as for a
            // single-layer gesture, but not by `registerVectorUndo`.
            let changed: [VectorCanvas]
            if vectorEraserMode == .cutToIntersection {
                changed = canvasManager?.endUniversalIntersectionCut(universalCutSessions) ?? []
                universalCutSessions = []
            } else {
                changed = canvasManager?.commitUniversalErase(runs: sampleRuns, brush: profile.preset,
                                                              size: gestureBrushSize, opacity: profile.opacity,
                                                              mode: vectorEraserMode, seed: strokeSeed) ?? []
            }
            vectorContentChanged = changed.contains { $0 === vectorCanvas }
        } else if strokeTool == .eraser {
            // Mode 3 already committed incrementally during the drag (see `resolveIntersectionCut`);
            // re-running here would cut a second time against the post-cut geometry.
            if previewEraserMode != .cutToIntersection {
                for run in sampleRuns where !run.isEmpty {
                    // Samples and brush, not bare points/radius: the eraser's footprint is the same
                    // pressure-driven capsule chain `BrushStamper` would stamp.
                    if vectorCanvas.erase(alongPath: run, brush: profile.preset, size: gestureBrushSize,
                                          opacity: profile.opacity, mode: vectorEraserMode, seed: strokeSeed) {
                        vectorContentChanged = true
                        foldGestureDamage(vectorCanvas)
                    }
                }
            }
        } else {
            for run in sampleRuns where !run.isEmpty {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                // `brushColor` is always an already-resolved (non-dynamic) color by the time it reaches
                // `getRed`, so this can't silently fail — see Utilities/ColorConversion.swift.
                brushColor.getRed(&r, green: &g, blue: &b, alpha: &a)
                // The gesture's own seed, so the stroke replays the field the scratch just drew. A
                // gesture clipped into several runs hands the same seed to each: only the first can
                // match the preview, and the rest are at least stable across renders.
                let stroke = VectorStroke(brush: profile.preset, color: CodableColor(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a)),
                                          size: gestureBrushSize, opacity: profile.opacity, samples: run,
                                          seed: strokeSeed)
                // The committed run is stored directly in canonical element coordinates.
                vectorCanvas.addStroke(stroke)
                vectorContentChanged = true
                foldGestureDamage(vectorCanvas)
            }
        }

        // Recorded before `endScratch` resets the role and before `refreshDisplay` runs.
        Self.lastVectorGestureTrace = "\(vectorScratchRole.traceName),\(livePreviewFrames),\(gestureBaseRenders),"
            + "\(gestureRegressions),\(Int(gestureRingDiameter.rounded()))"

        // **The stroke's picture is not dropped here, and that is RENDER.md §2.13 in one line.** The
        // commit above put this stroke's ink in the display list and invalidated the render, so the
        // base slot is now a picture the stroke is *not* in; the rasterize that puts it back happens
        // off the main thread. Showing nothing for the length of that rasterize — MEASURED at 70.3 ms
        // for a 20-stroke cel at 2048² on the owner's iPad in Release
        // (`PerfBaselineTests.testVectorLayerRenderCostAndMemory`, 2026-09-02), and at 14.4 / 27.3 ms
        // on their Test1 at 4096² / 6000² (`StrokeHandoffBench`) — is a worse thing to show the artist
        // than the freeze it replaces.
        //
        // **What is kept is the picture, not the scratch, and that is the fix for BUGS.md's
        // 2026-09-04 defect.** The `StrokeScratch` is released right here, as it is on every other
        // exit from a stroke; its display image moves to `unlandedInk` and gets a layer of its own,
        // so the *next* stroke's scratch cannot take this one's place on screen. Nothing is held for
        // an in-between, whose base is a derived frame with a version of its own.
        if vectorContentChanged, inBetweenCelID == nil {
            holdUnlandedInk(from: scratch, at: vectorCanvas.version)
        }
        endScratch()
        currentVectorSamples = StrokeSamples(channels: .captured)
        lastSampleTime = nil
        refreshDisplay()
        // One undo entry for the whole gesture (Mode 3's `before` was snapshotted at touch-down);
        // none at all when nothing changed, so an empty tap doesn't need a second undo press. A
        // universal gesture's step is already recorded, across every cel it reached.
        if vectorContentChanged, !gestureIsUniversal, let layerID, let celID = contentRevisions.celID {
            // Behind a Liquify lift on another cel, or a raster Move's set-down, the step is registered after the lift's
            // (or the Move's), in the artist's order.
            let after = vectorCanvas.elements, label: HistoryActionLabel = strokeTool == .eraser ? .erase : .brushStroke
            let damage = vectorGestureDamage
            let register: () -> Void = { [weak self] in
                self?.registerVectorUndo(canvas: vectorCanvas, from: before, to: after, layerID: layerID, celID: celID,
                                         label: label, damage: damage)
            }
            if canvasManager?.landAfterLiquify(register) != true, canvasManager?.landAfterMoveSetDown(register) != true {
                register()
            }
        }
        gestureIsUniversal = false
        vectorElementsBeforeSnapshot = nil
        // A local edit records its own undo step, so `vectorContentChanged` stays false here.
        inBetweenCelID = nil
        onStrokeEnded?()
    }

    /// Hands the finished gesture to the recipe as a `LocalEdit` instead of committing it to the
    /// cel's display list. The eraser needs no branch beyond its composite mode: it's the same
    /// brush/size/samples as a paint stroke, just composited `.destinationOut` at render, and
    /// `InterpolationEvaluator.composite` already draws local edits over the blended result.
    ///
    /// Nothing is committed when the recipe declines (can't evaluate, or empty stroke) — dropping
    /// the gesture beats putting ink into a display list nothing renders.
    ///
    /// Takes `samples` explicitly (rather than reading `currentVectorSamples`) so `endVectorStroke`
    /// can call this once per selection-clipped run — see `StrokeGeometry.splitRuns`.
    private func recordLocalEdit(forCel celID: UUID, samples: StrokeSamples) {
        guard let canvasManager, let layerID, !samples.isEmpty else { return }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        brushColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        // An eraser's colour is arbitrary (`.destinationOut` reads only alpha coverage) but still
        // needs a concrete value here.
        let stroke = VectorStroke(
            brush: profile.preset,
            color: strokeTool == .eraser ? CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
                            : CodableColor(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a)),
            size: gestureBrushSize, opacity: profile.opacity, samples: samples,
            composite: strokeTool == .eraser ? .erase : .paint, seed: strokeSeed)
        canvasManager.recordLocalEdit(canvasSpaceStroke: stroke, forCel: celID, inLayer: layerID)
    }

    /// Releases the stroke's scratch and everything else that only exists while a gesture is in
    /// flight. Called on every exit from a stroke — lift, interruption, cancel, and the smart-shape
    /// revert — so the window's pixels live no longer than the stroke that needed them.
    private func endScratch() {
        scratch = nil
        vectorScratchRole = .overlay
        lastPreviewSample = nil
        previewCuts = [:]
        previewDoomed = []
        updateNibRing(at: nil)
        endGesture()
    }

    /// Shows the nib ring at `point` in canvas space, or hides it — the vector eraser's, **one ring for every mode**
    /// (owner, 2026-11-18: Cut and Erase drew none, To Cross did), and Liquify's on any layer (owner, Nov 26:
    /// *"same circle thing as the eraser"*, LIQUIFY.md §7), whose radius is the field's dab at this pressure.
    ///
    /// Each mode removes ink by a different rule, but every rule starts from the same nib, and an
    /// unseen nib turns the tool into guesswork: To Cross acts at a distance from it (every stroke
    /// whose centreline the circle covers is cut out to its crossings), and Cut and Erase act on the
    /// ink under it, which the artist's own hand hides.
    ///
    /// The radius is the one the mode resolves with: To Cross's is the brush size whatever the
    /// pressure (`VectorCanvas.cutToIntersection(atCanvasPoint:…)`), so its ring is an exact promise;
    /// the other modes' footprint is the pressure-driven capsule chain `BrushStamper` would stamp, so
    /// their ring is the dab at this sample's pressure.
    ///
    /// Drawn in `poseSpace`, the space the gesture is read in — `StrokeInput` takes
    /// `touch.location(in:)` there, and that same point is what the eraser resolves against — so the
    /// canvas transform and the layer's pose scale the ring with the artwork and the circle shown is
    /// exactly the circle used. Only the outline width is divided back out, measured against the
    /// window rather than read off a transform, so it stays a hairline at any zoom.
    private func updateNibRing(at point: CGPoint?, pressure: CGFloat = 1) {
        guard let point, strokeTool == .liquify || (strokeTool == .eraser && vectorCanvas != nil) else {
            nibRingLayer?.isHidden = true
            return
        }
        let ring = nibRingLayer ?? {
            let created = CAShapeLayer()
            created.fillColor = nil
            created.strokeColor = UIColor.systemBlue.withAlphaComponent(0.85).cgColor
            // Above the live stroke's own layers whatever order they were added in.
            created.zPosition = 1_000
            // No implicit animation: the ring must sit under the finger, not chase it.
            created.actions = ["path": NSNull(), "hidden": NSNull(), "lineWidth": NSNull()]
            poseSpace.layer.addSublayer(created)
            nibRingLayer = created
            return created
        }()
        let fixedRadius = strokeTool == .eraser && previewEraserMode == .cutToIntersection
        let radius = StrokeGeometry.stampRadius(forPressure: fixedRadius ? 1 : pressure,
                                                brush: profile.preset, size: gestureBrushSize)
        let origin = poseSpace.convert(CGPoint.zero, to: nil)
        let unit = poseSpace.convert(CGPoint(x: 1, y: 0), to: nil)
        let scale = max(hypot(unit.x - origin.x, unit.y - origin.y), 0.01)
        ring.lineWidth = 1 / scale
        ring.path = CGPath(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                             width: radius * 2, height: radius * 2), transform: nil)
        ring.isHidden = false
        gestureRingDiameter = max(gestureRingDiameter, radius * 2 * scale)
    }

    /// One touch sample offered to the vector tier. `force` marks the lift point, which closes the
    /// fit and is stored whatever the thresholds say — see `StrokePathFit.finish`.
    ///
    /// **The preview does not wait for the fit, and that is the change §12 stage 0 makes here.** The
    /// old sample gate covered storage and the live preview together, so both were driven by the same
    /// admitted points. The fit commits a knot only once the sample after it proves it was needed, so
    /// driving the preview from its output would hang the ink up to a whole `maximumKnotSpacing`
    /// behind the pen. It is driven from the samples instead — which is what the raster tier has
    /// always done, and what Mode 3's resolve below already did — and the two agree to within the
    /// fit's own tolerance, a quarter of a point. That is far tighter than the gate's agreement with
    /// the *pen*, which was half a dab spacing and so 3 pt on a 60 pt brush.
    private func recordVectorSample(_ input: StrokeInput, at point: CGPoint, force: Bool = false) {
        // The ring is where the finger is, not where the last stored knot was.
        updateNibRing(at: point, pressure: input.pressure)
        // Δt is measured between *offered* samples here; `StrokePathFit` re-bases it onto stored ones
        // by absorbing the intervals of the samples it drops. See `StrokePathFit.offer`.
        let seconds = lastSampleTime.map { input.timestamp - $0 } ?? 0
        lastSampleTime = input.timestamp
        let sample = input.sample(at: point, secondsSincePrevious: seconds)
        let pressure = input.pressure
        let admitted = force ? pathFit.finish(sample) : pathFit.offer(sample)
        for knot in admitted { currentVectorSamples.append(knot) }
        // Mode 3 is off at an in-between: it cuts stored geometry, and a derived frame has none.
        //
        // `resolveIntersectionCut` is a per-sample state machine — `IntersectionDriver` arms and
        // disarms on entering and leaving ink — not a shape assembled at lift, so it has to see every
        // sample. There is nothing to save here anyway: Mode 3 commits during the drag and
        // `endVectorStroke` never reads `currentVectorSamples` for it.
        if let vectorCanvas, strokeTool == .eraser, previewEraserMode == .cutToIntersection {
            if gestureIsUniversal {
                resolveUniversalIntersectionCut(at: point, own: vectorCanvas)
            } else {
                resolveIntersectionCut(at: point, in: vectorCanvas)
            }
            return
        }
        // Live feedback: a paint stroke's dabs, Mode 1's removal coverage, Modes 2/4's ordered list,
        // or ordinary Mode 3's current committed list inside its measured damage window.
        guard let scratch, !isNoScratchRole else { return }
        if strokeTool == .eraser, let vectorCanvas, previewEraserMode == .cutPoints {
            previewCutSpans(to: point, pressure: pressure, in: vectorCanvas, into: scratch)
        } else if strokeTool == .eraser, let vectorCanvas, previewEraserMode == .wholeStroke {
            previewWholeStrokes(to: point, pressure: pressure, in: vectorCanvas, into: scratch)
        } else {
            stampPath(to: sample, into: scratch)
        }
    }

    /// The two-sample step from the previous preview position to this one — the increment both
    /// cutting previews walk — or nil when the selection clip excludes this position.
    ///
    /// The selection clip is applied the same way `commitVectorStroke` applies it — see
    /// `StrokeGeometry.splitRuns`, which keeps only runs of consecutive *inside* samples, so a
    /// segment counts only when both its ends are inside. A sample that is the first inside one
    /// after an excluded stretch starts a new run, and previews as the lone dab that run will be.
    ///
    /// Positions and pressure only: the preview is a footprint walk, and nothing it reaches asks
    /// for a channel. `pressureOnly` says so rather than leaving it to a default.
    private func previewIncrement(to point: CGPoint, pressure: CGFloat) -> StrokeSamples? {
        let sample = VectorSample(x: point.x, y: point.y, pressure: pressure)
        let previous = lastPreviewSample
        lastPreviewSample = sample
        let increment: [VectorSample]
        if let clipPath = gestureClipPath {
            guard clipPath.contains(point) else { return nil }
            increment = previous.map { clipPath.contains($0.point) ? [$0, sample] : [sample] } ?? [sample]
        } else {
            increment = previous.map { [$0, sample] } ?? [sample]
        }
        return StrokeSamples(increment, channels: .pressureOnly)
    }

    /// Mode 4's live feedback is the ordered native display list with reached paint strokes removed.
    /// References keep their captured slots; the document changes only in `commitVectorStroke`.
    private func previewWholeStrokes(to point: CGPoint, pressure: CGFloat, in canvas: VectorCanvas,
                                     into scratch: StrokeScratch) {
        guard let increment = previewIncrement(to: point, pressure: pressure) else { return }
        guard let preview = canvas.wholeStrokePreviewElements(alongPath: increment, brush: profile.preset,
            size: gestureBrushSize, accumulating: &previewDoomed) else { return }
        _ = scratch.replaceVectorDisplay(elements: preview.elements, rewriting: preview.rewriting,
                                         damage: preview.damage, revision: canvas.documentVersion)
    }

    /// Mode 2's live feedback: render the ordered geometry that the lift is going to commit.
    ///
    /// **Not the eraser's footprint**, which is Mode 1's preview and is right only for Mode 1. Mode 2
    /// removes the parametric spans of a stroke's *centreline* that pass under the footprint — the
    /// stroke's whole width over those spans — and then gives each surviving piece a round end cap
    /// that grows back into the gap by the stroke's own radius. Cut a 40pt line with an 8pt eraser
    /// and the two caps meet: the layer gains an element and **not one pixel changes**. A footprint
    /// preview would show a nib-shaped notch and hand it back the instant the artist lifted off.
    ///
    /// `VectorCanvas.cutPreviewElements` uses the same lattice-preserving pieces and touched-stub
    /// rule as commit, retaining their original z-order among fills, images and stream references.
    ///
    /// **Nothing is mutated.** No element changes, `version` does not move, no render cache is
    /// dropped. Each update renders only its admitted damage window; the real cut still happens
    /// exactly once, in `commitVectorStroke`.
    ///
    private func previewCutSpans(to point: CGPoint, pressure: CGFloat, in canvas: VectorCanvas,
                                 into scratch: StrokeScratch) {
        guard let increment = previewIncrement(to: point, pressure: pressure) else { return }
        guard let preview = canvas.cutPreviewElements(alongPath: increment, brush: profile.preset,
            size: gestureBrushSize, accumulating: &previewCuts) else { return }
        _ = scratch.replaceVectorDisplay(elements: preview.elements, rewriting: preview.rewriting,
                                         damage: preview.damage, revision: canvas.documentVersion)
    }

    private var isNoScratchRole: Bool {
        if case .none = vectorScratchRole { return true }
        return false
    }

    /// One gesture step, bound to the stored cel this canvas actually belongs to. The manager's
    /// element-swap owner restores its pixels and invalidates that cel even after the view changes.
    private func registerVectorUndo(canvas: VectorCanvas, from: [VectorElement], to: [VectorElement]) {
        guard let layerID, let celID = contentRevisions.celID else { return }
        registerVectorUndo(canvas: canvas, from: from, to: to, layerID: layerID, celID: celID,
                           label: strokeTool == .eraser ? .erase : .brushStroke, damage: vectorGestureDamage)
    }

    /// The step for cel `celID` of `layerID`, whatever this view shows by the time it is registered — a stroke that
    /// landed after a Liquify lift (`landVectorStrokeAfterLiquify`) registers once the view may show another cel.
    private func registerVectorUndo(canvas: VectorCanvas, from: [VectorElement], to: [VectorElement],
                                    layerID: UUID, celID: UUID, label: HistoryActionLabel, damage: CGRect?) {
        guard let manager = canvasManager, let at = manager.celIndices(forCel: celID, inLayer: layerID),
              manager.layers[at.layer].cels[at.cel].vector === canvas else { return }
        manager.registerVectorElementsUndo(vectorCanvas: canvas, oldElements: from, newElements: to,
                                           layerID: layerID, celID: celID, label: label,
                                           swap: .addsAndRemoves(ink: damage))
    }

    /// **A brush stroke on the cel a Liquify lift is rewriting lands after it** (owner, Dec 7: drawn at once, never
    /// refused), as a raster stroke does (`commitRasterStroke`): its runs are added to the cel's ink as the lift left it
    /// — so Undo takes the stroke, then the Liquify.
    private func landVectorStrokeAfterLiquify(runs: [StrokeSamples], layerID: UUID, celID: UUID, manager: CanvasManager) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        brushColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        let color = CodableColor(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
        let strokes = runs.filter { !$0.isEmpty }.map {
            VectorStroke(brush: profile.preset, color: color, size: gestureBrushSize, opacity: profile.opacity,
                         samples: $0, seed: strokeSeed)
        }
        landVectorGestureAfterLiquify(manager: manager) { view, manager in
            guard !strokes.isEmpty, let canvas = manager.vectorCanvas(ofCel: celID, inLayer: layerID) else { return [] }
            let before = canvas.elements
            var damage: CGRect? = .null
            for stroke in strokes {
                canvas.addStroke(stroke)
                damage = Self.folding(damage, canvas.lastDamage)
            }
            view.registerVectorUndo(canvas: canvas, from: before, to: canvas.elements, layerID: layerID, celID: celID,
                                    label: .brushStroke, damage: damage)
            return [canvas]
        }
    }

    /// **An eraser started behind a lift lands after it** (`erasingBehindLift`): the path erases, in the artist's mode,
    /// the geometry the lift left — this cel's, or under the universal eraser every cel the eraser reaches then.
    private func landVectorEraseAfterLiquify(runs: [StrokeSamples], layerID: UUID, celID: UUID, manager: CanvasManager) {
        let brush = profile.preset, size = gestureBrushSize, opacity = profile.opacity
        let mode = vectorEraserMode, seed = strokeSeed, universal = gestureIsUniversal
        landVectorGestureAfterLiquify(manager: manager) { view, manager in
            if universal {
                return manager.commitUniversalErase(runs: runs, brush: brush, size: size, opacity: opacity,
                                                    mode: mode, seed: seed)
            }
            guard let canvas = manager.vectorCanvas(ofCel: celID, inLayer: layerID) else { return [] }
            let before = canvas.elements
            var damage: CGRect? = .null, changed = false
            for run in runs where !run.isEmpty {
                guard canvas.erase(alongPath: run, brush: brush, size: size, opacity: opacity, mode: mode,
                                   seed: seed) else { continue }
                changed = true
                damage = Self.folding(damage, canvas.lastDamage)
            }
            guard changed else { return [] }
            view.registerVectorUndo(canvas: canvas, from: before, to: canvas.elements, layerID: layerID, celID: celID,
                                    label: .erase, damage: damage)
            return [canvas]
        }
    }

    /// The shared tail of a vector gesture that lands after a Liquify lift. Its picture stays up by id; once the lift
    /// has landed `write` puts the gesture into the document (registering its undo step) and answers the canvases it
    /// changed, and the picture then waits for the base that shows it, as every vector stroke's does — or goes, when
    /// the gesture changed nothing this view shows. A lift that landed while the pen was down writes at once. Main
    /// never waits.
    private func landVectorGestureAfterLiquify(manager: CanvasManager,
                                               write: @escaping (StrokeCanvasView, CanvasManager) -> [VectorCanvas]) {
        let held = scratch.flatMap(holdWaitingStroke)
        Self.lastVectorGestureTrace = "\(vectorScratchRole.traceName),\(livePreviewFrames),\(gestureBaseRenders),"
            + "\(gestureRegressions),\(Int(gestureRingDiameter.rounded()))"
        waitingStrokes += 1
        let land: () -> Void = { [weak self, weak manager] in
            guard let self else { return }
            self.waitingStrokes -= 1
            let changed = manager.map { write(self, $0) } ?? []
            if let held {
                if let canvas = self.vectorCanvas, changed.contains(where: { $0 === canvas }) {
                    self.unlandedInk.awaitBase(id: held, version: self.contentRevisions.committed(canvas))
                } else {
                    self.unlandedInk.remove(id: held)
                }
            }
            self.refreshDisplay()
            if self.scratch == nil, self.waitingStrokes == 0 { self.onStrokeEnded?() }
        }
        endScratch()
        currentVectorSamples = StrokeSamples(channels: .captured)
        lastSampleTime = nil
        vectorElementsBeforeSnapshot = nil
        gestureIsUniversal = false
        erasingBehindLift = false
        refreshDisplay()
        if !manager.landAfterLiquify(land) { land() }
    }
}
