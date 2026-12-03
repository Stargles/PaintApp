# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 2, 2026 (Toronto)

**Supersedes the order below.** Owner, Dec 2 on `a56856d3` (installed): memory refusals still fire on fill and Move,
stroke flicker still there, plus a new select feature. Queue now: **TODO 13** (no action ever refused or half-done for
memory; spill to disk; record on every notice) → **TODO 14** (stroke flicker; find why the gate missed it) → **TODO 15**
(select menu "This layer / All visible layers"), then the Nov 29 order below. Recordings: `~/PaintWork/dec2-ipad-recordings/`.
**TODO 13 merged Dec 2** (no memory refusals or partial work; recording on every failure notice; undo spills, never
trimmed; playcheck GREEN, app peak 1122 MiB; fast tiers 5810 Debug + Release). `3be42ffc` gated GREEN and STAGED
(resign installs it after the app has been in the background 120 s); owner to check: no memory popups on fill/Move. `3be42ffc` INSTALLED on the iPad (Dec 2). **TODO 14 merged** (`79685933`: flicker check in the playcheck gate, blend-mode touch-down blink fixed; playcheck GREEN,
Release fast tier 5810). `rel.sh` was gating/staging it (`~/PaintWork/rel-dec2b.log`; check `resign_state` STAGED/LAST).
**State, Dec 3 night:** owner asleep until ~11am — **iPad locked, no device runs**; no owner input needed overnight.
`2ab32878` STAGED (select stages 1–2). **TODO 17 MERGED `f08c86b0`** (Release tier 5820 green incl. the two new UI
tests). **Its gate is not green, so it is NOT staged:** playcheck on that code ran red (To Cross eraser, line 130),
green, red (memory 1168.7 > 1165 MiB at the Erase step) — all with load average 170–290 from the TODO 18 worker's runs.
Both reds are in BUGS.md / told to the TODO 18 worker. Next: rerun `~/PaintWork/rel.sh` (worktree `PaintApp-rel` on
`tmp/rel` already exists at `f08c86b0`) once the machine is quiet; stage only on GREEN, never retry-until-green.
**In flight:** TODO 18 repairs (1) stale ring `.unlikely` + (2) effect mask off main + the A/B table, worker on
`tmp/dec3-s18` (NOTES.md there). **Next, in order:** revive `tmp/nov28-s5` as TODO 18 repair (3) when the 5-hour window
allows; TODO 15 stage 3 (hand-off `~/PaintWork/dec2-selall-evidence/NOTES-stage2.md`); 19 HSL; 16. Brief every worker:
get_usage's `context` is the orchestrator's, read only the plan windows.

## Resume here — November 29, 2026 (morning, Toronto)

**The owner's state of mind matters here:** he is tired of finding regressions one by one (*"nearly every thing i try
has a bug in it"*) and wants features. He called the memory manager broken and the gates a failure (TODO 9(h) (5)). Get
the app working, prove it by driving it, then features. Weekly usage was ~91% at sign-off — check before spawning.

1. **On the iPad:** `e323a1b3` installed (memory popups fix + pan-jitter fix); **`a56856d3` (fill bleed / V fix) staged**,
   gated GREEN — the resigner installs it once the app has been in the background 120 s. Profile to Dec 6.
2. **Merged today:** pan jitter (`b06ac9e7`, snap decided per gesture), memory (`e323a1b3`: only R1 refusals notify, undo 5
   in memory + spill to disk, raster double charge gone), fill (`a56856d3`: Mend Gaps never paints other fills). Fast tiers
   Debug + Release green on each; each gated by `rel.sh`'s playcheck.
3. **Next, in this order (owner: working state first; Recolour lower):**
   a. **Memory follow-through, TODO 9(h) "Left" (1)–(5):** A/B vs `eb58e751`, leak check, and the long session
      (`LongEditSessionMemoryUITests`) made part of the install gate — fails on any notice, refused R1, or growth.
   b. **S5** (`tmp/nov28-s5`, worktree `~/PaintWork/PaintApp-nov28-s5`, head `c50ceabd`, evidence
      `~/PaintWork/nov28-s5-evidence/`; base worktree `~/PaintWork/PaintApp-nov28-s5-base`; simulator
      `486487B3-D21B-4061-A96E-3A1A9DE164AD`): playcheck GREEN at `2b34552a`, but at `c50ceabd` the Debug fast tier **hung
      for hours in `SelectionEditLogicTests.testFailedRequiredCopyPreservesClipboardSourceAndHistoryForCopyAndCut`**
      (deadlock suspected — S5 added a parked-picture wait in `WindowSurfaceView`; see `f2-Debug.log`), and
      `BlendModesAndCompositorUITests.testFadingAndMergingANearTie…` is red alone (green at `2b34552a`). The Distort
      fourth-corner fix (`CanvasPictureView.projectiveCover`) has no driving test. Rebase onto main first (memory touched
      `MemoryBudget`). Then TODO 2 builds on it.
   c. **TODO 2** Move/resize content vanishes — R1 class, one shared preview hold.
   d. **TODO 3b** raster adjustable fill → `saveFailed`, strokes lost (data loss; found by a worker on main).
   e. **TODO 3** left: full-resolution tiled fill (stair steps) and fill speed (4.8–13.5 s on big regions).
   f. **The regression sweep** (9(h) (6), approved; ~500k–800k tokens to find): drive every tool vs a pre-scheduler build.
   g. Then S6–S9, Liquify (11), Puppet Warp (12); Recolour (3a) and the low-priority memory overview (9(i)).
4. **Release** a merged item: `git worktree add ~/PaintWork/PaintApp-rel -b tmp/rel origin/main`, then
   `bash ~/PaintWork/rel.sh` (gates, signs, stages, cleans up).
5. **Owner checks pending:** pan near square, memory popups gone, fill in the V; earlier: frame steps, open lasso,
   freezes, stroke flicker, Play on Test1.

## How to work (owner rulings, 2026-11-27)

- Global rules in `~/.claude/CLAUDE.md` bind every session: pace against the 5-hour window only;
  a hook refuses to wake an agent over 200k tokens with a cold cache; subagents cache for 1 hour;
  worker hand-offs follow the seven-part NOTES.md checklist and are deleted once used.
- The orchestrator runs mechanical checks itself (fast tiers, playcheck, solo UI classes, reading
  result lines) — waiting costs it almost nothing — and sends workers only design work and failures.
  Brief workers to read narrowly: S4's first worker spent ~200k tokens reading before editing.
- The owner uses this Mac too: record CPU idle with every timing run and compare builds A/B
  interleaved; never assume quiet or busy.
- Every reply the owner sends costs usage: state scope and exclusions up front; ask only real decisions.
- Some old wait shells are frozen with SIGSTOP on purpose (ending them wakes finished agents); leave them.

TODO.md tracks outstanding work and owner rulings. Older checkpoints are in `git log -p HANDOFF.md`.
