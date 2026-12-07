# NOTES — TODO 192 wins 1–2, after successor 3 (worker hand-off; delete before merge)

## 1. Goal and done-bar
Brief (Dec 7, successor 3): count what each deferral at `MetalCompositor:694` asked; if a fixed point, fix it on main's
code per RENDER §2.12 (a refused plan shrinks or waits, never retries unchanged), red/green logic test; Debug gate
(touched + Metal compositor + bake classes, one simlock run, executed = static); mutations; ONE interleaved Release
HideScene pair branch vs base with idle; bar: never-shown and wrong on branch ≤ base. Fix in separate commits so it
can merge first. Never merge (the orchestrator merges).

## 2. State
- **Fix branch `tmp/dec7-bakeloop`** (base worktree `~/PaintWork/PaintApp-dec6-bakewins-base`) = `b4615dff` +
  `3ce8949a` (fix + HideScene pin) + `30dfe0e0` (SCHEDULER_DESIGN) + `51faad68` (parallelMap carry pin) + `7f8ec8de`
  (BUGS note). Debug `BakeStripWalkLogicTests` 9/9, static 9. 38 commits behind origin/main; merge-tree clean.
- **Branch `tmp/dec6-bakewins`** rebased onto the fix branch; on top: wins 1–2, the tile path under the plan, the
  diagnostic class deleted, docs (PERFORMANCE §39.5, TODO 192 state). Gate (24 classes, pre-rebase tip, Debug):
  608/608, static 608. Merge-tree onto origin/main clean.
- Evidence `~/PaintWork/dec6-bakewins-evidence/`: `wc-t1-*` (the counts), `mutations.log` + `mut-M*`, `mut-M3b.log`,
  `gate1.*`, `hide-{base,branch}-{a,b}.log` + `paircount.sh`, `carry1.log`, `bsw2.log`. Delete on merge.

## 3. Decisions and why
- Cause (counted, identical on base and branch): the old `stripBudget` set the cels' whole pictures aside, found no
  quarter frame beside them and floored the strips at F/4 anyway; `pictureFits` then made whole pictures that took the
  strip's room; the strip's textures were refused at `MetalCompositor:694`; the retry made the identical plan.
- Fix: `FrameBaker.stripPlan` → `StripPlan(budgetBytes, keepsWholePictures)` decided once per bake; bands get
  `room − frame`. `StripedCompositor.keepsWholePictures` (@TaskLocal, carried in `PixelOps.parallelMap`) is what
  `pictureFits` reads. `FrameBaker.composite(_:ceiling:)` is the one bake entry.
- Pair base = `tmp/dec7-bakeloop` (main + fix), so the pair isolates wins 1–2.

## 4. Dead ends
- A 480² sweep pin: the store's encode asks a fixed ~8 MiB (`FrameBakeStore:313`), more than the room at that size —
  every room deferred, fix or not.
- Mutation M3 (carry dropped) left the HideScene pin green — hence the separate parallelMap pin, red under M3.

## 5. Live hypotheses / open problems
- Release pair: never-shown / wrong 0 / 0 on all four runs (idle in PERFORMANCE §39.5). The branch's earlier 5–8 were
  this loop — INFERRED (the fix alone took them to 0). Not run on the iPad.
- BUGS' 12-nil bake on the 5000² scene: one cause fixed; not proven it was those nils.

## 6. Gotchas
- `trace_patch.py --revert` leaves the PLAN line in FrameBaker; `git checkout` the file afterwards.
- One simulator (BB3234C2): never two scripts' tests at once — `branchrun.sh` honours `WAITFOR=<label>`.
- Don't rebase a worktree while its build runs (checkout rewrites sources mid-compile).

## 7. Next step
Orchestrator: merge `tmp/dec7-bakeloop` first (rebase on origin/main, fast tier), then rebase this branch on main,
fast tier, delete NOTES.md, merge. Then `tools/ab-ipad` base vs branch for TODO 192 step (1)'s device bar.
