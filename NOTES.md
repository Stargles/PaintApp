# NOTES — TODO 192 wins 1–2 (worker hand-off; delete before merge)

## 1. Goal and done-bar
PERFORMANCE §39.3 wins 1 (strips planned against the room really free) and 2 (re-bake only the tiles no stored file
holds). No picture may change (files byte-identical). Done = rebased on origin/main, Debug build, one simlock Debug
run of the 16 classes reconciled against static counts, four mutation checks red, Release A/B (`run.sh bench`, then
`run.sh hide`) with CPU idle beside each timing, PERFORMANCE §39 + TODO 192 written as built, simulator + base worktree
deleted, this file deleted, rebased, dup-id check `[]`. **Do not merge** (the orchestrator merges). Content dedup on
disk (§39.3 2(c)) is NOT built — report it, don't start it.

## 2. State
- Branch `tmp/dec6-bakewins` (worktree `~/PaintWork/PaintApp-dec6-bakewins`), based on origin/main `f47868c8`
  (origin/main has since moved to `00a45e3e`, E4 — rebase at the end). Commits: win 1, win 2, the budget-test fix
  (`ba01b0b8`), the bench's taken-tile print (`ab1a09f9`), this NOTES.
- Base worktree `~/PaintWork/PaintApp-dec6-bakewins-base`, detached at `f47868c8` (same base as the branch).
- Debug (`build/DerivedData-debug`): built green. Logic run: **291/291 executed (static 291), 290 passed**; the red was
  win 1's own test, fixed (`ba01b0b8`), `BakeStripWalkLogicTests` 8/8 after.
- Mutations (all restored, tree clean): see §5. Evidence `~/PaintWork/dec6-bakewins-evidence/` (logic-debug.log,
  mutants.out, mutant2.out, stripwalk.log).
- Release builds (`build/DerivedData`, `ONLY_ACTIVE_ARCH=YES`): base → `evidence/build-base-rel.log`, branch →
  `evidence/build-branch-rel.log`; each ends `EXIT <code>`.
- Simulator: `dec6-bakewins` `26E4DA18-F3F6-4291-B595-A1D34F0A1496` (booted). Delete at the end.

## 3. Decisions and why
- Win 1 is one term: `FrameBaker.stripBudget` sets aside `1 + StripedCompositor.coldLeafCount` frames (was every
  source). `coldLeafCount` now counts every source (folders, mask stacks) via `ChunkedCompositor.sourceIndices`.
- No R3 pin across strips (a pinned memo can't be evicted → strip refused → `.deferred` retry, TODO 18's failure).
- Win 2 = tile reuse by input key on BakeFile v2, no format change (`FrameTileKeys`, `FrameBakeStore.reusableTiles`,
  `BakeFile.encode(reusing:)`, `FrameBaker.frame(_:taking:of:budgetBytes:)`). Leaves only left out of a tile's key when
  their own node is normal/no-effect and the cel is vector-only with a known extent. Sideways-reaching effects →
  whole-row windows and full-width reach.
- Budget test fix: the cold composite runs in `autoreleasepool`; without it 7.25 frames stayed held (the composite's
  own buffers in the test's pool), with it exactly 4 pictures + ¼ frame. Test logic unchanged otherwise.
- Mutations were applied together (disjoint code, disjoint target tests, attributed by message), then M2 alone.

## 4. Dead ends
- Per-strip `VectorRenderCache.pinning` in `StripedCompositor.assemble` (R3) — reverted before win 1.

## 5. Live hypotheses / open problems
- **M2 alone (force `cutsColumns = true`)**: `testAnEffectThatReachesSidewaysIsHonoured` goes red at its premise AND
  the bake never settles in 60 s (nothing on disk) — not a byte mismatch. Likely a `.deferred` retry on an x-cut
  window the compositor refuses (`.compositeFailed` is marked clean, so not that). Unproven; only reachable by the
  mutation, but the byte pin itself has not been seen to catch a wrong tile.
- Mutation results: M1 (double charge back) → budget test red (14,439 vs 16,434 KiB); M3 (`paintedExtent` always
  `.unknown`) → key test red (all 8 keys moved vs `[0, 6]`) and both reuse tests red (0 tiles taken); M4 (`reusing`
  ignored by encode) → `testATakenTileIsWrittenAsItIsStored` red (8,964 vs 10,404 B).

## 6. Gotchas
- Two other sessions' Release builds share the Mac (one SIGSTOPped, `77871`); buildlock allows two builds at once.
- `TEST_RUNNER_PAINTAPP_BENCH=1` / `TEST_RUNNER_BAKECOST_BACKEND=…` reach the runner from xcodebuild's env.
- macOS has no `timeout`; waits need their own deadline (≤ 45 min each). Mac often < 20 % idle → label numbers.

## 7. Next step
When both Release logs end `EXIT 0`:
`cd ~/PaintWork/PaintApp-dec6-bakewins && tools/simlock.sh bash ~/PaintWork/dec6-bakewins-evidence/run.sh bench`
(≈30 min), then `… run.sh hide`; read `BAKECOST |` / `HIDESCENE table` lines from each `<label>.log`, write §39 + TODO 192.
