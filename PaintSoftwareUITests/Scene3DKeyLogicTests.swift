import XCTest
import UIKit

/// **A 3D layer animated** — FIGURE_3D.md §10 A4: the layer's curves (`Scene3DLayer.tracks`) read through the app's
/// `ChannelSource`; a pose edit keys **only the channels it changed**, each through `KeyframeControl.write`'s arm for
/// that channel; two primed frames seed the old pose on one and the new on the other; shortening the bar crops the
/// curves with a boundary key; an in-between never leaves a joint's box; a 24-frame animation on twos is 12 pictures.
/// The baker's side is `FrameBakerLogicTests.testA3DLayersKeysAndStepAreStructuralEdits`.
///
/// The oracles are independent of the code under test: the engine's own slot table, the joints' limit boxes, the
/// picture table's render count, the stored numbers before and after.
@MainActor
final class Scene3DKeyLogicTests: XCTestCase {

    private let canvas = CGSize(width: 96, height: 72)
    private var centre: CGPoint { CGPoint(x: canvas.width / 2, y: canvas.height / 2) }

    private func document(frames: Int = 24) -> CanvasManager {
        let manager = CanvasManager()
        manager.canvasSize = canvas
        XCTAssertTrue(manager.addScene3DLayer(), "PREMISE: a 3D layer is added")
        manager.layers[manager.currentLayerIndex].cels[0].frameCount = frames
        manager.scene3DBudget = MemoryBudget(totalBytes: 1 << 30)
        return manager
    }

    private func index(_ manager: CanvasManager) throws -> Int {
        try XCTUnwrap(manager.layers.firstIndex { $0.kind == .scene3D })
    }

    private func target(_ manager: CanvasManager) throws -> KeyframeTarget {
        .layer(id: manager.layers[try index(manager)].id)
    }

    private func stored(_ manager: CanvasManager) throws -> Scene3DLayer {
        try XCTUnwrap(manager.layers[try index(manager)].layerScene3D)
    }

    /// The scene as shown at the playhead with `joint`'s Bend set to `degrees` — one edit as the session lands it.
    private func posing(_ manager: CanvasManager, _ joint: String, bend degrees: Float) throws -> Scene3DLayer {
        var shown = try XCTUnwrap(manager.scene3DAtPlayhead(layerID: manager.layers[try index(manager)].id))
        var angles = shown.figures[0].pose[joint] ?? .zero
        angles.bend = degrees
        shown.figures[0].pose[joint] = angles
        return shown
    }

    private func write(_ manager: CanvasManager, _ shown: Scene3DLayer) throws {
        manager.writeScene3D(shown, layerID: manager.layers[try index(manager)].id, label: .scene3DPose)
    }

    private static let elbow = Mannequin.J.elbow(.right)
    private static let knee = Mannequin.J.knee(.left)
    private var elbowBend: String { "fig1.\(Self.elbow).bend" }
    private var kneeBend: String { "fig1.\(Self.knee).bend" }

    // MARK: - The channel source

    /// **The layer reads and writes every channel exactly where the engine's slot table does**: for every channel of
    /// the scene, `value(of:)` is the slot's reading, and `setValue` lands where the slot reads it back. The two
    /// tables are the one definition of a channel (§3.3).
    func testTheLayersChannelAccessIsTheEnginesSlotTable() throws {
        var layer = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 96, height: 72))
        let scene = layer.scene
        XCTAssertGreaterThan(scene.channels.count, 60, "PREMISE: camera, lights, placement and joints")
        for node in scene.nodes {
            for slot in node.channelSlots {
                XCTAssertEqual(layer.value(of: slot.id), slot.read(node), "\(slot.id) reads where the engine does")
            }
        }
        for (n, channel) in scene.channels.enumerated() { layer.setValue(Float(n % 17) + 0.25, of: channel) }
        let written = layer.scene
        for (n, channel) in scene.channels.enumerated() {
            let node = try XCTUnwrap(written.nodes.first { $0.channelSlots.contains { $0.id == channel } })
            let slot = try XCTUnwrap(node.channelSlots.first { $0.id == channel })
            XCTAssertEqual(slot.read(node), Float(n % 17) + 0.25, "\(channel) lands where the engine reads it")
        }
    }

    /// **The app's `ChannelSource` is the curves; the picture is of the scene they resolve to**: a keyed channel
    /// answers its curve at the frame, an unkeyed one nil (the stored value); the request's numbers are the resolved
    /// scene, so two frames on one value are one identity and two values are two.
    func testTheChannelSourceAndTheResolvedScene() throws {
        var layer = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 96, height: 72))
        layer.tracks[elbowBend] = AnimationCurve(keys: [.init(frame: 0, value: 10), .init(frame: 10, value: 50)])
        let source = Scene3DTracks(tracks: layer.tracks)
        XCTAssertEqual(source.value(of: Engine3D.ChannelID(elbowBend), atFrame: 10), 50)
        XCTAssertNil(source.value(of: Engine3D.ChannelID(kneeBend), atFrame: 10), "no curve: the stored value")
        XCTAssertEqual(layer.resolved(atFrame: 10).figures[0].pose[Self.elbow]?.bend, 50)
        XCTAssertEqual(layer.resolved(atFrame: 0).figures[0].pose[Self.elbow]?.bend, 10)
        XCTAssertTrue(layer.resolved(atFrame: 4).tracks.isEmpty, "the picture is of numbers, never of curves")
        XCTAssertEqual(layer.resolved(atFrame: 12), layer.resolved(atFrame: 30), "held past the last key: one picture")
        XCTAssertNotEqual(layer.resolved(atFrame: 0), layer.resolved(atFrame: 10))
    }

    // MARK: - Keying only what changed (§6, KEYFRAMES §2.31)

    /// **Add Keys → drag → only the changed channels key** — on a layer with no keyframes an edit writes the stored
    /// pose and keys nothing; after Add Keys on frame 0 and a move to frame 11 (not a keyframe) the edit holds its old
    /// value; Add Keys on 11 then keys the one changed channel on both primed frames — and no other channel of the
    /// ~150 the scene has.
    func testAddKeysThenAnEditKeysOnlyTheChangedChannel() throws {
        let manager = document()
        let target = try target(manager)
        let rest = try stored(manager).figures[0].pose[Self.elbow]?.bend ?? 0

        try write(manager, try posing(manager, Self.elbow, bend: 40))
        XCTAssertTrue(try stored(manager).tracks.isEmpty, "no keyframes: a pose edit is an edit")
        XCTAssertEqual(try stored(manager).figures[0].pose[Self.elbow]?.bend, 40)
        manager.undo()

        XCTAssertTrue(manager.addKeys(target, atFrame: 0))
        manager.currentFrame = 11
        try write(manager, try posing(manager, Self.elbow, bend: 90))
        XCTAssertTrue(try stored(manager).tracks.isEmpty, "between keyframes nothing keys yet")
        XCTAssertEqual(try stored(manager).baselines, [elbowBend: Double(rest)], "…the old value is held")
        XCTAssertTrue(manager.addKeys(target, atFrame: 11))

        let tracks = try stored(manager).tracks
        XCTAssertEqual(Array(tracks.keys), [elbowBend], "only the changed channel keys")
        XCTAssertEqual(tracks[elbowBend]?.keys.map(\.frame), [0, 11])
        XCTAssertEqual(tracks[elbowBend]?.keys.map(\.value), [Double(rest), 90])
        XCTAssertTrue(try stored(manager).baselines.isEmpty)
        XCTAssertEqual(manager.keyframeFrames(of: target), [0, 11], "the union holds the 3D keys")
        XCTAssertEqual(manager.placedKeys(of: target).primed, [], "a keyed frame is not also primed")
    }

    /// **Seeding on two primed frames**: prime 0 and 11, stand on 11, bend the knee — the knee alone keys, its old
    /// value on 0 and the new on 11, in one undo step; an in-between frame shows a value between the two; the elbow,
    /// untouched, has no curve. One Undo takes it all back.
    func testAnEditOnOneOfTwoPrimedFramesSeedsTheOtherInOneStep() throws {
        let manager = document()
        let target = try target(manager)
        XCTAssertTrue(manager.addKeys(target, atFrame: 0))
        XCTAssertTrue(manager.addKeys(target, atFrame: 11))
        manager.currentFrame = 11
        let old = try stored(manager).figures[0].pose[Self.knee]?.bend ?? 0
        let depth = manager.history.undoStack.count

        try write(manager, try posing(manager, Self.knee, bend: 120))
        XCTAssertEqual(manager.history.undoStack.count, depth + 1, "one undo step")
        let curve = try XCTUnwrap(try stored(manager).tracks[kneeBend])
        XCTAssertEqual(curve.keys.map(\.frame), [0, 11])
        XCTAssertEqual(curve.keys.map(\.value), [Double(old), 120])
        XCTAssertEqual(try stored(manager).tracks.count, 1, "only the knee")
        XCTAssertEqual(try stored(manager).figures[0].pose[Self.knee]?.bend ?? 0, old, "the stored base is untouched")
        let between = try XCTUnwrap(try stored(manager).resolved(atFrame: 6).figures[0].pose[Self.knee]?.bend)
        XCTAssertGreaterThan(between, old)
        XCTAssertLessThan(between, 120)

        manager.undo()
        XCTAssertTrue(try stored(manager).tracks.isEmpty, "one Undo removes the keys")
    }

    /// **A keyed channel keys again on the next edit, and a deleted figure's curves go with it** (§6).
    func testAnAnimatedChannelKeysAndADeletedFigureTakesItsCurves() throws {
        let manager = document()
        let target = try target(manager)
        XCTAssertTrue(manager.addKeys(target, atFrame: 0))
        XCTAssertTrue(manager.addKeys(target, atFrame: 11))
        manager.currentFrame = 11
        try write(manager, try posing(manager, Self.knee, bend: 100))
        manager.currentFrame = 5
        try write(manager, try posing(manager, Self.knee, bend: 30))
        XCTAssertEqual(try stored(manager).tracks[kneeBend]?.keys.map(\.frame), [0, 5, 11], "the auto-key arm")

        var empty = try XCTUnwrap(manager.scene3DAtPlayhead(layerID: manager.layers[try index(manager)].id))
        empty.figures = []
        try write(manager, empty)
        XCTAssertTrue(try stored(manager).tracks.isEmpty, "deleting an object deletes its curves")
    }

    // MARK: - The bar crops (§2 ruling 5)

    /// **Shortening the bar crops the curves**: a block 0..<24 keyed on 0 and 20, its right edge pulled to 12 — the
    /// key on 20 goes and a boundary key lands on 11 holding the value there, so the frames left draw as before.
    func testShorteningTheBarCropsTheCurvesWithABoundaryKey() throws {
        let manager = document()
        let target = try target(manager)
        XCTAssertTrue(manager.addKeys(target, atFrame: 0))
        XCTAssertTrue(manager.addKeys(target, atFrame: 20))
        manager.currentFrame = 20
        try write(manager, try posing(manager, Self.knee, bend: 120))
        let before = try stored(manager).resolved(atFrame: 11).figures[0].pose[Self.knee]?.bend

        let crop = manager.resizeCelRightEdge(layerIndex: try index(manager), celIndex: 0, newEndFrame: 12)
        XCTAssertNotNil(crop)
        let curve = try XCTUnwrap(try stored(manager).tracks[kneeBend])
        XCTAssertEqual(curve.keys.map(\.frame), [0, 11], "the key outside goes, a boundary key holds the edge")
        XCTAssertEqual(try stored(manager).resolved(atFrame: 11).figures[0].pose[Self.knee]?.bend, before)
        XCTAssertFalse(manager.keyframeFrames(of: target).contains(20))
    }

    // MARK: - In-betweens stay legal (§2 ruling 10)

    /// **An in-between never leaves a joint's box**, over a random sweep: random legal poses keyed on random frames
    /// through the write path, every frame between resolved, each free angle inside its box — before the
    /// evaluator's clamp, so the curve itself is what keeps it there.
    func testAnInBetweenNeverLeavesALimitBoxOverARandomSweep() throws {
        let manager = document(frames: 60)
        let target = try target(manager)
        let skeleton = Mannequin.skeleton(.man)
        var generator = SystemRandomNumberGenerator()
        let frames = [0, 7, 19, 30, 41, 59]
        for frame in frames { XCTAssertTrue(manager.addKeys(target, atFrame: frame)) }
        for frame in frames {
            manager.currentFrame = frame
            var shown = try XCTUnwrap(manager.scene3DAtPlayhead(layerID: manager.layers[try index(manager)].id))
            for joint in skeleton.joints {
                func pick(_ limit: Engine3D.AxisLimit) -> Float {
                    guard case .range(let lower, let upper) = limit else { return 0 }
                    return Float.random(in: lower...upper, using: &generator)
                }
                let angles = Engine3D.JointAngles(bend: pick(joint.limits.bend), side: pick(joint.limits.side),
                                                  twist: pick(joint.limits.twist))
                shown.figures[0].pose[joint.name] = angles == .zero ? nil : angles
            }
            try write(manager, shown)
        }
        let layer = try stored(manager)
        XCTAssertGreaterThan(layer.tracks.count, 40, "PREMISE: every free angle is animated")
        var checked = 0
        for frame in 0..<60 {
            let pose = layer.resolved(atFrame: frame).figures[0].pose
            for joint in skeleton.joints {
                let angles = pose[joint.name] ?? .zero
                for (limit, value) in [(joint.limits.bend, angles.bend), (joint.limits.side, angles.side),
                                       (joint.limits.twist, angles.twist)] {
                    guard case .range(let lower, let upper) = limit else { continue }
                    XCTAssertTrue(value >= lower - 1e-3 && value <= upper + 1e-3,
                                  "\(joint.name) at frame \(frame): \(value) outside \(lower)…\(upper)")
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 5000)
    }

    // MARK: - Twos: every distinct frame one picture (§4.4)

    /// **A 24-frame animation on twos is 12 pictures**: keyed on 0 and 23 and set on twos, the 24 frames name 12
    /// identities, and rendering all 24 off the main thread (as the bake does) leaves 12 pictures in the table.
    func testATwentyFourFrameAnimationOnTwosIsTwelvePictures() async throws {
        let manager = document(frames: 24)
        let target = try target(manager)
        XCTAssertTrue(manager.addKeys(target, atFrame: 0))
        XCTAssertTrue(manager.addKeys(target, atFrame: 23))
        manager.currentFrame = 23
        try write(manager, try posing(manager, Self.knee, bend: 130))
        let layerID = manager.layers[try index(manager)].id
        manager.setScene3DStep(2, layerID: layerID)
        XCTAssertEqual(try stored(manager).step, 2)

        let cel = manager.layers[try index(manager)].cels[0]
        let contents = try (0..<24).map { try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: $0)) }
        XCTAssertEqual(Set(contents.map(\.identity)).count, 12, "on twos: 12 identities over 24 frames")
        for content in contents { _ = await Task.detached { content.render(.full) }.value }
        XCTAssertEqual(manager.scene3DPictures.renders, 12, "one render a distinct frame")
        XCTAssertEqual(manager.scene3DPictures.pictureCount, 12, "12 pictures")
    }

    // MARK: - The frame's request

    /// **A frame's request carries the curve's value there**, and no curve: the picture is of the numbers at the frame.
    func testAFramesRequestCarriesTheCurvesValue() throws {
        let manager = document()
        let target = try target(manager)
        XCTAssertTrue(manager.addKeys(target, atFrame: 0))
        XCTAssertTrue(manager.addKeys(target, atFrame: 11))
        manager.currentFrame = 11
        try write(manager, try posing(manager, Self.knee, bend: 120))
        let request = try XCTUnwrap(manager.scene3DRequest(forLayerAt: try index(manager), atFrame: 11))
        XCTAssertEqual(request.scene.figures[0].pose[Self.knee]?.bend, 120, "the frame's request carries the curve")
        XCTAssertTrue(request.scene.tracks.isEmpty)
        let first = try XCTUnwrap(manager.scene3DRequest(forLayerAt: try index(manager), atFrame: 0))
        XCTAssertNotEqual(first.numbers, request.numbers, "two poses, two pictures")
    }

    /// **The saved form**: a still layer writes no `tracks` key (A1–A3's manifests unchanged), an animated one
    /// round-trips equal, and a manifest without the key decodes as no animation.
    func testTheCurvesRoundTripAndAStillLayerWritesNone() throws {
        var layer = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 96, height: 72))
        let still = try JSONEncoder().encode(layer)
        XCTAssertFalse(String(decoding: still, as: UTF8.self).contains("\"tracks\""))
        XCTAssertEqual(try JSONDecoder().decode(Scene3DLayer.self, from: still), layer)
        layer.tracks[elbowBend] = AnimationCurve(keys: [.init(frame: 0, value: 10), .init(frame: 10, value: 50)], step: 2)
        layer.baselines[kneeBend] = 12
        XCTAssertEqual(try JSONDecoder().decode(Scene3DLayer.self, from: try JSONEncoder().encode(layer)), layer)
    }

    // MARK: - The graph band (§6)

    /// **The band lists the 3D curves in groups from the skeleton's roles** — the knee under Left leg, the elbow
    /// under Right arm, each a row of its own — and a band write lands on the curve.
    func testTheBandGroupsTheCurvesByRoleAndWritesThemBack() throws {
        let manager = document()
        let target = try target(manager)
        XCTAssertTrue(manager.addKeys(target, atFrame: 0))
        XCTAssertTrue(manager.addKeys(target, atFrame: 11))
        manager.currentFrame = 11
        var shown = try posing(manager, Self.knee, bend: 120)
        var elbow = shown.figures[0].pose[Self.elbow] ?? .zero
        elbow.bend = 70
        shown.figures[0].pose[Self.elbow] = elbow
        try write(manager, shown)

        let rows = manager.graphBandListing(of: target)
        let knee = try XCTUnwrap(rows.first { Scene3DChannelGroup.channel(parameterID: $0.parameterID)?.rawValue == kneeBend })
        let arm = try XCTUnwrap(rows.first { Scene3DChannelGroup.channel(parameterID: $0.parameterID)?.rawValue == elbowBend })
        let names = manager.scene3DBandGroupNames(of: target)
        XCTAssertEqual(names[TimelineGraphChannelList.groupID(ofParameterID: knee.parameterID)], "Figure 1 · Left leg")
        XCTAssertEqual(names[TimelineGraphChannelList.groupID(ofParameterID: arm.parameterID)], "Figure 1 · Right arm")
        XCTAssertEqual(manager.listedAnimationChannelIDs(of: target).sorted(), [knee.parameterID, arm.parameterID].sorted())

        var moved = knee.curve
        moved.setKey(.init(frame: 11, value: 90))
        XCTAssertTrue(manager.writeGraphNodeCurve(target: target, parameterID: knee.parameterID, to: moved))
        XCTAssertEqual(try stored(manager).tracks[kneeBend]?.key(atFrame: 11)?.value, 90)
    }
}
