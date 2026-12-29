# Handoff

## Resume here — Dec 29 UTC, Dec 28 evening Eastern

**03:06 UTC.** Next prepare tmp/dec29-readiness from
origin/main using the verified 53 changes from 62f65a6f
through bbe47785. Verify tree identity at each step. See
TODO and ~/PaintWork/dec29-readiness. Official simulator
checks on the clean tip only, one at a time. Keep any new
PM commits on tmp/dec26-records during the tests. Read
that branch's HANDOFF and TODO too before resuming.
No formal evidence carried over from other revisions.
No install or integration approval. Separate Debug group
and actual iPad tests still required.

At 23:43 UTC Kevin reported the reset and asked to keep
going. Verified 99% → 0%. Another reset expected tomorrow.
Continue through the next window, checkpoint as work lands.
AC attached at 80%, 36 W and 62 GiB free at the reset.
One build or test at a time, occasional whole-queue tables.
The 23:44 UTC cold boot stopped before either measurement.
Do not repeat it unchanged. No workers survived the app
restart. A source-only exception for stable parked swap is
pending Kevin's answer. No exception for native workloads.
TODO 32, prepared export at 16,383 × 8,193 interrupted
by the host memory guard. No square authorised. See below.
TODO 40 reproduced in the editor on c05e9174. See the
four landscape pictures in dec26-turn/artist-20261228T235828Z.
The standalone audit captured both directions in pairing.log.
All four film preview risks reproduced on f50d17c2. See
BUGS and ~/PaintWork/dec26-f6/risk-20261229T000721Z.
The held stroke measurements are in
dec28-brushjoin/held-sharp-receipt.QEpVuu/check-paint.txt.
The six 1024² old vs new pairs matched. The blue edge
change on reopening predates the startup work. Broader
Debug on clean c1728b66 passed 159/159 in one hold.
3D control on 11c76d81 stopped with 132 of 133 landmarks.
No eye tap or fault. TODO 20 stable recorder probe passed
and caught the deliberate reversal on isolated ee296af8.
Allocation guard stopped at compile on c1728b66. Temporary
diagnostic only. See TODO 32 and allocation-small-build-
20261229T011335.log. Source restored. No larger editor yet.
The original size picker failed both SE 3 controls. A passed
portrait and iPad 9 4/4 with the typed size verified. No
software pad visible on iPad. SE 3 landscape 2/4. The toolbar
is offscreen with and without a banner. See TODO 32 and BUGS.
Reversed A on disposable PaintApp-dec29-pickerview at 2aa59614.
B matched those counts. Still missing Settings after Done and
one swipe to Create. Both patches reversed. Temporary checkout,
build and simulators gone. Kevin saw matched screenshots and
was asked for an interaction choice. See TODO 32. Keep
tmp/dec27-picker untouched. See dec27-picker/views/NOTES.md.
Passive startup observation 015439 had ten healthy samples.
015933 passed the small case but the report had placeholders.
No larger HSV test. TODO 192 on 9856645b. Debug reproduced
269. Release 121 and a colour failure, audit refused it.
See dec28-hide-order/trace-20261229020305. Both restored
and verified, disposable tree removed. Assign comparison of
the traces without rerunning (TODO 192).
Real Release Playcheck green on bbe47785. 8,193-row
export stopped again on host pressure at 02:59 UTC.
See dec26-liveboard/square-20261229025217. Source and
build cleaned. No repeat or full square. Delayed frame
step on 67b0c096 passed 1/1. Both frame 3 pictures
inspected, one extra visible read. No
project transfer on the startup branch before the safety checks.
One build or test at a time.

**Active.** tmp/dec28-hsv bbe47785, based on a4f9fe54
which has the exact app and tests of tmp/dec26-combined
ee296af8. Neither merged. See ~/PaintWork/dec28-hsv/NOTES.md.
203/203 focused passed. Release Playcheck 6/6 at 02:51 UTC
including both lower taps, fresh zoom and grid. 21 pictures
reviewed, 1,093.1/332.3 MiB peaks, HSV bars cleared in 9.1s.
See ~/PaintWork/dec28-hsv/playcheck-release-20261229022629.
No SHIP_EVIDENCE. Preserve Release build/DerivedData.
Real Debug Playcheck still red.
App high 1,141.7 MiB at Fill vs 1,165, server 332.1 vs 450.
During HSV sampled high 872.6 MiB vs 1,105.1 before, correct
pictures. Bar 2–3 at the original 30s limit, first clear at
35.6 s. Later steps never ran. All deliberate faults
caught in hsv-combined-faults-20261228T202554. Six positives
passed, 12 logic and two picture faults failed as intended.
Six-frame tile measurement compiled 204048. Warmup stopped
under pressure before both 204048 and unchanged 205011.
After cleanup free memory improved and swap fell ~1 GiB.
Final 205935 still stopped at 2/2/2/2/1 pressure. One
healthy sample, two required. No measurement, no simulator
left. All hashes and the clean bbe47785 tree verified.
After reset 234421 still 2/2/2/2/2, no tests. Verified
binary and source hashes, private simulator removed. Initial
pressure normal again on a bare boot. 015933 small test
1/1, separate audit stopped at the first START line.
24 job lines but missing phase, prior and pixel values.
See TODO. Repair diagnostic only before any fresh run.
Do not reuse the faulty binary for measurement.
See ~/PaintWork/dec28-hsv/hsv-tile-probe-prepared for the
exact partial and whole-file checks. Keep builds 115543,
190457, 195302 and 204048. Dry integration bbe47785 with
cf5edb0c on main clean, 53 commits from 62f65a6f and
86 files. App and test tree identical, main records exact.
No branches moved. See dec28-hsv/combined-plan-bbe47785-dry
for the new 2,785 candidate IDs. Reconcile on final source
before testing and recheck actual integration.
No validity change or full repeat. Keep the original guard.
No new long run at 97%. Check the shared meter first.

**Memory proof.** Five cap failures b9d5e409 before edits.
d030e246 fits live grades into actual shared room. Exact
drawings and 4/3/2/0 and 2 walks. All 54 chunks Metal vs
13 before. Still 3,574,088 bytes over at peak. Identity
trace found the same 7,380,000 byte texture charged twice
at completion. bbe47785 transfers the working grant into
resident memory under one lock. Five sampled and exact
peak checks green, no overdraft or refusal. See
~/PaintWork/dec28-hsv/peak-trace-prepared/TRANSFER-ASSESSMENT.md
and REGRESSION-DESIGN.md. No device speed verdict.

**Unfinished combined verification.** ee296af8 run 115543
stopped in UI 11 at Cut Undo after 2,363 passes and three
skips. Right picture, no finished frame within 400s, app
still responsive. 153939 isolated passed. 171541 live and
finished both passed but another frame was in flight.
180820 matched the exact finished Cut. 184224 matched
Undo during the same active Cut, cancelled and restored it.
The other arms missed their entry premise. No product fix
for Undo, keep the original red and capture any repeat.
See ~/PaintWork/dec26-combined/NOTES.md, FINAL-INCOMPLETE.md
and original traces. 155114 separately reached the remaining
88. 81 passed including Hide and five Playchecks, six opt-in
skips, one HSV red. Multiply and effect-off pictures right
but not settled in Hide windows. No combined credit.
HSV on old combined app exceeded 1,165 twice, also in isolate
170030. 1,193.1/1,192.4 peaks, first clear at 37.6 s. Matched
diagnostic found peak during live preview, then six frames
33.79s composing, final at +39.381s from commit. Prior product
bc27a535 also red +37.185s. See HSV-MATCHED-REPORT.md.
11c76d81, 9856645b and ee296af8 have identical app trees.
Current test-only revisions include 43b8769d Cut, 516b1658
and f20783e1 recording and cfc96356 / ee296af8 slider.
051941 stopped on Settings. Added three calls, corrected
unsettled bounds and overshoot. 21/21 on the long list,
verified newest filename, 12 entries, two strokes and stack.
100425 stopped when rebooting for photos, before import.
Fresh boot guard now covers it. 105011 logic 2,073 plus two
expected skips, UI 01 22/23. Precise near-tie slider stopped
at visible 52%, same travel repeated 17 times. Isolated pass.
Actual near-tie passed at .498 with 5 unique attempts.
Four pictures correct. All nine deliberate faults caught.
Strict-text 1/1 at the real brush size slider. Verified the
original two strokes, damage warning and Versions restore.
The external after-run file check refused a changed container
path after XCTest reinstall. No post-run file receipt. The
pre-stage digest, exact unskipped result and photos survived.
Now full 2,455 including all 2,419 plus four classes, 36 IDs,
six staged-only. Full release selector 724 selected of 727 UI.
Runtime skips count in the result, report them separately.
Do not combine partial runs. Dry integration of ee296af8 with
a3e1ac3d clean. See ~/PaintWork/dec26-combined/NOTES.md.
16K 095656 old presenter control 1/1 on the 5000² single
frame with a 2048×1580 viewport. First zoom 15/10
versus new 134/119, same transform. Preserve available detail
while respecting the Dec 6 soft-then-sharp rule for missing
tiles. See TODO 32. The jagged first stroke is a visible change
in experimental brush only. Keep both thresholds. Cold startup
1024² did allocate all three before layout. Narrow refusal
095256 passed including a real later picture. Cold branch
tmp/dec28-startup from 4681c937. Real failures on 9a30184e.
f67c3750 passed 13/15, missing native request identity twice.
c1728b66 matches at actual binding and request. Six resolver
checks, both original failures confirmed, then 15/15 on
provenance-green-20261228T113451. Reopened the saved 1024²
at half resolution, new drawing session, window before work,
correct first marks and Undo. No larger launch yet.
All eight old/new paper crops matched on 975,000 pixels each.
At half size before/after reopening 3,747 of 715,000 pixels changed
on the blue fringe. Maximum delta 16, one sampled threshold step.
9a30184e and c1728b66 both 1/1. All six corresponding crops
matched. Same change on both builds, same stroke IDs within
each, endpoints shift 0.05 and 0.04 when stored. No attribution
to packing yet. See ~/PaintWork/dec28-startup/
half-reopen-new-20261229T003216/matched.txt. Restored both.
All 159 broader checks passed, no skips, one private device.
See dec28-startup/broader-20261229T003934.xcresult and
broader-20261229T003850Z. Mutations remain. Safety probe ready
in reopen-5000-allocation-guard.md. No large run. See
~/PaintWork/dec28-startup/NOTES.md.
See ~/PaintWork/dec28-brushjoin/NOTES.md. Review actual
display tile costs per held-sharpness-design.md before edits.
--held-sharp on 32e1102a ran both. 2048 passed, 5000 still
failed the two first zoom checks. 37 exact tiles fit but a
full native display would take 121 builds vs 84 at fit.
See TODO 32 before a change. No new cache authorised. Next
verify the saved 5000² project on both sizes after the
small controls. See ~/PaintWork/dec28-startup/reopen-5000-proof.md.
No project transfer yet. Check the preallocation audit first.
Dry check vs bbe47785 unchanged. Four conflicting paths on
c1728b66, five on 32e1102a including MemoryBudget. Both
automatically combine LivePairRepair, inspect before use.
No changes to any branch. See TODO 32.

**Combined.** 030527 on 9856645b ran 2,152 of 2,416. Logic 2,073
passed and two expected skips. UI 01 passed 23/23 and UI 02 passed
25/25, including both imported brush marks after staging a private
image. UI 03 passed 28/29. The live Cut check counted one replacement
for one crossing. Both videos showed a visible cut before lift.
43b8769d changes only the test. With three crossings, Cut updated
six times and To Cross three. 4/4, all five pictures and both Undos
checked. Ten deliberate errors caught by intended assertions,
restored binary verified, 4/4 passed. Cut updated nine times,
To Cross three. No credit from an incomplete run.
See ~/PaintWork/dec26-combined/NOTES.md before restarting.

**16K.** Keep the device-derived public limit unchanged. The
iPad 9 reference is 6000. Keep these editor tests at 5000
or smaller until the allocation checks pass. tmp/dec28-brushjoin 9c90cc96
combines 35a71b47 and e88d6720. Exact 21 case list in
~/PaintWork/dec28-brushjoin/focused-plan.py. The 043017 run passed
20/21. The real stroke survived a 30,720-byte refusal, the 36 held
tiles released all 2,383,872 source bytes and were recovered on pan
and fit. The remaining editor case drew correctly but missed a 15s
pressure marker. Diagnostic proved the artificial 30s vector
sleep blocks the lower-priority request before pressure is
applied. Full 49-cell revision present, scratch gone. 051352
on b69cfdd5 removed the artificial vector delay, then the real
layer picture arrived and retired the held source before
pressure. The test-only hold in 32e1102a is after completion.
The next test is the zoom failure above. The startup diagnostic
is separate. No 8193 or larger editor run until reviewed.
See ~/PaintWork/dec28-brushjoin and TODO 32. No changes to
the candidate based on this experiment.

The earlier Keychain refusal cleared. Synced 1aa19c47 to
origin/main at 21:04 UTC, verified the entire range consists
only of the four records. Test branches remain local.
Re-fetch before integrating.

**Outstanding verification.** Keep these separate from the new build.

- TODO 20. Four tap screenshots correct. Manual and automatic records
  lack the delivered picture. Both temporary setups stopped before
  sampling. The new paper-ee296af8 passed, caught model
  substitution, passed again. Six crops reviewed, no skips.
  This verifies stable recording only. Preserve the original
  patch for the older source at
  ~/PaintWork/dec26-layertrace/fidelity/paper. Preserve automatic privacy.
- TODO 192. 9856645b Release restored 7/7. All six pictures and counts
  match. Sixth-row memory differed, 1 vs 2 MiB masks and 186 vs 185
  evictions. Older code also differed between isolated and grouped
  checks. Keep 269 and colour requirements. See ~/PaintWork/dec26-hide
  and ~/PaintWork/dec28-hide-order. Traces above are separate
  from the original measurements.
- TODO 32. PNG widths 16,383 at 1,153 and 2,049 rows exact, 96 and
  160 reads. Grant grew 1,408 bytes. See ~/PaintWork/dec26-liveboard/wide
  and square. 23:56 UTC on 227d5dac, 8,193 rows started. Host
  memory guard stopped the run, 71 RSS samples, high 281,804,800.
  Second run, 75 samples, RSS high 280,936,448, same warning.
  No PNG verified. Temporary changes, build and simulator gone.
  Keep both results. Review startup and test pressure before
  considering another exporter run. No
  larger run until all midpoint checks pass.
  Render both keyboard options at ~/PaintWork/dec27-picker/views for
  the SE 3 Create problem. Gallery checks in dec26-smallview/reopen.
- 3D. 53/53 samples with and without explicit refresh. The host was
  hidden and stale anyway. Keep the guard. Check an already visible
  graded figure at ~/PaintWork/dec28-3d-visible before testing its removal.
  run-control-20261229T004716Z did not qualify, 132 of 133 landmarks.
  Keep the guard. Investigate the missing point before any retry.
- Busy Redo. Hidden and removed grade controls showed 7/7 immediately.
  Two deliberate 8s delays lost all seven marks until revision 4.
  Keep the failure. See ~/PaintWork/dec27-focus/next.

**Readiness.** On 11c76d81 both 3D controls passed before and after
mutation. Removing readiness flashed the front view over the chosen
side view, 43.7% overlap. Removing the mask refresh still passed.
Both Undo controls and all seven InkContinuity checks with the measured
slider setup passed. Debug Playcheck passed stroke but missed the 30 s
HSV deadline. The first clear poll at 33.6 s under pressure is no proof of
exact duration or cause. Keep this red. See 2dd05b0f and
~/PaintWork/dec27-strokecheck/HSV_NEXT.md. Regenerate the combined
plan after any edits. On c6d01f09 (same app as 0906423b) layer
checks passed 264 with one optional skip.

**On the iPad.** Confirmed 1.0.43 (4126), e84295da, identical app and project to 2a190970.
Dec 27 renewal verified by the install verdict and LAST_SOURCE_SHA, no pending STAGED
entry. The new signature expires Jan 3 at 21:46:55 UTC. Kevin notified.
The Dec 25 recording and both reproduction briefs are in ~/PaintWork/dec26-recordings/REPORT.md.
The long zoom-out follows four strokes on Test1's frame 3. Only one layer was visible, so this
cannot establish the separate report about tapping a lower layer. None of the new fixes
are on that version.

**In integration order.** Read the branch's current NOTES.md, not its old start command.
Brief in ~/PaintWork/dec26-queue/WORKER.md. Reviews and fix audit in ~/PaintWork/dec23-sprint.
Reproduce findings before changing the app. Keep experiments separate until proved.

| Task | Evidence and next |
|---|---|
| Grid and effect sizes, tmp/dec26-grid | TODO 196. 6e7198a1 held pitch 64 and blur 32, including reopen. 179/179, seven deliberate failures, four grid cells per PNG. Kevin's broader distance choice still pending. Independent Guide at 66f1a304 for combined verification. See ~/PaintWork/dec26-guide/REPORT.md for both options. |
| 16K frame cache, tmp/dec26-v6 | 201/201 plus LiveZoom 2/2. The 16,383² house read 16, 24, 24, 16, 4 tiles at fit, roof, pan, door and resize. One bake until edit. Wrong level caught. On 057056a7 both 80 MiB house tests and cache recovery passed. Four revisions, one retained through refusal, rebuild after eviction. See 8005f53e:NOTES.md. PNG work moved to tmp/dec26-liveboard. |
| 16K editor opening, tmp/dec26-liveboard | ad66815c. b2781e18 corrected tile edges, 48cab21a released temporary pictures in production. 16K house edit passed at 80 MiB. 225 distinct passes, two optional skips. UI predated the last fix. No public change. |
| Full-size PNG, tmp/dec26-liveboard | c0873408 failed at 1539×1537 under 4 MiB. e927dbb1 passed the pixel check, 16 reads. Hidden temp file and progress back to zero on recovery were real. 227e615a fixed both. 124/124 including a cold export, five grouped fault checks caught, 57/57 restored. Sampled growth 34,783,232 and 34,963,456 bytes for the two wider pictures. No full-square attempt. |
| Brush at current sizes | Old local offset failed both paths. a7b39a8d passed 4/4 twice, seven mutations caught. A raster drag after eviction left 898 dark pixels before, 4,179 after, matching ordinary. Undo blank. See 0f0a2e17:NOTES.md and ~/PaintWork/dec27-evictui. Combined at 9856645b. |
| Experimental brush, tmp/dec26-scratch | 7745aaa2 passed 335/335 and caught six faults. On c0873408 removing 38afbdd7 changed 436,064 and 436,452 channels. Restored 9/9 with 16,383² diagonal, 23,048,192 bytes and zero on cancel. See ~/PaintWork/dec26-scratch/COLD.md. The later lift and held proof is on tmp/dec28-brushjoin above. Hardware still open. |
| 16K vector repairs, tmp/dec26-dab | 8c2651c7 + ea836048 first in tmp/dec26-combined for verification. Long stroke 6,824 → 113 stamps and 16 repairs 428,030 → 65,204. 149 passed, one skip. Two faults caught by three tests. Restored 11 passed including playback, one skip. Check the combined drawing classes. |
| Distort, 61d3c662 | Test corrected. Debug 37/37, nine faults caught, control green. No product change. |
| Project safety, 89c77204 | Five failures proved and fixed. Original backup retained, collision titles and artwork distinct after saving and cold reopening. 513 distinct Debug passes across iterations, eight fixture skips. Final 267/267, all targeted mutations caught. Real iCloud still unmeasured. |
| Layer selection, 1e3aca14 | 88e2e4f9 fixed lost upper ink. Delayed trace lost lower grey in 4/150. Disabling preparation lost 5/141. 92839797 fixed it. See ~/PaintWork/dec26-tapstress/handoff/REPORT.md for all 265 checks, 184 delayed and 135 ordinary pictures. On combined, no install. Persistent Test1 issue unconfirmed. |
| Sharp zoom, tmp/dec19-sharpzoom | Unmerged. 6ea95299. Release pair restored rapid-pan coverage. 587796e8 corrected rotated paper. 65/66 scoped, two ink samples red. Three bounded proofs failed. See ~/PaintWork/dec27-phase/REPORT.md, BUGS and ~/PaintWork/dec26-zoom/release-comparison.md. First step softer, tmp/dec26-stepintent 67b0c096. |
| Live zoom after drawing, 5f307b02 | Both builds lost distant ink and paper for three pictures. Restored both in the first picture and removed a one-pixel seam. Final Debug 126/126. The new Playcheck fails without coverage. Keep ~/PaintWork/dec26-livezoom/REPORT.md and the five images. Verify moving sharpness and recheck the live path with sharp zoom. |
| Hide's bake, tmp/dec26-hide | 173083fe on 9856645b. Debug all five faults caught, restored 7/7. Release 329/329, 2×7 and UI 3/3. Isolated Release fault gave 91 instead of 269 and failed on colour. Compare prior isolated runs and grouped runs. |
| 3D Move, af3562f5 | On tmp/dec26-combined. 33/33 on 683aad05, including 16 original failures and all seven Guide checks. One-row dock and graded Done corrected. 15 review faults, 24 older faults, three turned-figure faults and both Guide groups caught. Two focused controls on 11c76d81. UI2 caught, UI3 unresolved. |
| In-betweens, tmp/dec26-turn | 606 poses. Four Debug checks on c05e9174, one passed, three expected failures. Both key drawings exact. Both directions lose the back corner at 45% in the editor. Trace the match, shortening and fading separately. Preserve open contours. Cheek and neck switches remain open. |
| Onion skin, tmp/dec26-onion | 36a7e653. After sharp zoom integrate the prepared test patch with the existing gestures. Check normal and delayed pan, previous drawing during pinch, mask, release and no wrong-frame swaps. |
| Film shot previews, tmp/dec26-f6 | Four Debug failures on f50d17c2. Work retained its memory, stale work stayed active after saving, a restore point carried unfinished files, and combined retention exceeded the cap. Resolve each with controls, then focused coverage and three interleaved iPad pairs. |
| Combined checks, tmp/dec26-combined | 91f6169c + Dab 02837395 / 7ee0592a, five layers ea4e3752, Hide 173083fe, Guide 66f1a304, A5 af3562f5, layer switches fdf71ec1 / 1d36cf28 / c6d01f09, slider 12f43a4a, brush 9856645b, eraser 43b8769d, recorder 516b1658 / f20783e1, precise fade cfc96356 / ee296af8. 2,075 logic + 373 UI in 15 groups, 1 Hide, 6 Playcheck. One device test and 14 benchmarks separate. Regenerate after changes. Use dab hide a5 grid tap brushorigin. No sharp zoom or 16K here. |
| Release tools and backlog | 0158e31f runs the official suite on one simulator. Runner fixture and gate rejection cases passed. A full run on the candidate is still needed. Static coverage union in ~/PaintWork/dec26-queue/coverage/README.md. |

**Release.** On bbe47785 all 7,339 declarations reconcile.
6,492 in each fast tier, 724 full UI, six Playcheck, one
FirstFive, two sweep tests per run, two timed iPad, 109 optional
benchmarks and three Photos exclusions. On ee296af8 the older
counts are 6,487 fast and 108 benchmarks. Verify again at
the release commit. No new formal ship evidence yet.
Dec 22's app f5b39691 had 6,423 tests in each fast tier (6,418 passed and five
usual skips), Playcheck 2/2, peak 1,096 MiB. Partial UI on 242202f1 was 230 of 664 with one
Distort failure. It cannot qualify the candidate. Run the official complete UI, both fast
tiers and Playcheck on the candidate, FirstFive, both 5000² comparisons and timed checks on
the iPad, then the gate in docs/DEVICE.md. Never retry the old 5e5bf15a iPad sweep. Report
the 22 steps where that historical build lacked two correct pictures.

**Decided, so nobody undoes it**
- An old project is read in its old format when opened, and written in the new one at its next save. Nothing is converted at launch, and Backups
  and Trash are never rewritten: the launch conversion could put an older version over a live project (~/PaintWork/dec21-saves/REPORT.md).
  AGENTS.md's one-shot repair rule says otherwise. Kevin has been asked (TODO 40); read-on-open stands unless he says no.
- Going back to an older build still loses a project saved in the new one to Recently Deleted for 7 days. Old builds cannot be changed.
- A pasted copy taking a deleted line's bend is left as is (BUGS.md).
- The two CuttingModesUITests reds of Dec 21 came under memory pressure. The live cut preview passed 2 of 2 with and 2 of 2 without the memory changes.

**Shared checks.** tmp/dec21-reds holds the rejected hide-bake attempt. Retire it only when that
issue is resolved. Check available memory and the capacity guard before workers. Use individual
agents and a single test lane. Keep the app and the evidence for the current installation.
The V5 comparison finished at cf4fdf4d. Its old worker checkout and simulator are gone.

**Keep until Kevin has tried Timing on the iPad (TODO 40):** ~/PaintWork/dec9-interp-recs, dec19-curves, dec19-turn, dec19-transition.
**Keep for the installed build and comparisons:** ~/PaintWork/ship-2a190970, dec14-flicker, release/rel.sh, and the worktrees PaintApp-dec3-s18-base,
PaintApp-ab-base, PaintApp-dec5-hide-base, PaintApp-dec7-tools-b5e5, PaintApp-dec9-base, with tmp/dec3-order and tmp/dec7-a5.

**Scripts worth reusing,** in ~/PaintWork/dec21-combined: `fast.sh Debug|Release`, `playcheck.sh` and `ui-release.sh` (each needs TREE_DIR=<worktree> and a
simulator id in the file `udid`; the old simulator is deleted, so make a new iPad 9 one), `ids.py` (static against run counts), `WORKER.md` (lane rules for a brief).
**Gate evidence.** The save changes supersede the Dec 22 app. Run all pieces on the candidate.
Check eligibility with tools/ship-gate.sh. The older remote zoom branch still points at
242202f1's line. Keep ship-4e840494 until tmp/dec21-reds is retired.

**On resuming:** start from main. `git fetch`, `git worktree list`, check usage and the orchestrator ledger, see that pm-watch and the sim reaper are alive, arm
`tools/orchestrator/alert-wait.sh`. Read docs/TESTING.md before tests and docs/DEVICE.md before device work. Projects live under Files on
the iPad: rebuild from recordings, never ask Kevin for project files.

## How to work (owner rulings, 2026-11-27)

- Global rules in `~/.claude/CLAUDE.md` bind every session (pacing: see above — the owner's latest word);
  a hook refuses to wake an agent over 200k tokens with a cold cache; subagents cache for 1 hour;
  worker hand-offs follow the seven-part NOTES.md checklist and are deleted once used.
- The orchestrator runs mechanical checks itself (fast tiers, playcheck, solo UI classes, reading
  result lines) — waiting costs it almost nothing — and sends workers only design work and failures.
  Brief workers to read narrowly: S4's first worker spent ~200k tokens reading before editing.
- The owner uses this Mac too: record CPU idle with every timing run and compare builds A/B
  interleaved; never assume quiet or busy.
- Every reply the owner sends costs usage: state scope and exclusions up front; ask only real decisions.
- Some old wait shells are frozen with SIGSTOP on purpose (ending them wakes finished agents); leave them.

TODO.md tracks outstanding work and owner rulings. Older checkpoints are in `git log -p HANDOFF.md`.
