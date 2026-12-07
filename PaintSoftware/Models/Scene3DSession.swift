import CoreGraphics
import Foundation

// MARK: - The free view's gestures

/// **How fingers move the free view** (FIGURE_3D.md §5.4, Q4): one finger orbits as a turntable, two fingers pan,
/// pinch dollies. Pure numbers on an `Engine3D.Camera`, so a logic test reaches every rule. The shot camera is the
/// document's and never moves here; only Camera to View copies a free view into it.
enum Scene3DFreeView {
    /// Degrees of turn per screen point a finger travels.
    static let degreesPerPoint: Float = 0.4
    /// The tilt stops short of straight up and down, so the view never flips (§5.4).
    static let pitchLimit: Float = 85
    /// How near and how far a pinch may take the view, as multiples of the shot's distance.
    static let dollyRange: ClosedRange<Float> = 0.1 ... 20

    /// Turntable: left–right turns about the world's up, up–down tilts. `screen` is the finger's travel in screen
    /// points, y down; dragging right swings the figure's front to the right, dragging down tilts it toward you.
    static func orbited(_ view: Engine3D.Camera, by screen: CGVector) -> Engine3D.Camera {
        var c = view
        c.yaw -= Float(screen.dx) * degreesPerPoint
        c.pitch = min(pitchLimit, max(-pitchLimit, c.pitch + Float(screen.dy) * degreesPerPoint))
        return c
    }

    /// World units one canvas point covers at the pivot: the frame's height at the pivot over the canvas's.
    static func worldPerCanvasPoint(_ view: Engine3D.Camera, canvasHeight: Float) -> Float {
        2 * view.halfHeightPerDistance * view.distance / max(canvasHeight, 1)
    }

    /// Two fingers moved `canvas` points (y down): the pivot slides so the figure follows the fingers.
    static func panned(_ view: Engine3D.Camera, by canvas: CGVector, canvasHeight: Float) -> Engine3D.Camera {
        var c = view
        let world = view.worldMatrix
        let right = Engine3D.normalize(world.transformDirection(Engine3D.Vec3(1, 0, 0)))
        let up = Engine3D.normalize(world.transformDirection(Engine3D.Vec3(0, 1, 0)))
        let unit = worldPerCanvasPoint(view, canvasHeight: canvasHeight)
        c.pivot = view.pivot - right * (Float(canvas.dx) * unit) + up * (Float(canvas.dy) * unit)
        return c
    }

    /// A pinch of `scale` (fingers apart > 1) brings the view closer, within `dollyRange` of `shot`'s distance.
    static func dollied(_ view: Engine3D.Camera, scale: CGFloat, shot: Engine3D.Camera) -> Engine3D.Camera {
        var c = view
        let range = (shot.distance * dollyRange.lowerBound) ... (shot.distance * dollyRange.upperBound)
        c.distance = min(range.upperBound, max(range.lowerBound, view.distance / Float(max(scale, 0.01))))
        return c
    }

    /// **The shot's frame as the free view sees it** (§5.4): the shot's view rectangle at its pivot's depth,
    /// projected into `view`, in canvas points — the dashed rectangle drawn while looking around. Nil when a corner
    /// is behind the free view.
    static func shotFrame(_ shot: Engine3D.Camera, in view: Engine3D.Camera,
                          canvas: Engine3D.CanvasSize) -> [CGPoint]? {
        let depth = shot.distance
        let halfH = shot.halfHeightPerDistance * depth, halfW = halfH * canvas.width / max(canvas.height, 1)
        let world = shot.worldMatrix
        var points: [CGPoint] = []
        for (x, y) in [(-halfW, halfH), (halfW, halfH), (halfW, -halfH), (-halfW, -halfH)] {
            guard let p = view.project(world.transformPoint(Engine3D.Vec3(x, y, -depth)), canvas: canvas) else {
                return nil
            }
            points.append(CGPoint(x: CGFloat(p.point.x), y: CGFloat(p.point.y)))
        }
        return points
    }
}

// MARK: - The editor state

/// **What is selected in 3D, and where the fingers look from** — FIGURE_3D.md §2 ruling 12's editor state: never
/// saved, never keyed, recorded by the `selection` event. Nil on `CanvasManager.scene3DEditor` while no session is
/// live, so "is the engine live" is whether this exists.
struct Scene3DEditor: Equatable {
    var layerID: UUID
    var figure: Engine3D.NodeID
    /// The free view (§5.4): the camera the fingers orbit, pan and dolly.
    var freeView: Engine3D.Camera
}

/// **What the dock and the badge read** (published only when it changes, never per frame of an orbit).
struct Scene3DSelection: Equatable {
    var layerID: UUID
    /// The figure's name as the bar shows it ("Figure 1").
    var figureName: String
    /// The free view is not the shot: the canvas shows "Looking around — not the shot" (§5.4).
    var lookingAround: Bool
}

/// **The six ways a session ends** (FIGURE_3D.md §4.1): each settles, leaves the image behind and returns the grant.
enum Scene3DLeave: String, CaseIterable {
    /// The bar's Done, or a tap on empty paper.
    case deselect
    case selectPanelClosed
    case otherLayer
    case drawingTool
    case play
    case background
}

/// **The live picture on the canvas** — the free view at display resolution, over `window` (canvas points), with
/// the shot's frame projected into it while looking around. Shown by the 3D layer's host in place of its picture.
struct Scene3DLivePicture {
    let layerID: UUID
    let image: CGImage
    let window: CGRect
    let shotFrame: [CGPoint]?
}

// MARK: - The live engine

/// **The engine while Live** (FIGURE_3D.md §4.1): the meshes built from content and the GPU renderer, made once on
/// entry and kept for the session. Touched only inside the session's lane, whose jobs run one at a time, so it
/// needs no lock; main never calls it.
nonisolated final class Scene3DLiveEngine: @unchecked Sendable {
    private var meshes: [Engine3D.MeshID: Engine3D.Mesh] = [:]
    private var renderer: Engine3D.MetalRenderer??

    /// The bytes a session holds for its life (§4.2): two display-size pictures and the meshes and pipelines
    /// (≈ 8 MiB, INFERRED from E4's figures). Scales with the screen, never the canvas.
    static func sessionBytes(displayPixels: Int) -> Int { 2 * displayPixels * 4 + (8 << 20) }

    /// The scene drawn from `camera`, its meshes built the first time a figure's body is met.
    func drawn(_ scene: Scene3DLayer, camera: Engine3D.Camera, frame: Int,
               canvas: Engine3D.CanvasSize) throws -> Engine3D.RenderScene {
        var viewed = scene
        viewed.camera = camera
        for figure in scene.figures where meshes[figure.meshID] == nil {
            meshes[figure.meshID] = Mannequin.mesh(figure.body, Scene3DFigure.look)
        }
        let posed = try viewed.scene.posed(atFrame: Double(frame), channels: Engine3D.ChannelValues())
        return try Engine3D.RenderScene(posed: posed, canvas: canvas, meshes: meshes)
    }

    /// The figure under a canvas point, seen from `camera` (§5.3's ray-cast), or nil on empty paper.
    func pick(_ scene: Scene3DLayer, camera: Engine3D.Camera, frame: Int, canvas: Engine3D.CanvasSize,
              at point: CGPoint) throws -> Engine3D.NodeID? {
        let drawn = try drawn(scene, camera: camera, frame: frame, canvas: canvas)
        let ray = camera.ray(through: Engine3D.Vec2(Float(point.x), Float(point.y)), canvas: canvas)
        return Engine3D.Pick.object(ray, in: drawn)?.node
    }

    /// One live picture: `window` of the canvas at `pixelsPerPoint`, tile by tile, each tile a checkpoint.
    func render(_ scene: Scene3DLayer, camera: Engine3D.Camera, frame: Int, canvas: Engine3D.CanvasSize,
                window: Engine3D.CanvasWindow, pixelsPerPoint: Float, budget: MemoryBudget,
                checkpoint: () throws -> Void) throws -> Engine3D.RGBA8Image {
        try checkpoint()
        let drawn = try drawn(scene, camera: camera, frame: frame, canvas: canvas)
        try checkpoint()
        if renderer == nil { renderer = .some(Engine3D.MetalRenderer()) }
        if let metal = renderer ?? nil {
            return try metal.render(drawn, window: window, pixelsPerPoint: pixelsPerPoint, budget: budget,
                                    as: .answer, checkpoint: checkpoint)
        }
        return try Engine3D.CPURenderer(sampling: .four).render(drawn, window: window, pixelsPerPoint: pixelsPerPoint,
                                                                cancel: { (try? checkpoint()) == nil })
    }
}

// MARK: - The session

/// **The live engine while a figure is selected** (FIGURE_3D.md §3.5, §4.1): the editor state, the engine, the
/// session's one memory grant and its latest-wins lane. **At most one in the app**, owned by `CanvasManager`
/// (`scene3DSession`), made only by a Select tap on a figure and ended only by one of `Scene3DLeave`'s six
/// triggers, which return the grant. Read and written on the main thread only, as `CanvasManager` is.
final class Scene3DSession {
    let layerID: UUID
    var editor: Scene3DEditor
    let engine: Scene3DLiveEngine
    /// Admitted as R1 on entry, returned on leaving (§4.2).
    let grant: MemoryBudget.Grant
    /// The live renders: one at a time, the newest request wins (SCHEDULER rule 4).
    let lane: LatestWins
    /// The free view when the gesture in hand began or was rebased, and the pinch scale then.
    var gestureBase: (view: Engine3D.Camera, scale: CGFloat)?

    init(editor: Scene3DEditor, engine: Scene3DLiveEngine, grant: MemoryBudget.Grant) {
        self.layerID = editor.layerID
        self.editor = editor
        self.engine = engine
        self.grant = grant
        lane = MainActor.assumeIsolated {
            LatestWins(scheduler: .shared, key: JobKey("scene3D view", UUID()), name: "3D view")
        }
    }
}

/// What the 3D view's taps came to, for the `s3tap:` label field (`CanvasManager.scene3DTapTrail`).
struct Scene3DTapTrail: Equatable {
    var taps = 0
    var last = "none"
}
