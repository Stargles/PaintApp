# FIGURE_3D — 3D model layers, the posable figure first (TODO 31)

Status: **design, 2026-12-06, docs only — nothing built, nothing measured on a device.** Written at `7f0ad178`.
§2 is the engineering rulings this spec makes; §11 is the questions for the owner (none answered yet). §8 is the
build order, each step with its gate and whether it can start now or waits. Figures are labelled **MEASURED** (a
number already in this repo, cited) or **INFERRED** (read off the code or estimated; to be measured in the step
named).

## 0. The owner's words (they bind)

TODO 31, Dec 3:
- *3D model layers like Clip Studio Paint's, with several kinds.* Two named: **a hand posed from a photo of your own
  hand**, and **posable human figures**.
- *With a 3D object selected by the Select tool, a one-finger swipe orbits the camera and a two-finger swipe pans.*
- *In the menu that opens on a selected 3D object, Blender-style buttons*: **snap the view back to the camera view**,
  and **snap the camera to the current view**.
- *Adjusting the rig comes later.*

Dec 6:
- **The posable human figure comes first**, a figure we build ourselves — **no licensed models**.
- Hand from a photo may use Apple's on-device hand-pose recognizer: *"that works. If we ever have an android or
  windows version we would need to code it in too, so make sure architecture is modular"* — the pose source sits
  behind an interface; nothing Apple-only in the 3D core.

Standing rules that shape every section below: no regressions, measured where the artist works (AGENTS.md bar 7);
real time (SCHEDULER.md — main never waits, never does canvas-sized work, a touch outranks everything, latest
wins); machine-independent (limits read from the machine, iPad 9 is the floor); a saved-format change is round-
tripped against a package the previous build wrote.

## 1. What exists that this builds on

| Piece | Where (symbols) | What the figure takes from it |
|---|---|---|
| **The layer kind enum** | `Models/LayerKind.swift`: `LayerKind` (`raster`, `vector`, `value`, `transform`), and the four `switch`es on it with no `default:` — `holdsPixels`, `bakesIntoLayersBelow`, `defaultNameStem`, `carriesEffect` — plus three outside it: `Tool.textUnavailableReason`, `CanvasManager.selectionMembershipUnavailableReason`, `CanvasActiveLayer.init(kind:)`. `LayerKindLogicTests` walks `allCases` through all of them | a fifth case, `.scene3D`, answers every one at compile time (TRANSFORM_LAYER.md §3.2 is the precedent: the transform layer was added exactly this way) |
| **How a layer reaches the compositor and the baker** | `RenderTree.renderNodes(inContainer:atFrame:documentFrame:…)` → `CanvasManager.leafSnapshots` (extension in `Engine/RenderRequest.swift`) → one `LeafSnapshot` per leaf (`Engine/FrameRecipe.swift`: `version: LayerContentVersion`, `content: .solid / .cel(PixelOps.FrozenCel)`) → `FrameRecipe.resolve()` → `Compositor` / `MetalCompositor`; the baker keys a frame on `FrameBakeKey` and notices structural edits through `FrameBaker.StructuralStamp` | the figure is one more leaf; nothing in the compositor changes |
| **The seam a computed picture already uses** | `DerivedCelContent` (`Models/CelContentProvider.swift`): an `identity: AnyHashable` that names everything the picture depends on, plus a pure, thread-safe `render(quality, resolution) -> UIImage?`; `isProvisional` for a stand-in. Minted on main by `CanvasManager.derivedCelContent(for:atFrame:…)`, rendered by `FrameRecipe.resolveSources` on workers; its identity reaches `LayerContentVersion.derived` and `PixelOps.RasterizeKey` | **the figure's picture is a `DerivedCelContent`**: identity = (figure geometry version, pose and camera resolved at the frame, style, size); render = the 3D renderer. The flatten memo, the bake store's hold dedupe and the frame-step read all work with no new arm (§2.2) |
| **A pixel-less layer gated by its bar** | the transformation layer: `Layer.transform: LayerPose`, gated by its block (TRANSFORM_LAYER.md §2 rulings 1 and 17 as reversed by TODO (62)): its own tracks crop to the union of its blocks via `CanvasManager.transformLayerBlockCoverage` | the 3D layer's bar means "only here" in the same way, and its tracks crop the same way |
| **Keys** | `AnimationCurve` (`Models/AnimationCurve.swift`: `.constant/.linear/.bezier`, tangent `.autoClamped` by default, a step per channel, KEYFRAMES §2.10); KEYFRAMES §2.31: every component is its own curve, Add Keys primes, an edit keys only what changed; one routing function `KeyframeControl.write` (§2.27's five arms); `keyframeFrames(of: KeyframeTarget)` is the union of marks and keys (§2.28), `KeyframeTarget` = `.layer(id:)` / `.folder(id:)`. Homes on a layer: `effectTracks`, `channelTracks` (`TargetChannel` rows, a fixed static list), `keyframeMarks`, `transform.track` (`TransformTrack`: a rest box + one curve per `PoseComponents` component) | the figure's joints and the camera are components with a curve each (§4) |
| **The Select tool** | not a `Tool` case: it is a *panel*, `ActivePanel.select`, shown as `SelectPanel` in the bottom dock; its touches go to the selection overlay (`CanvasTouchInputs.selectionOverlayIsCapturing`). A loop that catches an object hands the dock to that object's editor (`SelectPanel.editObjectTabs` — Edit Text, Edit Gradient) | a 3D layer with Select open: a tap picks a 3D object instead of starting a loop, and the dock becomes the object's menu (§3.6) |
| **The bottom dock** | `Views/BottomDock.swift`: `BottomDock.preferredWidth` 760 pt, `minimumWidth` 360, docked above the timeline; held to its rules by `BottomDockLogicTests` | the 3D object's menu is a docked bar of the same geometry |
| **Who owns a canvas touch** | `Models/CanvasTouchOwner.swift`: `CanvasTouchOwner` (one finger: `activeLayerStroke`, `selectionOverlay`, … `puppetPins`, `catchAllNotice`, `nobody`), decided from `CanvasTouchInputs` + `CanvasTouchChrome`, exhaustively enumerated by `CanvasTouchOwnerLogicTests`. **Two fingers are deliberately not an owner there**: `Models/CanvasTouchCore.swift` decides navigation, and it is "never gated by tool, panel, floating piece or layer state"; the one exception is a drag that already holds a touch (`mayNavigate`) | one finger: a new owner `.scene3DView`. Two fingers: **a new navigation target** in `CanvasTouchCore` — the 3D view instead of the canvas — the one real change to an invariant (§3.6, §10) |
| **Holding a gesture off the document** | `HeldEdit` (`Models/CanvasManager+LiveEdit.swift`: `.pose`, `.celContent`, `.liquify`, `.grade`, `.interpolation`, …), `CanvasManager.liveEdit`, not `@Published`; a lane per live edit: `LatestWins(scheduler: .shared, key: JobKey(…))` (`Engine/LatestWins.swift`), e.g. `puppetPictures`, `liquifyPictures`; `CanvasPresenter` swaps whole pictures (rule 10) | an orbit or a pose drag is `HeldEdit.scene3D`: main sends numbers, a latest-wins lane renders at display resolution |
| **Puppet** | `Engine/Deform/ARAPSolve.swift` (`nonisolated enum ARAPSolve`, `solve(rest: Lattice, factorization:, start: [CGPoint], …)`, `localTarget(_: Matrix2x2, …)`), `PuppetRig` (pins as data rows), `PuppetOverlayView` (hollow-ring pins, 22 pt reach), `CanvasTouchChrome.puppetPinOrPiece` | **the solver is not reusable**: it is a 2D lattice-mesh solver (`CGPoint`, 2×2 rotations), and a skeleton is a tree of 3D rigid bones. **What is reused is the shape**: pins as constraints the solve must keep, a short solve that reports whether it settled, the latest-wins lane, the pin's look and reach (§3.3) |
| **The recording** | `Debug/SceneRecording.swift`: `SceneReflection` walks the model with `Mirror`, so a stored property on `Layer` is recorded with nobody touching the recorder; `SceneRecordingLogicTests` fails on a stored property it does not hold, or a new class-typed property not in `SceneReflection.payloadClasses` | keep the 3D payload all value types (the mesh is derived, never stored); the 3D selection and the free view are editor state and must reach the `selection` / `editor` events (§2.10) |
| **The scheduler and memory** | `Engine/Scheduling/` (`Scheduler`, `JobClass` R0–R3, `CancelToken`, `TouchFlag`), `Engine/MemoryBudget.swift` (one admission point, peak granted whole), RENDER.md §3.8 strips (`StripWindow` on `FrameRecipe.window`), `tools/check-scheduling-seam.py` | a 3D render is a job like any leaf flatten; its peak is admitted; it is cut into tiles that are checkpoints |
| **Metal** | each engine makes its own device (`MetalCompositor`, `MetalEffects`, `MetalFillEngine`, `ImageWarp` call `MTLCreateSystemDefaultDevice`); `MetalCompositor.readBack` brings a texture to the CPU | the figure's Metal backend is one more engine, offscreen, behind a protocol (§5) |
| **Placed objects** | `VectorElement.image / .video / .stream` — placed rectangles inside a vector cel, each refused by name in every ink arm (eraser split, interpolation, recolour) | considered as the home for a figure and **rejected** (§2.1) |
| **The Add menu** | `Views/AddMenu.swift` (`ActivePanel.add`): Insert Photo, Insert Video (new layer), Stream Screen (new layer), Add Text, Rectangle, Ellipse, Linear Gradient | **3D Figure (new layer)** is one more row, the Video/Stream precedent |

Nothing 3D exists: no mesh, no 3D math, no depth buffer, no `simd` quaternion use, no Vision import. A grep for
`VNDetect`, `SCNScene`, `RealityKit`, `ModelIO` over `PaintSoftware/` finds nothing.

## 2. Rulings this spec makes (engineering, not the owner's)

1. **A layer kind of its own, `LayerKind.scene3D`**, not a placed element in a vector cel. The element route
   (`VectorElement.figure`, like `.stream`) was weighed: it would reuse Move and the object box, but it puts a camera
   inside every cel instead of one per scene, makes two figures in one shot unable to hide behind each other, and
   adds a refusal arm to every ink path the way `.video` and `.stream` did. The owner said *"3D model layers"*.
   Answers: `holdsPixels` **false** (no stroke, fill or text lands on it — a brush on it raises the catch-all
   notice *"3D layers can't be drawn on — add a layer above to trace"*); `bakesIntoLayersBelow` **false** (it is
   drawn, not applied to what is beneath); `carriesEffect` **false**; `defaultNameStem` **"3D"**;
   `CanvasActiveLayer` **`.noDrawingSurface`**.
2. **Its picture is a `DerivedCelContent`, so nothing downstream changes.** One layer, one scene: the layer's cels
   are its bars (blocks) and carry no content of their own; `derivedCelContent(for:atFrame:)` gains one arm that,
   for a `.scene3D` layer, resolves the scene at the frame and returns `identity` = `Scene3DIdentity(geometryVersion,
   resolvedPose, resolvedCamera, style, canvasSize)` and a render closure over those values. The identity is what
   makes a held pose one bake file across its frames (RENDER.md §3.3: `FrameBakeKey` carries no frame) and what
   keeps RENDER.md §3.8's size-keyed caches honest (§10). `FrameBaker.StructuralStamp` stamps the scene's stored
   base and tracks, as stage 3 of TRANSFORM_LAYER.md had to for container poses.
3. **The bar means "only here"**, as for a transform layer: outside its blocks the layer draws nothing, and its
   tracks crop to the union of its blocks with a boundary key first (the TODO (62) rule).
4. **The document stores numbers; the mesh is derived.** A figure is a body preset, a handful of proportions, a
   pose (one number per joint component) and a style. The triangles are a pure function of those and a
   `geometryVersion` constant, rebuilt on load. No mesh file is ever written, so nothing licensed or large is in a
   package and the recording holds the whole figure.
5. **The 3D core is plain Swift with `Foundation` only**: no `UIKit`, `CoreGraphics`, `Metal`, `Vision` or the
   `simd` module (its `simd_quatf` / `simd_float4x4` are Apple's). Vectors are the standard library's `SIMD3<Float>`
   / `SIMD4<Float>`; matrices and quaternions are small types of our own. It builds with any Swift toolchain
   (Windows and Android have one) and is written so a port to another language is a translation (§5).
6. **One render entry, windowed.** The renderer takes a window of the canvas in canvas points and a resolution in
   pixels per point, and renders exactly that (an off-centre projection), so the same call serves a whole frame,
   a RENDER.md §3.8 strip, a VIEWPORT_RENDER.md tile at any level (`tmp/dec6-viewport`), the live display, and
   export. **Two backends**, as the compositor has: a small CPU reference rasterizer in the core (the test oracle,
   and a fallback anywhere without the GPU backend) and the Metal backend for production; a parity test holds them
   together.
7. **Posing: analytic two-bone IK for arms and legs, FABRIK with limits for the spine and neck, plain angles (FK)
   for everything** (§3.3). Not `ARAPSolve` (§1). Every solve is closed-form or a few dozen iterations on ~20
   joints — microseconds (INFERRED).
8. **A joint's rotation is three named angles — Bend, Side, Twist — with a box of limits.** Each angle is one
   component with its own curve (KEYFRAMES §2.31). A box is convex and `.autoClamped` tangents keep a segment
   between its two keys, so **an in-between can never leave the joint's limits** — the same convexity argument
   §2.31 makes for the keystone.
9. **The camera is numbers too**: a pivot (x, y, z), yaw, pitch, roll, distance and lens (35 mm-equivalent focal
   length), each a component. The *free view* the fingers orbit (§3.4) is editor state, never saved, never keyed.
10. **Recorded, by construction.** `Layer.scene3D` is a value type, so `SceneReflection` records it; the editor
    state this adds — which 3D object and joint are selected, the free view, pins — is a value on `CanvasManager`
    added to what the `selection` event reflects, and `SceneRecordingLogicTests` is extended to fail without it.
    `CanvasTouchOwner.scene3DView` reaches the touch recording like every owner.
11. **Live edits never touch main beyond numbers.** An orbit, a pan, a pose drag or a slider is a `HeldEdit.scene3D`
    with its own `LatestWins` lane; the lane renders at display resolution and the layer's host shows it between the
    merged pictures, as `HeldEdit.interpolation` does. The lift writes the document once and is one undo step.
12. **Saved format.** `"scene3D"` is a new `kind` raw value, so a build without this feature cannot open a document
    that has a 3D layer (the same consequence TRANSFORM_LAYER.md §3.2 stated for `"transform"`); the decoder knows
    only the current format and fails loudly. No existing document changes, so no repair is needed; the round trip
    is tested against a package written by the build before.

## 3. The figure

### 3.1 Built, not licensed: a procedural mannequin

The figure is generated from about ten numbers. Recommended look (owner question Q1): **an artist's wooden
mannequin** — each body part a smooth rigid solid on one bone, ball joints visible as spheres at the joints. It is
the drawing-reference object artists already know, it needs no skinning (a rigid part per bone cannot crease or
"candy-wrap" at an elbow), and every part is a closed-form shape:

| part | shape (INFERRED proportions, adult, 7.5 heads) |
|---|---|
| head | egg (superellipsoid), with a face direction mark (nose ridge or eye line) so the head's turn reads |
| neck | short tapered capsule |
| chest | rounded box (rib cage), wider at the shoulders for the male preset, at the bust line for the female |
| abdomen | short capsule joining chest and pelvis — reads the spine's bend |
| pelvis | rounded box, wider for the female preset |
| upper arm / forearm / thigh / shin | tapered capsules |
| hand | palm block + 15 finger segments (3 per finger), shared with the standalone hand (§6) |
| foot | wedge + toe block |

Proportions come from the drawing canon (Loomis-style "heads tall"): adult ≈ 7.5 heads, idealised ≈ 8, child ≈ 5,
stylised/anime ≈ 6.5 with a larger head (Q8). A **body preset** is a named set of those numbers; "adjusting the rig"
(sliders over them) is the owner's *later*. Meshes (INFERRED): ~30 parts × ~800 triangles ≈ 24k triangles, the two
hands ~10k more; ≈ 1.5 MB of vertex data, built in a few milliseconds when a figure is created or loaded.

Rejected for the first figure: a smooth one-piece skinned body (looks more like a person, but a convincing body
generated without a sculpted asset is a project of its own, and skinning creases at elbows and knees are the
first thing an artist sees); ray-marched smooth blobs (25 Mpx × ~20 shapes × ~64 steps at 5000² is far over the
iPad 9's budget, INFERRED). Both are Q1's options so the owner chooses with pictures in front of him (§8 F2).

### 3.2 The skeleton, joints and limits

21 body joints plus 15 finger joints per hand: **pelvis** (the root: position and a whole-body turn), **spine** (lower), **chest**,
**neck**, **head**, and per side **clavicle**, **shoulder**, **elbow**, **wrist**, **hip**, **knee**, **ankle**, **toe**;
hands as §6. Each joint carries rest offsets (from the preset) and three limit boxes. Starting limits, INFERRED from
standard range-of-motion tables, tuned in F3 with pictures:

| joint | Bend | Side | Twist |
|---|---|---|---|
| spine, chest (each) | −15…+25 | ±15 | ±20 |
| neck / head (each) | −20…+25 | ±20 | ±35 |
| clavicle | −10…+30 (raise) | ±20 (forward/back) | — |
| shoulder | −50…+180 | −30…+180 | ±90 |
| elbow | 0…150 | — | ±90 (forearm turn) |
| wrist | −70…+80 | −20…+30 | — |
| hip | −20…+120 | −30…+45 | −40…+45 |
| knee | 0…150 | — | — |
| ankle | −20…+50 | ±20 | — |
| toe | −30…+60 | — | — |

A hinge (elbow, knee) has one free angle; its others are fixed at 0. The pelvis's position and turn are unlimited.

### 3.3 Posing on a touchscreen

What the artist does (recommended; Q5 and Q6 decide the details):

- **Joint dots.** With the figure selected, every joint shows a small dot (drawn as canvas chrome, never rendered
  into the layer). The dots have Puppet's 22 pt reach.
- **Drag a dot to pose (IK).** A hand or foot dot drags the whole limb (analytic two-bone IK — exact, no iteration;
  the elbow/knee keeps the side it was bending to, so it never flips). An elbow or knee dot swings the limb's plane
  about the shoulder–wrist (hip–ankle) line. The head and chest dots bend the neck and spine (FABRIK through the
  chain, each angle clamped to its box after each pass). The pelvis dot moves the whole figure.
- **Pins** — Puppet's idea in 3D. A pinned hand or foot (a hollow ring, as Puppet's pins look) stays where it is in
  the world while the rest moves: drag the pelvis down with both feet pinned and the knees bend (the legs re-solve
  by two-bone IK each frame); out of reach, the pelvis stops at full stretch rather than tearing a leg. The solve
  order is fixed and closed-form — root, spine chain, then each limb against its pin — so it cannot creep the way
  ARAP does (PUPPET_WARP.md §3.3); nothing needs a "settle".
- **Exact angles (FK).** Tapping a dot selects that joint; the bar shows its Bend / Side / Twist as three sliders
  (only the free ones), the way the Select bar's band works. This is also how a twist — which a drag cannot express
  — is set.
- **Pose presets and Reset Pose** on the bar (stand, sit, walk, run, reach; hands: open, fist, relaxed, point,
  grip).

The drag is a held edit: main moves the dot and writes the target; the lane solves (microseconds) and renders the
figure at display resolution; the lift writes the changed angles once — **one undo step per drag**, whatever it
moved. A drag that changes nothing writes nothing.

Picking (which dot or which figure a touch is on) is answered in the core by ray-casting the touch against the
parts' bounding capsules — closed form, no GPU read-back (INFERRED: < 0.1 ms for 40 capsules).

### 3.4 The camera

- **Two cameras, as in Blender** (recommended reading of the owner's two buttons; Q3). The **shot camera** is part
  of the document: what the layer draws, keyable. The **free view** is where the fingers look from while the figure
  is selected. Orbiting and panning move the free view only, and while they differ the canvas shows a badge
  ("Looking around — not the shot") and the shot's frame as a dashed rectangle projected into the view.
  - **Camera View** snaps the free view back to the shot camera.
  - **Camera to View** makes the shot camera what the free view is — an edit to the document, one undo step, keyed
    per §4 if the camera is animated.
  - On **Done** (or deselecting), the layer shows the shot again.
- **Gestures on a selected figure** (Q4): one finger orbits (turntable: left–right turns about the world's up,
  up–down tilts, the tilt stopping short of straight up and down so the view never flips); two fingers pan; pinch
  moves the free view closer or farther (dolly). The canvas's own pan and zoom come back when the figure is put
  down.
- **Lens** — a slider on the bar, 35 mm-equivalent, 14–200 mm, default 50 mm (a wide lens gives the foreshortening
  artists reach for in action poses). Changing it keeps the figure the same size on screen by moving the camera
  (a "dolly zoom"), so the figure does not jump.
- **The camera fills the canvas**: the shot's frame is the canvas rectangle, its aspect the canvas's aspect. Canvas
  padding and resizes (CANVAS_RESIZE.md) keep the camera's centre and vertical field.

### 3.5 How it draws, and how the artist traces it

**Renderer.** The Metal backend renders offscreen into a texture the size of the window asked for (§2.6), in tiles
of at most 1024² pixels (INFERRED; read from the device's limits, not fixed), each tile with **4× MSAA colour and a
depth buffer that never leave the GPU's tile memory** (`MTLStorageMode.memoryless` on Apple GPUs), so a tile costs
only its resolved 4 MiB (INFERRED). Each tile is a scheduler checkpoint. Read back through the existing
`MetalCompositor.readBack` path into the leaf's picture.

**Styles** made for drawing over, chosen on the bar (default: Q2):

| style | what is drawn |
|---|---|
| **Toon + line** | two- or three-tone shading from one key light (light, mid, shadow), plus an outline |
| **Line only** | the outline and the inner contour lines where parts overlap, no fill — in a light blue by default ("non-photo blue", the colour traditional animators sketch in) |
| **Silhouette** | flat fill, one colour |
| **Shaded** | soft smooth shading, for reading form |

Outlines are drawn by the inverted-hull method (each part drawn a second time, back faces only, pushed out along
its normals by a width given **in screen pixels**), so a line is the same weight at any zoom, needs no image-space
pass and no strip apron (RENDER.md §3.8's `verticalKernelRadius` is 0). An optional **floor grid with horizon line**
(the vanishing lines artists build perspective from) is a style toggle.

**Opacity, blend and tracing.** The layer's ordinary opacity and blend mode apply (they are the node's, untouched).
The artist traces on a layer above, as in Clip Studio Paint; the onion skin, the fill tool's "all layers" reference
and the eyedropper see the figure because they read the composite. **Rasterize** (Q11) turns it into an ordinary
raster layer when the artist wants the pixels.

### 3.6 Selecting it, its menu, and who owns the touches

- **Selecting.** With the Select panel open and the active layer a 3D layer, a **tap on a figure selects it** (the
  core's ray-cast, §3.3); a tap on nothing deselects. The Select panel's loop does nothing on a 3D layer
  (`selectionOverlayIsCapturing` gains a clause), and the dock shows **the 3D bar** in the Select panel's place —
  the `editObjectTabs` hand-off, without the loop. Tapping the layer's row while the Select panel is closed does not
  select a figure: one door, the owner's.
- **One finger** — a new `CanvasTouchOwner.scene3DView`, with `CanvasTouchChrome.jointDot` beside
  `puppetPinOrPiece`: a touch on a dot poses, anywhere else orbits (Q5). `CanvasTouchOwnerLogicTests`' enumeration
  gains the new inputs' rows (a 3D object selected × every tool, panel and float).
- **Two fingers** — the one real change: `CanvasTouchCore` gains a **navigation target**, the canvas's view or the
  3D free view, chosen from one input (a 3D object is selected). The core's state machine is unchanged (pairs,
  slop, a finger joining or leaving); only where the pair's motion is applied differs. This keeps the core's
  promise that two fingers are never arbitrated by tool or panel — they are arbitrated by *one* flag the core is
  handed — and keeps the undo/redo taps working on a selected figure.
- **The Pencil** acts as a finger on a selected figure (it poses on a dot, orbits elsewhere); with no figure
  selected nothing changes.

### 3.7 What the artist sees

The Add menu:

```
 ┌───────────────────────────────┐
 │ ▢  Insert Photo               │
 │ ▶  Insert Video (new layer)   │
 │ 🖥  Stream Screen (new layer)  │
 │ 🧍 3D Figure (new layer)       │  ← new: a mannequin standing in the middle,
 │ T  Add Text                   │     the shot framing it head to toe
 │ ▭  Rectangle   ◯ Ellipse  ... │
 └───────────────────────────────┘
```

A selected figure, looking around (free view ≠ shot), left hand pinned, right elbow selected:

```
 ┌─────────────────────────────── canvas ──────────────────────────────────┐
 │                                              ┌───────────────────────┐   │
 │      ┌ ─ ─ ─ ─ ─ shot frame ─ ─ ─ ─ ─ ┐      │ Looking around —      │   │
 │                 •  head                       │ not the shot          │   │
 │      │      •───┼───•  shoulders        │     └───────────────────────┘   │
 │            ╱    •    ╲                                                   │
 │      │   ◉      │  chest  ●  ← right elbow (selected)                    │
 │        left hand│        ╲                                               │
 │      │ (pinned) •  pelvis  •  right hand                                 │
 │                ╱ ╲                                                       │
 │      │        •   •  knees                  │                            │
 │               │   │                                                      │
 │      └ ─ ─ ─ ─•─ ─•─ feet ─ ─ ─ ─ ─ ─ ─ ─ ─ ┘                            │
 │  ┌──────────────────────────── 3D bar (BottomDock, 760 pt) ─────────────┐│
 │  │ Figure 1 ▾  [◎ Camera View] [⤓ Camera to View]   Lens ──●──── 50 mm   ││
 │  │ [Pose ▾] [Reset Pose] [Pin]   Style [Toon + line ▾]  Grid ▢    Done   ││
 │  │ Right elbow   Bend ─────●── 72°           Twist ──●──── −10°          ││
 │  └───────────────────────────────────────────────────────────────────────┘│
 └──────────────────────────────────────────────────────────────────────────┘
```

The bar must lay out at the owner's 1080×810 pt landscape (`BottomDock.minimumWidth` 360 is the floor; the Select
panel already lives at this width).

## 4. Animation

- **A pose is keyed like a Move** (KEYFRAMES §2.31; Q9): every joint angle, the pelvis's position and turn, and
  every camera number is a component with its own `AnimationCurve`. Add Keys (from the cel menu, as today) primes a
  frame; a pose drag then keys **only the components it changed**, seeding their old values on the neighbouring
  marks (§2.27's rule, unchanged). Without any keys, an edit writes the stored pose (the `.storedValue` arm). The
  camera works the same way, through Camera to View and the Lens slider.
- **Where the curves live — a third track dictionary, stated as such.** The components are not a fixed list (they
  depend on how many figures the layer holds), so they cannot be `TargetChannel` rows (a static `all`) and are not a
  grade's (`effectTracks` is pruned by the effect in force). `Layer.scene3D` carries `tracks: [String:
  AnimationCurve]`, keyed by stable ids (`cam.yaw`, `fig.<object id>.elbowR.bend`). This is the cost
  TRANSFORM_LAYER.md §3.3 warns of — the union in `keyframeFrames(of:)` gains one arm, `KeyframeControl.write`'s
  funnel gains one home, the graph band one row family — paid once, on purpose. Persistence and the recorder come
  free (a value type). Cropped to the layer's blocks (§2.3). Deleting a figure deletes its curves with it.
- **The graph editor** lists the 3D layer's channels in groups the artist opens: Camera; Body (pelvis, spine,
  neck/head); Left arm; Right arm; Left leg; Right leg; each hand. Each angle is one row, so an arm can ease
  differently from a leg. Every channel carries a step (§2.10), so a figure animated on twos reads as drawn.
- **In-betweens stay legal** by §2 ruling 8 (box limits, clamped tangents).
- **Bake and play.** Nothing new: the layer is a leaf whose `DerivedCelContent` identity carries the resolved pose
  and camera, so the background baker renders each distinct frame once (a held pose is one file across its whole
  hold, RENDER.md §3.3) and playback reads baked frames as for any layer. A frame step on an unbaked frame renders
  the figure as part of the R1 frame read.
- **"Bake" in KEYFRAMES' sense** (an authoring verb, §2.9) is Rasterize (Q11): one undo step, behind the existing
  count-and-cost prompt, a raster cel per run of identical frames (holds stay one cel), the 3D layer gone.

## 5. Modularity — what is core and what is platform

```
 PaintSoftware/Engine/Scene3D/               ← the core: Swift + Foundation only
   Math3D.swift          Vec/Mat4/Quat over stdlib SIMD; off-centre projection for a window
   Skeleton.swift        joints, rest offsets, limit boxes; forward kinematics
   Mannequin.swift       body presets → skeleton + part shapes
   MeshBuilder.swift     part shapes → triangle meshes (deterministic, versioned)
   FigurePose.swift      component values, clamping, component ids
   FigureIK.swift        two-bone, FABRIK, pins; ray-cast picking
   Camera3D.swift        orbit numbers ↔ view matrix; lens; dolly-zoom
   Scene3D.swift         the saved model (Codable): camera, objects, style, tracks
   RenderScene3D.swift   what any backend draws: meshes, part transforms, style, window
   Rasterizer3D.swift    the CPU reference renderer (tests, fallback)
   HandFit.swift         21 image points → a hand pose (§6)
 PaintSoftware/Engine/Scene3D/Metal/         ← Apple GPU backend
   MetalScene3DRenderer.swift, Scene3D.metal
 PaintSoftware/Platform/Vision/              ← Apple hand recognizer
   VisionHandPoseSource.swift
 Models/, Views/                             ← app glue: LayerKind case, layer payload, 3D bar,
                                                touch owner, held edit, Add menu row, photo picker
```

The two seams, as protocols in the core:

```swift
/// Renders `scene` for one window of the canvas; the CPU reference and Metal each implement it.
protocol Scene3DRenderer {
    func render(_ scene: RenderScene3D, window: CanvasWindow, pixelsPerPoint: Float,
                cancel: () -> Bool) throws -> RGBA8Image          // premultiplied, rows top-down
}

/// Finds hands in a photo. Apple: Vision. Android/Windows: MediaPipe Hands (same 21-point layout).
protocol HandPoseSource {
    func hands(in image: RGBA8Image) async throws -> [HandObservation]
}
struct HandObservation {
    var points: [SIMD2<Float>]        // 21, normalised image coords, wrist first, then thumb→little, base→tip
    var confidence: [Float]            // 21
    var chirality: Chirality?          // left / right, when the platform reports it
    var depthHint: [SIMD3<Float>]?     // 21 metric points, when the platform gives them (MediaPipe does)
}
```

`RGBA8Image` and `CanvasWindow` are the core's own plain values; the app wraps the image in a `UIImage` at the
`DerivedCelContent` boundary. Touch input is already platform-free (`CanvasTouchCore` takes contacts, not UIKit
touches). What a port replaces: the backend (Vulkan / Direct3D / OpenGL — the CPU reference works meanwhile),
the hand source, the photo picker, and the views. What it keeps: the whole core and its tests.

## 6. The hand from a photo (after the figure)

**What Vision gives** (`VNDetectHumanHandPoseRequest`, iOS 14+, on device): up to N hands, each **21 points in 2D**
— the wrist, then for each finger four points (thumb: CMC, MP, IP, tip; the others: knuckle/MCP, PIP, DIP, tip) —
with a confidence each, and on iOS 15+ the hand's **chirality** (left/right). No depth. Google's MediaPipe Hands
(Android, Windows) returns the same 21-point layout and adds metric 3D "world" points, which `depthHint` carries.

**From 2D to a 3D hand** (`HandFit`, core, platform-free):
1. **Size and palm.** The palm (wrist, index, middle and little knuckles) is nearly rigid. Fit the model palm's
   orientation and scale to those four points under a weak-perspective camera (a closed-form rigid fit). That
   leaves a mirror ambiguity (palm facing the camera or away), settled by chirality — a left hand seen palm-on has
   its thumb on one side, palm-away on the other.
2. **Fingers.** Each finger flexes nearly in one plane. Its bones have known lengths (scaled from the palm), so a
   bone's foreshortening in the photo gives the angle's size; **its direction is forced by the joint limits**
   (fingers bend toward the palm, not backwards past ~20°). The DIP is coupled to the PIP (≈ ⅔ of it) as real fingers
   are. The thumb is solved the same way over its two-axis base.
3. **Polish.** A short damped least-squares pass (Levenberg–Marquardt over ~26 angles, 42 residuals, box limits)
   minimises the distance between the model's projected joints and the 21 points, weighting by confidence; a point
   below the confidence floor is ignored and its finger falls back to a relaxed curl. INFERRED: < 1 ms.
4. **Where it lands** (Q12): a hand object in a 3D layer, turned to face the shot camera the way the hand faced the
   phone's camera, with the photo optionally underneath as a faded reference.

The detection is one R2 job off main when the photo is chosen (INFERRED: tens of milliseconds on an A13); nothing
in it is real-time. The same interface takes a figure from a photo later (`VNDetectHumanBodyPose3DRequest`, iOS 17,
17 points in 3D) — noted, not designed.

## 7. How it runs (SCHEDULER.md) and what it costs

| When | Work | Class / where | Bound |
|---|---|---|---|
| one-finger orbit / two-finger pan, each frame | main writes the free view's numbers; the lane renders the 3D layer at display resolution; the host shows it between the merged pictures | R0 numbers on main; the live lane, latest wins | ≤ 1 frame behind the finger; the last picture stays meanwhile (rule 10) |
| pose drag, each frame | main moves the dot, writes the target; the lane solves (µs) and renders at display resolution | as above | as above |
| lift (pose, Camera to View, slider) | the document changes once; one undo step; the frame's bake key changes | main pointer work; the frame read is R1 | firm ≤ 100 ms to the full-resolution picture |
| frame step / play | the leaf's picture at the knob's resolution, inside the frame read or the bake | R1 for the frame asked; R3 for the others | as any leaf |
| photo → hand | Vision + fit | R2 | a moment; a spinner on the sheet |

**Cost per picture** (all INFERRED; F4 measures them on the simulator and on the iPad when it is already connected):

- **5000² full frame on an iPad 9**: 25 tiles of 1024²; ~35k triangles a tile (the whole figure, culled per tile);
  4× MSAA shading of 25 Mpx flat or toon; resolve; read back 95 MiB. Estimated **20–60 ms** of GPU and copy time.
  The comparator in this repo: one Metal composite at 2048² is **7.3 ms** of fixed per-call cost alone (MEASURED,
  PERFORMANCE.md "per-composite intercept", iPad 9 Release). A frame step is therefore inside R1's 100 ms with
  room; a 10-second animation on twos (120 distinct poses) costs **2.4–7 s** of background bake (INFERRED).
- **Display-resolution live picture** (2160×1620 px on the iPad 9, 3.5 Mpx): **3–8 ms** GPU (INFERRED) — inside a
  60 Hz lane.
- **Memory**: the leaf's full-frame picture is one canvas-sized image, **95 MiB at 5000²** (MEASURED arithmetic,
  TODO Queue 9 note), exactly what any flattened cel costs today and admitted through the same memory manager;
  the renderer's own peak is one tile's resolve (4 MiB) plus meshes (≈ 1.5 MB) and pipeline state. No depth or MSAA
  buffer is ever canvas-sized. At 16k (VIEWPORT_RENDER) a whole picture is 1 GiB and impossible; the windowed
  entry (§2.6) is what lets the figure render per tile there with no renderer change.
- **Hold dedupe**: a figure that does not move across a 48-frame hold is **one** bake file (RENDER.md §3.3).

## 8. Build order

Each step merges alone and leaves the app working. "Can start now" means it lives in new files and touches nothing
TODO 190 or the other live workers (Liquify `tmp/dec6-liq4`, Puppet, TODO 40, viewport) are changing — the only
shared file is `project.pbxproj` (new files added by hand; run TESTING.md's duplicate-id check on every rebase).
Anything that **composites into the layer stack waits for TODO 190's merge and its timed sweep green** (orchestrator
brief; TODO 32's note says the same for viewport work).

| Step | What | Gate | Size; model | Start |
|---|---|---|---|---|
| **F0** | Owner rules Q1–Q12; Q1/Q2 answered from **pictures** F2 renders (AGENTS.md: render the A/B) | rulings recorded in TODO 31 | — | **now** (Q3–Q12 need no pictures) |
| **F1** | Core math and model: `Math3D`, `Skeleton` (FK, limits), `FigurePose`, `Camera3D` (orbit ↔ matrix, off-centre window projection, lens, dolly-zoom), `Scene3D` Codable. `Engine/Scene3D/`, Foundation only | fast tier Debug + Release, counts reconciled; logic tests mutation-tested (FK of a known pose to 1e-5; a window's projection tiles the whole frame with no seam; Codable round trip; a source-level check that the folder imports nothing but `Foundation`) | ~900; Sonnet high | **can start now, in parallel** (new folder) |
| **F2** | `Mannequin` presets → `MeshBuilder` → `Rasterizer3D` (CPU, z-buffer, the four styles, inverted-hull lines); renders the Q1/Q2 A/B pictures at 1080×810 for the owner | fast tier; rasterizer pinned on small fixtures (a cube's silhouette to the pixel; line width in pixels constant across zoom; deterministic bytes) | ~1,100; Opus medium (appearance) | **after F1; can run now beside everything else** |
| **F3** | `FigureIK`: two-bone (pole kept), FABRIK with limit boxes, pins, ray-cast picking; limits tuned with pictures | fast tier; a hand target reached within 0.01 units when reachable, the nearest reachable point when not; no angle ever outside its box; pins hold within 1e-4 while the pelvis moves; no elbow flip across a 100-step drag sweep | ~700; Sonnet high | **after F1; in parallel with F2** (different files) |
| **F4** | `MetalScene3DRenderer` + `Scene3D.metal`: offscreen, tiled, memoryless MSAA/depth, the four styles, read-back; cancellable per tile; passes `tools/check-scheduling-seam.py` (no wait on main) | fast tier; **parity with F2's CPU render** on fixtures (≤ 1 level per channel off the edges, edge coverage within MSAA tolerance); a strip and a tile render equal the whole frame's rows; the cost table of §7 MEASURED on the iPad 9 simulator and recorded in PERFORMANCE.md | ~900; Opus medium (GPU/CPU agreement) | **after F2; still offscreen, so can run before 190 merges** |
| **H1** | The hand model: 16 joints a hand, limits, mesh, presets (open, fist, relaxed, point, grip) — shared by the figure and the standalone hand | fast tier; FK/limits as F1/F3 | ~400; Sonnet | **after F1; in parallel** |
| **H2** | `HandFit`: 21 points → hand pose (palm fit, chirality, per-finger angles, LM polish) | fast tier; synthetic round trip — project 200 random legal hand poses with noise, recover each within 8° a joint; chirality picks the right mirror; low-confidence points fall back to relaxed | ~600; Opus medium | **after H1; in parallel** |
| **F5** | The layer: `LayerKind.scene3D` and its switch answers; `Layer.scene3D` payload; manifest encode/decode; Add menu row; the leaf through `derivedCelContent` (identity complete); block gating; `StructuralStamp`; catch-all notice on a brush; layer panel thumbnail; SceneRecording completeness | fast tier Debug + Release; `LayerKindLogicTests`; a package round trip; an identity-completeness test (change each input → a different identity; a size change cannot collide, RENDER §3.8 trap); hold dedupe (one bake file over a 48-frame hold); cold-start XCUITest: Add → 3D Figure → the figure is drawn (pixels probed) → hide → play; **`tools/playcheck.sh`**; **the timed sweep** with a 3D layer in the Test1-shaped scene | ~1,000; Opus medium | **waits for TODO 190's merge** (it composites into the stack) and F4 |
| **F6** | Select a figure; the 3D bar; free view vs shot camera; Camera View / Camera to View; orbit (one finger) and pan/pinch (two fingers) via `CanvasTouchOwner.scene3DView` and `CanvasTouchCore`'s navigation target; `HeldEdit.scene3D` + its lane; undo | fast tier; `CanvasTouchOwnerLogicTests` enumerated with the new rows; `BottomDockLogicTests`; cold-start XCUITest (select, orbit, the badge, Camera to View, Done, the picture is the new angle, one undo restores it) with a screenshot at 1080×810; the existing navigation and Select UI classes run (bar 6); scheduler trace during a 3 s orbit: main spans ≤ 4 ms, no late frames, stale renders cancelled > 0; playcheck; **timed sweep** | ~1,200; Opus medium (touch ownership) | **after F5** |
| **F7** | Posing: joint dots, drag (IK) with pins, joint sliders (FK), pose presets, Reset Pose; one undo step per drag | fast tier; cold-start XCUITest (drag a hand dot 200 pt → the hand moved on screen, the shoulder did not; pin a foot, drag the pelvis → the foot stayed; one undo); `CanvasTouchOwnerLogicTests` dot rows; playcheck; timed sweep | ~1,000; Opus medium | **after F6** |
| **F8** | Animation: `Scene3D.tracks`; `KeyframeControl.write` routing per component; the `keyframeFrames(of:)` arm; crop to blocks; graph band groups and rows; step | fast tier (Add Keys → drag → only changed components key; seeding on two primed frames; crop on shortening the bar; an in-between never leaves a limit box over a random sweep); cold-start XCUITest (prime 1 and 12, pose at 12, scrub to 6 → in between, measured on screen); FrameBaker structural-stamp tests; playcheck; timed sweep | ~900; Opus medium | **after F7** |
| **H3** | Hand from a photo: `VisionHandPoseSource`, the Add menu row "3D Hand from Photo", photo picker, the fit, placing the hand (Q12) | fast tier; Vision on two fixture photos in the logic tier (the fit's joint angles within 15° of hand-measured values); cold-start XCUITest with a fixture photo; playcheck | ~600; Sonnet high | **after F6** (needs the layer and the bar), H2 |
| **F9** | Rasterize (if Q11 says so) | fast tier; one undo step; holds stay one cel; byte-equal to the live picture at the knob | ~400; Sonnet | **after F8** |
| **F10** | Gates: a `PlaycheckGateUITests` assertion (a 3D layer plays, one pose drag lands, one undo), the device bench when the iPad is already connected; PERFORMANCE.md entries | as stated | ~300; Sonnet low | last |

About **10,000 lines** in all. **Five steps can start today** without waiting for anything in the queue: F1, then F2,
F3, F4, H1 and H2 (all in `Engine/Scene3D/`, nothing on screen). Everything from F5 on waits for TODO 190.

## 9. Test plan, in short

Every new assertion mutation-tested (break it, see red, restore). The oracles are independent: FK against a
hand-computed chain; the Metal render against the CPU reference; the hand fit against synthetic poses projected by
the core itself; IK against the closed-form reach. Every visible step has a cold-start XCUITest that reaches the
feature the way the artist would and **probes the drawn canvas**, and a screenshot at 1080×810 that a worker looks
at. Every step that touches the canvas runs `tools/playcheck.sh` and AGENTS.md bar 7's timed sweep against the
installed build and the pre-scheduler base.

## 10. Risks

- **Two-finger navigation is the riskiest edit in the plan.** `CanvasTouchCore` exists because a freeze on the
  owner's iPad was a gesture-recognizer state bug (43 flights). F6 changes only *where* a moving pair is applied,
  not how pairs are recognised; `CanvasTouchOwnerLogicTests` and the existing navigation UI classes must all run.
- **Looks.** A procedural mannequin can look cheap. Mitigated by pictures before F4 (Q1, Q2), and by the style set
  being drawing aids, not a render.
- **Size-keyed caches** (RENDER.md §3.8 trap): `PixelOps.RasterizeKey`, `MaskResolver.CacheKey` and
  `MetalCompositor`'s `UploadCache.Key` are keyed on buffer size; two different 3D pictures at the same size collide
  unless `DerivedCelContent.identity` is complete. F5's identity test exists for this.
- **Bake cost** (INFERRED 20–60 ms a distinct 5000² frame): absorbed by the background bake; a frame step stays under
  R1's 100 ms. If F4 measures over, the tile size and MSAA count are read from the device's limits (machine-
  independent rule), never a smaller picture (RENDER.md §2.12: the knob is the truth).
- **Independent angle curves** can produce a different arc than a whole-rotation blend for large shoulder moves;
  the angles stay legal (§2 ruling 8) and the graph editor fixes the arc. Shoulder twist near its limits is where an
  artist will notice; F8 renders a sweep for review.
- **IK pops**: the elbow/knee side is carried from the previous pose, so it does not flip mid-drag; a fully
  straight limb has no bend side, and keeps the last one.
- **Hand from a photo**: occluded fingers and depth ambiguity give a wrong curl now and then; the fit is a starting
  pose the artist corrects, with the low-confidence fingers relaxed rather than guessed.
- **Platforms**: MediaPipe's model files are Apache-2.0; the licence is checked again when a port happens.
- **Memory at 16k**: the whole-picture leaf is 1 GiB there; the figure needs VIEWPORT_RENDER's tile seam, which
  §2.6's windowed entry is ready for.
- **Parallel workers and `project.pbxproj`**: every core step adds files; rebase and run the duplicate-id check.

## 11. Questions for the owner

Each is answerable without reading anything in this repo; the first option is the recommendation.

**Q1. What should the figure look like?**
1. *(recommended)* **An artist's wooden mannequin** — separate smooth egg-shaped parts with round ball joints, like
   the wooden figure on an art-store shelf. Bends cleanly at every joint.
2. **A smooth one-piece body**, more like a real person; takes longer to build, and elbows and knees can crease
   when bent far.
3. **Simple blocks** — a box chest, box pelvis, cylinder limbs, the way construction drawing starts.

*(Pictures of each, rendered by the app's own code, will be sent before you choose.)*

**Q2. How should it be drawn on the canvas by default?** You can switch styles from its bar either way.
1. *(recommended)* **Light grey with two-tone shading and a dark outline** — reads the form and the edges.
2. **Outlines only, in light blue** ("non-photo blue", the classic sketch-over colour), no fill.
3. **A flat silhouette**, one colour.

**Q3. You orbit round the figure with one finger, then tap Done. What does the layer show?**
1. *(recommended)* **The shot, as it was** — orbiting only looked around (a "Looking around — not the shot" badge
   shows while it does). Tap **Camera to View** before Done to keep the new angle; **Camera View** jumps back to the
   shot. This is Blender's way, and it is what your two buttons do.
2. **The new angle** — orbiting moves the shot itself; Camera View then means "back to where I started", and Camera
   to View is not needed.

**Q4. With a figure selected, what do two fingers do?**
1. *(recommended)* **Two-finger drag pans the 3D view, pinch moves the view closer or farther.** The canvas only
   pans and zooms again after Done.
2. **Two-finger drag pans the 3D view, but pinch still zooms the canvas.**
3. **Inside the shot's frame two fingers work the 3D view; outside it they move the canvas.**

**Q5. How do you pose the figure with your finger or Pencil?**
1. *(recommended)* **A drag that starts on a joint dot poses** — drag the hand dot and the whole arm follows, drag
   the elbow dot to swing the elbow; a drag anywhere else orbits. Finger and Pencil work the same.
2. **The Pencil poses, fingers orbit.**
3. **A Pose / Orbit switch on the bar.**

**Q6. Keeping hands and feet in place.**
1. *(recommended)* **Pin them**: tap a hand or foot dot, then Pin (it turns into a hollow ring, like Puppet's pins);
   pinned parts stay put while you drag the body — drag the hips down with both feet pinned and the knees bend.
2. **Feet always stay planted automatically; hands are free.**
3. **No pinning in the first version.**

**Q7. The figure's hands.**
1. *(recommended)* **Full fingers, posed by preset** (open, fist, relaxed, point, grip) plus a curl slider per
   finger; dragging single finger joints comes later.
2. **Mitten hands** (thumb plus one block) to start.
3. **Full fingers, every joint draggable from the start.**

**Q8. Body types** (you said adjusting the rig comes later).
1. *(recommended)* **Four ready-made bodies**: adult man and adult woman (about 7½ heads tall), a child (about 5),
   and a stylised/anime body (about 6½, bigger head). No sliders yet.
2. **One neutral adult only.**
3. **The four bodies plus a "heads tall" slider now.**

**Q9. How does a pose animate?**
1. *(recommended)* **Like a Move today**: Add Keys on two frames, pose the figure, and only the joints you moved
   get keys — so the arm can ease differently from the leg. The camera keys the same way. The graph editor lists
   Camera, Body, each arm, each leg and each hand as groups you open.
2. **One "whole pose" key per frame** — a shorter list, but every joint shares one ease.
3. **No animation in the first version** — a still reference only.

**Q10. Two figures in one shot.**
1. *(recommended)* **One 3D layer holds several figures** sharing one camera, so one can stand in front of the
   other and hide it correctly; tap a figure to select it.
2. **One figure per 3D layer.**

**Q11. Turning the 3D into drawings.**
1. *(recommended)* **A "Rasterize" in the layer's menu** turns the 3D layer into an ordinary raster layer, one
   drawing per pose (held poses stay one drawing). One undo; after that the 3D is gone.
2. **Not needed** — you always trace on a layer above.
3. **Later.**

**Q12. Hand from a photo — where the posed hand goes.**
1. *(recommended)* **A new hand in the 3D layer** (or a new 3D layer if none is active), turned to face the camera
   the way your hand faced the phone. The photo is not kept.
2. **The same, plus the photo placed underneath as a faded reference layer.**
3. **The pose goes onto the figure's own hand** (left or right, as the photo shows).
