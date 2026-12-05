# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md and the top of TODO.md (CLAUDE.md is already
> loaded); verify `main` equals `origin/main`; follow "Resume here".

## Resume here — December 3, 2026 (night, Toronto)

**Owner ruling (TODO.md top, Dec 3 night): the scheduler and memory manager first.** TODO 18 is the one engineering
item until merged, installed and better than pre-scheduler `5e5bf15a` on every axis (simulator and iPad) with no crash
or memory notice on the iPad. Bug items (20, 2, 3, 3b, 6, 7, 9, red UI tests) get **no worker** until then; afterwards
each is re-checked on the installed build with its test or recording. New AGENTS.md rules today: a regression ships once
(gate assertion per owner-found regression; **no build staged unless the full UI suite passed**), and no fix without
reproducing his failure. Never ask him what a recording holds — read it (TODO 21 makes recordings complete).

**State.** iPad: `5870bc68` installed (TODO 15 Fill, TODO 16 undo deltas). Main `28f13744`+ (TODO 3a merged; docs).
- **TODO 18** — `tmp/dec3-s18` (~/PaintWork/PaintApp-dec3-s18), **read its NOTES.md first**. Per-work memory ledger
  landed (WorkLedger, 3c40f1fe/8d0f0a1c): memory now fine (gate peak 1,137) but the gate is RED on "under HSV every frame
  baked again within 30 s" (33–37 s; was 16 s) — the bake's picture asks are refused because the HSV graded halves +
  live mask + host pictures fill the budget (item 5). PlaybackProbe now logs notices + census. iPad A/B (in §10's
  appendix): base still wins plain bake/frame (+24 %) and steady memory mid-play/scrub; first-scrub block 157 ms on iPad.
  Simulator "dec3-s18-s5" is its. **Dec 4 ~4 am: fifth lead done, head b0d9744e** — gate GREEN twice at 35–55 % idle (pc9/pc10, HSV 16–17 s; base never settled in band), Release fast tier 5,883 green, Mode 1 eraser picture off main, pair-taken stroke UI test. Full UI suite on b0d9744e: 54 red = 35 pre-existing (TODO "Red UI tests"), 7 flaky, 12 branch regressions; LayerOrderUITests Multiply cases red (TODO 20, as before). Sixth lead (head c8456143): 9 of 12 fixed (11 from S5 core 54e3bb79); first ink branch 1045–1061 ms vs base 1075–1083 (MEASURED sim, not slower); Release fast tier green; playcheck green in band. Seventh lead (head bd4d6672): RapidUndo walks 51–63 → 22–34 (stale bakes cancelled on key move, weak layer memos, bake writes BGRA in place), step test split (host vs pair walks, latest wins), EffectSwitchSettle bound behind PAINTAPP_BAKEBOUND; Release fast tier green. **Stroke not on screen after lift** — eighth lead (head 0c080ac1): pre-existing on the branch (red at c8456143 too, quiet machine), three faults: (1) ink host fell back under a stale bake after container reorders — fixed ca4e78a1; (2) host never counted ready while slow Debug walks landed only intermediate renders — fixed 4c8c96a7 (`shownVectorVersion`); (3) the pair arriving mid-stroke dropped ink under the bake — fixed 45910e83 (ninth lead, head a9ab2f21): flicker test 3/3, PlaybackSurface+InkContinuity+RapidUndo 10/10, Release playcheck GREEN at 58–60 % idle, Release fast tier 5,880 green. Second playcheck (orchestrator, v9/pc2.sh): GREEN at 55 % idle start (HSV 17.1 s, app peak 1,129 MiB) — **gate green twice in a row in band on a9ab2f21.** Owed: a look at flicker stroke 5 (peak 0, excluded as barely seen); full UI suite again before merge; Debug needs a rebuild (v9/brun.sh). **Dec 4 night — merge on correctness gates (owner: Mac not assumed quiet; TODO top).** Head b07d7020 (+notes 05c6ed01): re-bake hold (EditCadence), flicker + photo-tip test premises fixed; full UI suite showed no branch regression. The orchestrator runs ~/PaintWork/dec3-s18-evidence/v11/all.sh in the background (playcheck pcA GREEN, pcB, then Release fast tier; results in v11/runs.txt). **If all green: merge tmp/dec3-s18** (delete NOTES.md first, rebase, ff-only), then run the A/B from ~/PaintWork/dec4-ab-prep (edit ab.sh to drop the idle band, interleave, ≥5 samples) — it gates staging, not the merge. **Beside 18:** tmp/dec4-uipremise (21 iPad-9 premise reds; worker finishing), tmp/dec4-inbetween (TODO 40 steps 1–2: engine ported, matches prototype to 0.1 px; a Sonnet worker writes InbetweenEngineLogicTests + pbxproj + fast tier). TODO 40 design final in docs/INTERPOLATION_V2.md; Liquify/Puppet specs final. Worker handoff limit is now 350k (owner, Dec 4). The agent-sessions mod 0.2.0 (auto-archive) needs `/reload-plugins` by the owner. Owner: run overnight until weekly usage runs out (TODO top).
  Gate: pc3/pc4 RED under load (HSV settle 37/33 s), pc5 GREEN quiet (15.1 s). The ledger rarely applies (3–4 waits):
  the job asking for a 95 MiB layer picture already holds memory, so it cannot wait. **Next (NOTES §7): whole-peak
  admission per SCHEDULER.md rule 5** — a job asks for its whole peak once, before holding anything
  (`VectorLayer.swift:7524`, fallback `:6777`); then item 5 (don't hold graded halves + live mask whole during the bake);
  and a 23 MiB grant on main (`PixelOps:652[main]`, rule 2, caller unknown). Release fast tier, A/B, sweep, full UI
  suite not run. For the A/B, base and branch need the same uncommitted notice-counting patch (NOTES).
- **TODO 21 + 21b merged** (`2a1fb19a`, 21b Dec 4; not on the iPad yet: they ship with the next staged build): a
  recording holds the whole scene by reflection, every frame's bake bar, the lasso/Move selection, per-cel element
  counts and the undo stack; read one with `tools/recording-scene.py`. Snapshot main share 0.10 ms flat (MEASURED, sim).
- **TODO 20** paused per the ruling: `tmp/dec3-order` holds red Multiply tests (`LivePairCut.overHost`, b0d95791) and
  BUGS entries; simulator "dec3-order" shut down, kept. Re-check after 18; his stack comes from the next recording.
- `PaintApp-dec3-s18-base` (5e5bf15a) holds an earlier session's uncommitted changes — do not commit or discard.

**Next:** finish 18 (gate twice incl. under load, A/B better everywhere on sim and iPad — warn the owner before a device
run takes over his screen — regression sweep, full UI suite) → merge → full UI suite on main → rel.sh stage → re-check
the paused bug items → then TODO's "Remaining work" list (Liquify, puppet warp are the first features).
Workers run as desktop sessions via the user-level `agent-sessions` mod (not in this repo) when started on a turn the
owner began; otherwise as subagents. A session receives messages only between its turns. Pace on the 5-hour window.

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
