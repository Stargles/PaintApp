# PUPPET_WARP — a Move mode with pins (TODO 12)

Status: **spec, 2026-12-04; P1–P5 built 2026-12-05** (`Engine/Deform/ARAPSolve.swift`, `PuppetRig.swift`,
`Engine/Warp/LatticeWarp.swift`, `LatticeWarpMap.swift`, `PuppetRasterBend.swift`, `Models/CanvasManager+Puppet.swift`,
`Views/PuppetOverlayView.swift`): vector and raster, hollow pins (Q7), the mode switch (Q6) and the ants bending live (§5),
each proved by a UI test; P5's figures in §4 (MEASURED on the iPad 9 simulator; the device bench is still to run). Open
items: §10. Owner order: after the scheduler, beside Liquify (TODO 11). Builds on
[LIQUIFY.md](LIQUIFY.md) §4's shared warp stage and on the ARAP solver of vector interpolation
([VECTOR_INTERPOLATION.md](VECTOR_INTERPOLATION.md), `Engine/Deform/`). It adds **no second deformer**: the bend
is the existing lattice + ARAP; the pixels go through Liquify's map-and-resample stage; the vector points go
through the same `VectorWarp.mapping` Liquify uses. Figures are labelled **MEASURED** or **INFERRED**.

## 1. The owner's words (they bind)

TODO 12, Nov 26 and Nov 27 (*"make the queued puppet a move mode (like freeform or distort)"*):

- A **mode of the Move tool beside Freeform and Distort**, acting on the selection (or the whole cel when nothing is
  selected); not an Edit-menu icon.
- **Raster and vector**: raster pixels bend like Liquify; vector points move, staying **crisp and editable**.
- **Pins**: tap inside the selection to drop a pin; drag a pin and the shape bends around it while the others stay
  put; tap a pin to remove it; **commit with a button; one undo step. No rotate handle.**
- Reuse the ARAP solver (lattice + ARAP) and Liquify's raster warp; build no second deformer.

Move rulings that apply unchanged (LASSO_MOVE.md §5 — do not re-litigate): selection by centre line and split
strokes become two (§5.1, §5.2, §5.4); text moves whole (§5.3); the lassoed part floats before it bakes and the
selection clears at bake (§5.6); a touch away from the box puts the piece down (§5.12); the Move bar replaces the
Select bar while floating (§5.13). Liquify's vector ruling applies too: **a point edit through the normal brush
renderer** — no placement, no brush-image transform, the stroke keeps one width (owner, 2026-10-23).

**How "one undo step" sits beside §5.5's "one step per nudge".** TODO 12 is the later and more specific ruling for
this mode: the whole bend — every pin dropped, dragged or removed — becomes one step when committed. Nudges made in
Freeform/Uniform/Distort before entering Puppet keep their own steps. Nothing in §5.5 is changed for the other modes.

**Owner rulings, Dec 4 (answers to §8 Q1–Q5; they bind, as do Dec 5's Q6 and Q7 in §8):**
- Q1: the commit button **applies the bend and puts the piece down** — the Move ends, like Done.
- Q2: a drag where there is no pin **drops a pin there and bends with it** in the same drag.
- Q3: Undo before commit **steps back the last pin action** (drop, drag or removal); the commit is one step after.
- Q4: *"replace the left sliders with the single slider, default as rigid as possible"* — in Puppet mode the left
  sidebar's sliders are replaced by one Stiffness slider, rigid (as-rigid-as-possible) by default.
- Q5: a piece containing text, a placed picture or a video: **Puppet is unavailable, with a note** (as Distort).
- Liquify's ruling applies here too: Puppet moves points/pixels and stores nothing extra; not on in-betweens unless (Owner, Dec 6: *"on dec 4 i meant on inbetweens from the other interpolation"* — the refusal is for keyframe animation's **tweened frames** (the graph editor's eased transforms and poses), and it stands there. On drawing interpolation's **in-betweens** (TODO 40) he wants Liquify and Puppet, once TODO 11 and 12 are mature; until that step is built, the app keeps refusing both.)
  the owner says otherwise (follows from his Liquify answer — confirm when P4 starts).

## 2. What exists to reuse

| Piece | Where | Used for |
|---|---|---|
| `Lattice` — quad lattice, rest/current configurations, `embedInRest`, `warp`, `inverseBilinear`, `activeCells` | `Engine/Deform/Lattice.swift` | the mesh under the piece; carrying points |
| `DeformFactorization` — sparse Cholesky of the ARAP normal equations; `DeformDataRow` positional constraints; one factorisation per topology + constraint set, each solve two back-substitutions | `Engine/Deform/DeformFactorization.swift` | pins are data rows; drags change only targets |
| ARAP local–global loop (polar rotation per triangle, global solve, convergence on max vertex move) | `ARAPSolve` (P1). Before it, **three** inline copies on main at `622ec781`, not two: `ARAPRegistration.fit` (no app caller since TODO 40 step 4 — ARAPLogicTests and InterpolationEngineDiagnosticsLogicTests only), `Lattice.relaxingNewRing` (reached through `expanded(toContain:)`, also test-only now) and `Inbetween.PieceSheet.init` (`Engine/Inbetween/RigidInk.swift`, TODO 40's live caller) | extracted once; all three and Puppet call it (§3.1) |
| `VectorGeometryMap.stroke/fill(densify:)` | `Engine/VectorGeometryMap.swift` | moving vector points with densification where the map bends (as Liquify does) |
| `WarpMap`, `warpThroughMap`, `PointWarp`, `VectorWarp.mapping` | `Engine/Warp/` (built by LIQUIFY.md step L1) | raster pixels and vector points |
| Move lifecycle: `FloatingPiece` (raster), the vector float (`VectorFloatPart.liftedInside`), `nudgeVectorFloat`, `commitAnyFloatingPiece`, `MoveTransformBottomBar`'s mode picker, `distortUnavailableReason` | `Models/SelectionModels.swift`, `Models/CanvasManager+LassoMove.swift`, `Views/MoveTransformBottomBar.swift` | entering/leaving the mode, commit, refusal captions |

The cost the interpolation work recorded: a registration lattice is "~150 vertices whatever the drawing"
(VECTOR_INTERPOLATION.md "Performance", 20) and a slider tick's cost was dominated by re-factorising and re-embedding,
which `ARAPInterpolation.Interpolator` exists to hold across a drag (same section, 24/14). Puppet holds both across
a session from the start.

## 3. Rulings this spec makes (engineering)

1. **One ARAP loop.** Extract the local–global iteration into `ARAPSolve` (`Engine/Deform/ARAPSolve.swift`):
   inputs — rest lattice, a `DeformFactorization`, data-row targets, a warm-start configuration, iteration cap and
   convergence distance; output — the solved lattice. `ARAPRegistration.fit`, `Lattice.relaxingNewRing` and the
   in-between engine's `PieceSheet` call it; their copies are deleted. The result says whether the last step
   converged (`Result.converged`). `ARAPLogicTests` stay green unchanged (a refactor, no behaviour change).
2. **The mesh.** On entering Puppet, build `Lattice(covering:targetCellSize:)` over the piece's content bounds in
   the float's own (posed) space, cell size = long side / 32 clamped to ≥ 4 pt (INFERRED: ≤ 33×33 = 1,089 vertices).
   `activeCells` = cells holding ink (raster: alpha > 0 in the float's picture; vector: cells the painted bounds of
   lifted strokes and fills cover), dilated by one cell, and **only active cells carry edge terms** (`DeformFactorization.edgeTerms(cells:)` —
   `Lattice.triangles` holds every cell, and a lattice whose empty cells carry energy is one sheet). So two arms
   drawn close together but not touching bend independently; an island with no pin stays where it is (the small anchor weight already in
   `DeformFactorization` holds it).
3. **Pins are data rows.** A pin is a point embedded in the rest lattice (`DeformDataRow`, weight high enough to
   land within 0.01 pt — set by test: `PuppetRig.pinWeight` = 1e5 lands within 0.002 pt on a 200-pt arm).
   **ARAP creeps on a bend** (P1, MEASURED): after a pin is removed from a bent arm, 64 iterations leave the
   mesh 14 pt from where 3,000 put it, and the two converged answers agree to 1e-9 — one minimum, reached slowly.
   So a solve is a short call (≤ 64 iterations) that reports `isSettled`; the lane re-asks itself with nothing
   changed until it is (latest wins lets any newer edit pre-empt), and the commit settles fully (`settle()`). Dropping or removing a pin
   changes the constraint set → **one re-factorisation**; dragging a pin changes only its target → warm-started
   local–global iterations against the held factorisation. One pin dragged = the piece translates rigidly; two or
   more = a bend about the others.
4. **Vector: points move, ink stays ink.** Each lifted element maps through `LatticeWarp: PointWarp` (the rest
   lattice is an axis-aligned grid, so each point is embedded in closed form as it is mapped — the same cost as a
   held embedding, and it covers curve controls and gradient ends too) via `VectorWarp.mapping` with densification. Ids, element count, order, colour and
   brush are untouched; `VectorStroke.size` unchanged (the owner's Liquify point-edit ruling — ARAP is near-rigid,
   so a size change would be a new decision, not a consequence). Existing Distort placements on strokes keep their
   projective map, as for Liquify. Keep Full Precision marks what it wrote, as every Move nudge does.
5. **Raster: one resample of the lifted picture.** The lattice producer writes the `WarpMap` over the bent piece's
   bounds: for each texel, the bent active cell holding its centre and that cell's inverse bilinear
   (`Lattice.inverseBilinear`) to its rest point — so raster pixels and vector points in the same cel land on the
   identical map. `warpThroughMap` then samples the lifted picture with the Move's Lanczos3 filter
   (`MapWarpParams.filter`, one kernel), footprint per source axis from the map's neighbour differences. Texels off
   every bent active cell hold `WarpMap.noSource` over the whole tile, past the rect too (the footprint reads
   neighbours). Pixels are always resampled from the lifted picture, through the piece's pose (`toSource`), never from
   the previous bend. **As built the producer is on the CPU** (`LatticeWarpMap`, bands of 32 rows in
   `concurrentPerform`), not the GPU fragment pass this paragraph first named: MEASURED (§4) the map is about a third
   of the live tick (5.7 of ~17 ms) and the tick is about one 60 Hz frame on the lane, and the commit is inside R1's
   100 ms for an arm-sized piece — so a GPU producer would save at most that third. Revisit on the device figure (§10).
   The bent picture's `CGImage` is made on the lane with it (`PuppetRasterBend.Picture`); main only hands it on.
6. **Mode boundaries.** Puppet acts on the piece *as it is shown* — whatever Freeform/Uniform/Distort already did is
   the rest shape. The box handles and the rotate knob are hidden while Puppet is the mode (owner: no rotate handle);
   the move band does nothing in Puppet (pins own the touches inside the piece). What the commit does, what a drag
   with no pin under it does, and what Undo does mid-session are Q1–Q3.
7. **Refusals, said not silent.** Puppet is refused, with a caption on the Move bar (the `distortUnavailableReason`
   mechanism), for a transformation-layer pose (`.containerPose` — a pose is not pixels or points) and for an
   in-between cel (LASSO_MOVE.md §1 "Interpolation: out of scope" — the existing guard). Placed images, videos and
   text in the float are Q5.
8. **Undo.** Committing records one step labelled "Puppet Warp": on a vector float it is one more nudge-shaped step
   through the vector float's nudge path generalised from an affine/homography to a `PointWarp` arm (so Undo gives
   back the unbent float exactly where the previous nudge left it); on a raster float the bent picture becomes the
   float's `pieceImage` and is set down with the raster Move's existing single step. No pin state is saved.
9. **Saved format: none.** Pins live only for the session; committed points and pixels are ordinary content.

## 4. How it runs (SCHEDULER.md)

| When | Work | Class / where | Bound |
|---|---|---|---|
| enter Puppet | build lattice, embed the lifted points once, find active cells; factorise with no pins | R1 job | INFERRED: embedding is linear in lifted points; factorising ≤ 1,089 vertices is milliseconds |
| tap (drop / remove pin) | main records the tap and draws the pin (`CALayer`); R1 re-factorises | main pointer work; R1 | the pin appears at once; the solve is not needed until a drag |
| pin drag, each frame | main updates the target and moves the pin layer; the lane runs warm-started iterations, maps the vector points (or writes the map + resamples the raster piece) at display resolution, hands the picture to `CanvasPresenter` | the live-edit lane, **latest wins** — each solve is absolute, so a newer target cancels an older picture (rule 4) | ≤ 1 frame behind the finger; the previous picture stays meanwhile (rule 10) |
| commit | final solve; vector: map the lifted elements once at full precision; raster: full-resolution map + resample in 512² tiles (as built: one job, §10) | R1, checkpoint per tile | firm ≤ 100 ms for an ordinary piece; late keeps the live picture up |

Memory (INFERRED): the live raster map and picture are bounded by the piece's on-screen bounds at display resolution,
so ≤ the Liquify live peak for the same screen (LIQUIFY.md §6: ≤ 84 MiB on the iPad 9, typically far less because a
piece is smaller than the screen); admitted whole when Puppet is entered. The commit at full resolution is per tile
(2 MiB map + 1 MiB picture each) plus the new `pieceImage`, which is the float's own size — what any raster Move
already holds. The lattice and its factorisation are kilobytes to low megabytes (sparse Cholesky of ≤ 1,089 vertices).

MEASURED (P1, `swiftc -O` on the Mac, 11 % CPU idle — a busy machine): 0.05 ms an iteration on a 288-vertex arm
lattice, so a 64-iteration lane call is ~3 ms and a full settle after a pin removal ~40 ms there; a 1,089-vertex
lattice is ~4× (INFERRED). Per-drag cost (INFERRED; measured in step P5): 4–8 local–global iterations × (≤ 2,100 polar decompositions + two
back-substitutions) ≈ well under 1 ms CPU; vector mapping is linear in lifted points (one bilinear blend each, the
embedding being held); raster is one map pass + one resample over the piece's display-resolution bounds on the GPU.

**P5, MEASURED** (`PuppetBench`, `TEST_RUNNER_PAINTAPP_BENCH=1`, Release, iPad 9 simulator on the Mac, 2026-12-05; CPU
idle 0 % at the start of the run and 65 % at its end — another worker was building, so these are upper bounds). The owner's
5000² canvas, an arm 3000 × 300 pt held at its left end and pulled 1000 pt up over 3 s at 120 Hz (360 drag calls), two
passes each:

| | raster (3000 × 300 lifted, live at 0.324 px/pt) | vector (300 strokes, 18,300 points) |
|---|---|---|
| main, per `dragPuppetPin` call | median 0.007–0.012 ms, max 0.25 ms | median 0.004 ms, max 0.04 ms |
| main, longest span while answers land | 0.19 ms (pass B); pass A one cold 100 ms span | 0.26–1.2 ms |
| lane, per answer | median 16–17 ms, p90 18–20, max 21–23 | median 8 ms, p90 9, max 10–11 |
| answers / drag calls (latest wins coalesces the rest) | 216–230 / 360; late 0–1 | 357–361 / 360; late 0 |
| entering Puppet (the session's first job: pixels read, mesh) | 27–73 ms warm (728 ms the first in a process) | 2 ms |
| commit: the lane's job | 66–81 ms (settle + canvas-resolution picture, 5.06 M texels) | 5 ms |
| commit: to the piece down, wall | 106–185 ms | 19–21 ms |
| commit: main's longest span | 40–104 ms — the raster Move's own set-down (`commitFloatingPieceIfNeeded` renders and composites on main; not Puppet's, §10) | 14–16 ms (`warpVectorFloat` maps every point on main, §10) |

The raster tick split (same bend, on the test thread): at the screen's 0.324 px/pt, 533,610 texels — the CPU map
5.7 ms, map + GPU Lanczos resample + readback 14 ms; at canvas resolution, 5.06 M texels — map 50 ms, whole picture
72 ms. Latest wins shows as coalesced requests, not as scheduler cancellations (`cancelled` stays 0: `LatestWins`
replaces the waiting request before a job is minted). The iPad 9 is slower than the Mac's cores (INFERRED 2–3×), so
on the device the live raster tick is likely 2–3 frames behind the finger and the commit of a piece this size near or
past 100 ms; the device bench decides (§10).

## 5. What the artist sees (the parts already decided)

- The Move bar's segmented picker reads **Freeform | Uniform | Distort | Puppet**. In Puppet the box handles and the
  rotate knob disappear; the marching ants stay on the piece and bend with it.
- A tap inside the piece drops a round pin, drawn as a **hollow ring with a see-through centre** (§8 Q7): 20 pt across,
  a pink band on a white halo, a clear middle 12 pt across; the grab reach (22 pt) is unchanged. A tap on a pin removes
  it; dragging a pin bends the piece live.
- **How the ants bend** (`LatticeOutline`): the lattice covers the ink, not the loop drawn round it, and its empty
  cells carry no bend (§3.2), so the lattice's own map would leave the loop behind. The outline is carried by the ink
  it surrounds instead — a point on an inked cell by the lattice, any other point by the inverse-distance blend of
  its eight nearest inked-cell vertices' displacements — densified to half a cell at rest so straight edges bend.
  Embedded once per session on the lane, mapped with each bend there; the canvas takes it as two layer paths
  (`onPuppetAnts`), no SwiftUI pass. The bend's step writes it as the selection, so the ants after a mode switch are
  the ones shown live, and Undo gives the straight loop back.
- The commit button is on the Move bar (it applies the bend and puts the piece down, §8 Q1). Done, a tap away and tapping Move again also commit,
  as for every Move today (§5.12's three doors stay one behaviour).
- Switching to another Move mode mid-bend writes the bend as one undo step and keeps the piece selected in the new
  mode (§8 Q6; `PuppetWarpUITests` proves it). **The step rebases the float's lift** (`VectorFloat.Lift`): every
  nudge maps the lifted ink absolutely and the box is fitted to it, so without this the box hugged the straight piece
  and the next Freeform drag straightened it. The bent piece is re-expressed in the lift's space (the bend conjugated
  by `liftToNow`), the box's ink re-measured, and the step's Undo/Redo swap the lift with the elements. **On a keyframed cel**
  (checked, P5): the commit on a key frame takes a Move's bake back and keys the box's map (`commitPoseFromFloat`,
  KEYFRAMES.md §2.5's `.key` arm) — which took the bend back too. A bend is geometry, not a pose: once a bend rebased
  the lift (`VectorFloat.liftIsBent`, swapped with the lift by Undo/Redo) the drawing kept at rest is the bent lift, and
  the key holds the box's move alone (`PuppetWarpLogicTests.testABendOnAKeyframedCelIsKeptAsGeometryAndTheKeyHoldsTheBoxMove`).
- After commit, vector strokes are still separate, editable strokes: recolour, Apply Brush, the eraser and lasso
  all address them as before.

The picker is already wide (`minWidth: 200`) and the iPad 9 toolbar-gap UI test is red on main ("widest gap 11.5 pt,
needs 44", TODO "Red UI tests"); a fourth segment must be checked at 1080×810 pt landscape before it ships.

## 6. Build order

| Step | What | Deletes | Proof | Size; model; risk |
|---|---|---|---|---|
| **P0** | Owner answers Q1–Q5 (no build) | — | rulings recorded in TODO 12 | — |
| **P1** | `ARAPSolve` extracted; pin API on top (`PuppetRig`: lattice, embedding, pins, factorisation, `solve(targets:)`) | the three inline loops (§2) | `ARAPLogicTests` unchanged and green; §7.1 | ~450; Sonnet; medium |
| **P2** | `LatticeWarp: PointWarp`; vector Puppet live + commit through `VectorWarp.mapping`; the float's nudge path gains the `PointWarp` arm (`warpVectorFloat(through:label:)`). Built as the model and its lane: the live bend is held in `HeldEdit.celContent` windows (the piece's box grown by its own size, clipped to the cel); hiding the float's latched bitmap while they show, the pins' overlay, Q3's pin undo and the Q4 slider are P4's | — | §7.2 (logic half; the UI half is P4's) | ~600; Opus; medium |
| **P3** | Lattice → `WarpMap` producer (inverse bilinear per cell) + Lanczos footprint from the map in `warpThroughMap`; raster live + tiled commit | — | §7.3 | ~700; Opus; medium (GPU/CPU agreement) |
| **P4** | `TransformMode.puppet`, pin overlay and its touch arbitration (pins first, then §5.12's tap-away), refusal captions, Move-bar button per Q1 | — | §7.4 | ~900; Opus; medium (touch ownership) |
| **P5** | Gates: playcheck assertion, scheduler trace assertion, device bench when the iPad is already connected | — | §7.5 | ~400; Sonnet; low |

About **3,050 lines**. **Depends on LIQUIFY.md L1** (`Engine/Warp/`, `PointWarp`); P1 depends on nothing and can run
beside Liquify's L2–L3 (different files). P2 and P3 can run in parallel after P1 (vector vs raster files); P4 after both.

## 7. Test plan

Every assertion mutation-tested (break it, see red, restore).

1. **Solver (logic).** One pin dragged by (40, −25): every vertex moves by that vector within 0.01 pt. Two pins, one
   held, one dragged: the held pin's point stays within 0.01 pt, the dragged lands within 0.01 pt, no triangle
   inverts (all cell determinants > 0) for drags up to the piece's size — **except a drag that folds the piece back
   within half its length of the held pin** (P1 correction): a 43-pt-thick arm folded into a 76-pt hairpin crushes
   the inside of the fold however long ARAP runs, so those directions are left out and §8's fold question covers
   them. Removing a pin returns the solution to the remaining pins' answer, once both are settled (§3.3). Re-factorisation count = pin drops + removals, never per drag frame. Two disconnected
   islands: a drag on one leaves the other's vertices unmoved.
2. **Vector (logic + UI).** After a commit: same element ids and count, same sizes and colours, every point equal to
   `LatticeWarp.map` of its lifted point within 1e-6 (in order; on main `VectorWarp.mapping` still densifies, so
   the counts match only once LIQUIFY L3's points-only `VectorWarp` lands — tighten the test then); a stroke still erasable and recolourable by id. One Undo
   restores byte-identical elements at the last nudge's position; Redo returns the bend. No pin moved → elements
   byte-identical (Puppet with no drag is a no-op and records nothing).
3. **Raster (logic).** No drag → `pieceImage` byte-identical. GPU map vs CPU `Lattice` inverse: every texel's source
   within 0.01 px; GPU resample vs `ImageWarp` oracle within 1 level. A vector stroke and a raster line drawn on top of
   each other in one cel land on top of each other after the same bend (≤ 0.5 px).
4. **Drive it (UI, cold start, iPad 9 landscape screenshot looked at).** `PuppetWarpUITests`: draw an arm (vector
   layer, then raster layer, then whole cel with no selection); lasso it; Move → Puppet; tap three pins (pin count
   exposed by accessibility id); drag the end pin 200 pt; probe the screen mid-drag (the ink follows the finger) and
   after commit (ink at the dragged pin moved, at the two held pins unmoved); tap a pin → count 2; no rotate handle
   and no corner handles exposed; one Undo restores the unbent arm. A refusal caption appears for a transformation
   layer and for an in-between.
5. **Gates.** `PlaycheckGateUITests` gains a cheap assertion (a one-pin drag moves the piece and commits in one Undo
   step). Scheduler trace during a 3 s pin drag on the owner's 5000² scene: main spans ≤ 4 ms, live frames late 0,
   cancelled stale solves > 0 (latest wins is doing its job). Fast tier Debug + Release green, counts reconciled;
   UI-identifier and helper checkers clean; the existing Move UI classes (Freeform, Distort, LassoMove) run.

## 8. Questions for the owner — all answered, none open

| | question | answer |
|---|---|---|
| Q1 | what the commit button does | **applies the bend and puts the piece down**, like Done (Dec 4) |
| Q2 | a drag inside the piece where there is no pin | **drops a pin there and bends with it** in the same drag (Dec 4) |
| Q3 | Undo while pins are out, before commit | **steps back the last pin action**; the commit is one step afterwards (Dec 4) |
| Q4 | how stiff | **one Stiffness slider** replacing the left sliders, rigid by default (Dec 4) |
| Q5 | a piece with text, a placed picture or a video | **Puppet is unavailable, with a note** (Dec 4) |
| Q6 | switching Move mode mid-bend | **"Write the bend, stay up"**: write the bend as one undo step and keep the piece selected in the new mode (Dec 5) |
| Q7 | how the pins look | **hollow rings** — a ring with a see-through centre (Dec 5) |

(Also undecided, raised only if it is ever seen: when a raster piece is bent so that one part folds over another,
which part shows on top. ARAP resists folds, so this needs pins dragged across each other.)

## 9. Risks

- **Lattice resolution vs fine detail.** A 32-cell mesh bends a hand at cell granularity; fingers narrower than a cell
  bend with their neighbour. `activeCells` helps only where ink does not touch. If the owner sees it, the cell size
  becomes a function of the piece's ink thickness — still one lattice, still one solver.
- **Densification cost** on very long vector strokes through a strongly bent mesh is today's Liquify cost
  (`VectorGeometryMap`), measured there, not new.
- **Touch arbitration** is the area that has hidden silent refusals before (LASSO_MOVE.md §5.12's 122 unowned
  combinations); the enumeration in `CanvasTouchOwnerLogicTests` must gain Puppet's rows.

## 10. As built — the doors, and what is open (P3/P5, 2026-12-05)

- **A door that cannot wait sets a bent raster piece down at canvas resolution.** The pins show the bend at the
  screen's resolution; a save, a tool, layer or frame switch, or any edit that needs the canvas starts the lane's
  canvas-resolution set-down (`setDownRasterPuppet`) and, like a Liquify lift, is refused out loud until it lands
  (`prepareCanvasEdit`); a save waits for it instead (`whenHeldEditsLand`, ContentView's save). Done, a tap away and a
  mode switch go through the same lane answer. A refused canvas-resolution picture (memory) is said, and the bend stays
  on the pins. `landPuppetNow` is vector-only.
- **The ants of a raster piece moved before Puppet** are drawn where the piece is: the bent outline is in shown space,
  so the ants layers carry no transform under it (`SelectionOverlayView.applyAntsTransform`).
- `CanvasTouchOwnerLogicTests` holds raster Puppet's rows: the pins over the raster piece, the floating overlay's own
  tap-away off it.
- Open: **the device bench** (`PuppetBench` on the iPad 9 when it is connected) decides CPU vs GPU map producer and
  whether the commit needs §4's tiled, checkpointed form — as built the canvas-resolution picture is one job, admitted
  whole (16 B a texel), so a piece bent across most of a 5000² canvas (~25 M texels, INFERRED ~250 ms on the simulator)
  is past R1 and may be refused memory. **Main-thread work that is not Puppet's**, seen by the bench: the raster Move's
  lift (~100 ms) and set-down (40–104 ms) render on main at 5000² (SCHEDULER.md rule 2); the vector commit re-maps
  every point on main in `warpVectorFloat` (14–16 ms for 18,300 points) though the lane already mapped them.
  **Undo while a raster set-down is on the lane** steps back a pin action and the set-down writes the pins as they then
  stand (not tested). A folder Move holding a raster layer stays refused in Puppet ("move the raster layer on its own").
  **§7.5's playcheck assertion is not built**: a Puppet phase after the playcheck's Move failed once at "the pin
  dragged the piece down" (cause unseen) and could not be re-run on a saturated Mac (2 % idle; earlier phases flaked),
  so it was taken out rather than put in front of every install unproven. `PuppetWarpUITests` covers the pin drag.

