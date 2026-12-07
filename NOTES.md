# NOTES — tmp/dec7-pcmem (playcheck red on the app memory gate)

## 1. Goal and done-bar
`tools/playcheck.sh <udid> -configuration Release ONLY_ACTIVE_ARCH=YES` GREEN twice (exit 0, `playcheck: GREEN`) on the
final tip, CPU idle logged at start and end (MEASURED, with idle %); cause fixed within the budget (never a smaller output,
RENDER §2.12); logic tests mutation-checked; Debug gate on touched classes (executed = static, one simlock run);
pbxproj dup-id check, `plutil -lint`, `tools/check-scheduling-seam.py`; BUGS/PERFORMANCE updated. Do NOT merge.

## 2. State
- Worktree `~/PaintWork/PaintApp-dec7-pcmem`, branch `tmp/dec7-pcmem`, rebased on origin/main 8c1921dd.
- Commits: census (gapBy/overdrafts), crop fix (PixelOps), LayerPicture band test (hyp. b), the give-back (MemoryBudget
  `laterWorkMustGiveBack` / `parkedLater`, `Scheduler.parkWhileOutranked -> Bool`, five R3 checkpoints decline on false),
  `MemoryBudgetLogicTests.testLaterWorkParkedHoldingMemoryGivesItBackToAnAnswerWaitingForRoom`.
- Simulator `dec7-pcmem` A8B81073-C25B-4C90-BEF8-7B5D94EF6627 (also used for the Debug gate; never beside playcheck).
- Evidence `~/PaintWork/dec7-pcmem-evidence/`: base1/diag1/fix1-3 (old runs), mut1 (crop mutation red), hb (hyp. b test
  + mutation), gb (give-back test, mutations m1-m3 red), gate2 (Debug gate before the parked-only change: 457/457 run,
  1 red that the change fixed). Helper: scratchpad gate.sh (build under buildlock, test under simlock).

## 3. Decisions and why
- Hyp. (b) REFUTED by test: a band cut by `cropping`, drawn twice and still held, leaves 0 readers; a write gets in.
  fix2's one `LayerPicture:91+95/pastPeak` is an in-place write that timed out under 0 % idle (readers in flight), not a pin.
- Move peak (fix2, 1,266): first crossed at test t≈336.7 s = the Move lift (tap 335.4), with the previous steps' work
  still in flight under 0 % idle. Other runs peak ~906 at the lift. Holders: 6 pictures 572, StripedComposite:206 381,
  VectorLayer:7584 96, FrameBaker:862 95. The bake (R3) composite also allocates at StripedComposite:206.
- Fix chosen: rule 5 — a bake parked at its checkpoint while an answer waits for room gives back its frame (counted as
  a refusal so FrameBaker defers the frame: `refusedPartWay` -> `.deferred`). The answer waits ONLY for parked later
  work (`parkedLater`, freshness 0.1 s): the ruling "a bake still walking is never waited for" stays
  (`testAnAnswerWaitsForAnotherAnswersMemory…` went red when all later work was waited for).
- Pair "admit once" NOT done: the halves never overdrew on `holds`; the first half's `StripedComposite:180 waited`
  already waits holding nothing, so admitting both at once would change nothing measured.
- "Done must take the editor down" (fix3): 2nd eraser editor close at 0-20 % idle; passed 15× in other runs; treat as
  environmental unless it recurs in the greens.

## 4. Dead ends
- budget/peakBy alone do not show the footprint peak's holders — hence `gapBy:`.
- Waiting for all later work's memory: breaks the never-wait-for-a-walking-bake ruling (R1 latency).

## 5. Live hypotheses and open problems
- Two pairs' frames (old landed + new in flight) at the lift are by design (rule 10); not changed.
- Effect-phase MetalCompositor:694/696 overdrafts (noWork, 0-3 MiB): read them on the green runs' effect lines.

## 6. Gotchas
- A Release playcheck build is 25-40 min cold under load; don't edit sources during it. Never run the Debug gate beside it.
- `textureBudgetBytes` = physical/16 capped at 768 MiB (simulator 768, iPad 9 183).

## 7. Next step
Debug gate re-run (17 classes in ~/PaintWork/dec7-pcmem-evidence/gate.classes) on the rebased tip, then playcheck ×2:
`PLAYCHECK_OUT=~/PaintWork/dec7-pcmem-evidence/green1 tools/playcheck.sh A8B81073-C25B-4C90-BEF8-7B5D94EF6627 -configuration Release ONLY_ACTIVE_ARCH=YES`.
