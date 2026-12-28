# Handoff

## Resume here — Dec 28 UTC, active

Kevin resumed on Dec 27 at 8:20 pm Eastern after the previous
reset. Work until the next actual reset, estimated Dec 28 around
7 pm Eastern (00:00 UTC Dec 29), then checkpoint and stop.
Meter 17% at 04:38 UTC. AC attached, 80% battery. One build
or test at a time, occasional queue tables, clean throughout.
Release controls 7/7. Combined 013651 stopped on pressure. In
015554 logic had 2,073 passes and two expected skips. UI 01
23/23, UI 02 24/25. BrushMenu used flowers because its expected
vertical image was missing from the simulator. The same build
passed 1/1 after staging. See ~/PaintWork/dec26-combined/NOTES.md.
The normal pen-lift gesture on 227d5dac passed. After a real
30,720-byte refusal both ends disappeared, all seven points white
on lift. Refresh and both Undos correct. See BUGS and TODO 32.
Continuation and both after-lift patches removed. 227d5dac clean.
Controls 2/2. Held red six assertions plus five after lift. No
candidates remain once scratch dies. See TODO 32. 35a71b47 on
tmp/dec28-lift has a candidate and eight initial checks to run.
tmp/dec28-held db9a7baf adds held tile ownership and off-main
reads and cleanup. Started at 4681c937, identical to 227d5dac
except three records. Both fixes now in tmp/dec28-brushjoin
df52ee12. Its NOTES has the initial 21 cases. Store ownership
excluded the suspected concurrent clear. See TODO 32.
First 21 selected on df52ee12. 18 passed, two red, one missing.
Real denial now keeps ink, held source freed under pressure.
See TODO 32 for the mistyped file case and remaining reds.
9c90cc96 is test-only, with generated and checked selectors.
043017 ran all 21. Twenty passed. Held editor test drew the
stroke but timed out at the pressure marker. Preserve 15s.
Combined 030527 on 9856645b stopped after UI 03. Logic 2,073
passed, two expected skips. UI 01 passed 23/23 and UI 02 passed
25/25, both tall imported marks confirmed. UI 03 passed 28/29.
Cut observed one replacement, wanted >1. Video shows an actual
gap in the single line before lift. Isolated 040357 same red.
264 unrun. 43b8769d on tmp/dec26-combined changes one test
file with three crossings, unchanged >1 checks and both Undos.
Four CuttingModes tests passed. Reviewed five screenshots.
Cut updated six times and To Cross three. Ten reversible
gesture faults and restored class have the lane from 04:38 UTC.
See ~/PaintWork/dec26-combined/NOTES.md before any restart.
Keep both old-code comparisons open. For the manual layer
recording experiment see TODO 20 and fidelity/paper.
Latest confirmed origin/main 62de2409. Only records changed on local main
since sync. Push failed with Keychain unavailable (-25291). Keep local
commits and retry when credentials are back, without repeated prompts.

**Checkpoint.** Existing release renewed on the iPad at 21:52:27 UTC.
Development code still gated. 11c76d81 restored clean, simulator
and build deleted. Debug Hide on 9856645b passed 7/7, caught
all five faults (16 failed, eight unaffected), restored 7/7 and
cleaned up. Old 269 vs 34 passes on the same fixture. Current case
65 and 45 vs six on both engines. Release green 329/329, two
repeats of 7/7, memory 2/2 and HideScene 1/1 with 16 edits.
First isolated Release fault failed on colour instead of returning
269 (91 Metal, 45 CG). Stopped before the other two and restored
rerun. Clean 9856645b, no active fault, simulator and build
removed. See ~/PaintWork/dec26-hide/NOTES.md. AC returned at
23:23 UTC on 36 W. The two manual capture setups both stopped
before sampling. First a held stroke, then a baked picture despite
a real hide and show. See ~/PaintWork/dec26-layertrace/fidelity.
Both probes reversed. Next paper-colour version ready under
fidelity/paper, offline only. The grouped Release comparison had
the same order but different failing cases. No 269. See TODO 192.
Clean 9856645b passed 7/7 Release on Dec 28 01:35 UTC. All six
pictures and counts match. Separate memory check failed, sixth
row differed 1 vs 2 MiB masks and 186 vs 185 evictions. See
~/PaintWork/dec26-hide/NOTES.md. All temporary files restored.
The separate old-code trace at ~/PaintWork/dec28-hide-order
is uncompiled. Preserve both the old discrepancy and exact checks.
The order guard rejects mismatched sequences. The two manual
recorder checks from 55d73e9c confirmed missing display evidence.
Four screenshots showed correct order. An independent automatic
history sample included both layer taps but no artwork or project
payload. Keep the missing manual evidence distinct from the original
persistent report. No simultaneous tests.
Wide PNG both heights passed on 227d5dac. 16,383×1,153 and
16,383×2,049 exact RGBA, 96 and 160 tiles read once. The reservation
grew by 1,408 bytes. See ~/PaintWork/dec26-liveboard/wide/NOTES.md.
The next experiment is at ~/PaintWork/dec26-liveboard/square.
Prove 8,193 rows before a whole 16,383² still. No native evidence
yet for either. The earlier overlays, simulators and
build files removed. Earlier evidence in
227d5dac:NOTES.md. PNG restored 57/57. Separate held check on
22dfcf26 failed six assertions. Exact ink still pins all source
pixels, no disk copy after scratch drops. Confirm actual pen-up via
~/PaintWork/dec27-liftcontrol/NOTES.md with --liveboard-22dfcf26.
Then use ~/PaintWork/dec28-brush-recovery/NOTES.md for pressure
after lift. Leave the original six-failure check intact.
See ~/PaintWork/dec27-focus/role for UI3 and the separate pending
gallery opening checks in ~/PaintWork/dec26-smallview/reopen.
Keep the 5000 public limit.

**Next work.** Use TODO 32 for PNG results, brush pressure and the
SE 3 keyboard covering Create (2aa59614, Kevin asked). Two
unbuilt alternatives at ~/PaintWork/dec27-picker/views. 3D effect
hide verified 53/53 samples with and without forced refresh. The
displayed revision was -1, so the stale check refreshed it anyway.
Keep the guard. The current number can accompany the wrong base,
but a second install precedes exposure on the usual route. Verify
the already-visible graded figure immediately after Done. See
~/PaintWork/dec27-focus/CURRENT.md and NOTES.md. Follow-up
control prepared in ~/PaintWork/dec28-3d-visible, no native run.
Busy Redo passed 1/1 with the grade hidden (isolated group) and
1/1 with it removed (ordinary host). Both showed 7/7 immediately.
The first held until Redo revision 4, the second retired before
Undo at revision 2. The deliberate 8 s delays retired at the empty
Undo revision 3, 0/7 until revision 4. Keep this pending-work failure.
See ~/PaintWork/dec27-focus/next. No latency claim.
Follow TODO 192 before another Release fault run. Keep 269 and
the colour requirements. The separate manual fidelity probe for the
layer order report is at ~/PaintWork/dec26-layertrace/fidelity.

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
| Experimental brush, tmp/dec26-scratch | 7745aaa2 passed 335/335, six faults caught, UI 8/9 including delayed Redo red. On c0873408 reverting 38afbdd7 caused 436,064 and 436,452 wrong channel bytes. Restored 9/9, including 16,383² diagonal (23,048,192 bytes, zero at cancel) and cold reread. 768² held preview pins 2,383,872 bytes, view alone zero. See ~/PaintWork/dec26-scratch/COLD.md and 334b93e3:NOTES.md. Real pen-up under refusal unproven. Use 5369afd8:NOTES.md for exact lift probe pins and cleanup. Hardware still open. |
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
| Combined checks, tmp/dec26-combined | 91f6169c + Dab 02837395 + 7ee0592a, docs 7d74a0b4, five layers ea4e3752, Hide 173083fe, Guide 66f1a304, A5 af3562f5, layer switches fdf71ec1 / 1d36cf28 / c6d01f09, slider 12f43a4a and brush 9856645b. Static 2,075 logic + 334 UI in 13 groups, 1 Hide, 6 Playcheck, 1 device, 14 benches. See ~/PaintWork/dec26-combined/REPORT.md. Regenerate after any change. Run dab hide a5 grid tap brushorigin. No sharp/V6 here. |
| Release tools and backlog | 0158e31f runs the official suite on one simulator. Runner fixture and gate rejection cases passed. A full run on the candidate is still needed. Static coverage union in ~/PaintWork/dec26-queue/coverage/README.md. |

**Release.** Dec 22's app f5b39691 had 6,423 tests in each fast tier (6,418 passed and five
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
