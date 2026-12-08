# V3 (tiled vector leaves) — paused at the orchestrator's request, Dec 7 ~20:45

## 1. Goal and done-bar (the brief's words)
Build VIEWPORT_RENDER §4's V3 row. Done = walks per sweep = distinct cel revisions; the §3.8 equal-size-tile pin per memo;
a dab straddling tiles byte-identical or the step named; logic tests each mutation-checked; ONE Debug gate (own + touched
classes, `-parallel-testing-enabled NO`, executed = static); a Release HideScene A/B (HIDESCENE lines), main vs branch,
interleaved, ≥2 pairs per side, each at ≥20 % idle, plus walks per sweep; docs (VIEWPORT_RENDER "V3 as built", TODO 32
State, PERFORMANCE row per figure, graphify report); rebase last; report to parent with `BRANCH: tmp/dec7-v3`. No merge.

## 2. State
- Branch `tmp/dec7-v3` at `c778235d` (worktree `~/PaintWork/PaintApp-dec7-v3`), base `d2adfd87`; origin/main has moved
  (1bea6a8b+), not yet rebased. Everything is committed; nothing is running.
- Simulator dec7-v3 `2006FA77-B52C-46BE-9FA4-CB65A5C17832` **shut down on the orchestrator's order — do not boot it until
  the orchestrator says so** (Mac swapping, disk at 20 GiB).
- Removed for disk: the base worktree `PaintApp-dec7-v3-base` and its Release build, the branch's Release products, and old xcresults.
  Debug DerivedData kept (`build/DerivedData`, 1.1 GB) for an incremental build.
- Evidence: `~/PaintWork/dec7-v3-evidence` (logs; `ab.sh` = the A/B runner, `mut.sh` = mutation runner; `HOLD` file
  makes `ab.sh` exit — delete it only when the orchestrator lifts the hold).
- Debug gate ran once on `71002f7f`: 2,062 executed = 2,062 static (85 classes; extensions counted), 4 red. Two were
  mine, fixed in `74aa82f2` (tile draw returned 0 dabs; FrameBaker ceiling test needed leaf tiles cleared). The other two
  (MemoryBudget thread race, FillMend 6 s timeout) passed on re-run at 30 % idle: load. **Code changed after the gate** (`c778235d`),
  so the gate classes need one run on the final tip.
- Targeted run on `c778235d`: VectorLeafTiles + BakeStrip + Liquify frozen + FrameBaker ceiling, 22 tests, 0 failures.
- Mutations on the rewritten tests (Debug): quarter rule dropped → WalkedOnce red; margin 0 → TileWalkByteForByte red;
  key without column/row → 4 red. Before the rewrite (still valid, tests unchanged): stamp-less key, restamp-all,
  no assembly, pin guard, retire off — all red. **Not run: `nostore`** (tile() not storing → WalkedOnce should redden).

## 3. Decisions and why
- **Cold bands are walked as on main** (`drawLeafTiles`: tiles only if ≤ ¼ of the band's tiles are missing).
  MEASURED (PERFORMANCE §43): a cold draw tile by tile costs 4–5 whole walks, since each tile re-walks every crossing stroke.
  So V3's win is the shown cel only: R3 cuts its picture (a copy, no walk); a let-go memo is assembled from its tiles; its bands read tiles.
- Only pinned (shown) canvases are cut (bakes walk every cel; cutting all would eat R3 and the shared disk limit).
- One tile a position (`retire`), forget on deinit — disk use does not grow per stroke.
- Memo, `reducedRender`, the three size keys stay (moved to V4; VIEWPORT_RENDER "V3 as built" says why).

## 4. Dead ends
- Per-tile cold walk for every band: 12–17 s vs 3 s whole (Debug). Reverted.
- A tile row walked as one patch: picture-sized `MemoryBudget` ask → 32 refusals in BakeStrip "no room", inexact
  fallback, and `testHideScenesBakeLands…` missed its 60 s drain. Reverted.
- Strip byte-exactness for cold cels (BAKESTRIPBANDS differing=0) went with them: BakeStrip is main's again (6,831 ≤ 2 steps).

## 5. Open problems
- Release A/B not run (held). Whether shown-cel tile reads make HideScene's one-tap edits faster, and whether the R3 cut
  slows them, is unmeasured. FILLBENCH should equal main: cold walks are main's path.
- Debug overstates the Swift geometry; a Release LEAFBENCH would show the real cold-tile ratio (INFERRED lower).

## 6. Gotchas
- A wait loop on a status file must wait for a line only the new run writes (I raced an old `BUILD 65` once).
- `Tile(width:height:bytes:)` is failable. `VectorLeafTiles.drawsThroughTiles` is the bench's switch; keep it true.
- `ab.sh` drives each side by `-xctestrun`; the main side needs a fresh base worktree + Release build at the rebased main.
- Killing a bash script: it defers SIGTERM until its foreground child exits; kill the child PIDs too (by PID only).

## 7. Next step (when the orchestrator lifts the holds)
1. `git fetch origin && git rebase origin/main` in the worktree; re-check pbxproj dups, `plutil`, `tools/check-scheduling-seam.py`.
2. Debug build, then run `mut.sh`'s `nostore` mutant alone, then the gate classes once (list in `~/PaintWork/dec7-v3-evidence/gate-classes.txt`,
   85 classes — or regenerate: own + every class touching VectorLayer/PixelOps/VectorRenderCache/MaskResolver/MetalCompositor).
3. New base worktree at the rebased origin/main, both Release builds via `tools/buildlock.sh`, delete `HOLD`, run `ab.sh`.
4. PERFORMANCE §43 A/B rows, `graphify update .` + commit report, delete NOTES.md (commit), report to parent, archive.
