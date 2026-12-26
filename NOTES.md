# TODO 32 · Live drawing after a pinch

Dec 26. Test-only a253edc5, no builds, tests or fixes. One visible cel, 3,768 vector strokes,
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
