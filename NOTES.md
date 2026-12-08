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

## 5. Live hypotheses / open problems
- Root cause (MEASURED run 3): an Undo at rest leaves the held pair stale; a whole new pair (under HSV, one 5000² frame,
  `overHost`) was composited, 1.9–2.9 s. The repair (built) answers it; not yet MEASURED in a valid Release run.
- **Trap test has no teeth**: walked windows are not memoized under `RasterizeKey`, so a size-only key is never hit by
  this path (M4b green). Rebuild it on the owner's shape (a mask stack is now allowed): two equal-sized repairs in two
  places with no standing pictures; mutate `MaskResolver.CacheKey`'s window (and Metal `UploadCache.Key`'s) → must red.
- **Walk tolerance**: with no picture standing, a walked window is within 2 channel steps of the whole picture
  (BakeStripWalkLogicTests' ruling), so "byte-identical" holds where unchanged layers' memos stand (the at-rest case, run 3)
  and the changed cel's walk is exact (all 8 tests). Tell the orchestrator: the brief's "pixel-identical" is refuted there.
- Changed leaf read by a mask (Undo ON the graded vector layer) still composites whole (`!masked.contains`).
- Other-layer Undo: the host's own picture may re-walk its whole cel if evicted at rest — read `rp:`/`walks:`.
- UndoAtRestUITests line 73 premise (a settle, 400 s) failed in run5 under load >200: re-run when load < 24.

## 6. Gotchas
- `-configuration Release` on test-without-building, or it looks for the Debug app. This class runs Release only.
- Test target compiles app sources by hand: a new engine file used by FrameRecipe.swift needs 4 pbxproj entries.
- Module default isolation is MainActor (Swift 5 mode): engine types `nonisolated`, test fixture structs `@MainActor`.
- Wait loops must grep `Executed [0-9]+ tests|TEST SUCCEEDED|TEST FAILED` (`\*\* TEST` matches TEST BUILD SUCCEEDED).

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
