import CoreGraphics
import Foundation

/// **A handle's drag as main holds it** (§5.8): the handle, where the finger went down and last was (canvas points),
/// the sweep a ring has summed, and the figure, the handles' world point and canvas point and the axis's lean toward
/// the eye the drag began with — every move is worked out from these, so it never drifts.
struct Scene3DHandleDrag {
    let handle: Scene3DGizmo.Handle
    let start: CGPoint
    var last: CGPoint
    var swept: Float = 0
    let figure: Scene3DFigure
    let anchor: Engine3D.Vec3
    let origin: CGPoint
    let towardEye: Float
}

/// **The Move tool's two modes on a 3D layer** — FIGURE_3D.md §5.8 items 2–5 (owner, Dec 7): Move and Rotate's gizmo,
/// Pose's rings round a tapped joint (Q16) and Mirror (Q15).
///
/// **Main writes numbers only** (§4.5): a handle's drag is closed-form maths on the figure it began from
/// (`Scene3DGizmo`), held as a figure the lane draws in place of the document's (as a curl slider's is); **the lift
/// writes it once, one undo step** — *move 3D object* for the gizmo, *pose figure* for a joint's ring.
extension CanvasManager {

    /// **The bar's segmented control** (§5.8 item 2). The tapped joint is let go; nothing while a drag holds.
    func setScene3DMode(_ mode: Scene3DMode) {
        guard let session = scene3DSession, session.held == nil, session.editor.mode != mode else { return }
        session.editor.mode = mode
        session.editor.joint = nil
        session.handles = nil
        session.dots = []
        publishScene3DSelection()
        requestScene3DPicture()
    }

    // MARK: - What a press takes

    /// **What a press at `point` takes** (canvas points; `unit` canvas points to a screen point): the nearest of the
    /// picture's handles and, in Pose, its dots, within reach (22 pt, §5.3). Nil while a pose is being written.
    func scene3DGrab(at point: CGPoint, unit: CGFloat) -> Scene3DGrab? {
        guard let session = scene3DSession, session.held == nil else { return nil }
        let handle = session.handles.flatMap {
            Scene3DGizmo.handle(at: point, in: $0, unit: unit, reach: Self.scene3DDotReach)
        }
        if handle?.0 == .centre { return .handle(.centre) }
        let dot = session.dots
            .map { ($0.joint, hypot($0.point.x - point.x, $0.point.y - point.y)) }
            .filter { $0.1 <= Self.scene3DDotReach * unit }
            .min { $0.1 < $1.1 }
        switch (handle, dot) {
        case let (h?, d?): return d.1 <= h.1 ? .joint(d.0) : .handle(h.0)
        case let (h?, nil): return .handle(h.0)
        case let (nil, d?): return .joint(d.0)
        case (nil, nil): return nil
        }
    }

    /// A tap on what a press took: a dot selects its joint (and shows its rings); a handle does nothing.
    func scene3DGrabTapped(_ grab: Scene3DGrab) {
        if case .joint(let joint) = grab { selectScene3DJoint(joint) }
    }

    /// The finger went down on `grab` at `point` and moved past the slop.
    func beginScene3DGrab(_ grab: Scene3DGrab, at point: CGPoint) {
        switch grab {
        case .joint(let joint): beginScene3DPoseDrag(joint: joint, at: point)
        case .handle(let handle): beginScene3DHandleDrag(handle, at: point)
        }
    }

    func moveScene3DGrab(to point: CGPoint) {
        if scene3DSession?.handleDrag != nil { moveScene3DHandleDrag(to: point) } else { moveScene3DPoseDrag(to: point) }
    }

    func endScene3DGrab() {
        if scene3DSession?.handleDrag != nil { endScene3DHandleDrag() } else { endScene3DPoseDrag() }
    }

    // MARK: - A handle's drag

    /// The finger went down on `handle` at `point`: the figure as it stands is held, and only that handle is drawn.
    func beginScene3DHandleDrag(_ handle: Scene3DGizmo.Handle, at point: CGPoint) {
        guard let session = scene3DSession, session.held == nil, let basis = session.handles,
              let axis = basis.axes[handle], let figure = scene3DFigure,
              handle.worldAxis != nil || handle == .centre || session.editor.joint != nil else { return }
        session.handleDrag = Scene3DHandleDrag(handle: handle, start: point, last: point, figure: figure,
                                               anchor: basis.anchor, origin: basis.origin, towardEye: axis.z)
        session.editor.handle = handle
        session.held = .figure(figure)
        let gesture: HeldScene3D.Gesture = handle.worldAxis == nil && handle != .centre ? .pose : .move
        beginLiveEdit(.scene3D(HeldScene3D(layerID: session.layerID, gesture: gesture)))
        requestScene3DPicture()
    }

    /// The finger is at `point`: the figure the handle makes of the one the drag began from is held and drawn.
    func moveScene3DHandleDrag(to point: CGPoint) {
        guard let session = scene3DSession, var drag = session.handleDrag, drag.last != point,
              let canvas = scene3DCanvas else { return }
        let camera = session.editor.freeView
        var figure = drag.figure
        if drag.handle.isRing {
            drag.swept += Scene3DGizmo.swept(from: drag.last, to: point, around: drag.origin)
        }
        let turn = Scene3DGizmo.turn(swept: drag.swept, towardEye: drag.towardEye)
        switch drag.handle {
        case .moveX, .moveY, .moveZ:
            figure.placement = Scene3DGizmo.moved(drag.figure.placement, along: drag.handle.worldAxis!,
                                                  through: drag.anchor, from: drag.start, to: point, camera: camera,
                                                  canvas: canvas)
        case .centre:
            figure.placement = Scene3DGizmo.slid(drag.figure.placement, through: drag.anchor, from: drag.start,
                                                 to: point, camera: camera, canvas: canvas)
        case .turnX, .turnY, .turnZ:
            figure.placement = Scene3DGizmo.turned(drag.figure.placement, about: drag.handle.worldAxis!, by: turn,
                                                   around: drag.anchor)
        case .bend, .side, .twist:
            guard let joint = session.editor.joint, let index = drag.figure.skeleton.index(named: joint) else { return }
            let start = drag.figure.skeleton.clamped(drag.figure.poseAngles)[index]
            figure = Scene3DGizmo.turned(drag.figure, joint: joint, drag.handle, by: turn, from: start)
        }
        drag.last = point
        session.handleDrag = drag
        holdScene3DFigure(figure)
    }

    /// The finger lifted: the held figure is written, one undo step (*move 3D object*, or *pose figure* for a joint's
    /// ring); a drag that moved nothing writes nothing.
    func endScene3DHandleDrag() {
        guard let session = scene3DSession, let drag = session.handleDrag else { return }
        session.handleDrag = nil
        session.editor.handle = nil
        guard case .figure(let figure)? = session.held else { return }
        let label: HistoryActionLabel = drag.handle.worldAxis == nil && drag.handle != .centre
            ? .scene3DPose : .scene3DMoveObject
        finishScene3DHeld(session, writing: figure, label: label)
        requestScene3DPicture()
    }

    // MARK: - Mirror (Q15)

    /// **Mirror** (Q15's recommendation): in Pose the pose flips left to right; in Move and Rotate the whole figure
    /// is mirrored across the middle of the shot — where it stands, which way it faces and its pose. One undo step.
    func mirrorScene3DFigure() {
        guard let session = scene3DSession, session.held == nil, let figure = scene3DFigure,
              let shot = scene3DShot else { return }
        if session.editor.mode == .pose {
            writeScene3DFigure(figure.mirroredPose(), label: .scene3DPose)
        } else {
            writeScene3DFigure(figure.mirrored(across: shot), label: .scene3DMoveObject)
        }
    }
}
