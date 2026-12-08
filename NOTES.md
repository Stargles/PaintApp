# NOTES — tmp/dec7-undo (handoff, Dec 8 ~00:35; delete before merge)

## 1. Goal and done-bar (the brief's words, short)
Kevin, build d2adfd87: a stroke placed then undone stays on screen ~1.2 s after the undo. Fix, prove, pin. Do not merge.
Bar: root cause with code path; after Undo/Redo the right picture within R1 (≤100 ms) on a Test1-sized scene, undone ink
never waits on the bake, no wrong picture between; timed UITest (finger stroke, pen tool) with a HIDESCENE-like line;
logic pins mutation-checked; Release A/B main vs branch vs 5e5bf15a, interleaved, each run ≥20 % idle, ≥2 runs a side,
idle recorded; one Debug gate of own+touched classes (`-parallel-testing-enabled NO`, executed = static); pbxproj dup-id,
`plutil -lint`, `check-scheduling-seam.py`; BUGS.md entry; PERFORMANCE.md row (MEASURED/INFERRED + idle); rebase last.

## 2. State
Branch `tmp/dec7-undo`, worktree `~/PaintWork/PaintApp-dec7-undo`; tip = the commit adding this file (code at 666070d9,
BUGS at 8a237584). Nothing running. Own simulator `dec7-undo` 92B2707A-7BB8-4C03-BEED-BE561F810AD7 (udid in
`~/PaintWork/dec7-undo-evidence/udid`). Comparison worktrees (detached, uncommitted test graft — keep, remove at end):
`~/PaintWork/PaintApp-dec7-undo-main` (589ab698 + StrokeUndoSceneUITests + pbxproj) and `~/PaintWork/PaintApp-dec7-undo-base`
(5e5bf15a + HideScene seed graft + the test). Both already hold the current test file. Debug build: `build/DD-Debug` in the
branch and main worktrees (current). **No Release build exists yet** — the Release buildlock slot was held 70+ min by
another session's device build; my queued `build-rel.sh` was stopped for the handoff. Evidence: `~/PaintWork/dec7-undo-evidence`
(rec.jsonl = Kevin's recording, keep; build-rel.sh, ab.sh, gate.log/xcresult, mut*.log, stall-sample.txt).

## Done
- **Cause**: an ink-only host (`StrokeCanvasView.inkIsOnlyAMask`, the active layer whose leaf is inside the live pair,
  `LivePairCut.inkOnlyLayerIDs`) drew its held stroke picture (`UnlandedInk`) until a base retired it — but an ink-only host
  never gets a base except the hosts' blanking when the bake lands. Undo changed the key → a new pair was composited
  (`liveRebuildIsDue`) and the held ink stayed up until the bake (~1.2 s on the iPad 9).
- **Fix**: `UnlandedInk.Picture.ink` (element ids each held picture is); `inDocument` draws a held picture only while the
  canvas holds its elements (Undo hides at once, Redo shows at once). The pair records `UnlandedInk.Basis` per ink-only
  layer at mint (`LivePictureMint.inkBases`); its landing retires held ink up to that revision (`showHalves` landed →
  `pictureLanded`); `liveRebuildIsDue` skips the rebuild when the only change is that layer's vector document
  (`SandwichKey.differsOnlyInVectorDocument`) and every element beyond the basis is held ink (`isTheWholeChange`, prefix
  compared by value), and not once the bake for this key is up (`sandwichFullKey != key`).
- MEASURED Debug, final code, 31 % idle at start: undo shown 0.29 s, redo 0.44 s, 0 wrong frames, rebuilds 1→1 (no pair).
  Main (Debug, ~24–27 % idle, earlier tonight): undo never shown in 40 s (until the bake), redo 0.72/0.33 s, +1 pair per edit.
- Logic pins (UnlandedInkLogicTests, 16 green). Mutations, each caught: A1 inDocument no filter (:409); A2 prefix by id
  only (:435/:437); A3 pose ignored in differsOnlyInVectorVersion (:473); B tail.isEmpty→true (:439); C version filter
  removed (:429,:430,:441,:442). The rebuild skip itself is pinned only by the UITest's `pairsAsked == 0` (red on main).
- Debug gate (Dec 7 ~23:30, 0 % idle): 124 executed = 124 static, 2 failures: InkContinuity
  `testNoCommittedFrameLacksTheStrokeWhenTheBakeTakesOver` = the known setup blend-menu flake (BUGS "InkContinuity is
  flaky…", PaintUITestCase:167); StrokeUndoScene = launch premise timeout (see 4).
- Checks clean: pbxproj dup ids `[]`, plutil OK, scheduling seam clean, ui-identifiers/helpers OK. BUGS.md updated.

## 3. Decisions and why
- Compare basis elements **by value** (not ids): an in-place edit keeps ids; ids-only would keep a stale pair.
- Only `vectorVersion` may differ in the active layer's `LayerContentVersion`, `derived` must be nil (posed/interpolated
  cels show other than their elements).
- Guard is `sandwichFullKey != key`, not `bakeHoldsTheDocument` (that mints a whole FrameRecipe per call).
- Pair is still remade once the bake is up, so the next touch-down finds a current pair.
- Test's settle waits are 400 s (Debug) and trace `canvas.host` every 30 s.

## 4. Dead ends
- The "launch bake stall" is NOT a regression: main stalls identically; `sample` shows the bake compositing CPU strips
  (`StripedCompositor` → `PixelOps.rasterizeUncached` → `BrushStamper`). In Debug the HideScene first bake did not land in
  400 s even at load ~10; walks: bake stays 0 until a walk completes. Folded into BUGS' Dec 6 bake entry. Don't chase it.
- `holdsPictureOfTheDocument` swap did not change the stall (it was never the cause) but the new guard is kept (cheaper).

## 5. Open
- Release A/B never run (no Release builds). Unknown whether Release's launch bake lands fast enough for the test's settles.
- Residuals filed in BUGS ("Undo of held ink: two cases…"): eraser held window not hidden on Undo; Undo at rest remakes pair.
- PERFORMANCE.md section 43 not written (figures in "Done" above). Rebase on origin/main not done.

## 6. Gotchas
- `pgrep -f xcodebuild…` also matches your own shell; match `^/Applications/Xcode.app/…/xcodebuild` and check args.
- Release builds need `ONLY_ACTIVE_ARCH=YES`; ab.sh reads `build/DD-Release/Build/Products/PaintSoftware_iphonesimulator26.5-arm64.xctestrun`.
- Debug runs of this test take 400 s per settle if the bake is slow; kill your own run by its PID once the answer is known.

## 7. Next step
`nohup /bin/zsh ~/PaintWork/dec7-undo-evidence/build-rel.sh &` (builds branch, main, base in Release through buildlock),
then `ROUNDS='1 2' /bin/zsh ~/PaintWork/dec7-undo-evidence/ab.sh`; read `ab/progress`. Then PERFORMANCE §43, rebase,
re-run the three checks, delete NOTES.md, remove the two comparison worktrees, the simulator and DD-* folders, report.
