# NOTES — S4 memory manager, second worker (tmp/nov27-s4)

Goal: finish S4 (SCHEDULER_DESIGN §6) — playcheck RED (bake starves), 10 Debug fast-tier reds, then the
"Next" list below. Owner condition: 0.48 budget fraction is not loosened.
Worktree ~/PaintWork/PaintApp-nov27-s4, sim E1DB1A4B-4CB2-4E7F-A97D-31A7F552D223 (delete at end),
evidence ~/PaintWork/nov27-s4-evidence/. Predecessor's S4 commits: a63e9882, ebb6123c.

## State (uncommitted on ebb6123c)
- MemoryBudget: per-site grant accounting (`grantsBy:` census field, `file:/line:` defaults on admit,
  admitFromFree, PixelOps.drawImage) + `waitsFailed` count; playcheck phase line prints `grants=`;
  waitForEveryFrameBaked's failure prints budget + grants. MEASUREMENT for the bake starvation.
- MemoryBudget.victimsLocked `wholeOrNothing` for admissions (reserve/fits): a request that cannot be met
  evicts nothing. Real bug: a refused 2^31-px fill render emptied the undo history (3 fill reds).
- CanvasManager.init(historyBudget:) + CanvasFixture.manager(historyBudget:) so the mend exceedsBudget test
  can hold undo small while renders fit.
- Tests updated (stale): MemoryBudgetLogicTests x5, FillObject exceedsBudget test.

## Triage of the 10 reds
- testUndoStepsAreLetGo: stale: onStacksChanged fires once per step let go (3 per settle); now asserts the
  mirror ends on the final count.
- testOnlyAnAnswer: test arithmetic wrong (30 fit by the memo alone) - now 50; asserts no eviction on refusal.
- testTheReserveAndTheFloors: test bug: grant not held, so released at once.
- testWhatTheBudgetHolds: operand included other live managers' newest steps -> delta.
- testEveryCache: stale: undo answers via MemoryBudget now.
- 3 fill reds: real bug (eviction before a doomed refusal) -> wholeOrNothing.
- mend exceedsBudget: stale (total=1 starves renders -> needsMoreMemory is right) -> own history budget.
- VectorDuplicate / LassoMove 2 != 1: UNDIAGNOSED; diagnostic messages added; focus run focus1/.

## Next
1. focus1 result -> fix the two undiagnosed; then playcheck with grants instrumentation (pc-s4c).
2. Bake starvation root cause from grants numbers.
3. Fast tier Debug+Release, playcheck x3, UI classes alone, drive app, docs, delete NOTES, rebase.
