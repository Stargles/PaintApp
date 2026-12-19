# Handoff

## Resume here — Dec 19

From the main checkout, read AGENTS.md and CLAUDE.md, verify the worktrees and commits against
origin/main, then read TODO.md. Keep one build or simulator run at a time. The owner uses this Mac too.

- Dec 14 fixes to flicker, Move corners, Clear and Duplicate reached main at 3fa4464f. The iPad still
  has e84295da per resign_state (same app as 2a190970). Keep ~/PaintWork/dec14-flicker until the iPad check and
  ~/PaintWork/ship-2a190970 for the installed build. The last Release fast run had two existing failures
  (BUGS.md, MemoryBudget and Scene3DLayer). Playcheck passed. No new install requested.
- **TODO 40, Dec 19.** See the new quality and speed goals there. tmp/dec19-curves owns the native lane.
  60f584b0 reproduced both failures. The 15a706b3 fit keeps lips, collar and hair intact. First comparisons
  shown to the owner (~/PaintWork/dec19-curves/*-aligned.png). Check the 54–55% tooth and jaw transition,
  live gestures, older fixtures and speed. Keep ~/PaintWork/dec9-interp-recs and tmp/dec9-interp
  (091c69c0, rejected by the owner despite better ink counts). tmp/dec19-turn owns Hard Interpolation Test 1,
  which the owner called out separately. Show its full motion before merging.
- **Test loop.** Step 2 split simulator and device tests (a95224bd). Static counts and gate fixtures passed.
  The gate now accepts one full run and one cumulative rerun of the failed classes and all classes covering
  a fix (42330984). Review coverage per changed file. See docs/DEVICE.md and ~/PaintWork/dec19-rerun-fixture.
  Real runs, timing savings and pinning the gate remain unverified. Resume tmp/dec19-launch from NOTES.md
  after interpolation frees the Mac. The step 9 static review found no safe deletions. ab213a84 compares
  all 46 steps with the installed source and the 24 usable historical pairs. See ~/PaintWork/dec19-sweep.
  Pin both Python companions with the gate before staging a build. Never rerun the failing graft on the iPad.
- **Queue after those.** Integrate tmp/dec9-testO4 (3ac5e30c, fast tiers Debug and Release) and resume
  tmp/dec9-v5 (16k canvas, read NOTES.md, keep the RasterLandingBench graft). Then Path icon,
  ordinary onion in Interpolate, Liquify and Puppet on in-betweens, recorder, slim simulators,
  further test overhaul, 3D A5, F6, reorder and memory rows 3–4. TODO.md holds the full list.
- **Machine.** Run the orchestrator ledger and check usage. Verify pm-watch and the sim reaper are alive,
  arm tools/orchestrator/alert-wait.sh. Watch CPU idle and swap. Read docs/TESTING.md before any tests
  and docs/DEVICE.md before device work. Tell the owner once on a Touch ID lapse, continue other work.
  On a new Xcode sign-out check ~/PaintWork/.state/xcode-signout-<time>.txt first (docs/RESIGN.md).
- Projects live under Files on the iPad, outside the container. Rebuild from recording evidence, never
  ask for project files. Keep PaintApp-dec3-s18-base, PaintApp-ab-base, PaintApp-dec5-hide-base,
  PaintApp-dec7-tools-b5e5, tmp/dec3-order and ~/PaintWork/release/rel.sh.

## How to work (owner rulings, 2026-11-27)

- Global rules in `~/.claude/CLAUDE.md` bind every session (pacing: see above — the owner's latest word);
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
