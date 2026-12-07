# NOTES — tmp/dec6-pair (TODO 190: the live pair for an edit the bake has not caught up with)

## 1. Goal and done-bar
Orchestrator (Dec 6 night): trace and fix effect-off's extra pairs here. Logic test red before/green after; Debug gate
on touched classes; HideScene Release ×3 with `wrong 0` and the ≤ 4 walk bound every time (walk count is
load-independent). Then BUGS/TODO 190/PERFORMANCE §40, delete NOTES, rebase, dup-id, report. Playcheck stays pending.
Do NOT merge.

## 2. State
- Fix committed: 50e9c8a5 (LivePairAtRest extracted, rule unchanged, 2 tests: RED, 33 run, 31 passed, the 2 new
  failed on exactly the loop case, `s2/dtest-red.log`), 7d382d63 (the fix). **Green not yet seen.**
- **Running:** `s2/final2.sh` (PID 87433, started 23:10). It replaces final.sh, whose Debug build sat behind
  Release timing builds in the old queue: the Debug build now goes through main's `tools/buildlock.sh` (absolute path,
  its own slot, main 44f4fbd6), and the script waits on the first run's Release build (PID 17417, still compiling,
  writing `s2/fbuild-release.log`) by its log. After that: the 8-class Debug gate (`s2/fgate.*`), then HideScene Release
  ×3 (`s2/fhide-r(1, 2, 3).*`). Progress is in `s2/final.idle`, ending with FINALDONE. Read the results, don't re-run.
- Simulator "dec6-pair2" B9379C0E-9A3E-4BFD-9D84-83456BC4D9FB (mine; `s2/udid`). final.sh uses it, so delete it only
  after FINALDONE.
- Gate static count: 142 (109 earlier + SandwichPresentationLogicTests 33). The docs (BUGS, TODO 190, PERFORMANCE §40)
  are NOT yet updated for the fix.

## 3. Decisions and why
- Root cause (traced, `s2/tracelog-t2.txt` 21:57:57): effect-off's pair landed at rest under the frame's previous
  bake; the budget took it 2 ms later (`bakeHolds=0`) because the take only asked "a baked frame is up"; the gate
  re-asked since the bake did not hold the document → second pair re-walked. Fix: the take (and `.unlikely`) also
  require the bake to hold the document — the gate's own fact. One enum, `LivePairAtRest`, in SandwichPresentation.swift
  (CanvasView.swift is not in the test target).
- `bakeHoldsTheDocument` is an autoclosure, read last: it mints the frame's bake key, so it is not asked every pass.

## 4. Dead ends
- Selection-pair hypothesis (the timed window includes the row tap): wrong — the trace shows the selection is gated.
- t1 trace run didn't reproduce (1 pair); t2 did (2 pairs, 5 walks).

## 5. Live hypotheses / open problems
- `.soon` remains the owner's question (§40).

## 6. Gotchas
- `tools/simlock.sh` (and so buildlock): its TERM trap releases the slot but does not exit, so a waiter ignores
  `kill`; SIGKILL your own recorded waiter PID (a waiter holds no slot).
- NSLog from the app is read with `xcrun simctl spawn <udid> log show --predicate 'eventMessage CONTAINS "T190K"'`.
- Build slots can be held by other sessions for 30 min; that's queueing, not a hang.

## 7. Next step
When `s2/final.idle` shows FINALDONE: `fgate.summary` must read 142 total with no failures (or only the two known
environmental ones, each passed alone before). In every `fhide-r*.log`, the `HIDESCENE effect-off` line needs
`wrong 0` and pair walks ≤ 4 (walks field index 2, after minus before), and the test must pass. If all of that holds:
in BUGS delete "Effect-off asks two or three live pairs…"; in TODO 190 replace "Blocking the merge" with the fix
(7d382d63); add one line to PERFORMANCE §40 after the "b2 failed" sentence. Then delete NOTES.md, the simulator and
`s2` except the logs the docs cite, rebase, run the dup-id check, and report.
