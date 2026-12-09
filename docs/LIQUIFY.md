# LIQUIFY — real time, and a true grab (TODO 11)

Status: **spec, 2026-12-04; L1 (the shared warp stage, `Engine/Warp/`) built 2026-12-05; L2 (the grab, `LiquifyDabs`) built 2026-12-05 — §8.1; L3 (real time, wired into the app) built 2026-12-05 — §8.2; L4–L6 (tiled lift, strokes behind the lift, gates) built
2026-12-06 — §8.3.** Owner order: after the scheduler (SCHEDULER_DESIGN.md §6, S5–S9).
Shares its raster warp stage with [PUPPET_WARP.md](PUPPET_WARP.md) (§4 here is that stage; Puppet adds a second
map producer, never a second sampler). Every figure is labelled **MEASURED** (with its source) or **INFERRED**
(arithmetic or reading of code, to be measured by the build step that names it).

## 1. The owner's words (they bind; do not re-litigate)

Nov 26, on `ee72796b`:

- *"liquify needs to be real time. It seems to lag alot."* → Liquify keeps up with the pen under
  [SCHEDULER.md](SCHEDULER.md)'s rules: main never waits, never does canvas-sized work, a touch outranks
  everything, stale work is cancelled.
- *"when power is set to 100% (default) it should be powerful enough to completely grab the original point under
  the pen, not just drag it like a smudge."* → at 100 % the pixel (or vector point) under the pen at touch-down
  stays under the pen for the whole drag. Lower power blends toward today's smudge.
- *"liquify needs a visual indicator of how big the brush is when a stroke is being made. same circle thing as the
  eraser."* → the eraser's ring (the same view), shown while a Liquify stroke is live.

Earlier rulings that still hold: Liquify is its own brush tool, not a Move-box mode (LASSO_MOVE.md §5.14, TODO
(178)); **Liquify edits vector ink as points through the normal brush renderer** — no placement, no brush-image
transform, the stroke keeps one width (owner, 2026-10-23, LASSO_MOVE.md "Liquify edits points…"); a Liquify on an
in-between is a rest-space gesture on the recipe, never per-vertex offsets and never in `localEdits`
(VECTOR_INTERPOLATION.md §2.8).

**Owner rulings, Dec 4 (answers to §10; they bind):**
- *"A liquify should never add more data to a scene, because it just changes the positions of stuff."* Liquify moves
  existing points (vector) or pixels (raster) and stores nothing else.
- **Liquify is not allowed on interpolated in-betweens** — unavailable there, with a note (liquify the key drawings
  instead). This supersedes the rest-space-gesture-on-the-recipe rule above (VECTOR_INTERPOLATION.md §2.8) for new
  gestures. Existing in-betweens that already carry a Liquify gesture: L0 checks the owner's projects (from a backup);
  if there are none, delete the recipe-gesture path entirely; if there are some, ask him before deciding.
  (Owner, Dec 6: *"on dec 4 i meant on inbetweens from the other interpolation"* — the refusal is for keyframe animation's **tweened frames** (the graph editor's eased transforms and poses), and it stands there. On drawing interpolation's **in-betweens** (TODO 40) he wants Liquify and Puppet, once TODO 11 and 12 are mature; until that step is built, the app keeps refusing both.)
- Q3: **the lasso edge is a wall** — nothing outside the selection changes (today's rule).
- Q1, answered from L0's pictures (contact sheet sent Dec 4): **A — carried along the path** (Forward Warp: the ink
  under the brush rides with the pen through every turn). B is not built (its formula also folds past 0.88 × radius).
- Power: **default 100 %, and lower power is linear** — 50 % moves the touched spot half way along the pen's path
  (the L0 render of A at 50 % moved it only a fifth: fix the falloff/power law so it is linear). The code's default
  today is 50 % (`Models/ToolProfile.swift:61`) — change it to 100 %.

## 2. What exists today, and why it lags

Files: `Engine/LiquifyField.swift` (the field), `Models/LiquifyProcedure.swift` (one tick's picture),
`Models/CanvasManager+Liquify.swift` (session, hold, commit), `Engine/CelPixelSnapshot.swift`
(`liquifiedPatch`, the raster render), `Engine/ImageWarp.swift` (`warp(inverseTexelMap:)`, the CPU sampler),
`Views/Canvas/StrokeCanvasView.swift` (`beginLiquifyGesture` … `finishLiquifyGesture`).

**The model.** A gesture is the brush's dab walk (`BrushStamper.LiveWalk`, with spacing and scatter). Each dab is
a velocity field integrated in Euler substeps; the whole gesture is the sequential composition of every dab.
Push's per-dab velocity is `travel × min(1, 0.08·r / |travel|) × coverage × power`
(`LiquifyField.velocity`, `pushClamp`): **a dab moves ink at most 8 % of the brush radius**, scaled by the tip's
falloff and the brush alpha. That cap is why 100 % smudges: with 2 px dab spacing on a 100 px brush the pen moves
2 px per dab and the ink under its centre moves ≤ 2 px × coverage — anything below full coverage slips behind,
and the slip compounds every dab (INFERRED from the code; the owner's report is the observation).

**Why it lags** (structure from the code; costs MEASURED where cited):

1. **Every tick redoes the whole gesture.** Each touch sample calls `holdLiquify`, which builds a new
   `LiquifyProcedure` for the entire gesture; `LiquifyField(gesture)` re-walks every sample from the first, and
   `liquifiedPatch` re-renders the **whole union window** of every dab so far from the original pixels. `LatestWins`
   drops stale ticks (good), but each surviving tick's cost grows with the stroke, so pictures arrive further and
   further apart as the stroke gets longer.
2. **Per pixel, the raster render inverts every overlapping dab on the CPU.** For each destination pixel,
   `inverseSolution` walks back through every dab in its 64-px bin, each substep a fixed-point solve of up to 32
   evaluations. **MEASURED** (PERFORMANCE.md "Exact inverse batching", 2026-10-22, Release, M5 simulator): one
   500 pt push with a 100 pt brush = 67,100 window pixels, 48.2 M velocity evaluations (~720 per pixel), **0.17 s**
   per picture with Round Hard and **1.87 s** with Streaky. A CPU sample of the patterned case spent 53 % in
   `AlphaMask.sample` (MEASURED, same section). The owner's iPad 9 is slower than an M5 simulator (INFERRED;
   not measured for Liquify).
3. **The window is composited through Core Graphics every tick** (`CelPixelSnapshot.render`: draw the baked and
   raster tiers into a new surface, convert to premultiplied bytes) before the warp starts.
4. **Vector ink is re-mapped from scratch every tick** (`LiquifyField.mapping` over every element in the field's
   bounds) and the window's ink re-rendered; on an in-between, `LiquifyProcedure.resolved` also **re-evaluates
   the recipe twice per tick** (before and after the gesture).
5. **Window refusals.** `liquifyWorkingBytes = source·16 + destination·8` against the 192 MiB texture budget
   refuses any window above about 3000² (INFERRED arithmetic; AUDIT-2026-11-16 row "CelPixelSnapshot.swift:66-68"),
   and the notice says only "couldn't be prepared" (TODO "Nov 16 audit findings").
6. **Main can wait on it.** `settlePendingLiquifyProcedure` (an edit boundary: Undo, tool switch) resolves the
   procedure **on the calling thread**, and `LiquifyProcedure.resolved` blocks on `NSCondition` while another
   thread resolves — a canvas-sized render and a wait on main, both forbidden by SCHEDULER.md rules 1–2.

## 3. Rulings this spec makes (engineering; each follows from §1 and the standing rules)

1. **Push becomes a grab.** Per dab, displacement `d(x) = p · w(x − c) · Δ`, where `c` is the pen's previous
   position, `Δ` the pen's move since then, `w` the tip coverage normalised so the **centre is exactly 1**
   (falloff, tip image and paper grain shape the surroundings, never the centre), and `p` the power. At `p = 1`
   the point at `c` moves exactly `Δ`, i.e. to the pen: the grab invariant holds by construction, dab after dab.
   At `p < 1` the centre moves `pΔ`, falls behind the pen and slips out of the brush — today's smudge, reached
   continuously. The 8 % cap goes. (Which *kind* of grab — path-following or rubber-sheet — is Q1. This rule is
   Q1's option A; option B replaces the per-dab `Δ` and `c` with the pen's offset from the touch-down point,
   `d(x) = p · w(x − c₀) · (pen − c₀)`, and the live map is then rebuilt over one brush region each frame, latest
   wins, instead of updated. Everything else in this spec holds for either.)
2. **Dab centres follow the pen, not the scatter.** For Push the displacement centre is the pen path resampled
   at the brush's spacing; position scatter/jitter would break the grab, so it does not move the centre. Size,
   pressure, tip image, rotation and paper still apply. Pinch, Expand and Twirl keep today's per-dab velocities
   and walk unchanged.
3. **Each dab stays invertible.** A dab whose `p·|Δ|·max|∇w| > ½` is split into substeps (today's
   `substepCount` idea, with the bound recomputed for the grab). Composition of invertible submaps is invertible,
   so the raster inverse exists everywhere and the vector forward map never folds.
4. **Raster keeps an inverse map; vector keeps a forward map; both evaluate the same per-dab function.** The
   raster picture is the original pixels sampled through a map `M(y)` = "where the ink now at `y` came from".
   A new dab updates it as `M ← M ∘ D⁻¹` over the dab's footprint only (`D⁻¹` by fixed-point iteration, which
   rule 3 makes contracting). Vector points apply `D` forward. Pixels are resampled **once** from the original,
   never re-sampled from the previous tick — no blur accumulates however long the stroke.
5. **Work per dab is bounded by the dab, not the stroke.** The live update touches only the new dabs'
   footprints. The whole gesture is replayed exactly once, at lift, at full resolution (§5).
6. **The live picture is bounded by the screen, not the canvas.** A Pencil or one-finger gesture cannot pan or
   zoom, so everything a Liquify stroke can change while live is on screen at touch-down. The live map and live
   picture cover the visible canvas rectangle (plus one maximum brush radius of apron) at
   `min(1, display scale)` resolution. Memory is read from the machine's screen, never from the canvas size
   (AGENTS.md "machine-independent"). A second finger that starts a pan ends the gesture as it ends a stroke today.
7. **Selection.** With a region selection the displacement still falls to zero at the selection edge (today's
   `selectionCoverage`), so nothing outside it changes. Whether grabbed ink may be pulled across the edge is Q3.
8. **Undo is unchanged:** one Liquify stroke is one step (`registerUndoableCelChange(label: .liquify)`); raster
   Undo restores the kept `RasterSource`, vector Undo applies the `CelVectorChange` delta, an in-between restores
   the `CelRecipeChange`. No map is kept for Undo.
9. **Saved format: none for raster or plain vector** — committed pixels and committed points are what is saved,
   as today. `LiquifyDeformation` (brush, size, power, mode, seed, samples, selection, captures) stays the saved
   definition on recipes; only what Push *means* when a recipe re-evaluates changes. What to do about in-betweens
   already carrying a Push is Q2.

## 4. The shared warp stage (Liquify builds it; Puppet reuses it)

New folder `Engine/Warp/`, dependency-free like `Engine/Deform/` (CoreGraphics/Foundation/Metal only), so its CPU
references compile into the test target.

- **`WarpMap`** — an inverse map over a rectangle at a chosen resolution: RG32Float per texel (8 bytes), stored as
  512² tiles allocated only where the map is not identity. RG32F because a grab can move ink thousands of pixels
  and half floats lose whole pixels above 2048 (INFERRED: Float16 spacing is 2 at 2048–4096).
- **`warpThroughMap`** — one Metal kernel: for each destination texel read `M`, sample the source premultiplied
  (today's `ImageWarp` bilinear for Liquify; the Move's Lanczos3 footprint for Puppet — a filter parameter, one
  kernel), write the picture tile. Its CPU reference is today's `ImageWarp.warp(source:…inverseTexelMap:)`, kept
  as the oracle the agreement tests compare against (the `MetalWarpEngine` pattern that exists).
- **Map producers** — the only model-specific part. Liquify's is `liquifyDabs` (a kernel that applies rule 4's
  `M ← M ∘ D⁻¹` for a batch of dabs over their footprint, ping-ponging through one scratch rectangle the size of
  the largest dab box). Puppet's is the lattice rasteriser (PUPPET_WARP.md §4).
- **No `waitUntilCompleted` on any caller that matters.** The existing `MetalWarpEngine.dispatch` blocks its
  thread; the new path signals completion to the lane (SCHEDULER.md rule 1 for main; the lane itself must not
  hold an R1 slot while the GPU runs).
- **`PointWarp`** — the vector seam: `map(_ point:) -> CGPoint` plus the bounds it can change.
  `LiquifyField` and Puppet's `LatticeWarp` conform; today's `LiquifyField.mapping(_:)` becomes
  `VectorWarp.mapping(_:through: PointWarp, …)` over `VectorGeometryMap.stroke/fill(densify:)` — one vector
  deform path for both features.

Deleted when this lands (whole, per "remove cleanly"): `LiquifyField.inverseSolution`, `inverseSubmap`,
`inverseResult`, `InverseResult`/`InverseSolution`, `inverseBatchSize`; `CelPixelSnapshot.liquifiedPatch` and
`liquifyWorkingBytes`; the per-tick `LiquifyProcedure` rebuild in `holdLiquify`; `pushClamp`.

## 5. How it runs (SCHEDULER.md)

| When | Work | Class / where | Bound |
|---|---|---|---|
| touch-down | capture the cel's immutable source (`CelPixelSnapshot`/`RasterSource`, no copy), the visible rect, the current layer picture at display resolution as the live source; admit the live peak **once** from the memory manager | main records only; admission R1 | refused → notice before any ink moves (never part-way) |
| each touch sample | append to the gesture's sample ring; move the nib ring (`CALayer` path) | main, R0 | pointer work, ≤ 4 ms main budget untouched |
| each display frame while down | drain samples → brush walk → new dabs; GPU: `liquifyDabs` on the live map, `warpThroughMap` over the new dabs' dirty rect into the live picture; vector: apply the new dabs forward to the touched points, re-render the changed strokes; hand the finished picture to `CanvasPresenter` | the live-ink lane (`StrokeScratch.renderQueue` today, R0 feed per SCHEDULER_DESIGN.md §1), off main | ≤ 1 frame behind the pen; if a frame's work is late the next frame **coalesces** all pending dabs into one encode (dabs accumulate, so none is dropped) |
| lift | full-resolution replay: per 512² tile, the dabs whose boxes touch it (today's 64-px bins), build the map tile, resample from the original, write the tile; vector: apply the whole gesture to the original points once (the live points are discarded, not committed, so the saved result is exact); recipe cel: append the deformation and evaluate once | R1 job, tiles across cores/GPU, checkpoint per tile | firm ≤ 100 ms on the iPad 9 at 5000² for an ordinary stroke (see §6); late shows the live picture meanwhile (rule 10), never a freeze |
| Undo / tool switch during the lift's job | **as built (§8.3):** Undo takes the stroke back, or waits behind strokes drawn since; a tool switch passes | R1 order | main never resolves the procedure (`settlePending` deleted) |
| a stroke or a second Liquify before the lift lands | **owner, Dec 6 / Dec 7 (§8.3, §8.4):** raster or vector, brush or eraser, or another Liquify — drawn at once, lands after the lift; any other edit is refused out loud | main records; the write waits in order | never refused, main never waits |

**In-betweens.** At touch-down the recipe is evaluated once *without* the new gesture (R1); the live preview applies
the live field to that evaluated ink in shown space. The lift appends the gesture to the recipe and evaluates once.
VECTOR_INTERPOLATION.md §2.8 says a gesture captured at *t* reproduces its shown-space effect at *t*; the build
proves it with a test (§8) rather than assuming it.

## 6. Cost at 5000² on the iPad 9

All INFERRED until build step L6 measures them on the device; arithmetic shown.

- **Live memory (admitted at touch-down, constant per machine).** Visible rect at ≤ display resolution: the iPad 9
  screen is 2160×1620 px = 3.50 M texels. Map 3.50 M × 8 B = **28 MiB**; live picture 3.50 M × 4 B = **14 MiB**
  (this is the live stroke's window SCHEDULER_DESIGN.md §3 already reserves in R0); dab scratch ≤ one dab box,
  capped at the visible rect = **≤ 28 MiB**; live source picture at display resolution = **14 MiB**. Peak
  **≤ 84 MiB**, typically ~45 MiB (scratch is the dab box, not the screen). A larger screen scales it; the canvas
  size does not enter. Compare today: one 3000² window needs 216 MB and is refused.
- **Live GPU work per dab.** A dab touches `π r²` texels at display resolution: a 100 pt brush at fit zoom on 5000²
  (display scale ≈ 0.32) is ~2,500 texels; at 100 % zoom ~7,900. Per texel ≈ 3 fixed-point iterations × (tip sample
  + bilinear map read) ≈ 60 operations → ≤ 0.5 M operations per dab, then resampling the dirty rect. A13 GPU
  throughput is in the hundreds of GFLOPS, so even 30 dabs per frame is well under 1 ms of GPU (INFERRED). The CPU
  side is the brush walk (unchanged from today's live ink) and command encoding.
- **Live vector work per dab.** Forward-map the points inside the dab's box: proportional to ink under the brush,
  independent of stroke length; the re-render is the changed strokes' painted bounds, as for any held vector edit.
- **`warpThroughMap` itself** (L1, MEASURED 2026-12-05, `WarpThroughMapBench`, simulator on the Mac's GPU, Debug
  of the test bundle, CPU 59–64 % idle, four warm samples): a 5000² destination through a map written everywhere
  (100 tiles, 200 MiB) is **4.4–7.7 ms** commit-to-completion; one 512² lift tile 1.2–6.7 ms, which is the command
  buffer's round trip, not the resample. The simulator's GPU clock read 0.11 ms for the full frame — not credible,
  not used. The bytes-in/bytes-out form at 5000² delivers in 600–690 ms, almost all of it the CPU upload and
  readback of 95 MiB pictures (95–250 ms of it on the calling lane): L3/L4 encode into textures they hold
  (`encodeWarpThroughMap`), never through bytes. The iPad 9's A13 is not measured (INFERRED slower; L6).
- **Lift (full resolution).** Total dab-texel updates = Σ dab areas: 2,000 dabs of a 100 px brush ≈ 15.7 M
  texel-updates ≈ 1 G operations ≈ **~10 ms GPU**; resampling the touched tiles (say 40 tiles × 262 k texels)
  is a few ms more. A 500 px brush is 25× the dab area — ~250 ms, over R1's 100 ms, so the live picture stays up a
  little longer; it is late, not frozen. Lift memory: per tile 2 MiB map + 1 MiB picture, × tiles in flight
  (bounded by cores and admission), plus the new cel picture the commit writes (today one canvas: 95 MiB at
  5000², the same as a raster stroke landing — TODO 6's dirty-tile Undo is where that shrinks, not here).

## 7. The nib ring

Reuse `StrokeCanvasView.updateEraserFootprint` (one `CAShapeLayer` in `poseSpace`, hairline at any zoom, no implicit
animation) and generalise its guard from *vector eraser* to *vector eraser or Liquify on any layer*. Radius: the
dab radius at this sample's pressure, `StrokeGeometry.stampRadius(forPressure:brush:size:)` — the radius the field
uses, so the ring is the exact footprint. Shown from touch-down, moved with each sample, hidden at lift and on
cancel. Rename it for what it now is (`nibRing`); the raster eraser does not gain a ring (not asked).

## 8. Build order

| Step | What | Deletes | Proof | Size; model; risk |
|---|---|---|---|---|
| **L0** | A/B stills for Q1 (path-following vs rubber-sheet) and power 100/60/30 %, rendered by a CPU reference inside a test on a drawn test sheet; send to the owner at iPad 9 landscape size | — (test only) | owner rules Q1–Q3 | ~250 lines; Sonnet; low |
| **L1** | `Engine/Warp/`: `WarpMap`, `warpThroughMap` (+ CPU oracle = `ImageWarp.warp`), completion-based dispatch, `PointWarp` + `VectorWarp.mapping` | `LiquifyField.mapping` (moved, not copied) | agreement tests GPU vs CPU (exact bytes where today's are exact, else ≤ 1 level); existing Liquify tests green | ~700; Opus; medium |
| **L2** | Grab model in `LiquifyField` (rules 1–3), `liquifyDabs` producer + CPU reference; raster commit through the map at full resolution, still per tick for now | inverse solver, `liquifiedPatch`, `liquifyWorkingBytes`, `pushClamp` | grab invariant tests (§9.1); Pinch/Expand/Twirl pictures unchanged within 1 level; Q2's answer applied | ~900; Opus; high (numerics) |
| **L3** | Real time: incremental live lane at display resolution, screen-bounded admission at touch-down, coalescing, presenter hand-off; in-between base evaluated once; edit boundaries queue instead of settling on main | per-tick `LiquifyProcedure` rebuild; `settlePendingLiquifyProcedure` on main; the `NSCondition` wait | §9.2 | ~1,200; Opus; high |
| **L4** | Lift as a tiled R1 replay with per-tile checkpoints; notice text names the cause ("not enough memory for Liquify on this screen") | the whole-window lift path (L3 put it on its own lane, §8.2) | §9.3 | ~500; Sonnet; medium |
| **L5** | Nib ring for Liquify (raster + vector) | `eraserFootprintLayer` name | §9.4 | ~150; Sonnet; low |
| **L6** | Gates: playcheck assertion, scheduler trace assertion, device bench when the iPad is already connected | — | §9.5 | ~400; Sonnet; low |

About **4,100 lines** in all (TODO's "medium" undercounts: the lag is structural). L1 is shared with Puppet and
must merge first; L5 needs nothing else and can go any time.

### 8.1 L2 as built (2026-12-05) — what the build settled

- **Rule 1 amended: the grab's centre follows a *follower*, not the pen.** With `c` = the pen's previous position,
  a lower power cannot be linear: the centre slips out of the brush and stops (a smudge, not 60 %). The follower
  walks the pen's dab sites (unscattered, rule 2) at `power × arc length`; each dab's `c` is the follower's previous
  position and `Δ` its move. At 100 % the follower *is* the pen (no path is kept). MEASURED
  (`LiquifyGrabLogicTests`, 300 px curve): the touched point ends 298.80 / 179.28 / 89.64 px along for 100 / 60 /
  30 % against 298.79 / 179.28 / 89.64 expected, never moving backwards.
- **The grab's weight has a flat core** (`LiquifyField.grabCore` = max(2, 0.1·r)): exactly 1 within it, blended
  to the tip over the next core-width. A weight that peaks in a point (Round Soft's linear cone, an image tip's
  middle) is unstable under a grab — a point a hair off-centre lags, lags more, and its lag grows ×e every
  core-width of travel — so the texel under the pen read ink from far ahead of it: MEASURED 44 px (Round Soft) and
  265 px (Streaky) after a 300 px drag before the core, < 0.001 px after. An image tip is first normalised by its
  middle (or its peak, if the middle is empty).
- **Rule 4 amended: the old map is read once per batch, not once per dab.** `M ← M ∘ D⁻¹` read bilinearly after
  every dab is semi-Lagrangian advection, and it diffuses: a grab sweeps the ink ahead of it into a band whose
  map is nearly a jump, and each read blurs that band about a texel further into the rigid core, until the pen's
  texel reads ink from far ahead (MEASURED: 35 px for Round Soft, 136 px for Streaky after a 300 px drag, while
  the forward field kept the touched point within 10⁻¹¹ px). `liquifyBatch` (GPU) and `referenceApply` (CPU) undo
  every dab of a batch exactly per texel, last first, then read the old map once. A batch is the run of dabs whose
  footprints share a scratch of a megapixel (or the largest dab), so a drag reads the map once per ~1,000 px of
  travel. **This binds L3:** an incremental live map must read once per tick (or batch), never per dab, and the
  diffusion over many ticks is the open risk L3 must measure (§11).
- **§9.1's "dot centroid within 0.5 px" holds for a hard tip only** — refuted premise for soft tips: a soft grab
  carries the touched point exactly but stretches the dot's off-centre ink into a trail behind the pen (that is
  model A). The tests assert the exact invariant instead: the vector point under the pen at touch-down is under
  the pen after every dab, and the raster map's source at the pen's texel is the touched point.
- **No fold, tested per substep.** A Push substep is split until `|Δ|/n · max|∇w| ≤ ¼` (stricter than rule 3's ½;
  the fixed-point inverse then quarters its error each pass), the bound including the core's blend, the grain and
  the one-point selection ramp. The test measures every substep's displacement gradient. A finite-difference
  Jacobian of the whole gesture is not a usable test: a hard grab compresses the ink ahead of it by
  e^(travel/ramp), so the composed determinant underflows to noise while every substep is exact.
- **The raster commit is window-exact.** `CelPixelSnapshot.liquified(by:in:through:)` covers exactly the
  requested window (the surface presents only a picture whose window matches) and is nil when the gesture's map
  reaches outside it — never a partial picture. Its working memory is admitted as the answer it is (TODO 13: never
  refused). The GPU producer waits for its own command buffer on the R1 Liquify lane (L3 makes it completion-based);
  with more than one tip image in a gesture, or no Metal, the CPU reference makes the map.
- **The selection is a wall on the GPU too**: its coverage is rasterised with a 1.5-point inset ramp, so a bilinear
  read is positive only strictly inside; MEASURED 0 exterior pixels changed, every mode, GPU and CPU.
- **Vector Liquify moves existing points only** (owner, Dec 4): no densifying. A line whose points the brush does
  not reach keeps its shape even where the brush crosses it between two points; a fill's curve keeps its control
  points when its actual line is untouched (`VectorGeometryMap.pointPath`). Draw denser to bend a sparse line.
- **Not allowed on in-betweens** (owner, Dec 4): `beginLiquify` refuses with `.cannotLiquifyDerivedFrame`. The
  recipe path is gone from the session and the procedure; `InterpolationEvaluator` still evaluates an existing
  recipe's deformations (TODO 40's worker removes that). No record says what L0's check of existing in-between
  gestures found.
- **Power defaults to 100 %** (`ToolProfile`).
- **Pinch, Expand, Twirl** keep today's velocities and substeps; their pictures now come through the map. MEASURED
  against the exact per-pixel composition (what the deleted solver computed; `LiquifyGrabLogicTests`, 480² drawing,
  Round Soft / Round Hard / Streaky, simulator GPU, 2026-12-05): wherever the gesture does not squeeze the picture
  (neighbouring texels' sources ≤ 2 px apart) the map's source is within **10⁻⁴ px** and the picture **within 1
  level** — §8's bar, met there. Where a hard edge squeezes a band of source into a texel, the source is within
  0.015 px and the picture within 3 levels: both are point samples of an aliased band. Push, same measure: calm
  ≤ 0.041 px (Round Hard, beside the swept band), squeezed ≤ 0.36 px. GPU (Float) against the CPU reference
  (double): ≤ 10⁻³ px where calm, 0.067 px beside a hard grab's band.
- **Per-tick commit at 5000²** MEASURED (`LiquifyBench.testPerTickCommitAt5000Squared`, Release, iPad (9th
  generation) simulator on this Mac's GPU, 2026-12-05, CPU 78 % idle before and 76 % after): a Round Soft size-300
  100 % grab dragged 1,500 px; one tick's commit (`CelPixelSnapshot.liquified(by:in:)`: the whole field through a
  fresh map, then the window's picture) takes a warm median of **14.6 ms** with 21 dabs in the field (662×302 window),
  **33.8 ms** with 42 (1040×302) and **62.2 ms** with 84 (1796×302); the first take is 20–61 ms. The cost grows with the
  gesture's length, because L2 still recomposes every dab on every tick. It passes 16 ms after about a quarter of
  this stroke. L3's live lane (an incremental map, one batch per tick) is what brings it back under a frame. INFERRED: the
  iPad 9's A13 GPU is slower than this Mac's, so the crossover comes sooner there.

### 8.2 L3 as built (2026-12-05) — real time in the app

- **`LiquifyLive`** (`Engine/Warp/LiquifyLive.swift`) is rule 5–6's lane:
  - one map and one picture over the visible canvas at touch-down, at `min(1, screen px/pt)`;
  - memory admitted once (`liveBytes`): 90 MiB on the iPad 9 screen, 144 MiB on a 2732×2048 screen, 46 MiB on a phone, the same for a 5000² and a 10000² canvas;
  - each tick takes only the dabs offered since the last, as one batch (a late tick's dabs coalesce into the next; none dropped);
  - it resamples only their footprint.
- **The pinned core (binds §3 rule 4 for any incremental map).** Reading the old map once a tick wears in the exactly translated zone around the pen by about a texel a tick, and the error then compounds. MEASURED: 1 dab a tick, half resolution, a dot 114 texels behind the pen after 126 ticks, CPU and GPU alike. Widening the core alone changed nothing. Each tick now writes the core exactly from the grab invariant: the ink in the core is the touch-down core's ink carried by the follower's whole travel, so `M(y) = y − T` over the narrowest core seen. The live core is at least 4 grid texels (`minimumCore`). Result: 6×10⁻¹⁴ texels, fully opaque. Under a selection, see the wall ruling below.
- **The core's tick at 5000², alone — MEASURED.**
  - Conditions: `LiquifyBench.testLiveTickAt5000Squared`, Release, iPad (9th generation) simulator on this Mac's GPU, 2026-12-05, CPU 77–79 % idle. The stroke is §8.1's: Round Soft 300, a 100 % grab over 1,500 px, 2 dabs a tick. The grid is 1620² (the iPad 9 screen at fit). A tick = offer + batch + pinned core + dirty resample and readback + the presenter's image copy.
  - Results: median 3.55 / 3.17 / 3.07 ms over the first / middle / last third (pass A) and 3.04 / 2.91 / 3.09 ms (pass B). That is flat in the stroke's length and under a frame; at most 4.75 ms after the first tick.
  - The first tick, 10–22 ms, makes and uploads the textures: the app does that at touch-down, on the lane.
  - Compare L2's per-tick commit of the same stroke: 14.6 → 62.2 ms and rising.
- **Wired into the app.**
  - **Touch-down** (`StrokeCanvasView.beginLiquifyGesture` → `CanvasManager.beginLiquify(screen:)`): on main, the
    grid's geometry only — the visible canvas plus one brush size, at the screen's pixels per point
    (`liquifyScreen()`). The touch-down picture (`LiquifySession.touchDownPicture`, the cel as shown through its ink
    and backing poses) and `liveBytes`' admission (`LiquifyLive.prepare`) run on the live lane before its first tick;
    a refusal raises the notice and ends the stroke before any ink moves.
  - **Each sample** (`holdLiquify`): main offers the dabs (`LiquifyLive.offer`) and asks `liquifyPictures`
    (`LatestWins`) for a tick; the tick advances, makes the image and lands a `LiquifyFrame` the presenter draws on a
    grid-sized surface scaled by `1/scale` (`presentHeldEdit`). Ticks asked for while one is in flight run as one.
  - **Lift** (`commitLiquify`): main packs the samples and asks `liquifyLift` (its own `LatestWins`) for
    `LiquifyProcedure.lift` — the full-resolution replay and the new cel picture (`committing`), both on the lane. The
    landing on main checks the cel is still the one the gesture began on and registers **one undo step**; the
    presenter keeps the last live picture until it lands. The lift is still L2's whole-window replay (L4 tiles it).
  - **Deleted:** the per-tick procedure rebuild, `settlePendingLiquifyProcedure`, the `NSCondition` wait and the
    `finishWhenPresented`/`didPresent` commit driving.
- **Edit boundaries while a Liquify is held or lifting (ruling; amended Dec 6, §8.3).** Main never waits for the lift.
  **Undo** takes the Liquify back and the press is spent (the fill's rule, `takeBackDrawingFill`); its late answer cannot
  land. A stroke (raster or vector) or a second Liquify is drawn at once and lands after the lift (§8.3, §8.4);
  **every other edit** — a video insert, a fill — is **refused out loud** (`.drawingSourceUnavailable`) and the lift still lands;
  nothing is lost silently. **A save waits instead** (`whenLiquifyEnds`, used by `ContentView.saveIfNeeded` under a background task): the app going to
  the background mid-lift saves once the lift lands, with the stroke and every edit before it. A refused save would
  have leaned on the autosave timer, which suspension can outrun.
- **The pinned core under a selection (ruling; the owner's "the lasso edge is a wall").** The core is pinned only
  while every dab's swept core (its core radius plus its travel) has stayed inside the selection clear of the wall's
  1-point ramp (`LiquifyField.isClearOfWall`) — there the selection changes nothing, so pinning moves nothing the wall
  holds. The first dab whose sweep reaches the ramp ends pinning for the gesture; from then on the batch, which
  respects the wall, carries the grab. Tested both ways: inside a selection the dot stays under the pen exactly as
  without one; dragged on past the wall, nothing reaches past it. **Open (field, L2's):** ink pushed into the wall
  is squeezed into the 1-point ramp; on the half-resolution live grid no texel of the dot is left — the lift's
  full-resolution picture is not yet compared (§9.3).
- **Live vector ink is warped as pixels; the lift maps its points (decision, visible).** The live picture is the cel's
  whole content in the region — vector ink included — warped as pixels, so the per-tick cost does not grow with the
  ink. Consequence: until the lift, a vector line in the field's soft falloff stretches with the pixels (its edge
  nearer the pen moves more), showing as a grey ghost a few pixels wide; the lift forward-maps the points and redraws
  the line at its own width, crisp. Seen in `LiquifyUITests`' vector push (a line at 0.92 of the touch-down radius,
  Release, simulator, Dec 5). If the owner objects, the per-tick vector path is: keep the live elements, apply each
  tick's `field.slice` to the points its bounds touch and redraw that ink over the dirty rect on the warped backing.
- **The nib ring (§7, L5 folded in).** `updateEraserFootprint` → `updateNibRing`, `eraserFootprintLayer` →
  `nibRingLayer`; shown while a Liquify stroke is live on any layer, moved with each sample, hidden at lift and
  cancel; the gesture trace (`liquify,<live frames>,0,0,<ring diameter>`) reports it.
- **In the app, per tick at 5000² — MEASURED** (`LiquifyBench.testLiveTickThroughTheManagerAt5000Squared`, Release,
  iPad (9th generation) simulator on this Mac, 2026-12-05; four runs of two passes each, at `cade829b` (runs 1–2) and
  `941b1f39` (runs 3–4, which also time main's brush walk apart and the lift's landing by its callback); CPU 52 / 57 /
  58 / 17 % idle at the runs' starts — the Mac was not quiet). The same stroke as above, fed a sample at a time at
  120 Hz through `beginLiquify` → `holdLiquify` → `commitLiquify` on a 5000² raster cel seen whole (grid 1620²):
  - **A picture, on the live lane** (the scheduler's own measure, whole ms): median per third of the stroke **5–10 ms
    in every pass, flat in the stroke's length** (run 4: 6/6/6 and 6/6/6); means 6–13 ms. Single pictures reached
    14–139 ms on the busy Mac; the dabs behind a late picture coalesce into the next, none is dropped. 82–83 pictures
    for 84 dabs.
  - **The first picture** — the touch-down picture, `liveBytes`' admission and the texture upload — is 84–229 ms, on
    the lane; main does not wait for it.
  - **Main, per sample** (`holdLiquify`): median **0.06–0.10 ms**. The worst sample of a second pass is 0.9–22 ms
    (0–4 of 501 samples over 2 ms, inside the scheduler's submit, one-offs). The worst of a process's first pass,
    74–128 ms, is `beginLiveEdit`'s `objectWillChange.send()` the first time anything publishes in the test process
    (70 ms, then 0.7 ms — found with temporary probes in Debug); the app has published long before its first
    Liquify.
  - **Lift:** main's `commitLiquify` 0.3–1.2 ms; the replay and new cel picture on the lift's lane 102–141 ms; it
    lands **106–117 ms** after the commit (runs 3–4), as **one undo step**.
  - The core alone (`testLiveTickAt5000Squared`, interleaved with runs 1–2): median 3.4–5.9 ms. The rest of the
    in-app tick is the image the presenter draws and the scheduler's hand-off.

### 8.3 L4–L6 as built (2026-12-06)

- **The lift is one map, then a resample a tile at a time** (`CelPixelSnapshot.liquified(by:through:engine:isCancelled:)`
  → `.unchanged/.moved/.cancelled/.refused/.failed`). The map cannot be built per output tile: §8.1's batch read makes a
  batch read the map the previous one wrote anywhere in its union. So the whole sparse map is filled once (GPU, else the
  CPU reference), the tiers are flattened once into the new picture (the one canvas allocation the commit needs
  anyway), and each written 512² map tile is resampled from the source it reads (`WarpMap.sourceBounds(of:)`), with a
  cancel checkpoint between tiles. Moved tiles are written only after all are made: a grab carries ink across tile
  edges, so a tile's source can lie under another tile. Tested: CPU tiled = CPU reference exactly (push, twirl); GPU
  tiled = GPU whole picture exactly. Deleted: `CelPixelSnapshot.Patch`, the window lift and `committing`,
  `CelContentPicture`'s `patch`, `LiquifyProcedure.window`, `LiquifyDabs.picture` (now test-only).
- **Undo mid-lift stops it**: `HeldLiquify.liftCancel`, set by `takeBackLiquify`; the replay stops at its next tile.
- **The notice names the cause**: `CanvasNotice.Kind.liquifyNeedsMemory` when the live peak or the lift is refused for
  memory; unreadable pixels keep `.drawingSourceUnavailable`.
- **A raster stroke drawn while the lift computes is drawn at once and lands after it** (owner, Dec 6: never refused).
  - The stroke starts as any stroke (`prepareCanvasEdit(strokeBehindLift:)`; nothing else can be pending — the Liquify
    began with `beginCanvasEdit`). A tool switch during the lift passes (`commitAllInteractiveState`), else picking the
    brush after a Liquify was itself refused.
  - At pen-up its write waits (`CanvasManager.landAfterLiquify`, in `liquifyEndWaiters` order) and its picture is held on
    screen (`UnlandedInk.Picture.landsByID`, taken down by id when written). The write resolves the cel's pixels from
    the document when it runs — the Liquify's, since it lands first — so Undo takes the stroke, the next Undo the
    Liquify. An Undo pressed while strokes wait waits behind them (`takeBackLiquify`), never on main.
  - **On screen it is over the Liquify as it will land**: the Liquify's held picture is drawn beneath held ink, its hole
    covers only held ink older than it, and newer erasures punch it (`UnlandedInk.displayPlan(heldEdit:)`,
    `StrokeCanvasView.punchHeldEdit`). An eraser shows its removal against the live picture during the lift
    (`CanvasView.eraserBackdrop`; a posed layer keeps the cel's picture) and against the lifted one once it lands
    (`StrokeScratch.rebase`).
  - Vector strokes and a second Liquify: §8.4 (owner, Dec 7).
  - UI tests hold the lift with `-uiTestHoldLiquifyLift <seconds>` (simulator only), and compare reads as ink per probe
    row: a probe row on an anti-aliased edge's step reads that edge a pixel either way from read to read (MEASURED: two
    identical screenshots, eight probes flipped on one row).
- **The nib ring's proof (L5)**: `LiquifyRasterUITests`' cold raster test sees the ring around the held finger at the
  dab's size, the trace's diameter = dab × screen scale ± 1.5, and no ring after the lift. Its probes are centred in
  the app's landscape points: `XCUICoordinate.screenPoint` is in the device's portrait frame, and probes around it read
  another part of the screenshot (the ring check failed on every run until Dec 6). The after-lift check holds even with
  the ring's hide removed (MEASURED: mutant green; something else takes the ring down at the lift), so it proves the
  outcome, not `updateNibRing(at: nil)`.
- **Playcheck (L6)**: a grab on the end point of frame 5's stroke; ink at the lift point, no new `liquify*` entry in
  `r1lateBy:`, and the routine's closing no-notice check covers `liquifyNeedsMemory`.
- **Lift cost at 5000² — MEASURED under load** (Dec 6; Release, iPad 9 simulator on the Mac, CPU 38 → 23 % idle, swap
  3.8 → 5.3 GB; `LiquifyBench.testTiledLiftAt5000Squared`, `TEST_RUNNER_PAINTAPP_BENCH=1`). An ordinary 170-dab
  stroke (map 1097×301): warm median **101 ms** (79–130), the first lift 1,986 ms (first use). Cancelled before the
  flatten 38.5 ms (the map), after the first tile 73.1 ms, so the whole-canvas flatten plus one tile is ≈ 35 ms — about
  a third of the lift, not most of it, so it was left as is — until the owner's Dec 7 question (§8.4), which removed it.
  A long stroke at 21 / 42 / 84 dabs: 53 / 69 / 112 ms warm. Quiet-machine and iPad figures pending.

### 8.4 After the lift, and a lift that follows its area (owner, Dec 7)

- **Owner, Dec 7:** a vector-layer stroke or a second Liquify started while a lift computes is allowed, as raster strokes
  are (§8.3); and *"why does liquify latency scale with canvas size? those should have nothing to do with each other
  assuming its optimized."* An edit's latency follows its area.
- **A vector brush stroke on the cel being lifted** is drawn at once (its picture held by id) and its geometry is written
  once the lift has landed, onto the ink the lift left (`StrokeCanvasView.landVectorStrokeAfterLiquify`); Undo takes it,
  then the Liquify. On any other cel a stroke is written at once and only its undo step waits (`landAfterLiquify`), to
  keep the artist's order; an in-between's local edit waits whole.
- **A vector eraser started behind a lift that rewrites what it erases** — the lifting cel, or any cel under the
  universal eraser (`erasingBehindLift`) — shows Mode 1's removal over the live Liquify picture (`CanvasView.
  eraserBackdrop`, now also for vector layers) and cuts nothing during the drag; at pen-up it erases, in the artist's
  mode, the geometry the lift left (`landVectorEraseAfterLiquify`). A cutting mode's preview cannot run on geometry
  about to be rewritten, so Mode 1 stands in; Cut's capped end can differ from it by one probe row (MEASURED, below).
- **A second Liquify** is followed from touch-down (its dabs gathered, the ring shown, no live picture yet). It waits in
  `CanvasManager.waitingLiquifies`; its source is read when the lift ahead and everything drawn before it have landed
  (`bindWaitingLiquify`, in `liquifyEndWaiters` order), so it moves the first one's lifted pixels and ink; a pen already
  up lifts it then. Undo takes it back first. `liquifyLiftPending` covers a waiting Liquify, so strokes behind it wait too.
- **The lift's cost follows its area.** The tiers are flattened over the gesture's area only (the map's written tiles
  and the pixels they read), and each new tier is a copy of the old one with only the moved tiles written
  (`RasterSource.writing`): the copy is `RasterPixelBuffer.copyBytes`, whole pages through the kernel's copy-on-write
  (`vm_copy`), so the two versions share every page nobody writes and the undo history's old version is untouched.
  MEASURED on this Mac under load: at 5000² `vm_copy` 1–5 ms against `memcpy` 13–42 ms. A cel with both tiers (a raster
  cel whose shape is still adjustable) lands flattened into its raster tier, as every raster edit does
  (`registerUndoableCelChange`'s rule) — the one lift that still pays a canvas pass, in a transient state.
- **The first lift's ~2 s was the GPU engine's first build** (`MetalWarpEngine`'s six pipelines), which the first Liquify
  touch-down also paid on main (`LiquifyLive`). It is built off main at launch (`MetalWarpEngine.warmUp`, `PaintApp`).
- **MEASURED under load** (Dec 7; Release, iPad 9 simulator on the Mac; `LiquifyBench.testTiledLiftCostByCanvasSize`,
  the same strokes at 2048² and 5000² interleaved, two rounds; runs interleaved before/after/before/after; CPU idle 0–52 %,
  swap 10.4–14.8 GB, so the ratio is the claim, not the milliseconds). Warm median 5000² ÷ 2048²:
  ordinary stroke **before 1.5–2.1** (one run 0.87) → **after 0.86–1.11**; long stroke at 21 dabs before 1.7–2.5 → after
  1.1–1.5; at 84 dabs before 1.3–1.5 → after 0.86–1.12. Ordinary at 5000² warm: before 68–112 ms, after 43–50 ms. The
  engine's build 78–168 ms, then the process's first lift 82–106 ms against ~40–55 ms warm (before: 328–1,032 ms with
  the build inside it). Logs: `LIQUIFY LIFT`/`LIQUIFY ENGINE` lines.
- Tested: `testTheLiftWritesOnlyTheMapsTilesAndLeavesTheOldVersionAlone`, `testATwoTierLiftLandsFlattenedAndDrawsWhatOneTierWould`,
  `testASecondLiquifyDuringTheLiftReadsItsPixelsAndUndoesFirst`, `testCopyBytes…`, `testWritingATile…`; UI:
  `LiquifyRasterUITests`' vector stroke, vector erase and second-Liquify tests under `-uiTestHoldLiquifyLift`. On a
  vector layer the landing redraws the Liquify's ink crisp where the live picture was a pixel warp (Dec 5, "Fine as
  is"), so those tests allow one row of the Liquify's patch to change (MEASURED: 4 and 13 probes on one row); the
  stroke's own patch must not.

### 8.5 The first live picture waited on a walk of the ink (owner, Dec 7)

- **Owner, Dec 7, Test1 on d2adfd87:** Liquify "updates about once every 2 s" while he drags. His recording
  (`20261207-201912`): a 400 px Round Soft grab on 'Layer 6' (3,418 strokes on the cel shown, Rough Ink) at 5000², a
  2.7 s drag; main busy 226 ms over those 2 s (max 28 ms), and no refusal at a Liquify site. Neither main, nor the
  budget, nor the CPU fallback (BUGS.md) explains it.
- **Cause.** The live lane's first tick makes the touch-down picture (`LiquifySession.touchDownPicture`), and it drew
  the cel's ink as `CelContentPicture.Ink.ordinary` with every ink element marked rewritten. So it walked every stroke
  under the screen plus one brush of apron, at full quality, before the first picture could leave the lane. Every later
  tick is the §8.2 tick of a few ms, but a drag shorter than the walk shows one picture or none. The host was already
  showing those pixels: the layer's memo (`VectorCanvas.Frozen`, a `LayerPicture`).
- **Fix.** When the memo stands (`Frozen.standingPicture`: current, nothing suppressed), nothing is posed, the layer
  has no ink placement and no stream, the touch-down picture is the memo cut to the reach on its own pixel grid
  (`LiquifySession.cut`). A cut drawn through the memo's fenced provider is re-checked current after the draw, because
  the memo is repaired in place; if it was written meanwhile, or any condition fails, the walk runs as before.
- **Pinned:** `LiquifyLogicTests.testTheTouchDownPictureIsTheLayersOwnPictureNotAWalkOfItsInk`. With a standing memo
  there are no walks (`WalkProbe`), and the pixels are the walk's within 2 levels.
- **Timed:** `LiquifyCadenceUITests`, on the HideScene Test1 seed (4,140 strokes on the cel), three 2.7 s drags. It
  prints `LIQUIFYCADENCE`: the first picture after touch-down and the gaps between pictures. Each live picture's time
  is read from `lqshown:` (`StrokeCanvasView.lastLiquifyCadence`), whose last part is the touch-down picture's time on
  the lane and its route (`cut`, or `walk-<why>`, `LiquifyTouchDownClock`). The figures are in PERFORMANCE.md §45.
  Before the fix the touch-down never finished inside a 2.8 s drag (no picture at all); after it every touch-down took
  the cut route.
- **Open (PERFORMANCE §45):** after a lift, the next drag shows gaps of about 1 s while a live pair's walk runs (`walks:` +1 during
  the drag). The suspected cause is the presenter waiting behind that render on the shared `StrokeCanvasView.render`
  group. It is INFERRED, not yet timed on the iPad.

### 8.6 The first live answer drew the layer's picture on one core (Dec 8)

- **Seen:** the install gate's Liquify grab (`PlaycheckGateUITests`, Release) red on every run since the phase was
  reached, on main and on the HSV branch alike: one late `liquify picture`. The scheduler's per-kind late record
  (`r1lateLast:`, `name=waited/ran/landed` ms) read `liquify_picture=0/141/141`: it never waited for a worker and ran 141 ms,
  85 ms of it the touch-down picture on the cut route (`lqshown:` …`/85:cut`).
- **Cause.** The touch-down picture drew the 5000² layer picture onto the 1,401² grid (the owner's fit) through
  CoreGraphics' `UIImage.draw`, a one-core resample of every source pixel, inside the first answer.
- **Fix.** When the picture stands and the cel has no pixels under its ink, it is drawn onto the grid by
  `CanvasFilter.draw`, the filter the host draws the same picture with: its bytes read in place, boxed to the grid's
  level, sampled bilinearly in bands on every core (SCHEDULER.md rule 6), then turned to RGBA in place
  (`LiquifySession.filtered`, route `filter`). The cut stays for a cel with pixels under its ink and for a picture the
  filter refuses (its layout, or no room for its boxes).
- **MEASURED** (`LiquifyBench.testTheFirstLiveAnswerByPieceAt5000Squared`, Release, iPad 9 simulator; a vector layer at
  5000² seen whole, 1,401² grid; four passes): before, touch-down 51–100 ms of a 61–114 ms answer (46 → 57 % idle);
  after, touch-down 18–58 ms of a 39–77 ms answer (68 % idle). The first tick itself is 9–31 ms either way.
- **Playcheck, Release** (own iPad 9 simulator): before, 3 of 3 red (main and branch). After, touch-down 5–15 ms on the
  filter route; GREEN 4 of 6 and the last three in a row. The two reds (`ran` 108 and 128 ms) came with load 38–71 on 8
  cores. The rest of the first answer is the first tick's advance, 33–82 ms in the green runs (`lqshown:`'s last part,
  `advance+image`): its first textures and two waited GPU command buffers. Open: BUGS.md, the Dec 8 Liquify entry.
- **Pinned:** `LiquifyLogicTests.testTheTouchDownPictureIsTheLayersOwnPictureNotAWalkOfItsInk` asserts the route and
  the pixels (red ink, so a channel swap cannot pass); the gate's Liquify grab is the timed proof.

## 9. Test plan

Every assertion mutation-tested (break it, see red, restore), per AGENTS.md "the bar for done".

1. **Grab (logic, CPU reference and GPU).** A 3-px dot under touch-down, Push at 100 %, a drag of 300 px along a
   curve with Round Soft, Round Hard and an image tip, spacing and scatter at the owner's tuned values: after every
   dab the dot's centroid is within 0.5 px of the pen (raster through the map; vector through the forward map).
   Power 60 % and 30 %: the dot lags monotonically more, never moves backwards; 0 % moves nothing. Hard-brush
   substeps: the forward map's Jacobian determinant stays > 0 everywhere (no fold).
2. **Real time (logic + UI).** Work per dab does not grow with stroke length: a counter of texel-updates for dab
   *k* is constant over *k* = 10…2,000 (a structural count, not a timing). Live map after N coalesced batches is
   byte-identical to one batch of the same dabs. `LiquifyRealTimeUITests` (cold start, raster and vector layers, the
   owner's 5000² five-layer scene): a 3 s Pencil-speed drag; the screen probe every 100 ms finds the grabbed dot
   within 1 frame of pen travel of the touch point; scheduler trace for the burst shows main spans ≤ 4 ms, Liquify
   R0 frames late = 0, no main-thread job named `liquify`.
3. **Lift.** Full-resolution commit equals the live picture at display scale within 1 px / 1 level; Undo restores
   byte-identical pixels and element geometry; Redo, save and cold reopen keep the result. Edit boundary during the
   lift's job (Undo pressed mid-job): queued, result correct, no main wait (trace). In-between: live preview equals
   the lift's recipe evaluation within 0.25 pt.
4. **Nib ring (UI).** During a live Liquify stroke the ring is exposed (accessibility id), its diameter equals the
   dab diameter at that pressure ±1 pt, on raster and vector layers; gone after lift; unchanged for the vector
   eraser. Screenshot at iPad 9 landscape size, looked at.
5. **Gates.** `PlaycheckGateUITests` gains one cheap assertion (a short grab drag moves the dot to the lift point);
   memory admission logic tested on three machine profiles (iPad 9, a 2732×2048 screen, a small phone-size
   screen) — the peak follows the screen; the fast tier Debug + Release green with counts reconciled.

## 10. Open questions for the owner

**Q1. When you drag at 100 %, what should the area around the pen do?**
- A. **Carried along the path** — the ink under the brush rides with the pen wherever it goes, leaving a stretched
  trail behind it, like dragging a finger through dough (Photoshop's Forward Warp).
- B. **Pulled like a rubber sheet** — the spot you touched goes straight to wherever the pen is now; the path you
  took doesn't matter, and bringing the pen back puts the drawing back as it was.
- C. Both, as two modes in the Liquify panel (Push = A, a new Grab = B).

(We send A/B pictures of the same drawing before building — step L0.)

**Q2. In-between drawings you have already Liquified with Push will be recomputed with the new grab, so they would
come out stronger than they look now. What should happen to them?**
- A. Let them change — simplest, and no old code stays in the app.
- B. Keep their old look — the old Push math stays in the app only for gestures made before the update.
- C. We first check your projects for any (from a backup); if there are none, A.

**Q3. With a lasso selection active, may grabbed ink be pulled out past the selection edge?**
- A. No — the edge is a wall: nothing outside the selection changes, so the grab stops at the edge (today's rule).
- B. Yes — the selection only decides what can be picked up; once grabbed it can be pulled anywhere.

## 11. Risks

- **Preview vs commit resolution.** At fit zoom the live map is about a third of canvas resolution; very hard brushes
  may look a pixel softer live than committed. Bounded by the §9.3 test; if the owner sees it, the live map can run
  at canvas resolution over the dab tiles only, at a canvas-dependent memory cost.
- **Huge brushes at lift** exceed R1's 100 ms (§6). Acceptable as "late, not frozen"; S6's tile throughput is where
  it improves.
- **Map diffusion in the live lane (found in L2, §8.1).** Every bilinear read of the map blurs a grab's swept band
  a texel toward the pen. L2 reads once per megapixel batch; L3's incremental map reads once per tick, so a long
  stroke reads hundreds of times. Measure the pen-texel invariant over a 3 s stroke at 60 ticks/s before L3 ships;
  the remedies, in order of cost: a bigger grab core, error-compensated reads (MacCormack with a limiter), or
  rebuilding the live map from touch-down while the gesture's dabs fit a budget.
- **Fold at extreme speed.** Rule 3's substep bound assumes the tip's gradient bound is right; the image-tip bound
  (`AlphaMask.gradientBound`) is today's and is kept.
