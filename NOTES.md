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
- Branch tmp/dec21-reds. 38d1a69a + 68066b05: (a) + (c). 708b48e9 (bake fix + 3 tests) REVERTED by 5f5f3532.
- Evidence ~/PaintWork/dec21-reds: repro-BakeStripWalkLogicTests.swift (the fix's three tests incl. the mask-let-go
  reproduction), diag-perturbations-…swift (diag1/diag2 test), diag-modes.patch (diag3 mode switch), *.log.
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

## Fix attempt (diag3, MEASURED)
Counting every R3-evictable entry in roomForLaterWork (with or without the reserve change, with or without the Metal
engine's cache): walks 65 Metal / 45 CG in both hide variants, but one deferral each: hide frame 1's first plan read
5.12 frames (frame 0's 2 pictures, 13 MiB, counted as room), keeps whole pictures, strips 1.12 f; its strip textures were
refused (MetalCompositor:694 / Compositor:773, R3), the retry planned in 3.12 f and landed. Reverted: refused part-way
breaks SCHEDULER rule 5 and the test's own bar. Open: why evicting those memos does not free their bytes in time
(retained elsewhere? FrameBakeStore:603's 13 MiB grant still in flight from frame 0?).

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

## Gotchas
- Build outside ~/Desktop; xcodebuild needs the sandbox off.
- VectorEraserUITests.testMode1PublishesLivePreviewFramesThroughoutTheGesture is the UI test that reaches the overlay path.

## Final runs (SIMLOCK_TIMING=1, both classes whole)
Debug: 71 run = 71 static, 69 passed, 2 skipped (hide test 98 / 62 walks). Release: 71 = 71, 68 passed, 2 skipped,
1 FAILED — the hide test, 269 walks on Metal (same mechanism: VectorRenderCache=6, CompositorMetalEngine=4, no mask).
So the whole class in Release reproduces the red without the full tier; the single test alone reads 73.

## Next step
Orchestrator's decision: fix the product (find why an evicted memo does not free its grant in time, then count memos in
roomForLaterWork) or accept band walks and change the test. The reproduction test is in repro-BakeStripWalkLogicTests.swift.
