# TODO 32 · Live drawing after a pinch

Dec 26. Test-only a253edc5 + 945ea592 + 5e154de8. main2 on 6c54abd2 reached 5.56× twice.
Both failed the fourth white-paper premise. The screen recording shows timeline y=513,
the target was y=531 and every subsequent pinch also started under the timeline. 5e154de8
brings the drawing to the centre of the unobstructed band and checks both fingers clear
the toolbar and dock. No app changes. Await combined rerun on both sources.
 Combined installed run at a253edc5 stopped both
tests at line 53 before strokes. 4.92848× instead of 5.56×. CanvasTouchCore uses the start
distance plus 8 pt for the outward movement, hence 344.72 / 70 ≈ 4.925. The test now starts
4 pt earlier per finger for either direction and prints transforms. Original checks unchanged.
No product changes. If results differ by device, measure the effective denominator
from endpoint separation / observed scale ratio. Compare its difference from the starting
separation against signed zoomSlop and check for clipped or missing gesture endpoints before
any change. Do not add a second corrective gesture between the two rapid zoom-outs.
 One visible cel, 3,768 vector strokes,
5000², Onion Skin off. Four direct red strokes and a blue line crossing the exposed edge.
Same gestures with and without waiting for the edited bake. One frame instead of five, frame
index zero instead of three, stock opaque brush and finger instead of Pencil. Existing simulator
delays widen the window. No inference about real latency from those delays. The recording
cannot establish missing pixels. e84295da and 113e2984 share WindowSurfaceView but differ in
live pair selection. Check the resulting pictures on both, then sharp zoom via the orchestrator.

Next only on lane assignment: read docs/TESTING.md whole, then inspect and run
~/PaintWork/dec26-livezoom/run installed and run main in that order. Installed extracts a
throwaway e84295da tree with only the fixture and tests overlaid. Each expects two UI tests.
Check the premise, counts, helper and identifier checks, project IDs, inspect attachments,
repeat without artificial delay. Watch for the first red or blue probes failing before the
gesture and verify actual size/transform and baked state. No product edits until a matching
red. If reproduced, read PERFORMANCE.md and scheduler specs before fixing and add a small
Playcheck guard. Commit, mutate, verify all affected classes. Otherwise record gaps in BUGS.
No iPad. No runs active. Remove NOTES before integration.

## Combined run for the layer worker

Overlay a253edc5 then 945ea592 and 5e154de8 into either disposable baseline or main build source before building.
From this worktree run `git diff 113e2984 5e154de8 -- PaintSoftware PaintSoftwareUITests PaintSoftware.xcodeproj | patch -p1 -d "$SOURCE"`. If the layer
fixture changed the same lines in UITestSeeds or the project, apply in separate builds.
No special seeding outside XCTest. For each ordinary landscape iPad 9 test-without-building
invocation add `-only-testing:PaintSoftwareUITests/LiveZoomUITests` beside the order selector.
Use TEST_RUNNER_PAINT_TEST_ORIENTATION=landscape and serial execution. Keep the xcresult
with its attachments and log (LIVEZOOM). Standalone commands from this tree if needed:
`~/PaintWork/dec26-livezoom/run installed` and `~/PaintWork/dec26-livezoom/run main`.

Invalid if the original blue line, clean white drawing area, close-up with all four red
strokes, far end outside the viewport, scale checks, live or baked state or timeline
premises fail. A failure of these is fixture work, not evidence of the owner's bug.
Only after those guards pass, a missing distant line with red strokes present at fit or
below and both visible after settling would specifically support the recorded symptom.
Missing red alone is a separate symptom. Preserve the early and settled pictures either way.
