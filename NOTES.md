# NOTES — dec21-reds (worker handoff notes; delete before merge)

## Goal and done-bar
Brief: make the fast tier trustworthy before the candidate's final runs.
1. BakeStripWalkLogicTests.testHideScenesBakeLandsEveryFrameAtTheFirstTryAtTheIPad9sProportions read 269 walks (Metal,
   limit 200) once in the full Release run of 4e840494; 73 everywhere else. Find the cause, reproduce it on purpose in a
   test, fix product or fixture. The 200 limit stays.
2. testfix.json (~/PaintWork/dec21-review): (a) label the 45 ms stall INFERRED, (b) prove the live-preview test red with a
   second canvas-sized draw, (c) PERF-3/4/5 sampled as interleaved medians, limits kept, (d) a count-based check on the
   real StrokeCanvasView.refreshDisplay path.
Finish: PerfBaselineTests + BakeStripWalkLogicTests whole, Debug and once Release, SIMLOCK_TIMING=1.

## State
- Branch tmp/dec21-reds. 38d1a69a = (a) + (c) committed.
- Working tree (uncommitted, DIAG-TEMP / MUT-TEMP marked): a print in FrameBaker.stripPlan, diagnostic test
  testDiagHideScenePerturbations (+ helpers) at the end of BakeStripWalkLogicTests.swift, a malloc-logger probe test at the
  end of PerfBaselineTests.swift, and four mutations in PerfBaselineTests (MUT-TEMP). Remove all before the next commit.
- Evidence: ~/PaintWork/dec21-reds/ (build1.log, run logs).

## Decisions and why
- One helper `interleavedMedianSeconds` for every comparative timing in PerfBaselineTests (the live preview test reuses it).
- Diagnose the bake red by perturbing the hide scene's state (extra held bytes, memory warning, mask/picture drop) and
  printing each strip plan — logs only hold the final census.

## Dead ends
- malloc_logger cannot see a CoreGraphics bitmap context's pixels on macOS (MEASURED: 3 × 4096² contexts, 0 large
  mallocs; CG raster data is VM). The probe test checks the same on the iOS simulator for UIGraphicsImageRenderer.
- StrokeCanvasView is not compiled into the UI-test target, so no logic test can reach refreshDisplay.

## Live hypotheses
- FrameBaker.stripPlan reads MemoryBudget.roomForLaterWork at plan time; keepsWholePictures flips when the room is within
  a quarter frame of (1 + cold leaves) frames. Small holdings at plan time (async GPU releases, the mask grant) may flip
  it, and bands walk each cel per strip (≈4× walks). Unproven until the diag run.
- Candidate's FrameBaker/VectorRenderCache diff (Combine sink for Scene3D landings; a test-only VectorRenderCache hook):
  read, no path into this test found.

## Gotchas
- Build outside ~/Desktop; xcodebuild needs the sandbox off.
- VectorEraserUITests.testMode1PublishesLivePreviewFramesThroughoutTheGesture is the UI test that reaches the overlay path.

## Next step
Read DIAGPLAN/DIAGRESULT/DIAGMALLOC lines and the four mutation outcomes from the first run log.
