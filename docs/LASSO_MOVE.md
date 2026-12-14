<!-- Written 2026-08-21 as a scoping-and-specification pass over TODO.md's queued item (a). Built
2026-08-22; §0 records what shipped and where it lives, and the rest of the document is the design it
was built from, kept because the reasoning is what a later session needs. The owner's asks live in
TODO.md; what we find lives in BUGS.md. -->

# Lasso Move — Specification

Lasso a region on a vector layer, then Move, and **only what is inside the loop moves**. A brush
stroke that crosses the loop is cut at the boundary into two strokes: the piece inside travels, the
piece outside stays, and from then on either can be moved, erased or re-cut on its own. A filled
region loses the chunk that was inside and that chunk travels as its own fill. Text and placed images
move whole or not at all. An eraser mark is an ordinary element and does all of the above.

The lassoed part **floats** while you work it — uncommitted, in a blue box with a white node at each
corner and a green knob above the top edge, the marching ants travelling with it. Drag inside the box
to slide it, a corner to grow or shrink it from the corner across keeping its proportions, the knob to turn
it. It bakes into the drawing when you tap away, clearing the selection as it goes. Each gesture —
one drag of one node — is its own undo step.

---

## 0. What shipped, and where it lives

**Shipped 2026-08-22, for strokes, fills, images and text together** — the design below planned three
stages and they collapsed into one, because once the display list is being split at all, the
remaining kinds are a `CGPath` boolean and a centre-point test.

| what | where |
|---|---|
| both halves of a membership walk, from **one** pass, sharing each crossing bit for bit | `StrokeGeometry.membershipRuns(_:inside:)`. `splitRuns` is now this filtered to the inside runs, so the live selection clip and the lasso move can never disagree about where a stroke leaves a loop |
| the split itself — strokes (paint *and* erase), fills, images, text | `VectorCanvas.splitForLassoMove(insideLocalPath:)` |
| one element moved by a similarity — geometry, dab lattice, **and every scalar that holds a width or an angle**: `VectorStroke.size`, a placed image's scale and rotation, a text frame's box and point size | `VectorCanvas.mapping(_:throughSimilarity:)` |
| the elements a float has lifted, skipped by the flatten | `VectorCanvas.suppressedElementIDs` — `editingElementID` is now a one-element view over it |
| the float's own picture | `VectorCanvas.renderIsolated(ids:)`, sharing `renderLocalContent(elements:quality:)` with the display so the isolation rules cannot fork |
| the lifecycle: lift, nudge, bake, cancel, undo | `CanvasManager+LassoMove.swift`, and `VectorFloat` |
| the piece on screen under a Core Animation transform | `StrokeCanvasView.beginVectorFloat` / `updateVectorFloat` / `endVectorFloat`, modelled line for line on the whole-layer `beginLiveLayerTransform` trio (since deleted with the rest of the whole-layer mechanism, `d8d7ba8`; TODO(45)) |
| travelling marching ants | `SelectionOverlayView.setLiveSelectionTransform` during a drag; `CanvasManager.moving(_:by:)` writes the real path at each gesture end |
| a box that offers all six grips — move band, four corners, rotate knob | the default `ObjectTransformFrame.allowedHandles`; the filter is kept for Freeform's edge nodes and the box-only knob, not because anything withholds a grip today. **Freeform itself added no grip** — see below |
| the way in | `TopToolbar.toggleMove()` — with a selection on a vector cel, `beginVectorLassoMove()` |

### Freeform — shipped 2026-08-27 (stage 3a)

The Move bar's mode picker was raster-only until this stage, with a caption saying why: a lassoed
vector piece scaled uniformly whichever segment was lit, because `LayerTransform` is position, **one**
scale and one rotation. It now carries a second number beside it and the picker is live.

| what | where |
|---|---|
| the box's shape, as one number: **how much wider than tall it is**, with the area factor left in `transform.scale` | `ObjectTransformFrame.aspect`, and `axisScales(scale:aspect:)` — the **one** place the pair is turned back into two axis scales, so the projection, its inverse and the geometry map cannot disagree |
| a corner drag that scales the two axes independently | `ObjectTransformDrag.pose(draggedTo:)`'s `stretched` arm, on `isFreeform` — **latched at touch-down** with the rest of the drag, so flipping the picker mid-drag cannot lurch the piece |
| the non-similarity affine the box now implies | `VectorCanvas.affine(from:aspect:pivot:)`. `aspect == 1` is the old function bit for bit |
| one element moved by it | `VectorCanvas.mapping(_:throughStretch:)`, beside the similarity one it does **not** widen. The two share `drawn(_:through:widthScale:)` — the half they agree about — and differ only in where the width scale comes from |
| which of the two a nudge uses | `applyToVectorFloat`, on the *pose* and not on the mode: an unstretched float goes through the similarity arm exactly as it did before Freeform existed, assert and all |
| ~~Freeform refusing, out loud, on a piece carrying a **placed image**~~ | **Gone as of stage 3c.** It was `VectorCanvas.canBeStretched(_:)` → `CanvasManager.freeformUnavailableReason`. Text stopped being refused on 2026-08-27 (§5.18) and the placed image on stage 3c, so no kind can answer no — the predicate and the caption are **deleted** rather than left answering nil, and `vectorFloatIsFreeform` is `transformMode == .freeform` |
| the stretch surviving undo, Reset and a mode switch | `frame.aspect` in the nudge's undo step; the `aspect != 1` term in `canResetFloating`; and `nudgeVectorFloat(to:aspect:)`'s defaulted `aspect`, which is what makes *"3:1 stays 3:1 and scales from there"* fall out rather than need a rule |

**The ink keeps its shape and the path stretches — owner's ruling, 2026-08-26**, one toggle over
Freeform and Distort together, *defaulting to* ink-keeps-its-shape. So the dab stays round and the
round dab takes **`sqrt(|det|)`, the map's own area root**. Three reasons, and the first is the one
that settles it:

- **It agrees with Uniform where the two overlap.** For a similarity `sqrt(|det|)` *is* `k`, so a
  Freeform drag along the box's own diagonal produces the identical document a Uniform drag would.
  Freeform therefore **contains** Uniform rather than sitting beside it, and there is no seam for an
  artist to fall through. The literal alternative — *"default being no scaling"*, which the owner said
  of **Distort**, where there is no global scale to read — would put a discontinuity exactly there.
- **It is the only choice symmetric in the two axes**: a 3:1 stretch and a 1:3 stretch are the same
  shape turned ninety degrees and must weigh the same.
- **It composes.** A pose whose `scale` did not move has two axis scales multiplying to one, so a
  *pure shape change never changes the ink weight at all* — which is the "unit-determinant residue"
  the stretched-ink path will later store on the stroke.

**Nothing is persisted and no renderer changed**, which is the whole of why 3a shipped alone.
`aspect` lives on the transient float; `VectorStroke`, `VectorImageElement` and every `Codable` are
untouched. The deforming-ink half is a `saveGState`/`concatenate`/`restoreGState` around
`DabGradientCache.stamp` — whose `drawRadialGradient` already draws an exact ellipse under a
non-uniform CTM — plus a stored residue, a decode default and a second `DabTarget` implementation.

**One honest cost, and it is bounded rather than hidden: while the finger is down on a Freeform
corner, the preview is not the bake.** The latched piece is a *bitmap* under a Core Animation
transform, so a non-uniform one stretches the ink along with the path, which is the opposite of what
the bake does by ruling. A gesture that changes the aspect therefore **drops the latch** at its end —
the same mechanism `mayDiverge` and Mirror already use — so the layer re-renders from real geometry
between gestures and the next drag's preview is measured from *that* render. The approximation is one
gesture's worth of stretch and cannot accumulate. Making it exact is the deforming-ink renderer path,
i.e. the toggle's other half.

**Not in this stage, and each for a stated reason:**

- **Edge nodes** (single-axis grips on the four edges, which the raster overlay has). Freeform is
  complete without them — the owner's own definition is *"corner drags scale x and y independently"* —
  and adding four `Handle` cases walks straight into the trap this stage was warned about:
  `allowedHandles` defaults to *all cases*, so a new grip switches itself on for the whole-layer box
  too, where there is nothing to store it in.
- ~~**The box-only rotate knob**~~ (3b) — **shipped, all three phases**, TODO item (20). §5.19 is why it exists rather than an automatic tilt, §5.20 is the one extra angle a stretch made about a hand-turned box has to store — `ObjectTransformFrame.stretchAxis`, which makes the map the general affine `R(ρ+φ)·S·R(−φ)` — §5.21 exempts a box-only turn from the undo stack, which is also the reason the recorded axis is not the live box angle, and §5.22 is phase 3 — the box's size and centre become a live function of the angle, so the hand-fit fits. Its colour is unsettled and small: this document said yellow, the owner said orange, and orange already means *distort corner* on a text box (`ADD_TEXT.md`).
- ~~**Placed images holding a stretched shape**~~ (3c) — **shipped**, and it closed both refusals at once rather than only Freeform, because the field they each wanted was the same field. See the stage 3c section below.


### Placed images holding a stretched shape — shipped 2026-09-02 (stage 3c)

A `VectorImageElement`'s whole placement was a `LayerTransform` — position, one scale, one rotation,
i.e. a similarity — so the two Move controls that ask for anything else refused any piece carrying a
photo. It now stores its own **shape** beside that transform, and both refusals are gone.

| what | where |
|---|---|
| the stored shape — three fields, **beside** `transform` rather than inside it | `VectorImageElement.aspect`, `.stretchAxis`, `.mirrored`. `LayerTransform` stays exactly a similarity, which is what `mapping(_:throughSimilarity:)` asserts it is handed and what the Move box's own pose is; `ObjectTransformFrame` already holds the same pair beside a `LayerTransform`, so this is that split applied to the document |
| the one place the fields become a matrix | `VectorImageElement.placement`, built from `VectorCanvas.affine(from:aspect:stretchAxis:pivot:)` with a zero pivot — the *same* builder the box's pose goes through. The render, the membership quad and the lasso's map all read it, so they cannot disagree about where the picture is |
| one image moved by any invertible affine | `VectorCanvas.placed(_:through:)` — compose the map into the placement, peel the sign into `mirrored`, and read the rest back with `ObjectTransformFrame.decompose`, the closed-form 2×2 SVD the box's own second stretch already uses. **The form already is the SVD, so nothing is approximated** |
| which arm reaches it | `mapping(_:throughStretch:)` always; `mapping(_:throughSimilarity:)` only for a **reflection**. An orientation-preserving similarity keeps the three lines it always had, bit for bit — `R(−φ)·S·R(ρ+φ)·kR(θ)` is `R(−φ)·(kS)·R(ρ+θ+φ)`, so the shape comes through untouched whatever it is |
| what it costs the file | `VectorCanvasData.ImageRef` gains three **optional** keys. Absent means unstretched, so a photo nobody has reshaped writes byte-for-byte the payload it wrote before and an older file opens unchanged — the same idea `VectorCanvasData.transform` already applies to itself. **This is smaller code than the non-optional spelling**, which would have needed a hand-written `init(from:)` *and* a hand-written `encode`; it is not a migration |
| the loose end 3b phase 3 predicted | `MoveBoxInk.cluster(of:)` measures a placed picture by its **four corners** (`PlacedRectangle.corners`, reach 0), not by a circumscribed disc. The disc made the stretched-photo case need a conservative `padScale` — and made the box a square of side `hypot(w, h)` around every picture, *"vastly bigger than the actual bounding box of the image itself"* (owner, 2026-10-01). Corners are exact under any box angle, any stretch and any axis, so nothing is approximated |

**The seventh value is a bit, not a number, and that is the right size.** §5.20's arithmetic — two
translations, two angles, two scales is six — spans exactly the affines whose determinant is
**positive**, because `R·S·R` with two positive scales is the identity component. The other component
is that set composed with one reflection. So six numbers plus one bit is a general invertible affine
with nothing left over, and a placed image is now as expressive as a `TextFrame`'s four free corners.

**Two things it deliberately did not do.** It built **no** migration: the owner's standing
*"everything on the ipad right now is expendable"* meant none was owed, and the optional keys are
compatible only because that is the cheaper implementation. And it stopped short of **Distort**
(stage 5), which is a homography and needs eight numbers; this is the stored shape that one will
compose into, not the solver.

### Distort, on the raster floating piece — shipped 2026-09-02 (stage 5)

Four corners that move independently is a **homography** and nothing smaller, which is why this is the
one member of §3 stage 4's list that really did need a quad. It got one — and no solver, because
`Engine/Deform/Homography.swift`, `Quad.swift` and `Engine/ImageWarp.swift` were built for the
perspective text box and are general by construction.

| what | where |
|---|---|
| the stored shape — four corners in the piece's **own local space**, nil for a piece nobody has distorted | `FloatingPiece.distortQuad`. It holds the projective *residue* only; `transform` stays the whole of the affine pose, so Move, the corner scale, the rotate knob, Rotate 45°/90° and both Mirrors are untouched by this feature and compose on top of it. The same split §5.18 struck for text and stage 3c for a placed image |
| the one map both the preview and the bake read | `FloatingPiece.homography`, over `canvasQuad` — which is also what the outline, the four grips and `transformedBounds` are drawn from, so nothing on screen can disagree about where the piece is |
| the live drag, rasterizing nothing | `Homography.catransform3D` on the piece's image layer (`FloatingPieceOverlayView.layoutFromPiece`), anchor point and position zero so the matrix is the layer's whole map. §4 rule 2 holds: a 60 Hz drag assigns a transform |
| the bake | `PixelOps.render(floatingPiece:into:)`'s distort arm → `ImageWarp.warpedImage`, destination clipped to the canvas, capped at `PixelOps.maximumFloatingWarpTexels` |
| one corner, dragged | `FloatingDistortDrag` — `TextFrameDrag.distortedFrame`'s three rules (the corner goes where the finger is, the other three do not move, an undrawable quad is refused rather than clamped), sharing `Homography.isValidQuad` with it and nothing else: that function is built from a `TextFrame` and writes `corners`, `autoSize` and a derived `mode` back, none of which a bitmap has |
| Reset | `resetFloating` clears the quad with the transform; `canResetFloating` gains it as a second term, so a pulled corner alone makes the button live (§5.16) |

**The preview and the bake are exact, not bounded, and that is the difference from §5.17.** A Freeform
stretch's latched bitmap stretches the ink where the bake keeps it round, so the latch is dropped at
every gesture end to stop the error accumulating. Here there is no second interpretation: a 2D
homography *is* what a `CATransform3D`'s `m14`/`m24` express, and both readers take the same
`Homography`. MEASURED agreeing at **0.0** over the box interior (`tools/distort_seam_ab.swift`, and again in
`DistortLogicTests.testThePreviewMatrixAndTheBakeMatrixAreTheSameMap`). What differs is the resampling
filter, which already differs for a plain scale.

**Two identities make the seam free rather than merely close.** An undistorted quad solves to `g`
and `h` of **exactly zero** — which is what makes `Homography.affine()` answer at all — and lands its
corners on the piece's own affine to within **4.5e-13** across ±3 rad, scales from 0.05 to 8 and both
mirrors, so the affine draw is kept for it bit for bit rather than routed through the warp. And
validity is **pose independent** — an invertible affine preserves convexity, simplicity and,
identically, the box-corner weights, since its third matrix row is `[0 0 1]` — MEASURED at **zero
disagreements over 6,396** pose/quad pairs, which is what lets the drag work in local space and a
distort survive a later rotate or mirror unchanged. `tools/distort_seam_ab.swift` is the harness for
all three figures, compiling the shipped `Quad` and `Homography` unmodified.

**`TransformMode.isImplemented` and *"Coming soon — acts like Uniform for now"* are deleted** (§2.15,
*"no legacy code left by the previous functionality"*). The caption slot has a new tenant rather than
an empty one: `CanvasManager.distortUnavailableReason` refuses Distort on a lassoed **vector** float
and says so. That is a statement about one piece where the old one was a statement about the whole
mode, and it is §5.14's tell-"not yet" from "never" applied to a sentence.

**A lassoed vector float was refused here, and it is not any more — see the section below.** The
refusal was a measurement: a homography's local scale varies across the plane, MEASURED at **1.3x on a
mild keystone and 8.5x with one corner dragged in**, where the best single scalar for
`VectorStroke.size` is wrong by **15% and 315%** (KEYFRAMES.md §8). Its stated prerequisite was
KEYFRAMES.md §4.2's rest-space dab bake, and that **merged on 2026-09-02, the same day this stage
shipped** — so the sentence in `CanvasManager.distortUnavailableReason` was already false when it was
written and stayed in the shipped source for four days.

**Nothing about the raster piece is persisted.** A floating piece is transient by construction, so
Distort on it owes no file-format change at all — the same position stage 3a reached for `aspect`. The
ink tier below is the one that does.

### Distort, on a lassoed drawing — shipped 2026-09-06 (TODO item (12))

Four corners on the **Move box** rather than on a bitmap, and the ink follows per **dab**. The owner's
ask was one sentence: *"The distort in move feature must still be built and integrated with
keyframes."* This is the first half; **the keyed half is KEYFRAMES.md §8 stage 5b and merged on 2026-09-07** — a
pose is carried as a genuinely projective `PoseMap` rather than linearised at the box centre, which the
old accessor did at up to 218% error across a strong keystone.

| what | where |
|---|---|
| the stored shape, while the float is up — four corners in the box's own local space, **with the box they are measured against** | `BoxDistort` (`ObjectTransformFrame.swift`) on `VectorFloat.distort`. The box travels with the quad because §5.22's re-fit makes `contentSize` a live function of `boxAngle`: a quad is four corners *in units of* some box, and re-expressing it against a different one moves the ink |
| the map one nudge builds | `CanvasManager.distortMap` — `base⁻¹ · B · residue · B⁻¹ · A · mirror`, read right to left, for the box's affine `A`, the box as drawn `B` and the layer's own transform `base`. It reduces to the pre-Distort `localDelta` **exactly** when the residue is the identity, which is what keeps every affine gesture bit-for-bit what it was |
| the projective entry point | `VectorCanvas.mapping(_:through: Homography)` and its memoising twin `posing(_:through:)`. A stroke's spine and lattice are mapped point for point; a fill is **flattened first**, because a projective image of a cubic is not a cubic; text's four corners are exact, since a homography is determined by four correspondences |
| the per-dab width | `BrushStamper.DabPose.scale(at:)`/`rotation(at:)`, which answer per dab exactly when the map is projective. There is no single scalar on this path to be wrong |
| the live drag, rasterizing nothing | `Homography.catransform3D` on the float's latched bitmap (`CanvasView.showDistortedVectorFloat` → `StrokeCanvasView.updateVectorFloat(projective:)`), with `LiveLayerTransform.viewMap` doing the anchor-point conjugation |
| one corner, dragged | `ObjectTransformDrag.distorted(to:)` — `TextFrameDrag.distortedFrame`'s three rules again, sharing `Homography.isValidQuad` with it and with `FloatingDistortDrag` and nothing else |
| the commit | `VectorStroke.placement` — the homography and native width, with a derived source for ordinary Distort; exact animation bakes retain their source walk |
| Reset | clears the quad with the transform; `canResetFloating` gains it as a fourth term |

**One placement owns native ink.** An ordinary projective float commits its homography and the
artist's own width in `StrokePlacement`, using the compact `.derived` source. Its displayed centreline
and cut lattice remain posed; `effectiveWalk` pulls them back through the inverse homography when
rendering. This retains the existing per-dab width and angle without storing an extra walk.

An exact animation bake uses `.retained` source geometry so its stored frame keeps the animated
brush walk across save/reopen. Cuts preserve that source's ancestor parameters, including at a
self-crossing. The ordinary projective renderer owns this geometry; it has no displacement fields
or target-pixel sampling.

**Liquify edits points through the normal brush renderer** (owner correction, 2026-10-23). It creates
no placement or brush-image transformation. Existing Distort placements keep their projective map;
a point edit derives fresh matching source geometry rather than retaining a stale bake source.
The Liquify brush's own tip/texture still controls displacement strength. Brush spacing, scatter and
paper are then evaluated normally along the changed target stroke. A local point edit can therefore
rephase paint farther along that stroke, and a wide brush mark can cross a selection edge; the held
preview covers the changed stroke's complete painted footprint. The earlier exact-exterior-pixel
appearance ruling is superseded by this explicit point-only instruction.

**Re-sampling was the alternative and it is not available.** `VectorStroke` holds one width, and
per-sample pressure drives alpha and flow as well as radius, so smuggling the width into pressure
changes the picture rather than the weight. Splitting into runs of near-constant scale needs about
sixty-four pieces at 5% tolerance over §8's 8.5x span, and it destroys the stroke's identity for undo,
recolour, Apply Brush and the eraser, each of which addresses a stroke by id.

**§5.17's `sqrt(|det|)` has a counterpart here and it is the same rule, not a new one.**
`Homography.localScale(at:)` *is* the area root; what changed is that it is no longer constant, so it
is asked per dab instead of once. For an affine it returns `sqrt(|det|)` at every point, which is why
`mapping(_:through:)` delegates to the affine arm the moment `Homography.affine()` answers — exact
zero tolerance, so a Distort dragged back to a parallelogram is bit-for-bit the Freeform document it
would have been.

**Two things the box does while a distort stands, and both are §5.21 rather than convenience.** The
§5.22 re-fit **freezes** — a keystoned box is not a rectangle in any frame, so there is no
axis-aligned hull left to hug — and the yellow box knob is **withdrawn from `allowedHandles`** with
it. Freezing the box's angle inside `BoxDistort` is what keeps a box turn free of ink: read live, the
knob would sit inside the map and drag the artist's drawing with nothing on the undo stack to give it
back.

**Mirror flips the content inside the frame and leaves the frame alone**, which falls out of the
ordering rather than being a rule bolted on: the reflection is the first factor of the map, so the
residue warps whatever arrives. The box the artist keystoned stays keystoned and the drawing in it
turns over — the only reading under which the drawn corners and the baked ink cannot disagree.

**What is still refused is a *kind*, and it is a placed image or a video.** Both store six numbers
plus a mirror bit where a homography needs eight; there is nowhere for the projective residue to live
and no amount of composing invents one. The refusal is per **float**, once, with one sentence
(`distortUnavailableReason`), because a float carrying a photo almost always carries ink beside it and
a per-kind refusal is what stage 3c deleted.

**And text is not waiting on any of this.** A text box has had a real Distort since ADD_TEXT.md
stage 5, through its own control: the Text panel's **Corners** picker (`TextCornerMode.distort`,
`TextSettingsPanel.cornerModePicker`), dragging `TextFrame.corners` through `TextFrameDrag` and
baking through the same `ImageWarp`. What it gained here is Distort *from the Move box*, through the
same four corners.

### Three membership rules — shipped 2026-08-28 (TODO item (20)), moved to Select 2026-09-02 (item (23))

`Enclosed · Cut · Touching`, ordered by how much the loop takes with the shipped rule in the middle
and selected until the artist touches the picker. §5.23, §5.24 and §5.26 are the rulings.

**They belong to the *selection*, not to Move** (§5.26, TODO item (23)). The picker is in the Select
panel and `CanvasManager` calls the setting `selectionMembership` for that reason. **Every tool that
consumes a lasso reads it, with no exception: Move, Recolour and Clear.** Fill and Duplicate do not
appear on that list because neither catches an existing element — Fill paints the loop's own area,
and Duplicate is the pixel cut.

| what | where |
|---|---|
| the three rules, and the ordering | `LassoMembership` |
| which rule a lift follows | a **parameter** on `VectorCanvas.splitForLassoMove(insideLocalPath:membership:)`, defaulted to `.cutting`. A sibling would have duplicated the broad phase, `lassoFillRule`, the linear scan for the three kinds the stroke index does not hold, the empty-set contract and the `mayDiverge` call |
| which **space** the loop is asked in | `LassoLoops`, built by `CanvasManager.lassoLoops(_:posedBy:)` — one path on an ordinary cel, and the loop pulled back through each element's own pose on a cel a transform channel is carrying. All three consumers build it. §5.27 |
| the one place a per-kind rule is decided | `VectorCanvas.caught(_:by:bounds:using:membership:)`, shared with `elementIDs(insideLocalPath:membership:)` — item (19)'s predicate, reused rather than re-derived. **Touching for a stroke or a fill is that predicate exactly** |
| text and a placed image under the two new rules | their own quad — `VectorCanvas.quad(of:)`, two overloads — through the same two `CGPath` booleans the fill arm uses. A corners-only test would be wrong: four corners inside a crescent does not mean the rectangle is |
| the picker | `SelectPanel.membershipPicker`, above the action row it governs. Live with no selection at all — the rule is what the *next* loop answers with; **disabled with a reason on a pixel layer** (`CanvasManager.selectionMembershipUnavailableReason`), where every consumer cuts at the selection and can do nothing else |
| which rule a **recolour** — and since TODO (42) a size or an opacity edit — follows | `CanvasManager.beginSelectionEdit` (`CanvasManager+SelectionEdit.swift`) — the one branch the three rules cost. `.cutting` takes `splitForLassoMove` and rewrites `insideIDs`; the other two take `elementIDs(insideLoops:membership:)` and rewrite whole. §5.26 |
| which rule a **Clear** follows | `CanvasManager.clearSelectionPixels` — the same `splitForLassoMove` call with `insideIDs` **deleted** rather than lifted, so all three rules arrive through one line. §5.25 is what Cut means there; §5.26 is what puts it on the picker |
| changing the rule mid-float | `CanvasManager.setSelectionMembership(_:)` — `cancelVectorFloat()` **then** `beginVectorLassoMove()`, in that order, because the latter's first statement bakes the float. No control reaches this any more (the Select panel is suppressed while anything floats, §5.13); it is the setter's invariant, not a picker's behaviour |
| Enclosed catching nothing | `CanvasNotice.Kind.nothingWhollyInside`, raised only when a laxer rule *would* have caught something — §5.24, and the one deliberate exception to §5.9. One call, `CanvasManager.noteALassoThatCaughtNothing`, reached from all three consumers |
| the setting | `CanvasManager.selectionMembership`, **not saved across launches** — per-drawing intent; storing it would make *last used* the default. (The Select panel's switches beside it reset each launch too — TODO (176).) |

**The two new rules are cheaper and safer than the one that ships**, which inverts the usual
expectation: neither cuts, so there is no bisection, no boundary dab, no fresh ids, no lattice
re-keying and — the one that matters — no interpolation-tier demotion, since the stroke count is
unchanged. `liftWholeCel` is the working proof that a float which splits nothing shares every nudge,
bake and teardown path with one that does.

**Two consequences to expect rather than fix.** In Touching the **marching ants stop bounding the
moving ink**: the ants are the loop (§5.11) and a stroke hanging outside it now travels whole, so
`MoveBoxInk` measures a box larger than the loop. Both are correct. And `mayDiverge` fires **least**
often under Enclosed and most under Touching — the scoping pass predicted the opposite, and the
arithmetic settles it: an element wholly inside the loop moves under Cut as well as under Enclosed,
so Enclosed's moved set is a subset of Cut's and its lowest moved index is at least as high. The
latch stays in every mode regardless.

### The Move menu — shipped 2026-08-22 (stage 2)

Until this the bar was raised on `floatingPiece != nil`, the *raster* piece, so a lassoed vector
region got a box, six grips and **no menu at all**. It is now raised for both, and every button on it
has a vector arm.

| what | where |
|---|---|
| the bar, for either kind of float | `MoveTransformBottomBar`, gated on `CanvasManager.isAnyPieceFloating` in `DrawingView` |
| Done, for either kind | `CanvasManager.commitAnyFloatingPiece()` |
| Mirror H/V | `CanvasManager.mirrorFloating(horizontal:)`. Raster toggles `FloatingTransform.flipH/flipV`; a vector float carries `VectorFloat.mirror`, a reflection folded in front of the map every nudge already applies — **`LayerTransform` has no flip, so there is nowhere else for it to go** |
| ~~what Mirror cannot do, and how it says so~~ | **Nothing, as of stage 3c.** It was `VectorCanvas.canBeMirrored(_:)` → `CanvasManager.mirrorUnavailableReason`, and it named a **placed image**, whose whole placement was a `LayerTransform` with no flip in it. Text stopped being refused on 2026-08-27 (§5.18) and the image on stage 3c, which gave it a stored `mirrored` bit; both the predicate and the caption are deleted |
| Rotate 45° and Rotate 90°, both directions | `CanvasManager.rotateFloating(eighths:)` over `FixedAngleRotation.stepped(from:lift:eighths:)` — composed onto the box's current angle and re-quantised onto the eighth-turn grid, so eight presses of 45° return the piece **bit-exactly** to where it started |
| Reset | `CanvasManager.resetFloating()` / `canResetFloating`. One undo step on a vector float (§5.13); nothing on a raster piece, which has no per-nudge steps for it to sit beside |
| the Select menu standing down while anything floats | `DrawingView` — the *presentation* is suppressed, `activePanel` is deliberately not cleared, so the panel returns by itself at the bake |
| `TransformMode.warp` | **deleted** (§5.14) |
| Keep Stroke Width (TODO (75), 2026-09-17) | `CanvasManager.toolSwitches.keepsStrokeWidthOnMove`, beside Keep Full Precision on the bar. Off is §5.17's `sqrt(|det|)` and stays the default; on, `applyToVectorFloat` puts every stroke's `size` back to the *lifted* stroke's after the map, and drops the latch after a scaled nudge so the layer re-renders the truth. A keystoned stroke is outside it — its width is per dab, not one number |
| a folder's Move (TODO (71), 2026-09-17) | `CanvasManager.beginVectorFolderMove` from `FolderOptionsPanel`'s Move row: every vector layer in the folder, at any depth, lifted whole into **one** `VectorFloat` — one `VectorFloatPart` per layer, one box measured over all of them — so the drag, the knobs, Mirror, Reset, the bake and the per-nudge undo step are this menu's own, and what it writes is geometry. The folder's own container pose, which this row used to raise, is deleted whole |
| which cels a folder's Move carries (TODO (135), 2026-10-02) | `CanvasManager.folderMoveScope`, chosen by the **This Cel / All Frames** picker on the bar under a folder's box (`setFolderMoveScope`; session-lived beside Keep Stroke Width, default This Cel). Under All Frames every other cel of every vector layer in the folder joins the same float as a `VectorFloatPart` with `isShown == false`: it takes each nudge's map in the same loop and the same undo step, and is **not** suppressed, drawn in the preview or measured into the box, so the preview stays the current frame's picture. A cel is one part however many frames it spans; a derived in-between is not a part; transformation, value and effect layers hold no ink. **Every cel is lifted at the frame of it nearest the playhead** (the playhead itself for the cel it is on), which is where its pose channels and the transformation layers above it are read, so the move lands exactly on that frame and as the pose's image of it on the cel's others. **All Frames writes no pose keys**, on any cel: a key is a pose at one frame, and `commitPoseFromFloat` reads the scope the float was lifted under. Changing the scope under a standing box bakes what has moved, as Done does, and lifts the folder again |

A standing folder Move keeps its accepted folder ID/scope through a frame step. Its outgoing
nudge settles once, then `liftVectorFolderMove` prepares the incoming shown cels from the shared
walk; the brush's layer and the graph-band folder pick do not identify this box. A held pointer
refuses frame navigation until its nudge is delivered. A deliberate layer pick puts the box down,
even when the numeric brush index is unchanged. Existing empty/derived-frame lift admission and
All Frames' nearest-frame/no-key policy remain in force.

The Select-menu suppression is presentation only, and that is what keeps it out of the touch
arbitration: `CanvasTouchInputs.panel` is fed the same `activePanel` it always was, so
`CanvasTouchOwner`'s answer is unchanged in every state — and the selection overlay was already
standing down anyway, since `selectionOverlayIsCapturing` has required
`!hasFloatingPiece && !hasVectorFloat` since it was written.

**The whole move costs three canvas renders** — the hole, the float, the bake — and that does not
grow with the number of nudges, because the moved ids stay suppressed for the float's life so the
source's pixels genuinely do not change between drags.
`LassoMoveLogicTests.testTheRenderCountForAWholeMoveDoesNotGrowWithTheNumberOfNudges` counts it
rather than timing it. The one exception is a float whose bitmap cannot be exact — a moved eraser
mark, a moved blend mode, or a punch left sitting above it (`VectorCanvas.mayDiverge`) — which drops
its latch at each gesture end and re-renders the layer whole, so what the artist is looking at
between drags is always the truth. It re-arms on the next touch.

**Move with no selection is unchanged**: it still transforms the whole cel, which is the owner's
*"This is currently correct, nothing needs to change"*, honoured literally.

**The Select panel gained two things beside this menu on 2026-09-17, and both are consumers of the
same one loop.** A second loop **composes** onto the first — the union under the rule row's Add, the
difference under its Subtract switch (TODO (95), `Selection.composed(with:by:within:)`, read in
`finishSelection` so a freehand loop, a rectangle and the wand all compose alike). The result is one
normalized `CGPath`, so Move, Recolour, Clear and the new **To New Layer** tab all read it exactly as
they read a single loop, under whichever of §5.26's three rules is picked. To New Layer (TODO (93),
`moveVectorSelectionToNewLayer` and the raster arm in `moveSelectionToNewLayer`) is Duplicate's split
with the source's inside removed, as one undo step; the vector arm floats the moved ink on its new
layer as Duplicate floats its copy. Starting a selection over is the Deselect tab or a tap on the
Select icon itself (TODO (94)), which now clears the loop as it puts the panel away.

Vector selection Duplicate and To New Layer prepare the selected stored elements through the source
cel/group channels at the shown source frame before creating the new cel. They share the existing
persistent pose bake, so textured rest-space walks survive JSON; the same parent/container and
VectorCanvas placement still act once. The new cel keeps element IDs and document group membership,
with no copied source tracks or baselines. After normal earlier-tool settlement, unsupported
preparation refuses the whole transfer before its source-list rewrite, selection clear, suppression
or layer insertion. Both use one transfer reversal and
price actual before/after source and prepared destination lists through VectorUndoCost. They are
standalone Select-panel commands; an already-open structure/interpolation/gesture owner is refused
before any pending tool is settled, rather than losing the payload price in a shallow snapshot.

Raster selection Duplicate instead keeps its independent root destination. It starts the copied
cel at the pressed document frame and preserves the shown source cel's duration. It inserts above
the source's complete root entry and root Repeat scope. Its raster source picture uses the shared
context and the existing tree projection/FrameRecipe compositor to retain only escaped grades,
source/ancestor opacity and masks. Higher pass-through nodes contribute their grades recursively
under their original `needsOwnBuffer` decision and real eyes; buffered higher scopes stop that
outer-backdrop reach. Unrelated paint is excluded. Original mask stacks supply external
and hidden mask dependencies. Retained root effects remain live once, and the picture lands through
the new destination's inherited pose. The copy can still read selected hidden ink through transiently
visible source/wrapper nodes, without turning on a hidden grade or changing any stored eye. Other
nonvector kinds keep their existing tier read; vector transfer remains its own owner. Done and the raster copy's
single insertion Undo retain that independent placement; source cels stay untouched. A relocated
span must pass the existing checked cel-end admission before any layer is inserted.

Selection Fill/Clear and Cut's Clear half refuse a linked generated in-between, keep its recipe,
and visibly ask for a hand-drawn frame. Copy remains a read: a linked generated frame keeps its
shown-picture representation. Cut prepares the complete clipboard result first and publishes it only
after the Clear write succeeds, so a refusal preserves both the clipboard and artwork. Whole-cel
Clear in the timeline remains a separate command.

Actions Copy/Cut and Select's Copy tab share that clipboard preparation. For an editable native
selection, Duplicate and Copy share the membership split and persistent source-pose bake. The
clipboard snapshot also consumes its inherited container pose, and carries the used brush table and
only the selected picture/brush PNGs through existing codecs. Paste creates an independent root
vector layer above the stack at the current document frame, keeping the copied duration, and uses
Duplicate/To New Layer's shared insertion, priced Undo and ordinary Move box. It works after the
source layer/document is gone. Select's Copy tab sits immediately left of Duplicate.

Fresh placed pictures export their portable PNG as bounded reads of the immutable native source,
using the existing PNG encoder reservation. Copy/Cut do not checkpoint the source, schedule a save,
or require a later retry. The full selected PNG set is admitted before any picture capture.

The clipboard also carries the interoperable picture. A generated frame, mixed raster/baked backing,
live media or an unsupported native pose uses that complete picture only, rather than a partial
native selection. Paste reads a supported native representation first without acquiring the image
fallback; absent native data keeps the existing image import. Recognized malformed, missing-resource,
future-version or over-budget native data refuses visibly before settling the current tool. The
clipboard envelope is separate from saved projects and bounded to64MiB encoded and decoded selected
resources. Brush textures reuse equal existing bytes; collisions receive fresh library names and
failed insertion removes only its newly written resources.

**Select ▸ Tap (TODO (147), 2026-10-02) is a fourth way to make the same `Selection`, naming objects
instead of a region.** The path is the union of the objects' own outlines (`VectorHitTest.outline(of:)`, a
quad for text and placed pictures and the box round its ink for a stroke or a fill, standing 2 pt off
it) and `Selection.elements` names them, so every consumer — which all read the selection through
`CanvasManager.lassoLoops(of:in:posedBy:)` — catches those elements and nothing lying under or inside
the outlines: a tap on a stroke over a fill moves, recolours and clears the stroke alone. The loop's
rule (§5.26) therefore means nothing to a tapped selection, and in Tap mode the Select panel puts a
picker of its own in the rule's place — **Single / Add / Subtract**, the owner's *"a slider similar to
cut/enclosed/touching for the tap that switches between single/add/subtract"* (2026-10-02;
`TapComposition`). **Single** replaces the selection with the object tapped and opens its editor at
once (text and gradients), and a tap on bare canvas puts the selection down; **Add** joins the object to
the tapped set on its cel and opens no editor, and a miss changes nothing; **Subtract** takes the
*selected* object under the finger out of the set (an unselected one lying over it does not shield it),
a set emptied is a deselect, and with no tapped set to take from it says so
(`CanvasNotice.nothingTappedToSubtractFrom`). One selection holds the objects of one cel, so an Add on
another cel starts a set there. **A tapped set and a drawn loop do not combine** — a set is not a region
and a region is not a set — so whichever was made last replaces the other, and the loop's Subtract
switch is not shown in Tap mode, whose taps compose under their own picker. Every rule ends in one
builder (`tappedSelection`) that makes the selection out of the set it is to hold. *Which* object is the
topmost one under the finger on any visible vector layer (the layer becomes the active one),
hit-tested on its drawn shape through the pose it is shown under (§5.27).

**A second, separate defect found while scoping, and since fixed as TODO item (33).**
`SelectPanel`'s Duplicate button calls `beginDuplicate()`, which had no vector branch and always
rasterized onto a brand-new raster layer. It takes `beginVectorLassoDuplicate` on a vector layer
now — this file's own split, with the source left alone — and never falls through to the raster arm.

---

## 1. The decisions

### The cutter is a closed polygon, and the clip is Sutherland–Hodgman's problem, not its algorithm

A lasso is a closed polygon in canvas space (`SelectionOverlayView.swift:296-298`; the points are
captured in the transformed `container`'s own space, so they are canvas points already). Cutting a
polyline against it is **polyline-vs-polygon clipping**, the *line*-clipping half of the family whose
polygon-vs-polygon member is Sutherland–Hodgman and whose general member is Greiner–Hormann. This
project does not need either, and should not import either, because both compute an *intersection
polygon* and what is wanted here is a **partition of one polyline's parameter domain**, which is a
strictly easier problem: walk the samples, ask "inside?" at each, and bisect where the answer flips.

`StrokeGeometry.splitRuns(_:inside:)` is that walk, it is already written, and its doc comment says
what it is for (`StrokeGeometry.swift`):

> "used to stop a **selection clip** from bridging a stroke that exits the selection and re-enters it"

It returns the maximal runs where `inside` holds, in order, with each crossing landed by 40
bisections rather than at sample granularity (`StrokeGeometry.swift:934-943`). Its complement — the
runs *outside* — is the same call with the predicate negated. Six tests already pin it
(`StrokeGeometryLogicTests.swift:588-657`), including the multi-crossing case.

The four cases the owner will hit, and what falls out with no branch:

- **Enters and leaves several times → n pieces, alternating.** `splitRuns` with `inside` gives the
  moving pieces; `splitRuns` with `!inside` gives the stationary ones. Their union is the parent and
  they abut exactly, because both walks bisect the same crossings.
- **Entirely inside** → one run in, zero out. The stroke is *not split at all*: recognise this
  before splitting and move the element as it stands, so a whole-stroke move mints no new geometry
  and no new ids. This is `isEntirelyCovered`'s role in the eraser (`VectorEraser.swift:389`),
  done far more cheaply here because a polygon membership test needs no coverage integral.
- **Entirely outside** → zero runs in. The element is untouched, and the spatial-index prefilter
  (§4 rule 6) means most of the layer never reaches the test at all.
- **Grazing the boundary.** `splitRuns` keeps runs of a single sample ("a lone dab inside the
  selection is legitimate ink", `StrokeGeometry.swift:896`), so a graze produces a one-dab stroke
  rather than nothing. That is right — a dab the artist circled is a dab they meant to move — but it
  means a nearly-tangent loop can mint several one-dab strokes along a line. Cheap, and undo removes
  the whole thing in one step, so it is accepted rather than filtered.

**`splitRuns`' one known limit is inherited, and it is written down where it lives**
(`StrokeGeometry.swift:925-927`): a segment that crosses the boundary *twice* between two stored
samples — a thin concave spur of the loop clipping a coarsely-sampled stroke — is missed, because
one bisection assumes one sign change. The raster path is pixel-exact via
`StrokeScratch.clip(to:)`; vector geometry has no per-pixel mask to composite against. This is
already the accepted trade-off for drawing inside a selection on a vector layer, and adopting the
same primitive means the two agree rather than disagreeing in a new way.

### Selection is by **centreline**, not by ink — and the alternative is a real feature, not a constant

**Settled by the owner, 2026-08-21: "By its centre line."** They chose it knowingly, with the
consequence stated to them in advance — *a 40 pt stroke whose spine sits outside the loop will not
move even though its ink is inside* — and having approved the same rule for the cross eraser an hour
earlier. **That sentence is the consequence; it is the price of the ruling, not a defect, and it is
written here so nobody re-litigates the ruling when they meet it.**

A thick stroke half inside the loop gives two visibly different answers. The four reasons the
recommendation was made, in descending order of weight, are kept because they are what makes the
ruling durable:

1. **The eraser already answers it that way and the owner accepted it.** `cutToIntersection`'s own
   doc says so in as many words (`VectorLayer.swift:1168-1171`): *"a stroke is taken when its
   centreline passes under the footprint, not merely when its ink does. That makes the circle the
   user sees exactly the rule, at the cost of a thick line being left alone when the eraser clips
   only its edge."* Two tools with two membership rules is worse than one imperfect rule, and the
   imperfect rule is the one the artist has already been trained on.
2. **Illustrator's Lasso selects anchor points and path segments, not painted width** — the closest
   shipped analogue to this feature does the centreline thing, and every vector editor that offers a
   lasso does, because a vector object's *identity* is its path.
3. **Ink membership has no primitive.** Centreline membership is `CGPath.contains(_:)` — one call,
   **MEASURED 3.6 µs per probe** against a 400-point loop (Mac, Swift 6, `-O`, 2026-08-21; the
   iPad 9 is slower and the ratio is not measured). Ink membership is *"is the disc of radius
   `r(p)` at `p` inside or touching the loop"*, i.e. a **signed distance to the polygon**, which
   `CGPath` does not expose at all. It means writing a point-to-polyline distance query and indexing
   the loop's own segments to keep it off `O(lasso segments)` per probe.
4. **The cut boundary stops being one curve.** Under ink membership the boundary is the loop
   *offset inward by that stroke's own pressure-varying half-width* — a different curve per stroke,
   and per point along it. `splitRuns`' one-bisection-per-sign-change assumption models a fixed
   boundary well and a moving one badly.

**What ink would cost, honestly.** The reusable half exists: `StrokeSpatialIndex` is keyed on an
*opaque caller-supplied element index* precisely so it does not know what kinds exist
(`StrokeSpatialIndex.swift:12-16`), so the loop's own segments can be inserted as one pseudo-element
and queried per probe. The new half is a `signedDistance(to:)` on the loop plus a per-probe radius
lookup — `StrokeGeometry.stampRadius(forPressure:brush:size:)` already gives the radius. Call it a
day's work plus its own test file.

**This stays on the board as a named, deferred option rather than being deleted** (§3 stage 4). The
ruling settles what stage 1 ships; it does not claim the artist will never want the other answer on
a 40 pt line. If they do, the escape hatch is a settings toggle, not a rewrite — and it would want
to move the *eraser* with it, since the whole force of the centreline argument is that the two tools
agree. **Do not build it speculatively.**

### The cut is exact, and `conservativeCuts` must *not* be used

The eraser insets every clean cut by the stroke's own half-width (`VectorEraser.conservativeCuts`,
`VectorEraser.swift:426`). That inset exists for one reason and the reason does not apply here:
a cut end renders as a **round cap** while the eraser removed ink along a **straight band edge**, so
a naive cut loses ink up to half a width past the covered span — ink the eraser never touched. The
inset pushes the cut inward so the lost ink lands back under the **retained alpha punch**, and the
punch is what makes Mode 1 pixel-exact.

**A lasso move has no punch.** Nothing covers the cut. The two round caps *are* the visible result —
they are what "break the brushstroke in two" means, and they are what Illustrator's Knife and
Scissors produce. Insetting here would open a visible gap of half a stroke-width on *each* side of
the cut that neither piece covers, on top of the caps. So: `StrokeGeometry.splitRuns`, exact, at the
boundary the artist drew.

Two consequences follow and both are decisions, not bugs:

- **A thick stroke cut by the lasso gets visibly rounder at the cut than the lasso's own edge was.**
  This is the ≈0.43·w² lens the eraser's Mode 1 notes quantify (`VectorEraser.swift:178-181`). It is
  correct: a stroke has round caps, and a piece of a stroke is a stroke.
- **The cut is exact rather than pixel-neutral**, which is the opposite of the eraser's requirement
  and is why none of Mode 1's exactness machinery is inherited. `supportsCleanCut` and
  `supportsSplitting` (`VectorEraser.swift:310`) are gates on whether a split can be
  made *invisible*; here the split is supposed to be visible, so **neither gate applies** and a
  scattering, textured or soft brush splits exactly like a hard round one.

### A moved piece carries a **translated** dab lattice; a stationary piece keeps the parent's

This is the one non-obvious mechanical decision in the whole feature, and getting it wrong produces
a bug that reads as a rendering glitch.

`VectorCanvas.stamp` reads the lattice, not the stroke (`VectorLayer.swift:6339-6353`):

```swift
let lattice = stroke.lattice.flatMap { $0.range == nil ? nil : $0 }
let source = lattice?.samples ?? stroke.samples
```

So a piece carrying a `DabLattice` renders at the **parent's** sample positions, filtered to its own
range. Translate a piece's `samples` and leave its lattice alone and it **renders where it used to
be**.

Nil-ing the lattice is the wrong fix here, because it throws away the thing the lattice exists for: a
piece that re-anchors its own lattice re-phases every dab along its whole length, and for a scattering
brush re-rolls the pattern. The artist would move one half of a stroke and watch the *other* half's
texture change — the exact defect `DabLattice` was built to prevent, and the one the eraser's cutting
modes had until TODO (85) put their pieces on the lattice too.

**The rule:**

- The piece **left behind** keeps the parent's lattice verbatim. Its dabs are bit-identical to what
  they were, because nothing about its walk changed.
- The piece that **moves** keeps the parent's lattice with `lattice.samples` translated by the same
  delta as its own `samples`. `parameters` are untouched — a parameter is an index into
  the parent's domain and a rigid translation does not change it — and since BRUSH.md §4 the RNG seed
  lives on `VectorStroke.seed` rather than on the lattice, so a copied piece keeps the
  parent's seed by construction and `BrushStamper` replays the same RNG sequence with no lattice field
  to preserve.

Under a **pure translation** that makes the moved half's ink a rigid translate of what it was, dab
for dab, at zero tolerance. That is a stronger guarantee than the feature needs and it is free.

**It holds for the whole similarity, and the earlier text here saying otherwise was wrong.** This
paragraph used to read *"under a scale, `BrushStamper.stampSpacing` changes with brush size, so the
dab phase shifts whatever the lattice says"*, and gave that as a reason the box could offer nothing
but its move band. That is true only if the geometry is scaled and `VectorStroke.size` is not — which
was the state of `mapping` at the time, and is the defect rather than a law. Scale both and the walk
is **similar to itself**: `stampSpacing` is linear in brush size, `advance` walks in geometric
distance, so a path *k*× longer walked with *k*× spacing takes the identical number of steps at the
identical parameters. Identical parameters mean `visibleRange` selects the identical dabs — a
lattice's `parameters` are indices in the *parent's* domain and no similarity moves them — and an
identical dab count means the seeded `DabRNG` replays the identical sequence. Measured across 264
similarity cases (k ∈ [0.25, 8], θ ∈ [0, 2.1]): worst dab displacement **1.3e-13 pt**, worst
parameter error **8.9e-16**. Rotation was never in doubt and is exact for the same reason; the piece
and the parent turn about the same pivot because they are the same array of points, mapped once.

The exceptions are two floors, not a phase shift, and they are inherited knowingly:
`stampSpacing`'s 1 pt minimum (which binds under 20 pt for Hard Round and under 33 pt for the Pen, so
this is not only a hairline case) and `stampDab`'s 0.5 pt diameter minimum. (There were three: the
square brush's sub-dab and step minimums were the other, and BRUSH.md §12 stage 3 deleted the
sixteen-circle approximation that had them.) Below them a scaled stroke gets a different *number* of
dabs — never a different weight, because dab diameter still scales, and never anything visible,
because the RNG re-roll only matters to a brush with `scatter` or `rotationJitter` above zero and all
five built-ins have neither.
`VectorCanvas.mapping(_:throughSimilarity:)`'s doc comment carries this; `LassoMoveLogicTests`
`testAScaledPieceLandsEveryDabWhereTheSimilarityPutsIt` pins the exactness and
`testTheSpacingFloorIsTheOnePlaceAScaleChangesTheDabCount` pins the boundary.

**One artefact this creates, named because it is deterministic and nobody would look for it.**
`BrushStamper`'s doc says the boundary is inclusive (`BrushStamper.swift:99-100`): *"a dab exactly
on a boundary is drawn, so two pieces cut at `low`/`high` render, between them, every dab of the
original except those strictly inside `(low, high)`."* The eraser always removes a span, so its two
ranges never abut. A **move** split produces ranges `[0, c]` and `[c, end]` that abut at `c`, so a
dab landing exactly on `c` is drawn by both pieces. Once the pieces are apart this is correct — each
end wants its cap. At **zero delta**, in the instant between the split and the first drag, it is one
dab of doubled alpha, visible only for a brush with opacity below 1. Stage 1 accepts it and pins it
with a test rather than tuning it away; if the owner sees it, the fix is a half-open range on the
moved piece.

### A fill is a `CGPath`, and cutting a chunk out of it is two Core Graphics calls

`VectorFillElement` stores an archived `UIBezierPath` — *"A closed (possibly multi-loop, with holes)
contour extracted from the GPU fill mask"* (`VectorLayer.swift:133-160`). Not a bitmap, not a
re-evaluated seed-and-tolerance recipe. It is drawn by `cg.addPath(path); cg.fillPath()`
(`VectorLayer.swift:1542-1555`). The GPU flood runs once at commit and `PixelOps.pathFromAlphaMask`
traces its result into a path (`PixelOps.swift:1005`, called at `CanvasManager+Fill.swift:536`).

The deployment target is **iOS 26.5** (`project.pbxproj:1001`), and `CGPath.intersection(_:using:)`
/ `.subtracting(_:using:)` have been available since iOS 16. So:

```
inside  = fill.cgPath.intersection(loop, using: rule)
outside = fill.cgPath.subtracting(loop,   using: rule)
```

**MEASURED standalone with `swiftc -O`, macOS 26, 2026-08-21** (no simulator, no test run):

| claim | result |
|---|---|
| an **open** lasso subpath is auto-closed | identical result to the explicitly closed one, bbox for bbox |
| the result is **fill-rule normalised** | a split donut's two halves each render **identically under winding and even-odd** (2200 px both ways; 6200 px both ways) |
| **area is conserved exactly** | 2200 + 6200 = 8400 = the source donut's own even-odd area |
| holes survive | a donut clipped even-odd keeps its hole in both halves |
| **grazing → empty** | `intersection` returns `isEmpty == true`; a free "nothing selected" test |
| **wholly contained → the other side is empty** | `subtracting` returns `isEmpty`; a free "move it whole" test |
| a disjoint component comes back as a subpath | `bar - notch` → **one `CGPath`, two subpaths** |
| the result transforms | `copy(using:&t)` moves it; bbox lands where expected |
| cost, big fill vs big loop | **0.86 ms** ∩ and **1.27 ms** − for an 8000-point fill against a 1500-point loop; 0.20/0.29 ms at 2000 vs 400 |

Three decisions fall out:

- **Fill-rule normalisation settles `evenOddFill`.** The field exists for `clearSelectionPixels`'
  hole trick and it is *load-bearing* for a path built that way. A boolean result needs no such
  trick: set `evenOddFill = true` on both halves and the rendering is identical either way. That is
  measured above, not assumed.
- **This replaces `clearSelectionPixels`' `clipPath(_:excluding:)`, and should.** That helper
  concatenated the two paths and relied on even-odd to make the overlap a hole. It was not a boolean:
  it produced a path whose *shape* depended on the fill rule every downstream reader must remember to
  pass, its doc comment claimed a nil return it did not have, and it could not answer "is the result
  empty". **Done 2026-08-28** — Clear now cuts through `splitForLassoMove` and the helper is deleted.
  It was also *wrong*, not merely inelegant: with no bounds test it rewrote every fill in the list to
  `fill ∪ loop`, so clearing bare paper painted the loop in a distant fill's colour.
- **The moved chunk is one element, not n.** `bar - notch` came back as one path with two subpaths,
  and that is the right granularity: the artist made one gesture, so the outside remnant is one fill
  and the inside chunk is one fill, however many components each has. Splitting components into
  separate elements is a different feature (it is Illustrator's *Release Compound Path*), it
  multiplies the display list, and nothing in the owner's ask asks for it.

**A fill has no transform field.** `VectorFillElement` is `{id, pathData, color, opacity,
evenOddFill}` (`VectorLayer.swift:494`); unlike `VectorImageElement` it carries no
`LayerTransform`. So moving a fill means re-archiving a translated `CGPath`. That is fine — it is
one `copy(using:)` and one `NSKeyedArchiver` round trip, done once at commit, not per frame — and it
uses the same path archive that canonical `addFill(path:)` constructs (`VectorLayer.swift`).

**Fills are therefore the *easy* half of this feature, not the hard half.** The brief guessed the
opposite. Strokes need a parametric walk, a bisection, a dab lattice and an id policy; a fill needs
two Apple calls and an archive.

### Text moves whole, if the lasso contains its centre

The owner allowed it: *"Being able to do this to text probably is hard to impossible, so it's okay
if it moves text whole."* `ADD_TEXT.md` §5.4 already settled the same question for the eraser —
*"Text stays whole under the eraser… Slicing letters directly was rejected because it forces an
outline conversion on first cut, after which the text is no longer text"* — so this is that ruling
applied to a second tool, not a new one.

**The rule: a text element moves whole iff its frame's bounding-box centre is inside the loop.**
`TextFrame.boundingBox` exists (`TextObject.swift:293`) and moving the element is translating
`frame.corners` by the delta — four points, no re-layout, no re-measure, and correct for a frame that
is already rotated or scaled because the corners *are* the frame (`TextObject.swift:252-256`).

**Under a scale the corners are not enough, and this is the one place text costs more than it looks
like it should.** Scaling `corners` alone renders correctly — `TextFrame.affineTransform` is the
ratio of the corners to `size`, so the glyphs come out *k*× larger with the wrap width untouched,
which is the Illustrator behaviour. But it breaks the invariant `TextFrame.Basis` states, that
`basis.width == size.width` for every frame this project writes, and two functions depend on it:
`TextFrameDrag.resized` and `TextFrame.resized(to:)` each read `basis.width` as a *layout* extent and
write it straight back into `size`. So a text element scaled by a lasso and then re-edited would snap
back to its old type size on the first handle drag or the first keystroke into a still-`autoSize`
box — long after the artist could connect the two, and invisible to any test that only renders the
bake. `mapping(_:throughSimilarity:)` therefore scales **`corners`, `size` and
`recipe.typography.pointSize` together**: same words on the same lines, invariant intact, `autoSize`
still meaning what it meant. `pointSize` is stored unclamped (the 8...512 range is applied at render),
so a piece shrunk past the floor and dragged back comes back at full size.

Why the centre and not the two obvious alternatives:

- **"Intersects the loop" over-selects.** A loop drawn around one word of a paragraph drags the
  whole paragraph out of the page. The artist's gesture said *this much*, and the answer moved
  something an order of magnitude larger.
- **"Wholly contained" under-selects.** The common gesture is a loop *around the thing*, drawn
  close; a wide title needs a generous, deliberate loop before it qualifies, and until then Move
  silently leaves it behind. Silent non-selection is the worse failure of the two, because there is
  nothing on screen to explain it.
- **The centre is the stroke rule rounded to the nearest whole object.** Strokes move the part
  inside; an object that cannot be parted moves if *more than half of it* is inside, and the
  bounding-box centre is the cheap, stable proxy for that. One `path.contains(box.center)` call, one
  sentence an artist can hold in their head — *"if you circled its middle, it comes with you"* —
  and it degrades in the direction the artist can see and correct.

`editingElementID` is not involved: a text element with a live editor open cannot be lassoed,
because opening a lasso runs `beginCanvasEdit()` (`SelectionModels.swift:187`), which calls
`commitInteractiveText()` (`CanvasManager.swift:773-784`) and closes the session first. The chokepoint
`ADD_TEXT.md` §1 built for exactly this purpose covers this feature with no retrofit.

Placed images (`VectorImageElement`) get the same centre-inside rule for the same reason, and there
they are *cheaper* — the element already has a `LayerTransform` to add the delta to
(`VectorLayer.swift:164-170`).

### An erase punch is a stroke and moves like one

There is **no `.erase` element kind**. An eraser is a `VectorStroke` with `composite == .erase`, and
the reason is on the type (`VectorLayer.swift:9-11`): *"A mode on `VectorStroke` rather than its own
element type, so an eraser gets interpolation, liquify and point decimation for free."* This feature
is the fourth operation to inherit it for free, and it should.

**The rule: `.erase` strokes are split and moved by exactly the same centreline rule as paint
strokes, and `collectResidueGarbage()` runs after the commit.** No branch.

The alternative — leave punches where they are — is rejected concretely, not by preference. A punch
masks only what is *beneath it* in the list (`collectResidueGarbage`, `VectorLayer.swift:3137`),
so ink moved out from under a punch **heals**: the hole the artist deliberately erased closes up,
and a new hole opens in whatever the punch is now sitting on. Worse, the stranded punch then has
nothing beneath it, so the next erase's garbage collector deletes it outright — and the healing
becomes permanent rather than something one undo press reverses.

Moving the punch has its own cost and it is named rather than argued away: **a punch that lands on a
new backdrop punches a hole the artist did not draw.** That is real. It is bounded by three things —
the punch travels with the ink it was punching, so its intended victim is still under it; a punch
that lands on nothing is collected; and `supportsCleanCut` (`VectorEraser.swift:243-254`) means the
common hard-round, full-opacity eraser mostly *splits* rather than retaining a punch at all, so most
drawings have few punches to move. Stage 1 accepts it and pins the behaviour with a test.

This is an artefact of *this* codebase's retained-punch decision, not of the feature. Illustrator
and CSP both cut vector geometry outright and have no punch object to strand.

### Identity: fresh ids, in-place splice, tags inherited

**Both pieces mint fresh `UUID`s.** That is what Modes 2 and 3 already do (`piece.id = UUID()`,
`VectorLayer.swift:3019` and `:3045`). The tempting alternative — the stationary piece keeps the
parent's id — buys nothing: since BRUSH.md §4 separated the two, dab phase and the RNG sequence come
from `VectorStroke.seed` (`dabRandom`) rather than from the id,
and both pieces carry the parent's `seed` by being copied above, so renders
are unaffected; and it makes "which one is the original" a coin flip the moment a lasso cuts one
stroke into three.

**The pieces replace the parent in place.** `_elements.replaceSubrange(index...index, with: pieces)`
— `cutToIntersection`'s own splice, applied in descending index so an earlier one cannot invalidate
a later one (`VectorLayer.swift:4847`). Two things are forbidden:

- **Do not append the moved piece to the end of the list.** Appending puts it above every `.erase`
  punch, so a hole punched in that stroke silently stops applying — a punch masks only what is
  beneath it.
- **Do not route through the `strokes` kind-filtered setter.** It gathers the whole bucket back at
  the first stroke's index (`splicing`, `VectorLayer.swift`), which is order-stable only for
  a *contiguous* bucket, and strokes are interleaved with `.erase` punches and text by construction.
  `ADD_TEXT.md` §3 stage 3 records the identical caveat for text and reaches the identical
  conclusion: **the whole `elements` array is what undo swaps.**

**`Kind`'s rawValues are untouched by this feature and stay untouched.** `fill = 0, image = 1,
video = 2, text = 3, stroke = 4` today — `video` joined the enum since this was written, but `.stroke`
is still highest (`VectorLayer.swift:1615-1621`) — governs `insertionIndex` only — where a *newly
added* element belongs (`VectorLayer.swift:1642`). An in-place replacement never calls it. So
`ADD_TEXT.md` §3 stage 3's load-bearing
rule — *"keeping `.stroke` highest is what makes a brush stroke drawn after an erase still land at
the end of the list"* — is not merely preserved by this feature, it is not touched by it.

**`motionGroupID` is inherited by both pieces, and this needs no code.** A piece is built by copying
the parent (`var piece = stroke`), and the field's own doc already claims this outcome
(`VectorLayer.swift:38-41`): *"A field, not a side table, so it survives copy/duplicate/split/undo
automatically and a cut piece keeps its parent's tag."* Splitting a tagged stroke gives two strokes
in the same motion group, which is right — they are still the same limb. The known wart is unchanged
and not worsened: a fill has no `motionGroupID` at all (`VECTOR_INTERPOLATION.md` items 11/41), so a
fill chunk cut out by the lasso cannot carry a tag either, exactly as it could not before.

### The lifecycle is the raster floating piece, generalised — not a new session type

The owner's ruling (§5.3) describes a lifecycle: *"the part that is lassoed should be in a temporal
non commit stage with move nodes. You can move it freely, and when it bakes it should clear on
commit."* **That lifecycle is already built and shipped, for raster selections, and the vector path
should adopt it rather than grow a parallel one.**

`FloatingPiece` (`SelectionModels.swift`) is a lifted, uncommitted piece of content with its
own `FloatingTransform` and `TransformMode`. `FloatingPieceOverlayView` draws the dashed box, the
four corner and four edge handles and the rotate knob, and commits on a tap outside
(`handleTapOutside`, `FloatingPieceOverlayView.swift:358`). `commitFloatingPieceIfNeeded()` bakes it
(`SelectionModels.swift`) and is reached from `commitAllInteractiveState()`
(`Models/CanvasManager.swift`), so a tool switch, a layer or frame change, a save and app
backgrounding all settle it with no per-caller retrofit. `CanvasView.updateFloatingOverlay()` even
places the overlay at the **source layer's** z-position rather than above everything
(`CanvasView.swift:1552-1568`), which is the detail nobody would think to build twice.

And the single bit `floatingPiece != nil` is already consulted in a dozen places that all want to be
true for a vector float too: the selection overlay stops capturing gestures
(`CanvasView.swift:1535`), the fill tool's lasso yields (`:1522`), the pinch/pan gates defer
(`:832, 915, 1667-1689`), the Move button lights (`TopToolbar.swift:51, 103`), and `DrawingView`
swaps in the Move bottom bar (`DrawingView.swift:114, 154`). **Growing a second "something is
floating" flag means auditing every one of those and getting one of them wrong.**

**Exactly one thing does not generalise, and it is the payload.** `FloatingPiece` holds
`pieceImage: UIImage`, `baseSize` and `remainderPreview: UIImage?` — two bitmaps, the second of them
**canvas-sized**, produced by `PixelOps.maskedPiece` and swapped into the source layer by
`bakedImageToDisplay` (`CanvasView.swift:2021`). Adopting *that* verbatim is the one thing this
feature must not do, because it is `beginMove()`'s rasterization wearing a different hat.

So: **`FloatingPiece` gains a `content` enum; everything else on it is already kind-agnostic.**

```
enum Content {
    case raster(pieceImage: UIImage, baseSize: CGSize, remainderPreview: UIImage?)
    case vector(movingElementIDs: Set<UUID>, preview: UIImage, baseSize: CGSize,
                snapshot: [VectorElement])
}
```

Three notes on the vector case, and each is a saving rather than a cost:

- **There is no `remainderPreview`.** The "hole" the source shows is the moving pieces being skipped
  by the flatten — `suppressedElementIDs` (§1's suppression set) — which costs a `Set<UUID>` where the
  raster path costs a canvas-sized `UIImage`. This is the §4 rule 3 position reached for free.
- **`preview` is bbox-sized and rendered exactly once, at lift.** The overlay's existing
  `pieceImageView` takes it unchanged, so `FloatingPieceOverlayView` needs **no vector branch at
  all** — it draws a bitmap either way. The *model* stays vector; only the drag preview is pixels,
  and it is replaced by a real re-stamp the moment a nudge lands. That is the same bargain every
  transform box in every editor makes, and the same one `ADD_TEXT.md` §4 rules 1-2 strike for text:
  the backing store is the object's own box, never the canvas.
- **`snapshot` is the pre-split display list**, held for the undo rule below.

`commitFloatingPieceIfNeeded()` grows a two-arm switch and nothing else changes.

### Undo: one step per nudge, and the first nudge carries the split

The owner ruled **"Four — one per nudge"** (§5.2). A *nudge* is one gesture — touch-down to
touch-up — not one `.changed` event, and the distinction is the whole of the rule this project has
learned twice: `setVectorTransform` before `b100d65` pushed a step per gesture-`.changed` event, and
`ADD_TEXT.md` §3 stage 4 found that a per-drag `recordUndo` *underneath* an enclosing session is a
**dead** entry. Neither failure is per-nudge; both are per-delta or per-nothing.

**The gesture-end seam already exists on the sibling overlay** — this paragraph is the plan; the
table right below is what actually shipped, and the two disagree about *how* (TODO(45), 2026-09-11).
`ObjectTransformOverlayView` carries `onHandleDragBegan`/`onHandleDragEnded` (renamed from
`onGestureBegan`/`onGestureEnded`), wired at `CanvasView.swift:300-307` to `beginObjectTransformDrag`/
`endObjectTransformDrag`, not to `beginStructureGesture`/`commitStructureGesture` as this paragraph
proposed — `endObjectTransformDrag`'s own comment says so: *"One gesture, one nudge, one undo step. No
`commitStructureGesture`."* The float's own path took the direct one-step-per-nudge shape the table
below describes (`nudgeVectorFloat`) rather than copying the bracket. `FloatingPieceOverlayView` has no
such pair — every one of its handlers falls into `default: break`
on `.ended` (`FloatingPieceOverlayView.swift:272, 293, 326, 345`) — so `updateFloatingPose`
(renamed since; `SelectionModels.swift:986`) writes a transform and records nothing, ever.

**The shape, and the reason it is not the obvious one:**

| moment | model | history |
|---|---|---|
| **lift** | snapshot `elements`; split; suppress the moving ids; render the bbox preview | **nothing** |
| **nudge 1** (first gesture end that actually moved something) | write the translation into the moving pieces; run `collectResidueGarbage()` | **one step**: before = the **pre-split snapshot**, after = the split-and-moved array |
| **nudge N > 1** | write the delta | **one step**: whole-array before → after |
| **bake** (tap outside, tool switch, layer change, save) | clear the suppression set, clear the selection, one `invalidate()` | **nothing** |
| **abandoned** (lift with no nudge, then anything that commits) | restore the snapshot verbatim | **nothing** |

**The bake registers nothing, and that is the counter-intuitive part.** After the last nudge the
display list is already correct — every nudge wrote it — so committing only tears the float down.
An earlier draft of this document had the bake carry the one atomic step; that is wrong under the
owner's ruling, because the nudge steps would then sit *underneath* a bake step and undoing the bake
would strand four dead entries whose next press restores a transform into a float that no longer
exists. `ADD_TEXT.md` §3 stage 4 is that exact failure, one level down.

**Undoing past the first nudge cannot leave a half-cut stroke, and this is why the split lives in
nudge 1's step rather than at lift.** Nudge 1's "before" is the array as it stood *before the split*,
so one press of undo un-splits and un-moves together, atomically. There is no reachable history
state in which a stroke is cut in two and neither half has moved.

**A nudge is undoable while floating**, which is what the ruling actually asks for — the artist
nudges four times, presses undo, and watches the last nudge come back while the box stays up. That
works because each nudge's step is a real model step the moment its gesture ends. The float's own
`FloatingTransform` is therefore **reset to identity at every gesture end**: the pieces *are* where
they are, and the box simply re-fits their bounds. One source of truth, so an undo cannot desync the
box from the geometry.

**During a drag, nothing is recorded and nothing is rasterized** — the overlay assigns one
`CGAffineTransform` to its image view, exactly as it does today for raster. §4 rule 2 is unchanged.

**`finalizePendingGesturesForHistoryAction` gains the float's arm**, in the shape the fill, the
shape and the text already use (`CanvasManager.swift:2278-2312`): **a nudge with the finger still
down is discarded** (the fill's and the text handle's rule — the drag has recorded nothing yet, so
there is nothing to keep), then `history.undo()` reverts the last completed nudge. Note that this
method mentions `floatingPiece` **nowhere** today, so undo while a *raster* piece floats already
reaches past it — a pre-existing inconsistency this ruling exposes rather than creates, and one the
raster path should inherit the fix for.

**`refreshUndoRedoState` needs no float term** (`CanvasManager.swift:3934`), and the difference
from the fill and the shape is worth stating: those are *lifted but unrecorded*, so the Undo
affordance has to be lit by hand. A float's nudges are already on the committed stack, so
`history.canUndo` is already true. A float with **zero** nudges has genuinely changed nothing an
artist would want back, and `canUndo` correctly reflects whatever came before it.

**The cost of the ruling, stated rather than hidden.** Four nudges is four whole-array swaps instead
of one. That is the same currency every vector edit already spends — a brush stroke, a fill, an
erase and a text commit each register one — and `UndoHistory`'s budget is now device-derived with a
memory-pressure trim (session 55), so the failure mode is a graceful trim of the oldest steps. If a
nudge-heavy session ever pushes it, the cheap fix is a translation-only step for nudges 2..N holding
two offsets rather than two arrays, which is the two-affine shape `closeVectorTransformBracket`
had before it was deleted with the rest of the whole-layer mechanism (`d8d7ba8`; TODO(45)). **Do not build that first**: one mechanism, used the way every other
edit uses it, is worth more than a second undo shape saved against an unmeasured cost.

**The whole-layer transform does not yet obey this ruling, and now it should.** Session 56's bracket
closes when `isVectorTransforming` goes false — when the artist *leaves* Move mode — so four nudges
of a whole vector layer are one step today, and its own session-log entry left exactly this question
open for the owner. The owner has now answered it for both. Bringing `setVectorTransform` into line
means closing and re-opening the bracket at each gesture end, which is `objectTransformChanged`
gaining the gesture-state argument it does not currently take (`CanvasView.swift:1447-1463`). **It is
not part of this plan** — it is a two-line change to another feature's code and it belongs to
whoever owns that — but the ruling covers it and this paragraph is where that is recorded.

### The move nodes must not shrink with zoom, and the fix is already in flight

The owner asked for "move nodes". `FloatingPieceOverlayView`'s handles are `TransformHandleView`, a
fixed `24×24` frame (`TransformOverlaySupport.swift:39-51`) living inside `CanvasView`'s
**transformed** `container` — so they shrink as the artist zooms in and grow as they zoom out.
`ADD_TEXT.md` §1 names this explicitly (*"Do not copy `TransformHandleView`'s fixed 24×24 … it
carries the unfixed shrink-with-zoom bug that produced 'faint blue line, does not have nodes in
it'"*), [BUGS.md](../BUGS.md)'s cleanup list records it, and it is the owner's own live report in
TODO.md's move-tool item (d).

**The correct implementation exists**: Add Text Stage 4's `Views/TextTransformOverlayView.swift`
(`442dc16`) — a non-warped sibling view pinned to the container, every dimension
`screenPoints / canvasScale` pushed from the coordinator on each transform change, nearest-within-reach
hit testing, raw `touchesBegan/Moved/Ended` so a drag bites on the first pixel.

**This feature must not ship a third fixed-size overlay, and it must not do the port either.** A
branch is porting `ObjectTransformOverlayView` onto the Stage 4 pattern right now, and
`FloatingPieceOverlayView` is the other half of the same [BUGS.md](../BUGS.md) cleanup entry. Stage 1
therefore **adds no handles of its own**: it reuses `FloatingPieceOverlayView` exactly as it stands
and inherits the handle-size fix when that convergence reaches it. If stage 1's device check shows
the nodes shrinking at 0.3× zoom, that is the already-filed bug arriving on a second tool — report
it as such, do not fix it here.

### Interpolation: out of scope, and the guard already exists

A derived cel is already refused, and it must keep being refused: an in-between stores an
`InterpolationRecipe`, not ink, so there is no display list to split. The guard used to be spelled
again in `toggleMove()` (`TopToolbar.swift`) but is not any more — both lifts now go through
`CanvasManager.activeVectorMoveTarget()` (`Models/CanvasManager+LassoMove.swift:1458`), which raises
`CanvasNotice.cannotMoveDerivedFrame` at line 1463. Reuse that guard verbatim.

On a **keyframe**, splitting a stroke changes the stroke count, which changes correspondence. What
that costs is bounded and is already written down (`VECTOR_INTERPOLATION.md` §3.4): tier 0 is a
*1:1* arc-length match, and *"`N:M` falls back to the point-cloud path, which also refuses any frame
holding a fill or a placed image."* So the honest statement is:

- **Splitting a stroke on a keyframe can demote that pair from the 1:1 tier to the point-cloud
  tier**, which is a quality change in an existing feature, not a correctness failure — and it is
  the same demotion the *eraser* already causes every time it splits a stroke on a keyframe. This
  feature adds no new hazard.
- **Splitting a fill costs nothing at all**, because the point-cloud path already refuses any frame
  holding a fill.
- **Recipes are derived, not stored.** Nothing needs migrating; the next evaluate re-registers
  against whatever the display list now holds.

Out of scope, and safe. One test asserts a split cel still evaluates rather than trapping, and that
is the whole obligation.

---

## 2. Why the rejected alternatives were rejected

**Reuse `beginMove()` — rasterize the vector cel, lift pixels, move them.** It is the shortest
diff and it would work on the first try. It also destroys the layer: `beginMove` flattens through
`PixelOps.rasterize` and `commitFloatingPieceIfNeeded` lands the result in `Cel.raster`
(`SelectionModels.swift`), so the artist's vector strokes become pixels on a
layer still labelled `.vector`. The owner's whole complaint is that a vector layer is not behaving
like one. This was also not hypothetical — it is what `beginDuplicate()` did until item (33) gave
it a vector arm (§0).

**Build the whole thing on `CGPath` booleans, strokes included.** Attractive: one algorithm for
both kinds. It fails because a `VectorStroke` is not a region — it is a centreline plus a brush, and
its ink is produced by re-stamping (`VectorLayer.swift:16-19`). Converting a stroke to an outline
path to intersect it discards pressure, dynamics, scatter, the dab lattice and the brush
itself; the piece that came back could never be re-cut, re-warped by interpolation, or re-rendered
at another resolution. That is "convert to outlines", which `ADD_TEXT.md` §3 stage 6 correctly files
as a *deliberate, one-way, opt-in* operation.

**Use `VectorEraser`'s probe-and-bisect walk (`coveredSpans`) instead of `splitRuns`.** It is the
more powerful machine and it is the wrong one. `coveredSpans` steps probes at the eraser's smallest
radius because a *footprint* can enter and leave a single segment several times
(`VectorEraser.swift:116-171`); a polygon membership test is one boolean per point, and
`splitRuns`' doc says exactly why one bisection per sign change suffices
(`StrokeGeometry.swift:925-927`). Using `coveredSpans` would multiply the probe count by the ratio
of segment length to eraser radius for no additional correctness, and would need a `probeStep` that
a lasso does not have.

**Inset the cuts with `conservativeCuts`, for consistency with the eraser.** The inset exists to
hide a cut *under a retained alpha punch*. There is no punch here, so the inset would open a visible
gap of half a stroke-width on each side of the cut — the artist would lasso a line, move it, and
find both halves shorter than the line was. Consistency with a mechanism whose precondition is
absent is not consistency.

**Nil the lattice on both pieces, as Modes 2 and 3 do.** Those modes *remove* geometry, so a piece
"re-stamps from its own first sample rather than inheriting the parent's lattice, which would keep
drawing dabs just cut away" (`VectorLayer.swift:1148-1150`). A move removes nothing. Nil-ing the
stationary piece's lattice re-phases every one of its dabs and re-rolls a scattering brush's
pattern, so the half the artist did **not** touch visibly changes — the precise defect `DabLattice`
was built to prevent.

**Extend `clearSelectionPixels`' `clipPath(_:excluding:)` to do the fill split.** That helper
concatenates two paths and leans on the even-odd rule to make the overlap read as a hole
(`SelectionModels.swift:422-427`). It is not a boolean and cannot be made into one: it produces no
"inside" half, cannot answer whether the result is empty (its doc comment claims a nil return the
code does not have), and its output's *shape* depends on every downstream reader remembering to pass
`.evenOdd`. Core Graphics' own boolean returns a fill-rule-normalised path — **measured** in §1, both
rules agreeing to the pixel — which removes that whole class of coupling.

**Split a fill's disjoint components into separate elements.** `bar - notch` returns one path with
two subpaths, and keeping it that way matches the gesture: one lasso, one chunk. Splitting into n
elements is Illustrator's *Release Compound Path*, it multiplies the display list on every move, and
it changes what a subsequent undo swap has to reconcile. Nothing in the ask asks for it.

**Select by ink rather than centreline, in stage 1.** Rejected for stage 1 only, with §1's four
reasons — the deciding one being that the eraser already answers the same question by centreline and
the owner accepted it, so shipping the opposite answer in a second tool creates a disagreement the
artist has to learn. It is listed in §3 stage 4 as a real follow-up, not as a closed door.

**Text: move it if the loop touches it at all.** A loop around one word drags the paragraph. The
artist's gesture named a region and the answer moved something far larger, with nothing on screen to
explain why.

**Text: move it only if the loop wholly contains it.** Silently leaves a title behind because the
loop clipped one corner. Of the two failure directions, silent non-selection is the worse: the
over-selection at least shows the artist what happened.

**Leave `.erase` punches where they are.** Moving ink out from under a punch heals a hole the artist
deliberately made — and then `collectResidueGarbage()` deletes the now-orphaned punch
(`collectResidueGarbage`, `VectorLayer.swift:3137`), making the healing permanent rather than one undo press away.

**Hang the undo off `isVectorTransforming`'s `didSet`, copying `b100d65`.** That bracket stores two
affines and its own doc says that is sufficient *because a transform touches nothing else in the cel*
(`CanvasManager.swift:361-366`). A lasso move rewrites the display list. Copying the mechanism would
mean storing a display-list snapshot in a structure named and documented as a transform pair.

**A `recordUndo` per drag *delta*.** `setVectorTransform`'s pre-`b100d65` defect — hundreds of steps
for one gesture. A step per *nudge* is the owner's ruling and is a different thing entirely: a nudge
is one gesture, touch-down to touch-up, and the seam that reports it already exists
(`ObjectTransformOverlayView`'s `onHandleDragEnded`, renamed from `onGestureEnded`,
`CanvasView.swift:306-308`).

**Let the bake register the atomic step, with the nudges underneath it.** This is what an earlier
draft of this document specified, and the owner's §5.2 ruling rules it out. Four nudge steps sitting
below one bake step means undoing the bake strands four **dead** entries — `ADD_TEXT.md` §3 stage
4's finding exactly, where undo commits the session, reverts it, and leaves a step whose next press
restores a transform into a float that no longer exists. The bake must register **nothing**, because
after the last nudge the model is already correct.

**Coalesce the four nudge steps into one at bake time.** Preserves atomicity and satisfies nothing:
the owner asked for four presses for four nudges, and they asked having been shown the alternative.
It would also need a "pop the last N and replace them" operation `UndoHistory` does not have and
should not grow.

**Apply the split at lift with no step, and let the bake carry it.** The split has to be *somewhere*
on the stack, or an artist who nudges once and undoes gets the move back but keeps the cut. Putting
it in **nudge 1's step** — its "before" is the pre-split snapshot — makes one press un-split and
un-move together, and leaves no reachable state in which a stroke is cut in two and neither half has
moved. Nothing else on the stack has to know the split happened.

**Apply the split at commit rather than at lift.** It sounds safer — nothing is written until the
artist means it — but it forces the live preview to render a stroke that does not exist yet, split
into halves, one moving. Applying at lift makes the preview "the normal render, minus a suppressed
set, plus one bbox-sized bitmap", which is machinery that already exists. The safety is bought back
by the rule that a float abandoned without a nudge restores the snapshot verbatim.

**Grow a `lassoMove` session on `CanvasManager` beside the floating piece.** The owner's ruling
describes `FloatingPiece`'s lifecycle in their own words, and a second "something is floating" flag
means auditing the dozen places that already read `floatingPiece != nil` — the selection overlay's
gesture capture, the lasso fill's tie-break, three pinch/pan gates, the Move button's highlight, the
bottom-bar swap — and getting one of them wrong. The right change is a `content` enum on the piece
that already exists.

**Adopt `FloatingPiece`'s payload as well as its lifecycle.** `pieceImage` and `remainderPreview` are
bitmaps and the second is canvas-sized (`PixelOps.maskedPiece`). Carrying vector content in them is
`beginMove()`'s rasterization with extra steps. The vector case's "remainder" is a `Set<UUID>` the
flatten skips, and its `preview` is bbox-sized and minted once.

**Build the vector float its own handle overlay.** `FloatingPieceOverlayView` draws a bitmap, and the
vector preview is a bitmap, so it needs no branch. A third overlay would also be a third copy of
`TransformHandleView`'s fixed `24×24` — the shrink-with-zoom bug the owner has already reported once
(TODO.md move-tool item (d)) and which a branch is currently fixing on the sibling overlay.

**A `formatVersion`, or any persistence change at all.** There is none: a split produces
`VectorStroke`s and `VectorFillElement`s, which are exactly what the display list and
`VectorCanvasData.ElementData` already hold (`VectorLayer.swift:6433`). **This feature adds no
new persisted type, no new discriminator, and no new file.** An older build opening a project
containing split strokes sees strokes.

---

## 3. Staged delivery

Each stage merges to `main` on its own and is usable on the owner's iPad. Follow the multi-session
protocol in [CLAUDE.md](../CLAUDE.md): one worktree per stage, and a new *test* file needs a hand-written
`project.pbxproj` entry with an id derived from the file's own name — plus the duplicate-id check
after any rebase that touches that file.

The spine is: **strokes first** (the owner's core ask, and the part with existing machinery), **fills
second** (small, and independently useful), **the whole objects third**, **polish fourth**.

**Stages 1–3 — shipped 2026-08-22, in one branch.** The plan below split them by element kind;
they merged, because the expensive part is splitting the display list at all and the rest is a
`CGPath` boolean and a centre-point test. §0 is the inventory of what landed. Six things came out
different from the plan, and each is worth naming:

- **No `Engine/LassoSelectionGeometry.swift`.** The split lives on `VectorCanvas` beside
  `cutAlongFootprint`, because it is a display-list operation and every piece of geometry it needed
  was already in `StrokeGeometry`. The one genuinely new primitive is `membershipRuns`, and it
  belongs beside `splitRuns` — which is now written in terms of it.
- **No `content` enum on `FloatingPiece`.** A vector float is a different animal: it holds ids, not
  a bitmap, and its geometry is already in the cel. It got its own `VectorFloat`, and the raster
  piece was left alone.
- **The box is `ObjectTransformOverlayView`, not `FloatingPieceOverlayView`.** The vector float
  wants exactly the whole-layer Move box, which is already model-side and already tested. It first
  borrowed it through `allowedHandles`, holding the box to its move band; since the scale and rotate
  nodes shipped it borrows the box whole and adds nothing.
- **A drag writes nothing at all** — not even the live transform. The plan had
  `updateFloatingTransform` writing per delta; a `@Published` write per touch-move is a whole SwiftUI
  pass on a gesture built specifically not to have one, so the live value is held in the coordinator
  and the model learns it once, at the gesture's end.
- **Every nudge maps the elements as the *lift* produced them**, not the ones currently in the list.
  Absolute rather than incremental: it cannot accumulate rounding over a hundred small drags, and it
  makes a nudge idempotent, which is what lets the undo step be a plain whole-array swap.
- **`collectResidueGarbage()` is not run by a nudge.** The plan wanted it inside each step. It would
  delete a punch the artist can still put back with one more drag, so it is left to the eraser's own
  commit path, where it already runs.

**Explicitly still not done:** ink-based membership; the handle-size port; bringing
`setVectorTransform` onto per-nudge undo; and per-nudge undo for the **raster** Move — see stage 4,
where it is now the largest remaining item rather than a footnote.

**Uniform scale and rotate shipped separately**, after the owner reported the missing nodes: *"the
move tool on vector layer does not have any move nodes for rotate or scale."* The whole-cel box had
always had them; only the lassoed float was restricted. The restriction was one argument, and
discharging it was four lines in `mapping` plus the exactness argument above — no per-sample width,
no `VectorSample` migration, no lattice re-walk, no Codable change. None of Freeform, the box-only
rotate knob, flips or Distort can go through `mapping(_:throughSimilarity:)`: `LayerTransform` holds
one scale and one rotation and cannot express a per-axis stretch, a negative determinant or a
homography.

**This paragraph used to end "they need a quad, which is a model type this stage deliberately did not
introduce", and two of the four have since disproved it.** Flips shipped in stage 2 as one
`CGAffineTransform` on the float (`VectorFloat.mirror`), and Freeform shipped in stage 3a as **one
extra scalar** on the box (`ObjectTransformFrame.aspect`) plus a second mapping function. A quad is
what *Distort* needs — four corners moving independently is a homography and nothing smaller — and
generalising from it to the whole list overstated the cost of the two cheapest members by a model
type each. The box-only knob is the remaining unbuilt one and it needs no quad either — it is a second
**angle**, and §5.20's ruling that a stretch made about a hand-turned box stores the axis it was made
about makes the pair a *general affine* and still not a homography.

**Stage 4 — the follow-ups, independent small branches.** Each stands alone; none blocks the others.

- ~~**Rotate and scale a lasso selection**~~ — **done**, see §0. There was no re-phase to accept: the
  walk is similar to itself once `VectorStroke.size` scales with the geometry.
- ~~**Freeform**~~ — **done**, stage 3a, see §0. It needed one scalar on the box and a second mapping
  function, not the quad this list assumed.
- ~~**Flips**~~ — **done**, stage 2, as one affine on the float.
- ~~**The box-only rotate knob**~~ (stage 3b) — **done, all three phases**, on §5.19–22. A yellow knob off
  the box's *bottom* edge writes `ObjectTransformFrame.boxAngle`, which is **chrome**: `drawnAngle`
  (`transform.rotation + boxAngle`) is the single place the two are added, and no geometry path reads
  it, so the lift invariant holds and the knob's own drag arm returns `transform: start` bit for bit.
  No undo step (§5.21), written straight onto the float by `CanvasManager.turnVectorFloatBox(to:)`.
  Reset leaves it alone — §5.16 and §5.21 meet there, and both point the same way.
  **Phase 2 is §5.20's second stored angle**, `ObjectTransformFrame.stretchAxis`, and it un-greyed
  Freeform. `ObjectTransformDrag.stretched` now measures from the *drawn* box rather than from
  `start.rotation`, and records the axis it pulled along;
  `VectorCanvas.affine(from:aspect:stretchAxis:pivot:)` builds `R(ρ+φ)·S·R(−φ)` from it. The two
  angles are exact opposites in what they touch: **`boxAngle` draws and never maps, `stretchAxis` maps
  and never draws.** Two poses reduce to the pre-phase-2 expression and are written out rather than
  computed — `φ == 0`, and `aspect == 1`, where a scalar commutes with a rotation — which is what
  keeps every unstretched document bit-identical and keeps `applyToVectorFloat`'s exact `aspect != 1`
  dispatch honest.
  **Phase 3 is §5.22**, and it is what makes the hand-fit fit: `contentSize` and the new
  `ObjectTransformFrame.contentOffset` are a live function of `boxAngle`, measured by `MoveBoxInk` in
  the box's own frame `B⁻¹·L·Mirror`. `ρ` cancels out of `B⁻¹·L`, so the green knob is free; two poses
  reduce to `R(−β)` exactly and are written out, `aspect == 1` and `boxAngle == stretchAxis`, which
  include the pose at rest — where the fit returns the lift's own box to the bit.
  `CanvasManager.fittedFrame(of:at:)` **returns** a frame and writes nothing, so `contentSize` is
  still assigned only at the two lifts and the offset has no route into any map. The re-fit runs per
  touch-move: `MoveBoxInk` takes a convex hull per element at the lift, which measured 2.223 ms a
  frame down to 0.401 ms on a 24,000-sample cel.
- ~~**Placed images holding a stretched shape**~~ (3c) — **done, 2026-09-02**, see §0. Three stored
  fields beside `VectorImageElement.transform` and one shared compose-and-decompose arm; it closed
  Mirror as well as Freeform, since both wanted the same field. Text reached both Mirror and Freeform
  on 2026-08-27 (stage 3d) without needing 3c's stored field, because a `TextFrame` already carries
  four free corners.
- ~~**Distort**~~ (stage 5) — **done for the raster floating piece 2026-09-02 and for a lassoed
  drawing 2026-09-06**; see §0 for both. It is the one member of this list that really did need a
  quad, and it stores one. The ink tier's boundary was KEYFRAMES.md §8's measurement — a homography's
  local scale spans 1.3x-8.5x across one quad, so a scalar `VectorStroke.size` has no right value —
  and §4.2's rest-space dab bake discharged it on the same day the raster tier shipped, which is why
  the refusal outlived its own argument by four days. **What is refused now is a placed image or a
  video**, per float, with one sentence. **A projective quad keyed across frames is still not built**:
  that is KEYFRAMES.md §8 stage 5b, and `PoseQuad.affineOrLinearised` is what stands in the way.
- **Ink-based membership behind a setting**, if the owner says the centreline rule feels wrong on
  thick lines — the named, deferred option §1 keeps on the board rather than deleting. It should
  move the *eraser* with it, since the argument for the centreline is that the two tools agree.
- **Bring `setVectorTransform` onto per-nudge undo.** The owner's §5.2 ruling covers the whole-layer
  transform too, and session 56 shipped one-step-per-*session*. It is a gesture-state argument on
  `objectTransformChanged` (`CanvasView.swift:1447-1463`) and a close-and-reopen of session 56's
  bracket. **Belongs to whoever owns that code, not to this feature.**
- **Give the raster floating piece the same undo granularity** — one step per nudge — and give
  `finalizePendingGesturesForHistoryAction` its float arm, which it still lacks for raster. The
  owner ruled on 2026-08-22 that raster Move inherits both new rules; **the selection half shipped
  and this half did not**, and the reason is worth stating rather than leaving as an omission. A
  raster nudge changes only `FloatingPiece.transform`, which is transient UI state and not in the
  document, so a step per nudge means transient steps — and the moment the piece bakes, the bake step
  sits on top of them and its undo restores the pre-move cel, leaving every step beneath it dead
  (§1's own argument against a preview design, in a new costume). Making it work means the bake
  step's undo **re-creating the float** at its last transform, which is a second feature: it changes
  what a raster Move retains in history from one canvas-sized pair of images to two, on a stack whose
  budget is already device-derived. It wants its own branch and its own measurement.
- **Port `FloatingPieceOverlayView` onto the Stage 4 handle pattern**, the other half of
  [BUGS.md](../BUGS.md)'s duplicated-overlay cleanup entry. A branch is doing
  `ObjectTransformOverlayView` now; this one follows it.

---

## 4. Performance rules

The measured trap ([BUGS.md](../BUGS.md) "capped at ~19 fps", `StrokeCanvasView.refreshDisplay`'s `.overlay`
branch) has three ingredients: a **canvas-sized** allocation, **per input event**, plus two
canvas-sized `draw(in:)` calls — MEASURED on the owner's iPad 9 in Release at **53.8 ms a dab** on a
vector layer at 4096², against 4.0 ms on raster. This feature must break all three, and the second
measured figure is even more to the point: [PERFORMANCE.md](../PERFORMANCE.md) item 10 measured the
Mode 3 eraser's live drag at
**94.6 ms per cutting sample**, because a cut invalidates the cache and re-stamps a ~150-element
layer. **That is the number that says cutting must never enter a drag loop**, and it is why the
split here happens exactly once.

1. **The split runs once, when the float is lifted.** Not per input event, not per drag delta, and
   **not when the lasso itself is finished** — the artist may draw a loop and never press Move, and a
   loop that silently cut every stroke it crossed would be a trap. One split, one invalidate.
2. **The live drag writes one `CGAffineTransform` and rasterizes nothing.** The moved pieces are
   drawn into an overlay whose backing store is **the pieces' own bounding box**, never the canvas —
   the position `ADD_TEXT.md` §4 rule 2 reaches for text, for the same reason. A 60 Hz drag assigns
   a transform. This is what `FloatingPieceOverlayView` already does: `layoutFromPiece()` sets
   `pieceImageView.transform` and touches no pixels (`FloatingPieceOverlayView.swift:152`).
3. **The float's `preview` bitmap is minted once, at lift, at the pieces' bbox** — never at canvas
   size, and never again during the float. This is where the vector case is *cheaper* than the raster
   one it borrows from: raster's `remainderPreview` is a canvas-sized `UIImage` from
   `PixelOps.maskedPiece`, and the vector equivalent is a `Set<UUID>` the flatten skips.
4. **Never call `VectorCanvas.render()` during the drag.** That is item 10's 94.6 ms, and it is a
   whole-layer re-stamp on a path with no Metal variant.
5. **Two `invalidate()` calls per float, plus one per nudge.** One when the suppression set is
   populated at lift, one at bake, and one per nudge because a nudge really does change the display
   list. That is the honest cost of the owner's per-nudge ruling, and it is bounded by the number of
   *gestures*, not by frames: four nudges is four invalidations across however many seconds the
   artist took, against the 60-per-second a per-delta design would have cost. Every bump cascades
   into `RasterizeKey`, `LayerContentVersion`, `SandwichKey` and both upload caches, each costing a
   canvas-sized flatten and an LRU eviction — so **do not let a nudge fire on a gesture that moved
   nothing**, which is the tolerance test `vectorTransformsAreIndistinguishable` ran before it was deleted
   with the rest of the whole-layer mechanism (`d8d7ba8`; TODO(45)) applied to a translation.
6. **Membership testing is prefiltered by the spatial index.** `strokeIndex().segments(near:)`
   against the **loop's bounding box** — the query is the size of the loop, not the size of the layer
   (`StrokeSpatialIndex.swift:4-11`). A small loop on a dense drawing must not touch every element.
   Only elements the index returns get the per-sample walk.
7. **The lasso path is mapped into layer-local space once**, via `VectorCanvas.localPath(fromCanvas:)`
   (`VectorLayer.swift:2589`), and the *local* path is what every probe tests against. Mapping per
   probe would put a matrix multiply inside the 40-iteration bisection.
8. **Budget the boolean, and know when it is skipped.** MEASURED (Mac, `swiftc -O`, 2026-08-21):
   0.86 ms + 1.27 ms for an 8000-point fill against a 1500-point loop; 0.20 + 0.29 ms at 2000 vs 400.
   INFERRED for the iPad 9: several times that, so a layer with a dozen large fills could reach tens
   of milliseconds — **once, at lift, where a one-frame hitch is acceptable and a per-frame one is
   not**. The `isEmpty` fast paths (§1) skip both calls entirely for a fill the loop misses or
   wholly contains, which is the common case.
9. **`CGPath.contains` is the cost model for strokes.** MEASURED 3.6 µs per probe against a
   400-point loop (Mac). One probe per stored sample plus 40 per crossing, over the elements the
   spatial index returned. A 200-sample stroke with two crossings is ≈1.0 ms. This is the figure to
   re-measure on device if the lift ever feels slow, and the reason a *finer* loop costs more
   than a coarse one.
10. **No new cache entries, no new persisted type.** The pieces are `VectorStroke`s and
   `VectorFillElement`s; nothing new is minted, cached or written. What `CompositorBudget` and
   `PixelOps.RasterizeCache` see is rule 5's invalidations and nothing else.
11. **Measure in Release on the device.** Debug measured 62× slower on the alpha-mask path;
    `CompositorBudget.hasHeadroom` returns true whenever `os_proc_available_memory()` is 0, which is
    the simulator, so the memory valve never closes there. Stage 1's device check is not optional.
12. **The raster lift and set-down run on their own lanes, never on main** (built Dec 7; BUGS.md Dec 6 MEASURED ~100 ms
    and 40–104 ms on main at 5000²; SCHEDULER.md rules 1–2). Main freezes references; the scheduler runs the cut
    (`moveLiftLane`, answer `move lift`) and the drawing of the piece into its cel (`moveSetDownLane`, `move set-down`);
    the landings swap pointers. **The lift** (`MoveLift`) writes nothing, so the box comes up when it lands, and anything
    started meanwhile — an edit, a tool or layer switch, a second press of Move, Undo — drops it (rule 4). **The
    set-down** (`MoveSetDown`) keeps hole and piece up until it lands (rule 10; the box is inert meanwhile) and follows
    the Liquify lift's rules (LIQUIFY.md §8.3): a tool switch passes — the eyedropper too, and on the very press that
    starts the set-down (`commitEditsInFlight`) — a raster stroke is drawn at once and lands after
    (`landAfterMoveSetDown`; the inert box holds no touches, `floatingPieceHoldsTheCanvas`, and the source host hides only
    the cel's own picture, `baseIsHidden`, so the stroke shows over hole and piece), a vector-layer stroke is written at
    once and its undo step follows the Move's, any other edit is refused out loud (deleting the layer it goes down on
    and a canvas resize included), a save waits (`whenHeldEditsLand`), and **Undo takes
    the whole Move back** — the set-down is the Move's one step (§5.10), so its Undo is the cel as before the lift. A
    target cel changed under it keeps the piece floating and says so. **Puppet's vector commit** writes the lists and
    the rebased lift its settling job made (`PuppetWarpWork.Commit`); main maps no point. Tests: `MoveLaneLogicTests`,
    `MoveSetDownUITests` (`-uiTestHoldMoveSetDown`). Still on main: the raster Duplicate's lift
    (BUGS.md).

---

## 5. Behaviour, decided

Settled by the owner on **2026-08-21**, across two conversations the same day. Do not re-litigate.

1. **A lasso selection moves only what is inside it.** *"When you lasso and then move, only the parts
   inside the selection should be moved. This means breaking up brushstrokes and taking chunks out of
   fill sections."* The Move tool with **no** selection still moves the whole cel, and the owner said
   so explicitly: *"This is currently correct, nothing needs to change."*
2. **One stroke becomes two independent strokes.** Asked directly whether the piece left behind and
   the piece that moved should become two strokes from then on, so either could later be moved or
   erased separately, the owner answered **"yes, they should be two strokes."** This matches
   Illustrator and it matches this codebase's own vector eraser, which has minted independent pieces
   at every cut since Mode 2 shipped.
3. **Text moves whole.** *"Being able to do this to text probably is hard to impossible, so it's okay
   if it moves text whole."* Consistent with `ADD_TEXT.md` §5.4, which settled the same question for
   the eraser.
4. **Selection is by the centre line.** *"By its centre line."* Taken knowingly, with the consequence
   put to them first — **a 40 pt stroke whose spine sits outside the loop will not move even though
   its ink is inside** — and having approved the same rule for the cross eraser an hour earlier. That
   consequence is recorded beside the ruling in §1 so that meeting it in the app is not mistaken for
   a bug. The ink-accurate alternative stays on the board as a named, deferred option (§3 stage 4),
   not as a closed door.
5. **One undo step per nudge.** Asked whether a Move the artist nudged four times should come back in
   one press or four, they answered **"Four — one per nudge."** This is the same question session 56
   left open for the whole-layer transform, asked so the two would agree — so the ruling covers both,
   and §3 stage 4 records that `setVectorTransform` does not obey it yet. A *nudge* is one gesture,
   touch-down to touch-up; a step per drag **delta** remains forbidden (§2). The corner and rotate
   nodes changed nothing here: **one drag of a corner is one step and one turn of the knob is one
   step**, on the same rule and through the same `nudgeVectorFloat`, whichever grip the finger was on
   (`LassoMoveLogicTests.testAMoveAScaleARotateAndAMoveAreFourStepsAndTheFifthGivesBackTheUnsplitStroke`).
6. **The lassoed part floats before it bakes.** Verbatim: *"when you lasso and move, the part that is
   lassoed should be in a temporal non commit stage with move nodes. You can move it freely, and when
   it bakes it should clear on commit."* This is a lifecycle, not an answer to the narrower question
   that was asked ("does the loop survive the move?"), and it is **the shipped raster floating-piece
   lifecycle described in the owner's own words** — see §1. Three things it settles: the pieces are
   uncommitted while floating; they carry visible transform handles; and the selection clears **at
   bake**, not at lift. One thing it leaves open and this document infers rather than claims: that
   the marching ants *travel with* the pieces during the float, which is what Photoshop and
   Illustrator do and is one transform on `selection.path`.

Five more were settled on **2026-08-22**, while the feature was being built. The first overrules a
design proposal rather than a previous ruling; the rest confirm defaults.

7. **An eraser mark is an ordinary element for lasso-move purposes.** Verbatim: *"The lasso will only
   pick up and move whatever is inside of it. If the hole is fully inside, it moves it. If its
   outside, it wont."* Same centre-line containment test as a paint stroke, same split into two
   independent erase strokes at the parent's index. The design pass had proposed that `.erase`
   elements never move and never split; that is overruled, and the ruling is also what §1's own
   *"An erase punch is a stroke and moves like one"* already argued. Two consequences are handled
   rather than discovered: a float made only of punches **renders blank** while it is dragged, which
   is correct and must never be read as "nothing was selected"; and z-order is preserved on bake, so
   a moved punch still bites what it should where it lands.
8. **Undoing past the move rejoins the split line.** The cut was something the move did to make
   itself possible, not an edit the artist asked for. The first nudge's undo step carries the
   pre-split display list.
9. **An empty lasso plus Move does nothing.** It does **not** fall back to moving the whole cel —
   drawing a loop expresses an intent about a region, and dragging the artist's entire drawing
   instead is the destructive surprise. The loop stays on screen, ready to be redrawn.
10. **The raster Move inherits the new rules**: one undo step per nudge, and the selection clearing
    at bake rather than at lift. The selection half shipped on 2026-08-22 and the two tools now feel
    the same on the same gesture; the undo half did not, and §3 stage 4 records why and what it
    costs.
11. **The marching ants travel with the floating piece**, as one transform on `selection.path` —
    confirmed rather than newly decided: §5.6's neighbouring text already inferred it from Photoshop
    and Illustrator, and this moves it out of the open list. During a drag it is two `CALayer`
    transforms, so it costs nothing and lands on the same frame the piece does; at each gesture end
    the model's own path catches up.

A twelfth was settled on **2026-08-22**, after the enumeration in `CanvasTouchOwnerLogicTests`
counted what a touch away from the box actually did.

12. **A touch away from the box puts the piece down**, exactly as a tap outside a raster floating
    piece has always committed it (`FloatingPieceOverlayView.handleTapOutside`). Until this was
    settled a vector float had no tap-away commit at all — `ObjectTransformOverlayView` claims only
    its own grips, so 122 reachable input combinations left the touch owned by nobody: it did nothing
    *and said nothing*, where a hidden layer would at least have raised a banner. With the Select
    panel open the canvas was inert away from the box, including for the lasso the open panel is for.
    The owner chose the commit over leaving it silent and over raising a notice. It rides a container
    recognizer (`CanvasView.Coordinator.handleMoveBoxCommit`, `CanvasTouchOwner.moveBoxCommit`) and
    calls `commitVectorFloatIfNeeded()` — the same call `TopToolbar.toggleMove` makes, so tapping away
    and tapping Move again are one behaviour with two doors. Before this there was only the one:
    `MoveTransformBottomBar` — the bar with the Done button — is shown on `floatingPiece != nil`, so a
    vector float never had it. **It records nothing of its own**, which
    is §5.5 holding: the nudges are already on the stack one apiece, and
    `LassoMoveLogicTests.testATapAwayFromTheBoxCommitsInOneUndoStepAndUndoPutsThePieceBack` is what
    keeps a second step from creeping in through the new door. The same tap ends a whole-layer vector
    Move (`isVectorTransforming = false`), which is the other arm of the same box. (**The Done button
    is now the third door**: §0's Move menu is raised for a vector float too, and all three call the
    same commit.)

    **It is last in the arbitration on purpose**: it takes only the touches that used to do nothing.
    A tool with a live recognizer of its own still acts — the fill still floods, the pick still picks,
    a lasso fill still fills — where a *raster* float suppresses all three through `!hasFloatingPiece`
    in their gates. Matching the raster suppression would have settled rows nobody ruled on and would
    have taken away the lasso selection an artist draws while Move is engaged, which is how they get
    from Move to a lasso move in the first place.

Four more came with the Move menu, **2026-08-22**. The first two are the owner's words; the third and
fourth are decisions this stage had to make and are recorded so they are not re-opened by accident.

13. **The Move menu replaces the Select menu while anything is floating.** Verbatim: *"when moving,
    there should be an option menu on the bottom instead of still keeping the select menu."* Both bars
    dock at the same place and both could be up at once. The Move bar wins for as long as a piece
    floats — **and `activePanel` is not cleared**, so when the piece bakes the Select menu comes back
    if Select is still the artist's open panel. Suppressing a presentation and closing a panel look
    identical for the length of the move and differ entirely at the end of it: the artist should not
    have to find their place again because they moved something.
14. **Historical Warp ruling, superseded for the standalone Liquify tool by TODO (178).**
    `TransformMode.warp` remains deleted; Liquify is its own brush tool, not a Move-box mode. Verbatim: *"Unlike procreate, Warp will not be a feature (like
    liquify)."* The case is **deleted from `TransformMode`**, not hidden — a permanently-hidden case
    stays in `allCases`, keeps answering `switch`es, and gives the next reader no way to tell "not
    yet" from "never". Nothing decoded it, so no migration was owed. `.distort` was the opposite kind
    of absence and carried an *"acts like Uniform for now"* caption until it shipped on 2026-09-02
    (§0, stage 5); the caption is gone, and what is left in that slot is a refusal about one piece
    rather than about the mode. **This ruling is the reason that refusal is a sentence and not
    silence**: a lassoed vector float still cannot be distorted, and the next reader is owed the
    difference between "not yet, and here is what unblocks it" and "never".
15. **Rotate 45° composes onto the box's current angle; it does not re-derive from the pick-up
    state.** Re-deriving would mean that tapping 45° after turning the piece by hand silently threw
    the hand-turn away. The cost is that a running sum of `π/4` does not close a loop, so each press
    re-quantises onto the eighth-turn grid measured from the lift — without which **13% of reachable
    lift angles** come back a few ulps off after eight presses (measured over 200 000 angles;
    `FixedAngleRotation` carries the figures). Eight presses are bit-exact, and
    `LassoMoveLogicTests.testEightPressesOfRotate45LandTheFloatExactlyWhereItStarted` asserts it on a
    straight layer *and* on one rotated to 1.1 rad, which is one of the 13%.
16. **Reset is one undoable step, not a shortcut for "undo every nudge".** It sits with §5.5 rather
    than against it: Reset is one thing the artist did, so one press of Undo puts the piece back where
    it was *before* the Reset, exactly as one press takes back a drag. The alternative is worse in two
    concrete ways — one tap would consume an unbounded number of history steps, and the *first*
    nudge's step is the one that also un-does the split (§5.8), so "undo every nudge" would tear the
    float down and put the artist back before they pressed Move. "Snap it back to where I picked it
    up" is not "forget that I picked it up". On a **raster** piece Reset records nothing, which is the
    same rule rather than an exception: nothing about a raster Move's in-flight transform is on the
    stack, so there is no per-nudge step for it to sit beside.

    ~~**Mirror is the one button that can be unavailable**~~ — true until stage 3c, and kept because
    it is what the bar's caption mechanism was built for. A reflection was not expressible for a placed
    image, whose placement *was* a `LayerTransform`, so a piece carrying one disabled both Mirror
    buttons with the reason in the bar. Text stopped being refused at §5.18 and the image at stage 3c,
    which gave it a stored `mirrored` bit; **Reset is now the only control on the bar that can be
    off**, and only until the first nudge.

### Still needs a ruling

- **Should a fill chunk that lands on nothing still be a fill?** Moving a chunk of flat colour out
  from between two lines and dropping it on blank paper leaves a floating coloured shape. That is
  literally what was asked for, and it may still read as a mistake on real artwork. Device question,
  not a code question. Shipped behaviour: it stays a fill.

---

A seventeenth was settled on **2026-08-27**, the day after Freeform shipped, and it closes the one
thing stage 3a had to decide without a ruling.

17. **A Freeform stretch scales the ink by the map's area root, `sqrt(|det|)` — not by one axis, and
    not by nothing.** The question only exists under Freeform: a `VectorStroke.size` is a scalar, and a
    non-uniform map has no single scale for it to follow. Two earlier rulings pointed opposite ways —
    (v) *"the ink keeps its shape"*, which the area root honours, against *"default being no
    scaling"*, which was said of **Distort**, where there is no global scale to read at all. The owner
    was shown both and **chose the area root**, on the argument that settles it: for a similarity
    `sqrt(|det|)` *is* `k`, so a corner dragged along the box's own diagonal in Freeform produces the
    identical document a Uniform drag would, and **Freeform therefore contains Uniform** instead of
    sitting beside it. "Never change the width" would put a visible discontinuity exactly there — the
    same gesture thickening the ink on one tab of the picker and not the other. §0 carries the two
    supporting reasons (symmetry in the axes, and that a pure shape change leaves the weight untouched
    to the last bit).

    **The cost was disclosed and accepted with it**: while the finger is down, the latched piece is a
    bitmap, so a non-uniform Core Animation transform stretches the ink where the bake keeps it round.
    The latch is dropped at the end of any gesture that changes the aspect — the mechanism `mayDiverge`
    and Mirror already use — so the layer re-renders from real geometry between gestures and the error
    is one gesture's worth and cannot accumulate. Making the preview exact *is* the stretched-ink
    renderer, which is a later stage and not this one.

    **The ruling is the default, and since 2026-09-17 it has an opt-out** — TODO (75)'s Keep Stroke
    Width on the Move bar, the owner's *"the option that the brushstroke size is constant"*. On, a
    scaled Move leaves every stroke's width what it was drawn at; the map is unchanged, only the
    scalar is put back, so Freeform still contains Uniform on both settings of the switch.

---

An eighteenth was settled on **2026-08-27**, and it reverses a refusal §0 and §5.16 both record.

18. **Text is transformable.** Verbatim: *"when trying to select and move text, freeform is greyed
    out and i also cant mirror it. I rule text should be able to be transformed."* Both refusals were
    hand-written policy switches (`VectorCanvas.canBeStretched` and `canBeMirrored`), not a limit of
    the object: a `TextFrame` already stores four free corners, which express any affine including a
    reflection and a per-axis stretch, and every path that draws text already concatenates the matrix
    those corners imply. **A placed image was unaffected and refused both until stage 3c** — its placement *was* a
    `LayerTransform`, so it needed a stored field first. It has one now, and no migration was owed.

    Two sub-behaviours were put to the owner the same day and answered. Verbatim, and not to be
    re-litigated:

    - **Mirror reflects the rendered glyphs.** *"The text reads backwards, as in a real mirror. It
      does NOT re-lay-out the string right-to-left. Mirror-then-mirror-back must be exactly the
      original."*
    - **Non-uniform scale distorts the letterforms.** *"Same words, same line breaks, wider or taller
      glyphs. It does NOT re-flow the text onto different lines."*

    **The second one is what forces the map to be decomposed rather than simply applied.** The stretch
    arm splits `t` into its uniform part `sqrt(|det t|)` and a residual: the uniform part scales the
    layout box and the recipe's point size, exactly as the similarity arm already did, so CoreText
    wraps the same words onto the same lines; the residual stays in `corners`, where
    `TextFrame.affineTransform` reads it as the glyphs' own distortion. That also keeps §5.17 true one
    level down — at `aspect == 1` the residual is nothing and the stretch arm writes the identical
    document the similarity arm writes, so **Freeform still contains Uniform** on a text box rather
    than crossing a discontinuity at `aspect == 1 ± ε`. `applyToVectorFloat` dispatches on an *exact*
    comparison, so that reduction is a requirement and not a nicety.

    **What it cost elsewhere, and it is not nothing.** `TextFrame.Basis` documented an invariant —
    `basis.width == size.width` for every frame this project writes — and a stretch breaks it on
    purpose. `TextFrame.needsBoxSpaceSizing` is the discharge: `TextFrameDrag.clampedFrame` and
    `TextFrame.resized(to:)` both ask it and route through the frame's own map instead of through its
    basis, which is the same treatment stage 5 gave `.projective` frames. Without it the failure is
    silent and delayed — the artist stretches a box, reopens it days later, types one character, and it
    snaps back square with nothing on the undo stack naming the cause.

    **Three consequences were disclosed and are not fixed here.** A mirrored frame inverts the handle
    *names* (the grip an artist reads as "top-left" sits on the right; self-consistent, so drags still
    work). Re-opening a mirrored box puts the live `UITextView` under a negative-determinant transform,
    mirroring the caret and the selection handles — the same concession ADD_TEXT.md §1 already makes
    for typing in a `.projective` box. And routing merely-stretched frames through `sizedInBoxSpace`
    hands them the distort-mode exemption from `TextLayout.minimumBoxSize`, so a stretched box can be
    dragged smaller than its own text. **That last one is unruled**, it rode along rather than being
    chosen, and the conditional that would undo it is two lines (see `sizedInBoxSpace`'s own note).

---

Three more were settled on **2026-08-27/28**. All three are about the handle **box** rather than the
ink, and the first is the one the other two are consequences of.

19. **The Move box stays axis-aligned. There is no automatic tilt.** Asked whether the box should turn
    by itself to hug ink the artist had already rotated — which is what makes a fresh lift of tilted
    content look loose — the owner: *"leave it straight up and down. Thats what the orange rotate node
    is for, rotating the box only"*. So `localBounds(of:)` is not to grow a box tilt, and the re-lift
    inflation `CanvasManager+LassoMove.swift` documents stands as **accepted** rather than as a defect
    waiting on a cure. Worth recording beside the ruling: **the knob the owner named did not exist.**
    Today's knob turns box *and* content together
    (`ObjectTransformLogicTests.testTheKnobTurnsAboutTheCentreAndScalesNothing`); a box-only knob is
    §3's **stage 3b**, on the not-built list since this document was written. The ruling holds either
    way — and the owner then approved building 3b, which is TODO item (20) and is next.

20. **A Freeform stretch made about a hand-turned box records the axis it was made about, and that is
    one extra stored angle.** The owner pushed back first, and correctly: *"If you make a selection,
    rotate it, then freeform stretch it, it stretches diagonally, but you're telling me that if the box
    is generated in a rotated position it cannot stretch the drawing along its cartisean coordinates
    unless another variable is added? Welp, i feel like there is some kind of clever fix, but if the
    skew is the sensible way to do it, go ahead and build the skew."* There is no clever fix, and the
    arithmetic is what makes the extra term principled rather than a patch. Today's map is `R(θ)·S` —
    stretch in the box's own axes, then rotate — which `LayerTransform` plus `ObjectTransformFrame.aspect`
    can hold between them. Stretching along a box turned *independently* by φ needs `R(ρ)·S·R(−φ)`: a
    rotation on **both** sides of the scale, which is exactly the singular-value decomposition of a
    general 2×2. So `2 translation + 2 angles + 2 scales = 6` **is** a general affine — the second angle
    *completes* the representation rather than extending it, and there is nothing left over to invent
    later. It also stops well short of stage 5's Distort, which is a homography and needs 8.

    **The shape this has to take**: the box angle is **chrome** and never enters the geometry map —
    `VectorFloat`'s lift invariant `VectorCanvas.affine(from: frame.transform, pivot:) == .identity`
    depends on exactly that — while a *stretch* is what carries the axis it was made about. At lift both
    are zero and the map is the identity, so §5.17's "Freeform contains Uniform" survives one level down
    again.

    **One consequence was disclosed here rather than found later — and it did not survive the
    build.** The prediction was that turning the box *after* a Freeform stretch could not leave the
    ink perfectly still, because the stretch axes are the thing that would be turning. That is true
    of the design where the *live* `boxAngle` is the φ in the map, and **§5.21 rules that design
    out**: a box turn that moved ink would be a change to the document with nothing on the undo stack
    to give it back, which is exactly what §5.21's "it moves no ink, so there is nothing to give
    back" forbids. So the shape above is the only one consistent with the ruling, the stretch records
    the axis rather than reading it, and turning the box afterwards changes no sample and no pixel.
    `LassoMoveLogicTests.testTurningTheBoxAfterAStretchChangesNoSampleAndNoPixel` pins it. The
    prediction was a prediction; the ruling is unchanged.

    **What *is* true, and is the consequence worth stating instead**: a second stretch made about a
    *different* axis composes two maps that do not commute, so the product carries a rotation of its
    own. `transform.rotation` genuinely moves and the box turns with it — the ink really did turn, and
    a box drawn at `rotation + boxAngle` follows it. `ObjectTransformFrame.decompose` is where the
    product is read back into the four fields, and it is the closed-form 2×2 SVD.

21. **Turning the box costs no undo step — it is free, like zooming.** A deliberate **exception** to
    §5.5's *"one drag of a corner is one step and one turn of the knob is one step"*, and **not an
    amendment to it**: every gesture that moves ink still records a step. The owner's reason is the
    exception's whole justification. A box-only turn moves no ink, so there is nothing to give back;
    and if it were the first thing done after lifting a lassoed piece, its step would be the one
    carrying the pre-split display list (§5.8), so one press of Undo would rejoin the cut stroke and
    dismiss the whole float — wildly out of proportion to straightening a box.

22. **The box re-fits to the ink as it turns.** The owner, 2026-08-28: *"currently when the user uses
    the yellow node to rotate the selection box, the dimensions of the box does not change to fit the
    drawing. That box should be the bounding box of the drawing inside of it and should actively
    change dimensions when rotated to keep on fitting the image. For example, the box would be bigger
    and then smaller on 45 degree angle increments of a square it is around, and constant for a
    circle."*

    This is what makes §5.19's hand-fit actually fit. Phases 1 and 2 gave the knob an angle and gave a
    stretch an axis; the box's *size* stayed the number `localBounds(of:)` measured at the lift, so
    turning the knob turned a rectangle of fixed, wrong dimensions round the drawing.

    **Both cases the owner named are the specification.** A square of side *s* is *s* across at 0°,
    `s√2` at 45° — every corner on an axis of the turned frame — and *s* again at 90°; the closed form
    is `s·(|cos β| + |sin β|)`. A circle is **constant at every angle**, and that is the case worth
    naming, because it is the one that separates a box measured from the *ink* from a box measured
    from the *previous box*: the second grows a disc by √2 every eighth-turn and never comes back,
    while a square would still look plausible while it did.

    **The box's centre moves and the geometry's anchor does not**, and that is a consequence rather
    than an option. A tight box around a diagonal is not centred where the loose axis-aligned one was
    — a right triangle's moves by about a quarter of its own width at 45°. But `pivot` is what every
    `VectorCanvas.affine(from:aspect:stretchAxis:pivot:)` holds still and `transform.position` is
    where the map sends it, so a fit that wrote its travelled centre into either would slide the
    artist's drawing while they merely turned a knob — which §5.21 forbids outright, there being
    nothing on the undo stack to give it back. The offset lives on the box, in
    `ObjectTransformFrame.contentOffset`, and no map reads it. **This is the same separation phase 1
    established for the angle, extended to the size.**

    **The green knob needs no special case, and that is arithmetic.** The frame the fit measures in is
    `B⁻¹·L`, where `B = R(ρ+β)·diag(sx, sy)` is the box as drawn and `L = R(ρ+φ)·diag(sx, sy)·R(−φ)`
    is the ink as mapped; `ρ` appears in both and cancels identically. Turning ink and box together
    therefore leaves both the size and the centre exactly where they were.

    **§5.19 is untouched.** A *fresh lift* of already-tilted ink still measures a loose, axis-aligned
    box, and the box still never tilts by itself. What changed is that hand-fitting it now works.

---

Two more came with TODO item (20), **2026-08-28**. Both are about *what the loop catches* rather than
about the box, and the first is the one that makes the three rules say one sentence each.

23. **Text and placed images follow the mode in Touching and Enclosed, and keep the centre rule in
    Cut.** The owner's ask: *"There should be an option of three where instead of cutting the lines
    outside the selection, it moves all the lines including the ones partially inside the selection,
    or only the ones fully inside. The third option is the current behaviour."*

    **The finding that reframes it: Cut was already a mixture.** §1's text rule — *"a text element
    moves whole iff its frame's bounding-box centre is inside the loop"* — is neither of the two new
    rules, so the mode called "cut" has always used a third rule for the two kinds that cannot be cut.
    The picker therefore makes an existing inconsistency *visible* and gives it vocabulary rather than
    introducing one. In Cut the centre stays, because it is exactly what it has always been: the cut
    rule rounded to the nearest whole object (§1's own words). In the two new modes both kinds are
    asked by their **own quad** — `text.frame.corners`, and a placed image's four corners under its
    `LayerTransform` — through the same two `CGPath` booleans the fill arm uses, so each new mode has
    one sentence true of every kind.

    **Strokes are selected by the centre line in all three modes** (§5.4, unchanged). Under Enclosed
    that means a thick stroke whose spine is enclosed travels whole even where its ink pokes out —
    visible, benign, and the *right* failure direction: an outline-based Enclosed would instead leave
    such a stroke behind silently. Ink membership still has no primitive here (§1), and §3 stage 4
    still keeps it on the board.

24. **Enclosed catching nothing says so.** A deliberate exception to §5.9's silent empty lasso, and
    not a reversal of it: there the paper inside the loop was blank and the artist can see the reason,
    where here the loop is full of ink and the **rule they just picked** is what excluded it. A Move
    that does nothing and says nothing then reads as a broken button — which is §5.12's own argument,
    one tool over.

    The two cases are told apart rather than answered the same way, by asking whether a laxer rule
    *would* have caught anything: one extra pass over the display list, on the failure path only. The
    vehicle is a `CanvasNotice` and not the Move bar's caption slot, because the bar is raised on
    `isAnyPieceFloating` and this is precisely the path where nothing floats.

25. **Clear cuts at the loop under Cut.** *(Its second sentence — that Clear is fixed on `.cutting`
    — is superseded by §5.26, which puts Clear on the picker. Everything else here stands and is what
    Cut still means.)* In this file because Clear is the same engine seam, and here rather than in a
    document of its own so that a session changing the split's membership rules can see who else it
    moves. The owner's report, 2026-08-28: *"clear does not work (in the selection menu). It should
    clear all the stuff in the selection."* It did not — the vector arm only ever looked at fills —
    and the ruling on the fix is that under Cut **only what is inside the loop vanishes; the part of a
    stroke hanging outside survives**, chosen over deleting whole caught strokes because it is the
    consistent answer three ways: it is what Clear already did to *fills*, it is what the raster arm
    does, and it is what an eraser does.

    So Clear is `splitForLassoMove` with the reported ids **deleted** instead of lifted — which
    settles the two kinds that cannot be parted without a new decision, since §5.3 and §5.23 already
    answer them: under Cut a text box or a photo whose **centre** the loop contains is cleared whole,
    and one whose corner it merely clips is left alone. `.erase` is an ordinary element (§5.7), so a
    punch inside the loop is cleared with the ink around it. **A Clear that catches nothing costs no
    undo step** — the nil `splitForLassoMove` already returns, read as "nothing to delete" rather than
    as the failure a lift reads it as. It is silent except in §5.24's case, which §5.26 gives it.

---

A twenty-sixth was settled on **2026-08-29** and built on **2026-09-02** (TODO item (23)). It is
about *where the three rules live* rather than about what they do.

26. **Membership belongs to the selection, not to the Move tool — and Recolour obeys it.** The
    owner: *"Right now the enclosed/cut/touching option for the select move is in move, but i feel
    like it would be better in select menu because i want it to affect recolour. For enclosed on
    recolour, it would have to split the strokes and other objects around the lasso border and then
    recolour the ones inside. Luckly, the splitting already exists in enclosed move, so you can reuse
    that."* Asked again: *"right now the enclosed / cut / touching option for move is in the move
    menu. It is more appropriate for the select menu."*

    **It is a move of the control, not a copy of it.** `CanvasManager.selectionMembership` is the one
    property, `SelectPanel.membershipPicker` is the one control, and the tools that consume a lasso
    read it. §5.25's precedent — Clear joining the same engine seam rather than growing its own
    membership rules — is the argument, and nothing in the code forced a duplicate.

    **What the move cost, disclosed rather than discovered.** The picker was on the Move bar for a
    stated reason: §5.13 replaces the Select menu for as long as anything floats, which is exactly
    when the artist can *see* what the rule did, so flipping it there re-lifted the float and showed
    the difference immediately. In the Select panel that is unreachable — the rule is chosen before
    the lift, not flipped during it. `setSelectionMembership`'s re-lift arm is kept as the setter's
    invariant (a float lifted under one rule may not be left standing under another) and is no longer
    something a finger reaches.

    **The owner's word was "enclosed" and the mode that splits is Cut.** Their sentence describes the
    behaviour without ambiguity — split at the border, recolour what is inside — and
    `LassoMembership.cutting` is the only rule that cuts at the boundary; `.enclosed` catches whole
    elements or nothing. Reading it literally would have given one rule two meanings depending on
    which tool asked, which is the per-tool copy this item exists to end. **TODO item (23)'s own
    summary says "Enclosed move already cuts strokes and fills at the lasso boundary", and that is
    false of the code** — it is Cut that cuts. The summary inherited the owner's wording.

    **So the default recolour now splits, and that is the one behaviour change.** Until 2026-09-02 a
    recolour split nothing on the strength of the owner's *"It's alright if part of the stroke is
    outside the selection"* (2026-08-28); the 2026-08-29 ask supersedes that, and Touching — one tap
    away, in the same panel as the button — is where the old behaviour lives now.

    **Clear follows the picker too, and there is no exception.** It reads the same property through
    the same `splitForLassoMove` call: under Cut it bisects at the loop exactly as §5.25 describes,
    under Touching a stroke the loop merely grazes is deleted whole, and under Enclosed it is not
    deleted at all. **This replaces §5.25's fixing of Clear on `.cutting`**, which is the one sentence
    of that ruling this supersedes; the rest of §5.25 is what Cut still means. The owner was shown the
    consequence — Touching deleting whole strokes the loop barely touches is precisely the outcome
    §5.25 weighed and declined — and chose one rule with no exceptions over a Clear that answers to a
    rule of its own.

    **So the three tools that consume a lasso all read `selectionMembership`: Move, Recolour, Clear.**
    Two neighbours do not, and neither is an exception: **Fill** paints the loop's own area and
    catches no existing element, so there is nothing for a membership rule to be about; and
    **Duplicate** is `PixelOps.maskedPiece` on a flattened cel, which is the pixel cut — its
    rasterizing of a vector layer is a defect filed in [BUGS.md](../BUGS.md) and is where that would be
    fixed, not here.

    **Enclosed catching nothing says so for all three** (§5.24). The ruling is written about a lift
    and its argument names no tool: what separates it from §5.9's silent empty lasso is whether the
    artist can see the reason, and a loop full of ink that the rule they just picked excluded is the
    case where they cannot. `CanvasManager.noteALassoThatCaughtNothing` is the one call, and bare
    paper stays silent through all three doors.

---

A twenty-seventh was settled on **2026-09-03**, out of a device report, and it is about *which space*
the loop is asked in rather than about which rule it is asked under.

27. **A lasso means what it means on screen, on every frame — including one where a pose channel is
    showing the drawing somewhere other than where it is stored.** The owner: *"There seems to be a
    bug when trying to move an object from A to B, then try to select it in an inbetween, it does not
    let you. If it is a keyframe, then reselecting that object and moving it [works]."*

    **The refusal was deliberate and its argument was right; the answer is still not to refuse.**
    `activeVectorMoveTarget` guarded on `celPoseIsResting` because the Move box was measured on
    `vector.elements`, which is the drawing at **rest**, while a posed cel shows
    `CanvasManager.posed(_:through:)`'s derived list — so the artist would have been dragging a box
    that is not around their drawing. What the guard could not do is *say* so: both lifts turned it
    into a bare `return false`, and every in-between of an animated object is such a frame, so Move
    was a dead button on most of an animation. §5.24's rule applies unchanged — a tool that does
    nothing and says nothing reads as broken.

    **And the loop underneath it was blind in the same way, which is why the two had to land
    together.** `VectorCanvas.localPath(fromCanvas:)` maps a canvas-space loop through `_transform`
    and nothing else, and `splitForLassoMove` tests `elements`, which are at rest. Relaxing the
    refusal alone would have traded a silent no-op for a **silently wrong selection**: the loop the
    artist drew around their drawing catches nothing and a loop drawn over blank paper lifts it. That
    is strictly worse, and `PosedLassoMoveLogicTests` pins both halves as one pair.

    **So the loop is pulled back into each element's own stored space** (`LassoLoops`), which is exact
    rather than an approximation: `CGPath.contains`, `intersection` and `subtracting` all commute with
    an invertible affine, so testing `posed(e)` against the loop and testing `e` against `loop·P⁻¹`
    are the same question. Doing it on the loop rather than on the ink is what lets the **split** stay
    on stored geometry — a stroke cut in posed space would have to be mapped back sample by sample,
    and its fill's cut path with it. The box is measured on the posed ink, and every nudge is
    conjugated `P·D·P⁻¹` so a screen delta lands as a screen delta.

    **All three consumers move together, §5.26's "no exception" applied to the space rather than to
    the rule.** Move, Recolour and Clear build the same `LassoLoops`; a selection cannot mean one
    thing to one tool and another to the next.

    **What a committed Move at an in-between *means* is [KEYFRAMES.md](KEYFRAMES.md) §2.27 and is not
    re-decided here**: an object moved A→B is an animated channel, so the drag writes a pose key at
    the frame it happened on rather than editing the rest geometry — the `.key` arm, which the
    refusal had made unreachable at every frame where a pose was doing anything.


Six more came on **2026-10-12**, all about how the Select tool is *used* rather than what it catches.

28. **A boolean add is its own undo step.** The owner: *"the select doing a boolean add should be one
    undo step (user makes selection 1, then selection 2 which gets booleaned, then undos and selection
    2 gets undone)."* A loop composed onto a region already up — under Add or under Subtract — records
    one step on the ordinary history (`finishSelection`, `HistoryActionLabel.addToSelection` /
    `.subtractFromSelection`): undo gives back the selection as it stood before that loop, redo takes
    it again, and a subtract that swallowed everything is still a step whose undo gives the selection
    back. (The first loop and Deselect are steps too — §5.31.)

29. **The Freehand lasso takes taps as corners and closes on its start node.** The owner: *"a node
    spawns in the place where they first put down their pen. When the node is clicked again it
    completes the selection … if the user taps instead of draws, the select will automatically jump to
    the new location, forming a polygon like shape … The previous drawing behaviour should also work."*
    The lasso is one polyline (`OpenLasso`, on `CanvasManager.openLasso`): a drawn stroke adds its
    samples, a tap adds a corner, and the straight edge from the open end to where the pen next lands
    is the polyline's own next segment. A stroke that **lifts on the start node closes**, as it always
    did; lifted anywhere else it **stays open**; a tap on the node of a lasso with a shape closes it,
    and the closed loop goes through `finishSelection`, so it adds or subtracts like every other
    loop. "On the node" is 22 screen points, whatever the zoom. Defaults the owner has not overruled:
    **Undo while a lasso is open takes back its last corner or stroke** (the history is untouched);
    **switching tool, panel or selection mode, Deselect and the Select icon put an open lasso down** (an
    Edit Text or Edit Gradient entry that opens its editor from the Select panel is a panel switch);
    a save, a layer change and the eyedropper (§5.33) do not. Freehand only — the rectangle, the wand
    and Tap are unchanged, and so is the fill tool's lasso, which still closes on lift.

    **An open lasso acts as a closed one — for every consumer** (owner, 2026-11-17: *"even if the lasso is
    open, it should still treat it as a closed one. The circle to close it is for if the user wants to
    make a new selection."*). This **supersedes** the defaults above that an open lasso selects nothing
    and that switching tool, panel or selection mode "puts it down". From its third point (and once a
    point is off the node) the open lasso's polyline, closed by a straight edge from its open end back
    to the node, is composed onto the selection that stood when it began — Add or Subtract — on every
    stroke, corner and Undo (`CanvasManager.syncSelectionToOpenLasso`, the one place). So the whole
    bottom bar — Copy, Duplicate, To New Layer, Fill, Edit, Clear — and Move read the one
    `CanvasManager.selection` and none knows a lasso is open; Move's own close-the-draft special case
    (`closeOpenLassoForMove`, `readLassoNodeReach`) is deleted. The node still closes it, and the next
    loop is then a new one composed onto the selection. **Settling** (the node, a tool/panel/mode
    switch, Edit Text or Edit Gradient, any edit that takes the canvas) keeps the selection and records
    the one undo step a closed loop leaves; nothing is in the history while the lasso is open, and
    Undo then retracts the last run and the region with it. **Deselect discards** the lasso and its
    region rather than settling it first.

30. **A drawn region follows the artist to another layer.** The owner: *"make the select stay when
    switching layers. Right now it disappears if you switch."* A loop, a rectangle and the wand's
    flood make a **region** (`Selection`), which carries no cel: Move, Recolour, Clear, the other
    verbs and the paint clip act on the layer that is active, each pulling it back through that
    layer's own pose. A **tapped set** (`Selection.objects`) belongs to the cel its objects live on and
    is put down by any move off it. A region survives a frame step too (§5.32).

31. **The first loop and Deselect are undo steps too.** Ruled with the follow-ups to §5.28: Undo after a
    first loop removes the selection, Undo after Deselect brings it back, and Redo makes each again. The
    first loop, a loop added to a region, a loop taken from one and Deselect — the panel's tab, the Select
    icon's tap-off, and a tap on nothing in Tap — all change the selection through one door
    (`CanvasManager.replaceSelection`), as `makeSelection`, `addToSelection`, `subtractFromSelection` and
    `deselect`. Deselect with nothing selected records nothing, and putting an open lasso down is not a
    step: nothing an open lasso did is in the history (§5.29). The history gives a selection back by the
    rule a frame step puts one down by (§5.32), so a tapped set whose cel is no longer shown is not
    brought back over a drawing it cannot act on. **A tap in Tap is a step too** (TODO (188)): one that
    makes a set, adds to it or takes from it goes through the same door as `makeSelection`,
    `addToSelection` or `subtractFromSelection` — an Add with nothing to add to is a make, as a first loop is
    whichever switch is on — and Undo gives back the selection as it stood before the tap (the editor a
    Single tap opens on text or a gradient is not a step of its own).

32. **A drawn region survives every frame step**, as it does a layer switch (§5.30): it stays up on
    whatever drawing is on the frame the playhead is on and acts on that drawing — on a frame where the
    layer has none it stays up and acts on nothing, and acts again when the playhead is back on one. A
    **tapped set** is the one thing that still goes: its ids name the objects of one cel, so a step onto
    another drawing of the layer, or onto a frame where the layer has none, puts it down, and a tick
    within the cel's own frames leaves it alone. `handleActiveContextChanged` asks only
    `Selection.acts(onLayer:cel:)`; it no longer takes what moved the active cel.

33. **The eyedropper keeps an open lasso.** Arming the sidebar's eyedropper and picking with it do not put
    the Freehand lasso down. The eyedropper is a momentary tool — it interrupts the tool beneath it and
    hands the canvas back — so arming it lands what is in flight, because it reads the canvas, and
    replaces nothing (`CanvasManager.commitEditsInFlight`; `commitAllInteractiveState`, which a tool
    replacement calls, is that and the abandon). Switching tool, panel or selection mode, Deselect and
    the Select icon still put an open lasso down (§5.29).

34. **Two fingers put down together on a Move box move the canvas; one that lands later is precision.** The
    owner, Dec 7: *"when moving a big image, sometimes i like to move around my canvas too. However pressing
    down two fingers automatically activates the slow movement feature so i cant. Make it so that the move in
    increments happens only when the user puts one finger down and then the next after something like a
    quarter second delay"*. A second finger is the precision finger (TODO 146, 151) only if it lands at least
    `PrecisionDrag.joinDelay` (0.25 s) after the drag's own; one that lands within it, before or after, is the
    second finger of a two-finger pan, zoom and turn of the canvas, exactly as with no box up. The drag gives
    way: the box goes back where the drag found it and no step is made (`CanvasManager.moveBoxGaveWay`). A
    pen's drag never gives way — the pen is down long before the hand that steadies it. One rule
    (`PrecisionDrag.landsTogether`) for every Move box: the vector box, a raster or placed piece, and a
    transformation layer's box; a text box's or a smart shape's knob keeps the hold as before. Together counts
    only **on the box**: a finger that comes down with the drag anywhere else (the Move bar drawn over the canvas,
    a panel) is the inert hold it always was, or it would press what it landed on (`ModifierHold.dragTakes`).
35. **A corner moves that corner, and the one across from it stays.** The owner, Dec 14: *"clicking and
    dragging the nodes scales from the center and not just that node."* In Uniform and Freeform, on the
    vector box and the raster piece alike (`ObjectTransformDrag`, `FloatingResizeDrag`); Freeform's raster
    edge grips hold the opposite edge. The knobs turn about the centre.


## 6. Open risks

**Needs the owner's eye on the device, not a test:**

- **The centreline rule on their actual line weights.** Ruled on in §5.4 with the consequence stated,
  so this is no longer an open *decision* — but "a 40 pt stroke whose ink is half inside the loop
  does not move" is still a sentence they should watch happen. If it lands badly, §3 stage 4 has the
  answer ready rather than needing a redesign.
- **The visible round caps at the cut.** Correct by construction, and possibly not what the artist
  pictured when they said "breaking up brushstrokes".
- **A moved punch biting a new backdrop.** §1 accepts it; whether it reads as a bug depends on how
  many retained punches the owner's drawings actually carry, which only their files can say.
- **Whether four presses for four nudges feels right in the hand.** The ruling is unambiguous and the
  test pins the count, but "does undo do what I expected" is a judgement made with a finger, not a
  history depth. Watch for the case the ruling was not asked about: a long drag the artist made in
  four small movements *without lifting* is one nudge, correctly, and may still surprise.
- **Whether the move nodes are usable at zoom.** They are `TransformHandleView`'s fixed 24×24 inside
  a transformed container until the [BUGS.md](../BUGS.md) convergence reaches this overlay, so this
  shows the owner's own item-(d) symptom on a second tool. **Expected, already filed, not a new
  bug** — report it as an observation rather than fixing it here.

**Engineering risks:**

- **`splitRuns`' double-crossing limit** (`StrokeGeometry.swift:925-927`) is inherited, not
  introduced. A thin concave spur of the loop clipping a coarse stroke between two samples is
  missed. It is already the accepted behaviour for drawing inside a selection; adopting the same
  primitive keeps the two consistent rather than adding a second, different approximation.
- **The abutting boundary dab** (§1) is deterministic, visible only for a translucent brush at zero
  delta, and unfixed by choice. The two halves share their cut sample exactly and a `DabLattice`'s
  range is closed, so the dab at the cut is drawn twice. Do not apply the named half-open-range fix
  blind: it risks a one-dab *gap* instead, which is worse.
- **Four whole-array undo steps instead of one** is the memory cost of §5.5, in the same currency
  every vector edit already spends. `UndoHistory`'s budget is device-derived with a pressure trim
  (session 55), so the failure mode is graceful; the cheap fix if it ever bites is in §1 and should
  not be built first.
- **A traced fill contour is not a tidy polygon.** `pathFromAlphaMask` walks an alpha threshold
  (`PixelOps.swift:1005`), so a real fill can carry thousands of near-collinear points. The
  boolean cost measured in §4 rule 8 used 8000 points precisely to bound this, but the owner's own
  fills are the only honest test, and there is no simplification pass anywhere in the pipeline
  today.
- **A suppression that is never cleared is silent artwork loss**, and it is the failure mode of this
  design that produces no crash, no warning and no red test unless one is written for it: the
  elements are in the saved document, count towards every memory bound, and render nowhere, so the
  artist sees a hole they cannot fill, cannot undo, and get back only on relaunch.
  `LassoMoveLogicTests.testEveryTeardownPathLeavesNothingSuppressedAndNothingDropped` enumerates all
  six doors — commit, cancel, tool switch, layer change, frame change, undo-before-nudging — and it
  is the first test in the file for that reason. It was watched failing with the commit's clear
  removed, and four of the six went red at once.
- **`editingElementID` is now a one-element view over `suppressedElementIDs`**, so the text suite is
  part of this feature's regression surface rather than a bystander (`ADD_TEXT.md` §4 rule 5's
  `isTextEditLive` reads it). It stays correct because a text session and a lasso move cannot be open
  at once: `beginVectorLassoMove` calls `commitAllInteractiveState()` first.
