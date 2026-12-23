# Handoff

## Resume here — sprint, resumed by Kevin Dec 23, 3:00 pm Eastern

**Kevin:** *"yup continue. Its a sprint."* And at 3:41 pm: *"after 4pm and the agents return, thats the handoff point."* So start no new
worker after these; when they have all reported, bring this file up to date and stop. No iPad install was asked for, and the iPad still runs 2a190970.

**Running since 3:05 pm** (sessions started from the orchestrator; briefs in their first message, shared rules in ~/PaintWork/dec23-sprint/WORKER.md):

| Session | Branch | Job |
|---|---|---|
| a5-3d, local_04c07bc5 | tmp/dec19-a5 | On today's main at 538ff100, fixes for the two expected reds written; scoped tests running 3:36 pm, no result seen yet |
| zoom-v4, local_fc746e79 | tmp/dec19-sharpzoom | On today's main at c4a91b91, worker reports the 25 Debug classes green; left: before and after pictures, Release |
| distort-cap, local_c4a0c666 | tmp/dec23-distort | 2a324075: the caption is Duplicate's own reason, not a refusal; the test now says so and checks the key and Undo. Final run pending |
| hide-bake, local_9eeb95e0 | tmp/dec23-hidebake, cut from sharp zoom at 5941619a | 538ba756 untested; resumed 3:38 pm. Near 350k tokens, so expect a handoff to a fresh worker from its NOTES.md |
| save-safety, local_9931b841 | tmp/dec23-saves | The two top BUGS.md entries: a project swapped for an older copy |
| review-3d, local_e8dbe39d; review-zoom, local_e5549db7; fix-audit, local_968bd049 | none, read only | Findings in ~/PaintWork/dec23-sprint/: review-3d.md, review-zoom.md, fix-audit.md. Judge both reviews before those branches merge |

Sharp zoom merges before hide-bake, whose own commits then move with `git rebase --onto origin/main 5941619a`. The 3D and zoom
branches both change CanvasView.swift: whichever merges second is rechecked against the first. If this session was cut off, read each branch's log and NOTES.md.
**Usage (Kevin, Dec 23):** the weekly reset at 4 pm clears the 5-hour window too, so spend everything before it, then pace again.

**Merged Dec 22, about 2:15 am:** the drawing fixes, the saved-project fixes and the memory work. Tested as f5b39691; only records changed
above it. Fast Debug and Release: 6,423 static = run each, 6,418 passed, 5 usual skips. Play check 2 of 2, app peak 1,096 MiB. Seven UI classes in
Release: 39 run, 32 passed, 7 skips that need hand-staged packages.

| Not merged | Where | State |
|---|---|---|
| **Sharp zoom (V4)** | tmp/dec19-sharpzoom at 0560a10b, on origin, PaintApp-dec19-sharpzoom | **Built and green in Debug:** 448 of 448 over 25 classes, 28 new tests proven red. Never run: Release, the iPad, any timing, the full tiers. Based on 242202f1, so rebase first. Its NOTES.md section 7 has the rebase and test commands; a fresh agent, not the old session (~355k tokens) |
| **3D controls (A5)** | tmp/dec19-a5 at 2f88b234, PaintApp-dec19-a5 | Does not compile: Scene3DGizmoLogicTests.swift:18 and :159 miss the `from` argument. 317 tests never run, two are expected reds. `bash ~/PaintWork/dec19-a5/lane.sh` builds and runs them |

**Next, in order:** 1. 3D A5. 2. Sharp zoom, rebased onto main. Judge two visible
changes on screen before it merges, with pictures for Kevin if they show: edges uncovered during a pan or pinch stay soft until the view stops, and a
frame step while zoomed in shows soft, then sharp (both were crisp or refreshed before). 3. Hide's bake, 269 walks against a limit of 200 (BUGS.md; the lead is a
picture still held by FrameBakeStore's write). 4. Distort's mode caption on a keyframed drawing (BUGS.md). Items 3 and 4 fail on main
too and **block an install**. TODO.md has the rest of the queue.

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
