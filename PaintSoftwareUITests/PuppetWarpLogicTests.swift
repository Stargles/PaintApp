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
        // Every lifted sample lands at the bend's map of it, in order (VectorWarp may add points between
        // them where the map bends until LIQUIFY L3's points-only VectorWarp lands; then the counts match).
        var cursor = moved.samples.positions.startIndex
        for p in arm.samples.positions {
            let expected = warp.map(p)
            guard let hit = moved.samples.positions[cursor...].firstIndex(where: {
                abs($0.x - expected.x) < 1e-6 && abs($0.y - expected.y) < 1e-6
            }) else { return XCTFail("sample \(p) did not land at \(expected)") }
            cursor = hit + 1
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
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        XCTAssertTrue(manager.beginPuppet())
        XCTAssertNotNil(manager.dropPuppetPin(at: held))
        let pin = try XCTUnwrap(manager.dropPuppetPin(at: end))
        manager.dragPuppetPin(pin, to: CGPoint(x: 54, y: 12))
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

    // MARK: - Helpers

    private func commitBend(_ manager: CanvasManager, to target: CGPoint) throws {
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        XCTAssertTrue(manager.beginPuppet())
        XCTAssertNotNil(manager.dropPuppetPin(at: held))
        let dragged = try XCTUnwrap(manager.dropPuppetPin(at: end))
        for k in 1...10 {
            let f = CGFloat(k) / 10
            manager.dragPuppetPin(dragged, to: CGPoint(x: end.x + (target.x - end.x) * f,
                                                       y: end.y + (target.y - end.y) * f))
        }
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
