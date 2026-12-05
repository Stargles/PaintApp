# NOTES — TODO 40 steps 1–2 (new in-between engine), tmp/dec4-inbetween

Worker hand-off. Temporary: delete this file (and commit the deletion) before the branch merges.

## 1. Goal and done-bar
Build steps 1 and 2 of docs/INTERPOLATION_V2.md §7: `PaintSoftware/Engine/Inbetween/` value types (no UI, no
scheduler) ported faithfully from `~/PaintWork/dec4-interp-research/proto/Lines.swift`, plus logic tests. Done =
fast tier green (TESTING.md command, own simulator via tools/simlock.sh) with the new tests in it, Debug and
Release; commits on tmp/dec4-inbetween; NOT merged. Report: what's built, scores vs prototype, timings, mutation
results, divergences. Do NOT touch Job.swift, MemoryBudget, CelContentPicture, CanvasManager+Interpolation.swift,
InterpolationEvaluator, DerivedCelContent, existing Interpolation tests; don't remove the old engine.

## 2. State
Worktree `~/PaintWork/PaintApp-dec4-inbetween`, branch `tmp/dec4-inbetween` from origin/main 3c0a672b; see `git log`.
Committed: Engine/Inbetween/{InbetweenGeometry, InkLines, LineMatcher, RigidInk, StrokeCarrier, InbetweenGuide,
InbetweenEngine}.swift and PaintSoftwareUITests/InbetweenSceneFixtures.swift (the five scenes, colour face, cube
middle key, scaling scene, score, faintShare). **Not yet in project.pbxproj** (test target needs the 7 engine files +
fixture + test file added by hand; app target auto-includes). Never built with xcodebuild yet; compiled and run with
swiftc only. Nothing running. No simulator created yet.

Standalone harness (outside repo): `/private/tmp/claude-501/s/401815758668/scratchpad/harness/main.swift` (may be
wiped; trivial to recreate). Build:
`swiftc -O -o interp $W/Deform/*.swift $W/Inbetween/*.swift <worktree>/PaintSoftwareUITests/InbetweenSceneFixtures.swift main.swift`
with `W=<worktree>/PaintSoftware/Engine`; `./interp scores` / `./interp time`.

MEASURED (swiftc -O, Mac 32–45 % idle): scores thick 2.41, arm 4.75, ball 3.42, face 3.39, face+colour 1.38,
cube 11.87, cube vs short turn 2.86, cube+middle key 5.29 — all = scores.tsv to 0.1 px. Timings (best of 3):
generate 12.9 / 31.4 / 189.6 ms, scrub 0.02 / 0.12 / 1.32 ms per step at 10 / 100 / 1000 strokes (prototype:
15 / 43 / 295 ms; 0.13 / 0.30 / 2.0 ms). Lines 5/6, 5/5, 5/5; pairs 5 — same as prototype.

## 3. Decisions and why
- Namespace `enum Inbetween`; helpers are static (`Inbetween.dist/len/lerp/...`) to avoid colliding with the private
  CGPoint `length`/`distance(to:)` in MotionGrouping.swift / CanvasManager+OpenLasso.swift. Only `+ - *` operators
  on CGPoint are module-wide (none existed on main or any tmp/* branch, checked).
- Dead prototype paths dropped: artist drag hints (R3 made colour the link; colour hints only steer the prior, and
  `stayPut` is then always true), layoutRefine (LAYOUT_LAMBDA=0), GUESSES, CORNERS/splitAtCorners, MIX_TURNS,
  fade/cut hand-over styles, naive unmatched fade, pairEmb/pairRes lattice-per-pair path (useInkSolve always true).
- Round-2 prior still uses a per-piece lattice sheet (`PieceSheet`, Lattice + DeformFactorization) — it changes
  matching, so kept. Its Interpolator is built only when nothing matched (`Ride.free`), the prototype's fallback.
- Determinism added (prototype iterated Dictionaries): sorted `hits` in line grouping, stable candidate sort, sorted
  edges/neighbours in RigidInk, sorted pieces in guide attach. Scores unchanged.
- `Handover` struct holds R1/R2 windows (0.4–0.6 wipe, 0.03 seam, 0.2–0.45 out, 0.55–0.8 in) — tunable (§7 step 8).
- Output `frame(at:)` = all A strokes then all C strokes, per-point opacity; held C copies at opacity 0.
- Engine is not thread-safe (owns DeformFactorization); documented.

## 4. Dead ends
None yet. Two init errors fixed: closures capturing `self.pieces`/`self.guides` before full init — copy to locals.

## 5. Live hypotheses / open problems
- Guide (R4: prototype 3.4 px on guide_ball), still arm (R7: 2.9 px re-sketched / 0.5 px copied, 2 held, 1 pinned)
  and hand-over faint shares (face 8 %, cube-first-half 15 % at t=0.5) are NOT yet re-measured on the port. Proto
  code for them: proto/main.swift modes `guide`, `still`, `handover` — port into the tests.
- xcodebuild of the app with the new files not yet done (expect clean; watch for operator ambiguity warnings).

## 6. Gotchas
- Build worktrees outside ~/Desktop; xcodebuild needs the Bash sandbox off; wrap in tools/simlock.sh; own simulator.
- Test target compiles app sources a second time: add each Engine/Inbetween file (full path) + test files to
  project.pbxproj (PBXFileReference, PBXBuildFile, group, the UI-test PBXSourcesBuildPhase near line 3071) with
  fresh random 24-hex ids; run TESTING.md's duplicate-id check. No `@testable import`.
- No wall-clock assertions; bench prints only (TESTING.md).

## 7. Next step
Write `PaintSoftwareUITests/InbetweenEngineLogicTests.swift`: scene scores within ±0.3 of scores.tsv (thick 2.4,
arm 4.8, ball 3.4, face 3.4, face+colour 1.4, cube 11.9, cube-short 2.9, middle key 5.3); keys exact at t=0/1;
24 strokes → 1 line; ball/ground two lines; colour never joins/matches across; one-colour = same as colour off;
held stroke unmoved full strength; re-sketched torso stray < 3 px; wipe/fade never both mid-way, ≤15 % faint;
unmatched opacity monotone; guide centre on guide + unguided pieces unchanged + timing; print-only bench 10/100/1000.
Add to pbxproj, run the fast tier Debug + Release, mutation-check (break wipe, colour rule, pinning, guide offset).
