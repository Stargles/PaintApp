import Foundation

/// **The bytes of one stored tile** — LZ4 (`LZ4Block`), or the pixels themselves where LZ4 did not
/// shrink them, which is the rule `BakeFile` already writes by.
///
/// **Written to be absorbed by `BakeFile`.** `pack` and `unpack` are that file's per-tile rule and nothing
/// more — no header, no tile side, no file — so when TODO 190 has merged, `BakeFile`'s `Lane.make` and
/// `decode` call these two and the bake's tiles are byte-identical to today's (VIEWPORT_RENDER.md §4, V1:
/// "one codec, two sides"). Until then `BakeFile` keeps its own copy and this one has no caller but the
/// store. `encode`/`decode` wrap a tile in the 16-byte header a one-file-a-tile store needs.
nonisolated enum TileCodec {

    /// LZ4 of `pixels` into `packed` (at least `pixels.count` bytes), answering the packed length, or nil
    /// when LZ4 does not make it smaller — the tile is then stored raw, as its own pixels.
    static func pack(_ pixels: UnsafeRawBufferPointer, into packed: UnsafeMutableRawBufferPointer) -> Int? {
        let written = LZ4Block.encode(pixels, into: UnsafeMutableRawBufferPointer(rebasing: packed[0..<pixels.count]))
        return written > 0 && written < pixels.count ? written : nil
    }

    /// The inverse: `stored` is a raw tile (`raw`) or LZ4 bytes, and must make exactly `pixels.count` bytes.
    static func unpack(_ stored: UnsafeRawBufferPointer, raw: Bool, into pixels: UnsafeMutableRawBufferPointer) -> Bool {
        if raw {
            guard stored.count == pixels.count, let from = stored.baseAddress, let into = pixels.baseAddress else { return false }
            memcpy(into, from, stored.count)
            return true
        }
        return LZ4Block.decode(stored, into: pixels)
    }

    // MARK: - One file a tile

    static let magic: [UInt8] = Array("PTIL".utf8)
    static let formatVersion: UInt16 = 1
    static let headerBytes = 16
    private static let rawFlag: UInt16 = 1

    /// The tile as a file: magic, version, flags (bit 0: stored raw), width, height, payload length, payload.
    static func encode(_ tile: Tile) -> Data {
        var packed = [UInt8](repeating: 0, count: tile.byteCount)
        let length: Int? = tile.bytes.withUnsafeBytes { pixels in
            packed.withUnsafeMutableBytes { pack(pixels, into: $0) }
        }
        var data = Data(capacity: headerBytes + (length ?? tile.byteCount))
        data.append(contentsOf: magic)
        data.appendLE(formatVersion)
        data.appendLE(length == nil ? rawFlag : 0)
        data.appendLE(UInt16(tile.width))
        data.appendLE(UInt16(tile.height))
        data.appendLE(UInt32(length ?? tile.byteCount))
        if let length { data.append(contentsOf: packed[0..<length]) } else { data.append(contentsOf: tile.bytes) }
        return data
    }

    /// The tile in `data`, or nil for anything this build did not write: another magic, version or flag,
    /// a size a tile cannot have, a payload of the wrong length, or LZ4 that does not decode to the
    /// tile's size. Never traps on a corrupt file.
    static func decode(_ data: Data) -> Tile? {
        guard data.count >= headerBytes, Array(data.prefix(4)) == magic,
              data.readLE(at: 4) as UInt16 == formatVersion else { return nil }
        let flags: UInt16 = data.readLE(at: 6)
        let width = Int(data.readLE(at: 8) as UInt16), height = Int(data.readLE(at: 10) as UInt16)
        let length = Int(data.readLE(at: 12) as UInt32)
        guard flags & ~rawFlag == 0, (1...Tile.side).contains(width), (1...Tile.side).contains(height),
              data.count == headerBytes + length else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * Tile.bytesPerPixel)
        let payload = data.subdata(in: data.startIndex + headerBytes..<data.endIndex)
        let ok = payload.withUnsafeBytes { stored in
            pixels.withUnsafeMutableBytes { unpack(stored, raw: flags & rawFlag != 0, into: $0) }
        }
        return ok ? Tile(width: width, height: height, bytes: pixels) : nil
    }
}
