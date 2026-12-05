# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 4, 2026 (late night, Toronto)

**Owner rulings in force (TODO.md top):** the scheduler and memory manager first; the Mac is not assumed quiet — merge on
correctness gates, an A/B gates staging only; **the iPad is the quiet testbed, A/B in two interleaved pairs** (Dec 4);
run overnight until weekly usage runs out (reset Dec 10), in parallel where it helps. Bug items (20, 2, 3, 3b, 6, 7, 9)
get no worker until 18 is installed; afterwards each is re-checked on the installed build. No build is staged unless the
full UI suite passed; no fix without reproducing his failure; never ask him what a recording holds.

**State.** iPad: `5870bc68` installed (unchanged). Main `6978093d`.
- **TODO 18 merged** (`d540267e`, squash of 108 commits; fast tier 5,897+4 Release, playcheck GREEN). **Not staged:** the
  iPad A/B (`~/PaintWork/dec4-ab-prep/run-ipad/summary.md`; device driver `ab-ipad.sh` signs builds as fixture app
  `Starg.PaintSoftware.ab18`, gallery untouched) won every peak and notices but lost steady play/scrub memory (+123–176 MiB),
  plain bake (+13 %) and refusals in scrub/fill/edit. Worker on **tmp/dec4-s18fix** (~/PaintWork/PaintApp-dec4-s18fix)
  fixes those, re-runs the iPad A/B and stages if it passes; it also moves ab-ipad.sh into tools/. Base worktree
  `~/PaintWork/PaintApp-ab-base` (5e5bf15a) is the A/B base.
- **Red UI tests:** 20 of main's 35 fixed and merged (`00cdcae0`; Select panel and colour wheels were real layout bugs).
  Worker on **tmp/dec4-red15** (~/PaintWork/PaintApp-dec4-red15) takes the 15 left (TODO "Red or untriaged UI tests").
- **TODO 40** (interpolation rebuild): **tmp/dec4-inbetween** — engine core and InbetweenEngineLogicTests committed
  (head 1dfaf4eb, NOTES.md there); its worker waits on its fast tier. Steps 3–8 (docs/INTERPOLATION_V2.md §7) next.
- **11 Liquify / 12 Puppet:** specs final with owner rulings (docs/LIQUIFY.md, docs/PUPPET_WARP.md); build after 18 stages.
- **TODO 21 + 21b merged** (`2a1fb19a`, 21b Dec 4; not on the iPad yet: they ship with the next staged build): a
  recording holds the whole scene by reflection, every frame's bake bar, the lasso/Move selection, per-cel element
  counts and the undo stack; read one with `tools/recording-scene.py`. Snapshot main share 0.10 ms flat (MEASURED, sim).
- **TODO 20** paused per the ruling: `tmp/dec3-order` holds red Multiply tests (`LivePairCut.overHost`, b0d95791) and
  BUGS entries; simulator "dec3-order" shut down, kept. Re-check after 18; his stack comes from the next recording.
- `PaintApp-dec3-s18-base` (5e5bf15a) holds an earlier session's uncommitted changes — do not commit or discard.

**Next:** finish 18 (gate twice incl. under load, A/B better everywhere on sim and iPad — warn the owner before a device
run takes over his screen — regression sweep, full UI suite) → merge → full UI suite on main → rel.sh stage → re-check
the paused bug items → then TODO's "Remaining work" list (Liquify, puppet warp are the first features).
Workers run as desktop sessions via the user-level `agent-sessions` mod (not in this repo) when started on a turn the
owner began; otherwise as subagents. A session receives messages only between its turns. Pace on the 5-hour window.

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
