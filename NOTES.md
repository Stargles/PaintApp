# dec7-reorder worker notes (tmp/dec7-reorder, ~/PaintWork/PaintApp-dec7-reorder) — successor's own

## 1. Goal and done-bar
Reorder and effect-off (shown + settled) and blend-multiply settled no slower than the pre-scheduler base 5e5bf15a in
HideSceneUITests (Release, interleaved A/B, idle >= 20 % at each start, >= 2 pairs a side), pictures correct (`wrong 0`).
Also: pins are walk counts, each mutation-checked; one Debug gate of own + touched classes, once
(`-parallel-testing-enabled NO`, executed = static, never the full tier, no re-run after rebase); one playcheck GREEN
(simulator side; never install on or touch the iPad for it); pbxproj duplicate-id check (TESTING.md), `plutil -lint`,
`python3 tools/check-scheduling-seam.py`; PERFORMANCE §40 pruned to the result, every figure MEASURED/INFERRED with
idle; rebase on origin/main last. Do not merge (the orchestrator merges). Delete this file and commit before done.

## 2. State
- Branch tmp/dec7-reorder, tip = this notes commit on d231b6ee, base origin/main d2adfd87 (origin has moved since:
  rebase last). Not pushed. Tree clean.
- **PAUSED Dec 7 ~22:15 by the orchestrator** (Mac capped at three workers after the overload). Nothing running: my
  queued Release builds (predecessor's PID 3632, my 6359 and 52107) were all killed while still waiting for the slot —
  none compiled. **No Mac Release timing was taken tonight; any Mac Release figure from Dec 7 evening is void:
  overloaded Mac (0–8 % idle, five Release builds queued for one slot).**
- build/DD-Release holds an old/partial product, NOT the tip: do not run ab.sh against it.
- build/DerivedData (Debug) is built at d231b6ee (pins green there).
- Own simulator B2A46805-6212-480B-80A0-5083ADF64CA8 (delete at the end). Evidence ~/PaintWork/dec7-reorder-evidence
  (base-products/ = 5e5bf15a + HideScene graft, Release, simulator; ab.sh; pins.sh TAG= SEL=).
- **Pins, Debug, green on d231b6ee (MEASURED Dec 7 20:03):**
  - MemoryBudgetLogicTests.testTheShownFramesPicturesOutlastAnotherFramesSoTheNextEditWalksNothing — M1 keep a no-op: red, 4 walks (predecessor).
  - FrameBakerLogicTests.testABakeShortOfRoomBesideTheKeptPicturesStillBakesEveryFrame — M2 no valve: red, frame 0 never baked (predecessor).
  - MemoryBudgetLogicTests.testABackgroundPictureSettlesAsBackgroundWorkAndLeavesTheShownFramesPictures (new, d231b6ee) —
    M3 `VectorRenderCache.noteRendered` settles as `.answer` again: red at its last assertion, walks 1 ≠ 0, premises held
    (MEASURED Dec 7 20:06, evidence/mut-settle.log).
- Not done: the tip's HideScene measurement, the A/B, Debug gate, playcheck, pbxproj/plutil/seam checks, §40, rebase.

## 3. Decisions and why
- Cause (INFERRED from batch5 sweep counts, not yet proven at 5000²): HideScene is 3 frames × 4 layers; each edit dirties
  all three; the bake of frames 0/2 evicts the frame on screen's unpinned leaf memos; the next edit's pair re-walks them
  (effect-off's pair walked 4, reorder 2, blend-multiply's bake 5).
- Fix: `VectorRenderCache.keepForTheNextAnswer(shown)` (.soon rank 0, R2/R3 cannot take), from
  `FrameBaker.letGoOfPicturesNobodyWants` (bake lands, playhead moves, play toggles); nothing kept while playing.
- Valve: `FrameBaker.finish` `.deferred` for a frame != current releases the keep (else frame 0 starves: M2).
  Reason: §40's `.soon`-only experiment had 240–253 refusals against 15–26 and reorder never settled.
- `MemoryBudget.settle(keeping:as:)`: `noteRendered` settles as `JobClass.current`, so a bake's memo never settles as an
  answer (an answer may take `.soon`). Pinned by M3.
- **Orchestrator, Dec 7 22:15: when resumed, the reorder A/B runs on the iPad via `tools/ipad-test.sh`** (not the Mac).

## 4. Dead ends
- FrameBaker fixture "kept pictures survive another frame's bake": not discriminating (fixed = unfixed at rooms 6–9)
  — the bake asks two frames of room up front, is deferred, the valve fires (predecessor).
- Stating kept memos dear (`comesBack` huge) instead of `.soon`: no effect in the fixture (predecessor).
- Queuing a Release build on the Mac tonight: the Release slot is a 1 s poll race among up to five waiters, not FIFO;
  mine waited 2 h without it.

## 5. Live hypotheses and open problems
- UNMEASURED: whether the keep holds at 5000². Risk: the valve fires on every bake (budget too tight beside ~4×95 MiB
  kept), so the keep is released each time and the next edit walks 4 again. Read `tdb` (its `r` = deferrals),
  `budget:` and `refusedBy:` in each HIDESCENE line.
- On the iPad 9 the kept ~95 MiB × 4 is a larger share of a smaller budget: INFERRED more deferrals there.
- Whether ipad-test.sh can run HideSceneUITests: TESTING.md (Dec 7) says UI classes do not run on the iPad yet
  (`IPADTEST_ALLOW_UI=1` kills the `.tests` app at launch, BUGS.md). Ask the orchestrator how the iPad A/B is meant to run
  (a bench logic class instead?) before building anything for it.

## 6. Gotchas
- Never mutate while a build of the same tree runs (a queued one counts: it compiles whatever is there when it gets the slot).
- zsh: `${=VAR}` to word-split. FrameBaker tests need `baker.noteDocumentChanged()` before drain; ring default `.soon`.
- A harness background task can be killed from outside (exit 144 here was the orchestrator cutting load).
- simlock shuts the test's simulator down after a run unless SIMLOCK_KEEP_BOOTED=1.

## 7. Next step
On resume, ask the orchestrator (one line) how the iPad A/B is to run given UI classes do not run there yet; then
measure the tip's effect-off/reorder/blend-multiply walks before writing more code. On the Mac, only when it is quiet
and the orchestrator allows: Release build under buildlock, then `ROUNDS=1 ORDER=T zsh ~/PaintWork/dec7-reorder-evidence/ab.sh`.
