# TODO 40 · live drawing in-betweens · Dec 19

1. Goal. Liquify and Puppet Warp buttons in Interpolate, one small saved correction on a live drawing
   in-between. Preserve Timing, Paths, unrelated ink, other drawings and graph editor workflows.
2. State. tmp/dec19-warp rebased on fa0d823c. First test committed. Red build in progress under
   ~/PaintWork/dec19-warp/run red InbetweenWarpLogicTests, own disposable UDID in that folder's id.
   Root owns native lane scheduling, TODO.md and HANDOFF.md. Two compile jobs. No device or merge.
3. Owner chose A/A. Correct only identifiable source ink. Show corrected mouth following the face
   and new unrelated ink through old position unaffected, with images. Build through existing warp.
4. Dead ends. LocalEdit adds ink or erases, cannot bend a drawing. Display list splits lines and
   changes IDs during handover, so warp the uncut lines before the display list is made.
5. Plan. Store compressed adjustments by source and line. Reuse evaluator and VectorWarp. Capture
   work off-main for brush lift and Puppet. Same identity on derived images and bake/cel fingerprints.
   Validate/migrate previous recipe sidecars in Projects, Trash and Backups before recovery.
6. Gotchas. Held Liquify blocks beginCanvasEdit while landing. Dedicate an undo step that writes
   the recipe alone by cel ID. Puppet lands through commitVectorFloatIfNeeded even without a float.
   Do not change the unrelated Move paths.
7. Next. Save original package from red run, verify both tools red, yield lane back to root during
   coding. Focused mutation, logic and UI evidence. Delete NOTES before merge.
