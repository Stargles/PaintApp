import Foundation
import Accelerate

/// **Which size of a baked frame** — SCHEDULER_DESIGN.md §3, "Tiers": every bake file holds the frame
/// twice, whole and at half the width and height, so a step at fit zoom decodes a quarter of the bytes
/// (25 MiB, not 95 MiB, at 5000²) and the canvas can always put a whole-canvas picture on screen
/// without waiting for the big one.
nonisolated enum BakeLevel: Int, CaseIterable {
    case full = 0
    case half = 1

    /// This level's size for a frame whose full size is `width`×`height`: half rounds up, so an odd
    /// edge keeps its last column.
    func size(fullWidth width: Int, fullHeight height: Int) -> (width: Int, height: Int) {
        switch self {
        case .full: return (width, height)
        case .half: return ((width + 1) / 2, (height + 1) / 2)
        }
    }

    /// The decoded ring names one frame's two sizes apart.
    var ringSuffix: String { self == .full ? "" : "@half" }
}

/// **The bytes of a bake file (`FrameBakeStore`'s format version 2), as pure functions** — the layout,
/// the tile codec and the box filter, with no file, lock or budget in them so the fast tier reaches
/// every branch. The store owns where a file lives and what it may hold; this owns what is in it.
nonisolated enum BakeFile {

    /// What the 64-byte header says.
    struct Header: Equatable {
        let fullWidth: Int
        let fullHeight: Int
        let digest: Data

        var halfWidth: Int { BakeLevel.half.size(fullWidth: fullWidth, fullHeight: fullHeight).width }
        var halfHeight: Int { BakeLevel.half.size(fullWidth: fullWidth, fullHeight: fullHeight).height }

        func size(of level: BakeLevel) -> (width: Int, height: Int) {
            level.size(fullWidth: fullWidth, fullHeight: fullHeight)
        }

        func columns(of level: BakeLevel) -> Int {
            (size(of: level).width + FrameBakeStore.tileSide - 1) / FrameBakeStore.tileSide
        }

        func rows(of level: BakeLevel) -> Int {
            (size(of: level).height + FrameBakeStore.tileSide - 1) / FrameBakeStore.tileSide
        }

        func tileCount(of level: BakeLevel) -> Int { columns(of: level) * rows(of: level) }

        /// Where tile `index` of `level` sits in the level, and how big it is (edge tiles are smaller).
        func tileRect(_ index: Int, of level: BakeLevel) -> (x: Int, y: Int, width: Int, height: Int) {
            let side = FrameBakeStore.tileSide
            let columns = columns(of: level), whole = size(of: level)
            let x = (index % columns) * side, y = (index / columns) * side
            return (x, y, min(side, whole.width - x), min(side, whole.height - y))
        }

        /// Entries before this level's in the directory.
        func firstEntry(of level: BakeLevel) -> Int { level == .full ? 0 : tileCount(of: .full) }

        var directoryBytes: Int { 4 * (tileCount(of: .full) + tileCount(of: .half)) }

        var prefixBytes: Int { FrameBakeStore.headerBytes + directoryBytes }

        func encoded() -> Data {
            var data = Data(capacity: FrameBakeStore.headerBytes)
            data.append(contentsOf: FrameBakeStore.magic)
            data.appendLE(FrameBakeStore.formatVersion)
            data.appendLE(UInt16(0))
            data.appendLE(UInt32(fullWidth))
            data.appendLE(UInt32(fullHeight))
            data.appendLE(UInt32(halfWidth))
            data.appendLE(UInt32(halfHeight))
            data.appendLE(UInt32(FrameBakeStore.tileSide))
            data.appendLE(UInt32(0))
            data.append(digest)
            return data
        }

        /// The header in the first `headerBytes` of `data`, or nil for anything this build did not
        /// write: another magic or version, a tile side it does not use, sizes that do not agree with
        /// each other, or a size whose arithmetic overflows.
        static func parse(_ data: Data) -> Header? {
            guard data.count >= FrameBakeStore.headerBytes,
                  Array(data.prefix(4)) == FrameBakeStore.magic,
                  data.readLE(at: 4) as UInt16 == FrameBakeStore.formatVersion,
                  data.readLE(at: 6) as UInt16 == 0,
                  data.readLE(at: 24) as UInt32 == UInt32(FrameBakeStore.tileSide) else { return nil }
            let width = Int(data.readLE(at: 8) as UInt32), height = Int(data.readLE(at: 12) as UInt32)
            guard width > 0, height > 0, width <= maxSide, height <= maxSide,
                  Int(data.readLE(at: 16) as UInt32) == (width + 1) / 2,
                  Int(data.readLE(at: 20) as UInt32) == (height + 1) / 2 else { return nil }
            return Header(fullWidth: width, fullHeight: height,
                          digest: data.subdata(in: data.startIndex + 32..<data.startIndex + 64))
        }
    }

    /// The longest side a header may claim: far past any canvas, and small enough that the arithmetic
    /// below cannot overflow on a corrupt file.
    static let maxSide = 1 << 16

    /// The tile directory: every tile's stored length and whether it is stored raw.
    struct Directory: Equatable {
        let header: Header
        let entries: [UInt32]

        init?(header: Header, data: Data) {
            guard data.count == header.directoryBytes else { return nil }
            self.header = header
            entries = (0..<data.count / 4).map { data.readLE(at: $0 * 4) as UInt32 }
        }

        init(header: Header, entries: [UInt32]) {
            self.header = header
            self.entries = entries
        }

        func length(of tile: Int, in level: BakeLevel) -> Int {
            Int(entries[header.firstEntry(of: level) + tile] & ~FrameBakeStore.rawTileBit)
        }

        func isRaw(_ tile: Int, in level: BakeLevel) -> Bool {
            entries[header.firstEntry(of: level) + tile] & FrameBakeStore.rawTileBit != 0
        }

        /// The stored bytes of one level: where they start in the file and how many.
        func payload(of level: BakeLevel) -> Range<Int> {
            let full = (0..<header.tileCount(of: .full)).reduce(0) { $0 + length(of: $1, in: .full) }
            let start = header.prefixBytes + (level == .full ? 0 : full)
            let count = (0..<header.tileCount(of: level)).reduce(0) { $0 + length(of: $1, in: level) }
            return start..<(start + count)
        }

        /// The size the whole file must be: a file that is not exactly this is truncated or padded.
        var fileLength: Int { header.prefixBytes + payload(of: .full).count + payload(of: .half).count }

        /// A tile's bytes are sane: stored raw means exactly its pixels, and no stored length is zero.
        var isConsistent: Bool {
            for level in BakeLevel.allCases {
                for tile in 0..<header.tileCount(of: level) {
                    let rect = header.tileRect(tile, of: level)
                    let length = length(of: tile, in: level)
                    guard length > 0 else { return false }
                    if isRaw(tile, in: level), length != rect.width * rect.height * 4 { return false }
                }
            }
            return true
        }
    }

    // MARK: - Encoding

    /// **Where an encoded file goes**: written front to back, then the tile directory — known only once
    /// every tile is packed — written over the placeholder it left. The store's sink is the file itself,
    /// so the frame is never held a second time in memory; `Data` is the sink for tests.
    protocol Sink {
        mutating func append(_ bytes: UnsafeRawBufferPointer) throws
        mutating func overwrite(at offset: Int, with bytes: Data) throws
    }

    /// The input could not be encoded: a degenerate size, a malformed digest or a resample that failed.
    struct Unencodable: Error {}

    /// **What an encode holds beyond its input**, the figure the store admits for it: for each of its
    /// `encodeLanes`, one tile and its packed copy, the half level's margin-wide region and `vImageScale`'s
    /// own working buffer for that region; and the directory. Nothing proportional to the canvas but the
    /// directory (4 bytes a tile), because the file goes to its sink a batch of tiles at a time.
    static func workingBytes(width: Int, height: Int) -> Int {
        encodeLanes * laneBytes + Header(fullWidth: width, fullHeight: height, digest: Data(count: 32)).prefixBytes
    }

    /// One lane's buffers: a tile, its packed copy, the half level's margin-wide region, vImage's temp.
    private static var laneBytes: Int {
        let side = FrameBakeStore.tileSide, region = side + 2 * halfMargin
        return 2 * side * side * 4 + region * region * 4 + halfScaleTempBytes
    }

    /// **How many tiles are made at once** — every core but one, read from the machine (SCHEDULER.md
    /// rule 6), at most `maxEncodeLanes` (the iPad 9's four efficiency cores, where a bake runs). A bake runs as later work on the efficiency cores, where one
    /// lane made the half level's Lanczos resample the whole regression of the bake: MEASURED on the
    /// owner's iPad 9 at 5000², 0.31 s a frame of a 0.42 s write against the pre-levels build's 0.10 s
    /// (TODO (18), the plain bake 2.18 → 2.47 s a frame). The tiles are independent and the file is
    /// written in their order whatever the lanes, so the bytes are the same at any count.
    static let encodeLanes = max(1, min(maxEncodeLanes, ProcessInfo.processInfo.activeProcessorCount - 1))
    static let maxEncodeLanes = 4

    /// `vImageScale`'s working buffer for the largest region a half tile resamples (its source twice the
    /// region's side), asked of vImage rather than assumed; the encode hands vImage a buffer this size
    /// so it allocates none of its own.
    static let halfScaleTempBytes: Int = {
        let region = FrameBakeStore.tileSide + 2 * halfMargin
        var from = vImage_Buffer(data: nil, height: vImagePixelCount(2 * region), width: vImagePixelCount(2 * region),
                                 rowBytes: 2 * region * 4)
        var to = vImage_Buffer(data: nil, height: vImagePixelCount(region), width: vImagePixelCount(region),
                               rowBytes: region * 4)
        let size = vImageScale_ARGB8888(&from, &to, nil,
                                        vImage_Flags(kvImageHighQualityResampling | kvImageGetTempBufferSize))
        return max(0, size)
    }()

    /// The whole file for one frame, in memory — `encode(…into:)` with `Data` as the sink. Nil for an
    /// input that cannot be encoded.
    static func encode(bgra: [UInt8], width: Int, height: Int, digest: Data) -> Data? {
        var file = Data()
        guard (try? encode(bgra: bgra, width: width, height: height, digest: digest, into: &file)) != nil else { return nil }
        return file
    }

    /// **Writes one frame's file to `sink` and answers its length.** `bgra` is the frame as the store
    /// writes it (`FrameBakeStore.bgraBytes`): tightly packed, premultiplied, alpha first. The tiles —
    /// the full level's, then the half level's, resampled a tile at a time (`halfTile`) — are made and
    /// packed a batch at a time, one a lane (`encodeLanes`), and handed to the sink in order before the
    /// next batch is made, so **the memory beyond the input is `workingBytes`** whatever the frame holds:
    /// the file is never in memory whole.
    @discardableResult
    static func encode(bgra: [UInt8], width: Int, height: Int, digest: Data, into sink: inout some Sink) throws -> Int {
        try bgra.withUnsafeBufferPointer { try encode(bgra: $0, width: width, height: height, digest: digest, into: &sink) }
    }

    /// The same, over bytes the caller holds — a composite's own buffer (`FrameBakeStore.withBGRABytes`).
    @discardableResult
    static func encode(bgra: UnsafeBufferPointer<UInt8>, width: Int, height: Int, digest: Data,
                       lanes laneCount: Int = encodeLanes, into sink: inout some Sink) throws -> Int {
        guard width > 0, height > 0, width <= maxSide, height <= maxSide,
              bgra.count == width * height * 4, digest.count == 32 else { throw Unencodable() }
        let header = Header(fullWidth: width, fullHeight: height, digest: digest)
        var entries: [UInt32] = []
        entries.reserveCapacity(header.tileCount(of: .full) + header.tileCount(of: .half))
        let prefix = header.encoded() + Data(count: header.directoryBytes)
        try prefix.withUnsafeBytes { try sink.append($0) }
        var length = prefix.count
        let lanes = (0..<max(1, laneCount)).map { _ in Lane() }
        let halfSize = (width: header.halfWidth, height: header.halfHeight)

        for level in BakeLevel.allCases {
            let count = header.tileCount(of: level)
            var start = 0
            while start < count {
                // A batch of tiles made at once, one a lane, then handed to the sink in order.
                let batch = min(lanes.count, count - start)
                var made = [Bool](repeating: false, count: batch)
                made.withUnsafeMutableBufferPointer { made in
                    DispatchQueue.concurrentPerform(iterations: batch) { lane in
                        made[lane] = lanes[lane].make(level, rect: header.tileRect(start + lane, of: level), from: bgra,
                                                      width: width, height: height, halfSize: halfSize)
                    }
                }
                guard made.allSatisfy({ $0 }) else { throw Unencodable() }
                for lane in lanes.prefix(batch) {
                    let stored = lane.stored
                    try sink.append(stored.bytes)
                    entries.append(stored.raw ? UInt32(stored.bytes.count) | FrameBakeStore.rawTileBit
                                              : UInt32(stored.bytes.count))
                    length += stored.bytes.count
                }
                start += batch
            }
        }
        var directory = Data(capacity: header.directoryBytes)
        for entry in entries { directory.appendLE(entry) }
        try sink.overwrite(at: FrameBakeStore.headerBytes, with: directory)
        return length
    }

    /// **One lane of the encode**: its own tile, packed copy, resample region and vImage temp, so lanes
    /// share nothing while they run. `make` leaves the tile's stored form in `stored`.
    private final class Lane: @unchecked Sendable {
        private let tile: UnsafeMutableRawBufferPointer
        private let packed: UnsafeMutableRawBufferPointer
        private let scratch: UnsafeMutableRawBufferPointer
        private let temp: UnsafeMutableRawBufferPointer
        /// The tile as it goes to the file: packed, or raw where LZ4 did not shrink it.
        private(set) var stored: (bytes: UnsafeRawBufferPointer, raw: Bool) = (UnsafeRawBufferPointer(start: nil, count: 0), true)

        init() {
            let side = FrameBakeStore.tileSide, region = side + 2 * BakeFile.halfMargin
            tile = .allocate(byteCount: side * side * 4, alignment: 16)
            packed = .allocate(byteCount: side * side * 4, alignment: 16)
            scratch = .allocate(byteCount: region * region * 4, alignment: 16)
            temp = .allocate(byteCount: max(1, BakeFile.halfScaleTempBytes), alignment: 16)
        }

        deinit { [tile, packed, scratch, temp].forEach { $0.deallocate() } }

        func make(_ level: BakeLevel, rect: (x: Int, y: Int, width: Int, height: Int), from full: UnsafeBufferPointer<UInt8>,
                  width: Int, height: Int, halfSize: (width: Int, height: Int)) -> Bool {
            let count = rect.width * rect.height * 4
            let destination = UnsafeMutableBufferPointer(start: tile.baseAddress!.assumingMemoryBound(to: UInt8.self),
                                                         count: count)
            switch level {
            case .full:
                BakeFile.copyRows(from: full, stride: width * 4, x: rect.x, y: rect.y,
                                  width: rect.width, height: rect.height, to: destination)
            case .half:
                guard BakeFile.halfTile(of: full, width: width, height: height, rect: rect, halfSize: halfSize,
                                        scratch: scratch, temp: temp, into: destination) else { return false }
            }
            let written = LZ4Block.encode(UnsafeRawBufferPointer(rebasing: tile[0..<count]),
                                          into: UnsafeMutableRawBufferPointer(rebasing: packed[0..<count]))
            stored = written > 0 && written < count
                ? (UnsafeRawBufferPointer(rebasing: packed[0..<written]), false)
                : (UnsafeRawBufferPointer(rebasing: tile[0..<count]), true)
            return true
        }
    }

    private static func copyRows(from source: UnsafeBufferPointer<UInt8>, stride: Int, x: Int, y: Int,
                                 width: Int, height: Int, to destination: UnsafeMutableBufferPointer<UInt8>) {
        guard let src = source.baseAddress, let dst = destination.baseAddress else { return }
        for row in 0..<height {
            memcpy(dst + row * width * 4, src + (y + row) * stride + x * 4, width * 4)
        }
    }

    /// Half-level pixels resampled beyond a tile on each side, so a tile's edge is made from the same
    /// neighbours the whole frame's resample would use: `vImageScale`'s Lanczos kernel reaches 3
    /// destination pixels at most, and a tile that met its own border without them would show a seam.
    static let halfMargin = 8

    /// One tile of the half level — the frame at half the width and height, premultiplied BGRA —
    /// resampled from the source rows and columns it covers plus `halfMargin` each side (clamped to
    /// the frame), at the speed of Accelerate in every build configuration (a hand-written box filter
    /// was exact and took 3.5 s a 4096² frame in a Debug build, where the playcheck gate and every test
    /// run). The scale is exactly 2:1 except at an odd last row or column, which keeps its own pixels
    /// like any other edge. `scratch` holds the margin-wide result and `temp` is `vImageScale`'s working
    /// buffer (`halfScaleTempBytes`), so the resample allocates nothing of its own.
    private static func halfTile(of bgra: UnsafeBufferPointer<UInt8>, width: Int, height: Int,
                                 rect: (x: Int, y: Int, width: Int, height: Int),
                                 halfSize half: (width: Int, height: Int),
                                 scratch: UnsafeMutableRawBufferPointer, temp: UnsafeMutableRawBufferPointer,
                                 into destination: UnsafeMutableBufferPointer<UInt8>) -> Bool {
        guard let source = bgra.baseAddress, let out = destination.baseAddress else { return false }
        let dx0 = max(0, rect.x - halfMargin), dx1 = min(half.width, rect.x + rect.width + halfMargin)
        let dy0 = max(0, rect.y - halfMargin), dy1 = min(half.height, rect.y + rect.height + halfMargin)
        let sx0 = 2 * dx0, sx1 = min(width, 2 * dx1), sy0 = 2 * dy0, sy1 = min(height, 2 * dy1)
        let dw = dx1 - dx0, dh = dy1 - dy0
        guard dw > 0, dh > 0, sx1 > sx0, sy1 > sy0, scratch.count >= dw * dh * 4 else { return false }
        var from = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source + (sy0 * width + sx0) * 4),
                                 height: vImagePixelCount(sy1 - sy0), width: vImagePixelCount(sx1 - sx0),
                                 rowBytes: width * 4)
        var to = vImage_Buffer(data: scratch.baseAddress, height: vImagePixelCount(dh),
                               width: vImagePixelCount(dw), rowBytes: dw * 4)
        guard vImageScale_ARGB8888(&from, &to, temp.baseAddress, vImage_Flags(kvImageHighQualityResampling))
                == kvImageNoError, let region = scratch.baseAddress else { return false }
        for row in 0..<rect.height {
            memcpy(out + row * rect.width * 4,
                   region + ((rect.y - dy0 + row) * dw + (rect.x - dx0)) * 4, rect.width * 4)
        }
        return true
    }

    // MARK: - Decoding

    /// Decodes `level` into `destination`, tightly packed (`width * 4` a row). `payload` is exactly
    /// `directory.payload(of: level)` — the level's bytes and no others. False on any tile that does
    /// not decode to its size.
    static func decode(level: BakeLevel, directory: Directory, payload: Data,
                       into destination: UnsafeMutableRawBufferPointer) -> Bool {
        let header = directory.header
        let whole = header.size(of: level)
        guard let base = destination.baseAddress, destination.count == whole.width * whole.height * 4,
              payload.count == directory.payload(of: level).count else { return false }
        let side = FrameBakeStore.tileSide
        var scratch = [UInt8](repeating: 0, count: side * side * 4)
        var offset = 0
        for index in 0..<header.tileCount(of: level) {
            let rect = header.tileRect(index, of: level)
            let length = directory.length(of: index, in: level)
            let count = rect.width * rect.height * 4
            let ok: Bool = payload.withUnsafeBytes { all in
                let stored = UnsafeRawBufferPointer(rebasing: all[offset..<(offset + length)])
                if directory.isRaw(index, in: level) {
                    guard length == count else { return false }
                    scatter(stored, rect: rect, stride: whole.width * 4, to: base)
                    return true
                }
                return scratch.withUnsafeMutableBytes { out in
                    guard LZ4Block.decode(stored, into: UnsafeMutableRawBufferPointer(rebasing: out[0..<count])) else {
                        return false
                    }
                    scatter(UnsafeRawBufferPointer(rebasing: out[0..<count]), rect: rect,
                            stride: whole.width * 4, to: base)
                    return true
                }
            }
            guard ok else { return false }
            offset += length
        }
        return true
    }

    private static func scatter(_ tile: UnsafeRawBufferPointer, rect: (x: Int, y: Int, width: Int, height: Int),
                                stride: Int, to base: UnsafeMutableRawPointer) {
        guard let src = tile.baseAddress else { return }
        for row in 0..<rect.height {
            memcpy(base + (rect.y + row) * stride + rect.x * 4, src + row * rect.width * 4, rect.width * 4)
        }
    }
}

// MARK: - Little-endian fields

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    /// Byte-wise rather than `load(fromByteOffset:)`, which traps on an unaligned address and would
    /// turn a corrupt file into a crash — the one thing a read promises never to do.
    func readLE<T: FixedWidthInteger>(at offset: Int) -> T {
        var value: T = 0
        for i in 0..<MemoryLayout<T>.size {
            value |= T(self[startIndex + offset + i]) << (8 * i)
        }
        return value
    }
}

extension Data: BakeFile.Sink {
    nonisolated mutating func append(_ bytes: UnsafeRawBufferPointer) throws {
        append(contentsOf: bytes)
    }

    nonisolated mutating func overwrite(at offset: Int, with bytes: Data) throws {
        replaceSubrange(startIndex + offset..<startIndex + offset + bytes.count, with: bytes)
    }
}
