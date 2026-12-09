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
- **Fix VERIFIED** (Release, own sim): eraser test ×16 = 16/16 green, ink 0 dips both modes (fix-iter16.*); classes
  StrokeUndoScene, InkContinuity, EffectInkIsOnlyAMask, UnlandedInk, HSLShift 17/17 = static (fix-classes.*); MUTATION (fix
  reverted, throwaway commit since reset away) 1/8 red (mut.*). BUGS entry deleted in 3b52b962.
- **CANDIDATE: app sources of 3b52b962** (= 82d6f5c4's). Named to the orchestrator. Later NOTES/harness commits keep evidence
  (gate ruling 4). Sim bar chain started detached: ~/PaintWork/ship-shipfix-triage/bar-chain.sh → bar-chain.out
  (fast-debug, fast-release via tools/sim-ship-test.sh on 9CFD410A, then playcheck Release) — files into ship-<sha8>.
  known-reds.txt written in ~/PaintWork/ship-3b52b962 (Scene3D order leak).
- Before the fix (same build + NSLog instrumentation): 4 of 8 red (Cut mode) — run1.log, run1.inkdbg (the trace).
- Superseded predecessor chain3 (PIDs 24093/16106 chain3.sh, 16107 ipad-test.sh, gate tree) still running: the auto-mode
  classifier REFUSED my kill of those PIDs. It holds /tmp/paintapp-ipadlock — the iPad runs (c)/(d) queue behind it.
- **LANDSCAPE RULED (orchestrator relaying the owner, Dec 9 ~6:40 pm): option (2).** Add PAINT_TEST_ORIENTATION to
  PaintUITestCase.setUpWithError (default LANDSCAPE for the ship run; tests that need portrait set it themselves), run the
  full suite on the iPad 9 sim, triage EACH landscape red: a test-geometry artifact → fix the test; something the artist
  can't reach or see at 1080×810 → product red that BLOCKS, fix it (Dec 8 rehearsal already saw brush rows never tappable
  ×6 and a slider in landscape). Record PAINT_TEST_ORIENTATION in docs/TESTING.md and docs/TEST_OVERHAUL.md (mark its item
  "done by the ship bar"). tools/sim-ship-test.sh already hands PAINT_TEST_ORIENTATION to the runner as
  TEST_RUNNER_PAINT_TEST_ORIENTATION (the runner sees it as PAINT_TEST_ORIENTATION in ProcessInfo.environment); the gate
  should then also require `:landscape` in full-ui's meta dest (simulator:<udid>:iPad-9th-generation:landscape).
  A product fix changes app sources → every piece reruns on the new sha (fast tiers/playcheck from bar-chain included).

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
- Bar left: (a) full-ui on the sim in landscape (`PAINT_TEST_ORIENTATION=landscape CONFIG=Release SHIP_EVIDENCE=full-ui
  tools/sim-ship-test.sh 9CFD410A-41B1-4D7D-A377-3E8177947A57 full`) once the seam exists and its reds are triaged; (c) firstfive and (d) sweep main-1/base-1/main-2/base-2 on the iPad (DEVICE.md
  commands; base tree ~/PaintWork/PaintApp-dec7-tools-b5e5, copy this tree's tools/ in untracked); then tools/ship-gate.sh.
- tools/sim-ship-test.sh is NEW and untested until bar-chain.out shows its first filing — check its meta/xcresult count.
- The iPad lock: chain3 (gate tree, PIDs above) may still hold it.
- Scene3DLayerLogicTests.testAnAnswerNeverWaitsOnTheBakesParkedRender: known red for (e) (serial order leak; BUGS line ~145)
  → known-reds.txt in the sha's folder.

## 6. Gotchas
- Instrumentation patch for re-use: ~/PaintWork/ship-shipfix-triage/inkdbg-instrumentation.patch (`git apply`, never commit).
- Probe `ink:` = watched,dips; series `ms:stroke/paper` grey; 7 = held scratch ink, 0 = composite's ink, 255 = paper.
- Memory pressure drops simlock/buildlock caps to 1; Release build ~25 min when queued.

## 7. Next step
`tail ~/PaintWork/ship-shipfix-triage/bar-chain.out`; build the PAINT_TEST_ORIENTATION seam (§2 ruling), run the full suite
in landscape on the sim, triage; queue (a) after the chain and
(c)/(d) on the iPad (one iPad run at a time), then `tools/ship-gate.sh <HEAD>` and report sha + gate output.

## Owned (delete when the item closes)
Trees: ~/PaintWork/PaintApp-dec9-shipfix (this), -dec9-shipgate (delete after chain3 ends), -dec7-tools-b5e5 (base graft for the
sweep: keep), -dec8-shiprehearsal (deletable). Sim: dec9-shipgate 9CFD410A-41B1-4D7D-A377-3E8177947A57. Evidence:
~/PaintWork/ship-shipfix-triage (mine), dec8-shiprehearsal-evidence, ship-02673d13, ship-a859fd7e, ship-9b68c93d (superseded).
