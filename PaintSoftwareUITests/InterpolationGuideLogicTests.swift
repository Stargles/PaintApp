import XCTest
import UIKit
import CoreGraphics

/// **Interpolation guides in the app** (TODO 40 step 6, docs/INTERPOLATION_V2.md §12 R4): one stroke drawn
/// from the object in key A to where it lands sets its path and, by the pen's speed, its easing.
///
/// The engine's half (attachment by geometry, the after-solve offset) is `InbetweenEngineLogicTests`'. This
/// file pins the app's: a guide drawn at the playhead belongs to that in-between's span, every in-between
/// of the span follows it, it is one undo step, it is saved with the document, and every path that draws
/// an in-between (the cached span, the evaluator's own build) reads it.
///
/// The scene is `InbetweenBenchScenes`' ball — the drawing `InterpolationGuideUITests` guides on screen —
/// on a 1024² canvas: keys at cels 0 and 2 of one vector layer, the in-between generated on cel 1.
@MainActor
final class InterpolationGuideLogicTests: XCTestCase {

    private static let size = CGSize(width: 1024, height: 1024)
    /// How near the guide the ball's middle must be: 2 % of the canvas. The engine holds the centre of the
    /// piece's matched samples on the guide and the ball still squashes from the keys, so its box's middle
    /// strays a little (`InbetweenEngineLogicTests` allows 6 px on a 400 px drawing); the guide moves it
    /// over 100 px off the straight path, so this cannot pass for an unguided ball.
    private static let nearGuide: CGFloat = 20

    // MARK: - Fixtures

    private func manager() -> CanvasManager {
        let manager = CanvasManager()
        manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
        manager.canvasSize = Self.size
        manager.streamCoordinator.startsClients = false
        manager.addVectorLayer()
        return manager
    }

    /// The ball's two keys on cels 0 and 2, the in-between Generated onto cel 1 at `t`, landed, with the
    /// playhead on it and the manager in interpolate mode.
    @discardableResult
    private func generatedBall(_ manager: CanvasManager, t: CGFloat = 0.5) throws -> [Cel] {
        let layer = manager.currentLayerIndex
        let cels = (0..<3).map { i in
            Cel(id: UUID(), startFrame: i * 4, frameCount: 4, raster: .empty(size: Self.size), vector: .empty(size: Self.size))
        }
        manager.layers[layer].cels = cels
        let keys = try XCTUnwrap(InbetweenBenchScenes.keys("ball", canvas: Self.size))
        for (cel, strokes) in zip([cels[0], cels[2]], keys) {
            for points in strokes { cel.vector?.addStroke(stroke(points)) }
        }
        manager.enterInterpolateMode()
        for cel in [cels[0], cels[2]] {
            manager.toggleInterpolationReference(celID: cel.id, inLayer: manager.layers[layer].id)
        }
        XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: layer, celIndex: 1))
        manager.layers[layer].cels[1].interpolation?.t = t
        manager.currentFrame = 4
        XCTAssertTrue(manager.settleInbetweens(), "the span landed")
        return manager.layers[layer].cels
    }

    private func stroke(_ points: [CGPoint]) -> VectorStroke {
        VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                     size: 6, opacity: 1,
                     samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) }, channels: .pressureOnly))
    }

    private var guidePoints: [CGPoint] { InbetweenBenchScenes.ballGuide(canvas: Self.size) }

    /// The guide drawn at an even pace: each point a fixed time after the last per unit of length.
    private var evenTimes: [CGFloat] { Inbetween.cumulativeArc(guidePoints).map { $0 / 400 } }

    /// Draws the guide as the canvas hands one over (absolute stylus timestamps) and waits for the span.
    private func drawGuide(_ manager: CanvasManager, times: [CGFloat]? = nil) {
        XCTAssertTrue(manager.recordGuide(points: guidePoints, times: (times ?? evenTimes).map { $0 + 5000 }))
        XCTAssertTrue(manager.settleInbetweens(), "the guided span landed")
    }

    /// Where the in-between draws the ball at `t` — the middle of key A's outline's box, placed — and the
    /// ground's points, from what the canvas draws (the recipe's spans, as `derivedCelContent` reads them).
    private func ball(_ manager: CanvasManager, celIndex: Int = 1, layer: Int? = nil,
                      at t: CGFloat? = nil, spans: [InbetweenSpan?]? = nil,
                      guides: [[Inbetween.Guide]] = []) throws -> (centre: CGPoint, ground: [CGPoint]) {
        let layer = layer ?? manager.currentLayerIndex
        let recipe = try XCTUnwrap(manager.layers[layer].cels[celIndex].interpolation)
        let ready = spans ?? manager.inbetweenSpans(of: recipe).spans
        let evaluation = try XCTUnwrap(InterpolationEvaluator.evaluate(
            recipe: recipe, at: t ?? recipe.t, content: manager.interpolationContentProvider, spans: ready, guides: guides))
        let outline = try XCTUnwrap(evaluation.ink[0].element.stroke).samples.positions
        let ground = try XCTUnwrap(evaluation.ink[2].element.stroke).samples.positions
        let box = Inbetween.bounds(outline)
        return (CGPoint(x: box.midX, y: box.midY), ground)
    }

    /// Where the ball's centre belongs `f` of the way along the guide: the guide's point there, its ends
    /// snapped to the ball's own centres in the two keys (`GuideAttachment.offset`).
    private func onGuide(_ f: CGFloat) -> CGPoint {
        let p = guidePoints, arc = Inbetween.cumulativeArc(p)
        let a = InbetweenBenchScenes.ballCentre(0, canvas: Self.size)
        let c = InbetweenBenchScenes.ballCentre(1, canvas: Self.size)
        return Inbetween.point(on: p, arc: arc, at: f * arc.last!) + Inbetween.lerp(a - p[0], c - p[p.count - 1], f)
    }

    /// How far along the guide (0…1 of its length) the point on it nearest `q` is.
    private func fractionAlongGuide(_ q: CGPoint) -> CGFloat {
        let fine = Inbetween.resample(guidePoints, step: 1), arc = Inbetween.cumulativeArc(fine)
        let i = fine.indices.min { Inbetween.dist(fine[$0], q) < Inbetween.dist(fine[$1], q) }!
        return arc[i] / arc.last!
    }

    // MARK: - Drawing one

    /// A guide drawn at the playhead belongs to its in-between's span (the two keys either side), lands
    /// as one undo step, and is a different picture: the in-between's identity names it.
    func testAGuideDrawnAtTheInBetweenBelongsToItsSpanAsOneUndoStep() throws {
        let manager = manager()
        let cels = try generatedBall(manager)
        let layerID = manager.layers[manager.currentLayerIndex].id
        let before = try XCTUnwrap(manager.derivedCelContent(for: cels[1], atFrame: 4)).identity
        let steps = manager.history.undoStack.count

        drawGuide(manager)

        let guide = try XCTUnwrap(manager.interpolationGuides.first)
        XCTAssertEqual(manager.interpolationGuides.count, 1)
        XCTAssertEqual(guide.keyA, [CelRef(layerID: layerID, celID: cels[0].id)])
        XCTAssertEqual(guide.keyC, [CelRef(layerID: layerID, celID: cels[2].id)])
        XCTAssertEqual(guide.points, guidePoints)
        XCTAssertEqual(guide.times.first, 0, "times are kept from the first point")
        XCTAssertEqual(guide.times.last ?? 0, evenTimes.last!, accuracy: 1e-3)
        XCTAssertEqual(manager.guidesAtPlayhead.map(\.id), [guide.id], "the canvas draws it")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1)
        XCTAssertEqual(manager.history.undoStack.last?.label, .drawGuide)
        let after = try XCTUnwrap(manager.derivedCelContent(for: manager.layers[manager.currentLayerIndex].cels[1], atFrame: 4))
        XCTAssertNotEqual(after.identity, before, "a guided in-between is a different picture")
        XCTAssertFalse(after.isProvisional, "the guided span landed")

        manager.undo()
        XCTAssertTrue(manager.interpolationGuides.isEmpty, "Undo takes the guide back")
        XCTAssertTrue(manager.guidesAtPlayhead.isEmpty)
        manager.redo()
        XCTAssertEqual(manager.interpolationGuides, [guide], "Redo puts the same guide back")
    }

    /// Nothing to guide, nothing written: no in-between at the playhead, or a dot.
    func testAGuideIsRefusedWithNoInBetweenAtThePlayheadOrNoLength() throws {
        let manager = manager()
        try generatedBall(manager)
        XCTAssertFalse(manager.recordGuide(points: [guidePoints[0], guidePoints[0]], times: [0, 0.1]), "a dot is no path")
        manager.currentFrame = 0
        XCTAssertNil(manager.guideSpanAtPlayhead, "key A is not an in-between")
        XCTAssertFalse(manager.recordGuide(points: guidePoints, times: evenTimes))
        XCTAssertTrue(manager.interpolationGuides.isEmpty)
    }

    // MARK: - What it does

    /// **The in-between follows its guide**: the ball's centre is on the arc (snapped at its ends), half
    /// way along it at `t` 0.5 for an even pen, nowhere near the straight path it took before; the ground,
    /// which the guide does not hold, does not move.
    func testTheInBetweenFollowsItsGuide() throws {
        let manager = manager()
        try generatedBall(manager)
        let plain = try ball(manager)
        let straight = InbetweenBenchScenes.ballCentre(0.5, canvas: Self.size)
        XCTAssertLessThan(Inbetween.dist(plain.centre, straight), 15, "PREMISE: unguided, the ball goes straight")

        drawGuide(manager)

        for t in [0.25, 0.5, 0.75] as [CGFloat] {
            let guided = try ball(manager, at: t)
            let f = Inbetween.Guide(points: guidePoints, times: evenTimes).arcFraction(at: t)
            XCTAssertLessThan(Inbetween.dist(guided.centre, onGuide(f)), Self.nearGuide, "the ball is on its guide at \(t)")
            XCTAssertEqual(guided.ground, plain.ground, "the ground does not move")
        }
        let half = try ball(manager)
        XCTAssertGreaterThan(Inbetween.dist(half.centre, straight), 100, "the guide moved the ball off the straight path")
        XCTAssertEqual(fractionAlongGuide(half.centre), 0.5, accuracy: 0.06, "an even pen: half way at half time")
    }

    /// **The pen's speed is the easing**: the same arc drawn slowly at its start keeps the ball near the
    /// start at half time; drawn slowly at its end, near the end.
    func testThePenSpeedIsTheEasing() throws {
        let arc = Inbetween.cumulativeArc(guidePoints), length = arc.last!
        for (times, expected, name) in [
            (arc.map { ($0 / length).squareRoot() }, 0.25, "slow at the start"),
            (arc.map { ($0 / length) * ($0 / length) }, 0.71, "slow at the end"),
        ] as [([CGFloat], CGFloat, String)] {
            let manager = manager()
            try generatedBall(manager)
            drawGuide(manager, times: times)
            XCTAssertEqual(fractionAlongGuide(try ball(manager).centre), expected, accuracy: 0.07, name)
        }
    }

    /// The guide is the span's: a second in-between of the same two keys, on another layer and at another
    /// `t`, follows it too — easing by pen speed only means something across several frames.
    func testEveryInBetweenOfTheSpanFollowsTheGuide() throws {
        let manager = manager()
        try generatedBall(manager)
        let keysLayer = manager.currentLayerIndex
        manager.addVectorLayer()
        let other = manager.currentLayerIndex
        manager.layers[other].cels = [Cel(id: UUID(), startFrame: 0, frameCount: 12, raster: .empty(size: Self.size),
                                          vector: .empty(size: Self.size))]
        XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: other, celIndex: 0))
        manager.layers[other].cels[0].interpolation?.t = 0.25
        XCTAssertTrue(manager.settleInbetweens())
        manager.currentLayerIndex = keysLayer

        drawGuide(manager)

        let f = Inbetween.Guide(points: guidePoints, times: evenTimes).arcFraction(at: 0.25)
        let second = try ball(manager, celIndex: 0, layer: other)
        XCTAssertLessThan(Inbetween.dist(second.centre, onGuide(f)), Self.nearGuide, "the other in-between of the span is on the guide")
    }

    /// The evaluator's own build — a full render asked for before the span has landed, or a Commit's —
    /// reads the guides it is handed, so no path draws an in-between without its guide.
    func testTheEvaluatorsOwnBuildFollowsTheGuide() throws {
        let manager = manager()
        try generatedBall(manager)
        let guide = Inbetween.Guide(points: guidePoints, times: evenTimes)
        let built = try ball(manager, spans: [nil], guides: [[guide]])
        XCTAssertLessThan(Inbetween.dist(built.centre, onGuide(0.5)), Self.nearGuide)
        let unguided = try ball(manager, spans: [nil])
        XCTAssertGreaterThan(Inbetween.dist(built.centre, unguided.centre), 100)
    }

    /// Commit bakes the guided frame.
    func testCommitBakesTheGuidedFrame() throws {
        let manager = manager()
        try generatedBall(manager)
        drawGuide(manager)
        XCTAssertNil(manager.commitInterpolation(layerIndex: manager.currentLayerIndex, celIndex: 1))
        XCTAssertTrue(manager.settleInbetweens(), "the commit landed")
        let cel = manager.layers[manager.currentLayerIndex].cels[1]
        XCTAssertNil(cel.interpolation, "PREMISE: committed")
        // The ball is every baked point above the ground (its pieces may be split by the hand-over wipe);
        // its box's middle is its centre.
        let groundY = InbetweenBenchScenes.ball(at: 0, canvas: Self.size)[2][0].y
        let ink = (cel.vector?.elements ?? []).compactMap(\.stroke).flatMap { $0.samples.positions }.filter { $0.y < groundY - 10 }
        let box = Inbetween.bounds(ink)
        XCTAssertLessThan(Inbetween.dist(CGPoint(x: box.midX, y: box.midY), onGuide(0.5)), Self.nearGuide, "the baked ball is on the guide")
    }

    // MARK: - Clearing, the toggle

    /// Clear Guides drops the playhead's span's guides as one step, and only those.
    func testClearGuidesDropsOnlyThisSpansGuidesAsOneUndoStep() throws {
        let manager = manager()
        try generatedBall(manager)
        drawGuide(manager)
        let elsewhere = InterpolationGuide(keyA: [CelRef(layerID: UUID(), celID: UUID())], keyC: [CelRef(layerID: UUID(), celID: UUID())],
                                           points: guidePoints, times: evenTimes)
        manager.interpolationGuides.append(elsewhere)
        let mine = manager.interpolationGuides[0]

        manager.clearGuidesAtPlayhead()

        XCTAssertEqual(manager.interpolationGuides, [elsewhere])
        XCTAssertEqual(manager.history.undoStack.last?.label, .clearGuides)
        XCTAssertTrue(manager.settleInbetweens())
        XCTAssertGreaterThan(Inbetween.dist(try ball(manager).centre, onGuide(0.5)), 100, "the ball goes straight again")
        manager.undo()
        XCTAssertEqual(manager.interpolationGuides, [mine, elsewhere])
    }

    /// The Guide toggle: armed, a tool that does not draw on the canvas gives way to the pen; leaving the
    /// mode disarms it, so a later stroke is never silently a guide.
    func testTheGuideToggleArmsThePenAndLeavingTheModeDisarmsIt() throws {
        let manager = manager()
        try generatedBall(manager)
        manager.selectedTool = .fill
        manager.toggleDrawingGuide()
        XCTAssertTrue(manager.isDrawingGuide)
        XCTAssertEqual(manager.selectedTool, .pen)
        manager.currentFrame = 0
        XCTAssertFalse(manager.isDrawingGuide, "on a key drawing the pen draws ink")
        manager.currentFrame = 4
        XCTAssertTrue(manager.isDrawingGuide, "back on the in-between Path draws guides again")
        manager.toggleDrawingGuide()
        XCTAssertFalse(manager.isDrawingGuide)
        manager.selectedTool = .eraser
        manager.toggleDrawingGuide()
        XCTAssertEqual(manager.selectedTool, .eraser, "a tool that draws is kept")
        manager.selectedTool = .eraser
        XCTAssertFalse(manager.isDrawingGuide, "picking the same eraser hands it the next stroke")
        manager.toggleDrawingGuide()
        manager.selectedTool = .fill
        XCTAssertFalse(manager.isDrawingGuide, "picking a different tool also leaves Path")
        manager.toggleDrawingGuide()
        manager.exitInterpolateMode()
        XCTAssertFalse(manager.isDrawingGuide)
    }

    // MARK: - Saved with the document

    /// Saved and opened again, the guide is the same and the in-between still follows it.
    func testAGuideIsSavedWithTheDocument() throws {
        let manager = manager()
        try generatedBall(manager)
        drawGuide(manager)
        let url = ProjectStore.createNewProjectURL(name: "Guide round trip")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = expectation(description: "saved")
        ProjectStore.save(manager, to: url) { _ in saved.fulfill() }
        wait(for: [saved], timeout: 30)

        let reopened = try XCTUnwrap(ProjectStore.load(from: url))
        XCTAssertEqual(reopened.interpolationGuides, manager.interpolationGuides)
        reopened.streamCoordinator.startsClients = false
        let layer = try XCTUnwrap(reopened.layers.firstIndex { $0.cels.count == 3 })
        reopened.currentLayerIndex = layer
        let recipe = try XCTUnwrap(reopened.layers[layer].cels[1].interpolation)
        _ = reopened.inbetweenSpans(of: recipe, jobClass: .answer)
        XCTAssertTrue(reopened.settleInbetweens())
        XCTAssertLessThan(Inbetween.dist(try ball(reopened, layer: layer).centre, onGuide(0.5)), Self.nearGuide)
    }

    /// No guides, no key: a document without them writes nothing, and one without the key opens empty.
    func testAManifestWithoutGuidesOmitsTheKeyAndOpensEmpty() throws {
        let manifest = ProjectManifest(id: UUID(), name: "x", canvasWidth: 1, canvasHeight: 1, fps: 12, layers: [], modifiedAt: Date())
        let json = try XCTUnwrap(String(data: try JSONEncoder().encode(manifest), encoding: .utf8))
        XCTAssertFalse(json.contains("interpolationGuides"))
        XCTAssertTrue(try JSONDecoder().decode(ProjectManifest.self, from: Data(json.utf8)).interpolationGuides.isEmpty)
        var guided = manifest
        guided.interpolationGuides = [InterpolationGuide(keyA: [], keyC: [], points: guidePoints, times: evenTimes)]
        XCTAssertEqual(try JSONDecoder().decode(ProjectManifest.self, from: try JSONEncoder().encode(guided)).interpolationGuides,
                       guided.interpolationGuides)
    }
}
