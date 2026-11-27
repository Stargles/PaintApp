# NOTES — S4 memory manager (tmp/nov27-s4)

Goal: SCHEDULER_DESIGN §6 S4 + TODO 9(g) (brief calls it 9(f)): find the ~300 MiB the app holds above
MemoryBudget.heldBytes at the playcheck's peaks, count or bound it at source (no re-ruling 0.48);
UndoHistory's 192 MiB cap becomes a budget entry.

State: worktree ~/PaintWork/PaintApp-nov27-s4, base eb58e751. Sim nov27-s4 E1DB1A4B-4CB2-4E7F-A97D-31A7F552D223.
Evidence ~/PaintWork/nov27-s4-evidence/.

Step 1 (in progress): FootprintGapSampler (Debug, census-armed) reads phys_footprint + heldBytes at one
instant every 1 ms; `gap:` field on canvas.host, printed per playcheck phase. Then run playcheck on base with an
external `footprint -p` snapshotter to attribute the gap by region type.
