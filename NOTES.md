# Ship bar, Dec 9 — hand-off notes (temporary: delete before this branch merges)

## 1. Goal and done-bar
Finish the install bar and report `tools/ship-gate.sh <sha>`'s verdict for a new candidate, the orchestrator installs (never
run tools/install-ipad.sh; never touch Starg.PaintSoftware or his Photos; never archive a session). Report: verdict line,
sweep table (main vs 5e5bf15a, both pairs), full-suite counts, each red's triage, evidence folders, sha to install, not run.
Bar pieces (docs/DEVICE.md "The ship gate"): (a) full-ui, (b) playcheck, (c) firstfive, (d) A/B/A/B sweep, (e) fast tiers.

## 2. State
- This branch `tmp/dec9-shipfix` (~/PaintWork/PaintApp-dec9-shipfix) = 02673d13 (the gate branch `tmp/dec9-shipgate`: harness
  and gate commits 454e9b77..02673d13) + b7f5164c (3D step menu → CanvasMenu) + 07ee92bd (ink probe: brush strokes only)
  + the BUGS/NOTES commit. App sources differ from 9b68c93d → every piece reruns (rule 4).
- **Candidate recipe (orchestrator):** rebase this branch onto origin/main (VIEWPORT V3, 74c6ef08+), bring tmp/dec9-onion's
  two commits (86b5c889, 8fcfcac0; the orchestrator calls its tip 334d68b7) by rebase, no merge commits; + the race fix below.
  Then the whole bar, after the owner's A/B/C ruling. The orchestrator also mentioned A5's c4cf0549 (tmp/dec7-a5) has the same
  menu fix — ours (b7f5164c) is equivalent; do not take its Rig.swift/Posing.swift parts.
- **Running:** device Debug fast tier from chain3 (PIDs 24093/16106 chain3.sh, 16107 tools/ipad-test.sh, gate tree),
  log ~/PaintWork/PaintApp-dec9-shipgate/build/ipad-test/xcodebuild.log, out ~/PaintWork/dec8-shiprehearsal-evidence/
  bar-fast-debug.out; it was waiting for the owner's Touch ID at 15:05; fast-release follows. It files into
  ~/PaintWork/ship-02673d13 (superseded evidence; its reds will be the #filePath ones, cause 1 below). Leave it to finish.
- **Done at 02673d13:** device full-ui filed in ship-02673d13: 7077 (= 7080 − 3 declared skips) 6830 pass / 142 fail /
  105 skip, owner's app unchanged. Grouped by cause: dec8-shiprehearsal-evidence/device-reds-by-cause.md
  (`chain/redlist.py <device log> <sim full log>` regenerates it). Option A on my sim (simA/): full Release parallel 7080 =
  6972/10/98; fast Release 6301 = 6295/2/4; fast Debug 6301 = 6296/1/4.
- Sweep (d) passed at 9b68c93d under rulings 1–2 (sweep-tables/table.md) — void now that app sources changed.

## 3. Decisions and why
- Orchestrator rulings (docs/DEVICE.md, enforced by tools/ship-gate.sh): base `refused`/`wrong` rows = never correct;
  the 3 Photos tests are declared skips (tools/ship-skips.txt), executed must = static − skips; harness-only commits keep
  evidence when `git diff --quiet <sha> HEAD -- PaintSoftware/`; each full-suite red triaged with evidence.
- **Owner's open question (orchestrator relays):** (a) cannot pass on the physical iPad — (1) 112 test files read the Mac repo
  via #filePath, (2) test hooks are simulator-only (ProjectBackupManager.isSimulator: -resetGallery, -resetEditorPreferences,
  brush library, UITestSeeds, InkContinuityProbe), so state leaks test to test, (3) machine-read values / forced portrait.
  Options: **A (recommended)** (a)+(e) on own iPad 9 sim, iPad keeps (c)+(d); B allow hooks for Starg.PaintSoftware.tests
  (app change); C device-skip list. Change no gate/doc text until he rules.
- Probe fix 07ee92bd: the eraser's own stroke was watched; its middle lies on the ink it cuts → false dip (3/3 reds were
  exactly the runs where the eraser was watched). Kept regardless of the race.

## 4. Dead ends
- "BrushEditor device reds = XCUITest adjust() in portrait" — no: brush library not reset on device (sim serial 14/14 green).
- "Eraser red = only the probe" — no: 1/7 and 1/8 remain with the probe fixed (the race, 5a).
- "Race = cut before hold / heirs unset" — weak: the stroke takes the replacement path; its held pictures carry no ink ids
  (always shown), and holdUnlandedPicture refuses once canvas.version moved.

## 5. Open
- **(a) PRODUCT RED, ship blocker:** BUGS "Release: a stroke the eraser cut leaves the screen for ~300 ms". Release only
  (Debug 4/4 green): find why (timing window vs ordering). Probe series (triage9): stroke middle 255 from 2069 to 2350 ms
  after the lift. Suspects: a base / `unlandedInk.retire(upTo:)` (StrokeCanvasView ~1837) at ~2 s retiring the held
  picture with a base lacking the stroke; the "held on landing" path (`installedInkRevision` guard ~1750). Repro:
  `-only-testing:PaintSoftwareUITests/StrokeUndoSceneUITests/testAStrokeErasedBeforeItsPictureLandsKeepsItsUncutInkOnScreen
  -test-iterations 8`, Release, own sim. The test now prints `inkdip` (the probe's series). Red-first, then a logic test.
- (b) Scene3DLayerLogicTests.testAnAnswerNeverWaitsOnTheBakesParkedRender: serial-run order leak (BUGS Dec 8, updated Dec 9);
  add to the candidate's known-reds.txt for (e).
- Sim full-run reds that pass alone serially (triage5, clone flakes): ColorWheels, StreamPlacement, BrushMenu photo tip,
  OptionsPanel dither, SceneRecording, LiquifyRaster, InteractionHitch. UndoAtRest = known red (BUGS "Undo of held ink").
- Not yet committed as BUGS: the two playcheck-step risks — PlaycheckGate's "stroke cut while held" step has the same
  eraser-on-the-line geometry (covered by 07ee92bd).

## 6. Gotchas
- Tests reading source via #filePath read the working tree at test time: a run after an edit judges the edit, not the build.
- One Release build slot machine-wide (buildlock); memory pressure drops simlock to 1 slot. Never build into a DerivedData a
  running test-without-building uses (I used DerivedData-rel / -fix / plain per config).
- ipad-test.sh wipes build/ipad-test: device runs from one tree strictly sequential. A Touch ID timeout retries every 2 min.
- The device full-ui log moves into ship-<sha8>/full-ui.log at the end.

## 7. Next step
`git -C ~/PaintWork/PaintApp-dec9-shipfix fetch origin && git rebase origin/main`, then rebase the onion commits on top;
reproduce 5(a) red in Release with -test-iterations 8 and fix it at the root. Then, after the owner's ruling, the bar.

## Owned trees, simulators, evidence (delete when the item closes)
- Trees: ~/PaintWork/PaintApp-dec9-shipfix (this; keep), ~/PaintWork/PaintApp-dec9-shipgate (chain3 runs there; delete
  after chain3 ends — its branch's commits are all in this one), ~/PaintWork/PaintApp-dec7-tools-b5e5 (base graft
  tmp/ship-base-5e5bf15a, 47ad1047/46cff4ed: keep for the sweep), ~/PaintWork/PaintApp-dec8-shiprehearsal (predecessor; deletable).
- Simulator: dec9-shipgate 9CFD410A-41B1-4D7D-A377-3E8177947A57 (mine; reuse or delete).
- Evidence: ~/PaintWork/dec8-shiprehearsal-evidence (keep until the bar closes), ship-02673d13, ship-a859fd7e,
  ship-9b68c93d (superseded once the candidate's evidence exists).
