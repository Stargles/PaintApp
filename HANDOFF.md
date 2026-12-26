# Handoff

## Resume here — Dec 26

Kevin reaffirmed the whole queue. His target is a checkpoint and stop at the reset around
Dec 26, 7 pm Eastern. The live Codex weekly meter currently shows Jan 1 instead. See TODO.

Kevin resumed work and requested an iPad install when ready. TODO 20 and 32 hold both
new reports. Verified 1.0.43 (4126), e84295da, identical app code to 2a190970. The
Dec 25 recording is now in ~/PaintWork/dec26-recordings. It shows zooming out just
after drawing, not the already baked case. No layer change in this recording.

Distort is testing its nine mutations. Saves prepared 811e66e3 to restore the two
BUGS entries pending proof. tmp/dec26-order starts at b26aff5c. Sharp zoom is now
at c0409818, with the Release strip-walk class green on rerun. Resolve the original
failure with the bake work. One native run at a time. Worker brief in
~/PaintWork/dec26-queue/WORKER.md. All six ship checks still needed on the candidate.

## Dec 23 checkpoint

The Dec 23 pause ended on Dec 26. Main had moved only in the records on Dec 23.

**Three readers are done;** their reports are in ~/PaintWork/dec23-sprint. **Both reviews found faults, so neither branch merges as it is.**
Findings are traced by reading, not seen on screen: each needs a red test first.

| Branch (worktree PaintApp-…) | State when handed off, 4:10 pm | Before it merges |
|---|---|---|
| tmp/dec19-sharpzoom, e0521a68 | On today's main. Debug 448 of 448, Release UI 11 of 11, Release logic 273 of 274: the red was `BakeStripWalkLogicTests.testAPictureAlreadyStanding…`, its rerun is in ~/PaintWork/dec23-zoom/release-stripwalk.out. The two visible changes were never filmed | **review-zoom.md 1 to 6.** Worst: with an adjustment layer selected before the last edit has baked, the other layers vanish (1), and a pan then leaves the old view up (2). One fix for both: ask once more for the whole picture when a part is refused for the document |
| tmp/dec19-a5, 1cb8c2d9 | On today's main, compiles. First runs in ~/PaintWork/dec23-a5: 1 logic and 4 UI reds; the logic one is green since. Fix for the blank page after Done is in, its UI tests have not run | **review-3d.md 1 to 11.** Worst: rings unusable edge-on, which is the starting view (1); deleting the live 3D layer leaves its controls up (3); tapping Brush does not leave 3D (4); one finger orbits wrongly on a turned canvas (2) |
| tmp/dec23-distort, 1294ecbf | The app was right: the caption is "Duplicate can't stamp a keyframed drawing yet." Test narrowed to that sentence. Debug 37 of 37 | The nine-mutation run |
| tmp/dec23-hidebake, b7abddd6 | Holder found: the ring's top-up read a frame still waiting to be baked. Fix and room rule in. Debug: 286 logic tests passed, run stopped before its end | Mutations, UI classes, all of Release. Merges after sharp zoom: `git rebase --onto origin/main 5941619a tmp/dec23-hidebake` |
| tmp/dec23-saves, 6e155964 | One place decides ready, not available, needs a newer app, damaged. **Tests and fix written, never compiled: nothing reproduced yet** | Red run first, then green, mutations, pictures of the two new tiles |

**Next, in order:** 1. Distort (tests only). 2. Saves. 3. Sharp zoom with its review fixed. 4. Hide's bake on top. 5. 3D with its review fixed;
it and sharp zoom both change CanvasView.swift, so recheck the second. Then one fast tier in Debug and Release on the lot.
Each worktree's NOTES.md has the exact next command. Workers past ~350k tokens or idle over an hour are not resumed: brief a fresh one.
**How to resume cheaply:** the five sessions were told at 4:06 pm to commit, bring NOTES.md up to date and stop. All are large (213k to 369k
tokens), so do not wake them: start one fresh session per branch whose brief is "read ~/PaintWork/dec23-sprint/WORKER.md and the
worktree's NOTES.md, then continue at its next step" plus, for sharp zoom and 3D, its review file. Start Distort and Saves first; they
are the closest to done. Start no more than three at once: four cold starts cost about 24 % of a 5-hour window.

**Merged Dec 22, about 2:15 am:** the drawing fixes, the saved-project fixes and the memory work. Tested as f5b39691; only records changed
above it. Fast Debug and Release: 6,423 static = run each, 6,418 passed, 5 usual skips. Play check 2 of 2, app peak 1,096 MiB. Seven UI classes in
Release: 39 run, 32 passed, 7 skips that need hand-staged packages.

**Before any iPad install:** the full UI suite on the exact app code, the iPad gate (docs/DEVICE.md) and Next 3 and 4. Of the full suite, 230 of 664 tests
ran on 242202f1: 222 passed, 7 opt-in skips, 1 red (Distort's caption). Two clones overload this Mac; use one simulator in batches
(~/PaintWork/dec21-combined/early-ui.py, whose stop time is hard-coded and needs changing).

**Decided, so nobody undoes it**
- An old project is read in its old format when opened, and written in the new one at its next save. Nothing is converted at launch, and Backups
  and Trash are never rewritten: the launch conversion could put an older version over a live project (~/PaintWork/dec21-saves/REPORT.md).
  AGENTS.md's one-shot repair rule says otherwise. Kevin has been asked (TODO 40); read-on-open stands unless he says no.
- Going back to an older build still loses a project saved in the new one to Recently Deleted for 7 days. Old builds cannot be changed.
- A pasted copy taking a deleted line's bend is left as is (BUGS.md).
- The two CuttingModesUITests reds of Dec 21 came under memory pressure. The live cut preview passed 2 of 2 with and 2 of 2 without the memory changes.

**Traps met on Dec 21 and 22**
- Rebasing gave the merged drawing work new ids, so never take a merge-base with it. Bring over only what each branch added after its fork:
  A5 `git rebase --onto origin/main e4e5ce07 tmp/dec19-a5`, sharp zoom `git rebase --onto origin/main 242202f1 tmp/dec19-sharpzoom`.
- tmp/dec21-reds (on origin) holds the hide-bake fix that was tried and reverted, 708b48e9. Delete it with that bug.
- Opus 5.6 workers come only from `start_session` (model omitted), and over Remote Control only on a turn Kevin starts. The Agent tool's `opus` is 5.5.
- Individual agents, never workflows, even when a session mode suggests one. At most two heavy jobs; read swap before starting another.
- Usage: land on 99 % at the 5-hour reset. His other sessions share the limit under the same rule, so re-read before each start.
- The evidence hook reads the whole command text: a command that names a ship folder and also contains a delete word is refused, even inside a
  heredoc. simlock takes only simulators named `paint-worker-<uuid>` as disposable.

**Keep until Kevin has tried Timing on the iPad (TODO 40):** ~/PaintWork/dec9-interp-recs, dec19-curves, dec19-turn, dec19-transition.
**Keep for the installed build and comparisons:** ~/PaintWork/ship-2a190970, dec14-flicker, release/rel.sh, and the worktrees PaintApp-dec3-s18-base,
PaintApp-ab-base, PaintApp-dec5-hide-base, PaintApp-dec7-tools-b5e5, PaintApp-dec9-base, with tmp/dec3-order and tmp/dec7-a5.

**Scripts worth reusing,** in ~/PaintWork/dec21-combined: `fast.sh Debug|Release`, `playcheck.sh` and `ui-release.sh` (each needs TREE_DIR=<worktree> and a
simulator id in the file `udid`; the old simulator is deleted, so make a new iPad 9 one), `ids.py` (static against run counts), `WORKER.md` (lane rules for a brief).
**Gate evidence:** ship-f5b39691 covers main's app code. The guard keeps ship-242202f1 until sharp zoom is rebased and ship-4e840494 until tmp/dec21-reds is
deleted; then delete both.

**On resuming:** start from main. `git fetch`, `git worktree list`, check usage and the orchestrator ledger, see that pm-watch and the sim reaper are alive, arm
`tools/orchestrator/alert-wait.sh`. Read docs/TESTING.md before tests and docs/DEVICE.md before device work. Projects live under Files on
the iPad: rebuild from recordings, never ask Kevin for project files.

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
