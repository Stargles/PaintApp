# NOTES — TODO 15, Select menu "This layer / All visible layers" (tmp/dec2-selall)

## 1. Goal and done-bar
Select panel switch **This layer / All visible layers**. All visible: the selection takes the content of every
visible layer under it (raster + vector, each by its own rules); Move/transform move all of it together; Copy,
Duplicate, To New Layer, Fill, Edit band (Colour/Brush/Size/Opacity), Clear act across those layers, each ONE undo
step. This layer = today, unchanged. One Move path (extend `VectorFloat`), membership belongs to the selection
(LASSO_MOVE §5.26). SCHEDULER: no canvas-sized work on main in the multi-layer float; preview keeps last whole
picture. MemoryBudget bounds the float; nothing refused for memory.
Done-bar (brief): logic tests mutation-tested; cold-start XCUITest (2 visible layers, All visible, lasso both,
drag Move, pixels moved on BOTH layers, one Undo restores both); 1080x810 screenshot looked at; fast tier
Debug+Release reconciled; check-ui-identifiers/helpers; touched UI classes -only-testing; pbxproj by hand,
dup-id check []; tools/playcheck.sh GREEN; NOTES.md deleted in final commit. No merge, no install.

## 2. State
Worktree ~/PaintWork/PaintApp-dec2-selall, branch tmp/dec2-selall from origin/main 5bb7323b. NO code written yet:
first worker spent its context orienting and handed off (it was over the 200k-token handoff line). Nothing running.
Evidence dir ~/PaintWork/dec2-selall-evidence/ (empty). No simulator created.

## 3. Decisions (proposed, not yet built) and why
- **Scope is plain model state, not AppSettings.** `@Published var selectionLayerScope: SelectionLayerScope`
  (`.thisLayer` default, `.allVisibleLayers`) on CanvasManager. Brief said "persists like the panel's other
  settings (AppSettings via AppSettingsKeeper)" — REFUTED: EditorState.swift header records owner ruling TODO (176):
  "the Select and Move switches, the selection mode" reset each launch with no persistence code;
  `selectionMembership`, `subtractsSelection`, `allowsPaintingOutsideSelection` are not in AppSettings. Owner Q.
- **Which layers are taken** (one function, e.g. `selectionTargets(in walk:)` beside `displayedCel(actedOnBy:)`
  SelectionModels.swift:936): `kind.holdsPixels` (raster, vector) only; effectively visible (layer AND every
  ancestor folder `isVisible`); a cel shown at the playhead; `selection.acts(onLayer:cel:)` (a tapped set stays
  one-cel, §5.30). Folders: descend (a folder holds no ink). Value/transform/effect layers: skipped (no ink); a
  transform layer still poses the layers under it through `DisplayedCel.inheritedPose`, as today. `alphaMask` is a
  layer attribute, not content: the layer's ink moves, the mask stays (same as This layer today).
  **Locked and reference layers do not exist in the model** (Layer.swift has no lock/reference field;
  `isFillReference` is only the Fill tool's sampling flag) — brief premise refuted; nothing to exclude.
  Derived in-between under the playhead on any target: refuse whole with `.cannotMoveDerivedFrame`, as
  `liftVectorFolderMove` does (no silent partial move, §5.24).
- **One undo step across layers**: a generic `withCompoundUndo(label:_:)` around `recordUndo`
  (CanvasManager.swift:1817): while open, `recordUndo` appends entries to a pending list; on close one
  `history.record` with undo in reverse order, redo in order, cost summed, spillables concatenated, prepares AND'ed.
  Nest-safe like `withStructureUndo`.
- **Per-layer actions take a layer index** instead of reading `currentLayerIndex` (75 uses in SelectionModels,
  14 in +SelectionEdit, 15 in +LassoMove). E.g. `clearSelectionPixels(_:at:)` SelectionModels.swift:2419 and
  `admitSelectionContentWrite` :2309 hard-code `currentLayerIndex`. Refactor to `(layerIndex, shown)`, then the
  All-visible arm loops targets inside `withCompoundUndo`.
- **Move = extend VectorFloat**, never a second path. `VectorFloat.parts` already carries several vector layers
  under one box (folder Move, TODO 71, `liftVectorFolderMove` LassoMove.swift:970) — the all-vector case is that
  lift with `splitForLassoMove` per layer instead of `liftWholeCel`. Raster layers: LassoMove.swift:926 says
  "one box cannot drag both" (raster = `FloatingPiece`, single layer, SelectionModels.swift:439/1190/2161). Plan:
  a raster part kind inside VectorFloat (piece + remainder lifted per layer, latched like a vector part, landed
  through the same nudge/commit loop). Lift/landing pixel work must run off main (SCHEDULER) — today's raster
  `beginMove`/`commitFloatingPieceIfNeeded` do `PixelOps` canvas-sized work on main; do not copy that.

## 4. Dead ends
- `graphify query` from the worktree fails (graph.json is gitignored); run it from the main worktree path.

## 5. Live hypotheses / open problems (owner questions — not ruled)
- **Undo granularity of a mixed Move**: vector float = one step per nudge (§5.5); raster Move = one step at
  commit (§5.10, undo half never shipped). A mixed float needs one rule. Options: (a) one step per nudge for all
  layers — raster parts land per nudge end (off-main render); (b) the whole multi-layer Move is one step at Done.
- **Duplicate / To New Layer across layers**: one new layer per source layer, or one merged new layer?
- **Copy across layers**: merged picture of the visible layers (Copy Merged) vs. per-layer?
- Does the switch persist across launches (vs the ruled reset-each-launch level)?

## 6. Gotchas
- `TopToolbar.toggleMove` -> `CanvasManager.toggleMove` SelectionModels.swift:1162 branches on `activeLayerIsVector`.
- Undo registrations: `registerUndoableCelChange` (raster, SelectionModels.swift:2681), `registerVectorElementsUndo`
  (+Undo.swift:386), `registerVectorFloatNudgeUndo` (LassoMove.swift:2060).
- Select panel rule row is full (TODO 59 compact; `OptionsPanelUITests.testTheSelectPanelIsCompact` measures
  height). Put the switch in the rule row as a column (`subtractToggle` shape), not a new row.

## 7. Next step
Get owner answers to §5 (orchestrator), then: add `SelectionLayerScope` + `selectionTargets` + `withCompoundUndo`
with logic tests; refactor Clear first (smallest action) to take a layer index and span targets; then Move.
