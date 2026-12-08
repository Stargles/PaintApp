# NOTES — tmp/dec8-hsvsettle (HSV effect-switch settle), hand-off at the context limit

## 1. Goal and done-bar
Playcheck's last red: after switching layer 0 of the owner's scene to HSV, the bake bars are not settled within 30 s
(Release, cold; `EffectSwitchSettleUITests`, `PlaycheckGateUITests` "under HSV"). Done = root-cause fix, red before /
green after, a logic test pinning the mechanism, mutation-checked (commit, mutate, red, restore); Debug gate (new/changed
classes + classes covering touched files + effect/bake/HSV UI classes) in one simlock hold, built under buildlock; then
EffectSwitchSettleUITests and `tools/playcheck.sh` once in Release; A/B vs 5e5bf15a (two interleaved pairs, CPU idle
recorded); PERFORMANCE entry with figures; rebase last; delete sim/DerivedData/evidence; DO NOT merge. Report to the
orchestrator (format in the brief: regression?, root cause, files/symbols, settle before/after, executed=static,
mutations, playcheck, sha, not run). Remove the TODO.md worker line (commit 4af149f7) when done.

## 2. State
- Branch `tmp/dec8-hsvsettle` in `~/PaintWork/PaintApp-dec8-hsvsettle`, from origin/main d2d58930. Commits: 4af149f7
  (TODO worker line), 04b793f5 (the fix + tests + bench). Uncommitted ON PURPOSE: the scratch A/B probe appended to
  `PaintSoftwareUITests/PlaycheckGateUITests.swift` (class `HSVSettleABProbeUITests`) — never commit it; source copy at
  `~/PaintWork/hsv-evidence/hsv-ab-probe.swift`. `git checkout -- PaintSoftwareUITests/PlaycheckGateUITests.swift` before rebase.
- Own simulator: UDID in `~/PaintWork/hsv-evidence/udid` (9535BB6E-…, "hsv-settle", iPad 9th gen). Delete at the end.
- Scripts: `~/PaintWork/hsv-evidence/hsv-build.sh <tree> <Debug|Release> <log>` (buildlock) and
  `hsv-test.sh <tree> <config> <log> <Class…>` (simlock, records CPU idle before/after). Env passes through
  (`TEST_RUNNER_PAINTAPP_BENCH=1`, `TEST_RUNNER_PAINTAPP_BAKEBOUND=1`).
- Built: main tree Release (BEFORE the fix, at d2d58930 + probe — rebuild for after-figures) and Debug (with the fix);
  base tree `~/PaintWork/PaintApp-dec7-tools-b5e5` Release built WITH the probe (I restored its source file afterwards;
  the built bundle still holds the probe, so `test-without-building` there runs `HSVSettleABProbeUITests`). Never commit there.
- Debug gate running at hand-off: log `~/PaintWork/hsv-evidence/gate-dbg.log` (classes: StripedCompositeLogicTests,
  StripedCompositeMetalLogicTests, RenderTreeCharacterizationTests, CompositorParityLogicTests, ChunkedCompositeLogicTests,
  BakeStripWalkLogicTests). Result: see section 5 (filled in if it finished before I stopped).

## 3. Decisions and why
- Root cause (MEASURED, Release sim, `BakeCostBench.testWhatAGradedFrameOfTheOwnersSceneCosts`, 35–38 % idle): a
  graded frame of the owner's scene costs 3.2–5.7 s on Metal (9–17 strips, 43–81 chunks) and 1.3–2.1 s on CoreGraphics,
  against 0.2–0.6 s ungraded (streamed) — but layer 0's ink is one stroke, ~1 % of the rows. The grade + its ink mask
  are walked over every strip of the frame. Fix = PERFORMANCE §39.3 win 5: `StripedCompositor.GradedRows` composites the
  rest of the frame with ink-bounded graded leaves HIDDEN and the whole tree over the ink's rows (± apron) only.
- Hidden, not removed: an isolated folder buffers *because* it holds a grade (`enclosesABlend` reads `effect` regardless
  of visibility); removing the leaf would switch the folder to the direct path and change rounding off the ink.
- `streamFlatStack` now skips hidden root nodes, so the owner's flat scene's rest streams on CG (exact vs Metal for
  source-over, per CompositorParity). Only taken when the frame is multi-strip and the ink rows ≤ half the frame.
- Rows come from the leaf's picture per plan strip (`CoreGraphicsCompositor.rowsHoldingAlpha`, same band read as
  `premultipliedAlpha`, which `MaskResolver` uses for `.ink`), so no allocation beyond what a strip's mask resolve holds.

## 4. Dead ends
- First A/B attempt: the main run died `Mach error -308 server died` at 0–15 % idle (batch6 tests running beside it).
  Void; rerun when the Mac is calmer. Base run killed by me (void too).

## 5. Live hypotheses / open problems
- NOT YET RUN: whether the new logic tests compile/pass (gate-dbg.log), mutations, Release settle after, playcheck,
  A/B vs 5e5bf15a, PERFORMANCE entry. Byte-exactness in `.automatic` (CG stream rest + Metal band) is asserted by
  `StripedCompositeMetalLogicTests.testAVectorLayersGradeIsCompositedOverItsStrokesRowsOnTheGPU` — if that is red only
  for `.automatic`, the parity claim fails at AA edges; then compose the rest on the full tree's backend instead.
- Expected after: graded frame ≈ ungraded stream + one ~60-row band → the 6-frame HSV re-bake in a few seconds.
- The owner's folder scene (TODO 190 / BakeCostBench): rest goes through Metal strips (≥4 leaves) — gains are smaller there.

## 6. Gotchas
- `hsv-test.sh` uses ONE simulator: never run two of its jobs at once. simlock HEAVY cap 2 machine-wide; Release builds ~20 min.
- The bench and settle test need `TEST_RUNNER_` env vars, not plain env.
- Release build must be redone after any source change before Release timings (test-without-building reuses bundles).

## 5b. Debug gate result (fix at 04b793f5, 27–54 % idle)
Executed 162 = static 162; 159 passed, 3 failed — all in **BakeStripWalkLogicTests** (Striped CG 25/25 incl. my 4 new,
Striped Metal 15/15 incl. my 2 new, RenderTreeCharacterization 30, CompositorParity 65, ChunkedComposite 15 green):
- `testWithNoRoomForTheCelsPicturesAStripedBakeWalksBandsRatherThanBeRefused` :240/242/250 — the composite came back
  NIL with no room for a cel's picture (likely mine: the split path refused where the old one walked bands).
- `testHideScenesBakeLandsEveryFrameAtTheFirstTryAtTheIPad9sProportions` :357 — 209 > 200 (count bound).
- `testABakeYieldsBetweenEveryChunkOfATallStrip` :496 — PREMISE "a strip is several chunks" 2 < 6 (the fixture's graded
  strip now goes the split path, so its premise no longer holds — adapt the fixture or exclude, don't weaken the claim).
FIRST: run BakeStripWalkLogicTests on main (d2d58930) to tell pre-existing from mine; then read those fixtures (HideScene
shape, graded vector layer) and debug the nil (which of rest stream / rest assemble / drawBands declined under no room).

## 7. Next step
`grep -E "Test Suite|passed|failed|error:" ~/PaintWork/hsv-evidence/gate-dbg.log | tail -40` and the xcresult count;
fix any red; then mutations M1 (`GradedRows.init` → `return nil`: mechanism asserts red), M2 (apron 0 in `reached`:
blur test red), M3 (`recipeWithoutTheGrades = recipe`: graded-rows asserts red); then Release build + EffectSwitchSettle
(`TEST_RUNNER_PAINTAPP_BAKEBOUND=1`) + bench + playcheck; A/B probe interleaved main/base ×2.
