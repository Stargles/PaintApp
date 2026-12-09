import Foundation

/// **One tile of a picture** — VIEWPORT_RENDER.md §2.1: up to 256² pixels, RGBA8 premultiplied, tightly
/// packed (`width * 4` a row). The store never reads a channel, so the byte order is the producer's;
/// what it fixes is that a tile is **4 bytes a pixel and that the box filter treats every channel alike**
/// (`canvas_filter_halve`). An edge tile is smaller than `side`: the picture's last column or row keeps
/// only the pixels the picture has, so "this tile is one colour" never depends on padding.
nonisolated struct Tile: Equatable, Sendable {

    /// The format's tile side. A format constant, like the coordinate width — never a budget.
    static let side = 256
    static let bytesPerPixel = 4

    let width: Int
    let height: Int
    let bytes: [UInt8]

    var byteCount: Int { bytes.count }

    /// Nil for a size a tile cannot have, or bytes that are not exactly its pixels.
    init?(width: Int, height: Int, bytes: [UInt8]) {
        guard (1...Self.side).contains(width), (1...Self.side).contains(height),
              bytes.count == width * height * Self.bytesPerPixel else { return nil }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    /// A tile of one colour. `pixel` is the four bytes in memory order, read little-endian.
    init(solid pixel: UInt32, width: Int, height: Int) {
        precondition((1...Self.side).contains(width) && (1...Self.side).contains(height), "a tile is 1...\(Self.side) a side")
        var bytes = [UInt8](repeating: 0, count: width * height * Self.bytesPerPixel)
        if pixel != 0 {
            let colour = [UInt8(truncatingIfNeeded: pixel), UInt8(truncatingIfNeeded: pixel >> 8),
                          UInt8(truncatingIfNeeded: pixel >> 16), UInt8(truncatingIfNeeded: pixel >> 24)]
            for index in 0..<width * height {
                for channel in 0..<Self.bytesPerPixel { bytes[index * Self.bytesPerPixel + channel] = colour[channel] }
            }
        }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    /// **What this tile is, for the directory** (owner, Dec 6: *"most of it is probably going to be just
    /// white"*): all-zero is `.empty`, any other single colour is `.solid`, anything else keeps its pixels.
    /// The first row is compared a pixel (four bytes) at a time, every other row against the first a row at a time
    /// (`memcmp`, wide); stops at the first that differs.
    var content: TileContent {
        let uniform: UInt32? = bytes.withUnsafeBytes { raw in
            let head = raw.loadUnaligned(as: UInt32.self)
            let row = width * Self.bytesPerPixel
            for offset in stride(from: Self.bytesPerPixel, to: row, by: Self.bytesPerPixel)
            where raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self) != head {
                return nil
            }
            let first = raw.baseAddress!
            for line in 1..<height where memcmp(first, first + line * row, row) != 0 { return nil }
            return UInt32(littleEndian: head)
        }
        guard let uniform else { return .pixels(self) }
        return uniform == 0 ? .empty : .solid(uniform)
    }
}

/// **What the directory holds for a tile**, and what a read answers: nothing, one colour, or pixels.
/// The compositor fills `.empty` and `.solid` instead of reading them — no file, no decode.
nonisolated enum TileContent: Equatable, Sendable {
    /// Every pixel is zero (transparent).
    case empty
    /// Every pixel is this one non-zero colour (four bytes in memory order, read little-endian).
    case solid(UInt32)
    case pixels(Tile)
}
