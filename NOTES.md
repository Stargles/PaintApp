# NOTES — tmp/nov29-mem (TODO 9(h), memory popups) — temporary, delete before merge

## 1. Goal and done-bar
Owner: memory popups "constantly keep popping up"; rulings Nov 29: identify the 2–3 popups; a direct canvas
action outranks everything; undo ~5 steps in memory, rest on disk, oldest deleted if disk dangerously high;
nothing unbounded in memory without spilling. Done: logic tests mutation-tested; cold-start XCUITest of a
long 5000² session (no memory notice, Undo past memory restores right pixels); fast tier Debug green and
reconciled; playcheck GREEN with app peak vs main; UI classes touched run alone; pbxproj dup check.
**Added by the coordinator (owner update, not started):** (1) A/B the long session on `eb58e751` (S3b, pre-S4,
detached worktree) vs origin/main: notices raised, grants refused per class (any refused R1 = failure),
app footprint every N edits — did S4 regress it? (2) Leak check: do footprint and budget-held return to
baseline after idle and after the undo history is cleared? Name anything that only grows. (3) Make the long
session part of the install gate (playcheck or a sibling run by tools/playcheck.sh) that FAILS on any memory
notice, any refused R1, or footprint growth across repeated cycles. Fix the cause before the gate.

## 2. State
- Worktree `~/PaintWork/PaintApp-nov29-mem`, branch `tmp/nov29-mem` (base b06ac9e7). Head: see `git log -1`.
- Simulator: own iPad 9, UDID in `.../scratchpad/udid` = `3C041690-F756-493D-AAE6-BF0123AA4CCA` (delete at end).
- A second worktree `~/PaintWork/PaintApp-nov29-mem-base` on `tmp/nov29-mem-base` = b06ac9e7 + the three
  test/census commits only (for A/B against main). Delete both when done.
- Evidence: `~/PaintWork/nov29-mem-evidence/` (base-*.log = main, fix-*.log = this branch, logic*.log, mut*.log,
  fast-debug.log). A fast tier Debug run was started at the end of the session — read its xcresult.
- Not run yet: playcheck, Release (orchestrator), A/B on eb58e751, leak check, gate.

## 3. Findings and decisions (why)
- **Popups identified (MEASURED, base = main, LongEditSessionMemoryUITests, 60 edits on OwnersScene):**
  `workNeedsMoreMemory` x7 — signalled by `PixelOps.swift:656` (rasterizeUncached `drawImage` refused,
  refusals at PixelOps:621/R2); `outOfMemoryToDraw` x3 — `VectorLayer.swift:7527` (renderLocalContent
  refused, VectorLayer:7524/R2 and LayerPicture:91/R3). Undo held ≤1 MiB of 888. Budget sat at 801/888 held
  (VectorRenderCache 502, DecodedFrameRing 143, flatten memos, fill engine, onion). The third popup on the
  device is likely `undoHistoryTrimmed` (system warning trims undo; once per document) — not reproduced on sim.
- **Owner's undo theory:** refuted for his vector scene (undo ≤1 MiB); TRUE for raster layers in mechanism:
  every raster step priced its RasterSource patches (up to 2×95 MiB a 5000² fill) into a `.never` UndoHistory
  entry although RasterResidency already counts those bytes and can write them to disk — a phantom double
  charge that starves R2/R3 and gets evicted by R1 (dropping history).
- **Fix 1 (commit "MemoryPressure: a background refusal…"):** `MemoryPressure.signal` delivers a refusal
  only when `JobClass.current == .answer`; R2/R3 refusals are tallied (census `signalledBy:`) but neither trim
  caches nor raise notices (SCHEDULER_DESIGN §3: R2/R3 wait and retry; only R1 refusals notify).
  After: 60 edits, **0 memory notices**, 0 R1 refusals, all fills whole, 56 undos restore the right pixels.
- **Fix 2 (undo bound):** `UndoHistory.Action.spillables` (`UndoSpillable`; `RasterSource` conforms via
  `releaseResidentPixels` = existing RasterBacking LZ4 store, no second store). `cost` = closure-held bytes
  only. Pictures are one uncharged entry per step (`UndoHistory.picturesName`); `restatePictures` states the
  newest `residentSteps = 5` per stack `.soon(rank)`, older `.unlikely`; `MemoryBudget.entry(spill:)` +
  `spiller` (R3 scheduler job) writes `.unlikely` spillable entries — the manager decides, the feature
  states facts. Disk cap `UndoHistory.spillLimit(freeBytes:)` = min(4 GiB, free/10, free−2 GiB); past it
  the oldest steps drop (`undoHistoryTrimmed` once). `RasterUndoCost.bytes` → `kept(from:to:)`;
  `VectorUndoCost.kept`; `CanvasManager.approximateSourceCost` deleted.
- **Undo latency MEASURED (Mac iPad 9 sim):** whole 5000² version from memory 0 ms, from disk 133–135 ms
  (4 samples). iPad 9 ESTIMATE ×1.5–6 (PERFORMANCE §10.2 scaling) → ~200–800 ms. Not instant → keep 5.
- **Vector steps are NOT spilled** (element arrays need a codec; VectorCanvasData JSON + brush table is the
  only one). Measured small (≤1 MiB / 60 edits), but O(steps × cel elements) — an unbounded consumer, listed.
- Other unbounded/uncapped consumers seen: `RasterResidency` entry is `.now/.never` and can hold up to the
  whole budget (manager cannot evict it); vector kept-pixel patches up to one picture per cel canvas.
- Fill-border photo: stair-steps come from `FillWindow.fitting` scale < 1 when the fill window exceeds
  `MetalFillEngine.workingPixelBudget` (fixed by CompositorBudget, not by free memory) — not a refusal; the
  notice in the photo is coincident. Own bug (likely with queue item 3).

## 4. Dead ends
- A raster variant of the long session fails at box 1 ("box 1's strokes are drawn") **on main too**
  (base-raster.log): after an adjustable raster fill at 5000², `saveFailed` is raised (settleInteractiveState
  false) and the next strokes are lost; on main also R1 refusals (VectorLayer:7524/R1, PixelOps:621/R1).
  Removed the variant; a separate bug to file.

## 5. Live hypotheses
- Owner's "degraded functions": background refusals keep the bake from finishing while editing
  (FrameBakeStore:301/R3 refusals climb ~4/box) and R1 refusals do happen on main in the raster run.
  The budget is ~90% held by on-screen pictures + decoded-frame ring; S4's "evicted memos still held by a base
  slot" (design S4 note) likely makes evictions free nothing. Compare eb58e751 for this.

## 6. Gotchas
- `readField` returns `?(<label>)` for a missing field — assert presence (test does).
- `RasterSource.releaseResidentPixels` outside `ProjectStore.serializingPackageMutation` only queues the
  checkpoint and returns false; `spill()` treats `isCheckpointing` as success. Tests run the spiller inside
  `serializingPackageMutation`.
- In `restatePictures`, `setNextUse` must come before `update(bytes:)` or the re-charged entry spills at once.
- Census fields added: `notices:` (canvas.host), `heldBy:`, `refusedBy:`, `signalledBy:` (budget field).

## 7. Next step
Read the fast tier xcresult (`xcrun xcresulttool get test-results summary --path "$(ls -dt
build/DerivedData/Logs/Test/*.xcresult | head -1)"`; static count: `grep -h "func test" ` over the 269
selected suites). Then `tools/playcheck.sh 3C041690-F756-493D-AAE6-BF0123AA4CCA`, then the coordinator's
(1)–(3): `git worktree add --detach ~/PaintWork/PaintApp-s3b eb58e751` and cherry-pick the census + test
commits (ea6c3c63, ddebaa95 on tmp/nov29-mem-base are the clean ones; drop the raster variant).
