# NOTES — tmp/dec7-pcmem (playcheck red on the app memory gate)

## 1. Goal and done-bar
Playcheck (`tools/playcheck.sh <udid> -configuration Release ONLY_ACTIVE_ARCH=YES`) GREEN twice (exit 0), with CPU idle
logged; the cause fixed within the budget (never a smaller output, RENDER §2.12); a logic test, mutation-checked; Debug gate
on the touched classes (executed = static); BUGS/PERFORMANCE updated (MEASURED/INFERRED); simulators and NOTES.md deleted;
rebased on origin/main; pbxproj dup-id check. Do NOT merge. Report to the parent session.

## 2. State
- Worktree `~/PaintWork/PaintApp-dec7-pcmem`, branch `tmp/dec7-pcmem` (base origin/main b3e483a1; origin has moved since).
  - e99f80b1 census: `overdrafts:` keyed by site (`Site+NMiB/why`); `gapBy:` = who held the budget at the footprint's
    peak (`FootprintGapSampler`, `MemoryBudget.holdersField`); playcheck prints `gapBy=`.
  - 8a78159b the fix (`PixelOps.rasterizeUncached`) + `BakeStripWalkLogicTests.testAStripsBandOfAStandingPictureHoldsNothingMoreThanThePicture`.
- Simulator `dec7-pcmem` (UDID in `~/PaintWork/dec7-pcmem-evidence/udid`) kept for playcheck; the gate one was deleted.
- Evidence `~/PaintWork/dec7-pcmem-evidence/`: base1 (main), diag1 (main + census), fix1/fix2/fix3 (the fix), gate/
  (Debug gate xcresult + logs), `*.idle` = CPU idle at start/end. Nothing running.

## 3. Decisions and why
- Main, effect phase: 1,391 MiB (base1, 67 % idle), 1,260 (diag1, 58 %); gate 1,165. diag1 gapBy at the footprint peak
  (held 1,292 of 888): LayerPicture 476, **PixelOps:662 204**, old pair StripedComposite:206 190, MetalCompositor 156+62
  (GPU; not in the simulator's footprint), StripedComposite:397 95, onion 46.
- PixelOps:662 was `drawImage(size: bounds.size)`: every strip of the live pair's striped composite (R1) drew each cel's
  31 MiB band out of its standing whole picture, asked while the answer held its frame → granted past the budget
  (`PixelOps+31MiB/holds` ×14). Fix: windowed + vector-only + standing → `CGImage.cropping` of that picture, kept: false.
  `MetalCompositor.UploadCache.Key` carries the band, so crops of equal size do not collide.
- Fix results: fix1 **GREEN** (65→49 % idle): effect held peak 1,236 (was 1,395–1,542), app peak 1,134 (set at fill),
  no PixelOps overdraft. fix2 **RED at move** 1,266 MiB at 0 % idle (Debug gate beside it). fix3 RED on a UI step,
  "Done must take the editor down" (eraser setup, before memory mattered; peaks ≤ 972).
- Debug gate (Bake/StripedComposite/CompositorParity/MaskParity/MemoryBudget LogicTests): 205 run = 205 static, 204 pass;
  `testHideScenesBakeLandsEveryFrameAtTheFirstTryAtTheIPad9sProportions` timed out in the batch (98 s, playcheck beside it),
  passed alone in 24 s.

## 4. Dead ends
- budget/peakBy alone do not show the footprint peak's holders (held peak ≠ footprint peak; GPU grants don't count on the
  simulator) — hence `gapBy:`.

## 5. Live hypotheses and open problems
- **Move phase (fix2)**: gapBy LayerPicture 572 (six pictures), StripedComposite:206 381 (four flat-stack frames = two pairs
  in flight), VectorLayer:7584 96, FrameBaker:862 95; overdrafts StripedComposite:180+190MiB/waited ×3, VectorLayer:7012+95
  pastPeak ×15, LayerPicture:91+95 pastPeak ×1. Main also went over at move once (1,171). Hypotheses: (a) load lets a pair
  rebuild start before the last lands; (b) UNPROVEN, possibly mine: a crop holds the LayerPicture's reader (CopyData) for its
  life, so a write gives up and makes a sixth picture — check LayerPicture's write fall-back count, A/B fix vs e99f80b1.
- Remaining effect-phase overdrafts: MetalCompositor:694 working / :696 readback asked while the pair holds its frame (rule 5:
  the pair's striped composite should admit its peak once).
- "Done must take the editor down" in fix3: not seen before in BUGS; triage per TESTING.md (isolated re-run).

## 6. Gotchas
- A cold Release playcheck build is 25–40 min here (0–60 % idle); a cached one ~2 min. Don't edit sources during its build.
- Don't run the Debug gate beside playcheck: fix2's red and the HideScene timeout were both under that load.
- `textureBudgetBytes` = physical/16 capped at 768 MiB: the simulator plans strips with 768, the iPad 9 with 183.

## 7. Next step
Mutation check first: revert the `if cel.derived == nil, let cut = picture.cropping…` branch in PixelOps.swift, build Debug,
run `BakeStripWalkLogicTests/testAStripsBandOfAStandingPictureHoldsNothingMoreThanThePicture` (expect red), restore. Then
playcheck ×2 alone, logging idle; on a move red, read `gapBy`/`overdrafts` on the move line against hypothesis (b).
