import XCTest
import UIKit

/// **Tiled raster cels** (VIEWPORT_RENDER.md §2.4, step V5): a cel's versions share every 256² tile an edit did not
/// touch, an undo step keeps the tiles it replaced and wrote (TODO 6: priced by the damage, never the canvas), Undo
/// and Redo write those tiles back over a copy of the picture, and a picture let go of becomes tiles in the store —
/// blank and one-colour cells as directory entries — and comes back byte for byte.
final class RasterTilesLogicTests: XCTestCase {

    private let side = Tile.side
    private var tileBytes: Int { side * side * 4 }

    /// A residency whose tiles are charged in a budget of the test's own, spilled and stored synchronously.
    private func owner(tileBudget bytes: Int = 1 << 30) -> (residency: RasterResidency, budget: MemoryBudget) {
        let budget = MemoryBudget(totalBytes: bytes)
        budget.spiller = { $0() }
        let residency = RasterResidency(budgetBytes: 1 << 32, makeRoom: { _ in true }, tileBudget: budget)
        return (residency, budget)
    }

    /// A `width × height` cel painted `colour` everywhere, `spot` painted blue.
    private func cel(_ width: Int, _ height: Int, colour: UIColor? = .red, spot: CGRect? = nil,
                     using residency: RasterResidency) throws -> RasterLayerTexture {
        let size = CGSize(width: width, height: height)
        let source = try RasterSource.render(size: size, using: residency) { context in
            if let colour { context.setFillColor(colour.cgColor); context.fill(CGRect(origin: .zero, size: size)) }
            if let spot { context.setFillColor(UIColor.blue.cgColor); context.fill(spot) }
            return true
        }.get()
        return RasterLayerTexture(size: size, source: source, strokeCount: 1, residency: residency)
    }

    private func bytes(_ version: RasterSource?) throws -> [UInt8] {
        let version = try XCTUnwrap(version)
        let image = try XCTUnwrap(version.resolveImage().get().cgImage)
        return try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(image, width: image.width, height: image.height))
    }

    /// Paints a green square at `rect` through the stroke's landing seam.
    private func paint(_ raster: RasterLayerTexture, _ rect: CGRect) throws -> RasterTileEdit {
        try raster.write(in: rect) { context in
            context.setFillColor(UIColor.green.cgColor)
            context.fill(rect)
        }.get()
    }

    // MARK: - An edit replaces only the tiles it touches

    func testAnEditsNewVersionSharesEveryTileItDidNotTouch() throws {
        let (residency, _) = owner()
        let raster = try cel(1024, 1024, using: residency)
        let first = try XCTUnwrap(raster.versionWithTiles()?.tileGrid)
        let edit = try paint(raster, CGRect(x: 300, y: 300, width: 10, height: 10))
        XCTAssertEqual(edit.cells, [5], "(300, 300) is column 1, row 1 of a 4×4 grid")
        let second = try XCTUnwrap(raster.versionWithTiles()?.tileGrid)
        for index in first.cells.indices where index != 5 {
            XCTAssertTrue(first[index] === second[index], "cell \(index) is the same tile in both versions")
        }
        XCTAssertFalse(first[5] === second[5], "the touched cell is a new tile")
        XCTAssertTrue(edit.before[0] === first[5])
        XCTAssertTrue(edit.after[0] === second[5])
        XCTAssertTrue(try XCTUnwrap(edit.before[0]).isStored, "the replaced tile left the picture it borrowed for the store")
        // A third edit elsewhere keeps the second's tiles too: sharing carries across versions.
        _ = try paint(raster, CGRect(x: 900, y: 10, width: 4, height: 4))
        let third = try XCTUnwrap(raster.versionWithTiles()?.tileGrid)
        XCTAssertTrue(third[5] === second[5])
    }

    func testAnUndoStepKeepsTheDamageWhateverTheCanvasSize() throws {
        let (residency, _) = owner()
        var prices: [Int] = []
        for side in [1024, 4096] {
            let raster = try cel(side, side, using: residency)
            let edit = try paint(raster, CGRect(x: 300, y: 300, width: 10, height: 10))
            XCTAssertEqual(edit.kept.count, 2, "the tile before and the tile after")
            prices.append(edit.kept.reduce(0) { $0 + $1.spillableBytes })
        }
        XCTAssertEqual(prices, [2 * tileBytes, 2 * tileBytes], "a step's bytes follow its damage, not the canvas")
    }

    // MARK: - A landing's work follows its damage, not the canvas

    /// **A landing moves its cel's home, never its tiles one by one** — the same work at 1024² as at 4096². Moving every
    /// kept tile into the new picture cost a raster stroke +0.35–0.49 ms at 5000² against main (PERFORMANCE §47), and
    /// grows with the canvas.
    func testALandingMovesNoTileOneByOneWhateverTheCanvasSize() throws {
        let (residency, _) = owner()
        var moved: [Int] = []
        for side in [1024, 4096] {
            let raster = try cel(side, side, using: residency)
            _ = try paint(raster, CGRect(x: 300, y: 300, width: 10, height: 10))
            let before = RasterTile.movedOneByOne
            for step in 0..<3 { _ = try paint(raster, CGRect(x: 600 + step * 40, y: 40, width: 10, height: 10)) }
            moved.append(RasterTile.movedOneByOne - before)
        }
        XCTAssertEqual(moved, [0, 0], "three landings move no tile one by one, whatever the canvas size")
    }

    /// A landing charges what it copied. The real background spiller takes it to disk when no
    /// tile memory is available. A delayed writer can never borrow the original canvas.
    func testReplacedTilesSpillThroughTheScheduler() throws {
        let residency = RasterResidency(budgetBytes: 1 << 32, makeRoom: { _ in true },
                                        tileBudget: MemoryBudget(totalBytes: 0))
        let raster = try cel(1024, 1024, spot: CGRect(x: 270, y: 270, width: 8, height: 8), using: residency)
        let edit = try paint(raster, CGRect(x: 300, y: 300, width: 10, height: 10))
        let replaced = try XCTUnwrap(edit.before.first ?? nil)
        XCTAssertTrue(replaced.isStored)
        let written = expectation(for: NSPredicate { _, _ in residency.tileStore.diskBytes > 0 }, evaluatedWith: nil)
        withExtendedLifetime(edit) { wait(for: [written], timeout: 10) }
    }

    /// The home's moves leave every older version its own pixels: a cell the newer edits wrote was stored before the move.
    func testAnOlderVersionKeepsItsPixelsAsTheCelsHomeMoves() throws {
        let (residency, _) = owner()
        let raster = try cel(1024, 1024, using: residency)
        _ = try paint(raster, CGRect(x: 300, y: 300, width: 10, height: 10))
        let older = try XCTUnwrap(raster.versionWithTiles())
        let expected = try bytes(older)
        for step in 0..<3 { _ = try paint(raster, CGRect(x: 40 + step * 300, y: 600, width: 20, height: 20)) }
        _ = raster.versionWithTiles()
        XCTAssertTrue(older.giveUpPicture(), "the older version lets its picture go")
        XCTAssertEqual(try bytes(older), expected, "assembled from its tiles, the older version is its own pixels")
    }

    /// A cleared cel gives up its home: the last version's tiles read it, and moving it to the next edit's picture would
    /// put that picture under them.
    func testAClearedCelLeavesItsLastVersionsTilesAlone() throws {
        let (residency, _) = owner()
        let raster = try cel(1024, 1024, using: residency)
        _ = try paint(raster, CGRect(x: 300, y: 300, width: 10, height: 10))
        let last = try XCTUnwrap(raster.versionWithTiles())
        let expected = try bytes(last)
        raster.clear()
        _ = try paint(raster, CGRect(x: 10, y: 10, width: 10, height: 10))
        XCTAssertTrue(last.giveUpPicture(), "the last version lets its picture go")
        XCTAssertEqual(try bytes(last), expected, "assembled from its tiles, the last version is its own pixels")
    }

    /// A version that was given its cells by a reader before the cel settled it (`tileGrid`) is not the home's: the cel
    /// gives the home up rather than move it over cells that version's edit wrote and never stored.
    func testAVersionGivenCellsElsewhereLeavesTheOlderVersionsTilesAlone() throws {
        let (residency, _) = owner()
        let raster = try cel(1024, 1024, using: residency)
        _ = try paint(raster, CGRect(x: 300, y: 300, width: 10, height: 10))
        let older = try XCTUnwrap(raster.versionWithTiles())
        let expected = try bytes(older)
        let hole = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.black.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        _ = try raster.erase(patch: hole, at: CGPoint(x: 600, y: 600), opacity: 1).get()
        XCTAssertNotNil(raster.snapshot()?.tileGrid, "a reader gives the erased version its own cells")
        _ = try paint(raster, CGRect(x: 10, y: 10, width: 10, height: 10))
        XCTAssertTrue(older.giveUpPicture(), "the older version lets its picture go")
        XCTAssertEqual(try bytes(older), expected, "assembled from its tiles, the older version is its own pixels")
    }

    // MARK: - Undo and Redo write tiles back

    func testUndoAndRedoAreTileWritesOverACopyAndRestoreTheExactPixels() throws {
        let (residency, _) = owner()
        let raster = try cel(700, 600, spot: CGRect(x: 10, y: 10, width: 50, height: 50), using: residency)
        let original = try bytes(raster.snapshot())
        // Across a cell edge and the ragged last column, so every cell shape is written back.
        let edit = try paint(raster, CGRect(x: 240, y: 200, width: 450, height: 120))
        let painted = try bytes(raster.snapshot())
        XCTAssertNotEqual(painted, original, "PREMISE: the edit changed pixels")
        let undone = try raster.version(replacing: edit.cells, with: edit.before).get()
        raster.reset(toSource: undone, strokeCount: 1)
        XCTAssertEqual(try bytes(raster.snapshot()), original, "Undo is the picture before, byte for byte")
        let redone = try raster.version(replacing: edit.cells, with: edit.after).get()
        raster.reset(toSource: redone, strokeCount: 2)
        XCTAssertEqual(try bytes(raster.snapshot()), painted, "Redo is the picture after, byte for byte")
        let cells = try XCTUnwrap(redone.tileGrid)
        let untouched = try XCTUnwrap(undone.tileGrid)
        for index in cells.cells.indices where !edit.cells.contains(index) {
            XCTAssertTrue(cells[index] === untouched[index], "Undo and Redo share every cell the edit did not touch")
        }
    }

    func testABlankCelsFirstEditKeepsBlankCellsAsNothing() throws {
        let (residency, _) = owner()
        let raster = RasterLayerTexture(size: CGSize(width: 1024, height: 1024), residency: residency)
        let edit = try paint(raster, CGRect(x: 10, y: 10, width: 20, height: 20))
        XCTAssertEqual(edit.cells, [0])
        XCTAssertNil(edit.before[0], "a blank cell has no tile")
        let grid = try XCTUnwrap(raster.versionWithTiles()?.tileGrid)
        XCTAssertEqual(grid.cells.compactMap { $0 }.count, 1, "only the painted cell holds a tile")
        let undone = try raster.version(replacing: edit.cells, with: edit.before).get()
        XCTAssertEqual(Set(try bytes(undone)), [0], "Undo of the first stroke is blank paper")
    }

    // MARK: - A whole-picture edit shares what it left alone

    func testAWholePictureEditKeepsOnlyTheCellsItChangedAndTheOldVersionLetsItsPictureGo() throws {
        let (residency, _) = owner()
        let before = try cel(1024, 1024, spot: CGRect(x: 10, y: 10, width: 5, height: 5), using: residency)
        let oldVersion = try XCTUnwrap(before.versionWithTiles())
        let oldBytes = try bytes(oldVersion)
        // A fill-like flatten: the whole picture drawn again, one cell changed.
        let redrawn = try RasterSource.render(size: before.size, using: residency) { context in
            context.setFillColor(UIColor.red.cgColor); context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
            context.setFillColor(UIColor.blue.cgColor); context.fill(CGRect(x: 10, y: 10, width: 5, height: 5))
            context.setFillColor(UIColor.green.cgColor); context.fill(CGRect(x: 600, y: 600, width: 30, height: 30))
            return true
        }.get()
        redrawn.sharingCells(with: oldVersion)
        let after = RasterLayerTexture(size: before.size, source: redrawn, strokeCount: 1, residency: residency)
        let kept = RasterUndoCost.kept(from: RasterUndoCost.sources(rasters: [before]),
                                       to: RasterUndoCost.sources(rasters: [after]))
        XCTAssertEqual(kept.count, 2, "cell 10's tile before and after — the other fifteen are shared")
        XCTAssertEqual(kept.reduce(0) { $0 + $1.spillableBytes }, 2 * tileBytes)
        XCTAssertNil(oldVersion.nativeLease, "the version the step took off the cel let its picture go")
        XCTAssertEqual(try bytes(oldVersion), oldBytes, "and assembles back from its tiles byte for byte")
    }

    func testAVersionSharingNothingIsKeptWholeAndCopiesNothingOnThePress() throws {
        let (residency, budget) = owner()
        let deleted = try cel(512, 512, using: residency)
        let charged = budget.entryBytes
        let kept = RasterUndoCost.kept(from: RasterUndoCost.sources(rasters: [deleted]), to: [:])
        XCTAssertEqual(kept.count, 1, "a deleted layer's version is the step's whole")
        XCTAssertTrue(kept.first is RasterSource)
        XCTAssertEqual(budget.entryBytes, charged, "nothing was copied into the store on the press")
    }

    // MARK: - Letting a picture go, and getting it back

    func testAPictureLetGoIsTilesWithBlankAndOneColourCellsAsDirectoryEntries() throws {
        let (residency, budget) = owner()
        // 2048² (64 cells): one cell painted with detail, the rest blank.
        let raster = try cel(2048, 2048, colour: nil, spot: CGRect(x: 1000, y: 1000, width: 17, height: 9), using: residency)
        let version = try XCTUnwrap(raster.versionWithTiles())
        let original = try bytes(version)
        XCTAssertTrue(version.releaseResidentPixels())
        XCTAssertNil(version.nativeLease)
        XCTAssertEqual(residency.usage.pixelBytes, 0, "the picture is gone from memory")
        XCTAssertEqual(residency.tileStore.counters.diskWrites, 1, "one painted cell is the only tile written")
        XCTAssertEqual(budget.entryBytes, 0, "an evicted picture's tiles are asked onto disk, not kept in memory")
        XCTAssertEqual(residency.tileStore.tileCount, 64, "every cell is in the store's directory")
        XCTAssertEqual(try bytes(version), original, "the picture assembles back byte for byte")
    }

    /// The display holds the current picture until its replacement is ready. Background tile copies
    /// may still be queued when the next stroke arrives. A previous edit must not cost an extra
    /// canvas-sized buffer or refuse the next edit. Two pictures plus the same checkpoint reserve
    /// suffice for either schedule, both drawing and stepping through history.
    func testDelayedTileCopiesDoNotCostAnExtraPictureOrRefuseTheNextEdit() throws {
        let side = 1024, picture = side * side * 4
        let reserve = try XCTUnwrap(LZ4Block.checkpointWorkingBytes(picture))
        for room in [3, 2] {
            for delayed in [false, true] {
                let budget = room * picture + reserve
                let tileBudget = MemoryBudget(totalBytes: 8 * picture)
                let residency = RasterResidency(budgetBytes: budget, makeRoom: { _ in true }, tileBudget: tileBudget)
                var waiting: [() -> Void] = []
                tileBudget.spiller = { work in
                    if delayed { waiting.append(work) } else { work() }
                }
                defer {
                    tileBudget.spiller = { $0() }
                    waiting.forEach { $0() }
                    waiting.removeAll()
                }
                let raster = try autoreleasepool {
                    try cel(side, side, spot: CGRect(x: 2, y: 2, width: 6, height: 6), using: residency)
                }
                var edits: [RasterTileEdit] = []
                let label = "budget=\(budget) delayed=\(delayed)"
                for index in 0..<3 {
                    try autoreleasepool {
                        let shown = try raster.renderToUIImage().get()
                        let rect = CGRect(x: 12 + index * 256, y: 12, width: 10, height: 10)
                        let edit = try withExtendedLifetime(shown) { try paint(raster, rect) }
                        edits.append(edit)
                    }
                }
                XCTAssertEqual(residency.usage.pixelBytes, picture, "no pending job borrows a prior canvas: \(label)")
                print("RASTERBURST \(label) strokes=\(residency.usage.highWaterBytes)")
                for edit in edits.reversed() {
                    try autoreleasepool {
                        let shown = try raster.renderToUIImage().get()
                        let previous = try withExtendedLifetime(shown) {
                            try raster.version(replacing: edit.cells, with: edit.before).get()
                        }
                        raster.reset(toSource: previous, strokeCount: 1)
                    }
                }
                withExtendedLifetime(raster) {
                    XCTAssertEqual(residency.usage.pixelBytes, picture, "Undo releases the old canvas too: \(label)")
                }
                print("RASTERBURST \(label) peak=\(residency.usage.highWaterBytes)")
                XCTAssertLessThanOrEqual(residency.usage.highWaterBytes, 2 * picture, label)
                XCTAssertEqual(residency.usage.evictions, 0, "the current picture was never sacrificed: \(label)")
            }
        }
    }

    /// The stroke that needs more room must fail before it changes the drawing. Older tiles remain
    /// readable. When the disk has space again, the pending spill and the same stroke can both finish.
    @MainActor
    func testAFullDiskKeepsUndoAndRefusesTheNextStrokeBeforeDrawing() throws {
        struct FixedDisk: DiskSpace {
            let free: Int
            func freeBytes(at url: URL) -> Int? { free }
        }
        let disk = BakeDiskLimit.disk
        defer { BakeDiskLimit.disk = disk }
        BakeDiskLimit.disk = FixedDisk(free: 0)
        let (residency, _) = owner()
        let raster = try cel(512, 512, spot: CGRect(x: 5, y: 5, width: 10, height: 10), using: residency)
        let original = try bytes(raster.snapshot())
        let manager = CanvasManager()
        manager.canvasSize = raster.size
        XCTAssertTrue(manager.addLayer())
        manager.layers[manager.currentLayerIndex].cels[0].raster = raster
        defer { manager.closeFrameBaker() }
        let first = try paint(raster, CGRect(x: 32, y: 32, width: 8, height: 8))
        let held = try XCTUnwrap(first.before[0])
        _ = held.spill()
        XCTAssertEqual(residency.tileStore.diskBytes, 0)
        XCTAssertFalse(manager.beginCanvasEdit(), "fills, shapes and structural edits share this admission")
        XCTAssertEqual(manager.notice?.code, "rasterStorageFull")
        XCTAssertTrue(manager.settleInteractiveState(), "saving a settled picture is still possible")
        let afterFirst = try bytes(raster.snapshot())
        let rect = CGRect(x: 80, y: 80, width: 10, height: 10)
        XCTAssertThrowsError(try paint(raster, rect)) { error in
            XCTAssertEqual(error as? RasterResidency.Failure, .checkpointFailed)
        }
        XCTAssertTrue(try bytes(raster.snapshot()) == afterFirst, "refusing the second stroke left the first intact")
        let undo = try raster.version(replacing: first.cells, with: first.before).get()
        raster.reset(toSource: undo, strokeCount: 1)
        XCTAssertTrue(try bytes(raster.snapshot()) == original, "the old pixels are still available for Undo")
        let redo = try raster.version(replacing: first.cells, with: first.after).get()
        raster.reset(toSource: redo, strokeCount: 2)
        XCTAssertTrue(try bytes(raster.snapshot()) == afterFirst, "Redo restores the accepted stroke")
        BakeDiskLimit.disk = FixedDisk(free: 100 << 30)
        // The next admission retries the spill. This test's spiller runs synchronously.
        XCTAssertTrue(manager.beginCanvasEdit(), "room on disk permits the next edit")
        XCTAssertGreaterThan(residency.tileStore.diskBytes, 0)
        _ = try paint(raster, rect)
        XCTAssertTrue(try bytes(raster.snapshot()) != afterFirst)
    }

    func testTilesWrittenToDiskComeBackForUndo() throws {
        // A budget of two tiles: the undo step's tiles are written out as they are stored.
        let (residency, budget) = owner(tileBudget: 2 * 256 * 256 * 4)
        // A gradient, so the replaced tiles are pixels (a one-colour tile is a directory entry and never a file).
        let size = CGSize(width: 1024, height: 1024)
        let graded = try RasterSource.render(size: size, using: residency) { context in
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [UIColor.red.cgColor, UIColor.yellow.cgColor] as CFArray, locations: [0, 1])!
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 1024, y: 1024), options: [])
            return true
        }.get()
        let raster = RasterLayerTexture(size: size, source: graded, strokeCount: 1, residency: residency)
        let original = try bytes(raster.snapshot())
        var edits: [RasterTileEdit] = []
        for index in 0..<4 { edits.append(try paint(raster, CGRect(x: index * 256 + 5, y: 5, width: 20, height: 20))) }
        for edit in edits { edit.kept.forEach { _ = $0.spill() } }
        XCTAssertLessThanOrEqual(budget.entryBytes, 2 * tileBytes, "PREMISE: the tiles are on disk, not in memory")
        XCTAssertGreaterThan(residency.tileStore.counters.diskWrites, 0, "PREMISE: tiles were written")
        for edit in edits.reversed() {
            raster.reset(toSource: try raster.version(replacing: edit.cells, with: edit.before).get(), strokeCount: 1)
        }
        XCTAssertGreaterThan(residency.tileStore.counters.diskReads, 0, "Undo read its tiles back")
        XCTAssertEqual(try bytes(raster.snapshot()), original)
    }

    // MARK: - The owner's memory rule (TODO (9), Dec 9): nothing grows with the canvas or the stroke count

    /// **What a raster cel's tiles hold in memory is the same at every canvas size and every stroke count.** A
    /// gradient cel (every tile real pixels) takes 8 or 16 strokes, each in a cell of its own, recorded on the history
    /// as the canvas records one (`StrokeCanvasView.registerRasterUndo`: the step keeps `edit.kept`), on one budget for
    /// the tiles and the history as in the app. The tiles' resident bytes must be the same at 1024², 2048² and 4096²
    /// and with 8 or 16 strokes: the newest five steps' tiles in memory, the rest on disk. The cel's own picture (what
    /// the canvas draws from) is one picture whatever the stroke count — the one canvas-sized holder left, V4/V7's.
    func testTileBytesInMemoryStayFlatAsTheCanvasAndTheStrokeCountGrow() throws {
        var tileBytesHeld: [String: Int] = [:]
        for canvas in [1024, 2048, 4096] {
            var pictureBytes: Set<Int> = []
            for strokes in [8, 16] {
                let (residency, budget) = owner()
                let history = UndoHistory(budget: budget, spillLimit: { .max })
                let size = CGSize(width: canvas, height: canvas)
                let graded = try RasterSource.render(size: size, using: residency) { context in
                    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                              colors: [UIColor.red.cgColor, UIColor.yellow.cgColor] as CFArray,
                                              locations: [0, 1])!
                    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: canvas, y: canvas), options: [])
                    return true
                }.get()
                let raster = RasterLayerTexture(size: size, source: graded, strokeCount: 1, residency: residency)
                for index in 0..<strokes {
                    // Cells of the top-left 1024², the same ones at every canvas size.
                    let rect = CGRect(x: (index % 4) * side + 30, y: (index / 4) * side + 30, width: 40, height: 40)
                    let edit = try paint(raster, rect)
                    XCTAssertEqual(edit.cells.count, 1, "PREMISE: each stroke touches one cell")
                    history.record(.init(label: .brushStroke, cost: 0, spillables: edit.kept, undo: {}, redo: {}))
                }
                _ = raster.versionWithTiles()
                tileBytesHeld["\(canvas)² × \(strokes) strokes"] = budget.entryBytes
                pictureBytes.insert(residency.usage.pixelBytes)
                XCTAssertGreaterThan(residency.tileStore.counters.diskWrites, 0,
                                     "PREMISE: steps past the newest five wrote their tiles out")
                withExtendedLifetime(history) {}
            }
            XCTAssertEqual(pictureBytes.count, 1, "\(canvas)²: the cel's pictures do not grow with strokes \(pictureBytes)")
        }
        XCTAssertEqual(Set(tileBytesHeld.values).count, 1, "tiles in memory are flat: \(tileBytesHeld)")
        XCTAssertLessThanOrEqual(tileBytesHeld.values.max() ?? .max, 2 * UndoHistory.residentSteps * tileBytes,
                                 "at most the newest five steps' tiles, before and after: \(tileBytesHeld)")
    }

    func testTheSavedPictureOfATiledVersionIsTheSameFile() throws {
        let (residency, _) = owner()
        let raster = try cel(700, 300, spot: CGRect(x: 280, y: 20, width: 100, height: 200), using: residency)
        let version = try XCTUnwrap(raster.versionWithTiles())
        let saved = try version.portablePNGData().get()
        XCTAssertTrue(version.giveUpPicture())
        XCTAssertEqual(try version.portablePNGData().get(), saved, "the PNG a save writes is unchanged by tiling")
    }
}
