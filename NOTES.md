# NOTES — 3D A5 (TODO 31, owner Dec 7) — hand-off from the A5c-part-2 worker (2nd successor)

## 1. Goal and done-bar
Kevin's Dec 7 3D asks (TODO 31 "A5"; FIGURE_3D.md §0 Dec 7 block, rulings 22–27, §5.8, §13 Q14–Q18). A5a, A5b, A5c
part 1 and A5c part 2 (gizmo, Pose rings, Mirror) are WRITTEN. Done = every part with: mutation-checked logic tests;
a cold-start XCUITest per interaction (tap-doesn't-exit, CAD orbit, roll, gizmo drag, mode switch, dolly zoom);
FIGURE_3D rows updated (§5.8 "Built" paragraph done; the §10 A5 row still says "saved format's one-shot repair" —
refuted by §5.8, rewrite it with A5c's built line); no main span > 4 ms during orbit, roll, gizmo drag, pose drag
(simulator, Release, Scene3DOrbitBench — add a gizmo-drag case); one Debug gate of own and touched classes
(`-parallel-testing-enabled NO`, executed = static) in ONE simlock hold, built under tools/buildlock.sh; pbxproj
dup-id check, `plutil -lint`, check-scheduling-seam, check-ui-identifiers/helpers (all clean at ad4cdbc0). Also the
brief's red: `CanvasPresentationLogicTests.testNoSystemMenuIsDeclaredOverTheCanvas` — already fixed on this branch
(c4cf0549 made the step menu a CanvasMenu); confirm it green in the gate and delete BUGS.md's entry (line ~152).
Commit each part. Do NOT merge. Delete NOTES.md in a commit only when all is done.

## 2. State
Branch `tmp/dec7-a5` rebased on origin/main 79e54c56 (Dec 8). Tip ad4cdbc0. 95c89f11 = A5c part 2, **never
compiled**. Part 1 (45e79755) compiled clean (Debug, build/DD2, TEST BUILD SUCCEEDED).
Part-1 run in flight when I stopped: xcodebuild PID 21541 (simlock bash 18554), `test-without-building` on build/DD2
(part-1 products) over Scene3DSession/Scene3DLayer/CanvasTouchOwner/BottomDock/Scene3DPose/SceneRecording/
CanvasPresentation/HistoryNotice LogicTests + Scene3DSessionUITests + Scene3DLayerUITests. Log
`~/PaintWork/dec7-a5-evidence/a5c/run1.log`, result `.../a5c/run1.xcresult` — read its counts and failures first
(it tests part 1 only; part 2 renamed things those classes reference, so judge reds against part 1).
Own simulator: `a5-dec7`, UDID in `~/PaintWork/dec7-a5-evidence/udid` (130F036F-…). Delete it when everything is done.

## 3. Decisions and why
- Gizmo anchored at the **root joint (hips)**, not `placement.position` (the feet): the feet sit under the bar's card
  at 1080×810 (Scene3DPoseUITests orbits to lift them); rings turn about the anchor (`turned(..., around:)`).
- Arrow drag = the arrow's line (through the anchor) nearest the finger's ray — exact, no drift; arrows foreshortened
  under 0.2 are neither drawn nor picked (a line near the line of sight is ill-conditioned).
- Handle drag math runs on main (closed form, O(1)) and holds `.figure` like a curl slider; the lane only renders and
  lands the `Scene3DGizmo.Basis` with the picture (rule 10). Drawn handles: only the held one during a drag.
- Dots are computed only in Pose; the gizmo only in Move & Rotate; Pose's presets/Pin/joint name show in Pose only →
  Scene3DPoseLogicTests/OrbitBench call `setScene3DMode(.pose)`, pose UI tests call `enter3DPoseMode(app)`.
- `jointDot`/`scene3DJointDot` renamed `scene3DHandle` (chrome and owner): one owner for dots, rings and gizmo.
- `Quat.yawPitchRoll(nearest:)` (Math.swift) now does the nearest reading; `Camera.oriented` calls it with pitch
  negated (camera convention `yawPitchRoll(yaw, -pitch, roll)`). Labels: gizmo/move-mode Mirror `.scene3DMoveObject`,
  joint ring / Pose Mirror `.scene3DPose`. Mirror = Q15 option 1 (Pose: pose only; Move: reflection across the
  shot's plane through pivot ⟂ shot right).

## 4. Dead ends
- Running part 1 separately cost ~35 min queued behind other sessions' builds (slots full); do ONE build + ONE gate.

## 5. Open problems / hypotheses
- Part 2 compile errors likely only small (type inference): watch `Scene3DGizmo.shapes` tuple labels, the bar's
  `ForEach` with `let`, `Array(zip(...)) + [...]` in Scene3DTouchView.showChrome.
- `CanvasTouchOwnerLogicTests` row lists churned in part 1 ("new:" rows: 3D view with other panels) and by the rename
  — read the reported rows, judge, update the expected list. run1 (part 1) FINISHED: 136 run, 127 passed, 9 failed —
  7 in CanvasTouchOwnerLogicTests (row/count tests + testATouchOnAJointDotPosesAndNothingElseActs) and 2 in
  Scene3DSessionUITests (testOrbitCameraToViewDoneDrawsTheNewAngleAndUndoRestoresIt — new, triage it;
  testTwoFingersTurningRollTheView — the known roll-0 one). CanvasPresentation's Menu test passed.
- `Scene3DGizmoLogicTests.testARingTurnsTheObjectAsTheFingerSweeps` assumes pitch ±70 puts Y within 0.4 of the line
  of sight; the session tests use a 480×360 canvas and `unit: 1`. `testAJointsRingsTurnItsAnglesAboutTheDrawnAxes`
  assumes `upperArmL` has free side and `lowerArmL` fixed side (MannequinSkeleton limits) — verify.
- Scene3DGizmoUITests: Mirror of the slid figure assumes it crosses the screen's middle; the shot's plane is its
  pivot's, so a figure slid along X crosses — check with the screenshot.
- From the earlier worker: `Scene3DSessionUITests.testTwoFingersTurningRollTheView` showed roll 0 under XCUITest
  `rotate` (stale label vs. pair not reaching the view) — unresolved.

## 6. Gotchas
- Never rebuild build/DD2 while a test-without-building on it runs. Build via tools/buildlock.sh, test via simlock.
- New test files go in pbxproj by hand (done for both Gizmo test files and the two new Models files, which the
  test target compiles a second time). Default actor isolation is MainActor: pure types used on the lane are
  `nonisolated` (Scene3DGizmo, Scene3DMode, Scene3DGrab).
- Static `func test` counts must include `@MainActor func test`.
- Mutations staged, not run (from before): Posing continuing=false, turntable orbit, roll ignored, lens-only dolly,
  front/back swap, gizmo from base centre, tap leaves, dolly publishing per tick. Part 2's: lane draws gizmo in both
  modes; writing on every handle move; `scene3DGrab` ignoring handles; `turn` sign ignoring towardEye; mirror without
  partner swap; joint ring not clamped. Commit first, mutate second.

## 7. Next step
1. Read run1's result: `xcrun xcresulttool get test-results summary --path ~/PaintWork/dec7-a5-evidence/a5c/run1.xcresult`.
2. Build part 2: `cd ~/PaintWork/PaintApp-dec7-a5 && tools/buildlock.sh xcodebuild build-for-testing -project
   PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Debug -destination "platform=iOS Simulator,id=$(cat
   ~/PaintWork/dec7-a5-evidence/udid)" -derivedDataPath build/DD2` (sandbox off); fix errors; commit.
3. One gate (simlock): the run1 classes + Scene3DGizmoLogicTests, Scene3DGizmoUITests, Scene3DPoseUITests,
   Scene3DAnimationUITests, Engine3DPosingLogicTests, CanvasMenuFamiliesUITests; then mutations; Release bench.
