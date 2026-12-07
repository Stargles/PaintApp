import XCTest
import UIKit

/// **A bake never walks away the pictures the frame on screen is made from** — TODO 192. `HideSceneUITests` on
/// the bake-wins branch left 5–8 one-tap edits never shown where base left 0–1, and a `sample` of the stalled
/// app showed the bake walking whole heavy layers (`rasterizeUncached → Frozen.draw`), not parked. Counted here
/// instead of timed: `HideSceneUITests`' scene in small (a folder of four vector layers — the band, one graded
/// HSV, two of scribbles — one cel a frame over three frames) at the iPad 9's proportions of the one budget
/// (888 MiB, a picture's reserve, 117 MiB held by the rest of the app, 192 MiB of compositor textures against a
/// 95 MiB frame). The shown frame's answer stands its pictures; a hide re-bakes every frame; then the next
/// answer on the shown frame must find its pictures standing.
@MainActor
final class BakeKeepsTheShownPicturesLogicTests: XCTestCase {

    /// Three columns and two rows of 512² tiles.
    private let canvas = CGSize(width: 1100, height: 700)
    private let frames = 3
    private let gradedLayer = 1, heavyLayer = 3
    private var root: URL!

    override func setUp() {
        super.setUp()
        MaskResolver.clearCache()
        PixelOps.clearRasterizeCache()
        VectorRenderCache.removeAll()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BakeKeepsTheShownPicturesLogicTests-" + UUID().uuidString, isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        Compositor.backend = Compositor.defaultBackend
        MaskResolver.clearCache()
        PixelOps.clearRasterizeCache()
        VectorRenderCache.removeAll()
        super.tearDown()
    }

    // MARK: - The scene

    private func line(_ points: [CGPoint], _ colour: CodableColor, width: CGFloat) -> VectorStroke {
        VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: colour, size: width, opacity: 1,
                     samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                            channels: .pressureOnly))
    }

    /// `UITestSeeds.seedHideSceneIfRequested`'s layout: the band at mid-height on layer 0, a short grey bar graded
    /// HSV on layer 1, scribbles over the top and bottom thirds on layers 2 and 3, and every cel its frame's mark.
    private func makeScene() throws -> CanvasManager {
        let manager = CanvasManager()
        manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
        manager.canvasSize = canvas
        for _ in 0..<4 { manager.addVectorLayer() }
        let folder = try XCTUnwrap(manager.addFolder(name: "Folder"))
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: canvas.width * x, y: canvas.height * y) }
        let grey = CodableColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1)
        func scribbles(_ count: Int) -> [VectorStroke] {
            (0..<count).map { _ in
                let top = random() < 0.5
                var point = at(0.05 + random() * 0.9, top ? 0.04 + random() * 0.30 : 0.66 + random() * 0.30)
                return line((0..<12).map { _ in
                    point.x += (random() - 0.5) * canvas.width * 0.02
                    point.y += (random() - 0.5) * canvas.height * 0.02
                    return point
                }, grey, width: 3)
            }
        }
        let band = canvas.height * 0.06
        for layer in 0..<4 {
            manager.layers[layer].parentFolderID = folder
            manager.layers[layer].cels = (0..<frames).map { frame in
                let cel = Cel(id: UUID(), startFrame: frame, frameCount: 1,
                              raster: .empty(size: canvas), vector: .empty(size: canvas))
                var strokes: [VectorStroke]
                switch layer {
                case 0: strokes = [line([at(0.1, 0.5), at(0.9, 0.5)], CodableColor(red: 0.9, green: 0, blue: 0, alpha: 1), width: band)]
                case gradedLayer: strokes = [line([at(0.12, 0.5), at(0.26, 0.5)], grey, width: band * 2)]
                case 2: strokes = scribbles(40)
                default: strokes = scribbles(60)
                }
                strokes.append(line([at(0.38 + 0.1 * CGFloat(layer), 0.4), at(0.38 + 0.1 * CGFloat(layer), 0.6)],
                                    CodableColor(red: 0, green: 0, blue: 0.9, alpha: 1), width: band / 2))
                let mark = 0.02 + 0.03 * CGFloat(frame)
                strokes.append(line([at(mark, 0.985), at(mark + 0.01, 0.985)], grey, width: 3))
                for stroke in strokes { cel.vector?.addStroke(stroke) }
                return cel
            }
        }
        XCTAssertEqual(manager.layers.count, 4, "PREMISE: four vector layers in the folder")
        manager.setLayerEffect(layerIndex: gradedLayer, to: .hsvShift(Effect.HSVShift(hueDegrees: 180)))
        manager.currentFrame = 0
        return manager
    }

    private func drain(_ baker: FrameBaker, timeout: TimeInterval = 120) {
        var settled = false
        let idle = expectation(description: "the bake queue drains")
        baker.onIdle = {
            guard !settled else { return }
            settled = true
            idle.fulfill()
        }
        baker.kick()
        wait(for: [idle], timeout: timeout)
        baker.onIdle = nil
    }

    /// The live pair's stand-in: the shown frame composited as an answer, as `CanvasView` asks for it.
    private func answer(_ manager: CanvasManager) throws -> Int {
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: manager.currentFrame, includeBackground: true))
        WalkProbe.reset()
        let made = autoreleasepool {
            JobClass.$outsideAJob.withValue(.answer) { recipe.composite() != nil }
        }
        XCTAssertTrue(made, "an answer is always made")
        return WalkProbe.walks
    }

    /// The shown frame's visible layers whose picture does not stand.
    private func shownPicturesGone(_ manager: CanvasManager) -> Int {
        manager.layers.indices.filter { index in
            guard manager.layers[index].isVisible,
                  let cel = manager.displayedCelIndex(inLayer: index, atFrame: manager.currentFrame),
                  let canvas = manager.layers[index].cels[cel].vector else { return false }
            return !canvas.holdsFullResolutionPicture
        }.count
    }

    // MARK: - The pin

    /// **After a hide's bake, the next answer on the shown frame walks nothing** — and the bake walks no layer
    /// more than once a frame. Each backend the iPad may pick: Metal for this graded scene, CoreGraphics the
    /// reference.
    func testAHidesBakeLeavesTheShownFramesPicturesForTheNextAnswer() throws {
        for backend in [CompositorBackend.coreGraphics, .metal] {
            Compositor.backend = backend
            MaskResolver.clearCache(); PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll()
            let manager = try makeScene()
            let frameBytes = CompositorBudget.textureBytes(for: canvas)
            let shared = MemoryBudget.shared
            let total = shared.totalBytes, reserve = shared.answerReserveBytes
            defer { shared.totalBytes = total; shared.reserveForAnswers(pictureBytes: reserve) }
            shared.trim(for: .background)
            // The iPad 9's proportions: 888 MiB, a 95 MiB picture's reserve, 117 MiB held by the rest of the app.
            shared.totalBytes = shared.heldBytes + frameBytes * 888 / 95
            shared.reserveForAnswers(pictureBytes: frameBytes)
            let rest = shared.admit(frameBytes * 117 / 95, as: .answer)
            defer { rest?.release() }

            let baker = FrameBaker(manager: manager, store: FrameBakeStore(root: root.appendingPathComponent("\(backend)"),
                                                                           byteCeiling: 512 << 20),
                                   ring: DecodedFrameRing(byteBudget: frameBytes * 2))
            baker.budgetBytes = frameBytes * 192 / 95
            baker.markEverythingDirty()
            drain(baker)
            XCTAssertEqual(baker.bakedCount, frames, "PREMISE: \(backend): every frame baked")

            // The shown frame's answer stands its four pictures.
            let first = try answer(manager)
            XCTAssertEqual(shownPicturesGone(manager), 0, "PREMISE: \(backend): the answer's pictures stand")

            // The hide: its answer, then the bake of every frame.
            manager.toggleLayerVisibility(layerIndex: heavyLayer)
            let hide = try answer(manager)
            WalkProbe.reset()
            baker.noteDocumentChanged()
            drain(baker)
            let bake = WalkProbe.walks
            let gone = shownPicturesGone(manager)
            // The next edit on the shown frame.
            manager.toggleLayerVisibility(layerIndex: gradedLayer)
            let next = try answer(manager)
            print("BAKEKEEPS | \(backend) first=\(first) hide=\(hide) bake=\(bake) shownGone=\(gone) next=\(next) "
                  + "baked=\(baker.bakedCount) \(shared.censusField)")

            XCTAssertEqual(hide, 0, "\(backend): the hide's answer walked \(hide) layers its pictures already held")
            XCTAssertLessThanOrEqual(bake, (frames - 1) * 3,
                                     "\(backend): the hide's bake walked \(bake) layers; each other frame's three "
                                     + "visible layers at most once")
            XCTAssertEqual(gone, 0, "\(backend): the hide's bake walked away \(gone) of the shown frame's pictures")
            XCTAssertEqual(next, 0, "\(backend): the next answer walked \(next) layers the bake had let go of")
        }
    }
}
