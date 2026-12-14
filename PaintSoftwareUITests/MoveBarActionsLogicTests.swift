import XCTest
import UIKit

/// **The Move bar's Duplicate and Clear** — the owner, Dec 14: *"the move menu should also have a clear button
/// and duplicate button like the select menu. Duplicate button should basically stamp down the current while
/// keeping the duplicate so user can continue stamping."*
///
/// Both kinds of piece are asked the same: a lassoed region of a vector layer, read from its display list, and
/// a lifted bitmap, read from its cel's pixels.
@MainActor
final class MoveBarActionsLogicTests: XCTestCase {

    private let size = CanvasFixture.canvasSize

    private func stroke(y: CGFloat) -> VectorStroke {
        VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                     color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 4, opacity: 1,
                     samples: [VectorSample(x: 8, y: y, pressure: 1), VectorSample(x: 16, y: y, pressure: 1)],
                     composite: .paint)
    }

    // MARK: - The vector lasso piece

    /// Two strokes, both caught by the loop and lifted.
    private func vectorPiece() throws -> (CanvasManager, VectorCanvas) {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.addVectorLayer()
        let vector = try XCTUnwrap(manager.layers[manager.currentLayerIndex].cels[0].vector)
        vector.addStroke(stroke(y: 12))
        vector.addStroke(stroke(y: 20))
        let loop = CGRect(x: 2, y: 2, width: 28, height: 28)
        manager.selection = Selection(path: CGPath(rect: loop, transform: nil), bounds: loop)
        manager.history.removeAll()
        XCTAssertTrue(manager.beginVectorLassoMove(), "PREMISE: the loop caught the strokes")
        return (manager, vector)
    }

    /// One drag of the box, `dx` to the right of where it is.
    private func slide(_ manager: CanvasManager, _ dx: CGFloat) throws {
        var transform = try XCTUnwrap(manager.vectorFloat).frame.transform
        transform.position.x += dx
        manager.nudgeVectorFloat(to: transform)
    }

    /// Where each stroke of the list starts, in list order.
    private func starts(_ vector: VectorCanvas) -> [CGFloat] {
        vector.elements.compactMap { $0.stroke?.samples.first?.x.rounded() }
    }

    func testDuplicateLeavesACopyUnderThePieceAndKeepsItUp() throws {
        let (manager, vector) = try vectorPiece()
        try slide(manager, 16)
        let carried = try XCTUnwrap(manager.vectorFloat).parts[0].insideIDs
        manager.duplicateFloatingPiece()

        XCTAssertEqual(manager.vectorFloat?.parts[0].insideIDs, carried, "the same piece is still in the box")
        XCTAssertEqual(starts(vector), [24, 24, 24, 24], "a copy of both strokes where the piece is")
        let under = vector.elements.prefix(2)
        XCTAssertTrue(under.allSatisfy { !carried.contains($0.id) }, "the stamp is under the piece")
        XCTAssertEqual(Set(vector.elements.map(\.id)).count, 4, "with its own ids")

        try slide(manager, 16)
        XCTAssertEqual(starts(vector), [24, 24, 40, 40], "the drag takes the piece off its stamp")
    }

    func testEachStampIsItsOwnUndoStep() throws {
        let (manager, vector) = try vectorPiece()
        let original = vector.elements
        manager.duplicateFloatingPiece()
        try slide(manager, 16)
        manager.duplicateFloatingPiece()
        try slide(manager, 16)
        XCTAssertTrue(manager.commitAnyFloatingPiece())
        XCTAssertEqual(starts(vector), [8, 8, 24, 24, 40, 40], "three copies")

        let states: [[CGFloat]] = [[8, 8, 24, 24, 24, 24], [8, 8, 24, 24], [8, 8, 8, 8]]
        for (press, expected) in states.enumerated() {
            manager.undo()
            XCTAssertEqual(starts(vector), expected, "press \(press)")
        }
        manager.undo()
        XCTAssertEqual(vector.elements, original, "the first stamp's press gives back the drawing")
        XCTAssertFalse(manager.history.canUndo)
        for _ in 0..<4 { manager.redo() }
        XCTAssertEqual(starts(vector), [8, 8, 24, 24, 40, 40])
    }

    func testUndoOfAStampWhileThePieceIsUpTakesOnlyThatStamp() throws {
        let (manager, vector) = try vectorPiece()
        try slide(manager, 16)
        manager.duplicateFloatingPiece()
        manager.undo()
        XCTAssertNotNil(manager.vectorFloat, "the box stays up")
        XCTAssertEqual(starts(vector), [24, 24], "and only the stamp went")
        try slide(manager, 16)
        XCTAssertEqual(starts(vector), [40, 40], "it moves on")
    }

    /// Nothing moved yet: the stamp is the first thing the artist did with the box, so a press of Undo
    /// takes it, not the lift alone (which would leave the stamp in the drawing with no step for it).
    func testUndoOfAStampBeforeAnyDragGivesBackTheDrawing() throws {
        let (manager, vector) = try vectorPiece()
        let original = vector.elements
        manager.duplicateFloatingPiece()
        manager.undo()
        XCTAssertEqual(vector.elements, original)
        XCTAssertNil(manager.vectorFloat)
        XCTAssertTrue(vector.suppressedElementIDs.isEmpty, "nothing is left hidden")
        manager.redo()
        XCTAssertEqual(starts(vector), [8, 8, 8, 8])
    }

    func testClearDeletesThePieceAsOneStep() throws {
        let (manager, vector) = try vectorPiece()
        let original = vector.elements
        manager.clearFloatingDrawing()
        XCTAssertNil(manager.vectorFloat)
        XCTAssertNil(manager.selection)
        XCTAssertTrue(vector.elements.isEmpty)
        XCTAssertTrue(vector.suppressedElementIDs.isEmpty)
        XCTAssertEqual(manager.history.undo(), .clearSelection)
        XCTAssertEqual(vector.elements, original)
        XCTAssertFalse(manager.history.canUndo)
    }

    /// The loop cuts a stroke in two and the box holds the inside half. Clear takes that half, and its Undo
    /// gives back the one stroke, since nothing but the Clear is on the stack to un-cut it.
    func testClearOfACutStrokeUndoesToTheWholeStroke() throws {
        let (manager, vector) = try vectorPiece()
        manager.cancelVectorFloat()
        let loop = CGRect(x: 2, y: 2, width: 10, height: 28)
        manager.selection = Selection(path: CGPath(rect: loop, transform: nil), bounds: loop)
        let original = vector.elements
        XCTAssertTrue(manager.beginVectorLassoMove())
        XCTAssertEqual(vector.elements.count, 4, "PREMISE: both strokes were cut")
        manager.clearFloatingDrawing()
        XCTAssertEqual(starts(vector), [12, 12], "the halves outside the loop stay")
        manager.undo()
        XCTAssertEqual(vector.elements, original)
    }

    func testClearOfAMovedPieceUndoesToWhereItWasHeld() throws {
        let (manager, vector) = try vectorPiece()
        try slide(manager, 16)
        manager.duplicateFloatingPiece()
        try slide(manager, 16)
        manager.clearFloatingDrawing()
        XCTAssertEqual(starts(vector), [24, 24], "the stamp stays; the held piece goes")
        manager.undo()
        XCTAssertEqual(starts(vector), [24, 24, 40, 40])
    }

    func testAKeyframedDrawingSaysWhyItCannotBeStamped() throws {
        let (manager, vector) = try vectorPiece()
        XCTAssertNil(manager.floatDuplicateUnavailableReason, "PREMISE: an ordinary drawing can be")
        manager.commitAnyFloatingPiece()
        let box = CGRect(x: 4, y: 8, width: 16, height: 16)
        manager.layers[manager.currentLayerIndex].cels[0].transformTracks = [
            TransformChannelID.cel.id: CanvasFixture.poseTrack(
                [(0, PoseQuad(restingIn: box)), (12, PoseQuad(box: box, mappedBy: .init(translationX: 8, y: 0)))],
                interpolation: .linear)
        ]
        XCTAssertTrue(manager.beginVectorWholeCelMove())
        XCTAssertNotNil(manager.floatDuplicateUnavailableReason)
        XCTAssertNil(manager.floatClearUnavailableReason, "Clear still works")
        let held = vector.elements
        manager.duplicateFloatingPiece()
        XCTAssertEqual(vector.elements, held, "a press on the off button writes nothing")
    }

    // MARK: - The lifted bitmap

    /// An 8-point red block at (4, 4), lifted.
    private func rasterPiece() throws -> CanvasManager {
        let manager = CanvasFixture.manager()
        let image = CanvasFixture.solidImage(.red, rect: CGRect(x: 4, y: 4, width: 8, height: 8))
        manager.layers[0].cels[0].raster = try CanvasFixture.rasterTexture(image, size: size, strokeCount: 1)
        let loop = CGRect(x: 2, y: 2, width: 12, height: 12)
        manager.selection = Selection(path: CGPath(rect: loop, transform: nil), bounds: loop)
        manager.history.removeAll()
        manager.beginMove()
        XCTAssertTrue(manager.settleMove(), "PREMISE: the lift lands")
        XCTAssertNotNil(manager.floatingPiece)
        return manager
    }

    /// One drag of the box to `dx` right of where the piece was lifted.
    private func slide(rasterPiece manager: CanvasManager, to dx: CGFloat) throws {
        var pose = try XCTUnwrap(manager.floatingPiece).liftTransform
        pose.position.x += dx
        manager.updateFloatingPose(transform: pose, distortQuad: nil)
        manager.moveBoxLifted()
    }

    private func stamp(_ manager: CanvasManager) {
        manager.duplicateFloatingPiece()
        XCTAssertTrue(manager.settleMove(), "PREMISE: the stamp lands")
    }

    /// Which of the three places hold red in the cel's own picture.
    private func blocks(_ manager: CanvasManager, layer: Int = 0) throws -> [Int] {
        let cel = manager.layers[layer].cels[0]
        let picture = try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: size))
        let pixels = try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(picture.cgImage)))
        return [8, 24, 40].filter { pixels[(8 * Int(size.width) + $0) * 4 + 3] > 200 }
    }

    func testARasterPieceStampsAndStaysUp() throws {
        let manager = try rasterPiece()
        stamp(manager)
        XCTAssertNotNil(manager.floatingPiece, "the box stays up")
        XCTAssertEqual(try blocks(manager), [8])
        try slide(rasterPiece: manager, to: 16)
        stamp(manager)
        XCTAssertEqual(try blocks(manager), [8, 24])
        try slide(rasterPiece: manager, to: 32)
        manager.commitAnyFloatingPiece()
        XCTAssertTrue(manager.settleMove())
        XCTAssertNil(manager.floatingPiece)
        XCTAssertEqual(try blocks(manager), [8, 24, 40], "three copies")

        manager.undo()
        XCTAssertEqual(try blocks(manager), [8, 24], "the set-down")
        manager.undo()
        XCTAssertEqual(try blocks(manager), [8], "the second stamp")
        manager.undo()
        XCTAssertEqual(try blocks(manager), [8], "the first stamp lay where the block was")
        XCTAssertFalse(manager.history.canUndo)
        for _ in 0..<3 { manager.redo() }
        XCTAssertEqual(try blocks(manager), [8, 24, 40])
    }

    func testUndoOfARasterStampWhileThePieceIsUpKeepsItUp() throws {
        let manager = try rasterPiece()
        try slide(rasterPiece: manager, to: 16)
        let cut = try XCTUnwrap(manager.floatingPiece?.remainderPreview)
        stamp(manager)
        XCTAssertFalse(manager.floatingPiece?.remainderPreview === cut, "the layer shows the stamp under the box")
        manager.undo()
        XCTAssertNotNil(manager.floatingPiece)
        XCTAssertTrue(manager.floatingPiece?.remainderPreview === cut, "and the hole again")
        XCTAssertEqual(try blocks(manager), [8], "the cel is as it was lifted")
    }

    func testUndoWhileARasterStampComputesTakesOnlyTheStamp() throws {
        let manager = try rasterPiece()
        manager.duplicateFloatingPiece()
        XCTAssertNotNil(manager.moveSetDown, "PREMISE: on its lane")
        manager.undo()
        XCTAssertNil(manager.moveSetDown)
        XCTAssertNotNil(manager.floatingPiece)
        XCTAssertTrue(manager.settleMove())
        XCTAssertFalse(manager.history.canUndo)
    }

    /// A tool switch while the stamp computes must still put the box down.
    func testPuttingTheBoxDownDuringAStampLandsBoth() throws {
        let manager = try rasterPiece()
        try slide(rasterPiece: manager, to: 16)
        manager.duplicateFloatingPiece()
        XCTAssertTrue(manager.commitAllInteractiveState())
        let deadline = Date().addingTimeInterval(30)
        while manager.floatingPiece != nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        XCTAssertNil(manager.floatingPiece)
        XCTAssertEqual(try blocks(manager), [24])
    }

    func testClearOfARasterPieceLeavesTheHole() throws {
        let manager = try rasterPiece()
        try slide(rasterPiece: manager, to: 16)
        manager.clearFloatingDrawing()
        XCTAssertNil(manager.floatingPiece)
        XCTAssertNil(manager.selection)
        XCTAssertEqual(try blocks(manager), [])
        XCTAssertEqual(manager.history.undo(), .clearSelection)
        XCTAssertEqual(try blocks(manager), [8])
        XCTAssertFalse(manager.history.canUndo)
    }

    func testClearAfterARasterStampKeepsTheStamp() throws {
        let manager = try rasterPiece()
        stamp(manager)
        try slide(rasterPiece: manager, to: 16)
        manager.clearFloatingDrawing()
        XCTAssertNil(manager.floatingPiece)
        XCTAssertEqual(try blocks(manager), [8])
        manager.undo()
        XCTAssertFalse(manager.history.canUndo, "Clear of an unwritten copy recorded nothing: that was the stamp")
    }

    /// The Select bar's Duplicate raises its piece over a new, empty layer.
    private func duplicatedOntoANewLayer() throws -> CanvasManager {
        let manager = try rasterPiece()
        manager.commitAnyFloatingPiece()
        XCTAssertTrue(manager.settleMove())
        let loop = CGRect(x: 2, y: 2, width: 12, height: 12)
        manager.selection = Selection(path: CGPath(rect: loop, transform: nil), bounds: loop)
        manager.history.removeAll()
        manager.beginDuplicate()
        XCTAssertEqual(manager.floatingPiece?.kind, .duplicate, "PREMISE")
        return manager
    }

    func testStampingASelectDuplicateWritesItsLayer() throws {
        let manager = try duplicatedOntoANewLayer()
        stamp(manager)
        XCTAssertEqual(manager.layers.count, 2)
        XCTAssertEqual(try blocks(manager, layer: manager.currentLayerIndex), [8])
        try slide(rasterPiece: manager, to: 16)
        manager.commitAnyFloatingPiece()
        XCTAssertTrue(manager.settleMove())
        XCTAssertEqual(try blocks(manager, layer: manager.currentLayerIndex), [8, 24])
        manager.undo()
        manager.undo()
        XCTAssertEqual(try blocks(manager, layer: manager.currentLayerIndex), [])
        manager.undo()
        XCTAssertEqual(manager.layers.count, 1, "the last press takes the layer")
    }

    func testClearOfAnUnwrittenDuplicateTakesItsLayer() throws {
        let manager = try duplicatedOntoANewLayer()
        manager.clearFloatingDrawing()
        XCTAssertNil(manager.floatingPiece)
        XCTAssertEqual(manager.layers.count, 1)
        XCTAssertFalse(manager.history.canUndo)
    }
}
