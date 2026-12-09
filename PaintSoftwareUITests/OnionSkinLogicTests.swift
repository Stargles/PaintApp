import XCTest
import UIKit
import CoreGraphics
import Combine

/// Pure-logic tests for the onion-skin feature: the source, the linked-opacity ramp, the slot
/// planner's index arithmetic, and the composite's memory ceiling.
///
/// `testVectorCelWithStrokeProducesNonBlankOnionSkin` pins a fixed bug: onion skin used to read
/// `cel.raster` directly, which is empty for a `.vector` cel, so a vector layer onion-skinned blank.
///
/// **Every source fixture here needs TWO cels, and that is the point rather than an incidental
/// detail.** These tests were originally written against a single cel spanning the whole scene — the
/// shape `addVectorLayer` actually mints — with the playhead at frame 1. In that document "the cel at
/// `currentFrame - 1`" and "the cel the playhead is in" are *the same object*, so a test asserting
/// the source returns "the previous cel" was comparing the current cel against itself and could not
/// have failed. It stayed green while pinning the defect it was named for: the onion skin drew the
/// artwork being drawn on as a 30% ghost of itself, and because that ghost was unmasked, a masked
/// layer leaked ink outside its mask everywhere except frame 0. A one-cel fixture cannot tell the
/// two apart; a two-cel fixture with *distinguishable* content can, which is why
/// `assertCelsAreDistinguishable` runs before anything is asserted about which one came back.
final class OnionSkinLogicTests: XCTestCase {

    func testOpacitySettingsPublishToTheirOwnStateWithoutPublishingTheEditor() {
        let manager = CanvasManager()
        var editorPublishes = 0
        var onionPublishes = 0
        let editorSubscription = manager.objectWillChange.sink { editorPublishes += 1 }
        let onionSubscription = manager.onionSkinState.objectWillChange.sink { onionPublishes += 1 }

        manager.onionSkin.setOpacity(0.8, slot: 1, on: .previous)

        XCTAssertEqual(manager.onionSkin.nearestOpacity(on: .previous), 0.8)
        XCTAssertEqual(onionPublishes, 1, "the onion canvas and panel receive the changed setting")
        XCTAssertEqual(editorPublishes, 0, "an opacity tick does not publish through the whole editor")
        withExtendedLifetime((editorSubscription, onionSubscription)) {}
    }

    private func fixedBrush(size: CGFloat = 10) -> Brush {
        Brush(name: "test", tip: .round, size: size)
    }

    private func opaqueRedStroke() -> VectorStroke {
        VectorStroke(brush: fixedBrush(), color: CodableColor(red: 1, green: 0, blue: 0, alpha: 1),
                     size: 10, opacity: 1,
                     samples: [VectorSample(x: 10, y: 10, pressure: 1), VectorSample(x: 40, y: 40, pressure: 1)])
    }

    /// Deliberately a different colour *and* a different path from `opaqueRedStroke`, so the two
    /// cels cannot rasterize to equal bytes and a test that returns the wrong one is caught.
    private func opaqueBlueStroke() -> VectorStroke {
        VectorStroke(brush: fixedBrush(), color: CodableColor(red: 0, green: 0, blue: 1, alpha: 1),
                     size: 10, opacity: 1,
                     samples: [VectorSample(x: 10, y: 40, pressure: 1), VectorSample(x: 40, y: 10, pressure: 1)])
    }

    /// True if any pixel in `image` has non-zero alpha.
    private func hasVisibleContent(_ image: UIImage) -> Bool {
        guard let cgImage = image.cgImage else { return false }
        let width = cgImage.width, height = cgImage.height
        guard width > 0, height > 0 else { return false }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: PixelOps.deviceRGBColorSpace,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        for i in stride(from: 3, to: pixels.count, by: 4) where pixels[i] != 0 { return true }
        return false
    }

    /// A vector layer with two adjacent cels — 0..5 carrying the red stroke, 6..11 the blue one.
    /// This is the document `addVectorLayer` does *not* make, which is exactly why it is needed:
    /// the shipped shape is one cel over the whole scene.
    private func twoCelManager() -> CanvasManager {
        let manager = CanvasFixture.manager(layerCount: 0)
        manager.addVectorLayer()
        manager.currentLayerIndex = 0
        let size = CanvasFixture.canvasSize

        var first = Cel(id: UUID(), startFrame: 0, frameCount: 6,
                        raster: .empty(size: size), vector: .empty(size: size))
        first.vector?.addStroke(opaqueRedStroke())
        var second = Cel(id: UUID(), startFrame: 6, frameCount: 6,
                         raster: .empty(size: size), vector: .empty(size: size))
        second.vector?.addStroke(opaqueBlueStroke())
        manager.layers[0].cels = [first, second]
        // The shipped default is Tinted, which recolours the ink — every "which cel came back"
        // assertion below compares raw rasterized bytes, so the fixture asks for the colours it is
        // about to compare against. Tinting is exercised by `testTintedColouringTintsEachSide`.
        manager.onionSkin.colouring = .originalColors
        return manager
    }

    /// The premise every "which cel came back" assertion below depends on. Without it a fixture
    /// whose two cels rasterize identically would pass those assertions while proving nothing —
    /// the failure mode that let the original one-cel version of this file stay green.
    private func assertCelsAreDistinguishable(_ manager: CanvasManager,
                                              file: StaticString = #filePath, line: UInt = #line) throws {
        let first = try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[0].cels[0], canvasSize: CanvasFixture.canvasSize))
        let second = try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[0].cels[1], canvasSize: CanvasFixture.canvasSize))
        XCTAssertTrue(hasVisibleContent(first), "fixture cel 0 must actually have ink", file: file, line: line)
        XCTAssertTrue(hasVisibleContent(second), "fixture cel 1 must actually have ink", file: file, line: line)
        XCTAssertNotEqual(first.pngData(), second.pngData(),
                          "the two cels must be distinguishable or nothing below can tell them apart",
                          file: file, line: line)
    }

    // MARK: - The source

    func testVectorCelWithStrokeProducesNonBlankOnionSkin() throws {
        let manager = twoCelManager()
        try assertCelsAreDistinguishable(manager)
        manager.currentFrame = 8          // inside cel 1, so cel 0 is a genuine previous cel

        let frames = try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager))

        XCTAssertEqual(frames.count, 1)
        XCTAssertTrue(hasVisibleContent(frames[0].image), "a vector cel with a stroke must not onion-skin blank")
    }

    func testDefaultSettingsReturnExactlyThePreviousCel() throws {
        let manager = twoCelManager()
        try assertCelsAreDistinguishable(manager)
        manager.currentFrame = 8

        // The shipped default is one skin either side; there is no cel after cel 1, so exactly one
        // comes back and it is the previous one.
        XCTAssertEqual(manager.onionSkin.previousCount, 1)
        XCTAssertEqual(manager.onionSkin.nextCount, 1)

        let previous = try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[0].cels[0], canvasSize: CanvasFixture.canvasSize))
        let current  = try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[0].cels[1], canvasSize: CanvasFixture.canvasSize))
        let frames = try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager))

        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].image.pngData(), previous.pngData(), "must return the PREVIOUS cel")
        XCTAssertNotEqual(frames[0].image.pngData(), current.pngData(),
                          "must not return the cel the playhead is sitting in")
        XCTAssertNil(frames[0].tint, "Original Colors was asked for")
        XCTAssertEqual(frames[0].opacity, CGFloat(manager.onionSkin.opacities(on: .previous)[0]), accuracy: 1e-9,
                       "the skin is composited at the opacity its own slider shows")
        XCTAssertEqual(frames[0].opacity, CGFloat(OnionSkinRampEnds.standard.nearest), accuracy: 1e-9,
                       "…which, on a fresh document, is the shipped nearest-skin opacity")
    }

    /// **Interpolate mode's two key drawings replace the neighbours only once both are picked** — the
    /// owner's Dec 9 report, headless: in interpolate mode with fewer than two picked, the canvas switched
    /// to the reference source and drew no ghost at all (`InterpolateModeOnionSkinUITests` drives it).
    func testInterpolateModeShowsTheNeighbouringDrawingsUntilTwoKeyDrawingsArePicked() throws {
        let manager = twoCelManager()
        manager.currentFrame = 8
        let layerID = manager.layers[0].id
        let cels = manager.layers[0].cels
        XCTAssertEqual(try XCTUnwrap(OnionSkinSettingsSource().ghosts(for: manager)).count, 1,
                       "PREMISE: the neighbours source has the previous drawing to show")

        // Picked while out of the mode cannot happen from the bar; set by hand, the mode still decides.
        manager.interpolationReferences = cels.map { CelRef(layerID: layerID, celID: $0.id) }
        XCTAssertFalse(manager.onionSkinShowsInterpolationReferences, "out of interpolate mode: the neighbours")

        manager.enterInterpolateMode()
        XCTAssertFalse(manager.onionSkinShowsInterpolationReferences,
                       "interpolate mode with nothing picked: the neighbours, not an empty skin")
        manager.toggleInterpolationReference(celID: cels[0].id, inLayer: layerID)
        XCTAssertFalse(manager.onionSkinShowsInterpolationReferences, "one key drawing picked: still the neighbours")
        manager.toggleInterpolationReference(celID: cels[1].id, inLayer: layerID)
        XCTAssertTrue(manager.onionSkinShowsInterpolationReferences, "two picked: the two key drawings")
        XCTAssertEqual(try XCTUnwrap(InterpolationReferenceOnionSkinSource().ghosts(for: manager)).count, 2,
                       "…which the reference source then draws")

        // A picked drawing deleted leaves one that resolves: the neighbours again.
        manager.layers[0].cels.removeLast()
        XCTAssertFalse(manager.onionSkinShowsInterpolationReferences,
                       "a picked drawing deleted: one left, so the neighbours")
        manager.exitInterpolateMode()
        XCTAssertFalse(manager.onionSkinShowsInterpolationReferences, "out of the mode: the neighbours")
    }

    /// The product owner's bug, headless: a masked layer showed translucent ink outside its mask on
    /// every frame of a block except the first. `addVectorLayer` mints ONE cel spanning the whole
    /// scene, so from frame 5 a `currentFrame - 1` lookup resolves to that very cel and the onion
    /// skin draws the live artwork as a ghost of itself. There is no other *drawing* here, so there
    /// is nothing to onion-skin — in either neighbourhood, with or without looping.
    func testThePlayheadInsideACelDoesNotOnionSkinThatCelOntoItself() throws {
        let manager = CanvasFixture.manager(layerCount: 0)
        manager.addVectorLayer()
        manager.currentLayerIndex = 0
        manager.layers[0].cels[0].vector?.addStroke(opaqueRedStroke())
        manager.onionSkin.previousCount = OnionSkinSettings.maxSkinsPerSide
        manager.onionSkin.nextCount = OnionSkinSettings.maxSkinsPerSide

        // Premise: one cel, it really does span the frame we are about to sit on, and it really
        // does carry ink — otherwise an empty result below would be trivially true.
        XCTAssertEqual(manager.layers[0].cels.count, 1)
        XCTAssertEqual(manager.activeCelIndex(inLayer: 0, atFrame: 5), 0)
        XCTAssertTrue(hasVisibleContent(try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[0].cels[0],
                                                           canvasSize: CanvasFixture.canvasSize))))

        for neighbourhood in OnionSkinSettings.Neighbourhood.allCases {
            for loops in [false, true] {
                manager.onionSkin.neighbourhood = neighbourhood
                manager.onionSkin.loops = loops
                for frame in 0...11 {
                    manager.currentFrame = frame
                    XCTAssertTrue(try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager)).isEmpty,
                                  "frame \(frame), \(neighbourhood.rawValue), loops=\(loops): the only cel is the one being drawn on")
                }
            }
        }
    }

    func testEmptyCelReturnsNothing() throws {
        // Frame 0 has no previous frame — the same "nothing to show" case today's guard hides for.
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.currentLayerIndex = 0
        manager.currentFrame = 0

        XCTAssertTrue(try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager)).isEmpty)
    }

    func testTintedColouringTintsEachSideAndOriginalColorsDoesNot() throws {
        let manager = twoCelManager()
        manager.currentFrame = 3          // inside cel 0, so cel 1 is the next drawing
        manager.onionSkin.colouring = .tinted

        let tinted = try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager))
        XCTAssertEqual(tinted.count, 1, "cel 0 is first, so only the next side has anything")
        XCTAssertEqual(tinted[0].tint, manager.onionSkin.nextTint.uiColor)

        manager.onionSkin.colouring = .originalColors
        XCTAssertNil((try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager))).first?.tint)
    }

    func testASlotAtZeroOpacityIsNotCompositedAtAll() throws {
        let manager = twoCelManager()
        manager.currentFrame = 8
        manager.onionSkin.linkedPrevious.nearest = 0
        manager.onionSkin.linkedNext.nearest = 0

        XCTAssertTrue(try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager)).isEmpty,
                      "a skin at zero opacity is a canvas-sized draw that produces nothing")
    }

    func testABlankCelIsSkippedRatherThanComposited() throws {
        let manager = twoCelManager()
        manager.layers[0].cels[0].vector = .empty(size: CanvasFixture.canvasSize)
        manager.currentFrame = 8

        XCTAssertTrue(manager.layers[0].cels[0].isCertainlyBlank)
        XCTAssertTrue(try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager)).isEmpty)
    }

    // MARK: - Linked opacity: a straight line between a side's two ends

    /// The line, stated as literals rather than recomputed from the formula — a test that re-derives
    /// the thing under test proves only that the compiler is deterministic. Falling, rising, flat,
    /// and the two degenerate counts.
    func testALinkedSideIsTheStraightLineBetweenItsTwoEnds() {
        let ends = OnionSkinRampEnds(nearest: 0.8, furthest: 0.2)
        XCTAssertEqual(ends.opacities(count: 0), [])
        assertVector(ends.opacities(count: 1), [0.8])
        assertVector(ends.opacities(count: 2), [0.8, 0.2])
        assertVector(ends.opacities(count: 3), [0.8, 0.5, 0.2])
        assertVector(ends.opacities(count: 5), [0.8, 0.65, 0.5, 0.35, 0.2])

        assertVector(OnionSkinRampEnds(nearest: 0.1, furthest: 0.9).opacities(count: 5), [0.1, 0.3, 0.5, 0.7, 0.9])
        assertVector(OnionSkinRampEnds(nearest: 0.4, furthest: 0.4).opacities(count: 4), [0.4, 0.4, 0.4, 0.4])
        assertVector(OnionSkinRampEnds(nearest: 1.7, furthest: -0.5).opacities(count: 3), [1, 0.5, 0],
                     "an end outside 0…1 is held to it before the line is drawn")
    }

    /// **The owner's words, driven on the model**: with the chain on, take a side's furthest slider and
    /// every slider between it and the nearest moves onto the line.
    func testDraggingTheFurthestEndMovesEverySliderBetweenAndTheEndLandsWhereItWasPut() {
        var settings = OnionSkinSettings()
        settings.previousCount = 5
        settings.nextCount = 5

        settings.setOpacity(0.9, slot: 5, on: .previous)

        assertVector(settings.opacities(on: .previous), [0.35, 0.4875, 0.625, 0.7625, 0.9])
        XCTAssertEqual(settings.opacities(on: .previous)[4], 0.9, accuracy: 1e-9,
                       "the dragged slider lands exactly where the finger put it — no share of a ramp caps it")
    }

    func testDraggingTheNearestEndMovesEverySliderBetweenToo() {
        var settings = OnionSkinSettings()
        settings.previousCount = 5
        settings.nextCount = 5

        settings.setOpacity(0.8, slot: 1, on: .previous)

        assertVector(settings.opacities(on: .previous), [0.8, 0.6175, 0.435, 0.2525, 0.07])
    }

    /// An end goes anywhere in 0…1 and the other end is not dragged along by it — dragging to zero
    /// zeroes that slider and nothing else, which is what the old single-level ramp could not do.
    func testAnEndGoesToZeroWithoutTakingTheOtherEndWithIt() {
        var settings = OnionSkinSettings()
        settings.previousCount = 3
        settings.setOpacity(0.6, slot: 3, on: .previous)

        settings.setOpacity(0, slot: 1, on: .previous)

        assertVector(settings.opacities(on: .previous), [0, 0.3, 0.6])
    }

    /// **The sliders between the ends are not the artist's to set while the chain is on**, and a touch
    /// on one changes nothing — including not the link, which is one switch for both sides.
    func testTheSlidersBetweenTheEndsAreNotFreeWhileLinkedAndATouchOnOneDoesNothing() {
        var settings = OnionSkinSettings()
        settings.previousCount = 5
        settings.nextCount = 2
        XCTAssertEqual((1...5).map { settings.isOpacityFree(slot: $0, on: .previous) },
                       [true, false, false, false, true], "five skins: only the two ends are free")
        XCTAssertEqual((1...2).map { settings.isOpacityFree(slot: $0, on: .next) }, [true, true],
                       "two skins are both ends")
        XCTAssertFalse(settings.isOpacityFree(slot: 3, on: .next), "a slot the side does not show is not free")
        settings.nextCount = 1
        XCTAssertTrue(settings.isOpacityFree(slot: 1, on: .next), "one skin is one slider, and it is free")

        let before = settings
        settings.setOpacity(0.9, slot: 3, on: .previous)
        XCTAssertEqual(settings, before, "an inner slider takes no write")

        settings.setOpacityLinked(false)
        XCTAssertEqual((1...5).map { settings.isOpacityFree(slot: $0, on: .previous) },
                       [true, true, true, true, true], "unlinked, every shown slot is free")
    }

    func testTheFurthestEndKeepsItsValueWhenTheCountChanges() {
        var settings = OnionSkinSettings()
        settings.previousCount = 5
        settings.setOpacity(0.9, slot: 5, on: .previous)

        settings.previousCount = 3
        assertVector(settings.opacities(on: .previous), [0.35, 0.625, 0.9], "the furthest slider moved, its opacity did not")
        settings.previousCount = 2
        assertVector(settings.opacities(on: .previous), [0.35, 0.9])
        settings.previousCount = 1
        assertVector(settings.opacities(on: .previous), [0.35], "one skin is the nearest alone")
        settings.previousCount = 5
        assertVector(settings.opacities(on: .previous), [0.35, 0.4875, 0.625, 0.7625, 0.9],
                     "…and raising the count again draws the ramp the artist had")
    }

    /// TODO (138) — the owner: *"the user should be able to take the rightmost slider for example and
    /// adjust it, and the opacity of the left slider does not change. Vice versa with the left."* The
    /// shipped default (one skin a side, linked) is exactly the state they were in. The sides have
    /// different counts in the last step so it cannot pass by the two vectors happening to match.
    func testTheTwoSidesAreIndependentBothWaysEvenWhileLinked() {
        var settings = OnionSkinSettings()
        XCTAssertTrue(settings.isOpacityLinked, "Setup: linked is the default, and is where the owner saw it")
        let nearest = OnionSkinRampEnds.standard.nearest

        settings.setOpacity(0.8, slot: 1, on: .next)
        assertVector(settings.opacities(on: .next), [0.8])
        assertVector(settings.opacities(on: .previous), [nearest], "dragging the right one moved the left")

        settings.setOpacity(0.1, slot: 1, on: .previous)
        assertVector(settings.opacities(on: .previous), [0.1])
        assertVector(settings.opacities(on: .next), [0.8], "dragging the left one moved the right")

        settings.previousCount = 3
        settings.nextCount = 2
        settings.setOpacity(0.5, slot: 3, on: .previous)
        assertVector(settings.opacities(on: .previous), [0.1, 0.3, 0.5], "linked: its own line, end to end")
        assertVector(settings.opacities(on: .next), [0.8, OnionSkinRampEnds.standard.furthest],
                     "…and the other side's line is where it was")
    }

    /// `nearestOpacity` is the one number a consumer that draws a single frame on a side reads, and it
    /// is the nearest slider's opacity whichever mode and however many skins the side shows.
    func testTheNearestOpacityIsTheNearestSlidersWhicheverModeTheSideIsIn() {
        var settings = OnionSkinSettings()
        settings.previousCount = 3
        settings.setOpacity(0.7, slot: 1, on: .previous)
        XCTAssertEqual(settings.nearestOpacity(on: .previous), 0.7, accuracy: 1e-9)
        XCTAssertEqual(settings.nearestOpacity(on: .previous), settings.opacities(on: .previous)[0], accuracy: 1e-9)

        settings.setOpacityLinked(false)
        settings.setOpacity(0.2, slot: 1, on: .previous)
        XCTAssertEqual(settings.nearestOpacity(on: .previous), 0.2, accuracy: 1e-9, "unlinked: the free slider's")

        settings.previousCount = 0
        XCTAssertEqual(settings.nearestOpacity(on: .previous), 0.2, accuracy: 1e-9, "…with no skins shown too")
    }

    /// Re-linking keeps **each side's own** end sliders where they stand — the nearest and the
    /// furthest the side is showing — and lets the ones between fall onto the line. It never takes one
    /// side's end from the other.
    func testRelinkingKeepsEachSidesOwnEndsAndDrawsTheLineBetweenThem() {
        var settings = OnionSkinSettings()
        settings.previousCount = 3
        settings.setOpacityLinked(false)
        settings.setOpacity(0.9, slot: 1, on: .previous)
        settings.setOpacity(0.1, slot: 2, on: .previous)
        settings.setOpacity(0.5, slot: 3, on: .previous)
        settings.setOpacity(0.2, slot: 1, on: .next)

        settings.setOpacityLinked(true)

        assertVector(settings.opacities(on: .previous), [0.9, 0.7, 0.5],
                     "the ends stayed at 0.9 and 0.5; the 0.1 between them fell onto the line")
        assertVector(settings.opacities(on: .next), [0.2], "the right side took nothing from the left")
        XCTAssertEqual(settings.linkedNext.furthest, OnionSkinRampEnds.standard.furthest, accuracy: 1e-9,
                       "a side showing one skin has no furthest slider to take, so it keeps the one it had")
    }

    /// The settings are part of the scene's editor state, so what a save wrote has to read back — and,
    /// like the rest of that record, missing required fields are damage rather than default settings.
    func testTheSettingsRoundTripAndAnEarlierRecordIsNotReadAtTheDefaults() throws {
        var settings = OnionSkinSettings()
        settings.previousCount = 4
        settings.nextCount = 3
        settings.placement = .inFront
        settings.linkedPrevious = OnionSkinRampEnds(nearest: 0.7, furthest: 0.15)
        settings.linkedNext = OnionSkinRampEnds(nearest: 0.2, furthest: 0.6)
        settings.setOpacityLinked(false)
        settings.setOpacity(0.45, slot: 2, on: .next)
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(OnionSkinSettings.self, from: data), settings)

        let older = Data(#"{"previousCount":3,"placement":"inFront","linkedLevel":0.6,"linkedPreviousLevel":0.5,"isOpacityLinked":true}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(OnionSkinSettings.self, from: older))
    }

    func testUnlinkedSlidersMoveOneAtATime() {
        var settings = OnionSkinSettings()
        settings.previousCount = 4
        settings.nextCount = 4
        settings.setOpacity(0.8, slot: 1, on: .previous)
        settings.setOpacity(0.2, slot: 4, on: .previous)
        settings.setOpacityLinked(false)

        // Unlinking freezes the line rather than resetting it, so the sliders do not jump the
        // instant they become independent.
        assertVector(settings.opacities(on: .previous), [0.8, 0.6, 0.4, 0.2])

        settings.setOpacity(0.05, slot: 2, on: .previous)

        assertVector(settings.opacities(on: .previous), [0.8, 0.05, 0.4, 0.2])
        assertVector(settings.opacities(on: .next), [0.35, 0.35 - 0.28 / 3, 0.35 - 0.56 / 3, 0.07],
                     "the next side was never touched, linked or unlinked, so it is still its default line")
    }

    func testLoweringAndRaisingTheCountGivesUnlinkedValuesBack() {
        var settings = OnionSkinSettings()
        settings.previousCount = 5
        settings.setOpacityLinked(false)
        settings.setOpacity(0.9, slot: 5, on: .previous)

        settings.previousCount = 2
        XCTAssertEqual(settings.opacities(on: .previous).count, 2)
        settings.previousCount = 5

        XCTAssertEqual(settings.opacities(on: .previous)[4], 0.9, accuracy: 1e-9,
                       "slot 5's value survived the count going down and back up")
    }

    func testTheLinkIsOnByDefaultAndBehindIsTheDefaultPlacement() {
        let settings = OnionSkinSettings()
        XCTAssertTrue(settings.isOpacityLinked, "the owner's emphasis: linked opacity, default on")
        XCTAssertEqual(settings.placement, .behind, "the owner's instruction: default Behind")
        XCTAssertEqual(settings.colouring, .tinted)
        XCTAssertEqual(settings.neighbourhood, .drawings)
        XCTAssertFalse(settings.loops)
    }

    private func assertVector(_ actual: [Double], _ expected: [Double], _ message: String = "",
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count,
                       "\(message) expected \(expected), got \(actual)", file: file, line: line)
        guard actual.count == expected.count else { return }
        for (index, pair) in zip(actual, expected).enumerated() {
            XCTAssertEqual(pair.0, pair.1, accuracy: 1e-9,
                           "slot \(index + 1): expected \(expected), got \(actual). \(message)",
                           file: file, line: line)
        }
    }

    // MARK: - Drawings vs Frames

    /// Three drawings, the middle one held for three frames. The playhead sits on the last frame of
    /// that held drawing, which is exactly where the two neighbourhoods disagree — and they must,
    /// or the segmented control is decoration.
    private let heldSpans = [CelSpan(start: 0, length: 1),
                             CelSpan(start: 1, length: 3),
                             CelSpan(start: 4, length: 1)]

    func testDrawingsStepsByCelRegardlessOfHowLongEachIsHeld() {
        let previous = OnionSkinPlanner.resolvedCelIndices(
            spans: heldSpans, currentCelIndex: 1, currentFrame: 3,
            neighbourhood: .drawings, loops: false, side: .previous, count: 3)
        XCTAssertEqual(previous, [0, nil, nil], "one drawing back, then off the front of the layer")

        let next = OnionSkinPlanner.resolvedCelIndices(
            spans: heldSpans, currentCelIndex: 1, currentFrame: 3,
            neighbourhood: .drawings, loops: false, side: .next, count: 3)
        XCTAssertEqual(next, [2, nil, nil])
    }

    func testFramesStepsByFrameSoAHeldDrawingFillsSeveralSlots() {
        let previous = OnionSkinPlanner.resolvedCelIndices(
            spans: heldSpans, currentCelIndex: 1, currentFrame: 3,
            neighbourhood: .frames, loops: false, side: .previous, count: 3)
        // Frames 2 and 1 are still the current drawing, so they are dropped; frame 0 is drawing 0.
        XCTAssertEqual(previous, [nil, nil, 0])

        let next = OnionSkinPlanner.resolvedCelIndices(
            spans: heldSpans, currentCelIndex: 1, currentFrame: 3,
            neighbourhood: .frames, loops: false, side: .next, count: 3)
        // Frame 4 is drawing 2; frames 5 and 6 are past the end of the layer.
        XCTAssertEqual(next, [2, nil, nil])
    }

    /// The two neighbourhoods must actually disagree somewhere, or the control is decoration. Same
    /// document, same playhead, different answers.
    func testTheTwoNeighbourhoodsDisagreeOnAHeldDrawing() {
        let drawings = OnionSkinPlanner.resolvedCelIndices(
            spans: heldSpans, currentCelIndex: 1, currentFrame: 3,
            neighbourhood: .drawings, loops: false, side: .previous, count: 3)
        let frames = OnionSkinPlanner.resolvedCelIndices(
            spans: heldSpans, currentCelIndex: 1, currentFrame: 3,
            neighbourhood: .frames, loops: false, side: .previous, count: 3)
        XCTAssertNotEqual(drawings, frames)
    }

    func testAGapUnderThePlayheadAnchorsOnTheNearestDrawingOnEachSide() {
        // Two drawings with a gap at frames 2..4 — the playhead is parked on nothing.
        let spans = [CelSpan(start: 0, length: 2), CelSpan(start: 5, length: 2)]

        let previous = OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: nil, currentFrame: 3,
            neighbourhood: .drawings, loops: false, side: .previous, count: 2)
        XCTAssertEqual(previous, [0, nil], "distance 1 in a gap is the nearest drawing, not one past it")

        let next = OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: nil, currentFrame: 3,
            neighbourhood: .drawings, loops: false, side: .next, count: 2)
        XCTAssertEqual(next, [1, nil])
    }

    func testAnEmptyFrameInFramesModeCostsItsSlotRatherThanBeingSkipped() {
        let spans = [CelSpan(start: 0, length: 2), CelSpan(start: 5, length: 2)]
        let previous = OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: 1, currentFrame: 5,
            neighbourhood: .frames, loops: false, side: .previous, count: 4)
        // Frames 4 and 3 and 2 are the gap; frame 1 is drawing 0. Timing-faithful by construction.
        XCTAssertEqual(previous, [nil, nil, nil, 0])
    }

    // MARK: - Loop wrap-around

    func testLoopWrapsDrawingsAroundTheEndsOfTheLayer() {
        let spans = (0..<3).map { CelSpan(start: $0, length: 1) }

        let previous = OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: 0, currentFrame: 0,
            neighbourhood: .drawings, loops: true, side: .previous, count: 3)
        // -1, -2, -3 modulo 3 is 2, 1, 0 — and 0 is the current drawing, which is never skinned.
        XCTAssertEqual(previous, [2, 1, nil])

        let next = OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: 0, currentFrame: 0,
            neighbourhood: .drawings, loops: true, side: .next, count: 3)
        XCTAssertEqual(next, [1, 2, nil])
    }

    func testWithoutLoopTheSameSlotsAreSimplyEmpty() {
        let spans = (0..<3).map { CelSpan(start: $0, length: 1) }
        let previous = OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: 0, currentFrame: 0,
            neighbourhood: .drawings, loops: false, side: .previous, count: 3)
        XCTAssertEqual(previous, [nil, nil, nil],
                       "the negative index must not wrap — Swift's `%` would have made it -1")
    }

    /// A layer shorter than the skin count is where off-by-ones live: the wrap goes round more than
    /// once, and every second slot lands back on the current drawing.
    func testALayerShorterThanTheSkinCountWrapsRepeatedlyAndStillNeverShowsTheCurrentDrawing() {
        let spans = [CelSpan(start: 0, length: 1), CelSpan(start: 1, length: 1)]

        let previous = OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: 0, currentFrame: 0,
            neighbourhood: .drawings, loops: true, side: .previous, count: 5)
        XCTAssertEqual(previous, [1, nil, 1, nil, 1],
                       "two drawings asked for five skins: the other one, repeated, never this one")

        let next = OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: 0, currentFrame: 0,
            neighbourhood: .drawings, loops: true, side: .next, count: 5)
        XCTAssertEqual(next, [1, nil, 1, nil, 1])
    }

    func testASingleDrawingLayerLoopsToNothingRatherThanToItself() {
        let spans = [CelSpan(start: 0, length: 4)]
        for side in OnionSkinSettings.Side.allCases {
            let slots = OnionSkinPlanner.resolvedCelIndices(
                spans: spans, currentCelIndex: 0, currentFrame: 2,
                neighbourhood: .drawings, loops: true, side: side, count: 3)
            XCTAssertEqual(slots, [nil, nil, nil], "\(side.rawValue): one drawing has no neighbours")
        }
    }

    func testLoopWrapsFramesAroundTheLayersOwnExtent() {
        // Drawing 0 covers frames 0..2, drawing 1 covers 3..4; the layer spans 5 frames.
        let spans = [CelSpan(start: 0, length: 3), CelSpan(start: 3, length: 2)]

        let previous = OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: 0, currentFrame: 0,
            neighbourhood: .frames, loops: true, side: .previous, count: 3)
        // -1, -2, -3 wrap to 4, 3, 2. Frames 4 and 3 are drawing 1; frame 2 is the current drawing.
        XCTAssertEqual(previous, [1, 1, nil])
    }

    func testFrameWrapIgnoresEmptyFramesBeforeTheLayerStarts() {
        // The artist began drawing at frame 4; frames 0..3 were never part of the cycle.
        let spans = [CelSpan(start: 4, length: 1), CelSpan(start: 5, length: 1)]
        let previous = OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: 0, currentFrame: 4,
            neighbourhood: .frames, loops: true, side: .previous, count: 2)
        // The cycle is frames 4..5, so stepping back from 4 lands on 5, then on 4 (the current one).
        XCTAssertEqual(previous, [1, nil])
    }

    func testPositiveModuloIsPositiveForNegativeInputs() {
        XCTAssertEqual(OnionSkinPlanner.positiveModulo(-1, 3), 2)
        XCTAssertEqual(OnionSkinPlanner.positiveModulo(-3, 3), 0)
        XCTAssertEqual(OnionSkinPlanner.positiveModulo(-4, 3), 2)
        XCTAssertEqual(OnionSkinPlanner.positiveModulo(4, 3), 1)
        XCTAssertEqual(OnionSkinPlanner.positiveModulo(5, 0), 0, "no crash on an empty layer")
    }

    func testACountOfZeroAsksForNothing() {
        let spans = (0..<3).map { CelSpan(start: $0, length: 1) }
        XCTAssertEqual(OnionSkinPlanner.resolvedCelIndices(
            spans: spans, currentCelIndex: 1, currentFrame: 1,
            neighbourhood: .drawings, loops: true, side: .previous, count: 0), [])
    }

    private func frameDomainManager(_ spans: [(start: Int, length: Int)]) throws -> CanvasManager {
        let manager = twoCelManager()
        let size = CanvasFixture.canvasSize
        manager.layers[0].cels = try spans.enumerated().map { index, span in
            let valid = span.length > 0 && !span.start.addingReportingOverflow(span.length).overflow
            _ = try XCTUnwrap(valid ? span : nil, "PREMISE: every input cel has a positive, exactly representable span")
            let stroke = index.isMultiple(of: 2) ? opaqueRedStroke() : opaqueBlueStroke()
            return Cel(id: UUID(), startFrame: span.start, frameCount: span.length, raster: .empty(size: size),
                       vector: VectorCanvas(size: size, elements: [.stroke(stroke)]))
        }
        manager.onionSkin.neighbourhood = .frames
        manager.onionSkin.setOpacityLinked(false)
        manager.onionSkin.previousCount = OnionSkinSettings.maxSkinsPerSide
        manager.onionSkin.nextCount = OnionSkinSettings.maxSkinsPerSide
        for side in OnionSkinSettings.Side.allCases {
            for slot in 1...OnionSkinSettings.maxSkinsPerSide {
                manager.onionSkin.setOpacity(1, slot: slot, on: side)
            }
        }
        manager.onionSkin.previousCount = 0
        manager.onionSkin.nextCount = 0
        return manager
    }

    /// Reads the real settings source and proves that a neighbor query changed no drawing or history.
    private func frameDomainPictures(_ manager: CanvasManager) throws -> (sources: [[UInt8]], skins: [[UInt8]]) {
        func drawnPictures() throws -> [[UInt8]] {
            try manager.layers[0].cels.map { cel in
                let image = try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: CanvasFixture.canvasSize))
                _ = try XCTUnwrap(hasVisibleContent(image) ? image : nil, "PREMISE: every cel really draws distinguishable ink")
                return try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(image.cgImage)))
            }
        }
        let ids = manager.layers[0].cels.map(\.id)
        let spans = manager.layers[0].cels.map { [$0.startFrame, $0.frameCount] }
        let elements = manager.layers[0].cels.map { $0.vector?.elements.map(\.id) ?? [] }
        let versions = manager.layers[0].cels.map { $0.vector?.version }
        let history = manager.history.undoStack.count
        let frame = manager.currentFrame
        let settings = manager.onionSkin
        let sources = try drawnPictures()
        XCTAssertNotEqual(sources[0], sources[1], "PREMISE: neighboring red and blue cels are visibly different")
        let frames = try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager))
        let skins = try frames.map { try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap($0.image.cgImage))) }
        XCTAssertEqual(manager.layers[0].cels.map(\.id), ids)
        XCTAssertEqual(manager.layers[0].cels.map { [$0.startFrame, $0.frameCount] }, spans)
        XCTAssertEqual(manager.layers[0].cels.map { $0.vector?.elements.map(\.id) ?? [] }, elements)
        XCTAssertEqual(manager.layers[0].cels.map { $0.vector?.version }, versions)
        XCTAssertEqual(manager.history.undoStack.count, history)
        XCTAssertEqual(manager.currentFrame, frame)
        XCTAssertEqual(manager.onionSkin, settings)
        XCTAssertEqual(try drawnPictures(), sources, "The exact drawn pixels survive a read-only neighbor query")
        return (sources, skins)
    }

    func testFrameSkinsPastTheIntegerEndAreEmptyWithoutChangingTheScene() throws {
        let manager = try frameDomainManager([(Int.max - 4, 1), (Int.max - 3, 1), (Int.max - 2, 2)])
        manager.goToFrame(Int.max - 1)
        manager.onionSkin.nextCount = 2
        manager.onionSkin.loops = false
        let pictures = try frameDomainPictures(manager)
        XCTAssertTrue(pictures.skins.isEmpty, "Both future columns are past the admitted drawing; the second is beyond Int")
    }

    func testFrameSkinsAcrossWideNegativeAndPositiveExtentsKeepTheirDrawnNeighbors() throws {
        let manager = try frameDomainManager([(-5, 3), (Int.max - 2, 2)])
        manager.goToFrame(0)
        manager.onionSkin.previousCount = 5
        manager.onionSkin.loops = false
        let pictures = try frameDomainPictures(manager)
        XCTAssertEqual(pictures.skins, Array(repeating: pictures.sources[0], count: 3),
                       "Frames -3,-4,-5 show the same red drawing; -1 and -2 are empty, despite the wide layer extent")
    }

    func testLoopedFrameSkinsReduceWidePositionsAndExtentsBeforeNarrowing() throws {
        let nearEnd = try frameDomainManager([(Int.max - 4, 1), (Int.max - 3, 1), (Int.max - 2, 2)])
        nearEnd.goToFrame(Int.max - 1)
        nearEnd.onionSkin.nextCount = 2
        nearEnd.onionSkin.loops = true
        let next = try frameDomainPictures(nearEnd)
        XCTAssertEqual(next.skins, [next.sources[1], next.sources[0]],
                       "The out-of-Int second slot wraps to blue, drawn under the nearer red slot")

        let wide = try frameDomainManager([(-1, 1), (Int.max - 2, 2)])
        wide.goToFrame(0)
        wide.onionSkin.previousCount = 3
        wide.onionSkin.loops = true
        let previous = try frameDomainPictures(wide)
        XCTAssertEqual(previous.skins, [previous.sources[1], previous.sources[1], previous.sources[0]],
                       "A cycle wider than Int wraps -2 and -3 to the blue tail while -1 remains red")
    }

    func testSavedSkinCountsKeepTheExistingFiveSlotContractAndEveryRequiredField() throws {
        for (previous, next) in [(0, 5), (5, 0), (1, 3)] {
            var settings = OnionSkinSettings()
            settings.previousCount = previous
            settings.nextCount = next
            XCTAssertEqual(try JSONDecoder().decode(OnionSkinSettings.self, from: JSONEncoder().encode(settings)), settings)
        }
        for side in OnionSkinSettings.Side.allCases {
            for count in [-1, 6, Int.max] {
                var settings = OnionSkinSettings()
                if side == .previous { settings.previousCount = count } else { settings.nextCount = count }
                let data = try JSONEncoder().encode(settings)
                XCTAssertThrowsError(try JSONDecoder().decode(OnionSkinSettings.self, from: data)) { error in
                    guard case DecodingError.dataCorrupted(let context) = error else {
                        return XCTFail("A decoded out-of-contract count must be damaged metadata")
                    }
                    XCTAssertEqual(context.codingPath.last?.stringValue, side == .previous ? "previousCount" : "nextCount")
                }
            }
        }
        let data = try JSONEncoder().encode(OnionSkinSettings())
        let complete = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for field in complete.keys {
            var missing = complete
            missing.removeValue(forKey: field)
            XCTAssertThrowsError(try JSONDecoder().decode(OnionSkinSettings.self,
                from: JSONSerialization.data(withJSONObject: missing)))
            var null = complete
            null[field] = NSNull()
            XCTAssertThrowsError(try JSONDecoder().decode(OnionSkinSettings.self,
                from: JSONSerialization.data(withJSONObject: null)))
        }
    }

    // MARK: - Resolution and memory ceiling

    /// The resolution rule: the artist's fraction, floored at a readable size, never scaled up.
    /// Pinned against a stated fraction and floor rather than the shipped constants, so moving either
    /// is a product decision and not a test failure.
    func testResolutionAppliesTheFractionThenTheReadableFloorAndNeverScalesUp() {
        let floor: CGFloat = 768
        func size(_ canvas: CGFloat, _ fraction: CGFloat) -> CGSize {
            OnionSkinBudget.compositeSize(for: CGSize(width: canvas, height: canvas),
                                          fraction: fraction, floorEdge: floor)
        }

        // A big canvas: the fraction is what is in force and the floor never binds.
        XCTAssertEqual(size(4096, 1.0), CGSize(width: 4096, height: 4096))
        XCTAssertEqual(size(4096, 0.5), CGSize(width: 2048, height: 2048))
        XCTAssertEqual(size(4096, 0.25), CGSize(width: 1024, height: 1024))

        // **A small canvas is where a pure fraction would be wrong.** Half of 1024 is 512, which the
        // resolution sweep showed collapsing hatching into moiré — so the floor raises it.
        XCTAssertEqual(size(1024, 0.5), CGSize(width: floor, height: floor))
        XCTAssertEqual(size(1024, 0.25), CGSize(width: floor, height: floor))
        XCTAssertEqual(size(2048, 0.25), CGSize(width: floor, height: floor))

        // And the floor must never magnify a skin above the artwork it ghosts.
        XCTAssertEqual(size(512, 0.25), CGSize(width: 512, height: 512),
                       "the floor may raise a skin toward the canvas, never past it")
        XCTAssertEqual(size(700, 0.5), CGSize(width: 700, height: 700))

        // Aspect is preserved and it is the *longest* edge the rule acts on, so a wide canvas is not
        // squared off and does not sneak past on its long side.
        XCTAssertEqual(OnionSkinBudget.compositeSize(for: CGSize(width: 4096, height: 2048),
                                                     fraction: 0.25, floorEdge: floor),
                       CGSize(width: 1024, height: 512))
    }

    /// The shipped options, as the owner named them, and the default they asked for.
    func testTheShippedResolutionsAreFullHalfQuarterAndDefaultToHalf() {
        XCTAssertEqual(OnionSkinSettings().resolution, .half, "the owner's call: default half resolution")
        XCTAssertEqual(OnionSkinSettings.Resolution.allCases.map(\.fraction), [1, 0.5, 0.25])
        let canvas = CGSize(width: 4096, height: 4096)
        XCTAssertEqual(OnionSkinBudget.compositeSize(for: canvas, resolution: .full), canvas,
                       "Full must mean full — no reduction, and so nothing for the source cache to hold")
        XCTAssertEqual(OnionSkinBudget.compositeSize(for: canvas, resolution: .half),
                       CGSize(width: 2048, height: 2048))
    }

    /// **The whole memory claim, as arithmetic rather than as prose**, now that the artist can choose
    /// how big an entry is. The cache is bounded in *bytes*, so a resolution that makes entries four
    /// times larger holds four times fewer of them rather than four times the memory.
    func testTheSourceCacheIsBoundedInBytesAtEveryResolution() {
        let canvas = CGSize(width: 4096, height: 4096)
        for resolution in OnionSkinSettings.Resolution.allCases {
            let ceiling = OnionSkinBudget.residentCeilingBytes(for: canvas, resolution: resolution)
            XCTAssertLessThanOrEqual(ceiling, OnionSkinBudget.residentBudgetBytes,
                                     "\(resolution.rawValue): the budget covers the composite too, or the "
                                     + "total is whatever the arithmetic happens to give — which is how Half "
                                     + "once reported a higher ceiling than Full")
        }
        // And a third of the compositor's own budget on the owner's 3 GB iPad: a reference the artist
        // looks *through* may not outweigh a third of the thing it references.
        let compositorBudget = CompositorBudget.textureBudgetBytes(physicalMemory: 3 * 1024 * 1024 * 1024)
        XCTAssertLessThanOrEqual(OnionSkinBudget.residentBudgetBytes, compositorBudget / 3)

        // A quarter-resolution entry is a sixteenth of a full-resolution one, so the cache holds many
        // more of them — the count falls out of the size rather than being fixed.
        let quarterEntry = 1024 * 1024 * 4
        let halfEntry = 2048 * 2048 * 4
        XCTAssertGreaterThan(OnionSkinBudget.sourceCacheLimit(entryBytes: quarterEntry),
                             OnionSkinBudget.sourceCacheLimit(entryBytes: halfEntry))
        XCTAssertGreaterThanOrEqual(OnionSkinBudget.sourceCacheLimit(entryBytes: 512 * 1024 * 1024),
                                    OnionSkinBudget.minimumSourceCacheEntries,
                                    "even an absurd entry size must leave room for the default two skins")
        XCTAssertGreaterThan(OnionSkinBudget.sourceCacheLimit(entryBytes: quarterEntry),
                             OnionSkinSettings.maxSkinsPerSide * 2,
                             "at the cheap end the cache must still be larger than the window it caches")
    }

    /// **Changing the resolution must not serve skins at the old one.** Both caches key on the size,
    /// and this is the assertion that says so rather than the comment that hopes so.
    func testChangingResolutionMintsFreshSourcesRatherThanReusingTheOldOnes() throws {
        let canvas = CGSize(width: 4096, height: 4096)
        var cel = Cel(id: UUID(), startFrame: 0, frameCount: 1, raster: .empty(size: canvas))
        cel.bakedImage = try CanvasFixture.rasterSource(CanvasFixture.solidImage(.red,
            rect: CGRect(x: 0, y: 0, width: 2000, height: 2000), size: canvas))
        OnionSkinRasterCache.removeAll()

        let quarter = OnionSkinBudget.compositeSize(for: canvas, resolution: .quarter)
        let half = OnionSkinBudget.compositeSize(for: canvas, resolution: .half)
        XCTAssertNotEqual(quarter, half, "premise: the two settings really do differ on this canvas")

        let atQuarter = try XCTUnwrap(OnionSkinRasterCache.image(for: cel, canvasSize: canvas, at: quarter))
        let atHalf = try XCTUnwrap(OnionSkinRasterCache.image(for: cel, canvasSize: canvas, at: half))
        XCTAssertEqual(atQuarter.size, quarter)
        XCTAssertEqual(atHalf.size, half)
        XCTAssertFalse(atQuarter === atHalf, "a resolution change must not hand back the old size")
        // And going back is still a hit, so flipping between two settings does not re-render both.
        XCTAssertTrue(try XCTUnwrap(OnionSkinRasterCache.image(for: cel, canvasSize: canvas, at: quarter)) === atQuarter)
        OnionSkinRasterCache.removeAll()
    }

    /// A reduced source is built once per cel version and then handed back by identity — the property
    /// the rebuild cost depends on, asserted rather than assumed. `===`, not `==`: an equal image
    /// rebuilt every call would pass a content comparison and would have fixed nothing.
    func testAReducedSourceIsBuiltOncePerCelVersionAndSkippedEntirelyWhenNoReductionIsNeeded() throws {
        let canvas = CGSize(width: 2048, height: 2048)
        let small = OnionSkinBudget.compositeSize(for: canvas, resolution: .quarter)
        var cel = Cel(id: UUID(), startFrame: 0, frameCount: 1, raster: .empty(size: canvas))
        cel.bakedImage = try CanvasFixture.rasterSource(CanvasFixture.solidImage(.red,
            rect: CGRect(x: 0, y: 0, width: 900, height: 900), size: canvas))
        OnionSkinRasterCache.removeAll()

        let first = try XCTUnwrap(OnionSkinRasterCache.image(for: cel, canvasSize: canvas, at: small))
        let second = try XCTUnwrap(OnionSkinRasterCache.image(for: cel, canvasSize: canvas, at: small))
        XCTAssertTrue(first === second, "the second call must be a cache hit, not an equal rebuild")
        XCTAssertEqual(first.size, small)

        // Editing the cel is a new version, so it must *not* hit — a cache that served the old
        // pixels here would show the artist a stale ghost of their own drawing.
        cel.bakedImage = try CanvasFixture.rasterSource(CanvasFixture.solidImage(.blue,
            rect: CGRect(x: 0, y: 0, width: 500, height: 500), size: canvas))
        XCTAssertFalse(try XCTUnwrap(OnionSkinRasterCache.image(for: cel, canvasSize: canvas, at: small)) === first)

        // And a canvas already within the cap is passed straight through: same object as the shared
        // rasterize, no second copy, nothing added to this cache at all.
        OnionSkinRasterCache.removeAll()
        let tiny = CanvasFixture.canvasSize
        var smallCel = Cel(id: UUID(), startFrame: 0, frameCount: 1, raster: .empty(size: tiny))
        smallCel.bakedImage = try CanvasFixture.rasterSource(CanvasFixture.solidImage(.red,
            rect: CGRect(x: 0, y: 0, width: 20, height: 20)))
        let passthrough = try XCTUnwrap(OnionSkinRasterCache.image(for: smallCel, canvasSize: tiny,
                                                     at: OnionSkinBudget.compositeSize(for: tiny, resolution: .quarter)))
        XCTAssertTrue(passthrough === (try XCTUnwrap(PixelOps.rasterize(cel: smallCel, canvasSize: tiny))))
        XCTAssertEqual(OnionSkinRasterCache.residentBytes, 0,
                       "a document under the cap must not fill an onion cache it has no use for")
    }

    func testTheSourceCacheEvictsRatherThanGrowing() throws {
        let canvas = CGSize(width: 2048, height: 2048)
        let small = OnionSkinBudget.compositeSize(for: canvas, resolution: .quarter)
        let perEntry = Int(small.width.rounded()) * Int(small.height.rounded()) * 4
        let limit = OnionSkinBudget.sourceCacheLimit(entryBytes: perEntry)
        OnionSkinRasterCache.removeAll()
        for index in 0..<(limit + 4) {
            var cel = Cel(id: UUID(), startFrame: index, frameCount: 1, raster: .empty(size: canvas))
            cel.bakedImage = try CanvasFixture.rasterSource(CanvasFixture.solidImage(.red,
                rect: CGRect(x: index, y: 0, width: 40, height: 40), size: canvas))
            _ = OnionSkinRasterCache.image(for: cel, canvasSize: canvas, at: small)
        }
        XCTAssertLessThanOrEqual(OnionSkinRasterCache.residentBytes, perEntry * limit,
                                 "more cels than the limit must evict, not accumulate")
        OnionSkinRasterCache.removeAll()
        XCTAssertEqual(OnionSkinRasterCache.residentBytes, 0)
    }

    // MARK: - What the panel says a rebuild will cost

    /// The owner's canvas (TODO.md, 2026-08-17) and the stress case every earlier onion figure was
    /// taken at, named once so the tables below cannot drift apart from each other.
    private static let ownerCanvas = CGSize(width: 2048, height: 1024)
    private static let stressCanvas = CGSize(width: 4096, height: 4096)

    /// A 3 GB iPad 9's texture budget, stated rather than read — the estimate's cache arithmetic
    /// depends on it and the machine running this test is not that device.
    private static let deviceBudget = CompositorBudget.textureBudgetBytes(physicalMemory: 3 * 1024 * 1024 * 1024)

    private func settings(_ resolution: OnionSkinSettings.Resolution, skins: Int) -> OnionSkinSettings {
        var settings = OnionSkinSettings()
        settings.resolution = resolution
        settings.previousCount = min(skins, OnionSkinSettings.maxSkinsPerSide)
        settings.nextCount = max(0, skins - settings.previousCount)
        return settings
    }

    /// **The test that stops the calibration constant rotting.**
    ///
    /// `OnionSkinBudget`'s four timing constants were fitted to measurements taken on the owner's
    /// iPad 9 (A13, 3 GB) in Release on 2026-08-18 by
    /// `PerfBaselineTests.testOnionSkinCostOfEachResolutionOption`. Nothing in the app re-measures
    /// them, so without this they are four numbers that will quietly stop describing the device the
    /// moment anything about the composite or the flatten changes — and the caution built on them
    /// would go on speaking with total confidence.
    ///
    /// Each row is `composite + misses x miss`, both halves measured. The composite figures are the
    /// device's own; the per-miss figures are the simulator's from the same test scaled by the 1.26x
    /// device factor that the composite rows of the same pair of runs establish, except the 4096
    /// Quarter one, which the device reported directly as `sourceMiss = 122.3 ms`.
    ///
    /// **Ten skins, not two, and that is the calibration point rather than an arbitrary choice.**
    /// The composite constant is the ten-skin slope (11.5 ms/MP/skin against 9.2 at two), because a
    /// caution is about the expensive end and the difference between the two is fixed per-composite
    /// overhead. Two-skin cases are therefore *over*-estimated on purpose, which the test below
    /// pins in that direction rather than leaving to be discovered as a discrepancy.
    func testTheRebuildEstimateReproducesTheMeasuredDeviceFigures() {
        // canvas, resolution, measured composite at 10 skins, measured cost of one miss
        let measured: [(CGSize, OnionSkinSettings.Resolution, Double, Double)] = [
            (Self.ownerCanvas,  .full,    237.1,  13.0),
            (Self.ownerCanvas,  .half,     59.8,  20.4),
            (Self.ownerCanvas,  .quarter,  33.9,  17.9),
            (Self.stressCanvas, .full,   1953.8, 103.8),
            (Self.stressCanvas, .half,    486.2, 161.8),
            (Self.stressCanvas, .quarter, 120.6, 122.3),
        ]

        for (canvas, resolution, composite, miss) in measured {
            let size = OnionSkinBudget.compositeSize(for: canvas, resolution: resolution)
            // The miss half on its own first, so a failure says which of the two terms moved.
            let predictedMiss = OnionSkinBudget.sourceMissMilliseconds(canvasSize: canvas, compositeSize: size)
            XCTAssertEqual(predictedMiss, miss, accuracy: miss * 0.1,
                           "one source miss at \(resolution.title) on \(Int(canvas.width))x\(Int(canvas.height))")

            let misses = OnionSkinBudget.sourceMissesPerRebuild(for: canvas, resolution: resolution,
                                                                skins: 10,
                                                                sharedBudgetBytes: Self.deviceBudget)
            let expected = composite + Double(misses) * miss
            let estimate = OnionSkinBudget.estimatedRebuildMilliseconds(
                for: canvas, resolution: resolution, skins: 10, sharedBudgetBytes: Self.deviceBudget)
            XCTAssertEqual(estimate, expected, accuracy: expected * 0.1,
                           "ten skins at \(resolution.title) on \(Int(canvas.width))x\(Int(canvas.height))")
        }

        // And the deliberate bias at the cheap end: two skins are over-estimated, never under, so a
        // caution can only ever be early rather than late.
        for (canvas, resolution, _, miss) in measured {
            let misses = OnionSkinBudget.sourceMissesPerRebuild(for: canvas, resolution: resolution,
                                                                skins: 2, sharedBudgetBytes: Self.deviceBudget)
            let estimate = OnionSkinBudget.estimatedRebuildMilliseconds(
                for: canvas, resolution: resolution, skins: 2, sharedBudgetBytes: Self.deviceBudget)
            let floor = Double(misses) * miss
            XCTAssertGreaterThan(estimate, floor,
                                 "two skins must cost more than their misses alone")
        }
        // Two skins measured on the device at Full on the owner's canvas: 37.4 ms composite plus one
        // 13.0 ms miss. The estimate is above that and within a third of it — the over-statement is
        // bounded, not open-ended.
        let twoSkins = OnionSkinBudget.estimatedRebuildMilliseconds(
            for: Self.ownerCanvas, resolution: .full, skins: 2, sharedBudgetBytes: Self.deviceBudget)
        XCTAssertGreaterThan(twoSkins, 37.4 + 13.0)
        XCTAssertLessThan(twoSkins, (37.4 + 13.0) * 1.33)
    }

    /// **How many sources are actually held, which is the second and larger reason a combination is
    /// expensive.** A miss is tens or hundreds of milliseconds; this is what decides whether a
    /// rebuild pays one of them or ten.
    ///
    /// The Full row is the finding that this whole caution had to be designed around:
    /// `OnionSkinRasterCache` stores nothing at Full — there is no reduction to store — so the
    /// sources go through `PixelOps.rasterize` into the *compositor's* cache, whose entries are
    /// canvas-sized. On a 3 GB iPad that budget holds **three** 4096x4096 flattens in total, shared
    /// with the artwork, so a ten-skin window at Full cannot be cached at any count and every rebuild
    /// re-flattens every skin. `residentCeilingBytes` reporting 0 bytes cached there is an accounting
    /// fact about which cache pays, not a saving.
    func testTheSourceCacheCannotHoldTheWindowAtFullOnALargeCanvasNorAtHalf() {
        // 4096x4096, 3 GB device: 64 MiB an entry against a 192 MiB compositor budget.
        XCTAssertEqual(OnionSkinBudget.cachedSourceCount(for: Self.stressCanvas, resolution: .full,
                                                         sharedBudgetBytes: Self.deviceBudget), 3)
        // Half at 4096 is the thrash the branch already documented: 16 MiB an entry out of the onion
        // skin's own 64 MiB, so three fit and a ten-skin window does not.
        XCTAssertEqual(OnionSkinBudget.cachedSourceCount(for: Self.stressCanvas, resolution: .half,
                                                         sharedBudgetBytes: Self.deviceBudget), 3)
        XCTAssertEqual(OnionSkinBudget.cachedSourceCount(for: Self.stressCanvas, resolution: .quarter,
                                                         sharedBudgetBytes: Self.deviceBudget), 12)
        // The owner's canvas is a different world: 8 MiB an entry, so the compositor's own entry
        // limit is what binds rather than its bytes, and Full caches the whole window.
        XCTAssertEqual(OnionSkinBudget.cachedSourceCount(for: Self.ownerCanvas, resolution: .full,
                                                         sharedBudgetBytes: Self.deviceBudget),
                       PixelOps.sharedRasterizeEntryLimit)

        // Which turns into misses: one per rebuild when the window fits, all of them when it does
        // not. FIFO over a window scanned in the same order every rebuild has no middle ground.
        for skins in 1...10 {
            XCTAssertEqual(OnionSkinBudget.sourceMissesPerRebuild(for: Self.ownerCanvas, resolution: .full,
                                                                  skins: skins,
                                                                  sharedBudgetBytes: Self.deviceBudget), 1,
                           "the owner's canvas caches the whole window at Full")
        }
        XCTAssertEqual(OnionSkinBudget.sourceMissesPerRebuild(for: Self.stressCanvas, resolution: .full,
                                                              skins: 10, sharedBudgetBytes: Self.deviceBudget), 10)
        XCTAssertEqual(OnionSkinBudget.sourceMissesPerRebuild(for: Self.stressCanvas, resolution: .half,
                                                              skins: 10, sharedBudgetBytes: Self.deviceBudget), 10)
        // Three cached is enough for two skins plus the one arriving, and not for three.
        XCTAssertEqual(OnionSkinBudget.sourceMissesPerRebuild(for: Self.stressCanvas, resolution: .half,
                                                              skins: 2, sharedBudgetBytes: Self.deviceBudget), 1)
        XCTAssertEqual(OnionSkinBudget.sourceMissesPerRebuild(for: Self.stressCanvas, resolution: .half,
                                                              skins: 3, sharedBudgetBytes: Self.deviceBudget), 3)
    }

    /// **The threshold, from both sides.** 4096x4096 at Half straddles it on one skin: one skin
    /// estimates 208 ms and two estimate 254 ms, so this pins that the line is where
    /// `cautionThresholdMilliseconds` says it is and not merely somewhere nearby.
    func testTheCautionAppearsExactlyAtTheThresholdAndNotBefore() {
        let one = OnionSkinBudget.estimatedRebuildMilliseconds(
            for: Self.stressCanvas, resolution: .half, skins: 1, sharedBudgetBytes: Self.deviceBudget)
        let two = OnionSkinBudget.estimatedRebuildMilliseconds(
            for: Self.stressCanvas, resolution: .half, skins: 2, sharedBudgetBytes: Self.deviceBudget)
        XCTAssertLessThan(one, OnionSkinBudget.cautionThresholdMilliseconds,
                          "premise: one skin is under the threshold")
        XCTAssertGreaterThan(two, OnionSkinBudget.cautionThresholdMilliseconds,
                             "premise: two skins are over it")

        XCTAssertNil(OnionSkinBudget.caution(for: Self.stressCanvas, settings: settings(.half, skins: 1),
                                             sharedBudgetBytes: Self.deviceBudget),
                     "under the threshold the panel says nothing")
        XCTAssertNotNil(OnionSkinBudget.caution(for: Self.stressCanvas, settings: settings(.half, skins: 2),
                                                sharedBudgetBytes: Self.deviceBudget),
                        "over the threshold it speaks")

        // No skins is not a cheap onion skin, it is no onion skin, and a caution about nothing would
        // be the panel talking to itself.
        XCTAssertNil(OnionSkinBudget.caution(for: Self.stressCanvas, settings: settings(.full, skins: 0),
                                             sharedBudgetBytes: Self.deviceBudget))
    }

    /// **The owner's own canvas is silent at every setting it can be put in, and the stress case is
    /// not silent even at the shipped default.** This pair is the whole product requirement
    /// (owner, 2026-08-18) — "silent on a document where Full is fine, speaking up when it is not" —
    /// asserted rather than described.
    func testTheOwnersCanvasIsSilentEverywhereAndTheStressCanvasSpeaksAtTheDefault() {
        for resolution in OnionSkinSettings.Resolution.allCases {
            for skins in 0...(OnionSkinSettings.maxSkinsPerSide * 2) {
                XCTAssertNil(OnionSkinBudget.caution(for: Self.ownerCanvas,
                                                     settings: settings(resolution, skins: skins),
                                                     sharedBudgetBytes: Self.deviceBudget),
                             "2048x1024 at \(resolution.title) with \(skins) skins must not caution")
            }
        }
        // The most expensive thing that document can be asked to do, and the margin under the
        // threshold, both pinned — 7 ms is small enough to be worth failing on if it moves.
        let worst = OnionSkinBudget.estimatedRebuildMilliseconds(
            for: Self.ownerCanvas, resolution: .full, skins: 10, sharedBudgetBytes: Self.deviceBudget)
        XCTAssertEqual(worst, 243, accuracy: 5, "Full at ten skins on the owner's canvas")
        XCTAssertLessThan(worst, OnionSkinBudget.cautionThresholdMilliseconds)

        // The shipped default is one skin a side; the ruling was about what happens when Full is
        // chosen on top of it.
        let shipped = OnionSkinSettings()
        XCTAssertEqual(shipped.previousCount + shipped.nextCount, 2, "premise: the default is two skins")
        var fullAtDefault = shipped
        fullAtDefault.resolution = .full
        XCTAssertNil(OnionSkinBudget.caution(for: Self.ownerCanvas, settings: fullAtDefault,
                                             sharedBudgetBytes: Self.deviceBudget),
                     "Full on the owner's canvas at the shipped count is fine and must stay silent")
        guard let stress = OnionSkinBudget.caution(for: Self.stressCanvas, settings: fullAtDefault,
                                                   sharedBudgetBytes: Self.deviceBudget) else {
            return XCTFail("4096x4096 at Full must caution even at the shipped two skins")
        }

        // And what it says: the cost here, and a cheaper option that is genuinely under the
        // threshold rather than merely cheaper. Half at two skins on this canvas is 254 ms and so is
        // not an answer; Quarter at 145 ms is.
        XCTAssertTrue(stress.contains("Quarter"),
                      "the suggestion must be an option that is actually under the threshold: \(stress)")
        XCTAssertFalse(stress.contains("Half"),
                       "Half is still over the threshold at this canvas and count: \(stress)")
        XCTAssertFalse(stress.uppercased().contains("WARNING"), "it is a caution, not an alarm")

        // Half at ten skins on this canvas is the thrash case the branch already documented, and the
        // line names the setting that fixes it — which is the same answer TODO.md reached by hand.
        guard let thrashing = OnionSkinBudget.caution(for: Self.stressCanvas, settings: settings(.half, skins: 10),
                                                      sharedBudgetBytes: Self.deviceBudget) else {
            return XCTFail("Half at ten skins on 4096x4096 must caution")
        }
        XCTAssertTrue(thrashing.contains("Quarter"),
                      "Quarter at ten skins is 237 ms and is the answer here: \(thrashing)")

        // And when no option is under the threshold, the line stops recommending one and names the
        // other lever instead. An 8192x8192 document is over it at Quarter on composite cost alone.
        let huge = CGSize(width: 8192, height: 8192)
        guard let noWayOut = OnionSkinBudget.caution(for: huge, settings: settings(.quarter, skins: 10),
                                                     sharedBudgetBytes: Self.deviceBudget) else {
            return XCTFail("8192x8192 at Quarter with ten skins must caution")
        }
        XCTAssertTrue(noWayOut.contains("Fewer skins"),
                      "with nothing cheaper to suggest the line must name the count: \(noWayOut)")
    }

    /// The sizes the panel now prints under each segment, at both canvases — the factual half of the
    /// owner's ruling. Pinned here as well as in `PerfBaselineTests` because this is the string the
    /// artist reads, and the readability floor is what makes two of these six not the obvious
    /// fraction.
    func testEachResolutionOptionReportsItsRealCompositeSize() {
        let expected: [(CGSize, [(OnionSkinSettings.Resolution, CGSize)])] = [
            (Self.ownerCanvas, [(.full, CGSize(width: 2048, height: 1024)),
                                (.half, CGSize(width: 1024, height: 512)),
                                // Not 512x256: the readability floor raises the long edge to 768.
                                (.quarter, CGSize(width: 768, height: 384))]),
            (Self.stressCanvas, [(.full, CGSize(width: 4096, height: 4096)),
                                 (.half, CGSize(width: 2048, height: 2048)),
                                 (.quarter, CGSize(width: 1024, height: 1024))]),
        ]
        for (canvas, rows) in expected {
            for (resolution, size) in rows {
                XCTAssertEqual(OnionSkinBudget.compositeSize(for: canvas, resolution: resolution), size,
                               "\(resolution.title) on \(Int(canvas.width))x\(Int(canvas.height))")
            }
        }

        // The legend has to distinguish the three options or it is decoration — and on the owner's
        // canvas the floor is what keeps Quarter from collapsing onto something unreadable, so the
        // three really are three.
        let owner = OnionSkinSettings.Resolution.allCases.map {
            OnionSkinBudget.compositeSize(for: Self.ownerCanvas, resolution: $0)
        }
        XCTAssertEqual(Set(owner.map(\.width)).count, 3)
    }

    /// The read-out the caution formats with. Rounded to 10 ms because the artist is reading an
    /// estimate, and a digit that changes with a slider drag but means nothing is worse than no
    /// digit.
    func testTheDurationReadOutRoundsAndSwitchesToSecondsAtOne() {
        XCTAssertEqual(OnionSkinBudget.duration(243), "240 ms")
        XCTAssertEqual(OnionSkinBudget.duration(254), "250 ms")
        XCTAssertEqual(OnionSkinBudget.duration(994), "990 ms")
        XCTAssertEqual(OnionSkinBudget.duration(999), "1.0 s", "rounded before the unit is chosen")
        XCTAssertEqual(OnionSkinBudget.duration(1000), "1.0 s")
        XCTAssertEqual(OnionSkinBudget.duration(2880), "2.9 s")
    }

    func testTenSkinsCostOneImageNotTen() {
        // The whole memory argument in one assertion: the composite's size does not depend on how
        // many frames go into it.
        let frames = (0..<10).map { index in
            OnionSkinFrame(image: CanvasFixture.solidImage(.red, rect: CGRect(x: index, y: 0, width: 4, height: 4)),
                           opacity: 0.3, tint: nil)
        }
        let size = CGSize(width: 64, height: 64)
        guard let composite = OnionSkinFrame.composite(frames, size: size) else {
            return XCTFail("ten frames must composite")
        }
        XCTAssertEqual(composite.size, size)
        XCTAssertTrue(hasVisibleContent(composite))
    }

    /// **The ghost and its cut are pictures the one budget counts** (SCHEDULER.md rule 5): each is
    /// charged for as long as it lives, and a budget with no room for one draws nothing rather than
    /// make it outside the count — the R2 refusal `CanvasView` asks again after. Before this they were
    /// drawn by `UIGraphicsImageRenderer`, uncounted, with a second copy made as each was taken: 48 MiB
    /// the budget could not see on the owner's 5000² scene, at the install gate's undo peak.
    func testTheGhostAndItsCutAreChargedToTheOneBudget() throws {
        let size = CGSize(width: 256, height: 256), bytes = 256 * 256 * 4
        let frames = [OnionSkinFrame(image: CanvasFixture.solidImage(.red, rect: CGRect(x: 0, y: 0, width: 64, height: 64)),
                                     opacity: 0.3, tint: .blue)]
        let ink = CanvasFixture.solidImage(.black, rect: CGRect(x: 0, y: 0, width: 32, height: 64))
        defer { MemoryBudget.shared.totalBytes = MemoryBudget.deviceTotalBytes }
        MemoryBudget.shared.leaveRoom(for: 4 * bytes)
        let before = MemoryBudget.shared.heldBytes
        autoreleasepool {
            let ghost = OnionSkinFrame.composite(frames, size: size)
            let cut = OnionSkinClip.mask(layerMask: nil, subtracting: ink, size: size)
            XCTAssertNotNil(ghost); XCTAssertNotNil(cut)
            XCTAssertEqual(MemoryBudget.shared.heldBytes - before, 2 * bytes, "the ghost and its cut are held while they live")
        }
        XCTAssertEqual(MemoryBudget.shared.heldBytes, before, "and given back when they go")

        MemoryBudget.shared.leaveRoom(for: bytes - 1)
        // As background work — an answer is never refused (TODO 13), so the refusal path is reached as R3
        JobClass.$outsideAJob.withValue(.later) {
            XCTAssertNil(OnionSkinFrame.composite(frames, size: size), "no room is no ghost, not an uncounted one")
            XCTAssertNil(OnionSkinClip.mask(layerMask: nil, subtracting: ink, size: size), "nor an uncounted cut")
        }
    }

    /// **A cut the budget refused is not "no cut"** (TODO 190). `mask` answers nil for both, and the
    /// onion rebuild showed the ghost with nil — drawn whole over the artist's own ink and every layer
    /// above it: the neighbouring drawings' tinted ink over the selected layer, settled on screen until
    /// something moved the key (`HideSceneUITests`: `onionDIAG` read the ghost up with no clip, the
    /// refusal at `OnionSkinSource`'s cut). With room for the ghost and not its cut, nothing is shown and
    /// the ghost is asked for again.
    func testAGhostWhoseCutWasRefusedIsNotShownUncut() throws {
        let manager = twoCelManager()
        manager.currentFrame = 8
        let size = CanvasFixture.canvasSize, bytes = Int(size.width) * Int(size.height) * 4
        let ink = try XCTUnwrap(manager.onionSkinInkToSubtract(at: size), "PREMISE: Behind subtracts the drawing")
        let frames = [OnionSkinFrame(image: CanvasFixture.solidImage(.red, rect: CGRect(origin: .zero, size: size)),
                                     opacity: 0.3, tint: nil)]
        autoreleasepool {
            let shown = OnionSkinClip.ghost(frames, size: size, layerMask: nil, subtracting: ink, opacity: 1)
            XCTAssertNotNil(shown?.clip, "PREMISE: with room, the ghost comes with its cut")
        }
        defer { MemoryBudget.shared.totalBytes = MemoryBudget.deviceTotalBytes }
        // R2 is never granted the answers' reserve: room past it for the ghost and half a cut.
        MemoryBudget.shared.leaveRoom(for: MemoryBudget.shared.answerReserveBytes + bytes + bytes / 2)
        JobClass.$outsideAJob.withValue(.soon) {
            let refused = OnionSkinClip.ghost(frames, size: size, layerMask: nil, subtracting: ink, opacity: 1)
            XCTAssertNil(refused, "room for the ghost and not its cut: nothing — got a ghost with clip \(String(describing: refused?.clip))")
        }
    }

    // MARK: - Placement: the clip that IS "Behind" (TODO (40))

    /// Alpha per pixel, row-major from the top-left — the channel `CALayer.mask` reads and the only
    /// one any assertion below is about.
    private func alphaGrid(_ image: CGImage) -> (width: Int, height: Int, alpha: [UInt8]) {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: PixelOps.deviceRGBColorSpace,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (width, height, stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] })
    }

    private func alpha(_ grid: (width: Int, height: Int, alpha: [UInt8]), _ x: Int, _ y: Int) -> UInt8 {
        grid.alpha[y * grid.width + x]
    }

    private func alphaGrid(of image: UIImage) -> (width: Int, height: Int, alpha: [UInt8]) {
        alphaGrid(image.cgImage!)
    }

    /// The whole ruling in one assertion: Behind cuts the ghost where the current layer is drawn,
    /// In Front does not touch it.
    func testBehindSubtractsTheCurrentLayersInkFromTheClipAndInFrontDoesNot() {
        let size = CanvasFixture.canvasSize
        // The left half of the canvas, opaque — a shape whose inside and outside are both easy to
        // name, so a cut in the wrong place cannot look like a cut in the right one.
        let ink = CanvasFixture.solidImage(.black, rect: CGRect(x: 0, y: 0, width: 32, height: 64))

        let manager = twoCelManager()
        manager.currentFrame = 8
        manager.onionSkin.placement = .inFront
        XCTAssertNil(manager.onionSkinInkToSubtract(at: size),
                     "In Front subtracts nothing, so the clip is whatever §6.4's coverage was")
        manager.onionSkin.placement = .behind
        XCTAssertNotNil(manager.onionSkinInkToSubtract(at: size),
                        "Behind subtracts the current drawing")

        XCTAssertNil(OnionSkinClip.mask(layerMask: nil, subtracting: nil, size: size),
                     "nothing to subtract and nothing to keep is no clip at all")

        guard let behind = OnionSkinClip.mask(layerMask: nil, subtracting: ink, size: size) else {
            return XCTFail("Behind with ink present must produce a clip")
        }
        let grid = alphaGrid(behind)
        XCTAssertEqual(alpha(grid, 10, 10), 0, "the ghost is masked out where the artist's ink is")
        XCTAssertEqual(alpha(grid, 40, 10), 255, "and left whole where it is not")
        XCTAssertEqual(alpha(grid, 10, 50), 0)
        XCTAssertEqual(alpha(grid, 40, 50), 255)
    }

    /// §6.4's coverage survives the subtraction. A Behind clip that forgot it would put the ghost
    /// back outside the current layer's alpha mask — BUGS.md's "The onion skin renders unmasked",
    /// re-opened by the feature that closes (40).
    func testBehindKeepsTheLayerMaskItSubtractsFrom() {
        let size = CanvasFixture.canvasSize
        // Coverage over the top half, in the shape `ResolvedMask.makeMaskImage` produces: white
        // premultiplied by coverage, so alpha is the coverage.
        let coverage = CanvasFixture.solidImage(.white, rect: CGRect(x: 0, y: 0, width: 64, height: 32)).cgImage!
        let ink = CanvasFixture.solidImage(.black, rect: CGRect(x: 0, y: 0, width: 32, height: 64))

        guard let clip = OnionSkinClip.mask(layerMask: coverage, subtracting: ink, size: size) else {
            return XCTFail("Behind with ink present must produce a clip")
        }
        let grid = alphaGrid(clip)
        XCTAssertEqual(alpha(grid, 40, 10), 255, "inside the coverage and clear of the ink: the ghost shows")
        XCTAssertEqual(alpha(grid, 10, 10), 0, "inside the coverage but under the ink: cut")
        XCTAssertEqual(alpha(grid, 40, 50), 0, "outside the coverage: hidden, ink or no ink")
        XCTAssertEqual(alpha(grid, 10, 50), 0, "outside the coverage and under the ink: still hidden")
    }

    /// **TODO (51), the owner's 2026-09-06 reversal: Behind cuts by how much ink is there, not
    /// merely whether any is.** Pinned at two opacities on purpose — a single assertion at 100%
    /// cannot distinguish this from the old rule, since a full-opacity layer cuts fully either way.
    /// Only comparing 30% against 100% catches the defect this closes: the old code cut the ghost
    /// completely at *any* opacity above zero, so "faint ink barely dents the ghost, solid ink still
    /// hides it" could not have been true of it.
    ///
    /// Driven through `onionSkinInkToSubtract` and `onionSkinInkOpacity` exactly as
    /// `CanvasView.updateOnionSkin` calls them, rather than only `OnionSkinClip.mask`'s own
    /// parameter — a manager that computed the right opacity and never handed it to the mask would
    /// still be caught here, and would not be caught by a test that only called `mask` directly.
    func testBehindsCutIsProportionalToLayerOpacityAtTwoOpacities() {
        let manager = twoCelManager()
        manager.currentFrame = 8      // inside cel 1, the blue diagonal stroke
        let size = CanvasFixture.canvasSize

        func cutAlphaUnderInk(opacity: CGFloat) -> UInt8 {
            manager.layers[0].opacity = Double(opacity)
            guard let ink = manager.onionSkinInkToSubtract(at: size) else {
                XCTFail("premise: this layer has ink to subtract"); return 255
            }
            XCTAssertEqual(manager.onionSkinInkOpacity, opacity,
                           "premise: the accessor reads the opacity just set")
            guard let clip = OnionSkinClip.mask(layerMask: nil, subtracting: ink, size: size,
                                                opacity: manager.onionSkinInkOpacity) else {
                XCTFail("Behind with ink present must produce a clip"); return 255
            }
            // (25, 25) is the blue stroke's own midpoint, well inside its 5 pt radius — see
            // `testTheGhostIsErasedWhereTheCurrentDrawingCoversItAndSurvivesElsewhere`, which uses
            // the same point for the same reason.
            return alpha(alphaGrid(clip), 25, 25)
        }

        let full = cutAlphaUnderInk(opacity: 1)
        let faint = cutAlphaUnderInk(opacity: 0.3)

        XCTAssertEqual(full, 0, "100% opacity still cuts the ghost fully — unchanged from before the ruling")
        XCTAssertGreaterThan(faint, 150, "30% opacity must leave most of the ghost visible under faint ink")
        XCTAssertLessThan(faint, 255, "…but still cut some of it, or opacity isn't reaching the mask at all")
        XCTAssertNotEqual(faint, full,
                          "30% and 100% must cut differently — the bug this pins made every opacity cut fully")
    }

    func testBehindUsesAnimatedOpacityWithoutChangingTheStoredBase() throws {
        let keyed = twoCelManager()
        let control = twoCelManager()
        let target = KeyframeTarget.layer(id: keyed.layers[0].id)
        XCTAssertEqual(keyed.setTargetChannelKeys(target, frame: 0, values: [TargetChannel.opacity.id: 1]), 1)
        XCTAssertEqual(keyed.setTargetChannelKeys(target, frame: 8, values: [TargetChannel.opacity.id: 0.3]), 1)
        XCTAssertEqual(keyed.layers[0].opacity, 1, "Keying opacity must leave its stored base alone")

        func picture(_ manager: CanvasManager) throws
            -> (ghost: [UInt8], ink: [UInt8], clip: [UInt8], seen: [UInt8], crossing: UInt8) {
            let size = CanvasFixture.canvasSize
            let frames = try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager))
            XCTAssertEqual(frames.count, 1, "PREMISE: the other drawing supplies exactly one ghost")
            let ghost = try XCTUnwrap(OnionSkinFrame.composite(frames, size: size))
            let ink = try XCTUnwrap(manager.onionSkinInkToSubtract(at: size))
            let ghostCrossing = alpha(alphaGrid(of: ghost), 25, 25)
            let inkCrossing = alpha(alphaGrid(of: ink), 25, 25)
            XCTAssertGreaterThan(ghostCrossing, 0, "PREMISE: the ghost reaches the crossing")
            XCTAssertEqual(inkCrossing, 255, "PREMISE: current drawn ink covers the crossing")
            let clip = try XCTUnwrap(OnionSkinClip.mask(layerMask: nil, subtracting: ink, size: size,
                                                        opacity: manager.onionSkinInkOpacity))
            let seen = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { _ in
                ghost.draw(in: CGRect(origin: .zero, size: size))
                UIImage(cgImage: clip).draw(in: CGRect(origin: .zero, size: size),
                                           blendMode: .destinationIn, alpha: 1)
            }
            return (try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(ghost.cgImage))),
                    try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(ink.cgImage))),
                    try XCTUnwrap(CanvasFixture.rgbaBytes(clip)),
                    try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(seen.cgImage))),
                    alpha(alphaGrid(of: seen), 25, 25))
        }

        for (frame, opacity) in [(8, 0.3), (0, 1.0)] {
            keyed.goToFrame(frame)
            control.goToFrame(frame)
            control.layers[0].opacity = opacity
            let node = try XCTUnwrap(keyed.renderTree(atFrame: frame).first { $0.id == keyed.layers[0].id })
            XCTAssertEqual(node.opacity, opacity, "PREMISE: the actual artwork node resolves this key's opacity")
            XCTAssertEqual(keyed.layers[0].opacity, 1, "Scrubbing and drawing the ghost do not bake the curve into its base")
            let actual = try picture(keyed)
            let expected = try picture(control)
            XCTAssertEqual(actual.ghost, expected.ghost, "PREMISE: both documents draw the same neighboring ink")
            XCTAssertEqual(actual.ink, expected.ink, "PREMISE: both documents subtract the same current drawing")
            XCTAssertEqual(actual.clip, expected.clip, "A keyed Behind clip exactly matches the same unkeyed opacity")
            XCTAssertEqual(actual.seen, expected.seen, "The ghost actually drawn through that clip must match byte for byte")
            if frame == 8 {
                XCTAssertGreaterThan(expected.crossing, 0, "The unkeyed 30% control visibly leaves ghost ink at the crossing")
                XCTAssertGreaterThan(actual.crossing, 0, "The keyed 30% drawing must leave that same visible ghost")
            } else {
                XCTAssertEqual(expected.crossing, 0, "The unkeyed 100% control fully cuts the crossing")
                XCTAssertEqual(actual.crossing, 0, "The keyed 100% drawing must still cut the crossing fully")
            }
        }
    }

    /// The empty-layer case, which is the one an animator meets first: a blank drawing has no ink,
    /// so there is nothing for the ghost to be behind and Behind must look exactly like In Front.
    func testAnEmptyCurrentLayerLeavesTheGhostWhole() {
        let manager = twoCelManager()
        manager.currentFrame = 8
        manager.layers[0].cels[1].vector = .empty(size: CanvasFixture.canvasSize)

        XCTAssertEqual(manager.onionSkin.placement, .behind, "premise: the placement under test")
        XCTAssertNil(manager.onionSkinInkToSubtract(at: CanvasFixture.canvasSize),
                     "a cel with nothing in it subtracts nothing")
        XCTAssertNil(OnionSkinClip.mask(layerMask: nil, subtracting: nil, size: CanvasFixture.canvasSize),
                     "and no ink means no clip, so the ghost is whole")
    }

    /// A layer the artist has hidden draws no ink, so a ghost cut out by it would be cut by
    /// something nobody can see.
    func testAHiddenCurrentLayerSubtractsNothingFromTheGhost() {
        let manager = twoCelManager()
        manager.currentFrame = 8
        XCTAssertNotNil(manager.onionSkinInkToSubtract(at: CanvasFixture.canvasSize),
                        "premise: this layer does have ink to subtract while it is visible")

        manager.layers[0].isVisible = false
        XCTAssertNil(manager.onionSkinInkToSubtract(at: CanvasFixture.canvasSize),
                     "a hidden current layer subtracts nothing")
    }

    /// A `.value` layer is either an adjustment or one flat colour across the whole canvas. Either
    /// way it holds no cel, and a flat colour treated as ink would erase the entire ghost.
    func testAValueLayerSubtractsNothingFromTheGhost() {
        let manager = twoCelManager()
        manager.currentFrame = 8
        XCTAssertNotNil(manager.onionSkinInkToSubtract(at: CanvasFixture.canvasSize),
                        "premise: this layer does have ink to subtract while it is a drawing layer")
        manager.layers[0].kind = .value

        XCTAssertNil(manager.onionSkinInkToSubtract(at: CanvasFixture.canvasSize),
                     "a value layer has no drawing surface, so it cuts nothing out of the ghost")
    }

    /// What gets subtracted is the drawing the artist is *on*, not the drawing being skinned. Those
    /// are different cels of the same layer, which is exactly the confusion this file's header
    /// records a one-cel fixture hiding.
    func testWhatBehindSubtractsIsTheCurrentCelAndNotTheOneBeingSkinned() throws {
        let manager = twoCelManager()
        try assertCelsAreDistinguishable(manager)
        manager.currentFrame = 8          // inside cel 1; cel 0 is what the ghost shows

        guard let ink = manager.onionSkinInkToSubtract(at: CanvasFixture.canvasSize) else {
            return XCTFail("the current cel has ink")
        }
        let current = try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[0].cels[1], canvasSize: CanvasFixture.canvasSize))
        let skinned = try XCTUnwrap(PixelOps.rasterize(cel: manager.layers[0].cels[0], canvasSize: CanvasFixture.canvasSize))
        XCTAssertEqual(ink.pngData(), current.pngData(), "must subtract the cel the playhead is in")
        XCTAssertNotEqual(ink.pngData(), skinned.pngData(), "must not subtract the cel being skinned")
    }

    /// **What the artist sees, not what the model holds.** The ghost, composited exactly as the view
    /// composites it, then multiplied by the clip exactly as `CALayer.mask` multiplies it — so this
    /// goes red if the clip stops being built, stops being applied, or is built inside out, while
    /// every stored value stays correct.
    ///
    /// The fixture's two strokes cross at (25, 25): the red one is the ghost, the blue one is what
    /// the artist has drawn on the current frame. Every premise is asserted before the conclusion
    /// is, because an assertion about a cut is worthless if there was nothing there to cut.
    func testTheGhostIsErasedWhereTheCurrentDrawingCoversItAndSurvivesElsewhere() throws {
        let manager = twoCelManager()
        try assertCelsAreDistinguishable(manager)
        manager.currentFrame = 8
        let size = OnionSkinBudget.compositeSize(for: CanvasFixture.canvasSize,
                                                 resolution: manager.onionSkin.resolution)
        XCTAssertEqual(size, CanvasFixture.canvasSize,
                       "premise: on this fixture the skin is canvas-sized, so pixel coordinates are 1:1")

        let frames = try XCTUnwrap(OnionSkinSettingsSource().frames(for: manager))
        guard let ghost = OnionSkinFrame.composite(frames, size: size),
              let ink = manager.onionSkinInkToSubtract(at: size) else {
            return XCTFail("premise: one ghost frame and the current drawing's ink")
        }
        let ghostAlpha = alphaGrid(of: ghost)
        let inkAlpha = alphaGrid(of: ink)
        XCTAssertGreaterThan(alpha(ghostAlpha, 25, 25), 0, "premise: the ghost reaches the crossing")
        XCTAssertGreaterThan(alpha(ghostAlpha, 15, 15), 0, "premise: and reaches its own arm")
        XCTAssertEqual(alpha(inkAlpha, 25, 25), 255, "premise: the artist's ink covers the crossing")
        XCTAssertEqual(alpha(inkAlpha, 15, 15), 0, "premise: and not the ghost's own arm")

        guard let clip = OnionSkinClip.mask(layerMask: nil, subtracting: ink, size: size) else {
            return XCTFail("Behind must produce a clip")
        }
        // Core Animation's alpha multiply, in CoreGraphics: `.destinationIn` is dst x src alpha,
        // which is what `CALayer.mask` does to the layer it is installed on.
        let seen = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { _ in
            ghost.draw(in: CGRect(origin: .zero, size: size))
            UIImage(cgImage: clip).draw(in: CGRect(origin: .zero, size: size),
                                        blendMode: .destinationIn, alpha: 1)
        }
        let seenAlpha = alphaGrid(of: seen)
        XCTAssertEqual(alpha(seenAlpha, 25, 25), 0,
                       "the ghost is gone where the artist's own drawing covers it — this is Behind")
        XCTAssertEqual(alpha(seenAlpha, 15, 15), alpha(ghostAlpha, 15, 15),
                       "and untouched everywhere else, at full strength")
    }

    // MARK: - The Behind clip's ink is named on the main actor and drawn off it

    /// **Resolving which cel Behind subtracts must not rasterize it**, which is the whole of the
    /// split `CanvasView.Coordinator` schedules its rebuild from.
    ///
    /// MEASURED on the owner's iPad 9 in Release, through `PlaybackProbe`'s edit mode: rendering
    /// this ink cost **21.5 ms a call at 2048² and 35.8 ms at 4096², twice per stroke commit and
    /// twice per undo press, worst case 110.6 ms** — all of it inside `updateUIView`, because the
    /// artist's own layer is exactly the thing an edit changes and so this memo misses by
    /// construction. It was the largest main-thread term in both stalls the owner reported feeling
    /// after lifting the brush.
    ///
    /// The counter is `VectorCanvas.reducedRasterizations` rather than a duration for this file's
    /// usual reason: *"the decision is free and the pixels are separate"* is a claim about the
    /// design, and it is countable exactly.
    func testResolvingTheBehindInkCostsNoRasterizeAndRenderingItCostsExactlyOne() {
        let manager = twoCelManager()
        manager.currentFrame = 8
        manager.onionSkin.placement = .behind
        // Half the canvas, so the reduced path is genuinely taken — at canvas size
        // `OnionSkinRasterCache` hands back the compositor's shared memo and counts nothing here.
        let size = CGSize(width: CanvasFixture.canvasSize.width / 2,
                          height: CanvasFixture.canvasSize.height / 2)
        guard let canvas = manager.layers[0].cels[1].vector else {
            return XCTFail("premise: the cel at frame 8 has a vector tier")
        }

        let before = canvas.reducedRasterizations
        guard let request = manager.onionSkinInkRequest(at: size) else {
            return XCTFail("premise: Behind on a layer with ink resolves a request")
        }
        XCTAssertEqual(canvas.reducedRasterizations, before,
                       "resolving which cel to cut from must not draw it")

        _ = request.render()
        XCTAssertEqual(canvas.reducedRasterizations, before + 1,
                       "rendering it draws exactly once")
        // Two memos stand behind this one and either satisfies it — `OnionSkinRasterCache`'s
        // dictionary and `VectorCanvas.reducedRender`'s own. MEASURED with the first disabled: this
        // assertion still holds and the two tests below it go red instead, which is the honest
        // reading — the claim here is that a repeat costs no *walk*, not which store served it.
        _ = request.render()
        XCTAssertEqual(canvas.reducedRasterizations, before + 1,
                       "and a second render of the same request re-walks nothing")
    }

    /// **The key is what says whether a rebuild is needed, so it has to move when the ink does and
    /// stay put when it does not.** A key that never moved would freeze the cut at whatever the
    /// first stroke made; one that always moved would rebuild the ghost off a background queue on
    /// every SwiftUI pass forever.
    func testTheBehindInkKeyMovesWithTheDrawingAndNotOtherwise() {
        let manager = twoCelManager()
        manager.currentFrame = 8
        manager.onionSkin.placement = .behind
        let size = CGSize(width: CanvasFixture.canvasSize.width / 2,
                          height: CanvasFixture.canvasSize.height / 2)

        guard let first = manager.onionSkinInkRequest(at: size)?.key,
              let second = manager.onionSkinInkRequest(at: size)?.key else {
            return XCTFail("premise: Behind on a layer with ink resolves a request")
        }
        XCTAssertEqual(first, second, "nothing changed, so nothing may be rebuilt")

        manager.layers[0].cels[1].vector?.addStroke(opaqueRedStroke())
        guard let afterDrawing = manager.onionSkinInkRequest(at: size)?.key else {
            return XCTFail("still Behind, still ink")
        }
        XCTAssertNotEqual(first, afterDrawing, "a stroke changes what the ghost is cut by")

        guard let atAnotherSize = manager.onionSkinInkRequest(
            at: CGSize(width: size.width / 2, height: size.height / 2))?.key else {
            return XCTFail("still Behind, still ink")
        }
        XCTAssertNotEqual(afterDrawing, atAnotherSize,
                          "the resolution picker changes the picture the cut is made at")

        manager.onionSkin.placement = .inFront
        XCTAssertNil(manager.onionSkinInkRequest(at: size),
                     "In Front subtracts nothing, so there is nothing to resolve or to render")
    }

    // MARK: - Playback hides it (the owner's ruling, 2026-09-09)
    //
    // > *"Hide it during playback"*
    //
    // Ghosts drawn over a playing animation are clutter rather than reference, and every one of them
    // is a skin-sized composite on a background core that is already baking the next frame —
    // MEASURED on the owner's iPad 9 at 2048² through `PlaybackProbe`: `onionComposite` 37.6 ms and
    // `onionInk` 31.0 ms per operation, off the main thread since §17 but not free.

    /// **The ruling, at one frame, with `isPlaying` as the only thing that differs between the three
    /// readings.**
    ///
    /// The playhead is put back to frame 8 after `play()` — which moves it to the playback entry
    /// frame — precisely so that this test is about playback being *engaged* and not about where the
    /// playhead ended up. The first assertion is the premise: there really is a ghost at frame 8 to
    /// hide, so the empty answer in the middle is a refusal rather than a document with nothing in it.
    func testEngagingPlaybackHidesTheOnionSkinAndStoppingItBringsItBack() throws {
        let manager = twoCelManager()
        try assertCelsAreDistinguishable(manager)
        manager.currentFrame = 8
        let source = OnionSkinSettingsSource()

        let atRest = try XCTUnwrap(source.visibleFrames(for: manager))
        XCTAssertEqual(atRest.count, 1,
                       "the fixture shows \(atRest.count) skins at rest where one was wanted — with "
                       + "nothing to hide, the assertion below could not fail")

        manager.play()
        manager.currentFrame = 8
        XCTAssertTrue(manager.isPlaying,
                      "`play()` did not engage playback, so the next assertion is about a stopped "
                      + "document and proves nothing")
        XCTAssertTrue(try XCTUnwrap(source.visibleFrames(for: manager)).isEmpty,
                      "the onion skin still resolved to \(source.visibleFrames(for: manager)?.count ?? -1) "
                      + "skin(s) while the animation was playing — the owner asked for it hidden, and "
                      + "each one is a skin-sized composite drawn over the frames they are watching")

        manager.stopPlayback()
        XCTAssertEqual(manager.currentFrame, 8,
                       "stopping playback moved the playhead, so the reading below is at a different "
                       + "frame from the one at rest and the comparison is not like for like")
        XCTAssertEqual(try XCTUnwrap(source.visibleFrames(for: manager)).count, atRest.count,
                       "the onion skin did not come back when playback stopped: the ghosts are "
                       + "supposed to disappear on play and return on stop, not disappear for good")
    }

    /// **The rule is on the protocol, so a source that has never heard of playback obeys it.**
    ///
    /// This is the structural claim rather than a second copy of the one above: `visibleFrames` is a
    /// protocol extension, and a source written next year gets the ruling for free. `AlwaysOneSkin`
    /// answers unconditionally, so if the guard were moved into the two shipped conformances instead
    /// this test would go red while the app still looked right — which is exactly what it is for.
    func testAnySourceIsHiddenByPlayback() throws {
        let manager = twoCelManager()
        manager.currentFrame = 8
        let source = AlwaysOneSkin()

        XCTAssertEqual(try XCTUnwrap(source.visibleFrames(for: manager)).count, 1,
                       "the stub source answers one skin unconditionally; if it does not, nothing "
                       + "below is measuring the protocol")

        manager.play()
        XCTAssertTrue(try XCTUnwrap(source.visibleFrames(for: manager)).isEmpty,
                      "a source that knows nothing about playback still drew a skin while the "
                      + "animation was playing, so the rule is not on the protocol")

        manager.stopPlayback()
        XCTAssertEqual(try XCTUnwrap(source.visibleFrames(for: manager)).count, 1,
                       "the stub source stayed hidden after playback stopped")
    }

    /// **The artist's own toggle still wins, and playback is a second reason rather than a
    /// replacement for the first.** Without this, a `showsOnionSkin` that read only `isPlaying`
    /// would pass every assertion above while ignoring the button in the timeline.
    func testTurningTheOnionSkinOffStillHidesItWhileStopped() throws {
        let manager = twoCelManager()
        manager.currentFrame = 8
        let source = OnionSkinSettingsSource()

        XCTAssertFalse(manager.isPlaying, "the fixture is not stopped, so this says nothing about "
                       + "the toggle")
        manager.isOnionSkinEnabled = false

        XCTAssertTrue(try XCTUnwrap(source.visibleFrames(for: manager)).isEmpty,
                      "the onion skin drew with the artist's own toggle off")
    }

    /// Answers one skin whatever it is handed — a source that has never heard of playback, used by
    /// `testAnySourceIsHiddenByPlayback` to hold the rule against the protocol rather than against
    /// the two conformances that ship.
    private struct AlwaysOneSkin: OnionSkinSource {
        func frames(for manager: CanvasManager) -> [OnionSkinFrame]? {
            [OnionSkinFrame(image: UIImage(), opacity: 1, tint: nil)]
        }
    }
}
