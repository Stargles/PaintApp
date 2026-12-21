import XCTest
import UIKit

/// **Where a bake's and an edit's time goes on a Test1-shaped scene — TODO 192's survey** (PERFORMANCE.md §39).
///
/// 5000², one folder holding, bottom to top, the **active** layer (a band), a **graded** vector layer (HSV Shift)
/// directly above it, and two **heavy** layers of scribbles (~6,900 strokes between them, the owner's Vector 3
/// and Layer 6 — TODO 190's seed); every one of those is a hold across the scene. Above the folder, a **mover**:
/// one cel a frame, a small ball travelling across the band — the owner's *"an object moving in front of an
/// otherwise still scene"*. Budgets pinned to the iPad 9's (`CompositorBudget` at 3 GB; `MemoryBudget` reads
/// the reference 1,850 MiB on a simulator by itself).
///
/// Opt-in behind `PAINTAPP_BENCH` (on a simulator: `simctl spawn <udid> launchctl setenv PAINTAPP_BENCH 1`,
/// PERFORMANCE §11.12) and named `…Bench`, so the fast tier never runs a class of 5000² composites. Read the
/// `BAKECOST |` lines, not the banner. Kept as the re-measure harness for §39's table.
@MainActor
final class BakeCostBench: XCTestCase {

    private static let canvas = CGSize(width: 5000, height: 5000)
    private static let frames = 6
    private static let heavyStrokes = (lower: 2_760, upper: 4_140)
    private enum Index { static let active = 0, graded = 1, lowerHeavy = 2, upperHeavy = 3, mover = 4 }

    private var storedBudget: Int?
    private var didPin = false

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PAINTAPP_BENCH"] != nil,
                          "BakeCostBench is opt-in; set PAINTAPP_BENCH=1 to re-measure.")
        storedBudget = CompositorBudget.budgetOverrideBytes
        CompositorBudget.budgetOverrideBytes = CompositorBudget.textureBudgetBytes(physicalMemory: 3 << 30)
        didPin = true
    }

    override func tearDown() {
        if didPin {
            CompositorBudget.budgetOverrideBytes = storedBudget
            VectorRenderCache.removeAll()
            Compositor.backend = Compositor.defaultBackend
            MaskResolver.clearCache()
            PixelOps.clearRasterizeCache()
        }
        super.tearDown()
    }

    // MARK: - The scene

    private struct Rng {
        var state: UInt64
        mutating func next() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
        }
    }

    private static func line(_ points: [CGPoint], _ colour: CodableColor, width: CGFloat) -> VectorStroke {
        VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: colour, size: width, opacity: 1,
                     samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                            channels: .pressureOnly))
    }

    private static func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: canvas.width * x, y: canvas.height * y) }

    private static let grey = CodableColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1)

    private static func scribbles(_ count: Int, _ rng: inout Rng) -> [VectorStroke] {
        let width = canvas.height / 400
        return (0..<count).map { _ in
            let top = rng.next() < 0.5
            var point = at(0.05 + rng.next() * 0.9, top ? 0.04 + rng.next() * 0.30 : 0.66 + rng.next() * 0.30)
            let points = (0..<12).map { _ -> CGPoint in
                point.x += (rng.next() - 0.5) * canvas.width * 0.02
                point.y += (rng.next() - 0.5) * canvas.height * 0.02
                return point
            }
            return line(points, grey, width: width)
        }
    }

    /// The mover at `frame`: a ball of short strokes, ~300 px across, stepping 250 px a frame along the band.
    private static func ball(atFrame frame: Int, _ rng: inout Rng) -> [VectorStroke] {
        let centre = CGPoint(x: canvas.width * 0.2 + CGFloat(frame) * 250, y: canvas.height * 0.5)
        let blue = CodableColor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1)
        return (0..<40).map { _ in
            let a = rng.next() * 2 * .pi, r = rng.next() * 150
            let p = CGPoint(x: centre.x + cos(a) * r, y: centre.y + sin(a) * r)
            return line([p, CGPoint(x: p.x + 20, y: p.y + 10), CGPoint(x: p.x + 35, y: p.y - 5)], blue, width: 24)
        }
    }

    private func scene() throws -> CanvasManager {
        let size = Self.canvas, frames = Self.frames
        let manager = CanvasManager()
        manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
        manager.canvasSize = size
        for _ in 0..<5 { _ = manager.addVectorLayer() }
        XCTAssertEqual(manager.layers.count, 5)
        let folder = try XCTUnwrap(manager.addFolder(name: "Folder"))
        var rng = Rng(state: 0x9E37_79B9_7F4A_7C15)
        let band = size.height * 0.06
        func hold(_ strokes: [VectorStroke]) -> [Cel] {
            let cel = Cel(id: UUID(), startFrame: 0, frameCount: frames, raster: .empty(size: size), vector: .empty(size: size))
            for stroke in strokes { cel.vector?.addStroke(stroke) }
            return [cel]
        }
        manager.layers[Index.active].cels = hold([Self.line([Self.at(0.1, 0.5), Self.at(0.9, 0.5)],
                                                           CodableColor(red: 0.9, green: 0, blue: 0, alpha: 1), width: band)])
        manager.layers[Index.graded].cels = hold([Self.line([Self.at(0.12, 0.5), Self.at(0.26, 0.5)], Self.grey, width: band * 2)])
        manager.layers[Index.lowerHeavy].cels = hold(Self.scribbles(Self.heavyStrokes.lower, &rng))
        manager.layers[Index.upperHeavy].cels = hold(Self.scribbles(Self.heavyStrokes.upper, &rng))
        manager.layers[Index.mover].cels = (0..<frames).map { frame in
            let cel = Cel(id: UUID(), startFrame: frame, frameCount: 1, raster: .empty(size: size), vector: .empty(size: size))
            for stroke in Self.ball(atFrame: frame, &rng) { cel.vector?.addStroke(stroke) }
            return cel
        }
        for index in [Index.active, Index.graded, Index.lowerHeavy, Index.upperHeavy] {
            manager.layers[index].parentFolderID = folder
        }
        manager.layers[Index.mover].parentFolderID = nil
        manager.layers[Index.graded].effect = .hsvShift(Effect.HSVShift(hueDegrees: 180))
        manager.currentLayerIndex = Index.active
        manager.currentFrame = 0
        return manager
    }

    // MARK: - Instruments

    private func say(_ line: String) { print("BAKECOST | " + line) }

    private func ms(_ body: () -> Void) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        autoreleasepool { body() }
        return (CFAbsoluteTimeGetCurrent() - start) * 1000
    }

    private func f(_ value: Double) -> String { String(format: "%.1f", value) }

    private func coldCaches() { PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll(); MaskResolver.clearCache() }

    private func recipe(_ manager: CanvasManager, _ frame: Int) throws -> FrameRecipe {
        try XCTUnwrap(manager.makeFrameRecipe(atFrame: frame, includeBackground: true, sizing: .liveComposite))
    }

    /// The bake's own composite call and budget.
    private func composite(_ recipe: FrameRecipe) -> CGImage? {
        recipe.composite(budgetBytes: composite(budgetOf: recipe))
    }

    private func composite(budgetOf recipe: FrameRecipe) -> Int {
        FrameBaker.stripPlan(for: recipe, ceiling: CompositorBudget.textureBudgetBytes).budgetBytes
    }

    /// `BAKECOST_BACKEND=coreGraphics|automatic` (set like `PAINTAPP_BENCH`) picks one; unset runs both.
    private static var backends: [CompositorBackend] {
        switch ProcessInfo.processInfo.environment["BAKECOST_BACKEND"] {
        case "coreGraphics": return [.coreGraphics]
        case "automatic": return [.automatic]
        default: return [.coreGraphics, .automatic]
        }
    }

    /// The frame's bytes as the store writes them, copied (the bench keeps several frames).
    private func bgra(_ image: CGImage) -> [UInt8]? {
        FrameBakeStore.withBGRABytes(of: image) { Array($0) } ?? FrameBakeStore.bgraBytes(image)?.bytes
    }

    /// Per-tile content hashes of a frame's full level, row-major, `side`² tiles.
    private func tileHashes(_ bytes: [UInt8], width: Int, height: Int, side: Int) -> [Int] {
        let columns = (width + side - 1) / side, rows = (height + side - 1) / side
        return bytes.withUnsafeBufferPointer { buffer in
            (0..<(columns * rows)).map { index in
                let x = (index % columns) * side, y = (index / columns) * side
                let w = min(side, width - x), h = min(side, height - y)
                var hasher = Hasher()
                let raw = UnsafeRawBufferPointer(buffer)
                for row in y..<(y + h) {
                    let start: Int = (row * width + x) * 4
                    let end: Int = start + w * 4
                    hasher.combine(bytes: UnsafeRawBufferPointer(rebasing: raw[start..<end]))
                }
                return hasher.finalize()
            }
        }
    }

    // MARK: - 1. Where one frame's bake goes

    func testWhereOneFramesBakeGoes() throws {
        let manager = try scene()
        say("scene 5000², \(manager.layers.count) layers, \(Self.frames) frames, strokes per layer "
            + manager.layers.map { "\($0.cels.first?.vector?.elements.count ?? 0)" }.joined(separator: "/"))
        for backend in Self.backends {
            Compositor.backend = backend
            coldCaches()
            let r = try recipe(manager, 0)
            let strips = StripedCompositor.plan(for: r, budgetBytes: FrameBaker.stripPlan(for: r, ceiling: CompositorBudget.textureBudgetBytes).budgetBytes)
            say("backend \(backend) resolved \(ChunkedCompositor.resolvedBackend(for: r.tree)) strips \(strips.count) "
                + "(planned cold; room for later work \(MemoryBudget.shared.roomForLaterWork() >> 20) MiB)")
            // Rasterising: each leaf's canvas-sized walk, cold, one at a time.
            var walksTotal = 0.0
            for index in r.leaves.indices where r.leaves[index] != nil {
                WalkProbe.reset()
                let t = ms { _ = FrameRecipe.resolveSources(r.leaves, canvasSize: r.canvasSize, quality: r.quality, subset: [index]) }
                walksTotal += t
                say("  rasterise leaf \(index) (\(manager.layers[index].name)): \(f(t)) ms, walks \(WalkProbe.walks)")
            }
            say("  rasterise all leaves cold: \(f(walksTotal)) ms; room for later work now "
                + "\(MemoryBudget.shared.roomForLaterWork() >> 20) MiB")
            // Minted again, as a bake would: `r` froze its leaves before they were walked, so it still calls them cold.
            let rw = try recipe(manager, 0)
            let warm = StripedCompositor.plan(for: rw, budgetBytes: FrameBaker.stripPlan(for: rw, ceiling: CompositorBudget.textureBudgetBytes).budgetBytes)
            // One strip of the plan the warm budget gives, timed alone: a strip that re-walks every leaf
            // is seen here in seconds, where the whole frame would take minutes. Then the same at the
            // texture ceiling's plan (what `stripPlan` would give if the standing pictures were not
            // subtracted a second time), to tell a strip's fixed price from its price per row.
            var budget = composite(budgetOf: r)
            let ceiling = CompositorBudget.textureBudgetBytes
            let plans: [(String, [StripedCompositor.PlannedStrip], Int)] = [
                ("warm budget", warm, budget),
                ("texture ceiling", StripedCompositor.plan(for: r, budgetBytes: ceiling), ceiling)]
            for (label, plan, planBudget) in plans {
                guard let first = plan.first else { continue }
                WalkProbe.reset()
                CompositeProbe.begin()
                let t = ms { _ = ChunkedCompositor.composite(r.windowed(to: first.buffer), budgetBytes: planBudget) }
                let chunks = max(1, CompositeProbe.end().count)
                // A bake parks between chunks (SCHEDULER.md rule 3), so a chunk is the longest it runs unasked.
                say("  \(label): one strip of \(plan.count) (\(Int(first.buffer.height)) rows): \(f(t)) ms, walks \(WalkProbe.walks); "
                    + "x strips ~\(f(t * Double(plan.count) / 1000)) s; \(chunks) chunks, ~\(f(t / Double(chunks))) ms a chunk")
            }
            if warm.count > 12 {
                budget = CompositorBudget.textureBudgetBytes
                say("  the composites below use the texture ceiling's plan, \(StripedCompositor.plan(for: r, budgetBytes: budget).count) strips")
            }
            // Compositing with every leaf's picture warm: the composite alone, twice.
            var image: CGImage?
            for pass in 0..<2 {
                WalkProbe.reset()
                let t = ms { image = r.composite(budgetBytes: budget) }
                say("  composite, leaves warm, pass \(pass): \(f(t)) ms, walks \(WalkProbe.walks)")
            }
            // Per layer: the same frame with the top k layers hidden (pictures stay warm). The row with
            // the graded layer against the row without it is the grade's share.
            let order = [Index.mover, Index.upperHeavy, Index.lowerHeavy, Index.graded]
            for hidden in 1...order.count {
                for index in order.prefix(hidden) { manager.layers[index].isVisible = false }
                let rk = try recipe(manager, 0)
                _ = rk.composite(budgetBytes: budget)
                WalkProbe.reset()
                let t = ms { _ = rk.composite(budgetBytes: budget) }
                say("  composite with \(5 - hidden) layer(s) visible: \(f(t)) ms, walks \(WalkProbe.walks)")
                for index in order.prefix(hidden) { manager.layers[index].isVisible = true }
            }
            // Encode and disk.
            guard let frame = image else { XCTFail("no composite"); continue }
            var bytes: [UInt8]?
            let tConvert = ms { bytes = bgra(frame) }
            let key = FrameBakeKey(recipe: r, renderResolution: manager.renderResolution)
            var file = Data()
            let tEncode = ms { _ = try? BakeFile.encode(bgra: bytes ?? [], width: frame.width, height: frame.height, digest: key.digest, into: &file) }
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("BakeCostBench-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = FrameBakeStore(root: root)
            var written = 0
            let tStore = ms {
                if case .success(let size) = (bytes ?? []).withUnsafeBufferPointer({
                    store.store(bgra: $0, width: frame.width, height: frame.height, for: key)
                }) { written = size }
            }
            var decoded: DecodedFrame?
            let tDecode = ms { decoded = store.loadDecoded(key) }
            say("  copy to file layout \(f(tConvert)) ms; encode (in memory) \(f(tEncode)) ms, \(file.count) B "
                + "(\(f(Double(frame.width * frame.height * 4) / Double(max(1, file.count))))x); store (encode+write) "
                + "\(f(tStore)) ms, \(written) B; decode full level \(f(tDecode)) ms ok=\(decoded != nil)")
            let tMint = ms { for _ in 0..<10 { _ = try? recipe(manager, 0) } } / 10
            let tKey = ms { for _ in 0..<10 { _ = FrameBakeKey(recipe: r, renderResolution: manager.renderResolution) } } / 10
            say("  main actor: recipe mint \(f(tMint)) ms, key \(f(tKey)) ms")
        }
    }

    // MARK: - 1b. A graded frame of the owner's scene (EffectSwitchSettleUITests' shape)

    /// `-uiTestSeedPlainAnimation 5x6`: five vector layers, six frames, one 0.15–0.85 stroke per cel at a
    /// height of its own; layer 0 graded by HSV Shift at its identity, as the Blend Mode menu leaves it.
    private func ownersScene(graded: Bool) -> CanvasManager {
        let size = Self.canvas, layers = 5, frames = 6
        let manager = CanvasManager()
        manager.brushLibraryOverride = CanvasFixture.isolatedBrushLibrary()
        manager.canvasSize = size
        for _ in 0..<layers { _ = manager.addVectorLayer() }
        let step = min(0.1, 0.6 / CGFloat(layers * frames - 1))
        let width = size.height * min(1 / 24, step / 2)
        for layer in 0..<layers {
            manager.layers[layer].cels = (0..<frames).map { frame in
                let cel = Cel(id: UUID(), startFrame: frame, frameCount: 1, raster: .empty(size: size), vector: .empty(size: size))
                let y = 0.2 + step * CGFloat(layer * frames + frame)
                cel.vector?.addStroke(Self.line([Self.at(0.15, y), Self.at(0.85, y)],
                                                CodableColor(red: 0, green: 0, blue: 0, alpha: 1), width: width))
                return cel
            }
        }
        if graded { manager.layers[0].effect = .hsvShift(Effect.HSVShift()) }
        manager.currentLayerIndex = 0
        manager.currentFrame = 0
        return manager
    }

    func testWhatAGradedFrameOfTheOwnersSceneCosts() throws {
        for backend in Self.backends {
            Compositor.backend = backend
            for graded in [false, true] {
                let manager = ownersScene(graded: graded)
                coldCaches()
                for frame in 0..<3 {
                    let r = try recipe(manager, frame)
                    let plan = FrameBaker.stripPlan(for: r, ceiling: CompositorBudget.textureBudgetBytes)
                    let strips = StripedCompositor.plan(for: r, budgetBytes: plan.budgetBytes)
                    WalkProbe.reset()
                    CompositeProbe.begin()
                    var image: CGImage?
                    let t = ms { image = FrameBaker.composite(r, ceiling: CompositorBudget.textureBudgetBytes) }
                    let chunks = CompositeProbe.end().count
                    say("owners \(graded ? "HSV" : "normal") \(backend)→\(ChunkedCompositor.resolvedBackend(for: r.tree)) "
                        + "frame \(frame): \(f(t)) ms, strips \(strips.count) keepsWhole \(plan.keepsWholePictures), "
                        + "chunks \(chunks), walks \(WalkProbe.walks), made \(image != nil)")
                }
            }
        }
    }

    // MARK: - 2. What could be shared, skipped or cut

    func testWhatTheFramesShareAndWhatADirtyBandCosts() throws {
        let manager = try scene()
        Compositor.backend = .automatic
        coldCaches()
        var frames: [[UInt8]] = []
        var files: [Data] = []
        var width = 0, height = 0
        for frame in 0..<Self.frames {
            let r = try recipe(manager, frame)
            var image: CGImage?
            let t = ms { image = composite(r) }
            let picture = try XCTUnwrap(image)
            width = picture.width; height = picture.height
            let bytes = try XCTUnwrap(bgra(picture))
            let key = FrameBakeKey(recipe: r, renderResolution: manager.renderResolution)
            let file = try XCTUnwrap(BakeFile.encode(bgra: bytes, width: width, height: height, digest: key.digest))
            say("frame \(frame): composite \(f(t)) ms (first is cold), file \(file.count) B")
            frames.append(bytes); files.append(file)
        }
        // Tiles shared between neighbours and across the scene, at the store's 512² and finer.
        for side in [512, 256, 128] {
            let hashes = frames.map { tileHashes($0, width: width, height: height, side: side) }
            let perFrame = hashes[0].count
            var sameAsPrevious: [Int] = []
            for k in 1..<hashes.count {
                var same = 0
                for tile in 0..<perFrame where hashes[k][tile] == hashes[k - 1][tile] { same += 1 }
                sameAsPrevious.append(same)
            }
            let distinct = Set(hashes.flatMap { $0 }).count
            let sharedTotal = Double(sameAsPrevious.reduce(0, +))
            let comparedTotal = Double(perFrame * (hashes.count - 1))
            let share = f(100 * sharedTotal / comparedTotal)
            say("tiles \(side)²: \(perFrame) a frame; same as the previous frame \(sameAsPrevious) (\(share)%); "
                + "distinct over the scene \(distinct) of \(perFrame * hashes.count)")
        }
        // Bytes on disk: as stored (one file a frame) against the full level's tiles stored once by content.
        let hashes = frames.map { tileHashes($0, width: width, height: height, side: FrameBakeStore.tileSide) }
        var stored = 0, fullLevel = 0, halfLevel = 0, deduped = [Int: Int]()
        for (frame, file) in files.enumerated() {
            stored += file.count
            let header = try XCTUnwrap(BakeFile.Header.parse(file))
            let directory = try XCTUnwrap(BakeFile.Directory(header: header, data: file.subdata(in: FrameBakeStore.headerBytes..<header.prefixBytes)))
            for tile in 0..<header.tileCount(of: .full) {
                let length = directory.length(of: tile, in: .full)
                fullLevel += length
                deduped[hashes[frame][tile]] = length
            }
            for tile in 0..<header.tileCount(of: .half) { halfLevel += directory.length(of: tile, in: .half) }
        }
        say("disk: \(stored) B as files; full level \(fullLevel) B, half level \(halfLevel) B; full level with "
            + "tiles stored once by content \(deduped.values.reduce(0, +)) B")

        // (b) A dirty band: an edit on the heavy layer inside a small rect, re-composited over its rows only.
        let r = try recipe(manager, 2)
        _ = composite(r)
        let whole = ms { _ = composite(r) }
        let apron = StripedCompositor.apron(of: r.tree, maskStacks: r.maskStacks, frameSize: (width, height))
        for rows in [200, 512, 1024] {
            let top = height / 3 - rows / 2
            let band = CGRect(x: 0, y: CGFloat(max(0, top - apron)), width: CGFloat(width),
                              height: CGFloat(min(height, top + rows + apron) - max(0, top - apron)))
            let windowed = r.windowed(to: band)
            var image: CGImage?
            _ = ChunkedCompositor.composite(windowed)
            let t = ms { image = ChunkedCompositor.composite(windowed) }
            // Exactness: the band's rows against the same rows of the whole frame.
            var exact = false
            if let image, let bytes = bgra(image) {
                let start = Int(band.minY) * width * 4
                exact = Array(frames[2][start..<(start + bytes.count)]) == bytes
            }
            // A tile-aligned rect, x and y both cut — what tiles would ask of the compositor.
            let side = FrameBakeStore.tileSide
            let rect = CGRect(x: 2 * side, y: 3 * side, width: side, height: side)
            var tileExact = false
            let tTile = ms {
                if let image = ChunkedCompositor.composite(r.windowed(to: rect)), let bytes = bgra(image) {
                    var same = true
                    for row in 0..<side {
                        let a: Int = ((3 * side + row) * width + 2 * side) * 4
                        let b: Int = row * side * 4
                        if frames[2][a..<(a + side * 4)].elementsEqual(bytes[b..<(b + side * 4)]) == false { same = false; break }
                    }
                    tileExact = same
                }
            }
            say("dirty band of \(rows) rows (+apron \(apron)): \(f(t)) ms vs whole \(f(whole)) ms, exact \(exact); "
                + "one 512² tile \(f(tTile)) ms exact \(tileExact)")
        }

        // (a) The still scene precomposited: the folder alone (paid once a span) against a frame of two leaves.
        manager.layers[Index.mover].isVisible = false
        let still = try recipe(manager, 0)
        _ = composite(still)
        let tStill = ms { _ = composite(still) }
        manager.layers[Index.mover].isVisible = true
        for index in [Index.graded, Index.lowerHeavy, Index.upperHeavy] { manager.layers[index].isVisible = false }
        let two = try recipe(manager, 0)
        _ = composite(two)
        let tTwo = ms { _ = composite(two) }
        for index in [Index.graded, Index.lowerHeavy, Index.upperHeavy] { manager.layers[index].isVisible = true }
        say("still scene alone \(f(tStill)) ms (once a span); a two-leaf frame (picture + mover) \(f(tTwo)) ms; "
            + "whole frame \(f(whole)) ms")
    }

    // MARK: - 3. What the baker pays, end to end

    /// One bake to idle, at most `timeout` seconds; false when it did not settle (the rest is then skipped).
    @discardableResult
    private func bake(_ manager: CanvasManager, _ label: String, timeout: TimeInterval = 900,
                      _ change: () -> Void) -> Bool {
        let baker = manager.frameBaker
        change()
        manager.syncFrameBake(suspended: false)
        var settled = false
        let idle = expectation(description: label)
        baker.onIdle = { if !settled { settled = true; idle.fulfill() } }
        let baked = baker.bakedCount, deduped = baker.dedupedCount, failed = baker.failedCount, deferred = baker.deferredCount
        let taken = baker.takenTileCount
        WalkProbe.reset()
        CompositeProbe.begin()
        PlaybackTrace.shared.start()
        let refusals = MemoryBudget.shared.refusals
        let start = CFAbsoluteTimeGetCurrent()
        baker.kick()
        let outcome = XCTWaiter().wait(for: [idle], timeout: timeout)
        let total = (CFAbsoluteTimeGetCurrent() - start) * 1000
        PlaybackTrace.shared.stop()
        let composites = CompositeProbe.end().count
        baker.onIdle = nil
        let longestRun = CompositeProbe.longestLaterRunWithoutCheckpoint()
        let phases = PlaybackTrace.shared.report().phases
            .filter { ["bakeComposite", "bakeWrite", "bakeKeyMint"].contains($0.phase) }
            .map { "\($0.phase) \($0.count)× \(f($0.totalMs)) ms" }.joined(separator: ", ")
        say("\(label): \(f(total)) ms; baked \(baker.bakedCount - baked), deduped \(baker.dedupedCount - deduped), "
            + "failed \(baker.failedCount - failed), deferred \(baker.deferredCount - deferred), "
            + "tiles taken \(baker.takenTileCount - taken); walks \(WalkProbe.walks), "
            + "chunk composites \(composites) (at most \(longestRun) between checkpoints), refusals \(MemoryBudget.shared.refusals - refusals); \(phases)"
            + (outcome == .completed ? "" : " — NOT SETTLED in \(Int(timeout)) s, \(FrameBaker.censusLine)"))
        if outcome != .completed { manager.syncFrameBake(suspended: true) }
        return outcome == .completed
    }

    private func storeBytes(_ root: URL) -> Int {
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey])
        var sum = 0
        while let url = files?.nextObject() as? URL { sum += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return sum
    }

    func testWhatTheBakerPaysForEachEdit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BakeCostBench-" + UUID().uuidString, isDirectory: true)
        FrameBakeStore.cachesDirectoryOverride = root
        defer { FrameBakeStore.cachesDirectoryOverride = nil; try? FileManager.default.removeItem(at: root) }
        let manager = try scene()
        Compositor.backend = Self.backends[0]
        say("backend \(Compositor.backend)")
        coldCaches()
        manager.syncFrameBake(suspended: false)
        guard bake(manager, "cold bake of \(Self.frames) frames", { manager.frameBaker.markEverythingDirty() }) else { return }
        say("store after the cold bake: \(storeBytes(root)) B")
        // An edit on one frame: a stroke on the mover's cel at frame 3 (the playhead is on frame 0).
        bake(manager, "edit one frame (mover, frame 3)") {
            manager.layers[Index.mover].cels[3].vector?.addStroke(Self.line([Self.at(0.3, 0.45), Self.at(0.32, 0.47)], Self.grey, width: 24))
        }
        // An edit across the span: one small stroke on the upper heavy layer's hold.
        bake(manager, "edit across the span (heavy hold, one stroke)") {
            manager.layers[Index.upperHeavy].cels[0].vector?.addStroke(Self.line([Self.at(0.6, 0.2), Self.at(0.62, 0.21)], Self.grey, width: 12.5))
        }
        // A one-tap stack edit: hide the graded layer, then show it again.
        bake(manager, "hide the graded layer") { manager.toggleLayerVisibility(layerIndex: Index.graded) }
        bake(manager, "show it again") { manager.toggleLayerVisibility(layerIndex: Index.graded) }
        bake(manager, "hide the mover") { manager.toggleLayerVisibility(layerIndex: Index.mover) }
        say("store at the end: \(storeBytes(root)) B")
    }
}
