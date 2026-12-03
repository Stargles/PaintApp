import XCTest
import UIKit

/// **TODO (15) — the Select panel's "This layer / All visible layers" switch.** Which layers a selection
/// takes (`CanvasManager.selectionTargets`), the one-step undo every action across layers records
/// through (`withCompoundUndo`), and each action that spans the taken layers, asserted at the pixels.
final class SelectionLayerScopeLogicTests: XCTestCase {

    private static let size = CanvasFixture.canvasSize   // 64 × 64

    /// A raster layer at 0 painted solid red, and the **active vector layer at 1** holding one stroke
    /// across the middle — the owner's two-visible-layers case.
    private func fixture() -> (manager: CanvasManager, raster: Int, vector: Int) {
        let manager = CanvasFixture.manager(layerCount: 1)
        CanvasFixture.setBakedContent(manager, layerIndex: 0,
                                      CanvasFixture.solidImage(.red, rect: CGRect(origin: .zero, size: Self.size)))
        manager.addVectorLayer()
        let vectorIndex = manager.currentLayerIndex
        manager.layers[vectorIndex].cels[0].vector?.addStroke(
            VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                         color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 6, opacity: 1,
                         samples: [VectorSample(x: 16, y: 32, pressure: 1),
                                   VectorSample(x: 32, y: 32, pressure: 1),
                                   VectorSample(x: 48, y: 32, pressure: 1)],
                         composite: .paint))
        return (manager, 0, vectorIndex)
    }

    private func select(_ manager: CanvasManager, _ rect: CGRect) {
        let path = CGPath(rect: rect, transform: nil)
        manager.selection = Selection(path: path, bounds: path.boundingBoxOfPath)
    }

    /// The alpha of the layer's shown cel at a canvas point, read through the flatten the compositor uses.
    private func alpha(_ manager: CanvasManager, layer: Int, at point: CGPoint) throws -> UInt8 {
        let image = try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[layer].cels[0], canvasSize: Self.size))
        let cg = try XCTUnwrap(image.cgImage)
        let bytes = try XCTUnwrap(CanvasFixture.rgbaBytes(cg))
        let x = Int(point.x * CGFloat(cg.width) / Self.size.width)
        let y = Int(point.y * CGFloat(cg.height) / Self.size.height)
        return bytes[(y * cg.width + x) * 4 + 3]
    }

    private func targetIndices(_ manager: CanvasManager) throws -> [Int] {
        let selection = try XCTUnwrap(manager.selection)
        return manager.selectionTargets(actedOnBy: selection, in: manager.renderTreeAndPoses(atFrame: manager.currentFrame))
            .map(\.layerIndex)
    }

    // MARK: - Which layers are taken

    func testTheSwitchStartsOnThisLayerInANewManager() {
        XCTAssertEqual(CanvasFixture.manager().selectionLayerScope, .thisLayer,
                       "the switch resets to This layer each launch (owner ruling 4)")
    }

    func testThisLayerTakesTheActiveLayerAndAllVisibleTakesEveryVisibleDrawingLayer() throws {
        let (manager, raster, vector) = fixture()
        select(manager, CGRect(x: 8, y: 8, width: 48, height: 48))
        XCTAssertEqual(try targetIndices(manager), [vector], "This layer: the active layer only")

        manager.selectionLayerScope = .allVisibleLayers
        XCTAssertEqual(try targetIndices(manager), [raster, vector],
                       "All visible layers: the raster and the vector layer, bottom to top")
    }

    func testAllVisibleSkipsAHiddenLayerAndALayerInAHiddenFolder() throws {
        let (manager, raster, vector) = fixture()
        XCTAssertTrue(manager.addLayer())
        let hidden = manager.currentLayerIndex
        manager.layers[hidden].isVisible = false
        XCTAssertTrue(manager.addLayer())
        let inFolder = manager.currentLayerIndex
        let folderID = try XCTUnwrap(manager.addFolder())
        manager.layers[inFolder].parentFolderID = folderID
        let folder = try XCTUnwrap(manager.folders.firstIndex { $0.id == folderID })
        select(manager, CGRect(x: 8, y: 8, width: 48, height: 48))
        manager.selectionLayerScope = .allVisibleLayers

        XCTAssertEqual(try targetIndices(manager), [raster, vector, inFolder].sorted(),
                       "a layer in a visible folder is taken; its own hidden switch is not")
        manager.folders[folder].isVisible = false
        XCTAssertEqual(try targetIndices(manager), [raster, vector],
                       "a hidden folder hides the layer under it from the selection too")
        XCTAssertFalse(try targetIndices(manager).contains(hidden))
    }

    // MARK: - One undo step

    func testACompoundScopeRecordsOneStepUndoneInReverseAndNests() {
        let manager = CanvasFixture.manager()
        let before = manager.history.undoStack.count
        var log: [String] = []
        manager.withCompoundUndo(label: .clearSelection) {
            manager.recordUndo(label: .fill, undo: { log.append("undo a") }, redo: { log.append("redo a") })
            manager.withCompoundUndo(label: .fill) {
                manager.recordUndo(label: .fill, undo: { log.append("undo b") }, redo: { log.append("redo b") })
            }
        }
        XCTAssertEqual(manager.history.undoStack.count, before + 1, "two registrations, one step")
        XCTAssertEqual(manager.history.undoStack.last?.label, .clearSelection, "the outer scope names it")
        manager.undo()
        XCTAssertEqual(log, ["undo b", "undo a"], "undone in reverse")
        manager.redo()
        XCTAssertEqual(log, ["undo b", "undo a", "redo a", "redo b"], "redone in order")
    }

    // MARK: - Clear

    func testClearAcrossLayersEmptiesTheLoopOnBothLayersAndOneUndoRestoresBoth() throws {
        let (manager, raster, vector) = fixture()
        let inside = CGPoint(x: 32, y: 32), outside = CGPoint(x: 4, y: 4)
        XCTAssertGreaterThan(try alpha(manager, layer: raster, at: inside), 200, "precondition: red paper")
        XCTAssertGreaterThan(try alpha(manager, layer: vector, at: inside), 200, "precondition: the stroke")
        select(manager, CGRect(x: 8, y: 20, width: 48, height: 24))
        manager.selectionLayerScope = .allVisibleLayers
        let steps = manager.history.undoStack.count

        manager.clearSelectionPixels()

        XCTAssertEqual(try alpha(manager, layer: raster, at: inside), 0, "the raster layer is cleared in the loop")
        XCTAssertGreaterThan(try alpha(manager, layer: raster, at: outside), 200, "and only in the loop")
        XCTAssertEqual(try alpha(manager, layer: vector, at: inside), 0, "the vector layer is cleared too")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one undo step for both layers")

        manager.undo()
        XCTAssertGreaterThan(try alpha(manager, layer: raster, at: inside), 200, "one Undo restores the raster layer")
        XCTAssertGreaterThan(try alpha(manager, layer: vector, at: inside), 200, "and the vector layer")

        manager.redo()
        XCTAssertEqual(try alpha(manager, layer: raster, at: inside), 0, "Redo clears both again")
        XCTAssertEqual(try alpha(manager, layer: vector, at: inside), 0)
    }

    func testClearOnThisLayerLeavesTheOtherLayerAlone() throws {
        let (manager, raster, vector) = fixture()
        select(manager, CGRect(x: 8, y: 20, width: 48, height: 24))
        manager.clearSelectionPixels()
        XCTAssertEqual(try alpha(manager, layer: vector, at: CGPoint(x: 32, y: 32)), 0)
        XCTAssertGreaterThan(try alpha(manager, layer: raster, at: CGPoint(x: 32, y: 32)), 200,
                             "This layer is unchanged: the raster layer below keeps its paint")
    }

    // MARK: - Move across layers (stage 2)

    /// Runs the main run loop until `condition` holds — the spanning Move's raster cut and landings are
    /// R1 jobs off main whose results land on main.
    private func spin(until condition: () -> Bool, _ message: String) {
        let deadline = Date().addingTimeInterval(10)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition(), message)
    }

    /// The fixture lassoed round the stroke's band (y 24…40, which cuts the red raster too), the
    /// switch on, Move tapped, and the float waited for.
    private func spanningFloat() -> (manager: CanvasManager, raster: Int, vector: Int) {
        let (manager, raster, vector) = fixture()
        select(manager, CGRect(x: 8, y: 24, width: 48, height: 16))
        manager.selectionLayerScope = .allVisibleLayers
        manager.toggleMove()
        spin(until: { manager.vectorFloat != nil }, "the spanning lift lands a float")
        return (manager, raster, vector)
    }

    private func nudge(_ manager: CanvasManager, dy: CGFloat) {
        guard var t = manager.vectorFloat?.frame.transform else { return XCTFail("no float to nudge") }
        t.position.y += dy
        manager.nudgeVectorFloat(to: t)
    }

    private func spinLandings(_ manager: CanvasManager) {
        spin(until: { manager.rasterMoveLandingsPending.isEmpty }, "every raster landing is written")
    }

    func testMoveWithAllLayersLiftsTheVectorAndTheRasterLayerIntoOneFloat() throws {
        let (manager, raster, vector) = spanningFloat()
        let float = try XCTUnwrap(manager.vectorFloat)
        XCTAssertEqual(float.parts.map(\.layerID), [manager.layers[vector].id], "the vector layer is a part")
        XCTAssertEqual(float.rasterParts.map(\.layerID), [manager.layers[raster].id],
                       "the raster layer is a part of the same float, not left behind")
        let rect = try XCTUnwrap(float.rasterParts.first?.pieceRect)
        XCTAssertEqual(rect, CGRect(x: 8, y: 24, width: 48, height: 16), "the piece is the loop's red")
    }

    func testOneNudgeMovesBothLayersAndOneUndoRestoresBoth() throws {
        let (manager, raster, vector) = spanningFloat()
        nudge(manager, dy: 20)
        spinLandings(manager)
        manager.toggleMove()   // set down
        XCTAssertNil(manager.vectorFloat)
        XCTAssertGreaterThan(try alpha(manager, layer: vector, at: CGPoint(x: 32, y: 52)), 0, "ink moved down")
        XCTAssertEqual(try alpha(manager, layer: vector, at: CGPoint(x: 32, y: 32)), 0, "ink left its place")
        XCTAssertEqual(try alpha(manager, layer: raster, at: CGPoint(x: 32, y: 30)), 0,
                       "the raster layer's red left the loop: a hole where the piece was")
        XCTAssertEqual(try alpha(manager, layer: raster, at: CGPoint(x: 32, y: 50)), 255, "the red piece landed")

        manager.undo()
        XCTAssertEqual(try alpha(manager, layer: raster, at: CGPoint(x: 32, y: 30)), 255,
                       "one Undo puts the raster layer back")
        XCTAssertGreaterThan(try alpha(manager, layer: vector, at: CGPoint(x: 32, y: 32)), 0,
                             "the same Undo puts the ink back")
        XCTAssertEqual(try alpha(manager, layer: vector, at: CGPoint(x: 32, y: 52)), 0)
    }

    func testASetDownBeforeTheLandingStillLandsTheRasterPiece() throws {
        let (manager, raster, _) = spanningFloat()
        nudge(manager, dy: 20)
        manager.toggleMove()   // set down while the landing may still be in flight
        XCTAssertNil(manager.vectorFloat)
        spinLandings(manager)
        XCTAssertEqual(try alpha(manager, layer: raster, at: CGPoint(x: 32, y: 30)), 0,
                       "the landing asked for before the set-down is written after it")
    }

    func testUndoOfTheSecondNudgePutsTheRasterPieceAtTheFirstNudgesPlace() throws {
        let (manager, raster, vector) = spanningFloat()
        nudge(manager, dy: 10)
        nudge(manager, dy: 10)
        spinLandings(manager)
        XCTAssertEqual(try alpha(manager, layer: raster, at: CGPoint(x: 32, y: 37)), 0,
                       "after two nudges (piece at y 44…60) the hole shows at y 37")
        manager.undo()
        spinLandings(manager)
        XCTAssertEqual(try alpha(manager, layer: raster, at: CGPoint(x: 32, y: 37)), 255,
                       "one Undo: the piece is back at the first nudge's place (y 34…50) on the raster layer")
        XCTAssertNotNil(manager.vectorFloat, "an Undo of a later nudge keeps the float up")
        manager.toggleMove()   // set down, so the ink is drawn rather than suppressed under the float
        XCTAssertGreaterThan(try alpha(manager, layer: vector, at: CGPoint(x: 32, y: 42)), 0,
                             "and the ink is at the first nudge's place too")
        XCTAssertEqual(try alpha(manager, layer: raster, at: CGPoint(x: 32, y: 37)), 255,
                       "setting down after the Undo leaves the raster layer where the Undo put it")
    }
}
