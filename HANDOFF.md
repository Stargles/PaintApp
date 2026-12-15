# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Orchestrator state — read first after a compaction (Dec 11, ~3:40 am Toronto)

**Start-up:** read AGENTS.md, this section, memory (pm_rules, pacing, release_gate, owner_authority, env_traps); run
`get_usage` and `tools/orchestrator/orchestrator-counters.py ledger`; append your session id to
/tmp/paintapp-orchestrator-session; re-arm `alert-wait.sh` in the background (≤ 45 min). Machine counters:
`worker-capacity-guard` (≤ 3 trees building/testing, sims ≤ slots, load, memory, disk), `tools/sim-reaper.sh`
(`kill -0 $(cat /tmp/paintapp-sim-reaper.pid)`), `pm-watch.py` (alerts; SIGKILLs simulator media analysis).
**Dec 14 evening (owner: "stop after these two agents finish").** His Dec 13–14 iPad findings merged in one batch (flicker
under a layer above; Move corners hold the corner across; Move bar Duplicate/Clear) — not installed; his iPad check pending
(TODO, "Owner, Dec 13–14"). No worker running. The Dec 11 queue below is unchanged and still next: test-loop overhaul step 2 →
interpolation → testO4 merge → V5. Recordings ~/PaintWork/dec14-flicker (kept while the TODO item is open).
**State at hand-off (Dec 11 ~3:40 am; the owner ended the session to save usage).** No worker is running; no alert-wait
is armed (re-arm it). pm-watch and the sim reaper keep running.
- **Shipped:** 2a190970 installed on the iPad 3:15 am, past the full gate (evidence ~/PaintWork/ship-2a190970; main
  e84295da carries the same app; ~/PaintApp ref `installed-2a190970` pins it). The owner's check is pending: anything he
  catches goes first (TODO, top "Shipped" item).
- **Next, in order (TODO):** (1) the owner's test-loop ask (Dec 11): TEST_OVERHAUL step 2 (timed classes off the
  simulator, iPad only) → the gate rule (one full UI run per ship; a red's fix proven by its class + the classes covering the
  diff) → step 6 → step 9, plus a sweep baseline that runs on the iPad (5e5bf15a runs out of memory there; a failed iPad
  run costs the owner a fingerprint). (2) Interpolation (TODO 40, Opus high, judge by eye, A/B images before merge).
  (3) testO4 merge (fast tier Debug+Release). Then the queue below.
- **Pace:** weekly 31 % at 00:15 Dec 11 (line ~28 %; reset Wed Dec 16 4 pm). The hook refuses new workers over the line;
  the owner overrides with words — write them into ~/PaintWork/.state/owner-go (one start, 30 min).
- **Xcode sign-outs (5th, Dec 7):** pm-watch now raises OWNERSTEP on a resigner FAIL and, the moment the account list
  empties, writes every process to ~/PaintWork/.state/xcode-signout-<time>.txt — read it first next time (docs/RESIGN.md).
- **Workers:** brief long waits as four worker-wait calls per message (one context re-read per ~36 min).
- **Dec 10 lessons:** a locked iPad now waits (tools/ipad-test.sh); evidence under ship-<sha> is guarded while its branch
  lives; never relay a worker's claim unchecked (the Xcode claim and the gate change were both verified before acting).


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
