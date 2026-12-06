# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 6, 2026 (~5 am Toronto; owner asleep until ~1 pm)

**Owner rulings in force (TODO.md top, AGENTS.md bars 6–7 and "Words"):**
- **No regressions, and better.** Before any install: the full UI suite (bar 6) AND the timed sweep (bar 7).
- **Pace each 5-hour window to ~95 % until the weekly limit runs out** (owner, Dec 6); weekly resets Wed Dec 9 21:00 UTC.
- Never ask him what a recording holds. Decisions go through AskUserQuestion. Keep AGENTS.md lean (rules in 1–3 lines).
- While he is away, start workers with the Agent tool (model AND effort); `start_session` is refused on turns he did
  not begin.

**State.** iPad: **`c7cbdde9` installed Dec 5.** Merged since: R8 rigid in-betweens (`0b4d6fc0`), Puppet P1–P5
(`fb3d79a8`), the three design docs (VIEWPORT_RENDER, FILM_AND_SOUND, FIGURE_3D).

**Running** (sessions unless marked):
- **190** hide-layer fix, `tmp/dec5-hide` ("TODO 190 successor 3"): top priority; then the timed sweep, full suite, install.
- **191** interpolate bar → bottom dock, Guide → Path, Convert to Drawings: `tmp/dec6-dock`.
- **40** Generate speed (1,000 strokes 7.3 s → ~1 s, pictures unchanged): `tmp/dec6-gen`.
- **11** Liquify L4–L6 successor: `tmp/dec6-liq4` (owner: a stroke during the lift draws at once and lands after).
- **193** perf-HUD profiler: `tmp/dec6-hud`, finishing its gate.
- **192** compositing/bake survey (measure, rank into PERFORMANCE.md): `tmp/dec6-bake`.
- **31 E1** 3D engine core (Agent): `tmp/dec6-e1`. **28/30 F1** sound core (Agent): `tmp/dec6-f1`.

**Waiting on the owner (ask at 1 pm, AskUserQuestion):** VIEWPORT_RENDER §6 Q1–Q7, FILM_AND_SOUND §8 Q1–Q12,
FIGURE_3D §13 Q1–Q13 (Q1/Q2 answered from C1's pictures; Q11's "Rasterize" is "Convert to Drawings" per AGENTS
"Words"). Steps that wait on no answer: viewport V0/V1, film F1/F2, 3D E1–E4/H1/H2.

**Open, not started:** Puppet's playcheck phase (failed once, "pin dragged the piece down", cause unseen); BUGS: raster
Move lift/set-down and vector re-map on main; the paused bug items (2, 3, 3b, 6, 7, 9) re-checked after 190's install.
**Keep (do not touch):** `PaintApp-dec3-s18-base` (uncommitted changes of an earlier session); `PaintApp-ab-base` and
`~/PaintWork/dec4-ab-prep` (pre-scheduler base for the sweep); `tmp/dec3-order` (TODO 20's red tests). Release staging:
`~/PaintWork/release/rel.sh` (make `~/PaintWork/PaintApp-rel` at the commit first).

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
