# TODO 32 · Live drawing after a pinch

Dec 26. Owner failure confirmed twice, e84295da and 6c54abd2, see ~/PaintWork/dec26-order.
4 red strokes remained while the far blue line and paper vanished until picture 4 after a pinch.
Control correct from picture 1. Used a 3,768-stroke cel, direct touch, simulator-only delays to
expose the race. No device claims. Candidate 0a2772ef and 84c61d40, Debug built eec4c1b9 and
12 selectors running via ~/PaintWork/dec26-livezoom/run candidate. Check -summary.json, logs
and ./check candidate from same evidence folder, export attachments, inspect. Extra test in
next build covers odd bitmap stride, disjoint damage and abandoned writes. UI identifier and
helper checks and project IDs clean. No Release, iPad or fast tier. No rebase.

Lane only by agreement with root. Run mutation scripts ~/PaintWork/dec26-livezoom/mutate fault1
and fault2 separately (restore automatically in finally, check status). Confirm real red and no
unexplained failures. Then moving (longer 1.2 s pinch with a MidGestureSampler). Inspect both
frames in motion and first fit, below fit and settled on iPad 9. Check reduction cost and count.
Run restored broad Debug including CanvasPresenterLogicTests, InkContinuityUITests,
PlaybackSurfaceUITests and SandwichCompositingUITests. Sharp zoom worker moving the bake to a
reusable pair, share drawReduced when integrating. Delete NOTES before handover.
