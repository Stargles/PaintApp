import AVFoundation
import XCTest
import UIKit

/// Pure-logic tests for `CanvasManager.insertVideo` — VIDEO.md stage 4.
///
/// **Two rulings and they are the whole of this suite.** §2.1: a video arrives in **its own new
/// vector layer**, whatever the artist was standing on — which is what makes §2.2's edge drags mean
/// "crop the video" rather than "resize a block that also holds ink. §2.4: the block arrives
/// **clipped to the current scene**, holding the head of the clip and croppable outward, and
/// **import never changes the shape of the timeline**.
///
/// The picker itself is not here. `ActionsMenu` is a SwiftUI view and is not a member of this
/// target, so what is tested is the verb it calls — which is also where every decision above lives.
/// What the view owns is loading the clip as a *file* rather than as `Data`, and that is a memory
/// claim rather than a behavioural one.
@MainActor
final class VideoImportLogicTests: XCTestCase {

    private static let levels: [UInt8] = [30, 72, 114, 156, 198, 240]

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("video-import-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Staged into the test's own directory rather than the real Application Support one, so a
        // run leaves nothing behind on the machine it ran on.
        VideoImportStore.directoryOverride = directory.appendingPathComponent("staged", isDirectory: true)
    }

    override func tearDownWithError() throws {
        VideoImportStore.directoryOverride = nil
        FrameBakeStore.cachesDirectoryOverride = nil
        try? FileManager.default.removeItem(at: directory)
        directory = nil
    }

    // MARK: - §2.1, its own layer

    func testAVideoArrivesInItsOwnNewVectorLayer() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        let before = manager.layers.count
        XCTAssertTrue(manager.insertVideo(at: try shortClip()))

        XCTAssertEqual(manager.layers.count, before + 1)
        let layer = try XCTUnwrap(manager.layers.last)
        XCTAssertEqual(layer.kind, .vector)
        XCTAssertEqual(layer.cels.count, 1)
        XCTAssertEqual(try XCTUnwrap(layer.cels[0].vector).videos.count, 1)
    }

    /// **§2.1's teeth.** `insertImage` joins the active vector layer when there is one; this must
    /// not, or the artist who imports a video onto the layer they were drawing on gets a block whose
    /// edges no longer mean "crop".
    func testAVideoStillGetsItsOwnLayerWhenAVectorLayerIsAlreadyActive() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.addVectorLayer()
        let host = manager.layers[manager.currentLayerIndex].id
        let before = manager.layers.count

        XCTAssertTrue(manager.insertVideo(at: try shortClip()))
        XCTAssertEqual(manager.layers.count, before + 1)
        let hostLayer = try XCTUnwrap(manager.layers.first { $0.id == host })
        XCTAssertTrue(try XCTUnwrap(hostLayer.cels[0].vector).videos.isEmpty,
                      "The layer that was active must be left exactly as it was.")
    }

    // MARK: - §2.4, clipped to the scene

    /// **A clip longer than the scene is cropped, and the scene is not stretched.** Thirty frames of
    /// footage into a twelve-frame document is a twelve-frame block whose `sourceEnd` says so, and
    /// `contentEndFrame` does not move — *"import never changes the shape of the timeline"*.
    ///
    /// The crop is asserted beside the block length on purpose: a block clipped without the crop
    /// following it would play the whole clip squeezed into twelve frames, which is a retime and §2.2
    /// says a crop is not one.
    func testALongClipIsClippedToTheSceneRatherThanTheSceneToTheClip() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.fps = 24
        let scene = manager.contentEndFrame
        XCTAssertTrue(manager.insertVideo(at: try clip(frames: 30, fps: 24, named: "long")))

        XCTAssertEqual(manager.contentEndFrame, scene, "Import never lengthens the timeline.")
        let cel = try XCTUnwrap(manager.layers.last?.cels.first)
        XCTAssertEqual(cel.startFrame, 0)
        XCTAssertEqual(cel.frameCount, scene)

        let video = try XCTUnwrap(cel.vector?.videos.first)
        XCTAssertEqual(video.sourceStart, .zero, "It holds the head of the clip.")
        XCTAssertEqual(video.sourceEnd, SourceTime(value: Int64(scene), timescale: 24),
                       "And the crop is the scene's length of footage, so the block is a crop and "
                       + "not a retime.")
        XCTAssertEqual(video.speed, 1)
        XCTAssertEqual(VideoFrameMap.frameCount(of: video, documentFPS: 24), scene,
                       "The crop and the block agree, which is what lets a right-edge drag reveal "
                       + "more rather than fight the map.")
    }

    /// A clip shorter than the scene keeps its own length — §2.4 clips *to* the scene, it does not
    /// pad out to it, and a block holding four frames of held tail would be worse than a short one.
    func testAClipShorterThanTheSceneKeepsItsOwnLength() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.fps = 24
        XCTAssertGreaterThan(manager.contentEndFrame, Self.levels.count)
        XCTAssertTrue(manager.insertVideo(at: try shortClip()))

        let cel = try XCTUnwrap(manager.layers.last?.cels.first)
        XCTAssertEqual(cel.frameCount, Self.levels.count)
        XCTAssertLessThan(cel.frameCount, manager.contentEndFrame)
    }

    /// The imported block shows the head of the clip on the canvas, at the frame the map names —
    /// which is the only assertion here that the import and the reader agree about anything.
    func testTheImportedBlockPlaysFromItsHead() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.fps = 24
        XCTAssertTrue(manager.insertVideo(at: try shortClip()))
        let cel = try XCTUnwrap(manager.layers.last?.cels.first)

        for frame in 0..<3 {
            let derived = try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: frame))
            let image = try XCTUnwrap(derived.render(.full))
            let grey = try XCTUnwrap(CanvasFixture.greyAt(image, x: 32, y: 32))
            XCTAssertEqual(CanvasFixture.nearestLevelIndex(grey, in: Self.levels), frame,
                           "Document frame \(frame) of the imported block should be source frame \(frame).")
        }
    }

    func testGalleryCloseRetiresFrozenVideoRecipesAndReopenDrawsTheClipAgain() throws {
        FrameBakeStore.cachesDirectoryOverride = directory.appendingPathComponent("bakes", isDirectory: true)
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.fps = 24
        XCTAssertTrue(manager.insertVideo(at: try shortClip()))
        let cel = try XCTUnwrap(manager.layers.last?.cels.first)
        let retiredClient = manager.videoFrames
        let frozen = try XCTUnwrap(manager.videoCelContent(for: cel, atFrame: 2))
        let image = try XCTUnwrap(frozen.render(.full))
        XCTAssertEqual(CanvasFixture.nearestLevelIndex(try XCTUnwrap(CanvasFixture.greyAt(image, x: 32, y: 32)),
                                                       in: Self.levels), 2)
        manager.closeFrameBaker()
        XCTAssertTrue(retiredClient.isClosed)
        XCTAssertNil(frozen.render(.full), "A retained old recipe must decline rather than cache a placeholder after close.")
        manager.syncFrameBake(suspended: true)
        defer { manager.closeFrameBaker() }
        XCTAssertFalse(manager.videoFrames === retiredClient)
        XCTAssertFalse(manager.videoFrames.isClosed)
        let reopened = try XCTUnwrap(manager.videoCelContent(for: cel, atFrame: 2))
        let drawn = try XCTUnwrap(reopened.render(.full))
        XCTAssertEqual(CanvasFixture.nearestLevelIndex(try XCTUnwrap(CanvasFixture.greyAt(drawn, x: 32, y: 32)),
                                                       in: Self.levels), 2)
        XCTAssertNil(frozen.render(.full), "Reopening must not revive a closed recipe's lease.")
    }

    // MARK: - The bytes

    /// **The import copies the picked file, and that is not tidiness.** `PhotosPicker` hands over a
    /// file the system deletes as soon as the transfer ends, so an element pointing at it would be
    /// an element pointing at nothing by the time anything drew. Deleting the source afterwards is
    /// what says the copy happened.
    func testTheImportOwnsItsOwnCopyOfTheClip() throws {
        let picked = try shortClip(named: "picked")
        let manager = CanvasFixture.manager(layerCount: 1)
        XCTAssertTrue(manager.insertVideo(at: picked))
        try FileManager.default.removeItem(at: picked)

        let video = try XCTUnwrap(manager.layers.last?.cels.first?.vector?.videos.first)
        XCTAssertNotEqual(video.assetURL, picked)
        XCTAssertTrue(FileManager.default.fileExists(atPath: video.assetURL.path))
        XCTAssertEqual(video.assetURL.lastPathComponent, video.assetFileName,
                       "The staged copy is named the same as the name the package will hold, so a "
                       + "save's `copyAsset` and a load's resolve are looking for one string.")
        XCTAssertNotNil(VideoFrameSource().makeClient().frame(assetURL: video.assetURL, at: .zero),
                        "And the copy still decodes with the picked file gone.")
    }

    /// **`consumingSource` moves rather than copies**, which is what keeps a half-gigabyte clip from
    /// being written a third time on its way in. Only a caller that owns the file may ask for it, and
    /// `ActionsMenu` does because `PickedMovie` made that copy itself.
    func testConsumingTheSourceMovesItRatherThanCopyingIt() throws {
        let picked = try shortClip(named: "consumed")
        let manager = CanvasFixture.manager(layerCount: 1)
        XCTAssertTrue(manager.insertVideo(at: picked, consumingSource: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: picked.path),
                       "A consumed source is moved, so it is no longer where it was.")
        let video = try XCTUnwrap(manager.layers.last?.cels.first?.vector?.videos.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: video.assetURL.path))
    }

    // MARK: - Refusals and undo

    /// A file that is not a video adds no layer at all — the refusal happens before the layer, so
    /// there is nothing half-imported to undo.
    func testAFileThatIsNotAVideoIsRefusedWithoutAddingALayer() throws {
        let prose = directory.appendingPathComponent("prose.mov")
        try Data("not a video".utf8).write(to: prose)
        let manager = CanvasFixture.manager(layerCount: 1)
        let before = manager.layers.count
        XCTAssertFalse(manager.insertVideo(at: prose))
        XCTAssertEqual(manager.layers.count, before)
    }

    /// Two undo steps, in the order the import made them: the element, then the layer it arrived on.
    /// `addVectorLayer` records its own structure step, exactly as `insertImage`'s fallback does.
    func testUndoTakesTheVideoBackOutAndThenTheLayer() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        let before = manager.layers.count
        XCTAssertTrue(manager.insertVideo(at: try shortClip()))

        manager.undo()
        XCTAssertEqual(manager.layers.count, before + 1, "The first undo is the element.")
        XCTAssertTrue(try XCTUnwrap(manager.layers.last?.cels.first?.vector).videos.isEmpty)

        manager.undo()
        XCTAssertEqual(manager.layers.count, before, "The second is the layer it arrived on.")
    }


    func testRefusedCreationSettlementAndStagingKeepThePickedFileAndCreateNoOrphan() throws {
        for consuming in [false, true] {
            for reason in ["capacity", "settlement", "float", "stage"] {
                let picked = try shortClip(named: "\(reason)-\(consuming)")
                let original = try Data(contentsOf: picked)
                let staging = directory.appendingPathComponent("stage-\(reason)-\(consuming)")
                VideoImportStore.directoryOverride = staging
                let manager = CanvasFixture.manager(layerCount: 1)
                var allowsPixels = true
                let liftGate = DispatchSemaphore(value: 0)
                defer { liftGate.signal() }
                if reason == "capacity" {
                    XCTAssertTrue(manager.addLayer())
                    let node = try XCTUnwrap(manager.addCompositorNode(op: .mix(.normal)))
                    for index in manager.layers.indices { manager.layers[index].parentFolderID = node }
                } else if reason == "settlement" || reason == "float" {
                    // Both refusal phases use a real red raster. Explicit video settlement must
                    // admit the finish or floating Move before a picked file can be moved.
                    let size = CanvasFixture.canvasSize
                    let owner = RasterResidency(budgetBytes: 64 * 64 * 4 * 32,
                                                makeRoom: { _ in allowsPixels })
                    let source = try RasterSource.render(size: size, using: owner) { context in
                        context.setFillColor(UIColor.red.cgColor)
                        context.fill(CGRect(x: 20, y: 18, width: 9, height: 12))
                        return true
                    }.get()
                    manager.layers[0].cels[0].raster = RasterLayerTexture(size: size, source: source, strokeCount: 1)
                    if reason == "float" {
                        manager.beginMove()
                        manager.settleMove()
                        let piece = try XCTUnwrap(manager.floatingPiece)
                        XCTAssertEqual(piece.kind, .move, "PREMISE: a real raster move is lifted")
                        XCTAssertEqual(piece.targetLayerID, manager.layers[0].id)
                        allowsPixels = false
                        XCTAssertTrue(manager.beginCanvasEdit(), "PREMISE: canvas-edit settlement alone does not close the float")
                        XCTAssertEqual(manager.floatingPiece?.targetCelID, piece.targetCelID)
                    } else {
                        var session = try XCTUnwrap(manager.beginLiquify(layerID: manager.layers[0].id,
                            profile: ToolProfile(preset: TestBrushes.hardRound, size: 40, opacity: 1), size: 40, seed: 7))
                        session.samples = StrokeSamples([VectorSample(x: 24, y: 24), VectorSample(x: 38, y: 24)],
                                                        channels: .pressureOnly)
                        session.window = CGRect(x: 0, y: 0, width: 60, height: 48)
                        manager.holdLiquify(&session)
                        // The lift's lane is held, so the stroke is still lifting when the video is picked.
                        let queue = DispatchQueue(label: "VideoImportLogicTests.lift")
                        manager.liquifyLift = LatestWins(queue: queue)
                        queue.async { liftGate.wait() }
                        manager.commitLiquify(session)
                        XCTAssertEqual(manager.heldLiquify?.lifting, true, "PREMISE: there is a real Liquify lift in flight")
                    }
                } else {
                    try Data("ordinary file blocks the staging directory".utf8).write(to: staging)
                }
                manager.history.removeAll()
                let layers = manager.layers.map(\.id), active = manager.currentLayerIndex
                let identity = CelContentIdentity(manager.layers[active].cels[0])
                XCTAssertFalse(manager.insertVideo(at: picked, consumingSource: consuming))
                let pickedRead: Result<Data, Error> = Result { try Data(contentsOf: picked) }
                let pickedAfter: Data?
                switch pickedRead {
                case .success(let data): pickedAfter = data
                case .failure: pickedAfter = nil
                }
                XCTAssertEqual(pickedAfter, Optional(original),
                               "Refusal preserves the only owned picked copy; read result: \(pickedRead)")
                let stagedAssets = try FileManager.default.subpathsOfDirectory(atPath: directory.path)
                    .filter { $0.contains("_video.") }
                XCTAssertTrue(stagedAssets.isEmpty, "A failed creation must not leave an unswept staged video")
                XCTAssertEqual(manager.layers.map(\.id), layers, "No provisional layer survives a failed stage")
                XCTAssertEqual(manager.currentLayerIndex, active)
                XCTAssertEqual(CelContentIdentity(manager.layers[active].cels[0]), identity)
                XCTAssertTrue(manager.history.undoStack.isEmpty, "No failed creation consumes an undo step")
                if reason == "settlement" {
                    XCTAssertEqual(manager.heldLiquify?.lifting, true, "the refused insert leaves the lift alone")
                } else if reason == "float" {
                    XCTAssertEqual(manager.floatingPiece?.kind, .move)
                    XCTAssertEqual(manager.floatingPiece?.targetLayerID, layers[active])
                    XCTAssertEqual(manager.floatingPiece?.targetCelID, manager.layers[active].cels[0].id)
                }
                allowsPixels = true
            }
        }

        // A successful earlier Move is NOT part of the provisional new layer's rollback.
        for consuming in [false, true] {
            let picked = try shortClip(named: "stage-after-move-\(consuming)")
            let pickedBytes = try Data(contentsOf: picked)
            let staging = directory.appendingPathComponent("blocked-after-move-\(consuming)")
            try Data("not a directory".utf8).write(to: staging)
            VideoImportStore.directoryOverride = staging
            let manager = CanvasFixture.manager(layerCount: 1)
            let owner = RasterResidency(budgetBytes: 64 * 64 * 4 * 32, makeRoom: { _ in true })
            let source = try RasterSource.render(size: CanvasFixture.canvasSize, using: owner) { context in
                context.setFillColor(UIColor.red.cgColor)
                context.fill(CGRect(x: 20, y: 18, width: 9, height: 12))
                return true
            }.get()
            manager.layers[0].cels[0].raster = RasterLayerTexture(size: CanvasFixture.canvasSize,
                                                                 source: source, strokeCount: 1)
            let before = try XCTUnwrap(CanvasFixture.rgbaBytes(XCTUnwrap(
                manager.layers[0].cels[0].raster.renderToUIImage().get().cgImage)))
            manager.beginMove()
            manager.settleMove()
            var shifted = try XCTUnwrap(manager.floatingPiece).transform
            shifted.position.x += 16
            manager.updateFloatingPose(transform: shifted, distortQuad: nil)
            let layers = manager.layers.map(\.id)
            manager.history.removeAll()

            XCTAssertFalse(manager.insertVideo(at: picked, consumingSource: consuming))
            XCTAssertTrue(manager.settleMove(), "the Move's set-down lands on its lane")
            let pickedRead: Result<Data, Error> = Result { try Data(contentsOf: picked) }
            let pickedAfter: Data?
            switch pickedRead {
            case .success(let data): pickedAfter = data
            case .failure: pickedAfter = nil
            }
            XCTAssertEqual(pickedAfter, Optional(pickedBytes), "Read result: \(pickedRead)")
            XCTAssertEqual(manager.layers.map(\.id), layers, "Only the provisional layer is rolled back")
            XCTAssertNil(manager.floatingPiece, "The successful earlier Move stays settled")
            let after = try XCTUnwrap(CanvasFixture.rgbaBytes(XCTUnwrap(
                manager.layers[0].cels[0].raster.renderToUIImage().get().cgImage)))
            let oldCore = (24 + 24 * 64) * 4, newCore = (40 + 24 * 64) * 4
            XCTAssertEqual(Array(after[oldCore..<(oldCore + 4)]) + Array(after[newCore..<(newCore + 4)]),
                           [0, 0, 0, 0, 255, 0, 0, 255], "The actual cel retains the legitimately shifted red pixels")
            XCTAssertEqual(manager.history.undoStack.map(\.label), [.move])
            XCTAssertEqual(manager.history.undo(), .move)
            XCTAssertEqual(try CanvasFixture.rgbaBytes(XCTUnwrap(
                manager.layers[0].cels[0].raster.renderToUIImage().get().cgImage)), before)
            XCTAssertEqual(manager.history.redo(), .move)
            XCTAssertEqual(try CanvasFixture.rgbaBytes(XCTUnwrap(
                manager.layers[0].cels[0].raster.renderToUIImage().get().cgImage)), after)
            let staged = try FileManager.default.subpathsOfDirectory(atPath: directory.path).filter { $0.contains("_video.") }
            XCTAssertTrue(staged.isEmpty)
        }
    }

    // MARK: - Support

    private func shortClip(named name: String = "short") throws -> URL {
        try clip(frames: Self.levels.count, fps: 24, named: name)
    }

    /// A clip of `frames` frames. Beyond six the palette repeats, which is fine for every test that
    /// asks about *length* and is why the pixel tests use `shortClip` instead.
    private func clip(frames: Int, fps: Int, named name: String) throws -> URL {
        let url = directory.appendingPathComponent("\(name).mp4")
        let levels = (0..<frames).map { Self.levels[$0 % Self.levels.count] }
        try CanvasFixture.writeGreyClip(levels: levels, fps: fps, side: 64, to: url)
        return url
    }
}
