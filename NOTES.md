# Distort caption worker (branch tmp/dec23-distort) — temporary, deleted before the branch is handed over
1. Goal: AnimatedDistortUITests green for the right reason; it must stay red if Distort is refused or a wrong caption shows. Mutations red; NOTES.md gone.
2. State: 2a324075 holds the narrowed test and the BUGS.md deletion. Queued: clean build, then run `green` (4 classes). Then ~/PaintWork/dec23-distort/mutate.py (applies 9 mutations, uncommitted; undo with git checkout -- PaintSoftware PaintSoftwareUITests), build, run `mut`.
3. Decision: MEASURED caption is "Duplicate can't stamp a keyframed drawing yet." before and after Distort is picked; app right, test out of date. Exact sentence held because a mode refusal takes the same line over.
4. Dead ends: none.
5. MEASURED in run diag: B top .453 / bottom .648, midpoint .532/.648, keys 0|11, Undo 1 takes the keys, 2 and 3 a corner each. Caption covers no control (pics/).
6. Gotchas: under memory pressure the locks let one heavy job run at a time. Mutations go in one build, switched by the launch environment, uncommitted.
7. Next: run.sh build && run.sh test green AnimatedDistortUITests DistortUITests MoveBarActionsLogicTests AnimatedDistortLogicTests
