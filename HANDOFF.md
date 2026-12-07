# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 7, 2026 (~1 am Toronto)

**Pacing (owner).** Pace on the 5-hour window only: ~95 % at each reset until **Wed Dec 9, 4 pm Toronto**. The weekly limit
is not a stop. When it hits, the owner spends a banked reset and restarts this session. Never stop starting workers because
the weekly limit is near.

**Merged Dec 6–7:** seam fix; 3D E4 and H2; film F2, F3, F4a, **F4b** (`c59bb688`: sound rows, clip move/crop/split/delete,
volume and fades; mutations M1–M12 red); Liquify L4–L7; **TODO 190** (`3ca1e72b`: the live pair answers an edit the bake
has not caught up with; effect-off one pair; HideScene ×3 wrong 0, walks ≤ 4); buildlock split (one Release, one Debug slot);
simlock exits on TERM.

**Release fast tier batch 3** runs on 83f96f04 (`~/PaintWork/PaintApp-batch`, `~/PaintWork/batch3-evidence/run.sh`, progress in
`progress`): fast tier, then LayerPanelControlsUITests, AddMenuUITests, LiquifyRasterUITests, SoundImportUITests and
PlaycheckGateUITests (Liquify's playcheck rerun). F4b and 190 landed after it: the next batch covers them. No install before both.

**Workers running (Agent subagents; each writes NOTES.md in its worktree if cut off):**
- 3D A1, `tmp/dec7-a1`: rebased on 3ca1e72b, builds, 165/166; its cold-start UI test fails 3/3 after a kill and reopen (figure
  not redrawn; once the project missing from the gallery). Worker finding the cause (suspect: save/load vs F4a/F4b).
- Move lift/set-down off main, `tmp/dec7-movelift`: the four test fixes, UI class, mutations, rebase.
- TODO 192 bake wins, `tmp/dec6-bakewins`: NOT mergeable (never-shown 5–8 vs 0–1). The first lead is refuted (memos are
  `charged: false`); the live one: the branch's bake band-walks and never lands the shown frame. Walk-count test
  `BakeKeepsTheShownPicturesLogicTests` on both worktrees. Base worktree, simulator BB3234C2 and evidence are its.
- iPad tier `tmp/dec6-ipadtest` (6bc2a856): needs the iPad unlocked and awake (maybe Developer → Enable UI Automation).

**Owner, Dec 7 ~3:40 am Toronto (before sleep):** install on his iPad without waiting **if playcheck and the timed sweep
are green on that exact commit** (check the profile, report what went in); the iPad is set up as a test machine
overnight (charger, unlocked, Auto-Lock Never): use it through `tools/ipad-test.sh` for 192's quiet A/B and the
Liquify device kills (BUGS). Never touch his installed app's data or the iPad's settings.

**Owner rulings Dec 6–7** (in TODO): Liquify lift allows vector strokes and a second Liquify; an edit's latency scales with
its area, never the canvas; `.soon` declined; lip sync (195) on hold for his research.

**Next:** F6 (needs the viewport ruling); V2 after bakewins; 3D A2 after A1; F7 and later; the paused bugs 2, 3, 3b, 6, 7, 9
after the install.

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
