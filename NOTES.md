# NOTES — TODO 40 R8 "rigid first" (worker hand-off, delete before merge)

## 1. Goal and done-bar (brief's words)
Ball/ballMoved/ballTurned/cube/arm/face in-betweens coherent (closed outline, connected strokes) at every t, at
1024/2048/5000; Generate no worse than ~1.5× base, scrub unchanged; mutation-checked logic tests (closure, rigidity,
no fade of merely-moved ink, keys exact, R7); pictures from the app's evaluator (`InbetweenPicturesBench`), costs from
`InbetweenScrubBench`; fast tier Debug+Release; interpolation UI classes; pbxproj dup check; check-ui scripts;
INTERPOLATION_V2 R8 as built, TODO 40, BUGS.md 2048 entry deleted; this file deleted in the final commit. No merge/push.
Guide→Path rename is NOT ours (TODO 191 worker). Don't touch InterpolateBar/InterpolatePanel/timeline bar placement.

## 2. State
`tmp/dec5-rigid` in `~/PaintWork/PaintApp-dec5-rigid`, rebased on origin/main 916effab; engine work committed (tip
after b24882de). No xcodebuild run yet. Nothing running.
Evidence `~/PaintWork/dec5-rigid-evidence/`: `harness/build.sh` rebuilds `h` (bench scene → png+pairs), `score/new`
(fixture distance-to-truth), `prof/p` (fit vs engine ms); `before/hb` = origin/main engine on the same bench scenes;
`cost/{base,new}` interleaved cost tables (`cost/cost-table.txt`); `harness/stack.py out in…` stacks renders.
Pictures: `harness/all-{1024,2048,5000}-now.png` (after), `before/all-1024-before.png` (before).

## 3. Decisions and why (do not undo)
- InkLines `course` (PCA) for the loop cut — the 2048 closed-outline drop (BUGS.md) and most of the garbled ball.
- PieceAlignment: rough 12-turn scan on ≤40 pts for every landing, fine (120 pts, ladder 15/7.5/2.5°) on the best 4;
  back check = capped linear sample of C mapped through `Similarity.inverse` into the piece's own index (a Grid query
  over a page-sized piece visited 10k cells). Turn evidence 1.5 % + 2.5 %/quarter (measured ball 52° gains 3.1 %,
  false ≤0.8 %; at 3 % ballTurned lost its turn).
- Pieces inside one piece choose landings jointly with the layout price (`groups`): face eyes swapped (+200/+15 px)
  without it, at 1024.
- LineMatcher `exchanged`: pair swaps and "give partner to an unmatched line" trades (2 × unmatchedPrice 1). Fixes the
  sketchy cube's a5/a6 crossing (round 1 left a6 unmatched, round 2 sheets baked the error in).
- Cut price (`joinedEndPrice` 0.6) for f ≥ 0.5 only when the cut end is short of a junction-ended line end and the cut
  point is not itself at a junction (`Junctions`) — bench cube corners closed; sketch overshoots cut freely.
- Fixture cube now 12.81 (base 11.70), short-way 4.21 (base 2.55): accepted; the top edges a7/a8 swap on a 0.05
  cost difference. Bench cube (clean) closed at all t.

## 4. Dead ends
- Layout term (relative midpoints) in pair swaps: fixed arm fingers' partners but broke the bench cube (a0/a11 swap)
  even at weight 1. Removed.
- Round-1 sheets from big lines only ("skeleton"): no effect without the layout term. Removed.
- Corner-to-corner end price, and "any touch" with f ≥ 0.5: fixture cube bottom flattens.

## 5. Open
- Arm fingers: bench arm at 1024 crosses (a3↔c4 reversed, a4↔c3); also crossed on origin/main. 2048 looks fine.
- Generate (Mac, loaded, best of 2×5–7): 1.2–2.0× base; plain-ball scenes ~1.9× (+9 ms). Rest ≤1.65×.

## 6. Gotchas
- `LinePair.c0/c1` relative to each curve's start. Machine often 0 % idle (other sessions) — interleave A/B.
- Don't write debug copies to /tmp; use the evidence folder.

## 7. Next
Logic tests (new `InbetweenRigidLogicTests.swift`, pbxproj by hand): closure (angular gap of visible outline ink ≤
~7°, radius band) for ball scenes 1024/2048 at t .25/.5/.75; eyes keep order (face); cube t .5 every visible end meets
other ink; merely-moved ball faintShare small; ground (still) unmoved; keys exact. Update
`testSceneScoresMatchTheRecordedOnes` (ball 1.4, face 1.2, arm 4.3, cube 12.8) and cube short-way (4.2).
Mutation-check (revert `course`, drop `groups` parent join, joinedEndPrice 0, drop `exchanged`). Then simulator:
pictures + scrub bench, fast tier.
