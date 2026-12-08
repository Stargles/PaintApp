# NOTES — 3D A5 (TODO 31, owner Dec 7) — hand-off from the A5a/A5b/A5c-part-1 worker

## 1. Goal and done-bar
Kevin's Dec 7 asks for the 3D layer (TODO.md item 31 "Owner, Dec 7 evening … (A5)"; FIGURE_3D.md §0 Dec 7 block,
rulings 22–27, §5.8, §13 Q14–Q18). A5a (fixes/cuts) and A5b (left rail: dolly zoom, ∞, cardinal views; camera
gizmo) are built. A5c is half built. Done = every part with: mutation-checked logic tests; a cold-start XCUITest per
interaction (tap-doesn't-exit, CAD orbit, roll, gizmo drag, mode switch, dolly zoom); FIGURE_3D rows updated; no main
span > 4 ms during orbit, roll, gizmo drag, pose drag (simulator, Release, Scene3DOrbitBench); one Debug gate of own
and touched classes (`-parallel-testing-enabled NO`, executed = static); pbxproj duplicate-id check, `plutil -lint`,
`tools/check-scheduling-seam.py`, check-ui-identifiers/helpers. Commit each part. The orchestrator merges.

## 2. State
Branch `tmp/dec7-a5`, worktree `~/PaintWork/PaintApp-dec7-a5`. Commits on 589ab698: da308f06 A5a, 34e0ef4c A5b,
b7843289 gate fixes, 1ed4feb3 bench (roll + dolly), 35d3759d docs, 453e261d **A5c part 1** (compiled, never run).
Simulator dec7-a5 (UDID in `~/PaintWork/dec7-a5-evidence/udid`) is SHUT DOWN on the orchestrator's order — keep it
down until it messages; it frees slots for: (a) the re-run of the gate's reds, (b) the mutation batch, (c) the
Release bench. Debug compiles only when the Mac is > 30 % idle. `build/DD2` holds the part-1 Debug build.
Evidence: `~/PaintWork/dec7-a5-evidence` (gate.xcresult/log = 277 run, 269 pass on 34e0ef4c; harness/reach = swiftc
IK harness; mutation script at /private/tmp/claude-501/s/743044908351/scratchpad/mutate.py — copy it into evidence).

## 3. Decisions and why
- Rig.aim: the continuous swivel walk only when `continuing` (Posing.Drag, finger moved < 0.25 m since last move);
  fresh solves/jumps keep the global nearest-legal scan. The walk alone broke reach tests (3–9 misses in 150).
- Free view: CAD orbit = quaternion about screen axes, read back by `Camera.oriented` nearest the last numbers.
- Dolly/∞/cardinal act on the free view only (Q14). Step menu: `CanvasMenu(.effectOptionMenu)`, never `Menu`.
- Part 1: "3D Layer" (layer panel, `layerPanel.add3DButton`) makes an EMPTY layer; `addScene3DLayer()` default still
  makes a standing figure because ~all 3D tests use it as the fixture. Add → Figure (`add.figureRow`) only while a 3D
  layer is active; ids `fig<n>` one past max; spacing 0.8 m along +X. No stored property added → no migration.
- Door: `toggleMove()` on a 3D layer → `toggleScene3DSession()`; the Select panel is no longer a door
  (`selectPanelChanged`/`scene3DSelectPanelIsOpen` deleted; `Scene3DLeave.moveClosed`). Capture/bar/navigation follow
  `scene3DSession != nil` whatever panel is open. Q17 (last-used object) and Q18 (empty layer: nothing) built.

## 4. Dead ends
- Rig walk for every solve (see 3). Polling a gate log while also holding a background notifier (wasted waits).

## 5. Open problems / hypotheses
- `Scene3DSessionUITests.testTwoFingersTurningRollTheView`: XCUITest `rotate` showed roll 0 (and the view = shot).
  Diagnostics added (label + screenshot right after, then a harmless tap to republish). Unknown: stale label vs. the
  pair never reaching `.scene3DView`. Two-finger 3D navigation has no other UI test.
- Part 1 untested: expect `CanvasTouchOwnerLogicTests` row-list churn ("new:" rows: 3D view with other panels) —
  read the reported rows, judge, update the expected list. Removed row: `scene3DView+catchAllNotice`.
- Mutations staged, not run (Posing continuing=false, turntable orbit, roll ignored, lens-only dolly, front/back
  swap, gizmo from base centre, tap leaves, dolly publishing per tick). Add part-1 ones from the test doc comments.

## 6. Gotchas
- Never edit the tree while a build-for-testing runs. Build only via `tools/buildlock.sh`, test via `tools/simlock.sh`.
- `func test` static counts must include `@MainActor func test` (SceneRecordingLogicTests has one).
- `Scene3DSelection` publishes trigger editor-wide SwiftUI passes: never per tick (dolly uses publishing: false).
- The canvas.host label is published only when no live edit holds (`updateScene3DLive`), so it can lag a gesture's end.
- Recording vocabulary: `scene3D.leave` raw values changed (`moveClosed`).

## 7. Next step (A5c part 2, per FIGURE_3D §5.8 items 2–5)
1. `Scene3DEditor.mode` (.moveRotate default, .pose) + segmented control on Scene3DBar (`scene3D.mode.*`).
2. Pure gizmo in `Scene3DFreeView`/new `Scene3DGizmo`: handles at the object's root (arrows X/Y/Z, rings, centre),
   fixed screen size; drag math (arrow: travel projected on its screen direction; ring: swept angle; centre: plane
   facing view); hit test 22 pt. Logic tests first (mutation-checked), then CanvasManager begin/move/end (held
   gesture, one undo `.scene3DMoveObject`, keyed via `writeScene3D`), Scene3DTouchView draws/claims handles,
   CanvasTouchChrome row, recording of mode/handle, UI tests (mode switch, gizmo drag).
3. Pose rings (Bend/Side/Twist on the tapped joint via `Rig.setting`), Mirror (Q15 rec: flip pose L↔R), then the gate.
