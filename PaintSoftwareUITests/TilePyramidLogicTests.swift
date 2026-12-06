import XCTest

/// **The pyramid is arithmetic plus one filter** (VIEWPORT_RENDER.md §2.1): sizes round up, levels stop at the
/// screen, a coarse tile is its four children box-filtered, and — the test that matters — a tile pyramid
/// is byte-for-byte the whole-picture `canvas_filter_halve`, seams and odd edges included.
final class TilePyramidLogicTests: XCTestCase {

    private func pyramid(_ width: Int, _ height: Int, screen: (Int, Int) = (2160, 1620)) -> TilePyramid {
        TilePyramid(width: width, height: height, screenWidth: screen.0, screenHeight: screen.1)
    }

    // MARK: - Sizes

    func testLevelsStopAtTheFirstLevelNoLargerThanTheScreen() {
        let five = pyramid(5000, 5000)
        XCTAssertEqual(five.levelCount, 3, "5000² → 2500² → 1250²: the first level inside 2160×1620 is level 2")
        XCTAssertEqual(five.size(of: 2).width, 1250)
        let sixteen = pyramid(16383, 16383)
        XCTAssertEqual(sixteen.levelCount, 5, "16383 → 8192 → 4096 → 2048 → 1024: 2048 still exceeds the 1620 height")
        XCTAssertEqual(sixteen.size(of: 4).width, 1024)
        XCTAssertEqual(pyramid(2160, 1620).levelCount, 1, "a picture exactly the screen's size is level 0 alone")
        XCTAssertEqual(pyramid(2161, 1620).levelCount, 2)
        XCTAssertEqual(pyramid(300, 200).levelCount, 1, "a picture smaller than the screen needs no levels")
    }

    func testSizesRoundUpSoAnOddEdgeKeepsItsLastPixel() {
        let odd = pyramid(1001, 513, screen: (1, 1))
        XCTAssertEqual(odd.levelCount, 11, "halving 1001×513 reaches 1×1 at level 10")
        XCTAssertEqual(odd.size(of: 1).width, 501)
        XCTAssertEqual(odd.size(of: 1).height, 257)
        XCTAssertEqual(odd.size(of: 2).width, 251)
        XCTAssertEqual(odd.size(of: 2).height, 129)
        XCTAssertEqual(odd.size(of: 10).width, 1)
        XCTAssertEqual(odd.size(of: 10).height, 1)
    }

    func testLevelsMatchRepeatedHalvingForEveryWidth() {
        for width in [1, 2, 3, 255, 256, 257, 511, 512, 513, 1000, 4097] {
            let pyramid = pyramid(width, 7, screen: (1, 1))
            var expected = width
            for level in 0..<pyramid.levelCount {
                XCTAssertEqual(pyramid.size(of: level).width, expected, "width \(width) at level \(level)")
                expected = (expected + 1) / 2
            }
        }
    }

    // MARK: - The grid

    func testTheGridAndItsEdgeTiles() {
        let pyramid = pyramid(700, 515, screen: (100, 100))
        XCTAssertEqual(pyramid.columns(of: 0), 3)
        XCTAssertEqual(pyramid.rows(of: 0), 3)
        XCTAssertEqual(pyramid.tileCount(of: 0), 9)
        XCTAssertEqual(pyramid.tileRect(TileCoordinate(column: 0, row: 0), of: 0), TileRect(x: 0, y: 0, width: 256, height: 256))
        XCTAssertEqual(pyramid.tileRect(TileCoordinate(column: 2, row: 2), of: 0), TileRect(x: 512, y: 512, width: 188, height: 3),
                       "an edge tile holds only the pixels the picture has")
        XCTAssertEqual(pyramid.tileCount(of: 1), 4, "350×258 is two columns and two rows")
    }

    func testTilesTouchingARectAreClippedToTheLevel() {
        let pyramid = pyramid(700, 515)
        XCTAssertEqual(pyramid.tiles(touching: TileRect(x: 250, y: 250, width: 10, height: 10), of: 0).count, 4,
                       "a rect over a corner of four tiles touches four")
        XCTAssertEqual(pyramid.tiles(touching: TileRect(x: 256, y: 0, width: 256, height: 256), of: 0),
                       [TileCoordinate(column: 1, row: 0)], "a rect exactly one tile touches only it")
        XCTAssertEqual(pyramid.tiles(touching: TileRect(x: -100, y: -100, width: 150, height: 150), of: 0),
                       [TileCoordinate(column: 0, row: 0)], "clipped at the top-left")
        XCTAssertEqual(pyramid.tiles(touching: TileRect(x: 690, y: 510, width: 500, height: 500), of: 0),
                       [TileCoordinate(column: 2, row: 1), TileCoordinate(column: 2, row: 2)],
                       "clipped at the bottom-right")
        XCTAssertTrue(pyramid.tiles(touching: TileRect(x: 700, y: 0, width: 10, height: 10), of: 0).isEmpty, "outside the level")
        XCTAssertEqual(pyramid.tiles(touching: TileRect(x: 0, y: 0, width: 700, height: 515), of: 0).count, 9)
    }

    func testChildrenAreTheFourTilesBelowClippedToTheGrid() {
        let pyramid = pyramid(1300, 700, screen: (300, 300))   // level 0: 6×3 tiles; level 1: 650×350 → 3×2
        XCTAssertEqual(pyramid.children(of: TileCoordinate(column: 0, row: 0), at: 1).count, 4)
        XCTAssertEqual(pyramid.children(of: TileCoordinate(column: 1, row: 1), at: 1),
                       [TileCoordinate(column: 2, row: 2), TileCoordinate(column: 3, row: 2)],
                       "the last row below has only one row of tiles under it")
        XCTAssertEqual(pyramid.children(of: TileCoordinate(column: 2, row: 0), at: 1),
                       [TileCoordinate(column: 4, row: 0), TileCoordinate(column: 5, row: 0),
                        TileCoordinate(column: 4, row: 1), TileCoordinate(column: 5, row: 1)])
    }

    // MARK: - The filter

    private func pixel(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> [UInt8] { [a, b, c, d] }

    func testBoxFilterIsTheRoundedMeanOfTheTwoByTwoBlock() {
        let pyramid = pyramid(2, 2, screen: (1, 1))
        let bytes = pixel(10, 20, 30, 40) + pixel(11, 21, 31, 41) + pixel(12, 22, 32, 42) + pixel(15, 25, 35, 46)
        let tile = Tile(width: 2, height: 2, bytes: bytes)!
        let reduced = pyramid.reduce(TileCoordinate(column: 0, row: 0), at: 1) { _ in tile }
        XCTAssertEqual(reduced?.bytes, [12, 22, 32, 42], "(sum + 2) >> 2 per channel: 48→12, 88→22, 128→32, 169→42")
    }

    func testAnOddEdgeIsAveragedWithTransparency() {
        let pyramid = pyramid(3, 1, screen: (1, 1))
        let tile = Tile(width: 3, height: 1, bytes: pixel(100, 100, 100, 100) + pixel(100, 100, 100, 100) + pixel(100, 100, 100, 100))!
        let reduced = pyramid.reduce(TileCoordinate(column: 0, row: 0), at: 1) { _ in tile }
        XCTAssertEqual(reduced?.width, 2)
        XCTAssertEqual(reduced?.bytes, pixel(50, 50, 50, 50) + pixel(25, 25, 25, 25),
                       "two pixels over a missing row: (200+2)>>2; the odd column alone: (100+2)>>2")
    }

    private func picture(_ width: Int, _ height: Int, seed: UInt64) -> [UInt8] {
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        return (0..<width * height * 4).map { _ in
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return UInt8(truncatingIfNeeded: state >> 24)
        }
    }

    private func tiles(of bytes: [UInt8], width: Int, height: Int, in pyramid: TilePyramid, level: Int) -> [TileCoordinate: Tile] {
        var tiles: [TileCoordinate: Tile] = [:]
        for row in 0..<pyramid.rows(of: level) {
            for column in 0..<pyramid.columns(of: level) {
                let coordinate = TileCoordinate(column: column, row: row)
                let rect = pyramid.tileRect(coordinate, of: level)
                var cut = [UInt8]()
                for y in rect.y..<rect.y + rect.height {
                    cut += bytes[(y * width + rect.x) * 4..<(y * width + rect.x + rect.width) * 4]
                }
                tiles[coordinate] = Tile(width: rect.width, height: rect.height, bytes: cut)
            }
        }
        return tiles
    }

    private func assembled(_ tiles: [TileCoordinate: Tile], in pyramid: TilePyramid, level: Int) -> [UInt8] {
        let whole = pyramid.size(of: level)
        var bytes = [UInt8](repeating: 0, count: whole.width * whole.height * 4)
        for (coordinate, tile) in tiles {
            let rect = pyramid.tileRect(coordinate, of: level)
            for row in 0..<tile.height {
                let from = row * tile.width * 4
                bytes.replaceSubrange(((rect.y + row) * whole.width + rect.x) * 4..<((rect.y + row) * whole.width + rect.x + tile.width) * 4,
                                      with: tile.bytes[from..<from + tile.width * 4])
            }
        }
        return bytes
    }

    private func halved(_ bytes: [UInt8], width: Int, height: Int) -> [UInt8] {
        let (w, h) = ((width + 1) / 2, (height + 1) / 2)
        var out = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeBufferPointer { from in
            out.withUnsafeMutableBufferPointer { into in
                canvas_filter_halve(from.baseAddress!, width * 4, Int32(width), Int32(height), into.baseAddress!, w * 4)
            }
        }
        return out
    }

    /// The tile pyramid is the whole-picture filter, byte for byte, over a size with odd edges at every level
    /// (523×517 → 262×259 → 131×130), so a seam between tiles is drawn as a pixel pair inside one picture.
    func testATilePyramidEqualsTheWholePictureFilterByteForByte() {
        let (width, height) = (523, 517)
        let pyramid = pyramid(width, height, screen: (100, 100))
        XCTAssertGreaterThanOrEqual(pyramid.levelCount, 3)
        let whole0 = picture(width, height, seed: 7)
        var below = tiles(of: whole0, width: width, height: height, in: pyramid, level: 0)
        var wholeBelow = whole0
        var (w, h) = (width, height)
        for level in 1..<3 {
            var made: [TileCoordinate: Tile] = [:]
            for row in 0..<pyramid.rows(of: level) {
                for column in 0..<pyramid.columns(of: level) {
                    let coordinate = TileCoordinate(column: column, row: row)
                    made[coordinate] = pyramid.reduce(coordinate, at: level) { below[$0] }
                    XCTAssertNotNil(made[coordinate], "level \(level) tile \(coordinate)")
                }
            }
            let expected = halved(wholeBelow, width: w, height: h)
            (w, h) = ((w + 1) / 2, (h + 1) / 2)
            XCTAssertEqual(assembled(made, in: pyramid, level: level), expected, "level \(level) differs from the whole-picture filter")
            below = made
            wholeBelow = expected
        }
    }

    func testAMissingChildIsTransparent() {
        let pyramid = pyramid(600, 300, screen: (100, 100))   // level 0: 3×2 tiles (the last column 88 wide, row 44 high)
        let right = Tile(width: 88, height: 256, bytes: picture(88, 256, seed: 3))!
        let target = TileCoordinate(column: 1, row: 0)        // level 1's second tile: children (2,0) and (2,1)
        let withNil = pyramid.reduce(target, at: 1) { $0 == TileCoordinate(column: 2, row: 0) ? right : nil }
        let withZero = pyramid.reduce(target, at: 1) {
            $0 == TileCoordinate(column: 2, row: 0) ? right : Tile(solid: 0, width: 88, height: 44)
        }
        XCTAssertNotNil(withNil)
        XCTAssertEqual(withNil, withZero, "an absent child and an all-zero child filter alike")
        XCTAssertNotEqual(withNil, pyramid.reduce(target, at: 1) { _ in nil }, "and the present child is read")
    }

    func testAChildOfTheWrongSizeIsRefused() {
        let pyramid = pyramid(600, 300, screen: (100, 100))
        let wrong = Tile(solid: 5, width: 100, height: 100)
        XCTAssertNil(pyramid.reduce(TileCoordinate(column: 0, row: 0), at: 1) { _ in wrong })
    }
}
