# NOTES — TODO 14, stroke flicker after lift (tmp/dec2-flicker)

## Goal and done-bar
Coordinator update (owner: flicker gone on 3be42ffc): answer why InkContinuityUITests missed it; a test red on a
pre-3be42ffc commit under the nearly-full seam and green on main; NO speculative fix if main is clean; flicker check
in the playcheck gate. Done-bar: fast tier Debug+Release reconciled, check-ui-* clean, touched UI classes run,
playcheck GREEN incl. the new phase, pbxproj dup check [], mutation of the new assertions, NOTES deleted. No merge/install.

## State
Branch tmp/dec2-flicker head 72cff576. Commits: probe watches every lifted stroke (paper point only until the next
stroke begins); owner-scene tests (nearly full at 1300 MiB); playcheck phases "6 quick strokes" (after Move) and
"3 strokes from rest, composited"; FIX ee5110f3 CanvasView.takeDownTheBakeOnceTheLiveHostsDraw.
STOPPED by the owner (Dec 2): nothing running; simulators and the mutation worktree deleted. The last playcheck with
both new phases (72cff576) and its reverted-fix mutation were killed unfinished. Last GREEN playcheck: aaeb154b
(quick-strokes phase only, Release, app peak 1123 MiB). Fast tier Debug green at 70c60bd6-era tree only; Release
fast tier never run. Evidence kept: ~/PaintWork/dec2-flicker-evidence/comp1.mov + EVIDENCE-composited-stroke-start-vanish.png.

## Decisions and why
- Owner case (flat row, a56856d3): not reproducible as a visible flicker in the sim; 1300 MiB ballast on a56856d3 =
  3,400 R1 refusals, strokes faint and unwatched -> RED; main GREEN. 3be42ffc's work is what fixed his case.
- REMAINING CASE on main, fixed: composited scene (a blend layer -> canvas on the bake at rest). At every stroke's
  touch-down updateSandwich took the bake down in the same turn it un-blanked the active host, whose first window
  draw is async -> whole layer gone 1-3 frames (screen recording comp1.mov; EVIDENCE-composited-stroke-start-vanish.png).
  Old probe hid it: it stopped watching a stroke when the next began. Fix reuses hasItsPictureReady (rule 10).
- Playcheck strokes phase after Move: before the fill it made the fill half-opaque? (fill failed when strokes came
  first; moved, green — cause not proven).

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
Owner stopped the item. If resumed: Release playcheck at head (both phases) + the reverted-ee5110f3 mutation playcheck,
fast tier Debug and Release, pbxproj check (no test file was added), then delete NOTES.md.
