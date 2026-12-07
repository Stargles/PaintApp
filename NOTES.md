# NOTES — tmp/dec7-movelift (worker hand-off; delete before merge)

## 1. Goal and done-bar
BUGS.md "Raster Move's lift and set-down, and the vector commit's re-map, run on main": each moved onto the scheduler
(R1 `LatestWins` lanes), main swaps pointers (LIQUIFY.md §8.3 pattern); LASSO_MOVE.md §5's 33 rulings kept. Gate: Debug
build under main's `tools/buildlock.sh`; ONE simlock run of the 21 classes in `classes.txt` + `MoveSetDownUITests`,
executed reconciled to static; mutations; seam + dup-id checks. Then BUGS/LASSO_MOVE as built, delete sim 285EAA9D…,
evidence and this file, commit, rebase, dup-id. Do NOT merge.

## 2. State
Branch rebased onto origin/main 83f96f04 (L7 in). Commits b6f6a2c0 (fixes) and a6809e7d (hook removed, docs).
Evidence `~/PaintWork/dec7-movelift-evidence/` (build4.log green Debug; run2.log/run2.xcresult = the class run).
Static count 551 (548 − 2 deleted Liquify refusal tests + 1 MoveLane test + 3 from L7 + 1 UI). a6809e7d (removing
`-uiTestHoldMoveLift`) is after build4 — rebuild before mutations.

## 3. Decisions (and why)
- `commitEditsInFlight` passes once a set-down is on its lane (it returned false on the press that started it, so the
  first brush/eyedropper tap with a Move box up was dropped — the UI test taps the brush exactly so).
- `deleteLayer` of the layer a piece is going down on: refused out loud (`drawingSourceUnavailable`), not passed.
- L7 lets every stroke start behind a lift (`prepareCanvasEdit(strokeBehindLift: true)` for all tools): a vector-layer
  stroke during a Move set-down writes now, its undo step queued by `landAfterMoveSetDown` (StrokeCanvasView, two sites).
- Three LiquifyRasterLogicTests memory-refusal tests deleted (set-down is an R1 answer, never refused); the valid-
  transparency half kept as `testAValidTransparentLandingOwnsAnAllocatedContext`.
- D1–D3 (lift/set-down/puppet commit design): LASSO_MOVE.md §4 rule 12.

## 4. Dead ends
None.

## 5. Open problems
- INFERRED, untested: edits guarded only by `commitAllInteractiveState` that record history without `beginCanvasEdit`
  could record before a pending set-down's step (same exposure as a Liquify lift on main).
- A vector stroke behind a set-down has no test of its own (view-level path).

## 6. Gotchas
- Static count: grep `func test` per file, not a class regex — several files hold helper classes.
- Build from this worktree; sandbox off for xcodebuild.

## 7. Next step
Read run2 counts (`xcrun xcresulttool get test-results summary --path ~/PaintWork/dec7-movelift-evidence/run2.xcresult`);
fix reds; then mutations (lift sync; set-down inline; `moveSetDown != nil` arm in prepareCanvasEdit; undoNow without
takeBackMoveSetDown; `marksPrecision` dropped; commitEditsInFlight's set-down pass; deleteLayer's raise).
