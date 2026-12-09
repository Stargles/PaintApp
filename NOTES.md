# Ship bar, Dec 9 (3rd worker) — hand-off notes (temporary: delete before this branch merges)

## 1. Goal and done-bar
Brief (orchestrator `local_67cea0ce…`): (1) fix the Release eraser ink gap at the root; (2) build the candidate = origin/main +
tmp/dec9-onion + b7f5164c (3D step menu) + 07ee92bd (probe) + the fix, name its sha to the orchestrator in one line; (3) run the
whole bar per the owner's Dec 9 ruling — full UI suite + fast tiers (Debug, Release) on OWN iPad 9 SIMULATOR, FirstFive + A/B
sweep vs 5e5bf15a on the iPad (Release, exact sha), playcheck — evidence in ~/PaintWork/ship-<sha8>, `tools/ship-gate.sh <sha>`
GREEN; report sha + gate output. Never run install-ipad.sh, never touch Starg.PaintSoftware/Photos, never archive a session.

## 2. State
- Branch `tmp/dec9-shipfix` (~/PaintWork/PaintApp-dec9-shipfix), rebased on origin/main 3946602f; pushed as
  `tmp/dec9-shipfix2` before the fix. On top: harness/gate commits, af691306 (= b7f5164c), bdcec868 (= 07ee92bd), BUGS,
  onion ee051025 + 3f4c9ff2 (TODO conflict: kept main's text — undo-depth ruling and onion (b) item stay), 3a6861a8 (gate:
  (a)+(e) on an iPad 9 sim, tools/sim-ship-test.sh, DEVICE/TESTING text), 82d6f5c4 (THE FIX).
- Fix verification: Release build DerivedData-rel, eraser test ×16 and classes StrokeUndoScene, InkContinuity,
  EffectInkIsOnlyAMask, UnlandedInk, HSLShift → ~/PaintWork/ship-shipfix-triage/fix-{iter16,classes}.{log,xcresult}.
- Before the fix (same build + NSLog instrumentation): 4 of 8 red (Cut mode) — run1.log, run1.inkdbg (the trace).
- Superseded predecessor chain3 (PIDs 24093/16106 chain3.sh, 16107 ipad-test.sh, gate tree) still running: the auto-mode
  classifier REFUSED my kill of those PIDs. It holds /tmp/paintapp-ipadlock — the iPad runs (c)/(d) queue behind it.
- Orchestrator asked (no answer yet when written): landscape — the suite forces portrait in PaintUITestCase.setUpWithError;
  a run-wide landscape default is TEST_OVERHAUL's PAINT_TEST_ORIENTATION. My recommendation (1): run as written on the iPad
  9 sim. tools/sim-ship-test.sh already passes PAINT_TEST_ORIENTATION through as TEST_RUNNER_… if (2) is chosen.

## 3. Decisions and why
- Root cause (trace run1.inkdbg): the active layer under the grade is an ink-only host (`inkIsOnlyAMask`). ~2.0 s after the
  lift the bake goes up and blanks it; `hostBlankingChanged` (and refreshDisplay's mask branch) DROPPED its held ink. The
  live pair is not remade for a stroke (`heldInkIsTheWholeChange`), so the eraser's touch-down 85 ms later un-blanked the host
  over a pair without the stroke → paper until the eraser's pair landed (~300 ms). Fix: no drop at the blanking; only a picture
  holding the ink retires it (`pictureLanded`); the at-rest remint (sandwichFullKey == key makes the pair stale) does it.
- No new logic test: the fix removes two calls in StrokeCanvasView (not in the test target); the model contract is already
  covered (UnlandedInkLogicTests testABaseOlderThanTheHeldInkRetiresNothing, testHeldInkIsTheWholeChange…). Red/green proof =
  the UI test. Mutation = restore the two drops → expect reds again.
- No PlaycheckGate assert: its "stroke cut while held" step is on a normal layer; the race needs an effect (mask) layer and a
  touch inside ~100 ms of the bake — not cheap or deterministic.

## 4. Dead ends
- Suspects in old notes (retire(upTo:) at ~2 s, "held on landing", in-place LayerPicture repair) — not it; the trace shows
  `dropped … graded by the composite` at the dip's start in all 4 reds.
- SIMLOCK_TIMING on this repro waits for an empty Mac for ages — not needed (not a timed class).
- simlock shuts the sim at the end even with SIMLOCK_KEEP_BOOTED; read NSLog afterwards by booting it: `simctl boot`, then
  `simctl spawn <udid> log show --start …`, then shut it down.

## 5. Open
- Verify fix: iter16 0 red, classes green; mutation run; then delete BUGS "Release: a stroke the eraser cut leaves the screen"
  (line ~52) and commit; push tmp/dec9-shipfix (force on own branch is allowed, or new name).
- Then name the candidate sha to the orchestrator; run the bar (DEVICE.md "The ship gate" as edited in 3a6861a8).
- Scene3DLayerLogicTests.testAnAnswerNeverWaitsOnTheBakesParkedRender: known red for (e) (serial order leak; BUGS line ~145)
  → known-reds.txt in the sha's folder.

## 6. Gotchas
- Instrumentation patch for re-use: ~/PaintWork/ship-shipfix-triage/inkdbg-instrumentation.patch (`git apply`, never commit).
- Probe `ink:` = watched,dips; series `ms:stroke/paper` grey; 7 = held scratch ink, 0 = composite's ink, 255 = paper.
- Memory pressure drops simlock/buildlock caps to 1; Release build ~25 min when queued.

## 7. Next step
Read fix-iter16.log / fix-classes.log counts; if green: mutation (revert 82d6f5c4 in a throwaway commit, rebuild, iter8, restore).

## Owned (delete when the item closes)
Trees: ~/PaintWork/PaintApp-dec9-shipfix (this), -dec9-shipgate (delete after chain3 ends), -dec7-tools-b5e5 (base graft for the
sweep: keep), -dec8-shiprehearsal (deletable). Sim: dec9-shipgate 9CFD410A-41B1-4D7D-A377-3E8177947A57. Evidence:
~/PaintWork/ship-shipfix-triage (mine), dec8-shiprehearsal-evidence, ship-02673d13, ship-a859fd7e, ship-9b68c93d (superseded).
