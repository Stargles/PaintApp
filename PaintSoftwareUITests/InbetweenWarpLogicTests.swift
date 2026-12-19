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

    func testPreviousPackage() throws {
        let url = save(drawing())
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("before-warp.paint")
        try FileManager.default.copyItem(at: url, to: dest)
        print("ORIGINAL_PACKAGE", dest.path)
        XCTAssertNotNil(ProjectStore.load(from: url))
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
        XCTAssertEqual(m.history.undoStack.map(\.label), [.liquify])
    }

    func testPuppet() throws {
        let m = drawing()
        m.setTransformMode(.puppet)
        guard m.puppetGestureBegan() else { return XCTFail("Puppet should accept a live drawing in-between") }
        let pin = try XCTUnwrap(m.dropPuppetPin(at: CGPoint(x: 32, y: 32)))
        m.dragPuppetPin(pin, to: CGPoint(x: 32, y: 44))
        m.puppetGestureEnded()
        m.commitPuppet()
        waitFor { m.puppet == nil }
        XCTAssertEqual(m.history.undoStack.map(\.label), [.puppetWarp])
    }

    private func waitFor(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(20)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), "the worker didn't land")
    }
}
