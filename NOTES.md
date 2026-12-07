# NOTES — tmp/dec7-a4 (3D A4, animation; TODO 31) — handoff at context ~310k

## 1. Goal and done-bar
Build FIGURE_3D §10 A4 (tracks + ChannelSource, per-channel KeyframeControl.write, keyframeFrames arm, crop to
blocks, graph-band groups, step, leave renders changed identities). Done = logic tests mutation-checked; cold-start
XCUITest; **scrubbing and playing an animated 3D layer keep main spans ≤ 4 ms in Release** (iPad 9 via
`tools/ipad-test.sh`, or — per orchestrator, if the iPad fails on automation again — the simulator: Release,
`PAINTAPP_BENCH=1`, ≥ 3 fresh-process runs, only at ≥ 50 % idle, idle logged each); any span > 4 ms named with
PAINTAPP_STACKS, moved off main, pinned; the blank-3D-layer bug proved or refuted with a logic test and fixed;
FIGURE_3D A4 row marks the iPad figure owed if not taken; rebase; report tip + spans + owner's app version
before/after. Do NOT merge. Test rules (TESTING.md "Who runs what"): `-parallel-testing-enabled NO` always; only
the classes you touched, once; no full gate after rebase.

## 2. State
Branch `tmp/dec7-a4`, worktree `~/PaintWork/PaintApp-dec7-a4`, tip `2ffaa001` + this NOTES commit. All committed.
Built and green: Scene3DKeyLogicTests 11, FrameBaker 3D tests 2, Scene3DAnimationUITests, Scene3DOrbitBench's new
`testScrubbingAndPlayingAnAnimatedFigure` (Debug sim). Gate (earlier, 4 clones — now forbidden): 767/767 executed,
reds environmental (see FIGURE_3D A4 row). After rebase onto 3cc97e41: 153/153 in five logic classes.
**Running:** iPad Release bench, `~/PaintWork/dec7-a4-evidence/ipad2.sh` (my PIDs 85863/85891 = tools/ipad-test.sh),
built at a2ba4838 (bench code unchanged since). Result: `~/PaintWork/dec7-a4-evidence/ipad-Release2.log`, figures in
`build/ipad-test/xcodebuild.log` (grep "Scene3DOrbitBench scrub|play"). Owner's app before earlier tries: 1.0.43 (3477).
Simulator: `dec7-a4b`, UDID in `~/PaintWork/dec7-a4-evidence/udid` (delete it at the end).

## 3. Decisions and why
- Rulings FIGURE_3D §2.18–21 (encode curves only when non-empty; one step per layer; leave = R1 frame shown, baker
  R3 for the rest; the one funnel `writeScene3D`). Don't undo: A1–A3 manifests depend on 18.
- Landing signal = NotificationCenter `Scene3DPictures.landed` (posted after `put`, render thread), observed by every
  FrameBaker (object nil) → `retryFailedFrames()` re-queues only frames that ended `.compositeFailed`. NotificationCenter
  so a test's own baker hears it too; only failed frames, so a repeating failure lands nothing and cannot spin.
- Undo phrases "change 3D step"/"edit 3D keys": HistoryNoticeLogicTests exempts the word "3D". A4 adds no image view.

## 4. Dead ends
- A test that blocks main on a semaphore while a 3D render runs off main **hangs forever** (the render hops to main).
  Use an expectation + `wait(for:)`.
- `timeout` does not exist on macOS; `perl -e 'alarm N; exec …'` kills the wrapper but orphans ipad-test.sh's children.
- 4-clone gate: made 7 of 8 reds; forbidden now.

## 5. Live hypotheses / open problems
- Debug sim (20–54 % idle) showed play spans up to 14 ms and recipe mints 4–21 ms, but only beside the composites'
  3D renders; mint median 0.036 ms animated vs 0.029 still. Release iPad/sim decides. If a span > 4 ms appears, run
  with `TEST_RUNNER_PAINTAPP_STACKS=1 TEST_RUNNER_PAINTAPP_STACKS_MS=3` to name it.
- Blank 3D layer: bake half fixed; whether a layer host showing an unbaked frame re-asks a nil 3D picture is unproven.

## 6. Gotchas
- `Scene3DOrbitBench` is a plain XCTestCase (no XCUIApplication): safe on the iPad. No PaintUITestCase on the device.
- `ipad-test.sh` exit 2 / "Timed out while enabling automation mode" = iPad locked; don't loop — fall back to sim.
- Build lock queue can hold a build for over an hour (other sessions); the iPad auto-locks meanwhile.
- zsh does not word-split: build `-only-testing` lists as bash arrays (see `~/PaintWork/dec7-a4-evidence/gate.sh`).

## 7a. iPad result (MEASURED Dec 7, Release, iPad 9, fresh process; owner's app 1.0.43 (3477) before and after)
Scrub: 208 frames, main spans max 1.56 ms, 0 over 4 ms; play: 71 frames, spans max 0.44 ms; 199/270 composites;
no scene posed on main. **Red: the scrub's first new frame's recipe mint (`makeFrameRecipe`) took 9.98 ms, cold**;
every other mint ≤ 4 ms (play's max 0.44 ms; the playhead's share ≤ 0.18 ms). So the iPad step is done except this
one cold mint: name it (`TEST_RUNNER_PAINTAPP_STACKS=1 TEST_RUNNER_PAINTAPP_STACKS_MS=3` with the same ipad-test
command), move/warm it off main (as A2 warmed the identity's type: `Scene3DPictures.warmRuntime`), pin it.

## 7. Next step
Wait for PID 85891 to exit; read `ipad-Release2.log`. If green with spans: record them in FIGURE_3D's A4 row
(replace "the iPad 9 figure" under **Not yet done**) and TODO 31. If locked/failed: run the sim Release bench ×3 at
≥ 50 % idle:
`top -l 2 -n 0 | grep "CPU usage" | tail -1` then `tools/simlock.sh xcodebuild test -project PaintSoftware.xcodeproj
-scheme PaintSoftware -configuration Release -destination "platform=iOS Simulator,id=$(cat ~/PaintWork/dec7-a4-evidence/udid)"
-derivedDataPath build/DerivedData-release -parallel-testing-enabled NO
-only-testing:PaintSoftwareUITests/Scene3DOrbitBench/testScrubbingAndPlayingAnAnimatedFigure` with
`TEST_RUNNER_PAINTAPP_BENCH=1` exported. Then FIGURE_3D row (mark iPad owed), rebase, delete NOTES.md, delete sim, report.
