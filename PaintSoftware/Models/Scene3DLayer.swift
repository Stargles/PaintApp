import Foundation

/// **A 3D layer's saved numbers** — `Layer.scene3D`, FIGURE_3D.md §3.2 and §2 ruling 6: the shot camera, the sun,
/// the ambient light and the figures, each figure a body preset, a placement, a pose (one number per joint
/// component) and its drawing switches. **Never a mesh**: triangles are a pure function of these numbers and
/// `Mannequin.geometryVersion`, built only while a render job runs (`Scene3DRenderJob`).
///
/// All value types, so the recorder reflects it with no edit there (§2 ruling 12) and undo snapshots copy it whole.
nonisolated struct Scene3DLayer: Hashable, Codable, Sendable {
    /// The shot camera: what the layer draws (§5.4). The free view is editor state and is not here.
    var camera: Engine3D.Camera
    var sun: Engine3D.Light.Sun
    var ambient: Engine3D.Light.Ambient
    var figures: [Scene3DFigure]
    /// **The animation** (FIGURE_3D.md §6): one curve per animated channel, keyed by `Engine3D.ChannelID.rawValue`
    /// (`fig1.elbowL.bend`, `cam.lens`), in absolute document frames, as a container pose's are. A third track
    /// dictionary beside `effectTracks` and `channelTracks`, on purpose: the channels depend on the scene's objects
    /// and skeletons, so they are not a fixed table. Read for the engine through `Scene3DTracks`, the app's
    /// `ChannelSource`; the picture is of `resolved(atFrame:)`, never of these curves.
    var tracks: [String: AnimationCurve] = [:]
    /// The pre-edit values §2.27's fourth arm holds for the next Add Keys (`KeyframeControl.Write
    /// .storedValueHoldingBaseline`), by channel id. Authoring state: it reaches no pixel.
    var baselines: [String: Double] = [:]

    /// The node names the scene is built under. A figure's own id is its node's (`fig1`, `fig2` …).
    static let cameraNode = Mannequin.cameraNode
    static let sunNode = Engine3D.NodeID("sun")
    static let ambientNode = Engine3D.NodeID("amb")

    /// **What `addScene3DLayer`'s default makes** (§5.7): one adult figure standing in the middle in the default pose,
    /// the shot framing it head to toe on `canvas` (`Mannequin.shot`), lit by its sun and ambient.
    static func standingFigure(canvas: Engine3D.CanvasSize) -> Scene3DLayer {
        let figure = Scene3DFigure(id: Engine3D.NodeID("fig1"))
        let shot = Mannequin.shot([(figure.id, figure.mannequin)], canvas: canvas)
        var sun = Engine3D.Light.Sun(), ambient = Engine3D.Light.Ambient()
        for node in shot.scene.nodes {
            switch node.light {
            case .sun(let s)?: sun = s
            case .ambient(let a)?: ambient = a
            case nil: break
            }
        }
        return Scene3DLayer(camera: shot.scene[shot.scene.camera]!.camera!, sun: sun, ambient: ambient,
                            figures: [figure])
    }

    /// **What "3D Layer" makes** (§2 ruling 27: *"a 3D layer in the add layer type"*): the standing figure's shot and
    /// light with no object yet. It draws nothing; Add → Figure puts the first one where the shot looks.
    static func empty(canvas: Engine3D.CanvasSize) -> Scene3DLayer {
        var scene = standingFigure(canvas: canvas)
        scene.figures = []
        return scene
    }

    /// The gap between two figures added side by side (ruling 27), in metres: about one figure's span with its arms
    /// down, so a second one stands beside the first rather than inside it.
    static let figureSpacing: Float = 0.8

    /// **This scene with one more figure** (ruling 27, Add → Figure while the layer is active): `fig<n>` one past the
    /// highest number in use, standing in the default pose at the origin when it is the first, else beside the
    /// rightmost (+X) at its height and depth. The shot is not moved. Nil when no free id exists (never in practice).
    func addingFigure() -> (scene: Scene3DLayer, id: Engine3D.NodeID) {
        let used = figures.compactMap { Int($0.id.rawValue.dropFirst(3)) }
        let id = Engine3D.NodeID("fig\((used.max() ?? 0) + 1)")
        var figure = Scene3DFigure(id: id)
        if let rightmost = figures.max(by: { $0.placement.position.x < $1.placement.position.x }) {
            figure.placement.position = rightmost.placement.position + Engine3D.Vec3(Self.figureSpacing, 0, 0)
        }
        var scene = self
        scene.figures.append(figure)
        return (scene, id)
    }

    /// The engine scene these numbers describe: the camera, the sun, the ambient light, then each figure.
    var scene: Engine3D.Scene {
        var nodes = [Engine3D.Node(id: Self.cameraNode, camera: camera),
                     Engine3D.Node(id: Self.sunNode, light: .sun(sun)),
                     Engine3D.Node(id: Self.ambientNode, light: .ambient(ambient))]
        nodes += figures.map { $0.node }
        return Engine3D.Scene(nodes: nodes, camera: Self.cameraNode)
    }

    /// The meshes the scene names, built from content — the job's work, never stored.
    func meshes() -> [Engine3D.MeshID: Engine3D.Mesh] {
        var meshes = [Engine3D.MeshID: Engine3D.Mesh]()
        for figure in figures where meshes[figure.meshID] == nil {
            meshes[figure.meshID] = Mannequin.mesh(figure.body, Scene3DFigure.look)
        }
        return meshes
    }
}

/// One figure in a 3D layer: the numbers that make it (§2 ruling 6).
nonisolated struct Scene3DFigure: Hashable, Codable, Sendable {
    var id: Engine3D.NodeID
    var body: Mannequin.Body = .man
    var placement: Engine3D.Placement = .identity
    /// Joint name → its three angles; a joint not named is at rest (0, 0, 0). The pose preset's numbers, not the
    /// preset's name, so a later pose edit (A3) is a write to the same field.
    var pose: [String: Engine3D.JointAngles] = Scene3DFigure.defaultPose
    /// **The owner's drawing switches** (§13 Q1/Q2: *"look at how clip studio paint does the 3d look"*): soft
    /// shading by default; toon tones and an outline, with its width in canvas pixels, are per-figure switches.
    var toon: Bool = false
    var outline: Bool = false
    var outlineWidth: Float = 2.5

    /// Q1's answer: the smooth one-piece-looking body. The only look a 3D layer draws, so it is not stored.
    static let look = Mannequin.Look.smooth

    /// Standing, both hands relaxed (§5.7: a new figure stands in the default pose).
    static let defaultPose: [String: Engine3D.JointAngles] = {
        let figure = Mannequin.Figure(body: .man, look: look, pose: .stand, hands: .relaxed)
        let skeleton = Mannequin.skeleton(.man)
        var named = [String: Engine3D.JointAngles]()
        for (joint, angles) in zip(skeleton.joints, figure.angles(for: skeleton)) where angles != .zero {
            named[joint.name] = angles
        }
        return named
    }()

    init(id: Engine3D.NodeID, body: Mannequin.Body = .man, placement: Engine3D.Placement = .identity) {
        self.id = id
        self.body = body
        self.placement = placement
    }

    var meshID: Engine3D.MeshID { Mannequin.meshID(body, Self.look) }

    /// The material every part is drawn in, from the switches: Shaded unless toon, an outline only when on.
    var material: Engine3D.Material {
        var material = (toon ? Mannequin.Style.twoTone : Mannequin.Style.shaded).material(lineWidth: 0)
        material.line = Mannequin.Style.twoTone.material(lineWidth: 0).line
        material.lineWidthPixels = outline ? outlineWidth : 0
        return material
    }

    /// The figure's node: its skeleton posed by `pose`, its one mesh skinned to it in `material`.
    var node: Engine3D.Node {
        let skeleton = Mannequin.skeleton(body)
        return Engine3D.Node(id: id, placement: placement,
                             meshes: [Engine3D.MeshInstance(mesh: meshID, material: material, skin: id)],
                             skeleton: Engine3D.SkeletonInstance(skeleton: skeleton,
                                                                 pose: skeleton.joints.map { pose[$0.name] ?? .zero }))
    }

    /// The content builder's description of this figure, for `Mannequin.shot`'s framing.
    var mannequin: Mannequin.Figure {
        Mannequin.Figure(body: body, look: Self.look, style: toon ? .twoTone : .shaded, pose: .stand,
                         hands: .relaxed, placement: placement, lineWidth: outline ? outlineWidth : 0)
    }
}

/// Saved by its raw name, as every enum in the manifest is.
extension Mannequin.Body: Codable {}
