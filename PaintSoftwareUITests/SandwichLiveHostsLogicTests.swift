import XCTest
import UIKit

/// **Which hosts draw themselves on an engaged canvas, and how the rest of the frame is drawn around
/// them** — TODO (160).
///
/// The owner, 2026-10-10: *"when I have a drawing guide on the bottom of my drawing disappears if i
/// try to lasso move … If i also have my drawing guide over the drawing and draw, it again
/// disappears"*. The drawing guide is the Guide effect on a value layer (TODO (88)): lines graded
/// over whatever the layer sits on, nothing where nothing is. Both halves of the report are decisions
/// made in the model and read by `CanvasView.Coordinator` in a file this target does not compile:
///
/// - a floating piece keeps the compositor — the live pair is cut around the hosts that carry it
///   (`liveHostRun`, `heldHostLayerIndices`), so a guide below stays in the picture;
/// - the hosts sit between two halves only where the layers above them composite onto transparency
///   exactly; where something above blends or grades, the rest of the frame is one picture with the
///   hosts' leaves hidden and the hosts draw over it (`liveHostsSitBetweenTheHalves`,
///   `makeSandwichRecipe(atFrame:over:)`), so a guide above stays too.
///
/// `SandwichPresentationLogicTests` owns what the canvas then shows; `GuideUnderLassoMoveUITests` and
/// `GuideOverStrokeUITests` own the pixels.
@MainActor
final class SandwichLiveHostsLogicTests: XCTestCase {

    private func black() -> CodableColor { CodableColor(red: 0, green: 0, blue: 0, alpha: 1) }

    private func stroke(y: CGFloat) -> VectorStroke {
        VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: black(), size: 4, opacity: 1,
                     samples: [VectorSample(x: 12, y: y, pressure: 1),
                               VectorSample(x: 32, y: y, pressure: 1),
                               VectorSample(x: 52, y: y, pressure: 1)])
    }

    /// Bottom to top: a guide, the drawing (active), a guide — a vector line each, at its own height.
    private struct Stack {
        let manager: CanvasManager
        let below: Int, drawing: Int, above: Int
        var tree: [RenderNode] { manager.renderTree(atFrame: 0) }
    }

    private func guideStack() -> Stack {
        let manager = CanvasFixture.manager(layerCount: 0)
        for (name, y) in [("guide below", CGFloat(12)), ("drawing", CGFloat(32)), ("guide above", CGFloat(52))] {
            manager.addVectorLayer(name: name)
            manager.layers[manager.currentLayerIndex].cels[0].vector?.addStroke(stroke(y: y))
        }
        let index = { (name: String) in manager.layers.firstIndex { $0.name == name } ?? -1 }
        let stack = Stack(manager: manager, below: index("guide below"), drawing: index("drawing"),
                          above: index("guide above"))
        manager.currentLayerIndex = stack.drawing
        XCTAssertEqual([stack.below, stack.drawing, stack.above], [0, 1, 2], "PREMISE: added bottom to top")
        return stack
    }

    // MARK: - (a) A floating piece is carried by the sandwich

    /// **A lasso float's host is the live pair's middle** — so both guides are in a half for the whole
    /// move.
    func testALassoFloatsHostIsTheMiddleAndOnlyItsHostDrawsItself() {
        let s = guideStack()
        s.manager.setLayerBlendMode(layerIndex: s.above, to: .multiply)
        s.manager.selection = Selection(path: CGPath(rect: CGRect(x: 4, y: 24, width: 56, height: 16), transform: nil),
                                        bounds: CGRect(x: 4, y: 24, width: 56, height: 16))
        XCTAssertTrue(s.manager.beginVectorLassoMove(), "PREMISE: the loop catches the drawing's line")
        XCTAssertNotNil(s.manager.vectorFloat)

        XCTAssertEqual(s.manager.heldHostLayerIndices, [s.drawing])
        XCTAssertEqual(s.manager.liveHostRun(tree: s.tree), [s.drawing],
                       "the guides stay in the halves; only the float's host draws itself")
    }

    /// **A folder's float names every host it rides in**, wherever the active layer is — the run spans
    /// them all, so a part is never blanked under a half that still holds its un-lifted ink.
    func testAFolderFloatsPartsAreAllDrawnByTheirHosts() throws {
        let s = guideStack()
        let folder = try XCTUnwrap(s.manager.addFolder(name: "Guides"))
        s.manager.layers[s.below].parentFolderID = folder
        s.manager.layers[s.drawing].parentFolderID = folder
        s.manager.currentLayerIndex = s.above
        s.manager.addValueLayer(effect: .brightnessContrast(.init(brightness: 1.2, contrast: 1.5)))
        let top = s.manager.currentLayerIndex
        XCTAssertEqual(top, 3, "PREMISE: the effect lands on top, outside the folder")
        XCTAssertTrue(s.manager.beginVectorFolderMove(folder), "PREMISE: the folder lifts")
        s.manager.currentLayerIndex = top
        let parts = Set(s.manager.heldHostLayerIndices)
        XCTAssertEqual(parts, [s.below, s.drawing])
        XCTAssertTrue(parts.isSubset(of: s.manager.liveHostRun(tree: s.tree)),
                      "a part outside the run would be blanked, its piece with it")
        XCTAssertEqual(s.manager.liveHostRun(tree: s.tree), [s.below, s.drawing],
                       "and the grade selected above them is no host (TODO (165)): it stays in the half above, "
                       + "grading what is under it, rather than stretching the middle up over the layer between")
    }

    /// **A raster Move's source draws the hole the cel does not have yet** (`remainderPreview`), so it
    /// is the middle as well; the cel itself still holds the lifted pixels, which is why no half may.
    func testARasterMovesSourceIsDrawnByItsHost() {
        let manager = CanvasFixture.manager(layerCount: 3)
        for index in 0..<3 {
            CanvasFixture.setBakedContent(manager, layerIndex: index,
                                          CanvasFixture.solidImage(.black, rect: CGRect(x: 8, y: 8 + index * 16,
                                                                                        width: 40, height: 8)))
        }
        manager.setLayerBlendMode(layerIndex: 2, to: .multiply)
        manager.currentLayerIndex = 1
        manager.selection = Selection(path: CGPath(rect: CGRect(x: 4, y: 20, width: 56, height: 16), transform: nil),
                                      bounds: CGRect(x: 4, y: 20, width: 56, height: 16))
        manager.beginMove()
        manager.settleMove()
        XCTAssertEqual(manager.floatingPiece?.kind, .move, "PREMISE: a raster lift")
        let tree = manager.renderTree(atFrame: 0)
        XCTAssertEqual(manager.heldHostLayerIndices, [1])
        XCTAssertEqual(manager.liveHostRun(tree: tree), [1])
    }

    /// A transformation layer's box holds no pixels — the composite itself moves under it, as bands —
    /// so it names no host and the run is the active layer's alone.
    func testABoxWithNoPixelsNamesNoHost() {
        let s = guideStack()
        s.manager.addTransformLayer()
        XCTAssertTrue(s.manager.beginContainerPoseMove(), "PREMISE: the transformation layer's box comes up")
        XCTAssertEqual(s.manager.floatingPiece?.kind, .containerPose)
        XCTAssertEqual(s.manager.heldHostLayerIndices, [])
    }

    // MARK: - (b) Between the halves, or over the rest of the frame

    /// `liveHostsSitBetweenTheHalves` for the run the canvas would cut around now.
    private func sitsBetween(_ s: Stack) -> Bool {
        s.manager.liveHostsSitBetweenTheHalves(s.manager.liveHostRun(tree: s.tree), in: s.tree)
    }

    /// **Plain layers above: the hosts sit exactly beneath them**, between the halves — source-over is
    /// associative, so the upper half over transparency is the picture.
    func testTheHostsSitBetweenPlainLayersAbove() {
        let s = guideStack()
        XCTAssertTrue(sitsBetween(s))
        s.manager.layers[s.above].opacity = 0.4
        XCTAssertTrue(sitsBetween(s),
                      "a faded guide is still source-over, at its own alpha")
        s.manager.addValueLayer()
        XCTAssertTrue(sitsBetween(s),
                      "a flat colour above is an opaque leaf like any other")
    }

    /// **A blend mode above: the upper half blends against nothing**, so the hosts draw over the rest.
    /// Watched failing with the predicate answering `true` unconditionally.
    func testTheHostsGoOverABlendingLayerAbove() {
        let s = guideStack()
        s.manager.setLayerBlendMode(layerIndex: s.above, to: .multiply)
        XCTAssertFalse(sitsBetween(s))
    }

    /// **An effect above grades nothing over transparency** — the drawing Guide draws its lines over
    /// nothing at all — so the hosts draw over the rest.
    func testTheHostsGoOverAnEffectAbove() {
        let s = guideStack()
        s.manager.addValueLayer(effect: .brightnessContrast(.init(brightness: 1.2, contrast: 1.5)))
        s.manager.currentLayerIndex = s.drawing
        XCTAssertFalse(sitsBetween(s))
    }

    /// **A hidden grade or blend above grades and blends nothing** (TODO 190) — both compositors skip a
    /// hidden node whole — so the hosts sit between the halves, under every layer above them. The owner
    /// hid the HSV Shift above his active layer and the canvas drew the active layer over the layers
    /// above it until the bake landed: the cut went over the hosts for an effect nobody could see.
    func testAHiddenEffectOrBlendAboveKeepsTheHostsBetweenTheHalves() throws {
        let s = guideStack()
        // By name: a layer added over the drawing moves the guide above it up one row.
        let index = { (name: String) throws -> Int in try XCTUnwrap(s.manager.layers.firstIndex { $0.name == name }, name) }
        s.manager.addValueLayer(effect: .brightnessContrast(.init(brightness: 1.2, contrast: 1.5)), name: "grade")
        s.manager.currentLayerIndex = try index("drawing")
        XCTAssertFalse(sitsBetween(s), "PREMISE: a shown effect above sends the hosts over")
        s.manager.toggleLayerVisibility(layerIndex: try index("grade"))
        XCTAssertTrue(sitsBetween(s), "a hidden effect above grades nothing")

        s.manager.setLayerBlendMode(layerIndex: try index("guide above"), to: .multiply)
        XCTAssertFalse(sitsBetween(s), "PREMISE: a shown blend above sends the hosts over")
        s.manager.toggleLayerVisibility(layerIndex: try index("guide above"))
        XCTAssertTrue(sitsBetween(s), "a hidden blend above blends nothing")

        // A hidden folder gates its subtree: a blend inside it blends nothing either.
        s.manager.toggleLayerVisibility(layerIndex: try index("guide above"))
        let folder = try XCTUnwrap(s.manager.addFolder(name: "Shut"))
        s.manager.layers[try index("guide above")].parentFolderID = folder
        s.manager.currentLayerIndex = try index("drawing")
        XCTAssertFalse(sitsBetween(s), "PREMISE: a blend inside a shown folder above sends the hosts over")
        s.manager.toggleFolderVisibility(folder)
        XCTAssertTrue(sitsBetween(s), "a blend inside a hidden folder blends nothing")
    }

    /// **Only what is above matters.** A blended or graded layer *below* is in the lower half, which is
    /// composited over the paper exactly; a transformation layer above poses and draws nothing.
    func testWhatIsBelowTheHostsAndAPoseAboveThemDoNotMoveThem() {
        let s = guideStack()
        s.manager.setLayerBlendMode(layerIndex: s.below, to: .multiply)
        XCTAssertTrue(sitsBetween(s))
        s.manager.addTransformLayer()
        s.manager.currentLayerIndex = s.drawing
        XCTAssertTrue(sitsBetween(s))
    }

    /// **A faded folder around the hosts** fades once per half when cut (`cut(around:)`'s part-group),
    /// so its upper part over transparency is not the picture either.
    func testHostsInsideAFadedFolderWithLayersAboveThemGoOver() throws {
        let s = guideStack()
        let folder = try XCTUnwrap(s.manager.addFolder(name: "Faded"))
        s.manager.layers[s.drawing].parentFolderID = folder
        s.manager.layers[s.above].parentFolderID = folder
        s.manager.setFolderOpacity(folder, to: 0.5)
        s.manager.currentLayerIndex = s.drawing
        XCTAssertFalse(sitsBetween(s))
    }

    // MARK: - The picture the hosts draw over

    /// **The rest of the frame, exactly**: the over recipe's one band composites to the picture of the
    /// same document with the hosts' layer switched off — a folder spanning the hosts buffers once and
    /// fades once, and the effect above grades everything else. Watched failing with `hidingLeaves`
    /// replaced by the two halves of `cut(around:)` laid one over the other, which fades the folder once
    /// per half and lets the black under the red show through.
    func testThePictureUnderTheHostsIsTheFrameWithoutThem() throws {
        let manager = CanvasFixture.manager(layerCount: 3)
        CanvasFixture.setBakedContent(manager, layerIndex: 0,
                                      CanvasFixture.solidImage(.black, rect: CGRect(x: 8, y: 8, width: 40, height: 12)))
        CanvasFixture.setBakedContent(manager, layerIndex: 1,
                                      CanvasFixture.solidImage(.black, rect: CGRect(x: 8, y: 40, width: 40, height: 8)))
        CanvasFixture.setBakedContent(manager, layerIndex: 2,
                                      CanvasFixture.solidImage(.red, rect: CGRect(x: 8, y: 8, width: 40, height: 12)))
        let folder = try XCTUnwrap(manager.addFolder(name: "Faded"))
        for index in 0..<3 { manager.layers[index].parentFolderID = folder }
        manager.setFolderOpacity(folder, to: 0.5)
        manager.currentLayerIndex = 2
        manager.addValueLayer(effect: .brightnessContrast(.init(brightness: 1.2, contrast: 0.8)))
        manager.layers[manager.currentLayerIndex].parentFolderID = nil
        manager.currentLayerIndex = 1
        let tree = manager.renderTree(atFrame: 0)
        let run = manager.liveHostRun(tree: tree)
        XCTAssertEqual(run, [1])
        XCTAssertFalse(manager.liveHostsSitBetweenTheHalves(run, in: tree), "PREMISE: a faded folder spans the host")

        let recipe = try XCTUnwrap(manager.makeSandwichRecipe(atFrame: 0, over: run))
        XCTAssertEqual(recipe.bands.count, 1, "one picture, no halves")
        let over = try XCTUnwrap(recipe.compositeBands()?.first ?? nil)
        let whole = try XCTUnwrap(manager.makeRenderRequest(atFrame: 0, includeBackground: true)
            .flatMap(Compositor.composite))

        manager.layers[1].isVisible = false
        let without = try XCTUnwrap(manager.makeRenderRequest(atFrame: 0, includeBackground: true)
            .flatMap(Compositor.composite))
        let a = try XCTUnwrap(CanvasFixture.rgbaBytes(over)), b = try XCTUnwrap(CanvasFixture.rgbaBytes(without))
        XCTAssertEqual(a.count, b.count, "one size")
        let delta = zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 255
        XCTAssertLessThanOrEqual(delta, 1, "the picture the hosts draw over is the frame with their layer off")
        // PREMISE that the comparison could fail: the host's own line is in the whole frame, here.
        let w = try XCTUnwrap(CanvasFixture.rgbaBytes(whole))
        let line = ((40 + 4) * Int(over.width) + 20) * 4
        XCTAssertGreaterThan(abs(Int(w[line]) - Int(a[line])), 32, "the host's line is not in the picture under it")
    }

    // MARK: - What the picture over the hosts leaves out (TODO 190, 20)

    /// **A plain active layer alone over the picture stays in it, under the layers above it** — the
    /// owner, Dec 5: *"it displayed the current layer on top for a second and then rendered properly"*,
    /// after hiding a layer with an HSV Shift above his active one; and Dec 3 (TODO 20): *"it renders the
    /// bottom layer on top of the layer on top of it"*. The picture the hosts draw over is the whole frame
    /// — the active layer's ink at its own place, the black line above it on top — and its host draws
    /// only the ink no picture holds yet. Watched failing with `leavesLeftOutOfThePicture` answering the
    /// run: the picture was the frame without the red, which the host then drew over the black.
    func testAPlainActiveLayerStaysInThePictureUnderTheLayersAbove() throws {
        let manager = CanvasFixture.manager(layerCount: 2)
        CanvasFixture.setBakedContent(manager, layerIndex: 0,
                                      CanvasFixture.solidImage(.red, rect: CGRect(x: 8, y: 8, width: 40, height: 12)))
        CanvasFixture.setBakedContent(manager, layerIndex: 1,
                                      CanvasFixture.solidImage(.black, rect: CGRect(x: 20, y: 4, width: 8, height: 20)))
        manager.addValueLayer(effect: .brightnessContrast(.init(brightness: 1.2, contrast: 0.8)))
        manager.currentLayerIndex = 0
        let tree = manager.renderTree(atFrame: 0)
        let run = manager.liveHostRun(tree: tree)
        XCTAssertEqual(run, [0], "PREMISE: the active layer alone draws itself")
        XCTAssertFalse(manager.liveHostsSitBetweenTheHalves(run, in: tree), "PREMISE: an effect above: over the picture")

        let hidden = manager.leavesLeftOutOfThePicture(run: run)
        XCTAssertEqual(hidden, [], "the active layer's ink stays in the picture")
        let recipe = try XCTUnwrap(manager.makeSandwichRecipe(atFrame: 0, over: hidden))
        let over = try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(recipe.compositeBands()?.first ?? nil)))
        let whole = try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(
            manager.makeRenderRequest(atFrame: 0, includeBackground: true).flatMap(Compositor.composite))))
        XCTAssertEqual(over.count, whole.count, "one size")
        let delta = zip(over, whole).map { abs(Int($0) - Int($1)) }.max() ?? 255
        XCTAssertLessThanOrEqual(delta, 1, "the picture is the whole frame, in order")
        // Where the black crosses the red, the picture is dark: the layer above is on top.
        let width = Int(try XCTUnwrap(manager.canvasSize).width)
        let crossing = (14 * width + 24) * 4
        XCTAssertLessThan(Int(over[crossing]), 64, "the layer above is drawn over the active layer")
    }

    /// **An active layer that blends or is clipped goes over a picture that holds it exactly** (TODO 190).
    /// A host draws its layer plain — no blend mode, no clip — so between the halves a selected Multiply
    /// layer showed its blue post unmultiplied for as long as the bake took, 40 s on the owner-sized scene
    /// (`HideSceneUITests`). Over the picture with its leaf kept in, the picture is the frame and the host
    /// draws only the ink no picture holds yet. A plain active layer under plain layers keeps the halves;
    /// so does an eraser stroke in flight, whose host must draw the committed ink, at its place in the
    /// stack. Watched failing with the predicate asking only the band above.
    func testAnActiveLayerThatBlendsGoesOverAPictureThatHoldsIt() throws {
        let manager = CanvasFixture.manager(layerCount: 2)
        CanvasFixture.setBakedContent(manager, layerIndex: 0,
                                      CanvasFixture.solidImage(.red, rect: CGRect(x: 8, y: 8, width: 40, height: 12)))
        CanvasFixture.setBakedContent(manager, layerIndex: 1,
                                      CanvasFixture.solidImage(.blue, rect: CGRect(x: 20, y: 4, width: 8, height: 20)))
        manager.currentLayerIndex = 1
        func sitsBetween() -> Bool {
            let tree = manager.renderTree(atFrame: 0)
            return manager.liveHostsSitBetweenTheHalves(manager.liveHostRun(tree: tree), in: tree)
        }
        XCTAssertEqual(manager.liveHostRun(tree: manager.renderTree(atFrame: 0)), [1],
                       "PREMISE: the active layer alone draws itself")
        XCTAssertTrue(sitsBetween(), "PREMISE: plain, nothing above")

        manager.setLayerBlendMode(layerIndex: 1, to: .multiply)
        XCTAssertFalse(sitsBetween(), "a host draws its layer plain: a Multiply active layer between the halves is unmultiplied")
        let hidden = manager.leavesLeftOutOfThePicture(run: [1])
        XCTAssertEqual(hidden, [], "its ink stays in the picture, multiplied")
        let recipe = try XCTUnwrap(manager.makeSandwichRecipe(atFrame: 0, over: hidden))
        let over = try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(recipe.compositeBands()?.first ?? nil)))
        let whole = try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(
            manager.makeRenderRequest(atFrame: 0, includeBackground: true).flatMap(Compositor.composite))))
        XCTAssertEqual(over.count, whole.count, "one size")
        XCTAssertLessThanOrEqual(zip(over, whole).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1,
                                 "the picture is the whole frame")
        // Where the blue crosses the red the frame is dark: multiplied, not the plain blue a host draws.
        let width = Int(try XCTUnwrap(manager.canvasSize).width)
        let crossing = (14 * width + 24) * 4
        XCTAssertLessThan(Int(over[crossing + 2]), 64, "the post is multiplied over the band")

        manager.selectedTool = .eraser
        manager.strokeIsLive = true
        XCTAssertTrue(sitsBetween(), "an eraser stroke in flight keeps the halves: its host draws the ink at its place")
        manager.strokeIsLive = false
        manager.selectedTool = .pen

        manager.setLayerBlendMode(layerIndex: 1, to: .clipToBelow)
        XCTAssertFalse(sitsBetween(), "a host draws its layer unclipped: a clipped active layer goes over the picture too")
        manager.setLayerBlendMode(layerIndex: 1, to: .normal)
        XCTAssertTrue(sitsBetween(), "back to plain")
    }

    /// **Left out only where a host must draw its committed ink itself** — an eraser stroke in flight on
    /// the active layer (its window replaces the ink beneath it, which a picture holding that ink would
    /// show through the erase), or a host besides it (a lasso float's hole). The eraser merely selected,
    /// or a pen stroke in flight, keeps it in.
    func testTheActiveLayerIsLeftOutOnlyForAnEraserStrokeOrAnotherHost() {
        let s = guideStack()
        s.manager.setLayerBlendMode(layerIndex: s.above, to: .multiply)
        let run = s.manager.liveHostRun(tree: s.tree)
        XCTAssertEqual(run, [s.drawing], "PREMISE")
        s.manager.selectedTool = .pen
        s.manager.strokeIsLive = true
        XCTAssertEqual(s.manager.leavesLeftOutOfThePicture(run: run), [], "a pen stroke only adds ink: over it")
        s.manager.strokeIsLive = false
        s.manager.selectedTool = .eraser
        XCTAssertEqual(s.manager.leavesLeftOutOfThePicture(run: run), [], "an eraser at rest erases nothing yet")
        s.manager.strokeIsLive = true
        XCTAssertEqual(s.manager.leavesLeftOutOfThePicture(run: run), [s.drawing], "an eraser stroke in flight")
        s.manager.strokeIsLive = false
        s.manager.selectedTool = .pen

        s.manager.selection = Selection(path: CGPath(rect: CGRect(x: 4, y: 24, width: 56, height: 16), transform: nil),
                                        bounds: CGRect(x: 4, y: 24, width: 56, height: 16))
        XCTAssertTrue(s.manager.beginVectorLassoMove(), "PREMISE: the loop catches the drawing's line")
        let floating = s.manager.liveHostRun(tree: s.tree)
        XCTAssertEqual(floating, [s.drawing], "PREMISE: the float's host is the active one")
        XCTAssertEqual(s.manager.leavesLeftOutOfThePicture(run: floating), [s.drawing],
                       "a float's host draws the hole its cel does not have yet")
    }

    /// A run that is not in the tree makes no picture rather than one with the run's ink drawn twice.
    func testNoPictureForAHostThatIsNotALeaf() {
        let s = guideStack()
        s.manager.layers[s.drawing].isVisible = false
        XCTAssertNotNil(s.manager.makeSandwichRecipe(atFrame: 0, over: [s.drawing]), "hidden is still a leaf")
        XCTAssertNil(s.manager.makeSandwichRecipe(atFrame: 0, over: [99]))
        // An empty run is not this case: it is the whole frame under an effect layer's preview
        // (`testAGradedVectorLayersPreviewIsOverTheWholeFrame`).
    }

    // MARK: - (c) An effect layer is never the middle

    private let grade = Effect.brightnessContrast(.init(brightness: 1.2, contrast: 1.5))

    /// **A selected effect layer names no host** — TODO (165). A Guide has no pixels of its own: its
    /// lines exist only in the composite, so a pair cut around it has an empty middle and leaves them
    /// out for as long as an edit's bake is on its way (the grid blinking under a slider). The canvas
    /// then holds the bake's picture, which is the whole frame. Watched failing with the active layer
    /// put back into the run unconditionally.
    func testASelectedEffectLayerIsNotAHost() {
        let s = guideStack()
        s.manager.currentLayerIndex = s.above
        s.manager.addValueLayer(effect: grade)
        XCTAssertEqual(s.manager.currentLayerIndex, 3, "PREMISE: the grade lands on top, selected")
        XCTAssertEqual(s.manager.liveHostRun(tree: s.tree), [])
        XCTAssertEqual(s.manager.liveMaskHosts(tree: s.tree), [], "a value layer's grade has no ink to preview")
    }

    /// **A selected transformation layer stays the middle**: its leaf draws nothing, and the pose it
    /// carries is already in the leaves beneath it, so a pair cut around it is the exact picture — and
    /// it is the pair a lifted Move box's bands hand over to (`SandwichPresentation.Held`).
    func testASelectedPoseStaysTheMiddle() {
        let s = guideStack()
        s.manager.addTransformLayer()
        let pose = s.manager.currentLayerIndex
        XCTAssertEqual(s.manager.layers[pose].kind, .transform, "PREMISE: selected")
        XCTAssertEqual(s.manager.liveHostRun(tree: s.tree), [pose])
    }

    /// **A selected vector layer that carries a grade names no host either** — TODO (17): its ink is
    /// only the mask of where the grade applies (EFFECT_BACKDROP.md §2.4), so a host drawing it would
    /// put the ink on the canvas plain over the picture, which is what the owner saw while an edit's
    /// bake was on its way. Asked at an identity setting too (HSV at hue 0, nothing graded): there is
    /// no setting at which the ink becomes a picture. Watched failing with the vector layer put back in
    /// the run (`isAnEffectLayer` read as `!kind.holdsPixels && …`).
    func testASelectedVectorLayerWithAGradeIsNotAHost() {
        for effect in [grade, Effect.hsvShift(Effect.HSVShift()), .hsvShift(Effect.HSVShift(hueDegrees: 2))] {
            let s = guideStack()
            s.manager.setLayerEffect(layerIndex: s.drawing, to: effect)
            XCTAssertNotNil(s.manager.layers[s.drawing].layerEffect, "PREMISE: the vector layer carries \(effect)")
            XCTAssertTrue(s.manager.layers[s.drawing].isAnEffectLayer, "\(effect)")
            XCTAssertEqual(s.manager.liveHostRun(tree: s.tree), [], "\(effect)")
            // …but it does draw over the picture: the stroke in flight and a lifted one until its grade
            // bakes are the live-stroke preview, in their own colour (owner, Dec 3) — with its leaf, and
            // so its committed grade, left in the composite.
            XCTAssertEqual(s.manager.liveMaskHosts(tree: s.tree), [s.drawing], "\(effect)")
        }
    }

    /// **The picture under a graded vector layer's preview is the whole frame** — its own leaf in it,
    /// grading with the committed mask — and a plain layer names no mask host. Watched failing with
    /// `makeSandwichRecipe(over:)` refusing an empty run (no pair, so no preview at all).
    func testAGradedVectorLayersPreviewIsOverTheWholeFrame() throws {
        let s = guideStack()
        XCTAssertEqual(s.manager.liveMaskHosts(tree: s.tree), [], "a plain vector layer")
        s.manager.setLayerEffect(layerIndex: s.drawing, to: .hsvShift(Effect.HSVShift(hueDegrees: 120)))
        let recipe = try XCTUnwrap(s.manager.makeSandwichRecipe(atFrame: 0, over: []),
                                   "an empty run over the hosts is the whole frame")
        XCTAssertEqual(recipe.bands.count, 1)
        XCTAssertEqual(recipe.bands[0], recipe.tree,
                       "no leaf is hidden: the graded layer's grade stays in the picture")
        let hidden = try XCTUnwrap(s.manager.makeSandwichRecipe(atFrame: 0, over: [s.drawing]))
        XCTAssertNotEqual(hidden.bands[0], hidden.tree, "PREMISE: hiding a leaf changes the band")
    }

    /// **Every other layer is its own host**: a drawing layer's host shows its ink and a flat colour's
    /// its background, so neither may lose the middle to the rules above.
    func testEveryLayerButAnEffectLayerIsItsOwnHost() {
        let s = guideStack()
        XCTAssertEqual(s.manager.liveHostRun(tree: s.tree), [s.drawing], "a plain vector layer")
        s.manager.setLayerEffect(layerIndex: s.above, to: grade)
        XCTAssertEqual(s.manager.liveHostRun(tree: s.tree), [s.drawing], "a plain vector layer under a graded one")

        s.manager.addValueLayer()
        let flat = s.manager.currentLayerIndex
        XCTAssertNotNil(s.manager.layers[flat].valueFill, "PREMISE: a flat colour")
        XCTAssertEqual(s.manager.liveHostRun(tree: s.tree), [flat], "a flat colour")

        let raster = CanvasFixture.manager(layerCount: 2)
        raster.currentLayerIndex = 1
        XCTAssertEqual(raster.liveHostRun(tree: raster.renderTree(atFrame: 0)), [1], "a raster layer")
    }
}
