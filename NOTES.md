# NOTES — S4 memory manager, second worker (tmp/nov27-s4)

Goal: finish S4 (SCHEDULER_DESIGN §6). Owner condition: the 0.48 budget fraction stays as it is.
Worktree ~/PaintWork/PaintApp-nov27-s4, sim E1DB1A4B-4CB2-4E7F-A97D-31A7F552D223 (delete it at the end),
evidence ~/PaintWork/nov27-s4-evidence/ (pc-s4d = first GREEN playcheck, fast-debug2 = green Debug tier).
Commits: a63e9882 and ebb6123c (first worker), 67ced122 (this worker: the fixes below).

## Why the bake starved (MEASURED, pc-s4c with grants named by site)
With the bake idle, held = 619 MiB: 5 layer pictures 476, plus half-size pictures (PixelOps:621 47,
VectorLayer:7524 23, a decoded frame FrameBakeStore:509 23, onion 2x23). The bake's waitForRoom asks for 190
(2 frames at 5000²). A free-only reserve of 95 left R3 888-619-95 = 174 < 190, so the scene never baked.
**Fix (design semantics, not a constant):** the reserve is room an answer can *reach*. R2/R3 are held back only
by `max(0, reserve - reachable)`, where reachable = entries that are not `.now` and not `.never`
(`freeLocked`). R3's ceiling is then 888-619+23-95 = 197 >= 190. A request past that bound is refused
before anything is evicted (`withinTheReserveLocked`). 1.5 pictures (143) still cannot fit until S6's bands.

## Other fixes (real bugs)
- Admissions evict whole or nothing (`wholeOrNothing`): a doomed request no longer costs anything.
- `trim`: only the OS `.warning` reaches undo steps. A refusal or background keeps them (workRefused's own
  contract). A 2^31-px fill render was costing an undo step with 12 KiB of 888 MiB held. `.soon` is trimmed.
- `settle()` loops: evicting an uncharged picture a job still holds frees nothing on one pass.
- `CanvasManager.init(historyBudget:)` is a test seam for the mend `exceedsBudget` test.

## The 10 Debug reds: stale tests or code bugs
Stale tests: UndoStepsLetGo (callback count), OnlyAnAnswer (arithmetic), ReserveAndFloors (grant not held),
WhatTheBudgetHolds (other managers' steps in the operand), EveryCache (undo answers through the budget),
mend exceedsBudget (total=1 starves the renders). Code bugs: the 3 fill reds (trim and eviction on refusal),
VectorDuplicate and LassoMove 2 != 1 (single-pass settle).

## Results
- Debug fast tier 67ced122: 5795 run, 5791 passed, 0 failed, 4 skipped. That matches the static count of
  5795 `func test`.
- playcheck pc-s4d: GREEN. App peak 1,021 MiB (zoom). Undo-phase peak 982 (before it, 966). Scene baked.
  Footprint peak minus held: entry 958/882, undos 982/886, zoom 1013/871. Widest gap 175 at entry, 188 at
  erase, 272 at undos (base: 136/179/238).
- OPEN: r1late (late answers, mostly layer_picture renders) is 134 by the end of pc-s4d; base eb58e751 was 32
  (quick steps 71 vs 19). Refusals 163 and evictions 431. Likely more layer-picture re-renders now that R2/R3
  get room. Not diagnosed.

## Not done (coordinator stopped at the context limit)
Release fast tier; playcheck x2 more; UI classes alone (RapidUndoSurface, OnionSkin*, ZoomEdges, PlaycheckGate);
driving the app; removing `-uiTestAllocationLedger` from PlaycheckGateUITests; SCHEDULER_DESIGN "S4 as built";
TODO 5/6/9; the r1late regression; deleting NOTES.md; rebasing; deleting the simulator. The grantsBy census field
and the census republishing once a second when the budget changes are diagnostics worth keeping.
