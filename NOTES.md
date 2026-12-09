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

## 5. Live hypotheses / open problems
- Landing cost (CODE, not profiled): `RasterLayerTexture.write(in:)` → `settledCells()` twice; `versionWithTiles()`
  materializes each replaced cell whole (256 KiB copy + `Tile` classification) and re-homes **every** grid tile
  (`for tile in previous.tiles { tile.rehome(to: lease) }`, plus `tiles`' Set) — O(canvas tiles) a stroke.
  Fix idea: one shared home object per version (tiles point at it; re-home = one pointer swap), and/or materialize the
  replaced cells after the lift returns (they are only needed by the undo step). Profile first (Instruments or
  timestamps in RasterLandingBench), then fix, then re-run RASTERLAND A/B (main build exists).
- Eviction could use V3's `TileStore.putOnDisk` now that V3 is underneath.

## 6. Gotchas
- `tools/simlock.sh` with `SIMLOCK_TIMING=1` waits for every other session's job; a run can queue 15–30 min.
- `TEST_RUNNER_PAINTAPP_FILLBENCH=5` gives five FILLBENCH samples a run; one sample is noise (1.35 vs 1.62 s flipped).
- ab.sh reads the xctestrun at run time — a branch's Release build must exist before its first run.

## 7. Next step
Add timestamps around the two `settledCells()` and the rehome loop in a throwaway copy, run
`RasterLandingBench` in Release, then implement the fix with a logic test (re-home cost independent of canvas size:
e.g. count rehome calls per stroke at 1024² vs 4096²), mutation-check it, rebuild Release and run
`RUNS="main1 v5_1 main2 v5_2" ~/PaintWork/dec9-ab/ab.sh` (touch `GO`), then `python3 ~/PaintWork/dec9-ab/compare.py`.
