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
        /// The cel's new picture, whole: its tiers flattened once, the tiles the gesture moved resampled.
        case moved(RasterSource)
        /// Made stale before it finished (SCHEDULER.md rule 4): nothing is written and nothing is said.
        case cancelled
        /// The memory manager refused the new picture or a tile's working memory.
        case refused
        /// A tier could not be read, or the gesture's map could not be carried into the cel's pixels.
        case failed
    }

    /// **The cel's pixels moved by a Liquify gesture, at full resolution, a tile at a time** (LIQUIFY.md §5's
    /// lift, step L4). The gesture's dabs build one inverse map (`LiquifyDabs`, sparse: 512² tiles only where a
    /// pixel moved); the cel's tiers are flattened once into its new picture; then each written map tile is
    /// resampled from the original pixels (`warpThroughMap`, GPU, with the CPU oracle where there is none) into a
    /// tile of its own. `isCancelled` is the checkpoint between tiles. Only once every tile is made are they
    /// written into the new picture — a tile's source may lie under another tile, so the original is read whole
    /// until then. `bridge` carries a pixel to the field's space.
    ///
    /// Working memory is the map's written tiles, one tile's source and result at a time, and the moved tiles held
    /// until written — never a window the size of the gesture's reach, whatever the stroke's length.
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
        let tiles = map.tiles.keys.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.compactMap { index -> CGRect? in
            let rect = map.cellRect(index).intersection(map.rect).intersection(canvas)
            return rect.isNull || rect.isEmpty ? nil : rect
        }
        guard !tiles.isEmpty else { return .unchanged }
        guard !isCancelled() else { return .cancelled }
        let flattened = render(in: canvas)
        guard case .success(let surface) = flattened else {
            if case .failure(.budgetExceeded) = flattened { return .refused }
            if case .failure(.allocationRefused) = flattened { return .refused }
            return .failed
        }
        let written = surface.mutate { context -> Liquified? in
            guard let base = context.data else { return .failed }
            let pixels = Pixels(base: base, bytesPerRow: context.bytesPerRow, canvas: canvas)
            var moved: [(rect: CGRect, bytes: [UInt8], grant: MemoryBudget.Grant)] = []
            for rect in tiles {
                guard !isCancelled() else { return .cancelled }
                guard let bytes = pixels.resampled(rect, through: map, engine: engine) else { return .refused }
                guard !pixels.holds(bytes, at: rect) else { continue }
                guard let grant = MemoryBudget.shared.admit(bytes.count) else { return .refused }
                moved.append((rect, bytes, grant))
            }
            guard !moved.isEmpty else { return .unchanged }
            for tile in moved { pixels.write(tile.bytes, at: tile.rect); tile.grant.release() }
            return nil
        }
        switch written {
        case .failure: return .failed
        case .success(let outcome?): return outcome
        case .success(nil): return .moved(RasterSource.snapshot(of: surface, size: size))
        }
    }

    /// The flattened picture's bytes, premultiplied RGBA8, row 0 the canvas's top — read as the original until
    /// every tile is made, then written.
    private struct Pixels {
        let base: UnsafeMutableRawPointer
        let bytesPerRow: Int
        let canvas: CGRect

        /// **One tile of the lift**: the source pixels its texels read — where the map says their ink came from,
        /// and the bilinear neighbour — resampled through `map` over `rect`. Nil when the memory manager refuses
        /// its working memory.
        func resampled(_ rect: CGRect, through map: WarpMap, engine: MetalWarpEngine?) -> [UInt8]? {
            let width = Int(rect.width), height = Int(rect.height)
            guard let reach = map.sourceBounds(of: rect)?.intersection(canvas), !reach.isNull, !reach.isEmpty else {
                // Every texel reads from outside the canvas: transparent, as the kernel reads it.
                return [UInt8](repeating: 0, count: width * height * 4)
            }
            let sx = Int(reach.minX), sy = Int(reach.minY), sw = Int(reach.width), sh = Int(reach.height)
            guard let grant = MemoryBudget.shared.admit((sw * sh + 2 * width * height) * 4) else { return nil }
            defer { grant.release() }
            let first = base + sy * bytesPerRow + sx * 4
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
                    memcmp(raw.baseAddress! + row * width,
                           base + (Int(rect.minY) + row) * bytesPerRow + Int(rect.minX) * 4, width) == 0
                }
            }
        }

        func write(_ bytes: [UInt8], at rect: CGRect) {
            let width = Int(rect.width) * 4
            bytes.withUnsafeBytes { raw in
                for row in 0..<Int(rect.height) {
                    (base + (Int(rect.minY) + row) * bytesPerRow + Int(rect.minX) * 4)
                        .copyMemory(from: raw.baseAddress! + row * width, byteCount: width)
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
