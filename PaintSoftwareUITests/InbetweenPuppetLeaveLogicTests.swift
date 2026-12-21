import XCTest
import UIKit

/// Puppet on a live in-between, left open while the artist goes to another drawing. It is put down
/// as Puppet on an ordinary drawing's Move is: its bend lands, as one step, on the in-between it was
/// made on, and no pins stay up over the drawing the artist went to.
@MainActor
final class InbetweenPuppetLeaveLogicTests: XCTestCase {
    private func drawing() -> CanvasManager {
        let size = CanvasFixture.canvasSize
        let m = CanvasFixture.manager(layerCount: 1)
        m.addVectorLayer()
        let cels = (0..<3).map {
            Cel(id: UUID(), startFrame: $0 * 4, frameCount: 4, raster: .empty(size: size), vector: .empty(size: size))
        }
        m.layers[1].cels = cels
        for (cel, x) in [(cels[0], 12.0), (cels[2], 28.0)] {
            let samples = (0...24).map { VectorSample(x: x + CGFloat($0), y: 32, pressure: 1) }
            cel.vector?.addStroke(VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 4, opacity: 1,
                samples: StrokeSamples(samples, channels: .pressureOnly)))
        }
        m.enterInterpolateMode()
        for cel in [cels[0], cels[2]] { m.toggleInterpolationReference(celID: cel.id, inLayer: m.layers[1].id) }
        XCTAssertNil(m.interpolate(mode: .generate, layerIndex: 1, celIndex: 1))
        m.currentFrame = 4
        XCTAssertTrue(m.settleInbetweens())
        m.history.removeAll()
        return m
    }

    /// Pins up and a bend answered on the frame-4 in-between, Done not pressed.
    private func bent() throws -> CanvasManager {
        let m = drawing()
        XCTAssertTrue(m.beginDrawingPuppet())
        XCTAssertTrue(m.puppetGestureBegan())
        let pin = try XCTUnwrap(m.dropPuppetPin(at: CGPoint(x: 32, y: 32)))
        m.dragPuppetPin(pin, to: CGPoint(x: 32, y: 44))
        m.puppetGestureEnded()
        let end = Date().addingTimeInterval(20)
        func answered() -> Bool { m.puppet?.latest.map { $0.settled && $0.correction != nil } == true }
        while !answered(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertNotNil(m.puppet?.latest?.correction, "PREMISE: the lane answered the bend")
        return m
    }

    private func assertLanded(_ m: CanvasManager, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(m.drawingPuppetIsUp, "Puppet is put down when the artist leaves its drawing", file: file, line: line)
        XCTAssertFalse(m.puppetIsLive, "no pins take touches on the drawing the artist went to", file: file, line: line)
        XCTAssertEqual(m.history.undoStack.map(\.label), [.puppetWarp], file: file, line: line)
        XCTAssertFalse(m.layers[1].cels[1].interpolation?.correction.lines.isEmpty ?? true,
                       "the bend is on the in-between it was made on", file: file, line: line)
        m.commitPuppet()
        XCTAssertEqual(m.history.undoStack.count, 1, "a later Done writes nothing", file: file, line: line)
    }

    func testFrameChangePutsPuppetDown() throws {
        let m = try bent()
        m.currentFrame = 8
        XCTAssertEqual(m.currentFrame, 8)
        assertLanded(m)
    }

    func testLayerChangePutsPuppetDown() throws {
        let m = try bent()
        m.selectLayer(0)
        XCTAssertEqual(m.currentLayerIndex, 0)
        assertLanded(m)
    }

    func testPlayLeavingTheDrawingPutsPuppetDown() throws {
        let m = try bent()
        m.play()
        m.goToFrame(8)
        m.stopPlayback()
        assertLanded(m)
    }

    /// A step inside the same in-between keeps the pins, as it keeps an ordinary Move box.
    func testStepInsideTheDrawingKeepsPuppet() throws {
        let m = try bent()
        m.currentFrame = 5
        XCTAssertTrue(m.drawingPuppetIsUp)
        XCTAssertTrue(m.history.undoStack.isEmpty)
    }
}
