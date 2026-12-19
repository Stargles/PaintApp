# Performance

The owner's ask, verbatim: *"any performance enhancements that can be made to reduce memory, stop
lagspikes, or increase fps?"* This is the answer — a ranked programme, the work deliberately **not**
worth doing, and the questions still open with the measurement that would close each one. The asks
themselves live in [TODO.md](TODO.md); defects found along the way went to [BUGS.md](BUGS.md).

**Every number here carries its provenance.** MEASURED means a figure someone read off a run, with
the device and the canvas named. INFERRED means arithmetic over measured points, and says so. A
number with no label would be worse than no number, because the next session cannot tell which kind
it inherited — this document exists partly because a whole shelf of correct measurements turned out
to be about a canvas nobody uses.

---

## 1. The recalibration, and what it promotes

Every number collected before 2026-08-17 was measured at 4096×4096. **The owner animates at 2048×1024** (asked,
2026-08-17: *"likely the former"* over 1080p) — an eighth the pixels. **Benchmark at 2048×1024 first and treat 4096² as
the stress case**; any area-scaled cost is overstated eightfold against the real document.

Three headline issues shrank with it:
- **The "~19 fps ceiling" on vector layers was a 4K artifact**: 53.8 ms a live-stroke refresh at 4096² and 16.4 ms at 2048²
  (MEASURED, iPad 9, Release) fit to ~10.2 ms at 2048×1024, ~98 fps (INFERRED; item 8's third point measured 8.0 ms).
  Fixed 2026-08-20, item 11.
- **The "~3 s to leave to the gallery" was not the thumbnail composite** but the whole-document PNG re-encode, which scales
  with **cel count** (confirmed 2026-08-20, item 15: 455 of 480 ms on 32 cels, a flat 15.0 ms a cel; snapshot 2.5 ms; wait
  since taken to 117 ms). The "~150-cel document" first inferred from ~3 s is **refuted** (2026-08-21: the owner's projects
  hold 1–4 cels, item 14); the ~3 s is unexplained, and with item 15 on their iPad they report leaving **instant**.
- **`CompositorBudget` is inert at this size**: six canvas textures are 48 MiB against a device budget of **183.7 MB**
  (MEASURED, iPad 9, §9; `physicalMemory / 16`, whose 192 MiB is the `3 << 30 / 16` arithmetic). The 384 MiB crash table in
  `Compositor.swift` is 4096² arithmetic. Do not tune these constants.

### What the correction promotes
At the owner's canvas the compositor stops being the memory story, and the costs that replace it do not shrink with the
canvas, so no area-scaled benchmark sees them:

| Cost | Why it does not scale with area | Where |
|---|---|---|
| `relayout()` on every SwiftUI pass | O(scene frames) + O(total cels) | `TimelineTrackView.swift` |
| The ruler redraws every frame label | O(scene length), ignores the dirty rect | `TimelineTrackView.swift` |
| Save re-encodes every PNG | O(cel count) × PNG size (parallel since item 15) | `ProjectStore.writePackage` |
| Load decodes and rasterizes every cel | O(cel count) (parallel, off main for the gallery open, item 9) | `ProjectStore.load` |
| `UndoHistory.maxCost` | canvas-independent (device-derived since item 13) | `UndoHistory.swift` |
| Compositor fixed per-call overhead | paid twice per sandwich rebuild (two mid-stroke halves) | `CanvasView.startSandwichRebuild` |
| Mode 3 fallback/universal erase re-stamps the layer per cut | O(total dabs in the layer) | `VectorLayer.swift` |

The per-composite intercept, MEASURED twice on the iPad 9 (Release, 2048²): CoreGraphics 3.9 / Metal 7.3 ms, and
4.2 / 7.0 ms. The spread is the error bar.

### The device is ~1.3× the simulator, not ~1.1×
MEASURED 2026-08-18 over six paired onion-skin configurations at 4096² (1.19, 1.31, 1.31, 1.28, 1.29, 1.30; ~1.28×):
use **~1.3×** (not TODO's older 1.1×). **This applies to compositing only**: §10.2 measured the bake store's codec on the
device **2.5–4.9× faster** than the (Debug) simulator, with the two halves of the cost swapping places. Read §10.2 before
applying the factor to anything but a composite.

---

## 2. What the artist actually feels

Costs at 2048×1024, ordered by shape and frequency. All but the last note are fixed; each is kept as the diagnosis.

1. **Frozen on return from another app** — FIXED. The process was never killed (owner: *"Exactly where I left off. It only
   freezes for a few seconds"*, 2026-08-18; jetsam disconfirmed). `saveIfNeeded` fired three times per round trip (every
   `.inactive`/`.background`, no direction or dirty check), each a full save with a whole-canvas composite on main for a
   320×320 tile. `ScenePhaseSaveGate` makes it one save, on the way out
   (`testOneAppSwitchRoundTripSavesExactlyOnce`), compositing 320×160 (item 5). Whether that one save is still felt needs
   the owner's iPad. Magnitude INFERRED.
2. **Gallery open going dead** — FIXED (spinner, then item 9). MEASURED: 32 cels at 2048×1024, 303.6 ms (207.3 decode +
   96.3 thumbnails; ~0.95 s at 100 cels, INFERRED) → **53.5 ms** (~0.17 s at 100). Confirmed on the iPad 9 (2026-08-21,
   Release `38e22c6`: *"no issues"*, blank cel blocks filling in read as loading, item 9(c)).
3. **Leaving to the gallery** — FIXED (item 15). 480.3 ms for 32 cels (455.2 `pngData()`, 11.7 I/O, 2.5 snapshot; 15.0 ms a
   cel; ~1.50 s at 100, ~1.95 s on the iPad 9, INFERRED) → **117.1 ms** (~0.37 s at 100). Owner: leaving is **instant**.
4. **Scrubbing and dropped playback frames** — gated 2026-08-20 (`TimelineLayoutKey` with a playhead-only fast path;
   `OnionSkinKey`). The tick's headline then became the sandwich snapshot, 78.2 ms for six layers (MEASURED, sim/CG, item
   4b), ~22 ms after item 9(b); the three composites a rebuild then ran were 22.4 ms off main — an upper bound now that a
   rebuild is two (the rest picture comes from the bake, RENDER §3.6).
5. **Playback on documents with a mask, blend or grade** — `below`/`above` are computed every tick though shown only
   mid-stroke (left alone, item 4b). Six-layer rebuild at 2048²: **54.8 ms** warm Metal / **64.7 ms** CoreGraphics
   (MEASURED, iPad 9, Release; a three-composite rebuild, so an upper bound, not re-measured) against 41.6 ms at 24 fps.
   Only where `sandwichEngagesOnCanvas`; a container pose engages it too (§14: 6.1 ms a frame instead of 71.9 ms of posed
   rasterize on main).
6. **Vector drawing heavier than raster** — FIXED (item 11): 8.0 → 2.2 ms a touch-move at 2048×1024 against raster 2.1
   (MEASURED, sim/CG). Confirmed on the iPad 9 (2026-08-21, `38e22c6`): *"17fps is gone, good job. 4k screen displays full
   60fps when painting."*
7. **Moving a whole vector layer** — FIXED (item 16), from the owner's *"Move is extremely slow, reducing FPS to 5fps"*
   on the same build `38e22c6`. 96.1–107.8 ms a sample at 2048×1024 (Debug sim) → 0.002 ms. Not confirmed on device (§6).

---

## 3. The programme

Tier A: correct on its own terms, cheap. Tier B: instruments. Tier C: real, not urgent. Items marked done keep one line
plus the figures and rules that still bind.

### Tier A — built 2026-08-20 (all done)

1. **Direction-aware `scenePhase` save guard — done** (`1cbec5b`, `ScenePhaseSaveGate.swift`, 2026-08-18).
   `testOneAppSwitchRoundTripSavesExactlyOnce` replays `[active, inactive, background, inactive, active]` → 1; plus
   `testTheDirectAndForegroundPathsEachSaveOnce`, `testASecondDepartureSavesAgain`, `testTheSaveGateMatrixIsExhaustive`
   (9 ordered pairs). Whether one save is felt needs the iPad.
2. **Project-open loading state — done** (`GalleryOpenState`, `GalleryView.open`, `GalleryTileView`; spinner on the tapped
   tile). `await Task.yield()` is what commits the spinner before the load takes main. Rules: **one load at a time**; **every
   load ends** (a nil load from an undecodable manifest must release the spinner).
3. **`relayout()` gated by `TimelineLayoutKey`; ruler clipped (`TimelineRulerClip`) — done.** A constant-factor win (the key
   is itself O(total cels)); only the scene-length term is removed. `currentFrame` is deliberately not in the key (two-frame
   fast path). The gate, not the clip, removes the 300 CoreText layouts; the clip keeps one frame of slack each side.
   Milliseconds deliberately not taken (the coordinator is unreachable headlessly; Mac timings under contention lie). 19
   headless tests + `TimelineGestureUITests` (10) + `UndoAndLayerHistoryUITests` (6).
4a. **Cache `full` across an active-layer switch — shipped, then superseded**: the rest picture is read from the bake
   (RENDER §3.6) and a rebuild is the two halves only (`testARebuildIsTheTwoHalvesAndNothingElse`). `activeLayerIndex` is
   read only by `split(atLeaf:)` (`testFullIsTheSamePictureWhicheverLayerIsActive`). `CompositeProbe` (`Compositor.swift`)
   records every composite and size; it counted a layer switch at 2 where there were 3.
4b. **Lazy `below`/`above` — DECLINED, on a measurement.** MEASURED 2026-08-20, iOS 26.5 sim, 8-core Mac, CoreGraphics,
   six layers at 2048×1024, 96.7 % idle (`testHowASandwichRebuildSplitsBetweenFullAndTheTwoHalvesAtTheOwnersCanvas`),
   then re-taken after 9(b) (two runs, 79–81 % idle):

   | term | before 9(b) | after 9(b) |
   |---|---|---|
   | snapshot, memo cold (a playback/scrub tick) | 78.2 ms | 23.9 / 21.2 ms |
   | snapshot, memo warm (a layer switch) | 0.1 | 0.2 |
   | `composite(full)` | 11.0 | 11.4 / 11.5 |
   | `composite(below)` | 6.7 | 6.6 |
   | `composite(above)` | 4.5 | 4.4 |
   | the three together | 22.2 | 22.4 / 22.6 |

   Lazy halves would have cut 11.2 ms (~11 % of a ~100 ms tick, off main); after 9(b), half the composites and a quarter of a
   ~22 + ~22 ms tick — but the background rebuild now **fits inside 41.6 ms**, and the price (a stroke whose first frames
   have no ink) is unchanged. (The earlier "6 × 2.4 + 7.0 ≈ 21 ms" INFERRED estimate was about composites, not the tick.)
   Revisit only if a document misses the budget (4096², or the iPad's ~1.3×).
5. **Render-size hint — done** (`RenderSizing.fitting`, `RenderRequest.renderSize(fitting:within:)`, thumbnail composite only).
   The save's composite went 2048×1024 → 320×160 (**41× the pixels**: 2,097,152 for 51,200; at 4096², 16.8M for 102,400),
   asserted by `testTheProjectThumbnailCompositesAtTileSizeRatherThanCanvasSize`. Six faded levels cost 1071.7 ms against
   41.6 ms flat (~25×; MEASURED 2048² CoreGraphics, no device/Release provenance). The hint is a **bounding box**, clamped at
   1×, with the one fit rule `ThumbnailRenderer` uses; the two tiles are compared by mean channel difference.
6. **`MaskResolver.clearCache()` on memory warning — done** (`MaskCache.init`; ≤16 MiB at 2048×1024, INFERRED; ≤128 MiB only
   at 4096²). Test pairs a same-object control with a different-object miss. Now routed through `MemoryPressure`.
7. **Merge `tmp/onion` — done** (`c97ee93`). Its memory budget joined item 13's reconciliation.

### Tier B — measure before building (all done)

8. **2048×1024 case in the live-preview perf test — done** (inside
   `testTheLayeredLiveStrokePreviewCostsWhatTheRasterPathCosts`). Measured 8.0 ms against the two-point fit's 10.2. This
   path is CPU-side; the sim lands within 14 % of the iPad 9. The frame-rate claim needed the owner's device (since given).
9. **Instrument project open; decode off `@MainActor` — all three stages done 2026-08-20.** All MEASURED on sim `perf9-1`
   (iPad Pro 13" M4, iOS 26.5, 8-core Mac, Debug, CoreGraphics, 2048×1024); before at 96.7 % idle, after at 79–81 % (the
   unchanged thumbnail walk, 96.3 vs 90.1/92.1 ms, puts the error bar at 5 %).
   - (a) `ProjectStore.LoadProfile` / `testWhatOpeningAMultiCelProjectCosts` (4 layers × 8 cels): 303.6 ms = 207.3 decode +
     96.3 thumbnails, 9.5 ms/cel; ~1 s at 100 cels, ~1.2 s on the iPad 9 (INFERRED).
   - (b) `PixelOps.parallelMap`; `ProjectStore.loadInBackground` (`load(from:)` still blocks for tests). Alternated in one
     run: decode 32 cels 162.0 → 41.6 ms (**3.89×**); flatten 6 cels 58.9 → 15.0 (**3.92×**); peak 349 → 373 MB (+7 %,
     asserted). Snapshot cold 78.2 → 23.9/21.2 ms. **On the iPad 9 the flatten fan-out is worth 1.41×**, not ~3.9× (MEASURED
     2026-09-02, Release, iOS 26.5.2: serial 22.0 vs parallel 15.6 ms over 6 cels, `activeProcessorCount = 6`, 2P+4E) —
     never quote the ~3.5×/3.9× as a device figure. `renderSources` is now `leafSnapshots` (main, no pixels) +
     `FrameRecipe.resolveSources` (off main). Device `snapshotCold` 36.3 ms of a 41.6 ms budget plus a 70.3 ms re-render
     at pen-up sized RENDER stage 2.
   - (c) Thumbnails after the canvas (`backfillMissingThumbnails`), 32 cels: decode 207.3 → 53.5 ms (cold), inline
     thumbnails 96.3 → 0, total **303.6 → 53.5 ms** (9.5 → 1.7 ms/cel; **5.7×**; ~0.95 → ~0.17 s at 100 cels, INFERRED);
     thumbnails afterwards 23.8/24.3 ms. Cold 53.5 vs warm 39.4 ms (fresh bitmap per cel; ~280 vs ~130 under load).
     Rules: cel order preserved explicitly; each thumbnail install re-resolves layer/cel by id and compares
     `LayerContentVersion` (a stale thumbnail is worse than a missing one). Confirmed on the iPad 9 (2026-08-21,
     `38e22c6`: "no issues").
10. **Mode 3 eraser (`cutToIntersection`) drag cost — HISTORICAL BASELINE, MEASURED 2026-08-20** (sim `perf1012-1`,
    CoreGraphics, 14–60 % idle; `testCutToIntersectionLiveDragCostPerSample`, 200 strokes/~150 elements, 334 samples):
    cache hit **0.0 ms** × 284, `.cut` full re-stamp **94.6 ms** × 50 (114.7 ms in a contended full run). O(total dabs),
    independent of canvas size. A bounded replacement window now covers the ordinary single-cel path (candidate; not
    performance-qualified then); universal erase and refused windows keep the full render. No crash attribution.
17. **Mode 2/4 live preview — bounded ordered display-list rendering** (the post-edit list through the admitted damage
    window). The old span-and-cap scratch benchmark measured a removed implementation and is not valid.
    `testCutPointsBoundedNativeWindowPreviewCostPerSample` reports per-sample time, window pixels and dabs (200 strokes, no
    cap) and asserts committed pixel parity and no full-canvas/duplicate scratch. Not yet run at filing; no device profile.
15. **Save instrumented, then the encode fanned out — done 2026-08-20.** MEASURED on sim `save-gallery-1` (iPad Pro 13" M4,
    8-core Mac, Debug, CoreGraphics, 2048×1024, raster cels; 93.7 % / 93.3 % idle; `ProjectStore.SaveProfile`,
    `testWhatLeavingToTheGalleryCosts`).

    | leaving, 4 layers | 8 cels | 16 cels | 32 cels |
    |---|---|---|---|
    | what the artist waits for (serial) | 126.1 ms | 270.3 ms | 480.3 ms |
    | ms per cel | 15.8 | 16.9 | 15.0 |
    | snapshot (main) | 2.8 | 3.2 | 2.5 |
    | per-cel walk | 117.1 | 242.5 | 467.3 |
    | — `pngData()` | 114.2 | 235.7 | 455.2 |
    | — `Data.write` | 2.7 | 6.4 | 11.7 |
    | validate + stash + rename + prune | 3.7 | 6.9 | 7.8 |
    | **over cores** | **72.4** | **65.2** | **117.1** |
    | ms per cel, over cores | 9.1 | 4.1 | 3.7 |

    O(cel count) (a busier run, 64 % idle: 15.8/15.1/15.2); `pngData()` 95 %, I/O 2 %, atomic swap 1.6 %. At 100 cels ~1.50 →
    ~0.37 s (INFERRED; ~1.95 s on the iPad 9 before). Alternated three times in one test: **500.3 vs 96.2 ms (5.20×)**, peak
    283.8 vs 284.3 MB, `activeProcessorCount` 8; 4.1× at 32 cels in the table; snapshot 2.5 → 2.2, swap 7.8 → 7.4 as control.
    `pngData()` summed across workers rises 455.2 → 734.4 ms (CPU-seconds 1.6×). On the iPad 9 a 100-cel save is 0.4–1 s
    (INFERRED, unmeasured, §6). The ~150-cel reading of the owner's "~3 s" is refuted (item 14); leaving is instant on the
    iPad (`38e22c6`). Rule: manifest cel order comes from the job list, not completion order
    (`testEveryCelsPixelsAndOrderSurviveTheParallelWrite`; `testSavePngEncodeFanOutIsWorthIt`). The unchanged-cel memo this
    item declined was built for the autosave (§19, §5; `SaveProfile.pngsReused`).

### Tier C — all closed 2026-08-20; device pass 2026-08-21

11 and 12 shipped, 13 shipped, 14 measured and declined (then re-opened). Items 9, 11, 13, 15 are confirmed on the iPad 9
in Release. Item 16 came from the owner, not the ranking: a ~100 ms per-touch-move path invisible to all fifteen items —
**an O(elements) cost on a per-input-event path is invisible to every area-scaled benchmark** (second time, see item 10).

11. **`.overlay` vector scratch on its own layer — done** (`VectorPreviewPlan`, `StrokeCanvasView.scratchView`). MEASURED
    2026-08-20, sim/CoreGraphics, 93.6 % idle, both shapes in one run, per dab:

    | canvas | raster path | before | after | speedup |
    |---|---|---|---|---|
    | 2048×1024 (owner's) | 2.1 ms | 8.0 | **2.2** | 3.6× |
    | 2048² | 2.4 | 16.1 | **2.5** | 6.6× |
    | 4096² | 3.6 | 47.1 | **3.9** | 11.9× |

    Ceiling at 4096² 21 → 253 fps. Reproduced inside the fast tier (96.7 % idle): 7.4 → 2.2, 14.3 → 2.4, 44.2 → 3.2 ms,
    23 → 309. **Confirmed on the iPad 9** (2026-08-21, `38e22c6`: "17fps is gone… 60fps"). On this CPU-bound path the sim is
    within 14 % / 2 % of the device (47.1 vs 53.8 at 4096², 16.1 vs 16.4 at 2048²) — not a general device factor. Guards:
    `VectorPreviewPlan` has no case for the old composite, `VectorPreviewPlanLogicTests` walks all 12 inputs,
    `VectorEraserUITests` asserts which roles publish live frames.
12. **Purge compositor and flatten caches on backgrounding — done** (`didEnterBackgroundNotification` in
    `CompositorMetalEngine` and `PixelOps.RasterizeCache`; now the `MemoryPressure` seam). Win up to ~384 MiB off the
    background footprint (INFERRED, occupancy never measured). Jetsam was disconfirmed (§2 item 1), so this is hygiene, not
    a bug fix. Cost: one cold composite on return, ~53 ms (MEASURED iPad 9, 2048², six layers: 108.1 ms cold vs 54.8 warm).
    `testEnteringBackgroundPurgesTheUploadCacheAndTheRasterizeCache`.
13. **Device-scaled `UndoHistory.maxCost` — done** (`UndoBudget.maxCostBytes` = `min(max(physical/16, 64 MiB), 768 MiB)`,
    deliberately not calling `CompositorBudget` so a test override cannot move it; `testTheThreeLargeBudgetsRunOnOneRule`).
    The original five budgets at 2048×1024 on the iPad 9 (INFERRED arithmetic; seven since RENDER stage 7, see
    `testTheSevenBudgetsSumToLessThanTheJetsamCeilingOnTheOwnersDevice`; since TODO 18 one `MemoryBudget`, §37):

    | budget | rule | before | after |
    |---|---|---|---|
    | `CompositorBudget.textureBudgetBytes` | physical/16 | 192 MiB | 192 MiB |
    | `PixelOps.rasterizeCache` | borrows it | 192 | 192 |
    | `UndoHistory.maxCost` (user data) | literal → physical/16 | 300 | 192 |
    | `MaskResolver.cache` | 8 entries, 1 B/px | ~16 | ~16 |
    | `OnionSkinBudget.residentBudgetBytes` | literal | 64 | 64 |
    | sum | | 764 | 656 |

    At 4096² the mask row is 128: sums 876 / 768. The ~700 MiB arithmetic is ceilings added together, never observed full: a defensible steady state is ~250–450 MiB,
    and the budgeted half of the app is the smaller half. A drawn raster cel is 6.558 MiB (MEASURED). The three big budgets
    share one rule; mask and onion do not scale because their question does not.
    Undo cost MEASURED 2026-08-20 (`tierc-1`, Debug, 95.9 % idle, `testManySmallStrokesAllStayUndoableWithinTheBudget`):

    | step | cost | at 300 MiB | at 192 MiB |
    |---|---|---|---|
    | small stroke (cropped dirty rect) | 17,680 B | ~17,800 | ~11,400 |
    | canvas-spanning stroke, 2048² | 24.9 MB | 12 | 7 |
    | whole-cel op, 2048×1024 (INFERRED 16 MiB) | 16 MiB | 18 | 12 |

    `trimUnderMemoryPressure()` halves the budget, trims the oldest, restores the budget — undo was the only budget with no
    warning response (96 MiB retained ≈ 6 whole-cel ops on the iPad 9). **Ruled by the owner, 2026-08-21 (OWNER-STATED):
    192 MiB and trim-to-half are both right.** The subscription is a per-document `cancellables`, not a process observer.
    Whether a real session hits any cap is unmeasured (§6). Nine cases in `MemoryBudgetLogicTests`.
14. **Raster-cel residency — re-opened and re-scoped 2026-08-21; eviction DECLINED, the cheap half SHIPPED 2026-08-22.**
    `RasterLayerTexture.init` allocates a canvas-sized context per loaded cel, with no eviction (unlike the vector tier,
    capped at 12 cels).
    - **MEASURED** (`tierc-1`, iPad Pro 13" M4 sim, Debug, 24 cels at 2048×1024,
      `testWhatOneDrawnRasterCelCostsResidentAtTheOwnersCanvas`): **6.6 / 6.6 MiB** a drawn cel (first/second half; arithmetic
      8.0), `renderToUIImage()` memo 0.0; unchanged at 3.7 % and 95.9 % idle. Corrections: it is **6.558 MiB** (787 MB ÷ 120,
      both MiB), and that is the *stamping* path (~82 % of rows touched); the *load* path touches every row, 8.0 MiB
      (INFERRED, never measured). Real occupancy at six layers is 48 MiB of 192, onion ~6 of 64, mask ~0.
    - **The owner's device, read over `devicectl`:** across 25 packages (live, Backups, Trash) **the largest has 4 cels**;
      the live projects have 1 each (`Untitled`: 1 vector layer, 1 cel, 12 frames). **OWNER-STATED intention** (not a count
      of anything that exists): 100–200 frames × 3–5 drawn layers = 300–1000 drawn cels. A forward requirement, not a fire.
    - **Evicting primary data stays DECLINED**: three designs (windowed backed by the package; a write-back LRU budget;
      never-decode materialisation) each led, under adversarial review, to **silent artwork loss in existing code**:
      `hasContent` is read by `flipCanvas`/`setCanvasPadding`, which then clear history (off-window cels read as blank);
      write-back keys safety by cel UUID while `applyCelChange` rebinds textures by version.
    - **Shipped: a cel with no raster content writes, loads and allocates none.** The device's `Untitled 2` (2048×2048, 3
      cels) held three identical 73,558-byte fully transparent PNGs and 16 MiB contexts. Rules: the predicate is
      **the bitmap existing** (`hasContent`), never a pixel scan or stroke count; `CelManifest.rasterOmitted` is a new
      optional key while `rasterFileName` stays non-optional (its absence is what makes PencilKit-era manifests skip);
      `validateProject` learned the key in the same commit (it gates the atomic swap; otherwise every save would be trashed
      while reporting success); legacy blank PNGs are healed by an exact alpha scan after load (`strokeCount` 0, so
      `isCertainlyBlank` works). An allocated-but-transparent bitmap is still written (the conservative direction).
    - **MEASURED 2026-08-22** (`rasteromit` sim, Debug, 60 vector-only cels, 3 layers at 2048×2048, three samples each,
      alternated; `testWhatAVectorOnlyDocumentCostsToSaveAndLoad`):

      | | before | after |
      |---|---|---|
      | package on disk | 6.9 MB | 4.6 MB |
      | `_raster.png` | 2.3 MB, 60 files (34 %) | 0 |
      | PNGs per save | 60 | 0 |
      | save, awaited | 645/648/540 ms | 188/192/240 ms |
      | per cel | 10.7/10.8/9.0 ms | 3.1/3.2/4.0 ms |
      | `phys_footprint` after load | 3317.1/3317.6/3319.5 MB | 1865.1/1865.3/1865.7 MB |

      ~1453 MB, **~24.2 MB a cel** (16 MiB of it the context). Load wall clock did not move (4579/4720/5577 → 6183/6010/4939
      ms, 5.2 % idle after) — read bytes and footprint, not the clock.
    - **Unmeasured:** the iPad 9's real pre-jetsam ceiling (~1.4 GB traces to the word *"perhaps"* in a doc comment, hard-coded once as `1400 * mib`); the
      load-path slope; whether the memory compressor absorbs cold cels (`phys_footprint` counts compressed pages at
      compressed size — the one term that could change the answer by a factor).
16. **Vector-layer Move drag — MEASURED and FIXED 2026-08-21** (owner: *"Move is extremely slow, reducing FPS to 5fps"*).
    Per touch-move it rasterized every element twice plus a multi-megapixel alpha scan. MEASURED on `move-overlay-1` (iPad
    Pro 13" M4 sim, Debug, 60 samples, 12 strokes, 2048×1024, arms alternated; `testWhatOneSampleOfAMoveDragCosts`):

    | per sample | run 1 | run 2 (66 % idle) | run 3 (whole fast tier) |
    |---|---|---|---|
    | before | 107.8 ms | 96.1 | 99.9 |
    | after | ~0.000 | 0.002 | 0.003 |
    | fps ceiling before | 9 | 10 | 10 |
    | control: cold `render()` | 41.7 | 39.3 | 40.0 |

    Against the owner's 5 fps on the A13: within a factor of two — not a device multiplier (§1's ~1.3× still governs).
    Fix: (a) `VectorCanvas.contentVersion` (not bumped by `setTransform`) memoizes `localContentBounds()`
    (`testTheLocalContentBoundsMemoSurvivesATransform`: 60 samples, 1 rasterize); (b) the live drag re-poses the rendered
    image with `current · base⁻¹` conjugated for `UIView.transform`'s anchor and rasterizes once on lift — now carried by
    the vector float (`beginVectorFloat`/`updateVectorFloat`/`endVectorFloat`; the whole-layer trio was removed, `d8d7ba8`).
    `testTheLiveViewTransformShowsWhatARerenderWouldHave` pins the mapping (the first draft had it backwards). Not a frame
    rate; device unconfirmed (§6).

---

18. **Where a canvas resize's time goes — MEASURED 2026-08-28; the vector optimisation is DECLINED** (owner: a resize may
    block *"as long as the user knows its loading"*). On disk a resize forces no re-encode of stored coordinates (item (8)
    is a save-time codec; only lasso move calls `markedPrecise()`); the cost is in memory, where samples are `CGFloat`.
    **Current-state note (2026-10-26):** the figures time the older synchronous walk; resize now prepares durable raster
    outputs on a serial worker before an atomic landing, announces known-costly work early and any preparation still pending
    after 0.2 s; no new timing claimed. MEASURED (Debug sim, 57.3 % idle, best of three; 4 layers × 8 cels, 2048×1024 ↔
    1024×512 out and back, 190 strokes × 46 samples a cel;
    `testWhereACanvasResizeSpendsItsTimeOnAVectorDocument`):

    | document | mode | whole | vector arm | raster arm | remainder |
    |---|---|---|---|---|---|
    | blank raster tiers (the owner's shape) | crop/expand | 56.0 ms, 0.9 ms/cel | 54.5 ms, 97 % | 0.1, 0 % | 1.4, 3 % |
    | | scale-to-fit | 56.4 ms, 0.9 ms/cel | 54.1, 96 % | 0.1, 0 % | 2.2, 4 % |
    | inked raster tiers | crop/expand | 280.2 ms, 4.4 ms/cel | 54.3, 19 % | 231.3, 83 % | ~0 |
    | | scale-to-fit | 562.2 ms, 8.8 ms/cel | 53.8, 10 % | 524.4, 93 % | ~0 |

    (Remainder 0–4 %. `ProjectStore` was not a term of that walk.) **The 3–4 s figure is a raster figure**: with blank
    tiers (which the load heal makes `.empty`) a resize is 0.27 s at 300 cels and 0.89 s at 1000 (INFERRED), against
    3.0–4.0 s and 9.9–13.3 s on the raster fixture; `fillImage`/`bakedImage` add redraws, so blank is a floor.
    Inside the vector arm (crop/expand, blank): floor (identity early-out) 0.1 ms; allocation churn **46.0 ms (84 %)**; the
    maths **8.3 ms (15 %)** (7.3–10.8 vs 45.7–59.0 over 12 rows). The cost is `stroke.samples.map` minting 190 arrays a cel.
    **Declined** (see §5); if ever wanted, mutate samples in place inside `drawn(_:through:widthScale:)`, minding who still
    holds the old canvas. LAYER_TRANSFORM.md §9.6's **8,714 samples** has no traceable provenance — do not quote it as
    MEASURED (the fixture used 190 × 46 = 8,740).

---

## 4. The onion-skin device re-run (2026-08-18)

The question: the earlier 1302 ms / 190 ms onion-skin figures were MEASURED on the iPad 9 in Release for a composite sized
to 2508² on a 4096² canvas — right numbers, wrong document. Re-run on current `main` (`tmp/onion` rebased) at the owner's
2048×1024, with 4096² as the stress case. **All figures MEASURED, owner's iPad 9, Release, 2026-08-18, ms per composite:**

| Resolution setting | composite size | 2 skins | 10 skins |
|---|---|---|---|
| **Owner's canvas, 2048×1024** ||||
| Full | 2048×1024 | 37.4 | 237.1 |
| Half | 1024×512 | 9.4 | 59.8 |
| Quarter | 768×384 | 5.4 | 33.9 |
| **Stress case, 4096×4096** ||||
| Full | 4096×4096 | 311.3 | 1953.8 |
| Half | 2048×2048 | 79.9 | 486.2 |
| Quarter | 1024×1024 | 19.3 | 120.6 |

(Quarter is 768×384, not 512×256, because the fraction is floored at a `readableFloorEdge` of 768 px, the measured
readability cliff.)

- The old `skins5 > skins10` inversion was a cold CPU: `skins5Cold = 98.8 ms` against `skins5 = 56.2 ms` warm; the warm
  series is monotonic — 6.1 / 56.2 / 118.8 ms for 1 / 5 / 10 skins.
- The device is ~1.3× the simulator for this workload (the six paired ratios are in §1).
- **Onion composite cost is calculable:** ÷ (composite megapixels × skin count) gives **11.5 ms per megapixel per skin at 10
  skins, 9.2 at 2** (~3 % spread across both canvases and all resolutions). Size a new configuration with that constant, not
  a new run. The per-skin cost *rises* with skin count (a 25 % spread, superlinear); nobody has measured why.

**Consequence:** Full at ten skins is 237 ms at the owner's canvas, a visible stall on every scrub tick (what the owner's
ruling on a UI warning for Full is about); Half and Quarter are comfortable. The "Half + 10 skins at 4096² fits only ~3
cached sources" thrash is 4096²-only (at 2048×1024 a Half entry is ~2 MiB rather than ~16, so ~32 fit rather than ~4) and
is not a merge blocker.

---

## 5. What not to do

Naming the work that is not worth doing was an explicit requirement of this investigation, and it is
the half a future session is most likely to discard. It carries the same weight as §3.

**Do not tune `CompositorBudget` or `textureBudgetBytes`.** At 2048×1024 six canvas-sized textures are
48 MiB against a 183.7 MB budget. The admission valve never fires, and the strip planner that spends
the same number answers "one strip" — the unstripped path verbatim, no window, no apron, no crop.
Every number that forced any of it into existence is 4096² arithmetic.

**Do not re-derive a problem from the flatten memo's "1.61 GB at 4096²" comment**
(`PixelOps.swift:120-124`). It is historical and already superseded by the byte bound the same
comment describes. At 2048×1024 the 24-entry cap and the byte budget coincide exactly at 192 MiB — no
cliff, no thrash.

**Do not treat `tmp/onion`'s cache-thrash note as a merge blocker.** See §4.

**Do not generalise the non-native-pixel-format entry into an app-wide BGRA /
`premultipliedFirst` contract change.** [BUGS.md](BUGS.md)'s own proposal is narrow and stays narrow
— `bgra8Unorm` for the two accumulator textures — and the temptation this note exists to head off is
reading it as "`premultipliedLast` is wrong". It is not a Metal-path defect.
`CoreGraphicsCompositor.makeImage` (`Compositor.swift:961-967`), `CompositorMetalEngine.readBack`
(`MetalCompositor.swift:865-881`) and `RasterLayerTexture` (`:194`) all choose it deliberately, and
`RenderRequest.swift:69-75` says why: both backends normalise to one layout so their output can be
compared byte for byte, which is the premise the whole parity suite rests on. Changing every producer
at once means re-establishing that premise for a benefit nobody has confirmed exists. The cost is
UNMEASURED at any resolution and scales with area, so the 4K framing overstates it eightfold. **Run
the Instruments "Color Copied Images" pass first** — minutes on the device. Schedule nothing, not
even the narrow version, until it comes back positive and non-trivial. Acting on an unmeasured
inference is this project's documented failure mode.

**Do not re-introduce a translation-only `VectorCanvas._transform` to make crop/expand cheap.** It is
the natural reading of the owner's *"resizing … shouldnt change the origin point and thus none of the
stroke data"*, it is what `resized(to:offset:)` did until TODO item (12) stage 3, and item 18 above
prices what it would buy: 100% of a 0.27 s operation at 300 cels on a real document, in Debug, on a
path the owner has ruled may block. **It does not even buy that**, and that is the part worth keeping:
`VectorCanvasData.init(from:canvas:)` bakes any carried transform through
`VectorCanvas.mapping` on **encode** and writes `transform = []` (`VectorLayer.swift:3426-3444`), so
the walk is not removed, it is *moved to the next save* — off a path the artist was told is loading
and onto one item 15 fought for milliseconds on, with the save's cost now silently depending on
whether a resize happened. [LAYER_TRANSFORM.md](docs/LAYER_TRANSFORM.md) §10 carries which of that
document's three defects come back with it (A and C do; B cannot) and the two further costs — the
item (8) encoder quantises about the *canvas* centre, and `bakePreciseStrokes` snaps onto that same
grid, both of which are wrong by `d` the moment stored geometry stops being canvas geometry.

**Do not adopt predicted touches as part of a performance pass.** `event.predictedTouches(for:)`
appears nowhere in the app (grepped, zero matches), and it makes nothing faster — it hides latency. On
a fixed-60 Hz iPad 9 with a 1st-gen Pencil that is roughly one frame of apparent lead, unquantified
here. It adds state to the touch path where a mistake shows up as ghost ink or dropped tail segments,
which no headless test would catch. Scope it separately if the owner reports ink feeling laggy
independent of frame rate.

**Do not chase these; all were checked and ruled out.** `activeCelIndex(inLayer:atFrame:)`'s linear
scan (`CanvasManager+Timeline.swift:12-15`), the per-cel 120×120 layer-panel thumbnail,
`resolveLiveMask`'s native resolution (correct — it clips a natively-rendered stroke view), gallery
listing, and startup. `runStartupMaintenance` is already `Task.detached` off-main and uses `clonefile`
COW clones; `validateProject` reads an 8-byte PNG magic, not a decode; backup rotation uses
same-volume renames. None is a multi-second stall at any realistic scale.

**The dirty-tracking save — declined for the gallery exit on 2026-08-21, built for the autosave on
2026-09-17.** The 2026-08-21 argument was that skipping unchanged PNGs is the data-loss class of
risk — a dirty check that is wrong once silently drops artwork — and that one save per gallery exit
was already instant, so the risk bought nothing. TODO (76) changed the second half: a save every
thirty seconds cannot re-encode fifty PNGs each time. The first half stands and shaped what was
built (§19): `ProjectStore.PackageLedger` matches a cel by a **weak** reference to its texture and
its version counter, never by an address; it clones the file the previous save wrote rather than
memoizing bytes in memory; every mismatch, missing file or failed clone falls through to the encode;
and a save that does not land empties the ledger. What it must never do is write different bytes for
a cel nobody touched, and `AutosaveLogicTests` compares the cloned file with the one it replaced.

---

## 6. Open questions

### Answered

| question | answer |
|---|---|
| Is the "freeze on return" a jetsam kill or the app's own main-thread work? | **The app's own work** (owner, 2026-08-18: *"Exactly where I left off"*, so never killed). §2 item 1; items 12–14 lose their jetsam urgency. |
| Why 17 fps when the area model predicts ~98? | **The report was taken at 4096×4096** (2026-08-18). The area model holds. Ask before building: the owner's behavioural report has three times beaten an agent reading code. |
| What does opening a real project cost? (2026-08-20, item 9(a)) | MEASURED **303.6 ms** for 32 cels at 2048×1024 (207.3 decode, 96.3 thumbnails, 9.5 ms a cel; ~0.95 s at 100 cels, INFERRED), against a standing guess of 1–3 s. Now 53.5 ms (~0.17 s). |
| What does one cel's PNG encode cost? (2026-08-20, item 15) | MEASURED **14.2 ms**, **95 % of the gallery-exit wait** (455.2 of 480.3 ms on 32 cels; file I/O 11.7, atomic-swap 7.8, so the write is 2 %). Wait **15.0 ms a cel**, flat 8–32 cels. Now 117.1 ms for 32 cels. The device's real projects hold 1–4 cels, not ~150. |
| Does the 4096² document still draw at 17 fps? (2026-08-21) | **No** — owner, Release `38e22c6`, iPad 9: *"17fps is gone, good job. 4k screen displays full 60fps when painting."* |
| Does leaving to the gallery still feel like ~3 s? (2026-08-21) | **No**: *"leaving the gallery is instant."* |
| Opening a project; timeline cel blocks arriving blank? (2026-08-21) | *"no issues."* Item 9(c)'s behaviour change accepted. |
| The lasso on the two named device scenes (2026-08-21) | *"lasso fill works."* All seven device checks of that pass answered; the four originally reported bugs confirmed fixed on hardware. |
| How many drawn cels does the owner's document carry? (2026-08-21) | Two answers that disagree: OWNER-STATED intent 300–1000 drawn cels (100–200 frames × 3–5 layers); MEASURED over `devicectl`, the largest of 25 packages has 4 cels, the two live projects 1 each. See item 14. |
| How much does machine load change a figure? | Worse than "slower": `saveForReference` 863 ms idle, 988 ms with two other suites, 3187 ms with three; decode cold/warm gap 1.4× idle, ~2.2× contended. **A number taken under contention is about a different thing.** Run `pgrep -fl xcodebuild` and `top -l 2 -n 0 -s 2` first and state what they said. |
| Is an in-between frame's 1.86× acceptable? (2026-08-29) | **Yes, OWNER-STATED** (§7). The 24 fps budget belongs to the prebake; do not re-litigate the live path. |

### Still open

- **Does a Move drag on the iPad now run at frame rate?** Item 16's 96–108 → 0.002 ms figures are Debug simulator; the 5 fps
  was Release on an A13. *Measure:* the owner drags a vector layer with Move on a real document (a Release build of `main`
  for a figure). The same run answers whether the handles are findable with a fingertip at their working zoom.
- **Does Core Animation pay for the non-native pixel format, and where** (background IOSurface conversion, lazy decode at
  commit-prepare, or nothing)? *Measure:* one Instruments "Color Copied Images" pass on the device. Until then see §5.
- **Does undo history approach its cap in a real session?** Empirical only, gates nothing: **OWNER-STATED 2026-08-21** that
  192 MiB (~12 whole-cel operations) is the right budget and trimming to half (~6) on a memory warning is right (item 13).
  `UndoHistory.currentCost` exists to sample it; nobody has.
- **Does the prebake play at 24 fps?** It exists (§7); not taken on the device.
- **§7's four rows re-taken in Release on the device** — 1.86× is a Debug ceiling; do not design against it.
- **Real cache occupancy at background time** (item 12's ~384 MiB is a ceiling). *Measure:* sample `residentBytes()` and the
  upload-cache counters just before backgrounding, on the device.
- **Is one save on the way out still a felt pause?** Tier A made it one save with a 320×160 composite. *Measure:* the owner
  switches away from a real document and says.
- **Item 14's three unmeasured terms:** the iPad 9's real pre-jetsam ceiling (~1.4 GB traces to "perhaps" in a
  `Compositor.swift` comment, hard-coded once in `MemoryBudgetLogicTests`); the residency slope on the *load* path; whether
  the iOS memory compressor absorbs cold cels (could move the answer by a factor).

---

## 7. What engaging the compositor on an in-between costs (2026-08-29)

The question: `isSandwichEngaged` refused whenever any active cel carried an interpolation recipe, so blend modes, effects
and mask clipping were silently off on in-betweens. `renderSources` flattens `DerivedCelContent` as of `531cb0a`, so the
refusal was removable; this is its cost. **MEASURED 2026-08-29**,
`PerfBaselineTests.testWhatEngagingTheCompositorOnAnInBetweenCosts`, iPad Pro 13" (M4) **simulator**, Debug,
`.automatic`, canvas 2048×1024, three layers with one `.multiply`, cold forward scrub across six in-between cels,
`rasterizeCache` cleared per arm, 61 % idle; median of three runs, spread under 4 %.

| per frame of the scrub | ms | what it is |
|---|---|---|
| in-between, **before** | **24.5** | one ARAP evaluation for the layer host (compositor refused) |
| ordinary frame, same document | 53.8 | snapshot + three composites then; a rebuild is two composites now (RENDER §3.6), so an upper bound |
| in-between, sandwich only | 74.2 | + the composite's own evaluation of the in-between (+20.4) |
| in-between, **after** | **100.2** | + the host's evaluation of the *same* in-between again (+26.0) |

**+75.7 ms per in-between frame; 1.86× an ordinary frame.** Frames joined a bill the document already paid elsewhere; a
document with no blend, effect, mask or node never engages (`needsCompositorOnCanvas`). **These are not device figures,
and neither is the ratio**: each row mixes a Swift half (ARAP, lattice warp, `BrushStamper` — heavily penalised in Debug)
and a CoreGraphics/Metal half (barely penalised) in different proportions, so 1.86× is a ceiling, not a constant. §1's
~1.3× does not rescue it. Only the ordering of the rows is safe; all four want re-taking in Release on the iPad.

### The ruling, and the reason — OWNER-STATED 2026-08-29

> *"if we are planning for this feature, then it is okay for things to take more than 1/24th of a second, including
> in-betweens. Of course if a smarter faster way is possible which doesnt require a lot of code, then sure. It's a minor
> worry though since if it prebakes and can play at 24fps after, then the original ask is covered."*

**The 24 fps budget belongs to the prebake, not the live path** (KEYFRAMES.md §2.25 — read it before optimising here). The
prebake (TODO (29)) exists — RENDER.md §3.5–3.7: the canvas at rest and playback come from LZ4 frames on disk through a
decoded ring; only the two mid-stroke halves are composited live. So this is a recorded, accepted cost, not an open
problem. It would become one only if the prebake did not play at 24 fps — **not measured on the device** (§10: a frame
reaches the screen in 1.5 ms at the owner's canvas, 24.6 ms at 4096²; whether the baker keeps up with a scrub is
unmeasured).

**The `t` slider gets a clause instead:** `setInterpolationT` rewrites `recipe.t` every tick and the derivation is in
`SandwichKey`, so `sandwichEngagesOnCanvas` disengages while `isScrubbingInterpolation` (a gesture clause, like a floating
Move piece or a latched lasso move); the blend returns on commit.

### The cheap win left open: the in-between is evaluated twice per frame

With the compositor engaged, **26.0 ms of the 100.2 renders an image nobody sees**: the layer host evaluates the
in-between and `updateSandwich` then blanks it, since `full` already contains that layer. `updateInterpolationPreviews`
renders the derivation for the host and `PixelOps.rasterize` renders it again for the snapshot (memos keyed differently:
`InterpolationPreviewKey` vs `RasterizeKey`). Two ways out, neither taken: **(a)** skip the host render while the sandwich
has it blanked (couples to sandwich state and must survive `updateSandwich`'s "trap 1" window) — the right move if taken
alone, ~26 ms of the ~76; **(b)** memoize `DerivedCelContent.render` — structurally better, a new canvas-sized cache, so
it belongs to whoever unifies the frame caches (LAYER_COMPOSITING §9.2, KEYFRAMES §4.6, TODO (29)), not a third cache here.

### The per-pass term

`makeSandwichKey` resolves a derivation per layer on every SwiftUI pass and compares identities (including fitted
lattices): **0.046 ms** build + equal comparison (MEASURED, same run, `keyPerSwiftUIPass`). Recorded, not optimised.

---

## 8. Playback at 24 fps — the ranked list (2026-08-29)

Owner's goal (with §2.25's ruling): *"Basically I want the app to be able to play in realtime even with in betweens... if a
smarter faster way is possible which doesnt require a lot of code, then sure."* Nothing here was measured for this item.

**Composited playback already misses 24 fps with no interpolation at all** (§2 item 5, 2026-08-20: a six-layer sandwich
rebuild at 2048² is 54.8 ms Metal / 64.7 ms CoreGraphics against 41.6 ms, iPad 9, Release; one rebuild in flight at a
time). In-betweens aggravate a recorded miss. A plan that only addresses §7's +75.7 ms leaves the goal unmet.

| # | the win | what is known | what it needs |
|---|---|---|---|
| 1 | ~~Stop rendering a frame nobody sees~~ **DONE 2026-09-06, §14** — the memo this row proposed would have bought nothing: playback of a keyframed move mints a distinct identity every frame, so every lookup misses. The fix is not to render when the host is blanked. | | |
| 2 | Play in-betweens at `.preview` quality (one stroked `CGPath` per stroke) | the tier is built and pinned (`InterpolationRenderLogicTests.testPreviewIsSubstantiallyCheaperThanFull`), selected only by `isScrubbingInterpolation`, false during playback | the model must know playback is running: the playback clock is `@State` on the timeline view (`AnimationTimeline.swift:13-14`) and hoisting it is also required by TODO (28) and KEYFRAMES §5. Preview quality in playback is visible — an owner judgement call |
| 3 | Skip the two composite halves only a stroke can see during playback | MEASURED 11.0 of 22.4 ms (§3 item 4b, declined twice for no visible ink on a stroke's first frames). Under the playhead no stroke starts, so that price does not apply (INFERRED) | same prerequisite as 2 |
| 4 | The 50 % Render Resolution knob does not reach the solve or the two canvas-sized vector renders: `DerivedCelContent.render` is canvas size always (`CelContentProvider.swift:55-60`, `PixelOps.swift:311-317`) | code fact verified | making the derivation resolution-aware is a geometry change; do not recommend the knob as a workaround |
| 5 | The one multi-frame cache that already holds in-betweens is too small: `PixelOps.rasterizeCache` keys on `DerivedCelContent.identity` (since `531cb0a`) but is FIFO, 24 entries under `textureBudgetBytes` (physicalMemory/16, = 192 MiB on a 3 GB iPad 9), shared with every cel, emptied on background and memory warning: ~24 frames of one layer, ~8 of three (INFERRED) | policy and sizes are code facts | size and scope the existing cache; reuse `evictDistantVectorRenderCaches`' distance-from-playhead policy (`vectorRenderCacheLimit = 12`) |

**What not to do.** Do not build KEYFRAMES §4.6's span cache for this — its scope line is the transformation layer and,
later, export, so it never covers interpolation in-betweens. Do not offer Commit or bake as the performance answer
(KEYFRAMES §2.9 and §6 forbid it).

**Owed:** §7's four rows re-taken in **Release** (harness `attrib_test_body.swift`, `attrib_test2.swift`,
`relperf_run.sh` survived in a session scratchpad); every figure from the abandoned attempt (0–34.8 % idle) is void.

---

## 9. The memory audit, measured on the device (2026-09-02)

Owner: *"is memory being allocated nicely? is there any things that are taking much more memory than they should if they
were made smarter? could there be performance gains by doing things a smarter way?"* Every row is MEASURED on the **owner's
iPad 9 (3 GB, A13), Release, 2026-09-02, at `41eafa9`** (build 1.0.43) unless another commit is named; the code measured is
byte-identical at `9c9d435`. The device's numbers: `physicalMemory` 2939 MB; `os_proc_available_memory()` at rest 1837 MB;
`CompositorBudget.textureBudgetBytes` **183.7 MB** (not the 192 of `3 << 30 / 16`); `UIScreen` 768×1024 pt at 2× (132
pt/inch). §13 is the later census of every site.

**1. The live-stroke window padded both axes by the longer one — LANDED.** Before: one screen inch of pen travel at fit
zoom held **283.1 MB** at 16383² and 4.4 MB at 2048², against a stroke box of 0.054 and 0.007 MB. `StrokeScratch.pad(held:wanted:)`
pads each axis by half its own extent. The INFERRED ~2.2 MB was optimistic; a simulation of the same gesture (300 dabs,
2816 pt, 16383²; it reproduces the device's 8617×8611 within 0.3 %) gives 8639×8638 → 8639×134, **284.67 → 4.42 MB**
(64×). Total copying 24.9 M → 1.14 M px at 0.98× the final window (was 0.33×); a 90° turn copies more (1.08 → 2.37 M px,
2048²) into a smaller window (6.16 → 5.68 MB) — simulated, not device. Padding only the leaving side is untried. Pin:
`BrushEngineLogicTests.testAStraightStrokeGetsABandAndNotASquare` (fails at 4564 vs a bound of 268 if reverted).

**2. Core Animation minified artwork with no mipmaps — LANDED.** A default 5-pt line minified to fit by point sampling
leaves **zero** ink at 4096², 8192², 12288², 800 px at 2048²; box-filtered it survives everywhere. Nine sites now use
`.trilinear` (host baked + fill tiers; stroke canvas picture, live scratch, float; sandwich and onion factories; shape
preview; lifted raster piece); `magnificationFilter` untouched; `SelectionOverlayView`'s collar keeps `.nearest` (pinned).
**Cost unmeasured** (mipmaps ~⅓ more texture, unbudgeted; the scratch rebuilds its chain per touch batch);
`CanvasLayerFilterLogicTests` pins the property only.

**3. Refit tolerance and dab spacing are in canvas points, so zooming out multiplies both.** `stampSpacing =
max(brushSize × spacingFraction, 1)`; one screen inch is `132/fitScale` canvas pt. Measured at Soft Round size 5 (1.0 pt
spacing, 0.5 pt record spacing) **with the `StrokeSampleGate` since removed** (BRUSH.md §12 stage 0; `StrokePathFit`'s 0.25 pt
tolerance is also canvas points, so at `fitScale` 0.047 the fit stops compressing — INFERRED):

| canvas | fit | canvas pt/inch | dabs/inch | stored samples/inch |
|---|---|---|---|---|
| 2048² | 0.375 | 352 | 352 | 704 |
| 4096² | 0.188 | 704 | 704 | 1408 |
| 8192² | 0.094 | 1408 | 1408 | 2816 |
| 12288² | 0.063 | 2112 | 2112 | 4224 |
| 16383² | 0.047 | 2815 | 2815 | 5631 |

Smarter: derive the **refit tolerance** from live canvas scale once per stroke (spacing must stay, or ink changes). Cost: a
zoomed-out stroke stays coarser when zoomed in, and registration and the vector eraser read the same samples. Owner: *"the
only thing id really be doing in a 16k canvas is idea boards where the drawings are small compared to the canvas"* — a 16k
fix is optional.

**4. Vector element undo charges 512 flat bytes.** `registerVectorElementsUndo` charges `(old.count + new.count) * 512`; a
`VectorStroke` holds `samples.count × 24` bytes: **16,896 bytes** per screen inch at 2048², **135,144** at 16383² (33× /
264× the charge). `UndoBudget` is not a ceiling for strokes. Smarter: charge sample bytes and `.image` pixels. (See §13.4.)

**5. Nothing counts what Core Animation holds.** Displaying one image in a `UIImageView` walked available memory 1841 →
1822 → 1772 → 1579 → 1259 MB across 2048², 4096², 8192², 12288² (marginal 19, 50, 193, 320 MB vs textures 16, 64, 268,
604 MB), on top of the `UIImage`; at 16383² it went back up to 1835 because nothing was displayed. A host presents
baked/stroke/fill views plus scratch and float; `CompositorBudget` bounds none of it. Smarter: nil blanked/empty views'
contents and count the rest (`setBlanked`'s doc records why not `isHidden`/`alpha`; keep the hit-testing note).

**6. The flatten memo holds a gigabyte at 16383².** `PixelOps.RasterizeCache.store` never evicts the entry it just stored
(`Services/PixelOps.swift:365-370`): 1.00 GiB against 183.7 MB, dropped only on background or a warning that never arrives
(item 12). Smarter: do not memoize an entry over budget on its own.

**7. The committed re-render is O(area) where the change is O(window).** One dab on an empty cel, `VectorCanvas.render()`:
3.7 ms at 2048², 5.1 at 4096², 17.4 at 8192², 43.7 at 12288², **143.5 at 16383²**; a bare fill 4.8 → 489.5 ms. Off main
since `7ada46f`. Smarter: keep the memo as a `RasterLayerTexture` and `composite(patch:at:)` the scratch window, falling
back for eraser, non-normal blend, removal/reorder/transform. Medium risk, the highest here: the predicate must match
`renderLocalContent`'s three isolation rules.

**8. A canvas-sized `CGBitmapContext` is lazily committed; a Metal shared buffer is not.** One dab into a 16383² tier and
read back: **0.9 ms** at every size (untouched pages never faulted), vs 489.5 ms filled edge to edge.
`MetalFillSession` takes ~34 bytes per canvas pixel of `.storageModeShared` up front (`Engine/MetalFillEngine.swift:300-318`):
544 MB at 4096², 9.1 GB at 16383² where `makeBuffer` returns nil (silent). A `w·h·4` column overstates CoreGraphics and
understates this.

**Not measured:** residency (`os_proc_available_memory()` did not move for a held 16383² image — void; use
`task_vm_info.phys_footprint`). **Owed on the device** (the iPad locked before the run): committed-render cost at a
realistic dab count; which `CGContext.draw` kills at 16383²; stage 2's off-queue pixels identical.

---

## 10. What a baked frame costs on disk and on the clock (2026-09-02)

The question (RENDER §5 stage 4e): measure the store's compression ratio and decode time on the device. Store:
`Engine/FrameBakeStore.swift`, LZ4_RAW over tight BGRA premultiplied-first rows behind a 64-byte header. Harness:
`PerfBaselineTests.testWhatOneBakedFrameCostsToCompressStoreAndDecode`, `…testWhetherAPerRowFilterBeforeLZ4WouldBuyAnything`.
Fixtures: **cel art** (six flat colours, hard polygons, real vector ink), **hold** (three strokes on transparency),
**painted** (two-axis gradient ±3 grain), **noise**. Byte counts are exact and build-independent; milliseconds are not.

### 10.1 Compression ratio — MEASURED 2026-09-02, exact (simulator and three device runs identical, `4e91777`, `84d2dff`)

| canvas | fixture | raw bytes | file bytes | ratio | branch |
|---|---|---|---|---|---|
| 2048×1024 | cel art | 8,388,608 | 154,199 | **54.4×** | LZ4 |
| 2048×1024 | hold | 8,388,608 | 61,955 | **135.4×** | LZ4 |
| 2048×1024 | painted | 8,388,608 | 5,639,767 | 1.49× | LZ4 |
| 2048×1024 | noise | 8,388,608 | 8,388,672 | 1.00× | raw |
| 2048×2048 | cel art | 16,777,216 | 250,947 | **66.9×** | LZ4 |
| 2048×2048 | hold | 16,777,216 | 108,529 | **154.6×** | LZ4 |
| 2048×2048 | painted | 16,777,216 | 11,287,430 | 1.49× | LZ4 |
| 2048×2048 | noise | 16,777,216 | 16,777,280 | 1.00× | raw |
| 4096×4096 | cel art | 67,108,864 | 917,046 | **73.2×** | LZ4 |
| 4096×4096 | hold | 67,108,864 | 443,573 | **151.3×** | LZ4 |

RENDER §2.8's premise holds and the ratio improves with size (stage 4a's 108.6× on a 512² rect was ~2× optimistic about
this document). INFERRED: 10 s of 24 fps cel art at 2048×1024 is 240 frames × 154 kB = **37 MB** (2.0 GB raw), so the
512 MiB ceiling holds ~an hour, more with content addressing (§3.3: one file per hold). **The pessimistic bound is
painted, 1.49×**: a gradient-heavy document fills the ceiling ~36× faster — diagnose "the bake is filling the disk" by
looking at the artwork first.

### 10.2 Encode and decode — MEASURED, owner's iPad 9, **Release**, Mac idle, 2026-09-02, at `84d2dff`

Medians of five (three at 4096²), ms. `decode whole` is `loadDecoded`; **`→ image` adds `makeImage()` and is the figure
the 41.6 ms budget is against.**

| canvas | fixture | encode whole | · BGRA convert | · LZ4 | decode whole | → image | · warm read | · cold read (`F_NOCACHE`) | · LZ4 | · makeImage |
|---|---|---|---|---|---|---|---|---|---|---|
| 2048×1024 | cel art | 12.8 | 1.7 | 3.0 | 1.5 | **1.5** | 0.1 | 0.1 | 1.3 | 0.0 |
| 2048×1024 | hold | 4.7 | 1.7 | 1.3 | 3.1 | **3.1** | 0.0 | 0.0 | 3.0 | 0.0 |
| 2048×1024 | painted | 34.8 | 1.2 | 25.9 | 8.3 | 8.3 | 1.0 | 1.5 | 6.6 | 0.0 |
| 2048×1024 | noise | 29.7 | 1.3 | 8.7 | 2.4 | 2.4 | 1.4 | 2.5 | — | 0.0 |
| 2048×2048 | cel art | 8.8 | 4.3 | 3.3 | 2.8 | **2.8** | 0.1 | 0.1 | 2.3 | 0.0 |
| 2048×2048 | hold | 7.9 | 3.5 | 2.4 | 6.1 | **6.1** | 0.0 | 0.1 | 5.9 | 0.0 |
| 2048×2048 | painted | 76.7 | 3.1 | 48.9 | 19.2 | 19.6 | 2.7 | 3.9 | 15.7 | 0.0 |
| 2048×2048 | noise | 69.7 | 3.3 | 19.0 | 5.2 | 5.0 | 3.3 | 5.7 | — | 0.0 |
| 4096×4096 | cel art | 31.0 | 12.8 | 12.6 | 10.3 | **9.9** | 0.1 | 0.2 | 9.6 | 0.0 |
| 4096×4096 | hold | 26.4 | 13.3 | 10.1 | 24.4 | **24.6** | 0.1 | 0.1 | 23.9 | 0.0 |

(`encode whole` exceeds its splits by 2–9 ms: `Data` assembly and the atomic write, which moved 6 ms between runs.)

1. §3.5's claim confirmed: an 8 MiB frame is **1.5–3.1 ms**, cold storage read 0.1 ms; only incompressible files pay a read
   (2.5 ms at 2048×1024, 5.7 at 2048²).
2. **Decode is proportional to pixels, not file size.** A hold (a quarter the file) decodes slower: 3.1 vs 1.5, 6.1 vs 2.8,
   **24.6 vs 9.9** at 4096². So the decoded ring's byte budget must count *decoded* bytes.
3. Every size fits a play interval: worst 24.6 of 41.6 ms (1.70×); before stage 4c 39.3–39.8 (1.05×). Play still must not
   decode on the tick.
4. **Stage 4c** (`DecodedFrame` wraps the `Data` in a `CGDataProvider`, removing two full-frame copies) bought:

   | canvas | fixture | `load` → `CGImage` at `4e91777` | `loadDecoded` + `makeImage` at `84d2dff` | |
   |---|---|---|---|---|
   | 2048×1024 | cel art | 4.0 | **1.5** | 2.7× |
   | 2048×1024 | hold | 5.0 | **3.1** | 1.6× |
   | 2048×1024 | noise | 6.7–6.9 | **2.4** | 2.8× |
   | 2048×2048 | cel art | 7.0–7.7 | **2.8** | 2.6× |
   | 2048×2048 | hold | 9.8–11.3 | **6.1** | 1.8× |
   | 4096×4096 | cel art | 26.4–27.4 | **9.9** | 2.7× |
   | 4096×4096 | hold | 39.3–39.8 | **24.6** | 1.6× |

   The old `CGImage` build was 1.6–2.6 ms at 2048×1024 and 15.3–21.5 at 4096²; the LZ4 column fell too (13.2 → 9.6 at 4096²
   cel art). The 0.0 ms `makeImage` is a *deferred* image — the cost of getting a frame ready for a layer, not of display
   (the rows are already BGRA premultiplied-first, Core Animation's layout, RENDER §3.5).
5. The encode's BGRA convert is **1.2–2.4 of 4.7–12.8 ms at 2048×1024**, 12.7–13.8 of 25.2–31.0 at 4096²; the
   `bgra8Unorm` change buys a fraction at the owner's canvas, ~half at 4096² (and removes the per-stroke-lift hitch) — not
   the ~2× a Debug run implied.
6. The bake is affordable: 5–13 ms of store per frame; a 240-frame scene under 3 s of encoding; painted/noise are 3–7×.

**What the Debug simulator said (iOS 26.5, pre-4c) — kept because the split came out reversed:**

| canvas | fixture | encode whole | · BGRA | · LZ4 | decode whole | · LZ4 | · CGImage |
|---|---|---|---|---|---|---|---|
| 2048×1024 | cel art | 19.0 | 8.8 | 9.7 | 9.8 | 8.9 | 0.8 |
| 2048×1024 | hold | 18.8 | 9.0 | 9.1 | 11.5 | 10.6 | 0.8 |
| 2048×2048 | cel art | 37.2 | 17.8 | 18.6 | 20.0 | 17.9 | 1.6 |
| 4096×4096 | cel art | 145.6 | 70.9 | 72.9 | 78.7 | 72.1 | 6.9 |
| 4096×4096 | hold | 145.7 | 72.2 | 71.2 | 90.5 | 84.2 | 6.7 |

At 2048×1024 cel art, LZ4 decode went 8.9 → **1.4** ms on the device (6.4× faster, unexplained) while the `CGImage` build
went 0.8 → **2.6** (3.3× slower); the device was 2.5–4.9× faster overall. §1's ~1.3× is a *compositing* figure — never
apply it to a codec, and never extrapolate a split from Debug.

### 10.3 §3.5's contingency: a per-row filter before LZ4 **loses**

Byte counts, exact, same run:

| canvas | fixture | LZ4 alone | Up + LZ4 | Sub + LZ4 |
|---|---|---|---|---|
| 2048×1024 | cel art | 154,135 | 214,358 (**+39%**) | 167,028 (+8%) |
| 2048×1024 | hold | 61,891 | 79,287 (**+28%**) | 63,759 (+3%) |
| 2048×1024 | painted | 5,639,703 | 5,781,663 (+2.5%) | 5,705,178 (+1.2%) |
| 2048×2048 | cel art | 250,883 | 312,069 (**+24%**) | 281,893 (+12%) |
| 2048×2048 | hold | 108,465 | 128,597 (**+19%**) | 111,859 (+3%) |
| 2048×2048 | painted | 11,287,366 | 11,539,451 (+2.2%) | 11,404,944 (+1.0%) |

Every fixture, both filters, bigger: LZ4 matches exact byte sequences, and differencing turns repeated rows at hard edges
into differing residuals (INFERRED). Device Release cost: Up filter **4.3–7.1 ms** in, **4.4–8.9 ms** out at 2048×1024
(8.8–9.5 at 2048²), against a 1.5 ms decode. **Refuted, not deferred** (RENDER.md corrected). If the ratio ever
disappoints, use a coder that models prediction error (Paeth with DEFLATE, or an intra codec).

### 10.4 What is still owed

Two device measurements against the owner's own artwork — all that outlived TODO item (29), deleted 2026-09-06 when RENDER
§5 stage 7 closed:
- **The owner's own "UI Test" document** (RENDER §3.5) — these fixtures are synthetic.
- **A big frame out of the actual compositor**, at the owner's canvas with RENDER §2.5's layer count
  (`FrameBakeStoreLogicTests` already round-trips a composited zoo).

(Next time `xcodebuild` says *"Unlock Kevin's iPad to Continue"*: it waits and completes when unlocked.) The largest
number left on this path is LZ4 decompress of a 4096² hold, 23.9 ms.

---

## 11. How many brush strokes a vector cel holds before drawing stops feeling instant (2026-09-04)

Owner: *"one concern i have is how heavy will reconstructing all the brushstrokes be? say for instance there are 1000
brushstrokes, i can potentially see it causing lagspikes or crashes due to memory overflow if its not built properly. …
The design requirement is this: keep the brush UX responsive to the user (no lagspike, no latency), while being able to
accomidate a lot of brushstrokes. … I'd estimate the high end to be a couple thousand."*

Harness: `StrokeDensityBench` (merged, opt-in behind `PAINTAPP_BENCH`). §11.8 is the answer and shipped 2026-09-04;
§11.1–11.6 are the measurement that argued for it. **Provenance for everything below:** device rows MEASURED on the owner's
iPad 9 (`iPad12,1`, A13, 3 GB), iOS 26.5.2, **Release**, one test class at a time, `-parallel-testing-enabled NO`;
simulator rows MEASURED on an iPad Pro 13" M4 simulator, iOS 26.5, Release, 85.4 % idle (78.0 % after), no other
`xcodebuild`. Canvas **2048×1024**. Fixture: 400 pt arc, 40 samples, `softRound` 18 — `stampSpacing` 1.8 pt, **236 dabs a
stroke**.

### 11.1 A vector cel's memo is all-or-nothing — demonstrated

On a 40-stroke cel (identical on device and simulator; `VectorCanvas.rasterizations`, `lastRenderDabCount`):

| operation | re-walks? | dabs stamped |
|---|---|---|
| the layer at rest | — | 9,440 |
| second `render()` of an untouched cel | no | memo hit |
| **committing a new stroke** | yes | ~~9,676~~ → **236** since §11.8 |
| an eraser stroke | yes | ~~10,157~~ → **481** since §11.8 |
| undo (`elements = snapshot` + `bumpVersion()`) | yes | 9,440 |
| `setTransform` | yes | 9,440 (a full re-stamp for a picture it merely translates, `invalidateRenderOnly`) |
| eviction (`dropCachedImage`) | yes | 9,440 |
| a freshly loaded cel | cold by construction | n/a |
| a zoom | no (`render()` is canvas-native) | 0 |
| a render-resolution change | no (`version`, `rasterizations` unmoved) | 0 |

Undo, transform and eviction cannot say what moved, so they still pay the full walk by design.

### 11.2 The curve is linear in **dabs**; stroke count is not the variable

| n strokes | dabs | iPad 9 re-walk | µs/dab | iPad peak | sim re-walk | µs/dab | device ÷ sim |
|---|---|---|---|---|---|---|---|
| 100 | 23,600 | 135.0 ms | 5.72 | 18.9 MB | 59.4 ms | 2.52 | (warm-up) |
| 250 | 59,000 | 256.7 ms | 4.35 | 19.4 MB | 154.6 ms | 2.62 | (warm-up) |
| 500 | 118,000 | 376.7 ms | 3.19 | 19.4 MB | 295.3 ms | 2.50 | 1.28 |
| **1000** | 236,000 | **744.8 ms** | 3.16 | 19.7 MB | 568.7 ms | 2.41 | **1.31** |
| **2000** | 472,000 | **1489.4 ms** | 3.16 | 20.2 MB | 1132.3 ms | 2.40 | **1.32** |
| 4000 | 944,000 | 2976.8 ms | 3.15 | 22.9 MB | 2263.5 ms | 2.40 | 1.32 |
| 8000 | 1,888,000 | 5949.1 ms | 3.15 | 26.5 MB | 4513.0 ms | 2.39 | 1.32 |
| 16000 | 3,776,000 | 11,912.8 ms | 3.15 | 41.3 MB | — | | |
| 32000 | 7,552,000 | 24,042.8 ms | 3.18 | 71.1 MB | — | | |
| 48000 | 11,328,000 | 35,846.0 ms | 3.16 | 80.1 MB | — | | |

**A straight line over a 480× range: 3.15–3.18 µs a dab on the iPad** from n = 500 (the first two rows are allocation
faulting). §1's ~1.3× multiplier holds: 1.31–1.32 for every n ≥ 1000 (1.28 at 500), and 1.30–1.32 on the incremental
append. Re-taken 2026-09-04 after stages that made an image dab 2.1× a round one: 1480.2 / 1481.4 ms at n = 2000,
2958.4 / 2959.1 at 4000 — unmoved.

**The machine's unit is dabs only:** 3,200 zig-zag strokes with 7,667,200 dabs cost 23.52 s (3.07 µs/dab); 32,000 strokes
with 7,552,000 dabs 24.04 s (3.18). At this brush **one stroke is 236 dabs and 0.75 ms** on the iPad. (A refuted fixture:
an 8,000 pt line mostly off a 2,048 pt canvas read 0.59 µs/dab — that was clipping, not per-stroke cost.)

### 11.2a BRUSH.md §12 stage 7's modulation matrix cost 35 %

MEASURED on this Mac's simulator, same fixture/brush/day, `origin/main` `bc9982f` vs `tmp/matrix`
(`PaintSoftwareUITests/DabCostBench`):

| | walk only | whole re-walk |
|---|---|---|
| before (`BrushDynamics`' two blends) | **0.845 µs/dab** | **4.018 µs/dab** |
| after (§6's matrix, same preset as two rows) | **2.122** | **5.437** |
| | +1.28 | **+1.42, +35 %** |

(BRUSH.md §2.29 later gave every `.scale` its own `ResponseCurve`; a second pair taken after it added nothing measurable.)

INFERRED (§1's 1.3×): the iPad pays ~4.3 µs a dab for a two-row preset (1.01 ms a stroke against 0.75). By row:

| brush | µs/dab (walk only) | marginal |
|---|---|---|
| no rows | 0.308 | — |
| one row, no curve | 1.099 | +0.79 a row |
| two rows, no curves | 1.892 | +0.79 |
| two rows, one with a ramp (`hardRound`) | 2.122 | +0.23 for `AnimationCurve.evaluate` |
| three rows incl. §2.18's dropout | 3.19 | +1.07 |
| six rows across five sensors | 5.44 | +0.85 a row |

Cost is per **row** (~0.79 µs; the curve a quarter). A `.random` row costs +0.49 against `.pressure`'s +0.79 (the second
`channelValue` read); ~0.5 µs is ARC through `BrushModulation → ResponseCurve → AnimationCurve → [Key]` (split INFERRED).
**Two fixes unbuilt, deliberately:** memoise the funnel per dab (~0.3 µs); inline the curve (removes the larger term but
un-does BRUSH.md §7's reuse, which the owner asked for first: *"I want a clean and well designed architecture first"* —
their call). **Tried and refuted:** `@inline(__always)` on `dabValues`/`contribution`/`ResponseCurve.value(at:)` plus
index iteration made every row 8–10 % worse (noise on no gain). The bench's absolutes are not §11.2's (different corpus,
2048²); compare only two builds of it.

### 11.2b BRUSH.md §2.28 made the row a chain: +3–4 % of a dab

MEASURED on this Mac's simulator, `4791204` and `860a4a0` against `tmp/chain`, two back-to-back pairs under `simlock`
(`DabCostBench`); columns carry both pairs:

| brush (walk only) | before | after | Δ |
|---|---|---|---|
| no rows | 0.304 / 0.320 | 0.305 / 0.312 | flat |
| one row, no modules | 1.161 / 1.157 | 1.155 / 1.146 | −1 % |
| two rows, no modules | 2.002 / 2.047 | 2.037 / 2.002 | flat |
| `hardRound` (two chains, one curve ramp) | 2.260 / 2.288 | 2.387 / 2.379 | +4.0 to +5.6 % |
| six chains, one module each | 5.781 / 5.716 | 6.121 / 6.179 | +5.9 to +8.1 % |
| §2.18's dropout | 3.412 / 3.435 | 3.656 / 3.622 | +5.4 to +7.2 % |
| colour-jittering brush | 2.811 / 2.771 | 3.121 / 3.169 | +11 to +14 % |
| **whole re-walk** (µs/dab) | **5.652 / 5.615** | **5.893 / 5.803** | **+3.3 to +4.3 %** |

A module costs ~0.06 µs; an empty chain nothing; shipped presets carry one module each (+0.19 to +0.24 µs a dab).

| new bench case | µs/dab, walk only |
|---|---|
| six chains with eleven modules | 10.98 / 10.99 |
| randomiser, 1 octave | 2.927 / 2.919 |
| 4 octaves | 3.771 / 3.734 |
| 8 octaves (the cap) | 4.602 / 4.710 |

An octave costs 0.24–0.26 µs (8 octaves +1.7 µs, a third of a dab) — a deliberate purchase the cap of 8 bounds. The
eleven-module shape exists in no shipped brush (INFERRED ~7.7 µs a dab on the iPad against 3.1). Variance: a pass with
another session's work running put the base at 8.882 µs against its own 5.652 (57 %); `no rows` read 0.521 once against
0.304/0.307/0.320 (first test of the run).

### 11.3 The upper bound: nothing breaks; memory is not the story

Stroke geometry is `samples × 24` bytes: **0.9 MB per 1,000 strokes, 7.3 MB at 8,000, 29.3 MB at 32,000**, against one
8 MB canvas bitmap. After BRUSH.md §12 stage 4 (`StrokeSamples`, struct-of-arrays): 16 bytes position + 8 per channel
carried — pressure-only 24 as before, Pencil with Δt and tilt 48; a finger keeps neither pressure nor tilt, so the common
case is unmoved (ceiling 1.8 MB per 1,000). On disk 8 bytes a sample for a Pencil vs 5, **5 for a finger MEASURED off a
saved project** (channel-set byte `0x04`); on the wire 10.785 B vs 6.743 (BRUSH.md §5.1). The iPad's footprint holding and
rendering a 48,000-stroke cel is **80 MB** (undo budget alone 192 MiB). Largest list rendered on the device: **64,000
elements, 103.7 MB** (short strokes, 320,000 dabs, 1.52 s).

**The one SIGKILL is the test harness, not the app** (`testHowFarItGoesBeforeSomethingBreaks` at n = 64,000): 103.7 MB
rendered fine with short strokes; 48,000 full strokes fine at 80.1 MB in 35.85 s; a 23.5 s test passes alone and is killed
after a 35.8 s one. Kills track >~45 s of unyielding CPU in one XCTest process (every run under ~36 s passed). **No number
here is a memory ceiling.** Split runs past ~30 s of synchronous work across methods/processes.

### 11.4 Pen-up to pixels

`endVectorStroke → addStroke → refreshDisplay → startVectorRender` on `renderQueue`: the re-walk is off main (RENDER §2.13).

| n strokes | main at pen-up (iPad 9) | background (iPad 9) | main (sim) | background (sim) |
|---|---|---|---|---|
| 100 | 1.205 ms (first row) | 76.7 ms | 0.087 ms | 62.2 ms |
| 250 | 0.075 ms | 187.0 ms | 0.062 ms | 142.7 ms |
| 500 | 0.152 ms | 372.9 ms | 0.120 ms | 283.3 ms |
| **1000** | **0.302 ms** | **744.6 ms** | 0.198 ms | 564.8 ms |
| **2000** | **0.568 ms** | **1488.8 ms** | 0.405 ms | 1134.7 ms |
| 4000 | 1.138 ms | 2977.2 ms | 0.830 ms | 2261.7 ms |
| 8000 | 2.646 ms | 5955.1 ms | 2.062 ms | 4561.6 ms |

**No main-thread lag spike at any n** (1.1 ms at 4,000). The latency was the background re-walk: at the owner's 190
strokes a cel ~142 ms (INFERRED, 3.16 µs/dab × 236). Budgets (INFERRED arithmetic over the measured 3.16 µs):

| budget | dabs | strokes at this brush |
|---|---|---|
| 16.7 ms (60 Hz) | 5,285 | ~22 |
| 41.6 ms (24 fps) | 13,165 | ~56 |
| 100 ms | 31,646 | ~134 |
| 250 ms | 79,114 | ~335 |
| 500 ms | 158,228 | ~670 |
| 1 s | 316,456 | ~1,340 |
| 2 s | 632,911 | ~2,680 |

The artist saw it as ink disappearing: a new stroke's `scratch` released the held previous stroke before its re-walk had
landed (window 0.74 s at 1,000, 3.0 s at 4,000). **Fixed — §11.12** (`UnlandedInk`); BUGS entry removed 2026-09-09.

### 11.5 Undo does scale with n

`registerVectorUndo` retains the list twice per stroke and charges `(from.count + to.count) * 512`. MEASURED, iPad 9, 30
steps deep, `UndoBudget.maxCostBytes` = 192 MiB:

| n strokes | really retained/step | charged/step | undo steps inside budget |
|---|---|---|---|
| 190 | ~0.003 MB | 0.19 MB | **1,032** |
| 500 | 0.05 MB | 0.49 MB | 392 |
| 1000 | 0.30 MB | 0.98 MB | **196** |
| 2000 | 0.55 MB | 1.95 MB | **98** |
| 4000 | 0.71 MB | 3.91 MB | **49** |

The charge is **3–6× real** (snapshots share `samples` by copy-on-write), so depth is trimmed harder than memory
warrants; the 512 is a proxy nobody had measured. Nothing overflows. (See §13.4.)

### 11.6 Incremental append — the spike

Stamping only the appended element via `renderIsolated(ids:)` over the cached image, pixels compared (mean channel
difference 0.0001–0.0002 of 255):

| n strokes | full re-walk (iPad 9) | incremental (iPad 9) | prize | simulator |
|---|---|---|---|---|
| 500 | 373.9 ms | **9.8 ms** | 38× | 288.8 → 6.6 ms, 44× |
| 2000 | 1491.6 ms | **7.3 ms** | 206× | 1661.0 → 9.4 ms, 177× |
| 4000 | 2985.6 ms | **7.9 ms** | 377× | 3157.4 → 15.1 ms, 209× |

Flat in n (~8 ms: two 8 MB blits plus 236 dabs). **The constraint:** the list is not associative — an `.erase` composites
`destinationOut` over everything beneath and a blend run is one transparency layer, so appending is equivalent only under
source-over (`renderLocalContent` rule 2); the memo must record what it is a picture of and fall back for an eraser, a
blend mode or a non-tail insertion. The shipped path (§11.8) is 2.4–5.6× faster than this spike and byte-identical.

### 11.7 Short answer for the owner

No lag spike (1.1 ms on main at 4,000 strokes); no crash or memory problem (48,000 strokes in 80 MB; ~0.9 MB per
thousand). Latency was the re-walk (~142 ms at their 190 strokes, 0.74 s at 1,000, 1.5 s at 2,000) — **fixed 2026-09-04,
§11.8**: a pen-up costs that stroke only, MEASURED **3.4 ms** on their iPad (0.75 ms ink, the rest one canvas-sized copy,
§11.9), was 1.48 s at 2,000. Undo, a layer transform, eviction and mid-list insertion still pay the full walk. Strokes are
the wrong unit; a smaller brush buys proportionally more.

### 11.8 What it bought, on the shipped path (2026-09-04)

`VectorCanvas.Damage` (each of sixteen mutation sites says what it changed) and `appendableBase(quality:)` in `renderLocked`.
Arm (a) a full re-walk of n+1 forced by `bumpVersion()` (what undo still cost), arm (b) `addStroke` + `render()`, median
of three. MEASURED, iPad Pro 13" M4 sim, iOS 26.5, **Release**, 2048×1024, 93.1 % idle
(`testWhatTheIncrementalAppendBought`):

| n strokes | full re-walk | shipped append | prize | dabs full | dabs append | same bytes? |
|---|---|---|---|---|---|---|
| 500 | 283.6 ms | **2.71 ms** | 105× | 118,236 | **236** | yes |
| **2000** | 1129.6 ms | **2.57 ms** | 439× | 472,236 | **236** | yes |
| 4000 | 2252.6 ms | **2.71 ms** | 832× | 944,236 | **236** | yes |

Flat, and faster than the spike (6.6 / 9.4 / 15.1 ms): the standing picture is drawn into one new context and the new dabs
stamped straight in (one buffer, one draw). **236 dabs is what the logic tier asserts.** Byte-identical at zero tolerance
(`IncrementalAppendLogicTests`, 128×96 and 2048×1024).

**Device, 2026-09-04:** MEASURED, owner's iPad 9 (`iPad12,1`, A13, 3 GB, iOS 26.5.2), Release, `test-without-building`,
`-parallel-testing-enabled NO`, two runs (Mac 75–81 % idle, one other `xcodebuild`):

| n strokes | full re-walk, iPad 9 | §11.2's row | shipped append, iPad 9 | prize | append, sim | device ÷ sim |
|---|---|---|---|---|---|---|
| 500 | 371.9 / 387.4 ms | 376.7 | **4.41 / 3.80 ms** | ~93× | 2.71 | (1.51) |
| **2000** | 1480.2 / 1481.4 ms | 1489.4 | **3.33 / 3.45 ms** | ~437× | 2.57 | **1.32** |
| 4000 | 2958.4 / 2959.1 ms | 2976.8 | **3.61 / 3.44 ms** | ~840× | 2.71 | **1.30** |

`dabsFull` 118,236 / 472,236 / 944,236, `dabsIncremental` 236, byte-identical, 0 skipped. §11.2's rows agree within 0.6 %
(3.13–3.15 µs/dab vs 3.15–3.19). The append's device ÷ sim is 1.30–1.32 (MEASURED, unexplained; the n = 500 first row is
warm-up). One stroke's ink on the device: 0.75 / 0.76 ms at n = 2000 / 4000.

To re-take:

```bash
TEST_RUNNER_PAINTAPP_BENCH=1 xcodebuild test -project PaintSoftware.xcodeproj -scheme PaintSoftware \
  -configuration Release -destination 'platform=iOS,id=E3B83820-DF74-5042-B52B-0D5BA17E4877' \
  -only-testing:PaintSoftwareUITests/StrokeDensityBench/testWhatTheIncrementalAppendBought \
  -parallel-testing-enabled NO -allowProvisioningUpdates -derivedDataPath build/DerivedDataDevice
```
**The `TEST_RUNNER_` prefix is load-bearing** (a bare `PAINTAPP_BENCH=1` skips every test and still reports success). Run the
two bench tests as separate invocations: the append test alone is 29.3 s of unyielding CPU on the iPad 9 (§11.3's ~45 s).

**What still costs the whole layer, deliberately:** undo/redo, layer transform, eviction (cannot say what moved); a
mid-list insert, a suppressed element, an appended blend-mode stroke (the list is not associative, §11.6). Mid-list edits
are the dirty-rect work (TODO; `Damage` can take a `case region(CGRect)`). **Transient cost:** the standing picture (8 MB)
is held between the append and the render that consumes it — 2.6 ms on the sim, 3.4 ms on the iPad (was 1.1 s / 1.48 s);
`hasCachedImage` counts it.

### 11.9 Where the append's milliseconds go: three quarters is moving 8 MB (2026-09-04)

MEASURED, owner's iPad 9, Release, Mac 75.5 % idle, 2048×1024,
`StrokeDensityBench.testWhereTheAppendsMillisecondsGo`. A slope: append k = 1, 2, 4, 8, 16 strokes before one `render()`,
median of three, least squares:

| n strokes | fixed cost | µs/dab | one stroke's ink | one stroke total | buffers' share | R² |
|---|---|---|---|---|---|---|
| 500 | 2.97 ms | 3.64 | 0.86 ms | 3.83 ms | 78 % | 0.9968 |
| **2000** | **2.30 ms** | **3.17** | **0.75 ms** | **3.04 ms** | **75 %** | 0.9999 |
| 4000 | 2.57 ms | 3.22 | 0.76 ms | 3.33 ms | 77 % | 0.9997 |

**~2.5 ms of buffers against ~0.75 ms of ink** — which is why the append is flat. A replica (bare renderer): 8 MB context
to `CGImage` **0.57 / 0.59 ms**; with the standing picture blitted **2.14 / 2.12 ms**; blit alone **1.55 ms** (~14 and
~10 GB/s). First-touch faulting is not in the number (warm and retained arms both 2.14 / 2.12); a 2.1× gap once blamed on it
was a four-point fit at R² 0.978. `appendPreservesTheWalk`'s O(n) scan is below noise (2.97 / 2.30 / 2.57 ms, not monotone).
Next lever, **not proposed**: a mutable standing bitmap would remove both buffers and cost the memo its immutability
(RENDER.md §3.8's trade); 3.4 ms a pen-up is four frames of headroom.

### 11.10 The cross eraser: bounding a mid-list edit by the area it touched (2026-09-05)

Owner: *"right now when I draw a bunch of brushstrokes and then use the cross eraser on them, I get a lagspike."* "Cross
eraser" is `VectorEraserMode.cutToIntersection` (**To Cross**, Mode 3), which resolves once per touch sample (a 40-sample
drag pays forty times); Mode 2 (**Cut**) commits at lift. Both now declare `Damage.region`; `repairableBase(quality:)`
repairs the rectangle (TODO (41)). MEASURED, iPad Pro 13" M4 sim, iOS 26.5, **Release** (`ENABLE_TESTABILITY=YES`),
2048×1024, §11's fixture, `testWhereACrossEraserDragSpendsItsTime`; **before = same commit with `repairableBase` forced
nil**; Mac 84.4 % / 82.7 % idle. The before arm matches §11.2 (564.8 ms × 1.32 = 745 vs 744.8).

**To Cross — 40-sample drag across the densest part:**

| n strokes | dabs before | dabs after | render total before | after | **worst single render** before | after | mean rect |
|---|---|---|---|---|---|---|---|
| 200 | 1,595,374 | **454,568** | 3.77 s | **0.73 s** | 137.3 ms | **40.8 ms** | 10.0 % |
| 500 | 4,504,208 | **1,704,803** | 10.50 s | **2.80 s** | 283.2 ms | **96.8 ms** | 16.6 % |
| 1000 | 9,040,998 | **3,932,797** | 22.36 s | **6.62 s** | 608.8 ms | **225.8 ms** | 21.6 % |
| **2000** | 18,579,138 | **8,743,517** | 45.48 s | **15.20 s** | **1274.5 ms** | **463.2 ms** | 25.3 % |

**Mode 2 — a short flick through one or two lines:**

| n strokes | dabs before | dabs after | render before | after | rect |
|---|---|---|---|---|---|
| 200 | 47,124 | **12,904** | 109.9 ms | **21.2 ms** | 10.8 % |
| 500 | 117,567 | **62,579** | 296.5 ms | **109.8 ms** | 26.3 % |
| 1000 | 235,284 | **147,020** | 564.8 ms | **259.2 ms** | 35.6 % |
| 2000 | 470,664 | **293,664** | 1142.9 ms | **513.9 ms** | 35.6 % |

**2.1–3.5× in dabs, 2.2–5.2× wall clock** (quote both ends): the damage is the footprint of every stroke replaced and grows
with density. A cut piece re-anchoring its dab walk widened **19 of 40 repairs** — closed by a one-diameter margin, then for
good by TODO (85) (a piece replays its parent's walk; margin gone; `UndoRepairLogicTests` reads zero widened):

| n = 2000, To Cross drag | widened | render total | worst single | dabs |
|---|---|---|---|---|
| no margin | 19 of 40 | 21.34 s | 938.1 ms | 8,414,133 |
| with margin | 0 of 40 | **15.20 s** | **463.2 ms** | 8,743,517 (+2.6 %) |

INFERRED (1.32): iPad 9 worst render of a To Cross drag at 2,000 strokes **~1.68 s → ~0.61 s**. **What is left is on main:**
`resolveShare` rose 13 % → **31 %** at n = 2000 (worst resolve **250.1 → 236.7 ms**, INFERRED ~330/~312 on the iPad; the
spatial index rebuild only 8.2 ms) — the per-sample intersection search `VectorLayer.swift` flags. **Guarantee:** a repair
that cuts a transparency layer differs from the full walk by 1–2/255 along the rectangle's edge (MEASURED: eraser
`destinationOut`, `.multiply` isolation, source-over group), does not accumulate over ten repairs;
`RegionRepairLogicTests` bounds it three ways and demands identity of full walks.

### 11.11 Undoing that cut: one rectangle, read backwards (2026-09-05)

Owner: *"right now, erasing in a vector layer with a lot of strokes is relatively good, but undo and redo causes some lag."*
`registerVectorUndo` restored through `bumpVersion()` (`Damage.everything`). `VectorCanvas.restoreElements(_:changedInk:)`
is the seam: one rectangle bounds both directions; `StrokeCanvasView.foldGestureDamage` accumulates the gesture's
regions. What departs is measured by the last walk (`regionDamage(replacing:)`). MEASURED, iPad Pro 13" M4 sim, **Debug**,
2048×1024, `UndoRepairBench`, both arms in one process alternating, median of three, 96.3 % idle (dabs are
configuration-invariant):

**Mode 2 (Cut):**

| n strokes | undo dabs before | after | undo ms before | after | redo ms before | after | rect |
|---|---|---|---|---|---|---|---|
| 200 | 47,200 | **12,980** | 171.3 | **40.9** | 171.5 | **39.3** | 10.8 % |
| 500 | 118,000 | **63,012** | 440.2 | **191.1** | 437.3 | **189.7** | 26.3 % |
| 1000 | 236,000 | **147,736** | 852.2 | **461.2** | 853.4 | **459.5** | 35.6 % |
| 2000 | 472,000 | **295,000** | 1709.9 | **919.6** | 1698.0 | **916.9** | 35.6 % |

**Mode 3 (To Cross), one touch sample:**

| n strokes | undo dabs before | after | undo ms before | after | redo ms before | after | rect |
|---|---|---|---|---|---|---|---|
| 200 | 47,200 | **9,912** | 167.3 | **25.0** | 167.8 | **24.7** | 3.5 % |
| 500 | 118,000 | **45,784** | 412.9 | **131.1** | 412.5 | **134.0** | 16.5 % |
| 1000 | 236,000 | **130,508** | 875.5 | **409.0** | 886.5 | **415.2** | 25.7 % |
| 2000 | 472,000 | **290,280** | 1767.0 | **892.3** | 1767.5 | **897.2** | 31.9 % |

**1.6–4.8× fewer dabs, 1.8–6.7× less time**; an undo at 2,000 strokes 1.71 s → 0.92 s (half). Debug:Release on this path is
**1.51** (852.2 vs 564.8 ms; §12). INFERRED on the iPad 9: ~745 → ~403 ms at 1,000, ~1.51 → ~0.81 s at 2,000 (the before arm × 1.32 reproduces §11.2's own iPad figures: 745 against 744.8 ms, 1509 against
1489.4). The re-walk is
off main, so "lag" is the old picture standing there. The main-thread term is Mode 3's resolve (**7.66 s** for one Debug
Mode 3 sample at 2,000 vs Mode 2's 1.03 s for the whole flick).

A redone *append* paid the full walk (claimed permanent; false — §11.11b's `VectorCanvas.vacatedInk` keeps the
measurement). It touched Mode 1 (`.erase`, appends a punch), never the cut modes.

**Harness trap:** `medianSeconds(runs:)` repeats one body — right for `bumpVersion()`, wrong for the region path (a second
identical restore declares `.region(.null)` and falls to a full walk). Use `UndoRepairBench.alternatingUndoRedo`.

### 11.11a "Slow undo/redo" meant undo/redo in general, not the eraser's (2026-09-06)

Owner: *"why erase? My bit about the undo/redo being slow was just it being slow in general… Undoing and redoing while
there are a lot of strokes can be laggy, a few hundred milliseconds sluggish."* First question: freeze, or the previous
picture standing there? **The second, MEASURED** — `UndoRepairBench.testWhatAnUndoPressSpendsOnTheMainThreadAgainstWhatTheRenderCosts`
(`CanvasManager.undo()`/`redo()` end to end minus two `UIView` lines), **Release**, iPad Pro 13" M4 sim, iOS 26.5,
2048×1024, median of five, one stroke drawn then undone and redone:

| n strokes | undo press | redo press | undo render | redo render | press as % of wait |
|---|---|---|---|---|---|
| 200 | 0.44 ms | 0.44 ms | 5.2 ms | 116.1 ms | 7.9 % / **0.37 %** |
| 1000 | 1.94 ms | 1.89 ms | 60.5 ms | 571.2 ms | 3.1 % / **0.33 %** |
| 2000 | 3.89 ms | 3.80 ms | 127.5 ms | 1135.6 ms | 3.0 % / **0.33 %** |
| 4000 | 7.84 ms | 7.33 ms | 201.8 ms | 2275.1 ms | 3.7 % / **0.32 %** |

**96–99.7 % of the wait is an off-main render** (`canvas.rasterizations` does not move across a press); the press is ~2 µs an
element. Other main-thread terms: the debounced thumbnail regen 3.9–8.0 ms at 2048×1024, **21.7 ms at 4096²**; a raster
(texture-snapshot) undo **0.02 ms a press, 0.00 ms to display** at both — nothing to fix.

**The redo cost 5.6–11.3× its undo** because it declared `.everything`. Fix: **`VectorCanvas.vacatedInk`** —
`restoreElements` hands departing footprints to a table keyed by id and `restoreDamage` uses an arriving id's rectangle. It is
a **hint, not a promise** (it only sizes the rectangle; the walk still draws and measures, widening if it escaped); only
strokes are in it. Entries live until their id returns (a run of presses), capped at `UndoBudget.maxCostBytes` / 512 (~131k
entries × 48 bytes on the 64 MiB floor). After, same Release configuration:

| n strokes | undo press | redo press | undo render | redo render | redo render before |
|---|---|---|---|---|---|
| 200 | 0.46 ms | 0.45 ms | 4.9 ms | **4.9 ms** | 116.1 ms |
| 1000 | 1.91 ms | 2.09 ms | 59.4 ms | **51.0 ms** | 571.2 ms |
| 2000 | 3.76 ms | 4.10 ms | 124.4 ms | **103.4 ms** | 1135.6 ms |
| 4000 | 7.56 ms | 8.25 ms | 199.3 ms | **171.3 ms** | 2275.1 ms |

11.2× at 1,000, 13.3× at 4,000; the press span did not move. Drawn stroke, both arms alternating, **Debug**
(`testUndoAndRedoAfterADrawnStroke`):

| n strokes | undo dabs before | after | redo dabs before | after | undo ms before | after | redo ms before | after | rect |
|---|---|---|---|---|---|---|---|---|---|
| 200 | 47,200 | **3,304** | 47,436 | **3,068** | 189.4 | **12.9** | 212.7 | **15.4** | 2.0 % |
| 500 | 118,000 | **24,780** | 118,236 | **24,308** | 640.2 | **78.0** | 784.1 | **78.1** | 4.2 % |
| 1000 | 236,000 | **50,740** | 236,236 | **47,436** | 1202.0 | **140.6** | 1243.2 | **122.7** | 3.6 % |
| 2000 | 472,000 | **119,888** | 472,236 | **106,200** | 1848.3 | **289.4** | 1821.5 | **251.9** | 3.2 % |

`repairsWidened`/`repairsAbandoned` 0 everywhere. Undo 6.4–14.7× (a stroke's footprint is 2–4 % against a cut's 10–36 %),
redo 7.2–13.8×, and it does not shrink with density. INFERRED (§12's 1.86×, §11.2's 1.32): a redo at 2,000 strokes
**1.29 s → 0.18 s on the iPad 9** (Debug 1.82 → 0.25 s).

**Still `.everything`** after this pass: a departing fill, image, text or video (closed §11.11d/e); a **rewrite in place**
(recolour, Apply Brush, text re-edit, video crop, retag, key pose, every lasso-move nudge), which says so through
`CanvasManager.ElementSwap.rewritesInPlace` with no default, because a kept stale footprint would be a *wrong picture* —
closed §11.11f. Chained repairs inherit seams: MEASURED 15 bytes, worst 1/255, in
`testTheRedoneAppendDrawsWhatAFullReWalkDraws`; the bound is the union of the clips.

### 11.11b The press is cheap only when nothing is rendering (2026-09-08)

Owner, 6000×6000 (`maxCanvasExtent`) on the 3 GB iPad 9: *"When I try to lay strokes down and undo it, I am met with a lot
of lagspikes and stutter when the brush is lifted. Sometimes, brushstrokes that I layed down dissapear. This really should
not happen, **the canvas size should not ever impede on main thread lag**."* MEASURED from their `ActionRecorder` trace
(`recording-20260907-234101.jsonl`, 62 touches; gap between `UITouch` timestamp and the next main-thread line): median
**20 ms**, tail **110, 130, 170, 180, 220 ms**, all around undo taps. Cause: `VectorCanvas.lock` was held across
`renderLocked` while `restoreElements` (from the synchronous `undo()`) took the same lock. Fixed by narrowing the lock.
MEASURED `UndoContentionBench`, iPad Pro 13" M4 sim, Debug, 300 strokes, undo 5 ms into the append render:

| | undo, render in flight | that render | render still running |
|---|---|---|---|
| 6000², before | **25.57 ms** | 29.7 ms | no |
| 6000², after | **1.70 ms** | 29.7 ms | yes |
| 3000², before | 3.46 ms | 9.9 ms | no |
| 3000², after | 1.18 ms | 9.0 ms | yes |

(Uncontended 1.15 before, 2.43 after, one sample each.) The render's own cost is still the canvas's: 4× area, 3.0–3.3× the
render (9.0–9.9 → 29.4–29.7 ms). `renderLocalContent` builds a canvas-sized renderer and draws the whole standing base on an
append/repair, so a one-stroke edit on 6000² allocates 144 MB and blits 144 MB in and out. Tiling `cachedImage` is a
different feature (eleven consumers; RENDER.md §3.8 and its size-keyed-memo trap).

### 11.11c A cel thumbnail cost the canvas, warm memo or cold (2026-09-08)

`flushPendingThumbnailRegens → celThumbnailImage → PixelOps.rasterize` runs on main 400 ms after every stroke and undo.
The vector tier was rendered at canvas size and resampled into a 480-pt box. **"Free when the memo is warm" was wrong:** a
warm memo removes the walk, and the resample is the whole area term — **34.1–35.1 ms warm at 6000²**, flat in stroke count.
MEASURED `ThumbnailRenderBench`, iPad Pro 13" M4 sim, iOS 26.5, **Release**, 81 % idle, median of five (canvas-sized =
old `rasterizeUncached` kept in the bench; reduced = `CanvasManager.celThumbnailImage`):

| canvas | strokes | canvas-sized cold | canvas-sized warm | reduced, no slot | **reduced, after a stroke** |
|---|---|---|---|---|---|
| 6000² | 4 | 56.7 ms | 34.1 ms | 1.40 ms | **1.08 ms** |
| 6000² | 40 | 68.1 ms | 35.1 ms | 3.44 ms | **1.22 ms** |
| 6000² | 300 | 136.4 ms | 34.1 ms | 18.1 ms | **1.50 ms** |
| 2048×1024 | 4 | 22.2 ms | 15.2 ms* | 1.14 ms | **2.63 ms*** |
| 2048×1024 | 40 | 71.6 ms | 15.1 ms* | 17.1 ms | **5.54 ms*** |
| 2048×1024 | 300 | 74.4 ms | 3.9 ms | 19.8 ms | **1.09 ms** |
| 2048×1024 | 1000 | 211.2 ms | 3.5 ms | 59.2 ms | **1.03 ms** |

(* first two rows of the process carry warm-up.) The last column is **~1.0–1.5 ms across 18× area and 250× strokes**; against
warm, 3.4–3.6× at 2048×1024 and 23–32× at 6000². Walking at thumbnail resolution alone is O(content) (59.2 vs 3.5 ms, 17×
Release, 50× Debug regression at 1,000 strokes), so the reduced path has its own memo and bases,
**`VectorCanvas.reducedRender`**. Through the shipped entry (`undo()` + debounced flush, five presses): **2.33 ms at 6000²,
1.31 ms at 2048×1024**, zero canvas-sized walks. It no longer takes `rasterizeLock`: with a background render in flight,
**2.01 ms against 82.0 ms** (`renderStillRunning` true). Fidelity: reduced tile slightly bolder; worst channel difference of
255 on the 120-pt tile: 21/36 (6000², 8/300 strokes), 27/49 (2048×1024), 20/25 (1024²); mean over differing bytes 2.2–3.5;
`ThumbnailRenderLogicTests` bounds the worst at 64 (a different drawing scores **255**); ink coverage **488 vs 490** px.
Same fix covers the onion skin (`OnionSkinRasterCache`), the gallery tile (`ProjectStore`, `fitting(320×320)`, inside a
save) and the `RenderResolution` knob at 50/75 %. Eyedropper (`native` deliberately) and export (reads only the bake store)
do not have it. **Left:** `cel.derived` still renders at canvas size.

### 11.11d The four kinds the walk never measures, bounded off their geometry (2026-09-10)

`restoreDamage` returned `.everything` for a departing fill, placed image, text or video. Fix:
**`VectorCanvas.derivedFootprint(of:)`**, a pure function of the element (not `paintedBounds`, which is a promise that the
element has not changed). An under-declared rectangle here is a permanent ghost (no escape check), so each bound is by
construction: fill = `cgPath.boundingBoxOfPath` + 1; placed image = `quad(of:)` bbox + 1; video = same, source rect inflated
1 local unit (the placeholder border stands `0.25 − 1/s` proud above `s = 4`); sized text = `frame.boundingBox` + 1 (all arms
clip); **`autoSize` text = `.everything`** (typographic extent, glyph ink runs past it — closed §11.11e). MEASURED,
**Release**, iPad Pro 13" M4 sim, 2048×1024, `UndoRepairBench.testUndoAndRedoAfterAFill`, a 300×200 ellipse (2.9 % of
canvas), two runs 96.9 % idle agreeing within 2 % (second in brackets):

| n strokes | undo dabs before | after | undo ms before | after | redo ms before | after |
|---|---|---|---|---|---|---|
| 200 | 47,200 | **8,496** | 108.3 (106.6) | **11.0 (10.4)** | 108.3 (106.9) | **11.1 (10.5)** |
| 500 | 118,000 | **24,544** | 269.9 (263.9) | **24.2 (24.0)** | 269.2 (264.1) | **24.5 (24.1)** |
| 1000 | 236,000 | **46,492** | 536.8 (529.8) | **44.6 (43.7)** | 539.1 (526.0) | **44.7 (44.1)** |
| 2000 | 472,000 | **93,928** | 1071.9 (1049.6) | **89.5 (88.1)** | 1074.3 (1055.7) | **88.4 (88.4)** |

**9.8–12.1×** (a fill's rectangle does not grow with density); widened/abandoned 0. INFERRED (1.32): iPad 9 undo of a fill
~709 → ~59 ms at 1,000, ~1.41 s → ~118 ms at 2,000. The fill's `NSKeyedUnarchiver` decode on main inside the lock costs
nothing measurable (`testWhatTheFillArmAddsToThePressItself`, Release, n = 2000, `restoreElements` alone, median of five):

| what departs | undo press | redo press |
|---|---|---|
| fill, 4-point path | 4.01 / 3.78 ms | 4.49 / 4.16 ms |
| fill, 250-point | 3.79 / 3.78 ms | 4.09 / 4.08 ms |
| fill, 1500-point | 3.82 / 3.79 ms | 4.12 / 4.12 ms |
| one stroke (control) | 3.77 / 3.75 ms | 4.15 / 4.09 ms |

(The bench passes `changedInk: nil`; the shipped redo of a lasso fill was already bounded by `addFill`'s rectangle.)

### 11.11e The pristine text box, bounded by measuring its glyph ink (2026-09-11)

A `autoSize` box is a typographic extent that glyph ink runs past, so the bound is measured:
`TextMeasure.glyphOutlineBounds(of:)` = `CTLineGetImageBounds` over the same `CTFrame` the flatten draws, same flip and
transform (warp: `frame.boundingBox.integral`; collapsed quad: the outline at the bbox size). The outline equals the union
of glyph paths to 0.01 pt (`TextInkFootprintLogicTests`), but rasterisation reaches past it. MEASURED reach (iOS 26.5 sim,
307 faces upright 48 pt; 1,728 cases of twelve faces × eight strings × three sizes × two rotations × three resolutions):

| where | furthest reach past the outline | on |
|---|---|---|
| native | **1.49 px** | system italic "fJf", 40 pt, turned 2.3 rad |
| half resolution | 1.54 px | Chalkduster "fJf", 12 pt, turned 2.3 rad |
| quarter resolution | **1.72 px** | system with combining marks, 12 pt, upright |
| every face, upright, 48 pt | 1.04 px | Zapfino "Qfjy ÂÊÑ" |

**`TextMeasure.glyphRasterOvershoot` = 2** (whole-pixel cover); the sweep asserts containment *and* the spare pixel (one
pixel less reddens 230 cases; one pixel would have held everywhere measured, with 0.28 px to spare at the coarsest resolution). Device pixels, so `derivedFootprint(of:lowestResolution:)` pads `overshoot / min(1, slot)`,
read at the press (native or the standing `reducedRender` slot). MEASURED **Release**, iPad Pro 13" M4 sim, 2048×1024,
`testUndoAndRedoAfterAnAutoSizeTextObject` (bold system 96 pt "Scene 12 — take three", ~900×115 pt, 3.4 % of canvas), two
runs 90.2 / 91.8 % idle (second in brackets; the 200 row's *before* 353.9 vs 112.5 is first-row noise):

| n strokes | undo dabs before | after | undo ms before | after | redo ms before | after |
|---|---|---|---|---|---|---|
| 200 | 47,200 | **15,576** | 112.5 (353.9) | **14.8 (15.3)** | 111.3 (365.0) | **15.0 (15.3)** |
| 500 | 118,000 | **42,244** | 269.7 (267.0) | **34.8 (34.7)** | 270.8 (267.4) | **35.0 (35.0)** |
| 1000 | 236,000 | **82,836** | 538.2 (529.9) | **65.9 (69.4)** | 538.6 (530.8) | **66.2 (69.6)** |
| 2000 | 472,000 | **162,368** | 1082.0 (1059.2) | **128.2 (127.8)** | 1080.6 (1061.1) | **128.6 (128.1)** |

**7.4–8.4×** (a long strip crosses a third of the strokes' footprints, so less than the fill's); widened/abandoned 0.
INFERRED (1.32): iPad 9 title undo ~710 → ~87 ms at 1,000, ~1.43 s → ~169 ms at 2,000. Press cost
(`testWhatTheTextArmAddsToThePressItself`, Release, n = 2000):

| what departs | undo press | redo press |
|---|---|---|
| one word, 64 pt | 3.78 ms | 4.14 ms |
| the title | 3.78 ms | 4.15 ms |
| eight wrapped lines, 40 pt | 3.88 ms | 4.24 ms |
| one stroke (control) | 3.75 ms | 4.13 ms |

Within 0.13 ms of the control at eight lines and 0.03 ms at one.

Emptying a label is now registered as a removal (`removeTextLocked`), so its undo is bounded; only a retype stays
`.everything` (`UndoRepairLogicTests`, `TextUndoFootprintUITests`). Found, not fixed: the editor layout stays compressed
after the keyboard leaves (2026-09-11; no BUGS.md entry).

### 11.11f A rewrite in place, bounded at the mutation site (2026-09-11)

Recolour, Apply Brush, text retype, video crop/speed, group retag, `keyPoseRestoringRest` and lasso-move nudges rewrite
under the same id, so all declared `.everything` (~142 ms at the owner's density, 745 ms at 1,000). Fix:
**`VectorCanvas.restoreElements(_:changedInk:rewriting:)`** — a departure and an arrival under one id: the old half from
`paintedBounds`/`derivedFootprint` before the splice; the new from `derivedFootprint`, or for a stroke a **hint**
`strokeInkHint(of:)` (old measurement if nothing that places or sizes a dab changed, else the centre-line box padded by
`stampRadius(forPressure: 1)` at the new brush plus `2 × radius × (|across| + |along|)` scatter). A hint suffices only for
strokes (the walk draws, measures, widens); `repairsWidened` 0 everywhere. **Rulings:** BRUSH.md §12 stage 8 stands (a
brush-derived box is not a bound). Do not capture the rectangle at the forward edit and reuse it for undo — undo reads the
departing half at the press (`ElementSwap.rewritesInPlace` carries ids). A rewritten *stroke* with no `paintedBounds`
entry may safely contribute nothing (an entry is removed only by `.everything` or by a region site whose rectangle every
standing base carries — `applyToRegionBase` unions; `testASecondRewriteBeforeTheFirstHasRenderedIsStillBounded`); a
departing one still says `.everything`. Also: a null region proves no pixel changed (`invalidateRenderOnly`), so a
lasso-move nudge with the latch armed costs **no walk**; `inkOfArrivals` uses the hint for never-walked strokes (Cut-split
pieces, Clear-on-selection, undo of a committed nudge).

MEASURED **Release**, iPad Pro 13" M4 sim, 2048×1024, `testUndoAndRedoAfterARecolourAndAnApplyBrush` (fifty strokes nearest
the centre), median of three, 77.4 % idle with one other `xcodebuild` (this `bumpVersion` arm, 541 / 1,093 ms at 1,000 / 2,000, matches §11.11d/e's 537–538 / 1,072–1,082; 96.6 % idle after):

| Recolour, n strokes | undo dabs before | after | undo ms before | after | redo ms before | after | rect |
|---|---|---|---|---|---|---|---|
| 200 | 47,200 | **30,916** | 110.9 | **59.3** | 111.6 | **59.2** | 38.4 % |
| 500 | 118,000 | **61,596** | 270.3 | **103.3** | 271.7 | **102.9** | 24.3 % |
| 1000 | 236,000 | **104,312** | 541.2 | **166.8** | 548.9 | **166.7** | 18.2 % |
| 2000 | 472,000 | **200,836** | 1092.6 | **302.7** | 1086.2 | **301.6** | 16.1 % |

| Apply Brush (`dab.size` 2), n | undo dabs before | after | undo ms before | after | redo ms before | after | rect |
|---|---|---|---|---|---|---|---|
| 200 | 47,200 | **31,152** | 108.8 | **60.2** | 154.7 | **104.4** | 39.9 % |
| 500 | 118,000 | **61,596** | 270.9 | **106.3** | 320.8 | **151.9** | 25.6 % |
| 1000 | 236,000 | **108,560** | 541.1 | **172.3** | 597.8 | **219.9** | 19.4 % |
| 2000 | 472,000 | **206,028** | 1087.3 | **315.1** | 1156.4 | **365.2** | 17.2 % |

**1.9× at 200, 3.6× at 2,000** (a fixed selection gets *relatively* smaller with density); 1.09 → 0.30 s at 2,000.
INFERRED (1.32): iPad 9 ~714 → ~220 ms at 1,000, ~1.44 s → ~400 ms at 2,000. Tick before the render
(`testWhatARewriteTickCostsBeforeTheRender`, Release, n = 2000, `restoreElements` alone, median of five):

| tick | undo press | redo press |
|---|---|---|
| recolour of 50 | 4.50 ms | 4.51 ms |
| Apply Brush of 50 | 4.52 ms | 4.52 ms |
| size × 1.5 of 50 | 4.52 ms | 4.51 ms |
| one stroke (control) | 3.95 ms | 4.32 ms |

The hook adds ~0.2–0.5 ms; so the live slider (TODO 42) is ~4.5 ms a tick on main plus a render of the selection's
rectangle (~300 ms at 2,000 strokes, ~60 at 200). **Not converted:** `applyInterpolationState` (and the undo of group
retags) still swaps wholesale, `.everything`. (`RewriteUndoFootprintUITests` drives it.)

### 11.11g The live slider over a selection, and the thrown-away frame (2026-09-11)

*§29 superseded this tick (a tick no longer writes the document); kept for what it established about the walk.* TODO (42):
sessions `beginSelectionEdit` / `previewSelectionEdit` / `commitSelectionEdit`, one undo step on lift. The requests were
already coalesced (one serial queue; a superseded request costs a lock: 180 ticks → 36 walks at 200 strokes, 7 at 2,000);
**what was wrong was that no walk reached the screen** (`mayShow` requires the current version): 0 frames in 3 s. Stopping a
superseded walk would have kept that 0. Fix: **`DeferredVectorRender.landing`** shows an outrun-but-newer frame for the
instant it was asked at, leaving `displayedVectorVersion` stale; `shownVectorVersion` orders frames. MEASURED
`SelectionEditBench`, **Release**, iPad Pro 13" M4 sim, 2048×1024, 87.7 % idle; 180 ticks of Size 16 ms apart, 50 strokes:

| n | rule | tick (median / max) | frames in 3 s | walks | walk median | latency after last tick | rect |
|---|---|---|---|---|---|---|---|
| 200 | `mayShow` (before) | 1.1 / 44.6 ms | **0** | 36 | 81.5 ms | 138.9 ms | 48.5 % |
| 200 | `landing` | 1.1 / 42.2 ms | **34** | 36 | 81.0 ms | 103.7 ms | 48.5 % |
| 2000 | `mayShow` (before) | 5.9 / 8.2 ms | **0** | 7 | 547.3 ms | 1031.1 ms | 32.7 % |
| 2000 | `landing` | 6.0 / 24.2 ms | **5** | 7 | 558.5 ms | 1110.8 ms | 32.7 % |

At the owner's density a frozen picture became eleven frames a second; at 2,000 a picture every ~560 ms. Not taken: a
`.preview`-quality walk while the finger is down — the intermediate frame must be the picture the commit will show.

(The rectangle, wider than §11.11f's 16 %, is what a loop reaching fifty 400-point arcs spans; a first draft of the bench
that unioned them reached 756 elements and measured a different thing.)

### 11.12 The disappearing strokes: the window on the owner's own document (2026-09-09)

Owner: *"the only time I have observed them happen reliably on the ipad is in my the Test1, after setting the canvas padding
up (to max for instance)."* MEASURED iPad Pro 13" M4 sim, iOS 26.5, Debug, on `Test1` itself (4096², three layers,
heaviest vector cel 302 strokes), `StrokeHandoffBench`, pen-up = `addStroke` + `render(quality:ifStillAtVersion:)`, median
of five:

| | canvas | median pen-up | dabs stamped |
|---|---|---|---|
| as saved | 4096² | **14.4 ms** | 85 |
| padding raised to max, live | **6000²** | **27.3 / 30.2 ms** (two runs) | 85 |

**Refuted:** padding does not disable the incremental append (85 dabs both sides; a resize gives each cel a new
`VectorCanvas` and the first render rebuilds the base; `setCanvasPadding` 2.6–3.8 ms). The cost is area: 67 MiB → 137 MiB,
2.10× time against 2.146× area (one canvas-sized allocation + blit). §11.8's 2.57 ms was at 2.1 MP; 6000² is **17.2×**,
comfortably over a tenth of a second on the iPad 9. **Fix:** `UnlandedInk` holds the stroke's *display image* and releases
its `StrokeScratch`; memory goes down. MEASURED (`bytesPerRow × height`):

| at | held picture, ordinary stroke | canvas-crossing stroke | the second overlay this refused |
|---|---|---|---|
| 4096² | **2.6 MiB** (1169×584) | 64.0 MiB | 64.0 MiB |
| 6000² | **2.6 MiB** (1169×584) | 137.3 MiB | 137.3 MiB |

**Gotcha:** on a *simulator* destination `TEST_RUNNER_PAINTAPP_BENCH=1` does not reach the runner (every test skips,
"succeeded"); use `xcrun simctl spawn "$UDID" launchctl setenv PAINTAPP_BENCH 1` first.

---

## 12. What Debug actually costs, measured (2026-09-05)

The remembered figure was CLAUDE.md's old *"Debug measured 62x slower than Release"* on the alpha-mask path; it could not be
checked because `xcodebuild test -configuration Release` did not build (a `@testable import` in
`SampleRecordLogicTests.swift`, since deleted). MEASURED 2026-09-05, iPad Pro 13" M4 sim, iOS 26.5, dedicated warm device,
92–93 % idle, `DabCostBench`, three samples each way alternated, spread under 5 %:

| timed | Debug | Release | Debug ÷ Release |
|---|---|---|---|
| `testAShippedPresetsPerDabCost` — dab walk into `CollectingDabTarget`, no CoreGraphics | 2.794, 2.913 µs/dab | **0.121, 0.109** | **~25×** |
| `testTheWholeReWalkIncludingRasterization` — same walk into a `RasterLayerTexture` | 6.463, 6.352, 6.375 µs/dab | 3.338, 3.485, 3.502 | **1.86×** |
| `testWhatThePadsRewalkCostsAtItsStrokeCap` (`PADREWALK`, Chalk) | 44.05, 44.08, 43.05 ms | 42.20, 42.48, 44.63 ms | **1.01×** |

**The Debug penalty is not one number**: the Swift half ~25×, the framework half 1.0×, a mixture lands in between (§7's
1.86× is a ceiling). So the pad re-walk's 18–44 ms a stroke (`BrushEditorModel.maximumStrokes`) is the artist's real number,
not a worst case; pure-walk Debug figures are up to 25× pessimistic. §11's rows are Release and unaffected. **Rule: name what
the timed region is made of before quoting a Debug÷Release ratio.** A Release test run compiles whole-module for arm64 and
x86_64; pass `ONLY_ACTIVE_ARCH=YES` on the command line for a simulator, not in the project.

---

## 13. The memory audit's own measurement, and what it changed (2026-09-06)

RENDER.md §5 stage 7: what §9's census sites cost **at the owner's canvas on a document the shape the owner draws**.
MEASURED, iPad Pro 13" M4 sim, iOS 26.5, 2048×1024, `MemoryAuditBench.swift`; *counted* = the app's own accounting,
*footprint* = `task_vm_info.phys_footprint`. Here `textureBudgetBytes` is 768 MB (8 GB clamp) against **192 MiB** on the iPad
9; budget-dependent rows were re-taken with `budgetOverrideBytes`.

### 13.1 Baseline — 100-cel vector document, 12 strokes a cel

| | vector render memo | flatten memo | counted total | footprint |
|---|---|---|---|---|
| at rest | 8.0 MB (1) | 8.0 MB | 16.0 MB | +24 MB |
| after a 100-frame scrub | **104.0 MB (13)** | 192.0 MB (24) | **296.0 MB** | +321 MB |

(Scrub row at `61c1b17`, before the stage; now 96.0 MB in 12, §13.8.) The first run read **+1,617 MB** without a per-frame
`autoreleasepool`; with it +321 MB and the counted figures explain 92 %. The flatten memo was bounded; the vector render
memo only by `vectorRenderCacheLimit = 12` (96 MB at the owner's canvas, **768 MB at 4096²**, 12 GB at 16383²).

### 13.2 Ranked

| # | site | MEASURED | built? |
|---|---|---|---|
| 1 | vector render memo, un-budgeted | 104 MB after a scrub; 768 MB at 4096² by rule | **yes** — byte budget + LRU registry |
| 2 | fill session, no budget/valve | **76 MB** bucket (38.0 B/px), 84 MB lasso; 608 MB at 4096²; 9.7 GB at 16383² (silent failure) | **yes** — budget, valve, notice |
| 3 | undo charged flat 512 an element | 1.8× **over** at 1,000 strokes; **265× under** on one long stroke | **yes** — `VectorUndoCost` |
| 4 | per-playback-tick evictor | **0.168 ms** a tick at 300 cels, 0.070 at 100, 0.005 at 12 | **yes** — deleted (tick now 0.028 ms) |
| 5 | `MemoryPressure` seam | 0 bytes; six hand-rolled subscriptions | **yes** — one seam; a warning trims |
| 6 | blanked hosts keep pixels | unmeasurable here (13.5) | **no** — declined |
| 7 | `SaveSnapshot` on main | **0.7 MB** for 20 raster cels, **0.2 MB** for 300 vector | **no** — declined (13.6) |

### 13.3 The fill session, counted

Summing `MTLBuffer.length` live: **38.0 bytes per pixel** bucket, **42.0** lasso (census read 34/44; it missed the CPU
reference copy for `seedColor`, and the lasso's second reference is conditional, so 44 is worst case).
`MetalFillSession.predictedBytes` is worst case (46 with two colours); `MemoryBudgetLogicTests` pins it to `allocatedBytes`.
**Per window pixel since §22.** `fillBudgetBytes` sizes the window; `hasHeadroom` declines and raises
`CanvasNotice.Kind.fillNeedsMoreMemory` (16383² used to do nothing at all).

### 13.4 Undo cost: the old BUGS entry said 3–6× over, §9 item 4 said 33–264× under; both half right

MEASURED:

| edit | charged | retained | |
|---|---|---|---|
| one stroke onto a 1,000-stroke cel | 0.98 MB | **0.55 MB** (`phys_footprint` over 30 real steps) | 1.8× over |
| one 5,631-sample stroke onto an empty cel | 512 B | **135,720 B** | 265× under |

A run of N steps holds N+1 element buffers, not 2N (step k's `to` is step k+1's `from`); a count of sample geometry alone
reported a 1067× overcharge. Model: `max(from.count, to.count) × MemoryLayout<VectorElement>.stride` plus the heap of
differing elements. **`stride` is 576 bytes** (the flat 512 was a guess, in three places, all now reading the stride);
§11.5's 0.30 MB per step is superseded in number, not shape.

**2026-10-24 source correction (INFERRED payload arithmetic, native qualification pending):** stable ids do not mean shared
buffers, so same-id Move/precision rewrites compare actual backing identities; one action deduplicates own/rest/placement/
ancestor arrays and images and charges buffers unique to either side (a colour edit charges zero geometry). Fill archives
priced as Data; inline/unprovable storage as logical bytes; dictionaries a logical entry allowance; spare capacity,
allocator overhead and RSS unmeasured. Precision bake, Move, keyed restoration, interpolation, recording and eraser use the
one accountant; Move closures freeze only before/after lists and used ids. Per-action deltas, **not a globally unique
whole-history bound**. Costs saturate at `UndoBudget`; trim recomputes a saturated sum. No new native claim.

### 13.5 Blanked hosts — declined

Every image a blanked host holds is an **alias** (the displayed picture *is* `VectorCanvas.cachedImage`;
`bakedImageView`/`fillImageView` hold `cel.bakedImage`/`fillImage`), so nilling frees zero app bytes. It could free Core
Animation's copy (§9 item 5: 19 MB for a displayed 2048²; ~9.5 MB at the owner's canvas, ~95 MB for ten layers at rest),
but **whether a zero-alpha `CALayer.mask` already avoids that is unmeasured** and the simulator cannot see it (0.0 MB change
at every step; the render server is out of process). Cost: five writers must keep wanted-vs-shown; a miss is a blank layer.
**Owed:** one device run (ten-layer document at rest, sandwich engaged, `phys_footprint` with and without the masks).

### 13.6 `SaveSnapshot` — declined

MEASURED: rendering and holding 20 raster cels at 2048×1024 (nominal 160 MB) moved footprint **0.7 MB**; copying 300 vector
cels **0.2 MB** (both copy-on-write aliases). Main-actor time: **0.6–1.3 ms** (20 raster), **0.18 ms** (300 vector) —
~3–7 ms for 300 raster cels, ×5 on the iPad 9. `SaveProfile.snapshotSeconds` measures it on device. Not a freeze; moving the
`@MainActor` initialiser has a real tearing surface. Struck from the census.

### 13.7 The playback tick

Ten seconds of playback at 24 fps, evictor (reproduced in the bench) vs the whole tick after:

| cels | evictor per tick, before | whole tick, after |
|---|---|---|
| 12 | 0.005 ms | 0.009 ms |
| 100 | 0.070 ms | 0.017 ms |
| 300 | **0.168 ms** | **0.028 ms** |

At 300–1,000 cels ~40 ms of main per 10 s on this Mac (iPad 9 roughly five times, §1). Removed because it bought nothing.

### 13.8 What the change is worth at the owner's canvas

**Almost nothing — correct.** With the iPad 9's 192 MiB: scrub holds **96 MB in 12 entries** (was 104 in 13); the entry
ceiling still binds at 2048×1024. The value is at the owner's idea-board sizes: at 4096² twelve entries would be 768 MB
(budgeted 192), at 16383² 12 GB — arithmetic over a rule the tests pin (eviction at the byte bound, scaling with canvas).

---

## 14. A keyframed transformation layer played at 8 fps because the canvas never read the bake (2026-09-06)

TODO (53). Owner: *"I have a canvas with a lot of strokes. I then put a move transformation layer on top, and set it to move
via keyframes. When I play the animation, the FPS drops to 8fps. This really shouldnt happen because from my recollection,
it should automatically bake and store frames in disk. This suggests to me that when a move transfomation is keyframed,
something needs to get calculated every frame instead of just pulling the prebaked frames off of the disk."* **Both halves
right.**

### 14.1 The document

The owner's `AnimationTest`, copied off the iPad: **2048×2048, 12 frames at 24 fps**, one vector cel spanning all frames
(63 strokes at size 36) and one `.value` transform layer with two pose keys (rest; translate (535, −239)). No folder, mask,
blend or effect — that absence is the defect. Reproduced in `PlaybackTickBench.swift`.

### 14.2 MEASURED, **Release**, iPad Pro 13" M4 sim under `simlock`, idle, `autoreleasepool` per iteration

| per playback tick | ms/frame | fps ceiling on that term |
|---|---|---|
| **the posed render the canvas was doing** (`updateInterpolationPreviews → DerivedCelContent.render(.full)`, **main actor**) | **71.9** | **13.9** |
| reading the frame off the bake (`FrameBaker.image(atFrame:)`, warm) | **3.7** | 269 |
| dirty sweep (`syncFrameBake`) | 0.08 | — |
| sandwich halves, off-main | 6.1 | — |

**19.4×.** Frame 0 costs 0 (resting pose → nil). The bake was fine: 12 frames cold **1.25 s** (≈105 ms a frame), zero
deduped, **2,775 KB**. **Re-taken 2026-09-07 at `9f3fb52`**, Release, fresh device, 135 GiB free:

| ms per frame | run 1 (71.4 % idle) | run 2 (81.0 % idle) | first claimed |
|---|---|---|---|
| posed render | 67.6 | **72.8** | 71.9 |
| bake read, warm | 2.84 | **3.31** | 3.7 |
| dirty sweep (once also written 0.09) | 0.05 | **0.08** | 0.08 |
| sandwich halves | 5.0 | **6.4** | 6.1 |
| twelve frames cold | 1.23 s | **1.27 s** | *2.4 s — wrong* |

Confirmed; store 2,775 KB, zero dedupes; ratio **22.0×** / 23.8×. The 2.4 s cold bake was wrong by 2× (INFERRED: taken
with the volume at zero bytes free — a bake figure on a full volume measures the volume). 2048² is the owner's document, 2×
§1's pixels: a §1 posed render would be ~36 ms (INFERRED by area), still 1.5× the 24 fps budget.

### 14.3 The cause

`sandwichEngagesOnCanvas` asked only `needsCompositorOnCanvas` (blend, mask, effect, node), and by design it cannot ask
about a pose (`renderTreeAndPoses` emits poses beside the tree so nothing resamples, RENDER §2.3). So the canvas stayed on
Core Animation's layer hosts, `refreshBakedFull` (inside the engaged branch) never ran and **no baked frame was read**; the
pose appeared only through `updateInterpolationPreviews`, whose one-key-per-layer memo misses on every distinct
`PosedCelIdentity`.

### 14.4 The fix

(1) `sandwichEngagesOnCanvas` gains `hasContainerPoseInForce`, asked **without a frame** (`LayerPose.movesItsContents`) so
the path does not switch mid-move; an unmoved transformation layer costs nothing. (2) `updateInterpolationPreviews` skips a
**blanked** host. Either alone leaves the number unchanged. No change to baker, key, store or ring.

### 14.5 The pin is a count

MEASURED after: **0** posed renders over six frames and six laps of play. The canvas publishes `derived:<n>` on
`canvas.host`'s accessibility label; `BakeWiringUITests.testAKeyframedTransformationLayerPutsTheCanvasOnTheBakedFrame`
(red at **6 against 0** without the guard). **The frame counter is not an instrument**: `PlaybackClock` skips late ticks, so
"Frame 7/12" looks perfect at 8 fps.

### 14.6 The same defect through a cel's own pose channel — MEASURED, deliberately not fixed

Same strokes, keys moved from `Layer.transform` to `Cel.transformTracks`:

| | engages the sandwich | live posed render | fps ceiling |
|---|---|---|---|
| transformation layer | yes | 0 | — |
| cel's own pose channel | **no** | **73.6 ms** (re-taken 69.4 / 67.9) | **13.6** (14.4–14.7) |

Known one-line fix (ask `cel.transformTracks` in `hasContainerPoseInForce`), not taken until a **drag** is measured:
engaged, a graph-editor node drag would show the previous baked frame until the bake catches up (≈105 ms a frame cold)
instead of re-rendering per sample (~68–74 ms on main, ~14 fps). RENDER §2.13 leans to engaging (ruled about pen-up);
`!isScrubbingInterpolation` is the precedent for the opposite. Measure by driving a node drag both ways (`derived:<n>`,
`waitForSandwich`).

### 14.7 Not the problem

`FrameBakeKey` encodes the pose twice (`LayerContentVersion.pose`; `PosedCelIdentity.inherited` inside `derived`) — removing
either alone still bakes 12 distinct files, removing both collapses to 2. The sweep dirties nothing on a playhead move
(`StructuralStamp` probes frame 0; `CelStamp` has no frame). And not ink density: cost is per frame — one canvas-sized
rasterize.

### 14.8 A correctness bug closed by accident

A **raster** layer under a transformation layer did not move on the live canvas at all: the Core Animation path poses
nothing and `posedCelContent` refuses cels without a vector tier (RENDER §2.12), so the softening happens inside the
composite (`PixelOps.FrozenCel.pose`), which was not on screen.
`BakeWiringLogicTests.testARasterLayerUnderATransformationLayerHasNoDerivationAndTwelveDistinctBakedFrames` (red 1 vs 12).
**Shape to look for:** a picture only the compositor can produce, on a canvas not running the compositor.

---

## 15. TODO item (31) — `maxCanvasExtent`, MEASURED on the owner's iPad (2026-09-07)

Owner: *"the app is crashing on brushstroke input at 16k"*; *"I don't know, you take the reigns."* The arithmetic said
16383 → 4200 (§15.3, INFERRED); the device said **6000** (§15.5). §9's device numbers: `physicalMemory` 2939 MiB; available at rest
1837 MiB, no document open.

### 15.1 The earlier "fixed" claim was about a different allocation

The 283.1 → 4.42 MB figure (§9 item 1) is the live-drag scratch window (the 283.1 MEASURED on device; 4.42 a simulation
validated against it within 0.3 % of 8617×8611). The crash is **after** the stroke: the sandwich rebuild and the layer's
persistent storage.

### 15.2 Why `CompositorBudget` never sees the crashing composite

The sandwich needs three canvas buffers (3.22 GB at 16383²). A plain document does not use the GPU
(`prefersGPUCompositing` false below `gpuLeafThreshold` 4 layers, pinned by
`testTheAutomaticBackendPrefersTheGPUOnlyWhereTheDeviceSaysItWins`), and over `textureBudgetBytes` (183.7 MiB; 16383² is
~17×) even a GPU document falls back to `CoreGraphicsCompositor`. `hasHeadroom`'s only call sites are `MetalCompositor` and
`MetalFillEngine`. Full-size on the stroke path: `RasterLayerTexture.ensureContext`'s canvas-sized `CGContext` (lazily
committed, but `renderToUIImage()` mints a resident `CGImage` on every stroke); the live sandwich halves are composited
**whole** (no strip plan, RENDER §3.4/§3.8); `StrokeScratch` is *not* full-size.

### 15.3 The arithmetic (superseded by §15.5; kept for §15.6)

Model `8·4·S²` (three sandwich buffers + the 4th `ensureContext` buffer, × `hasHeadroom`'s ×2):

| | assumption | budget | max extent |
|---|---|---|---|
| A | 3 buffers, ×1, full at-rest headroom | 1837.0 MiB | 12670 px |
| B | + ×2 realism | 1837.0 MiB | 8959 px |
| C | + 4th buffer | 1837.0 MiB | 7759 px |
| **D** | + half the headroom reserved (chosen then) | **918.5 MiB** | **5486 px** |
| E | reserve three quarters | 459.2 MiB | 3879 px |

Chose 4200, **not 4096**: `testMaxCanvasExtentIsTheOnlySpellingOfItsOwnValueInAppSource` found ten literal "4096"s (nine
unrelated texture-size ceilings: `resizeUndoCostBytes` and the undo charges, `TextLayout.maximumWarpTexels`/
`maximumWarpDestinationTexels`, `PixelOps.maximumFloatingWarpTexels`, `TextOverlayView.maximumGlyphTexels`,
`DabRandom.quantum`, `BrushModulation.outputStride`). Row E's worry about a worked document was **refuted by the device**.
(Cross-check: the audit's "five declared budgets sum to 656 MiB … 850–950 MiB" at 2048×1024 — a different method — lands
near row D.)

### 15.4 Cost to the owner

None: 2048×1024 is 2,097,152 px against 6000²'s 36,000,000, 17× below.

### 15.5 The device measurement — MEASURED, moves the number to 6000

Owner's iPad 9 (`iPad12,1`, A13, 3 GB, iOS 26.5.2), 2026-09-07, **Release**, nineteen labelled launches by XCUITest on the
device with the cap raised locally; one canvas-crossing stroke per document, watched 30 s. A 250 ms sampler fsync'd
`phys_footprint` and `os_proc_available_memory()` to a file (a jetsam is SIGKILL). **The ceiling is 1850 MiB**
(footprint + available, in all 5,006 samples).

**A — fresh single-layer document:**

| extent | peak footprint | least available | % of ceiling | survived |
|---|---|---|---|---|
| 4200 | 195.7 MiB | 1654.3 MiB | 10.6 % | yes |
| 5486 | 280.2 MiB | 1569.8 MiB | 15.1 % | yes |
| 6500 | 546.9 MiB | 1303.1 MiB | 29.6 % | yes |
| 8000 | 883.7 MiB | 966.3 MiB | 47.8 % | yes |
| 9000 | 1111.1 MiB | 738.9 MiB | 60.1 % | yes |
| 10000 | 1346.2 MiB | 503.8 MiB | 72.8 % | yes |
| 11000 | 1497.9 MiB | 352.1 MiB | 81.0 % | yes |
| **12000** | **1768.3 MiB** | **81.7 MiB** | **95.6 %** | **yes, by 82 MiB** |
| **13000** | 1792.0 MiB | 58.0 MiB | — | **no** |
| 16383 | 1767.9 MiB | 82.1 MiB | — | **no** |

**B — four inked layers with undo history, then the same stroke:**

| extent | peak footprint | least available | % of ceiling | survived |
|---|---|---|---|---|
| 3879 | 512.6 MiB | 1337.4 MiB | 27.7 % | yes |
| 4200 | 572.7 MiB | 1277.3 MiB | 31.0 % | yes |
| 5486 | 617.0 MiB | 1233.0 MiB | 33.4 % | yes |
| 6500 | 856.7 MiB | 993.3 MiB | 46.3 % | yes |
| 8000 | 1119.7 MiB | 730.3 MiB | 60.5 % | yes |
| 9000 | 1141.7 MiB | 708.3 MiB | 61.7 % | yes |
| 10000 | 1429.7 MiB | 420.3 MiB | 77.3 % | yes |
| 11000 | 1547.8 MiB | 302.2 MiB | 83.7 % | yes |

**The fresh document is the binding case** (boundary between 12000 and 13000): B is 2.9× A at 4200 but converges by 11000
(1.03×). **The owner's crash reproduced:** at 16383 footprint sits ~230–280 MiB through the gesture and explodes 6.6 s after
lift (667 → 1236 → 1351 → 1397 → 1548 → 1658 → 1695 → 1768 MiB, SIGKILL with 82 left) — the **commit** (`ensureContext` + the `CGImage` readback) kills.

**Ruling: `maxCanvasExtent = 6000`** — *the largest round extent whose MEASURED worked-document peak stays under 40 % of
1850 MiB* (733 MiB, 39.6 %, interpolated; 6500 is 857, 46.3 %). The margin covers what the run did not exercise: a graded
frame's sandwich, `3·2·4·S²` = **824 MiB at 6000** (733 + 824 = **1557**, 293 spare; at 6500 1824 of 1850), asserted by
`testTheChosenCapFitsTheMeasuredDeviceCeilingWithAnUnmeasuredSandwichOnTop`. 6000 appears zero times elsewhere. Not
established: one launch per size, no blend/adjustment layers, one stroke, a freshly launched idle iPad — all point to the
cap being conservative.

### 15.6 How far the arithmetic was off

| | predicted | measured | ratio |
|---|---|---|---|
| fresh document at 4200 | 538 MiB | **196 MiB** | 2.7× too pessimistic |
| worked four-layer at 4200 | 538 MiB | **573 MiB** | within 6 % |

Row D's halving double-counted the resident cost the ×2 had already paid (a factor 2 in extent, 4 in area); row C was
closest. **Lesson: do not reserve a margin for a cost your model has already charged.** The 16383 death was predicted
correctly, including which side of the pen lift.

---

## 16. Playing an ordinary document at ~5 fps, and the crash after it (2026-09-09)

Owner, on `Test1` (two frames, a few layers, 4096², looping, fully baked), iPad 9: *"considerably lagging, making the main
thread stutter like wild, getting worse as time went on, and eventually **crashing the app**… some layers would render but
not others…"* Requirement: *"The iPad MUST be capable of playback at 24FPS regardless of what is on the canvas… The only
time complexity for playback I can see should be canvas size."* **MEASURED from their trace**
(`recording-20260908-183822.jsonl`): 26 flips between t = 0.84 and 5.91 s, intervals 0.12–0.38 s, median 0.21, mean 0.203 — **4.9 fps against 24** (0.0417 s a frame) — the
file stops at the crash (5.91 s).

### 16.1 Three costs a flip paid, none of them the bake

A plain Normal-mode stack answered `sandwichEngagesOnCanvas` **false**, so the canvas stayed on layer hosts and never read
the bake. On that flat row a flip costs one canvas-sized vector render per layer into `VectorRenderCache`
(`textureBudgetBytes` = physicalMemory/16 = **183.7 MB** on the iPad 9); a 4096² render is **67.1 MB**, so the memo holds
**two** where six are needed and never converges (*"getting worse"*, *"some layers but not others"*, the re-renders landing
async). Blanking a host did not stop it rendering (§14 had closed only the derived slot). And `SandwichKey` carries content
versions, so every flip queued two canvas-sized mid-stroke composites nothing displays.

### 16.2 MEASURED — `PlaybackBudgetBench`, Release, idle

Three vector layers, two frames, 12 strokes a cel, 240 flips; **`budgetOverrideBytes` pinned to the iPad 9's** (without it a
Mac's 768 MiB cap hides everything):

| canvas | one render | entries the memo holds | flat row, a flip | flat row | baked read, a flip | baked read |
|---|---|---|---|---|---|---|
| 2048×1024 | 8 MB | 24 | **0.4 ms** | 2508 fps | **0.1 ms** | 7372 fps |
| 4096² (`Test1`) | 64 MB | 3 | **115.9 ms** | **8.6 fps** | **9.8 ms** | **101.5 fps** |
| 6000² (`maxCanvasExtent`) | 137 MB | 1 | **183.7 ms** | **5.4 fps** | **20.0 ms** | **49.9 fps** |

Canvas rasterizations per flip: **0.03** at 2048×1024 (converges — why the owner never saw it at their size), **3.00** at
4096² and 6000², forever; **0** off the bake. `phys_footprint` is blind here (+1 MB with 192 MB of memo; third time, §13.5/6),
so counted:

| canvas | live canvas bitmaps, flat row | churn | live, baked read |
|---|---|---|---|
| 2048×1024 | 72 MB (48 memo + 24 hosts) | — | 24 MB |
| 4096² | **384 MB** (192 + 192) | **1,657 MB/s** | 128 MB |
| 6000² | **549 MB** (137 + 412) | **2,243 MB/s** | 137 MB |

That, on ~1.4 GB before jetsam, is a jetsam kill, not a leak: **no per-flip growth** (a plateau).

### 16.3 Eviction frees nothing while the host displays the render

`dropCachedImage()` clears the canvas memo; `StrokeCanvasView`'s base slot keeps the pixels, so evicting a displayed render
frees **zero** bytes and guarantees a re-render. Not fixed here: probably "on screen is not an eviction candidate", a policy
change.

### 16.4 The fix

(1) `sandwichEngagesOnCanvas` gains `|| isPlaying` — asked of playback, not of `layers × canvasBytes > budget` (the flat row
is right at rest, and the paths must not swap as a layer is added). (2) A blanked host asks for no rasterize
(`DeferredVectorRender.Step.blankedByTheComposite`, `LayerHostView.setBlanked`), extended to `isHidden` (TODO (58): MEASURED
63 renders over twelve steps with every layer hidden), and the live pair's active picture asks for none of a hidden layer (`liveActivePicture`, Dec 5: MEASURED 12 renders over the same twelve steps, iPad 9 simulator, once TODO (18)'s let-go evicted the memo it had been hitting — 0 after). (3) No mid-stroke pre-warm while playing (MEASURED 50 rebuilds in four
seconds before). A bake miss cannot freeze an unbaked scene: `updateSandwich` returns before blanking while `sandwichFull` is
nil, and an unreached frame shows the previous one (RENDER §2.10).

### 16.5 What this does not fix

Scrubbing/stepping covered since 2026-11-18 (`CanvasManager.framesAreFlipping`: a step is a flip until still 0.5 s) and the
bake reaches screen through window-sized `BakedFrameWindow` surfaces (MEASURED iPad 9 sim, 5000² × 5 layers, 12 s playback:
**10,586 MiB** handed to the render server before, **25 MiB** after; `PlaybackSurfaceUITests`).

At 4096²+ the decoded ring could not hold the frames about to be asked for (`frameRingByteBudget` 96 MB; one 4096² frame is
67 MB, 6000² 137 MB), so the 9.8 / 20.0 ms flips above are decodes. On the device 4096² is covered by RENDER §3.5
(9.9–24.6 ms, 1.7× headroom); 6000² INFERRED ~2.1× that and would miss. (See §17.4 for the ring change.)

---

## 17. The onion skin was the third renderer and nobody had timed it (2026-09-09)

**All figures MEASURED on the owner's iPad 9 (`iPad12,1`, A13, 3 GB), iOS 26.5.2, Release, by `PlaybackProbe`** (a launch
argument: seed, wait for the bake, drive the real path, write JSON, exit; no test runner). Nothing simulator.

### 17.1 Why three Mac-measured wins delivered nothing

The lock narrowing (25.6 → 1.7 ms, §11.11b), reduced thumbnail (34.1 → 1.08 ms, §11.11c) and `isPlaying` clause
(115.9 → 9.8 ms, §16.2) left the owner's trace at **4.9 then 5.0 fps**: all three benches call an engine function and none
runs a SwiftUI pass, where the cost was (`CanvasView.updateUIView`). **A bench measuring the component cannot find a cost in
the composition.** `PlaybackProbe` drives `togglePlayback()` and reports main-thread time by phase with a named
`unattributed`. `PlaybackTrace`'s runloop observers (bracketing Core Animation's commit at order 2,000,000) found 76 of 83 ms a flip inside `updateUIView` and **refuted** Core
Animation's upload: `caCommit` **0.00 ms mean over 349 commits at 4096²**.

### 17.2 What a flip cost before

Three vector layers, two frames, ten seconds; ms on main per `updateUIView` pass:

| canvas | fps | `updateUIView` | `onionComposite` | `onionClip` | `bakeRead` | ring hits/misses | `caCommit` |
|---|---|---|---|---|---|---|---|
| 512²–3072² | **24.0** | — | — | — | ~0.0 | 250/**0** | 0.00 |
| 3584² | 18.0 | 63.8 | 41.1 | 5.4 | 16.1 | 1/**128** | 0.00 |
| 4096² | 16.0 | 76.6 | 52.7 | 7.3 | 22.8 | 0/**83** | 0.00 |

Two costs, neither the bake: the **onion skin re-composited on main on every flip** (default on; 13.5 ms of 41.7 at 2048²,
52.7 at 4096²), and the **ring held one frame where a flip needs two** (fixed 96 MiB; 67.1 MB a 4096² frame: 0 hits, 83
misses; cliff between 3072² (75.5 MB for two) and 3584² (102.8 MB)).

### 17.3 The two spikes after pen-up

Owner: *"I see the ms per frame flicker **twice** after I lift the brush."* Across twelve operations at 2048², exactly two
bursts (`commit2 busy=125.1 ms [402 ms +43] [1226 ms +80]`; `undo1 busy=102.8 ms [402 +42] [1235 +58]`): one at **402 ms** is
the debounced cel thumbnail (400 ms) plus its pass; the other is the operation's own (checked: settle 1200 → 2500 ms moved
it to ~2600; 401–402 held in all twelve rows). The largest term in both is the Behind placement's ink render, which misses by
construction on every edit:

| per edit, on main | 2048² | 4096² |
|---|---|---|
| ink render (`onionInk`), mean, twice per op | **21.5 ms** | **35.8 ms** |
| worst | 68.4 ms | **110.6 ms** |
| `updateOnionSkin` whole, mean | 24.9 ms | 52.0 ms |
| thumbnail flush | 22.9 ms | 8.0 ms |
| `CanvasManager.undo()` itself | **1.26 ms** | **0.71 ms** |

**The undo press is not slow**; the "sluggish undo" is the same two bursts a stroke produces — one cause, three symptoms.

### 17.4 The fix

The onion skin was the only renderer with no queue (RENDER §2.2: main never composites). Now
`CanvasView.Coordinator.onionQueue` (serial, `.userInitiated`): main derives an `OnionSkinRenderKey`, the queue makes the
two images, `finishOnionRebuild` installs both or neither if the key stands. `onionSkinInkToSubtract` split into
`onionSkinInkRequest(at:)` and `OnionSkinInkRequest.render()`; the retry is gated on a *declined* flag (an unconditional
re-derive rebuilt forever when every call produced a fresh image). `frameRingByteBudget` is
**two frames, floored at 96 MiB, ceilinged at `textureBudgetBytes`**, above which the ring is off (MEASURED: two 6000² frames
= 288 MB killed the app, signal 9; holding one is strictly worse than none).

### 17.5 Worth, on the device (before = `9194b3f` + probe; after = the branch)

| | before | after |
|---|---|---|
| **4096², 1 layer, 2 frames, playback** | **15.9 fps** | **24.0 fps** |
| main busy, mean per runloop turn | 23.2 ms | **3.6 ms** |
| **4096², 3 layers** | 16.0 fps | **24.0 fps** |
| `updateUIView` per flip | 76.6 ms | **1.1 ms** |
| `bakeRead` per flip on main | 22.8 ms | **0.0 ms** |
| ring hits / misses | 0 / 83 | **253 / 0** |
| **2048², 3 layers** | 24.0 | 24.0 |
| `updateUIView` per flip | 14.8 ms | **1.4 ms** |
| per edit main busy, 2048² | 91–152 ms | **46–93 ms** |
| per edit main busy, 4096² | 64–214 ms | **20–121 ms** |
| onion calls on main | 100 % | **0 %** |

24.0 fps is the clock (`intervalMs` p50 41.7, p90 42.1); `vectorRasterizesDuringPlayback` **0** at every size.

### 17.6 What is left

| canvas | layers | distinct frames | fps | ring hits/misses |
|---|---|---|---|---|
| 2048² | **8** | **6** | **24.0** | 257 / **0** |
| 4096² | 3 | 2 | **24.0** | 255 / **0** |
| 4096² | **6** | **4** | 22.0 | 11 / **218** |

**The boundary is canvas area × distinct frames in the loop: about two 4096² frames or six 2048² ones on a 3 GB device**
(the ring affords two 67 MB frames; a miss is a 19 ms LZ4 decode; off-main decode 28 ms mean cannot get more than ~one frame
ahead of 24 fps). Also: `onionFrames` (neighbouring cels' reduced rasterize, still on main for `derivedCelContent`) 6.9 ms
mean / 54 ms worst at 4096²/4 frames vs 0.03 ms at two (`residentBudgetBytes` 64 MiB, 16 MB a 2048² skin); the debounced
thumbnail is now the largest main term of an edit (**22.7 ms** at 2048²); above ~4900² the ring is off (decode 22.8 ms of
41.7 at 4096², so 6000² would not fit); **6000² is jetsam-killed before playback on both binaries** (pre-existing, BUGS.md).
The limit is not disk (read 0.1 ms) but the LZ4 decode and memory for two decoded frames; the lever is a smaller decoded
representation.

---

## 18. The cel thumbnail was the fifth renderer, and the onion skin plays no part in playback (2026-09-09)

All MEASURED on the owner's iPad 9 (`iPad12,1`, A13, 3 GB, iOS 26.5.2), **Release**, `PlaybackProbe -probeMode edit
-probeEdits 6` (18 operations), no test runner; `tools/probe-run.sh`, `tools/probe-report.py`.

### 18.1 What an edit still paid on main

| document | main busy | `thumbnailFlush` | of which `thumbnailFlatten` |
|---|---|---|---|
| 2048², 3L, **1 stroke/cel** | **76.7 ms** (48.6–105.8) | 27.6 | 25.4 |
| 2048², 3L, **40 strokes/cel** | **115.4 ms** (80.4–132.1) | 74.6 | 73.7 |
| 4096², 3L, 1 stroke/cel | 44.5 ms (21.0–80.2) | 7.1 | 6.3 |

The only term that grew with what the artist had drawn (against the bar *"no matter how many strokes or cels or layers"*).

### 18.2 Fix

The sink resolves the job on main, draws on a serial `.userInitiated` queue via the already-thread-safe
`CanvasManager.celThumbnailImage`, installs only if the `LayerContentVersion` still stands, else **re-queues**.
`flushPendingThumbnailRegens()` stays synchronous; `regenerateAllThumbnails()` untouched.

### 18.3 Worth (same device, back to back)

| document | busy before | after | `thumbnailFlush` on main |
|---|---|---|---|
| 2048², 1 stroke | 76.7 ms | **49.9 ms** | 27.6 → **0.11** |
| 2048², 40 strokes | 115.4 ms | **41.2 ms** | 74.6 → **0.11** |
| 4096², 1 stroke | 47.8 ms (3 runs) | **43.5 ms** (3 runs) | 7.1 → **0.07** |

The work moved, it did not shrink: `thumbnailFlatten` 25.4 → 23.3 and 73.7 → 72.7 ms, `onMainCount` **18 → 0**;
`thumbnailInstall` 18 per run.

### 18.4 Memory: unchanged

`phys_footprint` proxy, peak / end / growth MB:

| document | | peak | end | growth |
|---|---|---|---|---|
| 2048², 1 stroke | control / fixed | 469 / **463** | 462 / **458** | +184 / +184 |
| 2048², 40 strokes | control / fixed | 466 / **464** | 461 / **458** | +186 / +184 |
| 4096², 1 stroke | control / fixed | 972 / **978** | 608 / 608–609 | +50 / +50 |

The first 4096² pair read **877 vs 1028 MB** (looked like a 151 MB regression); repeats: control 877/1019/1019, fixed
1028/893/1019/972 — one sample of a 67 MB-a-layer transient. End resident 608–609 in every run. 6000² not measurable
(jetsam, §17.6); bound MEASURED to 4096², INFERRED above.

### 18.5 The onion skin during playback — owner, 2026-09-09: *"Hide it during playback"*

| | 2048², 3L, 4 frames | 4096², 3L, 2 frames |
|---|---|---|
| `onionComposite` calls | 258 → **0** | 128 → **0** |
| `onionComposite` total | 4,919 ms → 0 | 7,104 ms → 0 |
| `onionClip` total | 446 ms → 0 | 914 ms → 0 |
| `onionFrames` (main) | 40.3 → 1.0 ms | 10.0 → 0.5 ms |
| fps / p50 / p90 | 24.0 / 41.7 / 42.1 → 24.0 / 41.7 / 42.2 | 24.0 / 41.7 / 41.9 unchanged |
| footprint over run | — | falls 17 and 77 MB |

Nineteen ms a flip at 2048², 55 ms a composite at 4096², on a background core that is also baking. Headroom and clarity,
not frame rate. The rule lives on **`OnionSkinSource.visibleFrames(for:)`**, the protocol. Per-flip main busy moved 9.8 →
14.3 ms (2048²) and 16.7 → 15.0 (4096²): signs disagree, variance (busy windows 1565 → 830).

### 18.6 What is left, and one unexplained thing

The **unattributed remainder** is unchanged (43.1 → 43.5 ms per edit at 2048²; 41.9 → 45.0 on the repeat) — SwiftUI's
view-graph update plus the CATransaction commit; **87 %** of an edit's main cost at 2048²/1 stroke. Lever: fewer/narrower
invalidations (the tile off `@Published layers` — done in §18.7). **Open:** `thumbnailFlatten` *falls* with layer count off
main too: **29.3 / 26.5 / 8.9 ms for 1 / 3 / 8 layers** (on main 29.2 / 23.1 / 9.0). Right-shaped mechanism, wrong sign
(INFERRED: an evicted reduced base takes the `.full` walk of one element). **Pre-existing, not fixed:** the backfill's
`install` compares `LayerContentVersion(cel: live)` without `derived:` against a version captured with it, so a derived cel
is skipped by every backfill (harmless; wants its own test).

### 18.7 An edit raised two whole-editor passes and now raises one (2026-09-10)

MEASURED, owner's iPad 9, Release, same probe, control `4708f2b`, back to back. **Span counts** per 18 operations (2048², 3L,
2 frames, 1 stroke):

| span | control | fixed |
|---|---|---|
| `bodyDrawing` | 36 | **18** |
| `bodyTimeline` | 36 | **18** |
| `bodyToolbars` | 72 | **36** |
| `updateUIView` | 36 | **18** |
| `timelineTrack` | 36 | **18** |
| `timelineKey` | 36 | **18** |
| `timelineRebuild` | 18 | **0** |
| `timelineTilePaint` | — | **18** |
| `thumbnailFlush` / `Install` | 18 / 18 | 18 / 18 |

Same halving at 40 strokes. Duration:

| document | control | fixed | on-CPU | unattributed/edit |
|---|---|---|---|---|
| 2048², 1 stroke | **49.9 ms** (50.2, 49.5) | **35.7 ms** (35.6, 35.9, 36.1, 35.2) | 39.1 → 25.9 | 43.5 → 34.2 |
| 2048², 40 strokes | **42.1 ms** (42.1, 42.1) | **34.2 ms** (34.0, 34.3) | 30.9 → 26.4 | 38.4 → 33.0 |

(spreads 0.9 and 0.7 ms against a 14.2 ms gap). Stalls ≥10 ms landing 300–800 ms after an operation: control **29 over 36
operations**, fixed **0 over 72** (at 40 strokes the control shows no burst but still costs 8 ms more — the span count is the
fact). Opened up, a control commit reads `[425+16] [1239+27]` and a fixed one `[1239+27]` (the second is the next operation).

**Storage:** `ThumbnailTile` is a small class held by `Cel` and `Layer` as a `let`; `thumbnail` is a `nonmutating` accessor,
so there is **one** place a tile is kept. `objectWillChange` fires **0** times across `installThumbnail`, **1** across an
ordinary stored write (`ThumbnailRenderLogicTests`). Semantics: two `Cel` values with the same id share the cell, so a
duplicate must be given the image explicitly. `thumbnailInstalled` (sent only by `installThumbnail`/`clearThumbnail`)
repaints one block (`timelineTilePaint` **0.2 ms**) and coalesces the rail reload; the tile left `TimelineLayoutKey`.

**Corrections:** the install was **0.2 ms**, not 8–12; the remainder is the cost of **both** passes (removing one buys 14.2,
leaving 34.2 — the edit's own pass is the dearer).

**Memory unchanged:** control 469/462/185, 465/458/184; fixed 467/462/185, 467/462/188, 465/460/186 ×2 (1 stroke), 463/458/184,
464/458/184 (40).

**Not measured:** the layer rail is closed in `PlaybackProbe`, so `LayerPanel.body` and `LayerStackListView.reload` never
ran. `Layer.thumbnail` mirrors the active cel's — a pre-existing second truth (why the rail shows the last tile for a layer
with no cel at the playhead).

**The publish was load-bearing.** Eight XCUITests reddened at `4476fad`: a stroke's ink goes into the texture/canvas the cel
already references, so `@Published layers` does not move; the only diff was the debounced tile install. With it gone a lift
raised no pass, so `syncFrameBake`, `updateSandwich`, `updateOnionSkin` never ran. Fix: `strokeEnded` sends
`objectWillChange` (as `celContentChangedOutsideStroke`, image import and video insert always did). The count stands because
`PlaybackProbe.commitStroke` sends it itself and never calls `strokeEnded`. **A fixture reaching the model through a
different seam than the artist measures a different program.** Pin:
`testAStrokeLiftRepublishesTheDocumentEvenThoughTheInkItselfDidNot` (0 emissions across the ink, 1 across the lift).

---

## 19. The autosave, and what one costs the artist's thread (2026-09-17)

TODO (76): a save *"must not lag out the main thread or operations"*. Main's whole share is `SaveSnapshot.init`
(`SaveProfile.snapshotSeconds`); the rest, the tile composite included, runs on `saveQueue`. MEASURED 2026-09-17, Debug,
`persist` sim (iOS 26.5, iPad Pro 13" M4), `testWhatOneAutosaveCostsTheMainThread`: 2048×1024, 50 inked raster cels, one
touched:

| one autosave | |
|---|---|
| **on main** (`snapshotSeconds`, best of three; 0.3/0.3/0.3, **Release 0.2/0.2/0.2**) | **0.3 ms** |
| per-cel walk, `saveQueue` | 19.8 ms |
| validate + stash + rename + refresh | 19.7 ms |
| total `saveQueue` | 45.7 ms |
| PNGs encoded / cloned | 1 / 49 |

Release's other columns within 1 ms (19.7 / 19.0 / 44.3). Test budget **2 ms**, opt-in `PAINTAPP_AUTOSAVE_BUDGET`; counts
asserted always. Device INFERRED (§1's ~1.3×): well under 1 ms. The incremental write is `ProjectStore.PackageLedger`,
fail-closed: an unchanged cel is `clonefile(2)`'d from the live package; anything that does not line up is re-encoded. Same
run: an untouched 32-cel gallery exit **18.6 ms** vs item 15's 117.1 (`pngsEncoded` 0, `pngsReused` 32); see §5. Not
claimed: no hitch ever — a mid-stroke snapshot would hand the next dab a canvas-sized copy, so `ContentView.autosaveIsHeld`
holds during strokes, playback, resize and anything interactive. `AutosaveClock`: 2.5 s after the last edit or 30 s after
the first unsaved one.

---

## 20. The Lens Blur's two gathers at the owner's canvas (2026-09-17)

MEASURED on the simulator, Debug, 96.7 % idle, `LensBlurEffectLogicTests.testLensBlurCostAtTheOwnersCanvas` (opt-in
`PAINT_PERF_HEAVY` via `launchctl setenv`, §11.12). A GPU figure; `MetalEffectEngine.apply` uploads and reads back per call.

| 2048×1024, one call | ms |
|---|---|
| Lens Blur, radius 16, 64 aperture + 16 fill samples (three takes) | **35 / 34 / 36** |
| Lens Blur, radius 0 (upload + readback only) | 22 |
| Gaussian Blur, radius 16, two passes | 24 |

The two gathers cost **~13 ms** (Gaussian ~2–8, read 28 against a 20 ms round trip once), **fixed whatever the radius** (80
bilinear taps, 320 texel reads; `Effect.lensBlurSampleOffsets`). Aperture alone: 30 / 29 / 31 against 20. Why 64 + 16: one
gather of 64 drew a 15 px highlight at radius 63 as dots (`0.22 r` apart); 256 would be 4× for spacing still 7 px; the fill
pass is an effective 1,024-sample kernel (`LensBlurUITests`). Device INFERRED at §1's ~1.3×.

## 21. A live stream frame was a canvas-sized upload to the render server, 30 times a second (2026-09-17)

The finding is the iPad's, from its crash logs, about `backboardd`: four `JetsamEvent` reports (2026-09-14 20:35, 22:49;
09-15 04:24, 04:25) kill it for `per-process-limit` at **1940 MB resident** (black screen and respring; TODO (97)), with
`videocodecd` alive at 135–292 MB, PaintSoftware at 576–926 MB (never killed), wired 1.4–1.9 GB of 3. Two earlier
`vm-pageshortage` events (09-13 23:07, 09-14 18:20) show `backboardd` already at 1940 MB. Each tick region-repaired into a
fresh canvas-sized renderer and assigned a **new canvas `CGImage`** as layer contents, up to 30 Hz. The simulator does not
reproduce the growth (device figure INFERRED); what was MEASURED is that the churn is gone:

| sim, 2048², 1280×720 pattern, 150 s | render server (guest) | app |
|---|---|---|
| before, 30 Hz canvas-sized contents | 69–101 MB footprint, **154–187 MB RSS, oscillating** | 152–214 MB |
| after, surface view (`WindowSurfaceView` since §29) | 69 MB, **126,592 KB RSS, constant** to the byte | 200–204 MB |

(`SimRenderServer` 375–396 → 363–388 MB, noise.) Tick cost unchanged: **23–29 ticks/s, mean 0.38–0.48 ms, max ≤1.5 ms**
(stage 2: 0.2–0.5). **Fix:** draw the element's *window* (footprint, quad-clipped, true z-order) into one of two
`IOSurface`s per stream element, off main, through the same walk (`VectorCanvas.drawStreamWindow` / `drawLocalContent`);
nothing canvas-sized per frame; the memo is still region-damaged but the host does not redraw its base while a surface is up.
`WindowSurfaceViewLogicTests`: 100 frames are two `IOSurface` contents objects. Also fixed: Bake Frame kept the decoder's
pool-wrapping `CGImage` (each bake grew the pool by a 1080p frame; 135–301 MB is ~16–36 buffers) — now copies; undo steps
during streaming held the frame — `StreamPicture` shares it by reference.

---

## 22. The fill's memory is the region's, and the 6000 ceiling stays (2026-09-17)

TODO (86), owner: *"canvas sizes over 6k are banned, as well as using the fill tool because it takes too much memory... The
fill tool especially, I don't see why it should ever have a memory complexity which is affected by the canvas size. For the
canvas size, if it is genuinely too much to put into memory, then experiment with virtual memory caching like the renderer
already does with layers."*

### 22.1 What scaled the fill, and what bounds it now

Every fill buffer was the canvas — about **70 bytes a canvas pixel per gesture**: 147 MB at 2048×1024, 1.2 GB at 4096², 2.5 GB
at 6000² — and `fillBudgetBytes` (183.7 MB) refused sessions above ~2200² (bucket) / ~2000² (lasso). **`Engine/FillWindow.swift`**
cuts every buffer to a window: lasso = loop bounds + **88 px** halo (exact); bucket starts at 1024² and grows toward the
sides paint reaches (`paintedReaches`), at most ~4× the region's box. Over budget it works at the largest fitting scale and
maps the path back; `SessionOutcome.tooLarge` is deleted; `hasHeadroom` is the one refusal (test seam
`availableMemoryOverrideBytes`). `Cel.fillPreview` is a `FillPreview` (image over its window rect); that tier's persistence,
package role, undo field, resize and flip arms were dead and are gone. MEASURED `FillFootprintBench`, iPad Pro 13" M4 sim,
Release, `phys_footprint` before and peak with the display render resident, a 200 px box of ink, lasso then tap:

| canvas | lasso Δ | bucket Δ | the two windows | canvas frame |
|---|---|---|---|---|
| 2048² | 21.4 MB | 33.9 MB | 456² / 1024² | 16 MB |
| 6000² | 15.2 MB | 48.5 MB | 456² / 1024² | 137 MB |
| 8192² | 18.9 MB | 57.1 MB | 456² / 1024² | 256 MB |

(was 243 MB, 2.1 GB, 3.9 GB). The bucket climbs 23 MB over 16× because **CoreGraphics copies every source row a clipped draw
touches at full stride** (`1024 × canvasWidth × 4` = 8/24/33 MB, transient; cropping shares rows) — named in
`compositeReferenceRGBA`. Flatness within 32 MB asserted only under `PAINTAPP_FILL_FOOTPRINT=1`.

### 22.2 The ceiling — now a function of the device

§15.5 fixed 6000 for brush input; a 6000² document then died in the *bake*. `PlaybackProbe` gained `-probeBudgetBytes`, a
50 ms footprint sample through bake and play, and `-probeGraded` (Multiply on layer 2). `phys_footprint` peak minus the
process at rest, **Release**, iOS 26.5 sim, budget 192 MiB (a proxy; device ceiling **1850 MiB**, §15.5):

| document | 4096² | 6000² | 7000² | 8192² | 10000² |
|---|---|---|---|---|---|
| 1 vector layer, 2 frames, bake + 5 s play | 521 MB | 788 MB | — | 1398 MB | — |
| 3 layers, 2 frames, bake + 5 s play | — | 832 MB | — | 1459 MB | **2066 MB** |
| 3 layers, 3 stroke commits with undo/redo | — | 832 MB | — | 1257 MB | — |
| the same, **graded** | — | **1089 MB** | **1811 MB** | **2363 MB** | — |

Plain documents would survive to ~9000²; **a graded document with a stroke in flight breaks first** (7000² at 98 %, 6000² at
59 %). **Owner, 2026-09-24:** *"No part of this program should be specifically tuned for this ipad only... running the paint
app on a better ipad or another device should not necessarily limit the canvas size to 6k, only whatever is best."* So
**`CanvasManager.maxCanvasExtent` is a function of the device**: the graded row fit to a line in pixel count
(`gradedWorkingSetBytes(atExtent:)`, ≈42.25 bytes/px − 288.6 MiB), solved for the extent costing
`gradedWorkingSetBudgetFraction` (**0.63**) of `os_proc_available_memory()`, rounded down to 250 px. Reproduces 6000 on
1850 MiB; twice the budget gives 8000. `CanvasGeometryLogicTests` pins fit and answer. Fill and undo budgets were already
device-derived. **What would move it:** the graded edit probe at 7000² on the owner's iPad:

```
xcrun devicectl device process launch --device E3B83820-… Starg.PaintSoftware -playbackProbe \
  -probeWidth 7000 -probeHeight 7000 -probeLayers 3 -probeGraded -probeMode edit -probeEdits 3
```

The old 6000² bake death is 788 MB on this proxy — nowhere near 1850: the device holds twice as much, or the ring
switch-off fixed it. Only the device says.

### 22.3 Two traps, now refusals

Two `EXC_BREAKPOINT`s on the iPad: (1) CoreGraphics refusing a canvas context makes **UIKit skip
`UIGraphicsImageRenderer`'s drawing block** (MEASURED: `ran=false`, `cgImage == nil`), leaving an IUO nil in
`VectorCanvas.walk`; (2) `Data.init(count:)` fatals on a nil malloc under `FrameBakeStore.loadDecoded`. Both answer nil, signal
`MemoryPressure.Level.allocationRefused` and raise `CanvasNotice.Kind.outOfMemoryToDraw` (`MemoryBudgetLogicTests`).

---

## 23. The flight recorder is always on, and what it costs a stroke (2026-09-24)

TODO (110), owner: *"constantly recording my actions would produce way too much data space."* `ActionRecorder` keeps a
90-second ring of cheap events and writes nothing until `CanvasTouchAudit` finds the canvas unresponsive or Save Last 90
Seconds is picked. MEASURED 2026-09-24, Debug, `freeze` sim (iPad Pro 13" M4, iOS 26.5), 97 % idle,
`PerfBaselineTests.testFlightRecorderCostOnAStroke`, real tap, thirteen named recognizers (as then built):

| | run 1 | run 2 | run 3 |
|---|---|---|---|
| ring event (`model`, 2 fields) | 505 ns | 472 ns | 474 ns |
| ring event (`recognizer`, 5 fields) | 569 ns | 549 ns | 551 ns |
| **per stroke sample** (nothing written) | **180 ns** | **187 ns** | **172 ns** |
| per began/ended event (sweep of 13) | 4.47 µs | 4.48 µs | 4.49 µs |
| gate with both sinks off | 115 ns | 115 ns | 115 ns |
| 500-sample stroke, flight off (median of 5) | 16.18 ms | 16.07 ms | 15.87 ms |
| **500-sample stroke, flight on** | **16.24 ms** | **16.27 ms** | **16.30 ms** |
| delta | +0.06 ms | +0.21 ms | +0.43 ms |

Release (in the tier / alone): `model` 41 / 32 ns, `recognizer` 167 / 145 ns, sample 20 / 18 ns, sweep 2.5 / 6.5 µs, gate
0 / 1 ns, 500-sample stroke **9.90 → 10.01 ms (+0.11)** / 29.73 → 30.26 (+0.54). **Costs a stroke nothing measurable.** The
first cut (sweep every event, linear lookup) was +3.2 ms (20 %). Ring ≤5,000 events, INFERRED ~1 MB.

**2026-10-13, per-touch move counts and ids.** MEASURED, base `70a6fc4` vs the change alternated on one sim, 66 % idle,
three runs each (four base Debug), medians (12 recognizers):

| | Debug before | Debug after | Release before | Release after |
|---|---|---|---|---|
| per began/ended event | 4.63 µs | 5.18 µs | 2.63 µs | 2.87 µs |
| per move: the count (a **stand-in** — `UITouch` cannot be built headless) | — | 400 ns | — | 83 ns |
| 500-sample stroke delta | +0.03 ms | +0.24 ms | −0.01 ms | −0.02 ms |

(stroke 16.4 ms Debug, 9.4–10.4 Release). Debug delta ≈ the sum (0.2 ms, 1.4 %); Release inside scatter (−0.04, +0.39,
−0.02; base −0.10, +0.14, −0.01, −0.01). `willSend`/`didSend` loops not included (INFERRED tens of ns).

---

## 24. A transform under the finger, and the three ways it lagged (2026-10-02)

TODO (125)/(136)/(140), one task: *"moving a transform layer is extremely laggy … especially when I am recording my
movement for keyframes"*; *"Using the folder move is extremely laggy"*; *"editing the nodes on a transform in the graph
editor lags heavily."* MEASURED **Release**, iPad Pro 13" M4 sim (iOS 26.5), ~94 % idle (one baseline started at 29 %), the
artist's gestures by XCUITest (Move box 240×60 pt at 120 pt/s after 0.3 s; folder Move same; graph node 40 pt at 20 pt/s),
2048×1024, three vector layers of forty strokes, one cel each over 12 frames, a transform layer keyed 0 and 11 (410 px),
playhead 5; two runs a cell:

| entry point | | baseline (`aa5c384`) | after |
|---|---|---|---|
| **transform layer's Move box** | updates processed | **1.9–2.0 /s** (681–688 ms each) | **60.5 /s** |
| | main per update | **~630 ms** (three posed renders) | **7.4 ms** (p90 7.9) |
| | pictures on screen | 4.4 /s | **60 /s** |
| | bakes composited during drag | 2 (≈955 ms CPU) | **0** |
| | box comes up | **2.79 s** | **0.24 s** |
| **graph-editor pose node** | updates processed | 40.6 /s | 40.2–40.7 /s |
| | main per update | 6.7–7.0 ms | 7.2–7.4 ms |
| | pictures during drag | **0** (frozen) | **35 /s** |
| | picture age at an update | **965 ms** mean, 1.97 s max | **38–41 ms** mean, 286–301 max (first update) |
| | bakes / live-pair composites | **5 / 6** (≈1.86 s + 1.79 s) | **0 / 0** |
| **folder's Move** (plain / posed) | updates | 60.5 / 41.9–60.5 /s | 52–55 / 60 /s |
| | main per update | 2.0–2.6 ms | 1.4–2.3 ms |
| | pictures | one per update | one per update |

### 24.1 Three bottlenecks

The Move box was a floating piece, so the compositor was refused and every tick re-posed three canvas-sized rest-space bakes
on main (§14's 71.9 ms × 3). The graph node kept the compositor and starved it (live pair and bake restarted each tick,
nothing landed; the picture arrived ~660 ms after release). The folder's Move was already the cheap shape (bitmap under a Core Animation transform; ~0.38 s lift; the
baker composites twelve frames ≈780 ms of unread pictures) — **not reproduced as a per-update lag; owed on the device**.

### 24.2 The mechanism

`LiveTransformEdit`: cut the frame around the moving leaves (`[RenderNode].cut(around:)`), composite bands once off main,
re-pose with a Core Animation transform per update; nothing the edit changes is rasterized until release;
`FrameBaker.isSuspended` for the gesture; bands stay until the result's pair or bake lands. A floating piece keeps its own
latch and shares the baker hold. Left: ~7.4 ms/update is the SwiftUI pass a document write raises (§18.7's ~35 ms on the
iPad 9 → INFERRED ~25–30 updates/s); first graph update waits ~300 ms for the band mint.

### 24.3 The graph node's pass is gone (2026-10-10)

TODO (154), `recording-20261009-234428.jsonl`. MEASURED there (iPad 9, Release, per 2 s): 41–72 passes, `mainBusy`
1005–1477 ms, **20–26 ms of main a tick** (~3.5 named). Cause: each tick wrote six fields of `layers[i]` — six
`objectWillChange`, a whole-editor pass and a timeline rebuild. Fix: the drag holds its curves as
`CanvasManager.livePose` (not published); `onLivePoseMoved → showMovingBands`, `renderTreeAndPoses(…holding:)`; the lift
writes once through `setPoseChannelTracks`/`poseDelta(replacing:of:)`, one undo step. MEASURED **Release**, iPad Pro 13" M4
sim, 95–98 % idle, rotation node 40 pt at 20 pt/s (~70 ticks / 1.98 s), two docs (cold start; the owner's
scene, 2048×1024, eight layers, two folders):

| per drag tick | before (`cc46aef`) | after |
|---|---|---|
| `objectWillChange` | **6** | **0** |
| SwiftUI passes | **1** | **0** |
| `bodyToolbars` / `timelineKey` / `timelineRebuild` | 2 / 2 / 1 | 0 / 0 / 0 |
| `viewDraw` | 3 | 1 (the band) |
| main, cold start | **9.05, 9.35 ms** | **3.38, 2.93 ms** |
| main, owner's scene | **10.87, 10.59 ms** | **4.06, 3.42 ms** |

The lift costs 7 `objectWillChange` and one pass. Left per tick: band redraw 0.77 ms, tick + re-pose 0.50 (walk/bands 0.35),
~2 ms outside named spans. `LiveTransformEditUITests`: 37 updates over 2 passes (`passes:` on `canvas.host`). INFERRED on
the iPad 9: the recording's 20–26 ms against this harness's 10.6–10.9 ms for the same pass puts this path at ~2.2× the simulator (§25's ~9× is a different path), so a tick ~6.5–9 ms. **Not changed:** a grade's
or target scalar's node still writes each tick (only compositing shows it); a sideways key diamond follows at lift.

### 24.4 The Move box's pass is gone too (2026-10-11)

TODO (164), *"Yes, same mechanism"*: each tick wrote `layers` and `floatingPiece` (3 `objectWillChange`, one pass). Now the
gesture (`CanvasManager.boxNudge`) holds travel, the pose is `livePose` fed to bands via `onHeldPictureMoved`,
the overlay uses `shownFloatingPiece`; the lift routes once through `commitContainerPose`/`containerPoseMove`, so nothing is
put back. MEASURED **Release**, iPad Pro 13" M4 sim, quiet machine, §24's box drag (~115 updates, 2.6 s) twice per run, two
runs per doc (`5c58638` before):

| per drag | before | after |
|---|---|---|
| `objectWillChange` | **347–350** | **1** |
| `updateUIView` passes | **116–118** | **1–2** |
| `passes:` (drag + lift) | 117–119 | 2–3 |
| main a tick, cold start | **9.05–9.22 ms** | **1.29–1.47 ms** |
| main a tick, owner's scene | **9.86–9.98 ms** | **1.29–1.51 ms** |
| lift (next second): `objectWillChange` / passes / main | 4–5 / 1 / 15.4–28.0 ms | 3–4 / 1 / 12.6–16.8 ms |

`moves:` 112–116 either way. INFERRED (2.2×): ~3 ms a tick on the iPad 9 (was ~20–22). Pins:
`testATransformLayersMoveIsDrawnUnderTheFingerOnEveryUpdate` (≤4 passes), `LiveTransformEditLogicTests` (0 publishes). **Not
changed:** the Duplicate Offset box still writes its grade preview each tick (`BoxNudge.foundGrade`); a raster Move's piece
writes `floatingPiece` per tick (marching ants).

---

## 25. A stream on a hidden layer was the busiest thing on an idle iPad (2026-10-10)

TODO (156), `recording-20261009-234547.jsonl` (6.85 s): *"weird lagspikes randomly where I can see the first 16 or so frames turn
orange momentarily with 0 input."* Idle windows (per 2 s): main ~33 % busy (`mainBusy` 650–685 ms, ~340 wake-ups), 14
`storeDecode`, 31 `renderLanded`, one thumbnail, one `updateUIView`, a 43–46 ms spike. **Cause:** a stream element on a
hidden layer in a hidden folder in a 16-frame cel was still fed and settled (`commitStreamFrames` moved
`documentVersion`), so 16 frames re-dirtied, the thumbnail redrew and the editor re-passed — all bookkeeping (the key did
not move). MEASURED iPad Pro 13" M4 sim, the owner's scene (above, §24.3), `tools/stream/fake-streamer.py
--pattern` with ffmpeg stop/start (1.2 / 1.4 s), no touch, windows 10–30 s after open; device not measured (main thread ~9×
quicker here than the A13):

| per 2 s window (mean) | before | after |
|---|---|---|
| Release: main busy | 74 ms | 9 ms |
| Release: wake-ups | 139 | 9.5 |
| Release: decodes / landings / thumbnails / passes | 10 / 22 / 0.7 / 0.7 | 0 / 0 / 0 / 0 |
| Debug: main busy | 65 ms | 7.5 ms |
| Debug: wake-ups | 136 | 8.8 |

Fix: a layer nobody can see is neither fed nor settled, and `H264StreamDecoder.announcesFrames` is off while none is. A
visible stream cost 3–11 real composites and writes per window (900–1,700 ms of Mac worker time) — **removed whole by TODO
(162)**: a stream is reference (STREAM.md §2.13), no bake contains it, no settle re-marks the span
(`testAStreamsFramesDirtyNoFrameAndPublishNothing`).

## 26. The sandwich carries a floating piece, and a guide above the pen stays (2026-10-10)

TODO (160): *"when I have a drawing guide on the bottom of my drawing disappears if i try to lasso move… [and above] it
again disappears but when I am drawing."* The Guide effect is compositor-only: a floating piece took the compositor away,
and a live pair composited layers above onto transparency. Fix: cut the pair around hosts carrying a piece (`liveHostRun`,
`floatHostLayerIndices`); where the band above blends or grades (`liveHostsSitBetweenTheHalves`) composite the rest with
their leaves hidden (`[RenderNode].hidingLeaves`) and the hosts draw over (`LivePairCut.overHost`). MEASURED **Release**, iPad
Pro 13" M4 sim, 96 % idle, strokes 0.5 of paper at 200 pt/s (~150 ticks), lasso Move drags 0.15 (~44 ticks), two runs per
build (`f29e2e4` before):

| main thread | Guide below — before | after | Guide above — before | after |
|---|---|---|---|---|
| per stroke tick (ms) | 2.31–2.99, med 2.65 | 2.19–3.01, med 2.63 | 2.61–3.05, med 2.83 | 2.27–2.97, med 2.53 |
| per lasso-drag tick | 1.10–2.26, med 2.00 | 1.05–2.25, med 1.71 | 1.20–2.15, med 1.57 | 1.39–2.26, med 2.12 |
| lift, 1.5 s after the latch | 37.0, 40.9 | 53.7, 55.9 | 36.4, 36.2 | 45.2, 47.7 |

Per tick no change; the **lift costs ~10–15 ms more** main. Not measured: device; the over picture's composite.

## 27. Gap closing is a cut, not a re-run (2026-10-10)

TODO (158). Now `FillBasins`: one distance map and watershed per press; each slider value is a union-find over the merge tree
and a GPU table lookup (`basinRegion`). The GPU scanline flood and lasso barrier pass are deleted; the distance map is capped
at `FillBasins.ceiling`. MEASURED **Release**, iPad Pro 13" M4 sim, 95–97 % idle, `FillGapClosingBench`: 2048×1024 buffer, a
600 px box with a 6 px opening, press = first `fill`, tick = later fills with Gap Closing 9…39 px; 5 presses, 55 ticks
(`c89d8a5` before):

| ms (median) | inside box — before | after | open page — before | after |
|---|---|---|---|---|
| press | 39.4 | 48.8 | 34.5 | 45.8 |
| slider tick | 34.7 | 3.2 | 30.0 | 2.0 |

Tick **11–15× cheaper**; press ~10 ms dearer (CPU watershed ~25 ms over 1.7 M px vs ~30 ms GPU flood + jump flood; 63 ms before
the cap and raw-buffer rewrite; the cap took a big open fill to ~24, standalone `swiftc -O`, MEASURED). Not measured: the
device; a press on an enclosed shape in the first window.

## 28. A fill slider's tick is a render and nothing else (2026-10-11)

TODO (157), `recording-20261009-235645.jsonl`: *"The gap closing slider… is being janky."* MEASURED there (iPad 9, per 2 s):
`mainBusy` 718–1498 ms, 5–7 `bakeComposite`, 5–10 `sandwichComposite`, 46–112 `storeDecode` (34–83 on main), 38–113
`updateUIView`. Cause: the value was `@Published` and each render wrote `Cel.fillPreview` — a pass and a document change per
tick. Fix: `FillSettings` observed by two views; the picture in `CanvasManager.liveFill` via `onHeldPictureMoved`, host
stays live (`heldHostLayerIndices`); commit writes once; `Cel.fillPreview` deleted. MEASURED **Release**, iPad Pro 13" M4
sim, 96–97 % idle, a Multiply layer, a gapped square filled, Fill slider dragged at 80 pt/s (~10 s); `197fb34` before:

| per 2 s of drag | before | after |
|---|---|---|
| `mainBusy` | 1375–1577 ms | 515–914 ms |
| `updateUIView` | 112–116 | 0 |
| `bakeComposite` / `sandwichComposite` (off main) | 5–10 / 18–20 | 0 / 0 |
| `storeDecode`, on main | 73–115, 36–99 | 0 |
| across both drags `passes:` / `rebuilds:` / `moves:` | 477 / 74 / — | 0 / 0 / 74 |

Left: the same drag over a non-adjustable fill costs 685–711 ms a window (touch, panel, CA), so the fill's share is ~1.5–2 ms
a tick from ~6–7.5 (INFERRED, ~114 ticks). `FillSliderLiveUITests`: ≤2 passes. Not measured: device. (§34.1 then drew it
into a surface pair.)

---

## 29. A live element edit was a document write per tick, and the render server died of the pictures (2026-10-12)

TODO (173), `JetsamEvent-2026-10-12-014605.ips`, `-014655.ips`, `recording-20261012-014643.jsonl` (iPad 9, `6bccc68`):
*"just recorded a crash … used the select edit tool on some fills, and changed the color around."*

### 29.1 What the reports say

**jetsam killed `backboardd`** (`per-process-limit`) at **1,940 MB** (118,400 pages, 8 days old) and **1,993 MB** (121,637
pages, 50 s old); PaintSoftware at 1,299 / 1,057 MB, lifetime peak 1,833, never killed (§21 by another door). **Not
accumulation** (second death inside 50 s). Last window: `sandwichComposite` ×4 (≤472 ms), a 1,218 ms `bakeComposite`, 25
main `storeDecode`s, `mainBusy` 1,057 ms, 20 passes, on a **4096²** document. **Refuted suspects:** (157), (158), (160)/(165),
(161); nothing in the app leaks.

### 29.2 The mechanism

Every `previewSelectionEdit` / gradient tick wrote the document: a pass, bake key, re-bake, live pair, onion rebuild,
thumbnail and a fresh canvas-sized `CGImage` as contents (64 MB at 4096²). MEASURED **Release**, iPad 9 sim,
`PlaybackProbe -probeMode recolour`: 4096², five vector layers × two frames, 192 MiB budget, six fills, whole canvas lassoed,
100 ticks 80 ms apart; `UIImageView.image` swizzle counted images ≥4 MB; machine shared (5–50 % idle):

| 100 ticks, 4096² | footprint growth | canvas images to CA | bake / sandwich / onion composites / host landings |
|---|---|---|---|
| blending layer, onion on — before | **+740 to +1,000 MB**, peak 1.52–1.76 GB | **55–68, 1.07–1.29 GB** | 7–9 / 10–11 / 76–84 / 85–95 |
| same — after | **+237 to +242 MB**, peak 0.96–1.03 GB | **7, 373 MB** | 1 / 2 / 1 / 5 |
| blending, onion off — before | +730 to +1,020, peak 1.48–1.73 | 2–3, 134–201 MB | 5–9 / 8–13 / — / 7–11 |
| same — after | +188 to +213, 0.94–0.97 | 6, 356 MB | 1 / 2 / — / 4 |
| no blending, onion on — before | +384 to +493, 0.89–1.01 | **64–153, 4.0–7.6 GB** | 1–9 / — / 40–78 / 142–190 |
| same — after | **0**, 0.51–0.58 | **3, 105 MB** | 1 / — / 1 / 4 |
| no blending, onion off — before | +550 to +795, 1.02–1.38 | **88–100, 5.9–6.7 GB** | 4–10 / — / — / 106–113 |
| same — after | **0**, 0.55–0.59 | **2, 88 MB** | 1 / — / — / 3 |

(One loaded take of the first row's before — 2 images, 35 onion composites — is left out.) After-counts are per session:
400 ticks = **7 images, 373 MB, +242 MB, peak 1.03 GB** (before at 400: **2.0 GB** peak, 187 onion, 20 sandwich, 11 bakes).
The kept 240 MB is INFERRED the live pair. The device's render-server side is INFERRED: 1,940 MB ≈ 23 pictures of 64 MB plus
a third for `.trilinear` mipmaps; the device figure is the one measurement missing.

### 29.3 The fix

An element edit is **held off the document** (`CanvasManager.liveElementEdit`, `holdElementEdit`; `ElementEditSession` begin/
hold/commit/revert shared by Select and gradient panels); `StrokeCanvasView.showHeldEdit` punches the base and a
`WindowSurfaceView` draws the window off main into two `IOSurface`s. No bake, pair, onion, thumbnail or pass until lift.
Decisions: window cut once for the widest the control can make the ink (`SelectionEditKind.widest`), equal to
`VectorCanvas.editWindow`; pixel-exact asserted off two walks (`LiveElementEditLogicTests`); at lift the picture is an
`UnlandedInk` retiring when the written render lands (`SelectionEditLiveUITests`). Where a group pose moves part of the cel,
the edit is held with **no window** and `CanvasNotice.Kind.editShownOnRelease` says so.

### 29.4 Tick and picture cost now

MEASURED `SelectionEditBench`, **Release**, iPad Pro 13" M4 sim, 2048×1024, Size slider 180 ticks 16 ms apart, 50 strokes,
shared machine:

| n | tick on main (median / max) | window draw off main | window | commit write | repair render |
|---|---|---|---|---|---|
| 200 | 0.1 / 2.7 ms (was 1.1 / 44.6) | 81 / 428 ms | 45 % | 1.3 ms | 86 ms |
| 2000 | 0.9 / 7.2 ms (was 5.9 / 8.2) | 511 / 2,744 ms | 30 % | 7.2 ms | 505 ms |

The frame rate under the finger is unchanged (the walk of §11.11g); everything around it is gone.

### 29.5 Left

The picker's per-tick cost: §31. Other sliders hold now (§30, §30.5, TODO (179)), as do text panel, text-box drags, lifted
bitmap Move box, smart-shape handles (§32); mask tuning is (35)'s. **Owed:** device check with `-playbackProbe -probeMode
recolour` and the owner's document. The 4096² at-rest set is ~0.5–0.8 GB (ten 64 MB bitmaps) against 3 GB — the owner's
choice; the 2026-10-10 layer-panel hang reports (83–89 % pressure) are consistent with it.

---

## 30. An effect slider holds its grade, and the canvas composites the whole frame from it (2026-10-12)

TODO (179): `LatestWins` (newest request wins, one in flight), one held slot (`CanvasManager.liveEdit`), effect sliders first.
A tick holds the value (`holdEffectParameter`); the canvas composites with it (`makeFrameRecipe(holding:)`, `sandwichQueue`)
into a canvas-sized `IOSurface` pair; the lift commits (`commitHeldGrade`) and the held frame stays until the bake lands
(`HeldFrameLanding`). Built at full detail first (RENDER §2.12), measured, then asked.

### 30.1 Before and after

MEASURED **Release**, iPad 9 sim, `-probeMode effect`: five vector layers × two frames, a Brightness/Contrast layer
selected, `-probeBudgetBytes 201326592`, onion on, 100 ticks 80 ms apart (8.5 s). Before `4bd4edd`, after `71e9760`; two takes
each; "composites" = pictures the canvas could show:

| | footprint growth (peak) | canvas images to CA | composites landed (rate) | passes / store decodes | main busy |
|---|---|---|---|---|---|
| **4096²** before | +617, +650 MB (1.29, 1.38 GB) | **13, 13 — 872 MB each** | 9 bakes (1.06/s) | 100 / 114 | 1.11 s |
| **4096²** after | +570, +757 MB (1.25, 1.50 GB) | **1, 1 — 67 MB** | 10 held frames (1.18/s), ~0.95 s each | 0 / 0 | 0.19, 0.20 s |
| **2048×1024** before | +77, +100 MB (324, 339 MB) | **100, 99 — 838, 830 MB** | 54 bakes (6.35/s) | 100 / 290 | 1.49, 1.17 s |
| **2048×1024** after | **+19, +19 MB** (249, 249) | **1, 1 — 8 MB** | 100 held frames (11.7/s, every tick), ~12 ms | 0 / 0 | 0.42, 0.47 s |

(4096² runs 71–82 % idle; the second 2048 before and both after takes beside another session's tests at 10–30 %.)

### 30.2 What it says

At the owner's 2048×1024 the preview is every tick (11.7/s against the drag's 12.5, was 6.35), growth 19 vs 77–100 MB. At 4096² the rate is the
composite's, ~1/s before and after; what the hold removes is the traffic (872 → 67 MB, 100 passes and 114 decodes → 0). The
app footprint at 4096² does not fall (held surfaces 128 MB INFERRED, composite working set) — what falls is what reaches the
render server (INFERRED to matter on the device). Lever for 4096²: reduced detail while dragging (§30.4; a quarter of the pixels, roughly four times the rate and a quarter of the surfaces, INFERRED from area).

### 30.3 Not shown

The device (the render server is out of process; `-playbackProbe -probeMode effect` runs on the iPad); onion off; a take.

### 30.4 Half detail on a big scene — the owner's ruling, measured (2026-10-13)

Owner: *lower detail only on big scenes* (RENDER §2.12's one exception): above **twice 2048×1024** the held frame is drawn at
half a side while the finger is down (`DragPreviewDetail`, `RenderSizing.dragPreview`), effect pixel lengths halved; the lift
bakes full. MEASURED as §30.1 (`-probeLayers 5`, `surfaceBytesPeak` new; before `ddfd6ec`; two takes alternated, 80–84 % idle
start, 95 % end):

| 4096², 100 ticks | held frames (rate) | one composite | surfaces | footprint growth (peak) | main busy |
|---|---|---|---|---|---|
| full — before | 9, 9 (1.05/s) | 999, 945 ms | **128 MiB** | +767, +807 MB (1.48, 1.45 GB) | 190, 196 ms |
| half — after | **100, 100 (11.7/s)** | **45, 43 ms** | **32 MiB** | **+0, +0** (0.71, 0.64 GB) | 284, 290 ms |

22× the rate (not the INFERRED 4×: a 2048² frame fits the 192 MiB budget whole, 4096² is composited in strips, RENDER §3.8); main rises
with the rate (~34 ms/s); lift unchanged (two bakes land 1.3 s apart, 2,525–2,935 ms of `bakeComposite`). At or below the
threshold nothing changed.

### 30.5 The Opacity slider holds too (TODO (179) commit 6, 2026-10-13)

`holdTargetChannel`, one write at lift; held frame (half detail above threshold) or the host's alpha. MEASURED `-probeMode
opacity`, **Release**, iPad 9 sim, five layers × two frames, second Multiply (`-probeGraded`), 192 MiB, 68–74 % idle
(before `f6586c9`):

| 100 ticks | pictures (rate) | per-tick work | footprint growth (peak) | main busy |
|---|---|---|---|---|
| **4096²** before (two) | 10 bakes (1.2/s), 20 live pairs | 100 passes, 100 onion composites, 129 decodes | +768, +845 MB (1.65, 1.73 GB) | 1.29, 1.28 s |
| **4096²** after (two) | **100 held (11.7/s)**, 55 ms each | none | **+11, +19 MB** (0.89, 0.90 GB) | **0.10, 0.10 s** |
| 2048×1024 before | 100 pairs, 56 bakes | 100 passes, 100 onion, 318 decodes | +93 MB (0.33 GB) | 1.59 s |
| 2048×1024 after | 100 held, 15 ms | none | +15 MB (0.25 GB) | 0.32 s |

Surfaces 32 MiB (4096² half), 16 MiB (2048×1024). Images to CA not re-counted.

### 30.6 Physical iPad baseline before the queued build (2026-10-14)

MEASURED owner's iPad 9 (iOS 26.6.2), installed Release `7cf3245` (stamp 2026-10-13T11:56:24Z), `tools/probe-run.sh
-probeMode effect`, five layers, two frames, 100 ticks, onion on, 192 MiB; exit 0, no failed bakes; predates half detail and
supports only playback/edit/recolour/effect (unknown modes silently run playback):

| canvas | held composites | editor passes (run) | bake composites | footprint growth / peak |
|---|---|---|---|---|
| 4096² | 9 | 2 | 1 | 612 / 1541 MB |
| 2048×1024 | 100 | 2 | 2 | 119 / 304 MB |

(Evidence deleted.)

### 30.7 Physical iPad completion of the held-control checks (2026-10-15)

MEASURED same iPad 9 (iPadOS 26.6.2), Release `f813346` (app `840d68a`, stamp `2026-10-15T04:07:09Z`), six fresh processes,
100 changes 80 ms apart, two frames, one stroke a cel, onion on, 201326592-byte budget; effect/opacity/shape five layers,
fill three; only opacity graded; all exit 0, zero failed bakes, no trace overflow:

| control | canvas | held composites | passes (trace / drag) | bake composites | footprint growth / peak (MB) | peak surfaces (MiB) |
|---|---|---|---|---|---|---|
| effect | 4096² | 99 | 2 / 0 | 1 | 466.8 / 801.4 | 32.0 |
| effect | 2048×1024 | 100 | 2 / 0 | 2 | 71.2 / 302.0 | 16.0 |
| opacity | 4096² | 100 | 2 / 0 | 2 | 34.4 / 827.4 | 32.0 |
| opacity | 2048×1024 | 100 | 2 / 0 | 2 | 31.7 / 347.4 | 16.0 |
| shape | 4096² | not counted | 2 / 0 | 1 | 279.2 / 741.4 | 128.0 |
| fill | 4096² | not counted | 2 / 0 | 1 | 445.0 / 853.6 | 38.9 |

4096² effect went 9/100 → **99/100**, peak 1541 → 801 MB (one take each, not a ratio). The trace includes scene build and
bakes, so growth is not drag growth; shape/fill surface presentations are **not measured** (not zero); no device before-build
for opacity/shape/fill. (Evidence deleted.) Completes (179)'s physical checks.

## 31. A colour picker's tick rebuilt the whole picker, and the Wheel was 14,400 rectangles (2026-10-13)

TODO (183), `recording-20261012-173827.jsonl` (iPad 9, `95e5507`, 2668×1644): Select → Fill → Edit → Colour drag (4.35–6.52 s). Its
window 4.01–6.02 s: `mainBusy` **1,467.81 ms** (max turn 182 ms), n = 220, **no `bodyDrawing`, no `updateUIView`**.

### 31.1 Where the main thread went — MEASURED

iPad 9 sim, landscape, **Release**, 2048×2048, one continuous synthesised ten-second drag (~53 ticks/s), recorder on,
`/usr/bin/sample` at 1 ms for shares (`xctrace --attach` hung; ms/tick from unsampled runs; XCUITest accessibility ~8 % in
every column).

| main, 4,886 samples, Select → Classic square, before | share |
|---|---|
| idle | 44 % |
| SwiftUI view-graph update (`CanvasContextMenu.body` 7 %, type metadata 9 %, `onLongPressGesture` 4 %, `ForEachChild` 4 %, `PaletteSwatchGrid` 3 %) | **38 %** |
| Core Animation commit | 16 % |
| hex `UITextField` | 4 % |
| the held edit's own tick | **0.8 %** |

| 4,736 samples, Select → Wheel triangle | share |
|---|---|
| idle | 3 % |
| CA commit (RenderBox, `RB::RenderFrame` 33 %, one fill primitive per 14,400 rects) | **69 %** |
| `Canvas` closure (`HSLTriangle.body`) | 15 % |
| SwiftUI view-graph update | 26 % |

Causes: (1) a tick rebuilt the panel (five `@State`s on `ColorPickerPanel`; the cost is what its body constructs — 30+
swatches each with `canvasContextMenu`); (2) the Wheel drew a 120×120 grid of fills every tick of a triangle drag, though
only hue changes it; (3) the brush panel's host rebuilt per tick (`brushColor` `@Published`) → §33.1.

### 31.2 Fix

`PickerColor` (`@Observable`) holds the colour; the panel reads nothing from it; each shape/swatch/hex/opacity reads its
own; Recent and palette grids are `Equatable`; the Wheel shading is a 128×128 bitmap
(`ColorMath.triangleShadingPixels`), made once per ring tick and never on the triangle. Nothing throttled.
`ColorPickerPasses` publishes `pickerTicks:`/`pickerPanel:`/`pickerSections:` on `canvas.host`; `ColorPickerLiveUITests`
bounds over ~270 ticks: panel body ≤3, grids 0, editor ≤3 passes (mutations red: 393 bodies / 268 ticks; 534 and 704 grid
rebuilds).

### 31.3 Before and after — MEASURED, Release, iPad 9 sim, M1 Pro (ranges over 2–3 takes; machine 14–77 % idle; before `939f9e0`)

Ten-second drag, ≤~573 ticks:

| drag | main ms/tick | ticks delivered of ~573 | panel bodies/tick | grid rebuilds/tick | passes/tick |
|---|---|---|---|---|---|
| **Select** Classic square | **8.8–11.8 → 5.2–5.6** | 470–573 → 555–573 | 1.44 → 0 | 1.44 → 0 | 0 → 0 |
| Select Classic ring | 8.6–10.2 → 5.6–5.8 | 512–573 → 512–573 | 1.29 → 0 | 1.29 → 0 | 0 → 0 |
| **Select** Wheel triangle | **23.1–24.7 → 5.5–5.8** | 417–445 → 471–558 | 1.39 → 0 | 1.39 → 0 | 0 → 0 |
| Select Wheel ring | 23.5 → 5.6–5.7 | 432–440 → 557–573 | 1.27 → 0 | 1.27 → 0 | 0 → 0 |
| **Brush** Classic square | 12.8–15.5 → 11.9–12.9 | 561–573 → 564–573 | 1 → 1 | 1 → 0 | 1 → 1 |
| Brush Classic ring | 11.9–13.9 → 7.9–8.4 | 558–573 → 562–573 | 1 → 1 | 1 → 0 | 1 → 1 |
| Brush Wheel triangle | 27.6–31.1 → 12.1–13.7 | 347–379 → 538–558 | 1 → 1 | 1 → 0 | 1 → 1 |
| Brush Wheel ring | 29.4–30.4 → 12.3–13.1 | 346–367 → 570–571 | 1 → 1 | 1 → 0 | 1 → 1 |

(After, Select's panel count is **one for the whole drag**, §29's `beginLiveEdit`.) Select's tick ~5.5 ms on every tab. The
owner's 1,468 ms / 2 s (~730 ms/s) fits Classic or Wheel after §1's 1.3× (610–690 ms/s for Classic at ~53 ticks/s; 1,240+ for the Wheel at 30 ms a tick, ~750 at the ~25 ticks/s such a main thread is handed); **their longest turn 182 ms against 12 ms Classic (16 device)
and 316 Wheel (410) — INFERRED Wheel.** Both fixed.

### 31.4 What is left

Brush panel 8–14 ms a tick, mostly the editor's pass (54 % SwiftUI, `updateUIView` 10 %) → fixed in §33.1. Select's 5–6 ms is
spread thin (layout/CA, hex field ~10 %, held `IOSurface` present ~12 %, `WindowEventTap` 2 %). Device not measured (~1.3×).
Thirty per-swatch `canvasContextMenu`s are still the costliest thing to build (once).

## 32. A smart shape's handle drag stamped a canvas-sized picture on main twice a tick (2026-10-13)

TODO (179) commit 8 (assessment deleted): `updateInteractiveShape` sent `objectWillChange` per tick and every
pass stamped the collapsed stroke on main into a canvas-sized texture handed to CA as a new `UIImage`, twice a tick. Now a
tick writes the draft tier and tells the canvas; `ShapeOverlayView` stamps `CanvasManager.shapeInk` off main into a
canvas-sized `WindowSurfaceView` pair (first picture `presentFirst`). MEASURED **Release**, iPad 9 sim, `-probeMode shape`:
4096², five layers × two frames, 192 MiB, onion on, rectangle (brush 1/64 canvas), far corner 100 ticks 80 ms apart; before
`bdf686c`; two takes, 45–79 % idle start, 75–92 % end:

| 100 ticks over 8.5 s | canvas images to CA | shape pictures | main busy | passes | footprint growth |
|---|---|---|---|---|---|
| before (two) | **200, 200 — 13.4 GB each** | 200 | **8.63, 8.52 s** | 100 | +53, +53 MB |
| after (two) | **0** | 100 surface presents | **0.16, 0.18 s** | 0 | **+0, +0** |

A tick is now 1.7 ms of main. Surfaces **128 MiB** while a shape is pending at 4096² (16 at 2048×1024), held only then;
what matters on device is the render server (INFERRED). Device check: §30.7.

## 33. Brush colour, in-between drags and graph-band curves were still written per tick (2026-10-13)

TODO (179): each is held off the document while the finger is down, written once at lift as one undo step.

### 33.1 The brush's colour panel

`brushColor` was `@Published` on `CanvasManager`; now `BrushColorState`, observed by the panel host, toolbar swatch and
eyedropper button; the canvas via `observeBrushColor`. MEASURED **Release**, iPad 9 sim, §31's method, Classic square, ten-s
drag, two takes, 82–95 % idle (before `733f875`; this harness delivers ~1,030 ticks, so compare only within it):

| | main ms/tick | ms/s | ticks | panel bodies/tick | passes/tick |
|---|---|---|---|---|---|
| before | 11.60, 11.67 | 682, 683 | 1,039, 1,033 | 1.00 | 1.00 |
| after | **7.16, 7.11** | 416, 418 | 1,026, 1,039 | 1.00 | **0** |

The pass was ~4.5 of 11.6 ms (39 %). Device not measured.

### 33.2 Timing slider, guide handle, spacing dot

Each tick re-evaluated the in-between on main. Now `HeldInterpolation`: hosts draw preview quality off main; lift writes
once, full quality. `InterpolationDragLiveUITests`: ≤3 passes across drag and lift. ms not measured; neighbours' onion
follows at lift.

### 33.3 Graph-band drag of a target's channels or a group's pose

Held now (`HeldChannelCurves`, `HeldEdit.groupPose`): host alpha for Opacity under Core Animation, whole frame under the
compositor, the cel's host for a group pose. `GraphCurveHoldUITests`: ≤3 passes, one Undo. ms not measured. **A marquee
across kinds of channel still writes per tick** — the one band drag left that does.

## 34. An adjustable fill handed Core Animation a picture per render; scrub and onion skin measured (2026-10-13)

TODO (179) commit 10.

### 34.1 The fill fold

The private coalescer is one `LatestWins` per gesture on `fillQueue` (`CanvasManager.fillRenders`); `LayerHostView.showFill`
draws into a `WindowSurfaceView` pair off main (selection clip moves off main too). MEASURED **Release**, iPad 9 sim,
`-probeMode fill`: 4096², three layers × two frames, 192 MiB, onion on, a bucket whose window grows to the canvas, Gap Closing
0→40→0 for 100 ticks 80 ms apart; before `048f4da`; two takes, 48–64 % idle start, 72–86 % end:

| 100 ticks | images ≥4 MB to CA | fill pictures | main busy | footprint growth | surfaces |
|---|---|---|---|---|---|
| before | **102, 102 — 2,096 MB each** | 100 images | 1.26, 1.18 s | +119, +130 MB | — |
| after | **2, 2 — 84 MB** (commit) | 100 presents | **0.45, 0.47 s** | +41, +89 MB | 38.9 MiB |

100 of 100 ticks shown; main a tick ~12 → ~4.5 ms (it lost CA preparing a 20 MB image). Device not measured.

### 34.2 The scrub's decode and the onion opacity slider (2026-10-14)

- **Scrub** (`-probeMode scrub`, eight distinct frames, 60 steps 80 ms apart, `-probeGraded`): at 4096² **8 of 60 steps
  decoded on main (11 with onion), ~15–17 ms each** — 122 ms of 1.44 s of main busy (onion off), so off-main decode buys ~8 %.
  At 2048×1024 none. **The larger cost is the onion skin's**: 2.99 s main with it on, 1.33 s the ghost frames built inside
  `updateUIView` (`onionFrames`, ~22 ms a step) — not built here.
- **Onion opacity slider** handed CA **4** images ≥4 MB and ran one composite; its cost was an editor pass a tick (`onionSkin`
  `@Published`): 100 `updateUIView`s, 1.31 s over 8.4 s (~13 ms a tick). **Fixed with `OnionSkinState`** (the
  `BrushColorState` shape; `CanvasManager.onionSkin` stays persistence-facing). MEASURED **Release**, iPad 9 sim,
  `-probeMode onion`, 4096², five layers × two frames, 100 ticks, one take each (before `5d73184`):

  | 100 ticks | `updateUIView` | `bodyDrawing` | main busy in drag | per tick |
  |---|---:|---:|---:|---:|
  | before | **100** | **100** | 724 ms | 7.24 ms |
  | after | **0** (one startup pass) | **0** (one startup pass) | **42 ms** | **0.42 ms** |

  Simulator figures. The brush editor's scratch pad was left as it is.

## 35. In Place screen references — bounded window (session 49)

`StreamDisplayLogicTests` pins counts and allocated dimensions (not durations): an eight-row screen on a 64-row canvas
resolves into fewer than 16 rows with **zero native vector rasterizations**, including detached canvases; output reach and
a second input apron come from the effect/mask tree; nested budget strips keep the whole frame's size and origin; a
full-canvas screen necessarily asks for the canvas. One `WindowSurfaceView` on the sandwich queue (two surfaces, one in
flight, one pending; a resize keeps at most one old front). Stream ticks publish no edit and dirty no bake; scratch ink is
a frozen source at its layer so blends, masks and Guides apply while the pen is down; bakes, onion, playback and exports
keep reference out. On Top stays the default; mixed placement puts the host over the window; posed stream cels still hide
the reference. **Device throughput and render-server cost not measured.**

## Liquify field sizing — 2026-10-14 (development baseline)

Saved gestures keep settings, packed samples and capture lattices, not canvas-sized grids: a 4096² serpentine sweep with a
100 pt brush = 35,227 dabs, a 2,126-byte definition (before source membership), an estimated 7,949,376 bytes of evaluated
field; evaluation streams one gesture and releases it (100 such fields retained would be 794,937,600 bytes). Working-set
counts, not a cel limit. Fixture `LiquifyBench` (100 pt brush pushed 500 pt near (3000,2000); one source sample via
`ImageWarp`'s premultiplied bilinear). `window-1.xcresult`, before hot-path optimisation (Debug simulator):

| brush | destination px | dabs | field bytes | source+dest bytes | velocity evaluations | unsolved px | warm Debug s |
|---|---:|---:|---:|---:|---:|---:|---:|
| Round Hard | 67,100 | 101 | 23,544 | 536,800 | 75,915,422 | 0 | 60.91 |
| Streaky | 84,956 | 126 | 95,968 | 679,648 | 324,895,856 | 7,801 | 379.72 |

Counts and durations are separate evidence; **neither duration is a device rate**. Frozen native-arm64 **Release** baseline
(`3434670`) repeats the work counts (0 / 7,801 residual failures), 3.393 s and 28.056 s. Both resample the same original
source. Sparse diagnostics: 98/680 destination residual failures at large coordinates, 97/680 near origin (grain-phase
preserving), no submap iteration-limit failures. Prepared-field checkpoint `66e5302` (masks/rotation/hardness/Push limits
resolved once a dab, binary search in the bin; byte-identical against a temporary frozen oracle), isolated Release:

| brush | field bytes | velocity evaluations | warm sim s |
|---|---:|---:|---:|
| Round Hard | 19,504 | 75,032,518 | 2.639 |
| Streaky | 90,928 | 323,134,832 | 13.592 |

Full-sweep field 6,540,296 bytes (actual `Step` stride); bin/bounds/sweep tests 3/3. (Earlier 3.431/16.977 s overlapped
compiler work.) Independent source-space proof (Decimal60, 126 native-tip dabs, one mask, no bins; 534,240 evaluations for
eight failing destinations): **source errors 2.35e-13–3.96e-13 px even when forward residual reached 385.33 px** (export
SHA256 `42ce3aa65363f9e3354dce20a19e0702d53f6031ed8956e861d432c515be35b9`). Regression tolerance **1e-8 source px** (×255 bilinear slope = 2.55e-6 of a level); convergence is judged on the inverse
source, forward replay is an optional diagnostic. Production-only checkpoint `ddebad6` (no forward replay), isolated Release:
hard 67,100 px / 54,319,422 velocity calls / **1.663 s**; patterned 84,956 / 290,752,890 / **12.426 s**; zero solver
failures; field 19,504 / 90,928, buffers 536,800 / 679,648 bytes (earlier 1.078/14.937 s overlapped compiler work). The
patterned path is still too costly for live raster interaction. Release CPU sample of that product (11,900 main samples):
6,354 (53.4 %) in `AlphaMask.sample`, 3,389 inverse body, 949 `hypot`, 744 `CGRectContainsPoint` (profiled 18.79 s includes
sampling and contention). **Chronology ruling:** only gestures that captured a local vector id reshape it (a new pen mark
was rejected red in `source-check-1`); new source/subject ink still inherits surviving or uniquely replaced groups.


### Exact inverse batching — quiet Release qualification, 2026-10-22

Candidate `7e780d7`, native arm64 iOS 26.5 13" M5 simulator, owner-confirmed idle; `LiquifyBench` 2/2. Same source and scalar
inverse against four actual `CelPixelSnapshot.liquifiedPatch` calls per brush:

| brush | output px | velocity evaluations | scalar warm s | production four-take range / median s | window byte charge + field bytes |
|---|---:|---:|---:|---:|---:|
| Round Hard | 67,100 | 48,236,266 | 0.9082 | 0.1655–0.1889 / 0.1733 | 1,633,808 + 19,504 |
| Streaky | 84,956 | 179,020,536 | 8.0287 | 1.8168–2.1038 / 1.8681 | 2,063,952 + 90,928 |

Eight production pictures byte-identical to scalar; 18 smaller fixtures keep their native hashes, source bits and
evaluation totals, no failed solves. Medians are 19.1 % / 23.3 % of scalar — batching retained. **Simulator producer cost, not
iPad gesture latency**; the long patterned window still takes seconds (the earlier Debug slowdown stands as a Debug
observation). (Evidence deleted.)

## 36. Bounded transformed raster filter — session 49 qualification

The sampler is the owner's premultiplied **Lanczos3** in global source/output coordinates, no radius cutoff. With
`L(x) = sinc(πx) sinc(πx/3)` on |x| < 3, `A = ∫L = (4/π)Si(4π) − (2/π)Si(2π) = 0.9970553459543397`,
`N = Σ L(s(t−n))`; the cubic moments are `53/405` and `13/27`; by Poisson summation `|s·N − A| <= 2·C·ζ(3)/(2π)³ · s³ = 0.556363338444·s³`
(`C = 57.404123086773`, the total variation of L''). At `s <= 1/32`, replacing N by A/s changes the two-axis normalised/
clamped colour by **< 0.009 of one RGBA8 step** (Float arithmetic has its own one-step tolerance); above that, direct
normalisation sums < 192 weights an axis. External Double sweep
(evidence deleted): 257 phases × ten scales 1/32–1/100000 (2,570),
max scaled error **1.03e-7**; smallest scales at Double roundoff (allowed 1e-11). Native tests compare against a Double
oracle at 1/32, 0.0307, 1/64 with fractional alpha, requiring exact full/window bytes.

One thread per pixel; a footprint above **1,024 source texels** shares reads across a SIMD group (distribution only; masked
complete groups keep the reduction identical). No tap arrays, retained textures or scene cache. A near-horizon case with
30-million-texel radii reads 256 texels. A 6000² source reduced to one pixel is charged **432,000,012 bytes** and refused
before reading under the 192 MiB budget; admitted on a larger budget, oracle and GPU both give `[47,47,47,95]` (Mac warm
457 ms incl. normalisation/upload/readback, 367 ms GPU; contended — a cost warning, not device performance).

**Native Release at `89440a2`**, iOS 26.5 13" M5 sim, one job, others shut down. `RasterSamplingBench` (crop normalisation,
upload/readback, drawing tiles into a new picture), 2048×1024 fractional-alpha source at 73 % and 0.22 rad, five takes,
warm excludes the first (simulator timings):

| output | tiles | source texels requested | peak sampler byte charge | warm ms range / median |
|---|---:|---:|---:|---:|
| 512×512 window | 1 | 719,104 | 11,774,976 | 6.54–8.69 / 6.70 |
| 2048×1024 whole | 8 | 2,943,566 | 9,963,648 per tile | 31.79–36.70 / 33.22 |

Core Graphics high on the same source, measured afterwards: 8.63 ms window, 21.91 ms whole. First window **523 ms** (Metal
engine/pipeline creation, not separately profiled); first whole 38.75 ms. 100 window draws after warmup: footprint
50,088,216 → 52,250,904 bytes (peak 52,283,672), **2,162,688 final rise** incl. the runner; a production-source Mac run ended
below baseline (37,798,536 → 31,359,624, peak 39,764,616). The rejected virtual provider retained ~230 MiB. Validation:
Debug 20/20, Release 21/21 (11 sampler, 9 warp-agreement, benchmark); original 8 sampler methods red under committed faults,
3 new ones isolated Mac fault proof; 11 restored Mac tests pass. Full gates on the combined app were the integration
owner's. (Evidence deleted.)

### Physical native adapter — MEASURED 2026-10-23

**Release, owner's iPad 9** (iPadOS 26.6.2), **1/1 passed**, first and alone (CPU/thermal quietness not sampled; HEAD1739397
vs d64c7fe differ in docs; 753 hashes matched). (Evidence deleted.) 2048×1024
fractional-alpha at 0.73 with rotation; 448×448 affected window: **428.577 ms process-cold**, warm **17.177–18.066** (median
17.898); whole 1624×1024 **105.100 ms**; patched window **17.238 ms**. Native component costs, not startup/latency. Untimed
request counts:

| output | tiles | requested source px | peak sampler working bytes | destination RGBA8 |
|---|---|---:|---:|---:|
| 448×448 window | 1 | 553,536 | 9,050,880 | 802,816 |
| 1624×1024 whole | 8 | 2,859,923 | 9,716,496 | 6,651,904 |
| 448×448 patched | 1 | 553,536 | 9,050,880 | 802,816 |

Footprint 19,924,328 before cold, 25,036,136 after four warm, 81,987,000 with oracles live (not a retention test). All pixel
assertions passed; 138,804 fully covered window pixels agree with the whole; six PNGs inspected, held = committed (an
initially blank batch display was a tool artefact). Physical app qualification
(evidence deleted): **2/2** from frozen Release build 4 — unseeded vector and raster Push moved
ink while held, one Undo restored, raster Redo/save/cold reopen preserved; seven iPad 9 screenshots inspected. Not
touch-to-display latency or an artwork-size envelope.

## Finite raster candidate ordering — 2026-10-25

**MEASURED, Release, owned iPad Pro 13 M5 sim, one serial ABBA cycle.** Host/test `b849ffc1`; A swaps only
`RasterResidency.swift` to `9e79f00e`, B is `d4d7c523`'s finite weak-snapshot pass. 300 or 1000 cold registrations that
decline release plus a real 128-byte allocation filling the budget: every request refuses, visits each once oldest-first,
counters unchanged. Isolates ordering only (no decoding, scene latency, RSS or iPad; dirty-allocation maximum scans remain).
1 warm + 16 timed per run; four methods passed; 128 samples, 83,200 measured callbacks (88,400 total). Median of the two run
medians:

| cold registrations | old median/request | finite-pass | new/old |
|---|---:|---:|---:|
| 300 | 30.065562 ms | 0.660208 ms | 0.021959 |
| 1000 | 334.923917 ms | 2.900656 ms | 0.008661 |

(Evidence deleted.)

## Canonical Tap candidate cost — 2026-10-26

MEASURED once, Debug, iPad 9 sim (`e2e20c9a`), 2048×1024, `testWhatOneFrameOfTheBoxKnobCosts` (cold unposed single vector
cel, 120 strokes / 24,000 knots / 165,480 emitted dabs; round, and a square image tip sharing buffers). Not iPad/Release/
RSS/latency, not four-sample, no accepted frame budget:

| query | round | square image tip |
|---|---:|---:|
| direct miss over 120 strokes | 198.3 ms | 1332.1 ms |
| direct hit on last stroke | 1.6 ms | 6.3 ms |
| direct outline | 2.2 ms | 1.7 ms |
| actual manager miss | not measured | 1484.8 ms |
| manager hit + outline/selection/history | not measured | 10.5 ms |

(Walk counts 120/1/1 and 120/2 are source inferences; the manager uses its 6 pt collar, direct queries 0.) **Release,
once, same fixture** (quiet after storage I/O; setup touches data before clocks, so not a cold first tap): round miss/hit/
outline **19.0 / 0.2 / 0.2 ms**; image direct **115.0 / 0.5 / 0.1 ms**; manager miss/hit **120.1 / 1.9 ms**. The old Move
refit print (0.000 ms, discarded output) earns no credit.

The image miss built a local eight-vertex hull for every distant stamp. **Ruled:** only an inclusive, slop-aware
conservative admission in the existing `BoundsDabTarget` using the current + previous quad before allocating, retaining the
predecessor on rejection, falling through when a bound is not finite; keep the shared hull/body predicates; **no new cached
index, state or global Quad rewrite**; re-measure the same cases. The admission is in `BoundsDabTarget`
(`VectorLayer.swift`, read 2026-12-05); **no after-change measurement is recorded.** (Evidence deleted.)

## Native vector eraser window — October 28 component check

Output-checked Debug benchmark (`d034036f`): 200 native strokes, 100 drag samples (73 changed updates, ≤4 strokes rewritten
each). **1,117 marks into a 57,408-pixel window** against a full-scene reference of **33,400 marks / 4,194,304 pixels**; exact
parity, no canvas-sized render, no second scratch. Work/allocation counts for this fixture, not retained memory or iPad
latency. (Three separate fixture failures in the 291 batch were fixed by `cf` selected 11, which passed with 13 fault
controls.) **Owed:** paired Release cost and device/system memory; Mode 3 uses its async full-canvas path and gets no
inferred crash fix. (Evidence deleted.)

## 37. One memory budget — SCHEDULER.md stage 3 (2026-11-21)

**What changed.** `Engine/MemoryBudget.swift` is the one admission point (SCHEDULER rule 5). The
layer memos (`VectorRenderCache`), the flatten memo, the decoded-frame ring and source pixels
(`RasterResidency`) are entries in it; renders, composites, the bake's encode and decode and fill
sessions ask it before allocating. `CompositorBudget.hasHeadroom`/`availableMemoryOverrideBytes`,
`VectorRenderCache.budgetBytes`/`entryLimit`/`trim`, the flatten memo's byte cap and per-cache
pressure responders are gone. `PixelOps.drawImage` draws into the buffer the picture wraps (no
`UIGraphicsImageRenderer` copy at the end) and the buffer carries its grant until it is freed, so a
picture is counted for exactly as long as it lives. A vector-only cel's flatten is its canvas memo,
handed through rather than copied.

**The number (MEASURED, iPad 9 simulator, `tools/playcheck.sh`, 5000² × five vector layers).** 0.48 of
the app's limit, 888 MiB on the iPad 9, between two measured bounds: the scene on screen with the bake
idle holds 667 MiB and a bake's peak is two frames (191), so below 858 the scene never bakes; the app
outside the budget peaked 252 MiB above the budget's own peak, so above 913 the gate (1,165) has no
margin. At 0.45 (832 MiB) the bake waited forever — measured, three runs.

| phase | `ee0e672d` app peak | `tmp/nov21-budget` app peak (three runs) |
|---|---|---|
| enter the scene | **1,725** (steady 1,248) | 966–980 (steady 862–934) |
| bake | red before it | 966–980 |
| play 12 s | — | 987–1,011 |
| 12 quick steps | — | 1,010–1,073 |
| 4 slow steps | — | 1,048–1,073 |
| erase ×3 | — | 1,048–1,073 |
| fill | — | 1,048–1,073 |
| **4 undos** | — | **1,138–1,142** |
| pan, zoom | — | 1,138–1,142 |

`backboardd` peak 101–201 MiB throughout. **The thin spot is Undo**: about 90 MiB above every other
phase, 23–27 MiB under the gate, while the budget itself held ≤ 887 — so ~250 MiB of that transient
is memory the budget is not asked about. Not yet attributed (the vector walk's transparency layers
are ruled out: only non-normal brushes isolate). Next lead for TODO (6).

**Frame step and bake (MEASURED, same runs, end to end through the gate's pixel probe, which polls
the screen and reads to ~0.3 s).** One step back to a whole, settled frame: **2.23–2.38 s**. The six
frames bake in 1.1–9.1 s (0.19–1.52 s a frame) — first frames are the ones on screen, whose leaves are
the shown memos and cost no walk; the spread is the bake waiting for room behind the entering renders.

## 38. Vector undo steps hold a delta, and a big one spills — TODO 16 (2026-12-03)

A vector undo step used to hold the whole `[VectorElement]` on each side of its edit (~1.15 MB a step on a
2,000-stroke cel, INFERRED). It now holds `VectorElementsDelta`: the elements the edit removed and inserted, so a step
costs the edit however long the cel is (`testAStepOnALongCelCostsTheEditNotTheCel`: the same bytes on 10, 400 and 4,000).

- **Playcheck, Release, own iPad 9 simulator (MEASURED).** Undo stack after the undo phase: **48,672 B -> 31,176 B**
  over the same 13 steps. App peak 1,120 -> 1,128 MiB and backboardd peak 336 -> 333 MiB (inside run-to-run noise;
  the gate is 1,165). The playcheck cel is small, so the figure shows the delta is smaller, not the O(N) -> O(k) change;
  that is the cost test.
- **Largest single delta (MEASURED, 4,000 strokes of 60 samples, `VectorUndoCost.bytes`).** An erase that splits one
  stroke: **4,896 B**. A Clear: **8,448,000 B (~8.1 MiB)**, over the ~1 MiB line, so the owner's rule (memory never
  refuses, it spills) applies: `ElementStorage` writes a step's strokes and text to a binary plist once the step is
  past the five newest and costs 256 KiB or more (`UndoHistory.spillFloor`), the manager releases its bytes, and
  Undo/Redo read it back in `prepare` before the press (synchronous, like the raster steps' prepare hooks).
- **Lossless, not the save codec.** A saved project quantises (pressure one byte, coordinates a quarter pixel), so
  samples and lattices go as full-precision doubles beside the stroke; a stroke with a posed `restWalk` (not
  `Codable`) and every fill stay in memory. Pictures spill on their own through `RasterSource`.
- **Known overcharge.** A Copy leaves its source list out of the step, so the inserted elements' buffers shared with
  the source are priced as the step's own; the figure errs larger, never smaller.
- **Not counted.** The two id sets a delta keeps (about 40 B an element, so ~160 KB for a 4,000-stroke Clear) stay in
  memory and are not in the step's cost.

## 39. Where a bake's and an edit's time goes, and what to build first — TODO 192 (2026-12-06)

The owner: *"it takes a lot of effort to build every single pixel on every frame and then bake it for each frame … I bet
you can find a bunch of cheap wins"* — a mover over a still scene should not re-render the scene; an area that does not
change between frames should not be rendered or stored twice. Harness: `BakeCostBench` (opt-in, `PAINTAPP_BENCH=1`;
`BAKECOST_BACKEND=coreGraphics|automatic` picks one backend). Scene: 5000², a folder holding a band (the active layer),
an HSV-graded vector layer above it and two scribble layers of 2,760 and 4,140 strokes (TODO 190's seed), all holds over
six frames; above the folder a **mover**, one cel a frame, a ~300 px ball stepping 250 px a frame. Release, own iPad 9
simulator (iOS 26.5), `CompositorBudget` pinned to the iPad 9's 192 MiB, `MemoryBudget` 888 MiB. **Load: the Mac was
shared with two to three other sessions' suites throughout, 8–60 % idle per run (each log records it); a cold walk of
the same layer measured 2.5 s and 9.8 s in two runs, so read single walk times as ±3×, and the ratios and counts as the
finding.** Evidence: `~/PaintWork/dec6-bake-evidence/` (deleted when 192's first step merges).

### 39.1 The end-to-end baker — MEASURED (`testWhatTheBakerPaysForEachEdit`, the real R3 job, store in a temp root)

| step | backend | total | frames composited / deduped | chunk composites | walks | `bakeComposite` | `bakeWrite` |
|---|---|---|---|---|---|---|---|
| cold bake, 6 frames | Metal | **74.5 s** | 6 / 0 | 2,433 | 23 | 70.9 s | 1.12 s |
| | CoreGraphics | **12.5 s** | 6 / 0 | 1,537 | 51 | 11.5 s | 0.37 s |
| edit one frame (a stroke on the mover, frame 3) | Metal | **12.2 s** | 1 / 0 | 475 | 1 | 11.0 s | 0.18 s |
| | CoreGraphics | **1.1 s** | 1 / 0 | 300 | 1 | 0.80 s | 0.05 s |
| edit across the span (one stroke on a heavy hold) | Metal | **51.8 s** | 6 / 0 | 2,850 | 27 | 48.6 s | 1.32 s |
| | CoreGraphics | **7.1 s** | 6 / 0 | 1,800 | 54 | 4.5 s | 0.34 s |
| hide the graded layer | Metal | **59.6 s** | 6 / 0 | 2,376 | 33 | 55.7 s | 1.44 s |
| | CoreGraphics | **2.8 s** | 6 / 0 | 1,026 | 109 | 1.9 s | 0.31 s |
| show it again | Metal | 3.5 s | 0 / 6 | 0 | 0 | — | — |
| | CoreGraphics | 3.8 s | 0 / 6 | 0 | 0 | — | — |
| hide the mover | Metal | 5.1 s | 1 / 5 | 396 | 0 | 4.6 s | 0.06 s |
| | CoreGraphics | 1.5 s | 1 / 5 | 250 | 0 | 0.8 s | 0.22 s |

Recipe mint and key: 0.2–1.1 ms a frame on main (both backends). Store: 98.7 MB after the cold bake (16.4 MB a frame),
329 MB at the end — two thirds of the 512 MiB ceiling after five edits of a six-frame scene.

**What it says.**

1. **Compositing is the bake: 90–95 % of every step. Disk is 1.5–3 %** (46–220 ms a frame to write), the main-actor mint
   is nothing, and walks are a minority once the leaf pictures stand.
2. **The multiplier is the strip count, on both backends.** In the R3 job one frame is **250–300 chunk composites on
   CoreGraphics and ~400–475 on Metal** — about 80 strips of ~63 rows, five chunks each. The same frame composited outside
   the job with the pictures cold plans **7 strips (CoreGraphics) and 10 (Metal)**. Each chunk pays a fixed price
   (≈7.5 ms CoreGraphics, ≈29 ms Metal here, INFERRED as `bakeComposite` ÷ chunk composites), so the plan, not the
   pixels, sets the time. `testWhereOneFramesBakeGoes` (Metal): one strip of the 80-strip plan, every leaf standing,
   **0.66 s with 0 walks** — 52 s a frame at that plan.
3. **Why 80 strips: `FrameBaker.stripBudget` charges the standing pictures twice.** It plans against
   `roomForLaterWork − (1 + sources) × frameBytes`, setting aside a whole frame for every source; but a leaf whose memo
   already stands is **already charged** inside `roomForLaterWork`. MEASURED (Metal): room 792 MiB with the leaves cold
   → 10 strips; the same frame with the five pictures standing, room 411 MiB → 411 − 6 × 95 < 0 → the floor
   (`frameBytes / 4`) → **80 strips**. So the warmer the scene, the more strips — the reverse of what the memos are for.
4. **Metal is ~6× slower than CoreGraphics in the bake on the simulator** (every row above), even though CoreGraphics
   grades in Swift (the graded layer is 0.92 s of a 1.2 s CoreGraphics composite: 74 ms with the band alone, 990 ms with
   the graded layer added — `testWhereOneFramesBakeGoes`, MEASURED). **Simulator only**: its Metal is the Mac's GPU
   through the simulator's translation, and per-command-buffer cost is exactly what that inflates. The iPad picks Metal
   for this scene (`prefersGPUCompositing`: any grade). **Do not move the backend choice on this number** — measure the
   chunk price on the device first (39.3, step 1's gate).
5. **Invalidation is already exact.** A dirtied frame whose key did not move costs a mint and a `contains` (show again:
   0 composites); six frames with one picture are one composite and one file (hide the mover: 1 baked, 5 deduped). The
   one cost left in it: **a dedupe-only pass took 3.5–3.8 s for six frames** with 1–5 ms of mints — unattributed by
   the trace; the dedupe arm still decodes the frame for the ring when it is near the playhead (`store.read`, ~70 ms at
   5000²) and R3 runs at utility QoS on a loaded Mac. A lead, not a finding.
6. **Walks repeat between frames.** One stroke on a hold re-walked 27 (Metal) / 54 (CoreGraphics) times for six
   frames, and hiding the graded layer 109 times on CoreGraphics: in R3, a strip whose leaf picture was evicted (190's
   fix A, which pins them for answers only) or never fit walks that leaf into its own band (`rasterizeUncached`'s
   `pictureFits`), once per strip.

### 39.2 Where one frame goes, and what the frames share — MEASURED (`testWhereOneFramesBakeGoes`, `…WhatTheFramesShare…`)

| piece | figure |
|---|---|
| cold walk, each layer (CoreGraphics run, 17 % idle) | band 90 ms, graded 27 ms, **heavy 1.88 s and 2.66 s**, mover 6 ms — all five 4.66 s |
| composite, pictures standing, 7-strip plan (CoreGraphics) | 1.20 s; band alone 74 ms; + graded 990 ms; + both heavy 940–1,043 ms |
| composite outside R3, Metal (`…FramesShare…`, six frames) | 3.1–3.7 s warm, 6.5–7.5 s with a walk |
| copy to file layout / LZ4 encode / encode + write / decode full level | 62 / 40 / 49 / 70 ms — 16.4 MB a frame, 6.1× (scribbles; §10's cel art is 54–73×) |
| 512² tiles identical to the previous frame | **96 of 100** (256²: 98.5 %, 128²: 99.1 %) |
| distinct 512² tiles over the six frames | **118 of 600** |
| disk: six files / full level / full level with tiles stored once by content | 98.7 MB / 84.0 MB / **15.7 MB** (half level 14.6 MB, not deduped) |
| a band re-composited over its rows only (200, 512, 1024 rows; Metal) | **8.6 ms, 1,844 ms, 317 ms** against 3,261 ms whole — **byte-exact** every time |
| one 512² tile, x and y both cut | **10.5–22.7 ms**, one take 2,634 ms — **byte-exact** every time |
| the still scene alone (mover hidden) / a frame of one picture + the mover / the whole frame | **2.49 s / 1.03 s / 3.26 s** |

The 1.8–2.6 s outliers in the band and tile rows are unattributed (no walk count in that step; a re-walk of an
evicted picture fits them, INFERRED). The floor is the point: **a region costs its area when its leaves stand**, and
it is exact on this scene (HSV has no reach; `StripedCompositor.apron` is 0 here).

### 39.3 The wins, ranked by measured cost against benefit

Every one touches the baker or the compositor, so each **merges after TODO 190** and passes AGENTS.md bar 7's timed
sweep. "Can build now" below means it can be built in a worktree in parallel; "waits" means it should not be started.

1. **Plan strips against the room that is really free — and keep the frame's pictures for its strips.** *Saves:* the
   80-strip plan becomes the cold plan's ~10 (INFERRED from 39.1 item 3; ~8× fewer chunk composites, so the R3 Metal
   frame from ~12 s toward ~1.5 s, and the CoreGraphics frame from ~2 s toward ~0.3 s), and the per-strip re-walks of
   item 6 go with the pin. *Disk:* none. *Memory:* none new — the strips are sized to what is actually free, and the
   pinned pictures are the memos the frame already uses. *Traps:* subtract only the leaves that are **not** standing
   (`StripedCompositor.coldLeafCount` already counts them); a pinned memo cannot be evicted for the strip's peak, so
   the plan must count it held (it is, once item 3's double charge is gone); masks still resolve per strip.
   *Code:* `FrameBaker.stripBudget` (one term), R3's use of 190's `VectorRenderCache.pinning` around `assemble`; adds
   ~10 lines, deletes the double charge. *Verdict:* **build first, right after 190 merges; small.** Gate: the bench's
   cold-bake and one-frame rows, then `tools/ab-ipad` base vs branch on the iPad — which also answers 39.1 item 4.
2. **Re-bake only the damaged tiles of a frame (b), and store a tile once by content (c).** *Saves:* an edit on the
   mover is ~4 tiles of 100: ~0.1 s against 1.1 s (CoreGraphics) / 12.2 s (Metal) for the frame (INFERRED from the
   10.5–22.7 ms tile); a stroke on a hold is a few tiles on each frame of the span; hiding a small layer is its ink's
   tiles. Disk: the six-frame scene's full level from 84.0 MB to **15.7 MB (5.4×)**, and the store's ceiling holds
   ~5× more frames before it evicts and re-bakes. *Memory:* none. *Traps:* the damage rect must be the union of every
   changed node's ink **plus the apron of every effect above it** (`StripedCompositor.apron`; Outline/Sobel/Bloom
   reach); a grade or blend above the damage is per-pixel, so it is exact inside the rect (MEASURED exact here); a mask
   whose source changed damages its whole coverage; an in-between or a keyframed transform damages its old and new
   bounds; the §3.8 trap — `PixelOps.RasterizeKey`, `MaskResolver.CacheKey` and `UploadCache.Key` are keyed on buffer
   size, so two equal-sized tile windows collide unless the window's origin is in the key (`UploadCache.Key.window`
   is; check the other two); the old file must still be on disk (else the whole frame). *Code:* this is VIEWPORT_RENDER
   V6's per-tile frame bake and V1's content-keyed `TileStore` in all but name — building it on BakeFile v2 now would
   be the second tiling the brief forbids. *Verdict:* **waits for the viewport design: lands as V6 on V1's tiles**;
   the bench's band and tile rows are its exactness and price pins.
3. **The still scene, composited once a span (a).** *Saves:* a frame becomes one picture + the mover, **1.03 s against
   3.26 s** (MEASURED proxy, Metal outside R3); a six-frame span from 19.6 s to 2.49 + 6 × 1.03 = 8.7 s (INFERRED,
   2.2×). *Memory/disk:* one frame-sized picture per still run (95 MiB at 5000²) — kept as a bake file (16 MB, 70 ms to
   decode), not in memory. *Traps:* the run must be a **prefix** of the walk (everything below the first node that
   changes in the span); a grade, a non-Normal blend or a mask **above** the changing node reads the backdrop and
   cannot reuse it; a changing node inside the folder breaks the folder's prefix at that node; in-betweens and
   keyframed transforms change every frame, so the prefix ends below them; the cached prefix is a picture keyed by
   its subtree's content (the §3.8 trap again — never by size). *Code:* reuses `ChunkedCompositor`'s carried
   accumulator (a synthetic leaf) and `FrameBakeKey`'s digest restricted to the prefix; adds a prefix lookup to the
   bake; deletes nothing. *Verdict:* **waits — after 1 and with 2 in view**: once 1 lands and 2 makes a mover edit a
   few tiles, the prefix only pays on a cold span bake. Re-measure after step 1 before building it.
4. **The dedupe pass (39.1 item 5).** *Saves:* up to ~0.6 s a frame on every edit that leaves frames' keys unchanged
   (an Undo back, a show-again). *Code:* none until attributed. *Verdict:* **can start now — a diagnosis**, not a
   change: add the ring decode and the R3 queue wait to the bake trace and read one run.
5. **Effects over their input's coverage only (d).** *Saves:* the CoreGraphics grade is ~0.9 s a 5000² frame over the
   whole canvas, where the graded layer's ink covers ~2 % of it (EFFECT_BACKDROP §2.4: a vector layer's effect grades
   through its own coverage, so the rest of the mix is the backdrop unchanged). But the iPad grades on Metal, where the
   grade is one dispatch per chunk and is not separable from item 2's per-chunk price on the simulator. *Code:*
   `CoreGraphicsCompositor.grade` / the Metal mix bounded to the coverage rect plus the apron. *Verdict:* **waits —
   after 1, and only if the device run shows the grade's share is real**; CoreGraphics is the oracle and the fallback.
   **Built for a vector layer's grade, per strip (Dec 8, TODO 18's HSV settle).** MEASURED (`BakeCostBench`
   `testWhatAGradedFrameOfTheOwnersSceneCosts`, Release simulator, 35–38 % idle): a graded frame of the owner's scene
   (5000², five layers, HSV on one whose ink is one stroke, ~1 % of the rows) cost 3.2–5.7 s on Metal (9–17 strips,
   43–81 chunks) and 1.3–2.1 s on CoreGraphics, against 0.2–0.6 s ungraded (streamed). As built,
   `StripedCompositor.hidingGradesWithNoInkIn` composites each strip whose buffer (apron included) holds none of the
   graded layer's ink with that layer hidden — exact, since the grade is mixed back through that ink — and under
   `.automatic` such a strip resolves to CoreGraphics, so only the ink's strips pay the GPU grade. The check runs inside
   the frame's destination and reads the leaf's own band (what the strip resolves anyway), so it asks the budget for
   nothing new and composites no row twice; a first design that cut out bands of the ink's rows did both (a refused bake
   with no room, 209 walks against 87–114 on the hide scene) and was replaced. Not covered: a frame that fits in one
   strip (no cut), an adjustment layer's or a folder's grade (whole input). After (MEASURED, same bench, 53–72 % idle):
   1.7–2.4 s a graded frame under `.automatic`, 0.7–1.3 s on CoreGraphics, 0.23–0.29 s ungraded — INFERRED ~2× on the
   graded frame (the before-figures were taken at 35–38 % idle). `EffectSwitchSettleUITests` (Release): HSV bars 9.1 and
   10.1 s after; before, 9.1 s green once and never at 30 s once (a stalled bake, "2-5" held) — the settle on this Mac is
   within noise when nothing stalls. 5e5bf15a never settled HSV (150 s), so the slow settle is not a regression.
6. **Tighter invalidation (e).** Nothing to build: 39.1 item 5 — the sweep over-marks on purpose (its tiers 2 and 3)
   and the key makes every over-marked frame a mint and a `contains`.

7. **A single-colour tile stored as its colour (g).** The owner: *"animation is a lot of cel shading … on 16k canvas
   most of it is probably going to be just white."* *Saves:* mostly **decode time**, not bytes — LZ4 decodes a run at
   ~0.85 ms per 1 MiB tile where a fill takes ~0.01 ms (39.4), so the 5000² cel-art frame's full-level decode goes from
   43.8 ms to ~9 ms (INFERRED: 43.8 − 35.0 + 0.45), and a 16k board's from ~0.7 s to ~10 ms for its 820 white tiles
   (INFERRED from the same per-tile figures); bytes saved are ~4 KB a tile (LZ4 tops out near 255:1, INFERRED) — ~3 MB on
   that board. The compositor filling instead of reading or uploading a tile is the larger, later half (INFERRED; it
   needs readers that ask for tiles — VIEWPORT_RENDER V2). **On the Test1-shaped bench it saves nothing: no 512² tile
   is one colour** (the scribbles cross every one; 22.5 % of tile rows are). *Disk/memory:* a colour instead of a
   payload. *Traps:* "uniform" is exact byte equality on premultiplied BGRA (transparent and paper are two different
   colours); the half level of a uniform tile is the same colour, so it is derived, not stored. *Code:* one directory
   entry kind (colour, no payload) in the tile codec, read by decode as a fill — VIEWPORT_RENDER §2.1 already names it
   for the tile store, so it is **one scheme**, not a second. *Verdict:* **waits for V1 and lands in it** (V1 extracts
   BakeFile's codec into `Engine/Tiles/`; this is a small part of that step, byte-identical otherwise).
8. **A stronger codec than LZ4 (h).** *Bytes (exact, per 512² tile as stored):* on §10's painted fixture LZ4 is 1.5×;
   LZBITMAP **3.1×**, LZFSE 3.8×, ZLIB 4.0×, LZMA 6.0× (5000²). *Decode (Mac, 39.4):* LZBITMAP is the only one that
   is both smaller **and faster** on painted (27 ms against LZ4's 79 ms at 5000²; 4.2 against 13.3 at 2048²) — LZFSE
   decodes at LZ4's speed there (76 ms) and ZLIB/LZMA are 2–7× slower, outside the 41.6 ms play interval. On cel art
   LZBITMAP is ~15 % larger than LZ4 and decodes in half the time; LZFSE is 2.4× smaller and decodes in 3 ms. *Encode:*
   LZBITMAP 2.4–15× LZ4's (80–544 ms a 5000² frame here); after step 1 makes a frame ~0.3–1.5 s to composite (INFERRED),
   that is a real share of the bake, cut by encoding tiles across cores. *Availability:* LZBITMAP is buffer-API only, iOS
   15+ (the target is 26.5), which is all the per-tile codec uses. *Recommendation:* **LZBITMAP, if the iPad confirms the
   decode** — the Mac's LZ4 decode matched §10.2's iPad figures within ~20 % (13.3 vs 15.7 ms painted 2048², 2.6 vs 2.3
   cel art), so INFERRED inside budget on the device, but the gate is a device run of these four fixtures. One codec for
   every tile (plus 7's colour), not a per-tile choice. *Verdict:* **the device measurement can start now** (a bench, no
   app code); **adopting it waits for V1** (the codec lives in `Engine/Tiles/` from then; the bake store is a cache, so old
   files re-bake rather than migrate).

### 39.4 Single-colour tiles and codecs — MEASURED (Mac, `swiftc -O` probe; Mac 1–22 % idle, so times are ±2×; bytes exact)

Per 512² tile, as BakeFile v2 stores them; decode is the best of three per tile; "uniform" is byte equality. The painted
fixture is §10's byte for byte (LZ4 11.1 MB per tile against §10.1's 11.3 MB whole-frame at 2048², as it should be);
cel art is §10's palette regions with CoreGraphics outlines; the bench is `BakeCostBench`'s scene redrawn with
CoreGraphics lines (25× under LZ4 against the app's real 6.1×, so its *bytes* are optimistic; its tile counts are
geometry); the board is 16384² paper with 24 sketch clusters (~8 % ink).

| fixture | uniform 512² tiles | uniform tile rows | LZ4 B / decode | LZBITMAP | LZFSE | ZLIB | LZMA |
|---|---|---|---|---|---|---|---|
| painted 2048² | 0 / 16 | 0 % | 11,123,019 / 13.3 ms | 6,196,638 / **4.2 ms** | 5,323,105 / 14.8 ms | 5,110,871 / 29.4 ms | 3,226,856 / 139 ms |
| cel art 2048² | 0 / 16 | 33.0 % | 162,098 / 2.6 ms | 166,239 / 3.3 ms | 95,097 / 0.8 ms | 114,847 / 6.8 ms | 45,072 / 4.3 ms |
| bench 5000² | **0 / 100** | 22.5 % | 3,989,078 / 19.9 ms | 3,187,328 / 28.6 ms | 2,241,269 / 11.0 ms | 2,336,489 / 35.4 ms | 1,603,876 / 76 ms |
| painted 5000² | 0 / 100 | 0 % | 65,915,932 / 79.4 ms | 32,639,260 / **27.2 ms** | 26,005,558 / 76.4 ms | 24,893,931 / 148 ms | 16,596,216 / 587 ms |
| cel art 5000² | **41 / 100** | 62.8 % | 635,981 / 43.8 ms | 733,155 / 19.9 ms | 267,889 / 3.1 ms | 343,217 / 37.8 ms | 108,308 / 15.6 ms |
| board 16384² | **820 / 1,024** | 87.0 % | — | — | — | — | — |

Encode, 5000² painted / cel art: LZ4 228 / 5.5 ms, LZBITMAP 544 / 80, LZFSE 998 / 256, ZLIB 2,981 / 236, LZMA 35,133 /
1,249. **The cel-art row is (g)'s case:** of LZ4's 43.8 ms, **35.0 ms is the 41 uniform tiles**, which `memset_pattern4`
fills in **0.45 ms**. LZ4 is quick on a short match and slow on a megabyte-long run; LZFSE's 3.1 ms on the same frame is
that difference too.

**Built (39.5):** 1, and 2's (b) as tile reuse on BakeFile v2 (no format change); 2's (c) is not built. **Recommended order (as written before the build):** 1 (after 190; with the iPad A/B) → re-run this bench → 4 (diagnosis, any time) and 8's device
decode run (any time) → 7 and, if the device confirms it, 8's codec, both inside viewport V1 → 2 as V6 on V1 → 3 only
if a cold span bake still matters after 1 and 2 → 5 only on device evidence.

### 39.5 Wins 1 and 2 as built — MEASURED under load (`BakeCostBench`, Release, own iPad 9 simulator, 2026-12-06)

**Win 1** (`FrameBaker.stripBudget`): a bake sets aside the frame and its **cold** sources only
(`StripedCompositor.coldLeafCount`, which now counts folders and mask stacks too); a standing picture is already held
in the one budget. **Win 2** (`FrameTileKeys`, `FrameBakeStore.reusableTiles`, `BakeFile.encode(reusing:)`,
`FrameBaker.frame(_:taking:of:budgetBytes:)`): each 512² tile has a key — the frame's key with every leaf that cannot
reach the tile written as "nothing here" — and a tile another file of this session already holds is copied as stored;
only the rest is composited, a run of tiles a window (whole rows when an effect reaches sideways). BakeFile v2 is
unchanged and every file is byte-identical to the whole frame's (`BakeTileReuseLogicTests`). **(c), a tile stored once
by content on disk, is not built**: the store is 98.7 MB after the cold bake and 328.8 MB at the end, as before.

Strip plan, Metal, five pictures standing (`testWhereOneFramesBakeGoes`, the warm recipe re-minted): **80 strips of 63
rows → 10 of 509**, the cold plan's (MEASURED, a count). The bench's old line planned from a recipe minted before the
walks, which still called every leaf cold — it could not have shown the win.

Two interleaved pairs, base `f47868c8` against the branch; CPU idle at each run's start (load-tainted below 20 %):
CoreGraphics base 0.0 / 50.3 %, branch 47.2 / 56.2 %; Metal base 34.5 / 15.8 %, branch 19.6 / 55.4 %. Swap 3.7–8.7 GB.
Seconds per step, base pair → branch pair (chunk composites base → branch; tiles taken on the branch):

| step | CoreGraphics | Metal | chunk composites CG / Metal | tiles taken |
|---|---|---|---|---|
| cold bake, 6 frames | 28.1, 20.3 → 20.1, 7.9 | 43.1, 31.0 → **15.9, 17.9** | 1,537 → 91–95 / 2,433 → 118 | 599 of 750 |
| edit one frame (mover) | 1.90, 1.27 → **0.35, 0.32** | 5.52, 8.53 → **0.32, 0.36** | 300 → 2–12 / 475 → 2 | 120 of 125 |
| edit across the span | 15.0, 28.3 → 19.1, 2.5 | 34.8, 57.3 → **6.9, 8.3** | 1,800 → 114 / 2,850 → 163 | 597 |
| hide the graded layer | 9.6, 6.8 → 10.1, 8.5 | 34.5, 20.0 → **3.2, 3.0** | 1,026 → 47 / 2,376 → 115 | 597 |
| hide the mover (1 frame, win 1 alone) | 3.0, 3.5 → 5.7, 2.3 | 6.7, 4.0 → **3.4, 2.8** | 250 → 31 / 396 → 48 | 0 |
| show it again (dedupe only) | 0.77, 0.72 → 0.92, 0.59 | 0.70, 0.57 → 0.58, 0.59 | 0 | 0 |

`bakeComposite` of the one-frame edit: CG 1,120 / 962 → 61 / 64 ms; Metal 5,203 / 8,068 → 83 / 88 ms.

**What it says.** Bold = both branch runs beat both base runs. **Counts are the finding**: chunk composites fall 8–16×
on every bake step on both backends, and "hide the mover" — one whole frame, no tile taken — isolates win 1 at 8×
(≈ 80 strips → 10). **On Metal, the backend the iPad picks for this scene, every bake step is faster in both pairs**
(2–20×). **On CoreGraphics the cold bake, the span edit and the graded hide are unproven on this Mac** — the pairs
overlap by more than the effect; the graded hide is walk-bound there (13–14 whole-layer walks on the branch, 1.7–2.5 s
each for the heavy layers) and win 1–2 do not touch walks (39.1 item 6). The dedupe-only pass (item 5) is unchanged.

**One-tap edits (`HideSceneUITests`, base, branch, branch, base; idle 71.6 / 12.2 / 0.0 / 22.1 %): unproven, and not a
pass.** hide-layer shown 4.19 / 14.33 s base against 18.20 / 18.72 s branch; hide-grade 8.28 / 24.21 against 14.17 /
15.76; blend-multiply 5.38 / 14.97 against 11.85 / 12.04. Both branch runs ran on the busiest Mac of the four and base
alone moved 3.4× with load, so this does not show a regression, but it does not rule one out. Walk counts per edit
match (hide-layer 7→11 base, 7→10 and 9→12 branch). `effect-off: the edit never showed` failed once on each side —
not this change. **A mechanism to measure on the iPad before an install (bar 7):** an R3 bake parks only between
strips (`StripedCompositor`, SCHEDULER rule 3's checkpoint), so win 1's 8× taller strips are 8× longer stretches
before a bake yields to an answer — one warm strip of the 10-strip plan took 646 ms (Debug, Metal) where rule 3 asks
≤ 50 ms on the iPad 9 (the 80-strip plan's 107–160 ms already broke it). If the device shows it, the fix is a
checkpoint between a strip's chunks, not shorter strips.

**The yield change (Dec 7) — built, pinned, and the one-tap bar not met.** A bake now parks between **chunks** as well
as strips (`ChunkedCompositor.Run.composite`, SCHEDULER rule 3), so the 10-strip plan keeps its composite count and
the longest stretch an answer waits on is one chunk, not one strip. Pinned by count:
`BakeStripWalkLogicTests.testABakeYieldsBetweenEveryChunkOfATallStrip` (later work runs at most 1 composite between
checkpoints; 4 without the change, MEASURED red) via `Scheduler.checkpointsPassed` and
`CompositeProbe.longestLaterRunWithoutCheckpoint()`. Debug gate, 15 classes: 418/418, static 418.
**HideScene, one Release pair (base, branch, base, branch; idle at start → end, swap 10.4–12.4 GB): fails the bar.**
Edits never shown within the test's wait — base 0 (33 → 14 % idle) and 1, plus one wrong picture (18 → 0 %); branch
**8** (31 → 8 %) and **5** (0 → 26 %). hide-layer shown 8.74 / 9.03 s base, 4.38 s / never branch; effect-off
23.50 s / never base, never / 26.41 s branch. **Not attributable on this Mac:** HideScene in **Debug** fails on base too
(4 never at 29 % idle — hide-layer, hide-grade, redo-hide, effect-off), the branch with the chunk park also 4 (17 %),
the branch without it 8 (12 %); the first round's Release branch, before the park and on an older main, had none
beyond effect-off. `sample` of the stalled Debug app (13 samples): the bake is never parked — it walks whole heavy
layers into its strips (`rasterizeUncached → Frozen.draw`, 39.1 item 6) — and no answer job is on any thread, so
"never shown" is the bake not landing the frame, not an answer held behind it. **Do not install on this evidence**;
the deciding run is base vs branch on the iPad (`tools/ab-ipad`) or a quiet Mac.

**Counted, not timed (Dec 7, `BakeKeepsTheShownPicturesLogicTests`, Debug, own simulator; the same file run on base
`0644f9b3` and the branch).** HideScene in small: a folder of four vector layers (band, HSV-graded bar, scribbles of 40
and 60 strokes), one cel a frame, 1100×700 and 1100×1600 (the taller one leaves middle-row tiles for win 2), the one
budget at the iPad 9's proportions to a 95 MiB frame (888 total, 95 reserve, 117 held by the rest, 192 compositor
ceiling) and looser (11, 13, 16 frames). Steps: cold bake, the shown frame as an answer, hide the heavy layer (its
answer), the bake, the next answer. MEASURED, walks of a layer's display list (`WalkProbe`, picture and band walks alike):
- **The lead is refuted.** One frame (the shown frame's pictures standing): the hide's bake walks **0 / 0** (base /
  branch) at every budget, both backends; its next answer 0 / 0. And by code: a layer memo is `charged: false`, so
  `roomForLaterWork` never counted standing pictures as room — win 1 equals base exactly on a cold frame.
- Three frames, CoreGraphics, iPad proportions: the hide's bake walks **98–101 base, 109–114 branch** (five runs); at 11
  and 13 frames 144 / 164 and 135 / 144 (700 tall), 135 / **6** (1600 tall). Both band-walk (`pictureFits` false) and
  both let the shown frame's three pictures go; the branch's ~10 % excess is real but does not explain 5–8 never-shown.
- **Metal at the iPad's proportions loops on both:** the bake defers a frame 250–536 times in 90 s, every try refused
  at `MetalCompositor:694` (the strip's textures, R3), and never lands it (base 545–557 refusals, two frames baked of
  three, as the branch). A frame the bake cannot land is HideScene's "never shown"; it is not the branch's alone.
- One branch run under load (3.6 % idle) hung a CoreGraphics drain for 90 s holding strip grants; four quieter runs
  did not reproduce it. Not attributed.
**The loop is a fixed point, found and fixed (Dec 7; temporary admission trace, same pin on base `b4615dff` and the
branch).** Every retry made the identical plan: `later` 27 MiB, the cels' whole pictures (5 × 6.7 MiB) set aside left
nothing, so the strips were floored at a quarter frame (73 strips) — and `PixelOps.rasterizeUncached`'s `pictureFits`
then made each whole picture one more of which fitted, which took the strip's room; its GPU textures were refused at
`MetalCompositor:694` (R3) at the same chunk, and the next try asked for exactly the same (MEASURED: base 227 cold + 235
hide deferrals, 2 of 3 frames baked; branch 198 + 229). **Fix (`tmp/dec7-bakeloop`, RENDER §2.12: a refused plan never
retries unchanged):** `FrameBaker.stripPlan` decides whole pictures or bands once per bake — when the wholes and a
quarter frame do not fit, the strips walk bands with `room − frame` — and `StripedCompositor.keepsWholePictures`
(carried across `PixelOps.parallelMap`) is what `pictureFits` reads. Pins: `BakeStripWalkLogicTests.
testHideScenesBakeLandsEveryFrameAtTheFirstTryAtTheIPad9sProportions` (Metal 0 deferrals, 6 frames, 114 hide walks;
CoreGraphics 0, 78) and `testTheStripPlanReachesEveryThreadOfAParallelMap`; mutations red: main's behaviour (216
deferrals, 2 frames), the walk ignoring the plan (94), band strips at the floor (496 walks), the carry dropped.
**HideScene, one Release pair on main + fix vs the branch (idle start → end; swap 13.9 GB used):** never shown / wrong —
base 0 / 0 (24 → 16 %) and 0 / 0 (54 → 2 %); branch 0 / 0 (3 → 47 %) and 0 / 0 (0.4 → 49 %); `MetalCompositor:694`
refusals 1–2 a run. hide-layer shown 2.22 / 1.98 s base, 1.63 / 1.44 s branch; hide-grade 5.47 / 5.99 vs 4.57 / 4.07 s.
The branch's 5–8 never-shown were this loop (INFERRED: the fix alone took them to 0). Not yet on the iPad.

## 40. A one-tap stack edit on a Test1-sized scene — TODO 190 (2026-12-06)

`HideSceneUITests`: 5000², the current frame's four leaves (the active red band, a vector layer graded HSV over its own
ink, two heavy layers of ~4,142 and ~2,762 strokes with a green mark and a blue post), 16 edits timed from the tap to the
first screenshot with the expected picture at four probes (*shown*) and to the bake bar clearing (*settled*). Release,
the Mac's iPad 9 simulator (texture budget 201,326,592 B). Runs interleaved base `5e5bf15a` (pre-scheduler), main
`aae8f869`, branch `tmp/dec5-hide` after the revert (`85f1803b`); CPU idle sampled at each start (the Mac is shared).
**Shown, s (MEASURED); "never" = no right picture in 40 s (base: the wrong order, TODO 20).**

| edit | base ×2 (0 %, 17 % idle) | main ×3 (64 %, 1 %, 56 %) | branch ×2 (63 %, 64 %) |
|---|---|---|---|
| select another layer / back | 0.52, 0.63 / 3.43, 3.42 | 0.55, 1.22, 0.60 / 0.46, 0.56, 0.40 | 0.63, 0.63 / 0.37, 0.32 |
| hide a heavy layer / show | never ×2 / 0.61, 0.60 | 5.97, never, 4.08 / 0.38, never, 0.34 | 4.05, 3.64 / 0.41, 0.45 |
| hide the grade / Undo / Redo / show | never / 0.66, 0.90 / never / 0.78, 0.98 | 3.02, never, 3.36 / 0.66, never, 0.66 / 0.75, never, 0.65 / 0.35, never, 0.32 | 4.35, 3.44 / 0.57, 0.65 / 0.75, 0.51 / 0.41, 0.41 |
| opacity down / up | 5.85, never / 1.48, 2.37 | 10.86, 15.51, 10.08 / 0.69, never, 2.30 | 6.22, 5.80 / 2.50, 2.20 |
| blend Multiply / Normal | never ×2 / 0.65, 0.77 | 16.86, 18.34, 10.27 / 0.82, 0.58, 0.52 | 9.76, 3.73 / 0.67, 0.58 |
| effect off / its Undo | 0.64, 0.72 / 6.53, 4.86 | never, 18.65, 14.84 / 3.64, 4.16, 3.70 | 14.04, 15.97 / 3.86, 3.71 |
| reorder / its Undo | never ×2 / 0.59, 0.70 | 14.32, 15.05, 13.58 / 0.65, 0.61, 0.54 | 16.48, 18.51 / 0.55, 0.55 |

Read with the load: main's second run (1 % idle) is most of its "never"s. Both branch runs pass every picture and the
pair bound; main's third fails it (a selection's pair walked 6 layer pictures for 4 leaves). **The branch is not faster
than main on most edits** — what it removes is the wrong order and the re-walks; an edit after the budget took the
hidden pair waits for the R3 bake on both (hide-grade 3.4–4.4 s, effect-off ~15 s, reorder 14–18 s).

**Why one edit walked a layer 6–7 times (MEASURED, a trace since removed, Release, run7):** (A) the pair's striped
composite (4 strips of 1,258 rows) asked the one budget for each strip's room, and the budget evicted the layer memos
the strip before had walked (unpinned at rest) — one pair walked the 4,142-stroke layer twice (7.6 s) and another the
2,762-stroke one twice (9.1 s); (B) a selection's pre-warm pair, stale, ran 7.0 s to its end in the R1 lane while the
hide's pair queued behind it; (C) the pair was not rebuilt at all while any bake picture showed, so the edit waited for
R3. A is fixed by pinning an answer's leaves for its length, B by cancelling a pair whose landing would show nothing.
**Same-build A/B (Debug, sequential, idle not sampled — INFERRED comparable):** with C asked, hide-layer 5.21 s with the
pins and 30.64 s without; C asked against not asked: hide-layer 5.21 / 18.66 s, hide-grade 10.14 / 16.14 s,
opacity-down 8.49 / 19.52 s — asking it first showed two wrong live pictures, both now fixed (an onion ghost shown without its refused cut, `447ab60d`; a blending or clipped active layer drawn plain between the halves, `67df7db8`), and C is reinstated (`c225bd39`).

**What one edit still costs, against SCHEDULER.md's R1 (≤ 100 ms on the iPad 9):** with a pair, one walk of each layer
whose memo R2/R3 evicted at rest (2.0–3.9 s a layer of ~3–4k strokes on this Mac) plus the composite (~1 s); without
one, the frame's bake. Neither is near R1. Beyond the two live-picture fixes: keep the shown frame's leaf memos `.soon`
at rest (~95 MiB each at 5000²; S5 holds three pictures at rest), and a GPU composite. The bake also retried frame 2
twelve times (81 s of a core) before it landed (BUGS.md).
**The install gate (Release, `tools/playcheck.sh`, GREEN, MEASURED Dec 6):** after its routine and a hide and show of a
layer, 48 live pairs had walked 137 layer pictures (2.9 a pair for 5 layers; the gate asserts at most 5), the hide's
bars settled in 1.1 s, app peak 1,137 MiB.

**The pair reinstated against main (Dec 6, `tmp/dec6-pair` on `0644f9b3` vs main `0644f9b3`).** Release
(`ONLY_ACTIVE_ARCH=YES`), the Mac's iPad 9 simulator, interleaved b1, m1, b2, m2; CPU idle at each start 0 / 20 / 91 /
88 %, swap 5.9 / 3.2 / 3.6 / 3.2 GiB used — **MEASURED-under-load** (the owner was using the Mac); definitive timings are
pending on the iPad. `wrong 0` on every edit of all four. Shown / settled, s:

| edit | branch b1, b2 | main m1, m2 |
|---|---|---|
| hide a heavy layer | 1.40 / 3.35, 1.16 / 2.85 | 9.17 / 9.36, 3.04 / 3.22 |
| hide the grade | 3.63 / 5.67, 3.32 / 5.04 | 5.96 / 6.13, 5.71 / 5.90 |
| opacity down | 1.61 / 5.43, 0.88 / 5.14 | 3.61 / 5.94, 2.70 / 5.48 |
| blend Multiply | 0.26 / 2.84, 0.25 / 2.27 | 1.90 / 2.08, 6.11 / 6.29 |
| effect off | 6.60 / never, 7.67 / 14.37 | 30.23 / 30.42, 10.13 / 10.31 |
| effect on (Undo) | 3.13 / 3.38, 2.88 / 3.06 | 3.11 / 3.39, 2.87 / 3.05 |
| reorder | 6.79 / never, 5.80 / 12.61 | 17.24 / 17.43, 7.89 / 8.07 |
| the other 9 | ≤ 0.42 shown | ≤ 0.48 shown |

The branch shows every answered edit sooner than main in both pairs; it settles effect-off and reorder later (its pair
is up, so the bake under it is not hurried — b1's two "never"s were at 0 % idle). **b2 failed `HideSceneUITests`' own
bound**: effect-off asked three pairs for one edit (rebuilds 6 → 9) which walked 6 layer pictures (≤ 4 asserted). In
the six branch runs with the pair, effect-off asked two or three pairs in three (b2, and the predecessor's branch1 and
branch2, which stayed within the bound), and in both `.soon` runs; in b1, b2, branch3 and branch4 it is the only edit that
asked more than one. Its one pair already walks all four leaves, so a second that re-walks evicted memos breaks the
bound (BUGS.md). **Fixed Dec 7 (`7d382d63`, `LivePairAtRest`):** the budget may take a pair at rest only once the bake
holds the document, so the gate does not ask again; three Release runs then passed with effect-off walking 3, 4, 4 and
`wrong 0` on every edit (evidence `~/PaintWork/dec6-pair-evidence/s2/fhide-r{1,2,3}.log`, deleted on merge).

**The owner's open question — keep the shown frame's layer memos `.soon` at rest? (an experiment, NOT shipped).**
Measured on `tmp/dec6-pair` (`75409501`, the pair reinstated) with a patch that marks the canvases of the frame on
screen `.soon(rank: 0)` instead of `.unlikely` when no answer pins them (`VectorRenderCache`). Release, the Mac's iPad 9
simulator, interleaved soon1, branch3, soon2, branch4 (CPU idle 13 / 48 / 65 / 70 %, swap 5.2–7.7 GiB used:
**MEASURED-under-load**). All four passed, `wrong 0` on every edit. Shown / settled, s:

| edit | `.soon` ×2 | branch ×2 |
|---|---|---|
| effect off | 0.27 / 8.07, 0.28 / 7.65 | 4.63 / 6.80, 5.31 / 25.68 |
| reorder | 1.03 / never, 1.01 / never | 6.08 / 16.02, 7.20 / 13.95 |
| hide a heavy layer | 2.04 / 16.49, 1.31 / 4.05 | 1.67 / 5.46, 4.68 / 6.86 |
| hide the grade (shown) | 4.44, 4.34 | 4.04, 3.88 |
| opacity down (shown) | 1.37, 1.39 | 2.22, 1.85 |
| the other 11 (shown) | ≤ 0.7 | ≤ 0.7 |

Memory (the `budget` census field at each edit's end; MiB, counts as counts, MEASURED): what the budget holds stays at its
cap (~800–870 MiB) on both, and its peak is the same (1,161–1,183 against 1,069–1,199) — so the **287–406 MiB held
`.soon` at rest** (against 0 on the branch: three or four ~95 MiB leaves) is room taken from everything else.
**Refusals by the end of the run: 240 and 253 with `.soon`, 15 and 26 without; evictions 354 / 374 against 275 / 282.**
So `.soon` takes effect-off and reorder from 5–7 s to 0.3–1 s *shown*, but the bake is starved of room (INFERRED from
the refusals): reorder never settled in 40 s in either `.soon` run, and a hide settled once in 16.5 s. On the iPad 9 the
same ~95 MiB a leaf at 5000² is a larger share of a smaller budget — INFERRED worse there, not measured. Options for
the owner: (a) leave it out (an edit the pair has to re-walk costs 2–7 s); (b) `.soon` for fewer leaves (the active
layer's neighbours); (c) `.soon` plus room kept for the bake so the frame still settles; (d) wait for S5's three standing
pictures, which hold the frame's halves rather than its leaves.

## 41. The 3D Metal backend's cost — FIGURE_3D E4 (2026-12-06)

`Engine3DMetalRendererLogicTests.testTheCostOfARender` (attachment `e4-cost`, never asserted): the q12 mannequin (run
pose, smooth look, shaded, 27,048 triangles) through E2 (CPU) and E4 (Metal), 4× MSAA, each E4 row the best and median
of three renders after one warm-up. **Debug build, the Mac's iPad 9 simulator, one run, the Mac loaded (36 % CPU idle at
the start).** The simulator renders on the **host's GPU** (it reports "Apple iOS simulator GPU", memoryless attachments)
and reads the **host's 16 GiB**, so its own tile is 2048²; the "1024²" rows force the tile the iPad 9's 3 GiB gives.

| render | tiles | best / median | slowest tile (checkpoint gap) | admitted peak |
|---|---|---|---|---|
| E2 1080×810 | — | 2,339 ms (one) | — | — |
| E4 1080×810, own tile | 1 | 19.9 / 23.4 ms | 14.6 ms | 14.4 MiB |
| E4 1080×810, 1024² | 2 | 21.5 / 21.7 ms | 11.2 ms | 13.9 MiB |
| E4 5000², own tile | 9 | 209.3 / 211.2 ms | 74.7 ms | 144.4 MiB |
| E4 5000², 1024² | 25 | 181.7 / 230.3 ms | 48.4 ms | 108.4 MiB |

All MEASURED as above. What they say, and what they do not:
- **The peaks are exact** (they are the ledger's arithmetic — picture + geometry + one tile — not a timing): a 5000²
  render is admitted at 108 MiB with the iPad 9's tile.
- **E4 is ~100× E2 at 1080×810 here**, but E2's figure is Debug (−Onone) Swift: the Mac's −O figure is ~80 ms
  (FIGURE_3D §10's E2 row). Debug inflates E4's CPU part too (the hull offsets, `Core/Outline.swift`, ~10 ms of a
  1080×810 render at −O on the Mac); the shaders are compiled the same in Debug and Release.
- **A 5000² picture costs ~180–230 ms on this Mac's GPU, not FIGURE_3D §4.4's INFERRED 20–60 ms on an iPad 9.** It is
  background R3 work (the bake absorbs it; §4.4's 120-identity animation becomes ~25 s of background render at these
  rates, INFERRED), and the checkpoint gap at the iPad's tile (≤ 48 ms) stays under R1's 100 ms on this machine.
- **The iPad 9 is not measured.** Its A13 GPU is slower than the host's, so its 5000² render and its tile gap are
  INFERRED **higher** than the rows above, by an unmeasured factor; whether the 1024² tile still keeps the gap under
  100 ms there is open. **Pending:** a Release run of this test (the CPU share at −O) and an iPad 9 run (the device
  figure, and whether its GPU reports memoryless) — both outside E4's own-class gate.

## 42. The install gate's app budget: what held it at the peaks, and the two fixes (2026-12-07)

Playcheck (`tools/playcheck.sh`, Release, the iPad 9 simulator) went red on the app gate (1,165 MiB) at "effect on and
off" and "move". `gapBy:` (the budget's holders at the footprint's peak, `FootprintGapSampler`) and `overdrafts:` (by
site and reason) were added to read it. All figures MEASURED, one run each, CPU idle at start → end as noted.

| run | idle | effect phase | move phase | app peak (phase) |
|---|---|---|---|---|
| main (base1) | 67 % at start | 1,391 | — | 1,391 (effect) |
| main + census (diag1) | 58 % at start | 1,260 | 807 | 1,260 (effect) |
| crop fix (fix2) | 0 → 4 % (Debug gate beside it) | — | 1,266 | 1,266 (move) |
| both fixes, green 1 (before the last rebase) | 64 → 29 % | 969 | 834 | 1,142 (fill) |
| both fixes, green 2 (before the last rebase) | 26 → 8 % | 956 | 861 | 1,134 (fill) |
| final tip, green 3 | 45 → 55 % | 969 | 830 | 1,134 (fill) |
| final tip, green 4 | 66 → 14 % | 990 | 865 | 1,134 (fill) |

- **Effect (HSV):** every strip of the live pair's composite drew each cel's 31 MiB band out of its standing picture into a
  copy, asked by an answer already holding its frame — `PixelOps:662`, 204 MiB at the peak (`+31MiB/holds` ×14). A band
  of a standing vector picture is now `CGImage.cropping` of it (`PixelOps.rasterizeUncached`), which reads the picture's
  own bytes. The suspicion that a crop pins the picture's reader, so that a write makes a sixth picture, is refuted:
  `LayerPictureLogicTests.testABandCutFromAPictureLetsAWriteIn`.
- **Move:** fix2's peak came at the lift with the previous steps' work still in flight: six layer pictures (572), four
  striped-composite frames (381), a walk (96) and a **bake's frame (95), held by the bake while it was parked under the
  answers**. Under SCHEDULER rule 5, later work parked at its checkpoint while an answer waits for room now gives back
  what it holds (`MemoryBudget.laterWorkMustGiveBack`, `Scheduler.parkWhileOutranked` → false). The bake defers the
  frame as a refusal. The answer waits only for parked later work, never for a bake still walking. It fired once in
  green 2 (under HSV) and once in green 4 (`giveBack/R3=1`).
- **Left:** the fill phase sets the peak, 23–31 MiB under the gate in all four greens (`MetalFillEngine:177` 191 among the holders).
  `VectorLayer:7012+95/pastPeak` runs 11–20 a run: a cold leaf walked inside a striped composite's peak that admitted
  fewer leaves than it walks. The GPU strip overdrafts are filed in BUGS.md ("effect phase").

## 43. The timed tool sweep and the owner's first five minutes on Test1's shape (2026-12-08)

`ToolLatencyUITests` times every tool, `FirstFiveMinutesUITests` the owner's first five minutes, on `ToolSceneSeed`'s
scene (5000², a folder, an HSV grade over the active layer, 6,900 strokes, 5 frames), from the touch to the **correct**
picture at the scene's probes (`ToolSceneUITestCase`); `HideSceneUITests` does the one-tap stack edits. Each attaches its
table as `<TAG>.csv`; `tools/ship-gate.sh` compares main with 5e5bf15a over two interleaved iPad pairs (docs/DEVICE.md).

**Provisional — the iPad 9 simulator, Release, one run a side, the Mac loaded (idle main 29→61 %, base 64→59 %), Dec 8
00:05; not for ranking, re-time on the iPad.** Shown / settled s, main vs 5e5bf15a (w = wrong readings): pen-stroke
0.30/6.57 vs never (base's bake unfinished in 600 s); **pen-undo 2.20/6.64 vs 0.29/4.88**; pen-redo 1.99/3.34 vs
13.96/15.26; eraser-cut 1.97/4.79 vs 8.59/9.96 w19; eraser-cut-undo 2.15/5.10 vs 8.35/9.70; eraser-erase 2.03/6.17 vs
5.81/7.08 w15; eraser-erase-undo 2.80/5.79 vs 6.44/7.78; **fill-tap never w94 vs never w91** (BUGS, pre-existing);
fill-undo 0.37/6.40 vs 6.34/7.63 w18; select-rectangle 0.38/1.71 vs 0.51/1.86; **move-lift 0.35/never w19 vs 0.45/3.64**
and move-drag never w42 vs never w0 (BUGS, regression); tool and layer-select taps 0.27–0.39 both. Main only (the base
run stopped at move-drag): move-done 7.38/never, move-undo 2.08, liquify-drag 2.03, liquify-undo 2.78, other-layer
stroke 0.58 / undo 1.75, frame steps 0.28–0.44, scrub 0.56, pan 0.29–0.34, zoom 0.35–0.50. Read: undo shows ~2 s late
on main for every tool (the undo worker's `tmp/dec7-undo` is checked against this row).

## 44. An undone stroke on a Test1-shaped scene: the held-ink fix, Release A/B (2026-12-08)

The owner's defect (d2adfd87): a stroke undone ~0.3 s after its lift stayed on screen ~1.2 s, until the bake landed.
Fix on `tmp/dec7-undo`: `UnlandedInk.inDocument` draws a held stroke only while the document holds its elements, and
`CanvasView.liveRebuildIsDue` makes no new live pair when the only change is held ink (BUGS, "Undo of held ink").
Bench: `StrokeUndoSceneUITests` (HideScene seed, 5000², iPad 9 simulator, Release, `ONLY_ACTIVE_ARCH=YES`): stroke,
Undo, Redo, each timed from the tap to the right picture (**shown**), with the grade shown and then hidden. Sides: the
fix (built at 93cb386d), main (589ab698) and the pre-scheduler base 5e5bf15a, each with the same test file. All figures
MEASURED, one simulator, interleaved T M B / B M T. Idle and 1-minute load are at the run's start → end.

**The load rule was not met.** Another session's simulator test (`dec8-playfix`) ran beside these runs, and the
5000² scene's own bake pushes load up; only fix r1 and the rebased tip's run stayed under 3× cores (24) at start and end. No pair is clean, so
read the table as direction, not as a clean timing. All four rounds agree on the direction.

| run | idle % | load | undo | redo | undo, grade hidden | redo, grade hidden | pairs made (undo, redo) |
|---|---|---|---|---|---|---|---|
| fix r1 | 82 → 79 | 8 → 5 | **0.24** | 1.82 (at rest) | **0.25** | 1.66 (at rest) | 0, 1 |
| fix r2 | 25 → 1 | 126 → 167 | **0.34** | 0.31 | **0.34** | 0.27 | 0, 0 |
| fix r3 | 67 → 39 | 58 → 59 | **0.29** | 0.27 | **0.29** | 2.52 (at rest) | 0, 0 / 0, 1 |
| fix r4 | 71 → 54 | 29 → 20 | **0.26** | 0.37 | **0.28** | 2.13 (at rest) | 0, 0 / 0, 1 |
| fix, rebased tip fa31c56e (green) | 54 → ? | 6 → 20 | **0.56** | 1.97 (at rest) | **0.28** | 2.47 (at rest) | 0, 1 / 0, 1 |
| main r1 | 76 → 66 | 5 → 48 | 5.85 | 2.32 | 4.08 | 1.73 | 1, 1 |
| main r2 | 43 → 11 | 74 → 192 | 6.25 | 2.19 | 4.59 | 1.33 | 1, 1 |
| main r3 | 68 → 51 | 23 → 62 | 9.36 | 1.86 | 4.59 | 1.92 | 1, 1 |
| main r4 | 49 → 47 | 18 → 29 | 5.82 | 2.20 | 4.22 | 1.87 | 1, 1 |
| 5e5bf15a r1–r4 | 19–59 | 6–142 | 0.43–0.96 | 0.69–2.34 | — | — | 4–31, 8–54 |

- **The fix answers Undo in 0.24–0.34 s in every run, with no pair made and no wrong picture**; main shows the undone
  stroke for 4.1–9.4 s, until the bake brings the canvas to rest (the owner's 1.2 s on the iPad 9 is the same wait at
  the device's bake speed). Debug (Dec 7, 31 % idle): undo 0.29 s, redo 0.44 s.
- **Redo depends on when it is tapped.** The bench taps Redo once Undo's frame has settled. In Release the bake can land
  in between; that retires the held ink, the canvas is at rest, and Redo remakes a pair: 1.7–2.5 s, main's figure too
  (marked "at rest"). In every fix run Redo failed the old `pairsAsked == 0` pin exactly when tapped at rest, so the pin
  now asks only of an edit tapped while the held ink is up (`Timing.tappedAt`). Main still fails on Undo (shown at
  rest).
- **5e5bf15a** shows Undo in 0.43–0.96 s but with 91–121 wrong frames per edit, and its bake never brings the frame to
  rest within 40 s on this scene; it is no timing baseline here.

**The tool sweep's Undo row is not covered.** `ToolLatencyUITests` (`tmp/dec7-tools`, e6583e18) grafted onto the fix and
onto main, Release, same simulator, T M M T. Its Undos are tapped at rest, which is case 2 of the BUGS entry. Shown, s:

| run | idle % | load | pen undo | pen redo | eraser Cut undo | eraser Erase undo | fill undo | Move undo | Liquify undo | other-layer undo |
|---|---|---|---|---|---|---|---|---|---|---|
| fix r1 | 25 → 62 | 175 → 99 | 2.30 | 2.80 | 2.72 | 2.70 | 1.90 | 2.87 | 3.68 | 2.25 |
| main r1 | 69 → 40 | 91 → 15 | 2.26 | 2.58 | 2.75 | 2.92 | 0.52 | 2.58 | 2.41 | 1.71 |
| main r2 | 46 → 64 | 14 → 6 | 2.84 | 2.38 | 1.47 | 1.74 | 0.90 | 2.32 | 2.06 | 1.63 |
| fix r2 | 23 → 68 | 9 → 7 | 2.03 | 1.69 | 1.85 | 1.81 | 0.34 | 1.78 | 2.03 | 1.75 |

Pair 2 (main r2, fix r2) is the clean one: the same 1.5–2.8 s on both sides, a pair remade per Undo. An Undo at rest
still costs one live-pair composite. That is the next item, not this fix.

### 44.1 Undo at rest: the held live pair repaired, not composited again (`tmp/dec8-undorest`, 2026-12-08)

Cause (MEASURED, census `rp:`/`rasterizes:`): an Undo tapped at rest moves `SandwichKey`, the held pair is stale, and
under the HSV layer the pair is one picture of the whole 5000² frame (`LivePairCut.overHost`), composited again for a
few hundred pixels of ink. Fix: `LivePairRepair` takes each band of the new pair from the held one — reused where no
leaf it reads changed, repaired over the window the frozen-element diff bounds (`VectorCanvas.Frozen.changedInk`),
composited whole otherwise (`LivePairRepairLogicTests`, 9, mutation-checked; the size-keyed caches' window fields each
go red when dropped: `RasterizeKey`, `MaskResolver.CacheKey`, Metal `UploadCache.Key`).

Bench: `UndoAtRestUITests` (HideScene seed, 5000², iPad 9 simulator landscape, Release, `ONLY_ACTIVE_ARCH=YES`): each
tool's edit, let come to rest, Undo tapped, timed to the probes reading as before the edit (**shown**, s). MEASURED;
load = 1-minute average at start → end; a run over 24 (3× cores) at either end is void.

| run | load | pen | pen redo | eraser Erase | eraser Cut | fill ¹ | Move | Liquify | other layer |
|---|---|---|---|---|---|---|---|---|---|
| fix f3 | 3 → 6 | 0.60 | 0.55 | 0.58 | 0.65 | 0.32 | 1.56 | 0.62 | 0.56 |
| main m2 | 17 → 8 | 1.85 | 1.89 | 2.11 | 1.84 | never (109 wrong frames) | 9.13 | 2.33 | 4.77 |
| fix f4 | 8 → 5 | 0.54 | 0.57 | 0.58 | 0.58 | 0.32 | 1.08 ² | 0.53 | 0.71 |
| fix f5 | 5 → 24 | 0.26 | 0.71 | 0.59 | 0.73 | 0.38 | 1.57 | 0.65 | 0.28 |
| main m3 (void, end 31) | 24 → 31 | 2.66 | 2.58 | 2.02 | 1.83 | 0.36 | 1.83 | 2.64 | 4.27 |
| main m4 | 6 → 23 | 1.98 | 1.79 | 1.67 | 1.78 | 0.38 | 2.02 | 1.69 | 1.75 |
| fix f6 (the committed test) | 3 → 6 | 0.24 | 0.60 | 0.68 | 0.63 | 0.45 | 1.61 | 0.59 | 0.73 |

¹ An adjustable fill keeps the canvas live until the next edit (main and fix alike), so its Undo is tapped live.
² That Undo's band was composited whole (`rp` whole +1); every other fix Undo was one repaired band, no cel walked.

- Clean pairs, interleaved: f4 after m2, and f5 before m4 (m3 between them is void). **Every tool but Move shows its
  Undo at rest in 0.26–0.73 s on the fix, against 1.7–4.8 s on main**; one pair each side, but the fix's is a repair
  (`rasterizes:` unchanged), main's a whole composite (1–4 cel walks). The fill's Undo is 0.32–0.38 s on both, or
  never right on main (m2: 109 wrong frames).
- **Move: 1.08–1.57 s on the fix** (main 2.0–9.1 s), over the test's 1.0 s bound — the test is red on the fix for Move
  alone. The canvas reads `rest` for ~1 s after the tap before the repaired pair shows (`r1last live_pair,…,1287`), so the
  remaining cost is not the composite; INFERRED: the Move Undo's own document work or the mint's wait. Open.
- **5e5bf15a is no baseline on this scene** (as above): it never comes to rest after a stroke (bar `0-2`), and while live
  shows the band and post wrong on every frame (97–99 wrong frames per Undo, the picture never right within 30 s).
  The 0.29 s figure is the tool sweep's (`ToolLatencyUITests`, ToolScene seed).
- Fix run 1 (void, load 48): once, after the fill tap, the canvas came to rest with no fill on screen (`fillsQueued:0`);
  not seen in five later runs. The test now records such an edit (`EDIT-LOST`) and goes on.

## 45. Liquify's first live picture on Test1 — the touch-down walk (2026-12-07)

Owner, Dec 7, d2adfd87: Liquify "updates about once every 2 s" on Test1. The cause and fix are in LIQUIFY.md §8.5.
`LiquifyCadenceUITests` uses the HideScene Test1 seed (5000², 4,140 strokes on the active cel), iPad 9 budget, and
three 2.8 s drags. It prints each drag's pictures (ms after touch-down), the gaps between them, and the touch-down
picture's time and route.

**MEASURED, Debug, own iPad 9 simulator on this Mac.** The Mac was overloaded (0–38 % idle at start, 20–60 % at end,
swap 14–19 GB), so the milliseconds are ±2× or worse; the claim is the count of pictures and the route. The before side
is the fix's own commit with the fast path switched off (mutant A), which is exactly the pre-fix touch-down.

| side | touch-down picture | pictures in a 2.8 s drag | first picture | gaps p50 / p95 |
|---|---|---|---|---|
| before, stroke 1 (idle 37 %) | not done by the lift | 0 | — | — |
| fix, stroke 1, run 1 (idle 32 %) | 123 ms, cut | 65 | 428 ms | 17 / 130 ms |
| fix, run 2 (idle 0 %), strokes 1/2/3 | 390 / 244 / 85 ms, all cut | 25 / 3 / 7 | 1,040 / 626 / 253 ms | all 35 gaps: 25 / 1,025 ms |

Run 2 let the frame settle between strokes (135 s, 96 s and 60 s in Debug). The 1 s gaps in strokes 2 and 3 each come
with a live pair's walk during the drag. The cause suspected is the shared render group (LIQUIFY.md §8.5, open,
INFERRED). **Not measured:** Release, and the iPad. The Mac's Release timings that night are void; the iPad run, via
`tools/ipad-test.sh`, is to follow.

## 46. Vector leaf tiles — what a tile walk costs, and why a cold band is not cut (VIEWPORT_RENDER V3, 2026-12-07)

`VectorLeafTilesLogicTests.testLeafBenchColdDrawThroughTilesAgainstOneWalk` (`PAINTAPP_LEAFBENCH=1`): a 5000² cel of 2,000
random strokes (4–24 pt, up to 600 pt long), `Frozen.draw` with tiles off and on alternated three times in one process.
**MEASURED, Debug, own iPad 9 simulator; 40 % → 21 % idle (tile by tile) and 29 % → 16 % idle (row runs).**

| draw | tiles off | tile by tile | tile rows as runs |
|---|---|---|---|
| whole canvas, cold | 2.8–3.2 s | 12.2–16.8 s (400 tile walks) | 2.5–3.6 s (plain walk: no tile held) |
| two bands, cold | — | — | 7.0–8.1 s against 2.9–4.8 s off |
| sixteen bands, cold | 21.5–28.3 s (no footprints) / 3.6–11.6 s (footprints) | 13.3–14.4 s | 6.2–13.3 s |
| sixteen bands, the same revision again | 20.6–36.7 s / 3.9–7.1 s | **0.58–1.12 s** | 0.57 s, then 12.6–13.3 s (tiles not held) |

- **Why a cold tile walk costs 4–5 walks:** each tile walks again every stroke that crosses it, with its raster clipped
  but its dabs placed in full; a 600 pt stroke crosses about nine tiles. Debug overstates the Swift geometry, so Release
  is INFERRED lower, not measured (the Release A/B was held for the Dec 7 undo regression).
- **Why not a tile row as one patch:** a 5000-wide patch is a picture-sized `MemoryBudget` ask. Under
  `BakeStripWalkLogicTests`' tight budget it was refused 32 times, and the refused bands fell back to the clipped walk
  (4,233 pixels within two steps); `testHideScenesBakeLandsEveryFrameAtTheFirstTry…` missed its 60 s drain.
- **Shipped rule:** a band reads tiles only when at least three quarters of its tiles are held (a shown cel's, cut from its
  picture by R3 — a copy, no walk); it walks the rest one tile at a time. A cold band is the plain walk it was on main:
  `BAKESTRIPBANDS` reads 6,831 of 230,400 pixels within two steps, as on main. Walking tiles cold is V6's, with the dab
  walk clipped to the tile.
- **Exactness, MEASURED (swiftc probe on the Mac):** a radial-gradient dab or a path fill cut by the clip or the bitmap edge
  differs by up to two channel steps from the same one drawn whole, so a walked tile's patch is widened by the largest dab
  touching it and by the whole box of a fill touching it; the tile walk is then byte-identical
  (`testATileWalkIsTheWholeWalkByteForByte`).

### 46.1 Release A/B on the timed sweep (2026-12-09)

`HideSceneUITests` (every one-tap stack edit) and `ToolLatencyUITests` (every tool) on `ToolSceneSeed`'s Test1-shaped scene,
plus FILLBENCH and `LongEditSessionMemoryUITests`. Own iPad 9 simulator, Release, `ONLY_ACTIVE_ARCH=YES`, each run under
`SIMLOCK_TIMING=1` (the Mac to itself). Interleaved main (52315f02) / V3 / V5 / main / V3 / V5. Idle % at each run's
start → end: main 87 → 70, 75 → 44; V3 74 → 89, 92 → 70; V5 55 → 72, 73 → 93 (V5 in §47). **MEASURED**, total s (touch to the right picture, settled
excluded). Two-pair rule as `tools/ship-gate.sh` (slower only when both pairs differ by more than the larger spread and 0.25 s).

| edit | main r1 / r2 | V3 r1 / r2 |
|---|---|---|
| hide-grade | 3.68 / 3.48 | **1.19 / 1.20** |
| effect-off | 4.25 / 4.22 | **0.27 / 0.25** |
| reorder | 3.63 / 5.49 | **0.60 / 0.89** |
| hide-layer | 0.88 / 1.16 | 0.86 / 1.18 |
| opacity-down | 0.56 / 0.56 | 0.55 / 0.89 (one pair only) |
| every other HIDESCENE edit (11) and every TOOLSCENE step (30) | 0.24–2.69 | within ±0.05 s of main, or faster (eraser-cut 2.41/2.18 → 2.23/2.24, liquify-drag 1.27/1.15 → 1.12/1.16) |

- **No step slower, no wrong picture** on either side. The three wins are the shown cels' pictures coming back from their
  tiles (R3's cut) instead of a walk when the stack edit invalidates the composite.
- `LongEditSessionMemoryUITests`: both tests green on both sides; the budget's held bytes end at 35 MiB and peak at 977 MiB
  on both. Evictions 233 → 470 / 441: V3's tiles written out by R3 are budget evictions, not memory held.
- **FILLBENCH** (tap to the fill's first render, 5000²): one sample a run read 1.35/1.42 s main against 1.62/1.65 s V3,
  so it was re-run with five samples a run, interleaved main/V3/V5 twice (idle at start 85, 6, 70, 92, 87, 94 %; V3 r1 began loaded and still read lower than main r1):
  medians main **1.74 / 1.36 s**, V3 **1.47 / 1.37 s**, V5 1.41 / 1.40 s. No difference; the single samples were noise.

## 47. Tiled raster cels — Release A/B and the memory rule (VIEWPORT_RENDER V5, 2026-12-09)

Same runs as §46.1 (V5 is stacked on V3; main 52315f02), plus `RasterLandingBench` (a 5000² painted cel, 12 short strokes
landed through `StrokeScratch.commit`, median of 11; the bench file grafted onto main's tree). **MEASURED**, own iPad 9
simulator, Release, timed runs; idle at start → end: main 87 → 70, 75 → 44; V5 55 → 72, 73 → 93.

- **Timed sweep:** every HIDESCENE edit and TOOLSCENE step equals V3's (§46.1) within ±0.05 s — no step slower than main by
  the two-pair rule, no wrong picture. FILLBENCH (five samples a run) medians 1.41 / 1.40 s against main 1.74 / 1.36 s.
- **`LongEditSessionMemoryUITests`** green; held 35 MiB at the end, peak 977 MiB, as main.
- **A raster stroke's landing is slower: median 2.70 / 2.70 ms against main 2.35 / 2.21 ms (p90 3.25 / 2.98 against
  2.84 / 2.56)** — +0.35 / +0.49 ms, beyond both sides' spread. Where it goes (CODE, not profiled): `write(in:)` settles the
  cel's grid twice (before and after the draw); each settle copies every replaced cell whole into the store (256 KiB a
  cell, then classified for one colour) where main copied only the stroke's dirty rect, and re-homes **every** tile of the
  grid to the new picture (`versionWithTiles`: 400 tiles at 5000², 4,096 at 16k — work that grows with the canvas).
  Unseen at 60 Hz (a frame is 16.7 ms), but slower than main: see VIEWPORT_RENDER "V5 as built", **Left**.
- **The memory rule (owner, Dec 9), MEASURED by `RasterTilesLogicTests.testTileBytesInMemoryStayFlatAsTheCanvasAndTheStrokeCountGrow`:**
  the tiles a raster cel holds in memory are the same at 1024², 2048² and 4096² and with 8 or 16 strokes (the newest five
  steps' tiles; the rest written out). Mutants: a spill that keeps the tiles grows 2 → 4 MiB with the stroke count; a
  settle that stores every cell grows 4 → 67 MiB with the canvas — both red. Pixel bytes per cel stay one picture
  whatever the stroke count. **Still canvas-sized:** the cel's working picture itself (the hybrid: one contiguous buffer
  a resident version) — MEMORY_AUDIT row 1, V4/V7's.

### 47.1. A raster landing with the old picture released (2026-12-19)

**MEASURED** on the iPad 9 simulator. The Dec 9 Release probes put the pass over a cel's tiles at
0.04 ms per landing at 5000², 0.12 ms at 8192². Storing six replaced cells cost about 1.1 ms at 5000².
A cel now moves one shared home to the new picture. Each replaced tile is checked in place, storing
just a colour for a flat tile and copying the pixels once otherwise. Memory is charged on the lift.
Only settling the budget runs later, without keeping any reference to the old picture.

**Why the copies have to finish before the home moves.** On Dec 19, with the copies themselves
queued (39ab9ec2), the §47 bench landed in 1.70 / 1.65 ms against 2.14 / 2.02 on 97e9c266, but
charged buffers peaked at 401,415,552 bytes against 302,933,312. A queued copy still owned the old
100 MB picture. Draining the queue at the next edit (8965d2ad) missed a copy already running.
Five of five overlapping runs still peaked at 401 MB. A separate paired landing check after detaching
the cells (a351bef9) measured 2.15 / 1.94 ms against 2.18 / 2.30, peak 301,415,552 bytes both times.

**MEASURED** by `RasterTilesLogicTests` at 1024², with the displayed version held, three edits and
three Undo operations. One picture costs 4 MiB. At a 20 MiB budget the first build peaked at two
pictures with immediate writes and three with delayed writes. At 16 MiB the delayed run refused a
valid edit. With the fix all four cases finish, peak at two pictures and keep only one between edits.

**Disk pressure.** Two spills used 2,080 bytes under a 1,500-byte cap, and a stroke's Undo used
1,202 bytes at a zero-byte cap. The store now counts writes in flight, keeps unwritable pixels in
memory and refuses new raster edits until the write can finish or the blocked tile is released.
The cold UI test sees six strokes, a notice and a clear patch where the seventh would have landed.
Logic tests exercise Save preparation, Undo, Redo and a successful edit once space returns.

**Final paired Release sweep, MEASURED.** Same simulator, timing lock and 5000² scenes as §47.
Interleaved 97e9c266 (with the identical landing bench added), 57319d61, then both again.
The V5 build stamp includes a documentation commit over a351bef9. CPU idle percentages at start
and end were 77 → 68, 76 → 85, 81 → 74 and 85 → 81. The host reported five minutes of memory
pressure at 07:23 during the first V5 tool sweep. Swap stayed at 571 MB and pressure cleared.
The figures include that run. These measurements compare the two simulator builds only.

| Measurement | Base, runs 1 / 2 | V5, runs 1 / 2 |
|---|---:|---:|
| Landing median (ms) | 2.23 / 1.96 | 2.06 / 1.98 |
| Landing p90 (ms) | 2.54 / 2.23 | 2.43 / 2.36 |
| Peak raster buffers (bytes, both runs) | 302,933,312 | 301,415,552 |
| Pixel buffers after landing (bytes, both runs) | 200,000,000 | 200,000,000 |
| LONGEDIT peak (MiB) | 977 / 977 | 977 / 977 |
| FILLBENCH median of five (s) | 1.395 / 1.318 | 1.378 / 1.376 |
| Eraser cut (s) | 2.19 / 2.18 | 2.21 / 2.43 |
| Show layer (s) | 0.25 / 0.27 | 0.24 / 0.39 |
| Opacity down (s) | 0.56 / 0.91 | 0.57 / 0.25 |
| Reorder (s) | 0.90 / 0.91 | 0.89 / 0.59 |

All 46 steps per run showed the expected picture. None was slower by §46.1's two-pair rule.
The other 42 steps were within 0.06 s in each pair. The landing regression from §47 did
not repeat. The bench times `StrokeScratch.commit` over the scratch window, with the source
and displayed picture held. In the app `land` clips to the actual damage. The smaller paired
memory test above holds the displayed version alone. V5 still needs a contiguous working picture.

## 48. Exact viewport reads and first-pass pictures — TODO 32 V0 (2026-12-19)

**MEASURED, Release, iPad 9 simulator on the Mac**, iOS 26.5, commit `7d281312`.
`ViewportBench`, four methods, four passed. After a Release build for testing, run
`-only-testing:PaintSoftwareUITests/ViewportBench` serially under the timing lock with
`TEST_RUNNER_PAINTAPP_VIEWPORT=1`. CPU idle 61% before and 79% after. Memory free 57% and 60%,
swap unchanged at 739 MiB. Times below are ms, nearest-rank percentiles. Inputs are synthetic.
File bytes include the tile headers, exclude filesystem allocation overhead. The store discards decoded
tile payloads between reads. The operating system may cache the files. These timings cannot qualify
a physical iPad, camera gestures, a touch deadline or an install. The older device results in §10
cover a different whole-frame codec path.

### 48.1 Zooming out to the same 2160×1620 pixels

Four copies of §10's 2048² cel drawing on transparency at different positions on a 16383² board.
`TileStore.putOnDisk` and `DirectoryTileFiles`, 256² tiles. `TilePyramid.reduce` builds exact parents.
Each empty or solid tile costs a directory entry and zero file reads. MEASURED per level:

| Level | Side | Tiles | Empty | Solid | Files | Bytes |
|---|---:|---:|---:|---:|---:|---:|
| 0 | 16383 | 4096 | 3840 | 12 | 244 | 1,053,216 |
| 1 | 8192 | 1024 | 924 | 0 | 100 | 496,040 |
| 2 | 4096 | 256 | 220 | 0 | 36 | 234,340 |
| 3, fit | 2048 | 64 | 48 | 0 | 16 | 107,812 |
| 4, edge cover | 1024 | 16 | 0 | 0 | 16 | 59,228 |

Six interleaved pairs, including assembly and the real `BakedFrameWindow.draw` into a 1080×810 pt
surface at 2×. Rebuilding the fit image from level 0 read 244 files each time, median 59.229.
Reading the stored fit level read 16, median 7.855. **All six finished surfaces were byte-identical.**
Only nonempty subtrees need reducing. A first pass sampling one pixel per 8×8 block still touches
every varying level-0 tile, so the current independent LZ4 files still require 244 decodes (INFERRED).
The bench measures time to the exact surface, with the approximate first passes evaluated separately below.

**INFERRED from measured bytes.** Keeping all levels costs 1,950,636 bytes, **85% extra** on this
sparse board. The usual one-third estimate concerns uncompressed pixels. Keeping just fit and cover in
addition to level 0 would add 167,040 bytes (16%). Prefer those exact levels and admit intervening levels
by use under the same disk limit. The fit region is 16 MiB raw and the cover 4 MiB. Neither route built a
1 GiB level-0 bitmap. They use temporary buffers and a 13.35 MiB window too. This is no process peak claim.

### 48.2 Screen of tiles

MEASURED on §10's fixtures at 2304×1792, a 9×7 grid covering a screen. Codec times are per varying
tile, one sample each. Screen reads include store lookup, file read, decode and budget settlement,
25 passes per fixture. The zero-byte test budget forces an eviction between passes. Each pass
verified its actual file-read count.

| Content | Files / cells | Bytes read | Encode p50 / p95 | Decode p50 / p95 | Screen p50 / p95 |
|---|---:|---:|---:|---:|---:|
| Cel | 60 / 63 | 274,481 | 0.048 / 0.069 | 0.037 / 0.085 | 6.184 / 6.620 |
| Painted | 63 / 63 | 10,967,865 | 0.562 / 0.650 | 0.213 / 0.256 | 18.582 / 19.471 |

Eight interleaved pairs with the painted picture already decoded. A fractional pan and scale showed
**identical bytes across every seam** for a whole image (median 2.593) and the same tiles assembled
into a contiguous buffer then resampled once (5.438). The bench includes making an image of that
buffer. Reuse an existing image or assembled region while it covers the window. Measure the cost of
copies before changing the presentation. Existing v2 bake files have 512² tiles and need their own
partial-read checks.

### 48.3 Ink and effects at one eighth

MEASURED on 2048² sources. Each 256² picture was compared against three successive exact box halves.
One sample takes pixel (4, 4) of every 8×8 block. Direct rendering walks the same 80 vector strokes
at ⅛ resolution, or applies the CPU reference effect to the exact reduced §10 cel picture. Noise is
monochrome at 0.08. Halftone is four-level Posterize at full screen strength. Each count is pixels
with **any** premultiplied channel over 2/255 difference, out of 65,536.

| Content | One sample over 2 | Maximum | Direct over 2 | Maximum |
|---|---:|---:|---:|---:|
| Ink | 19,142 | 194 | 17,606 | 110 |
| Noise | 58,801 | 140 | 58,535 | 25 |
| Halftone | 65,518 | 159 | 65,516 | 86 |

The test's **Viewport first passes** attachment shows broken fine lines under single sampling,
heavier edges under direct drawing, and a visible change in grain and dots in both. These fail
the owner's appearance condition (VIEWPORT_RENDER §6 Q3). Keep existing controls and use the last
complete view with an exact reduced cover for newly revealed edges.

### 48.4 Repairing missing vector tiles

MEASURED on 80 long strokes, widths 1–20, 1024². One whole `Frozen.draw` stamped **47,523 dabs**.
Four repairs with a different quarter of the 16 cells missing each time stamped **428,030 dabs**
in total. Every repaired picture of the first set matched the whole picture at all 1,048,576 pixels.
Four rounds reproduced the counts, median whole 189.085 and four repairs combined 789.305. The latter
includes four assemblies and reads of the held tiles. It is not a cold tile-walk timing. Today's reader
falls back to the whole walk when more than a quarter is missing. Keep that rule pending a clipped
dab walk. §46 gives the separate earlier 5000² cold measurement.

**Remaining verification.** Rerun the same bench on hardware for the 256² codec and screen-read
percentiles before setting an iPad read budget. Test actual artwork coverage separately when
available. This bench changes no product path and proves neither the 100 ms stack-edit target
nor the memory needed to edit a full 16k canvas.
