import Combine
import XCTest
import UIKit

/// **The 3D layer, Live** — FIGURE_3D.md §10 A2: the free view's gestures, the session Move wakes, its grant
/// returned after **every one of the six leave triggers**, Camera View and Camera to View (one undo step), the live
/// picture on the layer's host, and no session after a launch.
///
/// The oracles are independent of the code: the shot's frame seen from the shot is the canvas rectangle; a grant is
/// read off a budget of the test's own; an undo is read off the document.
@MainActor
final class Scene3DSessionLogicTests: XCTestCase {

    private let canvas = CGSize(width: 96, height: 72)
    private var centre: CGPoint { CGPoint(x: canvas.width / 2, y: canvas.height / 2) }

    /// A document with one 3D layer, active, and a budget of its own for the session.
    private func document() -> (CanvasManager, MemoryBudget) {
        let manager = CanvasManager()
        manager.canvasSize = canvas
        XCTAssertTrue(manager.addScene3DLayer(), "PREMISE: a 3D layer is added")
        let budget = MemoryBudget(totalBytes: 1 << 30)
        manager.scene3DBudget = budget
        return (manager, budget)
    }

    /// Turns the main run loop until `condition` holds (lane landings arrive on main), or fails at `timeout`.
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

    /// Move on the 3D layer, then waits for the session and its first live picture.
    private func select(_ manager: CanvasManager) throws -> Scene3DSession {
        if manager.scene3DSession == nil, !manager.scene3DWakeWanted { manager.toggleMove() }
        waitUntil("the session and its first picture") { manager.scene3DSession != nil && manager.scene3DShown != nil }
        let session = try XCTUnwrap(manager.scene3DSession, "Move on a 3D layer selects its figure")
        waitUntil("the lane is idle") { !session.lane.isBusy }
        return session
    }

    private var layerIndex: (CanvasManager) -> Int {
        { manager in manager.layers.firstIndex { $0.kind == .scene3D }! }
    }

    // MARK: - The free view's gestures

    /// **The CAD orbit, pan and dolly** (§5.4; owner Dec 7: *"viewport-based rotation"*): one finger turns the view
    /// about the pivot on the screen's own axes — across about the screen's up, which stays where it is; down about
    /// the screen's right — over the top with no stop; two fingers slide the pivot with the fingers; a pinch dollies
    /// within its range of the shot. And the shot's frame seen from the shot itself is exactly the canvas rectangle
    /// — the oracle for the dashed frame. (The over-the-top numbers are read on a level view: rolled, a turn about
    /// the screen's right also changes the yaw and roll it reads as.)
    ///
    /// Mutation: the turntable back (`yaw -= dx`) fails "about the screen's up"; a tilt stop fails "over the top".
    func testTheFreeViewsGestures() throws {
        var shot = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 96, height: 72)).camera
        shot.pitch = 50
        shot.roll = 15
        let up = shot.orientation.rotate(Engine3D.Vec3(0, 1, 0)), back = shot.orientation.rotate(Engine3D.Vec3(0, 0, 1))
        let turned = Scene3DFreeView.orbited(shot, by: CGVector(dx: 100, dy: 0))
        let turnedUp = turned.orientation.rotate(Engine3D.Vec3(0, 1, 0))
        XCTAssertEqual(Engine3D.length(turnedUp - up), 0, accuracy: 1e-4, "across turns about the screen's up")
        let turnedBack = turned.orientation.rotate(Engine3D.Vec3(0, 0, 1))
        XCTAssertEqual(acos(min(1, Engine3D.dot(back, turnedBack))) * 180 / .pi, 40, accuracy: 0.05,
                       "100 pt across turns 40°")
        XCTAssertEqual(turned.pivot, shot.pivot, "…about the pivot")
        XCTAssertEqual(turned.distance, shot.distance)

        let right = shot.orientation.rotate(Engine3D.Vec3(1, 0, 0))
        let down = Scene3DFreeView.orbited(shot, by: CGVector(dx: 0, dy: 150))
        XCTAssertEqual(Engine3D.length(down.orientation.rotate(Engine3D.Vec3(1, 0, 0)) - right), 0, accuracy: 1e-4,
                       "down turns about the screen's right")
        var level = shot
        level.roll = 0
        let over = Scene3DFreeView.orbited(level, by: CGVector(dx: 0, dy: 150))
        XCTAssertEqual(over.pitch, level.pitch + 60, accuracy: 0.05, "over the top, with no stop and no jump")
        XCTAssertEqual(over.yaw, level.yaw, accuracy: 0.05)
        XCTAssertEqual(over.roll, 0, accuracy: 0.05)
        var path = level
        for _ in 0..<15 { path = Scene3DFreeView.orbited(path, by: CGVector(dx: 0, dy: 10)) }
        XCTAssertEqual(path.pitch, over.pitch, accuracy: 0.05, "fifteen small drags read the same numbers as one")
        XCTAssertEqual(path.yaw, over.yaw, accuracy: 0.05)

        // Two fingers 10 canvas points right: the figure follows, so the pivot's projection moves 10 points left
        // relative to the view (the pivot itself goes the other way in the camera's right direction).
        let size = Engine3D.CanvasSize(width: 96, height: 72)
        let panned = Scene3DFreeView.panned(shot, by: CGVector(dx: 10, dy: 0), canvasHeight: 72)
        let seen = try XCTUnwrap(panned.project(shot.pivot, canvas: size))
        XCTAssertEqual(seen.point.x, 48 + 10, accuracy: 0.05, "the old pivot is now under the fingers")
        XCTAssertEqual(seen.point.y, 36, accuracy: 0.05)
        XCTAssertEqual(panned.distance, shot.distance)

        let closer = Scene3DFreeView.dollied(shot, scale: 2, shot: shot)
        XCTAssertEqual(closer.distance, shot.distance / 2, accuracy: 1e-4, "fingers apart bring the view closer")
        XCTAssertEqual(Scene3DFreeView.dollied(shot, scale: 1e6, shot: shot).distance,
                       shot.distance * Scene3DFreeView.dollyRange.lowerBound, accuracy: 1e-4, "within its range")

        let frame = try XCTUnwrap(Scene3DFreeView.shotFrame(shot, in: shot, canvas: size))
        for (corner, expected) in zip(frame, [CGPoint(x: 0, y: 0), CGPoint(x: 96, y: 0), CGPoint(x: 96, y: 72),
                                              CGPoint(x: 0, y: 72)]) {
            XCTAssertEqual(corner.x, expected.x, accuracy: 0.01)
            XCTAssertEqual(corner.y, expected.y, accuracy: 0.01)
        }
        let aside = try XCTUnwrap(Scene3DFreeView.shotFrame(shot, in: turned, canvas: size))
        XCTAssertNotEqual(aside.map(\.x), frame.map(\.x), "seen from aside, the frame moves")
    }

    /// **Two fingers turning roll the view about the point between them** (owner Dec 7: *"two fingers also roll the
    /// camera, as they rotate the canvas in Move Canvas"*): the picture turns the way the fingers do, and what was
    /// under them stays under them.
    ///
    /// Mutation: the roll's sign flipped fails "the way the fingers turn"; no slide after the roll fails "stays under
    /// the fingers".
    func testTwoFingersTurningRollTheViewAboutThem() throws {
        let size = Engine3D.CanvasSize(width: 96, height: 72)
        let shot = Scene3DLayer.standingFigure(canvas: size).camera
        let fingers = CGPoint(x: 70, y: 20)
        let ray = shot.ray(through: Engine3D.Vec2(70, 20), canvas: size)
        let under = ray.at(Engine3D.dot(shot.pivot - ray.origin, Engine3D.normalize(shot.pivot - shot.position)) /
                           Engine3D.dot(ray.direction, Engine3D.normalize(shot.pivot - shot.position)))
        let rolled = Scene3DFreeView.navigated(shot, pan: .zero, scale: 1, turn: .pi / 6, around: fingers,
                                               canvas: size, shot: shot)
        XCTAssertEqual(rolled.roll, shot.roll + 30, accuracy: 1e-3, "a 30° turn rolls 30°")
        XCTAssertEqual(rolled.distance, shot.distance, accuracy: 1e-4)
        let seen = try XCTUnwrap(rolled.project(under, canvas: size))
        XCTAssertEqual(seen.point.x, 70, accuracy: 0.05, "what was under the fingers stays under the fingers")
        XCTAssertEqual(seen.point.y, 20, accuracy: 0.05)
        // A point right of the fingers goes down the screen when they turn clockwise (y down).
        let ahead = try XCTUnwrap(shot.project(shot.pivot, canvas: size)).point
        let after = try XCTUnwrap(rolled.project(shot.pivot, canvas: size)).point
        let before = atan2(Double(ahead.y) - 20, Double(ahead.x) - 70), now = atan2(Double(after.y) - 20, Double(after.x) - 70)
        XCTAssertEqual(remainder(now - before, 2 * .pi), .pi / 6, accuracy: 1e-3, "the picture turns the way the fingers turn")
    }

    // MARK: - Entering

    /// **Move on a 3D layer wakes one session with its grant, its figure selected; Move again leaves** (§4.1, §5.8;
    /// owner, Dec 7: *"the 3D session hangs off the Move tool"*). No session before the Move; nothing on an empty 3D
    /// layer; a second Move before the wake lands cancels it, holding nothing; Move comes back to the object last
    /// selected on the layer (Q17), and a tap on another object selects it.
    ///
    /// Mutation: `toggleMove` lifting pixels on a 3D layer fails "Move wakes the session"; dropping the
    /// `scene3DWakeWanted` check fails "a second Move cancels the wake"; a tap that never picks fails "Figure 2".
    func testMoveWakesOneSessionAndMoveAgainLeaves() throws {
        let (manager, budget) = document()
        XCTAssertNil(manager.scene3DSession, "no session until Move")
        manager.toggleMove()
        manager.toggleMove()
        waitUntil("the wake job is done") { !manager.scene3DPickLane.isBusy }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNil(manager.scene3DSession, "a second Move cancels the wake")
        XCTAssertEqual(budget.inFlightBytes, 0, "…and keeps nothing")
        XCTAssertNil(manager.floatingPiece, "a 3D layer lifts no pixels")

        let session = try select(manager)
        XCTAssertEqual(session.grant.bytes, Scene3DLiveEngine.sessionBytes(displayPixels: 96 * 72),
                       "Move wakes the session: one grant for its life, sized by the picture on screen")
        XCTAssertGreaterThanOrEqual(budget.inFlightBytes, session.grant.bytes, "…held while live")
        XCTAssertEqual(manager.scene3DSelection?.figureName, "Figure 1")
        XCTAssertEqual(manager.scene3DSelection?.lookingAround, false, "it starts on the shot")
        XCTAssertEqual(manager.scene3DShown?.layerID, manager.layers[layerIndex(manager)].id)
        XCTAssertTrue(manager.heldHostLayerIndices.contains(layerIndex(manager)),
                      "the layer's host draws the live picture, at its place in the stack")

        // A second figure, then a tap on it: selected, the session the same one.
        XCTAssertTrue(manager.addScene3DFigure())
        XCTAssertEqual(manager.scene3DSelection?.figureName, "Figure 2", "the figure just added is selected")
        manager.selectScene3DObject(Engine3D.NodeID("fig1"))
        XCTAssertEqual(manager.scene3DSelection?.figureName, "Figure 1")
        let view = session.editor.freeView
        let chest = try XCTUnwrap(view.project(Engine3D.Vec3(Scene3DLayer.figureSpacing, 1.2, 0),
                                               canvas: Engine3D.CanvasSize(width: 96, height: 72)))
        manager.scene3DTapped(at: CGPoint(x: CGFloat(chest.point.x), y: CGFloat(chest.point.y)))
        waitUntil("the tap picks Figure 2") { manager.scene3DSelection?.figureName == "Figure 2" }
        XCTAssertTrue(manager.scene3DSession === session, "a tap selects; it never leaves")

        manager.toggleMove()
        XCTAssertNil(manager.scene3DSession, "Move again leaves")
        waitUntil("the grant is returned") { budget.inFlightBytes == 0 }
        _ = try select(manager)
        XCTAssertEqual(manager.scene3DSelection?.figureName, "Figure 2", "Move comes back to the last selected")
        manager.leaveScene3D(.deselect)

        let empty = CanvasManager()
        empty.canvasSize = canvas
        XCTAssertTrue(empty.addScene3DLayer(standingFigure: false))
        empty.toggleMove()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertNil(empty.scene3DSession, "an empty 3D layer wakes nothing")
        XCTAssertFalse(empty.scene3DWakeWanted)
    }

    func testAToolChangeCancelsAnUnfinishedMove() {
        let (manager, budget) = document()
        manager.toggleMove()
        XCTAssertTrue(manager.scene3DWakeWanted)
        manager.selectedTool = .eraser
        waitUntil("Move admission completes") { !manager.scene3DPickLane.isBusy }
        XCTAssertFalse(manager.scene3DWakeWanted)
        XCTAssertNil(manager.scene3DSession, "an older Move cannot take the canvas from the eraser")
        XCTAssertEqual(budget.inFlightBytes, 0)
    }

    func testUndoingAddFigureSelectsASurvivingObjectOrEndsMove() throws {
        let manager = CanvasManager()
        manager.canvasSize = canvas
        XCTAssertTrue(manager.addScene3DLayer(standingFigure: false))
        XCTAssertTrue(manager.addScene3DFigure())
        _ = try select(manager)
        XCTAssertTrue(manager.addScene3DFigure())
        manager.leaveScene3D(.deselect)
        let session = try select(manager)
        XCTAssertEqual(session.editor.figure.rawValue, "fig2", "Move remembers the figure Add selected")
        manager.undo()
        XCTAssertEqual(session.editor.figure.rawValue, "fig1")
        XCTAssertEqual(manager.scene3DFigure?.id.rawValue, "fig1", "the remaining figure is editable")
        manager.undo()
        XCTAssertNil(manager.scene3DSession, "Undo left an empty layer")
        XCTAssertNil(manager.scene3DSelection)
    }

    // MARK: - Leaving

    /// **Every one of the six leave triggers returns the session's grant** (§4.1, §12) — each driven through the
    /// entry point the artist's action reaches: Done, Move again, choosing another layer, picking a
    /// drawing tool, Play, and the app going to the background. A tap on empty paper is not one (owner, Dec 7:
    /// *"tapping the screen must not exit the 3D session — Done does that"*).
    ///
    /// Mutation: dropping `session.grant.release()` from `leaveScene3D` leaves the grant held after every trigger;
    /// a tap that leaves fails "a tap on empty paper never leaves".
    func testEveryLeaveTriggerReturnsTheGrant() throws {
        let triggers: [(String, (CanvasManager) -> Void)] = [
            ("Done", { $0.leaveScene3D(.deselect) }),
            ("Move again", { $0.toggleMove() }),
            ("choosing another layer", { manager in _ = manager.addLayer() }),
            ("picking a drawing tool", { $0.selectedTool = .eraser }),
            ("Play", { manager in
                manager.play()
                manager.stopPlayback()
            }),
            ("the background", { $0.leaveScene3D(.background) }),
        ]
        XCTAssertEqual(Set(triggers.map(\.0)).count, Scene3DLeave.allCases.count, "PREMISE: every trigger is driven")
        for (name, trigger) in triggers {
            let (manager, budget) = document()
            let session = try select(manager)
            XCTAssertGreaterThan(budget.inFlightBytes, 0, "\(name): PREMISE: the grant is held")
            trigger(manager)
            waitUntil("\(name): the session goes") { manager.scene3DSession == nil }
            XCTAssertNil(manager.scene3DSelection, "\(name): the bar goes")
            XCTAssertFalse(session.lane.isBusy, "\(name): the lane is cancelled")
            waitUntil("\(name): the grant is returned") { budget.inFlightBytes == 0 }
            XCTAssertEqual(budget.inFlightBytes, 0, "\(name): nothing of the engine is held")
        }
        let (manager, budget) = document()
        let session = try select(manager)
        manager.scene3DTapped(at: CGPoint(x: 1, y: 1))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(manager.scene3DSession === session, "a tap on empty paper never leaves")
        XCTAssertNotNil(manager.scene3DSelection, "…the bar stays")
        XCTAssertGreaterThan(budget.inFlightBytes, 0, "…and the grant is held")
    }

    /// **The first orbit's hold is paid for before the finger moves** — the tap that selects the figure warms
    /// `mirrorLiveEdit` (the first read of a hold: 4–6 ms of the Swift runtime's one-time type work on main in a Debug
    /// simulator, the first orbit's begin and end, MEASURED Dec 7) on its worker, before the session exists. The
    /// load-independent half of "the first orbit of a fresh process has no main span over 4 ms"; the wall-clock half
    /// is `Scene3DOrbitBench`'s, opt-in.
    ///
    /// Mutation: dropping the `LiveEditState.warmMirror` call from `toggleScene3DSession`'s wake job fails it.
    func testTheTapThatSelectsWarmsTheOrbitsHoldOffMain() throws {
        let (manager, _) = document()
        LiveEditState.mirrorWarmed = false
        manager.toggleMove()
        XCTAssertNil(manager.scene3DSession, "PREMISE: the session comes from the wake's landing, not the Move")
        _ = try select(manager)
        XCTAssertTrue(LiveEditState.mirrorWarmed, "the hold's first read was paid on the pick's worker")
    }

    /// **An orbit wakes the editor at its edges only, however long it runs** — the load-independent half of A2's
    /// scheduler trace (FIGURE_3D.md §10; SCHEDULER rule 1). Each `objectWillChange` is a SwiftUI pass over the whole
    /// editor on main; an orbit sends one as it begins, one as the badge comes up, one as it ends — none per finger
    /// report and none per picture landing, so the cost on main does not grow with the orbit or the frame rate.
    /// The manager is observed before the session, as the editor's is: the first read of a fresh manager's
    /// `objectWillChange` builds its publisher (74–229 ms in a Debug simulator), which in the app is paid when the
    /// editor opens — the "cold first orbit" a bench that skipped it measured.
    ///
    /// Nor does an orbit touch the document: no thumbnail regeneration is queued and nothing is marked edited, so the
    /// timeline's debounced thumbnail flush — main-thread work — never lands inside one.
    ///
    /// Mutation: sending `objectWillChange` on every `setScene3DShown` (not only on the first and last picture)
    /// makes the count grow with the landings.
    func testAnOrbitWakesTheEditorOnlyAtItsEdges() throws {
        let (manager, _) = document()
        var sends = 0
        let observer = manager.objectWillChange.sink { _ in sends += 1 }
        defer { observer.cancel() }
        let session = try select(manager)
        let landedBefore = session.lane.landedCount
        var edits = 0
        let edited = manager.documentEdited.sink { edits += 1 }
        defer { edited.cancel() }
        _ = manager.takePendingThumbnailRegens()
        sends = 0

        manager.beginScene3DOrbit()
        for _ in 0..<40 {
            manager.orbitScene3D(by: CGVector(dx: 2, dy: 0.3))
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        waitUntil("pictures land while the finger moves") { session.lane.landedCount - landedBefore >= 2 }
        manager.endScene3DOrbit()
        waitUntil("the lane settles") { !session.lane.isBusy }

        XCTAssertGreaterThanOrEqual(session.lane.landedCount - landedBefore, 2, "PREMISE: pictures landed mid-orbit")
        XCTAssertEqual(manager.scene3DSelection?.lookingAround, true, "PREMISE: the badge is up")
        XCTAssertLessThanOrEqual(sends, 3, "begin, the badge, end — nothing per report or per picture (\(sends))")
        XCTAssertGreaterThanOrEqual(sends, 2, "PREMISE: the edges are published (\(sends))")
        XCTAssertEqual(manager.takePendingThumbnailRegens(), [], "an orbit queues no thumbnail")
        XCTAssertEqual(edits, 0, "an orbit edits nothing")
    }

    // MARK: - The free view and the shot

    /// **An orbit moves the free view only; Camera to View is one undo step; one Undo restores the shot** (§5.4,
    /// Q3). The orbit holds `HeldEdit.scene3D` for its length and records nothing; Done after looking around
    /// shows the shot as it was, at once.
    ///
    /// Mutation: writing the free view into the layer's camera on every orbit step fails the "shot unchanged" and
    /// "no undo step" assertions; `scene3DCameraToView` outside `withStructureUndo` fails the undo.
    func testAnOrbitMovesOnlyTheFreeViewAndCameraToViewIsOneUndoStep() throws {
        let (manager, _) = document()
        let shot = try XCTUnwrap(manager.layers[layerIndex(manager)].layerScene3D?.camera)
        let session = try select(manager)
        let steps = manager.history.undoStack.count
        let before = try XCTUnwrap(manager.scene3DShown?.image)

        manager.beginScene3DOrbit()
        guard case .scene3D(let held)? = manager.liveEdit else { return XCTFail("an orbit is a held 3D gesture") }
        XCTAssertEqual(held.gesture, .orbit)
        manager.orbitScene3D(by: CGVector(dx: 60, dy: 0))
        manager.orbitScene3D(by: CGVector(dx: 60, dy: 20))
        manager.endScene3DOrbit()
        XCTAssertNil(manager.liveEdit, "the lift ends the hold")
        let orbited = Scene3DFreeView.orbited(Scene3DFreeView.orbited(shot, by: CGVector(dx: 60, dy: 0)),
                                              by: CGVector(dx: 60, dy: 20))
        XCTAssertEqual(session.editor.freeView.yaw, orbited.yaw, accuracy: 1e-3, "the free view turned")
        XCTAssertEqual(session.editor.freeView.pitch, orbited.pitch, accuracy: 1e-3)
        XCTAssertNotEqual(orbited.yaw, shot.yaw, "PREMISE: the orbit turned it")
        XCTAssertEqual(manager.layers[layerIndex(manager)].layerScene3D?.camera, shot, "the shot did not")
        XCTAssertEqual(manager.history.undoStack.count, steps, "looking around is not an edit")
        XCTAssertEqual(manager.scene3DSelection?.lookingAround, true, "the badge is up")
        waitUntil("the new angle is drawn live") { manager.scene3DShown?.image !== before && !session.lane.isBusy }
        XCTAssertNotNil(manager.scene3DShown?.shotFrame, "the shot's frame is dashed over the view")

        manager.scene3DCameraView()
        XCTAssertEqual(session.editor.freeView, shot, "Camera View snaps back")
        XCTAssertEqual(manager.scene3DSelection?.lookingAround, false)
        manager.orbitScene3D(by: CGVector(dx: 120, dy: 0))
        let view = session.editor.freeView

        manager.scene3DCameraToView()
        XCTAssertEqual(manager.layers[layerIndex(manager)].layerScene3D?.camera, view, "the shot is the view")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one undo step")
        guard manager.history.undoStack.count == steps + 1 else { return }   // nothing to undo: stop here, red
        XCTAssertEqual(manager.scene3DSelection?.lookingAround, false, "the badge goes")

        manager.undo()
        XCTAssertEqual(manager.layers[layerIndex(manager)].layerScene3D?.camera, shot, "one Undo restores the shot")
        XCTAssertNotNil(manager.scene3DSession, "…and the figure stays selected")
        XCTAssertEqual(manager.scene3DSelection?.lookingAround, true, "…looking around again")
        manager.redo()
        XCTAssertEqual(manager.layers[layerIndex(manager)].layerScene3D?.camera, view)
    }

    /// **Two fingers pan and pinch the free view, not the canvas** (Q4), and are one held gesture.
    func testTwoFingersPanAndPinchTheFreeView() throws {
        let (manager, _) = document()
        let session = try select(manager)
        let shot = session.editor.freeView
        let viewTransform = String(describing: manager.viewTransform)
        manager.beginScene3DNavigation()
        guard case .scene3D(let held)? = manager.liveEdit else { return XCTFail("a pair is a held 3D gesture") }
        XCTAssertEqual(held.gesture, .navigate)
        XCTAssertTrue(manager.navigateScene3D(pan: CGVector(dx: 10, dy: 0), scale: 2, turn: 0, around: centre),
                      "the pair moved the free view — what the flight recorder's audit counts as answered")
        XCTAssertFalse(manager.navigateScene3D(pan: CGVector(dx: 10, dy: 0), scale: 2, turn: 0, around: centre),
                       "the same place again moves nothing, and is not counted as an answer")
        manager.endScene3DNavigation()
        XCTAssertNotEqual(session.editor.freeView.pivot, shot.pivot, "the pair panned")
        XCTAssertEqual(session.editor.freeView.distance, shot.distance / 2, accuracy: 1e-3, "the pinch dollied")
        XCTAssertEqual(String(describing: manager.viewTransform), viewTransform, "the canvas did not move")
        XCTAssertNil(manager.liveEdit)
    }

    /// **Done shows the shot as it was; after Camera to View the live picture stays until the new shot's own
    /// picture is in the table** (§4.1 step 2, rule 10) — never a blank layer between.
    func testLeavingLeavesTheShotsPictureBehind() throws {
        let (manager, _) = document()
        _ = try select(manager)
        manager.orbitScene3D(by: CGVector(dx: 90, dy: 0))
        manager.leaveScene3D(.deselect)
        XCTAssertNil(manager.scene3DShown, "looking around, Done drops the view at once: the shot's picture is up")

        _ = try select(manager)
        manager.orbitScene3D(by: CGVector(dx: 90, dy: 0))
        waitUntil("the new angle is drawn live") { manager.scene3DSession.map { !$0.lane.isBusy } ?? false }
        manager.scene3DCameraToView()
        manager.leaveScene3D(.deselect)
        let request = try XCTUnwrap(manager.scene3DRequest(forLayerAt: layerIndex(manager), atFrame: manager.currentFrame))
        let key = try XCTUnwrap(Scene3DPictures.key(of: request))
        if manager.scene3DPictures.storedPicture(key) == nil {
            XCTAssertNotNil(manager.scene3DShown, "the live picture stays while the new shot is drawn")
        }
        waitUntil("the new shot's picture lands") { manager.scene3DShown == nil }
        XCTAssertNotNil(manager.scene3DPictures.storedPicture(key), "the new angle is in the table")
    }

    /// **No session after a launch** (§12): a saved document reopens offloaded, and the free view is not saved.
    func testNoSessionAfterALaunch() throws {
        let (manager, _) = document()
        _ = try select(manager)
        manager.orbitScene3D(by: CGVector(dx: 90, dy: 0))
        let shot = manager.layers[layerIndex(manager)].layerScene3D
        let url = ProjectStore.createNewProjectURL(name: "Scene3DSession")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = expectation(description: "saved")
        ProjectStore.save(manager, to: url) { _ in saved.fulfill() }
        wait(for: [saved], timeout: 30)
        let opened = try XCTUnwrap(ProjectStore.load(from: url))
        XCTAssertNil(opened.scene3DSession, "a document opens with the engine offloaded")
        XCTAssertNil(opened.scene3DSelection)
        XCTAssertNil(opened.scene3DShown)
        XCTAssertEqual(opened.layers.first { $0.kind == .scene3D }?.layerScene3D, shot,
                       "the shot is saved, the free view is not")
        manager.leaveScene3D(.deselect)
    }

    // MARK: - The left rail (owner, Dec 7)

    /// **The dolly zoom keeps the subject's size** (owner, Dec 7: *"change focal length and camera distance
    /// together"*): a point on the pivot's plane lands where it did while lens and distance change together; up is a
    /// longer lens; the lens stays within its range.
    ///
    /// Mutation: `dollyZoomed` setting the lens alone (no `withLens`) fails "the subject keeps its size".
    func testTheDollyZoomKeepsTheSubjectsSize() throws {
        let size = Engine3D.CanvasSize(width: 96, height: 72)
        let shot = Scene3DLayer.standingFigure(canvas: size).camera
        let up = shot.orientation.rotate(Engine3D.Vec3(0, 1, 0))
        let head = shot.pivot + up * (shot.distance * shot.halfHeightPerDistance * 0.6)
        let before = try XCTUnwrap(shot.project(head, canvas: size)).point
        let longer = Scene3DFreeView.dollyZoomed(shot, by: -CGFloat(Scene3DFreeView.dollyPointsPerE))
        XCTAssertEqual(longer.lens, min(shot.lens * exp(1), Scene3DFreeView.lensRange.upperBound), accuracy: 1e-3,
                       "a finger up one e-fold lengthens the lens")
        XCTAssertGreaterThan(longer.distance, shot.distance, "…and the camera backs away")
        let after = try XCTUnwrap(longer.project(head, canvas: size)).point
        XCTAssertEqual(after.x, before.x, accuracy: 0.01, "the subject keeps its size")
        XCTAssertEqual(after.y, before.y, accuracy: 0.01)
        XCTAssertEqual(Scene3DFreeView.dollyZoomed(shot, by: 10_000).lens, Scene3DFreeView.lensRange.lowerBound)
        XCTAssertEqual(Scene3DFreeView.dollyZoomed(shot, by: -10_000).lens, Scene3DFreeView.lensRange.upperBound)
    }

    /// **Infinite focal length and the six cardinal views** (owner, Dec 7): orthographic keeps the pivot's plane where
    /// it was and toggles back; Front looks at the figure's face (+Z), Top straight down, each about the pivot at the
    /// same distance and lens.
    ///
    /// Mutation: a cardinal table with Front and Back swapped fails "Front looks from +Z".
    func testOrthographicAndTheCardinalViews() throws {
        let size = Engine3D.CanvasSize(width: 96, height: 72)
        var shot = Scene3DLayer.standingFigure(canvas: size).camera
        shot.roll = 20
        let ortho = Scene3DFreeView.togglingOrthographic(shot)
        XCTAssertEqual(ortho.projection, .orthographic)
        let up = shot.orientation.rotate(Engine3D.Vec3(0, 1, 0))
        let edge = shot.pivot + up * (shot.distance * shot.halfHeightPerDistance * 0.5)
        let p = try XCTUnwrap(shot.project(edge, canvas: size)).point, q = try XCTUnwrap(ortho.project(edge, canvas: size)).point
        XCTAssertEqual(p.x, q.x, accuracy: 0.01, "the pivot's plane keeps its size")
        XCTAssertEqual(p.y, q.y, accuracy: 0.01)
        XCTAssertEqual(Scene3DFreeView.togglingOrthographic(ortho), shot, "and back")

        let backs: [Scene3DFreeView.Cardinal: Engine3D.Vec3] = [
            .front: Engine3D.Vec3(0, 0, 1), .back: Engine3D.Vec3(0, 0, -1), .right: Engine3D.Vec3(1, 0, 0),
            .left: Engine3D.Vec3(-1, 0, 0), .top: Engine3D.Vec3(0, 1, 0), .bottom: Engine3D.Vec3(0, -1, 0)]
        for side in Scene3DFreeView.Cardinal.allCases {
            let view = Scene3DFreeView.looking(shot, from: side)
            let eye = Engine3D.normalize(view.position - view.pivot)
            XCTAssertEqual(Engine3D.length(eye - backs[side]!), 0, accuracy: 1e-4,
                           "\(side) looks from \(backs[side]!) (Front looks from +Z, the figure's face)")
            XCTAssertEqual(view.roll, 0)
            XCTAssertEqual(view.pivot, shot.pivot)
            XCTAssertEqual(view.distance, shot.distance)
            XCTAssertEqual(view.lens, shot.lens)
        }
    }

    /// **The camera gizmo is a pyramid at the shot's eye** (owner, Dec 7): seen from aside, eleven segments — four
    /// base edges, four to the eye, the up triangle — and four of them meet where the shot's eye projects; an
    /// orthographic shot is a box (fifteen). On the shot itself the live picture draws none.
    ///
    /// Mutation: the side edges drawn from the base's centre instead of the eye fails "meet at the eye".
    func testTheCameraGizmoIsAPyramidAtTheShotsEye() throws {
        let size = Engine3D.CanvasSize(width: 96, height: 72)
        let shot = Scene3DLayer.standingFigure(canvas: size).camera
        var aside = Scene3DFreeView.orbited(shot, by: CGVector(dx: 120, dy: 40))
        aside.distance *= 2.5
        let segments = Scene3DFreeView.cameraGizmo(shot, in: aside, canvas: size)
        XCTAssertEqual(segments.count, 11)
        let eye = try XCTUnwrap(aside.project(shot.position, canvas: size)).point
        let atEye = segments.filter { hypot($0.0.x - CGFloat(eye.x), $0.0.y - CGFloat(eye.y)) < 0.01 }
        XCTAssertEqual(atEye.count, 4, "the four side edges meet at the eye")
        XCTAssertEqual(Scene3DFreeView.cameraGizmo(Scene3DFreeView.togglingOrthographic(shot), in: aside, canvas: size).count, 15)

        let (manager, _) = document()
        let session = try select(manager)
        XCTAssertEqual(manager.scene3DShown?.cameraGizmo.count, 0, "on the shot, no gizmo")
        manager.beginScene3DOrbit()
        manager.orbitScene3D(by: CGVector(dx: 150, dy: 0))
        manager.endScene3DOrbit()
        waitUntil("the picture from aside") { (manager.scene3DShown?.cameraGizmo.count ?? 0) > 0 && !session.lane.isBusy }
    }

    /// **The rail's controls move the free view and are held like an orbit** (owner, Dec 7): the dolly zoom is one
    /// held gesture whose lens reaches the bar only at its lift (a tick publishes nothing); ∞ and a cardinal view move
    /// the free view, never the shot, and write no undo step.
    ///
    /// Mutation: `dollyZoomScene3D` publishing each tick fails "nothing published while held".
    func testTheRailMovesTheFreeViewOnly() throws {
        let (manager, _) = document()
        let session = try select(manager)
        let shot = session.editor.freeView, steps = manager.history.undoStack.count
        XCTAssertEqual(manager.scene3DSelection?.lens, shot.lens)
        manager.beginScene3DDollyZoom()
        guard case .scene3D(let held)? = manager.liveEdit else { return XCTFail("the dolly zoom is a held 3D gesture") }
        XCTAssertEqual(held.gesture, .navigate)
        var published = 0
        let watch = manager.$scene3DSelection.dropFirst().sink { _ in published += 1 }
        manager.dollyZoomScene3D(by: -40)
        manager.dollyZoomScene3D(by: -80)
        XCTAssertEqual(published, 0, "nothing published while held")
        manager.endScene3DDollyZoom()
        watch.cancel()
        XCTAssertNil(manager.liveEdit)
        XCTAssertEqual(manager.scene3DSelection?.lens ?? 0, session.editor.freeView.lens, accuracy: 1e-3)
        XCTAssertGreaterThan(session.editor.freeView.lens, shot.lens, "up lengthened the lens")
        manager.toggleScene3DOrthographic()
        XCTAssertEqual(session.editor.freeView.projection, .orthographic)
        XCTAssertNil(manager.scene3DSelection?.lens, "∞ on the rail")
        manager.scene3DLook(from: .top)
        XCTAssertEqual(session.editor.freeView.pitch, 90)
        XCTAssertEqual(manager.scene3DShot, shot, "the shot never moved")
        XCTAssertEqual(manager.history.undoStack.count, steps, "no undo step")
        XCTAssertEqual(manager.scene3DSelection?.lookingAround, true)
    }
}
