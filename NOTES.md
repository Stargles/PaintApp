# NOTES — tmp/dec6-pair (TODO 190: reinstate the live pair for uncaught edits)

## 1. Goal and done-bar
Find and fix each of the two wrong live pictures that made the previous worker revert the `pairWaitsForTheBake` gate
(a selected Multiply layer drawn wrong; after effect-off + Undo the active band drawn over the layers above, settled), pin
each with a failing-first test, reinstate the gate, and measure `HideSceneUITests` in Release against main `0f2b366f`
(two interleaved pairs, CPU idle **and `sysctl vm.swapusage`** at each start). Report every edit's touch-to-picture
time and what remains to 100 ms. Measure the `.soon` experiment (the shown frame's layer memos `.soon` at rest, ≈95 MiB
each at 5000²) but **do NOT ship it: the owner's call**. Gate (changed Dec 6, AGENTS bar 3): no full fast tier, no Debug
fast tier; HideScene pairs + new/changed classes (SandwichLiveHostsLogicTests, OnionSkinLogicTests) + EffectSwitchSettle,
GuideUnderLassoMove, GuideOverStroke, LayerPanelControls + Release playcheck, batched into few slot-holds. New builds go
under `tools/buildlock.sh` (main 005d84c3). Update TODO 190, BUGS.md (delete "Two live pairs draw the wrong picture…"),
PERFORMANCE §40. Do not merge or push. Report to the parent (`local_67cea0ce-…`) with `BRANCH: tmp/dec6-pair`.

## 2. State
- Branch `tmp/dec6-pair` in `~/PaintWork/PaintApp-dec6-pair`, tip before this note `75409501`. Fixes: `a34fc7a1` (onion),
  `264c65bf` (blend/clip active layer), `75409501` (gate + assertions). Docs NOT yet updated.
- Release build of the tip: `build/DD-Release` (`build/DerivedData` is a symlink to it, for playcheck). Debug: `build/DD-Debug`.
- Main measuring tree: `~/PaintWork/PaintApp-dec6-pair-main` (detached 0f2b366f, Release in `build/DD-Release`).
- `.soon` tree: `~/PaintWork/PaintApp-dec6-pair-soon` (detached 75409501 + `soon.py` applied, uncommitted — keep so).
  **Its Release build is running: xcodebuild PID 94051**, log `~/PaintWork/dec6-pair-evidence/soon-build.log`, started ~15:18.
- `post.sh` (PIDs 76226/94049) waits on that build, then runs HideScene soon1, branch3, soon2, branch4 and writes
  `ALLDONE` (or `SOONFAIL`) to `measure.idle`. A swap logger (PID 96409, `tail -F`) appends to `swap.log` at each start.
- Simulator "dec6-pair" `A1FD5C3C-97F3-4ACE-941E-8646596D8C8A` (mine; delete at the end).
- Evidence `~/PaintWork/dec6-pair-evidence/`: `measure.idle` (idle at starts), `hide-{branch1,main1,branch2,main2}.log`,
  `ui.log`/`ui.xcresult`, `playcheck/`, scripts `post.sh measure.sh fast.sh soon.py`.
- Gate so far: fast tier Debug 6018 = static, 0 failed (before the gate change). HideScene branch ×2 PASSED, `wrong 0` on
  every edit; main ×2 FAILED (main1: hide-layer never showed in 40 s; main2: AX timeout at setup). **All four taken
  under heavy swap (15.6–15.9 of 16 GiB, idle 0.2–16 %) — must be re-taken.** UI batch hold: runner killed before
  connecting (`signal kill`, environment) — no result. Playcheck RED at "Move lifted the loop into a box" (5 s wait for
  the Move bar, under swap) — not near my changes; re-run on a quiet Mac, compare with main if red again.

## 3. Decisions and why
- Onion: `OnionSkinClip.ghost(...)` returns nil when the Behind cut was refused (clip nil with ink present). A nil clip
  means "no clip", so an unclipped ghost covered the drawing and stayed until the onion key moved — root cause of BOTH
  wrong pictures (settled-wrong included). Ink image passed in (not the request) so the test controls it.
- Multiply/clip: `liveHostsSitBetweenTheHalves` returns false when the band holding the run needs the compositor
  (blend/clip) and no leaves are left out — a host draws plain (no blend, no clip), so such a layer goes over a picture
  that holds it. An eraser stroke in flight still sits between (test pins it).
- Gate: `!(pairWaitsForTheBake && frameBaker.holdsPictureOfTheDocument(atFrame:))`.

## 4. Dead ends
- First onion test passed unfixed: the answers' reserve made R2 refuse the ghost itself. Leave room for
  `answerReserveBytes + bytes + bytes/2` so only the cut is refused.
- Passing `OnionSkinInkRequest` into `ghost`: `leaveRoom`'s trim evicted the ink memo and muddled the test.

## 5. Live hypotheses / open problems
- Remaining cost per edit (branch runs, MEASURED but under swap): pair walks of memos R2/R3 evicted at rest (2–4 s a
  ~3–4k-stroke layer) + composite (~1 s). hide-layer 1.9/2.2 s, hide-grade 3.9/5.7, opacity-down 2.1/6.4, effect-off
  6.7/7.4, reorder 7.0/3.2; selections and undos 0.3–1.4 s. None near 100 ms.
- `.soon`: expected to remove the re-walks (~95 MiB a leaf at 5000²; would raise resting memory). **Measure only; owner's call.**

## 6. Gotchas
- Never patch the branch tree while a run uses its DD-Release; the `.soon` patch lives only in the -soon tree.
- `memory_pressure -Q` output is logged with swap; HideScene "settled never" is not asserted, `wrong` is.
- playcheck erases the simulator and builds into `build/DerivedData` (symlinked to DD-Release to skip a rebuild).
- Release sim builds now pass `ONLY_ACTIVE_ARCH=YES` (main 6aa50298) and go under `tools/buildlock.sh`.

## 7. Next step
When `measure.idle` shows ALLDONE/SOONFAIL: tabulate soon vs branch3/4 from `hide-*.log` (python regex on
`^HIDESCENE (\S+) shown (\S+) s settled (\S+) s wrong (\d+)`, plus the `budget` field). Then, with swap low, one script:
branch/main pairs re-taken (`measure.sh "3 4"` after renaming labels), one batched hold of the 6 classes on DD-Release,
playcheck (`PLAYCHECK_OUT=…/playcheck tools/playcheck.sh A1FD… -configuration Release`). Then docs, commit, delete
NOTES.md, clean up (simulator, -main and -soon worktrees, evidence), report to the parent.
