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

## 2. State (Dec 8 ~12:00, head 134ac319 + this NOTES commit)
- Branch `tmp/dec8-undorest`, built on unmerged `tmp/dec7-undo` (origin/main d2d58930 lacks e676268c; rebase when it has it).
- **Product built**: `Engine/LivePairRepair.swift` (Basis incl. maskStacks, Held, Plan, plan/picture/repair, `rp:` counts);
  `VectorCanvas.Frozen.changedInk(since:)`; `PixelOps.FrozenCel.changedExtent(since:inFrameOf:)` (FrameBakeKey.swift);
  `FrameTileKeys.effects/plainlyDrawnLeaves` + `FrameBaker.composite(_:core:apron:…)` internal;
  `SandwichRecipe.compositeHalves/compositeBands(repairing:)`, `bandRecipe`; `LivePicture.basis`, `LivePictureMint.held`;
  `CanvasView.heldPair(of:)` replaces deleted `halvesStillCurrent`; `rp:reused,repaired,whole` on canvas.host;
  `rasterizeUncached` `pictureFits` gated on `keepsWholePictures` for answers too.
- **`LivePairRepairLogicTests` 8/8 Debug** (8 static). Mutations: M1 swap refusal+apron rows off → 3 red; M2 repair skips
  window composite → 4 byte tests red; M3 old picture gate → walk test red; mask refusal (pre-134ac319 code) → owner-shape
  test red (the real failure). **M4b `RasterizeKey.window = nil` → trap test GREEN = trap test has no teeth** (see §5).
- **Release UI, fix before 134ac319 (run5, load 25→>200, VOID for timing)**: pen undo 1.58 s, redo 1.73, eraser-erase
  1.64, eraser-cut 1.71, all `rp` whole (mask refusal); then the test failed at line 73 (a settle premise timed out,
  XCTWaiter 2) — fill/Move/Liquify/other-layer still never run. Run4 died launching (Mach -308, load 320).
- Release fix build in `build/DerivedDataRelease` is STALE (pre-134ac319): rebuild before the next UI run.
- main & base Release builds still queued/running (`scratchpad/undorest-ab-builds.sh`, PID in evidence/ab-builds.pid) into
  MY throwaway detached worktrees `~/PaintWork/PaintApp-undorest-main` (d2d58930) and `~/PaintWork/PaintApp-undorest-b5e5`
  (46aeabb5 = tmp/ship-base-5e5bf15a), each + UndoAtRestUITests + 4 pbxproj lines, uncommitted. Logs
  evidence/build-release-{main,b5e5}.log. Delete both worktrees (and their build/) at the end.
- Simulator `undorest` C5868BB7-7E1B-49CD-B020-25F76452C492 (mine; the reaper shuts it when idle). Evidence
  `~/PaintWork/undorest-evidence/`. Mutation script `scratchpad/undorest-mut.sh <name>` (Debug build + this class).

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
- The shared base tree `~/PaintWork/PaintApp-dec7-tools-b5e5` may not be edited (auto mode refused) → own worktree.
- A Release build left running while sources were edited is contaminated (stopped with TaskStop, rebuilt).
- Wait loops grepping `\*\* TEST` match "TEST BUILD SUCCEEDED": grep `Executed [0-9]+ tests|TEST SUCCEEDED|TEST FAILED`.
- Debug for this class: the seed's bake does not land on a loaded Mac (see §2).
- A "repaired bake shown at rest" (patch `sandwichFull`) was weighed and set aside: it needs a new rest-picture
  concept beside `FrameBaker`'s store/levels (§2.15: one producer of `full`).

## 5. Root cause (MEASURED in run 3 for pen/eraser) and the design
Cause: an Undo moves the key; the pair held at rest (`pair:held`) is `LivePairFit.stale`, which is never entered from
rest, so the canvas stays on the old bake until `CanvasView.mintSandwichRebuild` has composited a **whole new pair**.
On the Test1 shape the cut is `overHost` (HSV above the active layer: its leaf is graded inside the one picture), so
that is a whole-frame 5000² composite under the iPad-9 texture budget: `live_pair` ran 1.9–2.9 s with only one cel
walk (the small active layer) — **the composite itself is the cost, not re-walking the heavy layers** (my earlier
code-read guess, refuted). `halvesStillCurrent` only reuses halves of an `aroundHost` cut that do not read the
changed leaf. The change is a few hundred pixels across; the other ~99 % of the new picture equals the held one.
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
5. **The changed layer's window must walk, not make a whole picture**: `PixelOps.rasterizeUncached`'s `pictureFits` is true for any
   answer (`JobClass.current != .later`), so a windowed answer renders the whole cel memo = the 2 s again. Run the
   repair under `StripedCompositor.$keepsWholePictures.withValue(false)` and make that condition
   `window == nil || hasStandingPicture || (keepsWholePictures && (JobClass.current != .later || room…))`.
6. Unchanged layers' memos were standing in run 3 (one walk per pair), so their window is a crop of the memo
   (`rasterizeUncached`'s band cut) — cheap. If a memo is gone, `drawLocalContent` culls only strokes with `known`
   bounds (VectorLayer ~7634); measure before adding any culling (exact geometry only — BRUSH §12 stage 8).

## 6. Live hypotheses / open problems
- Pair was held at every at-rest Undo of run 3. If a run shows `pair:taken`, there is no base: the full-level bake
  picture is the base only for an `overHost` cut with empty `hiding` (the band is the whole frame); the shown bake was
  at 2500² (a level), so it is not a base at fit zoom.
- Other-layer Undo (active = top heavy layer, `aroundHost`): halves already reused; the 1.75 s is probably the host's
  own whole-cel render (memo evicted at rest, `refreshDisplayIfStale`). Needs its own measurement; the canvas's
  `regionBase` repair needs a standing memo, which rest drops.

## 7. Next step
1. Fix the trap test (§5), mutation-check it. 2. Rebuild Release (`tools/buildlock.sh xcodebuild build-for-testing …
-configuration Release … -derivedDataPath build/DerivedDataRelease ONLY_ACTIVE_ARCH=YES`), then when load < 24:
`tools/simlock.sh xcodebuild test-without-building -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration
Release -destination "platform=iOS Simulator,id=C5868BB7-7E1B-49CD-B020-25F76452C492" -only-testing:PaintSoftwareUITests/
UndoAtRestUITests -parallel-testing-enabled NO -derivedDataPath build/DerivedDataRelease`; read `UNDOREST` (shown s, `rp`
must show repaired). 3. Same in the main/b5e5 worktrees, two interleaved pairs, load recorded. 4. Debug gate, static checks,
PERFORMANCE §43, BUGS case 2, TODO line 333 worker line → "fix on tmp/dec8-undorest", delete NOTES, rebase, cleanup.
Gotchas: wait loops must grep `Executed [0-9]+ tests|TEST SUCCEEDED|TEST FAILED` (not `\*\* TEST`); Release needs
`-configuration Release` on test-without-building; new engine types `nonisolated`; test fixture structs `@MainActor`.
