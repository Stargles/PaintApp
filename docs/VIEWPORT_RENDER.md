# VIEWPORT_RENDER — render what the screen shows, for canvases up to 16k

Status: **design (2026-12-06); owner answers in §6; V1 (the tile store, `Engine/Tiles/`), V2 (`PictureSource`, every reader asks for a rect at a level), V3 (vector leaf tiles) and V5 (tiled raster cels) are built — see "V1, V2 and V3 as built" and "V5 as built" under §4.** TODO.md item **(32)**.
Implementation waits for TODO 190's merge and a green timed sweep (AGENTS.md bar 7). Figures are labelled
MEASURED (with where), CODE (read off the source at `aae8f869`) or INFERRED (arithmetic). "Picture" = one canvas-sized
RGBA8 bitmap: 95.4 MiB at 5000², 137 MiB at 6000², 256 MiB at 8192², **1,024 MiB at 16383²**.

## 0. The ask, and the one-paragraph answer

Owner, Dec 3 (first raised Nov 29): render only what the viewport shows, so memory stops growing with canvas size
and canvases reach about 16k, staying real time. His idea, since compositing every layer live may be impossible:
**keep the whole render on disk and pull only the part in the viewport into memory as the view moves.**

**Answer: yes, and his idea is the right shape — extended from frames to layers.** Today the screen already only
ever *receives* window-sized surfaces (`WindowSurfaceView`, `BakedFrameWindow`, since `d72eb69f`), and baked
frames already live on disk in 512² LZ4 tiles at two levels (`BakeFile`, S2). What still grows with the canvas is
everything the app keeps *behind* the window: every layer's picture, the live pair's halves, the whole-level frame
decode, masks, the Metal scratch textures, raster cels and their copy-on-write copies. The design replaces each
of those with **tiles in a pyramid** (the picture at full size, half, quarter … down to the screen) held in **one
tile store** — memory for what the window shows, disk for the rest, re-walk only when neither has it. Then:

- memory is O(screen × layers in the working set), not O(canvas) — about **20–63 MiB a picture at any canvas size**
  on an iPad 9 (INFERRED, §2.2), against 95 MiB at 5000² and 1 GiB at 16k today;
- a one-tap stack edit (hide, opacity, blend, effect on/off) composites only the **visible tiles at the screen's
  level of detail** from leaf tiles already rendered — at fit zoom on the owner's 5000² scene a quarter of the
  pixels it composites today, and no vector walk at all (§2.5) — which is what TODO 190's remaining seconds are;
- memory stops setting the canvas ceiling. **What sets it then is the saved coordinate format (16383, §2.12),
  disk, and the dab count of strokes drawn zoomed out** — not RAM.

This is large (≈ 9 worker steps, §4), touches every reader of a canvas-sized picture, and is worth it only if the
owner wants canvases above ~6000 or wants the 5000² edit costs gone for good (§5, §6 Q1). It is **S6 rescoped**,
not a second programme beside it (§3).

---

## 1. Where memory and time go today (CODE, `aae8f869`)

Every owner of a canvas-sized buffer, and what it becomes. "Pic" = one picture at the canvas size.

| Owner | Symbol (file) | Size, count, lifetime | Under viewport rendering |
|---|---|---|---|
| Vector layer picture | `VectorCanvas` memo as `LayerPicture` (`Engine/LayerPicture.swift`, `VectorLayer.swift` `cachedImage`), registry `VectorRenderCache` | 1 pic **per vector cel** memoized, BGRA8; `.cache`/`.shown`; repaired in place (`commitInPlace`, `PixelPatch`) | **Leaf tiles** per cel revision, per level, rendered per tile (§2.3); memory for the visible ones, disk for the rest |
| Reduced vector render | `VectorCanvas.reducedRender` (`VectorLayer.swift:2238`) | below-native pic for thumbnails and the reduced pair | a coarse pyramid level — deleted as a separate slot |
| Flatten memo | `PixelOps.RasterizeCache`, `RasterizeKey` (`Services/PixelOps.swift:394,442`) | ≤ 24 pics, `.unlikely`; a vector cel hands its memo through | the tile store *is* the memo; `RasterizeKey` → `TileKey` (§2.1) |
| Raster cel | `RasterSurface` over `RasterPixelBuffer` (`Engine/RasterResidency.swift:245`), `RasterSource` versions (`RasterSource.swift`), `RasterLayerTexture` | 1 pic RGBA8 **per resident raster cel**, plus a **whole-canvas copy** when an edit meets a read lease (`preparedForWrite`); `cel.bakedImage` a second pic | **Tiled raster cel**: only painted tiles exist (sparse), copy-on-write per tile, spilled per tile (§2.4) |
| Live pair | `LivePicture.bands` (`Views/Canvas/LivePicture.swift`), `SandwichRecipe`/`LivePairCut`, budget entry `"LivePair"` (`CanvasView.swift:1625`) | 2–3 pics (below, host, above), more bands in a transform edit; `.now` | the same cut, **composited for visible tiles at the display level** (§2.5) |
| Whole-frame composite output | `StripedCompositor.assemble` (`Engine/StripedComposite.swift:376`), `Compositor.composite`'s `workingFrames` (0–5 pics, `Compositor.swift:731,784`), `mergedDown` (5 pics, `:1451`) | strips bound the *walk*, the output is still one pic | output **is tiles**; no assembled frame except export (§2.9) |
| Metal engine | `ScratchTexturePool` (`MetalCompositor.swift:146`), `EffectPipelines` intermediates (`MetalEffects.swift:59`), r8 mask textures (`:1080`), `readBack` (`:1233`), `UploadCache` (`:248`) | per canvas size; admitted against `CompositorBudget.textureBudgetBytes` (physicalMemory/16, 192 MiB on the iPad 9) | per **tile + halo** size: one pool size for every document |
| Masks | `MaskResolver` `ResolvedMask` (R8, `MaskResolver.swift:26`), `makeMaskImage` (2 B/px, `:66`), cache `CacheKey` (`:456`), 8 entries, textureBudget/8 | 1–3 B/px of the canvas per mask | coverage **per tile + halo**, resolved from source tiles |
| Effect backdrop | `.ink` input re-walk into a paper-free accumulator (`Models/Effect.swift:262`; EFFECT_BACKDROP §3) | +1 pic during a graded composite | per tile, the same re-walk over the tile + halo (a strip already does exactly this, RENDER §3.8) |
| Bake | `FrameBaker`, `FrameBakeStore`, `BakeFile` (v2: full + half, 512² LZ4 tiles) | encode streams tiles (small); but **`decodeLevel` decodes a whole level** (`FrameBakeStore.swift:516`) | read **only the window's tiles** of the level the screen wants; more levels (§2.9) |
| Decoded ring | `DecodedFrameRing`, `frameRingByteBudget` = max(96 MiB, budget/6) ≈ 148 MiB | whole levels: 6 half frames at 5000², ~0 at 16k | ring of **visible-tile sets**: bytes per frame ≈ the screen, any canvas |
| Under-picture | `CanvasView` `underPicture`, 1024-px side (`CanvasView.swift:3039`) | one reduced whole frame | the pyramid's coarse level — deleted as a separate picture |
| Undo | `UndoHistory` (5 resident steps, older spill, `UndoSpillable`); raster stroke undo is a window patch (`copiedPatch`, `RasterLayerTexture.swift:958`), but **`replacingPatch` makes a whole-canvas copy** (`:973` → `makeCopy`); fill/Move/clear keep whole-cel `RasterSource` versions | up to 1 pic per raster step (TODO 6: 190.7 MB at 5000²) | a step holds **the tiles it replaced** (TODO 6 done by construction) |
| Fill | `FillWindow` (region-bounded, `Engine/FillWindow.swift`), `MetalFillEngine` buffers, reference RGBA (`CanvasManager+Fill.swift:1722`) | already O(region); **scale < 1** once the window passes `workingPixelBudget` → TODO 3's stair-steps | reference read from tiles; a region past the budget is filled **in tile passes at full scale**, never shrunk (§2.7) |
| Lasso Move | `cutRasterPiece` / `landRasterPiece` admit 4 pics per raster layer (`CanvasManager+LassoMove.swift:2419,2564`); spanning transfer 3 pics (`+SpanningSelection.swift:177`) | canvas-sized peaks; the piece itself is `pieceRect`-sized | cut and land touch **only the tiles under the piece** |
| Warp / Liquify / Puppet | `WarpMap` (sparse 512² RG32F tiles), `LiquifyLive` (screen-bounded), `WarpThroughMap` (source + destination rects) | already region- or screen-bounded | unchanged in shape; reads source tiles instead of a pic |
| Window surfaces | `WindowSurfaceView` (2 IOSurfaces a view, 13.3 MiB each at 2160×1620), `CanvasPictureView.redraw`, `CanvasInk` `LevelTiles` (256² level tiles for live ink, `CanvasFilter.swift:158`) | window-sized; one per host, halves, bake, onion | unchanged — the screen side is already done; they read tiles |
| Save / load | `ProjectStore`: **one whole-canvas PNG per raster/baked cel** (`ProjectPackageLayout`), `RasterBacking.decode` whole | a pic per cel on encode/decode | **tiled cels in the package** (format change + one-shot repair, §2.11) |
| Thumbnails | `ThumbnailTile` per cel, project thumbnail `.fitting(320²)` | small, but made from a whole flatten | read from the coarsest level |

**Budgets.** Two knobs on different signals: `MemoryBudget` (0.48 of `os_proc_available_memory` + footprint ≈ 888 MiB
on the iPad 9) and `CompositorBudget.textureBudgetBytes` (physicalMemory/16, 64–768 MiB). And the canvas cap is a third
fit of its own: `CanvasManager.maxCanvasExtent` = graded working set `42.25 B/px − 288.6 MiB` at 0.63 of the device
budget, clamped to `formatExtentCeiling` 16383 (6000 on the iPad 9, PERFORMANCE §22.2). `16_383` is also hard-coded in
`MetalFillEngine.swift:178` and `CanvasManager+Fill.swift:1461`. Under this design `textureBudgetBytes` stops being a
canvas-scale knob (everything is tile-sized) and `maxCanvasExtent`'s memory fit goes (§2.12).

**Time.** The dominant cost of an edit at 5000² is not the blend, it is **walking vector cels**: 3.15 µs a dab on the
iPad 9 (MEASURED, PERFORMANCE §11.2), a 4,142-stroke Test1 layer 3.0–3.9 s on the simulator (MEASURED, TODO 190
worker run7); then ~1 s of striped composite of a whole frame (MEASURED, same). TODO 190's branch removes the *repeat*
walks (`VectorRenderCache.pinning`) and the stale ones (`LivePairRebuild.isStale`); what is left is one walk of each leaf
evicted at rest plus the whole-frame composite (its NOTES §7) — both canvas-sized, both what tiles remove.

**The §3.8 trap, generalised.** `PixelOps.RasterizeKey`, `MaskResolver.CacheKey` and `MetalCompositor.UploadCache.Key`
were keyed on the buffer's *size*, so two equal-sized windows of different content collided (one band repeated down the
canvas). All three now carry `StripWindow{frameSize, origin}` — whose `origin.x` is "always 0". A tile has a non-zero
x and many equal sizes, so **every memo a tile touches is keyed by `TileKey` (§2.1), which names the tile's position
and level, never its size**, and the three keys above are replaced by it rather than widened again. A logic test per
memo composites two different tiles of equal size and asserts different pixels (the §3.8 pin, generalised).

**Why S3b declined tiling, and what changed.** SCHEDULER_DESIGN §3.1: *"Not chosen: tiling the in-memory picture (seams
under fractional scaling; every reader rewritten)."* Both costs are real and are paid here deliberately: seams are
avoided by assembling a window's tiles before the one resample (§2.2), and the reader rewrite is a step of its own
behind an adapter that changes nothing first (§4 V2). What changed is the ask: at 16k a picture is 1 GiB and no number
of in-place repairs makes three of them fit in 888 MiB.

---

## 2. The design

### 2.1 One tile store

`Engine/Tiles/` — headless, Foundation + Compression only, the scheduling seam's rules (no Dispatch/UIKit).

- **Tile**: 256² RGBA8 premultiplied (256 KiB), one layout for every producer (the BGRA/RGBA split of today's three
  layouts is resolved once, at the tile, with the parity suite's byte-for-byte premise kept). 256, not the bake's 512:
  a quarter the overfetch at a window's edge, damage and undo priced four times finer, sparse layers emptier (§2.2).
- **`TileKey`** = (content identity, level, column, row). Content identity is a *content* key, never an object
  identity: a vector cel's `LayerContentVersion` (already carries `DerivedCelContent.identity`, the effect resolved,
  the pose), a raster cel's tile revision, a composite's `FrameBakeKey`-style digest of what it composited. The
  hand-written canonical encoder `FrameBakeKey` uses (no `default:`, a discriminator per case) is reused, because a
  missing field is the wrong picture served with no error (RENDER §3.5).
- **Pyramid**: level 0 is full size; level ℓ is box-filtered 2×2 from ℓ−1 (the bake's half level is `vImageScale`,
  RENDER S2 — one resampler, one filter for both). Levels stop at the first level no larger than the screen. A whole
  pyramid is 4/3 of level 0 (INFERRED).
- **Tiers**: resident (admitted by `MemoryBudget` as entries with `NextUse`/`ComesBack`, S4) → **disk** (LZ4 per tile,
  `BakeFile`'s codec generalised to a tile side parameter: one codec, two sides) → **rebuild** (re-walk or re-composite).
  This is SCHEDULER_DESIGN §3's `PictureStore` — designed in S4, never built — built tiled and viewport-addressed.
- **Empty tiles are not stored** (a flag in the directory). A sparse 16k idea board costs what is drawn on it.
  **Single-colour tiles too** (owner, Dec 6: *"most of it is probably going to be just white"*): a tile whose pixels
  are all one colour is a directory entry holding that colour — no file, no decode, and the compositor fills it
  instead of reading it. The same for baked frames (paper white). V0 counts how many tiles of the owner's scenes qualify.
- **Disk**: the existing one disk limit (`BakeDiskLimit`: min(4 GiB, 10 % of free), 2 GiB kept free), shared by bakes,
  spilled leaf tiles and undo — TODO 9 (d)'s one number. Rebuildable tiles in Caches; raster-cel and undo tiles (no
  rebuild) in the session folder, never evicted, only spilled.

### 2.2 What the screen reads, and its budget

The window draw (`CanvasPictureView.redraw`, `BakedFrameWindow`) asks a **`PictureSource`**: *draw canvas rect R at
level ℓ into this buffer*. ℓ is the coarsest level whose pixel is no bigger than a screen pixel (S2's `displayLevel`
rule and its 1.0/1.25 hysteresis, generalised from {full, half} to n levels). The visible rect at ℓ is between 1× and
4× the screen's pixels. The screen size is read from the machine (the window's pixel size), never assumed.

**No seams in the resample.** A tile is never resampled on its own. The window's tiles at ℓ, plus a 1-px border, are first copied into
one contiguous level buffer, then `CanvasFilter` resamples once — the same single resample as today, so an edge between
two tiles is drawn exactly as a pixel pair inside one picture. (Tiles resampled one by one is what the S3b rejection
was about.) Cost: one copy of ≤ 4 screens of bytes; CanvasFilter already strips its work (`stripSourcePixels`).

**Budget per picture, any canvas** (INFERRED, iPad 9 window 2160×1620 = 13.3 MiB): 20 MiB when the zoom sits on a
level, 63 MiB at the worst zoom between two levels (256² tiles incl. overfetch; 30/80 with 512²). At fit zoom on 5000²
the level is the half (2500²): **24 MiB a picture against 95**. At fit on 8192² or 16383² it is a 2048² level:
**16 MiB a picture against 256 MiB / 1 GiB**.

**What is drawn while a tile is missing (pan, zoom, a new region).** Always something: the next coarser level that
*is* resident, upsampled (the pyramid's whole point). The coarsest level of the shown frame — ≤ one screen's bytes,
`.now` — is never evicted, so a revealed edge is never blank; it replaces the 1024-px `underPicture` and its separate
settle path. Sharp tiles arrive as R1 for the visible ones (≤ 4 screens of tiles: disk read + LZ4 decode ≈ 1.5 ms per
8 MiB of cel art, MEASURED iPad 9, PERFORMANCE §10.2 → ~10–40 ms on one core, INFERRED) and swap in as **one set**
(rule 10: the window goes up whole at its new level or not at all; a set that is still coming keeps the coarse level
up). Predictions (R2, from free room only): the ring of tiles one screen beyond each edge at ℓ, and ℓ−1 under the
centre while a pinch is zooming in. Budget for a pan/zoom's working set: **≤ 3 pictures' window sets ≈ 60–190 MiB**,
the R0 pot (S4 reserve) sized from the screen, not the canvas.

**Owner's alternative, Dec 6 — measured in V0 before V1 is fixed.** *"store a full render of the current layer on disk,
and then you only need to access bits of it at a time based on your current viewport … i dont think we need to store a
low resolution render because we could just sample from the full render on disk smartly … in a pattern that starts low
resolution and works up to full … use the previous viewports information too … only the pixels that changed need to be
updated … if this kind of sampling runs into accuracy issues and aliasing, then we could just have it do its first pass
like that, and then keep on pulling from the disk to get better information."* Already the design: the full render on
disk, only the window's part read, only changed tiles re-rendered, the old picture kept while the new arrives, coarse
first then sharp. The difference is the stored pyramid (+⅓ disk) against sampling level 0 progressively. INFERRED
against it: tiles are LZ4-compressed, so reading any pixel of a tile decodes the whole tile — at fit zoom on 16k every
one of 4,096 tiles of a layer is touched by the first pass, and the exact picture needs all of level 0 (1 GiB raw a
layer) re-read on every zoom-out, where the pyramid's level reads ~16 MiB and is exact (each coarse pixel is the true
average, so thin lines neither vanish nor flicker). Storing level 0 raw instead would make it ~1 GiB a layer on disk.
**V0 measures both** on the device shape: time from a zoom-out to the exact picture, bytes read, disk used, and the
first-pass pictures side by side for the owner; the numbers pick. His progressive order (coarse to fine, centre first,
reusing the previous window) is adopted either way for the order in which tiles arrive.

### 2.3 Vector layers, rasterised per tile

A vector cel's leaf tiles at (revision, ℓ, c, r) are rendered by a **tile walk**: `VectorCanvas.walk` clipped to the
tile + the brush's reach, visiting only elements whose bounds meet it — `StrokeSpatialIndex` already answers "what is
near this rect" in O(segments in the rect). A dab straddling tiles is stamped once into each (clipped), which is
byte-identical to one stamp into a whole picture because a stamp's coverage at a pixel depends only on that pixel
(the strip walk, `rasterizeUncached`'s `window`, already proves it: "within two channel steps of the whole frame",
`BakeStripWalkLogicTests` — the logic tests here must make that **exact** or name the step).

**Original proposal for coarse levels, subject to Q3.** Avoid downsampling level 0 for a cel nobody has walked at level 0. At fit zoom on 16k that is
the whole layer at 1 GiB of work. Instead the proposal walks **at the level** (dabs stamped at 1/2^ℓ scale). This is a different
picture from "level 0 then box-filtered" by up to a few channel steps on thin ink (INFERRED; M3 below measures it), and
is the same kind of difference RENDER §2.12's owner exception accepts for a drag on a big scene. When level-0 tiles of
that region later exist (a zoom-in, the bake), the coarse tiles are re-derived from them by box filter and the screen
settles to the exact picture — the **owner decides** whether that two-step is acceptable (§6 Q3).

**What a walk costs is still dabs.** A tile walk at a coarse level visits every visible stroke; it is cheaper in pixels,
not in dabs. So the design's speed comes from **never walking a cel revision twice** (S6's rule 1, built here): leaf
tiles are content-keyed and spill to disk instead of being dropped, and a re-read costs a decode (ms), not a walk (s).

**Strokes and dirty tiles.** A stroke lands as today (scratch window → `appendInPlace`/`repairInPlace` → `PixelPatch`),
except the patch is written into **the level-0 tiles it covers that exist**, then each resident coarser level is
re-derived over the damage only (2×2 box, O(damage)). Tiles of that cel at levels nobody holds are simply invalid (their
key moved). The live ink stays up (`UnlandedInk`) until the landing's set is ready — so a landing on tiles that are on
disk waits for a bounded tile read, invisibly.

### 2.4 Raster cels as tiles

`RasterSurface` becomes a tile grid of the cel: only painted tiles allocated; copy-on-write **per tile** (a snapshot
then an edit copies the tiles the edit touches, not the canvas); each tile spilled/loaded by the store. A raster
stroke already draws into `StrokeScratch`'s window and commits into the surface: the commit becomes a blit of the
window into its tiles. Undo keeps the replaced tiles (TODO 6: priced by damage, not 190.7 MB). `cel.bakedImage` is a
tile set too. Flip, resize and crop: a whole-cel map is still O(cel) work, but streamed tile by tile with a bounded
peak; a tile-aligned crop/expand (CANVAS_RESIZE's `setCanvasPadding` at a multiple of 256) is a relabelling.

### 2.5 One-tap stack edits stay at R1 — and get faster

**Exact output requires preserving the operation order (INFERRED).** Two opaque layers covering opposite halves
of a 2×2 block together fill it. Average each first and normal source-over gives ½ + ½ × ½ = ¾ coverage. The
artist sees paper through the join. Even exact reduced leaves can give a wrong picture. For the settled view,
compose at the requested render resolution with the full effect neighbourhood, then reduce the result on the
canvas grid. Reuse unchanged composite tiles and their exact parents. A coarse blend needs its own parity proof.
A stack change can affect the whole visible image, even when every leaf is cached.

**Original speed hypothesis, subject to that constraint.** Hide/show, opacity, blend, effect on/off, reorder, select are **composite-only** edits: no leaf changes, so no leaf
walk. The new presentation is the same live-pair cut TODO 190 builds (an R1 scheduler job, latest-wins, cancelling the
stale one, R3 parked while it runs: `Scheduler.laterWorkIsOutranked`), composited **for the visible tiles at ℓ only**:

1. R1: for each visible tile at ℓ, blend its leaves' tiles (resident: the visible leaves' tiles at ℓ are kept `.soon`
   — at fit on 5000² that is ~24 MiB a layer, so five layers ≈ 120 MiB, where TODO 190's branch could not afford to
   keep five 95 MiB memos — the memory trade its NOTES §7 names as an owner question disappears).
2. The set goes up whole (rule 10).
3. R2: the same composite one screen around; R3: the bake of the frame at full size, by tiles (§2.9).

Cost of the proposed coarse blend at fit zoom on 5000² (INFERRED): composite area 6.25 Mpx instead of 25 Mpx (¼), and **zero** walks where today a
leaf evicted at rest is walked (3–4 s at Test1 density, MEASURED sim). Zoomed in to 100 %: the visible ~3.5 Mpx. So a
hide's answer is bounded by the screen and the layer count, not the canvas. Gate: bar 7's timed sweep, every one-tap
edit, against the build before (§4).

### 2.6 Effects with spatial reach

At the requested resolution, a tile composites over **tile + halo**, halo = the summed reach of the effects above it in the tree — exactly
`StripedCompositor.apron`, generalised from vertical to all four sides (`StripWindow` with a real x). For a preview drawn directly at level ℓ the
reach is r/2^ℓ, as RENDER §2.12's half-detail rule already does for a drag ("the effects' lengths … are halved with
the picture"). Blur, Lens Blur, Bloom: a neighbourhood. **Outline/Sobel/Bloom's ink-only input** re-walks the below
sub-tree inside the tile + halo — a strip already does this unchanged because it "discards no sources", and a tile
discards none either. **Noise and the halftone screen** read absolute position: `EffectParams.originX/Y` already
carries it, so a tile stamps its origin; at a coarse level the grain is computed on that level's grid, so it differs
from "level 0 then shrink" — the second of Q3's visible differences. Masks resolve per tile + halo from source tiles
(RENDER §3.4 rule 4 unchanged: resolved before the walk).

Cost: halo work is overhead per tile: a 16-px blur on 256² tiles reads (288/256)² = 1.27× the pixels (INFERRED); a
64-px Bloom 2.25×. The tile composite therefore uses a **larger tile for effect-heavy trees** (the composite tile is a
multiple of the store tile, chosen per tree by its reach) — one number, derived, not tuned.

### 2.7 Whole-canvas tools

| Tool | Today | Viewport design |
|---|---|---|
| Bucket fill | `FillWindow` grows to the region; past `workingPixelBudget` works at scale < 1 → stair-steps (TODO 3) | reads its reference from tiles; a region past the budget runs **in passes of tiles at full scale** (a flood's frontier crosses tile edges — the scanline fill is resumable per tile), never shrunk. A 16k fill of most of the canvas is seconds of R1 (INFERRED from 268 Mpx) — Q6 |
| Lasso fill | exact window, loop bounds + 88 px halo | unchanged; reference from tiles |
| Liquify | `LiquifyLive` already screen-bounded; `WarpMap` sparse 512² tiles | commit warps only tiles the map touched, reading source tiles within the inverse map's reach |
| Puppet | `PuppetWarpWork` 4 MiB peak; rides Liquify's warp stage | same as Liquify |
| Move of a big selection | cut/land admit 4 pics a raster layer | cut/land touch only tiles under the piece; a whole-layer float is itself a tile set shown at ℓ, warped per output tile (`ImageWarp`/`WarpThroughMap` per tile) |
| Interpolation | geometry (INTERPOLATION_V2), drawn by the vector walk | unchanged; its picture is leaf tiles keyed by `DerivedCelContent.identity` |
| Canvas resize / flip | per cel, ~3 pics peak a cel (CANVAS_RESIZE §2) | per tile, bounded peak; tile-aligned crop is free |
| Eyedropper | native composite at a point | one tile at level 0 |

### 2.8 Rule 5 and the disk

SCHEDULER rule 5 says R0/R1 never wait on disk. Paging cannot honour that literally at 16k (the active layer's level 0
is 1 GiB). Amended: **R1 may read a bounded set of compressed tiles** (its damage, its visible window — measured
ms, never a whole picture), and the screen never waits for it: live ink and the last complete set stay up meanwhile.
`r1DiskWaits` is then not "0" but a **time** — the gate counts R1 tile reads and their p95. This needs the owner's OK
only in so far as it changes nothing he sees; it is stated so the rule is not silently broken.

### 2.9 Playback, the baker and export

- **Bake**: the frame composited **per tile at level 0**, levels derived as each tile leaves (S2 pays half; here every
  level to the screen). Bake file v3 = v2 with n levels, same codec, same tile directory. The baker reads leaf tiles,
  so the frame on screen and its neighbours cost no walk (S6 rules 1–2, as tiles). Rule 3's checkpoint is per tile.
- **Reading a frame** decodes only the visible tiles of ℓ (today `decodeLevel` decodes the whole level). The ring
  holds visible-tile sets: a frame ≈ the screen's bytes, so at 16k it holds as many frames as at 2048² — today it
  holds none above ~4900² at full level.
- **Playing a 16k scene** is bound by the bake, not memory: a frame of five new cels is five walks of every dab
  (dab count at 16k is up to 8× a 2048 canvas's per screen inch, PERFORMANCE §9.3) and disk (§5). The owner has said a
  16k canvas *"will likely never be used for animation"* (CANVAS_RESIZE §0, item 8) and is for idea boards — so
  playback at 16k is best effort; at ≤ 6000 it is what it is today, from less memory.
- **Export at full size**: a PNG frame is streamed — `CGDataProvider`'s sequential form lets ImageIO pull rows from the
  tile store, so a 16k PNG is written without a 1 GiB frame (INFERRED; measure). **Video** is bound by the hardware
  encoder's maximum size (H.264 and HEVC limits on the device, read at run time from VideoToolbox, not assumed):
  a canvas larger than that cannot be exported as a movie at the knob's size — §6 Q4.
- **Thumbnails**: the coarsest level, no flatten.

### 2.10 Machine independence

Read from the machine: the window's pixel size (sets ℓ and the R0 pot), the app limit (`MemoryBudget`), cores
(`Machine`), free disk (`BakeDiskLimit`), the encoder's max size. Constants that remain are formats (tile side,
coordinate width), not budgets. The iPad 9 (3 GB, 2160×1620) is the gate fixture: the 5000² Test1 shape and a 16k
idea-board fixture both run in the playcheck's budget.

### 2.11 Saved format

Raster cels in the package become tiled (a tile directory + LZ4 or PNG tiles; empty tiles absent) instead of one
whole-canvas PNG each. AGENTS.md: the build ships a **one-shot repair** that rewrites existing packages (Projects,
Backups, Trash), a decoder for the current format only, a round trip against a package the previous build wrote, and
the repair is deleted once the owner confirms. Vector cels (JSON geometry) do not change.

### 2.12 The true ceiling

Memory no longer sets it: every resident set is a function of the screen and the layer count. What does:

1. **The coordinate format: 16383.** Stroke samples are 16-bit signed quarter-pixels about the canvas centre,
   ±8192 pt, clamped not wrapped (`PackedSampleRun`, CANVAS_RESIZE §0 item 8; `formatExtentCeiling`). Past it is a
   format change, not this project.
2. **Disk.** A raster cel at 16k is 1 GiB raw: ~15–20 MiB as flat cel art (LZ4 ~54–73×, MEASURED PERFORMANCE §10.1),
   **~690 MiB painted** (1.49×). Ten painted 16k layers do not fit the 4 GiB disk limit. Baked frames likewise: a
   painted 16k frame is ~0.7 GiB on disk.
3. **Dabs drawn zoomed out.** A stroke made at fit zoom on 16k stamps 2,815 dabs an inch (vs 352 at 2048²,
   PERFORMANCE §9.3), and every walk pays per dab — the tile store makes it once per revision, not per edit.
4. **Whole-canvas operations** (a fill of most of the canvas, a whole-layer Move, a resize) are O(area touched) at
   level 0: seconds at 16k, background-able but not R1.

So `maxCanvasExtent` stops being a memory fit (its `gradedWorkingSet` constants and the 0.63 fraction go) and becomes
`formatExtentCeiling`, with the canvas-size picker showing what a size will cost on disk (Q5). The two hard-coded
`16_383`s read the one constant.

---

## 3. Relationship to the scheduler work

| Item | Verdict |
|---|---|
| **TODO 190** (`tmp/dec5-hide`) | **Must come first; this sits on it.** It makes the live pair an R1 job (latest-wins, stale cancelled — `LivePairRebuild.isStale`), parks R3 while an answer runs (`laterWorkIsOutranked`, SCHEDULER rule 3 amended), pins an answer's leaves across strips (`VectorRenderCache.pinning`), and lets edits get a pair without waiting for the bake (`holdsPictureOfTheDocument`). §2.5 is that same job over visible tiles; the pinning becomes "visible leaf tiles are `.soon`". Its measured left-over (one walk per evicted leaf + ~1 s composite) is the cost §2.3/§2.5 remove. |
| **S6** bake throughput | **Rescope into this (V3/V6).** S6's "never walk a cel twice" needs `PictureStore`; its bands become tiles; its parallel tiles across cores are tile jobs; `waitForRoom` and `Outcome.deferred`'s discard go the same way. Building S6 as designed (bands of whole-width rows, whole leaf memos) and then tiling would build the store twice. |
| **S7** guests | Independent; do as designed. Its thumbnail and export pieces get simpler after V6 (coarsest level, streamed export) — do them after V6 if S7 has not reached them. |
| **S8** stream | Independent. |
| **S9** device gate | Independent, and wanted *before* V4: it is the device proof every step here is measured against. |
| **TODO 9** memory manager (spill/load (b), one disk limit (d), trace proof (e), uncounted (g), unbounded owners (h)(4)) | (b) and (d) **are** the tile store's disk tier — built here, not separately. `RasterResidency`'s never-evicted entry and per-cel copies go with V5. (e), (g), leak check and the long-session gate stay TODO 9's. |
| **TODO 6** raster undo by dirty tiles | **Subsumed** by V5. |
| **TODO 3** big fills (stair-steps, waits) | The stair-step half is fixed by V7's full-scale tile passes; the wait half is improved, not solved, at 16k. |
| **CANVAS_RESIZE** (its item 9; stages 0–3 built) | Unchanged in behaviour; its raster arm becomes a bounded tile stream (V5). |

**Recommendation: rescope S6 around this, keep S7–S9 as designed.** Order: TODO 190 merged + sweep green → S9 (gate)
in parallel with V0/V1 → V2 … V9 in place of S6.

---

## 4. Build order

Every step: logic tests mutation-killed; the fast tier Debug + Release, counts reconciled; the UI classes of the area;
`tools/playcheck.sh` GREEN; **AGENTS.md bar 7's timed sweep against the build before the step** (every tool and
one-tap stack edit on the Test1 shape, touch to correct picture, pictures compared — slower or different blocks the
merge); the full UI suite before anything is staged. A step that changes nothing visible must show byte-identical
pictures in the sweep.

| # | Step | Touches | Gate beyond the standard | Can start |
|---|---|---|---|---|
| **V0** | **Measure first**: tile walk vs whole walk (dabs, time, exactness at a seam); level-ℓ walk vs level 0 + box (M3: max channel diff, pixels over 2/255); 256² tile LZ4 encode/decode on device; tile-assembly + one resample vs today's window draw; disk read p95 of a screen of tiles. A bench target only. | new bench files | numbers into PERFORMANCE.md labelled | **now, in parallel** (no live path) |
| **V1** | **`Engine/Tiles/`**: `TileKey`, pyramid math, `TileStore` (resident/disk/rebuild over `MemoryBudget` entries), the codec shared with `BakeFile` (extracted by moving its tile codec, byte-identical files) | new folder; `BakeFile` codec extraction only | `BakeFile` round-trip byte-identical before/after; logic storms on `VirtualExecutor` | **Built** (Dec 6–7): `BakeFile` packs and unpacks through `TileCodec`; the one disk limit is `DiskLedger` (below) |
| **V2** | **`PictureSource` adapter**: every reader of a canvas-sized picture (window draw, strip sources, mask resolve, fill reference, eyedropper, thumbnails) asks for *rect R at level ℓ*; first backed by today's `LayerPicture`/`CGImage` — **no behaviour change** | `CanvasPictureView`, `BakedFrameWindow`, `StripedComposite`, `PixelOps`, `MaskResolver`, fill, eyedropper, `ThumbnailRenderer` | sweep byte-identical, no slower | **Built** (`tmp/dec7-v2`, Dec 7) — see below. Export is V6's: it reads the bake's `DecodedFrame` by its cut already |
| **V3** | **Tiled vector leaves**: tile walks (`StrokeSpatialIndex`), content-keyed leaf tiles at every level, spill to disk, `RasterizeKey`/`UploadCache.Key`/`MaskResolver.CacheKey` → `TileKey`; delete `VectorRenderCache`'s whole-cel memo and `reducedRender` | `VectorLayer` render/walk, `PixelOps`, `VectorRenderCache` | walks per sweep **=** distinct cel revisions; the §3.8 equal-size-tiles pin per memo | **Built** (`tmp/dec7-v3`, Dec 7) — see below; deleting the memo and `reducedRender`, and the three keys, moved to V4 |
| **V4** | **Viewport presentation**: the live pair and the rest picture composited for visible tiles at ℓ; dirty tiles on landing; the coarse level under the window (delete `underPicture`); n-level `displayLevel` | `CanvasView` presentation, `LivePicture`, `SandwichPresentation` | every one-tap edit's touch-to-picture ≤ the build before **and** ≤ 100 ms R1 at fit on Test1; pan/zoom blank-edge frames 0 (`ZoomEdgesUITests`) | waits V3 (and S9 wanted) |
| **V5** | **Tiled raster cels**: sparse tiles, per-tile copy-on-write and spill, scratch commit as a tile blit, undo of replaced tiles (TODO 6), `bakedImage` as tiles | `RasterResidency`, `RasterSource`, `RasterLayerTexture`, `UndoHistory`'s raster arm | raster undo step bytes ∝ damage; LongEditSession memory flat | **Built** for Undo and spill. The resident picture stays contiguous through V4/V7 |
| **V6** | **Bake and export from tiles** (S6 rescoped): per-tile frame bake, v3 levels, window-only frame reads, ring of tile sets, streamed PNG, video capped by the encoder per Q4 | `FrameBaker`, `FrameBakeStore`, `BakeFile`, `DecodedFrameRing`, `FrameExport*` | scene bake ≥ S6's 2× target; decoded bytes per step ≤ the screen's ×4 | waits V3 |
| **V7** | **Whole-canvas tools on tiles**, one worker per tool: fill (full-scale tile passes — TODO 3), lasso Move cut/land, Liquify/Puppet commit, masks and effect halos per tile, eyedropper | each tool's files | each tool's UI classes; fill edges at 16k exact | waits V4 + V5 |
| **V8** | **Saved format**: tiled raster cels in the package, one-shot repair, decoder for the new format only | `ProjectStore`, `ProjectPackageLayout`, `RasterBacking` | round trip against a package the previous build wrote; repair over Projects, Backups, Trash | waits V5 |
| **V9** | **Lift the cap**: `maxCanvasExtent` = `formatExtentCeiling`; the two `16_383` literals read it; delete the graded-working-set fit; disk cost in the size picker (Q5); a 16k idea-board fixture in the playcheck | `CanvasManager`, `CanvasSizePickerView`, playcheck | 16k fixture: draw, fill, pan, zoom, undo, no notice, peak ≤ the 5000² peak | waits all |

### V4 first milestone — zoom into an already baked drawing at rest

**Scope.** On a large stopped scene at fit, move from the held half-size picture to the sharp part the artist
can see, without reading the entire full-size picture. Keep the same detail, zoom, rotation and layer controls.
Start here because the bake already contains the correctly composited pixels. It isolates window reads and
presentation from live ink, layer blending and save changes. It does not make the canvas limit safe to raise.

1. **Identify demand.** `CanvasView.Coordinator.updateBakeLevel` already picks full or half from the window
   transform, render setting and hysteresis. For a stopped zoom into part of a bake, give `FrameBaker` the
   desired region as well. Keep the ring at the coarse level for this demand. Today setting `displayLevel`
   kicks `topUpRing`, whose first target is the playhead, while a miss in `picture(for:atFrame:)` independently
   starts `requestRead`. Count and coalesce matching in-flight requests. Adding a window read alongside those
   whole reads would defeat the saving. Reuse a complete level when already resident. A partial region must
   never masquerade as a whole frame in the ring or reach export.
2. **One worker read.** Reuse `BakedFrameWindow.visibleRect` including its border, and the existing v2
   `BakeFile.Header.tileRect` and directory. Generalise `FrameBakeStore.readLevel` to read contiguous row runs
   intersecting the request. Share header, digest, length and revision checks with whole reads and the range
   logic in `reusableTiles`. Walk offsets once (`fileRange` sums the prefix for each call). Decode with the
   existing tile codec into a budgeted region plus one tile of scratch. Keep 512² file tiles and 256² leaf
   tiles distinct. Never copy this bake into a second store. Cancellation or refused memory leaves the
   current picture and file intact. A missing or damaged file follows current recovery.
3. **One complete landing.** Return a V2 `PictureRegion` with whole source dimensions through `PictureSource`
   to `mintBakedFrame`. Let `BakedFrameWindow.draw` resample once. Require a successful draw before claiming
   the window. The current whole-image call discards its Boolean. Recheck the frame, revision, level and
   geometry on the latest-wins swap. The first pan of the same frame can reuse overlapping tiles. A new
   frame, edit, playback or resolution change supersedes the pending window. Keep the previous complete
   picture and existing soft edge cover until replacement. Remove the separate delayed `underPicture`
   reduction only once an equivalent bounded coarse level can cover it. The current 1024 px cover was
   sized against the playcheck peak, so measure the replacement's peak as well.
4. **Bound main-thread work.** CODE at `fa0d823c` shows `finishRead` and `finishRingFill` synchronously
   notifying every frame sharing the file. A hold of 1,000 frames can mean 1,000 notifications to each
   listener for one picture. Only the canvas consumes `.resident`, filtering to the current frame.
   Timeline, export and recording consume `.baked`. Complete a displayed window once for the current
   request, including when the playhead has moved inside a hold. Keep existing baked notifications.
   No tile loop, disk operation or pixel copy on the main thread.

**Acceptance.** Extend `ZoomEdgesUITests` on the 5000² scene at 1080×810 pt. At fit, zoom 3× into a
corner, pan across a seam, turn, pinch out, step, press Play and draw. Drive a delayed read and a reversal.
No grey edge, wrong frame, old detail over fresh ink or lost stroke. Check actual ink at both columns before
the delayed redraw, and compare settled surface bytes against whole reads, including ragged edges and
fractional rotations. Count decoded tiles and bytes, repeated reads, callbacks, peak grants and full-frame
decodes on the stopped zoom. INFERRED at full render resolution, unrotated square fit in 2160×1620 pixels,
the 3× zoom spans at most 6×5 file tiles including the border, ≤30 MiB decoded versus 95.4 MiB whole.
Charge assembly, surfaces and the held coarse image separately. Require zero full-level decodes triggered
by the stopped partial zoom, release sharp tiles on return to fit, and one window landing on a long hold.
Run the existing playback, exposure, memory and timed sweep gates. Subsequent work still includes the live
pair and damage, masks and effects, n-level bake and bounded raster, tool and save paths.

### V1, V2 and V3 as built

**V3 — vector leaf tiles** (`Engine/VectorLeafTiles.swift`; `VectorCanvas`'s "Leaf tiles" extension). One `TileStore`
for every vector cel (`VectorLeafTiles.shared`: Caches, the one disk ledger; a previous launch's files are deleted, since
a canvas's `residencyID` is per launch). Level-0 tiles in the layer picture's own bytes, keyed by canvas, quality,
suppressed set, size and the tile's **stamp** — the canvas version at which that tile last changed (canonical bytes; a
per-field key test).
- **Stamps follow the picture.** A new native picture stamps every tile with its version; a repair in place moves only
  the tiles under its patch. R3 (`VectorLeafTiles.write`, latest-wins per canvas) cuts the tiles the store lacks
  straight to disk (`TileStore.putOnDisk`), one fence read a tile, stopping when the picture is written again — a stroke
  writes the tile under it, not the layer.
- **A shown revision is walked once.** Only a shown (pinned) cel is cut, from the picture it already has — a copy, no
  walk. A render with no memo, at a revision whose tiles are held, assembles the picture from them (decodes, no walk) and
  installs it as the memo — a layer picture, so the next edit repairs it in place. A band (`Frozen.draw`: a strip, a
  bake's) of a cel holding at least three quarters of the band's tiles reads them, and walks the few it lacks one tile
  at a time and keeps them. A band holding fewer is walked as before tiles: **walking a cold cel's tiles costs more than
  walking its band** (MEASURED, a 5000² cel of 2,000 strokes, Debug, own simulator, 21–40 % idle: a whole cold draw
  12–17 s tile by tile against 3 s as one walk, since every tile walks again each stroke that crosses it; a tile row as
  one patch is a picture-sized ask the budget refuses a striped bake). So an unshown cel's strip walk is unchanged
  (`BakeStripWalkLogicTests`' band bake stays within two channel steps); a tile walk per band is V6's, with tiles walked
  from a dab-level clip rather than whole strokes.
- **A tile walk is the whole walk, byte for byte** (§2.3's step, named): CoreGraphics evaluates a radial gradient's rows,
  and a path fill's coverage, from how much of it the clip or the bitmap's edge leaves (MEASURED, swiftc on the Mac: a
  band edge that cuts no dab is exact, one that cuts a dab is up to two steps off; an ellipse cut on its far side changes
  two pixels at its near edge). So a tile is walked into a patch widened by the largest dab touching it
  (`VectorStrokeRenderWalk.reach`, one geometry walk a stroke a revision) and by the whole box of a fill, image or text
  touching it, and only the tile is kept. A tile cut from a picture is that picture's bytes. **The one step left:** a
  non-stroke element reaching more than a tile past a walked tile is drawn cut, and may differ by a channel step at a
  few of its edge pixels.
- **Moved to V4, and why.** The whole-cel memo stays: it is the picture the layer hosts show and the base a landing
  repairs in place — V4's presentation over visible tiles and its dirty tiles on landing replace both. `reducedRender`
  stays: an exact coarse level is a level-0 walk of a cel nobody showed, and an at-level walk needs Q3's side-by-side
  pictures first. `RasterizeKey`, `UploadCache.Key` and `MaskResolver.CacheKey` keep `StripWindow`: no compositor memo
  sees a tile until V4's tile composite. No level above 0 is stored (`TilePyramid.reduce` at V4's read). A tile walk
  skips strokes by their reach (a bounds test a stroke a tile), not `StrokeSpatialIndex`, which answers segment hits.

**V2 — `PictureSource`** (`Engine/PictureSource.swift`). `read(rect, level, body)` hands `body` a `PictureRegion` — an
image, the level it is at (never coarser than asked: the reader reduces the rest, `levelsLeft`) and which pixels of that
level it holds (at least the asked rect, clamped); nil when nothing is on the picture or the picture moved on. Helpers:
`size(of:)` (the pyramid's ceil halvings), `pixelRect(of:in:)`, `premultipliedBytes`/`premultipliedAlpha(rect)` (the
compositor's byte layout, at the region's offset). **One adapter, `ImagePictureSource`**: the whole `CGImage` at level 0,
no copy; `init?(whileCurrent:)` reads a `LayerPicture` under its fence and refuses a revision written since (what
`CanvasPictureView` did by hand). Readers: `BakedFrameWindow.draw` (asks for the window's preimage + 1 px at
`CanvasFilter.level`; the onion clip too; callers `CanvasPictureView`, the bake's draw), `PixelOps.drawPicture` (a strip's
band of a cel's baked, strokes, base or vector picture), the flat stack's leaves, `MaskResolver`'s alpha and byte reads,
the fill reference, the eyedropper (its one pixel), `ThumbnailRenderer` (the coarsest level ≥ the tile). Each places
what it is handed by `region.rect`/`level`, and takes its old arithmetic unchanged when the region is the whole level 0.
`PictureSourceLogicTests` draws every reader from a source that answers only the asked rect (as assembled tiles will)
and gets the whole picture's bytes; main vs branch, 173 reader digests over nine stack states were identical. V3/V5 change
only where a source is made (`ImagePictureSource(…)` sites), never a reader. Compositor internals (`CompositeSource`,
`UploadCache`) stay V3's.

**One disk limit (TODO 9 (d))** — `DiskLedger` (`BakeDiskLimit.swift`): every bake directory and every tile store given
the ledger holds its bytes in it; `BakeDiskLimit.sharedLimit` is the limit over free disk plus everything held, and each
holder's room is that less what the others hold (`FrameBakeStore.ceiling`, `TileStore`'s spill). The 3D pictures share it.

### V1 as built (`Engine/Tiles/`, headless)

- **`Tile`** — 1…256² RGBA8, 4 bytes a pixel; an edge tile holds only the picture's own pixels. `Tile.content` is the
  directory's classification: all-zero → `.empty`, one other colour → `.solid(pixel)`, else `.pixels` (a stopping scan, a
  pixel at a time). `TileContent` is also what a read answers, so the compositor fills `.empty`/`.solid` and never decodes.
- **`TileKey`** — `TileContentID` (the producer's canonical bytes, written through `BakeKeyEncoder`; the store compares the
  **whole bytes**, never a digest, so a collision cannot serve the wrong tile) + level, column, row; `canonicalBytes` is
  pinned by a golden string. Size is never in the key (the §3.8 trap).
- **`TilePyramid`** — sizes `ceil(n / 2^ℓ)`, levels to the first no larger than the screen (passed in), grid, edge-tile
  rects, `tiles(touching:)`, `children`, and `reduce`, which lays a tile's four children into one block and calls
  **`canvas_filter_halve`** once. A logic test pins the tile pyramid byte-for-byte to the whole-picture filter over a
  523×517 picture (odd edges at three levels). It uses the C kernel rather than a Swift box filter: one filter, as §2.1 says.
- **`TileCodec`** — `pack`/`unpack` are `BakeFile`'s per-tile rule alone (LZ4, or raw where LZ4 is not smaller), so
  `BakeFile`'s tiles are made by them; `encode`/`decode` add a 16-byte header for a file a tile.
  `TileCodecLogicTests.testPackIsByteIdenticalToTheBakeFilesTile` encodes a frame with `BakeFile.encode` and compares.
- **`TileStore`** — resident (one `MemoryBudget` entry a tile, named `"Tile"`; the manager's one order decides who goes) →
  disk (one file a tile through `TileFiles`; `DirectoryTileFiles` is the device's) → rebuild (`TileRebuild`, the caller's
  closure, charged back as `.rebuildable`). `.rebuildable` tiles are dropped on eviction and written only when the budget
  states them `.unlikely` (the spill, R3); `.irreplaceable` tiles (raster cels, undo) are **written before they leave
  memory, never dropped**. A write reserves its encoded byte count before starting. When the disk limit leaves no
  room, a rebuildable tile is dropped. The only copy of the artist’s pixels stays charged in memory. A damaged
  file counts `corruptFiles` and the tile is *missing* (rebuilt, or nil), never read as empty. Locking: one `NSLock`,
  never held across the budget, a file or a rebuild (the budget calls back into the store). No Dispatch, no UIKit.
- **Deferred on purpose:** file names are the store's own serials, so a store does not yet adopt a previous session's folder — content-addressed
  names arrive with the first caller that needs a cross-launch hit (V3).

### V5 as built (`Engine/RasterTiles.swift`)

- **Hybrid, not tiles-only.** The cel's contiguous buffer stays the resident working form, so every reader (V2) is
  unchanged and zero-copy. Each version also has a `RasterTileGrid`: one shared immutable `RasterTile` a 256² cell, nil
  for a blank cell. A tile's home is either a **view** (that cell of an immutable native buffer, no bytes of its own) or
  **stored** (a key in the residency's `TileStore`, `.irreplaceable`). A view tile reaches its picture through a
  `RasterTileHome`; a cel owns one (weakly — its tiles keep it), and every tile homed in it is a cell of the cel's
  settled grid, so a new version takes over every kept cell by **moving the home** (one pointer swap), never a pass over
  the grid. A grid the cel did not settle (a cleared cel, a version given cells elsewhere) gets a new home once, tile by
  tile. Other homes (a version's own `tileGrid`, a fill's shared cells, an adopted tile) read one picture and never move.
  Grids are lazy (`versionWithTiles()`), so a scratch window or an untouched cel never pays.
- **Landing a stroke** is `StrokeScratch.land(into:in:)` → `RasterLayerTexture.write(in:)`: the cells the rect touches
  are drawn clipped to their union and returned as a `RasterTileEdit` (cells, before, after). The old tiles detach
  before the home moves. `Tile.uniformContent` scans each cell in place at the original stride. Empty and solid cells
  become directory entries, and the remaining cells copy their pixels once. Their memory is charged immediately.
  Only budget settlement runs on the background spiller (`RasterResidency.settleEditedTiles`), so that job never
  pins a superseded picture. The undo step keeps just those tiles (`spillables: edit.kept`). Undo and Redo use
  `version(replacing:with:)` — a page-wise
  copy-on-write copy (`RasterSurface.copying`) plus a blit of the step's tiles, no whole-canvas draw.
- **Structure steps** (`RasterUndoCost.kept`): a superseded version that shares tiles with the new one keeps only its
  unique tiles and gives up its picture; one sharing nothing is kept whole, as before. A whole-picture edit (fill, Move
  land through `preparedRasterTexture(source:)`) shares every equal cell by `memcmp` (`sharingCells(with:)`).
- **Eviction** of an RGBA8 version stores its tiles `.unlikely` (straight to disk; blank and one-colour cells are
  directory entries, no file); foreign layouts keep the native LZ4 checkpoint. A version with no buffer is assembled
  from its tiles on first read. **The saved format is unchanged** — the save path is the assembled picture's PNG.
- **Disk limit.** If the store could not write an irreplaceable tile, `CanvasManager.prepareCanvasEdit` refuses
  a new edit on a raster layer and explains why. `RasterLayerTexture.write(in:)` also checks strokes already queued.
  Existing pixels remain available to Save, Undo and Redo. Admission asks the background spiller to retry.
  Another edit can proceed when the write succeeds or the last blocked tile is released. No disk query runs
  on the touch path. `RasterStrokeUndoUITests` drives six accepted strokes, the refused seventh and Undo.
- **The memory rule** (owner, Dec 9): the tiles a cel holds in memory are flat in canvas size and stroke count
  (`testTileBytesInMemoryStayFlatAsTheCanvasAndTheStrokeCountGrow`, PERFORMANCE §47); the working picture is not — it is
  the one contiguous buffer a resident version, until V4/V7 make the surface tiles.
- **A landing's tile work follows its damage** (PERFORMANCE §47.1): the first build re-homed every tile a stroke (grew
  with the canvas) and stored the replaced cells on the lift (most of its +0.35–0.49 ms). The home moves instead
  (`testALandingMovesNoTileOneByOneWhateverTheCanvasSize`). Both immediate and delayed settlement peak at two
  pictures through three strokes and three Undo operations (`testDelayedTileCopiesDoNotCostAnExtraPictureOrRefuseTheNextEdit`).
- **Left:** a version assembled after giving up its picture costs one full memcpy of its painted tiles (INFERRED tens
  of ms at 5000²; derive it from the nearest live view instead); `RasterResidency`'s checkpoint reservation is still
  sized for whole checkpoints; lasso Move's pricing (V7) and Canvas Resize's raster arm are untouched; eviction would be
  cheaper through V3's `TileStore.putOnDisk` if a failed write keeps the original pixels available.

At most three in flight (CLAUDE.md); V0 and V1 need no simulator. Model: Opus for V3/V4/V5 (every live path), Sonnet
for V0, V1, V2's mechanical readers, V8, V9.

---

## 5. Risks, and what would make it not worth doing

- **Scope.** Every reader of a canvas-sized picture changes (V2 exists to make that mechanical first). INFERRED
  ≈ 8–12k lines touched across V1–V9. The owner's Dec 5 rule (no regressions) makes each step's sweep the real cost.
- **Seams and exactness.** Settled by V3: a tile walk is the whole walk byte for byte (§4, "V3 as built"), except a
  non-stroke element reaching more than a tile past the tile. **Cost found by V3:** a cold tile walk re-walks every
  stroke crossing the tile, so walking a cel tile by tile costs 4–5 whole walks (MEASURED, Debug) — V6's per-tile bake
  needs the dab walk clipped to the tile, not whole strokes clipped.
- **Coarse-level look** (§2.3, §2.6): thin ink and grain/halftone effects differ zoomed out until the exact tiles land.
  Unmeasured (V0/M3). If it is visible, either the owner accepts the two-step (Q3) or coarse levels must come from
  level 0, and a 16k fit view costs a level-0 walk of the visible canvas (seconds) before it is sharp.
- **Per-tile overhead.** A 256² tile has fixed costs (a walk's setup, a draw call, a directory lookup). A dense stroke
  crossing many tiles is clipped and re-set-up per tile. If V0 shows the tile walk > 1.3× the whole walk at 5000², the
  composite tile grows (512, 1024) — the store tile can stay 256.
- **Disk wear and room** (§2.12): a painted 16k layer is ~0.7 GiB; spilling leaf tiles adds writes. The token-bucket
  write rate (SCHEDULER_DESIGN §3) bounds it; the disk limit can make a huge painted scene un-bakeable.
- **Content-key mistakes** serve the wrong tile with no error (the bake store's hazard, RENDER §3.5) — mitigated by the
  canonical encoder and a per-field key test, as `FrameBakeKeyLogicTests` does.
- **At the owner's working canvas (2048×1024) it buys almost nothing**: a picture is 8 MiB and the screen is the canvas.
  At 5000² it buys ~4× per picture at fit and the walk-free one-tap edit. At ≥ 8000 it is the only way.

**Not worth doing if** the owner wants no canvas above ~6000 (§6 Q1 (c)) **and** TODO 190 + S6-as-designed bring the
5000² one-tap edits under the sweep's bar. Then the right project is S6 as designed (a `PictureStore` of whole leaf
pictures, spilled), which is V1 + V3 without the levels and the viewport presentation — about a third of this.

Numbers here: picture and tile sizes INFERRED (arithmetic);
walk 3.15 µs/dab, codec ms, compression ratios and the 1850 MiB limit MEASURED on the iPad 9 (PERFORMANCE §10–§15);
TODO 190's 3.0–3.9 s walk and ~1 s composite MEASURED on the simulator (its NOTES, run7). Nothing new was measured
for this page.

---

## 6. Owner questions

**Owner answers, Dec 6 (they bind):** Q1 (a) big stills and idea boards up to 16k; animation stays at today's sizes.
Q2 (a) soft first, then sharp. Q3 (a) an approximate far-zoom preview is allowed only where side-by-side pictures show
no visible difference. Q4 (a) largest encoder size, scaled, said in the export sheet. Q5 (a) show the size a canvas may
take when picked, warn before storage runs low. **Q6 (b) a big fill spreads in tile by tile as it finishes** (not the
recommendation — design for it). Q7: *"your choice"* — the orchestrator chose (a): start right after 190 merges and the
sweep is green, replacing S6; V0 and V1 may start now.


Plain language, one decision each; the recommendation is first.

**Q1. What is the big canvas for?**
(a) **Drawing and painting big still pictures and idea boards up to 16k; animation stays on the sizes you use now,
and playing a 16k scene is "as fast as it can"** *(recommended — you said a 16k canvas would likely never be animated)*.
(b) Animation at 16k too — playing will often wait for frames to finish, and long painted scenes may not fit on disk.
(c) Not needed yet: just make your 5000² scenes lighter and faster; keep the size limit where it is.

**Q2. When you pan or zoom into a part of the canvas that isn't drawn sharp yet, what should you see?**
(a) **A slightly soft version of that part straight away, which sharpens a moment later** *(recommended)*.
(b) Keep the old view until the new one is completely sharp (the canvas lags behind your fingers).

**Q3. Zoomed far out on a huge canvas, may the preview differ in ways you can't see at that size until it finishes?**
(Very thin lines a touch lighter or heavier; the grain of Noise and the dots of a halftone effect at a different
size.) It becomes exact when you zoom in or a moment after you stop. We would send you side-by-side pictures first.
(a) **Yes, if the pictures show you can't tell** *(recommended)*.
(b) No — always exact, even if a huge zoomed-out canvas takes seconds to sharpen after an edit.

**Q4. Exporting a video of a canvas bigger than the iPad's video encoder accepts (around 4k–8k, depending on the iPad):**
(a) **Export at the largest size the encoder takes, scaled down, and say so in the export sheet** *(recommended)*.
(b) Don't allow video above that size; offer the frames as pictures instead.
(c) Export only the part of the canvas you are looking at, at full size.

**Q5. Big canvases live mostly on the iPad's storage. A fully painted 16k layer can take ~0.7 GB; flat colour about
0.02 GB. What should the app do about space?**
(a) **Show how much space a canvas size may use when you pick it, and warn before storage runs low** *(recommended)*.
(b) Nothing up front; tell you only when storage is full.

**Q6. A bucket fill that covers most of a 16k canvas takes a few seconds. While it works:**
(a) **Keep showing the canvas as it was and drop the whole fill in at once when it's done** *(recommended — the
screen never shows half a fill)*.
(b) Show the fill spreading in tile by tile as it finishes.

**Q7. When should this start?**
(a) **Right after the layer-hide fix (190) is in and the timed check is green — it replaces the planned "bake speed" step
(S6), and the first two pieces (measuring, and the new storage code) can start now beside the other work**
*(recommended)*.
(b) After S6–S9 are finished as planned (S6 would be partly built twice).
(c) After everything else in the queue, as the TODO says today.
