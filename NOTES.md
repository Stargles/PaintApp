# Ship bar, Dec 10 (4th worker) — hand-off notes (temporary: delete before this branch merges)

## 1. Goal and done-bar
Brief (orchestrator `local_67cea0ce…`): ship app code 3b52b962 (eraser fix 82d6f5c4). `tools/ship-gate.sh <sha>` GREEN:
(a) full UI suite LANDSCAPE on own iPad 9 sim, Release — **since Dec 10 the UI classes only** (every class outside the fast
tier, two clones; orchestrator: orientation cannot change a logic test); (e) fast tier Debug + Release on the sim;
(c) FirstFive + (d) sweep A/B/A/B vs 5e5bf15a on the iPad, Release; (b) playcheck. Evidence ~/PaintWork/ship-<sha8>.
Triage EVERY landscape red: test geometry → fix the test; something the artist can't reach/see at 1080×810 → product red,
fix at the root with a red-then-green test (then rebase on origin/main FIRST and rerun every piece). Report sha + gate
output as a table. Never install, never touch Starg.PaintSoftware/Photos, never archive a session.

## 2. State
- Work branch `tmp/dec9-landscape` (~/PaintWork/PaintApp-dec9-landscape; `tmp/dec9-shipfix` fast-forwarded to the same
  commit). App sources = 3b52b962's. Commits on top of 1ecb0231: ba7789a4 the seam (PaintUITestCase.suiteOrientation,
  PAINT_TEST_ORIENTATION, default landscape; portrait-restoring defers removed; gate requires `:landscape`), 533009c8 docs
  (TESTING/TEST_OVERHAUL/AGENTS) + BUGS MemoryBudget entry, d1df4f0e + 0ca5fa9b static-count fixes (attributes;
  only no-arg `test…()`) and (a) = UI classes on `-parallel-testing-worker-count 2` (UI 780 + fast 6310 = 7090).
- Release test build for this tree is in build/DerivedData-ship-Release (built at ba7789a4; test sources unchanged since):
  `test-without-building` reruns need no rebuild until you edit tests.
- Evidence held: (e) fast-debug + fast-release in ship-1ecb0231 (only the known reds; known-reds.txt in ship-3b52b962 has
  Scene3D + MemoryBudget). (c) firstfive ran GREEN on the iPad at 533009c8 (20:31 Dec 9, 1 = 1 static) but its folder
  ~/PaintWork/ship-533009c8 was DELETED by someone else's cleanup before 00:50 Dec 10 (with ship-9b68c93d, ship-a859fd7e)
  and the tree's copy was replaced — rerun it. NOT held: (a), (b), (c), (d).
- (b) playcheck RED at 1ecb0231 is VOID: HSV re-bake 39.7 s vs 30 s bound, run while my 4-clone suite held 16 GB swap
  (simlock's 30-min starvation bound let the timing run start beside it). Rerun on a calm Mac.
- (d) all four sweep runs exit 2 at 23:19 Dec 9: "the iPad is LOCKED". Rerun when unlocked (pm-watch tells the owner).
- Nothing of mine is running. Own sims: C47C7AFF-AFDF-4A22-9225-8B223EB69ECF (dec9-landscape), 9CFD410A-… (dec9-shipgate).

## 3. Decisions and why
- Seam default is landscape even with the env unset (brief: "default landscape"); `portrait` opts out; anything else throws.
- Landscape triage evidence: ~/PaintWork/ship-shipfix-triage/LANDSCAPE_TRIAGE.md (also in the side-session notes folder):
  66 deterministic reds (run 2, calm Mac, 2 clones) grouped G1/G2/G3 geometry, R? reach checks, P? product candidate.
  Run 1's other 39 reds passed in run 2 = environmental (overload).
- Root of nearly all: at 1080×810 the timeline fills the bottom ~36%; tests draw/probe at canvas.host fractions chosen in
  portrait. Fix in the test: place gestures/probes inside `visiblePaperRect` / `rowAboveTheDock` (PaintUITestCase).

## 4. Dead ends
- "App laid out landscape on a portrait screen" (the Glare PNG) — wrong: an `app.screenshot()` PNG in landscape is stored
  sideways/unrotated. Read the run's .mp4 instead: `ffmpeg -sseof -0.5 -i <mp4> -frames:v 1 -vf transpose=2 out.png`.
- Whole-bundle run on 4 clones: 3 h, 16 GB swap, owner on the Mac — never again; (a) is UI classes on 2 clones now.

## 5. Open
- **PRODUCT RED (BUGS.md "Landscape: with an effect bar up…")**: `DrawingView.swift:123` lifts the dock over the rail AND the
  timeline's anchored menus at once; fix = timeline menus always above the dock. Its sibling test
  testAnEffectBarThatRunsOntoTheOptionsPanelStandsAboveIt fails only its portrait premise → set `.portrait` in that test.
- (was P?) LayerPanelControlsUITests testAnEffectBarOnANarrowWindowLeavesTheTimelinesMenusAboveIt / …RunsOntoTheOptionsPanel…:
  in landscape the effect bar's card (Brightness/Contrast) draws OVER the Onion Skin panel (screen: run2 mp4). If a real
  artist state, it is a product red (z-order of the effect card vs timeline menus) → fix + rebase + rerun all.
- R?: ColorPickerLive ×3 (Colour button visible; panel never opened from the test's tap), TimelineRuler (collapse button
  visible at the end), Recolor, SceneRecording — likely geometry; confirm per test.
- 60 geometry reds to fix (G1 12, G2 16, G3 32). Suggest split by file across workers; each reruns its classes with
  `test-without-building` after a Release build-for-testing under buildlock.

## 6. Gotchas
- Parallel xcodebuild logs have no failure text: read `xcresulttool get test-results summary` (run2: landscape-run2/).
- simlock's HEAVY_WAIT (30 min) lets a SIMLOCK_TIMING run start beside a heavy job if pressure is level 1 → void timings.
- `testCaseWillStart(_:)` in RunnerInFront matched the old static regex; `@MainActor func test…` did not.

## 7. Next step
Read LANDSCAPE_TRIAGE.md; settle P? first (read LayerPanelControlsUITests' two tests + the run2 mp4). Rerun a class:
`cd ~/PaintWork/PaintApp-dec9-landscape && tools/simlock.sh xcodebuild test-without-building -project PaintSoftware.xcodeproj
 -scheme PaintSoftware -configuration Release -destination "platform=iOS Simulator,id=C47C7AFF-AFDF-4A22-9225-8B223EB69ECF"
 -derivedDataPath build/DerivedData-ship-Release -only-testing:PaintSoftwareUITests/<Class> -parallel-testing-enabled NO`
Sweep when unlocked: ~/PaintWork/ship-shipfix-triage/ipad-chain.sh minus its firstfive line (files into ship-533009c8).
