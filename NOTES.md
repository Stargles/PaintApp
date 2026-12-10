# V5 hand-off notes (tmp/dec9-v5) — temporary, delete before merge

## 1. Goal and done-bar
TODO (32) V5, docs/VIEWPORT_RENDER.md "V5 as built": tiled raster cels. Done = raster undo step bytes ∝ damage; tiles'
resident bytes flat as canvas/strokes grow (owner's memory rule, Dec 9, test required); LongEditSession memory flat; every
tool and one-tap stack edit no slower than main (Release A/B, interleaved, ≥2 pairs, idle recorded); saved format
unchanged; tests mutation-checked; a cold-start UI test on the artist's path. Do not merge; report to the orchestrator.

## 2. State
- Branch `tmp/dec9-v5`, stacked on `tmp/dec9-v3` (V3 is merge-ready; V5 merges after it), worktree `~/PaintWork/PaintApp-dec9-v5`.
- **Everything done except one regression:** a raster stroke's landing is +0.35–0.49 ms at 5000² (PERFORMANCE §47).
  By the brief's rule a regression blocks the branch, so V5 is NOT merge-ready.
- Debug gate (36 logic classes + 10 raster UI classes, `~/PaintWork/dec9-v5-evidence/gate-*.txt`): 996 run = 996 static,
  the only red was the new UI test's ink threshold (fixed in a123c14a, then green alone). Thumbnail fix verified green.
- Release A/B evidence: `~/PaintWork/dec9-ab` (`ab.sh`, `fill.sh`, `compare.py` prints the tables and the two-pair rule).
  Main side = `~/PaintWork/PaintApp-dec9-base` (detached 52315f02 + uncommitted RasterLandingBench graft) with its Release
  build in `build/DerivedDataRelease` — reuse it for the re-run.
- Nothing running. Simulator: create your own (mine was deleted).

## 3. Decisions and why
- Stacked on V3, not main: both edit VectorLayer.swift/docs/pbxproj; V5 code merges clean, docs conflicted — resolved here.
- Hybrid stays (contiguous working buffer + lazy grids): every V2 reader unchanged. The buffer is the remaining
  canvas-sized holder (MEMORY_AUDIT row 1) — V4/V7's, stated in docs, not hidden.
- Flat-memory test counts `budget.entryBytes` (tile store + history entries on one budget, as the app) — not phys_footprint.

## 4. Dead ends
- `isInk` (<100) for the default brush on a raster layer: it lands mid-grey (110) → test uses "< 180".
- `VectorEraserUITests` is not a class (file holds ModePicker/Mode1/CuttingModes).

## 5. Live hypotheses / open problems (successor 2, Dec 9)
- Rebased onto origin/main b202b1ba (V3 merged). A/B main side: ~/PaintWork/PaintApp-dec9-base detached b202b1ba + graft
  (~/PaintWork/dec9-ab/graft/graft.diff), Release built. Own sim UDID: ~/PaintWork/dec9-ab/udid (ab.sh still reads
  ~/PaintWork/dec9-v3-udid — repoint). Release builds need `-destination id=$UDID` (generic compiles x86_64, type-check timeout).
- PROFILE (Release, throwaway probes, ~/PaintWork/dec9-v5-evidence/probe.diff + probe-run.log), per landing, 6 cells written:
  re-home all tiles 0.013/0.042/0.119 ms at 2048²/5000²/8192² (grows with canvas, small); storing replaced cells ≈1.1 ms
  (zeroed alloc+copy 0.52, Tile.content classify ~0.27 — the bulk of the regression).
- DONE: 6be3981d `RasterTileHome` (cel owns one, weak; one swap a landing; abandoned on clear / foreign grid);
  6c452590 uninitialized copy + memcmp-row classify; d186001a replaced tiles stored OFF THE LIFT (`RasterTile.keep` a
  never-moving home of the old picture, `RasterResidency.storeLater` answer job, `unstored` flushed at the next settle).
  Bench after 6c452590 only: main 2.49/2.53 ms, V5 2.93 (other V5 run void, 0 % idle) → still slower → d186001a.
  Debug: 99 = 99 static green (RasterTiles/RasterResidency/TileContent/CanvasPlane/EraserOffMain). Mutants M1–M4 red
  (mut2.status); M1b/M2b re-run on d186001a in progress.
- ffb105d5 test: replaced tiles stored by the scheduler (expectation). c0032c88 docs (VIEWPORT_RENDER, TODO). Mutants M1b, M2b,
  M3, M4 red. Bench-only pairs (noisy, p90 7–18 ms): main 5.19/3.26, V5 3.53/4.34 — inconclusive; full A/B decides.
- Debug gate: 1005 run / 1006 static, 6 red: 5 LiquifyRasterUITests "signal kill" + 1 missing = my timed A/B v5_1 ran on the
  SAME sim at once (simlock lets a waiter go ahead after 30 min) — both void; MemoryBudget allocator-address PREMISE (no
  raster code in it). RUNNING: after.sh waits for ab.sh DONE, re-runs v5_1, then LiquifyRasterUITests + that test → regate.log.
- A/B so far: main1 bench 2.29 ms (ab-main1.log). PERFORMANCE §47.1 still to write (profile + A/B table). Then delete NOTES, push.

## 6. Gotchas
- `tools/simlock.sh` with `SIMLOCK_TIMING=1` waits for every other session's job; a run can queue 15–30 min.
- `TEST_RUNNER_PAINTAPP_FILLBENCH=5` gives five FILLBENCH samples a run; one sample is noise (1.35 vs 1.62 s flipped).
- ab.sh reads the xctestrun at run time — a branch's Release build must exist before its first run.

## 7. Next step
Add timestamps around the two `settledCells()` and the rehome loop in a throwaway copy, run
`RasterLandingBench` in Release, then implement the fix with a logic test (re-home cost independent of canvas size:
e.g. count rehome calls per stroke at 1024² vs 4096²), mutation-check it, rebuild Release and run
`RUNS="main1 v5_1 main2 v5_2" ~/PaintWork/dec9-ab/ab.sh` (touch `GO`), then `python3 ~/PaintWork/dec9-ab/compare.py`.
