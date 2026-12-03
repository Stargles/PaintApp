# NOTES — tmp/dec3-sched (TODO 17, 18, baseline A/B, scheduler repair-or-rewrite)

## 1. Goal and done-bar
Brief (orchestrator, Dec 3): (1) TODO 17 — on an effect-carrying vector layer the ink is ONLY the mask of
where the effect applies, never drawn as ink, any effect, any setting. (2) TODO 18 — switching a layer back
from HSV to Normal leaves the canvas stale and the timeline's bake bars orange "forever": root-cause in
scheduler / bake invalidation / memory admission, cold-start test red on main first. (3) Baseline A/B:
pre-S1 build (`fe69a7c0`'s parent) vs main, Release, interleaved, CPU idle recorded, iPad 9 simulator on the
playcheck scene (+ stroke latency, frame step, play fps, pan, fill, undo, bake/frame, kind/effect switch
settle, memory peak and steady); table into docs/SCHEDULER_DESIGN.md "Dec 3 audit", MEASURED/INFERRED.
(4) Decide repair vs rewrite, write why, begin. Bar: main beats pre-scheduler on every axis.
Per fix: logic tests + cold-start XCUITest asserting pixels, mutation-tested; fast tier Debug AND Release,
counts reconciled; check-ui-identifiers/helpers; pbxproj dup-id []; playcheck GREEN with a new
kind/effect-switch-settle phase. No merge, no install, no subagents.

## 2. State
- Worktree `~/PaintWork/PaintApp-dec3-sched`, branch `tmp/dec3-sched` from origin/main `bb085009`.
- Commit `4511c287` = TODO 17 fix + tests (see §3). Evidence `~/PaintWork/dec3-sched-evidence/`.
- Own simulator: iPad (9th generation) `586AF193-9ED2-4BBC-AD9F-A7FD29D7FB1D` (udid also in evidence/udid);
  delete with `xcrun simctl delete` when done.
- First run of the 17 tests (`evidence/run17a.log`, Debug, 37 tests): 35 passed. LayerKindLogicTests,
  VectorLayerEffectLogicTests, VectorLayerEffectUITests green; the new SandwichLiveHosts test green.
  Two failures, both test-side: (i) a wrong premise line in `testEveryLayerButAnEffectLayerIsItsOwnHost`
  (liveHostRun does not ask engagement) — fixed in the commit after 4511c287, not yet re-run;
  (ii) `EffectInkIsOnlyAMaskUITests` line 77: `layerOptions.blendMode.hsvshift` not found after one tap on
  row 2 + Blend Mode button — open the xcresult's failure screenshot: either the row tap selected instead
  of opening options (use `setBlendMode`'s select-then-open), or the menu needs a scroll to reach HSV.
- NOT yet done for 17: mutation run of the UI test (revert the two CanvasView/Layer lines in a throwaway
  copy, see it red), fast tier Debug + Release, check-ui-*.py, screenshot review. Nothing done on 18/A-B/4.

## 3. Decisions and why
- **17's root cause (not the hue):** `Layer.isAnEffectLayer` was `!kind.holdsPixels && layerEffect != nil`,
  so a graded *vector* layer counted as an ordinary layer: when it is the active layer, `liveHostRun` made
  it the live pair's middle and `CanvasView.updateSandwich` put its host up (`activeID`), drawing its ink
  plain, whenever the presentation is `.live`/`.midStroke` (a stroke on it, a slider tick, any edit) until
  that edit's bake lands — on the iPad seconds (recording: `bakeComposite` 3.6 s; label `sandwich:live`).
  "Sometimes" = which layer is selected and whether a bake is pending. Hue 0 is coincidence; a second
  look-alike: HSV **Colorize** at hue 0 turns everything under the mask red, the owner's ink colour.
- Fix: `isAnEffectLayer = layerEffect != nil`; CanvasView's `activeID` excludes effect layers;
  `showAlphaAndFill` gives an effect layer's host alpha 0 on every path (flat row, before the composite is up,
  interpolation scrub). Superseded the TODO (125) "live pair draws its layers plain" for graded vector layers.
- Consequence to tell the owner: while drawing on an HSV layer nothing shows until the stroke's bake lands
  (no live preview of the mask). Candidate owner question.

## 4. Dead ends
- No identity/no-op fallback exists for effects (`Effect.*.isIdentity` is never read by the renderer;
  `needsCompositorOnCanvas` engages on any `node.effect`). Do not hunt for one.
- graphify graph.json is absent in a fresh worktree (`graphify update .` first if wanted).

## 5. Live hypotheses (18)
- (a) After HSV→Normal, `needsCompositorOnCanvas` goes false, sandwich disengages, all 5 hosts re-render
  full pictures (95 MiB each at 5000²) → budget full → bake's `MemoryBudget.waitForRoom(2*frameBytes)` keeps
  returning `.deferred` (FrameBaker.nextWork) → bars never clear. S4 "as built" already noted refusals with
  evicted memos still held by host base slots.
- (b) Touch flag / `isSuspended` stuck (`Scheduler.shared.touchHeld`, `isSandwichStrokeLive`) — looked robust.
- (c) Presenter holds the old set waiting on a host that never reports ready (settlePresentation filters
  `!isBlanked && !isHidden`; alpha-0 hosts still count — check with the 17 change too).
- Recording 2 (`~/PaintWork/dec3-hsv/recording-20261202-223152.jsonl`, 11 lines) holds only mainThread
  spans: storeDecode 300–600 ms, bakeComposite up to 3.6 s; no switch event logged.

## 6. Gotchas
- Recording 1 is 127 KB with huge per-touch `label` census strings — grep with `cut -c1-300`, never cat.
- `VectorLayerEffectUITests` waits up to 4 s for red to vanish — that loop hid 17.
- `-uiTestSlowBakeMillis` (FrameBaker.compositeDelay) holds the edit→bake window open like the iPad.
- Hue slider id `effectSettings.hue`, range −180…180, value readable as accessibilityValue.

## 7. Next step
Read `evidence/run17a.log` result lines + xcresult summary; if green, mutation-test (throwaway copy outside
the worktree, or revert-commit-run-revert), then fast tier Debug and Release per docs/TESTING.md with
`tools/simlock.sh` on the own UDID. Then 18: write a cold-start XCUITest (HSV vector layer → Normal; assert
the ink appears and `timeline.bakeBar` value reaches "" within a bound), run on main to see it red.
