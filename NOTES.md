# NOTES — tmp/dec7-movepan (worker hand-off, temporary; delete before merge)

## 1. Goal and done-bar
Owner (Dec 7): two fingers put down on a Move box must pan/zoom/rotate the canvas; precision (1/5 slow) only when the
second finger lands >= 0.25 s after the drag's first touch. One named constant (`PrecisionDrag.joinDelay`), one rule in
PrecisionDrag/HandleDrag, covering vector Move box, raster FloatingPieceOverlayView, transformation-layer box, placed image.
Pen drag + later finger = precision as today. Re-anchor without a jump. Recorded: TODO.md line + LASSO_MOVE §5.34 (done).
Done-bar: logic tests per ordering, mutation-checked (DONE); UITests together-pans / late-join-slows (DONE, green);
one Debug gate of own+touched classes `-parallel-testing-enabled NO`, executed = static; pbxproj dup check, plutil -lint,
tools/check-scheduling-seam.py; rebase on origin/main LAST, no re-run after rebase. Do not merge (orchestrator merges).

## 2. State
Worktree ~/PaintWork/PaintApp-dec7-movepan, branch tmp/dec7-movepan, tip = the commit adding this file (parent 384f18b2).
Tree clean (debug NSLogs reverted). Simulator "dec7-movepan" A5DE6D3C-E70D-4609-A7CE-754179EB64B2, shut down.
69587219 "simlock: main's copy" drops out on rebase. Not rebased yet. Evidence: ~/PaintWork/dec7-movepan-evidence (logs only).
Build products: build/DerivedData in the worktree.
Last gate (on 1bf99954): 155 executed = 155 static, 154 pass. ONE RED (still red on 384f18b2):
RotationSnapUITests/testAFingerPressedBesideTheRasterBoxsKnobTurnsThePieceToARoundAngle (-75 vs 15).

## 3. Decisions and why
- Give-way decided only in CanvasView.mayNavigate (`moveDragsGiveWayToCanvasGestures`) and at drag begin, NOT in
  hold.onTouchesChanged: the XCUITest synthesizer's phantom contact (below) would make every late-join drag give way.
- `ObjectTransformOverlayView.isMultipleTouchEnabled = true` and FloatingPieceOverlayView self+outlineView multi-touch:
  without it the second finger's touch.view is nil and the canvas core never sees the pair. Grips keep single touch
  (a pan's location is the centroid of its touches; multi-touch on grips moves the grab point).
- Give-way = `withdrawBoxNudge` (restore origin, cancel) via `CanvasManager.moveBoxGaveWay()` -> no undo step.
- ModifierHold asks sources about the landing time (`claimsLanding(at:)`) so a together-finger is not swallowed as a hold.

## 4. Dead ends
- Narrowing multi-touch to the band only (384f18b2) did NOT fix the RotationSnap red.
- Test helper timing change alone (holdLandsAt 0.4, begin 0.6) on base bytes: green — so the red is the code change.

## 5. Open problem (root cause found, fix not written)
Debug log: piece rotation goes 0 -> -1.570796 while the knob drag exists, BEFORE the rotate pan's .began. The held
finger's synthesizer phantom lands at window (207,636) pt at the same timestamp as the knob finger = on the Move bar's
Rotate -90 button. Now that it "lands together", `claimsLanding` says not-a-hold, so it presses the button; on base it
was an inert hold. FIX PLAN: exempt from the hold only landings ON THE CANVAS. Pass the hit-test point:
`ModifierHold.claimsLanding(at time:, point:)` / Source.takesLanding(time, point); in CanvasView
`modifierDragTakesLanding(at:point:)` return false only if landsTogether AND the point is inside the canvas host
(not chrome). Chrome landings within 0.25 s stay inert holds as before. Update ModifierHoldLogicTests (+ a test that a
chrome landing together with a drag is still held), mutation-check it.

## 6. Gotchas
- Synthesizer phantom: an XCUITest path whose finger lands late yields a phantom contact at t=0 at that finger's
  position, same timestamp as finger 1, lifting within ms.
- `simctl spawn <U> log show` needs the sim booted; write to a file. macOS has no `timeout`.
- Build only via tools/buildlock.sh, test only via tools/simlock.sh; sandbox disabled for xcodebuild.

## 7. Next step
Implement §5's fix in PaintSoftware/Models/ModifierHold.swift, Views/Canvas/ModifierHoldHost.swift (pass `point` from
HoldShieldView.hitTest, converted to window), Views/CanvasView.swift; then:
tools/buildlock.sh xcodebuild build-for-testing -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Debug -destination "platform=iOS Simulator,id=A5DE6D3C-E70D-4609-A7CE-754179EB64B2" -derivedDataPath build/DerivedData
then one gate under simlock of: RotationSnapUITests MoveBoxPrecisionUITests HeldFingerUITests MoveBoxCommitUITests
DistortUITests GraphEditorFingerUITests + logic MoveBoxPrecision HandleDrag ModifierHold CanvasTouchOwner
SceneRecording MoveBoxRecording RotationSnap (static 155 + new tests). Static checks, delete NOTES.md, rebase last,
delete sim/DerivedData/evidence, report (gate was run more than once because of this red; say so).
