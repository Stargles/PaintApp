# NOTES — S4 memory manager (tmp/nov27-s4)

Goal: SCHEDULER_DESIGN §6 S4 + TODO 9(g) (the brief says 9(f); the uncounted-memory ask is (g)): find what the
app holds above MemoryBudget.heldBytes, count it or bound it at source (no re-ruling 0.48); UndoHistory's
192 MiB cap becomes budget entries.

State: worktree ~/PaintWork/PaintApp-nov27-s4, base eb58e751, S4 commit a63e9882 (builds; tests NOT yet run).
Sim nov27-s4 E1DB1A4B-4CB2-4E7F-A97D-31A7F552D223 (delete at the end). Evidence ~/PaintWork/nov27-s4-evidence/.
Playcheck on a63e9882 → evidence pc-s4a/, summary pc-s4a.out.

## Measured (iPad 9 sim, base eb58e751)
- FootprintGapSampler (Debug, census-armed; `gap:` on canvas.host, printed per playcheck phase):
  footprint and heldBytesUnlocked read at ONE instant every 1 ms. Widest gap 136 MiB (entry→erases), 179–199
  (fill), 243–255 (undos), 238–250 (zoom). Kernel peak 998–1055; held at sampled peak 858–887.
- `footprint` by region at 962 MB: MALLOC_LARGE 858; ~104 MB is the process itself (MALLOC_SMALL 36, dyld 21,
  __DATA 12, CoreAnimation 11 …). IOSurface reads 0 on the SIMULATOR (on the device the window surfaces count).
- LargeAllocationLedger (Debug, `-uiTestAllocationLedger`, malloc_logger hook; writes tmp/gap-ledger.txt in the
  app container): at a 250 MiB gap, live ≥1 MiB = 916: budget-charged LayerPicture 476 + bake decode 95 +
  drawImage ~190 ≈ held 762. UNCOUNTED: 152 MiB in 7 × 22,992,680 B, calloc'd by CoreGraphics
  `create_image_data_handle` under `BakedFrameWindow.draw` (UIImage.draw) from `CanvasPictureView.mint`.
- Cause, reproduced in a sim command-line binary (scratchpad cgexp/exp4.swift): CG's `.medium` filter, shrinking
  by less than half (0.9), copies the source region (~28 MiB for 2500²) for the draw's duration; `.low` copies
  nothing; 0.43 → 8 MiB. Seven window draws run side by side on CanvasPictureView's concurrent queue.
  So the "~300" premise: at one instant the gap is ≤ ~255, of which ~100 is the process and ~150 CG scratch.

## Built (a63e9882)
- MemoryBudget: Priority → `NextUse` (.unlikely/.soon(rank)/.now) + `ComesBack` (.rebuild(ms)/.disk(ms)/.never);
  one order: nextUse, cost/MiB, LRU. R2/R3 take only .unlikely & not .never, honour floors, not the reserve.
  `reserveForAnswers(pictureBytes:)` (1.5 pictures ≤ total/5) + ring floor set from CanvasManager.canvasSize didSet.
  `admitFromFree` (no eviction). `trim(for: level)`: warning halves everything not on screen (undo last),
  background keeps .never. `heldBytesUnlocked` (Atomic mirror). `waitForRoom` kept for the bake worker only
  (S6 deletes it), now woken by returns, 1 s cap per wait.
- Lane deleted → `JobClass.current` (job's class, else `JobClass.$outsideAJob` task-local, else .answer).
- UndoHistory: steps are entries "UndoHistory" (.never; newest undo step .now); eviction drops that step and
  older (sync on main); `onStacksChanged` refreshes canUndo; cap, pressuredMaxCostBytes, trimUnderMemoryPressure,
  minimumKeptUndoSteps deleted; `UndoBudget` → `UndoCost` (pricing only); `largestStepBytes` = budget total.
- BakedFrameWindow.draw: when shrinking, asks `shrinkFilter(scratchBytes:)` (admitFromFree of the visible source
  region ×2 with a clip); refused → `.low`. Tests: MemoryBudgetLogicTests new S4 section.

## pc-s4a (a63e9882): RED — "PREMISE: all 6 frames baked" timed out. At entry held 596 (5 layers 476 + ~120),
reserve 143 (1.5 pictures): R3 free = 888−143−596 = 149 < the bake's waitForRoom(2×95=190) → never bakes.
Gap at entry fell to 59 MiB (was 136 on base) — the shrink copies are counted/avoided as intended.
Fix applied after (commit below): reserve = 1 picture (95) → R3 free ≈ 197. Marginal; if still RED, options:
reserve only against R2/R3 *grants* not the bake's wait, or wait for S6 bands (96 MiB). Re-measure.

## Next
1. Re-run playcheck; record gap per phase, app peak, undo-phase peak, held vs footprint.
2. Remove `-uiTestAllocationLedger` from PlaycheckGateUITests launch (diagnostic only); keep `gap=` print.
3. Fast tier Debug + Release (CLAUDE.md command, own sim), reconcile counts; fix tests broken by the API change
   (VectorDuplicate/LassoMove/MoveToNewLayer/FillObject/RasterResidency were ported blind).
4. Playcheck GREEN ×3; UI classes alone (RapidUndoSurfaceUITests, OnionSkin*, ZoomEdgesUITests, PlaycheckGate).
5. Drive the app; docs: SCHEDULER_DESIGN "S4 as built", TODO 5/6/9, MemoryBudget doc; delete NOTES.md; rebase.
Not built (say so): PictureStore spill, predictive loading, LayerSwitchUITests, makeRoom→grants, R0 surfaces
charged (WindowSurfaceView.residentBytes — device-only memory), ring's flat sixth kept.
