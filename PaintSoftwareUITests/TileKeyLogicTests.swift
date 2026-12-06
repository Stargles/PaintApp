import XCTest

/// **A tile's name must say where it is and what it shows** (VIEWPORT_RENDER.md §2.1, and the §3.8 trap: a
/// memo keyed on a tile's size serves one tile's pixels for another). These pin the canonical bytes —
/// a missing field is the wrong picture served with no error — and the equality the store keys on.
final class TileKeyLogicTests: XCTestCase {

    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    func testCanonicalBytesAreStable() {
        let key = TileKey(content: TileFixtures.content(1, 2, 3), level: 2, column: 3, row: 4)
        XCTAssertEqual(hex(key.canonicalBytes),
                       "01" + "0300000000000000" + "010203" + "0200000000000000" + "0300000000000000" + "0400000000000000",
                       "format tag, length-prefixed content, then level, column and row as 64-bit little-endian")
    }

    func testEveryFieldChangesTheBytes() {
        let base = TileFixtures.key(5, level: 1, column: 2, row: 3)
        let variants = [TileFixtures.key(6, level: 1, column: 2, row: 3), TileFixtures.key(5, level: 2, column: 2, row: 3),
                        TileFixtures.key(5, level: 1, column: 3, row: 3), TileFixtures.key(5, level: 1, column: 2, row: 4)]
        for variant in variants {
            XCTAssertNotEqual(variant.canonicalBytes, base.canonicalBytes, "\(variant) must not share \(base)'s bytes")
        }
    }

    /// Length prefixes and fixed widths mean no two keys concatenate to one byte string: every key of a small
    /// domain (content of 0–2 bytes over two values, two levels, columns and rows) encodes differently.
    func testNoTwoKeysEncodeToTheSameBytes() {
        var contents: [[UInt8]] = [[]]
        for length in 1...2 { for bits in 0..<(1 << length) { contents.append((0..<length).map { UInt8((bits >> $0) & 1) }) } }
        var seen = Set<Data>()
        var count = 0
        for content in contents { for level in 0...1 { for column in 0...1 { for row in 0...1 {
            let key = TileKey(content: TileContentID(canonicalBytes: Data(content)), level: level, column: column, row: row)
            seen.insert(key.canonicalBytes)
            count += 1
        } } } }
        XCTAssertEqual(seen.count, count)
    }

    /// The store keys on `TileKey` itself: equal exactly when content, level, column and row are. Two tiles
    /// of one size at different places, and two contents that differ only in their last byte, are two keys.
    func testKeysAreEqualOnlyWhenEveryFieldIs() {
        let a = TileFixtures.key(9, level: 0, column: 1, row: 1)
        XCTAssertEqual(a, TileFixtures.key(9, level: 0, column: 1, row: 1))
        XCTAssertNotEqual(a, TileFixtures.key(9, level: 0, column: 2, row: 1))
        XCTAssertNotEqual(a, TileFixtures.key(9, level: 0, column: 1, row: 2))
        XCTAssertNotEqual(a, TileFixtures.key(9, level: 1, column: 1, row: 1))
        let long = TileKey(content: TileFixtures.content(1, 2, 3, 4), level: 0, column: 0, row: 0)
        let longer = TileKey(content: TileFixtures.content(1, 2, 3, 5), level: 0, column: 0, row: 0)
        XCTAssertNotEqual(long, longer, "contents differing in the last byte only are different tiles")
        XCTAssertEqual(Set([a, a, long, longer]).count, 3)
        var dictionary: [TileKey: Int] = [long: 1]
        dictionary[longer] = 2
        XCTAssertEqual(dictionary[long], 1, "a hash collision must never merge two contents")
    }

    func testContentFromTheEncoderIsItsBytes() {
        var encoder = BakeKeyEncoder()
        encoder.string("cel")
        encoder.int(7)
        let id = TileContentID(encoding: { $0.string("cel"); $0.int(7) })
        XCTAssertEqual(id.bytes, encoder.bytes)
        XCTAssertNotEqual(id, TileContentID(encoding: { $0.string("cel"); $0.int(8) }))
    }
}
