# NOTES — tmp/dec7-movelift (worker hand-off; delete before merge)

## 1. Goal and done-bar
BUGS.md "Raster Move's lift and set-down, and the vector commit's re-map, run on main": each moved onto the scheduler
(R1 `LatestWins` lanes), main swaps pointers (LIQUIFY.md §8.3 pattern); LASSO_MOVE.md §5's 33 rulings kept. Gate: Debug
build under main's `tools/buildlock.sh`; ONE simlock run of the 21 classes in `classes.txt` + `MoveSetDownUITests`,
executed reconciled to static; mutations; seam + dup-id checks. Then BUGS/LASSO_MOVE as built, delete sim 285EAA9D…,
evidence and this file, commit, rebase, dup-id. Do NOT merge.

## 2. State
Branch rebased onto origin/main 83f96f04 (L7 in); tip edeac8c9 + this NOTES commit. All committed; nothing running.
Simulator `dec7-movelift` 285EAA9D-9E2C-4705-B37F-470B2A747D2B. Evidence `~/PaintWork/dec7-movelift-evidence/`
(classes.txt; run2 = 21 classes + UI on b6f6a2c0: 551 executed = 551 static, 549 passed, 2 red — both fixed since).
Since run2: MoveLaneLogicTests + CanvasTouchOwnerLogicTests green (run8, 38/38 non-UI); MoveSetDownUITests green alone
(run11, edeac8c9). Static count now 551 (no tests added since run2; assertions added inside existing ones).
LASSO_MOVE §4 rule 12 updated as built. BUGS.md entry already narrowed (Duplicate's lift, `landPuppetNow`). Dup-id clean.

## 3. Decisions (and why)
- `commitEditsInFlight` passes once a set-down is on its lane (it returned false on the press that started it, so the
  first brush/eyedropper tap with a Move box up was dropped).
- During the set-down: `deleteLayer` of its layer and `planResize` are refused out loud (`drawingSourceUnavailable`)
  — both are guarded only by commitAll/commitEditsInFlight, which a tool switch must pass.
- `CanvasTouchInputs.hasFloatingPiece` reads `floatingPieceHoldsTheCanvas` (piece up AND no set-down): the inert box
  captured every canvas touch, so the admitted stroke never reached the layer.
- The source host hides only `strokeView.baseIsHidden` (the cel's own picture) during the set-down, not the whole
  stroke view: else a stroke on the moving layer was invisible until landing.
- L7 admits every stroke behind a lift: a vector-layer stroke during a Move set-down writes now, its undo step queued
  by `landAfterMoveSetDown` (StrokeCanvasView, two sites). Untested at view level.
- Three LiquifyRasterLogicTests memory-refusal tests deleted (set-down is an R1 answer, never refused); the valid-
  transparency half kept as `testAValidTransparentLandingOwnsAnAllocatedContext`.
- `-uiTestHoldMoveLift` removed (no test used it).
- MoveSetDownUITests: raster box is not in `movebox:` (object box only) → drags by the line's paper position; ink =
  neutral grey only (blue grips are not ink); all probes in the paper's upper half (Move bar + timeline cover the
  rest on the iPad 9 sim); landing band 3 dense patches (5-row patch spacing missed a 22 px line); after landing
  compares ink per region (ants vanish at landing, so per-row picture compare is wrong there).

## 4. Dead ends
Reading the box from `movebox:` for a raster piece (always none). Per-row picture compare across the landing (ants).

## 5. Open problems
- INFERRED, untested: other edits guarded only by `commitAllInteractiveState` that record history without
  `beginCanvasEdit` (e.g. placeImportedSound, AnimationGroupMembership) could record before a pending set-down's step —
  same exposure a Liquify lift has on main. Worth a BUGS line if confirmed.
- The Move bar and Move highlight stay up during the set-down (~100 ms at 5000²) — cosmetic.

## 6. Gotchas
- Static count: grep `func test` per file, not a class regex — several files hold helper classes.
- simlock slots are often busy (other sessions); a run can queue 5+ min. Build from this worktree; sandbox off.
- The UI recording stops ~32 s in; attach screenshots for later steps.

## 7. Next step
1. One simlock run of the 21 classes (classes.txt) + MoveSetDownUITests on the current tip (product changed since
   run2: CanvasView touch input, baseIsHidden, planResize); reconcile 551. 2. Mutations (commit first): lift sync in
   beginMove; set-down inline; `moveSetDown != nil` arm in prepareCanvasEdit; undoNow without takeBackMoveSetDown;
   `marksPrecision` dropped; commitEditsInFlight's set-down pass; deleteLayer/planResize raises;
   floatingPieceHoldsTheCanvas → floatingPiece != nil (MoveLane red); baseIsHidden not set (UI red). 3. Seam check,
   dup-id. 4. Delete sim, evidence, NOTES.md; commit; rebase; dup-id. Do NOT merge.
