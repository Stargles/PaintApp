# NOTES — TODO 12 Puppet P3 (raster) built; P5 and the close-out next (worker hand-off, tmp/dec5-puppet6)

## 1. Goal and done-bar
Brief (Dec 5): P3 raster Puppet (lattice → `WarpMap` producer feeding Liquify's warp stage, Lanczos footprint; live
picture and lift off main; commit one undo step; mode switch, ants, pins as on vector), check Puppet on a keyframed
cel (`commitPoseFromFloat` keys the box's map — verify, fix if wrong), then P5 gates. Done = mutation-checked logic
tests; a UI test bending a raster piece with pins + one Undo; P5 gates MEASURED (per-tick cost on main and off
main, the lift); fast tier Debug + Release with xcresult counts = static `func test` count; Move, Lasso, Liquify and
Puppet UI classes green; pbxproj dup check `[]`; TODO 12 + PUPPET_WARP.md pruned; screenshots of a raster bend live
and committed. No merge, no push. Delete the simulator at the end.

## 2. State
Branch `tmp/dec5-puppet6`, worktree `~/PaintWork/PaintApp-dec5-puppet6`. Commits (see `git log origin/main..`):
engine (`5c6f953e`, `+1`), app wiring + UI test (`77ad24e7`). Evidence `~/PaintWork/dec5-puppet6-evidence/`:
`raster-bend-live.png`, `raster-bend-committed.png` (looked at: bend live with three hollow pins; committed crisp),
`mutate.out` (logic mutations: u↔v, bilinear filter, Jacobian ignored, tile fill — each red), `ui-mut.log` (overlay
ignoring the bent picture → the live assertion red). My simulator is deleted: make your own (TESTING.md snippet).
`build/DerivedData` last built the UI mutation — use plain `test`, never `test-without-building`.
Green so far: `PuppetRasterLogicTests` (6), `WarpMapLogicTests`, `PuppetWarpLogicTests`, and
`PuppetWarpUITests/testThreePinsBendARasterArmLiveAndTheCommitIsOneUndoStep` (31 s). Not yet run: fast tier, the
other UI classes, P5.

## 3. Decisions and why
- **Map producer on the CPU** (`Engine/Warp/LatticeWarpMap.swift`), bands of 32 rows in `concurrentPerform`; the
  spec's §3.5 said a GPU fragment producer. Not measured yet — P5 decides: if the live tick is under a frame on the
  lane, amend §3.5 (CPU, measured) rather than build a GPU producer.
- Base identity, `d = source − texel centre`; texels outside every bent active cell hold `WarpMap.noSource`
  (−1e9) **over the whole tile**, past the rect too — the Lanczos footprint reads neighbours (a zero there read as
  identity and blurred the rim 26 levels; mutation `tilefill`).
- **One kernel, filter param**: `MapWarpParams.filter` (Swift + Metal agree), `WarpFilter.lanczos3`; the footprint
  per source axis from the map's neighbour differences (one-sided at tile edges / beside `noSource`). The Lanczos sum
  is `rasterLanczosSum`, now shared with `warpRasterLanczos` (no second sampler). CPU fallback (no Metal) is bilinear.
- `PuppetRasterBend` (Engine/Warp) holds the lifted pixels; map from shown space through the piece's pose
  (`toSource` = homography of `canvasQuad` inverted) — Freeform/Distort + bend are one resample from the lift.
- Raster session = `PuppetWarpWork(parts: [], raster: RasterInput)`; the same lane/pins/undo. Live picture at
  `min(1, zoom × screen scale)` (`puppetPicturePixelsPerPoint`, pushed by `updateFloatingOverlay`), commit at 1.
  The overlay shows it via `onPuppetPicture` → `FloatingPieceOverlayView.setBentPicture` (no SwiftUI pass).
- Commit: the bent picture **becomes the floating piece** (`bendFloatingPiece`: upright, unscaled, lift rebased,
  selection = bent outline) and `commitFloatingPieceIfNeeded` sets it down as the raster Move's one `.move` step.
- Mode switch (`leavePuppetMode`): raster waits for the lane's canvas-resolution picture (`keepsFloating`) and stays
  up; vector unchanged (`landPuppetNow`). Doors that cannot wait (save, tool switch → `commitFloatingPieceIfNeeded`)
  write the newest picture the lane drew, which may be screen resolution — **open, say so in the spec**.
- Vector float with `rasterParts` (a folder Move holding a raster layer) stays refused, new caption ("move the
  raster layer on its own"). Grips/band hidden in Puppet via alpha + isHidden in `layoutFromPiece`.

## 4. Dead ends
- None in code. Test premise: a point in the unbent end can fall outside the bent map's rect; the "no source" test
  counts texels inside the rect instead.

## 5. Live hypotheses / open problems
- Keyframed cel (brief): NOT checked. Vector path: `warpVectorFloat` → does the step route through
  `commitPoseFromFloat` on a cel with pose keys? Write a logic test (cel with a transform key, Puppet bend, commit,
  scrub frames) before touching code.
- Ants on raster: carried (`LatticeOutline` from `selection.path` mapped by `antsMap.point`), but `setBentOutline`'s
  layers keep the `antsMap` transform — after a Freeform move before Puppet the bent ants may be offset. Untested;
  the UI test has no selection. Check with a lasso + Freeform drag + Puppet.
- Pins' `CanvasTouchOwnerLogicTests` rows for raster Puppet (§9) not added.

## 6. Gotchas
- `CanvasManager+Puppet.swift` needs `import UIKit` now (UIImage).
- Test reference math: GPU quantises `round(sum/norm)` then clamps rgb ≤ a — mirror that.
- `xcresulttool export attachments --path R --output-path DIR` + `manifest.json` to name screenshots.

## 7. Next step
1. P5: a `PuppetBench` logic test (model on `LiquifyBench.testLiveTickThroughTheManagerAt5000Squared`): 5000² raster
   cel, an arm, `beginRasterPuppet` via Move → `.puppet`, two pins, `dragPuppetPin` at 120 Hz; time main per call,
   lane per job (scheduler measure), and commit → landing. Release, iPad 9 sim, label MEASURED. Plus a
   `PlaycheckGateUITests` assertion (one-pin drag moves the piece, commit is one Undo).
2. Fast tier Debug + Release (TESTING.md command, own UDID); UI classes Move/Lasso/Liquify/Puppet by class name.
3. PUPPET_WARP.md (status, §3.5 as built, §4 measured, open items) and TODO 12; delete this file before merge.
