# NOTES — TODO 11 Liquify L3 (worker handoff; temporary, delete before merge)

## 1. Goal and done-bar (parent's brief, Dec 5)
L2 is accepted but stays off main; L3 goes on the same branch `tmp/dec5-liq2`, and L2 and L3 merge together.
L3 = LIQUIFY.md §8 row L3 + §9.2 + §8.1 amendments (batch-exact map; follower = pen at power ≥ 1):
- the incremental live lane at display resolution;
- screen-bounded admission at touch-down, coalescing, and the presenter hand-off;
- the in-between base evaluated once (moot: Liquify on an in-between is refused, Dec 4);
- edit boundaries queue instead of settling on main;
- the `NSCondition` wait and `settlePendingLiquifyProcedure` on main deleted.

Done when all of these hold:
- The same stroke (Round Soft 300, 100 % grab, 1,500 px, 5000²) has a per-tick cost that is flat in gesture length and under a frame. MEASURED, with machine load noted, in two interleaved runs.
- Nothing canvas-sized runs on main.
- Fast tier Release is green, read from the xcresult.
- LiquifyUITests and LiquifyRasterUITests are green.
- New tests are mutation-checked.
- The branch is rebased on origin/main, and the pbxproj duplicate check prints `[]`.

Report to the parent in under 40 lines, as for L2, with `BRANCH: tmp/dec5-liq2`.

## 2. State
- Branch `tmp/dec5-liq2`. The L2 commits are the 6 below 7413a4d6; this handoff's commit adds L3's core (see `git log`).
- Committed and tested:
  - `Engine/Warp/LiquifyLive.swift`: the map and picture over the visible region at `min(1, screen px/pt)`; `offer` on main, `advance` on the lane; `liveBytes` admitted once.
  - `LiquifyField.slice(_:)`.
  - `LiquifyLiveLogicTests` (4 tests).
  - `LiquifyBench.testLiveTickAt5000Squared`.
- LIQUIFY.md §8.2 holds the core's measured results (3.0–3.6 ms a tick, flat). Release Liquify suites: 98 tests, the last red one was a test bug (fixed in b02033f4, not re-run); the fast tier has not been run on the L3 commits.
- Not yet wired into the app: nothing calls `LiquifyLive` outside the tests. The app still runs L2's per-tick whole-gesture resolve.
- My simulator: `dec5-liq2` (A37B0888-10F7-447B-80B5-9B833C653A47), shut down; reuse it or delete it. Build products are in `build/DerivedDataRelease` (Release, at b02033f4).

## 3. Decisions and why
- **The live picture is the cel's whole content in the region, warped as pixels, vector ink included.** The lift replays exactly: points forward-mapped, pixels at full resolution. This was chosen over forward-mapping vector points per tick for budget. Consequence: live vector lines thicken where stretched, and the commit does not. If the owner objects, the per-tick vector path is: keep the live elements, apply `field.slice(new)` to the points the slice's bounds touch, and redraw ink over the dirty rect on top of the warped backing.
- **One map read per tick (batch).** Coalesced ticks are one batch. Byte-identity holds only against the *same* batching (tested).
- **Main never resolves a procedure.** An edit boundary while the lift is still computing is handled as follows:
  - **Undo:** takes the Liquify back and the press is spent. This is the fill precedent, `CanvasManager+Fill.swift` "An Undo pressed while a fill is still drawing".
  - **Any other boundary:** refused (`prepareCanvasEdit` returns nil), so no stroke is lost silently. A true input queue is L4's or the owner's call; write it into LIQUIFY.md §8.2 as a ruling.

- **Pinned core** (`LiquifyLive.pinCore`): each tick writes the map exactly inside the narrowest grab core seen, as
  `M(y) = y − T` (T = the follower's travel since touch-down). Without it a once-a-tick bilinear read wears in the
  exact zone around the pen by about a texel a tick, and the error then compounds: MEASURED, 1 dab a tick at half
  resolution — the dot was 0.15 texel off at tick 20, 2.8 at 60, 41 at 100 and 114 at 126, on CPU and GPU alike. Not
  applied with a selection, because the wall can stop part of the core (open: the slip returns there).
- **Measured 5000² live tick** (before pinning, Release, simulator, CPU 57–69 % idle, two passes): median
  5.2/5.0/4.9 ms and 3.2/2.9/3.3 ms over the first, middle and last thirds of the stroke — flat. The first tick is
  10–55 ms: it makes and uploads the textures, so the app must do that at touch-down. Pinning adds a second command
  buffer a tick; re-measure.

- **Mutation-checked** (b02033f4): with a tick that never records what it took, and with the screen-scale cap removed, all four `LiquifyLiveLogicTests` went red; with no pinned core the pen test went red (114 texels).

## 4. Dead ends
- Widening the grab core to 3 grid texels (`LiquifyField.minimumCore`, still in the code, set by `offer`) did not
  change the slip at all (the core was already 3 texels). Erosion, not core width, was the cause.
- Re-rendering only the dirty rect *exactly* from the original, with no persistent map, is NOT flat. A 100 % grab's pen texel backtracks through every dab to touch-down, so the cost grows with the stroke.
- Rebuilding `PackedSampleRun` per sample in `holdLiquify` is O(n) per tick on main. Pack once, at lift.

## 5. Live hypotheses and open problems
- Diffusion (§11) is settled for the core by the pinned core (§3). The swept band behind the pen still smears a little each tick (the stretched wake); not yet compared with the lift's full-resolution picture (§9.3).
- The presenter's full-surface draw of a 1620² image each tick is constant (~2–4 ms INFERRED), not yet measured inside the app.

## 6. Gotchas
- `WindowSurfaceView` presents only if `drawn == window`. For a scaled live surface, pass `window` in grid texels (`origin = region.origin × scale`) and `placement = scale(1/scale)`. `placeLayer` puts it at `region.origin`.
- `takeDownHeldEdit` falls back to `final.presentation(...)` on main when the last tick wasn't presented. A live procedure must not resolve there; guard with `isResolved`.
- `CanvasView`'s frame-recipe path (~line 2595) also draws the liquify presentation, via `RenderedWindow.draw` (`image.draw(in: window)`). A `UIImage(cgImage:, scale: live.scale)` with window = region works there unchanged.
- `snapshot.committing(patch)` is a canvas-sized render. Today it runs in the finish callback on main (`commitLiquify`). Move it into the lift procedure's resolve on the lane.
- ~70 test references use the old procedure lifecycle (`didPresent`, `settlePending`, `isPending`, `resolutionCount`, `finishWhenPresented`) in LiquifyLogicTests, LiquifyRasterLogicTests and RasterResidencyLogicTests. Rewrite them to the new lifecycle; do not keep a shim.

## 7. Next step: wire it in
1. `LiquifySession` gains `live: LiquifyLive?`.
   - Build it in `StrokeCanvasView.beginLiquifyGesture`: visible rect = `convert(window!.bounds, from: nil) ∩ bounds`, plus one max brush radius; ppp = `convert(CGRect(x: 0, y: 0, width: 1, height: 0), to: nil).width × screen.scale`.
   - The touch-down picture is `CelContentPicture(...).rendered(placement:, scale:)` over the region, made on the lane, lazily on the first tick. Refusal → a notice before any ink moves.
2. `holdLiquify`:
   - after `session.include`, call `live.offer(session.field)`;
   - per tick, a live `LiquifyProcedure` whose resolve is `live.advance()` + `live.image()` → `RenderedWindow(window: region)`;
   - no `PackedSampleRun` per tick.
3. `StrokeCanvasView.presentHeldEdit`: the live branch (scaled window, see §6). `replacementFootprint` = the region path.
4. `commitLiquify`:
   - a lift procedure, as L2 does today, resolved on its own `LatestWins` lane;
   - it also computes `committing()` there;
   - it lands on main with no computation;
   - the landing edit keeps the last live tick, so the host freezes the presented live surface until the base lands.
5. `prepareCanvasEdit`: as in §3. Delete `settlePendingLiquifyProcedure`, `settlePending`, the `NSCondition` and `finishWhenPresented`/`didPresent` commit driving.
6. Tests:
   - rewrite the old-lifecycle tests;
   - add §9.2's UI trace (main spans ≤ 4 ms, no main job named liquify) if cheap;
   - run the fast tier Release, the Liquify UI tests and two bench passes.
