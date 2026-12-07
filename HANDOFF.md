# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 7, 2026 (~4:30 am Toronto)

**Pacing (owner).** Pace on the 5-hour window only: ~95 % at each reset until **Wed Dec 9, 4 pm Toronto**. The weekly limit
is not a stop. When it hits, the owner spends a banked reset and restarts this session. Never stop starting workers because
the weekly limit is near.

**Merged Dec 6–7:** seam fix; 3D E4, H2, **A1** (`35e126ea`, incl. a deadlock fix: an asker never waits on a lower
class's 3D render); film F2–F4b (`c59bb688`); Liquify L4–L7; **TODO 190** (`3ca1e72b`); **Move lift** (`dc0d6be1`: raster
lift/set-down and Puppet's commit on lanes); **the bake strip-plan fix** (`0a692128`: a refused plan no longer retries
unchanged — main's Metal bake looped at iPad 9 budget and never landed frames); **TODO 192 wins 1–2** (`373342a1`);
the iPad tier `tools/ipad-test.sh` (`47fead77`, proven on his iPad: 55 run, 50 pass, five device reds in BUGS); docs
compaction (`b4615dff`); the "3D" undo-phrase test fix.

**Gates on main.** Batch 4 (b6b87b2b, Release): fast tier 6191/6196, the one real red fixed (`d92632a0`); UI classes
12/12. **Playcheck is RED on the app memory gate** — 1,274 MiB at "effect on and off" and 1,171 at "move" (gate 1,165;
Dec 3 evidence showed 1,304–1,321 there); the play-phase red was a tap lost on a 0 %-idle Mac (BUGS, `b3e483a1`).
Neither the bake fix nor 192 has had a fast tier yet: run batch 5 (fast tier, playcheck, **timed sweep**) before any
install. `tools/playcheck.sh` compiles under simlock, not buildlock — it bypasses the build slots (worth fixing).

**Workers running (Agent subagents; NOTES.md in their worktree if cut off):**
- Playcheck memory, `tmp/dec7-pcmem`: find and fix the effect/move overdraw; two playcheck runs green.
- Liquify on the iPad 9, `tmp/dec7-liqipad`: why four LiquifyGrab tests were jetsam-killed on his iPad (product or
  fixture), and the AppSettings device red; uses `tools/ipad-test.sh` only.
- 3D A2, `tmp/dec7-a2`: the live 3D session (FIGURE_3D §10 A2).

**Next:** batch 5 on main; install if playcheck and the sweep are green; V2 (now unblocked by 192); F6 after V2; 3D A3
after A2; the open BUGS exposure (edits that skip `commitEditsInFlight` vs a pending set-down); the paused bugs 2, 3, 3b,
6, 7, 9 after the install.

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
