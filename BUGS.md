# Known Issues

Open issues only. A fixed entry is deleted — the fix lives in its commit, test and code comment, and `git log -p BUGS.md`
holds the old text. **(status unverified)** = no fix was found, but the entry has not been re-run since it was filed.
The last section keeps stubs of closed entries that source comments still cite.

## Raster Move's lift and set-down, and the vector commit's re-map, run on main
MEASURED Dec 6 by the Puppet P5 bench (Release, iPad 9 simulator, 5000², Mac loaded): a raster Move lift ~100 ms on
main, its set-down 40–104 ms, and the vector commit re-mapping points on main 14–16 ms. Not Puppet's code, and older
than the scheduler; each breaks SCHEDULER.md rule 1 (main never does canvas-sized work). Next: move each onto its lane
the way Liquify's lift moved (`whenHeldEditsLand`), timed in the sweep (AGENTS.md bar 7).
## PerfBaselineTests' gallery-leave test sees the cel walk on one thread under load — December6

`testWhatLeavingToTheGalleryCosts` asserts `encodeThreads > 1`. The Dec 6 batched Release fast tier, on main 1cb8f3a6 plus
the type-check split, saw 1 at 0.1 % CPU idle. This was the run's only failure: 6095 of 6100 passed, 4 skipped. Run
alone twice at 0.1–0.3 % idle, it passed both times. `concurrentPerform` can keep every iteration on the calling thread
when no core is free. The assertion measures the machine, not the code. The fix would be one of two: assert the walk
*may* fan out (it is dispatched through `concurrentPerform`/`Scheduler.fanOut`), or make the thread count a perf
figure, not a pass/fail.

## Two live pairs draw the wrong picture, which keeps one-tap edits waiting for the bake — December6
Found on TODO 190 by asking the live pair for an edit the bake has not caught up with (the `pairWaitsForTheBake` gate in
`CanvasView.updateSandwich` let through while the bake held no picture of the document as it is now — reverted, so
these are not on the branch; evidence `~/PaintWork/dec5-hide-evidence/livepair-wrong/`, `HideSceneUITests`' scene):
- **A selected Multiply layer** (Layer 4, the top one, selected by its options panel): the live picture draws its blue
  post as (82,84,137) over white paper and the grey strokes of the layers tinted pink and olive, for the whole 40 s
  watched (Debug); the bake shows it right (`selected-multiply-live.png`).
- **The active layer over the layers above it, settled at rest** (Release): effect-off, Undo (which reselects the graded
  layer), then the active layer reselected — the band (Layer 1) reads (179,84,40) and the blue post above it (82,84,137),
  and stays so through a reorder and its Undo (`effect-on-undo-settled.png`, `reorder-settled.png`); main at the same
  step reads pure red and pure blue.
Whether main draws these when its pair is not taken is not checked (on this scene main's pair is taken, so it shows the
bake). Until both are fixed, an edit after the budget took the hidden pair waits for the R3 bake (3–25 s on the Mac
simulator) — the rest of TODO 190's hide time. Next: a logic test per case on `SandwichPresentation`/the hosts, fix, then
reinstate the gate (`!(pairWaitsForTheBake && <the bake holds this document's frame>)`) and assert `pairsAsked > 0`.

## A frame's bake on a Test1-sized scene fails a dozen times before it lands — December6
Found on TODO 190 (run7, Release, Mac iPad 9 simulator, `HideSceneUITests`' 5000² four-layer scene with the T190 trace
since removed; evidence `~/PaintWork/dec5-hide-evidence/run7.t`). Frame 2's R3 bake composite returned nil **12 times
(2.8–18.7 s each, 81 s in all) before one landed**; frame 1 failed once. Each attempt runs 70-row strips (72 of them)
because R3 has no room for a whole layer picture, so every strip walks its band of each layer's list (~1 s a strip at
4,142 strokes). Whether each nil is the budget refusing a strip part-way or the attempt being cancelled by the next edit
is not proven — the trace did not record which. It costs settled time only (the shown picture is the live pair's), but
it is ~80 s of a core on an idle canvas. Next: record the reason a bake composite returns nil (refused, cancelled,
outranked) on canvas.host or the recorder, rerun the scene, and stop retrying a refused frame until room changes.

## The autosave's gallery thumbnail composites as an answer (R1) — December6
`ProjectStore.renderThumbnail` calls `thumbnailRecipe?.composite()` on `saveQueue` outside any job, so
`JobClass.current` is `.answer`: it is admitted like an answer and now (TODO 190) pins the leaves it reads for its
duration. It is small (the recipe is sized to `thumbnailBounds`), so the cost is low (INFERRED), but SCHEDULER.md puts
autosave writing in R3. Next: bind it `.later` (`JobClass.$outsideAJob`) once the parking of R3 work outside a job is
checked not to hold a save the main thread waits for.

## The new engine drops a closed outline from every in-between on a 2048 canvas — December5
Found building TODO 40 step 6. `InbetweenBenchScenes` "ball" (a 73-point closed outline, a highlight, a ground line) on a
**2048²** canvas: at *t* = 0.5 both keys' copies of the outline get per-sample opacity **0 everywhere**, so the in-between
draws the highlight and the ground and no ball — guided or not, at line width 6, 12 or 21 px. On 1024² and 1536² the
same scene wipes from key A's half to key C's as designed. So a length or distance in canvas pixels, not the line width,
decides it (the outline is ~700 px round at 2048, ~530 at 1536); the owner's documents are 2048 and up. Not fixed:
`InterpolationGuideUITests` runs the ball at 1024 meanwhile. Next: a logic test at 2048 asserting the outline's opacity is
not all zero at 0.5, then find the absolute threshold in `Engine/Inbetween/` (the wipe, or `InkLines`' closed-line test).

## A popover whose host view disappears re-presents itself when the host comes back (status unverified)
Restored Dec 5: pruned as stale in `d249dae6`, but no fix was found — `CanvasPresentationModifier.swift`'s
registration `onDisappear` still does not clear the site's presented flag, so a popover open when its host left
(D4 in `CanvasManager.swift` is the first control rendered conditionally) comes back with the host. Next: a UI test
that opens the popover, hides its host, shows it again, and asserts no popover.

## StreamLive: a layer-row tap is lost on a cold first run — December5
`StreamLiveUITests.testSwitchingToAnotherLayerAndBackKeepsTheStreamFollowing`, 6 iterations on the integration branch:
the first (cold) iteration's tap on `layerPanel.row.0`, 0.36 s after the layers button opened the rail, selected nothing
(screenshot: Layer 2, the stream layer, still selected, the bar correctly up; one SwiftUI pass fewer, `passes:12` against
13); the other 5 switched. Whether the tap landed on a row still sliding in (a test premise) or the panel drops a tap
just after it opens (an app bug) is not known; no layer row exposes its selection, so a test cannot wait for it. The
test's other red, an instant `exists` racing the bar's label for ~1.1 s after the switch, is fixed on
`tmp/dec5-integ`. Evidence: `~/PaintWork/dec5-integ-evidence/streamfix/` (`iter.log`, `failB-small.png`).

## StreamLive's hidden stream on a moving screen fails in its own class run, passes alone — December5
`StreamLiveUITests.testAHiddenStreamLayerOnAMovingScreenNeverMarksTheTimelineUnbaked`: red in both serial runs of the
class on the integration branch ("The canvas never showed blue; its centre reads (255,255,255)"), green alone on the
branch and on origin/main `ff6fa719`, and green in the four-clone full suite. A serial batch that fails where the test
alone passes is a leak between tests (TESTING.md); what the test before it leaves behind is not yet found. Evidence:
`~/PaintWork/dec5-integ-evidence/streamfix/class.log`, `hidden/`.

---

# Tests and the install gate

## Playcheck's HSV bound (30 s) is missed on a loaded Mac, origin/main too — December5
`PlaycheckGateUITests.swift:225`, every frame baked again under HSV within 30 s. MEASURED on this Mac with other sessions
building (0–50 % idle): origin/main `b249f729` 34.2 s (RED); the landing branch 41.7 s (RED, a second simulator running
UI tests beside it) and 27.1 s (GREEN); 17.1 s on a quieter run earlier the same day. The same run's `6 quick strokes`
also went red once on `watched=0` (next entry). A simulator's bake time is the Mac's load, not the app's; the bound needs
the run's CPU idle beside it, or the iPad.

## InkContinuity is flaky on origin/main: setup's blend menu item, and a stroke not watched — December5
Three interleaved runs of the whole class (Debug): origin/main `b249f729` red 2 of 3, the landing branch red 2 of 3. Four
of the four reds are one of two failures, and both hit main:
- `PaintUITestCase.setBlendMode` (`PaintUITestCase.swift:167`) times out waiting for `layerOptions.blendMode.<mode>`
  before a stroke is drawn: main 2, branch 1. It is a bare `XCTAssertTrue` with no message (against TESTING.md's rule for
  shared helpers), so the log does not say which menu or how far it got.
- `testQuickTranslucentStrokesOnTheOwnersSceneStayOnScreenAtTheIPadsPace` sees `watched=0` of 6 (no stroke's middle was
  inked at its lift): branch 1 of 3 class runs, main 1 of 24 iterations below.
That test alone, `-test-iterations 4`, six rounds interleaved (0–80 % idle): main 1 of 24 red (`watched=0`), branch 1 of
24 (`dips=1`). The dip was the bare-paper check (140 pt below the 6th stroke's middle read < 200) while the stroke's own
grey stayed at 129 for 3 s; the paper's grey was not recorded then — `InkContinuityProbe` now puts it in `inkdip:`
(`ms:stroke/paper`). Not seen in 16 iterations after.
`testNoCommittedFrameLacksTheStrokeAtTheIPadsPace` was also red once under load (Dec 2, Release class run, ~49 % idle,
line 68, bare `XCTAssertTrue`; green twice alone). Give both assertions messages when the file is next touched.
Related, Oct 15: a value layer's Blend Mode tap opened no submenu twice in
`GlareUITests.testFogGlowSizePreviewKeepsItsDrawnFootprintThroughLift` (app `840d68a`), then opened first time in two
diagnostic runs; cause unconfirmed. Evidence: `~/PaintWork/dec5-landing-evidence/d/`.

## Playcheck's To Cross eraser and fill assertions failed once each under heavy load — December3
`PlaycheckGateUITests`: *"the To Cross eraser took the ink it crossed off frame 5"* failed on `6937fa92` at load ~290,
passed alone on the same binary, and did not recur in eleven playchecks on `tmp/dec3-s18` (load 2.7–379). *"the fill
landed where it was tapped"* failed on `5870bc68` at load ~140–180 (app peak 971 MiB), passed at load ~35. Unexplained —
a tap's erase or fill must not be lost or misplaced when main is late. Reopen with the run's evidence if it recurs.

## Playcheck's "6 quick strokes" read hairlines once: the size slider landed short under load — December3
`layQuickTranslucentStrokes`' `adjust(toNormalizedSliderPosition: 0.1)` landed short, so the strokes drew near zero size
(ink 0 of 6, once, load ~15). A precise slider set was reverted: it broke `InkContinuityUITests`' AtTheIPadsPace (dips 2),
which depends on the old size. Test-setup flake; fix both together.

## Playcheck's "4 undos" peak reached 1,184 MiB once, with the budget overdrawn by a touch — December3
`79776dc8` run pc11: 1,183.7 MiB (gate 1,165) as load rose to 330; the budget held 1,096 MiB of 888 at the peak (791–1,001
in green runs). A touch's answer is never refused and is granted over budget when nothing evictable is left: the manager
does not yet spill a held picture to disk (SCHEDULER_DESIGN §10, still open). The next run's "4 slow steps" frame-count
premise failed once too (load 14 → 130).

## Playcheck's HSV settle exceeds 30 s when the Mac is starved — December3
Once: 61.7 s with load climbing 10 → 132 mid-run; 12–13 s on the runs either side. At 30 s the bake was working (`comp0`)
while the live pair's two graded halves (`StripedComposite`, 190 MiB) were still held, so the bake's strips walked bands.
The held pair is SCHEDULER_DESIGN §10's open item.

## "Timed out while enabling automation mode" on an iPad that was not locked — December3
Twice, Mac load 96–163; `devicectl` launches worked before and after. docs/DEVICE.md reads the message as the lock screen.
Cause unknown (load, or a prompt on the iPad).

## `LassoFillLogicTests`' empty-fill test only passes when its siblings run first (2026-09-10) (status unverified)
`testAnEmptyLassoFillShowsTheFenceAndTheCollarBesideTheSentence` fails alone, on main too (`lassoFillDiagnostic` nil);
passes in the class (53/53). `settle()` is still a fixed 0.5 s pump: wait on the condition instead and check every other
caller. The fast tier cannot see it. Do not read a red here as a branch finding until run alone against main.

## Reduced fill-window preview test produces no preview — 2026-10-26 (status unverified)
`FillWindowLogicTests.testAFillPastTheBudgetLandsAtCanvasScaleThroughTheWindow` failed its unwrap of `fillLastRender`
after an exact 120² budget, queue sync and 0.8 s settle (45 of 46 passed). A manager-only fixture; no user-visible
failure shown. Trace admission and delivery before changing anything; no longer delay or weaker assertion.

## XCUITest cannot drive the smart-shape hold, so shape-handle tests are skipped (2026-08-16)
`ShapeHoldClock` times the hold from `UITouch.timestamp`; XCUITest's synthetic touch delivers no events while held
(MEASURED: 134/136/136 samples over the same 2.22 s for holds of 0 / 1.5 / 3 s). A real iPad delivers ~59 events/s while
still. The public API cannot express "travel then be still"; private event synthesis would (and would give the two-finger
drag the suite lacks). **Do not weaken the clock to make tests green** — a wall clock cannot tell a parked pen from a
frozen app. A test needing a pending shape seeds one (`-uiTestSeedPendingRectangle` / `…Line`). `ShapeRecoveryUITests`'
passing assertions are equally satisfied by a freehand stroke, so they are not evidence a shape formed.

## XCUITests cannot launch into the editor on the iPad 9 (2026-08-16) (status unverified)
Every UI test failed in `launchIntoEditor`: `sizePicker.createButton` computed hit point {-1,-1} on the 10.2" screen. The
logic tier runs on the device (991 tests in 36 s, Release).

## A green backend-parity test does not prove both backends ran (2026-08-15)
The Metal case is appended only `if CompositorMetalEngine.shared != nil` and nothing records which backend ran. Fix once:
an `XCTContext.runActivity` per iteration naming it.

## The multi-pass effect decline path is reasoned-correct and uncovered (2026-08-15)
`EffectPipelines.encode` returning false is honoured by its caller, but only a refused texture allocation takes the path
and no simulator refuses one. It arose from a clean merge that made a `@discardableResult` signal go unread.

---

# Open owner reports

## "Not enough memory" notices and apparent crashes on the iPad during the TODO 18 A/B, uncounted — December3
No OS crash or memory-kill report for Dec 3 and all 20 probe launches exited 0; that probe recorded no notices. The
Dec 5 A/B (after `a98c7afe`) counts refusals and passes; not yet confirmed by the owner on a staged build.

## Scrubbing a 5000² five-layer scene blocks the main thread for 157–206 ms on the iPad 9 — December3
MEASURED, both builds (branch 157–159, pre-scheduler base 190–206; SCHEDULER.md rule 1). The branch's longest burst has
two `updateUIView` passes of 62 and 63 ms.

## Recolour's from pick on the owner's own scene was reproduced only by inference — December3
The owner's Nov 29 screenshot (build `295db7e7`) shows the from swatch still at mid grey with the out-of-memory notice up.
A pick now composites only the band around its pixel (`FrameRecipe.windowed(aroundRow:)`). Not reproduced: Test1 is not
on this Mac, the notices were deleted in `8fa139ef`, and no 5000² cold drive of Recolour was run. If the hair still does
not change, get Test1 and drive the from pick (TODO "Audit fixes that never reproduced").

## Copied Test1 changes ink color after To Cross burst — October29 (status unverified)
36 To Cross cuts in ~14 s through a public test: red ink before, black across the faces after. The scene has a Recolour
layer. Trace whether the after frame is an uncomposited overlay or lost effect settlement. No appearance qualification.

## Severe drawing/erasing latency and another drawing crash — 2026-10-26
Owner: major latency on some strokes and erases, one more crash while drawing. Recording `recording-20261026-213750.jsonl`
(Test1 4096², v1.0.43(1), build 2026-10-25T22:03Z) was pulled; not analysed (evidence deleted). An earlier recording of
the same period showed a touch-end delivered ~0.74 s late around a main-thread vector render (~1.13 s `mainBusy`;
could not tell new raster work from waiting on `rasterizeLock`); the stroke-begin refresh asked every host. An iPad
jetsam at Oct 26 21:35 named `backboardd` per-process-limit at 1,850 MiB with the app at ~1,021 MiB (TODO's intermittent
whole-iPad failures).

## A scene-update watchdog fired inside a `LazyVStack`'s layout (2026-09-16)
`0x8BADF00D` in `LazyVStackLayout.sizeThatFits` → nested `ForEach` → `_ArrayBuffer._consumeAndCreateNew`. The only view
of that shape is `BrushEditorScreen.outputColumn`, a static catalog of 13 entries — nothing to cap; reads as an
already-stalled main thread (backboardd at its jetsam limit) sampled in layout. Not reproduced. A second report in the
same view is the signal.

## macOS cloud-access prompts during agent work — October 28
Repeated ChatGPT prompts for OneDrive access; no agent reports reading cloud paths. Operational, not an app defect (TODO).

---

# Canvas, rendering and live picture

## Stroke landing: a layer's live windows and the shape preview stay trilinear past level 0 — December5
`CanvasInk` shows the live stroke, held strokes and timing trail by `CanvasFilter`'s rule at every level, so they land
exactly. A live element edit's and a stream's window (`WindowSurfaceView.inkLevel`, a held `FrozenWindow`) and
`ShapeOverlayView`'s preview are bilinear at level 0 only: zoomed out past 2:1 (the owner's 5000² at fit is level 1) they
are trilinear and can move by up to ~20 of 255 when the base replaces them. Handing them their box level means a second
surface each.

## The half-level bake is not exactly half at an odd canvas size — December5
`BakeFile.halfTile` boxes with `canvas_filter_halve`, which counts the missing column/row of an odd size as transparent:
the half's last column or row is half-alpha. The window draw maps by `(width + 1) / 2`, so it lands within a pixel. Found
by reading; not seen.

## The raster eraser and a textured brush composite their whole window on main every touch-move — December5
`.subtractive` without cel content punches the backdrop with the coverage over the whole window (`StrokeScratch.image` →
`renderedImage(size: windowRect.size)`), and `windowContents` multiplies a textured brush's paper over the whole window —
once per window version, on the main thread (SCHEDULER.md rule 2). Pre-existing on `b249f729`; not measured. The vector
Mode 1 eraser already does it off main (`requestCelContentIfStale`); `CanvasInk`'s own work is already damage-sized.

## An effect layer between two live hosts is left out of the live picture (2026-10-11) (status unverified)
`liveHostRun` (`RenderRequest.swift`) spans the leaves whose hosts draw (active layer, streams, floats); an effect layer
inside the span has no host, so its grade is absent while the pair is up (On Top streams and folder floats; In Place
composites the real tree). Found by reading, before TODO 18's two-merged-pictures change. Fix would composite it into
`LivePairCut.overHost`'s picture; worth it only if the owner meets it.

## On Top stream references may blank for a frame on Move exit — October28 (unproven lead)
The ordinary ink base excludes the live stream but retires the group holding its frozen window before the new host window
necessarily presents. Source ordering only; no public blank-frame claim (TODO's Move-exit check cites this).

## A cel-pose live band transports stored backing with editable ink — October29 (status unverified)
A `.cel` graph edit makes the whole leaf a live run moved by `inkPose`, but the image holds both ink and the cel's stored
raster/baked backing; `CelContentPlacement` moves only the ink with cel channels. Source prediction: with x+8, a backing
dot moves during the drag and snaps back at rest. No drawn witness.

## A cel's own pose channel may still rasterize on the main thread every frame (2026-09-06) (status unverified)
MEASURED then at 73.6 ms a frame on 2048² with 63 strokes (PERFORMANCE.md §14.6,
`PlaybackTickBench.testTheSameTickOnACelsOwnPoseChannel`): only a container pose engaged the baked picture. S5 since
made every document rest on the bake; re-run the bench before acting. The unmeasured side was the graph-node drag.

## The canvas hands Core Animation a non-native pixel format (2026-08-16)
`CompositorMetalEngine.readBack` still builds `premultipliedLast` RGBA, so CA converts the canvas-sized image inside the
commit on main — for the two mid-stroke halves (the rest picture comes off the bake in CA's own layout). A hitch per
stroke-lift, unmeasured on device. Fix: `bgra8Unorm` accumulators (one capability check); `CompositorParityLogicTests`
compares values and would not notice either way.

## A vector cel holding warped text re-warps it on every invalidation (2026-08-26)
`VectorCanvas.draw(text:)`'s `.projective` arm runs a supersampled CoreText pass and a synchronous GPU warp
(`waitUntilCompleted`) on every flatten (tick, thumbnail, onion). A memo would be a destination-sized bitmap tenant in a
budget that fails silently, plus `Hashable` across `TextRecipe`/`Typography`/`TextFrame`/`FontDescriptor`. Measure how
often such cels flatten first; owner trade-off.

## Starting a masked stroke pays a full CPU composite mid-gesture (2026-08-28)
`MaskResolver.coverage` calls `CoreGraphicsCompositor.composite` for each mask source, synchronously on stroke begin
(`resolveLiveMask`), whatever the backend (parity decision). The same function was MEASURED at 203.3 ms with one grading
layer (iPad 9, Release, 2048²); the mask path itself was never timed. Fix is a budget (breaks parity) or caching higher up.

## Onion skin at Full pushes canvas-sized sources through the compositor's cache (2026-08-18) (status unverified)
At Full, `OnionSkinRasterCache.image` falls through to `PixelOps.rasterize(cel:)` with memoization, so skins can evict the
artwork's flattens (3 GB iPad, 4096²: ~3 slots; 10 skins ≈ 2.9 s a drawing change, MEASURED 2026-08-18). The owner's
2048×1024 is unaffected. Filed before the one `MemoryBudget`; the panel's estimate models the cost. Fix candidates:
`memoize: false` at Full, or own entries.

## Interpolate mode's onion skin is unmasked (2026-08-17)
`InterpolationReferenceOnionSkinSource` flattens reference cels (which can span layers) with no mask; clipping needs each
contributing cel's own layer mask. Interpolate mode only, two ghosts.

## A hard round dab has a fully aliased edge, starting well below hardness 1.0 (2026-09-04)
**RULED (owner): edge softness becomes a brush control, and nothing is fixed until it does** — *"this aliasing thing
should be a slider option in the brush edit menu… best done when i get it physically on my ipad"*; some aliasing is part
of the rough-ink look, so never antialias every dab globally, and do not take the repair on its own (BRUSH.md §8.4,
§12 stage 10). No softness field exists yet.
Mechanism: CoreGraphics rasterizes a radial gradient as constant-alpha bands whose budget scales with the falloff's
extent. MEASURED distinct alphas in a 20 px dab: hardness 1.00 → 2, 0.99 → 2, 0.95 → 3, 0.80 → 14. At 0.95 the count is
3/4/4/3/6 at radius 2.5/5.5/10/20/40 (5/7/9/8 across a stroke at 5/11/24/48 pt) — so 0.93–0.99 is not a stable look.
Hidden today by ~10:1 dab overlap; visible on single taps, wide spacing or low flow, and on slow curves (RMS edge error
0.280 px vs 0.179 repaired; 1/√12 = 0.289 is pure pixel quantisation).
Measured, ready repair (not taken): two gradient stops with `startRadius = hardness·R`, `endRadius = R`,
`.drawsBeforeStartLocation`, **clipped to the dab box** (else ~1000 µs a dab, not ~1), inside `DabGradientCache` (at a
`stampCircle` site it breaks raster/vector parity); hardness 1.00 byte-identical. Cost +0.76 µs/dab on Hard Round (MEASURED
sim, INFERRED iPad ×1.31). Softness field: +0.09–0.18 µs; softness 0 = today. A one-pixel floor is refused (breaks dirty
rects, clips ink, shrinks the eraser core).

## A 16383² canvas draws nothing the artist can see (2026-09-02) (unreachable on the iPad 9)
`maxCanvasExtent` is now derived from the device budget, so this size is only reachable on a larger machine. MEASURED on
the iPad 9 (Release `41eafa9`): the render succeeds (143.5 ms; bare fill 489.5 ms; ink present), but the canvas-sized
image never reached the screen (read back empty; 12288² showed), and downscaling it into a 400² context killed the test
process. INFERRED: ink shows in the (smaller) live scratch and vanishes at lift. The other half — default `.linear`
minification losing a 5-pt line from 4096² up (point-sampled 0 px against 800 box-filtered) — is fixed by `.trilinear`
(`CanvasLayerFilterLogicTests` pins the property, not pixels). Open: bound or tile the displayed image on big machines;
mipmaps add ~⅓ texture per layer that no budget counts (PERFORMANCE.md §9 items 2, 3, 5).

---

# Memory and performance

## The memory allocation audit's open items (2026-09-01)
PERFORMANCE.md §9 and §13 are the measurements; canvas bytes are w·h·4. Closed 2026-09-06: items 3 (fill session budget:
MEASURED 38.0/42.0 B a window pixel), 5 (byte-bounded mask and vector memos, per-tick evictor deleted), 6
(`MemoryPressure` seam), 8 (`VectorUndoCost`). Item 12's memory claim REFUTED (snapshot shares buffers: +0.7 MB for 20
raster cels). Item 4 DECLINED (blanked hosts keep bytes — every host image is an alias of the cel's own; only CA's copy,
~9.5 MB, could be freed and whether a zero-alpha mask already does is unmeasured, PERFORMANCE §13.5).
Filed open (status unverified since TODO 18 moved the caches into one `MemoryBudget`):
1. `FrameRecipe.resolveSources` holds one canvas-sized image per visible leaf (the whole-frame consumers are chunked since
   RENDER §3.4).
2. The live-stroke commit opens the cel's canvas-sized `CGContext` (`RasterLayerTexture.ensureContext`) unbudgeted.
7. The Metal upload cache's budget collapses to zero at 4096² (walk textures take the whole 192 MiB), silently.
9. `OnionSkinRasterCache` sizes its limit from the newest entry (84 MiB under a 64 MiB budget after Half → Quarter).
10. `Cel.thumbnail`, one `DabGradientCache` per cel and one `StrokeSpatialIndex` per canvas have no global bound.
11. `LayerRenderSource.solid` renders a full canvas per value layer per rebuild.

## A 6000² document is killed by jetsam before it can play (2026-09-09) (status unverified)
MEASURED on the iPad 9 (Release, `PlaybackProbe`): 6000², one vector layer, two frames — signal 9 while the baker
composites; the same on `9194b3f`; 4096² completes. On a simulator with the iPad's budget it bakes and plays 788 MB above
rest (PERFORMANCE.md §22.2), and two device `EXC_BREAKPOINT`s there are now refusals (§22.3). Only a device run says; the
probe now samples through the bake.

## Raising the canvas maximum reaches raster storage no budget bounds (2026-08-27)
A raster tier that holds ink allocates canvas-sized buffers (MEASURED ≈1.02 GB at 16383²) with no check; blank cels and
vector ink cost nothing. Strips bound the compositor's walk, not its full-frame destination. Product decision (storage
budget, warning, or accept). `maxCanvasExtent` now caps the iPad 9; only larger machines reach this.

## Evicting a vector render that a layer host is displaying frees nothing (2026-09-09) (status unverified)
The host's base slot holds the same `UIImage`, so eviction frees 0 bytes and forces a re-render. MEASURED
(PERFORMANCE.md §16.2): three layers at 4096², 192 MB memo against 192 MB held by hosts; at 6000², 137 MB against 412 MB.
Likely answer: displayed renders are not eviction candidates (a floor of layers × canvas bytes). Filed before TODO 18's
let-go changes.

## Above 2048×1024 the decoded-frame ring may hold under a frame or two (2026-09-09) (status unverified)
Filed when the ring was 96 MB (4096² = 67 MB a frame, 6000² = 137 MB); it is now `max(96 MiB, budget / 6)`. MEASURED
then: a baked flip decodes at 9.8 ms (4096²) / 20.0 ms (6000²), simulator; INFERRED 6000² misses 24 fps on the iPad.
Raising the budget is a memory decision on a 3 GB device.

## A scrub at 4096² with the onion skin on spends ~1.3 s of main thread building the ghost (2026-10-13)
MEASURED, iPad 9 simulator Release, 60 steps (PERFORMANCE.md §34.2): ghost ~1.3 s against ~0.1 s of decode (8 of 60 on
main; none at 2048×1024). Move to TODO if scrubbing with onion feels heavy on the iPad.

## The layer panel's reload stalls the main thread for 1.2–1.7 s on the iPad 9 (2026-10-10)
Four hang reports (build `55c4fc7`): in `LayerStackListView.reload()` → `LayerStackCell.configure` / cell building, once
in `handlePinch` → `mergeLayers` (~0.25 s). Main-thread CPU only 0.01–0.10 s — blocked, with memory pressure 83–89 % and
flash GC. Symbols from a rebuild, so approximate. Not reproduced; trace `reload()` on the iPad 9 with the owner's document
size, and whether it reloads on passes that change nothing.

## Every `draw(_:)` view on the timeline track is as wide as the whole document (2026-08-29)
`contentView`, ruler, rows, key-marker bands and graph band are `totalWidth` wide, so bitmaps scale with document length
(arithmetic: 96 pt band = 13.8 MB at 300 frames × 30 pt; 55 MB at 120 pt/frame; 184 MB at 1,000 × 120). INFERRED and to be
checked first: past ~8,192 pt (273 frames at default zoom) nothing may be backed at all. Fix belongs in making the track
viewport-relative.

---

# Data safety and persistence

## `validateProject` cannot see a file that is intact but unreadable (2026-08-17)
It checks the manifest decodes and named files exist (PNG signature only for PNGs), so a vector payload this build cannot
read passes: no auto-repair, the gallery shows it healthy. Since 2026-08-21 the loss is reported
(`ProjectLoadDamage` → `SaveDamageGate` asks before an artist save; autosaves write to history only), but pruning and
`latest.paintproj` can still age out the last intact copy. Fix is a content probe per file type (a full parse at launch).

## One malformed layer or cel entry fails the whole project open (2026-08-17)
`ProjectManifest` decodes `[LayerManifest]` and `[CelManifest]` without per-element tolerance. Not silent: validation
fails, launch auto-repair restores a backup, the gallery marks it. If changed, use the lossy wrapper
(`VectorCanvasData`'s trap: a hand-rolled try/continue re-reads the failing slot forever).

## Permanent old package-layout fallbacks violate the current-format rule — 2026-10-26 (status unverified)
`ProjectPackageLayout` keeps pre-(57) bare sidecar/video names and `tidyEveryProject` normalizes `Projects/` only. Retire
with a one-shot repair over Projects/Backups/Trash built from the previous writer's real packages (TODO's inline-legacy
item).

## A build older than TODO (57) opens a (57) package with the drawings deleted (2026-09-09) — accepted, one-way
A (57)+ save records sidecars as `drawings/<celID>.json`; an older build looks under `images/` and loads vector ink blank.
**So once a device has run a (57)-or-later build, never install an older commit over it.** Escape hatch:
`Backups/<projectID>/preupdate-*`, taken before the first (57) launch.

## A project's restored brush texture can be held down by a negative cache entry (2026-09-05) (status unverified)
`BrushTextureStore` memoises a miss; if a name is asked for before
`restoreCustomBrushTexturesFromProject` writes it, the brush draws nothing until relaunch. Only documents with tips
imported on another device. Fix: drop negative entries for restored names; the test must ask first, then restore.

## Cold damaged-text scene accepts new ink without showing it — October29 (status unverified)
In the strict-text recovery UI a size-1 pure-red Opaque Round stroke on 64² left no red pixel in the retained package even
through the full renderer, while the earlier blue strokes drew. Trace small-brush coverage/culling before touching the
fixture; no minimum-width inflation. TODO's "damaged-text cold recovery".

---

# Tools, editing and UI

## All Layers selection: risks left open when TODO 15 closed — December3
A stroke on a raster cel during its ~100 ms Move landing drops the landing (undo out of step); raster parts under a
transformation layer; Freeform/Distort on raster parts; floating raster pieces not clipped by the layer's alpha mask (as
single-layer Move); Clear's raster part does canvas-sized work on main once per layer.

## Canvas Padding while a vector Move is held may write pre-resize geometry (2026-08-27) (status unverified)
Filed: `setCanvasPadding` replaced the `VectorCanvas` and a held float's cancel wrote pre-resize geometry onto it (no ink
lost, wrong offset). `applyCanvasResize` now calls `commitAllInteractiveState()` first, which looks like the fix; no
witness was run.

## A flattened cel keeps pose storage that can no longer render
`rasterizeLayer` and `moveCelToLayer` clear `vector`/`interpolation` but not `transformTracks`/`pendingPoseBaselines`:
pose markers stay on the timeline and a keyframe press writes more poses into it. `duplicateCel`/`copyCel` drop both.

## Splitting a stepped pose channel changes the left half's last frames (2026-09-11)
`TransformTrack.split(atCelLocalFrame:)` inserts a key at `cut-1`; with `step > 1` frames before the cut sample inside the
re-parameterised segment (MEASURED, step 3, cut 5: 22.5 where they read 30). Needs a ruling on what a stepped split keeps.

## The factored blend can tilt a level drawing between two keys (2026-09-06) — RULED: keep the blend
A one-corner Distort (or any sheared affine) keyed across two frames drifts off level between keys (MEASURED 0.5–0.7° for
a symmetric pull; a 43-row diagonal streak for one corner): `PoseInterpolation.blend`'s rotation × symmetric polar split
reads shear as rotation. **Ruled: keep it** — it is what turns a keyed rotation the short way (KEYFRAMES §4.3). The keys
themselves are exact.

## Three silent refusals (2026-09-03)
- Merge Down on a frame where the lower layer has no cel: `requestMerge` drops `mergeLayers`' result (status unverified).
- A graph channel row: `AnimationTimeline` closes the list and discards `revealPoseChannel`'s result, so at a frame on
  another cel nothing comes up.
(The third, Flip on a vector layer doing nothing, is fixed.)

## The raster Move float: fixed-size handles, and one total touch claim (2026-08-22 / 2026-09-06)
`FloatingPieceOverlayView` is the last user of `TransformHandleView`/`TransformOverlayView`: fixed 24×24 handles (the
defect the owner reported on the vector Move box), not the stage-4 handle pattern — **do not add a third user**; copy
`ObjectTransformFrame`/`ObjectTransformDrag`. It also has no `CanvasTouchChrome` case or `hitTest` override, so it claims
the whole canvas (a guide grip under it wins only by view order). Fix: `claimsTouch(at:)` against
`piece.transformedBounds`, a chrome case, and `CanvasTouchOwnerLogicTests.isReachable`.

## Cut is a no-op on screen when the eraser is thinner than the line (2026-08-22) — owner decision
Mode 2's pieces get round caps that refill a gap narrower than the stroke; the list gains an element and no pixel changes
(the live preview shows it faithfully). Options: leave it; refuse sub-diameter cuts; widen the span by the radius.

## A stroke begun under a timeline popover was cut short (2026-08-16)
Closed as of 2026-08-20/TODO (110): an interrupted stroke now commits (`StrokeGiveUp.interrupted`) and no presentation
over the canvas is a UIKit popover. **Residue:** samples UIKit never delivered are unrecoverable, so the stroke can be
short. Do not "fix" it by deferring a teardown — that reopens the canvas freeze `CanvasTransformFreezeUITests` pins.

## The palm baseline behind the two-finger snap has never run (2026-08-17)
`currentAccompanyingFingers()` subtracts the fingers present when the shape formed, so a resting palm cannot snap it; the
owner's capture never delivered a palm (`base:0`). A capture with nonzero `base:` is the first evidence. A palm landing
*after* the shape follows is indistinguishable from the deliberate finger.

## A 250 pt timeline cannot hold four layers plus an open graph band (2026-08-30) — left deliberately
Content scrolls; nothing is lost. The band's 96 pt is ruled fixed (KEYFRAMES §11.6), the panel height is the artist's, and
auto-scrolling moves the reflow onto untouched rows (§11.3). Revisit only if the owner says the drag grates.

## Duplicate is a silent no-op against an adjacent neighbour (2026-07-28)
With zero free space after the source, Duplicate correctly does nothing and says nothing (`clampedCelLength` nil). Grey it
out; placing elsewhere or shifting cels is a timeline design decision.

## Switching brush presets resets live size/opacity (2026-07-22) — needs a product call
`selectPreset` rebuilds the profile from the preset, so re-tapping the current brush discards a dialled-in size.

## Nothing batches per-cel content restores across several cels into one undo step (2026-09-04)
`registerVectorElementsUndo` is one cel; `withStructureUndo` reaches cel content only via bespoke fields
(`videoCrops`). So BRUSH.md §2.10's apply-to-layer / apply-to-document has no mechanism; a step holding a thousand cels'
lists is a memory-budget question first.

## A folder's key markers are drawn but cannot be asserted (2026-08-29)
`TimelineFolderRowView` is an accessibility element, hiding its `TimelineKeyMarkerBand`
(`timeline.folderTrack.<name>.keys`) from XCUITest. Dropping the flag changes a shipped row's accessibility shape.

## `readLayerStrokeCount` answers 0 for every vector layer (2026-08-27)
It reads the raster tier, so a test on a default (vector) layer gets a plausible wrong number (it caused two false
data-loss reports). Use `readVectorMarker(...)?.strokes`; a loud failure needs a full-suite run.

## An unclamped zoom-out drag can store a coordinate 100× the canvas extent (2026-08-27)
Zoom has a 0.01-of-fit floor and no ceiling. Stored samples are clamped at encode (`PackedSampleRun`, owner-ruled
clamping), so far-off ink is truncated at the boundary rather than stored.

---

# Waiting on the owner's iPad

## The canvas slides sideways after a pan near square (2026-11-29) — fixed in code, awaiting confirmation
Cause: the right-angle snap was re-decided every pass from a wall clock, so a view resting near square swung up to 2.6°
(~36 pt under the hand, INFERRED) after lifts. `CanvasViewNavigation` now decides it once per movement.
Witnesses: `CanvasViewNavigationLogicTests`, `CanvasTouchUITests.testAPanJustOffSquare…`.

## The canvas stops answering two fingers, or answers them in part (2026-09-16 … 11-24) — fixed in code, awaiting confirmation
Cause: canvas recognizers tied by failure requirements, which UIKit resets only as a whole.
`CanvasTouchCore` + `ListeningGestureRecognizer`s replaced them; 43 flights are replayed
([canvas-touches-2026-11-24.jsonl](docs/bug-evidence/canvas-touches-2026-11-24.jsonl)). **If it returns**,
`CanvasTouchAudit` saves a `flight-…` with trigger `canvas`.

---

# Stubs and cleanups

## Missing / stubbed, as designed
- Distort does not yet act on a floating placed image or video (no home for the projective residue).
- Adjust panel and Actions' Cut/Copy/Paste notices where still stubbed; the timeline block menu's "Select Multiple" does
  nothing.
- No UI to change `fps` (fixed 24) or edit scene length directly.
- Square/custom brushes are tiled round dabs (scalloped edges); per-stamp `.normal` builds opacity at self-crossings
  (flow vs opacity not separated). Slow raster strokes wander slightly from hand tremor, not timing (100 → 106 dabs per
  100 pt at 0.4 pt tremor; 149 at 0.8).

## Cleanup opportunities
- `CanvasManager.flippedImage` and `RasterLayerTexture.flipped` are the same mirror draw twice.
- `ContentView.saveIfNeeded` fires only on scene phase and Return-to-Gallery (safe while every entry goes via the gallery).
- A vector cel still carries `fillImage`/`bakedImage`; the owner wants vector divorced from raster
  (VECTOR_INTERPOLATION.md §4 item 26).
- `FlatteningLiveWalk` input retention for direction-reading brushes is still O(N) while a pen is held (draining is fixed).

---

# Closed — kept only because code or docs cite them

## Drawing on a vector layer at 4K is capped at ~19 fps by the live stroke preview — FIXED 2026-08-20
MEASURED on the iPad 9: 53.8 ms a dab at 4096² (raster 4.0), 16.4 at 2048² (3.0) — a fresh canvas-sized composite per
touch-move. Now `scratchView` is a sibling layer (`VectorPreviewPlan` has no case expressing the old composite);
simulator after 3.9 ms at 4096² (PERFORMANCE.md item 11). The owner's "17 fps" has not been re-confirmed on the iPad. The
shape — a canvas-sized allocation per input event — also hid on vector Move (item 16).

## Starting a stroke before the last one has rendered leaves the last stroke gone (2026-09-04) — FIXED
`UnlandedInk` keeps the finished picture on its own layer until the base lands.

## Pinch-to-merge measured the wrong axis (2026-08-22) — fixed
`PinchMergeGate` gates on vertical closure (`mergeCloseFraction 0.45`, `minimumVerticalClosure 20` pt), never radial
scale: with fingers 137 pt apart horizontally the old radial 0.6 threshold was **unreachable** (floor 0.838 even with
fingers meeting). The owner's samples (`recording-20260822-120508`), the fixture in `PinchMergeGateLogicTests`:

| t | horiz gap | vert gap | radial | scale | vert / start |
|---|---|---|---|---|---|
| 2.09 | 137.0 | 89.0 | 163.4 | 1.000 | 1.000 |
| 2.26 | 139.0 | 66.0 | 153.9 | 0.942 | 0.742 |
| 2.29 | 126.5 | 35.0 | 131.3 | 0.803 | 0.393 |
| 2.31 | 124.5 | 10.5 | 124.9 | 0.765 | 0.118 |
| 2.33 | 115.0 | 13.5 | 115.8 | 0.709 | 0.152 |

One accepted cost: a pair latching under 20 pt apart vertically cannot fire.

## The mask cache had no byte bound (2026-08-20) — fixed 2026-09-06
`MaskResolver.cacheBudgetBytes` = an eighth of the texture budget (coverage is 1 byte a pixel), count 8 second ceiling.

## Fill and Clear on a selection rewrote an in-between's canvas (2026-08-28) — fixed
`admitSelectionContentWrite` refuses on a derived cel.

## Duplicating a layer dropped an in-between's recipe (2026-08-14 / 09-11) — fixed
A duplicate flattens its in-betweens (`InterpolatedCelCopyLogicTests`).

## The `resolvedBackend(for:) == .metal` premise was a tautology in one Metal suite — fixed
`LiveHalvesStripMetalLogicTests` now also requires a leaf with pixels; `.attempt == .image` alone is not a witness (an
empty half returns it).
