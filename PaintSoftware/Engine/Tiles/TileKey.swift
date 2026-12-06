import Foundation

/// **What a tile's pixels are a picture *of*** — VIEWPORT_RENDER.md §2.1. A content key, never an object
/// identity: a vector cel's `LayerContentVersion` (with `DerivedCelContent.identity`, the effect and the
/// pose), a raster cel's tile revision, a composite's digest of what it composited. The producer writes
/// it through `BakeKeyEncoder` — the hand-written canonical encoder `FrameBakeKey` uses, with no
/// `default:` and a length prefix on every collection (FrameBakeKey.swift's header says why) — and the
/// store keeps **the canonical bytes themselves**, compared whole. A digest would be shorter, but a store
/// that answers from a digest has no second chance when two contents collide; a producer that wants a
/// short key hashes its own bytes first and passes the digest as the bytes.
nonisolated struct TileContentID: Hashable, Sendable {
    let bytes: Data

    init(canonicalBytes: Data) { bytes = canonicalBytes }

    init(encoding encode: (inout BakeKeyEncoder) -> Void) {
        var encoder = BakeKeyEncoder()
        encode(&encoder)
        bytes = encoder.bytes
    }
}

/// **The name of one tile**: (content, level, column, row). The §3.8 trap generalised — a memo keyed on a
/// tile's *size* returns the first of two equal-sized tiles' pixels — is answered by naming a tile by
/// **where it is and what it shows, never by how big it is**. Every memo a tile touches is keyed by this.
nonisolated struct TileKey: Hashable, Sendable {
    let content: TileContentID
    /// 0 is full size; level ℓ is the picture box-filtered 2×2 ℓ times (`TilePyramid`).
    let level: Int
    let column: Int
    let row: Int

    init(content: TileContentID, level: Int, column: Int, row: Int) {
        precondition(level >= 0 && column >= 0 && row >= 0, "a tile has no negative level, column or row")
        self.content = content
        self.level = level
        self.column = column
        self.row = row
    }

    /// The format byte that opens a key's canonical bytes. A change to the layout below bumps it, so an
    /// old byte string can never be mistaken for a new key.
    static let formatTag: UInt8 = 1

    /// **The canonical bytes**: format tag, the content's bytes length-prefixed, then level, column and
    /// row as fixed 64-bit little-endian integers (`BakeKeyEncoder`'s rules 2 and 3). No two distinct keys
    /// encode to the same bytes. Pinned by a golden string in `TileKeyLogicTests`.
    var canonicalBytes: Data {
        var encoder = BakeKeyEncoder()
        encoder.tag(Self.formatTag)
        encoder.array(Array(content.bytes)) { $0.tag($1) }
        encoder.int(level)
        encoder.int(column)
        encoder.int(row)
        return encoder.bytes
    }
}
