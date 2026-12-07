import Foundation

/// **A 3D layer animated** — FIGURE_3D.md §6: every joint angle, every figure's placement and every camera and sun
/// number is a channel with its own curve (`Scene3DLayer.tracks`), keyed like a Move (§13 Q9): Add Keys primes a
/// frame, and an edit keys **only the channels it changed** through `KeyframeControl.write`'s arms, one channel at a
/// time. Every 3D edit — a pose drag, a slider, a preset, Camera to View — lands through `writeScene3D`.
extension CanvasManager {

    /// **What a 3D layer shows at the playhead** — its numbers with the curves evaluated
    /// (`Scene3DLayer.resolved(atFrame:)`). What the session poses from, what its sliders read, and what an edit is
    /// measured against.
    func scene3DAtPlayhead(layerID: UUID) -> Scene3DLayer? {
        layers.first { $0.id == layerID }?.layerScene3D?.resolved(atFrame: currentFrame)
    }

    /// **One 3D edit, routed per channel** — `shown` is the scene as the artist now sees it at the playhead. Every
    /// channel it changed takes `KeyframeControl.write`'s arm for that channel alone, all read off the state before
    /// the edit (so the order channels are visited in changes nothing):
    /// - `.key` — the channel has a curve: a key at the playhead, primed frames between its keys holding their values;
    /// - `.seedAndKey` — on a keyframe with another beside it: the old value on the neighbours, the new one here;
    /// - `.storedValueHoldingBaseline` — keyframes exist but this frame is not one (or is the only one): the stored
    ///   number moves, and the old one is held for the next Add Keys;
    /// - `.storedValue` — no keyframes: the stored number moves.
    ///
    /// What is not a channel (a figure added, its body, its toon and outline switches) is written as shown. A curve of
    /// a node the scene no longer holds goes with it. One undo step under `label`, the marks pruned under new keys
    /// (§2.28). Nothing is written when `shown` is what the layer already shows.
    func writeScene3D(_ shown: Scene3DLayer, layerID: UUID, label: HistoryActionLabel) {
        guard let index = layers.firstIndex(where: { $0.id == layerID }),
              let stored = layers[index].layerScene3D else { return }
        let frame = currentFrame
        let before = stored.resolved(atFrame: frame)
        guard shown != before else { return }

        // Everything as shown, but each channel's number as stored: the arms below decide where a changed one goes,
        // and a curve's value at this frame is never baked into the stored base.
        var next = shown
        next.tracks = stored.tracks.filter { shown.holdsNode(of: Engine3D.ChannelID($0.key)) }
        next.baselines = stored.baselines.filter { shown.holdsNode(of: Engine3D.ChannelID($0.key)) }
        for channel in shown.channels {
            if let value = stored.value(of: channel) { next.setValue(value, of: channel) }
        }

        let target = KeyframeTarget.layer(id: layerID)
        let placed = placedKeys(of: target)
        let step = stored.step
        for change in before.channelChanges(to: shown) {
            let id = change.channel.rawValue
            let route = KeyframeControl.write(isScalarAnimatable: true,
                                              channelHasCurve: next.tracks[id]?.isEmpty == false,
                                              keyframeCount: placed.frames.count,
                                              playheadIsOnKeyframe: placed.frames.contains(frame))
            switch route {
            case .key:
                next.tracks[id] = (next.tracks[id] ?? AnimationCurve(step: step))
                    .keyed(Double(change.new), atFrame: frame, holding: placed.primed)
            case .seedAndKey:
                var curve = AnimationCurve.seeded(next.tracks[id], keyframes: placed.frames, frame: frame,
                                                  oldValue: Double(change.old), newValue: Double(change.new))
                curve.step = step
                next.tracks[id] = curve
                next.baselines.removeValue(forKey: id)
            case .storedValueHoldingBaseline:
                if next.baselines[id] == nil { next.baselines[id] = Double(change.old) }
                next.setValue(change.new, of: change.channel)
            case .storedValue:
                next.setValue(change.new, of: change.channel)
            }
        }
        guard next != stored else { return }

        withStructureUndo(label: label) {
            let keyedBefore = keyedFrames(of: target)
            layers[index].scene3D = next
            let marks = layers[index].keyframeMarks
            let pruned = Self.marks(marks, droppingKeyed: keyedBefore.union(keyedFrames(of: target)))
            if pruned != marks { layers[index].keyframeMarks = pruned }
        }
    }

    /// **Animate the 3D layer on ones, twos or threes** (KEYFRAMES §2.10): every curve of the layer on `step`, one
    /// undo step. A layer with no curves has nothing to step.
    func setScene3DStep(_ step: Int, layerID: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == layerID }),
              let stored = layers[index].layerScene3D, !stored.tracks.isEmpty, stored.step != step else { return }
        withStructureUndo(label: .scene3DStep) {
            layers[index].scene3D = stored.settingStep(step)
        }
        publishScene3DSelection()
    }

    // MARK: - The bar crops the curves (§2 ruling 5)

    /// **Crops a 3D layer's curves and marks to the union of its blocks**, a boundary key first on the edge the
    /// caller moved — the transformation layer's rule (TODO (62)), which `cropTransformLayerKeysToBlocks` applies and
    /// calls here for this kind.
    func cropScene3DKeysToBlocks(layerIndex: Int, coverage: [Range<Int>], insertBelow: Int?, insertAbove: Int?,
                                 into crop: inout KeyframeCrop) {
        guard var scene = layers[layerIndex].layerScene3D else { return }
        var changed = false
        for (id, curve) in scene.tracks {
            let (kept, discarded) = curve.croppedToBlocks(coverage, insertBelow: insertBelow, insertAbove: insertAbove)
            guard !discarded.isEmpty else { continue }
            crop.record(channel: id, frames: discarded)
            scene.tracks[id] = kept.isEmpty ? nil : kept
            changed = true
        }
        if changed { layers[layerIndex].scene3D = scene }
    }

    // MARK: - The graph band (§6: groups from the skeleton's roles)

    /// Every 3D curve of `target` as band rows, grouped Camera and Sun, then per figure Body, each arm, each leg and
    /// each hand — groups read off the joints' roles (`Scene3DChannelGroup`), so an imported rig groups the same way.
    func scene3DBandChannels(of target: KeyframeTarget, descriptorOffset: Int) -> [TimelineGraphBand.Channel] {
        guard case .layer(let id) = target, let scene = layers.first(where: { $0.id == id })?.layerScene3D,
              !scene.tracks.isEmpty else { return [] }
        return Scene3DChannelGroup.rows(of: scene).enumerated().compactMap { index, row in
            guard let curve = scene.tracks[row.channel.rawValue], !curve.isEmpty else { return nil }
            return TimelineGraphBand.Channel(parameterID: row.parameterID, name: row.name, curve: curve,
                                             uiRange: row.range, modelDomain: row.domain, format: row.format,
                                             descriptorIndex: descriptorOffset + index, isAnimated: curve.isAnimated)
        }
    }

    /// The group headers those rows fall under, by group id.
    func scene3DBandGroupNames(of target: KeyframeTarget) -> [String: String] {
        guard case .layer(let id) = target, let scene = layers.first(where: { $0.id == id })?.layerScene3D,
              !scene.tracks.isEmpty else { return [:] }
        var names: [String: String] = [:]
        for row in Scene3DChannelGroup.rows(of: scene) { names[row.groupID] = row.groupName }
        return names
    }

    /// **The band's write for a 3D row** — one whole curve, through the funnel every keyframe writer reaches
    /// (`commitKeyframeState`), so a key dragged off a primed frame takes the mark with it and the write is one undo
    /// step, or none inside a gesture bracket.
    @discardableResult
    func setScene3DChannelTrack(_ target: KeyframeTarget, parameterID: String, to curve: AnimationCurve?) -> Bool {
        guard let channel = Scene3DChannelGroup.channel(parameterID: parameterID), targetExists(target),
              case .layer(let id) = target, let scene = layers.first(where: { $0.id == id })?.layerScene3D,
              scene.holdsNode(of: channel) else { return false }
        let before = keyframeState(of: target)
        var state = before
        if let curve, !curve.isEmpty { state.scene3DTracks[channel.rawValue] = curve }
        else { state.scene3DTracks.removeValue(forKey: channel.rawValue) }
        guard state != before else { return false }
        commitKeyframeState(state, from: before, to: target, label: .scene3DKeys)
        return true
    }
}

/// **The graph band's grouping of a 3D layer's channels** (FIGURE_3D.md §6): Camera and Sun first, then per figure
/// Body (placement, hips, spine, chest, neck, head), Left arm, Right arm, Left leg, Right leg and each hand, each angle
/// its own row. A row's band id is `"3d-<group>.<channel>"`: the text before the first dot is the channel list's group
/// (`TimelineGraphChannelList.groupID(ofParameterID:)`), the rest the channel, so a row writes back to its curve.
nonisolated enum Scene3DChannelGroup {

    static let prefix = "3d-"

    struct Row: Equatable {
        let channel: Engine3D.ChannelID
        let groupID: String
        let groupName: String
        let name: String
        let range: ClosedRange<Double>?
        let domain: ClosedRange<Double>
        let format: String

        var parameterID: String { "\(groupID).\(channel.rawValue)" }
    }

    /// The channel a band id names, or nil when it is not a 3D row.
    static func channel(parameterID: String) -> Engine3D.ChannelID? {
        guard parameterID.hasPrefix(prefix), let dot = parameterID.firstIndex(of: ".") else { return nil }
        return Engine3D.ChannelID(String(parameterID[parameterID.index(after: dot)...]))
    }

    static func isScene3D(parameterID: String) -> Bool { channel(parameterID: parameterID) != nil }

    /// Every channel of the scene as a row, in band order: groups in the order above, channels in the scene's.
    static func rows(of scene: Scene3DLayer) -> [Row] {
        var rows: [(order: Int, index: Int, row: Row)] = []
        let engine = scene.scene
        var index = 0
        for (figureNumber, node) in engine.nodes.enumerated() {
            let figureOrdinal = scene.figures.firstIndex { $0.id == node.id }.map { $0 + 1 }
            for slot in node.channelSlots {
                defer { index += 1 }
                let (order, key, name) = group(of: slot.id, in: node, figure: figureOrdinal)
                let groupID = prefix + (figureOrdinal == nil ? key : "\(node.id.rawValue)-\(key)")
                let (label, range, domain, format) = describe(slot.id, in: node)
                rows.append((order: figureNumber * 100 + order, index: index,
                             row: Row(channel: slot.id, groupID: groupID, groupName: name, name: label,
                                      range: range, domain: domain, format: format)))
            }
        }
        // Camera and Sun share one group, ahead of every figure.
        return rows.sorted { ($0.order, $0.index) < ($1.order, $1.index) }.map(\.row)
    }

    // MARK: - Private

    private static func group(of channel: Engine3D.ChannelID, in node: Engine3D.Node, figure: Int?)
        -> (order: Int, key: String, name: String) {
        guard let figure else { return (-100_000, "camera", "Camera and Sun") }
        let title = "Figure \(figure)"
        let parts = channel.rawValue.split(separator: ".").map(String.init)
        guard parts.count == 3, parts[1] != Engine3D.ChannelID.placementComponent,
              let joint = node.skeleton?.skeleton.joints.first(where: { $0.name == parts[1] }),
              let role = joint.role else { return (0, "body", "\(title) · Body") }
        switch limb(of: role) {
        case .body: return (0, "body", "\(title) · Body")
        case .armL: return (1, "armL", "\(title) · Left arm")
        case .armR: return (2, "armR", "\(title) · Right arm")
        case .legL: return (3, "legL", "\(title) · Left leg")
        case .legR: return (4, "legR", "\(title) · Right leg")
        case .handL: return (5, "handL", "\(title) · Left hand")
        case .handR: return (6, "handR", "\(title) · Right hand")
        }
    }

    private enum Limb { case body, armL, armR, legL, legR, handL, handR }

    private static func limb(of role: Engine3D.JointRole) -> Limb {
        let name = role.rawValue
        if ["shoulderL", "upperArmL", "lowerArmL", "handL"].contains(name) { return .armL }
        if ["shoulderR", "upperArmR", "lowerArmR", "handR"].contains(name) { return .armR }
        if ["upperLegL", "lowerLegL", "footL", "toesL"].contains(name) { return .legL }
        if ["upperLegR", "lowerLegR", "footR", "toesR"].contains(name) { return .legR }
        let fingers = ["thumb", "index", "middle", "ring", "little"]
        if fingers.contains(where: name.hasPrefix) { return name.hasSuffix("L") ? .handL : .handR }
        return .body
    }

    /// The row's label, axis window, the values a drag may reach, and its readout.
    private static func describe(_ channel: Engine3D.ChannelID, in node: Engine3D.Node)
        -> (String, ClosedRange<Double>?, ClosedRange<Double>, String) {
        let parts = channel.rawValue.split(separator: ".").map(String.init)
        let wide: ClosedRange<Double> = -1_000_000...1_000_000
        if parts.count == 3, parts[1] != Engine3D.ChannelID.placementComponent,
           let joint = node.skeleton?.skeleton.joints.first(where: { $0.name == parts[1] }),
           let axis = Engine3D.JointAxis(rawValue: parts[2]) {
            let limit: Engine3D.AxisLimit
            switch axis {
            case .bend: limit = joint.limits.bend
            case .side: limit = joint.limits.side
            case .twist: limit = joint.limits.twist
            }
            let box: ClosedRange<Double>
            switch limit {
            case .range(let lower, let upper): box = Double(lower)...Double(upper)
            default: box = -180...180
            }
            return ("\(joint.name) \(axis.rawValue.capitalized)", box, box, "%.0f°")
        }
        let last = parts.last ?? channel.rawValue
        switch last {
        case "yaw", "pitch", "roll", "azimuth", "elevation": return (last.capitalized, nil, wide, "%.0f°")
        case "lens": return ("Lens", 14...200, 1...1000, "%.0f mm")
        case "strength", "scale": return (last.capitalized, nil, 0...100, "%.2f")
        default: return (last.capitalized, nil, wide, "%.2f")
        }
    }
}
