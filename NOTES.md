# NOTES — F6 shot previews (tmp/dec7-f6), PAUSED 2026-12-07 ~22:20 by the orchestrator (Mac overloaded)

## 1. Goal and done-bar
Second worker's brief: fix the likely edit-latency regression (effect-off shown slower on the branch), prove it, finish
the branch, do NOT merge. Done-bar: (1) HideScene A/B main vs branch, interleaved, >= 3 pairs/side, each at >= 20 % idle,
idle recorded; every edit's shown time no slower than main beyond main's own spread, effect-off especially.
**Orchestrator, 22:15: that A/B now runs on the iPad via `tools/ipad-test.sh`, not as a Mac Release A/B.**
(2) per-sweep preview cuts + main-thread time before/after — DONE; (3) logic tests for supersede/cancel/yield,
each mutation-checked — DONE; (4) one Debug gate on own + touched classes, executed = static — DONE; (5) static checks —
DONE; (6) F6 row: replace "Bar 7's sweep in Release: pending; the two Debug pairs …" with the final A/B + idle — TODO;
PERFORMANCE.md line if a figure is added; (7) rebase on origin/main last — TODO (no gate re-run after it).
Every figure labelled MEASURED/INFERRED with idle. Commits end `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## 2. State
Branch `tmp/dec7-f6`, worktree ~/PaintWork/PaintApp-dec7-f6; tip = this NOTES commit, on 4d0061f1 (fix) / 2c5770e6
(instrumentation); base b7f4f5d8 (origin/main is now 99d02f8c — not rebased yet). Nothing running, nothing queued
(both of my Release builds killed: the wedged one by me, the queued one by the orchestrator at the pause).
The Release DerivedData of the branch is STALE (built before 4d0061f1). Base worktree ~/PaintWork/PaintApp-dec7-f6-base
(detached b7f4f5d8, Release build in build/DerivedDataRelease). Simulator DEA53C4B-1EEF-4580-BBB0-9F1DAA65A7DE (mine).
Evidence ~/PaintWork/dec7-f6-evidence: sweepR.txt (void, see 4), gate-fix.log, mutations-latency.txt,
hs-Dbefore.log; scripts copied to evidence/scripts/ (sweepF.sh = the Mac A/B driver, hsrun.sh, logic.sh, gate.sh,
mut.sh + m1–m4.py — the mutations M1–M4).
Done on 4d0061f1: ShotPreviewLogicTests 11 (3 new); gate Debug 56 executed = 56 static, 55 pass, 1 red =
CanvasPresentationLogicTests.testNoSystemMenuIsDeclaredOverTheCanvas (main's Scene3DBar Menu red, fixed on main by
d6a2e37c); dup-id [], plutil OK, check-scheduling-seam clean. Mutations M1 JobKey UUID → supersede red; M2 no
context.checkpoint → yield red; M3 whole write in withPeak → nothing-held red; M4 `left = 0` → byte-for-byte red.

## 3. Decisions and why
- Cause: the preview path is MEASURED small (Debug, per sweep, before: 7 snapshots 3.8 ms main total, max 1.17 ms,
  O(cels); 1 cut 6.4 MB; ~0.7 s R3 active; 0 give-backs ignored. After, gate run 39.7–48.8 % idle: 7 snapshots 2.0 ms,
  max 0.40 ms; 6 submitted/6 started/1 landed; 1 cut, 0 cloned, 6444 KiB; run 11955 ms, parked 11788 ms ≈ 167 ms
  active; 0 unparked). The effect-off gap is INFERRED regime noise: base splits tdb g1001 (3.72–3.79 s) vs g0011
  (5.03–7.31 s); every branch run was g0011 (5.68–6.28 s), inside base's g0011 range.
- Fixed anyway (rule 5 hazard): the writer held a 2x-level withPeak (~50 MB) across its checkpoints, and
  Job.checkpoint ignores give-back → now each picture streams through 1 MiB (`ShotPreviewFile.cut`), nothing held at
  a checkpoint. JobKey by projectID so a newer save supersedes. No "quiet" gate added: ruling is "written on save" and
  the data show 1 cut per sweep.
- Not fixed, filed in BUGS (INFERRED): checkpoint ignores give-back (main's scheduler); a save's snapshot can sweep a
  change before the canvas does (cleanFramesOnDisk's syncDirty).

## 4. Dead ends
- **Tonight's Mac Release A/B (sweepR.txt, incl. effect-off) is void: overloaded Mac** (load 213, 7 sims, 25 GB swap;
  orchestrator's ruling). Do not cite its figures.
- Debug HideScene pairs don't count for timing (rule is Release; one ended at 11 % idle).
- Release builds wedged twice at ~7 s CPU in 70 min (swap) — don't queue Mac Release builds while the Mac is loaded.

## 5. Live hypotheses / open problems
- Whether effect-off differs at all on the iPad (the regime split may not exist there). Unproven.
- Budget high-water 939.9 MiB > 888 in the first worker's bench, mostly the editor-bake phase; not attributed to F6.
- Nothing calls `ShotPreviewRenderer.request` until F7.

## 6. Gotchas
- `test-without-building` reuses the last bundle: rebuild after any source change (ipad-test.sh builds itself).
- HideSceneUITests is a UI class: ipad-test.sh refuses it unless `IPADTEST_ALLOW_UI=1` — check it writes nothing to
  Photos first. Its `spv:` print exists only on the branch.
- The `spv:` field on canvas.host = snapshots, snapMs, snapMax, submitted, started, landed, cut, cloned, KiB, runMs,
  parkMs, unparked.

## 7. Next step
When resumed: `git fetch origin && git rebase origin/main`; then the A/B on the iPad, interleaved base↔branch ≥ 3 pairs:
`IPADTEST_ALLOW_UI=1 tools/ipad-test.sh -only-testing:PaintSoftwareUITests/HideSceneUITests` from each worktree
(sandbox off). Put the figures in the F6 row's "Bar 7's sweep in Release: pending" sentence, delete NOTES.md and
commit, delete sim DEA53C4B, `git -C <main> worktree remove ~/PaintWork/PaintApp-dec7-f6-base`, prune evidence to
the A/B table, report with `BRANCH: tmp/dec7-f6`.
