# NOTES — TODO 15, Select panel "This layer / All visible layers" (tmp/dec2-selall)

## 1. Goal and done-bar
Switch in the Select panel ("All Layers", `selectPanel.allLayersToggle`): a loop acts on every visible drawing layer
(raster + vector). Owner rulings (TODO.md 15): (1) one Undo per drag across all taken layers, (2) Duplicate / To New
Layer = one new layer per source layer, (3) Copy = the picture as seen, all taken layers merged, (4) switch resets to
This layer each launch. Stages: 1 switch+targets+compound undo+Clear (DONE); 2 Move across layers (DONE); 3 Copy
merged, Duplicate/To New Layer per layer (NOT STARTED); 4 remaining actions, or hidden while spanning. Done-bar per
stop: logic tests mutation-tested; cold-start XCUITest; landscape screenshot looked at; fast tier Debug+Release with
totalTestCount reconciled (static 5820); check-ui-*; pbxproj dup []; tools/playcheck.sh GREEN on own iPad 9 sim.
No merge/install.

## 2. State
Branch tmp/dec2-selall; stage 2 code head 823f8ee1. Gates at 823f8ee1: fast tier Release 5820/5820 (4 skipped,
static 5820); Debug 5819/5820 before the trilinear fix, fixed test + scope tests re-run green; playcheck GREEN (app
peak 1122 MiB); check-ui-* clean; pbxproj dup []. Own sim deleted; nothing running. Evidence ~/PaintWork/dec2-selall-evidence/
(logs, gates.out, landscape-1080x810-after-redo.png; delete at close).
Stage 2 code (all in existing files, no pbxproj change):
- `RasterFloatPart`, `VectorFloat.rasterParts`, `.spansLayers`, `VectorFloat.rasterPieceMap(...)`,
  `MoveBoxInk(of:rects:)` — CanvasManager+LassoMove.swift top.
- "Spanning Move (TODO 15)" section at the end of CanvasManager+LassoMove.swift: `beginSpanningMove` (freezes raster
  targets as `PixelOps.FrozenCel`, cuts piece+hole off main via `spanningLifts` LatestWins, R1), `finishSpanningLift`
  (main: drops a stale cut, splits vector targets, raises ONE float), `requestRasterMoveLanding` (per-cel LatestWins:
  hole + piece through the box map, off main, memory admitted), `finishRasterMoveLanding`, `restoreRasterBeforeLift`,
  `rasterMoveShows`, `rasterMoveShown(celID:)`. Stored state in CanvasManager.swift after `compoundUndoDepth`.
- `toggleMove` (SelectionModels.swift) branches to `beginSpanningMove` when the switch is on; membership change
  re-lifts spanning; `handleActiveContextChanged` sets a spanning float down only on a frame change.
- `applyToVectorFloat` requests each raster part's landing; `registerVectorFloatNudgeUndo` carries raster parts in
  the SAME recordUndo (undo: first nudge → exact before-lift raster, later → landing at old map; redo → new map).
- View: LayerHostView `showRasterFloat/endRasterFloat` (canvas-sized container + piece UIImageView, CA map);
  CanvasView `updateRasterFloats`, `bakedSourceToDisplay`/`isFloatingMoveSource` honour raster parts; spanned hosts
  bind no raster while hole + piece show; `updateTransformOverlay` anchors on any part.
- Tests: SelectionLayerScopeLogicTests 10 (4 new Move tests; mutations m1–m4 each red), SelectionLayerScopeUITests 1
  (landscape, cold start; passes; with LassoMoveLogicTests 141: 152/152).

## 3. Decisions and why
- Raster cel is a function of the box: every nudge lands hole+piece at the box's map since the lift (off main),
  so Undo/Redo just ask for the picture at the restored map — no per-step bitmaps; one step with the vector edits.
- The vector nudge already records ONE step for all parts, so `withCompoundUndo` was not needed for Move.
- Display keeps hole + piece until a landing is written (SCHEDULER §3.10); the landing then replaces both at once.
- Lift is async: Move tap → float appears when the off-main cut lands.
- Undo cost of raster parts charged once, on the first-nudge step (piece + canvas hole bytes).

## 4. Dead ends
- `graphify query` fails in the worktree (graph.json gitignored): run it from the main worktree path.
- XCUITest landscape screenshots carry an EXIF rotation; strip the `eXIf` chunk to see raw pixels.
- Rotating mid-test for the screenshot gave a half-relaid-out picture; launch in landscape instead.

## 5. Live hypotheses and open problems
- A stroke on a raster cel while its landing is in flight: the landing is dropped (`over` identity guard), leaving
  that cel where the stroke found it; undo history then disagrees. Rare (~100 ms window); untested.
- Clear's raster arm (stage 1) still rasterizes on main once per raster target (SCHEDULER debt).
- Hidden while spanning (stage 1): Copy, Duplicate, To New Layer, Fill, Edit, editObjectTabs. Stage 3 is next.
- Raster pieces are not masked by the layer's alpha mask while floating (same as the single-layer raster Move).
- Not tested: spanning Move under a transformation layer (landingPose path), Freeform/Distort on raster parts.

## 6. Gotchas
- App target defaults to MainActor; the test target does not: wrap LatestWins calls in `MainActor.assumeIsolated`.
- A host given a nil raster picture records it as that raster's (installRasterImage) — fixed by binding no raster
  on spanned hosts while hole + piece show; any new path that rewrites a hidden host's cel must do the same.
- `handleActiveContextChanged` runs on every Move-box lift; anything keyed to "the active layer's part" commits.
- Fixture: `CanvasFixture.manager(layerCount:1)` raster 0; `addVectorLayer()` makes it active; spin the main run
  loop for R1 landings (`spin(until:)` in the logic tests). Paper outside a selection is hatched, not white.

## 7. Next step
Stage 3: Copy merged
(`preparedSelectionCopy` in SelectionModels.swift → flatten all `selectionTargets` off main), Duplicate/To New Layer
per source layer, un-hide each in SelectPanel as it works.
