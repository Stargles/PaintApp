# NOTES — TODO 192 wins 1–2, yield follow-up (worker hand-off; delete before merge)

## 1. Goal and done-bar
Orchestrator, Dec 7: make the bake yield to an answer at least as often as base whatever the strip height, keep the
composite-count win; logic test pins the yield bound; Debug gate on touched classes + the test; ONE Release HideScene
pair (base, branch, base, branch) with idle + swap; bar = wrong 0 and branch hide-layer / effect-off no slower than base
within noise. Then §39.5 + TODO 192, rebase, dup-id `[]`, report. Do not merge. Content dedup stays unbuilt.

## 2. State
- Branch `tmp/dec6-bakewins` @ `858345b9` (yield change committed) on origin/main `0644f9b3`. Base worktree
  `~/PaintWork/PaintApp-dec6-bakewins-base` detached at `0644f9b3`, Release built (`build/DerivedData`).
- Simulator `dec6-bakewins` = `~/PaintWork/dec6-bakewins-evidence/udid` (BB3234C2-…). Delete at the end.
- Yield change: `ChunkedCompositor.Run.composite` parks (`Scheduler.parkWhileOutranked`) before every chunk and ink
  pass for `.later`; `Scheduler.checkpointsPassed`; `CompositeProbe.longestLaterRunWithoutCheckpoint()`;
  `BakeStripWalkLogicTests.testABakeYieldsBetweenEveryChunkOfATallStrip`; bench prints both.
- Debug gate (15 classes): **418/418 executed = static 418, all green**. Mutation (no chunk parks) → yield test red (4 vs 1).
- Release HideScene pair (evidence `hide-*-a/b.log`): **FAILS the bar** — branch runs had 8 and 5 edits "never" shown;
  base had 1 (effect-off, fails on both sides) + 1 wrong. In branch-a `r1last` froze from show-layer on: no answer landed.
- Running now: Debug HideScene on the branch with `sample` of the app every 30 s → `evidence/samples/s*.txt`,
  log `evidence/hide-debug.log`.

## 3. Decisions and why
- Checkpoint between chunks, not shorter strips: shorter strips re-buy the per-chunk fixed price win 1 removed.

## 4. Dead ends
- The chunk checkpoint as built (858345b9): answers stall in Release HideScene (above). Must not ship as is.

## 5. Live hypotheses / open problems
- **Refuted: the park is not the stall.** Debug HideScene with the park (16.6 % idle): hide-layer, hide-grade,
  redo-hide, reorder never shown. `sample` every 30 s (13 samples): the bake is never parked — it is walking whole
  heavy layers inside strips (`rasterizeUncached → Frozen.draw`, and `VectorCanvas.rasterize` under `withPeak` on
  `parallelMap` lanes; a nested `concurrentPerform` waits on a dispatch_once lock); no answer job is on any thread;
  main is in `LayerContentsCensus`. **Control without the park (12.2 % idle): worse** — every edit but the undos
  never shown, `r1last` frozen at `frame_read,0,38` from step 2.
- Open: is it wins 1–2 or Debug + load? Running a base Debug HideScene control (`evidence/hide-debug-base.log`).
  Leads if it is the wins: win 1 sizes strips to all of `roomForLaterWork`, so the bake's working set + standing
  memos may leave an answer no room (r1last frozen = no answer lands); strips whose memo does not fit walk the
  layer into every strip (39.1 item 6) — 10 tall strips × a 2.5 s heavy walk.

## 6. Gotchas
- Release builds take 35–65 min on this Mac now (buildlock gives Release and Debug separate slots since 44f4fbd6).
- `wait $P` after a deadline loop defeats the cap — don't.

## 7. Next step
Read `evidence/samples/s*.txt` for threads in `parkWhileOutranked` and the answer job's stack; fix the wait at its
root (or revert the park), Debug gate, then one Release HideScene pair via `tools/simlock.sh bash evidence/hide-pair.sh`.
