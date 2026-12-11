# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Orchestrator state — read first after a compaction (Dec 9, ~9:40 pm Toronto)

**Start-up:** read AGENTS.md, this section, memory (pm_rules, pacing, release_gate, owner_authority, env_traps); run
`get_usage` and `tools/orchestrator/orchestrator-counters.py ledger`; append your session id to
/tmp/paintapp-orchestrator-session; re-arm `alert-wait.sh` in the background (≤ 45 min). Machine counters:
`worker-capacity-guard` (≤ 3 trees building/testing, sims ≤ slots, load, memory, disk), `tools/sim-reaper.sh`
(`kill -0 $(cat /tmp/paintapp-sim-reaper.pid)`), `pm-watch.py` (alerts; SIGKILLs simulator media analysis).

**Dec 9 ~11 pm (owner: "rules too strict that contradicted themselves … backlogged for hours"):** the ship's landscape
full-suite run (4 clones, ~90 % logic tests orientation cannot affect) held the Mac in 16 GB swap 2.5 h; my alert filter hid
it, my message filter refused the fix, and the worker could not hear a session message mid-wait. Fixed: sustained overload
always wakes; message checks are reminders; the inbox reaches a waiting worker. Run cut at 23:02 (swap 15.8 → 1.8 GB).
Weekly: reset Wed 4 pm, 12 % at 11 pm (line ~12.5 %) — V5 paused, step 4 finishing, no new workers until ship/interp end.

**Dec 10 ~12:30 pm:** ship worker (Agent a0162450…, Sonnet high, ~227k, up 11 h) on `tmp/dec9-landscape` 964a2691: product
fixes in (effect card over Onion Skin; Text card above the soft keyboard), landscape UI run 523/778 with 5 reds, then
FirstFive + sweep on the iPad — told to cherry-pick 257edfef (ipad-test now WAITS on a locked iPad and writes TOUCHID once;
the iPad is locked now). Weekly 25 % vs line ~21 %: no new worker (interpolation queued first). **Wait cost (checked):** the worker sends four 540-s worker-wait calls in one message, so it re-reads its ~229k context once per
~36 min (~0.4 M cached tokens/h), under the 1-h cache — the pattern to brief every long-run worker with. Reminded it once. 

**Dec 11 3:15 am: SHIPPED 2a190970 to the iPad** (gate green; main e84295da = same app; ship worktrees, branch, sims and dead evidence deleted, 58 GiB free; ~/PaintApp ref installed-2a190970 pins it). Next: TODO's test-loop item (overhaul step 2 → gate rule → step 6 → step 9), then interpolation (TODO 40), when pace allows. **Dec 10 ~10:45 pm: owner signed Xcode in (verified: account listed).** Ship successor (FirstFive + sweep) starts when the weekly line passes usage (30 % vs ~28 % at 10:35 pm; ~2 am). **Dec 10 ~10:40 pm — SHIP BLOCKED ON THE OWNER: Xcode is signed out** (resign.log FAIL since Dec 7 03:31; pushed to him
22:35). Candidate **2a190970** on `tmp/dec9-landscape` (+ e0062bd4 NOTES.md, delete before merge): (a) full UI 682/778 on
3a1baf96 with 2 known reds (UndoAtRest move-undo 1.18 s only under two clones — 0.77 s alone vs main 0.75 s, checked; Orbit
pose-drag assertion now only when a render fell behind — logically sound), (b) playcheck green, (e) fast Debug+Release
known reds only. Missing: (c) FirstFive, (d) sweep A/B/A/B vs ~/PaintWork/PaintApp-dec7-tools-b5e5 — both need the
UITests xctrunner profile, i.e. Xcode signed in. Ship worker a0162450 finished (321k): next is a FRESH Sonnet worker
from NOTES.md §7 once `defaults read com.apple.dt.Xcode DVTDeveloperAccountManagerAppleIDLists` is non-empty. Installed
app profile expires 2026-12-13 01:21Z (Sat ~8:20 pm EST). pm-watch now raises OWNERSTEP on a resigner FAIL (38130c2a).

**Pacing (owner, Dec 9 evening; he changes it — latest word wins):** weekly limit full ~12 h before its reset (Wed 4 pm),
never 100 % of a 5-h window; be token-efficient; the Mac is shared with him — interrupt agents as little as possible.
Status report once in a while, as a table.

| Item | Who | Branch / sha | State | Next |
|---|---|---|---|---|
| **Ship** — owner, Dec 10 ~1:30 am: *"get a GOOD version on the ipad"*, minimum tokens | 5th worker (Agent, Sonnet high, started ~1:30 am) | `tmp/dec9-landscape` a0d697a2 + NOTES | rebase on main, fix the landscape product red, ~60 test-geometry reds, then gate pieces (fast D+R, UI classes landscape ×2 clones, playcheck, FirstFive + sweep on the iPad) | on GREEN I run tools/install-ipad.sh on its sha |
| **Interpolation** (TODO 40, his last two recordings) | done (`local_47f4297c…`) | `tmp/dec9-interp` 091c69c0 | Debug 157/157; ink lost 11.2→≤1.2 % / 14.0→≤3.9 %, stray 7.7→0; head turn lost ink 2.6→6.6 % (near eye reversed), jaw still slides; PNGs sent to him | **NOT merged — owner, Dec 10: still mangled (mouth, hair), "may need heavy fixes or a new approach"** (TODO 40). Next: FIRST worker the weekly line allows (Opus high, fresh): judge by eye on his two scenes, heavy fix vs new approach, A/B images to him before merge |
| Overhaul step 4 (Debug oracles) | done (`local_119e63f7…`) | `tmp/dec9-testO4` 3ac5e30c | finished, pushed | merge alone once the ship's trees free a build slot |
| V5 (16k canvas) | paused (`local_97cff290…`) | `tmp/dec9-v5` a92f5c0a + NOTES | paused for weekly pace; dec9-base Release at 52315f02 must be rebuilt at new main keeping the RasterLandingBench graft | resume FRESH from NOTES |

**Queue after those (one at a time):** Path tool icon (TODO 40, small) → onion in interpolate mode = ordinary onion, key-drawing
source removed (after the ship merges) → Liquify/Puppet on in-betweens (TODO 40) → slim simulators (TODO "Disk", after the ship) → overhaul steps 5, 2/6/8 (after the ship) →
3D A5, F6, reorder, memory rows 3–4. Merged today: V3, undo memory row 5 (06f0a36f), overhaul step 1 (ac2d31c8: Release test
compile 11–12 GiB → ≤ 0.8 GiB/job; buildlock's single Release slot could become two once an overlap is MEASURED).

**Known reds on main:** CanvasPresentation…NoSystemMenu (fixed on the ship branch), Scene3DLayer…ParkedRender (order flake),
MemoryBudget…DeadCanvasesAddress (allocator premise, BUGS).

**Facts:** his projects live in Files *On My iPad → PaintApp* (devicectl cannot read it); a recording must rebuild the whole
document (never ask him for files — owner-file-ask-gate). Evidence: ~/PaintWork/dec9-interp-recs (projects/, recordings).
Idle sessions to archive (auto mode refuses archive for main-checkout sessions; he can archive from the sidebar):
local_5b6d548a, local_298c625d, local_40af325d, local_8e152bbe, local_e87ecd61, local_1082982e, local_323ce7ef, local_04bd36ec,
local_8cc480c1. **Keep:** `PaintApp-dec3-s18-base`, `PaintApp-ab-base`, `PaintApp-dec5-hide-base`, `PaintApp-dec7-tools-b5e5`
(5e5bf15a sweep base), `tmp/dec3-order`, `~/PaintWork/release/rel.sh`.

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
