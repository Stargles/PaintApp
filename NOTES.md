# dec7-reorder worker notes (tmp/dec7-reorder, ~/PaintWork/PaintApp-dec7-reorder)

## 1. Goal and done-bar
Make reorder and effect-off (shown + settled) and blend-multiply settled no slower than 5e5bf15a in HideSceneUITests
(Release, interleaved A/B, idle >=20% at each start), pictures correct; pins = walk counts, mutation-checked; Debug
gate of own classes; one playcheck GREEN; pbxproj dup check, plutil, check-scheduling-seam; PERFORMANCE §40 pruned.

## 2. State
- Branch tmp/dec7-reorder, tip a7761438 (on origin/main d2adfd87). Not merged, not pushed.
- Own simulator dec7-reorder B2A46805-6212-480B-80A0-5083ADF64CA8 (udid in ~/PaintWork/dec7-reorder-evidence/udid).
- Evidence folder ~/PaintWork/dec7-reorder-evidence: base-products/ (copy of PaintApp-batch5-base's Release
  products = 5e5bf15a + HideScene graft), ab.sh (interleaved A/B, expects tip at build/DD-Release), pins.sh, rooms2.sh.
- Release build of a7761438 into build/DD-Release started ~18:45 by the predecessor under buildlock (log
  ~/PaintWork/dec7-reorder-evidence/build-rel.log; it ends `TEST BUILD SUCCEEDED` or an error). If it died, rebuild:
  `tools/buildlock.sh xcodebuild build-for-testing ... -configuration Release -derivedDataPath build/DD-Release ONLY_ACTIVE_ARCH=YES`.
- Pins on the tip (Debug, green): MemoryBudgetLogicTests.testTheShownFramesPicturesOutlastAnotherFramesSoTheNextEditWalksNothing
  (M1 keep-is-a-no-op: red, 4 walks) and FrameBakerLogicTests.testABakeShortOfRoomBesideTheKeptPicturesStillBakesEveryFrame
  (M2 no valve: red, frame 0 never baked, 60 s timeout). The settle-asker change has no pin yet.
- Not done: Debug gate of own classes (MemoryBudgetLogicTests, FrameBakerLogicTests, VectorRenderCache/Bake/Scheduler
  classes that cover the 4 edited files), Release A/B, playcheck, pbxproj/plutil/seam checks, §40.

## 3. Decisions and why
- Cause (INFERRED from batch5 sweep counts): HideScene has 3 frames x 4 layers; each new-state edit dirties all three;
  the bake of frames 0/2 needs room for its own leaf pictures and the frame on screen's leaf memos (unpinned at rest,
  hosts blank under the bake) are evicted. Next edit's pair re-walks them: effect-off pair walked 4 (r1 run 6.9 s),
  reorder 2 (4.2 s), blend-multiply r2's bake walked 5 (settled 9.2 s).
- Fix: VectorRenderCache.keepForTheNextAnswer(shown) — shown frame's unpinned memos `.soon(rank:0)` (R2/R3 can't take),
  called from FrameBaker.letGoOfPicturesNobodyWants (bake lands, playhead moves, play toggles); empty while playing.
- Valve: FrameBaker.finish `.deferred` for a frame != current releases the keep (else frame 0 starved: pin).
- MemoryBudget.settle(keeping:as:) — VectorRenderCache.noteRendered settles as JobClass.current, so a bake's memo
  never settles as an answer (answers may take `.soon`).
- Tried and dropped: stating kept memos dear (`comesBack` huge) instead of `.soon` — no effect in the fixture.

## 4. Dead ends
- FrameBaker fixture "kept pictures survive another frame's bake" is NOT discriminating (fix = unfixed at rooms 6–9,
  with and without strips): the bake asks two frames of room up front (waitForRoom), gets deferred, the valve fires.

## 5. Open
- Whether the fix moves HideScene's pair walks at all is UNMEASURED — the Release run decides.

## 6. Gotchas
- Never mutate while a build of the same tree runs (one Release build compiled a mutation; killed).
- zsh: `${=VAR}` to word-split. FrameBaker tests need `baker.noteDocumentChanged()` before drain; ring default `.soon`.

## 7. Next step
First decide by measurement: a single tip HideScene run (e.g. `ROUNDS=1 ORDER=T zsh ~/PaintWork/dec7-reorder-evidence/ab.sh`,
started at >=20% idle). If effect-off still walks 4 in its pair, the keep is not holding at 5000²: read `budget:`/
`refusedBy:` and the bake's deferrals (valve may be firing every bake; then the keep never holds) before more code.
If it holds, run the full A/B (ROUNDS='1 2' ORDER='T C').
When build-rel.log says TEST BUILD SUCCEEDED: `ORDER=T ROOMS=1 zsh ~/PaintWork/dec7-reorder-evidence/ab.sh` style
single tip run (ab.sh uses ROUNDS/ORDER) and read HIDESCENE walks for effect-off/reorder/blend-multiply.
