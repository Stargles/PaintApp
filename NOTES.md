# Distort caption worker (branch tmp/dec23-distort) — temporary, deleted before the branch is handed over
1. Goal: AnimatedDistortUITests green for the right reason; it must stay red if Distort is refused or a wrong caption shows. Mutations red; NOTES.md gone.
2. State: 2a324075 is the finished change (test narrowed, BUGS.md entry deleted). Green on it, Debug: 37 run = 37 static, 0 failed (~/PaintWork/dec23-distort/green.xcresult). The mutation run was stopped for the 5-hour limit and has no result. Simulator deleted, nothing running.
3. Decision: MEASURED caption is "Duplicate can't stamp a keyframed drawing yet." before and after Distort is picked; app right, test out of date. Exact sentence held because a mode refusal takes the same line over.
4. Dead ends: none.
5. MEASURED in run diag: B top .453 / bottom .648, midpoint .532/.648, keys 0|11, Undo 1 takes the keys, 2 and 3 a corner each. Caption covers no control (pics/).
6. Gotchas: under memory pressure the locks let one heavy job run at a time. Mutations go in one build, switched by the launch environment, uncommitted.
7. Next: create an iPad 9 sim, write its UDID to ~/PaintWork/dec23-distort/udid; python3 ~/PaintWork/dec23-distort/mutate.py; run.sh build && run.sh test mut AnimatedDistortUITests. Expect the 9 testMut_* red, the plain test green. Then git checkout -- PaintSoftware PaintSoftwareUITests, delete the sim, git rm NOTES.md, commit.
8. Dec 26 resume: mutation build succeeded. The first simlock call rejected the name; use the required paint-worker-distort- prefix. The fresh disposable simulator is in the udid file and the mutation test run is in mut.log. Read mut.xcresult summary and failures by method. Source mutations are still uncommitted. Both UI lint checks passed.
