import Foundation

nonisolated extension Engine3D {
    /// A node's stable name. It begins every channel of the node (`fig1.root.x`), so it is non-empty
    /// and carries no `.`.
    struct NodeID: Hashable, Codable, Sendable, CustomStringConvertible {
        var rawValue: String

        init(_ rawValue: String) { self.rawValue = rawValue }

        var description: String { rawValue }
    }

    /// A mesh drawn by a node, with its material. `skin` names the node whose skeleton deforms it (the
    /// mesh is then in that node's space at the bind pose and the drawing node's placement is not
    /// applied); nil draws it rigidly with its own node.
    struct MeshInstance: Equatable, Codable, Sendable {
        var mesh: MeshID
        var material: Material
        var skin: NodeID?

        init(mesh: MeshID, material: Material, skin: NodeID? = nil) {
            self.mesh = mesh
            self.material = material
            self.skin = skin
        }
    }

    /// One node of the scene tree (§3.2): a placement in its parent and any of the components. An
    /// **object** — what the Select tool picks — is a node with meshes, such as a figure (its skeleton
    /// and every part on one node).
    struct Node: Equatable, Codable, Sendable {
        var id: NodeID
        var parent: NodeID?
        var placement: Placement
        var meshes: [MeshInstance]
        var skeleton: SkeletonInstance?
        /// A camera or a light makes its node a root with the identity placement and no other component.
        var camera: Camera?
        var light: Light?

        init(id: NodeID, parent: NodeID? = nil, placement: Placement = .identity, meshes: [MeshInstance] = [],
             skeleton: SkeletonInstance? = nil, camera: Camera? = nil, light: Light? = nil) {
            self.id = id
            self.parent = parent
            self.placement = placement
            self.meshes = meshes
            self.skeleton = skeleton
            self.camera = camera
            self.light = light
        }
    }

    /// A tree of nodes, parents listed before children, with the shot camera named (§3.2). These numbers
    /// are what a 3D layer saves; meshes are named by `MeshID` and built when the engine wakes (§2 ruling 6).
    struct Scene: Equatable, Codable, Sendable {
        var nodes: [Node]
        /// The shot camera's node: what the layer draws.
        var camera: NodeID

        init(nodes: [Node], camera: NodeID) {
            self.nodes = nodes
            self.camera = camera
        }

        func index(of id: NodeID) -> Int? { nodes.firstIndex { $0.id == id } }

        subscript(id: NodeID) -> Node? { index(of: id).map { nodes[$0] } }

        /// Refuses a scene the engine cannot pose: bad or repeated ids, a parent missing or listed after
        /// its child, a camera or light that is not a bare root, a skeleton whose pose does not match it,
        /// a skin naming a node without a skeleton, or a shot camera that is not a camera.
        func validate() throws {
            var seen = Set<NodeID>()
            for node in nodes {
                guard ChannelID.isValidComponent(node.id.rawValue) else { throw EngineError.badID(node.id.rawValue) }
                guard seen.insert(node.id).inserted else { throw EngineError.duplicateNode(node.id.rawValue) }
                if let parent = node.parent, !seen.contains(parent) {
                    throw index(of: parent) == nil ? EngineError.missingNode(parent.rawValue) : EngineError.parentOrder(node.id.rawValue)
                }
                if node.camera != nil || node.light != nil {
                    guard node.camera == nil || node.light == nil, node.meshes.isEmpty, node.skeleton == nil else {
                        throw EngineError.componentConflict(node.id.rawValue)
                    }
                    guard node.parent == nil, node.placement == .identity else {
                        throw EngineError.lightOrCameraPlacement(node.id.rawValue)
                    }
                }
                if let instance = node.skeleton {
                    try instance.skeleton.validate()
                    guard instance.pose.count == instance.skeleton.joints.count else {
                        throw EngineError.poseCount(node.id.rawValue)
                    }
                }
            }
            for node in nodes {
                for skin in node.meshes.compactMap(\.skin) where self[skin]?.skeleton == nil {
                    throw EngineError.skinWithoutSkeleton("\(node.id) → \(skin)")
                }
            }
            guard self[camera]?.camera != nil else { throw EngineError.missingNode(camera.rawValue) }
        }
    }
}
