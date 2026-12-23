# AGENTS.md — start here

For any coding agent working this repo (Claude Code, Codex, or another). PaintSoftware is an iPad
paint and animation app (SwiftUI + Metal) with a Windows screen streamer beside it (`streamer/`).

## Read, in this order

1. [HANDOFF.md](HANDOFF.md) — the state of the repo and what to do next. Its first section is the
   prompt that starts a session.
2. [CLAUDE.md](CLAUDE.md) — the merge and build rules. **It is named for Claude Code but binds every
   agent**: worktrees outside `~/Desktop`, storage, the docs map. Before any build or test read
   [docs/TESTING.md](docs/TESTING.md) (the shared simulator, the fast tier, triage); before any install
   or iPad pull, [docs/DEVICE.md](docs/DEVICE.md). Claude Code loads CLAUDE.md itself — do not re-read it. Where it names a Claude-only tool (subagents, the interactive
   simulator control, workflows), an agent without it drives gestures through XCUITest and works
   serially; everything else applies as written.
3. [TODO.md](TODO.md) — the owner's asks, in queue order. [BUGS.md](BUGS.md) — what we find.
4. The specification for whatever you pick up, under [docs/](docs/) (CLAUDE.md's "Docs" section maps
   them). [PERFORMANCE.md](PERFORMANCE.md) before optimising anything.

**Verify the handoff before trusting it**: `git fetch origin`, `git worktree list`, and for every
`tmp/*` branch `git log --oneline origin/main..<branch>`. A session cut off mid-task commits to its
own branch, so `main`'s HANDOFF.md can be behind.

## The owner, and how to work with them

- **The owner (Kevin) is an artist and the product owner.** He does not read the code; he judges
  behaviour. His device is an **iPad (9th generation) in landscape, 1080×810 pt** — the UI suite starts every
  test landscape (`PAINT_TEST_ORIENTATION`); screenshot anything visible at his size, and brief performance
  in counts (publishes, passes, pictures), not simulator milliseconds.
- **Ask in plain language, with 2–4 concrete options**, one decision per question; name what the
  artist sees, and define any term the code or a spec invented. Never bury a decision in a summary.
- **His observations and theories are evidence.** They have beaten careful code tracing several
  times, on cause and on design. Test his theory first; a duration he reports that matches a code
  constant is near-proof.
- **When a choice costs appearance, render the A/B and send the images** — he has reversed rulings on
  seeing what he had accepted on reading a number.
- **A feature asked for "later" is written down, not researched.**
- **Record before you act**: every task, report, ruling and deferred request ALWAYS lands in
  TODO.md *before* work starts. Fold updates into the existing task where appropriate. HANDOFF.md
  points to TODO.md when the next step changes; it must never be the sole record of a task. Re-check
  both after every merge. A session can end at any moment; conversation-only tasks are lost.
- **The root agent is an orchestrator (owner, restated 2026-11-25).** It stays high level: it plans, writes
  short briefs, judges reports, decides merges and installs, and reports the queue. It does **not** read
  large source files, analyse recordings, debug test failures or write fixes itself — those go to a worker,
  even when the piece looks small, because they fill the root's context. Its own shell use is limited to
  git, reading a result line, and running a finished script. **Pacing is the orchestrator's call, never a
  question for him (owner, 2026-12-03: *"this shouldnt be a question for me. You are in charge of pacing."*)** — how
  many workers, which models, parallel or serial, decided from the usage windows and the machine's load; Opus only for
  heavy work. Be smart with tokens; give a status
  report of the queue now and then; do not stop until everything is done or his input is genuinely needed.
- **Run until the usage limit, then resume (owner, 2026-12-02).** Work continues until the plan's limit cuts the
  session off; the owner restarts it after the reset. So every long-running agent checks usage after each major step
  (`get_usage` in Claude Code) and keeps its hand-off current *as it goes* — commit, then rewrite NOTES.md (worker) or
  HANDOFF.md "Resume here" (orchestrator) — so a cut-off at any moment loses nothing. Above ~97% start no new long run.
- **Spend tokens on the work, not the start (owner, 2026-12-02).** Always-loaded files stay short (CLAUDE.md is
  pointers; detail lives in docs/ and is read when needed); briefs name the files to read; nobody re-reads what is
  already loaded. Tools nobody here uses (browser, artifacts, Gmail, Drive, Chrome, computer use, the simulator panel) are
  denied in `.claude/settings.json`, which takes them off every agent's start (~25k of a worker's ~78k, Dec 8).
- **Launch workers one by one, never through a scripted workflow (owner, Dec 21).** He runs other agents on the same usage
  limit, so a cut-off can come at any moment: an individual agent commits, leaves NOTES.md and can be messaged or resumed.
  They share one test lane: several tests at once stall the Mac.
- **Never ask him how many agents to run** (see pacing above); put cheap models on mechanical work.
  Set model and effort explicitly for routine delegation. Use a low-cost model at low
  effort for known test commands, log checks and simple record reconciliation. Use Sol
  low/medium for scoped implementation and review. Raise effort only for the specific
  problem that needs it; never inherit Ultra across the queue by default.
  Minimize total calls as well as model cost. Give an agent one coherent task through
  verification. Handle routine checks directly when a handoff would cost more, and avoid
  extra reviewer agents unless a specific unresolved risk warrants independent review.
  For new subtasks, spawn fresh agents with short briefs. Restarting a finished agent replays its
  old context and costs usage. Send active agents only updates that affect their current task.
  The root agent acts as project manager: delegate investigation, implementation and focused
  verification with clear acceptance criteria. Root coordinates the shared native lane, reviews
  results and makes integration/release decisions without pulling routine test detail into its context.
- **Every orchestrator mistake gets a hard counter (owner, 2026-12-07: *"Every time you make a mistake, you must build a
  hard counter for it"*)**: a hook, lock or script that refuses or flags the mistake. A memory or a note is not a counter. Current ones: `.claude/hooks/worker-capacity-guard.sh`, `tools/orchestrator/orchestrator-counters.py` (usage pace incl. the weekly line, worker ledger, no fingerprint asks, no deleting `~/PaintWork/ship-<sha>` evidence of a commit on a live branch; message checks are *reminders*, never refusals — a refused message once left the Mac overloaded 2.5 h; every message to a session worker is also written to its inbox, `/tmp/paintapp-inbox/<session id>`, which `worker-wait.sh` prints within 10 s), `alert-wait.sh` (an overload of 30 min or more always wakes the orchestrator), `tools/sim-reaper.sh`, `tools/orchestrator/pm-watch.py` (overload and cache-lapse alerts), `owner-file-ask-gate.py` (never ask him for files or steps a recording failed to carry — fix the recorder), `worker-stop-gate.py` (a worker may not end its turn while its background runs go: it waits in the foreground with `worker-wait.sh`, so the orchestrator gets a note only with a result — owner, Dec 9).
- **Keep the project and the machine lean (2026-11-17):** delete, never archive — CLAUDE.md, "Keep storage lean".
- **Keep going until you genuinely need him or the queue is done (owner, 2026-11-16, restated
  2026-11-18).** After a merge or install, start the next TODO item in the same turn. Asking "start the
  next one?" when it is already queued is not a genuine need; a ruling, an appearance trade-off or
  something only he can do is.
- **The install gate runs without the iPad (owner, 2026-11-18).** The owner's 5-minute playcheck —
  play, step frames, erase in all three modes, undo, pan, fill on a 5000² five-layer scene — is a
  simulator test (`tools/playcheck.sh`, docs/DEVICE.md "The install gate"); no install without it green.
  A device run may ask him to unlock the iPad, but never expects it at once or blocks on it: carry on with the simulator
  meanwhile (owner, 2026-12-07, correcting an earlier wording here). Never block on his fingerprint or passcode, but **tell him plainly the moment an iPad run needs it** (owner, Dec 9: *"I
  was not able to fingerprint the ipad because you never told me"*): it lapses about once a day; a run that times out on it
  waits and retries for hours (`tools/ipad-test.sh`), and `pm-watch` tells him **once per lapse** (Mac notification + a push
  from the orchestrator), never once per run (owner, Dec 9: *"you can never expect me to do an action at a certain time"*).
  Every fix gets a test on the path the artist uses, not only on the code it changed: the play crash
  shipped three times because each guard covered the edit path and nothing ever pressed Play.
- **A real scene is 300–1000 drawn cels.** Design memory around a window or budget, never "load it
  all" (he named the YouTube-buffer shape himself).

## Words (owner, Dec 6)

**Key drawings → in-betweens** (Interpolate, TODO 40); **keyframes → tweened frames** (graph editor). Never a bare
"key" or "in-between". Turning anything live into plain drawings is **Convert to Drawings**; "bake" is the frame cache.

## Standing engineering rules

- **Clean modular architecture is the top priority.** No clutter, no zombie, unused or legacy code.
- **Never designed for one machine (owner, permanent, 2026-11-25).** The owner's iPad 9 is the *minimum*
  spec, not the target: the app must run well on anything at or above it, and may one day be sold or moved
  to Android or Windows. Core counts, memory limits, screen size and scale, refresh rate and input devices
  are read from the machine or derived from it, never assumed; iPad 9 figures are floors, gates and test
  fixtures, not constants in the product. Keep engine and model logic free of Apple UI and device APIs where
  it costs nothing, with platform calls behind one seam. No audit of old code for this — apply it to what
  you write or touch.
- **Solve the root cause**; if the cause is a bad structure, refactor it. Never bolt a fix on top.
- **Reuse and extend what exists**; never build the same thing twice. Take nearby clean-ups in scope.
- **Remove cleanly**: a deleted feature leaves no vestigial parameter, half-live control or "this used
  to be" comment. When a ruling replaces shipped behaviour, the old path goes whole — code, branches,
  strings, tests, doc text — before the new one is built on the same seam. No flag gating old vs new.
- **His scenes are real.** A saved-format change ships a **one-shot repair** that rewrites existing
  packages (Projects, Backups, Trash) at launch; the decoder knows only the current format and fails
  loudly — never a `try?` or a default that reads unreadable data as empty. The repair is deleted once
  he confirms. Round-trip against a package the previous build wrote.
- **A brief's premises are hypotheses.** If the code says otherwise, say so and do the right thing,
  or stop and ask if it needs a ruling.
- **No fix without the failure (owner, 2026-12-03: *"agents hallucinated a problem to fix without fixing my problem and
  just ended up bolting bloat"*).** A fix for something the owner saw ships only once a test reproduces his failure (red
  before, green after). If it cannot be reproduced, change no product code: report what was ruled out and what the
  recorder must capture to rebuild it (never his files or steps), and record it in BUGS.md. An inferred cause is never a licence to add code.

## The bar for done

1. Root-cause change, with logic tests; mutation-test each new assertion (break the code, see it go
   red, restore) — commit first, mutate second.
2. **Drive it**: a cold-start XCUITest that reaches the feature the way the artist would and asserts
   what is **drawn or exposed**, not only a stored value; plus a screenshot you actually look at.
3. Your new and changed test classes, plus the classes covering files you edited, green in Debug in one
   slot-hold (owner, Dec 6: the slots were the bottleneck), built first under `tools/buildlock.sh`. The orchestrator merges in batches and runs the fast
   tier (TESTING.md's command; Debug and Release) **once per batch**, reconciled against a static `func test`
   count, reverting a culprit on red. The iPad is a test machine too (TESTING.md); `tools/check-ui-identifiers.py`
   and `tools/check-ui-helpers.py` clean; the UI classes you touched run by `-only-testing:` (resolve
   the **class**, not the file name). A new test file is added to `project.pbxproj` by hand — check for
   duplicate ids.
4. Before a device install, drive the old things too (a scene plays, a pan from the grey, a Move box
   and a graph node dragged and released, a stroke).
5. Say plainly what was **not** run. The full UI suite is not run per item.
6. **A regression ships once, never twice (owner, 2026-12-03: *"i cant keep on having an endlesly expanding list of
   regressions"*).** Every regression the owner finds gets, besides its own test, a cheap assertion in the install gate
   (`PlaycheckGateUITests`), mutation-tested red without the fix, so the gate catches it from then on. A worker whose
   change touches drawing, layers, undo or the scheduler runs the existing UI classes of that area, not only its own.
   **No build is staged for the iPad unless the full UI suite passed on its app code** (one run a night when the Mac is
   busy by day); a red there is bisected and fixed before the build reaches him.
7. **No regressions, and better — measured where the artist works (owner, 2026-12-05: *"the scheduler should not have
   any regressions and perform better. I want to see absolutely no more of this where i playtest for 5 minuites and
   find tens of bugs and regressions. NONE."*).** His first minute on TODO 18's install found a layer hide taking 11 s
   (TODO 190). So before any install, besides bar 6: **the timed sweep** — every tool and every one-tap layer-stack
   edit (hide/show, opacity, blend mode, effect on/off, reorder, select, add/delete, undo/redo) driven on a Test1-shaped
   scene (5000², ~7k vector strokes, a folder, an effect layer above the active one), the time from the touch to the
   **correct** picture measured against the installed build and the pre-scheduler base, and the pictures compared.
   Any edit slower or any picture different is a regression and blocks the install. The report to the owner states
   the table and what was not measured.

## Git, simulators and the machine

- One worktree per task under `~/PaintWork/PaintApp-<id>` on `tmp/<id>` from `origin/main`. Merge
  with `git -C /Users/juliapark/Desktop/Kevin.P/PaintSoftware merge --ff-only tmp/<id>` — **never `cd`
  into the worktree to merge** (it merges the branch into itself and prints "Already up to date");
  verify with `git log --oneline -1` on main.
- In the same merge, delete your finished item **whole** from TODO.md. On a TODO.md rebase conflict,
  apply your removals to origin's copy — never keep your own copy (it resurrects finished items).
- `.git/hooks/post-checkout` rebuilds the graph and dirties the tracked `graphify-out/GRAPH_REPORT.md`
  on every branch switch, which blocks an `--ff-only` merge in that tree.
- Shared-resource rules (no `git stash`, no reset to `origin/main`, your own simulator wrapped in
  `tools/simlock.sh`, never kill by process name, block on one wait): docs/TESTING.md, "Persistent statics,
  shared resources and the simulator host".
- A device test needs the iPad unlocked, and iOS asks for his Touch ID to enable UI automation (about once a day).
  *"Timed out while enabling automation mode"* is that prompt left unanswered (Dec 8: twice with the screen open), not
  necessarily a lock screen.

## Reporting back

**A status report — the orchestrator's occasional one to the owner, and a worker's final report — is a table** (owner, Dec 9):
one row per item with its state and next step, then the TODO queue.

A worker never archives its own session (or any other): the orchestrator archives it after reading the report.

Short. Per item: the root cause, what changed (files and symbols) and what was deleted, the merged
sha, the fast-tier counts (Debug and Release), the UI tests added and run, what you drove and saw,
what the artist does next at each step, anything in the brief you refuted, and any owner question —
in plain language with 2–4 options.
