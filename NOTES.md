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
6. Native lane granted, main f1809c79 app/test sources byte-identical to 97e9c266. Evidence and scripts in
   ~/PaintWork/dec19-v5. 8d941c31 three red before fix (refusal-before.xcresult). 8aec8ed5 3/3 green
   (refusal-after). Screenshot raster-storage-refusal.png inspected at 1080×810: banner, six strokes and
   no seventh. First simulator stroke receiving an admission after a failed write is refused; background
   budget spiller retries and a later stroke proceeds if room returns. 4629c3a9 added reservation overlap case.
   Mutation allowing irreplaceable writes over limit: 4/4 red mutation.xcresult, tree restored. Rebuild required.
7. Run ../dec19-v5/run.sh debug (1,121 tests), then abbuild and ab (6 per side), one at a time with -jobs 2
   under the project locks. Inspect gate.xcresult and extract the RasterStrokeUndoUITests screenshots.
   Use ../dec19-v5/compare.py. Finish PERFORMANCE §47.1 and VIEWPORT_RENDER, MEMORY_AUDIT, TODO. Delete NOTES
   before integration. Root handles batch, merge, cleanup. No iPad work.
