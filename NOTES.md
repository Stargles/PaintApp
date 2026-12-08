# dec7-reorder worker notes (tmp/dec7-reorder, ~/PaintWork/PaintApp-dec7-reorder) — successor's own

## 1. Goal and done-bar
Reorder and effect-off (shown + settled) and blend-multiply settled no slower than 5e5bf15a in HideSceneUITests
(Release, interleaved A/B, idle >= 20 % at each start, >= 2 pairs a side), pictures correct; pins = walk counts,
mutation-checked; one Debug gate of own + touched classes (`-parallel-testing-enabled NO`, executed = static); one
playcheck GREEN (simulator only, never the iPad); pbxproj dup check, plutil, check-scheduling-seam; PERFORMANCE §40
pruned with MEASURED/INFERRED + idle; rebase on origin/main last. Do not merge (orchestrator merges).

## 2. State
- Tip d231b6ee (+ this notes commit). Own simulator B2A46805-6212-480B-80A0-5083ADF64CA8. Evidence ~/PaintWork/dec7-reorder-evidence.
- Release build of d231b6ee into build/DD-Release queued under buildlock (log evidence/build-rel.log). The Release slot is
  not FIFO: a 45-min wait at 0 % idle on Dec 7 evening.
- Pins, Debug, green: MemoryBudgetLogicTests.testTheShownFramesPicturesOutlast… (M1 keep no-op: red, 4 walks);
  FrameBakerLogicTests.testABakeShortOfRoomBesideTheKeptPicturesStillBakesEveryFrame (M2 no valve: red, frame 0
  never baked); MemoryBudgetLogicTests.testABackgroundPictureSettlesAsBackgroundWorkAndLeavesTheShownFramesPictures
  (M3 noteRendered settles as .answer: red, 1 walk ≠ 0; MEASURED Dec 7 20:06).
- Not done: tip HideScene run, A/B, Debug gate, playcheck, checks, §40.

## 3. Decisions and why
- Cause (INFERRED): the bake of the other two frames evicts the frame on screen's unpinned leaf memos; the next edit's
  pair re-walks them. Fix: keepForTheNextAnswer (.soon rank 0) for the shown frame, valve on a deferred other-frame
  bake, bake memos settle as JobClass.current. See §40's `.soon` experiment: refusals 240 vs 15 — the valve exists
  to stop that starving the bake.
- Took over the predecessor's queued build by killing its PID 3632 (still waiting, nothing compiled).

## 4. Dead ends
- FrameBaker fixture "kept pictures survive another frame's bake" not discriminating (predecessor).
- Stating kept memos dear (comesBack huge) instead of .soon: no effect (predecessor).

## 5. Open
- Whether the keep holds at 5000² in HideScene (valve may fire every bake) — UNMEASURED.

## 6. Gotchas
- Never mutate while a build of the same tree runs. zsh `${=VAR}`. pins.sh takes TAG and SEL.

## 7. Next step
When build-rel.log says TEST BUILD SUCCEEDED and idle >= 20 %: `ROUNDS=1 ORDER=T zsh ~/PaintWork/dec7-reorder-evidence/ab.sh`,
read HIDESCENE effect-off/reorder/blend-multiply walks, `tdb` (r = deferrals), refusedBy.
