# Known Issues

Open issues only. A fixed entry is deleted — the fix lives in its commit, test and code comment, and `git log -p BUGS.md`
holds the old text. **(status unverified)** = no fix was found, but the entry has not been re-run since it was filed.
Each entry: symptom, evidence, cause if known, next step. The last section keeps stubs of closed entries that source
comments still cite.

## Near-tie opacity setup cannot reach half in the layer test — Dec 28

Run 105011 on f20783e1 in UI 01. The fading and merging case
failed after 203 seconds, attempting a layer opacity of 0.5
within 0.005. The same group passed on the preceding binary.
The actual control showed 52%. Seven distinct distances in 24
probes. A below-target reading at 42.5 pt and above-target
reading at 41.5 pt inverted the interval. Then the test sent
41.5 pt repeatedly. Earlier passes landed at 41 and 43.5 pt.
Isolate, replay these traces and check every helper caller.
Preserve the exact gesture outcome and both colour winners.

## Record my actions not found during the layer-stack check — Dec 28

Combined 051941 UI 10 on 43b8769d. SceneRecordingUITests
failed at PaintUITestCase.swift:1542 before its three stack
changes. Inspect the visible menu, accessibility and test
preconditions. Rerun the same method alone. See TODO.
A Settings scroll began from a stale, negative accessibility
frame during entry, before it reached its settled position.
The test dragged outside the window and returned to Gallery.
516b1658 corrected that interaction, but its new visibility
check failed for recorder.share in the adjacent manual recording
test. Retain that red and verify all four classes after correction.
See the 051941 footage. No app failure established.

## Blue stroke fringe at half resolution after reopening — Dec 28

Experimental cold startup c1728b66, additional crop outside
existing assertions. At the same traced pose 3,747 of 715,000
pixels changed at the fringe. One three-pixel sampling step
shifted across the blue threshold, maximum RGB difference 16.
This does not establish lost ink. The ordinary eight
full-size old and new picture crops matched exactly. Compare
against a matched earlier half-size control. See TODO 32.

## Before editor layout the app allocates whole images — Dec 28

Experimental 32e1102a. Two private 1024² editor opens chose
whole pictures for both pair and bake before any real viewport.
The drawn scene also allocated a 4,194,304-byte LayerPicture.
Empty did not. Refusing the first requests prevented the vector
probe from firing. Isolate that check before considering any
larger editor launch. See TODO 32 and editor-16k-audit.md.

## Temporary blocky edges when zooming a held stroke — Dec 28

Experimental 32e1102a on a 5000² drawing after lifting.
The screen region is 2048×1580 pixels. Before the normal layer
picture arrived two first-zoom probes registered 134 and
119 instead of below 100. Pressure and resident frames matched
exactly. Once sharp detail arrived these became 15 and 10.
Compared under the same hold. On 227d5dac both probes were
15 and 10 on the first and settled zoom pictures. The same
transform at the same coverage means a real first-picture
regression in the new asynchronous presenter. The first pan
also differs by 1,142 pixels. The settled versions are exact.
See ~/PaintWork/dec28-brushjoin/ab-20261228T090732-comparison.

## A refused brush cell blanks the stroke until refresh — Dec 28

Experimental 227d5dac, 2048² vector drawing via simulated touch.
A single 30,720-byte refusal during movement at x734 hid previously
visible ink and the rest of the stroke through lift. Both ends and
all seven sampled points white. Refresh showed all seven, the next
edit and two Undos worked. Unforced control passed every stage.
See ~/PaintWork/dec27-liftcontrol/NOTES.md and TODO 32. Preserve
both complete gestures and the measured memory refusal. No claim
of lost saved artwork or exposure on the installed build.
StrokeScratch stops accepting dabs after one refused allocation.
The stroke walk continues consuming samples, but the live view
clears and no preview survives lift. Check partial and repeated
refusals, semitransparent overlaps, cancellation and Undo.

## Film preview saves, interrupted work and shared disk use — Dec 29

Four focused Debug tests failed on tmp/dec26-f6 f50d17c2,
no skips. See ~/PaintWork/dec26-f6/risk-20261229T000721Z.
The scheduler test found work still holding memory when asked to
release it. The save test found zero cancellations instead of one.
The late preview test found abandoned work in a restore point.
The two stores retained 49,496 bytes under a 41,104 byte cap
and the accounting covered only 8,392. Disposable fixtures only.
Keep this branch out of the release until corrected and checked.

- Check that a queued task holding a memory grant really gives it back when
  the scheduler asks. The Dec 7 checkpoint ignored the answer returned by
  parkWhileOutranked. Time a waiting edit and verify memory is actually freed.
- Take a save immediately after editing a drawing, before the ordinary view
  update runs. If cleanFramesOnDisk records that edit first, verify the stale
  bake is still cancelled and the edit is counted exactly once. Compare to
  the same sequence with no save. Preserve the existing recovery behavior.

Check actual retained files and accounting after restart. Pause
a preview writer before it publishes and replace or rename the project. The
last preview must match the actual saved revision. Also check that a touch
can interrupt a closed shot decode. See ~/PaintWork/dec26-f6.

## 16K house edit no longer fits its original budget with the tile-edge change — Dec 26

b2781e18 restored exact stored and live stroke edges using the actual reach
of each brush. In the wider run the normal 16,383² house failed on edit while
previous pictures remained visible. A 5 MiB background request was refused
under the original 80 MiB budget. The trace showed 52 MiB of prior windows
and a 20 MiB ring. 5,216,704 bytes were free but the guarded patch needed
5,760,000. The obsolete door picture retained 16 MiB after returning to fit.
Fixed on the unmerged branch at 48cab21a. Per-draw release in the real
presenter keeps the old displayed picture drawable and the edit under budget.

## A live vector tile edge differs from the whole drawing — Dec 26

All three bands at 2048² on tmp/dec26-liveboard compared against whole
references. Four green bytes were 51 vs 52 at x=128/256, at the start
of a tile. Adding two overlapping native pixels around the tile made the
three horizontal comparisons exact. Verify vertical, corner and partial
tile cases and that the stored frame uses the same coverage. Keep the
unmodified full drawing as the reference.

## Revisited ink differs after dense brush storage spills — Dec 27

On tmp/dec26-scratch 369f12e3, fd138c86 failed. While the published
preview held 2,383,872 bytes, 36 writes released zero source bytes.
The next 36 reads preceded 436,064 wrong channel bytes in live ink
and 439,619 / 110,152 at display levels 0/1. The next pass wrote and
read three and still differed by 436,452. The ordinary control had
exact pixels. Verify first divergence, reference, ownership and actual
disk state before identifying a cause. No evidence of saved project
loss. See ~/PaintWork/dec26-scratch/final-guards-dec27-1813.log.
Matched app and tests on 4d14e847. Verify whether nonzero origins
are applied twice to the first edit after the grid is reconstituted.
Keep a zero-origin control and check real storage before concluding.
The ordinary brush can also reuse a window away from zero after a
spill. 0ac02cc7 isolates storage, 38afbdd7 is unverified on the
experimental branch. Test the actual ordinary path on c6d01f09 with
the different repair clip in 7ee0592a. No claim of a device failure.
Verified Dec 27 on c0873408. Restoring the double subtraction
reproduced both mismatch counts. Restoring 38afbdd7 instead passed
all nine controls. Held preview retention remains, see below.

## Current-size brush drops the continued mark after evicting its window — Dec 27

On ec3c28fc, the c6d01f09 candidate with extra controls, a real
constrained allocation on a 384² drawing evicted the brush window.
Round Hard near 256 added no ink on the next mark. The preview and
raster landing differed and only one of two writes and reads occurred.
The initial control near 32 passed. Two of four tests failed, both
exercising brush storage. The vector repair and turned texture
comparisons passed. See ~/PaintWork/dec27-brushorigin/red.log.
This is an engine reproduction. No device or saved-project conclusion.
The brush had already subtracted the window's position. Applying
it again to the touched cells skipped local ink once a tile grid
existed. a7b39a8d keeps local bounds for single and grouped stamps.
The same four Debug cases passed, including two disk versions and
Undo. All seven deliberate changes failed their own checks. Four
of four passed again on clean a7b39a8d. See 0f0a2e17:NOTES.md.
On a simulated real raster drag, eviction and readmission with
the old subtraction left a short dash. On a7b39a8d the entire line
matched the ordinary control at lift and settled. Undo cleared it.
See ~/PaintWork/dec27-evictui/{old,fixed}/evict-lift.png and
measurements.txt. On combined 9856645b. Wider release checks remain.

## Full-size PNG export asks for an entire decoded picture — Dec 27

The real Export This Frame session on c0873408 refused one full
1539×1537 BGRA buffer of 9,461,772 bytes under a 4 MiB allowance.
A single tile fit. Export did not read any more tiles. See
~/PaintWork/dec26-liveboard/cold-png.log and TODO 32. The independent
Mac encoder test was bounded and pixel-exact. The iOS simulator on
9e2b901c passed the 4 MiB case with one open and exactly 16 tile
reads. See ~/PaintWork/dec26-liveboard/png1.log. Cancellation and
damaged input exposed a separate problem. ImageIO left a hidden
partial file beside the intended output, two assertions in one of
seven tests. Isolate and clean the complete private encoder workspace
without sweeping the parent directory. Recheck the visible output
and errors on this experimental branch before integration.
On 22297db4 a 65×521 picture with a damaged second compressed tile
rebuilt correctly once, but the progress display dropped from 50%
to zero during recovery. See ~/PaintWork/dec26-liveboard/pngred.log.
Require progress to move forward through recovery as it does in video.
227e615a isolates ImageIO in an owned directory and preserves progress
through recovery. The 124 Debug checks including cold export passed on
the experimental iOS simulator branch. Five grouped faults caught,
both full export classes 57/57 restored. The 16,383×1,153 fixture
also passed, every pixel checked. See TODO 32 for the remaining
height and device checks. No release or hardware run.

## A dense stroke can occupy an entire board’s worth of memory — Dec 27

On e772a366 a crossing 768² stroke revisiting the cells held 2,383,872
bytes of source even though a whole plain board takes 2,359,296 bytes.
Paper doubles the live bytes, with another 2,396,304 for the full-scale
display. The diagonal result does not bound arbitrary ink. Keep the
public cap and use small pressure fixtures. Check whether the stored
stroke, old view and working set survive eviction through the actual
pen-up path before any product change. See TODO 32.
On 22dfcf26 the held pan and zoom check failed six assertions after
scratch was released. All 251,308 bytes of disk backing were gone,
2,383,872 source bytes remained and no read was needed. All visible
ink was correct. Recovery from storage after lift remains unproved.
See 227d5dac:NOTES.md and ~/PaintWork/dec26-liveboard/pngheld2.log.

## Create Canvas unavailable to the small landscape test — Dec 27

The iPhone SE 3 test on 057056a7 stopped in the size picker. After
entering 5000 in both fields, the Height keyboard covered Create Canvas.
Portrait also failed. Tapping Presets left the number pad up. A drag
along the exposed scroll margin left Create covered in portrait too.
See phone-dec27-1741 and b27ed673:NOTES.md. Screenshots
and UI trees in ~/PaintWork/dec26-scratch/phone-dec27-1736-images/
and phone-dec27-1739-images/. See also the separate Dec 8 iPad case.
The layout and input behavior match origin/main and c6d01f09. The sheet
ignores the keyboard. The phone number pad has no dismissal control.
A preset drops focus but overwrites the typed values. Kevin was asked
about a reachable Create versus a keyboard Done button in TODO 32.
Scroll ends at 100% in both orientations. Landscape Create starts
at 306.5 pt and keyboard at 215, portrait at 598.5 and 432. Cancel
also overlaps the portrait title. See 2aa59614:NOTES.md and 2d0dcb6d.

Dec 29. The unchanged 2aa59614 control reproduced both blocked
Create taps with a real number pad. The disposable A layout
accepted the tap from landscape, both fields 5000. The resulting
editor's Settings button was at y −78 and could not be tapped.
The image also had a system banner. The preset label peeks out
behind the raised button. Keep the Settings failure separate
from keyboard reachability. Compare the other dismissal route
and an independent gallery entry before attributing the offset.
See dec27-picker/views/proof-A-20261229012640/landscape.
On the fresh phone-class run there was no banner. The same
Settings position and missing toolbar recurred. The last preset,
720 × 1280, was absent from the query. Check actual scroll reach
before calling it missing. Cancel and size refusal passed. The
landscape refusal picture does not show a legible reason above
the raised button. Some attachments from the older tests also
cut off the right edge. Check with a full landscape capture.
Portrait opened 5000 × 5000 but the editor controls do not all
fit. iPad 9 landscape verified size and all four tests passed.
No floating keyboard visible on this iPad simulation.
Trial B still had no toolbar after Done, scroll and Create.
It passed the portrait size check and four iPad checks. Same
two failures in the full phone class. After a real scroll the
720 × 1280 preset is visible. See proof-B-20261229014058 in
the same folder. Both layouts have title overlap in portrait.
Preserve tests of both a legible refusal and Create reach.

## Long diagonal Redo misses its first sample — Dec 27

057056a7 on tmp/dec26-scratch. In the 1080×810 iPad 9 simulator the
first drawn diagonal and Undo passed, then the first ink assertion after
Redo failed at (0.26855, 0.18671). All three LiveZoom cases passed.
The diagonal failure repeated in isolation. All seven samples remained
blank until the entire picture returned after the deliberate 8 s render
and bake delays. The new brush first showed 7/7 at +14.5311 s. With the
same UI driver and exact old 48cab21a app, 7/7 first appeared at +14.7821 s.
No evidence that the sparse change caused this. The immediate guard stays
red. Check everyday Redo with real drawing work before changing the app.
See ~/PaintWork/dec26-scratch/gestures-dec27-1731 and TODO 32.
The separate seeded scene retains existing strokes after Undo and
shows both Redos immediately. Check the empty layer separately. See
~/PaintWork/dec27-redocompare/REPORT.md for the comparison.
On the combined app 9856645b with tests on 11c76d81, ordinary
Redo showed all seven points in the first sample. Deliberate
delay lost all seven until the new base arrived. Undo retired
the held picture on the empty revision. Redo did not restore
that overlay. No ordinary timing claim. See ~/PaintWork/dec27-focus.
Busy 5000² 1/1 on 11c76d81 with the 183afa02 test. All seven marks
returned immediately and the other artwork remained exact at the
checked locations. The held stroke retired on the Redo revision 4.
The empty Undo did not retire it first. This is the third ordering,
different from both earlier runs. See ~/PaintWork/dec27-focus/next/busy4.
Timing excluded under memory pressure. Preserve the delayed red.
Correction to the 183afa02 hypothesis. The live pair event requires
overHost. Hiding the grade still left it in an isolated folder.
The separate case removing the grade with the layer panel exercised
aroundHost on a busy drawing. 1/1, 7/7 on first Redo, other ink intact.
The committed image had already retired the held stroke before Undo.
Both ordinary routes passed the visible test. The slow pending case
remains open. See ~/PaintWork/dec27-focus/next/busyremoved.

## Sparse brush differs at cell boundaries and the refusal control stayed live — Dec 27

83e91afe. Debug guard 1/3 passed. Plain at levels 0/1/2 differs by
4,532/814/179 channel bytes. Textured differs by 3,356/617/138. The
separate lift comparison admitted 52 differing pixels (largest 4) in
plain ink. The pressure test expected a refusal and got none. Diagnose
both before any scale trial. See ~/PaintWork/dec26-scratch/guard-dec27-1619b.log
and its xcresult. The memory improvement alone cannot qualify the change.
d999f3b1 kept the whole touching dab and exposed disjoint interiors.
The 768 KiB test had allowed older textures to spill. On 057056a7 the
three original controls now pass, exact at every level and on lift. A
deliberate refusal before and after splitting produced no stale preview.
Verify against the uncorrected branch and check larger strokes.

## Live vector preview spans the whole board on one diagonal — Dec 26

The 2048² brush probe on tmp/dec26-liveboard shows a short mark retains
74,736 bytes and a horizontal line 884,736. A long diagonal retains the entire
16,777,216-byte board and peaks at 48,617,416. For a textured stroke the peak
is 49,474,532. Cancellation releases the picture. All committed samples match.
On tmp/dec26-scratch 057056a7, the same plain 2048² stroke now peaks at
2,863,104 bytes. Textured peaks at 5,584,896. A guarded 16,383² plain
diagonal peaked at 23,048,192 source bytes, held 22,906,880 through lift,
with zero held after retirement or cancel. All three local comparisons
were exact. See TODO 32 for display charges and remaining checks. Verify
dense strokes, the live editor and device before increasing the limit.

## A rotated sharp crop chooses a different neighboring texel twice — Dec 26

On tmp/dec19-sharpzoom, 5e49f553 extended the identical-input comparison to
13 camera positions with two margins. 587796e8 fixed the separate paper
boundary. At (600.25,500.75), 1.21×, +0.30 rotation, a source starting at
x=512 instead of 0 still changes blue by 37 at (65,114) and (40,242).
Source x is 623.999980475 or 572.999981565. Y and alpha match. Both margin
sizes and both clips show the same origin dependence. At +0.31 both origins
already match, despite simple Float math predicting errors. Preserve the
whole-image reference. No magic bias, wider tolerance, full picture buffer
or per-pixel corrections. See ~/PaintWork/dec26-zoom.
The separate macOS proof in ~/PaintWork/dec26-samplephase reproduces all
16 controls. Independent strips failed 20/44 comparisons. A direct provider
preserving the full logical dimensions passed eight cases but missed three
samples on 0.3001 with no margin. In classify-result.txt the limited and
complete data providers always agreed, but 28/48 cases differed from the
original. The discrepancies include interior pixels. The problem persists
with all source bytes available and identical margins. Row reads also
grew with source width, up to 3,709,440 bytes in this small experiment.
A repeating bitmap anchored at zero reproduced the 16 controls and used
at most 122,500 source pixels, but disagreed in 143/181 comparisons.
Both tile sizes failed. See ~/PaintWork/dec26-originproof/result.txt.
Do not cherry-pick the sharp path or tune a bias against the fixtures.

## The first new picture after stepping at high zoom is softer — Dec 26

Same ink and camera in Release, 2b29eb43 vs 76409b75. At the new diagonal the
sharpest neighboring-value difference is 77 in the baseline and 61 in the first
candidate sample, 78 by the next captured picture. The temporary reduced view
is correct for the new frame but loses detail. See ~/PaintWork/dec26-zoom/
release-pairs/step-corner-detail.png and step-0.34.png. Check the earliest safe
read for that visible area and actual picture sharpness. Never hold back a step
or paint the prior drawing on the new frame to force a sharp first picture.

## The three-frame zoom comparison timed out before the first gesture — Dec 26

`~/PaintWork/dec26-zoom/base2/run.log`, 2b29eb43, 5000² with 6,900 strokes. Did not
finish all three bakes in 300 seconds. The helper reports six from another fixture.
Use the actual scene's count or a count-independent message in this shared helper.
Peak held 938 MiB, one refused request, 17 evictions. An identical retry had no
refusal and 19 evictions. Both reached two of three baked. The bar reads '0', the
unbaked index of the first frame. Mac memory pressure lasted seven minutes during
the retry. Earlier reference builds finished in 283–290 seconds. In a separate
trace on 2b29eb43, frame 2 completed at 13 strips and frame 3 at 25. The last
frame reached 31 total by the deadline with three attempts, no refusals or retries
and the correct drawing visible. The renderer was making progress. No timings for
the gestures are available from these runs. Check the unmodified scene in Release.
See ~/PaintWork/dec26-zoom/baseline-diagnostic/progress.log.

## A top edge of the sketched cube floats free during a turn — Dec 26

On 2b29eb43 the original two-drawing sketch shows a large gap and a free stroke above
it around 45–55% in either direction. Neither the long nor the short turn explains this
break. All six pairs preserve the original endpoint samples. See `~/PaintWork/dec26-turn`,
`cube-comparison.png` and `cube-reference.png`. These show the engine's actual vector
outlines. Paired line IDs show A7→C3 and A8→C7 reversed, with partial matches
on two others. At 50% the two short-turn corners are 14–24 px from visible ink,
against ≤1 px at the endpoints. Confirm the visible failure in the app and check
pairing and visibility separately. Do not force the long turn from two drawings.


## Stroke and Undo tests stalled during a single simulator run — Dec 26

On 5776d9d3 in ~/PaintWork/dec26-tapstress/final.xcresult, two
StrokeUndoSceneUITests failed. testAStrokeErasedBeforeItsPictureLandsKeepsItsUncutInkOnScreen
timed out obtaining a screenshot at 1188.544 s. testAStrokeUndoneAndRedoneShowsTheRightPictureAtOnce
missed its frame-1 bake premise and took 1913.160 s. The host reported
prolonged memory pressure with only one simulator and xcodebuild. It is
unknown whether those failures involve the app, host or test infrastructure.
The erase run reached Cut at 114.8 s and then waited until 1188.27 s.
The second waited from 12.81 to 950.46 s for Create and from 955.03 to
1910.98 s for a canvas lookup. Preserve separate timing evidence in each run.
Both passed on the same app in the Dec 27 isolation. All four Undo and
Redo transitions were right at first sample, zero wrong. One Undo did
not finish background work within 40 s but showed the correct picture.
No thresholds or app changes. Preserve the old logs and verify the
combined suite. The cause of the original stalls is unconfirmed.

Dec 28, separate settling failure. In 115543 on ee296af8,
UI 11 reported the visible uncut stroke correctly after Cut.
After Undo, the 400 s wait for the background frame timed out.
The test continued to get fresh responses. The bar stayed
0-1, live stroke, one entry and five rebuilds. Host pressure
was warning, CPU idle 83% at one late sample, no thermal
warning. No process stack from the failed method. Separate
from both Dec 26 accessibility stalls. 153939 single case
passed on identical binaries with pressure warning too.
Before Undo that run had already shown the 2500² bake. In
the failed case the live picture was still held. Establish
the same phase before drawing a conclusion. Keep 400s.
Diagnostic 171541 matched actual Undo entry in both cases.
First Undo restored the black line, second removed it and
kept the red and blue seed. Landed and live settled after
56.4 and 54.4 s with finite delays. Both times the worker
was on frame two, edited frame one queued in the live case.
The test did not exercise an in-flight frame-one Cut.
180820 finished-control pass with exact token. Pending
premise missed the active job. Brush revision three was
cancelled and Cut revision four accepted after a single
14.056s finite delay. When sampled the app was idle and
no longer rendering. Diagnostic timed out waiting for its
first gesture condition, zero Undo events. Separate from
the original failure after Undo. Keep original red.
184224 observed the real worker instead of a cached label.
Live matched job 5, frame one. First Undo at +3.516s into
14.0046 s wait, second +4.264s on same cancelled token.
Old token cancelled after wait, job 6 accepted restoration,
bar clear and pictures correct. The other arm deferred
job 5 before the delay and eventually accepted job 11.
Its entry condition was never met and it did not test Undo.
No 400s post-Undo stall reproduced by these timings.

## Upper blue vector stroke disappears during the five-layer tap test — Dec 26

b91e8012, LayerOrderUITests/testLowerVectorTapWhileUpperStrokeIsStillUnbaked.
The first run (1/71) and isolated repeat (1/73) each lost the blue vector
stroke once at the crossings and over plain paper after selecting Layer 3.
The Layer 5 thumbnail still contains blue. The stroke returns before the
bake. See ~/PaintWork/dec23-a5/layer-witness-b91e8012. The installed
source e84295da also failed on the simulator on 8bc3e8ad (test only),
1/74 pictures missing the same blue. Correct again before the bake.
See ~/PaintWork/dec26-tapstress/installed.log and installed-shots.
On 5cacde3e it happened again on the return tap (1/73). The 19241f4d
trace logged both transitions switching to the old full image while
the source ink still needed the live layers. Its first missing picture
on returning to Layer 5 falls inside that switch. Both 2048² checks
missed the loss, including one with delayed window draws. Use the
5000² case. A persistent reversal at rest remains unverified.
88e2e4f9 passed 39/39. 1174869d also passed a stronger test with a
translucent layer, three taps, a stroke and Undo while still dirty. Restoring
the old rule brought back the loss for 3 of 138 samples and failed the
logic test. Re-including the new host too soon failed the ownership test,
though the screen did not catch that brief duplicate. Keeping the duplicate
visible longer turned grey 127 into 64 in 76 of 137 pictures and failed the
screen check. See ~/PaintWork/dec26-tapstress/strong-shots and m1–m3 logs.

**Unresolved second failure in the restored larger run.** 5776d9d3 retained
the fresh blue, but the first lower tap briefly lost the selected grey bar
in 1/138 samples. The reference grey went white at 820010547.721 between
good pictures at .459 and .980. See ~/PaintWork/dec26-tapstress/final.log.
Dec 27 delayed surface trace, 4/150 wrong. The two surrounding parts
replaced the displayed group while its new active host had no front.
First fault sampled at 820081860.834, first new active front at .841.
See ~/PaintWork/dec26-tapstress/handoff/trace-*.png. The live cut must
take ownership only when all replacement pieces can be displayed.
8ed3456b kept the new layer masked while preparing its first window.
39 logic checks and the install gesture passed, 141/141 samples right.
Without preparing the middle, 5/141 samples lost grey again (128 → 255)
and the logic check failed. Restored and narrowed preparation to the
held switch in 92839797. All 184 pictures in the restored delayed
test passed under brief pressure. With the ordinary window timing all
135/135 were correct. 265 IDs matched, 264 passes and one optional skip.
In c6d01f09 on tmp/dec26-combined only. See the paired evidence in
~/PaintWork/dec26-tapstress/handoff/REPORT.md. The original persistent
Test1 reversal still has no witness. Release checks remain.

## Timeline covers the 3D ring — Dec 26

The two rows cover the lower arc at iPad 9 landscape. See
~/PaintWork/dec23-a5/ring-red-b91e8012.png. On 0410a846 the single row
clears the ring by about 14 pt. The blank sideways picture was taken
early. e7ce73d1 waits for and verifies changed visible ink. Both passed.
Mutation and combined checks remain before integration.

## Figure disappears after Done with a colour grade and delayed redraw — Dec 26

On 95962ff5 the normal-speed control passed earlier but adding an existing
500 ms window delay produced zero figure points at picture 10/31 with the
view still live. See ~/PaintWork/dec23-a5/arrow-grade-green.xcresult. A
separate trace shows two missing pictures. The live figure is retired at
4191 ms based on a still-visible host. When the colour grade takes over,
that host is hidden before the new lower image is ready. Check the
destination used after Done, the moment of replacement and teardown.
11ba77f4 checks that the intended lower picture is ready. The two delayed
Done checks and camera Undo all passed. Restoring just the old rule lost
the figure on sample 10/32. The original slow-bake test missed two other
faults, early retirement without grading and skipping a redraw on leaving
the mask. Both faults also survived delayed drawing and removal of the
grade on 683aad05. The original ordinary case and the independent missing
derived picture both failed at sample eight. See MUTATION_MAP.md. Check
whether each surviving guard is reachable and necessary on its own.
On 11c76d81 the ordinary readiness guard was necessary. Its removal
flashed the old front view. The other removal passed because the
displayed revision was -1 and the stale-version check refreshed it
anyway. The first exposed picture was correct, 26 and 27 samples,
72 trace events each. A current-revision but incorrect front on that
transition is still unproved. See ~/PaintWork/dec27-focus/NOTES.md.

## Layer selection in the original Test1 recording remains unverified — Dec 26

The Dec 3 recording emits the destination index 2. Earlier device triage identifies
the source as vector index 4 and the build as 5870bc68. Neither is in the raw file.
See ~/PaintWork/dec26-layertrace/REPORT.md for the source of each observation.
It lacks the rest of the stack, frame contents and the pictures through the tap. Dec 25
shows one visible layer and no selection change. A persistent reversal of two ordinary
vector drawings at rest has not been reproduced. In simulator tests of `e84295da`
and `6c54abd2`, plain raster and vector pairs kept their order through selection,
drawing and lift with and without a bake. A vector drawing under Multiply kept the
existing crossing in place. The live stroke itself previews plain until the bake lands.

The separate transient raster failure under Multiply and the flash under an HSV
adjustment are covered by `LayerOrderUITests`. They do not establish the exact Dec 3
stack. To identify a remaining variant, replay a manual project capture with the
layer and bake snapshots. The recorder also needs time-aligned visible pictures from
before the row tap until the new frame is stable, with the displayed frame, live cut
and layers actually drawn by hosts. A model snapshot cannot show a transient overdraw.
Dec 27. Both manual cases from 55d73e9c on 11c76d81, identical to
candidate 9856645b in product code, failed exactly at the missing
layerSelectionPicture. In all four reviewed screenshots the red
vertical remained above the blue horizontal as expected. The 98-row
and 103-row manual recordings held the project and selected layer
but no displayed selection pictures. See ~/PaintWork/dec27-focus/next/layer.
This establishes the recording gap. The persistent reversal remains
unconfirmed.
A lifted Move's hole is a separate case.

## A pasted copy takes a deleted line's bend on a live in-between — Dec 21 (rare, left as is)
Bend a line on an in-between, copy and paste it in the key drawing, then delete the original: the copy takes the bend. The
app cannot tell this from deleting and redrawing the line, which Kevin ruled should keep its bend (TODO 40, Dec 19).
Repro kept out of the suite: `~/PaintWork/dec21-draworder/eng4-repro.swift`. A fix would have to notice the copy when it
is made. The other eight faults from the Dec 21 review are fixed.

## After a pinch out, onion skin strokes are cut at the old view's edge until the next redraw — Dec 22 (not fixed)
Found by the sharp zoom work, which does not touch the onion skin's drawing. It has no coarser picture underneath, so after a
pinch out its strokes stop at the edge of the earlier view until its own redraw lands. Seen on screen with the test's 2.5 s draw delay
(`~/PaintWork/dec19-sharpzoom`, `zoom-edges-after-pinch-out`). Dec 26: also seen after advancing a frame and panning,
even after the current drawing and paper reached the edge (`~/PaintWork/dec26-zoom/quickgreen2/evidence/first-pan-after-step.png`).
**Not known:** how long it shows on the iPad without that delay.

## Hide's bake can walk the layers 2.4 times as often as it needs — Dec 21 (explained, not fixed)
MEASURED: 269 layer walks against 73–110, limit 200, in `BakeStripWalkLogicTests.testHideScenesBakeLandsEveryFrame…`, on and
off in Release. `FrameBaker.stripPlan` sizes strips from `MemoryBudget.roomForLaterWork`, which counts only charged memos.
Layer pictures and resolved masks are held by their grants, so the plan misses room that admission would free. Pictures of
other frames standing after a scrub or Play make it cut the thinnest strips. Every frame still lands at the first try with
the right picture; the frame cache just fills later than it could. **Reproduced on purpose** by letting the shown frame's
mask go before the bake: 269 every time, and 269 on main at 090bb41a too, so it is older than the Dec 19 drawing work (`~/PaintWork/dec21-reds/repro-BakeStripWalkLogicTests.swift`). **Tried and reverted**
(708b48e9): counting those pictures as room gave 65 walks but deferred a frame, because the evicted bytes were not free yet.
Dec 27. 173083fe on combined 9856645b now returns 34 Metal walks
on that case and 24 CG in both Debug and Release. Original grouped
Debug fault returned 269. First standalone Release fault returned
91 Metal walks and 45 CG. CG missed the two-step channel limit by
one. Keep the unexpected result. See ~/PaintWork/dec26-hide/NOTES.md.
The independent Release comparison is open. No iPad measurement.

## Timing tests in the fast tier that one stall can fail — Dec 21 (test harness, on main)
`PerfBaselineTests.swift:1876` (half against full resolution), `:292` (sample-count ratio) and `:5177` (pen-up mint)
compare single samples. The layered preview test (`:2329`) times its own copy of the path, so an extra canvas-sized draw
in `StrokeCanvasView.refreshDisplay` stays green. `~/PaintWork/dec21-review/testfix.json`.

## The iPad's own slider ignores the first 10 pt of a drag, seen on Interpolate Timing — Dec 21 (TODO 40, not our code)
MEASURED on Kevin's iPad with his Pencil (five drags in the Dec 9 recordings, `~/PaintWork/dec9-interp-recs`): the stored
Timing value is (travel less 10 pt in the drag's first direction) / 537 pt, within 0.3 pt every time. So a nudge under about
10 pt, or 2% of Timing, does nothing and the thumb trails the pen by that much. Fill's Gap Closing slider does the same on
the simulator. The app mirrors the slider's value exactly. The 30–40 pt loss on fast simulator drags is XCUITest's event
spacing and did not show on the iPad. Both Dec 19 test reports came from this plus an unchecked `adjust`; the test now checks
where the thumb lands (tmp/dec19-timing, 95e98733, tests only). A bare finger is unmeasured. Kevin's choice is in TODO 40.

## Source test can miss unavailable files when run alone — Dec 19 (static review)
CanvasGeometryLogicTests.literalOccurrences can count zero matches if source files are unreadable.
The companion picker check catches a missing tree. All six affected classes passed on the Mac.
When changing the source checks for on-device testing, make an unreadable input fail the check itself.


## UI tests: a tap on Blend Mode while the layer options slide in opens nothing — December 14 (test harness; not fixed)
`DuplicateOffsetUITests.testAnArtistCanReachDuplicateOffsetAndTheBoxDragPaintsTheRim` failed once in the Dec 14 batch
(Release, "The Blend Mode menu must list Duplicate Offset") and passed alone on the same build. The same race the flicker
worker fixed in `PaintUITestCase.addDrawingGuide` (wait for `layerOptions.blendModeButton`, re-tap if the item is not up in
2 s). Next: one shared helper that opens the Blend Mode menu, used by every test that taps `layerOptions.blendModeButton`.

## Landscape: the text box's rotate knob is under the top toolbar while words are typed — December10 (artist-visible; not fixed)
With the keyboard up the Text card stands on it (host row ~0.17 on the 1080x810 iPad) and the follow pans the box above the card,
so a one-line box at the default size sits at y ~80-125 and its knob (36 pt above the top edge) at ~45, under the toolbar
(bottom 56). The words and the box's grips are in view; the knob is not. Not reachable by shrinking the text either (box +
knob need ~65 pt, the strip has ~70 minus the follow's margin). The knob is back when the Text card is away (the toolbar's colour
panel takes the dock) or the box is moved/edited without the keyboard. `RotationSnapUITests.testAFingerPressedBesideTheTextBoxKnob…`
reaches it that way in landscape. Next (needs a ruling): a shorter Text card while the keyboard is up (Size and Tracking only,
the other rows behind a "more"), or the knob drawn beside the box when its top is under the toolbar.

## Full UI suite on two clones: `UndoAtRestUITests` move-undo reads 1.2-1.4 s against its 1.0 s bound, 0.75 s alone — December10 (timing; not a regression)
MEASURED (Release, iPad 9 simulator, landscape): `testEveryToolsUndoAtRestShowsAtOnce` red in the two-clone full suite (move-undo 1.39 s, 1.18 s; the
other tools 0.2 s), green alone with move-undo 0.75-0.77 s on this branch AND on main (a681108e: 0.75 s), so not this branch's. The bound
leaves 0.25 s over the quiet figure and a loaded Mac spends it. Next: measure it on the iPad (the real bar) or give the simulator a looser bound.
`Scene3DOrbitBench.testAThreeSecondPoseDrag` read "stale dropped 0" on a Mac whose renders kept up (327 pictures for 326 moves) and asserted a drop;
the assertion is now conditional on a picture having fallen behind (fixed, green alone).

## Tool: `tools/playcheck.sh` boots its simulator before `SIMLOCK_TIMING` waits — Dec 9
While the timing hold waits for a quiet Mac, `tools/sim-reaper.sh` shuts the idle booted simulator; the footprint sampler then
loses `backboardd` and the gate fails "no footprint sample" (onion worker, Dec 9). **Fixed:** the reaper counts a simulator
named by a waiting `simlock.sh` or by the sampler as in use.

## After typing a size in New Canvas on the iPad, the first tap on Create does nothing — December8 (owner-visible; not fixed)
MEASURED (the owner's iPad, Release 0b5cd41e's harness run; screen recording of FirstFive run 3): a size field raises
iPadOS's **floating** number pad over the sheet, and the first tap outside it only puts the pad away. With both fields
reading 5000 the tap on Create was spent so: the sheet stayed and nothing said why. The same tap on the Height field right
after typing the Width only dismissed the pad (focus stayed on Width). A simulator (hardware keyboard) never shows it. The
harness puts the pad away first (`PaintUITestCase.setField`/`openNewCanvas`, f3ea5f45, a87e3172); the artist still meets
it. Next (needs a ruling): the sheet could put the pad away itself when a size is complete, or Create could act on the tap
that dismisses the pad.

## On the iPad, turning the HSV grade off takes 3.3–3.7 s to show the right picture — December9 (speed item; not a regression by the gate's rule)
MEASURED (`HideSceneUITests` on the owner's iPad, Release, the ship bar of 9b68c93d, Dec 9): `effect-off` shows the
correct picture 3.69 s (main-1) and 3.32 s (main-2) after the tap; `hide-grade` 4.43 / 4.52 s, `effect-on-undo` 3.13 /
3.00 s, `reorder` 4.72 / 9.52 s. 5e5bf15a never reaches the correct picture on `effect-off` (`wrong` in both pairs:
1.33 / 1.49 s to a picture with a wrong reading first), so by the orchestrator's ruling 2 (docs/DEVICE.md "The ship
gate") the base row counts as never correct and the gate passes it. Evidence `~/PaintWork/ship-9b68c93d/sweep/`,
`~/PaintWork/ship-a859fd7e/sweep/`. Next: why turning the grade off on a 5000² vector stack needs ~3.5 s on the iPad 9
(PERFORMANCE §39.3's per-strip grade), and why `reorder` varied 4.7 → 9.5 s between the two main runs.
## Interpolate changes the onion skin when key drawings are picked (Dec 9, fixed)
The owner confirmed Interpolate was on when the ghost disappeared on d2adfd87. The first fix kept
neighbours until two drawings were picked. Selecting the second still replaced the neighbours with
unmasked key drawings in fixed colours. Interpolate now uses the ordinary layer mask and onion settings
throughout. `InterpolateModeOnionSkinUITests` and Playcheck check the canvas before and after selection.

## Held stroke cut by the eraser: the rest of the stroke leaves the screen until the next picture — December8 (regression from f87bb2c3; **fixed** on `tmp/dec8-eraserfix`)
Found by the pre-ship review (`~/PaintWork/dec8-review/FINDINGS.md` #1). A stroke cut by the eraser in Cut (a new document's
mode) or Erase before its picture lands: `UnlandedInk.inDocument` hid the stroke's held picture once its ids left the
document, and every cutter gives the pieces fresh ids (`VectorCanvas.piece`). The eraser's own picture covers only its
swept box, so the rest of the stroke was off the screen until the next base or live pair landed — seconds of window on
Test1's shape, where the active layer's held ink stays up until the bake. Fix: `UnlandedInk.documentChanged` carries a
held picture's ink to the ids that replaced it in one step (`heirs`), read by `inDocument`; an Undo (ids leave, nothing
arrives) still hides it at once. Tests: `UnlandedInkLogicTests.testAHeldStrokeCutIntoPiecesStaysDrawnUntilABaseLands`,
`StrokeUndoSceneUITests.testAStrokeErasedBeforeItsPictureLandsKeepsItsUncutInkOnScreen`, PlaycheckGate's "stroke cut while
held" step.

## Minor, from the Dec 8 pre-ship review (`~/PaintWork/dec8-review/FINDINGS.md` #2–#4) — December8 (status unverified)
- **A cancelled or refused live-pair repair falls through to a whole-frame composite** (`LivePairRepair.picture(ofBand:)`,
  the `.repair` case): a mint cancelled by a step (rule 4), or whose 100 MiB repair buffer the budget refused at 5000²,
  then starts a whole composite of the band — wasted R1 work or a second refusal; no wrong pixel (a cancelled mint lands
  nothing). Next: return nil when the token is cancelled after a failed repair; a logic test with a pre-cancelled token.
- **The 3D spill-folder sweep can delete a still-live table's folder** (`Scene3DPictures.folder(in:)` removes every other
  entry under `bakes/<project>/scene3D/`): reopening a document while the earlier manager's table still spills or reads
  off main loses its tiles; the frame's composite fails until the next 3D picture lands. 3D layers only.
- **Every 3D picture landing re-queues every failed frame** (`FrameBaker.retryFailedFrames`, all documents receive the notification):
  a frame that fails for a non-3D reason is re-baked, and fails again, once per 3D picture that lands (one per frame in
  playback of an animated 3D layer) — bounded, not a spin. Next: retry only frames that read a 3D leaf.

## Move hides the rest of the active layer while the Move box is up — December7 (regression vs 5e5bf15a; **fixed** in batch 6, aff38d73 from `tmp/dec8-movehide` — FirstFiveMinutes Debug green on it, re-time on the sweep)
MEASURED (`ToolLatencyUITests`, the iPad 9 simulator, Release, one run a side on a loaded Mac — provisional): on main the
band and this frame's flag go white while a lifted piece stands in the Move box — `move-lift` 19 wrong readings,
`move-drag` 42; only the lifted piece draws. 5e5bf15a: `move-lift` 0 wrong. **Reproduced Dec 8 on main (363d15a2), Debug,
own simulator:** `FirstFiveMinutesUITests` move-lift 17 wrong, move-drag never right (113 wrong); `ToolLatencyUITests` 18 and
106 (`~/PaintWork/ship-ffm-evidence/gate.log`). The owner sees the rest of his drawing vanish
when he lifts a selection. Evidence `~/PaintWork/dec7-tools-evidence/r1-{main,b5e5}.log` (TOOLSCENE lines). Next: a worker
on the Move host (the layer under the box must keep drawing what the selection left); `FirstFiveMinutesUITests`'
`move-lift`/`move-drag` and the sweep go green with the fix.

## A fill tap draws the active layer over the layers above it and drops the grade for ~30 s — December7 (pre-existing; **fixed** in batch 6, 8f2ad117 from `tmp/dec8-playfix` — FirstFiveMinutes Debug green on it, re-time on the sweep)
MEASURED (`ToolLatencyUITests`' `fill-tap`, the iPad 9 simulator, Release, loaded Mac — provisional): after a fill inside
the ring the post reads red (the active layer over the layers above it) and the grade is gone for the whole 30 s watched,
on main (94 wrong readings) **and** on 5e5bf15a (91) — so it predates the scheduler. **Reproduced Dec 8 on main (363d15a2),
Debug, own simulator:** both `FirstFiveMinutesUITests` and `ToolLatencyUITests` read every probe red from 5 s after the tap
(the active layer over the post, the mark and the grade) — 101 wrong readings each, never right in 30 s
(`~/PaintWork/ship-ffm-evidence/gate.log`). Not yet seen on the iPad. Next: run
`FirstFiveMinutesUITests` on the iPad (its `fill-tap` step); if it shows there, a worker on how a fill's answer is
composited against the layers above (the live pair or the fill's own preview).

## Xcode cannot launch an app on the owner's iPad (CoreDeviceError 10004) — December7 (worked around for UI tests)
MEASURED (Dec 7, Debug, `BuildLabelUITests` through `tools/ipad-test.sh`): `XCUIApplication.launch()` asks Xcode to launch
`Starg.PaintSoftware.tests`; CoreDevice's launch action fails 0.2 s later with *"The process identifier of the launched
application could not be determined"*. No crash log. The same app, installed the same way, launches from `devicectl` (by
id and by path, with the test's environment, with the runner installed, right after a reinstall). Not the cause, each
tried alone: the antipattern checker, the Main Thread Checker, the executable's name (his app runs as `PaintSoftware`
too), the signature. INFERRED cause: Xcode 26.6 (SDK 26.5) has no device support for the iPad's iOS 27.2.1 (*"Error
locating DeviceSupport directory"*). Workaround: `RunnerInFront` sends the launch to XCTest's platform launcher when the
script asks — red without it, green with it, same build. Next: after an Xcode update, run one UI class with
`TEST_RUNNER_PAINT_PLATFORM_LAUNCH` unset; if green, drop the workaround.

## Undo of held ink: two cases the Dec 7 fix leaves — December7 (case 2 fixed on `tmp/dec8-undorest` but Move, §44.1)
The fix (`UnlandedInk.inDocument`, the ink-only pair skip in `CanvasView.liveRebuildIsDue`) draws a held stroke only
while the document holds it and answers its Undo/Redo without a new pair. Left: (1) an eraser's held window
(`replacesBase`, no known ink) on an ink-only host stays up after its Undo until the pair or the bake lands — the old
behaviour, now only for the eraser; (2) an Undo of a stroke the bake already holds (the canvas at rest, held ink gone with
the blanking) remakes the pair, two composites, as on main — MEASURED Dec 8 (Release, simulator): a Redo tapped at rest
1.7–2.5 s, and every Undo row of the tool sweep (pen, eraser, fill, Move, Liquify, other layer) 1.5–3.7 s on the fix
and on main alike. This is TODO's "Undo shows ~2 s late on main for every tool" row. **Case 2 fixed on
`tmp/dec8-undorest`** (PERFORMANCE §44.1): the held pair is repaired over the window the Undo changed, 0.26–0.73 s for
every tool but Move (1.1–1.6 s, the canvas at rest ~1 s before the pair shows — open). Next for case 1: a held
eraser window carries the elements it replaced, so `inDocument` can drop it too.

## Release playcheck: the Liquify grab answered late (`liquify_picture=1` in r1lateBy) — December8
MEASURED (batch 6, Release, own iPad 9 simulator, Mac swapping 3–8 GB): `PlaycheckGateUITests.swift:230` red, *"no
Liquify picture or lift answered late"*, on the batch tip twice and at the batch's playfix landing (before
`tmp/dec7-liquify`) once — so not the Liquify branch.
**Cause (Dec 8, `tmp/dec8-playcheck`):** the first live answer drew the 5000² layer picture onto the 1,401² live grid through
CoreGraphics on one core. The new per-kind late record (`r1lateLast:` on `canvas.host`, `name=waited/ran/landed` ms) read
`liquify_picture=0/141/141` with the touch-down picture 85 ms (`lqshown:` …`/85:cut`); red on main d65a221f and on the
HSV branch alike (3 of 3 runs). **Fix** (LIQUIFY.md §8.6): the standing picture is filtered onto the grid by
`CanvasFilter.draw`, in bands on every core (`LiquifySession.filtered`, route `filter`). Bench, Release: touch-down
51–100 → 18–58 ms, first answer 61–114 → 39–77 ms. Playcheck after (Release, idle % and 1-min load at start → end): run 3 GREEN
(72 → 70 %, 40 → 9; touch-down 9 ms); run 4 red `liquify_picture=4/108/112` (load 8 → 71, 5-min 88: void by the
3×cores rule); run 5 red `0/128/130` (61 → 63 %, 38 → 18); runs 6, 7, 8 GREEN (68 → 79 %, 76 → 81 %, 81 → 82 %; load 18 → 6,
5 → 7, 7 → 34), touch-down 5–9 ms. Fix sha: 30cb256b. **Open, thin margin:** the first tick's advance (first textures, upload
and two waited command buffers on a GPU shared with the bake and the live pair; `lqshown:`'s `advance+image`) was 33+1 and
82+7 ms in runs 7–8, so a loaded Mac can still push the first answer past 100 ms. Next if it reds again: make the grid's
textures and upload part of the touch-down's admission, or time the advance's GPU wait against the bake's in-flight strips.

## Release playcheck: Move memory 1,176.8 MiB vs 1,165 on the HSV branch — noise, not the branch — December8
MEASURED (Release, own iPad 9 simulator, app peak by "move"): main d65a221f 1,103 (47 → 1 % idle); `tmp/dec8-hsvsettle`
+ this branch 1,057 (42 → 61 % idle), 1,137 (62 → 67 %), 1,115, 1,118; batch 6 on main 1,107 / 1,137 / 1,135. The HSV
branch's code (`StripedCompositor.hidingGradesWithNoInkIn`) returns the strip untouched when no leaf carries an
ink-bounded grade, and the scene has none before the gate's HSV phase, so it cannot move the Move's peak. One reading of
1,176.8 against 1,057–1,137 elsewhere is run-to-run spread; no product change. The margin is thin (bound 1,165): the
Move's budget peak is 1,268–1,321 with `MetalCompositor:694` (a strip's working set) granted past the budget `[holds]`
14 times a run — the Dec 7 entry below.

## Fast tier: dead canvas address reuse — fixed Dec 19
The Dec 9 Release and Dec 19 Debug and Release runs failed before checking eviction because the allocator
never reused an address. `MemoryBudgetLogicTests` now places a released canvas's record at the successor's
address in the test bundle. Removing the owner check leaves the live memo after background eviction.
Omitting the collision fails the setup assertion. Both mutations verified in Debug.

## The live 3D render waited for the main thread — fixed Dec 19
The serial Debug and Release failures started when an earlier test left a picture listener registered.
An observer on `OperationQueue.main` made the render wait for main to handle its notification while
main waited for the answer. Keeping a document's listener active in
`Scene3DLayerLogicTests.testAnAnswerNeverWaitsOnTheBakesParkedRender` reproduced the same 20 s
timeout alone. `FrameBaker` now schedules the retry asynchronously and cancels the subscription
on close or release. In Debug, making the answer wait for the bake again reduced two renders to one.
Disabling the retry left both frames that needed the picture unavailable. Both checks passed after restoration.

## FirstFiveMinutesUITests: one Undo tap lost or late, the rest of the run reads odd — December8 (flake, not reproduced)
Batch 6 Debug run 1: `eraser-cut-undo` never showed the stroke back in 30 s, and the next Undo (`pen-undo-again`) brought
it back ~6 s later. That reads as the cut-undo's tap not taken, so the document ran one step behind and every later
stroke-dependent step read `odd`. Three later runs (batch tip, playfix landing, Undo landing) showed `eraser-cut-undo` in
5.5–6.3 s, and run 2 at the tip passed whole (1,263 s). Evidence `~/PaintWork/b6-evidence/ffm-debug.log`. Next: if it recurs, log the Undo button's taps against the
history's step count.

## A 3D layer drawn blank after Done or Add under load — December7 (half fixed: the bake; the hosts unverified)
MEASURED: `Scene3DSessionUITests` read blank paper for 15 s after Done 1 run in 2 (A3 worker, 56–80 % idle); A4's
4-clone gate had `Scene3DLayerUITests` and `Scene3DAnimationUITests` find no figure after Add (both green alone).
**Cause found for the bake** (A4, `FrameBakerLogicTests.testAFrameWhose3DPictureFailedIsBakedOnceThePictureLands`,
red without the fix): a 3D render that comes back nil for a reason other than the budget (an engine error, a GPU under
load) failed the frame's composite, the frame was marked clean so it would not spin, and nothing asked again while its
key stood. Fixed: `Scene3DPictures.landed` re-queues exactly those frames (`FrameBaker.retryFailedFrames`). Not yet
shown: whether a layer host showing an unbaked frame re-asks a nil 3D picture. Next: on the next red, both UI tests'
failure messages carry `canvas.host`'s label (`picture:` says bake, live or hosts).

## Selecting a 3D figure: one cold main span of 5.6 ms before the first orbit — December7 (status unverified: not reproduced)
MEASURED once on the iPad 9, Release, fresh process (`Scene3DOrbitBench`): one 5.6 ms main span between the selecting tap
and the first orbit. Not seen again: two later fresh Release runs on the iPad (Dec 7, at `12217804` and on `tmp/dec7-a3`)
with the `PAINTAPP_STACKS` catcher at 3 ms watching from before the tap printed no stack over 3 ms and no span over 4
ms. Next: if it shows again, the catcher (`TEST_RUNNER_PAINTAPP_STACKS=1
TEST_RUNNER_PAINTAPP_STACKS_MS=3`) prints main's stack; move what it names off main (SCHEDULER.md).

## Liquify's CPU fallback skips admission and is slow — December7 (INFERRED, not reproduced)
When `encodeLiquifyDabs` returns nil — no Metal, `MemoryBudget` refuses its scratch (his app runs near the limit: jetsam
reports Nov 30 / Dec 3 show it at 1,160 and 1,259 MiB frontmost), or a texture fails — `LiquifyDabs.fill` and
`LiquifyLive.advance` fall back to `LiquifyDabs.referenceApply`, unadmitted and slow: MEASURED in Release on the A13 at
0.3–5 s of one core for a 120 px drag over 480² (paper tip slowest), so a canvas-sized lift could take tens of seconds on
its lane. Frontmost it is slow, not killed. Next: count those fallbacks in a recording before changing anything. (Found
while fixing the iPad tier's killed Liquify tests, `8517cbc3`: the test runner hit iOS's background CPU limit.)
**Not the Dec 7 "once every 2 s"** (recording `20261207-201912`): the budget refused nothing at a Liquify site through
the drag (refusals only at FrameBakeStore, the compositor and a bake's give-back); that was the touch-down picture's walk
(LIQUIFY.md §8.5). Liquify ticks are recorded now (`liquifyTick`, `liquifyTouchDown` spans): a fallback tick shows as a
`liquifyTick` of hundreds of ms with no refusal beside it.

## The raster Duplicate's lift, and a Puppet bend landed without its settling job, still run on main — December7
The raster Move's lift and set-down and Puppet's vector commit moved onto their lanes on Dec 7 (LASSO_MOVE.md §4 rule
12). Left on main, same shape: `beginDuplicate`'s raster arm (a `FrameRecipe` composite or `PixelOps.rasterize`, then
`maskedPiece`, canvas-sized), and a vector Puppet bend landed by a door that cannot wait for the lane (`landPuppetNow`:
a save, a tool or mode switch) re-bases the float's lift by mapping its points on main (ink-sized, INFERRED a few ms at
18k points). Not measured. Next: Duplicate onto `moveLiftLane`'s pattern (its landing inserts the layer); for
`landPuppetNow`, have each live answer carry the rebased lift or make those doors wait as the raster bend does.
Also open (INFERRED, untested): an edit that checks only `commitAllInteractiveState`, not `commitEditsInFlight`
(`placeImportedSound`, a Liquify commit and the like) could record its undo step ahead of a pending set-down, which
lands later and so sits above it. Next: a logic test per such door: start a set-down, run the edit, assert the step order.

## PerfBaselineTests: two machine-load flakes in the Release fast tier — December6–7
`testWhatLeavingToTheGalleryCosts` asserts `encodeThreads > 1`; the Dec 6 Release fast tier (main `1cb8f3a6`) saw 1 at
0.1 % idle (its only failure); passed twice alone. `concurrentPerform` keeps every iteration on the caller when no core
is free: the assertion measures the machine. Next: assert the walk *may* fan out, or make the count a perf figure.
`testCompositeCostGrowsRoughlyLinearlyWithLayerCount` (4× layers < 12× cost): the Dec 7 batch (main `83f96f04`, ~50 %
idle, fast tier 6152/6157) measured 14.9×; alone twice it passed at 2.79× (5.8 % idle) and 1.43× (52 % idle). A ratio of
two wall-clock timings under clone load. Next: time each size warm and take the minimum of several samples.

## A frame's bake on a Test1-sized scene fails a dozen times before it lands — December6
`HideSceneUITests`' 5000² scene (Release, Mac sim; `~/PaintWork/dec5-hide-evidence/run7.t`): frame 2's R3 bake composite
returned nil 12 times (2.8–18.7 s each, 81 s in all) before landing, in 72 strips of 70 rows, each walking its band of
every layer (~1 s a strip at 4,142 strokes). Whether each nil is a refusal or a cancel by the next edit is not proven.
Costs settled time and a core, not the shown picture. Next: record why a bake composite returns nil (refused, cancelled,
outranked), rerun, and stop retrying a refused frame until room changes. **Dec 7:** one cause fixed on this branch — a
refused strip plan retried unchanged at `MetalCompositor:694` (`FrameBaker.stripPlan`, PERFORMANCE §39.5); whether these
12 nils were it is not proven. Next: count the deferrals of a Release HideScene run on the fix. **Dec 7, Debug:** on a
Mac at load average 100–290 the seed's first bake did not land in 400 s, origin/main and `tmp/dec7-undo` alike (five
launches; ~34 s at 27 % idle earlier that evening). `sample` of the stalled app: the bake queue inside
`StripedCompositor.assemble` → `PixelOps.rasterizeUncached` → `BrushStamper.stampStroke` — compositing, CPU, each strip
walking the layer's strokes. `canvas.host`'s `walks:` bake count stays 0 until a walk completes, so it reads as a stall.

## The autosave's gallery thumbnail composites as an answer (R1) — December6
`ProjectStore.renderThumbnail` calls `thumbnailRecipe?.composite()` on `saveQueue` outside any job, so it is admitted as
`.answer` and pins the leaves it reads. Small (sized to `thumbnailBounds`; cost low, INFERRED), but SCHEDULER.md puts
autosave in R3. Next: bind it `.later` (`JobClass.$outsideAJob`) once parked R3 work is checked not to hold a save main
waits for.

## A popover whose host view disappears re-presents itself when the host comes back (status unverified)
`CanvasPresentationModifier`'s `onDisappear` clears the registry but not the site's presented flag (documented in
`CanvasManager.swift`), so a popover open when its host left (D4 is the first conditional control) comes back with it.
Next: a UI test that opens the popover, hides its host, shows it again, and asserts no popover.

## StreamLive: a layer-row tap is lost on a cold first run — December5
`StreamLiveUITests.testSwitchingToAnotherLayerAndBackKeepsTheStreamFollowing`, 6 iterations: the cold first tap on
`layerPanel.row.0`, 0.36 s after the rail opened, selected nothing; the other 5 switched. Test premise (row still sliding
in) or app bug (tap dropped after opening) unknown; no row exposes its selection. Evidence:
`~/PaintWork/dec5-integ-evidence/streamfix/` (`iter.log`, `failB-small.png`).

## StreamLive's hidden stream on a moving screen fails in its own class run, passes alone — December5
`StreamLiveUITests.testAHiddenStreamLayerOnAMovingScreenNeverMarksTheTimelineUnbaked`: red in both serial class runs
("The canvas never showed blue; its centre reads (255,255,255)"), green alone and in the four-clone full suite — a leak
between tests (TESTING.md), not yet found. Evidence: `~/PaintWork/dec5-integ-evidence/streamfix/class.log`; `hidden/`
evidence deleted.

---

# Tests and the install gate

## A bucket fill of open paper at 5000² re-runs seven times: Debug playcheck's fill is red, Release takes 8 s — December8
Playcheck's *"the fill landed where it was tapped"* (20 s) is red in **Debug** only: 3 of 3 for `tmp/dec8-movehide`, and
here on main's code 1 of 2 playcheck runs plus `FillOnTheOwnersSceneUITests` with a 20 s bound (MEASURED: tap to picture
22–25 s). In **Release** it passed 2 of 2: the render took 7.4 s, 8.3 s tap to picture (simulator, Mac 40–60 % idle) —
an R1 answer 80× past its 100 ms, counted as `r1lateBy fill_render`. Nothing is drawn until the last window lands.
Cause (MEASURED, per-window timings, `NSLog` on the fill lane): the tap is on paper that reaches the canvas edge, so
`FillWindow.grown` re-runs the fill in seven windows — 1024², 1536², 1920×1728, 2160×1836 at scale 1 (the 1/8 and 1/16
steps 27f64b95 added to stay at scale 1 under the mend's 80 % reserve), then 5000×2128, 5000×4256, 5000² at scale 0.69,
0.49, 0.45, each preparing its reference again (Release 0.2 s a scale-1 window, 1.5–2.7 s a scaled one: the scaled
`prepareFillReference` path plus `neighbourMask`). Every faster sequence changes the picture of some region: fewer creep
steps send a mid-sized region to scale < 1 (softer edge, and the owner's Nov 16 Rough Ink mend went off that way); a
jump straight to the canvas makes a region of half the canvas coarser (0.45 against 0.69). Progressive previews would
show windows that are not trusted at their rim. **An owner ruling (render the A/B)** before any change; the playcheck
gate itself is Release (PERFORMANCE.md), where this passes.

## Release playcheck on main reached the app budget at the undos and the Move — December8
Two Release playchecks on main's code (sim 40–60 % idle): app peak 1,166 MiB at "4 undos" and 1,196 at "move" against
1,165, both past the fill. At the fill the budget showed `StripedComposite:180 +190 MiB [waited]` past its limit: the
live pair minted beside the fill because a fill on the active layer moved the cut — fixed on `tmp/dec8-playfix`
(b6813438): two Release playchecks there peaked 1,137 and 1,055 MiB at the fill (main 1,140 and 1,145), no overdraft at
the fill. **Still red at the Move** once (1,175 MiB; the other run passed the Move at 1,137 and went red at "6 quick strokes",
`watched=0`, the known flake below): the Move's peak is two 190 MiB strips, 381 MiB of layer pictures and a
`VectorLayer:7012 +95 MiB [pastPeak]` overdraft — the Move lift's own cut (`tmp/dec8-movehide` changes it); not fixed here.

## Playcheck's HSV bound (30 s) is missed on a loaded Mac, origin/main too — December5
Dec 28, ee296af8, remaining88-triage 155114. Playcheck
passed five cases, missed HSV in the memory test. At
30.1 s bar 2–3 still showing. A later assertion snapshot
found the bar clear and no active bake. First clear read
at +37.58 s, no exact end time. Sampler found app peak
1,193.1 MiB vs 1,165. First new high between samples at
method 381.01 and 382.01, after HSV tap at 380.26, before
wait at 382.80. Prior high 1,141.6 MiB. At 382.01 actual
current 1,068.8 MiB. Server max 332.2 vs 450. The failed
assertion was the 30 s deadline. Deadline census is later.
Check attribution separately from that failure.
Memory pressure warning. See ~/PaintWork/dec26-combined.
Same-binary isolated 170030 also missed 30 s, bar 2–3,
first clear at +37.63. App high 1,192.4 MiB first sampled
at 388.86, after tap at 387.47 and before wait at 390.01.
Server max 331.8 MiB. Both over limit only in app peak.
Warning again. Media analysis had been flagged on the private
simulator at 17:07:44 and at 17:08:56 UTC. Check timing
before attributing either problem to the host.
Dec 28 paired diagnostic. With the current Playcheck on
both, ee296af8 ended at +39.381s and the four prior app
files from bc27a535 at +37.185s, timed from grade commit.
The new app peaked at 1,227.6 MiB during live rendering,
before any of the six frame jobs. The old app's peak was
1,142.1 during Fill. Both had clean pictures and six marks.
Early brush values and cache residency differed. This rules
out a new deadline failure unique to ee296af8. It does not
clear the excess memory or identify the source of the rise.
See ~/PaintWork/dec26-combined/HSV-CONTROL-REVIEW.md and
the two matched runs. The first diagnostic build failed on
a trace-only autoclosure. Both use the same corrected logger.
Dec 27, bc27a535, restored quick-stroke setup. Seven marks correct
through Cut. Sole Debug Playcheck failure at 30.1 s, bar 3 still
outstanding. First seen clear at the 33.6 s poll. The gap is the
sampling cadence. See ~/PaintWork/dec27-strokecheck/HSV.md. Peak
app 1,141 MiB, server 332 MiB. Both peaked before the tap.
The Mac reported a sustained pressure warning. Preserve this result
and the original bound. No claim about causality. Repeat on the
combined app with no pressure warning. See ~/PaintWork/dec27-strokecheck.
`PlaycheckGateUITests` (every frame re-baked under HSV within 30 s). MEASURED at 0–50 % idle: origin/main `b249f729`
34.2 s; the landing branch 41.7 s and 27.1 s; 17.1 s on a quieter run. Dec 3, once: 61.7 s with load 10 → 132 (12–13 s
either side) — at 30 s the bake's strips walked bands while the live pair's two graded halves (190 MiB) were held
(SCHEDULER_DESIGN §10). A simulator's bake time is the Mac's load: the bound needs the run's CPU idle beside it, or the
iPad.
**Dec 8, reproduced cold without playcheck** (`EffectSwitchSettleUITests`, the owner's scene, no fill or other edit
before): Release at 45 % idle, under HSV the bars had not settled at 30 s (bar `3-5` left); back at Normal they settled
in 1.14 s. Debug: bar `4-5` at 30 s, Normal 1.10 s. A job log on the scheduler (every answer's wait and run, every
checkpoint parked over 0.3 s) showed one live pair for the switch (5.7 s Debug) and then no answer at all, and the bake
parked once for 0.3 s: **the bake is not held by answers or the touch — a graded frame's composite is itself the
cost** (per-frame split not yet measured). Not the fill: refuted (no fill in this run; playcheck's fill is undone four
steps before its HSV pick). Neither Release playcheck run on main reached this phase (both red earlier on the app
budget, see "Release playcheck on main reached the app budget"). Next: time one graded frame's bake by stage
(MaskResolver, strips, the HSV pass) at 5000² — SCHEDULER_DESIGN S6 / VIEWPORT_RENDER territory.

**Dec 19, Debug Playcheck on Path app code `aa618b87`** on the iPad 9 simulator passed the owner drawing,
then missed the same HSV deadline in the separate memory test. At 30.1 s only bar `3` remained
(`bake=comp3`). It cleared by 33.6 s. The later assertion printed the already idle state. Peak memory
was 1,108.2 MiB for the app and 332.4 MiB for backboardd. Mac CPU idle was 94.64% before the run and
58.2% at pan, with memory pressure reported during the run. No CPU sample at the deadline.
Interpolate had closed before erasing. The toolbar can still check Path selection, which is false
and skips the span lookup. The card, guide capture and Path button do no work during the HSV bake.
No change to grading, baking or the deadline. The combined Dec 19 Release Playcheck passed both tests.
HSV settled in 7.2 s and Normal in 1.1 s. Debug evidence in
`~/PaintWork/dec19-path/gate/{test.log,playcheck.xcresult,footprint.csv}`.

## Playcheck's play tap started nothing once on a 0 %-idle Mac; the sound assertion took the blame — December7
On b6b87b2b's batch run, line 105 read *"the scene's sound played for the 12 s of play (value nil)"*. The value was
`silent` (a running device always reads `sound N`), because play never started. Test t0 = 02:53:03.6, so the play tap
was synthesized at 02:54:32.0 and the stop tap at 02:54:45.4. The app's only `AVAudioEngine start` came at 02:54:45.77,
so the *stop* tap started play. The app log has no audio error and no notice. The screen recording draws the play
glyph grey from ~56 s to ~100 s, with "Frame 1/6" throughout. That grey is a pressed state or a main thread that
swallowed the tap: nothing disables the button. The bake took 9.1 s there, against 1.1 s and 2.1 s on my runs.
Playcheck re-run on d92632a0 with the Mac at 1–50 % idle: the play phase passed both times. Both runs went red later
on the app budget instead (1,274 MiB at "effect on and off", 1,171 at "move"; gate 1,165) — fixed Dec 7,
PERFORMANCE.md §42.
SoundTransportLogicTests, SoundPlaybackLogicTests and SoundRowsUITests are green in Debug (28 of 28). Next: give the line-105 message the raw value and the button's label,
so a tap that started nothing reads as that. Evidence: `~/PaintWork/dec7-pcsound-evidence/play-tap-lost/` (the recording, the logs, play-button crops, both re-runs).

## Playcheck's effect phase: a GPU strip's working set is granted past the budget inside an answer — December7
Dec 28. ee903a84 reproduces the live HSV answer with
fixed 5000² art and old pair retained. Four initial cache
states, same 1,068,344,576 bytes charged. Five layer pictures
476 MiB, two old outputs 190, assembly 95, Metal working
159 and readback 63, CPU 31. Overdraft counts 18/18/18/27.
Artwork exact. This isolates the excess under the 888 MiB
fixture without other app memory. See dec28-hsv/NOTES.md.
b9d5e409 failed on all four stages and the 1,168,964,576
byte cumulative high. d030e246 in 191701 measured 927,329,576
at sampled peaks. Ledger high still 934,709,576, above
931,135,488, with ~91 MiB unlocked GPU pool and working,
readback and mask at the same event. Five exact pixel oracles
and warm/cold walks passed. Matched diagnostics verified
one new retained upload, 7,380,000 bytes, already included
in the working grant when the retained entry grew from
88,560,000 to 95,940,000. No other textures changed then.
The old version also charged new scratch and upload bytes
twice at this point. Its original pre-transfer working set
was independently too large. See dec28-hsv/peak-trace-prepared
and TRANSFER-ASSESSMENT.md. All 13 vs 54 operations used
Metal with equal artwork and walks. No timing qualification.
bbe47785 fixes the transfer as well as fitting strips.
Benchmark + 202 focused checks green. Real app high during
the run 1,141.7 MiB at Fill, server 332.1. HSV sampled
872.6 vs 1,105.1 before. Still hit the 30 s failure before
Normal and later steps, first clear at +35.6s. Need complete
Playcheck and timed comparisons.
MEASURED on both green runs of the Dec 7 fix (PERFORMANCE §42): under HSV, `MetalCompositor:694` (a strip's working
textures, 94–167 MiB) was granted past the budget `[holds]` 13–14 times a run and `:696` (its readback, 31 MiB) 13–15
times — asked part-way by an answer already holding its frame, against SCHEDULER.md rule 5 (admit the peak once). The
simulator's footprint does not count GPU textures, so the gate cannot see it; the iPad's unified memory does (INFERRED).
Next: the striped composite of an answer admits its frame plus one strip's GPU working set once, up front.

## InkContinuity is flaky on origin/main: setup's blend menu item, and a stroke not watched — December5
Three interleaved class runs (Debug): main and the landing branch red 2 of 3 each, from two failures:
- `PaintUITestCase.setBlendMode` times out waiting for `layerOptions.blendMode.<mode>` (a bare `XCTAssertTrue`, against
  TESTING.md's rule for shared helpers). Oct 15, the same Blend Mode tap opened no submenu twice in `GlareUITests`.
- `testQuickTranslucentStrokesOnTheOwnersSceneStayOnScreenAtTheIPadsPace` sees `watched=0` (main 1 of 24 alone) or
  `dips=1` (branch 1 of 24); `InkContinuityProbe` now records the paper's grey in `inkdip:`.
`testNoCommittedFrameLacksTheStrokeAtTheIPadsPace` was red once under load (Dec 2). Next: give the bare assertions
messages when the file is next touched. Evidence: `~/PaintWork/dec5-landing-evidence/d/`.

## Playcheck's To Cross eraser and fill assertions failed once each under heavy load — December3
*"the To Cross eraser took the ink it crossed off frame 5"* (`6937fa92`, load ~290; passed alone, not in eleven later
runs) and *"the fill landed where it was tapped"* (`5870bc68`, load ~140–180). Unexplained — a tap's erase or fill must
not be lost when main is late. Reopen with the run's evidence if it recurs. Dec 7, once at 20–42 % idle: *"Done must take
the editor down"* — the second eraser editor's Done chevron tap was synthesized and the editor stayed (the fix branch's
fix3); the step passed its other 18 times (six runs × three erasers, both greens included).
Dec 8, **three of three** Debug playchecks at 0–6 % idle (`tmp/dec8-movehide`, its fix and its mutant — product code
identical to main before the Move): the fill read white (255) at (0.5, 0.272) for the whole 20 s; the rest of the run
passed. Release not tried.

## While a Move box is up, the rest of the active layer is drawn over the layers above it — December8
Seen in `GuideUnderLassoMoveUITests`' rest-of-the-layer test (Guide over Layer 1): with the box up the line outside the
loop is drawn over the Guide's grid, which crosses it at rest. Cause: the lift makes the active layer a held host, so
`leavesLeftOutOfThePicture` leaves its leaf out and its host draws its hole over the one picture (`LivePairCut.overHost`)
— the TODO 20 picture (*"it displayed the current layer on top"*) for the length of a Move. The same cut as on 5e5bf15a,
so not a regression (INFERRED from the code; 5e5bf15a not driven). Keeping the leaf in the picture means the picture
holds the hole, not the host — a design question before any fix.

## Playcheck's "6 quick strokes" read hairlines once: the size slider landed short under load — December3
`layQuickTranslucentStrokes`' slider set landed short (ink 0 of 6, once, load ~15). A precise set broke
`InkContinuityUITests`' AtTheIPadsPace, which depends on the old size. Test-setup flake; fix both together.

Dec 26. The sibling testQuickTranslucentStrokesOnTheOwnersSceneStayOnScreen
failed on 5776d9d3 with ink:0,0 and 0/6 strokes seen at lift. The iPad-paced
control passed. Inspection found all six marks visible in the final
picture. The darker core measured 2 physical pixels below grey 200,
versus 10 in the passing iPad-paced run. The size thumb landed lower,
opacity similar. Video confirms Size 9 and Opacity 47% on the failed
run. A one-point mark may be missed by a 3×3 average. Compare to the
intended setting and verify each lift. Keep the original
visibility assertion. See ~/PaintWork/dec26-tapstress/report-images/
ink-failed.png and ink-ipad-paced.png and final.xcresult.
Dec 27, both quick and paced requests at 0.10 landed at 0.184899,
showing Size 37. Both passed 6/6 with zero dips. That is far from
the intended 20.9, just as Size 9 in the failure was. Verify the
real slider setting and the actual pictured marks independently.

## Playcheck's "4 undos" peak reached 1,184 MiB once, with the budget overdrawn by a touch — December3
`79776dc8` run pc11: 1,183.7 MiB (gate 1,165) at load 330; the budget held 1,096 of 888 MiB. A touch's answer is granted
over budget when nothing evictable is left: the manager does not yet spill a held picture (SCHEDULER_DESIGN §10).

## Red on main: `CanvasPresentationLogicTests.testNoSystemMenuIsDeclaredOverTheCanvas` — Dec 7
Fails on `Scene3DBar.swift:85`'s `Menu` (found by the Liquify worker, from origin/main, not its branch). Batch 6 fixes it or the 3D owner does. The test, not the menu, may be what is wrong: read the test's rule first.

## "Timed out while enabling automation mode" on an iPad that was not locked — December3 (cause found Dec 9)
Cause: iOS asks for the owner's Touch ID to enable UI automation, about once a day, and the prompt sat unanswered because
nobody told him (Dec 8 20:07 and 22:19, Dec 9 00:26 — the ship rehearsal's three timeouts; owner, Dec 9: *"I was not able
to fingerprint the ipad because you never told me"*). Not the lock screen and not load. Counter: `tools/ipad-test.sh` waits
and retries every 2 min for up to 12 h; pm-watch writes a TOUCHID alert and a Mac notification once per lapse, and the
orchestrator pushes the sentence to his phone (AGENTS.md, docs/TESTING.md "On the iPad").

## `LassoFillLogicTests`' empty-fill test only passes when its siblings run first (2026-09-10) (status unverified)
`testAnEmptyLassoFillShowsTheFenceAndTheCollarBesideTheSentence` fails alone (`lassoFillDiagnostic` nil), passes in the
class. `settle()` is a fixed 0.5 s pump: wait on the condition and check its other callers. Do not read a red here as a
branch finding until run alone against main.

## Reduced fill-window preview test produces no preview — 2026-10-26 (status unverified)
`FillWindowLogicTests.testAFillPastTheBudgetLandsAtCanvasScaleThroughTheWindow` failed to unwrap `fillLastRender` once
(45 of 46). No user-visible failure. Trace admission and delivery first; no longer delay or weaker assertion.

## XCUITest cannot drive the smart-shape hold, so shape-handle tests are skipped (2026-08-16)
`ShapeHoldClock` times the hold from `UITouch.timestamp`; XCUITest delivers no events while held (MEASURED). **Do not
weaken the clock to make tests green.** A test needing a pending shape seeds one (`-uiTestSeedPendingRectangle` /
`…Line`); `ShapeRecoveryUITests`' assertions are equally met by a freehand stroke.

## XCUITests cannot launch into the editor on the iPad 9 (2026-08-16) (status unverified)
Every UI test failed in `launchIntoEditor`: `sizePicker.createButton` hit point {-1,-1} on the 10.2" screen. The logic
tier runs on the device.

## A green backend-parity test does not prove both backends ran (2026-08-15)
The Metal case is appended only `if CompositorMetalEngine.shared != nil` and nothing records which ran. Fix: an
`XCTContext.runActivity` per iteration naming it.

## The multi-pass effect decline path is reasoned-correct and uncovered (2026-08-15)
`EffectPipelines.encode` returning false is honoured, but only a refused texture allocation takes the path and no
simulator refuses one.

---

# Open owner reports

## "Not enough memory" notices and apparent crashes on the iPad during the TODO 18 A/B, uncounted — December3
No OS crash or memory-kill report; all 20 probe launches exited 0. The Dec 5 A/B (after `a98c7afe`) counts refusals and
passes. Next: the owner's confirmation on a staged build.

## Scrubbing a 5000² five-layer scene blocks the main thread for 157–206 ms on the iPad 9 — December3
MEASURED, both builds (branch 157–159, pre-scheduler 190–206; SCHEDULER.md rule 1); the longest burst has two
`updateUIView` passes of 62 and 63 ms.

## Recolour's from pick on the owner's own scene was reproduced only by inference — December3
The Nov 29 screenshot (`295db7e7`) shows the from swatch at mid grey with the out-of-memory notice up. A pick now
composites only a band (`FrameRecipe.windowed(aroundRow:)`). Not reproduced (no Test1 on this Mac). Next: if the hair
still does not change, drive the from pick on Test1 (TODO "Audit fixes that never reproduced").

## Copied Test1 changes ink color after To Cross burst — October29 (status unverified)
36 To Cross cuts in ~14 s: red ink before, black across the faces after; the scene has a Recolour layer. Next: trace
whether the after frame is an uncomposited overlay or lost effect settlement.

## Severe drawing/erasing latency and another drawing crash — 2026-10-26
Owner: major latency on some strokes and erases, one more crash while drawing (Test1 4096², v1.0.43(1); recording
evidence deleted, not analysed). An earlier recording: a touch-end ~0.74 s late around a ~1.13 s main-thread vector
render. An iPad jetsam named `backboardd` at 1,850 MiB with the app at ~1,021 MiB (TODO's intermittent whole-iPad
failures).

## A scene-update watchdog fired inside a `LazyVStack`'s layout (2026-09-16)
`0x8BADF00D` in `LazyVStackLayout.sizeThatFits`; the only such view is `BrushEditorScreen.outputColumn` (13 static
entries). Reads as an already-stalled main thread (INFERRED). Not reproduced; a second report in the same view is the
signal.

---

# Canvas, rendering and live picture

## Stroke landing: a layer's live windows and the shape preview stay trilinear past level 0 — December5
A live element edit's and a stream's window (`WindowSurfaceView.inkLevel`, a held `FrozenWindow`) and `ShapeOverlayView`'s
preview are bilinear only at level 0; zoomed out past 2:1 they can move by up to ~20 of 255 when the base replaces them
(`CanvasInk` already lands exactly). Fix means a second surface each.

## The half-level bake is not exactly half at an odd canvas size — December5
`BakeFile.halfTile`'s `canvas_filter_halve` counts the missing column/row as transparent: the last column or row is
half-alpha. Found by reading; not seen.

## The raster eraser and a textured brush composite their whole window on main every touch-move — December5
`.subtractive` without cel content punches the backdrop over the whole window (`StrokeScratch.renderedImage`), and
`windowContents` multiplies a textured brush's paper over the whole window, on main (SCHEDULER.md rule 2). Not measured.
The vector Mode 1 eraser already does it off main (`requestCelContentIfStale`).

## An effect layer between two live hosts is left out of the live picture (2026-10-11) (status unverified)
`liveHostRun` (`RenderRequest.swift`) spans leaves whose hosts draw; an effect layer inside the span has no host, so its
grade is absent while the pair is up. Found by reading. Fix only if the owner meets it.

## On Top stream references may blank for a frame on Move exit — October28 (unproven lead)
The ink base retires the group holding the stream's frozen window before the new host window necessarily presents.
Source ordering only (TODO's Move-exit check cites this).

## A cel-pose live band transports stored backing with editable ink — October29 (status unverified)
A `.cel` graph edit moves the whole leaf by `inkPose`, but `CelContentPlacement` moves only the ink. Prediction: with
x+8, a backing dot moves during the drag and snaps back at rest. No drawn witness.

## A cel's own pose channel may still rasterize on the main thread every frame (2026-09-06) (status unverified)
MEASURED then 73.6 ms a frame on 2048² with 63 strokes (`PlaybackTickBench.testTheSameTickOnACelsOwnPoseChannel`). S5
made every document rest on the bake: re-run the bench before acting.

## The canvas hands Core Animation a non-native pixel format (2026-08-16)
`CompositorMetalEngine.readBack` builds `premultipliedLast` RGBA, so CA converts canvas-sized mid-stroke halves inside the
commit on main — a hitch per stroke-lift, unmeasured on device. Fix: `bgra8Unorm` accumulators.

## A vector cel holding warped text re-warps it on every invalidation (2026-08-26)
`VectorCanvas.draw(text:)`'s `.projective` arm runs a supersampled CoreText pass and a synchronous GPU warp on every
flatten. Next: measure how often such cels flatten before adding a memo (owner trade-off).

## Starting a masked stroke pays a full CPU composite mid-gesture (2026-08-28)
`MaskResolver.coverage` calls `CoreGraphicsCompositor.composite` per mask source on stroke begin. The same function was
MEASURED at 203.3 ms with one grading layer (iPad 9, 2048²); the mask path never timed.

## Onion skin at Full pushes canvas-sized sources through the compositor's cache (2026-08-18) (status unverified)
At Full, `OnionSkinRasterCache.image` falls through to memoized `PixelOps.rasterize(cel:)`, so skins can evict the
artwork's flattens (MEASURED 2026-08-18: 10 skins ≈ 2.9 s a drawing change at 4096²). Fix candidates: `memoize: false`
at Full, or own entries.

## A hard round dab has a fully aliased edge, starting well below hardness 1.0 (2026-09-04)
**RULED (owner): edge softness becomes a brush control, and nothing is fixed until it does** — *"this aliasing thing
should be a slider option in the brush edit menu… best done when i get it physically on my ipad"*; some aliasing is part
of the rough-ink look, so never antialias every dab globally, and do not take the repair on its own (BRUSH.md §8.4,
§12 stage 10). MEASURED distinct alphas in a 20 px dab: hardness 1.00 → 2, 0.95 → 3, 0.80 → 14. Ready repair (not
taken): two gradient stops `startRadius = hardness·R`, clipped to the dab box, inside `DabGradientCache`; +0.76 µs/dab.
A one-pixel floor is refused.

## A 16383² canvas draws nothing the artist can see (2026-09-02) (unreachable on the iPad 9)
MEASURED on the iPad 9: the render succeeds but the canvas-sized image never reached the screen (12288² showed).
`maxCanvasExtent` now caps the iPad 9. Open: bound or tile the displayed image on big machines; mipmaps add ~⅓ texture
per layer no budget counts (PERFORMANCE.md §9).

---

# Memory and performance

## The memory allocation audit's open items (2026-09-01)
PERFORMANCE.md §9 and §13 hold the measurements. Open (status unverified since TODO 18's one `MemoryBudget`):
1. `FrameRecipe.resolveSources` holds one canvas-sized image per visible leaf.
2. The live-stroke commit opens the cel's canvas-sized `CGContext` (`RasterLayerTexture.ensureContext`) unbudgeted.
7. The Metal upload cache's budget collapses to zero at 4096², silently.
9. `OnionSkinRasterCache` sizes its limit from the newest entry.
10. `Cel.thumbnail`, one `DabGradientCache` per cel and one `StrokeSpatialIndex` per canvas have no global bound.
11. `LayerRenderSource.solid` renders a full canvas per value layer per rebuild.

## A 6000² document is killed by jetsam before it can play (2026-09-09) (status unverified)
MEASURED on the iPad 9 (`PlaybackProbe`): signal 9 while the baker composites; 4096² completes. Only a device run says.

## Raising the canvas maximum reaches raster storage no budget bounds (2026-08-27)
A raster tier holding ink allocates canvas-sized buffers unchecked (MEASURED ≈1.02 GB at 16383²). Product decision.
`maxCanvasExtent` caps the iPad 9.

## Evicting a vector render that a layer host is displaying frees nothing (2026-09-09) (status unverified)
The host holds the same `UIImage`, so eviction frees 0 bytes and forces a re-render (PERFORMANCE.md §16.2). Likely answer:
displayed renders are not eviction candidates. Filed before TODO 18.

## Above 2048×1024 the decoded-frame ring may hold under a frame or two (2026-09-09) (status unverified)
The ring is now `max(96 MiB, budget / 6)`; INFERRED then that 6000² misses 24 fps on the iPad. A memory decision.

## A scrub at 4096² with the onion skin on spends ~1.3 s of main thread building the ghost (2026-10-13)
MEASURED, iPad 9 sim Release, 60 steps (PERFORMANCE.md §34.2). Move to TODO if it feels heavy on the iPad.

## The layer panel's reload stalls the main thread for 1.2–1.7 s on the iPad 9 (2026-10-10)
Four hang reports in `LayerStackListView.reload()` / cell building, blocked under memory pressure 83–89 %. Not
reproduced; trace `reload()` on the iPad 9, and whether it reloads on passes that change nothing.

## Every `draw(_:)` view on the timeline track is as wide as the whole document (2026-08-29)
Bitmaps scale with document length (184 MB at 1,000 frames × 120 pt, arithmetic); INFERRED: past ~8,192 pt nothing may be
backed. Fix: a viewport-relative track.

---

# Data safety and persistence

## `validateProject` cannot see a file that is intact but unreadable (2026-08-17)
It checks the manifest and file existence, so an unreadable vector payload passes. The loss is reported
(`ProjectLoadDamage` → `SaveDamageGate`), but pruning can still age out the last intact copy. Fix: a content probe per
file type.

## One malformed layer or cel entry fails the whole project open (2026-08-17)
`ProjectManifest` decodes its arrays without per-element tolerance; launch auto-repair restores a backup. If changed, use
the lossy wrapper (`VectorCanvasData`'s trap: a hand-rolled try/continue re-reads the failing slot forever).

## Permanent old package-layout fallbacks violate the current-format rule — 2026-10-26 (status unverified)
`ProjectPackageLayout` keeps pre-(57) bare names. Retire with a one-shot repair over Projects/Backups/Trash (TODO's
inline-legacy item).

## A build older than TODO (57) opens a (57) package with the drawings deleted (2026-09-09) — accepted, one-way
**Once a device has run a (57)-or-later build, never install an older commit over it.** Escape hatch:
`Backups/<projectID>/preupdate-*`.

## A project's restored brush texture can be held down by a negative cache entry (2026-09-05) (status unverified)
`BrushTextureStore` memoises a miss; asked before `restoreCustomBrushTexturesFromProject` writes it, the brush draws
nothing until relaunch. Fix: drop negative entries for restored names.

## Cold damaged-text scene accepts new ink without showing it — October29 (status unverified)
In the strict-text recovery UI a size-1 pure-red stroke on 64² left no red pixel while earlier blue strokes drew. Trace
small-brush coverage/culling; no minimum-width inflation.

---

# Tools, editing and UI

## All Layers selection: risks left open when TODO 15 closed — December3
A raster stroke during the ~100 ms Move landing drops the landing; raster parts under a transformation layer;
Freeform/Distort on raster parts; floating raster pieces not clipped by the alpha mask; Clear's raster part does
canvas-sized work on main per layer.

## Canvas Padding while a vector Move is held may write pre-resize geometry (2026-08-27) (status unverified)
`applyCanvasResize` now calls `commitAllInteractiveState()` first, which looks like the fix; no witness run.

## A flattened cel keeps pose storage that can no longer render
`rasterizeLayer` and `moveCelToLayer` clear `vector`/`interpolation` but not `transformTracks`/`pendingPoseBaselines`:
pose markers stay and a keyframe press writes more poses.

## Splitting a stepped pose channel changes the left half's last frames (2026-09-11)
`TransformTrack.split(atCelLocalFrame:)` with `step > 1` re-samples frames before the cut (MEASURED, step 3, cut 5: 22.5
where they read 30). Needs a ruling.

## The factored blend can tilt a level drawing between two keys (2026-09-06) — RULED: keep the blend
A sheared affine keyed across two frames drifts 0.5–0.7° off level between keys (`PoseInterpolation.blend`). **Ruled:
keep it** — it turns a keyed rotation the short way (KEYFRAMES §4.3).

## Three silent refusals (2026-09-03)
- Merge Down where the lower layer has no cel: `requestMerge` drops `mergeLayers`' result (status unverified).
- A graph channel row: `AnimationTimeline` discards `revealPoseChannel`'s result.

## The raster Move float: fixed-size handles, and one total touch claim (2026-08-22 / 2026-09-06)
`FloatingPieceOverlayView` is the last user of `TransformHandleView`/`TransformOverlayView` (fixed 24×24 handles) — **do
not add a third user**; copy `ObjectTransformFrame`/`ObjectTransformDrag`. It claims the whole canvas. Fix:
`claimsTouch(at:)` against `piece.transformedBounds`, a `CanvasTouchChrome` case, and
`CanvasTouchOwnerLogicTests.isReachable`.

## Cut is a no-op on screen when the eraser is thinner than the line (2026-08-22) — owner decision
Mode 2's round caps refill a gap narrower than the stroke. Options: leave it; refuse sub-diameter cuts; widen the span.

## A stroke begun under a timeline popover was cut short (2026-08-16)
Interrupted strokes commit (`StrokeGiveUp.interrupted`); **residue:** samples UIKit never delivered are lost. Do not
"fix" it by deferring a teardown — that reopens the freeze `CanvasTransformFreezeUITests` pins.

## The palm baseline behind the two-finger snap has never run (2026-08-17)
`currentAccompanyingFingers()` subtracts fingers present when the shape formed; no capture has delivered a palm
(`base:0`). A capture with nonzero `base:` is the first evidence.

## A 250 pt timeline cannot hold four layers plus an open graph band (2026-08-30) — left deliberately
Content scrolls; the band's 96 pt is ruled fixed (KEYFRAMES §11.6). Revisit only if the owner says the drag grates.

## Duplicate is a silent no-op against an adjacent neighbour (2026-07-28)
With no free space after the source, Duplicate does nothing silently (`clampedCelLength` nil). Grey it out.

## Switching brush presets resets live size/opacity (2026-07-22) — needs a product call
`selectPreset` rebuilds the profile, so re-tapping the current brush discards a dialled-in size.

## Nothing batches per-cel content restores across several cels into one undo step (2026-09-04)
`registerVectorElementsUndo` is one cel, so BRUSH.md §2.10's apply-to-layer/document has no mechanism; memory first.

## A folder's key markers are drawn but cannot be asserted (2026-08-29)
`TimelineFolderRowView` is an accessibility element, hiding `timeline.folderTrack.<name>.keys` from XCUITest.

## `readLayerStrokeCount` answers 0 for every vector layer (2026-08-27)
It reads the raster tier (two false data-loss reports). Use `readVectorMarker(...)?.strokes`.

## An unclamped zoom-out drag can store a coordinate 100× the canvas extent (2026-08-27)
Zoom has a 0.01-of-fit floor and no ceiling; stored samples are clamped at encode (`PackedSampleRun`).

---

# Waiting on the owner's iPad

## The canvas slides sideways after a pan near square (2026-11-29) — fixed in code, awaiting confirmation
The right-angle snap was re-decided every pass from a wall clock; `CanvasViewNavigation` now decides it once per
movement. Witnesses: `CanvasViewNavigationLogicTests`, `CanvasTouchUITests.testAPanJustOffSquare…`.

## The canvas stops answering two fingers, or answers them in part (2026-09-16 … 11-24) — fixed in code, awaiting confirmation
Canvas recognizers tied by failure requirements; replaced by `CanvasTouchCore` + `ListeningGestureRecognizer`s, 43
flights replayed ([canvas-touches-2026-11-24.jsonl](docs/bug-evidence/canvas-touches-2026-11-24.jsonl)). **If it
returns**, `CanvasTouchAudit` saves a `flight-…` with trigger `canvas`.

---

# Stubs and cleanups

## Missing / stubbed, as designed
- Distort does not yet act on a floating placed image or video.
- Adjust panel and Actions' Cut/Copy/Paste notices where still stubbed; the block menu's "Select Multiple" does nothing.
- No UI to change `fps` (fixed 24) or edit scene length directly.
- Square/custom brushes are tiled round dabs (scalloped edges); per-stamp `.normal` builds opacity at self-crossings.

## Cleanup opportunities
- `CanvasManager.flippedImage` and `RasterLayerTexture.flipped` are the same mirror draw twice.
- `ContentView.saveIfNeeded` fires only on scene phase and Return-to-Gallery.
- A vector cel still carries `fillImage`/`bakedImage`; the owner wants vector divorced from raster
  (VECTOR_INTERPOLATION.md §4 item 26).
- `FlatteningLiveWalk` input retention for direction-reading brushes is still O(N) while a pen is held.

---

# Closed — kept only because code or docs cite them

## Drawing on a vector layer at 4K is capped at ~19 fps by the live stroke preview — FIXED 2026-08-20
MEASURED on the iPad 9: 53.8 ms a dab at 4096² — a fresh canvas-sized composite per touch-move. Now `scratchView` is a
sibling layer (`VectorPreviewPlan`); 3.9 ms at 4096² on the simulator (PERFORMANCE.md item 11).

## Starting a stroke before the last one has rendered leaves the last stroke gone (2026-09-04) — FIXED
`UnlandedInk` keeps the finished picture on its own layer until the base lands.

## The mask cache had no byte bound (2026-08-20) — fixed 2026-09-06
`MaskResolver.cacheBudgetBytes` = an eighth of the texture budget, count 8 second ceiling.

## The `resolvedBackend(for:) == .metal` premise was a tautology in one Metal suite — fixed
`LiveHalvesStripMetalLogicTests` now also requires a leaf with pixels; `.attempt == .image` alone is not a witness.

## Liquify: the first stroke on a cold scene still takes the cut route — December8 (not a regression)
MEASURED (`tmp/dec8-playcheck` 7c194258, Release, own iPad 9 simulator, 47–53 % idle): LiquifyCadenceUITests on a cold Test1
scene, stroke 1 took the cut route (touch-down 324 ms, first picture 1,369 ms); strokes 2–3 took the filter route (8 / 16 ms,
first picture 139 / 378 ms; gap p50 17 ms, p95 27 ms). Before 7c194258 the first stroke was always cut (123–390 ms, PERFORMANCE
§45). The filter refused once: its band-box budget (`admitFromFree`) or the picture's layout, not yet told apart. Cadence bounds
are asserted only under `PAINTAPP_BENCH`. Next: a worker logs which refusal fired on stroke 1, then fixes that one.

## Fast tier, Debug: two reds in the serial run, green alone — December9 (flakes, batch 8 7c194258)
MEASURED (own iPad 9 simulator, Debug, the Mac loaded by two other runs): `NearlyFullDeviceLogicTests.testAnErrorNoticeSavesAFlightRecordingNamedForItAndOthersDoNot`
red (repeated `notice:drawingSourceUnavailable` — a notice from an earlier class leaking into its recording) and
`PerfBaselineTests.testRenderResolutionScalesRebuildCost` red (half resolution 0.040 s vs bound 0.031 s, a timing under
load). Both classes rerun alone at 77 % idle: 61 passed, 0 failed. Release's serial run had neither. Next: the
NearlyFullDevice one is order-dependent state (a notice sink not reset between classes) — a worker finds what leaks.
Evidence `~/PaintWork/batch8-evidence/`.
