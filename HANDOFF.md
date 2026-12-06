# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 6, 2026 (~noon Toronto; owner back ~1 pm)

**Owner rulings in force (TODO.md top, AGENTS.md bars 6–7 and "Words"):**
- **No regressions, and better.** Before any install, run the full UI suite (bar 6) AND the timed sweep (bar 7).
- **Pace each 5-hour window to ~95 % until the weekly limit runs out** (owner, Dec 6). The weekly limit resets Wed Dec 9
  21:00 UTC.
- Never ask him what a recording holds. Decisions go through AskUserQuestion. Keep AGENTS.md lean: rules in 1–3 lines.
- While he is away, start workers with the Agent tool, setting model AND effort. `start_session` is refused on turns
  he did not begin.
- **The Mac's two simlock slots are the bottleneck.** Runs have queued 1–3 h. Brief workers to:
  - mutation-check on macOS xctest copies;
  - take one slot, once, for the gate;
  - never raise SIMLOCK_SLOTS.

**State.**
- iPad: **`c7cbdde9`, installed Dec 5.**
- Merged Dec 6:
  - R8 rigid in-betweens; Puppet P1–P5; 191 (interpolate bar on the bottom dock); Generate speed
  - the three design docs
  - E1 3D core; **F1** sound core (`4bc5c88a`); **F5** film model (`04206035`); **V1** tile store (`19daf988`)
  - **190's first fix** (`0f2b366f`): pinned layer pictures, stale pairs cancelled
  - **E2+C1** CPU renderer and mannequin (`0672560b`)

**Running (Agent workers):**
- **190 next** (`tmp/dec6-pair`): fix the two wrong live pairs (BUGS.md), then reinstate the pair for edits the bake has
  not caught up with, timed on HideScene. Edits are still 4–18 s against the 100 ms R1 bound (PERFORMANCE §40).
  Keeping memos `.soon` (~95 MiB a layer) is measured only; that trade is the owner's call. The install waits for this,
  then the timed sweep and full suite.
- **E3+H1** rig and hand (`tmp/dec6-e3`): rig done; being sent back to fix the hand proportions. It rebases with
  `--onto origin/main d9ddeed8`.
- **193** HUD profiler (`tmp/dec6-hud`), **194** brush floor (`tmp/dec6-brushfloor`), **11** Liquify L4–L6
  (`tmp/dec6-liq4`): code done, gates queued on the slots.

**Owner to answer:**
- FIGURE_3D Q1 (look) and Q2 (draw style); pictures in `~/PaintWork/dec6-3d-evidence/`, already sent to him.
- The layer panel's "Bake" (TODO 131): rename to Convert to Drawings?
- After 190 next: the memo-residency memory trade.

**Next to start:**
- V2, PictureSource. Its precondition, 190 merged, is met; it still waits for the sweep.
- Film F2–F4. 3D E4 (Metal parity) and H2 (HandFit).
- TODO 192's ranked wins (PERFORMANCE §39), after 190 next.
- The Puppet playcheck phase. BUGS: Move lift/set-down on main; check-scheduling-seam.py fails on main.
- The paused bug items (2, 3, 3b, 6, 7, 9), after the install.
- Small: F1's SoundClip/SoundTrack are MainActor-isolated, so the film code warns. Mark them `nonisolated`.

**Keep (do not touch):**
- `PaintApp-dec3-s18-base`: an earlier session's uncommitted changes.
- `PaintApp-ab-base`, `~/PaintWork/dec4-ab-prep` and `PaintApp-dec5-hide-base` (5e5bf15a): pre-scheduler bases for the
  sweep.
- `tmp/dec3-order`: TODO 20's red tests.
- `~/PaintWork/dec5-hide-evidence`: BUGS.md cites it.

Release staging is `~/PaintWork/release/rel.sh`; make `~/PaintWork/PaintApp-rel` at the commit first.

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
