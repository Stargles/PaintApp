# NOTES — TODO 192 wins 1–2 (worker hand-off, delete before merge)

## 1. Goal and done-bar
Brief: build PERFORMANCE §39.3's top two wins, in order. (1) Plan strips against the room that is really free
(~80 strips → ~10). (2) Dirty-tile rebake + content dedup (96/100 tiles identical between frames; disk 84 → 15.7 MB).
If time remains, win 3 (still scene once a span). No picture may change; pin byte-identity. Measure each win with
`BakeCostBench` (PAINTAPP_BENCH=1, Release, A/B vs main interleaved, CPU idle + `sysctl vm.swapusage` at each start)
and time HideScene before/after. Label every figure MEASURED/INFERRED in §39. Update PERFORMANCE §39 and TODO 192.
Commit, don't merge. pbxproj duplicate-id check must print `[]` (it does). Stay out of `CanvasView`/`SandwichPresentation`.
Final report: before/after per win, HideScene times, classes and counts, mutation checks, tip sha.

## 2. State
- Branch `tmp/dec6-bakewins`, worktree `~/PaintWork/PaintApp-dec6-bakewins`, based on `3a1a3071`.
  Commit 1 `d6039e67` = win 1. Commit 2 (this one) = win 2 code + tests + NOTES, **never compiled or run**.
- Base worktree (detached at `3a1a3071`, for A/B): `~/PaintWork/PaintApp-dec6-bakewins-base`. Delete it at the end.
- Two Release `build-for-testing` builds were running and were **SIGSTOPped by the orchestrator** (do not kill them):
  - base: derivedData `~/PaintWork/PaintApp-dec6-bakewins-base/build/DerivedData`, log `~/PaintWork/dec6-bakewins-evidence/build-base.log`
  - branch: derivedData `~/PaintWork/PaintApp-dec6-bakewins/build/DerivedData`, log `…/build-branch.log`
  - each log ends with `EXIT <code>` when done. They used `-destination 'generic/platform=iOS Simulator'` (builds x86_64
    AND arm64 — slow; next builds use the simulator's id so one arch builds).
  - **The branch build may predate two fixes** in `FrameBakeKey.swift` (struct init used `self` before init) and
    `FrameBaker.swift` (landing closure captured a `var`) edited while it compiled → expect to rebuild the branch
    under `tools/buildlock.sh` (main checkout's copy: `/Users/juliapark/Desktop/Kevin.P/PaintSoftware/tools/buildlock.sh`).
- Own simulator: iPad 9 `26E4DA18-F3F6-4291-B595-A1D34F0A1496` (UDID also in `…/evidence/udid`). Delete at the end.
- Run script: `~/PaintWork/dec6-bakewins-evidence/run.sh logic|bench` (run it under
  `tools/simlock.sh bash ~/PaintWork/dec6-bakewins-evidence/run.sh <phase>`). `logic` = 16 classes, static count 291
  (BakeStripWalk 8, BakeTileReuse 6, BakeWiring 11, ChunkedComposite 15, FrameBaker 66, FrameBakeStore 38, FrameBakeKey 17,
  KeptBakes 7, LiveHalvesStrip 8, LiveHalvesStripMetal 4, StripedComposite 21, StripedCompositeMetal 13, TileCodec 7,
  BakeLogic 25, VectorLayerEffect 9, Eyedropper 36) — per the new rule this correctness run may be Debug instead.
  `bench` = BakeCostBench end-to-end ×(CG, Metal) in two interleaved base/branch pairs, `testWhereOneFramesBakeGoes`
  base+branch, HideSceneUITests base,branch,branch,base. Each run writes `<label>.log` (+ xcresult counts) in the evidence folder.

## 3. Decisions and why
- **Win 1 is the budget term only** (`FrameBaker.stripBudget`: `1 + StripedCompositor.coldLeafCount` instead of
  `1 + sourceIndices.count`). `coldLeafCount` now counts every source (folders, mask stacks), not only root leaves — the
  bake's two-frame `roomBytes` admission used it and missed cold cels in folders.
- **No R3 pin across strips** (§39 suggested one). Pinned memos can't be evicted, so if room is ever misjudged a strip is
  refused → `.deferred` → retry loop (TODO 18's failure). With the double charge gone, strips fit without evicting memos;
  check the bench's walk counts instead. Tried and reverted (see §4).
- **Win 2 = tile reuse by input key, on BakeFile v2, no format change.** `FrameTileKeys` (in `FrameBakeKey.swift`): a full
  tile's key = the frame's canonical bytes with every leaf that cannot reach the tile written as tag 2 ("nothing here"),
  plus the tile rect; a half tile's key = its full children's keys (`BakeFile.Header.fullTiles(under:)`). A leaf may be
  left out only if every node drawing it is normal-blend/no-effect and it is a vector-only cel with a known extent
  (`PixelOps.FrozenCel.paintedExtent` → `VectorCanvas.Frozen.paintedExtent`, the live repair's `inkBounds(of:known:)`).
  If every effect in tree+mask stacks is pointwise (`Effect.readsOnlyItsOwnPixel`, new, exhaustive) tiles are cut both
  ways; else a leaf reaches apron rows up/down and **the full width** (no effect states sideways reach — Duplicate
  Offset/Chromatic Aberration can be horizontal-only with 0 vertical radius) and windows are whole rows.
- Store keeps an in-memory index (`FrameBakeStore.Root.tileHomes`) of this session's writes; `reusableTiles` reads the
  stored bytes from those files; `BakeFile.encode(reusing:)` writes them verbatim, so a file is byte-identical to a full
  bake. `FrameBaker.frame(_:taking:of:budgetBytes:)` composites only the missing tiles (runs per tile row, each through
  `StripedCompositor.composite(recipe.windowed(to:))`) and unpacks taken children under half tiles it must make.
- BakeFile now uses `TileCodec.pack/unpack` (V1's "one codec, two sides" leftover).
- **Content dedup on disk (c) is NOT built** — needs a format change (shared tile files/packs, refcount eviction,
  KeptBakes/adopt copying tiles). Report it as not done; disk unchanged.
- Leaf extent is per cel, so a stroke on a whole-canvas hold re-makes every tile (no win there; full path, unchanged cost).

## 4. Dead ends
- Per-strip `VectorRenderCache.pinning` in `StripedCompositor.assemble` for R3 — reverted before commit 1 (risk above).

## 5. Live hypotheses / open problems
- Unverified: everything in commit 2 compiles and passes. Byte-identity relies on windowed composites matching the whole
  frame (pinned for strips; x-cut windows were MEASURED exact in §39.2 on the bench scene).
- `testAPictureAlreadyStandingIsNotSetAsideTwiceInTheStripBudget` assumes `heldBytes` grows by exactly the 4 memos; other
  caches held after the composite could widen the gap — adjust tolerance only with evidence.
- Existing `FrameBakerLogicTests` composite counts could drop where two frames differ only by empty cels (tile reuse) — a
  legit change if so; check failures for that before suspecting a bug.

## 6. Gotchas
- `drawsHere` tag 2 only applies to non-nil leaves; frame digests (filter nil) are unchanged — FrameBakeKey goldens must stay green.
- Test runs: `TEST_RUNNER_PAINTAPP_BENCH=1` / `TEST_RUNNER_BAKECOST_BACKEND=…` reach the runner from xcodebuild's env.
- macOS has no `timeout`; waits need their own deadline. The Mac is shared and often <5 % idle.

## 7. Next step
When both `EXIT` lines appear: if the branch log shows errors (or to be safe), rebuild the branch with
`tools/buildlock.sh xcodebuild build-for-testing -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Debug
-destination "platform=iOS Simulator,id=26E4DA18-F3F6-4291-B595-A1D34F0A1496" -derivedDataPath build/DerivedData-debug`
for the logic run (Release for bench), then `run.sh logic`, mutation-check (commit first): win 1 — revert the
`coldLeafCount` term → BakeStripWalk new test red; win 2 — force `cutsColumns = true` → `testAnEffectThatReachesSidewaysIsHonoured`
red; make `paintedExtent` always `.unknown` → `testATilesKeyMovesOnlyWhereANewStrokeReaches` red; drop `reusing` in
`BakeFile.encode` → `testATakenTileIsWrittenAsItIsStored` red. Then `run.sh bench`, then write §39/TODO 192, delete this file.
