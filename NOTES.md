# TODO 20 • Dec 26
Goal: reproduce a Layers tap putting the lower drawing over the upper. Installed e84295da
first, then current 6c54abd2. No product edits until reproduced. Brief in
~/PaintWork/dec26-queue/WORKER.md. Evidence report in ~/PaintWork/dec26-recordings/REPORT.md.
The Dec 25 zoom recording has one visible layer and no row tap. Dec 3 records a tap
4 → 2 but no stack. A Move lift is a different issue. Old tmp/dec3-order had an earlier
Multiply red before TODO 190, and its tests missed the tap transition.
4c76d5bf adds six LayerOrderUITests with a sampler around both selections, current markers,
old/new crossings and exposed ink. Neither compiled nor run. The Multiply preview allows
new ink alone to be ungraded during the hold. Check sample colours and bake premises first.
Next: await explicit native lane, read docs/TESTING.md whole. Two detached sources under
~/PaintWork/dec26-order/{installed,main}-source-git have 4c76d5bf and a253edc5 patches
only. Both reverse checks pass. Check disk/load and run ~/PaintWork/dec26-order/run installed
then main. Expected six layer and two live zoom tests on each. Share logs, xcresults and
pictures immediately with root for zoom triage. See ec0e86f0:NOTES.md for zoom premises.
Reverse only those overlays before removing clean detached trees. Delete own dd.
Record gaps in BUGS, notify root before CanvasView edits, remove NOTES on integration.

First-run evidence under ~/PaintWork/dec26-order/{installed,main}.xcresult: 8 each,
four plain scenarios passed each. On both, raster under Multiply flashed blue during
the lower row tap with the two arms intact. Not proof of the owner's exact stack.
A vector stroke stayed blue awaiting the intentionally blocked bake. Both zoom tests
stopped at their first scale check. 62230a1a uses a finite bake where the new ink
previews ungraded and captures failure, 945ea592 updates zoom. main2 in progress.
25bb888d adds the gate and the next commit is a candidate fix, neither built yet.

Dec 26. main2 caught the actual wrong blue crossing with the row already highlighted.
Vector Multiply passed after its bake. red2 caught a flash of all white, then blue
through red under neutral HSV. red2 includes zoom 5e154de8, valid blue missing while
all four fresh marks show, green baked control. Retain for live worker.
mutation.xcresult failed the Playcheck crossing and both logic assertions as expected.
Fix candidate fbfe7070 + 9bab0572, final test setup c781eac0. Running fix1 with
byte-compared source, no zoom seed. Need check pictures, replay full LayerOrder and
covering UI in Debug then installed LiveZoom 5e154de8. No Release or install.

fix1 all 59 green, inspected black Multiply and red HSV crossings with Raster 1
selected at 1080×810. focused still running 06:31 UTC (second StrokeUndoScene,
eraser passed). Expected 78 incl. one opt-in measure. No other native jobs. Then
~/PaintWork/dec26-order/mutate-probes and ./again installed installed-final LiveZoomUITests.
Installed source staged with zoom only. Preserve red2 and installed-final for live worker.
Send root main2-UnbakedRasterUnderMultiply-First wrong crossing — Tap lower.png
and fix1-UnbakedRasterUnderMultiply-Tap lower.png. Keep pre-tap stale picture
and raster visibility fixes together. No rebase or integration without root.
