# NOTES — tmp/dec6-pair (TODO 190: the live pair for an edit the bake has not caught up with)

## 1. Goal and done-bar
Merge verdict (orchestrator's brief): `wrong 0` on every HideScene edit on the branch, the branch no slower than main
within the pair's noise, the gate classes green, playcheck green. Fix the open red below first. Do NOT merge (the
orchestrator merges). At the end: delete NOTES.md, delete the evidence folder, and update TODO 190, BUGS and PERFORMANCE §40.

## 2. State
- Branch `tmp/dec6-pair` rebased on origin/main 0644f9b3; dup-id `[]`, seam clean. Commits: 447ab60d (onion), 67df7db8
  (blend/clip active layer), c225bd39 (gate + assertions), docs (PERFORMANCE §40 pair + `.soon`, BUGS, TODO 190).
- Gate (Debug, `s2/gate.log`): 7 classes, 109 run = 109 static; 106 passed, 1 skipped (opt-in), 2 failed —
  EffectSwitchSettle (5 s canvas bound at ~0–11 % idle) and LayerPanelControls view rename. Both passed alone in
  Release on the branch (`s2/hide-es-b.log`, `hide-lp-b.log`), so they are environmental. HideScene `wrong 0` on all edits.
- Pair (Release, `s2/hide-{b1,m1,b2,m2}.log`, idle in `s2/pair.idle`): `wrong 0` everywhere. The branch shows edits
  sooner than main. **b2 FAILED** HideScene's ≤ 4 walk bound on effect-off (3 pairs, 6 walks).
- Nothing running. Simulator, -main and -soon worktrees deleted. Evidence: `~/PaintWork/dec6-pair-evidence/`.

## 3. Decisions and why
- Main measured at the branch's own base (0644f9b3): a fair pair.
- Did not weaken the walk bound and did not move the window's baseline: no proof the extra pairs are only the harness's
  doing ("no fix without the failure").

## 4. Dead ends
- Selection-pair hypothesis (the timed window starts before `blend()` taps the graded row) is unproven: blend-multiply
  makes the same taps and always asks one pair.

## 5. Live hypotheses / open problems
- Effect-off moves the `SandwichKey` more than once after the first pair is minted. Candidates (INFERRED): the effect's
  mask resolved off main, the effect bar closing, the graded layer's content version. The later pairs re-walk memos
  evicted after the first pair's pins released. `pairStale 0,0`: none of them was cancelled.
- `.soon` is the owner's open question (PERFORMANCE §40, options a–d); it does not ship.

## 6. Gotchas
- `budget:` = held,grants,now,soon,unlikely,refusals,peak,reserve,evictions. `walks:` = all,pairStarted,pairCompleted,bake.
- The Mac is shared: never wait for quiet; label figures MEASURED-under-load.

## 7. Next step
Trace effect-off's key changes: a temporary print of `makeSandwichKey`'s diff on each pass that requests a rebuild.
Repeat HideScene Release until 3 pairs show. Fix at the cause, with a failing-first logic test. Then rerun the gate
classes, one interleaved pair, and playcheck (`tools/playcheck.sh <own sim> -configuration Release`).
