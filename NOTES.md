# NOTES — tmp/dec7-movelift (worker hand-off; delete before merge)

## 1. Goal and done-bar
BUGS.md "Raster Move's lift and set-down, and the vector commit's re-map, run on main": move each off main onto
the scheduler (R1 jobs via `LatestWins(scheduler:)`), main keeps the screen live (LIQUIFY.md §8.3 pattern). Keep all
33 LASSO_MOVE.md §5 rulings. Gate: Debug build under main's `tools/buildlock.sh`; ONE simlock'd
`test-without-building -parallel-testing-enabled NO` over new/changed classes + Move/Lasso classes; count reconciled;
a test that the lift is a scheduler job (`Scheduler.shared.stats.lastAnswer.name`); mutations; seam + dup-id checks.
Do NOT merge. Update BUGS.md + LASSO_MOVE.md; delete sim + this file at the end.

## 2. State
Branch `tmp/dec7-movelift` in `~/PaintWork/PaintApp-dec7-movelift` from origin/main df98f6d0. D1–D3 written and
committed (not yet built green). Own simulator `dec7-movelift` 285EAA9D-9E2C-4705-B37F-470B2A747D2B. Evidence/logs:
`~/PaintWork/dec7-movelift-evidence/`. New test class `MoveLaneLogicTests` (in pbxproj). Test helper
`CanvasManager.settleMove()` (CanvasManagerTestSupport) inserted after every `beginMove()`/`commitFloatingPieceIfNeeded()`.

## 3. Decisions (and why)
- **D3 vector re-map (Puppet commit)**: `landPuppet` → `warpVectorFloat` re-mapped every point on main although
  the lane's settling step already mapped them (`Step.lists`). The settling job now also marks precision and decides
  "changed" per part; main writes the lane's lists when the part's `contentVersion` is still the one the session
  began on (else cancels the float, as today's version guard does). `landPuppetNow` (a save/tool-switch door that
  cannot wait) keeps using `latest` lists — same lists, no re-map.
- **D2 raster set-down** (`commitFloatingPieceIfNeeded`, `.move`/`.duplicate`): main captures the piece and the
  target cel's tiers; job "move set-down" renders/poses/composites/prepares the texture; the landing is a pointer
  swap + undo registration, if the target cel is unchanged. The piece stays up (hole + piece) meanwhile, box inert.
  Edits meanwhile follow Liquify's rules: a tool switch passes; a raster stroke is drawn at once and lands after;
  any other edit is refused out loud; a save waits (`whenHeldEditsLand`); **Undo during the set-down drops the whole
  Move** (the bake is the Move's one step, so taking it back = the cel as before the Move), press spent.
- **D1 raster lift** (`beginMove`): main captures cel value, pose, loop; job "move lift" rasterizes, masks, crops,
  clears; landing sets `floatingPiece` only if nothing changed (project, layer, frame, cel identity, selection).
  The lift writes nothing to the document, so anything that starts meanwhile (tool switch, another edit, a second
  Move tap) **cancels it** (rule 4, latest wins) — nothing is lost. Undo during the lift cancels it, press spent.

## 4. Dead ends
(none yet)

## 5. Open problems
- Z-order of a stroke drawn during the set-down vs the floating overlay view for ~100 ms (INFERRED minor).
- `applyToVectorFloat` maps the float's ink on main per nudge (ink-sized, not canvas-sized) — not in this bug.

## 6. Gotchas
- ~20 logic test files call `beginMove()`/`commitFloatingPieceIfNeeded()` and read the result synchronously; they need
  a wait helper (spin the main run loop until `moveLift`/`moveSetDown` idle).
- Build from this worktree (not ~/Desktop). Sandbox off for xcodebuild.

## 7. Next step
Build Debug (buildlock), fix compile errors, then one simlock run: MoveLaneLogicTests, LassoMoveLogicTests,
LiquifyRasterLogicTests, PuppetRasterLogicTests, PuppetWarpLogicTests, SelectionEditLogicTests, DistortLogicTests,
AnimatedDistortLogicTests, ToolLogicTests, InkPoseLogicTests, TransformLayerEntryLogicTests, MoveBoxRecordingLogicTests,
LiveTransformEditLogicTests, DraftTickLogicTests, MoveToNewLayerLogicTests, SelectionPersistenceLogicTests,
OpenLassoLogicTests, SandwichLiveHostsLogicTests, VideoImportLogicTests, TransformKeysSurviveLogicTests,
CanvasTouchOwnerLogicTests. Expect `LiquifyRasterLogicTests.testRefusedLanding*` to need rewriting: they forced a
memory refusal of the set-down run as R3 on main; the set-down is now an R1 job (never refused, TODO 13).
