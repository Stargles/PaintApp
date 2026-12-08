# NOTES — dec7-tools → ship bar tooling (FirstFiveMinutesUITests + tools/ship-gate.sh), Dec 8 ~11:30

## 1. Goal and done-bar
Brief (orchestrator, Dec 8): build (1) **FirstFiveMinutesUITests** — cold start on ToolSceneSeed's Test1 shape, the owner's
first five minutes (open; stroke/undo/redo; both erasers; fill+undo; lasso/Move/drag/Done/undo; Liquify+undo; hide/show,
reorder, opacity of the layer under the HSV grade; add+delete layer; frame steps; play/stop; scrub; pan/zoom/rotate;
save/close/reopen), every step judged at the pixels, timed, bounded, CSV the gate reads; reuse ToolLatency's helpers;
green on main's code in Debug on own sim — any red is a finding (BUGS.md, don't paper over). (2) **tools/ship-gate.sh
<sha>** — refuses unless ~/PaintWork/ship-<sha8>/ holds (a) full UI suite iPad Release executed=static 0 failed (known-reds
w/ BUGS refs), (b) playcheck, (c) FFM xcresult+CSV iPad Release, (d) sweep vs 5e5bf15a two-pair rule, (e) fast tier Debug
+Release; wired so an install without green gate is impossible; DEVICE.md + TESTING.md few lines.
Gate: new classes + ToolLatency (+HideScene, edited) Debug in ONE simlock hold, built under buildlock; check-ui-identifiers/
helpers, check-scheduling-seam, pbxproj dup ids. Then FFM once on the iPad in Release (`CONFIG=Release IPADTEST_ALLOW_UI=1
tools/ipad-test.sh -only-testing:PaintSoftwareUITests/FirstFiveMinutesUITests`; exit 2 → don't retry). Rebase last, delete
NOTES.md in a commit, delete sim/DerivedData/evidence. **Do NOT merge.** Report: built, executed=static, iPad per-step
times+pictures, reds w/ BUGS refs, sha, not run.

## 2. State
- Branch `tmp/dec7-tools` (~/PaintWork/PaintApp-dec7-tools), rebased on origin/main 363d15a2. Commits: harness+FFM
  (c98a0c8e), gate tooling (c3960461), save-landed fix (877c9fba), BUGS/PERF (b72776d2), one-stopwatch fix (latest).
- Base branch `tmp/ship-base-5e5bf15a` (46aeabb5) in ~/PaintWork/PaintApp-dec7-tools-b5e5: 5e5bf15a + seeds + the 4 timed
  test files, UI-test Sources trimmed. **Not compiled yet.** Passes the gate's base-provenance rule (diff names checked).
- -b916 tree deleted. Simulator `ship-ffm` UDID in ~/PaintWork/ship-ffm-evidence/udid (delete at end). Evidence:
  ~/PaintWork/ship-ffm-evidence/ (build*.log, ffm*.log/xcresult). Old ~/PaintWork/dec7-tools-evidence/ r1 logs are cited by
  BUGS (Move, fill) and TODO — keep the .log/.toolscene, delete xcresults.
- Running at writing: background build+FFM run → ffm3.log/ffm3.xcresult.
- Verified: `bash tools/resign/test-resign.sh` 20/20; mutations of both resign gate checks go red (cases 18, 19);
  check-ui-identifiers/helpers, check-scheduling-seam clean; pbxproj dup ids [].

## 3. Decisions and why
- Shared harness `ToolSceneUITestCase` (scene, probes, `readScene` with rotation, `Stopwatch.time(anyOf:)`, `wrongIf`,
  `waitsToSettle:false` for play) — ToolLatency rewritten on it, steps unchanged; HideScene only attaches its table.
- Tables attached as `<TAG>.csv` (`attachSweepTable`): `step,act_s,shown_s,settled_s,total_s,bound_s,wrong,odd,result`;
  header `# TAG build: <sha8>` (bundle PaintBuildCommit; main's test bundle is unstamped until tmp/dec7-ipadui's stamp-build
  fix → FFM falls back to the gallery label's 2nd word). The iPad can't write Mac files, so the CSV rides in the xcresult.
- Provenance: `SHIP_EVIDENCE=<name>` on ipad-test.sh/playcheck.sh → tools/ship-evidence.sh writes `<name>.meta` (sha, dirty,
  config, dest, rc). Gate re-reads counts from the xcresult; device = summary platform "iOS".
- Sweep bound: both pairs main−base > max(main spread, base spread, 0.25 s floor). Base = commit descending 5e5bf15a whose
  app diff is only PaintSoftware/Debug/ + CanvasSizePickerView.swift.
- Install wiring: tools/install-ipad.sh (gate first, stamp/Release/codesign/expiry, devicectl, resign_state LAST_*);
  resign.sh renews the installed source unless the new sha's gate is green, drops a staged new build at install if red;
  resign/install.sh pins ship-gate + makes ~/PaintApp/deploy/deploy.sh refuse; .claude/hooks/ship-gate-guard.sh refuses a
  bare `devicectl … install app`/deploy.sh. **install.sh not run** (would pin from an unmerged branch — orchestrator, after merge).
- texture-budget arg only `#if targetEnvironment(simulator)` (the iPad reads its own).

## 4. Dead ends
- Run 1: gallery tap then terminate after 10 s → save not landed, no tile on relaunch. The gallery appears only after the
  save lands (`ContentView.returnToGallery`) — wait for the tile (Bound.open).
- Run 2: second Stopwatch built while in the gallery → `canvas.host` snapshot failed. One stopwatch, built in the editor.
- zsh doesn't word-split `$U` — DEVICE.md commands are written out.

## 5. Live hypotheses / open problems
- Expected reds on main (sim r1): Move hides active layer (BUGS, regression), fill-tap wrong (BUGS, pre-existing), undo ~2 s.
- Unverified expectations: reorder → grade red; hide active → bare/flag white; rotate mapping sign (xform rotation radians,
  UIKit convention); freehand lasso closes on lift; layer add's new row found by label diff.
- iPad run needs tmp/dec7-ipadui (UI classes die at launch with main's ipad-test.sh) — not on main at 11:30. Plan:
  cherry-pick 8b8b9b2c 91124fe6 on top, run, then `git reset --hard <recorded own sha>` (own branch only); or wait for merge.

## 6. Gotchas
- `continueAfterFailure = false`: a setup XCTAssert aborts the run; per-step asserts are at `finish`.
- Nested heredocs: use distinct delimiters (PYEOF) — an inner `EOF` ends the outer one.
- resign.sh's install-only ticks have no PROJECT_DIR (env sourced only in sign) — ship_gate_green reads it from .env.
- simlock/buildlock cap 2 across the machine: expect 10–30 min queueing.

## 7. Next step
Read ~/PaintWork/ship-ffm-evidence/ffm3.log (`grep -E "FIRSTFIVE|error:"`); fix harness bugs, record product reds in
BUGS.md; then the one-hold gate run of FirstFiveMinutes+ToolLatency+HideScene (Debug), checks, the iPad run, rebase,
delete NOTES.md, clean up, report.
