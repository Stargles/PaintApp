# NOTES — TODO 11 Liquify L4–L6, second successor's hand-off (delete before merge)

## 1. Goal and done-bar
Brief (Dec 6): (1) owner's ruling — a stroke started while a raster lift computes is drawn at once and lands after
it, never refused; live picture shows it over the lifted result; undo = Liquify step then stroke step; main never
waits; logic test + UI test (liquify, lift, draw at once, both land, undo twice). (2) mutation checks; Release lift
bench (`LiquifyBench.testTiledLiftAt5000Squared`, `TEST_RUNNER_PAINTAPP_BENCH=1`, iPad 9 sim, CPU idle noted; fix the
whole-canvas flatten only if it dominates and the fix is small); fast tier Debug + Release (xcresult count = static
`func test` count); UI classes LiquifyUITests, LiquifyRasterUITests, Puppet*, Move*; `tools/playcheck.sh <udid>`;
pbxproj dup check `[]`; LIQUIFY.md + TODO 11 updated (prune); 2–3 screenshots in `~/PaintWork/dec6-liq4-evidence/`.
(3) rebase on origin/main, delete NOTES.md, commit. **No merge, no push.** Report: what changed, gate counts, measured
costs, screenshot paths.

## 2. State
Worktree `~/PaintWork/PaintApp-dec6-liq4`, branch `tmp/dec6-liq4`, head `7cde7a73` (+ this NOTES commit). Simulator:
UDID in `~/PaintWork/dec6-liq4-udid` (iPad 9 "dec6-liq4"; delete when done). Logs: `~/PaintWork/dec6-liq4-evidence/`.
**Running when I stopped:** run-ruling4 failed to *compile* (`beginVectorFloat`'s `showHeldInk(covering: [])` lacked
the new argument; fixed to `heldEdit: nil`, the old behaviour). Re-queued as run-ruling5 (the two new UI tests) →
`~/PaintWork/dec6-liq4-evidence/run-ruling5.log`; simlock slots were held by other sessions, machine 0.7 % idle.
Results so far: Debug `LiquifyRasterLogicTests` 28/28 green incl. the new
`testAStrokeDrawnDuringTheLiftLandsAfterItAndUndoTakesItThenTheLiquify` (run-ruling1.log). The brush UI test FAILED
twice before the display fix in `7cde7a73` (stroke invisible after pen-up; no notice; tool switch + stroke were
within the 4 s hold) — the fix is unverified until run-ruling4.log reads.
pbxproj dup check `[]`, check-ui-identifiers / check-ui-helpers clean (at `7cde7a73`, no pbxproj change on branch).

## 3. Decisions and why
- **Scope: raster-layer strokes (brush and eraser).** `CanvasView.prepareStroke` passes `strokeBehindLift` for
  `.raster` layers only. Vector-layer strokes and a second Liquify during a lift stay refused out loud: a vector stroke
  registers at pen-up and Mode 3 cuts during the drag (either breaks the Liquify's `celIdentity` check → Liquify
  dropped); a second Liquify needs the first's lifted pixels as source. **Owner question for the report.**
- **The commit waits, not the stroke**: `commitRasterStroke` → `holdWaitingStroke` (picture in `unlandedInk` at
  `UnlandedInk.Picture.landsByID` = Int.max, removed by `remove(id:)`) + `CanvasManager.landAfterLiquify` (FIFO in
  `liquifyEndWaiters`; `landingsBehindLiquify` counts). Landing resolves the cel's raster **from the model** (the
  Liquify swaps the raster object) and the tool captured at pen-up; `landRasterStroke` split out of
  `commitRasterStroke`; `registerRasterUndo` takes `tool`. `onStrokeEnded` at landing only when the view has no live or
  waiting stroke (keeps the host live/unblanked meanwhile).
- **Undo with strokes waiting queues behind them** (`takeBackLiquify`): #1 stroke, #2 Liquify. None waiting → old
  take-back with cancel.
- **Tool switch during a lift passes** (`commitAllInteractiveState` early `true` while lifting) — otherwise tapping the
  brush after a Liquify was itself refused (found reading TopToolbar).
- **Display**: Liquify held surface now inserted beneath `heldInkView` (`presentHeldEdit`; the held-*derivation* surface
  is unchanged). `UnlandedInk.displayPlan(placement:coveringPaths:heldEdit:)`: the edit hole covers only pictures that
  wait on a base, not `landsByID` ones; returns `heldEditHole` (newer replacements) → `punchHeldEdit` masks the surface
  (mask mapped into the surface layer's own space: it is positioned at the window origin and scaled by 1/scale).
- **Eraser backdrop**: `prepareStroke`'s third value is now `CelContentPicture?`; `CanvasView.eraserBackdrop` uses the
  held Liquify frame during a lift on that layer (unposed only); `installContent` rebases a live scratch when the raster
  object changes (`StrokeScratch.rebase`, `role` now `private(set) var`). `.rendered(image)` now draws into `window`
  (the one old caller passed a full-canvas window — same pixels).
- **UI-test hook** `-uiTestHoldLiquifyLift <s>` read from UserDefaults inside `#if targetEnvironment(simulator)` in
  `commitLiquify`'s lane job (no new file → no pbxproj edit).
- Bench: `testTiledLiftAt5000Squared` now also prints `cancelledBeforeFlattenMs` (map only). Flatten + one tile ≈
  `cancelledAfterFirstTileMs − cancelledBeforeFlattenMs`.

## 4. Dead ends
- Brush UI test v1/v2: stroke invisible after pen-up — the held Liquify surface sat above `heldInkView` and its hole
  clipped all held ink. Fixed in `7cde7a73` (not yet seen green).
- Don't stack `until` waiters on one log (I did; stopped them). Foreground waits cap at 600 s.

## 5. Open / hypotheses
- Eraser UI test (`testAnEraseWhileTheLiftComputes…`) is new and unrun; tolerances (≤3 probe differences) are guesses.
- `punchHeldEdit` mask is applied only when `showHeldInk` recomputes; a surface re-placement while a hole is up would
  leave it stale (only reachable with a live eraser over a *live* Liquify — impossible).
- Predecessor's: GPU `waitUntilCompleted` per tile on the lift lane (rule 1 is main only; §4 R1-slot point still open).
  `testUndoDuringTheLiftCancelsTheReplayAndNothingLands` may race.

## 6. Gotchas
- Build only from `~/PaintWork`; xcodebuild needs the sandbox disabled. simlock is not FIFO; other sessions held both
  slots for 1 h+. Export xcresult attachments: `xcrun xcresulttool export attachments --path <xcresult> --output-path
  <dir>` then read `manifest.json` for names.
- `PaintUITestCase.drawLine` uses the current tool; `toolbar.brushButton` / `toolbar.eraserButton` select tools.

## 7. Next step
1. Read `run-ruling5.log` (and the xcresult attachments) — if the brush test is still red, find out why with temporary
   NSLogs + `xcrun simctl spawn <udid> log show --last 10m --predicate 'eventMessage CONTAINS "X"'`.
2. Mutation checks (commit first): `takeBackLiquify` queue branch removed → logic test red; `landAfterLiquify` runs the
   landing at once → red; `prepareCanvasEdit` refuses `strokeBehindLift` → red; no `holdWaitingStroke` → brush UI red;
   no `punchHeldEdit` → eraser UI red; plus predecessor's list (tiles written immediately in `liquified` →
   `testTheTiledLiftIsTheReferencePictureAcrossTileEdges` red; `sourceBounds` shrunk by 1 → red; drop
   `held.liftCancel.cancel()` → undo test red; drop `updateNibRing(at: nil)` at lift → raster UI test red).
3. Release bench, fast tier Debug + Release, UI classes, playcheck, fill LIQUIFY.md §8.3 "FILL" + TODO 11 text
   (replace "(the branch refuses it; change that)"), screenshots (`liquify-stroke-during-lift`, `liquify-erase-during-lift`
   attachments are good candidates), rebase, delete this file, commit.
