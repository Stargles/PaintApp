# TODO

The owner's asks, live. Recorded when they arrive, deleted whole when done **and merged**.
[BUGS.md](BUGS.md) is for what *we* find; [HANDOFF.md](HANDOFF.md) is the checkpoint, never the only
record of an outstanding task. "(status unclear — check)" means verify against `main` and `git log`,
then delete or fix.

## Queue — the order work happens in (owner, Nov 21: *"communicate better … plan correctly"*)

Every status report to the owner lists this queue with each item's state, not only what is in flight.
"Installed" means the code on `main` — an ask below that is not marked shipped is **not** in it.
Numbers are stable; a gap is a finished item.

17. **An effect vector layer (HSV) sometimes overlays its ink instead of masking with it (owner, Dec 3, build `3be42ffc`).**
   *"im trying to add an hsv vector layer on top of another layer. The intended behavior is that the stuff on the hsv
   layer acts as a mask for where the effect gets applied. This behaviour is being janky right now. Sometimes it works
   sometimes it does not, instead it just plainly overlays what is on the layer on top. I think it happens when the hue
   is close to 0 degrees. Maybe its some intentional thing a previous worker added that i never asked for. If this
   applies to hue shift, i think several other things would probably be like this too. Make them follow the proper
   masking behavior."* Rule: on an effect-carrying vector layer the ink is **only** the mask of where the effect applies —
   never drawn as ink, for every effect and every setting (an identity setting such as hue 0 grades nothing, it does not
   fall back to showing the ink). Remove any such fallback whole. Recording on the iPad (pulled to
   `~/PaintWork/dec3-hsv/`). EFFECT_BACKDROP.md is the spec.
   **Cause found (Dec 3, `tmp/dec3-sched` `4511c287`):** not a hue-0 fallback — `Layer.isAnEffectLayer` was
   `!kind.holdsPixels && layerEffect != nil`, so a graded *vector* layer counted as an ink layer: while it was selected and
   being edited it became the sandwich's live host and drew its ink plain until the bake landed (seconds on the iPad).
   **Owner ruling, Dec 3 — what shows while drawing on an effect layer:** *"reuse the code that the normal stroke has where
   it renders live before it bakes, so when you draw the stroke it appears in its original color, then when it bakes it
   bakes to the hsv. There is the same prebaked behaviour for fill tool and a bunch of other things"* — the stroke in
   flight shows as ink through the existing live-stroke preview (no new mechanism); once its graded result lands it is
   only the grade; committed strokes never show as ink. Same for fill and the other pre-bake previews on an effect layer.
18. **Switching a layer back from HSV to normal: the canvas does not update and the frame bars stay orange/yellow (owner,
   Dec 3).** *"when i switch back from hsv to normal, my canvas does not properly update. On the bottom I can see that the
   yellow bars on the frames are taking forever to load. It may probably have to do with the scheduler. These memory and
   performance regressions were only introduced after the scheduler which promised to do the opposite, so please fix it
   good this time. I hate having to keep on pointing out bugs in the scheduler. You can test on the ipad if you want."*
   Second recording (bars never change) in `~/PaintWork/dec3-hsv/`. Root-cause it in the scheduler/bake invalidation
   and add a gate check: change a layer's kind/effect, the screen and the bake bars settle within a bound.
   **Owner, Dec 3 — fix the root cause: make the scheduler and memory manager work properly, whatever it takes:** *"number
   18 is likely due to bad scheduler and memory allocation, that agent or agents after it should fix the root cause:
   basically make the scheduler and memory allocator work properly. Who knows, it may need a complete recoding. Remember
   to do tests on the ipad. It should be much better than the previous version before the scheduler, quantitatively.
   Less memory use, better performance. There was anothe todo task on basically scanning and fixing all the regressions
   introduced by the broken scheduler. My reccomendation is to do it right after or as part of this agents job."* And:
   *"because you at the very start of this app did not implement a scheduler when i mentioned real time as one of the
   requirements, there was a massive amount of code debt and now that we changed the base of the program, everything on
   top that was built for something else has bugs. At some point, I need your complete confident conformation that the
   app is in a completely good state."*
   **Programme (owner ruling):** (a) baseline A/B — the last build before S1 (`fe69a7c0`'s parent) vs main, on the iPad
   (unlocked only; own fixtures, never resetting his settings — docs/DEVICE.md) and the iPad 9 simulator, on the owner's
   routine: app memory (peak and steady), stroke latency, frame step, play, pan, fill, undo, bake time per frame, kind/effect
   switch settle; (b) root-cause (18) and redesign or rewrite the scheduler/memory manager as far as needed — a rewrite is
   allowed; (c) main must beat the pre-scheduler build on **every** measured axis (less memory, faster), shown in a table;
   (d) the regression sweep (9(h) (6)) as part of it: drive every tool A/B against the pre-scheduler build and fix what
   broke as one batch. **"Good state" confirmation** (what the owner gets at the end): the full UI suite green, the A/B table
   better everywhere, every tool driven on the iPad with nothing found, the playcheck green.
   **Found (Dec 3, `tmp/dec3-s18` `e75de2ca`, docs/SCHEDULER_DESIGN.md §10):** after HSV→Normal 727 of the 888 MiB budget
   is held (476 five `.now` layer pictures, 119 playback ring `.soon`, 46 onion); the R3 bake asks 190 MiB, may evict only
   `.unlikely`, every wait fails, the frame defers forever. Pre-scheduler (`5e5bf15a`) re-baked all frames in 8.1 s; main
   never. Also: picking an effect resolves the layer's own-ink mask at canvas size **on main** (`updateOnionSkin` →
   `resolveLiveMask` → `MaskResolver.coverage`; `prepareStroke` too). **Decision: repair, not rewrite** (provisional until
   the A/B table is full). Repairs: (1) stale ring frames `.unlikely`; (2) effect-mask work off main; (3) S5 three merged
   pictures — **revive `tmp/nov28-s5`** (25 commits, held on a Debug-tier hang, see item 5/HANDOFF), do not rebuild;
   (4) the streaming bake encoder parked on `tmp/dec3-s18-stream-wip` `f9f22060` (needs S5 first).
   `EffectSwitchSettleUITests` (red on main) is the stall's test. Base worktree `~/PaintWork/PaintApp-dec3-s18-base`
   (`5e5bf15a`) and simulator `4140E1E9-…` kept for the A/B.
19. **Add HSL beside HSV (owner, Dec 3, new feature).** *"theres an hsv but no hsl so add that"* — an HSL adjustment with
   the same masking rule as (17), reusing the HSV effect's path (one effect family, not a copy).
15. **Select menu: "This layer / All visible layers" switch (owner, Dec 2, new feature).** *"in the select menu make a
   switch between this layer and all visible layers. In all layers it selects everything in the visible layers. Then
   the user can for example move it or edit it etc."* A selection in "All visible layers" covers the content of every
   visible layer; Move, transform and the selection's other edits then act on all of them (one undo step).
   **Owner rulings, Dec 2:** (1) Undo: one step per drag across all taken layers (as vector Move today); (2) Duplicate /
   To New Layer: one new layer per source layer; (3) Copy: the picture as seen, all taken layers merged; (4) the switch
   resets to "This layer" at each launch (like the other Select switches, TODO 176). Worker's choices (not rulings): raster
   + vector layers visible through their folders, with a cel at the playhead; value/transform/effect layers skipped; masks
   stay; a tapped selection stays on its one layer; a generated in-between at the playhead refuses as the folder Move does.
   **Stages 1–2 merged (Dec 3):** the "All Layers" switch (resets each launch), Clear across layers (one Undo), Move across
   vector + raster layers (one box, one Undo per drag, raster work off main). Hidden while the switch is on: Copy,
   Duplicate, To New Layer, Fill, Edit, the object edit tabs. **Left — stage 3:** Copy merged (ruling 3), Duplicate /
   To New Layer per source (ruling 2); **stage 4:** the rest. **Risks to close:** a stroke on a raster cel during its
   ~100 ms Move landing drops the landing (undo out of step); raster parts under a transformation layer; Freeform/Distort
   on raster parts; floating raster pieces not clipped by the layer's alpha mask (as single-layer Move today); Clear's
   raster part does canvas-sized work on main once per layer. Hand-off: `~/PaintWork/dec2-selall-evidence/NOTES-stage2.md`.
16. **Vector undo steps grow without bound (found Dec 2 by the TODO 13 worker; engineering follow-up).** Since the merge of
   TODO 13 (`99fda52a`) (no undo step is dropped for memory, owner rulings 9(h) (3)/(13)), vector-only undo steps are never dropped and
   cannot spill: each holds a whole copy of the cel's element list (~1.15 MB per edit on a 2000-stroke cel INFERRED, ~1 GB
   after 1000 edits). Fix: a step stores only the elements it changed (a delta), spillable through `MemoryBudget.entry(spill:)`
   — the save codec does not fit (cannot round-trip placed pictures/video/stream elements; points are shared with the live
   canvas). Rule 9(h) (4): nothing grows past O(k) without spilling. Before long real sessions.
1. **Play crash** — the cause was the **app's own memory** (1.9–2.5 GB on the simulator against the iPad
   9's 1,850 MiB app limit), not the render server. Fixed and installed (`adc8e327`, Nov 25), owner to
   check on the iPad; `tools/playcheck.sh` GREEN, app peak 1,138–1,142 MiB against the 1,165 gate.
   `Engine/MemoryBudget.swift` is the one admission point (888 MiB on the iPad 9; derivation in its header
   and PERFORMANCE.md §37). **Thin spot: Undo** — ~250 MiB the budget is not asked about, 23 MiB under the
   gate; attribute it before an install (with (6)). Five resident 5000² layer pictures are kept (477 of the
   888 MiB): they are what Undo repairs, a bake of the shown frame reads and a pan redraws from. A scene
   with more 5000² layers than fit (≈ 6 with a bake) refuses the extra pictures rather than being killed;
   serving the unedited layers from one composite is the next step if a real scene needs it — owner to say
   whether Test1 grows past five layers.
2. **A Move's content vanishes while resizing (owner, Nov 29, build `295db7e7`, user feedback).** Owner clarified:
   *"by high priority i meant on the real time priority"* — the preview's render is **R1 in the scheduler** (the
   answer to what the artist just did: never waits behind a bake or other R2/R3 work) — *"the same priority as direct
   user canvas actions like brushstroke, erase, fill tool, move"*. *"when i move
   something and adjust its size, it disappears for a few hundred milliseconds to even seconds before turning back on.
   This counts as user feedback so it should be pretty high on the priority list … and i should have the same mechanism
   in stroke preview render if it cannot update instantly. Remember to follow proper architecture protocol, so the
   preview rendering ideally shouldn't be written twice, and if flexible because other systems may use it."* Recording
   `recording-20261129-031726-…jsonl` in `~/PaintWork/nov29-move-resize/`. Rule (= SCHEDULER.md / the flicker rule in
   (7)): **the screen always shows the last complete picture until the new one is ready** — a Move/resize preview
   keeps showing the previous transform's picture (or the live transform applied to it) until the re-render lands; the
   stroke preview does the same. **One preview-presentation mechanism** shared by Move, stroke preview and any other
   live preview — find the existing one and extend it, never a second copy. Builds on S5 (which touched the Move float).
3. **Fill bleeds over other fills with Mend Gaps (owner, Nov 29, build `295db7e7`, Test1 frame 4/5).** *"when i fill a
   section, the fill does not respect the boundaries and bleeds over other fills. Mend gaps seems to be the cause."*
   Suspected, not assumed, related to 9(h)'s broken-border fill. Before/after photos + `recording-20261129-040542-…jsonl`
   in `~/PaintWork/nov29-fill-bleed/`: a light-grey fill crosses the red lines into the white region beside it.
   Owner, same message: *"im tired. I dont want to keep endlessly catching bugs and wasting tokens, i want to get to
   adding new features."*
   **Owner, Nov 29 — the mend should never cross the walls:** *"when mending a gap between a fill and another fill, what i
   often see is it disobeying its fill border strokes … Imagine a V shape with nothing in the middle, fill 1 on one side,
   and fill 2 on the other. When fill 2 is placed, the bottom middle of the V gets filled over the walls because fill 1
   and fill 2 are below mending distance. Ill let you figure out how to fix this. remember fill must be near instant as a
   requirement. One possible way is to bound the mend extra fill only under strokes, as we never want the fill to go
   outside of the strokes that wall it, but instead mend under the strokes. Dont hyperfixate on my suggestion though."*
   Rule: Mend Gaps closes gaps **under** the walling strokes, never past them into another region; fill stays near
   instant. Likely the same defect as the bleed above — verify. LASSO_FILL.md holds the fill algorithm.
   **Fixed Nov 29 (`tmp/nov29-fill`):** bleed and the V had one cause — `FillEnclosedInk.absorb` (the CPU pass after a
   bucket fill with Mend Gaps) counted other fills as ink; its run rule painted a neighbouring fill's narrow tip, its
   island rule painted over a ringed fill. It now takes the cel's painted pixels (`neighbour:`) as `Kind.taken`: never
   added, end a crossing; the seam between fills is closed by the GPU rule under the line only. Tests: 3 logic + cold-start
   `FillContainmentUITests.testMendGapsInTheOwnersVClosesUnderTheArmsAndNeverCrossesThem`, each red without the fix.
   Not covered: a fill on a *different referenced layer* still counts as ink to the mend.
   **Left — stair-stepped edges (9(h)'s photo):** deliberate in code — `FillWindow.fitting` drops below full scale past
   `MetalFillEngine.workingPixelBudget` (183.7 MB / 39 B ≈ 4.7 M px ≈ 2,170² on the iPad 9);
   `FillWindowLogicTests.testAFillPastTheBudgetLandsAtCanvasScaleThroughTheWindow` pins scale < 0.5. Needs a
   full-resolution tiled fill carrying flood/gap-closing/mend connectivity across tiles (e.g. coarse pass for topology,
   then full-res strips seeded from the coarse interior), keeping `MetalFillSession` as the per-tile engine; then flip
   that test to scale 1. **Left — fill is NOT near instant on big regions (MEASURED, sim Debug, CPU 93 % idle):** a
   2,500×4,900 region on 5000² takes 4.8–13.5 s, before and after the fix (bimodal: the ~13 s runs end with the window
   grown to the whole canvas at scale 0.44 — look at the window's repeated growth and re-runs first). Two fill UI tests
   red alone, identically with the fix reverted (not checked on main): `FillContainmentUITests.testBucketKeepsASelection
   ClippedThroughCommitUndoAndRedo`, `FillLiveAdjustUITests.testAdjustingThresholdAfterFillReappliesToUncommittedFill`.
3b. **Raster layer, 5000²: an adjustable fill is followed by `saveFailed` and the next strokes are lost** — found by the
   memory worker on main (`~/PaintWork/nov29-mem-evidence/base-raster.log`; `settleInteractiveState` false; R1
   refusals at `VectorLayer:7524` and `PixelOps:621` in the same run). Not reported by the owner yet; data loss.
3a. **Recolour does not change the hair (owner, Nov 29, build `295db7e7`, Test1 frame 4/5).** *"recolor does not appear to
   be working. Im trying to get the hair to be another color. Should have been as simple as pick hair color, pick new
   color, and boom, but for some reason the hair never changes color even if i put the tolerance all the way up and
   even the other colors start to change color. Im constantly getting memory errors but i cant be sure if thats the
   cause and i doubt it."* Screenshot `~/PaintWork/nov29-recolour/owner-screenshot.jpg` (Recolour panel: source swatch
   a mid grey, target red, tolerance 0.07, softness 0.50, Preserve Shading on; the out-of-memory toast showing). Note
   the source swatch does not look like the hair's light lavender — check what the picker sampled. Not assumed to be memory.
   Owner, same message: *"did your refactors just completely annihilate the state of this app? I swear, nearly every
   thing i try has a bug in it."*
4. **Open lasso acts as closed for every action** (Nov 17 ruling) — merged and installed; owner to check:
   draw an open C, then Copy, To New Layer, Clear.
5. **Scheduler build, S1–S9 (docs/SCHEDULER_DESIGN.md, merged Nov 25; owner rulings §7 pending).**
   **S1 merged, installed (`fe69a7c0`)**: scheduler core, frame reads as R1, one presenter swapping whole
   picture sets. MEASURED (iPad 9 sim, app clock): tap → whole frame **324–347 ms → 39–94 ms** at 5000²,
   **18–27 ms** on 2048×1024. Owner to check on the iPad: step and scrub a baked scene.
   **S3a merged (`ee72796b`), staged**: R1 producers on the scheduler; seven queues and `Pacing` deleted.
   Gate green (app peak 1,108 MiB); R1 `late` 37 (whole-layer renders — S3b's job).
   **Owner ruling Nov 26: a second Fill tap while the first is still drawing is QUEUED** (no pause, lands after the
   first; never dropped). **Built in S3b** (`queuedFills`): no wait is left on the main thread.
   **S3b built on `tmp/nov27-s3b`, NOT merged** (design §6 "S3b as built"): layer pictures repaired in place
   (`LayerPicture`), Undo/Redo copied back from kept pixels (budgeted, evictable), walks cancellable, `rasterizeLock`
   gone (a request joins the walk in flight, an answer pre-empts a bake's). An Undo while a fill is still drawing
   takes that fill back; a second Fill tap while one draws is queued and lands after it (QueuedFillUITests, cold start).
   MEASURED (5000², 40 strokes): a stroke landing repaired in place 11.2 ms vs the whole-cel walk 470.3 ms; Undo copied
   back 1.2 ms. Gate GREEN ×3, undo-phase peak 1,014 / 1,004 / 1,020 MiB (main 1,126).
   Not built: the Move lift's `renderIsolated` still runs on main (left for S5's presentation work, which owns the float).
   **S2 built on `tmp/nov25-s2`, NOT merged — gate GREEN since the onion skin joined the budget.** The red was not
   the half level's own memory: at the undo peak the app sits ~300 MiB above what the budget holds on main and S2 alike
   (MEASURED); the half frames merely fill the budget's slack that main's 95 MiB frames left. The onion ghost (48 MiB)
   is counted now; bake encode streams to disk. Window draws are not a regression: playback ~24 flips/s (main ~11/s).
   **Owner ruling Nov 26, built: kept bakes live INSIDE the scene package** (`<package>/bakes/`; shares, backups and
   duplicates grow by them — accepted); `.bakes.nosync` is gone.
   **S4 merged (Nov 28), the memory manager (= (9)):** design §6 "S4 as built". Then
   S5 three layer pictures, S6 bake throughput, S7 rest, S8 stream, S9 device gate.
   **Owner rulings Nov 25 (design §7):** Q1 — stepping onto a never-drawn frame keeps the previous frame
   until the new one is whole (no soft-first). Q2 — a **Settings option "keep baked frames between launches",
   default OFF**; when on, the bakes are kept inside the scene's package, inside
   the disk limit; when off, as today (emptied at launch). Built in S2.
   Earlier text of this item, kept for its measurements: **Frame steps instant and unstaggered + bake speed** — scheduler stage 2, after (1). MEASURED with
   stage 3 (iPad 9 simulator, playcheck, end to end through a screen probe that reads to
   ~0.3 s): **one step to a whole settled frame 2.23–2.38 s**; **bake 0.19–1.52 s a frame** (six frames
   in 1.1–9.1 s — the frame on screen costs no walk; the spread is the bake waiting for memory behind
   the entering renders).
   Folded in (owner, Nov 21): **zooming out after zooming in on a 5000² canvas, the edges appear a
   moment late** — caused by `d72eb69f`'s window-sized pictures (only the visible window is drawn, so
   newly revealed edges wait for a redraw). Owner: minor, fix along the way. Likely shape: keep a small
   whole-canvas picture under the window so revealed edges show at once (soft) until the sharp redraw.
6. **Undo latency / raster Undo budget** — rides on stage 3's one budget (merged). **S3b (`tmp/nov27-s3b`): Undo is no
   longer the playcheck's peak phase** — a vector Undo/Redo copies back the pixels its edit replaced (no walk, no second
   picture), and those kept pixels are asked of `MemoryBudget` and evicted like any cache. MEASURED: Undo copied back 1.2 ms at 5000²; undo-phase peak 1,004–1,020 MiB over
   three gate runs (main 1,126). Left: raster
   Undo still holds whole rasters per step. S4 (merged): every undo step is an entry of the one budget; the 192 MiB cap is gone.
7. **Re-check against `main`, then fix what remains:** stroke latency and pan hitches (open: live stamping
   `DabImageCache.stamp` on main, Core Animation converting every landed picture on main because
   `RasterSurface`'s byte order is not CA-native, the lift's `settleCelContent()` rendering one
   window-sized eraser picture on main), rapid-edit whole-iPad failures, Liquify shown while held,
   Move-exit gap, the red `SelectionEditUITests` swatch test.
   **Stroke-lift flicker (owner, Nov 26 on `ee72796b`: *"placing down a stroke still causes a brief flicker in the
   layer sometimes"*) — root-caused Nov 27, fixed, owner to confirm on the next build.** Two causes, both *ink drawn
   twice*, which only a translucent brush shows: (1) `retireUnlandedInk` left `heldInkView` up for ~340 ms after the
   base landed; (2) the flat row's under picture (`15327706`) put a copy of the frame under the transparent hosts
   after each lift — now **masked to the part of the canvas no host has drawn** (`maskUnderPicture`).
   `InkContinuityProbe` + `InkContinuityUITests` fail on both. The same rule covers erase (erased strokes
   reappearing briefly) and frame changes: the screen never shows a mix of old and new pictures — hold the last
   complete picture until every part of the new one is ready. Owner, Nov 25: check on the next build whether
   *"brief flickering when i lay down multiple brushstrokes"* still happens before any more work.
8. **Canvas freezes** — merged Nov 25 (`71f4fd6e`): one touch recognizer of our own replaces UIKit's pan /
   pinch / rotation / tap web (BUGS.md "The canvas stops answering two fingers"). On the iPad since
   `c15ad799`; owner to confirm with fast three-finger redos and palm-down pans in `Ships` and Test1 (a
   `flight-…` with trigger `canvas` is the report to pull; none is the answer wanted). Seven UI tests red on
   old main too, to triage under (7): Distort corner, two `FillLiveAdjust`, `GuideUITests` grid, wide-picture
   Move box, `MenuInterruption` toolbar gap, `testDenyOutsideSelection…`.
9. **One memory manager, not one per feature (owner, Nov 25: *"you decide … different features may have
   different specific memory management behaviors that they want programmed in … with some things needing
   to be strictly real time"*).** Decided: **go, designed together with stage 2 as one page** (time and memory
   are one admission question), reviewed before code. The page must settle:
   (a) *mechanism central, policy per feature* — a feature states facts (how it comes back: rebuild / disk /
   never; cost to get back; predicted next use; smaller stand-ins it accepts) and may supply hooks; the
   manager alone decides when; no feature frees or spills on its own;
   (b) *real time first* — R0/R1 run on reserved memory nothing else may take and never wait on disk;
   spilling and loading are R3 (R2 when predicted next), off main, stopped by a touch;
   (c) *arbitration* — one order (class, then cost-to-get-back per byte freed, then recency), a floor per
   feature so none starves, limits against thrash (minimum stay, no spill of what was just loaded), a job
   that holds memory never waits for more; (d) one disk limit, write rate bounded, spill only what is dearer
   to rebuild than to reload; (e) proof: the gate with a trace — zero R1 waits on disk, zero spill/load work
   on main, hit rates per feature; (f) **use every core** (owner, Nov 25): core counts read from the machine
   (the iPad 9's A13 is the minimum: 2 fast + 4 efficient cores and a GPU) — classes map to QoS (R0/R1 on
   the fast cores, bake / thumbnails / spill on the efficient ones), big jobs split into tiles across cores,
   how many at once set by cores *and* memory (today's bake allows 3), a core always left for the pencil,
   measured as throughput on the device's core count and not the Mac's. Start with layer pictures (~500 of
   888 MiB measured; unedited layers as two merged pictures); measure the stream before touching it.
   (g) **Close the uncounted ~300 MiB (MEASURED Nov 26):** at the undo peak the app sits ~296–304 MiB above
   what `MemoryBudget` holds, **on main too**; the gate's 277 MiB margin over the 888 budget only passes on
   slack. S4 makes that memory asked-for (an R1 reserve, R2 pictures R1 can evict) instead of re-ruling the
   0.48 fraction.
   **S4 built (merged Nov 28): (a), (c) and (b)'s reserve** (design §6 "S4 as built"). Not yet: spill/load to disk
   ((b), (d)), the trace proof (e), (g) re-measured on S4.
   **(h) — Dec 2 (merged, TODO 13 done): no refusal, no partial completion, a flight recording on every failure notice, undo never dropped for memory; follow-up (16).**
   **(h) Owner, Nov 29 — out-of-memory error messages, now HIGH: *"I'm also repeadidly getting the out of memory errors
   and its getting very annoying. I suspect it is because the undo cache triggers it, then it discards, then it fills up
   again and triggers it. Maybe its something else. Regardless, errors that keep popping up is infuriating when you are
   just trying to work. Those pop up error types should be very rare and ideally non existent."*** Test his theory first
   (S4 made undo steps `.never` budget entries that only a memory warning trims — a budget full of undo refuses every
   grant). The fix is the bound, not a quieter notice: undo held to a bound in memory and spilled to disk, so a refusal
   (and its notice) is rare. Earlier (low priority, overview only): no unbounded memory anywhere.
   **Fill with broken borders — possibly related, NOT assumed (owner: *"I would not be so confident as to blindly assume
   they are the same error … There could be a decent chance though"*). Diagnose it on its own evidence (owner, Nov 29, photo + recording):** *"When a fill is placed and the
   settings are being adjusted and the user is panning the canvas sometimes it fails to fill properly and has weird
   borders. Recording is on ipad, last bit."* The photo shows the `.outOfMemoryToDraw` notice (*"ran out of memory
   drawing a canvas this large — some of the picture was skipped"*) over a fill with stair-stepped, gapped edges.
   `~/PaintWork/nov29-fill-borders/` (recording-20261129-033227-…jsonl, owner-photo.jpg). Prove the link; if the fill
   is wrong without a refusal, it is its own bug.
   **Found (memory worker, Nov 29): not a refusal** — the stair-steps come from `FillWindow.fitting` working at scale < 1
   once the fill's window exceeds `MetalFillEngine.workingPixelBudget` (fixed by `CompositorBudget`, not free memory);
   the notice was coincident. Belongs with item 3.
   **Owner rulings, Nov 29 (memory):** (1) *"the memory popup errors arent a single error. Theres like maybe 2 or 3 that
   constantly keep popping up"* — identify each. (2) If a fill was refused for memory, the memory manager failed: a
   direct canvas action (stroke, erase, fill, Move) outranks everything; *"The undo steps at the bottom of the stack …
   would be the one of the lowest prioritys because the user will likely never undo that far."* (3) **Undo: about 5
   steps in memory, the rest offloaded to disk; if disk gets dangerously high, delete the oldest.** *"if the bitrate on
   the disk allows them to do instant undos from disk then i dont see why we ever need to keep undo steps in memory"* —
   measure disk undo latency and keep in memory only what disk cannot serve instantly. (4) **Nothing may grow beyond
   O(k) memory without spilling to disk** — *"We have very limited memory on this machine, so anything that has over
   O(k) memory complexity and also does not cache to disk should ideally not exist, or else we risk a crash."*
   (5) **The memory manager is broken (owner, Nov 29):** *"it may not just be an error, the apps functions are actually
   likely degraded because of it … Ideally the app would have functioned just fine even with all this overloading, but
   it does not … you promised much lower memory after the scheduler, yet now i get errors that it is overloading
   constantly. Thats quite a significant regression from before the memory management was implemented … i would even
   consider the possibility of a memory leak or many … the fact that a build like this passed every test and shipped
   onto my ipad is by itself a significant failure of both delivery and the gates."* A/B against `eb58e751` (pre-S4),
   leak check, and a gate that FAILS on any memory notice, refused direct action, or growth across cycles.
   **Built and merged Nov 29 (`tmp/nov29-mem`):** the popups were `workNeedsMoreMemory` (×7 in a 60-edit 5000² session
   on main, from a refused R2 flatten, `PixelOps` rasterizeUncached) and `outOfMemoryToDraw` (×3, refused R2/R3
   renders, `VectorLayer` renderLocalContent); the device's third is probably `undoHistoryTrimmed` (not reproduced).
   Each background refusal raised a notice AND trimmed every cache by half — the degraded tools. Now `MemoryPressure.signal`
   delivers only R1 refusals; R2/R3 wait and retry silently. Undo: owner's theory refuted for vector (≤1 MiB) but true
   for raster (each step double-charged its pictures as a `.never` entry); now 5 steps per stack `.soon`, older spill to
   disk through `RasterSource`'s existing store via `MemoryBudget.entry(spill:)`, disk cap min(4 GiB, free/10,
   free−2 GiB) then oldest dropped. MEASURED: Undo of a whole 5000² picture from disk 133–135 ms on the sim (iPad 9
   ESTIMATE 200–800 ms). `LongEditSessionMemoryUITests`: 0 notices, 0 R1 refusals, fills whole, 56 undos right — red
   on main. Fast tiers 5,805 Debug + Release; playcheck GREEN (app peak 1,009 MiB).
   **Left:** (1) A/B the long session on `eb58e751` vs main (refusals per class, footprint every N edits); (2) leak
   check (back to baseline after idle / cleared history?); (3) the long session in the install gate, failing on any
   notice, refused R1 or growth; (4) still unbounded: vector undo steps (no element codec short of the save JSON;
   O(steps × elements)), `RasterResidency` (a never-evicted entry that can hold the whole budget), kept-pixel patches
   (up to one picture per vector cel); (5) the bake cannot finish while he edits (R3 refusals climb ~4 per box of
   edits; evicted memos still held by a host free nothing — S4's note).
   (6) **Regression sweep approved** (*"Do the sweep whenever. Getting the app in a working state is priority, although
   the recolor is lower priority"*): after the memory fix, drive every tool on a Test1-sized scene against a
   pre-scheduler build and fix what broke as one batch (~500k–800k tokens to find, ESTIMATE). Owner doubts a repo-wide
   AI sweep finds much — drive tools and compare pictures, don't read the repo. *"saved a recording of the
   ipad running out of memory and throwing an error. I dont see anything else wrong other than that error."* Build
   `295db7e7` (S4), Test1, 5000²: `recording-20261129-023425-…jsonl` pulled to `~/PaintWork/nov29-oom/` (Jetsam /
   crash logs not yet pulled — the iPad went to sleep; `tools/pull-ipad-crashes.sh` when it is available). And:
   *"Do certain things scale memory wise with non constant memory O(n) complexity? … if anything that takes memory
   without a defined upper bound exists, it may run out of memory. For example, does the move tool take more memory
   the more objects it selects? or does undo do that too? like for example it can cache part of the undo stack to disk
   if memory gets too high, thus achieving O(k) memory complexity assuming infinite disk. These are things the
   scheduler/memory manager should automatically manage."* Ruling: **every consumer has a defined upper bound**; what
   grows with the document or the history (undo steps, a Move's selection, clipboard, caches, recordings) is held to a
   bound in memory and spills to disk, managed by the memory manager — not by each feature (= (b), (d)). Also asked:
   *"what is the current memory the app takes made up of approximately? Like 20% undo steps, 60% gpu canvas rendering,
   etc."* — a breakdown by category (counted by the budget and the uncounted gap) to plan what to cut.
   **(i) Owner, Nov 29 — render only through the viewport?** *"does the layers full size pictures bit rise with canvas
   size? … if we render via viewport, the resolution would be fixed … is rendering only through viewport possible,
   without downside, and will decrease memory consumption?"* Answered: yes they scale with canvas area (95 MiB per
   picture at 5000²); viewport-sized tiles + a small whole-canvas stand-in would make it scale with the screen instead,
   at the cost of redraws on pan/zoom. Low priority; design conversation before any work. (Baked frames: already on
   disk; memory holds only a fixed read-ahead ring, `frameRingByteBudget`, not one per frame.)
10. Audit follow-through, streaming on the real link, smaller asks below.
11. **Liquify lags and 100% only smudges (owner, Nov 26, on `ee72796b`).** *"liquify needs to be real time. It seems to
    lag alot. Also when power is set to 100% (default) it should be powerful enough to completely grab the original
    point under the pen, not just drag it like a smudge."* Liquify keeps up with the pen (SCHEDULER.md rules); at
    100% the pixel under the pen at touch-down stays under it for the whole drag (a grab, not a decaying push);
    lower power blends toward today's smudge. Also: *"liquify needs a visual indicator of how big the brush is when
    a stroke is being made. same circle thing as the eraser."* — reuse the eraser's size circle (same view) while
    a Liquify stroke is live. Owner order: **after the scheduler (S2–S9)**.
12. **Puppet warp — a Move mode (owner, Nov 26; Nov 27: *"make the queued puppet a move mode (like freeform or
    distort)"*).** A mode of the Move tool beside Freeform and Distort, acting on the selection (or the cel); not an
    Edit-menu icon. **Raster and vector** (raster pixels bend like Liquify; vector points move, staying crisp and
    editable); **pins: tap inside the selection to drop pins, drag one and the shape bends around it while the
    others stay put, tap a pin to remove it, commit with a button, one undo step.** No rotate handle. Reuse the
    ARAP solver (vector interpolation's lattice+ARAP) and Liquify's raster warp; build no second deformer. Owner
    order: **after the scheduler**, beside (11).

## Current — iPad build `ee72796b` installed 2026-11-26, owner check pending

- [ ] **November 16 iPad test (owner, Test1, 5000², 5 vector layers).** *A build this faulty must never reach
  the iPad; fix everything, audit the repo for spaghetti, keep going without stopping* — the audit looks for
  less-visible defects of the same kind. Shipped Nov 17, **owner to confirm:** Undo lag, the circle-and-line
  Fill (Mend Gaps with Reach sufficient must cover beneath the line while keeping the circle's outer
  boundary), rapid draw/Undo, orange bars on entering Test1. Owner also recalls Fill latency and a crash
  when rapidly filling several regions.
- [ ] **`SelectionEditUITests.testTheColourSwatchOpensThePickerOnTheLinesOwnColourAndTheLineFollowsItLive`
  red on an iPad 9 simulator:** `emptyToolbarPoint` finds no 44 pt gap in the portrait toolbar (the stale
  premise fixed in `GraphEditorFingerUITests` by launching landscape); same in `SelectionEditLiveUITests`' two
  picker tests. Also red on `main`: `SelectionAndMoveUITests.testDenyOutsideSelectionClipsStrokeUntilToggledOn`
  (Rectangle mode).
- [ ] **Fix the November 16 audit findings** ([docs/AUDIT-2026-11-16.md](docs/AUDIT-2026-11-16.md), 18
  ranked). Repeating defect: RAM-derived budgets (192 MiB on iPad 9) tested at 2048² that silently decline,
  scale down or drop history at 5000². Liquify's notice still says only "couldn't be prepared". **Open:** the
  canvas-size ceiling measures the app, not backboardd's 1,850 MiB; three bitmaps per vector cel; unbounded
  static caches; commit/un-suppress still invalidates `.everything`; `renderIsolated` on the main thread. Add
  a gated 5000²×5-layer fixture for every budget consumer (`DeviceStressUITests` is the device half).
- [ ] **Raster Undo at 5000² is one whole-cel step (190.7 MB)**, now charged to the one budget (S4) as a `.never`
  entry, so a few raster steps crowd out everything else. Price raster steps by dirty tiles, as vector steps
  already are (0.11 MB a stroke).
- [ ] **Fix severe Undo latency.** Owner: drawing is responsive on the latest Release, but Undo still has
  *"enormous latency"*. No new broad audit or testing/storage framework. Leads: settled Undo's clipped repair
  copies a full image (~95 MiB per 5000² bitmap; PERFORMANCE.md §11.11b); On Top stream surface work shared a
  serial queue with vector rendering (a separate stream worker is in the source — check it was the delay). On
  the iPad: one Undo per quiet interval, stream off vs a moving On Top stream, counting rasters and timing tap
  to ink disappearance; pair an Undo press with the accepted base picture in the recorder. Change the
  renderer only if that comparison supports it.

## Open reports and asks

- [ ] **Auto-resigner ("PaintApp is no longer available", ~10th time; owner Nov 20: *"Fix it well and fix it
  once"*).** Merged and live ([docs/RESIGN.md](docs/RESIGN.md)); the install stage now defers while the app
  runs. **The first real expiry (Nov 28 03:31 UTC) did NOT renew: Xcode had no Apple ID account.** Owner, Nov 28:
  *"this is like the 4th time it failed because Xcode signed me out. Why does Xcode randomly keep signing me out,
  and fix it so this error never happens again if possible."* Found: the account was **removed** (empty account
  list, `Xcode-Token` keychain item gone; Xcode's plist last written Nov 25 00:10) between Nov 20 22:31 and
  Nov 25 00:10 — days before expiry, invisible because an unexpired cached profile builds with no account. Same
  shape as Sep 13. What removed it is not proven: our tools ruled out (no writes to Xcode's prefs or keychain),
  portal-call revocation ruled out; plausible: our scripts set a 1-hour auto-lock on the login keychain
  (`set-keychain-settings -t 3600`). **Fixed (`tmp/nov28-signout`):** the resigner checks the account every tick
  (local read, no portal call), notifies within 5 min while the build still has days left, signs on the first
  tick after sign-in, and no longer sets the keychain lock. **Owner to do:** sign in at Xcode → Settings →
  Accounts; optionally untick "Lock after 60 minutes of inactivity" on the login keychain (Keychain Access).
  `deploy.sh` no longer sets the lock either. **Renewed Nov 28 20:20 EST after the owner signed in: `295db7e7` (S4)
  installed, profile to Dec 6.** Open: the next expiry renews unattended, and no further sign-out goes unnoticed.
- [ ] **Crash catcher (owner, Nov 19).** Merged and installed: `UncleanExitWatch`, MetricKit diagnostics, the
  fading reopen notice, `tools/pull-ipad-crashes.sh` (pull only when the owner asks). Owner to confirm on the
  iPad (a force-quit is a background end and rightly reports nothing; a real backboardd Jetsam or Xcode's Stop
  while drawing is what raises it).
- [ ] **Intermittent whole-iPad failures during rapid edits.** Black screen and brief restart during draw →
  Undo → draw; a crash after repeated Fill (Nov 11); **rapid To Cross erasing on Test1 (4096²)** triggers it.
  Coincided with a running stream. Compare with and without a stream; check native stream-host rebuilds, Fill's
  full-size reference image (~95 MiB a pass with a stream in the reference) and preview-to-base handoff.
  Preserve exact Fill pixels; measure before naming a cause. Possibly the 1,850 MiB backboardd finding.
- [ ] **Show vector Liquify while the stroke is held.** Live-preview fix installed; **real-Pencil
  confirmation is open.**
- [ ] **Confirm the one-tap Move report in Test.** Lasso visible vector ink and tap Move once; the untouched
  box stays up; one Undo cancels the zero-nudge lift. Use a disposable copy for a drag or Set Down. Also
  verify older physical workflows on real scenes (clipboard menus, Mend All Fills, saving and recovery).
- [ ] **Move-exit gap.** Owner prefers the lifted drawing stays visible until the compositor's finished
  picture shows; stream displacement after release or Set Down. (Status unclear — check whether the shipped
  Set Down continuity covers it.)
- [ ] **Windows streaming on the real link** — see (27). The stream host's TCP accept can replace an active
  iPad, so probe only from the real desktop session with Kevin; avoid hosts that repeatedly prompt for
  firewall access; do not poll an unreachable host. Qualify bounded Windows discovery (DNS name limits) on
  the real host too.
- [ ] **Deferred: view previous crash reports in the app**, like recordings. Owner: *"at some point if it
  is possible."* Wait until requested.
- [ ] **Retire the inline legacy migrations** (compositor Input A/B slot ranking; pre-group-property
  marker) through the one-shot package repair, preserving Projects/Backups/Trash and order, then delete the
  decoder branches. (Status unclear — check.)
- [ ] **Bound stream timing storage between displayed pictures:** keep only count, total and max in the
  existing measurement owner, preserving cadence and log output. (Status unclear — check.)
- [ ] **Smaller audit findings from October 29 (status unclear — check each against `main`):** shape handles
  divide by a non-positive canvas scale during a tiny pinch (reuse the object overlay's guard); a placed
  picture saved at scale 2 reloads at scale 1; Release UI-test target should build only the active
  architecture; compiler-warning triage (259 occurrences — no blanket `nonisolated(unsafe)`, no scheduling
  changes without tracing callers).
- [ ] **Architecture audit follow-through (status unclear — check).** Owner, 2026-10-24: *"codebase
  cleanliness and good architecture as well as performance is a priority"*, *"Zombie code or bloat … should
  be dealt with. Dont be afraid to prune."* Findings in docs/ARCHITECTURE_AUDIT.md, most reported implemented;
  run whatever final-source gates were never run once on `main`. Mode3 (To Cross) final Release cost and the
  crash cause remain unmeasured.
- [ ] **macOS prompts for ChatGPT access to OneDrive / other app data** (cause unproved). Keep scope to the
  repository, PaintWork and owned-simulator paths; do not scan cloud folders or change privacy settings.
  (Status unclear — check.)

**Owner working rulings that outlive any item:** an owner report lands here before any worker starts; a
blocked release must not stop other open work; root causes, not workarounds; old files are repaired once by
a throwaway script and the decoder knows only the current format.

---

## (27) Stream the computer's screen as a layer

Built through stage 4 ([STREAM.md](docs/STREAM.md)). **Remaining is stage 5 on the real link, with the owner
at the laptop.** The brief (2026-09-13), as it still constrains: stream the Windows screen as a layer live
(Blender rotoscoping); a Windows-side drop box for images/videos and, if possible, iPad export back; one layer
holding the stream object; options bar with Freeze and Bake Frame (Bake splits the cel and replaces the stream
with an image of that frame); *low latency, must not lag the main thread*; movable with Move; *many screens or
one specific app*; a streamer that could one day merge into a Windows build of the app; the computer may be
turned off and on mid-session; *"stream layers actively moving do not have to be rendered."*

- [ ] Owner streams Blender to the iPad and rotoscopes over it; source switch, window close, laptop lock
      and reboot behave as STREAM.md §4.5 / §2.8 say.
- [ ] End-to-end latency measured on the real link (a clock on the laptop screen beside the iPad); tune
      bitrate/GOP if needed; numbers into PERFORMANCE.md.
- [ ] The redraw tick's cost measured on the iPad (STREAM.md §8: the `ScreenStream` log line or the bar's
      `streamBar.tickSummary` marker).
- [ ] Owner-verified: Ctrl+V of a bitmap into the drop box (not exercisable over SSH).

---

## Deferred by the owner — written down, not work

- **(22) Select multiple cels at once.** Deprioritised 2026-09-07. The menu row exists, disabled; no
  cel-selection state exists.
- **(10) Linear light as a blend-mode option.** Deprioritised. No colour-pipeline setting exists. (The
  Oklab strand, "(10a)", shipped.)
- **(37) Brush engine stage 12 — `.abr` / Procreate `.brushset` / Clip Studio `.sut` importers.**
  Owner, 2026-09-06: *"skip the importer for now."* Dropped; do not reopen. Owner-side: their tuning pass
  over the other nineteen presets and a real-Pencil tilt test. BRUSH.md §13 holds nine open questions.

## Later — the long-term features

- [ ] **Audit for code specific to this iPad (very low priority, owner Nov 25).** Only as part of a Windows or
  Android version, if he ever decides on one. The standing rule (AGENTS.md) covers new and touched code.

None is designed; each needs its own conversation with the owner before it starts.

- **(28) Audio.** Its blocker is gone (`PlaybackClock` shipped); no audio playback code exists.
- **(30) Video editor.** Its RENDER dependency is met.
- **Interpolation overhaul.** Owner, 2026-10-22: *"Interpolation will probably be overhauled sometime
  soon so it works better. I'll let you know in the future."* Do not research or implement it now.

## Carried — deliberate, and not an ask

- **The raster Move's undo half.** `finalizePendingGesturesForHistoryAction` has fill, shape and text
  arms and no raster-float arm.
- **Freeform text's minimum-size exemption** is still unruled.

---

## How to read and keep this file

Items are in queue order and leave **whole** when merged, not when a branch exists (owner, 2026-09-06:
*"Basically I want to be able to read the tasks on TODO clearly without already finished tasks."*). Write
what the artist sees or wants, the current lead, and the owner's own words where they constrain the fix;
receipts and gate counts belong in `git log` and HANDOFF.md. Check an existing item before adding one in
different words. Cite a symbol, not a line number. Three in flight at once unless the extras need no
simulator. Verify a status before trusting it, including this file's own. Do not re-add a finished item to
make a citation work.

**Old files are repaired once, never read forever** (owner, 2026-10-10: *"no legacy code … repaired by a
throwaway script the session makes"*): a format change ships a one-shot repair of Projects, Backups and Trash
at launch; the decoder knows only the current format; the repair is deleted once the owner confirms.

The measurement baseline is [PERFORMANCE.md](PERFORMANCE.md) §1 (the owner works at 2048×1024, though the
Nov 16 test scene is 5000²).
