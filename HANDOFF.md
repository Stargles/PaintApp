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

**Install gate.** Batch 5 (Agent worker "Batch 5: gates on main", `~/PaintWork/batch5-evidence`, worktree
`PaintApp-batch`, base build `PaintApp-batch5-base`) found 05146ec7's Release fast tier RED with three deterministic reds
on main from A2/A3 ("Camera to View" phrase uppercase; `scene3DLiveView` has no minificationFilter; Scene3DBar declared a
SwiftUI `Menu`). Fix on `tmp/dec7-batch5` (044962c1 so far) — **merge it, then the candidate is main head + fix**: Release
fast tier, playcheck, and the timed sweep (HideSceneUITests on the iPad via `tools/ipad-test.sh`, interleaved vs installed
916effab and pre-scheduler 5e5bf15a). Install only if playcheck AND the sweep are green on that exact commit. Also open:
HideSceneUITests failed at setup once ("layerPanel.row.2" not found) — the worker is triaging; a Move UI test
(`testMoveWithNoSelectionLiftsWholeLayerAndCommits`) flakes 1 in 2 on main.

**Workers running (Agent subagents, ~4:20 pm):** batch 5 (above; its fix branch `tmp/dec7-batch5` b93cb995 also files
"UI classes through ipad-test.sh die at the .tests app's launch" — proved the owner's app is never launched; logic classes
and in-process benches still run on the iPad); 3D **A4** successor (`tmp/dec7-a4` c8fe52cc: built, landing-signal fix
in; iPad Release scrub 1.56 ms / play 0.44 ms max span, one cold 9.98 ms first `makeFrameRecipe` on main to warm off
main, pin, re-run on the iPad, then merge); film **F6** (`tmp/dec7-f6`, testing). **Test rules (TESTING "Who runs what",
d2e508ee):** workers gate once, Debug, own classes, no clones; the batch runs the full tier; ≤ 2 simulator workers while
one times — V3 waits for a slot.

**Next:** the install; V3 and V5 (now unblocked; V3 Opus, V5 beside it, disjoint files); BUGS: effect-phase GPU strip
overdrafts (`MetalCompositor:694/696`), the Scene3DSession after-Done flake, Liquify's unadmitted CPU fallback, the
set-down exposure; the paused bugs 2, 3, 3b, 6, 7, 9 after the install.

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
