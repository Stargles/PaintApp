# TODO 40 · live drawing in-betweens · Dec 19

1. Goal. Liquify and Puppet Warp on one live drawing in-between, leaving Timing, Paths, adjacent
   drawings and graph editor rules alone. Root owns TODO, HANDOFF, release and the native lane.
2. State. tmp/dec19-warp rebased on fa0d823c. Tests before product red both refused. Real old package
   ~/PaintWork/dec19-warp/before.paintproj reopened. First implementation compiled; first.xcresult
   in progress with InbetweenWarpLogicTests and InbetweenWarpUITests. Own disposable simulator in id.
   Script: ~/PaintWork/dec19-warp/run <unique-name> <class names>. Serial, two jobs, no device or merge.
3. Owner chose A/A. Small saved correction on this drawing alone. Move identifiable lines through
   handover and redraw. Abstain if ambiguous. Show corrected mouth and untouched new mark at old spot.
4. Dead ends. LocalEdit adds ink or erases. Display list after the wipe splits and changes IDs.
5. Design. DrawingCorrection stores displacement knots by source and line, before the wipe. Missing
   curves need a distinctive shape and a unique match. Frame acts on one span, no whole-slide cache.
   Engine remains VectorWarp over LiquifyField and PuppetWarpWork. Both save a correction on their lane.
6. Gotchas. Empty Puppet window at start, geometry version 2 requires one-shot repair before deploy.
   Use ~/PaintWork/dec19-warp/changes.py for repair and previous package/redraw tests.
7. Next. Inspect first results. Repair, migration evidence, visual proof and gate classes. Mutate after
   commit. Check full UI helper scripts and test inventory. Delete NOTES before merge.

Follow-up 18:07 UTC. Previous package from actual old writer tested via temporary injection: second.log
REAL_PREVIOUS_WRITER 63C372A0-B317-48DA-A22F-C301F700B152 at 0.5 passed. Injection removed, permanent
fixture rewrites just the recipe as previous version. First 2/4 failed: new pin drag was discarded
because PuppetPinAction.drags compared only to pre-existing pins. Now compares against droppedAt too.
Second logic passed both gestures, face, Timing scrub across wipe, guide + flip, save and convert.
Confirmed reds for twins, duplicate IDs and adopt/revert. Next pre-review check for Reproject and
malformed Trash. ~/PaintWork/dec19-warp holds scripts, .xcresults, id and original package.
