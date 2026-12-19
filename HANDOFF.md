# Handoff

## Resume here — Dec 19

From the main checkout, read AGENTS.md and CLAUDE.md, verify the worktrees and commits against
origin/main, then read TODO.md. Keep one build or simulator run at a time. The owner uses this Mac too.

- Dec 14 fixes to flicker, Move corners, Clear and Duplicate reached main at 3fa4464f. The iPad still
  has e84295da per resign_state (same app as 2a190970). Keep ~/PaintWork/dec14-flicker until the iPad check and
  ~/PaintWork/ship-2a190970 for the installed build. The last Release fast run had two existing failures
  (BUGS.md, MemoryBudget and Scene3DLayer). Playcheck passed. No new install requested.
- **TODO 40, Dec 19.** Both profiles and Hard Interpolation Test 1 are covered in 39931337. Shared
  edges meet more closely and new hatching fades in (9dfd7499). All 169 focused Debug checks passed.
  Some hair and tooth outlines still change abruptly. Strong local motion evidence in a single ink colour
  is required. See docs/INTERPOLATION_V2.md. Keep ~/PaintWork/dec9-interp-recs, dec19-curves (final/,
  *-clean.png), dec19-turn (clean-owner*.json) and dec19-transition (final/, *-fade.png and fade-owner*.json)
  until the artist has tried Timing on the iPad.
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
- **Dec 19 third batch.** Manual Record My Actions saves the opening project and committed edits.
  Manual shares can contain art and audio. The 90 s automatic log is unchanged. Confirmed 300 cels,
  two edits and rejection of a missing last revision (3f0bced0). Focused Debug 213 passed after the
  Stop scroll correction, one opt-in skip. ~/PaintWork/dec19-recorder has real reconstruction proof.
  b4bf6388 makes disposable serial workers smaller by opting in on their own UUID (TESTING.md).
  Do not use the option for Playcheck, speed comparisons or ship runs.
- **Final verification on 3f0bced0.** Both fast tiers matched 6,369 IDs. Five skipped and two known
  failures each. Both passed alone in Debug. The allocator premise failed again in Release. Release
  Playcheck 2/2, changed UI 6/6, broader group 10 passed and one opt-in autosave skip. All four
  interpolation benchmarks passed. The two profiles and turn produced 182, 163 and 160 preview pictures
  with two document passes each. See ~/PaintWork/dec19-batch3/NOTES.md. No full UI or iPad run.
- **Running Dec 19.** TODO 40 A/A. tmp/dec19-warp owns live drawing corrections and the saved
  project upgrade. Check especially repeated Reproject, ambiguous redrawn lines, library adoption
  and a damaged file during the upgrade. tmp/dec19-fingers is verifying the simpler arm drawing.
  tmp/dec19-v0 is measuring approaches to the 16k viewport. Use one native job at a time. See the
  respective NOTES and ~/PaintWork/dec19-{warp,fingers,v0}. tmp/dec19-a5 replays the prior branch
  with the original worktree kept intact. Check its camera and posing gestures after this batch.
  TEST_OVERHAUL step 5 waits for device
  fast tests. Later work includes V4, 3D A5, F6, reorder and memory rows 3–4.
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
