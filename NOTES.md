# A2 hand-off — the 3D figure goes live (TODO 31, FIGURE_3D §10 A2)

## 1. Goal and done-bar
Parent's second brief (Dec 7): the first orbit of a fresh process has **no main span over 4 ms**; name the cold cost,
move it off main ahead of the first touch, pin it load-independently, opt-in the bench's wall clock (`PAINTAPP_BENCH`),
rebuild after the rebase, one simlock run of the 22 classes (executed = static), cold + warm trace with idle % logged.
Do NOT merge. Report to the parent session: cost named, fix, counts, cold/warm figures. `BRANCH: tmp/dec7-a2`.

## 2. State
- Branch `tmp/dec7-a2` in `~/PaintWork/PaintApp-dec7-a2`, tip = the commit adding this file (on 7b935400 + docs).
  Rebased onto origin/main before today's work (fe423b88 then); origin/main has moved since — rebase again before merge.
- Built Debug after the rebase. Nothing running. Simulator deleted (create your own, TESTING.md).
- Evidence: `~/PaintWork/dec7-a2-evidence/` — `trace.txt` (last cold/warm trace), `run5.log` (gate run), screenshots.
- Gate run (22 classes, `run5.sh`, one simlock run, no BENCH): **248/248 executed = static, 246 passed**. The two red,
  `Scene3DLayerUITests` (A1: figure not drawn within its 15 s wait) and `Scene3DSessionUITests` (kAXErrorServerNotFound),
  both **pass** re-run alone (`ui2.log`, 65 % idle); A1's also passes on origin/main 8c1921dd and on fe423b88 — a
  load timeout in A1's test, not a regression (its 15 s cold-render wait; A2's own test waits 45 s).

## 3. Decisions and why
- The "cold first orbit" spans (7–222 ms) were named with an in-process stack catcher (`PAINTAPP_STACKS=1` in
  `Scene3DOrbitBench`): (a) the bench's never-observed manager building its `objectWillChange` publisher (74–229 ms;
  the editor's SwiftUI pays it at open), (b) the XCUITest runner's accessibility load on its main queue, (c) A1's
  debounced thumbnail flush for the just-added layer (12–19 ms cold, filed in BUGS.md). The bench now observes the
  manager and waits for a quiet main **after selecting** — models "the owner adds, selects, then turns".
- The orbit's own cold cost: `mirrorLiveEdit`'s first run (4–6 ms). Warmed on the pick's worker:
  `LiveEditState.warmMirror(of:)` in `scene3DTapped`'s pick job. First end now < 0.1 ms.
- Pins (no wall clock): `testTheTapThatSelectsWarmsTheOrbitsHoldOffMain` (`mirrorWarmed`), and
  `testAnOrbitWakesTheEditorOnlyAtItsEdges` (≤ 3 `objectWillChange`, no thumbnail queued, no `documentEdited`).
  Both mutation-checked red (drop the warm call; send on every `setScene3DShown`).
- The bench always runs and prints; its 4 ms / late-frame / late-answer asserts only under `PAINTAPP_BENCH=1`.

## 4. Dead ends
- `sample <pid>` on the simulator runner: attaches, records **no stacks**. `xctrace record --attach` needs `--device
  <UDID>`, then hung after the target exited (SIGINT did nothing; killed own pid). Use `PAINTAPP_STACKS=1` instead.
- Releasing the replaced live picture off main (kept: harmless, right) did not change the spans.
- `HeldEdit`-only warm-up (without a throwaway `LiveEditState`) left begin at 5 ms: the `@Published` reads matter.

## 5. Open problems
- **First `beginScene3DOrbit` is 1.4–12.3 ms cold** and the first orbit call up to 11 ms (last trace, 44–69 % idle;
  it was 1.4–3.4 ms in two earlier quiet runs). Unproven what remains — split begin again (assign / mirror /
  willChange, probe like the one in git history of this branch's transcript) on a **quiet** machine (< ~20 % busy)
  or the iPad; a load at 2 % idle made the last warm figures meaningless (one orbit call 261 ms = main descheduled).
- Main spans themselves are clean when idle: cold 0.29–1.43 ms, warm 0.20–1.82 ms (52–69 % idle).
- Late `3D view` answers 0 when idle, 2–5 under load (the render, off main).

## 6. Gotchas
- `tools/check-*.py` must be run from the worktree's own `tools/`, not the main checkout's.
- XCUITest `canvas.frame` inside a per-cell filter re-queries the app each call (3,000 lookups, +150 s).
- The catch-all tap closes every panel; a 3D layer has no drawing surface so it is enabled — A2 stands it down.
- A tap point is in the container's (canvas) space: `location(in:)` the touch view itself, not the host.

## 7. Next step
Create a sim, build, then on a quiet machine split the first begin:
`TEST_RUNNER_PAINTAPP_BENCH=1 tools/simlock.sh xcodebuild test-without-building … -only-testing:PaintSoftwareUITests/Scene3DOrbitBench`
four times as fresh processes; if begin stays > 4 ms, warm what the split names on the pick's worker and pin it.
