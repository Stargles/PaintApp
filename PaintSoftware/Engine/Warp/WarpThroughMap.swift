import CoreGraphics
import Metal

/// The parameter block of one `warpThroughMap` dispatch, in `Composite.metal`'s `MapWarpParams` layout.
nonisolated struct MapWarpParams {
    var regionX: Int32, regionY: Int32
    var width: Int32, height: Int32
    var tileX: Int32, tileY: Int32
    var outputX: Int32, outputY: Int32
    var sourceX: Int32, sourceY: Int32
    var hasTile: Int32
    var tileSide: Int32
    var scaleX: Float, scaleY: Float, offsetX: Float, offsetY: Float
    var filter: Int32
}

/// How `warpThroughMap` samples the source (LIQUIFY.md §4): one kernel, two filters.
nonisolated enum WarpFilter: Int32 {
    /// `sampleBilinearTransparent` — Liquify's.
    case bilinear = 0
    /// The Move's Lanczos3, its footprint from the map's per-texel Jacobian — Puppet's (PUPPET_WARP.md §3.5).
    /// A texel holding `WarpMap.noSource` stays clear.
    case lanczos3 = 1
}

/// What a warp through a map came to. Delivered once, on whatever thread the GPU's completion runs — the
/// caller hops to its own lane; nothing here waits for it.
nonisolated enum WarpOutcome {
    /// Premultiplied RGBA8 covering the destination rectangle, row by row.
    case pixels([UInt8])
    /// The cancel token was set before the work was encoded or before its result was read.
    case cancelled
    /// The memory manager refused the working textures, or a map tile could not be held.
    case refused
    /// No GPU path and no usable input (a degenerate rectangle, a short source).
    case failed
}

extension WarpMap {
    /// **`warpThroughMap`, completion-based** (LIQUIFY.md §4; SCHEDULER.md rule 1): resamples `source`
    /// (premultiplied RGBA8 covering `sourceRect`, in source texels) through this map into `destination`
    /// (destination texels, integral), and calls `completion` once with the result. **Never waits**: on the
    /// GPU the command buffer's completion delivers it, so the calling lane is free while the GPU runs (and
    /// holds no R1 slot); with no GPU the CPU oracle runs inline on the caller's (background) thread.
    ///
    /// The working memory — source and result textures and the readback — is admitted whole before anything
    /// is allocated, in the asking job's class (SCHEDULER.md rule 5), and given back when the result is
    /// delivered. A `cancel` set meanwhile (rule 4) skips the encode or the readback.
    func warp(source: [UInt8], sourceRect: CGRect, destination: CGRect, filter: WarpFilter = .bilinear,
              cancel: CancelToken? = nil, engine: MetalWarpEngine? = MetalWarpEngine.shared,
              completion: @escaping (WarpOutcome) -> Void) {
        guard sourceRect == sourceRect.integral, destination == destination.integral,
              !sourceRect.isEmpty, !destination.isEmpty,
              source.count >= Int(sourceRect.width) * Int(sourceRect.height) * 4 else { return completion(.failed) }
        guard cancel?.isCancelled != true else { return completion(.cancelled) }
        guard let engine, engine.mapState != nil else {
            return completion(referenceWarp(source: source, sourceRect: sourceRect, destination: destination)
                .map(WarpOutcome.pixels) ?? .failed)
        }
        engine.warpThroughMap(self, source: source, sourceRect: sourceRect, destination: destination,
                              filter: filter, cancel: cancel, completion: completion)
    }
}

extension MetalWarpEngine {
    /// The bytes-in, bytes-out form: upload, encode, and read back in the GPU's completion handler.
    func warpThroughMap(_ map: WarpMap, source: [UInt8], sourceRect: CGRect, destination: CGRect,
                        filter: WarpFilter = .bilinear, cancel: CancelToken?, completion: @escaping (WarpOutcome) -> Void) {
        let sw = Int(sourceRect.width), sh = Int(sourceRect.height)
        let dw = Int(destination.width), dh = Int(destination.height)
        // Source texture, result texture, the readback array.
        let (texels, overflow) = (sw * sh).addingReportingOverflow(2 * dw * dh)
        guard !overflow, texels < Int.max / 4 else { return completion(.failed) }
        guard let working = MemoryBudget.shared.admit(texels * 4) else { return completion(.refused) }
        guard let input = makeTexture(width: sw, height: sh, usage: [.shaderRead]),
              let output = makeTexture(width: dw, height: dh, usage: [.shaderWrite]),
              let commands = queue.makeCommandBuffer() else { working.release(); return completion(.failed) }
        source.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            input.replace(region: MTLRegionMake2D(0, 0, sw, sh), mipmapLevel: 0, withBytes: base, bytesPerRow: sw * 4)
        }
        guard encodeWarpThroughMap(map, source: input, sourceOrigin: (Int(sourceRect.minX), Int(sourceRect.minY)),
                                   destination: destination, into: output, at: (0, 0), filter: filter,
                                   commands: commands) else {
            working.release(); return completion(.refused)
        }
        commands.addCompletedHandler { done in
            defer { working.release() }
            guard done.error == nil else { return completion(.failed) }
            guard cancel?.isCancelled != true else { return completion(.cancelled) }
            var pixels = [UInt8](repeating: 0, count: dw * dh * 4)
            pixels.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return }
                output.getBytes(base, bytesPerRow: dw * 4, from: MTLRegionMake2D(0, 0, dw, dh), mipmapLevel: 0)
            }
            completion(.pixels(pixels))
        }
        commands.commit()
    }

    /// **The texture form, for a lane that keeps its own textures** (the live picture, a lift tile): encodes
    /// `destination` (destination texels) of `map` resampled from `source` (whose first texel is source texel
    /// `sourceOrigin`) into `result` starting at `outputOrigin`. One dispatch per map tile cell the rectangle
    /// touches; an unwritten cell reads the base alone. The tiles read are kept alive until `commands`
    /// completes, so the map's owner may drop the map meanwhile. False — and nothing encoded — when
    /// `destination` does not fit `result` or a tile's GPU view could not be made.
    func encodeWarpThroughMap(_ map: WarpMap, source: MTLTexture, sourceOrigin: (x: Int, y: Int),
                              destination: CGRect, into result: MTLTexture, at outputOrigin: (x: Int, y: Int),
                              filter: WarpFilter = .bilinear, commands: MTLCommandBuffer) -> Bool {
        guard let mapState, destination == destination.integral, !destination.isEmpty,
              outputOrigin.x >= 0, outputOrigin.y >= 0,
              outputOrigin.x + Int(destination.width) <= result.width,
              outputOrigin.y + Int(destination.height) <= result.height else { return false }
        var regions: [(MapWarpParams, MTLBuffer?)] = []
        var held: [WarpMap.Tile] = []
        for index in map.cells(covering: destination) {
            let cell = map.cellRect(index)
            let region = destination.intersection(cell)
            let tile = map.tiles[index]
            var buffer: MTLBuffer?
            if let tile {
                guard let made = self.buffer(for: tile) else { return false }
                buffer = made; held.append(tile)
            }
            regions.append((MapWarpParams(
                regionX: Int32(region.minX), regionY: Int32(region.minY),
                width: Int32(region.width), height: Int32(region.height),
                tileX: Int32(cell.minX), tileY: Int32(cell.minY),
                outputX: Int32(outputOrigin.x + Int(region.minX - destination.minX)),
                outputY: Int32(outputOrigin.y + Int(region.minY - destination.minY)),
                sourceX: Int32(sourceOrigin.x), sourceY: Int32(sourceOrigin.y),
                hasTile: tile == nil ? 0 : 1, tileSide: Int32(WarpMap.tileSide),
                scaleX: map.base.scaleX, scaleY: map.base.scaleY,
                offsetX: map.base.offsetX, offsetY: map.base.offsetY, filter: filter.rawValue), buffer))
        }
        guard let encoder = commands.makeComputeCommandEncoder() else { return false }
        encoder.setComputePipelineState(mapState)
        encoder.setTexture(source, index: 0)
        encoder.setTexture(result, index: 1)
        let tw = min(16, mapState.maxTotalThreadsPerThreadgroup)
        let th = min(16, max(1, mapState.maxTotalThreadsPerThreadgroup / tw))
        for (params, buffer) in regions {
            var params = params
            withUnsafeBytes(of: &params) { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
            // An unwritten cell never reads its tile; the slot still needs a binding.
            encoder.setBuffer(buffer ?? emptyTile, offset: 0, index: 1)
            encoder.dispatchThreads(MTLSize(width: Int(params.width), height: Int(params.height), depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: tw, height: th, depth: 1))
        }
        encoder.endEncoding()
        commands.addCompletedHandler { _ in withExtendedLifetime(held) {} }
        return true
    }

    /// The GPU's view of a tile's displacements, in place — no copy (`WarpMap.Tile` is page-aligned anonymous
    /// memory). Made once per tile; the tile owns the memory and outlives every command buffer that reads it.
    func buffer(for tile: WarpMap.Tile) -> MTLBuffer? {
        if let made = tile.gpuBuffer { return made }
        guard let base = tile.displacements.baseAddress else { return nil }
        let made = device.makeBuffer(bytesNoCopy: UnsafeMutableRawPointer(base), length: WarpMap.Tile.byteCount,
                                     options: .storageModeShared, deallocator: nil)
        tile.gpuBuffer = made
        return made
    }
}
