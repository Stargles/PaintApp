# NOTES — tmp/dec6-pair (TODO 190: reinstate the live pair for uncaught edits) — successor

## 1. Goal and done-bar
Correctness gate (load-independent): Debug build + one simlock run of 7 classes (SandwichLiveHostsLogic, OnionSkinLogic,
EffectSwitchSettle, GuideOverStroke, GuideUnderLassoMove, LayerPanelControls, HideScene; static 109 tests), HideScene
`wrong 0` on every edit. Timing: one interleaved Release pair of HideScene (branch, main, branch, main) under load,
labelled MEASURED-under-load; merge verdict = `wrong 0` on branch and branch no slower than main within noise. iPad
timings pending. `.soon` written up in PERFORMANCE §40 (done). Playcheck only if the Mac can take it. Update TODO 190,
BUGS (delete "Two live pairs…"), delete NOTES, commit, rebase. Do NOT merge.

## 2. State
- Rebased on origin/main 0644f9b3; dup-id `[]`, seam clean. `.soon` §40 committed; -soon worktree removed.
- `~/PaintWork/PaintApp-dec6-pair-main` moved to detached 0644f9b3 (was 0f2b366f, which lacked 46 app files of main).
- Running: `s2/gate.sh` (Debug build → class run, logs `~/PaintWork/dec6-pair-evidence/s2/`), `s2/relbuild.sh` main.
- Simulator "dec6-pair" A1FD5C3C-97F3-4ACE-941E-8646596D8C8A booted (mine; delete at end).

## 3. Decisions and why
- Main measured at the branch's base (0644f9b3), not the old 0f2b366f: a fair pair needs the same base.

## 4. Dead ends
- Predecessor's timings were all under heavy swap; main ×2 failed environmentally. Not re-litigated.

## 5. Live hypotheses / open problems
- `.soon` starves the bake: refusals 240/253 vs 15/26 (§40). Owner's call.

## 6. Gotchas
- `budget:` field = held,grants,now,soon,unlikely,refusals,peak,reserve,evictions (MemoryBudget.censusField).
- Mac is not quiet (owner using it): never wait for quiet; 45-min max wait per step.

## 7. Next step
After gate.sh: read `s2/gate.summary` (expect 109). Then `s2/relbuild.sh ~/PaintWork/PaintApp-dec6-pair branch`, then
the pair (`s2/pair.sh`), then TODO/BUGS, delete NOTES, sim, -main tree, evidence.
