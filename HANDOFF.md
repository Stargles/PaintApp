# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 7, 2026 (~9:45 pm Toronto, Dec 6)

**Pacing (owner).** Pace on the 5-hour window only: ~95 % at each reset until **Wed Dec 9, 4 pm Toronto**. The weekly limit
is not a stop. When it hits, the owner spends a banked reset and restarts this session. Never stop starting workers because
the weekly limit is near.

**Merged since Dec 6 noon** (main 61406d27+):
- seam fix (`Scheduler.fanOut`)
- 3D E4 (Metal backend, PERFORMANCE §41)
- H2 (HandFit)
- film F2 (Apple media), F3 (sound transport) and F4a (shot sound: model, import, play, recorder)
- Liquify L4–L6 (TODO 11)
- the type-check split for two slow test expressions
- buildlock: one Release slot and one Debug slot

The Release fast tier on 1cb8f3a6 passed 6095 of 6100 (4 skipped). The one red was a load flake, logged in BUGS. **No
fast tier has run since F3, F4a and Liquify merged: run one batch (Release, `ONLY_ACTIVE_ARCH=YES`) before the next
install.** Liquify's playcheck was red under load (HSV re-bake 56.6 s against a 30 s limit); rerun it before any install.

**Workers running (Agent tool subagents; each writes NOTES.md in its worktree if cut off):**
- TODO 190, `tmp/dec6-pair`: fixing effect-off minting 2–3 pairs (walks 6 > 4). The branch beats main on every shown time.
  Merge when HideScene holds the bound every run.
- TODO 192 bake wins, `tmp/dec6-bakewins` (57ae0cd1): NOT mergeable.
  - Built: the bake yields at every chunk; a test pins it, and its mutation is red.
  - What fails: HideScene's one-tap edits are worse on the branch, with 5–8 never-shown edits against 0–1 on base,
    under load.
  - Lead: win 1 hands the strips all of `roomForLaterWork`, so the layer memos don't stand and each strip re-walks the
    layer (§39.1 item 6). `sample` showed the bake walking, not parked.
  - **Next:** a walk-count logic test, which is load-independent. Prove or kill the lead, fix it, then do one quiet A/B
    on the iPad.
  - NOTES.md, the base worktree, simulator BB3234C2 and ~/PaintWork/dec6-bakewins-evidence are kept for the successor.
- Liquify L7 **merged** (fa7cb638): vector strokes, vector eraser and a second Liquify allowed during the lift. The lift
  copies only its tiles (5000² warm 43–50 ms vs 68–112 before; 5000²/2048² ≈ 1). The warp engine is warmed at launch
  (first lift 82–106 ms vs up to 1 s). No fast tier yet covers F3, F4a, Liquify L4–L7: run one before any install.
- Film F4b, `tmp/dec7-f4b` (33c6ad83): built and gated, 372 run = 372 static. 2 setup reds passed alone. Mutations NOT
  run; script and batches A/B are in the branch's NOTES.md. The orchestrator runs them, deletes NOTES.md, rebuilds the
  rebased tip and merges. Screenshot: ~/PaintWork/dec7-f4b-evidence/.
- 3D A1 `tmp/dec7-a1` (c0a0317c): cold-start UI test green. Owner pictures are in ~/PaintWork/dec7-a1-evidence/.
- simlock/buildlock: a killed waiter now exits (889041c8).
- 3D A1, `tmp/dec7-a1`: built and gated (316/316 Debug, six mutations red); a cold-start UI test and screenshots for the
  owner are being added. **Merge after 190**, as §10's row requires.
- Move lift/set-down off main, `tmp/dec7-movelift` (d048ab16): handed off at weekly 99 %. NOTES.md in the worktree lists
  four test fixes, then the UI class, mutations, and a rebase onto L7. Merge after L7.

**Owner rulings Dec 6–7** (in TODO):
- Liquify lift allows vector strokes and a second Liquify.
- An edit's latency scales with its area, never the canvas.
- `.soon` declined.
- Lip sync (195) on hold for his research.
- The iPad tier needs the iPad unlocked and awake, and possibly Developer → Enable UI Automation. `tmp/dec6-ipadtest`
  (6bc2a856) is not merged until one iPad run passes.

**Next:**
- F6, once 190 merges and the viewport ruling is made.
- V2, after bakewins (StripedComposite).
- 3D A2.
- Move lift/set-down (BUGS).
- F7 and later.
- The paused bugs 2, 3, 3b, 6, 7, 9, after the install.

**Keep (do not touch):**
- `PaintApp-dec3-s18-base`: an earlier session's uncommitted changes.
- `PaintApp-ab-base`, `~/PaintWork/dec4-ab-prep` and `PaintApp-dec5-hide-base` (5e5bf15a): pre-scheduler bases for the
  sweep.
- `tmp/dec3-order`: TODO 20's red tests.
- `~/PaintWork/dec5-hide-evidence`: BUGS.md cites it.

Release staging is `~/PaintWork/release/rel.sh`; make `~/PaintWork/PaintApp-rel` at the commit first.

## How to work (owner rulings, 2026-11-27)

- Global rules in `~/.claude/CLAUDE.md` bind every session: pace against the 5-hour window only;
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
