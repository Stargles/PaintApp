# NOTES — tmp/dec6-pair (TODO 190: the live pair for an edit the bake has not caught up with)

## 1. Goal and done-bar
Orchestrator (Dec 6 night): trace and fix effect-off's extra pairs here. Logic test red before/green after; Debug gate
on touched classes; HideScene Release ×3 with `wrong 0` and the ≤ 4 walk bound every time (walk count is
load-independent). Then BUGS/TODO 190/PERFORMANCE §40, delete NOTES, rebase, dup-id, report. Playcheck stays pending.
Do NOT merge.

## 2. State
- Fix committed: 50e9c8a5 (LivePairAtRest extracted, rule unchanged, 2 tests — RED: 33 run, 31 passed, the 2 new failed,
  `s2/dtest-red.log`), 7d382d63 (the fix). Running: `s2/final.sh` (Debug + Release builds, then the 8-class Debug gate
  `s2/fgate.*`, then HideScene Release ×3 `s2/fhide-r{1,2,3}.*`; progress in `s2/final.idle`).
- Simulator "dec6-pair2" B9379C0E-9A3E-4BFD-9D84-83456BC4D9FB (mine; `s2/udid`; delete at end).
- Gate static count: 142 (109 earlier + SandwichPresentationLogicTests 33).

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
- NSLog from the app is read with `xcrun simctl spawn <udid> log show --predicate 'eventMessage CONTAINS "T190K"'`.
- Build slots can be held by other sessions for 30 min; that's queueing, not a hang.

## 7. Next step
Read `s2/final.idle`; the gate's count must be 142 total; check `HIDESCENE effect-off` walks/rebuilds in each fhide run.
Then the docs (BUGS: delete "Effect-off asks…"; TODO 190 state; PERFORMANCE §40 the fix line), delete NOTES, rebase, dup-id.
