# NOTES — TODO 190, worker 3 (current; delete in the final commit, per ~/.claude/CLAUDE.md)

## 1. Goal and done-bar
Brief: root-cause the remaining edit time (one edit = at most one walk of each changed/uncached leaf; a memo an
answer needs is not evicted while it runs); state the cost vs SCHEDULER.md; complete `HideSceneUITests` (reorder,
effect-on Undo row readable, panels off the probes); gates (mutation incl. fix 1, fast tier Debug+Release with
xcresult = static count, at-risk UI classes + layers/sandwich/effects/playback, playcheck Release GREEN, bar-6 gate
assertion, pbxproj `[]`); docs TODO 190/20, BUGS, PERFORMANCE (MEASURED, CPU idle, interleaved A/B). No merge/push.

## 2. State
- `tmp/dec5-hide` rebased on origin/main `aae8f869`. Fixes A (`VectorRenderCache.pinning` in
  `StripedCompositor.composite` for answers), B (`LivePairRebuild.isStale`), C (`FrameBaker.holdsPictureOfTheDocument`
  gate in `updateSandwich`) committed with logic tests and sweep assertions (pair walks ≤ 4/edit; a pair asked for
  hide-grade/opacity/blend/effect-off). Trace removed (re-add from run7/run8 notes if needed).
- run8 (A–C, Release, 66 % idle): hide-layer 1.19, hide-grade 3.54, opacity-down 1.03, blend 2.43, effect-off 5.78,
  effect-on-undo 0.37 (all shown s); reorder unreadable (graded row dragged → its settings bar) — now drags the
  active row above the graded one; effect-on-undo taps row 0 after the clock starts (`then:`).
- Evidence `~/PaintWork/dec5-hide-evidence/`: run7-trace.log (+ .t190 raw, run7.t trimmed). Sim 9F1D4414.
- Read the unified log: `xcrun simctl spawn <udid> log show --style compact --start "<time>" --predicate 'eventMessage CONTAINS "T190"'`.

## 3. Root causes (MEASURED run7, Release, Mac sim; walk of 4142 strokes 3.0–3.9 s, 2762 strokes 2.05 s here)
A. **The pair evicts its own leaves.** Striped composite (4 strips of 1258 rows under the texture budget) admits
   each strip's peak; the one budget evicts LRU `.unlikely` memos first = the layer memos this pair just walked (hosts
   blanked at rest, so unpinned). Next strip re-walks them: pair 7571 ms walked the 4142-stroke layer twice; 9085 ms
   pair walked the 2762 one twice.
B. **LatestWins runs the stale pre-warm to the end.** select-other's pair (7.0 s, nobody sees it) occupied the R1
   lane; hide-layer's pair queued behind it (`r1last` wait 0 hides that wait — LatestWins submits only after landing).
   Rule 4 says stale work is cancelled.
C. **Most edits get no pair at all**: `pairWaitsForTheBake && wholeShowsFrame != nil` blocks the rebuild after the
   budget took the hidden pair, so hide-grade / blend / effect-off / opacity wait for the R3 bake (6.5–14 s).
D. Bake churn (settled time only): frame 2's R3 bake runs 70-row strips (72 strips; windowed walks ~1 s each since
   R3 has no room for a whole picture) and returns nil after ~3 s, again and again (ok=0) — refused part-way?

## 4. Dead ends
- Probes x 0.7 under the layer rail; blend rows with options open read `da` (closed inside the edit now).
- effect-on-undo `da`: Undo with the graded layer selected reopens its HSV settings bar over the paper → reselect row 0
  first (untimed).

## 5. Open
- D's cause (refusal vs cancel) unproven. Eraser under a visible effect unchecked.

## 6. Gotchas
- Release build-for-testing ~20 min. `walks:` counts every canvas-sized walk, light (2-element) layers included.

## 7. Next step
Debug fast tier + mutation (A via BakeStripWalkLogicTests' new test, B via SandwichPresentationLogicTests, fix 1,
`leavesLeftOutOfThePicture`, `laterWorkIsOutranked`); Release build; HideScene interleaved with base; UI classes;
playcheck; gate assertion; docs. Remaining cost per edit = one walk of each leaf evicted at rest by R2/R3 + ~1 s
composite (sim). Beyond: keep the shown frame's leaf memos `.soon` (memory trade — owner question), GPU composite.
