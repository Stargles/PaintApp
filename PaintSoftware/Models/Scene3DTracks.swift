import Foundation

/// **The app's `ChannelSource`** — FIGURE_3D.md §3.3: the engine asks *"what is this channel at frame f?"* and the app
/// answers from its own `AnimationCurve`s, so the engine never sees a curve type and the graph editor works unchanged.
/// A channel with no curve (or an empty one) answers nil: the scene's stored value.
nonisolated struct Scene3DTracks: Engine3D.ChannelSource, Sendable {
    let tracks: [String: AnimationCurve]

    func value(of channel: Engine3D.ChannelID, atFrame frame: Double) -> Float? {
        guard let curve = tracks[channel.rawValue], !curve.isEmpty else { return nil }
        return Float(curve.evaluate(at: frame))
    }
}

nonisolated extension Scene3DLayer {

    // MARK: - The scene at a frame

    /// **What the layer draws at `frame`** — every animated channel's curve evaluated through `Scene3DTracks` and
    /// written into the stored numbers, the curves and held baselines dropped. Cheap (one curve evaluation per
    /// animated channel, no skeleton, no forward kinematics), so the main thread may mint a picture's identity from
    /// it (`Scene3DRenderJob.Request.Numbers`) without posing the figure. Two frames that resolve to equal numbers
    /// are one picture: a hold, a pose on twos (§4.4). Clamping to the joints' boxes stays the evaluator's (§2
    /// ruling 10) — and an in-between needs none, since keys inside a box and `.autoClamped` tangents keep it there.
    func resolved(atFrame frame: Int) -> Scene3DLayer {
        var shown = self
        shown.tracks = [:]
        shown.baselines = [:]
        guard !tracks.isEmpty else { return shown }
        let source = Scene3DTracks(tracks: tracks)
        for id in tracks.keys {
            let channel = Engine3D.ChannelID(id)
            if let value = source.value(of: channel, atFrame: Double(frame)) { shown.setValue(value, of: channel) }
        }
        return shown
    }

    // MARK: - One channel's number

    /// The stored number `channel` names (§3.3's `ChannelID`), or nil when the scene holds no such channel's node.
    /// The layer's own reading of the engine's slot table (`Engine3D.Node.channelSlots`), so the main thread can
    /// read and write a channel without building a skeleton; `Scene3DKeyLogicTests` holds the two equal for every
    /// channel of the scene.
    func value(of channel: Engine3D.ChannelID) -> Float? {
        guard let address = Address(channel) else { return nil }
        switch address {
        case .camera(let number): return camera[keyPath: Self.cameraPath(number)]
        case .sun(let number): return sun[keyPath: Self.sunPath(number)]
        case .ambient: return ambient.strength
        case .placement(let figure, let number):
            return figures.first { $0.id == figure }?.placement[keyPath: Self.placementPath(number)]
        case .joint(let figure, let joint, let axis):
            guard let figure = figures.first(where: { $0.id == figure }) else { return nil }
            return (figure.pose[joint] ?? .zero)[keyPath: Self.anglePath(axis)]
        }
    }

    /// Writes `value` into the stored number `channel` names; a joint returned to rest leaves the pose (a joint not
    /// named is at rest). Nothing happens for a channel whose node the scene does not hold.
    mutating func setValue(_ value: Float, of channel: Engine3D.ChannelID) {
        guard let address = Address(channel) else { return }
        switch address {
        case .camera(let number): camera[keyPath: Self.cameraPath(number)] = value
        case .sun(let number): sun[keyPath: Self.sunPath(number)] = value
        case .ambient: ambient.strength = value
        case .placement(let figure, let number):
            guard let i = figures.firstIndex(where: { $0.id == figure }) else { return }
            figures[i].placement[keyPath: Self.placementPath(number)] = value
        case .joint(let figure, let joint, let axis):
            guard let i = figures.firstIndex(where: { $0.id == figure }) else { return }
            var angles = figures[i].pose[joint] ?? .zero
            angles[keyPath: Self.anglePath(axis)] = value
            figures[i].pose[joint] = angles == .zero ? nil : angles
        }
    }

    /// Every channel of the scene, in node order — the engine's own list (`Engine3D.Scene.channels`): a joint offers
    /// only the axes its box leaves free.
    var channels: [Engine3D.ChannelID] { scene.channels }

    /// **The channels whose number differs between `self` and `other`**, with both values — what one edit changed,
    /// so only those key (§6, KEYFRAMES §2.31). A channel of a node only one side holds (a figure added or deleted)
    /// is not a change of a number and is not listed.
    func channelChanges(to other: Scene3DLayer) -> [(channel: Engine3D.ChannelID, old: Float, new: Float)] {
        let mine = Set(channels)
        return other.channels.compactMap { channel in
            guard mine.contains(channel), let old = value(of: channel), let new = other.value(of: channel),
                  old != new else { return nil }
            return (channel, old, new)
        }
    }

    /// Whether a channel id names a node the scene still holds — what keeps a deleted figure's curves from
    /// outliving it (§6: deleting an object deletes its curves with it).
    func holdsNode(of channel: Engine3D.ChannelID) -> Bool {
        guard let address = Address(channel) else { return false }
        switch address {
        case .camera, .sun, .ambient: return true
        case .placement(let figure, _), .joint(let figure, _, _): return figures.contains { $0.id == figure }
        }
    }

    // MARK: - Step

    /// **The step the layer's curves share** (KEYFRAMES §2.10): 2 animates the figure on twos, so a 24-frame move is
    /// 12 pictures and reads as drawn. One number for the layer, written onto every curve (`settingStep`) and given
    /// to every new one, so the figure never mixes ones and twos; 1 with no curves.
    var step: Int { tracks.values.map(\.step).max() ?? 1 }

    /// Every curve on `step`.
    func settingStep(_ step: Int) -> Scene3DLayer {
        var copy = self
        for id in copy.tracks.keys { copy.tracks[id]?.step = max(1, step) }
        return copy
    }

    // MARK: - Private

    private enum Address {
        case camera(Engine3D.CameraNumber)
        case sun(Engine3D.LightNumber)
        case ambient
        case placement(Engine3D.NodeID, Engine3D.PlacementNumber)
        case joint(Engine3D.NodeID, String, Engine3D.JointAxis)

        init?(_ channel: Engine3D.ChannelID) {
            let parts = channel.rawValue.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard let node = parts.first else { return nil }
            switch node {
            case Scene3DLayer.cameraNode.rawValue:
                guard parts.count == 2, let number = Engine3D.CameraNumber(rawValue: parts[1]) else { return nil }
                self = .camera(number)
            case Scene3DLayer.sunNode.rawValue:
                guard parts.count == 2, let number = Engine3D.LightNumber(rawValue: parts[1]) else { return nil }
                self = .sun(number)
            case Scene3DLayer.ambientNode.rawValue:
                guard parts.count == 2, parts[1] == Engine3D.LightNumber.strength.rawValue else { return nil }
                self = .ambient
            default:
                guard parts.count == 3 else { return nil }
                let figure = Engine3D.NodeID(node)
                if parts[1] == Engine3D.ChannelID.placementComponent {
                    guard let number = Engine3D.PlacementNumber(rawValue: parts[2]) else { return nil }
                    self = .placement(figure, number)
                } else {
                    guard let axis = Engine3D.JointAxis(rawValue: parts[2]) else { return nil }
                    self = .joint(figure, parts[1], axis)
                }
            }
        }
    }

    private static func cameraPath(_ number: Engine3D.CameraNumber) -> WritableKeyPath<Engine3D.Camera, Float> {
        switch number {
        case .pivotX: return \.pivot.x
        case .pivotY: return \.pivot.y
        case .pivotZ: return \.pivot.z
        case .yaw: return \.yaw
        case .pitch: return \.pitch
        case .roll: return \.roll
        case .distance: return \.distance
        case .lens: return \.lens
        }
    }

    private static func sunPath(_ number: Engine3D.LightNumber) -> WritableKeyPath<Engine3D.Light.Sun, Float> {
        switch number {
        case .azimuth: return \.azimuth
        case .elevation: return \.elevation
        case .strength: return \.strength
        }
    }

    private static func placementPath(_ number: Engine3D.PlacementNumber) -> WritableKeyPath<Engine3D.Placement, Float> {
        switch number {
        case .x: return \.position.x
        case .y: return \.position.y
        case .z: return \.position.z
        case .yaw: return \.yaw
        case .pitch: return \.pitch
        case .roll: return \.roll
        case .scale: return \.scale
        }
    }

    private static func anglePath(_ axis: Engine3D.JointAxis) -> WritableKeyPath<Engine3D.JointAngles, Float> {
        switch axis {
        case .bend: return \.bend
        case .side: return \.side
        case .twist: return \.twist
        }
    }
}

/// **The saved form** (FIGURE_3D.md §2 rulings 13 and 18): the curves and the held baselines are written only when
/// there are any, so a still 3D layer's manifest is byte-for-byte what A1–A3 wrote, and a package they wrote opens
/// with no repair — an absent key is "no animation", the one meaning it can have. Every other field is required.
nonisolated extension Scene3DLayer {
    private enum CodingKeys: String, CodingKey { case camera, sun, ambient, figures, tracks, baselines }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        camera = try container.decode(Engine3D.Camera.self, forKey: .camera)
        sun = try container.decode(Engine3D.Light.Sun.self, forKey: .sun)
        ambient = try container.decode(Engine3D.Light.Ambient.self, forKey: .ambient)
        figures = try container.decode([Scene3DFigure].self, forKey: .figures)
        tracks = try container.decodeIfPresent([String: AnimationCurve].self, forKey: .tracks) ?? [:]
        baselines = try container.decodeIfPresent([String: Double].self, forKey: .baselines) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(camera, forKey: .camera)
        try container.encode(sun, forKey: .sun)
        try container.encode(ambient, forKey: .ambient)
        try container.encode(figures, forKey: .figures)
        if !tracks.isEmpty { try container.encode(tracks, forKey: .tracks) }
        if !baselines.isEmpty { try container.encode(baselines, forKey: .baselines) }
    }
}
