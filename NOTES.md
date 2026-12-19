# TODO 31 — 3D A5 continuation, Dec 19

1. Goal. Dec 7 gestures, controls and multi-figure Move workflow, FIGURE_3D §§0, 5.8, 10. Q14–18 inherit the old branch's provisional defaults. No schema change. No device, full gate, merge, push or TODO/HANDOFF edits by this worker.
2. State. Root rebased onto e4e5ce07. 736a63fa replays unmerged code from tmp/dec7-a5, preserving main's navigation audit and Step menu. 0a361c5e addresses observed double claims on Fill and unclaimed Select touches. aad2a4ac adds the missing gizmo trace. 19d29a12 adds two expected reds on Undo and changing tools while Move wakes. Xcode project lint and duplicate ID checks, UI helper/identifier checks and scheduling seam clean. Root owns the native slot. Build b1 was deliberately stopped after ~40 s on pressure elsewhere. No errors before interruption, no simulator created.
3. Decisions. A live Move session suspends tool gestures over any panel. Select has the normal loop outside Move. Both use the central touch owner. Inherited geometry and camera decisions in tmp/dec7-a5:NOTES.md. The old branch and worktree stay intact.
4. Prior evidence. ~/PaintWork/dec7-a5-evidence/a5c/run1.log ended on 9 failures (part 1 only). Seven touch ownership including Fill and Select, two UI (blank after Done and roll 0). No old PID or simulator should be acted upon. Camera menu was separately fixed on main.
5. Open. Need Debug build, scoped tests (317 static), mutations including replay of owner's arm, and Release bench. Review screenshots at 1080×810. Investigate two new red tests and roll. Update docs with proof. No native pass yet.
6. Traps. Build under tools/buildlock.sh then tools/simlock.sh -parallel-testing-enabled NO, fresh iPad 9. Use own scripts in E=~/PaintWork/dec19-a5. Review E/mutations.py before apply (20 staged mutations; dry check clean, none applied). Ignore previous tree's script. E/classes, E/run and E/ids.py wrap tests and verify actual IDs by repo script. E/guard.py aborts its own compilation on new swap or pressure.
7. Next. Wait for root granting native lane. Check disk and memory then bash "$E"/build b2 (one job, generic simulator, Debug only). Separate clearance before simulator or Release. Check usage when available.

Owner stop, Dec 19. Checkpoint 4b15c80c, last source edit b90f9510. No background job and no simulator.
After clearance from the orchestrator, use E="$HOME/PaintWork/dec19-a5" and the build command in step 7.
For all related Debug passes, create one fresh disposable iPad 9 with the docs/TESTING.md command,
saving just its UUID in "$E/udid". Run bash "$E/run" red Scene3DSessionLogicTests Scene3DGizmoLogicTests
Engine3DPosingLogicTests CanvasTouchOwnerLogicTests first, then bash "$E/run" focused for all 317 after fixes.
Combine independent mutations, restore committed originals and rebuild before the final drive. No earlier
evidence was generated on these bytes. Preserve tmp/dec7-a5 and its worktree.
