# TODO

The owner's asks, live. Recorded when they arrive, deleted whole when done **and merged**.
[BUGS.md](BUGS.md) is for what *we* find; [HANDOFF.md](HANDOFF.md) is the checkpoint, never the only
record of an outstanding task. "(status unclear — check)" means verify against `main` and `git log`,
then delete or fix.

## Queue — the order work happens in (owner, Nov 21: *"communicate better … plan correctly"*)

Every status report to the owner lists this queue with each item's state, not only what is in flight.
"Installed" means the code on `main` — an ask below that is not marked shipped is **not** in it.
Numbers are stable; a gap is a finished item.

**Owner ruling, Dec 3 night — scheduler and memory manager first; bug items wait:** *"if all the bugs are from the
memory and scheduler which is built but not released … it is a waste of tokens to fix them when the fixed scheduler
would fix them anyway … make the scheduler and memory manager actually work without bugs if it isnt already. All those
bugs should then have no need for an agent."* So: TODO 18 is the one engineering item until it is merged, installed and
better than the pre-scheduler build on every axis with no crash or memory notice on the iPad. Bug items (20, 2, 3, 3b,
6, 7, 9, the red UI tests) get **no worker** until then; afterwards each is re-checked on the installed build with its
existing test or recording — whatever still fails is either a scheduler/memory defect (back to 18) or independent (then
it gets a worker). The recorder now holds the whole scene (`tools/recording-scene.py`): it is how those re-checks are judged. Exception noted: TODO 20's
reproduced Multiply case (`LivePairCut.overHost`, b0d95791, Oct 10) predates the scheduler; re-check it after 18.

**Owner, Dec 4 ~3 am (asleep until ~1 pm): "Run until you run out of weekly usage."** Keep workers going overnight
within the Dec 3 ruling (TODO 18 first; bug items wait). Status reports list this whole queue with each item's state —
he called out that the reports skipped it. Finished worker sessions are archived (the agent-sessions mod is being
extended to do it automatically).

**Owner, Dec 4 evening (Max 5x plan; weekly resets Dec 9/10): "if you can run things in parallel or make the worker faster
somehow that would be ideal … burn through tokens (efficiently) and then reset and burn again."** So: work beside 18 that
the scheduler cannot fix runs now — the red UI tests that are iPad-9 test premises (toolbar-gap helper, keyboard, geometry;
they fail on main and are not app behaviour), docs-only specs for 11 and 12 (build still waits for the scheduler), and the
A/B harness prep for 18. Bug items the scheduler might fix still wait. The Mac, not tokens, limits simulator work: timing
runs (A/B, playcheck) get the machine to themselves.

**Owner, Dec 4 night: *"mac is no longer assumed quiet. I feel like todo 18 is taking so longer than it should"*.** So:
no run waits for a quiet machine (interleave and sample more instead); TODO 18 merges as soon as its correctness gates are
green (playcheck ×2, fast tier, full UI suite with no branch regression); the A/B against 5e5bf15a then gates **staging for
the iPad**, not the merge. A loss it finds is fixed on main before anything is installed.

**Owner, Dec 5 ~7:30 pm, first minute on the installed 18 (`c7cbdde9`), Test1:** *"i tried going in the canvas, hiding
a layer, and it took a few seconds to render and then it displayed the current layer on top for a second and then
rendered properly … Clicking the hide button is a user action that changes something on the canvas so it should be
classified into high priority, so why is it like this? Are you really sure this scheduler actually works? … I am scared
there will be several more bugs."* Recording `~/PaintWork/dec5-hide-evidence/recording-20261205-192351-…jsonl`: hiding
Layer 7 (HSV Shift, in a folder above the active Layer 3) at 2.29 s; the canvas stays on the old picture until 10.76 s,
then shows the live pair with the active layer on top (TODO 20's symptom), and is right at 13.48 s; memory held ≈ budget
(888 MiB) with refusals 12 → 18 meanwhile. **Item 190, top of the queue:** a visibility toggle (any one-tap edit of the
layer stack) must present the right picture at R1 priority — fix it, and gate every one-tap stack edit on a Test1-sized
scene with a measured edit-to-correct-picture time against the pre-scheduler build. TODO 20 is re-opened under it (the
recording now has the stack). The sweep (18 (d)) must time edits, not only compare pictures.
**State, Dec 6 (`tmp/dec5-hide`, not merged).** Done there: a hidden grade or blend no longer sends the hosts over the
frame (`aa26f666`) and a plain active layer stays in the picture under the layers above (`c6a248f8`) — the wrong order;
the live pair is an R1 job that R3 parks behind (`d1cf775d`); **a pair walks each layer once** — an answer pins the memos
it reads for its length (`VectorRenderCache.pinning`): without it a hide's pair walked the 4,142-stroke layer once per
strip, 30.6 s against 5.2 s (Debug); and **a stale pair is cancelled** when its landing would show nothing
(`LivePairRebuild.isStale`). `HideSceneUITests` times all 16 one-tap stack edits (reorder included) and asserts every
picture and ≤ 4 pair walks an edit. **Fixed on `tmp/dec6-pair` (Dec 7):** the two wrong live pictures (an onion ghost
shown without the cut the budget refused, `447ab60d`; a blending or clipped active layer drawn plain between the halves,
`67df7db8`); an edit the bake has not caught up with is answered by the live pair again (`c225bd39`); and effect-off's
extra pairs (the budget took a pair that landed over a bake that did not hold the document, so the gate asked again —
`LivePairAtRest`, `7d382d63`). `HideSceneUITests` asserts `pairsAsked > 0` for hide-grade, opacity, blend and
effect-off, `wrong 0` on every edit and ≤ 4 walks: three Release runs Dec 7 passed (effect-off walks 3, 4, 4). The edits
show sooner than main in both interleaved Release pairs: hide 1.2–1.4 s against 3.0–9.2 s; effect-off 6.6–7.7 against
10.1–30.2 (PERFORMANCE §40; Mac under load; iPad timings pending). Still not near R1 (100 ms): a pair re-walks the memos
R2/R3 evicted at rest (2–4 s a ~4k-stroke layer) plus the composite. **Owner, Dec 7: `.soon` declined as it stands**
(measured: shown 0.3–1 s instead of 5–7 s, but 287–406 MiB at rest, memory refusals ~240 instead of 15–26, and a reorder
that never settled — PERFORMANCE §40). Revisit only with a cheaper way to keep pictures warm.

**Owner, Dec 5 ~8 pm: *"the scheduler should not have any regressions and perform better … absolutely no more of this
where i playtest for 5 minuites and find tens of bugs and regressions. NONE."*** AGENTS.md bar 7: no install without the
timed sweep (every tool and one-tap stack edit on a Test1-shaped scene, touch-to-correct-picture against the installed
build and the pre-scheduler base, pictures compared). And on TODO 40's guide screenshots: the in-between ball is
garbled, its outline does not connect — the engine must be rigid first (INTERPOLATION_V2 §12 R8).

**Owner, Dec 5 ~8:15 pm — TODO 191, the interpolate bar becomes a dock menu:** *"shouldnt it also make more sense for
the interpolate menu that appears above the timeline to be the same type of menu that appears in the move or select etc?
… If so then transfer cleanly and remove the bloat code."* Confirmed: Move (`MoveTransformBottomBar`), Select
(`SelectPanel`) and the stream bar dock through `DrawingView`'s `.bottomDockCard`; `InterpolateBar` is the only bar with
its own chrome, mounted in `AnimationTimeline`. So: move it onto the bottom dock with the same card, the same replace-not-
stack rule as Move over Select, delete its bespoke chrome and placement code, carry the rename Guide → **Path** / Clear
Paths (TODO 40). This supersedes `InterpolateBar`'s Nov layout note "pinned directly above the animation timeline".
After TODO 40's R8 engine work merges (same area). **Owner, Dec 6 — one name for "make it plain drawings":** the interpolate bar's
Commit, "Bake Animation" (keyframes) and a video's "Bake to Images" all become **Convert to Drawings** (and the 3D
layer's, later); done in 191's pass since it rewrites the bar and `AnimationTimeline`. "Bake" stays for the frame
cache — *"Bake can mean multiple things but I dont think theres a circumstance where they can be mixed up"*. **Built on
`tmp/dec6-dock`** (Dec 6, not merged): the bar is a `bottomDockCard` in `DrawingView.bottomDock`, one card on the dock —
Move, Select, Add Text, a gradient or a rail-raised bar replaces it and gives it back; an effect layer's or a stream's
bar gives the dock to it; its strip, chrome and `CommandRowLayout` are gone (product code −251/+176). Path / Clear
Paths (the code keeps `guide`); Commit → Convert to Drawing; a block's Bake to Images and Bake Animation → one Convert
to Drawings row and alert; the stream bar's Bake Frame → Convert to Drawing. **Owner, Dec 6: the layer's Bake (TODO 131) becomes
Convert to Drawings too** (rename to do: `LayerPanel` row and alert, `CanvasManager+Bake` title, the "Baked." notice;
identifiers stay).

**Owner, Dec 6 — TODO 192, cheaper compositing and baking:** *"it takes a lot of effort to build every single pixel on
every frame and then bake it for each frame. This matters when you change one thing in a frame or multiple frames and
also when they generate at the start. There might be a bunch of optimizations that involve just changing certian places
or certian transformations of the previous bake, maybe other frames, or simply optimizing the effects. I bet you can find
a bunch of cheap wins."* His examples: a moving object over an otherwise still scene — keep the still scene and render
only the mover per frame; an area that does not change between two frames is not rendered or stored twice. Disk for
speed is the agent's call: the bake cache is temporary, but several GB on the iPad matters. *"And if there are other
performance easy wins elsewhere you can work on them too. Just remember solid clean no bloat architecture is a
priority."* Already built (RENDER.md): content-addressed frame store, so a hold is one file; a 512 MiB store ceiling;
the live pair keeps below/above for the active layer. Survey done Dec 6 (PERFORMANCE.md §39, `BakeCostBench`):
compositing is 90–95 % of every bake, disk 1.5–3 %; the R3 bake runs ~80 strips a frame because `stripBudget` charges
standing pictures twice. **Steps, in order** (each after TODO 190 merges, each passing bar 7's timed sweep):
(1) plan strips against the room really free and pin the frame's pictures across its strips — small; gate the bench's
bake rows and `tools/ab-ipad` on the iPad (which also prices Metal's chunk on the device); re-run the bench;
(2) attribute the 0.6 s a frame a dedupe-only pass costs — a diagnosis, can start any time; (3) damaged-tile re-bake and
tiles stored once by content — as VIEWPORT_RENDER V6 on V1's tiles, not before; (4) the still scene composited once a
span — only if a cold span bake still matters after (1) and (3); (5) effects bounded to their coverage — only on
device evidence. Owner, Dec 6: *"animation is a lot of cel shading … on 16k canvas … most of it is probably going to be
just white. This also applies to baked frames too."* — §39 items 7–8: a single-colour tile stored as its colour (cel
art 5000²: 41 % of tiles, 35 of LZ4's 44 ms decode; a 16k board 80 %; Test1-shaped scribbles 0 %) lands inside
VIEWPORT_RENDER V1; LZBITMAP (2× smaller and ~3× faster to decode than LZ4 on painted content, Mac) needs an iPad
decode run first — that run can start any time, adoption is in V1.

**Owner, Dec 6 — TODO 193, a small profiler in the perf HUD:** *"in the small tab that when clicked shows fps, it could
be beneficial to show a little profiler, like memory usage etc."* `PerfHUD` (speedometer toggle at the rail's head) shows
fps, ms/frame, layers and cels today. Add memory and the app's own health numbers, sampled only while it is shown.
**Built on `tmp/dec6-hud`** (not merged): five more lines at 2 Hz on a timer that exists only while the HUD shows — footprint / limit and GPU, budget held / total and refusals, late R1 answers and the last one's wait+run, the bake bar's unbaked frames with the baker's state, frame-store disk and thermal state. Left out for want of a cheap source: R1 work pending, the baker's step name, a tap-to-expand view.

**Owner, Dec 6 — TODO 194, brush size limits in pixels:** *"on larger canvases, the minimum size of a brush may be too
big, so i think its best to fix the minimum size of the brush to something like 1px, while we have the maximum size be
something like canvas size."* Today `BrushSizeCurve.minPercent` is 0.1 % of the shorter side (5 px at 5000², 16 px at
16k); the maximum (100 % of the shorter side) already matches. So: the slider's floor is 1 canvas pixel on every canvas,
the log curve runs from there to the shorter side, for every stroke tool (one curve, TODO 79).
**Built on `tmp/dec6-brushfloor`** (not merged): `BrushSizeCurve(extent:)`, the Size pop-up reads "N px" below 1 %.

**Remaining work, in the recommended order** (triaged Dec 3 against `main` `f7ad475d`; small ≈ one worker pass,
medium ≈ a day of workers, large ≈ several):
- In flight: **18** scheduler/memory — merged `d540267e` + fix `a98c7afe`, iPad A/B passes; the full suite (Dec 5, `6bb6cf30`) found one regression of its own (stepping over hidden layers, `39543536`), fixed Dec 5 (`3041fb78`: a hidden active layer gets no live picture); installed on the iPad Dec 5 (`c7cbdde9`); the owner's first minute found TODO 190 (hide = 11 s; `tmp/dec5-hide`: wrong order fixed, pairs walk once, the hide still waits for the bake — see 190's state); **40** steps 1–6 merged; **11** L1–L3 and **12** P1–P2, P4 merged; landing fix merged (35's last red); **20** layer order fixed on `tmp/dec5-hide` (owner to check on Test1).
- **3b** raster fill then `saveFailed`, strokes lost (data loss) — re-check first, may already be fixed; small.
- **Red UI tests**, so the full suite can go green before staging — medium. Of main's 35 (Dec 4 full run), **33 fixed**
  (`00cdcae0`, `395d4f64`): app bugs fixed — Select panel and colour wheels layout, the interpolation bar drew Reproject over
  Commit on an upright iPad 9, the crash catcher wrote marks while unarmed (simulator only); the rest were test premises.
  Left: **UnlandedInk both strokes** — a real regression from `ebb92458` (the landed base and the live ink are minified by
  different filters, a 2-px edge at the iPad 9's 0.736 scale); ruling: the landing must be invisible, one resampler for
  both; worker on `tmp/dec5-landing`. **PlaycheckGateUITests** is load-dependent (memory inside the gate every run; red at the
  HSV settle or fill only at 0–51 % idle, mostly Debug) — confirm green on the full suite run. Then the full UI suite on main.
- **2** content vanishes while a Move is resized (builds on 18's S5) — medium.
- **3** big fills: stair-stepped edges and 5–13 s waits — large.
- **9** memory follow-through (long session in the gate, leak check, remaining unbounded owners) — medium; much overlaps 18.
- **6** raster Undo priced by dirty tiles — medium. **7** stroke latency and pan hitches — medium.
- Intermittent whole-iPad failures — unclear until it happens again with the crash catcher on.
- **Audits**: fixes that never reproduced, Nov 16 findings, legacy decoders, warnings — medium.
- **5** scheduler S6–S9 — large.
- Features: **11** Liquify real time and grab — medium; **12** Puppet warp — large.
Not work for us: the list under "Waiting on the owner's check" (including Windows streaming, stage 5).

40. **Rebuild the auto-interpolation engine from the bottom (owner, Dec 4).** *"this could be a good time to start the long
   awaited auto interpolation engine rebuild … you have 2 (or more) frames as reference and it creates a third in between. The
   problem is that the current design only works for the most basic of shapes. Part of this is that it seems to move each
   stroke individually, so you end up with a bunch of squiggles moving to different places. … We need to somehow generate an
   in between frame using brush strokes between 2 frames. It needs to account for thick lines caused by many strokes overlayed
   on each other … some things id like to remove right now are the color groups that get automatically assigned and all the
   grouping code. The guide strokes implementation is also very below par. lets start from the bottom and decide how we are
   going to do this. It must not use machine learning, scrubbing on a unbaked interpolation between must be near real time,
   generation should ideally be fast and not scale much with stroke amount. I want to keep the interpolation as simple and
   fast as possible to use. For testing, you can draw something like a cube rotating or other objects."* Step 1: an Opus
   research pass (docs only, no build) proposes the engine and the removal of auto colour groups, grouping and guide strokes;
   the owner decides before any code. Supersedes docs/VECTOR_INTERPOLATION.md's "do not research or rework it now".
   **Dec 4 first pass** (tmp/dec4-interp, docs/INTERPOLATION_V2.md): recommendation "matched lines" — clean on the arm and
   thick line, the cube not solved yet (second pass running). **Owner's answers:** texture swap — the agent decides; unmatched
   ink fades, but solve the both-at-50 %-mid-way problem; **guide strokes stay** ("the implementation was just the bad part,
   not the idea") — redesign them; old documents: **no legacy support** (iPad files were test-only). **Second pass:** the cube
   is a which-way-did-it-turn ambiguity, not foreshortening — the engine draws the short turn cleanly, a middle key gives the
   long one. **Owner on correcting pairings:** *"links is basically color grouping. If two strokes have the same color they
   will be linked. Middle keys is a given if you cannot discern the rotation of the cube."* — same-colour lines in two keys
   are matched (artist's own colours, never auto-assigned); no separate Link tool. Per-part easing: "no idea" — agent decides.
   **Design final, Dec 4: docs/INTERPOLATION_V2.md** (prototype ~/PaintWork/dec4-interp-research/proto/). Steps 1–2 (engine
   core, guide engine: new files under Engine/Inbetween/) build on main now; steps 3–8 wait for TODO 18's merge.
   **Steps 1–2 merged Dec 4 (`fc2a3e45`)**: `Engine/Inbetween/` + 23 `InbetweenEngineLogicTests` (mutation-checked), keys exact
   at t = 0/1, arm 4.46 px, generate 11/31/184 ms and scrub 1.8 ms a step at 8/100/1,000 strokes (MEASURED Mac, -O); nothing
   in the app calls it yet. **Steps 3–5 merged Dec 5 (`622ec781`)**: one display list with per-sample opacity; Generate
   and Reproject are cancellable off-main jobs; groups, grouping, tier 0, old guide strokes, the lattice track and
   Liquify at *t* removed (R6, LIQUIFY.md §1); local edits ride the nearest matched sample. Arm fix: `RigidInk.repairStill`
   kept only the still half of a matched line. **Step 6 (guides, R4) merged Dec 5 (`1a6a4dce`)**; owner: a guide steers every in-between of its span (as built), and the button becomes **"Path"** ("Clear Paths") — to do before step 8;: the bar's
   Guide button arms a drag on the canvas from the object in key A to where it lands; the pen's timestamps are the timing;
   the guide belongs to the span (both keys), drawn dashed teal; saved, undoable, recorded; Clear Guides. Guide cost
   (MEASURED, iPad simulator on the Mac, Debug, ball/cube/arm): engine build +0–3 % (ball 334→335 ms), engine frame
   +0.03–0.2 ms, a drawn guide's rebuild 0.27–1.0 s off main with ≤ 0.7 ms on it, a guided scrub step 0.03 ms on main and
   2.4–4.0 ms off it. **Owner to confirm**: the Guide button and its tool swap, per-span guides, no guide editing, Clear
   Guides. **R8 (rigid first) merged Dec 6 (`0b4d6fc0`)**: each piece is laid onto key C turned and moved before
   lines are matched (INTERPOLATION_V2 §12 R8 as built); the ball is closed and round at every *t* at 1024–5000 (the 2048
   drop is fixed), the eyes keep their sides, the cube's corners stay joined; 7 `InbetweenRigidLogicTests`, mutation-
   checked; Generate 1.33–1.50× origin/main on the bench scenes in Release (ball 10.4 → 14.2 ms), scrub unchanged
   (MEASURED). Open: the bench arm's fingers trade partners at 1024 (as before). **Generate at 1,000 strokes merged
   Dec 6**: 7.6 s → 0.29 s engine build (8.2 → 0.29 s through the manager), 100 strokes 494 → 107 ms, bench scenes
   1.2–1.6× faster, every result unchanged (INTERPOLATION_V2 §5 "As built, Dec 6"; MEASURED Release, iPad simulator); a
   growth test (400 vs 100 strokes under 4×) guards it. **TODO 191 merged Dec 6 (`071e6b16`)** (dock menu, Path, Convert
   to Drawings; the layer panel's "Bake" → Convert to Drawings too, owner Dec 6), **then step 8** (polish from the owner's iPad test).
   **Later step, owner Dec 6 — warp an in-between:** *"if the user does not like the position of something they can simply
   puppet warp it or liquify to how they like while it is not baked and it will work. Since those two only change the
   positions of the points making the lines, should not be hard to implement. Probably should do this for when both
   features are mature though."* **Owner, Dec 6 (later the same day), on where it lives:** *"it may be a good idea to
   have liquify and puppet warp icons in the interpolation ui instead of having the user manually selecting move and
   switching modes."* — so the warp step puts Liquify and Puppet Warp buttons on the interpolate bar's dock card (TODO
   191), not only behind Move's mode switch. And: *"on dec 4 i meant on inbetweens from the other interpolation"* — the Dec 4 refusal
   (LIQUIFY.md §1) is for keyframe animation's tweened frames and stays; on drawing in-betweens this is wanted once 11
   and 12 are done; until it is built the app keeps refusing both. Open at design time: the correction has to be kept somewhere to survive re-evaluation (against the
   Dec 4 "never add data" ruling) and has to ride the motion when a key changes, as local edits do (step 5).
20. **Regression: with the lower of two layers selected, it is drawn on top of the layer above it (owner, Dec 3, build
   `5870bc68`).** *"when i have a layer under a layer and i have to the bottom layer selected it renders the bottom layer
   on top of the layer on top of it. This mistake would have been painfully easy to spot and fix in testing im surprised
   it slipped through"* Layer order must not depend on which layer is selected. Find the commit that broke it (bisect
   from a build where it was right), fix the root cause, and add the missing test: cold start, two overlapping layers,
   select the lower one, assert the upper one's pixels are on top — at rest, mid-stroke and after the stroke lands, for
   vector and raster, on a frame that is baked and one that is not.
   **Owner, Dec 3: it happens always, at rest**, as soon as the lower layer is selected (`recording-20261203-190159-…`,
   Test1). **Fixed on `tmp/dec5-hide` (TODO 190), not yet merged or checked by the owner.** Cause: with a grade or blend
   above the active layer, the live cut went over the hosts (`LivePairCut.overHost`), the active layer's leaf was left out
   of the one picture, and its host drew the whole committed layer over every layer above it — at rest, and in the 190
   recording until the bake landed. `c6a248f8` keeps a plain active layer in the picture (its host draws only ink no
   picture holds yet; `CanvasManager.leavesLeftOutOfThePicture`); `aa26f666` stops a hidden grade or blend from forcing
   that cut (`needsCompositorOnCanvas`). Both mutation-checked by `SandwichLiveHostsLogicTests`; `HideSceneUITests`
   (Test1-shaped, the active layer under a graded layer) reads zero wrong-order screens over every one-tap stack edit.
   Not covered yet: a raster lower layer, and the mid-stroke case of the original ask on an unbaked frame. Next: the
   owner's check on Test1 once installed.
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
   **Merged Dec 4 as `d540267e`** (squash of `tmp/dec3-s18`, 108 commits: S5's two merged pictures, whole-peak admission,
   WorkLedger, the live pair's budget entry, EditCadence's re-bake hold, stale-bake cancel; SCHEDULER_DESIGN §10 has the
   root cause). Gates on the merged code: Release fast tier 5,901 (5,897+4) 0 failed; playcheck GREEN (HSV settles 17 s, back
   at Normal 1.1 s); full UI suite showed no regressions from the branch. **iPad A/B passes (Dec 5, after the staging fix `a98c7afe`; `~/PaintWork/dec4-ab-prep/run-ipad2/summary.md`, two pairs ×
   5 modes, fixture app, gallery byte-identical):** plain bake 2.19 → 1.66 s/frame (tile encode on all cores but one);
   steady play 802 → 362 MiB, scrub 802 → 777 (the bake and playhead let go of layer pictures no wanted frame draws);
   every kernel peak lower (effect 1344 → 1057); notices play 1122 → 0, effect 550 → 0; refusals at asks both builds make
   0 everywhere (R2 waits for the bake's memory instead of being refused); scrub main busy 2296 → 1185 ms; stroke commit and
   first ink equal. Effect steady 820 → 872 MiB accepted (orchestrator): the excess is the decoded-frame ring's graded
   frames at `.unlikely`, work base never finishes (813 less the ring). Open: the branch records no undo pictures in the
   probe, so the undo-restore axis was not compared — check it in the sweep. **Staging waits only for the full UI suite**
   (AGENTS.md bar 6) after the 15 red tests (tmp/dec4-red15) merge. A/B tool: `tools/ab-ipad/` (DEVICE.md). Then
   (d) the regression sweep and the "good state" confirmation.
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
   **Fixed Nov 29 (`a56856d3`; owner check listed below):** bleed and the V had one cause — `FillEnclosedInk.absorb` (the CPU pass after a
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
   **Triage Dec 3: unclear.** The refusals named above can no longer refuse an answer (`8fa139ef`), but the raster
   session was dropped from `LongEditSessionMemoryUITests` and never re-run. Settle: run it on a raster layer.
5. **Scheduler build, S1–S9 (docs/SCHEDULER_DESIGN.md, merged Nov 25; owner rulings §7 pending).**
   **S1 merged, installed (`fe69a7c0`)**: scheduler core, frame reads as R1, one presenter swapping whole
   picture sets. MEASURED (iPad 9 sim, app clock): tap → whole frame **324–347 ms → 39–94 ms** at 5000²,
   **18–27 ms** on 2048×1024. Owner to check on the iPad: step and scrub a baked scene.
   **S3a merged (`ee72796b`), staged**: R1 producers on the scheduler; seven queues and `Pacing` deleted.
   Gate green (app peak 1,108 MiB); R1 `late` 37 (whole-layer renders — S3b's job).
   **Owner ruling Nov 26: a second Fill tap while the first is still drawing is QUEUED** (no pause, lands after the
   first; never dropped). **Built in S3b** (`queuedFills`): no wait is left on the main thread.
   **S3b merged (`eb58e751`)** (design §6 "S3b as built"): layer pictures repaired in place (`LayerPicture`), Undo/Redo
   copied back from kept pixels, walks cancellable. An Undo while a fill is still drawing takes that fill back
   (`QueuedFillUITests`). Not built: the Move lift's `renderIsolated` still runs on main (left for S5, which owns the float).
   **S2 merged** (`546a8942`): half-level and tiled bakes, kept bakes, the onion skin on the budget.
   **Owner ruling Nov 26, built: kept bakes live INSIDE the scene package** (`<package>/bakes/`; shares, backups and
   duplicates grow by them — accepted); `.bakes.nosync` is gone.
   **S4 merged (Nov 28), the memory manager (= (9)):** design §6 "S4 as built". **Left (triage Dec 3):** S5 three layer
   pictures (built on `tmp/dec3-s18`, part of 18), then S6 bake throughput, S7 rest, S8 stream, S9 device gate.
   **Owner rulings Nov 25 (design §7):** Q1 — stepping onto a never-drawn frame keeps the previous frame
   until the new one is whole (no soft-first). Q2 — a **Settings option "keep baked frames between launches",
   default OFF**; when on, the bakes are kept inside the scene's package, inside
   the disk limit; when off, as today (emptied at launch). Built in S2.
   Earlier measurements, still the bake-speed baseline for S6 (iPad 9 simulator, playcheck): **one step to a whole
   settled frame 2.23–2.38 s** before S1; **bake 0.19–1.52 s a frame**.
6. **Undo latency, and raster Undo's size.** Vector Undo is done: S3b copies back kept pixels (1.2 ms at 5000²,
   `eb58e751`) and steps hold deltas (`fb05c8f7`, `6d806da2`). Raster keeps five steps in memory and spills older ones to
   disk (`0ece4d1c`; 133–135 ms from disk on the sim). **Left (medium): a raster step is still one whole-cel picture
   (190.7 MB at 5000²)** — price raster steps by dirty tiles, as vector steps already are (0.11 MB a stroke).
   **Owner's report, not yet confirmed fixed on the iPad:** drawing is responsive on the latest Release, but Undo still
   has *"enormous latency"*. No new broad audit or testing/storage framework. Leads if it persists: settled Undo's
   clipped repair copies a full image (~95 MiB per 5000² bitmap; PERFORMANCE.md §11.11b); On Top stream surface work
   shared a serial queue with vector rendering (a separate stream worker is in the source — check it was the delay).
   On the iPad: one Undo per quiet interval, stream off vs a moving On Top stream, counting rasters and timing tap
   to ink disappearance; pair an Undo press with the accepted base picture in the recorder. Change the renderer only if
   that comparison supports it.
7. **Stroke latency and pan hitches (medium).** Open: live stamping `DabImageCache.stamp` on main, Core Animation
   converting every landed picture on main because `RasterSurface`'s byte order is not CA-native, the lift's
   `settleCelContent()` rendering one window-sized eraser picture on main. Standing rule from the stroke-lift flicker
   (fixed; gate check `79685933`): the screen never shows a mix of old and new pictures — hold the last complete
   picture until every part of the new one is ready. Owner on the flicker, reported gone Dec 2 on `3be42ffc`
   (`5bb7323b`): *"placing down a stroke still causes a brief flicker in the layer sometimes"* (Nov 26); check *"brief
   flickering when i lay down multiple brushstrokes"* (Nov 25) stays gone.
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
   **(h) — Dec 2 (merged, TODO 13 done): no refusal, no partial completion, a flight recording on every failure notice, undo never dropped for memory (its vector-step growth, TODO 16, is fixed: PERFORMANCE.md §38).**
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
   **Triage Dec 3: still open (medium; much overlaps 18).** S4 and TODO 13/16 are merged. Left: (b) spill/load, (d),
   (e), (g), (h)'s "Left" (1)–(3) and the unbounded owners in (4) other than vector undo steps (fixed, `fb05c8f7`).
11. **Liquify lags and 100% only smudges (owner, Nov 26, on `ee72796b`).** *"liquify needs to be real time. It seems to
    lag alot. Also when power is set to 100% (default) it should be powerful enough to completely grab the original
    point under the pen, not just drag it like a smudge."* Liquify keeps up with the pen (SCHEDULER.md rules); at
    100% the pixel under the pen at touch-down stays under it for the whole drag (a grab, not a decaying push);
    lower power blends toward today's smudge. Also: *"liquify needs a visual indicator of how big the brush is when
    a stroke is being made. same circle thing as the eraser."* — reuse the eraser's size circle (same view) while
    a Liquify stroke is live. Owner order: **after the scheduler (S2–S9)**. **Dec 4 rulings in docs/LIQUIFY.md §1** (moves
    points only, never adds data; not allowed on in-betweens; lasso edge is a wall; Q1 = A carried along the path;
    default power 100 %, lower power linear). **Dec 5:** on a vector layer the live picture during the drag is a pixel
    warp, crisp ink at lift — *"Fine as is"*. **Spec: [docs/LIQUIFY.md](docs/LIQUIFY.md)** (Dec 4). **L1–L3 merged Dec 5**
    (`52aa9f28`; integration `6bb6cf30`): `Engine/Warp/` (sparse warp map, GPU warp with a CPU oracle, point/vector
    warp), the grab, and the real-time live lane with the lift off main. **L4–L6 built Dec 6 on `tmp/dec6-liq4`**
    (LIQUIFY.md §8.3): tiled lift cancelled by Undo, `liquifyNeedsMemory`, the ring's proof, playcheck's grab, and the
    owner's Dec 6 ruling — a raster stroke (brush or eraser) started while the lift computes is **drawn at once over
    the Liquify and lands after it**; Undo takes the stroke, then the Liquify. **Owner, Dec 7: allow both** — a
    vector-layer stroke or a second Liquify started while the lift computes is shown at once and lands after it, the
    same as raster. **Owner, Dec 7, on the lift's cost:** *"why does liquify latency scale with canvas size? those should
    have nothing to do with each other assuming its optimized."* **Both built Dec 7 on `tmp/dec7-liq7`** (LIQUIFY.md
    §8.4): vector strokes, vector erasers and a second Liquify land after the lift; the lift flattens only its area and
    writes only its tiles into a copy-on-write copy of each tier; the GPU engine is built at launch. MEASURED under load:
    5000² ÷ 2048² warm went from 1.5–2.1 to 0.86–1.11 for the ordinary stroke; the first lift from 328–1,032 ms to
    82–106 ms. Quiet-machine and iPad figures pending.
12. **Puppet warp — a Move mode (owner, Nov 26; Nov 27: *"make the queued puppet a move mode (like freeform or
    distort)"*).** A mode of the Move tool beside Freeform and Distort, acting on the selection (or the cel); not an
    Edit-menu icon. **Raster and vector** (raster pixels bend like Liquify; vector points move, staying crisp and
    editable); **pins: tap inside the selection to drop pins, drag one and the shape bends around it while the
    others stay put, tap a pin to remove it, commit with a button, one undo step.** No rotate handle. Reuse the
    ARAP solver (vector interpolation's lattice+ARAP) and Liquify's raster warp; build no second deformer. Owner
    order: **after the scheduler**, beside (11). **Spec: [docs/PUPPET_WARP.md](docs/PUPPET_WARP.md)** (Dec 4) — owner
    questions Q1–Q7 all answered (its §1 and §8). **Dec 5:** switching Move mode mid-bend writes the bend as one undo
    step and keeps the piece selected in the new mode (*"Write the bend, stay up"*); pins are hollow rings (see-through
    centre). **P1–P5 merged Dec 6 (`fb3d79a8`)** (vector and raster, pins, Stiffness, pin undo, mode switch, ants, a
    bend on a keyframed cel kept, save/tool switch mid-bend lands at canvas resolution). MEASURED (Release, iPad 9 sim,
    5000²): raster main ≤ 0.25 ms a drag tick, lane ~17 ms, commit 66–81 ms on the lane; vector main 0.004 ms. Open (spec
    §10): the playcheck's Puppet phase — **taken out unbuilt after it failed once at "pin dragged the piece down" (cause
    unseen)**, so that failure is unexplained; the iPad 9 device bench (CPU vs GPU map producer, tiled commit); Undo during
    a raster set-down untested.

## Open reports and asks

- [ ] **Red or untriaged UI tests** — see the Queue's "Red UI tests" line: UnlandedInk (tmp/dec5-landing) and the
  load-dependent PlaycheckGate are left; then the full UI suite on main. Noticed, unchanged: landscape effect bar overlaps
  part of the layer options' Delete row (TODO 170 ruling); upright, the Move bar covers an imported picture's lower handles
  unless the timeline is collapsed.

- [ ] **Audit fixes that never reproduced the owner's failure (owner, Dec 3).** He worries earlier agents "hallucinated a
  problem to fix" and left bloat. After the current queue: list every merged fix for an owner report whose record says
  not reproduced / INFERRED (git log, BUGS.md, TODO history); for each, show whether it reproduced and what it added, and
  remove what fixed nothing (AGENTS.md "No fix without the failure"). First case: TODO 3a `65b23b99` (Recolour pick reads
  a band, +26 lines; owner's scene not reproduced — keep only if a pick at 5000² is shown to need it).

- [ ] **Intermittent whole-iPad failures during rapid edits.** Black screen and brief restart during draw →
  Undo → draw; a crash after repeated Fill (Nov 11); **rapid To Cross erasing on Test1 (4096²)** triggers it.
  Coincided with a running stream. Compare with and without a stream; check native stream-host rebuilds, Fill's
  full-size reference image (~95 MiB a pass with a stream in the reference) and preview-to-base handoff.
  Preserve exact Fill pixels; measure before naming a cause. Possibly the 1,850 MiB backboardd finding.
  (Triage Dec 3: unclear. Settles with the next occurrence on a build with the crash catcher — pull its report when the
  owner asks. Mode3 (To Cross) final Release cost and the crash cause remain unmeasured.)

- [ ] **Nov 16 audit findings** ([docs/AUDIT-2026-11-16.md](docs/AUDIT-2026-11-16.md), 18 ranked; medium). Repeating
  defect: RAM-derived budgets (192 MiB on iPad 9) tested at 2048² that silently decline, scale down or drop history at
  5000² (refusals and history drops removed since, `8fa139ef`). Liquify's notice still says only "couldn't be prepared".
  **Open:** the canvas-size ceiling measures the app, not backboardd's 1,850 MiB; three bitmaps per vector cel;
  unbounded static caches; commit/un-suppress still invalidates `.everything`; `renderIsolated` on the main thread. Add
  a gated 5000²×5-layer fixture for every budget consumer (`DeviceStressUITests` is the device half).
- [ ] **Architecture audit follow-through.** Owner, 2026-10-24: *"codebase cleanliness and good architecture as well as
  performance is a priority"*, *"Zombie code or bloat … should be dealt with. Dont be afraid to prune."* Findings in
  docs/ARCHITECTURE_AUDIT.md, most implemented; its "Genuine remaining work" is mostly final-source checks, which the
  full UI suite above covers, plus the damaged-text cold recovery.

- [ ] **Retire the inline legacy migrations** (small; confirmed still present Dec 3: `CompositorRole`'s retired `slot`
  tag, `LayerKind.decodeMigratingEffectLayers`, `migratingTransformModeValueLayers`): compositor Input A/B slot ranking
  and the pre-group-property marker go through the one-shot package repair, preserving Projects/Backups/Trash and order,
  then delete the decoder branches.
- [ ] **Compiler-warning triage** (Oct 29: 259 occurrences — no blanket `nonisolated(unsafe)`, no scheduling changes
  without tracing callers). Unclear how many remain; a build's warning count settles it.

- [ ] **macOS prompts for ChatGPT access to OneDrive / other app data** (cause unproved). Keep scope to the
  repository, PaintWork and owned-simulator paths; do not scan cloud folders or change privacy settings.
  (Unclear: only the owner can say whether the prompts still appear.)

**Owner working rulings that outlive any item:** an owner report lands here before any worker starts; a
blocked release must not stop other open work; root causes, not workarounds; old files are repaired once by
a throwaway script and the decoder knows only the current format.

## Waiting on the owner's check — nothing for us to do until he reports

Numbers are the Queue's.

- **(1) Play crash** — the app's own memory; fixed (`adc8e327`), `tools/playcheck.sh` gates it. Check Play on Test1.
  Also say whether Test1 grows past five 5000² layers (≈ 6 with a bake no longer keeps every picture resident).
- **(3) Fill bleed and the V with Mend Gaps** — fixed (`a56856d3`,
  `FillContainmentUITests.testMendGapsInTheOwnersVClosesUnderTheArmsAndNeverCrossesThem`).
- **(4) Open lasso acts as closed** (`OpenLassoUITests`): draw an open C, then Copy, To New Layer, Clear.
- **(5) S1 frame steps:** step and scrub a baked scene.
- **(8) Canvas freezes** (`71f4fd6e`): fast three-finger redos and palm-down pans in `Ships` and Test1. A `flight-…`
  with trigger `canvas` is the report to pull; none is the answer wanted.
- **November 16 iPad test (owner, Test1, 5000², 5 vector layers).** *A build this faulty must never reach
  the iPad; fix everything, audit the repo for spaghetti, keep going without stopping* — the audit looks for
  less-visible defects of the same kind. Shipped Nov 17: Undo lag, the circle-and-line
  Fill (Mend Gaps with Reach sufficient must cover beneath the line while keeping the circle's outer
  boundary), rapid draw/Undo, orange bars on entering Test1. Owner also recalls Fill latency and a crash
  when rapidly filling several regions.
- **Auto-resigner** (*"Fix it well and fix it once"*; Nov 28: *"this is like the 4th time it failed because Xcode signed
  me out. Why does Xcode randomly keep signing me out, and fix it so this error never happens again if possible."*).
  Fixed (`4326bd61`, [docs/RESIGN.md](docs/RESIGN.md)): the account is checked every tick and a sign-out is notified
  within 5 min; renewed Nov 28, profile to **Dec 6**. Cause of the removal not proven (our tools ruled out). Open:
  that the next expiry renews unattended. Optionally untick "Lock after 60 minutes of inactivity" on the login keychain.
- **Crash catcher** (Nov 19; `96ac7870`, `CrashCatcherUITests`): a real backboardd Jetsam or Xcode's Stop while drawing
  raises the reopen notice (a force-quit rightly reports nothing). `tools/pull-ipad-crashes.sh` only when he asks.
- **Show vector Liquify while the stroke is held** — installed; real-Pencil confirmation open.
- **One-tap Move in Test:** lasso visible vector ink and tap Move once; the untouched box stays up; one Undo cancels the
  zero-nudge lift. Use a disposable copy for a drag or Set Down. Also verify older physical workflows on real scenes
  (clipboard menus, Mend All Fills, saving and recovery).
- **Move-exit gap** (lifted drawing stays visible until the finished picture shows; stream displacement after release or
  Set Down): `ToolsAndSelectionUITests.testMoveExitToBrushKeepsMovedInkVisibleUntilBaseRender` (and `…ToEraser…`),
  `StreamPlacementUITests.testOnTop…`/`testInPlaceStreamPixelsFollowTheMoveBoxWhileHeldReleasedAndAfterSetDown`.
  BUGS.md keeps one unproven On Top blank-frame lead.
- **(27) Windows streaming, stage 5** on the real link, with him at the laptop (section below).

---

## (27) Stream the computer's screen as a layer

Built through stage 4 ([STREAM.md](docs/STREAM.md)). **Remaining is stage 5 on the real link, with the owner
at the laptop.** The brief (2026-09-13), as it still constrains: stream the Windows screen as a layer live
(Blender rotoscoping); a Windows-side drop box for images/videos and, if possible, iPad export back; one layer
holding the stream object; options bar with Freeze and Bake Frame (Bake splits the cel and replaces the stream
with an image of that frame); *low latency, must not lag the main thread*; movable with Move; *many screens or
one specific app*; a streamer that could one day merge into a Windows build of the app; the computer may be
turned off and on mid-session; *"stream layers actively moving do not have to be rendered."*

- [ ] On the real link: the stream host's TCP accept can replace an active iPad, so probe only from the real desktop
      session with Kevin; avoid hosts that repeatedly prompt for firewall access; do not poll an unreachable host.
      Qualify bounded Windows discovery (DNS name limits) on the real host too.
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
- **View previous crash reports in the app**, like recordings. Owner: *"at some point if it is possible."* Wait until
  requested.

## Later — the long-term features

- [ ] **Audit for code specific to this iPad (very low priority, owner Nov 25).** Only as part of a Windows or
  Android version, if he ever decides on one. The standing rule (AGENTS.md) covers new and touched code.

None is designed; each needs its own conversation with the owner before it starts.

- **(28) Audio.** Its blocker is gone (`PlaybackClock` shipped); no audio playback code exists.
  **Owner, Dec 6 (scope):** *"basically like sound in video editing. we may be able to use the current timeline for it
  … try to replicate most standard video editing workflows. Maybe sound layers that only appear on the timeline"* —
  sound layers (tracks) that live only on the timeline, with clips handled the way a video editor does. Designed
  together with (30). **Design merged Dec 6: [docs/FILM_AND_SOUND.md](docs/FILM_AND_SOUND.md)** — owner questions §8
  answered Dec 6 (recorded in §8); **F1 (headless sound core) built on `tmp/dec6-f1`; F5 (film model and package) built
  on `tmp/dec6-f5`; F2 (Apple sound output, decoder and movie writer with sound) built on `tmp/dec6-f2`; F3 (sound
  transport: the player follows the sound clock, decode-ahead R1/R2, hold/loop/interruption) built on `tmp/dec7-f3`; F4a
  (shot sound saved in the package's `audio/`, Add → Import Sound, plays with the picture) built on `tmp/dec7-f4a`; F4b
  (sound rows below the layers on the timeline with waveforms; crop, move, split, delete; volume and fades on a dock
  card) built on `tmp/dec7-f4b`.**
- **(30) Video editor.** Its RENDER dependency is met.
  **Owner, Dec 6 (scope):** assemble a finished film (cut and arrange scenes and clips, with sound, into one movie)
  and export as video with sound. Not chosen: video imported as a reference layer. One media research pass covers (28)
  and (30). **F1 built on `tmp/dec6-f1`** (headless sound core; FILM_AND_SOUND.md §6). **F5 built on `tmp/dec6-f5`**
  (film model, edit operations, undo, `Film.paintfilm`, id index). **F2 built on `tmp/dec6-f2`** (`Platform/`'s
  `AppleSoundOutput`, `AppleSoundDecoder`, `AppleMovieWriter` — a movie with sound; export writes through `MovieWriter`). **F3 built on
  `tmp/dec7-f3`** (`SoundTransport`: the document player follows the sound device's presented time). **F4a built on
  `tmp/dec7-f4a`** (`ProjectManifest.soundTracks`, `audio/`, Add → Import Sound). **F4b built on `tmp/dec7-f4b`** (sound
  rows on the timeline, clip edits, the sound card).
  **Owner, Dec 6, the shape of it:** *"right now we have a gallery and folders, instead the folders would represent stuff
  like scenes and episodes etc."* — the gallery's folders become the film's structure (episode → scene → shot, a
  document being a shot). *"often times a sound needs to be played in between shots so we would need to add support for
  that"* — sound that spans a cut, owned by the edit, not by one shot. *"An idea could be a more traditional video editor
  software screen, and then users can also edit sound in individual shots if they want"* — an edit screen with the
  shots and sound on tracks, plus each shot's own sound layers on its own timeline.
- **(31) 3D model layers (owner, Dec 3).** Like Clip Studio Paint's, with several kinds. Two he named:
  - **A hand:** take a photo of your own hand and the model copies its pose.
  - **Posable human figures.**

  The gestures he has in mind:
  - With a 3D object selected by the Select tool, a one-finger swipe orbits the camera and a two-finger swipe pans.
  - Further behaviour, such as adjusting the rig, comes later.
  - In the menu that opens on a selected 3D object, Blender-style buttons:
    - snap the view back to the camera view;
    - snap the camera to the current view.

  **Owner, Dec 6:** the posable human figure comes first (a figure we build, no licensed models). Hand from a photo may
  use Apple's on-device hand-pose recognizer — *"that works. If we ever have an android or windows version we would need
  to code it in too, so make sure architecture is modular"*: the pose source sits behind an interface, nothing
  Apple-only in the 3D core. **Design merged Dec 6: [docs/FIGURE_3D.md](docs/FIGURE_3D.md)** — owner answered Q3–Q13 Dec 6 (§13); Q1/Q2 (Dec 6): *"just look at how clip studio paint does the 3d look"*, so smooth body and Shaded by default, with toon and outline as switches; a render goes to him to confirm;
  E1 (engine core) merged Dec 6.
  **Owner, Dec 6, the engine:** the figure sits on a general 3D engine, not one built for the poser — *"all the 3d stuff
  is based on an engine … should not be specifically for that feature and should be moduler"*. Resources: *"the ipad is
  limited … if implemented naively would just add even more memory and compute time"* — the scheduler and memory manager
  govern it; the engine is live only while its layer is selected and being edited, and on leaving it *"offloads itself
  leaving behind an image"* (baked). Later: import from Blender, assign rigs to imported objects and pose them, or use
  them as plain reference; shadows, a rotatable sun, and added lights. The design must leave room for all of these.
  **E1 merged** (the engine core, `PaintSoftware/Engine3D/Core`). **E2 (CPU renderer) and C1 (the mannequin: four bodies,
  three looks, pose and hand presets) built on `tmp/dec6-e2`**; **E3 (the rig: two-bone IK, FABRIK, pins, root moves; §5.2's
  limits tuned with pictures) and H1 (`Content/Hand`, the figure's hands and a hand alone) built on `tmp/dec6-e3`**; **E4 (the Metal backend: tiled, memoryless MSAA, per-tile checkpoints, admitted at its peak; parity
  with E2) built on `tmp/dec6-e4`**, its q12 sheet through E2 and E4 side by side in `~/PaintWork/dec6-e4-evidence/`; **H2
  (`HandFit`: 21 points from a hand recognizer → which hand, its turn and every finger angle; platform-free) built on
  `tmp/dec6-h2`** — 21 points in 2D cannot decide every joint (a bone seen end-on fits two ways), so its gate is "never fits
  worse than the true pose, 95 % of joints within 8°", not "every joint within 8°" (FIGURE_3D §10 H2); nothing in
  the app calls the engine yet. **Q1/Q2 pictures for
  the owner** (three looks, three draw styles, the four bodies; contact sheet): `~/PaintWork/dec6-3d-evidence/`.

  Large. Starts after the current queue is done.
- **(32) Viewport rendering, for canvases up to 16k (owner, Dec 3; first raised Nov 29, Queue 9's note (i)).** Render
  only what the viewport shows, not the whole 5k canvas, so memory no longer grows with canvas size and canvases can
  reach about 16k. It must stay real time. His idea, since compositing every layer live may be impossible:
  - keep the whole render on disk;
  - pull only the part in the viewport into memory, as the view moves.

  **Design merged Dec 6: [docs/VIEWPORT_RENDER.md](docs/VIEWPORT_RENDER.md)** — owner answered Dec 6 (§6): big stills and idea boards
  to 16k, a big fill spreads in tile by tile; starts after 190, replacing S6. Implementation waits for 190 merged and the timed sweep green. **V1 built on `tmp/dec6-v1`** (the tile store, `Engine/Tiles/`; nothing calls it; the `BakeFile` extraction waits for 190); V0 (measurements) could start now.

  Large. Starts after the current queue is done.

  First raised as Queue 9(i):
   **(i) Owner, Nov 29 — render only through the viewport?** *"does the layers full size pictures bit rise with canvas
   size? … if we render via viewport, the resolution would be fixed … is rendering only through viewport possible,
   without downside, and will decrease memory consumption?"* Answered: yes they scale with canvas area (95 MiB per
   picture at 5000²); viewport-sized tiles + a small whole-canvas stand-in would make it scale with the screen instead,
   at the cost of redraws on pan/zoom. Now Later item (32); design conversation before any work. (Baked frames: already on
   disk; memory holds only a fixed read-ahead ring, `frameRingByteBudget`, not one per frame.)
- **(195) Automatic lip sync (owner, Dec 7) — on hold until he has researched it.** It builds on sound (28). His answers
  so far:
  - **Output:** a track, then a mouth swap. First an editable mouth-shape track under the sound clip (a dialogue
    breakdown). Then a layer whose drawn mouth shapes are swapped in on each frame from that track.
  - **Input:** "not sure maybe both" — reading the audio alone, and reading the audio with a typed line.
  - **Language:** English.
  - **Mouth set:** undecided. *"For most I probably would do it the anime way of very few shapes, but other times we may
    want to put more effort into it"* — so the shape count is probably per project or per character, not fixed.
  - **Options laid out to him:** reading by loudness (lip flap); reading the audio alone (Rhubarb Lip Sync / Toon Boom
    style); the audio plus a typed line (Apple's on-device word timing, then a pronunciation dictionary, then mouth
    shapes). Also: mouth leads the sound by 1–2 frames, a minimum hold of 2 frames, every frame editable, and the
    analysis as a background job.
  - **Open:** the mouth set; whether the timeline can show one drawing on frames that are not next to each other (the
    swap needs it). No work until he reopens it.
- **Interpolation overhaul** — now item 40 (owner, Dec 4).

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
