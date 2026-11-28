# NOTES — S4 memory manager (tmp/nov27-s4)

Worktree ~/PaintWork/PaintApp-nov27-s4, sim E1DB1A4B-4CB2-4E7F-A97D-31A7F552D223 (delete at the end),
evidence ~/PaintWork/nov27-s4-evidence/ (ab.txt = the A/B table with CPU idle; ab-*/ = each playcheck).
Owner condition: the 0.48 budget fraction stays.

## State
- 67ced122: S4 reserve fix etc. (see that commit). Debug fast tier there: 5795 run, 5791 passed, 4 skipped.
- This commit: PlaycheckGateUITests no longer launches with -uiTestAllocationLedger. No app code changed;
  the diagnostic probes used for the A/B were reverted (they were os_log lines only).

## The "late answers regression" was the allocation ledger, not S4 (MEASURED, interleaved A/B)
Same simulator, back to back, CPU idle 54-73% before each run. r1late after quick steps / at the end:
| run | late | app peak | play draws | step (app clock) |
| base 1 | 20/37 | 1042 | 298 | 102 ms |
| S4 + ledger 1 | 74/147 | 1019 | 22 | 202 ms |
| base 2 | 22/58 | 1024 | 295 | 81 ms |
| S4 + ledger 2 | 83/150 | 1018 | 38 | 167 ms |
| S4, no ledger 1 | 19/31 | 1011 | 236 | 38 ms |
| base 3 | 18/33 | 1042 | 284 | 36 ms |
| S4, no ledger 2 | 17/34 | 1018 | 298 | 34 ms |
`-uiTestAllocationLedger` (added to the gate in S4 for the gap diagnosis) installs a malloc_logger hook
that every allocation in the process calls, with stack capture for >= 1 MiB: it slowed main-thread
landings (median 58 ms lag on a late answer) and serialized renders, and starved playback. Without it S4 is
at base on late answers and below it on peak. All playchecks GREEN.

## Probe findings worth keeping (pc-p1, ledger on, so timings inflated; counts are about S4 logic)
- Late layer-picture answers: queue wait in the one render group (5 layers serialised) + main-thread lag;
  the render itself ran ~31 ms median on the sim.
- S4 still refuses more than base (refusals at the end 51-52 vs base 30; evictions ~350): R1 picture asks
  refused with reach=0 while 7 pictures were granted and 5 shown — evicted memos still held by a host's base
  slot until the new render lands, so evicting them frees nothing. Not a late-answer cost at base load.
- The bake (R3) evicts a 95 MiB VectorRenderCache memo per leaf render. Bake time is noisy (base 1.1-4.1 s,
  S4 5.1-8.1 s without the ledger) — worth a look in S6, not measured as a regression here.

## Not done (orchestrator)
Debug/Release fast tiers on this head (only a UI test argument changed since the green Debug tier); UI classes;
docs (SCHEDULER_DESIGN "S4 as built", TODO 5/6/9); deleting NOTES.md; rebase; deleting the simulator and evidence.
