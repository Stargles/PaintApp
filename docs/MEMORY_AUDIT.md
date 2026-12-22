# Memory audit — every consumer, its bound, its spill (Dec 9, static, no builds)

TODO 10's rule (owner, Dec 9): nothing scales past O(k) with strokes, layers, cels or canvas size; RAM bound, disk spill, disk cap, graceful refusal.
Method: read AGENTS/TODO 10/VIEWPORT_RENDER §1/PERFORMANCE §13, §37, §38, then grep for caches, limits and stores. CODE = read from source at `52315f02`.
Figures are INFERRED (arithmetic), not measured. Picture = RGBA8 canvas bitmap: 5000² = 95 MiB, **16383² = 1,024 MiB**.
"Budget" = `MemoryBudget` (Engine/MemoryBudget.swift), one admission point, ~0.48 of the app limit (888 MiB on iPad 9, §37). It bounds *admitted* bytes only.
Not audited line by line (flag for the fix pass): Move/lasso internals beyond the cut/land peaks, Engine/Deform, Engine/Inbetween, 3D mesh/skin data, sound waveform data.

Key finding: **`TileStore` (the spill-to-disk tile tier) has one production user, `Scene3DPictures`.** V1/V2 built it and the readers, but layers, masks, the live pair, the
Metal pool and raster cels are still whole pictures, so canvas size is still O(area) in RAM. Everything below the first block is already bounded.

## A. Unbounded or bounded only by a count — fix these first

| # | Consumer (type, file:line) | Scales with | Bound today (how known) | Past the bound | 16k / 1M figure (INFERRED) | Fix shape |
|---|---|---|---|---|---|---|
| 1 | Raster cel pixels: `RasterLayerTexture` / `RasterSource` / `RasterPixelBuffer` (Engine/RasterResidency.swift:245, Cel.swift `raster`, `bakedImage`) | canvas area × raster cels | Budget: `RasterResidency` evicts LRU raster cels to its own storage; but `bytes <= budgetBytes` (:142) so ONE entry may hold the whole budget (TODO 10 "still unbounded") | evict whole cels; one cel > budget → `.budgetExceeded` | 1 cel = 1 GiB; 1,000 cels = 1 TB logical; one 16k cel alone exceeds iPad 9 budget (888 MiB) | V5 stores 256² tiles on eviction. V4/V7 still need to window the resident working picture |
| 2 | Raster Undo, V5 (`RasterTileEdit`, `RasterUndoCost`) | cells touched by a stroke, changed cells of shared versions, whole versions where nothing matches | Undo keeps five steps resident, older tiles spill | preserve existing art and refuse new raster edits if those tiles cannot spill | one changed 256² cell costs at most 512 KiB for the step (before and after). A full 16k working picture still costs 1 GiB | V4/V7 need to remove the contiguous working buffer used during edits |
| 3 | Vector stroke geometry: `VectorCanvas._elements` `[VectorElement]` → `VectorStroke.samples` `StrokeSamples` (VectorLayer.swift:1792, :29; StrokeSamples.swift:335) | stroke count × samples | **none**: arrays live whole in RAM for every cel of every layer; `VectorUndoCost` only prices undo | nothing (jetsam) | ~60 samples × (16 B point + 8 B per channel) ≈ 1.5–2 KB/stroke → 1M strokes ≈ 1.5–2 GB | chunk strokes per cel into page files (cold cels' element lists on disk, hot window in RAM); count-based refusal notice at a disk cap |
| 4 | Per-layer/per-cel records: `Layer.cels` `[Cel]` (Models/Layer.swift:276, Cel.swift:46), `keyframeMarks` (:178), `TransformTrack` channels, `InterpolationRecipe` | layers × cels × keys | **none** in RAM. Since Dec 21 (`tmp/dec19-structure`) a `Cel` is one copy-on-write record (Cel.swift), so a snapshot of `Layer.cels` holds one pointer per cel and shares every record it does not change | nothing | record ~1–3 KB/cel INFERRED → 1,000×1,000 cels ≈ 1–3 GB, ×(undo steps) | records on disk by page, resident window only; structural undo as deltas, not wholesale copies |
| 5 | Undo/redo steps: `UndoHistory` `Stack`s, `Step.action` (Models/UndoHistory.swift), `ElementStorage` (Engine/VectorElementsDelta.swift), `UndoPages` (Engine/UndoPages.swift) | history depth | **FIXED Dec 9 (`tmp/dec9-undomem`)**: no spill floor — every step's elements past the 5 newest go to shared 4 MiB page files (not a file per step), hunks included; a step's own record (closures, handles: 810 B MEASURED, `recordBytes` 1,024) cannot spill, so `recordLimitBytes` = budget/16 (read from the machine; ~56k one-stroke steps on iPad 9) drops the oldest, silently, as the disk limit does (owner, TODO 13: no undo-trimmed notice exists); disk total kept as the stacks change (was an O(n) walk per record) | oldest dropped past the disk limit or `recordLimitBytes` | MEASURED sim: charged undo 5,680 B flat at 1k/10k/100k steps; live steps 1k/5k/5k at a 5k limit (100k recorded), elements in memory 5/5/5; a press from disk 0.27 ms median, 0.6 ms max | done (option A, orchestrator Dec 9). **Option B, if the owner ever wants unlimited depth:** make stroke steps (vector, raster, erase, timing) data — canvas/layer/cel ids + the delta — whose closures are rebuilt on undo by looking the canvas up by id, so the record itself pages to disk; rewrites every stroke recorder |
| 6 | `StructureSnapshot` / layer-tree undo (Models/CanvasManager+LayerTree.swift, Cel.swift) | layers × cels × steps | **Shortening a drawing FIXED Dec 21 (`tmp/dec19-structure`)**: either edge is applied in one publication and writes only the drawings that move; Undo closures keep the snapshot without the two whole-scene source indexes. MEASURED sim Debug, 24 short drags (`CelCRUDCharacterizationTests`, `CEL-HISTORY`): 300 cels 3,408–4,134 B/edit (was 50,528, or 79,102 with baked art); 1,000 cels 7,480–10,073 B/edit (was 165,074 / 296,696); layer publications 24 (was 3,612 / 12,012) | nothing | still one pointer per cel per changed layer per step (8 B × cels) | delta steps for the remaining O(cels) array per step |
| 7 | Vector render memos: `VectorRenderCache` (Engine/VectorRenderCache.swift), `VectorCanvas` `cachedImage`, `reducedRender` (VectorLayer.swift:2238), kept patches `keptLimit = 16` (:2172) | canvas area × vector cels in working set | Budget + LRU (§37); a single 16k picture (1 GiB) exceeds the iPad 9 budget | refused/rebuilt by walk; `reducedRender` separate slot | 1 GiB each at 16k; kept patches 16 × region | leaf tiles per cel through `TileStore` (VIEWPORT_RENDER §2.3) |
| 8 | Flatten memo `PixelOps.RasterizeCache` (Services/PixelOps.swift:433,444) | canvas area (≤24 pics) | count 24 + budget entry | evict | up to 24 GiB logical at 16k, budget admits 0 | tile store is the memo (§1 table) |
| 9 | Live pair `LivePicture.bands` (Views/Canvas/LivePicture.swift), `StripedCompositor.assemble` (Engine/StripedComposite.swift:376), `Compositor.workingFrames` (Compositor.swift:731), `mergedDown` (:1451) | canvas area | budget-admitted; strips bound the walk not the output | refuse + notice | 2–5 GiB peak at 16k | composite visible tiles only |
| 10 | Metal: `ScratchTexturePool` (MetalCompositor.swift:146), `EffectPipelines` (MetalEffects.swift:59, `residentSizeLimit = 3`), r8 masks (:1080), `readBack` (:1233), `UploadCache` (:248) | canvas area | `CompositorBudget.textureBudgetBytes` = physical/16 (192 MiB iPad 9) | decline → CPU path / refusal | one 16k RGBA16F scratch ≈ 2 GiB INFERRED > cap → composite cannot run whole | per-tile+halo pool size, one size for every document |
| 11 | Masks `MaskResolver` (MaskResolver.swift:26,498,514) | canvas area × masks | 8 entries, budget/8 | evict | 16k R8 = 256 MiB each | coverage per tile+halo |
| 12 | Save/load: `ProjectStore` one PNG per raster/baked cel, `RasterBacking.decode` whole (Services/ProjectStore.swift:313,1378) ; `SaveSnapshot` (:322) | canvas area; cels | peak = a few pics in flight; snapshot MEASURED 0.7 MB/20 raster, 0.2 MB/300 vector (§13.6) | nothing | 1 GiB per cel encode/decode; manifest JSON `Data(contentsOf:)` whole (:251) ∝ cels+strokes | tiled package (§2.11); stream manifest |
| 13 | Fill session `MetalFillSession` (Engine/MetalFillEngine.swift), `FillWindow` | fill window pixels | `fillBudgetBytes` window; 38 B/px (§13.3) | scale<1 stair-step (TODO 3), notice | window capped, not O(canvas) | tile passes at full scale (§2.7) |
| 14 | Lasso Move cut/land: `cutRasterPiece`/`landRasterPiece` admit 4 pics (CanvasManager+LassoMove.swift:2419,2564), `rasterCuts` (+SpanningSelection.swift:208), vector `installLift` (VectorLayer.swift:2044) | canvas area (peak) ; selection size (piece, lifted elements) | budget admission; piece is `pieceRect`-sized | refusal notice | 4 GiB peak at 16k; lifted elements ∝ selected strokes | cut/land by tile under the piece; lifted elements share storage with row 3's pages |
| 15 | Thumbnails `ThumbnailTile` per cel (Models/Cel.swift:40), project thumb | cels | none seen on count; each a small UIImage, but made from a whole flatten | nothing | UNKNOWN size; if ~300 KB, 1,000 cels ≈ 300 MB | store thumbnails on disk beside the bake; resident window only |
| 16 | Baked frame decode `FrameBakeStore.decodeLevel` (Engine/FrameBakeStore.swift:516), `DecodedFrameRing` (CanvasManager.swift:3878) | canvas area × ring frames | ring byte budget max(96 MiB, budget/6); whole level per decode | evict | one decoded 16k frame 1 GiB (half level 256 MiB) > ring | decode only the window's 512² tiles (§2.9) |

## B. Bounded today (fixed upper bound, with a spill or refusal)

| Consumer (file:line) | Scales with | Bound (how known) | Past the bound |
|---|---|---|---|
| Raster undo patches `copiedPatch` (RasterLayerTexture.swift:958) | stroke window | window-sized; 5 resident, disk cap `min(4 GiB, 10% free, free−2 GiB)` (UndoHistory.swift:151–160) | spill, then drop oldest |
| Vector undo delta `VectorElementsDelta`, `ElementStorage` (§38) | edit size | priced by `VectorUndoCost`; ≥256 KiB spills to plist | spill; disk cap |
| Frame bake `BakeFile`/`FrameBakeStore`, `BakeQueue` (Engine/BakeDiskLimit.swift:20) | frames × area | disk: shared ledger `min(4 GiB,10% free)`, 2 GiB reserve (CODE) | limit 0 → draw from layers, no bake |
| `TileStore` (Engine/Tiles/TileStore.swift) | tiles | RAM = budget entries; disk = ledger limit | rebuildable tiles drop at the cap. Irreplaceable tiles stay in memory if the write fails. See D.4 |
| `Scene3DPictures` 256² tiles + `knownKeys` (Scene3DPictures.swift:119) | 3D renders | budget + disk limit; `knownKeysLimit = 256` | drop whole index |
| `BrushPreviewCache` (Engine/BrushPreview.swift:166) | brush edits | 8 MiB | LRU |
| Onion cache `residentBudgetBytes` (Views/OnionSkinSource.swift:932) | skins | 64 MiB, ≥2 entries | evict |
| `RasterLayerTexture` pools (:276, :567 `limit = 32`), `BrushTexture` (:890, 16) | count | 32 / 16 entries (size per entry ∝ area for raster pools — check) | evict |
| `VideoFrameReader` (`defaultReaderLimit = 4`), `SoundDecoder.read(into:)` (Engine/Media) | open files | 4 readers; sound is streamed in blocks (CODE) | n/a |
| `FilmHistory` (Models/Film/FilmHistory.swift:15) | film edits | 200 whole-film snapshots of "a few KB" | oldest dropped |
| `Scheduler.waiting` (Engine/Scheduling/Scheduler.swift:121) | submitted jobs | **keyed: a new job cancels the same key** (:108), so bounded by distinct keys — keys ∝ cels/tiles | see row 17 |
| Recordings: `FlightRecorder` ring (capacity 5000/90 s), `ActionRecorder` (:116), `LargeAllocationLedger` (4096 slots), `SceneRecording` (arrays capped, undo = kinds and bytes only) | constant | fixed caps (CODE) | overwrite |
| `CanvasManager.notice` (CanvasManager.swift:2337) | constant | one optional | replaced |
| Static UI caches `ColorWheelsEditor.cache` (Views/ColorWheelsEditor.swift:337) | constant-ish | dictionary, no cap seen | unverified |
| `MaskResolver` memo `memoLimit = 4096` (:324) | mask ops | entry count | clear |
| `ElementStorage`, `UndoHistory` `largestStepBytes` | step | = whole budget | refuse before the work starts |

## C. Further unbounded rows found while reading

| # | Consumer | Scales with | Bound | Fix shape |
|---|---|---|---|---|
| 17 | `Scheduler.waiting` / `tokens` dictionaries (Scheduler.swift:121) | distinct job keys ∝ cels (1,000 cels × bake/thumbnail/render keys) | keyed dedupe only; Pending closures capture inputs | cap per class; coalesce by cel range; closures hold ids, not pixels |
| 18 | `ColorWheelsEditor.cache` (:337) and other `private static var … [..]` dictionaries | UI use | no cap seen | audit each; cap by bytes |
| 19 | `Scene3D` mesh/skin/texture data (Engine3D/Core) | model size × scenes | none found in grep; not read in depth | per-scene residency by budget; refuse oversize import |
| 20 | `StrokeScratch` / live-stroke buffers while drawing | one stroke length, canvas window | window-bounded (§22 test `testAStrokeThatOutgrowsItsWindowStillCommitsExactly`) | none unless a single stroke runs unbounded: cap samples per stroke, split |

## D. Fix order (each gets a test that grows the input and asserts resident bytes stay flat)
1. Rows 1, 2, 7–11, 16: the tile programme (VIEWPORT_RENDER) — canvas size.
2. Rows 3, 6: stroke pages and structural undo deltas — stroke/history count (row 5 done Dec 9).
3. Row 4, 15, 17: cel/layer records and thumbnails on disk — layer/cel count.
4. Disk-full (V5). The tile store counts writes in flight. If the disk cannot take an irreplaceable tile,
   it stays in the memory budget. The next raster edit asks for a background retry and shows a storage notice
   while blocked. Save and history remain available. See VIEWPORT_RENDER §4 and `RasterTilesLogicTests`.
