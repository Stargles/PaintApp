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
- Rebased onto origin/main b202b1ba (V3 merged) — clean, pbxproj ids unique. A/B main side rebuilt: ~/PaintWork/PaintApp-dec9-base
  detached at b202b1ba + graft (diff in ~/PaintWork/dec9-ab/graft/graft.diff), Release built OK. Own sim UDID in ~/PaintWork/dec9-ab/udid
  (ab.sh still reads ~/PaintWork/dec9-v3-udid — point it at dec9-ab/udid). Release builds need `-destination id=$UDID` (generic
  compiles x86_64 and times out type-checking).
- Profiling: throwaway probes (uncommitted `landProbe`/`landTime` in RasterTiles.swift + RasterLayerTexture.swift, bench sweeping
  2048/5000/8192) → ~/PaintWork/dec9-v5-evidence/probe.sh, probe-run.log. Revert them (`git checkout -- <files>`) before the fix.
- FIX DESIGN (being implemented): `RasterTileHome` (final class, `lease` swapped under RasterTile.homes): a view tile points at a
  home, not a lease. The cel owns one home (`RasterLayerTexture.home`); invariant: every tile homed in it is a cell of `cellGrid`.
  Settle (versionWithTiles / version(replacing:)): materialize replaced cells, then `home.move(to: newLease)` — one swap, no grid pass.
  No home (init, foreign grid) → new home, per-tile rehome once. reset(toSource:) keeps the home only if `home.lease === source.lease`
  (the version it last moved into); versionWithTiles' existing-grid branch the same; settleTileGrid not taken → home = nil.
  Other homes (RasterSource.tileGrid, sharingCells, adopt) are per-version and never move. Test: count of per-tile moves
  (`RasterTile` static counter) is 0 for a landing at 1024² and 4096²; an older version's tiles stay its pixels after swaps; reset
  to an older version then paint keeps the redo version's pixels (mutation: no abandon in reset).

## 6. Gotchas
- `tools/simlock.sh` with `SIMLOCK_TIMING=1` waits for every other session's job; a run can queue 15–30 min.
- `TEST_RUNNER_PAINTAPP_FILLBENCH=5` gives five FILLBENCH samples a run; one sample is noise (1.35 vs 1.62 s flipped).
- ab.sh reads the xctestrun at run time — a branch's Release build must exist before its first run.

## 7. Next step
Add timestamps around the two `settledCells()` and the rehome loop in a throwaway copy, run
`RasterLandingBench` in Release, then implement the fix with a logic test (re-home cost independent of canvas size:
e.g. count rehome calls per stroke at 1024² vs 4096²), mutation-check it, rebuild Release and run
`RUNS="main1 v5_1 main2 v5_2" ~/PaintWork/dec9-ab/ab.sh` (touch `GO`), then `python3 ~/PaintWork/dec9-ab/compare.py`.
