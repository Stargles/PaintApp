# Testing — build, run, read and triage

Moved verbatim from CLAUDE.md (Dec 2, 2026) so a session that does not run tests does not load it. **It binds every
agent that builds or runs a test**: read it whole before your first `xcodebuild`.

# Tiers

**Who runs what (owner, Dec 6–7: the Mac is the bottleneck — 8 cores, 16 GiB).**
- **A worker** builds Debug under `tools/buildlock.sh` and runs, once, under `tools/simlock.sh` with
  `-parallel-testing-enabled NO`: its new and changed classes plus the classes that cover the files it edited (and
  HistoryNotice/CanvasLayerFilter/CanvasPresentation/SceneRecording LogicTests when it adds labels, views, overlays or
  model fields). Release only for a timing bench. **Never the full fast tier**, and no re-run after a rebase: the batch
  covers it.
- **The orchestrator's batch on main** runs the Release fast tier, the touched areas' UI classes, playcheck and the
  timed sweep, once per batch of merges.
- **The ship bar** runs the full correctness UI suite in landscape on an iPad 9 simulator with two clones, the
  separate simulator playcheck, and the fast tier in Debug and Release on the simulator. On the iPad it runs
  FirstFiveMinutes, the A/B/A/B sweep (ToolLatency and HideScene), and the UndoAtRest and LiquifyCadence classes.
  File each piece with `SHIP_EVIDENCE=<name>`. The install script requires `tools/ship-gate.sh <sha>` to accept
  the evidence. See [DEVICE.md](DEVICE.md#the-ship-gate--toolsship-gatesh-sha-green-before-any-new-build-installs-owner-dec-8)
  for the commands. Run the full UI suite once per ship. After a failure, [rerun the failed classes and every
  class covering the fix](DEVICE.md#after-a-full-ui-failure-owner-dec-11) on the final candidate.
- ****Enforced:** `.claude/hooks/worker-capacity-guard.sh` (registered as a PreToolUse hook on `Agent|mcp__ccd_session__start_session` in `~/.claude/settings.json`) refuses a new worker while booted simulators > simlock slots, three worktrees are running xcodebuild, memory level < 20 %, load > 3×cores, or free disk < 10 GiB. At most three items in flight, and never more booted simulators than simlock slots** (owner, Dec 7: seven booted at once cost 25 GB of swap and 80 GiB of disk). simlock now shuts a test run's simulator down when it ends (`SIMLOCK_KEEP_BOOTED=1` keeps it for back-to-back timed passes); the orchestrator starts no worker while `xcrun simctl list devices booted` shows more than the slots or swap is in use. **At most two simulator workers while one is timing**; a third only if it needs no simulator. Logic classes and
  in-process benches may run on the iPad (`tools/ipad-test.sh`), and UI classes that write nothing to Photos (`IPADTEST_ALLOW_UI=1`).

- **Fast tier** runs logic, characterization and PerfBaseline tests serially. **Full UI** checks correctness in two
  clones. InteractionHitch and EffectSwitchSettle keep their simulator-only render delay and picture-count fixtures
  here. EffectSwitch's bake deadline is opt-in for focused testing. **Benches** run separately with the timing lock.
  Set each bench's documented opt-in flag when taking measurements.
- **CPU reference checks and seeded random tests** use `OracleSweep` for exhaustive coverage in Release.
  In Debug use a sample large enough to catch a deliberate break in the code under test.
- **Every UI test starts landscape, the way he holds the iPad (owner, Dec 9).** `PaintUITestCase.setUpWithError` sets
  `suiteOrientation()`: `PAINT_TEST_ORIENTATION` in the runner's environment, `landscape` (the default) or `portrait`
  (anything else fails the test). Pass it to `xcodebuild` as `TEST_RUNNER_PAINT_TEST_ORIENTATION=portrait`;
  `tools/sim-ship-test.sh` does so and names it in the meta, and the ship gate takes (a) only in landscape. A test that
  needs portrait sets `XCUIDevice.shared.orientation` itself and leaves restoring it to the next test's setUp.
- Parallel work is distributed per test *class*; the constraint is ideal work per clone (class-seconds ÷ 4),
  not the longest class, and over-splitting costs setup per class. Balance splits on measured seconds,
  never below one test; verify a split by xcresult test count; **pull the per-class table right after a
  full run** (later runs on that `-derivedDataPath` evict the xcresult).
- **Before reading a full run's wall clock**, check `System Failures` in the xcresult and count distinct
  `Clone N of …` in the log: a clone can fail to bootstrap and the banner will not say. A busy machine
  inflates wall clock too.
- **No benchmark deadlines in a parallel run or the fast tier.** Gate a bench's assertion on an env-var opt-in (`BrushContactSheetBench`, `DabCostBench`'s
  `PAINTAPP_PADCAP`) and print the measurement unconditionally; take four samples before adding headroom or
  naming a cause. Triage a timing failure **warm**, never straight after an erase (4.7× worse).
- **`tearDown` runs even when `setUpWithError` throws `XCTSkip`**: gate an opt-in suite's teardown on a flag
  set past the guard.
- **Some class names differ from their file names** (silently breaking `-only-testing`):
  `SandwichCompositingUITests` and `BlendModesAndCompositorUITests` are in `LayerUITests.swift`,
  `InterpolationWorkflowUITests` in `TimelineAndUndoUITests.swift`, `GalleryRecoveryUITests` in
  `VectorShapeAndRecoveryUITests.swift`, `FillLiveAdjustUITests` in `FillUITests.swift`. Resolve the class
  from the source (snippet below). `InterpolationWorkflowUITests.testInterpolateModeEndToEndFromGestureToScrub`
  (~150 s) goes red under clones and passes alone: environmental until an isolated run says otherwise.

# Simulators, runs and reading results

- Use your own simulator UDID for the commands below. `-destination name=...` for a device this Mac lacks does **not** error — xcodebuild silently falls back
  (there is no "iPad Pro 13-inch (M4)"; it is an M5).
- `Engine/Deform` compiles standalone with `swiftc` (~5 s a loop) — test engine hypotheses there instead of
  a 90 s `xcodebuild test`.
- **`** TEST SUCCEEDED **` and exit 0 do not mean any test ran, and the log is not the count.** Read the
  count from the xcresult, and reconcile it against a static `func test` count:

  ```bash
  xcrun xcresulttool get test-results summary --path "$(ls -dt build/DerivedData/Logs/Test/*.xcresult | head -1)"
  ```
  `totalTestCount: 0` with `result: "unknown"` is what a malformed `-only-testing` produces. **zsh does not
  word-split unquoted `$VAR`** — build selector lists as an array and pass `"${SUITES[@]}"`. The log's
  per-test line differs serial (`Test Case '-[Suite testName]' passed`) from parallel
  (`Test case 'Suite.testName()' passed on 'Clone 1 of …'`), and parallel lines interleave, so a grep
  count is wrong either way. For the standard runs, pass your iPad 9 simulator's UDID:

  ```bash
  CONFIG=Debug tools/sim-ship-test.sh "$UDID" fast
  CONFIG=Release tools/sim-ship-test.sh "$UDID" full
  CONFIG=Release tools/sim-ship-test.sh "$UDID" bench
  ```

  `tools/ship-test-selection.py` reads class and method declarations, including extensions and multi-class files.
  The ship gate reconciles the xcresult test IDs with that inventory, so a missing test cannot be offset by an extra
  test. Keep one `XCTestCase` per new file, named after the file.
- **The fast tier runs no XCUITest**, so a branch can be green in Debug *and* Release and still broken
  (persistence tests, `RecordingUITests`). Say in the summary that the UI tier was not run. Cheap checks:

  ```bash
  tools/check-ui-identifiers.py     # no UI test may reach a control by its SF Symbol glyph name
  tools/check-ui-helpers.py         # no UI test may define a helper whose name PaintUITestCase already defines
  ```
  An explicit `accessibilityIdentifier` **replaces** SwiftUI's implicit glyph-derived one, so a glyph name
  is not an identifier the app promises. Give every `XCTAssertTrue` in a shared helper a message (a bare
  `XCTAssertTrue failed` names neither element nor reason).
- **Never write `@testable import PaintSoftware` in `PaintSoftwareUITests`.** It resolves nothing (every
  app source a logic test touches is compiled into that target a second time) and **breaks
  `-configuration Release`** (`ENABLE_TESTABILITY` is Debug-only). The batch's Release fast tier
  catches it; a worker adding a test file builds Release once to compile-check it.
- **`-parallel-testing-enabled NO` on every run that is not the full suite.** The scheme carries
  `parallelizable = "YES"` (PaintSoftware.xcscheme:48), which is correct for the full run — do not change
  the scheme; clone boots are pure cost for a few classes.
- **A red xcresult is evidence about a binary, not your tree**: `test-without-building` reuses the last
  bundle. Use plain `test` unless you have a reason, and diff the constant a failing test names against the
  value it reports. **The simulator you drive is a binary too** — `simctl install` ships whatever
  `build/DerivedData/.../*.app` last holds (including a mutation run): rebuild between a mutation run and a
  drive, and when a drive contradicts a green test suspect the bundle first.

# A green assertion is only as good as its two operands

- Mutate one fixture cumulatively; a fresh fixture per table row compares allocation addresses
  (`LayerContentVersion` names tiers by `ObjectIdentifier`).
- `Layer.layerEffect` is `kind.carriesEffect ? effect : nil` (value and vector layers only) and
  `Layer.valueFill` is `kind == .value && effect == nil ? fill : nil`; render reads the accessor, so setting
  the field on another kind measures nothing.
- An assertion true by mathematics (noise differs between positions) cannot go red — assert at the pixels.
  Ask: **if this went red, would the code be wrong?** (the hold lives in `AnimationCurve`/`TransformTrack`,
  not `PoseInterpolation.blend`.)
- A cel spanning frames is one bake key — give each frame its own picture. `CompositeProbe` counts
  chunks, not frames. An `XCTNSPredicateExpectation` cannot fire during XCUITest's synchronous drag, so its
  inverted twin passes unconditionally.
- **A harness can take a different path from the artist**: a stroke's ink lands in place, `@Published
  layers` never moves, and `reconcileLayers` (sole caller of `syncFrameBake`, `updateSandwich`,
  `updateOnionSkin`, `updateInterpolationPreviews`) must be triggered by the stroke lift;
  `PlaybackProbe.commitStroke` sends its own `objectWillChange` and hid a lost publish. Check that a probe
  enters the changed path (PERFORMANCE.md §17.1).

# A feature is not finished because its model is correct — drive it

Features have shipped unusable with a green fast tier because every test asserted a stored value
(a correct value drawn in the wrong place; a feature whose only entry needs state only it creates; a
refusal with no notice). For any change with a visible surface:

1. **Drive it in the simulator and look at it**: build, install, launch, perform the gesture, screenshot.
   If you cannot, say so loudly.
2. **Write a cold-start reachability test**: from a new document with no prior state, can the feature be
   reached? Constructing the post-state in a fixture is what let these ship.
3. **Assert what is drawn or exposed**, not only what is stored — at least one assertion must fail if the
   affordance disappears while the model stays correct.
4. **Answer "what does the artist do next?"** at each step in the report. "Read the source" means unfinished.
5. **Drive the app, not the feature**: before a device install, play a scene, pan from the grey, drag and
   release a Move node, draw a stroke — on the device — and say you did. A green full suite says nothing
   about feel. Put these four in the brief, not in the reviewer's head.

# Persistent statics, shared resources and the simulator host

- **The model writes no store (TODO 176):** `AppSettings` is the one `UserDefaults` store (an instance over
  the defaults it is handed; logic tests hand it a suite of their own); only `AppSettingsKeeper`, held by
  `ContentView`, carries a value to a `CanvasManager`. A new app-wide value goes there, never in a model
  `didSet`. `-resetEditorPreferences` and `launchIntoEditor`'s `-resetBrushLibrary` reset it for UI tests.
  **A failure that repeats in a serial batch but not alone is a leak between tests** — ask what the test
  before it persisted.
- **Everything that looks per-session and is not:**
  - **Simulator UDID**: `simctl shutdown all` or erasing another device kills
    another session's run (`Mach error -308 - (ipc/mig) server died` / `Invalid device state`). Check
    `pgrep -x xcodebuild` first; if one is live, wait or use a device of your own, deleted afterwards:

    ```bash
    # Inside a task script, after building for the simulator. Keep one UDID for related runs.
    UDID=$(xcrun simctl create "paint-worker-$(uuidgen)" com.apple.CoreSimulator.SimDeviceType.iPad-9th-generation \
      com.apple.CoreSimulator.SimRuntime.iOS-26-5) || exit 1
    trap 'xcrun simctl delete "$UDID"' EXIT
    SIMLOCK_DISPOSABLE_UDID="$UDID" tools/simlock.sh xcodebuild test-without-building \
      -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Debug \
      -derivedDataPath build/DerivedData -destination "platform=iOS Simulator,id=$UDID" \
      -parallel-testing-enabled NO -only-testing:PaintSoftwareUITests/BuildLabelUITests
    ```
    Replace the selector with the classes under test. This opt-in disables asset downloads and media
    analysis inside the disposable worker before first boot finishes. Use a fresh ordinary simulator
    for tests that need those services, timing comparisons, playcheck and ship runs. Do not export
    the variable or hand a used device to another task. The overrides persist until deletion or erase.
  - **`git stash`** is one stack for every worktree — never use it; commit on your own `tmp/<id>` branch.
  - **`origin/main`** is a shared ref any `git fetch` moves — reset only to a sha you recorded.
  - **Never kill by process name** (`pgrep -f xcodebuild | xargs kill` is machine-wide). Kill only recorded
    PIDs or `pkill -f "$PWD"`. `pgrep -f` counts substrings including its own caller (~3× the runs): use
    `pgrep -x xcodebuild` and a fresh `lsof -a -p <pid> -d cwd`. In cleanup, protect the live run's ancestor
    **chain** plus its own **subtree**, not every ancestor's descendants.
  - **A worker's tree is a workbench** (half-finished edits, deliberate mutations): act on it only after
    its completion notification and harvest *commits*. As the worker, **commit first, mutate second**
    (or mutate a throwaway copy outside any worktree); verify and commit the same bytes.
- **Wrap every run in [tools/simlock.sh](tools/simlock.sh)** — your own device stops you erasing someone
  else's, not starving the machine (5 concurrent runs left 1–3% idle and returned wrong answers):

  ```bash
  tools/simlock.sh xcodebuild test -project PaintSoftware.xcodeproj -scheme PaintSoftware \
    -destination "platform=iOS Simulator,id=$UDID" ... -parallel-testing-enabled NO
  ```
  It holds one of `SIMLOCK_SLOTS` (default 2) for the command's life and reclaims a dead owner's slot.
- **An idle simulator gets shut down under you, by design** (owner, Dec 7). [tools/sim-reaper.sh](tools/sim-reaper.sh)
  runs in the background, started by the orchestrator. Any booted simulator with no `xcodebuild test`, no process running
  inside it and no `simctl` command naming it, idle on two checks 20 s apart and more than 3 min after boot, is shut down.
  Old worktree copies of simlock never shut down, and four booted simulators held 11 GB. The next `xcodebuild test` boots
  the simulator again. Never re-boot one just to keep it warm. A builds-only phase doesn't need it, and the reaper ends
  timed passes that rely on `SIMLOCK_KEEP_BOOTED`. Log: `/tmp/paintapp-sim-reaper.log`.
  Check it's alive with `kill -0 $(cat /tmp/paintapp-sim-reaper.pid)`.
- **simlock switches off a simulator's media analysis before its first run** (Dec 8): a fresh iPad simulator's `mediaanalysisd` took 2 cores for ~15 min and left the Mac at 0.5 % idle with only two heavy jobs held. It boots the device once, disables the analysis daemons (persistent) and marks the device `.paintapp-analysis-off`. Judge overload by `top`'s idle %, not the load average (macOS counts I/O waits).
- **pm-watch fixes a simulator's media analysis on sight** (Dec 8) — any `mediaanalysisd`/`photoanalysisd` over 30 % CPU in a simulator is disabled there and stopped (a `FIXED` line), and OVERLOAD lines name the top CPU processes. The orchestrator waits on alerts with `tools/orchestrator/alert-wait.sh` (background); a Stop hook refuses to end its turn while builds run and no wait is armed.
- **Every worktree's `tools/simlock.sh` hands over to the main checkout's copy** (Dec 8), so a lock rule takes effect machine-wide when it merges; main's copy also treats a simulator test naming a timed class (PlaycheckGate, UndoAtRest, EffectSwitchSettle, ToolLatency, FirstFiveMinutes, HideScene, PerfBaseline, *Bench) as a timed run.
- **A timed simulator run has the Mac to itself** (Dec 8): `SIMLOCK_TIMING=1 tools/simlock.sh …` waits until no build or test holds a slot, and every other job waits while it runs. `tools/playcheck.sh` sets it; set it on any simulator run whose figures are judged against a bound (UndoAtRest, EffectSwitchSettle, ToolLatency, benches). iPad runs do not need it.
- **At most two builds or tests run at once, across all three locks** (Dec 8): simlock and buildlock wait while two slots
  are held between the simulator, Release-build and Debug-build locks, up to 30 min, then go ahead (`SIMLOCK_HEAVY_MAX`,
  `SIMLOCK_HEAVY_WAIT`; `SIMLOCK_HEAVY_MAX=0` turns it off). The slots alone allowed four at once: 6–7 GiB swap, load 120–320.
- **Build first, under [tools/buildlock.sh](tools/buildlock.sh); test after, under simlock.** Compile with
  `tools/buildlock.sh xcodebuild build-for-testing …` (one Release build and one other build at a time, each kind in its own slot, so a worker's quick Debug gate never queues behind a Release timing build: this Mac has 16 GiB, and two Release builds already fill it), then run
  `tools/simlock.sh xcodebuild test-without-building …` against the same `-derivedDataPath`. Dec 6: nine Release
  builds at once left 5 % idle and 13 GiB swapped. A worker's own-class run builds **Debug** (incremental); Release
  is the orchestrator's batched run. A Release simulator build compiles x86_64 too unless given `ONLY_ACTIVE_ARCH=YES`: pass it.
  Machine load: `top -l 2 -n 0 -s 2 | grep "CPU usage" | tail -1` (`uptime` is not usable here).
- **Waiting: block on one condition inside one command; never poll or queue timers** (polling costs a
  request per check; queued timers left 78 sleeping shells and stale notifications). Background it if you
  want to work meanwhile — the harness re-invokes you:

  ```bash
  until grep -qE "TEST SUCCEEDED|TEST FAILED|BUILD FAILED" /tmp/run.log; do sleep 20; done
  ```
  **Put "block on one wait; do not queue timers; do not spawn subagents" in every brief.**
- **A cluster of failures with no assertion messages is a sick host** (`backboardd`/`testmanagerd`/
  `SimRenderServer` crashes, a runner that won't bootstrap, `Restarting after unexpected exit` in the log):
  re-run whole on a **newly created** device. **A regression fails the same tests twice** — two runs of
  the same bytes failing *disjoint* sets means the run is the variable. Parallel clones also contend with
  each other on a fresh device: failures that pass in a serial re-run are timing, not stale state.
- **Never tap the software keyboard's own "Hide keyboard" key in a test** (Dec 10). It leaves the simulator serving every later
  test a keyboard that is in the accessibility tree and not on the glass (its keys report hit point -1,-1; typing fails with
  "Failed to scroll to visible" on the "H" key), even across a shutdown; only `xcrun simctl erase <udid>` clears it. To reach a
  control under the keyboard, fix the app (the Text card now stands on the keyboard) or tap away; a restoring tap is unreliable.
- **A harness that measures growth is measuring its autorelease pool** until proven otherwise: wrap
  measurement loops in `autoreleasepool { }` and prefer counting your own allocations (cache bytes,
  `MTLBuffer.length`) over `phys_footprint`; say so if you use the proxy.

# On the iPad — a third test slot ([tools/ipad-test.sh](../tools/ipad-test.sh))

The owner's iPad runs logic classes beside simlock's two simulator slots, when it is already connected and unlocked
(never wait or ask for it). Sandbox off; one run at a time (`/tmp/paintapp-ipadlock`, a dead owner's lock reclaimed):

```bash
CONFIG=Debug tools/ipad-test.sh -only-testing:PaintSoftwareUITests/FooLogicTests [-only-testing:…]
tools/ipad-test.sh            # no selector: the whole fast tier, Release (the default CONFIG)
```
- **The owner's app is never touched.** The app under test is `Starg.PaintSoftware.tests` (the project-level
  `APP_BUNDLE_IDENTIFIER`, read only by the app target), so no test reaches his gallery, settings or libraries. The
  script checks the built ids and the `.xctestrun` before installing, reads his app's version before and after (exit 3
  on a change), and uninstalls only the test app and runner at exit.
- It compiles for `generic/platform=iOS` under `tools/buildlock.sh`, then holds the iPad lock for the run only.
  Prints the xcresult counts (and the static `func test` count for the fast tier or whole-class selectors), failures and wall time. Result and
  log: `build/ipad-test/` in your tree, replaced every run. Exit 0 green, 1 build/test failure, 2 locked or unavailable
  (at once, no retry), 3 owner's app changed, 75 iPad-lock timeout (`IPADLOCK_TIMEOUT`).
- **UI classes run there (Dec 7, proven in Debug):** `BuildLabelUITests` passed on the iPad, 1 run = 1 static.
  Xcode's launch of the `.tests` app fails on this iPad (CoreDeviceError 10004, "could not determine the process
  identifier"; INFERRED cause: Xcode 26.6 has no device support for its iOS 27.2.1), so the script sets
  `TEST_RUNNER_PAINT_PLATFORM_LAUNCH=1` and `RunnerInFront` sends `XCUIApplication.launch()` to the iPad's own launcher;
  the script installs the app itself. The app's stdout is then not in the xcresult.
- **iOS asks for the owner's passcode / Touch ID to enable UI automation, about once a day.** A run that times out
  *"enabling automation mode"* is **retried every 2 min for up to 12 h** (`IPAD_AUTH_WAIT`, `IPAD_AUTH_RETRY`), holding the
  iPad, so he authenticates whenever he gets to it (owner, Dec 9: *"you can never expect me to do an action at a certain
  time"*); only then does it exit 2. He is **told once per lapse**, not per run (owner, Dec 9): `tools/orchestrator/pm-watch.py` shows a Mac notification and writes a TOUCHID
  alert, and the orchestrator pushes *"Please unlock the iPad with your fingerprint now — needed for <step>"* to his phone.
- **What it cannot do:** UI classes are refused unless `IPADTEST_ALLOW_UI=1` (some write to the iPad's shared Photos
  library, which is his), and the tests in `tools/ship-skips.txt` (the ones that touch Photos) are skipped on every run; no parallel clones; a lock screen mid-run fails the run (exit 2) — keep it awake. Timing
  assertions are A13 numbers, not the simulator's. It does not replace the install gate (`tools/playcheck.sh`).
- **The runner needs UI automation even for logic classes** (`PaintSoftwareUITests` is a UI-test bundle). Dec 6:
  `lockState` said `passcodeRequired=false` and the run still failed with *"Timed out while enabling automation mode"*
  — a dark screen or an on-iPad automation prompt is not caught by the pre-check. **Proven Dec 7** (Debug, six logic
  classes): 55 run = 55 static, build 22 s warm, test 309 s, the owner's app unchanged; three earlier tries failed only
  because the screen had locked (the 5-minute cold build outlasts the auto-lock) — warm the build first, then ask the
  owner to unlock. The five reds it found are device findings, in BUGS.md.
- **Logic tests run with the runner in front** (`RunnerInFront`, the bundle's `NSPrincipalClass`): iOS kills a
  background process past 80 % of a core over 60 s (`cpu_resource_fatal`, "Test crashed with signal kill"), which a
  Debug CPU oracle reaches; the app the artist uses is frontmost. The screen shows the runner during a run.

# Triaging a failed XCUITest — do this before suspecting your change

A one-off XCUITest failure is environmental far more often than real; the isolated re-run (30 s, against
22 min) is the confirmation — do not re-run the suite to decide. A single-method retry is for triage.
Ship evidence needs the complete classes in the reviewed rerun.

```bash
tools/simlock.sh xcodebuild test -project PaintSoftware.xcodeproj -scheme PaintSoftware \
  -destination "platform=iOS Simulator,id=$UDID" \
  -only-testing:PaintSoftwareUITests/<Suite>/<test> \
  -parallel-testing-enabled NO -derivedDataPath build/DerivedData
```

`<Suite>` is the **class**, not the file; a wrong selector reports `Executed 0 tests` +
`** TEST SUCCEEDED **`. Resolve it from the source:

```bash
python3 -c "
import re,glob,sys
t=sys.argv[1]
for f in glob.glob('PaintSoftwareUITests/*.swift'):
    cls=None
    for line in open(f):
        m=re.match(r'\s*(?:final\s+)?class\s+(\w+)', line)
        if m: cls=m.group(1)
        if 'func '+t+'(' in line: print(cls, f)" <testName>
```

Without `-parallel-testing-enabled NO` xcodebuild clones the device even for one test. After a killed
run, sweep strays — clones live in their own device set, so plain `simctl list` never shows them:

```bash
xcrun simctl --set ~/Library/Developer/XCTestDevices list devices
xcrun simctl --set ~/Library/Developer/XCTestDevices delete <udid>     # --set is needed on delete too
```
A duplicated `Clone N of <device>` number is debris from a dead run; sweep after runs finish, never during.

Passes clean → environmental: say so, name the test, move on. Fails clean → it is yours. **Erase is right
for a state flake and the worst case for a timing one** — run a duration assertion warm first. A failure
that also repeats in a serial batch is a leak between tests.

# pbxproj: two branches can mint the same object id

The app target auto-includes sources, but **the UI-test target has an explicit `PBXSourcesBuildPhase`**: a
new *test* file is added to `project.pbxproj` by hand, and so is any app source a logic test touches
(compiled into the test target a second time under its full path: `Effect.swift`,
`InterpolationRecipe.swift`, `ShapeHoldClock.swift`, `AnimationCurve.swift`) — a new type plus its logic
test is four object ids, and a bare-filename lookup finds nothing. Do not take the next sequential id off a
neighbour: two branches minted the same pair and git merged it cleanly while Xcode silently dropped a file
(`cannot find 'X' in scope` in a file nobody touched). After any rebase touching `project.pbxproj`:

```bash
python3 -c "
import re,collections
src=open('PaintSoftware.xcodeproj/project.pbxproj').read()
defs=re.findall(r'^\t\t([0-9A-F]{24}) /\* (.*?) \*/ = \{isa = (\w+)', src, re.M)
c=collections.Counter(d[0] for d in defs)
print([k for k,v in c.items() if v>1])"      # must print []
```
