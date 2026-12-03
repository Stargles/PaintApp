# NOTES — TODO 14, stroke flicker after lift (tmp/dec2-flicker)

## Goal and done-bar
Coordinator update (owner: flicker gone on 3be42ffc): answer why InkContinuityUITests missed it; a test red on a
pre-3be42ffc commit under the nearly-full seam and green on main; NO speculative fix if main is clean; flicker check
in the playcheck gate. Done-bar: fast tier Debug+Release reconciled, check-ui-* clean, touched UI classes run,
playcheck GREEN incl. the new phase, pbxproj dup check [], mutation of the new assertions, NOTES deleted. No merge/install.

## State
Branch tmp/dec2-flicker. c7a2301a = gate change (PlaycheckGateUITests phase "6 quick strokes"; nearly-full test at
1300 MiB ballast; watched==6). Earlier: 70c60bd6 probe watches every lifted stroke. Sims: udid (playcheck),
udid2 (mutation) in ~/PaintWork/dec2-flicker-evidence/. Mutation worktree ~/PaintWork/PaintApp-dec2-flicker-mut
(detached c7a2301a + "never retire held ink" under -uiTestInkProbe) — delete when done.
Running: Release playcheck (evidence/playcheck.out), mutation run (evidence/mut1.log).

## Decisions and why
- No app fix: main shows no flicker (probe + simctl screen recording) under no pressure, iPad pace, nearly full.
- Ballast 1300: old a56856d3 (+ cherry-picked 9e3c7141 seam) -> 3400 R1 refusals, strokes faint, watched 0 = RED;
  main at 1300 -> no R1 refusal, watched 6 dips 0 = GREEN. At 850/1100 old is green (no R1 refusal).
- Playcheck phase sits right after "bake" (canvas still at fit, so paper-relative stroke positions hold).

## Dead ends
- Screen-recording scan (scan.py) produced false "transients" in some movies (misaligned frames near app
  launch/exit); always confirm by tiling frames with ffmpeg.
- Old build at 850/1100/1200/1250 ballast: no visible flicker in the recording either.

## Live hypotheses
- None open on main. Probe reads the model layer tree (layer.render(in:)), not the render server.

## Gotchas
- graphify-out/graph.json only in the main tree.
- simctl recordVideo is portrait 1620x2160 for the landscape app: video (vx,vy) = (1620-Y, X).

## Next step
Read playcheck.out and mut1.log; then fast tier Debug and Release (docs/TESTING.md command, own sim), run
InkContinuityUITests whole, pbxproj check, delete NOTES.md, delete sims/mut worktree/evidence not cited.
