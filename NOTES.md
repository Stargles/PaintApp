# NOTES — S4 late answers (third worker, tmp/nov27-s4)

Worktree ~/PaintWork/PaintApp-nov27-s4, sim E1DB1A4B-4CB2-4E7F-A97D-31A7F552D223, evidence ~/PaintWork/nov27-s4-evidence/.
Base worktree for A/B: ~/PaintWork/PaintApp-nov27-base (detached eb58e751) — delete when done.
Previous state: see git log 5b644b09 (S4 reserve fix; Debug fast tier green at 5795; pc-s4d GREEN).

## Task
r1late 134 on S4 (pc-s4d) vs 32 on base (pc-base) — taken at different times, unknown load.
Coordinator: A/B interleaved (base, S4, base, S4) with CPU idle recorded before/after each; only a gap
that holds in both pairs counts. If S4 is not worse under the same load, say so and stop.

## Probes (uncommitted-then-WIP, category S4Probe in os_log; remove before merge)
renderAsk/renderRan (StrokeCanvasView), answer timings (Scheduler), evict + refusal detail (MemoryBudget),
bake start/end (FrameBaker). Pulled with `simctl spawn log show` after each playcheck (ab.sh / pc.sh).

## pc-p1 (S4 + probes, one run, MEASURED)
r1late 98 at end (59 by quick steps). 176 layer-picture renders; 52 returned nil (R1 refused: 106 refusals).
Render work on the sim is short: median ran 31 ms. Late answers: median wait 66 ms (5 layers' renders
serialised in one group), ran 31, main-thread landing lag 58 ms. So "late" = queueing + main-thread lag,
i.e. sensitive to machine load. Refused R1 picture asks: LayerPicture grants 667 (7 pictures) with 5 shown —
the two extra are evicted memos still held by a host's base slot (reach=0), so eviction frees nothing.
