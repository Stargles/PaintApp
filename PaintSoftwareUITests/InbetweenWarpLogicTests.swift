import XCTest
import UIKit

@MainActor
final class InbetweenWarpLogicTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("warp-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectBackupManager.rootDirectoryOverride = root
    }

    override func tearDownWithError() throws {
        ProjectBackupManager.rootDirectoryOverride = nil
        try FileManager.default.removeItem(at: root)
    }

    private func line(_ x: CGFloat) -> VectorStroke {
        let samples = (0...24).map { VectorSample(x: x + CGFloat($0), y: 32, pressure: 1) }
        return VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                            color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                            size: 4, opacity: 1, samples: StrokeSamples(samples, channels: .pressureOnly))
    }

    private func drawing() -> CanvasManager {
        let m = CanvasFixture.manager(layerCount: 1)
        m.addVectorLayer()
        let size = CanvasFixture.canvasSize
        let cels = (0..<3).map {
            Cel(id: UUID(), startFrame: $0 * 4, frameCount: 4, raster: .empty(size: size), vector: .empty(size: size))
        }
        m.layers[1].cels = cels
        cels[0].vector?.addStroke(line(12))
        cels[2].vector?.addStroke(line(28))
        m.enterInterpolateMode()
        for cel in [cels[0], cels[2]] { m.toggleInterpolationReference(celID: cel.id, inLayer: m.layers[1].id) }
        XCTAssertNil(m.interpolate(mode: .generate, layerIndex: 1, celIndex: 1))
        m.currentFrame = 4
        XCTAssertTrue(m.settleInbetweens())
        m.history.removeAll()
        return m
    }

    private func save(_ m: CanvasManager) -> URL {
        let url = ProjectStore.createNewProjectURL(name: "Warp")
        let saved = expectation(description: "saved")
        ProjectStore.save(m, to: url) { _ in saved.fulfill() }
        wait(for: [saved], timeout: 30)
        return url
    }

    private func verify(_ m: CanvasManager, _ label: HistoryActionLabel) throws {
        let layer = m.layers[1]
        let cel = layer.cels[1]
        let corrected = try XCTUnwrap(cel.interpolation)
        XCTAssertEqual(m.history.undoStack.map(\.label), [label])
        XCTAssertTrue(cel.vector?.elements.isEmpty == true)
        let id = try XCTUnwrap(m.derivedCelContent(for: cel, atFrame: 4)?.identity)
        func picture(_ recipe: InterpolationRecipe, at t: CGFloat, in manager: CanvasManager) throws -> [VectorElement] {
            try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: recipe, at: t,
                content: manager.interpolationContentProvider)).displayList
        }
        func testBend(_ recipe: InterpolationRecipe, at t: CGFloat, in manager: CanvasManager,
                      file: StaticString = #filePath, line: UInt = #line) throws {
            let points = try picture(recipe, at: t, in: manager).flatMap { $0.stroke?.samples.positions ?? [] }
            let target = CGPoint(x: 24 + 16 * t, y: 44)
            XCTAssertLessThan(points.map { Inbetween.dist($0, target) }.min() ?? .infinity, 2,
                              "the smile must follow Timing at \(t)", file: file, line: line)
        }
        try testBend(corrected, at: 0.5, in: m)
        m.undo()
        let plain = m.layers[1].cels[1]
        let unbent = try XCTUnwrap(plain.interpolation)
        XCTAssertNotEqual(m.derivedCelContent(for: plain, atFrame: 4)?.identity, id)
        XCTAssertNotEqual(corrected.contentFingerprint, unbent.contentFingerprint)
        let points = try picture(unbent, at: 0.5, in: m).flatMap { $0.stroke?.samples.positions ?? [] }
        XCTAssertTrue(points.allSatisfy { abs($0.y - 32) < 0.1 })
        m.redo()
        XCTAssertEqual(m.derivedCelContent(for: m.layers[1].cels[1], atFrame: 4)?.identity, id)
        for t: CGFloat in [0.15, 0.48, 0.52, 0.85] { try testBend(corrected, at: t, in: m) }
        XCTAssertEqual(layer.cels[0].vector?.strokes.first?.samples, line(12).samples)
        XCTAssertEqual(layer.cels[2].vector?.strokes.first?.samples, line(28).samples)
        m.setInterpolationT(0.8, forCel: cel.id, inLayer: layer.id)
        let saved = save(m)
        let reopened = try XCTUnwrap(ProjectStore.load(from: saved))
        let index = try XCTUnwrap(reopened.layers.firstIndex { $0.id == layer.id })
        let recipe = try XCTUnwrap(reopened.layers[index].cels[1].interpolation)
        XCTAssertEqual(recipe.t, 0.8)
        try testBend(recipe, at: recipe.t, in: reopened)
        _ = reopened.inbetweenSpans(of: recipe, jobClass: .answer)
        XCTAssertTrue(reopened.settleInbetweens())
        let live = try picture(recipe, at: recipe.t, in: reopened)
        XCTAssertNil(reopened.commitInterpolation(layerIndex: index, celIndex: 1))
        waitFor { reopened.layers[index].cels[1].interpolation == nil }
        XCTAssertEqual(reopened.layers[index].cels[1].vector?.elements, live)
    }

    func testLiquify() throws {
        let m = drawing()
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 20, opacity: 1)
        var session = try XCTUnwrap(m.beginLiquify(layerID: m.layers[1].id, profile: profile, size: 20, seed: 7))
        session.samples = StrokeSamples([VectorSample(x: 32, y: 32), VectorSample(x: 32, y: 44)], channels: .pressureOnly)
        session.window = CGRect(x: 0, y: 0, width: 64, height: 64)
        m.holdLiquify(&session)
        m.commitLiquify(session)
        waitFor { !m.liquifyLiftPending }
        try verify(m, .liquify)
    }

    func testPuppet() throws {
        let m = drawing()
        XCTAssertTrue(m.beginDrawingPuppet())
        guard m.puppetGestureBegan() else { return XCTFail("Puppet should accept a live drawing in-between") }
        let pin = try XCTUnwrap(m.dropPuppetPin(at: CGPoint(x: 32, y: 32)))
        m.dragPuppetPin(pin, to: CGPoint(x: 32, y: 44))
        m.puppetGestureEnded()
        m.commitPuppet()
        waitFor { m.puppet == nil }
        try verify(m, .puppetWarp)
    }

    private func waitFor(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(20)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), "the worker didn't land")
    }
}
