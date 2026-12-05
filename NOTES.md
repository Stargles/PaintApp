# NOTES — tmp/dec5-landing (worker hand-off; temporary, delete before merge)

## 1. Goal and done-bar
Make the stroke landing invisible (`UnlandedInkUITests.testBothStrokesSurviveTheRenderLanding`, every scale) with
one resampler for both paths, keeping SCHEDULER.md, RENDER.md §2.12 and the budget. Built and green, **not
mergeable**: it adds main-thread and redraw costs. Orchestrator's bar:
- (a) The live level costs a touch-move a bounded amount, whatever the stroke size: incremental from the dirty
  rect, or made off main.
- (b) Cache the filtered picture so an unchanged redraw costs no more than before. Never key on buffer size
  alone (RENDER.md §3.8's trap).
- (c) Say whether `BakedFrameWindow.draw` runs on main; fix it if it does.
- (d) InkContinuity class 3× on origin/main and 3× on the branch, interleaved: fix it, or file it in BUGS.md.
- Then: fast tier Release 0 failed, the six UI classes, playcheck Release GREEN. §5's follow-ups → BUGS.md.

## 2. State
- On origin/main 154ffc3b: b4c0cb2b (fix), 2d4198e8 (NEON, byte order, crops), dffcd04e (calloc), this file.
  Worktree `~/PaintWork/PaintApp-dec5-landing`; nothing running.
- My simulator is deleted: make your own (TESTING.md).
- Evidence `~/PaintWork/dec5-landing-evidence/`: `crops/`, `run.sh <name> [-c Release] <selectors>` (simlock;
  set UDID in it), `run-iter.sh` (`EXTRA="-test-iterations 3"`), logs (red1, green1, mutA/B, ui6*, base5,
  fastR2, playcheck).
- MEASURED Dec 5: landing 0/255 (was 20; bound 8→2); fast tier Release 5,942 run, 0 failed; playcheck GREEN
  pre-rebase (app 1,141, backboardd 334 MiB peak); six classes 27/28.

## 3. Decisions and why
- **Rule** (`Engine/CanvasFilter.swift`): k = floor(log2 r). Box cut on the canvas's 2^k grid, never the picture's
  corner, then a centre bilinear with `lround(frac*256)` weights. Both are linear, so window == canvas exactly
  (`CanvasFilterLogicTests` pins it).
- **Ink** (`Views/Canvas/CanvasInk.swift`): a `.linear` layer with level-k contents. CA vs the C bilinear: ≤1/255.
- **Pictures:** `Engine/CanvasFilterKernels.c` (NEON plus a scalar definition), strips ≤ 1<<20 source px. The
  budget is asked via `admitFromFree` (8 MiB); a refusal gets 1<<17-px strips.
- **Bake half level** (`BakeFile.halfTile` → `canvas_filter_halve`) replaces vImage Lanczos, so half = level 1.
- **Pixels keep the picture's byte order** (`workingFormat`): a conversion each way was a third of a draw.
- **Trilinear stays** for transformed pieces (floatView, transformedGroup, FloatingPieceOverlayView, sandwich).
- `CanvasInk` isn't `@MainActor` (the test target compiles `UnlandedInk` nonisolated); kernels are -O3 in
  Debug too (Swift at -Onone: 800–900 ms a window).

## 4. Dead ends
- **CG `.low` / vImage affine:** both round positions to quarter pixels, 30/255 off CA. `.medium` isn't stable
  under shifting: window vs whole canvas differs by up to 97.
- **Matching trilinear:** CA's mip blend can't be reproduced on the CPU. Untested: `minificationFilterBias`
  pinning LOD to k (unknowns: mip alignment, odd sizes, linear-light averaging).
- **First cut too slow** (26–57 ms a window): owner scene saw 0–5/6 strokes, playback one frame. Fixed:
  refused 16K-px strips (~800 a window), a whole-image draw per strip (now `cropping`), Debug
  `initialize(repeating:)` byte loop (now calloc).
- **"Probe reads at half resolution":** false. Scale 1 and screen scale both read 137.

## 5. Open problems
- **(a)** `CanvasInk.show` → `CanvasFilter.level(_:of:at:)` copies and halves the whole scratch window on main
  every touch-move at k≥1. Callers: `StrokeCanvasView.showOverlays`, `UnlandedInk.Picture.makeCanvasView`,
  `CanvasView.updateTimingInk`. Mac, best of 5: 0.08 ms (120×1600), 0.77 (1500²), 9.4 (5000²); iPad INFERRED
  2–3×.
- **(b)** `BakedFrameWindow.draw` → `CanvasFilter.resample` redoes everything per draw. Full 2160×1620 window,
  Mac arm64:

  | Picture | CanvasFilter | `.medium` first | `.medium` cached |
  |---|---|---|---|
  | 2500² k0 | 10–12 ms | 14.5 ms | 1.5 ms |
  | 5000² k1 | 18–20 ms | 25 ms | 1.4 ms |

  Stages: copy 1–4, box 3.9, bilinear 5.5, strip draw ~5. A cached 5000² k1 level is 25 MB, so it needs a
  grant. Key on picture identity plus revision (`LayerPicture` repairs in place).
- **(c)** Callers `CanvasView.mintBakedFrame` and `CanvasPictureView.mint` run inside `WindowSurfaceView.Frame`
  draw closures. INFERRED off main (`mainAsks:none` in every label). Confirm.
- **(d)** In class runs, `…AtTheIPadsPace` fails in setup at `PaintUITestCase.swift:167` (blend menu item never
  appears, before any stroke): 2 of 3 on the branch, 3/3 alone, 1/1 on base.
- **For BUGS.md:** edit/stream windows (`WindowSurfaceView.inkLevel`, `FrozenWindow`) and `ShapeOverlayView`
  stay trilinear at k≥1; the odd-size half bake isn't exactly 0.5.

## 6. Gotchas
- The test target lists app files by hand: a file used by `UnlandedInk`/`BakedFrameWindow` goes into its
  Sources too. Then run the duplicate-id check.
- `SWIFT_OBJC_BRIDGING_HEADER` = `PaintSoftware/PaintSoftware-Bridging-Header.h` in all 4 configs.
- `-DCANVAS_FILTER_SCALAR` builds the scalar path: compare NEON against it bit for bit (40 random cases matched).
- Mac harness: `clang -O3 -c` the kernels, `swiftc -O -import-objc-header` the header + CanvasFilter.swift +
  main.swift (that name) + the .o. zsh won't split `$EXTRA`: use `${=EXTRA}`.

## 7. Next step
(c) first: it is cheap and shapes (b). Find `WindowSurfaceView.Frame`'s draw queue and confirm it is off main.
Then (a): keep the level in `StrokeScratch` and re-box only the dirty rect's 2^k-aligned cells per touch-move.
