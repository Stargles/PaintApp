# NOTES — TODO 192 wins 1–2 + yield change (worker hand-off; delete before merge)

## 1. Goal and done-bar
Orchestrator, Dec 7: the bake yields to an answer at least as often as base whatever the strip height, keeping the
composite-count win; logic test pins it; Debug gate; ONE Release HideScene pair (base, branch, base, branch) with idle
and swap; bar = wrong 0 and branch hide-layer / effect-off no slower than base within noise. Then §39.5 + TODO 192,
rebase, dup-id `[]`, report. Do not merge. Content dedup on disk stays unbuilt.

## 2. State
- Branch `tmp/dec6-bakewins` (see `git log origin/main..HEAD`): win 1, win 2, test/bench fixes, the yield change
  (`858345b9`), §39.5/TODO 192 as measured. Base worktree `~/PaintWork/PaintApp-dec6-bakewins-base` detached at
  `0644f9b3` with **Release (`build/DerivedData`) and Debug (`build/DerivedData-debug`) builds** — kept on purpose
  (35–42 min each to rebuild). Branch has both builds too (Release predates nothing since `858345b9`; docs only after).
- Simulator `dec6-bakewins` UDID in `~/PaintWork/dec6-bakewins-evidence/udid` — kept for the next run. Evidence folder
  holds `hide-{base,branch}-{a,b}.log` (Release pair), `hide-debug*.log` (Debug runs), `samples/` (stalled-app samples),
  `hide-pair.sh`, `logic-debug.sh`, `logic-debug-base.sh`. Delete all three when the item closes.
- Debug gate 15 classes: 418/418 (static 418). Mutation (no chunk park) → yield test red (4 vs 1).
- **Release HideScene pair fails the bar** (never-shown edits: base 0 and 1 + one wrong; branch 8 and 5).

## 3. Decisions and why
- Park between chunks, not shorter strips (shorter strips re-buy the per-chunk fixed price win 1 removed).
- Stopped instead of fixing: no run on this Mac separates branch from base (see §5), and AGENTS.md "no fix without
  the failure" — an inferred cause is not a licence to add code.

## 4. Dead ends
- Hypothesis "the parked bake holds what the answer needs" — refuted by `sample`: the bake is never parked in the
  stall; it walks heavy layers into strips; no answer job is on any thread.

## 5. Live hypotheses / open problems
- Debug HideScene never-shown counts: base 4 (29 % idle), branch+park 4 (17 %), branch without park 8 (12 %) →
  Debug fails on base too; the park does not make it worse. Release round 1 (no park, older main): branch clean.
  Release round 2 (park, main `0644f9b3`): branch 8 and 5 vs base 0 and 1 at similar load. Unattributed.
- Lead: win 1 sizes strips to all of `roomForLaterWork`; a strip whose layer memo does not fit walks the layer into
  every strip (§39.1 item 6) — the samples show exactly that walk; if the bigger strip budget evicts or blocks the
  memos the old small budget let stand, every tall strip re-walks 2.5 s layers and the frame lands late.
  Test: count `WalkProbe` walks per baked frame in a HideScene-like logic fixture, base budget vs win 1 budget.

## 6. Gotchas
- Release builds 35–65 min, Debug full 42 min on this Mac today; buildlock gives Release and Debug separate slots.
- `wait $P` after a deadline loop defeats the 45-min cap — exit instead.
- HideScene in Debug is not a discriminator here (base fails too).

## 7. Next step
Decide with the orchestrator: (a) base vs branch HideScene on the iPad (`tools/ab-ipad`, docs/DEVICE.md), or (b) the
walk-count logic test in §5 first: `tools/simlock.sh ~/PaintWork/dec6-bakewins-evidence/logic-debug.sh <label> <Class>`.
