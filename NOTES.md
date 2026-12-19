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
   Mutation allowing irreplaceable writes over limit: 4/4 red mutation.xcresult, tree restored.
7. Debug gate at 8869408a, 1,121/1,121 IDs, 1,119 pass, one opt-in vector leaf bench skipped and obsolete
   FillObjectUITests gradient centre-scaling premise red. 7f3c75d7 instead anchors the corner across. New
   gesture c277c991, mutation-gradient.xcresult red by 74.75 pt without anchoring. Restored 419b89e7,
   gradient.xcresult 29/29 across entire class + MoveCornerAnchor, MoveBoxCommit and RasterStrokeUndo.
   python3 ../dec19-v5/verify.py gate:original gradient:gradient = 1,132 passed of 1,133 distinct IDs, one bench skip.
   First A/B 97e9c266+ vs 39ab9ec2 in comparison.txt, 46 correct and no slower, 303→401 MB high-water
   both runs. Do not merge it. 08ee67ef burst-before red delayed stores hit three pictures and refuse tight.
   8965d2ad fixes queued copies but diag1.log showed overlap in 5/5 real runs still keeping an old picture.
   hold-before red retained two pictures instead of one at rest. a351bef9 detaches the replaced tiles directly
   and leaves settlement to the budget spiller. hold-after green at both budgets, peak two pictures.
8. Release land-detached peak 301,415,552 B, isolated landing 2.55 ms. Paired land-base1,land-hold1,land-base2,
   land-hold2 no slower or larger than main (PERFORMANCE §47.1). mutation-settle correctly red on removing
   deferred budget settlement. Source restored. Debug affected (357) in progress with PAINTAPP_LEAFBENCH=1.
   Run python3 ../dec19-v5/verify.py gate:original gradient:gradient affected:affected and then bash
   ../dec19-v5/final-ab.sh for two interleaved pairs using existing builds (-jobs 2, one at a time).
   Use ../dec19-v5/compare-final.py. Finish PERFORMANCE §47.1 and TODO 32. Delete NOTES before integration.
   Root handles batch, merge, cleanup. No iPad work.
