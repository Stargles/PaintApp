# Handoff

## Resume here — Dec 27, active

Kevin restarted the whole queue after the Dec 26 reset. The clock for
that checkpoint is past. At resumption 53% of the shared allowance was
used and 84 GiB free. No test was running. Check the current meter and
capacity. One build or test at a time, short batches after the two long
stalls, status tables for the whole queue. No iPad install before the
release checks pass. The last checkpoint was on local main at 1b9aa8f0,
ahead of origin/main 62de2409. Check sync before integration.

**First priority on resume.** Read tmp/dec26-tapstress:NOTES.md (0867a5ee).
Keep the other three failures on tmp/dec27-strokecheck for isolated diagnosis.
d6de04da has a test-only readout probe. See ~/PaintWork/dec27-strokecheck/REPORT.md.
Do not integrate 88e2e4f9. It fixes one cause, but the new lower grey layer
sometimes disappears for one picture. See ~/PaintWork/dec26-tapstress/report-images/
current-lower-grey-lost.png and current-lower-recovered.png. Trace the displayed
replacement as a whole. On 5776d9d3 all 182 logic tests passed. Of 55 UI tests
50 passed, four failed and one optional check skipped. Isolate the lower-layer
tap, the six thin strokes (Size 9, Opacity 47%) and the two stalled StrokeUndoScene
cases. Pressure rose on one simulator and cleared after it was removed.

**Next independent work.** tmp/dec26-scratch at 83e91afe builds. Follow NOTES
for the three small controls before the guarded 16,383² probe. Then check the
two plain 3D guards and Hide costs. Reserve a continuous window for the batch
below. Main has the earlier save, layer and zoom corrections. The later batch
remains separate.

**On the iPad.** Confirmed 1.0.43 (4126), e84295da, identical app and project to 2a190970.
The Dec 25 recording and both reproduction briefs are in ~/PaintWork/dec26-recordings/REPORT.md.
The long zoom-out follows four strokes on Test1's frame 3. Only one layer was visible, so this
cannot establish the separate report about tapping a lower layer. No install yet.

**In integration order.** Read the branch's current NOTES.md, not its old start command.
Brief in ~/PaintWork/dec26-queue/WORKER.md. Reviews and fix audit in ~/PaintWork/dec23-sprint.
Reproduce findings before changing the app. Keep experiments separate until proved.

| Task | Evidence and next |
|---|---|
| Grid and effect sizes, tmp/dec26-grid | TODO 196. 6e7198a1 held pitch 64 and blur 32, including reopen. 179/179, seven deliberate failures, four grid cells per PNG. Kevin's broader distance choice still pending. Independent Guide at 66f1a304 for combined verification. See ~/PaintWork/dec26-guide/REPORT.md for both options. |
| 16K frame cache, tmp/dec26-v6 | On 86c27257. 201/201 plus LiveZoom 2/2. The 16,383² house read 16, 24, 24, 16, 4 tiles for fit, roof, pan, door and resize. One bake until edit. Wrong level caught. See ~/PaintWork/dec26-v6/REPORT.md and NOTES for the remaining faults, disk reuse and gesture verification. No public cap change. |
| 16K editor opening, tmp/dec26-liveboard | ad66815c. b2781e18 corrected tile edges, 48cab21a released temporary pictures in production. 16K house edit passed at 80 MiB. 225 distinct passes, two optional skips. UI predated the last fix. No public change. |
| Long diagonal, tmp/dec26-scratch | 83e91afe compiled. Dec 27 guard 1/3. Plain source peak 48,617,416 → 3,080,192 bytes. Cell edges and the pressure test failed. Correct and repeat before 16K scale. Check display cost, the 80 MiB house and two viewports. See BUGS and ~/PaintWork/dec26-scratch/guard-dec27-1619b.log. |
| 16K vector repairs, tmp/dec26-dab | 8c2651c7 + ea836048 first in tmp/dec26-combined for verification. Long stroke 6,824 → 113 stamps and 16 repairs 428,030 → 65,204. 149 passed, one skip. Two faults caught by three tests. Restored 11 passed including playback, one skip. Check the combined drawing classes. |
| Distort, 61d3c662 | Test corrected. Debug 37/37, nine faults caught, control green. No product change. |
| Project safety, 89c77204 | Five failures proved and fixed. Original backup retained, collision titles and artwork distinct after saving and cold reopening. 513 distinct Debug passes across iterations, eight fixture skips. Final 267/267, all targeted mutations caught. Real iCloud still unmeasured. |
| Layer selection, 1e3aca14 | **Do not integrate yet.** 88e2e4f9 held the missing upper blue through the switch. Going back to the old rule lost it 3/138. On 5776d9d3 the strengthened gate caught a grey lower layer turning white for 1/138 pictures in the covering run. Isolate both that transition and 0/6 quick translucent strokes. See BUGS and tmp/dec26-tapstress:NOTES.md. |
| Sharp zoom, tmp/dec19-sharpzoom | Unmerged. 6ea95299. Release pair restored rapid-pan coverage. 587796e8 corrected rotated paper. 65/66 scoped, two ink samples red. Strips, direct provider and repeating tile failed. See BUGS, ~/PaintWork/dec26-samplephase, dec26-originproof and dec26-zoom/release-comparison.md. First step softer, tmp/dec26-stepintent 67b0c096. |
| Live zoom after drawing, 5f307b02 | Both builds lost distant ink and paper for three pictures. Restored both in the first picture and removed a one-pixel seam. Final Debug 126/126. The new Playcheck fails without coverage. Keep ~/PaintWork/dec26-livezoom/REPORT.md and the five images. Verify moving sharpness and recheck the live path with sharp zoom. |
| Hide's bake, tmp/dec26-hide | 173083fe ported the independent changes after 5941619a from tmp/dec23-hidebake onto ea4e3752. Original 269 walks came back, 24/24 IDs, five faults caught there. Repeat the proofs on the combined version in Debug and Release. |
| 3D Move, af3562f5 | On tmp/dec26-combined. All 33 restored cases passed on 683aad05, including 16 original failures and all seven Guide checks. One-row dock and graded Done corrected. 15 review faults, 24 older faults, three turned-figure faults and both Guide groups caught. Two plain guards still need proof. Run dcc22837 on tmp/dec26-plain3d 5f204289. See ~/PaintWork/dec23-a5/COMBINED_PROGRESS.md and MUTATION_MAP.md. |
| In-betweens, tmp/dec26-turn | 606 poses. Two top edges exchange. Mid-turn corners 14–24 px from ink, endpoints exact. 787c6b1a gives four unrun tests of the actual sketches in both directions, then check a general correction that preserves intentional gaps. Cheek and neck switches remain open. |
| Onion skin, tmp/dec26-onion | 36a7e653. After sharp zoom integrate the prepared test patch with the existing gestures. Check normal and delayed pan, previous drawing during pinch, mask, release and no wrong-frame swaps. |
| Film shot previews, tmp/dec26-f6 | 8c8f5f0c ported the Dec 7 previews. 8c14106d added scheduler and stale work probes. Unbuilt. See f5a0e913, BUGS and ~/PaintWork/dec26-f6/REPORT.md for the checks before three interleaved iPad pairs. |
| Combined checks, tmp/dec26-combined | 91f6169c + Dab 02837395 + 7ee0592a, docs 7d74a0b4, five layers ea4e3752, Hide 173083fe, Guide 66f1a304 and A5 af3562f5. Add layer correction next. Plan passed on 89b20681. 2,135 ordinary, 1 Hide, 6 Playcheck, 1 device, 14 benchmarks. See ~/PaintWork/dec26-combined/REPORT.md. Regenerate and run dab hide a5 grid tap. Allow 3–5 h. No sharp/V6 here. |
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
