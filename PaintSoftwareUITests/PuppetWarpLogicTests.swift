import XCTest
import CoreGraphics
import UIKit

/// Puppet on vector ink (PUPPET_WARP.md §7.2): pins bend a vector float on the lane, the commit is one
/// "Puppet Warp" step through the float's `PointWarp` arm, and the points move while the ink stays ink.
@MainActor
final class PuppetWarpLogicTests: XCTestCase {

    private let held = CGPoint(x: 10, y: 32)
    private let end = CGPoint(x: 54, y: 32)

    private func black() -> CodableColor { CodableColor(red: 0, green: 0, blue: 0, alpha: 1) }

    /// A 64 × 64 manager with an active vector layer holding one horizontal arm of 23 samples.
    private func fixture() -> (manager: CanvasManager, vector: VectorCanvas, arm: VectorStroke) {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.addVectorLayer()
        guard let vector = manager.layers[manager.currentLayerIndex].cels[0].vector else {
            fatalError("fixture precondition: the new vector layer's cel has a canvas")
        }
        let samples = stride(from: CGFloat(8), through: 52, by: 2).map { VectorSample(x: $0, y: 32, pressure: 1) }
        let arm = VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: black(), size: 4, opacity: 1,
                               samples: StrokeSamples(samples, channels: .pressureOnly), composite: .paint)
        vector.addStroke(arm)
        return (manager, vector, arm)
    }

    /// Spins the main run loop until `done` holds, up to ten seconds — the lane's landing is a hop to main.
    private func spin(until done: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(10)
        while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), "the lane never landed", file: file, line: line)
    }

    private func strokes(_ vector: VectorCanvas) -> [VectorStroke] {
        vector.elements.compactMap { if case .stroke(let s) = $0 { return s }; return nil }
    }

    // MARK: - LatticeWarp

    func testLatticeWarpIsTheLatticeBlendInsideAndTheIdentityOutside() {
        let rest = Lattice(cols: 4, rows: 3, restOrigin: CGPoint(x: 10, y: 20), restCellSize: 10)
        var bent = rest
        bent.vertices = rest.vertices.map { CGPoint(x: $0.x + 0.1 * $0.y, y: $0.y + 3) }
        let warp = LatticeWarp(rest: rest, bent: bent)
        XCTAssertFalse(warp.isIdentity)
        XCTAssertEqual(warp.changedBounds, rest.restBounds)
        for p in [CGPoint(x: 13, y: 24), CGPoint(x: 37.5, y: 41), CGPoint(x: 25, y: 35)] {
            let expected = bent.warp(rest.embedInRest([p]))[0]
            XCTAssertEqual(warp.map(p).x, expected.x, accuracy: 1e-9)
            XCTAssertEqual(warp.map(p).y, expected.y, accuracy: 1e-9)
            XCTAssertEqual(warp.map(p).y, p.y + 3, accuracy: 1e-9)
        }
        XCTAssertEqual(warp.map(CGPoint(x: 0, y: 0)), CGPoint(x: 0, y: 0), "outside the grid")
        XCTAssertEqual(warp.map(CGPoint(x: 51, y: 30)), CGPoint(x: 51, y: 30), "outside the grid")
        let still = LatticeWarp(rest: rest, bent: rest)
        XCTAssertTrue(still.isIdentity)
        XCTAssertTrue(still.changedBounds.isNull)
    }

    // MARK: - The vector float

    /// The settled bend the last `commitBend` wrote — the rig as the commit left it.
    private var lastWarp: LatticeWarp?

    func testACommitMovesEveryPointThroughTheBendAndKeepsTheInk() throws {
        let (manager, vector, arm) = fixture()
        let before = vector.elements
        let steps = manager.history.undoStack.count
        try commitBend(manager, to: CGPoint(x: 54, y: 8))

        XCTAssertEqual(vector.elements.map(\.id), before.map(\.id), "same elements, same order")
        let moved = try XCTUnwrap(strokes(vector).first)
        XCTAssertEqual(moved.id, arm.id)
        XCTAssertEqual(moved.size, arm.size, "the width the artist drew")
        XCTAssertEqual(moved.color, arm.color)
        XCTAssertEqual(moved.brush, arm.brush)
        let warp = try XCTUnwrap(lastWarp)
        // Every sample lands at the bend's map of it, one for one: VectorWarp moves points and adds none
        // (owner, Dec 4; points-only since LIQUIFY L2).
        XCTAssertEqual(moved.samples.positions.count, arm.samples.positions.count, "the bend added or dropped samples")
        for (index, (p, landed)) in zip(arm.samples.positions, moved.samples.positions).enumerated() {
            let expected = warp.map(p)
            XCTAssertLessThan(hypot(landed.x - expected.x, landed.y - expected.y), 1e-6,
                              "sample \(index) \(p) landed at \(landed), not \(expected)")
        }
        XCTAssertLessThan(hypot(warp.map(end).x - 54, warp.map(end).y - 8), 0.01, "the dragged pin's point followed it")
        XCTAssertLessThan(hypot(warp.map(held).x - held.x, warp.map(held).y - held.y), 0.01, "the held pin's point stayed")
        XCTAssertLessThan(moved.samples.positions.last!.y, 12, "the arm's end went with the pin")
        XCTAssertEqual(manager.history.undoStack.count - steps, 1, "one step for the whole bend")
        XCTAssertEqual(manager.history.undoStack.last?.label, .puppetWarp)
    }

    func testOneUndoGivesBackTheUnbentElementsAndRedoTheBend() throws {
        let (manager, vector, _) = fixture()
        try commitBend(manager, to: CGPoint(x: 40, y: 10))
        let bent = vector.elements
        // The whole-cel lift's first step is this one: undoing it gives back the cel as it was.
        let lifted = vector.elements.map(\.id)
        manager.undo()
        XCTAssertNotEqual(vector.elements, bent)
        XCTAssertEqual(vector.elements.map(\.id), lifted)
        XCTAssertEqual(strokes(vector).first?.samples.positions.map(\.y).allSatisfy { $0 == 32 }, true,
                       "the arm is straight again")
        manager.redo()
        XCTAssertEqual(vector.elements, bent)
    }

    func testAPinDroppedAndNeverDraggedRecordsNothing() throws {
        let (manager, vector, _) = fixture()
        let before = vector.elements
        let steps = manager.history.undoStack.count
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        XCTAssertTrue(manager.beginPuppet())
        XCTAssertNotNil(manager.dropPuppetPin(at: held))
        spin { manager.puppet?.latest != nil && !manager.puppetPictures.isBusy }
        manager.commitPuppet()
        spin { manager.puppet == nil }
        XCTAssertEqual(vector.elements, before, "byte-identical")
        XCTAssertEqual(manager.history.undoStack.count, steps, "no step")
        XCTAssertNil(manager.vectorFloat)
    }

    func testAPinWithNoInkUnderItIsTakenBack() throws {
        let (manager, _, _) = fixture()
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        XCTAssertTrue(manager.beginPuppet())
        XCTAssertNotNil(manager.dropPuppetPin(at: CGPoint(x: 30, y: 2)))
        XCTAssertEqual(manager.puppet?.pins.count, 1, "drawn at once, before the lane answers")
        spin { manager.puppet?.latest != nil && !manager.puppetPictures.isBusy }
        XCTAssertEqual(manager.puppet?.pins.count, 0, "no ink under it")
        manager.cancelPuppet()
    }

    func testADragHoldsTheBendOffTheDocumentUntilTheCommit() throws {
        let (manager, vector, _) = fixture()
        let before = vector.elements
        enterPuppet(manager)
        tapPin(manager, at: held)
        let pin = try XCTUnwrap(tapPin(manager, at: end))
        dragPin(manager, pin, from: end, to: CGPoint(x: 54, y: 12))
        spin { manager.puppet?.latest != nil && !manager.puppetPictures.isBusy }
        XCTAssertEqual(vector.elements, before, "nothing written while the pins are out")
        let window = try XCTUnwrap(manager.liveCelContentEdits.first)
        let shown = window.elements.compactMap { element -> VectorStroke? in
            if case .stroke(let s) = element { return s }
            return nil
        }
        XCTAssertLessThan(shown.first?.samples.positions.last?.y ?? 32, 16,
                          "the held window shows the bend (the arm's end, 2 pt short of the pin at 12)")
        manager.cancelPuppet()
        XCTAssertTrue(manager.liveCelContentEdits.isEmpty)
        XCTAssertEqual(vector.elements, before)
    }

    /// **The bend shows while the finger is still down** — the mesh can settle before the lift, and a
    /// settled mesh asks the lane nothing more, so an answer not held during the drag is never shown (the
    /// arm stayed straight on screen under three pins, Dec 5).
    func testTheBendIsShownWhileTheDragIsStillDown() throws {
        let (manager, _, _) = fixture()
        enterPuppet(manager)
        tapPin(manager, at: held)
        let pin = try XCTUnwrap(tapPin(manager, at: end))
        XCTAssertTrue(manager.puppetGestureBegan())
        manager.dragPuppetPin(pin, to: CGPoint(x: 54, y: 12))
        settled(manager)
        let window = try XCTUnwrap(manager.liveCelContentEdits.first)
        let shown = window.elements.compactMap { element -> VectorStroke? in
            if case .stroke(let s) = element { return s }
            return nil
        }
        XCTAssertLessThan(shown.first?.samples.positions.last?.y ?? 32, 16,
                          "the settled bend is in the window before the finger lifts")
        manager.puppetGestureEnded()
        manager.cancelPuppet()
    }

    func testPuppetIsRefusedForAPlacedPictureWithANote() throws {
        let (manager, vector, _) = fixture()
        vector.addImage(VectorImageElement(source: try CanvasFixture.placedSource(CanvasFixture.solidImage(.green,
                                               rect: CGRect(x: 0, y: 0, width: 6, height: 6),
                                               size: CGSize(width: 6, height: 6))),
                                           transform: LayerTransform(position: CGPoint(x: 30, y: 50),
                                                                     scale: 1, rotation: 0)))
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        XCTAssertNotNil(manager.puppetUnavailableReason)
        XCTAssertFalse(manager.beginPuppet())
        manager.cancelVectorFloat()
    }

    // MARK: - The Move mode (P4)

    /// The artist's tap on the piece in Puppet: one pin action.
    @discardableResult
    private func tapPin(_ manager: CanvasManager, at point: CGPoint) -> PuppetRig.PinID? {
        XCTAssertTrue(manager.puppetGestureBegan())
        let id = manager.dropPuppetPin(at: point)
        manager.puppetGestureEnded()
        return id
    }

    /// The artist's drag of `pin` to `target` in ten frames: one pin action.
    private func dragPin(_ manager: CanvasManager, _ pin: PuppetRig.PinID, from start: CGPoint, to target: CGPoint) {
        XCTAssertTrue(manager.puppetGestureBegan())
        for k in 1...10 {
            let f = CGFloat(k) / 10
            manager.dragPuppetPin(pin, to: CGPoint(x: start.x + (target.x - start.x) * f,
                                                   y: start.y + (target.y - start.y) * f))
        }
        manager.puppetGestureEnded()
    }

    private func settled(_ manager: CanvasManager) {
        spin { manager.puppet?.latest?.settled == true && !manager.puppetPictures.isBusy }
    }

    private func enterPuppet(_ manager: CanvasManager) {
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        manager.setTransformMode(.puppet)
        XCTAssertNil(manager.puppet, "picking the mode opens nothing: the first touch on the piece does")
        XCTAssertTrue(manager.puppetIsLive)
    }

    /// **Q3: Undo before the commit steps back the last pin action — drop, drag or removal — and Redo takes
    /// it again**; then the commit is the one step.
    func testUndoBeforeTheCommitStepsBackEachPinActionAndRedoTakesItAgain() throws {
        let (manager, vector, _) = fixture()
        let before = vector.elements
        let steps = manager.history.undoStack.count
        enterPuppet(manager)
        tapPin(manager, at: held)
        let pin = try XCTUnwrap(tapPin(manager, at: end))
        let middle = try XCTUnwrap(tapPin(manager, at: CGPoint(x: 32, y: 32)))
        dragPin(manager, pin, from: end, to: CGPoint(x: 54, y: 10))
        XCTAssertTrue(manager.puppetGestureBegan())
        manager.removePuppetPin(middle)
        manager.puppetGestureEnded()
        settled(manager)
        XCTAssertEqual(manager.puppet?.pins.count, 2)
        XCTAssertFalse(manager.canRedo)

        manager.undo()   // the removal
        XCTAssertEqual(manager.puppet?.pins.map(\.id).sorted(), [0, pin, middle].sorted())
        XCTAssertTrue(manager.canRedo)
        manager.undo()   // the drag
        XCTAssertEqual(manager.puppet?.pins.first { $0.id == pin }?.point, end, "the dragged pin is back")
        settled(manager)
        manager.undo()   // the third drop
        XCTAssertEqual(manager.puppet?.pins.count, 2)
        manager.redo()   // the third drop again
        manager.redo()   // the drag again
        XCTAssertEqual(manager.puppet?.pins.first { $0.id == pin }?.point, CGPoint(x: 54, y: 10))
        XCTAssertEqual(manager.history.undoStack.count, steps, "pin actions are not history steps")
        XCTAssertEqual(vector.elements, before, "nothing is written while the pins are out")
        settled(manager)

        manager.commitAnyFloatingPiece()
        spin { manager.puppet == nil }
        XCTAssertNil(manager.vectorFloat, "the commit puts the piece down (Q1)")
        XCTAssertEqual(manager.history.undoStack.count - steps, 1, "the whole bend is one step")
        XCTAssertEqual(manager.history.undoStack.last?.label, .puppetWarp)
        let end2 = try XCTUnwrap(strokes(vector).first?.samples.positions.last)
        XCTAssertLessThan(end2.y, 14, "the redone drag is the bend that was written")
        manager.undo()
        XCTAssertEqual(strokes(vector).first?.samples.positions.map(\.y).allSatisfy { $0 == 32 }, true,
                       "one Undo after the commit gives back the straight arm")
    }

    /// Q2. A drag straight from the ink drops a pin, bends in that same drag and is one action.
    func testDragFromUnpinnedInkIsABendInOneTouch() throws {
        let (manager, vector, _) = fixture()
        enterPuppet(manager)
        tapPin(manager, at: held)
        XCTAssertTrue(manager.puppetGestureBegan())
        let pin = try XCTUnwrap(manager.dropPuppetPin(at: end))
        manager.dragPuppetPin(pin, to: CGPoint(x: 54, y: 12))
        settled(manager)
        XCTAssertTrue(manager.puppet?.showsBend == true, "a new pin can bend before the finger lifts")
        manager.puppetGestureEnded()
        XCTAssertTrue(manager.puppet?.bent == true, "the first drag is retained")
        manager.undo()
        XCTAssertEqual(manager.puppet?.pins.count, 1, "one undo takes back both the drop and drag")
        manager.redo()
        manager.commitPuppet()
        spin { manager.puppet == nil }
        XCTAssertLessThan(try XCTUnwrap(strokes(vector).first?.samples.positions.last).y, 16)
        XCTAssertEqual(manager.history.undoStack.last?.label, .puppetWarp)
    }

    /// Every drag stepped back is no bend: the commit writes nothing and records nothing.
    func testACommitAfterEveryDragWasSteppedBackRecordsNothing() throws {
        let (manager, vector, _) = fixture()
        let before = vector.elements
        let steps = manager.history.undoStack.count
        enterPuppet(manager)
        tapPin(manager, at: held)
        let pin = try XCTUnwrap(tapPin(manager, at: end))
        dragPin(manager, pin, from: end, to: CGPoint(x: 40, y: 8))
        settled(manager)
        XCTAssertTrue(manager.puppet?.bent == true)
        manager.undo()
        XCTAssertFalse(manager.puppet?.bent ?? true)
        settled(manager)
        manager.commitAnyFloatingPiece()
        spin { manager.puppet == nil }
        XCTAssertEqual(vector.elements, before)
        XCTAssertEqual(manager.history.undoStack.count, steps)
    }

    /// With every pin action stepped back, the next Undo closes the session and goes on to the history —
    /// here, the lift nobody nudged, so the piece is put back.
    func testUndoPastThePinActionsClosesTheSessionAndGoesOn() throws {
        let (manager, vector, _) = fixture()
        let before = vector.elements
        enterPuppet(manager)
        tapPin(manager, at: held)
        settled(manager)
        manager.undo()
        XCTAssertNotNil(manager.puppet, "the drop was stepped back; the session is still open")
        XCTAssertEqual(manager.puppet?.pins.count, 0)
        manager.undo()
        XCTAssertNil(manager.puppet)
        XCTAssertTrue(manager.liveCelContentEdits.isEmpty, "the held windows went with the session")
        XCTAssertNil(manager.vectorFloat, "the press went on and put the lift back")
        XCTAssertEqual(vector.elements, before)
    }

    /// **Leaving Puppet for another mode keeps the bend** — written as its one step — and the piece stays
    /// up; a door that cannot wait (a save, a tool switch) writes the bend on screen too.
    func testLeavingPuppetWritesTheBendAndKeepsThePieceFloating() throws {
        let (manager, vector, _) = fixture()
        let steps = manager.history.undoStack.count
        enterPuppet(manager)
        tapPin(manager, at: held)
        let pin = try XCTUnwrap(tapPin(manager, at: end))
        dragPin(manager, pin, from: end, to: CGPoint(x: 50, y: 12))
        settled(manager)
        manager.setTransformMode(.freeform)
        XCTAssertNil(manager.puppet)
        XCTAssertNotNil(manager.vectorFloat, "the piece still floats")
        XCTAssertEqual(manager.history.undoStack.count - steps, 1)
        XCTAssertEqual(manager.history.undoStack.last?.label, .puppetWarp)
        XCTAssertLessThan(strokes(vector).first?.samples.positions.last?.y ?? 32, 16)

        // Back in Puppet, a second bend lands through a save's door, synchronously.
        manager.setTransformMode(.puppet)
        let shown = try XCTUnwrap(strokes(vector).first?.samples.positions)
        tapPin(manager, at: shown[0])
        let again = try XCTUnwrap(tapPin(manager, at: shown[shown.count - 1]))
        dragPin(manager, again, from: shown[shown.count - 1], to: CGPoint(x: 30, y: 56))
        settled(manager)
        XCTAssertTrue(manager.settleInteractiveState())
        XCTAssertNil(manager.puppet)
        XCTAssertNil(manager.vectorFloat)
        XCTAssertEqual(manager.history.undoStack.count - steps, 2)
        XCTAssertGreaterThan(strokes(vector).first?.samples.positions.last?.y ?? 0, 40)
    }

    /// **The ants bend with the piece while the pins are out** (§5), from the lane, not only at the commit;
    /// leaving Puppet writes the bent outline as the selection with the bend's one step, and Undo gives
    /// the straight one back.
    func testTheAntsBendWithThePieceAndTheModeSwitchWritesThemWithTheBend() throws {
        let (manager, vector, _) = fixture()
        let loop = CGRect(x: 4, y: 24, width: 54, height: 16)
        manager.selection = Selection(path: CGPath(rect: loop, transform: nil), bounds: loop)
        XCTAssertTrue(manager.beginVectorLassoMove())
        manager.setTransformMode(.puppet)
        var shown: [CGPath?] = []
        manager.onPuppetAnts = { shown.append($0) }
        tapPin(manager, at: held)
        let pin = try XCTUnwrap(tapPin(manager, at: end))
        XCTAssertNil(manager.puppetAnts, "pins alone bend nothing: the ants are the selection's")
        XCTAssertTrue(manager.puppetGestureBegan())
        manager.dragPuppetPin(pin, to: CGPoint(x: 54, y: 12))
        settled(manager)
        let live = try XCTUnwrap(manager.puppetAnts, "the bend landed with its ants while the finger is down")
        XCTAssertTrue(shown.last.flatMap { $0 } === live, "and the canvas was handed them")
        let liveBox = live.boundingBoxOfPath
        XCTAssertLessThan(liveBox.minY, loop.minY - 10, "the loop's end went up with the arm's: \(liveBox)")
        XCTAssertEqual(manager.selection?.path.boundingBoxOfPath, loop, "nothing written while the pins are out")
        manager.puppetGestureEnded()

        manager.setTransformMode(.freeform)
        XCTAssertNil(manager.puppetAnts, "the ants are the selection's again")
        XCTAssertNil(shown.last.flatMap { $0 })
        XCTAssertNotNil(manager.vectorFloat, "the piece is still up")
        let written = try XCTUnwrap(manager.selection)
        XCTAssertEqual(written.path.boundingBoxOfPath, liveBox, "the selection is the outline the ants showed")
        XCTAssertLessThan(strokes(vector).first?.samples.positions.last?.y ?? 32, 16)
        manager.undo()
        XCTAssertEqual(manager.selection?.path.boundingBoxOfPath ?? .null, loop, "one Undo gives the straight loop back")
        XCTAssertEqual(strokes(vector).first?.samples.positions.map(\.y).allSatisfy { $0 == 32 }, true)
    }

    /// **The mode picked after a bend moves the bent piece** (Q6, "stay up"): every nudge maps the lift, so
    /// the bend's step rebases the lift on the bend — a Freeform drag after it carries the bend, the box
    /// hugs the bent arm, and each Undo goes back one step (the drag, then the bend).
    func testANudgeAfterTheBendCarriesItAndTheBoxHugsIt() throws {
        let (manager, vector, _) = fixture()
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        // A nudge before Puppet: the bend is made at a pose that is not the lift's.
        var moved = try XCTUnwrap(manager.vectorFloat?.frame.transform)
        moved.position.x -= 4
        manager.nudgeVectorFloat(to: moved)
        let shifted = held.x - 4
        manager.setTransformMode(.puppet)
        tapPin(manager, at: CGPoint(x: shifted, y: 32))
        let pin = try XCTUnwrap(tapPin(manager, at: CGPoint(x: end.x - 4, y: 32)))
        dragPin(manager, pin, from: CGPoint(x: end.x - 4, y: 32), to: CGPoint(x: 46, y: 12))
        settled(manager)
        manager.setTransformMode(.freeform)
        let bent = vector.elements
        let bentEnd = try XCTUnwrap(strokes(vector).first?.samples.positions.last)
        XCTAssertLessThan(bentEnd.y, 16, "PREMISE: the bend was written")

        let box = try XCTUnwrap(manager.fittedMoveBoxFrame).corners
        XCTAssertLessThan(box.map(\.y).min() ?? 32, bentEnd.y, "the box hugs the bent arm, not the straight one")

        var further = try XCTUnwrap(manager.vectorFloat?.frame.transform)
        further.position.x += 6
        manager.nudgeVectorFloat(to: further)
        let after = try XCTUnwrap(strokes(vector).first?.samples.positions)
        let before = try XCTUnwrap(bent.compactMap { element -> VectorStroke? in
            if case .stroke(let stroke) = element { return stroke }
            return nil
        }.first?.samples.positions)
        XCTAssertEqual(after.count, before.count)
        for (a, b) in zip(after, before) {
            XCTAssertEqual(a.x, b.x + 6, accuracy: 1e-6, "the drag moved the bent arm")
            XCTAssertEqual(a.y, b.y, accuracy: 1e-6, "and kept its bend")
        }
        manager.undo()
        XCTAssertEqual(vector.elements, bent, "Undo takes the drag back")
        manager.undo()
        XCTAssertEqual(strokes(vector).first?.samples.positions.map(\.y).allSatisfy { abs($0 - 32) < 1e-9 }, true,
                       "the next Undo takes the bend back")
        // And a drag from there is the straight arm's again: the lift came back with the step.
        var again = try XCTUnwrap(manager.vectorFloat?.frame.transform)
        again.position.y += 2
        manager.nudgeVectorFloat(to: again)
        XCTAssertEqual(strokes(vector).first?.samples.positions.map(\.y).allSatisfy { abs($0 - 34) < 1e-9 }, true)
    }

    /// **A bend on a keyframed cel stays** (§5, the brief's check): on a frame that is a key, the commit takes a
    /// Move's bake back and keys the box's map (`commitPoseFromFloat`, KEYFRAMES.md §2.5's `.key` arm). A bend is
    /// geometry, not a pose, so the drawing the cel keeps in its rest position is the bent one, and the key holds
    /// the box's move alone.
    func testABendOnAKeyframedCelIsKeptAsGeometryAndTheKeyHoldsTheBoxMove() throws {
        let box = CGRect(x: 6, y: 30, width: 48, height: 4)
        // The same Move and bend on an unkeyed cel bakes both into the drawing — the twin to compare against.
        let (plain, plainVector, _) = fixture()
        try nudgeAndBend(plain)
        let baked = try XCTUnwrap(strokes(plainVector).first?.samples.positions)
        XCTAssertLessThan(baked.last?.y ?? 32, 16, "PREMISE: the bend was written on the unkeyed cel")

        let (manager, vector, _) = fixture()
        let layer = manager.layers[manager.currentLayerIndex]
        CanvasFixture.setPoseTrack(manager, layerID: layer.id, celID: layer.cels[0].id,
                                   TransformTrack(box: box, curves: [.x: AnimationCurve(keys: [
                                       .init(frame: 0, value: Double(box.midX))])]))
        try nudgeAndBend(manager)
        let track = try XCTUnwrap(manager.layers[manager.currentLayerIndex].cels[0].transformTracks["cel"])
        XCTAssertEqual(track.curve(.x)?.key(atFrame: 0)?.value ?? 0, Double(box.midX) - 4, accuracy: 1e-6,
                       "PREMISE: the `.key` arm ran — the box's move is the key")
        let stored = try XCTUnwrap(strokes(vector).first?.samples.positions)
        XCTAssertLessThan(stored.last?.y ?? 32, 16, "the bend is kept in the drawing, not taken back with the bake")
        // At rest: the key holds the box's move, so the drawing plus that move is what the unkeyed cel baked.
        XCTAssertEqual(stored.count, baked.count)
        for (index, (s, b)) in zip(stored, baked).enumerated() {
            XCTAssertEqual(s.x - 4, b.x, accuracy: 1e-6, "sample \(index): the drawing rests where the box was lifted")
            XCTAssertEqual(s.y, b.y, accuracy: 1e-6, "sample \(index)")
        }
    }

    /// A whole-cel Move, a 4 pt drag left, then Puppet: two pins, the end one dragged up, and the commit.
    private func nudgeAndBend(_ manager: CanvasManager) throws {
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        var moved = try XCTUnwrap(manager.vectorFloat?.frame.transform)
        moved.position.x -= 4
        manager.nudgeVectorFloat(to: moved)
        manager.setTransformMode(.puppet)
        tapPin(manager, at: CGPoint(x: held.x - 4, y: 32))
        let pin = try XCTUnwrap(tapPin(manager, at: CGPoint(x: end.x - 4, y: 32)))
        dragPin(manager, pin, from: CGPoint(x: end.x - 4, y: 32), to: CGPoint(x: 46, y: 12))
        settled(manager)
        manager.commitPuppet()
        spin { manager.puppet == nil && manager.vectorFloat == nil }
    }

    /// **The Stiffness slider re-bends an open session**: the same drag, rubbery, is a different bend.
    func testTheStiffnessSliderRebendsTheOpenSession() throws {
        let (manager, _, _) = fixture()
        enterPuppet(manager)
        XCTAssertEqual(manager.puppetStiffness, 1, "rigid by default (Q4)")
        tapPin(manager, at: held)
        let pin = try XCTUnwrap(tapPin(manager, at: end))
        dragPin(manager, pin, from: end, to: CGPoint(x: 62, y: 32))
        settled(manager)
        let rigid = try XCTUnwrap(manager.liveCelContentEdits.first?.elements)
        manager.setPuppetStiffness(0)
        settled(manager)
        let rubbery = try XCTUnwrap(manager.liveCelContentEdits.first?.elements)
        XCTAssertNotEqual(rigid, rubbery)
        manager.cancelPuppet()
    }

    /// **The session never outlives its float**, and the mode decides when the pins own the piece.
    func testTheSessionGoesWithTheFloatAndOpensOnlyInPuppet() throws {
        let (manager, _, _) = fixture()
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        manager.setTransformMode(.uniform)
        XCTAssertFalse(manager.puppetGestureBegan(), "not in Puppet")
        XCTAssertNil(manager.puppet)
        manager.setTransformMode(.puppet)
        XCTAssertNil(manager.moveModeUnavailableReason)
        tapPin(manager, at: held)
        XCTAssertNotNil(manager.puppet)
        manager.cancelVectorFloat()
        XCTAssertNil(manager.puppet, "a float taken down takes the session with it")
        XCTAssertTrue(manager.liveCelContentEdits.isEmpty)
    }

    /// The Move bar's caption is the picked mode's refusal (Q5's note in Puppet; Distort's in Distort).
    func testTheCaptionIsThePickedModesRefusal() throws {
        let (manager, vector, _) = fixture()
        vector.addImage(VectorImageElement(source: try CanvasFixture.placedSource(CanvasFixture.solidImage(.green,
                                               rect: CGRect(x: 0, y: 0, width: 6, height: 6),
                                               size: CGSize(width: 6, height: 6))),
                                           transform: LayerTransform(position: CGPoint(x: 30, y: 50),
                                                                     scale: 1, rotation: 0)))
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        manager.setTransformMode(.uniform)
        XCTAssertNil(manager.moveModeUnavailableReason)
        manager.setTransformMode(.puppet)
        XCTAssertEqual(manager.moveModeUnavailableReason, manager.puppetUnavailableReason)
        XCTAssertNotNil(manager.moveModeUnavailableReason)
        XCTAssertFalse(manager.puppetIsLive)
        XCTAssertFalse(manager.puppetGestureBegan())
        manager.setTransformMode(.distort)
        XCTAssertEqual(manager.moveModeUnavailableReason, manager.distortUnavailableReason)
        manager.cancelVectorFloat()
    }

    // MARK: - Helpers

    private func commitBend(_ manager: CanvasManager, to target: CGPoint) throws {
        enterPuppet(manager)
        tapPin(manager, at: held)
        let dragged = try XCTUnwrap(tapPin(manager, at: end))
        dragPin(manager, dragged, from: end, to: target)
        spin { manager.puppet?.latest != nil && !manager.puppetPictures.isBusy }
        XCTAssertEqual(manager.puppet?.pins.count, 2, "both pins are on ink")
        manager.commitPuppet()
        // The commit's own answer is the settled bend; catch it before the landing clears the session.
        let work = try XCTUnwrap(manager.puppet?.work)
        spin { manager.puppet == nil }
        let rig = try XCTUnwrap(work.rig)
        lastWarp = LatticeWarp(rest: rig.rest, bent: rig.current)
        XCTAssertNil(manager.vectorFloat, "the commit puts the piece down (Q1)")
    }
}
