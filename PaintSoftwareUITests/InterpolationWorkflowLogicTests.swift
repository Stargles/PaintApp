import XCTest
import UIKit
import CoreGraphics

/// Pure-logic tests for the interpolate-mode *workflow*.
///
/// The division of labour with `InterpolationRenderLogicTests` is deliberate: that file owns "does a
/// recipe produce the right pixels", this one owns "does the app build the right recipe, and let go
/// of it correctly". Everything here runs against a `CanvasManager` with no view and no simulator
/// gestures; the single XCUITest that drives the real gesture path lives in `TimelineAndUndoUITests`.
///
/// What is being pinned, in descending order of how expensive it is to discover later:
///
/// 1. **Mode entry never damages document content.** Entering and leaving interpolate mode is a
///    transient selection. A recipe already attached to a cel must survive it, or an artist loses
///    work by tapping the wrong button twice.
/// 2. **Generate attaches a recipe rather than baking a drawing.** An in-between is derived, never
///    stored. A test that only checked "the cel now looks right" would pass just as
///    happily for the baked implementation that makes note 1 impossible.
/// 3. **Undo is one step.** Both for Generate and for a whole slider drag.
final class InterpolationWorkflowLogicTests: XCTestCase {

    // MARK: - Fixtures

    private static let brush = TestBrushes.hardRound

    /// A manager with one raster layer (index 0, from `CanvasFixture`) and two vector layers at
    /// indices 1 and 2, each with a single cel spanning the scene.
    private func manager(vectorLayers: Int = 1) -> CanvasManager {
        let manager = CanvasFixture.manager(layerCount: 1)
        for _ in 0..<vectorLayers { manager.addVectorLayer() }
        return manager
    }

    private func stroke(_ points: [CGPoint], id: UUID = UUID()) -> VectorStroke {
        VectorStroke(id: id, brush: Self.brush,
                     color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                     size: 6, opacity: 1,
                     samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                            channels: .pressureOnly))
    }

    /// Splits a layer into three cels and draws a short bar into the first and the last, leaving the
    /// middle one empty — the shape the whole workflow is about.
    ///
    /// Assigns `cels` directly rather than calling `addCel`: `CanvasFixture.manager` gives each layer
    /// one cel spanning the whole scene, so every `addCel` inside it collides and returns false.
    @discardableResult
    private func threeCels(_ manager: CanvasManager, layerIndex: Int,
                           aOffset: CGFloat = 0, cOffset: CGFloat = 24) -> [Cel] {
        let size = manager.canvasSize ?? CanvasFixture.canvasSize
        let cels = (0..<3).map { i in
            Cel(id: UUID(), startFrame: i * 4, frameCount: 4, raster: .empty(size: size),
                vector: .empty(size: size))
        }
        manager.layers[layerIndex].cels = cels
        cels[0].vector?.addStroke(stroke([CGPoint(x: 10 + aOffset, y: 20),
                                          CGPoint(x: 30 + aOffset, y: 20),
                                          CGPoint(x: 30 + aOffset, y: 40)]))
        cels[2].vector?.addStroke(stroke([CGPoint(x: 10 + cOffset, y: 20),
                                          CGPoint(x: 30 + cOffset, y: 20),
                                          CGPoint(x: 30 + cOffset, y: 40)]))
        return cels
    }

    private func setReferences(_ manager: CanvasManager, layerIndex: Int, cels: [Cel]) {
        for cel in cels {
            manager.toggleInterpolationReference(celID: cel.id,
                                                 inLayer: manager.layers[layerIndex].id)
        }
    }

    // MARK: - Mode state

    func testEnteringInterpolateModeStartsWithNoReferences() {
        let manager = manager()
        manager.interpolationReferences = [CelRef(layerID: UUID(), celID: UUID())]
        manager.enterInterpolateMode()
        XCTAssertTrue(manager.isInterpolateMode)
        XCTAssertTrue(manager.interpolationReferences.isEmpty,
                      "Entering the mode starts a fresh selection rather than inheriting a stale one")
    }

    /// The property that makes the mode safe to leave: recipes are document content, the reference
    /// selection is not. An artist who taps the mode button off and on again must not find their
    /// in-betweens gone.
    func testLeavingInterpolateModeClearsTheSelectionButKeepsEveryRecipe() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1))
        XCTAssertNotNil(manager.layers[1].cels[1].interpolation, "Setup: the recipe attached")

        manager.exitInterpolateMode()

        XCTAssertFalse(manager.isInterpolateMode)
        XCTAssertTrue(manager.interpolationReferences.isEmpty)
        XCTAssertNotNil(manager.layers[1].cels[1].interpolation,
                        "Leaving the mode is not an edit — the recipe stays")
    }

    func testTogglingAReferenceTwiceRemovesIt() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        let layerID = manager.layers[1].id
        manager.toggleInterpolationReference(celID: cels[0].id, inLayer: layerID)
        XCTAssertTrue(manager.isInterpolationReference(celID: cels[0].id, inLayer: layerID))
        manager.toggleInterpolationReference(celID: cels[0].id, inLayer: layerID)
        XCTAssertFalse(manager.isInterpolationReference(celID: cels[0].id, inLayer: layerID))
        XCTAssertTrue(manager.interpolationReferences.isEmpty)
    }

    /// Requirement 5: lineart and flats are one keyframe, not two, so they warp through one lattice
    /// instead of drifting apart. Grouping is by start frame.
    func testCelsOnDifferentLayersStartingOnTheSameFrameAreOneKeyframe() {
        let manager = manager(vectorLayers: 2)
        let lineart = threeCels(manager, layerIndex: 1)
        let flats = threeCels(manager, layerIndex: 2)
        setReferences(manager, layerIndex: 1, cels: [lineart[0], lineart[2]])
        setReferences(manager, layerIndex: 2, cels: [flats[0], flats[2]])

        let keyframes = manager.interpolationKeyframes
        XCTAssertEqual(keyframes.count, 2, "Four flagged cels on two layers are two keyframes")
        XCTAssertEqual(keyframes.map(\.cels.count), [2, 2])
    }

    func testKeyframesComeOutInTimeOrderWhicheverOrderTheyWereFlagged() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        setReferences(manager, layerIndex: 1, cels: [cels[2], cels[0]])
        let keyframes = manager.interpolationKeyframes
        XCTAssertEqual(keyframes.count, 2)
        XCTAssertEqual(keyframes.first?.cels.first?.celID, cels[0].id,
                       "The earlier cel is the first reference even though it was flagged second")
    }

    // MARK: - Creating a recipe

    /// The load-bearing assertion of the whole workflow. Generate must attach a recipe and leave the
    /// cel's own display list alone: if it baked the frame instead, editing keyframe A could never
    /// update the in-between — the reason it is derived and not generated once.
    func testGenerateAttachesARecipeAndWritesNoContentIntoTheCel() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])

        XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1))

        let recipe = try XCTUnwrap(manager.layers[1].cels[1].interpolation)
        XCTAssertEqual(recipe.mode, .generate)
        XCTAssertEqual(recipe.references.count, 2)
        XCTAssertTrue(recipe.isWellFormed, "One binding, one lattice per reference")
        XCTAssertTrue(manager.layers[1].cels[1].vector?.elements.isEmpty ?? false,
                      "The in-between is derived, never stored — the cel's own display list stays empty")
    }

    func testAnEmptyReferenceStillProducesAnEvaluableRecipe() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        cels[2].vector?.elements = []
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])

        XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1))
        let recipe = try XCTUnwrap(manager.layers[1].cels[1].interpolation)
        XCTAssertTrue(recipe.isWellFormed,
                      "One keyframe with nothing in it is a fade, not a malformed recipe")
    }

    // MARK: - Refusals

    func testInterpolateRefusesWithFewerThanTwoKeyframes() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0]])
        XCTAssertEqual(manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1),
                       .notEnoughReferences)
        XCTAssertNil(manager.layers[1].cels[1].interpolation)
    }

    /// Deriving a cel from itself is a cycle, and the evaluator would read its own output as input.
    func testInterpolateRefusesWhenTheTargetIsItselfAReference() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        XCTAssertEqual(manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 0),
                       .targetIsAReference)
    }

    func testInterpolateRefusesOnARasterLayer() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        XCTAssertEqual(manager.interpolate(mode: .generate, layerIndex: 0, celIndex: 0),
                       .notAVectorLayer)
    }

    /// Reproject refuses out loud rather than quietly behaving like Generate: the two must never be
    /// conflated, and the way they would get conflated is Reproject inventing content when the cel
    /// has none.
    ///
    /// The empty in-between is precisely the frame Generate is for.
    func testReprojectRefusesRatherThanBehavingLikeGenerate() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        XCTAssertEqual(manager.interpolate(mode: .reproject, layerIndex: 1, celIndex: 1),
                       .nothingToReproject)
        XCTAssertNil(manager.layers[1].cels[1].interpolation)
    }

    // MARK: - Reproject

    /// A distinctly-shaped drawing of the artist's own in the middle cel. Deliberately *not* the same
    /// shape as either keyframe, so "the linework was preserved" is a claim the geometry can settle:
    /// nothing derived from A or C could produce these samples.
    @discardableResult
    private func drawSubject(into cel: Cel, at x: CGFloat = 60) -> VectorStroke {
        let s = stroke([CGPoint(x: x, y: 100), CGPoint(x: x + 18, y: 132),
                        CGPoint(x: x - 6, y: 150), CGPoint(x: x + 24, y: 168)])
        cel.vector?.addStroke(s)
        return s
    }

    private func reprojected(_ manager: CanvasManager, cels: [Cel]) -> InterpolationRecipe? {
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        XCTAssertNil(manager.interpolate(mode: .reproject, layerIndex: 1, celIndex: 1))
        // The drawing rides the keys' spans, built off the main thread like Generate's (TODO 40 step 5).
        XCTAssertTrue(manager.settleInbetweens(), "the span landed")
        return manager.layers[1].cels[1].interpolation
    }

    /// The whole point of Reproject: the drawing is the artist's, and only its *pose* moves.
    /// So the recipe records `.reproject`, and the cel keeps its own strokes —
    /// unlike Generate, whose in-between is derived and never stored.
    func testReprojectKeepsTheCelsOwnDrawingAndRecordsTheMode() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        let subject = drawSubject(into: cels[1])

        let recipe = try XCTUnwrap(reprojected(manager, cels: cels))

        XCTAssertEqual(recipe.mode, .reproject)
        XCTAssertTrue(recipe.isWellFormed)
        let kept = manager.layers[1].cels[1].vector?.elements.compactMap(\.stroke) ?? []
        XCTAssertEqual(kept.map(\.id), [subject.id],
                       "the artist's linework is never replaced — only reposed")
    }

    /// The evaluation is one set at full strength, not a cross-fade. Nothing is being derived from
    /// two keyframes, so there is no second set and nothing to blend against.
    func testAReprojectedFrameIsOneSetAtFullStrengthRatherThanACrossFade() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        _ = drawSubject(into: cels[1])
        let recipe = try XCTUnwrap(reprojected(manager, cels: cels))

        let half = try XCTUnwrap(InterpolationEvaluator.evaluate(
            recipe: recipe, at: 0.5, content: manager.interpolationContentProvider,
            subject: manager.layers[1].cels[1].vector?.elements ?? []))

        XCTAssertTrue(half.ink.allSatisfy { $0.opacity == [1] }, "every element at full strength")
        XCTAssertEqual(half.ink.count, 1, "a reprojection is the subject alone: no second key")
        XCTAssertEqual(half.ink.compactMap(\.element.stroke).count, 1)
    }

    /// **A screen stream is reference, and an in-between is a picture the document keeps**
    /// (STREAM.md §2.13): the evaluation drops a stream the subject carries, where it used to pass it
    /// through unwarped — and a stream passed through is a live picture baked into a derived frame
    /// that nothing ever refreshes. The stroke beside it is evaluated as it always was.
    func testAnEvaluationLeavesAScreenStreamOut() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        _ = drawSubject(into: cels[1])
        let recipe = try XCTUnwrap(reprojected(manager, cels: cels))
        let stream = VectorStreamElement(naturalSize: CGSize(width: 32, height: 18), host: "laptop", port: 47301,
                                         sourceLabel: "screen",
                                         transform: LayerTransform(position: CGPoint(x: 32, y: 32), scale: 1, rotation: 0))
        let subject = (manager.layers[1].cels[1].vector?.elements ?? []) + [.stream(stream)]

        let evaluated = try XCTUnwrap(InterpolationEvaluator.evaluate(
            recipe: recipe, at: 0.5, content: manager.interpolationContentProvider, subject: subject))

        XCTAssertEqual(evaluated.displayList.compactMap(\.stream).count, 0, "no stream in the in-between")
        XCTAssertEqual(evaluated.displayList.compactMap(\.stroke).count, 1, "and the drawing is evaluated as ever")
    }

    /// The claim the mechanism has to earn: sliding `t` **moves** the drawing, and it moves it the
    /// way the keyframes move. A's bar sits at x = 10…30 and C's at 34…54, so the motion is +24 in
    /// x; the subject is drawn elsewhere entirely and must ride that same motion rather than sit
    /// still or jump onto a keyframe's position.
    func testSlidingTMovesTheReprojectedDrawingAlongTheKeyframeMotion() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        _ = drawSubject(into: cels[1])
        let recipe = try XCTUnwrap(reprojected(manager, cels: cels))
        let subject = manager.layers[1].cels[1].vector?.elements ?? []

        func meanX(at t: CGFloat) throws -> CGFloat {
            let e = try XCTUnwrap(InterpolationEvaluator.evaluate(
                recipe: recipe, at: t, content: manager.interpolationContentProvider,
                subject: subject))
            let xs = e.displayList.compactMap(\.stroke).flatMap { $0.samples.map(\.x) }
            return xs.reduce(0, +) / CGFloat(max(1, xs.count))
        }
        let atZero = try meanX(at: 0), atOne = try meanX(at: 1), atHalf = try meanX(at: 0.5)

        XCTAssertGreaterThan(atOne, atZero + 8, "the pose slides with the keyframes' motion")
        XCTAssertEqual(atHalf, (atZero + atOne) / 2, accuracy: 6, "and it slides through the middle")
    }

    /// Reproject does **not** inherit Generate's already-interpolated refusal, and this is the
    /// decision Phase 4 left open rather than a gap: re-running it re-registers the same linework
    /// against whatever the references are now, and replaces nothing.
    func testReprojectCanBeRunAgainToPickUpChangedReferences() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        let subject = drawSubject(into: cels[1])
        XCTAssertNotNil(reprojected(manager, cels: cels))

        XCTAssertNil(manager.interpolate(mode: .reproject, layerIndex: 1, celIndex: 1),
                     "a second Reproject is how the artist picks up moved keyframes")
        XCTAssertEqual(manager.layers[1].cels[1].vector?.elements.compactMap(\.stroke).map(\.id),
                       [subject.id], "and it still has not touched the linework")
    }

    /// A cel carrying a `.generate` recipe holds no strokes of its own — an in-between is derived,
    /// never stored — so Reproject has nothing to repose and says so. Commit is what
    /// turns a generated frame into one Reproject can work on.
    func testReprojectOnAGeneratedFrameRefusesBecauseThereIsNoLineworkYet() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1))

        XCTAssertEqual(manager.interpolate(mode: .reproject, layerIndex: 1, celIndex: 1),
                       .nothingToReproject)
        XCTAssertEqual(manager.layers[1].cels[1].interpolation?.mode, .generate,
                       "and the refusal left the generated recipe alone")
    }

    /// Undo of a Reproject puts the frame back the way it was, and leaves the drawing it reposed.
    func testReprojectIsUndoable() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        _ = drawSubject(into: cels[1])
        XCTAssertNotNil(reprojected(manager, cels: cels))

        manager.undo()

        XCTAssertNil(manager.layers[1].cels[1].interpolation)
        XCTAssertEqual(manager.layers[1].cels[1].vector?.elements.compactMap(\.stroke).count, 1,
                       "undoing the reprojection must not take the drawing with it")
    }

    // MARK: - Editing at an in-between (Phase 6 items 2 and 3)

    /// A Generate on the middle cel, with the manager left in interpolate mode and `t` where the
    /// caller wants it.
    @discardableResult
    private func generated(_ manager: CanvasManager, cels: [Cel], t: CGFloat = 0.5) -> [Cel] {
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1))
        manager.layers[1].cels[1].interpolation?.t = t
        XCTAssertTrue(manager.settleInbetweens(), "the span landed")
        return manager.layers[1].cels
    }

    /// Commit, landed: it is an answer off the main thread (TODO 40 step 3), so a test waits for it.
    private func committed(_ manager: CanvasManager) -> CanvasManager.InterpolationRefusal? {
        let refusal = manager.commitInterpolation(layerIndex: 1, celIndex: 1)
        XCTAssertTrue(manager.settleInbetweens(), "the commit landed")
        return refusal
    }

    /// A stroke as the canvas view hands one over — canvas-space samples, straight off the touch.
    private func drawn(_ points: [CGPoint], erasing: Bool = false) -> VectorStroke {
        var s = stroke(points)
        if erasing { s.composite = .erase }
        return s
    }

    /// Where a recipe's local edits actually land on screen at `t`.
    private func editSamples(_ manager: CanvasManager, at t: CGFloat) throws -> [CGPoint] {
        let recipe = try XCTUnwrap(manager.layers[1].cels[1].interpolation)
        let e = try XCTUnwrap(InterpolationEvaluator.evaluate(
            recipe: recipe, at: t, content: manager.interpolationContentProvider))
        return e.localEdits.compactMap(\.stroke).flatMap { $0.samples.map(\.point) }
    }

    /// τ = `t`. The edit belongs to the pose it was made at, so it does not
    /// exist before it — and the comparison is one-sided, so it stays put from there on.
    func testAnEditAtAnInBetweenDoesNotExistBeforeTheFrameItWasDrawnAt() throws {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1), t: 0.6)

        XCTAssertTrue(manager.recordLocalEdit(
            canvasSpaceStroke: drawn([CGPoint(x: 20, y: 28), CGPoint(x: 26, y: 32)]),
            forCel: cels[1].id, inLayer: manager.layers[1].id))

        let recipe = try XCTUnwrap(manager.layers[1].cels[1].interpolation)
        XCTAssertEqual(recipe.localEdits.first?.stroke.visibilityThreshold, 0.6)
        XCTAssertTrue(try editSamples(manager, at: 0.4).isEmpty)
        XCTAssertFalse(try editSamples(manager, at: 0.6).isEmpty)
        XCTAssertFalse(try editSamples(manager, at: 1).isEmpty)
    }

    /// At the `t` it was drawn at, an edit is exactly where the artist put it: it is stored as drawn
    /// and its ride starts there (§4.3). This is the property every other claim in this section rests
    /// on, and it is the one that would fail silently — a stroke a few points off looks like a shaky
    /// hand.
    func testTheStoredEditIsExactlyWhereItWasDrawnAtItsOwnT() throws {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1), t: 0.5)
        let points = [CGPoint(x: 18, y: 26), CGPoint(x: 24, y: 30), CGPoint(x: 28, y: 36)]

        XCTAssertTrue(manager.recordLocalEdit(canvasSpaceStroke: drawn(points),
                                              forCel: cels[1].id, inLayer: manager.layers[1].id))

        let back = try editSamples(manager, at: 0.5)
        XCTAssertEqual(back.count, points.count)
        for (drawn, evaluated) in zip(points, back) {
            XCTAssertEqual(evaluated.x, drawn.x, accuracy: 0.01)
            XCTAssertEqual(evaluated.y, drawn.y, accuracy: 0.01)
        }
    }

    /// **An edit rides the motion from where it was drawn** (§4.3, TODO 40 step 5): the keys are one L
    /// moved 24 to the right, so an edit drawn beside it at `t = 0.5` is 12 further right at `t = 1`.
    /// It is stored as drawn, never moved at the `t` it was drawn at, and carried rigidly with the
    /// matched sample nearest it from there.
    func testAnEditAtAnInBetweenRidesTheMotionFromWhereItWasDrawn() throws {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1), t: 0.5)
        let points = [CGPoint(x: 30, y: 46), CGPoint(x: 36, y: 46)]
        XCTAssertTrue(manager.recordLocalEdit(canvasSpaceStroke: drawn(points),
                                              forCel: cels[1].id, inLayer: manager.layers[1].id))
        XCTAssertEqual(manager.layers[1].cels[1].interpolation?.localEdits.first?.stroke.samples.map(\.point),
                       points, "stored as drawn")

        let atOne = try editSamples(manager, at: 1)
        XCTAssertEqual(atOne.count, points.count)
        for (drawn, carried) in zip(points, atOne) {
            XCTAssertEqual(carried.x, drawn.x + 12, accuracy: 0.5, "rides half the keys' 24 from t = 0.5 to 1")
            XCTAssertEqual(carried.y, drawn.y, accuracy: 0.5)
        }
    }

    /// **A Reproject's drawing rides the keys' motion from key A** (§4.3): matched to key A's lines,
    /// it is exactly as drawn at `t = 0` and has travelled the keys' whole 24 at `t = 1`. Nothing is
    /// registered and nothing is stored but the recipe.
    func testAReprojectedDrawingRidesTheKeysMotionFromKeyA() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        let subject = drawSubject(into: cels[1], at: 40)
        let recipe = try XCTUnwrap(reprojected(manager, cels: cels))
        func placed(at t: CGFloat) throws -> [CGPoint] {
            let e = try XCTUnwrap(InterpolationEvaluator.evaluate(
                recipe: recipe, at: t, content: manager.interpolationContentProvider,
                subject: manager.layers[1].cels[1].vector?.elements ?? []))
            return e.ink.compactMap(\.element.stroke).flatMap { $0.samples.map(\.point) }
        }
        let drawn = subject.samples.map(\.point)
        XCTAssertEqual(try placed(at: 0), drawn, "at key A it is the drawing as drawn")
        let atOne = try placed(at: 1)
        XCTAssertEqual(atOne.count, drawn.count)
        for (d, carried) in zip(drawn, atOne) {
            XCTAssertEqual(carried.x, d.x + 24, accuracy: 0.5, "at key C it has travelled the keys' 24")
            XCTAssertEqual(carried.y, d.y, accuracy: 0.5)
        }
    }

    /// Ink born in one span and shown in a later one rides every span between: to the end of its own,
    /// across each whole one, and into the one `t` is in — never the same leg twice, and none at its birth.
    func testForeignInkRidesEverySpanBetweenItsBirthAndT() {
        typealias Step = InterpolationEvaluator.CarryStep
        XCTAssertEqual(InterpolationEvaluator.carrySteps(from: (0, 0.5), to: (2, 0.25)),
                       [Step(segment: 0, from: 0.5, to: 1), Step(segment: 1, from: 0, to: 1),
                        Step(segment: 2, from: 0, to: 0.25)])
        XCTAssertEqual(InterpolationEvaluator.carrySteps(from: (2, 0.25), to: (0, 0.5)),
                       [Step(segment: 2, from: 0.25, to: 0), Step(segment: 1, from: 1, to: 0),
                        Step(segment: 0, from: 1, to: 0.5)])
        XCTAssertEqual(InterpolationEvaluator.carrySteps(from: (1, 0.3), to: (1, 0.7)),
                       [Step(segment: 1, from: 0.3, to: 0.7)])
        XCTAssertEqual(InterpolationEvaluator.carrySteps(from: (1, 0.3), to: (1, 0.3)), [], "none at its birth")
        XCTAssertEqual(InterpolationEvaluator.carrySteps(from: (0, 1), to: (1, 0)), [],
                       "the end of one span is the start of the next: no leg")
    }

    /// The edit goes into the **recipe**, never into the cel's display list. An in-between is
    /// derived and never stored; an edit that landed in `cel.vector` would both
    /// persist a frame meant to be recomputed and be invisible, since the view shows the evaluation
    /// rather than the canvas.
    func testAnEditAtAnInBetweenIsStoredOnTheRecipeAndNotInTheCel() throws {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1))

        XCTAssertTrue(manager.recordLocalEdit(
            canvasSpaceStroke: drawn([CGPoint(x: 20, y: 28), CGPoint(x: 26, y: 32)]),
            forCel: cels[1].id, inLayer: manager.layers[1].id))

        XCTAssertEqual(manager.layers[1].cels[1].interpolation?.localEdits.count, 1)
        XCTAssertTrue(manager.layers[1].cels[1].vector?.elements.isEmpty ?? false,
                      "the in-between stays derived")
    }

    /// **Erasing at an in-between needs no eraser-specific code.** An eraser
    /// *is* a stroke, so it rides `localEdits` like any other — and
    /// `composite(_:size:quality:)` already draws local edits over the *blended* result, which is
    /// what lets it reach both keyframes' ink rather than only one set's.
    func testErasingAtAnInBetweenRecordsAnEraserStrokeLikeAnyOtherEdit() throws {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1))

        XCTAssertTrue(manager.recordLocalEdit(
            canvasSpaceStroke: drawn([CGPoint(x: 20, y: 28), CGPoint(x: 26, y: 32)], erasing: true),
            forCel: cels[1].id, inLayer: manager.layers[1].id))

        let recipe = try XCTUnwrap(manager.layers[1].cels[1].interpolation)
        XCTAssertEqual(recipe.localEdits.count, 1)
        XCTAssertEqual(recipe.localEdits.first?.stroke.composite, .erase)
        XCTAssertEqual(recipe.localEdits.first?.stroke.visibilityThreshold, 0.5,
                       "and it fades in at its own frame exactly like a paint stroke")
    }

    /// One artist action, one undo step.
    func testAnEditAtAnInBetweenIsOneUndoStep() throws {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1))
        XCTAssertTrue(manager.recordLocalEdit(
            canvasSpaceStroke: drawn([CGPoint(x: 150, y: 160), CGPoint(x: 162, y: 172)]),
            forCel: cels[1].id, inLayer: manager.layers[1].id))

        manager.undo()

        let recipe = try XCTUnwrap(manager.layers[1].cels[1].interpolation)
        XCTAssertTrue(recipe.localEdits.isEmpty, "the edit undoes in one step")
    }

    /// A cel with no recipe is not an in-between, and the routing has to say so — otherwise an
    /// ordinary drawing would have its strokes diverted into a recipe that does not exist.
    func testACelWithNoRecipeIsNotEditableAsAnInBetween() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.currentFrame = cels[1].startFrame
        XCTAssertNil(manager.inBetweenCelID(inLayer: manager.layers[1].id))

        XCTAssertFalse(manager.recordLocalEdit(
            canvasSpaceStroke: drawn([CGPoint(x: 20, y: 28)]),
            forCel: cels[1].id, inLayer: manager.layers[1].id))
    }

    /// And the positive half of the same routing question, which is what the canvas view actually
    /// asks: the layer is showing an interpolated cel at the playhead.
    func testAnInterpolatedCelUnderThePlayheadIsEditableAsAnInBetween() {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1))
        manager.currentFrame = cels[1].startFrame
        XCTAssertEqual(manager.inBetweenCelID(inLayer: manager.layers[1].id), cels[1].id)
    }

    /// **Transforming an in-between is a refusal, not a routing.** Vector
    /// Move is a whole-content transform written onto the cel's own `VectorCanvas`, and an
    /// in-between's canvas is not where its pixels come from — so on one the handle box would drag
    /// a drawing that never moved. `activeCelIsInBetween` is what the three call sites check.
    func testTheWholeContentVectorTransformIsUnavailableOnAnInBetween() {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1))
        manager.currentLayerIndex = 1

        manager.currentFrame = cels[0].startFrame
        XCTAssertFalse(manager.activeCelIsInBetween, "a keyframe transforms as it always did")

        manager.currentFrame = cels[1].startFrame
        XCTAssertTrue(manager.activeCelIsInBetween)
    }

    /// Pressing Generate twice used to interpolate twice, replacing the first recipe — so a double
    /// tap silently threw away whatever `t` had been scrubbed to. Product owner, 2026-08-01.
    // MARK: - Commit (§8 item 17)

    /// The committed cel's display list, as strokes.
    private func committedStrokes(_ manager: CanvasManager) throws -> [VectorStroke] {
        try XCTUnwrap(manager.layers[1].cels[1].vector).elements.compactMap(\.stroke)
    }

    /// The whole point of the command: the derived frame becomes the cel's own content, and the
    /// recipe — the thing that made it derived — is gone.
    func testCommitBakesTheFrameIntoTheCelAndDropsTheRecipe() throws {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1))
        XCTAssertTrue(try XCTUnwrap(cels[1].vector).elements.isEmpty,
                      "an in-between stores nothing until it is committed")

        XCTAssertNil(committed(manager))

        XCTAssertNil(manager.layers[1].cels[1].interpolation)
        XCTAssertFalse(try committedStrokes(manager).isEmpty)
    }

    /// **A commit at an endpoint is bit-exact**, and it is exact by construction rather than by a
    /// special case: at `t = 0` the backward weight is 0 so that set is dropped whole, and the
    /// forward weight is 1 so `faded` returns its elements untouched. Combined with Phase 1's
    /// "`t = 0` reproduces keyframe A to the last bit", the committed drawing *is* keyframe A.
    ///
    /// This is the half of the fidelity story that carries no compromise, so it is pinned separately
    /// from the interior case below — if the guards in `faded` ever become "optimisations" somebody
    /// removes, this is what fails.
    func testCommittingAtTZeroReproducesKeyframeAExactly() throws {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1), t: 0)
        let keyframe = try XCTUnwrap(try XCTUnwrap(cels[0].vector).elements.compactMap(\.stroke).first)

        XCTAssertNil(committed(manager))

        let baked = try committedStrokes(manager)
        XCTAssertEqual(baked.count, 1, "the far set is dropped entirely rather than added at alpha 0")
        XCTAssertEqual(baked[0].opacity, keyframe.opacity,
                       "and the near set is not scaled by a 1.0 that could perturb it")
        XCTAssertEqual(baked[0].samples.count, keyframe.samples.count)
        for (got, want) in zip(baked[0].samples, keyframe.samples) {
            XCTAssertEqual(got.x, want.x, accuracy: 0, "bit-exact, not merely close")
            XCTAssertEqual(got.y, want.y, accuracy: 0)
        }
    }

    /// **The interior case commits the frame as drawn**: the display list at `t`, every stroke carrying
    /// its strength as its own opacity — a stroke the wipe crosses (R1) arrives as runs, one of them at
    /// partial strength — because a display list has no per-sample alpha to put it in.
    ///
    /// Pinned because it is the *accepted* loss: if this ever changes, the artist's committed drawing
    /// changes with it, and that must be a decision rather than a side effect.
    func testCommittingAtAnInteriorTCommitsTheDisplayListAsDrawn() throws {
        let manager = manager()
        generated(manager, cels: threeCels(manager, layerIndex: 1), t: 0.5)
        let recipe = try XCTUnwrap(manager.layers[1].cels[1].interpolation)
        let shown = try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: recipe, at: 0.5,
                                                                  content: manager.interpolationContentProvider))

        XCTAssertNil(committed(manager))

        let baked = try XCTUnwrap(manager.layers[1].cels[1].vector).elements
        XCTAssertEqual(baked, shown.displayList, "the cel holds exactly the frame that was shown")
        XCTAssertTrue(baked.compactMap(\.stroke).contains { $0.opacity > 0.01 && $0.opacity < 0.99 },
                      "mid-wipe, a strength reaches the element as its opacity, since nothing else can hold it")
    }

    /// An in-between the artist has drawn on is the case that made Commit worth building now: a
    /// `.generate` cel stores nothing, so those edits live only as long as the recipe. After a commit
    /// they are ordinary strokes in the cel like any other.
    func testCommitKeepsAnInBetweenTheArtistDrewOn() throws {
        let manager = manager()
        let cels = generated(manager, cels: threeCels(manager, layerIndex: 1))
        XCTAssertTrue(manager.recordLocalEdit(
            canvasSpaceStroke: drawn([CGPoint(x: 20, y: 28), CGPoint(x: 26, y: 32)]),
            forCel: cels[1].id, inLayer: manager.layers[1].id))

        XCTAssertNil(committed(manager))

        let baked = try committedStrokes(manager)
        XCTAssertGreaterThanOrEqual(baked.count, 3, "the keys' ink, as drawn at t, plus the edit")
        let edit = try XCTUnwrap(baked.last)
        XCTAssertEqual(edit.opacity, 1, "a local edit is the artist's own ink and is never faded")
        XCTAssertNil(edit.visibilityThreshold,
                     "τ is a parameter of a derived frame; a committed drawing has no `t` left to gate on")
    }

    /// **Commit is the missing middle between Generate and Reproject.** Reproject refuses on a
    /// generated cel because it holds no linework of its own; Commit is what gives it some.
    func testCommitIsWhatMakesAGeneratedFrameReprojectable() throws {
        let manager = manager()
        generated(manager, cels: threeCels(manager, layerIndex: 1))
        XCTAssertEqual(manager.interpolationRefusal(mode: .reproject, layerIndex: 1, celIndex: 1),
                       .nothingToReproject)

        XCTAssertNil(committed(manager))

        XCTAssertNil(manager.interpolationRefusal(mode: .reproject, layerIndex: 1, celIndex: 1),
                     "Generate → Commit → Reproject now composes")
    }

    /// One artist action, one undo step — and it has to restore **both** tiers. `withStructureUndo`
    /// alone would put the recipe back and leave the baked strokes in the canvas, because
    /// `StructureSnapshot` shares each `VectorCanvas` by reference rather than copying it (§5's
    /// Phase 2 entry). Commit is the first caller in this feature that writes stroke content from a
    /// recipe, so it is the first place that trap is reachable.
    func testCommitIsOneUndoStepAndRestoresBothTheRecipeAndTheEmptyCanvas() throws {
        let manager = manager()
        generated(manager, cels: threeCels(manager, layerIndex: 1))

        XCTAssertNil(committed(manager))
        manager.undo()

        XCTAssertNotNil(manager.layers[1].cels[1].interpolation, "the recipe comes back")
        XCTAssertTrue(try committedStrokes(manager).isEmpty,
                      "and so does the empty display list — the structure tier alone would not do this")
    }

    /// Committing a reprojection bakes the *pose*: the cel keeps its own linework, moved to where the
    /// slider put it. One set at full strength, so unlike a generation there is no fidelity question
    /// at any `t`.
    func testCommittingAReprojectionBakesThePoseAndKeepsTheLinework() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        let subject = drawSubject(into: cels[1])
        XCTAssertNotNil(reprojected(manager, cels: cels))
        manager.layers[1].cels[1].interpolation?.t = 1

        XCTAssertNil(committed(manager))

        XCTAssertNil(manager.layers[1].cels[1].interpolation)
        let baked = try committedStrokes(manager)
        XCTAssertEqual(baked.count, 1, "the artist's drawing, still one stroke")
        XCTAssertEqual(baked[0].opacity, 1, "a reprojection is one set at full strength")
        let movedX = baked[0].samples.map(\.x)
        let restX = subject.samples.map(\.x)
        XCTAssertNotEqual(movedX, restX, "and it is baked posed rather than unposed")
    }

    /// The refusals, in `InterpolationRefusal`'s usual shape so the bar can grey the button out with
    /// a reason (§5.10). `commitRefusal` runs the evaluation too, so the button can never offer a
    /// commit that then declines.
    func testCommitRefusesOnACelWithNoRecipeAndOnOneItCannotEvaluate() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        XCTAssertEqual(manager.commitInterpolation(layerIndex: 1, celIndex: 1), .nothingToCommit)
        XCTAssertEqual(manager.commitRefusal(layerIndex: 1, celIndex: 1), .nothingToCommit)
        XCTAssertEqual(manager.commitInterpolation(layerIndex: 0, celIndex: 0), .notAVectorLayer)

        generated(manager, cels: cels)
        XCTAssertNil(manager.commitRefusal(layerIndex: 1, celIndex: 1))

        // Broken by editing *around* the recipe, which is the reachable way to get here: a reference
        // it names stops resolving and the frame is no longer renderable, while the recipe stays put.
        manager.layers[1].cels[1].interpolation?.references = []
        XCTAssertEqual(manager.commitRefusal(layerIndex: 1, celIndex: 1), .interpolationNotEvaluable)
        XCTAssertEqual(manager.commitInterpolation(layerIndex: 1, celIndex: 1), .interpolationNotEvaluable)
        XCTAssertNotNil(manager.layers[1].cels[1].interpolation,
                        "a refused commit leaves the recipe alone rather than half-dropping it")
    }

    func testGenerateRefusesOnACelThatIsAlreadyInterpolated() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1))
        // A `t` a fresh recipe would never have — Generate always starts at 0.5, so this is what
        // says the second attempt left the *first* recipe in place rather than replacing it.
        manager.setInterpolationT(0.25, forCel: cels[1].id, inLayer: manager.layers[1].id)

        XCTAssertEqual(manager.interpolationRefusal(mode: .generate, layerIndex: 1, celIndex: 1),
                       .alreadyInterpolated,
                       "The button is disabled from this call, so the refusal is what greys it out")
        XCTAssertEqual(manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1),
                       .alreadyInterpolated)
        let recipe = try XCTUnwrap(manager.layers[1].cels[1].interpolation)
        XCTAssertEqual(recipe.t, 0.25, accuracy: 0.001,
                       "The second Generate must leave the scrubbed timing alone")
    }

    /// Removing the recipe is how you start over — the refusal has to lift again afterwards, or
    /// Remove Interpolation would be a one-way door.
    func testRemovingTheInterpolationMakesGenerateAvailableAgain() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1)
        manager.removeInterpolation(layerIndex: 1, celIndex: 1)

        XCTAssertNil(manager.interpolationRefusal(mode: .generate, layerIndex: 1, celIndex: 1))
    }

    // MARK: - Generating from the playhead

    /// A slot with no block in it, between two references, is the ordinary way to ask for an
    /// in-between. Generate makes the block rather than refusing (product owner, 2026-08-01) —
    /// otherwise the artist has to know to add a drawing from the slot's own menu first.
    func testGenerateAtThePlayheadCreatesTheBlockWhenTheSlotIsEmpty() throws {
        let manager = manager(vectorLayers: 2)
        let cels = threeCels(manager, layerIndex: 1)
        emptyAfterFirstBlock(manager, layerIndex: 2)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])

        manager.currentLayerIndex = 2
        manager.goToFrame(6)
        XCTAssertNil(manager.interpolationTarget, "Setup: the playhead is over an empty slot")
        XCTAssertNil(manager.interpolationRefusalAtPlayhead(mode: .generate),
                     "A missing block is not a refusal — Generate makes one")

        XCTAssertNil(manager.interpolateAtPlayhead(mode: .generate))

        let at = try XCTUnwrap(manager.interpolationTarget, "A block should now exist under the playhead")
        XCTAssertEqual(at.layer, 2)
        let cel = manager.layers[2].cels[at.cel]
        XCTAssertEqual(cel.startFrame, 6)
        XCTAssertNotNil(cel.interpolation, "The new block carries the recipe")
        XCTAssertNotNil(cel.vector, "A block created on a vector layer needs its own canvas")
    }

    /// One action, one undo step — the block and the recipe arrived together, so they leave together.
    func testCreatingTheBlockAndItsRecipeIsOneUndoStep() {
        let manager = manager(vectorLayers: 2)
        let cels = threeCels(manager, layerIndex: 1)
        emptyAfterFirstBlock(manager, layerIndex: 2)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        manager.currentLayerIndex = 2
        manager.goToFrame(6)
        manager.interpolateAtPlayhead(mode: .generate)
        XCTAssertEqual(manager.layers[2].cels.count, 2, "Setup: the block was added")

        manager.undo()

        XCTAssertEqual(manager.layers[2].cels.count, 1,
                       "One undo takes back both the block and the recipe, not just the recipe")
        XCTAssertNil(manager.interpolationTarget)
    }

    func testGenerateAtThePlayheadRefusesOnARasterLayerWithNoBlock() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        CanvasFixture.setCelLayout(manager, layerIndex: 0, [(start: 0, length: 2)])
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])

        manager.currentLayerIndex = 0
        manager.goToFrame(6)
        XCTAssertEqual(manager.interpolationRefusalAtPlayhead(mode: .generate), .notAVectorLayer)
        XCTAssertEqual(manager.layers[0].cels.count, 1, "A refusal must not leave a block behind")
    }

    /// Leaves `layerIndex` holding a single short block, so the frames after it are empty slots.
    private func emptyAfterFirstBlock(_ manager: CanvasManager, layerIndex: Int) {
        let size = manager.canvasSize ?? CanvasFixture.canvasSize
        manager.layers[layerIndex].cels = [
            Cel(id: UUID(), startFrame: 0, frameCount: 2, raster: .empty(size: size),
                vector: .empty(size: size))
        ]
    }

    // MARK: - Evaluating for display

    /// Moving `t` must change the frame. Together with `InterpolationRenderLogicTests`' endpoint
    /// tests this is what says the slider is wired to the evaluation rather than to nothing.
    func testTheRenderedFrameChangesWithT() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1)

        let layerID = manager.layers[1].id
        let start = try XCTUnwrap(manager.interpolatedImage(forCel: cels[1].id, inLayer: layerID, at: 0))
        let middle = try XCTUnwrap(manager.interpolatedImage(forCel: cels[1].id, inLayer: layerID, at: 0.5))
        XCTAssertNotEqual(bytes(of: start), bytes(of: middle),
                          "t = 0 and t = 0.5 must not render the same frame")
    }

    /// The recipe is by identity, so editing a keyframe changes what the in-between evaluates to
    /// with nothing to invalidate by hand. This is the test that would fail if
    /// Generate had baked.
    func testEditingAKeyframeChangesTheInBetweenWithNoReInterpolation() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1)
        XCTAssertTrue(manager.settleInbetweens())

        let layerID = manager.layers[1].id
        // At 0.3, where ink only key A has is still fading out (R2: 0.2–0.45), so it is on the frame.
        let before = try XCTUnwrap(manager.interpolatedImage(forCel: cels[1].id, inLayer: layerID, at: 0.3))
        cels[0].vector?.addStroke(stroke([CGPoint(x: 8, y: 50), CGPoint(x: 50, y: 50)]))
        // The edit asks for a new span off the main thread; the in-between is the one drawn once it lands.
        _ = manager.interpolatedImage(forCel: cels[1].id, inLayer: layerID, at: 0.3)
        XCTAssertTrue(manager.settleInbetweens())
        let after = try XCTUnwrap(manager.interpolatedImage(forCel: cels[1].id, inLayer: layerID, at: 0.3))

        XCTAssertNotEqual(bytes(of: before), bytes(of: after),
                          "Adding a stroke to keyframe A must show up in the in-between")
    }

    func testACelWithNoRecipeHasNoInterpolatedImage() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        XCTAssertNil(manager.interpolatedImage(forCel: cels[1].id, inLayer: manager.layers[1].id))
    }

    /// "Not yet", not an error. A recipe can be broken by editing *around* it,
    /// and the UI is supposed to fall back to the cel's own content rather than show a failure.
    func testAMalformedRecipeEvaluatesToNilRatherThanCrashing() {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.layers[1].cels[1].interpolation = InterpolationRecipe(
            references: [InterpolationReference(layerID: manager.layers[1].id, celID: cels[0].id)],
            t: 0.5)
        XCTAssertNil(manager.interpolatedImage(forCel: cels[1].id, inLayer: manager.layers[1].id),
                     "One reference is not enough to interpolate between")
    }

    // MARK: - Undo

    func testUndoOfGenerateRemovesTheRecipeInOneStep() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1)
        XCTAssertNotNil(manager.layers[1].cels[1].interpolation, "Setup")

        manager.undo()

        XCTAssertNil(manager.layers[1].cels[1].interpolation,
                     "One undo returns to the pre-interpolation state — Phase 4's definition of done")
    }

    /// A whole drag is one step, not one per tick — the ticks are held (`HeldInterpolation`, TODO (179))
    /// and the lift writes `t` once.
    func testAWholeSliderDragIsOneUndoStep() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1)
        let layerID = manager.layers[1].id
        let originalT = try XCTUnwrap(manager.layers[1].cels[1].interpolation?.t)
        // The bar's slider is the in-between's under the playhead.
        manager.currentLayerIndex = 1
        manager.currentFrame = cels[1].startFrame

        manager.beginInterpolationDrag()
        XCTAssertNotNil(manager.liveEdit?.interpolation, "the drag holds the in-between")
        for step in stride(from: 0.1, through: 0.9, by: 0.1) {
            manager.setInterpolationT(CGFloat(step), forCel: cels[1].id, inLayer: layerID)
        }
        manager.commitInterpolationDrag()
        XCTAssertNil(manager.liveEdit?.interpolation, "release lands it")
        XCTAssertEqual(manager.layers[1].cels[1].interpolation?.t ?? 0, 0.9, accuracy: 1e-9)

        manager.undo()
        XCTAssertEqual(manager.layers[1].cels[1].interpolation?.t ?? -1, originalT, accuracy: 1e-9,
                       "Nine ticks undo as one step, straight back to where the drag started")
        XCTAssertNotNil(manager.layers[1].cels[1].interpolation,
                        "Undoing the drag must not also undo the interpolation itself")
    }

    /// **A Timing drag holds the recipe: the in-between under it is drawn at the held `t`, and the
    /// document hears of it once.** Ticks publish nothing over the editor and leave the cel's `t` as it
    /// was; the canvas is told each tick, and the picture it draws (`livePreview`, which reads the hold)
    /// is the one the lift's write then derives.
    func testATimingDragIsHeldAndTheInBetweenIsDrawnAtTheHeldT() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1)
        manager.currentLayerIndex = 1
        manager.currentFrame = cels[1].startFrame
        let layerID = manager.layers[1].id
        let stored = try XCTUnwrap(manager.layers[1].cels[1].interpolation?.t)
        func shown() -> AnyHashable? {
            guard case .derived(let derived) = manager.livePreview(forCel: manager.layers[1].cels[1],
                                                                   atFrame: manager.currentFrame) else { return nil }
            return derived.identity
        }
        var published = 0, told = 0
        let watch = manager.objectWillChange.sink { published += 1 }
        manager.onHeldPictureMoved = { told += 1 }
        manager.beginInterpolationDrag()
        let opened = published
        for step in stride(from: 0.1, through: 0.9, by: 0.1) {
            manager.setInterpolationT(CGFloat(step), forCel: cels[1].id, inLayer: layerID)
        }
        XCTAssertEqual(published, opened, "nine ticks raised \(published - opened) passes over the editor")
        XCTAssertEqual(told, 9, "the canvas was told on every tick")
        XCTAssertEqual(manager.layers[1].cels[1].interpolation?.t ?? -1, stored, accuracy: 1e-9,
                       "the cel's t waits for the lift")
        XCTAssertEqual(manager.liveEditState.interpolationT ?? -1, 0.9, accuracy: 1e-9, "the bar's readout follows")
        let held = shown()
        manager.commitInterpolationDrag()
        watch.cancel()
        XCTAssertEqual(manager.layers[1].cels[1].interpolation?.t ?? -1, 0.9, accuracy: 1e-9)
        XCTAssertNotNil(held)
        XCTAssertEqual(shown(), held, "the written t derives the in-between the drag showed")
        XCTAssertNil(manager.liveEditState.interpolationT)
    }

    func testSettingTClampsToTheSliderRange() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        manager.interpolate(mode: .generate, layerIndex: 1, celIndex: 1)
        let layerID = manager.layers[1].id

        // `t` outside 0...1 extrapolates rather than clamping in the evaluator, because
        // `ARAPInterpolation` does — so the clamp has to be here, on the way in.
        manager.setInterpolationT(2.5, forCel: cels[1].id, inLayer: layerID)
        XCTAssertEqual(manager.layers[1].cels[1].interpolation?.t ?? -1, 1, accuracy: 1e-9)
        manager.setInterpolationT(-3, forCel: cels[1].id, inLayer: layerID)
        XCTAssertEqual(manager.layers[1].cels[1].interpolation?.t ?? -1, 0, accuracy: 1e-9)
    }

    // MARK: - Onion skin

    /// Interpolate mode's onion skin is the two references, not the previous cel — and they are
    /// tinted apart, because a twelve-frame span with both in one colour is unreadable.
    func testTheInterpolateOnionSkinShowsBothReferencesTintedApart() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0], cels[2]])
        manager.currentFrame = 5

        let frames = (try XCTUnwrap(InterpolationReferenceOnionSkinSource().frames(for: manager)))
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames[0].tint, InterpolationReferenceOnionSkinSource.pastTint)
        XCTAssertEqual(frames[1].tint, InterpolationReferenceOnionSkinSource.futureTint)
    }

    func testTheInterpolateOnionSkinShowsNothingUntilTwoReferencesExist() throws {
        let manager = manager()
        let cels = threeCels(manager, layerIndex: 1)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [cels[0]])
        XCTAssertTrue((try XCTUnwrap(InterpolationReferenceOnionSkinSource().frames(for: manager))).isEmpty)
    }

    /// A multi-layer keyframe is one skin, not two — otherwise lineart and its flats would tint as
    /// separate references and read as four keyframes.
    func testAMultiLayerKeyframeFlattensIntoOneOnionSkinFrame() throws {
        let manager = manager(vectorLayers: 2)
        let lineart = threeCels(manager, layerIndex: 1)
        let flats = threeCels(manager, layerIndex: 2)
        manager.enterInterpolateMode()
        setReferences(manager, layerIndex: 1, cels: [lineart[0], lineart[2]])
        setReferences(manager, layerIndex: 2, cels: [flats[0], flats[2]])
        XCTAssertEqual((try XCTUnwrap(InterpolationReferenceOnionSkinSource().frames(for: manager))).count, 2)
    }

    // MARK: - Helpers

    private func bytes(of image: UIImage) -> [UInt8]? {
        RasterVectorParity.premultipliedBytes(of: image,
                                              size: image.size == .zero ? CanvasFixture.canvasSize : image.size)
    }
}
