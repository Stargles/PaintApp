import XCTest
import UIKit

/// **Every reader of a canvas-sized picture asks for rect R at level ℓ** — VIEWPORT_RENDER.md §2.2, step V2.
///
/// Two halves. The adapter (`ImagePictureSource`) answers today's picture whole, copying nothing, and keeps
/// `LayerPicture`'s fence. And the readers place what they are handed by the region: a stand-in for a tiled
/// source (`CroppingSource`, which answers only the asked rectangle, as assembled tiles will) draws the same
/// bytes through every reader as the whole picture does — what lets V3 and V5 back the protocol with tiles
/// without touching a reader again. Plus TODO 9 (d): bakes and tile stores share one disk limit.
final class PictureSourceLogicTests: XCTestCase {

    // MARK: - Fixtures

    /// A tiled source's stand-in: the asked rectangle and nothing more, at level 0, cut on the asked level's
    /// blocks (a tile of level ℓ covers whole 2^ℓ blocks of level 0). Records what it was asked.
    private final class CroppingSource: PictureSource {
        let image: CGImage
        private(set) var asked: [(rect: PixelRect, level: Int)] = []
        init(_ image: CGImage) { self.image = image }
        var width: Int { image.width }
        var height: Int { image.height }
        func read<T>(_ rect: PixelRect, level: Int, _ body: (PictureRegion) -> T) -> T? {
            asked.append((rect, level))
            let side = 1 << level
            let x0 = max(0, rect.x * side), y0 = max(0, rect.y * side)
            let x1 = min(width, (rect.x + rect.width) * side), y1 = min(height, (rect.y + rect.height) * side)
            guard x1 > x0, y1 > y0,
                  let crop = image.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)) else { return nil }
            return body(PictureRegion(image: crop, level: 0, rect: PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)))
        }
    }

    /// Noise with an alpha ramp, odd-sized: every pixel differs from its neighbours, so a region placed a pixel
    /// off, or a box level cut off its blocks, cannot draw the same bytes.
    private static func noisePicture(width: Int, height: Int, seed: UInt64 = 7) -> CGImage {
        var state = seed
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for pixel in 0..<(width * height) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let alpha = UInt8(truncatingIfNeeded: 40 + (pixel % 211))
            for channel in 0..<3 {
                let value = UInt8(truncatingIfNeeded: state >> (8 * UInt64(channel) + 16))
                bytes[pixel * 4 + channel] = UInt8(Int(value) * Int(alpha) / 255)
            }
            bytes[pixel * 4 + 3] = alpha
        }
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: PixelOps.sRGBColorSpace, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    /// A window's draw of `source` into a surface like `WindowSurfaceView`'s (BGRA, top-left origin).
    static func surface(_ window: BakedFrameWindow, _ source: PictureSource, canvas: CGSize,
                                backdrop: UIColor? = nil, clip: PictureSource? = nil) -> [UInt8] {
        let width = Int(window.window.width), height = Int(window.window.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let cg = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: width * 4, space: PixelOps.sRGBColorSpace, bitmapInfo: info) else { return }
            cg.translateBy(x: 0, y: CGFloat(height))
            cg.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(cg)
            window.draw(source, canvasSize: canvas, backdrop: backdrop, clip: clip, in: cg)
            UIGraphicsPopContext()
        }
        return bytes
    }

    // MARK: - The adapter

    /// **Today's picture is answered whole, at level 0, and is the same image** — so asking costs no copy,
    /// cut or reduction (SCHEDULER.md rule 2), whatever rectangle and level are asked.
    func testAnImageSourceAnswersEveryReadWithItsWholePictureAndCopiesNothing() throws {
        let image = Self.noisePicture(width: 523, height: 517)
        let source = ImagePictureSource(image)
        for (rect, level) in [(PixelRect(x: 3, y: 9, width: 20, height: 7), 0), (PixelRect(x: 30, y: 2, width: 5, height: 50), 2),
                              (source.whole(at: 3), 3)] {
            let region = try XCTUnwrap(source.read(rect, level: level) { $0 })
            XCTAssertTrue(region.image === image, "the picture itself, not a copy")
            XCTAssertEqual(region.level, 0)
            XCTAssertEqual(region.rect, PixelRect(x: 0, y: 0, width: 523, height: 517))
            XCTAssertTrue(region.isWhole(of: source))
            XCTAssertEqual(region.levelsLeft(toReach: level), level, "the reader reduces what the source did not")
        }
    }

    /// **A read of nothing on the picture runs nothing** — a window panned off the canvas draws no picture.
    func testAReadOffThePictureRunsNothing() {
        let source = ImagePictureSource(Self.noisePicture(width: 64, height: 40))
        var ran = 0
        for (rect, level) in [(PixelRect(x: 64, y: 0, width: 5, height: 5), 0), (PixelRect(x: 0, y: 40, width: 5, height: 5), 0),
                              (PixelRect(x: -9, y: 0, width: 9, height: 5), 0), (PixelRect(x: 16, y: 0, width: 4, height: 4), 2),
                              (PixelRect(x: 0, y: 0, width: 0, height: 5), 0)] {
            XCTAssertNil(source.read(rect, level: level) { _ in ran += 1 }, "\(rect) at \(level)")
        }
        XCTAssertEqual(ran, 0)
        XCTAssertNotNil(source.read(PixelRect(x: 15, y: 9, width: 4, height: 4), level: 2) { _ in ran += 1 },
                        "level 2 is 16×10: its last pixel is on the picture")
        XCTAssertEqual(ran, 1)
    }

    /// **A layer's picture is read under its fence, and only while it shows what it showed when handed out** —
    /// what `CanvasPictureView` did by hand: a draw that finds the picture repaired since presents nothing.
    func testAWhileCurrentReadHoldsTheFenceAndRefusesAPictureWrittenSince() throws {
        let picture = try XCTUnwrap(LayerPicture.draw(size: CGSize(width: 32, height: 32)) { cg in
            cg.setFillColor(UIColor.red.cgColor); cg.fill(CGRect(x: 0, y: 0, width: 32, height: 32)); return true
        })
        let handed = picture.image
        let source = try XCTUnwrap(ImagePictureSource(whileCurrent: handed))
        let plain = ImagePictureSource(try XCTUnwrap(handed.cgImage))
        XCTAssertEqual(source.read(source.whole, level: 0) { _ in picture.readersInFlight }, 1, "the fence is held across the read")
        XCTAssertEqual(plain.read(plain.whole, level: 0) { _ in picture.readersInFlight }, 0, "a plain read holds none of its own")

        let patch = try XCTUnwrap(PixelPatch(rect: PixelRect(x: 0, y: 0, width: 4, height: 4), scale: 1))
        XCTAssertTrue(picture.exclusively(timeout: 1) { picture.write(patch) })
        _ = picture.revise()
        var ran = false
        XCTAssertNil(source.read(source.whole, level: 0) { _ in ran = true }, "a picture written since is not read")
        XCTAssertFalse(ran)
        XCTAssertNotNil(plain.read(plain.whole, level: 0) { _ in true }, "a plain read is not refused")
        let fresh = try XCTUnwrap(ImagePictureSource(whileCurrent: picture.image))
        XCTAssertNotNil(fresh.read(fresh.whole, level: 0) { _ in true }, "the new revision's wrapper reads")
    }

    // MARK: - Levels and places

    /// **One pyramid**: a level's size is `TilePyramid`'s, which is `CanvasFilter`'s box levels' (ceil halvings).
    func testLevelSizesAreTheTilePyramids() {
        let source = ImagePictureSource(Self.noisePicture(width: 523, height: 517))
        let pyramid = TilePyramid(width: 523, height: 517, screenWidth: 8, screenHeight: 8)
        for level in 0...6 {
            XCTAssertTrue(source.size(of: level) == pyramid.size(of: level), "level \(level)")
        }
        XCTAssertTrue(source.size(of: 1) == (262, 259))
    }

    /// **A region is put where its pixels lie** — a level-2 region of a 523×517 picture laid over a canvas twice
    /// its size, and level-0 pixels mapped into the region's own.
    func testARegionIsPlacedWhereItsPixelsLie() {
        let source = ImagePictureSource(Self.noisePicture(width: 523, height: 517))
        let region = PictureRegion(image: source.image, level: 2, rect: PixelRect(x: 3, y: 5, width: 4, height: 6))
        let placed = region.placement(in: CGRect(x: 10, y: 20, width: 1046, height: 1034), of: source)
        XCTAssertEqual(placed, CGRect(x: 10 + 3 * 4 * 2, y: 20 + 5 * 4 * 2, width: 4 * 4 * 2, height: 6 * 4 * 2))
        let corner = CGPoint(x: 12, y: 20).applying(region.fromLevelZero)
        XCTAssertEqual(corner.x, 0, accuracy: 1e-9); XCTAssertEqual(corner.y, 0, accuracy: 1e-9)
        let far = CGPoint(x: 28, y: 44).applying(region.fromLevelZero)
        XCTAssertEqual(far.x, 4, accuracy: 1e-9); XCTAssertEqual(far.y, 6, accuracy: 1e-9)
        XCTAssertFalse(region.isWhole(of: source))
        XCTAssertEqual(source.pixelRect(of: CGRect(x: 100.5, y: 0, width: 10, height: 1034), in: CGSize(width: 1046, height: 1034)),
                       PixelRect(x: 50, y: 0, width: 6, height: 517), "a canvas rect is the whole pixels it touches")
    }

    // MARK: - The readers, from a region of the picture

    /// **A rectangle's bytes and alpha are the whole picture's there** — the mask's, the fill's and the
    /// eyedropper's read — from the whole picture placed off the rectangle and from the rectangle alone.
    func testARectsBytesAndAlphaAreTheWholePicturesBytesThere() throws {
        let image = Self.noisePicture(width: 97, height: 61)
        let whole = try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(image, width: 97, height: 61))
        CoreGraphicsCompositor.alphaBandLimit = 97 * 4 * 5   // several bands
        defer { CoreGraphicsCompositor.alphaBandLimit = 4 << 20 }
        for rect in [PixelRect(x: 13, y: 7, width: 30, height: 19), PixelRect(x: 96, y: 60, width: 1, height: 1),
                     PixelRect(x: 0, y: 0, width: 97, height: 61)] {
            var expected: [UInt8] = []
            for row in rect.y..<(rect.y + rect.height) {
                expected += whole[(row * 97 + rect.x) * 4..<(row * 97 + rect.x + rect.width) * 4]
            }
            for source in [ImagePictureSource(image) as PictureSource, CroppingSource(image)] {
                XCTAssertEqual(source.premultipliedBytes(rect), expected, "\(type(of: source)) \(rect)")
                XCTAssertEqual(source.premultipliedAlpha(rect), stride(from: 3, to: expected.count, by: 4).map { expected[$0] },
                               "\(type(of: source)) alpha \(rect)")
            }
        }
    }

    /// **The window asks for what it shows and draws it exactly as from the whole picture** — shrinking at
    /// levels 1 and 3, magnifying, turned, over a backdrop, and cut by an onion clip. A tiled source handed only
    /// that part draws the same surface byte for byte.
    func testTheWindowDrawsTheSameSurfaceFromItsPartAsFromTheWholePicture() throws {
        let canvas = CGSize(width: 523, height: 517)
        let image = Self.noisePicture(width: 1046, height: 1034)          // 2 pixels a canvas point
        let clip = Self.noisePicture(width: 262, height: 259, seed: 3)    // the onion's, below canvas resolution
        let cases: [(String, CGFloat, CGFloat, CGPoint)] = [
            ("shrunk to level 1", 0.5, 0, CGPoint(x: 20, y: -30)), ("shrunk to level 3, half off the window", 0.11, 0, CGPoint(x: -30, y: -25)),
            ("magnified, panned", 3, 0, CGPoint(x: -400, y: -700)), ("turned", 0.6, .pi / 7, CGPoint(x: 200, y: -50))]
        for (name, zoom, angle, pan) in cases {
            let toCanvas = CGAffineTransform(translationX: pan.x, y: pan.y).rotated(by: angle).scaledBy(x: zoom, y: zoom).inverted()
            let window = try XCTUnwrap(BakedFrameWindow(hostSize: CGSize(width: 300, height: 200), screenScale: 1,
                                                        hostToCanvas: toCanvas))
            for (withClip, backdrop) in [(false, UIColor?.none), (true, UIColor?.none), (false, UIColor.gray)] {
                let cropping = CroppingSource(image), clipCropping = CroppingSource(clip)
                let expected = Self.surface(window, ImagePictureSource(image), canvas: canvas, backdrop: backdrop,
                                            clip: withClip ? ImagePictureSource(clip) : nil)
                let drawn = Self.surface(window, cropping, canvas: canvas, backdrop: backdrop,
                                         clip: withClip ? clipCropping : nil)
                XCTAssertGreaterThan(expected.filter { $0 != 0 }.count, 1000, "PREMISE \(name): the window shows the picture")
                XCTAssertTrue(drawn == expected, "\(name), clip \(withClip), backdrop \(backdrop != nil): the window's part draws the whole picture's surface")
                let read = try XCTUnwrap(cropping.asked.first)
                XCTAssertLessThan(read.rect.width * read.rect.height, cropping.size(of: read.level).width * cropping.size(of: read.level).height,
                                  "\(name): the window asks for its part, not the whole picture")
            }
        }
    }

    /// Visible detail includes the filter's border at a file seam, the last three columns of a
    /// ragged tile, the far corner through a fractional turn, and the pinch hysteresis band.
    func testBakedWindowAtFractionalAnglesAndClippedEdgesMatchesEveryWholeFrameByte() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FrameBakeStore(root: root, byteCeiling: 32 << 20)
        let key = FrameBakeKey(rawDigest: Data(repeating: 107, count: 32))
        let canvas = CGSize(width: 1539, height: 1175)
        guard case .success = store.store(Self.noisePicture(width: 1539, height: 1175), for: key) else {
            return XCTFail("write the odd-width bake")
        }
        let whole = ImagePictureSource(try XCTUnwrap(store.loadDecoded(key)?.makeImage()))
        for (x, y, turn, zoom) in [(399.25, 475.5, 0.0, 1.11), (1250.75, 925.25, 0.19, 1.121),
                                    (1069.33, 945.2, 0.452, 0.72), (501.5, 438.75, -0.13, 2.18),
                                    (1499.3, 1172.5, -0.26, 0.53)] {
            let transform = CGAffineTransform(translationX: x, y: y).rotated(by: turn).scaledBy(x: zoom, y: zoom)
            let window = try XCTUnwrap(BakedFrameWindow(hostSize: CGSize(width: 288, height: 195),
                                                        screenScale: 1, hostToCanvas: transform))
            let expected = Self.surface(window, whole, canvas: canvas, backdrop: .gray)
            let partial = CroppingSource(whole.image)
            let drawn = Self.surface(window, partial, canvas: canvas, backdrop: .gray)
            XCTAssertTrue(expected.contains { $0 != 0 }, "the whole draw must cover part of this window")
            // A magnified, turned picture is CoreGraphics' nearest pixel, and a crop's own arithmetic can round a sample
            // that falls on the border of two source pixels to the other one, or the frame's soft outermost pixel by a
            // level. Nothing else may differ: a region placed anywhere but where it lies changes pixels off the borders.
            let toWhole = window.toSource(of: PictureRegion(image: whole.image, level: 0, rect: whole.whole), of: whole, canvasSize: canvas)
            for pixel in Set(drawn.indices.filter { drawn[$0] != expected[$0] }.map { $0 / 4 }) {
                let at = CGPoint(x: Double(pixel % 288) + 0.5, y: Double(pixel / 288) + 0.5).applying(toWhole)
                let bytes = (pixel * 4)..<(pixel * 4 + 4)
                let onABorder = min(abs(at.x - at.x.rounded()), abs(at.y - at.y.rounded())) < 1e-4
                let onTheRim = min(at.x, at.y, canvas.width - at.x, canvas.height - at.y) < 1
                    && zip(drawn[bytes], expected[bytes]).allSatisfy { abs(Int($0) - Int($1)) <= 1 }
                XCTAssertTrue(onABorder || onTheRim, "at \(transform), the pixel from \(at) is \(drawn[bytes]), not \(expected[bytes])")
            }
            XCTAssertLessThan(try XCTUnwrap(partial.asked.first).rect.byteCount, whole.whole.byteCount)
        }
    }

    /// **A strip draws its band from the band alone** (RENDER §3.8, `PixelOps.drawPicture`): a strip of a
    /// frame asks the cel's picture for the strip's rows and draws what the whole picture drew there.
    func testAStripsBandIsDrawnFromTheBandAlone() throws {
        let image = Self.noisePicture(width: 120, height: 90)
        let strip = CGRect(x: 0, y: 0, width: 120, height: 25)
        let content = CGRect(x: 0, y: -40, width: 120, height: 90)    // the frame laid over a strip starting at row 40
        func band(_ source: PictureSource) -> [UInt8]? {
            PixelOps.drawImage(size: strip.size) { _ in
                PixelOps.drawPicture(source, over: content, into: strip)
                return true
            }?.cgImage.flatMap { CoreGraphicsCompositor.premultipliedBytes($0, width: 120, height: 25) }
        }
        let cropping = CroppingSource(image)
        let expected = try XCTUnwrap(band(ImagePictureSource(image)))
        XCTAssertEqual(try XCTUnwrap(band(cropping)), expected)
        XCTAssertEqual(cropping.asked.map(\.rect), [PixelRect(x: 0, y: 40, width: 120, height: 25)], "the strip's rows only")
        let whole = try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(image, width: 120, height: 90))
        XCTAssertEqual(expected, Array(whole[(40 * 120 * 4)..<(65 * 120 * 4)]), "the band is the picture's rows 40..<65")
    }

    /// **A thumbnail asks for the coarsest level still at least its size** — 523² for a 120² tile is level 2 (131).
    func testAThumbnailAsksForTheCoarsestLevelStillAtLeastItsSize() {
        let source = ImagePictureSource(Self.noisePicture(width: 523, height: 517))
        XCTAssertEqual(ThumbnailRenderer.thumbnailLevel(of: source, for: CGSize(width: 120, height: 119)), 2)
        XCTAssertEqual(ThumbnailRenderer.thumbnailLevel(of: source, for: CGSize(width: 131, height: 100)), 2)
        XCTAssertEqual(ThumbnailRenderer.thumbnailLevel(of: source, for: CGSize(width: 132, height: 100)), 1)
        XCTAssertEqual(ThumbnailRenderer.thumbnailLevel(of: source, for: CGSize(width: 600, height: 600)), 0)
    }

    // MARK: - One disk limit (TODO 9 (d))

    /// **Every holder's room is the one limit less what the others hold** — a ledger of two holders.
    func testTheLedgerCountsEveryHolderButTheAsker() {
        let ledger = DiskLedger()
        let a = NSObject(), b = NSObject()
        ledger.register(a) { 300 }
        ledger.register(b) { 50 }
        XCTAssertEqual(ledger.heldBytes(), 350)
        XCTAssertEqual(ledger.heldBytes(excluding: a), 50)
        XCTAssertEqual(ledger.heldBytes(excluding: b), 300)
        var c: NSObject? = NSObject()
        ledger.register(c!) { 1000 }
        XCTAssertEqual(ledger.heldBytes(), 1350)
        c = nil
        XCTAssertEqual(ledger.heldBytes(), 350, "a holder that has gone holds nothing")
    }

    /// **A tile store sharing the limit spills only into what the others leave** — the same two rebuildable
    /// tiles that fit alone: one is written, the second dropped, once another holder keeps most of the limit.
    func testATileStoreSharingTheLimitSpillsOnlyIntoWhatTheOthersLeave() {
        let tile = { (seed: UInt64) in TileFixtures.noise(seed: seed) }
        let ledger = DiskLedger()
        let bake = NSObject()
        var bakeHeld = 0
        ledger.register(bake) { bakeHeld }
        let budget = MemoryBudget(totalBytes: 1 << 20)
        budget.spiller = { $0() }
        let files = TileMemoryFiles()
        let store = TileStore(budget: budget, files: files, diskLimit: { 3000 }, ledger: ledger)
        store.put(tile(1), for: TileFixtures.key(1, column: 0), origin: .rebuildable(ms: 400))
        store.setNextUse(.unlikely, for: TileFixtures.key(1, column: 0))
        XCTAssertEqual(store.state(of: TileFixtures.key(1, column: 0)), .onDisk, "alone, the limit has room")
        XCTAssertEqual(ledger.heldBytes(excluding: bake), store.diskBytes, "the store holds its own bytes in the ledger")
        bakeHeld = 3000 - store.diskBytes - 100
        store.put(tile(2), for: TileFixtures.key(1, column: 1), origin: .rebuildable(ms: 400))
        store.setNextUse(.unlikely, for: TileFixtures.key(1, column: 1))
        XCTAssertNil(store.state(of: TileFixtures.key(1, column: 1)), "the bake's bytes count against the one limit")
        XCTAssertEqual(files.fileCount, 1)
    }

    /// **A bake directory's ceiling is the one limit less what the others hold** — another holder's bytes come
    /// off the bake's room as they are taken.
    func testABakeStoresCeilingGivesUpWhatOtherHoldersKeep() throws {
        let saved = BakeDiskLimit.disk
        defer { BakeDiskLimit.disk = saved }
        struct FixedDisk: DiskSpace { let free: Int; func freeBytes(at url: URL) -> Int? { free } }
        BakeDiskLimit.disk = FixedDisk(free: 20 << 30)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PictureSourceLedger-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FrameBakeStore(root: root)
        let before = store.ceiling
        XCTAssertGreaterThan(before, 1 << 30, "PREMISE: 20 GiB free leaves room")
        let tiles = NSObject()
        var held = 512 << 20
        DiskLedger.shared.register(tiles) { held }
        XCTAssertEqual(store.ceiling, before - held, "the spilled tiles' bytes leave the bake's room")
        held = 0
        XCTAssertEqual(store.ceiling, before)
        withExtendedLifetime(tiles) {}
    }
}
