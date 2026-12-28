# Handoff

## Resume here — Dec 28 UTC, active

Kevin resumed on Dec 27 at 8:20 pm Eastern after the previous
reset. Work until the next actual reset, estimated Dec 28 around
7 pm Eastern (00:00 UTC Dec 29), then checkpoint and stop.
Meter 91% at 20:09 UTC. AC attached, 80%. One build
or test at a time, occasional queue tables, clean throughout.

**Active.** See TODO and the current NOTES before running anything.
tmp/dec26-combined ee296af8. No app change from 9856645b.
Run 115543 ended at UI 11. See FINAL-INCOMPLETE.md in
the run directory under ~/PaintWork/dec26-combined. 2,363
passed, three expected skips, one failure and 88 unrun.
The uncut stroke was correct. After Cut Undo, the toast
appeared and ink vanished. The background frame did not settle
within 400s. The app kept answering. Video stopped after Undo,
before the wait, and pressure was elevated. The next Undo/Redo
test passed. The remaining 88 ran separately, see below.
Warm isolated 153939 passed, 5.5s and 4.6s after the second
Undo for Cut and Erase. Both ran with memory warning. Just
before Undo the isolate was already baked, original still
live. Match that exact phase, retain 400 seconds and the
original pictures. remaining88-triage 155114 on the same
binary reached all 88. UI 12–15 passed 75 with six opt-in
skips. Hide showed correct pictures, Multiply and effect-off
did not finish in their observation windows. Playcheck 5/6.
HSV bar 2–3 still showing at 30.1s, first clear at +37.58s.
App peak 1,193.1 MiB over 1,165 before footprint assertion.
Review both issues separately.
Host warning. Overall 81 passed, six skipped and one failed,
diagnostics only. Xcode clean 105011 succeeded, 181 MiB
left, logs retained and current hashes intact. Isolated
Playcheck 170030 failed too. 1,192.4 MiB just after HSV,
bar 2–3 still up at 30s, first clear at +37.63s. Host
warning again. No precise finish or proof of cause.
Undo 171541 matched live and landed at the first Undo.
2/2 passed, pictures verified, delays finite, no stall.
The active job was frame two in each case. 180820
matched the finished frame-one Cut only. 184224 matched
the live frame-one job at actual Undo history entry.
Cancelled, restored, both pictures confirmed. Finished
arm missed the token when it deferred and reissued.
Keep the original failure open. No product edit.
Matched HSV candidate red on the same bar 2–3. App peak
1,227.6 MiB at +2.89s after commit during the live pair.
Pair finished +5.249, first bake +5.251, final land
+39.381. Six frames spent 33.79s composing, room and
writes small. No incoming host event. Simultaneous memory
grants do not show concurrent work. Control bc27a535 red
too, +37.185s from commit. Earlier Fill peak 1,142.1.
Brush readbacks, pressure samples and zoom cache differed.
Do not assign a cause yet. Both traces classified serial by
hsv-control-prepared/execution-overlap.py with negative
controls. See ~/PaintWork/dec26-combined/HSV-MATCHED-REPORT.md.
Scoped Xcode clean on both comparison DDs recovered about
1.8 GiB. Results retained. Identical app on a4f9fe54 in
tmp/dec28-hsv. ee903a84 test-only benchmark 1/1 passed.
Exact reference images on 1/2/3/5 warm controls, all
1,068,344,576 bytes held vs 888 MiB. b9d5e409 adds
actual cap and roomy walk assertions. Original failed five.
d030e246 sizes whole live vector grades to actual room.
191701 benchmark remains red. All five arms matched full
oracles and 4/3/2/0 and 2 walks. Sampled held 927,329,576
bytes but exact ledger high 934,709,576 vs 931,135,488.
Matched identity traces proved a 7,380,000 byte upload
charged twice during grant → cache transfer. Old real
excess independent. 13 → 54 chunks all Metal, no fallbacks,
identical drawings and walks. bbe47785 commits the atomic
transfer in MemoryBudget and MetalCompositor with four
new tests. Initial pressure stop before any tests. Same
binary on fresh private simulator passed 203/203. All five
art arms match, sampled and cumulative peaks fit, zero
overdrafts or refusals. Real memory Playcheck method next.
Exact selector counts below. Design and before/after proof,
see ~/PaintWork/dec28-hsv/peak-trace-prepared/TRANSFER-ASSESSMENT.md.
See ~/PaintWork/dec28-hsv/REGRESSION-DESIGN.md.
Keep ee296af8 unchanged. No combined credit across runs.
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
See ~/PaintWork/dec28-startup/half-reopen-audit.md for matched
old and current controls. No attribution until run.
Mutations and 159 covering tests remain. Safety probe ready
in reopen-5000-allocation-guard.md. No large run. See
~/PaintWork/dec28-startup/NOTES.md.
See ~/PaintWork/dec28-brushjoin/NOTES.md. Review actual
display tile costs per held-sharpness-design.md before edits.
--held-sharp two-case diagnostic ready on 32e1102a. Fourteen
offline controls passed, actual tile count unknown. Next
verify the saved 5000² project on both sizes after the
small controls. See ~/PaintWork/dec28-startup/reopen-5000-proof.md.
No project transfer yet. Check the preallocation audit first.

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

**16K.** Keep the public max at 5000. tmp/dec28-brushjoin 9c90cc96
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

Latest confirmed origin/main 62de2409. Only records changed on local main
since sync. Push failed with Keychain unavailable (-25291). Keep local
commits and retry when credentials are back, without repeated prompts.

**Outstanding verification.** Keep these separate from the new build.

- TODO 20. Four tap screenshots correct. Manual and automatic records
  lack the delivered picture. Both temporary setups stopped before
  sampling. Use paper-ee296af8 for the current shared file
  reader. This verifies stable recording, not an incoming-mask
  gap. Preserve the original patch for the older source at
  ~/PaintWork/dec26-layertrace/fidelity/paper. Preserve automatic privacy.
- TODO 192. 9856645b Release restored 7/7. All six pictures and counts
  match. Sixth-row memory differed, 1 vs 2 MiB masks and 186 vs 185
  evictions. Older code also differed between isolated and grouped
  checks. Keep 269 and colour requirements. See ~/PaintWork/dec26-hide
  and ~/PaintWork/dec28-hide-order. No old-code trace run yet.
- TODO 32. PNG widths 16,383 at 1,153 and 2,049 rows exact, 96 and
  160 reads. Grant grew 1,408 bytes. See ~/PaintWork/dec26-liveboard/wide
  and square. Prove 8,193 rows before a 16,383² still on clean 227d5dac.
  Render both keyboard options at ~/PaintWork/dec27-picker/views for
  the SE 3 Create problem. Gallery checks in dec26-smallview/reopen.
- 3D. 53/53 samples with and without explicit refresh. The host was
  hidden and stale anyway. Keep the guard. Check an already visible
  graded figure at ~/PaintWork/dec28-3d-visible before testing its removal.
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
| In-betweens, tmp/dec26-turn | 606 poses. Two top edges exchange. Mid-turn corners 14–24 px from ink, endpoints exact. Four unrun original-sketch tests on 787c6b1a. Then use c05e9174's audit for paired edges, subsequent shortening and fading. Preserve open contours. Cheek and neck switches remain open. |
| Onion skin, tmp/dec26-onion | 36a7e653. After sharp zoom integrate the prepared test patch with the existing gestures. Check normal and delayed pan, previous drawing during pinch, mask, release and no wrong-frame swaps. |
| Film shot previews, tmp/dec26-f6 | 8c8f5f0c ported the Dec 7 previews. 8c14106d covers scheduler and stale work. de817749 adds save, rename and backup restore. dc7ed049 checks one combined limit for kept frames and previews. Unbuilt. Read f50d17c2:NOTES.md, BUGS and ~/PaintWork/dec26-f6/REPORT.md before three interleaved iPad pairs. |
| Combined checks, tmp/dec26-combined | 91f6169c + Dab 02837395 / 7ee0592a, five layers ea4e3752, Hide 173083fe, Guide 66f1a304, A5 af3562f5, layer switches fdf71ec1 / 1d36cf28 / c6d01f09, slider 12f43a4a, brush 9856645b, eraser 43b8769d, recorder 516b1658 / f20783e1, precise fade cfc96356 / ee296af8. 2,075 logic + 373 UI in 15 groups, 1 Hide, 6 Playcheck. One device test and 14 benchmarks separate. Regenerate after changes. Use dab hide a5 grid tap brushorigin. No sharp zoom or 16K here. |
| Release tools and backlog | 0158e31f runs the official suite on one simulator. Runner fixture and gate rejection cases passed. A full run on the candidate is still needed. Static coverage union in ~/PaintWork/dec26-queue/coverage/README.md. |

**Release.** On bbe47785 all 7,339 declarations reconcile.
6,492 in each fast tier, 724 full UI, six Playcheck, one
FirstFive, two sweep tests per run, two timed iPad, 109 optional
benchmarks and three Photos exclusions. On ee296af8 the older
counts are 6,487 fast and 108 benchmarks. Verify again at
the release commit. No new release evidence yet.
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
