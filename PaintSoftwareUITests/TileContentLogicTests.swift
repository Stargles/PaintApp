import XCTest

/// **Empty and single-colour tiles are told apart cheaply and exactly** (owner, Dec 6: *"most of it is probably
/// going to be just white"*) — one wrong byte must keep the pixels, since a tile wrongly stored as a colour
/// is a picture silently changed.
final class TileContentLogicTests: XCTestCase {

    func testAllZeroIsEmptyAtEverySize() {
        for (width, height) in [(1, 1), (3, 5), (256, 256), (256, 1)] {
            XCTAssertEqual(Tile(solid: 0, width: width, height: height).content, .empty, "\(width)×\(height)")
        }
    }

    func testOneNonZeroColourIsSolidAndKeepsItsByteOrder() {
        let tile = Tile(solid: 0xAABB_CCDD, width: 3, height: 5)
        XCTAssertEqual(tile.content, .solid(0xAABB_CCDD))
        XCTAssertEqual(Array(tile.bytes.prefix(4)), [0xDD, 0xCC, 0xBB, 0xAA], "the pixel's four bytes in memory order, read little-endian")
        XCTAssertEqual(Tile(solid: 0xFFFF_FFFF, width: 256, height: 256).content, .solid(0xFFFF_FFFF), "paper white")
    }

    func testOneByteOffAnywhereKeepsThePixels() {
        for (offset, label) in [(0, "first byte"), (4 * 7 + 2, "a middle channel"), (4 * 14 + 3, "the last byte")] {
            for base: UInt32 in [0, 0xFFFF_FFFF] {
                var bytes = Tile(solid: base, width: 5, height: 3).bytes
                bytes[offset] ^= 0x01
                let tile = Tile(width: 5, height: 3, bytes: bytes)!
                XCTAssertEqual(tile.content, .pixels(tile), "\(label) of an otherwise uniform \(String(base, radix: 16)) tile")
            }
        }
    }

    func testTwoAlternatingColoursAreNotSolid() {
        var bytes = [UInt8]()
        for index in 0..<16 { bytes += index.isMultiple(of: 2) ? [1, 2, 3, 4] : [4, 3, 2, 1] }
        let tile = Tile(width: 4, height: 4, bytes: bytes)!
        XCTAssertEqual(tile.content, .pixels(tile))
        XCTAssertEqual(TileFixtures.noise().content, .pixels(TileFixtures.noise()))
    }

    func testATileHasOnlyTheSizesAndBytesItCanHave() {
        XCTAssertNil(Tile(width: 0, height: 4, bytes: []))
        XCTAssertNil(Tile(width: 257, height: 1, bytes: [UInt8](repeating: 0, count: 257 * 4)))
        XCTAssertNil(Tile(width: 2, height: 2, bytes: [UInt8](repeating: 0, count: 15)), "bytes must be exactly width × height × 4")
        XCTAssertNotNil(Tile(width: 256, height: 256, bytes: [UInt8](repeating: 0, count: 256 * 256 * 4)))
    }
}
