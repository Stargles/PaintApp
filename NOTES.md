# NOTES — TODO 15, Select panel "This layer / All visible layers" (tmp/dec2-selall)

## 1. Goal and done-bar
Switch in the Select panel: All visible layers makes a selection act on every visible drawing layer (raster +
vector). Owner rulings (TODO.md 15): (1) one Undo per drag across all taken layers, (2) Duplicate / To New Layer =
one new layer per source layer, (3) Copy = the picture as seen, all taken layers merged, (4) switch resets to This
layer each launch. Stages: 1 switch+targets+compound undo+Clear (DONE); 2 Move (vector+raster together, extend
`VectorFloat`, raster pixel work off main, preview keeps last whole picture); 3 Copy merged, Duplicate/To New Layer
per layer; 4 remaining actions, or hidden while spanning. Done-bar: logic tests mutation-tested; cold-start XCUITest
(new doc, one vector + one raster layer with ink, switch on, lasso both, drag, pixels moved on BOTH, one Undo
restores both); 1080×810 landscape screenshot looked at; fast tier Debug+Release with totalTestCount reconciled;
check-ui-identifiers/helpers; pbxproj dup check []; tools/playcheck.sh GREEN on own iPad 9 sim. No merge/install.

## 2. State
Branch tmp/dec2-selall, stage 1 committed at e378c4c7 (rebased on origin/main 3d625fe7). Nothing running. Own
simulator deleted. Evidence ~/PaintWork/dec2-selall-evidence/ (logs only; delete at close).
Stage 1 code:
- `SelectionLayerScope` enum (SelectionModels.swift, above `SelectionComposition`);
  `CanvasManager.selectionLayerScope` @Published (CanvasManager.swift, after `selectionComposition`), plain state.
- `selectionTargets(actedOnBy:in:) -> [SelectionTarget]` + `selectionSpansLayers` (SelectionModels.swift, above
  `recordingOwnsMoveBox`). All-visible = `kind.holdsPixels` && `isLayerEffectivelyVisible` && cel at playhead &&
  `selection.acts(onLayer:cel:)`.
- `withCompoundUndo(label:_:)` (CanvasManager+Undo.swift, above `withStructureTransaction`); `recordUndo` holds
  actions while `compoundUndoDepth > 0` (stored props `compoundUndoActions`, `compoundUndoDepth` next to the switch).
- Clear: `clearSelectionPixels()` loops targets inside `withCompoundUndo(.clearSelection)`, refuses whole with
  `.cannotEditDerivedSelection` if any target is an in-between; private body takes `inLayer:`;
  `admitSelectionContentWrite(at:inLayer:)`.
- SelectPanel: `layerScopeToggle` column ("All Layers", id `selectPanel.allLayersToggle`) after `subtractToggle`
  (loop modes only). Copy/Duplicate/To New Layer/Fill/Edit/editObjectTabs are HIDDEN while `selectionSpansLayers`.
- Tests: PaintSoftwareUITests/SelectionLayerScopeLogicTests.swift (6 tests, green with LassoMoveLogicTests 141/141;
  every assertion mutation-tested: visibility, clear span, undo order, compounding).
  PaintSoftwareUITests/SelectionLayerScopeUITests.swift is an EMPTY stub class (already in pbxproj; both files added
  by hand, dup check []): fill it with the cold-start test.
- NOT run yet: fast tier (Debug/Release), UI tests, check-ui-*, playcheck, screenshot.

## 3. Decisions and why
- Switch is not in AppSettings: owner ruling 4 + TODO 176 (Select switches reset each launch).
- A compound of ONE action records it unchanged (This layer behaves byte-for-byte as before).
- Locked/reference layers do not exist in the model; nothing to exclude. Value/transform/effect layers skipped.
- Hidden rather than disabled for not-yet-spanning verbs: a disabled tab with no reason reads as broken.

## 4. Dead ends
- `graphify query` fails in the worktree (graph.json gitignored): run it from the main worktree path.

## 5. Open problems
- **Move is NOT yet spanning**: `TopToolbar.toggleMove` -> `CanvasManager.toggleMove` (SelectionModels.swift ~1200)
  branches on `activeLayerIsVector`; with the switch on it still lifts the active layer only. Stage 2 must span (or
  refuse with a notice meanwhile). Plan: all-vector = `liftVectorFolderMove` (LassoMove.swift ~970) shape with
  `splitForLassoMove` per target instead of `liftWholeCel`; raster = a new part kind inside `VectorFloat` (piece +
  remainder per layer, lifted/landed off main). Raster `beginMove` / `commitFloatingPieceIfNeeded` do PixelOps
  canvas-sized work on main today — do not copy that.
- Undo per drag: vector float records per nudge via `registerVectorFloatNudgeUndo` (LassoMove.swift ~2060) — wrap
  a nudge's per-part registrations in `withCompoundUndo`.
- Clear's raster arm (pre-existing code) rasterizes + clears on main, now once per raster target: SCHEDULER debt
  multiplied by layer count; consider moving it off main.
- Under Enclosed, Clear raises the "caught nothing" notice per vector target even if another layer was cleared.

## 6. Gotchas
- Every new app source file must also join the TEST target's sources phase in pbxproj (logic tests compile app
  sources twice); stage 1 kept new code inside existing files to avoid that.
- Fixture: `CanvasFixture.manager(layerCount:1)` raster layer 0; `addVectorLayer()` makes it active;
  `CanvasFixture.setBakedContent` paints raster; read pixels via `PixelOps.rasterize(cel:canvasSize:)`.
- Another session's xcodebuild was live (PID 6489) — use your own sim + tools/simlock.sh.

## 7. Next step
`git fetch origin && git rebase origin/main`, create an iPad 9 sim, then stage 2: read `toggleMove` and
`liftVectorFolderMove`/`VectorFloatPart` (LassoMove.swift) and add the spanning lift.
