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

    /// **A strip's band of a cel whose picture stands is cut from that picture, not drawn into a copy** —
    /// the install gate, Dec 7: under HSV every strip of the live pair's composite held a 31 MiB band per
    /// cel beside the five 95 MiB pictures it was cut from, 204 MiB at the app's peak, each asked by an
    /// answer already holding its frame and so granted past the budget (`PixelOps+31MiB/holds`); the app
    /// reached 1,260–1,391 MiB against the gate's 1,165. The band is the picture's own bytes: the budget
    /// holds no more while it lives, and its pixels are the picture's rows.
    func testAStripsBandOfAStandingPictureHoldsNothingMoreThanThePicture() throws {
        let manager = makeDocument()
        let shared = MemoryBudget.shared
        let total = shared.totalBytes
        defer { shared.totalBytes = total }
        MaskResolver.clearCache(); PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll()
        shared.totalBytes = shared.heldBytes + Int(canvas.width) * Int(canvas.height) * 4 * 40
        let cold = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        autoreleasepool { XCTAssertNotNil(Compositor.composite(cold.resolve()), "PREMISE: the cold frame composites") }
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        XCTAssertEqual(StripedCompositor.coldLeafCount(recipe), 0, "PREMISE: every cel's picture stands")
        let leaf = try XCTUnwrap(recipe.leaves.compactMap { $0 }.first)
        guard case .cel(let cel)? = leaf.content else { return XCTFail("PREMISE: the first leaf is a cel") }
        let whole = try XCTUnwrap(PixelOps.rasterize(cel, canvasSize: canvas, quality: recipe.quality)?.cgImage)

        let rows = CGSize(width: canvas.width, height: 120), top: CGFloat = 200
        let held = shared.heldBytes
        let band = PixelOps.rasterize(cel, canvasSize: rows, quality: recipe.quality,
                                      window: StripWindow(frameSize: canvas, origin: CGPoint(x: 0, y: top)))
        XCTAssertEqual(shared.heldBytes, held, "a strip's band of a standing picture asked the budget for "
                       + "\(shared.heldBytes - held) bytes: it was drawn into a copy beside the picture")
        assertPixelsIdentical(band?.cgImage, whole.cropping(to: CGRect(origin: CGPoint(x: 0, y: top), size: rows)),
                              "the band is the picture's rows \(Int(top))–\(Int(top + rows.height))")
    }

    /// **The owner's graded scene bakes within an iPad 9's budget** — TODO (18): HSV Shift on one of five
    /// vector layers at 5000², and the bake was refused part-way through every strip for ever. Each strip
    /// draws its band of every cel's full-frame memo (five of them, 476 MiB), and the strips had been
    /// priced as if the frame and one leaf were all that was held, so their GPU textures were asked for
    /// over the memos and refused (`MetalCompositor`'s `makeRoom`). `FrameBaker.stripPlan` prices every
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
        let plan = FrameBaker.stripPlan(for: recipe, ceiling: 192 << 20)
        let baked = JobClass.$outsideAJob.withValue(.later) { FrameBaker.composite(recipe, ceiling: 192 << 20) }
        XCTAssertNotNil(baked, "a graded 5000² frame of five layers must bake in strips of \(plan.budgetBytes >> 20) MiB "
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

    /// **A bake refused part-way does not ask again for the same plan in the same room, for ever** — TODO 192.
    /// `HideSceneUITests`' scene in small (a folder of four vector layers — a band, a bar graded HSV, scribbles —
    /// one cel a frame over three frames, 1100×1600) at the iPad 9's proportions of the one budget (9.35 frames,
    /// a frame's reserve, 117/95 of a frame held by the rest of the app, the decoded ring's two frames, strips
    /// under 192/95 of a frame). MEASURED on main before the fix, Metal: the cold bake and the hide's bake each
    /// deferred a frame 198–235 times in 90 s, every retry the same 73-strip plan refused at the same chunk
    /// (`MetalCompositor.attempt`, R3), and the third frame never landed; the hide's bake walked the layers 702
    /// times. The plan set the cels' whole pictures aside, found no quarter frame beside them and planned the
    /// quarter frame anyway; the strips then made each picture one more of which fitted, and those took the
    /// room the strip's own textures needed. Fixed: every frame lands at its first try, 87–114 walks.
    func testHideScenesBakeLandsEveryFrameAtTheFirstTryAtTheIPad9sProportions() throws {
        try assertTheHideScenesBakeLandsAtTheFirstTry()
    }

    /// **The same hide, with the shown frame's mask let go before its bake** — what the Release fast tier of
    /// 4e840494 met on and off (269 walks against 73). The first frame resolved the mask again and kept its
    /// pictures, and the second was planned in the 1.0 frame left beside them, at the quarter-frame floor:
    /// the plan counted no picture it could evict whose bytes its grant holds (`MemoryBudget.roomForLaterWork`).
    /// The ring was reading the other frames' pictures from before the hide beside it, which took that room
    /// (`FrameBaker.topUpRing`). MEASURED on Metal, Debug: 269 walks before, 65 with either fixed, 34 with both.
    func testHideScenesBakeLandsAtTheFirstTryWithTheShownFramesMaskLetGo() throws {
        try assertTheHideScenesBakeLandsAtTheFirstTry(beforeTheBake: { MaskResolver.clearCache() })
    }

    /// **And beside the ring as the app makes it** (`CanvasManager.makeFrameBaker`: its frames counted once, by
    /// their pixels' grant, and kept only in case while stopped), so the bake's admissions may take them: every
    /// frame lands at its first try and is the whole-frame composite, byte for byte.
    func testHideScenesBakeLandsAtTheFirstTryBesideTheAppsRing() throws {
        try assertTheHideScenesBakeLandsAtTheFirstTry(asTheAppsRing: true, beforeTheBake: { MaskResolver.clearCache() })
    }

    private func assertTheHideScenesBakeLandsAtTheFirstTry(asTheAppsRing: Bool = false, beforeTheBake: () -> Void = {}) throws {
        for backend in [CompositorBackend.metal, .coreGraphics] {
            let bake = try hideScenesBake(backend, asTheAppsRing: asTheAppsRing, beforeTheBake: beforeTheBake)
            print("BAKEFIRSTTRY | \(backend) \(bake)")
            XCTAssertEqual(bake.coldBaked, bake.frames, "\(backend): the cold bake lands every frame: \(bake.census)")
            XCTAssertEqual(bake.coldDeferred, 0, "\(backend): the cold bake lands each frame at its first try: \(bake.census)")
            XCTAssertEqual(bake.hideBaked, bake.frames, "\(backend): the hide's bake lands every frame: \(bake.census)")
            XCTAssertEqual(bake.hideDeferred, 0, "\(backend): the hide's bake lands each frame at its first try: \(bake.census)")
            XCTAssertEqual(bake.refusals, 0, "\(backend): the hide's bake asks for nothing it is refused: \(bake.census)")
            XCTAssertLessThanOrEqual(bake.walks, 200, "\(backend): the hide's bake walked the layers \(bake.walks) times")
            // A frame whose cels' pictures do not all fit is walked in bands, within two channel steps
            // (`testWithNoRoomForTheCelsPicturesAStripedBakeWalksBandsRatherThanBeRefused`); with room, exact.
            XCTAssertLessThanOrEqual(bake.mostChannelSteps, asTheAppsRing ? 0 : 2,
                                     "\(backend): a stored frame differs from the whole-frame composite")
        }
    }

    /// What the hide scene's cold bake and the bake after its hide did.
    private struct HideBake {
        var frames = 0, coldBaked = 0, coldDeferred = 0, hideBaked = 0, hideDeferred = 0
        var refusals = 0, walks = 0, mostChannelSteps = 0
        var census = ""
    }

    private func hideScenesBake(_ backend: CompositorBackend, asTheAppsRing: Bool, beforeTheBake: () -> Void) throws -> HideBake {
        let size = CGSize(width: 1100, height: 1600), frames = 3
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BakeStripWalkLogicTests-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        Compositor.backend = backend
        MaskResolver.clearCache(); PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll()
        let manager = try hideScene(size: size, frames: frames)
        let frame = CompositorBudget.textureBytes(for: size)
        let shared = MemoryBudget.shared
        let total = shared.totalBytes, reserve = shared.answerReserveBytes
        defer { shared.totalBytes = total; shared.reserveForAnswers(pictureBytes: reserve) }
        shared.trim(for: .background)
        shared.totalBytes = shared.heldBytes + frame * 935 / 100
        shared.reserveForAnswers(pictureBytes: frame)
        let rest = shared.admit(frame * 117 / 95, as: .answer)
        defer { rest?.release() }
        let ring = asTheAppsRing ? DecodedFrameRing(byteBudget: frame * 2, nextUse: .unlikely, charged: false)
            : DecodedFrameRing(byteBudget: frame * 2)
        let baker = FrameBaker(manager: manager, store: FrameBakeStore(root: root, byteCeiling: 512 << 20), ring: ring)
        baker.budgetBytes = frame * 192 / 95
        defer { baker.isSuspended = true }

        func drain(_ step: String) {
            var settled = false
            let idle = expectation(description: "\(backend) \(step): the bake queue drains")
            baker.onIdle = {
                guard !settled else { return }
                settled = true
                idle.fulfill()
            }
            baker.kick()
            wait(for: [idle], timeout: 60)
            baker.onIdle = nil
        }
        var bake = HideBake(frames: frames)
        baker.markEverythingDirty()
        drain("cold")
        bake.coldBaked = baker.bakedCount
        bake.coldDeferred = baker.deferredCount

        // The hide, as the artist makes it: its answer on the shown frame, then the bake of every frame.
        manager.toggleLayerVisibility(layerIndex: 3)
        let shown = try XCTUnwrap(manager.makeFrameRecipe(atFrame: manager.currentFrame, includeBackground: true))
        XCTAssertNotNil(autoreleasepool { JobClass.$outsideAJob.withValue(.answer) { shown.composite() } })
        beforeTheBake()
        WalkProbe.reset()
        let refusals = shared.refusals
        baker.noteDocumentChanged()
        drain("hide")
        bake.walks = WalkProbe.walks
        bake.refusals = shared.refusals - refusals
        bake.hideBaked = baker.bakedCount - bake.coldBaked
        bake.hideDeferred = baker.deferredCount - bake.coldDeferred
        bake.census = shared.censusField

        // Each stored frame against its composite in one piece, with the whole budget back.
        shared.totalBytes = total
        for index in 0..<frames {
            try autoreleasepool {
                let key = try XCTUnwrap(baker.keyByFrame[index]), stored = try XCTUnwrap(baker.store.loadDecoded(key))
                let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: index, includeBackground: true))
                let whole = try XCTUnwrap(FrameBakeStore.bgraBytes(try XCTUnwrap(Compositor.composite(recipe.resolve()))))
                XCTAssertEqual(stored.pixels.count, whole.bytes.count, "\(backend) frame \(index)")
                stored.pixels.withUnsafeBytes { a in
                    whole.bytes.withUnsafeBytes { b in
                        for i in 0..<min(a.count, b.count) where a[i] != b[i] {
                            bake.mostChannelSteps = max(bake.mostChannelSteps, abs(Int(a[i]) - Int(b[i])))
                        }
                    }
                }
            }
        }
        return bake
    }


    /// `UITestSeeds.seedHideSceneIfRequested`'s layout in small: a folder of four vector layers — the band at
    /// mid-height, a short grey bar graded HSV, scribbles of 40 and 60 strokes over the top and bottom thirds —
    /// and each cel its frame's mark.
    /// The strip plan reaches every thread a walk runs on: `PixelOps.parallelMap` fans cels out with
    /// `concurrentPerform`, which a task-local does not cross, so a plan of bands that stopped at the
    /// calling thread would let the other threads' walks make whole pictures the plan had no room for —
    /// the refused composite `FrameBaker.stripPlan` exists to stop retrying unchanged.
    func testTheStripPlanReachesEveryThreadOfAParallelMap() {
        let seen = StripedCompositor.$keepsWholePictures.withValue(false) {
            PixelOps.parallelMap(64) { _ -> Bool in
                Thread.sleep(forTimeInterval: 0.001)
                return StripedCompositor.keepsWholePictures
            }
        }
        XCTAssertEqual(seen.filter { $0 }.count, 0, "a parallel walk saw whole pictures allowed under a plan of bands")
        XCTAssertTrue(StripedCompositor.keepsWholePictures, "outside a plan, whole pictures stay the default")
    }

    private func hideScene(size: CGSize, frames: Int) throws -> CanvasManager {
        let manager = CanvasManager()
        manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
        manager.canvasSize = size
        for _ in 0..<4 { manager.addVectorLayer() }
        let folder = try XCTUnwrap(manager.addFolder(name: "Folder"))
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: size.width * x, y: size.height * y) }
        func line(_ points: [CGPoint], _ colour: CodableColor, width: CGFloat) -> VectorStroke {
            VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: colour, size: width, opacity: 1,
                         samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                                channels: .pressureOnly))
        }
        let grey = CodableColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1)
        func scribbles(_ count: Int) -> [VectorStroke] {
            (0..<count).map { _ in
                let top = random() < 0.5
                var point = at(0.05 + random() * 0.9, top ? 0.04 + random() * 0.16 : 0.80 + random() * 0.16)
                return line((0..<12).map { _ in
                    point.x += (random() - 0.5) * size.width * 0.02
                    point.y += (random() - 0.5) * size.height * 0.02
                    return point
                }, grey, width: 3)
            }
        }
        let band = size.height * 0.06
        for layer in 0..<4 {
            manager.layers[layer].parentFolderID = folder
            manager.layers[layer].cels = (0..<frames).map { frame in
                let cel = Cel(id: UUID(), startFrame: frame, frameCount: 1,
                              raster: .empty(size: size), vector: .empty(size: size))
                var strokes: [VectorStroke]
                switch layer {
                case 0: strokes = [line([at(0.1, 0.5), at(0.9, 0.5)], CodableColor(red: 0.9, green: 0, blue: 0, alpha: 1), width: band)]
                case 1: strokes = [line([at(0.12, 0.5), at(0.26, 0.5)], grey, width: band * 2)]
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
        manager.setLayerEffect(layerIndex: 1, to: .hsvShift(Effect.HSVShift(hueDegrees: 180)))
        manager.currentFrame = 0
        return manager
    }

    /// **A picture another frame left standing is room for the strips, as it is for their admissions** — a
    /// bake's R3 admission evicts it, so the plan counts it (`MemoryBudget.roomForLaterWork`). Counted from
    /// charged memos alone, the plan left out every layer picture, whose bytes its grant holds, and how many
    /// strips a frame was cut into depended on which other frames' pictures happened to stand
    /// (`testHideScenesBakeLandsAtTheFirstTryWithTheShownFramesMaskLetGo`).
    func testAPictureAnotherFrameLeftStandingIsRoomForTheStrips() throws {
        let manager = makeDocument()
        let frame = Int(canvas.width) * Int(canvas.height) * 4
        let shared = MemoryBudget.shared
        let total = shared.totalBytes, reserve = shared.answerReserveBytes
        defer { shared.totalBytes = total; shared.reserveForAnswers(pictureBytes: reserve) }
        MaskResolver.clearCache(); PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll()
        shared.reserveForAnswers(pictureBytes: 0)
        shared.trim(for: .background)
        let other = VectorCanvas(size: canvas, strokes: [VectorStroke(
            id: UUID(), brush: TestBrushes.hardRound, color: CodableColor(red: 1, green: 0, blue: 0, alpha: 1),
            size: 14, opacity: 1, samples: StrokeSamples([VectorSample(x: 40, y: 40, pressure: 1),
                                                          VectorSample(x: 400, y: 400, pressure: 1)],
                                                         channels: .pressureOnly))])
        autoreleasepool { _ = other.render() }
        XCTAssertTrue(other.hasCachedImage, "PREMISE: another frame's picture stands")
        shared.totalBytes = shared.heldBytes + frame * 6

        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        let standing = JobClass.$outsideAJob.withValue(.later) { FrameBaker.stripPlan(for: recipe, ceiling: .max) }
        autoreleasepool { other.dropCachedImage() }
        XCTAssertFalse(other.hasCachedImage, "PREMISE: the picture is let go")
        let letGo = JobClass.$outsideAJob.withValue(.later) { FrameBaker.stripPlan(for: recipe, ceiling: .max) }
        XCTAssertEqual(standing, letGo, "the strips were planned as if the other frame's picture were not there to evict: "
                       + "\(standing.budgetBytes >> 10) KiB standing against \(letGo.budgetBytes >> 10) KiB let go")
    }

    /// **A picture already standing is not set aside twice in a bake's strip budget** — PERFORMANCE §39.1
    /// item 3, MEASURED on `BakeCostBench`: with a frame's five pictures standing the budget set a whole frame
    /// aside for each of them again, on top of the room their own grants had already taken, so the warmer the
    /// scene the more strips (~80 a frame against the cold frame's 10). Standing, the four pictures cost the
    /// room exactly what they hold, so the strips are the cold frame's. A cold cel in a folder is counted too.
    func testAPictureAlreadyStandingIsNotSetAsideTwiceInTheStripBudget() throws {
        let manager = makeDocument()
        manager.setLayerEffect(layerIndex: 0, to: .hsvShift(Effect.HSVShift(hueDegrees: 120)))
        let frame = Int(canvas.width) * Int(canvas.height) * 4
        let shared = MemoryBudget.shared
        let total = shared.totalBytes, reserve = shared.answerReserveBytes
        defer { shared.totalBytes = total; shared.reserveForAnswers(pictureBytes: reserve) }
        MaskResolver.clearCache(); PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll()
        shared.reserveForAnswers(pictureBytes: 0)
        shared.trim(for: .background)
        shared.totalBytes = shared.heldBytes + frame * 40

        let cold = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        XCTAssertEqual(StripedCompositor.coldLeafCount(cold), layerCount, "PREMISE: no picture stands yet")
        let coldBudget = JobClass.$outsideAJob.withValue(.later) { FrameBaker.stripPlan(for: cold, ceiling: .max).budgetBytes }
        let held = shared.heldBytes
        // In a pool of its own, so the composite's buffers are let go and only the pictures stay held.
        autoreleasepool {
            XCTAssertNotNil(JobClass.$outsideAJob.withValue(.later) { FrameBaker.composite(cold, ceiling: .max) })
        }
        let warm = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        XCTAssertEqual(StripedCompositor.coldLeafCount(warm), 0, "PREMISE: every cel's picture stands")
        XCTAssertGreaterThanOrEqual(shared.heldBytes - held, layerCount * frame, "PREMISE: the pictures are held")
        print("BAKESTRIPBUDGET | held after the cold composite \((shared.heldBytes - held) / frame) frames + \((shared.heldBytes - held) % frame) B")
        let warmBudget = JobClass.$outsideAJob.withValue(.later) { FrameBaker.stripPlan(for: warm, ceiling: .max).budgetBytes }
        let price = FrameBaker.stripRowPrice(of: warm)
        let picture = frame / price.held * price.planned
        XCTAssertEqual(Double(warmBudget), Double(coldBudget), accuracy: Double(picture) / 2,
                       "standing pictures were set aside again: \(warmBudget >> 10) KiB warm against \(coldBudget >> 10) KiB cold")

        // A cold cel inside a folder is a source the composite is still to resolve.
        let ids = manager.layers.prefix(2).map(\.id)
        XCTAssertNotNil(manager.groupLayers(ids[0], with: ids[1]))
        VectorRenderCache.removeAll()
        let folded = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        XCTAssertEqual(StripedCompositor.coldLeafCount(folded), layerCount, "the cels in a folder are counted")
    }

    /// **A bake yields to an answer between chunks, not only between strips** — SCHEDULER.md rule 3,
    /// PERFORMANCE §39.5. Once the strips are planned against the room really free they are ~8× taller
    /// (80 → 10 on `BakeCostBench`), and a bake parked only between strips ran a whole strip — several
    /// chunks — before an answer could have the machine. Composited as later work, no two composites may
    /// run back to back without a checkpoint; as an answer, nothing parks and nothing is counted.
    func testABakeYieldsBetweenEveryChunkOfATallStrip() throws {
        let manager = makeDocument()
        manager.setLayerEffect(layerIndex: 0, to: .hsvShift(Effect.HSVShift(hueDegrees: 120)))
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: true))
        // Strips a third of the frame tall, each chunk one leaf: several chunks a strip.
        let budget = stripBudget(rows: Int(canvas.height) / 3, recipe: recipe)
        let strips = StripedCompositor.plan(for: recipe, budgetBytes: budget).count
        CompositeProbe.begin()
        let made = JobClass.$outsideAJob.withValue(.later) { recipe.composite(budgetBytes: budget) }
        let longest = CompositeProbe.longestLaterRunWithoutCheckpoint()
        let composites = CompositeProbe.end().count
        XCTAssertNotNil(made)
        XCTAssertGreaterThanOrEqual(composites, 2 * strips, "PREMISE: a strip is several chunks (\(composites) in \(strips) strips)")
        XCTAssertEqual(longest, 1, "later work ran \(longest) composites back to back without a checkpoint")

        CompositeProbe.begin()
        XCTAssertNotNil(JobClass.$outsideAJob.withValue(.answer) { recipe.composite(budgetBytes: budget) })
        XCTAssertEqual(CompositeProbe.longestLaterRunWithoutCheckpoint(), 0, "an answer's composites are not later work")
        CompositeProbe.end()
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
