# NOTES — TODO 192 wins 1–2, after successor 3 (worker hand-off; delete before merge)

## 1. Goal and done-bar
Brief (Dec 7, successor 3): count what each deferral at `MetalCompositor:694` asked; if the refusal is a fixed
point, fix it on main's code per RENDER §2.12 (a refused plan shrinks or waits, never retries unchanged), red/green
logic test; Debug gate (touched + Metal compositor + bake classes, one simlock run, executed = static); mutations;
ONE interleaved Release HideScene pair branch vs base with idle; bar: never-shown and wrong on branch ≤ base. Fix in
separate commits so it can merge first. Never merge.

## 2. State
- **Fix branch `tmp/dec7-bakeloop`** = `b4615dff` + `3ce8949a` (the fix and its pin), checked out in the base
  worktree `~/PaintWork/PaintApp-dec6-bakewins-base`. Debug: `BakeStripWalkLogicTests` 8/8 (static 8).
- **Branch `tmp/dec6-bakewins`** rebased onto `3ce8949a`; on top: win 1–2's commits, `79e09776` (tile path under
  the plan, planned before its frame grant), the diagnostic `BakeKeepsTheShownPicturesLogicTests` deleted (pbxproj
  ids removed, dup-id check `[]`). Not yet built at this exact tip.
- Evidence `~/PaintWork/dec6-bakewins-evidence/`: `trace_patch.py` (temporary admission trace, never committed),
  `wc-t1-{base,branch}.log` (the counts), `fix1/fix2/bw1` logs, `mutations.sh` + `mutate.py` (M0–M3),
  `baserun.sh`/`branchrun.sh` (Debug build under buildlock + classes under simlock), `hide-pair.sh`.

## 3. Decisions and why
- Cause (counted, both sides identical): `FrameBaker.stripBudget` set the cels' whole pictures aside, found no
  quarter frame beside them and floored the strips at a quarter frame anyway; `PixelOps.rasterizeUncached` then made
  every whole picture one more of which fitted (`pictureFits`), those took the strip's room, the strip's GPU textures
  were refused, and the retry made the identical plan (same `later=27 MiB`, 73 strips, refused at the same chunk).
- Fix: `FrameBaker.stripPlan` → `StripPlan(budgetBytes, keepsWholePictures)`; when wholes + F/4 don't fit, strips
  walk bands and get `room − frame`. `StripedCompositor.keepsWholePictures` (@TaskLocal, carried in
  `PixelOps.parallelMap`) is what `pictureFits` reads. `FrameBaker.composite(_:ceiling:)` is the one bake entry.
- Base for the Release pair = `tmp/dec7-bakeloop` (main + fix), so the pair isolates wins 1–2.

## 4. Dead ends
- A 480² sweep pin: the store's encode asks a fixed ~8 MiB (`FrameBakeStore:313`, `BakeFile.workingBytes`), more
  than the whole room at that size — every room deferred, fix or not. Replaced by the measured HideScene-in-small pin.

## 5. Live hypotheses / open problems
- Whether the fix also removes HideScene's never-shown on the Mac's Release pair: untested at write time.

## 6. Gotchas
- `trace_patch.py --revert` leaves the PLAN line behind in FrameBaker after the fix's rewrite: `git checkout` the
  file after reverting (only when nothing else is uncommitted in it).
- One simulator (BB3234C2): never run two scripts' tests at once — `branchrun.sh` honours `WAITFOR=<label>`.

## 7. Next step
Read `mutations.log` (M0 = main's behaviour must be red; M1 walk ignores the plan; M2 band strips at the floor; M3
carry dropped). Then the gate on the branch, then `hide-pair.sh` (Release builds of both trees first).
