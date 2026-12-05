import XCTest
import UIKit
import CoreGraphics

/// Pure-logic tests for the `ContentProvider` seam — VECTOR_INTERPOLATION.md item 18, KEYFRAMES.md §8.
///
/// The defect being closed: `PixelOps.rasterize(cel:canvasSize:)` reads a cel's *stored* tiers, so
/// every consumer that goes through it — thumbnails, the ordinary onion skin, the composite that an
/// export will one day walk — saw an interpolated in-between as empty, while the live canvas showed
/// it through a separate view-layer overlay.
///
/// What is being pinned, in descending order of how expensive it is to discover later:
///
/// 1. **The memo key carries the derivation.** `PixelOps` memoizes a flatten per cel version, and
///    the instant one `Cel` can produce two pictures that key stops being an identity. KEYFRAMES §4.5
///    calls this out by name and says the failure is invisible in the obvious place: the caches above
///    it (`SandwichKey`) compare the whole node tree, so the composite rebuilds dutifully **from the
///    stale flatten underneath**. `testMovingTIsNotServedFromTheFlattenMemo` and
///    `testLayerContentVersionTellsTwoDerivationsApart` are the two halves of that pin, and
///    `testAnUnchangedDerivedCelIsStillServedFromTheMemo` is what stops either passing for the wrong
///    reason (a key that is unique per call would satisfy them both and cache nothing).
/// 2. **The seam is opt-in.** A caller that passes no provider gets byte-for-byte what it got before
///    the seam existed. That is what makes threading it through one call site at a time safe.
/// 3. **It is passed in, never reached for.** The provider is a value handed to the renderer, so a
///    test can build one with no document at all — which is also the argument against a
///    back-reference from `Cel` to `CanvasManager` that item 18 rules out.
final class CelContentProviderLogicTests: XCTestCase {

    // MARK: - Fixtures

    private static let brush = TestBrushes.hardRound
    private var size: CGSize { CanvasFixture.canvasSize }

    private func stroke(_ points: [CGPoint]) -> VectorStroke {
        VectorStroke(id: UUID(), brush: Self.brush,
                     color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                     size: 6, opacity: 1,
                     samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                            channels: .pressureOnly))
    }

    /// A manager with one raster layer and one vector layer (index 1) split into three cels: a bar
    /// drawn at the left in the first, the same bar 24pt to the right in the last, and **nothing at
    /// all** in the middle one. That middle cel is the whole subject of this file — everything it
    /// displays it derives.
    private func fixture() -> (manager: CanvasManager, cels: [Cel], layerID: UUID) {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.addVectorLayer()
        let cels = (0..<3).map { i in
            Cel(id: UUID(), startFrame: i * 4, frameCount: 4, raster: .empty(size: size),
                vector: .empty(size: size))
        }
        manager.layers[1].cels = cels
        cels[0].vector?.addStroke(stroke([CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 20),
                                          CGPoint(x: 30, y: 40)]))
        cels[2].vector?.addStroke(stroke([CGPoint(x: 34, y: 20), CGPoint(x: 54, y: 20),
                                          CGPoint(x: 54, y: 40)]))
        return (manager, cels, manager.layers[1].id)
    }

    /// `fixture()` with a `.generate` recipe attached to the middle cel, at `t`.
    private func interpolated(t: CGFloat = 0.5) throws
    -> (manager: CanvasManager, cels: [Cel], layerID: UUID) {
        let (manager, cels, layerID) = fixture()
        manager.enterInterpolateMode()
        for cel in [cels[0], cels[2]] {
            manager.toggleInterpolationReference(celID: cel.id, inLayer: layerID)
        }
        XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1),
                     "Setup: Generate must attach a recipe")
        manager.layers[1].cels[1].interpolation?.t = t
        manager.exitInterpolateMode()
        // Generate builds its span off the main thread (TODO 40 step 3); the tests here are about the
        // in-between, not the stand-in shown until it lands.
        XCTAssertTrue(manager.settleInbetweens(), "Setup: the span landed")
        // **A fixture that has stopped working is a failure, not a skip.** This was an
        // `XCTSkipIf`, so Generate quietly ceasing to attach a recipe would have reported as eleven
        // skips across the eleven tests sharing this fixture — which read as green.
        XCTAssertNotNil(manager.layers[1].cels[1].interpolation,
                        "Setup: the middle cel must carry the recipe every test here is about")
        return (manager, cels, layerID)
    }

    private func bytes(of image: UIImage) -> Data {
        Data(image.pngData() ?? Data())
    }

    private func isBlank(_ image: UIImage) -> Bool {
        PixelOps.opaqueContentBounds(image) == nil
    }

    /// Clears the shared flatten memo so one test cannot be served another's entry — the cel ids are
    /// fresh per fixture, but the tests below are *about* that cache and must start cold.
    override func setUp() {
        super.setUp()
        PixelOps.clearRasterizeCache()
    }

    // MARK: - The hole item 18 filed

    /// The defect, stated as a test: without a provider the flatten of a `.generate` in-between is
    /// empty, because there is nothing stored on the cel to flatten.
    ///
    /// This asserts today's behaviour deliberately, and it is the guarantee that makes the seam safe
    /// to adopt one call site at a time: a caller that has not been given a provider yet behaves
    /// exactly as it did before this existed.
    func testWithoutAProviderADerivedCelStillFlattensToNothing() throws {
        let (manager, cels, _) = try interpolated()
        let flat = (try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[1].cels[1], canvasSize: size)))
        XCTAssertTrue(isBlank(flat),
                      "Opt-in: no provider means the pre-seam answer, which for an in-between is blank")
        XCTAssertFalse(isBlank((try XCTUnwrap(PixelOps.rasterize(cel: cels[0], canvasSize: size)))),
                       "Control: the keyframe beside it stores its ink and always flattened fine")
    }

    /// The fix. The same cel, the same call, with the document's provider handed in.
    func testACelCarryingARecipeFlattensToRealContentThroughTheProvider() throws {
        let (manager, _, _) = try interpolated()
        let cel = manager.layers[1].cels[1]
        let derived = try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: cel.startFrame),
                                    "A cel with a recipe must derive something")
        let flat = (try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: size, derived: derived)))
        XCTAssertFalse(isBlank(flat), "An in-between must flatten to the frame it displays")
    }

    /// The provider is a value, and its answer for an ordinary cel is nil — which is what keeps this
    /// free in a document that uses neither animation system.
    func testAnOrdinaryCelDerivesNothing() {
        let (manager, cels, _) = fixture()
        XCTAssertNil(manager.derivedCelContent(for: cels[0], atFrame: 0))
        XCTAssertNil(manager.celContentProvider(atFrame: 0).content(for: cels[2]))
        XCTAssertNil(CelContentProvider.none.content(for: manager.layers[1].cels[1]),
                     "A provider with no document derives nothing, whatever the cel carries")
    }

    /// A provider carries its frame and rebinds without being rebuilt — the shape KEYFRAMES stage 5
    /// needs, and the reason the frame is a parameter now rather than later.
    func testAProviderRebindsToAnotherFrame() {
        let (manager, _, _) = fixture()
        let provider = manager.celContentProvider(atFrame: 3)
        XCTAssertEqual(provider.frame, 3)
        XCTAssertEqual(provider.at(9).frame, 9)
    }

    // MARK: - The memo (KEYFRAMES §4.5, "pin this on day one")

    /// **The pin.** Moving `t` changes nothing about the cel's stored tiers — same `raster` object,
    /// same `vector` object, same versions, same size, same quality — so a `RasterizeKey` that does
    /// not carry the derivation is *identical* across these two calls and the second is served the
    /// first's pixels.
    ///
    /// Verified by mutation: deleting `derived` from `PixelOps.RasterizeKey` makes this fail and
    /// leaves the rest of the fast tier green.
    func testMovingTIsNotServedFromTheFlattenMemo() throws {
        let (manager, _, _) = try interpolated(t: 0.1)
        let cel = manager.layers[1].cels[1]
        let early = (try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: size,
                                       derived: manager.derivedCelContent(for: cel, atFrame: 4))))

        manager.layers[1].cels[1].interpolation?.t = 0.9
        let late = (try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[1].cels[1], canvasSize: size,
                                      derived: manager.derivedCelContent(for: manager.layers[1].cels[1],
                                                                         atFrame: 4))))

        XCTAssertNotEqual(bytes(of: early), bytes(of: late),
                          "The memo must not serve t = 0.1's pixels for t = 0.9")
    }

    /// The other half of the same key, and the half KEYFRAMES §4.5 says is invisible: the composite
    /// keys on `LayerContentVersion`, not on `RasterizeKey`, so a derivation missing from *it* leaves
    /// the sandwich holding a stale leaf while every version number in sight looks right.
    func testLayerContentVersionTellsTwoDerivationsApart() throws {
        let (manager, _, _) = try interpolated(t: 0.1)
        let cel = manager.layers[1].cels[1]
        let early = LayerContentVersion(cel: cel,
                                        derived: manager.derivedCelContent(for: cel, atFrame: 4)?.identity)

        manager.layers[1].cels[1].interpolation?.t = 0.9
        let after = manager.layers[1].cels[1]
        let late = LayerContentVersion(cel: after,
                                       derived: manager.derivedCelContent(for: after, atFrame: 4)?.identity)

        XCTAssertNotEqual(early, late, "Two `t`s are two pictures and must be two versions")
        XCTAssertEqual(LayerContentVersion(cel: cel), LayerContentVersion(cel: cel),
                       "A cel with no derivation keys exactly as it did before the seam")
    }

    /// **The companion that stops the two above passing for the wrong reason.** A key made unique per
    /// call — an object identity, a counter, a fresh UUID in the identity — would satisfy both while
    /// turning the memo off entirely, which is a 175 ms regression per cel that no test would name.
    func testAnUnchangedDerivedCelIsStillServedFromTheMemo() throws {
        let (manager, _, _) = try interpolated()
        let cel = manager.layers[1].cels[1]
        let first = (try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: size,
                                       derived: manager.derivedCelContent(for: cel, atFrame: 4))))
        let second = (try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: size,
                                        derived: manager.derivedCelContent(for: cel, atFrame: 4))))
        XCTAssertTrue(first === second,
                      "Nothing changed, so the second call must be the memo and not a re-evaluation")
    }

    /// Editing a keyframe is the other way an in-between's pixels move, and the one the recipe's
    /// whole "derived, never stored" design exists for. It reaches the key through the reference
    /// cels' `version`s.
    func testEditingAKeyframeInvalidatesTheInBetweensFlatten() throws {
        // At 0.3, where ink only key A has is still fading out (R2: 0.2–0.45), so it is on the frame.
        let (manager, cels, _) = try interpolated(t: 0.3)
        let cel = manager.layers[1].cels[1]
        let before = (try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: size,
                                        derived: manager.derivedCelContent(for: cel, atFrame: 4))))
        cels[0].vector?.addStroke(stroke([CGPoint(x: 8, y: 52), CGPoint(x: 50, y: 52)]))
        // The edit asks for a new span; the flatten that matters is the one after it lands.
        _ = manager.derivedCelContent(for: cel, atFrame: 4)
        XCTAssertTrue(manager.settleInbetweens())
        let after = (try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: size,
                                       derived: manager.derivedCelContent(for: cel, atFrame: 4))))
        XCTAssertNotEqual(bytes(of: before), bytes(of: after),
                          "A stroke added to keyframe A must reach the in-between's flatten")
    }

    // MARK: - The consumers item 18 names

    /// Thumbnails. The gate in `celThumbnailImage` matters as much as the flatten: a `.generate`
    /// in-between has neither `bakedImage` nor `vector` content, so it used to take the raster
    /// branch and render a blank tile for a frame the canvas was showing ink on.
    func testATimelineThumbnailOfAnInBetweenIsNotBlank() throws {
        let (manager, _, _) = try interpolated()
        let cel = manager.layers[1].cels[1]
        let without = (try XCTUnwrap(CanvasManager.celThumbnailImage(for: cel, canvasSize: size)))
        let with = (try XCTUnwrap(CanvasManager.celThumbnailImage(
            for: cel, canvasSize: size, derived: manager.derivedCelContent(for: cel, atFrame: 4))))
        XCTAssertTrue(isBlank(without), "Pre-seam behaviour, kept for a caller that passes nothing")
        XCTAssertFalse(isBlank(with), "The timeline tile must show the frame the artist sees")
    }

    /// …and through the manager's own regeneration path, which is what the timeline actually calls.
    func testRegeneratingAnInBetweensThumbnailProducesContent() throws {
        let (manager, _, _) = try interpolated()
        manager.regenerateThumbnail(layerIndex: 1, celIndex: 1)
        let thumbnail = try XCTUnwrap(manager.layers[1].cels[1].thumbnail)
        XCTAssertFalse(isBlank(thumbnail))
    }

    /// Observe the intermediate returned to the actual thumbnail flatten. The finished tile
    /// alone would be 120 pixels wide even if the provider first allocated a canvas-sized picture.
    func testTimelineTilesRenderDerivedInkAtTheBoundedResolution() throws {
        // This odd canvas both rounds the fitted height and exercises a width quotient that
        // multiplies back to slightly over 480 before guarding the UIKit allocation.
        let size = CGSize(width: 959, height: 479)
        let manager = CanvasFixture.manager()
        manager.canvasSize = size
        manager.addVectorLayer()
        let layerID = manager.layers[1].id
        let cels = (0..<4).map { index in
            Cel(id: UUID(), startFrame: index * 4, frameCount: 4,
                raster: .empty(size: size), vector: .empty(size: size))
        }
        manager.layers[1].cels = cels
        var bar = stroke([CGPoint(x: 310, y: 240), CGPoint(x: 740, y: 240)])
        bar.size = 88
        cels[0].vector?.addStroke(bar)
        cels[2].vector?.addStroke(bar)
        manager.layers[1].cels[0].transformTracks[TransformChannelID.cel.id] = TransformTrack(
            box: CGRect(x: 0, y: 0, width: 100, height: 100),
            curves: [.x: AnimationCurve(keys: [.init(frame: 0, value: 140)])])

        let rest = Lattice(covering: [.zero, CGPoint(x: size.width, y: size.height)],
                           targetCellSize: 160, padding: 1)
        var eraser = stroke([CGPoint(x: 480, y: 240), CGPoint(x: 550, y: 240)])
        eraser.size = 140
        eraser.composite = .erase
        manager.layers[1].cels[1].interpolation = InterpolationRecipe(
            references: [InterpolationReference(cels: [CelRef(layerID: layerID, celID: cels[0].id)]),
                         InterpolationReference(cels: [CelRef(layerID: layerID, celID: cels[2].id)])],
            t: 0.5, mode: .generate,
            groups: [MotionGroupBinding(groupID: UUID(), lattices: [rest, rest])],
            localEdits: [LocalEdit(stroke: eraser)])

        // A missing asset still produces a real video derivation and a placeholder in its own rect.
        let asset = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        cels[3].vector?.elements = [.video(VectorVideoElement(
            assetURL: asset, assetFileName: asset.lastPathComponent,
            naturalSize: CGSize(width: 220, height: 160), sourceStart: .zero,
            sourceEnd: SourceTime(value: 1, timescale: 1),
            transform: LayerTransform(position: CGPoint(x: 620, y: 240), scale: 1, rotation: 0)))]

        func alpha(_ image: CGImage, x: Int) throws -> UInt8 {
            let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: image.height / 2,
                                                              width: 1, height: 1)))
            return try XCTUnwrap(CanvasFixture.rgbaBytes(pixel)?.last)
        }

        // The in-between's span lands off the main thread; the tiles below are of the frame, not the stand-in.
        _ = manager.derivedCelContent(for: manager.layers[1].cels[1], atFrame: 4)
        XCTAssertTrue(manager.settleInbetweens())

        // The probe positions are in tile pixels, in the centre of wide painted and clear areas.
        let fixtures = [(0, "pose", 100, 42), (1, "interpolation", 87, 64), (3, "video", 76, 110)]
        for (index, name, inkX, clearX) in fixtures {
            let cel = manager.layers[1].cels[index]
            let derived = try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: cel.startFrame))
            let native = try XCTUnwrap(derived.render(.full)?.cgImage)
            XCTAssertEqual(native.width, 959, name)
            XCTAssertEqual(native.height, 479, name)
            let flattenSize = CGSize(width: 480, height: 240)
            let nativeFlatten = try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: flattenSize,
                                                                derived: derived))
            let nativeTile = try XCTUnwrap(ThumbnailRenderer.render(
                nativeFlatten, canvasSize: size, thumbnailSize: CanvasManager.celThumbnailSize).cgImage)

            var intermediate: CGImage?
            let observed = DerivedCelContent(identity: derived.identity) { quality, resolution in
                let result = derived.render(quality, resolution: resolution)
                intermediate = result?.cgImage
                return result
            }
            let tile = try XCTUnwrap(CanvasManager.celThumbnailImage(
                for: cel, canvasSize: size, derived: observed)?.cgImage)
            let raster = try XCTUnwrap(intermediate, name)
            XCTAssertEqual(raster.width, 480, name)
            XCTAssertEqual(raster.height, 240, name)
            // The existing tile sampler rounds this odd canvas up to 121×60.
            XCTAssertEqual(tile.width, nativeTile.width, name)
            XCTAssertEqual(tile.height, nativeTile.height, name)
            XCTAssertLessThanOrEqual(tile.width, 121, name)
            XCTAssertEqual(tile.height, 60, name)
            let legacy = try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: flattenSize,
                                                         derived: derived))
            XCTAssertTrue(legacy === nativeFlatten, "\(name) must preserve the existing native-source memo")
            for picture in [nativeTile, tile] {
                XCTAssertGreaterThan(try alpha(picture, x: inkX), 100, "\(name) must cover its landmark")
                XCTAssertLessThan(try alpha(picture, x: clearX), 10, "\(name) must leave its landmark clear")
            }
        }
    }

    /// The composite — the path an export walks. `makeRenderRequest` is already frame-parametric, so
    /// this is the whole of what was the model-side gap blocking TODO (29).
    @MainActor
    func testTheCompositeSourcesIncludeADerivedInBetween() throws {
        let (manager, _, _) = try interpolated()
        // Frame 5 sits inside the middle cel (frames 4...7).
        let request = try XCTUnwrap(manager.makeRenderRequest(atFrame: 5, includeBackground: false))
        let source = try XCTUnwrap(request.sources[1], "The vector layer must contribute a source")
        XCTAssertFalse(isBlank(UIImage(cgImage: source.image)),
                       "An export written today must not silently omit every in-between")
    }

    /// The ordinary onion skin. This one had a second gate in front of it: `Cel.isCertainlyBlank`
    /// answers about *stored* tiers and reports a `.generate` in-between as blank, so consulting it
    /// first skipped exactly the cels the seam exists to draw.
    func testTheOrdinaryOnionSkinDrawsADerivedInBetween() throws {
        let (manager, _, _) = try interpolated()
        manager.currentLayerIndex = 1
        // Playhead on the last keyframe, one skin behind — which is the in-between.
        manager.currentFrame = 8
        manager.onionSkin.previousCount = 1
        manager.onionSkin.nextCount = 0
        XCTAssertTrue(manager.layers[1].cels[1].isCertainlyBlank,
                      "Setup: the model still reports the in-between as storing nothing, correctly")

        let frames = (try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager)))
        XCTAssertFalse(frames.isEmpty, "The skin behind frame 8 is the in-between and must be drawn")
        XCTAssertFalse(frames.contains { isBlank($0.image) },
                       "A skin that renders to nothing is the bug this closes")
    }

    // MARK: - Baking

    /// Rasterizing a vector layer holding an in-between used to flatten it blank and then clear the
    /// geometry — the same shape `rasterizeLayer`'s own note calls "silent artwork loss", reached by
    /// a different door. It must bake the frame and let go of the recipe in one step.
    func testRasterizingALayerBakesItsInBetweenRatherThanBlankingIt() throws {
        let (manager, _, _) = try interpolated()
        manager.rasterizeLayer(layerIndex: 1)

        XCTAssertEqual(manager.layers[1].kind, .raster)
        XCTAssertNil(manager.layers[1].cels[1].interpolation,
                     "The recipe goes with the geometry, or it derives a second time over the bake")
        XCTAssertFalse(isBlank((try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[1].cels[1], canvasSize: size)))),
                       "The in-between's pixels have to survive the bake")
        XCTAssertFalse(isBlank((try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[1].cels[0], canvasSize: size)))),
                       "…and so does the keyframe it derived from, which is baked in the same loop")
    }

    // MARK: - The identity's field list (VECTOR_INTERPOLATION fact 11)

    /// **Every input the evaluation reads has to move the identity, and this is the sweep that says
    /// so.** It is the pin that replaced a hand-maintained field list.
    ///
    /// `CanvasView.InterpolationPreviewKey` used to enumerate these dependencies itself, from another
    /// file, and settled fact 11 records the result: *"It has bitten three times."* As of 2026-08-29
    /// that key **is** `DerivedCelContent.identity` plus the render quality, so there is no second
    /// list left to drift — but that only moves the risk here, to `InterpolatedCelIdentity`, which is
    /// now the one list in the app that has to be complete. Three of the cases below (`mode`,
    /// `spacing`, `groups`) are exactly the fields the preview key was missing when fact 11 was
    /// written; it survived only because today's UI happens to move a reference cel's `version`
    /// whenever it moves one of them, which is a property of the UI and not a promise.
    ///
    /// One mutation per case, each from its own fixture, so a case that passes for another's reason
    /// is not possible. Verified by mutation: deleting any single field from `InterpolatedCelIdentity`
    /// fails exactly the case that names it and leaves the rest of the fast tier green.
    func testEveryEvaluationInputMovesTheDerivationIdentity() throws {
        func identity(_ manager: CanvasManager) throws -> AnyHashable {
            let cel = manager.layers[1].cels[1]
            return try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: 4)?.identity)
        }

        /// Applies `mutate` to a fresh fixture and asserts the identity moved. `preparing` runs
        /// **before** the baseline is taken, for a case whose subject does not exist in the plain
        /// fixture — a binding's own fields cannot be varied until there is a binding.
        func assertMoves(_ what: String,
                         preparing prepare: (CanvasManager) throws -> Void = { _ in },
                         _ mutate: (CanvasManager) throws -> Void) throws {
            let (manager, _, _) = try interpolated()
            try prepare(manager)
            let before = try identity(manager)
            try mutate(manager)
            XCTAssertNotEqual(before, try identity(manager),
                              "\(what) is an evaluation input and must move the identity")
        }

        // Generate's inputs (TODO 40 step 3): the frame's easing, either key's content, drawing at the
        // in-between. Groups and guides are not among them — the new engine reads neither.
        try assertMoves("the spacing curve") {
            $0.layers[1].cels[1].interpolation?.spacing = SpacingCurve(kind: .easeInOut)
        }
        try assertMoves("key A's content") { manager in
            manager.layers[1].cels[0].vector?.addStroke(self.stroke([CGPoint(x: 4, y: 60), CGPoint(x: 30, y: 60)]))
        }
        try assertMoves("key C's content") { manager in
            manager.layers[1].cels[2].vector?.addStroke(self.stroke([CGPoint(x: 4, y: 60), CGPoint(x: 30, y: 60)]))
        }
        try assertMoves("a local edit") { manager in
            manager.layers[1].cels[1].interpolation?.localEdits.append(
                LocalEdit(stroke: self.stroke([CGPoint(x: 4, y: 4), CGPoint(x: 20, y: 20)])))
        }

        // Reproject's inputs, from a Reproject: its groups' lattices, a guide, solo/mute, the mode,
        // and the cel's own display list, which no reference version covers.
        func reprojected() throws -> CanvasManager {
            let (manager, cels, layerID) = fixture()
            cels[1].vector?.addStroke(stroke([CGPoint(x: 12, y: 30), CGPoint(x: 40, y: 34)]))
            manager.enterInterpolateMode()
            for cel in [cels[0], cels[2]] { manager.toggleInterpolationReference(celID: cel.id, inLayer: layerID) }
            XCTAssertNil(manager.interpolate(mode: .reproject, layerIndex: 1, celIndex: 1))
            XCTAssertFalse(try XCTUnwrap(manager.layers[1].cels[1].interpolation).groups.isEmpty,
                           "Setup: Reproject registers its subject")
            return manager
        }
        func assertReprojectMoves(_ what: String, _ mutate: (CanvasManager) throws -> Void) throws {
            let manager = try reprojected()
            let before = try identity(manager)
            try mutate(manager)
            XCTAssertNotEqual(before, try identity(manager), "\(what) is an evaluation input and must move the identity")
        }
        try assertReprojectMoves("the interpolation mode") { $0.layers[1].cels[1].interpolation?.mode = .generate }
        try assertReprojectMoves("a motion-group binding") { manager in
            let lattices = manager.layers[1].cels[1].interpolation!.groups[0].lattices
            manager.layers[1].cels[1].interpolation?.groups.append(MotionGroupBinding(groupID: UUID(), lattices: lattices))
        }
        try assertReprojectMoves("a binding's own spacing override") {
            $0.layers[1].cels[1].interpolation?.groups[0].spacing = SpacingCurve(kind: .easeIn)
        }
        try assertReprojectMoves("a guide") { manager in
            manager.currentLayerIndex = 1
            manager.currentFrame = 4
            XCTAssertNil(manager.recordGuideStroke(samples: [
                TimedSample(point: CGPoint(x: 10, y: 50), pressure: 1, time: 0),
                TimedSample(point: CGPoint(x: 30, y: 30), pressure: 1, time: 0.02),
                TimedSample(point: CGPoint(x: 50, y: 50), pressure: 1, time: 0.04)]))
        }
        try assertReprojectMoves("a muted motion group") { manager in
            manager.hiddenMotionGroups.insert(manager.layers[1].cels[1].interpolation!.groups[0].groupID)
        }
        try assertReprojectMoves("the subject's own strokes") { manager in
            manager.layers[1].cels[1].vector?.addStroke(self.stroke([CGPoint(x: 12, y: 48), CGPoint(x: 44, y: 48)]))
        }

        // The canvas is the space the whole evaluation happens in, and the render takes its size from
        // the document rather than from the caller (`DerivedCelContent.render`).
        try assertMoves("the canvas size") { $0.canvasSize = CGSize(width: 96, height: 64) }
    }

    /// The other half of the sweep: an identity that moved for *everything* would satisfy it while
    /// caching nothing. `testAnUnchangedDerivedCelIsStillServedFromTheMemo` makes that claim about the
    /// flatten memo; this makes it about the identity itself, which is what three separate caches now
    /// key on.
    func testAnUntouchedRecipeKeepsItsIdentity() throws {
        let (manager, _, _) = try interpolated()
        let cel = manager.layers[1].cels[1]
        let first = try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: 4)?.identity)
        let second = try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: 4)?.identity)
        XCTAssertEqual(first, second, "Nothing moved, so nothing may invalidate")
        // And the frame is deliberately *not* in it: an interpolation's `t` is a property of the cel,
        // so the onion skin and the composite asking for one cel at two frames must not mint two
        // entries for the same pixels. `CelContentProvider`'s own note rules this, and a pose key —
        // which does read the frame — will include it.
        let elsewhere = try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: 6)?.identity)
        XCTAssertEqual(first, elsewhere,
                       "Interpolation does not read the frame, so its identity must not carry one")
    }
}
