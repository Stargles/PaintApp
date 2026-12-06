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
    **NOT built yet.** The HideScene test edits (blend closes options inside the edit; effect-on = Undo; walks/r1last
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
- run5 = base: see log.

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
Build `4cc59415` Release (`xcodebuild build-for-testing … -configuration Release -derivedDataPath build/DerivedData`
in the branch worktree, sandbox disabled), then run HideSceneUITests (as run4: `tools/simlock.sh xcodebuild
test-without-building … -only-testing:PaintSoftwareUITests/HideSceneUITests -parallel-testing-enabled NO`), compare to
run4/run5; interleave base/branch once more. Then fast tier Debug + Release, mutation checks, UI classes, playcheck.
