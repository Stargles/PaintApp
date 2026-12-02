# NOTES — TODO 14, stroke flicker after lift (tmp/dec2-flicker)

## Goal and done-bar
TODO 14: find why InkContinuityUITests passes while the iPad flickers; a test that fails on main under the
owner's conditions (5000², translucent brush, quick strokes, multi-layer, Release; with and without
-uiTestAppLimitMiB/-uiTestBallastMiB); fix root cause (one rule: screen shows last complete picture until the
new one is whole, reuse existing mechanism); flicker phase in PlaycheckGateUITests. Done-bar: AGENTS.md
"bar for done" + playcheck GREEN incl. flicker phase; fast tier Debug+Release; no merge, no install.

## State
Branch tmp/dec2-flicker from origin/main 5a1bef17. Nothing committed yet. Evidence: ~/PaintWork/dec2-flicker-evidence/.

## Decisions and why
(none yet)

## Dead ends
(none yet)

## Live hypotheses
- Step 1 (from reading): InkContinuityUITests is in NO gate — playcheck runs only PlaycheckGateUITests (draws no
  stroke); fast tier runs no XCUITest. Test uses default small canvas, 1 vector layer, waits for sandwich rest
  between strokes (never quick strokes), Debug. Probe settles the previous stroke's watch on the next
  strokeBegan, watches only the current stroke's middle pixel + one paper point (not the layer's other ink),
  and reads the model layer tree via layer.render(in:) after CA commit, not the server's frame.
- Candidate causes: R1 render refused under memory (3be42ffc); sandwich rest<->hosts hand-off on multi-layer;
  WindowSurfaceView back-surface isInUse 500 ms wait timing out.

## Gotchas
- graphify-out/graph.json exists only in the main tree; run graphify from /Users/juliapark/Desktop/Kevin.P/PaintSoftware.

## Next step
Read 3be42ffc diff for R1 refusal path; build an owner-conditions variant of InkContinuityUITests.
