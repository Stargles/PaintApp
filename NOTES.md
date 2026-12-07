# A1 worker notes (temporary — delete before merge)

## 1. Goal and done-bar
FIGURE_3D §10 row A1, "the layer, offloaded only": `LayerKind.scene3D` + switch answers; `Layer.scene3D` payload +
manifest encode/decode; Add menu row "3D Figure (new layer)"; `Scene3DPictures` (picture table as `MemoryBudget`
entries spilled to the bake dir); `Scene3DRenderJob` (one-shot, class = asker's, latest wins); the leaf reading its
picture; block gating; `StructuralStamp`; catch-all notice on a brush; layer-panel thumbnail; SceneRecording
completeness. Owner look (§13): smooth one-piece light-grey body (`Mannequin.Look.smooth`), **Shaded** by default,
toon and outline(+width) as per-figure switches. Gate (orchestrator brief): Debug build under main's
`tools/buildlock.sh`; ONE `tools/simlock.sh xcodebuild test-without-building -parallel-testing-enabled NO` over new +
covering classes (LayerKindLogicTests, manifest/ProjectStore round-trip, SceneRecordingLogicTests, FrameBaker,
RenderRequest/compositor classes touched); reconcile executed vs static; mutation-test; seam/ui-identifier/dup-id
checks; a pre-A1 package opens unchanged. No Release, no full fast tier. Do NOT merge. Update §10 A1 row + TODO 31.

## 2. State
Branch `tmp/dec7-a1` (see `git log origin/main..`). **Built and committed**: everything in §3 below — `LayerKind.scene3D`
(+ `drawsComputedPicture`), `Models/Scene3DLayer.swift`, `Layer.scene3D`/`layerScene3D`, `LayerManifest.scene3D` (throws
without it), ProjectStore save/load/LayerContent, duplicate-layer copy, `addScene3DLayer` + `HistoryActionLabel
.addScene3DLayer`, AddMenu `figure3DRow` (`add.figure3DRow`), `Engine/Scene3DRenderJob.swift`, `Engine/Scene3DPictures
.swift` (TileStore-backed), `Models/CanvasManager+Scene3D.swift` (first arm of `derivedCelContent`), the leaf elision
guard in `RenderRequest.leafSnapshots`, `FrameBaker.StructuralStamp.scenes3D`, `CanvasNotice.scene3DNotDrawable`
(raised in CanvasView's catch-all), bake planner arms (`.cannotTakeColour` leftover). Tests: new
`PaintSoftwareUITests/Scene3DLayerLogicTests.swift` (10 tests, in pbxproj), `LayerKindLogicTests` (+1 test, tables
updated), `SceneRecordingLogicTests` richScene sets a 3D scene + probes. **Debug build-for-testing GREEN**
(`~/PaintWork/dec7-a1-evidence/build6.log`, DerivedData `build/DerivedData` in the worktree). **No test has run yet.**
Simulator: `dec7-a1` UDID `28F56FBD-9932-49C2-8EB2-31AB80B12EAF` (mine; delete when done). Nothing running.

## 3. Decisions and why
- **Leaf path = the `DerivedCelContent` seam** (spec §1). A 3D layer has ordinary blank cels as its blocks (like a
  transform layer: `addTransformLayer`, `CanvasManager.swift` ~2629, cel `frameCount: newLayerBlockLength`). Add a
  FIRST arm in `CanvasManager.derivedCelContent(for:atFrame:…)` (`CanvasManager+Interpolation.swift` ~599):
  `scene3DCelContent(for: cel, atFrame:)` finds the `.scene3D` layer holding `cel.id` (O(layers), kind test first),
  builds the engine scene from the payload, `posed(atFrame:)`, mints identity `RenderIdentity(posed, canvas, ppp)`.
  That one arm feeds leaves, thumbnails (`celThumbnailImage`, `takePendingThumbnailRegenJobs`), onion etc.
- **Leaf must not be elided**: `RenderRequest.swift` ~1344 `guard layer.kind.holdsPixels || layer.valueFill != nil`
  elides pixel-less leaves → add `|| layer.kind == .scene3D` (or a `LayerKind.drawsDerivedPicture`-style switch).
- **Render inline in the asker's job, not a separate async lane**: the derived `render` closure runs on workers
  (FrameRecipe.resolveSources / thumbnails) inside the asker's job → `JobClass.current` is R1 for a frame read, R3
  for the bake ("class is the asker's"); cancellation = `JobContext.current?.checkpoint()` per tile (latest wins via
  the asker's key). If called on the main thread (sync `regenerateThumbnail`), only read the table, never render.
  Single-flight per identity inside `Scene3DPictures` so a thumbnail and a leaf asking together render once.
  No provisional/generation machinery needed (presenter keeps the last picture, rule 10).
- **ppp = `renderResolution.scale`** read on main at mint (RENDER §2.8/§2.12: export is at the knob), folded into the
  identity → knob change = one new render. The closure ignores its `resolution` arg (derived leaf path always passes
  1; thumbnails draw the returned picture scaled into their rect — `rasterizeUncached` draws `in: content`).
- **Picture table reuses `Engine/Tiles/TileStore`** (V1, no callers yet): picture cut into 256² `Tile`s,
  `TileKey(content: TileContentID(identity bytes), level 0, col, row)`, origin `.rebuildable(ms:)`; transparent
  tiles are free directory entries; after storing, state `.unlikely` so the budget's R3 spiller writes them
  (LZ4 `TileCodec`) to `DirectoryTileFiles` under the bake directory (see `FrameBakeStore.defaultRoot(projectID:
  renderResolution:)`, `CanvasManager.swift` ~3844) and frees memory; the canvas-sized assembled image lives in
  `PixelOps.rasterizeCache` (its own budget entry). Missing file / corrupt → rebuild (render) = §4.3's trigger.
- **Payload (value types only, recorded by reflection)**: `struct Scene3DLayer: Equatable, Codable { camera:
  Engine3D.Camera; sun: Light.Sun; ambient: Light.Ambient; figures: [Scene3DFigure] }`,
  `struct Scene3DFigure { id: NodeID; body: Mannequin.Body; placement; pose: [String: JointAngles] (sparse, joint
  name → angles); toon: Bool = false; outline: Bool = false; outlineWidth: Float = 2.5 }`. Meshes never stored
  (ruling 6): `Mannequin.mesh(body, .smooth)` built in the render job. Default = `Mannequin.shot([fig1 standing,
  relaxed hands], canvas:)` → take its camera/sun/ambient. Material: shaded = `Mannequin.Style.shaded` colours; toon
  = `.twoTone`'s; outline width → `lineWidthPixels` (0 when off). Look is always `.smooth` (Q1) — not stored.
- **Manifest**: `LayerManifest.scene3D: Scene3DLayer? = nil` (synthesized encode skips nil, so pre-A1 manifests stay
  byte-identical); decode `decodeIfPresent`; **kind == .scene3D without scene3D → throw** (fail loudly). Thread
  through `ProjectStore.swift` ~494 (`LayerContent`), ~1284 (`LayerManifest(...)`), ~2387 (`Layer(...)`).
- **Switch answers** (§2 ruling 2): holdsPixels false, bakesIntoLayersBelow false, carriesEffect false,
  defaultNameStem "3D", `CanvasActiveLayer` `.noDrawingSurface`. Other kind switches: `Tool.swift` ~171,
  `CanvasTouchOwner.swift` ~199, `SelectionModels.swift` ~2113, `CanvasManager+Bake.swift` ~309/345/439,
  `LayerPanel.swift` ~374 — let the compiler list the rest. Brush notice text: "3D layers can't be drawn on — add a
  layer above to trace".
- **StructuralStamp** (`FrameBaker.swift` ~1380, beside `ContainerPoseStamp`): add each layer's `scene3D` payload.
- Render: `Engine3D.MetalRenderer.render(_:window:pixelsPerPoint:budget:as:checkpoint:)` (`Metal/MetalRenderJob.swift`)
  admits the peak (refused whole for R2/R3 → closure returns nil, retried). Window = whole canvas. Wrap
  `RGBA8Image` (premultiplied, top-down) into CGImage at the table boundary. CPU renderer fallback if no device.

## 4. Dead ends
- `graphify query` fails in a fresh worktree (no graph.json) — grep instead.

## 5. Open problems
- A1 row says it "waits for TODO 190's merge"; the orchestrator dispatched it anyway (190 still in flight).
- Whether `SceneRecordingLogicTests` lists `Layer` fields explicitly (check before adding the field).

## 6. Gotchas
- Every Engine3D type is under `Engine3D.` (SwiftUI owns `Scene`). Engine core must not import UIKit.
- New test files must be added to `project.pbxproj` by hand (UI-test target), and any app source a logic test touches
  too; run the duplicate-id check (TESTING.md) after each rebase.
- RENDER §3.8 trap: identity must include canvas size AND ppp (RenderIdentity does).

## 7. Next step
1. Run, in ONE slot (from the worktree; Bash with the sandbox disabled):
   `/Users/juliapark/Desktop/Kevin.P/PaintSoftware/tools/simlock.sh xcodebuild test-without-building -project
   PaintSoftware.xcodeproj -scheme PaintSoftware -destination "platform=iOS Simulator,id=28F56FBD-9932-49C2-8EB2-31AB80B12EAF"
   -derivedDataPath build/DerivedData -parallel-testing-enabled NO` with `-only-testing:PaintSoftwareUITests/<C>` for C in
   Scene3DLayerLogicTests LayerKindLogicTests SceneRecordingLogicTests VectorLayerEffectLogicTests FrameBakerLogicTests
   BakeLogicTests BakeInvariantLogicTests CanvasTouchOwnerLogicTests (check each class exists) — log to the evidence dir.
2. Fix reds (likely suspects: Mirror of SIMD `Vec3` in the recorder test; `Thread.isMainThread` path in the leaf test;
   tiny-canvas coverage thresholds in `testA48FrameHold…`). Reconcile executed vs static `func test` count.
3. Mutation-check (commit first): drop `|| layer.kind.drawsComputedPicture` (leaf test red); drop the scene3D throw in
   LayerManifest (manifest test red); make `scene3DKey` ignore ppp (identity/trigger tests red); skip `stored.insert`
   (hold test red); drop `scenes3D` from StructuralStamp (needs a FrameBaker test — add one if none goes red).
4. Run `tools/check-scheduling-seam.py`, `tools/check-ui-identifiers.py`, `tools/check-ui-helpers.py`, dup-id check.
5. Cold-start XCUITest (Add → 3D Figure → pixels probed → hide → play) is A1's bar-2 item — not written yet.
6. Update FIGURE_3D §10 A1 row + TODO 31; delete simulator + this file; rebase; dup-id check; report (do not merge).

## Decisions added while building
- A transform layer above a 3D layer does NOT pose the figure in A1 (`scene3DCelContent` ignores `inheriting`); the
  camera is the 3D layer's own pose. Pose-bake skips 3D layers ("no geometry for a pose to move").
- A grade baked down onto a 3D layer leaves it as a `.cannotTakeColour` leftover (no colour to write into).
- A 3D layer is offered neither Merge Down nor Bake (`LayerKindLogicTests` invariant updated); Convert to Drawings is A5.
