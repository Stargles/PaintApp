# NOTES — tmp/dec3-sched (TODO 17 only; TODO 18 belongs to another worker on its own branch)

## 1. Goal and done-bar
TODO 17 + owner's Dec 3 ruling (TODO.md on main `602c404d`, not in this branch's TODO.md): on an effect
vector layer the ink is only the grade's mask; WHILE DRAWING, the stroke in flight shows in its own colour
through the EXISTING live-stroke / pre-bake preview (no new mechanism); once its graded result lands it is
only the grade; committed strokes never show as ink. Same for fill and other pre-bake previews.
Test must assert: (a) during `-uiTestSlowBakeMillis`, a just-drawn stroke shows in its colour while earlier
committed strokes on that layer show only the grade; (b) after the bake, no red anywhere; hue 0, ±3°, +120°.
Done-bar: logic + cold-start UI test green and mutation-tested (commit first, mutate second); a screenshot
looked at; fast tier Debug AND Release green, totalTestCount reconciled; check-ui-identifiers/helpers clean;
pbxproj dup-id []; `-only-testing` VectorLayerEffectUITests, SandwichCompositingUITests,
BlendModesAndCompositorUITests (both in LayerUITests.swift); tools/playcheck.sh GREEN on an iPad 9 sim.
simlock-wrapped runs; no merge/install; no subagents; delete NOTES.md in a final commit when 17 is done.

## 2. State
- Worktree `~/PaintWork/PaintApp-dec3-sched`, branch `tmp/dec3-sched`, head `ebf38828` (on bb085009).
- `4511c287` first fix (isAnEffectLayer = layerEffect != nil; liveHostRun excludes effect layers).
- `ebf38828` the ruling's preview. **Compiles (build-for-testing OK, `evidence/build17b.log`); no test
  updated or run against it yet.** It reverted 4511c287's host alpha 0 and activeID exclusion in
  CanvasView, so 4511c287's tests that assumed "nothing shows" may now need changing.
- Own simulator: iPad (9th gen) `586AF193-9ED2-4BBC-AD9F-A7FD29D7FB1D`; delete when done.
- Evidence `~/PaintWork/dec3-sched-evidence/` (run17a.log = first run: 35/37, see §5a).

## 3. Decisions and why
- Cause (4511c287): `isAnEffectLayer` was `!kind.holdsPixels && layerEffect != nil`, so a graded vector
  layer became the live pair's middle and its host drew ALL its ink plain until the bake landed.
- Preview design (ebf38828), all reuse:
  - `CanvasManager.liveMaskHosts(tree:)` (RenderRequest.swift): graded vector layers that are active or in
    `liveHostsBesidesTheActive`. `liveHostRun` still excludes every effect layer (incl. held ones now), so
    their leaves are never hidden from the composite: the committed grade stays visible mid-stroke.
  - `CanvasView.hostCut`: run + mask hosts as cut ids; any mask host forces `.overHost` (the existing
    TODO (160) cut: one whole-frame picture, hosts over it). `makeSandwichRecipe(over:)` now allows an
    empty run (= whole frame, nothing hidden).
  - `LayerHostView.inkIsOnlyAMask` (set in `showAlphaAndFill` from `isAnEffectLayer`) hides
    bakedImageView and sets `StrokeCanvasView.inkIsOnlyAMask`: base slot (`imageView`) empty, no
    rasterize (early-out in refreshDisplay after `plan`), scratchView + heldInkView (`unlandedInk`)
    still show. No base lands to retire held ink, so it is dropped on the host's blank edge
    (`hostBlankingChanged(true)`), i.e. when the bake takes over at `.rest` — trap 2 keeps `.midStroke`
    until then, so the lifted stroke stays in colour until its grade is on screen.
  - Cost: selecting an effect layer now pre-warms a whole-frame live pair per key (normal layers already
    pre-warm two halves; pre-4511c287 the effect layer did too).
- Known approximations (tell the owner if asked): in-flight ink is drawn over every layer above the
  effect layer (overHost, as the Guide case already rules); the vector eraser's `.replacement` preview on
  an effect layer shows nothing until the bake (it lives in imageView); an effect layer that is merely
  *between* run leaves (stream elsewhere) loses its grade while the pair is up.

## 4. Dead ends
- No identity/no-op fallback exists for effects (`Effect.*.isIdentity` is never read by the renderer;
  `needsCompositorOnCanvas` engages on any `node.effect`). Do not hunt for one.
- graphify graph.json is absent in a fresh worktree (`graphify update .` first if wanted).

## 5a. Open problems (17)
- `EffectInkIsOnlyAMaskUITests` line 77: `layerOptions.blendMode.hsvshift` not found after one tap on row
  2 + Blend Mode button. Look at run17a's xcresult failure screenshot first: row tap may select instead
  of opening options (use `setBlendMode`'s select-then-open from PaintUITestCase), or the menu needs a
  scroll to reach HSV.
- That test must be rewritten to the ruling: (a) slow-bake window: draw stroke 1, let it bake, draw
  stroke 2 → stroke 2 red (its colour), stroke 1's area graded and not red; (b) after the bake no red.
- `SandwichLiveHostsLogicTests` / `LayerKindLogicTests` from 4511c287: re-check premises vs ebf38828;
  add a logic test for `liveMaskHosts` (active graded vector layer → [it]; value-effect/Guide → []).
- Unproven: that the held ink really survives until the bake lands (trap 2 + blank edge) — the UI test (a)
  is the proof; mutation = make `inkIsOnlyAMask` setter a no-op (committed ink shows red) and remove
  the mask host from hostCut (stroke 2 invisible).

## 5. Live hypotheses (18) — OWNED BY THE OTHER WORKER (own branch); reference only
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
`open` run17a's xcresult failure screenshot (or `xcrun xcresulttool get test-results tests`), fix the
menu path in EffectInkIsOnlyAMaskUITests, rewrite its assertions to (a)/(b), add the liveMaskHosts logic
test, then run `-only-testing` for LayerKindLogicTests, SandwichLiveHostsLogicTests,
VectorLayerEffectLogicTests, EffectInkIsOnlyAMaskUITests, VectorLayerEffectUITests with
`tools/simlock.sh ... -destination id=586AF193-... -parallel-testing-enabled NO`, log to file.
