import CoreGraphics
import Metal
import UIKit

/// Immutable pixel tiers of the active cel, captured once. Editable vector objects never enter
/// this source. Only the active window is normalized and sampled while the brush moves.
struct CelPixelSnapshot {
    let raster: RasterSource?
    let baked: RasterSource?
    let size: CGSize
    var residency: RasterResidency { raster?.residency ?? baked?.residency ?? .shared }

    init(rasterSource: RasterSource?, bakedSource: RasterSource?, size: CGSize) {
        raster = rasterSource
        baked = bakedSource
        self.size = size
    }

    init?(capturing raster: UIImage?, baked: UIImage?, size: CGSize, residency: RasterResidency = .shared) {
        do {
            self.raster = try raster.map { try RasterSource.capture($0, using: residency).get() }
            self.baked = try baked.map { try RasterSource.capture($0, using: residency).get() }
        } catch { return nil }
        self.size = size
    }

    init?(cel: Cel) {
        raster = cel.raster.snapshot()
        baked = cel.bakedImage
        size = cel.raster.size
        if raster == nil && baked == nil { return nil }
    }

    /// What a Liquify lift made of the cel's pixels (`liquified(by:through:)`).
    enum Liquified {
        /// The gesture moved no pixel.
        case unchanged
        /// The cel's new tiers, nil for a tier it has none of after the lift. A cel with one tier gets a new version of
        /// it, sharing every untouched page with the old one (`RasterSource.writing`); a cel with both gets the two
        /// flattened into its raster tier, as every raster edit lands.
        case moved(raster: RasterSource?, baked: RasterSource?)
        /// Made stale before it finished (SCHEDULER.md rule 4): nothing is written and nothing is said.
        case cancelled
        /// The memory manager refused the new picture or a tile's working memory.
        case refused
        /// A tier could not be read, or the gesture's map could not be carried into the cel's pixels.
        case failed
    }

    /// **The cel's pixels moved by a Liquify gesture, at full resolution, a tile at a time** (LIQUIFY.md §5's
    /// lift, steps L4 and §8.4). The gesture's dabs build one inverse map (`LiquifyDabs`, sparse: 512² tiles only where
    /// a pixel moved); the tiers are flattened over the gesture's area only — the tiles the map writes and the pixels
    /// they read (`WarpMap.sourceBounds(of:)`); each written tile is resampled from that (`warpThroughMap`, GPU, with
    /// the CPU oracle where there is none); and the tiles that changed are written into new versions of the tiers, whose
    /// other pages are the old versions' (`RasterSource.writing`). `isCancelled` is the checkpoint between tiles. The
    /// tiles are written only once every one is made — a tile's source may lie under another tile. `bridge` carries a
    /// pixel to the field's space.
    ///
    /// Work and working memory follow the gesture's area, never the canvas (owner, Dec 7): the map's written tiles, the
    /// area's flattened pixels, and the moved tiles held until written.
    func liquified(by field: LiquifyField, through bridge: PoseMap? = nil,
                   engine: MetalWarpEngine? = MetalWarpEngine.shared,
                   isCancelled: () -> Bool = { false }) -> Liquified {
        guard let space = LiquifyDabs.Space(bridge: bridge) else { return .failed }
        guard let map = LiquifyDabs.makeMap(for: field, in: space) else { return .unchanged }
        switch LiquifyDabs.fill(map, with: field, in: space, engine: engine) {
        case .refused: return .refused
        case .failed: return .failed
        case .made: break
        }
        let canvas = CGRect(origin: .zero, size: size)
        // Each written tile and the pixels it reads (null where every texel reads from outside the canvas).
        let tiles = map.tiles.keys.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.compactMap { index -> (rect: CGRect, reach: CGRect)? in
            let rect = map.cellRect(index).intersection(map.rect).intersection(canvas)
            guard !rect.isNull, !rect.isEmpty else { return nil }
            let reach = map.sourceBounds(of: rect)?.intersection(canvas) ?? .null
            return (rect, reach.isEmpty ? .null : reach)
        }
        guard !tiles.isEmpty else { return .unchanged }
        let area = tiles.reduce(CGRect.null) { $0.union($1.rect).union($1.reach) }
        guard !isCancelled() else { return .cancelled }
        let flattened = render(in: area)
        guard case .success(let surface) = flattened else { return Self.outcome(of: flattened) }
        var moved: [(rect: CGRect, bytes: [UInt8], grant: MemoryBudget.Grant)] = []
        defer { moved.forEach { $0.grant.release() } }
        let made = surface.mutate { context -> Liquified? in
            guard let base = context.data else { return .failed }
            let pixels = Pixels(base: base, bytesPerRow: context.bytesPerRow, area: area)
            for (rect, reach) in tiles {
                guard !isCancelled() else { return .cancelled }
                guard let bytes = pixels.resampled(rect, reading: reach, through: map, engine: engine) else { return .refused }
                guard !pixels.holds(bytes, at: rect) else { continue }
                guard let grant = MemoryBudget.shared.admit(bytes.count) else { return .refused }
                moved.append((rect, bytes, grant))
            }
            return nil
        }
        switch made {
        case .failure: return .failed
        case .success(let outcome?): return outcome
        case .success(nil): break
        }
        guard !moved.isEmpty else { return .unchanged }
        guard !isCancelled() else { return .cancelled }
        let pieces = moved.map { ($0.rect, $0.bytes) }
        switch (raster, baked) {
        case (let raster?, nil):
            return Self.moved(raster.writing(pieces)) { .moved(raster: $0, baked: nil) }
        case (nil, let baked?):
            return Self.moved(baked.writing(pieces)) { .moved(raster: nil, baked: $0) }
        case (.some, .some):
            // **Both tiers: a raster cel whose shape is still adjustable.** At rest a raster cel's content is in its
            // raster tier alone, or the eraser cannot reach it (`registerUndoableCelChange`'s rule), so the lift lands
            // the two flattened into one — the one lift that pays a pass over the canvas, and a transient state.
            let whole = render(in: canvas)
            guard case .success(let surface) = whole else { return Self.outcome(of: whole) }
            return Self.moved(RasterSource.writing(pieces, into: surface, size: size)) { .moved(raster: $0, baked: nil) }
        case (nil, nil):
            return .failed
        }
    }

    private static func moved(_ written: Result<RasterSource, RasterResidency.Failure>,
                              _ outcome: (RasterSource) -> Liquified) -> Liquified {
        switch written {
        case .success(let source): return outcome(source)
        case .failure: return Self.outcome(of: written)
        }
    }

    /// A failed allocation's answer: refused when it was memory, failed otherwise.
    private static func outcome<T>(of result: Result<T, RasterResidency.Failure>) -> Liquified {
        switch result {
        case .failure(.budgetExceeded), .failure(.allocationRefused): return .refused
        default: return .failed
        }
    }

    /// The gesture's area flattened, premultiplied RGBA8, row 0 its top — the source every tile reads.
    private struct Pixels {
        let base: UnsafeMutableRawPointer
        let bytesPerRow: Int
        let area: CGRect

        private func address(_ x: Int, _ y: Int) -> UnsafeMutableRawPointer {
            base + (y - Int(area.minY)) * bytesPerRow + (x - Int(area.minX)) * 4
        }

        /// **One tile of the lift**: `reach`, the source pixels its texels read — where the map says their ink came
        /// from, and the bilinear neighbour — resampled through `map` over `rect`. Nil when the memory manager refuses
        /// its working memory.
        func resampled(_ rect: CGRect, reading reach: CGRect, through map: WarpMap, engine: MetalWarpEngine?) -> [UInt8]? {
            let width = Int(rect.width), height = Int(rect.height)
            guard !reach.isNull else {
                // Every texel reads from outside the canvas: transparent, as the kernel reads it.
                return [UInt8](repeating: 0, count: width * height * 4)
            }
            let sx = Int(reach.minX), sy = Int(reach.minY), sw = Int(reach.width), sh = Int(reach.height)
            guard let grant = MemoryBudget.shared.admit((sw * sh + 2 * width * height) * 4) else { return nil }
            defer { grant.release() }
            let first = address(sx, sy)
            if let engine, engine.mapState != nil,
               let input = engine.makeTexture(width: sw, height: sh, usage: [.shaderRead]),
               let output = engine.makeTexture(width: width, height: height, usage: [.shaderWrite]),
               let commands = engine.queue.makeCommandBuffer() {
                input.replace(region: MTLRegionMake2D(0, 0, sw, sh), mipmapLevel: 0, withBytes: first, bytesPerRow: bytesPerRow)
                if engine.encodeWarpThroughMap(map, source: input, sourceOrigin: (sx, sy), destination: rect,
                                               into: output, at: (0, 0), commands: commands) {
                    commands.commit()
                    commands.waitUntilCompleted()
                    if commands.error == nil {
                        var bytes = [UInt8](repeating: 0, count: width * height * 4)
                        bytes.withUnsafeMutableBytes { raw in
                            output.getBytes(raw.baseAddress!, bytesPerRow: width * 4,
                                            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
                        }
                        return bytes
                    }
                }
            }
            var source = [UInt8](repeating: 0, count: sw * sh * 4)
            source.withUnsafeMutableBytes { raw in
                for row in 0..<sh {
                    (raw.baseAddress! + row * sw * 4).copyMemory(from: first + row * bytesPerRow, byteCount: sw * 4)
                }
            }
            return map.referenceWarp(source: source, sourceRect: reach, destination: rect)
        }

        /// Whether `bytes` are already the pixels of `rect`.
        func holds(_ bytes: [UInt8], at rect: CGRect) -> Bool {
            let width = Int(rect.width) * 4
            return bytes.withUnsafeBytes { raw in
                (0..<Int(rect.height)).allSatisfy { row in
                    memcmp(raw.baseAddress! + row * width, address(Int(rect.minX), Int(rect.minY) + row), width) == 0
                }
            }
        }
    }

    func replacementWindow(in rect: CGRect) -> UIImage? {
        guard case .success(let surface) = render(in: rect),
              case .success(let image) = surface.image() else { return nil }
        return image
    }

    /// The tiers over `rect`, flattened into a new surface. Every tier is resolved before drawing: an unreadable
    /// one refuses the whole window; a nil tier is absence, not a failed read.
    private func render(in rect: CGRect) -> Result<RasterSurface, RasterResidency.Failure> {
        let rasterImage: UIImage?
        let bakedImage: UIImage?
        do {
            rasterImage = try raster?.resolveImage().get()
            bakedImage = try baked?.resolveImage().get()
        } catch { return .failure(error as? RasterResidency.Failure ?? .unreadableBacking) }
        return RasterSurface.allocate(width: Int(rect.width), height: Int(rect.height), using: residency).flatMap { output in
            output.mutate { context in
                UIGraphicsPushContext(context)
                defer { UIGraphicsPopContext() }
                let content = CGRect(origin: CGPoint(x: -rect.minX, y: -rect.minY), size: size)
                bakedImage?.draw(in: content)
                rasterImage?.draw(in: content)
            }.map { output }
        }
    }
}
