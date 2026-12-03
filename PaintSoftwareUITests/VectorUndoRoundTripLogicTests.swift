import XCTest
import UIKit
import CoreGraphics

/// **Every vector edit's Undo and Redo put the display list back exactly** — TODO 16. A step holds only
/// the elements its edit changed (`VectorElementsDelta`), so the list a press leaves is *rebuilt* from the
/// list on screen and the delta. These drive the artist's verbs through `CanvasManager`, record the list
/// after each one, then undo all and redo all and compare **ids, order and content** at every step — the
/// owner's ruling that Undo restores exactly, including the pieces a lasso split makes
/// (LASSO_MOVE.md §5, "split strokes become two").
final class VectorUndoRoundTripLogicTests: XCTestCase {

    private static let size = CanvasFixture.canvasSize   // 64 × 64
    private let black = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
    private let red = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)

    private func line(_ y: CGFloat, size: CGFloat = 4, from x0: CGFloat = 4, to x1: CGFloat = 60) -> VectorStroke {
        VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: black, size: size, opacity: 1,
                     samples: StrokeSamples((0...8).map { step in
                         VectorSample(x: x0 + (x1 - x0) * CGFloat(step) / 8, y: y, pressure: 1)
                     }, channels: .pressureOnly), composite: .paint)
    }

    private func nib(_ size: CGFloat) -> Brush { Brush(name: "Round", tip: .round, size: size) }

    private func gesture(_ points: [CGPoint]) -> StrokeSamples {
        StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) }, channels: .pressureOnly)
    }

    private func select(_ manager: CanvasManager, _ rect: CGRect) {
        let path = CGPath(rect: rect, transform: nil)
        manager.selection = Selection(path: path, bounds: path.boundingBoxOfPath)
    }

    /// Two lists are the same: ids, order and every element's value.
    private func assertSame(_ actual: [VectorElement], _ expected: [VectorElement], _ message: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.map(\.id), expected.map(\.id), "\(message): ids and order", file: file, line: line)
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        XCTAssertTrue(actual == expected, "\(message): content",
                      file: file, line: line)
    }

    /// Records `canvases`' lists under the current undo depth, so a step's boundary has a picture.
    private final class Tape {
        let manager: CanvasManager
        let canvases: [VectorCanvas]
        private(set) var states: [Int: [[VectorElement]]] = [:]
        init(_ manager: CanvasManager, _ canvases: [VectorCanvas]) {
            self.manager = manager
            self.canvases = canvases
            mark()
        }
        func mark() { states[manager.history.undoStack.count] = canvases.map(\.elements) }
    }

    /// Undo every step and redo every step, comparing every list at every boundary.
    private func assertEveryStepRoundTrips(_ tape: Tape, file: StaticString = #filePath, line: UInt = #line) {
        let manager = tape.manager
        var depth = manager.history.undoStack.count
        let top = depth
        XCTAssertGreaterThan(top, 0, "the scenario recorded steps", file: file, line: line)
        while manager.history.canUndo, depth > 0 {
            manager.undo()
            depth -= 1
            for (index, canvas) in tape.canvases.enumerated() {
                assertSame(canvas.elements, tape.states[depth]?[index] ?? [], "undo to depth \(depth)", file: file, line: line)
            }
        }
        XCTAssertEqual(depth, 0, file: file, line: line)
        while manager.history.canRedo, depth < top {
            manager.redo()
            depth += 1
            for (index, canvas) in tape.canvases.enumerated() {
                assertSame(canvas.elements, tape.states[depth]?[index] ?? [], "redo to depth \(depth)", file: file, line: line)
            }
        }
        XCTAssertEqual(depth, top, file: file, line: line)
    }

    private func vectorFixture() throws -> (manager: CanvasManager, vector: VectorCanvas, layer: Int) {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.addVectorLayer()
        let layer = manager.currentLayerIndex
        let vector = try XCTUnwrap(manager.layers[layer].cels[0].vector)
        for y in stride(from: CGFloat(8), through: 56, by: 8) { vector.addStroke(line(y)) }
        manager.history.removeAll()
        return (manager, vector, layer)
    }

    /// Stroke add, the three erase modes, a lasso Move that splits strokes, a recolour, Apply Brush and
    /// Clear — each an artist's verb, each one or more steps, undone and redone together.
    func testStrokesEraseMoveRecolourBrushAndClearAllRoundTripExactly() throws {
        let (manager, vector, layer) = try vectorFixture()
        let tape = Tape(manager, [vector])
        let originalIDs = vector.elements.map(\.id)

        // A stroke added the way the stroke view registers it.
        let before = vector.elements
        vector.addStroke(line(60, size: 3, from: 10, to: 50))
        manager.registerVectorElementsUndo(vectorCanvas: vector, oldElements: before, newElements: vector.elements,
                                           layerID: manager.layers[layer].id, celID: manager.layers[layer].cels[0].id,
                                           label: .brushStroke, swap: .addsAndRemoves(ink: nil))
        tape.mark()

        // The three eraser modes through the universal eraser. Mode 1 punches and cuts, Mode 2 cuts at
        // the footprint, Mode 3 (To Cross) deletes the line under the tip.
        manager.commitUniversalErase(runs: [gesture([CGPoint(x: 30, y: 4), CGPoint(x: 30, y: 20)])],
                                     brush: nib(6), size: 6, opacity: 1, mode: .erase, seed: 1)
        tape.mark()
        manager.commitUniversalErase(runs: [gesture([CGPoint(x: 50, y: 20), CGPoint(x: 50, y: 44)])],
                                     brush: nib(6), size: 6, opacity: 1, mode: .cutPoints, seed: 2)
        tape.mark()
        var sessions = manager.beginUniversalIntersectionCut()
        _ = manager.resolveUniversalIntersectionCut(at: CGPoint(x: 20, y: 56), brush: nib(6), size: 6, sessions: &sessions)
        manager.endUniversalIntersectionCut(sessions)
        tape.mark()
        XCTAssertGreaterThanOrEqual(manager.history.undoStack.count, 3, "an erase step each")

        // A lasso Move that splits what its loop crosses, nudged twice.
        let idsBeforeMove = Set(vector.elements.map(\.id))
        select(manager, CGRect(x: 34, y: 28, width: 30, height: 24))
        XCTAssertTrue(manager.beginVectorLassoMove())
        var transform = try XCTUnwrap(manager.vectorFloat?.frame.transform)
        for dx: CGFloat in [3, 3] {
            transform.position = CGPoint(x: transform.position.x + dx, y: transform.position.y + 2)
            manager.nudgeVectorFloat(to: transform)
            tape.mark()
        }
        manager.commitVectorFloatIfNeeded()
        tape.mark()
        XCTAssertFalse(Set(vector.elements.map(\.id)).isSubset(of: idsBeforeMove),
                       "premise: the loop split a stroke, so the move made new pieces")

        // Recolour, Apply Brush and Clear, on a selection of the whole cel.
        select(manager, CGRect(origin: .zero, size: Self.size))
        manager.previewSelectionEdit(.color(red))
        XCTAssertTrue(manager.commitSelectionEdit())
        tape.mark()
        manager.selectPreset(Brush(id: UUID(), name: "Soft", tip: .round, size: 8,
                                   dab: BrushDabSettings(spacing: 0.7, hardness: 0.05)), for: .brush)
        manager.applyBrushToSelection()
        tape.mark()
        select(manager, CGRect(x: 0, y: 0, width: 64, height: 32))
        manager.clearSelectionPixels()
        tape.mark()

        XCTAssertTrue(originalIDs.contains { id in !vector.elements.contains { $0.id == id } }, "premise: something was removed")
        assertEveryStepRoundTrips(tape)
    }

    /// The Edit band across layers: one release writes two cels as one step, and Clear across layers
    /// empties both — one press each takes both back, element for element.
    func testTheEditBandAndClearAcrossLayersRoundTripExactly() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.addVectorLayer()
        let first = try XCTUnwrap(manager.layers[manager.currentLayerIndex].cels[0].vector)
        first.addStroke(line(24, size: 6, from: 16, to: 48))
        manager.addVectorLayer()
        let second = try XCTUnwrap(manager.layers[manager.currentLayerIndex].cels[0].vector)
        second.addStroke(line(44, size: 10, from: 16, to: 48))
        manager.history.removeAll()
        manager.selectionMembership = .enclosed
        select(manager, CGRect(x: 8, y: 12, width: 48, height: 44))
        manager.selectionLayerScope = .allVisibleLayers
        let tape = Tape(manager, [first, second])

        manager.previewSelectionEdit(.color(red))
        XCTAssertTrue(manager.commitSelectionEdit())
        tape.mark()
        XCTAssertEqual(manager.history.undoStack.count, 1, "one step for both layers")
        manager.clearSelectionPixels()
        tape.mark()
        XCTAssertEqual(manager.history.undoStack.count, 2, "one step for both layers")
        XCTAssertEqual(first.elements.count + second.elements.count, 0, "premise: Clear emptied both layers")

        assertEveryStepRoundTrips(tape)
    }
}
