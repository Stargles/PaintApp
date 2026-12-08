import XCTest
import UIKit

/// **The live pair held is repaired where an edit changed it, byte for byte the pair composited whole** —
/// `LivePairRepair`, PERFORMANCE §44.1. An Undo tapped at rest took 2.2–3.0 s on a Test1-shaped scene (Release): the
/// held pair went stale, and under the HSV layer the pair is one picture of the whole frame, composited again.
///
/// The pins: the window comes from an exact diff of the two recipes' frozen elements (`Frozen.changedInk`); a band no
/// changed leaf reaches is the held picture itself; a repaired band equals the whole band's composite in every byte,
/// on both backends, with a grade that reads only its own pixel (the window is the ink) and with a blur (whole rows
/// grown by the apron); two repairs of equal-sized windows in two places are each their own, and a window is never
/// a whole flatten of its size (RENDER §3.8's size-keyed memo trap); and the cel a repair changed is walked over its
/// window, never made a whole picture.
@MainActor
final class LivePairRepairLogicTests: XCTestCase {

    private let canvas = CGSize(width: 480, height: 320)

    override func setUp() {
        super.setUp()
        MaskResolver.clearCache()
        PixelOps.clearRasterizeCache()
    }

    override func tearDown() {
        Compositor.backend = Compositor.defaultBackend
        MaskResolver.clearCache()
        PixelOps.clearRasterizeCache()
        VectorRenderCache.removeAll()
        super.tearDown()
    }

    // MARK: - Fixtures

    private func stroke(from a: CGPoint, to b: CGPoint, width: CGFloat = 14, hue: CGFloat = 0.8) -> VectorStroke {
        VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                     color: CodableColor(red: hue, green: 0.2, blue: 1 - hue, alpha: 1), size: width, opacity: 1,
                     samples: StrokeSamples([VectorSample(x: a.x, y: a.y, pressure: 1),
                                             VectorSample(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 + 3, pressure: 1),
                                             VectorSample(x: b.x, y: b.y, pressure: 1)], channels: .pressureOnly))
    }

    /// Bottom to top: a vector layer of lines across the canvas, the active vector layer, and `effect` over both
    /// (a value layer) when given. The active layer is selected.
    @MainActor private struct Scene {
        let manager: CanvasManager
        let lower = 0, active = 1
        func canvas(_ index: Int) -> VectorCanvas { manager.layers[index].cels[0].vector! }
        /// The whole frame in one picture, as under a grade (`LivePairCut.overHost`, hiding nothing).
        func over() -> SandwichRecipe? { manager.makeSandwichRecipe(atFrame: 0, over: []) }
        /// Cut around the active layer (`LivePairCut.aroundHost`).
        func around() -> SandwichRecipe? { manager.makeSandwichRecipe(atFrame: 0, runs: [[active]]) }
        func edit(_ index: Int, _ change: ([VectorElement]) -> [VectorElement]) {
            let c = canvas(index)
            c.elements = change(c.elements)
            c.bumpVersion()
        }
    }

    private func scene(effect: Effect?) -> Scene {
        let manager = CanvasFixture.manager(layerCount: 0)
        manager.canvasSize = canvas
        XCTAssertTrue(manager.addVectorLayer(name: "lower"))
        XCTAssertTrue(manager.addVectorLayer(name: "active"))
        let s = Scene(manager: manager)
        for y in stride(from: CGFloat(20), to: canvas.height, by: 40) {
            s.canvas(s.lower).addStroke(stroke(from: CGPoint(x: 10, y: y), to: CGPoint(x: canvas.width - 10, y: y + 8),
                                               hue: 0.1))
        }
        s.canvas(s.active).addStroke(stroke(from: CGPoint(x: 60, y: 60), to: CGPoint(x: 140, y: 90)))
        s.canvas(s.active).addStroke(stroke(from: CGPoint(x: 300, y: 200), to: CGPoint(x: 380, y: 230)))
        if let effect {
            manager.addValueLayer(effect: effect, name: "Grade")
        }
        manager.currentLayerIndex = s.active
        XCTAssertEqual(manager.layers[s.active].name, "active", "PREMISE: the drawing is selected")
        return s
    }

    private func held(_ recipe: SandwichRecipe, _ pictures: [CGImage?]) -> LivePairRepair.Held {
        LivePairRepair.Held(basis: LivePairRepair.Basis(recipe), pictures: pictures)
    }

    /// **The owner's scene shape** (`UITestSeeds.seedHideSceneIfRequested`, the Test1 shape `UndoAtRestUITests` times):
    /// four vector layers in a folder, the drawing (0) at the bottom and selected, layer 1 graded by its own HSV Shift
    /// (a mask stack: the grade reaches only through its own ink), lines across the canvas on each. The recipe is
    /// the live pair's, hiding what the live host run leaves out.
    @MainActor private struct OwnersShape {
        let scene: Scene
        let hidden: [Int]
        func recipe() -> SandwichRecipe? { scene.manager.makeSandwichRecipe(atFrame: 0, over: hidden) }
    }

    private func ownersShape() throws -> OwnersShape {
        let manager = CanvasFixture.manager(layerCount: 0)
        manager.canvasSize = canvas
        let folder = try XCTUnwrap(manager.addFolder(name: "Folder"))
        for _ in 0..<4 { XCTAssertTrue(manager.addVectorLayer()) }
        for index in 0..<4 {
            manager.layers[index].parentFolderID = folder
            let y = CGFloat(40 + 60 * index)
            manager.layers[index].cels[0].vector?.addStroke(stroke(from: CGPoint(x: 20, y: y), to: CGPoint(x: 400, y: y + 10),
                                                                    width: 30, hue: CGFloat(index) / 4))
        }
        manager.layers[1].effect = .hsvShift(Effect.HSVShift(hueDegrees: 180))
        manager.currentLayerIndex = 0
        let hidden = manager.leavesLeftOutOfThePicture(run: manager.liveHostRun(tree: manager.renderTree(atFrame: 0)))
        return OwnersShape(scene: Scene(manager: manager), hidden: hidden)
    }

    private func bytes(_ image: CGImage?, file: StaticString = #filePath, line: UInt = #line) throws -> [UInt8] {
        try XCTUnwrap(FrameBakeStore.bgraBytes(try XCTUnwrap(image, file: file, line: line)), file: file, line: line).bytes
    }

    private func maxDelta(_ a: [UInt8], _ b: [UInt8]) -> Int {
        a.count == b.count ? zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0 : 255
    }

    private func forEachBackend(_ body: (CompositorBackend) throws -> Void) rethrows {
        for backend in [CompositorBackend.coreGraphics, .metal] {
            Compositor.backend = backend
            MaskResolver.clearCache()
            PixelOps.clearRasterizeCache()
            VectorRenderCache.removeAll()
            try body(backend)
        }
    }

    // MARK: - The frozen diff

    func testTheDiffBoundsWhatLeftArrivedOrWasRewrittenAndRefusesASwap() throws {
        let s = scene(effect: nil)
        let c = s.canvas(s.active)
        let first = c.elements[0], second = c.elements[1]
        let before = c.freeze(quality: .full)
        XCTAssertEqual(c.freeze(quality: .full).changedInk(since: before), .nothing, "the same list paints the same")

        s.edit(s.active) { Array($0.dropLast()) }
        guard case .within(let departed) = c.freeze(quality: .full).changedInk(since: before) else {
            return XCTFail("a departed stroke is bounded")
        }
        XCTAssertTrue(departed.contains(CGRect(x: 300, y: 200, width: 80, height: 30)), "where it was: \(departed)")
        XCTAssertFalse(departed.intersects(CGRect(x: 60, y: 60, width: 80, height: 30)), "not the stroke that stayed")

        let gone = c.freeze(quality: .full)
        s.edit(s.active) { $0 + [second] }
        guard case .within(let arrived) = c.freeze(quality: .full).changedInk(since: gone) else {
            return XCTFail("an arrived stroke is bounded")
        }
        XCTAssertEqual(arrived, departed, "a Redo's window is its Undo's")

        let both = c.freeze(quality: .full)
        var moved = stroke(from: CGPoint(x: 60, y: 160), to: CGPoint(x: 140, y: 190))
        moved.id = first.id
        s.edit(s.active) { [.stroke(moved), $0[1]] }
        guard case .within(let rewritten) = c.freeze(quality: .full).changedInk(since: both) else {
            return XCTFail("a rewritten stroke is bounded")
        }
        XCTAssertTrue(rewritten.contains(CGRect(x: 60, y: 60, width: 80, height: 130)), "where it was and is: \(rewritten)")

        let rewrote = c.freeze(quality: .full)
        s.edit(s.active) { [$0[1], $0[0]] }
        XCTAssertEqual(c.freeze(quality: .full).changedInk(since: rewrote), .unknown,
                       "two unchanged strokes that changed places change their overlap with no element changed")
    }

    // MARK: - Reuse, repair, whole

    /// **An Undo under a grade that reads only its own pixel: the one picture is repaired over the ink alone**,
    /// byte for byte the whole frame's — the owner's Test1 (HSV over the drawing), on both backends.
    func testAnUndoUnderAGradeRepairsThePictureOverItsInkByteForByte() throws {
        try forEachBackend { backend in
            let s = scene(effect: .hsvShift(Effect.HSVShift(hueDegrees: 40)))
            let old = try XCTUnwrap(s.over())
            XCTAssertEqual(old.bands.count, 1, "PREMISE: one picture under a grade")
            let pictures = try XCTUnwrap(old.compositeBands())
            s.edit(s.active) { Array($0.dropLast()) }
            let new = try XCTUnwrap(s.over())
            let plan = LivePairRepair.plan(band: 0, of: new, held: LivePairRepair.Basis(old))
            guard case .repair(let core, _) = plan else { return XCTFail("\(backend): repaired, not \(plan)") }
            XCTAssertLessThan(core.width * core.height, canvas.width * canvas.height / 8,
                              "\(backend): the window is the undone ink, not the frame: \(core)")
            let counts = LivePairRepair.counts
            let repaired = try XCTUnwrap(new.compositeBands(repairing: held(old, pictures)))
            XCTAssertEqual(LivePairRepair.counts.repaired, counts.repaired + 1, "\(backend): one band repaired")
            let whole = try XCTUnwrap(new.compositeBands())
            XCTAssertEqual(try bytes(repaired[0]), try bytes(whole[0]), "\(backend): the repair is the whole picture")
            XCTAssertNotEqual(try bytes(pictures[0]), try bytes(whole[0]), "PREMISE: the Undo changed the picture")
        }
    }

    /// **The owner's scene shape: the drawing at the bottom of a folder, a vector layer graded by its own HSV Shift
    /// above it, scribbles above that** (`UITestSeeds.seedHideSceneIfRequested`, the Test1 shape `UndoAtRestUITests`
    /// times). An Undo of the drawing's last stroke repairs the one picture, byte for byte.
    func testTheOwnersSceneShapeRepairsAnUndoUnderAGradedVectorLayer() throws {
        try forEachBackend { backend in
            let owner = try ownersShape()
            owner.scene.canvas(0).addStroke(stroke(from: CGPoint(x: 100, y: 200), to: CGPoint(x: 160, y: 230)))
            let old = try XCTUnwrap(owner.recipe())
            let pictures = try XCTUnwrap(old.compositeBands())
            owner.scene.edit(0) { Array($0.dropLast()) }
            let new = try XCTUnwrap(owner.recipe())
            let why = "hidden \(owner.hidden) masks \(old.maskStacks.count) bands equal \(old.bands == new.bands) "
                + "plain \(FrameTileKeys.plainlyDrawnLeaves(new.bandRecipe(0)).sorted()) leaves \(new.bands[0].leafLayerIndices)"
            guard case .repair = LivePairRepair.plan(band: 0, of: new, held: LivePairRepair.Basis(old)) else {
                return XCTFail("\(backend): repaired, not \(LivePairRepair.plan(band: 0, of: new, held: LivePairRepair.Basis(old))): \(why)")
            }
            let repaired = try XCTUnwrap(new.compositeBands(repairing: held(old, pictures)))
            let whole = try bytes(try XCTUnwrap(new.compositeBands())[0]), mine = try bytes(repaired[0])
            XCTAssertEqual(mine, whole, "\(backend): the repair is the whole picture (max delta \(maxDelta(mine, whole)))")
        }
    }

    /// **A blur reaches sideways and down: the window is whole rows grown by the apron**, and still exact.
    func testAnUndoUnderABlurRepairsWholeRowsGrownByTheApron() throws {
        try forEachBackend { backend in
            let s = scene(effect: .blur(Effect.Blur(radius: 6)))
            let old = try XCTUnwrap(s.over())
            let pictures = try XCTUnwrap(old.compositeBands())
            s.edit(s.active) { Array($0.dropLast()) }
            let new = try XCTUnwrap(s.over())
            guard case .repair(let core, let apron) = LivePairRepair.plan(band: 0, of: new, held: LivePairRepair.Basis(old))
            else { return XCTFail("\(backend): repaired") }
            XCTAssertGreaterThan(apron, 0, "PREMISE: a blur has an apron")
            XCTAssertEqual(core.width, canvas.width, "\(backend): whole rows")
            XCTAssertLessThan(core.height, canvas.height, "\(backend): not the whole frame")
            let repaired = try XCTUnwrap(new.compositeBands(repairing: held(old, pictures)))
            let whole = try XCTUnwrap(new.compositeBands())
            XCTAssertEqual(try bytes(repaired[0]), try bytes(whole[0]), "\(backend): the repair is the whole picture")
        }
    }

    /// **Another layer's Undo, cut around the active layer: the half it is in is repaired, the other is the one
    /// held** — the same picture object, nothing composited.
    func testAnotherLayersUndoRepairsItsHalfAndReusesTheOther() throws {
        try forEachBackend { backend in
            let s = scene(effect: nil)
            let manager = s.manager
            XCTAssertTrue(manager.addVectorLayer(name: "upper"))
            let upper = manager.currentLayerIndex
            manager.layers[upper].cels[0].vector?.addStroke(stroke(from: CGPoint(x: 200, y: 40), to: CGPoint(x: 260, y: 280)))
            manager.currentLayerIndex = s.active
            let old = try XCTUnwrap(s.around())
            XCTAssertEqual(old.bands.count, 3, "PREMISE: below, the host, above")
            let halves = try XCTUnwrap(old.compositeHalves())
            s.edit(s.lower) { Array($0.dropFirst()) }
            let new = try XCTUnwrap(s.around())
            let counts = LivePairRepair.counts
            let repaired = try XCTUnwrap(new.compositeHalves(repairing: held(old, [halves.below, nil, halves.above])))
            XCTAssertTrue(repaired.above === halves.above, "\(backend): the half no change reaches is the one held")
            XCTAssertEqual(LivePairRepair.counts.reused, counts.reused + 1, "\(backend): one reused")
            XCTAssertEqual(LivePairRepair.counts.repaired, counts.repaired + 1, "\(backend): one repaired")
            let whole = try XCTUnwrap(new.compositeHalves())
            XCTAssertEqual(try bytes(repaired.below), try bytes(whole.below), "\(backend): the repaired half is whole")
        }
    }

    /// **A change the diff cannot bound is composited whole** — two strokes that changed places.
    func testAChangeTheDiffCannotBoundIsCompositedWhole() throws {
        let s = scene(effect: .hsvShift(Effect.HSVShift(hueDegrees: 40)))
        let old = try XCTUnwrap(s.over())
        s.edit(s.active) { [$0[1], $0[0]] }
        XCTAssertEqual(LivePairRepair.plan(band: 0, of: try XCTUnwrap(s.over()), held: LivePairRepair.Basis(old)),
                       .composite)
    }

    // MARK: - RENDER §3.8's trap, and the walk

    /// **Two repairs of equal-sized windows in two places are each their own** — the mask cache and the GPU upload
    /// cache are keyed on a buffer's size and must carry the window (RENDER §3.8): collided, the second repair would
    /// be handed the first window's coverage of the graded layer's ink, or its textures of the layers no edit reached.
    /// On the owner's shape, so a mask stack (layer 1's ink) and unchanged leaves above the edit are both in the
    /// window: the first window crosses layer 1's ink, the second crosses layer 3's and none of layer 1's, over the
    /// drawing's ink in both.
    func testTwoRepairsOfEqualWindowsInTwoPlacesAreEachTheirOwn() throws {
        try forEachBackend { backend in
            let owner = try ownersShape()
            let s = owner.scene
            let left = VectorElement.stroke(stroke(from: CGPoint(x: 40, y: 95), to: CGPoint(x: 120, y: 105)))
            let right = VectorElement.stroke(stroke(from: CGPoint(x: 300, y: 215), to: CGPoint(x: 380, y: 225)))
            // The drawing stays under the second window too, so a coverage from the first would grade pixels there.
            let post = VectorElement.stroke(stroke(from: CGPoint(x: 340, y: 150), to: CGPoint(x: 345, y: 300), width: 30))
            s.edit(0) { $0 + [post, left, right] }
            var recipe = try XCTUnwrap(owner.recipe())
            XCTAssertFalse(recipe.maskStacks.isEmpty, "PREMISE: the graded layer's ink is a mask stack")
            var pictures = try XCTUnwrap(recipe.compositeBands())
            var cores: [CGRect] = []
            for gone in [left.id, right.id] {
                // No layer holds its picture, so each unchanged layer is walked into each window — uploaded and
                // masked under the window's key, where a size-only key would hand the second window the first's.
                VectorRenderCache.removeAll()
                s.edit(0) { $0.filter { $0.id != gone } }
                let next = try XCTUnwrap(owner.recipe())
                if case .repair(let core, _) = LivePairRepair.plan(band: 0, of: next, held: LivePairRepair.Basis(recipe)) {
                    cores.append(core)
                }
                let repaired = try XCTUnwrap(next.compositeBands(repairing: held(recipe, pictures)))
                let whole = try XCTUnwrap(next.compositeBands())
                // Walked into its window, a cel is within two channel steps of its whole picture's band
                // (`BakeStripWalkLogicTests`); a band served from another window's entry is another place's pixels.
                let delta = maxDelta(try bytes(repaired[0]), try bytes(whole[0]))
                XCTAssertLessThanOrEqual(delta, 2, "\(backend): repair \(cores.count) is the whole picture's, walked")
                recipe = next
                pictures = repaired
            }
            XCTAssertEqual(cores.count, 2, "PREMISE: both repaired")
            XCTAssertEqual(cores.first?.size, cores.last?.size, "PREMISE: equal windows")
            XCTAssertNotEqual(cores.first?.origin, cores.last?.origin, "PREMISE: in two places")
        }
    }

    /// **A window is never served the whole flatten of a cel at the window's size** — `PixelOps.RasterizeKey.window`.
    /// A repair walks an unchanged raster cel into its window; the same cel flattened whole into a buffer of that size
    /// (a thumbnail, a timeline tile) is memoized, and a key holding only the size would hand the window that
    /// squeezed picture instead of its band.
    func testAWindowIsNeverServedTheWholeFlattenOfItsSize() throws {
        let cel = Cel(id: UUID(), startFrame: 0, frameCount: 1, raster: .empty(size: canvas))
        cel.raster.beginStroke()
        for x in stride(from: CGFloat(30), to: canvas.width - 20, by: 40) {
            cel.raster.stampCircle(at: CGPoint(x: x, y: 40 + x / 2), radius: 14, color: .red, alpha: 1, hardness: 1)
        }
        cel.raster.endStroke()
        let frozen = PixelOps.FrozenCel(cel: cel, derived: nil, quality: .full)
        let rows = CGSize(width: canvas.width, height: 80), top: CGFloat = 160
        let whole = try XCTUnwrap(PixelOps.rasterize(frozen, canvasSize: canvas, quality: .full)?.cgImage)
        XCTAssertNotNil(PixelOps.rasterize(frozen, canvasSize: rows, quality: .full), "PREMISE: a flatten the band's size")
        let band = PixelOps.rasterize(frozen, canvasSize: rows, quality: .full,
                                      window: StripWindow(frameSize: canvas, origin: CGPoint(x: 0, y: top)))
        let expected = try bytes(whole.cropping(to: CGRect(origin: CGPoint(x: 0, y: top), size: rows)))
        let mine = try bytes(band?.cgImage)
        XCTAssertLessThanOrEqual(maxDelta(mine, expected), 2, "the window is the cel's rows \(Int(top))–\(Int(top + rows.height))")
        XCTAssertNotEqual(expected, try bytes(PixelOps.rasterize(frozen, canvasSize: rows, quality: .full)?.cgImage),
                          "PREMISE: the band and the squeezed whole differ")
    }

    /// **The cel a repair changed is walked over its window, not made a whole picture** — a whole picture of it is
    /// the cost the repair exists to avoid (`StripedCompositor.keepsWholePictures`, read by `rasterizeUncached`).
    func testTheChangedCelIsWalkedOverItsWindowNotMadeWhole() throws {
        Compositor.backend = .coreGraphics
        let s = scene(effect: .hsvShift(Effect.HSVShift(hueDegrees: 40)))
        let old = try XCTUnwrap(s.over())
        let pictures = try XCTUnwrap(old.compositeBands())
        s.edit(s.active) { Array($0.dropLast()) }
        let new = try XCTUnwrap(s.over())
        if case .ready = s.canvas(s.active).cachedRender(quality: .full) {
            XCTFail("PREMISE: the edit left no picture of the new list")
        }
        _ = try XCTUnwrap(new.compositeBands(repairing: held(old, pictures)))
        if case .ready = s.canvas(s.active).cachedRender(quality: .full) {
            XCTFail("the repair made a whole picture of the changed cel")
        }
        // PREMISE that it could: a whole composite makes one.
        _ = try XCTUnwrap(new.compositeBands())
        guard case .ready = s.canvas(s.active).cachedRender(quality: .full) else {
            return XCTFail("PREMISE: a whole composite makes the cel's picture")
        }
    }
}
