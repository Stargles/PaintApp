import Foundation

nonisolated extension Engine3D {
    /// The stable name of one animatable number (§3.3): `<node>.root.<placement>` for a node's
    /// placement (`fig1.root.x`), `<node>.<joint>.<axis>` for a joint angle (`fig1.elbowR.bend`), and
    /// `<node>.<number>` for a camera's or light's own numbers (`cam.lens`, `sun.elevation`).
    struct ChannelID: Hashable, Codable, Sendable, CustomStringConvertible {
        var rawValue: String

        init(_ rawValue: String) { self.rawValue = rawValue }

        var description: String { rawValue }

        /// The middle component of a placement channel, so no joint may take this name.
        static let placementComponent = "root"

        /// A node id or joint name is one component of a channel: non-empty, with no `.`.
        static func isValidComponent(_ s: String) -> Bool { !s.isEmpty && !s.contains(".") }

        static func placement(_ node: NodeID, _ number: PlacementNumber) -> ChannelID {
            ChannelID("\(node.rawValue).\(placementComponent).\(number.rawValue)")
        }

        static func joint(_ node: NodeID, _ joint: String, _ axis: JointAxis) -> ChannelID {
            ChannelID("\(node.rawValue).\(joint).\(axis.rawValue)")
        }

        static func camera(_ node: NodeID, _ number: CameraNumber) -> ChannelID {
            ChannelID("\(node.rawValue).\(number.rawValue)")
        }

        static func light(_ node: NodeID, _ number: LightNumber) -> ChannelID {
            ChannelID("\(node.rawValue).\(number.rawValue)")
        }
    }

    enum PlacementNumber: String, CaseIterable, Sendable { case x, y, z, yaw, pitch, roll, scale }
    enum JointAxis: String, CaseIterable, Sendable { case bend, side, twist }
    enum CameraNumber: String, CaseIterable, Sendable { case pivotX, pivotY, pivotZ, yaw, pitch, roll, distance, lens }
    enum LightNumber: String, CaseIterable, Sendable { case azimuth, elevation, strength }

    /// Where animation comes from (§3.3). The engine asks *"what is this channel at frame f?"*; nil means
    /// the scene's stored value. The app answers from its own curves, a port from its own, so the engine
    /// never sees a curve type.
    protocol ChannelSource {
        func value(of channel: ChannelID, atFrame frame: Double) -> Float?
    }

    /// Fixed values for some channels at every frame; nil for the rest.
    struct ChannelValues: ChannelSource, Sendable {
        var values: [ChannelID: Float]

        init(_ values: [ChannelID: Float] = [:]) { self.values = values }

        func value(of channel: ChannelID, atFrame frame: Double) -> Float? { values[channel] }
    }

    /// One channel's place in a node: how to read its stored value and how to write a resolved one.
    /// The single table both `Scene.channels` and the evaluator walk, so the list and the evaluation
    /// cannot drift apart.
    struct ChannelSlot {
        let id: ChannelID
        let read: (Node) -> Float
        let write: (inout Node, Float) -> Void

        init(_ id: ChannelID, _ keyPath: WritableKeyPath<Node, Float>) {
            self.id = id
            read = { $0[keyPath: keyPath] }
            write = { $0[keyPath: keyPath] = $1 }
        }

        init(_ id: ChannelID, read: @escaping (Node) -> Float, write: @escaping (inout Node, Float) -> Void) {
            self.id = id
            self.read = read
            self.write = write
        }
    }
}

nonisolated extension Engine3D.Node {
    typealias ChannelID = Engine3D.ChannelID
    typealias ChannelSlot = Engine3D.ChannelSlot

    /// Every animatable number this node carries. A camera's or light's node has no placement channels
    /// (it is a bare root); a joint offers only the axes its limits leave free.
    var channelSlots: [ChannelSlot] {
        if camera != nil { return cameraSlots }
        if let light { return lightSlots(light) }
        var slots: [ChannelSlot] = [
            ChannelSlot(.placement(id, .x), \.placement.position.x),
            ChannelSlot(.placement(id, .y), \.placement.position.y),
            ChannelSlot(.placement(id, .z), \.placement.position.z),
            ChannelSlot(.placement(id, .yaw), \.placement.yaw),
            ChannelSlot(.placement(id, .pitch), \.placement.pitch),
            ChannelSlot(.placement(id, .roll), \.placement.roll),
            ChannelSlot(.placement(id, .scale), \.placement.scale),
        ]
        if let instance = skeleton {
            for (i, joint) in instance.skeleton.joints.enumerated() {
                if !joint.limits.bend.isFixed { slots.append(ChannelSlot(.joint(id, joint.name, .bend), \.skeleton!.pose[i].bend)) }
                if !joint.limits.side.isFixed { slots.append(ChannelSlot(.joint(id, joint.name, .side), \.skeleton!.pose[i].side)) }
                if !joint.limits.twist.isFixed { slots.append(ChannelSlot(.joint(id, joint.name, .twist), \.skeleton!.pose[i].twist)) }
            }
        }
        return slots
    }

    private var cameraSlots: [ChannelSlot] {
        [ChannelSlot(.camera(id, .pivotX), \.camera!.pivot.x),
         ChannelSlot(.camera(id, .pivotY), \.camera!.pivot.y),
         ChannelSlot(.camera(id, .pivotZ), \.camera!.pivot.z),
         ChannelSlot(.camera(id, .yaw), \.camera!.yaw),
         ChannelSlot(.camera(id, .pitch), \.camera!.pitch),
         ChannelSlot(.camera(id, .roll), \.camera!.roll),
         ChannelSlot(.camera(id, .distance), \.camera!.distance),
         ChannelSlot(.camera(id, .lens), \.camera!.lens)]
    }

    private func lightSlots(_ light: Engine3D.Light) -> [ChannelSlot] {
        switch light {
        case .ambient:
            return [ChannelSlot(.light(id, .strength), read: { node in
                guard case .ambient(let a) = node.light else { return 0 }
                return a.strength
            }, write: { node, value in
                guard case .ambient(var a) = node.light else { return }
                a.strength = value
                node.light = .ambient(a)
            })]
        case .sun:
            let sun = { (number: Engine3D.LightNumber, path: WritableKeyPath<Engine3D.Light.Sun, Float>) in
                ChannelSlot(.light(id, number), read: { node in
                    guard case .sun(let s) = node.light else { return 0 }
                    return s[keyPath: path]
                }, write: { node, value in
                    guard case .sun(var s) = node.light else { return }
                    s[keyPath: path] = value
                    node.light = .sun(s)
                })
            }
            return [sun(.azimuth, \.azimuth), sun(.elevation, \.elevation), sun(.strength, \.strength)]
        }
    }
}

nonisolated extension Engine3D.Scene {
    /// Every animatable number in the scene, in node order: what the graph editor lists (§6).
    var channels: [Engine3D.ChannelID] { nodes.flatMap { $0.channelSlots.map(\.id) } }
}
