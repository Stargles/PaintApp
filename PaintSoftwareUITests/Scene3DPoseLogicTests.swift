import XCTest
import UIKit

/// **Posing a selected figure through the manager** — FIGURE_3D.md §10 A3: the joint dots land with the live
/// picture; a dot's drag is held (the lane solves, main writes the finger's point), lands once at its lift — **one
/// undo step per drag**, none for a drag that moved nothing — and one Undo restores the pose; pins hold through the
/// manager's drag; a joint slider clamps to its box and is one step; pose and hand presets, the curl sliders and
/// Reset Pose are one step each; leaving mid-drag lands what was drawn.
///
/// The oracles are independent of the code: the document's figure before and after; the undo stack's count; where
/// the dots of the next picture are, against where they were.
@MainActor
final class Scene3DPoseLogicTests: XCTestCase {

    private let canvas = CGSize(width: 240, height: 180)
    private var centre: CGPoint { CGPoint(x: canvas.width / 2, y: canvas.height / 2) }

    private func document() -> CanvasManager {
        let manager = CanvasManager()
        manager.canvasSize = canvas
        XCTAssertTrue(manager.addScene3DLayer(), "PREMISE: a 3D layer is added")
        manager.scene3DBudget = MemoryBudget(totalBytes: 1 << 30)
        manager.selectPanelChanged(isOpen: true)
        return manager
    }

    @discardableResult
    private func waitUntil(_ what: String, timeout: TimeInterval = 20, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("timed out waiting: \(what)")
                return false
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return true
    }

    private func select(_ manager: CanvasManager) throws -> Scene3DSession {
        manager.scene3DTapped(at: centre)
        waitUntil("the session and its first picture") { manager.scene3DSession != nil && manager.scene3DShown != nil }
        let session = try XCTUnwrap(manager.scene3DSession, "a tap on the figure selects it")
        waitUntil("the lane is idle") { !session.lane.isBusy }
        return session
    }

    private func figure(_ manager: CanvasManager) -> Scene3DFigure? {
        manager.layers.first { $0.kind == .scene3D }?.layerScene3D?.figures.first
    }

    private func dot(_ session: Scene3DSession, _ joint: String) throws -> CGPoint {
        try XCTUnwrap(session.dots.first { $0.joint == joint }?.point, "a dot for \(joint)")
    }

    /// Drags `joint`'s dot by `by` canvas points in `steps` moves, waiting for each answer, and lifts.
    private func drag(_ manager: CanvasManager, _ session: Scene3DSession, _ joint: String, by: CGVector,
                      steps: Int = 8) throws {
        let start = try dot(session, joint)
        manager.beginScene3DPoseDrag(joint: joint, at: start)
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            manager.moveScene3DPoseDrag(to: CGPoint(x: start.x + by.dx * t, y: start.y + by.dy * t))
        }
        manager.endScene3DPoseDrag()
        waitUntil("the drag lands") { session.held == nil && !session.lane.isBusy }
    }

    // MARK: - The dots

    /// **The dots land with the picture**: every body joint of the selected figure, at its place in the free view —
    /// the head above the pelvis, the feet below — and none for a finger.
    func testTheDotsLandWithTheLivePicture() throws {
        let manager = document()
        let session = try select(manager)
        XCTAssertEqual(session.dots.count, 21, "a dot a body joint")
        XCTAssertEqual(manager.scene3DShown?.dots.count, 21, "…carried by the picture they belong to")
        XCTAssertLessThan(try dot(session, Mannequin.J.head).y, try dot(session, Mannequin.J.pelvis).y, "the head is up")
        XCTAssertGreaterThan(try dot(session, Mannequin.J.ankle(.left)).y, try dot(session, Mannequin.J.knee(.left)).y)
        XCTAssertEqual(manager.scene3DDot(at: try dot(session, Hand.wrist(.right)), reach: 4), Hand.wrist(.right))
        XCTAssertNil(manager.scene3DDot(at: CGPoint(x: 1, y: 1), reach: 4), "empty paper is no dot")
    }

    // MARK: - One undo step per drag

    /// **Drag the right hand's dot: the hand moves on the next picture and the shoulder does not; the drag is one
    /// undo step; one Undo restores the pose** (§5.3, the A3 gate). The document is not written while the finger
    /// moves.
    ///
    /// Mutation: writing the figure on every move (`writeScene3DFigure` in `moveScene3DPoseDrag`) fails "nothing
    /// written while the finger moves" and the one-step count.
    func testADotDragIsOneUndoStepAndOneUndoRestoresThePose() throws {
        let manager = document()
        let session = try select(manager)
        let before = try XCTUnwrap(figure(manager))
        let steps = manager.history.undoStack.count
        let hand = Hand.wrist(.right), shoulder = Mannequin.J.shoulder(.right)
        let handAt = try dot(session, hand), shoulderAt = try dot(session, shoulder)

        manager.beginScene3DPoseDrag(joint: hand, at: handAt)
        guard case .scene3D(let held)? = manager.liveEdit else { return XCTFail("a drag is a held 3D gesture") }
        XCTAssertEqual(held.gesture, .pose)
        for step in 1...6 {
            manager.moveScene3DPoseDrag(to: CGPoint(x: handAt.x - 6 * CGFloat(step), y: handAt.y - 8 * CGFloat(step)))
            XCTAssertEqual(figure(manager), before, "nothing written while the finger moves")
        }
        waitUntil("the lane answered the drag") { session.solved?.moves == 6 && !session.lane.isBusy }
        XCTAssertGreaterThan(hypot(try dot(session, hand).x - handAt.x, try dot(session, hand).y - handAt.y), 20,
                             "the hand's dot moved while held")
        manager.endScene3DPoseDrag()
        waitUntil("the drag lands") { session.held == nil && !session.lane.isBusy }

        XCTAssertNil(manager.liveEdit, "the lift ends the hold")
        XCTAssertNotEqual(figure(manager)?.pose, before.pose, "the pose is written")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one undo step for the drag")
        let moved = try dot(session, hand)
        XCTAssertGreaterThan(hypot(moved.x - handAt.x, moved.y - handAt.y), 40, "the hand moved on the picture")
        let still = try dot(session, shoulder)
        XCTAssertLessThan(hypot(still.x - shoulderAt.x, still.y - shoulderAt.y), 0.5, "the shoulder did not")
        guard manager.history.undoStack.count == steps + 1 else { return }

        manager.undo()
        XCTAssertEqual(figure(manager), before, "one Undo restores the pose")
        XCTAssertNotNil(manager.scene3DSession, "…and the figure stays selected")
        waitUntil("the restored pose is drawn") { !session.lane.isBusy }
        let back = try dot(session, hand)
        XCTAssertLessThan(hypot(back.x - handAt.x, back.y - handAt.y), 0.5, "…and drawn: the hand's dot is back")
    }

    /// **A drag that moved nothing writes nothing**: a press on a dot lifted without a move.
    func testADragThatMovesNothingWritesNothing() throws {
        let manager = document()
        let session = try select(manager)
        let steps = manager.history.undoStack.count
        let before = figure(manager)
        manager.beginScene3DPoseDrag(joint: Hand.wrist(.left), at: try dot(session, Hand.wrist(.left)))
        manager.endScene3DPoseDrag()
        XCTAssertNil(session.held)
        XCTAssertNil(manager.liveEdit)
        XCTAssertEqual(figure(manager), before)
        XCTAssertEqual(manager.history.undoStack.count, steps, "no step")
    }

    // MARK: - Pins

    /// **Pin a foot, drag the hips down: the foot's dot stays and the hips' goes** (§5.3, Q6) — through the manager.
    /// Pinning is editor state: no undo step, not in the document.
    ///
    /// Mutation: `beginScene3DPoseDrag`'s lane ignoring the editor's pins (`pins: []` in `requestScene3DPicture`)
    /// fails "the pinned foot stays".
    func testAPinnedFootStaysWhileTheHipsAreDraggedDown() throws {
        let manager = document()
        let session = try select(manager)
        let steps = manager.history.undoStack.count
        let left = Mannequin.J.ankle(.left), right = Mannequin.J.ankle(.right)
        manager.selectScene3DJoint(left)
        XCTAssertNotNil(manager.scene3DSelection?.joint?.limb, "a foot can be pinned")
        manager.toggleScene3DPin()
        XCTAssertEqual(manager.scene3DSelection?.pinned, true)
        XCTAssertEqual(session.editor.pins, [.legL])
        XCTAssertEqual(manager.scene3DPinnedJoints, [left], "drawn as a ring")
        XCTAssertEqual(manager.history.undoStack.count, steps, "a pin is not an edit")

        let leftAt = try dot(session, left), rightAt = try dot(session, right)
        let hipsAt = try dot(session, Mannequin.J.pelvis)
        try drag(manager, session, Mannequin.J.pelvis, by: CGVector(dx: 0, dy: 20))
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "the drag is one step")
        XCTAssertGreaterThan(try dot(session, Mannequin.J.pelvis).y, hipsAt.y + 10, "the hips went down")
        let leftNow = try dot(session, left)
        XCTAssertLessThan(hypot(leftNow.x - leftAt.x, leftNow.y - leftAt.y), 0.5, "the pinned foot stays")
        XCTAssertGreaterThan(try dot(session, right).y, rightAt.y + 10, "the free foot went with the hips")

        XCTAssertEqual(session.editor.joint, Mannequin.J.pelvis, "a drag selects the joint it moved")
        manager.selectScene3DJoint(left)
        manager.toggleScene3DPin()
        XCTAssertEqual(session.editor.pins, [], "a second tap lets it go")
    }

    // MARK: - Sliders

    /// **A joint slider sets its angle exactly, clamped to the box, and is one undo step** (§5.3's exact angles): the
    /// elbow shows Bend and Twist (its Side is fixed); a Bend past its limit stops at 150°.
    ///
    /// Mutation: `setting(_:to:)` without the clamp fails "stops at the box".
    func testAJointSliderClampsToItsBoxAndIsOneUndoStep() throws {
        let manager = document()
        _ = try select(manager)
        let elbow = Mannequin.J.elbow(.right)
        let before = try XCTUnwrap(figure(manager))
        let steps = manager.history.undoStack.count
        manager.selectScene3DJoint(elbow)
        let info = try XCTUnwrap(manager.scene3DSelection?.joint)
        XCTAssertEqual(info.title, "Right elbow")
        XCTAssertEqual(info.axes.map(\.name), [.bend, .twist], "only its free angles")
        XCTAssertNil(manager.scene3DSelection?.curls, "curls are a hand's")

        manager.beginScene3DSlider()
        manager.setScene3DJointAngle(.bend, to: 90)
        XCTAssertEqual(figure(manager), before, "nothing written while the slider moves")
        XCTAssertEqual(manager.scene3DSelection?.joint?.axes.first?.value, 90, "the bar reads the held value")
        manager.setScene3DJointAngle(.bend, to: 400)
        manager.endScene3DSlider()
        XCTAssertEqual(figure(manager)?.pose[elbow]?.bend, 150, "stops at the box")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one step for the slider")
        manager.undo()
        XCTAssertEqual(figure(manager), before)
    }

    // MARK: - Presets, hands and Reset

    /// **A pose preset, a hand preset, a curl and Reset Pose are one undo step each**; a preset sets every body joint
    /// and keeps the hands; a hand preset with a hand's dot tapped changes that hand only; Reset Pose is the new
    /// figure's pose; a preset already in place writes nothing.
    ///
    /// Mutation: `applying(_ preset:)` leaving the joints the preset does not name as they were fails "every body
    /// joint"; `applying(_:to:)` ignoring the side fails "that hand only".
    func testPresetsHandsAndResetAreOneStepEach() throws {
        let manager = document()
        _ = try select(manager)
        let steps = manager.history.undoStack.count
        let fresh = try XCTUnwrap(figure(manager))
        let skeleton = fresh.skeleton

        manager.selectScene3DJoint(Mannequin.J.elbow(.left))
        manager.beginScene3DSlider()
        manager.setScene3DJointAngle(.twist, to: 40)
        manager.endScene3DSlider()
        manager.applyScene3DPosePreset(.sit)
        let sat = try XCTUnwrap(figure(manager))
        for joint in skeleton.joints where joint.role?.isFinger != true {
            XCTAssertEqual(sat.pose[joint.name] ?? .zero, Mannequin.PosePreset.sit.angles[joint.name] ?? .zero,
                           "every body joint takes the preset: \(joint.name)")
        }
        for joint in skeleton.joints where joint.role?.isFinger == true {
            XCTAssertEqual(sat.pose[joint.name], fresh.pose[joint.name], "the hands keep their shape: \(joint.name)")
        }
        XCTAssertEqual(manager.history.undoStack.count, steps + 2)
        manager.applyScene3DPosePreset(.sit)
        XCTAssertEqual(manager.history.undoStack.count, steps + 2, "a preset already in place writes nothing")

        manager.selectScene3DJoint(Hand.wrist(.left))
        XCTAssertEqual(manager.scene3DSelection?.joint?.hand, .left)
        manager.applyScene3DHandPreset(.fist)
        let fist = try XCTUnwrap(figure(manager))
        XCTAssertEqual(fist.curls(.left), [1, 1, 1, 1, 1], "the tapped hand closed")
        XCTAssertEqual(fist.curls(.right), sat.curls(.right), "that hand only")
        XCTAssertEqual(manager.scene3DSelection?.curls ?? [], [1, 1, 1, 1, 1], "the curl sliders read it")
        manager.beginScene3DSlider()
        manager.setScene3DCurl(.index, to: 0)
        manager.endScene3DSlider()
        XCTAssertEqual(figure(manager)?.curls(.left), [1, 0, 1, 1, 1], "a curl slider moves one finger: point")
        XCTAssertEqual(manager.history.undoStack.count, steps + 4)

        manager.resetScene3DPose()
        XCTAssertEqual(figure(manager)?.pose, Scene3DFigure.defaultPose, "Reset Pose: the new figure's pose")
        XCTAssertEqual(manager.history.undoStack.count, steps + 5)
        manager.undo()
        XCTAssertEqual(figure(manager)?.curls(.left), [1, 0, 1, 1, 1], "one Undo takes Reset back")
    }

    /// **The figure's pose numbers**: a slider on a free pelvis spans ±180°, a knee shows Bend only; presets and Reset
    /// stand the figure on the floor where it is (FIGURE_3D §2 ruling 14); joint titles read as the artist says them.
    func testTheFiguresPoseNumbers() throws {
        var figure = Scene3DFigure(id: Engine3D.NodeID("fig1"))
        figure.placement.position = Engine3D.Vec3(0.4, -0.3, 0.2)
        XCTAssertEqual(figure.applying(.walk).placement.position, Engine3D.Vec3(0.4, 0, 0.2))
        XCTAssertEqual(figure.resettingPose().placement.position, Engine3D.Vec3(0.4, 0, 0.2))
        let pelvis = try XCTUnwrap(Scene3DJointInfo(Mannequin.J.pelvis, of: figure))
        XCTAssertEqual(pelvis.axes.map(\.range), [-180 ... 180, -180 ... 180, -180 ... 180])
        XCTAssertEqual(pelvis.title, "Hips")
        XCTAssertEqual(try XCTUnwrap(Scene3DJointInfo(Mannequin.J.knee(.left), of: figure)).axes.map(\.name), [.bend])
        XCTAssertEqual(Scene3DJointInfo.title(Hand.wrist(.left)), "Left hand")
        XCTAssertNil(Scene3DJointInfo(Hand.joint(.index, 1, .left), of: figure), "a finger has no dot")
        let round = figure.posing(figure.poseAngles, placement: figure.placement)
        XCTAssertEqual(round, figure, "angles out and back are the same figure")
    }

    // MARK: - Leaving

    /// **Leaving mid-drag lands what was drawn** (§4.1's settle): one step, the figure the lane last solved.
    func testLeavingMidDragLandsWhatWasDrawn() throws {
        let manager = document()
        let session = try select(manager)
        let steps = manager.history.undoStack.count
        let hand = Hand.wrist(.left), at = try dot(session, hand)
        manager.beginScene3DPoseDrag(joint: hand, at: at)
        manager.moveScene3DPoseDrag(to: CGPoint(x: at.x + 30, y: at.y - 30))
        waitUntil("the lane answered") { session.solved != nil && !session.lane.isBusy }
        let drawn = try XCTUnwrap(session.solved?.figure)
        manager.leaveScene3D(.deselect)
        XCTAssertEqual(figure(manager), drawn, "the drawn pose is written")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1)
        XCTAssertNil(manager.liveEdit)
    }
}
