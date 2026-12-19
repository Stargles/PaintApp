import XCTest
import UIKit

/// **The Move tool's two modes on a 3D layer** — FIGURE_3D.md §5.8 items 2–5 (owner, Dec 7): the gizmo (axis arrows,
/// rings, centre) in Move and Rotate, the rings round a tapped joint in Pose (Q16), and Mirror (Q15).
///
/// The oracles are geometric and independent of the code under test: a drag between the projections of two known
/// points of an axis moves the object by their distance; the centre's root lands under the finger; a ring turns the
/// figure's front on screen by the angle the finger swept; a joint ring's angle moves the child as a turn about the
/// drawn axis does (`ω × r`); a mirrored figure's joints are its partners' reflections.
@MainActor
final class Scene3DGizmoLogicTests: XCTestCase {

    private let canvas = Engine3D.CanvasSize(width: 960, height: 720)

    /// The shot a new 3D layer has, turned a little so no axis points at the eye.
    private var camera: Engine3D.Camera {
        var c = Scene3DLayer().camera
        c.yaw = 30
        c.pitch = 20
        return c
    }

    private func point(_ v: Engine3D.Vec3, _ camera: Engine3D.Camera) throws -> CGPoint {
        let p = try XCTUnwrap(camera.project(v, canvas: canvas), "PREMISE: in front of the eye")
        return CGPoint(x: CGFloat(p.point.x), y: CGFloat(p.point.y))
    }

    private func world(_ figure: Scene3DFigure) -> [String: Engine3D.Vec3] {
        let skeleton = figure.skeleton
        let model = skeleton.forwardKinematics(skeleton.clamped(figure.poseAngles))
        var out: [String: Engine3D.Vec3] = [:]
        for (i, joint) in skeleton.joints.enumerated() {
            out[joint.name] = figure.placement.matrix.transformPoint(model[i].transformPoint(.zero))
        }
        return out
    }

    private func assertNear(_ a: Engine3D.Vec3, _ b: Engine3D.Vec3, _ accuracy: Float, _ message: String,
                            line: UInt = #line) {
        XCTAssertLessThan(Engine3D.length(a - b), accuracy, "\(message): \(a) vs \(b)", line: line)
    }

    // MARK: - Move and Rotate: the gizmo

    /// **An arrow moves the object along its axis, under the finger** (§5.8 item 3): a drag from where one point of
    /// the X axis is drawn to where another is moves the root by exactly their distance, along X only.
    func testAnArrowSlidesTheObjectAlongItsAxisUnderTheFinger() throws {
        let start = Engine3D.Placement(position: Engine3D.Vec3(0.2, 0, -0.1), yaw: 15)
        for axis in 0..<3 {
            var unit = Engine3D.Vec3(0, 0, 0)
            unit[axis] = 1
            let from = try point(start.position + unit * 0.3, camera)
            let now = try point(start.position + unit * 0.7, camera)
            let moved = Scene3DGizmo.moved(start, along: axis, through: start.position, from: from, to: now,
                                           camera: camera, canvas: canvas)
            assertNear(moved.position, start.position + unit * 0.4, 1e-3, "axis \(axis) moved by the finger's travel")
            XCTAssertEqual(moved.yaw, start.yaw, "an arrow never turns it")
        }
    }

    /// **The centre moves the object in the plane facing the view** (§5.8 item 3): the root lands under the finger,
    /// at the depth it had.
    func testTheCentreCarriesTheRootUnderTheFinger() throws {
        let start = Engine3D.Placement(position: Engine3D.Vec3(0.1, 0.2, 0.3))
        let from = try point(start.position, camera)
        let now = CGPoint(x: from.x + 120, y: from.y - 45)
        let slid = Scene3DGizmo.slid(start, through: start.position, from: from, to: now, camera: camera,
                                     canvas: canvas)
        let landed = try point(slid.position, camera)
        XCTAssertEqual(landed.x, now.x, accuracy: 0.05)
        XCTAssertEqual(landed.y, now.y, accuracy: 0.05)
        let depth = { (p: Engine3D.Vec3) in self.camera.viewMatrix.transformPoint(p).z }
        XCTAssertEqual(depth(slid.position), depth(start.position), accuracy: 1e-4, "…at its own depth")
    }

    /// **A ring turns the object the way the finger sweeps round it** (§5.8 item 3): looking down on it (Y toward the
    /// eye), a quarter turn swept anticlockwise turns the figure's front on screen a quarter turn anticlockwise; seen
    /// from below (Y away), the same sweep still turns what the artist sees the way the finger went.
    func testARingTurnsTheObjectAsTheFingerSweeps() throws {
        for pitch: Float in [70, -70] {
            var view = camera
            view.pitch = pitch
            var figure = Scene3DFigure(id: Engine3D.NodeID("fig1"))
            figure.placement = Engine3D.Placement(position: .zero, yaw: 10)
            let start = figure.placement
            let basis = try XCTUnwrap(Scene3DGizmo.object(figure, camera: view, canvas: canvas))
            let toward = try XCTUnwrap(basis.axes[.turnY]).z
            XCTAssertEqual(abs(toward), 1, accuracy: 0.4, "PREMISE: Y is (nearly) along the line of sight")
            let centre = basis.origin
            let from = CGPoint(x: centre.x + 50, y: centre.y), now = CGPoint(x: centre.x, y: centre.y - 50)
            let swept = Scene3DGizmo.swept(from: from, to: now, around: centre)
            XCTAssertEqual(swept, 90, accuracy: 1e-3, "right to up on screen is a quarter turn anticlockwise")
            let turned = Scene3DGizmo.turned(start, about: 1, by: Scene3DGizmo.turn(swept: swept, towardEye: toward),
                                             around: basis.anchor)
            func front(_ p: Engine3D.Placement) throws -> Double {
                let a = try point(p.position, view)
                let b = try point(p.matrix.transformPoint(Engine3D.Vec3(0, 0, 0.5)), view)
                return atan2(-Double(b.y - a.y), Double(b.x - a.x))
            }
            var seen = (try front(turned) - front(start)) * 180 / .pi
            seen -= 360 * (seen / 360).rounded()
            XCTAssertEqual(seen, 90, accuracy: 8, "pitch \(pitch): the front turned on screen as the finger swept")
        }
    }

    /// **The numbers read back nearest the last** (`Quat.yawPitchRoll(nearest:)`, shared with the free view): a ring
    /// turned on past a whole turn keeps counting rather than jumping back, so a key eases the short way.
    func testARingsTurnReadsBackNearTheLastNumbers() {
        let start = Engine3D.Placement(position: .zero, yaw: 350, pitch: 5, roll: -3)
        let turned = Scene3DGizmo.turned(start, about: 1, by: 20, around: Engine3D.Vec3(0.3, 1, 0))
        XCTAssertEqual(turned.position.y, 0, accuracy: 1e-5, "a turn about Y through a point keeps the height")
        XCTAssertEqual(turned.yaw, 370, accuracy: 1e-2, "past a whole turn, not back to 10")
        XCTAssertEqual(turned.pitch, 5, accuracy: 0.5)
        let q = Engine3D.Quat.yawPitchRoll(turned.yaw, turned.pitch, turned.roll)
        let expected = Engine3D.Quat(axis: Engine3D.Vec3(0, 1, 0), degrees: 20)
            * Engine3D.Quat.yawPitchRoll(start.yaw, start.pitch, start.roll)
        assertNear(q.rotate(Engine3D.Vec3(1, 2, 3)), expected.rotate(Engine3D.Vec3(1, 2, 3)), 1e-3,
                   "the numbers are the turn")
    }

    /// **The sweep is the short way, step by step** (a drag sums its steps, so it can go round more than once).
    func testTheSweepIsTheShortWay() {
        let c = CGPoint(x: 10, y: 10)
        XCTAssertEqual(Scene3DGizmo.swept(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 10, y: 20), around: c), -90,
                       accuracy: 1e-3, "right to down on screen is clockwise")
        XCTAssertEqual(Scene3DGizmo.swept(from: CGPoint(x: 0, y: 9), to: CGPoint(x: 0, y: 11), around: c), 11.42,
                       accuracy: 0.05, "across the left, the short way (no 360 jump)")
    }

    /// **What the gizmo draws and what a press takes** (§5.8 item 3): three arrows, three rings and the centre at
    /// the root; the centre wins its disc; the nearest shape within reach wins elsewhere; nothing far off; an arrow
    /// pointing at the eye is neither drawn nor taken; while a drag holds a handle only that one is drawn.
    func testTheGizmoDrawsAndPicksItsHandles() throws {
        let basis = try XCTUnwrap(Scene3DGizmo.object(Scene3DFigure(id: Engine3D.NodeID("fig1")), camera: camera,
                                                      canvas: canvas))
        let shapes = Scene3DGizmo.shapes(basis, unit: 1)
        XCTAssertEqual(Set(shapes.map(\.handle)), [.moveX, .moveY, .moveZ, .turnX, .turnY, .turnZ, .centre])
        let o = basis.origin
        XCTAssertEqual(Scene3DGizmo.handle(at: CGPoint(x: o.x + 3, y: o.y - 2), in: basis, unit: 1, reach: 22)?.0,
                       .centre)
        for handle in [Scene3DGizmo.Handle.moveX, .moveY, .moveZ] {
            let shaft = try XCTUnwrap(shapes.first { $0.handle == handle }?.points)
            let tip = shaft[1]
            XCTAssertEqual(Scene3DGizmo.handle(at: CGPoint(x: tip.x + 4, y: tip.y), in: basis, unit: 1, reach: 22)?.0,
                           handle, "the tip of \(handle) takes it")
        }
        let ring = try XCTUnwrap(shapes.first { $0.handle == .turnY }?.points)
        let onRing = ring[ring.count / 3]
        let picked = Scene3DGizmo.handle(at: onRing, in: basis, unit: 1, reach: 22)
        XCTAssertEqual(picked?.1 ?? 99, 0, accuracy: 0.5, "a point on a ring is on some handle")
        XCTAssertNil(Scene3DGizmo.handle(at: CGPoint(x: o.x + 300, y: o.y + 300), in: basis, unit: 1, reach: 22))
        // Twice the zoom on screen: half as many canvas points per screen point, the handles half as big on canvas.
        let half = Scene3DGizmo.shapes(basis, unit: 0.5).first { $0.handle == .moveX }!.points[1]
        let full = shapes.first { $0.handle == .moveX }!.points[1]
        XCTAssertEqual(hypot(half.x - o.x, half.y - o.y) * 2, hypot(full.x - o.x, full.y - o.y), accuracy: 1e-3,
                       "a fixed size on screen")

        var front = Scene3DLayer().camera
        (front.yaw, front.pitch) = (0, 0)
        let facing = try XCTUnwrap(Scene3DGizmo.object(Scene3DFigure(id: Engine3D.NodeID("fig1")), camera: front,
                                                       canvas: canvas))
        XCTAssertFalse(Scene3DGizmo.shapes(facing, unit: 1).contains { $0.handle == .moveZ },
                       "Z points at the eye from the front: no arrow to grab")

        var held = basis
        held.held = .turnX
        XCTAssertEqual(Scene3DGizmo.shapes(held, unit: 1).map(\.handle), [.turnX], "a drag shows its own handle")
    }

    // MARK: - Pose: a tapped joint's rings (Q16)

    /// **A joint's rings are its free axes, and each turns its angle about the axis it is drawn round** (§5.8 item
    /// 4): the elbow (a hinge with a twist) has Bend and Twist and no Side; the shoulder all three. A small turn of
    /// a ring's angle moves a joint below it by `ω × r` about the drawn axis; the angle stops at its box.
    func testAJointsRingsTurnItsAnglesAboutTheDrawnAxes() throws {
        var figure = Scene3DFigure(id: Engine3D.NodeID("fig1"))
        figure.placement = Engine3D.Placement(position: Engine3D.Vec3(0.1, 0, 0.2), yaw: 25)
        let elbow = try XCTUnwrap(Scene3DGizmo.joint("lowerArmL", of: figure, camera: camera, canvas: canvas))
        XCTAssertEqual(Set(elbow.handles), [.bend, .twist], "the elbow's box fixes Side")
        let shoulder = try XCTUnwrap(Scene3DGizmo.joint("upperArmL", of: figure, camera: camera, canvas: canvas))
        XCTAssertEqual(Set(shoulder.handles), [.bend, .side, .twist])
        let skeleton = figure.skeleton
        let worldFromView = camera.worldMatrix

        for (joint, ring) in [("upperArmL", Scene3DGizmo.Handle.bend), ("upperArmL", .side), ("lowerArmL", .twist)] {
            let basis = try XCTUnwrap(Scene3DGizmo.joint(joint, of: figure, camera: camera, canvas: canvas))
            let axis = Engine3D.normalize(worldFromView.transformDirection(try XCTUnwrap(basis.axes[ring])))
            let index = try XCTUnwrap(skeleton.index(named: joint))
            let start = skeleton.clamped(figure.poseAngles)[index]
            let before = world(figure)
            let pivot = try XCTUnwrap(before[joint])
            // The joint below it farthest from the axis (a twist leaves the bone's own line where it is).
            let below = skeleton.joints.indices.filter { j in
                var p = skeleton.joints[j].parent
                while let q = p, q != index { p = skeleton.joints[q].parent }
                return p == index
            }.map { skeleton.joints[$0].name }
            let child = try XCTUnwrap(below.max { a, b in
                Engine3D.length(Engine3D.cross(axis, before[a]! - pivot)) < Engine3D.length(Engine3D.cross(axis, before[b]! - pivot))
            })
            let delta: Float = 0.5
            let turned = Scene3DGizmo.turned(figure, joint: joint, ring, by: delta, from: start)
            let moved = try XCTUnwrap(world(turned)[child]) - before[child]!
            let expected = Engine3D.cross(axis, before[child]! - pivot) * Engine3D.radians(delta)
            XCTAssertGreaterThan(Engine3D.length(expected), 1e-4, "PREMISE: \(child) is off the \(ring) axis")
            assertNear(moved, expected, Engine3D.length(expected) * 0.05, "\(joint) \(ring) turns about its ring")
        }
        let elbowIndex = try XCTUnwrap(skeleton.index(named: "lowerArmL"))
        let start = skeleton.clamped(figure.poseAngles)[elbowIndex]
        let bent = Scene3DGizmo.turned(figure, joint: "lowerArmL", .bend, by: 400, from: start)
        XCTAssertEqual(bent.pose["lowerArmL"]?.bend ?? 0, 150, accuracy: 1e-3, "the ring stops at the box")
    }

    // MARK: - Mirror (Q15)

    /// **Mirror in Pose flips the pose left to right** (Q15's recommendation): with the figure at the origin facing
    /// +Z, every joint lands where its partner was, reflected across the figure's middle; twice is the pose again.
    func testMirrorInPoseFlipsThePoseLeftToRight() throws {
        var figure = Scene3DFigure(id: Engine3D.NodeID("fig1")).applying(.walk)
        figure.pose["lowerArmL"] = Engine3D.JointAngles(bend: 80, side: 0, twist: 30)
        figure.pose["upperArmR"] = Engine3D.JointAngles(bend: 20, side: 40, twist: -15)
        figure.pose["spine"] = Engine3D.JointAngles(bend: 5, side: 12, twist: 20)
        let mirrored = figure.mirroredPose()
        XCTAssertNotEqual(mirrored.pose, figure.pose, "PREMISE: an asymmetric pose")
        let names = Set(figure.skeleton.joints.map(\.name))
        let before = world(figure), after = world(mirrored)
        for (name, p) in after {
            let q = try XCTUnwrap(before[Scene3DFigure.partner(name, in: names)])
            assertNear(p, Engine3D.Vec3(-q.x, q.y, q.z), 1e-3, "\(name) is its partner reflected")
        }
        XCTAssertEqual(mirrored.placement, figure.placement, "Pose keeps where it stands and faces")
        XCTAssertEqual(mirrored.mirroredPose().pose, figure.pose, "twice is the pose again")
    }

    /// **Mirror in Move and Rotate reflects the whole figure across the middle of the shot** (Q15): where it stands,
    /// which way it faces and its pose — every joint is its partner's reflection across the plane through the shot's
    /// pivot holding its line of sight and its up.
    func testMirrorInMoveReflectsTheFigureAcrossTheShot() throws {
        var figure = Scene3DFigure(id: Engine3D.NodeID("fig1"), placement:
            Engine3D.Placement(position: Engine3D.Vec3(0.7, 0.1, 0.3), yaw: 35, pitch: 8, roll: -6))
        figure.pose["lowerArmL"] = Engine3D.JointAngles(bend: 80, side: 0, twist: 30)
        let shot = camera
        let normal = Engine3D.normalize(shot.worldMatrix.transformDirection(Engine3D.Vec3(1, 0, 0)))
        func reflect(_ p: Engine3D.Vec3) -> Engine3D.Vec3 {
            p - 2 * Engine3D.dot(p - shot.pivot, normal) * normal
        }
        let mirrored = figure.mirrored(across: shot)
        let names = Set(figure.skeleton.joints.map(\.name))
        let before = world(figure), after = world(mirrored)
        for (name, p) in after {
            let q = try XCTUnwrap(before[Scene3DFigure.partner(name, in: names)])
            assertNear(p, reflect(q), 2e-3, "\(name) is its partner's reflection across the shot")
        }
    }

    // MARK: - In the session (CanvasManager)

    private let documentCanvas = CGSize(width: 480, height: 360)

    /// A document with one 3D layer (a standing figure), active, and a budget of its own for the session; Move on it,
    /// and the first picture landed.
    private func session() throws -> (CanvasManager, Scene3DSession) {
        let manager = CanvasManager()
        manager.canvasSize = documentCanvas
        XCTAssertTrue(manager.addScene3DLayer(), "PREMISE: a 3D layer is added")
        manager.scene3DBudget = MemoryBudget(totalBytes: 1 << 30)
        manager.toggleMove()
        waitUntil("the session and its first picture") { manager.scene3DSession != nil && manager.scene3DShown != nil }
        let session = try XCTUnwrap(manager.scene3DSession, "Move on a 3D layer selects its figure")
        waitUntil("the lane is idle") { !session.lane.isBusy }
        return (manager, session)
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

    private func figure(_ manager: CanvasManager) -> Scene3DFigure? {
        manager.layers.first { $0.kind == .scene3D }?.layerScene3D?.figures.first
    }

    /// **The mode switch** (§5.8 item 2): Move and Rotate is the default and draws the gizmo, no dots; Pose draws the
    /// dots, no gizmo, and a tapped joint's rings — its free axes; back in Move and Rotate the joint is let go.
    ///
    /// Mutations: the lane drawing the gizmo in both modes, or the dots in both, fails the first two waits.
    func testTheModeSwitchShowsTheGizmoOrTheDotsAndRings() throws {
        let (manager, session) = try session()
        XCTAssertEqual(manager.scene3DSelection?.mode, .moveRotate, "Move and Rotate is the default")
        waitUntil("the gizmo, and no dots") {
            manager.scene3DShown?.handles?.axes[.moveX] != nil && manager.scene3DShown?.dots.isEmpty == true
        }
        manager.setScene3DMode(.pose)
        XCTAssertEqual(manager.scene3DSelection?.mode, .pose)
        waitUntil("the dots, and no gizmo") {
            manager.scene3DShown?.handles == nil && manager.scene3DShown?.dots.isEmpty == false
        }
        manager.selectScene3DJoint("upperArmL")
        waitUntil("the shoulder's three rings") {
            manager.scene3DShown?.handles.map { Set($0.handles) } == [.bend, .side, .twist]
        }
        XCTAssertNil(manager.scene3DGrab(at: CGPoint(x: -500, y: -500), unit: 1), "nothing far off")
        manager.setScene3DMode(.moveRotate)
        XCTAssertNil(session.editor.joint, "the joint is let go")
        waitUntil("the gizmo again") { manager.scene3DShown?.handles?.axes[.moveX] != nil }
    }

    /// **An arrow's drag is one held gesture and one undo step** (§5.8 item 3): the press takes the arrow, the moves
    /// hold the figure without writing, only the dragged handle is drawn meanwhile, and the lift writes *move 3D
    /// object* once; the figure moved along X only; one Undo puts it back.
    ///
    /// Mutations: writing on every move fails the step count; `scene3DGrab` ignoring the handles fails the first
    /// assertion.
    func testAnArrowsDragIsOneUndoStep() throws {
        let (manager, session) = try session()
        waitUntil("the gizmo") { manager.scene3DShown?.handles?.axes[.moveX] != nil }
        let basis = try XCTUnwrap(session.handles)
        let start = try XCTUnwrap(figure(manager))
        let grab = try XCTUnwrap(Scene3DGizmo.grabPoint(.moveX, in: basis, unit: 1))
        XCTAssertEqual(manager.scene3DGrab(at: grab, unit: 1), .handle(.moveX), "the press takes the arrow")
        let steps = manager.history.undoStack.count
        let (dx, dy) = (grab.x - basis.origin.x, grab.y - basis.origin.y)
        manager.beginScene3DGrab(.handle(.moveX), at: grab)
        guard case .scene3D(let held)? = manager.liveEdit else { return XCTFail("a gizmo drag is a held 3D gesture") }
        XCTAssertEqual(held.gesture, .move)
        manager.moveScene3DGrab(to: CGPoint(x: grab.x + dx * 0.2, y: grab.y + dy * 0.2))
        manager.moveScene3DGrab(to: CGPoint(x: grab.x + dx * 0.5, y: grab.y + dy * 0.5))
        XCTAssertEqual(figure(manager), start, "nothing is written while the finger is down")
        waitUntil("only the arrow in hand is drawn") { manager.scene3DShown?.handles?.held == .moveX }
        manager.endScene3DGrab()
        XCTAssertNil(manager.liveEdit, "the lift ends the hold")
        let moved = try XCTUnwrap(figure(manager))
        XCTAssertGreaterThan(moved.placement.position.x, start.placement.position.x + 0.01, "it slid out along X")
        XCTAssertEqual(moved.placement.position.y, start.placement.position.y, accuracy: 1e-5, "…along X only")
        XCTAssertEqual(moved.placement.position.z, start.placement.position.z, accuracy: 1e-5)
        XCTAssertEqual(moved.pose, start.pose, "an arrow never poses")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one undo step")
        XCTAssertEqual(manager.history.undoStack.last?.label, .scene3DMoveObject)
        waitUntil("every handle again") { manager.scene3DShown?.handles?.held == nil }
        manager.undo()
        XCTAssertEqual(figure(manager), start, "one Undo puts it back")
    }

    /// **A ring's drag turns the object about its axis** (§5.8 item 3), where it stands kept: a quarter turn swept
    /// round the Y ring turns its yaw a quarter turn — one *move 3D object* step.
    func testARingsDragTurnsTheObject() throws {
        let (manager, session) = try session()
        waitUntil("the gizmo") { manager.scene3DShown?.handles?.axes[.turnY] != nil }
        let basis = try XCTUnwrap(session.handles)
        let start = try XCTUnwrap(figure(manager))
        let grab = try XCTUnwrap(Scene3DGizmo.grabPoint(.turnY, in: basis, unit: 1))
        XCTAssertEqual(manager.scene3DGrab(at: grab, unit: 1), .handle(.turnY))
        let o = basis.origin
        let (rx, ry) = (grab.x - o.x, grab.y - o.y)
        manager.beginScene3DGrab(.handle(.turnY), at: grab)
        // A quarter turn round the root, in steps (a drag sums its sweep).
        for step in 1...9 {
            let t = CGFloat(step) / 9 * .pi / 2
            manager.moveScene3DGrab(to: CGPoint(x: o.x + rx * cos(t) + ry * sin(t), y: o.y - rx * sin(t) + ry * cos(t)))
        }
        manager.endScene3DGrab()
        let turned = try XCTUnwrap(figure(manager))
        XCTAssertEqual(abs(turned.placement.yaw - start.placement.yaw), 90, accuracy: 0.5, "a quarter turn about Y")
        XCTAssertLessThan(Engine3D.length(Scene3DGizmo.root(of: turned) - Scene3DGizmo.root(of: start)), 1e-4,
                          "about the ring's centre, the hips, which stay where they are")
        XCTAssertEqual(manager.history.undoStack.last?.label, .scene3DMoveObject)
    }

    /// **A joint's ring turns that angle alone, one *pose figure* step** (§5.8 item 4, Q16): in Pose, the tapped
    /// shoulder's Bend ring dragged round changes its Bend and nothing else of the pose; where it stands is kept.
    func testAJointsRingIsOnePoseStep() throws {
        let (manager, session) = try session()
        manager.setScene3DMode(.pose)
        manager.selectScene3DJoint("upperArmL")
        waitUntil("the shoulder's rings") { manager.scene3DShown?.handles?.axes[.bend] != nil && !session.lane.isBusy }
        let basis = try XCTUnwrap(session.handles)
        let start = try XCTUnwrap(figure(manager))
        let grab = try XCTUnwrap(Scene3DGizmo.grabPoint(.bend, in: basis, unit: 1))
        let steps = manager.history.undoStack.count
        manager.beginScene3DGrab(.handle(.bend), at: grab)
        let o = basis.origin
        let (rx, ry) = (grab.x - o.x, grab.y - o.y)
        for step in 1...6 {
            let t = CGFloat(step) / 6 * .pi / 6
            manager.moveScene3DGrab(to: CGPoint(x: o.x + rx * cos(t) + ry * sin(t), y: o.y - rx * sin(t) + ry * cos(t)))
        }
        manager.endScene3DGrab()
        let posed = try XCTUnwrap(figure(manager))
        XCTAssertNotEqual(posed.pose["upperArmL"]?.bend ?? 0, start.pose["upperArmL"]?.bend ?? 0, "the Bend turned")
        XCTAssertEqual(posed.pose["upperArmL"]?.side ?? 0, start.pose["upperArmL"]?.side ?? 0, "…not the Side")
        XCTAssertEqual(posed.pose["upperArmL"]?.twist ?? 0, start.pose["upperArmL"]?.twist ?? 0, "…nor the Twist")
        var others = posed.pose, before = start.pose
        others["upperArmL"] = nil
        before["upperArmL"] = nil
        XCTAssertEqual(others, before, "no other joint moved")
        XCTAssertEqual(posed.placement, start.placement)
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one undo step")
        XCTAssertEqual(manager.history.undoStack.last?.label, .scene3DPose)
    }

    /// **Mirror is one undo step in either mode** (Q15): in Move and Rotate the figure is its reflection across the
    /// shot; in Pose only its pose flips.
    func testMirrorIsOneStepInEitherMode() throws {
        let (manager, _) = try session()
        var placed = try XCTUnwrap(figure(manager))
        placed.placement.position.x += 0.4
        placed.placement.yaw = 25
        placed.pose["lowerArmL"] = Engine3D.JointAngles(bend: 70, side: 0, twist: 20)
        manager.writeScene3DFigure(placed)
        let shot = try XCTUnwrap(manager.scene3DShot)
        let steps = manager.history.undoStack.count
        manager.mirrorScene3DFigure()
        XCTAssertEqual(figure(manager), placed.mirrored(across: shot), "Move and Rotate: mirrored across the shot")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1)
        manager.setScene3DMode(.pose)
        let across = try XCTUnwrap(figure(manager))
        manager.mirrorScene3DFigure()
        XCTAssertEqual(figure(manager), across.mirroredPose(), "Pose: the pose flipped, where it stands kept")
        XCTAssertEqual(manager.history.undoStack.count, steps + 2)
        manager.undo()
        manager.undo()
        XCTAssertEqual(figure(manager), placed, "two Undos, back where it was")
    }
}
