import XCTest
import CoreGraphics

/// TODO item (79) — the log curve (`BrushSizeCurve`) and the percentage-of-canvas conversion
/// (`CanvasManager+BrushSize.swift`) that sit between the side toolbar's slider and `brushSize`.
///
/// Plain `XCTestCase` methods, no `XCUIApplication` — see `CanvasManagerTestSupport.swift` for why
/// `CanvasManager` and its sibling model files compile a second time into this target rather than
/// through `@testable import`.
final class BrushSizePercentLogicTests: XCTestCase {

    // MARK: - BrushSizeCurve, in isolation

    /// The shorter sides the floor is checked on: a small canvas, the owner's 5000², and the largest
    /// the app makes (16383).
    private let extents: [CGFloat] = [1024, 5000, 16383]

    /// **TODO (194): the slider's bottom is one canvas pixel on every canvas**, not a fraction of it.
    func testTheFloorOfTheSliderIsOneCanvasPixelOnEveryCanvas() {
        for extent in extents {
            let bottom = BrushSizeCurve(extent: extent).percent(forSliderPosition: 0) * Double(extent)
            XCTAssertEqual(bottom, 1, accuracy: 1e-9, "t == 0 is exactly one pixel on a \(extent)² canvas")
        }
    }

    func testTheTopOfTheSliderIsExactlyOneHundredPercent() {
        for extent in extents {
            let curve = BrushSizeCurve(extent: extent)
            XCTAssertEqual(curve.percent(forSliderPosition: 1), 1.0, accuracy: 1e-12,
                           "t == 1 is TODO (79)'s definition of 100% — the canvas's shorter side")
        }
        XCTAssertEqual(BrushSizeCurve.maxPercent, 1.0, "…and that is what maxPercent documents")
    }

    /// The owner's own formula from the brief, `size = min · (max/min)^t`, spot-checked at the
    /// midpoint rather than trusted from the endpoints alone: a linear map also hits the two ends
    /// right and this is the assertion that would catch one substituted in by mistake.
    func testTheMidpointIsTheGeometricMeanNotTheArithmeticOne() {
        let curve = BrushSizeCurve(extent: 5000)
        let mid = curve.percent(forSliderPosition: 0.5)
        let geometricMean = (curve.minPercent * BrushSizeCurve.maxPercent).squareRoot()
        let arithmeticMean = (curve.minPercent + BrushSizeCurve.maxPercent) / 2
        XCTAssertEqual(mid, geometricMean, accuracy: 1e-9)
        XCTAssertGreaterThan(abs(mid - arithmeticMean), 0.1,
                             "PREMISE: geometric and arithmetic mean must actually differ here, or "
                             + "this test cannot tell a log curve from a linear one")
    }

    /// **This is the whole of what "offer finer control on smaller brushes" means, made concrete.**
    /// A log curve spends equal slider *distance* on equal size *ratios* — so the bottom half of the
    /// slider's travel (t: 0...0.5) covers a far narrower absolute range than the top half, and it is
    /// that lopsidedness the owner asked for, not merely "the curve is not a straight line."
    func testEqualStepsNearTheFloorCoverLessAbsoluteRangeThanEqualStepsNearTheCeiling() {
        let curve = BrushSizeCurve(extent: 5000)
        let low = curve.percent(forSliderPosition: 0.5) - curve.percent(forSliderPosition: 0.0)
        let high = curve.percent(forSliderPosition: 1.0) - curve.percent(forSliderPosition: 0.5)
        XCTAssertLessThan(low, high, "the first half of the drag must be the fine-control half")
    }

    func testPercentIsMonotonicallyIncreasingInSliderPosition() {
        for extent in extents {
            let curve = BrushSizeCurve(extent: extent)
            var previous = curve.percent(forSliderPosition: 0)
            for step in stride(from: 0.05, through: 1.0, by: 0.05) {
                let next = curve.percent(forSliderPosition: step)
                XCTAssertGreaterThan(next, previous, "dragging up must never make the brush smaller (\(extent)²)")
                previous = next
            }
        }
    }

    func testSliderPositionIsTheExactInverseOfPercentAcrossTheWholeRange() {
        for extent in extents {
            let curve = BrushSizeCurve(extent: extent)
            for t in stride(from: 0.0, through: 1.0, by: 0.1) {
                let roundTripped = curve.sliderPosition(forPercent: curve.percent(forSliderPosition: t))
                XCTAssertEqual(roundTripped, t, accuracy: 1e-9, "t = \(t) did not round-trip on \(extent)²")
            }
        }
    }

    func testPositionsOutsideZeroToOneClampRatherThanExtrapolate() {
        let curve = BrushSizeCurve(extent: 5000)
        XCTAssertEqual(curve.percent(forSliderPosition: -5), curve.minPercent, accuracy: 1e-12)
        XCTAssertEqual(curve.percent(forSliderPosition: 5), BrushSizeCurve.maxPercent, accuracy: 1e-12)
    }

    /// A `brushSize` set from outside the slider (a preset, a persisted document) can be smaller than
    /// the floor or larger than the ceiling; the slider still has to report *some* position for it
    /// rather than crash `log` on a non-positive ratio.
    func testPercentBelowTheFloorOrAboveTheCeilingClampsToAValidSliderPosition() {
        let curve = BrushSizeCurve(extent: 5000)
        XCTAssertEqual(curve.sliderPosition(forPercent: 0.0), 0, accuracy: 1e-12)
        XCTAssertEqual(curve.sliderPosition(forPercent: -1), 0, accuracy: 1e-12)
        XCTAssertEqual(curve.sliderPosition(forPercent: 50), 1, accuracy: 1e-12)
    }

    /// A canvas no larger than the floor has no range: the slider rests at the bottom instead of
    /// dividing by `log(1)`. Also what `brushSizeReferenceExtent`'s no-document fallback of 1 reaches.
    func testACanvasNoLargerThanTheFloorHasASinglePositionAndNoNaN() {
        for extent: CGFloat in [1, 0.5] {
            let curve = BrushSizeCurve(extent: extent)
            XCTAssertEqual(curve.minPercent, 1, "one size, the whole canvas")
            XCTAssertEqual(curve.sliderPosition(forPercent: 1), 0)
            XCTAssertEqual(curve.percent(forSliderPosition: 0.7), 1, accuracy: 1e-12)
        }
    }

    // MARK: - CanvasManager+BrushSize: percent is relative to the *artwork*, not the padded buffer

    func testReferenceExtentIsTheShorterSideOfTheArtworkNotTheLongerOne() {
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 200, height: 100)
        XCTAssertEqual(manager.brushSizeReferenceExtent, 100, "100% is the shorter side — the brief's own definition")
    }

    /// Padding is a blank working margin the artist added with a separate control (Actions →
    /// Canvas Padding) — it is not part of "the canvas" a brush's percentage is measured against, or
    /// dragging that one slider would silently relabel every brush's size.
    func testReferenceExtentExcludesCanvasPaddingUsingTheArtworkRectInstead() {
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 300, height: 300)
        manager.canvasPadding = 100
        XCTAssertEqual(manager.artworkSize, CGSize(width: 100, height: 100), "PREMISE: 300 inset by 100 a side")
        XCTAssertEqual(manager.brushSizeReferenceExtent, 100,
                       "the reference extent must track the artwork rect, not the padded canvasSize")
    }

    func testBrushSizePercentIsBrushSizeOverTheReferenceExtent() {
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 200, height: 200)
        manager.toolProfiles.brush.size = 40
        XCTAssertEqual(manager.sizePercent(of: .brush), 0.2, accuracy: 1e-9)
    }

    /// **The persistence decision, pinned as behaviour.** `brushSize` stays in canvas points — the
    /// same 40pt preset reads as two different percentages on two different canvases, and neither
    /// number is "wrong": the *stroke* is identical (40pt wide) on both, which is what a portable
    /// brush preset promises. If this test ever required `brushSizePercent` to be equal across the
    /// two managers, that would mean `brushSize` had silently become a percentage store instead.
    func testTheSameStoredBrushSizeReadsAsDifferentPercentagesOnDifferentCanvases() {
        let small = CanvasFixture.manager()
        small.canvasSize = CGSize(width: 100, height: 100)
        small.toolProfiles.brush.size = 20

        let large = CanvasFixture.manager()
        large.canvasSize = CGSize(width: 2000, height: 2000)
        large.toolProfiles.brush.size = 20

        XCTAssertEqual(small.toolProfiles.brush.size, large.toolProfiles.brush.size, "the absolute stroke width is unchanged…")
        XCTAssertNotEqual(small.sizePercent(of: .brush), large.sizePercent(of: .brush),
                          "…which is exactly why the same points value is a different percentage")
        XCTAssertEqual(small.sizePercent(of: .brush), 0.2, accuracy: 1e-9)
        XCTAssertEqual(large.sizePercent(of: .brush), 0.01, accuracy: 1e-9)
    }

    // MARK: - The slider position round-trips through brushSize

    func testDraggingTheSliderToTheTopSetsBrushSizeToTheFullReferenceExtent() {
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 400, height: 400)
        manager.setSizeSliderPosition(1.0, of: .brush)
        XCTAssertEqual(manager.toolProfiles.brush.size, 400, accuracy: 1e-6)
    }

    func testDraggingTheSliderToTheBottomSetsBrushSizeToOneCanvasPixelOnAnyCanvas() {
        for extent: CGFloat in [1024, 5000, 16383] {
            let manager = CanvasFixture.manager()
            manager.canvasSize = CGSize(width: extent, height: extent)
            manager.setSizeSliderPosition(0.0, of: .brush)
            XCTAssertEqual(manager.toolProfiles.brush.size, 1.0, accuracy: 1e-6, "one pixel on \(extent)²")
        }
    }

    func testReadingTheSliderPositionBackAfterSettingBrushSizeDirectlyRoundTrips() {
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 512, height: 512)
        manager.toolProfiles.brush.size = 51.2   // 10%

        let t = manager.sizeSliderPosition(of: .brush)
        manager.toolProfiles.brush.size = 0     // disturb it
        manager.setSizeSliderPosition(t, of: .brush)

        XCTAssertEqual(manager.toolProfiles.brush.size, 51.2, accuracy: 1e-6)
    }

    // MARK: - TODO (79)(a): the eraser goes through the same curve

    func testEraserSizePercentIsEraserSizeOverTheReferenceExtent() {
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 200, height: 200)
        manager.toolProfiles.eraser.size = 40
        XCTAssertEqual(manager.sizePercent(of: .eraser), 0.2, accuracy: 1e-9)
    }

    func testDraggingTheEraserSliderToTheTopSetsEraserSizeToTheFullReferenceExtent() {
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 400, height: 400)
        manager.setSizeSliderPosition(1.0, of: .eraser)
        XCTAssertEqual(manager.toolProfiles.eraser.size, 400, accuracy: 1e-6)
    }

    func testDraggingTheEraserSliderToTheBottomSetsEraserSizeToOneCanvasPixel() {
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 5000, height: 5000)
        manager.setSizeSliderPosition(0.0, of: .eraser)
        XCTAssertEqual(manager.toolProfiles.eraser.size, 1.0, accuracy: 1e-6, "one pixel on 5000²")
    }

    /// The slider bottom/top round-trip through the stored size exactly, on the big canvases too.
    func testTheSliderEndsRoundTripThroughTheStoredSizeOnBigCanvases() {
        for extent: CGFloat in [5000, 16383] {
            let manager = CanvasFixture.manager()
            manager.canvasSize = CGSize(width: extent, height: extent)
            for t in [0.0, 1.0] {
                manager.setSizeSliderPosition(t, of: .brush)
                XCTAssertEqual(manager.sizeSliderPosition(of: .brush), t, accuracy: 1e-9, "t = \(t) on \(extent)²")
            }
            XCTAssertEqual(manager.toolProfiles.brush.size, extent, accuracy: 1e-6, "the top is the shorter side")
        }
    }

    func testReadingTheEraserSliderPositionBackAfterSettingEraserSizeDirectlyRoundTrips() {
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 512, height: 512)
        manager.toolProfiles.eraser.size = 51.2   // 10%

        let t = manager.sizeSliderPosition(of: .eraser)
        manager.toolProfiles.eraser.size = 0     // disturb it
        manager.setSizeSliderPosition(t, of: .eraser)

        XCTAssertEqual(manager.toolProfiles.eraser.size, 51.2, accuracy: 1e-6)
    }

    /// **The eraser and the brush read the same curve independently** — dragging one slider's position
    /// to a given `t` must set the same percent-of-canvas the other slider would at that same `t`,
    /// since both now go through `BrushSizeCurve` and nothing else differs between the two tools' own
    /// size state.
    func testTheEraserAndTheBrushAgreeOnPercentAtTheSameSliderPosition() {
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 300, height: 300)
        manager.setSizeSliderPosition(0.37, of: .brush)
        manager.setSizeSliderPosition(0.37, of: .eraser)
        XCTAssertEqual(manager.sizePercent(of: .brush), manager.sizePercent(of: .eraser), accuracy: 1e-9)
    }

    // MARK: - TODO (194): a one-pixel stroke is actually laid down

    /// The slider's floor is only worth having if the stamper honours it: `BrushStamper` floors a dab
    /// at 0.5 wide and its spacing at 1 point, neither of which may swallow a one-pixel brush. A 100 pt
    /// line at the slider's bottom on the owner's 5000² and the largest canvas lays one-pixel dabs no
    /// more than a pixel apart — a continuous line.
    func testAStrokeAtTheSliderFloorLaysAContinuousOnePixelLine() {
        for extent: CGFloat in [5000, 16383] {
            let manager = CanvasFixture.manager()
            manager.canvasSize = CGSize(width: extent, height: extent)
            manager.setSizeSliderPosition(0, of: .brush)
            let target = BrushStamper.CollectingDabTarget()
            let line = StrokeSamples([VectorSample(x: 100, y: 200, pressure: 1),
                                      VectorSample(x: 200, y: 200, pressure: 1)], channels: .pressureOnly)
            BrushStamper.stampStroke(into: target, samples: line, brush: BrushLibrary.roundHard, color: .black,
                                     brushSize: manager.toolProfiles.brush.size, brushOpacity: 1,
                                     random: DabRandom(seed: 1))
            let dabs = target.dabs
            XCTAssertGreaterThanOrEqual(dabs.count, 100, "a dab for every pixel of the 100 pt line on \(extent)²")
            XCTAssertEqual(dabs.map { $0.radius * 2 }.min() ?? 0, 1, accuracy: 1e-6, "no dab is narrower than the brush")
            for (previous, next) in zip(dabs, dabs.dropFirst()) {
                XCTAssertLessThanOrEqual(hypot(next.center.x - previous.center.x, next.center.y - previous.center.y),
                                         previous.radius * 2 + 1e-6, "no gap in the line on \(extent)²")
            }
        }
    }
}
