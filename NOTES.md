# NOTES — TODO 192 wins 1–2, successor 2 (worker hand-off; delete before merge)

## 1. Goal and done-bar
Brief (Dec 7): settle why HideScene shows 5–8 never-shown edits on the branch against 0–1 on base, with
**counts, not timings**. A logic test counts layer walks for a HideScene-shaped edit after a bake, base vs branch;
bar: branch never walks more than base, and a bake never evicts the shown frame's memos an answer needs. Fix the
cause (keep the composite-count win), Debug gate on touched classes + mutation, then ONE interleaved Release
HideScene pair (both rebased on origin/main), idle logged; bar never-shown and wrong on branch ≤ base. Then §39.5 +
TODO 192; if mergeable delete NOTES, base worktree, sim BB3234C2, evidence folder; rebase, dup-id check, no merge.

## 2. State
- Branch `tmp/dec6-bakewins`; `727e8a5d` adds `BakeKeepsTheShownPicturesLogicTests` (pbxproj ids EB78410B…/FF982D90…).
  Working tree: the test reshaped into `hide(on:totalFrames:drainTimeout:)` + `testSweep` (print-only, a budget
  sweep 9.35/11/13/16 frames × CG/Metal) — experimental.
- Base worktree `~/PaintWork/PaintApp-dec6-bakewins-base` (detached `0644f9b3`) carries an UNCOMMITTED copy of the
  test + pbxproj entry (ids 220F2F36…/11691922…) — revert both before the Release pair.
- Evidence `~/PaintWork/dec6-bakewins-evidence/`: `walkcount.sh <tag>` builds Debug branch then base under main's
  buildlock and runs the class under simlock; logs `wc-<tag>-{branch,base}.log`.
- origin/main moved 11 commits since the branch base: rebase both before the Release pair.

## 3. Decisions and why
- Compare by running the same test file on both worktrees (only APIs both have), not by re-implementing the base
  formula in a test.

## 4. Dead ends
- The lead as written ("standing memos are counted in `roomForLaterWork`, so win 1's strips take them"): refuted by
  code — `VectorRenderCache` entries are `charged: false`, and `roomForLaterWork`'s takeable sum needs `charged`.
- r1 fixture (9.35 frames, iPad proportions): CG base 98 walks / branch 109 for a hide's bake, shown pictures gone 3
  on both, next answer walks 2 on both; Metal never finishes the bake on either (545–665 MetalCompositor:694 R3
  refusals). Does not discriminate — both band-walk.

## 5. Live hypotheses / open problems
- Old Release HideScene logs (`hide-branch-a.log` vs `hide-base-a.log`), `walks:` = all,pairStarted,pairCompleted,
  bake: base's bake count climbs 1→23 (whole-cel walks, frames landing); the branch's sits at 4–5 for most edits
  while edits never settle. So the branch's bake band-walks (`rasterizeUncached`'s `pictureFits` false →
  `Frozen.draw`, as the `sample` showed) and does not land the shown frame. Suspect: win 2's path
  (`FrameBaker.frame(_:taking:)`) admits the whole destination before the windows; tile windows each re-decide
  `pictureFits`. Win 1 is identical to base for a cold frame (same formula when every leaf is cold).

## 6. Gotchas
- Debug build + one run of this class ≈ 12–25 min per side on this Mac (simlock waits ~5 min).
- `WalkProbe` counts whole-picture walks and band walks alike (`drawLocalContent`).

## 7. Next step
Read `wc-r2-*.log` (the sweep): find a budget where base's bake walks ≈ frames×visible layers and the branch's does
not; pin the test there; then find which branch change makes `pictureFits` fail.
