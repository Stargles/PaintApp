# NOTES — TODO 190 (one-tap stack edits: slow, and the active layer on top), worker 2 hand-off

Temporary worker notes (~/.claude/CLAUDE.md): the successor rewrites this as its own; delete and commit the deletion
before merge (the brief says: in the final commit).

## 1. Goal and done-bar (the brief, short)
Finish, in order: (1) wrong order — fix 1's logic test run + mutation-checked; the general overHost fix (active's
committed ink stays in the picture), decision in the model, UI test asserts upper layers on top at every sample, grade
visible and hidden; at-risk UI classes run. (2) Slowness — the pair rebuild an R1 scheduler job that outranks the R3
bake, no duplicated walk; measure (Release, iPad 9 sim, main vs branch, CPU idle recorded, A/B interleaved); state the
bound. (3) Base `5e5bf15a` timing, waiting only for the current frame's bake. (4) Other one-tap edits timed (opacity,
blend, effect on/off, reorder, select, undo/redo); fix any sharing the slow path; list unfixed with numbers.
(5) Gates: fast tier Debug + Release (xcresult count = static `func test` count), UI classes of layers/sandwich/
effects/playback, `tools/playcheck.sh <udid> -configuration Release` GREEN, `HideSceneUITests` added to the install
gate's cheap assertions (bar 6, `PlaycheckGateUITests`), pbxproj dup-id `[]`. Update TODO 190 + 20, BUGS.md,
PERFORMANCE.md (MEASURED). Delete NOTES.md in the final commit. Do not merge or push. Report plain-language to parent.

## 2. State
- Worktree `~/PaintWork/PaintApp-dec5-hide`, branch `tmp/dec5-hide`, rebased on origin/main `f90e6ff4`.
  - `4a8fe52c` fix 1 (hidden node → `needsCompositorOnCanvas` false) + logic test — built, NOT yet run as a logic test.
  - `2821f327` seed: green mark on layer 2 at x 0.5; `HideSceneUITests` = timed sweep of 14 edits (`HIDESCENE` lines).
  - `3c855cbe` fix A: `CanvasManager.leavesLeftOutOfThePicture(run:)` (RenderRequest.swift); `LivePairCut.overHost`
    gained `hiding:`; `inkOnlyLayerIDs`; CanvasView `hostCut` returns `hidden`, mint hides only `hidden`,
    `pictureDrawsTheCommittedInk(ofLayerAt:)` sets `inkIsOnlyAMask` from the HELD pair's cut. Logic tests in
    SandwichLiveHostsLogicTests (2 new) + SandwichPresentationLogicTests (updated).
  - `4cc59415` part 2: pair rebuild + eyedropper → `LatestWins(scheduler:…, group: compositeGroup)`; `Scheduler.
    parkWhileOutranked` / `laterWorkIsOutranked` (R3 parks while an answer waits/runs; FrameBaker's start gate too);
    `r1last:` field; SCHEDULER.md rule 3 sentence; SchedulerLogicTests new test + VirtualExecutor `onPark`.
    Built Release; run6 below. The HideScene test edits (blend closes options inside the edit; effect-on = Undo; walks/r1last
    in the line) are in this commit too.
- Base `~/PaintWork/PaintApp-dec5-hide-base` (scratch, detached 5e5bf15a + seed/test copied uncommitted; seed has the
  mark) — built Release; run5-base log `~/PaintWork/dec5-hide-evidence/run5-base.log`. Its test is the run4 version
  (blend rows broken by the options panel — ignore those rows).
- Simulator: `~/PaintWork/dec5-hide-evidence/udid.txt` (iPad 9th gen). Evidence: `~/PaintWork/dec5-hide-evidence/`.

## 3. Measurements so far (Release, iPad 9 sim, HideSceneUITests; shown/settled seconds; ~0.3 s resolution)
- run4 = fix A, before part 2 (CPU 68 % idle): select-other 0.26/0.47, select-active 0.25/0.43, **hide-layer
  16.19/25.14** (grade visible: rest on stale bake until 15.3 s, then live correct, in order), show-layer 0.25/0.44,
  **hide-grade 12.38/12.60**, undo-hide 0.29/1.84, redo 0.29/0.94, show-grade 0.27/1.38 (content-addressed bakes
  already on disk → instant), **opacity-down 3.46/36.29**, opacity-up 0.28/0.52. **No wrong-order sample in any
  edit** (fix A works for hide with grade visible). Blend/effect rows unreadable (options panel over the probes).
- run5 = base `5e5bf15a` (CPU 62 % idle): select 0.29/0.54 and 0.26/0.59, **hide-layer never in 40 s** (stale bake
  the whole time), show-layer 0.30/0.55, **hide-grade never: stale ~8 s, then live with the active layer ON TOP (post
  red) to 40 s** — TODO 20 predates the scheduler — undo 0.79/1.71, redo never (wrong order), show-grade 0.34/3.86,
  opacity-down 3.36/never, opacity-up 0.29/2.53. So fix A alone already beats base on every edit it can time.

- run6 = part 2 `4cc59415` (CPU **22 % idle** — busy Mac, numbers inflated): select 0.27/0.52, 0.29/0.49, **hide-layer
  10.04/11.88**, show-layer 0.28/0.92, **hide-grade 6.63/6.85**, undo 0.27/0.46, redo 0.31/3.15, show-grade 0.24/0.42,
  **opacity-down 3.53/17.99**, opacity-up 0.25/0.43, **blend-multiply 13.76/13.94**, blend-normal 0.26/0.44,
  **effect-off 16.33/16.50**, effect-on-undo unreadable (every probe `da` — something dark covers the paper after
  effect-off + Undo; harness, not a picture: fix or drop that row). **Zero wrong-order samples in every readable row.**
- **Where the time goes now (run6 `r1last:` + `walks:`):** the pair waits **0 ms** and runs **8,175 ms**; one
  hide-layer edit = walks 17→26: pairStarted +6, pairCompleted +7, bake +2. So the R1 pair re-walks the heavy layers
  ~6–7 times for ONE edit (per strip of the striped composite? or per leaf memo evicted under the 888 MiB budget —
  `budget:` shows ~1071 total, refusals Compositor:741/R2, MetalCompositor:694/R3). Scheduling is no longer the
  bottleneck; the pair's own walks are. This is the root cause left for TODO 190's time.

## 4. Dead ends
- Probes at paper x 0.7 are under the layer rail; probes now 0.19 / 0.38 / 0.45 / 0.5.
- Blend rows with the options panel open read `da` everywhere — the panel covers the paper.

## 5. Live hypotheses / open problems
- Pair 15 s: pair and bake both walk layers 2/3 (~7k strokes) with memos evicted (888 MiB budget). Part 2 should
  show it in `walks:` all,pairStarted,pairCompleted,bake before/after each edit, and `r1last:` (waited, ran ms).
  If still slow: duplicate walk (bake mid-walk of the same leaf when it parks) → needs a join in the rasterize memo.
- Risk of part 2: R1 frame reads during playback now pause the bake while each read is pending (bake slower while
  playing) — check playcheck / playback UI classes. Held-frame + stream-display surfaces stay on `sandwichQueue` and
  can now run beside a pair (two canvas-sized composites; the budget admits peaks).
- Eraser under a visible effect: the cut flips to hiding the active at touch-down (`strokeIsLive && .eraser`) →
  a new pair must mint before the erase shows (gap = R1 mint). Needs a UI check (GuideOverStrokeUITests-style).
- Reorder not in the sweep yet (dragRow on a folder child) — report it unmeasured if not added.

## 6. Gotchas
- A Release build-for-testing takes ~20 min here (both archs + the test target recompiles the app sources).
- Edit sources only after the build has finished; `test-without-building` doesn't read sources.
- Picking HSV Shift from the blend menu starts from its defaults — effect-on is done by Undo.
- The bake bar value is `a|b-c` (spans of unbaked frames); the current frame is 1.

## 7. Next step
**First: why does one pair walk the heavy layers ~6 times?** Read `VectorCanvas.walkTally` (VectorLayer.swift ~2425)
and where `pairStarted` counts; check `StripedCompositor` (Engine/StripedComposite.swift) — does each strip re-rasterize
each leaf (RENDER.md §3.8 trap: caches keyed on buffer size)? and `PixelOps.RasterizeKey` / `VectorRenderCache` memo
eviction under the budget. Fix so a pair rasterizes each leaf at most once (memo kept for the pair's length, or full
picture not striped when it fits), then re-run HideScene (expect hide ≈ the rasterize of one heavy layer).
Then: logic tests (fast tier Debug+Release, incl. the new SchedulerLogicTests / SandwichLiveHostsLogicTests, mutation
of `leavesLeftOutOfThePicture`, `laterWorkIsOutranked`, fix 1's guard), at-risk UI classes (GuideOverStrokeUITests,
GuideUnderLassoMoveUITests, EffectSwitchSettleUITests, SandwichCompositingUITests, playback classes), eraser under a
visible effect, playcheck, gate assertion, docs. One base/branch interleave more on a quieter Mac.
Previous next-step (done):
Build `4cc59415` Release (`xcodebuild build-for-testing … -configuration Release -derivedDataPath build/DerivedData`
in the branch worktree, sandbox disabled), then run HideSceneUITests (as run4: `tools/simlock.sh xcodebuild
test-without-building … -only-testing:PaintSoftwareUITests/HideSceneUITests -parallel-testing-enabled NO`), compare to
run4/run5; interleave base/branch once more. Then fast tier Debug + Release, mutation checks, UI classes, playcheck.
