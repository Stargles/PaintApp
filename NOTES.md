# V5 hand-off notes (tmp/dec9-v5) — temporary, delete before merge

## 1. Goal and done-bar
TODO (32) V5 (docs/VIEWPORT_RENDER.md "V5 as built"): tiled raster cels. This pass: remove the raster stroke landing
regression (+0.35–0.49 ms at 5000² vs main, PERFORMANCE §47) at its root, with a logic test that a landing's tile work is
independent of canvas size, mutation-checked; then the done-bar still holds: Debug gate classes green in one simlock hold;
Release A/B interleaved ≥2 pairs vs main (b202b1ba), no step slower, RASTERLAND included, idle recorded. Delete NOTES,
push, report to the orchestrator (never merge).

## 2. State
- Branch tmp/dec9-v5 rebased on origin/main b202b1ba (V3 merged), pushed. Worktree ~/PaintWork/PaintApp-dec9-v5.
- Fix commits: 6be3981d RasterTileHome; 6c452590 uninitialized copy + memcmp-row Tile.content; d186001a replaced tiles
  stored off the lift; ffb105d5 scheduler-path test; c0032c88 docs (VIEWPORT_RENDER V5 as built, TODO 32).
- A/B main side: ~/PaintWork/PaintApp-dec9-base is ALREADY rebuilt at b202b1ba (not 52315f02) + uncommitted
  RasterLandingBench graft (~/PaintWork/dec9-ab/graft/graft.diff); Release built in build/DerivedDataRelease. If main
  gains app code past b202b1ba first: `git -C ~/PaintWork/PaintApp-dec9-base checkout -f --detach <new main sha>`, then
  `git apply --3way ~/PaintWork/dec9-ab/graft/graft.diff` (pbxproj may conflict: keep both lines, check duplicate ids),
  rebuild Release with `-destination "platform=iOS Simulator,id=$(cat ~/PaintWork/dec9-ab/udid)" ONLY_ACTIVE_ARCH=YES`. V5 Release built at d186001a (app
  code final). Own sim: UDID in ~/PaintWork/dec9-ab/udid (ab.sh/bench.sh read it).
- PAUSED by the orchestrator (weekly pacing), NOTHING RUNNING; my ab.sh/after.sh were killed. Was running:
  ~/PaintWork/dec9-ab/ab.sh (RUNS="main1 v5_1 main2 v5_2", status ab.status; main1 done, v5_1 VOID — see 6;
  main2 queued since 20:20 behind dec9-landscape's 3 h run) and ~/PaintWork/dec9-v5-evidence/after.sh (waits for ab DONE,
  re-runs v5_1, then LiquifyRasterUITests + MemoryBudgetLogicTests/testACanvasAllocatedAtADeadCanvasesAddressIsStillEvictable
  → regate.log / regate.xcresult). Read results: `python3 ~/PaintWork/dec9-ab/compare.py`.
- Debug gate (gate-classes.txt + gate-ui.txt + TileContentLogicTests, ~/PaintWork/dec9-v5-evidence/gate.xcresult):
  1005 run / 1006 static; reds = 5 LiquifyRasterUITests "signal kill" (+1 not run) and the MemoryBudget premise — both
  being re-run by after.sh.

## 3. Decisions and why
- Profiled first (Release probes, probe.diff/probe-run.log): per landing at 5000² re-homing every tile 0.04 ms (0.12 at
  8192² — grows with canvas), storing 6 replaced cells ≈1.1 ms (alloc+copy 0.5, classify ~0.27) = the bulk.
- RasterTileHome: cel owns one (weak — the tiles keep it; strong pinned old pictures and failed residency tests); every
  tile homed in it is a cell of cellGrid, so a landing moves the home (one swap). Abandoned (home = nil) on reset to a
  version it does not read (clear) and on a version whose grid was made elsewhere (settleTileGrid now returns Bool).
- Replaced tiles keep a never-moving home of the old picture and are stored by an answer job (RasterResidency.storeLater);
  the next settle stores leftovers (`unstored`) so at most one old picture is pinned. Tests make storeLater synchronous.
- Bench after 6c452590 alone was still +0.4 (main 2.49/2.53, V5 2.93) → the off-the-lift store was needed.

## 4. Dead ends
- Generic `-destination 'generic/platform=iOS Simulator'` Release build compiles x86_64 and fails (type-check timeout).
- Reset-to-older-version test could not tell reset's check apart (branch 1 of versionWithTiles also abandons) → retargeted
  to a cleared cel + a version given cells by `tileGrid`.

## 5. Live hypotheses / open problems
- Bench-only pairs on d186001a were noisy (p90 7–18 ms): main 5.19/3.26, V5 3.53/4.34 — inconclusive; the full A/B decides.
- V5's bench ends with pixelBytes 300 MB vs main 200 MB: INFERRED the last landing's old picture still pinned when the
  bench prints (job pending). Check after the A/B; LongEditSessionMemoryUITests in ab.sh covers memory.

## 6. Gotchas
- simlock lets a waiting run go ahead after 30 min (SIMLOCK_HEAVY_WAIT): two of your own runs on ONE simulator then kill
  each other's apps ("Test crashed with signal kill"). Chain your runs; never queue two at once.
- Mutation logs: mut2.sh / mut2.status (M1b, M2b, M3, M4 red on the final code). quick.sh TAG=x <classes> = Debug build+run.

## 7. Next step
Run `~/PaintWork/dec9-v5-evidence/after.sh`-style, ONE run at a time on the own sim (create a new one if the UDID in
~/PaintWork/dec9-ab/udid is gone; keep ab.sh pointed at it): `cd ~/PaintWork/dec9-ab && : > ab.status &&
RUNS="main1 v5_1 main2 v5_2" ./ab.sh` (V5 Release must be rebuilt first if tmp/dec9-v5 app code changed after d186001a —
it has not), THEN re-run LiquifyRasterUITests + the MemoryBudget test in Debug (after.sh's last command). Then: `python3 ~/PaintWork/dec9-ab/compare.py` (two-pair rule; RASTERLAND medians from logs),
read regate.xcresult; write PERFORMANCE §47.1 (profile above + A/B table + idle), commit; delete NOTES.md, commit, push;
delete build products (both trees' build/, sim `xcrun simctl delete $(cat ~/PaintWork/dec9-ab/udid)`), report.
