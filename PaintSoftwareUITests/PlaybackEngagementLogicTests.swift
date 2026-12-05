import XCTest
import UIKit

/// **Why an ordinary document played at ~5 fps and then killed the app** — the owner's report of
/// 2026-09-08, on `Test1`: two frames, a few Normal-mode layers, 4096², on repeat, fully baked.
///
/// > *"What I got was it considerably lagging, making the main thread stutter like wild, getting
/// > worse as time went on, and eventually crashing the app after a few seconds... I was noticing
/// > that when it is doing the frame switching, some layers would render but not others due to how
/// > laggy it was, which is very weird as every layer should all be prebaked."*
///
/// The canvas is now always the bake or the merged pictures (SCHEDULER_DESIGN.md §6 S5), so what is
/// left to pin is the model's side: a step is a flip until it settles, and **a blanked host asks for no
/// render** — `reconcileLayers` hands each host its new cel per flip, and before TODO (53)'s fix
/// `StrokeCanvasView.refreshDisplay` rasterized it into a view a zero-alpha mask throws away.
///
/// **These are model and pure-value assertions, so they say nothing about what is on screen.** What
/// blanks a host is `CanvasView.updateSandwich`, which is not in this target;
/// `PlaybackBakeUITests` is the arm that drives it.
@MainActor
final class PlaybackEngagementLogicTests: XCTestCase {

    private var storedBudget: Int?

    override func setUp() {
        super.setUp()
        storedBudget = CompositorBudget.budgetOverrideBytes
    }

    override func tearDown() {
        // `Compositor.backend`'s discipline, for `budgetOverrideBytes`' own doc comment's reason: it
        // is process-wide and a suite that left it armed would publish another suite's figures at a
        // budget nobody chose. Restored to what was there, not to nil.
        CompositorBudget.budgetOverrideBytes = storedBudget
        VectorRenderCache.removeAll()
        super.tearDown()
    }

    // MARK: - The fixture

    /// The owner's document, reduced to the fields that decide any of this: `frames` frames,
    /// `layers` vector layers, **one cel per layer per frame** so that a flip genuinely changes
    /// every host's content, and nothing else at all — no blend mode, no mask, no effect, no folder,
    /// no pose. That is what makes `needsCompositorOnCanvas` false, and false is the bug.
    private func plainDocument(layers: Int, frames: Int, canvas: CGSize) -> CanvasManager {
        let manager = CanvasManager()
        manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
        manager.canvasSize = canvas
        for layerIndex in 0..<layers {
            manager.addVectorLayer()
            manager.layers[layerIndex].cels = (0..<frames).map { frame in
                let cel = Cel(id: UUID(), startFrame: frame, frameCount: 1,
                              raster: .empty(size: canvas), vector: .empty(size: canvas))
                cel.vector?.addStroke(Self.ink(layer: layerIndex, frame: frame, canvas: canvas))
                return cel
            }
        }
        manager.currentLayerIndex = 0
        manager.currentFrame = 0
        return manager
    }

    /// One deterministic diagonal per (layer, frame), so no two cels are the same picture and a
    /// memo cannot dedupe them by accident.
    private static func ink(layer: Int, frame: Int, canvas: CGSize) -> VectorStroke {
        let inset = canvas.width / 8
        let y = inset + (canvas.height - 2 * inset) * CGFloat(layer * 3 + frame + 1) / 12
        return VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                            color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                            size: 24, opacity: 1,
                            samples: StrokeSamples([VectorSample(x: inset, y: y, pressure: 1),
                                                    VectorSample(x: canvas.width - inset, y: y, pressure: 1)],
                                                   channels: .pressureOnly))
    }

    /// Every vector canvas the document holds, in flip order.
    private func canvases(_ manager: CanvasManager) -> [VectorCanvas] {
        manager.layers.flatMap { $0.cels.compactMap(\.vector) }
    }

    /// One frame flip: every layer's host is handed the cel that covers `frame`, and
    /// `StrokeCanvasView.refreshDisplay` asks that cel's canvas for a picture.
    ///
    /// Faithful to `refreshDisplay` rather than to an idea of it: the same `cachedRender()`, the
    /// same `DeferredVectorRender.step`, and — for `.rasterize` — the same
    /// `render(quality:ifStillAtVersion:)` the background queue calls. Synchronous here, which
    /// changes how much overlaps and not how much is done.
    @discardableResult
    private func flip(_ manager: CanvasManager, to frame: Int, hostIsBlanked: Bool) -> Int {
        var rasterized = 0
        for (layerIndex, layer) in manager.layers.enumerated() {
            guard let celIndex = manager.activeCelIndex(inLayer: layerIndex, atFrame: frame),
                  let canvas = layer.cels[celIndex].vector else { continue }
            let cached = canvas.cachedRender()
            switch DeferredVectorRender.step(for: cached, pending: nil,
                                             hostIsBlanked: hostIsBlanked,
                                             waitingForTheRender: false) {
            case .rasterize(let version):
                _ = canvas.render(quality: .full, ifStillAtVersion: version)
                rasterized += 1
            case .showNow, .wait, .blankedByTheComposite:
                break
            }
        }
        return rasterized
    }

    private func totalRasterizations(_ manager: CanvasManager) -> Int {
        canvases(manager).reduce(0) { $0 + $1.rasterizations }
    }

    // MARK: - A step is a flip

    /// **A frame step is a flip until it settles** (2026-11-18): the owner's *"frames are already
    /// baked, so a step should show the baked frame at once"*. Until the playhead has been still for
    /// `frameStepSettleSeconds`, or a touch that edits arrives first, the live pair is not re-minted.
    func testAFrameStepIsAFlipUntilItSettlesOrATouchEdits() {
        let manager = plainDocument(layers: 3, frames: 3, canvas: CGSize(width: 256, height: 256))
        manager.stepFrame(by: 1)
        XCTAssertEqual(manager.currentFrame, 1, "Setup: the step moved the playhead")
        XCTAssertTrue(manager.framesAreFlipping, "a step is a flip")

        RunLoop.main.run(until: Date().addingTimeInterval(CanvasManager.frameStepSettleSeconds + 0.3))
        XCTAssertFalse(manager.framesAreFlipping, "a still playhead has settled")

        manager.goToFrame(2)
        XCTAssertTrue(manager.framesAreFlipping, "a ruler tap is a step too")
        manager.canvasInteractionBegan()
        XCTAssertFalse(manager.framesAreFlipping, "a touch that edits needs the layers at once")

        manager.goToFrame(2)
        XCTAssertFalse(manager.framesAreFlipping, "landing where the playhead already is is no step")
        manager.play()
        manager.stopPlayback()
        XCTAssertFalse(manager.framesAreFlipping, "playing's entry jump leaves nothing to settle after it")
    }

    // MARK: - A blanked host asks for nothing

    /// **What the fix is worth, as a count of canvas-sized rasterizations rather than a duration.**
    /// Same document, same laps, same starved budget as the arm above; the only thing that changes
    /// is whether the compositor is drawing these layers.
    ///
    /// Zero is the number the owner's requirement is written in — *"the only time complexity for
    /// playback I can see should be canvas size"* — because a per-layer render is exactly the term
    /// that is not canvas size.
    func testAPlaybackFlipAsksForNoVectorRenderWhileTheCompositorIsDrawing() {
        let canvas = CGSize(width: 512, height: 512)
        CompositorBudget.budgetOverrideBytes = CompositorBudget.textureBytes(for: canvas) * 2
        let manager = plainDocument(layers: 3, frames: 2, canvas: canvas)
        VectorRenderCache.removeAll()

        manager.play()

        for _ in 0..<3 {
            for frame in 0..<2 {
                autoreleasepool {
                    manager.currentFrame = frame
                    XCTAssertEqual(flip(manager, to: frame, hostIsBlanked: true), 0,
                                   "A blanked host rasterized at frame \(frame)")
                }
            }
        }
        manager.stopPlayback()

        XCTAssertEqual(totalRasterizations(manager), 0,
                       "Six laps over three layers cost \(totalRasterizations(manager)) canvas-sized "
                       + "renders; the bake is the picture and nothing else may be drawn")
        XCTAssertEqual(canvases(manager).reduce(0) { $0 + $1.cachedImageBytes }, 0,
                       "…and nothing was memoized, so there is nothing for the next flip to evict — "
                       + "asked of this document's own canvases rather than of the process-wide "
                       + "figure, which another suite's live cel would also be in")
    }
}
