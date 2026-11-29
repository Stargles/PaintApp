# NOTES — tmp/nov29-fill (TODO item 3: Mend Gaps bleed, the V, stair-stepped edges)

## 1. Goal and done-bar
Brief: Mend Gaps closes gaps **under** the walling strokes, never past them into another region (bugs 1, 2);
a fill is exact at full resolution — if the budget can't hold the window, work in tiles/strips at full size,
never downscale (bug 3, RENDER.md §2.12 rule); fill stays near instant (measure tap-to-fill before/after).
Logic tests per case with mutations; cold-start V XCUITest at 1080×810; fast tier Debug; fill UI classes alone.

## 2. State
Branch `tmp/nov29-fill`, worktree `~/PaintWork/PaintApp-nov29-fill`. Bugs 1 and 2 fixed and tested (commits
fecffdea..HEAD). Bug 3 NOT fixed — cause confirmed only. Own simulator `nov29-fill`
5677C980-8DDB-4497-A76B-D2BC143A84E5 (delete when done). No evidence folder kept.

## 3. Decisions and why
- Bugs 1+2 are one defect: `FillEnclosedInk.absorb` (MetalFillEngine.swift, the bucket's CPU walk after the
  mend) classed *any* pixel differing from the tapped colour as ink — other fills included. Its run rule then
  painted a neighbouring fill's acute tip whenever this fill lay within Mend Reach on both sides (the V; the
  blue/grey corners in the owner's bleed photo), and its island rule painted a ringed fill over whole. Fix:
  pass the session's neighbour set (paint already on the cel) and give it `Kind.taken` — never added, ends a
  run as not-region, makes a touching ink piece not enclosed. The GPU `mendGap` seam rule already obeyed the
  neighbour set, so the ink between two fills is still mended by it, under the line only.
- Owner's Test1: target Layer 3 (vector), references Layer 3|4 (recordings) — fills on the target cel, so the
  neighbour set covers them. A fill on a *different* referenced layer is still "ink" to the mend (not fixed;
  no evidence the owner works that way).
- `FillUITests.Screen` now reads through `ScreenshotPixels` (landscape captures are stored portrait; the old
  raw read was transposed in landscape).

## 4. Dead ends
- V UI test with fixed rays per arm: geometry guesses missed; replaced by a row scan between last blue and
  first red.

## 5. Open problems
- **Bug 3 (stair steps):** confirmed by code and by an existing test that *pins* it:
  `FillWindowLogicTests.testAFillPastTheBudgetLandsAtCanvasScaleThroughTheWindow` asserts scale < 0.5.
  `FillWindow.fitting` scales when the window exceeds `MetalFillEngine.workingPixelBudget` (183.7 MB / 39 B ≈
  4.7 M px on iPad 9, ≈ 2,170²). The bench below works at scale 0.44. Fix needs full-resolution tiles: the
  flood, gap-closing basins and mend are global over the window, so a tiled design must carry connectivity
  across tiles (e.g. coarse pass for topology, then full-res strips seeded from the coarse region's interior
  with the strip flood confined to a dilated coarse domain). Not started.
- **Tap-to-fill is slow on big regions, before and after this change (MEASURED, sim Debug, own iPad 9 sim,
  CPU 93–94 % idle):** `testTapToFillBesideAnotherFillOnA5000CanvasIsPrinted`, 2,500×4,900 region at the
  iPad 9 budget, 4 samples each: fix 4.96 / 13.43 / 4.77 / 13.47 s; main's behaviour (mutation)
  4.84 / 13.47 / 13.39 / 13.45 s. No regression from this change, but not "near instant". Bimodal: the ~13 s
  samples end at window scale 0.44 (window grown to the whole canvas — probably the rough-ink frame leaks
  through a dab gap at Gap Closing 0 default? unverified); the ~5 s ones print scale 0 (session gone after
  settle). Investigate the window-growth re-runs first (each growth rebuilds the session and re-runs the fill).
- First manager test in a fresh test process can find the fill not landed after `settle(0.5)` (cold
  pipelines): `testALineInsideTheFrame…` crashed this way when run first; `fillLayerPixels` now fails
  instead of crashing.

- Fill UI classes alone on an iPad 9 sim: 16/18 pass. `FillContainmentUITests.testBucketKeepsASelection…`
  ("preview paints inside the ants") and `FillLiveAdjustUITests.testAdjustingThreshold…` ("fill must stay inside
  the square") fail alone **and fail identically with this branch's engine fix reverted** — not this change;
  not checked on a main build. Fast tier Debug 5809/5809 (5805 passed, 4 skipped).

## 6. Gotchas
- `FillEnclosedInk` runs only on the bucket path with Mend Gaps on; the lasso never calls it.
- Run a bench with `TEST_RUNNER_PAINTAPP_FILLBENCH=4` (TEST_RUNNER_ prefix reaches the runner).

## 7. Next step
Bug 3: design full-res tiled fill (keep `MetalFillSession` as the per-tile engine); flip
`testAFillPastTheBudgetLandsAtCanvasScaleThroughTheWindow` to assert scale 1 tiles and exact edges.
