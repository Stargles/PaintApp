import XCTest
import UIKit

/// **The raster Move's lift and set-down run on their lanes, never on main** (BUGS.md Dec 6, SCHEDULER.md rules 1–2: on
/// main at 5000² the lift took ~100 ms and the set-down 40–104 ms). Main asks and swaps pointers; the scheduler's trace
/// names each as an answer it ran. While either computes, the Liquify lift's rules hold (LIQUIFY.md §8.3).
final class MoveLaneLogicTests: XCTestCase {
    private let size = CanvasFixture.canvasSize

    /// A raster cel holding a red block, with a loop round it.
    private func lassoed() throws -> CanvasManager {
        let manager = CanvasFixture.manager()
        let image = CanvasFixture.solidImage(.red, rect: CGRect(x: 10, y: 10, width: 12, height: 12))
        manager.layers[0].cels[0].raster = try CanvasFixture.rasterTexture(image, size: size, strokeCount: 1)
        let loop = CGRect(x: 8, y: 8, width: 16, height: 16)
        manager.selection = Selection(path: CGPath(rect: loop, transform: nil), bounds: loop)
        manager.history.removeAll()
        return manager
    }

    /// A lifted piece, slid 20 points right.
    private func lifted() throws -> CanvasManager {
        let manager = try lassoed()
        manager.beginMove()
        XCTAssertTrue(manager.settleMove(), "PREMISE: the lift lands")
        manager.floatingPiece?.transform.position.x += 20
        return manager
    }

    // MARK: The lift

    func testTheLiftIsAJobOnItsLaneAndMainOnlyAsks() throws {
        let manager = try lassoed()
        let started = Scheduler.shared.stats.started
        manager.beginMove()
        XCTAssertNil(manager.floatingPiece, "main cut nothing: the box comes up when the lane's lift lands")
        XCTAssertNotNil(manager.moveLift, "the lift is on its lane")
        XCTAssertTrue(manager.settleMove())
        let piece = try XCTUnwrap(manager.floatingPiece, "the lift landed")
        XCTAssertEqual(piece.baseSize, CGSize(width: 16, height: 16))
        XCTAssertNotNil(piece.remainderPreview, "the hole is cut too")
        XCTAssertGreaterThan(Scheduler.shared.stats.started, started, "the scheduler ran it")
        XCTAssertEqual(Scheduler.shared.stats.lastAnswer?.name, "move lift", "an answer named for the trace")
        XCTAssertFalse(manager.history.canUndo, "a lift records nothing")
    }

    /// The lift wrote nothing, so an edit started meanwhile means the artist moved on: it is dropped (rule 4).
    func testAnEditStartedDuringTheLiftDropsIt() throws {
        let manager = try lassoed()
        manager.beginMove()
        XCTAssertTrue(manager.beginCanvasEdit())
        XCTAssertNil(manager.moveLift)
        XCTAssertTrue(manager.settleMove())
        XCTAssertNil(manager.floatingPiece, "nothing comes up after the artist moved on")
    }

    /// A second press of Move while the lift computes puts nothing down — nothing came up.
    func testASecondPressOfMoveDropsTheLift() throws {
        let manager = try lassoed()
        manager.toggleMove()
        XCTAssertNotNil(manager.moveLift, "PREMISE: the first press lifts on the lane")
        manager.toggleMove()
        XCTAssertTrue(manager.settleMove())
        XCTAssertNil(manager.floatingPiece)
        XCTAssertNotNil(manager.selection, "the loop stays up")
    }

    func testUndoDuringTheLiftTakesItBackAndThePressIsSpent() throws {
        let manager = try lassoed()
        manager.beginMove()
        manager.undo()
        XCTAssertNil(manager.moveLift)
        XCTAssertTrue(manager.settleMove())
        XCTAssertNil(manager.floatingPiece)
        XCTAssertNotNil(manager.selection, "the press took the lift back and nothing before it")
    }

    // MARK: The set-down

    func testTheSetDownIsAJobAndThePieceStaysUpUntilItLands() throws {
        let manager = try lifted()
        let before = manager.layers[0].cels[0].raster
        XCTAssertTrue(manager.floatingPieceHoldsTheCanvas, "PREMISE: the box holds the canvas while it floats")
        XCTAssertTrue(manager.commitFloatingPieceIfNeeded(), "the set-down is accepted")
        XCTAssertNotNil(manager.moveSetDown, "on its lane")
        XCTAssertFalse(manager.floatingPieceHoldsTheCanvas, "the inert box holds no touches: the canvas is the next tool's")
        XCTAssertNotNil(manager.floatingPiece, "hole and piece stay up until it lands (rule 10)")
        XCTAssertTrue(manager.layers[0].cels[0].raster === before, "main wrote nothing")
        XCTAssertTrue(manager.settleMove())
        XCTAssertNil(manager.floatingPiece)
        XCTAssertNil(manager.selection, "the selection clears at the bake (LASSO_MOVE.md §5.6, §5.10)")
        XCTAssertFalse(manager.layers[0].cels[0].raster === before, "the piece is in the cel")
        XCTAssertEqual(Scheduler.shared.stats.lastAnswer?.name, "move set-down")
        let pixels = try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(
            manager.layers[0].cels[0].raster.renderToUIImage().get().cgImage)))
        func red(_ x: Int, _ y: Int) -> Bool { pixels[(y * Int(size.width) + x) * 4] > 200 }
        XCTAssertTrue(red(36, 16), "the block landed 20 points right")
        XCTAssertFalse(red(14, 16), "and left a hole where it was")
        XCTAssertEqual(manager.history.undo(), .move, "one step")
        XCTAssertTrue(manager.layers[0].cels[0].raster === before)
        XCTAssertNil(manager.history.undo())
    }

    /// Undo while the piece goes down takes the whole Move back — the set-down is its one step — and nothing lands.
    func testUndoDuringTheSetDownTakesTheMoveBack() throws {
        let manager = try lifted()
        let before = manager.layers[0].cels[0].raster
        manager.commitFloatingPieceIfNeeded()
        manager.undo()
        XCTAssertNil(manager.moveSetDown)
        XCTAssertNil(manager.floatingPiece)
        XCTAssertTrue(manager.settleMove())
        XCTAssertTrue(manager.layers[0].cels[0].raster === before, "nothing lands")
        XCTAssertFalse(manager.history.canUndo, "and nothing is recorded")
    }

    /// LIQUIFY.md §8.3's rules while the piece goes down: a tool switch passes, a raster stroke is admitted and lands
    /// after, any other edit is refused out loud, the box cannot be dragged.
    func testEditsDuringTheSetDownFollowTheLiftRules() throws {
        let manager = try lifted()
        manager.commitFloatingPieceIfNeeded()
        let shown = try XCTUnwrap(manager.floatingPiece)
        XCTAssertTrue(manager.commitAllInteractiveState(), "a tool switch passes")
        XCTAssertNotNil(manager.prepareCanvasEdit(strokeBehindLift: true), "a raster stroke is drawn at once")
        manager.notice = nil
        XCTAssertNil(manager.prepareCanvasEdit(), "any other edit is refused…")
        XCTAssertEqual(manager.notice?.code, "drawingSourceUnavailable", "…out loud")
        let ids = manager.layers.map(\.id), canvasSize = manager.canvasSize
        manager.notice = nil
        manager.deleteLayer(at: 0)
        XCTAssertEqual(manager.layers.map(\.id), ids, "deleting the layer it goes down on is refused…")
        XCTAssertEqual(manager.notice?.code, "drawingSourceUnavailable", "…out loud")
        XCTAssertFalse(manager.resizeCanvas(to: CGSize(width: 96, height: 96)), "a resize is refused")
        XCTAssertEqual(manager.canvasSize, canvasSize)
        manager.updateFloatingPose(transform: FloatingTransform(position: .zero, scaleX: 1, scaleY: 1, rotation: 0),
                                   distortQuad: nil)
        XCTAssertEqual(manager.floatingPiece?.transform, shown.transform, "the box is where its set-down drew it")
        var landedAfter: Bool?
        XCTAssertFalse(manager.history.canUndo, "PREMISE: nothing recorded yet")
        XCTAssertTrue(manager.landAfterMoveSetDown { landedAfter = manager.history.canUndo })
        XCTAssertTrue(manager.settleMove())
        XCTAssertEqual(landedAfter, true, "the stroke lands after the Move's step")
    }

    /// A tool picked while the box is still up passes on the first press: the press starts the set-down and the tool
    /// changes at once — the eyedropper too, which reads the canvas only at its later pick.
    func testAToolPickedWhileTheBoxIsUpPassesAndSetsThePieceDown() throws {
        for eyedropper in [false, true] {
            let manager = try lifted()
            if eyedropper { manager.selectEyedropper() } else {
                XCTAssertTrue(manager.commitAllInteractiveState(), "a tool switch passes")
            }
            XCTAssertNotNil(manager.moveSetDown, "the press started the set-down")
            if eyedropper { XCTAssertEqual(manager.selectedTool, .eyedropper, "the eyedropper is armed at once") }
            XCTAssertTrue(manager.settleMove())
            XCTAssertNil(manager.floatingPiece)
            XCTAssertEqual(manager.history.undoStack.map(\.label), [.move])
        }
    }

    /// A save waits: asked while a piece floats, it starts the set-down and runs once the piece is in the cel.
    func testASaveWaitsForThePieceToLand() throws {
        let manager = try lifted()
        let before = manager.layers[0].cels[0].raster
        var sawLanded: Bool?
        XCTAssertTrue(manager.whenHeldEditsLand { sawLanded = manager.layers[0].cels[0].raster !== before })
        XCTAssertNotNil(manager.moveSetDown, "the wait started the set-down")
        XCTAssertFalse(manager.settleInteractiveState(), "a save does not snapshot a piece on its way down")
        XCTAssertTrue(manager.settleMove())
        XCTAssertEqual(sawLanded, true)
    }

    // MARK: Puppet's vector commit

    /// The settling job answers the lists the commit writes — mapped, marked, only the cels the bend changed — so main
    /// maps nothing; a live job answers none.
    func testPuppetsSettlingJobAnswersTheWrittenLists() throws {
        let celID = UUID()
        let stroke = VectorStroke(brush: TestBrushes.hardRound, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                  size: 4, opacity: 1,
                                  samples: StrokeSamples((0...20).map { VectorSample(x: 10 + CGFloat($0) * 2, y: 30) },
                                                         channels: .pressureOnly))
        let elements: [VectorElement] = [.stroke(stroke)]
        let work = PuppetWarpWork(parts: [.init(celID: celID, elements: elements, insideIDs: [stroke.id], poses: [:],
                                                sourceVersion: 0)])
        let pins: [PuppetRig.PinID] = [1, 2]
        _ = work.step(edits: [.drop(pins[0], at: CGPoint(x: 10, y: 30)), .drop(pins[1], at: CGPoint(x: 50, y: 30))],
                      targets: [pins[0]: CGPoint(x: 10, y: 30), pins[1]: CGPoint(x: 50, y: 30)])
        let live = work.step(edits: [], targets: [pins[0]: CGPoint(x: 10, y: 30), pins[1]: CGPoint(x: 50, y: 45)])
        XCTAssertNil(live.commit, "a live answer writes nothing")
        let settled = work.step(edits: [], targets: [pins[0]: CGPoint(x: 10, y: 30), pins[1]: CGPoint(x: 50, y: 45)],
                                settling: true, marksPrecision: true)
        let written = try XCTUnwrap(settled.commit?.lists[celID], "the bend changed the cel")
        XCTAssertEqual(written.count, 1)
        guard case .stroke(let bent) = written[0], case .stroke(let mapped) = try XCTUnwrap(settled.lists[celID])[0] else {
            return XCTFail("a stroke")
        }
        XCTAssertEqual(bent.samples.positions, mapped.samples.positions, "the lane's mapping, unchanged")
        XCTAssertEqual(bent, mapped.markedPrecise(), "Keep Full Precision marked on the lane")
        // The warp already marks every stroke it moves, so the mark above holds with or without the flag; `written` is
        // what honours the flag, on a changed stroke that arrives unmarked.
        var changed = stroke
        changed.samples = StrokeSamples((0...20).map { VectorSample(x: 10 + CGFloat($0) * 2, y: 31) }, channels: .pressureOnly)
        XCTAssertFalse(changed.precise, "PREMISE: arrives unmarked")
        for marks in [true, false] {
            let out = PuppetWarpWork.written([celID: [.stroke(changed)]], of: work.parts, marksPrecision: marks)
            guard case .stroke(let kept) = try XCTUnwrap(out[celID]?.first, "a changed cel is written") else {
                return XCTFail("a stroke")
            }
            XCTAssertEqual(kept.precise, marks, "Keep Full Precision marks exactly when it is on")
        }
        // Pins dropped and never moved, on a work of their own: settling after a bend is not bit-exact at rest.
        let resting = PuppetWarpWork(parts: [.init(celID: celID, elements: elements, insideIDs: [stroke.id], poses: [:],
                                                   sourceVersion: 0)])
        _ = resting.step(edits: [.drop(pins[0], at: CGPoint(x: 10, y: 30)), .drop(pins[1], at: CGPoint(x: 50, y: 30))],
                         targets: [pins[0]: CGPoint(x: 10, y: 30), pins[1]: CGPoint(x: 50, y: 30)])
        let still = resting.step(edits: [], targets: [pins[0]: CGPoint(x: 10, y: 30), pins[1]: CGPoint(x: 50, y: 30)],
                                 settling: true)
        XCTAssertEqual(still.commit?.lists.isEmpty, true, "a bend that moves nothing writes nothing")
    }
}
