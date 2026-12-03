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

Every performance number this project collected before 2026-08-17 was measured at 4096×4096. **The
owner animates at 2048×1024** — one eighth the pixels. Asked whether it was that or 1080p, they said
"likely the former" (2026-08-17). Any cost that scales with canvas area is overstated eightfold
against the document that actually exists, and a conclusion drawn at 4K may be about a canvas nobody
uses. **Benchmark at 2048×1024 first and treat 4096² as the stress case, not the baseline** — that
applies to the 17 fps entry below, the gallery thumbnail and the onion skin composite alike.

Three headline issues shrink to a fraction of their reputation.

**The "~19 fps ceiling" on vector layers is a 4K artifact.** [BUGS.md](BUGS.md) records 53.8 ms per
live-stroke refresh at 4096² and 16.4 ms at 2048², both MEASURED on the owner's iPad 9 in Release.
Fitting `fixed + k·area` through those two points gives **~10.2 ms at 2048×1024** — about 98 fps in
isolation, not 19 (INFERRED). That is still ~61% of a 60 Hz frame budget, on the most
latency-sensitive path in the app, so it is worth fixing. It is not the app's top bottleneck and it
should not be the first thing anyone opens.
*Fixed 2026-08-20 by item 11, and the fit is retired by item 8's third point — 8.0 ms measured where
10.2 was extrapolated. The paragraph stands as written because it is the reasoning that ranked the
work, and because the device figure for the fixed path has still not been taken.*

**The "~3 s to leave to the gallery" is not the thumbnail composite.** That figure was taken against
the full 4K canvas. At 2048×1024 the thumbnail's over-render extrapolates to tens of milliseconds
(INFERRED). The multi-second wait is the whole-document PNG re-encode that navigation gates on
(`ProjectStore.writePackage`, called from `ContentView.swift:47-54`), and that cost scales with
**cel count**, not with area. Fixing only the pre-flagged thumbnail would leave the complaint intact.
*Confirmed 2026-08-20 by item 15, which is the first time either half was measured.* The re-encode is
**95% of the wait** (455 ms of 480 on a 32-cel document) and the cost is flat at **15.0 ms a cel**
across a 4× range of documents, so the scaling claim holds as written. The snapshot the thumbnail
lives in is **2.5 ms**. Item 15 then took the wait to 117 ms; ~3 s on the owner's iPad was inferred to
be a ~150-cel document at the old rate.
*Correction, 2026-08-21*: that inference is **refuted**. The owner's real projects were read directly
off the device (item 14) — **1–4 cels each**, not ~150 — so the ~3 s report has no cel-count
explanation and whatever caused it is unexplained. It no longer matters in practice: a Release build
of the fan-out (item 15) is on the owner's iPad now, and they report leaving the gallery **instant**.

**`CompositorBudget` is inert at this size.** Six canvas-sized textures are 48 MiB at 2048×1024
against a device-derived budget of **183.7 MB** (MEASURED on the owner's iPad 9, §9;
`Compositor.swift:167-170`, `physicalMemory / 16` — 192 MiB is the `3 << 30 / 16` arithmetic rather
than the number the device produces), so nothing at this canvas is ever cut into strips or chunks. The
384 MiB crash table at `Compositor.swift:91-97` is 4096² arithmetic. Do not tune these constants.

### What the correction promotes

The bias ran the other way too. **At the owner's canvas the compositor stops being the memory story,
and the costs that replace it do not shrink at all when the canvas does.** Correcting the framing
makes them relatively *more* important, and every one of them is invisible to an area-scaled
benchmark — which is why none has ever been under the microscope.

| Cost | Why it does not scale with area | Where |
|---|---|---|
| `relayout()` on every SwiftUI pass | O(scene frames) + O(total cels), touches no canvas pixels | `TimelineTrackView.swift:71-78` |
| The ruler redraws every frame label | O(scene length), ignores the dirty rect | `TimelineTrackView.swift:624-642` |
| Save re-encodes every PNG in the document | O(cel count) × per-PNG size — measured, and no longer serial (item 15) | `ProjectStore.writePackage` |
| Load decodes and rasterizes every cel | O(cel count) — no longer serial, and no longer on main for the gallery's open (item 9) | `ProjectStore.load` / `loadInBackground` |
| `UndoHistory.maxCost` | Was a hardcoded literal; device-derived as of item 13, still canvas-independent | `UndoHistory.swift` |
| Compositor fixed per-call overhead | A fixed term, paid twice per sandwich rebuild — the two mid-stroke halves; the rest picture is read from the bake | `RenderTree.swift:429-431`, paid in `CanvasView.startSandwichRebuild` |
| Mode 3 fallback/universal erase re-stamps the whole vector layer per cut | O(total dabs in the layer) | `VectorLayer.swift:615-634`, `:1160-1214` |

Two independent device tables record that per-composite intercept and they do not quite agree:
`RenderTree.swift:429-431` has CoreGraphics 3.9 ms / Metal 7.3 ms, `Compositor.swift:32-33` has 4.2 /
7.0. Both are MEASURED on the iPad 9 in Release at 2048², from different tests. The spread is the
error bar; nothing below turns on which one you pick.

### The device is ~1.3× the simulator, not ~1.1×

[TODO.md](TODO.md) recorded the iPad 9 as roughly 1.1× the simulator for compositing workloads. **The
onion-skin device re-run of 2026-08-18 measures ~1.28× across six paired configurations** (device
vs. simulator, same test, same 4096² canvas: 1.19, 1.31, 1.31, 1.28, 1.29, 1.30). Treat the device as
**~1.3×** when extrapolating a simulator figure. This correction is not about onion skin — it applies
to every simulator number in this repo that anyone plans to reason from, and it is stated here
because §4 is where a future session will look for it.

**And it applies to *compositing*, which is narrower than "every simulator number" makes it sound.**
§10.2 measured the bake store's codec both ways on 2026-09-02 and the device came out **2.5–4.9× faster**,
not 1.3× slower — a Debug simulator against a Release device is a different comparison from the paired
one above, and on that path the two halves of the cost did not merely scale, they **swapped places**.
Before extrapolating this factor onto anything that is not a composite, read §10.2's last subsection:
it is the case where the ratio was not the problem and the *split* was.

---

## 2. What the artist actually feels

Ordered by how bad the shape is and how often it happens, with costs at 2048×1024.

**1. Coming back from another app and finding it frozen — the cause is now settled.** The owner was
asked, on 2026-08-18, whether the app returns exactly where they left it or on the Gallery. There is
no `@SceneStorage` anywhere and `ContentView.screen` is plain `@State` (`ContentView.swift:10-11`),
so a genuine relaunch provably resets to the Gallery. Their answer: *"Exactly where I left off. It
only freezes for a few seconds though, which honestly is to be expected unless something bad is going
on in the backend."*

**Exactly where they left off means the process was never killed.** Jetsam is disconfirmed; the app
is doing its own synchronous main-thread work on the return leg, and the mechanism is one missing
condition. `ContentView.swift:30-34` guards on `newPhase == .inactive || newPhase == .background`
with no direction check. SwiftUI passes through `.inactive` on *both* legs, so one background round
trip fires `saveIfNeeded()` three times — one of them on the way back in, while the artist is looking
at the screen. `saveIfNeeded` has no dirty check of any kind (`ContentView.swift:56-68`; the "if
needed" is the screen guard), so each of the three is a full save: a `SaveSnapshot` built
synchronously on `@MainActor` (`ProjectStore.SaveSnapshot.init`, `ProjectStore.save`) that composites the **whole canvas**
to make a 320×320 tile (`:261-265`), *before* `beginBackgroundTask` is even requested at `:303`, then
a full-document PNG re-encode enqueued behind it. Three of those compete for the A13's cores per
switch.

The owner's second sentence allows that a few seconds may be expected. It is not — three full
document saves per switch, one landing while they watch, each compositing 2 M pixels for a 102 k tile
on the main thread *before* the background-time request that was meant to cover it. That is the
"something bad in the backend" their sentence left room for. Mechanism READ-confirmed; the
multi-second magnitude INFERRED, and corroborated by the owner reporting the symptom.

**Both halves are now fixed, and this paragraph is kept as the diagnosis rather than as a live
defect.** `ScenePhaseSaveGate` (2026-08-18) makes it **one** save per switch, on the way out —
`ProjectSaveLogicTests.testOneAppSwitchRoundTripSavesExactlyOnce` replays the phase sequence and
asserts 1. And the one save left composites **320×160** instead of the whole canvas (item 5,
2026-08-20). What remains unknown is whether one cheap save on the way out is still a felt pause on
the owner's own document — that needs their iPad, not another read of this code.

**2. Tapping a project in the gallery and the app going dead.** `ProjectStore.load` is `@MainActor`
and fully serial (`ProjectStore.load` as it then was): per cel, a PNG decode, then `RasterLayerTexture`
forces a full canvas-sized `CGContext` allocation and draw (`RasterLayerTexture.swift:196-203` →
`:235-247` → `:218-231`), then line **673** runs `regenerateAllThumbnails()` — a second full walk,
guaranteed cache-cold because every fresh texture is a new object identity at version 0.
`GalleryView.open(_:)` called it inside a Button action with no `Task`, no loading state, no
`ProgressView` anywhere. The cost is driven by cel count, so it does not shrink at 2048×1024.
Plausibly 1-3 s of hard-frozen UI on a hundred-cel project — INFERRED, and **still completely
unmeasured**; it is the first thing that happens every session.

**Item 2 shipped a spinner, 2026-08-20, and that is all it did.** The wait was the same length; it
merely looked like a wait rather than like a crash.

**Item 9 then measured it and shortened it, the same day, and the paragraph above is kept as the
diagnosis rather than as a live defect.** MEASURED: a 32-cel document at 2048×1024 opened in
**303.6 ms** — 207.3 ms of decode, 96.3 ms of thumbnails — so the guess of "1-3 s on a hundred-cel
project" was high by roughly 2-3×, and the real figure is **~0.95 s at a hundred cels** (INFERRED,
linear in cel count). It is now **53.5 ms** for the same document and **~0.17 s** at a hundred cels:
the decode fans out over cores and off the main thread, and the thumbnails happen after the canvas is
up. Full provenance in item 9.
**Confirmed on the owner's iPad 9, 2026-08-21, Release build `38e22c6`: "no issues."** The visible
behaviour change — cel blocks arriving blank and filling in a fraction of a second later — reads as
loading rather than as broken (item 9(c)), which was the open question this paragraph used to carry.

**3. Leaving to the gallery. — MEASURED and shortened 2026-08-20 (item 15); this paragraph is now
the diagnosis rather than a live defect.** Navigation waits on the full write
(`ContentView.swift:47-54`), which re-encodes every PNG in the document regardless of what changed.
Encoding is correctly off-main on `saveQueue`, so nothing freezes — the artist simply waits.

**It was 480.3 ms for a 32-cel document at 2048×1024**, of which **455.2 ms was `pngData()`**, 11.7 ms
was the file I/O and 2.5 ms was the snapshot the thumbnail lives in — so **15.0 ms a cel**, flat from
8 cels to 32, or **~1.50 s at a hundred cels** and **~1.95 s on the owner's iPad 9** (INFERRED). The
owner's "~3 s" was inferred at the time to be a ~150-cel document at that rate.
**It is now 117.1 ms for the same document, ~0.37 s at a hundred cels**: the per-cel encode runs
across cores. Full provenance, the alternated-in-one-run proof and the two unchanged control phases
are in item 15.
*Correction, 2026-08-21*: item 14's direct read of the owner's device found **1–4 cels a project, not
~150**, so the ~150-cel inference above is refuted and the ~3 s report is not explained by cel count
after all — see item 15 for what that leaves open. **The device multiplier no longer matters for this
one**: the owner has since run this fan-out in Release on their iPad 9 and reports leaving the gallery
**instant**.

**4. Scrubbing the timeline, and playback dropping frames. — both gates now exist.** Two ungated
main-thread costs used to fire on the same `currentFrame` write. `relayout()` ran on every SwiftUI
pass with no equality gate, redrawing the ruler and re-diffing every cel row; `TimelineLayoutKey`
gates it as of 2026-08-20, with a playhead-only fast path so a scrub moves two view frames and
invalidates nothing. `updateOnionSkin()` was the only render path in `CanvasView` without a key gate;
`OnionSkinKey` arrived with `tmp/onion`. Scrubbing drives both harder than playback does, since
`onScrub` fires unthrottled on every `.changed` sample. **Magnitude still unmeasured** — see item 3
for why a millisecond was not taken and what the counts say instead.

The cost that replaced them as the tick's main-actor headline was the sandwich **snapshot**: 78.2 ms
for six layers at 2048×1024 when the playhead moves to a new frame (MEASURED, simulator/CoreGraphics
— see item 4b). **Item 9(b) took that to ~22 ms on 2026-08-20** by spreading the per-cel flatten over
cores, so it is no longer the tick's headline; the composites, MEASURED at 22.4 ms for the three a
rebuild then ran and off the main thread, are the same size as it. A rebuild is **two** composites now
— the rest picture is read from the bake (RENDER §3.6) — so 22.4 ms is the ceiling rather than the
figure. Nothing on this tick is unmeasured any more, and none of it is the timeline's.

**5. Playback stuttering on documents with a mask, blend mode, or grade.** `startSandwichRebuild`
still computes `below` and `above` unconditionally even though they are shown only while `midStroke`
is true — item 4b explains why that was measured and left alone. The third composite is gone outright:
the rest picture is read from the bake (RENDER §3.6), which is also what playback now plays. Every
playback tick, scrub tick and undo still computes the two halves nobody sees. It runs off-main on
`sandwichQueue`, so it burns cores rather than freezing the UI — but one rebuild is in flight at a time,
so a rebuild slower than the frame interval drops frames. A six-layer sandwich rebuild at 2048² costs
**54.8 ms warm on Metal, 64.7 ms on CoreGraphics** (MEASURED, iPad 9, Release, `Compositor.swift:36`)
against a 41.6 ms budget at 24 fps. **That figure is a rebuild of three composites and a rebuild is
two now, so it is an upper bound rather than the number** — and nobody has re-measured it. Do not
divide it by anything: `below` and `above` together do roughly the work `full` did on its own, so what
came off is not a third of the total. Only fires where `sandwichEngagesOnCanvas` is true; a
flat stack stays on Core Animation and pays none of it. **That predicate is no longer
`needsCompositorOnCanvas` alone** — a document carrying a container pose in force engages too, as of
§14, so a keyframed transformation layer now pays this 6.1 ms-a-frame (MEASURED, §14) in exchange for
not paying 71.9 ms of posed rasterize on the main actor.

**6. Drawing on a vector layer feeling heavier than raster. — FIXED 2026-08-20 (item 11), and the
device has not confirmed it.** It was ~10.2 ms vs ~2.8 ms per touch-move at 2048×1024 (INFERRED from
the two MEASURED points in §1); item 8 then measured the real thing at 8.0 ms, and item 11 took it to
2.2 ms against the raster path's 2.1 ms — MEASURED, simulator/CoreGraphics, machine idle, table in
item 11. The gap this entry is about is gone on the simulator at all three canvas sizes.
**Confirmed on the owner's iPad 9, 2026-08-21, Release build `38e22c6`: "17fps is gone, good job. 4k
screen displays full 60fps when painting."** This is the headline result of the whole performance
programme — item 11's simulator figures predicted exactly this, and the device now confirms the
ceiling sits above the display's 60 Hz. This was one term of a frame, and items 4, 5 and 9(b) are the
others, but the artist's own report is now in, and it closes this entry.

**7. Moving a whole vector layer. — MEASURED and FIXED 2026-08-21 (item 16), on the owner's report
rather than on this programme's ranking.** *"Move is extremely slow, reducing FPS to 5fps."* It is
item 11's trap on the other per-input-event path: every touch-move of a Move drag paid **two**
canvas-sized rasterizations of every element in the layer plus a multi-megapixel alpha scan, one of
them to recompute a bounding box a transform cannot change. **96.1–107.8 ms a sample at 2048×1024**
— a 9–10 fps ceiling in Debug on the simulator against the owner's 5 fps in Release on their iPad. It
is now **0.002 ms**: the live drag rasterizes nothing and Core Animation shows every delta. **The
report came off the same device pass, and the same build `38e22c6`, that confirmed painting at 60 fps
(entry 6 above)** — so a programme that had just declared itself closed on hardware was carrying a
9-fps path the whole time, on a tool the owner uses constantly. The device has not confirmed the fix;
see §6.

---

## 3. The programme

Three tiers. Tier A is work that is correct on its own terms and cheap enough not to need a
measurement first. Tier B is instruments — the point is to stop guessing. Tier C is real, recorded,
and deliberately not urgent.

### Tier A — built 2026-08-20

**Six of the seven are on `main`, and the seventh was already there.** What follows is what each one
turned out to be, kept rather than deleted because several of the estimates below were corrected by
building the thing. Item 4 is the one that did not ship whole, and its second half is now **declined
on a measurement rather than deferred on a risk** — see it.

**1. Make the `scenePhase` save guard direction-aware. — ALREADY DONE, 2026-08-18** (commit
`1cbec5b`, `ScenePhaseSaveGate.swift`). This document and [BUGS.md](BUGS.md) both described it as
outstanding for two days after it shipped; that lag is the finding, not the fix.
*Does it really remove two of the three saves?* Yes, and `ProjectSaveLogicTests` proves it by
replaying the phase sequence SwiftUI delivers rather than by asserting on the predicate:
`testOneAppSwitchRoundTripSavesExactlyOnce` runs `[active, inactive, background, inactive, active]`
and asserts **1**. `testTheDirectAndForegroundPathsEachSaveOnce` covers the routes that skip
`.inactive`, `testASecondDepartureSavesAgain` pins that the gate is stateless, and
`testTheSaveGateMatrixIsExhaustive` pins that all nine ordered pairs are covered — a matrix is only a
contract if it is the whole matrix.
*Still wants the owner's iPad.* The count is now provably 1; whether **one** save on the way out is
still a felt pause on their document is a question only they can answer, and item 5 below is what
makes that one save cheaper.

**2. Give project open a loading state. — SHIPPED** (`GalleryOpenState.swift`, `GalleryView.open`,
`GalleryTileView`). The spinner is on the tapped tile rather than over the grid, because "which
project" is half the feedback, and `.disabled` covers the New Canvas button and the toolbar too.
*Win*: removes the "it crashed" reading of §2 item 2. It does **not** make the load faster — items 8
and 9 do that.
*What the build added to the plan.* The `Task` is the smaller half. `await Task.yield()` is the
mechanism: setting the state marks the view dirty, SwiftUI renders at the end of the current
run-loop turn, and the yield resumes after it — so the spinner is committed before the load takes
the main thread. Awaiting nothing would set the state and block in the same turn, and the artist
would see exactly what they see today.
*And a spinner creates two rules that are silent when wrong*, which is what `GalleryOpenState` is
for rather than the spinner itself. **One load at a time**: a frozen app invites a second tap, and
two loads is two `CanvasManager`s racing with the last to finish winning — a lottery between two
projects rather than a slow open of one. **Every load ends**: `ProjectStore.load` returns nil for a
package whose manifest will not decode, so a release-on-success would answer a *damaged file* with a
spinner that never stops, reporting a hang for something merely broken.

**3. Gate `TimelineTrackView.relayout()` behind an equality-checked key, and clip the ruler to its
dirty rect. — SHIPPED** (`TimelineLayoutKey.swift`, `TimelineRulerClip`). The third use of the
`SandwichKey`/`InterpolationPreviewKey` idiom, and its rules travelled with it.
*Win*: identical at 2048×1024 to what it would be at 4K, which is the point — the clearest member of
the area-independent category. Still **unmeasured in milliseconds**, and deliberately so: see below.
*`currentFrame` is the one input left out of the key.* The playhead is its own subview and a scrub
moves nothing else on the track, so it gets a two-frame fast path. Keying on it would move the key on
every sample of the one gesture that drives `relayout()` hardest — `onScrub` fires on every
`.changed` with no throttle.
*The correction the build made, and it belongs here rather than in a commit message.* **This is a
constant-factor win, not an asymptotic one.** Building the key is itself O(total cels): it walks the
same cels and pays the same folder-span flat-map. What it does not pay is the view mutation, the
per-cel interpolated accessibility identifier, the sort, the animation bookkeeping and the ruler's
CoreText — those are the expensive terms. Only the scene-length term is removed outright, and by the
gate rather than by the clip.
*And the ruler clip on its own buys less than it reads.* UIKit hands `draw(_:)` a full-bounds rect
when the whole view is invalidated, which is the common case today, so the clip is not what removes
the 300 CoreText layouts — the gate is, by removing the invalidations. What the clip buys is that
the cost becomes proportional to what is being redrawn, so a tiled backing store on a long track, or
a future `setNeedsDisplay(_:)` scoped to one column, is cheap rather than silently costing the whole
scene. `TimelineRulerClip` keeps one frame of slack each side: a label is drawn at its column's left
edge + 2pt and can overhang, so a clip taking only the columns whose origins fall inside the rect
drops exactly the two at the boundary, and the failure mode of a clip is a hole.
*Verified*: 19 headless tests, each a pair — change one thing about the document and assert the key
moved, or, for the playhead, that it did not. Plus `TimelineGestureUITests` (10) and
`UndoAndLayerHistoryUITests` (6) green, which is what says a gated relayout still lays out.
*The timing this document asked for was not taken, on purpose.* A synthetic `relayout()` timing needs
`TimelineTrackView.Coordinator`, which is a `UIViewRepresentable` coordinator and not reachable
headlessly; and a millisecond taken on this Mac is the least trustworthy number available (CLAUDE.md
records contention making suites return wrong answers). The counts are the honest instrument here.

**4a. Cache `full` across a pure `activeLayerIndex` change. — SHIPPED, then SUPERSEDED by the baker.**
The live canvas does not composite `full` at all now: the rest picture is read out of the on-disk bake
(RENDER.md §3.6, stage 4d), whose key has no field for the active leaf, so a layer tap is a ring or
store hit rather than a composite a second key had to be kept in order to skip. `SandwichFullKey` and
the reuse path it keyed are deleted, and a rebuild is the two halves and nothing else
(`testARebuildIsTheTwoHalvesAndNothingElse`).
*The claim underneath it still holds*: `activeLayerIndex` is read in exactly one place, the
`split(atLeaf:)` that makes `below` and `above`, and `full` is the whole tree, uncut — pinned by
`testFullIsTheSamePictureWhicheverLayerIsActive`, pixel-identical over every index on a document with
a blend in it.
*What the cache measured while it existed*: `CompositeProbe` (in `Compositor.swift`, and now the
instrument the chunk and bake suites count with) records every composite and its size, and the layer
switch came out at **2 composites where there were 3**, all the same size. That saving was on a path
that is gone; the equivalent count today is the 2 above.

**4b. Compute `below`/`above` lazily. — DECLINED, on a measurement.** Not deferred on risk: the
number that justified it was arithmetic over a per-layer slope, and taking the real one changes the
answer.

`testHowASandwichRebuildSplitsBetweenFullAndTheTwoHalvesAtTheOwnersCanvas` (`PerfBaselineTests`) is
the instrument. **MEASURED 2026-08-20, iOS 26.5 simulator on the 8-core MacBook, CoreGraphics backend
pinned, six layers at 2048×1024, machine 96.7% idle with no other `xcodebuild` running:**

| term | ms |
|---|---|
| snapshot, memo cold (a playback/scrub tick — a new frame) | **78.2** |
| snapshot, memo warm (a layer switch — same frame) | **0.1** |
| `composite(full)` | 11.0 |
| `composite(below)` | 6.7 |
| `composite(above)` | 4.5 |
| the three composites together | 22.2 |

These are simulator figures on the *reference* backend, so read the ratios and not the absolutes; the
device is ~1.3× (§1) and ships `.automatic`.

**Two things fall out, and the second is why 4b is declined.**

*A layer switch is snapshot-warm.* `PixelOps.rasterize` is memoized on cel identity and the playhead
has not moved, so the `@MainActor` half is 0.1 ms and the rebuild is essentially its three
composites. 4a therefore skips **half** of a layer-switch rebuild (11.0 of 22.2), not a fifth.

*A playback or scrub tick is snapshot-cold, and the snapshot is the story.* 78.2 ms on the main actor
against 22.2 ms of background composite. Making the halves lazy removes 11.2 ms — **about 11% of a
~100 ms tick, in the half that was never on the main thread** — in exchange for a stroke whose first
frames have no visible ink, on the most latency-sensitive path in the app. This document previously
put that trade at "from missing the 24 fps budget to fitting inside it", from `6 × 2.4 + 7.0 ≈ 21 ms`
(INFERRED). That estimate was not wrong about `full`'s share of the *composites*; it was wrong about
the composites' share of the *tick*.

**What this promotes instead: the snapshot.** 78.2 ms of main-actor work per playback tick is a
larger, unconditional cost sitting in front of the one 4b was aiming at, and it is item 9(b)'s
territory (`renderSources` is the same per-cel rasterize fan-out `ProjectStore.load` runs serially).
Anyone returning to 4b should do 9(b) first and then re-take this table — if the snapshot moves off
main, the composites become the tick's critical path and 4b becomes worth its risk again.

**Item 9(b) landed the same day and the table was re-taken. 4b stays declined, and for a better
reason than before.** MEASURED 2026-08-20, same test, same canvas and backend, two runs at 79–81%
idle with no other `xcodebuild` and no other booted simulator:

| term | before 9(b) | after 9(b) |
|---|---|---|
| snapshot, memo cold | 78.2 ms | **23.9 / 21.2 ms** |
| snapshot, memo warm | 0.1 ms | 0.2 ms |
| `composite(full)` | 11.0 | 11.4 / 11.5 |
| `composite(below)` | 6.7 | 6.6 |
| `composite(above)` | 4.5 | 4.4 |
| the three composites together | 22.2 | 22.4 / 22.6 |

**The three composites are the control** — unchanged code, within 4% — which is what says the two runs
are about the same machine and the snapshot's 3.5× is about the code.

A cold tick is now **~22 ms on the main actor and ~22 ms of background composite**, not ~100 ms. The
halves are 11.0 ms of the 22.4, so lazy halves would now remove **half the composites and a quarter of
the tick** rather than 11%. That is a genuinely better trade than the one declined above — and it is
still declined, because the thing being bought has changed: at 2048×1024 the background rebuild now
**fits inside the 41.6 ms budget at 24 fps with room to spare**, so the halves are no longer costing
frames, and the price is unchanged (a stroke whose first frames have no visible ink, on the most
latency-sensitive path in the app). Revisit it if a document is found that misses the budget *after*
9(b) — the 4096² stress case and the iPad's ~1.3× are where to look.

**5. Give `makeRenderRequest` a render-size hint. — SHIPPED** (`RenderSizing.fitting`, and
`RenderRequest.renderSize(fitting:within:)`). Applied at one call site, the thumbnail composite in
`ProjectStore.SaveSnapshot`; `.native` everywhere else, which is byte-for-byte as before.
*Win, now MEASURED as a size rather than inferred*: the save's composite was **2048×1024 and is now
320×160** at the owner's canvas, asserted by `testTheProjectThumbnailCompositesAtTileSizeRatherThanCanvasSize`
via `CompositeProbe`. That is 2,097,152 pixels for the 51,200 the tile occupies — **41× the pixels**,
on the main actor, inside every save. (This document said "20× waste" for a 320×320 tile; the tile is
320×160 on a 2:1 canvas, so the ratio is twice what was written.) At 4096² it was 16.8M for 102,400.
*Why the ratio is what matters*: the absolute cost is tens of milliseconds for a plain document
(INFERRED) but several hundred once the stack carries an effect — six *faded* levels cost 1071.7 ms
against 41.6 ms flat, roughly 25× (`PerfBaselineTests`; MEASURED at 2048² on CoreGraphics, no device
or Release provenance, so take the ratio).
*What the build added*: the hint is a **bounding box, not a size**. The caller knows the box it is
filling and has no business also deciding which dimension binds — getting that wrong is silent,
because a request whose `canvasSize` has the wrong aspect composites a stretched picture that still
looks like a picture. So the fit rule is written once and is the same `min` of the two ratios
`ThumbnailRenderer` uses, and `ProjectStore` passes one named constant to both. Clamped at 1× (a hint
may only ask for less), and bounded below that by nothing: a box too large for the device's texture
budget is `StripedCompositor`'s problem, exactly as a native composite is (RENDER.md §3.8).
*Verified*: the size rule alone (aspect, both binding dimensions, the clamp, whole pixels, degenerate
inputs); the probed save; and the two tiles compared, since a saving that changes the picture is not
a saving — a mean-channel-difference bound rather than byte equality, because the two paths filter in
different places and demanding they agree exactly would be asserting something other than the claim.

**6. Wire `MaskResolver.clearCache()` to the memory-warning notification. — SHIPPED**
(`MaskCache.init`). One `addObserver` block, `PixelOps.RasterizeCache.init`'s verbatim.
*Win*: ≤16 MiB at 2048×1024 (8 entries, 1 byte/px coverage, ~2 MiB each — INFERRED). Small; the
≤128 MiB figure that makes this look important is a 4096² number.
*Verified*: a pair, because either half alone proves nothing. A control resolve that must return the
**same** `ResolvedMask` object (`==` is `===` on that type, deliberately, so identity reads the
cache); then the notification; then a resolve that must return a different one, with the same
coverage bytes. Without the control a resolver that never cached would pass; without the miss an
observer that was never registered would.
*One correction to the entry below*: the app held **three** `addObserver` calls before this, not two
— `OnionSkinSource.swift:936` arrived with `tmp/onion`.
*Why do it anyway*: `MaskResolver.swift:133-135`'s doc comment says the method exists "for a memory
warning", and **every call site in the repo is a test** — verified by grep across the whole tree, and
the app contains exactly two `addObserver` calls, neither of them this one. Its real value is closing
a documented lie, not recovering bytes. This is the identical bug class that `PixelOps.swift:145-149`
records having already been found and fixed once. Now also in [BUGS.md](BUGS.md).
*Safety*: `ResolvedMask` is fully re-derivable; two existing observers establish the pattern.
*Verified*: headless — post the notification, assert a fresh resolve.

**7. Merge `tmp/onion`. — ALREADY DONE** (commit `c97ee93`, "Close out tmp/onion"). `OnionSkinKey`
is on `main` (`CanvasView.swift`), as is `OnionSkinSource.swift` with its own memory-warning
observer. Nothing was rebuilt; the item was checked before anything was written, which is what the
plan asked for.
*Note that survives*: this is a fifth static memory budget on top of the four in item 13, and that
reconciliation is still owed.

### Tier B — measure before building

**8. Add a 2048×1024 case to the vector-vs-raster preview perf test. — SHIPPED 2026-08-20**, as its
own commit ahead of item 11 so the baseline exists in history whatever happened to the risky half.
One more call to `costs(at:)` inside `testTheLayeredLiveStrokePreviewCostsWhatTheRasterPathCosts`,
which measured 2048² and 4096² and nothing between.
*What it replaced*: the two-point linear fit `fixed + k·area` that §1 and §2 item 6 both leaned on,
which predicted ~10.2 ms/dab at the owner's canvas. Measured: **8.0 ms** on the simulator, for the
code as it stood before item 11. See item 11 for the table and for what the simulator is and is not
worth on this particular path.
*Still device-only, in one respect.* The original entry said a simulator figure was worthless here.
That was too strong and item 11's before/after shows why — this path is CPU-side, and the simulator
lands within 14% of the iPad 9 on it. What genuinely still needs the owner's hardware is the *frame
rate* claim: whether 17 fps is now something else on their 4096² document. Nothing here can answer
that, and no arithmetic over these numbers should be presented as if it had.

**9. Instrument project open, then move its decode off `@MainActor`. — ALL THREE STAGES SHIPPED,
2026-08-20.**

**Every figure below is MEASURED on `perf9-1`** — an iOS 26.5 simulator (iPad Pro 13-inch M4) on the
8-core MacBook, **Debug** build, CoreGraphics backend, the owner's 2048×1024. Two provenances are
involved and they are kept apart. The *before* row was taken at **96.7% idle** with no other
`xcodebuild` and no other booted simulator; the *after* rows come from two runs at **79–81% idle**,
also with no other `xcodebuild` and no other booted simulator. **The two are comparable, and that is
checkable rather than asserted**: the thumbnail walk is unchanged code and reads 96.3 ms in the
before run against 90.1/92.1 ms in the after runs — 5%, which is the error bar on everything here.

**(a) The instrument, and the answer to §6's oldest question.** `ProjectStore.LoadProfile` splits one
`load(from:)` into the per-cel decode and `regenerateAllThumbnails()` and carries the cel count, so a
figure can be scaled to a document of another size; `PerfBaselineTests.testWhatOpeningAMultiCelProjectCosts`
writes a four-layer, eight-cel-per-layer document with real ink on every cel, saves it, and opens it
back. **Opening a 32-cel project cost 303.6 ms** — **207.3 ms** of decode and **96.3 ms** of
thumbnails, **9.5 ms per cel**.

**So it was neither 200 ms nor 4 s: it was about a second for a hundred cels** (INFERRED at that
per-cel rate, which is what the loop bound makes linear), or ~1.2 s on the owner's iPad 9 at §1's
~1.3× (INFERRED). Nearer the bottom of the guessed range than the top — and **the thumbnail walk was
a third of it**, which is what made (c) worth building rather than an afterthought.

**(b) The fan-out is parallel, and off main for the gallery.** `PixelOps.parallelMap` is the one
primitive for the two per-cel walks, which are the same walk; `ProjectStore.loadInBackground` runs
the decode on a queue of its own so the spinner item 2 shipped can animate rather than merely have
been drawn. `load(from:)` still blocks, for the twenty-odd tests that read the result on the next
line.

| fan-out, alternated serial/parallel in one run | serial | parallel | |
|---|---|---|---|
| decode, 32 cels | 162.0 ms | **41.6 ms** | **3.89×** |
| flatten (`renderSources`' walk), 6 cels | 58.9 ms | **15.0 ms** | **3.92×** |

Peak footprint over the decode is **349 → 373 MB**, +7%: both walks retain every texture they build,
so the fan-out must not multiply what a load holds, and `parallelMap` drains an autorelease pool per
iteration so a worker's temporaries cannot accumulate. That is asserted, not just reported.

**`renderSources`' 78.2 ms is now ~22 ms, and the same test's own composites prove the machines are
comparable.** Re-taking item 4b's table: snapshot cold **78.2 → 23.9 / 21.2 ms**, while `full`
11.0 → 11.4/11.5, `below` 6.7 → 6.6, `above` 4.5 → 4.4 — three unchanged terms within 4%. So **~56 ms
of main-actor work leaves every playback or scrub tick on which the playhead moves to a new frame.**

**Every figure above is the simulator, and on the owner's actual iPad the flatten fan-out is worth
1.41×, not ~3.9×.** MEASURED 2026-09-02, iPad 9th generation, Release, iOS 26.5.2, from a device run
of `PerfBaselineTests`: `testTheSnapshotFanOutIsSpreadOverCoresRatherThanWalkedSerially` reports
**serial 22.0 ms against parallel 15.6 ms over 6 cels at 2048×1024**, with
`activeProcessorCount = 6`. The A13 is two performance cores and four efficiency ones, so the count
is not the speedup — the 3.89×/3.92× above are what a simulator's six equal host cores give, and
nothing on the device reproduces them. **Do not quote the ~3.5× reading anywhere as a device
figure.**

The reading is not that the fan-out was a mistake — 6.4 ms a tick is real and it cost one primitive —
but that it never removed the term, and RENDER.md stage 2 does: the whole flatten now resolves on
`CanvasView.sandwichQueue`. `renderSources` no longer exists as one function; its two passes are
`CanvasManager.leafSnapshots` (main actor, O(layers), no pixel) and `FrameRecipe.resolveSources`
(the fan-out, on whatever queue resolved the recipe). **The device number that sizes stage 2 is the
snapshot itself: `snapshotCold` 36.3 ms against a 41.6 ms frame budget**, 87% of a frame on the main
thread at pen-up, plus a 70.3 ms committed re-render in front of it.

**(c) The gallery's open no longer waits on thumbnails.** The cels arrive with `thumbnail == nil` —
the placeholder already existed, since `TimelineTrackView`'s cell hides its image view when there is
none — and `CanvasManager.backfillMissingThumbnails()` fills them in a layer at a time, off the main
actor, installing each batch in one main-actor turn.

| what the artist waits for, 32 cels at 2048×1024 | before | after |
|---|---|---|
| decode | 207.3 ms | **53.5 ms** (cold, gallery path) |
| thumbnails, inline | 96.3 ms | **0** |
| **total** | **303.6 ms** | **53.5 ms** |
| per cel | 9.5 ms | **1.7 ms** |
| thumbnails, after the canvas is up | — | 23.8 / 24.3 ms |

**5.7× on the wait itself**, and the thumbnail work that remains is 3.8× cheaper too because the
backfill uses the same fan-out. At a hundred cels that is **~0.95 s → ~0.17 s** (INFERRED, linear in
cel count).

**Two honest qualifications.** The 3.9× is on **8 cores**; the owner's iPad 9 is an A13 with 2
performance and 4 efficiency cores, so expect meaningfully less there — the shape of the win
transfers, the multiplier does not (INFERRED). And the first load in a process faults in a fresh
canvas-sized bitmap per cel: cold is **53.5 ms** against **39.4 ms** warm on a quiet machine, about
1.4×. Under host load that same gap read ~280 against ~130 ms, which is why every figure here says
what the machine was doing.

*Safety*: (a) was test-only. (b) preserves cel order explicitly rather than by completion order —
`activeCelIndex` scans that order — and `LoadProfile.decodedOnMainThread` makes the threading claim a
test assertion rather than a doc comment. (c) is arranged around a **stale** thumbnail rather than a
missing one: missing is loud, stale is a picture of the drawing as it was before a stroke, so every
install re-resolves layer and cel by id and compares a `LayerContentVersion` captured *before* the
render against the live one.

**Confirmed on the owner's iPad 9, 2026-08-21, Release build `38e22c6`: "no issues."** Both the
opening wait and (c)'s deliberate behaviour change — cel blocks arriving blank and filling in —
were checked together and read as loading rather than as broken. Accepted as designed.

**10. Measure the Mode 3 eraser (`cutToIntersection`) live-drag cost. — HISTORICAL BASELINE, MEASURED 2026-08-20.**
`recordVectorSample` calls `resolveIntersectionCut` on **every** sample
(`StrokeCanvasView.swift:905-923`, the call at `:921` — line numbers moved since this item was
written, the mechanism did not); on a cut, `VectorCanvas.cutToIntersection` calls `invalidate()`
(`VectorLayer.swift:652` → `:389-393`), nilling the cached image. The measured path then re-stamped
every stored stroke in the layer through `BrushStamper`. Its cost was O(total dabs), completely
independent of canvas resolution.
*Why it is here at all, honestly stated*: this item's original motivation was that it was the leading
hypothesis for why the owner's 17 fps report did not fit the ~98 fps the area model predicts at
2048×1024. **That hypothesis is no longer needed** — the report was taken at 4096² (§6), and the area
model holds. What survives is narrower and still true: an O(total dabs) cost on a per-sample path is
structurally invisible to every area-scaled benchmark in the repo, and nobody had ever looked at it.
*The number.* `testCutToIntersectionLiveDragCostPerSample` (new, `PerfBaselineTests.swift`) reuses
`eraseScenePaintStrokes()` unchanged — the same 200-stroke, ~150-element-after layer
`testEraseHeavyVectorLayerCostAndMemory` measures — and drives a dense 334-sample vertical drag down
one column (every 6pt, denser than any hand-authored gesture fixture in this file, matching a real
touch stream) through `VectorCanvas.cutToIntersection` and `VectorEraser.IntersectionDriver`
verbatim, timing `render()` after every sample and bucketing by outcome.
**MEASURED, iOS 26.5 simulator (`perf1012-1`, iPad Pro 13-inch M4 simulated), CoreGraphics
(`VectorCanvas.render()` always uses `UIGraphicsImageRenderer` — this path has no Metal variant to
pin), isolated run (`-only-testing` for this one test, no other `xcodebuild` process alive per
`pgrep`, though general Mac CPU was 14–60% idle rather than fully quiet — three other agents were on
this Mac in adjacent worktrees running non-`xcodebuild` work):**

| outcome | mean `render()` cost | count of 334 samples |
|---|---|---|
| `.missed`/`.unchanged` (cache hit) | **0.0 ms** | 284 |
| `.cut` (cache invalidated, full re-stamp) | **94.6 ms** | 50 |

A same-scene run inside the full fast-tier suite (contended — queued behind other agents' builds)
read 114.7 ms for the same 50-cut bucket, corroborating the same order of magnitude under worse
contention; the isolated 94.6 ms is the more trustworthy of the two and is what the table reports.
Take this as an order-of-magnitude figure, not a decimal-precision one — the machine was not the
96.7%-idle standard item 4b's table used, and this path was not re-taken idle before writing it down
given the queueing three concurrent agents already imposed.
*What it means at the measured baseline*: a cache hit is free; explicitly requesting a render after
a cut costs essentially the whole re-stamp of a ~150-element layer, ~95 ms, on a canvas-resolution-
independent path. The harness paid it 50 times in 5.2 s of simulated dragging; this measured the
renderer cost of the former per-cut base request, not the current replacement-window candidate.
*Current candidate*: the ordinary single-cel path can present each committed cut through the existing
bounded replacement window and skip the full-base request while that window covers measured damage.
This source candidate is not yet compiled, run, or performance-qualified; it makes no speedup or
crash-cause claim. Universal erase and stale/refused-window cases retain the full-render path.
*Scope*: 94.6 ms per explicitly requested cut render was four times the whole cold sandwich rebuild
at this historical baseline. The window candidate's draw work and current-source cost have not been
measured, and this baseline does not establish a physical crash cause.
*Verified*: `testCutToIntersectionLiveDragCostPerSample`, `PerfBaselineTests.swift`.

**17. Mode 2/4 live preview — bounded ordered display-list rendering.** Source work now presents the
post-edit native vector list through the admitted eraser damage window. The earlier span-and-cap
scratch benchmark measured a removed flattened implementation and is no longer a valid cost result;
`PerfBaselineTests.testCutPointsBoundedNativeWindowPreviewCostPerSample` now reports per-sample time,
window pixels and bounded dabs for a 200-stroke scene without a timing cap. It also asserts committed
pixel parity and no full-canvas or duplicate raster scratch. The new measurement has not yet been run;
a fresh device profile remains to be recorded after root-level validation.

**15. Instrument the save the gallery waits on, then fan its encode out. — BOTH STAGES SHIPPED,
2026-08-20.** The other half of "leaving to the gallery takes ~3 s"; §6 asked for exactly this run
and had asked since the document was written.

**Every figure below is MEASURED on `save-gallery-1`** — an iOS 26.5 simulator (iPad Pro 13-inch M4)
on the 8-core MacBook, **Debug** build, CoreGraphics, the owner's 2048×1024, raster-only cels with
real ink. Before and after were taken **minutes apart on the same idle machine**: `pgrep -fl
xcodebuild` empty both times, `top` at **93.7% idle** before and **93.3%** after (one other agent's
simulator was booted and idle). The `deviceName` in both xcresults is `save-gallery-1`, not a clone.

**(a) The instrument, and the answer.** `ProjectStore.SaveProfile` splits one `save(_:to:)` into the
main-actor snapshot, the per-cel walk (with the PNG encode and the file I/O summed separately inside
it), and the atomic-swap machinery, and carries `celCount` and `pngsEncoded` so a figure scales to a
document of another size. `PerfBaselineTests.testWhatLeavingToTheGalleryCosts` sweeps **three** cel
counts, because the claim under test is a slope.

| leaving the editor, 4 layers at 2048×1024 | 8 cels | 16 cels | 32 cels |
|---|---|---|---|
| **what the artist waits for** | **126.1 ms** | **270.3 ms** | **480.3 ms** |
| ms per cel | 15.8 | 16.9 | 15.0 |
| snapshot, on the main actor | 2.8 | 3.2 | 2.5 |
| per-cel walk | 117.1 | 242.5 | 467.3 |
| — of which `pngData()` | 114.2 | 235.7 | **455.2** |
| — of which `Data.write` | 2.7 | 6.4 | 11.7 |
| validate + stash + rename + prune | 3.7 | 6.9 | 7.8 |

**§1's claim is confirmed, and sharpened.** The cost *is* O(cel count): 15.0–16.9 ms a cel, flat
across a 4× range of documents (a second run on a busier machine — 64% idle — read 15.8/15.1/15.2,
which is the error bar). And it is **95% one call**: `pngData()` is 455 of the 480 ms, the file I/O
everyone assumes a save is bounded by is **2%**, and the whole atomic-save machinery §5 warns not to
rearrange is **1.6%**. The main-actor snapshot after item 5 made the tile 320×160 is **2.5 ms** —
the thumbnail half really is finished.

**So the owner's "~3 s" looked like arithmetic, not a mystery**: 15.0 ms a cel is **~1.50 s at a
hundred cels** and **~1.95 s on their iPad 9** at §1's ~1.3× (both INFERRED, linear in cel count).
Three seconds looked like a ~150-cel document on that device.
**Refuted, 2026-08-21 — item 14's direct read of the owner's device found 1–4 cels a project, not
~150.** So the ~3 s report is *not* explained by cel count after all, and whatever caused it is
unexplained. It is moot in practice: the fan-out below has since shipped in Release on the owner's
iPad, and they report leaving the gallery **instant**.

**(b) The fan-out.** It is `decodeCels`' problem pointing the other way, and it takes the same fix:
`writePackage` flattens the cel tree across layers, runs `writeCel` through `PixelOps.parallelMap`,
and rebuilds the manifest's cel order from the job list rather than from completion order.

| what the artist waits for | 8 cels | 16 cels | 32 cels | at 100 cels (INFERRED) |
|---|---|---|---|---|
| serial | 126.1 ms | 270.3 ms | 480.3 ms | ~1.50 s |
| over cores | **72.4 ms** | **65.2 ms** | **117.1 ms** | **~0.37 s** |
| ms per cel | 9.1 | 4.1 | 3.7 | |

**4.1× on the wait itself at 32 cels, and the proof is not that table.** Two arms alternated three
times each inside one test — the only comparison a machine that hosts several suites at once cannot
distort — read **500.3 ms serial against 96.2 ms parallel, 5.20×**, at 283.8 vs 284.3 MB peak (+0.2%:
a PNG per worker, not a bitmap per worker). `activeProcessorCount` was 8.
**The control is the two phases this did not touch**: the snapshot reads 2.5 → 2.2 ms and the atomic
swap 7.8 → 7.4 ms across the two runs, so the machines are comparable.

**One number goes the wrong way, and it is worth stating rather than hiding.** `pngData()` **summed
across workers** rises from 455.2 to 734.4 ms at 32 cels — spreading an encode over eight cores makes
each worker's own encode slower, because they contend for memory bandwidth. The wall clock is what
the artist waits for and it fell by 4×; the CPU-seconds bill rose by 1.6×, which on a battery-powered
device is a real if minor cost.

**The qualification is item 9(b)'s, unchanged.** The 5.2× is on **8 cores**. The owner's iPad 9 is an
A13 with 2 performance and 4 efficiency cores; the shape of the win transfers and the multiplier does
not (INFERRED). A hundred-cel save on that device is somewhere between 0.4 s and 1 s, and **nobody
has measured it there** — see §6.

*Safety*: (a) was instrumentation only. (b) changes **nothing about what is written** — the same
bytes to the same files, named after cel ids that are UUIDs, from `UIImage`s that are immutable and
one per worker. The failure a fan-out could introduce is a manifest assembled in completion order,
which would shuffle an artist's drawings between frames while still validating and loading; the order
is reconstructed from the job list, and `ProjectSaveLogicTests.testEveryCelsPixelsAndOrderSurviveTheParallelWrite`
pins it by giving every cel a dot at a position derived from its own index. Nothing covered that
before: every other round-trip test in that file reads `cels[0]`, and one cel per layer cannot show
an ordering.

**The memo this item declined was built for the autosave on 2026-09-17** — §19 and §5's entry.
Skipping the encode for a cel whose pixels have not moved is the data-loss class of risk, and the
owner's *"leaving the gallery is instant"* (Release build `38e22c6`, iPad 9, 2026-08-21) meant one
save per exit did not need it; a save every thirty seconds did. `SaveProfile.pngsReused` is the
counter it moves, and the second pass of `testWhatLeavingToTheGalleryCosts` is where it moves.
*Verified*: `testWhatLeavingToTheGalleryCosts`, `testSavePngEncodeFanOutIsWorthIt`
(`PerfBaselineTests.swift`), `testEveryCelsPixelsAndOrderSurviveTheParallelWrite`
(`ProjectSaveLogicTests.swift`).

### Tier C — real, recorded, not urgent

**All four were closed 2026-08-20 — 11 and 12 shipped, 13 shipped, 14 measured and declined — and
with them the whole programme.** Fifteen items: thirteen built, item 10 measured and deliberately
left alone until the eraser rewrite settles, item 14 measured and declined at the time.
**The device pass landed 2026-08-21** — items 9, 11, 13 and 15 are now confirmed on the owner's own
iPad 9 in Release, not merely on the simulator; see each item and §6. **Item 14 alone was re-opened
by the owner's answer on what a real document is meant to hold, then re-scoped by a direct read of
the owner's actual device data** — its own entry below is rewritten in full; the cheap half it turned
up is the one thing left queued from this whole programme.

**Item 16 was added afterwards and did not come from this ranking at all** — the owner reported it
off their own iPad on 2026-08-21, on a path nothing here had ever looked at. That is worth recording
next to a programme that closed itself: the ranking above was built by reading code and reasoning
about canvas area, and a ~100 ms per-touch-move path on a tool the artist uses constantly was
invisible to all fifteen items — then found in four seconds by someone dragging something. Item 10
already says why an O(elements) cost on a per-input-event path is invisible to every area-scaled
benchmark in this repo. This is the second time that sentence has turned out to be true.

**11. Give the `.overlay` vector scratch its own layer. — SHIPPED 2026-08-20** (`VectorPreviewPlan`,
`StrokeCanvasView.scratchView`). The `.overlay` branch flattened the committed render and the live
scratch into a fresh canvas-sized bitmap on every touch-move; `scratchView` is a sibling
`UIImageView` above the base one, and Core Animation composites the two — which it was doing to the
result anyway. Three of the four canvas-sized operations are gone: the allocation and both blits.

*Win — MEASURED, simulator/CoreGraphics, per dab, before → after.* Taken 2026-08-20 on this Mac with
**93.6% idle CPU and no other `xcodebuild` running**, which is stated because three sessions were
working this repo that night and CLAUDE.md records that contention here does not slow a suite down so
much as make it **return wrong answers**. Both shapes are measured **in the same run seconds apart**
rather than across two commits, so the ratio is immune to the machine drifting between them.

| canvas | raster path | `.overlay` before | `.overlay` after | speedup |
|---|---|---|---|---|
| 2048×1024 (the owner's) | 2.1 ms | 8.0 ms | **2.2 ms** | 3.6× |
| 2048×2048 | 2.4 ms | 16.1 ms | **2.5 ms** | 6.6× |
| 4096×4096 (the 17 fps report) | 3.6 ms | 47.1 ms | **3.9 ms** | 11.9× |

The after column *is* the raster column, within 5%, which was the whole claim: what is left is
`scratch.renderToUIImage()` and a memo hit. This path's own fps ceiling at 4096² goes **21 → 253**.

*Reproduced.* A second run an hour later, inside the whole fast tier rather than alone, on the same
device at 96.7% idle: 7.4 → 2.2, 14.3 → 2.4, 44.2 → 3.2 ms, ceiling 23 → 309. Every figure is within
8% of the table and the two runs disagree about nothing. Recorded because this repo has been burned
by single readings, and because a ratio that survives being measured twice under different loads is a
different kind of claim from one that has not been.

*Two things this did not say, and the first is now closed.* It was not a device figure — **a Release
run on the owner's iPad is what closes it, and it was the one thing this item still owed; it is now
paid, 2026-08-21.** The owner, on their iPad 9, Release build `38e22c6`: *"17fps is gone, good job. 4k
screen displays full 60fps when painting."* Item 11's simulator ceiling at 4096² was 21 → 253 fps; the
device confirms the ceiling now sits above the display's 60 Hz. And it is still not a frame rate on
its own: it is one term of a frame, and items 4, 5 and 9(b) are the others.

*What the simulator turned out to be worth here, which is more than §5 would lead you to expect.* The
before column is measurable against [BUGS.md](BUGS.md)'s device numbers, because it is the same code
path: 47.1 ms simulator against **53.8 ms** device at 4096², and 16.1 against **16.4** at 2048². So
on *this* path the simulator lands within 14% and 2% of the iPad 9 — because the cost is CPU-side (an
allocation and two blits) with no GPU in it, which is exactly the condition §5's "the simulator
misreports GPU cost by more than 10×" does not cover. Do not generalise it: it is a fact about a
CPU-bound path, not a new device factor, and §1's ~1.3× still governs compositing work.

*And it retires the fit.* §1 and §2 item 6 extrapolated ~10.2 ms/dab at 2048×1024 from two points.
Item 8's third point measures the same shape at **8.0 ms** on the simulator. The fit was in the right
place and slightly high; the paragraphs that leaned on it are left standing rather than rewritten,
because the number they used is now history either way.

*Risk, and how it was discharged.* This was the highest-risk item on the board and the reasoning
stands: [BUGS.md](BUGS.md) calls this the most gesture-sensitive code in the app, and `.replacement`
(Mode 1) and `.none` (Modes 2/3) were **already** one-operation paths where a regression is not slow
ink but an eraser that shows nothing until lift. Neither gained an operation here — both took an
identity-guarded `showScratch(nil)`, a pointer comparison. (`.replacement` shows its punched window
through the scratch layer since `StrokeScratch`, over a base with that rect masked out; `.none` still
takes the pointer comparison.) Three things pin it: `VectorPreviewPlan`
has **no case that can express the old composite**, so reintroducing it means changing the type;
`VectorPreviewPlanLogicTests` walks all twelve (role × scratch × interpolation) inputs in the fast
tier; and the full UI suite ran clean, with `VectorEraserUITests` asserting `.replacement` publishes
more than one live frame, `.none` publishes zero, and — new — `.overlay` publishes more than one, the
only observable difference between a scratch layer that follows the pen and one stuck on touch-down.
*Sequencing*: item 8 landed first, as its own commit, so the baseline exists in history independently.

**12. Purge the compositor and flatten caches on backgrounding, not only on a memory warning. — SHIPPED, 2026-08-20.**
`MetalCompositor.swift`'s own doc comment names the exact scenario — caches "sit at their
high-water mark … against a document nobody is looking at" when the artist switches apps — and then
(before this change) subscribed only to the one event the owner reports never arriving. Two
`didEnterBackgroundNotification` observers now call the same `purge()`/`removeAll()` that already
existed for the memory-warning case: `CompositorMetalEngine.init` (`MetalCompositor.swift`, right
after its existing memory-warning observer) and `PixelOps.RasterizeCache.init`
(`PixelOps.swift`, same spot) — both caches item 12's win figure names, not just the Metal one.
*Re-verified before writing, as asked, because a similar claim was off by one the day before this
one*: `grep -rn "didEnterBackgroundNotification" --include="*.swift" .` returned zero matches before
this change. `grep -rn "addObserver"` returned exactly four — `OnionSkinSource.swift:936`,
`MetalCompositor.swift:386` (the existing memory-warning one), `MaskResolver.swift:281`,
`PixelOps.swift:168` (the existing memory-warning one) — consistent with item 6's correction that the
app held three before *its* addition, plus `MetalCompositor`'s own. **The "no `didEnterBackground`
observer anywhere" claim held.** It now holds six: the four above plus the two new ones.
*A note on scope*: item 12's brief named only `MetalCompositor.swift`, but its own win figure
(384 MiB) is 192 MiB Metal **plus** 192 MiB flatten memo — the memo is `PixelOps.RasterizeCache`, a
different file. Purging only the Metal half would have shipped half the doc comment's promise and
half the win figure, so `PixelOps.swift` was touched too; the change there is the same three-line
shape as the existing memory-warning observer immediately above it.
*Win*: up to ~384 MiB off the background resident footprint (192 MiB Metal + 192 MiB flatten memo,
both device-derived so both at full size here). **Still INFERRED** — the budgets and the (now fixed)
missing observer are READ/shipped; real cache occupancy in a live session was not measured, and this
change does not measure it either.
*Why it moved down, and stays down*: this was sized against the jetsam hypothesis, and **the owner's
answer disconfirmed it** (§2 item 1, §6). It ships as cheap hygiene whose own doc comment already
promised the behaviour — a smaller background footprint is still the right thing on a 3 GB device —
**and this no longer buys a fix for a bug anyone has.** Nothing about shipping it changes that framing.
*Safety*: `purgeLocked()` is documented "correctness-neutral by construction"; the cost is one cold
composite on return. MEASURED at 2048² on the iPad 9: a six-layer sandwich rebuild is 108.1 ms cold
against 54.8 ms warm on Metal (`Compositor.swift:36-37`), so about **53 ms of one-time cost** on the
frame after a return.
*Verified*: `testEnteringBackgroundPurgesTheUploadCacheAndTheRasterizeCache`
(`CompositorParityLogicTests.swift`) — headless, a control/post/assert pair for *each* cache (either
half alone proves nothing: without the warm step a cache that was never populated would pass for
free; without the post step an observer that was never registered would too). Warms
`CompositorMetalEngine`'s upload cache via a real `MetalCompositor.composite(_:)` and the flatten memo
via `PixelOps.rasterize(cel:canvasSize:)`, asserts both non-empty, posts
`didEnterBackgroundNotification`, asserts both empty. `CompositorMetalEngine.uploadCacheEntryCount`
(new, alongside the existing lifetime `uploadCacheCounts`) and `PixelOps.rasterizeCacheBytes`
(existing) are what the test reads. Skips if no Metal device is available in the test process.

**13. Device-scale `UndoHistory.maxCost`, and reconcile the four static budgets. — SHIPPED
2026-08-20** (`UndoBudget` in `UndoHistory.swift`, the subscription in `CanvasManager.init`,
`MaskResolver.cacheEntryLimit`, `MemoryBudgetLogicTests`).

**The budget is now the device's, on the rule the item named.** `UndoBudget.maxCostBytes(physicalMemory:)`
is `min(max(physical / 16, 64 MiB), 768 MiB)` — `CompositorBudget.textureBudgetBytes`'s arithmetic
character for character, deliberately written twice rather than called, because `CompositorBudget`
carries `budgetOverrideBytes` and an undo budget that moved whenever a compositor test set it would be
a genuinely nasty coupling. `testTheThreeLargeBudgetsRunOnOneRule` pins the two equal on every device,
so the duplication is loud if anyone edits one.

**And there are five budgets, not four** — item 7 found the fifth and left the reconciliation owed.
**Since risen to seven** — RENDER.md §5 stage 7 added `VectorRenderCache` and the fill session
(`MetalFillSession`), both real bytes the app was already holding with nothing declaring them; the
table below is not re-derived here (TODO(45), 2026-09-11) — see `MemoryBudgetLogicTests
.testTheSevenBudgetsSumToLessThanTheJetsamCeilingOnTheOwnersDevice`, renamed from `testTheFive…`, for
the current seven terms and sum. Here are the original five at the owner's 2048×1024 on the owner's
iPad 9, before and after:

| budget | what it holds | rule | before | after |
|---|---|---|---|---|
| `CompositorBudget.textureBudgetBytes` | GPU pool, effect intermediates, upload cache | `physical / 16` | 192 MiB | 192 MiB |
| `PixelOps.rasterizeCache` | CPU flattens, one memo before upload | borrows the line above | 192 MiB | 192 MiB |
| **`UndoHistory.maxCost`** | **before/after snapshots — user data** | **was a literal, now `physical / 16`** | **300 MiB** | **192 MiB** |
| `MaskResolver.cache` | resolved coverage, 8 entries at 1 byte/px | entry count | ~16 MiB | ~16 MiB |
| `OnionSkinBudget.residentBudgetBytes` | reduced ghost sources plus composite | flat literal | 64 MiB | 64 MiB |
| **sum** | | | **764 MiB** | **656 MiB** |

At 4096² only the mask row differs — 8 × 16 MiB = 128 MiB rather than 16, so the sums are 876 and
768 MiB (these two figures are this original five-budget table's own, now superseded by the seven-
budget sum above). Every figure in that table is INFERRED arithmetic over the constants, and
`testTheSevenBudgetsSumToLessThanTheJetsamCeilingOnTheOwnersDevice` (renamed from `testTheFive…`;
TODO(45)) asserts the whole row rather than reciting it.

**The one story they tell.** The three that are big enough to matter run on one rule, a sixteenth of
the device each. The two that do not scale say why they do not: a mask cache is bounded by how many
distinct masks one frame can plausibly carry and an onion budget by how soft a ghost may be, and
neither becomes a different question on a bigger iPad. What changed is that undo used to be the
**largest single budget in the app** — 300 MiB against 192 apiece for two caches sized from a measured
crash table — with nothing behind the difference but the literal somebody typed.

**Two honest qualifications on the ~700 MiB arithmetic this item was built on, and the second is now
corrected rather than merely a caveat.** It is five *ceilings* added together and nothing has ever
observed them full at once — item 14's rewrite finds four of the five cannot be reached at all at
2048×1024, so a defensible steady state is **~250–450 MiB**, not 656, and adding the full sum to a
cel-residency figure double-counts headroom that was never gone. And this was never the app's whole
memory story anyway: a drawn raster cel is **6.558 MiB resident, measured** (not 6.6, not "MB" —
see item 14), so a document large enough to matter is **more than these five budgets together, and
unbudgeted regardless of which of the two totals above is used.** The reconciliation's real finding
stands: the budgeted half of the app is the smaller half.

*What the cut costs the iPad 9, stated rather than glossed, because a regression in undo is one the
owner feels the same day.* It is 300 → 192 MiB there. In the two units that matter, MEASURED
2026-08-20 on `tierc-1` (iOS 26.5 simulator, iPad Pro 13-inch M4, Debug, machine 95.9% idle with no
other `xcodebuild` running), `testManySmallStrokesAllStayUndoableWithinTheBudget`:

| step | cost | at 300 MiB | at 192 MiB |
|---|---|---|---|
| small freehand stroke (cropped dirty rect) | **17,680 bytes** MEASURED | ~17,800 | **~11,400** |
| canvas-spanning stroke at 2048² | **24.9 MB** MEASURED | 12 | 7 |
| whole-cel operation at 2048×1024 (fill, clear, insert, bake) | 16 MiB INFERRED (`w·h·4` twice) | 18 | **12** |

**So for freehand drawing the cut is inert** — eleven thousand strokes is not a session — and it bites
only on whole-cel operations, 18 → 12. The cut is also self-targeting: it can only bite in a session
that has already retained 192 MiB of history, which is the session nearest the ceiling anyway.

*The pressure valve, which is what makes the smaller ceiling a net improvement rather than a
trade.* Undo was **the only one of the five with no response to a memory warning at all** — the two
large caches and the mask cache each drop wholesale, and this one sat at its high-water mark.
`trimUnderMemoryPressure()` lowers the budget to half, runs the ordinary `trim()`, and puts the budget
back, so the bytes come back now and depth grows again as the artist works; leaving it lowered would
turn one transient warning into a permanently shallow history. It trims the **oldest** and never
clears, because a cache entry costs one recomputation and an undo step costs work the artist cannot
get back. On the iPad 9 that is 96 MiB retained — six whole-cel operations — against 300 MiB that
previously could not give back a byte.
**Ruled by the owner, 2026-08-21: both constants are right.** 192 MiB of budget (~12 whole-cel
operations) and trimming to half on a memory warning (~6) are no longer guesses dressed as constants
— they are OWNER-STATED decisions, and the open question in §6 that asked for this is closed. A real
session's actual `currentCost` is still unsampled, but the ruling does not wait on it: the owner has
judged the sizing adequate directly rather than by having it measured and shown to them.
*Safety*: pure logic, fully headless, plus one Combine subscription. The subscription is `cancellables`
rather than the caches' `addObserver` block on purpose — those three are process-lifetime singletons,
but a `CanvasManager` is per-document and the test target builds dozens, so an unremoved observer
token would leave a dead closure behind for every document ever opened.
*Verified*: nine cases in `MemoryBudgetLogicTests` — the rule against `CompositorBudget`'s on five
device sizes plus both clamps and a monotonicity check; the five-budget sum; the pressure trim as a
**pair** (a control history inside the pressured budget that must lose nothing, then one at the budget
that must lose exactly half and keep its newest step); that redo is untouched; that the budget is
restored and the history grows back; and the wiring, where a real `CanvasManager` is posted the
notification and `canUndo` must still be right afterwards.
*Note that survives*: freehand strokes are stored as cropped dirty rects
(`StrokeCanvasView.swift:528-555`), which is why the small-stroke row above is 17 kB and not 16 MiB.
Whether a real session reaches any cap is **still unmeasured** — see §6.

**14. Bound raster-cel residency. — RE-OPENED 2026-08-21 on the owner's answer, then RE-SCOPED
2026-08-21 on a direct read of the owner's device. The expensive half stays DECLINED; the cheap half
SHIPPED 2026-08-22.**

`RasterLayerTexture.init` allocates a full canvas-sized `CGContext` and draws the decoded PNG in
whenever an image is passed (`:196-203` → `:235-247` → `:218-231`), and `load` does this for every cel
of every layer. There is no eviction of any kind — unlike the vector tier's
`evictDistantVectorRenderCaches` (`CanvasManager+Interpolation.swift:489-511`, capped at 12 cels).

**The number, still standing.** `PerfBaselineTests.testWhatOneDrawnRasterCelCostsResidentAtTheOwnersCanvas`
builds inked cels one at a time and differences `phys_footprint`, in two equal halves so the slope can
be checked for flatness rather than assumed. **MEASURED on `tierc-1` (iOS 26.5 simulator, iPad Pro
13-inch M4, Debug), 24 cels at the owner's 2048×1024:**

| | |
|---|---|
| per drawn cel, first half / second half | **6.6 / 6.6 MiB** |
| the arithmetic this item was sized on (`w·h·4`) | 8.0 MiB |
| `renderToUIImage()`'s memo, per cel | **0.0 MiB** |

**Taken twice under deliberately different host load and it did not move** — once at 3.7% idle and
once at 95.9% idle, no other `xcodebuild` either time, 6.6 MiB both times. A footprint *difference*
between two readings seconds apart cancels the host noise that makes milliseconds untrustworthy here.

**Three corrections to the arithmetic built on that number, verified against the tree, and they do not
all point the same way.**

*The unit label was wrong and the slope understates the path that matters.* "787 MB" and "6.6 MiB"
are only mutually consistent at **6.558 MiB** (787 ÷ 120), and both are **MiB**, not MB — the test's
own `megabytes()` helper divides by `1_048_576` and prints the literal string `"MB"`. And 6.558 MiB is
the *stamping* path: `inkOneCel` (`PerfBaselineTests.swift:2800-2814`) draws three sine strokes that
touch roughly 82% of a cel's rows. **The *load* path has never been measured, and it touches every
row**: `RasterLayerTexture.setContents` (`RasterLayerTexture.swift:231-247`) runs `ctx.clear(full)`
then `image.draw(in: CGRect(origin: .zero, size: size))` over the whole canvas rect, so a cel arriving
from a package is the full **8.0 MiB (INFERRED, `w·h·4`, still never measured directly)** — the number
this item was sized on all along, not the smaller one this section reported.

*Item 13's 656 MiB, which this item was weighed against, double-counts headroom that is not gone.*
It is a sum of five *ceilings*, and four of the five cannot be reached at 2048×1024: the compositor's
real occupancy at six layers is 48 MiB against its 192 MiB ceiling (§2 item 1), the onion skin at its
shipped `previousCount = nextCount = 1` holds ~6 MiB against 64, and the mask cache is near 0 without
alpha masks in the frame. **A defensible steady state is ~250–450 MiB**, not 656 (INFERRED, and every
term in it is a ceiling nobody has observed full). Adding the full 656 to a cel-residency figure
overstates what is actually spoken for.

*The owner's real documents were read directly, and they are nothing like the size this item feared.*
An 11-agent scoping pass re-opened this item on the strength of the owner's stated intent (below);
before any of it was built, **the owner's own iPad container was read over `devicectl`.** Across all
25 project packages on the device — live, `Documents/Backups`, and `Documents/Trash` — **the largest
has 4 cels.** The two live projects (`Documents/Projects/Untitled.paintproj`, `Untitled 2.paintproj`)
have **1 cel each**. `Untitled.paintproj`'s own `manifest.json`, pulled off the device: 1 layer,
`'Vector 1'`, `kind=vector`, 1 cel, `startFrame 0`, `frameCount 12` — one drawing held across twelve
frames.

**What the owner actually asked for, and why that does not make the fear real today.** Asked directly
what a real document looks like, the owner's answer, in substance: **100–200 frames on 3–5 layers they
actually draw on — 300–1000 drawn cels.** Label this **OWNER-STATED**, and note plainly that it is an
**intention about the work they mean to do, not a count of cels in any package that exists** — the
device measurement above is what settles which of the two this item should be scoped against. The app
has never once been asked to hold more than 4 cels. This is a *forward* requirement, not a fire, and
item 15's "~3 s gallery-leave" inference of a ~150-cel document is refuted by the same read (§1, §2
item 3) — whatever caused that report, it was not cel count, and the report is moot now that the save
fan-out shipped and reads as instant.

**The expensive half — evicting the primary data, in any form — stays DECLINED, and the reason has
sharpened rather than weakened.** It was declined on 2026-08-20 because the harm to prevent was
unconfirmed; it stays declined now because three independently-scoped designs for the evict-and-
rehydrate contract flip — a frame-distance eviction window backed by the saved package, a sixth
byte-budget with write-back LRU on `CompositorBudget`'s own rule, and deferred ("never-decode")
materialisation — were each traced by adversarial review to a **silent-artwork-loss path in code that
already exists**, independent of whether the owner's future document ever gets built:
- The windowed design's `hasContent` door (`RasterLayerTexture.swift:188-192`) is consulted by
  `flipCanvas` and `setCanvasPadding`, both of which call `history.removeAll()` one line later and
  both of which would, under deferral, read every off-window cel as blank and silently discard it —
  a whole-document loss from one menu tap, invisible until the next autosave rotates the good package
  out of the backup slots.
- The write-back design keys eviction-safety by cel UUID while `applyCelChange`
  (`SelectionModels.swift:487-491`) rebinds cel→texture by version, so a displaced undo texture can
  stay marked "clean" while the file it is meant to be backed by has already been overwritten.
- None of the three is justified by a document that has never existed on this device; none passed its
  own adversarial review even against the document the owner says they intend.

**The cheap half SHIPPED 2026-08-22: a cel that carries no raster content no longer writes, loads or
allocates one.** It is correctness-clean — it removes data that was never used, not data anyone might
still want — it is the largest single term this item can affect for the document the owner intends,
and unlike the contract flip it needed nothing from the thumbnail-persistence precondition item 9(c)
left owed.

*What was actually there, read off the owner's own device 2026-08-22.*
`Documents/Projects/Untitled 2.paintproj` — 3 cels on 3 layers at **2048×2048**, two vector layers and
one raster layer — carried a `<uuid>_raster.png` of **exactly 73,558 bytes on every one of the three**,
and all three were **fully transparent (alpha min = max = 0), including the one on the raster layer**.
So the document paid three canvas-sized PNG encodes per save and three 2048·2048·4 = **16 MiB**
`CGContext`s per load for zero pixels.

*The mechanism, as it was.* `ProjectStore.writeCel` wrote `cel.rasterImage` for **every** cel
unconditionally; `cel.rasterImage` was `cel.raster.renderToUIImage()`, and
`RasterLayerTexture.renderToUIImage()` has a non-optional return — with no backing context it then
**minted** a transparent canvas-sized image and **memoized** it in `cachedImage`, which nothing
dropped. (That half is fixed at the source as of 2026-09-01: a tier with no bitmap answers with a
shared 1×1 and memoizes nothing.) So
merely *taking a save snapshot* allocated 16 MiB per blank cel on the main actor and pinned it for the
session, before the encode this item was named after had even started.

*What shipped, in four parts.*
1. **Save.** `RasterLayerTexture.hasContent` is now internal and is the predicate; `SaveSnapshot.CelContent.rasterImage`
   is `UIImage?`. A blank tier never calls `renderToUIImage()`, so the 16 MiB is not minted at all —
   not merely not encoded. **The predicate is the bitmap existing, never a pixel scan and never a
   stroke count**: `context == nil` implies "no pixels" by construction, which is the direction that
   cannot lose artwork.
2. **Manifest.** One new key, `CelManifest.rasterOmitted: Bool?`. `rasterFileName` **stays
   non-optional** — its absence is what makes PencilKit-era manifests fail to decode, which is what
   has the gallery *skip* those projects rather than open them blank, and that is not this key's
   business to retire. An old build reading a new package ignores the unknown key, finds no file, and
   lands on `decodeCel`'s existing `?? .empty(size:)`.
3. **Validate.** `ProjectBackupManager.validateProject`'s skeleton learned the same key in the same
   commit, and it had to: it gates the atomic swap, so a validator still demanding the file would have
   moved every staged package to Trash *while the save reported success* — silent total loss of every
   edit in an app that looked fine. A package that **names** a raster and cannot produce it is still
   damaged; both directions are pinned by tests.
4. **Load, and the heal.** `rasterOmitted` goes straight to `.empty(size:)`. A **legacy** package still
   has the blank PNG on disk, so after loading one the alpha is scanned **exactly** — byte loop, early
   exit on the first non-zero alpha, no downsampling — and the bitmap released if nothing is there,
   with `strokeCount` back to 0. Without the heal a document that exists today would re-write its
   transparent PNG on every save forever. The 0 also finally lets `Cel.isCertainlyBlank` answer true
   for a reloaded blank cel, so the onion skin skips a canvas-sized draw it used to pay.

*The number.* `PerfBaselineTests.testWhatAVectorOnlyDocumentCostsToSaveAndLoad` — **60 vector-only
cels on 3 layers at the owner's real 2048×2048**, the shape of `Untitled 2.paintproj` scaled to where
the figures read against the noise. **MEASURED 2026-08-22 on the `rasteromit` simulator (iOS 26.5,
iPad Pro 13-inch M4, Debug), three samples each way, alternated against the same binary:**

| | before | after |
|---|---|---|
| package on disk | 6.9 MB | **4.6 MB** |
| of which `_raster.png` | 2.3 MB in **60 files** (34% of the package) | **0 bytes in 0 files** |
| PNGs encoded per save (`SaveProfile.pngsEncoded`) | 60 | **0** |
| save, awaited | 645 / 648 / 540 ms | **188 / 192 / 240 ms** |
| per cel | 10.7 / 10.8 / 9.0 ms | **3.1 / 3.2 / 4.0 ms** |
| `phys_footprint` after a load | 3317.1 / 3317.6 / 3319.5 MB | **1865.1 / 1865.3 / 1865.7 MB** |

**~1453 MB, or ~24.2 MB a cel**, and the footprint readings are steady to under 1 MB across three
samples each way — a memory *difference* in one process cancels the host noise that makes milliseconds
untrustworthy here (§6). 16 MiB of the 24.2 is the `CGContext` arithmetic exactly; the rest is the
decoded `UIImage` the load no longer holds beside it.

**Load wall-clock did not move, and saying so is the point.** Before: 4579 / 4720 / 5577 ms. After:
6183 / 6010 / 4939 ms — two overlapping ranges on a Mac that was at **5.2% idle** while the after arm
ran. This fixture's load is dominated by rasterizing 60 vector cels for their thumbnails, which this
change does not touch. **Read the bytes and the footprint, not the clock.**

*Where it does not help.* A cel whose texture holds an allocated-but-transparent bitmap — one erased
back to nothing, or handed a whole-canvas composite by `bakedRasterTexture` — still reports content
and is still written. That is deliberate: `context != nil` with transparent pixels is the conservative
direction, and the only cost of being wrong that way is one PNG.

**What is still unmeasured, so nothing above reads as more settled than it is:**
- **The real pre-jetsam ceiling on the iPad 9.** The ~1.4 GB figure this item has leaned on traces to
  the word *"perhaps"* in a doc comment (`Compositor.swift:102-103`, *"a device where the whole app
  has perhaps 1.4 GB before jetsam"*), hard-coded once as `1400 * mib` in
  `MemoryBudgetLogicTests.swift:103`. It has never been read off the device.
- **The residency slope on the load path** — see the first correction above; 6.558 MiB is stamping,
  not loading, and the two may not agree.
- **Whether iOS's memory compressor absorbs cold cel residency.** `phys_footprint` counts compressed
  pages at their *compressed* size, and a mostly-transparent RGBA cel is long runs of zeros — exactly
  what a compressor eats first. Every figure in this document was taken on a Mac under no memory
  pressure, where nothing was ever compressed. **This is the one term that can move the whole answer
  by a factor, not a percentage**, and it is untouched by anything in this item.

*Shipped from this item*: the instrument, item 9(a)'s pattern — measure, record, then decide — the
three corrections and the device read above, and, on 2026-08-22, the cheap half. The contract flip is
still not one of them, and the three unmeasured terms above are what would have to be settled before
it could be.

**16. The Move tool's live drag on a vector layer. — MEASURED and FIXED 2026-08-21.** Not from this
programme's ranking: the owner reported it off their own iPad, *"Move is extremely slow, reducing FPS
to 5fps"*, Release build, 2026-08-21.

**It is item 11's trap on the other per-input-event path, and it was worse.** `objectTransformChanged`
fired on every touch-move and did four canvas-sized things per sample:

1. `VectorCanvas.localContentBounds()` — a full rasterize of every element in the layer via
   `renderLocalContent()` (explicitly "not cached"), then `PixelOps.opaqueContentBounds`, a
   several-million-pixel alpha scan. To recompute the box's pivot and size.
2. `setVectorTransform` → `VectorCanvas.setTransform` → `invalidate()`, dropping the render memo.
3. `strokeView.refreshDisplay()` → `render()`, which missed the memo step 2 had just cleared and
   **rasterized every element a second time**,
4. then, because the transform is not the identity, blitted the result through it into a *second*
   canvas-sized context.

`updateTransformOverlay` asked for (1) again on any SwiftUI pass that happened to land mid-drag.

**The number.** `PerfBaselineTests.testWhatOneSampleOfAMoveDragCosts` drives 60 samples — one second
of touch-moves at 60 Hz — over a 12-stroke layer at the owner's **2048×1024**, with the two arms
**alternated inside one run** so the ratio cannot be an artefact of the machine drifting between them,
and a cold `render()` of a second untouched canvas as the **control**. MEASURED on `move-overlay-1`
(iOS 26.5 simulator, iPad Pro 13-inch M4, **Debug**, CoreGraphics — `VectorCanvas.render()` has no
Metal variant), two isolated runs with no other `xcodebuild` alive:

| per touch-move sample, 2048×1024 | run 1 (alone) | run 2 (alone) | run 3 (whole fast tier) |
|---|---|---|---|
| **before** — bounds, transform, render | **107.8 ms** | **96.1 ms** | **99.9 ms** |
| **after** — bounds (memo hit), transform, box layout | **~0.000 ms** | **0.002 ms** | **0.003 ms** |
| implied fps ceiling, before | 9 | 10 | 10 |
| *control*: cold `render()`, untouched code | 41.7 ms | 39.3 ms | 40.0 ms |

**Three readings, and the control spans 6% across all three** while the before arm spans 12% — which
is what says the ratio is about the code and not about the machine. Run 2 was taken at 66% idle with
this branch's own build still ramping and run 3 inside the whole fast tier rather than alone; neither
moved the answer. Recorded as three because this repo has been burned by single readings, and a
figure that survives three different loads is a different kind of claim from one that has not.

**A Debug simulator reading 9–10 fps against the owner's 5 fps in Release on an A13 agrees within a
factor of two**, which is not the 2–14% item 11's before-column managed against the device but is as
much as a *frame rate* has any right to claim: item 11 was comparing one term of a frame, and this is
a whole frame with the overlay, the thumbnail debounce and Core Animation in it. Item 11 explains why
even that much agreement should be expected — this path is entirely CPU-side, allocations and
stamping and a blit with no GPU in it, which is the condition §5's "the simulator misreports GPU cost
by more than 10×" does not cover — and the residual is an A13 against an M4, in the direction that
makes the device slower. **Do not read the factor of two as a device multiplier**; §1's ~1.3× still
governs compositing, and one coincidence is not a calibration.

**The finding worth carrying is not the number.** This path was found by an artist dragging
something, on the same build and the same afternoon that confirmed the fifteen-item programme on
hardware. The programme ranked by reading code and reasoning about canvas area, and an O(elements)
cost on a per-input-event path is invisible to both — exactly as item 10 says of the Mode 3 eraser,
and this is the second instance of that sentence being true.

**The fix is two halves, and the second is item 11's lesson rather than a new idea.**

*(a) The bounding box is memoized on content, not on the render.* `VectorCanvas` grows a
`contentVersion` that every mutation of `_elements` bumps and `setTransform` deliberately does not —
an overall transform moves the layer in canvas space and leaves it exactly where it was in its own
local space, so anything derived from local content survives it. `localContentBounds()` memoizes on
that. It costs one `CGRect?` to hold, so unlike the render memo it is invisible to `hasCachedImage`
and to eviction, which is correct rather than an oversight: there is nothing there to evict.
`ObjectTransformLogicTests.testTheLocalContentBoundsMemoSurvivesATransform` drives sixty samples of a
drag and asserts **one** rasterize, on a counter rather than on a millisecond.

*(b) The live drag rasterizes nothing.* Item 11's finding was that the fix is not a faster re-render
but no re-render, because Core Animation was compositing the result anyway — and a layer transform is
the most Core-Animation-friendly operation there is, since the pixels do not change at all, only
where they land. **The whole-layer trio these three named is gone with the rest of that mechanism
(`d8d7ba8`; TODO(45)), but the same shape carries the vector float now:**
`StrokeCanvasView.beginVectorFloat(image:base:)` latches the affine the displayed
image was rendered at and suppresses `refreshDisplay`; `updateVectorFloat(_:)` assigns
`current · base⁻¹`, conjugated for `UIView.transform`'s centre anchor, to the image layer;
`endVectorFloat()` clears both and rasterizes **once**. It is `TextTransformOverlayView`'s §4
rule 2 — "a 60 Hz corner drag rasterizes nothing" — arriving on the overlay ADD_TEXT.md was pointing
at.

*Risk, and how it was discharged.* The conjugation is the whole correctness of (b) and it is silently
right for a pure translation and wrong for every scale and rotation — the first draft had it
backwards. `testTheLiveViewTransformShowsWhatARerenderWouldHave` asserts the **mapping** over three
bases × four currents × five probe points, not the matrix, and it caught it. What is left unproven
headlessly is the *appearance* during the hold: the UI suite asserts where the layer lands after lift
(`VectorShapeAndRecoveryUITests.testContentDrawnOnAMovedVectorLayerLandsWhereItWasDrawn`), which
exercises the rasterize-on-lift path but not the frames before it.

*What this does not say.* It is not a frame rate on the owner's device, and it is not the whole
frame: a Move drag also runs `scheduleThumbnailRegen` (debounced) and `refreshUndoRedoState` (six
comparisons) per sample, both left alone. Whether Move now feels like Move on their iPad is open in
§6.
*Verified*: `testWhatOneSampleOfAMoveDragCosts` (`PerfBaselineTests`), and the memo's countable half
in `ObjectTransformLogicTests`.

---

**18. Where a canvas resize's time actually goes, and whether the vector arm is worth making cheap.
— MEASURED 2026-08-28. The optimisation is DECLINED; the measurement changes what stage 3 is for.**

The owner, on being told a resize takes 3–4 s at 300 cels and blocks the main thread:

> *"resize freezing canvas isnt that big of an issue, as long as the user knows its loading. It is a
> one time thing anyway. Although I wonder, why is it like that? since they are stored as signed
> ints, resizing (not asymetric cropping), shouldnt change the origin point and thus none of the
> stroke data."*

**Two premises in that, and they part company.** *On disk* it is right, and better than it claims:
TODO item (8) is a **save-time codec**, `PackedSampleRun` writes the quantisation origin into each
payload, and nothing on the resize path marks a stroke `precise` — `markedPrecise()`'s only caller
anywhere is the lasso move (`CanvasManager+LassoMove.swift:758`). So a resize forces no re-encode and
no decode, and it cannot change what an already-stored coordinate means — the next save writes
different bytes only because the geometry genuinely moved, never because the format's domain did.
*In memory* it is not right:
a sample's coordinates are resident as `CGFloat` (`StrokeSamples.positions`) — item (8) never created
a resident 16-bit form — so the display list a resize walks is doubles in canvas coordinates, and a
translation touches every one of them. (This line read *"`VectorSample` is three `CGFloat`
(`ShapeGeometry.swift:5-10`) and always has been"* until BRUSH.md §12 stage 4 made the record a channel
set; the coordinates are still doubles in memory, which is the part the argument rests on.) **The stored-integer intuition is about the file; the
cost is in the tier above it.**

**Current ownership note (2026-10-26):** the table below measures the older synchronous walk, not
current end-to-end resize latency or RSS. The button now prepares durable raster source outputs on
one serial worker before an atomic main-actor landing. PNG I/O is therefore part of the current
operation. Historical per-cel coefficients only decide early announcement of known costly work;
a separate presenter deadline announces preparation still pending after0.2s. No new timing or
resident-memory measurement is claimed here.

**MEASURED 2026-08-28**, `PerfBaselineTests.testWhereACanvasResizeSpendsItsTimeOnAVectorDocument`.
4 layers × 8 cels at 2048×1024 ↔ 1024×512, out and back, best of three by the whole figure, Debug,
simulator, **57.3% idle with no other `xcodebuild` running** — the quietest of three whole-test runs,
the other two at ~40% idle, and the shares moved by at most two points across all three. Every
absolute figure is a ceiling; the *shares* are the transferable half, because both arms are measured
on the same cels in the same run. Each cel carries the owner's measured density — **190 strokes**
(TODO.md, the cel read off their device) × 46 samples.

| document | mode | whole | vector arm | raster arm | remainder |
|---|---|---|---|---|---|
| **blank raster tiers** — what the owner's packages actually are | crop/expand | 56.0 ms — **0.9 ms/cel** | **54.5 ms — 97%** | 0.1 ms — 0% | 1.4 ms — 3% |
| | scale-to-fit | 56.4 ms — **0.9 ms/cel** | 54.1 ms — **96%** | 0.1 ms — 0% | 2.2 ms — 4% |
| **inked raster tiers** | crop/expand | 280.2 ms — 4.4 ms/cel | 54.3 ms — **19%** | 231.3 ms — **83%** | ~0 |
| | scale-to-fit | 562.2 ms — 8.8 ms/cel | 53.8 ms — **10%** | 524.4 ms — **93%** | ~0 |

*(The arms are timed separately from `whole`, so the three columns bracket it rather than summing to
it exactly; a share slightly over 100% on a noisier run is that, not a bookkeeping error.
`remainder` — the per-cel `autoreleasepool`, `commitAllInteractiveState()`, the guide walk,
`history.removeAll()`, nil'ing thumbnails, starting the backfill — is **0–4%** in every row.
`ProjectStore` and the manifest were not a term in this measured walk: the test checked an empty
backup root. That is not a claim that current durable raster preparation writes no files.)*

**Finding 1 — the 3–4 s figure is a raster figure, and the owner's documents are not that shape.**
Both existing resize measurements (`testWhatTheCanvasPaddingResizeCosts`,
`testWhatScalingEveryCelCostsAgainstCroppingIt`) run on `multiCelDocument`, which is **raster-only**:
its cels carry no `VectorCanvas` at all, so the vector arm's share of those numbers is not "small",
it is *zero*. Item 14 read the owner's iPad directly on 2026-08-22 and found every raster tier fully
transparent — and the heal that shipped that day turns such a tier into `.empty(size:)`, which
`RasterLayerTexture.resized(to:placing:)` early-outs on. **On a real document the raster arm costs
nothing and the whole resize is 0.9 ms/cel: 0.27 s at 300 cels and 0.89 s at 1000** (INFERRED,
linear in cel count by construction), in Debug, against 3.0–4.0 s and 9.9–13.3 s for the raster
fixture. A resize of the owner's own artwork is a *tenth* of what CANVAS_RESIZE.md §2 has been
planning against, and the difference is entirely whether the raster tiers hold pixels.

*The limit of that claim.* Item 14 read the `raster` tier; `fillImage` and `bakedImage` are separate
tiers with separate files and no `hasContent` door of their own — only the cel's `if let` skips them.
A document where the bucket fill or a select-and-move has been used carries one or two more
canvas-sized redraws a cel and sits between the two rows above. The blank row is a floor for a real
document, not a promise about every one.

**Finding 2 — inside the vector arm, the arithmetic is not the hot part.** Three probes in the same
test, over the same 64 cel-resizes:

| | crop/expand, blank raster |
|---|---|
| `vectorFloor` — `resized`'s own identity early-out: lock, one `VectorCanvas`, the element array retained rather than rebuilt | **0.1 ms** |
| `vectorChurn` — every allocation and retain the real walk makes, with `point.applying(t)` replaced by a copy of the same three numbers | **46.0 ms (84%)** |
| `vectorMaths` — the residual, i.e. the similarity itself | **8.3 ms (15%)** |

Twelve rows across the three runs gave 7.3–10.8 ms of maths against 45.7–59.0 ms of churn — with one
noisy row landing at 0.0, because the residual between two ~55 ms figures is inside the noise on a
loaded machine, which is exactly why the quiet run is the one quoted. Read it as **~15% maths, ~84%
allocation, and a per-cel floor of essentially zero**. `drawn`'s
`stroke.samples = stroke.samples.map { … }` mints a fresh `[VectorSample]` per stroke — 190 array
allocations a cel — and that, not the four multiplies and four adds per point, is what a resize
spends its vector time on.

**Ranked, and declined.** The prize for making crop/expand's vector translate free is 100% of a
resize on a real document and 19% on a raster-heavy one — but 100% of 0.27 s at 300 cels, in Debug,
on an operation the owner has just ruled may block as long as it says it is loading (TODO item (9),
CANVAS_RESIZE.md §5 rule 15). It is not worth a correctness risk and it is not worth a revert; see
§5's entry, which is where the tempting version of it is ruled out. **If it is ever wanted, the lever
is the allocation and not the geometry**: taking ownership of the element array and mutating samples
in place, rather than `map`-ing a new one, is a local change inside `drawn(_:through:widthScale:)`
with no bearing on where any dab lands. It needs care about who else still holds the old
`VectorCanvas` (undo closures, the interpolation render cache), which is why it is a note here rather
than a scheduled item.

*Verified*: `PerfBaselineTests.testWhereACanvasResizeSpendsItsTimeOnAVectorDocument`.

*One figure this item could not launder.* [LAYER_TRANSFORM.md](docs/LAYER_TRANSFORM.md) §9.6 asks for the
**8,714 samples** on the owner's own cel to be landed here labelled MEASURED with its provenance. It
still has none — it is not traceable to any run in this repo, and this pass did not find one. What is
recorded instead is the *190 strokes* beside it, which TODO.md does carry, and a fixture built as
190 × 46 = 8,740, which reproduces the shape to within a third of a percent without claiming the
original number's authority. Somebody with the device can settle it in a minute; nobody should quote
8,714 as MEASURED until they do.

---

## 4. The onion-skin device re-run (2026-08-18)

The plan this document supersedes said: *"Do not trust the 1302 ms / 190 ms onion-skin figures. They
were genuinely MEASURED on the owner's iPad 9 in Release — for a composite sized to 2508² on a 4096²
canvas. Right numbers, wrong document. Re-run at 2048×1024 rather than reasoning from them in either
direction."* **That advice was followed.** `tmp/onion` was rebased onto current `main` cleanly and
the re-run taken at 2048×1024 on the owner's iPad 9 in Release, with 4096² kept as the stress case.

All figures below are **MEASURED, owner's iPad 9, Release, 2026-08-18**, in milliseconds per
composite:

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

Quarter on the owner's canvas is 768×384 rather than 512×256 because the branch floors the fraction
at a `readableFloorEdge` of 768 px, which is the measured readability cliff.

**Three findings, and the third is the one worth keeping.**

*The cold-CPU explanation for the old `skins5 > skins10` inversion is confirmed on device.*
`skins5Cold = 98.8 ms` against `skins5 = 56.2 ms` warm, and the warm series is monotonic — 6.1 / 56.2
/ 118.8 ms for 1 / 5 / 10 skins. It was never cache ordering; it was a cold CPU never ramping for a
5 ms burst.

*The device is ~1.3× the simulator for this workload, not the ~1.1× [TODO.md](TODO.md) records.* The
six paired ratios are in §1, and the correction applies well beyond onion skin.

*Onion composite cost is calculable, not merely measurable.* Divide every figure by (composite
megapixels × skin count) and the whole table collapses to **11.5 ms per megapixel per skin at 10
skins, 9.2 at 2 skins** — consistent to within ~3% across both canvases and all three resolution
options. A future session sizing a different configuration does not need another device run; it needs
that constant, the composite size, and the skin count.

**One thing that constant does not explain, and it should be recorded rather than tidied away**: the
per-skin cost *rises* with skin count — 9.2 at two skins, 11.5 at ten, a 25% spread that is far
larger than the ~3% spread across canvases at either count. A fixed per-composite overhead predicts
the opposite (it would make ten skins the *cheaper* per skin), so whatever is happening is
superlinear in skin count rather than constant per composite. Nobody has measured what. It does not
change any decision here — the constant is good enough to size a configuration once the skin count is
fixed — but do not carry it forward as though the model were fully explained.

**The consequence for the merge.** Full at ten skins costs 237 ms at the owner's own canvas, which is
a visible stall on every scrub tick; that is what the owner's ruling on whether Full needs a UI
warning is about. Half and Quarter are both comfortable there. The recorded cache-thrash worry ("Half
+ 10 skins at 4096² fits only ~3 cached sources") is a 4096²-only problem — at 2048×1024 a Half entry
is ~2 MiB rather than ~16 MiB against the same budget, so ~32 fit rather than ~4 — and it is not a
merge blocker.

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

Several of these were put to the owner, on 2026-08-18 and again on 2026-08-21 once a Release build
of `38e22c6` was on their iPad 9, and are answered below. The rest are open, and each is recorded
with the measurement that would close it rather than as a topic.

### Answered

**Is the "freeze on return" a jetsam kill or the app's own main-thread work? — ANSWERED 2026-08-18:
the app's own work.** *"Exactly where I left off"*, so the process was never killed. Full reasoning
in §2 item 1; the fix is item 1 and the defect is in [BUGS.md](BUGS.md). Items 12, 13 and 14 lose the
urgency the jetsam hypothesis gave them.

**Why does the owner report 17 fps when the area model predicts ~98? — ANSWERED 2026-08-18: the
report was taken at 4096×4096.** No contradiction to explain; the area model holds. The ambiguity
existed only because [BUGS.md](BUGS.md)'s entry did not pin the report to a canvas size. It now does.

Both cost one question and no runs, and both overturned something a code-tracing pass had inferred.
**Ask before building** — that is now three times the owner's behavioural report has beaten an agent
reading code.

**What does opening a real project actually cost? — ANSWERED 2026-08-20 by item 9(a): 303.6 ms for a
32-cel document at 2048×1024**, 207.3 ms of decode and 96.3 ms of thumbnails, 9.5 ms a cel — so
**~0.95 s at a hundred cels** (INFERRED), against a standing guess of 1-3 s. It is now 53.5 ms and
~0.17 s for the same documents; full provenance in item 9. **The interesting part is that this was
the largest unmeasured quantity in the app for two months and the answer was three times smaller than
the guess** — the same shape as the 4K recalibration in §1, and the reason this document insists on
labels.

**What does one cel's PNG encode cost at 2048×1024? — ANSWERED 2026-08-20 by item 15: 14.2 ms**, and
it is **95% of the whole gallery-exit wait** (455.2 ms of 480.3 on a 32-cel document; the file I/O is
11.7 ms and the atomic-swap machinery 7.8). The wait is **15.0 ms a cel**, flat from 8 cels to 32 —
so §1's "scales with cel count, not with area" is confirmed rather than assumed. The owner's "~3 s"
was inferred at the time to be a ~150-cel document, which the device read of the owner's actual
projects (item 14) has since refuted — 1–4 cels each, not ~150. It is now 117.1 ms for a 32-cel
document, and **the owner reports leaving the gallery instant on the device** (below).
**The surprise was the ratio, not the total**: the entire ranking of this path had assumed the file
write mattered, and it is 2%.

**Does their 4096² document still draw at 17 fps? — ANSWERED 2026-08-21: no.** Item 11 deleted ~43 ms
of per-dab CPU work at that size on the simulator; the owner's own words on a Release build of
`38e22c6` on their iPad 9: *"17fps is gone, good job. 4k screen displays full 60fps when painting."*
This closes the live question item 8/11 left open — the ceiling now sits above the display's 60 Hz —
and it is the headline result of the whole performance programme.

**Does leaving to the gallery still feel like ~3 s? — ANSWERED 2026-08-21: no, it is instant.** Item
15 measured the wait for the first time and made it 4× shorter on the simulator; the owner's own
words on the same Release build: *"leaving the gallery is instant."* That retired §5's dirty-tracking
memo for the gallery exit; the autosave (§19) later needed it and built it.

**Is opening a project any better, and does the timeline's cel-blocks-arriving-blank behaviour read
as loading rather than broken? — ANSWERED 2026-08-21: "no issues."** Item 9(c)'s deliberate behaviour
change is accepted as designed.

**The lasso, on the two named device scenes (a shape with a gap in its outline, and a loop drawn well
outside the shape) — ANSWERED 2026-08-21: "lasso fill works."** All seven of the device checks run
this pass now have an answer, and all four of the owner's originally reported bugs are confirmed
fixed on hardware rather than only headlessly. This is the named lasso check only — it does not touch
[BUGS.md](BUGS.md)'s separate, more specific same-layer paint-over entries, which were not part of
what was run.

**How many drawn cels does a real document of the owner's actually carry? — ANSWERED 2026-08-21, and
the answer has two parts that do not agree.** OWNER-STATED intent: 100–200 frames on 3–5 drawn layers,
300–1000 drawn cels — a description of the work they mean to do. MEASURED, direct read of the iPad
container over `devicectl`: the largest of all 25 packages on the device (live, `Backups`, `Trash`)
has **4 cels**; the two live projects have **1 cel each**. The app has never been asked to hold more
than 4. See item 14's rewrite for what this changes and does not change — the forward intent keeps the
question open for design purposes even though the immediate alarm it raised does not describe anything
that exists yet.

**How much does a machine under load change a figure here? — ANSWERED, and it is worse than "slower".**
The same test, same binary, same day: `saveForReference` read 863 ms on an idle Mac, 988 ms with two
other suites running, and 3187 ms with three. The decode's cold-versus-warm gap read 1.4× idle and
~2.2× contended. A number taken under contention is not a number with a wider error bar; it is a
number about a different thing. `pgrep -fl xcodebuild` and `top -l 2 -n 0 -s 2` before, and state
what they said.

### Still open

**Does a Move drag on the owner's iPad now run at frame rate?** Item 16 took the per-sample model
cost from 96–108 ms to 0.002 ms at their canvas, but every one of those figures is a Debug simulator
and their 5 fps was a Release build on an A13. The shape transfers; the multiplier does not.
*The measurement*: they drag a vector layer with the Move tool on a real document and say — and, for
a figure rather than an impression, a Release build of `main` on that iPad. **The same run answers
the handle question**: whether the grips are now findable with a fingertip at the zoom they actually
work at is a thing only a finger can report.

**Does Core Animation actually pay for the non-native pixel format, and where?** Whether the mismatch
is a background IOSurface conversion, a lazy decode at commit-prepare on the calling thread, or
nothing meaningful is not answerable by reading code. *The measurement*: one Instruments Core
Animation "Color Copied Images" pass on the device. Until it comes back, see §5.

**Does undo history ever approach its cap in real use in a session? — still technically open, but the
owner has ruled on the sizing directly rather than waiting for the sample.** `UndoHistory.currentCost`
exists precisely so this can be sampled, and nobody has yet. **The two questions the sample would have
answered are answered anyway, 2026-08-21, OWNER-STATED**: 192 MiB (~12 whole-cel operations) is the
right budget, and trimming to half (~6) on a memory warning is the right response. Both are decisions
now, not guesses wearing constants' clothes — see item 13. What is left open is only the empirical
question of whether a real session ever gets near either number, which no longer gates anything.

**~~Is an in-between frame's 1.86× acceptable?~~ Answered 2026-08-29, OWNER-STATED — and what is
left open is a different question about a different thing.** The owner accepted the cost on seeing
§7's A/B, for the reason §7 records: the 24 fps budget belongs to the prebake (TODO (29)), not to
the live path. So "is the live frame fast enough" is **not** open and should not be re-litigated.

What is open is **whether the prebake, once it exists, plays at 24 fps** — which is a measurement
about §5b's design and not about §7's number, and cannot be taken until something bakes. Until then
the only live-path figure worth having is a *device* one: every number in §7 is a Debug simulator,
and the owner scrubbing a span of in-betweens over a blend mode in a Release build on their iPad
would say whether the live path feels right in the meantime. That is worth an hour of theirs, not a
week of ours.

**And a re-take of §7's four rows in Release on that device is a real open measurement, not a
formality** — §7 explains why the Debug quotient is a ceiling rather than a constant (its rows mix
Swift and framework work in different proportions, and only the Swift half carries the Debug
penalty). 1.86× is the worst case; nobody knows the real one, and nobody should design against the
Debug figure.

**What is the real cache occupancy at background time?** Item 12's ~384 MiB is a budget ceiling, not
an observation. *The measurement*: sample `residentBytes()` and the upload-cache counters immediately
before backgrounding, on the device.

**Is one save on the way out still a felt pause?** Tier A cut the app switch from three full saves to
one, and made that one composite a 320×160 tile instead of the whole canvas. Whether the freeze the
owner reported is *gone* or merely *smaller* is not answerable from here, and it was not one of the
seven checks run on the device 2026-08-21. *The measurement*: the owner switching away from a real
document on their iPad and saying.

**Item 14's three still-unmeasured terms, carried from its 2026-08-21 rewrite.** The real pre-jetsam
ceiling on the iPad 9 — the ~1.4 GB figure traces to the word "perhaps" in a `Compositor.swift` doc
comment, hard-coded once in `MemoryBudgetLogicTests`, and has never been read off the device. The
residency slope on the *load* path, as opposed to the *stamping* path item 14 actually measured.
And whether iOS's memory compressor absorbs cold cel residency — a mostly-transparent RGBA cel is
long runs of zeros, every figure in this document was taken where nothing was ever compressed, and
this is the one term that could move the answer by a factor rather than a percentage.


---

## 7. What engaging the compositor on an in-between costs (2026-08-29)

Until this date `isSandwichEngaged` refused whenever any layer's active cel carried an interpolation
recipe, so the artist's blend modes, effects and §6.4 mask clipping were silently off on every
in-between frame (KEYFRAMES.md §10). `renderSources` hands every flatten its `DerivedCelContent` as
of `531cb0a`, so the composite contains in-betweens and the refusal has nothing left to protect —
but taking it out means the live canvas now composites on frames it used to skip, **and every one of
those frames also evaluates a derivation**. This is that cost, measured before shipping the removal.

**MEASURED 2026-08-29**, `PerfBaselineTests.testWhatEngagingTheCompositorOnAnInBetweenCosts`, iPad
Pro 13-inch (M4) **simulator**, Debug, `Compositor.backend == .automatic`, canvas **2048×1024** (§1 —
the owner's, not this file's default 2048²), three layers with one `.multiply`, a cold forward scrub
across six distinct in-between cels, `rasterizeCache` cleared before each arm. Machine at 61% idle
with no other `xcodebuild` running (§6's contention rule). Three consecutive runs, median quoted;
spread across the three was under 4% on every figure.

| per frame of the scrub | ms | what it is |
|---|---|---|
| in-between frame, **before** | **24.5** | one ARAP evaluation for the layer host. The compositor was refused, so this was all of it |
| ordinary frame of the same document | 53.8 | the sandwich as it ran when this was taken — snapshot plus three composites, no derivation. A rebuild is two composites now (RENDER §3.6), so this row is an upper bound |
| in-between frame, sandwich only | 74.2 | …plus the composite's own evaluation of the in-between (+20.4) |
| in-between frame, **after** | **100.2** | …plus the layer host's evaluation of the *same* in-between, a second time (+26.0) |

**The change costs +75.7 ms per in-between frame, and makes an in-between frame 1.86× an ordinary
frame of the same document.** That is the number the decision rests on, and the framing that matters
is the middle row: this is not a new class of cost appearing on a cheap document, it is frames
joining a bill the document was already paying everywhere else. A document with no blend, effect,
mask or node never engages at all and is untouched (`needsCompositorOnCanvas`, still the first
clause).

**Neither the absolutes nor the ratio are device figures, and an earlier version of this paragraph
said the ratio was — that was wrong.** It told the reader to treat 1.86× as the transferable part on
the grounds that a quotient cancels the Debug penalty. It does not, because the penalty is not one
number applied to one thing. Each row is a sum of two halves that shrink by very different factors
in Release:

- a **Swift** half — the ARAP polar interpolation, the lattice warp, `BrushStamper`'s dab walk. This
  is the kind of path CLAUDE.md's *"Debug measured 62x slower than Release"* note is about: tight
  scalar loops with bounds-checking and no inlining in Debug.
- a **CoreGraphics/Metal** half — the composites, which are already-optimised framework and driver
  code and barely notice the configuration.

The rows are not the same mixture of the two. The `before` row is *almost entirely* the Swift half
(one ARAP evaluation, no composite); the `ordinary frame` row is *almost entirely* the framework
half (three composites, no evaluation). So Release shrinks the numerator and the denominator by
different factors and **the quotient moves with them** — and it moves in this change's favour, since
the arms that shrink most are the evaluation ones the change adds. **Treat 1.86× as a ceiling
measured under the configuration least kind to it, not as a constant.**

**All four rows want re-taking in Release on the owner's iPad before anyone designs against them**,
and until they are, the honest use of this table is the *ordering* of the rows and the fact that the
middle row exists — not any figure in it. §1's ~1.3× device-vs-simulator correction does not rescue
this either: that ratio was measured for compositing workloads, which is exactly the half of the
mixture that does *not* dominate the rows this change is about.

### The ruling, and the reason — OWNER-STATED 2026-08-29

**This cost was put to the owner with the A/B pictures beside it, and they accepted it.** Their
words:

> *"if we are planning for this feature, then it is okay for things to take more than 1/24th of a
> second, including in-betweens. Of course if a smarter faster way is possible which doesnt require a
> lot of code, then sure. It's a minor worry though since if it prebakes and can play at 24fps after,
> then the original ask is covered."*

**Read the reason, not just the verdict, because the verdict alone looks like negligence.** A future
reader who finds a 100 ms frame on the live canvas and does not know why it was allowed will either
"fix" it at the cost of the artist's blend modes — which is the behaviour this section exists to
record removing — or conclude the app is broken. It is neither. The ruling is:

**The 24 fps budget belongs to the prebake, not to the live path.** "The feature" the owner names is
**background baking for playback** ([TODO.md](TODO.md) item (29), asked and recorded the same day):
the animation bakes in the background, non-current frames are gradually replaced by that baked
"video", and playback plays frames rather than compositing them. **It exists** — RENDER.md §3.5-3.7,
stages 4 and 5 merged: the canvas at rest and playback are served from LZ4 frames on disk through a
decoded ring, and only the two mid-stroke halves are still composited live. So what has to hit 41 ms is the **playback of a baked frame**, and the live composite of the frame
the artist is *looking at while drawing* is a different budget with a different consumer: one person,
one frame, at the pace of an edit. [KEYFRAMES.md](docs/KEYFRAMES.md) §2.25 states this as a ruling in its
own right — *the live per-frame cost of a derived frame is not held to the 24 fps budget; the prebake
is what must play at 24 fps* — and that is the sentence to read before optimising anything on this
path.

So this section is **not** an open performance problem awaiting a fix. It is a recorded, accepted,
reasoned cost. The thing that would make it a problem again is the prebake *still* not playing at
24 fps — a measurement about §5b and not about this number, and **one nobody has taken on the device
now that the prebake is merged.** §10's decode figures say a frame reaches the screen in 1.5 ms at the
owner's canvas and 24.6 ms at 4096²; what is unmeasured is whether the baker keeps up with a scrub.

**One door is explicitly open** — *"if a smarter faster way is possible which doesnt require a lot of
code, then sure"* — and the next subsection is exactly that door. It is a cheap win, not an
outstanding tax.

**The `t` slider is the one interaction this could not absorb, and it gets a clause instead of a
budget.** `setInterpolationT` writes `recipe.t` on every tick of the drag, and the derivation is in
`SandwichKey` now, so every tick would be a fresh 100 ms. `sandwichEngagesOnCanvas` disengages while
`isScrubbingInterpolation` — a **gesture** clause, like the two it sits beside (a floating Move piece,
a lasso move's latched piece), rather than the frame clause it replaced. The artist loses the blend
on the drag and has it back on commit; the drag is the one moment they are looking at the in-between
rather than at the picture around it.

### The cheap win the owner left the door open for: the in-between is evaluated twice per frame

**This is the "smarter faster way that doesn't require a lot of code" the ruling above invites**, and
it is worth taking on its own merits rather than because the frame is slow — one ARAP solve done
twice is wrong whatever the budget says.

**Stated at its sharpest: with the compositor engaged, 26.0 ms of the 100.2 ms renders an image
nobody ever sees.** The layer host's evaluation happens, produces a canvas-sized in-between, and is
then *blanked* — `updateSandwich` masks every host at rest precisely because `full` already contains
that layer, so the pixels the host just spent an ARAP solve on are covered by the composite in the
same pass. It is not "the work is done twice and one copy is redundant"; it is that one of the two is
**discarded by design, every time, on every engaged in-between frame**. That is a quarter of the
frame's cost going to a bitmap with no viewer, and it is why this is worth doing rather than merely
tidy.

The fourth row costs 26.0 ms more than the third for one reason: `updateInterpolationPreviews`
renders the derivation for the layer host, and `PixelOps.rasterize` renders **the same derivation
again** for the snapshot. Two memos, two entry points, one ARAP solve done twice — worth ~26% of the
after-cost. Neither memo is wrong; they are keyed on different things (`InterpolationPreviewKey` on
the identity, `RasterizeKey` on cel-plus-identity-plus-quality) and neither can serve the other's
question as it stands.

Two ways out, neither taken here. **(a)** Skip the host render while the sandwich has the host
blanked — cheap, but it couples `updateInterpolationPreviews` to sandwich state and has to survive
the window `updateSandwich` calls "trap 1", where the hosts are deliberately *not* yet blanked.
**(b)** Memoize `DerivedCelContent.render` itself, which is where both callers meet — structurally
the better answer, and a new canvas-sized image cache with its own memory story, which
`CelContentProvider` deliberately left out ("called only on a memo miss, which is why it is a thunk").
KEYFRAMES §4.6's span-scoped disk-backed cache is the same machinery asked for by a different
feature, so this probably wants doing there rather than twice.

**And TODO (29) is now a third claimant on the same machine**, which settles it: that item's whole point
is that background baking is *already specified twice* (LAYER_COMPOSITING §9.2 for the shot,
KEYFRAMES §4.6 for the span) and that building them separately would give the app two frame caches
and two eviction policies. A memo on `DerivedCelContent.render` would be a third. **So (a) is the
right move if this is taken alone** — it is small, local, and buys ~26 ms of the ~76; **(b) belongs
to whoever unifies §5b**, and doing it here first would be the exact mistake §5b was written to
prevent.

### The per-pass term, which is small

`makeSandwichKey` now resolves a derivation for every layer on every SwiftUI pass, and `SandwichKey`'s
`!=` compares the identities it built — including each motion group's fitted lattices, which are
vertex arrays sized by the drawing rather than by the canvas. Build plus equal-comparison, which is
what a pass on which nothing changed costs: **0.046 ms** (MEASURED, same run, `keyPerSwiftUIPass`).
Recorded rather than optimised; it is two orders below the rebuild it gates.

---

## 8. Playback at 24 fps — the ranked list, written down and not yet investigated (2026-08-29)

The owner's goal, stated while ruling §2.25: *"Basically I want the app to be able to play in realtime
even with in betweens... if a smarter faster way is possible which doesnt require a lot of code, then
sure."* This is that list. **Nothing here has been measured for this item** — each entry names what is
already MEASURED elsewhere in this file and what would have to be established. Written so the next
session starts from a shortlist instead of a survey.

**Read this first, because it reframes the whole item.** *Composited playback already misses 24 fps
without any interpolation in the document* — §2 item 5, recorded 2026-08-20: a six-layer sandwich rebuild
at 2048² is **54.8 ms Metal / 64.7 ms CoreGraphics against a 41.6 ms budget** on the owner's iPad 9 in
**Release**, and one rebuild is in flight at a time, so a rebuild slower than the frame interval drops
frames. In-betweens aggravate a recorded miss; they do not create it. Any plan that only addresses §7's
+75.7 ms leaves the stated goal unmet.

| # | the win | what is known | what it needs |
|---|---|---|---|
| **1** | ~~**Stop rendering a frame nobody sees.**~~ **DONE 2026-09-06, §14** — and the fix this row proposed would not have worked. See below. | | |
| **2** | **Play in-between frames at `.preview` quality.** The cheap tier — one stroked `CGPath` per stroke instead of the full dab walk — is built, shipped, and pinned by `InterpolationRenderLogicTests.testPreviewIsSubstantiallyCheaperThanFull`. It is selected only by `isScrubbingInterpolation`, which is **false during playback**. | The tier exists and is tested. The gate is one boolean. | Playback state is `@State` on the timeline *view* (`AnimationTimeline.swift:13-14`), so `CanvasManager` cannot see it. **Hoisting the playback clock onto the model is the prerequisite — and TODO (28) and KEYFRAMES §5 already require it for other reasons.** Also a judgement call the owner may want: preview quality during playback is a visible change. |
| **3** | **Skip the two composite halves that only a stroke can see.** Every tick computes `composite(below)` and `composite(above)` — displayed only mid-stroke — at a **MEASURED 11.0 ms of 22.4 ms** (§3 item 4b). 4b was declined **twice**, both times because making them lazy costs *"a stroke whose first frames have no visible ink, on the most latency-sensitive path in the app"*. **While the playhead runs under a timer, no stroke is starting, so that price does not exist.** | Both the cost and the reason for the two declines are recorded. The argument that the objection lapses during playback is new and is INFERRED. | Same prerequisite as (2): the model must know playback is running. Two wins share one prerequisite, which is what makes the clock hoist the highest-leverage item here. |
| **4** | **The 50% Render Resolution knob does not reach the expensive half.** `DerivedCelContent.render` is documented as rendering **at canvas size, always** — derived geometry is in canvas coordinates and a smaller render would clip rather than scale — and `rasterizeUncached` then draws that full-size image into the reduced bounds. So the artist's existing escape hatch shrinks the composite and buys nothing on the solve or the two canvas-sized vector renders. | The code fact is verified (`CelContentProvider.swift:55-60`, `PixelOps.swift:311-317`). | Unranked because the fix is not obvious: making the derivation resolution-aware is a geometry change, not a plumbing one. Worth knowing before anyone recommends the knob as a workaround — **it is currently a knob that does not do what a user would assume**. |
| **5** | **The one multi-frame image cache that already holds in-betweens is too small.** `PixelOps.rasterizeCache` **already keys on `DerivedCelContent.identity`** (since `531cb0a`) and does retain in-between flattens across frames. But it is FIFO, capped at **24 entries** under `CompositorBudget.textureBudgetBytes` (physicalMemory/16, clamped, = **192 MiB** on a 3 GB iPad 9), shared with every ordinary cel and every layer, and emptied on backgrounding and on memory warning. At 8 MiB a flatten that is ~24 frames of one layer, or **~8 frames of a three-layer document**. | Sizes and policy are code facts. The arithmetic is INFERRED from them. | **This is the honest small version of the owner's model** — "an in-between costs what a cel costs" is true exactly when its picture is materialised once and thereafter addressed. Sizing and scoping an existing cache, not inventing one. Reuse `evictDistantVectorRenderCaches`' distance-from-playhead policy (`vectorRenderCacheLimit = 12`) rather than minting a new one. |

**Row 1 is closed and the way it is closed corrects the row.** It read: *"the fix named there is
memoizing `DerivedCelContent.render` on the `identity` it already carries."* **That memo would have
bought nothing for the owner's actual report** (§14), and the reason is worth keeping: playback of a
keyframed move mints a **distinct identity at every frame**, so every lookup is a miss by construction
and a cache with no repeats is a cache with no hits. It would have helped only the case that row was
written from — a *held* in-between the artist is sitting on. The fix that works is not to render at all
when the host is blanked, which is free rather than cheap and is right for both cases. **A memo is the
answer to repeated work; this was unrepeated work nobody was going to look at.**

**What not to do.** Do not build KEYFRAMES §4.6's span cache for this: **§4.6's own scope line reads
*"This is machinery for the transformation layer and, later, for export"*, so it was never pointed at
interpolation in-betweens** — shipping stage 6b exactly as specified leaves a generated in-between costing
what it costs today. That is a scope gap, not a schedule gap, and it is the single most surprising thing
found this pass. And do not offer Commit or bake as the performance answer; §2.9 and §6 forbid it in
writing, and it is the very ruling the owner invoked.

**One measurement is owed and its harness already exists.** §7's four rows want re-taking in **Release**,
because §7 now retracts its own transferability claim — the rows are different mixtures of a Swift half
and a GPU half, so the configuration moves the *ratio* as well as the absolutes. The test bodies and run
script written for an attempt that was abandoned under CPU contention survive in the session scratchpad
(`attrib_test_body.swift`, `attrib_test2.swift`, `relperf_run.sh`), so this is a re-run rather than a
rebuild. **Every figure from that attempt is void** — taken between 0% and 34.8% idle, which CLAUDE.md
says returns wrong answers rather than slow ones.

---

## 9. The memory audit, measured on the device (2026-09-02)

The owner's ask, verbatim: *"is memory being allocated nicely? is there any things that are taking much
more memory than they should if they were made smarter? could there be performance gains by doing things
a smarter way?"* [BUGS.md](BUGS.md)'s twelve-site audit is the census; this is what the device says about
it, plus what it misses. Every row below is MEASURED on the **owner's iPad 9 (3 GB, A13), Release**, on
2026-09-02, at `41eafa9` unless another commit is named.

**The device's own numbers, so nothing here has to assume them.** `physicalMemory` 2939 MB;
`os_proc_available_memory()` at rest 1837 MB; `CompositorBudget.textureBudgetBytes` **183.7 MB** — the
docs' habit of writing 192 is the `3 << 30 / 16` arithmetic rather than the number the device produces;
`UIScreen` 768×1024 pt at 2×, i.e. 132 points to the inch.

**The figures were taken at `41eafa9` — the commit the owner's build 1.0.43 is — and they carry to
`9c9d435` because the code they measure did not move.** `git diff 41eafa9 9c9d435 -- Engine/StrokeScratch.swift`
is empty, and `VectorCanvas.render`'s body is byte-identical, lifted into `renderLocked(quality:)` so that
`render(quality:ifStillAtVersion:)` can share it. What stage 2 changed is *where* that body runs, not what
it does. That is stated here rather than assumed, because a figure attributed to the wrong binary is this
repo's most expensive recurring mistake.

**Still open from the twelve at `9c9d435`**: all of them. Two line references have moved and one premise
has: item 1's `renderSources` is now `FrameRecipe.resolveSources` (`Engine/FrameRecipe.swift:88-115`) and
runs off the main actor after stage 2 — **it is still one canvas-sized image per visible leaf, all live at
once, with no budget**, so the site is unchanged and only its thread moved. Item 5's evictor still runs
from `SelectionModels.swift:249` on every `currentFrame` write (`CanvasManager.swift:747`).

### Ranked: what to do, what it costs now, what it would cost smarter

**1. The live-stroke window padded both axes by the longer one — LANDED.** MEASURED before the change:
one screen inch of pen travel at fit zoom held **283.1 MB** at 16383² and 4.4 MB at 2048², against a
stroke bounding box of 0.054 MB and 0.007 MB. Each axis now pads by half of *that axis's* own extent, and
only when the union has actually left it — `StrokeScratch.pad(held:wanted:)`, whose doc comment carries
the amortisation argument per axis.

**The INFERRED ~2.2 MB was optimistic and the corrected figure is 4.42 MB**, from a simulation of the
same gesture against both expressions (300 dabs, 2816 pt of travel, 16383² canvas): 8639×8638 →
8639×134, i.e. 284.67 MB → 4.42 MB, a 64× cut. The simulation reproduces the device's own 8617×8611 to
within 0.3%, which is what licenses it. The gap to 2.2 MB is that padding outsets *both* sides of the
growing axis, so its final extent overshoots the ink by up to ~3× — padding only the side the stroke is
leaving would recover most of that and has not been tried.

**Total copying falls with it and the O(final area) bound survives**: 24.9 M → 1.14 M pixels copied over
that stroke, at 0.98× the final window (it was 0.33×). The one case that copies *more* is a stroke that
turns 90°, where the second axis now has to grow from its own extent: 1.08 M → 2.37 M pixels on an L in a
2048² canvas, against a final window that is still smaller (6.16 → 5.68 MB). Both are simulated, not
measured on the device. Pin:
`BrushEngineLogicTests.testAStraightStrokeGetsABandAndNotASquare`, which fails at 4564 against a bound of
268 if the expression goes back.

**2. Core Animation minified every artwork layer with no mipmaps — LANDED.** MEASURED: a line of the
default 5-point brush width, minified to fit zoom by point sampling, leaves **zero** ink at 4096², 8192²
and 12288², and 800 pixels at 2048²; box-filtered it survives at every size. Every view that showed
artwork set `magnificationFilter` and none set `minificationFilter`, so they all ran CA's default
`.linear` with no mipmap chain. **Nine sites now ask for `.trilinear`** — the layer host's baked and fill
tiers (2), the stroke canvas's picture, live scratch and float (3), the sandwich and onion-skin factories
(2, a pair of views each), the shape preview and the lifted raster piece (2). Sites rather than views
because the first five are per *layer*, which is what makes the mipmaps' cost scale with the stack.
`magnificationFilter` is untouched everywhere, so zoomed-in pixels stay crisp. `SelectionOverlayView`'s collar keeps `.nearest` at both ends because it
is chrome, and that decision is now pinned rather than commented.

**The cost is unmeasured and it is the honest gap here.** A mipmap chain is about a third more texture per
displayed layer, which nothing in the app budgets (item 5 below), and the live scratch rebuilds its chain
per touch-move batch — bounded by the stroke's own window, which item 1 has just made a band. **Nothing
headless can see any of that, and nothing on the device has been asked**: `CanvasLayerFilterLogicTests`
pins the property, not the pixels and not the frame time. **This is the artist-visible one**: it is the
whole of "the brushstroke disappears when you draw" and it was not confined to 16k.

**3. The refit tolerance and the dab spacing are in canvas points, so zooming out multiplies both.** The
owner's own theory of the lag, and it is right. `BrushStamper.stampSpacing = max(brushSize × spacingFraction, 1)`
is in canvas points; the artist works at `fitScale`, so one screen inch is `132 / fitScale` canvas points.
The table below was taken against `StrokeSampleGate`, whose `recordSpacing` was half the dab spacing —
**that gate is gone** (BRUSH.md §12 stage 0), and its replacement moves the *shape* of this item without
removing it: `StrokePathFit`'s 0.25 pt deviation tolerance is also in canvas points, so at `fitScale` 0.047
a tenth of a screen point of input jitter is 2 canvas points, eight times the tolerance, and the fit stops
compressing anything at all. INFERRED from the rule and `fitScale`; nobody has drawn on a 16k canvas and
counted. MEASURED at the default brush (Soft Round, size 5 → 1.0 pt stamp spacing, 0.5 pt record spacing,
**as the gate behaved**):

| canvas | fit | canvas pt per screen inch | dabs per screen inch | stored samples per screen inch |
|---|---|---|---|---|
| 2048² | 0.375 | 352 | 352 | 704 |
| 4096² | 0.188 | 704 | 704 | 1408 |
| 8192² | 0.094 | 1408 | 1408 | 2816 |
| 12288² | 0.063 | 2112 | 2112 | 4224 |
| 16383² | 0.047 | 2815 | **2815** | **5631** |

Eight times the dabs and eight times the stored geometry at 16383² for the same gesture, and the stroke is
sub-pixel while it happens (item 2). Smarter: derive the **refit tolerance** from the live canvas scale
once per stroke — one multiplication, and `StrokePathFit` is reset per stroke already. The dab *spacing*
must stay in canvas points or the ink itself changes. **Cost the owner should weigh rather than a free
win**: a stroke laid down zoomed out is then stored coarser and stays coarser when zoomed in, and
interpolation registration and the vector eraser's capsule chain read the same samples. The owner has
already said a 16k fix is optional (*"the only thing id really be doing in a 16k canvas is idea boards
where the drawings are small compared to the canvas"*), and this is the item that ruling is about.

**4. Vector element undo charges 512 flat bytes for a payload that varies by two orders of magnitude.**
Audit item 8, quantified. `registerVectorElementsUndo` (`Models/CanvasManager+Text.swift:415`) charges
`(old.count + new.count) * 512` while a single `VectorStroke` holds `samples.count × 24` bytes: MEASURED
sample counts above make one screen inch of stroke **16,896 bytes** at 2048² and **135,144 bytes** at
16383² — 33× and 264× the 512 charged for it. `UndoBudget`'s ceiling is therefore not a ceiling on the one element kind whose size is
unbounded. Smarter: charge the strokes' sample bytes and the `.image` elements' pixels. Risk: none
behaviourally — the history gets shorter exactly where it was silently over budget.

**5. Nothing counts what Core Animation holds, and it is up to five canvases per displayed layer.**
MEASURED: displaying one canvas-sized image in a `UIImageView` inside a fit-scaled container walked
`os_proc_available_memory()` down 1841 → 1822 → 1772 → 1579 → 1259 MB across 2048², 4096², 8192² and
12288² — marginal costs of 19, 50, 193 and 320 MB against nominal textures of 16, 64, 268 and 604 MB, so
the same order as the texture and paid *on top of* the `UIImage` the app is holding. (At 16383² the figure
went back **up**, to 1835 MB, because nothing was displayed at all — see BUGS.md's entry of the same
date.) A `LayerHostView` presents
`bakedImageView`, `strokeView` and `fillImageView`, and `StrokeCanvasView` adds its `scratchView` and
`floatView`. `CompositorBudget` bounds the compositor's scratch and the two CPU memos and is silent about
all of it. Audit item 4 (blanked hosts keep every byte) is this seen from one side. Smarter: nil the
contents of views that are blanked or empty rather than masking them, and count what remains against the
same budget. Risk: `setBlanked`'s doc comment records why `isHidden`/`alpha` are wrong there — a nil
`contents` is not, but the hit-testing note has to survive the change.

**6. The flatten memo will hold a gigabyte indefinitely at 16383².** `PixelOps.RasterizeCache.store`
never evicts the entry it just stored, "however far over budget one image on its own puts this"
(`Services/PixelOps.swift:365-370`). That is right at every canvas anyone has measured and wrong at this
one: 1.00 GiB resident against a 183.7 MB budget, dropped only on backgrounding or on the memory warning
§3 item 12 records as never arriving on this device. Smarter: do not memoize an entry that exceeds the
budget on its own — the caller returns it either way, which is the doc comment's own argument, and it is
the *retention* that is wrong rather than the return. Risk: none; it costs a cache miss on a canvas where
the memo could never have held two entries anyway.

**7. The committed re-render is O(canvas area) where a paint stroke's change is O(window).** MEASURED,
one dab on an empty cel: `VectorCanvas.render()` is 3.7 ms at 2048², 5.1 at 4096², 17.4 at 8192², 43.7 at
12288² and **143.5 ms at 16383²**; a bare canvas-sized fill is 4.8 ms and 489.5 ms at the ends. Stage 2
(`7ada46f`) moved this off the main thread, which is the right first move and does not make it smaller —
every stroke, undo, redo and element edit pays it again. Smarter: hold the vector memo as a persistent
`RasterLayerTexture` and composite the finished scratch window into it (`composite(patch:at:)` is already
O(window)), falling back to the full walk when the display list changes in a way source-over cannot
express: an eraser, a non-`.normal` blend run, an element removed, reordered or transformed. Risk:
**medium, and the highest here** — that predicate has to agree with `renderLocalContent`'s three isolation
rules, and disagreeing shows as stale ink on screen while every test stays green.

**8. A canvas-sized `CGBitmapContext` is lazily committed; a Metal shared buffer is not.** MEASURED
sideways rather than head-on: `RasterLayerTexture` stamping one dab into a 16383² tier and reading it back
is **0.9 ms** at every size from 2048² up, because the pages a dab never touches are never faulted in,
while filling the same buffer edge to edge is 489.5 ms. `MetalFillSession` (audit item 3) is the opposite:
~34 bytes per canvas pixel of `.storageModeShared` `MTLBuffer`s (`Engine/MetalFillEngine.swift:300-318`),
resident the moment they are made — 544 MB at 4096² and 9.1 GB at 16383², where `makeBuffer` returns nil
and the session's `guard` turns it into a silent `return nil`. **So the audit's `w·h·4` column overstates
every CoreGraphics site and understates this one**, and a byte budget that treats them alike will budget
the wrong thing.

**What this pass could not measure, and what would.** Residency. `os_proc_available_memory()` did not move
when a fully-written 16383² image was held, which contradicts item 5's display measurement on the same
run; the probe's own timings say the fill had by then stopped happening under accumulated pressure, so
that number is void rather than surprising. Any claim about bytes-resident for the CoreGraphics sites in
the audit should be taken with `task_vm_info.phys_footprint`, not with `os_proc_available_memory()`, and
this section deliberately makes none.

**Three device measurements are owed and the harness for them exists.** A run built against `9c9d435`
was queued and never started: the iPad locked, `xcodebuild` sat on *"Unlock Kevin's iPad to Continue"*, and
nothing on this Mac fixes that. What it would have taken: the committed-render cost with a *realistic* dab
count rather than one dab (item 7's table is the floor, not the figure an artist pays); an isolated
identification of which call in the minify path kills the process at 16383², since the round-2 probe only
established that one of two `CGContext.draw` calls did; and a confirmation, which is only a formality given
the empty diff above, that stage 2's `render(quality:ifStillAtVersion:)` produces the same pixels off the
render queue. None of them changes a conclusion here; all three would sharpen one.

---

## 10. What a baked frame costs on disk and on the clock (2026-09-02)

RENDER §5 stage 4e: *"MEASURE the compression ratio and the decode time on the device rather than
trusting §3.5's expectation of them."* Stage 4a measured a 512² synthetic rect on the simulator, which is
the extreme case at a toy size on the wrong hardware. This is the same store — `Engine/FrameBakeStore.swift`,
LZ4_RAW over tightly-packed BGRA premultiplied-first rows behind a 64-byte header — measured on frames
shaped like the document RENDER §2.8 names, at canvas sizes the owner actually uses.

The harness is `PerfBaselineTests.testWhatOneBakedFrameCostsToCompressStoreAndDecode` and
`…testWhetherAPerRowFilterBeforeLZ4WouldBuyAnything`. Four fixtures: **cel art** (six flat colours in
large hard-edged polygons with real vector ink stamped over them, so the antialiased dab edges LZ4 cannot
match are present), a **hold** (three ink strokes on transparency), a **painted** background (a two-axis
gradient with ±3 of grain) as the honest pessimistic bound, and seeded **noise** as the theatrical one.

**Two kinds of number live below and they do not have the same standing.** The byte counts are exact and
build-independent — the same fixtures produce the same file on any machine, and the simulator and all
three device runs agreed on every one of them to the byte. The milliseconds are hardware and build: **§10.2 is
the owner's iPad 9 in Release**, and the Debug simulator run that preceded it is kept at the end of §10.2
only because of what it got wrong. §1's "the device is ~1.3× the simulator" is a *compositing* figure and
it does not survive contact with this path — **here the device was 2.5–4.9× faster, and the split of the
cost came out reversed**, which is how a 1.6–2.8× win nearly went unnoticed (§10.2 finding 4).

### 10.1 Compression ratio — MEASURED, exact, build-independent

Taken 2026-09-02; the figures are file sizes, so nothing about the host is in them — **the simulator and
all three device runs produced identical bytes in every row, across `4e91777` and `84d2dff`**, which is what
says the fixtures are deterministic and the timings' spread is the machine rather than the measurement.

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

**§2.8's premise holds, and the ratio improves with canvas size rather than decaying.** 54.4× at the
owner's canvas, 73.2× at 4096²: a bigger canvas draws the same picture with more flat pixels in it, so the
incompressible part — the ink's antialiased edges — is a shrinking share. Stage 4a's 108.6× on a 512²
rect was optimistic about *this* document by about 2× and pessimistic about the *trend*.

**The consequence for the store's ceiling, INFERRED from the table.** Ten seconds of 24 fps cel art at
2048×1024 is 240 frames; at 154 kB a frame that is **37 MB**, against 2.0 GB raw. `FrameBakeStore`'s
512 MiB default ceiling therefore holds roughly **an hour** of that material rather than the eleven seconds
the raw arithmetic in RENDER §0 implies — and holds sizeably more than that in practice, because §3.3's
content addressing keeps one file per *hold* rather than per frame, and the hold is the cheapest row in the
table as well as the commonest.

**And the pessimistic bound is not the noise row, it is the painted one: 1.49×.** A painted background —
any smooth gradient — has no exact byte repeat for LZ4 to match and compresses barely at all. A document
whose frames are mostly painted backdrop rather than flat cel would blow the ceiling ~36× faster than the
table's headline suggests. Nothing needs doing about that today; it is written down so that a future
"the bake is filling the disk" report is diagnosed by looking at the artwork first.

### 10.2 Encode and decode — MEASURED on the owner's iPad 9 in **Release**

**Three device runs, and the store changed underneath the second and third.** Two were taken at
`4e91777`, when `FrameBakeStore.load` returned a `CGImage`; the third at `84d2dff`, after RENDER stage
4c replaced that with `loadDecoded` → `DecodedFrame` → `makeImage()`. **The table below is the current
store**; what the earlier pair bought is the subject of finding 4, which is the one worth reading.

Taken 2026-09-02, `-configuration Release`, owner's iPad 9 (A13, 3 GB), Mac idle. Medians of five
repetitions (three at 4096²). Every column is milliseconds. `decode whole` is `loadDecoded`;
**`→ image` is that plus `makeImage()`, and it is the figure the 41.6 ms budget is against**, because a
frame that is not a `CGImage` is not on screen.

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

`encode whole` exceeds its two split columns by 2–9 ms; that residual is the `Data` assembly and the
atomic file write, which the split does not name and which is the noisiest thing here — it moved by 6 ms
between two runs of the same fixture.

**1. §3.5's own untested claim is confirmed and then some. An 8 MiB frame is 1.5–3.1 ms.** The cold
`F_NOCACHE` storage read inside that is **0.1 ms**, because a 154 kB file is off the NAND before it has
started. That is what the compression buys over and above the disk it saves, and it is why "cold" turns
out not to be a category worth worrying about for artwork: only the incompressible fixtures, whose files
*are* the frame, pay a measurable read at all (2.5 ms at 2048×1024, 5.7 at 2048²).

**2. Decode is proportional to the frame's *pixels*, not to its file — and it is the one finding here
that no change has touched.** The hold is a *quarter* of cel art's file and decodes **slower** at every
size, in every run: 3.1 vs 1.5 ms at 2048×1024, 6.1 vs 2.8 at 2048², **24.6 vs 9.9** at 4096². LZ4
reconstructs the same 64 MiB either way, and a nearly-empty frame is coded as long small-offset matches,
which is every LZ4 decoder's slowest path. **So the decoded ring's "byte budget rather than a count"
(§3.5) has to mean *decoded* bytes** — and, less obviously, the frames content addressing makes cheapest
on disk are the dearest to play. A ring sized on file bytes would hold the wrong number of the wrong
frames.

**3. Every size now fits inside a play interval, and the worst case has real headroom: 24.6 ms against
41.6, 1.70×.** At the owner's own 2048×1024 it is 1.5–3.1 ms and the factor is more than ten. Before
stage 4c the same worst case was 39.3–39.8 ms — **1.05×**, i.e. 96% of the interval consumed by getting
one frame on screen. Play still must not decode on the tick (§3.5 says so and the ring exists for it),
but the margin that makes a one-frame lead sufficient is new as of today.

**4. What stage 4c's copy elimination was worth, measured on both sides of it.** Stage 4e's first two
runs measured the old `load(_:) -> CGImage?`, which decompressed into a `[UInt8]`, did `var copy = bytes`
so a `CGContext` could own the buffer, and then `makeImage()` — **two full-frame copies**. Stage 4c
replaced it with `DecodedFrame`, whose `makeImage()` wraps the same `Data` in a `CGDataProvider` and
copies nothing, and whose `decompress` returns `Data` so there is no `Array`→`Data` copy either.

| canvas | fixture | `load` → `CGImage` at `4e91777` | `loadDecoded` + `makeImage` at `84d2dff` | |
|---|---|---|---|---|
| 2048×1024 | cel art | 4.0 | **1.5** | 2.7× |
| 2048×1024 | hold | 5.0 | **3.1** | 1.6× |
| 2048×1024 | noise | 6.7–6.9 | **2.4** | 2.8× |
| 2048×2048 | cel art | 7.0–7.7 | **2.8** | 2.6× |
| 2048×2048 | hold | 9.8–11.3 | **6.1** | 1.8× |
| 4096×4096 | cel art | 26.4–27.4 | **9.9** | 2.7× |
| 4096×4096 | hold | 39.3–39.8 | **24.6** | 1.6× |

**The `makeImage` column is 0.0 ms at every size**, where the old `CGImage` build was 1.6–2.6 ms at
2048×1024 and 15.3–21.5 at 4096² — larger, at every size, than the codec it sat behind. The LZ4 column
fell too (13.2 → 9.6 at 4096² cel art), which is the `Array`→`Data` copy going away inside `decompress`.
**1.6–2.8× on the whole decode for removing memcpys**, which is the kind of win that only shows up when
the split is measured rather than the total.

**Be precise about what the 0.0 ms is, because "decode to a displayable image" could be read as more
than it is.** Both the old and the new `makeImage` produce a *deferred* `CGImage` — the pixels reach Core
Animation when the layer is composited, and neither figure includes that. What stage 4c actually deleted
is the **eager** full-frame memcpy that ran whether or not the image was ever drawn, and it is only
because the store's rows are already BGRA premultiplied-first — Core Animation's own layout, RENDER §3.5 —
that the deferred half costs nothing extra either. So the table above is the cost of *getting a frame
ready to hand to a layer*, which is the thing the 41.6 ms budget has to cover alongside everything else a
tick does; it is not a claim about the display itself.

**5. The BGRA convert on the *encode* is worth less than a Debug run implied, and mostly at large
canvases.** `bgraBytes` is **1.2–2.4 ms of a 4.7–12.8 ms encode at 2048×1024** — the spread is the
atomic write inside the whole, not the convert — against **12.7–13.8 of 25.2–31.0 at 4096², about half**.
RENDER §3.5's `readBack`-into-`bgra8Unorm` change therefore buys a fraction of the per-frame bake at the
canvas the owner draws on and roughly half at the knob's maximum. Still worth having, since it is a
one-capability-check and it also deletes the per-stroke-lift hitch BUGS.md attributes to the same
convert — but **not the ~2× a Debug run implied.**

**6. The whole bake is affordable at the owner's canvas.** 5–13 ms of store per frame on top of the
composite; 240 frames of a ten-second shot is **under 3 s of encoding** for the whole scene, and §3.3's
content addressing means a held span pays once. The painted and noise rows are 3–7× that, so a
gradient-heavy document is the one to watch on the bake side as well as on the disk side.

#### What the Debug simulator said, and why the split is the part that lied

The same two tests ran first on the iOS 26.5 simulator in **Debug** against the pre-4c store, and that
table is kept because of what it got wrong — not as a data point.

| canvas | fixture | encode whole | · BGRA | · LZ4 | decode whole | · LZ4 | · CGImage |
|---|---|---|---|---|---|---|---|
| 2048×1024 | cel art | 19.0 | 8.8 | 9.7 | 9.8 | 8.9 | 0.8 |
| 2048×1024 | hold | 18.8 | 9.0 | 9.1 | 11.5 | 10.6 | 0.8 |
| 2048×2048 | cel art | 37.2 | 17.8 | 18.6 | 20.0 | 17.9 | 1.6 |
| 4096×4096 | cel art | 145.6 | 70.9 | 72.9 | 78.7 | 72.1 | 6.9 |
| 4096×4096 | hold | 145.7 | 72.2 | 71.2 | 90.5 | 84.2 | 6.7 |

**Every simulator number is slower, which is unsurprising and would have been survivable. What is not
survivable is that the two halves moved in *opposite directions*.** At 2048×1024 cel art, between that
table and the device's pre-4c run: LZ4 decode went 8.9 → **1.4** ms (6.4× *faster*) while the `CGImage`
build went 0.8 → **2.6** ms (3.3× *slower*). So the Debug run reads as "the decompress is 91% of the
decode and the `CGImage` is a rounding error", and the device reads as the reverse. **A session that had
optimised what the simulator pointed at would have spent itself on `libcompression`'s call site and left
finding 4's two canvas-sized memcpys exactly where they were** — which is worth stating plainly, because
finding 4 is a 1.6–2.8× win that the simulator table hides.

The magnitude gap is partly Debug (`bgraBytes` and the old `image(fromBGRA:)` are app code under
`-Onone`, while `compression_decode_buffer` is a system library optimised in either build) and partly
hardware (the copies are memory-bandwidth-bound, and an A13 is well below an M-series Mac there). **That
accounts for the `CGImage` column moving the way it did; it does not account for a 6.4× swing on
`libcompression`, which is unexplained and is not worth explaining, because the device is the number that
counts.** What it does establish reaches past this feature: §1's "the device is ~1.3× the simulator" is a
*compositing* figure and it must not be applied to a codec — **here the device was 2.5–4.9× faster, and
the split came out reversed.** Never extrapolate a split from Debug.

### 10.3 §3.5's contingency, evaluated before anyone builds it: a per-row filter **loses**

RENDER §3.5 ends with *"If the ratio on real documents disappoints, the next step is a per-row Up filter
before LZ4, not a video codec."* The ratio does not disappoint — and had it, **the named next step would
have made it worse**. Byte counts, exact, build-independent, from the same run:

| canvas | fixture | LZ4 alone | Up + LZ4 | Sub + LZ4 |
|---|---|---|---|---|
| 2048×1024 | cel art | 154,135 | 214,358 (**+39%**) | 167,028 (+8%) |
| 2048×1024 | hold | 61,891 | 79,287 (**+28%**) | 63,759 (+3%) |
| 2048×1024 | painted | 5,639,703 | 5,781,663 (+2.5%) | 5,705,178 (+1.2%) |
| 2048×2048 | cel art | 250,883 | 312,069 (**+24%**) | 281,893 (+12%) |
| 2048×2048 | hold | 108,465 | 128,597 (**+19%**) | 111,859 (+3%) |
| 2048×2048 | painted | 11,287,366 | 11,539,451 (+2.2%) | 11,404,944 (+1.0%) |

**Every fixture, both filters, bigger.** The mechanism, INFERRED from the shape of the losses: a filter
helps a coder that models *smooth variation*, and LZ4 does not — it matches exact byte sequences. A flat
region is already one long match, so differencing it to a run of zeros codes to the same size and buys
nothing; but every hard edge, and every antialiased dab boundary, becomes a band of residuals that differ
row by row where the source rows were byte-identical repeats of each other. The loss is therefore largest
exactly where this document has the most edges (cel art, +39%) and smallest where it has the fewest
(painted, +2.5%) — which is the opposite of the ranking the contingency assumed.

**So §3.5's fallback is refuted, not deferred, and the paragraph in RENDER.md has been corrected to say
so.** If the ratio ever does disappoint on a real document, the thing to reach for is a coder that models
prediction error at all (PNG's Paeth *with* DEFLATE, or a real intra codec), not a filter in front of a
match-only coder.

**And the cost side, MEASURED on the device in Release, is not a rounding error — it is the whole
decode over again.** The Up filter is **4.3–7.1 ms** on the way in and **4.4–8.9 ms** on the way out at
2048×1024 (8.8–9.5 at 2048²). The un-filter lands on the decode path, where the whole decode of a cel-art
frame at that size is **1.5 ms** — so adopting it would have multiplied the decode by four or more, in
order to make the file 39% bigger.

### 10.4 What is still owed

**These two are the whole of what outlived TODO item (29), which was deleted on 2026-09-06 when RENDER §5
stage 7 closed.** They are device measurements against the owner's own artwork, so no session on this Mac can
take them; they live here rather than in TODO.md because TODO.md is the owner's *asks* and these are a debt
this document owns. Whoever next has the iPad in front of them with a build on it should take both.

**The device answered, so nothing on the measurement itself is owed.** The run did sit on *"Unlock
Kevin's iPad to Continue"* for twelve minutes first — the same wall §9 hit and gave up at — so for the
next session: `xcodebuild` **waits** on that rather than failing, and the run completes by itself the
moment the iPad is unlocked. Queue it and leave it; do not diagnose it as a dead device.

**Two things this pass did not measure, and one that fixed itself.**

- **The owner's own "UI Test" document**, which RENDER §3.5 names. These fixtures are synthetic — designed
  to be the shape §2.8 describes, and honest about their antialiased edges — but a real document is a real
  document, and the ratio it produces is the one that sizes the store's ceiling in practice.
- **A frame that came out of the actual compositor**, rather than one drawn for the purpose. The store's
  own `FrameBakeStoreLogicTests` already round-trips a composited zoo, so the seam is there; what is
  missing is a *big* one, at the owner's canvas, with the layer count RENDER §2.5 names.
- **Nothing on the copy front.** The two redundant full-frame copies this pass found in the old
  `image(fromBGRA:)` were deleted by RENDER stage 4c on the same day, independently, and §10.2 finding 4
  is the before-and-after rather than a proposal. What is left on that path is the LZ4 decompress itself,
  which at 4096² on a hold is 23.9 ms — the largest single number remaining anywhere in this section, and
  the one to look at if a 4K document ever needs more than 1.7× of play headroom.

## 11. How many brush strokes a vector cel holds before drawing stops feeling instant (2026-09-04)

The owner's ask, verbatim: *"one concern i have is how heavy will reconstructing all the brushstrokes
be? say for instance there are 1000 brushstrokes, i can potentially see it causing lagspikes or
crashes due to memory overflow if its not built properly. … The design requirement is this: keep the
brush UX responsive to the user (no lagspike, no latency), while being able to accomidate a lot of
brushstrokes. … I'd estimate the high end to be a couple thousand."*

Measured with `StrokeDensityBench`, which **is merged** and is opt-in behind `PAINTAPP_BENCH` because
it is minutes of wall clock, not because it is disposable — it is the only harness that measures the
render's cost model, and every figure here came out of it. **§11.8 is the answer to this section and
it shipped on 2026-09-04**; §11.1 through §11.6 are the measurement that argued for it, kept in the
form they were taken, with the two rows that moved struck rather than rewritten.

**Provenance for everything below.** Device rows: **MEASURED on the owner's iPad 9 (`iPad12,1`, A13,
3 GB), iOS 26.5.2, Release**, one test class at a time, `-parallel-testing-enabled NO`. Simulator
rows: **MEASURED on an iPad Pro 13-inch M4 simulator, iOS 26.5, Release**, on this Mac at **85.4%
idle with no other `xcodebuild` running** (checked immediately before the run and again after, 78.0%).
Canvas is the owner's **2048×1024** throughout. Fixture: a 400 pt arc, 40 samples, `softRound`
brush at size 18 — `stampSpacing` 1.8 pt, so **236 dabs a stroke**, which the tests report rather
than assume.

### 11.1 The hypothesis is confirmed, and demonstrated rather than read

*A vector cel's memo is all-or-nothing and every edit drops it, so committing one stroke to a layer
holding n re-walks all n and re-stamps every dab.* `VectorCanvas.rasterizations` says whether a call
missed the memo; `lastRenderDabCount` says how much it stamped. Both, on a 40-stroke cel — **identical
on the device and the simulator**:

| operation | re-walks? | dabs stamped |
|---|---|---|
| the layer at rest | — | 9,440 |
| a second `render()` of an untouched cel | **no** | (memo hit) |
| **committing a new stroke at pen-up** | yes | ~~**9,676** = 9,440 + one stroke's 236~~ → **236** since §11.8 |
| an eraser stroke | yes | ~~10,157~~ → **481**, the punch's own dabs, since §11.8 |
| undo (`elements = snapshot` + `bumpVersion()`) | yes | 9,440 |
| a layer transform (`setTransform`) | yes | 9,440 |
| cache eviction (`dropCachedImage`) | yes | 9,440 |
| a freshly loaded cel | cold by construction — `.needsRasterize` | n/a |
| **a zoom** | **no** — `VectorCanvas` has no input a pinch reaches; `render()` is canvas-native | 0 |
| **a render-resolution change** | **no** — `version` and `rasterizations` both unmoved | 0 |

The append row is the whole finding: **9,676, not 236.** A layer transform is the one that costs a
full re-stamp to produce a picture it then merely translates (`invalidateRenderOnly`).

**That finding was acted on and the two struck rows are the result** — §11.8. Every other row still
re-walks and is meant to: undo, a layer transform and an eviction cannot say what moved, so they pay
the full walk. The table is kept in its measured form because *which* edits still cost the whole
layer is the next question anyone asks.

### 11.2 The curve — linear in **dabs**, and the stroke count is not the variable

| n strokes | dabs | iPad 9 re-walk | µs/dab | iPad peak | simulator re-walk | µs/dab | device ÷ sim |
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

**It is a straight line, on both machines, over a 480× range of n.** 3.15–3.18 µs a dab on the iPad
from n = 500 to n = 48,000; the first two rows are one-off allocation faulting, not curvature. Nothing
departs from linear and nothing is superlinear anywhere.

**§1's ~1.3× device multiplier holds on this path too, and tightly: 1.31–1.32 for every n ≥ 1000**
(1.28 at 500). That is worth having beyond this task — §1 established it for *compositing* and §10.2
found it inverted for the bake codec, so this is a third path and it agrees with the first. **And it
holds on the incremental append as well, 1.30–1.32, which it had no obvious reason to** — that path
is three quarters buffer copy rather than ink (§11.8, §11.9).

**This table's device column was re-taken on 2026-09-04 and it has not moved**: 1480.2 / 1481.4 ms at
n = 2000 against the 1489.4 above, and 2958.4 / 2959.1 against 2976.8, across a run of merged stages
that included one making an image dab 2.1× a round one. §11.8 carries the re-run.

**The owner's unit is strokes; the machine's unit is dabs, and only dabs.** MEASURED on the device:
**3,200 zig-zag strokes carrying 7,667,200 dabs cost 23.52 s (3.07 µs/dab)** against **32,000 strokes
carrying 7,552,000 dabs at 24.04 s (3.18 µs/dab)** — a tenth as many strokes, the same ink, the same
time. There is no meaningful per-stroke fixed cost. So *"how many strokes can I have"* has no answer
on its own; **at this brush, one stroke is 236 dabs and 0.75 ms on the iPad**, and halving the brush
size doubles the strokes that fit in any budget.

*A refutation this section nearly published.* The first attempt at that experiment used a single
straight 8,000 pt path on a 2,048 pt canvas. Most of its dabs fall off-canvas, where CoreGraphics
rejects them nearly free: it read 15.1 M dabs at **0.59 µs** and looked like proof of a large
per-stroke fixed cost. The ratio was the clipping. The corrected fixture zig-zags inside the canvas
and lands on 3.07. `PerfBaselineTests.syntheticStroke` already carries a `passes` knob for exactly
this reason.

### 11.2a BRUSH.md §12 stage 7 put a modulation matrix on this path, and it cost 35%

**MEASURED on this Mac's simulator, same fixture, same brush, same day, `origin/main` at `bc9982f`
against `tmp/matrix`** — `PaintSoftwareUITests/DabCostBench`, which exists so this can be re-taken
rather than re-derived:

| | walk only | whole re-walk, rasterization included |
|---|---|---|
| before — `BrushDynamics`' two blends | **0.845 µs/dab** | **4.018 µs/dab** |
| after — §6's matrix, the same preset as two rows | **2.122 µs/dab** | **5.437 µs/dab** |
| | **+1.28** | **+1.42, or +35%** |

**Say it plainly: this is a regression to the constant §11.2 is built on, and it is a finding rather
than a failure.** The incremental append's whole justification rests on 3.16 µs/dab being flat and
small; INFERRED from §1's 1.3× device multiplier holding on this path, the owner's iPad now pays
about **4.3 µs a dab** for a two-row preset. At their measured 236 dabs a stroke that is 1.01 ms a
stroke against 0.75.

**It is attributed, not guessed** — the same bench, one row at a time:

| brush | µs/dab (walk only) | marginal |
|---|---|---|
| no rows at all | 0.308 | — |
| one row, no curve | 1.099 | **+0.79 a row** |
| two rows, no curves | 1.892 | +0.79 |
| two rows, one carrying a ramp (`hardRound`) | 2.122 | +0.23 for `AnimationCurve.evaluate` |
| three rows including §2.18's dropout | 3.19 | +1.07 (a draw and a skip test) |
| six rows across five sensors | 5.44 | +0.85 a row |

**So the cost is per *row*, ~0.79 µs, and the curve is only a quarter of it.** Two things make up the
rest, and the split between them is INFERRED from the shape rather than profiled: a `.random` row costs
**+0.49** against a `.pressure` row's **+0.79**, and the difference is the funnel's channel read —
`StrokeSensors.channelValue` interpolates two stored samples, and a two-row preset now does that
**twice a dab** where the old path did it once. The remaining ~0.5 µs is ARC: `BrushModulation` owns a
`ResponseCurve` owns an `AnimationCurve` owns a `[Key]`, so materialising one row out of the array in
the hot loop is a retain/release pair per row per dab.

**Two candidate fixes, neither built, and the reason is a decision rather than an oversight.**

1. *Memoise the funnel per dab.* Rows sharing an input would read the channel once. Bounded saving —
   about 0.3 µs on a two-row preset, since it removes one of the two reads and nothing else.
2. *Take the heap array off the hot row.* Storing a small curve inline would remove the ARC, and it is
   the larger term. It also un-does BRUSH.md §7's *"reusing it is what keeps this from being a second
   curve implementation"*, which is the property the owner asked for first: *"I want a clean and well
   designed architecture first, which cleanly replaces the old one."* Trading it for ~0.5 µs a row is
   their call, not a worker's.

**And one micro-optimisation was tried and refuted, which is worth not re-trying.** `@inline(__always)`
on `dabValues`, `contribution` and `ResponseCurve.value(at:)`, plus iterating the rows by index instead
of `for row in`, made **every** row of the table 8–10% *worse* — including the zero-row case, which
those annotations cannot reach. That uniformity is the tell that it was machine noise on top of no
gain, and it is why the numbers above were taken on an idle machine under `simlock`.

**The bench's own numbers are not §11.2's**, and that is deliberate rather than sloppy: it walks a
different corpus into a 2048² canvas, so 4.018 is not the 2.40 §11.2 measured. What is comparable is
the **ratio between two builds of the same bench**, which is what the table reports.

### 11.2b BRUSH.md §2.28 made the row a chain, and it cost 3–4% of a dab

**MEASURED on this Mac's simulator, `4791204` and then `860a4a0` against `tmp/chain`, each pair taken on
a dedicated device back to back under `simlock` with nothing else running** — the same `DabCostBench`,
which exists so this can be re-taken rather than re-derived. §2.28 turned `Brush.dabValues`' one pass
over a flat array of *(input, curve, amount, second)* rows into a **nested walk** over a chain's ordered
modules, and §2.29 then gave every `.scale` a `ResponseCurve` of its own; the rulings were accepted on
the understanding that the cost would be measured rather than assumed.

**Two independent pairs, so the columns carry both.** The second was taken after §2.29 landed and this
branch rebased onto it, and it says the second curve added nothing measurable.

| brush (walk only) | before | after | Δ |
|---|---|---|---|
| no rows at all | 0.304 / 0.320 µs/dab | 0.305 / 0.312 | **flat** |
| one row, no modules | 1.161 / 1.157 | 1.155 / 1.146 | −1% |
| two rows, no modules | 2.002 / 2.047 | 2.037 / 2.002 | flat |
| `hardRound` — two chains, one carrying a curve ramp | 2.260 / 2.288 | 2.387 / 2.379 | **+4.0 to +5.6%** |
| six chains, one module each | 5.781 / 5.716 | 6.121 / 6.179 | **+5.9 to +8.1%** |
| §2.18's dropout | 3.412 / 3.435 | 3.656 / 3.622 | +5.4 to +7.2% |
| a colour-jittering brush | 2.811 / 2.771 | 3.121 / 3.169 | +11 to +14% |
| **the whole re-walk, rasterization included** | **5.652 / 5.615** | **5.893 / 5.803** | **+3.3 to +4.3%** |

**So a module costs about 0.06 µs and an empty chain costs nothing at all** — the loop over `modules` is
not entered for a chain with none, which is why the unmodulated and single-bare-row rows are flat to
within noise in both pairs. The shipped presets each carry exactly one module (the curve ramp that used
to be the `curve` field), and the whole-dab cost of the feature to them is **+0.19 to +0.24 µs, 3–4%**.

**Two new bench cases, and they are the ones to watch.**

| | µs/dab, walk only |
|---|---|
| six chains carrying **eleven** modules between them | **10.98 / 10.99** |
| a randomiser at **1** octave | 2.927 / 2.919 |
| …at **4** | 3.771 / 3.734 |
| …at **8** (the cap) | 4.602 / 4.710 |

**An octave costs 0.24–0.26 µs**, which is one more `DabRandom.unit` — two splitmix64 avalanches and a
smoothstep — and it is the steepest thing an artist can buy on this path: eight octaves is +1.7 µs a
dab, about a third of a whole dab. That is a *deliberate* purchase with a slider beside it, and it is
what the type's cap of 8 exists to bound; §2.28's own argument stands, that one randomiser with a count
is cheaper than the three rows the same roughness needed before, since each of those paid a chain's
sensor read as well as its hash.

**Say plainly what is not known**: the *eleven-module* number is a shape nothing in the shipped set has,
built to find the slope rather than to describe a brush, and no artist has yet made one. INFERRED from
§1's 1.3× device multiplier, the owner's iPad pays about **7.7 µs a dab** for that brush against 3.1 for
a shipped preset.

**The variance is stated because this section has been wrong about it before.** A pass taken while
another session's work crept back onto the machine put the *base* commit at 8.882 µs on the whole
re-walk against its own 5.652 twenty minutes earlier — a 57% swing with nothing changed — while the
`tmp/chain` numbers repeated to within 1% across the same two passes. The table above uses only the
pairs where both trees were measured back to back on a quiet machine; CLAUDE.md's *"a run measured
against a busy machine is not a measurement"* is why the other one is named here rather than used. One
cell is still an outlier and is left visible rather than dropped: `no rows` read **0.521** on the second
base pass against 0.304, 0.307 and 0.320 on three others, and it is the first test of that run.

### 11.3 The upper bound: nothing breaks, and memory is not the story

**Memory is a non-issue at every n the owner will reach.** Stroke geometry is
`samples × 24 bytes` — **0.9 MB at 1,000 strokes, 7.3 MB at 8,000, 29.3 MB at 32,000** — against one
canvas-sized bitmap at 8 MB.

**BRUSH.md §12 stage 4 widened the record and left that figure standing for most strokes.** A stroke's
samples are struct-of-arrays now (`StrokeSamples`), so the resident cost is 16 bytes of position plus
8 per channel the stroke actually carries: a pressure-only run is **24 bytes a sample, exactly what it
was**, and a Pencil stroke carrying Δt and both tilt channels is **48**. A finger-drawn stroke keeps
none of pressure or tilt — all three quantise to their neutrals and are dropped at commit — so the
ceiling is 1.8 MB a thousand strokes and the common case has not moved. On disk it is 8 bytes a sample
against 5 for a Pencil, and **5 for a finger, MEASURED off a saved project**: the run's channel-set byte
comes back `0x04`, Δt alone. On the wire the full record is **10.785 B a sample against 6.743**; BRUSH.md
§5.1 carries both. The iPad's whole footprint holding a 48,000-stroke cel *and* rendering
it is **80 MB**, on a device whose undo budget alone is 192 MiB (`UndoBudget`, §9). The render adds
essentially nothing: peak tracks the geometry.

**The largest display list actually rendered on the owner's device is 64,000 elements at 103.7 MB**
(64,000 short strokes, 320,000 dabs, 1.52 s). So a 64,000-element display list is not too big; it is
only too slow when its strokes are full length.

**The one SIGKILL is the test harness, not the app**, and the evidence is the point rather than the
conclusion. `testHowFarItGoesBeforeSomethingBreaks` was killed at n = 64,000 (`Test crashed with
signal kill`), which reads as jetsam. Three measurements say it is not:

* 64,000 elements at **103.7 MB** rendered fine when the strokes were short (1.52 s) — so it is not
  the size of the display list;
* 48,000 full-length strokes rendered fine at **80.1 MB** in **35.85 s** — so it is not 80 MB;
* the 23.5 s corrected-arm-B test **passes alone and is killed when it follows a 35.8 s test in the
  same process** — so the kill tracks *cumulative CPU-bound wall clock in the runner*, not the work.

Every kill is on the far side of ~45 s of unyielding CPU in one XCTest process; every run whose
cumulative blocking work stayed under ~36 s passed. **No number here is a memory ceiling, and the app
was never the thing killed.** A run that intends to go past ~30 s of synchronous work should be split
across test methods and processes.

**So the honest answer to "what is the upper bound": there isn't a crash to find.** The cel degrades
linearly and becomes unusable to draw on long before anything runs out.

### 11.4 The number the requirement is written in: pen-up to pixels

The shipped sequence is `endVectorStroke` → `addStroke` → `refreshDisplay` → `startVectorRender` on
`StrokeCanvasView.renderQueue`, so the re-walk is **off the main thread** (RENDER.md §2.13). Both
halves, MEASURED at each n:

| n strokes | main thread at pen-up (iPad 9) | background re-walk (iPad 9) | main thread (sim) | background (sim) |
|---|---|---|---|---|
| 100 | 1.205 ms* | 76.7 ms | 0.087 ms | 62.2 ms |
| 250 | 0.075 ms | 187.0 ms | 0.062 ms | 142.7 ms |
| 500 | 0.152 ms | 372.9 ms | 0.120 ms | 283.3 ms |
| **1000** | **0.302 ms** | **744.6 ms** | 0.198 ms | 564.8 ms |
| **2000** | **0.568 ms** | **1488.8 ms** | 0.405 ms | 1134.7 ms |
| 4000 | 1.138 ms | 2977.2 ms | 0.830 ms | 2261.7 ms |
| 8000 | 2.646 ms | 5955.1 ms | 2.062 ms | 4561.6 ms |

*\*first row of the run; the 250-row's 0.075 ms is the settled figure.*

**There is no main-thread lag spike, at any n the owner will reach.** Committing a stroke to a
4,000-stroke layer costs the main thread **1.1 ms**. The app does not freeze, and it will not; the
2026-08-20 work (items 9(b), 11) and RENDER §2.13 already took that cost off the main thread. **Two
thirds of this question is already answered in the app's favour and the owner should be told so.**

**What is left is latency, and it is entirely the background re-walk.** At the owner's *current*
190 strokes a cel (§3 item 14, the cel read off their device) that is **~142 ms** (INFERRED at the
measured 3.16 µs/dab, 236 dabs a stroke). In their own terms, on their own device:

| budget | dabs | strokes at this brush |
|---|---|---|
| one 60 Hz frame, 16.7 ms | 5,285 | **~22** |
| one 24 fps frame, 41.6 ms | 13,165 | **~56** |
| "instant", 100 ms | 31,646 | **~134** |
| 250 ms | 79,114 | ~335 |
| 500 ms | 158,228 | ~670 |
| **1 s** | 316,456 | **~1,340** |
| 2 s | 632,911 | ~2,680 |

(INFERRED from the MEASURED 3.16 µs/dab; each row is arithmetic over it.)

**And the artist sees that latency as their ink disappearing, not as a slow refresh.** At pen-up the
finished stroke stayed visible as the `scratch` overlay while the re-walk ran
(`scratchIsHeldForRerender`), which is correct — but `scratch`'s `didSet` released that hold when a
*new* scratch was made, so if the artist started stroke n+1 before stroke n's re-walk had landed,
**stroke n was not on screen at all** until it did: the base slot still held the pre-stroke picture
and the scratch now showed only the new stroke. The window is exactly the re-walk above — **0.74 s at
1,000 strokes, 3.0 s at 4,000** — and a person inking line art puts strokes down far faster than that.
**This is what "lagspike" meant to the owner even though no thread ever blocked**, and it was
invisible to every timing in this section.

**That suspicion was chased down, was real, and is FIXED — §11.12.** `UnlandedInk` separates the two
meanings the one overlay carried: the stroke under the pen, and ink the base does not have yet. A
finished stroke's *picture* moves to the second at pen-up and gets a layer of its own, so beginning
the next stroke cannot take its place. §11.8 had shrunk the window from 1.1 s to 2.6 ms at 2,000
strokes without closing it; the entry left [BUGS.md](BUGS.md) on 2026-09-09.

### 11.5 The other half of "memory overflow": undo, which does scale with n

`StrokeCanvasView.registerVectorUndo` retains the display list twice per stroke and charges the
history `(from.count + to.count) * 512` bytes, so both grow linearly with the strokes already there.
MEASURED on the iPad 9, 30 undo steps deep, against `UndoBudget.maxCostBytes` = **192 MiB** there:

| n strokes | really retained, per step | *charged*, per step | undo steps inside the budget |
|---|---|---|---|
| 190 (the owner's density) | ~0.003 MB | 0.19 MB | **1,032** |
| 500 | 0.05 MB | 0.49 MB | 392 |
| 1000 | 0.30 MB | 0.98 MB | **196** |
| 2000 | 0.55 MB | 1.95 MB | **98** |
| 4000 | 0.71 MB | 3.91 MB | **49** |

**The charge is 3–6× what an entry really holds**, because consecutive snapshots share every stroke's
`samples` array by copy-on-write and only the element array is duplicated. So undo depth is trimmed
harder than the memory warrants — at 4,000 strokes the artist gets **49 undo steps** where the bytes
would allow a few hundred. Nothing overflows; the depth quietly shortens. The `512` is a per-element
proxy nobody has ever measured against the thing it proxies, and this is the measurement.

### 11.6 What making the append incremental would buy — a throwaway spike, not a proposal

On a layer of n strokes: (a) the shipped full re-walk of n+1, against (b) stamping only the appended
element through `renderIsolated(ids:)` and drawing it over the standing cached image. **The two arms
were compared pixel for pixel** — mean channel difference **0.0001–0.0002 of 255** — because a spike
whose pixels differ is measuring two different things.

| n strokes | full re-walk (iPad 9) | incremental (iPad 9) | prize | simulator |
|---|---|---|---|---|
| 500 | 373.9 ms | **9.8 ms** | **38×** | 288.8 → 6.6 ms, 44× |
| 2000 | 1491.6 ms | **7.3 ms** | **206×** | 1661.0 → 9.4 ms, 177× |
| 4000 | 2985.6 ms | **7.9 ms** | **377×** | 3157.4 → 15.1 ms, 209× |

**The incremental arm is flat in n** — about 8 ms, which is two canvas-sized blits (8 MB apiece) plus
the new stroke's own 236 dabs. So the prize is not a constant factor, it is the removal of the slope:
pen-up-to-pixels would stop depending on how much is already on the layer, and the 1,340-stroke
"one second" line in §11.4 would move out to wherever the artist's document ends.

**This was merged on 2026-09-04 and §11.8 re-measures it on the render the app actually has.** Read
this section for the constraint, not for the numbers — the shipped path is 2.4-5.6x *faster* than the
spike arm above and byte-identical rather than 0.0001-of-255 away, because it stamps the new dabs
straight into a copy of the standing picture instead of into a bitmap of their own. The constraint
that made this a spike rather than a patch: the display list is **not associative in general**. An `.erase` stroke
composites `destinationOut` against everything beneath it and a run of blend-mode strokes is wrapped
in one transparency layer, so an element appended into or after either is not equivalent to
compositing it over the finished picture. It is equivalent exactly under source-over — which
`renderLocalContent`'s own rule 2 already states — and that is the case timed above. A real
implementation needs the memo to record *what it is a picture of*, and to fall back to the full walk
whenever the appended element is an eraser, carries a blend mode, or lands anywhere but the end.

### 11.7 The short answer for the owner

* **No lag spike.** Committing a stroke to a 4,000-stroke layer costs the main thread 1.1 ms on their
  iPad. The app does not freeze at any density measured.
* **No crash, and no memory problem.** 48,000 strokes render in 80 MB. Geometry is ~0.9 MB per
  thousand strokes. The one SIGKILL is the test runner's, and the evidence for that is in §11.3.
* **There was latency, it was entirely the re-walk, and it started biting far below "a couple
  thousand".** Their 190-stroke cel was ~142 ms behind the pen; 1,000 strokes was 0.74 s and 2,000
  was 1.5 s, on their own hardware. **Fixed on 2026-09-04 — §11.8.** Committing a stroke now costs
  what that one stroke costs and nothing for the ones already on the layer, so every row of the
  budget table above stops depending on n. The edits that still pay the full walk are undo, a layer
  transform, an eviction and anything inserted into the middle.
* **Strokes are the wrong unit.** 3.16 µs a dab is the whole cost model; at their brush that is
  236 dabs and 0.75 ms per stroke, and a smaller brush buys proportionally more strokes. **A pen-up
  now costs that stroke and nothing for the ones already on the layer** — MEASURED on their iPad at
  **3.4 ms**, of which 0.75 ms is the ink and the rest is one canvas-sized copy that does not care
  how much is on the layer (§11.9). It was 1.48 s at 2,000 strokes.
* **The one thing they may still see is a finished stroke blinking out** if they start the next one
  before the first has rendered — [BUGS.md](BUGS.md). On their own iPad the window is **3.4 ms rather
  than 1.48 s** (§11.8, at 2,000 strokes), so in practice it should be unreachable, but it is not
  closed.

### 11.8 What it bought, measured on the shipped path (2026-09-04)

§11.6 priced a spike. This is the same measurement against the render that merged —
`VectorCanvas.Damage`, which is what each of the sixteen mutation sites now says about itself, and
`appendableBase(quality:)`, which is what `renderLocked` does with it. Arm (a) is a full re-walk of
*n+1* forced with `bumpVersion()`, which is what an **undo** still costs; arm (b) is the shipped
pen-up, `addStroke` then `render()`, median of three consecutive appends.

**MEASURED on an iPad Pro 13-inch M4 simulator, iOS 26.5, Release, 2048x1024**, on this Mac at 93.1%
idle with no other `xcodebuild` running (checked immediately before). `StrokeDensityBench`'s
`testWhatTheIncrementalAppendBought`.

| n strokes | full re-walk | shipped append | prize | dabs stamped, full | dabs stamped, append | same bytes? |
|---|---|---|---|---|---|---|
| 500 | 283.6 ms | **2.71 ms** | **105x** | 118,236 | **236** | yes |
| **2000** | 1129.6 ms | **2.57 ms** | **439x** | 472,236 | **236** | yes |
| 4000 | 2252.6 ms | **2.71 ms** | **832x** | 944,236 | **236** | yes |

**Flat at 2.6-2.7 ms across an 8x range of n, and it beats the spike it was priced from** - 6.6, 9.4
and 15.1 ms for the same three rows in §11.6, and the spike's own figure *grew* with n while this one
does not. The reason is allocation: the spike stamped the new element into its own canvas-sized
bitmap through `renderIsolated(ids:)` and then composited two full images into a third, which is
three canvas-sized buffers and two full-canvas draws. The shipped path draws the standing picture
into one new context and stamps the new dabs straight in - one buffer, one draw.

**The dab column is the honest one and it is what the logic tier asserts**, because milliseconds are
about this Mac and 236 is about the algorithm: a stroke's own 236 dabs, whatever the cel already holds.

**Byte-identical, at zero tolerance, against a canvas that cannot have taken the fast path** - not
the spike's 0.0001-0.0002 of 255. There is nowhere for a rounding difference to enter when the new
dabs go into a copy of the standing bitmap rather than through an isolated layer, and
`IncrementalAppendLogicTests` pins that at 128x96 and again at the owner's own 2048x1024.

**And the device row, taken 2026-09-04 on the owner's own iPad.** The run above had none - the iPad
answered *"Unlock Kevin's iPad to Continue."* This is it, on the same fixture, **MEASURED on the
owner's iPad 9 (`iPad12,1`, A13, 3 GB, iOS 26.5.2, arm64), Release, `test-without-building`,
`-parallel-testing-enabled NO`**, two independent runs listed as `run 1 / run 2` rather than averaged.
The Mac was at 75-81% idle with one other session's `xcodebuild` alive, which for once does not need
a caveat and has its own operand below.

| n strokes | full re-walk, iPad 9 | §11.2's row | shipped append, iPad 9 | prize | append, sim | device ÷ sim |
|---|---|---|---|---|---|---|
| 500 | 371.9 / 387.4 ms | 376.7 | **4.41 / 3.80 ms** | ~93x | 2.71 | (1.51) |
| **2000** | 1480.2 / 1481.4 ms | 1489.4 | **3.33 / 3.45 ms** | ~437x | 2.57 | **1.32** |
| 4000 | 2958.4 / 2959.1 ms | 2976.8 | **3.61 / 3.44 ms** | ~840x | 2.71 | **1.30** |

`dabsFull` was 118,236 / 472,236 / 944,236 and `dabsIncremental` **236** on every row of both runs,
and both runs were byte-identical against the cold canvas. `totalTestCount: 1, skippedTests: 0` off
the xcresult, on `deviceName: Kevin's iPad`, so the bench ran rather than skipped.

**§11.2's device rows hold, and the agreement is the tightest this file has recorded** - 371.9 and
387.4 against 376.7, 1480.2 and 1481.4 against **1489.4**, 2958.4 and 2959.1 against **2976.8**: 0.6%
at n = 2000 and 0.6% at n = 4000, on figures taken a run apart at a different commit. Per-dab that is
3.13-3.15 us against §11.2's 3.15-3.19. **Several stages have merged since those rows were taken,
including one that made an image dab 2.1x a round one, and the vector stroke walk did not move.**
That agreement is also what says this run was not distorted by the other session's build: the timed
work is the A13's, `xcodebuild` only streams the log, and the calibration rows were taken on an idle
Mac.

**The device ÷ simulator ratio for the append is 1.30-1.32 - the same 1.31-1.32 §11.2 measured for
the re-walk, and there was no reason to expect it.** The re-walk is ink and the append is three
quarters buffer (§11.9), so this is the M4's memory-bandwidth lead over the A13 coming out at
essentially its compute lead on the same path. It is MEASURED, not explained, and it is the third
path on which §1's ~1.3x holds against §10.2's one inversion. The n = 500 row reads 1.51 and is
excluded: it is the first row of the run, which is where §11.2 already puts its warm-up.

**The 0.75 ms this section inferred rather than measured was right, to the two figures it was
quoted at.** §11.9 measures one stroke's ink on the device at **0.75 ms at n = 2000 and 0.76 ms at
n = 4000**, against the 236 x 3.16 us = 0.75 ms this paragraph used to carry as INFERRED. The refusal
to infer the *rest* was also right, and §11.9 is that term.

To re-take either row:

```bash
TEST_RUNNER_PAINTAPP_BENCH=1 xcodebuild test -project PaintSoftware.xcodeproj -scheme PaintSoftware \
  -configuration Release -destination 'platform=iOS,id=E3B83820-DF74-5042-B52B-0D5BA17E4877' \
  -only-testing:PaintSoftwareUITests/StrokeDensityBench/testWhatTheIncrementalAppendBought \
  -parallel-testing-enabled NO -allowProvisioningUpdates -derivedDataPath build/DerivedDataDevice
```
**The `TEST_RUNNER_` prefix is load-bearing** and cost this section a run: a bare `PAINTAPP_BENCH=1`
sets the variable for `xcodebuild`, not for the runner process, so every test skips and the run
reports `** TEST SUCCEEDED **` with two skips and no `STROKE BENCH |` lines. The banner-versus-count
trap in one more costume.

**Run the two bench tests as separate invocations, not one.** `testWhatTheIncrementalAppendBought`
alone is **29.3 s of unyielding CPU in the runner** on the iPad 9 and §11.3 measured the XCTest
watchdog's SIGKILL somewhere past ~45 s cumulative; adding §11.9's 5.6 s to the same process spends a
third of the remaining margin for nothing. `build-for-testing` once, then one
`test-without-building` per test, which is also what makes the two comparable.

**What still costs the whole layer, deliberately.** Undo and redo, a layer transform, a cache
eviction, an element inserted anywhere but the end, a suppressed element, and an appended stroke
carrying a blend mode. The first three cannot say what moved; the last three *can* and are still
wrong to fast-path, because the display list is not associative - §11.6. Middle-of-list edits (the
eraser's cut and split modes, a lasso move, Clear, Recolour) are the dirty-rect version and are their
own item in [TODO.md](TODO.md); `Damage` is shaped so a `case region(CGRect)` can be added without
revisiting a single mutation site.

**One cost, and it is transient.** Between an append and the render that consumes it the cel holds the
standing picture alone - 8 MB at 2048x1024 - where the shipped code held nothing. It is the bitmap the
old path was about to allocate anyway, it is released the moment the render lands, and `hasCachedImage`
counts it so eviction can see it. The window it is held for shrank from 1.1 s to 2.6 ms at n = 2000
on the simulator, and **from 1.48 s to 3.4 ms on the owner's own iPad**, so this is strictly less
memory-over-time than before.


### 11.9 Where the append's milliseconds go: three quarters of it is moving 8 MB (2026-09-04)

§11.8 refused to infer this term and it was right to: it is canvas-sized buffer work, and §10.2 had
already caught that class of ratio **inverted** between this Mac and the device. **MEASURED on the
owner's iPad 9 (`iPad12,1`, A13, 3 GB, iOS 26.5.2), Release, Mac at 75.5% idle**, canvas 2048x1024,
by `StrokeDensityBench.testWhereTheAppendsMillisecondsGo`.

**The instrument is a slope rather than a stopwatch around a private method**, because there is no
seam between the blit and the walk and cutting one in would measure the seam. An append costs
`fixed + dabs x perDab`, and only the walk depends on how much was appended - so appending *k*
strokes before a single `render()` multiplies the ink by *k* and moves nothing else. Five points,
k = 1, 2, 4, 8, 16, median of three at each, least squares:

| n strokes | fixed cost | us/dab | one stroke's ink | one stroke, total | buffers' share | R² |
|---|---|---|---|---|---|---|
| 500 | 2.97 ms | 3.64 | 0.86 ms | 3.83 ms | 78% | 0.9968 |
| **2000** | **2.30 ms** | **3.17** | **0.75 ms** | **3.04 ms** | **75%** | 0.9999 |
| 4000 | 2.57 ms | 3.22 | 0.76 ms | 3.33 ms | 77% | 0.9997 |

**So the answer is ~2.5 ms of buffers against ~0.75 ms of ink: the append is three quarters memory
traffic and one quarter brush.** Which is the opposite of everything else in §11, where the dab count
was the only variable that mattered - and it is what makes the append flat: the term that dominates
it does not know how much is on the layer.

**Two operands, and they agree.** The slope is an independent re-derivation of §11.2's 3.16 us/dab,
off a different fixture on a different code path, and it lands at **3.17 and 3.22** at n = 2000 and
4000. The intercept has its own second reading - a **replica**, not the shipped path: a bare
`UIGraphicsImageRenderer` of the canvas's size with a standing picture drawn 1:1 into it, and then
the same with nothing drawn into it at all.

| replica arm | seconds |
|---|---|
| the 8 MB context, allocated and turned into a `CGImage`, nothing drawn | **0.57 / 0.59 ms** |
| the same, with the standing picture blitted 1:1 into it | **2.14 / 2.12 ms** |
| **the blit alone**, by difference | **1.55 ms** |

2.13 ms of replica against a 2.30-2.97 ms intercept, so **the buffer story accounts for essentially
all of the fixed cost** and the 0.2-0.8 ms left over is the rest of `renderLocked` - the lock, the two
memo checks, the tail slice, and releasing the previous 8 MB image. Both numbers are physically
sensible on an A13: an 8 MB zero-fill at 0.57 ms and a 16 MB read-plus-write at 1.55 ms are ~14 and
~10 GB/s.

**The two replica arms are a pair on purpose and the pair refuted a hypothesis.** One throws each
image away so the allocator hands back the same warm slab; the other retains all seven so every
iteration faults in pages it has never touched, which is what the shipped append does - the base it
draws *from* is the previous render's output and is still live while the new context is allocated.
**They measure the same, 2.14 against 2.12 ms**, so first-touch faulting is not in this number and a
warm-buffer replica is not flattering itself. That was the standing explanation for a 2.1x gap in the
first version of this fixture, and it was wrong: the gap was a four-point fit at R² 0.978, and the
fifth point closed it.

**`appendPreservesTheWalk`'s O(n) scan is below the noise, so "flat in n" is exactly true rather than
true to within it.** That backward-and-forward scan over the merged paint run is the only term left in
an append that grows with the layer, and if it mattered the fixed cost would rise across the table.
It reads **2.97 / 2.30 / 2.57 ms** at 500 / 2000 / 4000 - not monotone, and *largest* at the smallest
n. On an all-strokes cel it is one enum discriminant and one blend-mode compare per element against a
1.55 ms blit, and the arithmetic says it should be invisible; this is the measurement that says it is.

**What this makes the next optimisation, if anyone wants one.** Nothing in the ink half is worth
touching - 3.2 us a dab is the same walk the whole layer uses and §11.2 has already established it is
linear and flat. The 2.5 ms is one 8 MB blit plus one 8 MB allocation per pen-up, and it exists
because `renderLocalContent` must hand back an immutable `UIImage`. A mutable standing bitmap stamped
in place would remove both, and would cost the memo its immutability - which is the same trade
[RENDER.md](docs/RENDER.md) §3.8 makes carefully elsewhere, and is **not** proposed here: 3.4 ms a pen-up
is four frames' headroom at 60 Hz and nothing in §11.7 is waiting on it. Recorded so the next person
does not re-derive it.

### 11.10 The cross eraser: bounding a middle-of-list edit by the area it touched (2026-09-05)

The owner, on a build carrying everything from the previous session: *"right now when I draw a bunch
of brushstrokes and then use the cross eraser on them, I get a lagspike."* §11.8 made an **append**
incremental; every other edit still dropped the memo and re-walked the cel. TODO (41) is the rest of
it, and this is what it bought.

*"Cross eraser"* is `VectorEraserMode.cutToIntersection`, labelled **To Cross** — Mode 3, which
resolves and invalidates **once per touch sample**, so a 40-sample drag pays whatever one cut costs
forty times. Mode 2 (**Cut**) commits once at lift. Both now declare `VectorCanvas.Damage.region`
instead of `.everything`, and `repairableBase(quality:)` repairs that rectangle in the standing
picture rather than walking the list.

**Provenance.** MEASURED on an iPad Pro 13-inch M4 simulator, iOS 26.5, **Release**
(`ENABLE_TESTABILITY=YES`, which leaves `-O` on and only re-enables `@testable`), canvas 2048x1024,
the same 400 pt / 40-sample / size-18 fixture as the rest of §11 —
`StrokeDensityBench.testWhereACrossEraserDragSpendsItsTime`. **The before arm is the same commit with
`repairableBase` forced to return nil**, so the two arms differ in the feature and in nothing else:
not the compiler, not the brush chain, not the per-stroke transparency layer this session's other
work added. This Mac was at 84.4% idle for the before arm and 82.7% for the after arm, with one other
session's `xcodebuild` alive in both.

**The before arm reproduces §11.2's line, which is what says the harness is measuring the right
thing.** Its n = 1000 single-cut re-walk is 564.8 ms; times §11.2's measured 1.32 device ratio that
is **745 ms**, against §11.2's own iPad figure of **744.8 ms**. At n = 2000 it is 1142.9 x 1.32 =
1509 ms against 1489.4. So the "before" here is the same full re-walk this section has always
measured, reached by a different door.

**To Cross — a 40-sample drag across the densest part of the canvas.**

| n strokes | dabs before | dabs after | render total before | after | **worst single render** before | after | mean rectangle |
|---|---|---|---|---|---|---|---|
| 200 | 1,595,374 | **454,568** | 3.77 s | **0.73 s** | 137.3 ms | **40.8 ms** | 10.0% |
| 500 | 4,504,208 | **1,704,803** | 10.50 s | **2.80 s** | 283.2 ms | **96.8 ms** | 16.6% |
| 1000 | 9,040,998 | **3,932,797** | 22.36 s | **6.62 s** | 608.8 ms | **225.8 ms** | 21.6% |
| **2000** | 18,579,138 | **8,743,517** | 45.48 s | **15.20 s** | **1274.5 ms** | **463.2 ms** | 25.3% |

**Mode 2, a short flick through one or two lines — one cut, one render, which is the ordinary edit.**

| n strokes | dabs before | dabs after | render before | after | rectangle |
|---|---|---|---|---|---|
| 200 | 47,124 | **12,904** | 109.9 ms | **21.2 ms** | 10.8% |
| 500 | 117,567 | **62,579** | 296.5 ms | **109.8 ms** | 26.3% |
| 1000 | 235,284 | **147,020** | 564.8 ms | **259.2 ms** | 35.6% |
| 2000 | 470,664 | **293,664** | 1142.9 ms | **513.9 ms** | 35.6% |

**2.1-3.5x in dabs and 2.2-5.2x in wall clock — an order of magnitude less than §11.8's append got,
and the reason is in the rectangle column.** The append's prize was 105-832x because a new stroke's
damage is its own 236 dabs whatever the cel holds. A cut's damage is *the footprint of every stroke
it replaced*, and To Cross cuts **every** stroke whose centreline passes under the tip — so the
rectangle is the union of several 400 pt arcs' bounding boxes, and it **grows with density**: 10% of
the canvas at n = 200, 25% at n = 2000. The saving shrinks accordingly, and that is the guarantee
working rather than failing: cost scales with the area touched, and a denser drawing means a cut
touches more area. **Anyone quoting the 3.5x row should quote the 2.1x row beside it.**

**Half the repairs used to pay for two walks, and the pieces are what removed it.** A cut piece
re-anchored its dab walk, so its dabs sat at arc offsets its parent's did not and one near an end
reached past the parent's measured union; the render then widened the clip by what escaped and went
round again. MEASURED at **19 of 40 repairs**, and closed first by a margin of one brush diameter on
`regionDamage(replacing:)`, then for good by TODO (85): a piece replays its parent's walk, so every dab
it draws is one the parent drew and nothing can reach past the parent's union. The margin is gone with
the pieces that needed it; `UndoRepairLogicTests` reads zero widened repairs on the cut fixtures.

| n = 2000, To Cross drag | widened | render total | worst single render | dabs |
|---|---|---|---|---|
| repair, no margin | 19 of 40 | 21.34 s | 938.1 ms | 8,414,133 |
| repair, with margin | **0 of 40** | **15.20 s** | **463.2 ms** | 8,743,517 (+2.6%) |

**The worst single render is the number this feature exists for** and it halved again for 2.6% more
dabs. INFERRED at §11.2's 1.32: on the owner's iPad 9 the worst render of a To Cross drag at 2,000
strokes goes from **~1.68 s to ~0.61 s**.

**What is left of the spike is now the *other* half, and it is on the main thread.** `resolveShare`
went from 13% to **31%** at n = 2000 because the render half fell and the resolve half did not:
worst single resolve **250.1 ms before, 236.7 ms after** (INFERRED ~330 and ~312 ms on the iPad). The
bench's own split says the spatial-index rebuild is only 8.2 ms of that at n = 2000, so the rest is
the per-sample intersection search `VectorLayer.swift` already flags as *"if a drag ever stutters in
a dense drawing, this loop is where to look first."* **It is now the largest single term the artist
can feel, because unlike the render it does not run on `StrokeCanvasView.renderQueue`.** That is the
next lever on this path and nothing here touches it.

**And the guarantee is no longer byte identity, which is a deliberate trade rather than a
regression.** A repair whose rectangle cuts a transparency layer disagrees with the full walk by one
or two units out of 255 on pixels along the rectangle's edge — MEASURED on an eraser's
`destinationOut` group, a `.multiply` run's isolation layer and a plain source-over stroke group, so
it is the truncation and not the blend mode. It does not accumulate: ten repairs in a row come out at
the same one unit as one. The margin above widens the rectangle and so puts more layers across that
edge, which is the cost side of the trade. `RegionRepairLogicTests` pins the bound three ways — a
bigger delta, a difference outside the rectangle, or more differing pixels than the rectangle has
boundary pixels — and still demands exact identity of the renders that are full walks.

### 11.11 Undoing that cut: one rectangle, read backwards (2026-09-05)

The owner, on the build §11.10 measured: *"right now, erasing in a vector layer with a lot of strokes
is relatively good, but undo and redo causes some lag."* Both halves of that sentence are TODO (41).
§11.10 is the first half. The second is that **`VectorCanvas.bumpVersion()` declares
`Damage.everything`**, and `StrokeCanvasView.registerVectorUndo` restored its snapshot through it — so
pressing undo paid the whole-cel re-walk the cut itself had just avoided.

`VectorCanvas.restoreElements(_:changedInk:)` is the seam now. The idea it turns on is that **one
rectangle serves both directions**: it bounds every pixel where the two lists differ, and that reads
the same way forwards and backwards. `StrokeCanvasView.foldGestureDamage` accumulates the union of
every `.region` the gesture's own edits declared and hands the same rectangle to both closures.

**The half the caller cannot bound is measured rather than declared.** What *departs* is still in the
list with its footprint measured by the last walk, so `regionDamage(replacing:)` bounds it exactly as
a cut's forward edit is bounded — which is why an undone *append* is cheap with no rectangle from
anybody, and so is a brush stroke's undo.

**Provenance.** MEASURED on an iPad Pro 13-inch M4 simulator, iOS 26.5, **Debug**, canvas 2048x1024,
the same 400 pt / 40-sample / size-18 fixture as the rest of §11 — `UndoRepairBench`. **Both arms run
in one process on one canvas, alternating undo and redo**, so the machine costs them equally; median
of three presses. This Mac was at 96.3% idle at the start with no other `xcodebuild` alive, and the
run reproduced a first one taken under contention to within 4%. Debug rather than §11.10's Release,
so the wall clock here is not comparable to that table's — the **dabs** are, and they are
configuration-invariant.

**Mode 2 (Cut) — a short flick through one or two lines, one commit, one undo press.**

| n strokes | undo dabs before | after | undo ms before | after | redo ms before | after | rectangle |
|---|---|---|---|---|---|---|---|
| 200 | 47,200 | **12,980** | 171.3 | **40.9** | 171.5 | **39.3** | 10.8% |
| 500 | 118,000 | **63,012** | 440.2 | **191.1** | 437.3 | **189.7** | 26.3% |
| 1000 | 236,000 | **147,736** | 852.2 | **461.2** | 853.4 | **459.5** | 35.6% |
| 2000 | 472,000 | **295,000** | 1709.9 | **919.6** | 1698.0 | **916.9** | 35.6% |

**Mode 3 (To Cross) — one touch sample, which is one of the forty a drag commits.**

| n strokes | undo dabs before | after | undo ms before | after | redo ms before | after | rectangle |
|---|---|---|---|---|---|---|---|
| 200 | 47,200 | **9,912** | 167.3 | **25.0** | 167.8 | **24.7** | 3.5% |
| 500 | 118,000 | **45,784** | 412.9 | **131.1** | 412.5 | **134.0** | 16.5% |
| 1000 | 236,000 | **130,508** | 875.5 | **409.0** | 886.5 | **415.2** | 25.7% |
| 2000 | 472,000 | **290,280** | 1767.0 | **892.3** | 1767.5 | **897.2** | 31.9% |

**1.6-4.8x fewer dabs and 1.8-6.7x less wall clock, and the curve has §11.10's shape for §11.10's
reason.** The rectangle is the union of the footprints of every stroke the cut replaced, so it grows
with density — 3.5% of the canvas at 200 strokes, 32-36% at 2,000 — and the saving shrinks with it.
**Anyone quoting the 6.7x row should quote the 1.8x row beside it.** At the density that prompted the
report the honest sentence is: an undo press at 2,000 strokes went from 1.71 s to 0.92 s. That is
half, not an order of magnitude, and it is what a bound proportional to area can buy once the area is
a third of the canvas.

**The before arm reproduces the shipped path exactly, which is what says the harness measures the
right thing.** Its dab counts are the whole cel — 47,200 / 118,000 / 236,000 / 472,000, i.e.
`wholeLayerDabs` to the dab — and its n = 1000 full re-walk is 852.2 ms against §11.10's Release
564.8 ms on the same fixture and 235,284 dabs, a Debug:Release ratio of **1.51** on this path.
**§12, taken the same day and independently, is what says that 1.51 is the right order** — the Debug
penalty is ~25x on the dab walk alone and **1.86x** once the dabs are stamped through CoreGraphics,
and an undo press is almost entirely the latter. So the milliseconds here are within a factor of two
of Release rather than the sixty this file's Debug figures used to be caveated with.
INFERRED through that and §11.2's measured 1.32 device ratio: on the owner's iPad 9 an undo press
after a Mode 2 cut at 1,000 strokes goes from **~745 ms to ~403 ms**, and at 2,000 strokes from
**~1.51 s to ~0.81 s**.

**What the artist was seeing was not a freeze.** The re-walk runs on `StrokeCanvasView.renderQueue`,
so the app stays responsive throughout — what "lag" names is **the old picture standing there** for
three quarters of a second after the press, which is the same thing §11.8 named for pen-up. That
matters for what to fix next: this is a throughput number, not a main-thread one, and the main-thread
term on this path is still Mode 3's per-sample intersection resolve (§11.10's closing paragraph).
This bench sees that term as `cutOnce`, and in Debug it is enormous — **7.66 s for one Mode 3 sample
at 2,000 strokes** against Mode 2's 1.03 s for the whole flick. Nothing here touches it.

**The limit this section claimed was permanent, and was not: a redone *append* paid the full walk.**
The paragraph that stood here read *"and it always will"*, on the grounds that the ink coming back has
never been drawn on that canvas, so no footprint exists for it — BRUSH.md §12 stage 8 having refuted
deriving a box from the brush. **The first clause was true of the canvas and false of the history.**
That ink *was* drawn, immediately before, by the walk that measured it; what was missing was somewhere
to keep the measurement across the round trip. `VectorCanvas.vacatedInk` is that place and the numbers
are below. Nothing about §12 stage 8 changed: this is the measurement, not a derivation from the brush.

**Which eraser modes that limit touched:** **neither cut mode**. Modes 2 and 3 *replace* strokes with
pieces, so both directions of their undo have something departing and something arriving, and both were
bounded — which is the whole table above. **Mode 1 (`.erase`, the eraser-is-a-stroke mode) appends a
`destinationOut` punch**, so its undo was cheap (the punch departs and is measured) and its redo was
the full walk. It is bounded now for the same reason a brush stroke's redo is, and by the same table.

**And one trap in the harness, because it is the kind that reads as a result.** `StrokeDensityBench`'s
`medianSeconds(runs:)` times the same body three times over, which is right for `bumpVersion()` — it
declares `.everything` whatever the list already holds, so all three runs are the same full walk — and
**wrong for the region path**. The second of two identical restores finds nothing arriving and nothing
departing, declares `.region(.null)`, and `repairClip` refuses a null rectangle, so it falls through
to a full walk: the median of three would have been a full walk, and the after arm would have measured
as no improvement at all. `UndoRepairBench.alternatingUndoRedo` alternates instead, which is what the
artist does anyway.

### 11.11a Everything above was about the eraser, and the owner did not mean the eraser (2026-09-06)

The correction, in full, because the reading above cost a pass:

> *"why erase? My bit about the undo/redo being slow was just it being slow in general, not
> specifically tied to an undo/redo of an erase. … Undoing and redoing while there are a lot of
> strokes can be laggy, a few hundred milliseconds sluggish."*

**Before generalising anything, the first question is which of two things "laggy" names**, because the
answer decides whether a cheaper render helps at all. The render an undo triggers is dispatched off the
main thread (`StrokeCanvasView.refreshDisplay`, RENDER.md §2.13), so the app either freezes for a few
hundred milliseconds or it keeps responding and shows the *previous* picture for that long. §11.11
asserted the second from reading the code. **MEASURED, and it is the second, decisively** —
`UndoRepairBench.testWhatAnUndoPressSpendsOnTheMainThreadAgainstWhatTheRenderCosts`, driving
`CanvasManager.undo()`/`redo()` end to end (the finalize, the closure, the notice,
`refreshUndoRedoState`, the thumbnail schedule) with only the two lines that live on a `UIView` left
out. **Release**, iPad Pro 13-inch M4 simulator, iOS 26.5, canvas 2048x1024, §11's fixture, median of
five presses on an idle machine, one stroke drawn then undone and redone:

| n strokes | undo press | redo press | undo render | redo render | press as % of the wait |
|---|---|---|---|---|---|
| 200 | 0.44 ms | 0.44 ms | 5.2 ms | 116.1 ms | 7.9% / **0.37%** |
| 1000 | 1.94 ms | 1.89 ms | 60.5 ms | 571.2 ms | 3.1% / **0.33%** |
| 2000 | 3.89 ms | 3.80 ms | 127.5 ms | 1135.6 ms | 3.0% / **0.33%** |
| 4000 | 7.84 ms | 7.33 ms | 201.8 ms | 2275.1 ms | 3.7% / **0.32%** |

**So 96–99.7% of the wait is a render that is not on the main thread, and the owner's "few hundred
milliseconds" is the redo row at 1,000 strokes.** `canvas.rasterizations` does not move across a press,
which is the operand that says the split is real rather than assumed. The press itself is ~2 µs an
element — six passes over the display list building id sets and diffing survivors — which is under a
frame everywhere up to 2,000 and about half a frame at 4,000; it is worth knowing and it is not the bug.

**Two other main-thread terms an undo causes, measured because they would not be fixed by anything
cheaper in the render.** The debounced thumbnail regen costs 3.9–8.0 ms when it fires 400 ms later at
2048x1024 and **21.7 ms at 4096²**. And the **raster** arm — a texture-snapshot undo, which none of this
work touches — is **0.02 ms a press and 0.00 ms to display, at both 2048x1024 and 4096²**: it swaps one
`RasterLayerTexture` reference and `renderIfNonEmpty` hands back a memoized image. There is nothing to
fix there.

**The asymmetry in that table is the whole finding.** A redo costs 5.6–11.3x its own undo, on the same
one stroke, because the undo bounds itself off the departing stroke's measured footprint and the redo
declared `.everything`. That is not an eraser story at all — it is the commonest pair of presses in the
app, and it is what §11.11's *"and it always will"* paragraph had written off.

**`VectorCanvas.vacatedInk` is the fix — one table and two small methods.** `restoreElements` already forgets the
footprints of the elements leaving the list; it now hands them to a small table on the way out, keyed by
id, and `restoreDamage` uses an arriving id's remembered rectangle when the caller has none. It is a
**hint, not a promise**, and that distinction is the safety argument: a `paintedBounds` entry lets the
walk *skip* an element, while this is spent only on sizing the rectangle. The arriving element still has
no `paintedBounds` entry, so `renderLocalContent` draws it, measures it, and widens the clip if it
escaped — a stale rectangle costs a retry and cannot draw a wrong picture. Only strokes are ever in it,
because only strokes are ever measured, and `vacatedInk` (named `rememberedInk` when this was written;
TODO(45)) asks each arrival for its `stroke` rather
than looking the id up and hoping.

**Entries live until their id comes back, not for one round trip.** Keeping only the last restore's
would make the first redo of a run cheap and leave the rest at `.everything` — and the owner's sentence
is a run of presses, not a pair. The table is therefore sized by what is *out* of the display list and
pruned when an id returns. What the prune does not reach is a step `UndoHistory.trim()` has evicted, so
there is a cap, and it is derived rather than picked: every swap that feeds the table charges the
history 512 bytes an element against `UndoBudget.maxCostBytes`, so that quotient bounds how many ids
the whole history can name, and past it the surplus is dead by arithmetic. On the 64 MiB floor that is
~131k entries at 48 bytes each — under a tenth of what the history is holding for the same ids.

**The same Release table taken again after the fix, on the same machine in the same configuration** —
the headline of the pass, because it is the whole press-to-picture wait:

| n strokes | undo press | redo press | undo render | redo render | redo render before |
|---|---|---|---|---|---|
| 200 | 0.46 ms | 0.45 ms | 4.9 ms | **4.9 ms** | 116.1 ms |
| 1000 | 1.91 ms | 2.09 ms | 59.4 ms | **51.0 ms** | 571.2 ms |
| 2000 | 3.76 ms | 4.10 ms | 124.4 ms | **103.4 ms** | 1135.6 ms |
| 4000 | 7.56 ms | 8.25 ms | 199.3 ms | **171.3 ms** | 2275.1 ms |

**11.2x at 1,000 strokes and 13.3x at 4,000, and the redo is now slightly *cheaper* than the undo it
mirrors** — it stamps the one arriving stroke where the undo re-stamps every survivor whose footprint
reached the vacated rectangle. **The press span did not move** (0.46/1.91/3.76/7.56 against
0.44/1.94/3.89/7.84), which is the operand that says the table this added costs nothing measurable —
`rememberVacatedInk` walks the table rather than the arrivals for exactly that reason. The thumbnail
flush and the raster arm are unchanged.

**And the two arms side by side on a drawn stroke, which is what says the whole-cel walk is what went
away** — `UndoRepairBench.testUndoAndRedoAfterADrawnStroke`, both arms alternating in one process,
**Debug** (so comparable to §11.11's tables and not to the Release table just above):

| n strokes | undo dabs before | after | redo dabs before | after | undo ms before | after | redo ms before | after | rectangle |
|---|---|---|---|---|---|---|---|---|---|
| 200 | 47,200 | **3,304** | 47,436 | **3,068** | 189.4 | **12.9** | 212.7 | **15.4** | 2.0% |
| 500 | 118,000 | **24,780** | 118,236 | **24,308** | 640.2 | **78.0** | 784.1 | **78.1** | 4.2% |
| 1000 | 236,000 | **50,740** | 236,236 | **47,436** | 1202.0 | **140.6** | 1243.2 | **122.7** | 3.6% |
| 2000 | 472,000 | **119,888** | 472,236 | **106,200** | 1848.3 | **289.4** | 1821.5 | **251.9** | 3.2% |

`repairsWidened` and `repairsAbandoned` are **0 at every row**, which is what says the remembered
rectangle bound rather than merely ran — a redone stroke is the same `VectorStroke` value that left, so
unlike a cut piece it does not re-anchor its dab walk and needs no margin.

**Read the redo columns as this pass's and the undo columns as §11.11's.** The `before` arm is
`bumpVersion()`, which is the state of the code before *either* pass, so the undo column is §11.11's
improvement re-measured on a drawn stroke rather than an eraser cut — and it is much larger there
(6.4–14.7x, against the cut's 1.8–6.7x) for the reason that section already gives: one stroke's
footprint is **2–4% of the canvas** where a cut's union of parents is 10–36%. The redo column,
**7.2–13.8x**, is the half that did not exist before today.

**The 200-stroke row is not the interesting one.** At the density the owner reported the honest
sentence is: **a redo at 2,000 strokes went from 1.82 s to 0.25 s in Debug**, and by §12's 1.86x
CoreGraphics ratio and §11.2's 1.32 device ratio, INFERRED at roughly **1.29 s → 0.18 s on the owner's
iPad 9**. Unlike the cut's prize this one does *not* shrink much with density — the rectangle is one
stroke's footprint, which does not grow when the cel gets busier — so the 7.2x row and the 13.8x row
are the same story rather than two.

**What is still `.everything`, honestly.** A departing fill, image, text object or video: the walk
measures no footprint for them (`renderLocalContent` says why), so `restoreDamage` cannot bound what
leaves and returns `.everything` however good the caller's rectangle is. That is the undo of a fill and
the undo of a text commit. A **rewrite in place** — recolour, Apply Brush, a text object re-edited under
its own id, a video's crop fields, a motion-group retag, a transform key's pose — must stay at
`.everything` *(closed by §11.11f, which bounds it at the mutation site)* and now says so through `CanvasManager.ElementSwap.rewritesInPlace`: the footprints
`restoreElements` drops are chosen by id difference, so a rewritten element would keep a measurement
that is no longer true of it and a later region edit could skip it on that measurement. That is the one
case where a bound is a wrong picture rather than a slow one, and it is why the parameter has no
default. The lasso move is in it: `VectorCanvas.drawn(_:through:widthScale:)` preserves an element's id
by explicit design, so every nudge is a rewrite.

**And a property of chaining repairs that no single-repair test could see.** A redo repairs from the
base the *undo's* repair produced, so it inherits that press's seam wherever it is not redrawing.
MEASURED in `testTheRedoneAppendDrawsWhatAFullReWalkDraws`: 15 bytes, **worst by 1 out of 255**, in a
3x5 box two points outside the redo's clip and inside the undo's. Repairs compose and so do their
seams, so the honest bound on a chain is the union of its clips rather than the last one. It cannot
grow past a rounding unit — each press redraws its own clip from the bottom of the stack.

### 11.11b The press is cheap only when nothing is rendering, and the artist is never in that case (2026-09-08)

§11.11a's table is right and is not a bound on what the artist waits. It reports **0.44–7.84 ms** for an
undo press on the main thread, and `UndoRepairBench` measures one press, waits for the render, and
measures the next — so it structurally never races a press against a live render. The owner, on a
6000×6000 document (`CanvasManager.maxCanvasExtent` exactly, 36 megapixels) on a 3 GB iPad 9:

> *"When I try to lay strokes down and undo it, I am met with a lot of lagspikes and stutter when the
> brush is lifted. Sometimes, brushstrokes that I layed down dissapear. This really should not happen,
> **the canvas size should not ever impede on main thread lag**."*

**MEASURED from their own `ActionRecorder` trace, which is a main-thread latency instrument nobody had
read it as.** A `touch` line carries the `UITouch`'s hardware timestamp; the `model`/`note`/`recognizer`
line logged next carries `CACurrentMediaTime()`, on the same base, so the gap between them is how
long the main thread took to notice. Across 62 touches in
`recording-20260907-234101.jsonl` the median is **20 ms** and the tail is **110, 130, 170, 180 and
220 ms**, every one of them around the undo taps.

**The mechanism, and it is a lock scope rather than an algorithm.** `VectorCanvas.lock` was held across
`renderLocked` — an O(canvas-pixel) rasterize that `StrokeCanvasView.startVectorRender` dispatches to a
background queue — while `restoreElements(_:changedInk:)`, which `CanvasManager.undo()` reaches
synchronously from the two-finger tap, took the same lock. So the press waited out whatever render was
running, and that wait is a function of the canvas's area.

**MEASURED, `UndoContentionBench`, iPad Pro 13-inch M4 simulator, iOS 26.5, Debug, one slot under
`simlock`, 300 strokes, an undo landing 5 ms into the append render the previous stroke kicked off** —
the same binary either side of the lock narrowing:

| | undo, render in flight | that render | render still running |
|---|---|---|---|
| 6000², before | **25.57 ms** | 29.7 ms | no |
| 6000², after | **1.70 ms** | 29.7 ms | yes |
| 3000², before | 3.46 ms | 9.9 ms | no |
| 3000², after | 1.18 ms | 9.0 ms | yes |

Uncontended, for scale: 1.15 ms before and 2.43 ms after, one measurement each, so the difference
between *those* two is noise — the finding is that the contended figure has joined them.

**The before row's press is the render's whole remainder** — 29.7 ms of render minus a 5 ms head start
is 24.7, and the press took 25.57 — which is the operand that says it was waiting rather than working.
The renders are 29.7 ms on both rows, so the 15x is where the waiting went and not how much work there
was. And the two before rows are the owner's sentence in two numbers: 3.46 ms at 3000², 25.57 ms at
6000², same strokes, same edit, 7.4x the press for 4x the area, the press tracking the canvas and
nothing else.

**What is left after the fix is §11.11a's own figure**, which is what should be left: 1.70 ms against
1.15–2.43 ms uncontended, i.e. the O(element-count) bookkeeping plus scheduling, and none of the render.

**And the render's own cost is still the canvas's, which this measured on the way past.** The two arms
draw identical strokes, so their dabs are identical; four times the area cost 3.0–3.3x the render
(9.0–9.9 ms at 3000² against 29.4–29.7 at 6000²). At a fixed stroke count a vector render is its
buffer. `renderLocalContent` builds a `UIGraphicsImageRenderer` at the **canvas's** size on every walk
and, on an append or a repair, draws the whole standing base into it first — deliberately, since the
base is the picture outside the clip too. So a one-stroke edit on a 6000² canvas allocates 144 MB and
blits 144 MB in and out however small the damage rectangle is. `incrementalBase` and `regionBase` are
*not* a second copy — at the identity transform each holds the very object `cachedImage` holds — so the
two canvas-sized bitmaps alive during a render are the old memo and the new output — the term §11.12
measures as the whole of a pen-up's residual cost. Making a one-stroke edit cost less than the canvas
is a different feature: `cachedImage` is a single `UIImage` to eleven consumers, and making it tiled is
RENDER.md §3.8's striped composite generalized, with §3.8's own size-keyed-memo trap waiting in it.

### 11.11c A cel thumbnail cost the canvas, warm memo or cold (2026-09-08)

§11.11b closed the *press*. This is the other main-thread term the same trace points at, and the one
BUGS.md filed without a number: `CanvasManager.init` debounces `thumbnailRegenSubject` by 400 ms on
`RunLoop.main`, so `flushPendingThumbnailRegens` → `celThumbnailImage` → `PixelOps.rasterize` runs on
the main thread after every stroke and every undo.

**`PixelOps.rasterizeUncached` draws four tiers into the caller's buffer, and three of them are
`UIImage`s that resample as they are drawn — so a flatten into a small buffer costs the small buffer
for those three. The vector tier is a *drawing*, and it was being asked for a picture at the canvas's
own resolution and then resampled down.** On the owner's 6000×6000 `Test1` that is a 36-megapixel
image squeezed into a 480-point box.

**The entry said it was "free exactly when the memo is warm". That is wrong, and it is the finding.**
A warm memo removes the *walk*; what is left is the resample, and the resample is the whole
canvas-area term. MEASURED at **34.1-35.1 ms warm at 6000x6000, flat in stroke count**. §11.11a's
3.9-8.0 ms at 2048x1024 and 21.7 ms at 4096² are that same resample at those areas, not a floor
somebody had already paid down.

**MEASURED by `ThumbnailRenderBench`, iPad Pro 13-inch M4 simulator, iOS 26.5, Release, one slot under
`simlock` on an idle machine (81% idle), both routes alternating in one process on one canvas, median
of five.** The *canvas-sized* arm is `rasterizeUncached` as it stood for a vector-only cel, kept
verbatim in the bench; the *reduced* arm is `CanvasManager.celThumbnailImage`.

| canvas | strokes | canvas-sized, cold | canvas-sized, warm | reduced, no slot | **reduced, after a stroke** |
|---|---|---|---|---|---|
| 6000² | 4 | 56.7 ms | 34.1 ms | 1.40 ms | **1.08 ms** |
| 6000² | 40 | 68.1 ms | 35.1 ms | 3.44 ms | **1.22 ms** |
| 6000² | 300 | 136.4 ms | 34.1 ms | 18.1 ms | **1.50 ms** |
| 2048×1024 | 4 | 22.2 ms | 15.2 ms* | 1.14 ms | **2.63 ms*** |
| 2048×1024 | 40 | 71.6 ms | 15.1 ms* | 17.1 ms | **5.54 ms*** |
| 2048×1024 | 300 | 74.4 ms | 3.9 ms | 19.8 ms | **1.09 ms** |
| 2048×1024 | 1000 | 211.2 ms | 3.5 ms | 59.2 ms | **1.03 ms** |

\* **The two starred rows are the first two the process ran and carry its warm-up** — first-touch of
the gradient caches, the renderer's lazy state and the first multi-megabyte allocations. The tell is
that `canvasSizedWarm` reads 15.1-15.2 ms on them and 3.5-3.9 ms on the two rows below, on a term that
is a function of the buffer alone and cannot depend on stroke count. `measureRow` warms per row and
that is not enough for the *first* row of a run; read those two as noise rather than as a shape. The
Debug run of the same bench, where the same two rows land differently, agrees with everything else
here.

**Read the last column first: ~1.0-1.5 ms across an 18x range of canvas area and a 250x range of
stroke count.** *"The canvas size should not ever impede on main thread lag."* Against the warm
column that is 3.4-3.6x at 2048×1024 and **23-32x at 6000×6000**.

**The middle two columns are the design decision, and the first version of the fix got it wrong.**
"Walk the cel at the thumbnail's resolution" alone is the `reduced, no slot` column: right about the
canvas — it is flat in area — and O(every dab on the cel), which at a thousand strokes is **59.2 ms
against the 3.5 ms resample it replaced**, a 17x regression in Release and a 50x one in Debug, on a
document the owner plausibly has. The `canvas-sized` route is O(area) and the naive reduced route is
O(content); neither dominates. **A rule that picked the cheaper of the two would still be O(one of
them).** So the reduced path was given its own memo and its own two bases —
`VectorCanvas.reducedRender`, the same trio TODO (41) built for the native render, one resolution
down — and the cost became O(what changed), which is neither.

**The whole main-thread term, through the shipped entry point** — `manager.undo()`, then the debounced
flush it queued, driven synchronously as `UndoRepairBench` drives it, five presses:

| canvas | flush | canvas-sized walks across five flushes |
|---|---|---|
| 6000² | **2.33 ms** | 0 |
| 2048×1024 | **1.31 ms** | 0 |

**And it no longer queues behind the display's own render**, which was a second stall on the same
path. `rasterizeLock` spans every rasterize so that two threads asking for one picture share it; a
reduced render shares nothing with a native one, so it takes the lock no more. MEASURED with an undo's
background render 5 ms in and still walking: **thumbnail 2.01 ms against a render of 82.0 ms**, with
`renderStillRunning` true — `UndoContentionBench`'s operand, for its reason.

**What the tile costs in fidelity, and it is real rather than absent.** Source-over of overlapping
dabs is not linear, so coverage resolved at 480 points is not coverage resolved at 6000 and averaged
down — the reduced tile reads very slightly bolder. MEASURED on the finished 120-point tile, worst
channel difference of 255:

| canvas | 8 strokes | 300 strokes |
|---|---|---|
| 6000² | 21 | 36 |
| 2048×1024 | 27 | 49 |
| 1024² | 20 | 25 |

Mean difference over the bytes that differ is **2.2–3.5**, and `ThumbnailRenderLogicTests` bounds the
worst at 64 with a control arm — a tile of an entirely different drawing scores **255** — plus an ink
coverage compare that MEASURED **488 inked pixels against the canvas-sized route's 490**. Side by
side at 4x the two tiles are indistinguishable; the bench writes that image out.

**Three other consumers had the same shape and are fixed by the same line**, none of them the ones the
brief for this pass expected:

- **The onion skin.** `OnionSkinRasterCache` asks `PixelOps.rasterize(cel:canvasSize:)` at a *reduced*
  size and got a canvas-sized vector render every time.
- **The gallery tile.** `ProjectStore` mints its recipe with `RenderSizing.fitting(320×320)`, so every
  visible leaf was rendered at canvas size and resampled — inside a save.
- **The `RenderResolution` knob.** At 50% and 75% the leaves were rendered at 100% and resampled, so
  the knob reduced the *composite* and not the leaf renders under it. It does now.

**The eyedropper and the export do not have it**, which is worth writing down because they are the two
this was expected at. The eyedropper takes `RenderSizing.native` deliberately — its own doc says a
reduced composite would blend the neighbours into the sampled colour — and **export composites
nothing at all**: since RENDER.md §3.9 its only pixel source is the bake store, so it never reaches
`PixelOps.rasterize`.

**What is left is `cel.derived`**, the other branch of the same line, which still renders at canvas
size — see BUGS.md.

### 11.11d The four kinds the walk never measures, bounded off their own geometry (2026-09-10)

TODO (41)'s first box. `restoreDamage`'s departing loop opened `guard let stroke = element.stroke else
{ return .everything }`, so **a departing fill, placed image, text object or video forced the whole-cel
walk whatever rectangle the caller passed** — the undo of a fill and the undo of a text commit paid the
cel that §11.11a had just stopped charging for a stroke.

**The item's own proposed fix was to measure a fill's path bounds into `paintedBounds`, and that turned
out to be the wrong table.** `paintedBounds` is a *promise that the element has not changed since*, and
the walk skips on it; an entry there is a thing that has to be forgotten at every rewrite site and
cleared on every `.everything`. None of that is needed, because the geometry these four are drawn from
is stored **on the element**, and a restore is handed the element. `VectorCanvas.derivedFootprint(of:)`
is a pure function of the value — no table, no lifetime, nothing to invalidate — and both directions of
a restore call it. So the box is closed by deleting a guard rather than by adding a cache.

**The containment argument, per kind, because the safety bar here is higher than anywhere else in §11.**
An under-declared rectangle for a *stroke* costs a second walk: `renderLocalContent` measures what it
draws and widens the clip when something escapes. Neither half of that reaches these four — the walk
takes no measurement of them, and a **departure**'s damage is stale pixels *outside* the clip, where by
construction nothing draws and so no escape could be detected even for a stroke. A rectangle that is too
small here is a ghost on the canvas with no retry behind it.

| kind | bound | why it holds |
|---|---|---|
| fill | `cgPath.boundingBoxOfPath` + 1 | antialiasing is per-pixel coverage *of the path*, so a pixel the path does not reach gets none. Exact by construction, which is what separates it from a dab walk. |
| placed image | `quad(of:)`'s bbox + 1 | the bound and the picture read the *same* `placement` through the *same* function, so they cannot drift |
| video | the same, source rect inflated 1 local unit first | the placeholder's border is stroked at `max(2/s, 0.5)` local units about a line inset `1/s`, so above `s = 4` its outer edge stands `0.25 − 1/s` local units proud of the natural rectangle |
| text, `autoSize` clear | `frame.boundingBox` + 1 | all three arms of `draw(text:…)` pass `clip: !autoSize` into a real `CGContext.clip` on the box |
| **text, `autoSize` set** | **`.everything`, deliberately** — *closed by §11.11e the next day, with a measurement of the glyph ink* | the box was grown by `CTFramesetterSuggestFrameSizeWithConstraints`, a *typographic* extent, and glyph ink runs past it by whatever a font's italic overhang, swashes or accents care to. `TextMeasure.inkBounds` claims a superset from line boxes and is right in practice, but "in practice" is a claim about font files rather than about this code. |

**MEASURED, Release, iPad Pro 13-inch M4 simulator, iOS 26.5, canvas 2048×1024, §11's fixture** —
`UndoRepairBench.testUndoAndRedoAfterAFill`. A 300 × 200 pt ellipse, which is 2.9% of the canvas and the
shape of a lasso fill on the owner's document. Both arms in one process on one canvas, alternating undo
and redo, median of three presses; **two whole runs on an idle machine (96.9% idle, no other
`xcodebuild` alive), agreeing to within 2%** — the second run's figures are in brackets.

| n strokes | undo dabs before | after | undo ms before | after | redo ms before | after |
|---|---|---|---|---|---|---|
| 200 | 47,200 | **8,496** | 108.3 (106.6) | **11.0 (10.4)** | 108.3 (106.9) | **11.1 (10.5)** |
| 500 | 118,000 | **24,544** | 269.9 (263.9) | **24.2 (24.0)** | 269.2 (264.1) | **24.5 (24.1)** |
| 1000 | 236,000 | **46,492** | 536.8 (529.8) | **44.6 (43.7)** | 539.1 (526.0) | **44.7 (44.1)** |
| 2000 | 472,000 | **93,928** | 1071.9 (1049.6) | **89.5 (88.1)** | 1074.3 (1055.7) | **88.4 (88.4)** |

**9.8–12.1×, and it is far larger than §11.11's 1.8–6.7× for the eraser's undo for a reason the
rectangle column states.** That table's rectangle grew with density — 3.5% of the canvas at 200 strokes,
32–36% at 2,000 — because it is the union of the footprints of every stroke a cut replaced. **A fill's
rectangle does not grow with anything**: it is the fill, 2.9% at every stroke count, so the saving holds
its shape all the way up rather than eroding. `repairsWidened` and `repairsAbandoned` are 0 in every row,
which is the operand that would move if the bound were an estimate.

INFERRED through §11.2's measured 1.32 device ratio: on the owner's iPad 9 the undo of a fill at 1,000
strokes goes from **~709 ms to ~59 ms**, and at 2,000 from **~1.41 s to ~118 ms**.

**The fill arm puts an `NSKeyedUnarchiver` round trip on the main thread inside the canvas's lock, and
it costs nothing measurable.** `VectorFillElement` stores its path as archiver `Data`, so asking where a
fill is means decoding a `UIBezierPath` — during a press §11.11a measured at 0.44–7.84 ms, and a lasso
fill's contour is not four points. MEASURED, `UndoRepairBench.testWhatTheFillArmAddsToThePressItself`,
Release, n = 2000, `restoreElements` timed **alone** with no render, alternating, median of five, two
runs on a 98% idle machine:

| what departs | undo press | redo press |
|---|---|---|
| fill, 4-point path | 4.01 / **3.78** ms | 4.49 / **4.16** ms |
| fill, 250-point path | 3.79 / **3.78** ms | 4.09 / **4.08** ms |
| fill, 1500-point path | 3.82 / **3.79** ms | 4.12 / **4.12** ms |
| one stroke (control, unarchives nothing) | 3.77 / **3.75** ms | 4.15 / **4.09** ms |

**Flat across a 375× range of path size and equal to the control**, and in the first run the *4-point*
path was the slowest row, which is what noise looks like. The press is six passes over a 2,000-element
display list at ~2 µs an element (§11.11a); one path decode disappears into that. Worth having the
number rather than the assumption, because the same reasoning would not survive a fill arm that reached
for a *render* — which is why `TextMeasure` exists as measure-only and why nothing here calls it.

**The redo column is the same size and that is not a duplicate row.** The bench passes `changedInk: nil`
on purpose, to measure the mechanism rather than `CanvasManager+Fill`, which does pass `addFill`'s
rectangle — so the *shipped* redo of a lasso fill was already bounded and only the undo moved. What the
nil arm prices is every other departure and arrival of these kinds that has no caller rectangle: a
placed image, a video, Clear-on-selection, and a text object whose box has been resized.

**Two things this does not touch, and they are the rest of TODO (41).** An `autoSize` text object still
pays the cel in both directions — the row above says why, and the route to closing it is a *measurement*
of glyph ink rather than a bound derived from the box; **§11.11e is that measurement, and the row is
closed.** And a **rewrite in place** (Recolour, Apply Brush,
a text re-edit, video crop and speed, motion-group retags, `keyPoseRestoringRest`, every lasso-move
nudge) still cannot be bounded by this mechanism at all: it preserves the element's id by design, so the
id-difference analysis sees no departure and no arrival, and `derivedFootprint` cannot help — the
element's *old* geometry is gone by the time anybody asks. That case needs the old footprint forgotten
and the new one bounded, which is two rectangles from a place that currently supplies neither. **§11.11f
is that place, and the box is closed.**

### 11.11e The pristine text box, bounded by measuring its glyph ink (2026-09-11)

TODO (41)'s second box. §11.11d left one kind on `.everything` on purpose: a text object whose box
nobody has resized. A **sized** box clips its own glyphs, so its frame bounds its ink by proof. A
**pristine** (`autoSize`) box was grown by `CTFramesetterSuggestFrameSizeWithConstraints`, a
*typographic* extent that glyph ink runs past by whatever a font's italic overhang, swashes or accents
care to — and a departure has no escape check behind it, so a rectangle that missed those pixels would
be a permanent ghost. The item asked for a measurement of what CoreGraphics actually rasterises, and
that is what shipped: `TextMeasure.glyphOutlineBounds(of:)` is `CTLineGetImageBounds` on every line of
the *same* `CTFrame` the flatten draws, flipped as `TextLayout.draw` flips, carried through the same
`affineTransform` that arm concatenates, unioned. Measure-only — one framesetter pass and one bounds
query per line, no context, no bitmap — for the reason `TextMeasure` exists at all. The two arms the
affine map does not cover are answered by a union: the warp's ink is inside `frame.boundingBox.integral`
by construction (the bitmap it carries onto the quad *is* the box), and the collapsed-quad fallback is
the same outline measurement at the bounding box's size.

**The outline is exact and the raster is not, and the difference is the one number this section had to
measure.** `CTLineGetImageBounds` agrees with the union of every glyph's own `CTFontCreatePathForGlyph`
bounds to a hundredth of a point on Zapfino (`TextInkFootprintLogicTests.testTheOutlineBoundsAreTheUnionOfTheGlyphPaths`),
so the "claim about font files" §11.11d worried about does not arise — the image bounds are the
outline. But CoreGraphics widens hairline features to about a pixel so they do not vanish, and snaps
glyph origins to a fraction of one, so ink lands past the outline. MEASURED as *reach* — the outline's
edge against the index of the outermost pixel carrying any alpha, so a pad `p` device pixels holds
exactly when `p > reach − 1` — on the iOS 26.5 simulator, over **307 faces** (every face the picker
exposes) upright at 48 pt and **1,728 cases** of twelve overhanging faces × eight strings × three sizes
× two rotations × three resolutions:

| where | furthest reach past the outline | on |
|---|---|---|
| native | **1.49 px** | system italic "fJf", 40 pt, turned 2.3 rad |
| half resolution | 1.54 px | Chalkduster "fJf", 12 pt, turned 2.3 rad |
| quarter resolution | **1.72 px** | system face with combining marks, 12 pt, upright |
| every face, upright, 48 pt | 1.04 px | Zapfino "Qfjy ÂÊÑ" |

So one pixel would hold everywhere measured, with 0.28 px to spare at the coarsest resolution, and
**`TextMeasure.glyphRasterOvershoot` is 2 — the whole-pixel cover.** The sweep asserts both halves: the
padded rectangle contains every non-transparent pixel of every case (the containment proof), *and* the
reach stays under the constant (the spare pixel, as a checked claim rather than a hope). One pixel less
reddens the second on 230 cases, Zapfino first; two pixels less reddens the containment itself on the
same 230, Zapfino upright first, by exactly 1.0 px. A departure that misses a pixel is a ghost and one
that repaints two extra rows is nothing, which is why the cover is a pixel and not a fraction.

**The pad is a device-pixel figure, and that is what decides its unit.** A repair of the declared
rectangle can run at native or at the standing reduced slot's resolution (`reducedRender`), where one
pixel of overshoot is `1/resolution` canvas points — and a request at any other resolution rebuilds the
slot from a full walk, so those two are the only resolutions a rectangle declared *now* can ever be
repaired at. `derivedFootprint(of:lowestResolution:)` therefore pads by `overshoot / min(1, slot)`,
read at the press. The sweep renders the reduced picture *first*, so the slot is standing at the press,
which is the thumbnail path's order; a mutation that ignores the slot fails it at quarter resolution
(system italic "fJf", 12 pt) by exactly the pixel the arithmetic predicts.

**MEASURED, Release, iPad Pro 13-inch M4 simulator, iOS 26.5, canvas 2048×1024, §11's fixture** —
`UndoRepairBench.testUndoAndRedoAfterAnAutoSizeTextObject`. A title the way an artist places one: the
system face, bold, 96 pt, "Scene 12 — take three", ~900 × 115 pt across the middle of the canvas, 3.4%
of it, in a box nobody resized. Both arms in one process on one canvas, alternating undo and redo,
median of three presses, `changedInk` nil in both directions (which is what the shipped text commit
passes); **two whole runs on an idle machine (90.2% and 91.8% idle, no other `xcodebuild` alive),
agreeing to within 5% on every row past the first** — the second run's figures are in brackets. The
200-stroke row's *before* column read 353.9 ms the second time against 112.5 the first, on identical
dab counts; it is the first row measured and the only one to move, which is what noise looks like.

| n strokes | undo dabs before | after | undo ms before | after | redo ms before | after |
|---|---|---|---|---|---|---|
| 200 | 47,200 | **15,576** | 112.5 (353.9) | **14.8 (15.3)** | 111.3 (365.0) | **15.0 (15.3)** |
| 500 | 118,000 | **42,244** | 269.7 (267.0) | **34.8 (34.7)** | 270.8 (267.4) | **35.0 (35.0)** |
| 1000 | 236,000 | **82,836** | 538.2 (529.9) | **65.9 (69.4)** | 538.6 (530.8) | **66.2 (69.6)** |
| 2000 | 472,000 | **162,368** | 1082.0 (1059.2) | **128.2 (127.8)** | 1080.6 (1061.1) | **128.6 (128.1)** |

**7.4–8.4×, flat across the range, and less than the fill's 9.8–12.1× for a reason the dab column
states.** A title is a strip the width of the canvas's middle, so at 3.4% of the area it crosses the
footprints of a third of the strokes — 82,836 dabs re-stamped against the fill's 46,492 at 2.9% — and
what a repair re-stamps is every stroke whose footprint reaches the rectangle, whole. That is the
mechanism working, not failing: a long thin rectangle touches more strokes than a round one of the
same area. `repairsWidened` and `repairsAbandoned` are 0 in every row. INFERRED through §11.2's
measured 1.32 device ratio: on the owner's iPad 9 the undo of a title at 1,000 strokes goes from
**~710 ms to ~87 ms**, and at 2,000 from **~1.43 s to ~169 ms**.

**The press itself does not move, which is the number §11.11d said a measuring arm might not survive.**
`derivedFootprint`'s text arm resolves the font and runs one CoreText framesetter pass plus one image-
bounds query per line, on the main thread inside the canvas's lock. MEASURED,
`UndoRepairBench.testWhatTheTextArmAddsToThePressItself`, Release, n = 2000, `restoreElements` timed
alone with no render, alternating, median of five:

| what departs | undo press | redo press |
|---|---|---|
| one word, 64 pt | 3.78 ms | 4.14 ms |
| the title above | 3.78 ms | 4.15 ms |
| eight wrapped lines, 40 pt | 3.88 ms | 4.24 ms |
| one stroke (control, measures nothing) | 3.75 ms | 4.13 ms |

Within 0.13 ms of the control at eight lines and within 0.03 ms at one, against §11.11d's fill rows of
3.78–4.16 ms on the same fixture: a CoreText pass at text-box size is the well-under-a-millisecond
`TextLayout`'s header claims, and it disappears into the six-pass list walk.

**Deleting a label by emptying it is a removal, and is registered as one now.** `commitTextToVector`
answered `.rewritesInPlace` for any session that had reopened an object — deletion included — so
undoing a deleted label paid the cel. An emptied box *removes* its id (`removeTextLocked`), and an id in
one list and not the other is exactly what `restoreElements` bounds by difference; only a retype keeps
the id with different content and still says `.everything`.
`UndoRepairLogicTests.testTheTextCommitBoundsAnAddADeletionAndARetype` (renamed since; TODO(45))
drives all three
through the real session API, and `TextUndoFootprintUITests` drives the add, its undo and redo, the
deletion and its undo from a fresh document, reading the glyph pixels and the stroke's off the screen.

**Found while driving it, and not this section's to fix:** after the on-screen keyboard leaves, the
editor's layout stays compressed until the next tap on a control, which restores it and is not
delivered — BUGS.md, 2026-09-11.

### 11.11f A rewrite in place, bounded at the mutation site (2026-09-11)

TODO (41)'s last box, and the prerequisite TODO (42) names. Recolour, Apply Brush, a text retype, a
video's crop and speed, an animation-group retag, `keyPoseRestoringRest` and every lasso-move nudge put
an element back **at its own index under its own id with different content**. `restoreElements`
chooses the footprints it drops by id difference, so it saw nothing, and every one of those edits
declared `.everything` in the forward direction and in both presses — a whole-cel walk, ~142 ms at the
owner's density and 745 ms at 1,000 strokes. §11.11d closed with *"two rectangles from a place that
currently supplies neither"*; this is that place.

**The idea is that a rewrite is a departure and an arrival under one id, and each half is bounded by
exactly the argument that half already has.** `VectorCanvas.restoreElements(_:changedInk:rewriting:)`
takes the ids a caller *may* have rewritten. For each one in both lists it reads the **old half** off
the same tables a departure is read from — `paintedBounds` for a stroke, `derivedFootprint` for a
fill, an image, a video or a text object — *before* the splice, and the **new half** off the new value:
`derivedFootprint` again for a non-stroke, which is a containment proof, and for a stroke a **hint**,
`strokeInkHint(of:)`. The union is the damage. The hint is the old measurement when nothing that places
or sizes a dab changed (a colour, an opacity, a tag — the comparisons are buffer-identity checks on the
shared sample arrays), and otherwise `StrokeGeometry.bounds(of:padding:)` — the centre line's box —
padded by `StrokeGeometry.stampRadius(forPressure: 1)` at the *new* brush plus `BrushStamper.applyScatter`'s
amplitude, `2 × radius × (|across| + |along|)`. These are the terms the residue collector and
`maxPaintReach` already read; nothing was re-derived.

**Why a hint is enough for a stroke and would not be for anything else** is `vacatedInk`'s argument,
one step further. The rewritten element loses its `paintedBounds` entry, so `renderLocalContent` draws
it, measures it and widens the clip if it escaped (`LocalContent.escaped`). A stroke's under-declared
new half costs a second clipped walk and cannot draw a wrong picture; a non-stroke's is never estimated.
BRUSH.md §12 stage 8 refuted a box derived from the brush as a *bound* — `ResponseCurve` does not clamp
— and that ruling stands: the hint is spent on sizing the rectangle and on nothing the picture depends
on. MEASURED: `repairsWidened` is 0 across every row of both bench tables below, and the mutation that
pads by the *old* brush's reach reads 1 with the picture still right, which is the retry doing what it
is for.

**The brief asked for the old and new halves to be captured once at the forward edit and reused by the
undo, and that would be wrong.** An undo of a rewrite is a rewrite through the same method, and it reads
its departing half off the canvas *at the press* — the footprint the last render measured, which the
forward edit could not know. If the forward hint was too small and the render widened past it, a
remembered rectangle would under-declare the ink now standing, outside the clip, where nothing can
notice. `registerVectorElementsUndo` captures no rectangle for a rewrite; `ElementSwap.rewritesInPlace`
carries the ids and both closures hand them to the seam.

**And the brief's rule that an unknown footprint must degrade to `.everything` is refuted for one case,
by an invariant rather than a guess.** A rewritten *stroke* with no `paintedBounds` entry contributes
nothing to the old half. An entry is only ever removed by `.everything`, which drops every base a repair
could start from, or by a region site that declared a rectangle containing the element's ink — which
every standing base then carries in its pending region (`applyToRegionBase` unions, never replaces). So
a stroke with no entry has its old ink in no base or inside a region the next repair already redraws.
This is the case TODO (42) lives in: a slider's second tick arrives before the first tick's render has
measured anything, and `.everything` there would be a full walk on every tick but the first.
`testASecondRewriteBeforeTheFirstHasRenderedIsStillBounded` moves one stroke A → B → C with no render
between, and the mutation that reddens its picture is in `applyToRegionBase` — `rect` in place of
`standing.region.union(rect)` leaves the ink at A as a ghost. A *departing* stroke with no entry still
says `.everything` (`regionDamage(replacing:)`); the same argument would relax it and nothing has asked.

**Two things fell out that were not asked for.** A null region is now a proof that no pixel changed
and **every memo stands** (`invalidateRenderOnly`), which closes the bench trap §11.11 records — two
identical restores cost one walk — and makes the lasso-move nudge with the latch armed cost **no walk
at all**: the lifted pieces are suppressed, this canvas's picture is of everything else, and a rewrite
of suppressed elements contributes nothing to either half. Each nudge used to pay a whole-cel walk for
the picture the canvas already had; the commit's un-suppression is the one `.everything` that draws the
moved ink. And `inkOfArrivals`' stroke arm falls back to the hint for a stroke this canvas has never
walked, which is what made a Recolour under Cut boundable — the pieces a straddling stroke is split into
arrive under fresh ids nobody measured, and the default membership *is* Cut — and what bounds
Clear-on-selection's forward edit and the undo of a committed nudge.

**MEASURED, Release, iPad Pro 13-inch M4 simulator, iOS 26.5, canvas 2048×1024, §11's fixture** —
`UndoRepairBench.testUndoAndRedoAfterARecolourAndAnApplyBrush`. Fifty strokes rewritten, the fifty
nearest the canvas's centre, which is a lasso around one part of the drawing rather than fifty picked at
random across it. Both arms in one process on one canvas, alternating undo and redo, median of three
presses. This Mac was at 77.4% idle before the run with **one other session's `xcodebuild` alive** and
96.6% after; the per-class figures are within the ranges §11.11d and §11.11e report for the same
`bumpVersion()` arm (541 / 1,093 ms at 1,000 / 2,000 against their 537–538 / 1,072–1,082), which is
what says the contention cost the headline nothing measurable.

| n strokes | undo dabs before | after | undo ms before | after | redo ms before | after | rectangle |
|---|---|---|---|---|---|---|---|
| 200 | 47,200 | **30,916** | 110.9 | **59.3** | 111.6 | **59.2** | 38.4% |
| 500 | 118,000 | **61,596** | 270.3 | **103.3** | 271.7 | **102.9** | 24.3% |
| 1000 | 236,000 | **104,312** | 541.2 | **166.8** | 548.9 | **166.7** | 18.2% |
| 2000 | 472,000 | **200,836** | 1092.6 | **302.7** | 1086.2 | **301.6** | 16.1% |

Recolour of 50. **Apply Brush of 50** to a brush at twice the reach (`dab.size` 2):

| n strokes | undo dabs before | after | undo ms before | after | redo ms before | after | rectangle |
|---|---|---|---|---|---|---|---|
| 200 | 47,200 | **31,152** | 108.8 | **60.2** | 154.7 | **104.4** | 39.9% |
| 500 | 118,000 | **61,596** | 270.9 | **106.3** | 320.8 | **151.9** | 25.6% |
| 1000 | 236,000 | **108,560** | 541.1 | **172.3** | 597.8 | **219.9** | 19.4% |
| 2000 | 472,000 | **206,028** | 1087.3 | **315.1** | 1156.4 | **365.2** | 17.2% |

**1.9× at 200 and 3.6× at 2,000, and the curve runs the *opposite* way to the cut's.** §11.10's rectangle
grew with density because a cut replaces every stroke under the tip; a fifty-stroke selection is a
fixed set, and the fifty nearest the centre of a 200-stroke scene span 38% of the canvas where the same
fifty at 2,000 are a tight cluster at 16%. So the saving grows with density, which is the direction the
owner's complaint is in. At the density that prompted the report the honest sentence is: undoing a
recolour at 2,000 strokes went from 1.09 s to 0.30 s. `repairsWidened` and `repairsAbandoned` are 0 in
every row of both tables. The Apply Brush redo is slower than its undo in *both* arms (365 against 315
after, 1,156 against 1,087 before) because it stamps the wider brush, which is more pixels a dab and
not a property of the mechanism. INFERRED through §11.2's measured 1.32 device ratio: on the owner's
iPad 9 undoing a recolour of fifty strokes at 1,000 goes from **~714 ms to ~220 ms**, and at 2,000 from
**~1.44 s to ~400 ms**.

**What one tick costs before the render — the number TODO (42) needs.** MEASURED,
`UndoRepairBench.testWhatARewriteTickCostsBeforeTheRender`, Release, n = 2,000, `restoreElements` timed
**alone** with no walk, alternating, median of five:

| tick | undo press | redo press |
|---|---|---|
| recolour of 50 | 4.50 ms | 4.51 ms |
| Apply Brush of 50 | 4.52 ms | 4.52 ms |
| size × 1.5 of 50 | 4.52 ms | 4.51 ms |
| one stroke (control, §11.11a's press) | 3.95 ms | 4.32 ms |

**The hook adds ~0.2–0.5 ms to a press that was already ~4 ms**, and the three shapes are
indistinguishable: the recolour's buffer-identity comparison and the fifty sample walks of the other two
disappear into the six-pass list walk. The hook does not walk the cel: it adds a set lookup to the
departure pass every restore already made, and one pass over the new list — only when something is
rewritten — to pair each rewritten id with its old value.

**So, to (42)'s question — is the live slider buildable, and what will a tick cost.** Yes. A tick is
~4.5 ms on the main thread at 2,000 strokes and a render of the selection's own rectangle off it —
~300 ms at 2,000 for a fifty-stroke selection covering a sixth of the canvas, ~60 ms at 200 — and a tick
that arrives before the previous render has measured anything is bounded the same way rather than
falling to the cel. What (42) still owed above this seam — a preview-then-commit so a drag is one undo
step, and what to do with a render the next tick has made stale — is §11.11g, which shipped the tool
and measured the drag. `RewriteUndoFootprintUITests` drives the whole thing from a fresh document —
draw, lasso, recolour through the picker, undo, redo — reading the recoloured line's pixels and its
neighbour's off the screen.

**Not converted, and why.** `applyInterpolationState` restores whole display lists for every canvas an
interpolation step touched and knows nothing about which same-id elements changed; a rewritten set it
cannot name would be every id, which is a canvas-sized rectangle and the full walk it already pays. The
three motion-group retag sites' *forward* edits do declare their ids and are bounded; their undo is that
wholesale swap and stays `.everything`.

### 11.11g The live slider over a selection, and the frame that used to be thrown away (2026-09-11)

*§29 superseded the tick this section measures: a tick no longer writes the document, so there is no
render to land and no landing rule to choose for an edit. What follows is the measurement of the path
as it was, kept for what it established about the walk.*

TODO (42) shipped on §11.11f's seam: the Select panel's Colour, Size and Opacity each open a session
(`CanvasManager.beginSelectionEdit`), rewrite the caught elements in place on every tick through
`restoreElements(_:changedInk:rewriting:)` (`previewSelectionEdit`), and commit one undo step on lift
(`commitSelectionEdit`). The tick is the press §11.11f timed, plus the session's own rewrite of the
caught elements and the publish that ends in `refreshDisplayIfStale`.

**The coalescing question was answered the other way round from how it was asked.** §11.11f closed
with *"a render that is dropped when the next tick lands rather than queued … what it does not do is
stop the walk"*. Two things about that turned out to be true of the shipped code before (42) touched
it, and one turned out to be wrong:

- **The requests were already coalesced.** `StrokeCanvasView` keeps one serial render queue and
  `DeferredVectorRender.step` asks for at most one rasterize per version; a request the canvas has
  outrun costs one lock acquisition (`render(quality:ifStillAtVersion:)`'s cheap look) and no walk.
  MEASURED below: 180 ticks produce 36 walks at 200 strokes and 7 at 2,000 — one per walk-time, not
  one per tick.
- **The walks were already the right number.** Every walk that runs is a picture of a version the
  artist asked for a few ticks ago, and at a held finger the next one starts the moment it finishes.
- **What was wrong was what happened to the picture.** `DeferredVectorRender.mayShow` requires the
  rendered version to be the canvas's *current* one, so under a finger moving faster than a walk not
  one of those walks reached the screen: **0 frames in three seconds of dragging, at either density**
  (the `mayShow` rows below). The canvas froze on the pre-drag picture until the finger paused for a
  whole walk. Stopping the walk when superseded — the fix as asked — would have kept that 0 and done
  less work to earn it: with ticks faster than a walk, every walk is superseded.

So the change is `DeferredVectorRender.landing`: a finished rasterize the canvas has outrun, with a
newer one already running and a version newer than the picture on screen, is **shown as the frame for
the instant it was asked at**, recorded as displayed *not at all* (`displayedVectorVersion` stays
stale, so `refreshDisplayIfStale` keeps asking), and the request queue behind it stays at one entry.
`shownVectorVersion` is the ordering guard, so two stale frames cannot land backwards.

**MEASURED, `SelectionEditBench`, Release, iPad Pro 13-inch M4 simulator, iOS 26.5, canvas 2048×1024,
§11's fixture, 87.7% idle at the end of the run.** Three seconds of the Size slider — 180 ticks, 16 ms
apart — through the shipped session, over a loop grown about the centre until the selection's own
classifier reaches **fifty strokes** (which under Cut catches those fifty). The display is scheduled
exactly as `StrokeCanvasView` schedules it, restated from the same two pure functions, under each
landing rule in turn, both arms in one process on one canvas. `frames` is how many pictures reached
the base slot *while the finger was down*; `walk` is the render of the selection's rectangle.

| n strokes | rule | tick (median / max) | frames in 3 s | walks | walk median | latency after last tick | rectangle |
|---|---|---|---|---|---|---|---|
| 200 | `mayShow` (before) | 1.1 / 44.6 ms | **0** | 36 | 81.5 ms | 138.9 ms | 48.5% |
| 200 | `landing` (after) | 1.1 / 42.2 ms | **34** | 36 | 81.0 ms | 103.7 ms | 48.5% |
| 2000 | `mayShow` (before) | 5.9 / 8.2 ms | **0** | 7 | 547.3 ms | 1031.1 ms | 32.7% |
| 2000 | `landing` (after) | 6.0 / 24.2 ms | **5** | 7 | 558.5 ms | 1110.8 ms | 32.7% |

**At the owner's density the drag went from a frozen picture to eleven frames a second**, and at
2,000 strokes from frozen to a picture every ~560 ms. The tick itself is 1.1 ms at 200 and ~6 ms at
2,000 — §11.11f's 4.5 ms seam plus the session's rewrite of fifty elements, the two `current(of:)`
comparisons that decide whether anything changed, and the publish. Nothing in the tick walks the cel.
The walks and their count are the same under both rules, which is the operand that says the change
spent no extra work; the latency after the last tick is at most two walks under either and the
differences in that column are within the run-to-run spread of the walk itself (547 against 558 on
the same fixture). The rectangle is wider than §11.11f's 16% because a loop that *reaches* fifty
400-point arcs is a third of this canvas, where §11.11f's fifty-nearest-the-centre rewrote a cluster
whose boxes need not be reached by one loop; a first draft of this bench that used that union
reached 756 elements and measured a different thing from the one it was named for.

**What is still owed, and is not owed by this item.** A walk of the selection's rectangle at 2,000
strokes is 550 ms, so a frame every half second is what the artist gets at that density; the tick is
not the cost, the walk is, and §11.11b already says a vector render is its buffer. A cheaper *preview*
walk while the finger is down — `.preview` quality, which strokes paths rather than stamping dabs — is
the obvious next step and was not taken here, because the intermediate frame has to be the same
picture the commit will show or the artist is being shown a lie that lands the moment they let go.

### 11.12 The disappearing strokes: what the window actually is, on the owner's own document (2026-09-09)

§11.4 read the defect off the source and §11.8 shrank it by two orders of magnitude without closing
it. This is the first measurement of it on **the document the owner reproduces it in**, which they
supplied on 2026-09-09 along with the step nobody had:

> *"the only time I have observed them happen reliably on the ipad is in my the Test1, after setting
> the canvas padding up (to max for instance)."*

**MEASURED on an iPad Pro 13-inch M4 simulator, iOS 26.5, Debug, on `Test1` itself** — 4096², three
layers, heaviest vector cel **302 strokes** — by `StrokeHandoffBench`. A "pen-up" is one `addStroke`
followed by the `render(quality:ifStillAtVersion:)` that `StrokeCanvasView.startVectorRender` runs,
which is the window exactly. Median of five, each iteration in its own `autoreleasepool`.

| | canvas | median pen-up | dabs stamped on the walk |
|---|---|---|---|
| as saved | 4096² | **14.4 ms** | 85 |
| padding raised to its max, live | **6000²** | **27.3 / 30.2 ms** (two runs) | 85 |

**The hypothesis that raising the padding takes the incremental append away is REFUTED, and the dab
column is the operand that refutes it.** An append walks only the tail, so it stamps the new stroke's
own 85 dabs; a full walk of that cel would stamp thousands. It reads **85 on both sides**, so the
append is running as well after a `setCanvasPadding` as before it — a resize hands every cel a brand
new `VectorCanvas` with no memo, and the first render rebuilds the base that every later one appends
to. `setCanvasPadding` itself cost **2.6–3.8 ms** on this document.

**What the padding does is 2.1x the area, and the residual cost is area.** §11.9 measured an append
as ~75% buffer traffic on an 8 MB canvas; the canvas here is 67 MiB and then 137 MiB, and 14.4 → 30.2
is 2.10x against an area ratio of 2.146. So the window is one canvas-sized allocation plus one
canvas-sized blit, and *"scales with canvas area, not stroke count"* — which BUGS.md's entry already
predicted — is now measured rather than reasoned.

**That is also the whole answer to "why can the owner hit it reliably and nobody else could".** §11.8's
2.57 ms was at the owner's 2048x1024 baseline, 2.1 megapixels; 6000² is **17.2x** that area. Nobody
starts a stroke inside 3 ms; a 30 ms window on a Mac is, by §11.8's own device-to-simulator ratio,
comfortably over a tenth of a second on the iPad 9 — which is not a race at all, it is just how long
the stroke is missing for.

**The fix costs nothing in either direction, and both halves are measured.** `UnlandedInk` holds the
finished stroke's *display image* — the bitmap that was already on screen a moment earlier — and
releases the `StrokeScratch` that produced it, where the shipped code held the whole scratch. So the
main thread does no more work than before (nothing is composited at pen-up; §2.13 stands) and the
memory is a **reduction**, not an addition:

| at | one held picture, ordinary stroke | one held picture, canvas-crossing stroke | the second canvas-sized overlay this refused |
|---|---|---|---|
| 4096² | **2.6 MiB** (1169x584) | 64.0 MiB | 64.0 MiB |
| 6000² | **2.6 MiB** (1169x584) | 137.3 MiB | 137.3 MiB |

MEASURED the same run, `bytesPerRow × height` off the bitmap rather than a footprint, so it is the
app's own allocation and not the pool's. **The held picture does not scale with the canvas**, because
`StrokeScratch`'s window is the stroke's own box: the two columns differ only where a stroke really
does cross the canvas, and that stroke's window is canvas-sized while it is being drawn anyway. The
set is bounded by how far a pen travels in one render, which is the same few hundred points at 512²
as at 6000².

**And the `TEST_RUNNER_` prefix does not work on a simulator destination**, which cost this section a
run. §11.8's note is right about a *device*; MEASURED 2026-09-09 on Xcode 26.5, a simulator run echoes
`TEST_RUNNER_PAINTAPP_BENCH = 1` in its build settings, the runner process never sees `PAINTAPP_BENCH`,
every test skips, and the run reports `** TEST SUCCEEDED **`. Use the device's own environment instead
— `xcrun simctl spawn "$UDID" launchctl setenv PAINTAPP_BENCH 1`, before the run.

---

## 12. What Debug actually costs, measured instead of remembered (2026-09-05)

This file has leaned on one remembered figure in a dozen places — CLAUDE.md's *"Debug measured 62x
slower than Release"* on the alpha-mask render path — and every Debug number here carries a caveat
built on it. **It could not be checked, because `xcodebuild test -configuration Release` did not
build.** A single `@testable import PaintSoftware` in `SampleRecordLogicTests.swift` was illegal in
Release (`ENABLE_TESTABILITY` is a Debug-only setting) and failed the whole test target; it was
deleted 2026-09-05 and nothing else changed, so the shipping build is untouched. §11's own Release
simulator rows date from `912340a` and `eeefdee`, both taken *before* that import landed at
`96adbe8` — Release worked, then stopped, and the handoff that inherited the breakage called it
pre-existing.

**MEASURED 2026-09-05** on an iPad Pro 13-inch M4 simulator, iOS 26.5, a dedicated warm device (**not**
erased — §6's timing exception), this Mac at 92–93% idle with no other `xcodebuild` running, checked
before and after. `DabCostBench`, **three samples each way, alternated Debug/Release/Debug/Release**
so drift would show as disagreement between the pairs; spread within a configuration was under 5% on
every row.

| what is being timed | Debug | Release | Debug ÷ Release |
|---|---|---|---|
| `testAShippedPresetsPerDabCost` — the dab walk into a `CollectingDabTarget`, **no CoreGraphics at all** | 2.794, 2.913 µs/dab | **0.121, 0.109** µs/dab | **~25x** |
| `testTheWholeReWalkIncludingRasterization` — the same walk, stamped into a `RasterLayerTexture` | 6.463, 6.352, 6.375 µs/dab | 3.338, 3.485, 3.502 µs/dab | **1.86x** |
| `testWhatThePadsRewalkCostsAtItsStrokeCap` — `PADREWALK`, a Chalk stroke across the brush pad | 44.05, 44.08, 43.05 ms | 42.20, 42.48, 44.63 ms | **1.01x** |

**The Debug penalty is not one number, and §7 said so before anyone could measure it.** §7 argued
that each of its rows is a sum of a Swift half — *"tight scalar loops with bounds-checking and no
inlining in Debug"* — and an already-optimised CoreGraphics/Metal half that barely notices the
configuration, and that a quotient therefore cannot cancel the penalty. **That is now measured rather
than argued**: the Swift half is ~25x, the framework half is 1.0x, and a realistic mixture lands
wherever its proportions put it. §7's instruction to treat 1.86x as a ceiling stands, and the reason
it stands is this table.

**Two consequences worth acting on.**

**Every Debug figure in this document is a mixture, so "divide by 62" was never available** — and the
figures most in need of correction are the ones that look least in need. The pad re-walk is the
example: `BrushEditorModel.maximumStrokes` and `BrushEditorLogicTests` both recorded 18–44 ms a stroke
and both said, correctly and uselessly, that the artist's real number could not be taken and this was
therefore a worst case. It is not a worst case. It is **the** number, to within a percent, because
`BrushStamper` on that path is dominated by CoreGraphics compositing rather than by its own walk. Both
comments now carry the measurement instead of the caveat.

**Conversely the pure-walk numbers were up to 25x too pessimistic**, and those are the ones §11.2 and
§11.2a/b are built out of. §11's rows were taken in Release and are unaffected; anything taken this
pass with `CollectingDabTarget` or with a bench that excludes rasterization is not, and wants dividing
by something near 25 rather than by 1.86 before it is compared to a §11 row. **The rule: name what the
timed region is made of before quoting a Debug÷Release ratio at it.**

**The mechanics, for the next session.** A Release test run costs more wall clock to *build* than a
Debug one and the same to run: `SWIFT_COMPILATION_MODE = wholemodule` plus `-O` over the test target's
~300 files, and `ONLY_ACTIVE_ARCH = YES` is set for Debug only, so Release compiles arm64 **and**
x86_64. Pass `ONLY_ACTIVE_ARCH=YES` on the command line for a simulator run if that matters; do not
put it in the project, where it also reaches the device build. Nothing else about the two
configurations differs for the test target.

---

## 13. The memory audit's own measurement, and what it changed (2026-09-06)

RENDER.md §5 stage 7. §9 above is what the *device* said about [BUGS.md](BUGS.md)'s twelve-site census;
this is what the census's sites cost **at the owner's canvas on a document the shape the owner draws**,
which is the question a ranking has to answer before anything is built. §9's own closing note asks for
exactly this: its `w·h·4` column is a table of ceilings.

**MEASURED on a dedicated iOS 26.5 simulator (iPad Pro 13-inch M4), 2026-09-06, at 2048x1024**, by
`PaintSoftwareUITests/MemoryAuditBench.swift`. Every figure below marked *counted* is a sum over the
app's own accounting — cache entry bytes, `MTLBuffer.length`, `bytesPerRow × height`. Figures marked
*footprint* are `task_vm_info.phys_footprint` and include the runner and the fixture.

**The machine is not the owner's iPad and the budget differs**: `CompositorBudget.textureBudgetBytes`
is 768 MB here (an 8 GB device, at the clamp) and **192 MiB** on the iPad 9. Rows that depend on the
budget are re-taken with `budgetOverrideBytes` set to the iPad 9's, and say so.

### 13.1 The baseline — a hundred-cel vector document, twelve strokes a cel

| | vector render memo | flatten memo | counted total | footprint |
|---|---|---|---|---|
| at rest | 8.0 MB (1 entry) | 8.0 MB | 16.0 MB | +24 MB |
| after a 100-frame scrub | **104.0 MB (13 entries)** | 192.0 MB (24 entries) | **296.0 MB** | +321 MB |

**The scrub row is the *baseline*, taken at `61c1b17` before this stage.** `MemoryAuditBench` is one
file and the same test reports **96.0 MB in 12 entries** on the current tree, because the registry
below is what evicts now; §13.8 is that number and what it is worth. The thirteenth entry is the one
the old evictor kept because it ran a playhead tick behind the render that made it.

**The counted total explains 92% of the footprint, and it only does because of an autorelease pool.**
The first run of this reported **+1,617 MB** for the same scrub and would have gone into this document
as unbounded growth; wrapping each frame in `autoreleasepool` took it to +321 MB with the counted
figures unchanged. CLAUDE.md's warning about a harness measuring its own pool, in this file's own
clothes, caught before it was written down rather than after.

**The flatten memo is bounded and the vector render memo was not.** 192 MB is 24 entries at 8 MB — the
count binding under a 768 MB budget on this machine, and the *bytes* binding at 192 MiB on the iPad 9.
The 104 MB beside it had no bound at all except `vectorRenderCacheLimit = 12`, which is 96 MB at the
owner's canvas, **768 MB at 4096²** and 12 GB at 16383². The same twelve.

### 13.2 The six sub-items, ranked by what the measurement says

| # | site | MEASURED | built? |
|---|---|---|---|
| 1 | vector render memo, un-budgeted | 104 MB after a scrub; 768 MB at 4096² by the same rule | **yes** — byte budget + LRU registry |
| 2 | fill session, no budget and no valve | **76 MB** a bucket gesture (38.0 B/px), 84 MB lasso; 608 MB at 4096²; 9.7 GB at 16383², where the allocation fails silently | **yes** — budget, valve, notice |
| 3 | undo charged a flat 512 an element | 1.8× **over** at 1,000 strokes; **265× under** on one long stroke | **yes** — `VectorUndoCost` |
| 4 | the per-playback-tick evictor | **0.168 ms a tick** at 300 cels, 0.070 at 100, 0.005 at 12 | **yes** — deleted; a tick is 0.028 ms now |
| 5 | `MemoryPressure` seam | 0 bytes; six hand-rolled `UIApplication` subscriptions | **yes** — one seam, and a warning now trims |
| 6 | blanked hosts keep their pixels | **unmeasurable here**; see 13.5 | **no** — declined |
| 7 | `SaveSnapshot` on the main actor | **0.7 MB** for 20 raster cels, **0.2 MB** for 300 vector cels | **no** — declined, see 13.6 |

### 13.3 The fill session, counted rather than read off the source

MEASURED by summing `MTLBuffer.length` over a live session: **38.0 bytes per canvas pixel** for a
bucket fill and **42.0** for a lasso one over a uniform reference. The census read 34 and 44 out of the
source and was wrong in both directions — the four it missed are the CPU copy of the reference the
session keeps for `seedColor(atX:y:)`, and the lasso's second reference colour is *conditional*, so 44
is the worst case rather than the figure. `MetalFillSession.predictedBytes` is the worst case (46 with
two colours) and `MemoryBudgetLogicTests` pins it equal to `allocatedBytes` for a real session.

Per *canvas* pixel, when this was measured; **per window pixel since §22** — the session is cut to
the region being filled, so at the owner's canvas a fill of a shape is the shape's window and a fill of
the page grows to it. `fillBudgetBytes` sizes the window rather than refusing it, `hasHeadroom`
declines when the moment is wrong and raises `CanvasNotice.Kind.fillNeedsMoreMemory` — where the
16383² case used to be `makeBuffer` returning nil inside a `guard`, so the artist tapped the bucket
and **nothing happened at all**.

### 13.4 Undo: BUGS.md said 3–6× over, §9 item 4 said 33–264× under, and both were half right

MEASURED two ways that agree once the double-count is removed:

| edit | charged | retained | |
|---|---|---|---|
| one stroke onto a 1,000-stroke cel | 0.98 MB | **0.55 MB** | 1.8× over |
| one 5,631-sample stroke onto an empty cel | 512 B | **135,720 B** | 265× under |

The retained figure in the first row is `phys_footprint` across **thirty real undo steps**, and it is
the measurement that settles an argument arithmetic loses. `MemoryLayout` says an entry holds two
arrays of 1,000 × 576 bytes; the allocator says **one**. Both are right — step *k*'s `to` array is step
*k+1*'s `from`, the same buffer, so a run of N steps holds N+1 buffers and not 2N. A first pass at this
counted only sample geometry, ignored the array buffers entirely, and reported a **1067× overcharge**;
the corrected model is `max(from.count, to.count) × MemoryLayout<VectorElement>.stride` plus the heap
of the elements that differ, and it reproduces both rows.

**`MemoryLayout<VectorElement>.stride` is 576 bytes today.** The flat 512 was a guess at that number,
written in three places — both undo registrars and `VectorCanvas.vacatedInkLimit`'s divisor — and the
type outgrew it. All three read the stride now. PERFORMANCE §11.5's table put the retained figure at
0.30 MB per step at a thousand strokes; the shape of that finding survives and the number does not.

**2026-10-24 source correction, INFERRED payload arithmetic, native qualification pending:** the
measured max-list-stride amortization remains, but stable element IDs were not evidence that their
sample/path buffers shared. Same-ID Move/precision rewrites now compare actual borrowed backing
identities while both snapshots remain retained. One action batches its affected canvases, deduplicates
stored own/rest/placement/ancestor arrays and immutable images, and charges buffers unique to either
side; metadata-only stroke colour edits keep their shared geometry charge at zero. Fill archives are
priced as Data without decoding CGPath. Inline Data/String and storage without a proven identity use
conservative logical bytes, never temporary stack-address sharing. Dictionary payloads use a logical
entry allowance; spare capacity, allocator/object overhead and process RSS are not measured.

Precision bake, Move, keyed restoration, interpolation, recording and eraser callers use the same
accountant; the separate fill rewrite surcharge is removed. Move closures freeze only the actual
before/after lists and used IDs, dropping unused whole-part/lifted/pre-lift captures. These are
conservative per-action retained-payload deltas: unchanged current geometry is excluded, changed
old/new buffers are included, and adjacent actions may charge a rewritten payload again. They are
not a globally unique whole-history allocator bound. Nonnegative cost arithmetic uses the existing
UndoBudget saturation seam; currentCost/extendLast preserve Int.max, and trim recomputes a saturated
sum after removal before deciding what can remain. Tiny scalar and real-history sentinel checks use
three prices, with no giant payload allocation. Tiny pixel/counter/lifetime regressions and
intentional fault recipes are prepared; no new native memory/latency or RSS-saving claim.

### 13.5 Blanked hosts — declined, and this is the measurement that would settle it

§9 item 5 recommends nilling the contents of blanked views. **Not built**, for two reasons and one
missing measurement.

**Every image a blanked host holds is an alias, not a copy.** `StrokeCanvasView`'s displayed picture
*is* `VectorCanvas.cachedImage` — the same object, by identity, which is the whole of what
`render(quality:ifStillAtVersion:)` exists to guarantee — and `bakedImageView.image` and
`fillImageView.image` are `cel.bakedImage` and `cel.fillImage`, owned by the model. So nilling a host's
contents frees **zero** app-side bytes. What it could free is Core Animation's own copy, which §9 item 5
MEASURED at 19 MB for a 2048² image *displayed*, on top of the `UIImage` — ~9.5 MB at the owner's canvas,
and ~95 MB across a ten-layer document at rest.

**Whether a zero-alpha `CALayer.mask` already avoids that has never been measured, and cannot be
measured here.** MEASURED on the simulator: showing an 8 MB image in a view, then masking it, then
nilling its contents, moved `phys_footprint` by **0.0 MB** at every step — the render server is out of
process (`SimRenderServer`), so the simulator cannot see CA's backing at all.

**The cost of building it is not small.** Four writers in `CanvasView.reconcileLayers` set those images
each SwiftUI pass, and `StrokeCanvasView.finishVectorRender` sets a fifth from a background render's
completion, so the host would have to own a wanted-versus-shown split across all five. A missed restore
is a blank layer, on the path that draws every frame. Against an unmeasured benefit that is the wrong
trade, and CLAUDE.md's own rule — a mechanism nobody has measured a need for is the one not to add —
points the same way. **The measurement owed is one device run**: hold a ten-layer document at rest with
the sandwich engaged, read `phys_footprint`, install and remove the blanking masks.

### 13.6 `SaveSnapshot` — the census's memory claim does not survive

Census item 12 says it "renders every content-bearing cel and copies every vector cel on the main
actor, **all live during the write**". The first half is true and the emphasis is not.

MEASURED: rendering and holding **20** raster cels at 2048x1024 — nominal 160 MB — moved
`phys_footprint` by **0.7 MB**, and the same for a fixture painted edge to edge as for one with a single
dab in the corner. Copying **300** vector cels moved it by **0.2 MB**. Both figures are the same fact:
`renderToUIImage()` hands back a `CGImage` sharing the cel's own `CGContext` buffer copy-on-write, and
`VectorCanvas.makeCopy()` shares its `_elements` array the same way. **The snapshot pins bytes the
document already holds; it does not add any.**

What is left is main-actor *time*: **0.6–1.3 ms** for 20 raster cels and **0.18 ms** for 300 vector
cels here, so ~3–7 ms for a 300-cel raster document and ~1 ms for a vector one on this machine, ×5 on
the iPad 9. `SaveProfile.snapshotSeconds` already measures it on the device. That is not a freeze, and
moving a `@MainActor` initialiser that reads published state off the main actor is a real change with a
real tearing surface — so **declined**, and the row in the census is struck rather than carried.

### 13.7 The playback tick

MEASURED, ten seconds of playback at 24 fps, before (the deleted `evictDistantVectorRenderCaches`,
reproduced in the bench so the number stays comparable) and after (a write to `currentFrame`, which is
the whole tick now):

| cels | evictor, per tick, before | whole tick, after |
|---|---|---|
| 12 | 0.005 ms | 0.009 ms |
| 100 | 0.070 ms | 0.017 ms |
| 300 | **0.168 ms** | **0.028 ms** |

At the owner's real document size — 300–1,000 drawn cels — that is 40 ms of main-thread work per ten
seconds of playback on this Mac, and PERFORMANCE §1 puts the iPad 9 at roughly five times it. Not the
headline the census implied, and worth removing anyway because it bought nothing: the scan ran 24 times
a second to discover, almost always, that nothing needed evicting.

### 13.8 What the change is worth at the owner's canvas, stated honestly

**Almost nothing, and that is the correct answer.** Re-taken with `budgetOverrideBytes` set to the iPad
9's 192 MiB: the scrub holds **96 MB in 12 entries** where it held 104 MB in 13 — the entry ceiling is
still what binds at 2048x1024, exactly as designed, so no document of the owner's changes behaviour and
no cel pays a re-render it did not pay before. The 8 MB is the thirteenth entry the old evictor kept
because it ran one playhead tick late.

**The value is at the sizes the owner has told us they use for idea boards.** At 4096² the same twelve
entries are 768 MB and the budget makes them 192; at 16383² they are 12 GB. Those two are arithmetic
over the rule the tests pin, not new measurements — the property the tests assert is that eviction
happens at the *byte* bound and that the bound scales with canvas size, which is what a count cannot do.

## 14. A keyframed transformation layer played at 8 fps because the canvas never read the bake (2026-09-06)

TODO item (53), in the owner's words:

> *"Right now I have a canvas with a lot of strokes. I then put a move transformation layer on top, and
> set it to move via keyframes. When I play the animation, the FPS drops to 8fps. This really shouldnt
> happen because from my recollection, it should automatically bake and store frames in disk. This
> suggests to me that when a move transfomation is keyframed, something needs to get calculated every
> frame instead of just pulling the prebaked frames off of the disk."*

**They were right, in both halves, and the second half is the one no code-reading had found.** Something
was calculated every frame; the prebaked frames were on disk and nothing read them.

### 14.1 The document, which is theirs and not a fixture

`AnimationTest` was copied off the owner's iPad (`devicectl device copy from`, app data container,
`Documents/Projects/AnimationTest.paintproj`) and read rather than guessed at. It is **2048x2048, twelve
frames at 24 fps**, and exactly two layers: a vector layer whose **one cel spans all twelve frames** —
so the ink is a hold and every frame draws the same 63 strokes at brush size 36 — and a `.value` layer
above it in transform mode carrying **two pose keys**, frame 0 resting and frame 11 translated by
(535, −239). No folder, no mask, no blend mode, no effect. That absence is not incidental; it is the
whole defect.

`PaintSoftwareUITests/PlaybackTickBench.swift` reproduces it field for field.

### 14.2 The measurement

MEASURED, **Release**, iPad Pro 13-inch M4 simulator under `simlock`, machine idle, `autoreleasepool`
per iteration:

| what a playback tick does | ms per frame | fps ceiling on that term alone |
|---|---|---|
| **the posed render the canvas was doing** (`CanvasView.updateInterpolationPreviews` → `DerivedCelContent.render(.full)`) | **71.9** | **13.9** |
| reading the same frame back off the bake (`FrameBaker.image(atFrame:)`, warm second lap) | **3.7** | 269 |
| the dirty sweep (`CanvasManager.syncFrameBake`) | 0.08 | — |
| the sandwich halves, off-main on `sandwichQueue` | 6.1 | — |

**19.4x**, and the expensive term was on the **main actor**. A simulator on an M4 is not an A13: the
owner's 8 fps against this machine's 13.9 fps ceiling is the same finding at the device multiplier
PERFORMANCE §1 records, and it is the closest agreement between a report and a bench in this file.

Frame 0 costs **0 ms**, because the pose at the first key is the resting pose and
`LayerPose.mapping(atFrame:)` answers nil for it — which is why the stall starts one frame in and why
nobody looking at a still canvas would see it.

The bake itself was never the problem and is worth stating: twelve frames composited in **1.25 s** cold
(≈105 ms a frame), **zero** deduped — so every frame is genuinely its own picture and its own file — and
the twelve of them occupy **2,775 KB** on disk, because LZ4 over flat anime colour is what RENDER §2.8
said it would be.

**Re-taken independently 2026-09-07 at `9f3fb52`, and the table above holds.** The figures were first
written by the session that built the fix; this file's own rule is that a number nobody has reproduced
is a claim, so they were taken again from scratch in **Release**, on a **freshly created** device, with
the volume at 135 GiB free and no other `xcodebuild` running. Two consecutive runs, and the CPU reading
is quoted beside each because a run on a busy machine is not a measurement (§6):

| ms per frame | run 1 (71.4% idle) | run 2 (**81.0% idle**) | claimed above |
|---|---|---|---|
| the posed render | 67.6 | **72.8** | 71.9 |
| reading the bake, warm lap | 2.84 | **3.31** | 3.7 |
| the dirty sweep | 0.05 | **0.08** | 0.08 |
| the sandwich halves | 5.0 | **6.4** | 6.1 |
| twelve frames cold | 1.23 s | **1.27 s** | *2.4 s — corrected above* |

**The two runs bracket every claimed figure and the second one lands on top of them**, so §14.2's table
is confirmed rather than merely repeated. The store came back at **2,775 KB with zero dedupes on both
runs**, byte-identical to the original — which is what says it is the same fixture and not a similar
one. The ratio the section rests on is **22.0x** on the idler run (72.8 / 3.31) and 23.8x on the other,
against the **19.4x** first recorded: the finding is *stronger* than it was written, never weaker.

The sweep row is quoted at **0.08 ms** in both places it appears. §14.2 said 0.09 and §14.7 said 0.08
of the one measurement, which is the kind of drift that makes a reader wonder which figure is of what;
the re-take reads 0.08 on the idle run and 0.05 on the other, so 0.08 is both measured and the number
already in §14.7.

**The one figure that was wrong is the cold bake, and it was wrong by 2x.** Both re-runs agree tightly
at 1.23 s and 1.27 s against **2.4 s**, which is too close a pair to be noise. INFERRED, and the most
likely explanation rather than a demonstrated one: the original was taken on the night the volume
filled to **zero bytes free** — twelve LZ4 files are the one part of this bench that touches the disk,
and that is exactly the term that doubled while every CPU-bound term stayed put. Treat a bake figure
taken on a full volume as measuring the volume.

**The canvas is 2048x2048, not §1's 2048x1024 baseline**, and that is deliberate: this bench reproduces
the owner's own `AnimationTest` field for field (§14.1) rather than the house baseline, so the figure is
of their document. It is 2x §1's pixels, so a §1-baseline posed render would be nearer **36 ms** —
INFERRED by area, and still 1.5x the 24 fps budget.

### 14.3 Where the time actually went, which is not where the report pointed

The owner's theory named the *symptom* precisely and the cause is one clause away from it.
`CanvasManager.sandwichEngagesOnCanvas` asked only `[RenderNode].needsCompositorOnCanvas`, which is
about blend modes, masks, effects and compositor nodes. **It cannot ask about a pose, by design**:
`renderTreeAndPoses` emits the pose map *alongside* the tree precisely so a pose never reaches the
compositor, where the only available response is to resample (RENDER §2.3, *"crisp lines, not a bitmap
magnify"*).

So this document answered **false**. The canvas stayed on Core Animation's flat row of layer hosts,
`refreshBakedFull` — which lives inside `updateSandwich`'s engaged branch — was never called, and **not
one of the twelve baked frames was ever read**. The pose still appeared, because the one thing on that
path that knows a pose exists is `updateInterpolationPreviews`, whose `.derived` arm rasterizes the
posed ink into the host's own slot. Its memo holds **one key per layer** and a keyframed move mints a
distinct `PosedCelIdentity` at every frame, so it missed on every tick, forever, on every lap.

**The bake was correct, complete, cheap to read, and unread.**

### 14.4 The fix, and what it is not

Two changes, and both are needed — either alone leaves the number where it was.

1. **`sandwichEngagesOnCanvas` gains `hasContainerPoseInForce`.** A posed leaf is the mask clause's
   argument reached through KEYFRAMES §4.4: Core Animation cannot move one sibling by a transformation
   layer above it. Asked **without a frame** (`LayerPose.movesItsContents`) so the canvas cannot swap
   rendering paths as the playhead crosses the first key of a move — the same reason
   `needsCompositorOnCanvas` declines to consult visibility. A transformation layer the artist has added
   and not yet moved still costs the document nothing.
2. **`updateInterpolationPreviews` skips a host that is blanked.** Blanked is exactly *"the composite is
   drawing this layer"*, and at rest the composite is the baked frame. Without this, engaging would only
   *hide* the 71.9 ms — the render would still run, into a host rendering nothing.

**What it is not**: it is not a change to the baker, the key, the store or the ring, none of which were
wrong. And it is not a cheaper posed render — posing 63 strokes into a 2048² buffer costs what it costs,
which is why RENDER §2.2 puts it on a background queue and a disk file rather than on the tick.

### 14.5 The pin, which is a count and not a duration

MEASURED after: **0**. Stepping six frames of the move rasterizes **zero** posed pictures, and so does
three seconds of pressing play — six laps of the twelve-frame loop.

The canvas publishes `derived:<n>` on `canvas.host`'s accessibility label beside the `entries:` latch
that is already there, for that latch's reason applied to a cost instead of a state: the work is over by
the time XCUITest can look, and CLAUDE.md forbids a wall-clock assertion in the fast tier. **A count can
be asserted exactly.** `BakeWiringUITests.testAKeyframedTransformationLayerPutsTheCanvasOnTheBakedFrame`
holds it; MEASURED red at **6 against 0** with the blanked-host guard removed.

**The frame counter is deliberately not the instrument, and this is a trap worth recording.**
`PlaybackClock` derives the playhead from elapsed time and *"a late tick skips rather than stretches"* —
so an app playing at 8 fps still reaches the right frame at the right second and *"Frame 7/12"* looks
perfect the whole way. Every honest instrument for this defect is a count or a millisecond; none of them
is the timeline.

### 14.6 The same defect through a second door, MEASURED and deliberately not fixed

`posedCelContent` derives on `!cel.transformTracks.isEmpty || container != nil`. A **cel's own pose
channel** — KEYFRAMES stage 5's graph-editor band — therefore produces the identical picture by the
identical route, and differs from a transformation layer only in which field the artist put the keys in.

MEASURED, same bench, same canvas, same 63 strokes, only the keys moved from `Layer.transform` to
`Cel.transformTracks`:

| | engages the sandwich | live posed render, per frame | fps ceiling |
|---|---|---|---|
| transformation layer (§4.4 container pose) | **yes**, as of this section | 0 (the composite carries it) | — |
| a cel's own pose channel | **no** | **73.6 ms** | **13.6** |

**Re-taken 2026-09-07 in Release on an idle machine (§14.2's re-take, same two runs): 69.4 and 67.9 ms,
a 14.4–14.7 fps ceiling, and `sandwichEngages=false` on both.** So the figure is ~5 ms better than first
recorded and the conclusion is untouched — this arm still does not engage, still rasterizes a
canvas-sized posed picture on the main actor every tick, and is still about 3x the 24 fps budget. The
engagement flag is the load-bearing half of that row and it was read directly from the bench rather than
inferred.

So this is a live defect with a known one-line fix — widen `hasContainerPoseInForce` to ask
`cel.transformTracks` too — and it is **not** taken in this pass, for a reason rather than for scope.

**What has to be measured first is a drag, not a playback.** A cel channel is what the graph editor
authors, and engaging the compositor changes what the canvas does *while a node is being dragged*: today
it re-renders the posed ink per drag sample (~68–74 ms of main actor, so the gesture itself is already at
~14 fps); engaged, the main thread is free and the canvas shows the previous baked frame until the bake
catches up (**≈105 ms a frame cold**, from §14.2's re-taken 1.25 s for twelve). **Which of those feels better to an
artist is a question about a gesture, and this file has no measurement of it.** The owner's own rulings
lean toward engaging — RENDER §2.13, *"a canvas that shows the previous composite for a split second is
acceptable, provided the main thread never freezes"* — but §2.13 was ruled about pen-up, not about a
tracking drag, and `sandwichEngagesOnCanvas`'s existing `!isScrubbingInterpolation` clause is the
precedent for the opposite answer: *"a gesture tracking a finger, which no prebake can help with"*.

**The unmeasured drag is now the whole of the reason.** This paragraph also gave a second one — that the
graph editor was live work in another worktree (`tmp/kfui`, 2026-09-06) — and that worktree is merged, so
it has expired.

The measurement that settles it: drive a graph-editor node drag on a cel pose channel, with and without
the clause, and compare what the canvas shows against the finger. `derived:<n>` on `canvas.host` and the
existing `waitForSandwich` are both already there to do it with.

### 14.7 Two things that did not turn out to be the problem

**The baker, the key, the store, the ring and the sweep were all correct**, and each was checked rather
than assumed:

- **`FrameBakeKey` does encode the pose**, twice over — `LayerContentVersion.pose` for the raster tiers
  and `PosedCelIdentity.inherited` inside `derived` for the vector ones. Twelve frames of a move bake as
  twelve distinct files with **zero** dedupes. Removing *either* carrier alone leaves the count at 12;
  it took removing **both** to collapse it (to 2), which is belt-and-braces working as designed.
- **The sweep does not dirty anything on a playhead move.** `StructuralStamp` probes frame 0 on purpose
  and `CelStamp` carries no frame, so a second lap of playback marks nothing, composites nothing, and
  costs 0.08 ms a frame.

**And the 8 fps is not the ink density.** The owner's document is 63 strokes at brush size 36 — modest,
and it stalls anyway, because the cost is per *frame* and not per stroke: one canvas-sized rasterize of
whatever is there. A document with ten times the ink would be worse, but a document with a tenth of it
would still miss 24 fps at 2048².

### 14.8 A correctness bug this fix closes by accident, which nobody had reported

**A *raster* layer under a transformation layer did not move on the live canvas at all.** Not slowly —
not at all.

The Core Animation path draws three things per layer and poses none of them: `bakedImageToDisplay` hands
`cel.bakedImage` over verbatim, `host.strokeView.raster` is the tier itself, and no layer host carries a
transform. The one thing on that path that can show a pose is `updateInterpolationPreviews`, and it needs
a `DerivedCelContent` — which `posedCelContent` **refuses** for a cel with no vector tier, deliberately
and by RENDER §2.12's two currencies: *"a raster layer softens under a push-in while the vector layer
beside it stays sharp"*, and the softening happens in `PixelOps.FrozenCel.pose`, **inside the composite**.
The composite was not on screen.

So the move was real in the thumbnail, in the bake and in any export, and invisible on the canvas the
artist draws on. Engaging the compositor is what puts it back, at no extra cost, because the picture had
been baking correctly the whole time.

`BakeWiringLogicTests.testARasterLayerUnderATransformationLayerHasNoDerivationAndTwelveDistinctBakedFrames`
holds both halves; MEASURED red at **1 against 12** with the pose dropped from `FrameBakeKey`, which for a
raster leaf is the only carrier.

**This is the shape to look for after any fix of this kind.** The 8 fps was a *cost* defect and this is a
*correctness* defect, but they are one cause seen twice: a picture that only the compositor can produce,
on a canvas that was not running the compositor.

---

## 15. TODO item (31) — `maxCanvasExtent` is MEASURED on the owner's own iPad (2026-09-07)

The owner reopened item (31): *"the app is crashing on brushstroke input at 16k."* The arithmetic
said what to do — `CanvasManager.maxCanvasExtent` drops from 16383 to **4200**, INFERRED in §15.3 —
and §15.5 then went and **measured it on the owner's iPad**, which moved the answer to **6000** and
showed the arithmetic was pessimistic by a factor this section can now name. Both halves are kept:
§15.1-§15.4 are the derivation as it was written, §15.5 is the run, and **§15.6 is how far off the
derivation was and in which direction**, which is the part that calibrates every future estimate on
this hardware.

The owner delegated the decision (*"I don't know, you take the reigns"*), and a delegated number
needs its working shown more, not less — so the working is all still here, including the parts the
device contradicted.

**The device's own numbers, so nothing here has to assume them** — MEASURED, §9, owner's iPad 9
(`iPad12,1`, A13, 3 GB), 2026-09-02: `physicalMemory` **2939 MiB**; `os_proc_available_memory()` at
rest **1837 MiB** — before any document is even open.

### 15.1 The previous "fixed" claim was real, and about a different allocation

Item (31) previously closed on a MEASURED-looking figure: one screen inch of pen travel at 16383²
held 283.1 MB before `StrokeScratch`'s padded window and 4.42 MB after (§9 item 1). That number is
not wrong, but it was never an answer to *this* crash: it is the **live-drag scratch's own window**,
bounded to the stroke's bounding box since the fix landed, and `git diff` against
`Engine/StrokeScratch.swift` confirms nothing there has moved. The crash TODO item (31) reopens is in
what happens **after** the stroke — the sandwich rebuild that redraws the canvas around it, and the
persistent layer storage the stroke commits into — neither of which `StrokeScratch` touches. Fixing
the window was real and stays fixed; it was never going to fix a different pair of buffers.

Separately, and worth stating rather than leaving implicit: the 283.1 MB *before* figure was MEASURED
on the owner's own device, but the 4.42 MB *after* figure is a simulation validated against it
(reproduces the device's own 8617×8611 window to within 0.3%) — not a second device measurement. That
distinction does not change anything above; it is a different, narrower version of the same lesson
TODO item (31) states about the sandwich figure this section derives from: a number's hardware
matters, and it is worth naming even when the number itself still holds up.

### 15.2 Why `CompositorBudget` never sees the composite that crashes

TODO item (31)'s own arithmetic — one 16383² RGBA buffer is 1.07 GB, the sandwich needs three live at
once, 3.22 GB on a 3 GB device — is confirmed against the source rather than taken on faith:
`CompositorBudget.textureBytes(for:)` is `width × height × 4`, `SandwichRecipe.compositeHalves`
composites `below` and `above` as two independent full-frame requests, and `Compositor.swift`'s own
`drawHandRolled` comment independently describes a canvas-sized blend as "three canvas-sized
allocations for one draw" — the same order of magnitude, reached by a different path in the same
file.

**None of `CompositorBudget`'s protection reaches this composite, for two independent reasons that
each would be sufficient alone:**

1. **A plain document does not even try the GPU.** `[RenderNode].prefersGPUCompositing` is `false`
   for any ungraded document below `gpuLeafThreshold` (4) layers (`RenderTree.swift`;
   `PerfBaselineTests.testTheAutomaticBackendPrefersTheGPUOnlyWhereTheDeviceSaysItWins` pins
   `tree(layers: 1)` and `tree(layers: 3)` both false, `tree(layers: 4)` true) — so the fresh,
   one-layer document the owner's crash report describes composites on `CoreGraphicsCompositor` by
   design, never asking Metal at all.
2. **Even a document that prefers the GPU falls back to the same unguarded path.** At any canvas
   size where the sandwich's textures exceed `CompositorBudget.textureBudgetBytes` (183.7 MiB on this
   exact device — `physicalMemory / 16`, clamped, and MEASURED to match exactly), `MetalCompositor`
   refuses the walk and, per `SandwichRecipe`'s own doc comment, *"a grading document over the budget
   composited both halves on the CPU reference, for the duration of every stroke."* 16383² blows that
   183.7 MiB budget by roughly 17×, so this fallback is not an edge case at that size — it is what
   always happens.

Either way, the composite that actually runs is `CoreGraphicsCompositor`, and
`CompositorBudget.hasHeadroom` — the one check that would decline an over-budget composite instead of
crashing — has exactly **two call sites**, `MetalCompositor.swift` and `MetalFillEngine.swift`.
Neither is on this path. BUGS.md's still-open memory-allocation audit already named this gap directly
(item 1: *"`FrameRecipe.resolveSources` holds one canvas-sized image per visible leaf, all at once,
with no budget... the site survives on the two callers that legitimately want one request over every
leaf: the sandwich halves"*), and named a fourth full-canvas allocation this section's arithmetic
uses (item 2, below).

**What the stroke path allocates at full size, concretely — the brief's own question, answered by
reading the three files it named:**

- `Engine/StrokeScratch.swift` — **not full-size any more.** The live-drag window is bounded to the
  stroke's own bounding box plus a geometric growth margin (§9 item 1); this is the fix that already
  landed and it is not what crashes.
- `Engine/RasterLayerTexture.swift` — **full-size, and unavoidably so.** `ensureContext()` (line 767)
  opens `CGContext(data: nil, width: pixelWidth, height: pixelHeight, ...)` — a canvas-sized bitmap —
  the first time a cel is touched, and stays open for the cel's life. It is lazily *committed* (§9
  item 8: untouched pages are never faulted in, which is why one dab costs 0.9 ms at every size), but
  `renderToUIImage()`'s `makeImage()` — called whenever the sandwich needs this layer's picture, i.e.
  on every stroke — reads every pixel and mints a second, fully-resident canvas-sized `CGImage`. This
  is BUGS.md's memory-audit item 2, still open: *"committing one still opens the cel's canvas-sized
  CGContext... which is the artwork's own storage and is as unbudgeted as everything else here."*
- `Engine/StripedComposite.swift` — **not on this path at all, which is itself the finding.** Its own
  comment names the gap directly: *"roughly a gigabyte at 16383²... is the separate '16383² cannot be
  composited at all' problem, not this one."* RENDER.md §3.8's striping protects the bake, the
  thumbnail and the eyedropper; `SandwichRecipe.compositeHalves` composites the live mid-stroke halves
  **whole**, specifically because RENDER §2.12 deleted the old shrink-to-fit knob and never gave the
  live sandwich a strip plan of its own (§3.4's note: *"these two were left composing the frame
  whole... on exactly the documents §3.8 exists to serve"*).
- `Engine/Compositor.swift` — the sandwich's three canvas-sized buffers themselves (§15.2 above), plus
  `CompositorBudget`, whose protection this whole section explains does not reach the path that runs.

### 15.3 The arithmetic

| step | running total (raw bytes, one canvas-sized RGBA buffer = `4·S²`) |
|---|---|
| the sandwich's own three buffers — TODO item (31)'s figure, confirmed above | `3 · 4 · S²` |
| **+1**: `RasterLayerTexture.ensureContext`'s canvas-sized `CGContext`/`CGImage` pair for the layer actually being drawn on (§15.2, BUGS.md item 2) | `4 · 4 · S²` |
| **×2**: `CompositorBudget.hasHeadroom`'s own documented multiplier — *"the textures are not the whole cost of the frame they belong to... [it] reads a canvas-sized image back out of it, hands that to the view layer, and Core Animation copies it again — none of which is freed before the next composite starts"* — applied by analogy, because the path that actually executes this composite (§15.2) has no budget of its own to read that multiplier from | `4 · 4 · S² · 2` |

Set that against a **budget**, not the whole 1837 MiB: half of the MEASURED at-rest headroom, reserved
for whatever is already resident by the time a real stroke happens — the document's own layer content,
undo history, UIKit — since 1837 MiB was measured with **nothing open at all**. Solve `8·4·S² ≤
0.5 × 1837 MiB` for `S`:

| | assumption added | budget | max extent |
|---|---|---|---|
| A | 3 buffers (TODO's own sandwich figure), ×1, full at-rest headroom | 1837.0 MiB | 12670 px |
| B | + `CompositorBudget`'s own ×2 realism factor | 1837.0 MiB | 8959 px |
| C | + the 4th buffer (`RasterLayerTexture.ensureContext`, BUGS item 2) | 1837.0 MiB | 7759 px |
| **D** | **+ half the headroom reserved for what's already resident — CHOSEN BASIS** | **918.5 MiB** | **5486 px** |
| E | + reserving three quarters instead of half (extra conservative) | 459.2 MiB | 3879 px |

**Chosen at the time: `maxCanvasExtent = 4200`, not the rounder 4096. Superseded by §15.5's
measurement, which raised it to 6000; kept here because the reasoning below is what §15.6 grades.** 4200 sits comfortably inside row D — the
scenario this section argues is the right one for the bug being fixed, a **fresh document's first
stroke**, which is exactly the owner's report and exactly BUGS.md's crash scene — spending 538 MiB of
the 918.5 MiB row D allows and leaving the other 41%. It is below row C outright, so the choice does
not depend on the margin-reservation judgement call at all, only on the two buffer counts and the
realism factor, both read from this codebase's own source rather than assumed.

**Not 4096, and this is worth recording rather than quietly correcting.** 4096 was this section's
first answer — same derivation, same row, same margin — and
`CanvasGeometryLogicTests.testMaxCanvasExtentIsTheOnlySpellingOfItsOwnValueInAppSource` caught it: ten
literal occurrences of "4096" in app source, not one. Nine of them are unrelated — `resizeUndoCostBytes`
(`CanvasManager+Document.swift`, and the same flat undo charge in `CanvasManager+Undo.swift` and
`CanvasManager+Interpolation.swift`), `TextLayout.maximumWarpTexels` and
`.maximumWarpDestinationTexels`, `PixelOps.maximumFloatingWarpTexels`, `TextOverlayView.maximumGlyphTexels`,
`DabRandom.quantum` and `BrushModulation.outputStride` — because **4096 is this codebase's own ordinary
texture-size ceiling**, chosen independently by several unrelated subsystems for the unrelated reason
that it is a texture dimension virtually every GPU supports. Picking it for the canvas bound too would
make the "exactly one spelling" invariant untestable — not wrong, *untestable*, since a real future
collision (a reader that should say `CanvasManager.maxCanvasExtent` and instead spells `4096`) would be
indistinguishable from these nine legitimate ones. 4200 was checked against the same scan (both the
literal grep and the test's own regex) before being adopted: zero collisions.

**Where this derivation is honestly weaker: row E.** A document that already carries several layers
and a long undo history before the crash-triggering stroke would have less than half its at-rest
headroom free, and 4200 does not clear row E's tighter 3879 px floor. This section's position is that
row D is the right scenario for *this* bug (a blank canvas, one brushstroke) rather than that row E
never applies — see the open checkbox below, which asks the device check to cover both.

> **The device refuted this paragraph, 2026-09-07.** §15.5 measured both cases, and the *worked*
> document is not the weaker one: it costs more at small extents and the two converge by 11000, so
> the binding boundary belongs to the fresh single-layer document after all. Row E was aimed at a
> hazard that is real at 4200 and gone by 10000.

**An independent cross-check on the margin itself, from a different accounting.** BUGS.md's
memory-allocation audit — a census of this app's *declared budgets and caches*, not of one composite
— separately estimates that *"the five declared budgets sum to 656 MiB at 2048x1024... add the
undeclared ones... and one live rebuild reaches 850-950 MiB before a single cel of the document."*
That is a different method (fixed per-document overhead, roughly independent of canvas extent) aimed
at a related question, and it should not be read as measuring the same thing this section's `S`-shaped
curve does. But it lands within a few percent of row D's own reserved margin (918.5 MiB) at the
owner's *actual* canvas size — which is some independent reason to trust that reserving half of the
at-rest headroom for "everything else" is in the right neighbourhood, rather than a round number
picked for convenience.

### 15.4 What this costs the owner: nothing measurable

The owner's own working canvas is 2048×1024 (§1) — 2,097,152 px against 6000²'s 36,000,000, a **17×**
headroom in pixel count, or roughly 3–6× per dimension depending how the aspect is read. Nothing they
have described doing is within an order of magnitude of this cap, which is the same shape of argument
TODO item (31) itself makes (*"the owner works at 2048x1024... three orders of magnitude below the
cap, so nothing they do is affected by a lower ceiling"*) — three orders of magnitude against the
retired 16383, and still more than one against the measured 6000. The bound moving 4200 → 6000 in
§15.5 costs the owner nothing either; it is the same argument with more room in it.

### 15.5 The device measurement — MEASURED, and it moves the number to 6000

**MEASURED on the owner's own iPad — iPad (9th generation), `iPad12,1`, A13, 3 GB, iOS 26.5.2 —
2026-09-07, Release, over nineteen labelled app launches.** Driven by XCUITest against the device
(`-destination 'platform=iOS,id=E3B83820-…'`, `-parallel-testing-enabled NO`), with the cap raised
locally so the picker would offer the sizes at all. Each launch created a document at one extent,
drew **one canvas-crossing stroke** as a real drag on `canvas.host`, and was watched for a further
30 s; the pass/fail is whether `XCUIApplication.state` was still `.runningForeground` afterwards.

Memory came from inside the app, because a jetsam kill is a `SIGKILL` and the killing process cannot
report its own last number: a 250 ms sampler wrote `phys_footprint` and `os_proc_available_memory()`
to a JSONL file in the app container and `fsync`ed every line, so the sample before each death
survived it. The file was pulled off the device with `devicectl … copy from`.

**The device's ceiling is 1850 MiB, and that is the run's firmest number.** `phys_footprint +
os_proc_available_memory()` summed to **1850 MiB in every sample of every launch, at every canvas
size** — 5,006 samples. §9's 1837 MiB is the same ceiling measured *at rest*; the extra 13 MiB is
what the process had already spent by the time that reading was taken.

**Condition A — a fresh single-layer document, one canvas-crossing stroke.** Peak `phys_footprint`,
and the least `os_proc_available_memory()` reached:

| extent | peak footprint | least available | % of the 1850 MiB ceiling | survived |
|---|---|---|---|---|
| 4200 | 195.7 MiB | 1654.3 MiB | 10.6% | yes |
| 5486 | 280.2 MiB | 1569.8 MiB | 15.1% | yes |
| 6500 | 546.9 MiB | 1303.1 MiB | 29.6% | yes |
| 8000 | 883.7 MiB | 966.3 MiB | 47.8% | yes |
| 9000 | 1111.1 MiB | 738.9 MiB | 60.1% | yes |
| 10000 | 1346.2 MiB | 503.8 MiB | 72.8% | yes |
| 11000 | 1497.9 MiB | 352.1 MiB | 81.0% | yes |
| **12000** | **1768.3 MiB** | **81.7 MiB** | **95.6%** | **yes — by 82 MiB** |
| **13000** | 1792.0 MiB | 58.0 MiB | — | **no** |
| 16383 | 1767.9 MiB | 82.1 MiB | — | **no** |

**Condition B — four layers, each inked, undo history behind them, then the same stroke.**

| extent | peak footprint | least available | % of ceiling | survived |
|---|---|---|---|---|
| 3879 | 512.6 MiB | 1337.4 MiB | 27.7% | yes |
| 4200 | 572.7 MiB | 1277.3 MiB | 31.0% | yes |
| 5486 | 617.0 MiB | 1233.0 MiB | 33.4% | yes |
| 6500 | 856.7 MiB | 993.3 MiB | 46.3% | yes |
| 8000 | 1119.7 MiB | 730.3 MiB | 60.5% | yes |
| 9000 | 1141.7 MiB | 708.3 MiB | 61.7% | yes |
| 10000 | 1429.7 MiB | 420.3 MiB | 77.3% | yes |
| 11000 | 1547.8 MiB | 302.2 MiB | 83.7% | yes |

**The boundary is Condition A's, between 12000 and 13000 — and that is the first surprise.** §15.3
argued row E was where the derivation was weakest, on the grounds that a worked document has less
headroom free. The device says the opposite at the sizes that matter: B is dearer than A at small
extents (573 MiB against 196 at 4200, 2.9x) and the two **converge** by 11000 (1548 against 1498,
1.03x). The extra layers cost a roughly fixed transient — B's peak lands during the *third layer's*
inking at the small sizes, not during the canvas-crossing stroke — and the stroke's own S² cost
overtakes it. So the fresh document, which is also the shape the owner's crash report describes, is
the binding case.

**The owner's report is reproduced exactly, and the mechanism is confirmed against §15.2's reading
of the source.** At 16383 the footprint sits at ~230-280 MiB right through the gesture — the
`StrokeScratch` window doing its job, §15.1 — and then **explodes 6.6 s after the finger lifts**:
667 → 1236 → 1351 → 1397 → 1548 → 1658 → 1695 → 1768 MiB, and `SIGKILL` with 82 MiB left. The dabs
are cheap and the **commit** is what kills it, which is `RasterLayerTexture.ensureContext`'s
canvas-sized `CGContext` plus `renderToUIImage()`'s fully-resident `CGImage` readback — BUGS.md's
memory-audit item 2, predicted from the source in §15.2 and now watched happening.

**Chosen: `maxCanvasExtent = 6000`.** The rule, in one sentence: *the largest round extent whose
MEASURED worked-document peak stays under 40% of the device's own 1850 MiB ceiling.* At 6000 that
peak interpolates to **733 MiB, 39.6%**; at 6500 it is **857 MiB, 46.3%**. 6000 is also under half of
12000, the largest extent that survived at all.

**The margin is not arbitrary — it is exactly the part of the app the run did not exercise.** Every
document measured above was plain: no blend mode, no adjustment layer, no mask, no folder. A graded
frame adds the sandwich, which `SandwichRecipe.compositeHalves` composites as two full-frame requests
over one shared resolve — three canvas-sized buffers — at `CompositorBudget.hasHeadroom`'s own x2 for
the readback and the Core Animation copy. That is `3 · 2 · 4 · S²`: **824 MiB at 6000**, and
733 + 824 = **1557 MiB**, which fits the 1850 ceiling with 293 MiB to spare. The same sum at 6500 is
**1824 against 1850** — it fits, by 26 MiB, which is a boundary and not a margin. That is the whole
of why the cap is 6000 rather than 6500.
`CanvasGeometryLogicTests.testTheChosenCapFitsTheMeasuredDeviceCeilingWithAnUnmeasuredSandwichOnTop`
holds all of it as assertions, so this table and that test cannot drift apart.

**6000 was put through the collision scan before being adopted** — the one that caught 4096 at ten
occurrences — and it appears **zero** times in app source.

**What this run does not establish, stated plainly.** One launch per size on one device is a data
point, not a guarantee; no document here engaged a blend mode or an adjustment layer, so the
sandwich figure above is arithmetic rather than measurement; each document took one stroke, where a
real session accumulates; and the iPad was otherwise idle with the app freshly launched, so 1850 MiB
is the *best* case for available memory rather than the typical one. Every one of those points the
same way — toward the cap being conservative — which is why the margin is where it is.

### 15.6 How far the arithmetic was off, and in which direction

This is the part worth keeping, because it prices every future estimate on this hardware.

§15.3 predicted `8 · 4 · S²` — four canvas-sized buffers at a x2 realism factor. At 4200 that is
**538 MiB**. The device says:

| | predicted | measured | ratio |
|---|---|---|---|
| fresh single-layer document at 4200 | 538 MiB | **196 MiB** | **2.7x too pessimistic** |
| worked four-layer document at 4200 | 538 MiB | **573 MiB** | **within 6%** |

**So the four-buffer count and `CompositorBudget`'s x2 are close to right for a document with layers
and history, and much too pessimistic for a bare one.** Neither figure is the thing that made 4200
too small, though. That was **row D's extra halving of the budget** — reserving half of 1837 MiB for
"whatever is already resident" — stacked on top of a cost model that was already conservative. The
device shows the two are the *same* allowance counted twice: the resident cost of layers and history
*is* the difference between the 196 MiB row and the 573 MiB row, and the x2 factor had already paid
for it.

**The single transferable lesson: do not reserve a margin for a cost your model has already
charged.** Row D's halving looked like prudence and was double-counting; it cost a factor of two in
extent, four in area. Sensitivity row C — 7759 px, the same four buffers and x2 against the *full*
at-rest headroom, with no second reservation — is the row that came closest to the truth for the
worked case, and it was rejected in favour of a row that was wrong for a reason the arithmetic could
not see.

**And the prediction that was right: 16383 dies, immediately and for the stated reason.** §15.2
named the mechanism from the source before any of this was run, and the device confirmed it down to
which side of the pen lift it happens on.

## 16. Playing an ordinary document at ~5 fps, and the crash after it (2026-09-09)

The owner, 2026-09-08, on `Test1` — **two frames, a few layers, 4096², on repeat, fully baked**, on
their iPad 9:

> *"What I got was it considerably lagging, making the main thread stutter like wild, getting worse
> as time went on, and eventually **crashing the app** after a few seconds... I was noticing that when
> it is doing the frame switching, **some layers would render but not others** due to how laggy it
> was, which is very weird as every layer should all be prebaked."*

And the requirement, which is the acceptance criterion:

> *"The iPad MUST be capable of playback at 24FPS regardless of what is on the canvas (amount of
> strokes, amount of compositing, amount of images, etc). The only time complexity for playback I can
> see should be canvas size, as larger canvases require higher bitrate to be read from the disk."*

**MEASURED from their own `ActionRecorder` trace** (`recording-20260908-183822.jsonl`, header
`canvasW/H 4096`, project `Test1`): 26 `currentFrame` flips between t=0.84 and t=5.91, intervals
**0.12–0.38 s, median 0.21, mean 0.203** — **4.9 fps against a 24 fps target of 0.0417 s**. The file
stops at 5.91 with no further line; that is the crash.

### 16.1 Three costs a frame flip was paying, and none of them was the bake

**The canvas never engaged the compositor, so it never read the baked frames.**
`CanvasManager.sandwichEngagesOnCanvas` asked `[RenderNode].needsCompositorOnCanvas` — blend mode,
mask, mix op, effect, own buffer — plus §14's `hasContainerPoseInForce`. `Test1` is a plain stack of
Normal-mode layers with no transformation layer, so it answered **false** and the canvas stayed on
Core Animation's flat row of hosts. RENDER.md §3.7 predicted this sentence in advance: *"this file's
promise that playback comes off disk is only as wide as that predicate"*.

**On the flat row a frame flip costs one canvas-sized vector render per layer, and that working set
does not fit the memo that holds it.** `VectorRenderCache.budgetBytes` is
`CompositorBudget.textureBudgetBytes`, `physicalMemory / 16` — **183.7 MB** on a 3 GB iPad 9 (RENDER
§0; the `3 << 30` arithmetic reads 192). One 4096² render is **67.1 MB**. So the memo holds **two**
where the document needs **six**, every flip evicts what the next flip is about to ask for, and it
never converges. That is the whole of *"getting worse as time went on"* and of *"some layers would
render but not others"* — the re-renders land asynchronously on a serial queue
(`StrokeCanvasView.renderQueue`), so at any instant some hosts have the new picture and the evicted
ones have last frame's.

**And blanking a host did not stop it rendering.** Even where the compositor *was* engaged,
`reconcileLayers` hands each host its new cel per flip and `refreshDisplay` rasterized it into a view
a zero-alpha `CALayer.mask` throws away. §14 closed exactly this for the *derived* preview slot
(`updateInterpolationPreviews` skips a blanked host) and left the *committed* slot open, which is the
slot every ordinary document uses.

**A third cost, filed in §5 and never priced: the mid-stroke pair.** `SandwichKey` carries every
layer's content version, so every flip moves it and `startSandwichRebuild` queued **two canvas-sized
composites per tick** for images nothing on screen displays — the `.rest` presentation shows
`sandwichFull` alone, and the one state that reads `sandwichHalves` is entered from `onStrokeBegan`,
whose touch stops playback before the first dab (`canvasInteractionBegan`: at once for a pencil, after a
sub-100 ms watch for a finger).

### 16.2 The measurement — `PlaybackBudgetBench`, Release, idle machine

Three plain vector layers, two frames, one cel per layer per frame, 12 strokes a cel; 240 flips
(ten seconds at 24 fps) per row; `CompositorBudget.budgetOverrideBytes` pinned to the iPad 9's
budget. **Without that seam none of this reproduces on a Mac**: `textureBudgetBytes` reads the host's
`physicalMemory`, comes out at the 768 MiB cap, and the flat row converges after two laps. That is
why it shipped, and it is also why the first version of the XCUITest passed with the fix deleted.

| canvas | one render | entries the memo holds | flat row, a flip | flat row | baked read, a flip | baked read |
|---|---|---|---|---|---|---|
| 2048x1024 | 8 MB | 24 | **0.4 ms** | 2508 fps | **0.1 ms** | 7372 fps |
| 4096² (`Test1`) | 64 MB | 3 | **115.9 ms** | **8.6 fps** | **9.8 ms** | **101.5 fps** |
| 6000² (`maxCanvasExtent`) | 137 MB | 1 | **183.7 ms** | **5.4 fps** | **20.0 ms** | **49.9 fps** |

**The layer term is visible in the middle column and absent from the last one**, which is the
owner's requirement stated as a measurement. Canvas-sized rasterizations per flip: **0.03** at
2048x1024 (six in total — it converges, which is why the owner never saw this at the size they draw
at), **3.00** at 4096² and **3.00** at 6000², for all 240 flips, forever. Off the bake it is **0** at
every size.

**The crash has a number, and it is a counted one.** `phys_footprint` is useless here and this is the
third time this file has recorded that: §13.5 and §13.6 measured a displayed image and twenty raster
cels moving it by ~0, because the simulator's render server is out of process — and the flat row at
4096² held 192 MB of memo against a reported footprint delta of **+1 MB**. Counting what the app
allocated instead:

| canvas | live canvas-sized bitmaps, flat row | allocation churn | live, baked read |
|---|---|---|---|
| 2048x1024 | 72 MB (48 memo + 24 held by hosts) | — (converged) | 24 MB |
| 4096² | **384 MB** (192 memo + 192 hosts) | **1,657 MB/s** | 128 MB |
| 6000² | **549 MB** (137 memo + 412 hosts) | **2,243 MB/s** | 137 MB |

On a device with roughly 1.4 GB before jetsam, holding 384–549 MB of canvas-sized bitmaps while
minting and freeing 1.6–2.2 GB a second of them — with the document's own tiers, the undo history and
UIKit wanting the rest — is a jetsam kill, not a leak. **There is no per-flip growth**: the flat row's
live bytes are a plateau, set by the memo's budget plus one held picture per host, and the counts do
not climb across 240 flips. See 16.3 for the accounting bug inside that plateau.

### 16.3 The eviction frees nothing while the host is still displaying it

**`VectorRenderCache` is a budget over the canvases' memos, and the layer host holds a second
reference to the same image.** `dropCachedImage()` clears `VectorCanvas.cachedImage`; the `UIImage` in
`StrokeCanvasView`'s base slot keeps the pixels alive. So evicting a *displayed* render frees **zero
bytes and guarantees a re-render** — which is exactly the 4096² row above: 192 MB of memo against
192 MB the hosts are holding, i.e. the budget is enforcing a ceiling on half of the thing it is
budgeting. It is not a leak (the total is bounded and flat) and it is not fixed here, because the
right answer is probably that a render on screen is not an eviction candidate, and that is a change to
the eviction policy rather than to playback.

### 16.4 The fix, and why it is three changes rather than one

1. **`sandwichEngagesOnCanvas` gains `|| isPlaying`.** The two clauses before it are about pictures
   Core Animation *cannot draw*; this one is about a cost it cannot *afford*. Asked of playback rather
   than of the arithmetic (`layers × canvasBytes > budget`) deliberately: the flat row is right at rest
   at any size, because a render is made once and kept by the view showing it, and only a **frame flip**
   makes the working set larger than the memo. A predicate on the arithmetic would also swap the canvas
   between two rendering paths as the artist added a layer.
2. **A blanked host asks for no rasterize** — `DeferredVectorRender.Step.blankedByTheComposite`, with
   `LayerHostView.setBlanked` pushing the state down and asking for the repaint on the un-blanking
   edge. Extended to `isHidden` in the same seam, which is TODO (58): a hidden layer paid the same
   canvas-sized render on every frame step, MEASURED at **63 renders across twelve steps** of a
   three-layer document with every layer hidden.
3. **No mid-stroke pre-warm while playing** — MEASURED at **50 rebuilds**, i.e. 100 canvas-sized
   composites, across four seconds of playback before the guard.

**A bake miss cannot freeze an unbaked scene**, which is the objection to (1) and it is answered by
code that was already there: `updateSandwich`'s trap 1 returns *before* blanking any host while
`sandwichFull` is nil, so a document with no bake on disk plays on the flat row exactly as it does
today and the composite takes over on the pass the first frame lands. Past that, a frame the baker has
not reached shows the frame before it — RENDER.md §2.10, an owner ruling.

### 16.5 What this does not fix, with numbers

**Scrubbing and stepping are covered since 2026-11-18**: a frame step is a flip until the playhead
has been still for 0.5 s (`CanvasManager.framesAreFlipping`), so it shows the bake and hands no host a
cel; and the bake reaches the screen through window-sized surfaces (`BakedFrameWindow`) instead of a
canvas-sized bitmap per frame — MEASURED on the iPad 9 simulator at the owner's 5000² × 5 layers,
12 s of playback handed the render server 10,586 MiB before and 25 MiB after
(`PlaybackSurfaceUITests`).

**At 4096² and above the decoded-frame ring cannot hold the frames playback is about to ask for, so
the tick decodes.** `CanvasManager.frameRingByteBudget` is 96 MB; one decoded 4096² frame is 67 MB
(the ring holds **one**) and one 6000² frame is 137 MB (it holds **none**). RENDER.md §3.5 says *"play
never decodes on the display thread: the scheduler decodes ahead into the ring and the tick reads from
it"*, and above 2048x1024 that promise is void. The measured 9.8 ms and 20.0 ms a flip above are
therefore decodes, not ring reads. They clear 24 fps on this Mac with 4.2x and 2.1x headroom; **on the
owner's device the 4096² figure is covered by RENDER §3.5's own device measurement (9.9–24.6 ms a
frame at 4096², so 1.7x headroom at worst), and the 6000² one is INFERRED at ~2.1x that and would
miss** — which is the one place the requirement may still not be met, at the largest canvas the app
allows. Raising the ring budget is the obvious lever and is a memory decision on a 3 GB device, so it
is named here rather than taken.

---

## 17. The onion skin was the third renderer and nobody had ever timed it (2026-09-09)

**Everything below is MEASURED on the owner's own iPad 9 (`iPad12,1`, A13, 3 GB), iOS 26.5.2,
Release, by `PlaybackProbe` — a launch argument that seeds a document, waits for the bake, drives the
real path, writes a JSON report into the app container and exits.** No test runner is attached, so
SwiftUI is in the state it is in on the artist's own device. Nothing in this section is a simulator
figure and nothing in it is inferred from one.

### 17.1 Why three Mac-measured wins delivered nothing, which is the finding that matters most

Three consecutive passes measured large improvements on this Mac and the owner felt none of them:
the lock narrowing (undo 25.6 → 1.7 ms at 6000², §11.11b), the reduced thumbnail (34.1 → 1.08 ms,
§11.11c) and the `isPlaying` engagement clause (115.9 → 9.8 ms a flip at 4096², §16.2). Their own
trace before and after the third was **4.9 fps and 5.0 fps**.

**All three benches call an engine function; none of them runs a SwiftUI pass.** `PlaybackBudgetBench`
asks `FrameBaker.image(atFrame:)` in a loop, `ThumbnailRenderBench` asks `celThumbnailImage`,
`UndoContentionBench` asks `manager.undo()`. Every one of those numbers was true. The per-flip cost on
the device lived in `CanvasView.updateUIView` — in a function **none of the three benches called** —
and no amount of care inside them could have found it. §16.2's own table says as much without noticing:
it reports "baked read, a flip" and calls it "a flip".

So the correction is not "the simulator is faster than the device", which this file already knew and
calibrates at ~1.3x (§1). It is that **a bench measuring the component cannot discover a cost in the
composition**, and that the composition here is a UIKit/SwiftUI pass which no headless harness enters.
`PlaybackProbe` exists to close that: it drives `togglePlayback()` on a real editor and reports what
the *main thread* spent, split by phase, with an `unattributed` remainder that is named rather than
implied.

**The instrument that made the diagnosis possible is not the span list, it is the runloop pair.**
`PlaybackTrace` installs a `kCFRunLoopAfterWaiting` observer and two `kCFRunLoopBeforeWaiting`
observers bracketing Core Animation's own commit at order 2,000,000, so *main-thread busy* is measured
whether or not the code doing it was instrumented. That is what turned "which of our four candidates
is it" into "76 of the 83 ms a flip is inside `updateUIView`, and here is the row". It also **refuted
the leading hypothesis for free**: `caCommit` is **0.00 ms mean across 349 commits at 4096²**, so Core
Animation's upload of a 64 MB baked frame — the obvious suspect for a cost the Mac would not have —
is not the cost and never was.

### 17.2 What a frame flip actually cost, on the device, before this pass

Three plain vector layers, two frames, one distinct stroke per cel, ten seconds of playback. Every
row is milliseconds **on the main thread**, per `updateUIView` pass:

| canvas | fps | `updateUIView` | `onionComposite` | `onionClip` | `bakeRead` | ring hits/misses | `caCommit` |
|---|---|---|---|---|---|---|---|
| 512²–3072² | **24.0** | — | — | — | ~0.0 | 250/**0** | 0.00 |
| 3584² | 18.0 | 63.8 | 41.1 | 5.4 | 16.1 | 1/**128** | 0.00 |
| 4096² | 16.0 | 76.6 | 52.7 | 7.3 | 22.8 | 0/**83** | 0.00 |

**Two costs, and the bake is neither of them.**

**The onion skin re-composites on the main thread on every frame flip.** `updateOnionSkin` ran inside
`updateUIView` and did all of its pixel work there: `OnionSkinFrame.composite` is a skin-sized
`UIGraphicsImageRenderer` plus one draw per ghost, and the Behind placement's `OnionSkinClip.mask` is
two more skin-sized draws. `isOnionSkinEnabled` defaults to **true** and is not persisted, so every
launch has it on. At 2048² that is **13.5 ms of a 41.7 ms budget on a document that meets 24 fps**;
at 4096² it is 52.7 and nothing else matters.

**The decoded ring held one frame where a flip needs two.** `CanvasManager.frameRingByteBudget` was a
fixed 96 MiB. One 4096² decoded frame is 67.1 MB, so two do not fit — and a ring that holds one
serves a two-frame loop **not at all**: the tick misses, decodes on the display thread, inserts, and
evicts the frame `fillRingAhead` had just placed. MEASURED **0 hits against 83 misses**, with one
`storeDecode` on the main thread *and* one off it per flip. RENDER.md §3.5's *"play never decodes on
the display thread"* was void, exactly as §16.5 predicted, and the cliff is where the arithmetic says
it is: two 3072² frames are 75.5 MB and fit; two 3584² frames are 102.8 MB and do not, and that is
the row where the fps falls off.

### 17.3 The two spikes after pen-up, named

The owner: *"I see the ms per frame flicker **twice** after I lift the brush."*

`PlaybackTrace` reports every main-thread stall over 10 ms with its offset from the operation. Across
twelve operations at 2048² — four stroke commits, four undo presses, four redos — the pattern is
identical every time and there are exactly two:

```
commit2   busy=125.1 ms   bursts: [402 ms +43 ms]  [1226 ms +80 ms]
undo1     busy=102.8 ms   bursts: [402 ms +42 ms]  [1235 ms +58 ms]
```

**The 402 ms one is the debounced cel thumbnail** — `CanvasManager.init` debounces
`thumbnailRegenSubject` by exactly 400 ms — plus the SwiftUI pass it raises, which runs
`updateOnionSkin` a **second** time. **The other is the operation's own pass.** Its offset is a probe
artefact and was checked rather than assumed: re-run with the settle time moved from 1200 ms to
2500 ms, it moved to ~2600, while the 402 ms burst stayed at **401–402 ms in every one of the twelve
rows on both runs**. So one burst is anchored to the operation and one to the debounce, which is the
two the owner sees.

**What is in them is the same function twice.** `OnionSkinInkRequest`'s render — the current layer's
own ink, reduced to skin resolution, which the Behind placement subtracts from the ghost — is the
largest main-thread term in both, and it misses its memo **by construction** on every edit, because
the artist's own layer is exactly the thing an edit changes:

| per edit, on the main thread | 2048² | 4096² |
|---|---|---|
| the ink render (`onionInk`), mean, **twice per operation** | **21.5 ms** | **35.8 ms** |
| its worst case | 68.4 ms | **110.6 ms** |
| `updateOnionSkin` whole (`onionSkin`), mean | 24.9 ms | 52.0 ms |
| the thumbnail flush | 22.9 ms | 8.0 ms |
| **`CanvasManager.undo()` itself (`undoPress`)** | **1.26 ms** | **0.71 ms** |

**The undo press is not slow, and that is the answer to *"undoing is still very sluggish"*.**
§11.11b's lock narrowing was real and it holds: the press is 0.7–1.3 ms. What the owner feels after an
undo is the *same two bursts a stroke produces*, for the same reason — the layer's ink changed, so the
ghost's clip has to be re-cut and the thumbnail re-made. **One cause, three symptoms**, which is the
owner's own framing and it is correct.

### 17.4 The fix: the last renderer that was exempt from RENDER §2.2 stops being exempt

RENDER.md §2.2 rules that the main thread never composites. This app has four renderers and three
obeyed it — `FrameBaker` on its `workQueue`, the sandwich halves on `sandwichQueue`, the vector base on
`StrokeCanvasView.renderQueue`. The onion skin had no queue at all.

It has one now (`CanvasView.Coordinator.onionQueue`, serial, `.userInitiated`), and the cut is the same
one `startSandwichRebuild` makes: the main thread derives an `OnionSkinRenderKey` — which ghosts, at
what size, under which mask, and `OnionSkinRasterCache.Key` for the ink it will subtract — and the queue
produces the two images. `finishOnionRebuild` installs both or neither and only if the key still stands,
and a request that arrived mid-rebuild is retried rather than dropped.

Two things fell out of it and both are in the code rather than here. `CanvasManager
.onionSkinInkToSubtract` split into `onionSkinInkRequest(at:)` (which cel, resolved on the main actor,
no pixels) and `OnionSkinInkRequest.render()` (the pixels, anywhere) — the one-call spelling is kept
because it is what the clip's own tests drive. And the retry is gated on a *declined* flag rather than
re-derived unconditionally, because `InterpolationReferenceOnionSkinSource` mints a fresh `UIImage`
per call by design, so an unconditional re-derive there rebuilds forever off a queue nobody is waiting
on.

**And `frameRingByteBudget` became a function of the frame** — two frames, floored at the old 96 MiB
and **ceilinged at `CompositorBudget.textureBudgetBytes`**, above which the ring is switched off
outright. The ceiling is MEASURED, not cautious: two 6000² frames are 288 MB, and asking for that on
this iPad killed the app with **signal 9** during this pass. Holding *one* is strictly worse than
holding none — the flip misses either way and 144 MB is spent on nothing — which is the same decision
`DecodedFrameRing.insert` already makes for a single oversized frame, stated one level up where the
size is known.

### 17.5 What it is worth, on the device

Same binary either side is not available for the fps rows — the fix is the binary — so the *before*
column is `origin/main` at `9194b3f` carrying only the probe, and the *after* is this branch, on the
same document, same device, back to back:

| | before | after |
|---|---|---|
| **4096², 1 layer, 2 frames, playback** | **15.9 fps** | **24.0 fps** |
| main-thread busy, mean per runloop turn | 23.2 ms | **3.6 ms** |
| **4096², 3 layers, 2 frames, playback** | 16.0 fps | **24.0 fps** |
| `updateUIView` per flip | 76.6 ms | **1.1 ms** |
| `bakeRead` per flip, on the main thread | 22.8 ms | **0.0 ms** |
| ring hits / misses | 0 / 83 | **253 / 0** |
| **2048², 3 layers, playback** | 24.0 fps | 24.0 fps |
| `updateUIView` per flip | 14.8 ms | **1.4 ms** |
| **per edit, main-thread busy, 2048²** | 91–152 ms | **46–93 ms** |
| **per edit, main-thread busy, 4096²** | 64–214 ms | **20–121 ms** |
| `onionComposite` / `onionInk` / `onionClip`, calls **on the main thread** | 100% | **0%** |

**24.0 fps is the clock, not a ceiling**: `intervalMs` p50 is 41.7 ms against a 41.7 ms target with a
p90 of 42.1, and `vectorRasterizesDuringPlayback` is **0** at every size, so the requirement
*"regardless of what is on the canvas"* holds in the layer term as well as in the frame rate.

### 17.6 What is left, with numbers

**The layer term is gone and the *frame* term is not.** MEASURED after, on documents deliberately
heavier than the owner's:

| canvas | layers | distinct frames | fps | ring hits / misses |
|---|---|---|---|---|
| 2048² | **8** | **6** | **24.0** | 257 / **0** |
| 4096² | 3 | 2 | **24.0** | 255 / **0** |
| 4096² | **6** | **4** | 22.0 | 11 / **218** |

Eight layers over six frames at the size the owner draws at is 24.0 fps with a perfect ring, which is
the requirement — *"regardless of what is on the canvas"* — in the term the owner meant it. **Four
distinct frames at 4096² is not**, and the reason is arithmetic rather than a defect: the ring affords
two 67 MB frames on this device and a four-frame loop needs four, so it misses, and the miss is a
19 ms LZ4 decode on the display thread. Feeding it from ahead does not rescue it either — one decode
off-main is 28 ms mean against a 41.7 ms flip, so the scheduler cannot get more than about one frame
ahead of a playhead moving at 24 fps.

**So the honest boundary is a *product*, canvas area × distinct frames in the loop, and on a 3 GB
device it is about two 4096² frames or six 2048² ones.** That is the shape of the owner's own escape
hatch and it is worth being precise about which half it is: not the disk, and not the layer count —
the decoded working set.

**A second main-thread term appears at four frames and did not exist at two**: `onionFrames`, the
*neighbouring* cels' reduced rasterize, which is still on the main actor because it needs
`derivedCelContent`. 6.9 ms mean and 54 ms worst at 4096²/4 frames, against 0.03 ms at two frames
where the neighbours never change. It is the same cache-smaller-than-working-set shape a third time —
`OnionSkinBudget.residentBudgetBytes` is 64 MiB and a 2048² skin is 16 MB — and it is the next thing
to move off the main thread if this is pushed further.

**The debounced thumbnail is now the largest main-thread term of an edit** — 22.7 ms at 2048², and it
is the burst at 401 ms that the owner can still see. §11.11c made the *render* O(what changed); what is
left is the flush's own work on the main actor. It is the obvious next one and it is not taken here.

**Above ~4900² the ring is off and the flip decodes on the display thread**, which is where two frames
stop fitting `CompositorBudget.textureBudgetBytes` on a 3 GB device. At 4096² the decode was 22.8 ms
against a 41.7 ms budget, so at 6000² — 2.15x the pixels — it would not fit even if the app got there.

**And it does not get there: 6000² is killed by jetsam before playback starts, and that is not new.**
MEASURED on both binaries, one vector layer, two frames, nothing else: `origin/main` at `9194b3f`
**signal 9**, this branch **signal 9**. So it is a pre-existing defect at `maxCanvasExtent` rather than
a regression, it is filed in BUGS.md, and it means this section's 6000² arithmetic is untested by
construction.

**This is not the disk-bandwidth wall the owner offered.** The file read inside `loadDecoded` is
0.1 ms on this device for a compressed frame (RENDER §3.5); what a miss costs is the **LZ4 decode**,
which is CPU and proportional to pixels. So the honest name for the limit above ~4900² is *"a 3 GB
device cannot hold two decoded frames of that size"*, not *"the disk cannot keep up"* — and the lever
is a smaller decoded representation, not a faster disk.

## 18. The cel thumbnail was the fifth renderer, and the onion skin plays no part in playback (2026-09-09)

Everything here is **MEASURED on the owner's iPad 9** (`iPad12,1`, A13, 3 GB, iOS 26.5.2),
**`-configuration Release`**, through `PlaybackProbe -probeMode edit -probeEdits 6` — 18 operations,
six stroke commits, six undos, six redos — with no test runner attached. Reports were pulled with
`tools/probe-run.sh` and read with `tools/probe-report.py`. §17's own warning applies and is why
none of this was taken on the Mac: *a bench measuring a component cannot find a cost in the
composition.*

### 18.1 What an edit still paid for on the main thread

§17 closed by naming the debounced cel thumbnail as *"the largest main-thread term of an edit"* and
not taking it. It reproduces. MEASURED before this pass, per edit, on the main thread:

| document | main-thread busy | `thumbnailFlush` | of which `thumbnailFlatten` |
|---|---|---|---|
| 2048², 3 layers, **1 stroke/cel** | **76.7 ms** (48.6–105.8) | 27.6 | 25.4 |
| 2048², 3 layers, **40 strokes/cel** | **115.4 ms** (80.4–132.1) | 74.6 | 73.7 |
| 4096², 3 layers, 1 stroke/cel | 44.5 ms (21.0–80.2) | 7.1 | 6.3 |

**It was the only term in the whole table that grew with what the artist had drawn**, which is the
half of the owner's bar — *"no matter how many strokes or cels or layers"* — that nothing else
threatened. §11.11c had bounded the *tile* at 480² whatever the canvas is; the flatten that fills it
still walks every element the cel holds.

### 18.2 The fix is RENDER.md §2.2 applied to a renderer nobody had counted

§17 recorded that this app has four renderers and gave the last of them a queue. **There were five.**
`CanvasManager.celThumbnailImage` is `static` and documents itself as *"Pure, and reachable from any
thread"*, and the deferred backfill (item 9(c)) has been calling it off the main actor through that
same code since 2026-08-20 — so the seam existed and was proven; the debounced sink simply never used
it.

The sink now resolves the job on the main actor (indices, `derivedCelContent`, `canvasSize`), draws
on a serial `.userInitiated` queue, and installs back on main only if the `LayerContentVersion` the
render was taken against still stands. Refusal **re-queues**, which is the one thing the backfill does
not need: a skipped backfill leaves a placeholder the artist's next edit repaints anyway, while here
the cel already carries a tile and dropping the render would leave the previous drawing on the
timeline with nothing scheduled to correct it. `flushPendingThumbnailRegens()` keeps its synchronous
contract and `regenerateAllThumbnails()` is untouched.

### 18.3 What it is worth — MEASURED, same device, same documents, back to back

| document | main-thread busy before | after | `thumbnailFlush` on main |
|---|---|---|---|
| 2048², 3L, **1 stroke/cel** | 76.7 ms | **49.9 ms** | 27.6 → **0.11** |
| 2048², 3L, **40 strokes/cel** | 115.4 ms | **41.2 ms** | 74.6 → **0.11** |
| 4096², 3L, 1 stroke/cel | 47.8 ms (3 runs) | **43.5 ms** (3 runs) | 7.1 → **0.07** |

**Forty strokes a cel now costs less per edit than one** (41.2 against 49.9), because the term that
scaled with the drawing is no longer on that thread. That is the first time this file has been able
to write that sentence, and it is the owner's own criterion.

**The work moved; it did not shrink, and the report says so in its own column.**
`thumbnailFlatten` costs 25.4 → 23.3 ms and 73.7 → 72.7 ms across the change, with `onMainCount`
going **18 → 0** against an unchanged count of 18. Nothing here is a saving in total work — it is a
thread reassignment, which is what RENDER §2.2 asks for and all it asks for.

A second confirmation that the tiles still *arrive*, on the device rather than in a test:
`thumbnailInstall` fires **18 times per run**, once per operation, and `thumbnailFlatten`'s count
stays at 18 — so the version guard passed every time and nothing re-queued into a loop.

### 18.4 Memory: MEASURED and unchanged, and the first reading was a one-sample trap

`PlaybackProbe` now samples `phys_footprint` once per operation. **It is a footprint proxy** and
includes the autorelease pool and every framework allocation; it answers *"is this bounded"*, not
*"what did my change allocate"*.

| document | | peak MB | end MB | growth MB |
|---|---|---|---|---|
| 2048², 3L, 1 stroke | control / fixed | 469 / **463** | 462 / **458** | +184 / **+184** |
| 2048², 3L, 40 strokes | control / fixed | 466 / **464** | 461 / **458** | +186 / **+184** |
| 4096², 3L, 1 stroke | control / fixed | 972 / **978** (3 and 4 runs) | 608 / **608–609** | +50 / **+50** |

**The 4096² peak is the entry worth reading twice.** The first control/fixed pair read **877 against
1028 MB** — a 151 MB regression, which at a 1850 MiB process ceiling would have been enough to refuse
the change. Repeating it three more times per arm gave control **877 / 1019 / 1019** and fixed
**1028 / 893 / 1019 / 972**: the same spread on both sides, means 6 MB apart. It was one sample
against one sample of a quantity whose transients at 4096² are 67 MB a layer. End-of-run resident is
608–609 MB in *every* run of *both* arms, which is the number that actually persists.

So the fix costs no measurable memory, which is what the code says it should: it adds no cache and no
resident buffer. What it holds is one captured `Cel` per pending regen — references to the live
tiers, not pixels — and the finished 120×120 tiles, for the length of one render.

**6000² is not measured here and cannot be**: §17.6 recorded that the app is killed by jetsam at that
size before playback starts, on `origin/main` as well, and that is filed in BUGS.md as a pre-existing
defect at `maxCanvasExtent`. So the bound above is MEASURED to 4096² and INFERRED above it from the
absence of any new allocation.

### 18.5 The onion skin during playback — the owner's ruling, and what it was costing

The owner, 2026-09-09: *"Hide it during playback"*. Since §17 the ghost costs the main thread
nothing, which is why this had gone unpriced. MEASURED over ten seconds of a playing document:

| | 2048², 3L, 4 frames | 4096², 3L, 2 frames |
|---|---|---|
| `onionComposite` calls, before → after | 258 → **0** | 128 → **0** |
| `onionComposite` total, before → after | 4,919 ms → **0** | 7,104 ms → **0** |
| `onionClip` total, before → after | 446 ms → **0** | 914 ms → **0** |
| `onionFrames` (main thread) | 40.3 ms → **1.0** | 10.0 ms → **0.5** |
| fps / interval p50 / p90 | 24.0 / 41.7 / 42.1 → 24.0 / 41.7 / 42.2 | 24.0 / 41.7 / 41.9 → 24.0 / 41.7 / 41.9 |
| footprint over the run | — | falls 17 and 77 MB |

**Nineteen milliseconds a flip at 2048² and 55 ms a composite at 4096²**, on a background core of a
two-big-core A13 that is simultaneously baking the next frame — spent drawing the neighbouring
drawings *over* the animation the artist is watching. The frame timing is unchanged either way
(playback was already at the 24 fps clock), so this is background headroom and clarity rather than a
frame-rate win. The footprint *falling* during playback is `updateOnionSkin`'s `blank()` dropping the
skin-sized images, which is memory handed back exactly when the frame ring wants it.

The rule lives on `OnionSkinSource.visibleFrames(for:)` — the **protocol** — rather than in the two
conformances, because a third source is the reason that protocol exists.

**One number moved the wrong way and is reported rather than buried**: per-flip main-thread busy went
9.8 → 14.3 ms at 2048² and 16.7 → **15.0** at 4096². The sign disagrees between the two canvases on
single 10-second runs, and removing work cannot add main-thread CPU, so this is variance —
consistent with the wake-up count halving (1565 → 830 busy windows at 2048²) and each remaining
window absorbing gaps that used to fall between windows.

### 18.6 What is left, and the one thing that is still unexplained

**The unattributed remainder is exactly where the last pass left it**: 43.1 → 43.5 ms per edit at
2048², 41.9 → 45.0 on the repeat pair. This pass moved a named term and touched nothing in the
remainder, as expected — the previous measurement already argued, on four bounds, that it is SwiftUI's
own view-graph update plus the CATransaction commit at the end of it, and that no span this app can
place will attribute it further. At 2048²/1 stroke it is now **87% of what an edit costs on the main
thread**, which is the honest statement of where the next pass has to look. The lever named there is
raising *fewer or narrower* invalidations per edit — chiefly getting the tile install off `@Published
layers`, which is a publishing change and was deliberately not attempted here.

**The flatten's cost still falls with layer count, and moving it off-thread did not explain it.**
MEASURED after, on the queue, at 2048² with one stroke per cel and byte-identical cel content:
`thumbnailFlatten` is **29.3 / 26.5 / 8.9 ms for 1 / 3 / 8 layers** — the same shape the last pass
measured on the main thread (29.2 / 23.1 / 9.0). So it is a property of the *work*, not of the thread
it ran on. `VectorRenderCache` is global with a 12-entry ceiling and `PixelOps.rasterizeCache` a
24-entry, budget-bounded one, so a document with more cels evicts more — which is a mechanism of the
right shape and the **wrong sign** (eviction should cost, not save). INFERRED, and not confirmed: a
cel whose reduced-resolution base has been evicted takes the `.full` walk of a one-element list, which
is cheaper than restoring and appending to a base. It does not change any ranking — the term is worst
on the simplest possible document — but it is the open question this section hands on.

**A pre-existing mismatch found while reading the neighbouring code, not fixed here**: the deferred
backfill's `install` compares `LayerContentVersion(cel: live)` — no `derived:` — against a version
captured *with* `derived?.identity`, so a cel that derives its content can never compare equal and is
skipped by every backfill. Harmless (the debounced regen paints it) and quiet, which is why it wants
its own test rather than a drive-by edit.

### 18.7 An edit raised two whole-editor passes and now raises one (2026-09-10)

§18.6 named this as the next lever and refused it, correctly: *"`installThumbnail` writes through
`layers`, and `Layer`/`Cel` are structs read by the timeline … A side-channel store shadowing
`Cel.thumbnail` done in a hurry is the duplicate-truth spaghetti the owner's 'no spaghetti'
constraint rules out."* The caution was right about the *store*; it was not the only shape available.

Everything below is **MEASURED on the owner's iPad 9** (`iPad12,1`, A13, 3 GB, iOS 26.5.2),
**`-configuration Release`**, through `PlaybackProbe -probeMode edit -probeEdits 6` — 18 operations a
run, six stroke commits, six undos, six redos — with no test runner attached. Control is `4708f2b`
(`origin/main`); both builds were installed on the same device and run back to back.

#### The count, which is the finding

Per 18-operation run at 2048², 3 layers, 2 frames, one stroke a cel — **span *counts*, not
milliseconds**:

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
| `thumbnailFlush` / `thumbnailInstall` | 18 / 18 | 18 / 18 |

**An edit raised exactly two whole-editor SwiftUI passes and now raises exactly one**, and the tiles
still arrive exactly once per operation. The same halving holds at forty strokes a cel. This is the
report answering the question in the currency that is not a duration, which is what makes it a fact
about the composition rather than about the machine.

#### The duration

| document | control | fixed | on-CPU | unattributed/edit |
|---|---|---|---|---|
| 2048², 3L, **1 stroke/cel** | **49.9 ms** (50.2, 49.5) | **35.7 ms** (35.6, 35.9, 36.1, 35.2) | 39.1 → 25.9 | 43.5 → 34.2 |
| 2048², 3L, **40 strokes/cel** | **42.1 ms** (42.1, 42.1) | **34.2 ms** (34.0, 34.3) | 30.9 → 26.4 | 38.4 → 33.0 |

Four runs on the fixed side of the first row spread 0.9 ms and two on the control side 0.7 ms,
against a 14.2 ms gap — so this is not the two-sample reading §12 and §15.5 both warn about.

**And the burst the owner can point at is gone.** Counting main-thread stalls of 10 ms or more
landing 300–800 ms after an operation — the 400 ms debounce and the pass it raised — the control has
**29 across 36 operations** and the fixed build **0 across 72**. Opened up, a control commit reads
`[425+16] [1239+27]` and a fixed one reads `[1239+27]`: the second number is the *next* operation
arriving at the end of the interval, and the first is the one this pass removed.

**At forty strokes a cel the control shows no such burst and still costs 8 ms more**, which is worth
saying because it is the banner-versus-count trap in miniature: the heavier render lands at a less
predictable moment and the pass is spread across wake-ups rather than concentrated into one ≥10 ms
stall. The burst count is a symptom; the span count is the fact, and there it is 36 → 18 either way.

#### What the storage is

`ThumbnailTile` is a small final class. `Cel` and `Layer` each hold one as a `let` with a default, and
`thumbnail` is a `nonmutating` accessor over it — so **there is one place a tile is kept and
`Cel.thumbnail` is still the way to read and write it.** That is the difference from a side-channel
store keyed by cel id: nothing can hold a second opinion, because there is nowhere else to hold one.
MEASURED as a count in `ThumbnailRenderLogicTests`: `CanvasManager.objectWillChange` fires **0** times
across an `installThumbnail` and **1** across an ordinary stored write to the same cel, in the same
test, under the same subscription.

What it changes is *semantics*, and that is documented rather than incidental: **two `Cel` values with
the same `id` share one cell**, so a copy taken for an undo snapshot or an off-actor render batch
reads the tile the live cel has now. For a picture *derived* from a cel's content that is the answer
you want. It is also why a **duplicate** — a new cel with a new `id` — is given the image explicitly
after construction rather than by carrying the field across; `Cel(...)` mints its own cell.

Nothing publishing means nothing tells the views, so `CanvasManager.thumbnailInstalled` does.
`installThumbnail` and `clearThumbnail` are its only senders; the track repaints the one block view
that owns the cel (`timelineTilePaint`, **0.2 ms**) and the rail marks itself for a coalesced reload.
The tile leaves `TimelineLayoutKey` as well — the second input after `currentFrame` that moves faster
than the layout and decides nothing the layout decides — which is why `timelineRebuild` goes to zero
rather than merely moving.

#### Two things §18.6 and the brief for this pass had wrong

**The install work was not 8–12 ms; it was 0.2.** `thumbnailInstall` MEASURED at 0.2 ms mean on both
sides of this change. Every millisecond bought here is the *pass*, and none of it is the write.

**And "one whole-editor pass" is not ~43 ms, because the two passes are not the same pass.** §18.6
bounded the unattributed remainder at ~43 ms an edit and called it the cost of raising one; it is the
cost of raising **both**. Removing the tile's pass buys 14.2 ms and leaves 34.2 — the edit's own pass
is the dearer of the two, since it re-composites the canvas where the tile's only rebuilt the
timeline. Anyone reading §18.6 as "there is another 43 ms here" will be disappointed by 14.

#### Memory: unchanged

`phys_footprint`, which is a proxy and includes the autorelease pool. Peak / end / growth MB, every
run: control 469/462/185 and 465/458/184; fixed 467/462/185, 467/462/188, 465/460/186, 465/460/186 at
one stroke, and 463/458/184, 464/458/184 at forty. The change adds one small object per cel and per
layer and no buffer, which is what the numbers say.

#### What is still not measured

**The layer rail is closed in `PlaybackProbe`**, so `LayerPanel.body` and `LayerStackListView.reload`
have never executed under any measurement here — §18.6 said so and it is still true. The rail's
coalesced reload is therefore unmeasured, and its correctness rests on `LayerRowModel` comparing the
tile object it already compared.

**`Layer.thumbnail` is a mirror of the active cel's**, written by the same call — a genuine second
truth, pre-existing, neither introduced nor removed here. It is why the rail shows the last-installed
tile for a layer with no cel at the playhead. Deleting the field and deriving the row's picture from
`activeCelIndex` is a two-line change and a visible behaviour change, so it wants its own pass.

#### The pass that was silently load-bearing, and the probe that could not see it

**Eight XCUITests reddened on the full suite at `4476fad` and the cause was not the tile.** Five of
them said the same thing — the canvas never left `updateSandwich`'s mid-stroke pair, because the frame
the stroke landed on was never baked — and a sixth said the Behind onion ghost was never re-cut
against the ink just drawn. **Every one of them is one missing SwiftUI pass.**

A brush stroke's ink goes into the `RasterLayerTexture` / `VectorCanvas` the cel *already references*,
so `@Published layers` does not move and **nothing about the model announces that a drawing changed**.
`CanvasManager.strokeEnded`'s own header paragraph has said so since it was written — it exists *"to
trigger a thumbnail regen **and force the `@Published layers` diff** that in-place texture mutation
alone wouldn't otherwise produce"* — but it never sent anything itself. The diff came from the
debounced tile install writing `Cel.thumbnail` through `layers` 400 ms later. Take that publish away
and a lift raises **no pass at all** on every stroke after the first on a cel: the first spawns a cel,
which publishes, and `refreshUndoRedoState` publishes only when `canUndo` *moves*, so it is silent as
soon as anything undoable has happened.

A pass is the clock, not a repaint. `CanvasView.reconcileLayers` runs only from one, and it is the
only caller of `CanvasManager.syncFrameBake` — which un-suspends `FrameBaker` and calls
`noteDocumentChanged()`, RENDER.md §3.6 — as well as of `updateSandwich`, `updateOnionSkin` and
`updateInterpolationPreviews`. The fix is one line: `strokeEnded` sends `objectWillChange` beside its
`scheduleThumbnailRegen`, which is exactly what `celContentChangedOutsideStroke` (its
outside-a-stroke twin), `importedImageElement` and the video insert have always done.

**The count above is unaffected and the 14.2 ms stands**, and the reason is worth stating rather than
asserting: `PlaybackProbe.commitStroke` does not call `strokeEnded` at all. It commits through the
shape tool's seam and then sends `objectWillChange` *itself*, two lines that already model this fix.
So the probe measured a path that carried the publish while the artist's brush path did not — which is
why 36 → 18 was a true reading of the probe and the app was still broken. One pass per brush stroke is
what `origin/main` already paid, at +400 ms; this is the same one moved to the moment it is about, so
the burst 300–800 ms after an operation stays at zero.

**The general shape, because it is the one this file keeps rediscovering:** a fixture that reaches the
model through a different seam than the artist does is measuring a different program. The probe's
seam publishes; the brush's does not; the difference is invisible in every number on this page.
`ThumbnailRenderLogicTests.testAStrokeLiftRepublishesTheDocumentEvenThoughTheInkItselfDidNot` is the
pin, and its two operands are the emissions across the ink (0) and across the lift (1) — the first is
what stops the second being true of any implementation whatever.

## 19. The autosave, and what one costs the artist's thread (2026-09-17)

TODO (76) asked for a save that *"must not lag out the main thread or operations"*. The whole of a
save's main-thread share is `SaveSnapshot.init` — pointer reads over the cel tree plus one
`FrameRecipe` mint for the gallery tile — and `SaveProfile.snapshotSeconds` clocks it. Everything
else, the tile's composite now included, runs on `saveQueue`.

**MEASURED 2026-09-17**, Debug, the `persist` iOS 26.5 simulator (iPad Pro 13-inch M4) on the
8-core MacBook, `PerfBaselineTests.testWhatOneAutosaveCostsTheMainThread`: the owner's 2048×1024
canvas, **50 inked raster cels**, one cel touched since the previous save — the ordinary autosave.

| one autosave, 50 cels at 2048×1024, one cel touched | |
|---|---|
| **on the main thread** (`snapshotSeconds`, best of three; the three read 0.3 / 0.3 / 0.3, and **0.2 / 0.2 / 0.2 in Release** on the same device) | **0.3 ms** |
| per-cel walk, on `saveQueue` | 19.8 ms |
| validate + stash + rename + refresh, on `saveQueue` | 19.7 ms |
| total, on `saveQueue` | 45.7 ms |
| PNGs encoded / cloned | 1 / 49 |

The Release run's other columns read within a millisecond of Debug's (19.7 / 19.0 / 44.3 ms), which
is what a walk of clones and one PNG looks like: there is no Swift arithmetic here for the optimiser
to find. The budget the test carries is **2 ms**, opt-in through `PAINTAPP_AUTOSAVE_BUDGET` for the reason
`DabCostBench`'s cap is; the counts are asserted on every run. The device figure is INFERRED at
§1's ~1.3×, i.e. well under a millisecond — a snapshot that reads pointers does not scale with the
machine the way an encode does.

**The incremental write is what makes the number the number.** Item 15 retired the dirty-tracking
memo because one save per gallery exit was already instant; a save every thirty seconds could not
re-encode fifty PNGs each time, so `ProjectStore.PackageLedger` builds it, fail-closed — an
unchanged cel is `clonefile(2)`'d out of the live package into the stage, byte for byte what the
last save wrote, and anything that does not line up is re-encoded. The same run's
`testWhatLeavingToTheGalleryCosts` now reads the gallery exit of an untouched 32-cel document at
**18.6 ms** against item 15's 117.1 ms, with `pngsEncoded` 0 and `pngsReused` 32. §5's entry on this
memo is struck below in place.

What this section does not claim: that a hitch is impossible. A snapshot mid-stroke would share the
cel's bitmap copy-on-write and hand the *next dab* a canvas-sized copy, so the autosave holds while
a stroke is live, while playback runs, during a resize, and while anything interactive is pending —
`ContentView.autosaveIsHeld` is the list. The clock is `AutosaveClock`: 2.5 s after the last edit,
30 s after the first unsaved one, whichever is sooner.

---

## 20. The Lens Blur's two gathers at the owner's canvas (2026-09-17)

**MEASURED on the simulator, Debug, 96.7% idle, by
`LensBlurEffectLogicTests.testLensBlurCostAtTheOwnersCanvas`** (opt-in through `PAINT_PERF_HEAVY`,
set with `simctl spawn … launchctl setenv` — §11.12). The figure is the GPU's, which the Swift
optimisation level does not reach; `MetalEffectEngine.apply` uploads and reads back per call, so the
radius-0 row is the round trip alone and the gather is the difference.

| 2048×1024, one call | ms |
|---|---|
| Lens Blur, radius 16, 64 aperture + 16 fill samples, three takes | **35 / 34 / 36** |
| Lens Blur, radius 0 (the identity: upload and readback only) | 22 |
| Gaussian Blur, radius 16, two passes | 24 |

So the lens blur's two gathers cost **~13 ms** at the owner's canvas against the Gaussian's ~2 ms
here (the same Gaussian read 28 against a 20 ms round trip minutes earlier, so call it 2–8; the
round trip is most of either number). The cost is **fixed whatever the radius**: 80 bilinear taps a
pixel, 320 texel reads, at radius 1 or 128 — the sample sets are resolved once in Swift and only
their scale changes (`Effect.lensBlurSampleOffsets`). The aperture pass alone, before the fill pass
existed, read 30 / 29 / 31 against a 20 ms round trip, so the fill's sixteen taps cost about what
their share of the eighty says.

*Why 64 + 16 rather than 64 or 256*: one gather of sixty-four drew a 15 px highlight at radius 63 as
sixty-four dots — its samples are `0.22 r` apart, wider than the highlight — and 256 would be four
times the cost for a spacing still seven pixels wide. The fill pass turns each dot into sixteen at a
quarter of the aperture's cost, an effective 1,024-sample kernel; the disc is continuous to the eye at
the slider's end (`LensBlurUITests`' screenshot). Device figure INFERRED at §1's ~1.3×.

## 21. A live stream frame was a canvas-sized upload to the render server, thirty times a second (2026-09-17)

**The finding is the iPad's, from its own crash logs, and it is about `backboardd` rather than the app.**
Four `JetsamEvent` reports (2026-09-14 20:35, 22:49; 2026-09-15 04:24, 04:25) kill **`backboardd` for
`per-process-limit` at 1940 MB resident** — the render server, whose death is a black screen and a
respring, which is what the owner felt as *"the iPad crashed while the stream was on"* (TODO (97)).
In every one of them `videocodecd` (VideoToolbox's decoder process) is alive at 135–292 MB, i.e. a
stream was being decoded; PaintSoftware itself stood at 576–926 MB and was never the process killed;
system wired memory was 1.4–1.9 GB of the iPad's 3 GB. Two earlier `vm-pageshortage` events
(09-13 23:07, 09-14 18:20) show `backboardd` already at 1940 MB.

**What the tick handed Core Animation.** `ScreenStreamCoordinator.tick` invalidated the stream
cel's memo (`setStreamFrame`, `.region`) and asked the layer host to `refreshDisplayIfStale`, and the
host answered as it does for any edit: a region repair in a **fresh canvas-sized
`UIGraphicsImageRenderer`** (`renderLocalContent`, the base blitted whole), and the result assigned to
`imageView.image` — **a new canvas-sized `CGImage` as layer contents, per frame, at up to 30 Hz**,
for Core Animation to copy to the render server. The simulator does not reproduce the growth (its
render server is the host's, not the guest's), so the device figure is INFERRED from the reports and
the mechanism; what was MEASURED is that the churn is gone.

| sim, 2048², 1280×720 pattern, 150 s | render server (guest `backboardd`) | app |
|---|---|---|
| before, 30 Hz canvas-sized contents | 69–101 MB footprint, **154–187 MB RSS, oscillating** | 152–214 MB |
| after, the surface view (`StreamSurfaceView` then, `WindowSurfaceView` since §29) | 69 MB footprint, **126,592 KB RSS, constant** to the byte | 200–204 MB |

(`SimRenderServer` on the host: 375–396 MB before, 363–388 after — noise.) The tick's own
main-actor cost is unchanged: MEASURED **23–29 ticks/s, mean 0.38–0.48 ms, max ≤1.5 ms** from the
coordinator's log line, against stage 2's 0.2–0.5 ms.

**The fix is the shape of the scratch, applied to the stream.** A frame is presented by drawing the
element's *window* — its footprint, quad-clipped, in true z-order — into one of two `IOSurface`s the
host owns per stream element (`WindowSurfaceView`), off the main thread, through the same walk the
memo uses (`VectorCanvas.drawStreamWindow`, `renderLocalContent`'s body factored out as
`drawLocalContent`). The surfaces are the layer's contents for the life of the window: nothing
canvas-sized is allocated, rasterized or uploaded per frame, and the render server maps two objects
once. The memo is still region-damaged per frame (a thumbnail or a composite that reads it repairs
it), but the host no longer redraws its base for a `version` move that left `documentVersion`
still while a surface is up. `WindowSurfaceViewLogicTests` pins the count: a hundred frames are two
contents objects, both `IOSurface`s.

**Two smaller pins on the same path**, found reading the reports rather than measuring: Bake Frame
stored the decoder's own `CGImage` — a wrap of a VideoToolbox pool buffer — as the placed image, so
every bake grew the pool by a 1080p frame for the life of the document (`videocodecd`'s 135–301 MB
lifetime maximum is ~16–36 such buffers); it copies now. And every undo step recorded while the
laptop streamed held a copy of the element with that frame in it, unbudgeted — `StreamPicture`
holds the frame by reference so every copy of the element shares one.

---

## 22. The fill's memory is the region's, and the 6000 ceiling stays (2026-09-17)

TODO (86). The owner: *"canvas sizes over 6k are banned, as well as using the fill tool because it
takes too much memory... The fill tool especially, I don't see why it should ever have a memory
complexity which is affected by the canvas size. For the canvas size, if it is genuinely too much to
put into memory, then experiment with virtual memory caching like the renderer already does with
layers."* Two questions; the first is answered by construction and MEASURED, the second is answered
no, with the measurement that says so and the run that would say otherwise.

### 22.1 What scaled the fill with the canvas, and what bounds it now

Every buffer of a fill gesture was the canvas: the reference composite (a canvas-sized renderer
plus a canvas-sized byte copy, 8 B/px), TODO (46)'s path wall (4), the GPU session (38 for a bucket,
up to 46 for a lasso — §13.3), its painted output (4), the preview `UIImage` and the `Data` under it
(8), and the §7 collar tint on an empty lasso (8). **About 70 bytes a canvas pixel per gesture**:
147 MB at the owner's 2048×1024, 1.2 GB at 4096², 2.5 GB at 6000². `MetalFillEngine.fillBudgetBytes`
(183.7 MB on the iPad 9) refused the session above ~2200² for a bucket and ~2000² for a lasso, so
the tool was gone on every canvas the owner works at above their default.

**`Engine/FillWindow.swift` cuts every one of those buffers to a window of the canvas.** A lasso's
window is the loop's bounds plus a halo of 88 px — two gap-close radii at the slider's top, the edge
operator's reach, and two for the JFA — and is exact, because the collar flood never leaves the loop
and no kernel reads further than the halo. A bucket's window starts at 1024² about the tap and
**grows** toward whichever sides the paint reaches within the halo band (`MetalFillSession
.paintedReaches`), doubling that way and re-running, so a fill converges in a logarithmic number of
sessions and is never more than about four times the region's box. The session itself learned one
thing: the paper is a rect in buffer pixels (`fill(artworkRect:)`) rather than a symmetric inset,
so a window that straddles the canvas edge fences the flood where the paper ends and one inside the
paper fences nothing. When the window alone exceeds the budget it is worked at the largest scale that
fits and the traced path comes back through the window's inverse — a region a few pixels soft along
its edge where the alternative was refusing the gesture; a vector layer keeps its walls at any scale
because the path wall is a hairline redrawn at the working resolution. `SessionOutcome.tooLarge` is
deleted: nothing is too large. The valve (`hasHeadroom`) is the one refusal left, and it has a test
seam now (`CompositorBudget.availableMemoryOverrideBytes`) because on a simulator it was inert.

The preview followed: `Cel.fillPreview` is a `FillPreview` — an image over its window's rect —
rather than a canvas-sized `UIImage`, drawn at its rect by the layer host, the flatten, the
thumbnail and the §7 collar. Every save runs `commitAllInteractiveState` first and every document
operation runs `beginCanvasEdit`, so a cel at rest never held one; the tier's persistence, package
role, undo field, resize and flip arms were dead and are gone.

**MEASURED, `FillFootprintBench`, iOS 26.5 simulator (iPad Pro 13-inch M4), Release, `phys_footprint`
before a gesture and at its peak with the layer's display render already resident** — a footprint
proxy, and one that charges the memo to the display, since the host holds that picture whether or not
the artist fills. One vector layer, a 200 px box of ink at the centre, a lasso 40 px around it and then
a tap inside it:

| canvas | lasso Δ | bucket Δ | the two windows | canvas frame |
|---|---|---|---|---|
| 2048² | 21.4 MB | 33.9 MB | 456² / 1024² | 16 MB |
| 6000² | 15.2 MB | 48.5 MB | 456² / 1024² | 137 MB |
| 8192² | 18.9 MB | 57.1 MB | 456² / 1024² | 256 MB |

Where the gesture used to cost 243 MB, 2.1 GB and 3.9 GB. The lasso's three are flat to the noise;
the bucket's climb by 23 MB across a 16× range, and the probe found it: **CoreGraphics copies every
source row a clipped draw touches at the source's full stride**, so drawing the canvas-sized memo into
a 1024-row window costs `1024 × canvasWidth × 4` — 8, 24 and 33 MB — for the duration of the draw.
Cropping the image first does not avoid it (the crop shares the rows). It is linear in the canvas's
*width*, transient, and an order of magnitude below the session it sits beside; it is named in
`compositeReferenceRGBA` rather than fought.

The bench prints unconditionally and asserts flatness within 32 MB only under
`PAINTAPP_FILL_FOOTPRINT=1` (set with `simctl spawn … launchctl setenv` on a simulator, §11.8's
correction), CLAUDE.md's rule for a number that samples the machine.

### 22.2 The ceiling — MEASURED on a simulator with the iPad's budget, now a function of the device (TODO (86))

§15.5 set `maxCanvasExtent` at 6000 for *brush input* on the owner's iPad; BUGS.md then watched a
6000² document die in the *bake*. Neither run could see the other's working set, so `PlaybackProbe`
gained three things for this: `-probeBudgetBytes` (so a simulator run makes the ring, the memos and
the strips decide as a 192 MiB device would), a footprint sample every 50 ms through the bake as
well as the play, and `-probeGraded` (a Multiply blend on the second layer, so the sandwich is in the
working set — the one part §15.5 could only estimate). Every figure is **`phys_footprint` peak minus
the process at rest with no document**, Release, iOS 26.5 simulator, `CompositorBudget` at 192 MiB.
It is a proxy for the iPad (the render server's copies live in `backboardd` on both, the app's own
allocations are the same code), and the device's ceiling to read it against is **1850 MiB** (§15.5).

| document | 4096² | 6000² | 7000² | 8192² | 10000² |
|---|---|---|---|---|---|
| 1 vector layer, 2 frames, bake + 5 s play | 521 MB | 788 MB | — | 1398 MB | — |
| 3 layers, 2 frames, bake + 5 s play | — | 832 MB | — | 1459 MB | **2066 MB** |
| 3 layers, 2 frames, 3 stroke commits with undo/redo | — | 832 MB | — | 1257 MB | — |
| the same, **graded** (Multiply on layer 2) | — | **1089 MB** | **1811 MB** | **2363 MB** | — |

The ring is off above ~4900² (`frameRingByteBudget`), so a plain document's working set is its
memos, the baked frame on screen and the decode in flight — about five canvas frames — and a plain
document would survive to roughly 9000². **The first thing to break above 6000 is a graded document
with a stroke in flight**: the sandwich's two halves and the re-bake they trigger put a 7000² graded
document at 98% of the iPad's ceiling on this proxy, and 8192² past it. 6000² sits at 59%.

**The owner, 2026-09-24, reopening this item: *"No part of this program should be specifically tuned
for this ipad only... running the paint app on a better ipad or another device should not necessarily
limit the canvas size to 6k, only whatever is best."* `CanvasManager.maxCanvasExtent` is now a
function of the running device rather than the literal this section chose — the graded row above
(1089/1811/2363 MB at 6000²/7000²/8192²) fit to a line in canvas-pixel count
(`CanvasManager.gradedWorkingSetBytes(atExtent:)`, ≈42.25 bytes/px − 288.6 MiB), solved for the
extent whose predicted cost is `gradedWorkingSetBudgetFraction` (0.63) of the device's own memory
budget (`os_proc_available_memory()`, the same call `CompositorBudget.hasHeadroom` already reads),
then rounded down to a 250 px step. On the reference iPad's own MEASURED 1850 MiB ceiling this
reproduces 6000 exactly, so nothing here was thrown away — it is the same number, derived rather than
declared, and a device with twice the budget gets 8000 (the fit's fixed term keeps the relationship
areal rather than a flat doubling). `CanvasGeometryLogicTests` pins the fit against this table and
the reference-budget answer, so the two cannot drift apart. The fill and undo budgets beside it
(`MetalFillEngine.fillBudgetBytes`, `UndoHistory.maxCostBytes`) were already `physicalMemory`-derived
before this pass; the canvas ceiling was the one literal left.

**What would move it.** The proxy is a proxy: the honest lift is the graded edit probe run on the
owner's iPad at 7000² —

```
xcrun devicectl device process launch --device E3B83820-… Starg.PaintSoftware -playbackProbe \
  -probeWidth 7000 -probeHeight 7000 -probeLayers 3 -probeGraded -probeMode edit -probeEdits 3
```

— surviving with the margin §15.5 asked for. Nothing in this pass makes that likelier or less
likely; it makes it measurable. Separately, the BUGS.md 6000² bake death is 788 MB on this proxy,
which is not close to 1850: either the device's bake holds twice what the simulator's does, or the
ring switch-off that landed in the same pass as the report is what fixed it. Only the device says.

### 22.3 The two traps, and what they are now

The owner's iPad logged two `EXC_BREAKPOINT`s in these logs rather than jetsam kills. One was
`VectorCanvas.walk` under `rasterize`, four times: CoreGraphics would not make the canvas-sized
context, **UIKit then does not run `UIGraphicsImageRenderer`'s drawing block at all** (MEASURED on
the simulator with a 2³¹-wide row: `ran=false`, an empty image, `cgImage == nil`), and the walk's
findings stayed an implicitly unwrapped nil. The other was `Data.init(count:)` under
`FrameBakeStore.loadDecoded` on the bake queue — Foundation's initialiser is a `fatalError` on a nil
`malloc`. Both are refusals now: the render answers nil and installs no memo, the decode answers nil
and is a miss, and each signals `MemoryPressure.Level.allocationRefused` — every cache trims as for a
warning, and `CanvasManager` raises `CanvasNotice.Kind.outOfMemoryToDraw`, because a frame silently
skipped is CLAUDE.md's refusal with no notice. `MemoryBudgetLogicTests` holds both refusals and the
notice.

---

## 23. The flight recorder is always on, and what it costs a stroke (2026-09-24)

TODO (110): the owner's freeze recordings both started after the wedge, and *"constantly recording my
actions would produce way too much data space."* So `ActionRecorder` keeps a ninety-second ring of the
cheap events — touch-began/-ended with the recognizers each began bound, recognizer transitions,
the canvas's decisions, model changes, presentations shown and dismissed — from the editor's first
appearance, and writes nothing until `CanvasTouchAudit` finds the canvas not answering a hand or the owner
picks Save Last 90 Seconds. Per touch *move* it does a phase check and returns (with exactly two touches
down, the audit reads their places); per touch-began/-ended event, one sweep of the registry's recognizer
states. **The tables below were taken while the canvas's navigation and strokes were UIKit state machines**,
over thirteen named recognizers and with an action message per stroke sample that no longer exists.

**MEASURED 2026-09-24**, Debug, the `freeze` iOS 26.5 simulator (iPad Pro 13-inch M4) on the 8-core
MacBook, 97% idle, `PerfBaselineTests.testFlightRecorderCostOnAStroke` — the real tap installed on the
test process's window over the canvas's thirteen named recognizers, three runs:

| | run 1 | run 2 | run 3 |
|---|---|---|---|
| an event into the ring (`model`, 2 fields) | 505 ns | 472 ns | 474 ns |
| an event into the ring (`recognizer`, 5 fields) | 569 ns | 549 ns | 551 ns |
| **per stroke sample** (`.changed` action → registry lookup, nothing written) | **180 ns** | **187 ns** | **172 ns** |
| per touch-began/-ended event (sweep of 13 recognizers) | 4.47 µs | 4.48 µs | 4.49 µs |
| the gate with both sinks off | 115 ns | 115 ns | 115 ns |
| 500-sample stroke, flight off (median of 5) | 16.18 ms | 16.07 ms | 15.87 ms |
| **500-sample stroke, flight on** (median of 5) | **16.24 ms** | **16.27 ms** | **16.30 ms** |
| delta | +0.06 ms | +0.21 ms | +0.43 ms |

**And in Release**, the same test inside the Release fast tier and then alone (the alone run's stroke
is a cold first measurement, and it is its own control): an event into the ring 41 / 32 ns (`model`)
and 167 / 145 ns (`recognizer`), a stroke sample 20 / 18 ns, a sweep 2.5 / 6.5 µs, the gate with both
sinks off 0 / 1 ns, and the 500-sample stroke **9.90 → 10.01 ms (+0.11 ms)** in the tier and 29.73 →
30.26 ms (+0.54 ms) alone.

The Debug deltas scatter around what the per-call figures add up to — 500 × ~0.18 µs + 2 × 4.5 µs ≈
0.1 ms — which is below the run-to-run noise of the stroke itself: **the flight recorder costs a
stroke nothing measurable**. The first cut swept on every touch event and looked the stroke up
linearly, and measured +3.2 ms (20%) on the same stroke; the sweep moved to sequence edges and the
lookup to a dictionary before this was merged. Not included, because no headless harness can drive
it: UIKit's own delivery and the `sendEvent` interception's per-move `contains(where:)`. Memory: the
ring holds at most 5,000 events, INFERRED at ~1 MB when full.

**Added 2026-10-13: per-touch move counts and identities.** The flight file counts each touch's moves
(`moves`, on its end line), names the `UITouch` object (`uid`) and tags a sweep with the phases of the event
it followed (`sweep:b`). **MEASURED 2026-10-13**, the same test, base (`70a6fc4`) and that change built in two
worktrees and run alternately on the same simulator, 66% idle at the start, three runs of each (four of the
base in Debug) — medians, with the recognizer touch counts it also carried then:

| | Debug before | Debug after | Release before | Release after |
|---|---|---|---|---|
| per touch-began/-ended event (sweep of 12 recognizers) | 4.63 µs | 5.18 µs | 2.63 µs | 2.87 µs |
| per move event: the count (a **stand-in**, below) | — | 400 ns | — | 83 ns |
| 500-sample stroke delta, flight on against off | +0.03 ms | +0.24 ms | −0.01 ms | −0.02 ms |

The stroke is 16.4 ms in Debug and 9.4–10.4 ms in Release. The Debug delta moved by what the new work
adds up to — 500 × 0.4 µs + 2 × 0.55 µs ≈ 0.2 ms, 1.4% of the stroke — and the Release delta is inside
the run-to-run scatter of the stroke itself (−0.04, +0.39, −0.02 ms; the base's −0.10, +0.14, −0.01,
−0.01): 500 × 83 ns ≈ 0.04 ms, 0.4%. The count is timed on a stand-in because `willSend` cannot be
driven headless (`UITouch` cannot be built outside UIKit): a dictionary of a struct keyed by
`ObjectIdentifier`, incremented through an optional chain, which is the whole of what it does for a
move. Still not included: the loops over an event's touches in `willSend` and `didSend` — at most two
touches an event, so INFERRED at tens of nanoseconds beside the dictionary increment. The cost is inside
this section's bound: nothing measurable on a stroke.


## 24. A transform under the finger, and the three ways it lagged (2026-10-02)

TODO (125), (136) and (140), which the owner named as one task: *"moving a transform layer is extremely
laggy … especially when I am recording my movement for keyframes"*; *"Using the folder move is extremely
laggy (as with all other move tools)"*; *"editing the nodes on a transform in the graph editor lags
heavily … this fix and ask 15 should basically be the same task."*

**How it was taken.** MEASURED, **Release**, iPad Pro 13-inch M4 simulator (iOS 26.5) on the 8-core
MacBook, ~94% idle before each run (one baseline run started at 29% idle; its numbers sit within a few
percent of its twin's, which is §6's contention costing wall clock and not per-update work). The
gestures are the artist's own, driven by XCUITest — the Move box dragged 240 × 60 pt at 120 pt/s after a
0.3 s press, a folder's Move the same, a graph node dragged 40 pt at 20 pt/s — on a seeded §1 document:
**2048×1024**, three vector layers of forty strokes each, one cel per layer holding all twelve frames, a
transformation layer keyed at 0 and 11 (a 410 px slide), playhead at frame 5. A temporary instrument,
not merged, armed `PlaybackTrace` from the box's lift (or the first touch-move) to five seconds after
release and marked each update and each new picture on screen. Two runs per cell; each row below is
both, and they agreed to within the noise shown.

| entry point | | baseline (`aa5c384`) | after |
|---|---|---|---|
| **transformation layer's Move box** | updates processed | **1.9–2.0 /s** (one per 681–688 ms) | **60.5 /s** |
| | main thread per update | **~630 ms** (`derivedPreview`: three posed renders) | **7.4 ms** (p90 7.9) |
| | pictures on screen | 4.4 /s | **60 /s** |
| | bakes composited **during** the drag | 2 (≈955 ms of CPU) | **0** |
| | box comes up (main thread) | **2.79 s** | **0.24 s** |
| **graph-editor pose node** | updates processed | 40.6 /s | 40.2–40.7 /s |
| | main thread per update | 6.7–7.0 ms | 7.2–7.4 ms |
| | pictures on screen during the drag | **0** — frozen for the whole drag | **35 /s** |
| | how old the picture is at an update | **965 ms** mean, 1.97 s max | **38–41 ms** mean, 286–301 ms max (the first update, before the bands land) |
| | bakes / live-pair composites during the drag | **5 / 6** (≈1.86 s + 1.79 s) | **0 / 0** |
| **folder's Move** (plain / posed) | updates processed | 60.5 / 41.9–60.5 /s | 52–55 / 60 /s |
| | main thread per update | 2.0–2.6 ms | 1.4–2.3 ms |
| | pictures on screen | one per update | one per update |

### 24.1 Why each lagged — three different bottlenecks

- **The Move box re-rasterized every posed drawing on the main thread, on every tick.** Its box was a
  floating piece, and `sandwichEngagesOnCanvas` refused the compositor for any floating piece — wrong
  for a box that holds a clear pixel, and since §26 refused for none: lifted ink is carried by the pair. On the flat row every
  layer the transformation layer poses is drawn by its own host from a posed picture
  (`updateInterpolationPreviews`), and `showContainerPoseLive` writes the pose on every tick, so every
  tick was three canvas-sized rest-space dab bakes on the main actor. This is §14's 71.9 ms posed render,
  times three layers, per touch-move — and the same cost made the box take 2.8 s to come up.
- **The graph node kept the compositor and starved it.** Every tick moved the key, so the live pair and
  the bake each restarted on every tick, re-posing the same drawings at ~300 ms a composite; neither ever
  landed while the finger moved, and (145)'s `.live` would not enter a stale pair. The main thread was
  fine — the picture simply never arrived until ~660 ms after release.
- **The folder's Move was already the cheap shape.** Its lifted ink is a bitmap under a Core Animation
  transform (`StrokeCanvasView.updateVectorFloat`, PERFORMANCE item 11's rule) and it follows every
  update in a simulator. What it pays is the lift (~0.38 s on the main thread here) and, between the lift
  and the finger, the baker compositing every frame of the lifted-hole state underneath it (twelve
  frames, ≈780 ms, in this bench) — pictures nothing reads while a float is up. **Not reproduced as a
  per-update lag**; the owner's device may differ, and the next measurement owed is on the device.

### 24.2 The one mechanism

`LiveTransformEdit`: while a transform is under the finger the canvas cuts the frame around the leaves
the edit moves (`[RenderNode].cut(around:)`), composites every band once off the main thread, and
re-poses each moving band per update with a Core Animation transform — the delta between the map its ink
was shown through at the mint and the map the walk resolves now. Nothing the edit changes is
rasterized until release. `FrameBaker.isSuspended` holds for the length of the gesture (the model sets
it), and the bands stay up after release until the result's live pair or bake lands. The box, a take
recorded through it, and a graph node all feed it; a floating piece (a folder's Move, a lasso, a raster
lift) keeps its own latch — the same principle — and shares the baker's hold.

**What is left, with numbers.** The ~7.4 ms per update that remains is the SwiftUI pass a document write
raises — `layers` (and the box's `floatingPiece`) are written on every tick — almost all of it
unattributed body evaluation; §18.7 measured a whole-editor pass at ~35 ms on the owner's iPad 9, so on
the device the box should now be bound by that pass rather than by any render, INFERRED at ~25–30
updates a second. Keeping the live pose off the published model for the length of the gesture (the
vector float's own rule) is the lever if that is not enough — §24.3 pulled it for the graph node, §24.4 for the box. The
first update of a graph drag waits for the bands' one mint (~300 ms here) because the finger lands on
the node and moves almost at once.

### 24.3 The graph node's pass is gone (2026-10-10)

TODO (154), with `recording-20261009-234428.jsonl`: *"The graph editor adjusting move nodes is still
very laggy."* MEASURED in the recording (iPad 9, Release), per two-second window of the drag: 41–72
`updateUIView`/`reconcile`/`bodyTimeline` — one SwiftUI pass per tick — and `mainBusy` 1005–1477 ms,
**20–26 ms of main thread a tick**, of which the named phases explain ~3.5 ms.

**Why.** Each tick wrote the dragged curves through `setPoseChannelTrack`, whose `applyKeyframeState`
and `applyPoseDelta` write six fields of `layers[i]` — six `objectWillChange` — and every view in the
editor observes `CanvasManager`. So a tick was a whole-editor pass: the canvas's `reconcileLayers`,
sandwich key and bake sync, every body, and — because the band's curves are in `TimelineLayoutKey` — a
full timeline rebuild, all for a picture §24's bands already showed without any of it.

**The fix** is §24.2's lever: the drag holds its curves as the pose under the finger
(`CanvasManager.livePose`, not published). The canvas re-poses the bands from it on the tick
(`onLivePoseMoved` → `showMovingBands`, the walk reading the held pose through
`renderTreeAndPoses(…holding:)`), the band draws it (`Content.holding`), and the lift writes it once
through `setPoseChannelTracks` — one undo step — from the same fold (`poseDelta(replacing:of:)`).

**How it was taken.** MEASURED, **Release**, iPad Pro 13-inch M4 simulator (iOS 26.5), 95–98% idle
before each run. The artist's gesture by XCUITest: a rotation node pressed 0.6 s and dragged 40 pt at
20 pt/s — ~70 ticks in 1.98 s. A temporary instrument, not merged, armed `PlaybackTrace` and counted
`objectWillChange` from the drag's first tick to its lift. Two documents: a cold start (one mark, one
transformation layer keyed at 0 and 6) and **the owner's scene** (`evidence-153/1.paintproj`: 2048×1024,
eight layers, two folders, its first transformation layer keyed the same way). Two runs a cell.

| per drag tick | before (`cc46aef`) | after |
|---|---|---|
| `objectWillChange` | **6** | **0** |
| SwiftUI passes (`updateUIView`, `reconcile`, `updateSandwich`, `syncBake`, `bodyDrawing`) | **1** | **0** |
| `bodyToolbars` / `timelineKey` / `timelineRebuild` | 2 / 2 / 1 | 0 / 0 / 0 |
| `viewDraw` | 3 | 1 (the band) |
| main thread, cold start | **9.05, 9.35 ms** | **3.38, 2.93 ms** |
| main thread, owner's scene | **10.87, 10.59 ms** | **4.06, 3.42 ms** |

The lift costs what one tick used to: 7 `objectWillChange` (the commit's six and the edit's end) and
one pass. **What is left** per tick in the simulator is the band's own redraw (0.77 ms on the owner's
scene, every channel re-sampled across the visible width), the coordinator's tick with the canvas's
re-pose inside it (0.50 ms, of which the walk and the band transforms are 0.35 ms), and ~2 ms the
runloop spends outside any named span — touch delivery and Core Animation.
`LiveTransformEditUITests` pins it as a count: the drag follows 37 updates over 2 passes (`passes:` on
`canvas.host`), where it used to raise one per update.

**On the device, INFERRED.** The recording's 20–26 ms against this harness's 10.6–10.9 ms for the same
pass puts this path's iPad 9 at ~2.2× the simulator (§25's ~9× is a different path). At that ratio a
tick is ~6.5–9 ms, inside the 16.7 ms of a 60 Hz frame with room to spare where it was over it. The
band's redraw is the largest named cost left and the first lever if the device says otherwise.

**Not changed:** a *grade's* or a target scalar's node still writes the document on every tick — the
canvas can show those only by compositing the document, so the pass is the price of seeing them change.
A sideways drag's key diamond in the row above the band follows at the lift, with the document.

### 24.4 The Move box's pass is gone too (2026-10-11)

TODO (164), the owner's *"Yes, same mechanism"*: the transformation layer's Move box held the last
per-update pass §24.2 named. Each tick wrote the pose into `layers` (`showContainerPoseLive`) and the box
into the published `floatingPiece` — **3 `objectWillChange` and one SwiftUI pass per update** — and the
gesture kept a copy of the layer (`BoxNudge`'s `LayerPose`) to put back before its commit.

**The fix** is §24.3's lever, one entry point over. The box's gesture (`CanvasManager.boxNudge`, off the
published model) carries its travel; the pose under the finger is held in `livePose` and reaches the
bands through `onHeldPictureMoved`; the overlay lays itself out and is fed `shownFloatingPiece` on a
pass; the lift routes the travel once through `commitContainerPose` as one undo step, from the fold the
held pose came from (`containerPoseMove`). Nothing is written mid-gesture, so nothing is put back.

**How it was taken.** MEASURED, **Release**, iPad Pro 13-inch M4 simulator (iOS 26.5), on a machine
running nothing but this simulator. A temporary instrument, not merged, armed `PlaybackTrace` and counted
`objectWillChange` from the box's touch-down to its lift, and for the second after the lift. The gesture
by XCUITest: §24's box drag, 240 × 60 pt at 120 pt/s after a 0.3 s press (~115 updates in 2.6 s), twice
per run. Two documents: a cold start (one mark, one transformation layer keyed at 0 and 6 by Add Keys)
and **the owner's scene** (`evidence-153/1.paintproj` in the simulator's `Documents/Projects`: 2048×1024,
eight layers, two folders, its `Transform 6` keyed at 0 and 6 the same way). Two runs a cell, two drags a
run. `5c58638` is before.

| per drag (~115 updates) | before (`5c58638`) | after |
|---|---|---|
| `objectWillChange` | **347–350** (3 a tick) | **1** (the touch-down's live edit) |
| SwiftUI passes (`updateUIView`) | **116–118** (one a tick) | **1–2** (the touch-down, the bands' mint) |
| `passes:` on `canvas.host`, the drag and its lift | 117–119 | 2–3 |
| main thread a tick, cold start | **9.05–9.22 ms** | **1.29–1.47 ms** |
| main thread a tick, owner's scene | **9.86–9.98 ms** | **1.29–1.51 ms** |
| the lift (the second after it): `objectWillChange` / passes / main thread | 4–5 / 1 / 15.4–28.0 ms | 3–4 / 1 / 12.6–16.8 ms |

The canvas follows every update either way (`moves:` 112–116 a drag, before and after). **What is left**
a tick is ~1.3 ms the runloop spends outside any named span — touch delivery, the overlay's own layout
and Core Animation — the walk and band transforms being §24.3's ~0.35 ms. At §24.3's INFERRED ~2.2× for
this path, a tick on the owner's iPad 9 is ~3 ms where it was ~20–22 ms.
`LiveTransformEditUITests.testATransformLayersMoveIsDrawnUnderTheFingerOnEveryUpdate` pins it as a count
(≤ 4 passes for the drag), and `LiveTransformEditLogicTests` pins 0 publishes a tick.

**Not changed:** the Duplicate Offset's box shares the gesture but still writes its grade preview each
tick, for the reason above — a grade is shown only by compositing the document — so it keeps the grade
its gesture found and puts it back before its commit (`BoxNudge.foundGrade`). A raster Move's piece
still writes `floatingPiece` per tick: its marching ants are drawn from it.

## 25. A stream on a hidden layer was the busiest thing on an idle iPad (2026-10-10)

TODO (156), from `recording-20261009-234547.jsonl` — 6.85 s, two touches at the very end. The owner:
*"weird lagspikes randomly where I can see the first 16 or so frames turn orange momentarily with 0
input."* The recording's idle windows carried, every two seconds: the main thread ~33% busy
(`mainBusy` 650–685 ms over ~340 run-loop wake-ups), 14 `storeDecode`, 31 `renderLanded`, one
`thumbnailRender`, one `updateUIView`, and a 43–46 ms `observerPhase` spike.

**The cause was the stream, not a loop in the baker.** The owner's scene
(`~/PaintWork/evidence-153/1.paintproj`) holds a stream element on a *hidden* layer in a *hidden*
folder, in a 16-frame cel — the "first 16 frames". `ScreenStreamCoordinator` fed every stream cel
whatever its layer showed: a frame per tick, and after each pause in the computer's motion the settle
(`commitStreamFrames`) moved the cel's `committedVersion` (now `documentVersion`). The dirty sweep read that as an edit to the
cel's span, so the 16 frames went unbaked (orange) and were each revisited (16 `bakeKeyMint`, 31
landings, 14 ring refills), the cel's thumbnail was redrawn, and `objectWillChange` took the whole editor
through a SwiftUI pass — for a picture no frame shows. The layer being hidden is why no frame
re-composited (the key did not move, so each revisit deduped): the cost was all bookkeeping, and it
repeated for as long as the laptop's screen did.

**How it was taken.** MEASURED, iPad Pro 13-inch M4 simulator (iOS 26.5) on the 8-core MacBook, the
owner's scene opened from the gallery, `PlaybackTrace` armed by Record My Actions, no touch for the
whole window. The stream pointed at `tools/stream/fake-streamer.py --pattern` on the Mac, its ffmpeg
stopped for 1.2 s and continued for 1.4 s in a loop so the screen moves and rests like a desktop's.
Windows 10–30 s after the document opened. (The same signature — 14 / 31 / 1 / 16 / 1 per window —
appeared first, once per frame the owner's real laptop sent, when the simulator reached it over the
LAN.) **The device was not measured**; the simulator's main thread is ~9× quicker than the A13's by
the ratio of the owner's recording to the same windows here.

| per two-second window (mean) | before | after |
|---|---|---|
| Release: main thread busy | 74 ms | 9 ms |
| Release: run-loop wake-ups | 139 | 9.5 |
| Release: store decodes / baker landings / thumbnail renders / passes | 10 / 22 / 0.7 / 0.7 | 0 / 0 / 0 / 0 |
| Debug: main thread busy | 65 ms | 7.5 ms |
| Debug: run-loop wake-ups | 136 | 8.8 |

The 9 ms that is left is the recorder's own flush and the XCUITest runner. **The fix is one rule:** a
layer nobody can see (hidden, or inside a hidden folder) is neither fed nor settled, and while no stream
layer is fed the decoder stops announcing frames (`H264StreamDecoder.announcesFrames`) — it still decodes
and still keeps the newest frame, so the pass that shows the layer arms a tick that writes the computer as
it is now. A *visible* stream on a screen that moves and rests is still the live-then-exact design's
cost: MEASURED in the same harness (Debug) with the stream layer and its folder shown, 3–11 real
composites and writes in every two-second window (900–1,700 ms of worker time on the Mac), for as long
as the screen keeps moving and resting. **TODO (162) removed that cost whole**: a stream is reference
(STREAM.md §2.13), no bake contains it, and the settle that re-marked the cel's span is gone — a frame,
visible or hidden, now dirties no frame and raises no pass (`StreamInsertLogicTests`
`testAStreamsFramesDirtyNoFrameAndPublishNothing`).

## 26. The sandwich carries a floating piece, and a guide above the pen stays (2026-10-10)

TODO (160). The owner: *"when I have a drawing guide on the bottom of my drawing disappears if i try to
lasso move. If i also have my drawing guide over the drawing and draw, it again disappears but when I
am drawing brushstrokes."* The drawing guide is the Guide effect (TODO (88)), drawn by the compositor
and nothing else. **Two causes.** A floating piece took the compositor away for the whole move, so the
canvas fell back to Core Animation's flat row, which draws no effect — and every host repainted itself
at the lift. And a stroke's live pair composited the layers above it onto transparency, where the
Guide's lines, which go only over what they sit on, are nothing. **The fix**: the pair is cut around the
hosts that carry a piece (`liveHostRun`, `floatHostLayerIndices`), and where the band above the live
hosts blends or grades (`liveHostsSitBetweenTheHalves`) the rest of the frame is one composite with
their leaves hidden (`[RenderNode].hidingLeaves`) and the hosts draw over it (`LivePairCut.overHost`) —
the stroke joins down into its place when its bake lands. Nothing is composited per dab or per drag
tick, and the over picture is one canvas-sized image where the halves are two.

**How it was taken.** MEASURED, **Release**, iPad Pro 13-inch M4 simulator (iOS 26.5), 96% idle before
the first run. A temporary instrument, not merged, armed `PlaybackTrace` from a stroke's touch-down to
its lift, from a Move-box drag's start to its end, and for the 1.5 s after a lasso float's first latch,
and counted the touch-moves delivered; per tick is the main thread's busy time over the gesture divided
by those. The gestures by XCUITest on a new document with the Guide below the drawing layer and, in a
second document, above it: two strokes of 0.5 of the paper at 200 pt/s (~150 ticks), a rectangle lasso,
Move, and two drags of 0.15 of the paper at 200 pt/s (~44 ticks). Two runs per build; each cell is the
four strokes or drags (the two lifts) of both runs. `f29e2e4` is before.

| main thread | Guide below — before | after | Guide above — before | after |
|---|---|---|---|---|
| per stroke tick (ms) | 2.31–2.99, median 2.65 | 2.19–3.01, median 2.63 | 2.61–3.05, median 2.83 | 2.27–2.97, median 2.53 |
| per lasso-drag tick (ms) | 1.10–2.26, median 2.00 | 1.05–2.25, median 1.71 | 1.20–2.15, median 1.57 | 1.39–2.26, median 2.12 |
| the lift, 1.5 s after the latch (ms) | 37.0, 40.9 | 53.7, 55.9 | 36.4, 36.2 | 45.2, 47.7 |

**Per tick: no change.** Every cell's spread overlaps the other build's, and the two medians move in
opposite directions between the two documents, which is what noise does. Neither gesture's tick touches
the change: a dab stamps the host's scratch and a drag moves a Core Animation transform, whichever cut
the pair is in. **The lift costs the main thread ~10–15 ms more**: the pair's recipe is minted on the
main actor and its landing reconciles once, where the flat row only un-blanked the hosts — and then
re-rendered each one off the main thread, which this column does not count (and drew no effect at all,
which is the report). **Not measured**: the device; the over picture's own composite on `sandwichQueue`
(it replaces the two halves and composites the same leaves once).


## 27. Gap closing is a cut, not a re-run — the slider tick fell from ~32 ms to ~2.5 ms (2026-10-10)

TODO (158). Gap closing was a morphological close (two jump floods, a dilate and an erode) ahead of a
GPU scanline flood, and every value of the slider re-ran all of it. It is now `FillBasins`: one distance
map and one watershed per press, from which each slider value is a union-find over the merge tree and a
table lookup on the GPU (`basinRegion`). The watershed is also the flood — the GPU scanline flood and the
lasso's barrier pass are deleted — and the distance map is capped at what the slider's top can read
(`FillBasins.ceiling`), so the deep interior of a big fill is one plateau.

**How it was taken.** MEASURED, **Release**, iPad Pro 13-inch M4 simulator (iOS 26.5), machine 95–97%
idle, `FillGapClosingBench`: `MetalFillSession` on a 2048×1024 buffer (the size a bucket window grows to
on the owner's document) holding a 600 px box with a 6 px opening. A press is a fresh session's first
`fill`; a tick is each later `fill` with only Gap Closing changed (9…39 px). Five presses and 55 ticks per
scene; both scenes' plain fills are the whole page, since the box leaks at 0. `c89d8a5` is before.

| per call (ms, median) | tapped inside the box — before | after | tapped on the open page — before | after |
|---|---|---|---|---|
| press | 39.4 | 48.8 | 34.5 | 45.8 |
| slider tick | 34.7 | 3.2 | 30.0 | 2.0 |

**The tick is what the slider feels, and it is 11–15× cheaper.** The press costs ~10 ms more: the
watershed over 1.7 M open pixels is ~25 ms on the CPU where the deleted flood and second jump flood were
~30 ms on the GPU, and the distance map's own jump flood is kept. Profiled before the cap and the
raw-buffer rewrite, the watershed alone was 63 ms; the cap took a big open fill's to ~24 (standalone,
`swiftc -O`, MEASURED). **Not measured**: the device, where the CPU half is likely the larger share; a
press on an enclosed shape inside the first 1024² window, which covers half the pixels.

## 28. A fill slider's tick is a render and nothing else (2026-10-11)

TODO (157), with `recording-20261009-235645.jsonl`: *"The gap closing slider in the fill tool is being
janky for some reason."* MEASURED in the recording (iPad 9), per two-second window of the drag:
`mainBusy` 718–1498 ms, 5–7 `bakeComposite` and 5–10 `sandwichComposite` off the main thread, 46–112
`storeDecode` of which 34–83 **on** it (`ringMiss`), 38–113 `updateUIView`.

**Why.** The slider's value was `@Published` on `CanvasManager`, which every view in the editor observes,
so each tick was a SwiftUI pass; and each render wrote its picture into the cel (`Cel.fillPreview`), so
each tick was also a document change — a new bake key, a re-bake, a re-minted live pair, a thumbnail, and
the canvas at rest reading the new bake back off the store with an LZ4 decode on the main thread.

**The fix.** The slider values live in `FillSettings`, observed only by the two views that draw them;
the picture lives off the document in `CanvasManager.liveFill`, reaches the fill's host through
`onHeldPictureMoved` (§24.3's closure, generalised), and the host stays live while a fill is up
(`heldHostLayerIndices`, the float hosts' set, generalised). The commit writes the document once.
`Cel.fillPreview` is deleted, and with it a tier of `PixelOps`, the thumbnail and every cache key.

**How it was taken.** MEASURED, **Release**, iPad Pro 13-inch M4 simulator (iOS 26.5), 96–97% idle. A
temporary XCUITest, not merged: a new document with its layer set to Multiply (so the canvas rests on the
baked frame, as the owner's did), a square with a gap, the Action Recorder on, a fill tapped inside with
Gap Closing at 0, then the Fill panel's slider dragged across its track and back at 80 pt/s (~10 s). The
windows below are the recorder's, during the drags. `197fb34` is before.

| per 2 s of drag | before | after |
|---|---|---|
| `mainBusy` | 1375–1577 ms | 515–914 ms |
| `updateUIView` (one per SwiftUI pass) | 112–116 | 0 |
| `bakeComposite` / `sandwichComposite` (off main) | 5–10 / 18–20 | 0 / 0 |
| `storeDecode`, on main | 73–115, 36–99 | 0 |
| across both drags: `passes:` / `rebuilds:` / `moves:` on `canvas.host` | 477 / 74 / — | 0 / 0 / 74 |

**What is left** is the slider itself: the same drag over a fill that is not adjustable (so nothing
re-renders) costs 685–711 ms a window in this harness — touch delivery, the panel's own redraw and Core
Animation — so the fill's share of a tick is ~1.5–2 ms, down from ~6–7.5 (INFERRED from the two
differences at ~114 ticks a window). `FillSliderLiveUITests` pins it as counts: the picture follows the
drag (`moves:`) with at most 2 passes across it, where each tick used to be one. **Not measured**: the
device. The preview was still a window-sized image handed to Core Animation per tick; §34.1 draws it into
a surface pair instead.

---

## 29. A live element edit was a document write per tick, and the render server died of the pictures (2026-10-12)

TODO (173), with `JetsamEvent-2026-10-12-014605.ips` and `-014655.ips` and
`recording-20261012-014643.jsonl` (owner's iPad 9, build `6bccc68`): *"just recorded a crash … used the
select edit tool on some fills, and changed the color around a bit."*

### 29.1 What the reports say, and what they refute

**The process jetsam killed is `backboardd`, not the app.** Both reports carry `reason:
per-process-limit` on `backboardd` — the render server — at **1,940 MB** (118,400 pages, an instance
eight days old) and **1,993 MB** (121,637 pages, an instance *50 seconds* old, started by the respring
the first kill caused). PaintSoftware stood at 1,299 MB and 1,057 MB, never the process killed, with a
lifetime peak of 1,833 MB in the first report. A black screen and a respring is what the owner calls a
crash; §21 is the same death by another door (four `backboardd` reports at 1,940 MB while a stream
played).

**It is not an accumulation.** The second `backboardd` went from nothing to its limit inside 50 s of
life, ~35 s of which the app had been up and ~12 s of which the recording covers: one Select, one loop,
one picker, two drags of the hue ring. The recording's last two-second window reads like §28's *before*
column — `sandwichComposite` ×4 (up to 472 ms), a 1,218 ms `bakeComposite`, 25 `storeDecode`s on the
main thread, `mainBusy` 1,057 ms, 20 SwiftUI passes — on a **4096² document** (`canvasW/H` in the
header; the owner's default is 2048×1024, a sixth the area).

**The brief's suspects, refuted.** (157)'s held fill picture is the *template* for the fix, not the
cause: nothing in a Select recolour calls it. (158)'s `FillBasins` is built per *press* and there is no
press. (160)/(165)'s live pair is engaged by the edit (below) and minted once. (161)'s versions are not
read. **Nothing in the app leaks**: every run below ends at its starting footprint.

### 29.2 The mechanism

`previewSelectionEdit` (and the gradient panel's tick) wrote the document through `restoreElements` on
every tick — TODO (42) had made that write cost *the selection's rectangle* (§11.11f, §11.11g), and left
it a write. A document write is a new version, so each tick was a SwiftUI pass, a new bake key and a
re-bake, a re-minted live pair (two canvas-sized halves), a re-built onion skin — the Behind ghost is cut
around the current layer's ink, and that ink's key is the cel's version — a debounced thumbnail, and, in
the host, a region repair whose result is **a fresh canvas-sized `CGImage` as layer contents**: 64 MB at
4096², handed to Core Animation as fast as walks finish. §28 measured the same shape for a fill slider at
2048². Ten ticks a second for as long as a finger is on a picker is hundreds of MB a second at 4096².

**MEASURED, Release, iPad (9th generation) simulator (iOS 26.5), `PlaybackProbe -probeMode recolour`**
(new with this item): a 4096² document of five vector layers × two frames, the iPad 9's 192 MiB
`CompositorBudget` (`-probeBudgetBytes`), six fills on layer 1, the whole canvas lassoed, Select's Colour
session driven through the shipped verbs for 100 ticks 80 ms apart (the interval the owner's drag
delivered). A temporary swizzle of `UIImageView.image`, not merged, counted every image of 4 MB or more
handed to Core Animation. Footprint is `phys_footprint` sampled each tick; "growth" is the peak over the
session minus its value when the session opened. **The machine was shared with other sessions and
simulator runs** (5–50% idle across the runs; `before` is the run-to-run spread of two takes, which is
why it is a range), the figures are about magnitudes, and a loaded host moves the *before* column more
than the *after* one because the before column is the one doing the work.

| 100 ticks, 4096² | footprint growth over the session | canvas-sized images handed to Core Animation | `bakeComposite` / `sandwichComposite` / `onionComposite` / host renders landed |
|---|---|---|---|
| blending layer (the owner's shape), onion on — before | **+740 to +1,000 MB**, peak 1.52–1.76 GB | **55–68, 1.07–1.29 GB** | 7–9 / 10–11 / 76–84 / 85–95 |
| the same — after | **+237 to +242 MB**, peak 0.96–1.03 GB | **7, 373 MB** | 1 / 2 / 1 / 5 |
| blending layer, onion off — before | +730 to +1,020 MB, peak 1.48–1.73 GB | 2–3, 134–201 MB (the host is blanked; the pair is what changes) | 5–9 / 8–13 / — / 7–11 |
| the same — after | +188 to +213 MB, peak 0.94–0.97 GB | 6, 356 MB | 1 / 2 / — / 4 |
| no blending layer, onion on — before | +384 to +493 MB, peak 0.89–1.01 GB | **64–153, 4.0–7.6 GB** | 1–9 / — / 40–78 / 142–190 |
| the same — after | **0 MB**, peak 0.51–0.58 GB | **3, 105 MB** | 1 / — / 1 / 4 |
| no blending layer, onion off — before | +550 to +795 MB, peak 1.02–1.38 GB | **88–100, 5.9–6.7 GB** | 4–10 / — / — / 106–113 |
| the same — after | **0 MB**, peak 0.55–0.59 GB | **2, 88 MB** | 1 / — / — / 3 |

(One of the five before takes on the blending layer with onion on ran while the host was loaded and read 2
images and 35 onion composites; it is left out of the first row's ranges.)

The after column's counts are *per session, not per tick*: a 400-tick session on the blending layer
reads **7 images, 373 MB, +242 MB, peak 1.03 GB** — the same as 100 — where the before column's 400-tick
run reached a **2.0 GB** peak with 187 onion composites, 20 sandwich composites and 11 bakes. The 240 MB
the blending document keeps over the session is INFERRED to be the live pair, which has to exist for the
active layer's host to be drawn between its halves: canvas-sized pictures minted once at the session's
open.

**What this does not show, and the simulator cannot.** The render server's side — the pictures in
`backboardd` — is out of process there (§9 item 5, §21). The device's `backboardd` growth is INFERRED
from the reports and the count above: 1,940 MB is about 23 pictures at 4096²'s 64 MB plus its third again for
the mipmap chain `.trilinear` costs, and the before column hands it 55–153 inside a drag. The device
figure is the one measurement this item does not have.

### 29.3 The fix — the fill slider's shape, applied to the other slider

An element edit is **held off the document** (`CanvasManager.liveElementEdit`, `holdElementEdit`): a tick
moves the held list and tells the canvas (`onHeldPictureMoved`), and the commit writes the cel once, as
one undo step. `ElementEditSession`'s four verbs — begin, hold, commit, revert — are the one seam the
Select panel and the gradient panel share, so both are fixed together. The host draws the held list in a
**window** (`StrokeCanvasView.showHeldEdit`): the base is punched out under it exactly as a vector
eraser's stroke punches it, and a `WindowSurfaceView` — `StreamSurfaceView`, generalised — draws the
cel's content in that rectangle off the main thread, into one of two `IOSurface`s the render server maps
once. A tick therefore allocates no picture and hands Core Animation nothing; the document's version does
not move, so no bake, pair, onion skin, thumbnail or SwiftUI pass is asked for until the lift.

Three decisions the measurement forced:

- **The window is cut once, for the widest the control can make the ink** (`SelectionEditKind.widest`),
  because a window that grew with a Size drag would remake its surfaces mid-gesture and blink. The
  rectangle is `VectorCanvas.editWindow` — `restoreDamage`'s answer for the same swap, read without
  making it — so it is exactly the rectangle the commit's region repair will redraw.
- **Pixel-exact, asserted off two independent walks.** `LiveElementEditLogicTests` draws the window with
  `drawEditWindow` and renders the written list with `render()`, and requires them equal inside the
  window and the standing picture already equal outside it. A window cut one pixel short, or drawing
  only the edited ids, goes red.
- **Landing is held ink.** At the lift the window's picture goes up as an `UnlandedInk` picture in the
  same main-thread turn the surface comes down, and retires when the render of the written list lands
  (`SelectionEditLiveUITests` slows that render to three seconds and reads the screen).

**One frame the picture cannot be shown on**, stated rather than hidden: where an animation group's pose
moves part of the cel somewhere the layer's own pose does not, the window's picture would sit in the
wrong place. The edit is then held with no window — nothing moves under the finger, a banner says *"A pose
moves part of this drawing, so the change shows when you let go"* (`CanvasNotice.Kind.editShownOnRelease`),
and the change lands at the lift as one step. A cel posed as one is shown.

### 29.4 What a tick and a picture cost now

MEASURED, `SelectionEditBench` (retargeted from §11.11g's display model to the shipped path), Release,
iPad Pro 13-inch M4 simulator, 2048×1024, §11's fixture, 180 ticks of the Size slider 16 ms apart over
fifty strokes, shared machine:

| n strokes | tick, main thread (median / max) | window draw, off main (median / max) | window | commit write | the one repair render |
|---|---|---|---|---|---|
| 200 | 0.1 / 2.7 ms (was 1.1 / 44.6) | 81 / 428 ms | 45% of the canvas | 1.3 ms | 86 ms |
| 2000 | 0.9 / 7.2 ms (was 5.9 / 8.2) | 511 / 2,744 ms | 30% | 7.2 ms | 505 ms |

The window draw is the walk §11.11g measured (81 and 547 ms, rectangles of 48.5% and 32.7%) — the same
pictures at the same rate, now into a surface instead of a canvas-sized image — so the artist's frame
rate under the finger is unchanged and what is gone is everything the frame cost *around* it.

### 29.5 What is left

- **The picker the edit is driven from cost more per tick than the edit did** — §31.
- **The other slider-shaped edits wrote the document per tick too.** The effect bar and the layer panel's
  Opacity and transform-mode sliders hold now (§30, §30.5, TODO (179)), and so do the text panel, the text
  box's drags, a lifted bitmap's Move box and a smart shape's handles (§32); mask tuning is (35)'s.
- **The device.** The fix is measured by what the app hands Core Animation, not by what `backboardd`
  holds; the iPad should run `-playbackProbe -probeMode recolour` (arguments in `PlaybackProbe`'s header)
  and the owner's own document is the check.
- **The at-rest working set is large on a 4096² document**: ~0.5–0.8 GB of the app's footprint before any
  edit (ten 64 MB bitmaps resident in `vmmap`), against the iPad 9's 3 GB. Nothing here changes it, and
  the 4096² canvas is the owner's choice. BUGS.md's 2026-10-10 hang reports — the layer panel's reload
  blocked at 83–89% memory pressure — are consistent with that working set on a busy device; this item
  does not touch them.

## 30. An effect slider holds its grade, and the canvas composites the whole frame from it (2026-10-12)

TODO (179), commits 1–4: one scheduler for every live re-update (`LatestWins`: newest request wins, one job
in flight, the landing before the next mint), one held slot (`CanvasManager.liveEdit`), and the effect
parameter sliders as its first new user. A tick holds the value (`holdEffectParameter`) and writes nothing;
the canvas composites the whole frame with the held grade resolved in (`makeFrameRecipe(holding:)`, at
`.liveComposite`, on `sandwichQueue`) into a canvas-sized `IOSurface` pair over everything it draws; the lift
routes the value once (`commitHeldGrade`) and the held frame stays up until the bake of the written grade
lands (`HeldFrameLanding`). Built at full detail — RENDER §2.12's "the knob is the truth" — on the
orchestrator's answer to the assessment's one owner question, to be measured first and asked again.

### 30.1 Before and after

**MEASURED, Release, iPad (9th generation) simulator (iOS 26.5), `PlaybackProbe -probeMode effect`** (new
with this item): five vector layers × two frames, a Brightness / Contrast effect layer over them and
selected, the iPad 9's 192 MiB `CompositorBudget` (`-probeBudgetBytes 201326592`), the onion skin on, the
Brightness slider driven through the bar's own verbs for 100 ticks 80 ms apart (an 8.5 s drag). *Before* is
the branch's parent (`4bd4edd`) with the same probe mode driving the verbs that build shipped — a write per
tick (`applyEffectParameterEdit`) inside the bar's bracket; *after* is `71e9760` — `b428e90` as merged but
for the bound on the surface's in-use wait, 100 ms then and 500 ms now. A temporary swizzle of
`UIImageView.image`, not merged (§29's), counted every image of 4 MB or more handed to Core Animation.
Footprint is `phys_footprint` sampled each tick; "growth" is the drag's peak minus its value at
touch-down. "Composites" are the pictures the canvas could show during the drag — bakes before (the effect
layer selected has no live pair, so the canvas stands on the bake), held frames after — counted per span in
the drag's interval (`PlaybackTrace`'s per-interval counts, also new). Two takes each.

| 100 ticks over 8.5 s | footprint growth over the drag (peak) | canvas-sized images to Core Animation | composites landed (rate) | SwiftUI passes / store decodes | main thread busy |
|---|---|---|---|---|---|
| **4096²** — before | +617, +650 MB (1.29, 1.38 GB) | **13, 13 — 872 MB each take** | 9 bakes (1.06/s) | 100 / 114 | 1.11 s |
| **4096²** — after | +570, +757 MB (1.25, 1.50 GB) | **1, 1 — 67 MB** (the lift's bake) | 10 held frames (1.18/s), ~0.95 s each | 0 / 0 | 0.19, 0.20 s |
| **2048×1024** — before | +77, +100 MB (324, 339 MB) | **100, 99 — 838, 830 MB** | 54 bakes (6.35/s) | 100 / 290 | 1.49, 1.17 s |
| **2048×1024** — after | **+19, +19 MB** (249, 249 MB) | **1, 1 — 8 MB** | 100 held frames (11.7/s — every tick), ~12 ms each | 0 / 0 | 0.42, 0.47 s |

How idle the machine was (`top`, at each run's start and end): every 4096² run 71–82% idle. At 2048×1024 the
first *before* take ran at 72–80% idle; the second *before* take and both *after* takes ran beside another
session's UI tests at 10–30% idle, so their rates and main-thread figures are a loaded host's — the after
column still rendered every tick.

### 30.2 What it says

- **At the owner's 2048×1024 the preview is every tick** — 11.7 a second against the drag's 12.5 — where it was
  the bake's 6.35, each bake a write, an encode and a main-thread decode. The drag hands Core Animation one
  canvas-sized picture instead of a hundred, and the app grows by 19 MB instead of 77–100. MEASURED.
- **At 4096² the rate is the composite's, before and after: about one picture a second.** One full-detail
  composite of the frame under the 192 MiB budget is ~0.95 s on this host, and the bake was the same
  composite plus a write. What the hold takes away there is the per-picture traffic — 13 canvas-sized pictures
  (872 MB) to the render server become one, 100 SwiftUI passes and 114 store decodes become none — not the
  wait. MEASURED.
- **At 4096² the app's own footprint does not fall; it moves within its spread** (+570 to +757 MB against
  +617 to +650, a peak up to 1.50 GB against 1.38). The held frame's two surfaces are 128 MB at 4096² (INFERRED,
  2 × 4096² × 4 B) and its composite has the bake's working set; the bake's images are what the before column
  paid instead. Assessment risk 1, confirmed. What falls is what reaches the render server, which is what
  killed `backboardd` in §29 — INFERRED to be the figure that matters on the device, and not measurable here.
- **Reduced detail while dragging** (the assessment's §8, option 2) is the lever for the 4096² rate: a quarter
  of the pixels is roughly four times the rate and a quarter of the surfaces, INFERRED from the area. The
  owner ruled it for big scenes; §30.4 is the measurement, and the rate was 22 times, not four.

### 30.3 What it does not show

- **The device.** As §29: the render server's side is out of process in the simulator, and the iPad's
  composite is slower than this host's. `-playbackProbe -probeMode effect` runs on the iPad as it is.
- The onion skin off, and a take — a slider recorded while the scene plays shows the held frame at each frame
  it is minted on. The Opacity slider is §30.5.

### 30.4 Half detail on a big scene — the owner's ruling, measured (2026-10-13)

Read on §30.2, the owner ruled *lower detail only on big scenes* (RENDER.md §2.12's one exception): above
twice 2048×1024 the held frame is drawn at half a side while the finger is down (`DragPreviewDetail`,
`RenderSizing.dragPreview`), its effects' pixel lengths halved with it, and the lift lands the bake at full
detail. **MEASURED** as §30.1 — Release, iPad (9th generation) simulator, `-probeMode effect -probeLayers 5`,
192 MiB budget, onion on, 100 ticks 80 ms apart — with `surfaceBytesPeak` new in the probe
(`WindowSurfaceView.residentBytes`, the held frame's pair being the only surfaces up). *Before* is `ddfd6ec`
(full detail, the probe's surface count added); *after* is this change. Two takes each, alternated, every run
80–84% idle at its start and 95% at its end.

| 4096², 100 ticks over 8.5 s | held frames landed (rate) | one composite | surfaces held | footprint growth over the drag (peak) | main thread busy |
|---|---|---|---|---|---|
| full detail — before | 9, 9 (1.05/s) | 999, 945 ms | **128 MiB** | +767, +807 MB (1.48, 1.45 GB) | 190, 196 ms |
| half detail — after | **100, 100 (11.7/s — every tick)** | **45, 43 ms** | **32 MiB** | **+0, +0 MB** (0.71, 0.64 GB) | 284, 290 ms |

- **At 4096² the preview now keeps up with the finger**, as 2048×1024 did — 22 times the composite rate, not
  the four times a quarter of the pixels predicted (§30.2, INFERRED), because a 2048² frame fits the 192 MiB
  budget whole where a 4096² one is composited in strips (RENDER §3.8). MEASURED.
- **The drag no longer grows the app**: the full-detail composite's working set was the +0.8 GB; a half-detail
  one fits inside what the touch-down already held. The surfaces are a quarter (32 against 128 MiB). MEASURED.
- **Main-thread busy rises with the rate** — 100 landings and mints instead of 9 — to ~34 ms a second.
- **The lift** is unchanged: the two frames' bakes land 1.3 s apart after it in both columns (2,525–2,935 ms
  of `bakeComposite`), and the half-detail frame stays up until the first does (`HeldFrameLanding`).
- At or below the threshold nothing changed — 2048×1024 and the picker's default 2048² draw at full detail.

### 30.5 The Opacity slider holds too (TODO (179) commit 6, 2026-10-13)

A layer's Opacity slider wrote the document on every tick (`applyTargetChannelEdit` inside the rail's
touch-down bracket). It holds now (`holdTargetChannel`) and writes once at the lift; where the compositor
draws the canvas the held frame is composited from it (lane F, at half detail above the threshold), and where
Core Animation does it is the host's alpha. **MEASURED** with `-probeMode opacity` (new): Release, iPad
(9th generation) simulator, five vector layers × two frames, the second layer Multiply (`-probeGraded`, so the
compositor draws the canvas) and dragged, 192 MiB budget, onion on, 100 ticks 80 ms apart. *Before* is
`f6586c9` (commit 5) with the same probe mode driving the rail's old verbs, not merged; *after* is commit 6.
Every run 68–74% idle at its start.

| 100 ticks over 8.5 s | pictures of the drag (rate) | per-tick work besides | footprint growth (peak) | main thread busy |
|---|---|---|---|---|
| **4096²** — before (two takes) | 10 bakes (1.2/s), 20 live pairs | 100 SwiftUI passes, 100 onion composites, 129 store decodes | +768, +845 MB (1.65, 1.73 GB) | 1.29, 1.28 s |
| **4096²** — after (two takes) | **100 held frames (11.7/s — every tick)**, 55 ms each at half detail | none | **+11, +19 MB** (0.89, 0.90 GB) | **0.10, 0.10 s** |
| 2048×1024 — before | 100 live pairs (every tick), 56 bakes | 100 passes, 100 onion composites, 318 store decodes | +93 MB (0.33 GB) | 1.59 s |
| 2048×1024 — after | 100 held frames (every tick), 15 ms each | none | +15 MB (0.25 GB) | 0.32 s |

- **At 4096² the fade now follows the finger** instead of the bake's one picture a second, and the drag no
  longer grows the app by ~0.8 GB; the held frame's surfaces are 32 MiB (half detail), 16 MiB at 2048×1024.
- **At 2048×1024 the canvas already followed every tick** — by re-minting the live pair, re-baking, decoding
  and rebuilding the onion skin each time; all of that is gone, and the main thread does a fifth of the work.
- Not measured: the canvas-sized pictures handed to Core Animation (§30.1's swizzle was not re-run).

### 30.6. Physical iPad baseline before the queued build (2026-10-14)

**MEASURED**, owner’s iPad9 (`iPad12,1`, iOS 26.6.2), installed Release `7cf3245`
(build stamp 2026-10-13T11:56:24Z). Owner saved the scene and unlocked the device. `tools/probe-run.sh`
ran `-probeMode effect`, five layers, two frames, 100 ticks 80 ms apart, onion on,
`-probeBudgetBytes 201326592`. Both initial bakes completed; each process exited 0 with no failed bakes.
This build predates half-detail previews; its probe supports only playback/edit/recolour/effect.
Unknown modes silently select playback, so opacity/shape/fill must wait for the updated build.

| Canvas | Held preview composites during 100 changes | Editor passes (whole measured run) | Bake composites (whole run) | App footprint growth / peak |
| --- | ---: | ---: | ---: | ---: |
| 4096×4096 | 9 | 2 | 1 | 612 MB / 1541 MB |
| 2048×1024 | 100 | 2 | 2 | 119 MB / 304 MB |

The whole-run counts include opening/closing the hold and final bake; they are not per-tick publishes.
These are one take per size, not an after-build comparison. Reports are preserved at
`~/PaintWork/s49-device-probes/playback-s49-7cf3245-effect-4096-20261014-103113.json` and
`playback-s49-7cf3245-effect-2048x1024-20261014-103217.json`. The matching effect fixture and new opacity/shape/fill modes were completed in §30.7.

### 30.7. Physical iPad completion of the held-control checks (2026-10-15)

**MEASURED**, the same physical iPad9 (`iPad12,1`, iPadOS 26.6.2), Release `f813346`
(app source `840d68a`, build stamp `2026-10-15T04:07:09Z`). The automatic re-sign log records this
commit installed at 01:08 Toronto; the owner trusted its developer and reconfirmed the scene saved
and device unlocked before these runs. No new app was installed for this measurement.

`tools/probe-run.sh` ran six fresh processes, each with 100 requested changes 80 ms apart, two frames,
one stroke per cel, onion on and a 201326592-byte texture budget. Effect/opacity/shape used five layers;
fill used three. Only opacity used `-probeGraded`. Every JSON confirms the intended operation, initial
bake completed, zero failed bakes and no trace overflow; every process exited 0.

| Control | Canvas | Held preview composites | Editor passes, whole trace / drag | Bake composites | App footprint growth / peak (MB) | Peak surface bytes (MiB) |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| effect | 4096×4096 | 99 | 2 / 0 | 1 | 466.8 / 801.4 | 32.0 |
| effect | 2048×1024 | 100 | 2 / 0 | 2 | 71.2 / 302.0 | 16.0 |
| opacity | 4096×4096 | 100 | 2 / 0 | 2 | 34.4 / 827.4 | 32.0 |
| opacity | 2048×1024 | 100 | 2 / 0 | 2 | 31.7 / 347.4 | 16.0 |
| shape | 4096×4096 | not counted | 2 / 0 | 1 | 279.2 / 741.4 | 128.0 |
| fill | 4096×4096 | not counted | 2 / 0 | 1 | 445.0 / 853.6 | 38.9 |

The matching effect baseline in §30.6 produced 9/100 pictures at 4096² and 100/100 at 2048×1024.
The updated large-scene half-detail preview produces **99/100**; the normal-size preview remains
**100/100**. Both versions have two whole-trace editor passes. Large-scene peak app footprint is
1541→801 MB in these takes. This is one take per build/size, not a throughput ratio or leak claim.

The whole-trace memory proxy includes scene construction, cache warmup, initial/final bakes and
settling; its growth is not growth during the drag alone. Shape/fill surface presentations and images
handed to Core Animation are not instrumented by this installed probe, so their picture counts are
**not measured**, not zero. Their 100-change operations did complete, with zero editor passes in the
drag interval. There is no physical before-build opacity/shape/fill comparison: the old installed
probe did not support those modes. The earlier simulator image-count evidence remains in §32/§34.1.

Raw reports, exact arguments and compact derived summary:
`~/PaintWork/s49-device-probes/README-after-20261015.md`, `s49-after-device-summary.json`, and the six
`playback-s49-f813346-after-*-1015*.json` reports. This completes (179)'s outstanding physical checks.

## 31. A colour picker's tick rebuilt the whole picker, and the Wheel's shading was 14,400 rectangles (2026-10-13)

TODO (183), `recording-20261012-173827.jsonl` (the owner's iPad 9, build `95e5507`, canvas 2668×1644):
Select → Fill → Edit → Colour, a drag on the picker's inner shape from 4.35 to 6.52 s. Its `mainThread` line
for 4.01–6.02 s reads `mainBusy` **1,467.81 ms** (max 182 ms) over `n=220` turns, and names nothing but
`sourcePhase`, `observerPhase` and `caCommit`: **no `bodyDrawing`, no `updateUIView`** — the editor was not
asked for a pass. §29's `-probeMode recolour` had put the held edit's own tick at 79 ms over 34 ticks, so
the 1.4 s was INFERRED to be the picker redrawing itself, which nothing timed. It was; and it was three
things, not one.

### 31.1 Where the main thread went — MEASURED

**Method.** iPad (9th generation) simulator (iOS 26.5), landscape, **Release**, a new 2048×2048 document
with the Select flow of the recording (red brush → Rectangle → loop → Fill → Edit → Colour swatch → picker).
The drag is **one continuous synthesised touch** (`fingerStroke`, ten seconds, ~53 ticks a second — the
rate the recording's drag delivered) circling inside the shape, so a count is of a real gesture and not of
taps; the action recorder is on, as in the owner's recording. `/usr/bin/sample` at 1 ms on the app's
main thread names the cost (**`xctrace record --attach` to a simulator process hung on this host, with
and without `--device`**; `sample` is a sampler of the same kind). It inflates wall time, so every
**ms/tick below is from an unsampled run** and the samples are for shares only. An XCUITest runner is
attached, which makes SwiftUI build accessibility identities and costs ~8% of the samples (`ccessibility`
frames) that the owner's iPad does not pay; it is in every column, before and after.

| main thread, 4,886 samples, Select → Classic square, before | share |
|---|---|
| idle (`mach_msg2_trap`) | 44% |
| SwiftUI view-graph update | **38%** — of it `CanvasContextMenu.body` 7% (`swift_getTypeByMangledName`, resolving type metadata, 9%), `onLongPressGesture` 4%, `ForEachChild` 4%, `PaletteSwatchGrid` 3% |
| Core Animation commit | 16% |
| the hex `UITextField` | 4% |
| the held edit's own tick (`previewSelectionEdit`, `holdElementEdit`, `heldPictureMoved`) | **0.8%** |

| main thread, 4,736 samples, Select → Wheel (the triangle), before | share |
|---|---|
| idle | 3% |
| Core Animation commit | **69%** — of it RenderBox rendering the display list (`RB::RenderFrame` 33%, one `Fill::Color` primitive for each of the 14,400 rectangles) |
| the `Canvas` closure (`HSLTriangle.body`, inside `CanvasDisplayList.updateValue`) | 15% |
| SwiftUI view-graph update | 26% |

1. **A tick rebuilt the whole panel.** `hue`/`saturation`/`brightness`/`alpha`/`hexText` were five `@State`s
   on `ColorPickerPanel`, and a write to any `@State` re-evaluates the body of the view that owns it. The
   body's own cost is nothing (`bodyColorPicker`, 0.1 ms) — what it *constructs* is the cost: the Recent
   grid and the selected palette, thirty-odd swatches each carrying a `canvasContextMenu` (its own
   `canvasPresentation`, anchor preference and long-press), then the hex field and the layout of all of it,
   at 1.3–1.4 panel bodies a tick.
2. **The Wheel's shading was re-issued whenever the triangle's body ran.** `HSLTriangle` drew a
   120 × 120 grid of `context.fill` calls from a `Canvas` closure — every tick of a drag *on the triangle*,
   though only the hue changes the shading. It is also the one that makes single turns long — 316 ms on this
   host against 12 ms for the square — and the owner's longest turn was 182 ms (§31.3).
3. **The brush's colour panel is rebuilt by its host on every tick** (`brushColor` is `@Published` on
   `CanvasManager`), so (1) applied there too and, with it, a whole-editor pass a tick (§31.4).

### 31.2 The fix

`PickerColor` (`Models/PickerColor.swift`) is an `@Observable` class holding the one colour, and the panel
holds it and **reads nothing from it**: the shapes, the swatch pair, the hex field and the opacity row each
read what they draw in their own bodies, so a tick re-evaluates those and the rest of the picker stands
still. Each shape is split into the part that draws the colour (marker, hue-tinted fill) and the part that
does not (the ring's band, the gesture, the frame). The Recent grid and the palette are `Equatable`
sections, so a host that rebuilds the panel every tick still does not rebuild thirty swatches. The Wheel's
shading is a 128 × 128 bitmap (`ColorMath.triangleShadingPixels`: HSL's own corner blend, three
multiply-adds a pixel) clipped by the true vector triangle and turned by the GPU — made once per tick of a
drag on the ring and **never** for one on the triangle. Nothing is throttled: the seam the Select picker
writes through is §29's held edit, unchanged, and it was never the cost.

`ColorPickerPasses` counts what the picker evaluated, process-wide, and `canvas.host`'s label publishes it
(`pickerTicks:`, `pickerPanel:`, `pickerSections:`, beside `rasterizes:`). `ColorPickerLiveUITests` bounds
it from a new document: across ~270 ticks of a drag on Select's Colour the panel's body ran ≤ 3 times,
the grids 0, the editor was raised ≤ 3 passes, and the fill ended as the colour the picker's swatch shows;
on the Wheel and the brush's panel the grids are rebuilt 0 times. Mutation-tested: the panel reading the
colour turns the Select test red (393 bodies across 268 ticks); the sections' `==` returning false turns the
brush and Wheel tests red (534 and 704 grid rebuilds); a tick that never reaches the host turns all three red.

### 31.3 Before and after — MEASURED

**MEASURED, Release, iPad (9th generation) simulator, M1 Pro host.** Each cell is a range over the takes of
that build (two to three: the first at 57–77% machine idle, the other two beside other sessions' UI runs at
14–57% idle — the ratios are the same in all of them). *Before* is `939f9e0` (this item's first commit — the
instrumentation, the parent's picker); *after* is this item. Each take is one ten-second continuous drag, of
which the app can be handed at most ~573 ticks; the main-thread figure is the recorder's `mainBusy` over the
two-second windows wholly inside the drag, per tick delivered. An idle picker open costs 10–20 ms a second.

| the drag | main-thread ms per tick | ticks delivered of ~573 | panel bodies a tick | Recent + palette rebuilds a tick | editor passes a tick |
|---|---|---|---|---|---|
| **Select** → Classic, the square | **8.8–11.8 → 5.2–5.6** | 470–573 → 555–573 | 1.44 → 0 | 1.44 → 0 | 0 → 0 |
| Select → Classic, the hue ring | 8.6–10.2 → 5.6–5.8 | 512–573 → 512–573 | 1.29 → 0 | 1.29 → 0 | 0 → 0 |
| **Select** → Wheel, the triangle | **23.1–24.7 → 5.5–5.8** | 417–445 → 471–558 | 1.39 → 0 | 1.39 → 0 | 0 → 0 |
| Select → Wheel, the hue ring | 23.5 → 5.6–5.7 | 432–440 → 557–573 | 1.27 → 0 | 1.27 → 0 | 0 → 0 |
| **Brush** → Classic, the square | 12.8–15.5 → 11.9–12.9 | 561–573 → 564–573 | 1 → 1 | 1 → 0 | 1 → 1 |
| Brush → Classic, the hue ring | 11.9–13.9 → 7.9–8.4 | 558–573 → 562–573 | 1 → 1 | 1 → 0 | 1 → 1 |
| Brush → Wheel, the triangle | 27.6–31.1 → 12.1–13.7 | 347–379 → 538–558 | 1 → 1 | 1 → 0 | 1 → 1 |
| Brush → Wheel, the hue ring | 29.4–30.4 → 12.3–13.1 | 346–367 → 570–571 | 1 → 1 | 1 → 0 | 1 → 1 |

"After" Select's panel count is **one for the whole drag** (the first tick's `objectWillChange`, §29's
`beginLiveEdit`), not one a tick. "Rebuilds" are of the Recent grid *and* the palette together. A Wheel drag
used to be handed 60–78% of the ticks a finger makes, because the main thread could not take them; it is
handed 82–100% now.

**What it says.** Select's Colour costs ~5.5 ms a tick on every tab — **about a half of Classic's cost and a
quarter of the Wheel's** — and no longer depends on which shape is under the finger. Which tab the owner was
on is not in the recording. Their 1,468 ms in two seconds is ~730 ms a second: this host's *before* ×1.3 (§1) is
610–690 ms a second for Classic at ~53 ticks a second and 1,240+ for the Wheel (30 ms a tick, which at the
~25 ticks a second a main thread that busy is handed is ~750) — both fit. **The one number that tells them
apart is the longest turn: 182 ms there, against 12 ms for Classic here (16 on the device) and 316 for the
Wheel (410)** — INFERRED to be the Wheel. Both are fixed.

### 31.4 What is left, and what this does not show

- **The brush's colour panel is 8–14 ms a tick and the picker is no longer most of it.** What remains is the
  editor's own pass — `passes:` moves once a tick (`DrawingView.body`, the toolbars, the timeline, the layer
  rail: every view that observes `CanvasManager` re-evaluates, 54% of the samples are SwiftUI update, of
  which `CanvasView.updateUIView` is 10%, `InlineNameFieldView.sizeThatFits` 2%). That is `brushColor` being
  a `@Published` of the whole editor, not the picker, and it is the same shape as §24 and §29's per-tick
  writes. **(b) was chosen and is §33.1**: the brush's colour has a small publisher of its own, so only the
  views that show it re-evaluate per tick and the canvas is told directly.
- **Select's remaining 5–6 ms a tick is spread thin**: layout and Core Animation commit of the shapes and the
  hex field (a `UITextField` re-measured a tick, ~10% of what is left), the held window's `IOSurface` present
  (a synchronous XPC inside the commit, ~12%, §29's seam and the render server's side), the recorder's
  `WindowEventTap` (2%), and the XCUITest accessibility the iPad does not have. No one item is over a fifth.
- **The device.** Every figure here is the simulator's, on an M1 Pro: the iPad 9's A13 is ~1.3× it on main-thread
  work (§1) and the owner's own drag is the check.
- The panel's per-swatch `canvasContextMenu` (thirty presentations a palette) is still the most expensive
  thing to *build* here; it is built once now. One menu per grid, keyed by the pressed swatch, is the cheaper
  shape if the picker ever opens slowly.

## 32. A smart shape's handle drag stamped a canvas-sized picture on the main thread twice a tick (2026-10-13)

TODO (179) commit 8, the assessment's own finding (§1 of `s48-179-throttle-assessment.md`, never reported by
the owner): `updateInteractiveShape` sent `objectWillChange` per tick, and every pass ended in the shape
overlay's preview — the collapsed stroke stamped into a canvas-sized texture **on the main thread** and handed
to Core Animation as a fresh canvas-sized `UIImage`, twice a tick (the pass's `update` and the coalesced
re-render's `setPreviewImage`). Now a tick writes the draft tier and tells the canvas, and `ShapeOverlayView`
stamps `CanvasManager.shapeInk` off the main thread into a canvas-sized `WindowSurfaceView` pair, one picture
in flight; the first picture of a shape is drawn in the turn it appears (`presentFirst`).

**MEASURED, Release, iPad (9th generation) simulator (iOS 26.5), `PlaybackProbe -probeMode shape`** (new): a
4096² document of five vector layers × two frames, the iPad 9's 192 MiB budget, onion on, a pending rectangle
(the brush a sixty-fourth of the canvas wide) whose far corner is driven through `updateInteractiveShape` for
100 ticks 80 ms apart, then committed. *Before* is `bdf686c` with the same probe mode, not merged; *after* is
this change. §29's temporary `UIImageView.image` swizzle (not merged) counted every image of 4 MB or more.
Two takes each, 45–79% idle at the start (another session's build), 75–92% at the end.

| 100 ticks over 8.5 s, 4096² | canvas-sized images to Core Animation | pictures of the shape landed | main thread busy | SwiftUI passes | footprint growth over the drag |
|---|---|---|---|---|---|
| before (two takes) | **200, 200 — 13.4 GB each take** | 200 (every tick, twice) | **8.63, 8.52 s** | 100 | +53, +53 MB |
| after (two takes) | **0** | 100 surface presents (every tick) | **0.16, 0.18 s** | 0 | **+0, +0 MB** |

- **The drag no longer saturates the main thread**: before, a tick's stamp-and-image cost the main thread all
  of the 80 ms between ticks (8.6 s busy of 8.9 s); after, a tick is 1.7 ms of main thread, and the stamp runs
  off it at every tick's rate. MEASURED.
- **Nothing canvas-sized reaches the render server per tick**: 13.4 GB of images in 8.5 s, §29's death by the
  same door, became none. INFERRED to be the figure that matters on the device (`backboardd` is out of
  process here).
- **The surfaces are 128 MiB while a shape is pending at 4096²** (16 MiB at 2048×1024) — what the old texture
  and its cached image held between them in the app, and they are mapped once by the render server where the
  old images were copied. Held only while a shape is up. The device surface/whole-process check is §30.7; its installed probe does not count shape presents.

## 33. The brush colour, an in-between's drags and a graph-band curve were still written per tick (2026-10-13)

TODO (179): the per-tick writes left after commit 8. Each is held off the document while the finger is down
and written once at the lift, as one undo step.

### 33.1 The brush's colour panel

§31.4's lever (b), decided by the orchestrator: `brushColor` was `@Published` on `CanvasManager`, so each tick
of a drag on the brush's colour picker was a SwiftUI pass over every view that observes the editor. The colour
lives on an object of its own now (`BrushColorState`); the views that show it observe that — the panel's host,
the toolbar's swatch, the side toolbar's eyedropper button — and the canvas is told directly
(`CanvasView.Coordinator.observeBrushColor`). `CanvasManager.brushColor` reads and writes it, so no caller moved.

**MEASURED, Release, iPad (9th generation) simulator (iOS 26.5)**, §31's method: a new document, landscape, the
Action Recorder on, the brush's colour panel on Classic, one continuous ten-second finger drag round the square
(a temporary test, not merged). The main-thread figure is the recorder's `mainBusy` over the eight two-second
windows wholly inside the drag, per tick delivered. *Before* is `733f875`, *after* this change; two takes each,
82–95% idle. This harness's finger is handed ~1,030 ticks in ten seconds where §31.3's was handed ~573, so its
per-tick figures compare with each other and not with §31.3's.

| ten-second drag, Brush → Classic, the square | main-thread ms per tick | ms per second | ticks | panel bodies a tick | editor passes a tick |
|---|---|---|---|---|---|
| before (two takes) | 11.60, 11.67 | 682, 683 | 1,039, 1,033 | 1.00 | 1.00 |
| after (two takes) | **7.16, 7.11** | 416, 418 | 1,026, 1,039 | 1.00 | **0** |

The editor's pass was ~4.5 ms of a tick's 11.6 (39%). What is left is the panel's own body a tick — it draws
the colour it edits — the swatches that follow it, and Core Animation. Not measured: the device.

### 33.2 An in-between's Timing slider, a guide's handle and a spacing dot

Each tick wrote the recipe or the guide into the document — a pass, a new bake key, and the in-between
re-evaluated on the main thread and handed to Core Animation as a fresh canvas-sized image. Now the drag holds
it (`HeldInterpolation`), every in-between it changes is drawn by its host off the main thread at preview
quality, and the lift writes it once and redraws at full quality. `InterpolationDragLiveUITests` pins it from a
seeded document, read off the screen while the finger holds: at most 3 SwiftUI passes across a drag and its
lift (one a tick before), and more than one in-between picture landed under the finger. Not measured in
milliseconds. The onion skin of the neighbouring frames follows at the lift, not during the drag.

### 33.3 A graph-band drag of a target's channels or an animation group's pose

The band's drags of a pose and a grade already held their curves (§24, §30); a target channel's — Opacity,
Rotate's speed, Shake, a Parallax share — and an animation group's still wrote the document every tick. They
hold now (`HeldChannelCurves`, `HeldEdit.groupPose`), and the canvas reads the held curve: a host's alpha for
Opacity where Core Animation draws, the whole frame where the compositor does, the cel's host for a group's
pose. `GraphCurveHoldUITests` pins it from a new document: the ink fades under the finger while it holds, at
most 3 passes across the drag, one Undo takes it back. Not measured in milliseconds. **A marquee across kinds
of channel** (say Opacity and a grade together) still writes per tick — it is the one band drag left that does.

## 34. An adjustable fill handed Core Animation a picture per render; the scrub and the onion skin measured (2026-10-13)

TODO (179) commit 10.

### 34.1 The fill fold

The fill's private coalescer (`drainFillWork`'s loop over a pending and a rendered key under `fillLock`) is
one `LatestWins` per gesture on `fillQueue` now (`CanvasManager.fillRenders`), and the layer's host draws a
render's bytes into a `WindowSurfaceView` pair off the main thread (`LayerHostView.showFill`) instead of
being handed a new window-sized `UIImage` per render — §28's "first lever", and the selection clip moves off
the main thread with it.

**MEASURED, Release, iPad (9th generation) simulator (iOS 26.5), `PlaybackProbe -probeMode fill`** (new): a
4096² document of three vector layers × two frames, the iPad 9's 192 MiB budget, onion on; a bucket fill
tapped mid-canvas on the first layer, where the seeded strokes leave the paper open, so the flood reaches
the canvas's edges and its window grows to the canvas (worked at the budget's scale); Gap Closing swept
0 → 40 → 0 through `setFillGapClosing` for 100 ticks 80 ms apart, then committed. *Before* is `048f4da`
with the same probe mode, not merged; *after* is this change. §29's temporary `UIImageView.image` swizzle
(not merged) counted every image of 4 MB or more. Two takes each, 48–64% idle at the start (this session's
UI tests on another simulator), 72–86% at the end.

| 100 ticks over 8.5 s, 4096² | images of 4 MB or more to Core Animation | fill pictures shown | main thread busy | footprint growth | surfaces |
|---|---|---|---|---|---|
| before (two takes) | **102, 102 — 2,096 MB each take** | 100 images | 1.26, 1.18 s | +119, +130 MB | — |
| after (two takes) | **2, 2 — 84 MB** (the commit's) | 100 surface presents | **0.45, 0.47 s** | +41, +89 MB | 38.9 MiB |

Every tick still renders and is shown (100 of 100), and the main thread's share of a tick falls from
~12 ms to ~4.5 ms: what it lost is Core Animation preparing a 20 MB image per render. The surfaces are two
of the fill's window at its working size, held while the fill is adjustable. Not measured: the device.

### 34.2 The scrub's decode and the onion skin's surface — measured, and the opacity publisher (2026-10-14)

The assessment planned both for this commit only if a measurement asked for them. Neither did.

- **The scrub** (`-probeMode scrub`, new: `goToFrame` over eight distinct frames, 60 steps 80 ms apart
  forward and back, playback stopped). A plain document's scrub reads no bake at all — the hosts draw it —
  so it was taken with `-probeGraded` (one Multiply layer), where the canvas rests on the baked frame. At
  4096² the ring holds two frames and **8 of the 60 steps decoded on the main thread (11 with the onion
  on), ~15–17 ms each here** — 122 ms of the scrub's 1.44 s of main-thread busy with the onion off. At
  2048×1024, where the ring holds every frame, none did. So decoding off the main thread would buy ~8% of a
  4096² scrub. **The larger cost is the onion skin's**: with it on, the same scrub is 2.99 s of main
  thread, 1.33 s of it the ghost's frames built inside `updateUIView` (`onionFrames`, ~22 ms a step) — not
  this item's, and not built here.
- **The onion skin's opacity slider** handed Core Animation **4** images of 4 MB or more in all and ran one
  `onionComposite`: an opacity tick does not rebuild the ghost, so a surface would buy nothing. What it
  cost was a SwiftUI pass over the editor — `onionSkin` was `@Published` on `CanvasManager` — 100
  `updateUIView`s and 1.31 s of main thread over an 8.4 s drag (~13 ms a tick).

  **Fixed with `OnionSkinState`, using the `BrushColorState` shape (§33.1).** `CanvasManager.onionSkin`
  remains the persistence-facing value, while the panel and canvas subscribe to the dedicated settings
  publisher. The canvas reapplies the existing composite directly; the editor does not re-evaluate.

  **MEASURED, Release, iPad (9th generation) simulator (iOS 26.5), `PlaybackProbe -probeMode onion`**:
  4096², five vector layers × two frames, one stroke per cel, 192 MiB budget, onion on, 100 opacity ticks
  80 ms apart. One take each on the same simulator. *Before* is `5d73184`; *after* is this change. The
  probe counted `updateUIView` and `bodyDrawing` across the full run, and `mainBusyMs` during the 100-tick
  interval. The first editor pass initializes both builds' canvases, so the after count includes that one
  startup pass, not a tick.

  | 100 ticks over 8.4–8.5 s | editor `updateUIView` passes | `bodyDrawing` passes | main-thread busy during drag | per tick |
  |---|---:|---:|---:|---:|
  | before | **100** | **100** | 724 ms | 7.24 ms |
  | after | **0** (one startup pass total) | **0** (one startup pass total) | **42 ms** | **0.42 ms** |

  Both runs composed the ghost once and handed four canvas-sized images to Core Animation. The remaining
  ~0.4 ms a tick is the direct canvas update and its cached-frame/mask lookup; the whole editor pass is
  gone. These are simulator figures, not a device measurement.

The brush editor's scratch pad (optional in the assessment) was left as it is.

## 35. In Place screen references — bounded window, session 49

`StreamDisplayLogicTests` pins counts and allocated dimensions, rather than simulator durations. An
eight-row screen on a 64-row canvas resolves into fewer than 16 rows, with **zero native vector
rasterizations**, including detached canvases. Output reach and a second input apron come from the
existing effect/mask tree; nested budget strips retain the whole frame's size and origin. A screen
covering the whole canvas necessarily asks for the whole canvas.

The display owns one `WindowSurfaceView` on the existing serial sandwich queue: two reusable window
surfaces, one worker in flight and one newest pending request. A resize retains at most one old front
until its replacement lands. Stream ticks publish no document edit and dirty no bake. Scratch ink is
a frozen source at its layer, so blends, masks and Guides still apply while the pen is down. Ordinary
bakes, onion pictures, playback and exports keep reference out.

On Top remains the default plain host behavior. Mixed placement puts its host over the In Place
window. Posed stream cels still hide their reference, including a held pose. Device throughput and
render-server cost have not been measured for this new mode.


## Liquify field sizing — 2026-10-14 (development baseline)

Saved Liquify gestures retain brush settings, packed input samples and capture lattices rather than
canvas-sized displacement grids. A complete4096×4096 serpentine sweep with a100pt brush produced
35,227 dabs, a2,126-byte saved definition (before source occurrence membership), and an estimated
7,949,376 bytes of evaluated field data. Evaluation streams one gesture across forward, backward and
local ink, then releases it; retaining100 such fields would instead cost794,937,600 bytes. These are
working-set counts, not a limit on how many scene cels may exist.

The explicit `LiquifyBench` fixture pushes a100pt brush500pt at canvas coordinates around(3000,2000).
The scalar inverse samples the original source once through `ImageWarp`'s existing premultiplied
bilinear sampler. `window-1.xcresult` measured the following before hot-path optimization:

| Brush | Destination pixels | Dabs | Field bytes | Source+destination bytes | Velocity evaluations | Unsolved pixels | Warm Debug simulator seconds |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Round Hard | 67,100 | 101 | 23,544 | 536,800 | 75,915,422 | 0 | 60.91 |
| Streaky | 84,956 | 126 | 95,968 | 679,648 | 324,895,856 | 7,801 | 379.72 |

The counts and simulator durations are separate evidence. Neither duration is a device-rate claim.
Release sizing is recorded below. The large-coordinate patterned failures require a cause breakdown
before this raster method is accepted; the small128×128 image fixtures have zero unsolved pixels,
which alone did not cover this real window. The benchmark stays outside the filename-selected fast
tier, has no wall-clock assertions, and is invoked explicitly with
`TEST_RUNNER_PAINTAPP_BENCH=1 … -configuration Release -only-testing:PaintSoftwareUITests/LiquifyBench`.

Frozen native-arm64 Release baseline (3434670) repeats exactly the Debug work counts: hard
75,915,422 velocity evaluations/0 residual failures, Streaky324,895,856/7,801. Controlled warm
window renders took3.393s and28.056s respectively; these are internal simulator sizing results,
not device rates. Both runs resample the same original source (deterministic resampling); they do
not by themselves verify production preview retention. Sparse diagnostics find98/680 destination
residual failures at large coordinates and97/680 after a grain-phase-preserving near-origin
translation, with no submap iteration-limit failures. Source-space sampling accuracy and actual
rendered pictures must determine whether those residual failures reflect visible inverse error.

Prepared-field checkpoint `66e5302` resolves native masks, rotation, hardness and Push limits once
per dab and uses binary search in the current bin. A temporary frozen3434670 oracle verified
byte-identical complete windows for hard and patterned brushes and was removed after validation.
The isolated native-arm64 Release `test-without-building` pass measured:

| Brush | Field bytes | Velocity evaluations | Warm simulator seconds |
| --- | ---: | ---: | ---: |
| Round Hard | 19,504 | 75,032,518 | 2.639 |
| Streaky | 90,928 | 323,134,832 | 13.592 |

Full-sweep retained field bytes are6,540,296, using actual Step stride; bin/bounds/sweep tests
passed3/3. Results: `~/PaintWork/s49-liquify-logs/window-prepared-isolated-Release`; native pictures
in `~/PaintWork/evidence/s49-liquify-window-prepared` were inspected and show stretched ribbons
without transparent holes in the opaque band. Earlier3.431/16.977s timings overlapped compiler work.

Independent source-space proof uses Decimal60 over the exact126 native-tip dabs and one alpha
mask, without spatial bins:534,240 velocity evaluations for eight recorded failing destinations.
Source errors were2.35e-13–3.96e-13px even when forward destination residual reached385.33px.
Frozen export SHA256:42ce3aa65363f9e3354dce20a19e0702d53f6031ed8956e861d432c515be35b9.
Reference script/results: `~/PaintWork/s49-liquify-logs/high_precision_inverse.{py,txt}`; native
input: `~/PaintWork/evidence/s49-liquify-reference-1/2127F5D0-EE85-4A0A-883F-9F84DE5747FA.json`.
The unconditional regression tolerance is1e-8 source pixels: multiplying by the maximum8-bit
bilinear channel slope255 still gives only2.55e-6 of a channel level. Production convergence
checks now concern the inverse source; re-forwarding is an explicit optional diagnostic.

Production-only inverse checkpoint `ddebad6` retains the same verified source solver and omits
the diagnostic forward replay from pixel sampling. The isolated native-arm64 Release
`test-without-building` run (`window-production-isolated-Release`) evaluated67,100 hard-brush
pixels with54,319,422 velocity calls and84,956 patterned pixels with290,752,890 calls, with zero
source-solver failures. Field bytes remained19,504/90,928 and source plus destination buffers
536,800/679,648 bytes respectively. Warm simulator renders took1.663/12.426s. These internal
sizing durations are separate from work counts; the patterned path still costs too much for live
raster interaction. The earlier1.078/14.937s run overlapped compiler work.

An actual Release CPU sample of that same `ddebad6` product captured11,900 main-thread samples
during the patterned window:6,354(53.4%) in `AlphaMask.sample`,3,389 in the inverse body,949 in
`hypot` or its stub and744 in `CGRectContainsPoint` or its stub. Evidence:
`~/PaintWork/s49-liquify-profile/pattern.sample.txt` and `profile-summary.json`. The profiled18.79s
duration includes sampling and concurrent compiler contention and is not a throughput comparison.

The same conditioning prevents a new local vector mark from storing/re-forwarding an inverse
through gestures predating its birth. `source-check-1` reproduced that rejected pen mark red.
LocalEdit membership now gives chronology: only gestures that captured a local ID reshape it;
new source/subject ink still inherits surviving or uniquely replaced groups. No saved timestamp
or inverse-deformation planner path is needed.


### Exact inverse batching — quiet Release qualification, 2026-10-22

Candidate app/test source `7e780d7`, native arm64 iOS26.5 13-inch M5 simulator. The owner confirmed
the Mac was idle; compilation had finished, with no other native/compiler job before measurement.
The existing opt-in `LiquifyBench` ran two methods: 2 passed, zero failures/skips. It compares the same
normalized source and scalar inverse with four actual `CelPixelSnapshot.liquifiedPatch` calls per brush.
Fixture allocation, source normalization and byte comparisons are outside the production timing.

| Brush | Output pixels | Velocity evaluations | Scalar warm seconds | Production four-take range / median seconds | Window byte charge + field bytes |
|---|---:|---:|---:|---:|---:|
| Round Hard | 67,100 | 48,236,266 | 0.9082 | 0.1655–0.1889 / 0.1733 | 1,633,808 + 19,504 |
| Streaky | 84,956 | 179,020,536 | 8.0287 | 1.8168–2.1038 / 1.8681 | 2,063,952 + 90,928 |

All eight production pictures have zero byte differences from the scalar reference. All18 smaller
fixtures retain the qualified native RGBA hashes, exact source bits and evaluation
totals, with no failed solves. The production medians are 19.1%/23.3% of the respective scalar costs,
which justifies retaining batching. This is optimized simulator producer cost, not iPad gesture
latency; the real long patterned window still takes seconds. The earlier Debug slowdown remains a
valid Debug observation and is not substituted for this result. Exact records, source hashes,
commands, pre-cost process/thermal state and verification:
`~/PaintWork/s50-liquify/producer-release-1/{verified-cost.json,records.txt,cost.xcresult}`.

## 36. Bounded transformed raster filter — session 49 qualification

The raster sampler uses the owner's accepted premultiplied Lanczos3 filter in global source/output
coordinates. Its integral normalization for wide supports is a numerical implementation of that
filter, with no radius cutoff. Let `L(x) = sinc(πx) sinc(πx/3)` on `|x| < 3`, zero outside, and
`A = integral L = (4/π) Si(4π) - (2/π) Si(2π) = 0.9970553459543397`. For filter scale `s`, the
exact discrete normalization is `N = sum_n L(s(t-n))`, including transparent exterior taps.

A conservative bound follows from Poisson summation. The sinc integral representation gives
`L(x) = 1/2 integral_0^1 integral_0^1 [cos(πx(u-v/3)) + cos(πx(u+v/3))] du dv`.
The two absolute cubic moments are `53/405` and `13/27`. Thus the integral of `|L'''|` inside the
six-unit support is at most `6*(π³/2)*(53/405+13/27)`. The jumps of `L''` at the two endpoints
add `4/9`, so its total variation is at most `C = 57.404123086773`. Three integrations by parts
bound `|Fourier(L)(f)| <= C/(2π|f|)^3`. Summing the nonzero Poisson terms gives
`|s*N - A| <= 2*C*zeta(3)/(2π)^3 * s³ = 0.556363338444*s³`, uniformly in phase `t`.
At `s <= 1/32`, replacing `N` by `A/s` changes the two-axis normalized/clamped color by less than
**0.009 of one RGBA8 step**. Ordinary Float arithmetic still has the separate one-step reference
tolerance. Above that scale, direct normalization sums fewer than 192 weights per axis.

The independent external Double sweep at `~/PaintWork/s49-liquify-logs/raster/sampler/normalization-sweep.cpp`
checks 257 phases at each of ten scales from 1/32 through 1/100000 (2,570 cases). Maximum observed
scaled-normalization error was `1.03e-7`; the smallest-scale comparisons reach ordinary Double
summation roundoff, which is separately allowed at `1e-11`. Native tests compare the whole filter
against a direct Double oracle at 1/32, 0.0307 and 1/64, including fractional alpha, and require
exact full/window bytes.

Normal footprints retain one thread per pixel. A footprint above 1,024 source texels shares its
reads across one SIMD group, using the same filter and global bounds. This threshold changes work
distribution only. Masked complete groups keep the reduction identical even for a one-pixel window.
There are no variable tap arrays, retained source textures or scene cache. A finite near-horizon
example with 30-million-texel radii reads 256 source texels and uses constant normalization work.
A 6000² source reduced to one pixel is charged **432,000,012 bytes** and is refused before reading
source under the 192 MiB iPad budget. If a larger device budget admits it, its 36 million source
reads are distributed across the SIMD group. An independent Double oracle and the GPU both produce
`[47, 47, 47, 95]` for the 6000² patterned fractional-alpha fixture. The external warm Mac run took
457 ms including normalization/upload/readback, 367 ms inside the GPU command; that run was contended
and is only a cost warning for a budget-admitted extreme, not device performance evidence.

**Native Release qualification at `89440a2`, iOS 26.5 13-inch M5 simulator, one test job.** Other workers'
simulators were shut down; no other build or probe ran during the measurement. `RasterSamplingBench`
includes source crop normalization, Metal upload/readback and drawing tiles into a newly owned UIKit
picture. Five takes per size use a 2048×1024 patterned source with fractional alpha, scaled to 73%
and rotated 0.22 radians. The warm range/median excludes the first take; these are simulator timings.

| Output | Tiles | Source texels requested | Peak sampler byte charge | Warm ms range / median |
|---|---:|---:|---:|---:|
| 512×512 window | 1 | 719,104 | 11,774,976 | 6.54–8.69 / 6.70 |
| 2048×1024 whole picture | 8 | 2,943,566 | 9,963,648 per tile | 31.79–36.70 / 33.22 |

The original Core Graphics high draw, measured afterward against the same full source, had warm
medians 8.63 ms/window and 21.91 ms/whole picture. Its retained caches therefore cannot contaminate
the sampler retention run. The sampler's **first window draw was 523 ms**, including first access to
the Metal engine and pipeline creation; that cost was not separately profiled. The first whole
picture was 38.75 ms. Actual app use is checked separately below. The physical adapter measurement below includes
base/patch composition; this earlier simulator sampler benchmark does not.

After warmup, 100 window draws took process footprint from 50,088,216 to 52,250,904 bytes, peak 52,283,672:
**2,162,688 bytes final rise**, including the test runner/driver. A separate production-source Mac
100-draw run ended below its warmed baseline (37,798,536→31,359,624, peak39,764,616). The previously
rejected virtual provider retained roughly 230 MiB in its external Mac probe. This sampler holds no
images or textures between calls. The output picture and immutable source fixture remain caller owned.

Validation at `89440a2`: native Debug 20/20 and Release 21/21, zero skips/failures (11 sampler methods,
9 existing warp-agreement methods, plus the Release benchmark). The original 8 sampler methods each
went red under committed-baseline native faults. The 3 new methods have isolated production-source
Mac fault proof for wide normalization, complete SIMD groups, byte charges and read/publish refusal;
all 11 restored Mac tests pass. The final source delta removes only temporary bounds arrays from the
exceptional CPU horizon scan, using scalar extrema and `CollectionOfOne`; full native gates on the
combined app remain the integration owner's responsibility. Evidence and exact run provenance are
in `~/PaintWork/s49-liquify-logs/raster/sampler/QUALIFICATION.md` and its adjacent xcresults/logs.

### Physical native adapter — MEASURED 2026-10-23

Release on the owner's iPad9 (iPadOS26.6.2): **1/1 passed, zero skips**. A fresh native runner executed
this method first and alone. The owner had confirmed the Mac free; runtime CPU/thermal quietness was
not sampled. Build inventory HEAD1739397 and execution HEADd64c7fe differ only in documentation;
all753 qualified app/test/project hashes matched. Evidence:
`~/PaintWork/s50-liquify/physical-benchmark-2/{raw-records.txt,summary.json,picture-review.json}`.

The production cel-content adapter draws a2048×1024 fractional-alpha fixture at0.73 scale with rotation.
The448×448 affected output window took **428.577ms process-cold**, then **17.177–18.066ms** across four
warm calls (median17.898ms). The cold interval includes lazy engine/pipeline access, normalization,
upload/readback and private drawing; shader compilation is not isolated. Whole1624×1024 output took
105.100ms warm; the patched window took17.238ms warm. These are native component costs, not app
startup, gesture latency or first visible presentation. Physical app workflows are separately qualified below.

Separate **untimed** callback probes count requested work, not unique source coverage:

| Output | Tiles | Requested source pixels | Peak sampler working bytes | Destination RGBA8 bytes |
|---|---:|---:|---:|---:|
|448×448 window|1|553,536|9,050,880|802,816|
|1624×1024 whole|8|2,859,923|9,716,496|6,651,904|
|448×448 patched window|1|553,536|9,050,880|802,816|

Charges exclude caller-owned source/render surfaces and test oracles. Process footprint snapshots
were19,924,328 bytes before cold,25,036,136 after four warm calls, and81,987,000 with fixtures/oracles
still live. This is **not a retention test**; reuse the earlier dedicated100-draw evidence above.

All exact pixel assertions passed, including cold/warm, local/full footprint edges, fractional-alpha
premultiplication and held/committed composition. All138,804 fully covered window pixels agreed
with the whole output (zero differing channels). All six exported PNGs were inspected and independently
hash-checked; held and committed decoded images are identical. An initially blank batch-tool display
was resolved by reopening the identical PNG alone, without changing source or repeating the run.

Physical app qualification (`~/PaintWork/s50-liquify/physical-liquify-1/`): **2/2 passed, zero skips**
from frozen Release build4 with all753 qualified source hashes exact after adapter restoration.
Unseeded vector and raster Push both moved drawn ink during the held gesture and restored the
original picture in one Undo; raster Redo/save/cold-reopen preserved the pushed picture. All seven
full-screen iPad9 pictures were inspected. This qualifies those workflows and the vector test's
existing editor-pass bound; it does not measure touch-to-display latency or an artwork-size envelope.

## Finite raster candidate ordering — 2026-10-25

**MEASURED, Release, owned iPad Pro13 M5 simulator39E, one serial ABBA cycle.** Common host/test
source is b849ffc17fecffb6353d52c4412f317f947722b3. A swaps only RasterResidency.swift to
9e79f00e0ccc10e291a14806a63d6cfbf39cbd99; B uses its finite weak-snapshot pass from d4d7c523.
No other product/test composition differs. A temporary same-file test uses300 or1000 strongly held
cold registrations whose callbacks decline release, plus a real128-byte working allocation filling
the owner budget. The dirty-allocation dictionary is empty. Every request refuses, visits each
registration once in the same oldest-first order, and leaves all owner counters unchanged. This
isolates candidate ordering; it does not measure decoding, scene latency, concurrent admission,
process RSS, or the physical iPad. Dirty-allocation maximum scans still exist in the actual owner.

Each population has1 warm request and16 timed requests per run. Timers enclose admission, callback
recording and the autorelease pool; transcript/counter assertions run afterward. Four actual selected
methods passed1/1 each, zero skips/failures/expected. Eight records contain128 raw timed samples,
83,200 measured callbacks and88,400 total callbacks. The table is the median of the two run medians
per arm, not a threshold or a repeated-until-faster result.

| Live cold registrations | Old median/request | Finite-pass median/request | New/old |
|---|---:|---:|---:|
|300 |30.065562 ms |0.660208 ms |0.021959 |
|1000 |334.923917 ms |2.900656 ms |0.008661 |

Root independently re-extracted all four actual xcresults, recomputed medians from the raw logs,
and checked exact compiled arm hashes, owned device, joined build/test children, and all729 source
byte/kind/mode entries restored before **each** test-without-building and at final cleanHEAD.
Evidence: `~/PaintWork/s54-final-qualification/vector-mend-independent-proof/raster-ordering-paired-cost/prepared-run02/`,
including `result.json` and `root-independent-acceptance.json`. The original interrupted first build
ran no test and produced zero measurements; it remains preserved and excluded. No permanent
benchmark API, telemetry, source hook, extra test method or runtime threshold was added.


## Current canonical Tap candidate cost — 2026-10-26, not yet accepted

MEASURED once in Debug on owned iPad9 simulator56C, sourcee2e20c9a,2048×1024. Existing
PerfBaselineTests.testWhatOneFrameOfTheBoxKnobCosts passed inside actual normal7 (whole public
Tap UI6 plus this one method); logic37 separately passed. This is a cold unposed single-vector-cel
fixture with120 strokes/24,000 stored knots and165,480 actual emitted dabs. The original round
fixture remains resident while the sequential square-tip fixture shares its sample buffers; setup,
baking/counts and output assertions are outside clocks. These are not iPad/Release/RSS/interaction
latency measurements, four-sample stability evidence, or an accepted frame budget.

| Query | Round | Square image tip |
|---|---:|---:|
| Direct miss across120 strokes |198.3ms |1332.1ms |
| Direct hit on last stroke |1.6ms |6.3ms |
| Direct outline |2.2ms |1.7ms |
| Actual manager miss |not measured |1484.8ms |
| Actual manager hit plus outline/selection/history |not measured |10.5ms |

Walk counts120/1/1 and manager120/2 are source inferences for this unposed fixture, not per-dab
predicate telemetry. The public manager uses its ordinary6pt collar; direct queries use0. Both point
choices are well inside/outside. No bitmap-render time or aggregate process-memory result is implied.
The slow image miss must be reviewed before accepting this correction. Prepare a Release baseline
first; then consider lazy derived geometry admission in the existing BoundsDabTarget, preserving the
previous raw primitive even while rejecting an outside point. Shared accumulated painting bounds
conservatively contain local swept supports. A cheap inclusive/slop-aware admission may avoid
unnecessary quad/hull allocation; its actual cost benefit and exact geometry still require proof.
No new persistent Tap cache/index, copied brush math or speculative warm-provenance API is approved.

Evidence: `~/PaintWork/s54-final-qualification/native/tap-ui6-benchmark1-e2e20c9a-run01/`
(actual benchmark output, root independent7, all14 named captures and root LOOK3). The earlierf786
run was6/7 because its newly landscaped fixture tapped under the card; it is not a product miss or
an accepted fast run. Root inspected actual whole before/after frames before changing only that row.

Release follow-up MEASURED once on the same owned56C/sourcee2/fixture, after storage I/O joined:
normal selected1 passed1/1, zero skips/failures, all730 source entries exact and children joined.
Round miss/hit/outline19.0/0.2/0.2ms; image direct115.0/0.5/0.1ms; actual manager miss/hit120.1/1.9ms.
This is a once-run simulator result; fixture setup/counting touches sample/tip data before clocks,
so do not call it a virgin/cache-cold first tap or extrapolate to the iPad. The retained old Move
refit print is0.000ms in Release with discarded output; give that print no timing/saving credit.
The new Tap outputs are used by actual assertions. Root independently reconciled selected1/IDs/
device/source/command. Evidence: native/tap-benchmark-release1-e2e20c9a-run01.

The image miss still builds a local eight-vertex hull for every emitted stamp even for distant
queries. Authorize only an inclusive/slop-aware conservative admission using the EXISTING current+
previous Quad support before allocating points/hull, retaining that predecessor on rejection and
falling through when a bound is not finite. Keep the current Support.image(Quad), shared hull/body
predicates, discontinuity and bounds-only behavior. No new cached index/state or global Quad rewrite.
Measure the same output-verified Release cases after the change; correctness controls remain required.


## Native vector eraser window — October28 component check

The output-checked d034 Debug benchmark used200 native strokes and100 drag samples (73 changed
updates, at most4 rewritten strokes per update). It stamped1,117 marks into a57,408-pixel window;
the full-scene reference contained33,400 marks and4,194,304 canvas pixels. Exact final output parity,
no canvas-sized render and no second scratch passed. These are this fixture's work/allocation counts,
not total retained memory or physical iPad latency. Its normal291 batch had three separate fixture
failures later corrected by cf selected11; the benchmark itself passed in that batch. cf selected11
passed before and after13 actual behavioral fault controls. Paired Release cost and device/system
memory checks remain; Mode3 uses its existing async full-canvas path and gets no inferred crash fix.
Evidence: `~/PaintWork/s55-recorded-regressions/eraser-native-preview-normal291-d034036f/`.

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

