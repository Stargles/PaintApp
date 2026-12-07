# NOTES — F6 shot previews (tmp/dec7-f6), handoff 2026-12-07 ~17:15

## 1. Goal and done-bar
Brief: F6 = preview level written on save (Q7), `ShotFrameSource` (token-checked, a V2 `PictureSource`), R3 headless
re-render of stale shots, level as data (`ShotPreviewLevel.monitor`), bytes in `DiskLedger`. Done-bar: mutation-checked
logic tests, MEASURED headless peak within MemoryBudget, HideScene A/B main vs branch as interleaved pairs at
>= 20 % idle (Release, per TESTING "Who runs what"), one Debug gate on the touched classes with executed = static,
the static checks, the FILM_AND_SOUND F6 row and TODO state. Do NOT merge.

## 2. State
Branch `tmp/dec7-f6`, rebased on origin/main b7f4f5d8; this NOTES commit is the tip. Worktree ~/PaintWork/PaintApp-dec7-f6.
DONE: code, 8 ShotPreviewLogicTests, 14 mutations all RED (evidence/mutations.txt), gate 843 executed = 843 static
(reds = main's three known: Camera to View phrase, scene3DLiveView filter, Scene3DBar Menu), bench (gate.log SHOTPREVIEW
line), static checks clean, docs row filled.
RUNNING: `scratchpad/sweepR.sh`, PID 69770 (Release HideScene A/B). Output: ~/PaintWork/dec7-f6-evidence/sweepR.txt,
runs in hsR-<side>-<pair>.log, builds in sweepR-build-*.log, DerivedData build/DerivedDataRelease in each worktree.
Base worktree ~/PaintWork/PaintApp-dec7-f6-base is detached at origin/main b7f4f5d8 (Release build done 17:01).
Simulator: DEA53C4B-1EEF-4580-BBB0-9F1DAA65A7DE (mine). Evidence: ~/PaintWork/dec7-f6-evidence.

## 3. Decisions and why
- Q7 as the owner answered: Keep Baked Frames is three-way Off / Previews (default) / All Frames; old bool on → All Frames.
- Preview file = a byte copy of the bake file's level tiles (PSPV); equals the shot's own bake at that level by construction.
- Holds are clonefiles counted once; a save hands the live preview set into the staged package (no re-cut).
- Token checked twice (set folder name + file header); stale is never shown.
- `FrameBaker.topUpRing` reports idle with ringLookahead 0 — headless bake hung forever without it.
- HeadlessShotBake starts with `noteDocumentChanged()` — `kick()` alone sweeps nothing.

## 4. Dead ends
- Debug HideScene pairs (sweep.txt) do not count: the rule is Release, >= 20 % idle; branch pair 2 ended at 11 % idle.

## 5. Live hypotheses / open problems
- Budget high-water 939.9 MiB > 888 total, mostly in the editor-bake phase (headless phase +4.6 MiB over the save's 893.5).
  3 refusals over the whole bench, not attributed to a phase. Not proven to be F6's; the editor bake is main's code path.
- Nothing calls `ShotPreviewRenderer.request` until F7; the decode is not checkpointed inside; assemble runs on main.

## 6. Gotchas
- Release builds take ~40 min on this Mac when busy (17 % idle); buildlock allows one Release build at a time.
- `test-without-building` reuses the last bundle: rebuild after any source change.

## 7. Next step
Wait for `grep "SWEEP DONE" ~/PaintWork/dec7-f6-evidence/sweepR.txt`; put the Release figures in the F6 row's
"Bar 7's sweep in Release: pending" sentence; delete NOTES.md and commit; `xcrun simctl delete DEA53C4B-…`;
`git -C <main> worktree remove ~/PaintWork/PaintApp-dec7-f6-base`. Do not re-run the gate after a rebase.
