# NOTES — TODO 192 wins 1–2, after successor 2 (worker hand-off; delete before merge)

## 1. Goal and done-bar
Brief (Dec 7): settle why HideScene shows 5–8 never-shown edits on the branch vs 0–1 on base, by **counts**; fix
(keeping the composite-count win); Debug gate + mutation; ONE interleaved Release HideScene pair (both rebased), idle
logged; bar: never-shown and wrong on branch ≤ base. Then §39.5 + TODO 192; if mergeable delete NOTES, base worktree,
sim BB3234C2, evidence folder; rebase, dup-id check; never merge.

## 2. State
- Branch `tmp/dec6-bakewins`, rebased on origin/main Dec 7 (TODO.md conflicts resolved to origin's copy + the 192 line);
  dup-id check `[]`; the rebased tree is NOT built yet. New since `57ae0cd1`: the diagnostic
  `PaintSoftwareUITests/BakeKeepsTheShownPicturesLogicTests.swift` (pbxproj ids EB78410B…, FF982D90…), commits of NOTES,
  §39.5 "Counted, not timed" and TODO 192's Dec 7 counted line. **No product code changed.**
- The test is a diagnostic: `testSweep` prints `BAKEDRAIN` (baker state per drain) and `BAKEKEEPS` (walks) and goes red
  on its drain timeouts (Metal at 9.35 frames). Turn it into a real pin or delete it before any merge.
- Base worktree `~/PaintWork/PaintApp-dec6-bakewins-base` (detached `0644f9b3`) holds an UNCOMMITTED copy of the test
  + pbxproj entry (ids 220F2F36…, 11691922…) and Debug build of it; Release build predates it. Revert both
  (`git -C … checkout -- PaintSoftware.xcodeproj/project.pbxproj`, delete the file) before a Release pair.
- Evidence `~/PaintWork/dec6-bakewins-evidence/`: `walkcount.sh <tag>` (Debug build branch then base under main's
  buildlock, the class under simlock), `branchonly.sh <tag>`; logs `wc-r1..r6-*.log`. Sim BB3234C2 kept.

## 3. Decisions and why
- Same test file run on both worktrees (only shared APIs), never a re-implemented base formula.
- No product change: AGENTS "no fix without the failure" — nothing counted reproduces a branch-only failure.
- No Release HideScene pair run: with no fix there is nothing new to measure; the last pair stands (§39.5).

## 4. Dead ends (counted; §39.5 has the table)
- Lead "win 1's strips take room the shown memos need": refuted. Warm one-frame hide bake: 0/0 walks base/branch, all
  budgets, both backends. By code, memos are `charged: false` so `roomForLaterWork` never counted them as room; for a
  cold frame win 1's formula equals base's.
- Three-frame hide, CoreGraphics, iPad proportions: base 98–101, branch 109–114 walks (both band-walk) — ~10 %.
- Metal at 9.35 frames: a deferral loop (250–536 defers/90 s, `MetalCompositor:694` R3 refusals) on BOTH sides.

## 5. Live hypotheses / open problems
- HideScene's "never shown" after the pair is gone = the bake not landing the shown frame. The Metal deferral loop
  (stripBudget plans textures MetalCompositor's admission then refuses → `.deferred` → immediate retry) is a
  load-independent way for that to happen, but it is on base too in the fixture; whether the branch's larger strips
  (partially warm frames) make it likelier at 5000² is untested.
- Parked mid-strip (the chunk park) the bake holds the strip's working set; base parked only between strips holding
  only the destination. Untested; Release round 1 without the park was clean.
- One CoreGraphics hang under 3.6 % idle (r4), not reproduced in 4 runs.

## 6. Gotchas
- `timeout` is not installed on this Mac. Debug build + this class ≈ 3–20 min per side.
- `WalkProbe` counts picture and band walks alike; the app's `walks:` census (`walkTally`) counts only canvas-sized
  rasterizations, so a band-walking bake looks idle there.
- `MemoryBudget.shared` state carries across iterations in one test (refusal counts are cumulative).

## 7. Next step
Count the Metal deferral loop: in `hide(on: .metal, totalFrames: 9.35, …)` print `FrameBaker.stripBudget` and
`MetalCompositor`'s ask at the refusal; find why a planned strip is refused and whether the branch's plan is refused
where base's is not at 5000²-shaped proportions.
