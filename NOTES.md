# V5 hand-off notes (tmp/dec7-v5) — temporary, delete before merge

## 1. Goal and done-bar
TODO (32) V5, docs/VIEWPORT_RENDER.md: tiled raster cels — sparse 256² tiles, per-tile copy-on-write and spill through V1's
`TileStore` (`.irreplaceable`), scratch commit as a tile blit, undo of replaced tiles (TODO 6), `bakedImage` as tiles. Change
where a source is made, never a reader. Done: raster undo step bytes ∝ damage; LongEditSession memory flat; one-tap stack
edits and strokes no slower than main (Release A/B, interleaved pairs, ≥2 a side, each run ≥20 % idle); saved format unchanged.
Do not merge (orchestrator merges, after V3). Report via SendMessage to the orchestrator with `BRANCH: tmp/dec7-v5`.

## 2. State
- Worktree `~/PaintWork/PaintApp-dec7-v5`, branch `tmp/dec7-v5`, tip 82ce0648 (this file is the next commit), base 1bea6a8b.
- Debug gate DONE (gate.sh / gate.log in `~/PaintWork/dec7-v5-evidence`): 35 classes, 855 executed = 855 static, 3 failures.
  FillMend `testALineInsideTheFrame…` and LongEditSession `testMoveAndFill…NearlyFull…` were environmental (0 % idle):
  both pass isolated. `RasterResidencyLogicTests.testThumbnailOfANativeBackedCelLeavesNothingCanvasSizedResident` was real.
  It is fixed in 90f5560b + 82ce0648 but **not yet re-run** (the orchestrator held the simulator).
- Mutations: batch A (M1, M2, M3, M5), batch B (M8, M10) and batch C (M4, M9) each went red on their target tests. M6 did
  nothing, so its line was deleted (a5cfc6db). The thumbnail test going red before the fix is its own check.
- Static checks clean: pbxproj dup-id `[]`, `plutil -lint` OK, `tools/check-scheduling-seam.py` clean.
- Docs done: "V5 as built" in VIEWPORT_RENDER.md; TODO (32) State; TODO 6's size half rewritten (latency half stays open).
- Nothing running. Simulator `dec7-v5` 66658DDB-B942-4609-8F9D-A5FC14FBD5EC is **shut down** — boot it only on the orchestrator's go-ahead.
- A/B base worktree `~/PaintWork/PaintApp-dec7-v5-base` (detached at origin/main 8dda5e64, uncommitted: RasterLandingBench.swift
  copied in + pbxproj entries). No build products there yet.

## 3. Decisions and why
- Hybrid: the contiguous buffer stays the resident working form (all V2 readers zero-copy, unchanged); tiles are views into
  an immutable lease or keys in the residency's `TileStore`. Tiles-only would have rewritten every reader.
- Grids are lazy (`versionWithTiles()`), so scratch windows and untouched cels never pay.
- Eviction uses `put(…, nextUse: .unlikely)`, not V3's `TileStore.putOnDisk`, to keep TileStore untouched (V3 owns it).
- Separate `PaintRasterTiles-` temp dir, no `launchCleanup` call (that would wait on the save queue from main).
- `RasterUndoCost` moved out of VectorLayer.swift into RasterTiles.swift — the **only** VectorLayer.swift edits are the
  deletion (~line 1519) and `VectorUndoCost.kept` typing (~1552); tell the orchestrator (V3 edits that file).
- Tiles-only thumbnail = transient assemble, parity with the native-backed decode path, not tile-by-tile drawing (seams).

## 4. Dead ends
- Expecting the picture-let-go test's evicted tiles to stay resident: `.unlikely` spills synchronously → asserts disk write 1.
- Solid-colour undo-from-disk test read 0 bytes: one-colour tiles are directory entries → gradient base instead.
- 4096² in a Debug test is too slow → 2048².
- First thumbnail fix without `autoreleasepool` still left 524,288 B resident (triage.log).

## 5. Live hypotheses / open problems
- The `autoreleasepool` is believed to be what releases the transient UIImage (RasterBacking.thumbnail does the same). Unproven.
- Assembly after `giveUpPicture` is a full memcpy of painted tiles: undo of a fill at 5000² may be tens of ms slower (INFERRED).
- Residency checkpoint reservation still sized for whole LZ4 checkpoints; lasso Move pricing (V7) and CanvasResize raster
  arm untouched; no raster LongEditSession variant exists (TODO 3b).
- Branch-only Debug bench (sim, idle not recorded): RASTERLAND median 26.16 ms, p90 31.60, max 32.49; pixelBytes 200,000,000.

## 6. Gotchas
- Use separate `-derivedDataPath` for Debug (`build/DerivedData`) and Release (`build/DerivedDataRelease`) in one worktree.
- BSD `sed` has no `\|` in basic regexes. A large xcodebuild log fills the disk; delete mut logs after reading.
- Release builds queue behind one shared slot (`/tmp/paintapp-buildlock`); check the holder is alive before waiting long.
- Undo bytes: branch MEASURED by tests (a stroke in one cell = 2 tiles = 512 KiB at any canvas size); main INFERRED from the
  patch rects (a whole-cel fill step 190.7 MB at 5000², TODO 6).

## 7. Next step (only after the orchestrator says the Mac is free)
```bash
xcrun simctl boot 66658DDB-B942-4609-8F9D-A5FC14FBD5EC
cd ~/PaintWork/PaintApp-dec7-v5 && U=66658DDB-B942-4609-8F9D-A5FC14FBD5EC
tools/buildlock.sh xcodebuild build-for-testing -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Debug -destination "platform=iOS Simulator,id=$U" -derivedDataPath build/DerivedData
tools/simlock.sh xcodebuild test-without-building -project PaintSoftware.xcodeproj -scheme PaintSoftware -destination "platform=iOS Simulator,id=$U" -only-testing:PaintSoftwareUITests/RasterResidencyLogicTests/testThumbnailOfANativeBackedCelLeavesNothingCanvasSizedResident -parallel-testing-enabled NO -derivedDataPath build/DerivedData
```
Then the Release A/B — build each side once (W = `~/PaintWork/PaintApp-dec7-v5-base` for main, `~/PaintWork/PaintApp-dec7-v5` for branch):
```bash
cd $W && tools/buildlock.sh xcodebuild build-for-testing -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Release -destination "platform=iOS Simulator,id=$U" -derivedDataPath build/DerivedDataRelease ONLY_ACTIVE_ARCH=YES
# per run (alternate main, branch, main, branch; `top -l 2 -n 0 | grep "CPU usage"` first, ≥20 % idle, record it):
cd $W && tools/simlock.sh xcodebuild test-without-building -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Release -destination "platform=iOS Simulator,id=$U" -only-testing:PaintSoftwareUITests/HideSceneUITests -only-testing:PaintSoftwareUITests/RasterLandingBench -only-testing:PaintSoftwareUITests/LongEditSessionMemoryUITests -parallel-testing-enabled NO -derivedDataPath build/DerivedDataRelease > ~/PaintWork/dec7-v5-evidence/ab-<side>-<n>.log 2>&1
grep -hE "HIDESCENE|RASTERLAND|LONGEDIT|PRESSURE" ~/PaintWork/dec7-v5-evidence/ab-*.log
```
Then PERFORMANCE.md §43 (MEASURED/INFERRED + idle %), `graphify update .` + commit report, delete this file (commit),
`git rebase origin/main`, delete the base worktree, sim and evidence, report (BRANCH line), archive self.
