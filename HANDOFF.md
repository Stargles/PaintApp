# Handoff

## Resume here — Dec 27, active

Kevin restarted the whole queue after the Dec 26 reset. On Dec 27 at
12:37 pm Eastern he reported another reset around 5 pm Eastern (22:00
UTC). The live meter was 65% used at 17:37 UTC. Use the remaining
allowance for useful work without wasting it. Commit now and then,
watch for the meter to drop, checkpoint and stop at the actual reset.
One build or test at a time, protect memory and disk, whole-queue
status tables. No iPad install before the release checks pass.
Fetch still worked at 19:48 UTC, origin/main 62de2409.
Push ended with Keychain unavailable (-25291) and no Git username.
Keep local commits. Retry once credentials become available, no
extra prompts. Only the project records changed on main since sync.

**At 20:55 UTC.** Extra reset expected ~22:00 UTC. Meter 82% used.
The Mac lost AC at 20:24:33. Power restored, 36 W and 8% charging.
Signing returned WAIT at 20:54. The old profile expires 21:43:22 UTC
and automatic renewal may build from 21:45:22. Read only the verdict
in ~/.config/paintapp/resign.log. This is the installed e84295da.
Keep other builds or tests clear. No change to the shipping gate.
11c76d81 ordinary Redo resumed. See ~/PaintWork/dec27-focus.
The bounded 16K controls on 1051590a follow. Stop native work by
21:43 UTC to leave the Mac free for its normal renewal.
Both Undo controls passed, all seven InkContinuity tests passed with
the measured slider setup. Sampled Debug Playcheck passed the stroke
phase but missed the 30 s HSV deadline. Clear at the 33.6 s poll under
pressure. Match to Dec 19 is a polling interval, no exact time or
cause. See ~/PaintWork/dec27-strokecheck/HSV.md.
Preserve this red. See ~/PaintWork/dec27-strokecheck/REPORT.md and
2dd05b0f. The exact test-only helper is on tmp/dec26-combined 12f43a4a,
same app as c6d01f09. The updated planner checks the exact helper
and all callers. Static plan green.
The empty-layer Redo pair from 81f16e80 ran on 11c76d81. Ordinary
7/7 visible immediately at first sample. Injected 8 s render and bake
delays 0/7, then 7/7. Empty Undo retired the original held stroke,
Redo showed no replacement until revision 4 landed. The delayed test
remains red. See ~/PaintWork/dec27-focus.

**Next on the experimental brush.** tmp/dec26-liveboard 4d14e847
matches the failed dense test at 369f12e3. Investigate the 436,064
differing channel bytes after writing and revisiting 36 cells with a
held preview. No source bytes released. Verify the coordinate contract.
This blocks the experimental brush. See TODO 32 and 7745aaa2:NOTES.md.
On matching 4d14e847, direct control 0ac02cc7 and change 38afbdd7 are
unbuilt. See 58cc9b40:NOTES.md. Current size RED on ec3c28fc, exact
c6d01f09 app. Both live brushes lost subsequent ink after an eviction
at an offset. Raster landing wrong. Kept local bounds in a7b39a8d
on tmp/dec27-brushorigin. Four of four green, seven faults caught,
four of four restored. See 0f0a2e17:NOTES.md. Old raster drag after
eviction left 898 dark pixels, corrected 4,179 identical to ordinary.
Both Undo blank. See ~/PaintWork/dec27-evictui. Probe removed, brush
simulator deleted. Focused Redo and plain 3D now have the slot on
tmp/dec27-brushorigin 11c76d81. Same app as 9856645b with exact test
files from 81f16e80 and d65f7aef. Check ~/PaintWork/dec27-focus and
remove temporary changes before moving on. The brush correction
and tests are now on tmp/dec26-combined 9856645b. Static checks
passed including both UI lints and 81 negative tests. Include the
brushorigin topic in the new plan, 2,416 scheduled IDs.
Then tmp/dec26-liveboard 1051590a has the direct and dense brush
tests, the real preview consumers, cold two-version read and f46c9ebb's
PNG test. Follow 1051590a:NOTES.md, two old, five corrected (nine
with the bounded house, cache and diagonal controls) and one
export separately. Same export code on both branches. Read
~/PaintWork/dec26-v6/PNG_PATH.md after that test.

**16K checkpoint.** tmp/dec26-scratch a226cbe7 adds a new unrun
preview retention control at 37db78b3, identical test on the spill
branch tmp/dec26-liveboard at e7741816. It mirrors one private live
reference. On 7745aaa2, 335/335, six
mutations caught, three house/cache cases and the guarded diagonal
passed. Final UI 8/9. Deliberately slow Redo omitted all seven points
until the full picture returned on both old and new brushes. The
immediate display check stays red. Real pen-up under refusal unproven.
The removable Debug test in ~/PaintWork/dec27-liftcontrol is ready
for a later slot. See 32c1ec33:NOTES.md for exact scope and cleanup.
Never stage the experiment or count simulated touch as hardware.
On the SE 3 the number pad covered Create. See tmp/dec27-picker
2aa59614 and TODO 32. Kevin was asked about Create or Done.

**Integration order.** tmp/dec26-combined 9856645b includes both layer
fixes, the measured slider setup and the brush correction. On the
earlier c6d01f09 code (identical to 0906423b) 264 passed with one
optional skip, 184 delayed and 135 ordinary pictures correct.
After the raster drag, verify Redo and two plain 3D controls using
the same compiled checkout and a fresh simulator. Then the experimental
brush and export. The Hide cost checks require a quiet machine. On
9856645b both 3D fault patches apply and all nine Hide files are
unchanged since 173083fe. Keep the larger combined run and release
checks separate. Main has the earlier save, layer and zoom corrections.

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
| 16K frame cache, tmp/dec26-v6 | 201/201 plus LiveZoom 2/2. The 16,383² house read 16, 24, 24, 16, 4 tiles at fit, roof, pan, door and resize. One bake until edit. Wrong level caught. On 057056a7 both 80 MiB house tests and cache recovery passed. Four revisions, one retained through refusal, rebuild after eviction. See 8005f53e:NOTES.md. Investigate full-size PNG export without a full bitmap from 881a3ea7. No public cap change. |
| 16K editor opening, tmp/dec26-liveboard | ad66815c. b2781e18 corrected tile edges, 48cab21a released temporary pictures in production. 16K house edit passed at 80 MiB. 225 distinct passes, two optional skips. UI predated the last fix. No public change. |
| Long diagonal, tmp/dec26-scratch | 057056a7 3/3 small guards and 1/1 at 16,383². Source peak 23,048,192 bytes, cancellation and retirement zero, all three windows exact. Fit display adds 5,857,632. On 768² dense crossings 0381a229 exact replay, backing 2,383,872 versus 2,359,296 whole. Next verify eviction, the real edit under pressure, other tools and minimum hardware. |
| 16K vector repairs, tmp/dec26-dab | 8c2651c7 + ea836048 first in tmp/dec26-combined for verification. Long stroke 6,824 → 113 stamps and 16 repairs 428,030 → 65,204. 149 passed, one skip. Two faults caught by three tests. Restored 11 passed including playback, one skip. Check the combined drawing classes. |
| Distort, 61d3c662 | Test corrected. Debug 37/37, nine faults caught, control green. No product change. |
| Project safety, 89c77204 | Five failures proved and fixed. Original backup retained, collision titles and artwork distinct after saving and cold reopening. 513 distinct Debug passes across iterations, eight fixture skips. Final 267/267, all targeted mutations caught. Real iCloud still unmeasured. |
| Layer selection, 1e3aca14 | 88e2e4f9 fixed lost upper ink. Delayed trace lost lower grey in 4/150. Disabling preparation lost 5/141. 92839797 fixed it. See ~/PaintWork/dec26-tapstress/handoff/REPORT.md for all 265 checks, 184 delayed and 135 ordinary pictures. On combined, no install. Persistent Test1 issue unconfirmed. |
| Sharp zoom, tmp/dec19-sharpzoom | Unmerged. 6ea95299. Release pair restored rapid-pan coverage. 587796e8 corrected rotated paper. 65/66 scoped, two ink samples red. Three bounded proofs failed. See ~/PaintWork/dec27-phase/REPORT.md, BUGS and ~/PaintWork/dec26-zoom/release-comparison.md. First step softer, tmp/dec26-stepintent 67b0c096. |
| Live zoom after drawing, 5f307b02 | Both builds lost distant ink and paper for three pictures. Restored both in the first picture and removed a one-pixel seam. Final Debug 126/126. The new Playcheck fails without coverage. Keep ~/PaintWork/dec26-livezoom/REPORT.md and the five images. Verify moving sharpness and recheck the live path with sharp zoom. |
| Hide's bake, tmp/dec26-hide | 173083fe ported the independent changes after 5941619a from tmp/dec23-hidebake onto ea4e3752. Original 269 walks came back, 24/24 IDs, five faults caught there. Repeat the proofs on the combined version in Debug and Release. |
| 3D Move, af3562f5 | On tmp/dec26-combined. 33/33 restored on 683aad05, including 16 original failures and all seven Guide checks. One-row dock and graded Done corrected. 15 review faults, 24 older faults, three turned-figure faults and both Guide groups caught. Two plain guards still need proof. tmp/dec26-plain3d d65f7aef has exactly the c6d01f09 app and dcc22837 tests. See its NOTES and ~/PaintWork/dec23-a5/MUTATION_MAP.md. |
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
