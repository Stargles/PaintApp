# FIGURE_3D — a 3D engine, and the posable figure as its first content (TODO 31)

Status: **design, 2026-12-06. E1 (the engine core) is merged; E2 (the CPU renderer) and C1 (the mannequin) are built on `tmp/dec6-e2`, E3 (the rig) and H1 (the hand) on `tmp/dec6-e3`, E4 (the Metal backend) on `tmp/dec6-e4`, H2 (the hand fit) on `tmp/dec6-h2`, A1 (the 3D layer, offloaded only) on `tmp/dec7-a1`; nothing else is built and nothing was measured on a device.** Written at
`7f0ad178` and revised at `eaa6d1e8` for the owner's Dec 6 additions: a general engine, live only while edited,
and the later features it must leave room for.

How to read it:
- §2 holds the engineering rulings this spec makes.
- §3 is the engine. §4 is its lifecycle and what it costs.
- §5–§8 cover the figure, animation, the platform split and the hand.
- §9 covers what comes later and where each piece plugs in.
- §10 is the build order, each step with its gate and whether it can start now or must wait.
- §13 holds the questions for the owner. None is answered yet.

Figures are labelled **MEASURED** (a number already in this repo, cited) or **INFERRED** (read off the code or
estimated; to be measured in the step named).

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
  windows version we would need to code it in too, so make sure architecture is modular"*. The pose source sits
  behind an interface; nothing Apple-only goes in the 3D core.
- **A general engine.** *"all the 3d stuff is based on an engine, so whatever engine the poser is building right now
  should not be specifically for that feature and should be moduler."* The engine provides the scene, meshes,
  materials, skeletons and rigs, cameras, lights and a renderer interface. The figure is the first *content* on it.
- **Resources.** *"the ipad is limited on resources. This 3d engine if implemented naively would just add even more
  memory and compute time and potentially overload the system. Scheduler and memory manager should take care of it,
  plus some behaviors, like baking for example, with the 3d engine only being on when its selected and editing, and
  then when the user exits to do other stuff it just offloads itself leaving behind an image."*
- **Later, with room left for it now:** import from Blender; assigning rigs to imported objects and posing them;
  imported objects as plain reference; shadows; a rotatable sun; added lights.

Dec 7 evening, on the iPad (build d2adfd87; TODO 31's A5 block — his words, which bind):
- **Orbit like CAD, not a gimbal:** *"viewport-based rotation"* — the drag turns the view about the screen's axes, not
  about the world's z. **Two fingers also roll the camera**, *"as they rotate the canvas in Move Canvas"*.
- **The arm is janky when moved backwards** (his recording `recording-20261207-202711`).
- The *"Looking around, not the shot"* banner *"takes too much space"*: drop it and **grey out Camera View** when already
  in the camera's view. **Drop the joint rotation sliders**; he wants *"a better UI for moving the nodes"*. **Tapping the
  screen must not exit** the 3D session — *"Done does that"*.
- A **dolly zoom control** in place of the left sliders: *"hold it and move the finger up/down to change focal length and
  camera distance together"* (not a plain slider). Buttons below it: **infinite focal length** (orthographic) and the
  **cardinal views** (front, back, left, right, top, bottom, as in Blender).
- **Several 3D objects in one 3D layer**, so the 3D session hangs off the **Move tool**, with two modes: **Move and
  Rotate** (the default; an on-object gizmo with axis arrows and rotation rings, as in his reference picture) and
  **Pose**. *"A Mirror button on the Move menu may help."*
- **Show the camera:** a camera gizmo (a square-based pyramid, as in Blender) where the shot's camera is, while looking
  around.

Standing rules that shape every section below:
- No regressions, measured where the artist works (AGENTS.md bar 7).
- Real time (SCHEDULER.md): main never waits and never does canvas-sized work, a touch outranks everything, and the
  latest request wins.
- Machine-independent: limits are read from the machine, and the iPad 9 is the floor.
- A saved-format change is round-tripped against a package the previous build wrote.

## 1. What exists that this builds on

| Piece | Where (symbols) | What the figure takes from it |
|---|---|---|
| **The layer kind enum** | `Models/LayerKind.swift`: `LayerKind` (`raster`, `vector`, `value`, `transform`), and the four `switch`es on it with no `default:` — `holdsPixels`, `bakesIntoLayersBelow`, `defaultNameStem`, `carriesEffect` — plus three outside it: `Tool.textUnavailableReason`, `CanvasManager.selectionMembershipUnavailableReason`, `CanvasActiveLayer.init(kind:)`. `LayerKindLogicTests` walks `allCases` through all of them | a fifth case, `.scene3D`, answers every one at compile time (TRANSFORM_LAYER.md §3.2 is the precedent: the transform layer was added exactly this way) |
| **How a layer reaches the compositor and the baker** | `RenderTree.renderNodes(inContainer:atFrame:documentFrame:…)` → `CanvasManager.leafSnapshots` (extension in `Engine/RenderRequest.swift`) → one `LeafSnapshot` per leaf (`Engine/FrameRecipe.swift`: `version: LayerContentVersion`, `content: .solid / .cel(PixelOps.FrozenCel)`) → `FrameRecipe.resolve()` → `Compositor` / `MetalCompositor`; the baker keys a frame on `FrameBakeKey` and notices structural edits through `FrameBaker.StructuralStamp` | the figure is one more leaf; nothing in the compositor changes |
| **The seam a computed picture already uses** | `DerivedCelContent` (`Models/CelContentProvider.swift`): an `identity: AnyHashable` that names everything the picture depends on, plus a pure, thread-safe `render(quality, resolution) -> UIImage?`; `isProvisional` for a stand-in. Minted on main by `CanvasManager.derivedCelContent(for:atFrame:…)`, rendered by `FrameRecipe.resolveSources` on workers; its identity reaches `LayerContentVersion.derived` and `PixelOps.RasterizeKey` | **the 3D layer's leaf goes through this seam**: identity = the render identity (§2 ruling 4); render = the picture from the layer's picture table, or a one-shot render job when it has none (§4.3), the last picture standing in meanwhile (`isProvisional`). The flatten memo, the bake store's hold dedupe and the frame-step read all work with no new arm (§2 rulings 3–4) |
| **A pixel-less layer gated by its bar** | the transformation layer: `Layer.transform: LayerPose`, gated by its block (TRANSFORM_LAYER.md §2 rulings 1 and 17 as reversed by TODO (62)): its own tracks crop to the union of its blocks via `CanvasManager.transformLayerBlockCoverage` | the 3D layer's bar means "only here" in the same way, and its tracks crop the same way |
| **Keys** | `AnimationCurve` (`Models/AnimationCurve.swift`: `.constant/.linear/.bezier`, tangent `.autoClamped` by default, a step per channel, KEYFRAMES §2.10); KEYFRAMES §2.31: every component is its own curve, Add Keys primes, an edit keys only what changed; one routing function `KeyframeControl.write` (§2.27's five arms); `keyframeFrames(of: KeyframeTarget)` is the union of marks and keys (§2.28), `KeyframeTarget` = `.layer(id:)` / `.folder(id:)`. Homes on a layer: `effectTracks`, `channelTracks` (`TargetChannel` rows, a fixed static list), `keyframeMarks`, `transform.track` (`TransformTrack`: a rest box + one curve per `PoseComponents` component) | the figure's joints and the camera are components with a curve each (§6) |
| **The Select tool** | not a `Tool` case: it is a *panel*, `ActivePanel.select`, shown as `SelectPanel` in the bottom dock; its touches go to the selection overlay (`CanvasTouchInputs.selectionOverlayIsCapturing`). A loop that catches an object hands the dock to that object's editor (`SelectPanel.editObjectTabs` — Edit Text, Edit Gradient) | a 3D layer with Select open: a tap picks a 3D object instead of starting a loop, and the dock becomes the object's menu (§5.6) |
| **The bottom dock** | `Views/BottomDock.swift`: `BottomDock.preferredWidth` 760 pt, `minimumWidth` 360, docked above the timeline; held to its rules by `BottomDockLogicTests` | the 3D object's menu is a docked bar of the same geometry |
| **Who owns a canvas touch** | `Models/CanvasTouchOwner.swift`: `CanvasTouchOwner` (one finger: `activeLayerStroke`, `selectionOverlay`, … `puppetPins`, `catchAllNotice`, `nobody`), decided from `CanvasTouchInputs` + `CanvasTouchChrome`, exhaustively enumerated by `CanvasTouchOwnerLogicTests`. **Two fingers are deliberately not an owner there**: `Models/CanvasTouchCore.swift` decides navigation, and it is "never gated by tool, panel, floating piece or layer state"; the one exception is a drag that already holds a touch (`mayNavigate`) | one finger: a new owner `.scene3DView`. Two fingers: **a new navigation target** in `CanvasTouchCore` — the 3D view instead of the canvas — the one real change to an invariant (§5.6, §12) |
| **Holding a gesture off the document** | `HeldEdit` (`Models/CanvasManager+LiveEdit.swift`: `.pose`, `.celContent`, `.liquify`, `.grade`, `.interpolation`, …), `CanvasManager.liveEdit`, not `@Published`; a lane per live edit: `LatestWins(scheduler: .shared, key: JobKey(…))` (`Engine/LatestWins.swift`), e.g. `puppetPictures`, `liquifyPictures`; `CanvasPresenter` swaps whole pictures (rule 10) | an orbit or a pose drag is `HeldEdit.scene3D`: main sends numbers, a latest-wins lane renders at display resolution |
| **Puppet** | `Engine/Deform/ARAPSolve.swift` (`nonisolated enum ARAPSolve`, `solve(rest: Lattice, factorization:, start: [CGPoint], …)`, `localTarget(_: Matrix2x2, …)`), `PuppetRig` (pins as data rows), `PuppetOverlayView` (hollow-ring pins, 22 pt reach), `CanvasTouchChrome.puppetPinOrPiece` | **the solver is not reusable**: it is a 2D lattice-mesh solver (`CGPoint`, 2×2 rotations), and a skeleton is a tree of 3D rigid bones. **What is reused is the shape**: pins as constraints the solve must keep, a short solve that reports whether it settled, the latest-wins lane, the pin's look and reach (§5.3) |
| **The recording** | `Debug/SceneRecording.swift`: `SceneReflection` walks the model with `Mirror`, so a stored property on `Layer` is recorded with nobody touching the recorder; `SceneRecordingLogicTests` fails on a stored property it does not hold, or a new class-typed property not in `SceneReflection.payloadClasses` | keep the 3D payload all value types (the mesh is derived, never stored); the 3D selection and the free view are editor state and must reach the `selection` / `editor` events (§2 ruling 12) |
| **The scheduler and memory** | `Engine/Scheduling/` (`Scheduler`, `JobClass` R0–R3, `CancelToken`, `TouchFlag`), `Engine/MemoryBudget.swift` (one admission point, peak granted whole), RENDER.md §3.8 strips (`StripWindow` on `FrameRecipe.window`), `tools/check-scheduling-seam.py` | a 3D render is a job like any leaf flatten; its peak is admitted; it is cut into tiles that are checkpoints |
| **Metal** | each engine makes its own device (`MetalCompositor`, `MetalEffects`, `MetalFillEngine`, `ImageWarp` call `MTLCreateSystemDefaultDevice`); `MetalCompositor.readBack` brings a texture to the CPU | the figure's Metal backend is one more engine, offscreen, behind a protocol (§7) |
| **Placed objects** | `VectorElement.image / .video / .stream` — placed rectangles inside a vector cel, each refused by name in every ink arm (eraser split, interpolation, recolour) | considered as the home for a figure and **rejected** (§2 ruling 2) |
| **The Add menu** | `Views/AddMenu.swift` (`ActivePanel.add`): Insert Photo, Insert Video (new layer), Stream Screen (new layer), Add Text, Rectangle, Ellipse, Linear Gradient | **3D Figure (new layer)** is one more row, the Video/Stream precedent |

Nothing 3D exists: no mesh, no 3D math, no depth buffer, no `simd` quaternion use, no Vision import. A grep for
`VNDetect`, `SCNScene`, `RealityKit`, `ModelIO` over `PaintSoftware/` finds nothing.

## 2. Rulings this spec makes (engineering, not the owner's)

1. **A general engine in its own folder, with content on top.** The engine knows only general things: scenes,
   nodes, meshes, materials, skeletons, skins, rigs, cameras, lights, channels and renderers. It knows nothing
   about a figure, a hand, IK targets named "hand", or the paint app. The mannequin, the hand and later an imported
   model are each *content*: a builder that produces engine objects. The poser's IK is a general rig solver that
   works on any skeleton whose joints carry **roles** (§3.4). §3 shows the split.
2. **A layer kind of its own, `LayerKind.scene3D`**, not a placed element in a vector cel. The element route
   (`VectorElement.figure`, like `.stream`) was weighed and rejected for three reasons:
   - it puts a camera inside every cel instead of one per scene;
   - two figures in one shot could not hide behind each other;
   - it adds a refusal arm to every ink path, as `.video` and `.stream` did.

   The owner also said *"3D model layers"*. How the new kind answers the existing switches:
   - `holdsPixels` is **false**: no stroke, fill or text lands on it. A brush on it raises the catch-all notice
     *"3D layers can't be drawn on — add a layer above to trace"*.
   - `bakesIntoLayersBelow` is **false**: it is drawn, not applied to what is beneath.
   - `carriesEffect` is **false**.
   - `defaultNameStem` is **"3D"**.
   - `CanvasActiveLayer` is **`.noDrawingSurface`**.
3. **Outside editing, the layer is pictures, not an engine** (owner, Dec 6; §4). Each distinct look of the layer
   gets a picture: a held pose or an unmoving camera shares one picture over every frame it covers. The pictures
   are kept in the layer's **picture table**, keyed by a render identity, and each picture is an ordinary
   memory-manager entry that spills to disk. The compositor and baker read a picture exactly as they read a raster
   cel. The engine wakes in only two cases:
   - the artist selects a 3D object to edit it;
   - a frame's picture is missing (§4.3). Then a **one-shot render job** builds what it needs, renders and lets go.
4. **The picture's identity is complete.** It is a hash over everything the picture depends on:
   - content geometry versions, or an imported asset's content hash;
   - every node transform and joint angle resolved at the frame;
   - the camera, the lights and the materials;
   - the style;
   - the canvas size and the render resolution.

   It reaches `LayerContentVersion.derived`, so the bake store's hold dedupe, `FrameBakeKey` and RENDER.md §3.8's
   size-keyed caches all stay correct (§12). `FrameBaker.StructuralStamp` stamps the scene's stored base and
   tracks, as stage 3 of TRANSFORM_LAYER.md had to for container poses.
5. **The bar means "only here"**, as for a transform layer. Outside its blocks the layer draws nothing. Its tracks
   crop to the union of its blocks, with a boundary key first (the TODO (62) rule).
6. **Built-in content is stored as numbers; imported content as an asset file.** A built-in figure is a body
   preset, a few proportions, a pose (one number per joint component) and a style. Its triangles are a pure
   function of those plus a `geometryVersion` constant, rebuilt whenever the engine wakes, and never written to the
   package. An imported model (§9) is a file in the package's asset folder, as a video is (`ProjectStore`'s asset
   machinery). Its meshes are decoded only while the engine is awake.
7. **The engine core is plain Swift with `Foundation` only.** It imports no `UIKit`, `CoreGraphics`, `Metal`,
   `Vision` or `simd` (that module's `simd_quatf` and `simd_float4x4` are Apple's). Vectors are the standard
   library's `SIMD3<Float>` and `SIMD4<Float>`; matrices and quaternions are small types of our own. Curves come in
   through a protocol (§3.3), so the core does not import the app's `AnimationCurve`. It builds with any Swift
   toolchain (Windows and Android have one) and is written so that a port to another language is a translation.
8. **One render entry, windowed, with two backends.** The renderer takes a window of the canvas in canvas points
   and a resolution in pixels per point, and renders exactly that window (an off-centre projection). The same call
   serves a whole frame, a RENDER.md §3.8 strip, a VIEWPORT_RENDER.md tile at any level (`tmp/dec6-viewport`), the
   live display and export. The two backends, as the compositor has:
   - a small CPU reference rasterizer in the core, which is the test oracle and a fallback anywhere without the GPU
     backend;
   - a Metal backend for production.

   A parity test holds the two together.
9. **Rig solving is general and closed-form where it can be.** Two-bone chains (arms, legs, any two-joint role
   chain) use analytic IK. Longer chains (spine, neck, a tail on an imported model) use FABRIK with limits. Every
   joint can also be set directly by angle (FK). Pins are constraints the solve keeps. This is not `ARAPSolve`,
   which is a 2D lattice solver (§1). Each solve takes microseconds (INFERRED).
10. **A joint's rotation is three named angles — Bend, Side, Twist — with a box of limits.** Each angle is one
    component with its own curve (KEYFRAMES §2.31). A box is convex, and `.autoClamped` tangents keep a segment
    between its two keys, so **an in-between can never leave the joint's limits**. This is the same convexity
    argument §2.31 makes for the keystone.
11. **The camera and every light are nodes with numbers.**
    - Camera: a pivot (x, y, z), yaw, pitch, roll, distance and lens (35 mm-equivalent focal length).
    - Sun: azimuth, elevation and strength.

    Each number is a component. The *free view* the fingers orbit (§5.4) is editor state: never saved, never keyed.
12. **Recorded, by construction.** `Layer.scene3D` is a value type, so `SceneReflection` records it. The editor
    state this adds is a value on `CanvasManager` that the `selection` event reflects, and
    `SceneRecordingLogicTests` is extended to fail without it. That state is:
    - which 3D object and joint are selected;
    - the free view;
    - the pins;
    - whether the engine is live (§4).

    `CanvasTouchOwner.scene3DView` reaches the touch recording like every owner. The picture table is runtime and
    disk state, reported as counts, like the bake bar.
13. **Saved format.** `"scene3D"` is a new `kind` raw value, so a build without this feature cannot open a document
    that has a 3D layer (TRANSFORM_LAYER.md §3.2 stated the same consequence for `"transform"`). The decoder knows
    only the current format and fails loudly. No existing document changes, so no repair is needed; the round trip
    is tested against a package written by the build before.
14. **A pose preset and Reset Pose keep where the figure stands.** They set every body joint (fingers kept) and put
    the feet on the floor (`position.y = 0`), but keep its x, z and turn: the artist placed the figure, a preset poses
    it. Every pose edit — drag, slider, preset, hands, reset — is one undo step labelled *pose figure*.
15. **The dots: every joint but the fingers** (21 on the mannequin). Fingers are posed by the hand presets and the
    curl sliders (Q7); 30 more dots on two hands would bury the wrists. A dot that ends no limb or chain aims its own
    bone at the finger (a clavicle, a hip, a toe); a leaf aims its parent's. A drag selects its joint, so the sliders
    show what was last touched. The dots are worked out on the `3D view` lane with the picture and land with it
    (SCHEDULER rule 10): a dot is never drawn where the figure is not.
16. **Pins are re-anchored at each drag's start** where each pinned hand or foot then is. A pin on the dragged limb,
    or on a chain that shares a joint with it, follows the finger: otherwise the drag would fight its own pin.
17. **Hand presets go to the selected hand, or to both** when no hand is selected. The curls are read back from the
    finger angles, not stored, so the saved format does not change.
18. **`tracks` and `baselines` are written only when they hold something** (A4). A still layer saves exactly as A1–A3
    did, and a missing key decodes as no animation, so no document changes and none needs a repair.
19. **One step per 3D layer.** The bar's *On 1s / 2s / 3s* (shown once the layer has a curve) writes the step onto
    every curve, and a new curve takes it: a figure on twos is all on twos, as the artist draws it. The graph band
    can still ease each channel apart; it does not split the step.
20. **Leaving Live renders the frame on screen at R1, and only that.** Every other changed identity is a new
    picture the baker's walk asks for at R3 (the curves are in the structural stamp, so a key or a step marks the
    frames dirty): no second renderer, and a frame not yet drawn reads as unbaked on the bake bar (§4.4).
21. **A Pose edit on an animated layer goes through the one funnel** (`CanvasManager.writeScene3D`): the edited scene
    is compared channel by channel against the scene at the playhead, and each changed channel takes
    `KeyframeControl.write`'s arm on its own — so a drag on a primed frame keys only what it moved and seeds those
    channels on the other primed frames. The curves crop with the bar like a transform layer's; deleting a figure
    drops its curves. In the graph band a channel is `3d-<group>.<channel id>`, grouped Camera and Sun, then per
    figure Body, each arm, each leg, each hand, from the joints' roles.

22. **A limb that reaches a limit slides along it and never flips** (owner Dec 7, the arm jank). The two-bone IK's
    first joint takes the least turn from where it is; when that leaves its box, the swivel about the shoulder–hand
    line walks from it one degree at a time each way **only while the box is left by less**, so the limb comes to the
    nearest legal swivel *joined to where it is*. Where none is joined, it stops at the limit and the hand falls short
    of the finger — it does not jump to a legal swivel on the far side. **Root cause, from his recording:** the left
    hand dragged up and back took the shoulder to its −50° Bend limit; the old search took the legal swivel nearest
    the least turn *from scratch*, which flipped to the far side between two moves of the finger — the elbow swung
    46 cm (replayed exactly: his stored end angles, Side 49.5° and Twist 89.5°, are that flipped arm).
    `Engine3DPosingLogicTests.testTheOwnersArmDraggedBackwardsNeverFlips` replays his drag. **The walk is for a drag's
    next short step only** (`Rig.solve`'s `continuing`, which `Posing.Drag` passes while the finger moved under
    `continuousStep`, 0.25 m, since its last move — his drag stepped at most 0.09 m): a fresh solve, or a finger that
    jumped (a target set across the body, ~0.9 m), takes the nearest legal swivel wherever it is, so every target a
    legal pose reaches is still reached (the gate caught the walk alone missing 3–9 in 150).
23. **The orbit is CAD's** (owner Dec 7): the free view turns about the pivot on the **screen's** axes — across about
    the screen's up, down about the screen's right — with no tilt stop; the camera's numbers are read back from the
    turn nearest the last ones (`Camera.oriented`), so they change smoothly over the top. Two fingers turning **roll**
    the free view about the point between them, as Move Canvas turns the canvas (`Scene3DFreeView.navigated`).
24. **Only Done leaves** (owner Dec 7) among the canvas's own touches: a tap on the paper lets a tapped joint go and
    nothing else. The other leave triggers (another layer, a drawing tool, Play, the Select panel closed, the app in
    the background) stay. **No badge**: on the shot, Camera View and Camera to View are greyed out; looking around
    they light and the shot's frame is drawn dashed. **No joint sliders**: a tapped dot names its joint on the bar (Pin
    and the hand presets act on it); the curl sliders stay (they are a hand's shape, not a joint's rotation).

25. **The left rail is the camera's** while a 3D object is selected (owner Dec 7): in place of the size and opacity
    sliders, the **dolly-zoom control** — held and moved up or down, the free view's focal length and distance change
    together so the subject keeps its size (up a longer lens, down a wider one, 14–200 mm, a factor of e per 100 pt;
    `Scene3DFreeView.dollyZoomed`, `Camera.withLens`) — then **∞** (orthographic, a toggle; the dolly is greyed while
    on) and the **six cardinal views** in the world's axes (the figure stands on +Y facing +Z: Front looks at its face).
    Like the orbit, each moves the **free view** only (Q3's answer: looking around never edits the shot; Camera to View
    keeps it). The lens reaches the bar only at the lift, so a tick of the dolly costs no editor-wide SwiftUI pass —
    the rail shows its own number while the finger is down.
26. **The camera gizmo** (owner Dec 7): while looking around, the shot's camera is drawn where it is as a pyramid —
    its eye, a base the frame's shape a tenth of the way to the pivot (so its spread is the lens's field), and a
    triangle on the base's top edge for the camera's up, as Blender draws one; an orthographic shot is a box. Canvas
    chrome in orange beside the dashed frame, worked out on the `3D view` lane with the picture and landed with it.

27. **A 3D layer is a layer type; its objects are added from inside it** (owner, Dec 7: *"instead of 3d figure (new
    layer) in the add menu, lets have a 3D layer in the add layer type, and those only show up in the add menu
    there."*). The Add menu's "3D Figure (new layer)" row goes; **"3D Layer"** joins the new-layer types and makes an
    empty 3D layer (no figure, the default shot); the 3D objects (Figure, and Hand when H3 lands) appear in the Add
    menu **only while a 3D layer is the active layer**, and each adds into that layer, one undo step. A package with a
    figure layer opens unchanged (the format already holds a figure list; an empty list is new, and draws nothing).
    Built in A5c (§5.8).

## 3. The engine

### 3.1 The module split

```
PaintSoftware/Engine3D/
  Core/                    the engine — Swift + Foundation only; nothing about figures or the app
    Math.swift             Vec/Mat4/Quat/Transform over stdlib SIMD; off-centre projection for a window
    Scene.swift            Scene, Node (parent, local transform, components), stable NodeID
    Mesh.swift             vertex streams (position, normal, joint indices + weights, uv), indices, bounds
    Material.swift         shading model (toon, flat, shaded, line-only), colours, outline, later textures
    Skeleton.swift         joints, bind/rest transforms, limit boxes, roles (§3.4); forward kinematics
    Skin.swift             a mesh bound to a skeleton — rigid (one joint a vertex) or weighted (up to 4)
    Rig.swift              solvers over roles: two-bone IK, FABRIK chains, pins, limit clamping
    Camera.swift           perspective/orthographic, lens, orbit numbers ↔ view matrix, dolly-zoom
    Light.swift            ambient, directional ("sun"); point and spot reserved (§9)
    Channels.swift         ChannelID ("<node>.<joint>.bend", "cam.yaw", "sun.azimuth"); ChannelSource protocol
    Evaluate.swift         scene + ChannelSource + frame → posed scene (pure)
    Pick.swift             ray-casts against bounds and triangles (touches → node, joint)
    RenderScene.swift      the flattened draw list any backend draws: skinned vertex sets, materials, lights
    Renderer.swift         protocol Scene3DRenderer; RenderIdentity (the hash of everything drawn)
    CPURenderer.swift      the reference rasterizer (z-buffer, the four styles, inverted-hull lines)
    Outline.swift          the inverted hull's on-screen offsets, shared by both backends
    Importer.swift         protocol SceneImporter (§9) — no implementation yet
  Metal/                   Apple GPU backend
    MetalRenderer.swift, Engine3D.metal, MetalRenderJob.swift (the job's peak and checkpoints)
  Content/                 things built *on* the engine; each produces Scene nodes + Skeleton + Skin + Rig roles
    Content3D.swift        what content shares: Side, JointSpec → Skeleton, mirrored limits, lathe/box builders, PartBuilder
    Mannequin/             body presets → part meshes, skeleton with roles, rigid skin
    Hand/                  hand skeleton with roles, mesh, presets — the figure's hands and a hand alone; HandFit (§8)
PaintSoftware/Platform/Vision/VisionHandPoseSource.swift   Apple hand recognizer, behind HandPoseSource
PaintSoftware/Models/, Views/                              the app glue (§3.5)
```

The engine is one folder rather than a Swift package for now: the app has no packages, and this keeps the
pbxproj and test-target conventions the repo already has. Its import rule is checked by a test that scans the
folder's sources, so it can be lifted into a package with no edits.

### 3.2 The scene

A **scene** is a tree of **nodes**. Each node has a local transform and any of these components: a mesh instance
(mesh + material, optionally skinned), a skeleton, a camera, a light. A 3D layer holds one scene, with one camera
node, one sun and any number of objects. An **object** is the unit the Select tool picks: a figure, a hand, or
later an imported model. The scene's numbers are the layer's saved payload (`Layer.scene3D`). Its meshes are not:
they are content output or asset decodes, built when the engine wakes.

### 3.3 Channels — how animation reaches the engine without the engine knowing the app

Every animatable number in a scene has a stable **ChannelID** string, for example:
- a node's position: `fig1.root.x`;
- a joint angle: `fig1.elbowR.bend`;
- the camera: `cam.lens`;
- the sun: `sun.elevation`.

The engine asks a `ChannelSource` *"what is this channel at frame f?"* and gets a value, or nil for "the stored
base". The app implements `ChannelSource` over its `AnimationCurve` tracks (§6). So the app keeps exactly one curve
type, the graph editor works unchanged, and an Android/Windows port supplies its own. `Evaluate` turns
(scene, channel source, frame) into a posed scene. It is pure and is the one function every consumer calls:
- the live lane;
- the one-shot render job;
- the picture identity;
- picking.

### 3.4 Rigs work by role, so the poser is not the mannequin's

A skeleton's joints may carry **roles**: `hips, spine, chest, neck, head, shoulderL, upperArmL, lowerArmL, handL,
upperLegL, lowerLegL, footL, toesL` (and R), plus finger roles. Unity's "humanoid" mapping is the precedent. The rig
solver defines its chains over roles: the left arm is `upperArmL → lowerArmL → handL`, a two-bone chain whose end
is `handL`. So:
- The mannequin's skeleton carries roles because its builder assigns them.
- An imported Blender rig (§9) gets roles from a name map (`mixamorig:LeftForeArm`, `forearm.L`, `lowerarm_l` …) or
  from the artist assigning them once. The same dots, IK, pins and presets then work on it.
- A skeleton with no roles (a tail, a prop) still gets FK and per-chain FABRIK over any joint path the artist
  picks. Only role-based conveniences (pose presets, "pin the feet") need roles.

### 3.5 The app's side

| App piece | What it is |
|---|---|
| `LayerKind.scene3D`, `Layer.scene3D: Scene3DLayer` | the kind and its payload: the scene's numbers, the tracks (§6), imported-asset references |
| `Scene3DPictures` | the picture table (§2 ruling 3): `RenderIdentity → RasterSource`, each a `MemoryBudget` entry |
| `Scene3DSession` | **the live engine** while an object is selected (§4.1): the posed scene, meshes, the Metal renderer, the free view, pins, the live lane. Exactly one at a time, owned by `CanvasManager`, nil otherwise |
| `Scene3DRenderJob` | the one-shot render (§4.3): a scheduler job that wakes what it needs, renders one identity's picture, and lets go |
| `HeldEdit.scene3D`, `CanvasTouchOwner.scene3DView`, the 3D bar | the gesture, touch and dock glue (§5) |

## 4. Live while edited, an image otherwise — the engine's lifecycle and what it costs

### 4.1 Two states

| | **Offloaded** (the normal state) | **Live** (an object is selected for editing) |
|---|---|---|
| what exists | the layer's numbers (kilobytes) and its picture table | plus one `Scene3DSession`: posed scene, meshes, GPU pipelines and buffers, display-size live pictures, the free view, the pins, the rig solver |
| what the canvas draws | the picture for the frame shown, read like a raster cel's | the live lane's display-resolution picture while a gesture is held; the frame's full-resolution picture otherwise |
| engine CPU / GPU work | none | only while a finger moves, a slider moves or a frame's picture is rendered |
| how many | every 3D layer in the document | **at most one session in the whole app** |

**Entering Live** happens only by selecting a 3D object: the Select panel is open on a 3D layer and the artist taps
the object (§5.6). It is one R1 job: build the meshes from content (milliseconds, INFERRED), make the Metal
pipelines (the system's shader cache makes repeats cheap), and evaluate the scene at the frame. The picture already
on screen stays until the first live picture replaces it (SCHEDULER rule 10). Nothing else wakes the session.

**Leaving Live** happens on any of these:
- the bar's **Done**, or a tap on empty canvas (deselect);
- closing the Select panel;
- choosing another layer;
- picking a drawing tool;
- pressing **Play**;
- the app going to the background.

Leaving does three things, in order:
1. **Settle**: any held gesture lands (one undo step); the free view is dropped.
2. **Leave the image behind**: an R1 render job makes the full-resolution picture for the frame on screen if its
   identity has no picture yet. R3 jobs make the pictures for every other distinct identity the session changed
   (§4.4); untouched frames already have theirs. The live picture stays on screen until the R1 picture lands.
3. **Offload**: the session is released once its R1 render is submitted. Meshes, pipelines, GPU buffers, the
   display-size pictures and the solver all go. The R3 renders that follow are one-shot jobs (§4.3), not the
   session.

### 4.2 Memory: the memory manager owns all of it

Every allocation the engine makes is either a **grant** or an **entry** of `MemoryBudget` (SCHEDULER.md rule 5;
TODO 9). The engine frees nothing on its own except its grants.

| What | Kind | `NextUse` / `ComesBack` | Size (INFERRED unless cited) |
|---|---|---|---|
| a frame's full-resolution picture in the picture table | entry | `.now` on screen, `.soon(rank)` for frames near the playhead, `.unlikely` otherwise; `.disk(ms:)` once spilled (written once, then reloadable) or `.rebuild(ms:)` before that | **95 MiB at 5000²** (MEASURED arithmetic, TODO Queue 9 note), the same as any layer picture |
| a render job's working set: one tile's resolved colour (MSAA colour and depth stay in GPU tile memory, `memoryless`) and the job's mesh and pipeline objects | grant, admitted at the job's peak before it starts, returned when it ends | — | ≈ 4 MiB a 1024² tile + ≈ 2 MB of meshes + pipeline state ≈ **8 MiB** |
| the live session: meshes, pipelines, GPU vertex buffers, two display-size live pictures (2160×1620 RGBA on the iPad 9, 14 MB each), the solver | one grant for the session's life, admitted as R1 on entry | — | ≈ **35–45 MiB** on the iPad 9; scales with the screen, not the canvas |
| the numbers (scene, tracks) | document | — | kilobytes |

**When offloaded the engine costs nothing** beyond the layer's pictures, and those are ordinary entries the manager
spills, reloads or drops like any layer's: under S5's merged pictures (SCHEDULER_DESIGN.md §6) a 3D layer that is
not the active one is inside a merged picture and its own picture need not be resident at all. **Live, the engine
costs about one display-size working set** (~40 MiB, INFERRED), **not a canvas-sized one**: no depth or MSAA buffer
is ever canvas-sized, and the full-resolution picture is the one the layer would hold anyway. The session's
grant is an R1 admission, which is never refused (SCHEDULER rule 5): it evicts what it can, like any answer, and a
grant past the budget is logged by the recorder.

### 4.3 What wakes a one-shot render (and what does not)

A **one-shot render job** (`Scene3DRenderJob`) runs whenever a picture is asked for that the table does not hold.
It is admitted at its peak (§4.2), builds the meshes it needs (or reuses a live session's), renders the window
tile by tile, each tile a checkpoint (SCHEDULER rule 3), stores the picture as an entry, and releases everything.
Its class is the asker's:
- R1 for the frame on screen, a frame step or a frame read;
- R3 for the background bake of other frames.

Latest wins (rule 4): an identity no longer wanted is cancelled at its next tile.

What triggers one:
- **A frame's identity has no picture.** This happens when the identity changed through any of these:
  - an edit outside the session: a graph-band drag of a 3D channel, a key moved or deleted on the timeline, the
    bar stretched or cut, a step change;
  - **the render size changed**: the Render Resolution knob, a canvas resize, canvas padding;
  - an undo or redo that returns to an identity whose picture the manager has since dropped.
- **The picture is gone from disk**: the bake directory dumped between launches (RENDER.md §2.11; Q13 decides
  whether pictures are kept), a damaged file, or a format-version bump.
- **The Select tap that starts a session.** It loads the full session, not a one-shot job.

What does **not** wake the engine: the layer's opacity, blend mode, visibility, order, a folder move, an effect
above or below it, a mask, scrubbing, playing, onion skin, the eyedropper. Those are the node's business, or reads
of pictures that already exist.

### 4.4 An animated pose or camera: every distinct frame becomes an image, then the normal baker

Yes, through the normal machinery, in two stages:
1. **Each distinct identity across the layer's blocks gets one picture**, rendered by one-shot jobs at R3 (the
   frame on screen at R1). A hold, a pose on twos or a camera that stops is one picture for all the frames it
   covers; a 48-frame hold is one render.
2. **The baker then composites those pictures** into frames exactly as it composites a raster cel's. A frame
   whose 3D picture is not ready yet is simply a not-yet-baked frame: the timeline's bake bar shows it, and
   playback is visibly stale until it catches up (RENDER.md §2.10, unchanged).

Cost (INFERRED; E4 measured a 5000² picture at ~180–230 ms on the Mac's GPU through the simulator, Debug — over the
estimate below; the iPad 9 is not measured: PERFORMANCE.md §41):
- **Render**: one 5000² picture is 20–60 ms of GPU and read-back on an iPad 9. The comparator: one Metal composite
  at 2048² has a fixed cost of **7.3 ms** per call (MEASURED, PERFORMANCE.md "per-composite intercept", iPad 9
  Release).
- **A 10-second animation on twos**: 120 identities, 2.4–7 s of background render.
- **Disk**: a picture is mostly transparent with flat tones, so it compresses well with the bake store's LZ4,
  about 2–5 MB at 5000². That is 0.25–0.6 GB for those 120 pictures. This is why Q13 asks whether pictures are
  kept between launches or re-rendered.

### 4.5 Who does what, by scheduler class

| When | Work | Class / where | Bound |
|---|---|---|---|
| one-finger orbit, two-finger pan, a pose drag, a 3D slider — each frame | main writes the numbers (free view, target, angle); the session's lane solves (µs), renders at display resolution, hands the picture to the host | numbers on main (R0); the live lane, `LatestWins`, R1 | ≤ 1 frame behind the finger (INFERRED 3–8 ms GPU for 3.5 Mpx); the last picture stays meanwhile (rule 10) |
| a gesture's lift | the document changes once; one undo step; a render job for the frame on screen | R1 | firm ≤ 100 ms to the full-resolution picture |
| frame step while Live | evaluate at the new frame; the live picture at display resolution, then the full-resolution one | R1 | as any frame read |
| leaving Live | settle, render what changed, release | R1 for the frame shown, R3 for the rest | the session's grant is returned within one R1 render |
| bake / play / export | composite pictures; render any missing identity first | R3 (bake), R1 (the frame asked for) | as any leaf |
| photo → hand | Vision + fit | R2 | a moment, with a spinner on the sheet |

Every GPU wait is on a lane thread or a completion handler, never main. `tools/check-scheduling-seam.py` must pass
on every engine file.

## 5. The figure — the first content on the engine

### 5.1 Built, not licensed: a procedural mannequin

The figure is `Content/Mannequin`: a builder that turns about ten numbers into engine objects — part meshes, a skeleton whose joints carry roles (§3.4), and a rigid skin (each part follows one joint, one weight per vertex). Recommended look (owner question Q1): **an artist's wooden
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
| hand | palm block + 15 finger segments (3 per finger), shared with the standalone hand (§8) |
| foot | wedge + toe block |

Proportions come from the drawing canon (Loomis-style "heads tall"): adult ≈ 7.5 heads, idealised ≈ 8, child ≈ 5,
stylised/anime ≈ 6.5 with a larger head (Q8). A **body preset** is a named set of those numbers; "adjusting the rig"
(sliders over them) is the owner's *later*. Meshes (INFERRED): ~30 parts × ~800 triangles ≈ 24k triangles, the two
hands ~10k more; ≈ 1.5 MB of vertex data, built in a few milliseconds when a figure is created or loaded.

Rejected for the first figure: a smooth one-piece skinned body (looks more like a person, but a convincing body
generated without a sculpted asset is a project of its own, and skinning creases at elbows and knees are the
first thing an artist sees); ray-marched smooth blobs (25 Mpx × ~20 shapes × ~64 steps at 5000² is far over the
iPad 9's budget, INFERRED). Both are Q1's options so the owner chooses with pictures in front of him (§10 C1).

### 5.2 The skeleton, joints and limits

21 body joints plus 15 finger joints per hand: **pelvis** (the root: position and a whole-body turn), **spine** (lower), **chest**,
**neck**, **head**, and per side **clavicle**, **shoulder**, **elbow**, **wrist**, **hip**, **knee**, **ankle**, **toe**;
hands as §8. Each joint carries rest offsets (from the preset) and three limit boxes. Limits INFERRED from
standard range-of-motion tables, then tuned in E3 with pictures of the rig dragging each limb past its reach
(`tools/figure3d-pictures.swift rig`): the lower back took more bend and less twist, the chest more twist, the
neck and head more range, and the shoulder's Side −45 so a hand reaches behind the back. Left side shown; the
right is mirrored (Side and Twist negated):

| joint | Bend | Side | Twist |
|---|---|---|---|
| spine (lower back) | −25…+40 | ±20 | ±10 |
| chest (upper back) | −20…+30 | ±20 | ±30 |
| neck / head (each) | −30…+25 | ±20 | ±40 |
| clavicle | −10…+30 (raise) | ±20 (forward/back) | — |
| shoulder | −50…+180 | −45…+180 | ±90 |
| elbow | 0…150 | — | ±90 (forearm turn) |
| wrist | −70…+80 | −30…+20 | — |
| hip | −20…+120 | −30…+45 | −40…+45 |
| knee | 0…150 | — | — |
| ankle | −20…+50 | ±20 | — |
| toe | −30…+60 | — | — |

A hinge (elbow, knee) has one free angle; its others are fixed at 0. The pelvis's position and turn are unlimited.
Fingers (`Hand.layout`): knuckle −20…+90 Bend and ±20 Side, middle joint 0…110, last 0…80; the thumb's base
−20…+50 and ±30, then 0…60 and −10…+80.

### 5.3 Posing on a touchscreen

What the artist does (recommended; Q5 and Q6 decide the details). Everything here is the engine's `Rig` working on roles (§3.4), so the same dots, pins and presets later pose an imported rig:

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

### 5.4 The camera

- **Two cameras, as in Blender** (recommended reading of the owner's two buttons; Q3). The **shot camera** is part
  of the document: what the layer draws, keyable. The **free view** is where the fingers look from while the figure
  is selected. Orbiting and panning move the free view only, and while they differ the canvas draws the shot's frame
  as a dashed rectangle projected into the view (the badge that also said so is gone: owner, Dec 7).
  - **Camera View** snaps the free view back to the shot camera.
  - **Camera to View** makes the shot camera what the free view is — an edit to the document, one undo step, keyed
    per §6 if the camera is animated.
  - On **Done** (or deselecting), the layer shows the shot again.
- **Gestures on a selected figure** (Q4; owner Dec 7, §2 ruling 23): one finger orbits as CAD does (about the screen's
  axes, over the top with no stop — the turntable it replaced is gone); two fingers pan, turn (roll) and pinch (moves
  the free view closer or farther). The canvas's own pan and zoom come back when the figure is put
  down.
- **Lens** — a slider on the bar, 35 mm-equivalent, 14–200 mm, default 50 mm (a wide lens gives the foreshortening
  artists reach for in action poses). Changing it keeps the figure the same size on screen by moving the camera
  (a "dolly zoom"), so the figure does not jump.
- **The camera fills the canvas**: the shot's frame is the canvas rectangle, its aspect the canvas's aspect. Canvas
  padding and resizes (CANVAS_RESIZE.md) keep the camera's centre and vertical field.

### 5.5 How it draws, and how the artist traces it

**Renderer.** The Metal backend renders offscreen into a texture the size of the window asked for (§2 ruling 8), in tiles
of at most 1024² pixels (INFERRED; read from the device's limits, not fixed), each tile with **4× MSAA colour and a
depth buffer that never leave the GPU's tile memory** (`MTLStorageMode.memoryless` on Apple GPUs), so a tile costs
only its resolved linear colour and its encoded bytes (12 B a pixel, 12 MiB at 1024²). Each tile is a scheduler
checkpoint. A kernel encodes each resolved tile into a shared buffer exactly as the reference resolves (sRGB,
premultiplied); A1 wraps the picture at the picture-table boundary (§7).

**Styles** made for drawing over, chosen on the bar (default: Q2). A style is the engine's `Material` shading model applied to every part, so an imported model gets the same four (§9):

| style | what is drawn |
|---|---|
| **Toon + line** | two- or three-tone shading from the scene's sun (light, mid, shadow), plus an outline |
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

### 5.6 Selecting it, its menu, and who owns the touches

- **Selecting.** With the Select panel open and the active layer a 3D layer, a **tap on a figure selects it** (the
  engine's ray-cast, §5.3); a tap on nothing deselects. The Select panel's loop does nothing on a 3D layer
  (`selectionOverlayIsCapturing` gains a clause), and the dock shows **the 3D bar** in the Select panel's place —
  the `editObjectTabs` hand-off, without the loop. Tapping the layer's row while the Select panel is closed does not
  select a figure: one door, the owner's.
- **One finger** — a new `CanvasTouchOwner.scene3DView`, with `CanvasTouchChrome.scene3DHandle` (a dot, a ring or the gizmo, §5.8) beside
  `puppetPinOrPiece`: a touch on a dot poses, anywhere else orbits (Q5). `CanvasTouchOwnerLogicTests`' enumeration
  gains the new inputs' rows (a 3D object selected × every tool, panel and float).
- **Two fingers** — the one real change: `CanvasTouchCore` gains a **navigation target**, the canvas's view or the
  3D free view, chosen from one input (a 3D object is selected). The core's state machine is unchanged (pairs,
  slop, a finger joining or leaving); only where the pair's motion is applied differs. This keeps the core's
  promise that two fingers are never arbitrated by tool or panel — they are arbitrated by *one* flag the core is
  handed — and keeps the undo/redo taps working on a selected figure.
- **The Pencil** acts as a finger on a selected figure (it poses on a dot, orbits elsewhere); with no figure
  selected nothing changes.

### 5.7 What the artist sees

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

### 5.8 Several objects, and the Move tool's two modes (A5c, owner Dec 7) — the design

The owner's words are §0's Dec 7 block. What the code already has, and so what A5c does **not** need:
- **The saved format already holds several objects.** `Scene3DLayer.figures` is an array (Q10's answer, A1), each
  with its own `placement` (position, yaw, pitch, roll, scale) and pose; the picture, the identity, the tracks
  (`fig<n>.<joint>.<axis>`) and the graph band's groups are all per figure already. Moving, rotating, mirroring and
  posing write existing fields. **So A5c changes no stored property and needs no one-shot repair** — the brief's
  "migration" premise does not hold while the only kind of object is a figure. The day a second kind lands (H3's hand,
  an imported model) `figures` becomes `objects: [Scene3DObject]` with a kind, and *that* merge ships the repair
  (AGENTS.md: rewrite Projects, Backups and Trash at launch; the decoder knows only the new format).
- **Adding a second object** is ruling 27 (the Add-menu ask): Figure in the Add menu while a 3D layer is active
  appends one more figure to its `figures` (`fig2`, standing beside the others, the shot unchanged), one undo step;
  "3D Layer" in the new-layer types makes an empty one. An empty 3D layer (no figure yet) must draw nothing, record,
  save and open; the session on it has no object selected until one is added.

What A5c builds:
1. **The door is the Move tool** (owner: *"the 3D session hangs off the Move tool"*). The Move panel opened on a 3D
   layer wakes the session at once, with the last-selected object (the first, on a new layer) selected; the Select
   panel's tap-to-select and its 3D bar go (one door). A tap on another object selects it; a tap on empty paper does
   nothing (ruling 24). Closing the Move panel is the leave trigger the Select panel's closing was.
2. **Two modes on the 3D bar, Move and Rotate (the default) and Pose** — a segmented control. The orbit, roll, pan,
   pinch, the rail and the camera buttons work the same in both.
3. **Move and Rotate — the gizmo** (his reference picture's on-object handles): at the selected object's root joint
   (a figure's hips: at the feet the bar's card covered it on his 1080 × 810, and the hips are what a ring turns about), drawn
   as canvas chrome a fixed size on screen and landed with the picture (rule 10) like the dots: three **axis arrows**
   (X red, Y green, Z blue, in the world's axes, as Blender's default), three **rotation rings** about the same axes,
   and a **centre handle**. Dragging an arrow moves the object along its axis by the finger's travel projected on the
   arrow's screen direction (the plane-through-the-point mapping `dragged` uses, constrained to the line); a ring turns
   it about its axis by the angle the finger sweeps round the ring's centre on screen; the centre handle moves it in
   the plane facing the view. Each drag is one held gesture and one undo step (*move 3D object*), keyed per §6 when
   animated (`placement` numbers are channels already). The rotation is composed as a quaternion and read back as
   yaw, pitch, roll nearest the last (`Camera.oriented`'s reading, shared). A one-finger drag that starts off every
   handle orbits, as now. Picking a handle is the dots' reach (22 pt) against the handles' projected shapes.
4. **Pose — today's dots, and rings in place of the sliders** (*"a better UI for moving the nodes"*): every dot drags
   by IK as now (ruling 22's sliding included); a tapped joint shows **three rings** — Bend, Side, Twist, only its free
   axes, each about that axis of the joint's own frame — and a ring's drag turns that angle directly (FK, clamped to its
   box: `Rig.setting`), so the twist a drag cannot express has a handle again. One undo step per drag.
5. **Mirror** on the bar (*"a Mirror button on the Move menu may help"*): see Q15 (built as its recommendation).

**Built (A5c part 2)**: `Models/Scene3DGizmo.swift` — `Scene3DMode`, `Scene3DGrab`, `Scene3DGizmo` (the `Basis` the
lane lands with the picture: anchor, canvas origin, each handle's axis in view space; `shapes`/`handle(at:)`/`grabPoint`
on main; the drags `moved` (the arrow's line nearest the finger's ray), `slid`, `swept`/`turn`/`turned` (about the
anchor, read back by `Quat.yawPitchRoll(nearest:)`, now shared with `Camera.oriented`), a joint ring through
`Rig.setting`), `Scene3DFigure.mirroredPose`/`mirrored(across:)`; `CanvasManager+Scene3DGizmo.swift` (the mode, the
grab dispatch, `Scene3DHandleDrag` held as a figure, *move 3D object* / *pose figure* at the lift, Mirror);
`Scene3DTouchView` draws and grabs any handle (`grabAt`), `CanvasTouchChrome.scene3DHandle` → owner `.scene3DHandle`
(was `jointDot`/`scene3DJointDot`); the bar's Move & Rotate | Pose control and Mirror (Pose's presets, Pin and the joint
name show in Pose only); `canvas.host`'s label carries `s3giz:`.
6. Tests the brief names: cold-start XCUITests for the mode switch and a gizmo drag; `SceneRecordingLogicTests` must
   still hold every stored property (none is added) and gains the editor's new state (mode, selected object, the
   handle in hand); `CanvasTouchOwnerLogicTests` gains the gizmo's chrome rows; no main span over 4 ms during a gizmo
   or ring drag (Release, simulator).

## 6. Animation

- **A pose is keyed like a Move** (KEYFRAMES §2.31; Q9). Every joint angle, every object's position and turn, and
  every camera and sun number is a channel with its own `AnimationCurve`. The flow:
  1. Add Keys (from the cel menu, as today) primes a frame.
  2. A pose drag then keys **only the channels it changed**, seeding their old values on the neighbouring marks
     (§2.27's rule, unchanged).

  Without any keys, an edit writes the stored pose (the `.storedValue` arm). The camera works the same way, through
  Camera to View and the Lens slider.
- **Where the curves live — a third track dictionary, stated as such.** The channels are not a fixed list: they
  depend on the objects and skeletons in the scene. So they cannot be `TargetChannel` rows (a static `all`), and
  they are not a grade's (`effectTracks` is pruned by the effect in force). `Layer.scene3D` carries
  `tracks: [ChannelID: AnimationCurve]`, and the app's `ChannelSource` reads them for the engine (§3.3).
  - This is the cost TRANSFORM_LAYER.md §3.3 warns of, paid once and on purpose:
    - the union in `keyframeFrames(of:)` gains one arm;
    - `KeyframeControl.write`'s funnel gains one home;
    - the graph band gains one row family.
  - Persistence and the recorder come free, because the payload is a value type.
  - The curves crop to the layer's blocks (§2 ruling 5).
  - Deleting an object deletes its curves with it.
- **The graph editor** lists the 3D layer's channels in groups the artist opens:
  - Camera and Sun;
  - per figure: Body (hips, spine, neck and head), Left arm, Right arm, Left leg, Right leg, and each hand.

  The groups come from the skeleton's roles, so an imported rig is grouped the same way. Each angle is one row, so
  an arm can ease differently from a leg. Every channel carries a step (§2.10), so a figure animated on twos reads
  as drawn.
- **In-betweens stay legal** by §2 ruling 10 (box limits, clamped tangents).
- **Bake and play**: every distinct frame becomes a picture, then the normal baker composites it (§4.4). Nothing
  in the compositor, the bake store, playback or export learns about 3D.
- **"Bake" in KEYFRAMES' sense** (an authoring verb, §2.9) is Rasterize (Q11):
  - one undo step, behind the existing count-and-cost prompt;
  - the picture table becomes raster cels, one per run of identical frames, so holds stay one cel;
  - the 3D layer is gone.

## 7. Modularity — platform seams

The engine core (§3.1) imports only `Foundation`. Everything platform-specific sits behind three protocols in the
core:

```swift
/// Renders a posed scene for one window of the canvas. The CPU reference and Metal implement it.
protocol Scene3DRenderer {
    func render(_ scene: RenderScene, window: CanvasWindow, pixelsPerPoint: Float,
                cancel: () -> Bool) throws -> RGBA8Image          // premultiplied, rows top-down
}

/// Finds hands in a photo. Apple: Vision. Android/Windows: MediaPipe Hands (same 21-point layout).
protocol HandPoseSource {
    func hands(in image: RGBA8Image) async throws -> [HandObservation]
}
struct HandObservation {             // built in H2, in Content/Hand/HandFit.swift: a hand is content (ruling 1)
    var points: [SIMD2<Float>]        // 21, normalised image coords (y up), wrist first, then thumb→little, base→tip
    var confidence: [Float]            // 21
    var chirality: Content3D.Side?     // left / right, when the platform reports it
    var imageAspect: Float             // width / height
    var focalLength: Float?            // in image heights, from the photo's metadata
    // depthHint: [SIMD3<Float>]?      // 21 metric points (MediaPipe gives them) — added with its first user
}

/// Reads an interchange file into engine objects (§9). glTF first; written in the core, so it ports too.
protocol SceneImporter {
    func importScene(from data: Data) throws -> ImportedAsset   // nodes, meshes, materials, skeletons, skins
}
```

`RGBA8Image` and `CanvasWindow` are the core's own plain values. The app wraps the image in a `RasterSource` at the
picture-table boundary. Touch input is already platform-free: `CanvasTouchCore` takes contacts, not UIKit touches.

What a port replaces:
- the GPU backend (Vulkan, Direct3D or OpenGL; the CPU reference works meanwhile);
- the hand source;
- the photo picker;
- the views.

What a port keeps: the engine core, the content, the importer and all their tests.

## 8. The hand from a photo (after the figure)

**What Vision gives** (`VNDetectHumanHandPoseRequest`, iOS 14+, on device): up to N hands, each **21 points in 2D**
— the wrist, then for each finger four points (thumb: CMC, MP, IP, tip; the others: knuckle/MCP, PIP, DIP, tip) —
with a confidence each, and on iOS 15+ the hand's **chirality** (left/right). No depth. Google's MediaPipe Hands
(Android, Windows) returns the same 21-point layout and adds metric 3D "world" points, which `depthHint` carries.

**From 2D to a 3D hand** (`Content/Hand/HandFit`, platform-free):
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

H2 built steps 1–3 (§10): the palm's weak-perspective fit only starts the solve; every polish projects through a pinhole
with the photo's focal length. `HandPoseSource` arrives with its first conformer in H3.

The detection is one R2 job off main when the photo is chosen (INFERRED: tens of milliseconds on an A13); nothing
in it is real-time. The same interface takes a figure from a photo later (`VNDetectHumanBodyPose3DRequest`, iOS 17,
17 points in 3D) — noted, not designed.

## 9. Later — where each future feature plugs in (not built now)

| Feature | Where it plugs in | What this design already does for it |
|---|---|---|
| **Import from Blender** | a `SceneImporter` implementation, `Engine3D/Core/Import/GLTF*.swift`. The file is stored in the package's asset folder (as a video is). On wake its nodes, meshes, materials, skeletons and skins become engine objects. Add menu: "Import 3D Model…" | ruling 6 (assets are files, decoded only while awake); `Mesh` already has joint/weight streams; `Material` already has a colour per part; the picture identity includes the asset's content hash |
| **Assign a rig to an imported object and pose it** | two cases. (a) The file has its own armature (glTF skin): its joints get **roles** from a name map (Blender's Rigify `upper_arm.L`, Mixamo `mixamorig:LeftArm`, …), or the artist assigns the dozen main roles once on a picker. (b) A static mesh: "Bind to mannequin" fits the mannequin skeleton inside it and computes weights (nearest-bone, then smoothed) — the hard part, and its own design pass | §3.4: rigs, dots, pins and presets work on roles, so nothing in posing is mannequin-specific; `Skin` already takes weighted vertices (up to 4 joints each) |
| **Imported objects as plain reference** | a node with a mesh and no skeleton; moved, turned and scaled by an object box (later); styles apply through `Material` | the scene tree, picking and styles are object-generic |
| **Shadows** | a shadow-map pass in each backend before the tiles: the sun renders depth once a frame into one texture, read by every tile (INFERRED 2048² × 4 B = 16 MiB, a grant only while rendering); `Light.castsShadows`, `Material.receivesShadows`; an optional ground plane that only catches shadows | the renderer is already per-window with a per-frame setup stage; lights are scene nodes; the identity hashes lights |
| **A rotatable sun** | `Light(.directional)` already exists in every scene from day one (it drives the toon shading). Later: a sun handle on the 3D bar (drag to turn) plus Azimuth/Elevation sliders. Its numbers are already channels (`sun.azimuth`, `sun.elevation`), so it keys and animates like the camera | built in E1/E2; only the handle is later |
| **Added lights** | `Light(.point / .spot)` nodes; the backends loop over a small fixed number of lights (≤ 8, forward shading) — read from the device's limits, not assumed | `Light` is a component; `RenderScene` carries a light list; the identity hashes it |

**Interchange format: glTF 2.0 (binary `.glb`), recommended; the other three are not worth supporting first.**
- **glTF** is the reason to pick:
  - Blender ships an exporter for it by default, maintained by Blender and Khronos.
  - It is an open specification, and one compact binary file carries meshes, skins (armatures with weights),
    materials, cameras, lights (`KHR_lights_punctual`) and animation.
  - It is small to parse in plain Swift, so it lives in the portable core.
  - Android and Windows tools read it natively.
- **USD/USDZ** is Apple's favourite, but reading it in code means Model I/O (Apple-only, against ruling 7) or
  Pixar's large C++ library.
- **FBX** is proprietary, needs Autodesk's SDK, and Blender's FBX export is known to be lossy.
- **OBJ** carries no skeleton, no hierarchy and no rig, so it suits reference meshes only. It is a one-day addition
  if ever wanted.

No owner question: the choice follows from the portability rule and from Blender's own default.

## 10. Build order

Each step merges alone and leaves the app working.

**"Can start now"** means the step lives in new files under `Engine3D/` and touches nothing that TODO 190 or the
other live workers are changing (Liquify `tmp/dec6-liq4`, Puppet, TODO 40, the viewport design). The only shared
file is `project.pbxproj`: new files are added by hand, and TESTING.md's duplicate-id check runs on every rebase.

**Anything that composites into the layer stack waits for TODO 190's merge and its timed sweep to be green**
(orchestrator brief; TODO 32's note says the same for viewport work).

Steps: E = engine, C = content, A = app, H = hand.

| Step | What | Gate | Size; model | Start |
|---|---|---|---|---|
| **F0** | The owner rules on Q1–Q13; Q1 and Q2 are answered from **pictures** that C1 renders (AGENTS.md: render the A/B) | rulings recorded in TODO 31 | — | **now** (Q3–Q13 need no pictures) |
| **E1** — **built on `tmp/dec6-e1`** | Engine core: `Math`, `Scene`/`Node`, `Mesh`, `Material`, `Skeleton` (FK, limits, roles), `Skin` (rigid and weighted), `Camera`, `Light` (ambient + sun), `Channels` + `ChannelSource`, `Evaluate`, `Pick`, `RenderScene`, `RenderIdentity`; Codable scene numbers | fast tier Debug + Release, counts reconciled; logic tests mutation-tested: FK of a known chain to 1e-5; a weighted skin at 0.5/0.5 lands halfway; a window's projection tiles the whole frame with no seam; the identity changes with each input and not otherwise; Codable round trip; **a source scan that `Engine3D/Core` imports only `Foundation`** | ~1,300; Sonnet high | **built on `tmp/dec6-e1`**: 13 files, ~1,300 lines, 44 tests. Its conventions (+Y up; channel angles in degrees; a bone along its joint's +Y with Bend about X, Side about Z, Twist about Y; the lens on the frame's 24 mm height) head `Math.swift`. Every type is in the `Engine3D` namespace (SwiftUI owns `Scene` in the app module), so §7's `Scene3DRenderer` is `Engine3D.Renderer`. A camera or light node is a bare root. The identity hashes what is drawn, not names, limits or roles. `Importer.swift` waits for §9 |
| **E2** — **built on `tmp/dec6-e2`** | `CPURenderer`: z-buffer, the four material shading models, inverted-hull lines, sun + ambient lighting | fast tier; pinned on small fixtures: a cube's silhouette to the pixel, line width in pixels constant across zoom, deterministic bytes, the sun's direction moving the terminator | ~700; Opus medium (appearance) | **built on `tmp/dec6-e2`**: `Core/CPURenderer.swift` + 11 tests (`Engine3DCPURendererLogicTests`; also a strip and a tile equal the whole frame, near-plane clipping, the inner contour). What E4 must match: front faces counter-clockwise; top-left fill rule; `.four` sampling is Metal's standard 4× positions, shaded per sample; output sRGB-encoded, premultiplied; toon tones split at the suns' `N·L` 0.15 (two) or 0.55 / 0.1 (three); the line is `lineWidthPixels × pixelsPerPoint` output pixels (`lineWidthPixels` is in canvas pixels, so a tile matches the whole), pushed on screen, every copy of a position alike, mitred where flat faces meet (capped at 1/0.6), so a box's edge gets the full width. 1080×810 at four samples, ~22k triangles: ~0.08 s (MEASURED, Mac, -O, busy machine) |
| **E3** — **built on `tmp/dec6-e3`** | `Rig`: two-bone IK (bend side kept), FABRIK with limit boxes, pins, role chains, FK clamping | fast tier: a target reached within 0.01 units when reachable, otherwise the nearest reachable point; no angle ever outside its box; pins hold within 1e-4 while the root moves; no elbow flip across a 100-step drag sweep; a role-less chain solves by FABRIK | ~700; Sonnet high | **built on `tmp/dec6-e3`**: `Core/Rig.swift` + 14 tests (`Engine3DRigLogicTests`). Role chains (arms, legs, spine to the neck, spine to the head) by role, any parent line by `chain(from:to:)`. A two-joint chain whose second joint is a hinge (Side fixed) is solved closed form: the reach as a function of the hinge's Bend, the solution nearest the current bend first (a straight limb bends the positive way), the other side only if the first joint cannot aim the limb legally; a bend within 0.5° of full stretch is kept that far on its side, so a limb dragged out and back bends the way it went in. The first joint aims by the least turn from where it is (a swivel set by the elbow dot, `swivel`, survives the next drag), else the legal swivel nearest it. Anything else is FABRIK: point passes, each joint re-pointed by Bend and Side with Twist held (repeated passes do not wind a twist into the back), then a CCD sweep from the tip; the best pose seen is kept. Goals solve trunk first, then limbs. `movingRoot` moves the pelvis as far as every pin stays reachable — bisected on reach, then on the solved miss, so a pelvis pushed down past its feet stops at a full crouch — and a pin already out of reach does not freeze it. FK sliders clamp (`setting`). Limits tuned with ten rig pictures (§5.2) |
| **C1** — **built on `tmp/dec6-e2`** | `Content/Mannequin`: body presets → part meshes, skeleton with roles, rigid skin, pose presets; renders the Q1/Q2 A/B pictures at 1080×810 for the owner (through E2) | fast tier: each preset's heads-tall within 2 %; every joint has its role; deterministic mesh bytes per `geometryVersion` | ~800; Opus medium (appearance) | **built on `tmp/dec6-e2`**: five files under `Content/Mannequin` + 9 tests (`MannequinLogicTests`; H1 moved `MannequinShapes` out to `Content3D` and the curl test to `HandLogicTests`). The four bodies (Q8) in heads, the legs taking what trunk and head leave; 51 joints (21 + 15 a hand), every one with its role; rest = standing, arms down, palms in, thumbs forward, facing +Z; a positive Bend goes the way the body bends most (knees back, ankles point the toes, toes up), and the right side is the left mirrored (Side and Twist negated; `Content3D.mirror`). Three looks (wooden, smooth, blocks) as one rigidly skinned mesh each — the smooth body is overlapping rigid parts, not a skinned one-piece mesh; pose presets stand/walk/run/reach/sit; hand presets open/relaxed/fist/point/grip as five curls + spread (Q7), the last finger joint ⅔ of the middle one. H1 lifted the hand into `Content/Hand` and the shared builders into `Content/Content3D.swift`. `Mannequin.shot` frames figures head to toe by their projected bounds. `tools/figure3d-pictures.swift` renders the Q1/Q2 pictures (plus the four bodies) through E2; the Dec 6 set is in `~/PaintWork/dec6-3d-evidence/` |
| **E4** — **built on `tmp/dec6-e4`** | `Metal` backend: offscreen, tiled, memoryless MSAA and depth, the four shading models, the sun, read-back; cancellable per tile; the render job's grant admitted at its peak; passes `tools/check-scheduling-seam.py` | fast tier: **parity with E2** on fixtures (≤ 1 level a channel away from edges, edges within MSAA tolerance); a strip and a tile equal the whole frame's rows; §4's cost table **MEASURED** on the iPad 9 simulator and recorded in PERFORMANCE.md | ~900; Opus medium (GPU/CPU agreement) | **built on `tmp/dec6-e4`**: `Metal/MetalRenderer.swift`, `Metal/Engine3D.metal`, `Metal/MetalRenderJob.swift`, `Core/Outline.swift` (the hull's offsets lifted out of `CPURenderer`, bytes unchanged) + 7 tests (`Engine3DMetalRendererLogicTests`). Every rule is the reference's: front faces counter-clockwise, `less` depth, shaded **per sample at the sample** (`[[sample_id]]`, `sample_perspective` — without it 10 % of edge pixels miss), resolved in `rgba16Float`, encoded by a kernel as `Target.resolve` does. The outline's pixel offsets are worked out once a render on the CPU and applied per tile. The tile is the largest power of two whose 12 B a pixel fit 1/256 of the machine's memory (1024² on the iPad 9; 60 B a pixel where attachments are not memoryless). `cancel` is polled before the geometry and before every tile; `render(…budget:as:checkpoint:)` runs inside `MemoryBudget.withPeak(peakBytes)` (picture + geometry + one tile), refused whole for R2/R3, never for R1. Parity (MEASURED, M1 Pro Mac GPU, the four mannequin looks at 1080×810): away from edges ≤ 3 of ~841k pixels over a level (worst 2, on seams where overlapping parts meet); edges ≤ 0.44 % over a level, ≤ 0.05 % beyond one sample of four, none beyond two; strips, windows and 64² tiles byte-equal to the whole frame. The q12 csp sheet through both (MEASURED, Mac): E2 26–78 ms, E4 2–4 ms a 1080×810 cell without an outline and 12–15 ms with one (the CPU's hull offsets dominate). Simulator costs: PERFORMANCE.md §41. Pictures: `tools/figure3d-pictures.swift metal` → `~/PaintWork/dec6-e4-evidence/` |
| **H1** — **built on `tmp/dec6-e3`** | `Content/Hand`: 16 joints with roles, limits, mesh, presets (open, fist, relaxed, point, grip), used by the figure and by the standalone hand | fast tier; FK and limits as in E1/E3 | ~400; Sonnet | **built on `tmp/dec6-e3`**: `Content/Hand/Hand.swift` + 11 tests (`HandLogicTests`). One hand, two users: the figure's layout and mesh call `Hand.layout` and `PartBuilder.hand`, and a hand alone is `Hand.skeleton`/`mesh`/`meshID`/`node` with the wrist as its root — the tests hold the figure's hand joints, limits and triangles equal to the standalone hand's. Proportions are a Loomis hand on every body (orchestrator review, Dec 6): the middle finger as long as the palm; the thumb rooted low on the palm's side by the wrist, a fat metacarpal, turned 30° palmward off the palm's plane, its tip laid along the palm reaching the index knuckle; open and relaxed, it splays 40–60° off the index seen from the palm, the web showing; finger segments overlap at the joints so a finger reads as one piece. Presets are a `Hand.Shape`: five curl sliders 0…1 and a spread (Q7), the last finger joint ⅔ of the middle one; every preset and both slider ends lie inside every box on both sides; fist and point close the thumb over the index and middle fingers' middle segments, touching, and grip holds it beside the index. The shared builders moved from C1's files into `Content3D` with C1's mesh-byte pins unchanged; the proportions then moved both `geometryVersion`s to 2 and were re-pinned. The hand's own triangles are pinned per side and look. Pictures: `tools/figure3d-pictures.swift hands` (each preset from the thumb side and straight at the palm, and on the figure) |
| **H2** — **built on `tmp/dec6-h2`** | `HandFit`: 21 points → hand pose (palm fit, chirality, per-finger angles, LM polish) | fast tier: a synthetic round trip — 200 random legal hand poses projected with noise, ~~each recovered within 8° a joint~~ (refuted: see the last column); chirality picks the right mirror; low-confidence points fall back to relaxed | ~600; Opus medium | **built on `tmp/dec6-h2`**: `Content/Hand/HandFit.swift` (`HandObservation`, `HandFit`) and `Core/LeastSquares.swift` (`Engine3D.BoxLeastSquares`: damped least squares in a box, general) + 9 tests (`HandFitLogicTests` 5, `Engine3DLeastSquaresLogicTests` 3, `Engine3DMathLogicTests` +1 for `Placement(position:rotation:)`). The fit: the palm's weak-perspective closed form in both tilts (the Necker pair) → the palm polished alone through a pinhole → each finger from its three best grid minima (two tip minima each), polished alone → all 26 numbers polished together inside the boxes, with light pulls (the DIP toward ⅔ of the PIP; every angle toward relaxed). The observation carries the image's aspect and, when the photo says, its focal length in image heights (nil assumes 1.0, a phone's main camera); the result is the turn and the wrist's position in the camera's space (`placement`), the 16 joints' angles with the wrist at zero, the relaxed fingers and the RMS miss in palm lengths. A point below confidence 0.3 is ignored and its whole finger relaxed; fewer than three confident palm points is no fit; a chirality fits that hand only, none fits both and keeps the closer. **The row's per-joint bar is unreachable from 21 2D points**: over 200 random legal poses in uniformly random views, even at 0.0005 image heights of noise 17 hands have a joint off by more than 8°, and in 31 of the 32 such misses examined the fit explains the points *better* than the true pose does (a bone seen end-on, a finger flexing in a plane the camera sees edge-on). So the gate is: **no fit loses to the truth** (0 of 200), joints median ≤ 2° and 95th percentile ≤ 8°, the palm's turn 95th percentile ≤ 4° — MEASURED at 0.001 image heights of noise (about ½ % of the palm): 1.43°, 5.76°, 1.55° (45 of 200 hands with some joint past 8°). H3's 15° bar on real photos meets the same limit; a depth hint (MediaPipe's world points) or a second photo would lift it. ~55 ms a fit (MEASURED Mac, -O, busy machine; §8's < 1 ms was INFERRED) — one fit a photo, off main. Pictures: `tools/figure3d-pictures.swift handfit` → `~/PaintWork/dec6-h2-evidence/` |
| **A1** | **The layer, offloaded only**: `LayerKind.scene3D` and its switch answers; the `Layer.scene3D` payload; manifest encode/decode; the Add menu row; `Scene3DPictures` (the picture table as `MemoryBudget` entries, spilled to the bake directory); `Scene3DRenderJob` (one-shot, R1/R3, latest wins); the leaf reading its picture; block gating; `StructuralStamp`; the catch-all notice on a brush; layer-panel thumbnail; SceneRecording completeness. No editing yet: a figure is added standing in the default pose | fast tier Debug + Release; `LayerKindLogicTests`; package round trip; identity completeness (each input → a new identity; a size change cannot collide — the RENDER §3.8 trap); **one render for a 48-frame hold**; **the triggers of §4.3**: knob change, canvas resize and a missing file each cause exactly one render, while opacity, hide, reorder and scrub cause none (a render counter); the engine's memory back to its pre-render ledger after a job; cold-start XCUITest: Add → 3D Figure → the figure is drawn (pixels probed) → hide → play; **`tools/playcheck.sh`**; **the timed sweep** with a 3D layer in a Test1-shaped scene | ~1,100; Opus medium | **Built on `tmp/dec7-a1`** (Dec 6), Debug only: the leaf takes its picture through the `DerivedCelContent` seam (`CanvasManager.scene3DCelContent`, the first arm of `derivedCelContent`), so thumbnail, memo and bake dedupe come free; the render runs inside the asking job (its class, its checkpoints), single-flight per identity; main only reads the table. ppp = the knob's scale, in the identity. `Scene3DPictures` reuses `TileStore` (tiles put `.unlikely`, so they spill to `bakes/<project>/scene3D`, cleared on open, §13 Q13). Rulings taken while building: a transform layer above does not pose a 3D layer yet; a grade baked down leaves it as a `.cannotTakeColour` leftover; it gets neither Merge Down nor Bake; the recorder now writes a SIMD vector's lanes. Gate run: 316/316 then 108/108 + 2/2 (executed = static), six mutations red. Cold-start `Scene3DLayerUITests` green (Add → 3D Figure drawn, read off the pixels; one Undo removes it, Redo restores it; drawn again after a kill and reopen); `Scene3DLayerLogicTests.testTheOwnersLookSheet` renders Shaded and toon + outline for the owner (the switches have no control until A3). **Not yet done:** Release build, `tools/playcheck.sh`, the timed sweep, the owner's look confirmation |
| **A2** — **built on `tmp/dec7-a2`** | **Live**: `Scene3DSession` (enter on select, the leave triggers, settle → render → release); the 3D bar; free view vs shot camera; Camera View / Camera to View; one-finger orbit, two-finger pan and pinch via `CanvasTouchOwner.scene3DView` and `CanvasTouchCore`'s navigation target; `HeldEdit.scene3D` + its lane; undo | fast tier; `CanvasTouchOwnerLogicTests` enumerated with the new rows; `BottomDockLogicTests`; **the session's grant returned after every one of the six leave triggers**, and no session after a launch; cold-start XCUITest (select, orbit, the badge, Camera to View, Done, the new angle drawn, one undo restores it) with a screenshot at 1080×810; the existing navigation and Select UI classes run (bar 6); scheduler trace during a 3 s orbit: main spans ≤ 4 ms, no late frames, stale renders cancelled > 0; playcheck; **timed sweep** | ~1,300; Opus medium (touch ownership) | **built on `tmp/dec7-a2`**: `Models/Scene3DSession.swift` (`Scene3DFreeView`'s orbit, pan, dolly and the shot's dashed frame; `Scene3DLiveEngine`; the session holding its one R1 grant, sized by the picture on screen, and its `3D view` lane), `CanvasManager+Scene3DSession.swift` (the tap that picks and wakes it, the six leave triggers, Camera View / Camera to View as one undo step, the shot's picture rendered on leaving when the shot moved), `Scene3DTouchView`, `Scene3DBar`, `CanvasTouchOwner.scene3DView` + `CanvasTouchCore.NavigationTarget`, `HeldEdit.scene3D`; the catch-all stands down for the 3D view on a shown 3D layer (it would close the Select panel under the selecting tap); the recording carries the editor; the canvas label carries `scene3D:` and `s3tap:`. Gate run (22 classes, one simlock run): 250/250 executed = static, all green (Dec 7, after the rebase onto `8c1921dd`, 43–60 % idle). Cold-start `Scene3DSessionUITests` green (select, orbit, badge, Camera to View, Done draws the new angle, one Undo restores it; screenshots at 1080×810). **Orbit trace on the iPad 9** (`Scene3DOrbitBench`, `tools/ipad-test.sh`, a fresh process then two warm repeats, MEASURED Dec 7): Debug — cold first orbit main spans max 1.16 ms, begin 0.42 ms, end 1.04 ms, orbit calls ≤ 0.11 ms; warm ≤ 0.13 ms; Release, gated (`PAINTAPP_BENCH=1`) and green — cold max 0.18 ms, begin 0.73 ms, end 0.10 ms, calls ≤ 0.25 ms; warm ≤ 0.31 ms; ~107 pictures/s (the pre-orbit settle's largest span 5.6 ms cold, 2.8–3.0 ms warm, was 11–12 ms); ~20 pictures/s in Debug; late `3D view` answers 0; no scene posed on main. Split by probes on the iPad, a cold begin is 0.24–0.30 ms (the hold's mirror ≤ 0.24, the publish ≤ 0.17) — the simulator's 1.4–12.3 ms was the shared Mac's load. What did break 4 ms was A1's: naming a 3D cel's picture posed the figure on main for the engine's `RenderIdentity` at every mint (0.5–4.9 ms Release, up to 18 ms Debug, on the iPad), plus the first `AnyHashable`'s conformance scan — the just-added layer's thumbnail flush and its install fell before and inside the first orbit (29 ms and 5–7.5 ms spans). Now the derived identity is the request's numbers (`Scene3DRenderJob.Request.Numbers`, no evaluation), the table learns each key off main (`Scene3DPictures.key(for:)` / `storedPicture(for:)`), and `CanvasManager.init` warms the identity's type on a worker. Pinned load-independently, each mutation-checked red: the tap warms the hold before the session exists; an orbit sends `objectWillChange` only at its edges and queues no thumbnail; the add, frame mints, a flush and a main-thread read pose nothing on main (`Request.posedOnMain`); opening the editor warms the identity (`Scene3DPictures.runtimeWarmed`). **Not yet done:** `tools/playcheck.sh`, the timed sweep |
| **A3** | Posing: joint dots, drag (IK) with pins, joint sliders (FK), pose presets, Reset Pose; one undo step per drag | fast tier; cold-start XCUITest (drag a hand dot 200 pt: the hand moved on screen and the shoulder did not; pin a foot and drag the hips: the foot stayed; one undo); `CanvasTouchOwnerLogicTests` dot rows; playcheck; timed sweep | ~1,000; Opus medium | **built on `tmp/dec7-a3`**: `Engine3D/Core/Posing.swift` (what each dot's drag does — `Posing.action` — and `Posing.Drag`, the drag solved from where it began with its pins re-solved after), `Models/Scene3DPosing.swift` (the figure's pose as angles, sliders clamped by `Rig.setting`, presets, curls, Reset), `CanvasManager+Scene3DPose.swift` (dots, pins, the drag as `HeldScene3D.Gesture.pose`, sliders, one *pose figure* step each), the lane solving and drawing each move and landing the dots with the picture, `CanvasTouchOwner.scene3DJointDot` (`.jointDot` chrome), the bar's Pose / Hands / Reset Pose / Pin row, the joint's sliders and the five curls; `canvas.host`'s label carries `s3dots:`. Rulings §2.14–17. Logic tests: `Engine3DPosingLogicTests` 7, `Scene3DPoseLogicTests` 8, `CanvasTouchOwnerLogicTests` +1 (7,280 rows, 561 reachable a pair); thirteen mutations, every new test red under one. Cold-start `Scene3DPoseUITests` green: a hand dot dragged 200 pt moves the hand and not the shoulder, a pinned foot stays while the hips go down, each Undo restores one drag; screenshot `~/PaintWork/dec7-a3-evidence/A3-posed-figure-1080x810.png`. Gate run (36 classes, one simlock run, 80→56 % idle): 333/333 executed = static, 332 green; the red, `Scene3DSessionUITests`, flakes the same way on base (0.0 after Done, 1 in 2 on both). **3 s pose drag on the iPad 9** (`Scene3DOrbitBench.testAThreeSecondPoseDrag`, both feet pinned, the right hand dragged at 120 Hz, `PAINTAPP_BENCH=1`, fresh process, MEASURED Dec 7): Release — main spans max 0.25 ms, move calls ≤ 0.18 ms, begin 1.68 ms, end 1.45 ms, ~114 pictures/s, 5 stale dropped, late answers 0, one undo step; Debug — max 0.60 ms, ~18 pictures/s, 266 stale dropped. **Not yet done:** `tools/playcheck.sh`, the timed sweep |
| **A4** | Animation: `tracks` + the app's `ChannelSource`; `KeyframeControl.write` routing per channel; the `keyframeFrames(of:)` arm; crop to blocks; graph-band groups from roles; step; leaving Live renders every changed identity (§4.4) | fast tier: Add Keys → drag → only changed channels key; seeding on two primed frames; crop on shortening the bar; an in-between never leaves a limit box over a random sweep; a 24-frame animation on twos leaves 12 pictures; cold-start XCUITest (prime 1 and 12, pose at 12, scrub to 6 → in between, measured on screen); FrameBaker structural-stamp tests; playcheck; timed sweep | ~900; Opus medium | **built on `tmp/dec7-a4`**: `Scene3DLayer.tracks` / `.baselines` (keyed by `ChannelID.rawValue`, absolute frames) and `Models/Scene3DTracks.swift` (the app's `ChannelSource`; `resolved(atFrame:)` — the scene at a frame, curves evaluated and dropped, which is what a frame's request and the session read, so holds and twos name one picture; the layer's channel read/write by the engine's addresses; one step for the layer), `CanvasManager+Scene3DKeys.swift` (`writeScene3D`, the one funnel every Pose, preset and Camera to View edit goes through, routing each changed channel through `KeyframeControl.write`; `setScene3DStep`; crop to blocks; the graph band's rows and groups, `Scene3DChannelGroup`); `KeyframeState` carries the 3D curves (keyed frames, Add Keys' baselines, Clear Keys, undo); the bar's *On 1s / 2s / 3s*; the playhead re-renders the live picture. Rulings §2.18–21. Logic tests `Scene3DKeyLogicTests` 11 + `FrameBakerLogicTests` 1, every one red under one of eleven mutations. Cold-start `Scene3DAnimationUITests` green in 6 isolated runs, red once in the 4-clone gate (no figure after Add: BUGS.md's blank 3D layer) (prime 1 and 12, drag the head at 12: frame 1 holds, frame 6 lies between, measured off `s3dots:`; after Done the paper draws frames 1, 12, 4, 6, three of them distinct; screenshots at 1080×810). Gate run (60 classes incl. `SceneRecordingLogicTests`, 4 clones, 40 % idle): 767/767 executed = static, 759 green; the 8 reds re-run alone: 7 green, `SelectionAndMoveUITests.testMoveWithNoSelectionLiftsWholeLayerAndCommits` red alone and red 1 in 2 on origin/main (not A4). Scrub and play (`Scene3DOrbitBench.testScrubbingAndPlayingAnAnimatedFigure`, 48 frames on ones, every frame a new picture) **on the iPad 9, Release, fresh process (MEASURED Dec 7, `tools/ipad-test.sh`, the owner's app 1.0.43 (3477) before and after)**: scrubbing, 208 frames, every recipe mint ≤ 3.06 ms including the first, main spans max 1.93 ms, none over 4 ms; playing, 71 frames, mints ≤ 0.42 ms, spans max 0.42 ms; no scene posed on main. The first scrub's mint was 9.98 ms cold before the fix — probes split it into the walk's first use in the process (7.9 ms, which the editor's open composite pays, so the bench now mints that first), the picture table's lazy construction deleting the last launch's folder on main (2.2 ms; now a fresh folder per table, earlier ones swept off main: `Scene3DPictures.folder(in:)`) and the animated scene's types' first use (curves, request, numbers, the table's index; warmed off main in `warmRuntime`, `warmAnimatedMint`). Pins in `Scene3DLayerLogicTests`, each red under its mutation. **Not yet done:** playcheck, the timed sweep |
| **H3** | Hand from a photo: `VisionHandPoseSource`, the Add menu row "3D Hand from Photo", the photo picker, the fit, placing the hand (Q12) | fast tier; Vision on two fixture photos in the logic tier (fitted angles within 15° of hand-measured ones); cold-start XCUITest with a fixture photo; playcheck | ~600; Sonnet high | **after A2 and H2** |
| **A5** — the owner's Dec 7 asks (§0), three merges | **A5a** the fixes and cuts: the arm jank (§2 ruling 22), only Done leaves, no badge (Camera View greyed on the shot), no joint sliders, the CAD orbit and the two-finger roll (rulings 23–24). **A5b** the dolly-zoom control, orthographic and the six cardinal views, the camera gizmo. **A5c** several objects in one layer, the session on the Move tool with Move and Rotate (a gizmo) and Pose, Mirror, the saved format's one-shot repair | logic tests mutation-checked; a cold-start XCUITest per interaction; no main span over 4 ms during orbit, roll, gizmo or pose drags (simulator, Release); the Debug gate of the touched classes | ~2,500; Opus | **A5a built on `tmp/dec7-a5`**: `Rig.aim`'s swivel walks from the least turn only while the box is left by less (ruling 22; his drag replayed); `Scene3DFreeView.orbited` turns about the screen's axes and `Camera.oriented` reads the numbers back nearest the last; `Scene3DFreeView.navigated` rolls about the fingers (`CanvasTouchCore`'s turn, the centroid in canvas points); `scene3DTapped` never leaves; the badge, `setScene3DJointAngle`, `Scene3DFigure.setting` and the joint row are gone; the label carries `s3view:` (the free view). **A5b built**: the left rail (`Scene3DRail`: the dolly-zoom control, ∞, the six cardinal views), `Scene3DFreeView.dollyZoomed`/`looking(_:from:)`/`togglingOrthographic`/`cameraGizmo`, the gizmo drawn on the layer host. **Gate fixes**: the swivel walk only while a drag steps short (ruling 22); A4's step `Menu` is a `CanvasMenu`. |
| **A7** | Convert to Drawings (Q11; was "Rasterize", the old A5) | fast tier; one undo step; holds stay one cel; byte-equal to the picture table | ~400; Sonnet | **after A5** |
| **A6** | Gates: a `PlaycheckGateUITests` assertion (a 3D layer plays, a pose drag lands, one undo, the session released); the device bench when the iPad is already connected; PERFORMANCE.md entries | as stated | ~300; Sonnet low | last |

About **11,000 lines** in all. **Seven steps can start today** without waiting for anything in the queue: E1, then
E2, E3, C1, E4, H1 and H2, all inside `Engine3D/` with nothing on screen. Everything from A1 on waits for TODO
190. §9's later features each start with their own short design pass when the owner asks for them. Nothing in
A1–A6 has to change for them.

## 11. Test plan, in short

Every new assertion is mutation-tested: break it, see it go red, restore. The oracles are independent of the code
they check:
- FK against a hand-computed chain;
- the Metal render against the CPU reference;
- the hand fit against synthetic poses projected by the engine itself;
- IK against the closed-form reach;
- the lifecycle against the memory ledger: the engine's bytes return to zero after leaving Live and after every
  one-shot job.

Every visible step has a cold-start XCUITest that reaches the feature the way the artist would and **probes the
drawn canvas**, plus a screenshot at 1080×810 that a worker looks at. Every step that touches the canvas runs
`tools/playcheck.sh` and AGENTS.md bar 7's timed sweep, against the installed build and against the pre-scheduler
base.

## 12. Risks

- **Two-finger navigation is the riskiest edit in the plan.** `CanvasTouchCore` exists because a freeze on the
  owner's iPad was a gesture-recognizer state bug (43 flights). A2 changes only *where* a moving pair is applied,
  not how pairs are recognised. `CanvasTouchOwnerLogicTests` and the existing navigation UI classes must all run.
- **A session that does not let go** would be the naive engine the owner warned about. Two guards against it:
  - the session is the only live object and exists only between select and one of six leave triggers;
  - A2's gate asserts its grant is returned after each trigger, and A6 adds that assertion to the install gate.
- **Wake storms.** A knob change or a canvas resize invalidates every 3D picture at once. The renders are R3 jobs
  in latest-wins order around the playhead, each admitted before it starts, so they queue rather than pile up;
  only the frame on screen is R1.
- **Disk for animated figures** (INFERRED 2–5 MB per distinct 5000² picture): see Q13.
- **Looks.** A procedural mannequin can look cheap. Mitigations:
  - pictures go to the owner before E4 (Q1, Q2);
  - the style set is a drawing aid, not a render.
- **Size-keyed caches** (the RENDER.md §3.8 trap): `PixelOps.RasterizeKey`, `MaskResolver.CacheKey` and
  `MetalCompositor`'s `UploadCache.Key` are keyed on buffer size. Two different 3D pictures at the same size collide
  unless the render identity is complete. A1's identity test exists for this.
- **Render cost** (INFERRED 20–60 ms for a distinct 5000² frame): absorbed by the background bake; a frame step
  stays under R1's 100 ms. If E4 measures over, the tile size and MSAA count are read from the device's limits
  (the machine-independent rule). The picture is never made smaller (RENDER.md §2.12: the knob is the truth).
- **Independent angle curves** can give a different arc than a whole-rotation blend for large shoulder moves. The
  angles stay legal (§2 ruling 10), and the graph editor fixes the arc. A4 renders a sweep for review.
- **IK pops**: the elbow and knee keep the bend side from the previous pose, so they do not flip mid-drag. A fully
  straight limb has no bend side and keeps the last one it had.
- **Hand from a photo**: occluded fingers and depth ambiguity will sometimes give a wrong curl. The fit is a
  starting pose the artist corrects; low-confidence fingers are left relaxed rather than guessed.
- **Platforms**: MediaPipe's model files are Apache-2.0; the licence is checked again when a port happens.
- **Memory at 16k**: a whole picture is 1 GiB there. The picture table becomes per tile under VIEWPORT_RENDER,
  and §2 ruling 8's windowed entry already renders tiles.
- **Parallel workers and `project.pbxproj`**: every engine step adds files, so rebase and run the duplicate-id
  check.

## 13. Questions for the owner

**Open, Dec 7 (A5) — each built as recommended, so another answer is a small change in one place:**

**Q15. What does Mirror do?** *(1 built in A5c part 2.)*
1. *(recommended)* **Flip the selected figure's pose left to right** — the left arm takes the right arm's angles and
   the other way round, the turn and the lean reversed — so a pose built on one side is the same pose facing the
   other way. One Undo. In Move and Rotate it also mirrors where the figure stands and which way it faces (across the
   middle of the shot).
2. **Copy one side to the other** (left onto right) — for symmetric poses; the side you last touched is copied.
3. **Mirror the whole object as a reflection** (a left hand becomes a right hand) — what a 2D flip does.

**Q16. How do you move a joint without the sliders?** (Pose mode) *(1 built in A5c part 2.)*
1. *(recommended)* **Drag its dot (the limb follows, as now), and tap a dot to get rings round that joint**: drag a ring
   to bend, lean or twist it on its own — the twist a dot cannot give.
2. **Drag its dot only** (no rings): twisting comes from presets.
3. **A long press on a dot opens a small wheel** with the joint's three angles.

**Q17. Where does the session start?** You asked for it on the Move tool.
1. *(recommended)* **Move on a 3D layer selects its last-used object at once**; tap another to switch. The Select tool
   then does nothing special on a 3D layer.
2. **Move on a 3D layer waits for a tap** on an object, as Select does today.
*(1 built in A5c part 1.)*

**Q18. What does Move do on an empty 3D layer?** (A new "3D Layer" has no object until Add → Figure.)
1. *(recommended, built)* **Nothing** — the Move icon does not light; Add → Figure is the way in, and the new figure
   is the one Move then selects.
2. **A notice** saying to add a figure from the Add menu.

**Q14. Does the dolly zoom (and ∞, and the cardinal views) change the shot, or only the view you look through?**
1. *(recommended, built)* **Only the view you look through**, like orbiting (your Q3 answer): Camera to View keeps it.
   Nothing you try changes the picture until you say so.
2. **The shot, when you are looking through it** (Camera View greyed out): one Undo each; looking around, the view.

 Q3 (1) Done shows the shot as it was; Camera to View keeps a new angle. Q4 (1)
two-finger drag pans and pinch moves the 3D view. Q5 (1) a drag from a joint dot poses, elsewhere orbits. Q6 (1) pins.
Q7 (1) full fingers posed by preset plus a curl slider each. Q8 (1) four ready-made bodies. Q9 (1) keyframes per joint,
like a Move. Q10 (1) one 3D layer holds several figures. Q11 (1) **Convert to Drawings** (AGENTS "Words"; was
"Rasterize"). Q12 (1) a new hand in the 3D layer, the photo not kept. Q13 (1) pictures redrawn on open. **Q1 and Q2 (owner,
Dec 6): *"just look at how clip studio paint does the 3d look."*** Clip Studio's drawing figure is a smooth one-piece light-grey body,
drawn with soft light-source shading. Its per-object Rendering settings offer Toon shading and an "Add outline" toggle
with a width. Read that way:
- **Q1 is (2), the smooth body.**
- **Q2's default is Shaded** (soft shading from the sun).
- Toon and outline are per-figure switches on the bar, beside Line only and Silhouette.

Our own figure and meshes are built in that genre; nothing of Clip Studio's is copied. A smooth-body Shaded render
goes to the owner to confirm the reading.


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
1. *(recommended)* **One 3D layer holds several figures** (and, later, imported models) sharing one camera, so one can stand in front of the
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

**Q13. After you finish with a figure, the app keeps a picture of it for each pose and closes the 3D engine. When
you close and reopen the project, should those pictures still be there?**
1. *(recommended)* **No — the app redraws them in the background when the scene opens**, starting with the frame
   you are on (a fraction of a second for a still figure). The project file stays small. An animated figure's
   other frames show as "not ready yet" on the timeline's bar for a few seconds, as other frames do after a reopen.
2. **Yes — keep them in the project**: it opens with every pose ready and the engine never wakes, but each
   distinct pose adds a few megabytes (an animated figure on twos for ten seconds adds about half a gigabyte).
3. **Keep them only for still figures** (one picture each), and redraw animated ones.
