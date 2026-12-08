# NOTES — tmp/dec8-undorest (Undo at rest remakes the live pair, ~2 s every tool)

## 1. Goal and done-bar
TODO slowdowns item, undo row case 2 (BUGS "Undo of held ink" case 2): an Undo tapped once the bake has landed takes
~2 s for every tool (pen, eraser, fill, Move, Liquify, other layer) vs 0.29 s on 5e5bf15a. Done = a cold-start
XCUITest that undoes at rest and asserts the undone picture shows within a bound near 5e5bf15a's, plus no pair
remade from scratch where the canvas can repair one — red on the base, green after; root-cause fix (SCHEDULER: main
never waits, canvas-sized work off main); logic tests mutation-checked; Debug gate (own + touched classes + undo/
stroke/eraser/fill/Move/Liquify UI classes) under buildlock + one simlock hold; Release A/B branch vs main vs
5e5bf15a, two interleaved pairs, idle/load recorded (iPad preferred); PERFORMANCE §43 updated; rebase last; delete
sim/DerivedData/evidence. Do NOT merge. Brief: the orchestrator's message that started this session.

## 2. State
- Branch `tmp/dec8-undorest`, worktree `~/PaintWork/PaintApp-dec8-undorest`, cut from `tmp/dec7-undo` (e676268c) and
  rebased on origin/main 859d1c5b. Commits: TODO worker line; `UndoAtRestUITests` (new, in pbxproj, ids checked).
- **No product code changed yet.**
- Simulator `undorest` C5868BB7-7E1B-49CD-B020-25F76452C492 (mine; delete at the end). Evidence:
  `~/PaintWork/undorest-evidence/`. DerivedData: `build/DerivedData` (Debug, built), `build/DerivedDataRelease`.
- Run 1 (Debug, base): void — the seeded 5000² frame never came to rest in 400 s (bar `0-2`, state `live`), BUGS'
  known Debug/loaded-Mac stall. **This test class runs in Release** (it is a timing bench on a 5000² scene).

## 3. Decisions and why
- Repro = `UndoAtRestUITests` on the HideScene seed (main has it; the ToolScene seed is only on tmp/dec7-tools —
  not grafted, to keep the two branches from conflicting). Each tool: edit, wait for rest, tap Undo, time to the
  probes reading as before the edit; prints `UNDOREST` with pairs asked before shown, `rasterizes:`, `walks:`,
  `pair:`, `picture:`, `layers:`. Bound 1.0 s (`UNDOREST_BOUND` env overrides).
- **Window from frozen element diffs, not from `VectorCanvas.Damage`**: `Damage.region` may leave arrivals unknown
  (its own doc says the render's escape check widens), so a clipped composite trusting it could leave stale pixels.
  The recipe leaves are frozen values (`VectorCanvas.Frozen.elements`, `known`), so old vs new recipe diff is exact
  and off main.

## 4. Dead ends
- Debug for this class: the seed's bake does not land on a loaded Mac (see §2).
- A "repaired bake shown at rest" (patch `sandwichFull`) was weighed and set aside: it needs a new rest-picture
  concept beside `FrameBaker`'s store/levels (§2.15: one producer of `full`).

## 5. Root cause (code-read; INFERRED until the Release run prints walks/pairs) and the design
Cause: at rest every host is blanked and unpinned, so the layer memos are `.unlikely` and the iPad-9 budget evicts
them (VectorRenderCache.unpin); an Undo moves the key, the pair held at rest is `LivePairFit.stale` (never entered
from rest), and `CanvasView.mintSandwichRebuild` composites a whole new pair. On the Test1 shape the cut is
`overHost` (HSV above the active layer: its leaf is graded inside the one picture) — a whole-frame composite whose
leaves' memos are gone, so the two heavy layers (6,900 strokes) are walked whole (`VectorRenderCache.rebuildMs` 500 ms
each on the iPad 9). `halvesStillCurrent` only reuses halves of an `aroundHost` cut that do not read the changed leaf.
Design (pair repair — the answer stays the pair, as SandwichPresentation `.live` intends; only its cost changes):
1. `LivePicture` keeps the `SandwichRecipe` it was minted from (values; COW).
2. `VectorCanvas.Frozen.changedInk(since older:) -> CGRect?` (canvas points): `.null` if elements/suppressed equal;
   else diff by id — departed (old.known / `inkBounds`), arrived (new.known / `inkBounds`), rewritten (both); nil if
   the unchanged survivors change relative order, suppression differs, or an element is unboundable
   (`inkBounds(of:known:)` returns nil). `FrozenCel` wrapper: only the vector tier may differ (raster, baked,
   display, derived, pose identical), mapped to frame pixels like `paintedExtent(inFrameOf:)`.
3. Per band of the new recipe (same tree, maskStacks empty, same size/paper/quality, same cut): leaves it reads
   unchanged → reuse the held band (this subsumes `halvesStillCurrent`, delete it); changed but boundable → repair;
   else composite whole as today. Window = FrameTileKeys' rule: `cutsColumns` (every effect `readsOnlyItsOwnPixel`)
   ? ink grown by apron : full-width rows ink.y ± `StripedCompositor.apron`.
4. Repair = copy the held band's bytes into a granted frame buffer, then `FrameBaker.composite(recipe, core:,
   apron:, budgetBytes:, into:, width:)` (make it internal; it is the tiled re-bake's exact window composite, byte for
   byte the whole frame's) over the band's `frameRecipe`, then an image adopting the buffer (`PixelOps.image(adopting:
   grant:…)`). Runs inside the mint's render closure (R1 job, off main).
5. **The window must walk, not make whole pictures**: `PixelOps.rasterizeUncached`'s `pictureFits` is true for any
   answer (`JobClass.current != .later`), so a windowed answer renders the whole cel memo = the 2 s again. Run the
   repair under `StripedCompositor.$keepsWholePictures.withValue(false)` and make that condition
   `window == nil || hasStandingPicture || (keepsWholePictures && (JobClass.current != .later || room…))`.
6. Check `drawLocalContent`'s clip culling: it skips only strokes with `known` bounds (VectorLayer ~7634); unmeasured
   heavy strokes are still dab-walked in a small window. If the run shows that, cull by `paintedBounds(of:)`-style
   geometry before the walk (exact, never from brush size — BRUSH §12 stage 8).

## 6. Live hypotheses / open problems
- Is the pair held or taken (`pair:taken`) at the at-rest Undo in Release? If taken there is no base to repair; for an
  `overHost` cut with empty `hiding` the band IS the whole frame, so the full-level bake picture could be the base.
- Other-layer Undo (active = top heavy layer, `aroundHost`): halves already reused; the 1.75 s is probably the host's
  own whole-cel render (memo evicted at rest, `refreshDisplayIfStale`). Needs its own measurement; the canvas's
  `regionBase` repair needs a standing memo, which rest drops.

## 7. Next step
`until grep -q ^EXIT ~/PaintWork/undorest-evidence/build-release-base.log; do sleep 30; done`, then run
`UndoAtRestUITests` in Release (test-without-building, `-derivedDataPath build/DerivedDataRelease`, own sim, simlock)
and read the `UNDOREST` lines: walks/pairs per tool confirm or refute §5 before any product edit.
