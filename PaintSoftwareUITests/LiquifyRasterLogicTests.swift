import XCTest
import UIKit
import IOSurface

final class LiquifyRasterLogicTests: XCTestCase {
    private let size = CanvasFixture.canvasSize
    private func image(_ color: UIColor = .red) -> UIImage {
        UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { ctx in
            color.setFill(); ctx.fill(CGRect(x: 20, y: 18, width: 9, height: 12))
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 52, y: 52, width: 5, height: 5))
        }
    }
    private func bytes(_ image: UIImage) throws -> [UInt8] {
        try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(try XCTUnwrap(image.cgImage), width: Int(image.size.width), height: Int(image.size.height)))
    }
    private func held(_ manager: CanvasManager, layer: Int) throws -> LiquifySession {
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 40, opacity: 1)
        var session = try XCTUnwrap(manager.beginLiquify(layerID: manager.layers[layer].id, profile: profile, size: 40, seed: 7))
        session.samples = StrokeSamples([VectorSample(x: 24, y: 24), VectorSample(x: 38, y: 24)], channels: .pressureOnly)
        session.window = CGRect(x: 0, y: 0, width: 60, height: 48)
        manager.holdLiquify(&session)
        return session
    }
    /// Waits on the main run loop until no Liquify stroke is held — its lift landed or was dropped.
    private func waitForLift(_ manager: CanvasManager) {
        let landed = NSPredicate { _, _ in manager.heldLiquify == nil }
        wait(for: [XCTNSPredicateExpectation(predicate: landed, object: nil)], timeout: 20)
    }
    func testRasterGestureHoldsThenMovesBothPixelTiersAsOneUndo() throws {
        let manager = CanvasFixture.manager()
        let rasterImage = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { ctx in
            UIColor.green.setFill(); ctx.fill(CGRect(x: 20, y: 28, width: 9, height: 7))
        }
        let bakedImage = image(.red)
        let bakedSource = try CanvasFixture.rasterSource(bakedImage)
        manager.layers[0].cels[0].raster = try CanvasFixture.rasterTexture(rasterImage, size: size, strokeCount: 1)
        manager.layers[0].cels[0].bakedImage = bakedSource
        manager.history.removeAll()
        let before = try bytes(UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { _ in
            bakedImage.draw(at: .zero); rasterImage.draw(at: .zero)
        })
        let sourceRaster = manager.layers[0].cels[0].raster
        let session = try held(manager, layer: 0)
        XCTAssertTrue(manager.layers[0].cels[0].raster === sourceRaster, "preview leaves saved pixel tiers alone")
        XCTAssertTrue(manager.layers[0].cels[0].bakedImage === bakedSource)
        manager.commitLiquify(session)
        waitForLift(manager)
        let after = try bytes(manager.layers[0].cels[0].raster.renderToUIImage().get())
        XCTAssertNotEqual(after, before, "the drawn rectangle moves")
        let green = stride(from: 0, to: after.count, by: 4).filter { after[$0 + 1] > 180 && after[$0] < 60 && after[$0 + 2] < 60 }.count
        let red = stride(from: 0, to: after.count, by: 4).filter { after[$0] > 180 && after[$0 + 1] < 60 && after[$0 + 2] < 60 }.count
        XCTAssertGreaterThan(green, 15, "visible paint from the live raster tier survives the move")
        XCTAssertGreaterThan(red, 15, "visible paint from the baked tier survives the move")
        XCTAssertNil(manager.layers[0].cels[0].bakedImage, "raster landing remains eraseable")
        XCTAssertEqual(Array(after[((54 * 64 + 54) * 4)..<((54 * 64 + 54) * 4 + 4)]), Array(before[((54 * 64 + 54) * 4)..<((54 * 64 + 54) * 4 + 4)]), "distant pixel island stays exact")
        XCTAssertEqual(manager.history.undo(), .liquify)
        XCTAssertTrue(manager.layers[0].cels[0].raster === sourceRaster)
        XCTAssertTrue(manager.layers[0].cels[0].bakedImage === bakedSource)
        XCTAssertNil(manager.history.undo(), "one gesture has one history entry")
        XCTAssertEqual(manager.history.redo(), .liquify)
        XCTAssertEqual(try bytes(manager.layers[0].cels[0].raster.renderToUIImage().get()), after)
    }
    func testMixedCelMovesInkAndBackingTogetherButKeepsEditableImage() throws {
        let manager = CanvasFixture.manager(); manager.addVectorLayer()
        let canvas = try XCTUnwrap(manager.layers[1].cels[0].vector)
        let ink = VectorStroke(brush: TestBrushes.hardRound, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 4, opacity: 1,
            samples: StrokeSamples([VectorSample(x: 20, y: 24), VectorSample(x: 30, y: 24)], channels: .pressureOnly))
        let editable = VectorImageElement(source: try CanvasFixture.placedSource(image(.yellow)), transform: LayerTransform(position: CGPoint(x: 32, y: 32), scale: 1, rotation: 0))
        canvas.restoreElements([.stroke(ink), .image(editable)], changedInk: nil)
        let backing = image()
        let backingSource = try CanvasFixture.rasterSource(backing)
        manager.layers[1].cels[0].bakedImage = backingSource
        manager.history.removeAll()
        let session = try held(manager, layer: 1)
        manager.commitLiquify(session)
        waitForLift(manager)
        guard case .stroke(let moved) = canvas.elements[0], case .image(let kept) = canvas.elements[1] else { return XCTFail("typed objects remain editable") }
        XCTAssertNotEqual(moved.samples, ink.samples)
        XCTAssertEqual(kept.id, editable.id); XCTAssertEqual(kept.transform, editable.transform)
        XCTAssertTrue(kept.source === editable.source)
        let after = try bytes(try XCTUnwrap(manager.layers[1].cels[0].bakedImage?.resolveImage().get()))
        XCTAssertNotEqual(after, try bytes(backing))
        XCTAssertFalse(manager.layers[1].cels[0].raster.hasContent, "mixed vector backing has one pixel tier")
        XCTAssertEqual(manager.history.undo(), .liquify)
        guard case .stroke(let undone) = canvas.elements[0] else { return XCTFail("ink") }
        XCTAssertEqual(undone.samples, ink.samples)
        XCTAssertTrue(manager.layers[1].cels[0].bakedImage === backingSource)
        XCTAssertNil(manager.history.undo())
        XCTAssertEqual(manager.history.redo(), .liquify)
        XCTAssertEqual(try bytes(try XCTUnwrap(manager.layers[1].cels[0].bakedImage?.resolveImage().get())), after)
    }
    /// Liquify is not allowed on an in-between (owner, Dec 4): the gesture is refused before it starts, with a
    /// notice, and nothing — recipe, pixels or history — changes.
    func testLiquifyOnAnInBetweenIsRefusedWithANoticeAndChangesNothing() throws {
        let manager = CanvasFixture.manager(); manager.addVectorLayer(); manager.addVectorLayer()
        let refs = (0...1).map { InterpolationReference(layerID: manager.layers[$0].id, celID: manager.layers[$0].cels[0].id) }
        let recipe = InterpolationRecipe(references: refs, t: 0.37)
        manager.layers[2].cels[0].interpolation = recipe
        let backingSource = try CanvasFixture.rasterSource(image())
        manager.layers[2].cels[0].bakedImage = backingSource
        manager.history.removeAll()
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 40, opacity: 1)
        XCTAssertNil(manager.beginLiquify(layerID: manager.layers[2].id, profile: profile, size: 40, seed: 7))
        XCTAssertEqual(manager.notice?.code, "cannotLiquifyDerivedFrame")
        XCTAssertNil(manager.heldLiquify)
        XCTAssertEqual(manager.layers[2].cels[0].interpolation?.contentFingerprint, recipe.contentFingerprint)
        XCTAssertTrue(manager.layers[2].cels[0].bakedImage === backingSource)
        XCTAssertNil(manager.history.undo(), "a refused gesture leaves no history")
        XCTAssertNotNil(manager.beginLiquify(layerID: manager.layers[1].id, profile: profile, size: 40, seed: 7),
                        "PREMISE: a keyframe on the same scene still liquifies")
    }

    /// A lift whose cel picture cannot be read (its backing file went away after touch-down) is said, and writes
    /// nothing — never a partial picture.
    @MainActor
    func testAFailedLiftIsSaidAndWritesNothing() throws {
        let manager = CanvasFixture.manager()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("liquify-unreadable-\(UUID()).png")
        try XCTUnwrap(image().pngData()).write(to: url)
        let backing = try ProjectStore.RasterBacking.protect(url, using: .shared).get()
        let beforeSource = RasterSource.backed(by: backing, using: .shared)
        manager.layers[0].cels[0].bakedImage = beforeSource
        manager.history.removeAll()
        let session = try held(manager, layer: 0)
        try FileManager.default.removeItem(at: backing.url)
        manager.commitLiquify(session)
        waitForLift(manager)
        XCTAssertEqual(manager.notice?.code, "drawingSourceUnavailable", "the failure is said")
        XCTAssertTrue(manager.layers[0].cels[0].bakedImage === beforeSource)
        XCTAssertFalse(manager.history.canUndo)
        XCTAssertNil(manager.liveCelContentEdits.first)
    }

    /// **A lift refused for memory says memory** (LIQUIFY.md §8 L4: the notice names the cause): the cel's pixels live
    /// in a residency with room for one picture and no way to make more, so the new picture cannot be admitted.
    @MainActor
    func testALiftRefusedForMemorySaysSoAndWritesNothing() throws {
        let manager = CanvasFixture.manager()
        // The memory manager is asked on every allocation (`RasterResidency.makeRoom`): it lets the cel's picture be
        // made, then refuses — so the lift's new picture cannot be admitted.
        final class Valve { var open = true }
        let valve = Valve()
        let tight = RasterResidency(budgetBytes: Int(size.width) * Int(size.height) * 16, makeRoom: { _ in valve.open })
        let made = RasterSource.render(size: size, using: tight) { context in
            context.setFillColor(UIColor.red.cgColor); context.fill(CGRect(x: 20, y: 18, width: 9, height: 12))
            return true
        }
        guard case .success(let beforeSource) = made else { return XCTFail("PREMISE: the source is made: \(made)") }
        valve.open = false
        manager.layers[0].cels[0].bakedImage = beforeSource
        manager.history.removeAll()
        let session = try held(manager, layer: 0)
        manager.commitLiquify(session)
        waitForLift(manager)
        XCTAssertEqual(manager.notice?.code, "liquifyNeedsMemory", "the refusal names memory")
        XCTAssertEqual(manager.notice?.message.contains("memory for Liquify"), true)
        XCTAssertTrue(manager.layers[0].cels[0].bakedImage === beforeSource)
        XCTAssertFalse(manager.history.canUndo)
    }

    /// **Undo during the lift stops the lift** (SCHEDULER.md rule 4): the press takes the stroke back, its lift's cancel
    /// token is set so the replay stops at its next tile, and nothing lands.
    @MainActor
    func testUndoDuringTheLiftCancelsTheReplayAndNothingLands() throws {
        let manager = CanvasFixture.manager()
        let beforeSource = try CanvasFixture.rasterSource(image())
        manager.layers[0].cels[0].bakedImage = beforeSource
        manager.history.removeAll()
        let session = try held(manager, layer: 0)
        manager.commitLiquify(session)
        let token = try XCTUnwrap(manager.heldLiquify?.liftCancel)
        XCTAssertFalse(token.isCancelled, "PREMISE: the lift is running")
        XCTAssertTrue(manager.takeBackLiquify())
        XCTAssertTrue(token.isCancelled, "the lift is told to stop")
        let landed = manager.liquifyLift.landedCount
        let idle = NSPredicate { _, _ in !manager.liquifyLift.isBusy }
        wait(for: [XCTNSPredicateExpectation(predicate: idle, object: nil)], timeout: 20)
        XCTAssertLessThanOrEqual(manager.liquifyLift.landedCount, landed + 1)
        XCTAssertTrue(manager.layers[0].cels[0].bakedImage === beforeSource, "nothing lands")
        XCTAssertFalse(manager.history.canUndo)
    }

    /// **A stroke drawn while the lift computes lands after it** (owner, Dec 6: drawn at once, never refused). The raster
    /// stroke's edit is admitted (any other edit is still refused out loud); its landing runs once the Liquify has landed,
    /// over the lifted pixels; an Undo pressed while it waits queues behind it and undoes the stroke, the next the Liquify.
    @MainActor
    func testAStrokeDrawnDuringTheLiftLandsAfterItAndUndoTakesItThenTheLiquify() throws {
        let manager = CanvasFixture.manager()
        manager.layers[0].cels[0].raster = try CanvasFixture.rasterTexture(image(.green), size: size, strokeCount: 1)
        manager.history.removeAll()
        let source = manager.layers[0].cels[0].raster
        let session = try held(manager, layer: 0)
        manager.commitLiquify(session)
        XCTAssertEqual(manager.heldLiquify?.lifting, true, "PREMISE: the lift is computing")
        XCTAssertNotNil(manager.prepareCanvasEdit(strokeBehindLift: true)?.commit(), "a raster stroke starts at once")
        XCTAssertEqual(manager.prepareCanvasEdit(strokeBehindLift: true)?.commit(), true)
        manager.notice = nil
        XCTAssertNil(manager.prepareCanvasEdit(), "any other edit still waits for the lift, out loud")
        XCTAssertEqual(manager.notice?.code, "drawingSourceUnavailable")

        // The stroke's landing, as `StrokeCanvasView.landRasterStroke` makes it: a dot written over the cel's pixels as
        // they are when it runs, one undo step.
        var landedOver: RasterLayerTexture?
        var liquifyStepFirst = false
        XCTAssertTrue(manager.landAfterLiquify {
            let cel = manager.layers[0].cels[0]
            landedOver = cel.raster
            liquifyStepFirst = manager.history.canUndo
            guard let lifted = try? cel.raster.renderToUIImage().get(),
                  let stroked = try? CanvasFixture.rasterTexture(
                    UIGraphicsImageRenderer(size: self.size, format: PixelOps.transparentFormat()).image { ctx in
                        lifted.draw(at: .zero); UIColor.black.setFill(); ctx.fill(CGRect(x: 2, y: 2, width: 4, height: 4))
                    }, size: self.size, strokeCount: cel.raster.strokeCount + 1) else { return }
            manager.registerUndoableCelChange(layerID: manager.layers[0].id, celID: cel.id,
                oldRaster: cel.raster, oldBaked: cel.bakedImage, newRaster: stroked, newBaked: cel.bakedImage,
                label: .brushStroke)
        })
        // Pressed while the stroke waits: queued behind it, never taking the Liquify back from under it.
        let token = try XCTUnwrap(manager.heldLiquify?.liftCancel)
        manager.undo()
        XCTAssertFalse(token.isCancelled, "the lift is not cancelled while a stroke waits behind it")
        let undone = NSPredicate { _, _ in manager.history.canRedo }
        wait(for: [XCTNSPredicateExpectation(predicate: undone, object: nil)], timeout: 20)

        let lifted = try XCTUnwrap(landedOver)
        XCTAssertFalse(lifted === source, "the stroke landed over the lifted pixels, not the touch-down ones")
        XCTAssertTrue(liquifyStepFirst, "the Liquify's step was there before the stroke's")
        XCTAssertEqual(manager.landingsBehindLiquify, 0)
        XCTAssertTrue(manager.layers[0].cels[0].raster === lifted, "the queued Undo took the stroke back, not the Liquify")
        XCTAssertEqual(manager.history.undo(), .liquify, "the next Undo takes the Liquify back")
        XCTAssertTrue(manager.layers[0].cels[0].raster === source, "the next Undo takes the Liquify back")
        XCTAssertFalse(manager.history.canUndo, "two steps: the Liquify, then the stroke")
    }

    /// **The lift writes its tiles and nothing else** (owner, Dec 7: its cost must not follow the canvas; LIQUIFY.md
    /// §8.4). On a canvas three tiles wide, a grab at the top left: the new version differs from the old only inside
    /// the map's written tiles, a dot two tiles away is exact, and the old version — the one Undo puts back — is
    /// byte-for-byte what it was.
    func testTheLiftWritesOnlyTheMapsTilesAndLeavesTheOldVersionAlone() throws {
        let size = CGSize(width: 1300, height: 600)
        let old = try RasterSource.render(size: size, using: .shared) { context in
            context.setFillColor(UIColor.red.cgColor); context.fill(CGRect(x: 20, y: 18, width: 9, height: 12))
            context.setFillColor(UIColor.blue.cgColor); context.fill(CGRect(x: 1200, y: 500, width: 6, height: 6))
            return true
        }.get()
        func rgba(_ source: RasterSource) throws -> [UInt8] {
            try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(XCTUnwrap(source.resolveImage().get().cgImage),
                                                                    width: 1300, height: 600))
        }
        let before = try rgba(old)
        let field = LiquifyField(LiquifyDeformation(brush: TestBrushes.hardRound, size: 40, power: 1, mode: .push, seed: 7,
            samples: StrokeSamples([VectorSample(x: 24, y: 24), VectorSample(x: 38, y: 24)], channels: .pressureOnly)))
        let map = try XCTUnwrap(LiquifyDabs.makeMap(for: field, in: .identity))
        guard case .made = LiquifyDabs.fill(map, with: field, in: .identity) else { return XCTFail("PREMISE: the map fills") }
        let written = map.tiles.keys.map { map.cellRect($0).intersection(map.rect) }
        XCTAssertFalse(written.isEmpty)
        guard case .moved(let new?, nil) = CelPixelSnapshot(rasterSource: old, bakedSource: nil, size: size)
            .liquified(by: field) else { return XCTFail("the lift moves the raster tier") }
        let after = try rgba(new)
        XCTAssertNotEqual(after, before, "PREMISE: the grab moved ink")
        XCTAssertEqual(try rgba(old), before, "the old version is unchanged")
        var outside = 0
        for y in 0..<600 {
            for x in 0..<1300 where !written.contains(where: { $0.contains(CGPoint(x: x, y: y)) }) {
                let at = (y * 1300 + x) * 4
                if after[at..<at + 4] != before[at..<at + 4] { outside += 1 }
            }
        }
        XCTAssertEqual(outside, 0, "no pixel outside the written tiles changed")
        let dot = (502 * 1300 + 1202) * 4
        XCTAssertEqual(Array(after[dot..<dot + 4]), [0, 0, 255, 255], "the far dot is exact")
    }

    /// **Both tiers land flattened into the raster tier** — a raster cel's content at rest is in its raster tier alone,
    /// or the eraser cannot reach it — and the picture is the one a single-tier cel holding the same composite makes.
    func testATwoTierLiftLandsFlattenedAndDrawsWhatOneTierWould() throws {
        let bakedSource = try CanvasFixture.rasterSource(image(.red))
        let ink = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { ctx in
            UIColor.green.setFill(); ctx.fill(CGRect(x: 26, y: 20, width: 9, height: 7))
        }
        let rasterSource = try CanvasFixture.rasterSource(ink)
        let flat = try CanvasFixture.rasterSource(UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat())
            .image { _ in image(.red).draw(at: .zero); ink.draw(at: .zero) })
        let field = LiquifyField(LiquifyDeformation(brush: TestBrushes.hardRound, size: 40, power: 1, mode: .push, seed: 7,
            samples: StrokeSamples([VectorSample(x: 24, y: 24), VectorSample(x: 38, y: 24)], channels: .pressureOnly)))
        guard case .moved(let two?, nil) = CelPixelSnapshot(rasterSource: rasterSource, bakedSource: bakedSource,
                                                             size: size).liquified(by: field),
              case .moved(let one?, nil) = CelPixelSnapshot(rasterSource: flat, bakedSource: nil, size: size)
                .liquified(by: field) else { return XCTFail("both lifts move the raster tier and leave no baked tier") }
        XCTAssertEqual(try bytes(two.resolveImage().get()), try bytes(one.resolveImage().get()))
    }

    /// **A second Liquify drawn while the first one's lift computes** (owner, Dec 7: allowed, never refused): it is
    /// followed from touch-down, reads the first one's lifted pixels once they land, lifts after it, and Undo takes it
    /// back first, then the first.
    @MainActor
    func testASecondLiquifyDuringTheLiftReadsItsPixelsAndUndoesFirst() throws {
        let manager = CanvasFixture.manager()
        manager.layers[0].cels[0].raster = try CanvasFixture.rasterTexture(image(.green), size: size, strokeCount: 1)
        manager.history.removeAll()
        let source = manager.layers[0].cels[0].raster
        manager.commitLiquify(try held(manager, layer: 0))
        XCTAssertEqual(manager.heldLiquify?.lifting, true, "PREMISE: the lift is computing")
        manager.notice = nil
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 40, opacity: 1)
        var second = try XCTUnwrap(manager.beginLiquify(layerID: manager.layers[0].id, profile: profile, size: 40, seed: 8),
                                   "a second Liquify starts at once")
        XCTAssertNil(second.source, "its source is read once the lift ahead has landed")
        XCTAssertTrue(manager.liquifyLiftPending)
        second.samples = StrokeSamples([VectorSample(x: 40, y: 24), VectorSample(x: 50, y: 30)], channels: .pressureOnly)
        second.window = CGRect(x: 0, y: 0, width: 64, height: 64)
        manager.holdLiquify(&second)
        manager.commitLiquify(second)
        let done = NSPredicate { _, _ in manager.heldLiquify == nil && !manager.liquifyLiftPending }
        wait(for: [XCTNSPredicateExpectation(predicate: done, object: nil)], timeout: 20)
        XCTAssertNil(manager.notice, "nothing was refused")
        XCTAssertEqual(manager.landingsBehindLiquify, 0)
        let both = try bytes(manager.layers[0].cels[0].raster.renderToUIImage().get())
        XCTAssertEqual(manager.history.undo(), .liquify, "Undo takes the second Liquify back")
        let first = manager.layers[0].cels[0].raster
        XCTAssertFalse(first === source, "the second read the first one's lifted pixels")
        XCTAssertNotEqual(try bytes(first.renderToUIImage().get()), both, "the second moved them further")
        XCTAssertEqual(manager.history.undo(), .liquify, "the next Undo takes the first back")
        XCTAssertTrue(manager.layers[0].cels[0].raster === source)
        XCTAssertFalse(manager.history.canUndo, "two steps")
    }

    @MainActor
    func testStreamArrivalIsNotACommitButRealInkChangeStillRejectsAStaleGesture() throws {
        for change in ["display", "pixels", "document"] {
            let manager = CanvasFixture.manager(); manager.addVectorLayer()
            let canvas = try XCTUnwrap(manager.layers[1].cels[0].vector)
            let stream = VectorStreamElement(naturalSize: CGSize(width: 8, height: 8), host: "fixture", port: 47301,
                sourceLabel: "fixture", rendersInPlace: true,
                transform: LayerTransform(position: CGPoint(x: 24, y: 24), scale: 1, rotation: 0))
            canvas.elements = [.stream(stream)]; canvas.bumpVersion()
            canvas.setStreamFrame(id: stream.id, image: image(.green), index: 1)
            if change != "display" { manager.layers[1].cels[0].bakedImage = try CanvasFixture.rasterSource(image()) }
            let original = manager.layers[1].cels[0]
            let revisions = CelContentRevisions()
            let beforeRevision = revisions.observe(original)
            let identity = CelContentIdentity(original)
            manager.history.removeAll()
            let session = try held(manager, layer: 1)
            canvas.setStreamFrame(id: stream.id, image: image(.blue), index: 2)
            XCTAssertEqual(CelContentIdentity(manager.layers[1].cels[0]), identity, "a laptop picture is display state")
            XCTAssertEqual(revisions.committed(canvas), beforeRevision)
            XCTAssertEqual(revisions.observe(manager.layers[1].cels[0]), beforeRevision, "stream arrival cannot turn cancellation into a landing")
            if change == "document" {
                let ink = VectorStroke(brush: TestBrushes.hardRound, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 3, opacity: 1,
                    samples: StrokeSamples([VectorSample(x: 3, y: 50), VectorSample(x: 10, y: 50)], channels: .pressureOnly))
                canvas.addStroke(ink)
                XCTAssertNotEqual(CelContentIdentity(manager.layers[1].cels[0]), identity)
            }
            manager.commitLiquify(session)
            waitForLift(manager)
            if change == "pixels" {
                XCTAssertTrue(manager.history.canUndo, "a live frame must not reject a genuine pixel edit")
                XCTAssertNotEqual(try bytes(try XCTUnwrap(manager.layers[1].cels[0].bakedImage?.resolveImage().get())), try bytes(try XCTUnwrap(original.bakedImage?.resolveImage().get())))
            } else {
                XCTAssertFalse(manager.history.canUndo, "untouched or stale input makes no Liquify history entry")
                XCTAssertTrue(manager.layers[1].cels[0].bakedImage === original.bakedImage)
                if change == "document" { XCTAssertEqual(canvas.elements.count, 2, "stale field must not overwrite newer ink") }
            }
        }
    }

    @MainActor
    func testTheLivePictureOfAPosedRasterOrMixedCelIsTheCelAsShown() throws {
        try assertPosedWindow(mixed: false, pixels: true)
        try assertPosedWindow(mixed: true, pixels: true)
    }

    @MainActor
    func testTheLivePictureOfPosedInkIsTheInkAsShown() throws {
        try assertPosedWindow(mixed: true, pixels: false)
    }

    func testBackingLiftConjugatesTheGestureThroughItsIndependentPlacement() throws {
        var cel = CanvasFixture.manager().layers[0].cels[0]
        cel.bakedImage = try CanvasFixture.rasterSource(image())
        let snapshot = try XCTUnwrap(CelPixelSnapshot(cel: cel))
        let samples = [VectorSample(x: 24, y: 24), VectorSample(x: 32, y: 24)]
        func field(offset: CGPoint) -> LiquifyField {
            let shifted = samples.map { VectorSample(x: $0.point.x + offset.x, y: $0.point.y + offset.y) }
            return LiquifyField(LiquifyDeformation(brush: TestBrushes.hardRound, size: 40, power: 1,
                mode: .push, seed: 7, samples: StrokeSamples(shifted, channels: .pressureOnly)))
        }
        guard case .moved(_, let rest?) = snapshot.liquified(by: field(offset: .zero)) else {
            return XCTFail("the reference actually moves painted pixels")
        }
        let offset = CGPoint(x: 9, y: 4)
        let bridge = PoseMap.affine(CGAffineTransform(translationX: offset.x, y: offset.y))
        guard case .moved(_, let placed?) = snapshot.liquified(by: field(offset: offset), through: bridge) else {
            return XCTFail("the placed gesture moves painted pixels")
        }
        XCTAssertEqual(placed.size, rest.size, "the new picture stays in the backing's own coordinates")
        XCTAssertEqual(try bytes(placed.resolveImage().get()), try bytes(rest.resolveImage().get()),
            "a layer placement changes the field's coordinates without moving the brush away from the backing")
    }

    @MainActor
    private func assertPosedWindow(mixed: Bool, pixels: Bool) throws {
        let manager = CanvasFixture.manager()
        manager.layers[0].cels[0].bakedImage = try pixels ? CanvasFixture.rasterSource(image()) : nil
        if mixed {
            manager.layers[0].kind = .vector
            let ink = VectorStroke(brush: TestBrushes.hardRound, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 0.83), size: 3.4, opacity: 0.83,
                samples: StrokeSamples([VectorSample(x: 8, y: 36), VectorSample(x: 44, y: 36)], channels: .pressureOnly))
            let editable = VectorImageElement(source: try CanvasFixture.placedSource(image(.green)),
                transform: LayerTransform(position: CGPoint(x: 55, y: 15), scale: 0.1, rotation: 0))
            manager.layers[0].cels[0].vector = VectorCanvas(size: size, elements: [.stroke(ink), .image(editable)])
        }
        manager.addTransformLayer(name: "pose")
        let affine = CGAffineTransform(scaleX: 0.8, y: 0.8).concatenating(CGAffineTransform(rotationAngle: 0.15))
            .concatenating(CGAffineTransform(translationX: 10, y: 7))
        manager.layers[1].transform = LayerPose(pose: PoseQuad(box: CGRect(origin: .zero, size: size), mappedBy: affine), mode: .move)
        manager.addVectorLayer(name: "screen")
        let canvas = try XCTUnwrap(manager.layers[2].cels[0].vector)
        let stream = VectorStreamElement(naturalSize: CGSize(width: 8, height: 8), host: "fixture", port: 47301,
            sourceLabel: "fixture", rendersInPlace: true,
            transform: LayerTransform(position: CGPoint(x: 55, y: 55), scale: 1, rotation: 0))
        canvas.elements = [.stream(stream)]; canvas.bumpVersion()
        canvas.setStreamFrame(id: stream.id, image: image(.blue), index: 1)
        manager.currentLayerIndex = 0
        let initialCel = manager.layers[0].cels[0]
        let initialPlacement = manager.celContentPlacement(forLayerID: manager.layers[0].id)
        let unchanged = try XCTUnwrap(PixelOps.rasterize(cel: initialCel, canvasSize: size, memoize: false,
            derived: manager.derivedCelContent(for: initialCel, atFrame: manager.currentFrame, inheriting: initialPlacement.backing),
            pose: initialPlacement.backing))
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 40, opacity: 1)
        let session = try XCTUnwrap(manager.beginLiquify(layerID: manager.layers[0].id, profile: profile, size: 40, seed: 7,
            screen: (visible: CGRect(origin: .zero, size: size), pixelsPerPoint: 1)))
        XCTAssertNotNil(session.placement.ink, "PREMISE: the layer is posed")
        let live = try XCTUnwrap(session.live)
        XCTAssertEqual(live.region, CGRect(origin: .zero, size: size))
        let picture = try XCTUnwrap(session.touchDownPicture(for: live, from: XCTUnwrap(session.source)))
        let expected = try bytes(unchanged)
        XCTAssertEqual(picture.count, expected.count)
        let worst = zip(picture, expected).map { abs(Int($0) - Int($1)) }.max() ?? 0
        XCTAssertLessThanOrEqual(worst, 1,
            "the live lane starts from the \(mixed ? "mixed" : "raster") cel as the artist sees it through its pose")
    }

    func testPanelReplacementRedrawsBothTiersAcrossIndependentPoseWindows() throws {
        for opacityEdit in [false, true] {
            let manager = CanvasFixture.manager(); manager.addVectorLayer()
            let canvas = try XCTUnwrap(manager.layers[1].cels[0].vector)
            func stroke(_ a: CGFloat, _ b: CGFloat, color: CodableColor) -> VectorStroke {
                VectorStroke(brush: TestBrushes.hardRound, color: color, size: 4, opacity: 1,
                    samples: StrokeSamples([VectorSample(x: a, y: 16), VectorSample(x: b, y: 16)], channels: .pressureOnly))
            }
            let target = stroke(12, 20, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1))
            let other = stroke(1, 5, color: CodableColor(red: 0, green: 0, blue: 1, alpha: 1))
            canvas.restoreElements([.stroke(other), .stroke(target)], changedInk: nil)
            manager.layers[1].cels[0].bakedImage = try CanvasFixture.rasterSource(UIGraphicsImageRenderer(size: size,
                format: PixelOps.transparentFormat()).image { ctx in UIColor.red.setFill(); ctx.fill(CGRect(origin: .zero, size: size)) })
            let box = CGRect(origin: .zero, size: size)
            CanvasFixture.setPoseTrack(manager, layerID: manager.layers[1].id,
                celID: manager.layers[1].cels[0].id, channel: .cel,
                CanvasFixture.poseTrack([(0, PoseQuad(restingIn: box)),
                    (6, PoseQuad(box: box, mappedBy: .init(translationX: 12, y: 0)))], interpolation: .linear))
            manager.currentFrame = 6
            func committed() throws -> UIImage {
                let cel = manager.layers[1].cels[0]
                return try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: size, memoize: false,
                    derived: manager.derivedCelContent(for: cel, atFrame: manager.currentFrame)))
            }
            let before = try committed()
            let original = canvas.elements
            var changed = target
            if opacityEdit { changed.opacity = 0.35 }
            else { changed.color = CodableColor(red: 0, green: 1, blue: 0, alpha: 1) }
            let final: [VectorElement] = [.stroke(other), .stroke(changed)]
            var panel = manager.beginElementEdit(layerID: manager.layers[1].id, celID: manager.layers[1].cels[0].id,
                vectorCanvas: canvas, elementsBefore: original, rewriting: [target.id], extreme: final)
            manager.holdElementEdit(final, in: &panel)
            let live = try XCTUnwrap(manager.liveCelContentEdits.first)
            let placement = manager.celContentPlacement(forLayerID: manager.layers[1].id)
            let presented = try XCTUnwrap(live.presentation(placement: placement))
            let actual = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { ctx in
                before.draw(at: .zero)
                live.displaySource(placement: placement, canvasSize: size)(ctx.cgContext, box)
            }
            manager.recordElementEdit(panel, finalElements: final, label: .liquify)
            let truth = try committed()
            let crop = try XCTUnwrap(PixelOps.copiedSubimage(of: truth, in: presented.window))
            for (name, image) in [("held-window", presented.image), ("committed-window", crop),
                                  ("shown-cel", actual), ("committed-cel", truth)] {
                let attachment = XCTAttachment(image: image)
                attachment.name = "independent-poses-\(opacityEdit ? "opacity" : "colour")-\(name)"
                attachment.lifetime = .keepAlways; add(attachment)
            }
            XCTAssertTrue(try bytes(presented.image) == bytes(crop), "the actual host window includes backing beside posed ink and unrelated ink in the backing lobe")
            XCTAssertTrue(try bytes(actual) == bytes(truth), "Colour and Opacity stream replacements redraw the complete cel throughout their shared footprint")
        }
    }

    @MainActor
    func testPosedAdditiveWindowKeepsFractionalOpacityInWholeAndStreamStrips() throws {
        defer { PixelOps.clearRasterizeCache() }
        let manager = CanvasFixture.manager()
        let rect = CGRect(x: 12, y: 18, width: 20, height: 16)
        let patch = UIGraphicsImageRenderer(size: rect.size, format: PixelOps.transparentFormat()).image { context in
            UIColor.red.setFill(); context.fill(CGRect(origin: .zero, size: rect.size))
        }
        let opacity: CGFloat = 0.37
        let pose = PoseMap(CGAffineTransform(translationX: 8, y: 0))
        let ink = PixelOps.InkWindow(image: patch, rect: rect, canvasSize: size,
            opacity: opacity, replacesBase: false, pose: pose)
        let display = PixelOps.CelDisplay(windows: [ink])
        let cel = manager.layers[0].cels[0]
        let frozen = PixelOps.FrozenCel(cel: cel, derived: nil, quality: .full, display: display)
        let expected = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { _ in
            patch.draw(in: rect.offsetBy(dx: 8, dy: 0), blendMode: .normal, alpha: opacity)
        }
        let reference = try bytes(expected)
        XCTAssertEqual(reference[(24 * 64 + 26) * 4 + 3], 94, "PREMISE: the independent picture has fractional coverage")
        let direct = try XCTUnwrap(PixelOps.rasterize(frozen, canvasSize: size, quality: .full))
        XCTAssertEqual(zip(try bytes(direct), reference).filter { $0 != $1 }.count, 0,
            "posed scratch opacity must reach the final sampler tile draw")
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: false,
            liveDisplay: [manager.layers[0].id: display]))
        let band = CGRect(x: 0, y: 20, width: size.width, height: 10)
        let strip = recipe.windowed(to: band)
        let actual = UIImage(cgImage: try XCTUnwrap(Compositor.composite(strip.resolve(), resolving: .coreGraphics)))
        let crop = try XCTUnwrap(PixelOps.copiedSubimage(of: expected, in: band))
        XCTAssertEqual(zip(try bytes(actual), try bytes(crop)).filter { $0 != $1 }.count, 0,
            "the stream recipe's translated strip retains the same fractional scratch pixels")
    }

    @MainActor
    private func posedRasterRefusalFixture() throws -> CanvasManager {
        let manager = CanvasFixture.manager()
        manager.layers[0].cels[0].bakedImage = try CanvasFixture.rasterSource(image())
        manager.addTransformLayer(name: "Raster pose")
        manager.layers[1].transform = LayerPose(pose: PoseQuad(box: CGRect(origin: .zero, size: size),
            mappedBy: CGAffineTransform(translationX: 8, y: 0)), mode: .move)
        manager.currentLayerIndex = 0
        manager.history.removeAll()
        PixelOps.clearRasterizeCache()
        return manager
    }

    @MainActor
    func testPosedRasterRefusalPreservesSelectionAndSourceBeforeLiftOrDuplicate() throws {
        defer { CompositorBudget.budgetOverrideBytes = nil; PixelOps.clearRasterizeCache() }
        for duplicate in [false, true] {
            CompositorBudget.budgetOverrideBytes = nil
            let manager = try posedRasterRefusalFixture()
            let original = manager.layers[0].cels[0]
            let loop = CGRect(x: 24, y: 14, width: 24, height: 24)
            manager.selection = Selection(path: CGPath(rect: loop, transform: nil), bounds: loop)
            let selection = try XCTUnwrap(manager.selection)
            XCTAssertNotNil(manager.inkPose(forLayerID: manager.layers[0].id), "PREMISE: the pixels are shown through a real pose")
            CompositorBudget.budgetOverrideBytes = 1
            if duplicate { manager.beginDuplicate() } else { manager.beginMove() }
            manager.settleMove()
            XCTAssertNil(manager.floatingPiece, "a refused posed picture cannot become an empty or partial lifted piece")
            XCTAssertEqual(manager.layers.count, 2, "refused Duplicate must not insert a layer")
            XCTAssertTrue(manager.layers[0].cels[0].raster === original.raster)
            XCTAssertTrue(manager.layers[0].cels[0].bakedImage === original.bakedImage)
            XCTAssertEqual(manager.selection?.path, selection.path, "refusal preserves the artist's selection")
            XCTAssertEqual(manager.history.currentCost, 0, "a refused lift records no document edit")
        }
    }

    @MainActor
    func testPosedRasterRefusalPreservesFloatingPictureAtLanding() throws {
        defer { CompositorBudget.budgetOverrideBytes = nil; PixelOps.clearRasterizeCache() }
        let manager = try posedRasterRefusalFixture()
        let loop = CGRect(x: 24, y: 14, width: 24, height: 24)
        manager.selection = Selection(path: CGPath(rect: loop, transform: nil), bounds: loop)
        manager.beginMove()
        manager.settleMove()
        let piece = try XCTUnwrap(manager.floatingPiece, "PREMISE: an ordinary posed lift succeeds before resource pressure")
        XCTAssertNotNil(piece.landingPose)
        let selected = try XCTUnwrap(manager.selection)
        let source = manager.layers[0].cels[0]
        let history = manager.history.currentCost
        PixelOps.clearRasterizeCache()
        CompositorBudget.budgetOverrideBytes = 1
        // The set-down is accepted and computed on its lane; it cannot complete, so the piece stays up.
        XCTAssertTrue(manager.commitFloatingPieceIfNeeded(), "the set-down is accepted")
        manager.settleMove()
        XCTAssertTrue(manager.floatingPiece?.pieceImage === piece.pieceImage, "keep the actual held picture on screen")
        XCTAssertEqual(manager.floatingPiece?.transform, piece.transform)
        XCTAssertEqual(manager.selection?.path, selected.path)
        XCTAssertTrue(manager.layers[0].cels[0].raster === source.raster)
        XCTAssertTrue(manager.layers[0].cels[0].bakedImage === source.bakedImage)
        XCTAssertEqual(manager.history.currentCost, history)
    }

    @MainActor
    private func posedBakeRefusalFixture() throws -> CanvasManager {
        let manager = CanvasFixture.manager(layerCount: 0)
        manager.addLayer(name: "Pixels")
        manager.layers[0].cels[0].bakedImage = try CanvasFixture.rasterSource(image())
        manager.addVectorLayer(name: "Native ink")
        manager.layers[1].cels[0].vector?.addStroke(VectorStroke(brush: TestBrushes.hardRound,
            color: .init(red: 0, green: 0, blue: 0, alpha: 1), size: 4, opacity: 1,
            samples: StrokeSamples([VectorSample(x: 12, y: 12), VectorSample(x: 24, y: 12)], channels: .pressureOnly)))
        manager.addTransformLayer(name: "Pose")
        manager.layers[2].transform = LayerPose(pose: PoseQuad(box: CGRect(origin: .zero, size: size),
            mappedBy: CGAffineTransform(translationX: 8, y: 0)), mode: .move)
        return manager
    }

    @MainActor
    func testPosedRasterRefusalRollsBackBakeWithoutConsumingPoseOrHistory() throws {
        defer { CompositorBudget.budgetOverrideBytes = nil; PixelOps.clearRasterizeCache() }
        let manager = try posedBakeRefusalFixture()
        let vector = try XCTUnwrap(manager.layers[1].cels[0].vector)
        let baker = manager.layers[2].id, ids = manager.layers.map(\.id)
        let pixels = manager.layers[0].cels[0]
        let originalInk = vector.elements
        guard case .plan(let plan) = manager.bakePlan(forLayerID: baker) else { return XCTFail("PREMISE: the transform has a valid bake plan") }
        XCTAssertEqual(plan.layers.map(\.layerID), [manager.layers[1].id, manager.layers[0].id],
            "PREMISE: native ink is rewritten before the raster portion refuses")
        manager.history.removeAll(); PixelOps.clearRasterizeCache()
        CompositorBudget.budgetOverrideBytes = 1
        let result = manager.bakeLayer(id: baker)
        if case .baked = result { XCTFail("the failed raster portion must refuse the entire Bake") }
        XCTAssertEqual(manager.layers.map(\.id), ids, "the transform layer and every drawing remain")
        XCTAssertTrue(manager.layers[1].cels[0].vector === vector, "rollback also restores the native tier that ran before raster refusal")
        let restoredInk = manager.layers[1].cels[0].vector?.elements ?? []
        XCTAssertTrue(restoredInk.count == originalInk.count && zip(restoredInk, originalInk).allSatisfy {
            $0.id == $1.id && $0.hasSameGeometry(as: $1)
        }, "rollback restores the original native drawing")
        XCTAssertTrue(manager.layers[0].cels[0].raster === pixels.raster)
        XCTAssertTrue(manager.layers[0].cels[0].bakedImage === pixels.bakedImage)
        XCTAssertEqual(manager.history.currentCost, 0)
    }

    @MainActor
    func testPosedRasterRefusalRejectsCompositeRatherThanTreatingRequiredLeafAsEmpty() throws {
        defer { CompositorBudget.budgetOverrideBytes = nil; PixelOps.clearRasterizeCache() }
        let manager = try posedRasterRefusalFixture()
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 0, includeBackground: false))
        guard case .cel(let required)? = recipe.leaves[0]?.content else { return XCTFail("PREMISE: the frame actually requires this cel") }
        XCTAssertNotNil(required.pose)
        XCTAssertNotNil(required.bakedImage, "PREMISE: required painted pixels are distinct from an empty leaf")
        XCTAssertNotNil(Compositor.composite(recipe.resolve(), resolving: .coreGraphics), "PREMISE: the same scene renders before resource pressure")
        PixelOps.clearRasterizeCache()
        CompositorBudget.budgetOverrideBytes = 1
        XCTAssertNil(Compositor.composite(recipe.resolve(), resolving: .coreGraphics),
            "required raster refusal reaches the existing optional frame result; a missing leaf is not transparency")
        let empty = CanvasFixture.manager()
        let emptyRecipe = try XCTUnwrap(empty.makeFrameRecipe(atFrame: 0, includeBackground: false))
        XCTAssertNotNil(Compositor.composite(emptyRecipe.resolve(), resolving: .coreGraphics),
            "an actually empty leaf remains a valid transparent frame under the same budget")
    }

    @MainActor
    func testNestedBakeRefusalRestoresItsEntryStateAndPreservesPendingCrop() throws {
        defer { CompositorBudget.budgetOverrideBytes = nil; PixelOps.clearRasterizeCache() }
        let manager = try posedBakeRefusalFixture()
        let vector = try XCTUnwrap(manager.layers[1].cels[0].vector)
        manager.layers[1].name = "Before gesture"
        guard case .plan(let plan) = manager.bakePlan(forLayerID: manager.layers[2].id) else { return XCTFail("valid Bake") }
        XCTAssertEqual(plan.layers.map(\.layerID), [manager.layers[1].id, manager.layers[0].id],
            "PREMISE: the failed transaction has already changed native ink")
        manager.history.removeAll()
        manager.beginStructureGesture()
        manager.layers[1].name = "Earlier gesture edit"
        var crop = KeyframeCrop()
        crop.record(channel: "cel.x", frames: [8])
        manager.noteKeyframeCrop(crop)
        XCTAssertNotNil(manager.gestureSnapshot, "PREMISE: the enclosing gesture owns its own baseline")
        CompositorBudget.budgetOverrideBytes = 1
        if case .baked = manager.bakeLayer(id: manager.layers[2].id) { XCTFail("nested Bake must decline") }
        XCTAssertTrue(manager.layers[1].cels[0].vector === vector, "a failed nested Bake restores its entry drawing")
        XCTAssertEqual(manager.layers[1].name, "Earlier gesture edit", "rollback must not consume the enclosing gesture's earlier edit")
        XCTAssertEqual(manager.pendingKeyframeCrop, crop, "rollback preserves a crop already owned by the enclosing gesture")
        XCTAssertNotNil(manager.gestureSnapshot, "the enclosing gesture remains open")
        XCTAssertEqual(manager.history.currentCost, 0)
        CompositorBudget.budgetOverrideBytes = nil
        manager.commitStructureGesture(label: .renameLayer)
        XCTAssertEqual(manager.history.undo(), .renameLayer)
        XCTAssertEqual(manager.layers[1].name, "Before gesture")
        XCTAssertTrue(manager.layers[1].cels[0].vector === vector)
        XCTAssertNil(manager.history.undo(), "only the earlier gesture was recorded")
    }

    @MainActor
    func testLandingAllocationRefusalKeepsHeldPixelsAndAcceptsValidTransparency() throws {
        defer { MemoryBudget.shared.availableOverrideBytes = nil }
        let blank = CanvasFixture.manager()
        blank.beginMove()
        blank.settleMove()
        XCTAssertNotNil(blank.floatingPiece, "PREMISE: transparent pixels can be a valid held image")
        XCTAssertTrue(blank.commitFloatingPieceIfNeeded())
        blank.settleMove()
        XCTAssertTrue(blank.layers[0].cels[0].raster.hasContent,
            "a valid transparent landing owns an allocated context")

        let manager = CanvasFixture.manager()
        manager.layers[0].cels[0].bakedImage = try CanvasFixture.rasterSource(image())
        manager.history.removeAll()
        manager.beginMove()
        manager.settleMove()
        let piece = try XCTUnwrap(manager.floatingPiece)
        XCTAssertNil(piece.landingPose, "PREMISE: this checks the final texture allocation after unposed rendering")
        let original = manager.layers[0].cels[0]
        MemoryBudget.shared.availableOverrideBytes = 1
        // As background work — an answer is never refused (TODO 13), so the refusal path is reached as R3
        XCTAssertFalse(JobClass.$outsideAJob.withValue(.later) { manager.commitFloatingPieceIfNeeded() })
        XCTAssertTrue(manager.floatingPiece?.pieceImage === piece.pieceImage)
        XCTAssertTrue(manager.layers[0].cels[0].raster === original.raster)
        XCTAssertTrue(manager.layers[0].cels[0].bakedImage === original.bakedImage)
        XCTAssertEqual(manager.history.currentCost, 0)
    }

    @MainActor
    func testRefusedLandingSurvivesAnotherMoveDuplicateOrBake() throws {
        defer { MemoryBudget.shared.availableOverrideBytes = nil }
        for action in ["move", "duplicate", "bake"] {
            MemoryBudget.shared.availableOverrideBytes = nil
            let manager = CanvasFixture.manager(layerCount: 0)
            manager.addVectorLayer(name: "Native ink")
            let vector = try XCTUnwrap(manager.layers[0].cels[0].vector)
            vector.addStroke(VectorStroke(brush: TestBrushes.hardRound,
                color: .init(red: 0, green: 0, blue: 0, alpha: 1), size: 4, opacity: 1,
                samples: StrokeSamples([VectorSample(x: 12, y: 12), VectorSample(x: 24, y: 12)], channels: .pressureOnly)))
            manager.addTransformLayer(name: "Native pose")
            manager.layers[1].transform = LayerPose(pose: PoseQuad(box: CGRect(origin: .zero, size: size),
                mappedBy: CGAffineTransform(translationX: 8, y: 0)), mode: .move)
            let baker = manager.layers[1].id
            manager.addLayer(name: "Held pixels")
            manager.layers[2].cels[0].bakedImage = try CanvasFixture.rasterSource(image())
            manager.currentLayerIndex = 2
            let loop = CGRect(x: 24, y: 14, width: 24, height: 24)
            manager.selection = Selection(path: CGPath(rect: loop, transform: nil), bounds: loop)
            manager.beginMove()
            manager.settleMove()
            manager.floatingPiece?.transform.position.x += 5
            manager.floatingPiece?.transform.position.y += 3
            let piece = try XCTUnwrap(manager.floatingPiece)
            XCTAssertNil(piece.landingPose, "PREMISE: held pixels sit above the native-only Bake scope")
            guard case .plan(let plan) = manager.bakePlan(forLayerID: baker) else { return XCTFail("valid native Bake") }
            XCTAssertEqual(plan.layers.map(\.layerID), [manager.layers[0].id])
            let ids = manager.layers.map(\.id), selected = manager.selection?.path
            manager.history.removeAll()
            MemoryBudget.shared.availableOverrideBytes = 1
            // As background work — an answer is never refused (TODO 13), so the refusal path is reached as R3
            JobClass.$outsideAJob.withValue(.later) {
                switch action {
                case "move": manager.beginMove(); manager.settleMove()
                case "duplicate": manager.beginDuplicate()
                default:
                    if case .baked = manager.bakeLayer(id: baker) { XCTFail("Bake must wait for the held pixels to land") }
                }
            }
            XCTAssertTrue(manager.floatingPiece?.pieceImage === piece.pieceImage, "\(action) keeps the refused held picture")
            XCTAssertEqual(manager.floatingPiece?.transform, piece.transform, "\(action) preserves its displacement")
            XCTAssertEqual(manager.layers.map(\.id), ids, "\(action) cannot insert or remove a layer after refusal")
            XCTAssertTrue(manager.layers[0].cels[0].vector === vector, "\(action) cannot rewrite native ink after refusal")
            XCTAssertEqual(manager.selection?.path, selected)
            XCTAssertEqual(manager.currentLayerIndex, 2)
            XCTAssertEqual(manager.history.currentCost, 0)
        }
    }

    @MainActor
    func testRefusedLandingPreservesDocumentContextSizeAndTool() throws {
        defer { MemoryBudget.shared.availableOverrideBytes = nil }
        for action in ["resize", "frame", "layer", "eyedropper", "delete"] {
            MemoryBudget.shared.availableOverrideBytes = nil
            let manager = CanvasFixture.manager(layerCount: 2)
            manager.currentLayerIndex = 0
            manager.layers[0].cels[0].bakedImage = try CanvasFixture.rasterSource(image())
            manager.beginMove()
            manager.settleMove()
            manager.floatingPiece?.transform.position.x += 5
            let piece = try XCTUnwrap(manager.floatingPiece), original = manager.layers[0].cels[0]
            let canvasSize = manager.canvasSize, tool = manager.selectedTool, ids = manager.layers.map(\.id)
            XCTAssertNil(manager.activeCelID(inLayer: 0, atFrame: original.endFrame),
                "PREMISE: the frame action leaves the held cel rather than ticking inside it")
            manager.history.removeAll()
            MemoryBudget.shared.availableOverrideBytes = 1
            // As background work — an answer is never refused (TODO 13), so the refusal path is reached as R3
            JobClass.$outsideAJob.withValue(.later) {
                switch action {
                case "resize": XCTAssertFalse(manager.resizeCanvas(to: CGSize(width: 96, height: 96)))
                case "frame": manager.currentFrame = original.endFrame
                case "layer": manager.currentLayerIndex = 1
                case "delete": manager.deleteLayer(at: 0)
                default: manager.selectEyedropper()
                }
            }
            XCTAssertEqual(manager.canvasSize, canvasSize, "\(action) must wait for the held landing")
            XCTAssertEqual(manager.currentLayerIndex, 0)
            XCTAssertEqual(manager.currentFrame, 0)
            XCTAssertEqual(manager.selectedTool, tool)
            XCTAssertEqual(manager.layers.map(\.id), ids)
            XCTAssertTrue(manager.floatingPiece?.pieceImage === piece.pieceImage)
            XCTAssertEqual(manager.floatingPiece?.transform, piece.transform)
            XCTAssertTrue(manager.layers[0].cels[0].raster === original.raster)
            XCTAssertTrue(manager.layers[0].cels[0].bakedImage === original.bakedImage)
            XCTAssertEqual(manager.history.currentCost, 0)
        }
    }

    @MainActor
    func testRefusedLandingCompletesWithNilWithoutSnapshottingTheHeldPicture() throws {
        defer { MemoryBudget.shared.availableOverrideBytes = nil }
        let manager = CanvasFixture.manager()
        manager.layers[0].cels[0].bakedImage = try CanvasFixture.rasterSource(image())
        manager.beginMove()
        manager.settleMove()
        manager.floatingPiece?.transform.position.x += 5
        let piece = try XCTUnwrap(manager.floatingPiece)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Held.paintproj")
        var completionCalls = 0
        var landed: URL?
        MemoryBudget.shared.availableOverrideBytes = 1
        // As background work — an answer is never refused (TODO 13), so the refusal path is reached as R3
        let decision = JobClass.$outsideAJob.withValue(.later) {
            ProjectStore.save(manager, to: url) { destination in
                completionCalls += 1
                landed = destination
            }
        }
        XCTAssertEqual(decision, .refused, "the actual save entry refuses its snapshot while pixels cannot land")
        XCTAssertEqual(completionCalls, 1, "Refusal terminates exactly one attempt synchronously")
        XCTAssertNil(landed, "A refused save cannot authorize gallery navigation")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(manager.floatingPiece?.pieceImage === piece.pieceImage)
        XCTAssertEqual(manager.floatingPiece?.transform, piece.transform)
    }

    func testFrozenReplacementStampsOnlyRewrittenInkInsideTheWindow() throws {
        let canvas = VectorCanvas(size: CGSize(width: 256, height: 256))
        func mark(_ y: CGFloat) -> VectorStroke {
            VectorStroke(brush: TestBrushes.hardRound, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 3, opacity: 1,
                samples: StrokeSamples([VectorSample(x: 10, y: y), VectorSample(x: 230, y: y)], channels: .pressureOnly))
        }
        let target = mark(48)
        canvas.addStroke(target)
        for y in 80..<180 { canvas.addStroke(mark(CGFloat(y))) }
        _ = canvas.render()
        var replacement = canvas.elements
        guard case .stroke(var changed) = replacement[0] else { return XCTFail("ink") }
        changed.samples = mark(16).samples
        changed.color = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        replacement[0] = .stroke(changed)
        let window = CGRect(x: 0, y: 8, width: 240, height: 16)
        let frozen = canvas.freezeDisplay(referenceIDs: [], replacing: replacement, rewriting: [target.id])
        var work: Int?, oneStrokeWork: Int?
        let actual = UIGraphicsImageRenderer(size: window.size, format: PixelOps.transparentFormat()).image { ctx in
            work = frozen.draw(into: ctx.cgContext, frameRect: CGRect(x: 0, y: -window.minY, width: 256, height: 256), quality: .full)
        }
        let one = VectorCanvas(size: CGSize(width: 256, height: 256), elements: [.stroke(changed)]).freeze(quality: .full)
        let expected = UIGraphicsImageRenderer(size: window.size, format: PixelOps.transparentFormat()).image { ctx in
            oneStrokeWork = one.draw(into: ctx.cgContext, frameRect: CGRect(x: 0, y: -window.minY, width: 256, height: 256), quality: .full)
        }
        let measured = try XCTUnwrap(work), oneMeasured = try XCTUnwrap(oneStrokeWork)
        XCTAssertGreaterThan(oneMeasured, 0, "PREMISE: the rewritten stroke is really stamped")
        XCTAssertEqual(measured, oneMeasured, "100 distant measured strokes must cost no extra dabs on a held tick")
        XCTAssertEqual(try bytes(actual), try bytes(expected), "changed ink cannot reuse its stale footprint/content")
    }

    @MainActor
    func testDelayedBaseCoverageSurvivesDisplayTicksAndSupersededRequests() throws {
        let manager = CanvasFixture.manager(); manager.addVectorLayer()
        let canvas = try XCTUnwrap(manager.layers[1].cels[0].vector)
        let stream = VectorStreamElement(naturalSize: CGSize(width: 8, height: 8), host: "fixture", port: 47301,
            sourceLabel: "fixture", rendersInPlace: true,
            transform: LayerTransform(position: CGPoint(x: 55, y: 55), scale: 1, rotation: 0))
        canvas.elements = [.stream(stream)]; canvas.bumpVersion()
        let revisions = CelContentRevisions(); revisions.observe(manager.layers[1].cels[0])
        func addMark(_ y: CGFloat) {
            canvas.addStroke(VectorStroke(brush: TestBrushes.hardRound, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 3, opacity: 1,
                samples: StrokeSamples([VectorSample(x: 10, y: y), VectorSample(x: 20, y: y)], channels: .pressureOnly)))
            revisions.observe(manager.layers[1].cels[0])
        }
        addMark(10)
        let firstCoverage = CelContentCoverage(celID: manager.layers[1].cels[0].id, revision: revisions.current)
        var ink = UnlandedInk()
        let window = CGRect(x: 0, y: 0, width: 8, height: 8)
        ink.hold(.init(id: 1, version: firstCoverage.revision, windowRect: window, alpha: 1, replacesBase: true, image: image()))
        let view = WindowSurfaceView(queue: DispatchQueue(label: "LiquifyRasterLogicTests.delayed"))
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let first = expectation(description: "old content lands"), last = expectation(description: "latest content lands")
        view.present(window: window, placement: .identity, draw: { _ in
            started.signal(); _ = release.wait(timeout: .now() + 10); return window
        }, finished: { shown in
            XCTAssertTrue(shown)
            ink.retire(upTo: firstCoverage.revision)
            XCTAssertEqual(ink.pictures.map(\.id), [2], "old base covers its own commit, never a newer one")
            first.fulfill()
        })
        XCTAssertEqual(started.wait(timeout: .now() + 10), .success)
        let frame = image(.blue)
        for index in 0..<100 {
            canvas.setStreamFrame(id: stream.id, image: frame, index: index)
            XCTAssertEqual(revisions.committed(canvas), firstCoverage.revision)
            revisions.observe(manager.layers[1].cels[0])
        }
        addMark(20)
        let latestCoverage = CelContentCoverage(celID: manager.layers[1].cels[0].id, revision: revisions.current)
        ink.hold(.init(id: 2, version: latestCoverage.revision, windowRect: window, alpha: 1, replacesBase: true, image: image(.green)))
        view.present(window: window, placement: .identity, draw: { _ in XCTFail("superseded request must never draw"); return window },
                     finished: { _ in XCTFail("a cancelled waiting request has no landing") })
        view.present(window: window, placement: .identity, draw: { _ in window }, finished: { shown in
            XCTAssertTrue(shown); ink.retire(upTo: latestCoverage.revision)
            XCTAssertTrue(ink.isEmpty, "the latest frozen base retires both skipped and current commits")
            last.fulfill()
        })
        release.signal()
        wait(for: [first, last], timeout: 10)
    }

    func testReusedDerivedInkRequiresInstalledBackingVersionBeforeCoveringANewPose() throws {
        var cel = CanvasFixture.manager().layers[0].cels[0]
        let oldBaked = try CanvasFixture.rasterSource(image(.red))
        let freshBaked = try CanvasFixture.rasterSource(image(.green))
        let ink = image(.blue)
        cel.bakedImage = oldBaked
        let raster = cel.raster
        let shownVersion = raster.version
        let revisions = CelContentRevisions()
        let oldPose = CelContentPlacement.identity
        let newPose = CelContentPlacement(ink: nil, backing: .affine(CGAffineTransform(translationX: 9, y: 4)))
        let oldCoverage = try XCTUnwrap(revisions.captureDisplayedCoverage(of: cel,
            bakedSource: oldBaked, raster: raster, rasterVersion: shownVersion,
            placement: oldPose, derivation: "unchanged-linked-ink"))
        var presentation = DerivedCelPresentation()
        XCTAssertEqual(presentation.install(ink, covering: oldCoverage, on: cel.id), .changed)
        raster.stampCircle(at: CGPoint(x: 30, y: 30), radius: 5, color: .yellow, alpha: 1, hardness: 1)
        cel.bakedImage = freshBaked
        let pending = revisions.observe(cel)
        let newPixels = try bytes(try raster.renderToUIImage().get())
        XCTAssertGreaterThan(raster.version, shownVersion, "the same texture really changed in place")
        func reuse(baked: RasterSource?, version: Int) -> Bool {
            guard let coverage = revisions.captureDisplayedCoverage(of: cel, bakedSource: baked,
                raster: raster, rasterVersion: version, placement: newPose,
                derivation: "unchanged-linked-ink") else { return false }
            return presentation.install(ink, covering: coverage, on: cel.id, aimingAt: newPose,
                preservingPendingThrough: pending) != .rejected
        }
        XCTAssertFalse(reuse(baked: freshBaked, version: shownVersion),
            "object identity cannot certify newly painted pixels before their version is displayed")
        XCTAssertTrue(presentation.image === ink)
        XCTAssertEqual(presentation.coverage, oldCoverage, "image, linked key and old placement remain paired")
        XCTAssertFalse(reuse(baked: oldBaked, version: raster.version), "the baked sibling must also have landed")
        XCTAssertEqual(presentation.coverage, oldCoverage)
        let installedRaster = try raster.renderToUIImage().get()
        XCTAssertEqual(try bytes(installedRaster), newPixels)
        XCTAssertTrue(reuse(baked: freshBaked, version: raster.version))
        XCTAssertTrue(presentation.image === ink, "unchanged linked ink needs no second render")
        XCTAssertEqual(presentation.coverage, CelContentCoverage(celID: cel.id, revision: pending,
            placement: newPose, derivation: "unchanged-linked-ink"))
        let replacement = RasterLayerTexture(size: size)
        XCTAssertNil(revisions.captureDisplayedCoverage(of: cel, bakedSource: freshBaked,
            raster: replacement, rasterVersion: raster.version, placement: newPose,
            derivation: "unchanged-linked-ink"), "another texture with a matching version is not the installed source")
    }

    func testDerivedPlacementWaitsForPendingCoverageAndCannotRollBackANewerPose() throws {
        let cel = UUID()
        let oldPose = CelContentPlacement(ink: .affine(CGAffineTransform(translationX: 8, y: 3)),
            backing: .affine(CGAffineTransform(translationX: 4, y: 1)))
        let newPose = CelContentPlacement(ink: .affine(CGAffineTransform(scaleX: 0.8, y: 0.9)),
            backing: .affine(CGAffineTransform(rotationAngle: 0.2)))
        let old = image(.red), intermediate = image(.green), fresh = image(.blue), tint = image(.yellow)
        var presentation = DerivedCelPresentation()
        let first = CelContentCoverage(celID: cel, revision: 1, placement: oldPose, derivation: "old")
        XCTAssertEqual(presentation.install(old, covering: first, on: cel, aimingAt: oldPose), .changed)
        let uncoveredPose = CelContentCoverage(celID: cel, revision: 2, placement: newPose, derivation: "uncovered")
        XCTAssertEqual(presentation.install(fresh, covering: uncoveredPose, on: cel, aimingAt: newPose,
            preservingPendingThrough: 3), .rejected, "a new pose cannot strand newer ink held at the old pose")
        XCTAssertTrue(presentation.image === old)
        XCTAssertEqual(presentation.coverage, first)
        let advance = CelContentCoverage(celID: cel, revision: 2, placement: oldPose, derivation: "advance")
        XCTAssertEqual(presentation.install(intermediate, covering: advance, on: cel, aimingAt: newPose,
            preservingPendingThrough: 3), .changed, "content may advance at the still-shown pose while its replacement waits")
        XCTAssertTrue(presentation.image === intermediate)
        let covered = CelContentCoverage(celID: cel, revision: 3, placement: newPose, derivation: "fresh")
        XCTAssertEqual(presentation.install(fresh, covering: covered, on: cel, aimingAt: newPose,
            preservingPendingThrough: 3), .changed, "a skipped intermediate base may cover every pending picture")
        XCTAssertTrue(presentation.image === fresh)
        XCTAssertEqual(presentation.coverage, covered)
        let failedCoverage = CelContentCoverage(celID: cel, revision: 4, placement: newPose, derivation: "failed")
        XCTAssertEqual(presentation.installRendered(nil, covering: failedCoverage, on: cel, aimingAt: newPose), .rejected,
            "delayed render failure cannot certify pixels it never produced")
        XCTAssertTrue(presentation.image === fresh)
        XCTAssertEqual(presentation.coverage, covered)
        let lateOldPose = CelContentCoverage(celID: cel, revision: 4, placement: oldPose, derivation: "late")
        XCTAssertEqual(presentation.install(old, covering: lateOldPose, on: cel, aimingAt: newPose), .rejected,
            "even newer content cannot restore an obsolete pose over the installed picture")
        XCTAssertTrue(presentation.image === fresh)
        XCTAssertEqual(presentation.coverage, covered)
        XCTAssertEqual(presentation.install(tint, covering: covered, on: cel, aimingAt: newPose), .changed,
            "same-coverage tint or pose refresh remains legal")
        XCTAssertTrue(presentation.image === tint)
        XCTAssertEqual(presentation.install(intermediate, covering: uncoveredPose, on: cel, aimingAt: newPose), .rejected)
        XCTAssertTrue(presentation.image === tint)
        XCTAssertEqual(presentation.coverage, covered)
        XCTAssertEqual(presentation.install(nil, covering: nil, on: cel), .changed, "intentional clear remains legal")
        XCTAssertNil(presentation.image)
        XCTAssertNil(presentation.coverage)
    }

    @MainActor
    func testLateDerivedPictureForAReplacedCelCannotOverwriteTheNewCelPresentation() throws {
        let celA = UUID(), celB = UUID()
        let delayedA = image(.red), installedB = image(.green)
        let aCoverage = CelContentCoverage(celID: celA, revision: 1)
        let bCoverage = CelContentCoverage(celID: celB, revision: 3)
        var presentation = DerivedCelPresentation()
        XCTAssertEqual(presentation.install(installedB, covering: bCoverage, on: celB), .changed)
        XCTAssertEqual(presentation.install(delayedA, covering: aCoverage, on: celB), .rejected,
                       "a delayed mint for deleted cel A cannot replace cel B at the same layer/frame")
        XCTAssertTrue(presentation.image === installedB, "the actual displayed-picture slot stays B's")
        XCTAssertEqual(presentation.coverage, bCoverage, "rejecting A must not clear B's retirement coverage")
        let updates = LatestWins(queue: DispatchQueue(label: "LiquifyRasterLogicTests.replacedCel"))
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let latest = expectation(description: "replacement cel's newest image lands")
        updates.request {
            {
                started.signal(); _ = release.wait(timeout: .now() + 10)
                return {
                    XCTFail("cancelled derived result must not reach its installer")
                    _ = presentation.install(delayedA, covering: aCoverage, on: celB)
                }
            }
        }
        XCTAssertEqual(started.wait(timeout: .now() + 10), .success)
        updates.cancel()
        let latestB = image(.yellow), latestCoverage = CelContentCoverage(celID: celB, revision: 4)
        updates.request {
            { {
                XCTAssertEqual(presentation.install(latestB, covering: latestCoverage, on: celB), .changed)
                latest.fulfill()
            } }
        }
        release.signal()
        wait(for: [latest], timeout: 10)
        XCTAssertTrue(presentation.image === latestB)
        XCTAssertEqual(presentation.coverage, latestCoverage)
        let earlierB = image(.blue)
        let earlierCoverage = CelContentCoverage(celID: celB, revision: 2)
        XCTAssertEqual(presentation.install(earlierB, covering: earlierCoverage, on: celB), .rejected,
                       "an older result cannot roll back a newer image whose pending paint was retired")
        XCTAssertTrue(presentation.image === latestB)
        XCTAssertEqual(presentation.coverage, latestCoverage)
        let advancingB = image(.red), advancingCoverage = CelContentCoverage(celID: celB, revision: 5)
        XCTAssertEqual(presentation.install(advancingB, covering: advancingCoverage, on: celB), .changed,
                       "a result newer than the shown picture may advance it even while the model is further ahead")
        let retintedB = image(.green)
        XCTAssertEqual(presentation.install(retintedB, covering: advancingCoverage, on: celB), .changed,
                       "equal content coverage still allows a new pose or tint picture")
        XCTAssertTrue(presentation.image === retintedB)
        XCTAssertEqual(presentation.coverage, advancingCoverage)
        XCTAssertEqual(presentation.install(retintedB, covering: advancingCoverage, on: celB), .unchanged)
        XCTAssertEqual(presentation.install(nil, covering: nil, on: celB), .changed, "clearing a derivation remains an accepted update")
        XCTAssertNil(presentation.image)
        XCTAssertNil(presentation.coverage)
    }

    func testSkippedMixedCommitRetiresEarlierReplacementsAcrossTextureVersionZero() throws {
        let manager = CanvasFixture.manager(); manager.addVectorLayer()
        var cel = manager.layers[1].cels[0]
        let revisions = CelContentRevisions()
        let start = revisions.observe(cel)
        cel.bakedImage = try CanvasFixture.rasterSource(image()); cel.raster = RasterLayerTexture(size: size)
        let first = revisions.observe(cel)
        var ink = UnlandedInk()
        ink.hold(.init(id: 1, version: first, windowRect: CGRect(x: 10, y: 10, width: 20, height: 20), alpha: 1, replacesBase: true, image: image()))
        cel.bakedImage = try CanvasFixture.rasterSource(image(.green)); cel.raster = RasterLayerTexture(size: size)
        let latest = revisions.observe(cel)
        ink.hold(.init(id: 2, version: latest, windowRect: CGRect(x: 15, y: 15, width: 20, height: 20), alpha: 1, replacesBase: true, image: image(.green)))
        XCTAssertGreaterThan(first, start); XCTAssertGreaterThan(latest, first)
        XCTAssertEqual(ink.pictures.count, 2)
        ink.retire(upTo: revisions.committed(cel.vector!))
        XCTAssertTrue(ink.isEmpty, "LatestWins may skip the first mixed commit and land directly on the second")
    }
}
