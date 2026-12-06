import Foundation

nonisolated extension Mannequin {
    /// How the figure is drawn (owner question Q2; §5.5): one shading model applied to every part.
    enum Style: String, CaseIterable, Sendable {
        /// Light grey in two tones from the sun, with a dark outline.
        case twoTone
        /// Outlines only, in light ("non-photo") blue — the sketch-over colour — and no fill.
        case blueLine
        /// A flat silhouette, one colour.
        case silhouette
        /// Soft shading, for reading form.
        case shaded

        /// The material, its outline `lineWidth` canvas pixels wide (a silhouette has none).
        func material(lineWidth: Float) -> Engine3D.Material {
            let srgb = Engine3D.linearRGB
            switch self {
            case .twoTone:
                return Engine3D.Material(shading: .toon, base: srgb(206, 206, 210), shadow: srgb(138, 140, 150),
                                         line: srgb(38, 38, 44), lineWidthPixels: lineWidth, toonBands: 2)
            case .blueLine:
                return Engine3D.Material(shading: .lineOnly, base: srgb(255, 255, 255), line: srgb(108, 186, 226),
                                         lineWidthPixels: lineWidth)
            case .silhouette:
                return Engine3D.Material(shading: .flat, base: srgb(88, 94, 112))
            case .shaded:
                return Engine3D.Material(shading: .shaded, base: srgb(214, 212, 210), lineWidthPixels: 0)
            }
        }
    }

    /// Everything that makes one figure: the numbers a 3D layer will save for it.
    struct Figure: Sendable {
        var body: Body = .man
        var look: Look = .wooden
        var style: Style = .twoTone
        var pose: PosePreset = .stand
        var leftHand = Hand.Shape(.relaxed)
        var rightHand = Hand.Shape(.relaxed)
        var placement = Engine3D.Placement.identity
        var lineWidth: Float = 2.5

        init(body: Body = .man, look: Look = .wooden, style: Style = .twoTone, pose: PosePreset = .stand,
             hands: Hand.Preset = .relaxed, placement: Engine3D.Placement = .identity, lineWidth: Float = 2.5) {
            self.body = body; self.look = look; self.style = style; self.pose = pose
            leftHand = Hand.Shape(hands); rightHand = Hand.Shape(hands)
            self.placement = placement; self.lineWidth = lineWidth
        }

        /// One set of angles per joint of `skeleton`, in its order: the pose preset and both hands.
        func angles(for skeleton: Engine3D.Skeleton) -> [Engine3D.JointAngles] {
            let named = pose.angles.merging(leftHand.angles(.left)) { $1 }.merging(rightHand.angles(.right)) { $1 }
            return skeleton.joints.map { named[$0.name] ?? .zero }
        }

        /// The figure's node: its skeleton posed, its one mesh skinned to it.
        func node(_ id: Engine3D.NodeID) -> Engine3D.Node {
            let skeleton = Mannequin.skeleton(body)
            return Engine3D.Node(id: id, placement: placement,
                                 meshes: [Engine3D.MeshInstance(mesh: Mannequin.meshID(body, look),
                                                                material: style.material(lineWidth: lineWidth), skin: id)],
                                 skeleton: Engine3D.SkeletonInstance(skeleton: skeleton, pose: angles(for: skeleton)))
        }
    }

    static let cameraNode = Engine3D.NodeID("cam")

    /// A shot of `figures` (§5.7: a new figure stands in the middle, framed head to toe): a 50 mm lens
    /// looking a little down at the middle of their meshes, far enough back that every corner of their
    /// bounds lies within `fill` of the frame on `canvas`; a sun from front-right above and a soft ambient.
    /// Returns the scene and the meshes it names.
    static func shot(_ figures: [(id: Engine3D.NodeID, figure: Figure)], canvas: Engine3D.CanvasSize,
                     fill: Float = 0.86) -> (scene: Engine3D.Scene, meshes: [Engine3D.MeshID: Engine3D.Mesh]) {
        var nodes = [Engine3D.Node(id: Engine3D.NodeID("sun"), light: .sun(Engine3D.Light.Sun(azimuth: 35, elevation: 40))),
                     Engine3D.Node(id: Engine3D.NodeID("amb"), light: .ambient(Engine3D.Light.Ambient(strength: 0.35)))]
        var meshes = [Engine3D.MeshID: Engine3D.Mesh]()
        var corners = [Vec3]()
        for (id, figure) in figures {
            nodes.append(figure.node(id))
            let meshID = meshID(figure.body, figure.look)
            if meshes[meshID] == nil { meshes[meshID] = mesh(figure.body, figure.look) }
            let b = meshes[meshID]!.bounds
            for k in 0..<8 {
                let corner = Vec3(k & 1 == 0 ? b.min.x : b.max.x, k & 2 == 0 ? b.min.y : b.max.y, k & 4 == 0 ? b.min.z : b.max.z)
                corners.append(figure.placement.matrix.transformPoint(corner))
            }
        }
        let bounds = Engine3D.Bounds(points: corners)
        var camera = Engine3D.Camera(pivot: (bounds.min + bounds.max) / 2, yaw: 0, pitch: 4,
                                     distance: (bounds.max.y - bounds.min.y) / 2 / fill * 50 / 12, lens: 50)
        // The nearer corners project larger than the pivot's distance says: step back until all fit.
        for _ in 0..<8 {
            let reach = corners.compactMap { camera.project($0, canvas: canvas) }.map { p in
                max(abs(p.point.x / canvas.width * 2 - 1), abs(p.point.y / canvas.height * 2 - 1))
            }.max() ?? fill
            camera.distance *= max(reach / fill, 0.5)
        }
        nodes.insert(Engine3D.Node(id: cameraNode, camera: camera), at: 0)
        return (Engine3D.Scene(nodes: nodes, camera: cameraNode), meshes)
    }
}
