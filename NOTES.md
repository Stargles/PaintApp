# NOTES — TODO 14, stroke flicker after lift (tmp/dec2-flicker)

## Goal and done-bar
TODO 14: find why InkContinuityUITests passes while the iPad flickers; a test that fails on main under the
owner's conditions (5000², translucent brush, quick strokes, multi-layer, Release; with and without
-uiTestAppLimitMiB/-uiTestBallastMiB); fix root cause (one rule: screen shows last complete picture until the
new one is whole, reuse existing mechanism); flicker phase in PlaycheckGateUITests. Done-bar: AGENTS.md
"bar for done" + playcheck GREEN incl. flicker phase; fast tier Debug+Release; no merge, no install.

## State
Branch tmp/dec2-flicker from origin/main 5a1bef17. 70c60bd6: probe watches every lifted stroke (not truncated by the
next strokeBegan); 3 owner-scene quick-stroke tests in InkContinuityUITests + helper layQuickTranslucentStrokes in
PaintUITestCase. Sim: dec2-flicker-ipad9 (udid in evidence/udid). Evidence: ~/PaintWork/dec2-flicker-evidence/
(recordrun.sh = simctl recordVideo around a test; strips.py/scan.py = per-frame greys from the video).
RESULT on main (Release): all 3 owner-scene tests GREEN (6 watched, 0 dips), and the simulator's own screen
recording (render-server output, ~60 fps) shows NO transient along any stroke, no pressure / nearly full / iPad pace.

## Decisions and why
(none yet)

## Dead ends
- lines.py (crop with -ss before -i + 3-row crop) gave garbage transients; use strips.py/scan.py (no -ss).
- Owner's iPad flight-20261201-014231 (a56856d3, Test1): every lift held->retired in 20-50 ms via
  committedRender memo; no notHeld/dropped; strokes interleaved with 2-finger nav touches (tiny pans).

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
