import XCTest
import UIKit

/// **A striped bake walks each vector cel once, not once per strip.**
///
/// The owner's report of 2026-11-16 — a 5000² document with five vector layers took ~10 s a frame to
/// bake on an iPad 9 — was `PixelOps.rasterizeUncached` answering a *windowed* vector cel with a
/// direct re-walk of its whole display list into every strip (since 7ce30627, 2026-10-14), where it
/// had taken the canvas's one memoized full-frame picture and drawn the strip's band of it. Five
/// layers × N strips × a full walk each. This pins the count, which is stable on a loaded machine
/// where milliseconds are not, and pins the pixels: the strip of a memoized picture must be the
/// band of the whole frame, byte for byte.
@MainActor
final class BakeStripWalkLogicTests: XCTestCase {

    private let canvas = CGSize(width: 480, height: 480)
    private let layerCount = 4

    override func setUp() {
        super.setUp()
        Compositor.backend = .coreGraphics
        MaskResolver.clearCache()
        PixelOps.clearRasterizeCache()
    }

    override func tearDown() {
        Compositor.backend = Compositor.defaultBackend
        MaskResolver.clearCache()
        PixelOps.clearRasterizeCache()
        super.tearDown()
    }

    func makeDocument() -> CanvasManager {
        let manager = CanvasManager()
        manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
        manager.canvasSize = canvas
        for layer in 0..<layerCount {
            manager.addVectorLayer()
            let cel = Cel(id: UUID(), startFrame: 0, frameCount: 1,
                          raster: .empty(size: canvas), vector: .empty(size: canvas))
            for stroke in 0..<6 {
                let seed = CGFloat(layer * 7 + stroke)
                let samples = (0..<12).map { step -> VectorSample in
                    let t = CGFloat(step) / 11
                    return VectorSample(x: 40 + seed * 9 + t * 300, y: 60 + seed * 11 + sin(t * 3) * 60,
                                        pressure: 1)
                }
                cel.vector?.addStroke(VectorStroke(
                    id: UUID(), brush: TestBrushes.hardRound,
                    color: CodableColor(red: seed / 40, green: 0.2, blue: 1 - seed / 40, alpha: 1),
                    size: 14, opacity: 1, samples: StrokeSamples(samples, channels: .pressureOnly)))
            }
            manager.layers[layer].cels = [cel]
        }
        manager.currentLayerIndex = 0
        manager.currentFrame = 0
        return manager
    }

    private func stripBudget(rows: Int, recipe: FrameRecipe) -> Int {
        let rowBytes = CompositorBudget.textureBytes(for: CGSize(width: recipe.canvasSize.width, height: 1))
        let sources = ChunkedCompositor.minimumSources(for: recipe.tree, maskStacks: recipe.maskStacks)
        return rows * rowBytes * (sources + ChunkedCompositor.carriedTextures + recipe.tree.peakCompositeTextures)
    }

    private func bakeAndCompare(streaming: Bool) throws {
        StripedCompositor.streamsFlatStacks = streaming
        defer { StripedCompositor.streamsFlatStacks = true }
        let manager = makeDocument()
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        let budget = stripBudget(rows: 100, recipe: recipe)
        let strips = StripedCompositor.plan(for: recipe, budgetBytes: budget).count
        XCTAssertGreaterThan(strips, 2, "Fixture: the budget must cut the frame into several strips")

        // The bake first, on cold memos, so the walks it makes are the ones counted.
        MaskResolver.clearCache(); PixelOps.clearRasterizeCache()
        WalkProbe.reset()
        let baked = recipe.composite(budgetBytes: budget)
        let walks = WalkProbe.walks
        print("BAKESTRIPWALK | streaming=\(streaming) strips=\(strips) layers=\(layerCount) walks=\(walks)")
        XCTAssertLessThanOrEqual(walks, layerCount,
                                 "\(strips) strips re-walked \(layerCount) vector cels \(walks) times; "
                                 + "a bake draws each cel's one full-frame picture")

        MaskResolver.clearCache(); PixelOps.clearRasterizeCache()
        let whole = Compositor.composite(recipe.resolve())
        assertPixelsIdentical(baked, whole, "The bake must be the whole-frame walk, byte for byte")
    }

    /// **A graded vector layer's frame bakes in strips** — TODO (18): HSV Shift on layer 1 of the owner's
    /// 5000² scene, and every frame's bake came back `compositeFailed` (`bake=idle,…,f6`). Its grade
    /// is mixed back through the layer's own ink (`MaskSource.ink`, EFFECT_BACKDROP.md §2.4), so the
    /// stream cannot take the stack and the strips must, under each backend the app may pick.
    func testAGradedVectorLayersFrameBakesInStripsAndMatchesTheWholeFrame() throws {
        for backend in [CompositorBackend.coreGraphics, .automatic] {
            Compositor.backend = backend
            let manager = makeDocument()
            manager.setLayerEffect(layerIndex: 0, to: .hsvShift(Effect.HSVShift(hueDegrees: 120)))
            let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
            let budget = stripBudget(rows: 100, recipe: recipe)
            let strips = StripedCompositor.plan(for: recipe, budgetBytes: budget).count
            XCTAssertGreaterThan(strips, 2, "Fixture: the budget must cut the frame into several strips")
            MaskResolver.clearCache(); PixelOps.clearRasterizeCache()
            let baked = recipe.composite(budgetBytes: budget)
            XCTAssertNotNil(baked, "\(backend): a graded frame of \(strips) strips must composite")
            MaskResolver.clearCache(); PixelOps.clearRasterizeCache()
            let whole = Compositor.composite(recipe.resolve())
            assertPixelsIdentical(baked, whole, "\(backend): the striped graded bake must be the whole frame")
        }
    }

    /// **A strip's band is drawn for its strip and let go, never kept in the flatten memo** — TODO (18):
    /// a graded 5000² bake's bands filled `PixelOps.rasterizeCache` with up to 162 MiB nobody asked for
    /// again (each band is one strip's, and the next strip cuts its own from the cel's whole picture),
    /// beside the memos the bake could not fit. The bake still matches the whole frame (above); here,
    /// the memo holds nothing after it.
    func testAStripsBandsAreNotKeptInTheFlattenMemo() throws {
        let manager = makeDocument()
        manager.setLayerEffect(layerIndex: 0, to: .hsvShift(Effect.HSVShift(hueDegrees: 120)))
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        let budget = stripBudget(rows: 100, recipe: recipe)
        let strips = StripedCompositor.plan(for: recipe, budgetBytes: budget).count
        XCTAssertGreaterThan(strips, 2, "Fixture: the budget must cut the frame into several strips")
        MaskResolver.clearCache(); PixelOps.clearRasterizeCache()
        XCTAssertEqual(PixelOps.rasterizeCacheBytes, 0, "PREMISE: the memo starts empty")
        XCTAssertNotNil(recipe.composite(budgetBytes: budget), "PREMISE: the striped frame composites")
        XCTAssertEqual(PixelOps.rasterizeCacheBytes, 0,
                       "\(strips) strips' bands were kept in the flatten memo: \(PixelOps.rasterizeCacheBytes) bytes")
    }

    /// **The owner's graded scene bakes within an iPad 9's budget** — TODO (18): HSV Shift on one of five
    /// vector layers at 5000², and the bake was refused part-way through every strip for ever. Each strip
    /// draws its band of every cel's full-frame memo (five of them, 476 MiB), and the strips had been
    /// priced as if the frame and one leaf were all that was held, so their GPU textures were asked for
    /// over the memos and refused (`MetalCompositor`'s `makeRoom`). `FrameBaker.stripBudget` prices every
    /// source whole. The budget is the playcheck's (888 MiB, a picture's reserve, 117 MiB held by the
    /// rest of the app — the onion skin and the decoded frames).
    func testTheOwnersGradedSceneBakesWithinAnIPad9sBudget() throws {
        let size = CGSize(width: 5000, height: 5000)
        let manager = CanvasManager()
        manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
        manager.canvasSize = size
        for layer in 0..<5 {
            manager.addVectorLayer()
            let cel = Cel(id: UUID(), startFrame: 0, frameCount: 1,
                          raster: .empty(size: size), vector: .empty(size: size))
            for stroke in 0..<6 {
                let seed = CGFloat(layer * 7 + stroke)
                let samples = (0..<12).map { step -> VectorSample in
                    let t = CGFloat(step) / 11
                    return VectorSample(x: 400 + seed * 90 + t * 3000, y: 600 + seed * 110 + sin(t * 3) * 600,
                                        pressure: 1)
                }
                cel.vector?.addStroke(VectorStroke(
                    id: UUID(), brush: TestBrushes.hardRound,
                    color: CodableColor(red: seed / 40, green: 0.2, blue: 1 - seed / 40, alpha: 1),
                    size: 140, opacity: 1, samples: StrokeSamples(samples, channels: .pressureOnly)))
            }
            manager.layers[layer].cels = [cel]
        }
        manager.currentLayerIndex = 0
        manager.currentFrame = 0
        manager.setLayerEffect(layerIndex: 0, to: .hsvShift(Effect.HSVShift(hueDegrees: 120)))
        let budget = MemoryBudget.shared
        let wholeBudget = budget.totalBytes, wholeReserve = budget.answerReserveBytes
        defer { budget.totalBytes = wholeBudget; budget.reserveForAnswers(pictureBytes: wholeReserve) }
        budget.totalBytes = 888 << 20
        budget.reserveForAnswers(pictureBytes: 95 << 20)
        let ballast = budget.admit(117 << 20, as: .answer)
        defer { ballast?.release() }
        Compositor.backend = Compositor.defaultBackend
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        MaskResolver.clearCache(); PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll()
        let strips = FrameBaker.stripBudget(for: recipe, ceiling: 192 << 20)
        let baked = JobClass.$outsideAJob.withValue(.later) { recipe.composite(budgetBytes: strips) }
        XCTAssertNotNil(baked, "a graded 5000² frame of five layers must bake in strips of \(strips >> 20) MiB "
                        + "within the iPad 9's budget: \(budget.censusField)")
    }

    /// **With no room for the cels' whole pictures, a striped bake walks each cel into its own band
    /// rather than be refused** — TODO (18), MEASURED on the playcheck under HSV: with the shown frame's
    /// live mask held in the one budget, background work could not hold a graded 5000² frame's five
    /// pictures at once, asked for them again every retry (356 refusals in 30 s) and baked nothing.
    /// Background work, room for the frame and its strips and not for one more picture: the bake is
    /// made, is the whole frame byte for byte, walks every cel more than once (that is the band path),
    /// and asks the budget for nothing it would refuse.
    func testWithNoRoomForTheCelsPicturesAStripedBakeWalksBandsRatherThanBeRefused() throws {
        let manager = makeDocument()
        manager.setLayerEffect(layerIndex: 0, to: .hsvShift(Effect.HSVShift(hueDegrees: 120)))
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        let budget = stripBudget(rows: 30, recipe: recipe)
        let strips = StripedCompositor.plan(for: recipe, budgetBytes: budget).count
        XCTAssertGreaterThan(strips, 2, "Fixture: the budget must cut the frame into several strips")
        let frame = Int(canvas.width) * Int(canvas.height) * 4

        let shared = MemoryBudget.shared
        let total = shared.totalBytes, reserve = shared.answerReserveBytes
        defer { shared.totalBytes = total; shared.reserveForAnswers(pictureBytes: reserve) }
        MaskResolver.clearCache(); PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll()
        shared.reserveForAnswers(pictureBytes: 0)
        shared.trim(for: .background)
        shared.totalBytes = shared.heldBytes + frame * 19 / 10
        let refusals = shared.refusals
        WalkProbe.reset()
        let baked = JobClass.$outsideAJob.withValue(.later) { recipe.composite(budgetBytes: budget) }
        let walks = WalkProbe.walks
        let refused = shared.refusals - refusals
        shared.totalBytes = total
        XCTAssertNotNil(baked, "\(strips) strips with no room for a cel's picture must still bake: \(shared.censusField)")
        XCTAssertGreaterThan(walks, layerCount, "PREMISE: the cels were walked into their bands, \(walks) walks")
        XCTAssertEqual(refused, 0, "a strip that has no room for a picture does not ask for one")

        MaskResolver.clearCache(); PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll()
        let whole = try XCTUnwrap(Compositor.composite(recipe.resolve()))
        // **Within two channel steps, not byte for byte** — MEASURED on this fixture: 6,831 of 230,400
        // pixels differ, by at most two steps (INFERRED: the walk drawn through the band's translation
        // rounds dab coverage differently). The band path is what a machine with no room takes; the
        // memo path, which every bake with room takes, stays byte for byte (the tests above).
        let a = try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(baked)))
        let b = try XCTUnwrap(CanvasFixture.rgbaBytes(whole))
        XCTAssertEqual(a.count, b.count)
        let steps = zip(a, b).map { abs(Int($0) - Int($1)) }
        let differing = stride(from: 0, to: steps.count, by: 4).filter { steps[$0..<$0 + 4].contains { $0 > 0 } }.count
        print("BAKESTRIPBANDS | strips=\(strips) walks=\(walks) differing=\(differing) of \(steps.count / 4) most=\(steps.max() ?? 0)")
        XCTAssertLessThanOrEqual(steps.max() ?? 0, 2, "the bands' bake must be the whole frame within two channel steps")
    }

    /// **An answer's striped composite walks each cel once even when the budget has room for few of their
    /// pictures** — TODO 190, MEASURED on `HideSceneUITests`: the live pair after a hide composited in four
    /// strips, each strip's room evicted the layer pictures the first strip had walked (at rest no host
    /// shows them), and the next strip walked the 4,142-stroke layer again — 3.5 s and then 3.1 s for one
    /// tap. An answer keeps the pictures it reads until it has its picture (`VectorRenderCache.pinning`).
    /// Room here for the frame and two of the four pictures, so without that every strip walks again.
    func testAnAnswersStripedCompositeWalksEachCelOnceWhenItsPicturesDoNotAllFit() throws {
        let manager = makeDocument()
        manager.setLayerEffect(layerIndex: 0, to: .hsvShift(Effect.HSVShift(hueDegrees: 120)))
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        let budget = stripBudget(rows: 100, recipe: recipe)
        let strips = StripedCompositor.plan(for: recipe, budgetBytes: budget).count
        XCTAssertGreaterThan(strips, 2, "Fixture: the budget must cut the frame into several strips")
        let frame = Int(canvas.width) * Int(canvas.height) * 4

        let shared = MemoryBudget.shared
        let total = shared.totalBytes, reserve = shared.answerReserveBytes
        defer { shared.totalBytes = total; shared.reserveForAnswers(pictureBytes: reserve) }
        MaskResolver.clearCache(); PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll()
        shared.reserveForAnswers(pictureBytes: 0)
        shared.trim(for: .background)
        shared.totalBytes = shared.heldBytes + frame * 3
        WalkProbe.reset()
        let made = JobClass.$outsideAJob.withValue(.answer) { recipe.composite(budgetBytes: budget) }
        let walks = WalkProbe.walks
        shared.totalBytes = total
        XCTAssertNotNil(made, "an answer is always made: \(shared.censusField)")
        XCTAssertLessThanOrEqual(walks, layerCount,
                                 "an answer's \(strips) strips walked \(layerCount) cels \(walks) times: each strip's "
                                 + "room evicted the pictures the strips before it had walked")
        MaskResolver.clearCache(); PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll()
        let whole = Compositor.composite(recipe.resolve())
        assertPixelsIdentical(made, whole, "the answer's striped frame must be the whole frame, byte for byte")
    }

    /// The streamed flat stack — what a plain document of normal layers takes.
    func testAFlatStackBakeWalksEachVectorCelOnceAndMatchesTheWholeFrame() throws {
        try bakeAndCompare(streaming: true)
    }

    /// The strips, for a stack the stream does not take: each strip draws its band of the cel's one
    /// picture instead of re-walking its display list.
    func testAStripedBakeWalksEachVectorCelOnceAndMatchesTheWholeFrame() throws {
        try bakeAndCompare(streaming: false)
    }
}
