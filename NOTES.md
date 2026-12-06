# NOTES — TODO 12 Puppet, after P4 (worker hand-off, tmp/dec5-puppet5)

## 1. Goal and done-bar
Brief (Dec 5): in order, each committed and tested — (1) hollow-ring pins, (2) prove the Q6 mode-switch ruling
with a UI test, (3) marching ants bend live (§5, off main), (4) **P3 raster Puppet** (lattice → `WarpMap`
producer feeding Liquify's warp stage, Lanczos footprint; live picture off main, lift off main, one undo step),
(5) **P5 gates** (PUPPET_WARP.md §7.5). Done = mutation-checked logic tests + UI tests per step, fast tier green
Debug+Release with counts = static `func test` count, `PuppetWarpUITests` + Liquify + LassoMove/Move UI classes
green as classes, pbxproj dup check `[]`, TODO 12 and PUPPET_WARP.md pruned. No merge, no push.

## 2. State
Branch `tmp/dec5-puppet5` in `~/PaintWork/PaintApp-dec5-puppet5`. Steps 1–3 committed and green (see `git log
origin/main..`), plus a fix step 2's UI test found: the bend now rebases the float's lift. Evidence: `~/PaintWork/dec5-puppet5-evidence/` (run logs, screenshots). Simulators: deleted. Steps 4–5 not started.

## 3. Decisions and why
- Pins: `CALayer` holding two `CAShapeLayer` bands (white halo 4 pt, pink 2.5 pt), 20 pt across, clear middle
  12 pt; reach 22 pt untouched (owner: hit areas as they are).
- Ants: `LatticeOutline` (Engine/Warp). The lattice's own map leaves a loop drawn round the ink behind (inactive
  cells carry no bend), so off-ink outline points ride an inverse-distance blend of the 8 nearest inked-cell
  vertices. Built with the rig on the lane; `PuppetWarpWork.Step.outline`. Main gets it via
  `CanvasManager.puppetAnts` → `onPuppetAnts` → `SelectionOverlayView.setBentOutline` (no SwiftUI pass).
- `warpVectorFloat(through:label:outline:)` writes the bent outline as the selection in the bend's step (so the
  ants after a mode switch match the live ones; Undo restores the loop).
- Lift rebase (`VectorFloat.Lift`, `lift(bentBy:now:)`, `CanvasManager.liftToNow`): nudges map `liftedInside`
  absolutely and the box fits `ink`, so the bend's step re-expresses the bent piece in lift space and its undo/redo
  swap the lift. Without it the Q6 box hugged the straight arm and the next Freeform drag straightened the piece.
- `ants:` field on `canvas.host`'s label = the drawn ants' box (UI tests read it).

## 4. Dead ends
- A test premise, not code: the loop's corner by the held pin does move (the arm turns about the pin); the test
  compares each loop corner with the ink corner beside it instead.

## 5. Live hypotheses / open problems (P3)
- Raster entry points: `puppetUnavailableReason` refuses `floatingPiece` (.move/.duplicate) and a vector
  float's `rasterParts` ("comes in a later build") — P3 removes both refusals and the caption UI test
  `testPuppetOnARasterPieceShowsTheCaption` flips to a raster bend test.
- Producer: rasterise the bent active cells as triangles, fragment solves the cell's inverse bilinear to the
  rest point (spec §3.5) → write `WarpMap` displacements (`WarpMap.writeDisplacements(over:)` is the CPU form;
  `Lattice.inverseBilinear` exists). CPU first as the oracle, GPU second (agreement ≤ 0.01 px, §7.3).
- Resample: `warpThroughMap` (Composite.metal ~1535) samples bilinear; Lanczos3 exists as `rasterLanczos` /
  `warpRasterLanczos` (~1434–1510) — add a filter parameter to `MapWarpParams` (Swift + Metal layouts agree),
  footprint from the map's per-texel Jacobian. One kernel, no second deformer.
- Live: the vector path holds windows (`HeldEdit.celContent`); raster wants a picture through `CanvasPresenter`
  like `LiquifyLive` (`presentHeldEdit`). Commit: bent picture becomes the float's `pieceImage`, set down with
  the raster Move's existing single step (§3.8).

## 6. Gotchas
- `FloatingAntsMap`'s affine arm stays identity in Puppet (box does not move); the bent path rides beside it.
- `publishCanvasState` is fileprivate; the onPuppetAnts closure lives in `CanvasView.swift` for that reason.
- Default layer is vector; `addRasterLayer(app)` for raster UI tests.
- Run UI classes on an **iPad (9th generation)** simulator (TESTING.md line 12). TESTING.md's own `simctl create`
  snippet makes a 13" iPad Pro, on which FolderMoveScope, ImageMoveBox and SelectionAndMove's deny-outside test fail
  every time (the 1080×810 premises); all 51 Move/Liquify/Puppet tests pass on the iPad 9.

## 7. Next step
`git -C ~/PaintWork/PaintApp-dec5-puppet5 log --oneline origin/main..` then read `Engine/Warp/WarpMap.swift`,
`WarpThroughMap.swift`, `LiquifyLive.swift` and `CanvasManager+Puppet.swift`, and start P3 with a CPU
`LatticeWarpMap` producer + its logic test against `LatticeWarp.map` (inverse within 0.01 px).
