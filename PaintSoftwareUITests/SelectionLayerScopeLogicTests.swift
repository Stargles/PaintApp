import XCTest
import UIKit
import SwiftUI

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

    // MARK: - Fill (owner ruling, Dec 3: one fill on the selected layer, same as before)

    /// Every byte of the layer's shown cel, read through the flatten the compositor uses.
    private func bytes(_ manager: CanvasManager, layer: Int) throws -> [UInt8] {
        let image = try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[layer].cels[0], canvasSize: Self.size))
        return try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(image.cgImage)))
    }

    func testFillWithAllLayersOnFillsTheActiveVectorLayerOnlyAsOneUndoStep() throws {
        let (manager, raster, vector) = fixture()
        manager.brushColor = Color(.sRGB, red: 0, green: 0, blue: 1, opacity: 1)
        select(manager, CGRect(x: 8, y: 8, width: 48, height: 48))
        manager.selectionLayerScope = .allVisibleLayers
        XCTAssertEqual(try targetIndices(manager), [raster, vector], "precondition: the loop spans both layers")
        let rasterBefore = try bytes(manager, layer: raster)
        let vectorBefore = try bytes(manager, layer: vector)
        let elements = manager.layers[vector].cels[0].vector?.elements.count ?? 0
        let steps = manager.history.undoStack.count

        manager.fillSelection()

        XCTAssertEqual(manager.layers[vector].cels[0].vector?.elements.count, elements + 1,
                       "one fill element on the active layer")
        XCTAssertNotEqual(try bytes(manager, layer: vector), vectorBefore, "the active layer is filled")
        XCTAssertEqual(try bytes(manager, layer: raster), rasterBefore, "the other layer is not touched")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one undo step")

        manager.undo()
        XCTAssertEqual(manager.layers[vector].cels[0].vector?.elements.count, elements, "one Undo takes the fill away")
        XCTAssertEqual(try bytes(manager, layer: vector), vectorBefore)
        XCTAssertEqual(try bytes(manager, layer: raster), rasterBefore)
    }

    func testFillWithAllLayersOnFillsTheActiveRasterLayerOnlyAsOneUndoStep() throws {
        let (manager, raster, vector) = fixture()
        manager.currentLayerIndex = raster
        manager.brushColor = Color(.sRGB, red: 0, green: 0, blue: 1, opacity: 1)
        select(manager, CGRect(x: 8, y: 8, width: 48, height: 48))
        manager.selectionLayerScope = .allVisibleLayers
        XCTAssertEqual(try targetIndices(manager), [raster, vector], "precondition: the loop spans both layers")
        let rasterBefore = try bytes(manager, layer: raster)
        let elements = manager.layers[vector].cels[0].vector?.elements.count ?? 0
        let steps = manager.history.undoStack.count

        manager.fillSelection()

        XCTAssertNotEqual(try bytes(manager, layer: raster), rasterBefore, "the active raster layer is filled")
        XCTAssertEqual(manager.layers[vector].cels[0].vector?.elements.count, elements,
                       "the vector layer gains nothing")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one undo step")
        manager.undo()
        XCTAssertEqual(try bytes(manager, layer: raster), rasterBefore, "one Undo restores it")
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

    // MARK: - Copy, Cut, Duplicate and To New Layer across layers (stage 3)

    /// The RGBA of `image` at a point of its own picture, read through the flatten the compositor uses.
    private func pixel(_ image: UIImage, at point: CGPoint) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let cg = try XCTUnwrap(image.cgImage)
        let bytes = try XCTUnwrap(CanvasFixture.rgbaBytes(cg))
        let x = Int(point.x * CGFloat(cg.width) / image.size.width)
        let y = Int(point.y * CGFloat(cg.height) / image.size.height)
        let i = (y * cg.width + x) * 4
        return (bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3])
    }

    private func copiedPicture(_ manager: CanvasManager, cut: Bool = false) throws -> UIImage {
        UIPasteboard.general.items = []
        let started = MainActor.assumeIsolated { cut ? manager.cutSelectionToPasteboard() : manager.copySelectionToPasteboard() }
        XCTAssertTrue(started, "the copy is started")
        spin(until: { UIPasteboard.general.hasImages }, "the merged picture reaches the pasteboard")
        return try XCTUnwrap(UIPasteboard.general.image)
    }

    func testCopyWithAllLayersPutsTheMergedPictureOnThePasteboard() throws {
        let (manager, _, _) = fixture()
        select(manager, CGRect(x: 8, y: 24, width: 48, height: 16))
        manager.selectionLayerScope = .allVisibleLayers
        let picture = try copiedPicture(manager)
        XCTAssertEqual(picture.size, CGSize(width: 48, height: 16), "the loop's box is what is copied")
        let ink = try pixel(picture, at: CGPoint(x: 24, y: 8))      // canvas (32, 32): the stroke over the red
        XCTAssertEqual([ink.r, ink.g, ink.b, ink.a], [0, 0, 0, 255], "the vector layer's stroke is in the picture")
        let paper = try pixel(picture, at: CGPoint(x: 24, y: 1))    // canvas (32, 25): red only
        XCTAssertEqual([paper.r, paper.g, paper.b, paper.a], [255, 0, 0, 255],
                       "and the raster layer's red under it: both layers merged")
    }

    func testCopyWithAllLayersLeavesOutALayerTheArtistHid() throws {
        let (manager, raster, _) = fixture()
        manager.layers[raster].isVisible = false
        select(manager, CGRect(x: 8, y: 24, width: 48, height: 16))
        manager.selectionLayerScope = .allVisibleLayers
        let picture = try copiedPicture(manager)
        XCTAssertEqual(try pixel(picture, at: CGPoint(x: 24, y: 1)).a, 0, "a hidden layer is not in the picture as seen")
        XCTAssertEqual(try pixel(picture, at: CGPoint(x: 24, y: 8)).a, 255, "the visible one is")
    }

    func testCopyOfATappedSetWithAllLayersCopiesOnlyTheLayerTheObjectsLiveOn() throws {
        let (manager, _, vector) = fixture()
        let path = CGPath(rect: CGRect(x: 8, y: 24, width: 48, height: 16), transform: nil)
        let stroke = try XCTUnwrap(manager.layers[vector].cels[0].vector?.elements.first?.id)
        manager.selection = Selection(path: path, bounds: path.boundingBoxOfPath,
            objects: SelectedObjects(layerID: manager.layers[vector].id, celID: manager.layers[vector].cels[0].id,
                                     elements: [stroke]))
        manager.selectionLayerScope = .allVisibleLayers
        let picture = try copiedPicture(manager)
        XCTAssertEqual(try pixel(picture, at: CGPoint(x: 24, y: 8)).a, 255, "the tapped stroke is copied")
        XCTAssertEqual(try pixel(picture, at: CGPoint(x: 24, y: 1)).a, 0,
                       "a tapped set stays on its own layer: the raster layer's red is not in the picture")
    }

    func testCopyOnThisLayerStillCopiesOnlyTheActiveLayer() throws {
        let (manager, _, _) = fixture()
        select(manager, CGRect(x: 8, y: 24, width: 48, height: 16))
        let picture = try copiedPicture(manager)
        XCTAssertEqual(try pixel(picture, at: CGPoint(x: 24, y: 1)).a, 0, "This layer: the raster layer's red is not copied")
    }

    func testCutWithAllLayersCopiesTheMergedPictureThenClearsBothLayersInOneStep() throws {
        let (manager, raster, vector) = fixture()
        select(manager, CGRect(x: 8, y: 24, width: 48, height: 16))
        manager.selectionLayerScope = .allVisibleLayers
        let steps = manager.history.undoStack.count
        let picture = try copiedPicture(manager, cut: true)
        XCTAssertEqual(try pixel(picture, at: CGPoint(x: 24, y: 1)).r, 255, "the red was copied")
        spin(until: { (try? self.alpha(manager, layer: raster, at: CGPoint(x: 32, y: 30))) == 0 }, "the raster layer is cleared")
        XCTAssertEqual(try alpha(manager, layer: vector, at: CGPoint(x: 32, y: 32)), 0, "and the vector layer")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one undo step")
    }

    func testToNewLayerWithAllLayersMakesOneNewLayerPerSourceAndOneUndoStepTakesThemBack() throws {
        let (manager, raster, vector) = fixture()
        select(manager, CGRect(x: 8, y: 24, width: 48, height: 16))
        manager.selectionLayerScope = .allVisibleLayers
        let steps = manager.history.undoStack.count
        let before = manager.layers.map(\.id)

        manager.moveSelectionToNewLayer()
        spin(until: { manager.layers.count == 4 }, "one new layer per source layer: 2 become 4")
        XCTAssertEqual(manager.layers.map(\.kind), [.raster, .raster, .vector, .vector],
                       "each copy sits directly above its own source, and is the same kind")
        XCTAssertEqual([manager.layers[0].id, manager.layers[2].id], before, "the sources are where they were")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one undo step for both layers")
        XCTAssertEqual(try alpha(manager, layer: 0, at: CGPoint(x: 32, y: 30)), 0, "the raster source lost the loop")
        XCTAssertEqual(try alpha(manager, layer: 0, at: CGPoint(x: 32, y: 4)), 255, "and only the loop")
        XCTAssertEqual(try alpha(manager, layer: 1, at: CGPoint(x: 32, y: 30)), 255, "the new raster layer holds it")
        XCTAssertEqual(try alpha(manager, layer: 1, at: CGPoint(x: 32, y: 4)), 0, "and nothing else")
        XCTAssertEqual(try alpha(manager, layer: 2, at: CGPoint(x: 32, y: 32)), 0, "the vector source lost the stroke")
        XCTAssertGreaterThan(try alpha(manager, layer: 3, at: CGPoint(x: 32, y: 32)), 200, "the new vector layer holds it")
        XCTAssertNil(manager.selection, "the selection goes with what it held, as the single-layer To New Layer")
        _ = (raster, vector)

        manager.undo()
        XCTAssertEqual(manager.layers.map(\.id), before, "one Undo takes both new layers away")
        XCTAssertGreaterThan(try alpha(manager, layer: 0, at: CGPoint(x: 32, y: 30)), 200, "and gives the raster ink back")
        XCTAssertGreaterThan(try alpha(manager, layer: 1, at: CGPoint(x: 32, y: 32)), 200, "and the vector ink")
        manager.redo()
        XCTAssertEqual(manager.layers.count, 4, "Redo makes both again")
        XCTAssertEqual(try alpha(manager, layer: 1, at: CGPoint(x: 32, y: 30)), 255)
        XCTAssertEqual(try alpha(manager, layer: 2, at: CGPoint(x: 32, y: 32)), 0)
    }

    func testToNewLayerAcrossLayersMakesNoLayerForASourceTheLoopCaughtNothingOn() throws {
        let (manager, _, _) = fixture()
        select(manager, CGRect(x: 8, y: 0, width: 48, height: 10))    // the red paper only; the stroke is at y 29…35
        manager.selectionLayerScope = .allVisibleLayers
        manager.moveSelectionToNewLayer()
        spin(until: { manager.layers.count == 3 }, "only the raster layer got a copy")
        XCTAssertEqual(manager.layers.map(\.kind), [.raster, .raster, .vector])
    }

    func testASecondTapWhileTheFirstIsInFlightIsRefusedNotQueued() throws {
        let (manager, _, _) = fixture()
        select(manager, CGRect(x: 8, y: 24, width: 48, height: 16))
        manager.selectionLayerScope = .allVisibleLayers
        manager.moveSelectionToNewLayer()
        MainActor.assumeIsolated { manager.beginDuplicate() }   // the lift is still being cut off main
        spin(until: { manager.layers.count == 4 }, "the first tap lands")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(manager.layers.count, 4, "the second tap made nothing")
        XCTAssertNil(manager.vectorFloat, "no Duplicate box: the second tap did not replace the first")
        XCTAssertEqual(try alpha(manager, layer: 0, at: CGPoint(x: 32, y: 30)), 0,
                       "the first tap (To New Layer) is the one that ran: its source lost the loop")
    }

    func testDuplicateWithAllLayersCopiesEachLayerKeepsTheSourcesAndLiftsOnlyTheCopies() throws {
        let (manager, _, _) = fixture()
        select(manager, CGRect(x: 8, y: 24, width: 48, height: 16))
        manager.selectionLayerScope = .allVisibleLayers
        let steps = manager.history.undoStack.count
        let before = manager.layers.map(\.id)

        MainActor.assumeIsolated { manager.beginDuplicate() }
        spin(until: { manager.vectorFloat != nil }, "the copies are lifted into a Move box")
        XCTAssertEqual(manager.layers.map(\.kind), [.raster, .raster, .vector, .vector], "one copy per source layer")
        XCTAssertEqual([manager.layers[0].id, manager.layers[2].id], before, "the sources are where they were")
        XCTAssertGreaterThan(try alpha(manager, layer: 0, at: CGPoint(x: 32, y: 30)), 200, "the raster source keeps its ink")
        XCTAssertGreaterThan(try alpha(manager, layer: 2, at: CGPoint(x: 32, y: 32)), 200, "the vector source keeps its ink")
        let float = try XCTUnwrap(manager.vectorFloat)
        XCTAssertTrue(float.spansLayers)
        XCTAssertEqual(float.rasterParts.map(\.layerID), [manager.layers[1].id], "the box holds the raster copy, not its source")
        XCTAssertEqual(float.parts.map(\.layerID), [manager.layers[3].id], "and the vector copy, not its source")

        nudge(manager, dy: 20)
        spinLandings(manager)
        manager.toggleMove()   // set down
        XCTAssertGreaterThan(try alpha(manager, layer: 0, at: CGPoint(x: 32, y: 30)), 200, "the source did not move")
        XCTAssertEqual(try alpha(manager, layer: 1, at: CGPoint(x: 32, y: 30)), 0, "the copy moved off the loop")
        XCTAssertEqual(try alpha(manager, layer: 1, at: CGPoint(x: 32, y: 50)), 255, "to where it was dragged")
        XCTAssertEqual(manager.history.undoStack.count, steps + 2, "one step for the copies, one for the drag")

        manager.undo()   // the drag
        manager.undo()   // the copies
        XCTAssertEqual(manager.layers.map(\.id), before, "two Undos take the copies away and nothing else")
        XCTAssertGreaterThan(try alpha(manager, layer: 0, at: CGPoint(x: 32, y: 30)), 200)
        XCTAssertGreaterThan(try alpha(manager, layer: 1, at: CGPoint(x: 32, y: 32)), 200)
    }

    // MARK: - Edit band across layers (TODO 15 stage 4)

    private let black = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
    private let red = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)

    /// A red raster layer at 0, then **two vector layers** (1 and 2), each with one black stroke inside
    /// the loop — a 6 pt line at y 24 on layer 1 and a 10 pt line at y 44 on layer 2 — the switch on,
    /// the membership Enclosed (so no stroke is split and every id stays), the loop round both lines.
    private func editFixture() throws -> (manager: CanvasManager, strokes: [Int: UUID]) {
        let (manager, _, first) = fixture()
        // The fixture's stroke (y 32) becomes layer 1's line: replace it so the two lines are apart.
        let one = try XCTUnwrap(manager.layers[first].cels[0].vector)
        one.restoreElements([], changedInk: nil, rewriting: [])
        func line(_ y: CGFloat, _ size: CGFloat) -> VectorStroke {
            VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: black, size: size, opacity: 1,
                         samples: [VectorSample(x: 16, y: y, pressure: 1), VectorSample(x: 32, y: y, pressure: 1),
                                   VectorSample(x: 48, y: y, pressure: 1)], composite: .paint)
        }
        let a = line(24, 6), b = line(44, 10)
        one.addStroke(a)
        manager.addVectorLayer()
        let second = manager.currentLayerIndex
        try XCTUnwrap(manager.layers[second].cels[0].vector).addStroke(b)
        manager.selectionMembership = .enclosed
        select(manager, CGRect(x: 8, y: 12, width: 48, height: 44))
        manager.selectionLayerScope = .allVisibleLayers
        return (manager, [first: a.id, second: b.id])
    }

    /// A layer's shown cel flattened: the pixel at `point`, as RGBA.
    private func pixel(_ manager: CanvasManager, layer: Int, at point: CGPoint) throws -> [UInt8] {
        let image = try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[layer].cels[0], canvasSize: Self.size))
        let cg = try XCTUnwrap(image.cgImage)
        let bytes = try XCTUnwrap(CanvasFixture.rgbaBytes(cg))
        let i = (Int(point.y) * cg.width + Int(point.x)) * 4
        return Array(bytes[i..<i + 4])
    }

    private func stroke(_ manager: CanvasManager, layer: Int) throws -> VectorStroke {
        try XCTUnwrap(manager.layers[layer].cels[0].vector?.elements.compactMap(\.stroke).first)
    }

    /// The live window's own picture at `point`, as RGBA — what the host draws while the finger is down.
    private func heldPixel(_ edit: LiveCelContentEdit, at point: CGPoint) throws -> [UInt8] {
        let shown = try XCTUnwrap(edit.presentation(placement: .identity), "the window has a picture")
        let cg = try XCTUnwrap(shown.image.cgImage)
        let bytes = try XCTUnwrap(CanvasFixture.rgbaBytes(cg))
        let x = Int(point.x - shown.window.minX), y = Int(point.y - shown.window.minY)
        let i = (y * cg.width + x) * 4
        return Array(bytes[i..<i + 4])
    }

    func testAColourDragAcrossLayersHoldsOneWindowPerVectorCelAndWritesNothingUntilRelease() throws {
        let (manager, _) = try editFixture()
        let steps = manager.history.undoStack.count
        var moved = 0
        manager.onHeldPictureMoved = { moved += 1 }

        manager.previewSelectionEdit(.color(red))

        XCTAssertEqual(Set(manager.liveCelContentEdits.map(\.layerID)), [manager.layers[1].id, manager.layers[2].id],
                       "one held window per taken vector layer, and none for the raster layer")
        let hosts = MainActor.assumeIsolated { Set(manager.heldHostLayerIndices) }
        XCTAssertEqual(hosts, [1, 2], "both vector hosts keep drawing while it is held")
        XCTAssertEqual(moved, 1, "a tick tells the canvas once, not once per layer")
        XCTAssertEqual(try stroke(manager, layer: 1).color, black, "nothing is written to layer 1")
        XCTAssertEqual(try stroke(manager, layer: 2).color, black, "nor to layer 2")
        XCTAssertEqual(manager.history.undoStack.count, steps, "no undo step during the drag")
        let first = try XCTUnwrap(manager.liveCelContentEdit(onLayer: manager.layers[1].id))
        let second = try XCTUnwrap(manager.liveCelContentEdit(onLayer: manager.layers[2].id))
        XCTAssertEqual(try heldPixel(first, at: CGPoint(x: 32, y: 24)).prefix(3), [255, 0, 0], "layer 1's window draws red")
        XCTAssertEqual(try heldPixel(second, at: CGPoint(x: 32, y: 44)).prefix(3), [255, 0, 0], "layer 2's window draws red")

        manager.previewSelectionEdit(.color(CodableColor(red: 0, green: 0, blue: 1, alpha: 1)))
        XCTAssertEqual(moved, 2)
        XCTAssertEqual(manager.liveCelContentEdits.map(\.tick), [2, 2], "every window moved on the second tick")
        XCTAssertEqual(try heldPixel(try XCTUnwrap(manager.liveCelContentEdit(onLayer: manager.layers[2].id)),
                                     at: CGPoint(x: 32, y: 44)).prefix(3), [0, 0, 255], "the newest value, not the first")
    }

    func testReleaseWritesBothLayersAsOneStepAndOneUndoRestoresBoth() throws {
        let (manager, ids) = try editFixture()
        let steps = manager.history.undoStack.count
        manager.previewSelectionEdit(.color(red))

        XCTAssertTrue(manager.commitSelectionEdit(), "release commits")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one step for both layers, never one per layer")
        XCTAssertEqual(manager.history.undoStack.last?.label, .recolorSelection)
        XCTAssertTrue(manager.liveCelContentEdits.isEmpty, "the windows are gone")
        for layer in [1, 2] {
            XCTAssertEqual(try stroke(manager, layer: layer).color, red, "layer \(layer) is red")
            XCTAssertEqual(try stroke(manager, layer: layer).id, ids[layer], "an edit in place: the id is kept")
        }
        XCTAssertGreaterThan(try pixel(manager, layer: 1, at: CGPoint(x: 32, y: 24))[0], 200, "layer 1 draws red")
        XCTAssertEqual(try pixel(manager, layer: 1, at: CGPoint(x: 32, y: 24))[1], 0)
        XCTAssertGreaterThan(try pixel(manager, layer: 2, at: CGPoint(x: 32, y: 44))[0], 200, "layer 2 draws red")

        manager.undo()
        XCTAssertEqual(manager.history.undoStack.count, steps, "one Undo takes the whole edit back")
        for layer in [1, 2] { XCTAssertEqual(try stroke(manager, layer: layer).color, black, "layer \(layer) is black again") }
        XCTAssertEqual(try pixel(manager, layer: 2, at: CGPoint(x: 32, y: 44))[0], 0, "and draws black")
        manager.redo()
        for layer in [1, 2] { XCTAssertEqual(try stroke(manager, layer: layer).color, red, "Redo: layer \(layer) red") }
    }

    func testSizeAndOpacityAcrossLayersEachCommitOneStepOnBothLayers() throws {
        let (manager, _) = try editFixture()
        let steps = manager.history.undoStack.count
        XCTAssertEqual(try pixel(manager, layer: 1, at: CGPoint(x: 32, y: 32))[3], 0, "precondition: a 6 pt line misses y 32")

        manager.previewSelectionEdit(.size(20))
        XCTAssertTrue(manager.commitSelectionEdit())
        XCTAssertEqual(manager.history.undoStack.count, steps + 1)
        XCTAssertEqual(try stroke(manager, layer: 1).size, 20)
        XCTAssertEqual(try stroke(manager, layer: 2).size, 20)
        XCTAssertGreaterThan(try pixel(manager, layer: 1, at: CGPoint(x: 32, y: 32))[3], 200, "the 20 pt line now covers y 32")

        manager.previewSelectionEdit(.opacity(0.5))
        XCTAssertTrue(manager.commitSelectionEdit())
        XCTAssertEqual(manager.history.undoStack.count, steps + 2)
        XCTAssertEqual(try stroke(manager, layer: 1).opacity, 0.5)
        XCTAssertEqual(try stroke(manager, layer: 2).opacity, 0.5)

        manager.undo()
        XCTAssertEqual(try stroke(manager, layer: 1).opacity, 1, "one Undo: opacity back on layer 1")
        XCTAssertEqual(try stroke(manager, layer: 2).opacity, 1, "and on layer 2")
        XCTAssertEqual(try stroke(manager, layer: 2).size, 20, "Size is its own step")
    }

    func testTheRasterLayerInTheSelectionIsUntouchedByTheVectorStyles() throws {
        let (manager, _) = try editFixture()
        let rasterBefore = try pixel(manager, layer: 0, at: CGPoint(x: 32, y: 24))
        let rasterBaked = manager.layers[0].cels[0].bakedImage
        XCTAssertGreaterThan(rasterBefore[0], 200, "precondition: the raster layer is red paper in the loop")
        let stepsBefore = manager.history.undoStack.count

        manager.previewSelectionEdit(.color(CodableColor(red: 0, green: 1, blue: 0, alpha: 1)))
        XCTAssertFalse(manager.liveCelContentEdits.contains { $0.layerID == manager.layers[0].id },
                       "the raster layer gets no window")
        XCTAssertTrue(manager.commitSelectionEdit())
        manager.previewSelectionEdit(.size(30))
        XCTAssertTrue(manager.commitSelectionEdit())
        manager.applyBrushToSelection()

        XCTAssertEqual(try pixel(manager, layer: 0, at: CGPoint(x: 32, y: 24)), rasterBefore,
                       "Colour, Size and Brush leave the raster layer's pixels alone")
        XCTAssertTrue(manager.layers[0].cels[0].bakedImage === rasterBaked, "and its stored picture is the same object")
        XCTAssertEqual(manager.history.undoStack.count, stepsBefore + 3,
                       "Colour, Size and Brush are one step each: the raster layer adds none of its own")
    }

    func testTheReadoutTalliesEveryTakenLayersInkAndSaysMixed() throws {
        let (manager, _) = try editFixture()
        let style = manager.selectionStyle
        XCTAssertEqual(style.color, black)
        XCTAssertFalse(style.colorIsMixed)
        XCTAssertTrue(style.sizeIsMixed, "6 pt on one layer and 10 pt on the other: Mixed across layers")
        XCTAssertNil(manager.selectionEditUnavailableReason, "a vector layer is taken, so the band is on")

        manager.selectionLayerScope = .thisLayer
        XCTAssertFalse(manager.selectionStyle.sizeIsMixed, "This layer reads only the active layer's line")
    }

    func testTheBandIsRefusedWhenNoTakenLayerIsVector() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        CanvasFixture.setBakedContent(manager, layerIndex: 0,
                                      CanvasFixture.solidImage(.red, rect: CGRect(origin: .zero, size: Self.size)))
        select(manager, CGRect(x: 8, y: 8, width: 48, height: 48))
        manager.selectionLayerScope = .allVisibleLayers
        XCTAssertEqual(manager.selectionEditUnavailableReason, "Colour, Size and Opacity work on vector layers only.")
        XCTAssertEqual(manager.applyBrushUnavailableReason, "Apply Brush works on vector layers only.")
        manager.previewSelectionEdit(.color(red))
        XCTAssertNil(manager.selectionEdit, "no session opens")
        XCTAssertTrue(manager.liveCelContentEdits.isEmpty)
    }

    func testBrushAcrossLayersRepointsEveryLayersStrokesAsOneStep() throws {
        let (manager, _) = try editFixture()
        let picked = Brush(id: UUID(), name: "Soft sparse", tip: .round, size: 8,
                           dab: BrushDabSettings(spacing: 0.7, hardness: 0.05))
        manager.selectPreset(picked, for: .brush)
        let steps = manager.history.undoStack.count

        manager.applyBrushToSelection()

        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one step for both layers")
        XCTAssertEqual(manager.history.undoStack.last?.label, .applyBrushToSelection)
        for layer in [1, 2] { XCTAssertEqual(try stroke(manager, layer: layer).brush, picked, "layer \(layer) re-pointed") }
        manager.undo()
        for layer in [1, 2] {
            XCTAssertEqual(try stroke(manager, layer: layer).brush, TestBrushes.hardRound, "Undo: layer \(layer) back")
        }
    }

    func testClearingTheSelectionMidDragThrowsEveryWindowAwayAndWritesNothing() throws {
        let (manager, _) = try editFixture()
        let steps = manager.history.undoStack.count
        manager.previewSelectionEdit(.color(red))
        XCTAssertEqual(manager.liveCelContentEdits.count, 2)

        manager.deselect()

        XCTAssertNil(manager.selectionEdit)
        XCTAssertTrue(manager.liveCelContentEdits.isEmpty, "every window is gone")
        XCTAssertNotEqual(manager.history.undoStack.last?.label, .recolorSelection, "no edit step was recorded: \(String(describing: manager.history.undoStack.last?.label))")
        XCTAssertLessThanOrEqual(manager.history.undoStack.count, steps + 1, "at most the deselect's own step")
        for layer in [1, 2] { XCTAssertEqual(try stroke(manager, layer: layer).color, black) }
    }

    func testASpanningDragSurvivesTheActiveLayerChanging() throws {
        let (manager, _) = try editFixture()
        manager.previewSelectionEdit(.color(red))
        manager.currentLayerIndex = 0
        XCTAssertNotNil(manager.selectionEdit, "a spanning drag belongs to no one layer")
        XCTAssertEqual(manager.liveCelContentEdits.count, 2)
        XCTAssertTrue(manager.commitSelectionEdit())
        XCTAssertEqual(try stroke(manager, layer: 1).color, red)
        XCTAssertEqual(try stroke(manager, layer: 2).color, red)
    }
}
