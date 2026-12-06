import XCTest
import UIKit

/// **A bake takes the tiles other files already hold and composites only the rest** — PERFORMANCE §39.3
/// win 2, TODO 192. The owner: *"an object moving in front of an otherwise still scene"* should not
/// re-render the scene. A tile's key (`FrameTileKeys`) is the frame's key with every leaf that cannot reach
/// the tile written as drawing nothing there, so a tile the mover does not cross has the same key in every
/// frame and is stored once by the first frame, copied by the rest.
///
/// **The pin is the file, byte for byte**: every frame's file must be exactly what encoding the whole
/// frame's composite makes — whichever tiles were taken and whichever composited.
@MainActor
final class BakeTileReuseLogicTests: XCTestCase {

    /// Three columns and two rows of 512² tiles, the last of each smaller.
    private let canvas = CGSize(width: 1100, height: 700)
    private let frames = 4
    private var root: URL!

    override func setUp() {
        super.setUp()
        Compositor.backend = .coreGraphics
        MaskResolver.clearCache()
        PixelOps.clearRasterizeCache()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BakeTileReuseLogicTests-" + UUID().uuidString, isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        Compositor.backend = Compositor.defaultBackend
        MaskResolver.clearCache()
        PixelOps.clearRasterizeCache()
        VectorRenderCache.removeAll()
        super.tearDown()
    }

    // MARK: - Fixtures

    private func stroke(_ points: [CGPoint], width: CGFloat, hue: CGFloat) -> VectorStroke {
        VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                     color: CodableColor(red: hue, green: 0.3, blue: 1 - hue, alpha: 1),
                     size: width, opacity: 1,
                     samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                            channels: .pressureOnly))
    }

    /// A ball of ink centred at `centre`.
    private func ball(at centre: CGPoint) -> VectorStroke {
        stroke([CGPoint(x: centre.x - 10, y: centre.y), CGPoint(x: centre.x + 10, y: centre.y + 4)], width: 40, hue: 0.9)
    }

    /// Layer 0, a still scene held over every frame: lines across the whole canvas. Layer 1, a mover: one cel
    /// a frame, a ball stepping 300 px right a frame along the top row of tiles.
    private func makeScene() -> CanvasManager {
        let manager = CanvasManager()
        manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
        manager.canvasSize = canvas
        manager.addVectorLayer()
        manager.addVectorLayer()
        let still = Cel(id: UUID(), startFrame: 0, frameCount: frames, raster: .empty(size: canvas), vector: .empty(size: canvas))
        for line in 0..<8 {
            let y = 40 + CGFloat(line) * 85
            still.vector?.addStroke(stroke([CGPoint(x: 20, y: y), CGPoint(x: 540, y: y + 30), CGPoint(x: 1080, y: y - 10)],
                                           width: 9, hue: CGFloat(line) / 8))
        }
        manager.layers[0].cels = [still]
        manager.layers[1].cels = (0..<frames).map { frame in
            let cel = Cel(id: UUID(), startFrame: frame, frameCount: 1, raster: .empty(size: canvas), vector: .empty(size: canvas))
            cel.vector?.addStroke(ball(at: CGPoint(x: 150 + CGFloat(frame) * 300, y: 250)))
            return cel
        }
        manager.currentLayerIndex = 0
        manager.currentFrame = 0
        return manager
    }

    private func makeBaker(_ manager: CanvasManager) -> FrameBaker {
        FrameBaker(manager: manager, store: FrameBakeStore(root: root, byteCeiling: 512 << 20),
                   ring: DecodedFrameRing(byteBudget: 32 << 20))
    }

    private func drain(_ baker: FrameBaker, timeout: TimeInterval = 60) {
        var settled = false
        let idle = expectation(description: "the bake queue drains")
        baker.onIdle = {
            guard !settled else { return }
            settled = true
            idle.fulfill()
        }
        baker.kick()
        wait(for: [idle], timeout: timeout)
        baker.onIdle = nil
    }

    /// Every frame's file against the file the whole frame's composite encodes to.
    private func assertEveryFileIsTheWholeFrames(_ manager: CanvasManager, _ baker: FrameBaker,
                                                 file: StaticString = #filePath, line: UInt = #line) throws {
        for frame in 0..<frames {
            let key = try XCTUnwrap(baker.currentKey(atFrame: frame), file: file, line: line)
            let stored = try XCTUnwrap(try? Data(contentsOf: baker.store.url(for: key)),
                                       "frame \(frame) is on disk", file: file, line: line)
            let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: frame, includeBackground: true, sizing: .liveComposite))
            MaskResolver.clearCache(); PixelOps.clearRasterizeCache()
            let whole = try XCTUnwrap(recipe.composite(budgetBytes: .max), file: file, line: line)
            let pixels = try XCTUnwrap(FrameBakeStore.bgraBytes(whole), file: file, line: line)
            let expected = try XCTUnwrap(BakeFile.encode(bgra: pixels.bytes, width: pixels.width, height: pixels.height,
                                                         digest: key.digest), file: file, line: line)
            XCTAssertTrue(stored == expected, "frame \(frame)'s file is not the whole frame's, byte for byte",
                          file: file, line: line)
        }
    }

    // MARK: - The bake

    /// **The cold bake of a mover over a still scene stores the still tiles once and composites the mover's**:
    /// every frame after the first takes the tiles the ball does not cross, and every file is the whole frame's.
    func testAMoverOverAStillSceneTakesTheTilesItDoesNotCross() throws {
        let manager = makeScene()
        let baker = makeBaker(manager)
        baker.markEverythingDirty()
        drain(baker)
        XCTAssertEqual(baker.bakedCount, frames, "PREMISE: every frame is its own picture")
        // Six full tiles and two half a frame; the ball crosses one or two full tiles and one half tile.
        XCTAssertGreaterThanOrEqual(baker.takenTileCount, (frames - 1) * 4,
                                    "frames after the first take the tiles the ball does not cross")
        try assertEveryFileIsTheWholeFrames(manager, baker)
    }

    /// **An edit on one frame's mover re-makes only the tiles it reaches** — and the file is still the whole frame's.
    func testAnEditOnTheMoverMakesOnlyItsTiles() throws {
        let manager = makeScene()
        let baker = makeBaker(manager)
        baker.markEverythingDirty()
        drain(baker)
        let taken = baker.takenTileCount, baked = baker.bakedCount
        manager.layers[1].cels[2].vector?.addStroke(ball(at: CGPoint(x: 760, y: 270)))
        baker.noteDocumentChanged()
        drain(baker)
        XCTAssertEqual(baker.bakedCount - baked, 1, "PREMISE: only frame 2 moved")
        XCTAssertGreaterThanOrEqual(baker.takenTileCount - taken, 4, "the edit's frame takes every tile the edit missed")
        try assertEveryFileIsTheWholeFrames(manager, baker)
    }

    /// **An effect that reaches sideways reaches the whole row of tiles** — a folder's Duplicate Offset draws
    /// the ball's copy 600 px to the right, two tiles away from the ball's own ink, with no vertical reach to speak
    /// of. Taken by its ink alone, the copy's tile would be served from a frame whose copy was elsewhere.
    func testAnEffectThatReachesSidewaysIsHonoured() throws {
        let manager = makeScene()
        let folder = try XCTUnwrap(manager.groupLayers(manager.layers[1].id, with: manager.layers[0].id))
        let index = try XCTUnwrap(manager.folders.firstIndex { $0.id == folder })
        manager.folders[index].effect = .duplicateOffset(Effect.DuplicateOffset(offsetX: 600))
        let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 1, includeBackground: true, sizing: .liveComposite))
        XCTAssertFalse(FrameTileKeys(recipe: recipe, renderResolution: manager.renderResolution).cutsColumns,
                       "an offset copy is not a pointwise effect")
        let baker = makeBaker(manager)
        baker.markEverythingDirty()
        drain(baker)
        XCTAssertEqual(baker.bakedCount, frames)
        try assertEveryFileIsTheWholeFrames(manager, baker)
    }

    // MARK: - The keys

    /// **A tile's key moves exactly where a cel's ink reaches**: a small stroke on the mover's cel, inside the
    /// first tile with the ball, moves that tile's key and the half tile over it, and no other. (A cel is bounded
    /// whole: the same stroke on the still layer, whose lines cross every tile, moves every key.)
    func testATilesKeyMovesOnlyWhereANewStrokeReaches() throws {
        let manager = makeScene()
        func keys() throws -> FrameTileKeys {
            let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: 1, includeBackground: true, sizing: .liveComposite))
            return FrameTileKeys(recipe: recipe, renderResolution: manager.renderResolution)
        }
        let before = try keys()
        XCTAssertEqual(before.digests.count, 6 + 2, "PREMISE: 3×2 full tiles and 2×1 half tiles")
        XCTAssertTrue(before.cutsColumns, "no effect: tiles are cut both ways")
        manager.layers[1].cels[1].vector?.addStroke(stroke([CGPoint(x: 100, y: 100), CGPoint(x: 130, y: 120)], width: 6, hue: 0.5))
        let after = try keys()
        let moved = Set(zip(before.digests, after.digests).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset))
        XCTAssertEqual(moved, [0, 6], "only the first full tile and the half tile over it")
    }

    /// **A pointwise effect keeps tiles cut both ways; a layer drawn through an effect is in every tile's key.**
    func testALayerDrawnThroughAnEffectIsInEveryTilesKey() throws {
        let manager = makeScene()
        manager.setLayerEffect(layerIndex: 1, to: .hsvShift(Effect.HSVShift(hueDegrees: 90)))
        func keys(_ frame: Int) throws -> FrameTileKeys {
            let recipe = try XCTUnwrap(manager.makeFrameRecipe(atFrame: frame, includeBackground: true, sizing: .liveComposite))
            return FrameTileKeys(recipe: recipe, renderResolution: manager.renderResolution)
        }
        let one = try keys(1), two = try keys(2)
        XCTAssertTrue(one.cutsColumns, "an HSV shift reads only its own pixel")
        XCTAssertTrue(zip(one.digests, two.digests).allSatisfy { $0 != $1 },
                      "the graded mover is in every tile's key, so no tile is shared between its frames")
    }

    // MARK: - The file

    /// **A tile taken from another file is written as it is stored**: a file encoded taking every tile of an
    /// identical file is that file, byte for byte — whatever the pixels it was handed say.
    func testATakenTileIsWrittenAsItIsStored() throws {
        let width = 700, height = 600
        let pixels = (0..<(width * height * 4)).map { UInt8(truncatingIfNeeded: $0 &* 2654435761 >> 13) }
        let digest = Data(repeating: 7, count: 32)
        let file = try XCTUnwrap(BakeFile.encode(bgra: pixels, width: width, height: height, digest: digest))
        let header = try XCTUnwrap(BakeFile.Header.parse(file))
        let directory = try XCTUnwrap(BakeFile.Directory(header: header,
                                                         data: file.subdata(in: FrameBakeStore.headerBytes..<header.prefixBytes)))
        var taken: [Int: BakeFile.StoredTile] = [:]
        for entry in directory.entries.indices {
            taken[entry] = BakeFile.StoredTile(bytes: file.subdata(in: directory.fileRange(ofEntry: entry)),
                                               raw: directory.entries[entry] & FrameBakeStore.rawTileBit != 0)
        }
        var copy = Data()
        let blank = [UInt8](repeating: 0, count: pixels.count)
        try blank.withUnsafeBufferPointer {
            _ = try BakeFile.encode(bgra: $0, width: width, height: height, digest: digest, reusing: taken, into: &copy)
        }
        XCTAssertEqual(copy, file)
        XCTAssertEqual(header.fullTiles(under: 0), [0, 1, 2, 3], "a whole half tile is filtered from 2×2 full tiles")
    }
}
