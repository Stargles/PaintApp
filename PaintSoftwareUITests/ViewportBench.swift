import XCTest
import UIKit

/// VIEWPORT_RENDER V0. Run in Release with TEST_RUNNER_PAINTAPP_VIEWPORT=1.
/// No thresholds. Keep the comparison sheet and the VIEWPORT lines together.
final class ViewportBench: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PAINTAPP_VIEWPORT"] == "1")
    }

    private typealias Pixels = CanvasFilter.Pixels

    private func pixels(_ image: CGImage) throws -> Pixels {
        try XCTUnwrap(CanvasFilter.pixels(of: image, x: 0, y: 0, width: image.width, height: image.height))
    }

    private func cut(_ image: Pixels, _ rect: TileRect) throws -> Tile {
        var bytes = [UInt8](repeating: 0, count: rect.width * rect.height * 4)
        bytes.withUnsafeMutableBytes { out in
            for y in 0..<rect.height {
                memcpy(out.baseAddress! + y * rect.width * 4, image.data + ((y + rect.y) * image.width + rect.x) * 4,
                       rect.width * 4)
            }
        }
        return try XCTUnwrap(Tile(width: rect.width, height: rect.height, bytes: bytes))
    }

    private func difference(_ name: String, _ reference: Pixels, _ alternative: Pixels) {
        guard reference.width == alternative.width, reference.height == alternative.height,
              reference.bitmapInfo == alternative.bitmapInfo else { return XCTFail("different layouts: \(name)") }
        var worst = 0, changed = 0, over = 0
        for offset in stride(from: 0, to: reference.height * reference.bytesPerRow, by: 4) {
            var delta = 0
            for i in offset..<(offset + 4) {
                delta = max(delta, abs(Int(reference.data[i]) - Int(alternative.data[i])))
            }
            worst = max(worst, delta)
            if delta > 0 { changed += 1 }
            if delta > 2 { over += 1 }
        }
        print("VIEWPORT \(name) pixels=\(reference.width * reference.height) changed=\(changed) over2=\(over) max=\(worst)")
    }

    private func distribution(_ values: [Double]) -> String {
        let sorted = values.sorted()
        let p95 = Int(ceil(Double(values.count) * 0.95)) - 1
        return String(format: "n=%d p50=%.3f p95=%.3f ms", values.count, 1000 * sorted[(values.count - 1) / 2],
                      1000 * sorted[p95])
    }

    private func strokes(_ side: Int) -> [VectorElement] {
        (0..<80).map { i in
            let y = (i * 79) % side
            let start = CGPoint(x: (i * 53) % (side / 3), y: y)
            let end = CGPoint(x: side - (i * 29) % (side / 3), y: (y + i * 7) % side)
            let width = CGFloat([1, 2, 3, 12, 20][i % 5])
            return .stroke(VectorLeafTilesLogicTests.stroke(start, end, seed: UInt64(i), size: width))
        }
    }

    /// The production walk only repairs missing tiles when at least three quarters are held.
    /// Rotate which quarter is missing so every tile is walked once. Four assemblies are included.
    func testWalk() throws {
        let side = 4 * Tile.side, size = CGSize(width: side, height: side)
        let elements = strokes(side)
        let leaves = VectorLeafTiles.shared
        defer { leaves.removeAll() }
        var wholeTimes: [Double] = [], tileTimes: [Double] = []
        for round in 0..<4 {
            try autoreleasepool {
                func draw(_ canvas: VectorCanvas) throws -> (Pixels, Int, Double) {
                    let frozen = canvas.freeze(quality: .full)
                    var dabs: Int?
                    let start = CACurrentMediaTime()
                    let image = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { context in
                        dabs = frozen.draw(into: context.cgContext, frameRect: CGRect(origin: .zero, size: size), quality: .full)
                    }
                    let elapsed = CACurrentMediaTime() - start
                    return (try pixels(XCTUnwrap(image.cgImage)), try XCTUnwrap(dabs), elapsed)
                }
                leaves.removeAll()
                let (reference, dabs, elapsed) = try draw(VectorCanvas(size: size, elements: elements))
                wholeTimes.append(elapsed)
                var walked = 0, total = 0.0
                for quarter in 0..<4 {
                    leaves.removeAll()
                    let canvas = VectorCanvas(size: size, elements: elements)
                    let revision = VectorLeafTiles.Revision(canvas: canvas.residencyID, quality: .full, suppressed: [],
                                                           width: side, height: side)
                    for row in 0..<4 {
                        for col in 0..<4 where (col + row) % 4 != quarter {
                            let rect = TileRect(x: col * Tile.side, y: row * Tile.side, width: Tile.side, height: Tile.side)
                            leaves.write(try cut(reference, rect), revision, stamp: canvas.version, column: col, row: row)
                        }
                    }
                    let (repair, stamps, duration) = try draw(canvas)
                    XCTAssertEqual(leaves.tileWalks, 4)
                    if round == 0 { difference("repair-\(quarter)", reference, repair) }
                    total += duration
                    walked += stamps
                }
                tileTimes.append(total)
                print("VIEWPORT dabs whole=\(dabs) tiled=\(walked)")
            }
        }
        print("VIEWPORT whole \(distribution(wholeTimes)) fourRepairs \(distribution(tileTimes))")
    }

    /// One point per 8×8 block is one possible progressive first pass. For the other, run the
    /// vector or effect renderer directly at 1/8. Compare with three successive production halves.
    func testFirstPasses() throws {
        let side = 2048, size = CGSize(width: side, height: side)
        let elements = strokes(side)
        func ink(_ scale: CGFloat) throws -> CGImage {
            let canvas = VectorCanvas(size: size, elements: elements)
            return try XCTUnwrap(canvas.render(quality: .full, resolution: scale)?.cgImage)
        }
        func exact(_ image: Pixels) -> Pixels { (0..<3).reduce(image) { level, _ in CanvasFilter.halved(level) } }
        let base = try PerfBaselineTests.celArtFrame(size: size)
        let small = try XCTUnwrap(exact(pixels(base)).image())
        let rows: [(String, Effect?)] = [("Ink", nil), ("Noise", .noise(.init(amount: 0.08))),
                                        ("Halftone", .posterize(.init(screen: .halftone, screenStrength: 1)))]
        var pictures = [[UIImage]]()
        for (name, effect) in rows {
            try autoreleasepool {
                let full: Pixels, direct: Pixels
                if let effect {
                    full = try pixels(XCTUnwrap(EffectReference.apply(effect, to: base)))
                    let scaled = effect.drawingPixelLengths(at: 0.125)
                    direct = try pixels(XCTUnwrap(EffectReference.apply(scaled, to: small)))
                } else {
                    full = try pixels(ink(1))
                    direct = try pixels(ink(0.125))
                }
                let box = exact(full)
                let point = Pixels(width: box.width, height: box.height, colorSpace: full.colorSpace, bitmapInfo: full.bitmapInfo)
                for y in 0..<box.height {
                    for x in 0..<box.width {
                        memcpy(point.data + (y * box.width + x) * 4,
                               full.data + ((y * 8 + 4) * full.width + x * 8 + 4) * 4, 4)
                    }
                }
                difference("\(name)-point", box, point)
                difference("\(name)-direct", box, direct)
                pictures.append(try [box, point, direct].map { UIImage(cgImage: try XCTUnwrap($0.image())) })
            }
        }
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: 1080, height: 810), format: PixelOps.transparentFormat()).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1080, height: 810))
            let font: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 17, weight: .medium),
                                                       .foregroundColor: UIColor.black]
            for (column, label) in ["Exact average", "One sample", "Drawn small"].enumerated() {
                let x = 165 + column * 300
                (label as NSString).draw(at: CGPoint(x: x, y: 8), withAttributes: font)
                for row in rows.indices {
                    let y = 37 + row * 257
                    if column == 0 { (rows[row].0 as NSString).draw(at: CGPoint(x: 24, y: y + 110), withAttributes: font) }
                    pictures[row][column].draw(at: CGPoint(x: x, y: y))
                }
            }
        }
        let attachment = XCTAttachment(data: try XCTUnwrap(sheet.pngData()), uniformTypeIdentifier: "public.png")
        attachment.name = "Viewport first passes"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Answer a real window from whole tiles. The window crops the overfetch in the one
    /// production resample. The test-only source keeps the tiles already decoded in memory.
    private struct WindowTiles: PictureSource {
        let width: Int
        let height: Int
        let tiles: [TileCoordinate: Tile]
        let layout: Pixels

        func read<T>(_ rect: PixelRect, level: Int, _ body: (PictureRegion) -> T) -> T? {
            let grid = TilePyramid(width: width, height: height, screenWidth: 1, screenHeight: 1)
            let coords = grid.tiles(touching: TileRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height), of: level)
            guard let first = coords.first, let last = coords.last else { return nil }
            let a = grid.tileRect(first, of: level), b = grid.tileRect(last, of: level)
            let area = PixelRect(x: a.x, y: a.y, width: b.x + b.width - a.x, height: b.y + b.height - a.y)
            let buffer = Pixels(width: area.width, height: area.height, colorSpace: layout.colorSpace, bitmapInfo: layout.bitmapInfo)
            for coord in coords {
                let r = grid.tileRect(coord, of: level)
                guard let tile = tiles[coord] else { return nil }
                TileContent.pixels(tile).copy(into: buffer.data, bytesPerRow: buffer.bytesPerRow,
                                              at: PixelRect(x: r.x - a.x, y: r.y - a.y, width: r.width, height: r.height))
            }
            guard let image = buffer.image() else { return nil }
            return body(PictureRegion(image: image, level: level, rect: area))
        }
    }

    /// 1080×810 pt at 2×. Fractional scale and pan put sample footprints across seams.
    private func window(_ picture: CGImage, tiles: [TileCoordinate: Tile], layout: Pixels) throws {
        let size = CGSize(width: picture.width, height: picture.height)
        let tiled = WindowTiles(width: picture.width, height: picture.height, tiles: tiles, layout: layout)
        let whole = ImagePictureSource(picture)
        let transform = CGAffineTransform(translationX: 23.25, y: 38.75).scaledBy(x: 2.052, y: 2.052)
        let window = try XCTUnwrap(BakedFrameWindow(hostSize: CGSize(width: 1080, height: 810), screenScale: 2,
                                                   hostToCanvas: transform))
        var times = [[Double](), [Double]()]
        for round in 0..<8 {
            autoreleasepool {
                var frames = [[UInt8](), [UInt8]()]
                for i in [round % 2, 1 - round % 2] {
                    let source: PictureSource
                    if i == 0 { source = whole } else { source = tiled }
                    let start = CACurrentMediaTime()
                    frames[i] = PictureSourceLogicTests.surface(window, source, canvas: size)
                    times[i].append(CACurrentMediaTime() - start)
                }
                XCTAssertTrue(frames[0] == frames[1] && frames[0].contains { $0 != 0 })
            }
        }
        print("VIEWPORT window whole \(distribution(times[0])) assembled \(distribution(times[1]))")
    }

    private func directory() -> DirectoryTileFiles {
        DirectoryTileFiles(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    func testScreen() throws {
        let size = CGSize(width: 2304, height: 1792)
        let grid = TilePyramid(width: Int(size.width), height: Int(size.height), screenWidth: 2160, screenHeight: 1620)
        for name in ["cel", "paint"] {
            try autoreleasepool {
                let image = name == "cel"
                    ? try PerfBaselineTests.celArtFrame(size: size) : PerfBaselineTests.paintedFrame(size: size)
                let frame = try pixels(image)
                let files = directory()
                defer { files.removeAll() }
                let budget = MemoryBudget(totalBytes: 0)
                let store = TileStore(budget: budget, files: files, diskLimit: { .max })
                var tiles = [TileCoordinate: Tile](), keys = [TileKey]()
                for c in grid.tiles(touching: TileRect(x: 0, y: 0, width: grid.width, height: grid.height), of: 0) {
                    let tile = try cut(frame, grid.tileRect(c, of: 0))
                    let key = TileKey(content: TileContentID(canonicalBytes: Data([0])), level: 0, column: c.column, row: c.row)
                    tiles[c] = tile
                    keys.append(key)
                    XCTAssertTrue(store.putOnDisk(tile, for: key, origin: .rebuildable(ms: 1)))
                }
                if name == "paint" { try window(image, tiles: tiles, layout: frame) }
                let varying = tiles.values.filter { if case .pixels = $0.content { return true }; return false }
                var encode = [Double](), decode = [Double](), reads = [Double]()
                for tile in varying {
                    let start = CACurrentMediaTime(), data = TileCodec.encode(tile), mid = CACurrentMediaTime()
                    let decoded = TileCodec.decode(data)
                    encode.append(mid - start)
                    decode.append(CACurrentMediaTime() - mid)
                    XCTAssertTrue(decoded == tile)
                }
                for _ in 0..<25 {
                    autoreleasepool {
                        budget.settle()
                        let before = store.counters.diskReads
                        let start = CACurrentMediaTime()
                        for key in keys {
                            guard store.tile(for: key, nextUse: .soon(rank: 0)) != nil else { return XCTFail("missing tile") }
                        }
                        reads.append(CACurrentMediaTime() - start)
                        XCTAssertEqual(store.counters.diskReads - before, varying.count)
                    }
                }
                print("VIEWPORT \(name) \(varying.count)/\(keys.count) bytes=\(store.diskBytes) encode \(distribution(encode)) decode \(distribution(decode)) read \(distribution(reads))")
            }
        }
    }

    /// Four 2048² drawings at different positions on a transparent 16383² layer. Stream
    /// a subtree at a time. Empty branches have no file and can skip the reduction too.
    func testBoard() throws {
        let grid = TilePyramid(width: 16383, height: 16383, screenWidth: 2160, screenHeight: 1620)
        let level = try XCTUnwrap(CanvasFilter.level(sourcePixelsPerScreenPixel: CGFloat(grid.height) / 1620))
        let art = try pixels(PerfBaselineTests.celArtFrame(size: CGSize(width: 2048, height: 2048)))
        let files = directory()
        defer { files.removeAll() }
        let budget = MemoryBudget(totalBytes: 0)
        let store = TileStore(budget: budget, files: files, diskLimit: { .max })
        func key(_ c: TileCoordinate, _ level: Int) -> TileKey {
            TileKey(content: TileContentID(canonicalBytes: Data([1])), level: level, column: c.column, row: c.row)
        }
        func coordinates(_ level: Int) -> [TileCoordinate] {
            grid.tiles(touching: TileRect(x: 0, y: 0, width: grid.width, height: grid.height), of: level)
        }
        let blank = Tile(solid: 0, width: Tile.side, height: Tile.side)
        func empty(_ rect: TileRect) -> Tile {
            if rect.width == Tile.side && rect.height == Tile.side { return blank }
            return Tile(solid: 0, width: rect.width, height: rect.height)
        }
        func load(_ c: TileCoordinate, _ l: Int) throws -> Tile? {
            switch try XCTUnwrap(store.tile(for: key(c, l), nextUse: .soon(rank: 0))) {
            case .empty: return nil
            case .solid(let pixel):
                let rect = grid.tileRect(c, of: l)
                return Tile(solid: pixel, width: rect.width, height: rect.height)
            case .pixels(let tile): return tile
            }
        }
        func fromFiner(_ c: TileCoordinate, _ l: Int, recursive: Bool) throws -> Tile? {
            var tiles = [TileCoordinate: Tile]()
            for child in grid.children(of: c, at: l) {
                tiles[child] = recursive && l > 1
                    ? try fromFiner(child, l - 1, recursive: true) : try load(child, l - 1)
            }
            if tiles.isEmpty { return nil }
            return try XCTUnwrap(grid.reduce(c, at: l) { tiles[$0] })
        }
        for l in 0..<grid.levelCount {
            let before = store.diskBytes, writes = store.counters.diskWrites
            var emptyCount = 0
            for c in coordinates(l) {
                try autoreleasepool {
                    let tile: Tile?
                    if l == 0 {
                        let x = c.column % 32 - 9, y = c.row % 32 - 11
                        tile = (0..<8).contains(x) && (0..<8).contains(y)
                            ? try cut(art, TileRect(x: x * Tile.side, y: y * Tile.side, width: Tile.side, height: Tile.side)) : nil
                    } else {
                        tile = try fromFiner(c, l, recursive: false)
                    }
                    if tile == nil { emptyCount += 1 }
                    let content = tile ?? empty(grid.tileRect(c, of: l))
                    XCTAssertTrue(store.putOnDisk(content, for: key(c, l), origin: .rebuildable(ms: 1)))
                }
            }
            print("VIEWPORT board L\(l) tiles=\(grid.tileCount(of: l)) blank=\(emptyCount) files=\(store.counters.diskWrites - writes) bytes=\(store.diskBytes - before)")
        }
        let size = CGSize(width: grid.width, height: grid.height)
        let fit = size.height / 810
        let transform = CGAffineTransform(translationX: -135 * fit, y: 0).scaledBy(x: fit, y: fit)
        let window = try XCTUnwrap(BakedFrameWindow(hostSize: CGSize(width: 1080, height: 810), screenScale: 2,
                                                   hostToCanvas: transform))
        var times = [[Double](), [Double]()]
        for round in 0..<6 {
            try autoreleasepool {
                var frames = [[UInt8](), [UInt8]()]
                for i in [round % 2, 1 - round % 2] {
                    budget.settle()
                    let before = store.counters.diskReads
                    let start = CACurrentMediaTime()
                    var tiles = [TileCoordinate: Tile]()
                    for c in coordinates(level) {
                        let tile = i == 0 ? try fromFiner(c, level, recursive: true) : try load(c, level)
                        tiles[c] = tile ?? empty(grid.tileRect(c, of: level))
                    }
                    let source = WindowTiles(width: grid.width, height: grid.height, tiles: tiles, layout: art)
                    frames[i] = PictureSourceLogicTests.surface(window, source, canvas: size)
                    times[i].append(CACurrentMediaTime() - start)
                    print("VIEWPORT board L\(level) route=\(i) reads=\(store.counters.diskReads - before)")
                }
                XCTAssertTrue(frames[0] == frames[1] && frames[0].contains { $0 != 0 })
            }
        }
        print("VIEWPORT board rebuild \(distribution(times[0])) stored \(distribution(times[1]))")
    }
}
