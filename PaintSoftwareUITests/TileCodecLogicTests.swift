import XCTest

/// **One tile, as bytes** (VIEWPORT_RENDER.md §2.1, V1): round trips at every size a tile can have, a decoder
/// that answers nil to anything it did not write, and — the point of writing the codec this way — that its
/// per-tile rule is byte-identical to the one `BakeFile` writes today, so that file can absorb it.
final class TileCodecLogicTests: XCTestCase {

    private func flag(_ data: Data) -> UInt16 { data.readLE(at: 6) }

    func testNoiseIsStoredRawAndRoundTrips() {
        let tile = TileFixtures.noise(width: 64, height: 48, seed: 4)
        let data = TileCodec.encode(tile)
        XCTAssertEqual(flag(data), 1, "LZ4 does not shrink noise, so it is stored as its own pixels")
        XCTAssertEqual(data.count, TileCodec.headerBytes + tile.byteCount)
        XCTAssertEqual(TileCodec.decode(data), tile)
    }

    func testAFlatPictureIsCompressedAndRoundTrips() {
        let tile = TileFixtures.stripe(width: 256, height: 256)
        let data = TileCodec.encode(tile)
        XCTAssertEqual(flag(data), 0)
        XCTAssertLessThan(data.count, tile.byteCount / 20, "a stripe on a flat field is a few hundred bytes")
        XCTAssertEqual(TileCodec.decode(data), tile)
    }

    func testEveryEdgeSizeRoundTrips() {
        for (width, height) in [(1, 1), (256, 1), (1, 256), (3, 255), (256, 256), (17, 129)] {
            for tile in [TileFixtures.noise(width: width, height: height, seed: 9), TileFixtures.stripe(width: width, height: height)] {
                XCTAssertEqual(TileCodec.decode(TileCodec.encode(tile)), tile, "\(width)×\(height)")
            }
        }
    }

    /// `BakeFile` writes each tile as LZ4 or, where that is not smaller, raw. Its bytes for one tile are
    /// `TileCodec.pack`'s, whichever way the tile goes.
    func testPackIsByteIdenticalToTheBakeFilesTile() throws {
        for tile in [TileFixtures.stripe(width: 32, height: 32), TileFixtures.noise(width: 32, height: 32, seed: 2)] {
            let file = try XCTUnwrap(BakeFile.encode(bgra: tile.bytes, width: 32, height: 32, digest: Data(count: 32)))
            let header = try XCTUnwrap(BakeFile.Header.parse(file))
            let directory = try XCTUnwrap(BakeFile.Directory(header: header,
                                                             data: file.subdata(in: FrameBakeStore.headerBytes..<header.prefixBytes)))
            let stored = file.subdata(in: header.prefixBytes..<header.prefixBytes + directory.length(of: 0, in: .full))
            var packed = [UInt8](repeating: 0, count: tile.byteCount)
            let length = tile.bytes.withUnsafeBytes { pixels in packed.withUnsafeMutableBytes { TileCodec.pack(pixels, into: $0) } }
            XCTAssertEqual(length == nil, directory.isRaw(0, in: .full), "raw exactly when BakeFile stores it raw")
            XCTAssertEqual(Data(length.map { Array(packed[0..<$0]) } ?? tile.bytes), stored)
        }
    }

    func testUnpackNeedsExactlyTheTilesBytes() {
        let tile = TileFixtures.stripe(width: 16, height: 16)
        var packed = [UInt8](repeating: 0, count: tile.byteCount)
        let length = tile.bytes.withUnsafeBytes { pixels in packed.withUnsafeMutableBytes { TileCodec.pack(pixels, into: $0) } }!
        var out = [UInt8](repeating: 0, count: tile.byteCount)
        let ok = packed[0..<length].withUnsafeBytes { stored in out.withUnsafeMutableBytes { TileCodec.unpack(stored, raw: false, into: $0) } }
        XCTAssertTrue(ok)
        XCTAssertEqual(out, tile.bytes)
        var big = [UInt8](repeating: 0, count: tile.byteCount + 4)
        let wrongSize = packed[0..<length].withUnsafeBytes { stored in big.withUnsafeMutableBytes { TileCodec.unpack(stored, raw: false, into: $0) } }
        XCTAssertFalse(wrongSize, "LZ4 that makes fewer bytes than the tile is refused")
        let rawWrongSize = tile.bytes.withUnsafeBytes { stored in big.withUnsafeMutableBytes { TileCodec.unpack(stored, raw: true, into: $0) } }
        XCTAssertFalse(rawWrongSize, "a raw tile must be exactly its pixels")
    }

    func testDecodeRefusesWhatItDidNotWrite() {
        let good = TileCodec.encode(TileFixtures.stripe(width: 16, height: 16))
        XCTAssertNotNil(TileCodec.decode(good))
        func mutated(_ change: (inout Data) -> Void) -> Data { var copy = good; change(&copy); return copy }
        XCTAssertNil(TileCodec.decode(mutated { $0[0] = 0x58 }), "another magic")
        XCTAssertNil(TileCodec.decode(mutated { $0[4] = 2 }), "another version")
        XCTAssertNil(TileCodec.decode(mutated { $0[6] = 2 }), "a flag this build does not know")
        XCTAssertNil(TileCodec.decode(mutated { $0[8] = 0; $0[9] = 0 }), "zero width")
        XCTAssertNil(TileCodec.decode(mutated { $0[8] = 0; $0[9] = 1 }), "width 256 where the payload is for 16")
        XCTAssertNil(TileCodec.decode(mutated { $0[9] = 2 }), "wider than a tile")
        XCTAssertNil(TileCodec.decode(mutated { $0.append(0) }), "a longer file than its length says")
        XCTAssertNil(TileCodec.decode(Data()))
        var garbage = Data(good.prefix(12))
        garbage.appendLE(UInt32(5))
        garbage.append(contentsOf: [0xFF, 0xEE, 0xDD, 0xCC, 0xBB])
        XCTAssertNil(TileCodec.decode(garbage), "LZ4 that does not decode to the tile's size")
    }

    func testNoTruncationEverTraps() {
        for tile in [TileFixtures.stripe(width: 8, height: 8), TileFixtures.noise(width: 8, height: 8, seed: 5)] {
            let data = TileCodec.encode(tile)
            for length in 0..<data.count {
                XCTAssertNil(TileCodec.decode(data.prefix(length)), "a file cut to \(length) of \(data.count) bytes")
            }
        }
    }
}
