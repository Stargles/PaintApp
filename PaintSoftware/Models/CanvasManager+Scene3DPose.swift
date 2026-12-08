import CoreGraphics
import Foundation

/// **Posing a selected figure** — FIGURE_3D.md §5.3 (A3; owner Q5–Q7): its joint dots, a dot's drag (IK, pins held),
/// the pose and hand presets with a curl slider a finger, and Reset Pose. (The joint sliders are gone: owner, Dec 7.)
///
/// **Main writes numbers only** (§4.5): a drag sends the finger's canvas point and the lane solves and renders
/// (`Scene3DLiveEngine.holding`); a curl slider holds clamped numbers and the lane renders them. **Every edit is one
/// undo step**: a drag or a curl writes the figure once, at its lift, as the artist last saw it; a preset or Reset
/// Pose writes it once. An edit that changes nothing writes nothing.
extension CanvasManager {

    /// How far from a dot a touch still takes it, in screen points (Puppet's pins' reach, §5.3).
    static let scene3DDotReach: CGFloat = Scene3DGizmo.reach

    // MARK: - The dots

    /// The dot nearest `point` (canvas points) within `reach` canvas points, from the picture on screen; nil while no
    /// figure is selected, a pose is still being written, or on empty canvas.
    func scene3DDot(at point: CGPoint, reach: CGFloat) -> String? {
        guard let session = scene3DSession, session.held == nil else { return nil }
        return session.dots
            .map { ($0.joint, hypot($0.point.x - point.x, $0.point.y - point.y)) }
            .filter { $0.1 <= reach }
            .min { $0.1 < $1.1 }?.0
    }

    /// The pinned hands' and feet's joints, as the dots draw them (hollow rings).
    var scene3DPinnedJoints: Set<String> {
        guard let session = scene3DSession, let figure = scene3DFigure else { return [] }
        let rig = Engine3D.Rig(figure.skeleton)
        return Set(session.editor.pins.compactMap { rig.chain($0).map { figure.skeleton.joints[$0.effector].name } })
    }

    /// **A tap on a dot** (§5.3): that joint is the one Pin and the hand's presets act on. Nil lets the joint go.
    func selectScene3DJoint(_ joint: String?) {
        guard let session = scene3DSession, session.editor.joint != joint else { return }
        session.editor.joint = joint
        publishScene3DSelection()
        // Its rings (Pose; Q16) are worked out with the next picture, on the lane.
        requestScene3DPicture()
    }

    /// **Pin** (§5.3, Q6): the selected hand or foot stays where it is in the world while a drag moves the rest; a
    /// second tap lets it go. Editor state — never saved, never an undo step.
    func toggleScene3DPin() {
        guard let session = scene3DSession, let limb = scene3DSelection?.joint?.limb else { return }
        if session.editor.pins.contains(limb) { session.editor.pins.remove(limb) } else { session.editor.pins.insert(limb) }
        publishScene3DSelection()
        onScene3DPictureMoved?()
    }

    // MARK: - A dot's drag

    /// The finger went down on `joint`'s dot at `point` (canvas points) and moved past the slop.
    func beginScene3DPoseDrag(joint: String, at point: CGPoint) {
        guard let session = scene3DSession, session.held == nil else { return }
        session.held = .drag(Scene3DPoseDrag(id: UUID(), joint: joint, start: point, now: point))
        session.solved = nil
        if session.editor.joint != joint {
            session.editor.joint = joint
            publishScene3DSelection()
        }
        beginLiveEdit(.scene3D(HeldScene3D(layerID: session.layerID, gesture: .pose)))
    }

    /// The finger is at `point`: main writes it, and the lane solves and draws (latest wins).
    func moveScene3DPoseDrag(to point: CGPoint) {
        guard let session = scene3DSession, case .drag(var drag)? = session.held, !drag.lifted, drag.now != point
        else { return }
        drag.now = point
        drag.moves += 1
        session.held = .drag(drag)
        requestScene3DPicture()
    }

    /// The finger lifted: the figure the lane solved for the last move is written, one undo step — now if that
    /// answer is in, else when it lands (`landScene3DDragIfLifted`).
    func endScene3DPoseDrag() {
        guard let session = scene3DSession, case .drag(var drag)? = session.held else { return }
        drag.lifted = true
        session.held = .drag(drag)
        landScene3DDragIfLifted(session)
    }

    /// A lifted drag whose last move the lane has answered lands now.
    func landScene3DDragIfLifted(_ session: Scene3DSession) {
        guard case .drag(let drag)? = session.held, drag.lifted else { return }
        if drag.moves == 0 { return finishScene3DHeld(session, writing: nil) }
        guard let solved = session.solved, solved.drag == drag.id, solved.moves == drag.moves else { return }
        finishScene3DHeld(session, writing: solved.figure)
    }

    // MARK: - The curl sliders

    /// A curl slider went down: the figure as it stands is held, so each change is drawn without a write.
    func beginScene3DSlider() {
        guard let session = scene3DSession, session.held == nil, let figure = scene3DFigure else { return }
        session.held = .figure(figure)
        beginLiveEdit(.scene3D(HeldScene3D(layerID: session.layerID, gesture: .pose)))
    }

    /// **A curl slider** (Q7): one finger of the selected hand, 0 open to 1 closed.
    func setScene3DCurl(_ finger: Hand.Finger, to curl: Float) {
        guard let side = scene3DSelection?.joint?.hand, let figure = scene3DHeldOrDocumentFigure else { return }
        holdScene3DFigure(figure.curling(finger, side, to: curl))
    }

    /// The slider lifted: the figure it holds is written, one undo step.
    func endScene3DSlider() {
        guard let session = scene3DSession, case .figure(let figure)? = session.held else { return }
        finishScene3DHeld(session, writing: figure)
    }

    // MARK: - Presets and Reset Pose

    /// **A pose preset** (§5.3): one undo step.
    func applyScene3DPosePreset(_ preset: Mannequin.PosePreset) {
        scene3DFigure.map { writeScene3DFigure($0.applying(preset)) }
    }

    /// **A hand preset** (§5.3) on the selected hand, or on both when no hand's dot is selected: one undo step.
    func applyScene3DHandPreset(_ preset: Hand.Preset) {
        scene3DFigure.map { writeScene3DFigure($0.applying(preset, to: scene3DSelection?.joint?.hand)) }
    }

    /// **Reset Pose** (§5.3): one undo step.
    func resetScene3DPose() {
        scene3DFigure.map { writeScene3DFigure($0.resettingPose()) }
    }

    // MARK: - Settling

    /// **Settle a held pose on leaving** (§4.1): a drag lands as the lane last drew it, a curl as it holds.
    func settleScene3DPose(_ session: Scene3DSession) {
        if session.handleDrag != nil { return endScene3DHandleDrag() }
        switch session.held {
        case .drag(let drag)?:
            finishScene3DHeld(session, writing: session.solved.flatMap { $0.drag == drag.id ? $0.figure : nil })
        case .figure(let figure)?:
            finishScene3DHeld(session, writing: figure)
        case nil:
            break
        }
    }

    // MARK: - Private

    /// The selected figure as the document holds it.
    var scene3DFigure: Scene3DFigure? {
        guard let session = scene3DSession else { return nil }
        return scene3DAtPlayhead(layerID: session.layerID)?.figures.first { $0.id == session.editor.figure }
    }

    /// The figure a slider holds, or the document's.
    private var scene3DHeldOrDocumentFigure: Scene3DFigure? {
        if case .figure(let held)? = scene3DSession?.held { return held }
        return scene3DFigure
    }

    /// One tick of a slider: the figure is held and drawn; nothing is written.
    func holdScene3DFigure(_ figure: Scene3DFigure) {
        guard let session = scene3DSession, case .figure(let held)? = session.held, held != figure else { return }
        session.held = .figure(figure)
        publishScene3DSelection()
        requestScene3DPicture()
    }

    /// The gesture is over: `figure` (if any) is written under `label`, the hold let go.
    func finishScene3DHeld(_ session: Scene3DSession, writing figure: Scene3DFigure?,
                           label: HistoryActionLabel = .scene3DPose) {
        session.held = nil
        session.solved = nil
        if let figure { writeScene3DFigure(figure, label: label) }
        if case .scene3D? = liveEdit { endLiveEdit() }
        publishScene3DSelection()
        onScene3DPictureMoved?()
    }

    /// **The one write** of an edit to the selected figure — a pose, a gizmo's move or turn, a Mirror: it becomes
    /// `figure`, one undo step under `label`, or nothing when it is the figure already there.
    func writeScene3DFigure(_ figure: Scene3DFigure, label: HistoryActionLabel = .scene3DPose) {
        guard let session = scene3DSession, var shown = scene3DAtPlayhead(layerID: session.layerID),
              let index = shown.figures.firstIndex(where: { $0.id == figure.id }),
              shown.figures[index] != figure else { return }
        shown.figures[index] = figure
        // Keyed like a Move (§6): only the channels this pose changed key, each by its own arm.
        writeScene3D(shown, layerID: session.layerID, label: label)
        publishScene3DSelection()
        requestScene3DPicture()
    }
}
