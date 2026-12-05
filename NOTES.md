# NOTES — TODO 40 steps 1–2 (new in-between engine), tmp/dec4-inbetween

Worker hand-off. Temporary: delete this file (and commit the deletion) before the branch merges.

## 1. Goal and done-bar
Steps 1 and 2 of docs/INTERPOLATION_V2.md §7: `Engine/Inbetween/` value types (no UI, no scheduler) ported from the
Dec 4 prototype, plus logic tests. Done = fast tier green Debug and Release with the new tests in it, mutation-checked,
committed, NOT merged. Do NOT touch Job.swift, MemoryBudget, CelContentPicture, CanvasManager+Interpolation.swift,
InterpolationEvaluator, DerivedCelContent or the existing Interpolation tests; don't remove the old engine.

## 2. State
Worktree `~/PaintWork/PaintApp-dec4-inbetween`, from origin/main 3c0a672b; see `git log`. Committed: engine, fixtures,
`InbetweenEngineLogicTests` (23 tests, 23 passed alone, Debug), pbxproj (duplicate-id check `[]`).
Running: fast tier Debug then Release (scratchpad fast.sh). Own simulator "dec4-inbetween-tests"
(5420E93E-2831-40B0-BFFD-E391F4449413) — delete at the end. Mutation checks not yet run.

## 3. Decisions and why
- **Keys exact (engine fix).** Strokes were taken apart in the smooth line's frame and rebuilt from the solved
  samples' frame: up to 14 px off at their own key. `StrokeCarrier.frame/normals` is now the one frame for both.
- **Normals read ±2 samples** (`tangentSpan`): with ±1 the re-sketched torso strayed 3.19 px (bar 3) on a 57 px rigid
  tail; ±2 gives 2.68 (±3 2.28, ±4 2.02; scores unchanged). Smallest span that clears the bar.
- **A recoloured stroke is not held** (engine fix): it showed A's colour at key C.
- Arm scores 4.46 now (prototype 4.8, scores.tsv): the exactness fix. Test expects 4.5 ±0.3; the rest are scores.tsv.
- "Never more than ~15 % faint at every t" (§8) is not true of the cube away from the middle (its side faces fade, R2:
  26 % at t 0.3, as §12's text says). Test: 0.3…0.7 on the other scenes, t 0.5 only for the cube.
- Predecessor's: namespace `enum Inbetween`; dead prototype paths dropped; determinism sorts; engine not thread-safe.

## 4. Dead ends
- Test files first added to pbxproj beside the app sources: path must be the bare filename in the UI-test group.
- Bit-for-bit equality between two engine runs fails in the last digit (Accelerate sparse solve): compare to 1e-6.

## 5. Open problems
- Run-to-run last-digit noise could in principle flip an exact cost tie in `LineMatcher` (not observed).
- docs/INTERPOLATION_V2.md §3/§12 still quote the prototype's arm 4.8 and torso 2.9 (not edited).

## 6. Gotchas
- `print()` from a test shows in a serial xcodebuild log; the bench is also an XCTAttachment.
- Standalone `swiftc -O` harness: Deform/{Lattice,ARAPRegistration,ARAPInterpolation,DeformFactorization}.swift +
  Inbetween/*.swift + InbetweenSceneFixtures.swift + a main.swift.

## 7. Next step
Read the fast-tier results, then mutation-check (wipe → cross-fade; colour rule in LineMatcher and InkLines; pin
anchor weight; guide offset), each must turn a test red; restore with `git checkout`; delete the simulator; report.
