# SCHEDULER_DESIGN — the scheduler and the memory manager, one page

Status: **S1, S2, S3a, S3b, S4 and S5 built (2026-11-25/29) — see "as built" under §6; S6–S9 designed, not built.** [SCHEDULER.md](SCHEDULER.md) is the rules;
this page is what gets built, in what order, and how each step is proved. It answers TODO.md queue items
5, 6 and 9 (a)–(f). Figures are labelled MEASURED (with where), CODE (read off the source) or ESTIMATE.
The iPad 9 is the **minimum machine** (A13: 2 fast + 4 efficient cores, 3 GB, app limit 1,850 MiB); its
figures are floors and fixtures, never constants. "Picture" = canvas-sized bitmap, 95 MiB at 5000².

## 0. What the code says about the owner's complaints

| Symptom | Cause (CODE unless marked) |
|---|---|
| A step takes ~400 ms | **The step's own decode is held back by the touch that asked for it.** `FrameBaker.image(for:)` misses while flipping and calls `kick()`; `nextWork()` refuses while `InteractionGate.isClosed` — the finger down, plus 0.25 s — and looks again 0.25 s later. So 250–500 ms before the decode even starts. Two more: the top-up (`fillRingAhead`) runs only when **no frame in the scene is dirty**, so during a bake it waits for the whole scene; and the ring is `.cache` while stopped, so a bake's `waitForRoom(2 frames)` empties it. If the top-up has not landed by `frameStepSettleSeconds` (0.5 s), the read decodes **on main** (rule 2). The constants bracket his 400 ms; M1 (§9) confirms it on the trace. |
| "One step 2.2–2.4 s" (gate) | Not the step: 0.5 s settle + five layer renders **one after another** on `DeferredVectorRender.queue` (5 × 350–640 ms). The right frame can be up long before; the gate's probe times the settled state. |
| Layers arrive staggered, look different | Five hosts render and draw their windows through five independent `LatestWins`, each landing in its own main turn. The bake covers them only while the canvas is `.disengaged` **and** the baker can give the picture then; a refused or evicted read returns `bakedFramePicture`, which may be nil — then there is no cover. |
| Late edges on zoom-out | `CanvasPictureView`/`BakedFrameWindow` hold only the window's pixels; nothing lies under them. |
| Bake: seconds a frame | (1) 2-frame wait for room while the hosts' renders hold theirs; (2) a bake **refused part-way throws its walks away** (`.deferred`); (3) walks of the same cel repeat per frame because leaf memos are `.cache` and go first; (4) one frame at a time, three leaves at a time, whatever the cores. |
| Frames far from the playhead are orange again | `FrameBakeStore.defaultByteCeiling` is 512 MiB; Test1's files are ~25 MB, so **about 20 frames fit**. A real scene can never be fully baked. And the bake folder is emptied at every launch (RENDER.md §2.11), because the key is built from in-memory counters. |
| An Undo can wait on a bake | `VectorCanvas.rasterizeLock` was held through a whole walk; R1's repair of a cel queued behind R3's walk of it (up to 640 ms). **Fixed in S3b**: an answer pre-empts the walk in flight. |

## 1. Map — every heavy producer today

Cancel: **W** = waiting request only (`LatestWins`), **G** = pauses at gate checkpoints, **—** = runs to the end.

| Work | file:symbol | Queue, QoS | Size at 5000² | Class | Cancel | On main |
|---|---|---|---|---|---|---|
| Frame bake | `FrameBaker.nextWork` | own serial, utility | 2 pictures + leaves | R3 | W G | O(layers) mint ×2 |
| Baked-frame read | `FrameBaker.image(for:)`, `fillRingAhead` | **same queue as the bake** | 95 MiB | R1 | W | sync decode after settle |
| Baked frame on screen | `CanvasView.showBakedFrame` | own serial, userInit. | window | R0 feed | W | `presentFirst` draws on main |
| Layer picture | `StrokeCanvasView.startVectorRender` | `DeferredVectorRender.queue`, serial, userInit. | 1–2 pictures | R1 | superseded only before it starts | landing |
| Layer/onion window draw | `CanvasPictureView` | concurrent, userInit. | window | R0 feed | W | — |
| Live ink, live eraser | `StrokeScratch.renderQueue` | serial | window | R0/R1 | W | `settleCelContent()` renders; live dab stamping |
| Sandwich halves, eyedropper | `CanvasView.sandwichQueue` | serial, userInit. | 2–3 pictures | R2 | W | O(layers) mint |
| Onion skin | `CanvasView.onionQueue` | serial | reduced | R2 | W | — |
| Thumbnails | `thumbnailRegenQueue`, `thumbnailBackfillQueue` | utility | 1 picture flatten | R2 | task only | install |
| Fill | `CanvasManager.fillQueue` + `MetalFillEngine` | serial, **userInteractive** | up to picture + reference | R1 | W | `fillQueue.sync {}` (`+Fill:243`); GPU waits ×5 |
| Move lift | `CanvasView` → `renderIsolated` | **main** | ≤ 1 picture | R1 | — | the render itself |
| Liquify | `CanvasManager.liquifyCommits` | serial, userInit. | window field | R1 | W | — |
| Shape / text / brush previews | `ShapeOverlayView`, `TextOverlayView`, `StrokeSettingsPanel` | 2 queues + a Task | small–window | R1 | W | landing |
| Canvas edits (flip, resize, pixels) | `prepareCanvasUpdate` | `canvasPixels`, userInit. | pictures | R1 | generation | landing |
| Value fill | `LayerFillView.fillDrawQueue` | serial | window | R2 | W | — |
| Undo picture | edit → `startVectorRender` repair | shares the layer queue | copy of the picture + damage | R1 | as layer picture | model edit |
| Stream | `ScreenStreamClient`, `H264StreamDecoder`, `onTopStreamQueue` | 3 queues, userInit. | 1080p + window | R2 | drops | ≤ 1 tick |
| Export | `FrameExportSession.workQueue` | serial, userInit. | 1–2 pictures | R3 | cancel flag | — |
| Save, checkpoint | `ProjectStore.saveQueue` | serial, userInit. | per cel PNG | R3 | — | `serializingPackageMutation` can `.sync` |
| Project load | `ProjectStore.loadQueue` | concurrent, userInit. | per cel | R1 (he waits) | — | install |
| Raster loads | `RasterSource` `DispatchGroup` waits | caller's | per cel | caller's | — | can wait |
| Recorder, crash ring | `ActionRecorder`, `UncleanExit` | utility | small | R3 | — | — |
| GPU compositor, effects, warp | `MetalCompositor`, `MetalEffects`, `ImageWarp` | caller waits (`waitUntilCompleted`) | strips | caller's | — | if caller is main |
| Fan-out | `PixelOps.parallelMap` (`concurrentPerform`, all cores) | caller's | n × job | caller's | — | — |

Nothing above sees the touch flag except the bake; nothing can be stopped mid-walk; no two know of each other.

## 2. Core

Four small files in `Engine/Scheduling/`, Swift standard library + Foundation value types only — no
UIKit, Dispatch, Metal or `ProcessInfo`. They compile for Android/Windows with a different executor.

```swift
enum JobClass: Int { case answer, soon, later }             // R1, R2, R3. R0 is the main thread and is never a job.
struct JobKey: Hashable { let owner: String; let subject: AnyHashable }   // the latest-wins identity
final class CancelToken: Sendable { func cancel(); var isCancelled: Bool }
struct Need { var bytes: Int                                // the PEAK, granted whole before start
              var tileBytes = 0, maxTiles = 1               // bytes per extra parallel tile
              var gpu = false, disk = false }
struct Job<R> { key, jobClass, name, need, deadline: Duration?, visible: Bool
                work: (JobContext) throws -> R, land: @MainActor (R) -> Void }
struct JobContext { let token: CancelToken
    func checkpoint() throws                                // cancelled → throws; must pause → parks here
    func tiles<T>(_ n: Int, _ body: (Int, inout Workspace) throws -> T) throws -> [T]
    func workspace(_ bytes: Int) -> Workspace               // drawn from the job's own grant, never the pool
    func promote(to: JobClass) }                            // a waited-for R2 becomes R1
final class Scheduler { func submit(_:) -> JobHandle; func cancel(key:); func touches(_ count: Int)
                        func request(key:, mint: @MainActor () -> Job?) }  // LatestWins' contract, kept
protocol Executor { func start(_ lane: Lane, _ body: @escaping () -> Void); func main(_ body: …); var now: Instant { get } }
protocol Machine  { var fastCores: Int; var efficientCores: Int; var hasGPU: Bool; var appLimitBytes: Int
                    var availableBytes: Int?; var freeDiskBytes: Int; var heat: Heat; var refreshHz: Double }
```

- **One seam.** `Platform/AppleExecutor.swift` is the only file that may spell `DispatchQueue(`,
  `concurrentPerform` or `Thread`; `Platform/AppleMachine.swift` the only one reading `sysctl`
  (`hw.perflevel0/1.physicalcpu`), `os_proc_available_memory`, `thermalState`, disk space. A lint
  (`tools/check-scheduling-seam.py`) starts with today's list as its allowlist and only shrinks.
- **Lanes and cores** (P fast, E efficient, read from `Machine`; one fast core is never given away while a
  touch is down — it is the pencil's, the main thread's and the window server's):
  | state | R1 | R2 | R3 |
  |---|---|---|---|
  | touch down, or < 250 ms after | up to max(1, P−1) fast + ⌈E/2⌉ efficient tiles | 1 worker, `visible` jobs only | parked at checkpoint |
  | idle, R1 running | same | 1 | 1 efficient |
  | idle, no R1 | — | 2 | all but one core, as tiles |
  | hot (thermal serious) or low power | same | 1 | 1 efficient |
  Minimum machine: R1 = 1 fast + 2 efficient tiles; an idle bake = 1 fast + 4 efficient. One R1 *job* runs at a
  time, fanned out; a second, different-key R1 job waits only for a tile slot. Tiles are claimed one at a
  time, so efficient cores simply claim fewer; no static split to balance.
- **QoS mapping** (Apple): R1 `.userInitiated`, R2 `.utility`, R3 `.utility` idle / `.background` while a touch is
  down or hot. `.userInteractive` belongs to main alone (fill loses it). The compute pools are ours, not
  Swift concurrency's cooperative pool, which blocking compute starves.
- **Parallelism = min(cores, memory)**: `tiles` takes as many workers as slots *and* `need.tileBytes` allow at
  admission. Today's `min(3, free/leaf)` in `streamFlatStack` and `parallelMap`'s all-cores are deleted into it.
- **GPU**: used for effects, fill, warp and any Metal composite, as now. A job marked `gpu` submits and returns its
  slot; the command buffer's completion resumes it (no core sits in `waitUntilCompleted`). One R1 and
  one later command buffer in flight; later work is cut into buffers ≤ 8 ms so a touch's draw is not queued behind
  it. Flat stacks stay on CPU: the bake's cost is the vector walk, not the blend (PERFORMANCE.md §11).
- **Cancel and checkpoints**: `checkpoint()` at least every 10 ms of fast-core work: between elements and every
  256 dabs in `VectorCanvas.walk`, between tiles elsewhere. R1 cancel is thus ≤ 10 ms; R3 park ≤ 50 ms on an E core.
- **No lock across a walk.** `rasterizeLock` goes: "two callers, one picture" becomes *same `JobKey`* — the second
  request joins the running job and promotes it. This ends R1-behind-R3 on one cel.
- **Deadlines**: R1 carries 100 ms. Missing it never blocks — it logs `late` with waiting/running split (rule 8)
  and the last complete picture stays. R2 past 500 ms is dropped if its key was re-requested.
- **Testing**: `VirtualExecutor` (manual clock, scripted durations per tile) drives every rule as a logic test on
  any core count — 1+0, 2+4, 4+4, 8 — and a 2,000-step random storm asserts: no R3 tile starts with a touch
  down; at most one landing per key per request; a cancelled job never lands; granted bytes ≤ budget always;
  every job eventually lands, is cancelled or is refused.

### 2.1 Presentation — the screen never mixes old and new (structural)

`CanvasPresenter` becomes the **only** owner of what the canvas shows: one `Presented` value, replaced whole.

```swift
enum Presented { case whole(Picture)                        // one flattened frame
                 case cut(below: Picture?, hosts: [HostPicture], above: Picture?) }  // LivePairCut, unchanged
```
A new value is *prepared* off main: each part draws its window into its own back surface. When **every** part is
ready and all carry one `(frame, revisions, window)` stamp, one main turn swaps all `layer.contents` in one
`CATransaction` and retires covered live ink in the same turn. A part that fails or is superseded drops the whole
set; the screen keeps what it has. Nothing else may set contents, so "mixed" has no code path. Replaces:
per-host landings, `isAwaitingFirstPicture`, `coverTheHostsWithTheBakeWhileTheyRender`, the held frame,
`frameStepSettleSeconds`, `presentFirst`'s draw on main. It is not the answer to the flicker when laying several
strokes: that was ink drawn twice inside one host (a held picture left up after its base landed, and the flat row's
under picture, now masked to the part of the canvas no host has drawn, which S5 keeps), found with `InkContinuityProbe` — TODO item 7.

## 3. Memory manager — `MemoryBudget` grown, not replaced

Kept: one number (0.48 of the app's limit, 888 MiB on the minimum machine), entries, grants, the device
valve, pressure trims. Added: what an entry declares, reservation, tiers, arbitration. Deleted at the end:
`Priority` as three hand-set levels, `waitForRoom`, `currentLane` in thread dictionaries, per-cache shares
(`frameRingShareDivisor`, `UndoBudget.physical/16`, `defaultByteCeiling`, `CompositorBudget.textureBudgetBytes`
as a *budget* — it stays as a strip height).

**What an entry declares (item 9 (a)) — mechanism central, policy per feature:**

```swift
struct EntryFacts { owner: Feature; key: ContentKey; bytes: Int
    comesBack: .rebuild(ms) | .disk(ms) | .never             // measured by the manager: last real cost, not a guess
    nextUse: .now | .soon(rank: Int) | .unlikely             // rank 0 = the next frame / adjacent layer
    standIns: [StandIn] }                                    // .half, .quarter, .merged(into: key)
protocol FeaturePolicy { var floorBytes: Int { get }         // what it may always keep
    func nextUse(of: ContentKey, _ view: ViewState) -> NextUse   // playhead, direction, active layer, window
    func accepts(_ s: StandIn, for: ContentKey) -> Bool
    func encode(_ key: ContentKey) -> Encoder?               // how it spills; nil = never spilled
    func restored(_ key: ContentKey, _ tier: Tier) }         // "your picture is back" — never "free yours now"
```
A feature answers questions; only the manager decides *when*. No feature frees, spills or loads on its own;
the manager deletes the bytes, so a hook that forgets cannot leak.

**Reservation (b) — real time first.** Two pots nothing else may take: **R0** = the on-screen window surfaces and
the live stroke's window (derived: ≤ 4 windows; 53 MiB at 2160×1620) and **R1** = one picture plus a
half-picture scratch (143 MiB at 5000², capped at 1/5 of the budget). R2/R3 and predictions draw only from
what is left. R0/R1 never read disk: what R1 may need next (the active layer, its neighbours' inputs, the shown
frame) is memory by policy, and an R1 job that finds it on disk does not wait — the last complete picture
stays and the load runs as a promoted R2 job (counted: `r1DiskWaits` must be 0).

**A job asks once.** `Need.bytes` is the peak; admission grants it whole or not at all; sub-allocations draw from
that grant (`workspace`), so nothing is refused half-way and **no job holding memory ever waits for more**.
R2/R3 that do not fit stay queued holding nothing and are re-tried when bytes are returned (an event, not a
0.05 s poll). **An R1 is never refused** (owner, Dec 2, TODO (13)): it evicts what it may and is granted the
rest past the budget — see "S4 as built".

**Tiers**: memory → **disk** (one `PictureStore`: tiled LZ4, 512×512 tiles, SHA-256 content key) → **rebuild**.
- *Evict* drops the bytes if a file or rebuild exists; *spill* (R3) writes first. Spill only when
  `rebuildMs > 2 × reloadMs` **and** it compressed below 60%. A vector layer (350–640 ms to walk on device,
  MEASURED; 25–115 ms to reload one-core, from PERFORMANCE §10.2 scaled ×1.49–5.96, ESTIMATE) always passes; a
  thumbnail never does. `.never` entries (raster undo) must spill before they may be evicted.
- *Disk limit (d)*: one number for bakes + spill + undo: `min(4 GiB, 10% of free disk)`, always leaving 2 GiB
  free (below that: no spill, bakes near the playhead only). Read at launch and when a write fails.
- *Write rate*: a token bucket at ¼ of the write speed measured on the first writes (floor 20 MiB/s), shared by
  bakes and spill. Writes are R3 and stop under a touch.
- Rebuildable files live in Caches; `.never` files in an excluded-from-backup session folder, emptied on close.

**Where the OS helps, and where it does not.** (Stated plainly; nothing here relies on the unsure ones.)
| Mechanism | Verdict |
|---|---|
| Untouched pages of a zeroed (`calloc`) buffer | **Helps.** `PixelOps.drawImage` already callocs and never clears: blank rows are never resident, so we *over*-charge sparse layers. M6 measures by how much; if ≥ 25%, charge the touched pages (`mincore`) after a render. |
| `mmap` of a clean file | Not in the footprint, so good for **compressed** files read by R2/R3 (the store's reads become mapped). **Not** for pixels R0/R1 touch: a page fault is a hidden disk wait, and 95 MiB uncompressed files would quadruple the writes. |
| Purgeable memory / `NSCache` | Not used: the system drops in its own order, invisible to our floors, and a purged picture is found at draw time — on the path that may not wait. |
| Memory compression | Not relied on. Whether a compressed page still counts in full against the app's jetsam limit is disputed in our own notes (PERFORMANCE.md, the residency item's unmeasured terms, says compressed size; XNU's ledger reads as full page size). It can only slow a touch that faults a page back in. |
| App killed at its own limit regardless of system free memory | The reason the manager exists: no OS mechanism trades one of our pictures for another. |

**Arbitration (c)** — one order, whenever room is needed:
1. Who is asking: R1 may evict `.soon`/`.unlikely`; R2 only `.unlikely` and `.soon` of a lower rank than itself;
   R3 only `.unlikely`. `.now` (on screen) is never evicted.
2. Before evicting, take an accepted stand-in (a half-size frame frees ¾ and still draws).
3. Victims by `nextUse`, then **cost to get back per byte freed, cheapest first**, then least recently used.
4. **Floors**: each feature keeps `floorBytes` against everyone but R1 (undo 8 MiB and its newest step; ring 1 half
   frame; stream 1 frame; thumbnails 4 MiB; layers 0 — they are `.now` or nothing). Floors sum to ≤ 10%.
5. **Anti-thrash**: a loaded entry stays ≥ 2 s unless R1 needs the bytes; evicted and wanted again within 2 s counts
   as a thrash and doubles that entry's stay (to 30 s); a file-backed entry is dropped, not re-written; a prediction
   never evicts another prediction of equal or better rank; predictions stop when thrashes > 2 in 10 s.

**Predictive loading** (R2, only from free room): stopped — frames ±1, then 2 more in the last step's direction,
then the adjacent layers' pictures; playing — the next second, half size at fit zoom; scrubbing — nothing but the
frame under the finger. A touch on the canvas cancels it.

### 3.1 Layouts

**Layer pictures.** Today 5 × 95 = 477 MiB on screen, growing with the layer count. New: `below` (everything under
the active layer, merged), the active layer, `above` (merged) — **≤ 286 MiB at any layer count** — using the existing
`SandwichRecipe`/`LivePairCut` composites for every document; the flat row of per-layer hosts is deleted. Where
something above blends or grades, the existing `.overHost` cut: one merged picture + active. A live stream or
float widens the middle run as `liveHostRun` says: one picture per layer in it. The other layers' own pictures are
`.soon` (the two neighbours) or on disk.

Pictures become **app-private and repaired in place**: since `d72eb69f` the render server only ever gets window
surfaces, so nothing outside holds a picture. An edit renders its damage into a damage-sized scratch, then copies it
in under the picture's short lock (≤ 2 ms) and stamps the revision. Reads mint a fresh `CGImage` wrapper each time, so
CoreGraphics cannot serve a stale copy; a bake reads in ≤ 10 ms bands and is cancelled if the revision moves.
This deletes the 95 MiB copy per landed edit and the copy per Undo. Not chosen: tiling the in-memory picture (seams
under fractional scaling; every reader rewritten) and copy-on-write pages (Apple-only; double-counted footprint risk).

| Event | What happens | Latency on the minimum machine (ESTIMATE) |
|---|---|---|
| Stroke lands | damage repaired in place; `below`/`above` untouched | one damage walk; ≤ 100 ms |
| Layer switch, neighbour | screen unchanged at once; R2 makes the new cut: `below ∪ old`, rest merged from memory | 0 visible; cut ≈ 60–120 ms |
| Layer switch, far | same, leaves loaded from disk (parallel) | 0 visible; cut ≈ 150–300 ms |
| Pen down before the cut is ready | ink draws at once over the last complete picture; swaps in at its true depth when the cut lands; the cut is promoted to R1 | ink 0; depth ≤ 300 ms |
| Undo/Redo on the active layer | the step's kept pixels are copied back (below); no walk | ≤ 50 ms + window draw |
| Undo elsewhere (other frame/layer) | model at once; whole picture held until the new set is complete | as a frame step / layer switch |
| Move, Liquify, lasso float | the active leaf + existing `aroundRuns` bands; hole repaired in place; extra ≤ 1 picture from the R1 pot | lift ≤ 100 ms off main |
| Pan / zoom | window redraw from resident pictures at display rate; half-size `whole` sits under the window | revealed edges 0 (soft), sharp ≤ 50 ms |
| Multi-layer group/transform edit | existing bands, made from leaves (disk or neighbours) | ≤ 300 ms, held picture until then |

**Baked frames.** File v2: the frame at full size **and** half size (box filter; quarter when the canvas exceeds
3× the window), each in 512-px tiles, each tile its own LZ4 block, index in the header. Display reads the
smallest level at least as fine as the screen, and only tiles the window needs. At fit zoom on 5000² that is the half
level: 24 MiB, not 95. So the ring keeps 8 frames in the bytes that hold 2 today. Half levels are kept for the whole
scene; full levels for the nearest the disk limit allows. (Not "rendering below the knob", RENDER §2.12: the
screen cannot show the difference at that zoom, and zooming in loads the full tiles.) `whole` at half size of the shown
frame stays `.now` — it is the picture under the window (§4, edges).

**Undo.** `UndoHistory` becomes a feature: its steps are entries. An edit's replaced pixels (its damage rectangle, LZ4) are
kept with the step, keyed before-revision → after-revision. For a **vector** layer this is a cache (a chain mismatch or
eviction falls back to the repair walk); for **raster** it *is* the step, priced by damage instead of 190.7 MB a step,
`.never`, spilled oldest first instead of dropped. The 192 MiB cap goes; depth is bounded by disk and the floor.
The unattributed ~250 MiB at Undo: **M2 before S3** (§9).

**Stream.** One decoded frame + two window surfaces, R2, fixed at connect and charged; no entry until measured (M7).
Queue depth 1, late frames dropped. Nothing else about it changes in these merges.

| Minimum machine, Test1 shape, idle | today (MEASURED 667) | design (ESTIMATE) |
|---|---|---|
| layer pictures | 477 | 286 |
| frame/halves/ring/other | ~190 | 72 (3 half frames) + M2's remainder |
| undo kept pixels | outside | 64 |
| R0 + R1 reserve | 0 | 196 |
| a bake's working set | +191 (two pictures) | +96 (§5) |
| **total of 888** | 858 + waits | **≈ 714** |

## 4. Frame step — tap to screen

Budgets are for the minimum machine; every line is a named span, and the counts are what the tests assert.

| # | Step | Where | Budget |
|---|---|---|---|
| 1 | tap → `currentFrame`, one editor pass | main | ≤ 4 ms canvas work (the SwiftUI pass itself is measured, M1) |
| 2 | `scheduler.request(key: .frame)` — R1, cancels the last one; not held by the touch flag, not behind the bake | — | 0 |
| 3a | **in memory** (±1 predicted): wrap | R1 | < 1 ms |
| 3b | **on disk**: read + decode the level's visible tiles, parallel | R1 | 10–30 ms half level at fit (dense, 3 tiles wide; ESTIMATE from §10.2: 19 ms per 2048² painted, one core) |
| 4 | draw into the back surface (one window) | R1 | 10–20 ms (M5) |
| 5 | swap `Presented.whole`, one transaction | main | < 1 ms, next vsync |
| | **tap → whole frame** | | **memory ≤ 50 ms, disk ≤ 85 ms** — firm R1 is 100 |
| 6 | still for 150 ms: R2 makes the cut; all parts ready → one swap | R2 | 0.2–0.6 s, **invisible** if M3 holds |

- **The whole frame at once.** Step 5 puts one flattened picture up; step 6 replaces it in one turn or not at all. The
  active layer is never shown ahead of the rest. M3 measures whole-vs-cut at the same window; if the
  difference exceeds 2/255 on more than 0.1% of pixels, the cut's parts are drawn from half levels too (+25%
  memory on three pictures), so both go through one filter.
- **Rapid stepping**: one key, so a newer step cancels the older read at the next tile (≤ 5 ms); no cuts, no predictions
  beyond ±1 while steps come < 150 ms apart; each tap still presents something if its read finished.
- **Unbaked**: the last complete picture stays; the frame jumps to the head as **R1** (not a bake: built for the screen,
  then handed to the bake writer so it is never built twice). 5 walks, 350–640 ms each, across tiles:
  ~0.8–1.5 s on the minimum machine (ESTIMATE). Above 100 ms — hence question Q1.
- **Pen down during 3–6**: `promote(.answer)` on the cut; ink as in §3.1.
- **Playing** uses the same path: reads are R1 one frame ahead of the clock; predictions fill a second ahead.
- **Edges**: the half-size `whole` is drawn in a canvas-placed layer under the window surfaces (24 MiB of pixels, one
  reduced IOSurface handed to the server: ≤ 1024² = 4 MiB). Pan and zoom move it in the same
  transaction as the canvas, so revealed areas are never blank.

## 5. Bake throughput

**Why it waits today**: `waitForRoom(2 × 95 MiB)` against 667 held leaves 221 of 888 — room for a bake only when no host
render is in flight (each holds 1–2 pictures), and a refusal part-way repeats the walks. **How it ends**: idle holds
fall to ~400–450; the bake asks for **bands**, not frames: 5000×1024 rows; each core needs a leaf band + destination
band + encode buffer ≈ 60 MiB, so 96 MiB runs one band always and more when free; nothing is granted part-way.

1. **Never walk a cel twice.** A walked leaf goes to `PictureStore` (keyed by content, not frame). The frame on screen
   costs no walk (its pictures are there). **Count: walks = distinct cel revisions, not frames × layers.**
2. **Reuse held runs.** Order bakes by cel, not only distance: frames that share a bottom or top run of layers reuse
   one merged picture. Backgrounds and holds then cost one merge a run, not one a frame. `BakeQueue`'s bands stay:
   playhead first, direction, outward; reordering happens only inside a band.
3. **Use every core**: tiles of one frame across cores while idle (1 fast + 4 efficient on the minimum machine);
   two frames at once only when memory allows both bands. Stops within 50 ms of a touch, keeping finished bands —
   **a pause or cancel no longer throws work away**.
4. **Pay once for the levels**: half/quarter are box-filtered from each band as it leaves the composite.
5. **Keep more**: the disk limit (§3) holds half levels for a whole scene; see Q2 for keeping them between launches.

Expected, Test1 shape, minimum machine (ESTIMATE): frame with no new cel ≈ 0.15–0.3 s; frame of five new cels
≈ 0.8–1.3 s (walk-bound: 1.75–3.2 core-seconds over ~3 effective cores); simulator counts are the gate.
**The floor is the vector walk.** If M4 shows placed images dominate it, cache their window-scaled decode; if dabs do,
GPU stamping is a separate future project, not promised here.

## 6. Migration — small merges, each shippable and gated

Every merge: the fast tier Debug + Release, its own cold-start XCUITest on the artist's path, `tools/playcheck.sh`
GREEN (app ≤ 1,165 MiB, `backboardd` ≤ 450 MiB) and the counts below printed by the gate's trace. Simulator times
are compared **before vs after on the same simulator**, never against device figures. "Delete" is whole: code,
tests of the old path, doc text.

| # | Merge | Touches | Deletes | Proof (artist's path) | Gate numbers | Size, model, risk |
|---|---|---|---|---|---|---|
| **S1** | **Frame steps: core + R1 frame reads + presenter** | new `Engine/Scheduling/*`, `Platform/Apple*`; `FrameBaker` (read path), `DecodedFrameRing`, `CanvasView` baked-frame + sandwich presentation, `CanvasPictureView`, `ModifierHoldHost`, `CanvasManager` step | `InteractionGate` (becomes the scheduler's touch flag), `frameStepSettleSeconds` + `frameStepIsSettling` (→ "steps stopped 150 ms"), the main-thread decode in `image(for:)`, `fillRingAhead`'s place behind the bake, `coverTheHostsWithTheBakeWhileTheyRender`, `bakedFrameCoveringTheHosts`, `isAwaitingFirstPicture`, held-frame surface, `presentFirst`'s main draw | `FrameStepUITests` from a new document: two layers × three frames drawn, baked; step ±1 ×12 quickly then slowly; screen probe each step | `storeDecode` on main **0**; step reads held by touch **0**; presented sets per settled step **≤ 2** (whole, cut); frames with mixed rows **0**; gate "one step to a whole frame" from 2.23–2.38 s to **≤ 0.3 s** (probe moves to the app's `presented:` census field, ms) | ~1,300 lines; **Opus**; medium: presentation ordering vs live-ink retirement |
| **S2** | Bake file v2 (tiles + levels), window reads, picture under the window, disk limit | `FrameBakeStore`, `DecodedFrameRing`, `BakedFrameWindow`, `FrameExportSession` reads full level, `AppleMachine` disk | v1 format (bump `formatVersion`, Caches only — no repair needed), `frameRingByteBudget`'s ~4900² cliff, `frameRingShareDivisor`, `defaultByteCeiling` | `ZoomEdgesUITests`: zoom in, pinch out, probe the revealed edge in the first frame; export round trip | revealed-edge blank frames **0**; ring frames held at 5000² **≥ 6** (was 2); decoded bytes per step at fit **≤ 25 MiB** (was 95) | ~800; **Sonnet** with this page; low |
| **S3a** | R1 queues onto the scheduler | `DeferredVectorRender`, `StrokeScratch`, `prepareCanvasUpdate`, Liquify, fill (`fillQueue`, its `.sync`), text/shape previews | 6 `DispatchQueue`s, `fillQueue.sync {}`, `Pacing` (its reason — a server copy per landing — ended with `d72eb69f`; re-measure the undo storm's window draws first) | existing stroke/fill/Liquify UI tests + an Undo storm | R1 `late` **0** on the gate; main spans unchanged or lower | ~700; **Sonnet**; low |
| **S3b** | In-place repair, kept undo pixels, cancellable walks, no lock across a walk | `VectorCanvas` render/walk, `StrokeCanvasView` landing, `UndoHistory`, raster undo | `rasterizeLock`; the copy per landed edit and per Undo; `renderIsolated` on main (Move lift) | `UndoLatencyUITests`: cold start, five strokes, Undo ×5 fast then Redo ×5, probe each | Undo phase peak **≤ the other phases' + 20 MiB** (was +90); per-Undo picture copies **0**; walks per Undo **0** while kept pixels hold; R1 waits behind R3 **0** | ~1,200; **Opus**; high — needs **M2** first |
| **S4** | Memory manager (stage 3b) | `MemoryBudget` → facts, policies, reservation, arbitration, `PictureStore` spill on S2's codec, predictions; features: layer memos, flatten memo, ring, `RasterResidency`, undo | `Priority`, `waitForRoom`, `currentLane`/`withLane`, `UndoBudget` cap, per-cache shares | `LayerSwitchUITests`: 5 layers, switch far and near, draw at once; logic storms on `VirtualExecutor` | `r1DiskWaits` **0**; spill/load spans on main **0**; thrash events **0** on the playcheck; hit rates printed per feature | ~1,400; **Opus**; medium |
| **S5** | Two merged pictures, always | `CanvasView` presentation, `RenderRequest.sandwichEngagesOnCanvas`, layer hosts | the flat row (each layer drawing itself at rest), `.shown` per-host pins, `liveHostsBesidesTheActive` special cases that the cut covers | 8-layer fixture: enter, draw on layer 2 then 7, Undo, Move | idle layer pictures **≤ 3** at any layer count; app idle peak with **8** layers ≤ the 5-layer peak + 10 MiB | ~1,000; **Opus**; high (every live path) |
| **S6** | Bake throughput | `FrameBaker`, `StripedComposite`, `BakeQueue` (order within bands), `PixelOps.parallelMap` → `tiles` | `waitForRoom` in the bake, `Outcome.deferred`'s discard, `min(3, …)` batch | playcheck's bake phase | walks **=** distinct cel revisions; bake deferrals **0**; scene bake ≥ **2×** faster than S5 on the same simulator | ~800; **Opus** for bands, **Sonnet** for reuse; medium |
| **S7** | R2/R3 guests | thumbnails, onion, sandwich, value fill, eyedropper, export, save, load, recorder, crash ring | their queues; `serializingPackageMutation`'s `.sync` from main; seam lint allowlist → **empty** | existing UI tests of each + a save during a stroke | seam lint **0 exceptions**; unattributed main time **0** | 3 × ~500; **Sonnet**; low |
| **S8** | Stream as a guest | after **M7** | its 3 queues | `StreamLive*` suites, stream on vs off | stroke spans with stream on within 5% of off | ~400; **Sonnet**; low |
| **S9** | Rule 9 on the device | `DeviceStressUITests` burst + trace assertions | — | device burst when the iPad is already unlocked | max main pass, R1 p95 ≤ 100 ms, the counts above | ~300; **Sonnet** |

S1 ships the owner's most visible fix on its own; S2 makes the step cheap at any zoom. S3b waits for M2; S5 waits for S4.

### S1 as built (2026-11-25)

**M1, the cause as measured** (iPad 9 simulator, Test1 shape, `FrameStepUITests` on the old code, app clock via
`step:` / `FrameStepCensus`): the step's decode began **267–268 ms after every slow step** — the touch flag's
250 ms settle plus a frame, §0's cause exactly — and the whole frame was up at **324–347 ms**; **8 main-thread
decodes in 8 steps**. The owner's recording of a ruler scrub on a baked 2048×1024 scene read **0 ring hits in
110 flips**: with a pencil down the whole scrub, every read waited. After S1, same simulator and test: **39–94 ms**
at 5000², **18–27 ms** on the 2048×1024 scene (one or two display frames), 0 main-thread decodes, 0 mixed
samples. The playcheck's screen probe still reads ~2.2 s: it polls through `XCTNSPredicateExpectation` (about a
second) and element screenshots, so it timed the probe; the gate now prints the app clock beside it.

**Built:** `Engine/Scheduling/` (`JobClass`, `JobKey`, `CancelToken`, `Job`, `JobContext.checkpoint`, `TouchFlag`,
`Executor`, `Machine`, `LanePolicy`, `Scheduler`) and `Platform/AppleExecutor.swift`, `AppleMachine.swift`;
`tools/check-scheduling-seam.py` with today's 18-file allowlist. Not yet: `Need`/admission (S4), `tiles` and
`workspace` (S6), `promote` and `request(key:mint:)` (S3a) — each lands with its first user. On it in S1: the
frame read (R1, `FrameBaker.requestRead`, never held by the touch, never on main; a ring-refused answer is kept
beside the ring) and the ring top-up (R2, `FrameBaker.topUpRing`, its own lane; stopped it also holds the frame
behind the playhead). The bake stays on its own worker until S6 and parks on the scheduler's touch flag.

**Presenter, as built:** not §2.1's `Presented` enum — the hosts still draw themselves — but its rule.
`CanvasPresenter` holds; each host's `WindowSurfaceView` parks its finished draw instead of swapping; a set goes up
in one `CATransaction` when complete (`CanvasView.Coordinator.settlePresentation`: the bake shows this frame, or
every visible host is ready, then the bake comes down with them). A step holds; the hosts taking over from the
bake hold; a stroke releases at once. Deleted: `InteractionGate`, `coverTheHostsWithTheBakeWhileTheyRender`,
`bakedFrameCoveringTheHosts`, `isAwaitingFirstPicture`, the canvas's `presentFirst` draw, the main-thread decode in
`image(for:)`, `fillRingAhead` behind the bake. `frameStepSettleSeconds` stays, at **0.15 s** (was 0.5): it now
only spares a burst renders nobody sees. Not replaced in S1: the held frame of a slider hold (TODO (179)),
`ShapeOverlayView`'s own `presentFirst`.

### S3a as built (2026-11-25)

**What moved onto the scheduler** (all R1, `.userInitiated`): the layer picture (`StrokeCanvasView.vectorRenders`) and
the held-edit and derivation surfaces' draws, `StrokeScratch`'s window picture, `prepareCanvasUpdate`, Liquify's
picture, the fill lane (`CanvasManager.fillWork`; the gesture's renders are a latest-wins lane of it), and the shape
and text previews. **Deleted:** `DeferredVectorRender.queue`, `StrokeScratch.renderQueue`, the `canvasPixels` and
`liquify` queues, `fillQueue`, `ShapeOverlayView.previewQueue`, `TextOverlayView.glyphQueue` (seven, not six), and
`DeferredVectorRender.Pacing` with its host timer. The seam lint's allowlist shrank by five files (18 → 13).

**Added to the core, each with its first user:** `Job.group` (jobs of one group run one at a time, in order — what a
shared serial queue gave: the fill session's state, two canvas-sized pictures never held at once; S4's admission by
bytes replaces it); `LatestWins(scheduler:key:…)` — §2's `request(key:mint:)`, kept as `LatestWins` because the
producers not yet moved (FrameBaker, sandwich, onion: S2/S7) still use its queue init; `Scheduler.waitUntilIdle(group:)`;
`Stats.lateByName`. **Not added:** `promote` — nothing in S3a asks for it.

**Deviation from §2: the R1 lane is a pool, not one job.** `LanePolicy` gives R1 `max(1, P−1) + ⌈E/2⌉` slots (3 on the
iPad 9), one per untiled job. One slot would have queued a live eraser's picture behind an Undo's 500 ms layer render,
which separate queues never did; the slots become tile counts in S6.

**Pacing, measured then deleted.** Undo storm (`RapidUndoSurfaceUITests`, 20 undos, 5000² × 5 layers, same simulator):
whole-cel rasterizes **21 → 18**, window draws **21 → 18**, the playcheck's `backboardd` peak **171 → 103 MiB** over the
run (limit 450; 44 MiB at the undo phase both times). Pacing's reason (a server copy per landing) is gone — the
census's `handed` reads 0 even before — and the latest-wins lane already bounds landings to one per render.

**Gate (iPad 9 sim, before → after):** playcheck GREEN both; app peak 1,116 → 1,126 MiB (limit 1,165), step to a whole
frame 106 → 47 ms, scene bake 20.1 → 1.1 s (bake phase is S1/S2's, noise here). **R1 `late` is 37, not 0:** 36 are
`layer picture` (a whole-cel render at 5000² is 350–640 ms; only S3b's in-place repair and cancellable walks bring it
under 100 ms), 1 `frame read`; stroke, eraser, fill, Liquify, text and shape answers are 0. The trace now prints
`r1late` by name and `draws:` (window pictures presented) beside the memory phases.

**The one wait left on main (removed in S3b, see below):** `commitInteractiveFill` still waited (`waitForFillWork`) when a second edit arrived before
the first fill's first render existed, because `beginCanvasEdit` must read a canvas the fill is already part of. It is
`fillQueue.sync {}` renamed, not removed: removing it makes the edit chokepoint asynchronous (owner ruling: a tap
during a still-rendering fill is either held until the fill lands, or ignored).

### S2 as built (2026-11-26)

**Bake file v2** (`Engine/BakeFile.swift`, `FrameBakeStore`): `PBK2`, one file per key holding the frame **twice** —
full and half width and height — each in 512² LZ4 tiles behind a tile directory, so a level is one contiguous byte
range and a step at fit zoom reads and decodes only the half level: **23.8 MiB decoded at 5000², not 95**
(`ReadSnapshot.payloadBytes` is the bytes off disk). The half level is a `vImageScale` resample (a hand-written box
filter was exact and cost 3.5 s a 4096² frame in a Debug build; vImage is 133 ms there, MEASURED, whole encode).
**No repair and no v1 reader:** a bake file is a cache, a file this build cannot read is a miss and is baked again,
and the launch dump removes what an earlier build left. `formatVersion` 2 is in the key, so v1 files are never asked
for. Parallel tile decode is not built — one serial decode of the half level is 5.9 ms at 4096² (MEASURED, Debug); `tiles`
arrives with S6.

**Levels through the baker and the canvas:** `FrameBaker.displayLevel` (`.half` while one half-level pixel is at least
one screen pixel, with a 1.0 / 1.25 hysteresis; set on every pass by `CanvasView.updateBakeLevel`) steers reads, the
ring's top-up and a bake's own ring fill; the ring names a frame's two sizes apart. A canvas that wants `.half` is
served a resident `.full`; one that wants `.full` is never served `.half` (it keeps the picture it has until the full
one is read). **Deleted:** `frameRingByteBudget`'s ~4900² cliff, `frameRingShareDivisor` and `decodedFrameBytes`
(the ring is a flat sixth of the one budget, 148 MiB on the iPad 9: six half frames at 5000² where it held two
full ones, and none at all above ~4900²), `FrameBakeStore.defaultByteCeiling` (the ceiling is the disk limit), the v1
header, `compress`/`decompress` and their tests.

**Disk limit** (`BakeDiskLimit`, `DiskSpace` seam, `Platform/AppleDisk.swift`): `min(4 GiB, 10% of free + held)`,
2 GiB always left free (below that, 0: no bake is written and the canvas draws from its layers), read when a store
opens and again when a write fails. It is per store; the kept folder is trimmed to it at launch. One shared number
across bakes, spill and undo waits for S4.

**Edges:** a 1024-px-longest-side whole-frame picture sits in `belowView` under the window surfaces and is shown only
while it is exactly what the canvas draws (the baker's key for the frame has not moved, no stroke is live, no
playback), made 0.3 s after a frame settles. Two paths: at rest on the bake (`showUnderPicture`) and, **which is the
owner's ordinary scene**, while the layer hosts draw the canvas (`updateDisengagedUnderPicture` — the design assumed
the bake was always the picture on screen; a scene with no blend mode, mask or grade never engages it). MEASURED
(`ZoomEdgesUITests`, 5000², window draw slowed to 2.5 s, screenshot the instant the pinch out ends): without the picture
the revealed canvas shows none of the frame's ink (all three layers read blank at both probe columns); with it, all
three show it. Latency to a non-empty edge: one transaction (0 ms of waiting) against the window redraw (the
iPad's ~0.3–0.6 s, seconds with the draw slowed). 1024 not 1620 because 1620 cost the playcheck's undo peak +50 MiB.

**The playcheck's undo peak, and why the half level showed it.** MEASURED (a sampler inside the app reading
`phys_footprint` every 0.5 ms beside what the budget held; iPad 9 simulator, two runs each): at the undo peak the
footprint stood **296–304 MiB above what the budget held at that instant on main, on S2, and on S2 held at the full
level** — nothing S2 adds is outside the budget. What differs is the budget's own fill: 842 held on main and 838–842 at
the full level, 866–886 at the half level, because the ring's half frames (24 MiB each) fill the budget's slack to the
ceiling where a 95 MiB full frame left ~45 MiB of it. The gate's arithmetic (888 + what the budget cannot see ≤ 1,165)
had assumed 252 uncounted; it was 296 on main too, which passed only on that slack. The onion skin's ghost and cut
(48 MiB at 5000², drawn by `UIGraphicsImageRenderer`) were part of the uncounted share; they are drawn into admitted
buffers now (`PixelOps.drawImage`, R2 lane, a refusal asked again after `TouchFlag.settle`), and the budget yields ring
cache to them. **Encode**: a bake file is written a tile at a time into a staging file and renamed (`BakeFile.Sink`),
so the encode is admitted for its working tiles (~5 MiB) rather than the 1.25 frames a raw file can reach; real files
at 5000² are ~1 MiB.

**Q2, built — and its premise refuted.** The brief said the bakes go in the scene's own folder and are reused next
launch. A bake key names pictures by `LayerContentVersion`'s `residencyID` (a `UUID()` per object) and per-open
version counters, so **no key survives a launch**: a file kept under its key is never asked for again. What survives
is the saved package. So a kept bake is filed by **frame number under a token of the package** (SHA-256 of
`manifest.json`), `<package>/bakes/<resolution>/<token>/<frame>.pbk` (`Engine/KeptBakes.swift`):
a **save promotes** the frames the baker held clean when the scene was frozen into the *landed* package (clonefile — no
second copy on APFS) and deletes every other token; the **first baker after an open adopts** a kept file for a frame
nothing has touched since (`FrameBaker.adopt`; every sweep path that dirties a frame drops it first —
`testAFrameEditedAfterOpeningIsBakedNotAdopted` goes red without that). The working store stays in Caches and is emptied
at launch as today. **Where (owner ruling, 2026-11-26): inside the package**, so a share, AirDrop, backup, duplicate and
trash move carry the bakes with no code of their own, and those grow by them (accepted). The token hashes the manifest
alone, so bakes inside the package never change it; a save stages a package with no `bakes/` and promotes after it
lands, so a package holds only the set for its newest manifest. A duplicate has a new manifest, so the set it was
copied with is stale and the launch pass sweeps it. **Launch pass over every package in the library:** setting **off**
strips `bakes/` from every package (a scene holds none — decided to include packages that arrived with bakes inside, so
"off" means off everywhere); **on** removes every set but the manifest's own and trims the library's bakes to the disk
limit, least recently written package first. Setting: `AppSettings.keepBakedFrames`, Settings "Keep Baked Frames",
default off. The earlier `<Projects>/.bakes.nosync/<projectID>/` placement is deleted with no reader or sweeper: a
folder an earlier build left there is orphaned disk, not read.

### S3b as built (2026-11-27)

**A layer's picture is repaired in place** (`Engine/LayerPicture.swift`). A native `.full` vector picture is a
`LayerPicture`: one admitted buffer that every reader reaches through a direct-access `CGDataProvider` whose byte
pointer counts a reader in and out, so a write (`exclusively`) waits for the draws in flight and no draw spans one.
Each revision is a new `UIImage` wrapper over the same bytes (tagged, `LayerPicture.of`), so identity checks see a new
picture and a reader that must know asks `isCurrent`. A stroke landing, an eraser cut or a lift walks **only its
damage** into a damage-sized `PixelPatch` (`VectorCanvas.appendInPlace` / `repairInPlace`, the clip and escape-widening
rules of TODO (41) unchanged), and `commitInPlace` copies it in — with the picture held, the canvas `lock` taken only
for the bookkeeping. A canvas that moved on during the walk keeps its bases true (a region base widens by the written
rectangle, an append base moves its prefix past the drawn tail); one whose memo *is* this picture at another list (an
Undo of the append being drawn) gets the write rolled back from the replaced pixels. Damage over a quarter of the
picture (`inPlaceShare`) still makes a new picture over a copy of the base: it would hold more beside the picture than
the copy it saves. **Deleted:** the canvas-sized copy per landed edit and per Undo for everything under that share.

**Undo from kept pixels.** The pixels a write replaces are kept with the transition they undo (`KeptPixels`: restores
list → over list, by array storage identity, with the restored list's measured footprints), admitted by `MemoryBudget`
(each patch holds its grant; the canvas's patches are one `.cache` entry the budget evicts) and held to one picture's
bytes and 16 patches a canvas. `restoreElements` spots a list a patch restores and the next render copies it back — no
walk (`keptRestores`) — keeping the pixels it replaces for the Redo. A mismatch or an eviction falls back to the repair
walk. Raster Undo is unchanged (its steps already hold rasters, not renders).

**No lock across a walk; walks stop when cancelled.** `rasterizeLock` is deleted. One native walk runs per canvas
(`walkInFlight`): a second request **joins** it, a higher class **pre-empts** it (cancels it at its next element and
walks itself; the pre-empted caller then joins), and a waiter that outranks the rest goes first. The class is the job's
(`JobContext.current`, a task-local the scheduler binds for each job) or the memory lane's outside a job (the bake's
worker). `drawLocalContent` checks for cancellation before every element and every stroke of a paint run, so a host's
render of a frame the artist stepped off (`vectorRenders.cancel()`) stops instead of running to the end.

**The screen never shows a repair before its landing**: `CanvasPictureView` draws a layer picture under its fence and
only at the revision it was handed; a draw that finds it repaired since presents nothing, and the new wrapper draws next.

**Fill taps are queued, not waited for (owner ruling, Nov 26).** `waitForFillWork` and `awaitFillRenderIfNothingProduced`
are gone from the app: a fill tap (bucket or lasso) made while the live fill has not rendered yet goes into
`queuedFills` with the colour it was made in, and when that fill's render comes back it is baked and the next tap begins
(`landQueuedFills`) — in order, never dropped, main never parked. Any other edit in that window asks for the fill to
be baked when it lands instead of waiting (`fillCommitsOnLanding`). `Scheduler.waitUntilIdle` now serves tests only
(`CanvasManager.waitForFillWork` lives in the test target).

**An Undo while a fill is still drawing takes that fill back** (`takeBackDrawingFill`: the newest queued tap, else the
drawing fill) and the press is spent; a Redo then has nothing to redo. Found by the playcheck: with the old wait gone
the press fell through to the step before the fill — four Undos took back the eraser, the cut, the To Cross erase and
one setup step, and the fill landed on top after them.

**Gate (iPad 9 sim, 5000² × 5 layers, main `ac97b9a1` → S3b):** playcheck GREEN. **Undo phase peak 1,126 → 1,014 MiB** — no longer
the run's peak; it equals the step phases' (S3b's gate asked ≤ the other phases' + 20; main was +126). R1 `late` **30 → 28**
(`layer_picture` 29 → 27, `fill` 1 → 1); step to a whole frame 70 → 84 ms (noise, untouched path). MEASURED over three GREEN runs: undo-phase peak 1,014 / 1,004 / 1,020 MiB, app peak
≤ 1,035 MiB, R1 `late` 28 / 32 / 31 (all `layer_picture` but one `fill`) — S3b leaves late answers where they were: they are
whole-cel renders of un-memoized cels on scene entry and frame steps, which S5 owns. `InPlaceRepairBench` (5000², 40
strokes): whole-cel walk 470.3 ms, stroke landing repaired in place 11.2 ms, Undo copied back 1.2 ms.

**The brief's premise, refuted:** R1 `late` was not whole-cel renders an edit's repair could have avoided. They are
`layer picture` renders of cels that are not memoized — the scene entering (5), and every frame step whose hosts
re-render the new frame's five cels one after another in one group (19 of main's 30) — and no repair applies to a
picture that was never drawn. S3b's cancellable walks drop the steps' stale renders (a step-away cancels the walk
mid-cel), which is the reduction; what remains is §4 row 6's *cut* — the hosts behind a baked frame — which the design
classes R2, not R1, and S5/S6 make cheap (three pictures, tiled walks).

**Not built here:** the Move lift's `renderIsolated` still runs on main (§6 S3b row) — see TODO (5).

### S4 as built (2026-11-28)

**One eviction order, stated as facts.** Every entry `MemoryBudget` holds — a layer picture, a memoized flatten, a
decoded frame, a kept-pixel patch, an undo step — states how soon it is next used (`NextUse`: `.unlikely`,
`.soon(rank:)`, `.now`) and what it costs to get back (`ComesBack`: a rebuild of about *n* ms, a reload, or never).
The manager alone picks victims: `NextUse` first, then cost to get back per byte freed, then least recently used.
No feature frees on its own. **Deleted:** `Priority`, `currentLane`/`withLane` (the class is the job's), the
per-cache shares.

**Undo steps are entries.** `UndoBudget` and its 192 MiB `physical / 16` cap are gone; each step is a `.never`
entry of the one budget (`UndoHistory(budget:)`, `CanvasManager.init(historyBudget:)`). Only a memory warning trims
undo steps; a refusal or going to the background keeps them.

**Who may take what.** R1 alone may take the **reserve** — one picture at the open canvas, at most a fifth of the
budget (a picture and a half left the bake no room to start) — and go below a feature's floor (`setFloor`). R2/R3
are held back only by what free memory plus answer-evictable pictures fall short of the reserve (a free-only reserve
refused the bake's 190 MiB peak at 174). R2/R3 admissions are whole or nothing (`victimsLocked(wholeOrNothing:)`); a
request past the reserve bound evicts nothing; `settle()` repeats until it fits, since evicting a picture a job still
holds frees nothing. The window draw's Core Graphics shrink copy is counted (`BakedFrameWindow.shrinkFilter`). The
census names grants by site (`grantsBy`).

**An answer is never refused for memory (owner, Dec 2, TODO (13)); nothing is ever half done.** An R1 ask — `admit`,
`makeRoom`, a fill's session, a picture, a patch, a Move's piece — that does not fit the budget *or the device valve*
(`os_proc_available_memory() > 2 × ask`) evicts in the one order everything an answer may take: whatever can be
rebuilt or read back, and the undo pictures written to disk on the way out (`UndoHistory.pictures`, `spill`). An
answer never takes a `.never` entry it cannot write out (an undo step's record); only the system's own warning may.
What eviction cannot free is then **granted past the budget** (`makeRoomLocked`, `overdrafts:` in the census): the
budget is the planned share of the limit, an answer is one bounded job that hands its bytes back, and R2/R3 see the
overdraft as a full budget and wait, holding nothing. An ask larger than the whole app limit evicts nothing. `makeRoom`
asks in the calling job's class (it was always R1). R2/R3 that do not fit wait and retry; they never deliver a part.
**Deleted:** `MemoryPressure.Level.allocationRefused` / `.workRefused` and every `signal` of them (a refusal of the
app's own tells no cache to give back), the `outOfMemoryToDraw` and `workNeedsMoreMemory` notices, the fill's
`noHeadroom` outcome, `CelContentPicture.rendered`'s texture-budget cap, the census's `signalledBy:`. **Every error
notice** (`CanvasNotice.isFailure`, the warning-triangle ones) saves the flight recorder's last 90 s, trigger
`notice:<codes>`, one file per burst (`ActionRecorder.noticeRaised`). **The gate**: the simulator runs as the device
(`-uiTestAppLimitMiB`: budget and a live valve, limit less footprint; `-uiTestBallastMiB` stands in for what the
simulator does not count in the app); `LongEditSessionMemoryUITests` fills and Moves on the 5000² scene that full,
and it and the playcheck (which now fills, Moves and checks both landed) fail on any notice but an undo's report.

**Diagnostics added:** `FootprintGapSampler` (footprint vs what the budget holds, one instant) and
`LargeAllocationLedger` (who holds the gap, by call stack; simulator only, `-uiTestAllocationLedger`). **The ledger
is never armed for a timing run:** its malloc hook runs on every allocation and made late answers 4× worse
(MEASURED below) — it is what looked like S4's regression.

**Gate (iPad 9 sim, 5000² × 5 layers), MEASURED interleaved A/B on one simulator, CPU idle 54–73 % before each run:**
R1 `late` after the quick steps / at the end — base 20/37, 22/58, 18/33; S4 19/31, 17/34. App peak base 1,024–1,042 MiB,
S4 1,011–1,018. Step to a whole frame (app clock) base 36–102 ms, S4 34–38. Playcheck GREEN on every S4 run without
the ledger; at merge (CPU 89 % idle): app peak 1,015 MiB, `backboardd` peak 203, late 22/36, step 36 ms.

**Not built from the §6 row:** spill and load through a `PictureStore` (so `r1DiskWaits` and spill spans have nothing
to count), predictions beyond `NextUse`, per-feature hit rates in the trace, `LayerSwitchUITests`; `waitForRoom`
stays in the bake for S6 to delete; §9 (g)'s uncounted memory was measured at base (206 MiB at one instant) but not
re-measured on S4.

**Found for S6, not a regression at base load:** S4 refuses more grants than base (51–52 vs 30 at the end): R1 picture
asks are refused with nothing reachable while 7 pictures are granted and 5 shown — the evicted memos are still held by
a host's base slot until its new render lands, so evicting them frees nothing. The bake evicts a 95 MiB layer memo
per leaf it renders. Bake time read 5.1–8.1 s on S4 vs 1.1–4.1 s base — noisy, not established.

### S5 as built (2026-11-29)

**Two merged pictures, always.** Every document is drawn by the bake at rest and by the live pair — the halves below
and above the hosts that draw, or a transform edit's bands — otherwise. Hosts are born blanked; only the live run
(the active layer, a stream's, a held piece's, and what lies between) draws itself. The halves mirror the host-cut
pair at rest too, hidden behind a bake that is up, so a touch-down shows a pair already drawn; every edit re-cuts it
once at its new key. The halves are `CanvasPictureView`s and `LiveBandView` is two of them: they reach the render
server as window-sized draws, never canvas-sized bitmaps (as `UIImage`s the playcheck's `backboardd` peaked at
618 MiB, gate 450). A live or moving presentation whose halves or bands are not drawn yet is not applied
(`awaitingHalves`) — the bake stays up — and goes up with them in one set; never for a stroke, whose ink is never
held, and an On Top stream's host draws over the bake meanwhile. Under a projective transform (a Distort on a
transformation layer's box) a picture covers where the window's four corners fall
(`CanvasPictureView.projectiveCover`), not an affine read off the window's origin, which left the part of the band
far from the screen's top-left undrawn (INFERRED from a model of the map: up to the whole bottom-right quarter for a
bottom-right grip pulled a fifth in; no XCUITest drives it yet). The Move lift's isolated pictures are drawn off main (TODO 5, one R1
`LatestWins` job) and its hole goes up with the piece. A host pins its canvas's memo only while it draws it or is
the active layer; `canvas.host` publishes `layers:` (pictures held for the screen, MiB).

**Deleted:** the flat row (each layer drawing itself at rest), `RenderRequest.sandwichEngagesOnCanvas`,
`SandwichPresentation.disengaged` (`"off"`), the disengaged under picture and its mask, the hosts-as-a-set settle,
`isScrubbingInterpolation`, `drawsWholeFrame`'s `canvasEngaged`, the main-thread derived render and its `derived:`
count, `CanvasPictureView.drawnLayer`/`onShown`.

**Gate (iPad 9 sim, 5000² × 5 layers), MEASURED interleaved base / S5, two runs each:**

| | base | S5 |
|---|---|---|
| CPU idle before the playcheck | 94 %, 15 % | 21 %, 90 % |
| playcheck | GREEN, GREEN | GREEN, GREEN |
| `backboardd` peak (gate 450) | 201, 183 MiB | 209, 206 MiB |
| app peak (gate 1,165) | 1,012, 1,014 MiB | 979, 991 MiB |
| R1 `late` at the end (`r1late`) | 28, 32 | 4, 3 |
| step to a whole frame | 34, 34 ms | 31, 33 ms |
| idle, 5 layers | 812, 806 MiB | 818, 826 MiB |
| idle, 8 layers | the scene does not bake in 300 s (premise fails) | 899, 783 MiB; layer pictures 3, x, 2 |
| scene entry, blank paper before ink (30 fps recording) | 133, 67 ms | 100, 67 ms |

Idle layer pictures ≤ 3 at 5 and 8 layers (`IdleLayerPicturesUITests`); `MergedPicturesUITests` drives the 8-layer
cold start — draw on 2 then 7, Undo, Move — at the pixels. Idle sits at the budget's ceiling in both trees (S5: ring
238 + halves 190 + memos 190–286 MiB, `.unlikely` memos the snapshot composites left): reclaimable cache, not a leak.

**Not built / left for S6 and later:** an XCUITest of the Distort cover (the right-hand grips stand under the layer
rail at 1080×810, and closing the rail ends the box's Move); the 8-layer idle gate (≤ 5-layer + 10 MiB) is not comparable to base, which
cannot bake the scene; the 8-layer run varied 783–899 MiB. `.unlikely` cached memos are not trimmed at idle. Two
`StreamPlacementUITests` stay red as on base (the moved stream drawn 0.058 off its hull; Undo under an 8 s window
draw) and `SandwichCompositingUITests.testEveryStrokeEntersTheMidStrokePresentationNotJustTheFirst` too — its second
stroke lands under the timeline on the iPad 9 layout and never begins. S6 owns bake throughput (`waitForRoom`, the
refusals S4 found).

## 7. Owner rulings (Nov 25)

- **Q1 — a never-drawn frame:** keep showing the previous frame until the new one is whole. No soft-first.
- **Q2 — bakes between launches:** a Settings option to keep them, **default off**. When on, they are stored
  in the scene's own folder (they travel with the canvas), inside the disk limit; when off, emptied at launch
  as today. Built in S2 (see "S2 as built": a kept set filed inside the package).

## 8. Changes to SCHEDULER.md (same branch)

Status updated; R1 names the frame a step asks for; rule 3 says reads of the shown frame are R1 and never held by
the touch flag; rule 5 becomes "one memory manager" (ask once at the peak, reservations, tiers); rule 6 is rewritten
for item 9 (f) — the old "one R1 and one R2/R3 at a time" would leave four of the minimum machine's six cores idle;
new rule 10, presentation; §5's build order is replaced by §6's merges (stages 1 and 3 done; stage 3b = S4).

## 9. Measurements that decide, not guesses

| # | Measure | How | Decides |
|---|---|---|---|
| M1 | tap → decode start → swap, per step | `PlaybackTrace` spans on the playcheck, today's code | confirms §0's cause; the before figure for S1 |
| M2 | the ~250 MiB at Undo | playcheck to the Undo phase with `MallocStackLogging=lite`, `leaks --outputGraph` when the sampler passes 1,100 MiB; `vmmap --summary` by region | where S3b's budget entry goes (render copies → in-place repair; IOSurface → presenter; Metal → `gpu` job) |
| M3 | whole vs cut at one window | logic test: same frame drawn both ways at fit and 2× zoom, per-pixel max and count over 2/255 | whether the cut also draws from half levels |
| M4 | what a walk costs at 5000² | device bench (already-unlocked rule): one Test1-like cel, split into dabs / placed-image draws / setup, whole vs 5 bands | band baking (S6) if bands ≤ 1.3× whole, else whole leaves + spill; image-decode cache if images dominate |
| M5 | half-level decode + window draw; quarter-detail walk | device bench, same fixtures as PERFORMANCE §10.2 | the §4 budget lines; Q1's A/B pictures |
| M6 | charged vs resident bytes of a sparse picture | `mincore` over a picture after a render, three Test1-like layers | charge touched pages if the gap ≥ 25% |
| M7 | the stream's cost while drawing | stream on/off pair on the gate (CPU, main spans, memory) | S8's scope |
| M8 | hashing every cel once on open | 300-cel synthetic scene, simulator relative | whether Q2's (a)/(b) costs an acceptable open |

## 10. Dec 3 audit (TODO 18)

**The stall, made red.** `EffectSwitchSettleUITests` (cold start, `launchOwnersScene`: 5000² × 5 vector layers ×
6 frames, the iPad 9's budget; layer 1 → HSV Shift, then → Normal; asserts the frame's ink on screen within 5 s
and the bake bar `""` within 30 s). MEASURED, iPad 9 simulator, Debug, one run each:

| | pre-scheduler `5e5bf15a` | main `d0efed95` |
|---|---|---|
| HSV on: canvas shows the frame | 1.4 s | 1.4 s |
| HSV on: every frame baked again | not within 30 s (graded bake, Debug) | never (`0-5` stuck) |
| back to Normal: canvas | 1.3 s | 1.3 s |
| back to Normal: every frame baked again | **8.1 s** | **never** (`0` stuck) |

(The baseline is `5e5bf15a`, the commit before S1's first, `173f08cb`; `fe69a7c0`'s parent is S1's own notes.)

**Root cause, MEASURED from the census at the stuck moment** (main, after Normal): the budget (888 MiB) held
grants of 727 — the five layer pictures the canvas draws from, 476 (`LayerPicture`, `.now`), the ring 119
(`.soon`), onion 46, rasterize cache 33 (`.unlikely`). The bake asks R3 `waitForRoom(2 × frame)` = 190 MiB;
R2/R3 may evict only `.unlikely` (`victimsLocked`), so the most it can reach is 161 + 33 and every 10 s wait
fails (`waitsFailed` climbs), `.deferred`, forever. After HSV on it is worse: the sandwich's two pictures (190,
`StripedComposite`) join, free is 2 MiB. The pre-scheduler build baked because its R3 could evict `.cache`
priority entries — the very layer memos the hosts draw from — and re-rendered them later.

**Why it is structural, not a constant.** Three S1–S4 rules cannot all hold at 5000² × 5 inside the iPad 9's
budget: (1) the canvas keeps one canvas-sized picture per layer while it draws from its hosts (S5's three merged
pictures, §3.1, were never built); (2) R3 never evicts an on-screen or `.soon` entry; (3) a bake of a vector frame
peaks at a whole frame plus one whole leaf picture (`PixelOps.rasterizeUncached` renders the cel's full picture
even for a strip — the per-strip re-walk, 7ce30627, cost 5.9 s a frame on the iPad 9 and was reverted).

**Also found (rule 2):** picking an effect on the current vector layer resolves its own-ink mask (TODO (92)) on the
main thread — `updateOnionSkin` → `resolveLiveMask` → `MaskResolver.coverage` at canvas size (22 s in a Debug
build, sampled; short in Release); `prepareStroke` does the same at stroke start.

**Decision: repair, not rewrite** (the A/B below bears it out). The core S1–S3b built — lanes,
touch flag, cancel tokens, the presenter, in-place repair — measured better than base on every axis it touched
(§S1, §S3b: step 106 → 47 ms, undo peak 1,126 → 1,014 MiB). The failure is the memory manager's R3 rule meeting an
unbuilt S5. Repair order: (a) S5 — the canvas draws below/active/above as three pictures, freeing two of five
canvas-sized pictures at 5000² × 5; (b) a ring entry whose frame is dirty is `.unlikely` (stale data is
cancelled, rule 4); (c) the bake writes its file a strip at a time (`BakeFile.Encoder`, parked on
`tmp/dec3-s18-stream-wip`, byte-identical files whatever the bands — removes the BGRA copy); (d) the mask resolve
off main.

**Correction (Dec 3, second pass — the census above was misread).** The ring is `.unlikely` whenever play is
stopped (`syncFrameBake`), and the census's own `unlikely` column and the new `waitFail:` field list it as takeable;
repair (b) as written changes nothing here. The two halves of the stall have different causes:
- **Back at Normal — fixed.** A bake of frame 1 minted under HSV came back from its composite with nothing after the
  switch (`bake:` field: `lf0=compositeFailed/compnil0`, no refusal counted), and `FrameBaker.finish` marked the
  frame clean — discarding the dirt the Normal edit had put on it, so it was never baked under its restored key.
  Now any landing for a key that is no longer current leaves the frame dirty, and a failure of it is cancelled
  work (rule 4). Settle back at Normal: never → 1.1 s (MEASURED, Debug, three runs), base 8.1 s.
- **Under HSV — fixed (S5 + two root causes).** S5's merged pictures took the live sandwich from five layer
  pictures to the halves. Then: (i) a GPU composite declined by `MemoryBudget.makeRoom` was not counted as a
  refusal, so the bake read it as a composite that cannot be made and forgot the frame (`compositeFailed`, for
  good) — now counted, `.deferred`, retried; (ii) *(withdrawn in the third pass, below: `pairIsTheBake`
  hid an effect layer's just-drawn stroke and left nothing on screen at rest until the bake landed)*; (iii) **the strips were priced as the frame and one leaf**
  while every strip draws its band of each cel's full-frame memo and keeps them for the next strip, so a graded
  5000² × 5 frame asked for 192 MiB of strip textures over 476 MiB of memos and `MetalCompositor` was refused in
  every strip, for ever — `FrameBaker.stripPlan` prices every source whole
  (`BakeStripWalkLogicTests.testTheOwnersGradedSceneBakesWithinAnIPad9sBudget`, red on the old price). Settle
  under HSV: canvas 2.4 s, bars 10.2 s (MEASURED, Release, one run, 80 % idle); `EffectSwitchSettleUITests`
  asserts it strictly.
- **Rule 2 — fixed.** The live mask is looked up in the cache on main (`MaskResolver.cachedCoverage`) and resolved,
  mask image included, as a visible `.soon` job on a miss; the ghost keeps its picture meanwhile. `canvas.host`'s
  `maskMain:` counts canvas-sized mask work on main (0 across the switch; 2 when the old path is put back).
  `prepareStroke` still resolves on main on a miss — after an effect pick the job has warmed the cache.

**Third pass (Dec 3, afternoon) — the memory manager accounts for everything (owner: it never refuses an action;
it spills instead).** MEASURED with `LargeAllocationLedger` (`-uiTestAllocationLedger`, simulator, the playcheck):
the effect phase peaked at 1,303 MiB with the budget holding 868 — **a 435 MiB gap**, and at the widest gap the live
allocations ≥ 1 MiB outside the budget were the effect pick's live-mask resolve (`updateLiveMask` → `MaskResolver`):
its arrays 166 (the source's RGBA read 95, the union, the amounts and a copy-on-write copy of them, 24 each), the
source stack's composite 95, and `makeMaskImage`'s `Data` copy 95. GPU textures never appear (footprint − malloc
≈ 60 on the simulator): the second pass's "strip textures" hypothesis is refuted there, though they are held anyway
now since the device counts them. Changes:
- Every canvas-sized allocation on the bake and composite path is a grant for its life: the resolved mask's
  coverage, its picture (written straight into the buffer the image owns), each resolve's working read, the CPU
  walk's peak (`CoreGraphicsCompositor.workingFrames`, asked once before it draws, four copies for a hand-rolled
  blend), `makeImage(fromPremultiplied:)`, and the Metal engine's pooled textures (one evictable entry; in-flight →
  purged when done). A refusal inside a walk declines the whole composite (`MemoryBudget.refusalsOnThisThread`),
  so a bake never stores a frame missing its mask.
- With the accounting honest, the HSV bake starved on whole-cel pictures (356 R3 `LayerPicture` refusals, never
  settled): **a strip with no room for a cel's whole picture walks its band** (`PixelOps.rasterizeUncached`,
  `roomForLaterWork`) instead of being refused for ever. `FrameBaker.stripPlan` is scaled by the measured price of
  a row (`stripRowPrice`); the planner is unchanged (17 Metal fixtures pin it). **Whole pictures or bands is the
  plan's decision, not each walk's** (Dec 7, TODO 192): when the pictures and a quarter-frame strip do not both fit,
  the strips walk bands and get the room beside the frame (`keepsWholePictures`, read by `rasterizeUncached`).
  Decided per walk, each picture one more of which fitted took the strip's room and the same 73-strip plan was
  refused 198–235 times in 90 s, never landing (`BakeStripWalkLogicTests`).
- **The mask reads a plain or ink source as its alpha alone**, through a 4 MiB RGBA band (byte for byte the whole
  draw's alpha; an alpha-only context is not — it rounds an opaque pixel to 254 now and then), folded in place:
  the 95 MiB RGBA read and the 24 MiB copy are gone from the pick. On the rebased head the effect phase went
  1,191 (pc8, before) → 1,128 MiB (pc9).
- **`pairIsTheBake` (ii above) is withdrawn** — bisected (Debug, three UI reds green at `f08c86b0`, `7172157e`,
  `c1bb3bcd`, `aee5cace`, red from `762a2dd3`): with the pair being the bake, the bake surface stays above the hosts
  and hides an effect layer's just-drawn stroke, and with no pair nothing shows at rest until the bake lands.
- Tests (each mutation-killed unless noted): `MaskParityLogicTests` (the mask and its picture held for their lives;
  a refused mask declines the walk; a hand-rolled blend asks for four copies; a plain mask asks for one byte a pixel
  and its band — its four-byte-path mutation survives, the test reads the declared grant), `BakeStripWalkLogicTests`
  (no room for a cel's picture → bands, within two channel steps of the whole frame; bands not memoized),
  `CompositorParityLogicTests` (the engine's textures are an evictable entry), and in the UI `ZoomEdgesUITests`
  (back at fit the screen lets the full-size bake go) and `EffectSwitchSettleUITests` (under a grade the active
  host holds no picture) — both UI mutations killed in Release.

**The install gate** (`tools/playcheck.sh`, Release, own iPad 9 simulator) on `79776dc8`: GREEN twice in a row —
peak 1,126 MiB, HSV settle 15.1 s, Normal 1.1 s (load average 5.0 at the start), then 1,133 at "effect on and off",
16.2 s, 1.1 s (load 2.7). Three runs between those and pc9's green failed while other sessions drove the load average
to 130–330 (the open item below; BUGS.md).

**Still open (MEASURED).** A touch's answer is never refused, and when nothing evictable is left it is granted over
the budget: the footprint peak of every playcheck sits where R1 overdrafts — the budget held 1,338 MiB (888 total)
at the HSV pick's peak, and 1,096 at pc11's "4 undos" peak (1,184 MiB, load average rising to 330) against 883 in
the green runs (1,126–1,138). The manager evicts only what it may drop; it does not yet spill a held picture to disk,
which is what the owner's ruling asks for and what would bound these peaks under load. Under HSV the live pair's two
graded halves (`StripedComposite`, 190 MiB) stay held while the bake runs, so under CPU starvation its strips walk
bands and the settle passed 30 s once (pc10, 61.7 s, load 10 → 132).

**A/B, Dec 3 evening (MEASURED unless marked; supersedes the second pass's table).** iPad 9 simulator
(`-uiTestTextureBudgetBytes 201326592`), Release, `PlaybackProbe` 5000² × 5 vector layers × 6 frames, two rounds
interleaved (order alternated). Base `5e5bf15a`; branch `tmp/dec3-s18` at `79776dc8` (the playcheck's build).
Round 1 shared the Mac with another session's suite (load average 14–178, idle 3–62 %), round 2 did not (load 5–14,
idle 50–67 %): timings are round 2's, memory both rounds'. Reports, idle and load per run:
`~/PaintWork/dec3-s18-s5-evidence/ab3/` (`runs.txt`). Kernel figures are `phys_footprint_peak` and the median of the
last ten 1-s samples (`sim-footprint-sampler.sh`).

| axis (unit) | base 5e5bf15a | branch | who wins |
|---|---|---|---|
| bake, whole scene / per frame (s), plain scene, four modes | 2.44–2.99 / 0.41–0.50 | 2.55–3.19 / 0.42–0.53 | base by 0.06–0.20 s (≤ 7 %) |
| effect slider: scene baked again (s) | not within 180 (both rounds) | **13.1–13.8** (2.2–2.3 a frame) | branch |
| play fps / tick p90 (ms) | 24.0 / 43.3 | 24.0 / 43.1 | tie |
| scrub: longest main-thread block (ms) | 1,942 | 1,679 | branch (both breach rule 1) |
| effect slider: longest main-thread block (ms) | 1,546–1,802 | 250–258 | branch |
| stroke commit p50 / max (ms, edit) | 0.5 / 1.1 | 0.6 / 1.2 | tie |
| undo press → restored, max (ms) | 1.3 | 1.7 | tie (< 1 ms) |
| app peak, kernel (MiB): play / scrub / edit / fill / effect | 944–951 / 969 / 998–1,000 / 1,029 / 967 | 930–936 / 916–931 / **1,021–1,025** / 944–1,011 / **754–755** | branch, except **edit (+23)** |
| app, last ten samples (MiB): play / scrub / edit / fill / effect | 654–666 / 623–643 / 760–831 / 825–831 / 628–682 | **711–727** / **725–780** / 761–772 / 677–803 / 382–405 | branch, except **play (+55)**, **scrub (+100)** |
| app at the probe's end (MiB): scrub / effect | 950 / 615–620 | 628–711 / 345–348 | branch |
| effect switch settle, back at Normal / under HSV (s, playcheck) | 8.1 / not within 30 (Debug UI test) | 1.1–1.2 / 12.1–16.2 | branch |

The second pass's two effect losses are gone: the effect peak is 212 MiB *under* base (was +30 steady) — the uncounted
mask resolve was it. **Where base still wins, and why.** (1) *Edit kernel peak, +23* (was +50): the probe's own
samples put the branch lower (peak 919–921 vs 923–953); the kernel's peak catches a transient between them. The edit
mode is where S5's merged pictures are rebuilt — `sandwichComposite` runs 12 times (≈ 220 ms each) on the branch and
never on base, and rule 10 keeps the old pair until the new one is ready, so a rebuild briefly holds two pairs
(granted, 190 MiB each). MEASURED that the rebuilds happen; INFERRED that one is the spike. Not fixed: releasing the
old pair first would show a frame without them. (2) *Plain bake, ≤ 7 %*: inside base's own spread across the four
modes (2.44–2.99); the branch also builds the merged pictures while the first bake runs (`sandwichComposite`), which
INFERRED is the difference — not traced. (3) *"Steady" during play (+55) and scrub (+100)*: the column is mid-gesture;
base drops its layer pictures and re-renders them (and pays with a 1.9 s main-thread block in scrub), the branch keeps
the merged pair; at the probe's end the branch holds less (scrub 628–711 vs 950). Owed on the iPad (locked): the same
probe modes on both builds, HSV → Normal by hand, and the drive-the-app checks.

**A/B on the iPad, Dec 3 (every figure MEASURED).** The owner's iPad 9 (iPad12,1, iOS 27.2.1), Release,
`PlaybackProbe` 5000² × 5 vector layers × 6 frames, the device's own budget (`textureBudgetBytes` 192,642,048; no
override). Base `5e5bf15a`, branch `33dce031`. Two rounds, interleaved, order alternated; ranges are the two rounds.
The Mac's load (7–220) is in `ab/runs.txt`; it does not run the app. Evidence: `~/PaintWork/dec3-ipad-evidence/`
(`ab/*.json`, `sum.py`, `isolate.py`).

Both builds carried one identical scratch patch (`isolate.py`, never committed): projects, settings, brushes, caches
and the crash marker under an `ABHarness` root so the owner's data was not read or written, auto-lock off, and the
kernel's `ledger_phys_footprint_peak` added to the report.

| axis (unit) | base 5e5bf15a | branch 33dce031 | who wins |
|---|---|---|---|
| bake, plain scene, whole / per frame (s), eight runs | 11.9–14.0 (median 12.1) / 2.0–2.3 | 14.6–16.8 (median 14.9) / 2.4–2.8 | **base**, by 2.9 s (24 %) |
| bake with an effect layer (`effect` mode), whole scene (s) | not within 180 (1–2 of 6 frames) | **39.1–41.3** (6.5–6.9 a frame) | branch |
| play: fps / tick p90 / worst tick (ms) | 24.1 / 41.9–42.2 / 45.4–46.4 | 24.0–24.1 / 42.1–42.2 / 42.8 | tie |
| longest main-thread block, play (ms) | 23–33 | 11 | branch |
| longest main-thread block, scrub (ms) | 190–206 | 157–159 | branch (both breach rule 1) |
| longest main-thread block, edit (ms) | 111–113 | 63–81 | branch |
| longest main-thread block, fill / effect (ms) | 67–70 / 19–30 | 70–72 / 18–25 | tie |
| main thread busy over the whole scrub (ms) | 1,986–3,033 | 1,619–1,622 | branch |
| stroke commit p50 / max (ms, edit) | 1.5 / 1.6–1.8 | 0.3–0.4 / 1.1–3.6 | tie |
| undo press → restored, max (ms) | 3.3–5.0 | 2.3–2.4 | tie |
| kernel peak, play / scrub / fill / effect (MiB) | 1,059–1,079 / 1,144–1,145 / 1,204–1,221 / 1,349–1,371 | **1,030–1,041 / 1,034–1,043 / 1,069–1,070 / 897–899** | branch |
| kernel peak, edit (MiB; rounds 1, 2) | 1,176, 1,164 | 1,148, 1,239 | even (one round each) |
| steady (median of last ten probe samples), play / scrub (MiB) | **766–836 / 797–878** | 844–845 / 971–972 | **base** |
| steady, edit / fill / effect (MiB) | 981–983 / 1,006–1,007 / 744–843 | **883–926 / 800–801 / 590–616** | branch |
| at the probe's end, scrub / edit / fill / effect (MiB) | 1,098–1,100 / 982–983 / 1,003–1,004 / 769–1,309 | **924–927 / 883–954 / 908–909 / 421–480** | branch |
| at the probe's end, play (MiB) | 756–880 | 844–845 | even |
| crashes and memory kills (OS reports), play / scrub / edit / fill / effect, 2 launches each | 0 / 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 / 0 | even |
| "not enough memory" notices shown, any mode | **not recorded** | **not recorded** | unknown |

**Crashes and memory notices (the owner saw several of both on the iPad during these runs).** MEASURED: all 20
launches ended with exit code 0 and wrote their report, and `systemCrashLogs` holds no `PaintSoftware` crash and no
`JetsamEvent` for Dec 3 (the newest is Nov 30). The probe ends every run with `exit(0)`, so the app vanishes from the
screen 20 times (INFERRED: what read as crashes). Notices are on screen only; the probe does not record them and the
harness's own flight recordings were wiped with it, so **they cannot be counted**. What can differ: base raises
*"Not enough memory to do that at this size"* and *"This iPad ran out of memory drawing"* as well as the fill notice;
the branch (and the owner's `5870bc68`) can raise only *"Not enough memory to fill right now"*. INFERRED: either of the
first two came from a base run (its `effect` mode sat 180 s unable to bake, twice); not confirmed. The owner's own
19:00–19:03 sessions on `5870bc68`, before the runs, record `notices:none`.

**Not measured on the iPad:** the effect switch (HSV → slider → Normal, `EffectSwitchSettleUITests`) and the drive
checks. The XCUITest runner failed twice with *"Timed out while enabling automation mode"* (Mac load 96–163) although
a `devicectl` launch worked and no passcode was asked for; the device part stopped there. TODO (18)'s "better on every
measured axis" is not met on this device: plain bake time and play / scrub steady memory are worse.
