# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 7, 2026 (~2:10 pm Toronto)

**Pacing (owner).** Pace on the 5-hour window only: ~95 % at each reset until **Wed Dec 9, 4 pm Toronto**. The weekly limit
is not a stop. When it hits, the owner spends a banked reset and restarts this session. Never stop starting workers because
the weekly limit is near. In practice the Mac (8 cores, 0–20 % idle with three simulator workers) limits pace, not usage.

**Merged Dec 7:** 192 wins 1–2, the bake strip-plan fix, Move lift, TODO 190, F4b, 3D **A1, A2** (`648d693d`: orbit ≤ 1.2 ms
on main on the iPad; main no longer poses the figure) and **A3** (`9d788cf8`, posing), the iPad tier + its device fix
(`8517cbc3`), **playcheck memory** (`05146ec7`: app peak 1,134 MiB vs 1,165, two greens), **V2** (`dc8ba801`,
`PictureSource`, 173 digests byte-identical), playcheck's compile under buildlock (`3270d494`).

**Installed (Dec 7, ~7 pm): d2adfd87** — 1.0.43 (3809), profile expires 2026-12-13T01:21Z, `resign_state` names
`~/PaintWork/device-d2adfd87-Release-202612060121`. Gates on b93cb995 (same app code): Release fast tier GREEN 6,253 = 6,253;
playcheck GREEN (app peak 1,134 MiB); simulator sweep better than the old 916effab on every edit, 0 wrong pictures, but slower
than pre-scheduler 5e5bf15a on reorder and effect-off shown (`~/PaintWork/batch5-sweep-table.md`) — the reorder worker is on
it. Merged since: 3D **A4** (3f39fa42; iPad 9 Release every mint ≤ 3.06 ms) — not yet through a batch's tier/playcheck/sweep.
Open: the Move UI test flakes 1 in 2 on main; HideSceneUITests can fail at setup ("layerPanel.row.2") under load.

**Workers running (~7 pm):** **V3** tiled vector leaves (`tmp/dec7-v3`, gated, Release A/B queued); **V5** tiled raster cels
(`tmp/dec7-v5`, beside V3, merges after it); **F6** successor (`tmp/dec7-f6`: its Release A/B showed effect-off shown
5.7–6.3 s vs main 3.7–7.3 s — suspected the per-save preview cut; fixing, then merge); **reorder/effect-off** successor
(`tmp/dec7-reorder`: keep the shown frame's leaf pictures through other frames' bakes; Release A/B decides). Test rules:
TESTING "Who runs what" (d2e508ee). Installs on the iPad are pre-authorized by the owner — the orchestrator runs them.

**Next:** batch 6 on main once F6/reorder merge (fast tier, UI classes, playcheck, sweep; covers A4); F7 (the film screen —
must fix F6's uninterruptible decode and assemble-on-main first); timing the tools in the sweep; BUGS: the iPad .tests
launch, effect-phase GPU strip overdrafts (`MetalCompositor:694/696`), the Scene3DSession after-Done remainder, Liquify's
unadmitted CPU fallback, the set-down exposure; the paused bugs 2, 3, 3b, 6, 7, 9 (now unblocked by the install).

**Owner, Dec 7 ~3:40 am Toronto (before sleep):** install on his iPad without waiting **if playcheck and the timed sweep
are green on that exact commit** (check the profile, report what went in); the iPad is set up as a test machine
overnight (charger, unlocked, Auto-Lock Never): use it through `tools/ipad-test.sh` for 192's quiet A/B and the
Liquify device kills (BUGS). Never touch his installed app's data or the iPad's settings.

**Owner rulings Dec 6–7** (in TODO): Liquify lift allows vector strokes and a second Liquify; an edit's latency scales with
its area, never the canvas; `.soon` declined; lip sync (195) on hold for his research.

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
