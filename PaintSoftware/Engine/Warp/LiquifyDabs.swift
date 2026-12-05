import CoreGraphics
import Metal

/// **Liquify's map producer** (LIQUIFY.md §3 rule 4, §4): a gesture's dabs written into a `WarpMap`, dab by dab, as
/// `M ← M ∘ D⁻¹` over each dab's footprint. The picture is then the original pixels resampled **once** through `M`
/// (`warpThroughMap`), so no blur accumulates however long the stroke, and the work for a dab is its footprint, never
/// the stroke so far.
///
/// The map lives in pixel space (the cel's texels); the field in the space the artist dragged in. `Space` relates
/// them — the identity for an unposed cel. `D⁻¹` keeps each dab's footprint (a point the dab moves comes from inside
/// it), so a dab reads and writes only its own texels plus one for the bilinear read.
///
/// Two producers, one rule: `referenceApply` on the CPU in double precision (the oracle, and the path with no
/// GPU), and `MetalWarpEngine.encodeLiquifyDabs` — the `liquifyDab` kernel — on the GPU in Float.
nonisolated enum LiquifyDabs {
    /// Pixel space to field space and back. Nil arms are the identity.
    struct Space {
        let toField: PoseMap?
        let toPixels: PoseMap?
        static let identity = Space(toField: nil, toPixels: nil)

        /// `bridge` carries a pixel to the field. Nil when it cannot be inverted.
        init?(bridge: PoseMap?) {
            guard let bridge, !bridge.isIdentity else { self = .identity; return }
            guard let inverse = bridge.inverse else { return nil }
            self.init(toField: bridge, toPixels: inverse)
        }

        private init(toField: PoseMap?, toPixels: PoseMap?) {
            self.toField = toField; self.toPixels = toPixels
        }

        func field(_ pixel: CGPoint) -> CGPoint? { toField.map { $0.applied(to: pixel) } ?? pixel }
        func pixel(_ field: CGPoint) -> CGPoint? { toPixels.map { $0.applied(to: field) } ?? field }

        /// The integral pixel rectangle holding `rect` (field space) and the texel a bilinear read beside it needs.
        /// Nil when the map cannot carry a corner (behind a keystone's horizon).
        func pixelRect(holding rect: CGRect) -> CGRect? {
            pixelBounds(of: rect)?.insetBy(dx: -1, dy: -1).integral
        }

        /// The pixels of `rect` (field space): its bounds in pixel space, integral, with no apron.
        func pixelBounds(of rect: CGRect) -> CGRect? {
            guard !rect.isNull else { return nil }
            var box = rect
            if let toPixels {
                let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                               CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
                let mapped = corners.compactMap { toPixels.applied(to: $0) }
                guard mapped.count == 4, mapped.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
                box = mapped.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            }
            return box.integral
        }
    }

    /// Each dab's pixel footprint, in order; nil when one cannot be carried into pixel space.
    static func footprints(of field: LiquifyField, in space: Space) -> [CGRect]? {
        var result: [CGRect] = []
        result.reserveCapacity(field.steps.count)
        for step in field.steps {
            guard let rect = space.pixelRect(holding: step.bounds) else { return nil }
            result.append(rect)
        }
        return result
    }

    /// The map a gesture needs: every texel any dab can move, at the identity base. Nil for a gesture that moves
    /// nothing. Not clipped to the canvas — ink carried past the edge and back is still ink.
    static func makeMap(for field: LiquifyField, in space: Space) -> WarpMap? {
        guard !field.isEmpty, let footprints = footprints(of: field, in: space) else { return nil }
        let rect = footprints.reduce(CGRect.null) { $0.union($1) }
        return WarpMap(rect: rect)
    }

    // MARK: The CPU reference

    /// Where the field point `z` came from before `step`: its substeps undone last first, each by fixed-point
    /// iteration (contracting by `LiquifyField`'s substep bound). `z` itself when the dab does not move it.
    static func inverse(_ step: LiquifyField.Step, of field: LiquifyField, at z: CGPoint) -> CGPoint {
        var x = z
        for substep in stride(from: step.substeps - 1, through: 0, by: -1) {
            let target = x
            for _ in 0..<32 {
                let d = field.displacement(step, substep: substep, at: x)
                let next = CGPoint(x: target.x - d.x, y: target.y - d.y)
                let change = (next.x - x.x) * (next.x - x.x) + (next.y - x.y) * (next.y - x.y)
                x = next
                if change < 1e-20 { break }
            }
        }
        return x
    }

    /// The side of the scratch rectangle a batch of dabs shares: a megapixel, or the largest dab.
    static func batchSide(_ clipped: [CGRect]) -> Int {
        max(1024, clipped.reduce(0) { max($0, Int($1.isNull ? 0 : max($1.width, $1.height))) })
    }

    /// **The CPU producer**: `field`'s dabs composed into `map`, a batch at a time (`batches`). Per texel, every dab
    /// of the batch is undone exactly — last first — and the map before the batch is read **once**, bilinearly,
    /// where the texel's ink then was. One read per batch, not per dab: a bilinear read per dab blurs the steep
    /// band a grab sweeps up ahead of the pen back into its rigid core a texel a dab, until the pen's texel reads
    /// ink from far ahead (MEASURED before this: 35 px off for Round Soft after a 300 px drag, against < 0.001 px
    /// through the forward field). False when a tile was refused or a point could not be carried between the
    /// spaces; the map is then incomplete and the caller discards it.
    @discardableResult
    static func referenceApply(_ field: LiquifyField, in space: Space, to map: WarpMap) -> Bool {
        guard let footprints = footprints(of: field, in: space) else { return false }
        let clipped = footprints.map { $0.intersection(map.rect) }
        for batch in batches(clipped, side: batchSide(clipped)) {
            let region = batch.union.intersection(map.rect)
            guard !region.isNull, !region.isEmpty else { continue }
            let x0 = Int(region.minX), y0 = Int(region.minY), width = Int(region.width), height = Int(region.height)
            var values = [SIMD2<Float>](repeating: .zero, count: width * height)
            var failed = false
            for row in 0..<height {
                for column in 0..<width {
                    let tx = x0 + column, ty = y0 + row
                    let p = CGPoint(x: CGFloat(tx) + 0.5, y: CGFloat(ty) + 0.5)
                    guard let z = space.field(p) else { failed = true; continue }
                    var origin = z
                    for index in batch.range.reversed() where field.steps[index].bounds.insetBy(dx: -1, dy: -1).contains(origin) {
                        origin = inverse(field.steps[index], of: field, at: origin)
                    }
                    if origin == z { values[row * width + column] = map.displacement(x: tx, y: ty); continue }
                    guard let q = space.pixel(origin) else { failed = true; continue }
                    let old = bilinearDisplacement(map, at: CGPoint(x: q.x - 0.5, y: q.y - 0.5))
                    values[row * width + column] = SIMD2<Float>(Float(old.x + q.x - p.x), Float(old.y + q.y - p.y))
                }
            }
            guard !failed, map.writeDisplacements(over: region, { values[($1 - y0) * width + ($0 - x0)] }) else { return false }
        }
        return true
    }

    /// The map's displacement between texel centres, `position` in texel-corner coordinates less a half — what the
    /// kernel's `sampleBilinearTransparent` reads, in double precision.
    static func bilinearDisplacement(_ map: WarpMap, at position: CGPoint) -> CGPoint {
        let bx = floor(position.x), by = floor(position.y)
        let fx = position.x - bx, fy = position.y - by
        let x = Int(bx), y = Int(by)
        func read(_ x: Int, _ y: Int) -> CGPoint {
            let d = map.displacement(x: x, y: y)
            return CGPoint(x: CGFloat(d.x), y: CGFloat(d.y))
        }
        let a = read(x, y), b = read(x + 1, y), c = read(x, y + 1), d = read(x + 1, y + 1)
        return CGPoint(x: (a.x * (1 - fx) + b.x * fx) * (1 - fy) + (c.x * (1 - fx) + d.x * fx) * fy,
                       y: (a.y * (1 - fx) + b.y * fx) * (1 - fy) + (c.y * (1 - fx) + d.y * fx) * fy)
    }

    // MARK: Pictures

    /// **The picture on the GPU**: `bytes` (premultiplied RGBA8 covering `sourceRect`) resampled through `map` once
    /// the gesture's dabs are in it, over `destination` — the dabs and the resample in one command buffer, waited
    /// for on the calling (background) lane. Nil when the GPU path refuses; the caller takes `referencePicture`.
    static func picture(_ bytes: [UInt8], sourceRect: CGRect, through map: WarpMap, field: LiquifyField,
                             space: Space, destination: CGRect, engine: MetalWarpEngine? = MetalWarpEngine.shared) -> [UInt8]? {
        let sw = Int(sourceRect.width), sh = Int(sourceRect.height)
        let width = Int(destination.width), height = Int(destination.height)
        guard let engine, engine.mapState != nil,
              let input = engine.makeTexture(width: sw, height: sh, usage: [.shaderRead]),
              let output = engine.makeTexture(width: width, height: height, usage: [.shaderWrite]),
              let commands = engine.queue.makeCommandBuffer(),
              let grant = engine.encodeLiquifyDabs(field, in: space, into: map, commands: commands) else { return nil }
        defer { grant.release() }
        bytes.withUnsafeBytes { raw in
            input.replace(region: MTLRegionMake2D(0, 0, sw, sh), mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: sw * 4)
        }
        guard engine.encodeWarpThroughMap(map, source: input, sourceOrigin: (Int(sourceRect.minX), Int(sourceRect.minY)),
                                          destination: destination, into: output, at: (0, 0), commands: commands) else {
            return nil
        }
        let done = DispatchSemaphore(value: 0)
        commands.addCompletedHandler { _ in done.signal() }
        commands.commit()
        done.wait()
        guard commands.error == nil else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            output.getBytes(raw.baseAddress!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        return pixels
    }

    /// **The picture on the CPU** — the path with no GPU, and the oracle the GPU path is tested against: the CPU
    /// producer into a fresh map, then `WarpMap.referenceWarp`.
    static func referencePicture(_ bytes: [UInt8], sourceRect: CGRect, field: LiquifyField,
                                 space: Space, destination: CGRect) -> [UInt8]? {
        guard let map = makeMap(for: field, in: space), referenceApply(field, in: space, to: map) else { return nil }
        return map.referenceWarp(source: bytes, sourceRect: sourceRect, destination: destination)
    }

    // MARK: The selection's wall, for the GPU

    /// **The selection as a coverage picture in field space**, one byte a point over `rect` (integral): 0 outside,
    /// rising over the 1.5 points inside the edge to 255. Bilinear reads of it are positive only strictly inside
    /// the selection — every texel of a bilinear cell with a positive corner lies more than 1.5 − √2 points inside —
    /// so the kernel's wall never lets a point outside move. The CPU field's own wall is analytic.
    static func selectionCoverage(_ field: LiquifyField, over rect: CGRect) -> [UInt8]? {
        guard let selection = field.selection, rect == rect.integral, !rect.isEmpty else { return nil }
        let width = Int(rect.width), height = Int(rect.height)
        var bytes = [UInt8](repeating: 0, count: width * height)
        let filled: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.setShouldAntialias(false)
            // Row 0 of memory is the rectangle's top: flip, then put the rectangle's origin at the corner.
            context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: 1, y: -1)
            context.translateBy(x: -rect.minX, y: -rect.minY)
            context.addPath(selection)
            context.setFillColor(gray: 1, alpha: 1)
            context.fillPath(using: VectorCanvas.lassoFillRule)
            return true
        }
        guard filled else { return nil }
        // Near the edge, the ramp: at most 1.5 points of distance less the flattening error, never more than the
        // fill said (a centre the fill left outside stays outside).
        for edge in field.selectionSegments {
            let length = hypot(edge.b.x - edge.a.x, edge.b.y - edge.a.y)
            let pieces = max(1, Int(ceil(length / 4)))
            for piece in 0..<pieces {
                let t0 = CGFloat(piece) / CGFloat(pieces), t1 = CGFloat(piece + 1) / CGFloat(pieces)
                let a = CGPoint(x: edge.a.x + (edge.b.x - edge.a.x) * t0, y: edge.a.y + (edge.b.y - edge.a.y) * t0)
                let b = CGPoint(x: edge.a.x + (edge.b.x - edge.a.x) * t1, y: edge.a.y + (edge.b.y - edge.a.y) * t1)
                let reach = 3 + edge.error
                let loX = max(0, Int(floor(min(a.x, b.x) - reach - rect.minX)))
                let hiX = min(width - 1, Int(ceil(max(a.x, b.x) + reach - rect.minX)))
                let loY = max(0, Int(floor(min(a.y, b.y) - reach - rect.minY)))
                let hiY = min(height - 1, Int(ceil(max(a.y, b.y) + reach - rect.minY)))
                guard loX <= hiX, loY <= hiY else { continue }
                for y in loY...hiY {
                    for x in loX...hiX where bytes[y * width + x] != 0 {
                        let centre = CGPoint(x: rect.minX + CGFloat(x) + 0.5, y: rect.minY + CGFloat(y) + 0.5)
                        let distance = sqrt(StrokeGeometry.distanceSquared(from: centre, toSegment: edge.a, edge.b))
                        let ramp = min(1, max(0, distance - edge.error - 1.5))
                        bytes[y * width + x] = min(bytes[y * width + x], UInt8((ramp * 255).rounded()))
                    }
                }
            }
        }
        // The fill wrote 255 inside; a ramp of 1 is 255 too.
        return bytes
    }

    // MARK: The GPU's parameter blocks (Composite.metal's layouts, scalars only)

    struct Params {
        var mode: Int32, power: Float
        var hasBridge: Int32
        var toField: (Float, Float, Float, Float, Float, Float, Float, Float, Float)
        var toPixels: (Float, Float, Float, Float, Float, Float, Float, Float, Float)
        var hasPaper: Int32
        var paperSide: Float, paperDepth: Float, paperPhaseX: Float, paperPhaseY: Float
        var hasSelection: Int32
        var selectionX: Float, selectionY: Float
    }

    struct Dab {
        var centreX: Float, centreY: Float, travelX: Float, travelY: Float
        var boxMinX: Float, boxMinY: Float, boxMaxX: Float, boxMaxY: Float
        var radius: Float, alpha: Float, hardness: Float, cosine: Float, sine: Float, tipCentre: Float, grabCore: Float
        var kind: Int32, substeps: Int32
        var regionX: Int32, regionY: Int32, regionWidth: Int32, regionHeight: Int32
    }

    struct CopyParams {
        var regionX: Int32, regionY: Int32, width: Int32, height: Int32
        var tileX: Int32, tileY: Int32, tileSide: Int32, hasTile: Int32
        var scratchX: Int32, scratchY: Int32
    }

    /// One batch's dispatch: the texels it writes (scratch texels) and how many dabs its buffer holds.
    struct BatchShape {
        var regionX: Int32, regionY: Int32, width: Int32, height: Int32, count: Int32
    }

    static func modeIndex(_ mode: LiquifyMode) -> Int32 {
        switch mode { case .push: return 0; case .pinch: return 1; case .expand: return 2; case .twirl: return 3 }
    }

    static func floats(_ h: Homography) -> (Float, Float, Float, Float, Float, Float, Float, Float, Float) {
        (Float(h.a), Float(h.b), Float(h.c), Float(h.d), Float(h.e), Float(h.f), Float(h.g), Float(h.h), Float(h.i))
    }

    /// Consecutive dabs grouped so each group's footprints fit one scratch rectangle of at most `side` a side.
    static func batches(_ footprints: [CGRect], side: Int) -> [(range: Range<Int>, union: CGRect)] {
        var result: [(Range<Int>, CGRect)] = []
        var start = 0, union = CGRect.null
        for (index, rect) in footprints.enumerated() {
            let grown = union.isNull ? rect : union.union(rect)
            if !union.isNull, Int(grown.width) > side || Int(grown.height) > side {
                result.append((start..<index, union))
                start = index; union = rect
            } else { union = grown }
        }
        if start < footprints.count { result.append((start..<footprints.count, union)) }
        return result
    }
}

extension WarpMap {
    /// The displacement written at texel `(x, y)`; zero outside every written tile.
    func displacement(x: Int, y: Int) -> SIMD2<Float> {
        guard let tile = tiles[tileIndex(x: x, y: y)] else { return .zero }
        return tile.displacements[(y - tile.originY) * Self.tileSide + (x - tile.originX)]
    }
}

extension MetalWarpEngine {
    /// **`liquifyDabs` on the GPU**: encodes every dab of `field` into `map`, in order, on `commands` — the map's
    /// tiles hold the result once `commands` completes. Dabs go in batches whose footprints share one scratch
    /// rectangle: gather the map there, run the batch in one dispatch — per texel every dab undone exactly, last
    /// first, then the old map read once (`referenceApply` says why once) — and scatter the result back.
    ///
    /// Returns the grant for its working textures, to release when `commands` completes; nil — with nothing
    /// encoded — when the GPU path is missing, the memory manager refuses, a tile cannot be held, or the gesture
    /// uses more than one tip image (the caller then takes the CPU reference).
    func encodeLiquifyDabs(_ field: LiquifyField, in space: LiquifyDabs.Space, into map: WarpMap,
                           commands: MTLCommandBuffer) -> MemoryBudget.Grant? {
        guard let dabState = liquifyBatchState, let gatherState = mapGatherState, let scatterState = mapScatterState,
              let footprints = LiquifyDabs.footprints(of: field, in: space) else { return nil }
        let tipMasks = Set(field.steps.compactMap { step -> Int? in
            if case .image(let mask?, _, _, _) = step.tip { return mask } else { return nil }
        })
        guard tipMasks.count <= 1 else { return nil }
        let clipped = footprints.map { $0.intersection(map.rect) }
        let batches = LiquifyDabs.batches(clipped, side: LiquifyDabs.batchSide(clipped))
        let scratches = batches.map { $0.union.insetBy(dx: -2, dy: -2) }
        let scratchWidth = scratches.reduce(1) { max($0, Int($1.width)) }
        let scratchHeight = scratches.reduce(1) { max($0, Int($1.height)) }
        var selectionRect = CGRect.null, selectionBytes: [UInt8]?
        if field.selection != nil {
            selectionRect = field.bounds.insetBy(dx: -3, dy: -3).integral
            selectionBytes = LiquifyDabs.selectionCoverage(field, over: selectionRect)
            guard selectionBytes != nil else { return nil }
        }
        let tipMask = tipMasks.first.map { field.masks[$0] }
        let paperMask = field.paper.map { field.masks[$0.mask] }
        let bytes = 2 * scratchWidth * scratchHeight * 8 + (selectionBytes?.count ?? 0)
            + (tipMask?.bytes.count ?? 0) + (paperMask?.bytes.count ?? 0)
        guard let grant = MemoryBudget.shared.admit(bytes) else { return nil }
        func r8(_ width: Int, _ height: Int, _ values: [UInt8]?) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: max(1, width),
                                                                      height: max(1, height), mipmapped: false)
            descriptor.usage = [.shaderRead]
            descriptor.storageMode = .shared
            guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
            if let values {
                values.withUnsafeBytes { raw in
                    texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                                    withBytes: raw.baseAddress!, bytesPerRow: width)
                }
            }
            return texture
        }
        let scratch = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg32Float, width: scratchWidth,
                                                               height: scratchHeight, mipmapped: false)
        scratch.usage = [.shaderRead, .shaderWrite]
        scratch.storageMode = .private
        guard let first = device.makeTexture(descriptor: scratch), let second = device.makeTexture(descriptor: scratch),
              let tipTexture = tipMask.map({ r8($0.width, $0.height, $0.bytes) }) ?? r8(1, 1, nil),
              let paperTexture = paperMask.map({ r8($0.width, $0.height, $0.bytes) }) ?? r8(1, 1, nil),
              let selectionTexture = selectionBytes.map({ r8(Int(selectionRect.width), Int(selectionRect.height), $0) }) ?? r8(1, 1, nil)
        else { grant.release(); return nil }
        // Every tile a batch writes, held before anything is encoded: a refusal encodes nothing.
        var held: [WarpMap.Tile] = []
        for batch in batches {
            for index in map.cells(covering: batch.union.intersection(map.rect)) {
                guard let tile = map.writableTile(index), buffer(for: tile) != nil else { grant.release(); return nil }
                held.append(tile)
            }
        }
        guard let encoder = commands.makeComputeCommandEncoder() else { grant.release(); return nil }
        var dabBuffers: [MTLBuffer] = []
        func dispatch(_ state: MTLComputePipelineState, width: Int, height: Int) {
            let tw = min(16, state.maxTotalThreadsPerThreadgroup)
            let th = min(16, max(1, state.maxTotalThreadsPerThreadgroup / tw))
            encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: tw, height: th, depth: 1))
        }
        func copy(_ region: CGRect, scratchOrigin: CGPoint, body: (WarpMap.TileIndex, CGRect, inout LiquifyDabs.CopyParams) -> Void) {
            for index in map.cells(covering: region) {
                let cell = map.cellRect(index)
                let part = region.intersection(cell)
                guard !part.isNull, !part.isEmpty else { continue }
                var params = LiquifyDabs.CopyParams(regionX: Int32(part.minX), regionY: Int32(part.minY),
                    width: Int32(part.width), height: Int32(part.height), tileX: Int32(cell.minX), tileY: Int32(cell.minY),
                    tileSide: Int32(WarpMap.tileSide), hasTile: 0,
                    scratchX: Int32(scratchOrigin.x), scratchY: Int32(scratchOrigin.y))
                body(index, part, &params)
            }
        }
        for (batch, area) in zip(batches, scratches) {
            // The field's origin for this batch: Float keeps sub-texel precision near it.
            let fieldOrigin = space.field(CGPoint(x: area.minX, y: area.minY)) ?? CGPoint(x: area.minX, y: area.minY)
            let local = Homography(a: 1, b: 0, c: area.minX, d: 0, e: 1, f: area.minY, g: 0, h: 0, i: 1)
            let toLocalField = Homography(a: 1, b: 0, c: -fieldOrigin.x, d: 0, e: 1, f: -fieldOrigin.y, g: 0, h: 0, i: 1)
            let toField = toLocalField * (space.toField?.homography ?? .identity) * local
            guard let toPixels = toField.inverse else { encoder.endEncoding(); grant.release(); return nil }
            var params = LiquifyDabs.Params(mode: LiquifyDabs.modeIndex(field.mode), power: Float(field.power),
                hasBridge: space.toField == nil ? 0 : 1,
                toField: LiquifyDabs.floats(toField), toPixels: LiquifyDabs.floats(toPixels),
                hasPaper: field.paper == nil ? 0 : 1,
                paperSide: Float(field.paper?.side ?? 1), paperDepth: Float(field.paper?.depth ?? 0),
                paperPhaseX: Float(field.paper.map { fieldOrigin.x / $0.side - floor(fieldOrigin.x / $0.side) } ?? 0),
                paperPhaseY: Float(field.paper.map { fieldOrigin.y / $0.side - floor(fieldOrigin.y / $0.side) } ?? 0),
                hasSelection: selectionBytes == nil ? 0 : 1,
                selectionX: Float(selectionRect.isNull ? 0 : selectionRect.minX - fieldOrigin.x),
                selectionY: Float(selectionRect.isNull ? 0 : selectionRect.minY - fieldOrigin.y))
            encoder.setComputePipelineState(gatherState)
            encoder.setTexture(first, index: 0); encoder.setTexture(second, index: 1)
            copy(area, scratchOrigin: area.origin) { index, part, copy in
                let tile = map.tiles[index]
                copy.hasTile = tile == nil ? 0 : 1
                withUnsafeBytes(of: &copy) { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
                encoder.setBuffer(tile.flatMap { buffer(for: $0) } ?? emptyTile, offset: 0, index: 1)
                dispatch(gatherState, width: Int(part.width), height: Int(part.height))
            }
            encoder.setComputePipelineState(dabState)
            encoder.setTexture(tipTexture, index: 2); encoder.setTexture(paperTexture, index: 3)
            encoder.setTexture(selectionTexture, index: 4)
            withUnsafeBytes(of: &params) { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
            var dabs: [LiquifyDabs.Dab] = []
            for index in batch.range {
                let footprint = clipped[index]
                guard !footprint.isNull, !footprint.isEmpty else { continue }
                let step = field.steps[index]
                var kind: Int32 = 0, hardness: CGFloat = 0, cosine: CGFloat = 1, sine: CGFloat = 0, centre: CGFloat = 1
                switch step.tip {
                case .round(let h): kind = 1; hardness = h
                case .image(let mask, let c, let s, let middle):
                    kind = mask == nil ? 0 : 2; cosine = c; sine = s; centre = middle
                }
                dabs.append(LiquifyDabs.Dab(
                    centreX: Float(step.center.x - fieldOrigin.x), centreY: Float(step.center.y - fieldOrigin.y),
                    travelX: Float(step.travel.x), travelY: Float(step.travel.y),
                    boxMinX: Float(step.box.minX - fieldOrigin.x), boxMinY: Float(step.box.minY - fieldOrigin.y),
                    boxMaxX: Float(step.box.maxX - fieldOrigin.x), boxMaxY: Float(step.box.maxY - fieldOrigin.y),
                    radius: Float(step.radius), alpha: Float(step.alpha), hardness: Float(hardness),
                    cosine: Float(cosine), sine: Float(sine), tipCentre: Float(centre),
                    grabCore: Float(LiquifyField.grabCore(radius: step.radius)),
                    kind: kind, substeps: Int32(step.substeps), regionX: 0, regionY: 0, regionWidth: 0, regionHeight: 0))
            }
            let region = batch.union.intersection(area)
            guard !dabs.isEmpty, !region.isNull, !region.isEmpty,
                  let dabBuffer = dabs.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count,
                                                                         options: .storageModeShared) })
            else { continue }
            dabBuffers.append(dabBuffer)
            var shape = LiquifyDabs.BatchShape(regionX: Int32(region.minX - area.minX), regionY: Int32(region.minY - area.minY),
                width: Int32(region.width), height: Int32(region.height), count: Int32(dabs.count))
            encoder.setTexture(first, index: 0); encoder.setTexture(second, index: 1)
            encoder.setBuffer(dabBuffer, offset: 0, index: 1)
            withUnsafeBytes(of: &shape) { encoder.setBytes($0.baseAddress!, length: $0.count, index: 2) }
            dispatch(dabState, width: Int(region.width), height: Int(region.height))
            let source = second
            encoder.setComputePipelineState(scatterState)
            encoder.setTexture(source, index: 0)
            copy(batch.union.intersection(map.rect), scratchOrigin: area.origin) { index, part, copy in
                copy.hasTile = 1
                withUnsafeBytes(of: &copy) { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
                encoder.setBuffer(map.tiles[index].flatMap { buffer(for: $0) }, offset: 0, index: 1)
                dispatch(scatterState, width: Int(part.width), height: Int(part.height))
            }
        }
        encoder.endEncoding()
        commands.addCompletedHandler { _ in
            withExtendedLifetime((held, first, second, tipTexture, paperTexture, selectionTexture, dabBuffers)) {}
        }
        return grant
    }
}
