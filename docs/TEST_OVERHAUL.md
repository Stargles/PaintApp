# Test and simulator overhaul — audit and plan (Dec 9, 2026)

TODO's "Why the Mac chokes … test/simulator overhaul" item. **Written as an audit (no code, test, build or simulator
changed or run); step 1 has since landed with MEASURED figures (§3.3).** Figures are MEASURED (read from a file or xcresult named beside them) or INFERRED (reasoned, with
how to confirm). Sources: `origin/main` 52438f35 (static counts); the Dec 9 rehearsal of 02673d13
(`~/PaintWork/dec8-shiprehearsal-evidence/simA/`: full suite Release on the simulator, 4 clones; fast tier Release and
Debug) and the iPad full run (`~/PaintWork/ship-02673d13/full-ui.xcresult`). Those folders are evidence for this item;
keep them until step 1 below lands, then delete.

## 0. Findings in one table

| # | Finding | Number | Kind |
|---|---|---|---|
| F1 | **The test bundle compiles 355 app files (147k of the app's 186k lines) a second time**, as part of one module with the 244k lines of tests: 879 files. In Release both modules are `-O -whole-module-optimization` (project-level setting). | 147k + 244k = 391k lines in one WMO frontend vs the app's 186k | MEASURED (pbxproj `8F45156F…` Sources phase; `swiftc -module-name PaintSoftwareUITests -O -whole-module-optimization` in `simA/build-release.log`) |
| F2 | The 7.7 GiB Release compile **was the test bundle's** whole-module `-O` frontend, not the app's. Fixed by step 1 (§3.3 C, landed). | Test frontend footprint 11–12 GiB (RSS 5.2 GiB under swap) vs the app's 2.6 GiB RSS | MEASURED Dec 9 (§3.3) |
| F3 | **UI tests are 10 % of the tests and 96 % of the time.** | 680 UI tests = 31,439 s of 32,916 test-seconds; full suite 7,080 tests, 2 h 25 min wall on 4 clones; 7 h 57 min on the iPad (1 runner) | MEASURED (simA/full-release, ship-02673d13/full-ui) |
| F4 | **Every UI test pays a cold launch + New Canvas (~8 s) before its first action**, and every `waitForExistence` on an element already there costs ~1.1 s. | ~723 launches × ~8 s ≈ 5,800 s ≈ 18 % of UI time; median UI test 34 s | launch MEASURED on two tests' activity logs (0.55→8.7 s, 0.05→8.2 s); 723 static count; total INFERRED |
| F5 | **Logic tests live in a UI-test bundle.** Each test case pays a ~0.053 s floor, the iPad needs UI automation (Touch ID) even for logic runs, and `RunnerInFront` exists only to work around it. | Release fast tier: 6,301 tests, floor 0.053 s × 6,301 = 336 s of 805 s (42 %) | MEASURED (simA/fast-release: min 0.053, median 0.066 s) |
| F6 | **The Debug fast tier is dominated by five CPU-reference oracles at `-Onone`.** | 5 tests = 794 s of 2,487 s (32 %); 10 classes = 64 %. Release: same five ≈ 75 s | MEASURED (simA/fast-debug, fast-release) |
| F7 | **Timed classes run inside the 4-clone full suite**, against TESTING.md's own rule, and the ship gate runs FirstFive and the sweep again on their own. | FirstFive 973 s, InteractionHitch 801, ToolLatency 600, UndoAtRest 581, LiquifyCadence 334, HideScene 223 = 3,512 s (11 % of UI time) | MEASURED (simA) |
| F8 | **Benches are compiled into every build and skipped in every run.** | 24 files, 99 tests, 8.6k lines; 81 of 99 skipped (opt-in env var) | MEASURED |
| F9 | **The brief's "112 files read the Mac's repo" is wrong in scale**: 112 files contain `#filePath`, but ~105 only as XCTFail's `file:` default (harmless on a device). **Six logic classes read the repo** (77 tests): source-text scans and one evidence file. | iPad logic reds: 23, of which 17 are those six classes; the other 6 are real device findings (FrameBakeStore 3, package layout/rename 4 … see §4) | MEASURED (grep; ship-02673d13 failures) |
| F10 | Textual duplication is low: 16 test names in two or more files, 2 identical bodies. The bloat is **structural** (F1–F8), not copy-paste. Semantic overlap (a UI test re-proving a logic test) needs coverage data (§2.3). | 16 / 7,089 | MEASURED |
| F11 | TESTING.md's "dedicated simulator" `75C8B97E… eraser-mutex-test` **no longer exists**; its commands are stale. | 16 devices in the default set, none of that UDID | MEASURED (`simctl list`) |

## 1. Inventory (static, 52438f35)

One test target, `PaintSoftwareUITests` (a UI-test bundle, bundle id `Starg.PaintSoftwareUITests`, target app
`Starg.PaintSoftware.tests` via `APP_BUNDLE_IDENTIFIER`). No unit-test target. App: 437 Swift files, 185.6k lines.

| Kind (by file name, = tier selector) | Files | `func test` | Lines | In fast tier | Sim full-run seconds | Mean s/test |
|---|---:|---:|---:|---|---:|---:|
| Logic `*LogicTests` | 320 | 5,954 | 172.1k | yes | 1,248 | 0.21 |
| Characterization `*CharacterizationTests` | 9 | 296 | 6.5k | yes | 31 | 0.10 |
| Perf `PerfBaselineTests` | 1 | 59 | 5.8k | yes | 144 | 2.45 |
| Bench `*Bench` (opt-in) | 24 | 99 | 8.6k | no (full only; 81 skip) | 54 | — |
| UI `*UITests` | 152 files / 167 classes | 680 | 44.4k | no | **31,439** | **46.2** |
| Helpers (no tests) | 13 | 0 | 7.0k | — | — | — |
| `RunnerInFront` | 1 | 1 | 55 | — | — | — |
| **Total** | **520** | **7,089** | **244.3k** | 6,309 | 32,916 | |

Helpers: `PaintUITestCase` 2,691 lines (shared UI base), `BrushTipGenerator` 1,015, `BrushCandidates` 974,
`CanvasManagerTestSupport` 714, `InbetweenSceneFixtures` 385, `ToolSceneUITestCase` 348, `FakeLaptopStreamer` 265,
`StreamUITestCase` 142, five more under 150.

Largest classes — logic: LassoMove 141 tests, ShapeDetector 78, TimelineGraphBand 74, BrushEngine 70, FrameBaker 70.
UI by seconds: TransformLayerModes 1,394 s (12 tests), FirstFive 973 (1), StreamPlacement 820 (12), InteractionHitch
801 (5), FillMend 694 (7). **53 UI classes hold a single test** (each still a clone-scheduling unit with its own launch).
**Six UI files hold 2–5 classes** (Layer, Fill, TimelineAndUndo, ToolsAndSelection, VectorEraser, VectorShapeAndRecovery)
— TESTING.md's "class name ≠ file name" trap; GraphEditorUITests.swift holds three.

UI time is the cost centre; logic time is small but compile-heavy (F1). Debug fast tier 42 min wall on the loaded Mac
(2,526 s), Release 14 min (853 s) — MEASURED simA, not the "~14 / ~8 min, ~4,800 tests" TESTING.md still says.

## 2. Bloat

### 2.1 Where the full suite's time goes (simulator, 4 clones, MEASURED unless marked)

| Bucket | Seconds | Share | What removes it |
|---|---:|---:|---|
| Cold launch + gallery + New Canvas per UI test | ~5,800 (INFERRED: 723 × ~8 s) | 18 % | See §2.4 for separate measurements of launch, document creation and waits |
| `waitForExistence` on present elements (~1.1 s each) | unknown, likely large | — | Check immediately, then wait only if absent. Three of these waits are already counted in the New Canvas row. |
| Timed classes inside the parallel suite (F7) | 3,512 | 11 % | Move to a `Timed` test plan run alone (they are run alone in the gate anyway) |
| The other ~640 UI tests' real work | ~22,000 | 67 % | Coverage review (2.3) and per-class launch (above) |
| Logic + char + perf + bench | 1,477 | 4.5 % | Move to a unit-test bundle (F5) |

### 2.2 Specific items

| Item | Count | Evidence | Proposal |
|---|---:|---|---|
| Benches compiled, skipped | 99 tests / 8.6k lines | 81 skipped in both full runs | Own scheme/test plan `Benches`; not built for the fast tier or the gate |
| Five CPU-reference oracles at `-Onone` | 794 s Debug | `LiquifyLogicTests.testTheTiledLift…` 230 s; `LiquifyGrab…testMapsMatch…` 155; `Engine3DMetalRenderer…Mannequin…CPUReference` 118; `LiquifyGrab…testGPUMapAgrees…` 101; `HandFit…TwoHundredRandomHands` 100 | Mark as Release-only (`#if DEBUG throw XCTSkip`) or shrink the sweep (sample tiles/modes; 200 → 20 hands with a fixed seed). Keep exhaustive form in Release |
| Tests with source or recording dependencies | 6 classes, 77 tests total | Dec 19 inventory found 13 source checks, 8 Swift replays and 56 independent tests | Keep these on the simulator while ship testing is split (§5, step 5) |
| 1-test UI classes | 53 | static | Fold by area into their siblings when the per-class launch lands (launch amortised over the class) |
| Multi-class UI files | 6 files / 23 classes | static | One class per file (TESTING.md rule) — removes the `-only-testing` trap |
| Matching bodies in F10 | 2 apparent pairs | `testBrush` is a private fixture helper. `testFullyTransparentPixelsStayTransparentBlack` runs different effect lists in EffectParity and EffectMultiPass. | Keep both sweeps. Neither finding duplicates a UI test. |
| Same-name tests over sibling types | 14 | Video/Stream element, Glare/LensBlur/CRT effects | Fine as is (same contract, different type); a shared parameterised helper would cut lines, not time |

### 2.3 UI coverage review (step 9)

**Dec 19 static review, e35d26a4.** The ship selector listed 682 UI tests across 165 classes. After the three
Photos skips, all 679 had distinct names and bodies. Beyond the shared launch, 678 referenced a screen
query or screenshot directly or through helpers. The remaining test,
`TimelineGestureUITests.testCreateCanvasReachesEditorWithoutFreezing`, guards the cold start through Create
to the timeline label. Keep it even though other tests launch the same way. In `FillUndoRedoUITests`,
`testUndoEnabledAndClearsFillOnBlankCanvas` overlaps the first undo in `testFillUndoRedoCyclesRepeatedly`.
Both check the filled and cleared pixels. **Zero deletions.** No instrumented coverage or mutations ran.

For any future candidate, compare actual coverage in a Debug build with `-enableCodeCoverage YES`.

1. Collect the app lines covered by each UI test and by each logic class.
2. Only consider a test if the logic tier covers all its non-View lines. Keep checks of cold starts, gestures,
   pixels, exposed controls and timing.
3. For every assertion, break the app line it guards and show another test fails. Record each mutation and
   failing test in the PR before deleting the duplicate.

### 2.4 Launch and New Canvas (step 6, Dec 19)

**MEASURED** on an iPad 9 simulator, landscape, Debug, serial, CPU 91 % idle at the start. Ran the four
`TimelineZoomPanUITests` gestures in each configuration, then repeated the sequence with the shared run
reversed. All 24 passed. Totals sum XCTest case durations, excluding build and runner startup.

| Setup for four new documents | Launches | New Canvas waits | Seconds, first / second |
|---|---:|---:|---:|
| Original | 4 | 12 | 47.1 / 45.8 |
| Check controls immediately | 4 | 0 | 32.4 / 32.9 |
| Also share the app via Gallery | 1 | 0 | 24.5 / 23.7 |

The old 1.4 h estimate counted the whole trip to the editor as restart time. `openNewCanvas` now checks
New Canvas, Create and the timeline label immediately and keeps the ten-second wait if absent. This helps
even the cold starts. The full-suite saving remains unmeasured.

Only the timeline gesture class shares a process. Its gestures change document state alone. Gallery saves
the previous document and New Canvas creates a fresh manager and track. The original launch resets brush
and editor preferences, so tests that change these, require launch arguments or check cold reachability
keep launching. No app hook. Each gesture passed alone with one launch. Hiding the editor label on the
first cold and first shared setup failed both as intended. Each following test started cold and passed.
The clean build passed all four gestures plus KeepBakedFrames (two relaunches) and MoveSetDown (typed size).

## 3. Simulators, tools, compile

### 3.1 Simulators (MEASURED Dec 9 ~15:20)

| Set | Devices | Disk | Made by |
|---|---:|---:|---|
| Xcode's stock devices | 10 | 17 MiB each (iPad Air 11" 1.5 GiB: used once) | Xcode install |
| Worker devices (`a5-dec7`, `batch11-fast`, `dec8-shiprehearsal`, `dec9-shipgate`, `dec9-v5`) | 5 | 2.2–2.8 GiB each, 12.4 GiB | per-worker `simctl create` (TESTING.md) |
| Clones (`XCTestDevices`) | 0 now | 0 | full-suite runs (4 per run), deleted after |
| `CoreSimulator/Devices` total | 16 | **14 GiB** | |

Plus worktree `build/` folders: 11 of them, **22.6 GiB** (0–5 GiB each; each worktree has its own DerivedData, so
every worker starts with a cold 25-min Release / ~5-min Debug build). `~/PaintWork` 31 GiB; disk free 45 GiB.
A fresh simulator's first boot spikes the load (daemons indexing; simlock already disables media analysis).

**Dec 19 measurement, iPad 9 simulator, iOS 26.5.** The same Debug BuildLabelUITests gallery check passed
on each run. `du -sk` on the whole device after shutdown and normal simlock cleanup, in KiB:

| Setup | First run | Second run on same device |
|---|---:|---:|
| Original simlock | 1,835,192 | unmeasured |
| Disposable worker, [TESTING.md](TESTING.md#persistent-statics-shared-resources-and-the-simulator-host) | 724,512 | 747,240 |

With the original setup MobileAsset alone used 828,908 KiB. `simctl boot --disabledJob` left its
process running. A clean template using those flags cost 467,916 KiB and its clone reached 1,454,544 KiB.
These are directory sizes, not unique APFS blocks. The worker now disables and unloads the jobs inside
the simulator immediately after boot starts. That saved 1.06 GiB on the first run. Deletion recovers
the device in either case. No claim about CPU, long-run growth or full-suite clone sizes.

A shared pool would require an erase to avoid passing state between tasks, repeating first setup.
Use disposable workers with no retained template or pool. All trial devices and the template clone
were deleted and XCTestDevices was empty afterwards. The next full run must check its two clones separately.

### 3.2 Tools and their overlaps

| Tool | Lines | Does | Overlaps with |
|---|---:|---|---|
| `tools/simlock.sh` | 201 | sim slot; heavy-job cap; timed-run exclusivity; media-analysis off; shutdown at end | capacity guard (load), sim-reaper (shutdown), pm-watch (media fix) |
| `tools/buildlock.sh` | 15 | Release / Debug build slots | simlock's heavy cap (same counter) |
| `tools/sim-reaper.sh` | 112 | shut idle sims | simlock's end-of-run shutdown |
| `tools/playcheck.sh` | 53 | erase + boot + footprint sampler + PlaycheckGate | its class also runs in the full suite (skipped there) |
| `tools/ipad-test.sh` | 238 | iPad build + run + owner-app guard + Touch-ID retry | — |
| `tools/ship-gate.sh` + `ship-evidence.sh` + `install-ipad.sh` | 376 | judge evidence; refuse install | — |
| `.claude/hooks/worker-capacity-guard.sh`, `pm-watch.py` (outside repo) | — | refuse a worker / alert on load | simlock heavy cap, reaper |

Three places measure "is the Mac too busy" (capacity guard, simlock heavy cap, pm-watch). **Proposal:** one
`tools/machine.sh` read (booted sims, builds, memory level, idle %, swap) that all three call, so a threshold changes
in one place. Folding sim-reaper into simlock is possible once sims are a fixed pool (an unowned pool sim is shut down
when its slot is released, nothing else is booted).

### 3.3 The compile: would modules help? (INFERRED from line counts; MEASURED counts)

| Folder | Files | Lines | In the test bundle's copy |
|---|---:|---:|---|
| Engine (+ Audio, Deform, Inbetween, Media, Scheduling, ScreenStream, Tiles, Warp) | 144 | 63.6k | nearly all |
| Engine3D | 21 | 3.2k | all |
| Models (+ Film) | 113 | 53.1k | all |
| Services, Utilities, Platform | 29 | 9.4k | most |
| Debug | 19 | 7.2k | 4.7k |
| Views (+ Canvas) | 102 | 47.6k | 29 files, 10.4k |

The test bundle's 355-file subset **already compiles without the app's App/ContentView and 73 of 102 view files** —
the boundary exists in practice. 42 of the 172 Engine and Engine3D files import SwiftUI/UIKit.

| Option | Compile memory | Build time | Risk |
|---|---|---|---|
| A. **`PaintCore` framework = today's 355-file subset**; app and tests import it | INFERRED: Release peak ≈ the larger of core (147k) and tests (244k, no `-O` WMO needed) — the 391k single frontend disappears | test build stops recompiling 147k lines; app-only edit rebuilds 38k | Access control: core symbols the app/tests use must become `public` (large mechanical diff); `@testable` needs `ENABLE_TESTABILITY` in the test config only |
| B. A + split core into `PaintEngine` (Engine+3D, ~67k) and `PaintModel` (Models+Services, ~63k) | INFERRED: largest WMO frontend ~70k lines, roughly a third of today's | parallel module compiles | Engine files that import SwiftUI/UIKit (42) need the platform seam AGENTS.md already asks for |
| C. No split: test target Release → incremental `-O` (not WMO) | INFERRED: the 391k frontend becomes batch jobs of a few GiB | similar or faster on 8 cores | Smallest change (one build setting). Note: the Release fast tier already tests a **second copy** of the app code, not the shipped binary, so WMO there buys no fidelity |

**C landed (step 1, Dec 9): the test target's Release is `SWIFT_COMPILATION_MODE = singlefile`, still `-O`; the app's
Release is unchanged (whole-module `-O`).** MEASURED with cold Release `build-for-testing` (iPad 9 simulator,
`ONLY_ACTIVE_ARCH=YES`, own DerivedData each), every `swift-frontend` of the build sampled every 2 s (`ps` RSS; `top`'s
MEM column = phys footprint, which counts the compressed pages RSS misses):

| | Before (whole-module) | After (incremental) |
|---|---|---|
| Test target's frontends | one, footprint **11.0–12 GiB** (sampled 11,264 MiB; `top` read 12 G by hand), RSS peak 5,167 MiB — 9.5 GiB of it compressed, swap 6 GiB | 37 batch jobs, ≤ 8 at once: largest RSS 802 MiB, all at once 3,719 MiB RSS |
| App's frontend (whole-module, unchanged) | RSS 2,588 MiB | RSS 3,463 MiB, footprint 5,149 MiB — **now the build's peak** |
| Test target compile | 782 s (406→1,188 s) | 209 s (254→463 s) |
| Wall time | 1,080 s (CPU 15 % idle at start, swap 5–6 GiB) | 465 s (73 % idle at start) |
| Release fast tier | 6,315 run = 6,315 static; 3 red | 6,315 run = 6,315 static; the same 3 red |

The wall times ran under different loads (the Mac is shared); the test-target phase alone fell 3.7×. Brief's 7.7 GiB was
RSS on Dec 9; RSS undercounts a frontend under memory pressure, so later figures should read footprint. Two Release
builds would now peak at about two app frontends (~10 GiB footprint; INFERRED, not run side by side), not 12 + 5 GiB.
The 3 reds, identical both runs: `CanvasPresentationLogicTests.testNoSystemMenuIsDeclaredOverTheCanvas`,
`Scene3DLayerLogicTests.testAnAnswerNeverWaitsOnTheBakesParkedRender` (known) and
`MemoryBudgetLogicTests.testACanvasAllocatedAtADeadCanvasesAddressIsStillEvictable` ("PREMISE: the allocator never put a
canvas at a dead canvas's address" — allocator-dependent, BUGS.md). Debug `build-for-testing` green. Evidence:
`~/PaintWork/dec9-testO1-evidence/` (delete with this item).

Recommended order after C: **A**, then **B** where the seam is clean. A also fixes F5: logic tests move to a plain **unit-test target** (`PaintCoreTests`) — no UI
automation, no per-test UI-bundle floor, no Touch ID on the iPad, no `RunnerInFront`.

## 4. The device problem — scope and risk (no code)

| Blocker | Scope | Fix shape | Risk |
|---|---|---|---|
| Logic tests need UI automation (F5) | all 6,309 fast-tier tests | Unit-test target (3.3 A); runs on the iPad with no Touch ID | Low once A exists |
| Repo reads (F9) | 13 source checks and 8 gesture replays need files | When moving fast tests to a physical iPad, run source checks on the Mac and bundle the 36 KB gesture recording | Low |
| Test hooks are simulator-only (`ProjectBackupManager.isSimulator`, `UITestSeeds`, `-resetGallery`, `-simulateProjectCorruption`; 56 launch flags in 12 app files) | most UI tests | Gate on **bundle id = `Starg.PaintSoftware.tests`** (compile-time from `APP_BUNDLE_IDENTIFIER`, like `isSimulator` is today) instead of the simulator. His app `Starg.PaintSoftware` never honours them; the test app has its own container, so a reset reaches only test data | Medium: must be proven his build refuses every hook — a logic test that reads the shipped Info.plist's id plus a Release check that the hook code is compiled out when the id is his |
| Photos library is shared | 3 tests (skipped in the iPad run) | Keep them simulator-only | — |
| Orientation: `PaintUITestCase.setUp` forced portrait; he holds landscape 1080×810 | every UI test | **Done by the ship bar (Dec 9):** `PaintUITestCase.suiteOrientation()` reads `PAINT_TEST_ORIENTATION` (default landscape; `portrait` on request), `tools/sim-ship-test.sh` hands it to the runner and names it in the meta, `tools/ship-gate.sh` requires `:landscape` on full-ui; tests that need portrait set it themselves | The landscape reds were triaged on the ship candidate (test geometry fixed in the test; anything the artist cannot reach at 1080×810 is a product red) |
| Real device findings already in the iPad run | 6 logic reds (FrameBakeStore 3, ProjectPackageLayout 2, ProjectPackageRename 2, FrameExport 1, ProjectLocation 1, Scene3DLayer 1 — some are CanvasGeometry's device budget) + 119 UI reds in 69 classes | Triage to BUGS.md, not part of the overhaul | — |

## 5. Plan

Each step is one worker, lands on its own, and is proven before the next. Savings are per full run unless marked.

| # | Step | Expected saving | Risk | What proves it safe | Owner? |
|---|---|---|---|---|---|
| 1 | ~~**Test target Release → incremental `-O`** (3.3 C)~~ **landed Dec 9**: it was the test frontend | MEASURED (§3.3): test frontend footprint 11–12 GiB → ≤ 0.8 GiB per job (3.7 GiB all jobs together); build peak is now the app's 5.1 GiB; build 1,080 → 465 s | Low | Release fast tier 6,315 = static before and after, same 3 reds | no |
| 2 | **Split the test selection** in `tools/ship-test-selection.py`: fast, full correctness UI, iPad timing (FirstFive, sweep, UndoAtRest and LiquifyCadence), simulator playcheck, and opt-in benches. InteractionHitch and EffectSwitchSettle stay in UI because they exercise simulator-only render delay and picture counters. | 2,711 class-seconds removed from the Dec 9 parallel data (FirstFive, ToolLatency, HideScene, UndoAtRest, LiquifyCadence); 99 bench cases are opt-in. Actual wall saving needs a new run. | Low | Disjoint declaration inventory, exact test IDs in the ship xcresults, gate enforces each device run and playcheck. | Dec 11: the owner chose iPad timings. |
| 3 | Disposable serial workers (above) | 1.06 GiB saved after one gallery run | Opt-in only, missing asset services | Recheck growth on longer runs and confirm no clones after full UI | no |
| 4 | ~~**Debug oracles shrink** (F6)~~ **measured Dec 10**: `OracleSweep` (`#if DEBUG`) keeps the exhaustive sweep in Release, a sample in Debug — the five plus LiquifyGrab's raster-grab and wall, the 3D shading sweep and the Rig trunk reach | MEASURED (loaded Mac, xcresults): the nine tests 881 → 198 s Debug; whole Debug tier 2,487 → 1,944 s test time at the first cut (wall 1,981 s), ~1,790 s INFERRED after the second (tiled lift and wall sample Twirl, 161 → 36 s and 46 → 3 s; HandFit 20 → 40 hands, 10 → 22 s) | Low | Debug 6,315 = static (`@MainActor func test` included), Release 6,315 unchanged; reds only the known ones (+ BUGS' MemoryBudget premise in Release). Mutation of each subject red in both forms; 20 hands missed a one-seed HandFit (first lost hand the 23rd), so Debug runs 40 | no |
| 5 | **Source checks and gesture replays** (F9), deferred until the fast tier moves to iPad | All 77 tests passed on the simulator in both Dec 19 batch 2 configurations. Source checks used 4.25 s Debug, 3.54 s Release. Moving them saves no builds or launches. | Low | Check each scan against mutated sources. Retain the eight Swift replays. | no |
| 6 | **Immediate New Canvas checks and one launch for the timeline gesture class** (§2.4) | MEASURED 4 launches → 1, 12 waits → 0 | Medium. Keep cold starts for reachability and tests that change preferences | Verify each sharing class serially in both orders, alone and after a failure | Dec 11 queue |
| 7 | **`PaintCore` framework + `PaintCoreTests` unit-test target** (3.3 A) | Test build no longer recompiles 147k lines; per-test floor 0.053 s → INFERRED ~1 ms (~330 s of the Release fast tier); logic runs on the iPad without Touch ID | Medium-high (big mechanical diff: `public` access) | Same test count before/after; app binary diff limited to symbol visibility; playcheck + full suite green | no |
| 8 | **Device-safe hooks** gated on the test bundle id (orientation per run: done, §4) | The full bundle can run on the iPad with hooks and in his orientation | **High** if wrong (his library) | A logic test + Release check that `Starg.PaintSoftware` honours no hook; ipad-test's owner-app version guard; first run on a spare folder only | **yes (Q3)** |
| 9 | **Coverage review of UI tests** (§2.3), deleting only mutation-proven duplicates | Dec 19 static review retained all tests | Medium | Per deleted test: each assert's mutation shown red elsewhere, listed in the PR | **yes (Q4)** |
| 10 | Split `PaintCore` into `PaintEngine` / `PaintModel` (3.3 B) | INFERRED largest compile a third of today's | Medium | As step 7 | no |

Steps 1–5 are independent and cheap; 6 and 7 are the big wins; 8–10 build on 7.

## 6. Questions for the owner

**Q1 — Resolved Dec 11.** Run FirstFive and the timed sweep only on the iPad. Use the simulator for correctness
and its dedicated memory playcheck. The commands are in [DEVICE.md](DEVICE.md).

**Q2 — Dec 11 queue.** Share a launch where safe. See §2.4 for the first class and verification.

**Q3 — Should the whole test bundle be able to run on your iPad, using a separate test copy of the app?**
The test copy (`Starg.PaintSoftware.tests`) has its own gallery and settings; your app would never obey a test command.
It would also let tests run the way you hold the iPad (landscape), which will at first turn up a batch of layout reds.
- (a) Yes, test copy only, landscape on the iPad *(recommended)*
- (b) Yes, but keep the iPad to logic tests and the ship-gate classes
- (c) No, keep full runs on the simulator only

**Q4 — When a screen test only re-checks something a fast test already proves, may it be deleted?**
Only after showing, for each of its checks, that breaking the code still turns another test red.
- (a) Yes, with that proof listed per deleted test *(recommended)*
- (b) Yes, but only for tests that check no picture and no timing
- (c) No, keep every screen test
