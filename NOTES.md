# V5 handoff, Dec 19. Remove before integration.

1. TODO 32/6/10. Prove the landing fix (PERFORMANCE §47 and pending §47.1), preserve art at the disk limit.
   Debug coverage, Release A/B/A/B with CPU idle and memory. No merge or install by this worker.
2. tmp/dec19-v5 replayed all 23 tmp/dec9-v5 commits (a92f5c0a, old tree untouched) on tmp/dec19-curves
   97e9c266. The detached PaintApp-dec9-base moved to 97e9c266 via switch --merge. Its original uncommitted
   RasterLandingBench.swift and 4 project entries are intact. No duplicate object ids. Both UI scripts clean.
3. The previous handoff remains available at git show a92f5c0a:NOTES.md. See its §3 for design and
   ~/PaintWork/dec9-v5-evidence/mut*.status for mutation reds. d186001a's answer job stores old tiles off the lift.
4. Prior runs collided on a single simulator, void. Never queue two. Use ONLY_ACTIVE_ARCH=YES.
5. Check residual landing spread and long-session footprint. MEMORY_AUDIT D.4 requires disk refusal on admission
   since RasterTile is the first irreplaceable writer. No disk work on main.
6. Evidence and serial commands in ~/PaintWork/dec19-v5. Native lane not yet granted. Nothing running.
7. 99eab2a3 has the three regression tests, no fix yet. Reconfirm base with root. Inventory is 1,058 Debug and
   six Release per side. Regenerate with python3 ../dec19-v5/inventory.py in this worktree.
   Only after lane granted, check the simulator UDID in ../dec19-v5/udid. Run ../dec19-v5/run.sh build v5 Debug then
   ../dec19-v5/run.sh run v5 Debug refusal-before refusal. Confirm red. Keep unwritable art resident and charged,
   block new edits until a retry succeeds, support Save and Undo, surface rasterStorageFull. Then
   ../dec19-v5/run.sh debug then abbuild then ab, sequentially. Reconcile failures, counts, compare CSVs (../dec19-v5/compare.py), inspect raster-undo-both and raster-redo-both.
   Write PERFORMANCE §47.1 and update VIEWPORT_RENDER and TODO. Root handles final batch, integration, cleanup.


Implementation leads (confirm by driving): TileStore.persist currently exceeds its limit. A denied irreplaceable
spill must retain resident pixels and budget charge, as evict does on a failed write. Also pin the pending write
until retry/discard, checking room including concurrent writes. Retry via the budget spiller, never a disk query in
the touch. A synchronous test spiller should let the next edit after space returns proceed in that call.
CanvasManager.prepareCanvasEdit covers raster tools, strokes behind a lift and structural changes. Leave history
and saving through settleInteractiveState available. Check RasterLayerTexture.write(in:) at the actual landing too.
CanvasNotice and CanvasNoticeBanner for the explanation. The three tests in ../dec19-v5/refusal force an old
Undo tile out via the existing budget, inspect the drawn strokes, then the app's banner and Undo.
