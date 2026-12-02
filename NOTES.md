# NOTES — TODO 13, last red: `undoHistoryTrimmed` in the playcheck

## 1. Goal and done-bar
Brief (Dec 2, second worker): undo steps are NEVER dropped for memory (owner rulings 9(h)(3), 13): ~5 per stack in
memory, the rest spilled to disk; only the disk cap (min(4 GiB, free/10, free−2 GiB)) drops the oldest; no notice.
An R1 shortfall spills undo/other spillables before an overdraft. Delete `undoHistoryTrimmed` whole if nothing raises it.
Done-bar: logic tests mutation-tested (commit first, mutate second); fast tier Debug AND Release green on own sim
under tools/simlock.sh, counts reconciled vs static `func test`; LongEditSessionMemoryUITests (both) green by
-only-testing; tools/playcheck.sh GREEN on own iPad 9 sim; check-ui-identifiers/helpers clean; pbxproj dup-id [].
Do NOT merge or install. Delete own sims.

## 2. State
Branch tmp/dec2-mem, worktree ~/PaintWork/PaintApp-dec2-mem. Earlier work (refusals removed, overdraft, notices
record flights) committed — `git log origin/main..HEAD`.
Fast tier at 23dda577 (before this pass): Debug 5809 = 5805 pass + 4 skip, 0 fail (debug-tier-final.log; its sim
deleted). Release 5809 = 5805 + 4 skip at 96b958c2 (fastR2.log). 5809 = the fast-tier files' static count.
Playcheck (previous worker) RED only on `undoHistoryTrimmed=1`; app peak 1121 MiB, backboardd 333.
This pass: fix committed efedaf61 + test fallout 7ac6bb45. Targeted classes (MemoryBudget, UndoSpill, NearlyFull,
VectorDuplicate, LassoMove, MoveToNewLayer) 223 pass (w2-unit2.log). Mutations M1 (`canBeTakenByAnAnswer`=true),
M2 (=`!isNever`), M3 (no onStacksChanged on disk drop) all red, restored (w2-mut1.log, w2-mut2.log).
Own sim: iPad 9th gen `cat ~/PaintWork/dec2-mem-evidence/w2.udid` (delete when done).
PLAYCHECK GREEN (Release, w2-playcheck.log / w2-playcheck/): app peak 1122 MiB (≤1165), backboardd peak 335 (≤450);
no notice. Overdraft count is not printed by the playcheck; budget peak held 1097 MiB vs 888 total (4 undos phase).
LongEditSessionMemoryUITests: 2/2 pass (w2-long.log). Cheap checks clean; pbxproj dup [].
Fast tier Debug at HEAD GREEN: 5810 = 5806 pass + 4 skip, 0 fail (= static 5810). Running: ~/PaintWork/dec2-mem-evidence/w2-chain.sh (Debug fast tier → w2-fastD.log, then Release → w2-fastR.log;
done marker w2-chain.done; xcresult paths in w2-fastD.xcresult / w2-fastR.xcresult).

## 3. Decisions and why
- Root cause: `MemoryBudget.settle()` (after a cache memo is charged) and `trim(for: .warning)` passed
  `takingNever: true`, so an undo step's CHARGE entry (`comesBack: .never`, no spill — what its closures hold,
  < 1 MiB in the whole playcheck: census heldBy never lists UndoHistory) was evicted when the budget was overdrawn;
  `UndoHistory.letGo` dropped it and every older step; `onStepsDropped` raised the notice.
- Fix: delete `takingNever`/`sparingNever` — every path uses one rule: a `.never` entry is taken only if it has a
  spill (undo pictures → written to disk). Undo charges are never victims → `letGo` deleted; `onStepsDropped` and
  `undoHistoryTrimmed` deleted whole. Disk-cap drops still call `onStacksChanged` (canUndo mirror), silently.
- Background trim now also writes undo pictures out (they come back from disk) — one rule, no special case.

## 4. Dead ends
(previous worker's: in git history of this file)

## 5. Live hypotheses / open problems
- Vector undo memory is O(steps × elements): each step keeps whole element lists (576 B/slot; payloads CoW-shared
  with the canvas). The save codec (`VectorCanvasData` + BrushTable remap) cannot carry image/video/stream elements
  in-process (file names, live RasterSource) and would write a cel's whole geometry to free ~576 B × elements. The
  root-cause shape is a diff step (changed elements only), not a spill. NOT built here — report as follow-up.

## 6. Gotchas
- Don't edit/build in this worktree while an xcodebuild of it runs. Weekly usage 97%.

## 7. Next step
Read the fast-tier results
(xcresulttool summary), reconcile vs 5809 (CLAUDE.md command, own sim, under tools/simlock.sh).
Tests that used `evictEverythingAnAnswerMay` to trim history were rewritten (VectorDuplicate, LassoMove — now
`history.removeAll()` before the second nudge —, MoveToNewLayer, MemoryBudget interpolation test).
