# NOTES — TODO 40 steps 1–2 (new in-between engine), tmp/dec4-inbetween

Worker hand-off. Temporary: delete this file (and commit the deletion) before the branch merges.

## 1. Goal and done-bar
Steps 1 and 2 of docs/INTERPOLATION_V2.md §7: `Engine/Inbetween/` value types (no UI, no scheduler) ported from the
Dec 4 prototype, plus logic tests. Done = fast tier green Debug and Release with the new tests in it, mutation-checked,
committed, NOT merged. Do NOT touch Job.swift, MemoryBudget, CelContentPicture, CanvasManager+Interpolation.swift,
InterpolationEvaluator, DerivedCelContent or the existing Interpolation tests; don't remove the old engine.

## 2. State
DONE, not merged. Worktree `~/PaintWork/PaintApp-dec4-inbetween`, from origin/main 3c0a672b. Nothing running; the
worker's simulator and DerivedData are deleted.
- Fast tier, MEASURED 2026-12-04, Debug and Release each: 5913 tests, 5909 passed, 0 failed, 4 skipped (xcresult).
  The 23 `InbetweenEngineLogicTests` are among them. UI tier not run (nothing in the app calls the engine).
- Mutations, each restored, each red: wipe→cross-fade 5; colour rule in LineMatcher 5, in InkLines grouping 1, in
  held strokes 3; still-line pinning 2; guide offset 3.
- pbxproj duplicate-id check `[]`.

## 3. Decisions and why
- **Keys exact (engine fix).** Strokes were taken apart in the smooth line's frame and rebuilt from the solved
  samples' frame: up to 14 px off at their own key. `StrokeCarrier.frame/normals` is now the one frame for both.
- **Normals read ±2 samples** (`tangentSpan`): with ±1 the re-sketched torso strayed 3.19 px (bar 3) on a 57 px rigid
  tail; ±2 gives 2.68 (±3 2.28, ±4 2.02; scores unchanged). Smallest span that clears the bar.
- **A recoloured stroke is not held** (engine fix): it showed A's colour at key C.
- Arm scores 4.46 now (prototype and scores.tsv 4.8): the exactness fix. Test expects 4.5 ±0.3; the rest are scores.tsv.
- "Never more than ~15 % faint at every t" (§8) is not true of the cube away from the middle (its side faces fade, R2:
  26 % at t 0.3, as §12's text says). Test: 0.3…0.7 on the other scenes, t 0.5 only for the cube.
- Predecessor's: namespace `enum Inbetween`; dead prototype paths dropped; determinism sorts; engine not thread-safe.

## 4. Dead ends
- Test files first added to pbxproj beside the app sources: path must be the bare filename in the UI-test group.
- Bit-for-bit equality between two engine runs fails in the last digit (Accelerate sparse solve): compare to 1e-6.
- Winning back the scrub cost of the exactness fix: one sqrt instead of two in `frame`, and `@inline(__always)`, each
  measured no gain. The cost is the unit frame per point; dropping it would change the in-between shapes.

## 5. Open problems
- Scrub per step is slower since the fix, MEASURED (swiftc -O on the Mac, interleaved A/B, 50cb81f2 → HEAD):
  100 strokes 0.12 → 0.19 ms, 1000 strokes 1.1 → 1.8–1.9 ms. Generate unchanged (31 ms, 184 ms).
  Not measured on an iPad.
- Run-to-run last-digit noise could in principle flip an exact cost tie in `LineMatcher` (not observed).
- docs/INTERPOLATION_V2.md §3/§12 still quote the prototype's arm 4.8 and torso 2.9 (not edited).
- graphify report not refreshed.

## 6. Gotchas
- `print()` from a test shows in a serial xcodebuild log; the bench is also an XCTAttachment.
- Standalone `swiftc -O` harness: Deform/{Lattice,ARAPRegistration,ARAPInterpolation,DeformFactorization}.swift +
  Inbetween/*.swift + InbetweenSceneFixtures.swift + a main.swift.

## 7. Next step
Orchestrator: delete this file, commit, rebase on origin/main, then merge per CLAUDE.md.
