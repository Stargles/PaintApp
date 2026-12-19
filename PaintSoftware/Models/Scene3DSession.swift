import CoreGraphics
import Foundation

// MARK: - The free view's gestures

/// **How fingers move the free view** (FIGURE_3D.md §5.4, Q4; owner Dec 7): one finger orbits as CAD programs do,
/// two fingers pan, pinch dollies and turn rolls. Pure numbers on an `Engine3D.Camera`, so a logic test reaches every
/// rule. The shot camera is the document's and never moves here; only Camera to View copies a free view into it.
enum Scene3DFreeView {
    /// Degrees of turn per screen point a finger travels.
    static let degreesPerPoint: Float = 0.4
    /// How near and how far a pinch may take the view, as multiples of the shot's distance.
    static let dollyRange: ClosedRange<Float> = 0.1 ... 20

    /// **The CAD orbit** (owner, Dec 7: *"viewport-based rotation"*, not a gimbal about the world's up): the view
    /// turns about the pivot on the **screen's** axes — a left–right drag about the screen's up, an up–down drag
    /// about the screen's right — so the figure turns the way the finger pushes it from any angle, over the top
    /// included (no tilt stop: nothing flips, the numbers are read nearest the last, `Camera.oriented`). `screen`
    /// is the finger's travel in screen points, y down; dragging right swings the figure's front to the right,
    /// dragging down tilts it toward you.
    static func orbited(_ view: Engine3D.Camera, by screen: CGVector) -> Engine3D.Camera {
        let turned = view.orientation
            * Engine3D.Quat(axis: Engine3D.Vec3(0, 1, 0), degrees: -Float(screen.dx) * degreesPerPoint)
            * Engine3D.Quat(axis: Engine3D.Vec3(1, 0, 0), degrees: -Float(screen.dy) * degreesPerPoint)
        return view.oriented(turned)
    }

    /// **Two fingers** (Q4; owner Dec 7: *"two fingers also roll the camera, as they rotate the canvas"*), measured
    /// from `base`, the view when the pair began or was rebased: the pair turned `turn` radians (clockwise on the
    /// screen positive, as `CanvasTouchCore` reports it) about `centroid` (canvas points, where the pair was then),
    /// moved `pan` canvas points and spread `scale`. The picture turns with the fingers about the point between
    /// them, as the canvas does under Move Canvas: the view rolls about its line of sight, then slides so what was
    /// under the fingers stays under them; then the pinch dollies.
    static func navigated(_ base: Engine3D.Camera, pan: CGVector, scale: CGFloat, turn: CGFloat, around centroid: CGPoint,
                          canvas: Engine3D.CanvasSize, shot: Engine3D.Camera) -> Engine3D.Camera {
        var rolled = base
        rolled.roll = base.roll + Float(turn) * 180 / .pi
        // The canvas point under the fingers, turned with the picture about the frame's centre (the pivot's point).
        let centre = CGPoint(x: CGFloat(canvas.width) / 2, y: CGFloat(canvas.height) / 2)
        let (dx, dy) = (centroid.x - centre.x, centroid.y - centre.y)
        let carried = CGPoint(x: centre.x + dx * cos(turn) - dy * sin(turn), y: centre.y + dx * sin(turn) + dy * cos(turn))
        let slide = CGVector(dx: centroid.x + pan.dx - carried.x, dy: centroid.y + pan.dy - carried.y)
        return dollied(panned(rolled, by: slide, canvasHeight: canvas.height), scale: scale, shot: shot)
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

    // MARK: The left rail (owner, Dec 7: a dolly-zoom control, infinite focal length, the six cardinal views)

    /// The lenses the dolly-zoom control reaches, 35 mm-equivalent (§5.4).
    static let lensRange: ClosedRange<Float> = 14 ... 200
    /// Screen points of travel that change the lens by a factor of e: the whole range in about 265 pt.
    static let dollyPointsPerE: Float = 100

    /// **The dolly zoom** (owner, Dec 7: *"hold it and move the finger up/down to change focal length and camera
    /// distance together"*): the finger `dy` screen points down from where it went down (negative is up) on `base`,
    /// the view then. Up lengthens the lens and down widens it, the distance moving with it so the subject keeps its
    /// size (`Camera.withLens`); within `lensRange`.
    static func dollyZoomed(_ base: Engine3D.Camera, by dy: CGFloat) -> Engine3D.Camera {
        let lens = base.lens * exp(-Float(dy) / dollyPointsPerE)
        return base.withLens(min(lensRange.upperBound, max(lensRange.lowerBound, lens)))
    }

    /// The six cardinal views (owner, Dec 7: *"as in Blender"*), in the world's axes: the figure stands on +Y and
    /// faces +Z, so Front looks at its face.
    enum Cardinal: String, CaseIterable {
        case front, back, left, right, top, bottom

        /// The camera's yaw and pitch for this view (roll 0).
        var angles: (yaw: Float, pitch: Float) {
            switch self {
            case .front: return (0, 0)
            case .back: return (180, 0)
            case .right: return (90, 0)
            case .left: return (-90, 0)
            case .top: return (0, 90)
            case .bottom: return (0, -90)
            }
        }
    }

    /// `view` turned to look from `side` at its pivot, its distance, lens and projection kept.
    static func looking(_ view: Engine3D.Camera, from side: Cardinal) -> Engine3D.Camera {
        var c = view
        (c.yaw, c.pitch, c.roll) = (side.angles.yaw, side.angles.pitch, 0)
        return c
    }

    /// **Infinite focal length** (owner, Dec 7): `view` orthographic, or back to perspective — the subject's size at
    /// the pivot kept either way (`Camera`'s orthographic height is the perspective one's at the pivot).
    static func togglingOrthographic(_ view: Engine3D.Camera) -> Engine3D.Camera {
        var c = view
        c.projection = view.projection == .orthographic ? .perspective : .orthographic
        return c
    }

    /// **The camera gizmo** (owner, Dec 7: *"a square-based pyramid, as in Blender"*): where the shot's camera is and
    /// which way it looks, seen from `view`, as line segments in canvas points — the eye, the four edges to a base the
    /// shape of the frame (its field of view, a tenth of the way to the pivot), and a triangle on the base's top edge
    /// for the camera's up. An orthographic shot is a box (its sides do not meet). A segment with an end behind the
    /// free view is left out.
    static func cameraGizmo(_ shot: Engine3D.Camera, in view: Engine3D.Camera,
                            canvas: Engine3D.CanvasSize) -> [(CGPoint, CGPoint)] {
        let depth = shot.distance / 10
        let halfH = shot.halfHeightPerDistance * depth, halfW = halfH * canvas.width / max(canvas.height, 1)
        let world = shot.worldMatrix
        let ortho = shot.projection == .orthographic
        let base = [(-halfW, halfH), (halfW, halfH), (halfW, -halfH), (-halfW, -halfH)].map { Engine3D.Vec3($0.0, $0.1, -depth) }
        let near = ortho ? base.map { Engine3D.Vec3($0.x, $0.y, 0) } : Array(repeating: Engine3D.Vec3(0, 0, 0), count: 4)
        var edges: [(Engine3D.Vec3, Engine3D.Vec3)] = []
        for i in 0..<4 {
            edges.append((base[i], base[(i + 1) % 4]))
            edges.append((near[i], base[i]))
            if ortho { edges.append((near[i], near[(i + 1) % 4])) }
        }
        let up = [Engine3D.Vec3(-halfW / 2, halfH * 1.15, -depth), Engine3D.Vec3(halfW / 2, halfH * 1.15, -depth),
                  Engine3D.Vec3(0, halfH * 1.7, -depth)]
        edges += [(up[0], up[1]), (up[1], up[2]), (up[2], up[0])]
        return edges.compactMap { a, b in
            guard let p = view.project(world.transformPoint(a), canvas: canvas),
                  let q = view.project(world.transformPoint(b), canvas: canvas) else { return nil }
            return (CGPoint(x: CGFloat(p.point.x), y: CGFloat(p.point.y)), CGPoint(x: CGFloat(q.point.x), y: CGFloat(q.point.y)))
        }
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
    /// The joint whose dot was tapped (§5.3): Pin and the hand's preset and curls act on it. Nil when none is.
    var joint: String?
    /// The pinned hands and feet (§5.3, Q6): held where they are in the world while a drag moves the rest.
    var pins: Set<Engine3D.RoleChain> = []
    /// The Move tool's mode on the 3D layer (§5.8 item 2): the gizmo, or the dots and a joint's rings.
    var mode: Scene3DMode = .moveRotate
    /// The gizmo's or a joint ring's handle a drag holds (§5.8), nil between drags.
    var handle: Scene3DGizmo.Handle?
}

/// **What the dock and the camera controls read** (published only when it changes, never per frame of an orbit).
struct Scene3DSelection: Equatable {
    var layerID: UUID
    /// The figure's name as the bar shows it ("Figure 1").
    var figureName: String
    /// The free view is not the shot (§5.4): Camera View and Camera to View are live, and the canvas draws the shot's
    /// frame dashed. Greyed out on the shot (owner, Dec 7: the badge that said so is gone).
    var lookingAround: Bool
    /// The tapped joint (§5.3): its name, and the limb a Pin holds; nil when no dot is selected.
    var joint: Scene3DJointInfo? = nil
    /// The tapped joint is a pinned hand or foot.
    var pinned = false
    /// The tapped hand's curl sliders, thumb first (Q7); nil unless a hand's dot is selected.
    var curls: [Float]? = nil
    /// The step the layer's curves are on (1, 2 or 3 — ones, twos, threes, §6), nil while the layer has none.
    var step: Int? = nil
    /// The free view's lens in mm, or nil while it is orthographic (the left rail's caption; owner, Dec 7). Written
    /// at a dolly zoom's lift, never per tick of it (the rail shows its own number while the finger is down).
    var lens: Float? = nil
    /// The Move tool's mode (§5.8 item 2), the bar's segmented control.
    var mode: Scene3DMode = .moveRotate
}

/// **The six ways a session ends** (FIGURE_3D.md §4.1): each settles, leaves the image behind and returns the grant.
enum Scene3DLeave: String, CaseIterable {
    /// The bar's Done (a tap on the canvas never leaves: owner, Dec 7).
    case deselect
    case moveClosed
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
    /// The shot's camera as a pyramid (`Scene3DFreeView.cameraGizmo`) while looking around; empty on the shot.
    let cameraGizmo: [(CGPoint, CGPoint)]
    /// The selected figure's joint dots as this picture draws it (§5.3), in canvas points — in Pose only.
    let dots: [Scene3DJointDot]
    /// The gizmo (Move and Rotate) or the tapped joint's rings (Pose) as this picture draws them (§5.8).
    let handles: Scene3DGizmo.Basis?
}

/// **One answer of the live lane** (§4.5): the picture, and the figure it drew in place of the document's while a
/// dot drag holds it — so the lift writes exactly what the artist last saw.
struct Scene3DLiveAnswer {
    let picture: Scene3DLivePicture
    /// The drag and the move count this answer solved, and the figure it solved to.
    let solved: (drag: UUID, moves: Int, figure: Scene3DFigure)?
}

// MARK: - The live engine

/// **The engine while Live** (FIGURE_3D.md §4.1): the meshes built from content and the GPU renderer, made once on
/// entry and kept for the session. Touched only inside the session's lane, whose jobs run one at a time, so it
/// needs no lock; main never calls it.
nonisolated final class Scene3DLiveEngine: @unchecked Sendable {
    private var meshes: [Engine3D.MeshID: Engine3D.Mesh] = [:]
    private var renderer: Engine3D.MetalRenderer??
    /// The dot drag in hand (§5.3): made from the document's figure when a new drag's first move reaches the lane,
    /// then moved by each later one, so a limb keeps the bend side it went in on.
    private var drag: (id: UUID, solver: Engine3D.Posing.Drag)?

    /// **The scene the live picture draws** — the document's, with the selected figure as `held` has it: a figure
    /// main holds as it stands, or a dot drag solved here (§4.5: main writes the target, the lane solves). Answers
    /// the solved figure for a drag.
    func holding(_ held: Scene3DHeldPose?, figure id: Engine3D.NodeID, in scene: Scene3DLayer,
                 camera: Engine3D.Camera, canvas: Engine3D.CanvasSize,
                 pins: Set<Engine3D.RoleChain>) -> (scene: Scene3DLayer, solved: Scene3DFigure?) {
        guard let held, let index = scene.figures.firstIndex(where: { $0.id == id }) else { return (scene, nil) }
        var scene = scene
        switch held {
        case .figure(let figure):
            scene.figures[index] = figure
            return (scene, nil)
        case .drag(let request):
            let figure = scene.figures[index]
            if drag?.id != request.id {
                drag = figure.skeleton.index(named: request.joint).flatMap { joint in
                    Engine3D.Posing.Drag(figure.skeleton, placement: figure.placement, pose: figure.poseAngles,
                                         joint: joint, pinned: pins)
                }.map { (request.id, $0) }
            }
            guard var solver = drag?.solver else { return (scene, nil) }
            let delta = Self.dragged(solver.grabbed, from: request.start, to: request.now, camera: camera, canvas: canvas)
            let answer = solver.moved(by: delta)
            drag = (request.id, solver)
            let solved = figure.posing(answer.pose, placement: answer.placement)
            scene.figures[index] = solved
            return (scene, solved)
        }
    }

    /// **How far the finger carried a grabbed point** (§5.3): the finger's travel on the plane through `grabbed`
    /// facing the camera — so the point stays under the finger at its own depth. Zero when the plane is edge-on.
    static func dragged(_ grabbed: Engine3D.Vec3, from start: CGPoint, to now: CGPoint, camera: Engine3D.Camera,
                        canvas: Engine3D.CanvasSize) -> Engine3D.Vec3 {
        let facing = Engine3D.normalize(camera.worldMatrix.transformDirection(Engine3D.Vec3(0, 0, -1)))
        func onPlane(_ point: CGPoint) -> Engine3D.Vec3? {
            let ray = camera.ray(through: Engine3D.Vec2(Float(point.x), Float(point.y)), canvas: canvas)
            let along = Engine3D.dot(ray.direction, facing)
            guard abs(along) > 1e-6 else { return nil }
            return ray.at(Engine3D.dot(grabbed - ray.origin, facing) / along)
        }
        guard let a = onPlane(start), let b = onPlane(now) else { return .zero }
        return b - a
    }

    /// The drag in hand is over (its pose is in the document, or thrown away).
    func endDrag() { drag = nil }

    /// **Where each dot of `figure` lands** in `camera`'s view (§5.3), in canvas points; a joint behind the eye has
    /// none.
    func dots(of id: Engine3D.NodeID, in scene: Scene3DLayer, camera: Engine3D.Camera,
              canvas: Engine3D.CanvasSize) -> [Scene3DJointDot] {
        guard let figure = scene.figures.first(where: { $0.id == id }) else { return [] }
        let skeleton = figure.skeleton
        let model = skeleton.forwardKinematics(skeleton.clamped(figure.poseAngles)), world = figure.placement.matrix
        return Engine3D.Posing.dots(skeleton).compactMap { j in
            camera.project(world.transformPoint(model[j].transformPoint(.zero)), canvas: canvas).map {
                Scene3DJointDot(joint: skeleton.joints[j].name, point: CGPoint(x: CGFloat($0.point.x), y: CGFloat($0.point.y)))
            }
        }
    }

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
/// (`scene3DSession`), opened by Move on a populated 3D layer and ended only by one of `Scene3DLeave`'s six
/// triggers, which return the grant. Read and written on the main thread only, as `CanvasManager` is.
final class Scene3DSession {
    let layerID: UUID
    var editor: Scene3DEditor
    let engine: Scene3DLiveEngine
    /// Admitted as R1 on entry, returned on leaving (§4.2).
    let grant: MemoryBudget.Grant
    /// The live renders: one at a time, the newest request wins (SCHEDULER rule 4).
    let lane: LatestWins
    /// The free view when the gesture in hand began or was rebased, and the pinch's scale and turn then.
    var gestureBase: (view: Engine3D.Camera, scale: CGFloat, turn: CGFloat)?
    /// **The pose a gesture holds** (§5.3) — a dot drag or a slider — drawn in place of the document's figure until
    /// its lift writes it, once.
    var held: Scene3DHeldPose?
    /// The lane's last answer for the drag in hand: which move it solved, and the figure it solved to.
    var solved: (drag: UUID, moves: Int, figure: Scene3DFigure)?
    /// The dots of the picture on screen (§5.3), for the touch that lands on one.
    var dots: [Scene3DJointDot] = []
    /// The handles of the picture on screen (§5.8), for the touch that lands on one.
    var handles: Scene3DGizmo.Basis?
    /// The gizmo's or a joint ring's drag in hand (§5.8): what it began from, and the sweep so far.
    var handleDrag: Scene3DHandleDrag?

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
