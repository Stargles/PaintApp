# Handoff

## Resume here — Dec 19

From the main checkout, read AGENTS.md and CLAUDE.md, verify the worktrees and commits against
origin/main, then read TODO.md. Keep one build or simulator run at a time. The owner uses this Mac too.

- Dec 14 fixes to flicker, Move corners, Clear and Duplicate reached main at 3fa4464f. The iPad still
  has e84295da per resign_state (same app as 2a190970). Keep ~/PaintWork/dec14-flicker until the iPad check and
  ~/PaintWork/ship-2a190970 for the installed build. The last Release fast run had two existing failures
  (BUGS.md, MemoryBudget and Scene3DLayer). Playcheck passed. No new install requested.
- **TODO 40, Dec 19.** Both profile drawings and Hard Interpolation Test 1 are in 39931337. The near eye,
  nose and jaw now move together. A few lines change abruptly in the hair and teeth around 51–55%.
  Comparisons shown before merge. Focused Debug 168/168 and Release 11/11. Keep ~/PaintWork/dec9-interp-recs,
  ~/PaintWork/dec19-curves (final/, *-clean.png) and ~/PaintWork/dec19-turn (clean-owner*.json) through review.
  The new method uses local motion for well-supported single-colour drawings. See docs/INTERPOLATION_V2.md.
- **Batch verified.** 97e9c266 adds test overhaul step 4. Fast Debug and Release 6,348 each, five opt-in
  skips each. The known 3D timeout in both passed in isolation. The known Release allocator premise still
  fails. Playcheck 2/2 passed. ab1bd661 checks both IDs and rejected incomplete or substituted runs.
  Evidence in ~/PaintWork/dec19-oracles. The full UI suite and physical iPad runs remain for the next ship.
- **Test loop.** Step 2 split simulator and device tests (a95224bd). Static counts and gate fixtures passed.
  The gate now accepts one full run and one cumulative rerun of the failed classes and all classes covering
  a fix (42330984). Review coverage per changed file. See docs/DEVICE.md and ~/PaintWork/dec19-rerun-fixture.
  Real ship timings and pinning the gate remain unverified. Step 6 improved New Canvas and shared
  a launch in the timeline gesture tests (316ca072, TEST_OVERHAUL §2.4). See TODO for the next ship.
  The step 9 static review found no safe deletions. ab213a84 compares
  all 46 steps with the installed source and the 24 usable historical pairs. See ~/PaintWork/dec19-sweep.
  Pin both Python companions with the gate before staging a build. Never rerun the failing graft on the iPad.
- **Dec 19 second batch.** Raster Undo shares unchanged tiles (cf4fdf4d). Full disk preserves the drawing
  and blocks edits with an explanation. V0 and V4 still precede a 16k canvas. Path stays visible on every
  drawing (7bae7184). Interpolate shows ordinary neighbouring onion skins (4cad226f). Fast tiers 6,361
  each, five skipped and the same two known failures each. Only the Release allocator premise failed in
  isolation. Release Playcheck 2/2 including HSV. Five focused Release UI checks passed. No device run.
  See ~/PaintWork/dec19-{v5,path,onion,batch2}. Preserve the Dec 9 base comparison graft.
- **Next batch.** tmp/dec19-transition (9dfd7499) aligns the common outlines and brings new detail
  in gradually. Focused Debug 169/169 including the real drawings. Keep ~/PaintWork/dec19-transition
  (final/, *-fade.png and fade-owner*.json). tmp/dec19-recorder has the native lane for the manual
  recorder. Then tmp/dec19-slim measures disposable simulator overhead. Read the worker NOTES.md files.
  Liquify and Puppet await two owner answers on storing corrections (tmp/dec19-warp, notes only).
  Then further test overhaul, 3D A5, F6, reorder and memory rows 3–4. TODO.md holds the full list.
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
