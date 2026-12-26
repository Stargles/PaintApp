# TODO 32 · Live drawing after a pinch

Dec 26. Branch rebased at 29aec21a. No active runs. Await the orchestrator's native lane.
Installed fixture moved through two setup failures. Corrected 8 pt of gesture slop and
cleared the timeline at y=513. Commit 688d9db8 is byte-identical to 5e154de8 for the test.
On 6c54abd2 the corrected fixture failed on the owner's symptom. Inspected
~/PaintWork/dec26-order/red2-pictures and red2.log. Four red marks stayed up, the
blue line and the paper stopped at the old view in the first two screenshots, first
blue on sample 4, still grey around that, control correct on sample 1. Installed source
rerun handled by layerorder. One isolated 3,768-stroke cel rather than five frames,
direct touch instead of Pencil, stock red brush. Simulator-only draw and bake delays
expose the window. No inference about real latency.

Candidate 770cd1a4, gate and stronger paper check 7fe99861. Not yet built. CanvasPictureView
covers only an opted-in partial live layer, raster or half outside its actual drawn quad.
BakedFrameWindow shares the Coordinator reduction and binds a <=512² RGBA preview (1 MiB
budget per part) to the same successful off-main draw and existing latest-wins presentation.
A skipped revision or exposure of an earlier repair refreshes it. LayerPicture tracks the
union of writes per revision under its existing fence. No saved-format changes. Hazards:
a first partial draw pays one reduction, a replacement may briefly hold two previews and
masks, refused free bytes leave only the usual sharp window. Verify CA mask/transparency,
cost and sharp-branch integration. Merge around sharp's held frame scheduling by changing
only the reduction call and moving that function to the end of BakedFrameWindow. Stroke
and layer host edits only opt in at property initialization.

Next when granted: read docs/TESTING.md whole before tests. One Debug run via
~/PaintWork/dec26-livezoom/run candidate (check script before use, remove stale
installed wrapper). Include LiveZoomUITests, PlaycheckGateUITests/testFreshStrokesAndDistantInkAppearTogetherAfterZoomOut,
BakedFrameWindowLogicTests, LayerPictureLogicTests, PictureSourceLogicTests,
CanvasLayerFilterLogicTests, CanvasPresentationLogicTests, WindowSurfaceViewLogicTests,
ZoomEdgesUITests. Reconcile xcresult and static counts. Check helper, identifiers,
project IDs. Extract attachments and inspect while fingers move as well as first fit,
below fit and settled. Mutation proof after commit including removing cover on the
actual gate, skipped revisions, disjoint damage, mask, byte bound, release and cancellation.
Then timings and broad relevant UI with lane scheduling by the orchestrator. No iPad,
no fast tier. Delete NOTES before handoff for integration.
