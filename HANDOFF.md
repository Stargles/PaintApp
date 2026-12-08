# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 7, 2026 (~10:30 pm Toronto)

**Pacing (owner).** Pace on the 5-hour window only: ~95 % at each reset until **Wed Dec 9, 4 pm Toronto**. The weekly limit
is not a stop (the owner resets it). The Mac limits pace before usage does.

**Capacity is enforced by a hook.** `.claude/hooks/worker-capacity-guard.sh` (PreToolUse on `Agent|mcp__ccd_session__start_session`,
in `~/.claude/settings.json`; loads at session start) refuses a worker while booted sims > simlock slots, ≥3 worktrees run
xcodebuild, memory level < 20 %, load > 3×cores or disk < 10 GiB. Never work around it. Cause (Dec 7 evening): ~10 workers ran
against the three-in-flight rule — 7 booted simulators, load 213, 25 GB swap, disk 90→11 GiB. **Every timing taken that
evening is void**, including F6's effect-off "regression"; re-time on the iPad.

**Installed: d2adfd87** (1.0.43 (3809), profile expires 2026-12-13T01:21Z, `resign_state` → `~/PaintWork/device-d2adfd87-Release-202612060121`).
The owner found it slower than before in his first minute (stroke then undo: undone ink held 1.2 s until the bake) and
"everything is slow"; Liquify updates every ~2 s; 34 canvas-miss flights in `~/PaintWork/dec7-ipad-recs`. It went in with
its sweep RED vs pre-scheduler 5e5bf15a and the tools never timed — a mistake. **Nothing installs until no tool and no
stack edit is slower than 5e5bf15a, timed on the iPad** (`tools/ipad-test.sh`, A/B two pairs).

**In flight (three):** undo fix (`tmp/dec7-undo`); tool sweep `ToolLatencyUITests` (`tmp/dec7-tools`, c42d68cc; simulator A/B vs
5e5bf15a, provisional until the iPad confirms); Liquify 2 s + flight triage (`tmp/dec7-liquify`, base worktree `-liquify-base`). A Move
subagent (`tmp/dec7-movepan`: two fingers together pan, precision only if the second lands ≥ 0.25 s later) is finishing. **UI classes on the iPad** (`tmp/dec7-ipadui`, fresh worker, no simulator): the `.tests` app dies
at launch (BUGS Dec 7); this is what lets the sweep and reorder's HideScene A/B be timed on the iPad.

**Paused (resume one at a time as slots free, fresh from NOTES.md where context is large):** F6 successor (`tmp/dec7-f6`),
reorder/effect-off (`tmp/dec7-reorder`), iPad UI tests (`tmp/dec7-ipadui`), V3 (`tmp/dec7-v3`, gated), V5 (`tmp/dec7-v5`,
82ce0648 + NOTES; re-run RasterResidencyLogicTests …NativeBackedCel…), 3D A5 (`tmp/dec7-a5`, 03f54d58 + NOTES: A5c part 2 —
Move&Rotate/Pose modes, gizmo, Mirror — needs a fresh worker). The owner's Dec 7 3D asks and Add-menu ask are TODO 31.

**Next:** undo + tools + Liquify → batch 6 on main (fast tier once, playcheck, sweep on the iPad; covers A4) → install only
if no red vs 5e5bf15a. Then F7; V3/V5; A5c; BUGS (iPad .tests launch, flaky Move test, effect-phase GPU overdrafts,
Scene3DSession after-Done, set-down exposure, Liquify's unadmitted CPU fallback; paused 2, 3, 3b, 6, 7, 9). Lip sync (195) on hold.

**Keep (do not touch):** `PaintApp-dec3-s18-base` (another session's uncommitted changes); `PaintApp-ab-base`,
`~/PaintWork/dec4-ab-prep`, `PaintApp-dec5-hide-base` (5e5bf15a, the sweep's base); `tmp/dec3-order`;
`~/PaintWork/dec5-hide-evidence`; the dec7 evidence folders the open items cite. Release staging: `~/PaintWork/release/rel.sh`.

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
