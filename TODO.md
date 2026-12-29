# TODO

The owner's asks, live. Recorded when they arrive, deleted whole when done **and merged**.
[BUGS.md](BUGS.md) is for what *we* find; [HANDOFF.md](HANDOFF.md) is the checkpoint, never the only
record of an outstanding task. "(status unclear — check)" means verify against `main` and `git log`,
then delete or fix.

## Queue — the order work happens in (owner, Nov 21: *"communicate better … plan correctly"*)

Every status report to the owner lists this queue with each item's state, not only what is in flight.
"Installed" means verified on Kevin's iPad. "Merged" means on `main`. A worker branch is neither.
Numbers are stable; a gap is a finished item.

**Dec 28 at 6:43 pm Eastern.** Kevin reported the reset and
asked to keep going, expecting another tomorrow. Confirmed
the meter fell from 99% to 0% at 23:43 UTC. Previous stop
point reached and superseded. Continue the full queue through
the next reset. Serial native lane, guard system load, clean
up as work finishes and report the queue occasionally. Mac
at 80%, 36 W, 62 GiB free. Resume the compiled six-frame
check under fresh host guards, resolve the HSV timing miss
and keep independent large-canvas work moving. No install
until the original release and real drawing checks pass.

**Dec 27, 8:20 pm Eastern.** Kevin resumed the full queue through
the next reset, expected around 7 pm Eastern Dec 28 (00:00 UTC
Dec 29). Monitor the actual meter, checkpoint and stop when it
resets. The last reset already happened. At 01:20 UTC Dec 28 it
showed 1% used, the Mac on 36 W external power at 80% and 80 GiB
free. Start with the seven clean Release checks in 192, then
verify the combined candidate. Continue independent feature work
and keep the serial test lane, cleanup and full install gate.
At 16:15 UTC the Mac switched to battery, 76% and falling, no
adapter. Kevin notified. Monitor charge at test boundaries. Keep
focused checks going while safe. Check external power before
starting the next multi-hour run. No system power changes.
Battery reached 34%, Kevin notified. 36 W returned, 36%
and charging at 17:14 UTC. Resume serial verification.
Checkpointed before the cutoff. Shared meter 99% at 22:02
UTC Dec 28. Mac at 80% on external power, about 62 GiB free.
No new long run. See the live preview and tile checks below.

**Dec 26, Kevin resumed the handoff.** Continue the five Dec 23 branches, check the two iPad
reports in 20 and 32 against the installed build and the current work, and give occasional
whole-queue tables. Install a well-tested build on his iPad when most of the work is in and
the release checks pass. Keep unfinished experiments out of that build. Check the recording
before installing. The Dec 23 pause and earlier “no install requested” no longer apply.

**Follow-up, Dec 25 evening Eastern (Dec 26 UTC).** Resume the full Claude queue, reconcile
TODO and HANDOFF against the branches and evidence, and fold these reports into that work.
Another lower-layer recurrence would be the second. Protect the real layer tap and the first
five minutes of normal use before installing. Kevin clarified that Tibo announced a separate
reset around Dec 26 at 7 pm Eastern. Use the available allowance for useful work efficiently
before that reset, then checkpoint and stop. The ordinary weekly meter is a different schedule.

**Storage and load, Kevin, Dec 25 evening Eastern.** Clean as each job finishes. The Mac had
about 90–100 GB free at his last check and 78 GiB free here at the start. Measure what is
reclaimed. Keep the installed build, comparisons, user material and evidence for unfinished
work. Serialize builds and tests together. Overlapping them has made minutes take hours.
Dec 28, check the older PaintWork build folders for material that can be safely
reclaimed after earlier sessions. Limit to disposable build products. Preserve
all evidence, active work, installed and comparison builds, tools, user content
and current results. Review actual ownership before deleting anything.
Automatic review rejected forced cleanup of the superseded
slider build. No forced deletion. Xcode clean under buildlock
on this exact disposable path reduced 1.1 GiB to 181 MiB.
DerivedData-combined-run-f20783e1ef33d2597c1401c673bd9a3af674838f-20261228T105011.
Retained index, module caches, logs and all prior results.
Current 115543 app, test and execution hashes verified unchanged.
Scoped Xcode clean on spent paired HSV, brush diagnostics,
graphics transfer and fault builds reclaimed about 4.6 GiB
more. Final clean on four superseded disposable builds
recovered 3.79 GiB. Intact external receipts and all four
kept build hashes. See ~/PaintWork/dec28-hsv/cleanup-final-20261228T2054/COMPLETE.
Available space 61 GiB. No user or comparison data deleted.
The Dec 9 base and Dec 7 comparison worktrees account for the two
large older build folders. Retain them. The Dec 9 checkout contains
an uncommitted benchmark. No old comparison or user files removed.
Dec 28 04:46 UTC. Despite analysis-off, the same private simulator
reported mediaanalysisd at 396% and 463% CPU 37 seconds apart.
Pressure 2 with 7–14% CPU idle, one test session and no thermal
warning. Check why the current simulator guard has to repeat.
Use the private test device and the existing local tools alone.
No service changes on the Mac or physical iPad. Verify load has
returned to normal before the next build or test. Keep the
production build, Photos workflows and official gate unchanged.
At boot the 045154 private simulator reported disabled for the
three intended user and system labels, no running process. Later
the watcher twice saw the same analysis service at 452% and
514%. The reason for the later activation remains open. No
service change. See the recorded analysis-status.log.
092948 private 6DCD0B55 at boot was inactive and disabled
in both domains. After a 456% warning at 09:36:33 UTC, the
same service ran under user/501 with 12 active connections.
The system lookup resolved to the same PID, 0% CPU when
checked. All three disabled entries still present, other
two inactive. See analysis-status.after-093633.log. The
monitor is still needed after warmup. No system edits.
Dec 28, 03:00 UTC. The worker-capacity hook can pass with nonzero
swap. Added a separate fail-closed check to the PM launch command
per TESTING.md. At 3,460 MiB it refused a new worker. Continue
with active workers only. Keep one build or test at a time.
At 23:45 UTC after the restart no workers remained. Stable
2,383 MiB of parked swap at idle. Asked Kevin whether to
allow source-only work with stationary swap and all other
checks passing. Pending answer. Retain the rule meanwhile.
Dec 29. The hook passes 24.95 on eight cores because it
drops decimals. PM native launch now also checks the full
one-minute reading against three times actual core count
and refuses missing readings. The separate worker check
for nonzero swap remains in force.

**Dec 26 morning, Kevin.** Keep the progress table frank about the distance to all
features working, regressions checked, and a verified build on the iPad. Distinguish
the next install from the whole roadmap. New report 196 is a pre-install check.
Dec 28 02:04 UTC. Kevin asked for a percentage from the handoff.
Use remaining work as the baseline and distinguish original five,
next tested iPad release and full feature completion. On Dec 28 at
15:55 UTC the rough effort estimates were 75% of the five, 60%
toward the next install, 40% toward usable 16K and 40% of the full
remaining roadmap. These overlap. Track verification counts separately.
Housekeeping during the serial run. Fold repeated historical
receipts into current tasks per the instructions below. Preserve
every open request, owner ruling, evidence pointer and gate.
Keep detailed results in HANDOFF and git history. No project,
test, schedule or release change.
09:16 UTC, still roughly 35–40% of the remaining roadmap.
The passing counts below do not measure feature completion.

**Open work from the Dec 23 handoff, in integration order**

- **196. Grid size changes with canvas rendering resolution (Kevin, Dec 26).**
  Hold the canvas, zoom, rotation and grid settings fixed and switch render resolution.
  The grid should stay anchored at the same document positions and spacing. Kevin
  suspects blur could become twice as large. Measure the visible reach of blur and
  other canvas-distance controls at each resolution before drawing conclusions.
  Check existing ink, live preview, settled picture and reopening where relevant.
  Reproduce on the installed source and current code, add the visible failing case
  and a cheap Playcheck for any confirmed regression. Preserve intended changes in
  sampling detail and fix only measured failures. The Guide effect owns Grid.
  RENDER §2 rule 12 distinguishes scaling during drag from resolution at export.
  Keep the export pixel dimensions, check the geometry separately, and show Kevin
  a measured pair if a change in apparent effect size needs a ruling.
  On 8c17d3f2 the same camera and real Settings gave spacings of 64, 85–86,
  128 and 128 px at Full, 75%, 50% and reopened 50%. Blur widths were 32, 42,
  62 and 62. On the small recipe, a colour offset of 8 became 16 on the drawing.
  The affected files are unchanged in e84295da. See ~/PaintWork/dec26-grid.
  Verify existing reduced caches are rebuilt, leaving originals untouched.
  The isolated Grid change restored pitch 64. The comparison restoring drawing
  distances also held the blur width at 32. Kevin has the Full, current 50% and
  proposed 50% pictures. His choice about existing reduced-resolution effects
  is pending. In the 64² chart the old PNG at 75% and 50% covered three and
  two cells instead of four. Proposal 6e7198a1 passed 179/179 Debug, including
  all fourteen lengths at the renderer, real PNGs showing four cells at every
  size and the gallery reopen after using Settings. Seven failures reproduced
  on removing the changes. This tested current source. The installed build
  has identical code in the paths checked, no separate installed-binary run.
  See fa222edc for coverage remaining and the two clean integration options.
  Give Grid an independent verification path on tmp/dec26-guide, with the
  current treatment of non-Guide effects left intact. Keep the broader
  proposal and its full tests on tmp/dec26-grid until Kevin's decision.
  No duplicate render path or preference in the app.
  66f1a304 on 173083fe has the independently verifiable grid correction for
  the combined checks. Its three product edits match the measured narrow
  change. Use ~/PaintWork/dec26-guide/REPORT.md for the two mutations and
  the changeover. If the narrow path ships first, any later effect change
  must retire the reduced pictures that build wrote.
- Layer order (20). The old tap recording cannot identify a persistent reversal.
  Close the recording gap described in BUGS.md. Check what a current manual
  recording can reconstruct through a selected-layer change, including what
  actually reached the display, while preserving smooth drawing, privacy and
  disk bounds. No speculative change to the product's layer order.
  Dec 3 emits only index 2. The prior index and build come from earlier
  triage. The current recorder can rebuild the committed drawing. It lacks
  the displayed stack. See ~/PaintWork/dec26-layertrace/REPORT.md. Two
  checks at 55d73e9c ask for recorded canvas pixels, selection state and no
  pictures in automatic crash logs. Separately prove the recorder catches
  a deliberately wrong displayed stack and enforce a strict size bound.
  Dec 27. SceneRecordingUITests.swift before the two cases matches
  11c76d81 exactly. Carry only that test file from 55d73e9c into a
  temporary check of 9856645b app code alongside the focused Redo
  and 3D verification. Verify both real panel taps, the manual output
  and absence of pictures in the automatic log. Confirm the actual
  first missing evidence before recorder work. Restore the clean
  source and keep deliberate faults separate. No real iPad files.
  On the current candidate the dirty-frame manual case reached
  exactly the missing picture assertion. Before any new recorder
  feature, verify whether the existing canvas surface can faithfully
  show actual presented ink. Prepare an isolated, removable Debug
  probe at 9856645b. Compare a deliberately wrong visible front
  with an independent screen sample and the correct model. Bound
  the work and output. Only canvas ink in an explicit simulator
  manual capture. No artwork in flight or crash logs. Never include
  app controls, other windows, or any user material.
  Exact manual pair on 11c76d81, 0/2 as expected. Only failures at
  SceneRecordingUITests.swift:157, missing layerSelectionPicture.
  Red vertical remained above blue horizontal after selecting Layer 1
  in both ordinary and delayed cases. Four screenshots reviewed.
  98 and 103 manual rows respectively, two scene snapshots each,
  selected index 0, one project revision and four project chunks
  each, no displayed pictures of selection. The original automatic
  check was not reached. See ~/PaintWork/dec27-focus/next/layer.
  A separate privacy run reached both the recorded and ordinary
  layer taps. The automatic 239-row history contained neither image
  data nor project revisions or chunks. Both screen samples showed
  correct order. The sole failure was missing manual evidence. See
  ~/PaintWork/dec27-focus/next/privacy. Recheck after recorder work.
  ~/PaintWork/dec26-layertrace/fidelity/NOTES.md has the removable
  three-file probe for 9856645b. Reversions checked offline only.
  Read three canvas pixels on stable correct and intentionally
  reversed surfaces during manual recording, each bracketed by
  independent screen checks. Replace the wrong sample with the
  earlier correct control bytes and require the specific mismatch.
  Then restore and repeat. Check no probe fields in automatic history.
  This small check cannot prove the fidelity or cost of an entire
  canvas or of changes between displayed pictures during a real tap.
  First normal run 0/1 before sampling. The crossing was correct
  but the intentionally delayed bake left the picture on the stroke
  path instead of the live layer pair. Keep that result. Correct
  only the disposable test setup. First let both marks land, then
  use a non-stroke edit for the dirty picture and recheck both
  marks before the original lower tap. Keep the same recording and
  exposure checks. The named build booted the first simulator early.
  Use a generic build and reserve the fresh test ID for simlock.
  A second disposable setup first allowed both strokes to finish.
  The visibility toggle showed blue and restored red correctly,
  but the frame still reported baked 1 instead of 0. Second 0/1
  before sampling. No reversal, substitution or privacy result from
  this probe. Check whether the delay was armed and whether returning
  to the identical drawing reuses its picture. Determine a genuine
  new edit away from the measured crossing before any more runs.
  Keep ~/PaintWork/dec26-layertrace/fidelity/NOTES.md and both reds.
  The existing current-picture marker only confirms a matching
  presentation. Hide then show can reuse the same saved content.
  The delay only affects new rendering and was not acknowledged.
  Both temporary patches reversed, all three test simulators and
  build deleted. Next prepare a separate disposable experiment
  changing the paper via its actual hex colour control after the
  initial frame finishes. Verify a new content ID, explicit delay
  activation, no stored picture for that ID, changed off-ink paper
  and all three original opaque samples unchanged. Preserve the
  live-layer, crossing, privacy and independent screen checks.
  Do not infer that the original Test1 reversal occurred here.
  See ~/PaintWork/dec26-layertrace/fidelity/paper/NOTES.md.
  The three-patch sequence applies and reverses on 9856645b.
  Uses the real paper swatch, E7F1E3, a second screen sample
  outside the ink, and unchanged opaque crossing demands. Offline
  only. No capture claim until normal, wrong and restored agree.
  Before this check use the corrected Settings gesture on
  ee296af8. The app matches 9856645b. Check the old experiment
  against the changed recording helper. Preserve original
  pins and prepare an isolated equivalent only if needed.
  Verify that a visible pending layer can be distinguished
  from the stored drawing in any later cold integration.
  This is an experimental recorder proof only. No product
  changes to the recorder or shipped recording content.
  The paper probe requires a stable picture. It cannot
  witness a transient handoff. Use the five-layer actual tap
  and add retirement of a still-pending middle layer before
  integrating the cold branch. Reversible test update at
  ~/PaintWork/dec26-layertrace/fidelity/paper-ee296af8/NOTES.md.
  Dec 29 01:11 UTC. Exact single Debug method on ee296af8,
  isolated copy. Real capture passed, deliberate model
  substitution failed by 255 vs 12 at the reversed crossing,
  restored passed. Three fresh iPad 9 simulators, no skips.
  Reviewed all six crops. On green paper, red over blue then
  blue over red while the document order did not change.
  Both stored samples matched the real pixels on both green
  runs. Each arm had a stored white baseline, a new uncached
  revision, the same frame and writer, two stored samples.
  Binary hashes identical, original sources verified after
  reversal. Retired 1.3 GiB run copy and all three devices.
  The first exit trap lost the local simulator identifier.
  Matched the result to the owned shutdown device and removed
  it. PM rejects that unsafe trap. Both further exits verified.
  Keep the automatic ring private. This proves stable capture
  on the test branch only. The brief mask transition needs its
  own witness. No claim about the original Test1 tap.
  **Install blocker, Dec 26.** The 5000² five-vector case (3581a91c)
  loses the upper blue stroke once in each run on b91e8012 (1/71, 1/73).
  Layer 3 is selected. Layer 5's thumbnail still shows the stroke, and
  the canvas recovers before the bake. See BUGS and the five pictures in
  ~/PaintWork/dec23-a5/layer-witness-b91e8012. The same test on installed
  source e84295da (8bc3e8ad, only a UI test added) reproduced this on the
  simulator in 1/74 pictures. See ~/PaintWork/dec26-tapstress/installed.log.
  The transient failure predates the new work. 5cacde3e also lost the
  stroke on the return tap (1/73). The 19241f4d trace caught both changes
  replacing the visible group with the old full image before the fresh
  stroke was in it. Preserve a complete set of displayed layers until
  its replacement can draw, without duplicating ink over a new host.
  Both 2048² gate attempts missed the loss. The 5000² probe now lives
  once in Playcheck. 88e2e4f9 retained the visible layers and passed
  the first gate and 38 logic checks. 1174869d added a half-opacity layer,
  three taps before baking, a lower stroke through the intervening black
  bar and Undo. The new stroke correctly went under black. Undo removed
  just that stroke. Restoring the old rule lost the upper blue again in
  3/138 pictures and failed the logic check. Including the wrong host
  failed the logic test, though the screen did not catch the brief fault.
  A longer deliberate duplicate changed grey from 127 to 64. The gate
  caught 76/137 wrong pictures. Keep these separate.
  **Still blocks installation.** The restored run on 5776d9d3 retained
  blue, but one of 138 pictures lost the 50% grey bar on first selecting
  the lower layer. Dec 27, staging delayed surface draws produced 4/150
  wrong pictures. The surrounding layers switched while the newly
  selected grey layer had no picture ready. Its first picture appeared
  after the failure. See ~/PaintWork/dec26-tapstress/handoff/trace-*.png.
  8ed3456b prepares the next layer before it is visible. The first 40
  controls passed, all 141 gate pictures correct with three dirty taps,
  50% grey, lower stroke, Undo and a final tap after the bake. Turning
  off the incoming layer preparation lost the grey on 5/141 pictures
  and failed the logic check. Restored, then limited the work to an
  actual held switch in 92839797. Grouped 265/265 IDs matched, 264
  passes, one optional Guide timing skip. All 184 pictures right across
  taps, stroke and Undo, including under temporary pressure. Ordinary
  window speed on the same 5000² scene passed 135/135. See
  ~/PaintWork/dec26-tapstress/handoff/REPORT.md. On tmp/dec26-combined
  through c6d01f09, same app and tests as 0906423b. Complete combined
  and release checks. Keep the persistent report open.
  **Covering run, Dec 26.** On 5776d9d3 the test counted 0/6 translucent
  strokes at lift. All six are actually present in the final picture.
  Strokes were 2 physical pixels wide under the 200 grey threshold,
  compared to 10 in the passing iPad-paced test. Size thumb lower,
  opacity similar. The failed run's video shows Size 9 and Opacity 47%.
  See ~/PaintWork/dec26-tapstress/report-images/ink-failed-brush-settings.png.
  Trace the slider target and selected brush size on both tests and
  verify the gesture independently before any setup change. Keep the
  pixel demands and check every lift. Passing a retry proves too little.
  Dec 27 source review on tmp/dec27-strokecheck. The shared setup requests
  10% on a 1…200 range (20.9) and half opacity. 3bd3e24b logs readouts
  without changing gestures or assertions. See d6de04da:NOTES.md and
  ~/PaintWork/dec27-strokecheck/REPORT.md. Measure what the readouts
  actually show for each gesture, including the fast and paced variants.
  Do not make the probe more forgiving to accommodate a missed slider.
  Normal and iPad-paced isolation on unchanged app both showed Size
  37 (0.184899), opacity 50/48% for the requested 20.9 and 50%. Both
  passed 6/6 without a dip. That differs from Size 9 in the old red
  and still misses the target. Verify size after the real slider
  gesture before counting the pictures. No weaker screen criteria.
  All three earlier variants showed 37, 37 and 38. At 3a18f8d3 the
  new visible setup check failed immediately at Size 12 (0.05867)
  with the original driver. b53c8a5f tries the existing verified
  slider gesture, scoped to the six-stroke setup. Class 7/7 passed
  on b53c8a5f. Width 20 in all three, opacity 47/47/50%, each dark
  core 6 physical pixels. Six watched, zero dips every time. Trace
  removed in bc27a535. Verify opacity, restored gestures and the
  shared Playcheck before integrating the test-only change. A .75
  opacity mutation reached .7494, failed the half-opacity check
  before drawing, then was removed. The sampled Playcheck on restored
  code passed the six stroke checks and held cut (7 seen, no dips).
  The overall Debug result FAILED the original 30 s HSV limit with
  bar 3 left, first seen clear at the 33.6 s poll. Peak app 1,141 MiB,
  server 332 MiB.
  Memory warning on the Mac for over five minutes with one simulator.
  See BUGS.md Dec 5. Keep the failure and existing limit. Recheck with
  no host warning on the combined app, compare against unchanged
  code if still red. This result cannot qualify a release.
  12f43a4a on tmp/dec26-combined is exactly the test helper from
  bc27a535, matched patch 964402ea. No app change. Native results
  and small images in ~/PaintWork/dec27-strokecheck/REPORT.md.
  Keep all callers in the combined run.
  Dec 19 and Dec 27 both had bar 3 at 30.1 s and were first seen
  clear at 33.6 s. Recorded interval ~32.5–33.6 s, no direct finish
  timestamp. Different cache histories, harness settings and host
  conditions. Whole-run writes 24 vs 25 with five deduplications each
  and zero failures, app peaks 1,108.2 vs 1,140.6 MiB before the tap.
  Record per-frame work and host conditions alongside the actual
  deadline. See ~/PaintWork/dec27-strokecheck/HSV.md.
  No threshold change or rerun used to erase a miss.
  Prepare independent, low-overhead collection of that evidence
  for 9856645b before the next expensive Playcheck. Prefer existing
  trace points and offline analysis. Any missing event capture must
  be removable, scoped to a diagnostic build and excluded from
  release timing. Verify the reporting on both archived failures.
  No product edits or changes to the official gate.
  Dec 27. See ~/PaintWork/dec27-strokecheck/hsv-report.py,
  hsv-host.py and HSV.md. Two failures verified offline, including
  incomplete-log controls. From the zoom sample to the deadline
  both runs logged 3 more refusals and one additional wait. Evictions
  rose by 139 and 161. These intervals include other work. No exact
  per-frame attribution. Use normal combined checks first, optional
  uncompiled diagnostic only in isolation if needed.
  Dec 28, ee296af8 also missed the HSV limit, bar 2–3
  at 30.1 s. Compare this with the unchanged isolated
  Playcheck and the earlier traces. Keep the original result
  and the 30 s gate. Trace actual frame work if needed without
  changing the measurement or attributing a cause by timing.
  The separate sampler found 1,193.1 MiB in the same Debug
  Playcheck, above 1,165 MiB. The HSV deadline assertion
  fired before the later footprint check. Reconcile which
  process, phase, instantaneous and kernel peak, and what
  retained or requested memory in that interval. Check the
  unchanged isolate, earlier runs and prior app if necessary.
  Preserve both failures independently. No limit changes.
  Isolated 170030 repeated the same two issues, 1,192.4 MiB
  after the HSV tap and bar 2–3 at 30 s. Compare the two
  actual trees and invocation settings used for the earlier
  stroke check and these failures. Trace candidate ownership
  of the memory just after the tap. Plan the smallest matched
  control, accounting for cache and memory pressure. Prefer
  existing markers. Any added diagnostic must be removable
  and inactive in official tests. No product change until
  the cause is demonstrated. See BUGS and the earlier report.
  Use current Playcheck and helpers on both ee296af8 and
  the four prior product files from bc27a535. Same selected
  vector layer before HSV. Read the brush settings, actual
  layer handoff and pair events, per-frame work, high-water
  memory ledger and external footprint. Keep a fixed event
  bound. One unrelated new handoff logic test requires a new
  API. Use its previous file in both diagnostic builds only.
  Keep that test in the complete suite. Preserve images,
  original time and memory limits and byte-for-byte restore.
  Report actual execution separately from charged resources.
  Add a report guard requiring matched start/end events for a
  claim of simultaneous execution. Exercise serial, missing
  and overlapping samples. A shared peak alone is insufficient.
  The current trace peaked while making the live answer,
  before all six frame bakes. Trace the live answer's own
  retained bytes and the later cost of drawing each frame.
  The older code missed the deadline too, yet its app peak
  was in Fill at 1,142.1 MiB. See PERFORMANCE §42, §39.5
  and the matched reports. Current live preview peak was
  larger in all three runs. Cache residency and quick strokes
  varied, despite the same gestures. Isolate what changed in
  the live preview path. Reproduce the memory excess with a
  deterministic drawing or show why the real setup is needed.
  Compare identical artwork, starting cache, pressure and
  actual presentation. Check ownership and strip grants, then
  test the smallest change that attacks a demonstrated cause.
  Keep the timing issue separate. Count per-frame operations
  and unchanged pixels before choosing a cost reduction.
  Respect 192 and its device and picture requirements.
  Dec 28. In tmp/dec28-hsv start from the unchanged combined
  app after checking its full tree. Keep the candidate branch
  independent. Extend the existing opt-in BakeCostBench for
  the five-vector, frame-four live answer. Keep the two old
  Normal halves displayed and request the actual HSV picture
  with one, two and three warm leaves. Verify starting
  residency, pixels, backend and strip counts, admission,
  peak ownership and fallback, including memory the old
  picture still holds. Use device-derived rules in product
  code. A fixed cap is for this fixture only. Preserve the
  artist path and official Playcheck. Compare the six-frame
  timing issue separately. No broad changes to tile validity.
  ee903a84 verified 1/2/3/5 warm, 4/3/2/0 cold walks, exact
  pixels against the full reference, 13 chunks in each case.
  Every case held 1,068,344,576 bytes against the 888 MiB
  fixture budget. This is a charged peak, not app footprint.
  Use the proven excess as a failing assertion before changing
  the live answer. Check SCHEDULER rule 5, PERFORMANCE §42
  and the existing strip planner. Reuse the admission path.
  Keep all displayed halves and real memo lifetimes charged
  once, include GPU working and readback, CPU and assembly.
  Test the smallest safe change. Do not slow down ordinary
  frames, change public limits or weaken a picture check.
  Verify constrained and roomy cases, cold and warm, exact
  pixels, gate and live answer speed. If a smaller strip is
  needed prove the real tradeoff. No per-machine constants.
  b9d5e409 failed all five budget assertions before edits,
  global peak 1,168,964,576 bytes. No pixel or traversal
  failures. See ~/PaintWork/dec28-hsv/REGRESSION-DESIGN.md.
  Adjust live graded strips using the existing memory and
  price calculation under cache pins. Keep the flat answer
  and background policy. Check exact boundary, constrained
  and large budgets and feathered or non-neutral results.
  Run the real Playcheck on the eventual candidate. Count
  a pass only with the old timing, pictures and limits.
  d030e246 matched both Neutral and an adjusted effect.
  All five sampled peaks fit. The cumulative high still
  exceeded by 3,574,088 bytes. Trace the unlocked GPU pool
  next to the working, readback and mask lifetimes. Check
  for actual ownership overlap and event ordering. Compare
  cost against the old 13 chunks after the change to 54.
  Keep the exact cap. No blanket margin or hidden charge.
  Matched event and texture identity proved the duplicate
  entry during Metal completion. Old code also exceeded the
  cap before that event. Retain both tests. On tmp/dec28-hsv
  transfer ownership once under the existing lock for that
  same budget and completed work. Full final resident charge
  and real admission peak remain visible. Return only spent
  transient room, never the resident bytes, to any open
  reservation. Test nested, closed and standalone requests,
  other active memory, eviction, shrink, repeated release
  and bad inputs. No artificial trim. Verify original five
  drawings, exact peak, normal and constrained paths, real
  Playcheck, relevant callers and deliberate faults.
  bbe47785 passed the fixed-artwork benchmark and all 202
  focused tests on the verified binaries. Five art checks
  and the cumulative and sampled peaks fit. Recheck the full
  owner routine, faults and all changed callers. If this
  becomes the candidate, recompute the combined selection.
  The extra six tests bring static count to 7,339 here.
  bbe47785 real owner memory test. App high 1,141.7 MiB in
  Fill and server 332.1 through HSV, in bounds. During HSV
  highest sampled 872.6 vs 1,105.1 before. No visible change
  in inspected pictures. Still red after 30 s, first clear
  read at 35.6 s. Later steps unrun. Verify transfer, strip
  and drawing faults. Address the actual serial cost without
  weakening the timing, picture or memory assertions.
  Deliberate faults complete, 6/6 positives, six memory
  handoffs, six strip boundaries and two picture changes
  caught separately in 202554. Original code and hashes
  restored. See ~/PaintWork/dec28-hsv/NOTES.md.
  Dec 28. For that six-frame delay measure real reuse before
  considering a change. See ~/PaintWork/dec28-hsv/HSV-SIX-FRAME-NEXT.md.
  Small fixture first. Then use the same 5000² six-frame
  shape as Playcheck and the actual frame store. Compare
  Normal, neutral HSV, a visible adjustment and return to
  Normal. Count eligible and actually reused tiles, jobs and
  strips. Verify stored pictures at full and half resolution
  against independently drawn references. Prove changed
  pixels cannot share stale keys. Stop if old artwork is
  unavailable to the store. Relate the result to 192 and 32.
  Built 204048 and checked again 205011 on identical bbe47785
  binaries. Pressure 2 throughout both warmups, zero tests
  launched. Clean private teardown. Do not loop the boot.
  After cleanup available memory recovered from 60% to
  65% and swap used fell by nearly 1 GiB to 2,551 MiB.
  Final guarded use 205935 after cleanup reached normal
  pressure only at the last sample, 2/2/2/2/1. Two consecutive
  healthy samples required. No test ran. All binary checksums
  matched and the private simulator was deleted. Keep compiled
  diagnostics, do not repeat while the host remains marginal.
  No new long run at 97%. After reset, 234421 recorded
  2/2/2/2/2 at startup despite 72–94% CPU idle. Stopped
  before either case, simulator deleted, app, tests and
  source fingerprints unchanged. Investigate cold-start
  pressure separately before reusing this diagnostic.
  Keep both healthy samples and the original deadlines.
  Use one passive startup check with a fresh owned iPad 9
  simulator under the serial lock. Record pressure, free
  memory, CPU, load and swap through the boot and idle
  recovery. No drawing, test, service changes, reuse of the
  simulator or credit toward the actual warmup. Stop on a
  critical warning. Check when two good samples first occur.
  Dec 29 01:58 UTC. On startup-only-20261229015439,
  first two healthy at +15 and +33 seconds after boot.
  All ten samples pressure 1, CPU idle 21–90%, memory
  39–51%, no swapouts. No test launched. The startup
  warning did not recur. Private device removed. On that
  new evidence allow one guarded use of the verified 204048
  binaries with the unchanged runner. Require its own
  warmup, small check and pictures before the 5000² case.
  No retry on refusal. Retain pressure and timing thresholds.
  015933 got two healthy samples. The 1100 × 700 case
  passed 1/1 with zero skips. The separate audit refused
  the first START line, which prints literal expressions
  for size, phase and keys. 24 real job lines, 4 START and
  END pairs, 3 previous and 36 PIX lines. The missing
  values cannot be inferred. No 5000² call. Original,
  focus and probe binaries unchanged, source clean and
  simulator removed. See dec28-hsv/hsv-tile-probe-reuse-
  20261229T015933. Correct only the diagnostic output on
  the external overlay. Check every labelled field against
  the existing parser before building. Preserve the red
  evidence, audit, pressure and time gates. Recheck the
  small test first. No change to product, assertions or
  expected results. Keep the original compiled receipt.
  Independently establish what Release shows on the same
  bbe47785 app. The prior 35.6 s result was the single
  Debug method. Use the real tools/playcheck.sh on an
  otherwise unused iPad 9 simulator. Require all six IDs,
  full picture and footprint checks, unchanged 30 s limit
  and CPU evidence. Review the actual lower-layer, zoom,
  Grid and workflow pictures. No ship filing or install.
  A green result would leave the Debug failure and the
  six-frame investigation open. Never reuse a partial
  result as a full one.
  Dec 29 02:51 UTC. Release tools/playcheck.sh green on
  pristine bbe47785. All six IDs 6/6, zero skips, 553
  samples, 506 with the app. Peak app 1,093.1 MiB vs
  1,165. Display service 332.3 vs 450. HSV bars clear
  9.1 s, back to Normal 1.1 s and Hide 3.2 s, two pairs
  walked zero layer pictures. Six frames baked. Inspected
  all 21 attachments. Both selection paths kept upper
  ink and Multiply, Undo removed only lower ink. Zoom
  kept distant blue and four fresh marks. Grid held at
  half resolution. Three erasers, onion skin, Fill, Move,
  Liquify, effects and Hide completed. Host memory warning
  during this isolated run, no additional swapouts. 4 of
  99 host samples below 5% CPU idle. Simulator timings only.
  Evidence dec28-hsv/playcheck-release-20261229022629.
  Independent of the 35.6 s Debug miss. No official filing.
  Keep that clean Release build for broader verification.
  Dec 29. Prepare a local release candidate under
  PaintApp-dec29-readiness on tmp/dec29-readiness from
  origin/main. Require only the four PM record files
  changed on main since 62f65a6f. Replay all 53 changes
  through bbe47785 in order and verify every original
  tree apart from those four records. No conflict resolution,
  code edits or merge. Keep the working branches untouched.
  If exact, run the official simulator checks in series on
  that clean tip and use SHIP_EVIDENCE for each fresh run.
  Start with Release fast, then full UI in one hold, Debug
  fast and the final Release Playcheck, adjusting order to
  keep enough time and storage. Use the official selectors
  and verify actual IDs. Save any complete UI failure for
  the focused procedure in DEVICE. Never conflate this with
  the separate combined Debug check or the missing device
  comparisons. No merge, device deployment or staging
  before the remaining gates. No changes to checks.
  Keep PM receipts on tmp/dec26-records during the tests
  so the clean app tip and first-parent evidence survive.
  Measurement only. No product or grade validity changes,
  no bounding effects without the required device evidence.
  **Stroke and Undo, Dec 26.** Two additional tests stalled during the
  same 237-test run. Capture the screenshot timeout and the frame-1
  pre-bake failure separately. Inspect the retained results. When pressure
  is normal isolate each on unchanged code. Require a control comparison
  before blaming either the app or the machine. Avoid a larger timeout.
  The erase run stopped while asking for a screenshot after reaching Cut.
  The second stalled first at Create, then reading the canvas accessibility
  state. Dec 27, both passed on the unchanged app in one short
  group. Cut and Erase showed the right ink, all four Undo / Redo
  transitions had the correct first picture, no wrong samples. First
  Undo had not settled in 40 s although the right picture was already
  visible. Subsequent Redo settled. No product or timeout changes.
  Keep the original logs. Recheck both in the combined suite.
  Dec 28 UI 11 on ee296af8, Cut followed by Undo showed
  prolonged unsettled work. Retain actual first picture,
  acceptance state and resource accounting independently.
  Use exact unchanged build, an isolated warm run and earlier
  traces before attributing a cause. Check cancellation,
  eviction, memory pressure and any stale pending work.
  No extended deadline, weaker check or fix without proof.
  The isolated Cut Undo passed but already showed a finished
  frame just before Undo. The 400s failure came from the live
  picture with the finished frame still pending. Reproduce that
  state on purpose. Match actual visible Cut and presenter
  state through both Undo taps and allow work to finish without
  changing deadlines. Compare a normal prior-frame control to
  the live case. Capture task acceptance, stale revision, retry,
  cancellation/queue, memory requests and stacks if slow.
  No app change until there is a matched failure. Do not
  restart hours of tests blindly. On the unchanged build the
  remaining 88 ran separately. 75 ordinary passes, six staged
  opt-ins, Hide passed, five Playchecks passed and HSV missed
  its deadline. Separate diagnostics only. Keep full serial
  coverage for the combined run. Photos only on a synthetic
  private simulator. Stop on an actual failure.
  Match live and finished Undo timings on purpose.
  Use existing finite test-only bake delay in both arms
  only to set up the timing. Prove the actual picture at
  Undo. Require cancellation and first ink behavior, full
  release of the delay and final completion within 400s.
  Count work and completion for the exact document/frame,
  refusal and cancellation. Keep this outside the timed gate.
  Both matched entries passed but the worker was on frame
  two. Test the case where the worker has already accepted
  the actual Cut on frame one before Undo. Require exact
  revision, token and order at Undo entry. Check supersession
  and progress through the new frame. Prefer the same real
  scene with a finite delay scoped to that job, no scheduler
  or admission changes. Preserve the earlier 400s failure and
  every picture. Capture owned stacks if it stalls again.
  First exact run 180820 matched the finished frame. In the
  live case the frame was accepted and the 14 s interval
  elapsed before the observer caught it. No Undo tap.
  184224 fresh readiness matched and passed Undo during
  the accepted Cut. Undo then cancelled that job, restored
  the stroke and removed it correctly. The finished control
  this time deferred the first job and reissued the same
  frame. Keep its diagnostic premise failure separately.
  No product changes on these results. If the original
  failure recurs capture the actual job series, denials
  and progress before and after the real Undo. Keep the
  original 400s check, no combined credit from diagnostics.
  **Long waits on the Mac.** The single simulator encountered prolonged
  memory pressure and around 52 min in the two stalled tests. The active
  session resumed after 53 min on a requested 302 s check. Use the native
  log and elapsed times as evidence. Check actual lane progress, capacity
  and the meter after long gaps. No second lane. Keep the next verification
  groups small until throughput recovers. The run ended at 232 passed,
  one optional skip and four failures out of the planned 237. The
  simulator was deleted, pressure returned to normal and no additional
  layer run was started. All 237 IDs matched. See 0867a5ee:NOTES.md.
  **Dec 27 checkpoint and resumption.** The requested reset has passed.
  Kevin explicitly asked to continue the full queue. First isolate and
  correct the disappearing grey layer. Run the bounded brush controls and
  maintain the other workstreams. Keep a single build or test active.
  Preserve before and after pictures, report the whole queue in occasional
  tables, clean up as each job finishes, and install only after the full
  release requirements are satisfied.
  **Another reset, Kevin, Dec 27 at 12:37 pm Eastern.** He expects it
  around 5 pm today (22:00 UTC). Use the remaining allowance for useful
  work quickly and efficiently. Keep the single build/test lane and use
  spare capacity for independent source work. Checkpoint progress as it
  lands, watch the live meter, and keep the prior stop-at-reset instruction
  in mind. The weekly meter need not predict this extra reset.
  At 22:00:09 UTC it still showed 88% used, with ordinary usage
  allowed. No observed reset. Keep checking at milestones. Continue
  useful serial work until the actual reset, cleaning up at cutoff.
  **Reset observed, stopped.** At 7:11:45 pm Eastern Dec 27
  (00:11:45 UTC Dec 28) the meter went from 96% to 1%.
  Kevin asked for a checkpoint and stop at the reset. No combined
  batch launched. On resumption, complete the restored Release
  controls in 192, keep the mismatches separate, then the 9856645b
  combined checks. Real pen lift and the manual paper probe remain
  queued. Keep the single lane and all release requirements.
  Kevin checked the power situation at 1:44 pm Eastern. The Mac
  reported 11% on AC power and charging. Watch for a falling battery
  while heavy work runs. At 1:46 pm the battery service showed an
  8 W supply, charging. Kevin notified. Fell to 8% during the single
  test. Simulator removed. Watch net charge and prioritize light work
  during recovery. At 2 pm the battery service reported 8 W,
  AC attached but not charging, even with no simulator or build.
  Kevin was told. Preserve all checkpoints. No system power changes.
  At 2:08 pm Kevin said he had changed power sources. Recheck actual
  AC rating, battery current and trend before heavier work.
  At 2:09 pm the Mac still reported 8 W on the new source. It
  briefly returned to 8%, then 7% again with no build or simulator.
  At 2:11 pm Kevin confirmed the goal to keep working and use the
  allowance by 5 pm. Continue focused native work serially with
  low build concurrency, monitor real power and save often. Use
  independent source work alongside it.
  Dec 27 at 3:24 pm (20:24:33 UTC) the Mac disconnected from
  external power at 7%. macOS confirmed discharging. Kevin notified.
  Debug on 11c76d81 built successfully. Power guard stopped simulator
  startup before the Redo test, zero tests run, simulator shut down.
  Resume with these compiled files when external power returns.
  Power returned after a ~25 min interruption. At 3:50 pm the Mac
  reported 36 W and a positive charging current, 8% soon after.
  The existing automatic signing job began a Release build from
  the installed source e84295da in ~/PaintApp. The old profile
  expires Dec 27 at 21:43:22 UTC. Check the verdict without starting
  competing builds or changing renewal settings. The new app code
  remains gated. At 20:54:04 the renewal returned WAIT, current
  profile reused, no install. Redo resumed first from the compiled
  binary. The automatic renewal may build again from 21:45:22 UTC.
  Free the Mac before then. Verify the actual signing and installation
  results separately. This is renewal of the installed version only.
  At 21:37 UTC the single native slot closed. Removed the test
  build and simulator. Checked zero active builds and simulators,
  80 GiB free, normal memory pressure and no thermal warning.
  At 21:38 UTC the 36 W source was charging the Mac at 17%.
  Eight Dec 26–27 worktree build folders were empty. No remaining
  disposable product above 300 MiB found in this scoped check.
  At 6:04 pm the Mac was charging at 38%. At 6:19 pm Eastern
  (23:19 UTC) external power was absent. Battery 33%, estimated
  36 minutes under load. Kevin notified. Release Hide had built.
  Check energy at boundaries, protect the restored source and
  test results and avoid a second build if the charge runs low.
  AC returned by 23:23 UTC. The 36 W adapter was charging at
  29%, then 30% with positive current under test. Kevin notified.
  Preserve both Release products for the open sharp-zoom comparison
  in ~/PaintWork/dec26-zoom, about 602 MiB total. At 21:43:22 UTC
  the installed e84295da profile expired. Await the automatic
  post-expiry signing and verify installation independently.
  At 21:45:41 UTC the pinned dry run showed signing due and no
  staged build. The registered login job is idle. Wake the existing
  job once after checking the installed source and release gate.
  Keep its regular schedule, safety checks and app-in-use protection.
  No manual install or promotion of development code.
  The existing idle LaunchAgent was started once at 21:45:58 UTC.
  At 21:46:49 it fetched 62de2409, declined it because the release
  gate was incomplete and started signing e84295da. Only one build.
  At 21:50:31 UTC the same source was staged with a profile through
  Jan 3 at 21:46:55 UTC. At 21:50:32 the automatic safety check could
  not list running apps, so installation was deferred. Kevin notified.
  Determine device availability and a stale tunnel per docs/DEVICE.md.
  Keep app-in-use checks, no forced launch, manual replacement or user
  data inspection. Verify LAST separately. No repeat unlock requests.
  At 21:51:46 UTC the paired iPad was available. The documented
  device details refresh restored the process query. PaintSoftware
  was listed. This alone cannot distinguish a suspended app. Dry run
  at 21:52:02 reports signing not due and a staged build. Allow the
  existing job to retry the ordinary app-in-use check on the restored
  connection. Do not override a WAIT.
  At 21:52:11 UTC the restored connection allowed the existing
  agent to run the normal safety check. At 21:52:27 it reported
  OK, installed e84295da. LAST now names the renewed source,
  expiry Jan 3 21:46:55 UTC and bundle 1.0.43 (4126). No pending
  STAGED entry. Kevin notified. This was the installed version
  only. No development build, project inspection or app launch.
  The earlier Keychain refusal cleared. At 21:04 UTC
  1aa19c47 was verified on origin/main. The entire published
  range contains only TODO, BUGS, HANDOFF and SESSION_LOG.
  Use exact names and reject a failed inventory before syncing.


- **16K progress and device independence (32), Kevin, Dec 26.** The iPad 9 is a
  performance floor. The app should adapt to the Apple device it runs on, with no
  model-specific limit or budget. Kevin asked what has held up 16K and whether
  something else is blocking it. Separate development from the evidence needed to
  lift the limit. Move forward with the next independent tile work alongside sharp
  zoom and the release checks. Keep the native test lane serial and measure on the
  minimum device before enabling the larger canvas. Report each stage separately.
- Sharp zoom (32). Check all six review findings including a missing layer and a stale view
  when an adjustment is selected. Compare the picture during a pinch and on frame changes.
  All six review cases reproduced and seven focused checks passed. Film against d852fece
  on a 5000² drawing shows a new soft strip during pinch-out and a softer first frame step.
  Settled pixels match exactly. Rapid step and pan still show grey on both builds. Test
  a way to cover the edge from the first picture and retain detail as the view moves.
  Reproduced on the combined live and sharp zoom code at 9d17c31e. Both sample
  points turned grey in a real pan and contrast at the moving edge fell to 38 from 129.
  The settled drawing at 3/3 is correct. While waiting for frame 3 the old frame 2
  shows frame 3 in green. That line must turn black when the change lands. Guard
  both states. On d2eadea9 the moving edge reached contrast 93, still below the 96
  minimum. Test a bounded read of newly exposed tiles, including reversal and peak
  costs. 63/63 passed with 5d5b742c, then 23/23 for the backing lifetime. The
  5000² scene on 2b29eb43 twice missed the 300s setup deadline. The last frame
  was still drawing in a separate trace, with no refusals or retries. 40b10f6e
  fixes the misleading frame count. Compare the original two builds in Release
  on the same scene and deadline. Keep the pictures in ~/PaintWork/dec26-zoom.
  Release 2b29eb43 vs 76409b75 passed with one fixed scene, peak tracked
  1,050 → 968 MiB, 306 new tiles plus 145 reused. Rapid pan and settled step
  were exact. Compare identical transforms for the small zoom/pinch differences.
  The first picture after a frame step is softer. At the same edge the change
  was 61 instead of 77, then 78 on the next sample. Verify a way to have sharp
  tiles ready earlier without delaying the frame, borrowing touch memory or
  reading whole neighbors. Prefer reusing existing demand as soon as a step
  is known. Measure any additional idle reads and cancellation. Keep the
  correct, timely lower-detail picture on a miss. See release-pairs.
  The lower-detail picture and sharp tile read compete for the same memory
  and file lock. Starting both at the same time can starve the first view.
  Do not add a parallel request on a cold frame without proving it protects
  the first answer. d06d35ab on tmp/dec26-stepintent prepares a delayed
  sharp-read control for an already available preview. See its NOTES.
  Dec 29. Run this exact delayed step method in isolation
  at 67b0c096, Debug, iPad 9 landscape. Review both attached
  pictures and the read counts before any fault. Keep it
  separate from the rotated source and onion skin cases.
  No performance conclusion or product change from this.
  Dec 29 03:05 UTC, 1/1 no skip on 67b0c096 with unchanged
  app. The two landscape pictures show the correct third
  drawing before and after the delayed detail. Contrast
  increased, one extra visible read, no additional whole
  picture, zero main-thread decodes. No numerical contrast
  logged. No mutation, improvement or release claim. See
  dec26-stepintent/fallback-20261229030002. Device removed.
  a5df4fef proved a separate exact-pixel discrepancy on a rotated, reduced
  view. Padding by 16 changed 179 bytes on one of five transforms. Preserve
  exact equality and the motion margin. Classify and correct the cause, then
  exercise more origins, rotations and seams. Keep UI responsiveness.
  The extended checks also proved a separate two-pixel sampling mismatch
  during a rotated 1.21× zoom, even with a transparent background. Restore
  nearest sampling and the original paper boundary separately.
  587796e8 restored the paper edge. The source origin alone changes two
  blue samples at 1.21×. Neither margin nor clipping caused the residual
  ink discrepancy. The nearby pose disproves a simple rounding adjustment.
  Keep the exact reference test and keep this unverified branch separate.
  Check whether the system's full-width and full-height sampling coordinates
  can be established separately at bounded cost. Require the real two-sample
  discrepancy first, exact whole-source ink and alpha at distant origins and
  nearby rotations, unchanged filter, no canvas-sized work. Keep this a small
  isolated proof outside the install candidate. The macOS probe at
  ~/PaintWork/dec26-samplephase matched all 16 simulator controls. Separate
  X/Y strips failed in 20/44 comparisons on five poses. Do not use them.
  A direct provider matched eight cases but missed three samples at
  rotation 0.3001. Giving it every requested pixel produced exactly the
  same result as holding only 512² pixels. 28/48 comparisons still differed
  from the original. Reads spanned whole rows. Reject it. See
  ~/PaintWork/dec26-samplephase/classify-result.txt. The repeating tile
  probe reproduced the 16 controls but failed 143/181 comparisons even
  with the origin at zero. See ~/PaintWork/dec26-originproof/result.txt.
  No proposed replacement meets the exact reference and bounded reads.
  Keep the failing tests and both branches separate until resolved.
  Dec 27. Review what the failed isolated proofs rule out. If a distinct
  bounded way to preserve the source coordinates on both axes survives
  that review, prepare a single small experiment against the same exact
  controls. No fit-to-fixture bias, full logical backing, disk reads that
  scale with canvas width, new sampler or change to the product until
  there is direct evidence. Review stopped on existing evidence. At
  a distant origin even the provider with complete bytes and a repeated
  tile disagreed with the original at the same translucent pixel. See
  ~/PaintWork/dec27-phase/REPORT.md. No further experiment or app change.
- Onion skin after a rapid step and pan or a pinch out (32). The next drawing's
  green line stops early in the same comparison even after the current drawing
  reaches the edge. Seen under deliberate delay on Dec 22 and Dec 26, see BUGS.md and
  ~/PaintWork/dec26-zoom/quickgreen2/evidence/first-pan-after-step.png. Measure it
  separately on combined zoom. Require a failing visible test before changing the
  drawing path. Preserve the correct frame, layer cut, colour, opacity and budget.
- Baking after Hide (192). Five deliberate faults caught across 24 Debug cases on the
  preserved build. Restoring both old behaviours brought back exactly 269 layer walks.
  Run the combined Debug and Release checks, keeping the 200 limit, every frame and
  the memory reserved for touch.
  The sharp branch has a new exact-pixel regression. Verify whether Hide
  works independently on the combined base ea4e3752, porting only the
  changes after 5941619a in tmp/dec23-hidebake. No unrelated zoom code.
  If a sharp-only dependency is essential, keep the original order instead.
  Confirm the stale read, memory and touch-reserve proofs still apply.
- 3D Move controls (31). Check the eleven review findings including edge-on rings, orbit on
  a rotated canvas, deleting the layer, switching tools and leaving the figure visible after Done.
  3b8c7f8e records the original 21 cases. Focus on b91e8012 passed
  27/29 including all seven Guide cases. e7ce73d1 fixed ring clearance
  and checked the turned figure. Both cases and 45 controls passed.
  95962ff5 exposed a missing graded figure after Done under a 500 ms
  delay. 11ba77f4 checks that the intended replacement is visible. Graded
  and ordinary Done and camera Undo passed. Restoring the old readiness
  rule alone lost the figure again. All 15 review faults, 24 older faults,
  the projection change and both Guide groups were caught. Two additional
  plain layer faults survived the slow-bake control, a delayed draw and
  removal of the grade. Three independent turned-figure faults were caught.
  On 683aad05 all 33 focused cases passed, including the 16 original reds.
  af3562f5 has the same code in tmp/dec26-combined. Combined checks pending.
  tmp/dec26-plain3d (5f204289) has a test-only follow-up at dcc22837.
  d65f7aef moves those two tests to the actual c6d01f09 layer handoff.
  The clean pair passed 2/2 on 11c76d81 (same app as 9856645b)
  including both Done states and switching off the grade. Screenshots
  reviewed. See ~/PaintWork/dec27-focus/REPORT.md. Removing only
  the ordinary host readiness guard (UI2) showed the old front view
  briefly during Done. Sample 7 of 42 had 43.7% angle overlap
  instead of at least 70%. See ui2/{before,wrong,after}.png.
  Removing only the mask-to-draw refresh (UI3) still passed. The
  current test can pass if the host was blank or if the next content
  update restored it before exposure. Keep the guard. Record the
  actual role change, raster version, raw or derived content, coverage,
  install, unblank and first visible picture in order on this gesture.
  See ~/PaintWork/dec27-focus/REPORT.md. Exact control and fault
  probes in ~/PaintWork/dec27-focus/role for 11c76d81. Both patches
  apply and reverse to the original. Changed source, wrong variant
  and applying twice were rejected. The probes follow the actual
  surface exchange, physical mask, slots, cover and order after the
  change. The first two diagnostic-only builds found inconsistent
  main-thread annotations in the app and test targets. Both were
  reversed and corrected3 follows the settings of each target.
  Keep both variants identical except the tested guard. See
  ~/PaintWork/dec27-focus/next. Keep the original gesture and compare
  the pictures against the trace before drawing a conclusion.
  Both corrected runs passed 1/1, all 72 trace events checked in
  each. 133 points retained in every sample, 26 normal and 27 with
  the forced refresh removed. In both runs an old whole image
  still covered a physically blanked host. Its displayed revision
  was -1 and source revision 0. Without the forced refresh, the
  stale-version check triggered a refresh anyway. Derived ink was
  installed below the cover and the first exposed picture correct.
  Keep the guard. Its unique case requires a displayed picture with
  the current revision but wrong content on the role change. Neither
  run exercised that case. See ~/PaintWork/dec27-focus/NOTES.md.
  Determine whether an actual visible layer with an already current
  raster number can still hold the wrong image during this role
  change. Distinguish stale content from a stale number. Use an
  artist-reachable route or evidence of why none reaches that
  state. No duplicate gesture with the same blank host, no removal
  on the strength of the masking trace alone.
  Source review on 11c76d81 (same app as 9856645b) found that
  a visible mask can carry the current number and an empty base
  when the 3D figure needs a rendered image. The ordinary move to
  a live pair installs that image again before it uncovers the
  figure. Test the transition immediately after Done at a different
  angle while the graded pair is visible. Require equal revisions,
  evidence of what the second install did and the first uncovered
  picture. No fabricated state or failure inferred from call order.
  Keep the guard. See ~/PaintWork/dec27-focus/CURRENT.md.
  Dec 28. Prepare a small reversible test for that immediate tap
  on the candidate. Require a real graded pair, no temporary
  picture covering the old host, the existing visible side-view
  checks and the actual order of content assignment and exposure.
  If the actual path cannot be reached, record why. No extra
  product branch or repeated blank-host check.
  The 11c76d81 temporary control in ~/PaintWork/dec28-3d-visible
  requires the changed angle, unblanked visible grade and equal
  raster versions before the eye tap. Verify all 133 landmarks
  and qualify the edit itself before testing guard removal. Both
  patches reversed and passed static guards. Dec 29 00:54 UTC
  the exact control reached 132 of 133 landmarks. It stopped
  before the layer eye, no flight and no fault run. Incomplete
  premise, no evidence of a display failure. Preserve 133.
  See dec28-3d-visible/run-control-20261229T004716Z. Investigate
  why one point differs before any retry. Source verified
  restored, simulator and 1.1 GiB dedicated build removed.
  See ~/PaintWork/dec23-a5/MUTATION_MAP.md. Repeat shared
  checks if sharp zoom joins later.

**Owner ruling, Dec 3 night — scheduler and memory manager first; bug items wait:** *"if all the bugs are from the
memory and scheduler which is built but not released … it is a waste of tokens to fix them when the fixed scheduler
would fix them anyway … make the scheduler and memory manager actually work without bugs if it isnt already. All those
bugs should then have no need for an agent."* So: bug items (2, 3, 3b, 6, 7, 9, the red UI tests) get **no worker**
until 18 is installed and better than the pre-scheduler build on every axis with no crash or memory notice on the iPad;
then each is re-checked on the installed build with its existing test or recording (`tools/recording-scene.py`) —
whatever still fails is a scheduler/memory defect (back to 18) or independent (then it gets a worker).

**Owner, Dec 19.** Keep the orchestrator at project management level. Prefer Astra 6.3 for new work.
Give each Astra worker a whole task through verification. The orchestrator owns priorities, the shared
build lane, review and integration. Owner update, Dec 19 at 3 pm Eastern: run independent tasks in
parallel before the possible 7 pm reset. Watch the Mac's memory to avoid stalling it. Use light
jobs beside the native work, keep timings exclusive and respect the build and simulator locks.
Check live usage. The Dec 19 meter dropped from 75% to 1% used by 5:01 pm Eastern.
**Owner, Dec 23, 3 pm:** *"yup continue. Its a sprint."* The Dec 22 pause is over; run independent items in parallel. Later: *"after 4pm and the agents return, thats
the handoff point."*

**Owner, Dec 4 ~3 am: "Run until you run out of weekly usage."** Status reports list this whole queue with each item's
state; finished worker sessions are archived.

**Owner, Dec 4 evening: "if you can run things in parallel or make the worker faster somehow that would be ideal … burn
through tokens (efficiently) and then reset and burn again."** Work the scheduler cannot fix runs beside 18. The Mac,
not tokens, limits simulator work: timing runs get the machine to themselves.

**Owner, Dec 4 night: *"mac is no longer assumed quiet. I feel like todo 18 is taking so longer than it should"*.** No
run waits for a quiet machine (interleave and sample more); a merge gates on correctness (playcheck ×2, fast tier, full
UI suite with no branch regression); the A/B against 5e5bf15a gates **staging for the iPad**, not the merge.

**Owner, Dec 5 ~8 pm: *"the scheduler should not have any regressions and perform better … absolutely no more of this
where i playtest for 5 minuites and find tens of bugs and regressions. NONE."*** AGENTS.md bar 7: no install without the
timed sweep (every tool and one-tap stack edit on a Test1-shaped scene, touch-to-correct-picture against the installed
build and the pre-scheduler base, pictures compared).

**Remaining work, in the recommended order** (HANDOFF.md has the live worker checkpoints):
- **Ship and build features in parallel (owner, Dec 9).** Keep feature work going alongside verification.
  The owner approved the full UI suite and fast tiers on the iPad 9 simulator, with FirstFive and the timed
  sweep on the physical iPad (`d62d0141`, shipped Dec 11). Each owner-found regression becomes a gate check.
- **Nothing PaintSoftware outside the repo and ~/PaintWork (owner, Dec 10 ~1 am):** *"if for some reason there is
  paintsoftware stuff OUTSIDE of the paintsoftware directory … that is a big problem. Exception is paintwork which is a
  separate folder in which junk gets piled up."* Step 1 done (8029ff04): the orchestrator tools are `tools/orchestrator/`,
  their hooks in the repo's `.claude/settings.json`, their state in `~/PaintWork/.state`; old build logs deleted. **Step 2,
  after the ship installs (it uses these paths):** the deploy checkout `~/PaintApp` (706 MB, `.env` PROJECT_DIR; Xcode
  cannot read the Desktop) → `~/PaintWork/PaintApp-deploy`; the resign agent's pinned scripts, state and logs
  (`~/.config/paintapp/bin`, `resign_*`, logs) → `~/PaintWork/resign/`, its plist re-pointed, `--dry-run` green; tools
  and docs (install-ipad.sh, ipad-test.sh, ab-ipad.sh, resign/*, DEVICE.md, RESIGN.md) follow. Stays outside by
  necessity: the signing secret `~/.config/paintapp/.env` (never in git, never in a junk folder), the launchd plist
  (macOS reads only `~/Library/LaunchAgents`), Xcode's simulators, /tmp locks (cleared at reboot), Claude's own memory.
- **End the 4-hour test → fix → rerun loop (owner, Dec 11 ~12:15 am):** *"you keep going on this cycle where its 4hr test,
  fix, another test, fix etc. Its wasting a ton of time and effort … its going to go like this endlessly and keep on adding
  bloat to the program."* This ship's three full UI runs (3.6 h each) went red 7 → 5 → 2, almost all on timing asserts
  measured on a loaded Mac (Undo ≤ 1.0 s, orbit drops, stream colour) or test-harness bugs; the app diff was 117 lines,
  the test diff 740. Immediate New Canvas checks and sharing one launch for the timeline gesture class
  landed in `316ca072` (Session 67). **Next:** measure the full-run saving on the next ship, check focused
  reruns and decide where sharing another launch pays (TEST_OVERHAUL §2.4). Target under an hour for the
  simulator pass and minutes per fix.
  **Current combined check.** One serial Debug hold on tmp/dec26-combined
  for dab, hide, a5, grid, tap and brushorigin. All touch the same
  drawing paths. Run each affected test once, retaining every direct
  and indirect caller, the UI lints, all fault checks, both sides of
  the comparisons and the original pictures. Regenerate the plan on
  every code change. See ~/PaintWork/dec26-queue/coverage/README.md
  and ~/PaintWork/dec26-combined/REPORT.md. Keep sharp zoom, 16K
  (including tmp/dec28-lift), recording probes and film work separate.
  Keep the old-code Hide discrepancy open. No official runner changes.
  On ee296af8 reconcile all 2,455 selected IDs. Keep 2,075
  logic, 373 UI across 15 groups of whole classes, then
  isolated Hide and six Playcheck methods. Distinguish every
  skip, including the six requiring staged recovery data.
  Treat the device case and 14 benchmarks separately. Retain
  the original timing limits. See the Cut Undo issue above
  before another full attempt.
  On successor bbe47785 include all direct callers as well.
  See ~/PaintWork/dec28-hsv/combined-plan-bbe47785-dry/README.md.
  Original class group now 2,460. Fourteen more full logic
  classes add 265. Include 59 PerfBaseline and one effect
  timing separately for 2,785 total. Audit the 17 deferred
  benchmark IDs and separate device case. Verify the 53 picks
  off 62f65a6f and eight changed files against parent blobs.
  Update the external plan's candidate check, never skip it.
  Preserve every prior guard and reconcile expected IDs.
  Dry selection only. No claim of a passed gate.
  No automatic cross-run reuse. Incomplete results can guide focused
  investigation only. Require the full hold and official release checks.
  Follow TESTING.md. On failure stop, save the exact evidence and drive
  the same method alone on verified unchanged binaries. Set
  STOP_AT_BOUNDARY in the run directory to pause after reconciliation.
  Never overlap builds or tests. Keep the same private slot, reject
  missing locks, malformed samples, wrong devices and unexpected work.
  Allow three 15s settling samples on fresh boot, then require two
  consecutive healthy samples within five. No credit from settling.
  Keep the 5% CPU and all memory and disk guards. A brief idle-boundary
  warning can recover within the existing limit. Only the idle owned
  simulator may restart for a memory warning. No CPU-driven reboot,
  delay inside a timing measurement, automatic retry or advance on
  sustained overload or critical pressure.
  Preserve the earlier red controls. Verify the actual newest 40×200
  black test asset staged by tools/stage-photo-tip.sh on the private
  simulator only, including its content. Never use Kevin’s library.
  See ~/PaintWork/dec26-combined/FIXTURES.md. Keep the three crossings,
  separate Cut and To Cross roles, continuous visible gap, endpoints,
  Undo and live replacement count above one. See
  ~/PaintWork/dec26-combined/CUT-PREVIEW-VERIFY.md. Keep the four
  recorder callers, negative moving-frame checks and long list.
  Scroll only within stable bounds and toward the exact saved row.
  Verify the first filename, two strokes and the real stack. Keep
  the six quick strokes and 19 raster tile checks. Earlier evidence
  is in git 1a062401 and ~/PaintWork/dec26-combined/NOTES.md.
  100425 stopped before UI 02. The photo setup independently
  sampled low CPU idle immediately after a healthy boundary.
  Check every equivalent pre-action sample in the temporary
  runner. Apply the bounded idle recovery consistently before
  any work starts, including the photo step. Prove it refuses
  actual activity, invalid state or persistent overload. Never
  replay a partially completed import or active test. Keep
  full serial coverage and official release scripts intact.
  Pre-import boot scope and refusal cases passed. 105011
  reached UI 01 with the same build and failed its near-tie
  opacity gesture. Preserve the complete class and actual
  pictures. Isolate the exact failing method with the same
  binary. Determine what the slider and artwork actually
  showed. Preserve 0.5 ±0.005, both colours, merge and paper.
  Compare the existing precise gesture path and similar
  callers before changing the test. Do not infer a product
  fault. Require proof, controls and a reconciled final run.
  Check for remaining shared setup failures before committing
  hours to a fresh combined hold.
  The failing driver chose the same 41.5-point drag 18
  times after observations crossed in the wrong order.
  Both earlier passes used a different travel. Preserve
  these traces and reject duplicate probes and inverted
  brackets. Keep the existing 24-probe limit, actual clamp,
  opacity and drawn results. Cover every direct and indirect
  caller in the final plan. No app change.
  Original method passed alone. Correct only the horizontal
  test driver and retain the failing trace plus boundary,
  duplicate, inverted, clamp and probe-count controls. Keep
  the existing caller order and add all four uncovered classes,
  FillMend, GalleryRecovery, InterpolationOwnerKeys and
  OptionsPanel. Reconcile all 36 additional cases, including
  any simulator prerequisites, then the complete final run.
  Six GalleryRecovery cases need staged data. The changed
  horizontal brush-size helper is exercised in the damaged-text
  case. Verify its actual caller using the existing staged
  recovery path and a synthetic private project only. Record
  the exact ordinary and staged coverage separately. Check
  what the official suite selects and skips for these and
  other opt-ins before scheduling the full gate. Do not
  weaken requirements or change the release gate.
  Focused slider proof on ee296af8 uses the precise fade
  journey, real staged strict-text, and mutations. Run all
  other callers and Playcheck once in the full combined set.
  Distinguish selected runtime skips from passed methods in
  all release reporting. Resolve any unstaged coverage before
  an installation claim.
  At d96cd88c a tree-only integration check from 91f6169c retained
  the candidate exactly in every file outside the four project
  records, and every record exactly from main. 79 files differ from
  local main. No conflicts. No branch moved. Recheck actual commit
  identity and regenerate the test plan when integrating.
  Dec 27, limited power. After the four current-size brush controls
  and their corrections, reuse that test checkout's incremental build
  for the two Redo and two plain 3D checks where feasible. Use exact
  test files from 12f43a4a, 81f16e80 and d65f7aef. Record any app
  difference and keep each result on its own measured source. One
  simulator at a time, no concurrent test, no release credit for a
  focused result. Delete the build after the last linked check.
  Reuse compilation only across different tasks. Delete the brush
  simulator and require a fresh ID for the combined UI group.
  Dec 27. One small correction in RasterLayerTexture.swift triggered
  hundreds of compilation entries after a successful Debug build.
  Same flags. Failed type check explained a cold test compile on
  retry, not the app rebuild. First app correction recompiled 447
  app files and one test source in about four minutes. Independent
  reversal recompiled one in each target in under a minute. Keep
  the current build settings. Preserve both targets, the build lock,
  one job on limited power and clean official release runs.
  The Dec 22 candidate passed the Debug and Release fast tiers and Release Playcheck (Session 71).
  Full UI, FirstFive and the timed sweep still gate the next install. Keep unfinished experiments out
  of the candidate. BUGS.md records the remaining preview timing coverage gap.
  On the next ship verify the installed-build comparison on both 5000² scenes (docs/DEVICE.md).
  Report the 22 steps without a correct pre-scheduler pair. Never repeat the known out-of-memory iPad run.
- **Why the Mac chokes now, and a test/simulator overhaul (owner, Dec 9 ~2:40 am):** *"Previous sessions were able to have
  3-4 agents working at once with little to no overload … I think that all the simulations and tests may need an overhaul …
  more than a thousand, each project makes hundreds of tests … serious bloatware in the simulators and tests, and all this
  is just not cleanly organized to the high bar."* MEASURED Dec 9 02:38: **fseventsd holds 12 GiB** of the 16 GiB Mac
  (up 69 days; 1.3 GiB resident, the rest compressed/swapped; swap 8.7 GiB) and topped CPU in every overload since Dec 8 —
  the heavy-job caps never saw it. Owner restarts it (`sudo killall fseventsd`) or the Mac; pm-watch now alerts HOG over
  3 GiB. Then the overhaul, a worker after the weekly reset: count tests per class and what each proves, find duplicates
  and dead ones, the Release build-for-testing time (25–40 min) and what compiles in it, DerivedData inside worktrees (file
  churn under watched folders), simulator size; propose one clean structure before deleting anything.
  MEASURED Dec 9 03:05: **one Release compile is a single swift-frontend at 7.7 GiB** (whole-module optimisation of one
  app module), so two Release builds cannot share this 16 GiB Mac and each takes 25–40 min. Part of the overhaul: split the
  engine/model code into its own module(s) so a build compiles what changed and no single compile needs 7 GiB.
  **Audit and plan: [docs/TEST_OVERHAUL.md](docs/TEST_OVERHAUL.md)** (Dec 9). The owner chose A for Q1–Q4
  (`d62d0141`): iPad timings, shared launches with cold-start coverage, a separate test app for eventual
  full device coverage, and per-check mutation proof before deleting duplicate UI coverage.
  **Disk (owner, Dec 9).** Opt-in disposable workers measured 0.69 GiB after one gallery run and
  0.71 GiB on repeat (Dec 19, TEST_OVERHAUL §3.1). A clone plus its template used more.
  On the next ship check that no clone survives the full suite. Check longer worker runs against 0.8 GiB.
- **Shipped Dec 11 3:15 am: 2a190970 installed** (main e84295da carries the same app) past the whole gate — the owner's
  Dec 8 ship bar, now `tools/ship-gate.sh` + docs/DEVICE.md: full UI (landscape, 2 known timing reds proven load-only),
  playcheck, FirstFive on the iPad 41/41, the sweep A/B/A/B (24 rows truly compared, none slower; 22 not comparable
  because the 5e5bf15a base ran out of memory), fast tier Debug+Release. Evidence ~/PaintWork/ship-2a190970. Seen on the
  5000² scene, not gate failures: open ~4.5 s to picture, layer delete ~3 s, undo of "effect off" ~2.7 s. **Anything the
  owner catches on this build goes here first.**
  **Owner reports Dec 13–14 on e84295da. All three fixes are on main and await device confirmation.**
  - **Flicker with a layer above the active one.** *"fbd36 is eraser + liquidify, screen flickers. f16e7 screen also
    flickers during move. both happen when there is a layer above the current. Calls into question if the bake
    optimization where only the pixels that are being changed are re-rendered instead of entire sections."* Recordings
    `~/PaintWork/dec14-flicker/` (…F0F358AFBD36 = fbd36, …135EE55F16E7 = f16e7; `*.scene.txt` beside them): 5000²,
    `Layer 1` vector (189 / 284 strokes) under a `Guide` value layer (effect=guide). Every edit sends the canvas
    rest → live → rest/stroke while all 12 frames go unbaked; the flicker is a swap between pictures that disagree, to be
    found and fixed at its root (a test that every presentation shows the layer above). The damaged-region re-bake he
    names is 192 step 3 / VIEWPORT_RENDER V6 — not built, and not on V5's branch (V5 is tiled raster cels).
    **State (Dec 14, merged in the Dec 14 batch; owner's iPad check pending):** the canvas stepped back onto the frame's **previous bake** —
    the picture from before the edit — for one pair rebuild after each edit landed. Under an effect above, the live
    pair is cut over the hosts; an eraser stroke, a Liquify edit or a lasso float leaves the active layer out of that
    picture (`leavesLeftOutOfThePicture`), and once it lands the cut wants the layer back in. `LivePairFit` took the
    held pair for no pair (`.none`), so `SandwichPresentation.next` fell to `.rest` over the older bake: the erase, the
    warp or the moved piece undone for ~0.3–0.4 s, then back (in the recordings: `live bakeCurrent=True` →
    `rest bakeCurrent=False frameBaked=False` → `live` → `rest`). Fix: `LivePairCut.standsIn(for:)` — a held pair
    over the same hosts at this frame that leaves *more* leaves out is `.stale` (kept while up, never entered, still
    remade); its hosts already draw their committed ink off the held cut. Tests: `EditUnderALayerAboveUITests`
    (eraser, Liquify, lasso Move + Undo under the Guide; `canvas.host` now publishes `older:`, the steps onto an older
    bake — red 1 each before, 0 after) and `SandwichPresentationLogicTests.testAPictureLeavingMoreOutStandsInForOneLeavingLessOut`.
    **The partial re-bake he suspected is not involved**: the bake was right; the canvas showed an old one. The full
    re-bake of all 12 frames per edit is TODO 192's cost, not this flicker.
  - **Move corner drag scales about the centre** — *"clicking and dragging the nodes scales from the center and not
    just that node … some agent must have touched it somewhere, and that is worrying."* **Merged Dec 14 (batch).
    No commit broke it:** the box round a vector selection has scaled about its centre since it first had corners
    (the whole-layer handler before `2e0c5564` did too; lasso pieces got corners in `9b73083f`, Aug 23), while the
    raster piece always anchored the opposite corner. `ObjectTransformDrag` now holds the corner across in Uniform and
    Freeform (LASSO_MOVE §5.35); `MoveCornerAnchorLogicTests` pins both kinds of piece. Owner's iPad check pending.
  - **Move bar: Clear and Duplicate, as on the Select bar** — *"Duplicate button should basically stamp down the current
    while keeping the duplicate so user can continue stamping."* **Merged Dec 14 (batch)**, lassoed drawings and
    pixel pieces: each stamp is one undo step, Clear deletes what the box holds. Duplicate is off, and says why, on a
    keyframed drawing, with a pixel layer in an All Layers box, and while Puppet pins are out. Owner's iPad check pending.
- **Next install gate (bar 7).** Compare every tool and stack edit against the installed build and preserve
  usable pairs to the pre-scheduler build. Keep the iPad Liquify A/B and Fill re-timing below. The Dec 11
  FirstFive and sweep ran on the iPad after the Dec 7 test-app launch workaround.
- **Reorder/effect-off** remains paused on `tmp/dec7-reorder` (`3f44c62f`); HideScene timing is pending.
  **F6** port from `tmp/dec7-f6` (`a1d4e290`) is on `tmp/dec26-f6`. Verify it and run iPad A/B before **F7**.
  Dec 26. Reconcile the shot previews with current project recovery, packed
  drawing saves, cache policy, memory budget and the Hide comparison. Work in
  tmp/dec26-f6 from current main, keeping the original branch untouched until
  verified. Preserve the three-pair device comparison and the focused controls.
  Keep unverified preview work off the install candidate.
  Preserve the Q7 choice of Previews by default and an explicit Off. Before
  using V6, select a stored preview that fits the budget. Decoding a whole
  half-size 16K drawing would request 256 MiB. Check whether a forced save
  consumes an edit before stale work is cancelled, and whether parked tasks
  return their memory when a touch needs it.
  8c8f5f0c brings previews forward, 8c14106d prepares the two tests.
  Check the combined limit for kept frames and previews, late preview
  writes during a save or rename and cancellation during closed-shot decoding.
  Dec 27. de817749 on tmp/dec26-f6 adds a real save, rename and
  backup restore using a disposable 64² project. A late preview writer
  pauses while the package moves, then the current preview, file
  identity, restored art and absence of partial previews are checked.
  0bd6b3cf:NOTES.md records the remaining interval after
  the last token check. Keep earlier scheduler and dirty-frame tests.
  Check the shared storage total separately. Use a small isolated
  fixture with previews and kept frames each under the limit and
  together above it. Verify actual retained bytes and priorities
  after launch. No changes to user packages or behavior before proof.
  dc7ed049 adds two real 64² bake and preview pairs, within-kind
  age order, the reported disk charge, Previews and Off cleanup.
  Check both disk use and accounting. Do not assume an age
  ordering across the two kinds. See f50d17c2:NOTES.md.
  Dec 29 00:12 UTC, f50d17c2. The four focused Debug tests
  reached all four failures, six assertions, zero skips.
  See BUGS and ~/PaintWork/dec26-f6/risk-20261229T000721Z.
  Both lints passed, source clean and simulator removed.
  Investigate the save and grant cases on the shared paths
  before changing them. Retain the control without saving.
  Clear abandoned preview state without losing the saved
  revision or any real drawing. Count both stores under one
  limit. Preserve the separate closed-shot interruption check.
  **192** continues with the Hide bake work, then the later bake wins. **40** step 8 awaits the owner's
  Timing check. **11**/**12** still need iPad figures.
- After the install, re-check the paused bug items: **3b** (data loss, small), **2** (medium),
  **3** (large), **9** (medium; overlaps 18), **6**, **7** (medium each). The reopened **20** is pre-install.
- **Red UI tests:** load-dependent **PlaycheckGateUITests**; the Move UI test flakes 1 in 2 on main.
- Intermittent whole-iPad failures — unclear until it happens again with the crash catcher on.
- **Audits**: fixes that never reproduced, Nov 16 findings, legacy decoders, warnings — medium.
- **5** scheduler S6–S9 — large (VIEWPORT_RENDER replaces S6).
Not work for us: the list under "Waiting on the owner's check" (including Windows streaming, stage 5).

190. **A one-tap layer-stack edit must show the right picture at R1 priority (owner, Dec 5 ~7:30 pm, first minute on
   the installed 18, `c7cbdde9`, Test1).** *"i tried going in the canvas, hiding a layer, and it took a few seconds to
   render and then it displayed the current layer on top for a second and then rendered properly … Clicking the hide
   button is a user action that changes something on the canvas so it should be classified into high priority, so why
   is it like this? Are you really sure this scheduler actually works? … I am scared there will be several more bugs."*
   Recording `~/PaintWork/dec5-hide-evidence/recording-20261205-192351-…jsonl` (hide at 2.29 s, right at 13.48 s). Gate
   every one-tap stack edit on a Test1-sized scene with a measured edit-to-correct-picture time against the
   pre-scheduler build; the sweep (18 (d)) times edits, not only pictures.
   **State — merged Dec 7 (`3ca1e72b`), shipped Dec 11:** a hidden grade or blend keeps the hosts below
   the frame (`a42e74b3`). The active layer stays in the picture (`7b6ec10e`, `0fe83a6f`); the live pair is an R1 job R3 parks behind
   (`5e757c68`), walks each layer once (`112d23c6`), is cancelled when stale (`d00077e8`), answers an edit the bake has
   not caught up with (`4138ff71`), and is taken at rest only under a bake of the document as it is (`792e444b`); no
   onion ghost without its cut (`63e8cf92`). `HideSceneUITests` times all 16 one-tap edits: wrong 0, ≤ 4 walks; hide
   1.2–1.4 s against main's 3.0–9.2 s, effect-off 6.6–7.7 against 10.1–30.2 (PERFORMANCE §40, Mac under load).
   **Open:** still far from R1 (100 ms) — a pair re-walks memos R2/R3 evicted at rest. The Dec 11 iPad
   sweep passed its available comparisons. Confirm absolute edit-to-correct-picture latency on the next build.
   **Owner, Dec 7: `.soon` declined as it stands** (shown 0.3–1 s, but 287–406 MiB at rest, refusals ~240 instead of
   15–26, a reorder that never settled — PERFORMANCE §40). Revisit only with a cheaper way to keep pictures warm.
192. **Cheaper compositing and baking (owner, Dec 6).** *"it takes a lot of effort to build every single pixel on
   every frame and then bake it for each frame. This matters when you change one thing in a frame or multiple frames and
   also when they generate at the start. There might be a bunch of optimizations that involve just changing certian places
   or certian transformations of the previous bake, maybe other frames, or simply optimizing the effects. I bet you can find
   a bunch of cheap wins."* His examples: keep a still scene and render only the mover per frame; an area that does not
   change between two frames is not rendered or stored twice. Disk for speed is the agent's call (several GB on the iPad
   matters). *"And if there are other performance easy wins elsewhere you can work on them too. Just remember solid clean
   no bloat architecture is a priority."* Survey (PERFORMANCE §39, `BakeCostBench`): compositing is 90–95 % of a bake,
   disk 1.5–3 %; R3 runs ~80 strips a frame because `stripBudget` charges standing pictures twice. **Steps, in order**
   (each passing bar 7's timed sweep): (1) plan strips against the room really free and pin the frame's pictures across
   its strips; gate on the bench and `tools/ab-ipad`; (2) attribute the 0.6 s a frame a dedupe-only pass costs;
   (3) damaged-tile re-bake and tiles stored once by content — as VIEWPORT_RENDER V6; (4) the still scene composited once
   a span — only if still needed after (1) and (3); (5) effects bounded to their coverage — only on device evidence.
   Owner, Dec 6: *"animation is a lot of cel shading … on 16k canvas … most of it is probably going to be just white. This
   also applies to baked frames too."* — §39 items 7–8: a single-colour tile stored as its colour lands in VIEWPORT_RENDER
   V1; LZBITMAP needs an iPad decode run first. **State:** wins 1–2 and the refused strip plan's retry
   fix shipped in the Dec 7 build (`0a0752b4`, `a8acb3ec`, `ad22ed55`; PERFORMANCE §39.5). On the Dec 23 Hide bake
   branch the remaining excess walks have a separate cause and a candidate fix. Complete the branch's
   proof before moving to damaged-tile re-bakes, shared storage and the later wins.
   Dec 27. On the exact 9856645b combined app verify the independent
   Hide change 173083fe. See 9227656f:NOTES.md and ~/PaintWork/dec26-hide.
   Check the selected IDs and relevant file identity before the next
   native slot. Debug, five isolated faults and restoration, Release
   and comparison must agree on every correct picture. Confirm the
   original 269 walks and restored count below 200. Keep any failure
   and the release requirements. This run does not replace the joint
   checks or device timings. Use only one build or test and preserve
   actual pressure and CPU idle readings.
   Dec 27, preflight only. All nine Hide files are byte-identical to
   173083fe. UI identifiers and helpers clean. All 1,868 project IDs
   unique. ~/PaintWork/dec26-hide/run-combined.sh pins that inventory
   on 9856645b, serial jobs with two compiler threads, a mutation
   journal, pressure and idle readings and cleanup. Verify seven
   Debug controls and their restoration, 16 failed and 8 unaffected
   fault cases as expected. Release includes 329 logic IDs, two
   memory and one Hide UI, two repeats of seven, three single-case
   comparisons and a restored seven. Check the counts against the
   actual plan, then compare both builds. Debug control on 9856645b
   passed 7/7. Current ring six layer walks per renderer and exact
   pictures. Historical ring 34 Metal and 24 CG walks, up to two
   channel steps. Every group baked 3/3 initially and 3/3 on Hide
   without refusal or deferral. Pressure 1 at both ends, 2 at an
   intermediate check with 46% CPU idle. Counts only.
   Debug original fault returned 269 vs 34 Metal and 62 vs 24 CG
   with the released mask. The other historical case gave 110 vs
   34 and 62 vs 24. Current case 65 vs 6 and 45 vs 6, largest
   component errors 2 and 3 vs exact. All five fault checks matched
   the expected 16 failures and eight passes. Restored 7/7 green
   with all six rows matching the first run. Source restored, build
   and simulator deleted. See ~/PaintWork/dec26-hide/NOTES.md.
   Release 329/329 logic, two repeats 7/7 each. All six rows
   matched Debug. Memory UI passed 2/2 including Move and Fill
   with a nearly full scene and 60 edits, 56 Undos and a Redo
   reaching old artwork. The app displayed no memory notice.
   Background requests still logged refusals and overdrafts.
   Keep these separate from the cost of the small Hide samples.
   HideScene 1/1 on Release, 16 edits reached correct shown and
   settled pictures, 0 bad samples. The final counter read 4 pair
   and 33 bake walks. Separate background census 29 refusals.
   The first standalone Release original-behavior check failed
   for a different reason. Metal 91 walks, max channel error 2,
   CG 45 walks, error 3 vs limit 2. No refusal or deferral.
   Missing 269 halted the run. Both later original reruns and the
   restored Release rerun remain unverified. Source restored and
   simulator and build deleted. Compare previous standalone runs,
   actual fault selection and memory state against today's grouped
   and standalone controls. Keep the exact 269 requirement, the
   contrast limits and the independent result. No product change.
   Correction from evidence review. Earlier 269 runs all had
   preceding tests. There is no verified prior standalone 269.
   Fixture method text matches. Under the same fault in Release
   run the exact same seven cases as Debug, including the prior
   app-ring pair. Require 269 Metal, the five predicted failures
   by identity and two unaffected. Repeat three times if matched,
   compare isolated separately and restore a clean Release 7/7
   with all six rows. Retain the first standalone 91/45 and colour
   failure. Run no extra 329 or UI group on unchanged files.
   ~/PaintWork/dec26-hide/run-combined-grouped.sh and grouped-plan.py
   compare actual test start order against both earlier Debug fault
   logs. Offline, the guard rejected one-case and reordered logs and
   accepted both exact seven-case sequences. Verify identical fault
   patches before rebuilding. Restore and check the good app even
   if one matched-order fault run misses the expected failure.
   Dec 28 00:11 UTC. Same order and patch verified. Five failures
   but different IDs. The released-mask case passed at 65 Metal,
   81 CG and max error 2. Other historical case 73/45 with CG
   error 3, current 98/45 with error 3 on both. No refused or
   deferred Hide frames. Stopped repeats. Test order alone cannot
   explain 269. Already on the first current Metal case the end
   census differs (Debug mask cache 1 MiB, Release Metal 2 MiB).
   No chronology in this data. Observe room and grant ownership at
   each strip plan and the ring read and release before deciding
   a cause. No test limit or app change. Keep the isolated result.
   Reset interrupted the clean rebuild before the seven restored
   checks. Grouped run 20261227T235607 cleanup exit 130, build and
   simulator removed. Verified clean 9856645b and no active fault
   marker, zero builds and zero booted simulators. Do the seven
   restored controls first, without replaying the old fault.
   Prepare a separate bounded trace under ~/PaintWork/dec28-hide-order
   for the old room and stale-read behavior on identical source.
   Reuse the earlier strip and ring diagnostics with the same seven
   checks. Capture ownership and requested strip size before each
   decision, actual reserve, release, first differing decision and
   resulting picture. Keep the same order, old 269 evidence and all
   checks. No roster or product edits, no run during the clean
   controls or the combined suite. Separate instrumentation from
   unmodified evidence. Avoid new work if the existing logs suffice.
   Dec 28 01:35 UTC, clean restored 9856645b, Release. Seven of
   seven tests passed in the exact order. Current ring 6/6 walks
   and exact pixels. Both old ring cases 34/24 and max two steps.
   Independent same-order census check failed on the sixth row
   only. Ordinary old ring CG ended with 1 vs 2 MiB of mask cache
   and 186 vs 185 evictions. All other fields exact. The 329 group
   has different cumulative data. Keep this separate from both
   old-code mismatches. No threshold change or further reruns.
   See ~/PaintWork/dec26-hide/NOTES.md and clean run T012154.
   Verified no active build, simulator or source change.
   Historical strip logs show 269 walks on reaching the minimum
   quarter-frame strip size. A prior group gave 98 Debug and
   269 Release, reversing the current pattern. No first differing
   lifetime yet. See ~/PaintWork/dec28-hide-order/NOTES.md for the
   reversible per-frame trace on the same fault patch. Offline only.
   Dec 29. Run that diagnostic in isolation on disposable
   9856645b, Debug then Release, using the original seven
   selectors and order, exact existing roomstale patch and
   original checks. Preserve the raw traces, both earlier
   mismatches and any audit refusal. Reverse the trace and
   fault, prove pristine source and remove temporary builds.
   No repeat of the unmodified census or release credit.
   Debug at 020305 reproduced all seven results in order.
   Five deliberate failures including 269 Metal walks over
   200. All six rows had three cold and three Hide frames
   with no refusal or deferral. 3,451 trace lines, 94.5%
   and 71.3% idle at test boundaries. Release taking its
   turn. See dec28-hide-order/trace-20261229020305.
   Release same 7 in order, 2 green 5 red. Audit refused
   the reason. With the mask released, 121 Metal walks,
   max error 3 vs 2 allowed. Debug 269 and error 2. The
   uninstrumented Release case had 65 and 2. Current
   ring 65/45, ordinary old ring 73/66 (Metal/CG).
   All Hide rows three cold and three after Hide, zero
   deferral or refusal. 3,249 trace lines. Test boundaries
   73.2% and 76.5% idle. Both patches reversed. Six pristine
   hashes, two private simulators and 2.2 GiB build removed.
   Have a source worker compare the first differing reserve,
   read, release and strip decision across these two traces.
   No conclusion about the uninstrumented runs from this
   changed Release sample. Retain both directions and the
   original tolerance. No further rerun for the same evidence.
40. **Rebuild the auto-interpolation engine from the bottom (owner, Dec 4).** *"this could be a good time to start the long
   awaited auto interpolation engine rebuild … you have 2 (or more) frames as reference and it creates a third in between. The
   problem is that the current design only works for the most basic of shapes. Part of this is that it seems to move each
   stroke individually, so you end up with a bunch of squiggles moving to different places. … We need to somehow generate an
   in between frame using brush strokes between 2 frames. It needs to account for thick lines caused by many strokes overlayed
   on each other … some things id like to remove right now are the color groups that get automatically assigned and all the
   grouping code. The guide strokes implementation is also very below par. lets start from the bottom and decide how we are
   going to do this. It must not use machine learning, scrubbing on a unbaked interpolation between must be near real time,
   generation should ideally be fast and not scale much with stroke amount. I want to keep the interpolation as simple and
   fast as possible to use. For testing, you can draw something like a cube rotating or other objects."*
   **Owner's answers (design, [INTERPOLATION_V2.md](docs/INTERPOLATION_V2.md) §12):** texture swap — the agent decides;
   unmatched ink fades, but solve the both-at-50 %-mid-way problem; **guide strokes stay** ("the implementation was just
   the bad part, not the idea") — redesign them; old documents: **no legacy support**. *"links is basically color
   grouping. If two strokes have the same color they will be linked. Middle keys is a given if you cannot discern the
   rotation of the cube."* — same-colour lines in two keys are matched (artist's own colours, never auto-assigned); no
   Link tool. Per-part easing: "no idea" — agent decides. A guide steers every in-between of its span; the button is
   **"Path"** ("Clear Paths"). Dec 5, on the guide screenshots: the in-between ball was garbled — the engine must be
   rigid first (R8). **Owner to confirm**: per-span paths, no path editing, Clear Paths.
   **State:** steps 1–6, R8 (`0b4d6fc0`), Generate at 1,000 strokes (`3f09cddf`: 7.6 s → 0.29 s) and 191 (`071e6b16`) are
   merged. The Dec 19 comparisons cover both profile drawings and Hard Interpolation Test 1. **Merged
   Dec 22, waiting for the artist's iPad check:** the arm's fingers stay apart, a line stays whole as it changes hands, paired
   hair and the fringe hand over, both drawings' order is kept, and a Liquify or Puppet bend stays on the live drawing.
   **Hard turn, remaining detail.** Look for a mathematical improvement to any visible change in the
   hair or lashes around the middle. Keep eyelids, nose, jaw and deliberate overlaps. Accept a change
   only with measured improvement and rendered comparisons in both directions.
   **Turn, second check.** The Dec 19 paired hair trial still shows a sudden switch of the
   fringe over the eye and the lock against the cheek, and a change to the neck line in one or
   two Timing steps. Compare those and the lips with the original drawings. Test a continuous
   exchange of visible ink on the actual outlines. Keep an improvement only if it preserves
   intentional gaps, dark clean lines, brush marks, both directions and the speed of Timing.
   Simply fading the long strand over the eye leaves a gap. Avoid piling on special cases.
   **Other previous drawings, Dec 19.** Recheck the sketched rotating cube. The prior report
   says two top edges exchanged places. Dec 26, the actual sketched fixture on 2b29eb43
   shows a gap and a floating top edge at 45–55% in both directions. A middle drawing
   clarifies the long turn. See ~/PaintWork/dec26-turn, BUGS.md and tmp/dec26-turn.
   Establish the cause and guard the visible outline. Preserve intentional retracing,
   both key drawings, the middle drawing when present and the artist's open contours.
   A genuinely ambiguous turn still needs another drawing, as agreed. Change the
   matcher only for the identified visible error.
   Dec 27. The same corner belongs to both exchanged edges. Check
   the other ends. A final match also uses just an interior span on
   both lines, so the later trim needs checking independently. Preserve
   the small intentional wrist gap. See tmp/dec26-turn c05e9174 and
   ~/PaintWork/dec26-turn/PAIRING.md. Run the four original sketch
   checks before the prepared tracing experiment. No matcher change.
   Dec 29 00:05 UTC, c05e9174. Four selected and run, no skips.
   Exact key drawings passed. Geometry failed at 45% with the
   rear corner 27.01 px from visible ink, limit 10. Both cold
   editor tests stopped at this corner at 45%. Reviewed all four
   landscape screenshots, both originals at 0% and the floating
   edge in both directions at 45%. No later UI samples. See
   ~/PaintWork/dec26-turn/artist-20261228T235828Z. UI lints
   passed, private simulator removed, tree clean. At 00:07
   the standalone audit completed both directions on c05e9174
   in 5,512 lines at dec26-turn/pairing.log. Review contact
   and trimming separately. No change to the matcher.
   **Later step, owner Dec 6 — warp an in-between:** *"if the user does not like the position of something they can simply
   puppet warp it or liquify to how they like while it is not baked and it will work. Since those two only change the
   positions of the points making the lines, should not be hard to implement. Probably should do this for when both
   features are mature though."* **Owner, Dec 6 (later the same day), on where it lives:** *"it may be a good idea to
   have liquify and puppet warp icons in the interpolation ui instead of having the user manually selecting move and
   switching modes."* — Liquify and Puppet Warp buttons on the interpolate bar's dock card. And: *"on dec 4 i meant on
   inbetweens from the other interpolation"* — the Dec 4 refusal (LIQUIFY.md §1) is for keyframe animation's tweened
   frames and stays. **Owner, Dec 19, answered A and A.** Save a small correction for this one live
   drawing in-between. Timing stays adjustable. The prior restriction on extra saved data has this
   specific exception. Leave the two key drawings and neighbouring drawings alone. After a change
   to the source drawing, follow only the identifiable lines. He was unsure of the second question.
   Show the example of a corrected mouth moving with the face while an unrelated new stroke through
   the old position stays untouched. On uncertain matches leave the new ink alone. Confirm reopen,
   undo, redo, timing, redraw and Convert to Drawings on both tools, with geometry and visible UI.
   The Dec 22 save and drawing fixes cover the verified review cases, including Reproject, conservative
   correction matching and a visible stroke next to hidden ink. BUGS.md keeps the known pasted-copy case.
   **Timing's first 10 points, Dec 21.** The iPad's own slider ignores them (BUGS.md, measured from his Pencil). Asked
   Kevin: leave the system slider, draw our own that follows from the first point, or add small step buttons.
   **How old projects are updated, Dec 22.** AGENTS.md's rule rewrites every project, backup and Trash copy at the first launch after a
   format change. That could put an older version over a live drawing. Built instead: an old project is read as it is when
   opened and changes only when saved. Asked Kevin whether the rule should change to that; it stands unless he says no.
   **Next iPad check.** Try Timing on both profiles and Hard Interpolation Test 1. Verify near-real-time
   feedback and generation within a few seconds. Check the lip, jaw and eye through the middle, new
   teeth appearing at 55–80% and changes in hair and tooth outlines around halfway. Keep the Dec 9
   scenes and Dec 19 comparison strips until the artist has checked them.
18. **Switching a layer back from HSV to normal: the canvas does not update and the frame bars stay orange/yellow (owner,
   Dec 3).** *"when i switch back from hsv to normal, my canvas does not properly update. On the bottom I can see that the
   yellow bars on the frames are taking forever to load. It may probably have to do with the scheduler. These memory and
   performance regressions were only introduced after the scheduler which promised to do the opposite, so please fix it
   good this time. I hate having to keep on pointing out bugs in the scheduler. You can test on the ipad if you want."*
   (Evidence `~/PaintWork/dec3-hsv/` deleted.)
   **Owner, Dec 3 — fix the root cause: make the scheduler and memory manager work properly, whatever it takes:** *"number
   18 is likely due to bad scheduler and memory allocation, that agent or agents after it should fix the root cause:
   basically make the scheduler and memory allocator work properly. Who knows, it may need a complete recoding. Remember
   to do tests on the ipad. It should be much better than the previous version before the scheduler, quantitatively.
   Less memory use, better performance. There was anothe todo task on basically scanning and fixing all the regressions
   introduced by the broken scheduler. My reccomendation is to do it right after or as part of this agents job."* And:
   *"because you at the very start of this app did not implement a scheduler when i mentioned real time as one of the
   requirements, there was a massive amount of code debt and now that we changed the base of the program, everything on
   top that was built for something else has bugs. At some point, I need your complete confident conformation that the
   app is in a completely good state."*
   **Programme (owner ruling):** (a) baseline A/B — the last build before S1 (`fe69a7c0`'s parent) vs main, on the iPad
   (unlocked only; own fixtures — docs/DEVICE.md) and the iPad 9 simulator: app memory, stroke latency, frame step, play,
   pan, fill, undo, bake time per frame, kind/effect switch settle; (b) root-cause and redesign or rewrite the
   scheduler/memory manager as far as needed; (c) main must beat the pre-scheduler build on **every** measured axis,
   shown in a table; (d) the regression sweep (9(h) (6)): drive every tool A/B against the pre-scheduler build and fix
   what broke as one batch. **"Good state" confirmation:** the full UI suite green, the A/B table better everywhere,
   every tool driven on the iPad with nothing found, the playcheck green.
   **State:** merged Dec 4 (`d540267e`, root cause in SCHEDULER_DESIGN §10) with fixes `a98c7afe`, `3041fb78`; installed
   Dec 5 (`c7cbdde9`). iPad A/B passes (`~/PaintWork/dec4-ab-prep/run-ipad2/summary.md`: bake 2.19 → 1.66 s/frame, steady
   play 802 → 362 MiB, notices to 0; effect steady 820 → 872 MiB accepted). Not compared: the undo-restore axis. **Left:**
   the remaining comparisons and the "good state" confirmation. The Dec 11 iPad sweep compared 24 of
   46 rows with the pre-scheduler base, all passing. The old build ran out of memory on the other 22.
2. **A Move's content vanishes while resizing (owner, Nov 29, build `295db7e7`, user feedback).** Owner clarified:
   *"by high priority i meant on the real time priority"* — the preview's render is **R1 in the scheduler** —
   *"the same priority as direct user canvas actions like brushstroke, erase, fill tool, move"*. *"when i move
   something and adjust its size, it disappears for a few hundred milliseconds to even seconds before turning back on.
   This counts as user feedback so it should be pretty high on the priority list … and i should have the same mechanism
   in stroke preview render if it cannot update instantly. Remember to follow proper architecture protocol, so the
   preview rendering ideally shouldn't be written twice, and if flexible because other systems may use it."* Recording
   `recording-20261129-031726-…jsonl` in `~/PaintWork/nov29-move-resize/`. Rule: **the screen always shows the last
   complete picture until the new one is ready**; **one preview-presentation mechanism** shared by Move, stroke preview
   and any other live preview — extend the existing one, never a second copy.
3. **Fill bleeds over other fills with Mend Gaps (owner, Nov 29, build `295db7e7`, Test1 frame 4/5).** *"when i fill a
   section, the fill does not respect the boundaries and bleeds over other fills. Mend gaps seems to be the cause."*
   Evidence `~/PaintWork/nov29-fill-bleed/`. Owner, same message: *"im tired. I dont want to keep endlessly catching bugs
   and wasting tokens, i want to get to adding new features."*
   **Owner, Nov 29 — the mend should never cross the walls:** *"when mending a gap between a fill and another fill, what i
   often see is it disobeying its fill border strokes … Imagine a V shape with nothing in the middle, fill 1 on one side,
   and fill 2 on the other. When fill 2 is placed, the bottom middle of the V gets filled over the walls because fill 1
   and fill 2 are below mending distance. Ill let you figure out how to fix this. remember fill must be near instant as a
   requirement. One possible way is to bound the mend extra fill only under strokes, as we never want the fill to go
   outside of the strokes that wall it, but instead mend under the strokes. Dont hyperfixate on my suggestion though."*
   **State:** the bleed and the V are fixed (`a56856d3`, `FillContainmentUITests.testMendGapsInTheOwnersV…`; owner check
   below). Not covered: a fill on a different referenced layer still counts as ink to the mend.
   **Left — stair-stepped edges:** `FillWindow.fitting` drops below full scale past `MetalFillEngine.workingPixelBudget`
   (≈ 2,170² on the iPad 9; `FillWindowLogicTests.testAFillPastTheBudgetLandsAtCanvasScaleThroughTheWindow` pins
   scale < 0.5). Needs a full-resolution tiled fill carrying connectivity across tiles (`MetalFillSession` per tile);
   then flip that test to scale 1. **Left — not near instant on big regions** (MEASURED, sim Debug: a 2,500×4,900 region
   on 5000² takes 4.8–13.5 s; the slow runs grow the window to the whole canvas — look there first). Two fill UI tests red
   alone, also with the fix reverted: `FillContainmentUITests.testBucketKeepsASelectionClippedThroughCommitUndoAndRedo`,
   `FillLiveAdjustUITests.testAdjustingThresholdAfterFillReappliesToUncommittedFill`.
3b. **Raster layer, 5000²: an adjustable fill is followed by `saveFailed` and the next strokes are lost** — found by the
   memory worker (`~/PaintWork/nov29-mem-evidence/base-raster.log`). Not reported by the owner; data loss. The R1
   refusals then named can no longer refuse (`8fa139ef`), but the raster session was dropped from
   `LongEditSessionMemoryUITests` and never re-run. Settle: run it on a raster layer.
5. **Scheduler build, S1–S9 ([SCHEDULER_DESIGN.md](docs/SCHEDULER_DESIGN.md)).** S1–S4 merged; S5 merged with 18.
   **Left:** S6 bake throughput (replaced by VIEWPORT_RENDER), S7 rest, S8 stream, S9 device gate. Owner to check on the
   iPad: step and scrub a baked scene. Bake-speed baseline (iPad 9 sim, playcheck): one step to a settled frame
   2.23–2.38 s before S1; bake 0.19–1.52 s a frame.
   **Owner rulings (built):** Nov 26 — a second Fill tap while the first is still drawing is **QUEUED** (lands after the
   first; never dropped). Nov 26 — kept bakes live **inside the scene package** (`<package>/bakes/`; shares, backups and
   duplicates grow by them — accepted). Nov 25 (design §7): Q1 — stepping onto a never-drawn frame keeps the previous
   frame until the new one is whole (no soft-first); Q2 — a **Settings option "keep baked frames between launches",
   default OFF**; when on, bakes are kept inside the package within the disk limit; when off, emptied at launch.
6. **Undo latency.** Vector Undo is done (`eb58e751`, `fb05c8f7`, `6d806da2`). V5 of (32) shares unchanged
   tiles across raster versions and prices stroke Undo by the cells it touches. **Owner's report, not yet confirmed
   fixed on the iPad:** Undo still has *"enormous latency"*. No new broad audit or testing/storage framework. Leads if it
   persists: settled Undo's clipped repair copies a full image (PERFORMANCE §11.11b); the On Top stream's queue. On the
   iPad: one Undo per quiet interval, stream off vs a moving On Top stream, timing tap to ink disappearance. Change the
   renderer only if that comparison supports it.
7. **Stroke latency and pan hitches (medium).** Open: live stamping `DabImageCache.stamp` on main; Core Animation
   converting every landed picture on main (`RasterSurface`'s byte order is not CA-native); the lift's
   `settleCelContent()` rendering a window-sized eraser picture on main. Standing rule: the screen never shows a mix of
   old and new pictures. Owner on the flicker, reported gone Dec 2 on `3be42ffc`: *"placing down a stroke still causes a
   brief flicker in the layer sometimes"* (Nov 26); check *"brief flickering when i lay down multiple brushstrokes"*
   (Nov 25) stays gone.
9. **One memory manager, not one per feature (owner, Nov 25: *"you decide … different features may have
   different specific memory management behaviors that they want programmed in … with some things needing
   to be strictly real time"*).** Decided: designed together with stage 2 as one page. The page settles:
   (a) *mechanism central, policy per feature* — a feature states facts (how it comes back, cost, predicted next use,
   stand-ins) and may supply hooks; the manager alone decides when; (b) *real time first* — R0/R1 run on reserved
   memory and never wait on disk; spilling and loading are R3 (R2 when predicted next), off main, stopped by a touch;
   (c) *arbitration* — class, then cost-to-get-back per byte, then recency; a floor per feature; limits against thrash;
   a job holding memory never waits for more; (d) one disk limit, bounded write rate, spill only what is dearer to
   rebuild than reload; (e) proof: the gate with a trace — zero R1 waits on disk, zero spill/load on main, hit rates;
   (f) **use every core** (owner, Nov 25): core counts read from the machine (the iPad 9's A13 is the minimum: 2 fast +
   4 efficient cores and a GPU) — classes map to QoS (R0/R1 on the fast cores, bake / thumbnails / spill on the efficient
   ones), big jobs split into tiles across cores, how many at once set by cores *and* memory, a core always left for the
   pencil, measured as throughput on the device's core count and not the Mac's; (g) close the uncounted ~300 MiB
   (MEASURED Nov 26) by making that memory asked-for.
   **(h) Owner, Nov 29 — out-of-memory error messages, now HIGH: *"I'm also repeadidly getting the out of memory errors
   and its getting very annoying. I suspect it is because the undo cache triggers it, then it discards, then it fills up
   again and triggers it. Maybe its something else. Regardless, errors that keep popping up is infuriating when you are
   just trying to work. Those pop up error types should be very rare and ideally non existent."***
   **Fill with broken borders** (owner: *"I would not be so confident as to blindly assume they are the same error …
   There could be a decent chance though"*): *"When a fill is placed and the settings are being adjusted and the user is
   panning the canvas sometimes it fails to fill properly and has weird borders. Recording is on ipad, last bit."*
   (`~/PaintWork/nov29-fill-borders/`). Found: not a refusal — `FillWindow.fitting`'s scale < 1; belongs with item 3.
   **Owner rulings, Nov 29 (memory):** (1) *"the memory popup errors arent a single error. Theres like maybe 2 or 3 that
   constantly keep popping up"* — identify each. (2) If a fill was refused for memory, the memory manager failed: a
   direct canvas action (stroke, erase, fill, Move) outranks everything; *"The undo steps at the bottom of the stack …
   would be the one of the lowest prioritys because the user will likely never undo that far."* (3) **Undo: about 5
   steps in memory, the rest offloaded to disk; if disk gets dangerously high, delete the oldest.** *"if the bitrate on
   the disk allows them to do instant undos from disk then i dont see why we ever need to keep undo steps in memory"* —
   measure disk undo latency and keep in memory only what disk cannot serve instantly. (4) **Nothing may grow beyond
   O(k) memory without spilling to disk** — *"We have very limited memory on this machine, so anything that has over
   O(k) memory complexity and also does not cache to disk should ideally not exist, or else we risk a crash."*
   (5) **The memory manager is broken (owner, Nov 29):** *"it may not just be an error, the apps functions are actually
   likely degraded because of it … Ideally the app would have functioned just fine even with all this overloading, but
   it does not … you promised much lower memory after the scheduler, yet now i get errors that it is overloading
   constantly. Thats quite a significant regression from before the memory management was implemented … i would even
   consider the possibility of a memory leak or many … the fact that a build like this passed every test and shipped
   onto my ipad is by itself a significant failure of both delivery and the gates."* A/B against `eb58e751` (pre-S4),
   leak check, and a gate that FAILS on any memory notice, refused direct action, or growth across cycles.
   (6) **Regression sweep approved** (*"Do the sweep whenever. Getting the app in a working state is priority, although
   the recolor is lower priority"*) — now 18 (d). Owner doubts a repo-wide AI sweep finds much — drive tools and compare
   pictures. *"saved a recording of the ipad running out of memory and throwing an error. I dont see anything else wrong
   other than that error."* (`~/PaintWork/nov29-oom/`, build `295db7e7`; Jetsam logs not pulled.) And: *"Do certain
   things scale memory wise with non constant memory O(n) complexity? … if anything that takes memory without a defined
   upper bound exists, it may run out of memory. For example, does the move tool take more memory the more objects it
   selects? or does undo do that too? like for example it can cache part of the undo stack to disk if memory gets too
   high, thus achieving O(k) memory complexity assuming infinite disk. These are things the scheduler/memory manager
   should automatically manage."* Ruling: **every consumer has a defined upper bound**; what grows with the document or
   the history is held to a bound in memory and spills to disk, managed by the memory manager. Also asked: *"what is the
   current memory the app takes made up of approximately? Like 20% undo steps, 60% gpu canvas rendering, etc."* — a
   breakdown by category.
   **State:** S4 (a), (b)'s reserve, (c) merged; the Nov 29 fix (popups were `workNeedsMoreMemory` and
   `outOfMemoryToDraw`; R2/R3 now wait silently; raster undo 5 steps `.soon`, older spilled to disk, disk cap then oldest
   dropped; disk Undo 133–135 ms on the sim) and TODO 13/16 are merged. **Left (medium; much overlaps 18):** (b)
   spill/load, (d), (e), (g) re-measured; A/B of the long session on `eb58e751` vs main; leak check; the long session in
   the install gate; still unbounded: `RasterResidency` (an entry that can hold the whole budget), kept-pixel patches;
   the bake cannot finish while he edits (R3 refusals climb); the memory breakdown.
   **Merged Dec 22:** reopened strokes stay packed until used, and Undo no longer copies every drawing's record (MEMORY_AUDIT
   rows 3, 4 and 6 have the figures and what is left). **Open:** past 32 visible vector layers under To Cross, the search grids are rebuilt on every sample.
   **Restated (owner, Dec 9):** *"nothing in the program should have anything past an O(k) memory complexity scaling with
   anything in the app … the user can enter in a million strokes or layers or canvas size."*
   The [memory audit](docs/MEMORY_AUDIT.md) (`7a2b9e17`) tracks every consumer, its bounds and its
   spill paths. Rows 1–2 still need V4/V7 to bound the resident working picture and full-cel tools.
   Rows 3, 4 and 6 still need stroke pages, a resident drawing-record window and structural Undo deltas.
   Retain the saved format, ordinary Undo and exact Pencil channels, with no new wait on the pen. Each
   fix must test that the resident bytes stay flat as the input grows.
   **Row 5 shipped** (`7a07d2da`, `5bf3070f`): the newest five steps keep their elements in memory, older
   elements spill into shared pages, and the owner chose the silent budget cap for the step records
   (`d62d0141`; about 56,000 one-stroke steps on iPad 9). MEMORY_AUDIT row 5 has the figures.
11. **Liquify lags and 100% only smudges (owner, Nov 26, on `ee72796b`).** *"liquify needs to be real time. It seems to
    lag alot. Also when power is set to 100% (default) it should be powerful enough to completely grab the original
    point under the pen, not just drag it like a smudge."* Also: *"liquify needs a visual indicator of how big the brush
    is when a stroke is being made. same circle thing as the eraser."* Rulings in [LIQUIFY.md](docs/LIQUIFY.md) §1 (moves
    points only, never adds data; not on in-betweens; lasso edge is a wall; Q1 = A carried along the path; default power 100 %, lower power linear).
    Dec 5: on a vector layer the live picture is a pixel warp, crisp ink at lift — *"Fine as is"*. Owner, Dec 6: a
    raster stroke started while the lift computes is drawn at once and lands after it; Undo takes the stroke, then the
    Liquify. **Owner, Dec 7: allow both** — a vector-layer stroke or a second Liquify started while the lift computes is
    shown at once and lands after it. **Owner, Dec 7, on the lift's cost:** *"why does liquify latency scale with canvas
    size? those should have nothing to do with each other assuming its optimized."*
    **State:** L1–L7 merged (`52aa9f28`, `fa7cb638`; LIQUIFY §8.3–§8.4). **Open:** quiet-machine and iPad figures;
    LIQUIFY §10's three owner questions.
12. **Puppet warp — a Move mode (owner, Nov 26; Nov 27: *"make the queued puppet a move mode (like freeform or
    distort)"*).** A mode of the Move tool beside Freeform and Distort, acting on the selection (or the cel); not an
    Edit-menu icon. Raster and vector; pins: tap to drop, drag one and the shape bends around it, tap to remove, commit
    with a button, one undo step; no rotate handle; reuse ARAP and Liquify's warp, no second deformer. Spec
    [PUPPET_WARP.md](docs/PUPPET_WARP.md) (Q1–Q7 answered). Dec 5: switching Move mode mid-bend writes the bend as one undo
    step and keeps the piece selected (*"Write the bend, stay up"*); pins are hollow rings.
    **State:** P1–P5 merged (`fb3d79a8`). **Open (spec §10):** the playcheck's Puppet phase was taken out after one
    unexplained failure ("pin dragged the piece down"); the iPad 9 device bench; Undo during a raster set-down untested.

## Open reports and asks

- [ ] **Red or untriaged UI tests** — see the Queue's "Red UI tests" line. Noticed, unchanged: landscape effect bar
  overlaps part of the layer options' Delete row (TODO 170 ruling); upright, the Move bar covers an imported picture's
  lower handles unless the timeline is collapsed.

- [ ] **Audit fixes that never reproduced the owner's failure (owner, Dec 3).** He worries earlier agents "hallucinated a
  problem to fix" and left bloat. After the current queue: list every merged fix for an owner report whose record says
  not reproduced / INFERRED; show whether it reproduced and what it added; remove what fixed nothing (AGENTS.md "No fix
  without the failure"). First case: TODO 3a `65b23b99` (Recolour pick reads a band, +26 lines).
  **Reading half done Dec 23** (~/PaintWork/dec23-sprint/fix-audit.md, commits since Nov 1): no clean removal. Three need one test each
  before they go: the Mend Gaps support scan (342 lines, `fd84e347` and later), Recolour's band (40, `14b55787`), Fill over a stream
  (37, `ef5ec20e`).

- [ ] **Slowdowns reported on build d2adfd87 (owner, Dec 7 evening): *"everything is slow"*.** His recordings,
  pulled to `~/PaintWork/dec7-ipad-recs/` (34 `flight-*` saves in 35 min, every one triggered by the canvas not answering
  a hand). **An undone stroke stayed up 1.2 s** until the bake landed (`dec7-undo-evidence/rec.jsonl`).
  **Liquify updated about once every 2 s** (`dec7-liquify-evidence/`). Retest on the current build against
  the installed build and keep the pre-scheduler pairs that completed.
  **Dec 7 simulator sweep (Release, provisional; `~/PaintWork/dec7-tools-evidence/`):**
  - **Dec 7 baseline: Undo showed ~2 s late for every tool** (pen 2.20 s vs 0.29 s on 5e5bf15a). Two cases (undo worker, Dec 8,
    PERFORMANCE §44): (1) Undo while the stroke's held ink is still up — **shipped Dec 11** (`f87bb2c3`,
    `f4138d28`), Release 0.24–0.34 s vs main 5.8–9.4 s; (2) **Undo at rest remakes the live pair, ~2 s for every tool** (fix vs main, clean
    pair: pen 2.03/2.84, eraser 1.8/1.5–1.7, fill 0.34/0.90, Move 1.78/2.32, Liquify 2.03/2.06, other layer 1.75/1.63 s)
    — BUGS case 2, MEASURED. **Fixed, merged in batch 7 (0029bdc9)** (`LivePairRepair`, PERFORMANCE §44.1): at rest,
    every tool's Undo 0.26–0.73 s vs main 1.7–4.8 s, **except Move, 1.1–1.6 s** (main 2.0–9.1 s) — still over the 1.0 s
    bound, cause open (the canvas sits at rest ~1 s before the repaired pair shows); declined by the owner for now, known-red.
  - **Fill tap draws the active layer over the layers above it and drops the grade for ~30 s** — on both main and
    5e5bf15a. **Shipped Dec 11** (`8f2ad117`): a fill on the active layer no longer moves the live pair's cut
    (`liveHostsBesidesTheActive`), so the layer stays in the picture and no pair is minted beside the fill.
    Re-time Fill on the sweep's scene.
  - **Liquify cadence: the touch-down walk and late first picture fixes shipped Dec 11** (`8f7e2c54`,
    `934cea35`; LIQUIFY §8.5–§8.6). **Left: the iPad cadence A/B, Release:**
    `IPADTEST_ALLOW_UI=1 tools/ipad-test.sh -only-testing:PaintSoftwareUITests/LiquifyCadenceUITests` (prefix
    `TEST_RUNNER_PAINTAPP_BENCH=1` for the gate: first and p95 ≤ 100 ms a stroke; the class writes nothing to Photos);
    read `grep LIQUIFYCADENCE build/ipad-test/*.log`. Three sides, interleaved, two runs or more each: the fix; the fix
    with the fast path off (in `touchDownPicture`, `if source.poses.isEmpty, placement.ink == nil,` → `if false, …`);
    the base `tmp/dec7-liquify-base5e5` (worktree `~/PaintWork/PaintApp-dec7-liquify-base`, 5e5bf15a plus the seed and
    test; copy tools/ipad-test.sh in; not for merge). Then PERFORMANCE §45's iPad rows, and settle §8.5's open ~1 s gaps
    after a lift (suspected: the presenter queued behind a live pair's render, INFERRED). Evidence
    `~/PaintWork/dec7-liquify-evidence`. The recorded simulator ID was DFCC4EE4.
  - 5e5bf15a could not bake all 5 frames in 600 s (its log says why); pen, eraser, select, frames, scrub, pan, zoom were
    ≤ 2 s on main and at or under 5e5bf15a.

- [ ] **Intermittent whole-iPad failures during rapid edits.** Black screen and brief restart during draw → Undo → draw;
  a crash after repeated Fill (Nov 11); **rapid To Cross erasing on Test1 (4096²)** triggers it. Coincided with a running
  stream. Compare with and without a stream; check native stream-host rebuilds, Fill's full-size reference image
  (~95 MiB a pass with a stream in the reference) and preview-to-base handoff; preserve exact Fill pixels. Measure before
  naming a cause; possibly the 1,850 MiB backboardd finding. Settles with the next occurrence on a
  build with the crash catcher.

- [ ] **Nov 16 audit findings** ([docs/AUDIT-2026-11-16.md](docs/AUDIT-2026-11-16.md), 18 ranked; medium). Liquify's
  notice still says only "couldn't be prepared". **Open:** the canvas-size ceiling measures the app, not backboardd's
  1,850 MiB; three bitmaps per vector cel; unbounded static caches; commit/un-suppress invalidates `.everything`;
  `renderIsolated` on main. Add a gated 5000²×5-layer fixture for every budget consumer.
- [ ] **Architecture audit follow-through.** Owner, 2026-10-24: *"codebase cleanliness and good architecture as well as
  performance is a priority"*, *"Zombie code or bloat … should be dealt with. Dont be afraid to prune."* Remaining in
  docs/ARCHITECTURE_AUDIT.md: final-source checks (the full UI suite covers them) and the damaged-text cold recovery.

- [ ] **Retire the inline legacy migrations** (small; present Dec 3: `CompositorRole`'s retired `slot` tag,
  `LayerKind.decodeMigratingEffectLayers`, `migratingTransformModeValueLayers`): through the one-shot package repair,
  preserving Projects/Backups/Trash and order, then delete the decoder branches.
- [ ] **Compiler-warning triage** (Oct 29: 259 occurrences — no blanket `nonisolated(unsafe)`, no scheduling changes
  without tracing callers). A build's warning count settles how many remain.

- [ ] **macOS prompts for ChatGPT access to OneDrive / other app data** (cause unproved; no agent reports reading cloud
  paths). Keep scope to the repository, PaintWork and owned-simulator paths. Only the owner can say whether they recur.

**Owner working rulings that outlive any item:** an owner report lands here before any worker starts; a
blocked release must not stop other open work; root causes, not workarounds; old files are repaired once by
a throwaway script and the decoder knows only the current format. **One name for "make it plain drawings" (owner,
Dec 6):** Convert to Drawings everywhere (interpolate bar, keyframes, video, layer, and the 3D layer's later); "Bake"
stays for the frame cache — *"Bake can mean multiple things but I dont think theres a circumstance where they can be mixed
up"*.

## Waiting on the owner's check — nothing for us to do until he reports

- **(32) Zoom out after drawing on Test1.** Check the first picture after the new build
  reaches the iPad. The Dec 25 recording on e84295da shows one visible vector layer on
  frame 3 of a 5000² canvas, 3,768 strokes, then four strokes at 5.6 times fit and a pinch
  to fit and below. On installed source and 6c54abd2 the distant ink and paper first
  appeared in picture four on the live path. Fixed in 5f307b02 and covered by Playcheck.
  The simulator now shows them in picture one alongside all four new strokes. The newly
  exposed area is softer until the sharp picture lands and can wait if memory is refused.
  See ~/PaintWork/dec26-recordings and ~/PaintWork/dec26-livezoom/REPORT.md.

- **(20) Layer order on Test1.** After the new build reaches the iPad, check the original
  layer tap. Fixed the temporary reversal under Multiply and the white flash with HSV
  (`1e3aca14`). Pictures in `~/PaintWork/dec26-order/`. The old recording lacks the full
  stack for the persistent vector case. BUGS.md records what the tests ruled out.
- **(1) Play crash** — fixed (`adc8e327`), `tools/playcheck.sh` gates it. Check Play on Test1; say whether Test1 grows
  past five 5000² layers.
- **(3) Fill bleed and the V with Mend Gaps** — fixed (`a56856d3`).
- **(4) Open lasso acts as closed** (`OpenLassoUITests`): draw an open C, then Copy, To New Layer, Clear.
- **(5) S1 frame steps:** step and scrub a baked scene.
- **(8) Canvas freezes** (`71f4fd6e`): fast three-finger redos and palm-down pans in `Ships` and Test1. A `flight-…`
  with trigger `canvas` is the report to pull; none is the answer wanted.
- **November 16 iPad test (owner, Test1, 5000², 5 vector layers).** *A build this faulty must never reach
  the iPad; fix everything, audit the repo for spaghetti, keep going without stopping* — the audit looks for
  less-visible defects of the same kind. Shipped Nov 17: Undo lag, the
  circle-and-line Fill, rapid draw/Undo, orange bars on entering Test1. Owner also recalls Fill latency and a crash
  when rapidly filling several regions.
- **Auto-resigner** (*"Fix it well and fix it once"*; Nov 28: *"this is like the 4th time it failed because Xcode signed
  me out. Why does Xcode randomly keep signing me out, and fix it so this error never happens again if possible."*).
  Fixed (`4326bd61`, [docs/RESIGN.md](docs/RESIGN.md)): the account is checked every tick, a sign-out notified within
  5 min; renewed Nov 28, profile to Dec 6. Cause of the removal not proven. Open: that the Dec 6 expiry renewed
  unattended. Optionally untick "Lock after 60 minutes of inactivity".
- **Crash catcher** (`96ac7870`, `CrashCatcherUITests`): a real Jetsam or Xcode's Stop while drawing raises the reopen
  notice. `tools/pull-ipad-crashes.sh` only when he asks.
- **Show vector Liquify while the stroke is held** — installed; real-Pencil confirmation open.
- **One-tap Move in Test:** lasso visible vector ink and tap Move once; the box stays up; one Undo cancels the
  zero-nudge lift. Also verify older physical workflows on real scenes (clipboard menus, Mend All Fills, saving and
  recovery).
- **Move-exit gap** (lifted drawing stays visible until the finished picture shows; stream displacement after release or
  Set Down): `ToolsAndSelectionUITests.testMoveExitToBrushKeepsMovedInkVisibleUntilBaseRender` (and `…ToEraser…`),
  `StreamPlacementUITests.testOnTop…`/`testInPlaceStreamPixelsFollowTheMoveBoxWhileHeldReleasedAndAfterSetDown`. BUGS.md keeps one unproven On Top blank-frame lead.
- **(27) Windows streaming, stage 5** on the real link, with him at the laptop (section below).

---

## (27) Stream the computer's screen as a layer

Built through stage 4 ([STREAM.md](docs/STREAM.md)). **Remaining is stage 5 on the real link, with the owner
at the laptop.** The brief (2026-09-13), as it still constrains: stream the Windows screen as a layer live
(Blender rotoscoping); a Windows-side drop box for images/videos and, if possible, iPad export back; one layer
holding the stream object; options bar with Freeze and Bake Frame (Bake splits the cel and replaces the stream
with an image of that frame); *low latency, must not lag the main thread*; movable with Move; *many screens or
one specific app*; a streamer that could one day merge into a Windows build of the app; the computer may be
turned off and on mid-session; *"stream layers actively moving do not have to be rendered."*

- [ ] On the real link: the stream host's TCP accept can replace an active iPad, so probe only from the real desktop
      session with Kevin; avoid hosts that repeatedly prompt for firewall access; do not poll an unreachable host.
      Qualify bounded Windows discovery (DNS name limits) on the real host too.
- [ ] Owner streams Blender to the iPad and rotoscopes over it; source switch, window close, laptop lock
      and reboot behave as STREAM.md §4.5 / §2.8 say.
- [ ] End-to-end latency measured on the real link (a clock on the laptop screen beside the iPad); tune
      bitrate/GOP if needed; numbers into PERFORMANCE.md.
- [ ] The redraw tick's cost measured on the iPad (STREAM.md §8: the `ScreenStream` log line or the bar's
      `streamBar.tickSummary` marker).
- [ ] Owner-verified: Ctrl+V of a bitmap into the drop box (not exercisable over SSH).

---

## Deferred by the owner — written down, not work

- **(22) Select multiple cels at once.** Deprioritised 2026-09-07. The menu row exists, disabled.
- **(10) Linear light as a blend-mode option.** Deprioritised. (The Oklab strand, "(10a)", shipped.)
- **(37) Brush engine stage 12 — `.abr` / Procreate `.brushset` / Clip Studio `.sut` importers.**
  Owner, 2026-09-06: *"skip the importer for now."* Dropped; do not reopen. Owner-side: their tuning pass
  over the other nineteen presets and a real-Pencil tilt test. BRUSH.md §13 holds nine open questions.
- **View previous crash reports in the app**, like recordings. Owner: *"at some point if it is possible."* Wait until
  requested.

## Later — the long-term features

- [ ] **Audit for code specific to this iPad (very low priority, owner Nov 25).** Only as part of a Windows or
  Android version, if he ever decides on one. The standing rule (AGENTS.md) covers new and touched code.

The existing designs record the owner’s rulings. Unruled stages still need their own conversation.

- **(28) Audio.** **Owner, Dec 6 (scope):** *"basically like sound in video editing. we may be able to use the current
  timeline for it … try to replicate most standard video editing workflows. Maybe sound layers that only appear on the
  timeline"* — sound layers that live only on the timeline, clips handled the way a video editor does. Designed with
  (30) in [FILM_AND_SOUND.md](docs/FILM_AND_SOUND.md) (owner questions §8 answered Dec 6). **State:** F1–F5 merged (F4b
  `c59bb688`: sound rows, clip edits, volume and fades). F6 is on `tmp/dec7-f6` and needs rebase and
  iPad A/B. F7 and later are still open.
- **(30) Video editor.** **Owner, Dec 6 (scope):** assemble a finished film (cut and arrange scenes and clips, with
  sound, into one movie) and export as video with sound. Not chosen: video imported as a reference layer. **Owner, Dec 6,
  the shape of it:** *"right now we have a gallery and folders, instead the folders would represent stuff like scenes and
  episodes etc."* — episode → scene → shot, a document being a shot. *"often times a sound needs to be played in between
  shots so we would need to add support for that"* — sound that spans a cut, owned by the edit. *"An idea could be a
  more traditional video editor software screen, and then users can also edit sound in individual shots if they want"* —
  an edit screen with shots and sound on tracks, plus each shot's own sound layers. **State:** F5 (film model and
  package) merged with (28)'s F1–F4b.
- **(31) 3D model layers (owner, Dec 3).** Like Clip Studio Paint's, with several kinds. Two he named:
  - **A hand:** take a photo of your own hand and the model copies its pose.
  - **Posable human figures.**

  The gestures he has in mind:
  - With a 3D object selected by the Select tool, a one-finger swipe orbits the camera and a two-finger swipe pans.
  - Further behaviour, such as adjusting the rig, comes later.
  - In the menu that opens on a selected 3D object, Blender-style buttons:
    - snap the view back to the camera view;
    - snap the camera to the current view.

  **Owner, Dec 6:** the posable human figure comes first (a figure we build, no licensed models). Hand from a photo may
  use Apple's on-device hand-pose recognizer — *"that works. If we ever have an android or windows version we would need
  to code it in too, so make sure architecture is modular"*: the pose source sits behind an interface, nothing
  Apple-only in the 3D core. Q1/Q2 (Dec 6): *"just look at how clip studio paint does the 3d look"* — smooth body and
  Shaded by default, toon and outline as switches; a render goes to him to confirm. Design
  [FIGURE_3D.md](docs/FIGURE_3D.md) (Q3–Q13 answered, §13).
  **Owner, Dec 6, the engine:** the figure sits on a general 3D engine — *"all the 3d stuff is based on an engine …
  should not be specifically for that feature and should be moduler"*. Resources: *"the ipad is limited … if implemented
  naively would just add even more memory and compute time"* — the scheduler and memory manager govern it; the engine is
  live only while its layer is selected and edited, and on leaving it *"offloads itself leaving behind an image"*. Later:
  import from Blender, rigs on imported objects, plain reference; shadows, a rotatable sun, added lights. The design must
  leave room for all of these.
  **Owner, Dec 7 evening, on the iPad (build d2adfd87) — the 3D asks (A5).** Recording of the arm:
  `~/PaintWork/dec7-3d-asks/recording-20261207-202711-*.jsonl`; his reference picture for the gizmo:
  `~/PaintWork/dec7-3d-asks/gizmo-reference.png` (only the on-object handles, not its menu).
  - **Orbit like CAD, not a gimbal:** today one finger orbits as a gimbal about the z axis; he wants viewport-based
    rotation (the drag turns the view about the screen's axes). **Two fingers also roll the camera**, as they rotate the
    canvas in Move Canvas.
  - **Arm janky when moved backwards** (the recording) — a bug.
  - **UI:** the "Looking around, not the shot" banner takes too much space — drop it and **grey out Camera View** when
    already in the camera's view. **Drop the joint rotation sliders**; he wants a better UI for moving the nodes.
    **Tapping the screen must not exit** the 3D session — Done does that.
  - **Dolly zoom control** in place of the left sliders: hold it and move the finger up/down to change focal length and
    camera distance together (not a plain slider). Buttons below it: **infinite focal length** (orthographic) and
    **cardinal views** (front/back/left/right/top/bottom, as in Blender).
  - **Several 3D objects in one 3D layer.** So the 3D session hangs off the **Move tool** with two modes: **Move and
    Rotate** (default) — an on-object gizmo with axis arrows and rotation rings, as in his picture — and **Pose**. A
    **Mirror** button on the Move menu may help.
  - **Add menu (Dec 7):** *"instead of 3d figure (new layer) in the add menu, lets have a 3D layer in the add layer type,
    and those only show up in the add menu there."* — "3D Layer" joins the new-layer types (an empty 3D layer); the 3D
    objects (Figure, later Hand) show in the Add menu only while a 3D layer is active, and add into it.
  - **Show the camera:** a camera gizmo (a square-based pyramid, as in Blender) where the camera is, when looking
    around.
  **State:** A1–A4 shipped in `e84295da` (A4 animation `58567f73` and first-mint fix `626b9f5d`).
  [FIGURE_3D.md](docs/FIGURE_3D.md) §10 has the cold-start proofs and iPad posing, orbit and playback
  results. A5 is on `tmp/dec19-a5` with review findings and verification pending. A5 is the first stage
  with the Move workflow described above. Q1/Q2 pictures for the owner: `~/PaintWork/dec6-3d-evidence/`;
  E4's sheet: `~/PaintWork/dec6-e4-evidence/`; A1 pictures: `~/PaintWork/dec7-a1-evidence/`.
- **(32) Viewport rendering, for canvases up to 16k (owner, Dec 3; first raised Nov 29).** Render only what the viewport
  shows, so memory no longer grows with canvas size and canvases can reach about 16k. It must stay real time. His idea:
  - keep the whole render on disk;
  - pull only the part in the viewport into memory, as the view moves.

  Owner, Nov 29: *"does the layers full size pictures bit rise with canvas size? … if we render via viewport, the
  resolution would be fixed … is rendering only through viewport possible, without downside, and will decrease memory
  consumption?"* Design [VIEWPORT_RENDER.md](docs/VIEWPORT_RENDER.md) — owner answered Dec 6 (§6): big stills and idea
  boards to 16k, a big fill spreads in tile by tile. Replaces S6. The Dec 11 timed
  sweep passed for the shipped path. Recheck the timed sweep before shipping changes
  to the live path. The separate V6 cache work can proceed during that verification.
  **State:** V1 (the tile store) and V2 (`PictureSource`: every reader asks for a rect at a level; today's pictures
  answer whole, byte-identical) built; the one disk limit (`DiskLedger`) shared by bakes and the 3D pictures. V3 (tiled
  vector leaves, `Engine/VectorLeafTiles.swift`) shipped in `e84295da` (`0b97bac2`): a shown cel's picture
  is cut into 256² tiles on disk, one tile per revision; a let-go memo comes back from its tiles without a walk; a band of a shown cel reads its
  tiles. A cold cel's band is walked as before (tile by tile costs 4–5 walks, MEASURED). The memo, `reducedRender` and
  the three size keys moved to V4 (VIEWPORT_RENDER "V3 as built").
  V5 merged Dec 19 (`cf4fdf4d`) and shares 256² tiles between raster versions. A raster stroke’s Undo
  keeps just the cells it replaced.
  The paired sweeps found no repeatable slowdown or extra picture (PERFORMANCE §47.1). A full disk leaves
  existing art intact and stops new raster edits with an explanation. A working picture is still canvas-sized.
  **Next.** V0 simulator measurements are in PERFORMANCE §48 (`fba49cd7`); physical iPad and real-scene
  measurements remain. The first V4 milestone reads only the visible tiles from the existing file for
  a stopped, already baked drawing. Sharp zoom is on `tmp/dec19-sharpzoom` with review and picture checks
  pending. Require one complete sharp result with exact pixels, zero stale or blank edges and zero main-thread
  disk access. Cover panning, rotation, cancellation, edits and playback before
  integrating, with paired speed and picture checks. Retain the current size limit until the other
  canvas-wide costs are addressed. See VIEWPORT_RENDER §4.
  **Next independent step, Dec 26.** V6 builds on V1–3. On tmp/dec26-v6 start the
  frame cache work that lets a 16,383² board fit the screen without decoding even
  the entire half-size image. Generate smaller levels from tiles in bounded memory
  on the real cache path. Prove a small fit view and sharp corner reads at several
  screen and budget sizes. Require exact ragged edges, cancellation and refusal
  that keep the last good picture, no corrupt or stale files, no new parallel
  store. The V6 branch builds on 86c27257 and shares V4's reader. A new cache file
  version may use the existing tile directory. It must be rebuildable and must never
  convert a saved project. On 6b6c4391 all 197 focused Debug tests passed. The
  three 16,383² fixtures read 4, 16 and 64 tiles at fit on different screen sizes.
  Real vector input and exact filtered corners passed. This is
  the cache and compositor stage. Integrate with the real display, then verify
  the result and the budget through a gesture. Keep off the candidate until then.
  Start with a real vector still from the normal bake queue. Carry the actual view
  size to the queue, choose a level that suits it and read only the visible area
  for pinch and pan. Avoid full frame admission for the supported large stills.
  Verify cancellation, edits, a view size change, correct frame reuse and fallback
  before extending this to more layer types. Keep the public size limit until V9.
  2d9a5c78 applies the 80 MiB test budget before the queue sets its reserve.
  The first 16,383² house test passed on that budget, including fit, roof detail,
  pan, resize without rebuilding and an edit. The small camera comparison
  and stale-work cancellation passed. This drives the queue and the same
  transforms as the displayed drawing. At fit, roof, pan, door and resize it
  read 16, 24, 24, 16 and 4 tiles each time, one read and no second bake. At the
  edit it baked once more. Peak 80,766,528 charged bytes excludes live hosts and
  other memory. The old and new versions occupied 83,201,318 bytes together.
  Verify disk reuse and eviction under repeated edits. Eight failures caught an
  incorrect level. Restored camera and house passed, eight classes 201/201
  and LiveZoom 2/2 on the ordinary UI. See ~/PaintWork/dec26-v6/house.txt.
  Actual gestures in the 16K editor and the remaining faults are pending.
  Dec 28 next proof. On the large-canvas brush checkout trace
  the real editor path for a synthetic sparse vector still. Find
  every whole-board allocation or size check from opening through
  drawing at fit, lift, zoom, pan and Undo. Include the preview,
  file, gallery and streaming side paths actually reached.
  Prepare a bounded opt-in test only if safe, first at 5000²,
  then 8193², then 16,383². Require a real editor gesture and
  actual screen evidence. Keep the public cap and production
  policy intact. Use only private synthetic art. Stop before a
  canvas-sized request at any stage, prove the guard on a small
  case and name the limiting operation if there is no safe route.
  No large run or product edit before review. Keep a real iPad
  measurement separate from these simulator checks.
  Initial audit on the brush branch. Before actual host bounds
  arrive, a nonempty vector layer may request native pixels.
  The live pair and nonstreaming bake can also request full
  surfaces. The highest-priority work can exceed the admission
  budget. The allocation ledger records these after allocation.
  Do not trust it as a guard. Check real requests first on a
  small seeded board and an empty control, with and without
  pre-allocation interception. No large run until safe.
  ~/PaintWork/dec28-brushjoin/editor-16k-audit.md maps the
  requests. Prepare the first reversible diagnostic on the
  32e1102a editor with a seeded and blank 1024² still. Separate
  legitimate fit at native resolution from an unmeasured viewport.
  Verify normal and intentionally refused cases before any scale-up.
  Two-case reversible patch now pinned on 32e1102a. See the
  external audit for the guarded run. If no native request hits
  the guard, that is not proof that a large board is safe.
  Capture the alternative path and keep larger runs blocked.
  Next gap after 091745. First the two 1024² startup cases
  on 32e1102a. Then one 227d5dac old-presenter control if
  the observer and intentional interception both work. Allow
  a single serial slot for about 10–14 minutes. Stop on any
  unexpected failure. Preserve logs and remove the disposable
  old build and simulator. No pressure on the old presenter.
  No larger test, new product policy or effect on release.
  09:28 UTC. Observer valid. Both 1024² editor launches chose
  full size at viewport nil or zero. Two pair surfaces and a bake
  allocated before the viewport measured 2,048 × 1,580. Only the
  prepopulated drawing requested a native vector pass, granted
  4,194,304 bytes and allocated 4,194,304 bytes for LayerPicture.
  First visible white and blue matched. The strict control refused
  the pair and bake and did not reach the expected vector check.
  1/2 passed. Overlay removed, old comparison held. Preserve the
  earlier refusal. Run one separate seeded 1024² diagnostic which
  allows those safe small parents and refuses only native vector
  work before allocation. Prove denial with a positive check, not
  a timeout. Confirm the old visual comparison separately. Hold
  larger sizes. Plan a bounded startup path from the first actual
  layout for empty and drawn scenes, respecting existing behavior.
  The first ordinary bake can use the live vector renderer before
  falling back to a detached renderer. An all-attempt block can
  prevent the control itself. Separate the first refused walk,
  require no grant or allocation for it, then allow the ordinary
  1024² parent and worker requests to finish. Demand a completed
  bake and visible blue ink. This does not establish safety on
  a larger board. No app changes to make the probe pass.
  All three 1024² pictures reviewed. White, intact blue mark
  and blank pending on broad refusal. --startup-narrow is
  ready at 253ec491 patch digest on 32e1102a. Run alone
  after the four recording classes and after capacity recovers.
  Old presenter only after that check succeeds.
  095256 on 32e1102a passed 1/1. Before layout event 9 asked
  4,194,304 bytes. 10 showed zero grants, pictures and layers.
  11–12 refused before the peak. 16–21 later granted a safe
  small draw. The pair and bake finished before the first real
  layout at 31. The screenshot shows continuous blue ink.
  **Cold startup, experiment only.** Before implementation add
  a failing regression on blank and drawn 1024² documents. Use
  real first layout, first visible ink and the first edit with
  Undo. Detect any ordinary pair, bake or whole native pass
  before a positive current window and the current document.
  Capture event order without changing scheduling. Use existing
  guards and a deterministic independent check against captured
  traces. A red should identify the early work, not a timeout.
  Then on a separate experimental checkout admit cold work only
  after the real view bounds, camera, scale and document match.
  Resume the current reconcile on first layout without relying
  on a later SwiftUI call. Bind the current baker and viewport
  before starting work. Eligible covers must be classified
  before refreshing newly bound hosts. Avoid extra schedules,
  main-thread waits, stale document results and dropped touches.
  Retain actual first image, zoom, pan, Undo, reopen and render
  resolution behavior and the old export and background paths.
  Keep post-layout choices for ordinary documents. Show first vs
  baseline pictures and counts and exercise invalidations and
  mutations. No large editor check without broader hard bounds
  and no public limit, appearance or release candidate changes.
  Next available slot after 100425. Run 9a30184e red pair
  on the clean pinned checkout. Then the focused 15 on
  f67c3750 only if both failures are the intended ordering.
  Use the original branch again afterwards. Stop on a
  different first failure or a build issue. No broader pass
  until the focused evidence is reviewed.
  Blank now passed. Seeded and reopen reached native work
  after the first window but could not attribute its source.
  Trace the actual owner through the pair and bake. Preserve
  the strict check. Tie observation to the actual document
  and source, never assume identity just from event order.
  Reconfirm original two failures and complete both pictures,
  first edit, undo and the entire reopen check after correction.
  Confirmed. Next on the cold branch, mutate the new guards
  and complete the covering set. Then run the small allocation
  checks and the supported-size gallery comparison in order.
  No scope to change the public size limit yet.
  Dry tree comparison, bbe47785 and ee296af8 vs c1728b66
  and 32e1102a. No new conflicted path. Both auto-merge
  LivePairRepair despite changing it. Check actual source
  retention and shared room there before integrating. The
  brush branch additionally conflicts in MemoryBudget.
  Preserve the new grant ownership and tile accounting as
  well as old red proofs. No experiment in the candidate.
  Earlier startup check against ee296af8 follows.
  A read-only tree comparison found conflicts in FrameBaker,
  RasterLayerTexture and both corresponding test files.
  Compare the actual intent of fixes and the automatically
  combined CanvasView path. Identify duplicate or missing
  work and tests for Hide, brush origin, layer order and
  post-layout drawing. No edits to tested branches, no
  merging of experimental features into the release.
  Keep the cold branch separate. It depends on the previously
  unshipped viewport and export changes. Preserve both Hide
  protections, raster-origin and eviction tests, and make
  retiring a pending upper/lower layer safe before combining.
  Rehearse both actual startup and layer changes on the same
  later candidate. Do not rely on clean textual merges.
  **Half resolution after reopening, Dec 28.** In the additional
  comparison the blue edge crossed a sampling threshold three pixels earlier
  than before closing on c1728b66. Check the displayed level,
  selection, crop, camera and displayed vs saved revision.
  Compare the original opening path and the corrected one on
  the same saved project. Check early and final images before
  inferring a regression. Keep the full-size match and every
  prior assertion. No product change without a matched failure.
  Use the half-reopen-audit at ~/PaintWork/dec28-startup.
  9a30184e then c1728b66, isolated Debug overlays, six stages
  each, 1024² only. Both save and reopen their own project
  with independent identities. Verify matching camera, surface,
  geometry and brush before comparing across builds. Disclose
  any difference. No transfer, no inference of identical random
  outcomes and no larger drawing on this run.
  Dec 29 00:37 UTC, both 1/1 passed and six captures per build.
  See dec28-startup/half-reopen-new-20261229T003216/matched.txt.
  All six old vs new pairs exact on 715,000 RGB pixels each.
  Earliest and late captures within every stage exact too.
  Both builds changed the same 3,747 pixels, max delta 16,
  comparing 50% before closing to 50% reopened. Within each
  project the same stroke came back packed, start and end
  shifted by 0.05 and 0.04 in x and y. The camera and brush
  matched. No evidence of a new startup regression. Preserve
  as a separate save precision check, isolate packing before
  attributing the edge change. No save or drawing change.
  Dec 29 00:45 UTC, c1728b66 restored. 159/159 broader Debug
  checks under one lock, 149 logic plus ten UI, no skips.
  Seven class counts on this revision, test plan digest,
  logged command and result all match. Both lints passed.
  See ~/PaintWork/dec28-startup/broader-20261229T003934.xcresult
  and broader-20261229T003850Z. Private simulator gone. Next
  mutation tests and safety controls for 5000. No larger launch.
  Use tmp/dec28-startup from origin/main advanced to 4681c937.
  Same code and tests as 227d5dac without the experimental brush.
  Cold entry code matched the measured path. The captured
  blank and drawn 1024² opens both failed the new order check.
  Preserve 9a30184e for the real two-method failing control
  when the lane is free. Prepare the minimal change separately
  on top. Never count offline evidence as those two tests.
  Prove rotation, zero bounds, rapid document change, first
  valid layout, repeated layout and Undo on both sizes of view.
  Keep instrumentation opt-in and remove any duplicated setup.
  Review actual manager-session replacement even for the same
  saved project ID. Keep current frame and layer changes during
  deferred layout. Check for extra work on ordinary pan and
  resize, re-entry, and duplicated admission checks.
  **Repeated edits, Dec 27.** On the 48cab21a editor base, exercise
  several edits, reopen the cached picture and force eviction within a
  small test directory. Compare files actually left on disk with the
  accounting. Check that revisiting the drawing reads the right revision,
  that the last visible picture survives a refusal and the cache is
  rebuildable. Reuse the house and disk tests where possible. Keep all
  test writes in a disposable directory, bound peak usage, no user files,
  full-board images or public cap change. Prepare separately from the
  sparse brush so the same verification can cover both. Test-only
  ec6c8f79 on tmp/dec26-liveboard now also in tmp/dec26-scratch at
  057056a7. One 1023² fixture, three edits, real disk refusal and
  explicit eviction. Both 80 MiB house tests and this cache case
  passed on 057056a7. Four saved cache totals 98,281 / 208,225 /
  319,563 / 430,955 bytes, the last identical on reopen. After eviction
  exactly 111,392 bytes remained through a refused write, with the old
  drawing still usable. Rebuild 222,362 bytes, evict-all zero, revisit
  110,970. Automatic eviction during staging is separate. See
  8005f53e:NOTES.md for the five mutations.
  **V6 still image export, Dec 27.** VIEWPORT_RENDER §2.9 calls for
  full-sized PNG output from bounded tile reads. Check the actual
  export path on tmp/dec26-v6 and compare the current sparse branch.
  Start with a small odd-sized drawing and a tight test allowance.
  Verify the resulting file and all pixels against normal export,
  including transparency, partial tiles and content outside the
  displayed region. Confirm whether a full picture is requested.
  Do not attempt a full 16K bitmap or assume the encoder streams.
  Keep this independent of video, saved formats and the size picker.
  Export This Frame currently reads the full compressed level, asks
  for the entire decoded frame and builds a second straight RGBA
  image and encoded Data. f46c9ebb compares a real 1539×1537 PNG
  with a 4 MiB allowance. Same export path and identical test on
  tmp/dec26-liveboard at fe9f5faf. Isolate that one case after the
  dense brush checks. Then measure actual encoder memory with
  ~/PaintWork/dec26-v6/PNG_PATH.md. At c0873408 the real export
  failed under the 4 MiB allowance. One whole 9,461,772-byte request,
  refused, no overdraft and no additional tile reads. The ordinary
  control worked. The sequential ImageIO probe on macOS preserved
  all RGBA bytes at four sizes 515×513 to 3075×3073, one row at a
  time. Peak increase 1,261,688–1,343,608 bytes for 1–38 MB of raw
  pixels. This is not yet evidence on iOS.
  Implement and verify a bounded current-frame PNG export on this
  same experimental source, through real tile reads into a sequential
  provider and an atomic file result. Preserve dimensions, crop and
  colour, all original pixels and alpha, errors, cancellation and
  cleanup. Bound both allocation and repeated reads, compare bytes
  and actual memory in the simulator. Avoid another renderer and
  changes to movie size, saved format, unrelated output or public cap.
  e927dbb1 on tmp/dec26-liveboard connects one pinned file and
  revision to ImageIO using one admitted band plus a scanline.
  b7d9e7e5 and 9e2b901c add independent pixel, crop, failure,
  replacement and 1 MiB refusal controls. Check short-read and
  cancellation behavior across ImageIO callbacks, release of grants,
  atomic publication and equivalence to the earlier ordinary output.
  Check that late damage in a real compressed tile with an intact
  directory during Export This Frame rebuilds the right picture,
  keeps progress moving forward and releases admitted memory. Include
  the raw tile path, cancellation and destination failure. Verify
  replacement bytes survive a pinned read failure before changing
  recovery behavior. No new product bug inferred from inspection.
  The estimated 16,383-wide maximum is 34,688,731 bytes before
  encoder costs. Do not treat the estimate as a measured peak.
  On 9e2b901c the Debug simulator passed 6 of 7 cases. All pixels
  matched at 1539×1537 under 4 MiB, 16 tiles read once, one open,
  no whole-level request. Sampled footprint grew 3,227,648 bytes,
  admitted 3,183,472 bytes. Cropping, one pinned revision and a
  genuine 1 MiB refusal passed. Damage and cancellation left behind
  a hidden ImageIO temporary file, two failures in one test. Give
  each export its own private directory and remove it as a unit.
  Never remove unrelated files. Repeat the original test, include
  late damaged-tile recovery and verify the result remains atomic.
  Red on 22297db4, 65×521, damaged second compressed tile with
  intact directory. One rebake restored every pixel but the progress
  display went 0 → 50 → 0 → 50 → 100%. Keep recovery accurate and
  progress monotone. The raw corner tile and grants returned after
  read failure and cancellation passed. Hidden file repeated.
  On tmp/dec26-liveboard 227e615a isolates the encoder directory and
  keeps its progress through a rebake. Restored Debug 124/124,
  including the four affected classes and a cold ToolPanels export.
  Sampled memory growth again 3,227,648 bytes. Screenshots checked
  from red ink on frame 1, past the 12-frame cel to Export ready,
  Untitled-frame-11.png at 96×96. All five fault cases failed as
  expected, including double read, descriptor reopen, opaque red
  halved, retained grant and wrong refusal. After restoration to
  the exact 227e615a product, both export classes passed 57/57.
  Measured grant increase 3,183,472 bytes and sampled footprint
  increase 3,194,880. These are separate observations for this
  1539×1537 fixture. This is separate from the wider test below.
  The five fault checks were grouped. They are not independent
  mutation proof of every assertion. See 227d5dac:NOTES.md. Next
  verify an actual 16,383-pixel-wide export on a short canvas.
  Keep width fixed and vary height across multiple 512-line bands.
  Use an independently predictable, tile-authored image and verify
  every pixel including alpha and partial edges after measurement.
  No full-width-by-height working picture, giant decode, user data or
  full 16K square stress. Require one read per tile, bound the grant,
  log measured footprint separately and detect repeated scans. Use
  a focused opt-in if the cost would tax the automatic tier.
  ~/PaintWork/dec26-liveboard/wide on 227d5dac. Offline overlay,
  opt-in 16,383×1,153 and 16,383×2,049 from a tile writer, 34 MiB.
  At 1,025 rows the overdraft ceiling could still admit a full
  picture. Check 96 and 160 actual reads and independent straight
  RGBA verification a row at a time. After the renewal build ended,
  one focused slot opened at 21:50:54 UTC with a stop before the
  22:00 expected reset. Prefer first height fully verified if the
  second cannot safely finish. Restore all three original files and
  remove only the new simulator and build when done.
  Dec 27 21:56 UTC, 227d5dac. Debug 16,383×1,153 passed, exact
  selector count 1. The independent streaming check matched every
  straight RGBA byte, 18,889,599 pixels. 96 distinct tiles, three
  bands, 1,153 lines in order. One open. No full-level request,
  borrowing or refusal. Single 33,886,318-byte grant returned in
  full. Sampled runner footprint 45,254,984 → 80,038,216 bytes,
  growth 34,783,232 across 460 samples. See wide/wide1153.log
  and pixels1153.txt. All overlay files restored, build and simulator
  deleted. Second height measured at 22:07 UTC on the same source.
  16,383×2,049, Debug 1/1, all 33,568,767 pixels exact. One file
  open, 160 tiles and 2,049 rows in five bands, all read once in
  order. No full read, refusal or borrowing. The only grant was
  33,887,726 bytes, up 1,408 for a 77.7% increase in height. Zero
  outstanding. Sampled runner footprint 45,238,600 → 80,202,056,
  growth 34,963,456. These are two independent simulator runs on
  prepared tiles. No cold drawing, full square or device claim.
  Both restores exact. See ~/PaintWork/dec26-liveboard/wide/NOTES.md.
  **Next, Dec 28.** Now that row-wise encoding has been measured
  at 16,383 wide on two heights, check the full set of 32 bands
  without ever allocating or decoding a whole picture. Prepare
  an opt-in, reversible 16,383² still export on 227d5dac from
  already prepared bounded tiles, using the existing wide test.
  Check all edges, alpha and interior pixels with an independent
  row reader. Prove bounded source, disk, output and validation
  before launch, guard actual footprint and stop safely on excess.
  No dense brush stress, public limit change or user content.
  Report bytes, reads, grants, refusals and cleanup, and distinguish
  prepared export from a cold render or interactive 16K editing.
  ~/PaintWork/dec26-liveboard/square/NOTES.md has both opt-in
  selectors. Use the midpoint 16,383×8,193 first (544 reads). Only
  launch 16,383² (1,024 reads) after exact pixels and measured
  headroom. Same Debug build, fresh instances for each. Independent
  verifier accepted three tiny valid cases and rejected 12 corrupt
  ones. No whole decode. The system encoder's own allocations
  remain unmeasured at these heights.
  Dec 28 23:56 UTC, first native midpoint on 227d5dac. Built
  both, launched only testSquareStill8193. Host memory pressure
  stopped it after 71 RSS samples, 281,804,800 bytes highest,
  below its 512 MiB limit. Baseline footprint 40,667,416 bytes.
  No completed measurements of export, no verified PNG. Hold
  the full square. Source restored, build and private simulator
  removed. Keep square8193.watch.json, log and xcresult. Any
  new probe needs its own evidence and safe startup before
  measurement. Keep all the resource and correctness limits.
  Dec 29. The passive iPad 9 startup stayed normal on ten
  consecutive samples. The following real small test cleared
  its two warm samples. Permit one fresh midpoint attempt
  with the exact square runner, watchdog from launch through
  boot and test, original files untouched and a separate
  sibling evidence directory. Stop on any pressure warning
  or mismatch. No square without prior review of all pixels
  and measured headroom and another PM decision.
  The interrupted result has Data and Staging, no final
  Info.plist. Check for the incomplete bundle and preserve
  both prior hashes. New evidence in dec26-liveboard/
  square-20261229025217. Exact four source digests and
  original offline controls matched. Fresh build started.
  02:59 UTC. Same host memory warning on the 8,193-row
  case. Baseline footprint 40,356,168 bytes. 75 runner RSS
  readings up to 280,936,448 bytes, no completed seed or
  output. Same incomplete result structure, no pixels
  verified. Both old hashes matched, no remaining build
  or simulator, 227d5dac restored. Do not repeat this
  sequence. Review both runs before a new approach. Check
  the fresh simulator's headroom before the measurement
  and retain every in-run guard. Full square still blocked.
  **Live 16K opening, tmp/dec26-liveboard.** The new queue can start from a vector recipe. The normal
  editor may still request full pictures for the active layer and those above
  and below it before a frame is ready. Trace and bound that first display and
  the first stroke as the next V4 task. Keep large fixtures in the engine until
  the UI cannot request a full 16K bitmap on that path.
  With f34a648e brought over as 4217117d and 962edc3f, the 2048² test
  measured whole-picture requests under a 16 MiB background allowance.
  Lower, upper, active and fallback were refused. Short stroke scratch fit.
  Lifting it triggered another whole-picture request. The numbers establish
  the request sizes in this deliberately small budget, not a device failure.
  Use the existing window picture and presenter to bound sources for a
  plain ordered vector still. Keep masks, effects, raster and multi-frame
  cases on their current path. Do not expose 16K in the picker. Check
  empty, pending and refused pictures separately. Match actual display size
  and content across lower, active and upper layers before swapping a picture.
  Preserve the first stroke until its ink is present. Long diagonal preview
  scratch can grow to the board size, so it also needs a bound.
  d306b0b5 on 86d15e10 connects the live view to ordered reduced pictures for
  an ordinary one-frame, full-resolution vector drawing. This is unbuilt.
  Verify three real layers, cold admission, Undo, brush lift, bad timings,
  resize and partial edges. Normal-size UI controls do not prove large-view
  admission. The live image can be softer while waiting for the sharp bake.
  Initial four-case run at e02d1b74. The uneven window and ordinary brush
  and Undo cases passed. All three band comparisons differed. Isolate the
  reference, reduction and source pixels without relaxing equality. The long
  test expected an image before a brush stamp existed. Observe first actual
  ink and preserve coverage and retirement checks.
  Long stroke probe, tmp/dec26-scratch. Use a safe small board and the real
  brush preview to compare a short mark, a full-width line and a long diagonal.
  Measure peak, scratch and held ink through lift and cancel. Verify any
  reduction against the committed coloured strokes, including texture and
  partial alpha, without dropping offscreen geometry or adding another brush
  path. No 16K scratch allocation or public limit change.
  6f83db62 on tmp/dec26-liveboard adds StrokeLiftParityLogicTests /
  testLongVectorBrushSourceAndHeldInkMemory. Five 2048² measurements:
  short 74,736 live / 121,392 peak bytes. Horizontal 884,736 / 2,611,872.
  Diagonal 16,777,216 / 48,617,416. Textured diagonal 33,554,432 /
  49,474,532. Both diagonals held 16,777,216 through lift. Cancel held
  zero. All committed comparisons had zero differing pixels.
  Bound the measured diagonal using the existing stroke pipeline and
  native tile ownership, with an explicit red budget test before product
  changes. Keep tiny marks cheap. Require exact brush and texture pixels,
  opacity, overlap, retained ink and cancellation. Verify Undo and visible
  crossings in the ordinary editor. Reuse the same brush walk. No whole-
  board scratch, visibility-dependent geometry or public 16K selection.
  Probe on dcfdb183. bc7134cb failed eight diagonal memory checks, with
  the shorter marks, pixel parity and cancellation release all green. See
  ~/PaintWork/dec26-liveboard/sparse.json. Targets include diagonal peak below
  one 2048² surface and held under 4 MiB. For sparse diagonal coverage,
  compare actual window growth to touched cells. Promote only when cheaper,
  keep one ordered group through lift and cover every boundary. Dense
  scribbles and pressure still need their own bounds before public 16K.
  **Live and stored edge control.** b2781e18 restored all three band
  references and stored partial corners, but the 16K edit refused a 5 MiB
  background request in the larger run. Keep the 80 MiB limit, exact edges,
  and previous frame. A close-up kept 16 MiB after the reader had returned
  to fit. 48cab21a releases temporary baked-frame images after each real
  draw. Same house, same 80 MiB. The old door retires, the shown fit
  remains drawable after edit. Keep both tests on the next scratch run.
  ad66815c records 225 distinct passes and two opt-in skips in Debug. Six
  affected classes repeated after 48cab21a, 84 passed with one optional skip.
  The gesture and Undo UI predate the last camera lifetime change. The sparse
  preview branch on 48cab21a is now 2dac2902. Its code and tests match the
  d31c0683..9a093f41 patch. Measure source and display separately.
  **Real small viewport check, 32.** The ordinary 1080×810 landscape test
  does not necessarily enter the large still route. Check a second genuine
  small Apple display or supported window size on the simulator, serially.
  A public 5000² one-frame vector document may qualify on a smaller screen.
  Prove the active route and the actual layer overlap, new stroke, zoom and
  Undo. Preserve the normal iPad 9 check. No fake resource limits, device
  constants in product logic or bypass of the public size cap.
  a783ab0b on tmp/dec26-scratch adds this UI test without changing the
  app. Predicted iPhone SE 3 viewport qualifies and iPad 9 provides the
  ordinary comparison. Verify both on the sparse branch using one build.
  See ~/PaintWork/dec26-smallview/REPORT.md and 1fdf4660:NOTES.md.
  **Long-stroke Redo, Dec 27.** On 057056a7 the three ordinary iPad 9
  LiveZoom tests passed including overlap and Undo on the public 5000²
  board. Fit 2500², sharp 3072×2048, streamed false. In the separate
  long diagonal the held ink and Undo passed but the first sample
  after Redo missed the ink. Inspect the actual displayed picture,
  response sequence and control before attributing to product or test.
  Preserve the original gesture, colour, positions and timing. Verify
  full stroke, Undo and Redo. No looser assertion or larger timeout.
  Repeated in isolation. With 8 s deliberate render and bake delays
  all seven points were absent through +14.1169 s after Redo on
  b27ed673, then 7/7 at +14.5311 s. The exact earlier 48cab21a app
  and same UI gesture also stayed blank through +14.3371 s, then
  all seven appeared at +14.7821 s. An older fault under injected
  delay, not a sparse regression or a normal speed measurement.
  Keep the failed immediate check. Establish how long a real Redo
  leaves no ink, what shows the next picture and whether the original
  current build is affected before changing behavior. At 7745aaa2
  final UI passed 8/9 on the sparse brush. The toast confirmed Redo
  but 0/7 landmarks showed, then 7/7 after 14.8197 s under injected
  delays. See 7745aaa2:NOTES.md for the actual three pictures.
  Contrast this with StrokeUndoScene's four immediate pictures on
  5776d9d3. Check the two recorded paths and where the difference
  begins (gesture, held image, layer, bake, active target, timing).
  Identify whether the delayed guard describes work the current
  release actually promises to show. If needed prepare the smallest
  unchanged comparison. Keep both obligations visible until proved,
  no special timing path for tests or speculative app changes.
  ~/PaintWork/dec27-redocompare/REPORT.md compares both. The delayed
  test rapidly undoes to an empty layer. The seeded scene keeps two
  elements and uses a different presentation path. Confirm what
  actually releases the held picture with the existing inkHandoff
  recording around the same seven marks in ordinary and delayed runs.
  Test pair 81f16e80 on 11c76d81 (same app as combined 9856645b).
  At ordinary speed the first captured picture after Redo had all
  seven marks. The held picture retired on the committed revision
  2 before Undo. With the two deliberate 8 s delays it instead retired
  when the empty Undo revision 3 arrived. The toast showed Redo but
  no held stroke was reinstated and the first sample had 0/7. All
  returned with revision 4. See ~/PaintWork/dec27-focus. Keep the
  staged case red. Do not infer ordinary latency or change product
  timing from this. Check actual heavy work on a freshly emptied layer
  and an ordinary immediate Redo. Preserve the separate seeded path.
  183afa02 on tmp/dec27-redoscreen adds a test on 9856645b app
  code. Use Test1's 5K seed, hide HSV and add one new vector layer
  above the red band, check the seven marks and surrounding artwork.
  Verify retirement order in the recording after the pictures. A
  ready active image before Undo would leave the pending case
  open. See ca1b5fe9:NOTES.md. Next check at 11c76d81 uses the
  exact test-only UnlandedInkUITests.swift from 183afa02. Verified
  both products, app and project identical to 9856645b. Preserve
  all measured conditions and capture the flight after the pictures.
  Restore the exact test file on exit before applying the separate
  3D UI3 control and fault probes. Share compilation only, use the
  real artist gestures and compare the pictures with the trace.
  Keep both test-only changes separate from the clean candidate.
  First two busy attempts at 11c76d81 were cancelled by the
  temporary runner on an isolated memory warning. The first stopped
  during setup, the second after creating the fresh layer. Neither
  reached a measured Redo. Do not count them as passes or failures.
  The runner now records idle and pressure continuously, requires
  normal pressure to start and stops for critical pressure or a
  sustained warning. No change to gestures or app assertions.
  Dec 27, busy4 on 11c76d81 using the isolated 183afa02 test file
  passed 1/1. Undo cleared all seven marks and the first Redo picture
  showed 7/7 plus the original red band, blue post and grey drawings.
  The original held stroke survived Undo and Redo. Revision 2 was
  held at 22.83, Undo at 23.62, Redo at 24.26. Revision 4 retired
  it at 26.99. These are positions in the flight record in seconds.
  Memory warning, CPU 22–26% idle, no latency conclusion. In the
  failing injected case the empty revision 3 retired it first.
  Test that ordering separately on real work, retaining the original
  delayed and rapid paths. See ~/PaintWork/dec27-focus/next/busy4.
  The overHost retirement itself refutes a premise in 183afa02.
  Hiding HSV in the visible enclosing folder leaves its effect
  child present and retains the isolated layer route. Keep this
  valid result. To exercise the ordinary aroundHost route, remove
  that seeded HSV layer using the panel in a separate test fixture
  or place the fresh layer outside that isolated folder. Confirm
  the actual route and ordering. Keep the original active band,
  artwork, gestures and sample checks. No render logic change.
  Second 5000² ordinary case 1/1 on 11c76d81. Swiping to delete
  the seeded grade established aroundHost. Four vector layers and
  6,904 upper marks remained. All four screenshots correct, 7/7 on
  first Redo. The held revision 2 at 31.18 retired at 31.25 on the
  committed image, before Undo at 31.98 and Redo at 32.63. No wait
  for unfinished ink at Undo in this run. The same slider movement
  resulted in 65.737 vs 67.179 px widths. This is a correctness
  control only. See ~/PaintWork/dec27-focus/next/busyremoved.
  No ordinary loss established. Keep the pending-work red without
  weakening the original test or making a device timing claim.
  **Small screen, Dec 27.** A landscape iPhone SE 3 simulator could
  enter the size fields but automation could not tap Create Canvas.
  Portrait failed as well. Both fields read 5000, Height still has
  focus and Create sits behind the number pad. Tapping Presets did
  not close the pad. A normal drag along the exposed scroll margin
  left Create hidden in portrait too. db4b9435 test-only experiment
  reverted. Preserve the original landscape check (b27ed673). Compare
  with Dec 8 iPad first-tap report in BUGS.md. On tmp/dec27-picker
  establish an artist-accessible path to a custom 5000² drawing if
  one exists. Compare picker and harness differences on scratch,
  current main and the combined app. The picker and field behavior
  match on 057056a7, 62de2409 and c6d01f09. The number pad has no
  dismissal key. Full-height layout ignores it. Picking a preset
  dismisses it by replacing both dimensions. Preserve the independent
  real tap and the iPad behavior. On Dec 27 Kevin was asked to choose
  between an always reachable Create above the keyboard and a Done
  button to close the keyboard before Create. No decision yet. Check
  the actual size opened and the visible control in both orientations.
  2d0dcb6d on tmp/dec27-picker prepares a separate real 5000²
  creation check, including Settings after entry. Require a visible
  software keyboard on the phone. Verify the portrait title too,
  Cancel overlaps it in the captured view. Keep iPad 9 as the
  comparison. See 2aa59614:NOTES.md. No product change yet.
  Prepare both choices for a visual comparison on a disposable copy
  of 2aa59614. Keep changes local to the picker. Use real typing,
  the actual number pad, preserved dimensions and the resulting
  editor size. Preserve the existing iPad path. Keep the unmodified
  failure first and retain the failed controls. Use no shared editor
  changes, device-specific layouts, simulated keyboards or permanent
  switch between options. No shipping choice until Kevin sees both.
  ~/PaintWork/dec27-picker/views/NOTES.md has separate A-create
  and B-done patches. Applied and reversed on exported source
  against 2aa59614. No simulator result yet. A reserves docked
  keyboard space for Create. B adds Done beside Canvas Size during
  editing. Verify both orientations and the floating iPad keyboard.
  Dec 29. Use a disposable detached comparison at 2aa59614
  under ~/PaintWork. Confirm the original on SE 3 in both
  orientations before either independent view. No editor or
  release changes. Keep both prototypes out of the candidate.
  01:25 UTC, reproduced on both fresh SE 3 devices. Both
  Height and Width 5000. Create unreachable at y 306.5
  landscape and 598.5 portrait. All four screenshots show
  the number pad covering it even after the outside label
  tap. Portrait Cancel overlaps the title. See
  ~/PaintWork/dec27-picker/views/proof-base-20261229011530.
  No additional failures. Simulators deleted. Next compare
  A then B and keep all evidence separate.
  A opened the editor from the docked keyboard in landscape.
  Settings was above the screen at y −78. No size verdict.
  A system banner was present. The Presets label was clipped.
  Compare B and gallery entry. Confirm on the unchanged
  editor and both orientations before attributing the offset.
  Preserve the original images. If a banner covers the
  comparison, collect a fresh unobscured image on that
  unchanged build with no simulator preference changes.
  A portrait verified actual 5000² in Settings. Cancel and
  title still overlap. Check the cropped toolbar and timeline
  separately. A iPad 9 four passed including exact 5000²
  and the Presets tap, but no software pad was visible.
  A SE 3 landscape full class two of four passed. No banner
  this time, still no toolbar and Settings y −78. Cannot
  establish that the last 720 × 1280 preset is missing.
  Check a real scroll separately. Screenshots in
  dec27-picker/views/proof-A-20261229012640/phone-class.
  Reversed A and verified pristine 2aa59614. Compare B
  in those same four runs. No layout choice yet.
  Both iPad refusal checks used 6001 and the warning said
  6000. Corrected HANDOFF. The public picker limit depends
  on device memory. 6000 is the iPad 9 reference, per
  VIEWPORT_RENDER, CanvasGeometryLogicTests and PERFORMANCE.
  Identical limit declarations on e84295da, main, 2aa59614,
  bbe47785 and c1728b66. The 5000² editor tests have a
  separate ceiling. No change to limits or larger launch.
  B portrait verified 5000². B both orientations required
  Done, one scroll, then Create. Settings still at −78
  landscape, but scrolling exposed the 720 × 1280 preset.
  B iPad 9 all four passed, Done then Create, no scroll
  needed and again no software pad. B full phone class 2/4,
  both failures identical to A. The preset is clearly there
  after a real scroll. Capture a whole landscape refusal
  message on either chosen layout, with no clipped label.
  Both prototype patches reversed. Pristine 2aa59614 on
  both trees, disposable tree and 1.1 GiB build removed.
  Matched images shown to Kevin on Dec 29 UTC. See
  dec27-picker/views/proof-{A-20261229012640,B-20261229014058}
  under phone-class/images, A 824E03B0 and B 4D7F954F.
  Waiting for interaction choice. Phone toolbar needs an
  independent starting point. Keep both observations open.
  Independently check opening a real document from the gallery on
  the smaller display. Can the test iPad create, save and close a
  normal 5000² fixture that the phone can open through the app's
  existing project workflow? Require all the same visible ink, layer,
  zoom, Undo and route assertions and prove the starting state after
  reopening. No fabricated board, device overrides, access to artist
  data or change to keyboard behavior. Keep the original typed-size
  test and the public picker failure separate.
  See ~/PaintWork/dec26-smallview/reopen/NOTES.md for the four
  serial steps. Save the 5000² drawing on the test iPad and transfer
  only that app-authored package between dedicated, shut-down
  simulator containers through their file-sharing directories.
  Verify every file and the tree, tap it in the actual phone gallery,
  then use the original gesture checks. Reversible test-only change
  on fbcb403b and c0873408. No native run. This does not establish
  the Files interface, iCloud transport or custom size entry.
  Cold branch, Dec 28. Reuse the above project transfer check
  on c1728b66. Confirm compatibility and extend test-only
  observation of the current layout, cover and native requests
  through app-authored reopen. Check if the actual display
  qualifies and prove the route before trusting the result.
  Prepare only, after the two small tests are ready. No new
  UI or product change. No sim or transfer during a native run.
  Assess if after-layout full requests are bounded without
  relying on a new cap or invented device resources. Keep the
  larger editor sizes blocked until all unsafe paths are covered.
  Using the existing preallocation checks and reopen-5000-proof,
  prepare a reversible diagnostic on c1728b66 for the public-size
  editor proof only. Require current viewport, real frozen tile
  eligibility and classification before worker requests. Catch
  whole pair, bake and both native and reduced walks before a
  memory grant or I/O. Include detached fallback, whole read
  payloads, aligned output bounds, temporary and staging cost.
  Reuse unit and small tests to prove the guard can reject
  each unsafe request. No permanent instrumentation, new
  runtime policy, larger launches or customer data. Document
  all unchecked edges explicitly.
  Dec 29. Use the verified c1728b66 safety overlay in
  dec28-startup/reopen-5000-allocation-guard.md. First the
  nine small controls with a real native refusal and Undo.
  Only after green, use the four independent single faults
  on their exact small selectors and restore. No transfer
  or large editor launch in this group. Stop on any mismatch.
  First attempt 011335 verified 9 exact selectors. Temporary
  guard failed to compile on MemoryBudget.swift:99:68,
  nonoptional Character force unwrap. No simulator, controls
  or mutations ran. Reverse verified. Correct only the
  external diagnostic, update its hash and check all four
  mutations still apply and reverse. No product changes.
  **Scale the diagonal through the real brush, 32.** After the 2048²
  proof passes, measure a long diagonal at a 16,383² logical size with
  the same brush and existing budget accounting. Never allocate even a
  reference picture that size. Guard every request before allocating.
  If safe, compare small distant windows and a touched seam to independent
  local references, report live, peak, held and display costs, lift and
  release. Stop before an unsafe allocation. Keep this an engine check.
  520acbf4 on tmp/dec26-scratch adds the guarded 16,383² test under
  a 40 MiB aggregate and 1 MiB per source request. Three small reference
  windows cover the ends and the middle. Follow e1760b9b:NOTES.md in
  order. The first Debug build stopped before any tests. The sparse
  path in CanvasFilter.swift tried to read UIImage.cgImage across the
  UIKit boundary. 83e91afe routes all three reads through Patches.
  Dec 27 Debug compiled. Guard 1/3. Plain diagonal source peak fell
  from 48,617,416 to 3,080,192 bytes, paper from 49,474,532 to 6,094,848.
  Held source fell to 3,014,656. Display still adds 11,715,264 bytes and
  88 layers at native scale. See ~/PaintWork/dec26-scratch/guard-dec27-1619b.log.
  **First scale hold.** Native seam differences 4,532 channel bytes
  on plain and 3,356 on paper. Reduced levels differ too. Pressure
  refusal expected an error but no request was refused. Determine actual
  allocation and admission sequence. Check full reach of each touching
  dab and exact corner bytes without changing the brush or paper phase.
  d999f3b1 records the reach of full dabs where each storage cell is
  touched. It retains charged edges but only displays non-overlapping
  interiors. The old pressure fixture allowed spill. The revised test
  deliberately denies an actual request. Verify the original failure on
  the old branch with that same fixture, including stale ink before
  promotion. Keep the hard bounds, original seam comparison and
  cancellation. The initial memory counts did not include these new
  edges. Report updated totals including display copies before approval.
  On 057056a7 the three small controls passed. Exact seams at every
  checked level on paper and plain, exact lift, cancellation zero, real
  refusals. Live/peak/held source bytes 2,721,792/2,863,104/2,721,792
  plain, 5,443,584/5,584,896/2,721,792 paper. Display adds 5,857,632
  with 44 clip/content layers at full detail or 2,662,560 with 20 at
  level one. Source allocations rose 63→221 and 124→282. Measure that
  trade-off. The 16,383² engine diagonal passed on 057056a7. Three
  nonempty local references exact, source live/peak/held bytes
  22,906,880/23,048,192/22,906,880, 0 after cancel or retirement.
  Display adds 2,662,560 over a 512² window (20 clip/content layers)
  or 5,857,632 at fit (44). All source admissions within 1 MiB per
  request and 40 MiB total. These are separate brush and display
  charges, not total process memory. No full-size drawing allocated.
  Verify house, cache, original refusal, mutations and both displays.
  **Dense brush, Dec 27.** A diagonal only touches a narrow strip.
  Prepare on tmp/dec26-liveboard f0909521, identical app and tests to
  057056a7, reusing the existing worktree. Only move the new proof.
  45fc233d adds the 768² test (plain and paper, revisit, refusal and
  replay). On scratch at e772a366. See 17f92670:NOTES.md. A replayed model stroke
  does not establish the actual pen-up behavior under pressure.
  All four comparison phases exact on 768² using e772a366. Plain
  source 2,383,872 bytes, peak 2,767,872. Textured source 4,767,744,
  peak 5,151,744. Held 2,383,872 either way. Display 2,396,304 at full
  detail. Cancellation and refusal release to zero. One contiguous
  768² picture is 2,359,296 bytes. A densely covered drawing still
  scales with area. Never run a full 16K dense probe. The initial
  serialization assertion found 512 becoming 511.99999999999994 but
  no fitted picture change. 0381a229 requires the position within
  one floating-point step and every rendered byte unchanged. Passed,
  including the refused suffix replay, 36 cells covered. No file change.
  Plain allocations across diagonal, crossing and two revisits were
  73/289/57/62, paper 97/351/114/124. Display replacements per phase
  15/62/62/66 full detail, 9/42/40/43 level one. Keep that baseline.
  On tmp/dec26-liveboard 9d3e28ea (=fb19f750 code and tests) check
  how much of a dense stroke can remain in memory when
  residency spills cold cells on an ordinary small drawing. Include the
  current on-screen preview and pressure through pen-up, later edit and
  Undo, confirm all points persist on the real path. fd138c86 adds
  a 768² isolated eviction/revisit control. Compare disk writes with
  actual bytes released while a published picture is held. See
  22968b80:NOTES.md. This stops before real pen-up. The shared editor
  has no public way to force that refusal yet. Count disk reads
  and writes per revisit. On 369f12e3 five controls passed but the
  added pressure case failed. First eviction pass wrote 36 cells and
  released zero source bytes while the shown preview held 2,383,872.
  Reading 36 back on the next pass changed 436,064 channel bytes
  against the unsplit reference. Shown levels 0/1 differed by 439,619
  and 110,152. Repeating eviction wrote 3, read 3 and differed in
  436,452. This blocks integration. See ~/PaintWork/dec26-scratch/
  final-guards-dec27-1813.log. On tmp/dec26-liveboard at the same
  tested sources (4d14e847), isolate first divergence through the real storage
  and publication path. Verify input and reference parity before any
  change. Keep all pixels and accounting exact, test with/without a
  held preview, repeat evictions and protect the whole model stroke.
  No speculation about missing art on customer devices.
  **Dense preview ownership, Dec 27.** 36 writes released zero
  bytes with the probe holding a preview. Distinguish that intentional
  retention from what the actual editor must pin at fit and after
  panning. On tmp/dec26-scratch use the real preview consumer and
  existing accounting where possible to identify the minimum required
  source lifetime and how much can be freed without losing the last
  good picture. Include zoom change, retirement after lift and cancel.
  No product or memory policy change before a verified failure.
  Code inspection on the experimental branch shows that live and
  lifted views retain all native cells via the complete preview. The
  image views alone appear to require only copied display tiles.
  37db78b3 uses CanvasInk and UnlandedInk through fit, zoom, pan, lift,
  retirement and cancellation. A mirrored reference stands in for
  the private live host. Measure actual view-only release and retained
  pixels before changing ownership. See a226cbe7:NOTES.md.
  e7741816 adds the identical test to tmp/dec26-liveboard with the
  spill correction, preserving the original sparse source exactly.
  Check the dense revisit, then the retained picture, in one slot.
  Before trying to release pinned cells, establish what the current
  immutable preview needs for a later pan, zoom and in-flight drawing.
  Identify a bounded, exact read path using existing tile storage.
  No main-thread disk reads or lost last good picture. Define a small
  test capable of catching stale pixels after an edit and recovering
  exact pixels after eviction. No ownership change before proof.
  See deea0314:NOTES.md, ~/PaintWork/dec26-scratch/COLD.md and
  cold.patch. Unrun 64² two-version control. The lift script checks
  every test file, so do the lift experiment first in that tree.
  For the earlier run on tmp/dec26-liveboard fe9f5faf port just the
  extra test beside the local origin case. The two insertions share
  a line. c4313083 adds all 68 lines exactly beside the existing
  case. At c0873408 the old subtraction failed both controls with
  436,064 wrong channel bytes on the return and 436,452 going forward.
  Restored exact app passed 9/9 with 36 reads per pass, 36 writes
  per spill and zero differences. The 64² cold case recovered both
  versions, two writes and four reads, no charge after final release.
  Dense fit, zoom, pan and lift kept 2,383,872 native bytes. Display
  alone held zero. Do not discard the full source until a subsequent
  view can recover it exactly without blocking touch. The bounded
  diagonal, 80 MiB house and cache cases passed. See 334b93e3:NOTES.md.
  Next prepare a small plain-ink held preview check on these exact
  sources. During the wait after lift, the last good visible picture
  must survive eviction and the next distant pan and zoom must give
  exact ink, translucent joins and edges. Require real storage reads,
  count actual source and display bytes, keep I/O off the touch path
  and require retirement to free the source. Reuse the existing
  consumer and immutable storage controls. A late earlier revision
  must never replace a current picture. No separate renderer or
  policy change before this check. Keep the lift experiment intact.
  ~/PaintWork/dec26-scratch/held/held.patch checked byte-exactly
  both ways on c0873408. Same consumer blob on fbcb403b. Applied
  to tmp/dec26-liveboard as eea5e079 after PNG verification.
  The lift experiment stays separate. The current
  consumer draws synchronously. Counter deltas cannot establish which
  thread performed a read or what a late job would publish.
  22dfcf26 fixed test-only CALayer bridging. The new proof failed
  six assertions. Both controls passed. With scratch retained the
  36 writes cost 251,308 bytes on disk. Releasing scratch removed
  the files and pinned 2,383,872 source bytes remained through pan
  and fit, zero reads. Display backing near, far and fit 2,130,048 /
  2,396,304 / 1,065,024 bytes. All visible pixels exact. Retirement
  released the source. See 227d5dac:NOTES.md, pngheld2. Keep this
  failing case separate from the verified 227e615a exporter. Prove
  real lift, then background recovery before dropping providers.
  Dec 28 preparation. Trace what owns those 36 native tiles from
  lift until replacement. Find the smallest test on the existing
  display path to distinguish recovery away from touch, stale work
  and data loss when the last scratch is released. Check the order
  of background reads, publication, replacement, retry and final
  retirement using actual files and the existing scheduler. Keep the
  first complete picture visible. Source-only preparation may run
  alongside combined checks. No product edits before the lift proof.
  ~/PaintWork/dec28-brush-recovery/NOTES.md traces the retained
  native image providers and last version removal. The held group
  outlives its scratch and can also be held by a stream. An initial
  pressure-after-lift test and a separate real file observer apply
  and reverse exactly on 227d5dac. Dec 28 03:03 UTC, after
  reversing the independent gesture probe, both controls passed.
  Original six failures reproduced and the after-lift case failed
  five checks. No spill candidates left once scratch dies. Still
  2,383,872 source bytes held and the full working request failed.
  No disk copies, reads or writes in that case. Existing picture
  remained exact, retirement released the source. Original case
  wrote 36 files off main and removed 36 on main. Two-version
  control did two writes, four reads and two removals off main.
  Dense control made 72 writes and removals synchronously on main.
  These are fixture traces, no scheduler job. Both overlays
  reversed, private simulator and build removed. See
  ~/PaintWork/dec27-liftcontrol/NOTES.md. Investigate retained
  versions and scheduler recovery separately from missing ink.
  Dec 28, separate tmp/dec28-held at the tested base, 4681c937,
  for the same pressure cases. Use the real files and scheduler.
  Start with the unchanged two failing cases and two controls.
  Make held plain ink retain a recoverable version without pinning
  its source forever. Keep the previous complete picture visible
  as the viewport changes. No touch-path reads, writes or deleting
  the last file. Check request identity including coverage, level,
  placement, revision and retirement before replacing the displayed
  group. Cover late pan after fit, cancellation, admission refusal
  then retry and release after readers drain. No new storage system,
  borrowed memory or full sheet. Test with both temporary traces
  removed. Keep the disappearing stroke change separate and the
  release branch untouched. See ~/PaintWork/dec28-brush-recovery.
  d3840888 adds the exact second failing test without a file
  observer. Retain immutable paper and plain versions and live
  stream identity. Check bounds and accounting for any fit image
  and prove no stale display or cleanup on the main thread.
  db9a7baf on tmp/dec28-held retains exact immutable tile versions,
  handles supersession and admission refusal, reuses the actual
  fit picture and defers file removal with accounting. Includes a
  5000² pan, zoom and Undo check. Source only. Verify fractional
  seams, failure and retry, same-cell replacement and streams.
  The two branches differ in the same stroke, view and test code.
  Before sharing the native pass, prepare an isolated combined
  checkout tmp/dec28-brushjoin. Retain both originals. Reconcile
  all tests and preserve the real trigger for each. Check that
  incomplete live ink cannot hide the authoritative drawing and
  that full held ink remains correct under pressure. Include the
  late response, cancel and Undo cases. Run both sets of controls
  and keep mutation attribution separate. No release branch change.
  tmp/dec28-brushjoin df52ee12 (app/tests aa49a637) retains
  35a71b47 plus e88d6720. Three conflicts resolved, 17 unaffected
  files match their respective branches, six shared files checked.
  Adds textured partial refusal through recovery, held cover,
  cold read and release. 21 selected cases and two UI lint checks
  accounted for statically. First build passed, 21 tests launched
  04:15 UTC. See ~/PaintWork/dec28-brushjoin/focused-20261228T040941.
  Only 20 executed. 18 passed, two failed, zero skips. Original
  pressure and both controls passed. One-time refusal kept both
  ends, repeated denial kept the prefix through lift. Held source
  2,383,872→0 bytes for 36 writes. Pan 16 reads, fit 36 more.
  Original retirement released everything. UI stopped before the
  first stroke on the exposed-canvas precondition. Returning to
  a previously shown close view in the fit-reuse control did not
  read from disk and still held 36 tiles on its first retirement
  check. Determine who still owns those. Retain all assertions,
  use an actually cold target and verify genuine file removal.
  The missing oversized-file check used ActualTileFile rather
  than ActualFile in the invocation. Generate selectors from
  the already verified plan and reject any mismatch of planned,
  launched and reported IDs. Verify all 21 again after triage.
  9c90cc96, test only. Use the measured exposed paper, preserving
  every real ink check. Keep the sharp view for a reuse check
  and use a disjoint cold viewport to require actual reads. Probe
  post-release ownership with a weak reference and the UI's
  normal autorelease boundary. Keep all retirement assertions.
  ~/PaintWork/dec28-brushjoin/focused-plan.py generates 21
  selectors, checks the xcodebuild invocation and checks observed
  results. Rejected the actual first typo and missing result plus
  deliberate bad, absent and duplicated selectors. Retest all 21
  after the four CuttingModes checks release the native slot.
  043017 on 9c90cc96 confirmed all 21 launch arguments and
  observed IDs. 20 passed, one UI red. Real exposed stroke
  reached lift and its pixels passed. The after-scratch pressure
  trace did not arrive in 15 seconds. Find where the real host
  stopped. Keep the limit. Exact fit and uncached far passed,
  weak source and disk released. Oversized file passed.
  The failing UI check deliberately holds a high-priority
  vector render for 30 seconds. The lower-priority window
  request may park for that entire time. Preserve its 15-second
  assertion and reproduce with simulator-only logging before
  changing the fixture. Record first, changed and final raw
  labels, actual ownership, revisions, checkpoint and whether
  the job waits for higher-priority work. Do not change timing,
  priorities or the release app. Verify the correct visible
  drawing during any wait. Record what is held up separately
  from the root of the previously pinned 36 source tiles.
  First trace compile stopped before tests. The UI target
  compiles CanvasInk without the app-only probe. Keep trace
  wiring in the app host via a simulator-only callback. Reverse
  both versions exactly. Unchanged 15s/30s checks and timings.
  The corrected diagnostic reproduced the same timeout. Complete
  held revision 2, 49 cells, scratch gone, source present and no
  retirement. One request stayed at the first checkpoint behind
  a higher-priority answer with no active touch. That answer took
  30,041 ms under a deliberate 30s delay. No pressure attempted.
  Both temporary traces reversed and 9c90cc96 clean. Check whether
  delaying the bake alone is enough to keep a real held picture
  after release. Otherwise hold a finished base before display
  in the test only. Preserve the 15s assertion, real files, held
  lifetime, pixel, pan, zoom, pressure and Undo checks and the
  real scheduler. No product or priority change.
  b69cfdd5, test change 43bbf80a, removes the artificial vector
  worker sleep in that one test. The 30s bake and 15s assertion
  remain. Require the same held owner and complete revision with
  no scratch and no premature retirement through both reads and
  before Undo. Require release on Undo. While the combined
  boot check is prepared, use the short slot to run this case
  alone. Do not add another delay if the real handoff works.
  051352 on b69cfdd5 passed the build then failed 1/1. Revision
  2 handed off complete. The layer picture was ready before
  pressure. The real held source and scratch had both gone away.
  No stuck memory in that run, and no pressure proof. Both screen
  checks reached lift. A delayed bake alone cannot hold the
  earlier view. Use a test-only pause at the complete picture
  handoff, outside any running scheduler job. Bind to the actual
  layer, owner, revision and cancellation, and prove that new
  edits, Undo or retirement cannot install a stale result.
  Keep the measured controls and no increased time limits.
  32e1102a on tmp/dec28-brushjoin. ccdff765 holds the completed
  result in this Debug simulator case, whether callback or cached
  memo. Only the matching live canvas, layer, cel, document and
  held version qualify. Expiry checks again before a normal
  refresh. No worker sleep. While Settings is corrected, verify
  the single method first, then all 21 only if it reached the
  exact held stage and passed. Separate the small-board overlay.
  083906 build passed and actual pressure succeeded on revision
  2 with 49 held tiles, scratch gone and both already completed
  base installs deferred. Source 1,747,968→0, 49 writes, 78,224
  bytes on disk. First zoom sample grey 134 failed RGB <100.
  Pan, subsequent reads and Undo not reached. Compare the real
  ink and projection, nearby profiles and whether the target was
  ready. Preserve the threshold. Use matched pressure and normal
  pictures at the same pose if needed. No inferred visual fix.
  The exact physical pixel at (1765,334) was 134. Right neighbor
  23 and darkest nearby 3. All 770 zoom columns and 1,150 fit
  columns had dark ink. No established seam or missing column.
  Compare on a temporary two-arm diagnostic, matching gesture,
  actual pose and displayed level. Force pressure in just one.
  Trace displayed cover, previous detail, landing, coverage and
  real source for each sample, continue past a mismatch to see
  pan and Undo. Preserve the original strict single-pixel check
  and all other assertions. No softer or altered production image.
  32e1102a reversible held-ab-diagnostic.patch prepared. See
  ~/PaintWork/dec28-brushjoin/replay-20261228T043017.md and
  focused-plan.py --held-ab. Run the two cold launches, verify
  actual exposure and matched pose before comparing first zoom,
  accepted detail and Undo. Reverse exactly, no release change.
  The two matched methods ran from 09:07 UTC. Both failed at
  only the same two first-zoom samples, 134 and 119. Pressure
  released 1,747,968 source bytes, wrote 49 tiles and 78,224
  bytes, read 24 on detail and 48 more after pan. Resident
  retained the source with no disk access. Exact zoom and pan,
  first pan, Undo and retirement all passed. Source, disk and
  tile charges zero after release. 32e1102a clean, no overlay.
  Determine if this is equally different from the older display.
  Keep both failures visible. Do not treat equality between two
  new-code variants as evidence that they match the old picture.
  Full 2160×1620 captures in both arms matched exactly on lift,
  first and settled zoom, first and settled pan and after retirement.
  The temporary zoom differs from settled in 5,202 pixels, with
  blocky edges, 134/119 becoming 15/10. All 770 columns had ink.
  Prepare a disposable old resident baseline on 227d5dac, matching
  the completed-result hold, pose, level and gestures. Compare
  real first and settled pixels. Keep every threshold and retain
  both images. If new, look for a bounded sharp transition. Show
  Kevin the A/B before accepting any loss of quality.
  Old presenter ready at ~/PaintWork/dec28-brushjoin/
  legacy-held-baseline.patch on 227d5dac (53f3a96b digest).
  Use focused-plan.py --legacy, one method, 64 MiB. Verify
  no I/O, actual presenter stage and release, same pose, both
  edge probes and the other real gestures, then reverse.
  095656 legacy 1/1. First zoom was already level zero at
  15/10 on 227d5dac. Same transform, same coverage on the
  new code, 134/119 at first, 15/10 settled. Old pan and
  Undo passed. New transient loss confirmed independently
  of source eviction. Retain that failure, no softer threshold.
  Compare the aligned captures with Kevin before accepting
  any trade-off. Seek a sharp bounded route, no blocking I/O,
  precomputed full surface or change to the release candidate.
  Clean reversal, disposable 1.1 GiB build removed.
  Matched exposed pictures. First zoom changed 5,202 pixels,
  first pan 1,142. Lift, settled zoom, settled pan and final
  retirement matched exactly. Both pressure and resident
  behaved the same. Kevin shown old, temporary and settled
  real pixels from legacy-20261228T095656-comparison.
  Retain the original sharpness checks for both transitions.
  Dec 6 Q2 in docs/VIEWPORT_RENDER.md allows a slightly soft
  picture immediately while genuinely unavailable detail loads.
  Q3 covers invisible differences at distant zoom. Preserve
  detail already available on the 5000² drawing. Its physical
  viewport was 2048×1580. Keep these measurements separate
  from the smaller moving-stroke refusal and other sizes. Do
  not generalize a fixture threshold into a requirement to
  wait, block touch or retain the whole drawing.
  Compare a bounded way to reuse sharp visible pixels before
  evicting the source. Price all presentation memory and choose
  by device and view, preserving both strict tests, first pan
  and exact complete replacement. Check the no-room and cold
  case separately, including timing, transient jagged edges
  and the installed look. No uncharged copy, main-thread I/O,
  new global allowance, test change or product change yet.
  Evaluate the Dec 28 held-sharpness-design on recorded
  source keys before adoption. Count the actual occupied
  level-zero and fit display tiles including aprons. Cap the
  extra display across all held groups by one physical window
  and existing grants. Compare actual persistent and temporary
  use to the old path. A ceiling alone does not justify new
  work at lift. Reuse existing sharp display if possible.
  Keep both independent acceptance checks. Cached pixels
  should not cause redundant reads. A genuine cold window
  must read real evicted data and keep every already sharp
  overlapping pixel. Keep original strict first and settled
  pixel comparisons. Prefer an exact, sparse, charged display
  with no copied native providers or synchronous work.
  Test the original sparse fixture unchanged before any split.
  Recover keys from evidence or prepare a removable diagnostic
  and the independent accounting and negative controls. No
  change to the original test or app before review.
  The held-sharpness-design.md patch checksum has 62 digits.
  The pinned two-test list matches exactly. Verify both sides
  of all five changes on exact 32e1102a and the saved patch
  against a clean Git reconstruction before creating a fresh
  checksum receipt. Require exact reversal. Stop on mismatch.
  Reconstructed the complete diff byte-for-byte and reversed
  to the same tree using a private Git index. All ten blob
  IDs matched the five pairs in the patch. Use exact hashes
  and blob list in dec28-brushjoin/held-sharp-receipt.QEpVuu
  for the two opt-in measurements. Original checkout clean.
  Dec 29 00:22 UTC, 32e1102a. Exact Debug pair completed.
  2048×1024 passed, 13 native tiles already present. 5000²
  failed the same two zoom-first checks. 15 fit tiles, 84
  builds, 49 source reads and 23,927,364 raw bytes allocated.
  Full sharp estimate 37 tiles, 121 builds, 49 reads and
  33,465,100 raw bytes allocated. Conservative retained
  19,702,944 bytes inside prior 38,340,864 allowance. Later
  measured 37 tiles with 119 builds and 48 reads. Do not
  conflate later reuse with an eager build. Compare avoiding
  work and reusing exact pixels before any new lift work.
  14 offline controls and exact checks of real output passed
  using StandardOutputAndStandardError-Starg.PaintSoftware.txt
  from the xcresult diagnostics, not the xcodebuild log. See
  held-sharp-20261229T001430.xcresult and check-paint.txt.
  Delete only disposable exports after verification. 499 MiB
  of duplicate exports removed. Simulator and patch gone.
  A possible race between single-tile retirement and removeAll
  could double subtract disk bytes. Before changing anything, prove
  whether this order can occur under real ownership and existing
  locks. If reachable, prepare an independent deterministic test
  forcing that ordering. Keep the current 21 cases intact. No
  speculative product or policy changes.
  Actual RasterResidency owns a private store. No production
  raster owner calls removeAll during retirement. The proposed
  interleaving is unreachable. Keep the same-key replacement and
  shutdown controls. See ~/PaintWork/dec28-brushjoin/
  retire-clear-audit.md. No additional test or product edit.
  **Actual Pencil lift after a refusal, Dec 27.** On the test branch
  tmp/dec26-scratch, find a bounded way to trigger and observe a
  genuine allocation refusal partway through a real editor stroke.
  Confirm the first part, end of the stroke, refresh, next edit and
  two Undos. Keep evidence of a successful control. Do not create
  pressure across the device, substitute a replay, change memory
  policy or add a shipping switch. Prepare a test only if feasible.
  See 32c1ec33:NOTES.md and ~/PaintWork/dec27-liftcontrol/lift.py.
  The removable Debug simulator experiment verifies the actual refusal
  on the moving sample, then checks seven marks through lift and a
  refresh. It uses simulated touch on the shared Pencil path. Patch
  context checked only, no run yet. Remove after use.
  The display consumer test also on scratch needed the compiler
  correction c0873408 on liveboard. Keep it identical and update
  the removable lift experiment's exact guards. Also allow an
  independently pinned copy for the corrected liveboard source only
  after all file comparisons pass. No weakening of identity checks.
  Do not modify the active liveboard tree.
  f61c5665 on scratch matches c0873408's test fix exactly. See
  5369afd8:NOTES.md. Both simulator overlays are guarded and checked
  against clean file snapshots only. No real lift run yet.
  Use the corrected liveboard after bounded export and the held
  test. Pin the new target separately to 22dfcf26 without weakening
  the original source checks. The only changes since c0873408 are
  in PNG export and the new held-ink test. Verify all exact source
  and test differences before allowing the temporary patch. Keep
  the primary user path, original control and both Undos unchanged.
  The explicit --liveboard-22dfcf26 pin now matches the app and
  tests on 227d5dac. The original two pins still work. All three
  variants produce the same 226-line overlay. Each applied and
  reversed exactly in isolation with 1,247 untouched files. See
  ~/PaintWork/dec27-liftcontrol/NOTES.md. Dec 28, use the next
  short native slot while the combined simulator setup is being
  corrected. Remove and verify the temporary gesture overlay
  before adding any after-lift test. No product edits.
  Dec 28 02:53 UTC, 227d5dac. The ordinary gesture completed all
  stages. The refusal arm's first sampled point was white. The UI
  run stopped before collecting its trace. Keep the original red.
  Add an isolated diagnostic that reads the trace before the first
  check and continues to collect screenshots after a mismatch.
  Keep every check, the original gesture and timing. Establish the
  actual refusal, first and settled marks, later edit and both
  Undos before interpreting the white point.
  The second run on 227d5dac captured a 30,720-byte refusal at
  x734 in the moving sample. Grey ink (122) disappeared. After
  56 more moves, both ends and all seven marks on lift were white.
  Refresh restored all seven. The next edit and both Undos
  passed, with counts 1→2→1→0. Stored endpoints x265 to x1782.
  The full control passed. See ~/PaintWork/dec27-liftcontrol.
  This is a temporary disappearance in the experimental editor.
  On tmp/dec28-lift, reproduce the checked gesture on the same
  app sources. Find the root of the missing prefix and suffix
  and preserve ordered, correct live and lifted ink on refusal.
  Protect exact opacity, seams, refresh, edit and Undo as well
  as cancellation and budget. No retry loop on touch or broad
  allocation. Keep the independent held-source issue visible.
  No change to the public max or the release candidate.
  tmp/dec28-lift starts at 4681c937. All 105 commits replayed on
  origin/main with original IDs in the messages. Every file matches
  227d5dac except HANDOFF, TODO and BUGS. Work source only while
  the native slot runs the combined checks.
  The first refused allocation leaves StrokeScratch in a failed
  state. The live walk consumes samples while the preview becomes
  unavailable. Keep the model authoritative. Test ordered progress
  across a partially drawn dab without doubling opacity. Repeated
  refusals must keep the previous valid prefix until replacement,
  remove it on retirement or cancellation, retain bounded memory
  and avoid a touch-path retry loop. Include the last moving sample.
  568644f9 preserves the failing gesture, cbb36f30 limits pending
  work during a refusal, remembers completed cells and prevents a
  prefix from standing in for the final drawing. Not yet built.
  Run both arms, persistent refusal, a partial dab, edit and Undo,
  retirement, overflow and the existing controls. Verify exact
  pixels and mutation checks before combining with other changes.
  18ce9c65 limits the first recovered image to resident, unspilled
  data. See 35a71b47:NOTES.md for the eight initial cases and the
  follow-up classes. Static checks passed. No native run. Verify
  concurrent spill versus the last file release with actual traces.
  **Current-size brush check, Dec 27.** On tmp/dec26-liveboard
  0ac02cc7 isolates the first edit on a 64² surface after a spill,
  at zero and offset positions. Proposed 38afbdd7 removes the second
  subtraction of the starting position. Neither is built. The earlier
  single-window brush can also have a nonzero origin. Check the
  actual 5000²-app path after a real eviction with another dab inside
  the same existing window. Both raster and vector, opacity, pressure,
  release and Undo. Prove failure on candidate code before any port.
  On c6d01f09 the isolated test applies but 38afbdd7 does not because
  7ee0592a changed repair clipping. Prepare a separate verification
  on tmp/dec27-brushorigin. Keep local edits distinct from full-board
  repair clips and require exact repair comparisons, grouped callers
  and second eviction. No new brush experiment in the release batch.
  tmp/dec27-brushorigin c7950fde matches the c6d01f09 app. 2624526e
  brings over the direct control, c00228e3 uses a 384² brush window
  with a real constrained allocation, continued marks, opacity, lift
  and Undo. Both brush types can reuse the same offset. On ec3c28fc
  the Round Hard brush near 256 added no new ink after the spill.
  Both the direct two-spill case and the continued stroke failed.
  Both vector repair controls passed. Preview and raster landing
  differed on the continued stroke. One of two expected writes
  and reads. A start at 32 worked. This blocks the current build too.
  Verify the other controls and correct only the proven local bounds.
  Keep the repair clip in document coordinates. Repeat the eviction,
  release, Undo and pixel controls, including deliberate breakage.
  Both live brush presets lost the continued mark at an offset. Both
  held and unheld direct previews lost round, turned and grouped ink.
  Local bounds change a7b39a8d is isolated from the 16K experiment.
  Four of four Debug cases passed on this change. Both presets,
  second reload, raster lift, vector replay, Undo, held and unheld
  previews and both repair comparisons passed. Seven separate faults
  caught. The two bounds failures were independent. A missed disk
  update broke reload two. Suppressing eviction, removing opacity
  and skipping raster and vector Undo hit their own checks.
  Restored the exact correction and all four passed again. See
  0f0a2e17:NOTES.md and ~/PaintWork/dec27-brushorigin.
  In the real editor a raster drag survived the ordinary control.
  Evicting the 134² offset window with the old subtraction lost the
  rest of the line (5/0/0 at start/middle/end, 898 dark pixels) with
  47 more points in the same window. On the correction, both methods
  passed. 5/5/5 at lift and settled, 4,179 dark pixels, same image as
  ordinary. Undo blank. Reviewed all 16 screenshots. See
  ~/PaintWork/dec27-evictui. Temporary code and brush simulator removed.
  No proof of hardware Pencil input, first refresh or actual disk traffic
  in this UI case. The separate refusal check remains open.
  No dense 16K probe. Other tools and the physical device are open.
  The public limit stays unchanged.
  **Filter coverage.** On fb19f750 the broader 335 checks passed 334
  and failed the static artwork filter list. The layer container and
  LiveBandView location had changed already and the new brush path
  introduced a duplicate image view. 91ffef7f shares creation and
  updates the list. Restored same 335 IDs across 16 classes, 335
  passed. Removing the filter was caught, reducing the backing to
  cell size reproduced all six original edge failures, allowing failed
  patches exposed an incomplete group, and removing the fallback
  guard presented the stale 160² stroke. Omitting cell cropping and
  losing the global paper phase also failed as expected. Recheck
  actual drawing and keep the independent pressure failure above.
  **V6 vector work, Dec 26, tmp/dec26-dab.** PERFORMANCE §48.4 measured 428,030 brush stamps
  for sixteen missing tiles against 47,523 for the whole drawing. Reproduced both.
  ea836048 brings repairs to 65,204. One corner of a 16,383² long stroke now takes
  113 stamps against 6,824. Exact pixels even on the turned tip, texture, fill and
  erasing controls. 149 passed and one optional skip. Keep the cold fallback and
  existing rules for non-stroke elements. Two deliberate faults caught. Restored
  playback and drawing checks passed. Complete the broader drawing checks
  and the combined screen and time comparisons before including the change.
- **(195) Automatic lip sync (owner, Dec 7) — on hold until he has researched it.** It builds on sound (28). His answers
  so far:
  - **Output:** a track, then a mouth swap. First an editable mouth-shape track under the sound clip (a dialogue
    breakdown). Then a layer whose drawn mouth shapes are swapped in on each frame from that track.
  - **Input:** "not sure maybe both" — reading the audio alone, and reading the audio with a typed line.
  - **Language:** English.
  - **Mouth set:** undecided. *"For most I probably would do it the anime way of very few shapes, but other times we may
    want to put more effort into it"* — so the shape count is probably per project or per character, not fixed.
  - **Options laid out to him:** reading by loudness (lip flap); reading the audio alone (Rhubarb Lip Sync / Toon Boom
    style); the audio plus a typed line (Apple's on-device word timing, then a pronunciation dictionary, then mouth
    shapes). Also: mouth leads the sound by 1–2 frames, a minimum hold of 2 frames, every frame editable, and the
    analysis as a background job.
  - **Open:** the mouth set; whether the timeline can show one drawing on frames that are not next to each other (the
    swap needs it). No work until he reopens it.

## Carried — deliberate, and not an ask

- **The raster Move's undo half.** `finalizePendingGesturesForHistoryAction` has fill, shape and text
  arms and no raster-float arm.
- **Freeform text's minimum-size exemption** is still unruled.

---

## How to read and keep this file

Items are in queue order and leave **whole** when merged, not when a branch exists (owner, 2026-09-06:
*"Basically I want to be able to read the tasks on TODO clearly without already finished tasks."*). Write
what the artist sees or wants, the current lead, and the owner's own words where they constrain the fix;
receipts and gate counts belong in `git log` and HANDOFF.md. Check an existing item before adding one in
different words. Cite a symbol, not a line number. Three in flight at once unless the extras need no
simulator. Verify a status before trusting it, including this file's own. Do not re-add a finished item to
make a citation work.

**Old files are repaired once, never read forever** (owner, 2026-10-10: *"no legacy code … repaired by a
throwaway script the session makes"*): a format change ships a one-shot repair of Projects, Backups and Trash
at launch; the decoder knows only the current format; the repair is deleted once the owner confirms.

The measurement baseline is [PERFORMANCE.md](PERFORMANCE.md) §1 (the owner works at 2048×1024, though the
Nov 16 test scene is 5000²).
