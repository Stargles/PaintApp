import SwiftUI
import UIKit

// MARK: - Selection

enum SelectionMode: String, CaseIterable, Identifiable {
    case lasso
    case automatic
    case rectangle
    /// **A tap on an object selects that object** — TODO (147), the owner: *"a new select mode which
    /// is simple: you just tap on anything and it selects whatever object you tapped on."* The only
    /// mode that names what it selects rather than a region of the canvas
    /// (`CanvasManager.selectObject(at:)`), so it is also the only one the loop's rule and the
    /// Add/Subtract switch have nothing to say about: its own picker, `TapComposition`, takes their
    /// place in the Select panel.
    case tap

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .lasso: return "Freehand"
        case .automatic: return "Automatic"
        case .rectangle: return "Rectangle"
        case .tap: return "Tap"
        }
    }
    var systemImage: String {
        switch self {
        case .lasso: return "lasso"
        case .automatic: return "wand.and.rays"
        case .rectangle: return "rectangle.dashed"
        case .tap: return "hand.tap"
        }
    }
}

/// What a drag on the Move box's corners does.
///
/// The Move box has Freeform, Uniform and Distort. Liquify is a separate brush tool (owner,
/// 2026-10-12); it moves ordinary ink directly and does not add a mode to the box.
///
/// `.distort` was the opposite kind of absence — *"coming"* rather than ruled out — and it arrived on
/// 2026-09-02 (LASSO_MOVE.md §3 stage 5). It moves each corner of the box on its own, which is a
/// **homography** and not any affine: `FloatingPiece.distortQuad` stores the four corners and
/// `Homography`/`ImageWarp` carry them, the same solver the perspective text box has used since
/// ADD_TEXT.md stage 5. `isImplemented` and the bar's *"Coming soon — acts like Uniform for now"*
/// caption went with it — there is no half-live case here any more.
///
/// **It reached the raster floating piece only until 2026-09-06**, on a measurement that had already
/// expired — a lassoed drawing takes a Distort now, through `VectorCanvas.mapping(_:through:)`'s
/// `Homography` overload and `VectorStroke.placement` (TODO item (12)). A **transformation layer**'s box
/// followed on 2026-09-06 with KEYFRAMES §8 stage 5b, which removed the linearisation its refusal
/// named. What is still refused is a float carrying a placed image or a video;
/// `CanvasManager.distortUnavailableReason` is where the bar says so and where the argument is
/// written down.
enum TransformMode: String, CaseIterable, Identifiable {
    case freeform
    case uniform
    case distort
    /// Pins bend the piece (TODO 12, PUPPET_WARP.md) — `CanvasManager+Puppet.swift`.
    case puppet

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .freeform: return "Freeform"
        case .uniform: return "Uniform"
        case .distort: return "Distort"
        case .puppet: return "Puppet"
        }
    }
}

// MARK: - How much of a folder a folder's Move carries

/// **Which cels a folder's Move moves** — TODO (135), the owner: *"If you click on edit on a folder
/// and then click on move, you can move everything inside the folder. However that only moves
/// everything that is in the current cel. Make the user have the option in the move menu for folders
/// … to select between moving things in all frames, or just that cel."*
///
/// **Chosen on the Move bar, which is where the artist is when they find out they need it**, and held on
/// `CanvasManager.folderMoveScope` beside Keep Stroke Width and Keep Full Precision — the same kind of
/// thing, a rule about what this Move writes — and, like them, not saved: it starts at This Cel in every
/// scene and every launch (TODO (176)'s ruling for the Move bar).
enum FolderMoveScope: String, CaseIterable, Identifiable {
    /// The cel each layer of the folder shows under the playhead — what a folder's Move was when it
    /// was built (TODO (71)), and the default.
    case thisCel
    /// Every cel of every layer in the folder, across the whole timeline, by the one map the box
    /// makes. A cel that spans several frames is one cel and is moved once.
    case allFrames

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .thisCel: return "This Cel"
        case .allFrames: return "All Frames"
        }
    }
}

// MARK: - One press of a fixed-angle rotate button

/// The arithmetic behind Rotate 45° / Rotate 90°, kept out of both the bar and the manager so it can
/// be asserted headlessly.
///
/// **Fixed-angle rotation composes onto whatever rotation the box already has** — it does not
/// re-derive from the pick-up state — because that is the only answer that leaves a freehand turn of
/// the green knob alone: re-deriving would mean tapping 45° after turning the piece by hand silently
/// threw the hand-turn away.
///
/// **But composition alone does not close a loop, and 45° is where that shows.** Eight presses must
/// leave the piece exactly where it started, and two separate things stop plain `rotation += π/4`
/// from managing it. Both are measured, not assumed — the figures below come from an exhaustive
/// sweep of 200 000 lift angles across `(-π, π]`, the whole range `atan2` can produce:
///
///  * **A whole turn is not the identity.** `π/4` is exact in binary (`Double.pi` scaled by 2⁻²) and
///    eight of them do sum to exactly `2 * .pi` — but `2π` is not `0`, and a box left holding `2π`
///    turns every subsequent comparison into a near-miss. Folding whole turns out with
///    `truncatingRemainder` fixes that, and is exact for a grid value: `fmod(2π, 2π)` is a true zero.
///  * **The running sum only lands on the grid for *some* starting angles.** From `lift == 0` it is
///    exact; from `lift == 1.1` it is not, and it comes back `1.100000000000001`. **13% of the range
///    is in that second group** (103 923 of 800 000 sweep cases across ±45° and ±90°), so a rotated
///    layer is a coin toss rather than an exotic case. The fix is to **re-quantise onto the
///    eighth-turn grid, measured from the lift** — so the grid is the artist's own starting angle —
///    whenever the composition lands within a whisker of it. With the snap the sweep is exact in all
///    800 000 cases.
///
/// **Bit-exact, not merely close** — which is what
/// `LassoMoveLogicTests.testEightPressesOfRotate45LandTheFloatExactlyWhereItStarted` asserts, on a
/// straight layer *and* on one rotated to 1.1 rad precisely because that angle is in the 13%.
///
/// The one case that is not bit-exact is a fixed-angle press composed onto a *freehand* rotation: the
/// running total is then off the grid, the snap does not fire, and eight presses accumulate a few
/// ulps. That is a rounding difference of about 1e-16 radians on a piece the artist has already
/// turned by hand, and closing it would mean carrying the button presses as an integer beside the
/// angle — which buys nothing anybody can see.
enum FixedAngleRotation {
    /// An eighth of a turn: 45°. Exact in binary, which is the whole reason the grid is eighths.
    static let unit: CGFloat = .pi / 4

    /// How far off the grid a composition may land and still be snapped back onto it. Six orders of
    /// magnitude above the ulps this is here to absorb, and eleven below anything an artist could
    /// have meant — 1e-9 rad is 6e-8 degrees.
    static let snapTolerance: CGFloat = 1e-9

    /// `rotation`, turned by `eighths` × 45°, re-quantised against `lift`.
    static func stepped(from rotation: CGFloat, lift: CGFloat, eighths: Int) -> CGFloat {
        var turned = (rotation - lift) + unit * CGFloat(eighths)
        let onGrid = (turned / unit).rounded() * unit
        if abs(turned - onGrid) <= snapTolerance { turned = onGrid }
        // Exact for a grid value — `fmod(2π, 2π)` is a true zero — so a whole turn returns the piece
        // to the angle it was lifted at rather than to that angle plus 2π.
        turned = turned.truncatingRemainder(dividingBy: 2 * .pi)
        return lift + turned
    }
}

/// **Which layers a selection acts on** — TODO (15), the owner: *"in the select menu make a switch
/// between this layer and all visible layers. In all layers it selects everything in the visible
/// layers."* `CanvasManager.selectionTargets(actedOnBy:in:)` is the one place it is read.
enum SelectionLayerScope: Equatable {
    /// The active layer only — what a selection has always meant.
    case thisLayer
    /// Every drawing layer (raster and vector) that reaches the canvas, through its folders, with a
    /// cel at the playhead.
    case allVisibleLayers
}

/// **How the next loop meets the one already on screen** — TODO (95), the owner: *"When the select
/// tool is used again while a selection already exists, then the new selection should be the boolean
/// union of the two. A toggle to make a boolean subtract would also be nice."*
///
/// The Select panel's rule row carries the switch (`SelectPanel.subtractToggle`);
/// `CanvasManager.finishSelection` is the one place it is read, so all three modes — a freehand
/// loop, a rectangle and the wand — compose the same way.
enum SelectionComposition {
    /// The new loop is added to what is selected. The default, and what a loop drawn with no
    /// selection up has always meant.
    case add
    /// The new loop is taken away from what is selected.
    case subtract

    /// What the step this loop leaves on the undo stack is called.
    var historyLabel: HistoryActionLabel {
        switch self {
        case .add: return .addToSelection
        case .subtract: return .subtractFromSelection
        }
    }
}

/// **How a tap in Select → Tap meets the objects already selected** — the owner, 2026-10-02: *"a slider
/// similar to cut/enclosed/touching for the tap that switches between single/add/subtract."* The
/// Select panel's rule row carries the picker in the membership picker's place
/// (`SelectPanel.tapCompositionPicker`) while Tap is the mode; `CanvasManager.selectObject(at:)` is the
/// one place it is read.
///
/// A tapped selection is a **set of objects on one cel** (`Selection.objects`), and the three rules are
/// the three things a tap can do to that set. They do not combine with a drawn loop: a loop is a region
/// and a set is not, so whichever was made last replaces the other (`CanvasManager.finishSelection`,
/// `selectObject(at:)`).
enum TapComposition: String, CaseIterable, Identifiable {
    /// The tapped object is the selection, and what was selected is put down. What Tap did before it had
    /// a picker, and the default — and the only rule that opens an object's own editor.
    case single
    /// The tapped object joins the selection.
    case add
    /// The tapped object leaves the selection.
    case subtract

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .single: return "Single"
        case .add: return "Add"
        case .subtract: return "Subtract"
        }
    }

    /// What the selected rule does, in the line under the picker — the membership picker's habit: the
    /// difference between three segments is not visible until something has been tapped.
    var explanation: String {
        switch self {
        case .single: return "A tap selects one object and puts down the last."
        case .add: return "A tap adds the object under it to the selection."
        case .subtract: return "A tap removes the object under it from the selection."
        }
    }

    /// The objects selected after a tap names `tapped`, with `current` selected before it.
    func result(of tapped: UUID, onto current: Set<UUID>) -> Set<UUID> {
        switch self {
        case .single: return [tapped]
        case .add: return current.union([tapped])
        case .subtract: return current.subtracting([tapped])
        }
    }

    /// What the undo step this tap leaves is called — a loop's rule (`SelectionComposition.historyLabel`):
    /// the tap that begins a selection makes one, whichever rule is picked, and an Add or a Subtract
    /// onto a set already up says which way the selection moved.
    func historyLabel(composedOnto current: Set<UUID>) -> HistoryActionLabel {
        switch self {
        case .single: return .makeSelection
        case .add: return current.isEmpty ? .makeSelection : .addToSelection
        case .subtract: return .subtractFromSelection
        }
    }
}

/// A finalized selection: a closed path in canvas point space.
///
/// **A drawn region belongs to the canvas, not to a layer or a frame** — TODO (185) and (187), the
/// owner: *"make the select stay when switching layers"*, and *"a drawn region survives every frame
/// step."* The loops, the rectangle and the wand's flood make a region, and a region is a place on the
/// paper: it follows the artist to whichever layer is active and to whichever frame the playhead is
/// on, and Move, Recolour, Clear and the paint clip act on the drawing that is there inside it. **It
/// carries no cel**, so there is nothing for a layer switch or a frame step to invalidate, and each
/// consumer pulls it back through the pose of the layer it is acting on (`layerSpacePath`,
/// `lassoLoops`) — which is what makes the same region mean the same place on the screen on a layer a
/// transformation layer carries somewhere else.
///
/// **A tapped set is the opposite** (`objects`): the artist named *those* objects, so it belongs to the
/// cel they live on and is put down when the active cel is anywhere else
/// (`CanvasManager.handleActiveContextChanged`) — a different layer, a step onto another drawing of the
/// layer, or onto a frame where the layer has none. A set cannot be carried to another drawing, because
/// its ids name nothing there.
///
/// **One path, however many loops made it** — TODO (95). A second loop is composed onto the first
/// with Core Graphics' own booleans (`composed(with:by:)`), and the result is a *normalized* path:
/// no overlapping or self-crossing subpaths, so the winding and even-odd rules agree on it. That is
/// what lets every consumer of a selection go on reading one `CGPath` exactly as it did — the ants,
/// `PixelOps.maskedPiece`'s clip, and the three membership rules `VectorCanvas.splitForLassoMove`
/// asks under `lassoFillRule` (LASSO_MOVE.md §5.23–§5.26) — with no set of loops to walk and no
/// second rule to keep in step with the first.
///
/// **A Tap selection is the same value with one more field** (`objects`): its path is the union of the
/// outlines of the objects the artist tapped (`VectorHitTest.outline(of:)`), and its loops answer for
/// those elements only (`LassoLoops`), so Move, Recolour, Clear, Edit and every other reader of a
/// selection act on the objects and on nothing lying under or inside their outlines.
struct Selection {
    var path: CGPath
    var bounds: CGRect
    /// The objects taps named, or nil for a selection drawn as a region — the loop modes' and the
    /// wand's. A set of tapped objects is not a region the next loop can be added to or taken from, and
    /// a region is not a set a tap can add to: each replaces the other.
    var objects: SelectedObjects? = nil

    /// Whether this is a drawn region rather than a tapped set.
    var isRegion: Bool { objects == nil }

    /// Whether the selection acts at `cel` of `layer` — nil for a layer with no drawing at the
    /// playhead, or no layer at all. A region acts everywhere, an empty frame included (a stroke drawn
    /// there makes the cel and must still be clipped); a tapped set acts on the cel its objects live on
    /// and nowhere else.
    func acts(onLayer layerID: UUID?, cel celID: UUID?) -> Bool {
        guard let objects else { return true }
        return objects.layerID == layerID && objects.celID == celID
    }

    /// This selection with `loop` added to it or taken from it — the composed path, normalized, and
    /// its bounds re-measured against the canvas exactly as a fresh loop's are. Nil when nothing is
    /// left: a subtract that swallowed the whole selection is a deselect, not an empty loop the
    /// artist is still holding.
    ///
    /// **Normalized before the boolean, not only after.** Core Graphics leaves `union` and
    /// `subtracting` undefined on a self-intersecting operand, and a lasso built from raw touch
    /// samples crosses itself the moment the artist loops back over their own line —
    /// `beginVectorLassoMove` makes the same argument for the same path one consumer down.
    func composed(with loop: CGPath, by composition: SelectionComposition,
                  within canvasRect: CGRect) -> Selection? {
        let rule = VectorCanvas.lassoFillRule
        let incoming = loop.normalized(using: rule)
        let merged: CGPath
        switch composition {
        case .add: merged = path.union(incoming, using: rule)
        case .subtract: merged = path.subtracting(incoming, using: rule)
        }
        let bounds = merged.boundingBoxOfPath.intersection(canvasRect)
        guard !bounds.isNull, bounds.width > 1, bounds.height > 1 else { return nil }
        var result = self
        result.path = merged
        result.bounds = bounds
        return result
    }
}

/// **What a tapped selection holds, and where** (`Selection.objects`): the cel and the ids of the
/// objects on it. Keyed by stable UUID rather than array index — indices shift (or get silently
/// reused) whenever `layers` is mutated, e.g. deleting the very layer a set lives on can leave
/// `currentLayerIndex` numerically unchanged while it now points at a different layer, which an
/// index-based stamp would wrongly treat as still valid.
struct SelectedObjects {
    var layerID: UUID
    var celID: UUID
    var elements: Set<UUID>
}

// MARK: - Floating piece

/// Position/scale/rotation/flip of a floating (not-yet-committed) piece of pixel content, in canvas
/// point space. Conceptually the same idea as the object-layer work's `LayerTransform`, extended
/// with independent scaleX/scaleY (Freeform's non-uniform stretch) and flip flags (Mirror H/V).
struct FloatingTransform: Equatable {
    var position: CGPoint
    var scaleX: CGFloat
    var scaleY: CGFloat
    var rotation: CGFloat // radians
    var flipH: Bool = false
    var flipV: Bool = false

    static let identity = FloatingTransform(position: .zero, scaleX: 1, scaleY: 1, rotation: 0)

    /// Maps the piece's own local space (centered on its own origin, unrotated, unflipped) into
    /// canvas space.
    var affineTransform: CGAffineTransform {
        CGAffineTransform.identity
            .translatedBy(x: position.x, y: position.y)
            .rotated(by: rotation)
            .scaledBy(x: scaleX * (flipH ? -1 : 1), y: scaleY * (flipV ? -1 : 1))
    }
}

enum FloatingPieceKind {
    /// Target cel == source cel; the source shows a transparent hole (a render-time preview, not
    /// yet written into the model) while this piece floats above it.
    case move
    /// Target is a newly-inserted layer; the source layer is left untouched (a true copy).
    case duplicate
    /// **A transformation layer's own pose** — KEYFRAMES.md §4.4, and the one kind that carries no
    /// pixels at all.
    ///
    /// A transformation layer holds none (`leafSnapshots` elides it exactly as it does a grading
    /// layer), so there is nothing to lift, nothing to leave a hole behind, and nothing to bake. The
    /// piece is a **handle**: the canvas frame, drawn as a box the artist drags, whose pose is
    /// written live onto `Layer.transform` so the content underneath moves through the real render
    /// path rather than through a bitmap preview of it. That is what §2.3 asks for in the first
    /// place — *"re-poses the vector objects below it, rather than resampling the composited pixels
    /// below it"* — so a preview built by resampling would be a picture of the wrong feature.
    case containerPose
    /// **A Duplicate Offset's box** — TRANSFORM_LAYER.md §3.4's *"A Move box as a writer"*, TODO (61)
    /// stage 6, and the second kind that carries no pixels.
    ///
    /// The effect's copy is posed by five scalars (`Effect.DuplicateOffset`: offset x/y, scale x/y,
    /// rotation) that are ordinary keyable `EffectParameter`s, and this box is a **second writer**
    /// onto them beside the settings bar's sliders: it comes up *at the copy's current pose* (the
    /// frame, slid, scaled and turned by the five — a `FloatingTransform` holds exactly those), the
    /// drag writes the five live so the render draws the copy moving, and the commit routes them
    /// through `applyEffectParameterEdit` as one undo step. Distort is refused by this kind
    /// (`distortUnavailableReason`) for a placed image's reason: five scalars cannot hold a keystone.
    case effectBox

    /// Whether a corner drag in Distort mode may pull this piece's corners. False for the effect
    /// box alone — `CanvasManager.distortUnavailableReason` carries the sentence.
    var acceptsDistort: Bool { self != .effectBox }

    /// Whether the piece is lifted pixels — a Move's or a Duplicate's bitmap — rather than a box over a
    /// pose or a grade.
    var carriesPixels: Bool { self == .move || self == .duplicate }
}

/// **One gesture on a Move box** — a drag of a lifted bitmap's, a transformation layer's or a Duplicate
/// Offset's box, or one press of Mirror, Rotate or Reset: the frame it was made on, where the box was
/// when it began, and where the finger has it now. Held on `CanvasManager.boxNudge`.
///
/// **Opened when the gesture begins and settled when it ends** (`CanvasManager.settleBoxNudge`), never
/// held between gestures: the box stays up across scrubs, Add Keys, graph-editor edits and undo, each
/// of which writes the very layer it is over, so its commit routes the gesture's own travel onto the
/// document as it stands at the lift and nothing older (TODO (153)).
///
/// **Neither box writes anything until then.** A transformation layer's pose under the finger is held
/// off the document (`CanvasManager.livePose`, TODO (164)) — the graph-node drag's mechanism — so the
/// canvas re-poses its bands from it with no SwiftUI pass; a Duplicate Offset's grade is held the same
/// way (`HeldGrade`, TODO (179)) and the canvas composites the whole frame from it, since a rim is the
/// original's coverage minus the moved copy's and no transform of a band can draw it. There is nothing
/// in the document to put back: Undo pressed mid-drag acts on the steps, and a save mid-drag saves the
/// document as it was.
///
/// **A lifted bitmap's gesture is its travel alone** (TODO (179)): the overlay draws the piece where the
/// finger has it and the canvas moves the ants with it, and the `@Published` piece learns the travel at
/// the lift — one SwiftUI pass a drag rather than one a tick. Setting the piece down mid-drag lands it
/// where the box is (`commitFloatingPieceIfNeeded`).
struct BoxNudge {
    struct Report {
        let time: TimeInterval
        let transform: FloatingTransform
        let distortQuad: Quad?
    }

    /// The frame the gesture was made on — the frame its commit routes at, wherever the playhead is
    /// when it settles.
    let frame: Int
    /// The box as the gesture found it. A container gesture carries the content through the box's
    /// travel **from here** (`CanvasManager.containerPose(_:movedBy:in:)`), so a second drag composes
    /// onto what the first one committed.
    let originTransform: FloatingTransform
    let originQuad: Quad?
    /// Where the finger has the box now — `FloatingPiece.transform` and `distortQuad` as they will be
    /// when the gesture settles.
    var transform: FloatingTransform
    var distortQuad: Quad?

    /// Exact box travel during the take, which may land as an ordinary Move if it yields no curve.
    /// The recorded pose samples include the playhead's animation and cannot reconstruct this travel.
    var takeReports: [Report] = []
}

/// **A raster Move's lift on its lane** (`CanvasManager.moveLift`): what the lift read, so its landing can tell the artist
/// has not moved on. The lift writes nothing, so anything started meanwhile — another edit, a tool or layer switch, a
/// second press of Move, Undo — simply cancels it (SCHEDULER.md rule 4).
struct MoveLift {
    let layerID: UUID
    let celID: UUID
    let frame: Int
    let source: CelContentIdentity
    let selectionPath: CGPath?
    let cancel = CancelToken()

    /// The cut the lane answers: the piece cropped to its box, the cel with the hole, and the box in canvas points.
    struct Cut {
        let piece: UIImage
        let remainder: RasterSource
        let bounds: CGRect
    }
}

/// **A raster piece on its way down** (`CanvasManager.moveSetDown`): the piece as it is set down, the cel it lands in
/// as the set-down read it, and what waits for it. The piece stays up meanwhile; the job draws it into its cel on the
/// set-down's lane (BUGS.md Dec 6: on main it took 40–104 ms at 5000²). Edits follow a Liquify lift's rules
/// (LIQUIFY.md §8.3): a tool switch passes, a raster stroke is drawn at once and lands after, every other edit is
/// refused out loud until it lands, a save waits, and Undo takes the Move back.
struct MoveSetDown {
    let piece: FloatingPiece
    let targetLayerID: UUID
    let targetCelID: UUID
    /// The target cel as the set-down read it: the landing writes only over this.
    let source: CelContentIdentity
    let oldRaster: RasterLayerTexture
    let oldBaked: RasterSource?
    let cancel = CancelToken()
    /// The Move bar's Duplicate: the piece is drawn into its cel and stays floating. A door that asks for it
    /// down meanwhile sets `putsDownAfter`.
    var stamps = false
    var putsDownAfter = false
    /// What runs once it has landed or ended, in order — saves, strokes drawn meanwhile, an Undo behind them.
    var waiters: [() -> Void] = []
    /// How many strokes drawn meanwhile wait to land after it.
    var landingsBehind = 0
}

/// A piece of pixel content lifted out for interactive move/resize/rotate, not yet committed back
/// into a `Cel.bakedImage`. Purely transient UI state — never persisted (see `CanvasManager.
/// commitFloatingPieceIfNeeded`, called before saving and whenever the layer/frame changes).
/// Keyed by stable UUID rather than array index — see `Selection`'s doc comment for why.
struct FloatingPiece {
    var kind: FloatingPieceKind
    var sourceLayerID: UUID
    /// **Nil for a `.containerPose` box, which genuinely has no cel** — and that is a statement about
    /// where the payload lives rather than a convenience.
    ///
    /// A container pose is stored on `Layer.transform`, keyed in *absolute document frames*, and
    /// `RenderTree.renderNodes` reads it with no cel test whatsoever — so the pose is in force at
    /// every frame of the document, including frames no block of this layer covers. The two pixel
    /// kinds are the opposite: they lift out of one cel and bake back into one, so for them this is
    /// always present.
    ///
    /// It used to be non-optional, and `beginContainerPoseMove` therefore demanded a cel it had no
    /// use for. That is the whole of the silent refusal the owner hit: create the transformation
    /// layer early, draw out past the end of the block `addValueLayer` stamped at creation, park the
    /// playhead out there, and Move did nothing and said nothing — at a frame the renderer was posing
    /// perfectly well. A nil here is the honest answer, and every reader below already copes with it.
    var sourceCelID: UUID?
    var targetLayerID: UUID
    var targetCelID: UUID?

    /// The extracted content, cropped to its own bounding box: `pieceImage`'s bounds map directly
    /// onto `baseSize` centered at the origin, before `transform` is applied.
    var pieceImage: UIImage
    var baseSize: CGSize

    /// What the source cel should render instead of its real `bakedImage`/`drawing` while this piece
    /// is floating. Nil for `.duplicate`, where the source isn't touched at all.
    var remainderPreview: RasterSource?

    /// The cel already holds everything but this piece — a Duplicate has stamped it — so the piece is a copy
    /// still to be written, and Clear has nothing to take from the cel.
    var celHoldsRemainder = false

    var transform: FloatingTransform
    /// `transform` as the lift produced it. Every canvas-space delta the piece has travelled is
    /// measured from here — today, the one transform that carries the marching ants along with it.
    var liftTransform: FloatingTransform
    var mode: TransformMode

    /// **The pose the layer this piece lands on is shown through, taken at the lift** — TODO (124)'s
    /// follow-up (`CanvasManager.inkPose`), nil where nothing poses it. The piece is lifted from what
    /// the canvas shows, floats where the artist sees it, and is written back through this map's
    /// inverse (`commitFloatingPieceIfNeeded`), so a piece set down lands under the pen and not a
    /// pose away from it. Read at the lift rather than at the bake because the bake can come after the
    /// playhead has moved, which is the frame this was resolved at.
    var landingPose: PoseMap?

    /// **Distort's four corners, in the piece's own local (centred, untransformed) space** — nil for
    /// a piece nobody has distorted, which is `Quad.rect(localBox)` exactly. LASSO_MOVE.md §3 stage 5.
    ///
    /// **It holds the projective residue and nothing else, which is why every other control is
    /// untouched by it.** `transform` stays the whole of the affine pose — Move, the corner scale,
    /// the rotate knob, Rotate 45°/90° and both Mirrors all write it and none of them knows this
    /// field exists — and the full local-to-canvas map is this quad carried through
    /// `transform.affineTransform`. That is the same split stage 3d struck for text (§5.18: the
    /// uniform part scales the layout, "the residual stays in `corners`"), and the same one stage 3c
    /// struck for a placed image, which stores its shape *beside* its `LayerTransform` rather than
    /// inside it.
    ///
    /// **Nil is not merely a default, it is a measured identity.** A quad that is still the plain
    /// rectangle solves through `Homography(rect:to:)` to `g` and `h` of **exactly zero** — which is
    /// what makes `affine()` answer rather than refuse — and lands its corners on the affine's own
    /// answer to within **4.5e-13** across ±3 rad, scales from 0.05 to 8 and both mirrors
    /// (`tools/distort_seam_ab.swift`, MEASURED 2026-09-02). So the two paths meet at the seam
    /// instead of diverging at it, and keeping the affine draw for an undistorted piece is a choice
    /// about which resampler runs, not a hedge against the solver.
    ///
    /// Transient like everything else on this type — a floating piece is never persisted (see the
    /// type's own doc comment), so Distort owes no file-format change at all.
    var distortQuad: Quad?

    /// **What a `.containerPose` box actually poses** — a transformation layer, and nil on every
    /// other kind. **And which grade home an `.effectBox` writes** — the same `KeyframeTarget` naming
    /// a value layer or a graded folder, because the two questions have one answer type and a second
    /// field typed the same way would be a second place for them to disagree. (A `.containerPose`
    /// box never names a folder: a folder poses nothing since TODO (71).)
    ///
    /// **`sourceLayerID`/`targetLayerID` still name the layer that was current when the box went up,
    /// even when this names a folder's grade**, and that is bookkeeping rather than a second address
    /// for the same thing. Those two fields are what `handleActiveContextChanged` compares against
    /// `currentLayerIndex`'s own id to decide whether the box survives a scrub — *when* this box was
    /// raised, not *what* it poses — so a box auto-commits under the same "did the active layer/cel
    /// change" rule, and no field that is typed and named for a layer ever has to hold anything but
    /// one. This field is what `holdContainerBoxPose`, `commitContainerNudge` and every writer
    /// downstream of them read instead.
    var containerTarget: KeyframeTarget?

    /// The rectangle the piece's bitmap occupies in its own local space: `baseSize`, centred on the
    /// origin. `pieceImage`'s texel (0,0) is its `minX`/`minY` corner — which is the correspondence
    /// `PixelOps.render(floatingPiece:into:)` draws by and `homography` solves against.
    var localBox: CGRect {
        CGRect(x: -baseSize.width / 2, y: -baseSize.height / 2,
               width: baseSize.width, height: baseSize.height)
    }

    /// The four corners the piece actually has in its own local space — the stored quad, or the box.
    var localQuad: Quad { distortQuad ?? Quad.rect(localBox) }

    /// **Where the piece's four corners are in canvas space, and the single source of truth for it.**
    /// The outline, the corner handles, the tap-away bounds, the live `CATransform3D` and the bake's
    /// warp all read this one value, so none of them can come to disagree about where the piece is.
    var canvasQuad: Quad { localQuad.mapped(by: transform.affineTransform) }

    /// **The whole local-to-canvas map, from the bitmap's own texel box onto `canvasQuad`** — the
    /// matrix the live preview shows the piece under (`Homography.catransform3D`) and the matrix the
    /// bake warps it through (`ImageWarp.warpedImage`).
    ///
    /// **One accessor rather than two, because "the preview and the bake agree" is otherwise a
    /// promise instead of a fact.** LASSO_MOVE.md §5.17 records the price of the other arrangement
    /// one stage back: a Freeform stretch's latched bitmap is a *bounded* approximation of its bake,
    /// and the latch has to be dropped at every gesture end to stop the error accumulating. Distort
    /// on a raster piece has no such gap — a `CATransform3D`'s `m14`/`m24` express exactly the same
    /// projective divide `Homography.map` performs, and the two were MEASURED agreeing to **0.0** over
    /// the box's interior, across ±3 rad and both mirrors (`tools/distort_seam_ab.swift`, 2026-09-02). What differs between preview and bake is the
    /// resampling filter, which is what already differs for a plain scale.
    ///
    /// Nil for a quad no homography can be drawn through — a collapsed or self-crossed box. The drag
    /// cannot produce one (`FloatingDistortDrag` refuses the delta), so this is the guard rather than
    /// a case anything reaches.
    var homography: Homography? {
        Homography(rect: CGRect(origin: .zero, size: baseSize), to: canvasQuad)
    }

    /// Bounding box of the transformed piece in canvas space — used to hit-test "tap outside to
    /// commit" and to lay out handles. Bit-identical to what it was before Distort for an
    /// undistorted piece: the same four local corners through the same `affineTransform`, min and max
    /// being blind to the order they arrive in.
    var transformedBounds: CGRect { canvasQuad.boundingBox }

    /// **Where the marching ants have travelled to**: the canvas-space map from where this piece's
    /// outline was lifted onto where the piece is now.
    ///
    /// **`.warped` exists because a `CGAffineTransform` cannot express a 4-corner projective warp at
    /// all**, and the ants were being handed one anyway —
    /// `liftTransform.affineTransform.inverted().concatenating(transform.affineTransform)`, which
    /// never read `distortQuad`. `FloatingPieceOverlayView`'s dashed outline is drawn from
    /// `canvasQuad`, so a distorted piece showed the artist a correct foreshortened box and an
    /// un-warped rectangle of ants over the same ink, and the disagreement reads as a bug in the
    /// warp rather than in the outline that is wrong.
    ///
    /// **The affine arm is kept rather than folded into the projective one**, and not only for the
    /// free `CALayer` transform. The two arms are equal to about 1e-13 and that is not good enough
    /// here: `setLiveSelectionTransform` decides whether to show the exterior hatch by asking
    /// whether the map `isIdentity`, so a piece resting at its lift has to produce **exactly** the
    /// identity or the hatch never comes back.
    var antsMap: FloatingAntsMap {
        let lift = liftTransform.affineTransform
        guard distortQuad != nil,
              abs(lift.a * lift.d - lift.b * lift.c) > Quad.epsilon,
              // The projective residue on its own, in local space: `localBox` onto `localQuad`.
              let residue = Homography(rect: localBox, to: localQuad) else {
            return .affine(lift.inverted().concatenating(transform.affineTransform))
        }
        return .warped(Homography(transform.affineTransform) * residue * Homography(lift.inverted()))
    }
}

/// See `FloatingPiece.antsMap`. Two cases rather than one `Homography`, because the affine one has
/// to be exact.
enum FloatingAntsMap: Equatable {
    case affine(CGAffineTransform)
    case warped(Homography)

    /// Where a point of the lifted outline is now.
    func point(_ p: CGPoint) -> CGPoint {
        switch self {
        case .affine(let t): return p.applying(t)
        case .warped(let h): return h.map(p) ?? p
        }
    }
}

// MARK: - One corner of a distorted box, dragged

/// A Distort corner drag in flight — **`TextFrameDrag`'s distort arm, for the raster floating
/// piece**, and deliberately the same three rules: the corner goes where the finger is, the other
/// three stay exactly where they were, and a delta that would make an undrawable quad is refused
/// rather than clamped. KEYFRAMES.md §8's stage-5b row names that function as the gesture a raster
/// Distort should be, and this is it.
///
/// **What is shared is `Homography.isValidQuad`, and that is the right amount.** `TextFrameDrag`
/// cannot be called with a floating piece: it is built from a `TextFrame` and writes three of its
/// fields back — `corners`, `autoSize` and the derived `mode` — none of which a bitmap has. What the
/// two genuinely share is the refusal, one predicate in `Deform` asked by both, and the line around
/// it is `quad[corner] = point`. Extracting that into a third function would be a wrapper, not a
/// seam.
///
/// **The one real difference is which space the corners live in, and it follows from what each type
/// holds.** A `TextFrame`'s corners *are* canvas points, because a text box has no separate affine —
/// the corners are its whole pose. A floating piece has `transform`, so its corners hold the
/// projective *residue* and nothing else, in the piece's own space, and the affine composes on top.
/// Storing them in canvas space instead would put the piece's position in two fields at once, and
/// every one of Move, Rotate 45°, Mirror and Reset would have to write both.
///
/// **Latched at touch-down**, for `ObjectTransformDrag`'s reason rather than for tidiness: the
/// artist can pinch-zoom mid-drag, and a reference frame recomputed per delta would let the second
/// finger move the thing the first is measured against. Pure — driving one delta or sixty gives the
/// same answer for the same final point.
///
/// **It works in the piece's *local* space and the validity test is taken there**, which is what
/// makes a distort independent of the pose it was made in: `Homography.isValidQuad`'s terms are
/// convexity, simplicity, an area floor and positive box-corner weights, and an invertible affine
/// preserves all four (weights identically — an affine's third matrix row is `[0 0 1]`, so composing
/// one leaves the projective row untouched). MEASURED across 6,396 pose/quad pairs spanning ±3 rad,
/// both mirrors and scales from 0.05 to 8: **zero disagreements** between asking the local quad and
/// asking the canvas one (`swiftc -O`, 2026-09-02).
struct FloatingDistortDrag: Equatable {

    /// The quad when the finger went down, in the piece's local space.
    let startQuad: Quad
    /// `baseSize` — the source box the homography is solved against, and the units the area floor is
    /// measured in.
    let boxSize: CGSize
    /// Which corner is moving, in `Quad`'s own order: 0 top-left, 1 top-right, 2 bottom-right,
    /// 3 bottom-left. The other three are not written at all.
    let corner: Int
    /// Canvas space back into the piece's local space, latched. The pose is the drag's reference
    /// frame, so it is taken once.
    let canvasToLocal: CGAffineTransform

    /// Nil for a corner index outside 0...3, a degenerate box, or a pose with no inverse — none of
    /// which the overlay can hand it, so the failure is the type refusing to exist rather than a
    /// drag that produces nonsense.
    init?(piece: FloatingPiece, corner: Int) {
        guard (0...3).contains(corner),
              piece.baseSize.width > Quad.epsilon, piece.baseSize.height > Quad.epsilon else { return nil }
        let affine = piece.transform.affineTransform
        guard abs(affine.a * affine.d - affine.b * affine.c) > .ulpOfOne else { return nil }
        self.startQuad = piece.localQuad
        self.boxSize = piece.baseSize
        self.corner = corner
        self.canvasToLocal = affine.inverted()
    }

    /// The quad this drag produces with the finger at `canvasPoint`, **or nil when that quad is not
    /// one a homography can be drawn through**.
    ///
    /// Nil rather than a clamp to the last valid quad, which is `TextFrameDrag.distortedFrame`'s
    /// answer and the one that keeps this function pure: "the last valid quad" depends on the path
    /// the finger took, so two drags ending on the same point would produce two different boxes.
    /// ADD_TEXT.md §1 is explicit about how the refusal reads — the handle "will feel like it
    /// sticks", and rendering garbage or flipping the box through the horizon are both worse.
    func quad(draggedTo canvasPoint: CGPoint) -> Quad? {
        var moved = startQuad
        moved[corner] = canvasPoint.applying(canvasToLocal)
        guard Homography.isValidQuad(moved, boxSize: boxSize) else { return nil }
        return moved
    }
}

// MARK: - One corner or edge of a floating piece, scaled

/// A Uniform/Freeform resize drag in flight — the **affine** arm of the same grips
/// `FloatingDistortDrag` serves in Distort, latched at touch-down for the same reason and pure for
/// the same one.
///
/// **It works from the piece's own four corners (`localQuad`), not from its box, and that is the
/// defect it exists to fix.** `distortQuad` is cleared only by Reset — `setTransformMode` writes
/// `mode` and leaves the corners alone, deliberately: `layoutFromPiece` hides the *edge* grips for
/// a distorted piece in Freeform rather than un-distorting it, so a distorted piece under a
/// non-Distort mode is a state the overlay is written to support. The corner grips are drawn on
/// `canvasQuad` in every mode. But the anchor was latched from `Quad.rect(localBox)`, so in that
/// state the drag measured from a corner of the **plain box** while the artist's finger was on a
/// corner of the **distorted quad**, and `resizeFromAnchor` re-derived the scale from that mismatch
/// on the first delta: the piece snapped the instant the drag began, by exactly the amount the
/// corner had been distorted.
///
/// ## Why the fix is here and not a `distortQuad = nil` in `setTransformMode`
///
/// Clearing the corners on a mode switch would fix the jump by deleting the artist's work: tapping
/// Uniform to nudge a scale would silently flatten a distort with no undo step to take it back
/// (a raster Move puts one step on the stack, at the bake — see `resetFloating`). It would also
/// contradict the `showEdgeHandles` line, which is already written for exactly this mixed state.
/// Reset is the one thing that takes a distort back, and it says so where it does it.
///
/// ## The arithmetic, and why it is a generalisation rather than a change
///
/// The old code read: scale magnitudes are `|anchor→finger|` over the **box** extents, and the new
/// centre is the midpoint of anchor and finger. Written against `u = movingLocal - anchorLocal` —
/// the quad's own diagonal, or the box's own opposite-edge span — both become one expression, and
/// for `distortQuad == nil` that expression reduces to the old one **exactly**, sign for sign,
/// including the crossover case where the finger passes the anchor and the piece changes side
/// without mirroring. `FloatingResizeDragLogicTests` pins that reduction across corners, edges,
/// rotations, flips and both modes rather than leaving it as this paragraph's claim.
struct FloatingResizeDrag: Equatable {

    /// The pose when the finger went down. Everything is measured from here, so driving one delta
    /// or sixty gives the same answer for the same final point.
    let start: FloatingTransform
    /// The point the finger is dragging, in the piece's own local space: a quad corner for a corner
    /// drag, a box edge midpoint for an edge drag.
    let movingLocal: CGPoint
    /// The point the drag is anchored on, in the piece's own local space — the corner or edge
    /// opposite `movingLocal`.
    let anchorLocal: CGPoint
    /// `anchorLocal` in canvas space, latched at touch-down.
    let anchor: CGPoint
    /// Both axes scale together (Uniform) rather than independently (a Freeform corner).
    let uniform: Bool
    /// Which single axis a Freeform **edge** drag writes — true horizontal, false vertical. Nil for
    /// a corner drag, which writes both.
    let axisIsHorizontal: Bool?

    /// A corner drag. `index` is `Quad`'s own order: 0 top-left, 1 top-right, 2 bottom-right,
    /// 3 bottom-left — the same order the grips are laid out in.
    init?(piece: FloatingPiece, corner index: Int) {
        guard (0...3).contains(index) else { return nil }
        let quad = piece.localQuad
        self.init(piece: piece, movingLocal: quad[index], anchorLocal: quad[(index + 2) % 4],
                  uniform: piece.mode != .freeform, axisIsHorizontal: nil)
    }

    /// An edge drag: 0 top, 1 right, 2 bottom, 3 left. Freeform only, and only for an undistorted
    /// piece — a distorted box's edges have no single axis to move along, which is why
    /// `layoutFromPiece` hides these grips — so the box is the right source for both points here.
    init?(piece: FloatingPiece, edge index: Int) {
        guard (0...3).contains(index) else { return nil }
        let hw = piece.baseSize.width / 2, hh = piece.baseSize.height / 2
        let local = [CGPoint(x: 0, y: -hh), CGPoint(x: hw, y: 0),
                     CGPoint(x: 0, y: hh), CGPoint(x: -hw, y: 0)]
        self.init(piece: piece, movingLocal: local[index], anchorLocal: local[(index + 2) % 4],
                  uniform: false, axisIsHorizontal: index == 1 || index == 3)
    }

    private init(piece: FloatingPiece, movingLocal: CGPoint, anchorLocal: CGPoint,
                 uniform: Bool, axisIsHorizontal: Bool?) {
        self.start = piece.transform
        self.movingLocal = movingLocal
        self.anchorLocal = anchorLocal
        // The anchor follows the same affine pose as the floating piece, including its position,
        // rotation, independent scales and flips.
        self.anchor = anchorLocal.applying(piece.transform.affineTransform)
        self.uniform = uniform
        self.axisIsHorizontal = axisIsHorizontal
    }

    /// The lower bound on either scale. The drag clamps rather than refusing — unlike
    /// `FloatingDistortDrag`, which has a quad to invalidate; a scale has only a floor.
    static let minimumScale: CGFloat = 0.02

    /// The pose this drag produces with the finger at `canvasPoint`.
    func transform(draggedTo canvasPoint: CGPoint) -> FloatingTransform {
        let r = start.rotation
        let dx = canvasPoint.x - anchor.x, dy = canvasPoint.y - anchor.y
        // The anchor→touch vector, un-rotated into the piece's own axes.
        let localW = dx * cos(-r) - dy * sin(-r)
        let localH = dx * sin(-r) + dy * cos(-r)

        // The span the drag is measured against: the quad's own diagonal for a corner, the box's own
        // opposite-edge span for an edge. `±baseWidth`/`±baseHeight` for an undistorted piece, which
        // is what makes this a generalisation of the box arithmetic rather than a replacement.
        let spanX = movingLocal.x - anchorLocal.x
        let spanY = movingLocal.y - anchorLocal.y

        // An axis is written when this drag writes it *and* the span along it is non-degenerate. A
        // degenerate span is the edge drag's own other axis by construction; on a distorted quad it
        // is a diagonal that happens to run straight up the local y axis, and there the handle
        // simply keeps the scale it had — `FloatingDistortDrag`'s "the handle feels like it sticks",
        // for the one axis rather than for the whole quad.
        let writesX = axisIsHorizontal != false && abs(spanX) > Quad.epsilon
        let writesY = axisIsHorizontal != true && abs(spanY) > Quad.epsilon
        let rawX = writesX ? localW / spanX : start.scaleX
        let rawY = writesY ? localH / spanY : start.scaleY

        var updated = start
        var magnitudeX = max(abs(rawX), Self.minimumScale)
        var magnitudeY = max(abs(rawY), Self.minimumScale)
        if uniform {
            let s = max(magnitudeX, magnitudeY)
            magnitudeX = s; magnitudeY = s
        }
        if writesX { updated.scaleX = magnitudeX }
        if writesY { updated.scaleY = magnitudeY }

        // **The centre, placed so the anchor stays under the anchor.** `-signed · anchorLocal` is
        // the old `(localW >= 0 ? 1 : -1) * scaleX * baseW / 2` with the box substituted out: the
        // sign of the raw ratio carries both which corner is being dragged and whether the finger
        // has crossed the anchor, which is what the old expression's `sign(localW)` was doing for
        // the one corner arrangement it could see. The flip flags are deliberately **not** folded in
        // here, exactly as they were not before — `affineTransform` applies them to the piece and
        // this term is the piece's centre, not one of its corners.
        let signedX = (rawX < 0 ? -1 : 1) * magnitudeX
        let signedY = (rawY < 0 ? -1 : 1) * magnitudeY
        let localHalfW = -signedX * anchorLocal.x
        let localHalfH = -signedY * anchorLocal.y
        updated.position = CGPoint(x: anchor.x + localHalfW * cos(r) - localHalfH * sin(r),
                                   y: anchor.y + localHalfW * sin(r) + localHalfH * cos(r))
        return updated
    }
}

// MARK: - What the loop catches

/// The Select panel's voice for the three membership rules (TODO item (23)). The rule belongs to
/// the selection, so these sentences name no tool: Move and Recolour obey the same choice.
extension LassoMembership {
    var selectionExplanation: String {
        switch self {
        case .enclosed: return "Only what lies completely inside the loop."
        case .cutting:  return "Cuts at the loop, and takes what is inside."
        case .touching: return "Anything the loop touches, whole."
        }
    }
}

// MARK: - CanvasManager operations

extension CanvasManager {
    /// Resolves a stable layer UUID back to its current array index — `layers` gets reordered/
    /// spliced by delete, insert, and (eventually) drag-to-reorder, so callers holding onto a
    /// `Selection`/`FloatingPiece`'s ID must re-look-up the index every time rather than caching it.
    func layerIndex(ofID id: UUID) -> Int? {
        layers.firstIndex { $0.id == id }
    }

    /// Called whenever `currentLayerIndex`/`currentFrame` change (see the `didSet`s in
    /// CanvasManager.swift), and explicitly by `deleteLayer` since it can leave
    /// `currentLayerIndex`'s numeric value unchanged while the layer it now points at is a
    /// different one (no `didSet` fires in that case). A pending floating piece is committed —
    /// never silently discarded — if the active cel actually changed. A selection is put down by the
    /// rule on `Selection`: **a drawn region follows the artist to another layer and to another frame**
    /// (TODO (185), (187)) and is never put down here; a tapped set is put down by any move off the cel
    /// its objects live on. A held drawing keeps its Move box through a scrub: accepted movement
    /// lands at its old shown time, then the same IDs are prepared for the incoming time.
    @discardableResult
    func handleActiveContextChanged(proposingFrame proposedFrame: Int? = nil) -> Bool {
        let incomingFrame = proposedFrame ?? currentFrame
        // A held folder nudge belongs to its accepted frame. Refuse before any edit settlement,
        // render preparation or publication; the public playhead has not moved.
        if incomingFrame != currentFrame, vectorFloat?.folder != nil, moveBoxIsTouched { return false }
        // A still-adjustable fill or shape can't follow the user to another cel — bake both here so
        // they land as committed steps on the global history, against the cel they were drawn on,
        // before the active context moves off it.
        guard beginCanvasEdit() else { return false }
        let activeLayerID = layers.indices.contains(currentLayerIndex) ? layers[currentLayerIndex].id : nil
        let activeCelID = self.activeCelID(inLayer: currentLayerIndex, atFrame: incomingFrame)
        // One transient walk for every displayed-context consumer in this transition. Container and
        // effect boxes retain their document-time target contract.
        let walk = (vectorFloat != nil || drawingPuppetIsUp || floatingPiece?.kind == .move || selection?.objects != nil
                    || selectionEdit != nil) ? renderTreeAndPoses(atFrame: incomingFrame) : nil
        let incoming = walk.flatMap { displayedCel(inLayer: currentLayerIndex, atFrame: incomingFrame, in: $0) }
        let shownCelID = incoming.map { layers[currentLayerIndex].cels[$0.index].id }
        // A one-cel Move or Puppet is put down when the artist leaves the cel it acts on.
        func leaves(layerID: UUID, celID: UUID) -> Bool { !(layerID == activeLayerID && celID == shownCelID) }
        if let piece = floatingPiece {
            let celID = piece.kind == .move ? shownCelID : activeCelID
            let stillTargeted = piece.targetLayerID == activeLayerID && piece.targetCelID == celID
            if !stillTargeted, !recordingOwnsMoveBox, !commitFloatingPieceIfNeeded() { return false }
        }
        // The lasso move's float, on the same rule and for the same reason. Explicit rather than
        // inherited: `beginCanvasEdit()` above deliberately does not settle floats, so a float left
        // here would keep its ids suppressed on a cel the artist has walked away from — artwork in
        // the document that renders nowhere.
        if let float = vectorFloat {
            if float.spansLayers {
                // A spanning Move (TODO 15) belongs to no one layer: only leaving the frame sets it down.
                if incomingFrame != currentFrame { guard commitVectorFloatIfNeeded() else { return false } }
            } else if let folder = float.folder {
                if incomingFrame != currentFrame {
                    // A folder owns its ID/scope, not the brush layer or one child's cel. Finish
                    // an owed pointer nudge at its accepted frame before allowing navigation.
                    guard commitVectorFloatIfNeeded() else { return false }
                    if let walk { _ = liftVectorFolderMove(folder, in: walk, atFrame: incomingFrame) }
                } else {
                    // Layer/structure navigation puts the folder down; graph-band picks never
                    // enter this owner. A frame step above reuses the same folder preparer.
                    guard commitVectorFloatIfNeeded() else { return false }
                }
            } else {
                let part = float.parts[0]
                if leaves(layerID: part.layerID, celID: part.celID) {
                    commitVectorFloatIfNeeded()
                } else if let accepted = part.displayed, let incoming,
                          (accepted.frame != incoming.frame
                            || (accepted.inheritedPose ?? .identity) != (incoming.inheritedPose ?? .identity)) {
                    // The overlay delivers a held pointer's old-context nudge before its lift
                    // asks this same transition owner again.
                    if !moveBoxIsTouched { retargetVectorFloat(to: incoming) }
                }
            }
        }
        // Puppet on a live in-between is that Puppet without the box, on the same rule: its bend lands on the
        // drawing it was made on, through the same door.
        if let drawing = puppet?.work.drawing, leaves(layerID: drawing.layerID, celID: drawing.identity.celID) {
            commitVectorFloatIfNeeded()
        }
        let selectionCelID: UUID?
        if selection?.objects != nil || selectionEdit != nil {
            selectionCelID = shownCelID
        } else {
            selectionCelID = activeCelID
        }
        if let selection, !selection.acts(onLayer: activeLayerID, cel: selectionCelID) {
            self.selection = nil
        }
        // A drag on the selection is about one cel's drawing, and a region outlives the layer and the
        // frame it was made on: the session ends with the cel it was opened on, as it did when the move
        // put the selection down.
        // A spanning one (TODO (15)) belongs to no one layer: only leaving the frame ends it.
        if let session = selectionEdit {
            let leftTheCel = session.spansLayers
                ? incomingFrame != currentFrame
                : !(session.cels[0].edit.layerID == activeLayerID && session.cels[0].edit.celID == selectionCelID)
            if leftTheCel { cancelSelectionEdit() }
        }
        // **Render-cache eviction used to happen here and deliberately does not any more.**
        // `currentFrame`'s setter calls this, so `evictDistantVectorRenderCaches` ran on every playback
        // tick — counting every vector cel in the document and then walking them all again taking
        // each canvas's lock, MEASURED at 0.154 ms a tick on 300 cels (RENDER.md §5 stage 7). It is
        // `VectorRenderCache` now, driven by a canvas memoizing a render rather than by the playhead
        // moving, so a tick that changes nothing costs nothing.
        return true
    }

    /// The id of the cel `layerIndex` shows at `frame`, or nil for a gap or a layer that is not there.
    func activeCelID(inLayer layerIndex: Int, atFrame frame: Int) -> UUID? {
        activeCelIndex(inLayer: layerIndex, atFrame: frame).map { layers[layerIndex].cels[$0].id }
    }

    /// The selection's target in an already-resolved display walk. A region acts on the shown cel;
    /// a tapped set still acts only on its exact layer/cel identity.
    func displayedCel(actedOnBy selection: Selection, in walk: RenderWalk) -> DisplayedCel? {
        guard layers.indices.contains(currentLayerIndex),
              let shown = displayedCel(inLayer: currentLayerIndex, atFrame: currentFrame, in: walk),
              selection.acts(onLayer: layers[currentLayerIndex].id,
                             cel: layers[currentLayerIndex].cels[shown.index].id) else { return nil }
        return shown
    }

    /// One layer a selection acts on, and the cel it shows there.
    struct SelectionTarget {
        let layerIndex: Int
        let shown: DisplayedCel
    }

    /// **Every layer the selection acts on, bottom to top** — TODO (15). This layer: the active layer's
    /// shown cel, exactly `displayedCel(actedOnBy:in:)`. All visible layers: every drawing layer
    /// (`holdsPixels` — raster and vector; value, transform and effect layers hold no ink) that reaches
    /// the canvas (its own switch and every folder above it), showing a cel at the playhead, that the
    /// selection acts on — so a tapped set stays on its own layer and cel (§5.30). `onlyLayers` narrows
    /// that to named layers: a spanning Duplicate lifts its copies and not the originals beneath them.
    func selectionTargets(actedOnBy selection: Selection, in walk: RenderWalk,
                          onlyLayers: Set<UUID>? = nil) -> [SelectionTarget] {
        switch selectionLayerScope {
        case .thisLayer:
            return displayedCel(actedOnBy: selection, in: walk)
                .map { [SelectionTarget(layerIndex: currentLayerIndex, shown: $0)] } ?? []
        case .allVisibleLayers:
            return layers.indices.compactMap { index in
                guard layers[index].kind.holdsPixels, isLayerEffectivelyVisible(index),
                      onlyLayers?.contains(layers[index].id) ?? true,
                      let shown = displayedCel(inLayer: index, atFrame: currentFrame, in: walk),
                      selection.acts(onLayer: layers[index].id, cel: layers[index].cels[shown.index].id)
                else { return nil }
                return SelectionTarget(layerIndex: index, shown: shown)
            }
        }
    }

    /// Whether the switch is on *and* would take more than the active layer — the question a control
    /// that does not yet act across layers asks before it hides itself.
    var selectionSpansLayers: Bool { selectionLayerScope == .allVisibleLayers }

    /// **Whether a live take is recording the Move box that is up** — KEYFRAMES.md §5's second surface,
    /// and the predicate two separate "a touch or a tick would ordinarily settle the float" rules are
    /// both asked through.
    ///
    /// A take *is* playback, so for the whole length of one the playhead crosses cel boundaries and the
    /// artist's finger sits on the canvas. Two shipped rules would each end the take for doing exactly
    /// what it is supposed to do:
    ///
    ///  * **`handleActiveContextChanged`** commits a floating piece the moment the active cel changes.
    ///    The first boundary a take crossed would settle the box mid-drag, `commitContainerNudge` would
    ///    write one key at that frame, and the take would end against a base it had already overwritten.
    ///    `settleBoxNudge` and `moveBoxLifted` ask it too: a take spans more than one touch, and landing
    ///    the gesture at a lift inside one would key the take's own preview.
    ///  * **`canvasInteractionBegan`** stops playback on any canvas touch, and
    ///    `CanvasView.handleCatchAllTap` fires it at `.began` for *every* touch on a layer with no
    ///    drawing surface — which a transformation layer is, by definition. MEASURED by driving it: the
    ///    very touch that starts a Move-box take was killing it in the same run loop, and the artist got
    ///    "Nothing was recorded" for a drag they had just made. That is the defect this predicate was
    ///    written for, and it was invisible to every model-level test because both halves of it are
    ///    correct in isolation.
    ///
    /// The hazard those two guard against — *"the gesture finishes against a different cel than it
    /// started on"* — does not apply to a container pose at all: `Layer.transform` keys in absolute
    /// document frames and `RenderTree.renderNodes` composes it with no cel test, which is the same fact
    /// `beginContainerPoseMove` states when it refuses to require a cel at the playhead.
    ///
    /// **Narrow in three ways at once**, so nothing else inherits it: a container float only, a take
    /// actually running only, and only while that take is aimed at that box's own target.
    var recordingOwnsMoveBox: Bool {
        guard isRecording, let piece = floatingPiece, piece.kind == .containerPose,
              let target = piece.containerTarget else { return false }
        return recordingTake?.target == target
    }

    /// **Whether the document is still missing something the floating piece holds** — what a save
    /// waits for and settles. A lifted bitmap always: it lands only when the piece is set down. **Never
    /// a box that poses or grades**: between gestures it has landed everything it did, and during one it
    /// holds its pose or its grade off the document (`liveEdit`), so a save writes the document as it
    /// was before the drag and neither waits for the box nor takes it down.
    var floatingPieceHoldsUnsettledEdit: Bool {
        switch floatingPiece?.kind {
        case nil, .containerPose, .effectBox: return false
        case .move, .duplicate: return true
        }
    }

    /// **The floating piece as its box shows it** — the travel of the gesture open on it
    /// (`boxNudge`) in place of where the last gesture left it, which the piece learns at the lift.
    /// What the overlay is laid out from on a pass, so a pass that lands mid-drag draws the box under
    /// the finger.
    var shownFloatingPiece: FloatingPiece? {
        guard var piece = floatingPiece, let nudge = boxNudge else { return floatingPiece }
        piece.transform = nudge.transform
        piece.distortQuad = nudge.distortQuad
        return piece
    }

    // MARK: Making a selection

    func beginSelection(mode: SelectionMode) {
        guard commitAllInteractiveState() else { return }
        selectionMode = mode
    }

    /// Lands a loop — freehand, rectangle or the wand's flood, all three arrive here.
    ///
    /// **With a region already up, the loop is composed onto it rather than replacing it** — TODO
    /// (95): the union under `selectionComposition == .add`, the difference under `.subtract`.
    /// Starting over is the Deselect tab or a tap on the Select icon itself (TODO (94)). A subtract
    /// that takes everything away is a deselect; one drawn with nothing up says so
    /// (`CanvasNotice.nothingToSubtractFrom`) rather than becoming a selection under a switch that
    /// promised the opposite. **Tapped objects are not a region a loop can be added to**
    /// (`Selection.objects`), so a loop drawn over them replaces them.
    ///
    /// **Every loop is its own undo step** — TODO (182), (187): the first loop, one added to a region
    /// and one taken from it. One press takes the selection back to what stood before the loop (nothing,
    /// for the first), and one redo makes it again.
    func finishSelection(path: CGPath) {
        // Drawing a selection is a canvas edit under the "does the canvas look different" rule, and
        // more concretely: the selection immediately clips subsequent painting, so a shape/fill
        // still hanging over the cel has to be part of its content by now rather than arriving on
        // top of the selection afterwards.
        guard beginCanvasEdit() else { return }
        let before = selection
        switch selectionAfterLoop(path, onto: before) {
        case .ignored: return
        case .refusedSubtract: raise(.nothingToSubtractFrom)
        case .selection(let after):
            replaceSelection(with: after, label: loopHistoryLabel(onto: before))
        }
    }

    /// What a loop does to a selection — the one rule, asked by a closed loop (`finishSelection`) and by
    /// an open lasso on every change it makes (`syncSelectionToOpenLasso`, LASSO_MOVE.md §5.29).
    enum LoopOutcome {
        case selection(Selection?)
        /// A subtract drawn with no region to take from.
        case refusedSubtract
        /// A loop too small to enclose anything: the selection stays as it is.
        case ignored
    }

    func selectionAfterLoop(_ path: CGPath, onto existing: Selection?) -> LoopOutcome {
        guard let canvasSize else { return .ignored }
        let canvasRect = CGRect(origin: .zero, size: canvasSize)
        if let existing, existing.isRegion {
            return .selection(existing.composed(with: path, by: selectionComposition, within: canvasRect))
        }
        if subtractsSelection { return .refusedSubtract }
        let bounds = path.boundingBoxOfPath.intersection(canvasRect)
        guard bounds.width > 1, bounds.height > 1 else { return .ignored }
        return .selection(Selection(path: path, bounds: bounds))
    }

    /// What the step a loop leaves on the undo stack is called.
    func loopHistoryLabel(onto existing: Selection?) -> HistoryActionLabel {
        if let existing, existing.isRegion { return selectionComposition.historyLabel }
        return .makeSelection
    }

    /// **The one door the artist changes the selection through** — a loop, a tap in Tap and Deselect:
    /// writes `replacement` and records the step that gives back what stood before it. The history hands
    /// a selection back through `selectionStillActing`, so a tapped set whose cel is no longer shown is
    /// not resurrected over a drawing it cannot act on. Nothing to nothing records nothing.
    func replaceSelection(with replacement: Selection?, label: HistoryActionLabel) {
        let before = selection
        guard before != nil || replacement != nil else { return }
        selection = replacement
        recordSelectionStep(from: before, to: replacement, label: label)
    }

    /// The undo step for a selection that has already been written.
    func recordSelectionStep(from before: Selection?, to replacement: Selection?, label: HistoryActionLabel) {
        guard before != nil || replacement != nil else { return }
        recordUndo(label: label,
                   undo: { [weak self] in guard let self else { return }; selection = selectionStillActing(before) },
                   redo: { [weak self] in guard let self else { return }; selection = selectionStillActing(replacement) })
    }

    /// `candidate`, or nil when it is a tapped set belonging to a cel that is not the one shown — the
    /// rule `handleActiveContextChanged` puts a selection down by, asked of one the history is about to
    /// give back. A region is always returned: it acts on whatever drawing is there.
    private func selectionStillActing(_ candidate: Selection?) -> Selection? {
        guard let candidate else { return nil }
        guard candidate.objects != nil else { return candidate }
        let layerID = layers.indices.contains(currentLayerIndex) ? layers[currentLayerIndex].id : nil
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        let celID = displayedCel(inLayer: currentLayerIndex, atFrame: currentFrame, in: walk)
            .map { layers[currentLayerIndex].cels[$0.index].id }
        return candidate.acts(onLayer: layerID, cel: celID) ? candidate : nil
    }

    func finishAutomaticSelection(at point: CGPoint) {
        // Bake before sampling: the magic wand reads the cel's flattened pixels below, which include
        // a pending fill's preview — selecting against content that isn't committed yet would produce
        // a selection the layer no longer matches once that fill bakes (or is undone).
        guard beginCanvasEdit() else { return }
        guard let canvasSize, layers.indices.contains(currentLayerIndex),
              let celIndex = activeCelIndex(inLayer: currentLayerIndex, atFrame: currentFrame) else { return }
        // Through the `ContentProvider` seam: the wand samples what the artist can see, and on a
        // derived in-between the stored tiers are empty. **The only one of this file's five
        // `rasterize` calls that gets a provider**, because it is the only read-only one — the other
        // four lift or bake pixels into `bakedImage`/`raster`, and baking an evaluated in-between
        // would leave the recipe still deriving over the top of it. Move already refuses an
        // in-between outright (`CanvasManager.toggleMove`, `activeVectorMoveTarget`), and recolour and
        // clear take their vector arm on a vector layer, so none of the four can reach one today;
        // divorcing them properly is VECTOR_INTERPOLATION item 26, not this seam.
        //
        // **And what the artist can see includes the pose the layer is shown through** (TODO (124)):
        // a pixel layer's tiers are resampled through it (`pose`) and a vector layer's ink is *re-posed*
        // by the derivation, which has to be handed the container pose above it (`inheriting`) or it
        // draws the ink at rest — the two currencies the compositor itself draws a leaf in
        // (`RenderRequest.leafSnapshots`). Without them the tap is read against the picture before the
        // Move layer carried it, and selects whatever is stored under the finger.
        let cel = layers[currentLayerIndex].cels[celIndex]
        let derived = derivedCelContent(for: cel, atFrame: currentFrame,
                                        inheriting: containerPose(ofLayerAt: currentLayerIndex,
                                                                  atFrame: currentFrame))
        guard let image = PixelOps.rasterize(cel: cel, canvasSize: canvasSize, derived: derived,
                                       pose: inkPose(forLayerID: layers[currentLayerIndex].id)) else { return }
        guard let path = PixelOps.floodFillMask(image: image, point: point, tolerance: magicWandTolerance) else { return }
        finishSelection(path: path)
    }

    /// **Puts the selection down, as one undo step** — TODO (187): the press after it gives the
    /// selection back, and redo puts it down again. Nothing selected is nothing to record: the open
    /// lasso, if there is one, is put down all the same.
    func deselect() {
        discardOpenLasso()
        replaceSelection(with: nil, label: .deselect)
    }

    // MARK: Toolbar highlight

    /// Whether the toolbar's Select/lasso icon should read as active (blue) — see the owner's ask
    /// logged 2026-08-21: "blue means the lasso is currently on," and a live selection outlives
    /// whichever tool made it. Picking the brush/eraser/fill never clears `selection` (see the
    /// "MARK: Making a selection" operations above and `handleActiveContextChanged`'s doc comment
    /// for the things that *do*), so the highlight must not drop either.
    ///
    /// Two independent things can each turn it on, the same shape Move's own highlight already
    /// uses (`TopToolbar.iconButton` for the move icon is driven by `floatingPiece != nil ||
    /// vectorFloat != nil`, not by which panel is open): the Select panel being open — today's
    /// only driver, unchanged — or a selection being live regardless of which tool is now current.
    ///
    /// A static function on `CanvasManager` rather than inlined into `TopToolbar.body`, purely so a
    /// headless `...LogicTests` file can reach it: `TopToolbar.swift` is a `View` file, and per the
    /// project file's "App sources shared with PaintSoftwareUITests" group (see
    /// `CanvasManagerTestSupport.swift`'s doc comment), View files are not compiled a second time
    /// into the logic-test target — `@testable import PaintSoftware` type-checks there but does not
    /// link, so anything a fast-tier test needs to call has to live outside a `View` file.
    static func selectIconIsActive(selectPanelOpen: Bool, selection: Selection?) -> Bool {
        selectPanelOpen || selection != nil
    }

    // MARK: Move / Duplicate — lifting into a floating piece

    /// The toolbar's Move action. Finish an open Freehand loop before choosing what to lift.
    func toggleMove() {
        // A second tap sets down the existing vector float. Settling first would let this tap lift again.
        if vectorFloat != nil {
            commitAnyFloatingPiece()
            return
        }
        // A second tap while the lift computes: nothing has come up, so nothing goes down — the lift is dropped.
        if moveLift != nil {
            cancelMoveLift()
            return
        }

        guard commitEditsInFlight() else { return }
        if openLasso != nil {
            // An open lasso acts as the closed loop it is (§5.29). One that selects nothing — a lone
            // node, or a subtract that emptied the selection — must not turn into a whole-cel Move.
            settleOpenLasso()
            guard selection != nil else { return }
        }

        // "All Layers" on: one float over every visible drawing layer's share of the loop (TODO 15).
        if selectionSpansLayers, selection != nil {
            beginSpanningMove()
            return
        }
        if activeLayerIsVector {
            if selection != nil {
                beginVectorLassoMove()
            } else {
                beginVectorWholeCelMove()
            }
        } else {
            beginMove()
        }
    }

    /// Begins transforming the current selection (or, if there isn't one, the whole current layer),
    /// in place: the source cel immediately shows a transparent hole where the piece was lifted from.
    func beginMove() {
        // A transformation layer poses the layers beneath it instead of lifting pixels.
        // A raster layer may carry a pose left behind by a kind change, so read `layerTransform`.
        if layers.indices.contains(currentLayerIndex), layers[currentLayerIndex].layerTransform != nil {
            beginContainerPoseMove()
            return
        }
        // Lifting pixels reads the cel's *flattened* content (`PixelOps.rasterize` below folds in
        // the transient fill preview), so anything still transient must be committed first — else
        // the fill is carried into the floating piece AND re-bakes into the source cel later, which
        // is exactly the "the filled section gets duplicated" report.
        guard commitAllInteractiveState(), moveSetDown == nil else { return }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        guard let canvasSize, layers.indices.contains(currentLayerIndex),
              let displayed = displayedCel(inLayer: currentLayerIndex, atFrame: currentFrame, in: walk) else { return }

        let celIndex = displayed.index
        let cel = layers[currentLayerIndex].cels[celIndex]
        let sourceLayerID = layers[currentLayerIndex].id
        // **The piece is lifted from what the canvas shows, and the cel keeps what is left of what it
        // stores** — TODO (124)'s follow-up. The loop was drawn round the picture the artist sees,
        // which under a transformation layer is the cel carried through `inkPose`, so the piece is
        // cut from that picture (`shown`) and the hole it leaves is cut from the cel's own pixels
        // through the loop pulled back to where those are (`remainder`). Both are the one image and
        // the one loop wherever nothing poses the layer.
        let pose = displayed.inheritedPose
        // **The pixels are cut on the lift's lane** (R1; SCHEDULER.md rules 1–2: on main the lift took ~100 ms at 5000²,
        // BUGS.md Dec 6). Main freezes references only; the box comes up when the job lands (`landMoveLift`).
        let lift = MoveLift(layerID: sourceLayerID, celID: cel.id, frame: currentFrame,
                            source: CelContentIdentity(cel), selectionPath: selection?.path)
        moveLift = lift
        let cancel = lift.cancel
        let stored = PixelOps.FrozenCel(cel: cel, derived: nil, quality: .full)
        let shownCel = pose.map { PixelOps.FrozenCel(cel: cel, derived: nil, pose: $0, quality: .full) }
        let selected = selection.map { (path: $0.path, bounds: $0.bounds) }
        let residency = cel.raster.residency
        let mode = transformMode
        MainActor.assumeIsolated {
            moveLiftLane.request { [weak self] in
                guard self?.moveLift?.cancel === cancel else { return nil }
                return {
                    let cut = cancel.isCancelled ? nil
                        : Self.cutMoveLift(stored: stored, shown: shownCel, pose: pose, selected: selected,
                                           canvasSize: canvasSize, residency: residency)
                    return { [weak self] in
                        self?.landMoveLift(cut, cancel: cancel, pose: pose, mode: mode)
                    }
                }
            }
        }
    }

    /// **The lift's pixels, off main**: the piece cut from what the canvas shows, and the hole it leaves cut from the
    /// cel's own pixels. Nil when there is nothing to lift (an empty box); `.failure` when a picture cannot be read.
    nonisolated static func cutMoveLift(stored frozen: PixelOps.FrozenCel, shown frozenShown: PixelOps.FrozenCel?,
                                        pose: PoseMap?, selected: (path: CGPath, bounds: CGRect)?,
                                        canvasSize: CGSize, residency: RasterResidency) -> Result<MoveLift.Cut, Error>? {
        // **The piece is lifted from what the canvas shows, and the cel keeps what is left of what it
        // stores** — TODO (124)'s follow-up. The loop was drawn round the picture the artist sees,
        // which under a transformation layer is the cel carried through `inkPose`, so the piece is
        // cut from that picture (`shown`) and the hole it leaves is cut from the cel's own pixels
        // through the loop pulled back to where those are (`remainder`). Both are the one image and
        // the one loop wherever nothing poses the layer.
        guard let stored = PixelOps.rasterize(frozen, canvasSize: canvasSize, quality: .full) else {
            return .failure(RasterResidency.Failure.unreadableBacking)
        }
        let shown: UIImage
        if let frozenShown {
            guard let image = PixelOps.rasterize(frozenShown, canvasSize: canvasSize, quality: .full) else {
                return .failure(RasterResidency.Failure.unreadableBacking)
            }
            shown = image
        } else { shown = stored }
        let canvasRect = CGRect(origin: .zero, size: canvasSize)
        let path: CGPath
        let bounds: CGRect
        if let selected {
            path = selected.path
            bounds = selected.bounds.intersection(canvasRect)
        } else if let contentBounds = PixelOps.opaqueContentBounds(shown) {
            bounds = contentBounds.intersection(canvasRect)
            path = CGPath(rect: bounds, transform: nil)
        } else {
            path = CGPath(rect: canvasRect, transform: nil)
            bounds = canvasRect
        }
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        do {
            let split = try PixelOps.maskedPiece(image: shown, path: path, using: residency).get()
            let piece = try split.piece.cropped(to: bounds).get().resolveImage().get()
            let remainder = try pose == nil ? split.remainder
                : PixelOps.clear(base: stored, path: layerSpacePath(path, shownThrough: pose), using: residency).get()
            return .success(MoveLift.Cut(piece: piece, remainder: remainder, bounds: bounds))
        } catch { return .failure(error) }
    }

    /// **The lift's answer on main**: the box comes up — pointers only — if nothing moved on while the pixels were cut:
    /// the same layer, frame, cel content and selection, and nothing else floating. Anything that changed means the
    /// artist moved on, and the lift is dropped (SCHEDULER.md rule 4; it wrote nothing).
    private func landMoveLift(_ cut: Result<MoveLift.Cut, Error>?, cancel: CancelToken, pose: PoseMap?,
                              mode: TransformMode) {
        guard let lift = moveLift, lift.cancel === cancel else { return }
        moveLift = nil
        guard let cut else { return }
        guard case .success(let piece) = cut else { raise(.drawingSourceUnavailable); return }
        guard floatingPiece == nil, vectorFloat == nil, currentFrame == lift.frame,
              layers.indices.contains(currentLayerIndex), layers[currentLayerIndex].id == lift.layerID,
              let at = celIndices(forCel: lift.celID, inLayer: lift.layerID),
              CelContentIdentity(layers[at.layer].cels[at.cel]) == lift.source,
              selection?.path == lift.selectionPath else { return }
        let bounds = piece.bounds
        let start = FloatingTransform(position: CGPoint(x: bounds.midX, y: bounds.midY),
                                      scaleX: 1, scaleY: 1, rotation: 0)
        floatingPiece = FloatingPiece(
            kind: .move,
            sourceLayerID: lift.layerID, sourceCelID: lift.celID,
            targetLayerID: lift.layerID, targetCelID: lift.celID,
            pieceImage: piece.piece, baseSize: bounds.size,
            remainderPreview: piece.remainder,
            transform: start, liftTransform: start,
            mode: mode,
            landingPose: pose
        )
        // **The selection survives the lift and clears at the bake** — owner, 2026-08-22, so the
        // raster Move and the vector lasso move behave the same way on the same gesture
        // (LASSO_MOVE.md §5.6). It used to clear here, which meant the outline vanished the instant
        // the piece came up and the artist had nothing on screen saying what was travelling. The ants
        // now travel with it; see `CanvasView.Coordinator.updateVectorFloat`.
    }

    /// **Raises the Move box over a transformation layer's own pose** — KEYFRAMES.md §4.4's artist
    /// entry, and the gesture `PoseChannelID.raisesMoveBox` was waiting for.
    ///
    /// **The box is the canvas frame, not the content.** A container holds no geometry, so there is
    /// no ink to measure a box around and nothing under it belongs to this layer — the artist is
    /// moving *the frame everything beneath is shown in*, and the canvas rect is what that frame is.
    /// This is the same fallback `beginMove` already takes for a cel with no opaque pixels in it.
    ///
    /// **It lifts at rest and composes**, rather than starting the box at the pose already in force.
    /// `FloatingTransform` is position + scale + rotation and cannot express a skew, so a box seeded
    /// from a Freeform pose would have to go into `distortQuad` — which every other path in this file
    /// treats as *"the projective residue"* of a live gesture and which `resetFloating` documents as
    /// always nil at a lift. Each gesture composes the box's travel onto the pose it found instead
    /// (`BoxNudge`), which gives the same answer with none of that reinterpretation.
    ///
    /// **A transform layer's box is refused at a frame its bar does not cover, and it says so** —
    /// TRANSFORM_LAYER.md §2 ruling 1. The bar means *"only here"*: `RenderTree.renderNodes` composes
    /// the pose only where `activeCelIndex` finds a block, so a box raised outside one would be
    /// editing a pose the canvas is not showing, and the drag would appear to do nothing. This gate
    /// existed once, was deleted in §4.4's entry pass because the render then posed at every frame
    /// and there was nothing to refuse, and is back with the ruling that gives it something to refuse
    /// — this time with `CanvasNotice.moveOutsideTransformBlock` rather than the silence that pass
    /// was reported for.
    ///
    /// - Parameter target: what to pose — a specific layer, or nil for the current layer, which is
    ///   `TopToolbar`'s Move glyph and `LayerOptionsPanel`'s own `moveRow`'s meaning. A folder named
    ///   here poses nothing (`containerPose(of:)`) and raises no box: a folder's Move is
    ///   `beginVectorFolderMove`, the Move tool over its contents (TODO (71)).
    /// - Returns: whether a box came up. False when the named target (or the current layer, if none
    ///   was named) is not posing, when its bar does not cover the playhead, or before the document
    ///   has a canvas size to measure the frame against.
    @discardableResult
    func beginContainerPoseMove(for target: KeyframeTarget? = nil) -> Bool {
        guard commitAllInteractiveState() else { return false }
        guard let canvasSize, layers.indices.contains(currentLayerIndex) else { return false }
        let target = target ?? .layer(id: layers[currentLayerIndex].id)
        guard containerPose(of: target) != nil, case .layer(let id) = target,
              let index = layers.firstIndex(where: { $0.id == id }) else { return false }
        if activeCelIndex(inLayer: index, atFrame: currentFrame) == nil {
            raise(.moveOutsideTransformBlock(frame: currentFrame))
            return false
        }

        let canvasRect = CGRect(origin: .zero, size: canvasSize)
        let lift = FloatingTransform(position: CGPoint(x: canvasRect.midX, y: canvasRect.midY),
                                     scaleX: 1, scaleY: 1, rotation: 0)
        // **`sourceLayerID`/`targetLayerID` name the current layer whatever `target` is** —
        // `containerTarget`'s own doc says why: those two fields are read only for the "did the
        // active layer/cel change" heuristic, never for what this box poses.
        let layerID = layers[currentLayerIndex].id
        // Recorded when there is one, so `handleActiveContextChanged` keeps answering "still targeted"
        // — a scrub within one cel leaves the box up, anything else commits it. Nil only when the
        // target is another layer and the current one has no block here; the target itself is gated
        // above.
        let celID = activeCelIndex(inLayer: currentLayerIndex, atFrame: currentFrame)
            .map { layers[currentLayerIndex].cels[$0].id }
        floatingPiece = FloatingPiece(
            kind: .containerPose,
            sourceLayerID: layerID, sourceCelID: celID,
            targetLayerID: layerID, targetCelID: celID,
            // A clear pixel, because the box has no bitmap and the overlay wants one. The content it
            // appears to hold is the real composite underneath, moving through the render path.
            pieceImage: Self.clearPixel, baseSize: canvasRect.size,
            remainderPreview: nil,
            transform: lift, liftTransform: lift,
            mode: transformMode,
            containerTarget: target)
        return true
    }

    /// **Raises the Move box over a Duplicate Offset's copy** — TRANSFORM_LAYER.md §3.4's *"A Move
    /// box as a writer"*, and the Effect Settings bar's Adjust Box row (TODO (61) stage 6).
    ///
    /// **The box is the canvas frame, at the copy's current pose.** The effect has no geometry of
    /// its own — it reads the ink beneath — so the rect it is about is the frame, the same fallback
    /// `beginContainerPoseMove` takes; and unlike that box, which lifts at rest and composes because
    /// a `FloatingTransform` cannot hold a skew, this one *can* come up where the copy already is:
    /// the five scalars are exactly a position, two scales and a turn, so the box the artist sees is
    /// drawn around the copy and the commit reads the five straight back off it. A negative scale (a
    /// mirror) is seeded as a positive scale plus the flip bit, which is how `affineTransform` spells
    /// it and what the Mirror buttons toggle.
    ///
    /// **Refused at a frame the layer's bar does not cover, and it says so** — stage 1's ruling that
    /// an adjustment layer's bar means "only here": past it the grade is the ungraded floor, so a box
    /// raised there would drag a copy the canvas is not drawing. `CanvasNotice.effectBoxOutsideBlock`
    /// rather than silence; a folder has no bar and its arm has no gate.
    ///
    /// - Returns: whether a box came up. False when `target` holds no Duplicate Offset, when the
    ///   layer's bar does not cover the playhead, or before the document has a canvas size.
    @discardableResult
    func beginEffectBoxMove(for target: KeyframeTarget) -> Bool {
        guard commitAllInteractiveState() else { return false }
        guard let canvasSize, layers.indices.contains(currentLayerIndex),
              case .duplicateOffset? = storedEffect(of: target),
              let resolved = resolvedEffect(of: target, atFrame: currentFrame),
              case .duplicateOffset(let dup) = resolved
        else { return false }
        if case .layer(let id) = target, let index = layers.firstIndex(where: { $0.id == id }),
           activeCelIndex(inLayer: index, atFrame: currentFrame) == nil {
            raise(.effectBoxOutsideBlock(frame: currentFrame))
            return false
        }

        let canvasRect = CGRect(origin: .zero, size: canvasSize)
        let lift = FloatingTransform(
            position: CGPoint(x: canvasRect.midX + dup.offsetX, y: canvasRect.midY + dup.offsetY),
            scaleX: abs(dup.scaleX), scaleY: abs(dup.scaleY),
            rotation: dup.rotationDegrees * .pi / 180,
            flipH: dup.scaleX < 0, flipV: dup.scaleY < 0)
        let layerID = layers[currentLayerIndex].id
        let celID = activeCelIndex(inLayer: currentLayerIndex, atFrame: currentFrame)
            .map { layers[currentLayerIndex].cels[$0].id }
        floatingPiece = FloatingPiece(
            kind: .effectBox,
            sourceLayerID: layerID, sourceCelID: celID,
            targetLayerID: layerID, targetCelID: celID,
            // A clear pixel, `beginContainerPoseMove`'s reason: the box has no bitmap, and what it
            // appears to hold is the copy the render draws through the effect.
            pieceImage: Self.clearPixel, baseSize: canvasRect.size,
            remainderPreview: nil,
            transform: lift, liftTransform: lift,
            mode: transformMode,
            containerTarget: target)
        return true
    }

    /// **The five scalars an effect box is at**, by parameter id — read off the box's transform the
    /// way `beginEffectBoxMove` seeded it, in reverse. The one place the correspondence between a
    /// `FloatingTransform` and `Effect.DuplicateOffset`'s fields is spelled, so the preview and the
    /// commit cannot read the box differently.
    static func effectBoxScalars(of t: FloatingTransform, canvasSize: CGSize) -> [String: Double] {
        [
            "duplicateOffset.offsetX": Double(t.position.x - canvasSize.width / 2),
            "duplicateOffset.offsetY": Double(t.position.y - canvasSize.height / 2),
            "duplicateOffset.scaleX": Double(t.scaleX * (t.flipH ? -1 : 1)),
            "duplicateOffset.scaleY": Double(t.scaleY * (t.flipV ? -1 : 1)),
            "duplicateOffset.rotation": Double(t.rotation * 180 / .pi),
        ]
    }

    /// **The effect box's preview: the five held where the render reads them, and the canvas draws the
    /// copy there** — `HeldGrade`, an effect slider's hold, at the gesture's frame (TODO (179)): the
    /// canvas composites the whole frame from it, and nothing is written. Only the scalars that moved
    /// from where the gesture found them are the lift's to route (`commitHeldGrade`, at the gesture's
    /// frame, through the settings bar's own writer), so a box that ended where it began writes nothing
    /// at all — `commitContainerNudge`'s rule, one payload over.
    private func holdEffectBoxLive() {
        guard let piece = floatingPiece, piece.kind == .effectBox,
              let target = piece.containerTarget, let nudge = boxNudge, let canvasSize,
              let found = resolvedEffect(of: target, atFrame: nudge.frame)
        else { return }
        let scalars = Self.effectBoxScalars(of: nudge.transform, canvasSize: canvasSize)
        var values: [String: Double] = [:]
        var moved: Set<String> = []
        for parameter in found.parameters where parameter.isScalarAnimatable {
            guard let value = scalars[parameter.id], let was = parameter.read(found) else { continue }
            values[parameter.id] = value
            if abs(value - was) > 1e-9 { moved.insert(parameter.id) }
        }
        holdEffectBox(target, atFrame: nudge.frame, values: values, moved: moved)
    }

    /// **The pose a container box is showing right now** — the pose in force where its gesture
    /// routes, carried through the delta the box has travelled since that gesture began
    /// (`BoxNudge.originTransform` to `BoxNudge.transform`), in the box's own local space `localBox`.
    ///
    /// **The delta acts on the corners, not on the box**, which is what makes composition a
    /// one-liner: a pose *is* "these four corners for that box", so carrying the corners through the
    /// gesture's canvas-space delta and leaving the box alone is exactly "what was posed here is now
    /// posed there". Nothing has to be decomposed and nothing is re-derived, so a second Move on an
    /// already-posed layer cannot lose the first one to a factoring step.
    ///
    /// **The delta is projective when the artist has pulled a corner, which is KEYFRAMES.md §8 stage
    /// 5b.** It took the *affine* delta until then and dropped the residue, because the only
    /// approximation available was linearising the keystone at the box centre — and the visible
    /// result was worse than the refusal that named it: the picker stayed live, the corner drag
    /// wrote `distortQuad`, the outline foreshortened under the finger and **the canvas did not
    /// follow**. That is this repo's "a refusal with no notice" wearing a caption. Both halves are
    /// gone: the residue is carried, and `distortUnavailableReason` no longer names the container.
    /// The box's map is its quad carried through its transform, so the delta is the map now after
    /// the inverse of the map the gesture found — a residue pulled by an earlier gesture is in both
    /// and cancels.
    ///
    /// **A box resting where its gesture found it produces exactly the pose it found**, before any
    /// arithmetic, because `PoseQuad.isIdentity` is an exact comparison that decides whether the
    /// leaves beneath get a derivation at all, and an inverse composed with itself is not always
    /// bit-exact. The affine arm is kept beside the projective one for `antsMap`'s own reason one
    /// type over.
    static func containerPose(_ rest: PoseQuad, movedBy nudge: BoxNudge, in localBox: CGRect) -> PoseQuad? {
        guard nudge.transform != nudge.originTransform || nudge.distortQuad != nudge.originQuad else { return rest }
        guard let originInverse = CanvasManager.invertedAffine(nudge.originTransform.affineTransform)
        else { return nil }
        guard nudge.distortQuad != nil || nudge.originQuad != nil else {
            let delta = originInverse.concatenating(nudge.transform.affineTransform)
            return PoseQuad(box: rest.box, corners: rest.corners.mapped(by: delta))
        }
        // Each projective residue on its own, in the box's local space — `antsMap`'s expression.
        guard let residue = Homography(rect: localBox, to: nudge.distortQuad ?? Quad.rect(localBox)),
              let originResidue = Homography(rect: localBox, to: nudge.originQuad ?? Quad.rect(localBox)),
              let originResidueInverse = originResidue.inverse else { return nil }
        let delta = Homography(nudge.transform.affineTransform) * residue * originResidueInverse
            * Homography(originInverse)
        guard let corners = PoseInterpolation.mapped(rest.corners, through: delta) else { return nil }
        return PoseQuad(box: rest.box, corners: corners)
    }

    /// One clear pixel, made once. `UIGraphicsImageRenderer` is the app's usual way to a bitmap and
    /// this is the smallest one it can produce; the overlay scales it to `baseSize` and it shows
    /// nothing, which is the point.
    static let clearPixel: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1))
        .image { _ in }

    /// Copies the current selection onto a new layer, immediately entering the same interactive
    /// move/resize/rotate state as `beginMove()`. A raster copy escapes Repeat at the root; a vector
    /// copy keeps the source's parent and span. The source layer is
    /// left untouched — this is a copy, not a cut.
    ///
    /// **A vector layer takes the vector arm and never falls through to the raster one** — TODO item
    /// (33). This method had no kind check, so a lassoed drawing came back as pixels on a `.raster`
    /// layer, silently; `beginVectorLassoDuplicate` copies the lassoed *elements* onto a new vector
    /// layer instead. It is the same shape `fillSelection` and `clearSelectionPixels` already have
    /// two screens down.
    ///
    /// **`return` rather than `||`**, and that is the load-bearing half: the vector arm refuses on an
    /// empty loop, on a loop the membership rule caught nothing with, and on a derived in-between,
    /// and falling through on any of those would rasterize the artist's drawing at exactly the
    /// moments they are least expecting it. A refusal on a vector layer is a Duplicate that did
    /// nothing, which is `beginVectorLassoMove`'s own rule for the same loop.
    @MainActor
    func beginDuplicate() {
        // All visible layers (TODO 15, owner ruling 2): one new layer per source layer, one Undo.
        if selectionSpansLayers {
            beginSpanningTransfer(.duplicate)
            return
        }
        if activeLayerKind == .vector {
            beginVectorLassoDuplicate()
            return
        }
        guard let selection, let canvasSize,
              layers.indices.contains(currentLayerIndex) else { return }
        // Same reasoning as `beginMove`: the copy is taken from flattened content, so bake first.
        guard commitAllInteractiveState() else { return }

        let sourceLayerIndex = currentLayerIndex
        let sourceWalk = renderTreeAndPoses(atFrame: currentFrame)
        guard let displayed = displayedCel(actedOnBy: selection, in: sourceWalk) else { return }
        let cel = layers[sourceLayerIndex].cels[displayed.index]
        guard Cel.checkedEndFrame(startFrame: currentFrame, frameCount: cel.frameCount) != nil else { return }
        let placement = independentRasterCopyPlacement(above: sourceLayerIndex)
        let shown: UIImage
        if layers[sourceLayerIndex].kind == .raster {
            let escaped = sourceWalk.tree.filter { placement.escapedRootIDs.contains($0.id) }
            guard let contribution = escaped.copyContribution(ofLeaf: sourceLayerIndex),
                  let recipe = makeFrameRecipe(atFrame: currentFrame, includeBackground: false,
                                               resolving: sourceWalk, including: [sourceLayerIndex]),
                  let image = FrameRecipe(tree: contribution, leaves: recipe.leaves,
                                          maskStacks: recipe.maskStacks, frame: recipe.frame,
                                          canvasSize: recipe.canvasSize, background: nil,
                                          quality: recipe.quality).composite()
            else { raise(.drawingSourceUnavailable); return }
            // The selected drawing alone, through the scope this independent root copy escapes.
            // Retained effects stay live; mask dependencies are read, never copied as siblings.
            shown = UIImage(cgImage: image, scale: 1, orientation: .up)
        } else {
            let derived = celContentProvider(atFrame: displayed.frame).content(for: cel, inheriting: displayed.inheritedPose)
            guard let tiers = PixelOps.rasterize(cel: cel, canvasSize: canvasSize,
                                               derived: derived, pose: displayed.inheritedPose) else { return }
            shown = tiers
        }
        let bounds = selection.bounds.intersection(CGRect(origin: .zero, size: canvasSize))
        guard bounds.width > 0, bounds.height > 0 else { return }

        let croppedPiece: UIImage
        do {
            let split = try PixelOps.maskedPiece(image: shown, path: selection.path, using: cel.raster.residency).get()
            croppedPiece = try split.piece.cropped(to: bounds).get().resolveImage().get()
        } catch { raise(.drawingSourceUnavailable); return }

        let sourceLayerID = layers[sourceLayerIndex].id
        let sourceCelID = cel.id
        // The independent copy starts where the artist pressed Duplicate and keeps the shown
        // source cel's duration. Its root destination escapes the source folder and root Repeat
        // scope; other poses/effects above that destination keep their normal layering.
        let newCel = Cel(id: UUID(), startFrame: currentFrame, frameCount: cel.frameCount,
                         raster: .empty(size: canvasSize))
        let newLayer = Layer(id: UUID(), name: defaultLayerName(for: .raster), opacity: 1.0, isVisible: true, cels: [newCel])
        let insertIndex = placement.index
        layers.insert(newLayer, at: insertIndex)
        currentLayerIndex = insertIndex
        let destinationWalk = renderTreeAndPoses(atFrame: currentFrame)
        let destination = displayedCel(inLayer: insertIndex, atFrame: currentFrame, in: destinationWalk)

        self.selection = nil
        let duplicateLift = FloatingTransform(position: CGPoint(x: bounds.midX, y: bounds.midY),
                                              scaleX: 1, scaleY: 1, rotation: 0)
        floatingPiece = FloatingPiece(
            kind: .duplicate,
            sourceLayerID: sourceLayerID, sourceCelID: sourceCelID,
            targetLayerID: newLayer.id, targetCelID: newCel.id,
            pieceImage: croppedPiece, baseSize: bounds.size,
            remainderPreview: nil,
            transform: duplicateLift, liftTransform: duplicateLift,
            mode: transformMode,
            // Pull back through the destination parent once; escaped source poses stay baked
            // in the copied pixels and retained destination poses are not applied twice.
            landingPose: destination?.inheritedPose
        )
    }

    /// **"To New Layer"** — TODO (93), beside Duplicate in the Select panel's action row: the
    /// selection is put on a new layer above this one and taken off this one, in one undo step. The
    /// owner asked for a better name than "cut", and this is the verb's own description — what
    /// leaves, and where it goes — rather than the clipboard's word for half of it.
    ///
    /// **The vector arm is `moveVectorSelectionToNewLayer`**, which is `beginVectorLassoDuplicate`'s
    /// split with the source's inside removed, and it floats the moved ink as Duplicate does. **This
    /// arm is the pixel one**: `PixelOps.maskedPiece` gives the piece and the remainder in one call,
    /// the piece becomes the new layer's raster and the remainder becomes this cel's, and — unlike the
    /// raster Duplicate, which defers its layer insertion to the commit because it has no pixels to
    /// record until then — both halves are on hand at once, so the step is recorded here and nothing
    /// floats. The artist who wants it elsewhere taps Move on the new layer, which is now current.
    func moveSelectionToNewLayer() {
        // All visible layers (TODO 15, owner ruling 2): one new layer per source layer, one Undo.
        if selectionSpansLayers {
            beginSpanningTransfer(.moveToNewLayer)
            return
        }
        if activeLayerKind == .vector {
            moveVectorSelectionToNewLayer()
            return
        }
        let requested = selection
        // `clearSelectionPixels`' reason: settle a lifted piece before reading the cel it left a
        // hole in.
        guard commitAllInteractiveState() else { return }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        guard let selection = requested, let canvasSize,
              let shown = displayedCel(actedOnBy: selection, in: walk) else { return }
        let celIndex = shown.index
        let sourceIndex = currentLayerIndex
        guard admitChildChange(inContainer: layers[sourceIndex].parentFolderID) else { return }
        let cel = layers[sourceIndex].cels[celIndex]
        let sourceLayerID = layers[sourceIndex].id
        // **Cut in the layer's own space**, the loop pulled back through its pose (`beginMove`): the
        // piece moves to a layer that sits directly above this one in the same container, so the same
        // transformation layers carry it and nothing needs resampling to keep it where the loop was.
        guard let fullImage = PixelOps.rasterize(cel: cel, canvasSize: canvasSize) else { return }
        let piece: RasterSource
        let remainder: RasterSource
        do {
            (piece, remainder) = try PixelOps.maskedPiece(image: fullImage,
                path: Self.layerSpacePath(selection.path, shownThrough:
                    inkPose(ofLayerAt: sourceIndex, showing: shown.frame, inheriting: shown.inheritedPose)),
                using: cel.raster.residency).get()
        } catch { raise(.drawingSourceUnavailable); return }

        // TODO (108): span exactly the source cel, not the whole scene — see the same note on
        // `beginDuplicate` above, which had the identical defect.
        commitRasterTransfer(sourceLayerID: sourceLayerID, celID: cel.id, insertAt: sourceIndex + 1,
                             piece: piece, remainder: remainder, label: .moveToNewLayer, clearsSelection: true)
    }

    /// **One raster layer's share of To New Layer or of a spanning Duplicate** — the piece becomes a new
    /// raster layer at `insertAt` in the source's own container, and, when `remainder` is given, the
    /// source cel becomes it, all as one recorded step. Pointer swaps only: `piece` and `remainder` come
    /// from `PixelOps.maskedPiece`, made here (single layer) or off main (`CanvasManager+SpanningSelection`).
    /// Unlike the raster Duplicate, which defers its layer insertion to the commit because it has no pixels
    /// to record until then, both halves are on hand at once, so the step is recorded here and nothing floats.
    ///
    /// Flattened into `raster` with the baked tier nil — `registerUndoableCelChange`'s rule for every
    /// commit path, or the remainder lands somewhere the eraser cannot reach.
    func commitRasterTransfer(sourceLayerID: UUID, celID: UUID, insertAt: Int, piece: RasterSource,
                              remainder: RasterSource?, label: HistoryActionLabel, clearsSelection: Bool) {
        guard let at = celIndices(forCel: celID, inLayer: sourceLayerID) else { return }
        let cel = layers[at.layer].cels[at.cel]
        let pieceRaster = preparedRasterTexture(source: piece, likeExisting: cel.raster)
        let newRaster = remainder.map { preparedRasterTexture(source: $0, likeExisting: cel.raster) }
        let newCel = Cel(id: UUID(), startFrame: cel.startFrame, frameCount: cel.frameCount, raster: pieceRaster)
        let newLayer = Layer(id: UUID(), name: defaultLayerName(for: .raster), opacity: 1.0,
                             isVisible: true, parentFolderID: layers[at.layer].parentFolderID,
                             cels: [newCel])
        let newLayerID = newLayer.id
        let oldRaster = cel.raster, oldBaked = cel.bakedImage

        layers.insert(newLayer, at: insertAt)
        if let newRaster { applyCelChange(layerID: sourceLayerID, celID: celID, raster: newRaster, baked: nil) }
        currentLayerIndex = insertAt
        if clearsSelection { self.selection = nil }

        let kept = RasterUndoCost.kept(
            from: RasterUndoCost.sources(rasters: [oldRaster], baked: [oldBaked]),
            to: RasterUndoCost.sources(rasters: [newRaster ?? oldRaster, pieceRaster]))
        recordUndo(label: label, spillables: kept, undo: { [weak self] in
            guard let self else { return }
            if let index = self.layers.firstIndex(where: { $0.id == newLayerID }) {
                self.layers.remove(at: index)
            }
            if newRaster != nil {
                self.applyCelChange(layerID: sourceLayerID, celID: celID, raster: oldRaster, baked: oldBaked)
            }
            self.currentLayerIndex = self.layerIndex(ofID: sourceLayerID)
                ?? min(self.currentLayerIndex, max(0, self.layers.count - 1))
        }, redo: { [weak self] in
            guard let self else { return }
            let at = min(insertAt, self.layers.count)
            self.layers.insert(newLayer, at: at)
            if let newRaster { self.applyCelChange(layerID: sourceLayerID, celID: celID, raster: newRaster, baked: nil) }
            self.currentLayerIndex = at
        })
    }

    // MARK: Adjusting the floating piece

    /// The pose a live drag produces: the affine, and Distort's four corners beside it — every tick of
    /// the overlay's drag (`FloatingPieceOverlayView.onPoseChange`).
    ///
    /// **One call rather than two**, for the reason `ObjectTransformDrag.Pose` gives: a path that
    /// could write one without the other is a path that can silently drop a field, and every arm of
    /// the overlay's drag produces both — `nil` from the arms that do not distort, which is the whole
    /// of what "this gesture left the corners alone" means.
    ///
    /// **Every box carries its gesture** (`boxNudge`) and the piece learns the pose at the lift — a
    /// lifted bitmap's too (TODO (179)): the overlay lays itself out on the tick, the canvas moves the
    /// ants with it (`onHeldPictureMoved`), and the `@Published` piece is written once, so a drag is not
    /// a SwiftUI pass over the editor per tick.
    func updateFloatingPose(transform: FloatingTransform, distortQuad: Quad?) {
        // A piece on its way down is where its set-down drew it (`MoveSetDown`).
        guard moveSetDown == nil else { return }
        let time = recordingOwnsMoveBox ? playbackNow() : nil
        guard carryBoxNudge(to: transform, distortQuad: distortQuad, recordingAt: time) else {
            floatingPiece?.transform = transform
            floatingPiece?.distortQuad = distortQuad
            return
        }
        // **§5.1 step 3 for the Move box: the quad surface routes its continuous values through the
        // recorder's own intercept** — KEYFRAMES.md §5. Before the preview rather than after it, so a
        // sample is timed to when the artist's finger reported the pose and not to whatever the preview
        // costs; and a no-op whenever no take is running, which is what keeps an unrecorded Move
        // byte-for-byte the gesture it was.
        if let time { recordContainerPoseSample(at: time) }
        showBoxNudge()
    }

    /// **A press on the Move bar — Mirror, Rotate or Reset — is a whole gesture**: the piece goes to
    /// `transform`, a box's preview with it, and the box's gesture lands at once as one undo step.
    private func pressFloating(to transform: FloatingTransform, distortQuad: Quad?) {
        guard moveSetDown == nil else { return }
        let time = recordingOwnsMoveBox ? playbackNow() : nil
        guard carryBoxNudge(to: transform, distortQuad: distortQuad, recordingAt: time) else {
            floatingPiece?.transform = transform
            floatingPiece?.distortQuad = distortQuad
            return
        }
        // Before the settle, which declines while a take owns the box — the press is then a pose the
        // take's picture has to show.
        showBoxNudge()
        settleBoxNudge()
    }

    // MARK: One gesture on a box that poses or grades

    /// **Opens a gesture on the box that is up, if none is** — the first tick of a drag, or a press of
    /// Mirror, Rotate or Reset, before the box moves. `BoxNudge` says why this is per gesture and never
    /// per box.
    ///
    /// Neither box that poses or grades takes anything from the document: its preview is held and its
    /// commit reads the document as it stands at the lift — which between gestures is exactly what every
    /// other writer left it as: a key placed by Add Keys, a node dragged in the graph editor, an undo. A
    /// lifted bitmap's gesture is its travel and nothing else: the piece lands only when it is set down.
    private func openBoxNudgeIfNeeded() {
        guard boxNudge == nil, let piece = floatingPiece else { return }
        switch piece.kind {
        case .containerPose:
            guard let target = piece.containerTarget, containerPose(of: target) != nil else { return }
        case .effectBox:
            guard let target = piece.containerTarget, storedEffect(of: target) != nil else { return }
        case .move, .duplicate:
            break
        }
        boxNudge = BoxNudge(frame: currentFrame, originTransform: piece.transform, originQuad: piece.distortQuad,
                            transform: piece.transform, distortQuad: piece.distortQuad)
    }

    /// Carries the box's gesture — opened first if none is — to `transform`. False for a piece with no
    /// gesture to carry: a box whose target has stopped posing or grading.
    private func carryBoxNudge(to transform: FloatingTransform, distortQuad: Quad?,
                               recordingAt time: TimeInterval?) -> Bool {
        if time != nil, let nudge = boxNudge, nudge.takeReports.isEmpty {
            // A take that starts with a nudge already open leaves its earlier travel eligible to land.
            boxNudge?.takeReports.append(.init(time: -.infinity, transform: nudge.transform,
                                               distortQuad: nudge.distortQuad))
        }
        openBoxNudgeIfNeeded()
        guard boxNudge != nil else { return false }
        if let time {
            boxNudge?.takeReports.append(.init(time: time, transform: transform, distortQuad: distortQuad))
        }
        boxNudge?.transform = transform
        boxNudge?.distortQuad = distortQuad
        return true
    }

    /// Restore the box travel the take can leave to an ordinary Move. A delayed tick can leave
    /// the box on screen long enough for a report beyond the endpoint to reach its preview.
    func finishMoveBoxTake(at deadline: TimeInterval) {
        guard let latest = boxNudge?.takeReports.last else { return }
        if latest.time <= deadline {
            boxNudge?.takeReports = []
        } else if let report = boxNudge?.takeReports.last(where: { $0.time <= deadline }) {
            boxNudge?.takeReports = []
            boxNudge?.transform = report.transform
            boxNudge?.distortQuad = report.distortQuad
            holdContainerBoxPose()
        } else {
            boxNudge = nil
            holdLivePose(nil)
        }
    }

    /// The box's preview at the gesture's travel — a transformation layer's pose or an effect box's
    /// grade, held, each returning at once for another kind; for a lifted bitmap, whose overlay has laid
    /// itself out already, the canvas is told so it moves the ants with it.
    private func showBoxNudge() {
        holdContainerBoxPose()
        holdEffectBoxLive()
        if floatingPiece?.kind.carriesPixels == true { onHeldPictureMoved?() }
    }

    /// **Ends the gesture on the box that is up: what it did lands as one undo step, routed at the
    /// frame it was made on, and the box stays up holding nothing** — the finger lifting off the box
    /// (`moveBoxLifted`), and each press of Mirror, Rotate and Reset. The frame it routes at is the
    /// gesture's own (`BoxNudge.frame`), so a settle that comes late — the box taken down mid-drag by a
    /// tool switch — still lands where the drag was made.
    ///
    /// **Not while a live take owns the box.** A take *is* playback, the finger can lift and land again
    /// inside one, and its samples compose onto the state the take found; settling between them would
    /// key the take's own preview. The take's commit writes from its base and takes the box down
    /// (`dismissRecordedMoveBox`), and a take that captured nothing settles the ordinary Move the
    /// artist made when it ends (`releaseMoveBoxAfterTake`), or at the lift of a finger still on it.
    func settleBoxNudge() {
        guard let piece = floatingPiece, let nudge = boxNudge, !recordingOwnsMoveBox else { return }
        boxNudge = nil
        placeBox(where: nudge)
        commitBoxNudge(nudge, of: piece)
    }

    /// **Drops the gesture that is open, leaving the document as the gesture found it** — Undo and
    /// Redo pressed with a finger still on the box. A drag is not a step until the finger lifts, and
    /// the two presses act on steps: settling it first would make the press undo the drag in the
    /// artist's hand instead of the step before it, and a Redo would find its stack cleared by a step
    /// nobody finished. The fill, the shape and the text session under a finger are discarded the same
    /// way. The box stays up under the finger; the drag carries on from where the box is, and the
    /// lift writes only what it moved since.
    ///
    /// Neither gesture wrote anything, so dropping it is letting its held pose or grade go. Not while a
    /// live take owns the box, for `settleBoxNudge`'s reason.
    func cancelBoxNudge() {
        guard let piece = floatingPiece, let nudge = boxNudge, !recordingOwnsMoveBox else { return }
        boxNudge = nil
        placeBox(where: nudge)
        switch piece.kind {
        case .effectBox: revertHeldGrade()
        case .containerPose: holdLivePose(nil)
        case .move, .duplicate: break
        }
    }

    /// **Puts the box back where its gesture found it and drops the gesture** — a drag that gave way to a
    /// canvas gesture, two fingers having come down together (`moveBoxGaveWay`, LASSO_MOVE.md §5.34). The
    /// preview is shown back at the origin first, so a lifted bitmap's ants and a transformation layer's
    /// bands follow the box home; then nothing is landed and no step is made. Not while a live take owns
    /// the box, for `settleBoxNudge`'s reason.
    func withdrawBoxNudge() {
        guard let nudge = boxNudge, !recordingOwnsMoveBox else { return }
        boxNudge?.transform = nudge.originTransform
        boxNudge?.distortQuad = nudge.originQuad
        showBoxNudge()
        cancelBoxNudge()
    }

    /// **The piece learns where its box is** — the gesture's travel, written once, when the gesture is
    /// over: the one publish of the box's pose a drag makes, and none for a gesture that went nowhere.
    private func placeBox(where nudge: BoxNudge) {
        guard var piece = floatingPiece,
              piece.transform != nudge.transform || piece.distortQuad != nudge.distortQuad else { return }
        piece.transform = nudge.transform
        piece.distortQuad = nudge.distortQuad
        floatingPiece = piece
    }

    /// Lands a gesture already taken off the box, as one undo step, and lets its held pose or grade go —
    /// after the commit, so the canvas re-poses from a document that already holds what was held. A
    /// lifted bitmap's gesture lands nothing: its travel is the piece's (`placeBox`), and the piece
    /// lands when it is set down.
    private func commitBoxNudge(_ nudge: BoxNudge, of piece: FloatingPiece) {
        switch piece.kind {
        case .effectBox:
            commitHeldGrade()
        case .containerPose:
            commitContainerNudge(nudge, of: piece)
            holdLivePose(nil)
        case .move, .duplicate:
            break
        }
    }

    /// **The frame a container box's preview is made at** — the gesture's own, so a scrub made while
    /// the drag is open cannot move what the canvas shows away from where the commit will land it. A
    /// take is the exception: it is playback, and the playhead is the frame it records at.
    private func liveFrame(of nudge: BoxNudge) -> Int { recordingOwnsMoveBox ? currentFrame : nudge.frame }

    /// **The pose the box is at, handed to the recorder** — KEYFRAMES.md §5's Move-box surface.
    ///
    /// It computes exactly what `holdContainerBoxPose` is about to show and what
    /// `commitContainerNudge` would commit, which is the point: a take's keys hold the same absolute
    /// poses an unrecorded Move would have written, so a recorded drag and a hand-keyed one cannot
    /// disagree about where the drawing went.
    ///
    /// **`resolvedPose(atFrame: currentFrame)` is re-read per sample rather than latched**, and that is
    /// what makes a take over an *already animated* container right: `containerPose(_:movedBy:in:)`
    /// composes the box's delta onto the pose in force at this frame, so the recorded curve carries the
    /// existing animation plus the drag — and the track it replaces is therefore not lost.
    private func recordContainerPoseSample(at time: TimeInterval) {
        guard let piece = floatingPiece,
              let target = piece.containerTarget, let nudge = boxNudge, let found = containerPose(of: target),
              let posed = Self.containerPose(found.resolvedPose(atFrame: currentFrame), movedBy: nudge,
                                             in: piece.localBox)
        else { return }
        recordMoveBoxSample(target, pose: posed, at: time)
    }

    /// **The container box's preview: hold the pose the box is at, and let the canvas re-pose to it** —
    /// TODO (164), the graph-node drag's mechanism (`livePose`).
    ///
    /// A raster piece previews itself — it is a bitmap and the overlay holds it — and a vector float
    /// previews through a latched `CATransform3D`. A transformation layer can do neither, because what
    /// it moves is other layers' content and §2.3 has it *re-posed* rather than resampled. So the
    /// preview is the pose: the canvas re-poses its bands from it on the tick (`LiveTransformEdit`),
    /// with no SwiftUI pass. It used to be written into `layers` on every tick, which was a pass over
    /// the whole editor per update and a copy of the layer to put back at the lift.
    ///
    /// **Folded by the commit's own fold** (`containerPoseMove`), at the frame the commit will route
    /// at, so the picture under the finger and the document after the lift cannot differ: keyed, the
    /// changed components keyed at that frame and an unkeyed one seeded; unkeyed, the stored base. A box
    /// back where its gesture found it holds nothing, and the canvas shows the document.
    private func holdContainerBoxPose() {
        guard let piece = floatingPiece, piece.kind == .containerPose, let target = piece.containerTarget,
              case .layer(let layerID) = target, let nudge = boxNudge, let found = containerPose(of: target)
        else { return }
        let frame = liveFrame(of: nudge)
        let rest = found.resolvedPose(atFrame: frame)
        guard let posed = Self.containerPose(rest, movedBy: nudge, in: piece.localBox),
              let move = containerPoseMove(target, restingAt: rest, movedTo: posed, atFrame: frame)
        else { return }
        holdLivePose(move.after == move.before ? nil : LivePose(layerID: layerID, holding: move.after))
    }

    /// Why **Distort** cannot act on what is floating, or nil when it can. One line under the Move
    /// bar's mode picker, in the artist's terms — the shape `selectionMembershipUnavailableReason`
    /// and `selectionEditUnavailableReason` already use, and for their reason: a control that does nothing
    /// says why.
    ///
    /// **It replaces `TransformMode.isImplemented` and the blanket *"Coming soon — acts like Uniform
    /// for now"* caption, both deleted with stage 5.** That caption was true of every float; this one
    /// is true of exactly the case that is still refused, and it names what would unblock it — which
    /// is §5.14's own distinction between "not yet" and "never", applied to a sentence instead of to
    /// an enum case.
    ///
    /// **A lassoed drawing is no longer the case, and the sentence that said so was stale for four
    /// days.** It refused ink on the measurement that a homography's local scale spans 1.3×–8.5×
    /// across one quad, so no single `VectorStroke.size` is right — true, and no longer a refusal:
    /// KEYFRAMES.md §8 stage 4's rest-space dab bake merged 2026-09-02, `BrushStamper.DabPose`
    /// answers `localScale` and `rotation` **per dab** exactly when the map is projective, and
    /// `PosedDabTarget` is wired into the shipped render. There is no single scalar on that path to
    /// be wrong. `VectorCanvas.posing(_:through:)`'s `Homography` overload is the entry point that
    /// reaches it.
    ///
    /// **What is refused now is a kind rather than a tool, and it is a *float* that carries one.** A
    /// placed image and a video store six numbers and a mirror bit where a homography needs eight —
    /// there is nowhere for the projective residue to live and no amount of composing invents one.
    /// Strokes, fills and text all survive a homography (`posing`'s three arms), so the refusal is
    /// exactly the two kinds that cannot, and it is per *float* with one sentence: a float carrying a
    /// photo almost always carries ink beside it, and a per-kind refusal is what stage 3c deleted.
    var distortUnavailableReason: String? {
        // **The container float's arm is gone, and it was the last "not yet" this sentence held.**
        // It read *"Distort is not available on a transformation layer yet"* and named the reason
        // exactly: rendering only had a keystone's linearisation at the box centre to fall back on,
        // MEASURED 218% wrong in local scale and 164 px out at the far corner. KEYFRAMES §8 stage 5b
        // removed that fallback — `LayerPose.mapping(atFrame:)` answers a `PoseMap`, the vector tier goes
        // through `VectorCanvas.posing(_:through: Homography)` and the raster tier through
        // `ImageWarp` — so the refusal ended when the linearisation did, and `containerPose(_:
        // movedBy:)` carries the residue the drag was already writing.
        guard transformMode == .distort else { return nil }
        // **A Duplicate Offset's box is refused by kind** — TRANSFORM_LAYER.md §2 ruling 15 and
        // §3.4: the copy is posed by five scalars (offset, scale, turn), and there is nowhere in
        // them for a keystone to live, which is a placed image's refusal exactly. The overlay reads
        // `FloatingPieceKind.acceptsDistort` so a corner drag in this mode scales rather than doing
        // nothing; this is the sentence that says why.
        if let piece = floatingPiece, !piece.kind.acceptsDistort {
            return "Distort can't reshape a Duplicate Offset — its box slides, resizes and turns."
        }
        guard let float = vectorFloat else { return nil }
        // **Named in the artist's own vocabulary, and it says what to do rather than what is wrong.**
        // §5.14's rule is that a reader must be able to tell a deferral from a refusal, and the artist
        // is a reader too — so this names the kind that is in the way and the move that clears it.
        // Move, scale, turn, Freeform and Mirror all still work on the piece as it stands.
        guard float.parts.contains(where: { $0.liftedInside.values.contains(where: VectorCanvas.refusesDistort) })
        else { return nil }
        return "Distort can't reshape a placed image or video — leave those out of the selection."
    }

    /// Whether a Distort corner drag is what a corner grip means right now. `vectorFloatIsFreeform`'s
    /// sibling, and it carries the refusal so the picker cannot promise a gesture the model declines:
    /// a float holding a photo shows the caption *and* keeps the corners scaling.
    var vectorFloatIsDistort: Bool { transformMode == .distort && distortUnavailableReason == nil }

    func setTransformMode(_ mode: TransformMode) {
        // Leaving Puppet keeps what the pins did: the bend is written as its one step and the piece stays
        // up for the mode picked, as every other mode change leaves it.
        if mode != .puppet { leavePuppetMode() }
        transformMode = mode
        floatingPiece?.mode = mode
    }

    /// The one line under the Move bar's picker: why the picked mode cannot act on this piece, or nil.
    var moveModeUnavailableReason: String? {
        transformMode == .puppet ? puppetUnavailableReason : distortUnavailableReason
    }

    // MARK: - The Move menu
    //
    // **Everything below answers for both kinds of floating piece**, and that symmetry is the whole
    // of stage 2. The bar used to be shown only while `floatingPiece != nil` — the *raster* Move —
    // so a lassoed vector piece got a transform box, a set of grips, and no menu at all: the
    // artist could drag it and nothing else. Each operation now has a raster arm and a vector arm,
    // and `canResetFloating` — the one property left that says when a button is *off* — exists so
    // that no button on the bar can be pressed and do nothing.
    //
    // **Mirror and the mode picker used to be the other two, and stage 3c retired both.** They
    // refused a piece carrying a placed image, whose whole placement was a `LayerTransform` with
    // nowhere to put a flip or a second axis scale; the image now stores its own shape
    // (`VectorImageElement.aspect`/`stretchAxis`/`mirrored`), so there is no kind either control can
    // refuse and the refusals are gone rather than left answering nil.

    /// Whether anything is floating — a raster Move/Duplicate piece, or a lassoed vector region.
    /// The Move bar is up exactly when this is true, and the Select panel is suppressed for exactly
    /// as long (`DrawingView`).
    var isAnyPieceFloating: Bool { floatingPiece != nil || vectorFloat != nil }

    /// The bar's Done button, and the tap-away that means the same thing. Both kinds settle here so a
    /// caller does not have to know which one it has.
    @discardableResult
    func commitAnyFloatingPiece() -> Bool {
        // Pins out: the commit button applies the bend and puts the piece down (Q1), once the lane's
        // settled answer lands.
        if puppet != nil {
            commitPuppet()
            return true
        }
        let raster = commitFloatingPieceIfNeeded()
        let vector = commitVectorFloatIfNeeded()
        return raster || vector
    }

    // MARK: The Move bar's Duplicate and Clear

    /// Whether the box up carries drawing — a lassoed region or a lifted bitmap — rather than a pose or a
    /// grade, which there is nothing to duplicate or clear of.
    var floatHoldsDrawing: Bool {
        if vectorFloat != nil { return true }
        return floatingPiece?.kind == .move || floatingPiece?.kind == .duplicate
    }

    /// Why Duplicate and Clear are off, in the artist's terms; nil when they work.
    var floatClearUnavailableReason: String? {
        puppet == nil ? nil : "Tap Done to set the pins down before duplicating or clearing."
    }

    var floatDuplicateUnavailableReason: String? {
        if let reason = floatClearUnavailableReason { return reason }
        guard let float = vectorFloat else { return nil }
        if !float.rasterParts.isEmpty { return "Duplicate can't stamp pixel layers under All Layers yet." }
        // A Move on a keyframed drawing is written as a key when the box comes down, which would carry a
        // stamp along with it.
        let keyed = float.parts.contains { part in
            guard let shown = part.displayed else { return false }
            let channel = existingAnimationChannel(forMovedElementIDs: part.insideIDs,
                                                   layerID: part.layerID, celID: part.celID)
            return transformWrite(layerID: part.layerID, celID: part.celID, channel: channel,
                                  atFrame: shown.frame) != .storedValue
        }
        return keyed ? "Duplicate can't stamp a keyframed drawing yet." : nil
    }

    /// **Duplicate**: the piece is stamped where it is now, as one undo step, and stays up.
    func duplicateFloatingPiece() {
        guard floatDuplicateUnavailableReason == nil else { return }
        if vectorFloat != nil { stampVectorFloat() } else { stampFloatingPiece() }
    }

    /// **Clear**: the Select bar's Clear, on the piece the box holds — its drawing is deleted and the box
    /// comes down.
    func clearFloatingDrawing() {
        guard floatClearUnavailableReason == nil else { return }
        if vectorFloat != nil { clearVectorFloat() } else { clearFloatingPiece() }
    }

    /// A lifted bitmap's Duplicate: the set-down, drawn on its lane, that keeps the piece up.
    private func stampFloatingPiece() {
        guard moveSetDown == nil, floatHoldsDrawing, var piece = floatingPiece else { return }
        if let nudge = boxNudge {
            piece.transform = nudge.transform
            piece.distortQuad = nudge.distortQuad
            boxNudge = nil
            floatingPiece = piece
        }
        guard let layer = layerIndex(ofID: piece.targetLayerID),
              let cel = layers[layer].cels.first(where: { $0.id == piece.targetCelID }) else { return }
        startMoveSetDown(piece, cel: cel, layerID: piece.targetLayerID, stamps: true)
    }

    /// A lifted bitmap's Clear: the cel keeps what the lift left in it. A Duplicate's piece, which was never
    /// written, takes its empty layer with it.
    private func clearFloatingPiece() {
        guard moveSetDown == nil, floatHoldsDrawing, let piece = floatingPiece else { return }
        floatingPiece = nil
        boxNudge = nil
        if piece.kind == .duplicate { return removeUnwrittenDuplicate(piece) }
        selection = nil
        guard let at = piece.targetCelID.flatMap({ celIndices(forCel: $0, inLayer: piece.targetLayerID) }) else { return }
        let cel = layers[at.layer].cels[at.cel]
        guard !piece.celHoldsRemainder else {
            return celContentChangedOutsideStroke(layerID: piece.targetLayerID, celID: cel.id)
        }
        let holed = RasterLayerTexture(size: cel.raster.size, source: piece.remainderPreview,
                                       strokeCount: max(cel.raster.strokeCount, 1), residency: cel.raster.residency)
        registerUndoableCelChange(layerID: piece.targetLayerID, celID: cel.id,
                                  oldRaster: cel.raster, oldBaked: cel.bakedImage,
                                  newRaster: holed, newBaked: nil, label: .clearSelection)
    }

    /// Takes away the layer a Duplicate inserted for a piece it never wrote.
    private func removeUnwrittenDuplicate(_ piece: FloatingPiece) {
        if let index = layerIndex(ofID: piece.targetLayerID) {
            layers.remove(at: index)
            currentLayerIndex = layerIndex(ofID: piece.sourceLayerID) ?? min(currentLayerIndex, max(0, layers.count - 1))
        }
        refreshUndoRedoState()
    }

    /// Why the membership picker cannot be *changed* on the active layer, or nil when it can. Shown
    /// under the picker in `SelectPanel`, in the artist's terms — the shape `selectionEditUnavailableReason`
    /// already uses, and for its reason: a control that is off says why.
    ///
    /// **A pixel layer is fixed on Cut, and it is a real limit rather than a policy.** Every one of
    /// the three consumers cuts at the selection there and can do nothing else: `PixelOps.maskedPiece`
    /// *is* Move's cut, `PixelOps.clear` is Clear's, and a recolour refuses on a pixel layer outright
    /// (`selectionEditUnavailableReason`). A raster cel has pixels and no elements, so "the strokes the loop
    /// touches" has nothing to name.
    ///
    /// **It reads the layer, not the float, and that is TODO item (23) rather than a refactor.**
    /// While it lived on the Move bar the only pixel case it could meet was a floating raster piece;
    /// now it is asked in the Select panel before anything has been lifted, and the honest subject of
    /// the sentence is the layer the artist is standing on. The two agree wherever both can be asked:
    /// a raster float can only have come off a raster layer.
    ///
    /// **Nothing here about a nudged float.** `setSelectionMembership` still refuses one — the guard
    /// is in the setter, where a new call site cannot get past it — but the refusal has no caption
    /// because there is no picker on screen to caption: `DrawingView` shows `SelectPanel` only when
    /// nothing floats (LASSO_MOVE.md §5.13).
    /// **A value layer gets its own sentence rather than the pixel one**, because it is a different
    /// refusal wearing the same shape: it holds no pixels *and* no elements
    /// (`Layer.hasNoDrawingSurface`), so nothing there cuts at the selection either. The voice is
    /// `Tool.textUnavailableReason(onLayerOfKind:)`'s, which already had to say this once.
    var selectionMembershipUnavailableReason: String? {
        guard layers.indices.contains(currentLayerIndex) else { return nil }
        switch layers[currentLayerIndex].kind {
        case .vector: return nil
        case .raster: return "A pixel layer can only cut at the selection."
        case .value:  return "A value layer holds nothing a lasso can catch."
        case .transform: return "A transform layer holds nothing a lasso can catch."
        case .scene3D: return "A 3D layer holds nothing a lasso can catch."
        }
    }

    /// The rule the picker should *show*. The artist's own choice, except on a pixel layer, which is
    /// fixed on Cut for the reason above and must not be shown holding a setting nothing obeys.
    var displayedSelectionMembership: LassoMembership {
        selectionMembershipUnavailableReason == nil ? selectionMembership : .cutting
    }

    /// Whether a corner drag on the **lassoed vector piece** stretches the two axes independently.
    ///
    /// **The one place the answer is decided**, and it stays a property rather than collapsing into
    /// its call site: `transformMode` is shared with the raster tier and survives the piece that was
    /// floating when it was chosen, so this is the name a reader of `CanvasView` follows to find out
    /// what a corner drag on *this* kind of float does.
    ///
    /// It carried a second term until stage 3c — `freeformUnavailableReason == nil`, which refused a
    /// float carrying a placed image. An image holds its own stretched shape now, so no float can
    /// refuse and the term went with the property.
    var vectorFloatIsFreeform: Bool { transformMode == .freeform }

    /// Mirror Horizontal / Mirror Vertical, about the piece's own centre and along its own axes — so
    /// a piece the artist has already turned mirrors across the axis they can see, not the screen's.
    func mirrorFloating(horizontal: Bool) {
        if let piece = shownFloatingPiece {
            var mirrored = piece.transform
            if horizontal { mirrored.flipH.toggle() } else { mirrored.flipV.toggle() }
            pressFloating(to: mirrored, distortQuad: piece.distortQuad)
            return
        }
        guard let float = vectorFloat else { return }
        let reflection = CGAffineTransform(translationX: float.pivot.x, y: float.pivot.y)
            .scaledBy(x: horizontal ? -1 : 1, y: horizontal ? 1 : -1)
            .translatedBy(x: -float.pivot.x, y: -float.pivot.y)
        applyToVectorFloat(transform: float.frame.transform, aspect: float.frame.aspect,
                           stretchAxis: float.frame.stretchAxis, distort: float.distort,
                           mirror: float.mirror.concatenating(reflection))
    }

    /// Rotate by a whole number of eighth-turns: ±1 is the Rotate 45° pair the owner asked for,
    /// ±2 the Rotate 90° pair that was already there. **Composed onto the rotation the box already
    /// has, then re-quantised** — see `FixedAngleRotation`, which is where the exactness argument
    /// lives and why eight presses of 45° land the piece bit-exactly where it started.
    func rotateFloating(eighths: Int) {
        if let piece = shownFloatingPiece {
            var turned = piece.transform
            turned.rotation = FixedAngleRotation.stepped(from: piece.transform.rotation,
                                                         lift: piece.liftTransform.rotation, eighths: eighths)
            pressFloating(to: turned, distortQuad: piece.distortQuad)
            return
        }
        guard let float = vectorFloat else { return }
        var turned = float.frame.transform
        turned.rotation = FixedAngleRotation.stepped(from: turned.rotation,
                                                     lift: float.liftFrameTransform.rotation,
                                                     eighths: eighths)
        applyToVectorFloat(transform: turned, aspect: float.frame.aspect,
                           stretchAxis: float.frame.stretchAxis, distort: float.distort,
                           mirror: float.mirror)
    }

    /// Whether **Reset** has anything to put back. False the instant the piece is already sitting
    /// exactly where it was picked up, which is what stops the button from spending an undo step
    /// doing nothing — the same reason it is disabled rather than merely inert.
    ///
    /// **`frame.boxAngle` is deliberately not a fourth term here, and `resetFloating` deliberately
    /// leaves it alone.** This is where §5.16 ("Reset is one undoable step") meets §5.21 ("turning
    /// the box costs no undo step"), and they resolve against including it, for two reasons that
    /// point the same way:
    ///
    ///   * *A turned box would make Reset pressable on a piece that has not moved.* `resetFloating`
    ///     would then call `applyToVectorFloat` with the lift's own transform — a zero-delta nudge,
    ///     which is still a nudge, and on an otherwise untouched float it is `nudges == 1` and
    ///     therefore the step that carries the pre-split display list. One press of Undo afterwards
    ///     would rejoin the cut stroke and dismiss the float. That is exactly the harm §5.21 exists
    ///     to prevent, reached through the Reset button instead of through the knob.
    ///   * *It would be a change no undo could give back.* `registerVectorFloatNudgeUndo` restores
    ///     `frame.transform`, `frame.aspect` and `mirror` — not the box angle, and correctly so,
    ///     since §5.21 keeps that off the stack in both directions. A Reset that straightened the box
    ///     would destroy a hand-fit the following Undo could not return, which is the one thing an
    ///     undoable operation must not do.
    ///
    /// So Reset answers "put the *drawing* back where I picked it up", and the box angle is not where
    /// the drawing is. The artist straightens the box the same way they turned it — by the knob,
    /// freely, the way a zoom is un-zoomed. It goes when the float goes, at commit or at cancel.
    var canResetFloating: Bool {
        // **`distortQuad` is the raster arm's second term, and it is the aspect's argument one tier
        // over**: a piece dragged back to the position, scale and rotation it lifted at but left with
        // a pulled corner is not sitting where it was picked up, and Reset is the only way back to a
        // square box. It is a *stored shape*, exactly like `frame.aspect` below, so it belongs on the
        // same side of this question.
        if let piece = shownFloatingPiece {
            return piece.transform != piece.liftTransform || piece.distortQuad != nil
        }
        guard let float = vectorFloat else { return false }
        // The aspect is the third term for the same reason it is the third argument to
        // `applyToVectorFloat`: a piece stretched back to its original *area* and rotation is still
        // not where it was picked up, and Reset is the only way back to a square box.
        //
        // **`frame.stretchAxis` is not a fourth term, and does not need to be.** It changes the map
        // only through the aspect — at `aspect == 1` a scalar commutes with the rotation and the axis
        // is a no-op — so a piece whose only remaining difference is the axis it was once stretched
        // about really *is* sitting where it was picked up. `resetFloating` writes 0 into it anyway,
        // so nothing survives a Reset that could surprise the next stretch.
        // **`distort` is the fourth term, and it is the aspect's argument at its strongest**: a piece
        // dragged back to the position, scale and rotation it lifted at but left with a pulled corner
        // is not sitting where it was picked up, and Reset is the only way back to a square box. It is
        // the raster arm's `distortQuad != nil`, one tier over.
        return float.frame.transform != float.liftFrameTransform || float.frame.aspect != 1
            || float.mirror != .identity || float.distort != nil
    }

    /// **Reset**: the piece snaps back to exactly where it was picked up — position, scale, rotation
    /// and any mirror — in one tap, undoing the dragging without undoing the lift.
    ///
    /// **It is one undoable step, not a shortcut for "undo every nudge"** (owner's question, decided
    /// here). LASSO_MOVE.md §5's settled rule is one step per nudge, and Reset is one thing the artist
    /// did: one press of Undo puts the piece back where it was before the Reset, exactly as one press
    /// takes back a drag. Spelling it as "undo every nudge" would be worse in two concrete ways —
    /// one tap would silently consume an unbounded number of history steps, and on a vector float the
    /// *first* nudge's step is the one that also un-does the split and dismisses the float, so
    /// "undo every nudge" would tear the piece down and put the artist back before they ever pressed
    /// Move. "Snap it back to where I picked it up" is not "forget that I picked it up".
    ///
    /// The raster arm records nothing, and that is the same rule rather than an exception: a raster
    /// Move puts **one** step on the stack, at the bake, and nothing about the in-flight transform is
    /// undoable — so there is no per-nudge step for Reset to sit beside. One Undo after the bake still
    /// reverts the whole move, Reset or no Reset. The two boxes take the vector rule: a press is a
    /// gesture, and it settles as one step like a drag does.
    func resetFloating() {
        guard canResetFloating else { return }
        if let piece = floatingPiece {
            // "Snap it back to where I picked it up" includes the shape it was picked up in, and a
            // lift is always undistorted — `beginMove` and `beginDuplicate` build the piece from a
            // rectangle. Written as nil rather than as `Quad.rect(localBox)` so the reset piece is
            // the *same value* an unlifted one is, and every `distortQuad != nil` question above
            // answers the way it did before the drag.
            pressFloating(to: piece.liftTransform, distortQuad: nil)
            return
        }
        guard let float = vectorFloat else { return }
        // Every lift starts unstretched; Reset restores that whole shape.
        // `distort: nil` for the same reason `aspect: 1` is here: "snap it back to where I picked it
        // up" includes the shape it was picked up in, and a lift is always undistorted.
        applyToVectorFloat(transform: float.liftFrameTransform, aspect: 1, stretchAxis: 0,
                           distort: nil, mirror: .identity)
    }

    // MARK: Committing

    /// **Puts the floating piece down** — its picture at the current transform drawn into its target cel as one undo
    /// step — or nothing, when nothing floats. A lifted bitmap is drawn into its cel **on the set-down's lane** (R1;
    /// SCHEDULER.md rules 1–2: on main it took 40–104 ms at 5000², BUGS.md Dec 6), and the piece stays up — hole and
    /// picture — until it lands (`MoveSetDown`). True when the piece is down or on its way down; false when it stays.
    @discardableResult
    func commitFloatingPieceIfNeeded() -> Bool {
        // Already on its way down: it lands on its own, in order.
        if moveSetDown != nil {
            putDownAfterStamp()
            return true
        }
        if recordingOwnsMoveBox {
            stopRecording()
            if floatingPiece == nil { return true }
        }
        // A bent raster piece goes down once the lane has made its canvas-resolution picture (PUPPET_WARP.md §3.5):
        // started here, landed by the lane. Pins out with no bend write nothing.
        if rasterPuppetHoldsBend { setDownRasterPuppet(); return false }
        if puppet?.bendsRaster == true { cancelPuppet() }
        guard var piece = floatingPiece, canvasSize != nil else { return false }
        // **The two boxes bake nothing and return here**, before a single line of the pixel path
        // below. Neither has a `pieceImage` worth rendering, a remainder to composite against or a cel
        // to write into: every gesture they took has already landed at its own settle, and what is
        // left is at most the one still open — a routed write onto `Layer.transform`, or five onto a
        // grade.
        if piece.kind == .containerPose || piece.kind == .effectBox {
            floatingPiece = nil
            if let nudge = boxNudge {
                boxNudge = nil
                commitBoxNudge(nudge, of: piece)
            }
            return true
        }
        // A bitmap set down with a finger still on its box — a tool switch or a save mid-drag — lands
        // where the box is, which the piece has not learnt yet (`boxNudge`).
        if let nudge = boxNudge {
            piece.transform = nudge.transform
            piece.distortQuad = nudge.distortQuad
        }
        guard let targetLayerIndex = layerIndex(ofID: piece.targetLayerID),
              let targetCelIndex = layers[targetLayerIndex].cels.firstIndex(where: { $0.id == piece.targetCelID }) else {
            floatingPiece = nil; boxNudge = nil
            if piece.kind == .move { selection = nil }
            return true
        }

        boxNudge = nil
        floatingPiece = piece
        startMoveSetDown(piece, cel: layers[targetLayerIndex].cels[targetCelIndex],
                         layerID: layers[targetLayerIndex].id)
        return true
    }

    /// **Starts the set-down on its lane.** Main reads only references — the piece, the target cel's tiers; the job draws
    /// the piece at its transform, pulls it back through `landingPose`, composites it over the cel's remainder (a Move)
    /// or its own picture (a Duplicate) and answers the new raster; the landing swaps it in as the one undo step.
    private func startMoveSetDown(_ piece: FloatingPiece, cel: Cel, layerID: UUID, stamps: Bool = false) {
        guard let canvasSize else { return }
        var held = MoveSetDown(piece: piece, targetLayerID: layerID, targetCelID: cel.id,
                               source: CelContentIdentity(cel), oldRaster: cel.raster, oldBaked: cel.bakedImage)
        held.stamps = stamps
        moveSetDown = held
        let cancel = held.cancel
        let base = piece.kind == .move ? piece.remainderPreview ?? cel.bakedImage : cel.bakedImage
        let existing = cel.raster
        MainActor.assumeIsolated {
            moveSetDownLane.request { [weak self] in
                guard self?.moveSetDown?.cancel === cancel else { return nil }
                return {
                    #if targetEnvironment(simulator)
                    // UI tests only (`-uiTestHoldMoveSetDown <seconds>`): the set-down waits on its own lane, so a test
                    // can act while it computes, as an artist does on a large canvas.
                    let hold = UserDefaults.standard.double(forKey: "uiTestHoldMoveSetDown")
                    if hold > 0 { Thread.sleep(forTimeInterval: hold) }
                    #endif
                    let raster = cancel.isCancelled ? nil
                        : Self.setDownRaster(piece, over: base, like: existing, canvasSize: canvasSize)
                    return { [weak self] in self?.landMoveSetDown(raster, cancel: cancel) }
                }
            }
        }
    }

    /// **The piece drawn into its cel** — the set-down's canvas-sized work, off main. Nil when a picture cannot be read
    /// or the landing pose has no inverse.
    nonisolated static func setDownRaster(_ piece: FloatingPiece, over base: RasterSource?, like existing: RasterLayerTexture,
                                          canvasSize: CGSize) -> RasterLayerTexture? {
        do {
            // The piece floats in canvas points, where the artist sees it; the layer stores its pixels in its own space,
            // so what lands is the picture written back through the pose it is shown through (`landingPose`) — the
            // identity on a layer nothing poses.
            let shown = try PixelOps.render(floatingPiece: piece, into: canvasSize,
                                            using: existing.residency).get().resolveImage().get()
            let rendered: UIImage
            if let pose = piece.landingPose {
                guard let inverse = pose.inverse, let image = PixelOps.posed(shown, through: inverse) else { return nil }
                rendered = image
            } else { rendered = shown }
            let source = try PixelOps.compositeOver(base: try base?.resolveImage().get(), overlay: rendered,
                                                   using: existing.residency).get()
            return RasterLayerTexture(size: existing.size, source: source, strokeCount: max(existing.strokeCount, 1))
        } catch { return nil }
    }

    /// **The set-down's answer on main**: pointers swapped and the one undo step registered, if the target cel is still
    /// as the set-down read it. A cel changed meanwhile keeps the piece up, floating, and says so — never a Move lost
    /// silently. Then what waited for the set-down runs, in order.
    private func landMoveSetDown(_ raster: RasterLayerTexture?, cancel: CancelToken) {
        guard let held = moveSetDown, held.cancel === cancel else { return }
        moveSetDown = nil
        defer { runMoveSetDownWaiters(held.waiters) }
        guard let raster else { raise(.drawingSourceUnavailable); return }
        guard let at = celIndices(forCel: held.targetCelID, inLayer: held.targetLayerID),
              CelContentIdentity(layers[at.layer].cels[at.cel]) == held.source else {
            raise(.drawingSourceUnavailable); return
        }
        if held.stamps { return landStamp(raster, of: held, layerIndex: at.layer) }
        // The selection and held picture are released only once the complete landing is ready.
        floatingPiece = nil
        boxNudge = nil
        if held.piece.kind == .move { selection = nil }
        switch held.piece.kind {
        case .containerPose, .effectBox: break // the native boxes never set down pixels
        case .move:
            registerUndoableCelChange(layerID: held.targetLayerID, celID: held.targetCelID,
                                       oldRaster: held.oldRaster, oldBaked: held.oldBaked,
                                       newRaster: raster, newBaked: nil, label: .move)
        case .duplicate:
            registerUndoableLayerInsertion(layerIndex: at.layer, finalRaster: raster, label: .duplicatePiece)
        }
    }

    /// **A stamp's answer on main**: the cel takes the picture with the piece drawn in as one undo step, and the
    /// piece stays up over it, a copy still to be written.
    private func landStamp(_ raster: RasterLayerTexture, of held: MoveSetDown, layerIndex: Int) {
        // A Duplicate's new layer is not in the history until something is written to it.
        if held.piece.kind == .duplicate {
            registerUndoableLayerInsertion(layerIndex: layerIndex, finalRaster: held.oldRaster, label: .duplicatePiece)
        }
        let before = held.piece
        var after = before
        after.kind = .move
        after.sourceLayerID = held.targetLayerID
        after.sourceCelID = held.targetCelID
        after.remainderPreview = raster.snapshot()
        after.celHoldsRemainder = true
        // The piece's picture names the box: once it is down or replaced, a press leaves the next box alone.
        let box: (FloatingPiece) -> Void = { [weak self] state in
            guard let self, self.floatingPiece?.pieceImage === state.pieceImage else { return }
            self.floatingPiece?.remainderPreview = state.remainderPreview
            self.floatingPiece?.celHoldsRemainder = state.celHoldsRemainder
        }
        floatingPiece?.kind = after.kind
        floatingPiece?.sourceLayerID = after.sourceLayerID
        floatingPiece?.sourceCelID = after.sourceCelID
        box(after)
        registerUndoableCelChange(layerID: held.targetLayerID, celID: held.targetCelID,
                                  oldRaster: held.oldRaster, oldBaked: held.oldBaked,
                                  newRaster: raster, newBaked: nil, label: .duplicatePiece,
                                  beside: { undoing in
                                      var state = undoing ? before : after
                                      // A new layer's Duplicate had no hole to show: its cel was empty.
                                      if undoing, state.kind == .duplicate { state.celHoldsRemainder = true }
                                      box(state)
                                  })
    }

    /// Asked for the box down while a stamp computes: it goes down once the stamp has landed.
    func putDownAfterStamp() {
        guard let held = moveSetDown, held.stamps, !held.putsDownAfter else { return }
        moveSetDown?.putsDownAfter = true
        moveSetDown?.waiters.append { [weak self] in self?.commitFloatingPieceIfNeeded() }
    }

    private func runMoveSetDownWaiters(_ waiters: [() -> Void]) {
        guard !waiters.isEmpty else { return }
        DispatchQueue.main.async { waiters.forEach { $0() } }
    }

    /// **Runs `body` once the piece being set down has landed** (or its set-down ended without it), on main after the
    /// landing has returned — starting the set-down of a lifted bitmap still floating; false and nothing run when no
    /// set-down is computing. What a save waits on.
    @discardableResult
    func whenMoveSetDownLands(_ body: @escaping () -> Void) -> Bool {
        if moveSetDown == nil, floatingPieceHoldsUnsettledEdit, !rasterPuppetHoldsBend { commitFloatingPieceIfNeeded() }
        guard moveSetDown != nil else { return false }
        moveSetDown?.waiters.append(body)
        return true
    }

    /// **A piece being set down holds no touches**: its box is inert until it lands, so the canvas belongs to the tool
    /// picked meanwhile — a stroke is drawn at once (`landAfterMoveSetDown`). What `CanvasTouchInputs` reads as a piece
    /// floating; the piece and its hole stay drawn.
    var floatingPieceHoldsTheCanvas: Bool { floatingPiece != nil && moveSetDown == nil }

    /// **A raster stroke drawn while a Move's set-down computes lands after it** — Liquify's rule (owner, Dec 6: drawn
    /// at once, never refused; `landAfterLiquify`): `landing` writes the stroke once the piece is down, so Undo takes the
    /// stroke first and the Move next. False, and nothing queued, when no set-down is computing.
    func landAfterMoveSetDown(_ landing: @escaping () -> Void) -> Bool {
        guard moveSetDown != nil else { return false }
        moveSetDown?.landingsBehind += 1
        moveSetDown?.waiters.append(landing)
        return true
    }

    /// **An Undo pressed while a piece is being set down takes the Move back, and the press is spent** — the set-down is
    /// the Move's one step, so its Undo is the cel as it was before the lift: the job is cancelled, nothing lands, the
    /// piece goes. With strokes waiting to land after it, the newest thing is the last of those: the press waits behind
    /// them and undoes that stroke once it has landed. True when it took one back.
    func takeBackMoveSetDown() -> Bool {
        guard let held = moveSetDown else { return false }
        if held.landingsBehind > 0 {
            moveSetDown?.waiters.append { [weak self] in self?.undo() }
            return true
        }
        held.cancel.cancel()
        MainActor.assumeIsolated { moveSetDownLane.cancel() }
        moveSetDown = nil
        // A stamp still computing is all Undo takes back: the box stays where it is.
        if held.stamps {
            runMoveSetDownWaiters(held.waiters)
            refreshUndoRedoState()
            return true
        }
        floatingPiece = nil
        boxNudge = nil
        if held.piece.kind == .move { selection = nil }
        // A Duplicate inserted its empty layer at the lift; taking the Duplicate back takes the layer too.
        if held.piece.kind == .duplicate { removeUnwrittenDuplicate(held.piece) }
        runMoveSetDownWaiters(held.waiters)
        refreshUndoRedoState()
        return true
    }

    /// **Cancels a lift still computing** — the artist moved on before its box came up; it wrote nothing.
    func cancelMoveLift() {
        guard let lift = moveLift else { return }
        lift.cancel.cancel()
        moveLift = nil
        MainActor.assumeIsolated { moveLiftLane.cancel() }
    }

    /// **An Undo pressed while a lift computes takes the Move back, and the press is spent** — the lift is the newest
    /// thing the artist did and is in no step (the fill's rule, `takeBackDrawingFill`). True when it took one back.
    func takeBackMoveLift() -> Bool {
        guard moveLift != nil else { return false }
        cancelMoveLift()
        refreshUndoRedoState()
        return true
    }

    /// **One container gesture's commit** — the box's travel since the gesture began, routed through
    /// `commitContainerPose` at the frame the gesture was made on, onto the pose the document holds
    /// there now. Nothing is put back first: the gesture wrote nothing (`holdContainerBoxPose`), so the
    /// step's undo baseline is the pose the drag started from.
    ///
    /// **A move that ended where it began writes nothing at all** — including no undo step — which is
    /// the raster arm's own behaviour reached by comparing poses rather than pixels.
    private func commitContainerNudge(_ nudge: BoxNudge, of piece: FloatingPiece) {
        guard let target = piece.containerTarget, let found = containerPose(of: target) else { return }
        let rest = found.resolvedPose(atFrame: nudge.frame)
        guard let posed = Self.containerPose(rest, movedBy: nudge, in: piece.localBox), posed != rest
        else { return }
        commitContainerPose(target, restingAt: rest, movedTo: posed, atFrame: nudge.frame)
    }

    // MARK: Clipboard selection actions

    @MainActor
    @discardableResult
    func copySelectionToPasteboard() -> Bool {
        // All visible layers (TODO 15, owner ruling 3): the picture as seen, every taken layer merged.
        if selectionSpansLayers { return copySpanningSelection() }
        let requested = selection
        guard commitAllInteractiveState(), let selection = requested else { return false }
        guard let copied = preparedSelectionCopy(selection) else { return false }
        publishSelectionCopy(copied)
        return true
    }

    @MainActor
    @discardableResult
    func cutSelectionToPasteboard() -> Bool {
        // All visible layers (TODO 15): the merged copy, then Clear across layers as one Undo.
        if selectionSpansLayers { return copySpanningSelection(thenClear: true) }
        let requested = selection
        guard commitAllInteractiveState(), let selection = requested,
              let copied = preparedSelectionCopy(selection) else { return false }
        // Clipboard preparation and Clear share one shown target. Validate its captured identities
        // before the artwork write, without resolving the target at a second time.
        guard layers.indices.contains(currentLayerIndex),
              layers[currentLayerIndex].id == copied.layerID,
              layers[currentLayerIndex].cels.indices.contains(copied.shown.index),
              layers[currentLayerIndex].cels[copied.shown.index].id == copied.celID else { return false }
        guard clearSelectionPixels(selection, at: copied.shown, inLayer: currentLayerIndex) else { return false }
        publishSelectionCopy(copied)
        return true
    }

    /// Copy the pixels this selection is shown over, at the source time supplied by the render walk.
    /// Native ink derives through cel/group and container poses; raster backing follows only its
    /// container, exactly as the normal frozen leaf does. A failed picture/crop never admits a Cut.
    @MainActor
    private func preparedSelectionCopy(_ selection: Selection)
        -> (shown: DisplayedCel, layerID: UUID, celID: UUID, image: UIImage, native: Data?)? {
        guard let canvasSize else { return nil }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        guard let shown = displayedCel(actedOnBy: selection, in: walk) else { return nil }
        let layerID = layers[currentLayerIndex].id
        let cel = layers[currentLayerIndex].cels[shown.index]
        let derived = celContentProvider(atFrame: shown.frame).content(for: cel, inheriting: shown.inheritedPose)
        guard let flattened = PixelOps.rasterize(cel: cel, canvasSize: canvasSize,
                                                derived: derived, pose: shown.inheritedPose),
              let cropped = PixelOps.copiedSubimage(of: flattened, in: selection.path.boundingBoxOfPath)
        else { return nil }
        do {
            let native = try nativeSelectionCopy(selection, displayed: shown)
            return (shown, layerID, cel.id, cropped, native)
        } catch { raise(.drawingSourceUnavailable); return nil }
    }

    private func publishSelectionCopy(_ copied: (shown: DisplayedCel, layerID: UUID, celID: UUID,
                                                  image: UIImage, native: Data?)) {
        if let native = copied.native {
            UIPasteboard.general.setItems([[SelectionClipboard.type: native,
                                           "com.apple.uikit.image": copied.image]])
        } else { UIPasteboard.general.image = copied.image }
    }

    // MARK: Fill / Clear (one-shot pixel edits on the current selection)

    /// The shared write admission for Fill, Clear and Cut's Clear half. A generated picture keeps
    /// its recipe; Copy is a read and deliberately does not pass through this gate.
    private func admitSelectionContentWrite(at shown: DisplayedCel, inLayer layerIndex: Int) -> Bool {
        guard layers.indices.contains(layerIndex),
              layers[layerIndex].cels.indices.contains(shown.index) else { return false }
        guard layers[layerIndex].cels[shown.index].interpolation == nil else {
            raise(.cannotEditDerivedSelection)
            return false
        }
        return true
    }

    func fillSelection() {
        let requested = selection
        // `commitAllInteractiveState`, not `beginCanvasEdit`: a selection now outlives a Move lift
        // (see `beginMove`), so without settling the piece first this would paint into the cel that
        // is currently showing a hole, and the piece would then bake over the top of it.
        guard commitAllInteractiveState() else { return }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        guard let selection = requested,
              let shown = displayedCel(actedOnBy: selection, in: walk),
              admitSelectionContentWrite(at: shown, inLayer: currentLayerIndex) else { return }
        // The same add path the fill tool and Add → Rectangle take, so "Fill" means one thing
        // whichever door it arrives from: a vector layer gets an element on top of everything
        // (LASSO_FILL.md §2a's *"cover everything"*), a raster layer gets pixels.
        layDownSolidFill(Self.layerSpacePath(selection.path, shownThrough:
                            inkPose(ofLayerAt: currentLayerIndex, showing: shown.frame, inheriting: shown.inheritedPose)),
                         color: brushColor.resolvedUIColor(opacity: toolProfiles.brush.opacity),
                         layerIndex: currentLayerIndex, celIndex: shown.index, label: .fill)
    }

    /// **Everything the loop catches goes, under the rule the artist picked in the Select panel**
    /// (LASSO_MOVE.md §5.26) — Enclosed, Cut or Touching, the same three `beginVectorLassoMove` and
    /// `beginSelectionEdit` read, with no exception for this button.
    ///
    /// > *"clear does not work (in the selection menu). It should clear all the stuff in the
    /// > selection."* — owner, 2026-08-28.
    ///
    /// It did not, on a vector layer, and the reason was that the walk this replaced only ever looked
    /// at `element.fill` and `continue`d past every stroke, text object and placed image. An artist
    /// who draws with strokes — which is all of them — pressed a button that did nothing. The two
    /// tests named `testClear…` in `LassoMoveLogicTests` were watched failing on the old code before
    /// this was written.
    ///
    /// **Under Cut a stroke hanging outside the loop is bisected and only the inside half goes**, and
    /// that is the consistent answer three ways: it is what the raster arm below does, it is what an
    /// eraser does, and it is what the old walk already did to *fills*. **Under Touching the whole
    /// stroke goes, ink outside the loop included, and under Enclosed it does not go at all.** That is
    /// the picker doing what it says, and it is the owner's ruling of 2026-09-02 taken with the
    /// consequence in front of them — one rule for every tool beats a Clear that quietly answers to a
    /// rule of its own.
    ///
    /// **So this is `splitForLassoMove`, with the inside thrown away instead of lifted.** Calling that
    /// function and deleting the ids it reports was chosen over a sibling beside it or a third
    /// parameter on it, because a Clear needs the whole of what it already computes and none of what
    /// it already refuses to do:
    ///
    ///   * the split is the deliverable — the per-kind rules, the stroke bisection under Cut, the
    ///     fill boolean, the broad phase and `lassoFillRule` — and `insideIDs` is *exactly* the
    ///     delete list under all three rules, so the two answers a Clear needs are the two the
    ///     function returns;
    ///   * nothing about a float lives inside it. Fresh id minting and `DabLattice` re-keying happen
    ///     in `piece(of:)`, where they are as right for a survivor as for a traveller: the outside
    ///     half of a cut stroke keeps drawing on its parent's lattice, so clearing one end of a
    ///     scattering brush's line does not re-roll the end that stayed. `suppressedElementIDs` is
    ///     `beginVectorLassoMove`'s business and is untouched here, and `mayDiverge` — one `O(n)`
    ///     pass, next to the path booleans — answers a question about an isolated render that a Clear
    ///     never performs, so it is ignored rather than worked around.
    ///
    /// A parameter would have had to say "and do not tell me what is inside", which is the one thing
    /// the function is for; a sibling would have duplicated the five things TODO item (20) already
    /// gave one home.
    ///
    /// **Nil means nothing to delete**, and for a Clear that is still no undo step — not the error it
    /// would be for a lift. It is no longer *silent* in one case: an Enclosed rule that excluded a
    /// loop full of ink raises §5.24's notice, exactly as a lift and a recolour do, because there the
    /// artist's own choice is what emptied the answer. Bare paper says nothing, as §5.9 rules. Nil is
    /// also "nothing was cut": `splitForLassoMove` cuts a stroke or a fill only when a piece of it
    /// lands inside, so an empty `insideIDs` guarantees the list it built is element-for-element the
    /// one it was given.
    ///
    /// **Text and placed images cannot be cut, so under Cut a Clear deletes one whose *centre* the
    /// loop contains and leaves one whose corner it merely clips.** Not a new rule — it is Cut's rule
    /// for the two kinds that have no spine (LASSO_MOVE.md §5.3 and §5.23,
    /// `caught(_:by:bounds:using:membership:)`), the cut rule rounded to the nearest whole object.
    /// Under Enclosed and Touching those two kinds answer by their **own quad** instead (§5.23), which
    /// is the same answer a lift and a recolour now give: inventing a different one here would mean
    /// the same loop caught a text box for Move and not for Clear.
    ///
    /// **An eraser mark is an ordinary element**, as it is for a move (owner, 2026-08-22): a punch
    /// inside the loop is deleted with the ink around it. LASSO_MOVE.md §5.4's centre-line rule has a
    /// visible consequence here that it also has for Move — a thick stroke whose spine lies outside
    /// the loop is not caught, so its ink can survive inside the cleared region — and that is the
    /// owner's settled ruling of 2026-08-21 rather than something for this function to second-guess.
    ///
    /// A linked in-between refuses through the same shown-target admission as Fill and Cut;
    /// its hand-drawn source must be chosen explicitly. Whole-cel Clear remains a separate command.
    func clearSelectionPixels() {
        let requested = selection
        // `commitAllInteractiveState`, not `beginCanvasEdit`: a selection now outlives a Move lift
        // (see `beginMove`), so without settling the piece first this would paint into the cel that
        // is currently showing a hole, and the piece would then bake over the top of it.
        guard commitAllInteractiveState() else { return }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        guard let selection = requested else { return }
        let targets = selectionTargets(actedOnBy: selection, in: walk)
        // **All visible layers (TODO 15): a generated in-between under the loop refuses the whole
        // Clear**, as the folder Move does — never a Clear that empties some layers and not others.
        guard targets.allSatisfy({ layers[$0.layerIndex].cels[$0.shown.index].interpolation == nil }) else {
            raise(.cannotEditDerivedSelection)
            return
        }
        // One undo step however many layers it reached.
        withCompoundUndo(label: .clearSelection) {
            for target in targets {
                clearSelectionPixels(selection, at: target.shown, inLayer: target.layerIndex)
            }
        }
    }

    /// The settled Clear body. A Cut publishes its prepared clipboard image only after this write
    /// succeeds; a refused linked target or failed raster read leaves the clipboard untouched.
    @discardableResult
    private func clearSelectionPixels(_ selection: Selection, at shown: DisplayedCel,
                                      inLayer layerIndex: Int) -> Bool {
        guard admitSelectionContentWrite(at: shown, inLayer: layerIndex), let canvasSize else { return false }
        let celIndex = shown.index
        let cel = layers[layerIndex].cels[celIndex]
        let isVector = layers[layerIndex].kind == .vector
        if isVector, let vectorCanvas = cel.vector {
            // The loop in the space the ink is stored in — local, normalized, and **pulled back per
            // element**, for the reason `beginVectorLassoMove` gives: on a cel a pose channel is
            // carrying, the loop was drawn around ink that is not where it is stored. §5.26 rules that
            // all three consumers of a selection obey one answer with no exception, so Clear asks in
            // the same space Move does. Empty overrides on an ordinary cel.
            let loops = CanvasManager.lassoLoops(
                of: selection,
                posedBy: Self.poseMaps(vectorCanvas.elements, of: cel, showing: shown.frame,
                                       inheriting: shown.inheritedPose))
            let elementsBefore = vectorCanvas.elements
            // **The rule the artist picked, with no exception** (LASSO_MOVE.md §5.26). Under Cut this
            // is the same call it has always been and cuts at the loop; under Enclosed and Touching
            // `splitForLassoMove` returns the display list verbatim and `insideIDs` is the caught set,
            // so the filter below deletes whole elements and cuts nothing.
            guard let split = vectorCanvas.splitForLassoMove(insideLoops: loops,
                                                             membership: selectionMembership) else {
                // Same exception, same reason as a lift and a recolour: an Enclosed rule that excluded
                // a loop full of ink is the artist's own choice doing it, and a Clear that deletes
                // nothing and says nothing reads as a broken button (§5.24). Bare paper stays silent.
                noteALassoThatCaughtNothing(vector: vectorCanvas, loops: loops)
                return true
            }
            // **Filtered, in the order the split produced.** Both halves of a cut stroke replace their
            // parent *at the parent's index*, outside first, so dropping the inside ids leaves every
            // survivor's z-position exactly where it was. Gathering the survivors by kind, or
            // appending them, would silently restack a canvas that holds fills above *and* below the
            // same stroke — `addFill` appends (LASSO_FILL.md §2a), so such a canvas is ordinary.
            let newElements = split.elements.filter { !split.insideIDs.contains($0.id) }
            // The same seam the presses come through, so the forward edit is bounded too: what
            // leaves is measured, and what arrives under Cut — the outside halves, under fresh ids —
            // is bounded by `strokeInkHint(of:)` with the render's escape check behind it. It also
            // hands the departed footprints to `vacatedInk`, which is what bounds the *undo*'s
            // arrivals; `bumpVersion()` here used to clear them, which is why the undo's rectangle
            // was described below as unmeasurable.
            vectorCanvas.restoreElements(newElements, changedInk: nil)
            registerVectorElementsUndo(vectorCanvas: vectorCanvas, oldElements: elementsBefore,
                                       newElements: newElements,
                                       layerID: layers[layerIndex].id, celID: cel.id, label: .clearSelection,
                                       // Elements leave and, under Cut, their outside halves arrive
                                       // with fresh ids — nothing is rewritten. No rectangle: what
                                       // arrives on the *undo* is what the forward edit above just
                                       // vacated, and the canvas remembers where that was.
                                       swap: .addsAndRemoves(ink: nil))
            // The timeline and layer-panel thumbnails are a third thing, and
            // `registerVectorElementsUndo` refreshes them on the undo and redo sides but **not** on
            // the initial apply, so it is asked for explicitly, as the recolour and
            // `bakePreciseStrokes` both do.
            celContentChangedOutsideStroke(layerID: layers[layerIndex].id, celID: cel.id)
            // Tapped objects are their own selection (`Selection.objects`), and Clear has just
            // deleted them; a loop is a region and outlives what it cleared.
            if !selection.isRegion { self.selection = nil }
        } else {
            guard let base = PixelOps.rasterize(cel: cel, canvasSize: canvasSize) else { return false }
            guard case .success(let source) = PixelOps.clear(base: base,
                path: Self.layerSpacePath(selection.path, shownThrough:
                    inkPose(ofLayerAt: layerIndex, showing: shown.frame, inheriting: shown.inheritedPose)),
                using: cel.raster.residency) else { raise(.drawingSourceUnavailable); return false }
            let raster = preparedRasterTexture(source: source, likeExisting: cel.raster)
            registerUndoableCelChange(layerID: layers[layerIndex].id, celID: cel.id,
                                       oldRaster: cel.raster, oldBaked: cel.bakedImage,
                                       newRaster: raster,
                                       newBaked: nil, label: .clearSelection)
        }
        return true
    }

    // MARK: Colour, Size and Opacity on a selection
    //
    // `recolorSelection()` lived here until TODO (42) and read `brushColor` — the palette's current
    // colour, applied silently — which the owner ruled against. The tool that replaced it is
    // `CanvasManager+SelectionEdit.swift`: a colour picker that opens on the selection's own colour,
    // plus Size and Opacity, each a live drag that holds the caught elements' rewritten list in a
    // window the canvas draws (`CanvasManager+ElementEdit.swift`, TODO (173)) and commits as one write
    // and one undo step. The membership rules,
    // the split under Cut, the §5.24 notice and the per-kind table (an eraser takes no colour, a
    // photograph takes nothing) all moved with it, unchanged.

    /// Why Apply Brush is unavailable, in the artist's terms, or nil when it is. Word for word
    /// `selectionEditUnavailableReason`'s rule with the control's own name in it: both rewrite a stored
    /// field on the elements a loop caught, so both want a vector cel that is not derived, and a
    /// refusal that names the wrong button is a refusal the artist has to translate.
    var applyBrushUnavailableReason: String? {
        editUnavailableReason(vectorOnly: "Apply Brush works on vector layers only.",
                              inBetween: "Apply Brush can't edit an in-between frame.")
    }

    /// **BRUSH.md §2.10's apply-to-existing verb, at selection scope.** Every stroke the loop caught
    /// is re-pointed at the brush now selected, as one undo step.
    ///
    /// > *"A brush edit does not change strokes already drawn, and there is an explicit verb that
    /// > applies it to them."* — §2.10.
    ///
    /// **It is an index write, which is the whole reason the table exists** (§5.4). Re-pointing N
    /// strokes copies N four-byte refs; before the table it would have copied N whole `Brush` values,
    /// 333–386 bytes each on the wire and ~150–160 resident, and the undo step would have carried both
    /// sets. Nothing here touches geometry, so the walk, the dab lattice and §4's randomness are all
    /// untouched: the same dabs land in the same places drawn with a different tip.
    ///
    /// **`size`, `opacity` and `color` are deliberately not touched**, and since TODO (42) each has a
    /// control of its own beside this button. A stored stroke's width is `VectorStroke.size`, not the
    /// brush's, and its colour is its own field — so this changes the tip, hardness, spacing, scatter,
    /// dynamics and blend mode and nothing else, and the Select panel's Colour, Size and Opacity
    /// (`CanvasManager+SelectionEdit.swift`) change those three and nothing else. One field per
    /// control is what lets the artist re-point a line at a new brush without its width jumping to
    /// that brush's, and widen a line without its tip changing.
    ///
    /// **Erasers are re-pointed too**, unlike a recolour's. That arm skips them because recolouring
    /// one changes no pixel and would be an undo step that lies; re-pointing one changes the shape of
    /// the hole it punches, which is a visible edit and the only way an artist can change an eraser
    /// mark's tip at all. LASSO_MOVE.md §5.7's *"an eraser mark is an ordinary element"*.
    ///
    /// Membership is the selection's, with no exception — LASSO_MOVE.md §5.26. This is a fourth
    /// consumer of the same rule, reading it through the same two doors `beginSelectionEdit` does.
    func applyBrushToSelection() {
        let requested = selection
        // `commitAllInteractiveState`, not `beginCanvasEdit`: a selection outlives a Move lift, and a
        // float still up would bake its own strokes over the top carrying the brush this is replacing.
        guard commitAllInteractiveState() else { return }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        guard let selection = requested else { return }
        // Every vector cel the selection acts on — with "All Layers" on, every taken layer's (TODO (15)),
        // one undo step for the lot — through the same resolution Colour, Size and Opacity use.
        let targets = selectionEditTargets(actedOnBy: selection, in: walk)
        let catches = resolveSelectionCatches(selection, on: targets)

        // Interned once rather than per stroke: `BrushPool.intern` is a lock and a hash, and every
        // stroke here is being pointed at the same brush.
        let ref = BrushPool.intern(toolProfiles.brush.preset)
        var rewrites: [(found: SelectionCatch, elements: [VectorElement])] = []
        for found in catches {
            var newElements = found.working
            var changed = 0
            for (index, element) in found.working.enumerated() {
                guard case .stroke(var stroke) = element,
                      found.caught.contains(stroke.id), stroke.brushRef != ref else { continue }
                stroke.brushRef = ref
                newElements[index] = .stroke(stroke)
                changed += 1
            }
            if changed > 0 { rewrites.append((found, newElements)) }
        }
        // A loop that caught only fills, text and photos, or only strokes already drawn with this
        // brush, costs no undo press for an edit the artist cannot see — and under Cut it throws the
        // split away with it, because nothing has been assigned to the canvas yet.
        guard !rewrites.isEmpty else { return }

        // One seam for the edit and both its presses, told the ids — `ElementSwap.rewritesInPlace`
        // carries the argument. A re-pointed brush changes what the stroke paints, so the new half of each
        // rewritten stroke's rectangle is `strokeInkHint(of:)` at the *new* brush's reach rather
        // than the old measurement, and the render's escape check stands behind it.
        withCompoundUndo(label: .applyBrushToSelection) {
            for (found, newElements) in rewrites {
                found.vector.restoreElements(newElements, changedInk: nil, rewriting: found.caught)
                registerVectorElementsUndo(vectorCanvas: found.vector, oldElements: found.elementsBefore,
                                           newElements: found.vector.elements,
                                           layerID: found.layerID, celID: found.celID,
                                           label: .applyBrushToSelection,
                                           // `stroke.brushRef = ref` under the stroke's own id — these
                                           // are the ids.
                                           swap: .rewritesInPlace(found.caught))
                celContentChangedOutsideStroke(layerID: found.layerID, celID: found.celID)
            }
        }
    }

    // `clipPath(_:excluding:)` lived here until 2026-08-28 and is deliberately **gone** rather than
    // left for a future caller. It concatenated two paths and leaned on even-odd at render time to
    // make the overlap read as a hole, which LASSO_MOVE.md §1 already ruled *"is not a boolean …
    // do not extend it"*: the shape it returned depended on every downstream reader remembering to
    // pass `.evenOdd`, it could not answer whether the result was empty, and its doc comment claimed
    // a nil return the code did not have. Its last caller was `clearSelectionPixels`, and the trick
    // was **wrong there** as well as inelegant — with no bounds test, a fill nowhere near the loop
    // was rewritten to `fill ∪ exclusion`, so under even-odd the cleared region came out painted in
    // that distant fill's colour. `testClearOverBlankPaperDoesNotPaintTheFillsColourIntoTheLoop`
    // pins it. `CGPath.subtracting(_:using:)` answers all three, and is what the split now uses.

    // MARK: Undo-integrated mutation helpers

    /// Applies a cel's raster/bakedImage change and registers it as one step on the global
    /// `history`, so the existing Undo/Redo buttons cover it too. Every call site must state
    /// `oldBaked`/`newBaked` explicitly (rather than defaulting to "leave untouched") since silently
    /// leaving a stale baked tier in place is exactly the double-composite bug this parameter exists
    /// to prevent — see the callers' comments.
    ///
    /// `oldRaster`/`newRaster` are `RasterLayerTexture` instances captured by reference, not
    /// copied: once a cel's `raster` field is reassigned away from `oldRaster` here, nothing keeps
    /// drawing into that instance, so it's safe for undo/redo to swap it back in later without a
    /// snapshot. `layerID`/`celID` (rather than indices) are what the undo/redo closures resolve
    /// against — other edits may shift array positions between now and whenever undo/redo fires.
    ///
    /// A raster-layer cel must hold its *at-rest* content in exactly one tier: `raster`.
    /// `bakedImage` exists only as transient scratch space while a shape is still adjustable — every
    /// commit path (Move, Duplicate, Fill, Clear) must pass its flattened result as `newRaster` (via
    /// `preparedRasterTexture`) and `nil` for `newBaked`. Landing a commit in `bakedImage` instead is
    /// the "ghost layer" bug: the eraser only ever stamps `Cel.raster`, so content left in
    /// `bakedImage` becomes permanently uneraseable, and any code that reasons about "the raster
    /// tier" (Move's lift, undo snapshots) silently disagrees with what's on screen.
    struct CelVectorChange {
        let canvas: VectorCanvas
        /// What the change did to the display list, not the lists either side of it (TODO 16).
        let delta: VectorElementsDelta
        let rewriting: Set<UUID>

        init(canvas: VectorCanvas, before: [VectorElement], after: [VectorElement], rewriting: Set<UUID>) {
            self.canvas = canvas
            delta = VectorElementsDelta(from: before, to: after)
            self.rewriting = rewriting
        }
    }
    func registerUndoableCelChange(layerID: UUID, celID: UUID,
                                    oldRaster: RasterLayerTexture, oldBaked: RasterSource?,
                                    newRaster: RasterLayerTexture, newBaked: RasterSource?,
                                    vector: CelVectorChange? = nil,
                                    label: HistoryActionLabel,
                                    beside: ((_ undoing: Bool) -> Void)? = nil) {
        applyCelChange(layerID: layerID, celID: celID, raster: newRaster, baked: newBaked,
                       vector: vector.map { ($0.canvas, $0.delta, .redo, $0.rewriting) })
        let beforeSources = RasterUndoCost.sources(rasters: [oldRaster], baked: [oldBaked],
                                                   elements: vector.map { [$0.delta.removed] } ?? [])
        let afterSources = RasterUndoCost.sources(rasters: [newRaster], baked: [newBaked],
                                                  elements: vector.map { [$0.delta.inserted] } ?? [])
        let kept = RasterUndoCost.kept(from: beforeSources, to: afterSources)
        let cost = vector.map { VectorUndoCost.bytes(of: [$0.delta]) } ?? 0
        // Whole-cel undo can target an evicted version. Prepare both tiers before history moves,
        // then retain their provider images through the immediate metadata/geometry installation.
        // [] is a prepared blank; nil is an unavailable version and must never reach apply.
        var preparedPictures: [UIImage]?
        let prepare: (RasterLayerTexture, RasterSource?) -> Bool = { [weak self] raster, baked in
            preparedPictures = nil
            guard let self else { return false }
            do {
                let rasterImage = try raster.renderIfNonEmpty().get()
                let bakedImage = try baked?.resolveImage().get()
                preparedPictures = [rasterImage, bakedImage].compactMap { $0 }
                return true
            } catch {
                self.raise(.drawingSourceUnavailable)
                return false
            }
        }
        recordUndo(label: label, cost: cost, spillables: kept,
            prepareUndo: { prepare(oldRaster, oldBaked) }, prepareRedo: { prepare(newRaster, newBaked) },
            undo: { [weak self] in
            guard let pictures = preparedPictures else { preconditionFailure("Cel undo requires successful source admission") }
            defer { preparedPictures = nil; withExtendedLifetime(pictures) {} }
            beside?(true)
            self?.applyCelChange(layerID: layerID, celID: celID, raster: oldRaster, baked: oldBaked,
                                 vector: vector.map { ($0.canvas, $0.delta, .undo, $0.rewriting) })
        }, redo: { [weak self] in
            guard let pictures = preparedPictures else { preconditionFailure("Cel redo requires successful source admission") }
            defer { preparedPictures = nil; withExtendedLifetime(pictures) {} }
            beside?(false)
            self?.applyCelChange(layerID: layerID, celID: celID, raster: newRaster, baked: newBaked,
                                 vector: vector.map { ($0.canvas, $0.delta, .redo, $0.rewriting) })
        })
    }

    /// A fallible commit prepares its replacement before releasing the held picture or saved tiers.
    /// An allocated transparent context is valid; a missing allocation must never become empty paint.
    func preparedRasterTexture(image: UIImage, likeExisting existing: RasterLayerTexture) -> RasterLayerTexture? {
        switch RasterSource.capture(image, using: existing.residency) {
        case .success(let source): return preparedRasterTexture(source: source, likeExisting: existing)
        case .failure: raise(.drawingSourceUnavailable); return nil
        }
    }

    /// The cel `existing` replaced by a whole new picture — which keeps `existing`'s tiles wherever the picture is
    /// the same (`RasterSource.sharingCells`), so the step that records the change keeps only the cells it changed.
    func preparedRasterTexture(source: RasterSource, likeExisting existing: RasterLayerTexture) -> RasterLayerTexture {
        if let base = existing.versionWithTiles() { source.sharingCells(with: base) }
        return RasterLayerTexture(size: existing.size, source: source, strokeCount: max(existing.strokeCount, 1),
                                  residency: existing.residency)
    }

    private func applyCelChange(layerID: UUID, celID: UUID, raster: RasterLayerTexture, baked: RasterSource?,
                                vector: (VectorCanvas, VectorElementsDelta, VectorElementsDelta.Direction, Set<UUID>)? = nil) {
        guard let layerIndex = layers.firstIndex(where: { $0.id == layerID }),
              let celIndex = layers[layerIndex].cels.firstIndex(where: { $0.id == celID }) else { return }
        if let vector { vector.0.restoreElements(vector.2, of: vector.1, changedInk: nil, rewriting: vector.3) }
        layers[layerIndex].cels[celIndex].raster = raster
        layers[layerIndex].cels[celIndex].bakedImage = baked
        celContentChangedOutsideStroke(layerID: layerID, celID: celID)
    }

    /// Same idea as `registerUndoableCelChange`, but for Duplicate: the undoable unit is the whole
    /// new layer's existence, not just one cel's content. The undo side removes it by ID (safe even
    /// if other layers have since shifted its index); the redo side re-inserts at the position it
    /// was originally created at, which is safe because `history`'s redo stack only ever holds this
    /// action while nothing else has been recorded in between (any new edit clears it).
    private func registerUndoableLayerInsertion(layerIndex: Int, finalRaster: RasterLayerTexture, label: HistoryActionLabel) {
        guard layers.indices.contains(layerIndex) else { return }
        // Same "raster tier only" rule as `registerUndoableCelChange` — the freshly-inserted cel
        // starts with an empty `raster` (see `beginDuplicate`), so without this the duplicated
        // content would land solely in `bakedImage` and never be eraseable on the new layer either.
        layers[layerIndex].cels[0].raster = finalRaster
        scheduleThumbnailRegen(layerIndex: layerIndex, celIndex: 0)
        let insertedLayer = layers[layerIndex]
        let insertedLayerID = insertedLayer.id

        recordUndo(label: label, cost: finalRaster.approximateCost, undo: { [weak self] in
            guard let self, let idx = self.layers.firstIndex(where: { $0.id == insertedLayerID }) else { return }
            self.layers.remove(at: idx)
            if self.currentLayerIndex >= self.layers.count {
                self.currentLayerIndex = max(0, self.layers.count - 1)
            }
        }, redo: { [weak self] in
            guard let self else { return }
            let insertAt = min(layerIndex, self.layers.count)
            self.layers.insert(insertedLayer, at: insertAt)
            self.currentLayerIndex = insertAt
        })
    }
}
