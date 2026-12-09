**Every agent starts at [AGENTS.md](AGENTS.md)** — the read order, the owner's working agreements, the
standing engineering rules and the bar for done, tool-neutral. This file is the merge and build rules plus
pointers to the test and device detail ([docs/TESTING.md](docs/TESTING.md), [docs/DEVICE.md](docs/DEVICE.md)); all
three bind every agent, not only Claude Code.

# Multi-Session Protocol

Multiple sessions work this repo concurrently, each in its own worktree. Never edit `main` directly.
Assume the tree has moved — `git fetch` before trusting what you remember.

```bash
git fetch origin
git worktree add ../PaintApp-<id> -b tmp/<id> origin/main   # <id> = short descriptive slug
```

Finish and merge (build/test first, or say you couldn't):

```bash
git fetch origin && git rebase origin/main
M=/Users/juliapark/Desktop/Kevin.P/PaintSoftware   # the main worktree; never merge from your own
git -C "$M" merge --ff-only tmp/<id> && git -C "$M" push origin main
git -C "$M" worktree remove ~/PaintWork/PaintApp-<id> && git -C "$M" branch -d tmp/<id>
```
If `--ff-only` fails, rebase again — don't force-push, don't merge-commit. Append one line to
[SESSION_LOG.md](SESSION_LOG.md): `Session N — YYYY-MM-DD: <what changed>`, and drop the oldest so only
the last five remain.

**Real time is a requirement (owner, 2026-11-17).** Every piece of work follows
[docs/SCHEDULER.md](docs/SCHEDULER.md): main never waits and never does canvas-sized work, a touch
outranks everything, stale work is cancelled. A change that breaks a rule there is not done.

**Machine-independent is a requirement (owner, 2026-11-25).** The iPad 9 is the minimum spec, never the
design target: read limits from the machine. See AGENTS.md's standing engineering rules.

## Build and test

**Build from a worktree outside `~/Desktop`.** `actool` cannot read the Desktop folder on macOS 26.5.2
(*"currentDirectoryPath is unexpectedly nil … Operation not permitted"*, `BUILD FAILED` before a line
compiles). Until the owner grants Xcode access (Privacy & Security → Files and Folders / Full Disk
Access), make worktrees under `~/PaintWork/PaintApp-<id>`; merges still run from the main worktree, which
needs no build. Bash tool calls that run `xcodebuild` need the sandbox disabled.

Xcode is at `/Applications/Xcode.app`; `xcodebuild`/`xcrun` are on PATH. Metal shaders need the toolchain
once: `xcodebuild -downloadComponent MetalToolchain`.

**Keep storage lean — delete, do not archive (owner, 2026-11-17).** When a task merges, delete its
worktree, branch, simulator and any evidence, xcresults, logs and device builds it no longer needs; no
archive bundles — `git log` and origin are the history. Keep only what an open TODO item cites, and the one
installed device build `resign_state` names. Evidence goes in one folder per task under `~/PaintWork`
(never loose files in its root), deleted when the item closes. Never touch the owner's artwork, the iPad,
or another live session's worktree or simulator (the sim reaper's idle shutdowns excepted, docs/TESTING.md). Aim for 10 GiB free; stop starting runs below 5 GiB.


**The detail lives in two files; read the one you need, whole, before that work (it binds as if it were here):**
- [docs/TESTING.md](docs/TESTING.md) — before any build or test run: tiers and the fast-tier command, your own
  simulator and `tools/simlock.sh`, reading counts from the xcresult, triaging a red XCUITest, the shared-resource
  traps (UDID, `git stash`, killing by name), "drive it", and the pbxproj duplicate-id check.
- [docs/DEVICE.md](docs/DEVICE.md) — before any install, iPad pull or Windows work: the install gate
  (`tools/playcheck.sh`), the deploy and signing steps, auto-resign, pulling recordings, the streamer laptop.

## graphify

Prefer over raw grep for orienting.
```bash
graphify update .              # refresh (AST-only, no API cost) — after code changes
graphify query "<question>" ; graphify path "<A>" "<B>" ; graphify explain "<concept>"
```
[graphify-out/GRAPH_REPORT.md](graphify-out/GRAPH_REPORT.md) is tracked; `graph.json`/`graph.html` and
dated snapshot folders are gitignored. Commit a refreshed report when you refresh the graph. A
`PreToolUse` hook ([.claude/hooks/graphify-guard.sh](.claude/hooks/graphify-guard.sh)) nudges toward it;
it resolves `graphify` from PATH and fails open.

## Docs

**An in-app recording is the bug report — read it with `tools/recording-scene.py <file>`** (build, machine, every
layer-stack snapshot, per-cel element counts, the timeline's bake bar, the loop and Move selection, the undo steps,
canvas presentation, notices, memory refusals) and `tools/recording2xcuitest.py` (touches). The
scene is derived from the model by reflection (`Debug/SceneRecording.swift`): a property added to a layer, folder, cel,
effect, mask or tool is recorded with no edit there, and `SceneRecordingLogicTests` fails on a stored property, a new
class-typed (pixel) property or a `ProjectManifest` field it does not hold. Never ask the owner what a recording
should have said — extend what it records.

[HANDOFF.md](HANDOFF.md) is **both the state of the repo and the prompt that starts the next session** —
its first section is the paste block. Keep it one file; rewrite the paste block when you close a pass, do
not append. [TODO.md](TODO.md) is **the owner's asks, live** — record them when they arrive, delete them
when done and merged; [BUGS.md](BUGS.md) is what *we* find. **At most three items in flight at once**,
unless the extras need no simulator. TODO's **"Later"** items (28), (30)–(32) each need a design conversation
with the owner before they start.

Specs under [docs/](docs/) — read a spec's rulings rather than re-deriving them, and prune docs rather than
appending status:

- [MEMORY_AUDIT.md](docs/MEMORY_AUDIT.md) — TODO 10: every memory consumer, its bound, spill path and fix shape (Dec 9, static).
- [TEST_OVERHAUL.md](docs/TEST_OVERHAUL.md) — the test/simulator overhaul: inventory, where the time and compile memory go, the ten-step plan and four owner questions (Dec 9, audit).
- [RENDER.md](docs/RENDER.md) — background baker, on-disk frame store, export (sixteen rulings in §2;
  the knob is the truth, §2.12: a frame that doesn't fit the budget is composited in strips at full size,
  §3.8, `Engine/StripedComposite.swift`, never smaller). **Trap (§3.8): `PixelOps.RasterizeKey`, `MaskResolver.CacheKey` and
  `MetalCompositor`'s `UploadCache.Key` are keyed on the buffer's *size*, so compositing the same content
  into two equally sized buffers collides and returns the first one's pixels.** Memory audit:
  PERFORMANCE.md §13.
- [KEYFRAMES.md](docs/KEYFRAMES.md) — keyframe animation (thirty rulings §2, build order §8; §2.1, §2.23,
  §2.24, §2.28's closing rule superseded and kept). A keyframe is a bare mark; marks ∪ channel keys is
  computed by one accessor, never stored twice; bake is an authoring feature, never a performance
  instruction; `keyframeMarks` is the only storage for §2.26's first step so it stays; posed ink is baked in
  rest space (`StrokeDistort.rest`) and `PixelOps.RasterizeKey` / `LayerContentVersion` carry
  `DerivedCelContent.identity`; a transform key stores a quad; §2.16's Move half stays declined (TODO 37).
- [EFFECT_BACKDROP.md](docs/EFFECT_BACKDROP.md) — what an adjustment layer grades (§6 build order).
  Grading paper makes the composite opaque, and filling paper destroys the alpha Outline/Sobel/Bloom read —
  hence their ink-only input choice.
- [LASSO_FILL.md](docs/LASSO_FILL.md) — the lasso fill algorithm and edge cases.
- [LASSO_MOVE.md](docs/LASSO_MOVE.md) — lasso *move*. **§5 holds thirty-four owner rulings; read it, do
  not re-litigate** (selection by centre line, split strokes become two, one undo step per nudge,
  membership belongs to the selection, on-screen meaning on every frame — `activeVectorMoveTarget`'s
  `celPoseIsResting` refusal is gone — open lasso acts as closed, Freeform stretch scales ink by
  `sqrt(|det|)`).
- [CANVAS_RESIZE.md](docs/CANVAS_RESIZE.md) — TODO (9). Read §0: `setCanvasPadding` is already a
  whole-document crop/expand and `VectorCanvas.mapping(_:throughSimilarity:)` the exact vector scaler.
- [LAYER_TRANSFORM.md](docs/LAYER_TRANSFORM.md) — `VectorCanvas._transform` (adopt with changes).
  **Not the same feature as** [TRANSFORM_LAYER.md](docs/TRANSFORM_LAYER.md), the transformation
  `LayerKind` and its five modes (shipped).
- [LIQUIFY.md](docs/LIQUIFY.md) — TODO 11: real-time Liquify and the 100 % grab; builds `Engine/Warp/` (inverse
  map + one resample kernel), shared with Puppet. Three owner questions open (§10).
- [PUPPET_WARP.md](docs/PUPPET_WARP.md) — TODO 12: the Puppet Move mode; one ARAP loop (`ARAPSolve`), pins as data
  rows, pixels and points through Liquify's warp stage. Five owner questions open (§8).
- [INTERPOLATION_V2.md](docs/INTERPOLATION_V2.md) — TODO 40's new engine ("matched lines"; owner rulings R1–R7 in §12;
  build order §7). It replaces [VECTOR_INTERPOLATION.md](docs/VECTOR_INTERPOLATION.md)'s engine, groups and guides; [SCHEDULER.md](docs/SCHEDULER.md) / [SCHEDULER_DESIGN.md](docs/SCHEDULER_DESIGN.md) — the
  real-time rules and build order; [STREAM.md](docs/STREAM.md); [RESIGN.md](docs/RESIGN.md);
  [BRUSH.md](docs/BRUSH.md); [ARCHITECTURE_REVIEW.md](docs/ARCHITECTURE_REVIEW.md);
  [BRUSH_ENGINE_EXTENSIBILITY.md](docs/BRUSH_ENGINE_EXTENSIBILITY.md) and
  [REFACTOR_BASELINE.md](docs/REFACTOR_BASELINE.md) (reference).
- [README.md](README.md) — the app and its architecture. [PERFORMANCE.md](PERFORMANCE.md) — ranked
  optimisation programme, work ruled not worth doing, every figure's provenance: read it before optimising
  anything and label any number you add MEASURED or INFERRED.
