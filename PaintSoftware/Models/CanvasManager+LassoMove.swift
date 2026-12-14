import SwiftUI
import UIKit

// MARK: - The lasso move
//
// [LASSO_MOVE.md](LASSO_MOVE.md). Lasso a region on a vector layer, tap Move, and **only what is
// inside the loop travels** — strokes are cut at the loop, fills lose the chunk that is inside, and
// text and placed images go whole if their centre is in.
//
// The shape of it, and why it is this shape rather than a preview:
//
//   * **The display list is split once, at lift.** From that moment the piece that moved is real
//     geometry sitting in the cel, so the timeline thumbnail, the onion skin on the neighbouring
//     frames and any in-between derived from this cel all show the move. A design that kept the
//     pieces in a side buffer and painted a preview would freeze all three, and on an animation app
//     that is the first thing reported.
//   * **A drag writes nothing.** What the artist slides is `renderIsolated`'s bitmap under a Core
//     Animation transform, with the moved ids suppressed out of the layer's own render for the
//     float's life. Three canvas renders for the whole move — the hole, the float, the bake —
//     however many times they nudge it.
//   * **Each gesture end is one undo step**, and the first one carries the split. Undo four times
//     after four drags and the piece walks back one drag at a time; press it once more and the
//     stroke you cut is one stroke again, because the cut was something the move did to make itself
//     possible and not an edit anybody asked for (owner, 2026-08-22).

/// **The lifted ink reduced to the points a handle box has to enclose** — measured once at the lift,
/// and re-measured *through a matrix* on every frame of a knob drag.
///
/// **Why the reduction exists at all.** The box's size stopped being a constant at stage 3b phase 3:
/// the owner's ask of 2026-08-28 is that turning the yellow knob re-fits the box to the drawing
/// inside it, *"bigger and then smaller on 45 degree angle increments of a square … and constant for
/// a circle"* (LASSO_MOVE.md §5.22). That makes the measurement a per-touch-move cost rather than a
/// per-lift one, and it makes the *definition* of the measurement something two call sites share
/// instead of one owning it. Both were reasons to name the thing being measured.
///
/// **One definition, used twice.** `CanvasManager.localBounds(of:)` is `bounds()` with no matrix, and
/// the re-fit is `bounds(through:padScale:)` with the box's own frame. Nothing reads the *previous*
/// box to compute the next one, which is the one implementation mistake this feature has that a
/// screenshot would not catch: a box measured from the corners of the box before it grows by √2 on
/// every eighth-turn and never comes back, and the circle case in
/// `LassoMoveLogicTests.testTheFittedBoxIsConstantAtEveryAngleAroundADiscAndARing` is the cheap
/// tripwire for exactly that.
///
/// **Padding is per element and is applied after the map, which is the whole of §5.19's arithmetic.**
/// A stroke's footprint is a disc of `stampRadius` about each sample; rotating an already-padded
/// axis-aligned box re-pads it diagonally, which is why a 100 × 20 bar re-lifted at 45° measures
/// 76.57 × 76.57 rather than the 84.85 a rotated box would give. Keeping the points and the reach
/// apart until the last moment is what lets the fit pad in the frame it is measuring in.
struct MoveBoxInk {

    /// One element's contribution: its **convex hull**, and the **isotropic** reach that pads it.
    ///
    /// Isotropic because that is what the ink is — a stroke stamps round dabs, and a Freeform stretch
    /// scales the stamp by `sqrt(|det|)` (LASSO_MOVE.md §5, and
    /// `VectorCanvas.mapping(_:throughStretch:)`) precisely so it stays round. That one reach per
    /// element is also *why* the hull is taken per element rather than over the whole piece: a hull
    /// is only a valid stand-in for a point set when every point in it is padded by the same amount.
    ///
    /// **The hull loses nothing**, and that is arithmetic rather than an approximation: the extreme
    /// point in any direction is a hull vertex, and a linear map takes the hull of a set to the hull
    /// of its image, so the axis-aligned box of the mapped hull *is* the axis-aligned box of the
    /// mapped set — to the bit, since the minimum over a subset containing the minimum is the same
    /// `Double`.
    struct Cluster {
        let hull: [CGPoint]
        let reach: CGFloat
    }

    let clusters: [Cluster]

    init(of elements: [VectorElement]) {
        clusters = elements.compactMap(Self.cluster(of:))
    }

    /// Vector ink plus raster pieces: each piece's canvas rect is a cluster of its four corners with
    /// no reach, so one box measures a spanning Move (TODO 15).
    init(of elements: [VectorElement], rects: [CGRect]) {
        clusters = elements.compactMap(Self.cluster(of:)) + rects.map { rect in
            Cluster(hull: [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                           CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)],
                    reach: 0)
        }
    }

    /// **Ink, and the half-width that wraps it** — the four kinds, each reduced to whichever of the
    /// two it actually has.
    ///
    ///  * A **stroke** is its samples plus half its own width, so the box wraps what the artist can
    ///    see rather than the centre line they cannot.
    ///  * A **fill** is a `CGPath` and needs no padding; its points — on-curve and control alike —
    ///    are what `boundingBoxOfPath` measures, so an unmapped measurement is the same rectangle
    ///    that function returns and a mapped one is tight instead of a mapped rectangle's corners.
    ///  * A **placed image, video or stream** is its four corners — `PlacedRectangle.corners`, the
    ///    rectangle the artist can see, so the box at rest *is* the picture's own outline and a turned
    ///    box hugs it exactly as it hugs a text box (LASSO_MOVE.md §5.22). Reach is zero, so there is
    ///    no padding to approximate and nothing for a stretched box's `padScale` to get wrong.
    ///    **A circumscribed disc would not do, and not for want of trying it**: its box is a *square*
    ///    of side `hypot(w, h)` whatever the picture's shape — 1.41× too big on each side of a square
    ///    photo and 2× too tall on a 16:9 one — which is the only thing its angle-invariance buys.
    ///  * A **text box** is its four corners, which under a turned box is *tighter* than the
    ///    `boundingBox` the lift used to take of them and identical to it at rest, since that
    ///    property is their axis-aligned hull.
    ///
    /// A lone `.erase` stroke contributes its footprint like any other: it draws nothing on its own,
    /// but it is part of the piece being moved and a box that excluded it would have nothing to grab.
    private static func cluster(of element: VectorElement) -> Cluster? {
        switch element {
        case .stroke(let stroke):
            guard !stroke.samples.isEmpty else { return nil }
            return Cluster(hull: StrokeGeometry.hull(of: stroke.samples.map { CGPoint(x: $0.x, y: $0.y) }),
                           reach: StrokeGeometry.stampRadius(forPressure: 1, brush: stroke.brush,
                                                             size: stroke.size))
        case .fill(let fill):
            guard let path = fill.cgPath else { return nil }
            var points: [CGPoint] = []
            path.applyWithBlock { pointer in
                let element = pointer.pointee
                switch element.type {
                case .moveToPoint, .addLineToPoint:
                    points.append(element.points[0])
                case .addQuadCurveToPoint:
                    points.append(element.points[0]); points.append(element.points[1])
                case .addCurveToPoint:
                    points.append(element.points[0]); points.append(element.points[1])
                    points.append(element.points[2])
                case .closeSubpath:
                    break
                @unknown default:
                    break
                }
            }
            guard !points.isEmpty else { return nil }
            return Cluster(hull: StrokeGeometry.hull(of: points), reach: 0)
        case .image(let image):
            return Cluster(hull: image.corners, reach: 0)
        case .video(let video):
            return Cluster(hull: video.corners, reach: 0)
        case .stream(let stream):
            return Cluster(hull: stream.corners, reach: 0)
        case .text(let text):
            guard !text.frame.corners.isEmpty else { return nil }
            return Cluster(hull: text.frame.corners, reach: 0)
        }
    }

    /// The ink's bounding box **in the frame `through` maps into**, with each element's reach applied
    /// there rather than before.
    ///
    /// `through` is a *linear* map and carries no translation on purpose: the box's **size** does not
    /// depend on where the frame's origin is, so leaving the origin out means the caller can subtract
    /// its own anchor from the answer's centre and get an exact zero back when the map is the
    /// identity. Composing the translation in instead would make an un-turned box's size
    /// `(a − p) − (b − p)` where the lift computed `a − b`, and those are not the same `Double`.
    ///
    /// `padScale` is how much of the reach lands on each of the frame's two axes. It is `(1, 1)` for
    /// every measurement of unstretched ink; a stretched box's local units are not square, so the
    /// disc the ink actually stamps pulls back to an ellipse — see
    /// `CanvasManager.fittedFrame(of:at:)`, which is the only caller that passes anything else.
    ///
    /// Nil for ink with no extent at all, which is the state the overlay hides itself in.
    func bounds(through map: CGAffineTransform = .identity,
                padScale: CGPoint = CGPoint(x: 1, y: 1)) -> CGRect? {
        var minX = CGFloat.infinity, minY = CGFloat.infinity
        var maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        // Written out rather than `point.applying(map)` because this is a per-touch-move loop, and
        // exact at the identity either way: `x·1 + y·0 + 0` is `x`.
        let a = map.a, b = map.b, c = map.c, d = map.d, tx = map.tx, ty = map.ty
        for cluster in clusters {
            let px = cluster.reach * padScale.x, py = cluster.reach * padScale.y
            for point in cluster.hull {
                let x = point.x * a + point.y * c + tx
                let y = point.x * b + point.y * d + ty
                minX = min(minX, x - px); maxX = max(maxX, x + px)
                minY = min(minY, y - py); maxY = max(maxY, y + py)
            }
        }
        guard minX < maxX, minY < maxY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// **One layer's share of a float** — the ink that travels from one cel, and what that cel looked
/// like before it did.
///
/// A float carried exactly one of these until TODO (71), and every lift but a folder's still does:
/// the fields here are the ones that are *about a cel* — which elements left it, the pose each is
/// shown through, the list to put back — and `VectorFloat` keeps the ones that are about the *box*,
/// which is shared however many layers ride under it. A folder Move carries one part per vector
/// layer in the folder and drags them as one piece; nothing about the box, the bar, the nudge or the
/// undo step knows how many there are except by walking `parts`.
struct VectorFloatPart {
    let layerID: UUID
    let celID: UUID

    /// The elements that travel. Suppressed from the layer's own render while latched, and the ids
    /// the float's bitmap is drawn from.
    let insideIDs: Set<UUID>

    /// Those same elements exactly as the split produced them, before any nudge moved them.
    ///
    /// **Every nudge maps these, not the elements currently in the list.** An absolute map from the
    /// lift cannot accumulate rounding across a hundred small drags, and it makes the nudge
    /// idempotent: driving it twice with the same transform is the same document both times, which
    /// is what lets the undo step be a plain whole-array swap.
    ///
    /// **A Puppet bend rebases them** (`VectorFloat.Lift`): a bend is no map of the box, so the step
    /// that writes it re-expresses the bent piece here, in the lift's own space, and the nudges after it
    /// carry the bend; its undo gives the old lift back.
    var liftedInside: [UUID: VectorElement]

    /// **The pose each lifted element is *displayed* through at the frame it was lifted on** —
    /// KEYFRAMES.md stage 5's transform channels resolved at the accepted source frame, keyed by the ids the
    /// split produced. Empty for every cel that shows its drawing where it stores it, which is every
    /// frame of a document nobody has keyframed and every frame at or after a key holding the rest
    /// pose.
    ///
    /// **It is what makes a Move at an in-between mean anything at all.** Stored geometry is at rest
    /// and the artist is looking at `CanvasManager.posed(_:through:)`'s derived list, so all three of
    /// the float's spaces have to be told apart: the box is measured on ink mapped by this
    /// (`MoveBoxInk`, so the handles are around the drawing they can see), every nudge is conjugated
    /// by it (`CanvasManager.restDelta`, so a screen delta lands as a screen delta), and the latched
    /// bitmap is rendered through it (`VectorCanvas.renderIsolated(ids:posedBy:)`, so the piece is
    /// drawn where the hole it came out of is). Until 2026-09-03 there was no such field and Move
    /// simply refused a posed frame, in silence — the owner's *"try to select it in an inbetween, it
    /// does not let you"*.
    ///
    /// **Frozen for this accepted context, like `liftedInside`.** A same-cel
    /// scrub lands authored movement and prepares these same IDs at the incoming shown time, keeping
    /// the box up. A nudge never re-reads time or re-interprets an earlier gesture.
    let poses: [UUID: PoseMap]

    /// The whole display list before the split — what a cancel or an undo past the first nudge puts
    /// back, verbatim. A Duplicate's stamp joins it (`stampVectorFloat`), so a cancel keeps the stamp.
    var elementsBeforeLift: [VectorElement]

    /// `vector.contentVersion` as this float last left it. Anything else means the document moved
    /// under the float — an undo of something else, a layer edit — and the float abandons rather than
    /// splicing against a list it no longer describes.
    var sourceVersion: Int

    /// Whether this part's latched bitmap can differ from a render of its whole list — see
    /// `VectorCanvas.mayDiverge`. False for ordinary artwork.
    let mayDiverge: Bool

    /// The accepted shown source frame and already-resolved document-time parent. Nil only for a
    /// folder's nonshown All Frames cels: those take the nearest-frame nudge map but are not measured,
    /// suppressed or drawn in the preview. Stable layer/cel IDs, never this value's index, identify
    /// a part when it later lands. Presence is the sole meaning of isShown.
    let displayed: CanvasManager.DisplayedCel?
    var isShown: Bool { displayed != nil }
}

/// **A folder's Move, as the float remembers it** — which folder was lifted, and under which scope.
/// The scope lives on the float and not only on `CanvasManager.folderMoveScope` so that the bake is
/// read against what was *lifted* (`commitPoseFromFloat`), whatever the picker says by then, and so
/// the Move bar knows the float it sits under is a folder's at all.
/// **A raster layer's share of a spanning Move** (TODO 15) — the bitmap counterpart of
/// `VectorFloatPart`. Cut once at the lift, off main (`beginSpanningMove`); the box's map since the
/// lift places `piece` over `remainder`, and every nudge's picture of the cel is that composite
/// (`requestRasterMoveLanding`), so the cel is a function of the box: Undo restores the box and asks
/// for the picture at the place it restored.
struct RasterFloatPart {
    let layerID: UUID
    let celID: UUID
    /// What the loop cut, cropped to its opaque pixels, in canvas points at `pieceRect`.
    let piece: UIImage
    let pieceRect: CGRect
    /// The cel's own picture with the piece cut out — what the layer shows while the piece floats.
    let remainder: RasterSource
    /// The cel as it was before the lift: undoing the first nudge puts it back exactly.
    let rasterBeforeLift: RasterLayerTexture
    let bakedBeforeLift: RasterSource?
    /// The pose the layer is shown through (a transformation layer above it), nil when none.
    let landingPose: PoseMap?
}

struct FolderLift: Equatable {
    let folderID: UUID
    let scope: FolderMoveScope
}

/// A lassoed region lifted out for interactive moving, not yet baked.
///
/// Transient — never persisted, never carried by `makeCopy()`. Keyed by stable UUIDs rather than
/// array indices for `Selection`'s reason: indices shift whenever `layers` is mutated.
struct VectorFloat {
    /// **The layers this float carries, one for every lift but a folder's** — TODO (71) — **and under
    /// a folder's All Frames Move the cels on other frames as well** (TODO (135)), each a part with
    /// `isShown` false. The parts on the glass come first, so `parts[0]` is always one. Never empty.
    /// `parts[0]` identifies the shown cel. `handleActiveContextChanged` uses its stable IDs for the
    /// terminal target guard for an ordinary Move and prepares those IDs when its shown time changes.
    /// A folder owns its FolderLift ID/scope and prepares the incoming drawings on a frame step.
    var parts: [VectorFloatPart]

    /// The centre of the lifted content's local bounding box — the fixed point the box's transform is
    /// expressed about. `contentSize` is that box's size. The convention `updateTransformOverlay`
    /// already feeds the overlay for a whole-layer transform.
    ///
    /// **`pivot` is the geometry's anchor and it never moves** — a `let`, written at the lift, read by
    /// every `VectorCanvas.affine(from:aspect:stretchAxis:pivot:)` a nudge builds. Since phase 3 the
    /// *drawn* box's centre does move, as the fit re-hugs turned ink; that offset lands in
    /// `ObjectTransformFrame.contentOffset` and nowhere near this (LASSO_MOVE.md §5.22).
    let pivot: CGPoint
    /// The box the lift measured. **Still the box at rest**, and still the only `contentSize` the
    /// *model* ever holds — the re-fit is a return value from `CanvasManager.fittedFrame(of:at:)`
    /// and is never written back here, which is what keeps
    /// `LassoMoveLogicTests.testTheBoxDoesNotInflateWithinOneLift` meaningful after phase 3.
    let contentSize: CGSize

    /// The lifted ink reduced to points and reaches, once, so that re-fitting the box to a turned
    /// frame costs one pass over an array instead of a walk of the display list. See `MoveBoxInk`.
    ///
    /// **Measured from `liftedInside` rather than from the elements currently in the cel**, and the
    /// difference is not bookkeeping. The two describe the same ink — every nudge maps `liftedInside`
    /// through an absolute map from the lift, so the elements in the list *are* these points mapped —
    /// but only this one is right *during* a drag, where the model still holds the previous nudge's
    /// geometry and what the artist is looking at is a latched bitmap under the live pose. The box
    /// has to fit what they see, so it is measured from the lift and mapped by the pose, exactly as
    /// the geometry is. Re-measured with `liftedInside` when a Puppet bend rebases the lift.
    var ink: MoveBoxInk

    /// Where the Move box places the lifted geometry now.
    var frame: ObjectTransformFrame

    /// `frame.transform` exactly as the lift produced it — where **Reset** puts the piece back to,
    /// and the angle `FixedAngleRotation` measures its grid from.
    ///
    /// Held exactly as lifted so Reset and fixed-angle steps share the same anchor.
    let liftFrameTransform: LayerTransform

    /// What **Mirror** has done to the piece, in the layer's own local space, about `pivot`. Identity
    /// until the artist presses one of the two mirror buttons; a reflection, or a half-turn once both
    /// have been pressed.
    ///
    /// **A reflection is the one thing `LayerTransform` cannot hold** — it is position, *one* scale
    /// and one rotation, with no flip and no signed axis — so Mirror cannot be expressed by moving the
    /// box the way Rotate and Reset are. It lives here instead, and rides along as the first factor of
    /// every nudge's map, which is what keeps it absolute-from-the-lift like everything else: the
    /// nudge maps `liftedInside`, so a mirror folded into that map survives a hundred subsequent drags
    /// without being re-applied or accumulated.
    ///
    /// `mapping(_:throughSimilarity:)` accepts the product (a reflection has equal axis norms and
    /// perpendicular axes, so the shape assert holds and `hypot(t.a, t.b)` is still the true scale),
    /// and it is exact for the two element kinds a drawing produces, and for text — whose corners
    /// reverse their winding under it, which is what a mirror *is*. **A placed image was the one kind
    /// it could not carry until stage 3c**; it now stores a `mirrored` bit of its own, and the
    /// `.image` arm peels the sign out of the composed pose rather than reading it as an angle.
    var mirror: CGAffineTransform = .identity

    /// **What Distort has done to the piece** — four corners in the box's own local space, together
    /// with the box they are measured against (`BoxDistort`). Nil until the artist pulls a corner.
    ///
    /// **The fifth thing the box cannot hold, and the first that needs more than a scalar.** `aspect`,
    /// `boxAngle` and `stretchAxis` complete the box's *affine* — two translations, two angles and two
    /// scales is exactly six — and `mirror` is the sign it has no room for. Four corners moving
    /// independently is a homography, eight degrees of freedom, so this one really does need a quad.
    ///
    /// **It rides between the mirror and the box's affine in every nudge's map**, which is what keeps
    /// it absolute-from-the-lift like everything else here: a nudge maps `liftedInside`, so a distort
    /// folded into that map survives a hundred subsequent drags without being re-applied or
    /// accumulated, and a later Move, turn, scale or Freeform composes over it rather than discarding
    /// it.
    ///
    /// **Mirror flips the content inside the frame and leaves the frame alone**, which falls out of
    /// that ordering rather than being a rule bolted on: the reflection is applied first, in the rest
    /// frame, and the residue then warps whatever arrives. So the box the artist keystoned stays
    /// keystoned and the drawing in it turns over — which is also the only reading under which the
    /// drawn corners and the baked ink cannot disagree, since nothing re-labels the quad.
    var distort: BoxDistort? = nil

    /// Whether a Puppet bend rebased the lift (`lift(bentBy:now:)`): the lifted ink is then the bent drawing,
    /// which a keyed commit keeps at rest in place of `elementsBeforeLift` (`commitPoseFromFloat`). Swapped
    /// with the lift by the bend's Undo and Redo.
    var liftIsBent = false

    /// The selection before the lift — what a cancel or an undo past the first nudge puts back,
    /// verbatim, beside each part's own `elementsBeforeLift`.
    let selectionBeforeLift: Selection?

    /// Which folder this float is a Move of, and under which scope — nil for every other lift.
    let folder: FolderLift?

    /// Whether any part's latched bitmap can differ from a render of its whole list — see
    /// `VectorCanvas.mayDiverge`. False for ordinary artwork, and then the latch stands for the
    /// float's whole life. **Only the parts on the glass are asked**: a part on another frame is never
    /// latched, so what its bitmap could differ from is not a question about it.
    var mayDiverge: Bool { parts.contains { $0.isShown && $0.mayDiverge } }

    /// Whether `layerID` is one of the layers this float carries, and — when `celID` is named — that
    /// the part from it is from that cel. The structural edits that are about to replace or destroy a
    /// canvas ask this before they do (`commitVectorFloatIfLifted`).
    func carries(layerID: UUID, celID: UUID? = nil) -> Bool {
        parts.contains { $0.layerID == layerID && (celID == nil || $0.celID == celID) }
    }

    /// The part carrying `elementID` from `layerID`, if it is travelling on the glass — what a stream
    /// frame asks to know whether it is presented over the layer's own host or inside the float, and
    /// as what. A part on another frame is not on the glass, and a duplicated cel carries the same ids.
    func part(carrying elementID: UUID, onLayer layerID: UUID) -> VectorFloatPart? {
        parts.first { $0.isShown && $0.layerID == layerID && $0.insideIDs.contains(elementID) }
    }

    /// Whether the layer should currently be showing the float through Core Animation. False between
    /// gestures on a `mayDiverge` float, where the layer is re-rendered whole instead so that what
    /// the artist is looking at while they are not touching it is the truth.
    var wantsLatch: Bool

    /// The box transform the currently latched bitmap was rendered at. The lift's, normally; a
    /// re-armed latch on a `mayDiverge` float renders the piece where it now is, and says so here.
    var latchedFrameTransform: LayerTransform

    /// `frame.aspect` the latched bitmap was rendered at — the other half of `latchedFrameTransform`,
    /// and needed for the same reason: the Core Animation transform the piece is shown under is
    /// `base⁻¹ · placement`, so if the base does not carry the stretch the bitmap already has baked
    /// into it, the piece is shown stretched **twice**.
    var latchedAspect: CGFloat

    /// `frame.stretchAxis` the latched bitmap was rendered at — the third part of the same value, and
    /// needed whenever `latchedAspect` is: the two together are the stretch the bitmap already
    /// carries, and a base that named only one of them would show the piece at the right proportions
    /// along the wrong axis.
    var latchedStretchAxis: CGFloat

    /// `distort` the latched bitmap was rendered with — needed whenever `latchedAspect` is, and for
    /// the same reason: the bitmap already carries whatever keystone the geometry had when it was
    /// rendered, so the live preview has to measure its delta from that and not from an unwarped one.
    /// A distort drag always re-latches first (`applyToVectorFloat` drops the latch when the quad
    /// changes), so at the start of every one of them this equals `distort`.
    var latchedDistort: BoxDistort? = nil

    /// Gesture ends so far. Zero means the split happened and nothing else did, which is the one
    /// state an undo has to *un-happen* rather than step back from.
    var nudges: Int = 0

    /// The raster layers a spanning Move carries (TODO 15) — empty for every other float.
    var rasterParts: [RasterFloatPart] = []

    /// Made by `beginSpanningMove` ("All Layers" on): the float belongs to no one layer.
    var spansLayers = false

    /// The layers a spanning float was limited to — a spanning Duplicate lifts only its new copies,
    /// never the originals under them. Nil: every layer the selection takes.
    var onlyLayerIDs: Set<UUID>?

    /// Where a raster piece is shown for a box at `transform`: the canvas map since the lift, the
    /// same one `applyToVectorFloat` writes vector geometry through (mirror, then placement, then
    /// any keystone). Identity at the lift.
    static func rasterPieceMap(of float: VectorFloat, transform: LayerTransform, aspect: CGFloat,
                               stretchAxis: CGFloat, distort: BoxDistort?,
                               mirror: CGAffineTransform) -> Homography {
        let placement = VectorCanvas.affine(from: transform, aspect: aspect,
                                            stretchAxis: stretchAxis, pivot: float.pivot)
        return CanvasManager.distortMap(distort, transform: transform, aspect: aspect,
                                        stretchAxis: stretchAxis, placement: placement, mirror: mirror)
            ?? Homography(mirror.concatenating(placement))
    }
}

extension CanvasManager {

    // MARK: Lifting

    /// Splits the active vector cel along the current selection and lifts the inside into a float.
    /// Returns whether anything was lifted.
    ///
    /// **An empty lasso does nothing at all** — owner, 2026-08-22. It does *not* fall back to moving
    /// the whole cel: drawing a loop expresses an intent about a region, and dragging the artist's
    /// entire drawing instead is the destructive surprise. The loop stays on screen to be redrawn.
    /// Move with no selection still moves the whole cel, which is a different gesture and unchanged.
    ///
    /// **The selection is not cleared here.** It clears at bake (§5.6), the opposite of raster
    /// `beginMove`'s lift-time clear — which since 2026-08-22 is also the raster tool's behaviour, so
    /// the two feel the same on the same gesture.
    ///
    /// **`selectionMembership` chooses which of the three rules decides what travels** (TODO items
    /// (20) and (23)). Read here rather than passed in, because every door into a lift — the toolbar,
    /// and the picker's own re-lift — has to use the same one, and a parameter would let one of them
    /// forget. It is the *selection's* rule since item (23), so `recolorSelection` reads the same
    /// property and the two tools cannot answer "what did the loop catch" differently.
    @discardableResult
    func beginVectorLassoMove() -> Bool {
        guard commitAllInteractiveState() else { return false }
        guard let selection, let target = activeVectorMoveTarget(),
              let at = celIndices(forCel: target.celID, inLayer: target.layerID),
              selection.acts(onLayer: target.layerID, cel: target.celID) else { return false }
        let vector = target.vector

        // The loop in the space the ink is stored in, pulled back into each element's own space for a
        // cel a pose channel is carrying (`lassoLoops(of:posedBy:)`): the artist drew around ink
        // they can see, and the display list this is about to test is at rest.
        let loops = Self.lassoLoops(of: selection, posedBy: target.poses)
        guard let split = vector.splitForLassoMove(insideLoops: loops,
                                                   membership: selectionMembership) else {
            noteALassoThatCaughtNothing(vector: vector, loops: loops)
            return false
        }
        // **Before anything is mutated**, which is what makes this a refusal rather than a rollback:
        // `splitForLassoMove` returns a new list and assigns nothing, so a Move refused here leaves
        // the display list, the suppression and the loop exactly as the artist left them.
        guard !refusesToDamageAnAnimation(split.elements, movedIDs: split.insideIDs) else {
            return false
        }

        let elementsBeforeLift = vector.elements
        // The list and the suppression change together (`installLift`), so the hole the lift needs
        // is declared as the rectangle it changes rather than as a whole-cel invalidation. The
        // `elements` setter deliberately does not invalidate; this is the lift's one invalidation.
        vector.installLift(elements: split.elements, suppressing: split.insideIDs)
        let lifted = Dictionary(uniqueKeysWithValues:
            split.elements.filter { split.insideIDs.contains($0.id) }.map { ($0.id, $0) })

        // **Re-taken against the split list, not `target.poses`.** A cut mints fresh ids for both
        // halves, so the dictionary the membership test was built from cannot answer for the pieces
        // the float is carrying. It can be rebuilt because membership is a *field*: `piece(of:)`
        // copies the parent whole and `splitForLassoMove` now carries a fill's group onto both halves.
        let poses = Self.poseMaps(split.elements, of: layers[at.layer].cels[at.cel],
                                  showing: target.displayed.frame, inheriting: target.displayed.inheritedPose)
            .filter { split.insideIDs.contains($0.key) }

        // **The box is measured on the ink where it is *shown*.** `MoveBoxInk` of the stored pieces
        // would put the handles around the rest position — the exact mismatch the old refusal existed
        // to avoid, arriving one line later.
        let ink = MoveBoxInk(of: Self.posed(Array(lifted.values), by: poses))
        guard let bounds = ink.bounds() else {
            // Nothing measurable to put a box around. Put the list back rather than leaving a
            // suppression nothing will ever clear.
            vector.suppressedElementIDs = []
            vector.elements = elementsBeforeLift
            vector.bumpVersion()
            return false
        }
        // Every handle: the four corners size the piece from the corner across and the knob turns
        // it, the same six the whole-cel box has always offered. What used to restrict this to the
        // move band was a real correctness bound and is now discharged — `VectorCanvas.mapping`
        // carries the similarity's scale and angle into the three places that hold a width or an
        // angle, and its doc comment is where the exactness argument and its floors live.
        let part = VectorFloatPart(layerID: target.layerID, celID: target.celID,
                                   insideIDs: split.insideIDs, liftedInside: lifted, poses: poses,
                                   elementsBeforeLift: elementsBeforeLift,
                                   sourceVersion: vector.contentVersion, mayDiverge: split.mayDiverge,
                                   displayed: target.displayed)
        vectorFloat = Self.float(parts: [part], ink: ink, bounds: bounds,
                                 selectionBeforeLift: selection)
        celContentChangedOutsideStroke(layerID: target.layerID, celID: target.celID)
        refreshUndoRedoState()
        return true
    }

    /// Builds the float from its parts and measured box. It lifts unstretched at the ink's pivot;
    /// every scale/rotation handle is offered, and Reset restores this exact lift frame.
    private static func float(parts: [VectorFloatPart], ink: MoveBoxInk, bounds: CGRect,
                              selectionBeforeLift: Selection?,
                              folder: FolderLift? = nil) -> VectorFloat {
        let pivot = CGPoint(x: bounds.midX, y: bounds.midY)
        let frame = ObjectTransformFrame(transform: LayerTransform(position: pivot, scale: 1, rotation: 0),
                                         contentSize: bounds.size)
        return VectorFloat(parts: parts,
                           pivot: pivot, contentSize: bounds.size,
                           ink: ink, frame: frame,
                           liftFrameTransform: frame.transform, mirror: .identity,
                           selectionBeforeLift: selectionBeforeLift, folder: folder, wantsLatch: true,
                           latchedFrameTransform: frame.transform, latchedAspect: frame.aspect,
                           latchedStretchAxis: frame.stretchAxis, latchedDistort: nil)
    }

    /// **Duplicate on a vector layer copies the lassoed *elements* onto a new vector layer** — TODO
    /// item (33), the owner's *"When I select and duplicate, it does not support vector (the
    /// duplicated selection is a raster layer not a vector)."*
    ///
    /// `beginDuplicate()` had no layer-kind check at all: it rasterized the cel, masked the pixels
    /// and inserted a `.raster` layer, so a lassoed drawing came back as a bitmap with no notice and
    /// nothing on screen saying so — the original stayed vector, and the artist found out when they
    /// tried to erase or re-cut the copy. Its two neighbours in `SelectionModels.swift`,
    /// `fillSelection` and `clearSelectionPixels`, have branched on the kind for a long time; this is
    /// the third.
    ///
    /// **The copy is `beginVectorLassoMove`'s split with the source left alone**, which is the whole
    /// of the difference between Move and Duplicate here. `splitForLassoMove` builds a new display
    /// list and assigns nothing, so taking the inside of it and never writing it back to `source` is
    /// literally a copy: the ink the artist lassoed, cut at the loop under `Cut` and whole under the
    /// other two (§5.26 — membership belongs to the selection, and Duplicate is one more consumer of
    /// it, not a rule of its own).
    ///
    /// **The copies keep their ids, and that is `duplicateLayer`'s existing choice rather than a new
    /// one**: it copies a whole layer through `VectorCanvas.makeCopy()`, which carries every element
    /// id onto the new canvas. Ids are resolved per cel everywhere that matters —
    /// `celPoseMaps(_:layerID:celID:)` takes both — so two cels holding one id is a state the
    /// document already reaches.
    ///
    /// **The layer insertion is its own undo step, recorded at the lift.** The raster arm defers its
    /// insertion step to the commit because until then it has no pixels to record; this arm has the
    /// geometry from the start, and recording it now is what makes the float's own first-nudge undo
    /// (`registerVectorFloatNudgeUndo`, `endsFloat`) sit on top of a step that removes the layer
    /// rather than under one. So: one press puts the box away, a second takes the copy back.
    ///
    /// A derived in-between has no editable display list and refuses through the existing target
    /// guard. A cel/group pose is prepared persistently in the copy; its parent still acts once.
    /// These standalone commands refuse an enclosing structural bracket before settling any tool.
    ///
    /// - Returns: whether a copy was lifted. After normal earlier-tool settlement, refusal performs
    ///   no transfer edits: no source-list rewrite, inserted layer, selection clear or suppression.
    @discardableResult
    func beginVectorLassoDuplicate() -> Bool {
        guard structureUndoDepth == 0, gestureSnapshot == nil else { return false }
        guard commitAllInteractiveState() else { return false }
        guard let selection, let target = activeVectorMoveTarget(),
              selection.acts(onLayer: target.layerID, cel: target.celID) else { return false }
        guard let at = celIndices(forCel: target.celID, inLayer: target.layerID),
              let copied = preparedVectorSelection(selection, from: target.vector, posedBy: target.poses,
                  cel: layers[at.layer].cels[at.cel], displayed: target.displayed) else { return false }
        return commitVectorSelectionTransfer(copied, fromLayer: target.layerID, cel: target.celID,
                                              displayed: target.displayed,
                                              sourceReplacement: nil, label: .duplicatePiece)
    }

    /// Puts the selected vector elements on a fresh layer above and removes them from the source as
    /// one undoable transfer. Cut pieces retain order, IDs and membership; the current local pose is
    /// prepared into their geometry, while the new cel has no source tracks to apply it again.
    /// A loop that would tear an animated group still refuses before changing either list.
    @discardableResult
    func moveVectorSelectionToNewLayer() -> Bool {
        guard structureUndoDepth == 0, gestureSnapshot == nil else { return false }
        guard commitAllInteractiveState() else { return false }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        guard let selection, let shown = displayedCel(actedOnBy: selection, in: walk),
              let target = vectorMoveTarget(displayed: shown) else { return false }
        let source = target.vector
        let loops = Self.lassoLoops(of: selection, posedBy: target.poses)
        guard let split = source.splitForLassoMove(insideLoops: loops, membership: selectionMembership) else {
            noteALassoThatCaughtNothing(vector: source, loops: loops)
            return false
        }
        guard !refusesToDamageAnAnimation(split.elements, movedIDs: split.insideIDs) else { return false }
        let selected = split.elements.filter { split.insideIDs.contains($0.id) }
        guard !selected.isEmpty,
              let at = celIndices(forCel: target.celID, inLayer: target.layerID) else { return false }
        let cel = layers[at.layer].cels[at.cel]
        guard let moved = Self.bakedForTransfer(selected,
            through: Self.poseMappings(cel.transformTracks, atCelLocalFrame: shown.frame - cel.startFrame))
        else { return false }
        let remaining = split.elements.filter { !split.insideIDs.contains($0.id) }
        return commitVectorSelectionTransfer(moved, fromLayer: target.layerID, cel: target.celID,
                                              displayed: shown,
                                              sourceReplacement: remaining, label: .moveToNewLayer)
    }

    /// Both standalone transfers own the new layer and, when supplied, the source-list rewrite in
    /// the same reversal. A shallow structure snapshot cannot restore an in-place source edit.
    /// Only these actual lists are priced; no document-wide payload walk or pending transaction state.
    private func commitVectorSelectionTransfer(_ prepared: [VectorElement], fromLayer sourceLayerID: UUID,
                                                cel sourceCelID: UUID, displayed shown: DisplayedCel,
                                                sourceReplacement: [VectorElement]?,
                                                label: HistoryActionLabel) -> Bool {
        guard let at = celIndices(forCel: sourceCelID, inLayer: sourceLayerID),
              let source = layers[at.layer].cels[at.cel].vector else { return false }
        let sourceCel = layers[at.layer].cels[at.cel]
        let elementsBefore = source.elements
        let canvas = VectorCanvas(size: source.size, elements: prepared)
        let cel = Cel(id: UUID(), startFrame: sourceCel.startFrame, frameCount: sourceCel.frameCount,
                      raster: .empty(size: canvasSize ?? source.size), vector: canvas)
        let layer = Layer(id: UUID(), name: defaultLayerName(for: .vector), opacity: 1,
                          isVisible: true, kind: .vector,
                          parentFolderID: layers[at.layer].parentFolderID, cels: [cel])
        let sourceEdit = sourceReplacement.map {
            VectorSelectionSourceEdit(vector: source, layerID: sourceLayerID, celID: sourceCelID,
                                      before: elementsBefore, after: $0)
        }
        return insertPreparedVectorSelectionLayer(layer, at: at.layer + 1,
            shownFrame: shown.frame, inheriting: shown.inheritedPose,
            previousLayerID: sourceLayerID,
            sourceEdit: sourceEdit, label: label)
    }

    /// What a transfer did to the cel it took from: the canvas, and the elements it removed — not the
    /// source's list either side (TODO 16).
    struct VectorSelectionSourceEdit {
        let vector: VectorCanvas
        let layerID: UUID, celID: UUID
        let delta: VectorElementsDelta

        init(vector: VectorCanvas, layerID: UUID, celID: UUID, before: [VectorElement], after: [VectorElement]) {
            self.vector = vector
            self.layerID = layerID
            self.celID = celID
            delta = VectorElementsDelta(from: before, to: after)
        }
    }

    /// Duplicate, To New Layer and clipboard Paste publish the same prepared geometry and Move box.
    /// Only To New Layer supplies a source edit for the undo and redo writes.
    private func insertPreparedVectorSelectionLayer(_ layer: Layer, at insertAt: Int,
        shownFrame: Int, inheriting inherited: PoseMap?, previousLayerID: UUID?,
        sourceEdit: VectorSelectionSourceEdit? = nil, label: HistoryActionLabel) -> Bool {
        guard let cel = layer.cels.first, let canvas = cel.vector,
              admitChildChange(inContainer: layer.parentFolderID) else { return false }
        let prepared = canvas.elements
        let ids = Set(prepared.map(\.id))
        let poses = Self.poseMaps(prepared, through: [], inheriting: inherited)
        let displayed = DisplayedCel(index: 0, frame: shownFrame, inheritedPose: inherited)
        guard let lift = canvas.lift(elementIDs: ids),
              let float = preparedVectorFloat(target: (layer.id, cel.id, canvas, poses, displayed), lift: lift,
                                               elementsBeforeLift: prepared, selectionBeforeLift: nil)
        else { return false }
        recordVectorTransferInsertion(layer, at: insertAt, previousLayerID: previousLayerID,
                                      sourceEdit: sourceEdit,
                                      label: label, clearsSelection: true)
        publishVectorFloat(float, in: canvas)
        return true
    }

    /// **The layer and the source edit of one vector transfer, as one recorded step, with nothing
    /// floated** — what Duplicate, To New Layer and clipboard Paste share, and what the spanning
    /// transfers (TODO 15) call once per source layer inside one `withCompoundUndo`.
    func recordVectorTransferInsertion(_ layer: Layer, at insertAt: Int, previousLayerID: UUID?,
        sourceEdit: VectorSelectionSourceEdit?,
        label: HistoryActionLabel, clearsSelection: Bool) {
        // The step keeps the new layer's own elements and the source's removed ones.
        let deltas = [VectorElementsDelta(from: [], to: layer.cels.first?.vector?.elements ?? [])]
            + (sourceEdit.map { [$0.delta] } ?? [])
        let cost = UndoCost.addingCost(4096, VectorUndoCost.bytes(of: deltas))
        layers.insert(layer, at: insertAt)
        if let sourceEdit {
            sourceEdit.vector.restoreElements(.redo, of: sourceEdit.delta, changedInk: nil)
            celContentChangedOutsideStroke(layerID: sourceEdit.layerID, celID: sourceEdit.celID)
        }
        currentLayerIndex = insertAt
        if clearsSelection { selection = nil }
        recordUndo(label: label, cost: cost,
                   undo: { [weak self] in
                       guard let self else { return }
                       if let index = self.layers.firstIndex(where: { $0.id == layer.id }) {
                           self.layers.remove(at: index)
                       }
                       if let sourceEdit {
                           sourceEdit.vector.restoreElements(.undo, of: sourceEdit.delta, changedInk: nil)
                           self.celContentChangedOutsideStroke(layerID: sourceEdit.layerID, celID: sourceEdit.celID)
                       }
                       self.currentLayerIndex = previousLayerID.flatMap { self.layerIndex(ofID: $0) }
                           ?? min(self.currentLayerIndex, max(0, self.layers.count - 1))
                       self.clampPlayheadToContent()
                   }, redo: { [weak self] in
                       guard let self else { return }
                       let at = min(insertAt, self.layers.count)
                       self.layers.insert(layer, at: at)
                       if let sourceEdit {
                           sourceEdit.vector.restoreElements(.redo, of: sourceEdit.delta, changedInk: nil)
                           self.celContentChangedOutsideStroke(layerID: sourceEdit.layerID, celID: sourceEdit.celID)
                       }
                       self.currentLayerIndex = at
                       self.clampPlayheadToContent()
                   })
    }

    /// A native clipboard snapshot is already in shown canvas coordinates. A root layer above the
    /// stack consumes no destination container pose or grade a second time.
    func insertPastedVectorSelection(_ elements: [VectorElement], frameCount: Int) -> Bool {
        guard structureUndoDepth == 0, gestureSnapshot == nil, let canvasSize,
              Cel.checkedEndFrame(startFrame: currentFrame, frameCount: frameCount) != nil,
              !elements.isEmpty, commitAllInteractiveState() else { return false }
        let previous = layers.indices.contains(currentLayerIndex) ? layers[currentLayerIndex].id : nil
        let canvas = VectorCanvas(size: canvasSize, elements: elements)
        let cel = Cel(id: UUID(), startFrame: currentFrame, frameCount: frameCount,
                      raster: .empty(size: canvasSize), vector: canvas)
        let layer = Layer(id: UUID(), name: defaultLayerName(for: .vector), opacity: 1,
                          isVisible: true, kind: .vector, cels: [cel])
        return insertPreparedVectorSelectionLayer(layer, at: layers.count,
            shownFrame: currentFrame, inheriting: nil, previousLayerID: previous, label: .pasteSelection)
    }

    /// Read-only counterpart of Duplicate's selected-element preparation. Unsupported content keeps
    /// Copy's complete picture representation; it must never publish a partial native drawing.
    func nativeSelectionCopy(_ selection: Selection, displayed shown: DisplayedCel) throws -> Data? {
        guard layers.indices.contains(currentLayerIndex), layers[currentLayerIndex].kind == .vector,
              layers[currentLayerIndex].cels.indices.contains(shown.index) else { return nil }
        let cel = layers[currentLayerIndex].cels[shown.index]
        guard cel.interpolation == nil, !cel.raster.hasContent, cel.bakedImage == nil,
              let vector = cel.vector else { return nil }
        let poses = Self.poseMaps(vector.elements, of: cel, showing: shown.frame, inheriting: shown.inheritedPose)
        guard let copied = preparedVectorSelection(selection, from: vector, posedBy: poses, cel: cel,
            displayed: shown, inheriting: shown.inheritedPose), copied.allSatisfy({
                switch $0 { case .video, .stream: return false; default: return true }
            }) else { return nil }
        return try SelectionClipboard.encode(copied, canvasSize: vector.size, frameCount: cel.frameCount)
    }

    /// All native copies answer membership and commit their source pose through this one path.
    /// Duplicate keeps the parent live; a root clipboard snapshot consumes that inherited pose too.
    private func preparedVectorSelection(_ selection: Selection, from vector: VectorCanvas,
        posedBy poses: [UUID: PoseMap], cel: Cel, displayed shown: DisplayedCel,
        inheriting inherited: PoseMap? = nil) -> [VectorElement]? {
        let loops = Self.lassoLoops(of: selection, posedBy: poses)
        guard let split = vector.splitForLassoMove(insideLoops: loops, membership: selectionMembership) else {
            noteALassoThatCaughtNothing(vector: vector, loops: loops)
            return nil
        }
        let selected = split.elements.filter { split.insideIDs.contains($0.id) }
        guard !selected.isEmpty, let prepared = Self.bakedForTransfer(selected,
            through: Self.poseMappings(cel.transformTracks, atCelLocalFrame: shown.frame - cel.startFrame),
            inheriting: inherited) else { return nil }
        return prepared
    }

    /// **A lift that caught nothing says so under `Enclosed`, and stays silent otherwise** — the
    /// owner's ruling of 2026-08-28, and it is a deliberate exception to LASSO_MOVE.md §5.9 rather
    /// than a reversal of it.
    ///
    /// §5.9 rules that an empty lasso plus Move does nothing, silently. That is right when the paper
    /// inside the loop is *blank*: the artist can see the reason, and a banner would be telling them
    /// what they are already looking at. It is wrong when the loop is full of ink and the **rule they
    /// just picked** is what excluded it — a Move that does nothing and says nothing then reads as a
    /// broken button, which is §5.12's own argument for why a touch away from the box had to *do*
    /// something. So the two cases are told apart rather than answered the same way, and the question
    /// that separates them is "would a laxer rule have caught anything": one extra pass over the
    /// display list, on the failure path only.
    ///
    /// **A `CanvasNotice` rather than the Move bar's caption slot**, which was the other candidate,
    /// and the reason is that the bar is not on screen at this moment. `MoveTransformBottomBar` is
    /// raised on `isAnyPieceFloating`, and this is precisely the path where nothing floats: the
    /// toolbar's Move press did not lift, or the picker's re-lift below failed and put the previous
    /// float back. A caption slot that only exists while a float does cannot carry a message about a
    /// float that never happened. §5.12 ruled *against* a notice in a neighbouring case — but there
    /// the alternative was a real action (commit the piece), and the owner picked the action over
    /// both silence and a banner; here there is no action to prefer, and the ruling that this must
    /// say something is the newer one.
    ///
    /// Only `.enclosed` can reach the interesting case at all: Touching catches everything the loop
    /// reaches, and Cut catches everything Touching does for strokes and fills, so a null answer from
    /// either really is bare paper.
    ///
    /// **Not private, because a lift is no longer the only door** (TODO item (23)). `recolorSelection`
    /// picks the same rule out of the same property and can fail for the same reason — a loop full of
    /// ink that Enclosed excluded — and §5.24's argument does not mention Move: it is about a rule the
    /// artist just picked being the thing that made a button do nothing.
    func noteALassoThatCaughtNothing(vector: VectorCanvas, loops: LassoLoops) {
        guard selectionMembership == .enclosed,
              !vector.elementIDs(insideLoops: loops, membership: .touching).isEmpty else { return }
        raise(.nothingWhollyInside)
    }

    /// **A Move that would damage an existing animation does not happen, and it says why** — the
    /// owner's ruling of 2026-09-03, *"if you select half of the selection, then it shouldn't allow
    /// you to move it because that would break things"*, and its second case the same day.
    /// `CanvasManager.animationGroupHarmedByMove` is the rule and carries the argument; this is the
    /// two lifts' shared door onto it, and the one place the harm is turned into a sentence.
    ///
    /// **One rule, two sentences.** *An animation group moves whole, and on its own* fails in two
    /// halves, and the way out of them is opposite: a torn group is fixed by widening the loop until
    /// it holds all of the group, a group carried with ink it does not own by narrowing it until it
    /// holds nothing else. A single notice would have to say "wider or narrower", which is not an
    /// instruction — and the owner's requirement of both refusals is that they name the way out.
    ///
    /// **At the lift, not at the commit**, which is the whole point of it being here. The commit is
    /// where the damage was — the `.key` arm (`restoreRestAndApply`) un-splits the cut and keys the group, or
    /// `mintAnimationChannel` overwrites every carried tag — but by then the artist has drawn a loop,
    /// tapped Move, dragged a box across the canvas and let go, and a refusal that lands there tells
    /// them their gesture was wasted *after* they made it. §5.24's argument, one step earlier: the
    /// artist learns before dragging, not after. Nothing is lost by asking early, because the lassoed
    /// set is known at the lift — `splitForLassoMove` has already answered which elements travel, on
    /// a list it has not yet installed.
    ///
    /// **It refuses rather than narrowing the Move.** Narrowing to the lassoed half would be
    /// splitting one animated group into two, and narrowing to one of several would be a Move on ink
    /// the artist did not choose; both are different features, and the owner ruled for the refusal.
    ///
    /// - Returns: whether the lift must abandon. The notice is raised here so neither caller can
    ///   forget it, which is the defect `cannotMoveDerivedFrame` was written to retire.
    func refusesToDamageAnAnimation(_ elements: [VectorElement],
                                            movedIDs moved: Set<UUID>) -> Bool {
        switch animationGroupHarmedByMove(elements, movedIDs: moved) {
        case .none: return false
        case .torn: raise(.onlyPartOfAnAnimationGroup); return true
        case .notAlone: raise(.animationGroupNotAlone); return true
        }
    }

    /// **Changes which of the three membership rules a lasso answers with** (TODO items (20) and
    /// (23)) — for every tool that consumes one, not for Move alone — and re-lifts a float already up
    /// under the new rule so the artist can see what changed.
    ///
    /// **The picker lives in the Select panel since item (23)**, which `DrawingView` suppresses for
    /// as long as anything floats (LASSO_MOVE.md §5.13). So the re-lift arm below is no longer
    /// something a finger can reach: the artist's ordinary path is now pick the rule, draw the loop,
    /// then Move or Recolour. It is kept because it is what makes the value **safe to write at all**
    /// — a float lifted under one rule and left standing under another is a `vectorFloat.insideIDs`
    /// that no longer matches the rule the model claims — and because it is the one place the whole
    /// cancel-then-lift order is written down. It is not a control's behaviour; it is the setter's
    /// invariant.
    ///
    /// **The order is `cancelVectorFloat()` then `beginVectorLassoMove()`, and getting it the other
    /// way round is the worst bug available on this path.** `beginVectorLassoMove`'s first statement
    /// is `commitAllInteractiveState()`, which calls `commitVectorFloatIfNeeded()` and **bakes** the
    /// float — clearing the selection as it goes. "Just call begin again" therefore ships a Move that
    /// bakes on every tap of the picker, and after the first tap there is no loop left to re-lift
    /// against. `cancelVectorFloat()` restores `elementsBeforeLift` and `selectionBeforeLift`
    /// verbatim and records nothing, which is exactly the undo of a lift.
    ///
    /// **Only at `nudges == 0`.** Re-lifting *after* a nudge would mean rewriting steps
    /// already on the undo stack against a display list that no longer matches them; it is a day's
    /// work with stale-closure risk and is deferred rather than undiscovered (LASSO_MOVE.md §3).
    ///
    /// **A rule that catches nothing keeps the float it has.** The alternative — leave the artist
    /// with no float, no box and no bar after one tap on a segmented control — reads as a crash. The
    /// previous rule is restored, which is guaranteed to succeed because it succeeded a moment ago
    /// against the list `cancelVectorFloat` has just put back, and the notice raised inside the
    /// failed lift is what says why the picker snapped back.
    func setSelectionMembership(_ membership: LassoMembership) {
        guard membership != selectionMembership else { return }
        // A pixel layer can only cut at the selection — `PixelOps.maskedPiece` and `PixelOps.clear`
        // *are* the cut, and a recolour refuses there outright — so the picker is shown fixed on Cut
        // and nothing may write through it. `selectionMembershipUnavailableReason` is the one place
        // that is decided, and the view reads the same property.
        guard selectionMembershipUnavailableReason == nil else { return }
        // Nothing floating, or a **whole-cel** float, which has no loop and therefore no membership
        // question: take the value for the next lasso lift and re-lift nothing.
        guard let float = vectorFloat, float.selectionBeforeLift != nil else {
            selectionMembership = membership
            return
        }
        guard float.nudges == 0 else { return }

        if selectionSpansLayers {
            // A spanning float re-lifts the layers it took, through the same off-main cut (TODO 15).
            let only = float.onlyLayerIDs
            cancelVectorFloat()
            selectionMembership = membership
            beginSpanningMove(only: only)
            return
        }
        let previous = selectionMembership
        cancelVectorFloat()
        selectionMembership = membership
        guard beginVectorLassoMove() else {
            selectionMembership = previous
            beginVectorLassoMove()
            return
        }
    }

    /// **Move with no selection: the whole cel is lifted into the same float.**
    ///
    /// The owner's own framing, 2026-08-27: *"the move tool without the lasso tool would pretty much
    /// use the exact same code as if the entire canvas was lassoed around, then move was clicked
    /// on"*. The whole display list travels through the same geometry owner as a lassoed piece.
    ///
    /// **`selectionBeforeLift` is nil**, which is the whole of what this shares with the lasso arm
    /// apart from the lift: there is no loop, so there is nothing to travel and nothing to put back.
    /// `Self.moving(nil, by:)` returns nil, so every nudge's selection arm is a no-op.
    ///
    /// **Three accepted costs, ruled on by the owner before this shipped** — none of them are bugs:
    ///
    ///   * *The box inflates — on a fresh lift of tilted content, and not otherwise.* Its pivot
    ///     and size come from `localBounds(of:)`, a geometric AABB padded by
    ///     `stampRadius`. **Within one lift the *stored* box is fixed**: `contentSize` is written here
    ///     and at the lasso lift and nowhere else, and `applyToVectorFloat` writes only the transform,
    ///     the aspect and the mirror — so no drag, Rotate press or Mirror can grow it
    ///     (`testTheBoxDoesNotInflateWithinOneLift`). Since phase 3 the box the artist *sees* is
    ///     `fittedFrame(of:at:)`'s, which re-hugs the ink as the yellow knob turns (§5.22) — a return
    ///     value, never written back here, which is what keeps that guard meaning what it says. What grows it is *re-measuring* ink that is
    ///     already turned: bake a 45° rotation and lift again and the AABB is bigger, because the
    ///     `stampRadius` padding is re-applied axis-aligned rather than carried round with the ink.
    ///     Measured on a 100 × 20 bar: **100 × 20 → 76.57 × 76.57 → 100 × 20** across lift, rotate,
    ///     bake, re-lift, rotate back, bake, re-lift. **It is not monotonic** — nothing feeds the box
    ///     into the geometry, so an exactly cancelling round trip deflates it again
    ///     (`testARotateBakeAndReliftInflatesTheBoxAndTheRoundTripDeflatesItAgain`).
    ///     The cure is therefore not precision — the arithmetic is already `Double` and already
    ///     exact, and TODO item (14) buys nothing here. Nor is it giving the box its own tilt:
    ///     **the owner ruled on 2026-08-27 that the box stays axis-aligned and never tilts by
    ///     itself** (`LASSO_MOVE.md` §5.19, *"leave it straight up and down"*), so this inflation is
    ///     settled as accepted rather than open. The approved answer is a **second knob that turns
    ///     the box alone**, leaving the ink where it is, so the artist hand-fits the box around ink
    ///     they previously rotated — `LASSO_MOVE.md` stage 3b, TODO item (20).
    ///   * *Undo granularity changes* from one step per Move session to one step per gesture — which
    ///     is `LASSO_MOVE.md` §5.5's existing ruling, and is wanted.
    ///   * *The Move bar now appears where there never was one.* Every button on it is live for
    ///     every kind as of stage 3c; nothing greys out but Reset, and only until the first nudge.
    @discardableResult
    func beginVectorWholeCelMove() -> Bool {
        guard commitAllInteractiveState() else { return false }
        guard let target = activeVectorMoveTarget(), let lift = target.vector.liftWholeCel()
        else { return false }
        // **It can never fire here, and it is called anyway.** `liftWholeCel` returns every id on the
        // cel, so this lift contains every group's membership by construction — but the rule is about
        // *a Move*, not about the lasso, and one door is what keeps it from becoming two rules that
        // can disagree. `TopToolbar`'s deleted duplicate of the derived-frame guard is the same
        // lesson from the other side.
        //
        // **The second half of the rule is what makes "can never fire" worth re-checking, and it
        // survives.** *A group moves on its own* is failed by a Move carrying two whole groups — which
        // is exactly what a drawing with two animated groups hands this lift. It is not refused here
        // because `animationGroupHarmedByMove`'s first line excuses a Move that carries the **whole
        // cel**: `existingAnimationChannel` answers `.cel` for it, nothing is minted, and both groups
        // travel whole inside the cel's own move. Without that narrowing, Move with no selection
        // would be refused on every animated document, which is why it is pinned by a test of its own
        // (`testAWholeCelMoveOnADrawingWithTwoAnimatedGroupsStillMoves`).
        //
        // **`beginVectorChannelMove` does not ask, and still does not need to**: it lifts exactly one
        // channel's membership, and an element carries one `animationGroupID` — so that lift holds
        // every member of one group and no other ink, which is neither half of the rule failing.
        guard !refusesToDamageAnAnimation(lift.elements, movedIDs: lift.insideIDs) else {
            return false
        }
        return beginVectorFloat(target: target, lift: lift)
    }

    /// **A folder's Move: everything on every vector layer inside it, lifted as one piece** — TODO
    /// (71), the owner: *"make it select everything in the folder and use the move tool on it instead
    /// of a transform layer behaviour."*
    ///
    /// **`beginVectorWholeCelMove` once per layer, under one box.** Each vector layer in the folder —
    /// at any depth — that has a drawn cel under the playhead contributes a `VectorFloatPart`: its
    /// whole display list lifted, suppressed and posed exactly as a single-layer whole-cel Move lifts
    /// it. The box is measured over all of them together, in the first part's space, and every nudge,
    /// knob, Mirror, Reset and the bake after it is the ordinary float's — nothing in the Move bar
    /// knows the piece is several layers. Raster layers in the folder are not carried: a pixel piece
    /// is the other lifecycle (`FloatingPiece`), and one box cannot drag both. Neither are
    /// transformation, value and effect layers, which hold no ink.
    ///
    /// **`folderMoveScope` decides how many cels each layer contributes** (TODO (135)). `.thisCel` is
    /// the cel under the playhead, as above. `.allFrames` adds every other cel of the layer as a part
    /// that is not on the glass (`VectorFloatPart.isShown`): it takes each nudge's map in the same
    /// `applyToVectorFloat` loop and the same undo step, so one drag moves every frame and one Undo
    /// puts every frame back — and it is the box's own arithmetic, with no second code path to drift
    /// from it. **A cel is one part however many frames it spans**, so a drawing held for four frames
    /// moves once. **A derived in-between is not a part**: it has no display list of its own, and it
    /// is re-derived from the references that do move.
    ///
    /// **Every cel is lifted at the frame of it nearest the playhead** — the playhead itself for the
    /// cel it is on, which is `.thisCel`'s arithmetic to the bit, and the edge of the span for the
    /// rest. That frame is where the cel's pose channels and the transformation layers above it are
    /// read from, so a screen delta lands as a screen delta on the frame a cel is closest to.
    /// Written into stored geometry, it is exact there and the pose's own image of it on the cel's
    /// other frames — exact for a pose that translates, and not for one that turns or scales.
    ///
    /// **Refused whole at an in-between**, with `activeVectorMoveTarget`'s own banner, if any layer
    /// in the folder shows a derived cel under the playhead: a folder moved with one of its layers
    /// left behind is the silent partial move §5.24's rule is written against, and the fix — scrub to
    /// a drawn frame — is the same one the single-layer refusal already names.
    ///
    /// **`refusesToDamageAnAnimation` is asked of every part**, and it cannot fire here for the
    /// reason `beginVectorWholeCelMove` gives — a whole cel carries every group whole — but the rule
    /// is about a Move and one door keeps it one rule.
    ///
    /// - Returns: whether a box came up. False when the folder is not in the document or holds no
    ///   vector layer with a drawn cel at this frame — nothing to move is nothing to refuse, and the
    ///   row that raises this says what a folder Move takes. **A folder with drawings on other frames
    ///   and none on this one raises no box under either scope**: the box hugs ink on the glass, and
    ///   there is none to hug.
    @discardableResult
    func beginVectorFolderMove(_ folderID: UUID) -> Bool {
        guard commitAllInteractiveState() else { return false }
        return liftVectorFolderMove(FolderLift(folderID: folderID, scope: folderMoveScope),
                                    in: renderTreeAndPoses(atFrame: currentFrame), atFrame: currentFrame)
    }

    /// The folder's one preparer, shared by opening Move, changing scope and stepping frames.
    /// Its accepted ID/scope do not depend on the layer the brush happens to target.
    @discardableResult
    func liftVectorFolderMove(_ lift: FolderLift, in walk: RenderWalk, atFrame documentFrame: Int) -> Bool {
        let folderID = lift.folderID
        let scope = lift.scope
        guard folders.contains(where: { $0.id == folderID }) else { return false }
        var shown: [VectorFloatPart] = []
        var elsewhere: [VectorFloatPart] = []
        var posedByShownPart: [[VectorElement]] = []
        for layerIndex in descendantLayerIndices(ofFolder: folderID) where layers[layerIndex].kind == .vector {
            let layerID = layers[layerIndex].id
            let displayed = displayedCel(inLayer: layerIndex, atFrame: documentFrame, in: walk)
            let shownCelIndex = displayed?.index
            guard shownCelIndex.map({ layers[layerIndex].cels[$0].interpolation == nil }) ?? true else {
                raise(.cannotMoveDerivedFrame)
                return false
            }
            let celIndices: [Int]
            switch scope {
            case .thisCel: celIndices = shownCelIndex.map { [$0] } ?? []
            case .allFrames: celIndices = Array(layers[layerIndex].cels.indices)
            }
            for celIndex in celIndices {
                let cel = layers[layerIndex].cels[celIndex]
                guard cel.interpolation == nil, let vector = cel.vector,
                      let lift = vector.liftWholeCel() else { continue }
                guard !refusesToDamageAnAnimation(lift.elements, movedIDs: lift.insideIDs) else { return false }
                let carried = lift.elements.filter { lift.insideIDs.contains($0.id) }
                let carriedDisplay = celIndex == shownCelIndex ? displayed : nil
                let poses = (carriedDisplay.map {
                    Self.poseMaps(vector.elements, of: cel, showing: $0.frame, inheriting: $0.inheritedPose)
                } ?? celPoseMaps(vector.elements, layerID: layerID, celID: cel.id,
                                 atFrame: Self.frame(of: cel, nearest: documentFrame)))
                    .filter { lift.insideIDs.contains($0.key) }
                let part = VectorFloatPart(layerID: layerID, celID: cel.id,
                                           insideIDs: lift.insideIDs,
                                           liftedInside: Dictionary(uniqueKeysWithValues: carried.map { ($0.id, $0) }),
                                           poses: poses,
                                           elementsBeforeLift: vector.elements,
                                           sourceVersion: vector.contentVersion, mayDiverge: lift.mayDiverge,
                                           displayed: carriedDisplay)
                guard part.isShown else {
                    elsewhere.append(part)
                    continue
                }
                shown.append(part)
                // Measured on the ink where it is *shown* — `VectorFloatPart.poses`, the lasso arm's reason.
                posedByShownPart.append(Self.posed(carried, by: poses))
            }
        }
        // Every part is measured where its active pose shows it on the canvas.
        let measured = posedByShownPart.flatMap { $0 }
        let ink = MoveBoxInk(of: measured)
        // Nothing has been suppressed yet, so a folder with nothing measurable in it is a plain
        // refusal with nothing to put back.
        guard let bounds = ink.bounds() else { return false }
        // Assigning the suppression is the one invalidation of the lift, and it bumps the version —
        // so each part's `sourceVersion` is read *after* it, or the first nudge would read the
        // document as having moved under the float and cancel it. Only the parts on the glass are
        // suppressed: a part on another frame is drawn by no host the float is on, and a hole in it
        // would show in that frame's thumbnail and onion skin for as long as the box is up.
        for index in shown.indices {
            guard let vector = vectorCanvas(of: shown[index]) else { continue }
            vector.suppressedElementIDs = shown[index].insideIDs
            shown[index].sourceVersion = vector.contentVersion
        }
        vectorFloat = Self.float(parts: shown + elsewhere, ink: ink, bounds: bounds,
                                 selectionBeforeLift: nil,
                                 folder: lift)
        for part in shown {
            celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID)
        }
        refreshUndoRedoState()
        return true
    }

    /// **Chooses which cels a folder's Move carries** (TODO (135)) — the Move bar's picker — and, while
    /// a folder's box is up under the other scope, lifts the folder again under the new one.
    ///
    /// **The re-lift is `beginVectorFolderMove`'s own first statement doing its job**:
    /// `commitAllInteractiveState()` bakes the standing float exactly as Done would — what has been
    /// moved stays moved, on the undo stack a nudge at a time — and the lift that follows measures a
    /// fresh box around the ink where it now is. One rule, with no `nudges == 0` arm: a float nobody
    /// dragged bakes to nothing, and one that was dragged is settled under the scope it was dragged
    /// under (`FolderLift.scope`, read by `commitPoseFromFloat`), not the one just chosen.
    func setFolderMoveScope(_ scope: FolderMoveScope) {
        folderMoveScope = scope
        guard let lift = vectorFloat?.folder, lift.scope != scope else { return }
        beginVectorFolderMove(lift.folderID)
    }

    /// The frame of `cel`'s span nearest `playhead` — `playhead` itself while it is inside the span.
    private static func frame(of cel: Cel, nearest playhead: Int) -> Int {
        min(max(playhead, cel.startFrame), cel.startFrame + cel.frameCount - 1)
    }

    /// **The Move box, raised over exactly the drawing one pose channel moves** — KEYFRAMES.md
    /// §11.7's second ruling, the owner's *"clicking on a move item in there should bring up the move
    /// box for that move item so you don't need to select it manually again."*
    ///
    /// **`beginVectorWholeCelMove`'s lift with the moved set narrowed, and nothing else.** A channel's
    /// membership is `VectorElement.isMoved(by:)` — a field on the element, not a region — so there is
    /// no loop to map, nothing to split, and no id to re-mint; the float is the ordinary one and every
    /// nudge, knob and commit after this is the path Move already had. `.cel` is literally the
    /// whole-cel lift, which is what that channel means (`TransformChannelID.cel`: *"`.cel` means
    /// whatever is on this cel, evaluated per frame"*), so it takes that arm rather than a set of ids
    /// computed to be everything.
    ///
    /// **It does not move the playhead or the layer**, and that is a deliberate limit rather than an
    /// oversight. The band is open on the selected layer and `activeVectorMoveTarget()` resolves the
    /// cel under the playhead, so a click reveals the channel *where the artist is standing*. Scrubbing
    /// them to a frame the channel keys would be a second thing happening for one thing asked for, and
    /// the artist's own frame is the one they were looking at the curve on.
    ///
    /// - Returns: false when the channel owns nothing on the cel under the playhead — a group whose
    ///   ink is on another cel, or a layer that is not vector. The row is still worth showing: the
    ///   curve is real, it is only the drawing that is not here.
    @discardableResult
    func beginVectorChannelMove(_ channel: TransformChannelID) -> Bool {
        guard commitAllInteractiveState() else { return false }
        guard let target = activeVectorMoveTarget() else { return false }
        let lifted: (elements: [VectorElement], insideIDs: Set<UUID>, mayDiverge: Bool)?
        switch channel {
        case .cel:
            lifted = target.vector.liftWholeCel()
        case .group:
            let ids = Set(target.vector.elements.filter { $0.isMoved(by: channel) }.map(\.id))
            lifted = target.vector.lift(elementIDs: ids)
        }
        guard let lift = lifted else { return false }
        return beginVectorFloat(target: target, lift: lift)
    }

    /// **A lift of exactly the elements named** — `beginVectorChannelMove`'s `.group` arm with the
    /// membership handed in rather than derived from a channel, for the callers that already know
    /// which ink they mean because they just put it there.
    ///
    /// Its one caller today is `CanvasManager.insertImage` (TODO item (34)): an imported picture
    /// arrives held in the Move box instead of parked at the canvas centre with nothing on screen
    /// saying it can be moved. Nothing about the float is special — `beginVectorFloat` is the same
    /// tail the channel lift takes, so the nudge, the knobs, the mirror, the commit and the undo are
    /// Move's, not the import's.
    ///
    /// - Returns: false when none of `ids` is on the cel under the playhead, when the active layer is
    ///   not vector, or when that cel is a derived in-between — which is `activeVectorMoveTarget()`'s
    ///   own refusal, banner included, so a caller that must not raise that banner asks first.
    @discardableResult
    func beginVectorMove(ofElementIDs ids: Set<UUID>) -> Bool {
        guard commitAllInteractiveState() else { return false }
        guard let target = activeVectorMoveTarget(), let lift = target.vector.lift(elementIDs: ids)
        else { return false }
        return beginVectorFloat(target: target, lift: lift)
    }

    /// The ordinary single-target lift as a value, measured on the shown ink before suppression or
    /// publication. A selection transfer can therefore prepare its complete Move box before editing.
    private func preparedVectorFloat(target: (layerID: UUID, celID: UUID, vector: VectorCanvas,
                                           poses: [UUID: PoseMap], displayed: DisplayedCel),
                                  lift: (elements: [VectorElement], insideIDs: Set<UUID>, mayDiverge: Bool),
                                  elementsBeforeLift: [VectorElement],
                                  selectionBeforeLift: Selection?) -> VectorFloat? {
        let vector = target.vector
        // **Filtered by `insideIDs`, which is an identity on the whole-cel arm and is not on the
        // channel one.** `liftWholeCel` returns the whole display list with every id inside it, so
        // this line read `lift.elements` until the channel lift arrived; a group lift returns the
        // same whole list with a *subset* of ids, and taking all of it here would put the artist's
        // entire drawing in the float and the box around all of it.
        let carried = lift.elements.filter { lift.insideIDs.contains($0.id) }
        let lifted = Dictionary(uniqueKeysWithValues: carried.map { ($0.id, $0) })
        // No re-take here, unlike the lasso arm: nothing was cut, so no id changed and
        // `target.poses` already describes exactly these elements — narrowed to the ones travelling,
        // for the reason the line above gives.
        let poses = target.poses.filter { lift.insideIDs.contains($0.key) }
        // Measured on the ink where it is *shown* — `VectorFloatPart.poses`, and the lasso arm's reason.
        let ink = MoveBoxInk(of: Self.posed(carried, by: poses))
        guard let bounds = ink.bounds() else {
            return nil
        }
        let part = VectorFloatPart(layerID: target.layerID, celID: target.celID,
                                   insideIDs: lift.insideIDs, liftedInside: lifted, poses: poses,
                                   elementsBeforeLift: elementsBeforeLift,
                                   sourceVersion: vector.contentVersion, mayDiverge: lift.mayDiverge,
                                   displayed: target.displayed)
        return Self.float(parts: [part], ink: ink, bounds: bounds,
                          selectionBeforeLift: selectionBeforeLift)
    }

    private func beginVectorFloat(target: (layerID: UUID, celID: UUID, vector: VectorCanvas,
                                           poses: [UUID: PoseMap], displayed: DisplayedCel),
                                  lift: (elements: [VectorElement], insideIDs: Set<UUID>,
                                         mayDiverge: Bool)) -> Bool {
        guard let float = preparedVectorFloat(target: target, lift: lift,
                                               elementsBeforeLift: target.vector.elements,
                                               selectionBeforeLift: nil) else { return false }
        publishVectorFloat(float, in: target.vector)
        return true
    }

    /// A held drawing keeps its box through a scrub. Finish the accepted edit, then measure these
    /// same IDs at the incoming source time; re-running lasso membership would select different ink.
    func retargetVectorFloat(to shown: DisplayedCel) {
        guard let float = vectorFloat, float.folder == nil, !float.spansLayers, float.parts.count == 1 else { return }
        let part = float.parts[0]
        guard let vector = vectorCanvas(of: part), vector.contentVersion == part.sourceVersion
        else { return cancelVectorFloat() }
        let heldSelection = selection
        if float.nudges > 0 { commitVectorFloatIfNeeded() }
        guard let at = celIndices(forCel: part.celID, inLayer: part.layerID),
              at.layer == currentLayerIndex else {
            if float.nudges == 0 { cancelVectorFloat() }
            return
        }
        // Array positions may have changed since lift. Only the stable IDs identify its source.
        let displayed = DisplayedCel(index: at.cel, frame: shown.frame, inheritedPose: shown.inheritedPose)
        guard let target = vectorMoveTarget(displayed: displayed),
              part.insideIDs.isSubset(of: Set(target.vector.elements.map(\.id))),
              let lift = target.vector.lift(elementIDs: part.insideIDs),
              var prepared = preparedVectorFloat(target: target, lift: lift,
                  elementsBeforeLift: float.nudges == 0 ? part.elementsBeforeLift : target.vector.elements,
                  selectionBeforeLift: float.nudges == 0 ? float.selectionBeforeLift : heldSelection)
        else {
            if float.nudges == 0 { cancelVectorFloat() }
            return
        }
        prepared.frame.boxAngle = float.frame.boxAngle
        // A ready replacement must retire the old bitmap even when no geometry was authored.
        // Keep its exact shown picture alive until the view admits the new hole and isolated ink.
        if float.nudges == 0 { onLivePictureWillLand?(.vectorFloat(float)) }
        publishVectorFloat(prepared, in: target.vector)
        selection = heldSelection
    }

    /// Suppression is the lift's invalidation, so the optimistic content version is taken after it.
    /// Preparation has already measured the complete piece and cannot leave a partial suppression.
    private func publishVectorFloat(_ prepared: VectorFloat, in vector: VectorCanvas) {
        var float = prepared
        vector.suppressedElementIDs = float.parts[0].insideIDs
        float.parts[0].sourceVersion = vector.contentVersion
        vectorFloat = float
        celContentChangedOutsideStroke(layerID: float.parts[0].layerID, celID: float.parts[0].celID)
        refreshUndoRedoState()
    }

    /// Settles a float that was lifted from `layerID` (and, when given, `celID`) — for the structural
    /// edits that are about to **replace or destroy the canvas it came from**.
    ///
    /// `commitVectorFloatIfNeeded` clears the suppression through `vectorCanvas(of:)`, which
    /// resolves by id; once the layer has been removed or its `vector` set to nil there is nothing
    /// left to resolve, and the suppression is stranded on a canvas the undo stack still holds a
    /// reference to (`captureStructure` snapshots `layers`, and a `VectorCanvas` is a reference
    /// type). So the settle has to happen *before* the edit, not after — which is why
    /// `rasterizeLayer` calls this above its own `withStructureUndo` scope.
    ///
    /// Gated on the float's own layer rather than unconditional: an edit to some other layer leaves
    /// this one's canvas alone, and a float the artist is still holding should not be settled by it.
    func commitVectorFloatIfLifted(fromLayer layerID: UUID, cel celID: UUID? = nil) {
        guard let float = vectorFloat, float.carries(layerID: layerID, celID: celID) else { return }
        commitVectorFloatIfNeeded()
    }

    // MARK: One nudge

    /// Re-arms the latch at the start of a drag. A no-op on an ordinary float, whose latch never
    /// dropped; on a `mayDiverge` one it re-suppresses and says which box transform the bitmap the
    /// view is about to render corresponds to.
    func beginVectorFloatDrag() {
        guard var float = vectorFloat, !float.wantsLatch else { return }
        float.wantsLatch = true
        float.latchedFrameTransform = float.frame.transform
        float.latchedAspect = float.frame.aspect
        float.latchedStretchAxis = float.frame.stretchAxis
        float.latchedDistort = float.distort
        for index in float.parts.indices where float.parts[index].isShown {
            guard let vector = vectorCanvas(of: float.parts[index]) else { continue }
            vector.suppressedElementIDs = float.parts[index].insideIDs
            float.parts[index].sourceVersion = vector.contentVersion
        }
        vectorFloat = float
    }

    /// One gesture's worth of movement, written into the model as **one** undo step.
    ///
    /// The box lifts at its geometry's pivot with unit scale and zero rotation, so a zero-delta
    /// nudge is identity. Real per-element poses are conjugated through `restDelta`.
    /// `aspect` defaults to the one the float already carries, so a Uniform drag, the rotate knob and
    /// the move band all leave a Freeform stretch alone — the owner's *"a Freeform stretch survives a
    /// switch to Uniform: 3:1 stays 3:1 and scales from there"* (2026-08-26), which falls out of the
    /// default rather than needing a rule.
    /// `stretchAxis` defaults the same way and for the same reason: a Uniform drag, both knobs and the
    /// move band leave a Freeform stretch — its shape *and* the axis it was made about — exactly where
    /// the last stretch put it.
    /// `distort` defaults the same way `aspect` and `stretchAxis` do and for the same reason: a
    /// Uniform drag, both knobs and the move band leave a pulled corner exactly where the last
    /// Distort put it, so the residue composes with everything rather than being discarded by the
    /// next gesture. Passing `.some(nil)` is how Reset clears it.
    func nudgeVectorFloat(to transform: LayerTransform, aspect: CGFloat? = nil,
                          stretchAxis: CGFloat? = nil, distort: BoxDistort?? = nil) {
        applyToVectorFloat(transform: transform,
                           aspect: aspect ?? vectorFloat?.frame.aspect ?? 1,
                           stretchAxis: stretchAxis ?? vectorFloat?.frame.stretchAxis ?? 0,
                           distort: distort ?? vectorFloat?.distort,
                           mirror: vectorFloat?.mirror ?? .identity)
    }

    /// Maps mirror → placement → box coordinates → projective residue → canvas coordinates.
    /// Nil for no Distort, or for a box without an inverse; callers refuse an invalid nudge.
    static func distortMap(_ distort: BoxDistort?, transform: LayerTransform, aspect: CGFloat,
                           stretchAxis: CGFloat, placement: CGAffineTransform,
                           mirror: CGAffineTransform) -> Homography? {
        guard let distort else { return nil }
        let box = ObjectTransformFrame.distortFrame(distort, transform: transform, aspect: aspect,
                                                    stretchAxis: stretchAxis)
        guard let boxToCanvas = box.boxToCanvas,
              abs(boxToCanvas.a * boxToCanvas.d - boxToCanvas.b * boxToCanvas.c) > .ulpOfOne,
              let residue = box.distortResidue else { return nil }
        let toBox = boxToCanvas.inverted()
        return Homography(boxToCanvas)
            * residue
            * Homography(mirror.concatenating(placement).concatenating(toBox))
    }

    /// **Where a float's picture lands on the canvas, as one map** — the box's affine placement with
    /// whatever projective residue the artist has pulled into it, and the value both the live preview
    /// and its marching ants measure their delta against.
    ///
    /// One accessor rather than two for `FloatingPiece.homography`'s reason: *"the preview and the
    /// bake agree"* is otherwise a promise instead of a fact. Affine to the bit when nothing is
    /// distorted — `distortMap` answers nil and this is `Homography(placement)`, whose `g` and `h`
    /// are exact zeros — so an undistorted float's preview is the matrix it always was.
    static func floatPictureMap(of float: VectorFloat, transform: LayerTransform, aspect: CGFloat,
                                stretchAxis: CGFloat, distort: BoxDistort?) -> Homography {
        let placement = VectorCanvas.affine(from: transform, aspect: aspect,
                                            stretchAxis: stretchAxis, pivot: float.pivot)
        // The mirror is deliberately absent: it is folded into the geometry the bitmap was rendered
        // from, and the latch is dropped whenever it changes, so it is a constant factor in both
        // halves of every delta this feeds and cancels.
        return distortMap(distort, transform: transform, aspect: aspect, stretchAxis: stretchAxis,
                          placement: placement, mirror: .identity)
            ?? Homography(placement)
    }

    /// A live stream surface is a child of the latched float bitmap. After a nudge, the vector
    /// elements already contain the written pose, so put the stream back into the bitmap's latched
    /// coordinates before that parent applies its base-to-current transform. This is the same
    /// written/shown transport used by the InPlace compositor, with the latched picture as the
    /// destination because the child rides the float view.
    func latchedStreamSurfacePoses(for part: VectorFloatPart) -> [UUID: PoseMap]? {
        guard let float = vectorFloat, float.wantsLatch,
              let currentPart = float.parts.first(where: {
                  $0.layerID == part.layerID && $0.celID == part.celID && $0.insideIDs == part.insideIDs
              }) else { return nil }
        guard float.frame.transform != float.latchedFrameTransform
                || float.frame.aspect != float.latchedAspect
                || float.frame.stretchAxis != float.latchedStretchAxis
                || float.distort != float.latchedDistort else { return currentPart.poses }
        let written = Self.floatPictureMap(of: float, transform: float.frame.transform,
                                           aspect: float.frame.aspect, stretchAxis: float.frame.stretchAxis,
                                           distort: float.distort)
        guard let inverseWritten = written.inverse else { return nil }
        let latched = Self.floatPictureMap(of: float, transform: float.latchedFrameTransform,
                                           aspect: float.latchedAspect,
                                           stretchAxis: float.latchedStretchAxis,
                                           distort: float.latchedDistort)
        let returnToLatch = PoseMap(latched * inverseWritten)
        var poses = currentPart.poses
        for id in currentPart.insideIDs {
            poses[id] = (currentPart.poses[id] ?? .identity).concatenating(returnToLatch)
        }
        return poses
    }

    /// **Turns the handle box alone and leaves the drawing exactly where it is** — the yellow knob
    /// off the bottom edge, LASSO_MOVE.md §5.19–21 and TODO item (20).
    ///
    /// What the artist gets: they re-lift ink they previously rotated, land the straight box
    /// `localBounds(of:)` measures around tilted content, and turn it by hand until it hugs. The
    /// owner ruled the box must not tilt by *itself* (§5.19, *"leave it straight up and down. Thats
    /// what the orange rotate node is for, rotating the box only"*) and then approved the knob they
    /// had just named, because it did not exist.
    ///
    /// **Three things it deliberately does not do, and each is the ruling rather than an omission.**
    ///
    ///   * *It records no undo step* — §5.21, a stated exception to §5.5's "one turn of a knob is one
    ///     step". Turning the box moves no ink, so there is nothing to give back; and if it were the
    ///     first thing after lifting a lassoed piece, its step would be the one carrying the
    ///     pre-split display list (§5.8), so one press of Undo would rejoin the cut stroke and
    ///     dismiss the whole float. Free, like zooming, and un-turned the way a zoom is un-zoomed.
    ///   * *It does not go through `applyToVectorFloat`.* That function is the one place a Move
    ///     writes geometry, and everything it touches — `localDelta`, `canvasDelta`, the elements,
    ///     the selection, the undo record — would be wrong here, starting with the undo record. This
    ///     writes one field on the float and nothing else.
    ///   * *It does not touch `vector`.* No `bumpVersion`, no `celContentChangedOutsideStroke`, no
    ///     `sourceVersion` update: the document did not change, and saying it did would mark a cel
    ///     dirty and re-render a layer over a change to a handle.
    ///
    /// Assigning `vectorFloat` is what redraws the box: it is `@Published`, so the SwiftUI pass that
    /// follows rebuilds the overlay from `frame.boxAngle` through `CanvasView.Coordinator.pose(of:)`.
    func turnVectorFloatBox(to boxAngle: CGFloat) {
        guard vectorFloat != nil else { return }
        vectorFloat?.frame.boxAngle = boxAngle
    }

    /// **The nudge, generalised over the one thing the box cannot express.** A drag of a grip calls it
    /// through `nudgeVectorFloat(to:)` with the mirror unchanged; the Move bar's Mirror buttons call
    /// it with the box unchanged and a new reflection. Rotate 45°/90° and Reset are ordinary
    /// transform changes and go through the first door.
    ///
    /// One call is one undo step either way, which is LASSO_MOVE.md §5.2's "one step per nudge"
    /// applied to a button press: a tap of Mirror is one thing the artist did and costs one press of
    /// Undo to take back, exactly as a drag does.
    ///
    /// **`aspect` is the third thing the box cannot express**, and it arrives here rather than through
    /// `frame.transform` for the same reason `mirror` does: `LayerTransform` holds one scale. Unlike
    /// the mirror it is *not* folded in front of the map — it belongs to the box's own axes, so it
    /// rides inside `VectorCanvas.affine(from:aspect:pivot:)` where the box's rotation carries it.
    ///
    /// **`stretchAxis` is the fourth**, and it is the one that makes the map general rather than a
    /// stretch in the box's own axes — LASSO_MOVE.md §5.20, Move stage 3b phase 2. It travels with
    /// `aspect` everywhere: the two are one value in three pieces (`scale` is the third), and a path
    /// that carried one without the other would stretch a piece by the right amount along the wrong
    /// axis. `VectorCanvas.affine(from:aspect:stretchAxis:pivot:)` is where they are put back
    /// together.
    /// **`distort` is the fifth**, and it is the one the box cannot express even in principle — see
    /// `VectorFloat.distort`. It arrives here rather than through `frame.transform` for the reason the
    /// other two do, and it composes *inside* the mirror and *outside* nothing: the map a nudge builds
    /// is `B · residue · B⁻¹ · A · mirror` read right to left, where `B` is the box as
    /// drawn. No default, unlike the two above: an arm that silently dropped it would flatten the
    /// artist's keystone on the next Rotate 45°, and there is exactly one way to find that out at
    /// compile time.
    func applyToVectorFloat(transform: LayerTransform, aspect: CGFloat = 1,
                            stretchAxis: CGFloat = 0,
                            distort: BoxDistort?,
                            mirror: CGAffineTransform) {
        guard var float = vectorFloat else { return }
        // Every part's canvas, resolved by id, and every part's version checked *before* any is
        // written: a document that moved under one part has moved under the float.
        var canvases: [VectorCanvas] = []
        for part in float.parts {
            guard let vector = vectorCanvas(of: part), vector.contentVersion == part.sourceVersion
            else { return cancelVectorFloat() }
            canvases.append(vector)
        }

        // The reflection rides in front of the box's own map, so the piece is mirrored in its own
        // local frame *before* the box's rotation carries it — which is what makes the mirror axis
        // turn with the piece, the same way the raster piece's `flipH` sits inside its
        // `affineTransform` ahead of `rotated(by:)`.
        //
        // **`frame.boxAngle` is deliberately absent from this expression**, and it is the one place
        // where its absence is load-bearing rather than merely tidy. The box angle is chrome
        // (LASSO_MOVE.md §5.19–21): adding it here would move the ink on the gesture after
        // the yellow knob was touched.
        // `LassoMoveLogicTests.testANonZeroBoxAngleChangesNoSampleAndNoPixel` is the tripwire.
        //
        // **`stretchAxis` is here and is not the same field**, which is the distinction phase 2 rests
        // on: the box angle is where the box is *now*, and the stretch axis is where the box was when
        // a stretch was made. Only the second belongs in a map, and reading the first would make a
        // turn of the yellow knob re-aim a stretch the artist had already committed — with no undo
        // step to give it back, since §5.21 keeps a box turn off the stack.
        let placement = VectorCanvas.affine(from: transform, aspect: aspect,
                                            stretchAxis: stretchAxis, pivot: float.pivot)
        var swaps: [VectorFloatSwap] = []
        for (part, vector) in zip(float.parts, canvases) {
            let localDelta = mirror.concatenating(placement)
            // **The projective factor, or nil for every gesture that is not a Distort — which is
            // every gesture in every document until a corner is pulled.** Nil takes the branch below
            // bit for bit, so a Move, a scale, a turn, a Freeform and a Mirror are exactly the
            // documents they were.
            let projected = Self.distortMap(distort, transform: transform, aspect: aspect,
                                            stretchAxis: stretchAxis, placement: placement,
                                            mirror: mirror)
            // A quad the drag cannot produce but a decoded or composed pose could — a collapsed box,
            // a pose with no inverse. Refusing the whole nudge beats writing geometry through a map
            // that has no meaning; the artist sees the piece not move and can drag again, which is
            // the answer `ObjectTransformDrag` gives for the same class of failure.
            if distort != nil, projected == nil { return }
            let oldElements = vector.elements
            let newElements = oldElements.map { element in
                Self.nudged(element, in: part, localDelta: localDelta, projected: projected,
                            isStretched: aspect != 1 || !part.poses.isEmpty,
                            keepsStrokeWidth: keepsStrokeWidthOnMove,
                            preservesPrecision: preserveMovePrecision)
            }
            swaps.append(VectorFloatSwap(vector: vector, part: part,
                                         oldElements: oldElements, newElements: newElements))
        }
        let oldSelection = selection
        let newSelection = Self.moving(float.selectionBeforeLift,
                                       by: Self.canvasDelta(of: float, at: transform,
                                                            aspect: aspect, stretchAxis: stretchAxis,
                                                            mirror: mirror))
        let oldFrameTransform = float.frame.transform
        let oldAspect = float.frame.aspect
        let oldStretchAxis = float.frame.stretchAxis
        let oldMirror = float.mirror
        let oldDistort = float.distort

        // **A same-id rewrite, declared as one** — TODO (41)'s last box, and the nudge is the case
        // that turns out to cost nothing. Every element the float carries is suppressed while its
        // latch is armed, so each canvas's own picture is of everything *else*, and moving the
        // suppressed geometry changes no pixel of it: the seam declares a null region and every memo
        // stands. `bumpVersion()` here was a whole-cel walk per nudge to produce the picture the
        // canvas already had. When the latch is dropped below, un-suppressing is the `.everything`
        // that draws the moved ink, once, and a nudge made with the latch already down is bounded by
        // where each piece was and where it went.
        for swap in swaps {
            swap.vector.restoreElements(swap.newElements, changedInk: nil, rewriting: swap.part.insideIDs)
        }
        float.frame.transform = transform
        float.frame.aspect = aspect
        float.frame.stretchAxis = stretchAxis
        float.distort = distort
        float.mirror = mirror
        float.nudges += 1
        // A float whose bitmap is only an approximation of the composite shows the truth between
        // gestures: the latch drops, the layer re-renders whole, and the next drag re-arms it.
        //
        // **A changed mirror drops it for a different reason, and needs the same treatment.** The
        // latched bitmap is a render of the piece *unmirrored*, and the transform it is shown under is
        // built from `frame.transform` alone — there is nowhere in that pipeline for a reflection to
        // go. Dropping the latch hands the display back to the layer's own render, which reads the
        // geometry this function has just mirrored, so what the artist sees is the truth; the next
        // drag re-arms the latch against it through `beginVectorFloatDrag`.
        //
        // **A changed aspect drops it for a third reason, and it is the sharpest of the three.** The
        // latched bitmap is *ink*, so a non-uniform Core Animation transform stretches the ink with
        // the path — a 3:1 pull turns a 10 pt line into a 30 pt one across the stretch and leaves it
        // 10 pt along it. The bake does the opposite by ruling (the dab stays round at
        // `sqrt(|det|)`× its size), so the preview and the document genuinely disagree while the
        // finger is down. Dropping the latch is what bounds that: at every gesture end the layer
        // re-renders from the real geometry and the artist sees the truth, and the next drag's
        // preview is measured from *that* render — so the approximation is one gesture's worth of
        // stretch and never accumulates. Making the preview exact instead means the deforming-ink
        // renderer path, which is the toggle's half of the work and not this stage's.
        // **A changed stretch axis drops it for the aspect's reason, restated.** The two are one
        // value: the bitmap carries a stretch along one axis and the map now wants it along another,
        // and neither the amount nor the direction can be corrected for in a bitmap of ink.
        // **A changed distort drops it for the aspect's reason, at its sharpest.** The latched bitmap
        // is ink under a `CATransform3D`, so a projective preview foreshortens the *dab* — squashing
        // a round stamp into an ellipse — where the bake keeps it round at `localScale` per dab. The
        // two genuinely disagree while the finger is down; dropping the latch at every gesture end
        // hands the display back to the layer's own render of the real geometry, so the error is one
        // gesture's worth and never accumulates.
        // **And a changed scale drops it while Keep Stroke Width is on** (TODO (75)), for the aspect's
        // reason: the latched bitmap is ink and scales with the box, where the bake has just kept
        // every stroke's width. The two disagree for exactly the length of the gesture and agree again
        // at every gesture end.
        if float.mayDiverge || mirror != oldMirror || aspect != oldAspect
            || stretchAxis != oldStretchAxis || distort != oldDistort
            || (keepsStrokeWidthOnMove && transform.scale != oldFrameTransform.scale) {
            float.wantsLatch = false
            for vector in canvases { vector.suppressedElementIDs = [] }
        }
        for index in float.parts.indices {
            float.parts[index].sourceVersion = canvases[index].contentVersion
        }
        vectorFloat = float
        selection = newSelection

        // Each raster part's cel becomes its picture at the box's new place, off main (TODO 15).
        let rasterOldMap = VectorFloat.rasterPieceMap(of: float, transform: oldFrameTransform, aspect: oldAspect,
                                               stretchAxis: oldStretchAxis, distort: oldDistort, mirror: oldMirror)
        let rasterNewMap = VectorFloat.rasterPieceMap(of: float, transform: transform, aspect: aspect,
                                               stretchAxis: stretchAxis, distort: distort, mirror: mirror)
        for part in float.rasterParts { requestRasterMoveLanding(part, at: rasterNewMap) }

        registerVectorFloatNudgeUndo(swaps: swaps,
                                     rasterParts: float.rasterParts,
                                     oldRasterMap: rasterOldMap, newRasterMap: rasterNewMap,
                                     oldSelection: oldSelection, newSelection: newSelection,
                                     oldFrameTransform: oldFrameTransform, newFrameTransform: transform,
                                     oldAspect: oldAspect, newAspect: aspect,
                                     oldStretchAxis: oldStretchAxis, newStretchAxis: stretchAxis,
                                     oldDistort: oldDistort, newDistort: distort,
                                     oldMirror: oldMirror, newMirror: mirror,
                                     // The first nudge carries the split, so undoing it gives back the
                                     // unsplit stroke and dismisses the float.
                                     endsFloat: float.nudges == 1)
        for part in float.parts {
            celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID)
        }
    }

    /// **The nudge's `PointWarp` arm** — Puppet's bend written into the float as one more nudge-shaped
    /// step (PUPPET_WARP.md §3.8): every part's carried elements as the bend left them in *shown* space
    /// (`VectorWarp.mapping`, which carries each through its pose and back), from where the last nudge
    /// left them. The box does not move, so the frame, aspect, distort and mirror are the step's on both
    /// sides; Undo gives back the unbent elements exactly where that nudge put them, and the first step
    /// after a lift carries the split as every first nudge does.
    ///
    /// **Main maps nothing** (SCHEDULER.md rule 2): `commit` holds each changed cel's list as written and the lift
    /// rebased on the bend, both made on Puppet's lane (`PuppetWarpWork.Commit`). They are written only onto the
    /// lists they were mapped from — each part's `contentVersion` is still `versions[celID]` — else the float is
    /// cancelled, as a document that moved under it always cancels it.
    ///
    /// Points move and nothing else does: ids, order, colour, brush and `VectorStroke.size` are kept,
    /// and Keep Full Precision marks what it wrote, as every nudge does. A warp that moves no point
    /// records nothing. Returns whether a step was recorded.
    ///
    /// `outline` is the selection's path as the warp carried it (Puppet's `LatticeOutline`): the step
    /// writes it as the selection, as every nudge writes the moved path, and Undo gives the old one back.
    @discardableResult
    func warpVectorFloat(_ commit: PuppetWarpWork.Commit, versions: [UUID: Int], label: HistoryActionLabel,
                         outline: CGPath? = nil) -> Bool {
        guard let float = vectorFloat, !commit.lists.isEmpty else { return false }
        var canvases: [VectorCanvas] = []
        for part in float.parts {
            guard let vector = vectorCanvas(of: part), vector.contentVersion == part.sourceVersion,
                  versions[part.celID].map({ $0 == vector.contentVersion }) ?? true
            else { cancelVectorFloat(); return false }
            canvases.append(vector)
        }
        var swaps: [VectorFloatSwap] = []
        for (part, vector) in zip(float.parts, canvases) where part.isShown {
            guard let newElements = commit.lists[part.celID] else { continue }
            swaps.append(VectorFloatSwap(vector: vector, part: part,
                                         oldElements: vector.elements, newElements: newElements))
        }
        guard !swaps.isEmpty else { return false }
        for swap in swaps {
            swap.vector.restoreElements(swap.newElements, changedInk: nil, rewriting: swap.part.insideIDs)
        }
        var updated = float
        updated.nudges += 1
        // The nudges after this one carry the bend, and the box hugs it: the lift is rebased on it
        // (Q6: the piece stays up in the mode picked, bent).
        let oldLift = float.lift
        let newLift = commit.lift
        if let newLift { updated.restore(newLift) }
        // The latched bitmap is the unbent piece: the layer shows the bent geometry from here on.
        updated.wantsLatch = false
        for vector in canvases { vector.suppressedElementIDs = [] }
        for index in updated.parts.indices {
            updated.parts[index].sourceVersion = canvases[index].contentVersion
        }
        vectorFloat = updated
        let oldSelection = selection
        if var carried = selection, let outline {
            carried.path = outline
            carried.bounds = outline.boundingBoxOfPath
                .intersection(CGRect(origin: .zero, size: canvasSize ?? .zero))
            selection = carried
        }
        let frame = float.frame
        registerVectorFloatNudgeUndo(swaps: swaps,
                                     oldSelection: oldSelection, newSelection: selection,
                                     oldFrameTransform: frame.transform, newFrameTransform: frame.transform,
                                     oldAspect: frame.aspect, newAspect: frame.aspect,
                                     oldStretchAxis: frame.stretchAxis, newStretchAxis: frame.stretchAxis,
                                     oldDistort: float.distort, newDistort: float.distort,
                                     oldMirror: float.mirror, newMirror: float.mirror,
                                     oldLift: newLift.map { _ in oldLift }, newLift: newLift,
                                     endsFloat: updated.nudges == 1, label: label)
        for swap in swaps {
            celContentChangedOutsideStroke(layerID: swap.part.layerID, celID: swap.part.celID)
        }
        return true
    }

    /// **One layer's half of one nudge** — the canvas it is written into, the part that names its
    /// ids, and the two lists the undo step swaps between. `registerVectorFloatNudgeUndo` records one
    /// step over however many of these a nudge produced.
    struct VectorFloatSwap {
        let vector: VectorCanvas
        let part: VectorFloatPart
        let oldElements: [VectorElement]
        let newElements: [VectorElement]
    }

    /// **One element of one part, moved by one nudge** — or handed back untouched when it is not one
    /// the part carries, or one the map cannot carry.
    ///
    /// **Which mapping, decided by the pose and not by the mode.** An unstretched float goes through
    /// the similarity arm bit for bit, so every Uniform move, rotate and mirror is exactly the
    /// document it was before Freeform existed — including `mapping`'s assert, which is the tripwire
    /// that catches a stretch leaking into a path that cannot carry one.
    ///
    /// **The comparison is exact, and every arm has to reduce across it.** `aspect == 1 ± ε` sends
    /// otherwise identical gestures down two different functions, so any arm whose two versions
    /// disagree at `aspect == 1` puts a discontinuity exactly at the boundary — §5.17's whole
    /// argument, one level down. The stroke arm reduces because `sqrt(|det|) == hypot(t.a, t.b)` for
    /// a similarity; the text arm reduces because it takes that same number as its uniform part, so
    /// at `aspect == 1` the residual is nothing and the two write the same box, the same point size
    /// and the same corners.
    ///
    /// **`stretchAxis` is not a second term in this question**, and that is arithmetic rather than an
    /// omission: at `aspect == 1` the map is a similarity *whatever* the stretch axis is, since a
    /// scalar commutes with a rotation. `affine` states that as a branch, so the matrix handed to the
    /// similarity arm at `aspect == 1` is bit-for-bit the one it received before phase 2.
    ///
    /// **A posed float takes the stretch arm whatever its aspect is**, and that is arithmetic rather
    /// than caution. What each element is mapped by is not `localDelta` but its conjugate `P·D·P⁻¹`
    /// (`CanvasManager.restDelta`), and conjugating a similarity by a *stretched* pose is not a
    /// similarity — so routing on `aspect` alone would hand `mapping(_:throughSimilarity:)` a matrix
    /// its shape assert refuses, on a path the artist reaches by scrubbing to an in-between and
    /// dragging. The two arms agree wherever they overlap (the paragraph above is the whole
    /// argument), so a posed float that happens to be un-stretched gets the same document either way.
    /// An unposed one is bit-for-bit untouched, because `poses` is empty. `isStretched` is that
    /// question, answered once per part by the caller.
    private static func nudged(_ element: VectorElement, in part: VectorFloatPart,
                               localDelta: CGAffineTransform, projected: Homography?,
                               isStretched: Bool, keepsStrokeWidth: Bool,
                               preservesPrecision: Bool) -> VectorElement {
        guard let lifted = part.liftedInside[element.id] else { return element }
        // **The projective arm, and it is a different function rather than a wider `t`.** A
        // homography cannot be spelled as a `CGAffineTransform` at all, so the two arms cannot be
        // one call with a wider argument; and the projective one attaches a **rest walk**, which
        // is what gives the ink per-dab width and rotation instead of one scalar for
        // `VectorStroke.size` that KEYFRAMES.md §8 measured as wrong by 15%–315% across a quad.
        // An element kind a homography cannot carry — a placed image, a video — comes back nil
        // and is left where it is; `distortUnavailableReason` refuses the whole float before the
        // artist can reach that, so this is the guard rather than a case anything walks into.
        if let projected {
            let map = Self.restDelta(projected, pose: part.poses[element.id])
            // **`mapping`, not `posing`** — a nudge writes the artist's own geometry, so the
            // keystone lands in `VectorStroke.placement`, which is persisted, rather than in a rest
            // walk, which is a per-frame view and is not. Same three arms, same composition, one
            // fewer memo.
            guard let moved = VectorCanvas.mapping(lifted, through: map.homography) else { return element }
            guard preservesPrecision, case .stroke(let stroke) = moved else { return moved }
            return .stroke(stroke.markedPrecise())
        }
        // **The delta the artist made, expressed in the space this element is stored in.** The
        // box, the finger and the latched bitmap are all in the *posed* space; `vector.elements`
        // is at rest, and the layer's own render poses what it draws — so storing the raw delta
        // would move the piece by `D` and then have the pose move it again.
        //
        // **A keystoned pose makes an affine delta projective, and the arm follows the delta
        // rather than the gesture** — KEYFRAMES.md §8 stage 5b. `P·D·P⁻¹` with `P` a homography is
        // a homography whatever `D` was, so a plain drag on a cel scrubbed to an in-between of a
        // keyed Distort has to be written through the projective mapper; handing it to
        // `throughStretch` would drop the keystone the artist can see. `restDelta` answers a
        // `PoseMap`, so the question is asked of the composition and not of which button is lit.
        let delta = Self.restDelta(localDelta, pose: part.poses[element.id])
        var moved: VectorElement?
        if let affine = delta.affine {
            moved = isStretched ? VectorCanvas.mapping(lifted, throughStretch: affine)
                                : VectorCanvas.mapping(lifted, throughSimilarity: affine)
            // **TODO (75): the width the artist drew, whatever the box did.** Both affine arms
            // multiply `size` by the map's area root (§5.17); with the toggle on it is put back to
            // the *lifted* stroke's, which is the width before any nudge, since every nudge maps
            // `liftedInside` absolutely. A stroke already carrying a keystone is left to the map
            // — see `keepsStrokeWidthOnMove`.
            if keepsStrokeWidth, case .stroke(var stroke) = moved, stroke.placement == nil,
               case .stroke(let drawn) = lifted {
                stroke.size = drawn.size
                moved = .stroke(stroke)
            }
        } else {
            moved = VectorCanvas.mapping(lifted, through: delta.homography)
        }
        guard let moved else { return element }
        // **TODO item (14): the Move marks what it wrote, here and nowhere else.** This is the
        // one function a vector Move writes geometry from — both arms lift into the same float
        // and every nudge, Rotate press, Mirror and Reset comes back through it — so one line
        // covers a lassoed piece and a whole cel alike.
        //
        // **At the nudge rather than at the bake, and that is the load-bearing half.**
        // `commitVectorFloatIfNeeded` records nothing ("every nudge is already on the stack"), so
        // a flag set there would be a change to the saved document that no undo step carries: the
        // artist presses Undo, gets their geometry back, and keeps a stroke that still writes
        // nine bytes a sample. Set here it rides in `newElements`, which the step already swaps
        // whole — so undo returns the flag with the geometry it belongs to, and turning the
        // toggle off after the fact leaves the strokes it already applies to alone, which is what
        // the Actions bake is for.
        guard preservesPrecision, case .stroke(let stroke) = moved else { return moved }
        return .stroke(stroke.markedPrecise())
    }

    // MARK: The Move bar's Duplicate and Clear

    /// **Stamps the lassoed piece where it is now and keeps it up** (owner, Dec 14): a copy of what the box
    /// carries goes into each part's list just under it, as one undo step shaped like a nudge, so the box,
    /// the next drag and the next Duplicate carry on from the same piece. Undo takes back that copy alone —
    /// or, when nothing had moved the piece yet, the lift with it, as the first nudge's Undo does.
    func stampVectorFloat() {
        guard var float = vectorFloat else { return }
        var canvases: [VectorCanvas] = []
        for part in float.parts {
            guard let vector = vectorCanvas(of: part), vector.contentVersion == part.sourceVersion
            else { return cancelVectorFloat() }
            canvases.append(vector)
        }
        let oldLift = float.lift
        var swaps: [VectorFloatSwap] = []
        for (index, vector) in canvases.enumerated() {
            let part = float.parts[index]
            let oldElements = vector.elements
            let newElements = Self.stamping(part.insideIDs, in: oldElements)
            swaps.append(VectorFloatSwap(vector: vector, part: part,
                                         oldElements: oldElements, newElements: newElements))
            float.parts[index].elementsBeforeLift = VectorElementsDelta(from: oldElements, to: newElements)
                .applied(.redo, to: part.elementsBeforeLift)
            vector.restoreElements(newElements, changedInk: nil)
            float.parts[index].sourceVersion = vector.contentVersion
        }
        float.nudges += 1
        vectorFloat = float
        let frame = float.frame.transform, aspect = float.frame.aspect, axis = float.frame.stretchAxis
        registerVectorFloatNudgeUndo(swaps: swaps,
                                     oldSelection: selection, newSelection: selection,
                                     oldFrameTransform: frame, newFrameTransform: frame,
                                     oldAspect: aspect, newAspect: aspect,
                                     oldStretchAxis: axis, newStretchAxis: axis,
                                     oldDistort: float.distort, newDistort: float.distort,
                                     oldMirror: float.mirror, newMirror: float.mirror,
                                     oldLift: oldLift, newLift: float.lift,
                                     endsFloat: float.nudges == 1, label: .duplicatePiece)
        for part in float.parts { celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID) }
        refreshUndoRedoState()
    }

    /// `elements` with a fresh-id copy of each run of `ids` just before that run — under the piece in z,
    /// which is where a stamp of it belongs.
    static func stamping(_ ids: Set<UUID>, in elements: [VectorElement]) -> [VectorElement] {
        var result: [VectorElement] = []
        var run: [VectorElement] = []
        func closeRun() {
            result += run.map { $0.reidentified() }
            result += run
            run = []
        }
        for element in elements {
            if ids.contains(element.id) { run.append(element) }
            else { closeRun(); result.append(element) }
        }
        closeRun()
        return result
    }

    /// **The Select bar's Clear, on the lassoed piece the box holds**: what the box carries is deleted
    /// from every cel it came off and the box comes down, as one undo step — with nothing moved yet, that
    /// step's Undo gives back the uncut drawing.
    func clearVectorFloat() {
        guard let float = vectorFloat else { return }
        var canvases: [VectorCanvas] = []
        for part in float.parts {
            guard let vector = vectorCanvas(of: part), vector.contentVersion == part.sourceVersion
            else { return cancelVectorFloat() }
            canvases.append(vector)
        }
        withCompoundUndo(label: .clearSelection) {
            for (part, vector) in zip(float.parts, canvases) {
                let old = float.nudges == 0 ? part.elementsBeforeLift : vector.elements
                let kept = vector.elements.filter { !part.insideIDs.contains($0.id) }
                vector.suppressedElementIDs = []
                vector.restoreElements(kept, changedInk: nil)
                registerVectorElementsUndo(vectorCanvas: vector, oldElements: old, newElements: kept,
                                           layerID: part.layerID, celID: part.celID, label: .clearSelection,
                                           swap: .addsAndRemoves(ink: nil))
            }
            for part in float.rasterParts { clearRasterPart(part, of: float) }
        }
        vectorFloat = nil
        selection = nil
        for part in float.parts { celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID) }
        refreshUndoRedoState()
    }

    /// A spanning Move's pixel layer under Clear: the cel keeps the hole. Undo puts the piece back where
    /// the box held it.
    private func clearRasterPart(_ part: RasterFloatPart, of float: VectorFloat) {
        let map = VectorFloat.rasterPieceMap(of: float, transform: float.frame.transform, aspect: float.frame.aspect,
                                             stretchAxis: float.frame.stretchAxis, distort: float.distort,
                                             mirror: float.mirror)
        let moved = float.nudges > 0
        let holed = RasterLayerTexture(size: part.rasterBeforeLift.size, source: part.remainder,
                                       strokeCount: max(part.rasterBeforeLift.strokeCount, 1),
                                       residency: part.rasterBeforeLift.residency)
        let clear: () -> Void = { [weak self] in
            guard let self else { return }
            self.restoreRasterBeforeLift(part)
            guard let at = self.celIndices(forCel: part.celID, inLayer: part.layerID) else { return }
            self.layers[at.layer].cels[at.cel].raster = holed
            self.layers[at.layer].cels[at.cel].bakedImage = nil
            self.celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID)
        }
        clear()
        let canvasBytes = canvasSize.map { Int($0.width) * Int($0.height) * 4 } ?? 0
        recordUndo(label: .clearSelection, cost: canvasBytes, undo: { [weak self] in
            if moved { self?.requestRasterMoveLanding(part, at: map) }
            else { self?.restoreRasterBeforeLift(part) }
        }, redo: clear)
    }

    // MARK: Settling

    /// Bakes the float: the geometry is already where it belongs, so all this owes is un-suppressing
    /// it, clearing the marching ants (§5.6 — **at bake, not at lift**) and dropping the float.
    ///
    /// Records nothing: every nudge is already on the stack.
    @discardableResult
    func commitVectorFloatIfNeeded() -> Bool {
        // A bend on screen is written first, as its one step, by every door that puts the piece down.
        landPuppetNow()
        guard let float = vectorFloat else { return false }
        for part in float.parts {
            guard let vector = vectorCanvas(of: part) else { continue }
            vector.suppressedElementIDs = []
            celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID)
        }
        // KEYFRAMES.md §2.5's write-at-commit: end this accepted edit before taking down its box or
        // preparing the same selected IDs at a different shown time. A nudge writes no key; the
        // existing baseline/seed/key writer decides what this completed edit owes, once.
        //
        // Everything about routing lives in `commitTransformPose`; a document with no keyframes in it
        // takes the `.storedValue` arm, which does nothing at all, so the ordinary Move is byte-for-byte
        // what it was.
        commitPoseFromFloat(float)
        // Keep the displayed latch alive until the view has retained its already-shown picture.
        // Cancel and history undo never enter this successful landing seam.
        onLivePictureWillLand?(.vectorFloat(float))
        vectorFloat = nil
        selection = nil
        // Each raster cel shows its own picture again (or keeps hole + piece while its landing is
        // pending): the host has to be told, since the cel itself may not change at this moment.
        for part in float.rasterParts { celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID) }
        refreshUndoRedoState()
        return true
    }

    /// The committed float, read as a pose — once per part, since each part's ink is its own cel's
    /// and a pose channel belongs to a cel. Nil-safe on every field it needs, because the arms below
    /// it treat "no answer" as "this was an ordinary Move".
    ///
    /// **A folder's All Frames Move writes no keys, on any cel** (TODO (135)). A key is a pose *at a
    /// frame*, and routing one at the playhead would make the cel under it an edit to one frame of an
    /// animation while its neighbours are shifted whole — the artist asked for every frame to move,
    /// not for one to be keyed. So this Move is geometry throughout, which is also what keeps "the
    /// same map on every cel" true of the cel it was lifted at.
    private func commitPoseFromFloat(_ float: VectorFloat) {
        guard float.nudges > 0, float.folder?.scope != .allFrames else { return }
        // The same expression `applyToVectorFloat` builds, at the pose the box finished on — so the
        // key holds exactly the map the geometry was baked through and the two cannot disagree.
        //
        // **Including its projective factor, which is KEYFRAMES.md §8 stage 5b's writer half.** Until
        // this line the commit rebuilt the *affine* half alone, so a Distort committed on a keyframed
        // cel keyed the drag's translation and rotation and silently dropped the keystone the artist
        // had just pulled — the `.key` arm then took the bake back and left a drawing with no
        // keystone anywhere. `liftToNow` makes the identical `distortMap` call `applyToVectorFloat` makes,
        // off the float's own final state, and it answers nil for every gesture that is not a Distort —
        // so an ordinary Move takes the affine map and is bit-for-bit the commit it was.
        let restBox = CGRect(x: float.pivot.x - float.contentSize.width / 2,
                             y: float.pivot.y - float.contentSize.height / 2,
                             width: float.contentSize.width, height: float.contentSize.height)
        let map = Self.liftToNow(of: float)
        for part in float.parts {
            guard let shown = part.displayed else { continue }
            guard !map.isIdentity else { continue }
            // **Ask before creating anything.** The route is a function of the *existing* channel, and
            // on a document with no keyframes it is `.storedValue` — so minting a group here would tag
            // ink and add a registry entry on every ordinary Move ever made. Only once the route says a
            // key is going to be written is a group minted for a partial selection.
            let existing = existingAnimationChannel(forMovedElementIDs: part.insideIDs,
                                                    layerID: part.layerID, celID: part.celID)
            guard transformWrite(layerID: part.layerID, celID: part.celID, channel: existing,
                                 atFrame: shown.frame) != .storedValue else { continue }
            guard let channel = existing ?? mintAnimationChannel(forMovedElementIDs: part.insideIDs,
                                                                layerID: part.layerID,
                                                                celID: part.celID) else { continue }
            // **The delta the artist made is in the space they were looking at, and a key is a map
            // out of rest space — so it is conjugated onto the channel rather than written raw.**
            //
            // `posed(_:through:)` shows a group's members at `rest·G·C` and everything else at
            // `rest·C`, groups first and the cel last. A drag by `D` in the space the artist sees
            // wants `rest·G·C·D`, so the cel channel takes `C·D` and a group takes `G·C·D·C⁻¹`: one
            // expression, `M · O · D · O⁻¹`, for the channel's own current map `M` and the map of
            // whatever is applied *after* it. Both are the identity on a document with no pose
            // channels, so `keyed` is `map` to the bit and every ordinary Move writes exactly what it
            // wrote before.
            //
            // **Passing the conjugate in rather than teaching `commitTransformPose` about it is what
            // keeps the other three arms right for free**: that function inverts this same map to get
            // "where the drawing was" for a held baseline and for a seeded neighbour, and
            // `(M·O·D·O⁻¹)⁻¹` with `M` the identity — which every non-`.key` arm requires, since they
            // are only reached when the channel has no curve — is `O·D⁻¹·O⁻¹`, the pose that puts the
            // piece back.
            let outer = outerPoseMap(layerID: part.layerID, celID: part.celID, channel: channel,
                                     atFrame: shown.frame, inheriting: shown.inheritedPose)
            let current = resolvedPoseMap(layerID: part.layerID, celID: part.celID, channel: channel,
                                          atFrame: shown.frame)
            guard let outerInverse = outer.inverse else { continue }
            let keyed = current.concatenating(outer).concatenating(map).concatenating(outerInverse)
            // The box is measured on the ink as shown; the channel reads its components in the space
            // the ink is stored in, so the box's centre is pulled back through what is applied after it.
            let shownCentre = CGPoint(x: restBox.midX, y: restBox.midY)
            let storedCentre = outerInverse.applied(to: shownCentre) ?? shownCentre
            let channelBox = CGRect(x: storedCentre.x - restBox.width / 2, y: storedCentre.y - restBox.height / 2,
                                    width: restBox.width, height: restBox.height)
            // **The drawing at rest is the lifted ink** — before the lift, or bent once Puppet rebased the lift
            // on its bend (PUPPET_WARP.md §5): a bend is geometry, not a pose, so the `.key` arm keeps it and
            // keys only the box's move.
            let rest = float.liftIsBent ? (vectorCanvas(of: part)?.elements ?? []).map { part.liftedInside[$0.id] ?? $0 }
                                        : part.elementsBeforeLift
            commitTransformPose(layerID: part.layerID, celID: part.celID, channel: channel,
                                restBox: channelBox, map: keyed, restElements: rest,
                                movedIDs: part.insideIDs, atFrame: shown.frame)
        }
    }

    /// Un-does the lift itself, verbatim — the pre-split display list, the loop back on screen, and
    /// nothing on the undo stack.
    ///
    /// Clearing the suppression here rather than leaving it to a later commit is what stops an undo
    /// pressed mid-float leaving committed artwork permanently invisible: it would be in the saved
    /// document, count towards every memory bound, and render nowhere.
    /// `cancelInteractiveText` makes the identical argument for a text session.
    func cancelVectorFloat() {
        guard let float = vectorFloat else { return }
        vectorFloat = nil
        selection = float.selectionBeforeLift
        for part in float.rasterParts {
            if float.nudges > 0 || rasterMoveLandingsPending[part.celID] != nil { restoreRasterBeforeLift(part) }
            else { celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID) }
        }
        for part in float.parts {
            guard let vector = vectorCanvas(of: part) else { continue }
            vector.suppressedElementIDs = []
            vector.elements = part.elementsBeforeLift
            vector.bumpVersion()
            celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID)
        }
        refreshUndoRedoState()
    }

    /// A failed latch cannot leave the source suppressed. A new lift has no authored movement to
    /// keep; a relatch must preserve the nudges already committed to geometry and undo history.
    func refuseVectorFloatPresentation() {
        guard let float = vectorFloat else { return }
        if float.nudges == 0 { cancelVectorFloat() }
        else { commitVectorFloatIfNeeded() }
    }

    /// A history press with a float open.
    ///
    /// **Zero nudges is the only case that needs anything.** The split happened and nothing else did,
    /// it carries no step of its own, so it is un-happened rather than stepped back from — leaving it
    /// would be a document change the artist never made. (`undo()` spends the press on exactly this;
    /// this is the arm that catches a `redo()` in the same state.)
    ///
    /// **A float with nudges behind it is deliberately left standing**, unlike the fill's and the
    /// shape's. Their gesture state is off the undo stack, so they have to be committed before there
    /// is a step to revert; every nudge here is *already* a step, and reverting one moves real
    /// geometry that the artist is still holding. The box follows it back and they can carry on
    /// dragging — which is what "four presses for four nudges" means in the hand.
    func finalizeVectorFloatForHistoryAction() {
        guard let float = vectorFloat, float.nudges == 0 else { return }
        cancelVectorFloat()
    }

    // MARK: - Geometry the view layer needs

    /// The canvas-space affine that carries the float's content from where it was lifted to where the
    /// box is at `transform` — what the ants are moved by, and what the latched bitmap is shown
    /// through.
    /// `mirror` defaults to the one the float is currently carrying; `applyToVectorFloat` passes the
    /// value it is about to write, since the ants have to arrive with the ink rather than a press
    /// behind it.
    /// `aspect` likewise defaults to the float's own, so the ants stretch with the piece under
    /// Freeform: a selection outline is a `CGPath` and carries a non-uniform affine exactly.
    static func canvasDelta(of float: VectorFloat, at transform: LayerTransform,
                            aspect: CGFloat? = nil,
                            stretchAxis: CGFloat? = nil,
                            mirror: CGAffineTransform? = nil) -> CGAffineTransform {
        // The reflection precedes placement, exactly as `applyToVectorFloat` writes the geometry.
        (mirror ?? float.mirror)
            .concatenating(VectorCanvas.affine(from: transform, aspect: aspect ?? float.frame.aspect,
                                               stretchAxis: stretchAxis ?? float.frame.stretchAxis,
                                               pivot: float.pivot))
    }

    /// `selection` moved by a canvas-space affine — one transform on the path, which is all §5.6's
    /// travelling marching ants are.
    static func moving(_ selection: Selection?, by delta: CGAffineTransform) -> Selection? {
        guard var moved = selection else { return nil }
        guard !delta.isIdentity else { return moved }
        var transform = delta
        guard let path = moved.path.copy(using: &transform) else { return moved }
        moved.path = path
        moved.bounds = path.boundingBoxOfPath
        return moved
    }

    // MARK: - Internals

    /// **The active vector cel a lasso move can act on, and the pose each of its elements is being
    /// shown through.**
    ///
    /// **An interpolated in-between is still refused, and it now says so.** A derived cel has no
    /// display list of its own to split, and the transform would be written onto a `VectorCanvas` the
    /// displayed image does not come from. Until 2026-09-03 both this and the duplicate guard in
    /// `TopToolbar.toggleMove` returned in silence; the guard is gone (a rule the fast tier cannot see
    /// is a rule nothing pins) and the refusal raises `CanvasNotice.cannotMoveDerivedFrame`.
    ///
    /// **A *posed* frame is no longer refused, which is the whole of this change and the defect the
    /// owner reported**: *"trying to move an object from A to B, then try to select it in an
    /// inbetween, it does not let you. If it is a keyframe, then reselecting that object and moving it
    /// works."* The old guard here was `celPoseIsResting`, and its argument was sound as far as it
    /// went — the Move box was measured on the cel's *stored* ink while a posed cel shows a derived
    /// picture, so the artist would have been dragging a box that is not around their drawing. The
    /// answer is to measure the box, the loop and the nudge in the space the artist is looking at
    /// rather than to refuse; `VectorFloatPart.poses` is that space, and this is where it is read.
    ///
    /// **The maps are taken against the pre-split display list**, which is what the lasso's membership
    /// test needs. A lift re-takes them against the post-split one, because a cut mints fresh ids.
    private func activeVectorMoveTarget() -> (layerID: UUID, celID: UUID, vector: VectorCanvas,
                                              poses: [UUID: PoseMap], displayed: DisplayedCel)? {
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        guard let shown = displayedCel(inLayer: currentLayerIndex, atFrame: currentFrame, in: walk) else { return nil }
        return vectorMoveTarget(displayed: shown)
    }

    /// One displayed source and one write-admission rule for every ordinary vector Move/transfer.
    func vectorMoveTarget(displayed shown: DisplayedCel, inLayer layerIndex: Int? = nil)
        -> (layerID: UUID, celID: UUID, vector: VectorCanvas, poses: [UUID: PoseMap], displayed: DisplayedCel)? {
        let celIndex = shown.index
        let layerIndex = layerIndex ?? currentLayerIndex
        guard layers.indices.contains(layerIndex),
              layers[layerIndex].kind == .vector,
              layers[layerIndex].cels.indices.contains(celIndex) else { return nil }
        let cel = layers[layerIndex].cels[celIndex]
        guard cel.interpolation == nil else {
            raise(.cannotMoveDerivedFrame)
            return nil
        }
        guard let vector = cel.vector else { return nil }
        return (layers[layerIndex].id, cel.id, vector,
                Self.poseMaps(vector.elements, of: cel, showing: shown.frame, inheriting: shown.inheritedPose), shown)
    }

    /// The canvas a part was taken from, resolved by id every time — the layer it lives on can have
    /// been reordered, and the artist can have moved to another one.
    func vectorCanvas(of part: VectorFloatPart) -> VectorCanvas? {
        guard let layerIndex = layerIndex(ofID: part.layerID),
              let celIndex = layers[layerIndex].cels.firstIndex(where: { $0.id == part.celID }) else { return nil }
        return layers[layerIndex].cels[celIndex].vector
    }

    /// The local-space bounding box of a set of elements, from their geometry rather than from a
    /// rasterize — the box the float's handles are laid out on at the lift.
    ///
    /// **One line, because the measurement itself moved to `MoveBoxInk`** when phase 3 made the box's
    /// size a function of the box's angle: what used to be measured once now has to be measured again
    /// in a turned frame on every touch-move, and both call sites have to be the *same* measurement
    /// or the box would change size the instant the artist touched the knob and put it back. The
    /// element-by-element argument — half a stroke's width, a picture's or a text
    /// box's corners — lives there now, next to the padding rule that goes with it.
    ///
    /// Kept as a named function rather than inlined at the two lifts because the perf suite and this
    /// file's own doc comments name it, and because "the box the lift measures" is worth having a
    /// name for now that it is not the only box.
    static func localBounds(of elements: [VectorElement]) -> CGRect? {
        MoveBoxInk(of: elements).bounds()
    }

    /// **The Move box as it should be *drawn*: the lift's pose, with the box's size and centre
    /// re-fitted to the ink inside it, in the box's own turned frame.** LASSO_MOVE.md §5.22, TODO
    /// item (20) phase 3, and the owner's ask of 2026-08-28 — *"That box should be the bounding box
    /// of the drawing inside of it and should actively change dimensions when rotated to keep on
    /// fitting the image."*
    ///
    /// ## What it computes
    ///
    /// The box is a rectangle at the angle it is drawn at (`transform.rotation + boxAngle`) with the
    /// two axis scales `axisScales` gives, so the tightest one is found by expressing the ink in that
    /// rectangle's own coordinates and taking the axis-aligned hull there. Write `B` for the box's
    /// linear map out of those coordinates and `L` for the ink's — the linear part of
    /// `VectorCanvas.affine(from:aspect:stretchAxis:pivot:)`, with `VectorFloat.mirror` in front —
    /// and the frame this measures in is `G = B⁻¹·L·Mirror`:
    ///
    /// ```
    /// B = R(ρ + β)·diag(sx, sy)                 the box, drawn
    /// L = R(ρ + φ)·diag(sx, sy)·R(−φ)           the ink, mapped
    /// ```
    ///
    /// **`ρ` cancels out of `B⁻¹·L` identically**, which is why the *green* knob needs no special
    /// case: turning the ink and the box together changes neither the box's size nor its centre, and
    /// that is arithmetic rather than a coincidence to be tested for
    /// (`LassoMoveLogicTests.testTheGreenKnobTurnsInkAndBoxTogetherAndTheFitDoesNotMove` asserts it
    /// anyway, because "provable" and "implemented" are different claims).
    ///
    /// **Two poses reduce to `R(−β)` exactly and are written out rather than computed**, the same
    /// discipline — and for the same reason — as `affine`'s own two reductions. `aspect == 1` makes
    /// `diag` a scalar, which commutes; `boxAngle == stretchAxis` makes the two inner rotations
    /// cancel. Between them those are every pose an artist reaches without stretching twice about two
    /// different axes, and they include the pose at rest, where `R(0)` is the identity to the bit and
    /// the fit therefore returns the lift's own box with a `.zero` offset.
    ///
    /// **The reach is scaled, not rotated.** A stroke stamps a round dab and a Freeform stretch keeps
    /// it round by scaling it `sqrt(|det|)` — so in canvas space the footprint is a disc of
    /// `reach · transform.scale` whatever the box has been turned or stretched to, and in the box's
    /// own (non-square, when stretched) units that disc is an ellipse with semi-axes
    /// `reach/sqrt(aspect)` and `reach·sqrt(aspect)`. That is `padScale`, and it is `(1, 1)` exactly
    /// on an unstretched box.
    ///
    /// **It tightens a stretched box even at `boxAngle == 0`, which is a change beyond the ask and is
    /// the correct one.** The lift's padding is isotropic, so a box stretched 3:1 used to carry the
    /// lift's `reach` on *both* axes and then have the long one stretched with the box — too wide by
    /// `reach · scale · (sqrt(aspect) − 1)`, a slack the ink never had. Measuring the disc where it
    /// actually is removes it. So a stretched float's drawn box is a little tighter than it was
    /// before phase 3, on the long axis only, and `testTheFittedBoxHugsTheInkAtEveryPose` is what
    /// says the new number is the true one rather than merely a different one.
    ///
    /// ## What it must not do
    ///
    /// **Move the geometry's anchor.** A tight box around a diagonal is not centred where the loose
    /// one was, so the box's centre travels as the knob turns — but `pivot` enters the map and
    /// `transform.position` is where the map sends it, so a fit that wrote its centre into either
    /// would slide the artist's drawing while they merely turned a knob, with nothing on the undo
    /// stack to give it back (§5.21). The offset goes into `ObjectTransformFrame.contentOffset`,
    /// which no map reads, and this function **returns** a frame rather than writing one: the model's
    /// `vectorFloat.frame` is untouched, so `contentSize` is still assigned only at the two lifts.
    ///
    /// **Measure the previous box.** Every number here comes from `float.ink`, which is the *ink*;
    /// nothing reads `contentSize`. A fit that measured the last box instead would swell by √2 on
    /// every eighth-turn and never shrink back, and the constant-around-a-disc case is the cheap test
    /// for it.
    static func fittedFrame(of float: VectorFloat,
                            at pose: ObjectTransformDrag.Pose) -> ObjectTransformFrame {
        // **A distorted box does not re-fit, and the box it froze at is the answer.** Everything
        // below measures an axis-aligned hull of the ink in the box's own frame; a keystoned box is
        // not a rectangle in any frame, so there is no hull for it to be. `BoxDistort` carries the
        // size, the offset and the hand-angle the first pulled corner was drawn on, so this returns
        // the same box the drag latched, at whatever pose the piece has been carried to since — the
        // corners the artist grabs and the corners the ink is warped onto are then one value.
        if let distort = pose.distort {
            return ObjectTransformFrame.distortFrame(distort, transform: pose.transform,
                                                     aspect: pose.aspect,
                                                     stretchAxis: pose.stretchAxis,
                                                     allowedHandles: float.frame.allowedHandles)
        }
        let atRest = ObjectTransformFrame(transform: pose.transform, contentSize: float.contentSize,
                                          aspect: pose.aspect, boxAngle: pose.boxAngle,
                                          stretchAxis: pose.stretchAxis,
                                          allowedHandles: float.frame.allowedHandles)
        let s = ObjectTransformFrame.axisScales(scale: pose.transform.scale, aspect: pose.aspect)
        // A degenerate box has no frame to measure in, and `sqrt` of a non-positive aspect is NaN —
        // the same refusal `axisScales`' own note describes, one level up. The lift's box is the
        // honest answer: it is where the handles already are.
        guard pose.aspect > 0, abs(s.x) > .ulpOfOne, abs(s.y) > .ulpOfOne else { return atRest }

        let box = CGAffineTransform.identity
            .rotated(by: pose.transform.rotation + pose.boxAngle)
            .scaledBy(x: s.x, y: s.y)
        let straight: CGAffineTransform
        if pose.aspect == 1 || pose.boxAngle == pose.stretchAxis {
            straight = CGAffineTransform(rotationAngle: -pose.boxAngle)
        } else {
            let ink = CGAffineTransform.identity
                .rotated(by: pose.transform.rotation + pose.stretchAxis)
                .scaledBy(x: s.x, y: s.y)
                .rotated(by: -pose.stretchAxis)
            straight = ink.concatenating(box.inverted())
        }
        // The mirror's *linear* part only: it is a reflection about `pivot`, and everything measured
        // here is measured as an offset from `pivot`, so its translation is already accounted for.
        // Exactly `diag(±1, ±1)` by construction (`mirrorFloating`), so it costs the fit no accuracy.
        let mirrored = CGAffineTransform(a: float.mirror.a, b: float.mirror.b,
                                         c: float.mirror.c, d: float.mirror.d, tx: 0, ty: 0)
        let map = mirrored.concatenating(straight)
        let padScale = CGPoint(x: 1 / sqrt(pose.aspect), y: sqrt(pose.aspect))
        guard let fitted = float.ink.bounds(through: map, padScale: padScale) else { return atRest }
        // `map` carries no translation, so the anchor has to be mapped alongside the ink rather than
        // subtracted from it beforehand — which is also what makes the offset an exact `.zero` at
        // rest, where `map` is the identity and this is `pivot` itself.
        let anchor = float.pivot.applying(map)
        return ObjectTransformFrame(transform: pose.transform, contentSize: fitted.size,
                                    aspect: pose.aspect,
                                    contentOffset: CGPoint(x: fitted.midX - anchor.x,
                                                           y: fitted.midY - anchor.y),
                                    boxAngle: pose.boxAngle, stretchAxis: pose.stretchAxis,
                                    allowedHandles: float.frame.allowedHandles)
    }

    /// **One drag of the Move box, latched from the box as *drawn*, not from `float.frame`.** A Distort
    /// corner is measured against the box the artist can see — the re-fitted one (LASSO_MOVE.md §5.22),
    /// or the frozen distort box once a corner has been pulled — and `BoxDistort` carries that box with
    /// the quad so the residue starts as the identity and the first pulled corner moves no ink at all.
    /// The other five handles are blind to which frame they are handed: every field they read
    /// (`transform`, `aspect`, `boxAngle`, `stretchAxis`, `centre`) is identical in the two, since the
    /// fit writes only `contentSize` and `contentOffset`.
    static func moveBoxDrag(of float: VectorFloat, handle: ObjectTransformFrame.Handle, at point: CGPoint,
                            freeform: Bool, distort: Bool) -> ObjectTransformDrag {
        let drawn = fittedFrame(of: float, at: ObjectTransformDrag.Pose(
            transform: float.frame.transform, aspect: float.frame.aspect, boxAngle: float.frame.boxAngle,
            stretchAxis: float.frame.stretchAxis, distort: float.distort))
        return ObjectTransformDrag(frame: drawn, handle: handle, at: point,
                                   freeform: freeform, distort: distort,
                                   fit: { fittedFrame(of: float, at: $0) })
    }

    /// **The map every nudge has written the lifted ink through** — lift to now, in shown space: the
    /// box's placement after the mirror, or its projective form once a corner is pulled.
    static func liftToNow(of float: VectorFloat) -> PoseMap {
        let placement = VectorCanvas.affine(from: float.frame.transform, aspect: float.frame.aspect,
                                            stretchAxis: float.frame.stretchAxis, pivot: float.pivot)
        let projected = distortMap(float.distort, transform: float.frame.transform, aspect: float.frame.aspect,
                                   stretchAxis: float.frame.stretchAxis, placement: placement,
                                   mirror: float.mirror)
        return projected.map(PoseMap.init) ?? PoseMap(float.mirror.concatenating(placement))
    }

    /// The fitted box for the float as it is *resting* — no drag in flight. What a logic test drives
    /// and what the overlay rebuilds from between gestures; a live drag passes its own pose to
    /// `fittedFrame(of:at:)` instead, since the model does not learn a drag's pose until it ends.
    var fittedMoveBoxFrame: ObjectTransformFrame? {
        guard let float = vectorFloat else { return nil }
        return Self.fittedFrame(of: float, at: ObjectTransformDrag.Pose(
            transform: float.frame.transform, aspect: float.frame.aspect,
            boxAngle: float.frame.boxAngle, stretchAxis: float.frame.stretchAxis))
    }

    /// One nudge's undo step: `registerVectorElementsUndo`'s whole-array swap, plus the three things
    /// that swap does not carry.
    ///
    /// * **The box follows the geometry**, so an undo mid-float does not leave the handles somewhere
    ///   the content is not.
    /// * **The marching ants follow it too**, since they travel with the piece.
    /// * **The mirror follows it as well** — it is the half of the piece's pose the box cannot hold,
    ///   so a step that restored only `frame.transform` would put a mirrored piece back at the right
    ///   place facing the wrong way, and every nudge after it would re-derive from the wrong map.
    /// * **And so does the aspect**, for exactly that reason one more time: `LayerTransform` carries
    ///   the area and not the shape, so restoring it alone would leave a 3:1 stretch on a box that
    ///   thinks it is square, and the *next* nudge would map the lift through it again.
    /// * **The first nudge's step ends the float**: undoing it restores the *pre-split* list, drops
    ///   the suppression and puts the loop back, because the cut was an artifact of the move.
    ///
    /// Cost is geometry, not bitmaps — the second advantage over a preview design, whose steps would
    /// have to capture canvas-sized images.
    private func registerVectorFloatNudgeUndo(swaps: [VectorFloatSwap],
                                              rasterParts: [RasterFloatPart] = [],
                                              oldRasterMap: Homography = .identity,
                                              newRasterMap: Homography = .identity,
                                              oldSelection: Selection?, newSelection: Selection?,
                                              oldFrameTransform: LayerTransform,
                                              newFrameTransform: LayerTransform,
                                              oldAspect: CGFloat, newAspect: CGFloat,
                                              oldStretchAxis: CGFloat, newStretchAxis: CGFloat,
                                              oldDistort: BoxDistort?, newDistort: BoxDistort?,
                                              oldMirror: CGAffineTransform,
                                              newMirror: CGAffineTransform,
                                              oldLift: VectorFloat.Lift? = nil, newLift: VectorFloat.Lift? = nil,
                                              endsFloat: Bool,
                                              label: HistoryActionLabel = .move) {
        let undoSelection = endsFloat ? vectorFloat?.selectionBeforeLift : oldSelection
        // Freeze only the geometry each closure restores, as a delta. Keeping the whole part would also
        // retain liftedInside and every pre-lift list on later nudges, despite neither closure using them.
        let edits = swaps.map { swap in
            (canvas: swap.vector, layerID: swap.part.layerID, celID: swap.part.celID,
             insideIDs: swap.part.insideIDs,
             delta: VectorElementsDelta(from: endsFloat ? swap.part.elementsBeforeLift : swap.oldElements,
                                        to: swap.newElements))
        }
        let deltas = edits.map(\.delta)
        let cost = VectorUndoCost.bytes(of: deltas)
        // The raster parts' piece and hole are held by every step of this float; charged once, on
        // the step that outlives the others (the first nudge's).
        let canvasBytes = canvasSize.map { Int($0.width) * Int($0.height) * 4 } ?? 0
        let rasterBytes = endsFloat ? rasterParts.reduce(0) {
            $0 + Int($1.pieceRect.width) * Int($1.pieceRect.height) * 4 + canvasBytes
        } : 0
        recordUndo(label: label, cost: UndoCost.addingCost(cost, rasterBytes), spillables: VectorUndoCost.kept(of: deltas),
                   undo: { [weak self] in
            guard let self else { return }
            for edit in edits {
                // Undoing the first nudge undoes the split as well: the artist gets one stroke back,
                // not two halves sitting on top of each other. Clearing the suppression is
                // `.everything`, which is right — the parents come back into a picture that had the
                // pieces hidden — and it has to come first, so that the restore is not read against a
                // stale set. The ids the nudge moved under their own id are the part's, read off the
                // same float the nudge read them from: while the pieces are suppressed a press changes
                // no pixel here, and once they are not it is bounded by where each was and where it
                // goes.
                if endsFloat { edit.canvas.suppressedElementIDs = [] }
                edit.canvas.restoreElements(.undo, of: edit.delta, changedInk: nil, rewriting: edit.insideIDs)
            }
            self.selection = undoSelection
            if endsFloat {
                self.vectorFloat = nil
            } else {
                self.vectorFloat?.frame.transform = oldFrameTransform
                self.vectorFloat?.frame.aspect = oldAspect
                self.vectorFloat?.frame.stretchAxis = oldStretchAxis
                self.vectorFloat?.distort = oldDistort
                self.vectorFloat?.mirror = oldMirror
                if let oldLift { self.vectorFloat?.restore(oldLift) }
                self.refreshVectorFloatSourceVersions()
            }
            // The raster parts go back with the vector ones, in this same step (owner ruling 1):
            // before the lift exactly, or their picture at the place the box is restored to. After
            // the float is gone, so the canvas reads the restored cel rather than the hole.
            for part in rasterParts {
                if endsFloat { self.restoreRasterBeforeLift(part) }
                else { self.requestRasterMoveLanding(part, at: oldRasterMap) }
            }
            for edit in edits {
                self.celContentChangedOutsideStroke(layerID: edit.layerID, celID: edit.celID)
            }
        }, redo: { [weak self] in
            guard let self else { return }
            for edit in edits {
                edit.canvas.restoreElements(.redo, of: edit.delta, changedInk: nil, rewriting: edit.insideIDs)
            }
            for part in rasterParts { self.requestRasterMoveLanding(part, at: newRasterMap) }
            self.selection = newSelection
            self.vectorFloat?.frame.transform = newFrameTransform
            self.vectorFloat?.frame.aspect = newAspect
            self.vectorFloat?.frame.stretchAxis = newStretchAxis
            self.vectorFloat?.distort = newDistort
            self.vectorFloat?.mirror = newMirror
            if let newLift { self.vectorFloat?.restore(newLift) }
            self.refreshVectorFloatSourceVersions()
            for edit in edits {
                self.celContentChangedOutsideStroke(layerID: edit.layerID, celID: edit.celID)
            }
        })
    }

    /// Re-reads every part's canvas version into the float after a press moved its geometry, so the
    /// next nudge's "did the document move under me" check reads the version the press left rather
    /// than the one before it.
    private func refreshVectorFloatSourceVersions() {
        guard var float = vectorFloat else { return }
        for index in float.parts.indices {
            guard let vector = vectorCanvas(of: float.parts[index]) else { continue }
            float.parts[index].sourceVersion = vector.contentVersion
        }
        vectorFloat = float
    }
}

// MARK: - Spanning Move (TODO 15)
//
// With "All Layers" on, one lasso lifts the selected content of every visible drawing layer into ONE
// float. Vector layers are ordinary `VectorFloatPart`s (the folder Move's multi-part float); a raster
// layer is a `RasterFloatPart`. Every bit of raster pixel work — the cut at the lift, each nudge's
// landing — is an R1 job off main (SCHEDULER.md §2/§3.2); main swaps pointers. A nudge records ONE
// undo step for every part (owner ruling 1): `registerVectorFloatNudgeUndo` holds the vector edits and
// the raster parts' before/after places together.

extension CanvasManager {

    /// What the off-main raster cut needs from one raster target — values frozen on main.
    private struct RasterLiftInput {
        let layerID: UUID
        let celID: UUID
        let stored: PixelOps.FrozenCel
        let shown: PixelOps.FrozenCel?
        let pose: PoseMap?
        let raster: RasterLayerTexture
        let baked: RasterSource?
    }

    /// The cut of one raster target, made off main; nil when the loop caught none of its pixels.
    private struct RasterLiftOutput {
        let layerID: UUID
        let piece: UIImage
        let pieceRect: CGRect
        let remainder: RasterSource
    }

    /// **The toolbar's Move with "All Layers" on.** Refuses whole (with the folder Move's notice)
    /// when any target is a generated in-between; otherwise cuts the raster targets off main and,
    /// when that lands, splits the vector targets and raises the one float.
    func beginSpanningMove(only layerIDs: Set<UUID>? = nil) {
        guard !MainActor.assumeIsolated({ spanningLifts.isBusy }), commitAllInteractiveState(),
              let selection, let canvasSize else { return }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        let targets = selectionTargets(actedOnBy: selection, in: walk, onlyLayers: layerIDs)
        guard !targets.isEmpty else { return }
        if targets.contains(where: { layers[$0.layerIndex].cels[$0.shown.index].interpolation != nil }) {
            raise(.cannotMoveDerivedFrame)
            return
        }
        let inputs: [RasterLiftInput] = targets.compactMap { target in
            let layer = layers[target.layerIndex]
            guard layer.kind != .vector else { return nil }
            let cel = layer.cels[target.shown.index]
            let pose = target.shown.inheritedPose
            return RasterLiftInput(layerID: layer.id, celID: cel.id,
                stored: PixelOps.FrozenCel(cel: cel, derived: nil, quality: .full),
                shown: pose.map { PixelOps.FrozenCel(cel: cel, derived: nil, pose: $0, quality: .full) },
                pose: pose, raster: cel.raster, baked: cel.bakedImage)
        }
        let path = selection.path
        let bounds = selection.bounds.intersection(CGRect(origin: .zero, size: canvasSize))
        MainActor.assumeIsolated {
            spanningLifts.request {
                return {
                    let cut = inputs.map { Self.cutRasterPiece($0, path: path, bounds: bounds, canvasSize: canvasSize) }
                    return { [weak self] in
                        self?.finishSpanningLift(inputs: inputs, cut: cut, requestedPath: path, only: layerIDs)
                    }
                }
            }
        }
    }

    /// Off main. `.failure` is a source that could not be read or memory that was not granted;
    /// `.success(nil)` is a layer the loop caught nothing on.
    private static func cutRasterPiece(_ input: RasterLiftInput, path: CGPath, bounds: CGRect,
                                           canvasSize: CGSize) -> Result<RasterLiftOutput?, Error> {
        let canvasBytes = Int(canvasSize.width) * Int(canvasSize.height) * 4
        // The stored picture, the shown one, the split's piece and hole: four canvases at the peak.
        guard let grant = MemoryBudget.shared.admit(canvasBytes * 4) else {
            return .failure(RasterResidency.Failure.unreadableBacking)
        }
        defer { withExtendedLifetime(grant) {} }
        do {
            guard let stored = PixelOps.rasterize(input.stored, canvasSize: canvasSize, quality: .full) else {
                return .failure(RasterResidency.Failure.unreadableBacking)
            }
            let shown = try input.shown.map { frozen -> UIImage in
                guard let image = PixelOps.rasterize(frozen, canvasSize: canvasSize, quality: .full) else {
                    throw RasterResidency.Failure.unreadableBacking
                }
                return image
            } ?? stored
            let residency = input.raster.residency
            let split = try PixelOps.maskedPiece(image: shown, path: path, using: residency).get()
            let whole = try split.piece.resolveImage().get()
            guard let opaque = PixelOps.opaqueContentBounds(whole) else { return .success(nil) }
            let rect = opaque.intersection(bounds).integral.intersection(CGRect(origin: .zero, size: canvasSize))
            guard rect.width > 0, rect.height > 0 else { return .success(nil) }
            let piece = try split.piece.cropped(to: rect).get().resolveImage().get()
            let remainder = try input.pose == nil ? split.remainder
                : PixelOps.clear(base: stored, path: Self.layerSpacePath(path, shownThrough: input.pose),
                                 using: residency).get()
            return .success(RasterLiftOutput(layerID: input.layerID, piece: piece, pieceRect: rect,
                                             remainder: remainder))
        } catch { return .failure(error) }
    }

    /// Main. Builds the float from the raster cuts plus a vector split made now — unless the document
    /// moved on while the cut was being made, in which case the stale cut is dropped.
    private func finishSpanningLift(inputs: [RasterLiftInput], cut: [Result<RasterLiftOutput?, Error>],
                                    requestedPath: CGPath, only layerIDs: Set<UUID>?) {
        guard vectorFloat == nil, floatingPiece == nil, let selection,
              selection.path == requestedPath, selectionSpansLayers else {
            ActionRecorder.ifRecording { $0.model("spanningMove", "stale lift dropped") }
            return
        }
        for input in inputs {
            guard let at = celIndices(forCel: input.celID, inLayer: input.layerID),
                  layers[at.layer].cels[at.cel].raster === input.raster,
                  layers[at.layer].cels[at.cel].bakedImage === input.baked else { return }
        }
        var rasterParts: [RasterFloatPart] = []
        for (input, result) in zip(inputs, cut) {
            switch result {
            case .failure: raise(.drawingSourceUnavailable); return
            case .success(nil): continue
            case .success(let output?):
                rasterParts.append(RasterFloatPart(layerID: input.layerID, celID: input.celID,
                    piece: output.piece, pieceRect: output.pieceRect, remainder: output.remainder,
                    rasterBeforeLift: input.raster, bakedBeforeLift: input.baked, landingPose: input.pose))
            }
        }

        let walk = renderTreeAndPoses(atFrame: currentFrame)
        var vectorParts: [VectorFloatPart] = []
        var measured: [VectorElement] = []
        var caughtNothing: [(VectorCanvas, LassoLoops)] = []
        var lifts: [(VectorCanvas, [VectorElement])] = []
        for target in selectionTargets(actedOnBy: selection, in: walk, onlyLayers: layerIDs)
        where layers[target.layerIndex].kind == .vector {
            guard let found = vectorMoveTarget(displayed: target.shown, inLayer: target.layerIndex) else { continue }
            let vector = found.vector
            let loops = Self.lassoLoops(of: selection, posedBy: found.poses)
            guard let split = vector.splitForLassoMove(insideLoops: loops, membership: selectionMembership) else {
                caughtNothing.append((vector, loops))
                continue
            }
            guard !refusesToDamageAnAnimation(split.elements, movedIDs: split.insideIDs) else {
                for (canvas, before) in lifts { Self.undoLift(canvas, to: before) }
                return
            }
            let before = vector.elements
            vector.installLift(elements: split.elements, suppressing: split.insideIDs)
            lifts.append((vector, before))
            let lifted = Dictionary(uniqueKeysWithValues:
                split.elements.filter { split.insideIDs.contains($0.id) }.map { ($0.id, $0) })
            guard let at = celIndices(forCel: found.celID, inLayer: found.layerID) else { continue }
            let poses = Self.poseMaps(split.elements, of: layers[at.layer].cels[at.cel],
                                      showing: found.displayed.frame, inheriting: found.displayed.inheritedPose)
                .filter { split.insideIDs.contains($0.key) }
            measured += Self.posed(Array(lifted.values), by: poses)
            vectorParts.append(VectorFloatPart(layerID: found.layerID, celID: found.celID,
                insideIDs: split.insideIDs, liftedInside: lifted, poses: poses, elementsBeforeLift: before,
                sourceVersion: vector.contentVersion, mayDiverge: split.mayDiverge, displayed: found.displayed))
        }
        let ink = MoveBoxInk(of: measured, rects: rasterParts.map(\.pieceRect))
        guard !(vectorParts.isEmpty && rasterParts.isEmpty), let bounds = ink.bounds() else {
            for (canvas, before) in lifts { Self.undoLift(canvas, to: before) }
            for (vector, loops) in caughtNothing { noteALassoThatCaughtNothing(vector: vector, loops: loops) }
            return
        }
        var float = Self.float(parts: vectorParts, ink: ink, bounds: bounds, selectionBeforeLift: selection)
        float.rasterParts = rasterParts
        float.spansLayers = true
        float.onlyLayerIDs = layerIDs
        vectorFloat = float
        for part in vectorParts { celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID) }
        for part in rasterParts { celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID) }
        refreshUndoRedoState()
    }

    private static func undoLift(_ vector: VectorCanvas, to elements: [VectorElement]) {
        vector.suppressedElementIDs = []
        vector.elements = elements
        vector.bumpVersion()
    }

    // MARK: Raster landings

    /// Asks for `part`'s cel to become its hole with the piece at `map` — an R1 job off main, latest
    /// wins per cel. Until it lands the canvas keeps showing hole + piece (`rasterMoveShows`).
    func requestRasterMoveLanding(_ part: RasterFloatPart, at map: Homography) {
        rasterMoveLandingsPending[part.celID] = (part, map)
        let celID = part.celID
        MainActor.assumeIsolated {
            let lane: LatestWins
            if let existing = rasterMoveLanes[celID] { lane = existing } else {
                lane = LatestWins(scheduler: .shared, key: JobKey("spanningMove.land", celID),
                                  name: "spanning move landing")
                rasterMoveLanes[celID] = lane
            }
            lane.request { [weak self] in
                guard let self, let canvasSize = self.canvasSize,
                      let pending = self.rasterMoveLandingsPending[celID],
                      let at = self.celIndices(forCel: celID, inLayer: pending.part.layerID) else { return nil }
                let over = self.layers[at.layer].cels[at.cel].raster
                let wanted = pending
                return {
                    let landed = Self.landRasterPiece(wanted.part, at: wanted.map, canvasSize: canvasSize,
                                                      residency: over.residency)
                    return { [weak self] in
                        self?.finishRasterMoveLanding(wanted.part, map: wanted.map, landed: landed, over: over)
                    }
                }
            }
        }
    }

    /// Off main: the hole with the piece drawn through `map` (and back through the layer's pose).
    static func landRasterPiece(_ part: RasterFloatPart, at map: Homography, canvasSize: CGSize,
                                residency: RasterResidency) -> RasterSource? {
        let canvasBytes = Int(canvasSize.width) * Int(canvasSize.height) * 4
        // The piece on a canvas, it moved, it posed back, the composite: four canvases at the peak.
        guard let grant = MemoryBudget.shared.admit(canvasBytes * 4) else { return nil }
        defer { withExtendedLifetime(grant) {} }
        let placed = UIGraphicsImageRenderer(size: canvasSize, format: PixelOps.transparentFormat()).image { _ in
            part.piece.draw(in: part.pieceRect)
        }
        guard var moved = PixelOps.posed(placed, through: PoseMap(map)) else { return nil }
        if let pose = part.landingPose {
            guard let inverse = pose.inverse, let back = PixelOps.posed(moved, through: inverse) else { return nil }
            moved = back
        }
        guard let base = try? part.remainder.resolveImage().get() else { return nil }
        return try? PixelOps.compositeOver(base: base, overlay: moved, using: residency).get()
    }

    private func finishRasterMoveLanding(_ part: RasterFloatPart, map: Homography, landed: RasterSource?,
                                         over: RasterLayerTexture) {
        // A newer place was asked for meanwhile: its job is next, and this picture is already stale.
        guard let pending = rasterMoveLandingsPending[part.celID], pending.map == map else { return }
        rasterMoveLandingsPending[part.celID] = nil
        guard let at = celIndices(forCel: part.celID, inLayer: part.layerID) else { return }
        // Something else wrote the cel since the job was minted: its write stands.
        guard layers[at.layer].cels[at.cel].raster === over else { return }
        guard let landed else {
            raise(.drawingSourceUnavailable)
            celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID)
            return
        }
        layers[at.layer].cels[at.cel].raster = preparedRasterTexture(source: landed, likeExisting: over)
        layers[at.layer].cels[at.cel].bakedImage = nil
        celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID)
    }

    /// Puts `part`'s cel back exactly as it was before the lift — the first nudge's Undo, and a
    /// cancelled float. Pointer swaps only.
    func restoreRasterBeforeLift(_ part: RasterFloatPart) {
        if let lane = rasterMoveLanes[part.celID] { MainActor.assumeIsolated { lane.cancel() } }
        rasterMoveLandingsPending[part.celID] = nil
        guard let at = celIndices(forCel: part.celID, inLayer: part.layerID) else { return }
        layers[at.layer].cels[at.cel].raster = part.rasterBeforeLift
        layers[at.layer].cels[at.cel].bakedImage = part.bakedBeforeLift
        celContentChangedOutsideStroke(layerID: part.layerID, celID: part.celID)
    }

    /// The raster parts the canvas shows as hole + floating piece, and where the piece is: the float's
    /// own (live pose applied by the view) while it is up, else the place a pending landing goes to.
    var rasterMoveShows: [UUID: (part: RasterFloatPart, map: Homography?)] {
        var shows: [UUID: (part: RasterFloatPart, map: Homography?)] = [:]
        for (celID, pending) in rasterMoveLandingsPending { shows[celID] = (pending.part, pending.map) }
        for part in vectorFloat?.rasterParts ?? [] { shows[part.celID] = (part, nil) }
        return shows
    }
}

extension CanvasManager {
    /// The raster part whose hole + piece the canvas shows in place of `celID`'s own picture, if any.
    func rasterMoveShown(celID: UUID) -> RasterFloatPart? {
        vectorFloat?.rasterParts.first { $0.celID == celID } ?? rasterMoveLandingsPending[celID]?.part
    }
}

// MARK: - A bend rebases the lift (PUPPET_WARP.md §8 Q6)

extension VectorFloat {
    /// What every nudge is measured from — each part's lifted elements, the list a cancel puts back, and the
    /// ink the box is fitted to.
    struct Lift {
        let liftedInside: [[UUID: VectorElement]]
        let elementsBeforeLift: [[VectorElement]]
        let ink: MoveBoxInk
        let isBent: Bool
    }

    var lift: Lift {
        Lift(liftedInside: parts.map(\.liftedInside), elementsBeforeLift: parts.map(\.elementsBeforeLift),
             ink: ink, isBent: liftIsBent)
    }

    mutating func restore(_ lift: Lift) {
        guard lift.liftedInside.count == parts.count else { return }
        for index in parts.indices {
            parts[index].liftedInside = lift.liftedInside[index]
            parts[index].elementsBeforeLift = lift.elementsBeforeLift[index]
        }
        ink = lift.ink
        liftIsBent = lift.isBent
    }

    /// The lift as it would have been for the bend `warp` (shown space, made at the box's present pose)
    /// to be what the nudges write: `warp` conjugated by the lift-to-now map `now`, so the next nudge's
    /// `N′ · N⁻¹ · W · N` is its own move of the bent piece. Nil when `now` has no inverse.
    func lift(bentBy warp: PointWarp, now: PoseMap) -> Lift? {
        guard let back = now.inverse else { return nil }
        let carried = ConjugatedWarp(warp: warp, now: now, back: back)
        var lifted: [[UUID: VectorElement]] = []
        var shown: [VectorElement] = []
        for part in parts {
            let ids = Array(part.liftedInside.keys)
            let moved = VectorWarp.mapping(ids.compactMap { part.liftedInside[$0] }, through: carried,
                                           poses: part.poses)
            lifted.append(Dictionary(uniqueKeysWithValues: zip(ids, moved).map { ($0, $1) }))
            shown += CanvasManager.posed(moved, by: part.poses)
        }
        return Lift(liftedInside: lifted, elementsBeforeLift: parts.map(\.elementsBeforeLift),
                    ink: MoveBoxInk(of: shown), isBent: true)
    }
}

/// `warp` seen from the lift: out through the box's present map, bent, and back.
private struct ConjugatedWarp: PointWarp {
    let warp: PointWarp
    let now: PoseMap
    let back: PoseMap

    func map(_ point: CGPoint) -> CGPoint {
        guard let shown = now.applied(to: point), let bent = back.applied(to: warp.map(shown)) else { return point }
        return bent
    }

    var changedBounds: CGRect {
        let box = warp.changedBounds
        guard !box.isNull else { return .null }
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                       CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
        return corners.compactMap { back.applied(to: $0) }
            .reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    var isIdentity: Bool { warp.isIdentity }
}

