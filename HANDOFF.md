# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 5, 2026 (early morning, Toronto)

**Owner rulings in force (TODO.md top):** the scheduler and memory manager first; the Mac is not assumed quiet — merge on
correctness gates, an A/B gates staging only; **the iPad is the quiet testbed, A/B in two interleaved pairs** (Dec 4);
run until weekly usage runs out (reset Dec 10), in parallel where it helps; the owner asked (Dec 5, before sleeping)
to keep working until everything is done. Bug items (20, 2, 3, 3b, 6, 7, 9) get no worker until 18 is installed;
afterwards each is re-checked on the installed build. No build is staged unless the full UI suite passed; no fix
without reproducing his failure; never ask him what a recording holds.

**State.** iPad: `5870bc68` installed (unchanged). Main `e80381a8`.
- **TODO 18 merged** (`d540267e` + fix `a98c7afe`); the iPad A/B (`tools/ab-ipad/`, fixture app
  `Starg.PaintSoftware.ab18`) passes on every axis compared (undo restore not compared: goes to the sweep). **Not
  staged:** waits for the full UI suite on main.
- **Red UI tests:** 33 of 35 fixed on main. **tmp/dec5-landing** (~/PaintWork/PaintApp-dec5-landing): the stroke landing
  through one resampler (`CanvasFilter`, UnlandedInk); PlaycheckGate is load-dependent, confirmed on the full suite run.
- **TODO 40:** steps 1–2 on main (`fc2a3e45`). Step 3 done on **tmp/dec4-inb3** (~/PaintWork/PaintApp-dec4-inb3), **held
  off main**: two UI tests fail by design until steps 4–5, so 3–5 merge together. The arm cross-fades instead of bending
  in the app (`~/PaintWork/dec4-inb3-evidence/arm-sheet.png`); a worker on that branch finds why, then step 4. Liquify
  at *t* is gone (owner, Dec 4): step 5 re-bases local edits only.
- **TODO 11 Liquify:** L1 on main (`52aa9f28`). L2 (the grab) done on **tmp/dec5-liq2**, **held off main**: its per-tick
  commit grows with the gesture (passes 16 ms at a quarter of a 1,500 px stroke, LIQUIFY.md §8.1); L3 (real time) is
  running on the same branch and they merge together.
- **TODO 12 Puppet:** can start (L1 is in); waits for a worker slot.
- **TODO 20** paused per the ruling: `tmp/dec3-order` holds red Multiply tests and BUGS entries.
- `PaintApp-dec3-s18-base` (5e5bf15a) holds an earlier session's uncommitted changes — do not commit or discard.
  `PaintApp-ab-base` and `~/PaintWork/dec4-ab-prep/run-ipad2` stay until 18 closes.

**Next:** landing fix merges → full UI suite on main (iPad 9 sim, 4 clones) → if green, stage on the iPad (verified
Release over `Starg.PaintSoftware`, update `resign_state`) → regression sweep incl. undo restore → re-check the paused
bug items. Beside that: Puppet; TODO 40 steps 4–5; Liquify L3–L6.
Workers run as desktop sessions via the user-level `agent-sessions` mod when started on a turn the owner began;
otherwise as subagents. A session receives messages only between its turns. Pace on the 5-hour window.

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
