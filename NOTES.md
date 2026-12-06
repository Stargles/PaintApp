# NOTES — TODO 11 Liquify L4–L6 (worker hand-off, delete before merge)

## 1. Goal and done-bar
Brief: build LIQUIFY.md §8 steps L4 (lift as a tiled R1 replay with per-tile checkpoints; notice names the cause),
L5 (nib ring), L6 (gates: playcheck assertion, scheduler trace assertion, device bench). Per step: mutation-checked
logic tests, a UI test driving it the artist's way, per-tick and lift cost MEASURED (iPad 9 sim, Release, CPU idle
recorded), fast tier Debug + Release green (xcresult count = static `func test` count), Liquify/Puppet/Move UI
classes green, pbxproj dup-id check `[]`, LIQUIFY.md + TODO 11 updated (prune). Commit on `tmp/dec6-liq4`, no merge,
no push. Evidence in `~/PaintWork/dec6-liq4-evidence/` (2–3 screenshots for the owner). Report to the orchestrator.

## 2. State
Worktree `~/PaintWork/PaintApp-dec6-liq4`, branch `tmp/dec6-liq4` off `aae8f869`. See `git log origin/main..`.
Own simulator: UDID in `~/PaintWork/dec6-liq4-udid` (iPad 9, "dec6-liq4") — delete it when done.
Logs: `~/PaintWork/dec6-liq4-evidence/` (build-debug.log, logic1.log).

## 3. Decisions and why
- **L4 lift = map once, then per-tile resample** (`CelPixelSnapshot.liquified(by:through:engine:isCancelled:)` →
  `.unchanged/.moved(RasterSource)/.cancelled/.refused/.failed`). The map cannot be built per output tile: L2's
  batch-read rule (§8.1) makes batch k read the map batch k−1 wrote, anywhere in the batch's union. So: fill the whole
  sparse map (`LiquifyDabs.fill`, GPU else CPU), flatten the tiers once into the new canvas (the one canvas allocation
  the commit needed anyway), resample each *written* map tile (`WarpMap.sourceBounds(of:)` = the source it reads),
  checkpoint `isCancelled` between tiles, hold the moved tiles and write them only after all are made (a tile's source
  can lie under another tile — a grab carries ink across tile edges).
- Deleted whole: `CelPixelSnapshot.Patch`, `liquified(by:in:…)`, `committing`, the `patch` field/param of
  `CelContentPicture` (every caller passed nil), `LiquifyProcedure.window/backingWindow`, `LiquifyDabs.picture` /
  `referencePicture` (moved to `LiquifyGrabLogicTests.swift` as a test-only extension — no product caller left).
- **Cancel**: `HeldLiquify.liftCancel` (a `CancelToken`), set by `takeBackLiquify` (Undo mid-lift); the lane job's
  own scheduler token is discarded by `LatestWins`, hence our own.
- **Notice names the cause**: new `CanvasNotice.Kind.liquifyNeedsMemory` ("Not enough memory for Liquify on this
  screen — nothing was changed…"), raised when `LiquifyLive.prepare` is refused (`wasRefused`) or the lift answers
  `.refused`. Unreadable pixels keep `.drawingSourceUnavailable`.
- **L5 was already built in L3** (§8.2, `updateNibRing`); L5 here = §9.4's proof added to
  `LiquifyRasterUITests.testColdRasterPaint…`: ring pixels seen around the held finger at the dab's size, trace
  diameter = dab × screen scale ±1.5, no ring pixels after lift.
- **L6 playcheck**: a Liquify grab on the end point of frame 5's stroke (vector Liquify moves points only, and the
  seeded strokes are two-point lines — grab an end point), asserts ink at the lift point and no new `liquify*` entry
  in `r1lateBy:`; the routine's final no-notice check covers `liquifyNeedsMemory`.
- Owner-facing choice left open by the spec, picked simplest: **a new gesture while the lift computes stays refused
  out loud** (no input queue). Report it for the owner to confirm.

## 4. Dead ends (and first results)
- First logic run (logic1.log, 89 tests, 87 green): `testTheLiftLandsWhereTheLivePictureShowedIt` green — lift dot
  1041.008 vs live 1041.0 (canvas pt); with the wall, nothing past it (both live and lift squeeze the dot away, §8.2).
- GPU tiled lift vs the CPU *reference* differed by 213 levels at a few texels of a hard 100-pt push: the known
  squeezed-band aliasing (§8.1), not tiling — the test now asserts GPU tiled == GPU whole picture exactly, and fewer
  than 0.1 % of texels off the reference by > 2. CPU tiled == CPU reference exactly (push, twirl).
- `testALiftRefused…`: XCTest garbled its thrown error into a bogus "library.json" Cocoa error ("Exception attempting
  to serialize sanitized error"). Real cause: `RasterResidency.admit` asks `makeRoom` on *every* allocation, so
  `makeRoom: { _ in false }` refuses even the source. Now a valve: open while the source is made, shut before the lift.
- The tiled test took 278 s in Debug with CPU checks on all four modes; now CPU only for push and twirl.

## 5. Live hypotheses / open problems
- The lift's dominant raster cost is probably the whole-canvas CG flatten (95 MiB at 5000²), not the tiles. If the
  bench shows it over 100 ms, a single-tier cel could copy the lease's bytes instead of a CG draw. MEASURE first
  (`LiquifyBench.testTiledLiftAt5000Squared`, `TEST_RUNNER_PAINTAPP_BENCH=1`, Release).
- GPU waits (`waitUntilCompleted`) on the lift lane per tile — rule 1 is main only; §4's "lane holds no R1 slot while
  the GPU runs" is still open (LatestWins has no async-completion job).
- `testUndoDuringTheLiftCancelsTheReplayAndNothingLands` may race (the lift may finish before the take-back); it
  asserts the token and the outcome, not that a tile was skipped.

## 6. Gotchas
- Build only from `~/PaintWork`; xcodebuild needs the sandbox disabled. Machine was 0 % idle (other workers):
  a Debug build took ~15 min.
- `PaintSoftwareUITests` compiles app sources, so UI tests may use `StrokeGeometry`, `BrushLibrary`, `ToolProfiles`.
- `paperRect(in:)` default canvas 2048 is fine for any square canvas.

## 7. Next step
Status: Debug logic classes LiquifyLogic, LiquifyRasterLogic, LiquifyLiveLogic, LiquifyGrabLogic, WarpMapLogic and the
4096 residency test are all green (logic1–3.log; tiled test prints `LIQUIFY TILED LIFT … mapTiles=2`). Nothing else
was run: no mutation checks, no Release, no bench, no fast tier, no UI classes, no playcheck, no docs.
First: mutation-check the new assertions
(write tiles immediately in `liquified` → `testTheTiledLiftIsTheReferencePictureAcrossTileEdges` red; shrink
`sourceBounds` by 1 → red; drop `held.liftCancel.cancel()` → undo test red; drop `updateNibRing(at: nil)` at lift →
raster UI test red). Then Release bench, fast tier Debug+Release, UI classes LiquifyUITests, LiquifyRasterUITests,
Puppet*, Move*, playcheck (`tools/playcheck.sh <udid>`), docs.
