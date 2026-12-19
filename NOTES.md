# TODO 40 · live drawing in-betweens · Dec 19

1. Goal. Add Liquify and Puppet Warp buttons to the Interpolate dock. Correct one live drawing
   in-between while leaving its key drawings, neighbouring drawings and graph editor behaviour alone.
   Follow AGENTS.md including save/reopen, red mutations, UI drives, screenshots and lane coordination.
2. State. tmp/dec19-warp from origin/main 60d6107a. Static investigation only. This checkpoint is the
   only change. No jobs, builds, tests, simulator or device work. Root owns TODO.md and HANDOFF.md.
3. Decisions. Await owner answers passed through root. A generated drawing in-between stores no
   points. Keeping an independent change after reopen requires a correction on the recipe. Saving
   one needs an exception to the Dec 4 data rule. Convert to Drawings ends live updates.
4. Dead ends. LocalEdit adds ink or erases it. It cannot move generated strokes. The old stored
   gestures depended on deleted group lattices. Do not restore that code or save entire pictures.
5. Open. If corrections are accepted, decide whether a redrawn key drawing should preserve the
   correction on identifiable lines only, or affect new ink occupying the same area. No design settled.
6. Gotchas. InterpolationEvaluator.evaluate carries local edits only when Timing differs, using
   foreignCarrier. At their original Timing a changed key drawing leaves them at the old location.
   Earlier Timing hides them. Drawing spans can include fades, splits, duplicate stroke IDs and
   unmatched lines. Later strokes must avoid earlier bends. Check contentFingerprint, derived
   identity, canvas resize/flip, undo, recording, previous-format package repair and all render paths.
   CanvasManager.beginLiquify and vectorMoveTarget guard cel.interpolation, which does not establish
   any graph editor ban. Preserve existing unrelated paths.
7. Next. Read the owner's answers from root and updated TODO 40, then git fetch origin and git rebase
   origin/main in this worktree. Read docs/TESTING.md before tests and wait for root's native lane.
   Delete this file before merge.
