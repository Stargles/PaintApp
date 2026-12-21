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
- Branch tmp/dec21-reds. 38d1a69a + 2nd commit: (a) + (c). 708b48e9: the bake fix + three tests. Tree clean otherwise.
- Runs: ~/PaintWork/dec21-reds/run.sh <name> <Debug|Release> <Class[/test]>… (TIMING=0 for count-only runs).
- diag1.log/diag2.log: the diagnosis (DIAGPLAN/DIAGRESULT lines). Mutations M1–M4 on PerfBaseline done in diag1:
  layered + canvas draw RED (2048: 12.5 vs 11.2 ms limit; 4096: 34.9 vs 16.6), PERF-4 one-off 50 ms GREEN,
  PERF-3 +40 ms every half composite RED (59 vs 28 ms), PERF-5 one-off 50 ms in mint GREEN.

## Root cause (part 1) — MEASURED in diag2
FrameBaker.stripPlan reads MemoryBudget.roomForLaterWork, which counted only *charged* .unlikely entries. Layer
pictures (VectorRenderCache) and resolved masks are uncharged (their grant holds the bytes) but R3 admission evicts
them. Hide bake, frame 1: room == free (1.01 frame) with 20 MiB (3 frames) of frame 0's pictures standing → strips at
the quarter floor → 269 walks; with 2 pictures standing (13 MiB) room 1.76 → 110 walks (Debug baseline; Release 73).
Dropping the mask before the hide reproduces 269 every time (frame 0 re-resolves it and keeps 3 pictures).
A memory warning before/during the bake: no effect (110). Candidate's FrameBaker/VectorRenderCache diff: not involved.

## Decisions and why
- One helper `interleavedMedianSeconds` for every comparative timing in PerfBaselineTests (the live preview test reuses it).
- Diagnose the bake red by perturbing the hide scene's state (extra held bytes, memory warning, mask/picture drop) and
  printing each strip plan — logs only hold the final census.

## Dead ends
- malloc_logger cannot see a CoreGraphics bitmap context's pixels on macOS (MEASURED: 3 × 4096² contexts, 0 large
  mallocs; CG raster data is VM). The probe test checks the same on the iOS simulator for UIGraphicsImageRenderer.
- StrokeCanvasView is not compiled into the UI-test target, so no logic test can reach refreshDisplay.

## Open
- (d) real-path check: malloc_logger sees 0 of three 2048² UIGraphicsImageRenderer draws on the sim (MEASURED) — CG
  pixels are VM, so no malloc count works (and LargeAllocationLedger cannot see CG raster data either). Not built.
- Mutations still to run: M-old (restore old roomForLaterWork body → 3 new tests red), M-reserve (drop the reserve bound
  → budget test reserve 150 red) + M-keep (FrameBaker keeping: [] → testAPictureAlreadyStanding… red).

## Gotchas
- Build outside ~/Desktop; xcodebuild needs the sandbox off.
- VectorEraserUITests.testMode1PublishesLivePreviewFramesThroughoutTheGesture is the UI test that reaches the overlay path.

## Next step
Read green1.log (covering classes), update the hide test's MEASURED walk figures, then the two mutation builds, then the
final timed runs (PerfBaselineTests + BakeStripWalkLogicTests, Debug and Release, SIMLOCK_TIMING=1).
