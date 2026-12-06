# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 5, 2026 (evening, Toronto)

**Owner rulings in force (TODO.md top, AGENTS.md bar 7):**
- **No regressions, and better.** Before any install: the full UI suite (bar 6) AND the timed sweep (bar 7). The sweep
  drives every tool and one-tap stack edit on a Test1-shaped scene, times touch-to-correct-picture against the
  installed build and the pre-scheduler base, and compares the pictures. His first minute on 18 found TODO 190.
- **Interpolation is rigid first** (INTERPOLATION_V2 §12 R8).
- **Pace each 5-hour window to ~95 %** until Wed Dec 9; then never over 100 %.
- Never ask him what a recording holds. Decisions go through AskUserQuestion.

**State.** iPad: **`c7cbdde9` installed Dec 5** (TODO 18 + Liquify L1–L3 + Puppet P1–P2/P4 + landing fix). Main has
moved on (interpolation step 6, docs).
- **TODO 190 (top):** hiding Layer 7 (HSV effect, above the active layer) on Test1 took 11 s, then flashed the active
  layer on top (TODO 20's symptom). Worker on `tmp/dec5-hide` (~/PaintWork/PaintApp-dec5-hide). Recording and scene in
  `~/PaintWork/dec5-hide-evidence/`.
- **TODO 40:** steps 1–6 merged (guides `1a6a4dce`; owner: span scope, rename to "Path"). R8 rigid first in progress
  on `tmp/dec5-rigid` (successor worker; predecessor's NOTES.md there). The 2048 outline drop is root-caused and fixed
  on that branch. Then step 8 (polish).
- **TODO 191:** the interpolate bar moves onto the bottom dock (`bottomDockCard`, like Move/Select), bespoke chrome
  removed, Guide → Path. Starts after R8 merges.
- **TODO 12 Puppet:** hollow pins and live ants on `tmp/dec5-puppet5` (worker running); P3 raster and P5 next.
- **TODO 11 Liquify:** L1–L3 merged; L4–L6 next.
- **The timed sweep (bar 7 / 18 (d)):** starts after 190 merges, then the paused bug items (2, 3, 3b, 6, 7, 9) are
  re-checked on the installed build.
- **Keep (do not touch):** `PaintApp-dec3-s18-base` (5e5bf15a) holds an earlier session's uncommitted changes.
  `PaintApp-ab-base` and `~/PaintWork/dec4-ab-prep` are the pre-scheduler base for the sweep. `tmp/dec3-order` holds
  TODO 20's red tests. Release staging script: `~/PaintWork/release/rel.sh` (make `~/PaintWork/PaintApp-rel` at the
  commit first).

**Next:** merge 190 → the timed sweep → install only if the full suite and the sweep both pass. Merge R8 → 191. Puppet
P3/P5. Liquify L4–L6. Workers run as desktop sessions via the agent-sessions mod (Agent tool with model AND effort);
messages reach a session only between its turns.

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
