# NOTES — TODO 40, owner's Dec 9 interpolation recordings (worker 2, live notes)

## 1. Goal and done-bar
Fix shared ink vanishing mid-way (~11 %) and stray lines on his keys (191748, 191913) at the root (LineMatcher).
Proof: logic tests mutation-tested; cold-start XCUITest; cheap PlaycheckGate assert; interpolation classes + mine
green in Debug in one simlock hold vs static count; before/after PNGs t 0.5 at 1080×810; Release scrub timing in the
app. Finish: rebase, delete NOTES.md, TODO 40 state line, commit, push tmp/dec9-interp, delete sim EA19EBC7. No merge.

## 2. State
- Branch tmp/dec9-interp: e5549c12 red test; 05384e13 fix; c16b3b1b head-turn benchmark; 58f969a1 UI test + gate.
- Debug build running under buildlock → ~/PaintWork/dec9-interp-recs/build-debug.log.
- Mac-native loop (fast, 10 s): scratchpad mt/build.sh [worktree] builds engine + Inbetween logic tests as a macOS
  xctest bundle (`xcrun xctest -XCTest <Class> T.xctest`); mt/Diag.swift = render/measure helpers (not committed).
  scratchpad mut.sh <mutation> = mutate a copy, run tests; basew/ = origin engine copy.
- PNGs done: ~/PaintWork/dec9-interp-recs/shots-fix/{owner191748,owner191913,ownerHeadTurn}-{before,after}[-keys]-t0.50.png
  (blue circles = ink both keys draw that is lost).
- Measures (InbetweenOwnerScenesLogicTests, dense 4 px): main 191748 v 5.1/9.5/11.2/11.2/3.2 % s ≤7.7; 191913 v
  2.6/13.4/14.0/13.9/6.7 s ≤1.0; head turn v 1.0–2.6 s ≤1.1. Now: 191748 v ≤1.2 s 0; 191913 v ≤3.9 s ≤0.2; head v
  1.2–6.6 s 0. Mutations (page-gate, no-fill, no-refill, no-tear, slack) all red. Probe -O: generate ~60–90 ms both.

## 3. Decisions
- Acceptance local: residual after prior < slack × max(stretch len, 4 cells); rigid 1.75, fitted 0.75 (looser fitted
  breaks still-line + arm benches; 1.5 would help 191913 more).
- LineMatcher.filled = stretch-to-stretch on free runs, 4 rounds, also after RigidInk.repairStill (his collar).
- Tear rule in Engine.frame (cube's C stroke across two pairs drew a faint diagonal).
- Cube corner test: one end allowed 6 % (front edge now drawn; key C drew 2 edges as 1 line); owner: cube unrepresentative.

## 4. Dead ends
- Slack sweeps don't fix the head turn's eye (≈7 % at every setting).

## 5. Open
- 191913 jaw (A1/C1) slid along itself, as on main → its ends fade (the 3.9 %).
- Head turn: near eye (A24, 33 strokes as one line) paired backwards with half of C30 (main did too) → more lost ink.

## 6. Gotchas
- zsh doesn't split `$VAR`; buildlock may wait on memory pressure.

## 7. Next step
After the build: simlock test-without-building, Interp*/Inbetween* logic classes + InterpolationOwnerKeysUITests +
PlaycheckGateUITests/testHisKeyDrawingsInBetweenKeepsTheInkBothDraw + InterpolationGuideUITests; then mutate (revert
engine to ef47b482 in a commit-free way) for the two UI asserts; Release InbetweenScrubBench with owner scenes.
