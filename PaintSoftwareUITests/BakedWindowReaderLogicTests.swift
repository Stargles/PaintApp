import XCTest
import UIKit

/// **A stopped, zoomed-in canvas reads the full-size tiles its window shows and no others** — VIEWPORT_RENDER.md §4,
/// V4's first milestone: `FrameBakeStore.readWindow`, and `BakedWindowReader`, which owns the one read in flight.
///
/// The reader runs on the scheduler's virtual executor, so what is cancelled, joined or superseded is a walk the test
/// takes step by step and never a race.
@MainActor
final class BakedWindowReaderLogicTests: XCTestCase {

    private var root: URL!
    private var store: FrameBakeStore!
    private var executor: VirtualExecutor!
    private var scheduler: Scheduler!
    private var reader: BakedWindowReader!
    private var landings = 0
    private var unreadable: [FrameBakeKey] = []

    /// 3×3 tiles with a ragged right and bottom edge.
    private let width = 1100, height = 1300
    private var tile: Int { FrameBakeStore.tileSide }

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BakedWindowReaderLogicTests-" + UUID().uuidString, isDirectory: true)
        store = FrameBakeStore(root: root, byteCeiling: 512 << 20)
        executor = VirtualExecutor()
        scheduler = Scheduler(executor: executor, machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4))
        reader = BakedWindowReader(store: store, scheduler: scheduler)
        landings = 0
        unreadable = []
        reader.landed = { [weak self] in self?.landings += 1 }
        reader.fileWasUnreadable = { [weak self] in self?.unreadable.append($0) }
    }

    override func tearDown() {
        MemoryBudget.shared.availableOverrideBytes = nil
        reader = nil
        scheduler = nil
        executor = nil
        store = nil
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    // MARK: - Fixtures

    private func key(_ seed: UInt8) -> FrameBakeKey { FrameBakeKey(rawDigest: Data(repeating: seed, count: 32)) }

    /// Opaque noise in the left tile column (stored raw) and a half see-through ramp in the others (stored compressed),
    /// so a row of tiles mixes the two and every pixel says where it came from.
    private func picture() -> [UInt8] {
        var state: UInt64 = 0x2545F4914F6CDD1D
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                if x < tile {
                    state ^= state << 13; state ^= state >> 7; state ^= state << 17
                    bytes[i] = UInt8(truncatingIfNeeded: state >> 24)
                    bytes[i + 1] = UInt8(truncatingIfNeeded: state >> 32)
                    bytes[i + 2] = UInt8(truncatingIfNeeded: state >> 40)
                } else {
                    bytes[i] = UInt8(x * 37 % 127)
                    bytes[i + 1] = UInt8(y / 8 % 113)
                    bytes[i + 2] = UInt8((x / tile) * 16 + y / tile)
                    bytes[i + 3] = 128
                }
            }
        }
        return bytes
    }

    @discardableResult
    private func bake(_ key: FrameBakeKey) -> [UInt8] {
        let pixels = picture()
        guard case .success = store.store(pixels: (pixels, width, height), for: key) else {
            XCTFail("setup: the bake is written")
            return pixels
        }
        return pixels
    }

    private func directory(of key: FrameBakeKey) throws -> BakeFile.Directory {
        let file = try Data(contentsOf: store.url(for: key))
        let header = try XCTUnwrap(BakeFile.Header.parse(file.prefix(FrameBakeStore.headerBytes)))
        let stored = Data(file.dropFirst(FrameBakeStore.headerBytes).prefix(header.directoryBytes))
        return try XCTUnwrap(BakeFile.Directory(header: header, data: stored))
    }

    /// Overwrites the stored bytes of one full-level tile, leaving the file's length and directory whole.
    private func damage(column: Int, row: Int, of key: FrameBakeKey) throws {
        let starts = try directory(of: key).fullTileStarts(), index = row * 3 + column
        var file = try Data(contentsOf: store.url(for: key))
        XCTAssertLessThan(starts[index + 1] - starts[index], tile * tile * 4 / 2, "PREMISE: the damaged tile is a compressed one")
        file.replaceSubrange(starts[index]..<starts[index + 1], with: Data(repeating: 0xFF, count: starts[index + 1] - starts[index]))
        try file.write(to: store.url(for: key))
    }

    private func bytes(of rect: PixelRect, in whole: [UInt8]) -> [UInt8] {
        columns(rect.x..<rect.x + rect.width, rows: rect.y..<rect.y + rect.height, of: whole, width: width)
    }

    private func columns(_ columns: Range<Int>, rows: Range<Int>, of bytes: [UInt8], width: Int) -> [UInt8] {
        var cut: [UInt8] = []
        cut.reserveCapacity(columns.count * rows.count * 4)
        for row in rows {
            let start = (row * width + columns.lowerBound) * 4
            cut += bytes[start..<start + columns.count * 4]
        }
        return cut
    }

    private func bytes(_ picture: BakedWindowPicture) throws -> [UInt8] {
        try XCTUnwrap(FrameBakeStore.bgraBytes(picture.region.image)).bytes
    }

    /// Runs the read in flight to its landing.
    private func finishTheRead() {
        executor.drainMain()
        while !executor.workers.isEmpty {
            executor.runWorker()
            executor.drainMain()
        }
    }

    // MARK: - The read

    /// **The part is the whole frame's own bytes there**, across tile seams, at both ragged edges and over raw and
    /// compressed tiles alike — and it is the tiles under the rectangle, not one more.
    func testAWindowReadIsTheWholeFramesBytesOfTheTilesUnderItAndNoOthers() throws {
        let key = key(1), whole = bake(key)
        XCTAssertEqual(Array(try XCTUnwrap(store.loadDecoded(key)).pixels), whole, "PREMISE: the whole read is the picture")
        for (asked, covered) in [
            (PixelRect(x: 10, y: 20, width: 30, height: 40), PixelRect(x: 0, y: 0, width: 512, height: 512)),
            (PixelRect(x: 500, y: 100, width: 40, height: 40), PixelRect(x: 0, y: 0, width: 1024, height: 512)),
            (PixelRect(x: 511, y: 511, width: 2, height: 2), PixelRect(x: 0, y: 0, width: 1024, height: 1024)),
            (PixelRect(x: 512, y: 512, width: 512, height: 512), PixelRect(x: 512, y: 512, width: 512, height: 512)),
            (PixelRect(x: 1090, y: 1290, width: 10, height: 10), PixelRect(x: 1024, y: 1024, width: 76, height: 276)),
            (PixelRect(x: 1000, y: 1000, width: 900, height: 900), PixelRect(x: 512, y: 512, width: 588, height: 788)),
            (PixelRect(x: 0, y: 0, width: 1100, height: 1300), PixelRect(x: 0, y: 0, width: 1100, height: 1300))
        ] {
            let part = try XCTUnwrap(try store.readWindow(key, covering: asked).picture, "\(asked)")
            XCTAssertEqual(part.region.rect, covered, "the tiles under \(asked)")
            XCTAssertEqual([part.width, part.height, part.region.level], [width, height, 0], "placed in the whole frame")
            XCTAssertTrue(try bytes(part) == bytes(of: covered, in: whole), "\(asked) differs from the whole frame")
        }
    }

    /// **A read costs what the window shows**: the memory held for a part is its tiles', and it goes with the part.
    func testAWindowReadHoldsItsTilesMemoryAndGivesItBack() throws {
        let key = key(2)
        bake(key)
        let before = MemoryBudget.shared.inFlightBytes
        try autoreleasepool {
            let part = try XCTUnwrap(try store.readWindow(key, covering: PixelRect(x: 600, y: 600, width: 50, height: 50)).picture)
            XCTAssertEqual(MemoryBudget.shared.inFlightBytes - before, tile * tile * 4, "one tile of nine is held")
            XCTAssertEqual(part.region.image.width, tile)
        }
        XCTAssertEqual(MemoryBudget.shared.inFlightBytes, before, "nothing is held once the part is gone")
    }

    /// **A cancelled read stops between two rows of tiles**, leaves the file as it was and gives its memory back.
    func testACancelledReadStopsAtTheNextRowAndLeavesTheFileAndTheMemory() throws {
        struct Cancelled: Error {}
        let key = key(3), whole = bake(key)
        let before = MemoryBudget.shared.inFlightBytes
        var rows = 0
        XCTAssertThrowsError(try store.readWindow(key, covering: PixelRect(x: 0, y: 0, width: width, height: height), checkpoint: {
            rows += 1
            if rows == 2 { throw Cancelled() }
        })) { XCTAssertTrue($0 is Cancelled, "\($0)") }
        XCTAssertEqual(rows, 2, "the third row is never begun")
        XCTAssertEqual(MemoryBudget.shared.inFlightBytes, before, "the half-read part's memory is back")
        XCTAssertTrue(store.contains(key))
        XCTAssertEqual(Array(try XCTUnwrap(store.loadDecoded(key)).pixels), whole, "the file still reads whole")
    }

    /// **Refused memory is not a bad file**: nothing is answered, and the frame reads once there is room.
    func testRefusedMemoryDeclinesTheReadAndKeepsTheFile() throws {
        let key = key(4), rect = PixelRect(x: 600, y: 600, width: 50, height: 50)
        bake(key)
        MemoryBudget.shared.availableOverrideBytes = 1
        let refused = try JobClass.$outsideAJob.withValue(.later) { try store.readWindow(key, covering: rect) }
        MemoryBudget.shared.availableOverrideBytes = nil
        guard case .declined = refused else { return XCTFail("refused memory answered \(refused)") }
        XCTAssertTrue(store.contains(key), "the file is kept")
        XCTAssertNotNil(try store.readWindow(key, covering: rect).picture)
    }

    /// **A window beside the frame shows none of it**, which says nothing against the file.
    func testAWindowOffTheFrameIsDeclinedAndKeepsTheFile() throws {
        let key = key(5)
        bake(key)
        let read = try store.readWindow(key, covering: PixelRect(x: width + 5, y: 10, width: 40, height: 40))
        guard case .declined = read else { return XCTFail("answered \(read)") }
        XCTAssertTrue(store.contains(key))
    }

    /// **A damaged tile in view is a miss and its file goes**, as for a whole read; one out of view is not read at all.
    func testADamagedTileInViewIsAMissAndOneOutOfViewIsNotSeen() throws {
        let key = key(6), whole = bake(key)
        try damage(column: 1, row: 1, of: key)
        let beside = PixelRect(x: 1030, y: 20, width: 40, height: 40)
        let part = try XCTUnwrap(try store.readWindow(key, covering: beside).picture, "the damage is out of view")
        XCTAssertTrue(try bytes(part) == bytes(of: part.region.rect, in: whole))
        XCTAssertTrue(store.contains(key))
        let read = try store.readWindow(key, covering: PixelRect(x: 600, y: 600, width: 40, height: 40))
        guard case .unavailable = read else { return XCTFail("a damaged tile answered \(read)") }
        XCTAssertFalse(store.contains(key), "the damaged file is gone, so the frame can be baked again")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: key).path))
    }

    /// **A part never passes for the whole frame**: it answers what it holds and nothing larger.
    func testAPartAnswersOnlyWhatItHolds() throws {
        let key = key(7)
        bake(key)
        let part = try XCTUnwrap(try store.readWindow(key, covering: PixelRect(x: 520, y: 520, width: 50, height: 50)).picture)
        XCTAssertEqual(part.read(PixelRect(x: 512, y: 512, width: 512, height: 512), level: 0) { $0.rect },
                       PixelRect(x: 512, y: 512, width: 512, height: 512))
        XCTAssertNil(part.read(PixelRect(x: 511, y: 600, width: 20, height: 20), level: 0) { $0.rect }, "one pixel to the left")
        XCTAssertNotNil(part.read(PixelRect(x: 256, y: 256, width: 256, height: 256), level: 1) { $0.rect }, "level 1 of the same pixels")
        XCTAssertNil(part.read(PixelRect(x: 256, y: 256, width: 257, height: 256), level: 1) { $0.rect })
        XCTAssertNil(part.read(PixelRect(x: 0, y: 0, width: width, height: height), level: 0) { $0.rect }, "the whole frame")
    }

    // MARK: - Drawn

    private let surfaceSide = 300

    /// The window's surface: `draw` into the bitmap `WindowSurfaceView` hands it, at `zoom` screen pixels a canvas point
    /// with canvas point (`x`, `y`) at its corner, turned by `turn`.
    private func surface(x: CGFloat, y: CGFloat, zoom: CGFloat, turn: CGFloat = 0,
                         _ draw: (BakedFrameWindow, CGContext) -> Bool) throws -> [UInt8] {
        let toCanvas = CGAffineTransform(translationX: x, y: y).rotated(by: turn).scaledBy(x: 1 / zoom, y: 1 / zoom)
        let window = try XCTUnwrap(BakedFrameWindow(hostSize: CGSize(width: surfaceSide, height: surfaceSide), screenScale: 1,
                                                    hostToCanvas: toCanvas))
        var bytes = [UInt8](repeating: 0, count: surfaceSide * surfaceSide * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let cg = CGContext(data: buffer.baseAddress, width: surfaceSide, height: surfaceSide, bitsPerComponent: 8,
                                     bytesPerRow: surfaceSide * 4, space: PixelOps.sRGBColorSpace, bitmapInfo: info)
            else { return XCTFail("no surface") }
            cg.translateBy(x: 0, y: CGFloat(surfaceSide))
            cg.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(cg)
            XCTAssertTrue(draw(window, cg), "drawn")
            UIGraphicsPopContext()
        }
        return bytes
    }

    private func source(_ key: FrameBakeKey, _ level: BakeLevel) throws -> ImagePictureSource {
        ImagePictureSource(try XCTUnwrap(store.loadDecoded(key, level: level)?.makeImage()))
    }

    private var canvas: CGSize { CGSize(width: width, height: height) }

    /// **The sharp picture is the whole full-size frame's picture, byte for byte** — asked for by the window itself,
    /// at fractional zooms and turns, across seams and past the ragged edge.
    func testTheStoppedPictureIsTheWholeFullSizeDrawByteForByte() throws {
        let key = key(8)
        bake(key)
        let full = try source(key, .full), half = try source(key, .half)
        for (x, y, zoom, turn) in [(10.25, 20.5, 1.7, 0.0), (400.3, 430.7, 1.13, 0.0), (820.5, 1010.25, 1.37, 0.0),
                                   (600.0, 500.0, 1.21, 0.31), (900.5, 900.5, 0.83, -0.2)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            let whole = try surface(x: x, y: y, zoom: zoom, turn: turn) { $0.draw(full, canvasSize: canvas, backdrop: .gray, in: $1) }
            let sharp = try surface(x: x, y: y, zoom: zoom, turn: turn) { window, cg in
                guard let asked = window.fullSizePart(width: width, height: height, canvasSize: canvas),
                      let part = (try? store.readWindow(key, covering: asked))?.picture else { return false }
                XCTAssertLessThan(part.region.rect.byteCount, full.whole.byteCount, "PREMISE: part of the frame")
                return window.draw(half, sharpened: part, canvasSize: canvas, backdrop: .gray, in: cg)
            }
            XCTAssertTrue(sharp == whole, "\(zip(sharp, whole).filter { $0 != $1 }.count) bytes differ at \((x, y, zoom, turn))")
        }
    }

    /// **A part the view has partly left still sharpens what it covers**, over the coarser whole: the same bytes as the
    /// whole full-size draw inside it, the coarser frame's outside, and see-through ink laid down once.
    func testAPartTheViewHasPartlyLeftIsLaidOverTheCoarserFrame() throws {
        let key = key(9)
        bake(key)
        let full = try source(key, .full), half = try source(key, .half)
        // The middle tile, x 512..<1024 and y 512..<1024, under a window from (900, 600): it covers the left 124 points.
        let part = try XCTUnwrap(try store.readWindow(key, covering: PixelRect(x: 600, y: 600, width: 20, height: 20)).picture)
        let x: CGFloat = 900, y: CGFloat = 600, zoom: CGFloat = 1.5
        let sharp = try surface(x: x, y: y, zoom: zoom) { $0.draw(full, canvasSize: canvas, backdrop: .gray, in: $1) }
        let coarse = try surface(x: x, y: y, zoom: zoom) { $0.draw(half, canvasSize: canvas, backdrop: .gray, in: $1) }
        let drawn = try surface(x: x, y: y, zoom: zoom) { $0.draw(half, sharpened: part, canvasSize: canvas, backdrop: .gray, in: $1) }
        let edge = Int((1024 - x) * zoom), rim = 5
        let held = 0..<(edge - rim), left = (edge + rim)..<surfaceSide
        func cut(_ range: Range<Int>, _ bytes: [UInt8]) -> [UInt8] {
            columns(range, rows: 0..<surfaceSide, of: bytes, width: surfaceSide)
        }
        XCTAssertFalse(cut(held, sharp) == cut(held, coarse), "PREMISE: the two sizes draw differently")
        XCTAssertTrue(cut(held, drawn) == cut(held, sharp), "sharp where the part is held")
        XCTAssertTrue(cut(left, drawn) == cut(left, coarse), "the coarser frame elsewhere")
    }

    /// **A draw that shows nothing says so**, so the surface keeps its last picture.
    func testADrawWithNothingToDrawFromIsRefused() throws {
        struct Unreadable: PictureSource {
            let width: Int, height: Int
            func read<T>(_ rect: PixelRect, level: Int, _ body: (PictureRegion) -> T) -> T? { nil }
        }
        _ = try surface(x: 10, y: 10, zoom: 1) { window, cg in
            !window.draw(Unreadable(width: width, height: height), sharpened: nil, canvasSize: canvas, backdrop: .gray, in: cg)
        }
    }

    // MARK: - The reader

    private let window = PixelRect(x: 520, y: 520, width: 300, height: 300)

    /// **One hold, one read, one landing** — however many times the pass asks while it is on its way.
    func testAskingAgainForWhatIsBeingReadJoinsItAndLandsOnce() {
        let key = key(10)
        bake(key)
        let reads = store.fileReadCount
        XCTAssertEqual(reader.ask(key, for: window), .reading)
        executor.drainMain()
        XCTAssertEqual(executor.workers.count, 1, "PREMISE: the read has begun")
        XCTAssertEqual(reader.ask(key, for: window), .reading)
        XCTAssertEqual(reader.ask(key, for: PixelRect(x: 600, y: 600, width: 20, height: 20)), .reading, "part of the same window")
        XCTAssertNil(reader.held)
        executor.drainMain()
        XCTAssertEqual(executor.workers.count, 1, "asking again starts nothing")
        finishTheRead()
        XCTAssertEqual(store.fileReadCount - reads, 1, "one read")
        XCTAssertEqual(landings, 1, "one landing")
        XCTAssertEqual(reader.held?.key, key)
        XCTAssertEqual(reader.ask(key, for: window), .held)
        XCTAssertEqual(reader.ask(key, for: PixelRect(x: 700, y: 900, width: 300, height: 100)), .held,
                       "a pan inside the tiles held reads nothing")
        finishTheRead()
        XCTAssertEqual([store.fileReadCount - reads, landings], [1, 1])
    }

    /// **The read is an answer** — first in the queue, and never started on the main thread's turn.
    func testTheReadIsAnAnswer() {
        let key = key(11)
        bake(key)
        var classes: [JobClass] = []
        executor.onStart = { classes.append($0) }
        let reads = store.fileReadCount
        _ = reader.ask(key, for: window)
        XCTAssertEqual(store.fileReadCount, reads, "asking reads nothing itself")
        executor.drainMain()
        XCTAssertEqual(classes, [.answer])
        finishTheRead()
    }

    /// **A moved view cancels the read under way**: it lands nothing, and what was held stays on screen.
    func testAMovedViewCancelsTheReadAndKeepsWhatIsHeld() {
        let key = key(12)
        bake(key)
        _ = reader.ask(key, for: window)
        finishTheRead()
        let held = reader.held?.picture.region.rect
        XCTAssertEqual(reader.ask(key, for: PixelRect(x: 0, y: 0, width: 40, height: 40)), .reading, "a pan off the tiles held")
        executor.drainMain()
        reader.stop()
        finishTheRead()
        XCTAssertEqual(landings, 1, "the cancelled read lands nothing")
        XCTAssertEqual(reader.held?.picture.region.rect, held)
        XCTAssertEqual(reader.ask(key, for: PixelRect(x: 0, y: 0, width: 40, height: 40)), .reading, "and is asked for afresh once it stops")
        finishTheRead()
        XCTAssertEqual(landings, 2)
        XCTAssertEqual(reader.held?.picture.covers(PixelRect(x: 0, y: 0, width: 40, height: 40)), true)
    }

    /// **An edit or a step while a read is under way**: the new frame's part is what lands, and only it.
    func testANewFrameSupersedesTheReadUnderWay() {
        let old = key(13), new = key(14)
        bake(old)
        bake(new)
        _ = reader.ask(old, for: window)
        executor.drainMain()
        XCTAssertEqual(reader.ask(new, for: window), .reading)
        finishTheRead()
        XCTAssertEqual(landings, 1)
        XCTAssertEqual(reader.held?.key, new)
    }

    /// **A read the store declines is said once** — the picture on screen stays — and is tried again only when the view
    /// or the frame has changed, not by every pass. (A window off the frame stands in for refused memory: the store
    /// answers both alike, and an answer is refused memory only when the machine has none.)
    func testADeclinedReadIsNotAskedForAgainUntilTheViewMoves() {
        let key = key(15), off = PixelRect(x: width + 10, y: 0, width: 20, height: 20)
        bake(key)
        XCTAssertEqual(reader.ask(key, for: off), .reading)
        finishTheRead()
        XCTAssertEqual(landings, 1, "the pass is told, so it stops waiting")
        XCTAssertNil(reader.held)
        let reads = store.fileReadCount
        XCTAssertEqual(reader.ask(key, for: off), .nothing)
        finishTheRead()
        XCTAssertEqual(store.fileReadCount, reads)
        reader.stop()
        XCTAssertEqual(reader.ask(key, for: off), .reading)
        finishTheRead()
        XCTAssertTrue(unreadable.isEmpty, "the file is good")
    }

    /// **A damaged file is handed on to be baked again**, and one that is not there is not read.
    func testADamagedFileIsReportedAndAMissingOneIsNotRead() throws {
        let key = key(16)
        bake(key)
        try damage(column: 1, row: 1, of: key)
        _ = reader.ask(key, for: window)
        finishTheRead()
        XCTAssertEqual(unreadable, [key])
        XCTAssertNil(reader.held)
        XCTAssertEqual(landings, 1)
        XCTAssertEqual(reader.ask(key, for: window), .nothing, "its file is gone")
        XCTAssertTrue(executor.workers.isEmpty)
    }

    /// **Back at fit, or playing, the part's memory goes** — and a read under way for it lands nothing.
    func testLettingGoFreesThePartAndDropsTheReadUnderWay() {
        let key = key(17)
        bake(key)
        let before = MemoryBudget.shared.inFlightBytes
        autoreleasepool {
            _ = reader.ask(key, for: window)
            finishTheRead()
        }
        XCTAssertGreaterThan(MemoryBudget.shared.inFlightBytes, before, "PREMISE: a part is held")
        _ = reader.ask(key, for: PixelRect(x: 0, y: 0, width: 40, height: 40))
        executor.drainMain()
        autoreleasepool {
            reader.letGo()
            finishTheRead()
        }
        XCTAssertNil(reader.held)
        XCTAssertEqual(landings, 1)
        XCTAssertEqual(MemoryBudget.shared.inFlightBytes, before)
    }
}
