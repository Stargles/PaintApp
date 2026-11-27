# NOTES — S4 memory manager (tmp/nov27-s4)

Goal: SCHEDULER_DESIGN §6 S4 + TODO 9(g) (brief calls it 9(f)): find the ~300 MiB the app holds above
MemoryBudget.heldBytes at the playcheck's peaks, count or bound it at source (no re-ruling 0.48);
UndoHistory's 192 MiB cap becomes a budget entry.

State: worktree ~/PaintWork/PaintApp-nov27-s4, base eb58e751. Sim nov27-s4 E1DB1A4B-4CB2-4E7F-A97D-31A7F552D223.
Evidence ~/PaintWork/nov27-s4-evidence/.

Step 1 (in progress): FootprintGapSampler (Debug, census-armed) reads phys_footprint + heldBytes at one
instant every 1 ms; `gap:` field on canvas.host, printed per playcheck phase. Then run playcheck on base with an
external `footprint -p` snapshotter to attribute the gap by region type.

## Findings so far (MEASURED, iPad 9 sim, base eb58e751 + sampler)
- Sampler (1 ms, one instant): widest gap footprint−held = 136 MiB from scene entry to the erases, 179–199 at
  fill, 243 at the 4 undos, 238–244 zooming. Kernel peak 998–1055 vs held at sampled peak 858–887.
- `footprint` by region at 962 MB: MALLOC_LARGE 858, the rest ~104 MB is process overhead (MALLOC_SMALL 36,
  dyld 21, __DATA 12, CoreAnimation 11, CG raster 5…). IOSurface reads 0 dirty on the SIMULATOR (on device
  the window surfaces DO count — WindowSurfaceView.residentBytes; uncounted by the budget either way).
- LargeAllocationLedger (malloc_logger hook, -uiTestAllocationLedger): at a 206 MiB gap instant, live
  ≥1 MiB allocations 875 MiB: budget-charged LayerPicture 476 + bake decode 95 + drawImage 188 ≈ held 766;
  UNCOUNTED: 112 MiB in 6 calloc'd by CoreGraphics `create_image_data_handle` (~18.7 MiB each). Rerun with
  deeper stacks to name the caller (pc-ledger).
