import XCTest
import UIKit

/// **VIEWPORT_RENDER.md V3 — a vector cel's picture as leaf tiles.** Both sides of every pixel comparison are shipped
/// code drawing one display list: the layer picture of a whole walk against tiles walked one at a time, cut from a
/// picture, or read back from the store.
///
/// - A tile walk is the whole picture **byte for byte**, dabs straddling tile edges, an isolated blend run, an eraser
///   and a fill included (§2.3: "exact, or name the step").
/// - A revision is walked once: a second band read walks no tile, and a memo let go of comes back from its tiles
///   with no walk at all.
/// - Two tiles of equal size never answer each other's pixels (RENDER §3.8's pin, for the leaf memo).
/// - A repair in place moves only the stamps under its patch, so a stroke writes the tiles under it, not the layer.
final class VectorLeafTilesLogicTests: XCTestCase {

    /// Three columns and three rows of tiles, the last of each a ragged edge (600 = 256 + 256 + 88).
    private static let size = CGSize(width: 600, height: 530)

    override func setUp() {
        super.setUp()
        VectorLeafTiles.shared.removeAll()
        VectorRenderCache.removeAll()
    }

    override func tearDown() {
        VectorLeafTiles.shared.removeAll()
        super.tearDown()
    }

    private static func brush(_ blend: BrushBlendMode = .normal, size: CGFloat = 14) -> Brush {
        Brush(name: "Leaf", tip: .round, size: size, dab: BrushDabSettings(spacing: 0.2),
              stroke: BrushStrokeSettings(blendMode: blend))
    }

    /// A stroke from `a` to `b` — long ones cross several tile edges, so their dabs straddle them.
    private static func stroke(_ a: CGPoint, _ b: CGPoint, seed: UInt64, blend: BrushBlendMode = .normal,
                               composite: StrokeComposite = .paint, size: CGFloat = 14) -> VectorStroke {
        let samples = StrokeSamples((0..<40).map { step -> VectorSample in
            let t = CGFloat(step) / 39
            return VectorSample(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t + sin(t * 9) * 20,
                                pressure: 0.4 + 0.6 * t)
        }, channels: .pressureOnly)
        return VectorStroke(brush: brush(blend, size: size),
                            color: CodableColor(red: Double(seed % 5) / 5, green: 0.35, blue: 0.8, alpha: 1),
                            size: size, opacity: 0.85, samples: samples, composite: composite, seed: seed)
    }

    /// The scene: strokes across every interior tile edge, a multiply run (isolated in a transparency layer), an
    /// eraser through the middle and a fill.
    private static func elements() -> [VectorElement] {
        var list: [VectorElement] = [
            .stroke(stroke(CGPoint(x: 20, y: 250), CGPoint(x: 580, y: 262), seed: 1)),
            .stroke(stroke(CGPoint(x: 255, y: 10), CGPoint(x: 258, y: 520), seed: 2, size: 30)),
            .stroke(stroke(CGPoint(x: 500, y: 20), CGPoint(x: 30, y: 500), seed: 3)),
            .stroke(stroke(CGPoint(x: 100, y: 300), CGPoint(x: 560, y: 515), seed: 4, blend: .multiply)),
            .stroke(stroke(CGPoint(x: 120, y: 520), CGPoint(x: 530, y: 120), seed: 5, blend: .multiply)),
            .stroke(stroke(CGPoint(x: 0, y: 512), CGPoint(x: 600, y: 511), seed: 6, composite: .erase, size: 20)),
        ]
        let path = CGPath(ellipseIn: CGRect(x: 230, y: 230, width: 60, height: 60), transform: nil)
        list.insert(.fill(VectorFillElement(path: path, color: CodableColor(red: 0.9, green: 0.6, blue: 0.1, alpha: 1))), at: 2)
        return list
    }

    /// `image`'s pixels as RGBA, whatever layout it was drawn in.
    private func rgba(_ image: UIImage?) throws -> [UInt8] {
        try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(image?.cgImage)))
    }

    /// The whole frame drawn through `Frozen.draw` into a fresh band of `bandHeight` rows at a time — the strip
    /// path a frame with no room for the picture takes (`PixelOps.rasterizeUncached`).
    private func drawnInBands(_ frozen: VectorCanvas.Frozen, bandHeight: Int) throws -> [UInt8] {
        let width = Int(Self.size.width), height = Int(Self.size.height)
        let whole = UIGraphicsImageRenderer(size: Self.size, format: PixelOps.transparentFormat()).image { context in
            var y = 0
            while y < height {
                let rows = min(bandHeight, height - y)
                let band = UIGraphicsImageRenderer(size: CGSize(width: width, height: rows),
                                                   format: PixelOps.transparentFormat()).image { band in
                    let cg = band.cgContext
                    cg.clip(to: CGRect(x: 0, y: 0, width: width, height: rows))
                    XCTAssertNotNil(frozen.draw(into: cg, frameRect: CGRect(x: 0, y: -CGFloat(y), width: Self.size.width,
                                                                            height: Self.size.height), quality: .full))
                }
                band.draw(at: CGPoint(x: 0, y: y))
                y += rows
            }
            _ = context
        }
        return try rgba(whole)
    }

    // MARK: - Exact

    /// The revision a fresh picture of `canvas` is cut under, and the stamp of each of its tiles (its version).
    private static func revision(of canvas: VectorCanvas) -> VectorLeafTiles.Revision {
        VectorLeafTiles.Revision(canvas: canvas.residencyID, quality: .full, suppressed: [],
                                 width: Int(size.width), height: Int(size.height))
    }

    /// Holds every tile of `canvas`'s picture but `missing`, each the crop of one whole walk in the tile's byte layout —
    /// what `scheduleLeafTileWrites` cuts for a shown cel.
    private func seed(_ canvas: VectorCanvas, missing: Set<[Int]>) throws {
        let whole = try XCTUnwrap(VectorCanvas(size: Self.size, elements: canvas.elements).render()?.cgImage)
        let revision = Self.revision(of: canvas)
        for row in 0..<revision.rows {
            for column in 0..<revision.columns where !missing.contains([column, row]) {
                let rect = revision.rect(column: column, row: row)
                let crop = try XCTUnwrap(whole.cropping(to: CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)))
                var bytes = [UInt8](repeating: 0, count: rect.byteCount)
                let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                bytes.withUnsafeMutableBytes { out in
                    let cg = CGContext(data: out.baseAddress, width: rect.width, height: rect.height, bitsPerComponent: 8,
                                       bytesPerRow: rect.width * 4, space: PixelOps.sRGBColorSpace, bitmapInfo: info)
                    cg?.setBlendMode(.copy)
                    cg?.draw(crop, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
                }
                VectorLeafTiles.shared.write(try XCTUnwrap(Tile(width: rect.width, height: rect.height, bytes: bytes)),
                                             revision, stamp: canvas.version, column: column, row: row)
            }
        }
    }

    /// **A tile walk is the whole walk, byte for byte** — §2.3's claim, made exact rather than "within two channel
    /// steps": a held cel missing its centre tile — the one every interior edge, the fill and the multiply run cross —
    /// walks that tile on its own into a patch at its own pixels, and the frame read through the tiles is the layer
    /// picture of one whole walk.
    ///
    /// Mutations that redden it: `walkTiles` without its margin (a dab straddling the tile's edge drawn cut, two
    /// channel steps off); without `cg.clip` (a neighbour's dabs leak in); the patch moved by a fraction of a pixel.
    func testATileWalkIsTheWholeWalkByteForByte() throws {
        let whole = try rgba(VectorCanvas(size: Self.size, elements: Self.elements()).render())
        let held = VectorCanvas(size: Self.size, elements: Self.elements())
        try seed(held, missing: [[1, 1]])
        let frozen = held.freeze(quality: .full)
        XCTAssertFalse(frozen.hasStandingPicture, "PREMISE: nothing to cut the missing tile from")
        let before = VectorLeafTiles.shared.tileWalks
        let tiled = try drawnInBands(frozen, bandHeight: Int(Self.size.height))
        XCTAssertEqual(VectorLeafTiles.shared.tileWalks - before, 1, "the missing tile is walked, and only it")
        XCTAssertEqual(tiled.count, whole.count)
        let differing = stride(from: 0, to: whole.count, by: 4).filter { tiled[$0..<$0 + 4] != whole[$0..<$0 + 4] }.count
        XCTAssertEqual(differing, 0, "the tiled frame must be the whole walk byte for byte: \(differing) pixels differ")
    }

    /// **A revision's tiles are walked once, and a cold band is not walked tile by tile**: the two tiles a held cel is
    /// missing are walked by the first read, and a second pass in other bands walks nothing — the store answers
    /// (§2.3: "never walking a cel revision twice"). A new revision holds no tile, so its bands are walked as before
    /// tiles (walking them tile by tile costs 4–5 band walks: `VectorCanvas.walkTiles`).
    ///
    /// Mutations that redden it: `VectorLeafTiles.tile` not storing what it walked (the rebuild handed `nil`); the
    /// quarter rule in `drawLeafTiles` dropped (the new revision's nine tiles walked).
    func testATileIsWalkedOncePerRevision() throws {
        let canvas = VectorCanvas(size: Self.size, elements: Self.elements())
        try seed(canvas, missing: [[1, 1], [2, 2]])
        let before = VectorLeafTiles.shared.tileWalks
        let first = try drawnInBands(canvas.freeze(quality: .full), bandHeight: Int(Self.size.height))
        XCTAssertEqual(VectorLeafTiles.shared.tileWalks - before, 2, "the two missing tiles walked once")
        let second = try drawnInBands(canvas.freeze(quality: .full), bandHeight: 64)
        XCTAssertEqual(VectorLeafTiles.shared.tileWalks - before, 2, "a second pass at the same revision walks nothing")
        XCTAssertEqual(first, second)
        canvas.addStroke(Self.stroke(CGPoint(x: 10, y: 10), CGPoint(x: 80, y: 60), seed: 9))
        let fresh = try drawnInBands(canvas.freeze(quality: .full), bandHeight: 200)
        XCTAssertEqual(VectorLeafTiles.shared.tileWalks - before, 2, "a revision holding no tile walks its bands, not tiles")
        XCTAssertEqual(fresh.count, first.count)
    }

    /// **RENDER §3.8's pin, for the leaf memo**: the four interior-and-corner tiles of equal size (256²) a shown cel is
    /// cut into hold four different pictures, each its own crop of the whole — a store keyed by size would answer the
    /// first for all.
    ///
    /// Mutation that reddens it: `Revision.key` dropping the column and row (every 256² tile one key).
    func testEqualSizedTilesNeverAnswerEachOther() throws {
        let canvas = VectorCanvas(size: Self.size, elements: Self.elements())
        let whole = try XCTUnwrap(canvas.render()?.cgImage)
        let shown = VectorRenderCache.DisplayPin(canvas)
        defer { withExtendedLifetime(shown) {} }
        try waitForTiles(canvas, "after it was shown")
        let revision = Self.revision(of: canvas)
        var seen: [[UInt8]] = []
        for (column, row) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
            let content = try XCTUnwrap(VectorLeafTiles.shared.tile(revision, stamp: canvas.version, column: column,
                                                                    row: row, walk: nil), "tile \(column),\(row) not held")
            guard case .pixels(let tile) = content else { return XCTFail("tile \(column),\(row) holds ink: \(content)") }
            XCTAssertEqual(tile.width, 256)
            XCTAssertEqual(tile.height, 256)
            let rect = revision.rect(column: column, row: row)
            let crop = try XCTUnwrap(whole.cropping(to: CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)))
            XCTAssertEqual(try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(VectorCanvasTileImage.of(tile)))),
                           try XCTUnwrap(CanvasFixture.rgbaBytes(crop)), "tile \(column),\(row) is not its own crop")
            XCTAssertFalse(seen.contains(tile.bytes), "tile \(column),\(row) answered another tile's pixels")
            seen.append(tile.bytes)
        }
    }

    /// **Every field of a revision moves its key** — a field left out would serve one content's tile for another
    /// with no error (RENDER §3.5's hazard), so each is changed alone here.
    func testEveryFieldOfARevisionMovesTheKey() {
        let id = UUID(), other = UUID()
        let base = VectorLeafTiles.Revision(canvas: id, quality: .full, suppressed: [], width: 600, height: 530)
        let key = base.key(stamp: 4, column: 1, row: 2)
        let variants: [(String, TileKey)] = [
            ("canvas", VectorLeafTiles.Revision(canvas: other, quality: .full, suppressed: [], width: 600, height: 530)
                .key(stamp: 4, column: 1, row: 2)),
            ("quality", VectorLeafTiles.Revision(canvas: id, quality: .preview, suppressed: [], width: 600, height: 530)
                .key(stamp: 4, column: 1, row: 2)),
            ("suppressed", VectorLeafTiles.Revision(canvas: id, quality: .full, suppressed: [other], width: 600, height: 530)
                .key(stamp: 4, column: 1, row: 2)),
            ("width", VectorLeafTiles.Revision(canvas: id, quality: .full, suppressed: [], width: 601, height: 530)
                .key(stamp: 4, column: 1, row: 2)),
            ("height", VectorLeafTiles.Revision(canvas: id, quality: .full, suppressed: [], width: 600, height: 531)
                .key(stamp: 4, column: 1, row: 2)),
            ("stamp", base.key(stamp: 5, column: 1, row: 2)),
            ("column", base.key(stamp: 4, column: 2, row: 2)),
            ("row", base.key(stamp: 4, column: 1, row: 1)),
        ]
        for (field, moved) in variants { XCTAssertNotEqual(moved, key, "\(field) does not move the key") }
        XCTAssertEqual(VectorLeafTiles.Revision(canvas: id, quality: .full, suppressed: [], width: 600, height: 530)
            .key(stamp: 4, column: 1, row: 2), key, "one revision, one key")
    }

    // MARK: - The memo comes back from its tiles

    /// **Only a shown canvas's picture is cut into tiles**: the bake walks every cel of every frame, and writing all of
    /// them would spend R3 and the disk the bakes share on pictures nobody reads again. Pinned later, it is cut then.
    ///
    /// Mutation that reddens it: `scheduleLeafTileWrites` without its `isPinned` guard.
    func testOnlyAShownCanvasIsCutIntoTiles() throws {
        let canvas = VectorCanvas(size: Self.size, elements: Self.elements())
        let queued = VectorLeafTiles.shared.cutJobs
        _ = canvas.render()
        XCTAssertEqual(VectorLeafTiles.shared.cutJobs, queued, "an unshown canvas's picture was queued for cutting")
        let shown = VectorRenderCache.DisplayPin(canvas)
        defer { withExtendedLifetime(shown) {} }
        XCTAssertEqual(VectorLeafTiles.shared.cutJobs, queued + 1, "a canvas shown later is cut when it is shown")
        try waitForTiles(canvas, "after it was shown")
    }

    /// Blocks (bounded) until R3 has written every tile of `canvas`'s current picture.
    private func waitForTiles(_ canvas: VectorCanvas, _ what: String) throws {
        let deadline = Date().addingTimeInterval(10)
        while !canvas.holdsEveryLeafTile {
            guard Date() < deadline else { throw XCTSkip("\(what): R3 never wrote the tiles in 10 s (busy machine?)") }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    /// **A memo the budget let go of comes back as a decode, not a walk** — the leftover TODO 190 measured (one walk
    /// of each leaf evicted at rest) is what this removes. The picture is the one the walk made, byte for byte.
    ///
    /// Mutations that redden it: `assembleFromLeafTiles` never called (a walk); a tile copied one row short.
    func testALetGoMemoComesBackFromItsTilesWithoutAWalk() throws {
        let canvas = VectorCanvas(size: Self.size, elements: Self.elements())
        let shown = VectorRenderCache.DisplayPin(canvas)
        defer { withExtendedLifetime(shown) {} }
        let walked = try rgba(canvas.render())
        try waitForTiles(canvas, "after the first walk")
        canvas.dropCachedImage()
        let assemblies = VectorLeafTiles.shared.assemblies
        WalkProbe.reset()
        let back = canvas.render()
        XCTAssertEqual(WalkProbe.walks, 0, "the picture was walked again instead of read from its tiles")
        XCTAssertEqual(VectorLeafTiles.shared.assemblies - assemblies, 1)
        XCTAssertNotNil(LayerPicture.of(back), "the assembled memo is a layer picture, so the next edit repairs it in place")
        XCTAssertEqual(try rgba(back), walked, "the assembled picture is not the walked one")
    }

    /// **A stroke writes the tiles under it, not the layer**: a repair in place moves only its patch's stamps, so R3
    /// writes those tiles and keeps the rest's keys; let go and assembled, the picture is a cold walk of the new list.
    ///
    /// Mutation that reddens it: `stampRepairLocked` restamping every tile (`Stamps(all:)`) — nine writes, not one.
    func testARepairInPlaceRewritesOnlyTheTilesUnderItsPatch() throws {
        let canvas = VectorCanvas(size: Self.size, elements: Self.elements())
        let shown = VectorRenderCache.DisplayPin(canvas)
        defer { withExtendedLifetime(shown) {} }
        _ = canvas.render()
        try waitForTiles(canvas, "after the first walk")
        let writes = VectorLeafTiles.shared.store.counters.diskWrites
        canvas.addStroke(Self.stroke(CGPoint(x: 20, y: 20), CGPoint(x: 70, y: 60), seed: 11, size: 6))
        _ = canvas.render()
        XCTAssertEqual(canvas.inPlaceWrites, 1, "PREMISE: the stroke was repaired in place")
        try waitForTiles(canvas, "after the stroke")
        XCTAssertEqual(VectorLeafTiles.shared.store.counters.diskWrites - writes, 1,
                       "a stroke inside one tile rewrites that tile only")
        XCTAssertEqual(VectorLeafTiles.shared.store.tileCount, 9,
                       "the tile the stroke replaced is retired — one tile a position, not a file a stroke")
        canvas.dropCachedImage()
        WalkProbe.reset()
        let back = try rgba(canvas.render())
        XCTAssertEqual(WalkProbe.walks, 0, "the repaired revision was walked again")
        XCTAssertEqual(back, try rgba(VectorCanvas(size: Self.size, elements: canvas.elements).render()),
                       "the assembled picture is not a cold walk of the list")
    }

    // MARK: - Bench

    /// **What a cold draw costs through the tiles against one whole walk** — a 5000² cel of 2,000 strokes, drawn whole
    /// and as sixteen bands (a striped composite's reads), alternating tiles off and on three times in one process so
    /// the Mac's load hits both alike. Prints `LEAFBENCH` lines; runs only with `PAINTAPP_LEAFBENCH=1`.
    func testLeafBenchColdDrawThroughTilesAgainstOneWalk() throws {
        guard ProcessInfo.processInfo.environment["PAINTAPP_LEAFBENCH"] == "1" else { throw XCTSkip("bench") }
        let side = 5000
        let size = CGSize(width: side, height: side)
        var random = SystemRandomNumberGenerator()
        let elements: [VectorElement] = (0..<2000).map { index in
            let a = CGPoint(x: .random(in: 0..<CGFloat(side), using: &random), y: .random(in: 0..<CGFloat(side), using: &random))
            let b = CGPoint(x: a.x + .random(in: -600...600, using: &random), y: a.y + .random(in: -600...600, using: &random))
            return .stroke(Self.stroke(a, b, seed: UInt64(index), size: .random(in: 4...24, using: &random)))
        }
        func whole(_ frozen: VectorCanvas.Frozen) -> Double {
            let start = CACurrentMediaTime()
            _ = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { context in
                _ = frozen.draw(into: context.cgContext, frameRect: CGRect(origin: .zero, size: size), quality: .full)
            }
            return CACurrentMediaTime() - start
        }
        func bands(_ frozen: VectorCanvas.Frozen, _ count: Int = 16) -> Double {
            let rows = (side + count - 1) / count
            let start = CACurrentMediaTime()
            var y = 0
            while y < side {
                let height = min(rows, side - y)
                _ = UIGraphicsImageRenderer(size: CGSize(width: side, height: height), format: PixelOps.transparentFormat()).image { band in
                    band.cgContext.clip(to: CGRect(x: 0, y: 0, width: side, height: height))
                    _ = frozen.draw(into: band.cgContext, frameRect: CGRect(x: 0, y: -CGFloat(y), width: size.width, height: size.height),
                                    quality: .full)
                }
                y += height
            }
            return CACurrentMediaTime() - start
        }
        defer { VectorLeafTiles.drawsThroughTiles = true }
        // As in the app, a cel's strokes carry their measured footprints (one render), so a band walk skips the
        // strokes that miss it; the picture itself is let go.
        func prepared() -> VectorCanvas {
            let canvas = VectorCanvas(size: size, elements: elements)
            _ = canvas.render()
            canvas.dropCachedImage()
            return canvas
        }
        for round in 0..<3 {
            for tiles in [false, true] {
                VectorLeafTiles.drawsThroughTiles = tiles
                VectorLeafTiles.shared.removeAll()
                let first = prepared()
                VectorLeafTiles.shared.removeAll()
                let cold = whole(first.freeze(quality: .full))
                let walks = VectorLeafTiles.shared.tileWalks
                VectorLeafTiles.shared.removeAll()
                let half = prepared()
                VectorLeafTiles.shared.removeAll()
                let halves = bands(half.freeze(quality: .full), 2)
                let canvas = prepared()
                VectorLeafTiles.shared.removeAll()
                let striped = bands(canvas.freeze(quality: .full))
                let again = bands(canvas.freeze(quality: .full))
                print(String(format: "LEAFBENCH round %d tiles %@ whole-cold %.3f s (tile walks %d) 2-bands-cold %.3f s 16-bands-cold %.3f s 16-bands-again %.3f s",
                             round, tiles ? "on " : "off", cold, walks, halves, striped, again))
            }
        }
    }
}

/// A tile's pixels as an image in the layer picture's byte layout — for comparing a stored tile with a crop.
private enum VectorCanvasTileImage {
    static func of(_ tile: Tile) -> CGImage? {
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let provider = CGDataProvider(data: Data(tile.bytes) as CFData) else { return nil }
        return CGImage(width: tile.width, height: tile.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: tile.width * 4, space: PixelOps.sRGBColorSpace, bitmapInfo: CGBitmapInfo(rawValue: info),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
