# NOTES — dec7-tools (timed tool sweep), paused by the orchestrator for usage pacing (Dec 8 ~00:40)

## 1. Goal and done-bar
Brief: a UITest timing every tool from touch to the **correct** picture on a Test1-shaped scene; a Release interleaved
A/B/C (origin/main vs pre-scheduler `5e5bf15a` vs `916effab`), ≥ 2 runs a side, each run starting ≥ 20 % idle with idle
at start and end recorded; table of every action, flag main slower than 5e5bf15a beyond its spread; first-pass cause per
regression (walks, r1late, budget refusals from the census fields); each regression a BUGS.md entry (MEASURED, idle);
table in PERFORMANCE.md; class added to TESTING.md's timed sweep. **Do not fix regressions.** Gate: one Debug run
(executed = static), pbxproj duplicate-id check, `plutil -lint`, `python3 tools/check-scheduling-seam.py`, rebase on
origin/main last. Orchestrator merges; do not merge.

## 2. State
- Branch `tmp/dec7-tools` in `~/PaintWork/PaintApp-dec7-tools`, 2 commits on 8dda5e64 (`c42d68cc`, then the flag0 fix).
  Files: `PaintSoftware/Debug/ToolSceneSeed.swift` (seed, `-uiTestSeedToolScene`), one call in
  `Views/CanvasSizePickerView.swift`, `PaintSoftwareUITests/ToolLatencyUITests.swift`, pbxproj (ids C7A3E91D…/A2D94F6B…).
  origin/main has moved (tooling/HANDOFF commits only) — rebase last.
- Base trees (detached): `~/PaintWork/PaintApp-dec7-tools-b5e5` (5e5bf15a), `-b916` (916effab), seed+test grafted,
  **their UI-test Sources phase trimmed to PaintUITestCase.swift + ToolLatencyUITests.swift** (timing-only trees; app target
  untouched). All three Release-built (main in `build/DerivedDataRelease`, bases in `build/DerivedData`).
- Simulator `dec7-tools`, UDID in `~/PaintWork/dec7-tools-evidence/udid`. Delete at the end.
- **Nothing running.** The run chain was stopped on the orchestrator's pause (Dec 8 ~00:40): r1-main and r1-b5e5 done,
  r1-b916 killed mid-run (its files partial — ignore), round 2 never started. Evidence:
  `~/PaintWork/dec7-tools-evidence/r1-{main,b5e5}.{log,meta,toolscene,xcresult}`.
- **Orchestrator ruling (Dec 8):** tonight's simulator numbers are provisional at best (the Mac hit load 213 and swapped);
  do not spend more simulator runs. **The A/B is redone on the iPad**, A/B/A/B, this tree vs the 5e5bf15a base, labelled
  "iPad, quiet", once BUGS.md's "UI classes through tools/ipad-test.sh die at the .tests app's launch" is fixed (another
  worker has it). 916effab is dropped from the iPad A/B unless the orchestrator asks.
- The class writes nothing to Photos (checked: no Photos API in the test or the seed; screenshots are XCTAttachments).
- Debug proof: `debug4` run executed 1 test of 1 static (`ToolLatencyUITests`, 1 func test), red on its own wrong-picture
  asserts (fill, Move) — that red is the finding, not a broken harness. The flag0 fix came after; it is in all Release runs.

## 3. Decisions and why
- Scene = Kevin's Dec 7 recording: folder [active, HSV-graded (visible), lower heavy 536/240/1224/646/267 strokes,
  upper heavy 569 + one 3,418-cel over frames 2–4 + bare], 6,900 strokes, 5 frames, current frame 3, onion **off**
  (his recording; a new doc has it on — the test taps `timeline.onionSkinToggle`). Effect kept visible (heavier path).
- Seed clears the undo history it made (`history.removeAll()`): otherwise a stray Undo takes the seed's add-layer steps
  apart and the scene vanishes (happened in debug2).
- Probes in the paper's clear middle band; Select's panel covers paper y ≳ .5 and the timeline y ≳ .75 (landscape iPad 9),
  so the Move block is at y .42 and Select/Move are judged on `aboveTheBand` probes (flag0 excluded: under Select's rail).
- Cut eraser is timed on the thin pen line (a Cut on the wide band is closed by its round caps); Erase mode on the band.
- `xform:` scale is the absolute display scale: pan/zoom use it relative to the reading at fit.
- "wrong" = post red (active over the layers above), bare not red, or this frame's flag not red (active layer missing).
- `run-one.sh` waits ≤ 40 min for ≥ 20 % idle, records idle at start/end. `table.py` builds the markdown table + flags.

## 4. Dead ends
- A test-target Release WMO compile of all 663 files took ~60 min under load; trimmed bases build in ~10 min.
- Closing Select's panel before drawing the loop ends selection mode (it is a panel toggle) — don't.
- Pen probe as "dark" failed: the default nib reads anti-aliased grey; thin probes accept grey.

## 5. Live findings / hypotheses — provisional: simulator (r1 only, Release, idle main 28.7→60.8 %, 5e5bf15a 64.3→58.7 %)
- **pen-undo** main 2.20 s shown vs 5e5bf15a 0.29 s (the owner's bug, the other worker's); also eraser/fill/liquify undos
  and other-layer-undo 1.75–2.8 s on main — undo in general looks ~2 s slower to show. Needs r2 + 916effab to rank.
- **Move: active layer missing** while the Move box is up on main (move-lift w19, move-drag w42: the band and this frame's
  flag go white; only the lifted piece draws). 5e5bf15a: move-lift wrong 0. Wrong picture on main only → BUGS entry.
- **fill-tap**: wrong (active layer drawn over the layers above, grade gone) for 30 s on **both** main and 5e5bf15a →
  pre-existing, not a regression; still BUGS-worthy (check BUGS.md for an existing entry first).
- 5e5bf15a could not bake all 5 frames in 600 s (bar 0-1|3-4); its pen-stroke "never" — read its samples before trusting.
- r1-b5e5's toolscene stops after move-drag (test likely stopped at an `exists()` setup assert — read its log's error).

## 6. Gotchas
- Base trees lack `tools/buildlock.sh`/`simlock.sh`: call `~/PaintWork/PaintApp-dec7-tools/tools/*.sh` by path.
- zsh: `$c:P` is a path modifier — write `${c}:path` in `git show`.
- `readField` returns `?(<whole label>)` when a field is absent; the test maps it to `-` (bases lack many counters).
- Screenshots are landscape images rotated in the xcresult export; export with `xcrun xcresulttool export attachments`.

## 5a. Measured so far, per tool — provisional: simulator, one run a side (shown / settled s; w = wrong readings)
main vs 5e5bf15a: layer-select-other 0.36/1.89 vs 0.39/1.94; layer-select-back 0.33/1.76 vs 0.31/1.81; tool-to-eraser
0.27/1.55 vs 0.32/1.64; tool-to-brush 0.27/1.52 vs 0.32/1.65; pen-stroke 0.30/6.57 vs never; pen-undo 2.20/6.64 vs
0.29/4.88 w2; pen-redo 1.99/3.34 vs 13.96/15.26; eraser-cut 1.97/4.79 vs 8.59/9.96 w19; eraser-cut-undo 2.15/5.10 vs
8.35/9.70; eraser-erase 2.03/6.17 vs 5.81/7.08 w15; eraser-erase-undo 2.80/5.79 vs 6.44/7.78; fill-tap never w94 vs
never w91; fill-undo 0.37/6.40 vs 6.34/7.63 w18; select-rectangle 0.38/1.71 vs 0.51/1.86; move-lift 0.35/never w19 vs
0.45/3.64; move-drag never w42 vs never w0. Main only (base run stopped after move-drag): move-done 7.38/never,
move-undo 2.08/4.99, liquify-drag 2.03/4.84, liquify-undo 2.78/5.76, tool-liquify-to-brush 0.26/1.61,
other-layer-stroke 0.58/6.77, other-layer-undo 1.75/7.97, frame-next 0.28/1.52, frame-previous 0.44/1.81,
scrub-two-frames 0.56/2.05, pan 0.29/1.63, pan-back 0.34/1.63, zoom-in 0.50/1.80, zoom-out 0.35/1.70.
**Remaining on the base:** move-done, move-undo, Liquify and its undo, the other-layer stroke, frames, scrub, pan, zoom.
5e5bf15a's bake did not finish in 600 s (bar 0-1|3-4), so its early figures race its bake; on the iPad give the base the
same bake wait and read whether it finished.

## 7. Next step
**Resume on the iPad** (only once the .tests launch fix is on main; ask the orchestrator; the iPad must be unlocked):
```bash
cd ~/PaintWork/PaintApp-dec7-tools && git fetch origin && git rebase origin/main     # brings the launch fix
B=~/PaintWork/PaintApp-dec7-tools-b5e5; cp tools/{ipad-test.sh,buildlock.sh,simlock.sh} $B/tools/   # base predates them
# A/B/A/B, `top -l 2 -n 0 -s 2 | grep "CPU usage" | tail -1` before and after each; copy build/ipad-test/ out after each
CONFIG=Release IPADTEST_ALLOW_UI=1 tools/ipad-test.sh -only-testing:PaintSoftwareUITests/ToolLatencyUITests       # A (main)
(cd $B && CONFIG=Release IPADTEST_ALLOW_UI=1 tools/ipad-test.sh -only-testing:PaintSoftwareUITests/ToolLatencyUITests)  # B
```
The base also needs the launch fix if it is in the app or runner, not only in the script: read the fix before running B.
`ipad-test.sh` builds in its own tree (`TREE=$(dirname $0)/..`) and replaces `build/ipad-test/` every run. Feed the TOOLSCENE
lines to `table.py` (rename the copies `r<N>-main.toolscene` / `r<N>-b5e5.toolscene`, with a `.meta` holding the idle).
Then, as before:
`python3 ~/PaintWork/dec7-tools-evidence/table.py pen-undo move-lift` once all six `.meta` have `rc=`; then BUGS.md
entries, PERFORMANCE.md §43 table, TESTING.md timed-sweep line (`ToolLatencyUITests` beside HideScene), gate checks,
delete NOTES.md, `git fetch && git rebase origin/main`, report. Cleanup: delete simulator, base worktrees, evidence.
