# NOTES — tmp/dec8-undorest (Undo at rest remakes the live pair, ~2 s every tool) — worker 3, Dec 8 ~14:35

## 1. Goal and done-bar
Undo tapped at rest took ~2–3 s (every tool) vs 0.29 s on 5e5bf15a. Fix built (LivePairRepair). Left of the brief:
Release UndoAtRestUITests on the fix for every tool (bound 1.0 s, red on main); Release A/B fix vs main vs 5e5bf15a, two
interleaved pairs, load recorded (>24 = void); PERFORMANCE §43 (MEASURED/INFERRED); BUGS case 2 + TODO line ~333 (drop
the worker line); delete NOTES.md in a commit; rebase onto origin/main LAST (once main has tmp/dec7-undo e676268c);
delete sim C5868BB7…, DerivedData, evidence, and the throwaway trees ~/PaintWork/PaintApp-undorest-{main,b5e5}. Do NOT merge.

## 2. State
- Head 673a66e5 (+ this NOTES commit). Trap tests have teeth (2db5b878 + next commit): M4b RasterizeKey.window=nil →
  `testAWindowIsNeverServedTheWholeFlattenOfItsSize` red (255>2); M5 MaskResolver.CacheKey window nil →
  `testTwoRepairs…` red both backends (153); M6 Metal UploadCache.Key window nil → red on Metal (204). 9/9 green.
- **Debug gate GREEN**: 91 run = 91 static, one simlock hold (LivePairRepair, UnlandedInk, BakeStripWalk, StripedComposite
  LogicTests + RapidUndoSurface, VectorUndoDelta, StrokeUndoScene, Mode1, CuttingModes, FillUndoRedo, MoveBoxCommit,
  Liquify, SandwichCompositing UITests). Built before the later UndoAtRestUITests edits (test-only, Release-only class).
- Static: check-ui-identifiers OK, check-ui-helpers OK (renamed `settled`→`atRest`), pbxproj dup ids [].
- Release builds running: `scratchpad/undorest-rel3.sh` (PID in evidence/rel3.pid) fix → main → b5e5, logs
  evidence/build3-{fix,main,b5e5}.log ("EXIT n" at end). Throwaway trees carry a copy of UndoAtRestUITests.swift (cp after
  every edit) + 4 pbxproj lines (b5e5's sources-phase line was misplaced; fixed by hand).
- Runs: `scratchpad/undorest-run.sh <fix|main|b5e5> <label> [restTimeout]` → evidence/rel-<label>.log (START/END load);
  parse with `scratchpad/undorest-parse.py <logs>`. (scratchpad = /private/tmp/claude-501/s/059265017936/scratchpad)
- Results so far (Release sim, shown s): fix f1 (load 48→17, void) pen 0.63, redo 0.57, erase 0.27, cut 0.65, all `rp`
  repaired, 0 walks; fix f2 (load 8→5, main's build beside it) pen 0.24, redo 0.52, erase 0.59, cut 0.25, fill 0.34
  (tapped live: the canvas never rests under an adjustable fill, main too); main m1 (load 4→67, void) pen 1.74, redo
  1.37, erase 1.74, cut 1.33, one whole pair each. 5e5bf15a b1: never rests after a stroke (bar 0-2) → test soft-waits.

## 3. Decisions and why
- Settles after the seed are soft (`UNDOREST_REST_TIMEOUT`, default 150 s; pass `TEST_RUNNER_UNDOREST_REST_TIMEOUT`):
  5e5bf15a never brings this scene to rest, so its Undos are tapped when the wait runs out; the end assert flags it.
- An edit that leaves the screen is recorded (`EDIT-LOST`) and the next tool goes on — one tool can't hide the rest.
- Panels closed before reading probes (fill, select, Liquify): at 1080×810 they stand over the band/post probes.
- iPad not used: UI classes die at the .tests app's launch there (BUGS Dec 7).

## 4. Dead ends
- Trap test on the HSV value-layer scene: M5 stayed green (no mask stack; second window had no ink under the grade).
- `kill $PIDS` in zsh does not word-split: loop over PIDs; the Bash sandbox also blocks kill — disable it.
- Timing beside a Release build: load 4→67 (m1 void).

## 5. Live hypotheses / open problems
- f1 only: after the fill tap the canvas came to rest with NO fill shown (`fillsQueued:0`); f2 the fill showed and stayed.
  Not reproduced; watch for an `EDIT-LOST` line. The tap may have landed during the fill panel's dismissal.
- Move/Liquify/other-layer never reached yet in any run (panel fixes untested).

## 6. Gotchas
- The Release UI-test target is whole-module: any test edit = 20–45 min rebuild per tree. Edit only while builds queue.
- Wait loops: grep `^END` in rel logs, `^EXIT` in build logs (never `\*\* TEST`).

## 7. Next step
Wait for evidence/build3-fix.log EXIT 0, run `undorest-run.sh fix f3`; then main (m2), b5e5 (b2, restTimeout 30), then
B M F again — only runs with load ≤ 24 at START and END count. Then PERFORMANCE §43, BUGS, TODO, delete NOTES, rebase,
cleanup.
