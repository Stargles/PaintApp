import Foundation
import CryptoKit

/// **The level a shot's preview is kept at — as data** (FILM_AND_SOUND.md §4.1, step F6).
///
/// A film plays shots that are not open, from a small picture of each frame kept inside the shot's own package. The
/// picture is one level of the frame's pyramid (`PictureSource`'s rule: level ℓ is level 0 box-halved ℓ times). Today
/// the bake file (`BakeFile`, format v2) holds two levels, so the monitor's level is v2's half level; once
/// VIEWPORT_RENDER's v3 bake files hold *n* levels, V6 answers the matching one in `bakeLevel` and nothing that asks
/// for a preview changes — every caller says "the monitor's level", never "half".
nonisolated struct ShotPreviewLevel: Equatable, Sendable {
    /// The pyramid level: 0 is the bake's own pixels.
    let pyramidLevel: Int

    /// The level a film's monitor reads (§4.1): v2's half level.
    static let monitor = ShotPreviewLevel(pyramidLevel: 1)

    /// The level of today's bake file that holds these pixels — nil when the format has none (v3 is V6's).
    var bakeLevel: BakeLevel? { BakeLevel(rawValue: pyramidLevel) }

    /// The level's size for a frame of `width`×`height`: `ceil(n / 2^ℓ)` a side.
    func size(width: Int, height: Int) -> (width: Int, height: Int) {
        ((width + (1 << pyramidLevel) - 1) >> pyramidLevel, (height + (1 << pyramidLevel) - 1) >> pyramidLevel)
    }
}

/// **One preview frame's bytes** — one level of one baked frame, its tiles **copied byte for byte out of the bake
/// file** (no decode, no re-encode, so a preview frame is exactly the bake's pixels at that level by construction).
///
/// Layout, little-endian: a 96-byte header — magic `PSPV`, version, level, level 0's width and height, the tile side,
/// the **token** of the package it depicts (16 bytes, `KeptBakes.token`) and the digest of the bake file it was cut
/// from (32 bytes, what lets a later save reuse it) — then one `UInt32` a tile (its stored length, `rawTileBit` when
/// stored raw), then the tiles in order. A header that does not parse is a miss, never a crash.
nonisolated enum ShotPreviewFile {

    static let magic: [UInt8] = Array("PSPV".utf8)
    static let formatVersion: UInt16 = 1
    static let headerBytes = 96
    static let tokenBytes = 16

    struct Header: Equatable {
        let level: ShotPreviewLevel
        let width: Int
        let height: Int
        let token: Data
        let sourceDigest: Data

        var levelSize: (width: Int, height: Int) { level.size(width: width, height: height) }
        var columns: Int { (levelSize.width + FrameBakeStore.tileSide - 1) / FrameBakeStore.tileSide }
        var rows: Int { (levelSize.height + FrameBakeStore.tileSide - 1) / FrameBakeStore.tileSide }
        var tileCount: Int { columns * rows }
        var prefixBytes: Int { ShotPreviewFile.headerBytes + 4 * tileCount }

        func tileRect(_ index: Int) -> (x: Int, y: Int, width: Int, height: Int) {
            let side = FrameBakeStore.tileSide, whole = levelSize
            let x = (index % columns) * side, y = (index / columns) * side
            return (x, y, min(side, whole.width - x), min(side, whole.height - y))
        }

        func encoded() -> Data {
            var data = Data(capacity: ShotPreviewFile.headerBytes)
            data.append(contentsOf: ShotPreviewFile.magic)
            data.appendLE(ShotPreviewFile.formatVersion)
            data.appendLE(UInt16(level.pyramidLevel))
            data.appendLE(UInt32(width))
            data.appendLE(UInt32(height))
            data.appendLE(UInt32(FrameBakeStore.tileSide))
            data.appendLE(UInt32(0))
            data.append(token)
            data.append(sourceDigest)
            data.append(Data(count: ShotPreviewFile.headerBytes - data.count))
            return data
        }

        static func parse(_ data: Data) -> Header? {
            guard data.count >= ShotPreviewFile.headerBytes, Array(data.prefix(4)) == ShotPreviewFile.magic,
                  data.readLE(at: 4) as UInt16 == ShotPreviewFile.formatVersion,
                  data.readLE(at: 16) as UInt32 == UInt32(FrameBakeStore.tileSide) else { return nil }
            let level = Int(data.readLE(at: 6) as UInt16)
            let width = Int(data.readLE(at: 8) as UInt32), height = Int(data.readLE(at: 12) as UInt32)
            guard level <= 15, width > 0, height > 0, width <= BakeFile.maxSide, height <= BakeFile.maxSide else { return nil }
            let start = data.startIndex
            return Header(level: ShotPreviewLevel(pyramidLevel: level), width: width, height: height,
                          token: data.subdata(in: start + 24..<start + 40),
                          sourceDigest: data.subdata(in: start + 40..<start + 72))
        }
    }

    /// A token as the 16 bytes a header stores — nil for anything that is not `KeptBakes.token`'s 32 hex digits.
    static func tokenData(_ token: String) -> Data? {
        let digits = Array(token.utf8)
        guard digits.count == 2 * tokenBytes else { return nil }
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 97...102: return c - 87
            default: return nil
            }
        }
        var out = Data(capacity: tokenBytes)
        for i in stride(from: 0, to: digits.count, by: 2) {
            guard let high = nibble(digits[i]), let low = nibble(digits[i + 1]) else { return nil }
            out.append(high << 4 | low)
        }
        return out
    }

    /// **Cuts `level` out of the bake file at `url`** and answers the preview file's bytes (header, directory and that
    /// level's stored tiles, as the bake file stores them), filed under `token`. Reads only the bake's header, its
    /// directory and that level's bytes. Nil when the bake file is missing, not a file this build wrote, or has no
    /// such level.
    static func make(fromBakeFileAt url: URL, level: ShotPreviewLevel, token: String) -> Data? {
        guard let bakeLevel = level.bakeLevel, let tokenBytes = tokenData(token),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: FrameBakeStore.headerBytes),
              let bakeHeader = BakeFile.Header.parse(head),
              let directoryData = try? handle.read(upToCount: bakeHeader.directoryBytes),
              let directory = BakeFile.Directory(header: bakeHeader, data: directoryData), directory.isConsistent,
              let end = try? handle.seekToEnd(), Int(end) == directory.fileLength else { return nil }
        let range = directory.payload(of: bakeLevel)
        guard (try? handle.seek(toOffset: UInt64(range.lowerBound))) != nil,
              let payload = try? handle.read(upToCount: range.count), payload.count == range.count else { return nil }
        let header = Header(level: level, width: bakeHeader.fullWidth, height: bakeHeader.fullHeight,
                            token: tokenBytes, sourceDigest: bakeHeader.digest)
        guard header.tileCount == bakeHeader.tileCount(of: bakeLevel) else { return nil }
        var file = header.encoded()
        file.reserveCapacity(header.prefixBytes + payload.count)
        let first = bakeHeader.firstEntry(of: bakeLevel)
        for tile in 0..<header.tileCount { file.appendLE(directory.entries[first + tile]) }
        file.append(payload)
        return file
    }

    /// The most a cut holds of a picture at once: the level's stored tiles are copied through one buffer this size, so a
    /// frame of any size is cut without a canvas-sized allocation (SCHEDULER rule 2) and asks the budget for no more
    /// than this and its prefix (rule 5).
    static let copyChunkBytes = 1 << 20

    /// **Cuts `level` out of the bake file at `source` into a preview file at `destination`** — `make`'s bytes,
    /// streamed: the header and that level's directory written, then its stored tiles copied through one `chunk`-sized
    /// buffer. Admitted for that buffer and the prefix, and let go before it returns, so the caller's next checkpoint
    /// holds nothing an answer could be waiting for. Answers the bytes written, or nil — nothing left at `destination`
    /// — when the bake file is not one this build reads, the file would pass `limit`, or the memory is refused.
    static func cut(fromBakeFileAt source: URL, to destination: URL, level: ShotPreviewLevel, token: String,
                    limit: Int = .max, chunk: Int = copyChunkBytes) -> Int? {
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        guard let bakeLevel = level.bakeLevel, let tokenBytes = tokenData(token),
              let input = try? FileHandle(forReadingFrom: source) else { return nil }
        defer { try? input.close() }
        guard let head = try? input.read(upToCount: FrameBakeStore.headerBytes),
              let bakeHeader = BakeFile.Header.parse(head),
              let directoryData = try? input.read(upToCount: bakeHeader.directoryBytes),
              let directory = BakeFile.Directory(header: bakeHeader, data: directoryData), directory.isConsistent,
              let end = try? input.seekToEnd(), Int(end) == directory.fileLength else { return nil }
        let range = directory.payload(of: bakeLevel)
        let header = Header(level: level, width: bakeHeader.fullWidth, height: bakeHeader.fullHeight,
                            token: tokenBytes, sourceDigest: bakeHeader.digest)
        guard header.tileCount == bakeHeader.tileCount(of: bakeLevel), header.prefixBytes + range.count <= limit else {
            return nil
        }
        let step = max(1, chunk)
        return MemoryBudget.shared.withPeak(header.prefixBytes + min(step, range.count)) { admitted -> Int? in
            guard admitted else { return nil }
            var prefix = header.encoded()
            prefix.reserveCapacity(header.prefixBytes)
            let first = bakeHeader.firstEntry(of: bakeLevel)
            for tile in 0..<header.tileCount { prefix.appendLE(directory.entries[first + tile]) }
            guard fm.createFile(atPath: destination.path, contents: prefix),
                  let output = try? FileHandle(forWritingTo: destination) else { return nil }
            var ok = (try? output.seekToEnd()) != nil && (try? input.seek(toOffset: UInt64(range.lowerBound))) != nil
            var left = range.count
            while ok, left > 0 {
                guard let piece = try? input.read(upToCount: min(step, left)), !piece.isEmpty,
                      (try? output.write(contentsOf: piece)) != nil else {
                    ok = false
                    break
                }
                left -= piece.count
            }
            ok = (try? output.close()) != nil && ok
            guard ok else {
                try? fm.removeItem(at: destination)
                return nil
            }
            return prefix.count + range.count
        }
    }

    /// The header of the preview file at `url` — nil for a file this build did not write.
    static func header(at url: URL) -> Header? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: headerBytes)).flatMap(Header.parse)
    }

    /// Rewrites the token of the file at `url` — the whole of what makes a reused preview frame stand for a new save.
    static func retoken(at url: URL, to token: String) -> Bool {
        guard let bytes = tokenData(token), let handle = try? FileHandle(forUpdating: url) else { return false }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: 24)) != nil, (try? handle.write(contentsOf: bytes)) != nil else { return false }
        return true
    }

    /// **The pixels of a preview file**, tightly packed premultiplied BGRA at the file's level — only when it was
    /// filed under `token`: a file of another save is never decoded. Admitted by the one budget, as the bake's own
    /// read is (`FrameBakeStore.decodeLevel`); nil on a refusal, a wrong token or any tile that does not decode.
    static func decode(_ data: Data, token: String) -> (header: Header, frame: DecodedFrame)? {
        guard let header = Header.parse(data), let wanted = tokenData(token), header.token == wanted,
              data.count >= header.prefixBytes else { return nil }
        let entries = (0..<header.tileCount).map { data.readLE(at: headerBytes + 4 * $0) as UInt32 }
        let lengths = entries.map { Int($0 & ~FrameBakeStore.rawTileBit) }
        guard data.count == header.prefixBytes + lengths.reduce(0, +), !lengths.contains(0) else { return nil }
        let size = header.levelSize
        guard let count = FrameBakeStore.pixelByteCount(width: size.width, height: size.height, bytesPerRow: size.width * 4),
              let grant = MemoryBudget.shared.admit(count) else { return nil }
        guard let bytes = malloc(count) else {
            grant.release()
            return nil
        }
        var out = Data(bytesNoCopy: bytes, count: count, deallocator: .custom { pointer, _ in
            free(pointer)
            grant.release()
        })
        let side = FrameBakeStore.tileSide
        var scratch = [UInt8](repeating: 0, count: side * side * 4)
        var offset = header.prefixBytes
        let ok = out.withUnsafeMutableBytes { frame -> Bool in
            guard let base = frame.baseAddress else { return false }
            for tile in 0..<header.tileCount {
                let rect = header.tileRect(tile), length = lengths[tile], pixels = rect.width * rect.height * 4
                let unpacked = data.withUnsafeBytes { all in
                    scratch.withUnsafeMutableBytes { into in
                        TileCodec.unpack(UnsafeRawBufferPointer(rebasing: all[offset..<(offset + length)]),
                                         raw: entries[tile] & FrameBakeStore.rawTileBit != 0,
                                         into: UnsafeMutableRawBufferPointer(rebasing: into[0..<pixels]))
                    }
                }
                guard unpacked else { return false }
                scratch.withUnsafeBytes { tileBytes in
                    for row in 0..<rect.height {
                        memcpy(base + (rect.y + row) * size.width * 4 + rect.x * 4,
                               tileBytes.baseAddress! + row * rect.width * 4, rect.width * 4)
                    }
                }
                offset += length
            }
            return true
        }
        guard ok else { return nil }
        return (header, DecodedFrame(width: size.width, height: size.height, bytesPerRow: size.width * 4, pixels: out))
    }
}

/// **Each shot's preview, inside its own package** (FILM_AND_SOUND.md §4.1, F6): `<package>/preview/<token>/` holds
/// one `ShotPreviewFile` a frame (`<frame>.pspv`; a hold is a `clonefile` of the frame it holds, so costs nothing on
/// APFS) and `set.json`, which says the level, how many frames the shot has and which are present, and the distinct
/// bytes the set takes. A set is **valid exactly while its token is the package's** (`KeptBakes.token`, the SHA-256 of
/// `manifest.json`, which every save rewrites): any other set is stale and never read.
///
/// - **A save writes it** (owner ruling Q7: the *Keep Baked Frames* setting's third option, *Previews*, on by
///   default): the frames the baker held clean when the scene was frozen, cut to the monitor's level, as an R3 job
///   after the package has landed (`ProjectStore`). A save carries the last set into the new package so a frame the
///   same session already cut is cloned and re-filed, not cut again (`sources`, keyed by the bake file's digest).
/// - **R3 fills what a save could not** (`ShotPreviewRenderer`): a shot never saved with this build, or saved before
///   its frames were baked.
/// - **Its bytes count against the one disk limit** (`DiskLedger`, through `ShotPreviewLedger`).
nonisolated enum ShotPreviews {

    static let folderName = "preview"
    private static let fileExtension = "pspv"
    private static let setFileName = "set.json"

    /// What `set.json` says.
    struct SetRecord: Codable, Equatable {
        /// The pyramid level the frames are at.
        var level: Int
        /// The shot's frames, `0..<frameCount` (`CanvasManager.contentEndFrame`).
        var frameCount: Int
        /// The frames present.
        var frames: [Int]
        /// The distinct bytes on disk (a hold's clone counted once).
        var bytes: Int
        /// The bake file digest (hex) each distinct picture was cut from → a frame that holds it.
        var sources: [String: Int]

        var isComplete: Bool { Set(frames).isSuperset(of: 0..<frameCount) }
    }

    // MARK: - Where

    static func root(package: URL) -> URL { package.appendingPathComponent(folderName, isDirectory: true) }

    static func setURL(package: URL, token: String) -> URL { root(package: package).appendingPathComponent(token, isDirectory: true) }

    static func frameURL(_ frame: Int, in set: URL) -> URL {
        set.appendingPathComponent("\(frame).\(fileExtension)", isDirectory: false)
    }

    /// The record of `set`, nil when it has none (a set without one was never finished).
    static func record(of set: URL) -> SetRecord? {
        (try? Data(contentsOf: set.appendingPathComponent(setFileName))).flatMap { try? JSONDecoder().decode(SetRecord.self, from: $0) }
    }

    // MARK: - Validity

    /// Whether `package` holds a preview for what it is now: **ready** (every frame, at `level`), **partial**
    /// (a set for this save missing frames), or **stale** (no set for this save — never saved with previews, edited
    /// since, saved by another build or on another device). Partial and stale are both R3's to finish.
    enum Status: Equatable {
        case ready(token: String, record: SetRecord)
        case partial(token: String, record: SetRecord)
        case stale(token: String?)

        var isReady: Bool { if case .ready = self { return true } else { return false } }
        var token: String? {
            switch self {
            case .ready(let token, _), .partial(let token, _): return token
            case .stale(let token): return token
            }
        }
    }

    static func status(of package: URL, level: ShotPreviewLevel = .monitor) -> Status {
        guard let token = KeptBakes.token(ofPackageAt: package) else { return .stale(token: nil) }
        guard let record = record(of: setURL(package: package, token: token)), record.level == level.pyramidLevel else {
            return .stale(token: token)
        }
        return record.isComplete ? .ready(token: token, record: record) : .partial(token: token, record: record)
    }

    // MARK: - Writing

    /// **Writes the preview of `package` for `token`**: each distinct bake file in `frames` cut once to `level`
    /// (`ShotPreviewFile.cut`), the frames that share it cloned. A picture already cut — in `package`'s set for this
    /// token, or in the set a save carried over (any token: the bake file's digest names the picture) — is cloned and
    /// re-filed instead of cut again, and a frame the current set has that `frames` lacks is kept. Built beside and
    /// renamed into place, so a crash leaves the old set or the new one; every other set goes.
    ///
    /// `room` is the bytes the set may take (the one disk limit less what the others hold): a picture past it is not
    /// written, which leaves the set partial. `checkpoint` runs between pictures (an R3 job's — it throws to stop,
    /// and then nothing is written). `stillCurrent` is asked last, before the rename: false (the package was saved
    /// again meanwhile) drops the build. Answers the record written, or nil.
    @discardableResult
    static func write(_ frames: [(frame: Int, source: URL)], frameCount: Int, level: ShotPreviewLevel = .monitor,
                      package: URL, token: String, room: Int,
                      checkpoint: () throws -> Void = {}, stillCurrent: () -> Bool = { true }) throws -> SetRecord? {
        let fm = FileManager.default
        let root = root(package: package)
        let final = setURL(package: package, token: token)
        let building = root.appendingPathComponent(token + ".building", isDirectory: true)
        try? fm.removeItem(at: building)
        guard (try? fm.createDirectory(at: building, withIntermediateDirectories: true)) != nil else { return nil }
        defer { try? fm.removeItem(at: building) }

        // What is already cut, by bake digest: every finished set in the package (this token's first).
        var cut: [String: URL] = [:]
        var keptFrames: [Int: URL] = [:]
        let sets = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.isEmpty && $0.lastPathComponent != building.lastPathComponent }
            .sorted { ($0.lastPathComponent == token ? 0 : 1) < ($1.lastPathComponent == token ? 0 : 1) }
        for set in sets {
            guard let record = record(of: set), record.level == level.pyramidLevel else { continue }
            for (digest, frame) in record.sources where cut[digest] == nil { cut[digest] = frameURL(frame, in: set) }
            if set.lastPathComponent == token {
                for frame in record.frames where frame < frameCount { keptFrames[frame] = frameURL(frame, in: set) }
            }
        }

        var present: [Int] = [], sources: [String: Int] = [:], bytes = 0
        var groups: [String: [Int]] = [:], order: [String] = [], sourceOf: [String: URL] = [:]
        for (frame, source) in frames where frame >= 0 && frame < frameCount {
            let path = source.standardizedFileURL.path
            if groups[path] == nil { order.append(path); sourceOf[path] = source }
            groups[path, default: []].append(frame)
        }
        for path in order {
            try checkpoint()
            guard let source = sourceOf[path], let members = groups[path]?.sorted(), let first = members.first else { continue }
            let firstURL = frameURL(first, in: building)
            var digest: String?
            if let header = bakeDigest(at: source), let done = cut[header], clone(done, to: firstURL),
               ShotPreviewFile.retoken(at: firstURL, to: token) {
                digest = header
                ShotPreviewTally.shared.note { $0.cloned += 1 }
            } else {
                // Streamed through one small buffer, admitted and let go inside: nothing is held at the next checkpoint.
                guard let written = ShotPreviewFile.cut(fromBakeFileAt: source, to: firstURL, level: level, token: token,
                                                        limit: room - bytes),
                      let cutHeader = ShotPreviewFile.header(at: firstURL) else { continue }
                digest = hex(cutHeader.sourceDigest)
                ShotPreviewTally.shared.note { $0.cut += 1; $0.cutBytes += written }
            }
            let size = fileSize(firstURL)
            guard bytes + size <= room else {
                try? fm.removeItem(at: firstURL)
                continue
            }
            bytes += size
            if let digest { sources[digest] = first }
            present.append(first)
            for frame in members.dropFirst() where clone(firstURL, to: frameURL(frame, in: building)) { present.append(frame) }
        }
        // Frames this save's set already had and this write did not bring — a hold among them cloned, not counted twice.
        for (frame, url) in keptFrames.sorted(by: { $0.key < $1.key }) where !present.contains(frame) {
            try checkpoint()
            guard let header = ShotPreviewFile.header(at: url) else { continue }
            let digest = hex(header.sourceDigest), destination = frameURL(frame, in: building)
            if let twin = sources[digest] {
                guard clone(frameURL(twin, in: building), to: destination) else { continue }
            } else {
                let size = fileSize(url)
                guard bytes + size <= room, clone(url, to: destination) else { continue }
                bytes += size
                sources[digest] = frame
            }
            present.append(frame)
        }
        guard !present.isEmpty else { return nil }
        let record = SetRecord(level: level.pyramidLevel, frameCount: frameCount, frames: present.sorted(),
                               bytes: bytes, sources: sources)
        guard let json = try? JSONEncoder().encode(record),
              (try? json.write(to: building.appendingPathComponent(setFileName))) != nil else { return nil }
        try checkpoint()
        guard stillCurrent() else { return nil }
        for item in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        where item.lastPathComponent != building.lastPathComponent {
            try? fm.removeItem(at: item)
        }
        guard (try? fm.moveItem(at: building, to: final)) != nil else { return nil }
        ShotPreviewLedger.shared.record(package: package, bytes: bytes)
        return record
    }

    /// **Before a save swaps its package in**: the live package's preview moves into the staged one (a rename, so
    /// nothing is copied) — the save's own write then reuses what it can and drops the rest. With `carry` false (no
    /// preview will be written) it is deleted instead: the save changes the token, so it is stale from here on, and a
    /// restore point need not carry it.
    static func handOver(from live: URL, to staged: URL, carry: Bool) {
        let fm = FileManager.default
        let from = root(package: live)
        guard fm.fileExists(atPath: from.path) else { return }
        if carry, (try? fm.moveItem(at: from, to: root(package: staged))) != nil { return }
        try? fm.removeItem(at: from)
        ShotPreviewLedger.shared.record(package: live, bytes: 0)
    }

    // MARK: - Launch

    /// **The launch pass over every package.** With previews off, every package's `preview/` goes. With them on,
    /// every set this save does not ask for goes (an older save's, a duplicate's, an abandoned build), and the rest is
    /// counted into the one disk limit (`ShotPreviewLedger`) and trimmed to `limit` bytes in all, the least recently
    /// written package's first.
    static func launchPass(packages: [URL], keeping: Bool, limit: Int) {
        let fm = FileManager.default
        var survivors: [(package: URL, folder: URL, modified: Date, bytes: Int)] = []
        var held: [String: Int] = [:]
        for package in packages {
            let folder = root(package: package)
            guard fm.fileExists(atPath: folder.path) else { continue }
            guard keeping else {
                try? fm.removeItem(at: folder)
                continue
            }
            let token = KeptBakes.token(ofPackageAt: package)
            for set in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where set.lastPathComponent != token {
                try? fm.removeItem(at: set)
            }
            guard let token, let record = record(of: setURL(package: package, token: token)), record.bytes > 0 else {
                try? fm.removeItem(at: folder)
                continue
            }
            let modified = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            survivors.append((package, folder, modified, record.bytes))
        }
        var total = survivors.reduce(0) { $0 + $1.bytes }
        for item in survivors.sorted(by: { $0.modified < $1.modified }) {
            if total > limit {
                try? fm.removeItem(at: item.folder)
                total -= item.bytes
            } else {
                held[ShotPreviewLedger.key(item.package)] = item.bytes
            }
        }
        ShotPreviewLedger.shared.replace(held)
    }

    // MARK: - Files

    private static func bakeDigest(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: FrameBakeStore.headerBytes)).flatMap(BakeFile.Header.parse).map { hex($0.digest) }
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    private static func fileSize(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    }

    /// `clonefile` (copy-on-write: no second copy of the bytes on APFS), else a copy.
    private static func clone(_ source: URL, to destination: URL) -> Bool {
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        let status: Int32 = source.withUnsafeFileSystemRepresentation { s in
            destination.withUnsafeFileSystemRepresentation { d in
                guard let s, let d else { return -1 }
                return clonefile(s, d, 0)
            }
        }
        return status == 0 || (try? fm.copyItem(at: source, to: destination)) != nil
    }
}

/// **The previews' bytes in the one disk limit** (`DiskLedger`, VIEWPORT_RENDER §2.1): one holder for every package's
/// preview — its `held` is a tally kept as sets are written and counted by the launch pass, never a walk of the library
/// while the ledger's lock is asked. `room(at:)` is the one limit less what every other holder keeps.
nonisolated final class ShotPreviewLedger: @unchecked Sendable {

    static let shared: ShotPreviewLedger = {
        let ledger = ShotPreviewLedger()
        DiskLedger.shared.register(ledger) { [weak ledger] in ledger?.totalBytes ?? 0 }
        return ledger
    }()

    private let lock = NSLock()
    private var bytes: [String: Int] = [:]

    static func key(_ package: URL) -> String { package.standardizedFileURL.resolvingSymlinksInPath().path }

    var totalBytes: Int { lock.lock(); defer { lock.unlock() }; return bytes.values.reduce(0, +) }

    func bytes(of package: URL) -> Int { lock.lock(); defer { lock.unlock() }; return bytes[Self.key(package)] ?? 0 }

    func record(package: URL, bytes count: Int) {
        lock.lock(); defer { lock.unlock() }
        bytes[Self.key(package)] = count > 0 ? count : nil
    }

    func replace(_ all: [String: Int]) {
        lock.lock(); defer { lock.unlock() }
        bytes = all
    }

    /// The bytes `package`'s preview may take: the one limit for its volume, less what every other holder and every
    /// other package's preview keeps. Zero when the volume cannot say or is below the reserve.
    func room(for package: URL) -> Int {
        guard let limit = BakeDiskLimit.sharedLimit(at: package) else { return 0 }
        let others = DiskLedger.shared.heldBytes(excluding: self) + totalBytes - bytes(of: package)
        return max(0, limit - others)
    }
}
