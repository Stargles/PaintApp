# TODO 40, Dec 19, arm and continuity

1. Scope. Resolve only reproduced gaps in matched vector strokes. Keep the opening between two separate marks, whole texture, opacity and speed. Root owns lane, TODO/HANDOFF and merge. No full gates or device runs here.
2. State. Base 05f9fe09 (fingers and saved correction). Tests only so far. See arm and sparse strokes in InbetweenRigidLogicTests, InbetweenSeamLogicTests and InterpolationDragLiveUITests.
3. Evidence. Existing 1024 arm vectors in ~/PaintWork/dec19-fingers/final-1024.json show the inside elbow's 6.43px break at halfway (the end of a matched stretch). The wrist is separate in both drawings (8.78 and 6.78px), 27.92 at halfway. At 1536 and 2048 the wrist also fades early.
4. Decisions. Probe partial matches at the wrist and multiple handovers on strokes broken into pinned and moving stretches. Investigate sparse sample mismatches before deciding changes.
5. Open. No product changes or native runs. Need red, green, mutations, UI, owner scenes and interleaved comparison. Check visual A/B and stay with original if no clear improvement.
6. Commands. ~/PaintWork/dec19-continuity/run.sh original for the swiftc probe, ui.sh red <Class/test> for the simulator on lane grant. Evidence stays in that folder. No background commands.
7. Next. Wait for root's explicit short probe or longer single native lane grant. The standing rules are in AGENTS.md, CLAUDE.md, docs/TESTING.md.
