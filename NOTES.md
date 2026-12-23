# Distort caption worker (branch tmp/dec23-distort) — temporary, deleted before the branch is handed over
1. Goal: AnimatedDistortUITests green for the right reason; it must stay red if Distort is refused or a wrong caption shows. Mutations red; NOTES.md gone.
2. State: diagnostics are uncommitted in AnimatedDistortUITests.swift. Script, sim udid, evidence: ~/PaintWork/dec23-distort (run.sh build | run.sh test <name> <Class>).
3. Decision: from reading, the caption is floatDuplicateUnavailableReason, "Duplicate can't stamp a keyframed drawing yet." (bed5d49b, wanted). Narrow the test, no app change, unless the run says otherwise.
4. Dead ends: none.
5. Open: is Distort's Undo right on this drawing; does the caption read well at 1080x810.
6. Gotchas: under memory pressure the locks let one heavy job run at a time. Mutations go in one build, switched by the launch environment, uncommitted.
7. Next: ~/PaintWork/dec23-distort/run.sh test diag AnimatedDistortUITests
