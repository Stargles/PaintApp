import XCTest
import UIKit

/// **FILM_AND_SOUND §7 risk 2, measured: a headless bake of a Test1-shaped shot** (F6's gate). The shot is TODO 190's
/// scene (`UITestSeeds.seedHideSceneIfRequested`, rebuilt here because this target does not compile the seeds): 5000²,
/// a folder of four vector layers — a red band, an HSV-graded stroke over it, and two layers of 6,900 grey scribbles
/// between them — three frames with a cel each on every layer. It is saved with no bake (so its preview is stale) and
/// rendered by the real R3 producer, as the film will ask: decode, assemble, bake every frame, cut the preview, let go.
///
/// Printed as one `SHOTPREVIEW` line: the budget, the most it held while the render ran (sampled every 20 ms, and its
/// own high-water mark), the process footprint before and at its peak, and the seconds. Asserts the budget's own
/// figures stay within it. Opt-in (`PAINTAPP_SHOTPREVIEW_BENCH`): it bakes three 5000² frames.
@MainActor
final class ShotPreviewMemoryBench: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PAINTAPP_SHOTPREVIEW_BENCH"] != nil,
                          "opt-in: PAINTAPP_SHOTPREVIEW_BENCH")
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ShotPreviewMemoryBench-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectBackupManager.rootDirectoryOverride = root
        FrameBakeStore.cachesDirectoryOverride = root.appendingPathComponent("Caches", isDirectory: true)
    }

    override func tearDownWithError() throws {
        guard root != nil else { return }
        ProjectBackupManager.rootDirectoryOverride = nil
        FrameBakeStore.cachesDirectoryOverride = nil
        ShotPreviewLedger.shared.replace([:])
        try? FileManager.default.removeItem(at: root)
    }

    private func test1Shot() throws -> CanvasManager {
        let size = CGSize(width: 5000, height: 5000)
        let manager = CanvasFixture.manager(layerCount: 4)
        manager.canvasSize = size
        let folder = try XCTUnwrap(manager.addFolder(name: "Folder"))
        var brush = manager.toolProfiles.brush.preset
        brush.size = size.height / 400
        func line(_ points: [CGPoint], _ colour: CodableColor, width: CGFloat) -> VectorStroke {
            VectorStroke(id: UUID(), brush: brush, color: colour, size: width, opacity: 1,
                         samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) }, channels: .pressureOnly))
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: size.width * x, y: size.height * y) }
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
        }
        let grey = CodableColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1)
        func scribbles(_ count: Int) -> [VectorStroke] {
            (0..<count).map { _ in
                let top = random() < 0.5
                var point = at(0.05 + random() * 0.9, top ? 0.04 + random() * 0.30 : 0.66 + random() * 0.30)
                let points = (0..<12).map { _ -> CGPoint in
                    point.x += (random() - 0.5) * size.width * 0.02
                    point.y += (random() - 0.5) * size.height * 0.02
                    return point
                }
                return line(points, grey, width: brush.size)
            }
        }
        let band = size.height * 0.06
        for layerIndex in 0..<4 {
            manager.layers[layerIndex].parentFolderID = folder
            manager.layers[layerIndex].cels = (0..<3).map { frame in
                let cel = Cel(id: UUID(), startFrame: frame, frameCount: 1, raster: .empty(size: size), vector: .empty(size: size))
                var strokes: [VectorStroke]
                switch layerIndex {
                case 0: strokes = [line([at(0.1, 0.5), at(0.9, 0.5)], CodableColor(red: 0.9, green: 0, blue: 0, alpha: 1), width: band)]
                case 1: strokes = [line([at(0.12, 0.5), at(0.26, 0.5)], grey, width: band * 2)]
                case 2: strokes = scribbles(6_900 * 2 / 5)
                default: strokes = scribbles(6_900 * 3 / 5)
                }
                let mark = 0.02 + 0.03 * CGFloat(frame)
                strokes.append(line([at(mark, 0.985), at(mark + 0.01, 0.985)], grey, width: brush.size))
                for stroke in strokes { cel.vector?.addStroke(stroke) }
                return cel
            }
        }
        manager.layers[1].effect = .hsvShift(Effect.HSVShift(hueDegrees: 180))
        return manager
    }

    func testAHeadlessBakeOfATest1ShapedShotStaysWithinTheBudget() throws {
        let manager = try test1Shot()
        manager.keptFrames = .off
        let package = ProjectStore.createNewProjectURL(name: "Test1Shaped")
        let saved = expectation(description: "saved")
        _ = ProjectStore.save(manager, to: package, intent: .artist) { _ in saved.fulfill() }
        wait(for: [saved], timeout: 300)
        guard case .stale = ShotPreviews.status(of: package) else { return XCTFail("saved with no bake: stale") }

        let budget = MemoryBudget.shared
        let footprintBefore = MemoryBudget.residentFootprintBytes()
        var heldPeak = budget.heldBytes, footprintPeak = footprintBefore
        let sampler = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
            MainActor.assumeIsolated {
                heldPeak = max(heldPeak, budget.heldBytes)
                footprintPeak = max(footprintPeak, MemoryBudget.residentFootprintBytes())
            }
        }
        let renderer = ShotPreviewRenderer()
        let started = CFAbsoluteTimeGetCurrent()
        renderer.request(package)
        let deadline = Date(timeIntervalSinceNow: 900)
        while !renderer.isIdle, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        sampler.invalidate()
        let seconds = CFAbsoluteTimeGetCurrent() - started
        XCTAssertEqual(renderer.rendered, 1, "the render lands")
        let record = try XCTUnwrap({ if case .ready(_, let r) = ShotPreviews.status(of: package) { return r }; return nil }())
        let mib = { (bytes: Int) in String(format: "%.1f", Double(bytes) / 1_048_576) }
        print("SHOTPREVIEW budgetTotal \(mib(budget.totalBytes)) MiB heldPeak \(mib(heldPeak)) MiB budgetHighWater \(mib(budget.peakHeldBytes)) MiB "
              + "footprintBefore \(mib(footprintBefore)) MiB footprintPeak \(mib(footprintPeak)) MiB "
              + "(+\(mib(footprintPeak - footprintBefore))) appLimit \(mib(MemoryBudget.appLimitBytes)) MiB "
              + "refusals \(budget.refusals) seconds \(String(format: "%.1f", seconds)) frames \(record.frames.count) "
              + "previewBytes \(record.bytes)")
        XCTAssertLessThanOrEqual(heldPeak, budget.totalBytes, "the render stays within the one budget")
    }
}
