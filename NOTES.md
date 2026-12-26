# TODO 20 • Dec 26
Goal: reproduce a Layers tap putting the lower drawing over the upper. Installed e84295da
first, then current 470cd5b4. No product edits until reproduced. Brief in
~/PaintWork/dec26-queue/WORKER.md. Evidence report in ~/PaintWork/dec26-recordings/REPORT.md.
The Dec 25 zoom recording has one visible layer and no row tap. Dec 3 records a tap
4 → 2 but no stack. A Move lift is a different issue. Old tmp/dec3-order had an earlier
Multiply red before TODO 190, and its tests missed the tap transition.
00ea700a adds six LayerOrderUITests with a sampler around both selections, current markers,
old/new crossings and exposed ink. Neither compiled nor run. The Multiply preview allows
new ink alone to be ungraded during the hold. Check sample colours and bake premises first.
Next: wait for root's native lane. Read docs/TESTING.md whole before any test. Check disk/load,
apply 00ea700a test diff alone to a new detached tree at e84295da under ~/PaintWork, drive
both in Debug serially via buildlock/simlock and inspect pictures. Record gaps in BUGS.
Notify root before any CanvasView edit, and release lane promptly. Remove NOTES at integration.
