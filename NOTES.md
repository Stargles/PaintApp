# NOTES — tmp/dec4-red15 (worker hand-off, temporary: delete before merge)

## 1. Goal and done-bar
Make the 15 red UI tests (TODO.md "Red or untriaged UI tests") green on an iPad (9th generation) simulator of our
own, on current main; triage each app bug vs test premise; red → fix → green, mutation-check app fixes; never weaken
an assertion. Interpolation's failure, if in the old engine, is explained and left to TODO 40. Also re-run the
tap-away helper's other callers (GraphEditor, CanvasTransformFreeze, TextSession, TimelineAndUndo UI tests). Fast
tier Release 0 failed. Report < 40 lines to the orchestrator; no merge, no TODO.md/SESSION_LOG edits.

## 2. State
Worktree ~/PaintWork/PaintApp-dec4-red15, branch tmp/dec4-red15 from origin/main 6978093d. Own sim: UDID in
`.sim_udid` (9AB8FCCD-8DA1-490E-933D-EDF910690BE7, "dec4-red15", iPad 9th gen, iOS 26.5) — delete it when done.
Commits: fabdc16b premises; df47313c crash-catcher app fix + Guide premise; 8827e462 mip-grid (REVERTED by 7e480ec9 —
fixed nothing); dff2b1d5 stream-only slow-draw seam. Evidence + batch logs: ~/PaintWork/dec4-red15-evidence/
(run1 = baseline on main: 14 red, SelectionAndMove deny-outside already green). Batch runner:
`~/PaintWork/dec4-red15-evidence/run.sh <name> Class[/test]...` (simlock, own sim, prints results, CPU idle).
e1daf95a Interpolate bar layout (Commit was under Reproject). run4: StreamPlacement 13/13 green; run5: Interpolation
green. **Running:** run6 = tap-away callers (GraphEditor x3 classes, CanvasTransformFreeze, TextSession,
TimelineGesture, UndoAndLayerHistory) → run6.log.

## 3. Per test — verdict and status
GREEN (run2/run3): AnimatedDistort (premise: 2-px line on iPad 9, row scan 600→1500), Distort (rows placed by
measured block height), InkUnderTransform lasso + wand (timeline collapsed; Select bar covered paper rows 0.5–0.7),
FillLiveAdjust threshold (reuses drawClosedSquareFixture, moved to a file-private extension), Sandwich every-stroke
(second stroke above dockTop), FolderGraphBand (options panel covered the probe; read with panel shut, reopen),
Guide (patch over visiblePaperRect; effect bar covered host middle; run1's "menu never opened" did not recur),
CrashCatcher both (APP BUG, simulator-only: unarmed runs wrote foreground marks; `UncleanExitWatch.isArmed` gates
check + marks; new test does unarmed foreground kill → armed launch shows no notice; red in run2, green in run3),
Playcheck (skips unless PLAYCHECK_FOOTPRINT_CSV — fails by design outside tools/playcheck.sh; NOT yet run via
tools/playcheck.sh on this branch), SelectionAndMove deny-outside (green on main already).
StreamPlacement Move-to-brush + Undo-while-window-waits GREEN (run4). Premise: the tests say "the vector base renders
normally; only the window seam is delayed", but since ebb92458 (Nov 19) layer/onion pictures draw through
WindowSurfaceView, so `-uiTestSlowWindowDrawMillis` slowed the base too (ghost at old spot / Undo not shown). New
`-uiTestSlowStreamWindowDrawMillis` → `WindowSurfaceView.streamWindowDrawDelay`, only `isStreamWindow` views.
Interpolation GREEN (run5): APP BUG — on iPad 9 portrait the ZStack command row drew Reproject over Commit (hit
point {-1,-1}); CommandRowLayout wraps to two lines when the sides don't fit. NOT the ARAP engine (app stayed idle). UnlandedInk testBothStrokesSurviveTheRenderLanding: STILL RED (19–20/255), see 5.

## 4. Decisions and why
Premise fixes change where the test touches/reads, never what it asserts. Playcheck skip follows TESTING.md
(opt-in suite gates on its env var). Stream seam split rather than slowing the base: the tests' stated subject is
ordering behind the stream window. Mip-grid alignment reverted: identical pixels before/after = it fixed nothing.

## 5. Dead ends / live hypotheses
UnlandedInk: second stroke's edge before landing [243,162,35,26,155,241] vs after [253,164,19,17,156,255]; the first
stroke is identical before/after. Only on iPad 9 (canvas minified 0.736 screen px per canvas px; 13" is ~1:1 where
0 was MEASURED). Ruled out: scratch window origin off the mip grid. Hypothesis: the just-lifted stroke is held as the
live walk / stale cel-content render (vector render slowed 4 s) placed at a fractional canvas y (2.716 canvas px per
pt on iPad 9), while the base re-stamps the stored refit — a sub-pixel geometry difference that minification shows.
DIAGNOSIS (code, INFERRED): base = CanvasPictureView → BakedFrameWindow.draw, CG resample (.medium/.low by budget)
into a screen-res surface (since ebb92458, Nov 19); held ink = UIImage through CA trilinear. Two minifiers → edge
differs at 0.736. Design call (which resampler is truth) → report as open regression, do not loosen the bound.

## 6. Gotchas
canvas.host covers the whole window; on upright iPad 9 the timeline covers host y > ~0.64 and Select/effect/interpolate
bars ride above it — use visiblePaperRect/dockTop. Interpolate bar lives inside timeline.panel (dockTop includes it).
`-uiTestSlowWindowDrawMillis` slows EVERY WindowSurfaceView (canvas picture, baked frame, fills, edits, shapes).
Machine load: 0% idle at start, 27–69% idle later (logged per run).

## 7. Next step
Read run6 results. Then `tools/playcheck.sh $(cat .sim_udid)`, fast tier Debug + Release (TESTING.md command,
own sim), UnlandedInk per 5, then report and delete NOTES.md + the simulator.
