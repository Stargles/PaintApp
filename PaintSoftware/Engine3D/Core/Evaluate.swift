import Foundation

nonisolated extension Engine3D {
    /// A scene at one frame (§3.3): every channel resolved, every joint angle clamped to its box, every
    /// node's world transform and every skeleton's joint transforms computed. Pure; the live lane, the
    /// one-shot render, the picture's identity and picking all start from it.
    struct PosedScene: Sendable {
        /// The resolved numbers.
        let scene: Scene
        /// Each node's transform in world space, aligned with `scene.nodes`.
        let world: [Mat4]
        /// For a node with a skeleton, each joint's transform in that node's space; nil otherwise.
        let jointModel: [[Mat4]?]

        var camera: Camera { scene[scene.camera]!.camera! }

        /// A joint's transform in world space.
        func jointWorld(node: Int, joint: Int) -> Mat4 { world[node] * jointModel[node]![joint] }

        /// What `Skin.deform` needs for meshes skinned to `node`'s skeleton: each joint's world transform
        /// times its inverse bind transform.
        func skinMatrices(node: Int) -> [Mat4] {
            let inverseBind = scene.nodes[node].skeleton!.skeleton.inverseBind
            return jointModel[node]!.indices.map { jointWorld(node: node, joint: $0) * inverseBind[$0] }
        }
    }
}

nonisolated extension Engine3D.Scene {
    /// The scene at `frame`: each channel is the source's value, or the stored one where the source has
    /// none; joint angles are clamped to their limits (§2 ruling 10). Throws on a scene `validate`
    /// refuses or a value that is not finite.
    func posed(atFrame frame: Double, channels source: some Engine3D.ChannelSource) throws -> Engine3D.PosedScene {
        try validate()
        var resolved = self
        for i in resolved.nodes.indices {
            for slot in resolved.nodes[i].channelSlots {
                let value = source.value(of: slot.id, atFrame: frame) ?? slot.read(resolved.nodes[i])
                guard value.isFinite else { throw Engine3D.EngineError.notFinite }
                slot.write(&resolved.nodes[i], value)
            }
            if var instance = resolved.nodes[i].skeleton {
                instance.pose = instance.skeleton.clamped(instance.pose)
                resolved.nodes[i].skeleton = instance
            }
        }

        var world = [Engine3D.Mat4](), jointModel = [[Engine3D.Mat4]?]()
        var position = [Engine3D.NodeID: Int]()
        for (i, node) in resolved.nodes.enumerated() {
            position[node.id] = i
            let local = node.placement.matrix
            world.append(node.parent.map { world[position[$0]!] * local } ?? local)
            jointModel.append(node.skeleton.map { $0.skeleton.forwardKinematics($0.pose) })
        }
        return Engine3D.PosedScene(scene: resolved, world: world, jointModel: jointModel)
    }
}
