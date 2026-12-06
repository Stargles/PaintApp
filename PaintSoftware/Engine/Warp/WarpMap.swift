import CoreGraphics
import Darwin
import Metal

/// **An inverse map over a rectangle of destination texels** — for each destination texel, where in the
/// source its ink comes from (LIQUIFY.md §4). The raster half of the warp stage: a map producer writes it
/// (Liquify's dabs, Puppet's lattice), `warpThroughMap` resamples a picture through it once.
///
/// **Stored as a base plus displacements.** Every texel's source is `base(y) + d(y)`: `base` is the affine
/// that relates the two grids when nothing moved (the same grid: identity; a live map at display resolution
/// over a full-resolution source: a scale), and `d` is what the producer wrote. `d` lives in 512² tiles
/// allocated only where something was written, so a map that moved one brush's worth of ink holds one or two
/// tiles, whatever the rectangle — an unwritten tile is the base exactly, with no memory behind it.
///
/// **RG32Float**, eight bytes a texel: a grab can carry ink thousands of texels, and half floats lose whole
/// texels above 2048 (LIQUIFY.md §4).
///
/// **One owner at a time.** A map is written by the lane that owns it and read by the GPU between that lane's
/// commits; nothing here locks. A dispatch that reads it keeps the tiles it read alive until the GPU is done
/// (`MetalWarpEngine.encodeWarpThroughMap`), so the owner may drop the map at any time.
nonisolated final class WarpMap {
    static let tileSide = 512

    /// `source = scale · destination + offset`, per axis, in texel coordinates (a texel's centre is at
    /// `i + 0.5`). Float, because the kernel reads exactly these four numbers.
    struct Base: Equatable {
        var scaleX: Float = 1, scaleY: Float = 1
        var offsetX: Float = 0, offsetY: Float = 0
        static let identity = Base()
    }

    struct TileIndex: Hashable {
        let x: Int, y: Int
    }

    /// 512² displacements, zero until written. Page-aligned anonymous memory, so the GPU reads it in place
    /// (`makeBuffer(bytesNoCopy:)`) and an untouched page costs nothing until it is written.
    final class Tile {
        static let byteCount = WarpMap.tileSide * WarpMap.tileSide * MemoryLayout<SIMD2<Float>>.stride
        let index: TileIndex
        /// The tile's first texel, in the map's destination texel space.
        let originX: Int, originY: Int
        let displacements: UnsafeMutableBufferPointer<SIMD2<Float>>
        private let grant: MemoryBudget.Grant
        /// The GPU's view of `displacements`, made once (`MetalWarpEngine.buffer(for:)`).
        var gpuBuffer: MTLBuffer?

        fileprivate init?(index: TileIndex, originX: Int, originY: Int) {
            guard let grant = MemoryBudget.shared.admit(Self.byteCount) else { return nil }
            let raw = mmap(nil, Self.byteCount, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
            guard let raw, raw != MAP_FAILED else { return nil }
            let typed = raw.bindMemory(to: SIMD2<Float>.self, capacity: WarpMap.tileSide * WarpMap.tileSide)
            displacements = UnsafeMutableBufferPointer(start: typed, count: WarpMap.tileSide * WarpMap.tileSide)
            self.index = index; self.originX = originX; self.originY = originY
            self.grant = grant
        }

        deinit {
            gpuBuffer = nil
            munmap(UnsafeMutableRawPointer(displacements.baseAddress), Self.byteCount)
            grant.release()
        }
    }

    /// **A displacement meaning "no ink comes here"** — a producer writes it where nothing maps (Puppet's
    /// texels outside every bent cell). The source it names is far outside any picture, so every filter
    /// reads it as clear; the Lanczos filter also leaves it out of its neighbours' Jacobian.
    static let noSource = SIMD2<Float>(-1e9, -1e9)

    /// The destination texels this map may move, integral. Texels outside it are the base.
    let rect: CGRect
    let base: Base
    private(set) var tiles: [TileIndex: Tile] = [:]

    /// Nil for an empty, non-integral or non-finite rectangle.
    init?(rect: CGRect, base: Base = .identity) {
        let limit = CGFloat(Int32.max / 4)
        guard !rect.isNull, !rect.isEmpty, rect == rect.integral,
              [rect.minX, rect.minY, rect.maxX, rect.maxY].allSatisfy({ $0.isFinite && abs($0) < limit }),
              [base.scaleX, base.scaleY, base.offsetX, base.offsetY].allSatisfy(\.isFinite) else { return nil }
        self.rect = rect
        self.base = base
    }

    /// Bytes this map holds, all of it granted by `MemoryBudget`.
    var heldBytes: Int { tiles.count * Tile.byteCount }

    /// The tile cell holding destination texel `(x, y)`. Cells tile the whole plane from `rect`'s origin;
    /// only cells inside `rect` are ever allocated.
    func tileIndex(x: Int, y: Int) -> TileIndex {
        let side = Self.tileSide
        let dx = x - Int(rect.minX), dy = y - Int(rect.minY)
        return TileIndex(x: dx >= 0 ? dx / side : -((side - 1 - dx) / side),
                         y: dy >= 0 ? dy / side : -((side - 1 - dy) / side))
    }

    /// The destination texels tile cell `index` covers (not clipped to `rect`).
    func cellRect(_ index: TileIndex) -> CGRect {
        CGRect(x: Int(rect.minX) + index.x * Self.tileSide, y: Int(rect.minY) + index.y * Self.tileSide,
               width: Self.tileSide, height: Self.tileSide)
    }

    /// Every tile cell `region` touches, row by row.
    func cells(covering region: CGRect) -> [TileIndex] {
        guard !region.isNull, !region.isEmpty else { return [] }
        let low = tileIndex(x: Int(region.minX), y: Int(region.minY))
        let high = tileIndex(x: Int(region.maxX) - 1, y: Int(region.maxY) - 1)
        return (low.y...high.y).flatMap { y in (low.x...high.x).map { TileIndex(x: $0, y: y) } }
    }

    /// The tile at `index`, allocated zeroed on first use. Nil outside `rect`, or when the memory manager
    /// refuses its two megabytes — the caller then has no map to draw from and says so, never draws a part.
    func writableTile(_ index: TileIndex) -> Tile? {
        if let tile = tiles[index] { return tile }
        let cell = cellRect(index)
        guard cell.intersects(rect),
              let tile = Tile(index: index, originX: Int(cell.minX), originY: Int(cell.minY)) else { return nil }
        tiles[index] = tile
        return tile
    }

    /// **The CPU producer's write**: `displacement(x, y)` for every texel of `region ∩ rect`, in source
    /// texels. False when a tile was refused; the map is then incomplete and the caller discards it.
    @discardableResult
    func writeDisplacements(over region: CGRect, _ displacement: (_ x: Int, _ y: Int) -> SIMD2<Float>) -> Bool {
        let clipped = region.integral.intersection(rect)
        guard !clipped.isNull, !clipped.isEmpty else { return true }
        for index in cells(covering: clipped) {
            guard let tile = writableTile(index) else { return false }
            let part = clipped.intersection(cellRect(index))
            for y in Int(part.minY)..<Int(part.maxY) {
                let row = (y - tile.originY) * Self.tileSide - tile.originX
                for x in Int(part.minX)..<Int(part.maxX) { tile.displacements[row + x] = displacement(x, y) }
            }
        }
        return true
    }

    /// **The per-texel rule**, in the kernel's arithmetic to the bit: for the destination texel whose
    /// centre is `centre`, the source point (texel coordinates) its ink comes from.
    ///
    /// `fma(scale, centre, offset) + d`, all in Float — `warpThroughMap` in `Composite.metal` reads the same
    /// numbers and does the same two roundings, so the CPU oracle and the GPU disagree only in the bilinear
    /// blend after this, never in where they sample.
    func source(at centre: CGPoint) -> SIMD2<Float> {
        let p = SIMD2<Float>(Float(centre.x), Float(centre.y))
        var s = SIMD2<Float>(base.offsetX, base.offsetY)
            .addingProduct(SIMD2<Float>(base.scaleX, base.scaleY), p)
        let x = Int(centre.x.rounded(.down)), y = Int(centre.y.rounded(.down))
        if let tile = tiles[tileIndex(x: x, y: y)] {
            s += tile.displacements[(y - tile.originY) * Self.tileSide + (x - tile.originX)]
        }
        return s
    }

    /// **The source texels the destination texels of `rect` read** — each texel's source point (`source(at:)`'s
    /// arithmetic) and the texel after it a bilinear read takes — as an integral rectangle; nil for an empty
    /// `rect` or a non-finite source. What a lift tile uploads (`CelPixelSnapshot.liquified`).
    func sourceBounds(of rect: CGRect) -> CGRect? {
        guard !rect.isNull, !rect.isEmpty, rect == rect.integral else { return nil }
        var low = SIMD2<Float>(repeating: .greatestFiniteMagnitude), high = -low
        let scale = SIMD2<Float>(base.scaleX, base.scaleY), offset = SIMD2<Float>(base.offsetX, base.offsetY)
        for index in cells(covering: rect) {
            let part = rect.intersection(cellRect(index))
            guard !part.isNull, !part.isEmpty else { continue }
            let tile = tiles[index]
            for y in Int(part.minY)..<Int(part.maxY) {
                for x in Int(part.minX)..<Int(part.maxX) {
                    var s = offset.addingProduct(scale, SIMD2<Float>(Float(x) + 0.5, Float(y) + 0.5))
                    if let tile { s += tile.displacements[(y - tile.originY) * Self.tileSide + (x - tile.originX)] }
                    low = pointwiseMin(low, s); high = pointwiseMax(high, s)
                }
            }
        }
        // A bilinear read at `s` takes texels ⌊s − ½⌋ and the one after.
        let minX = (low.x - 0.5).rounded(.down), minY = (low.y - 0.5).rounded(.down)
        let maxX = (high.x - 0.5).rounded(.down) + 2, maxY = (high.y - 0.5).rounded(.down) + 2
        guard [minX, minY, maxX, maxY].allSatisfy(\.isFinite) else { return nil }
        return CGRect(x: CGFloat(minX), y: CGFloat(minY), width: CGFloat(maxX - minX), height: CGFloat(maxY - minY))
    }

    /// **The CPU oracle of `warpThroughMap`** — today's sampler, `ImageWarp.warp(…inverseTexelMap:)`, reading
    /// this map. `source` is premultiplied RGBA8 covering `sourceRect` (source texels); the result covers
    /// `destination` (destination texels, integral). Outside the source is transparent, as in the kernel.
    func referenceWarp(source: [UInt8], sourceRect: CGRect, destination: CGRect) -> [UInt8]? {
        guard sourceRect == sourceRect.integral, destination == destination.integral,
              !destination.isEmpty, !sourceRect.isEmpty else { return nil }
        let sx = Float(sourceRect.minX), sy = Float(sourceRect.minY)
        let dx = destination.minX, dy = destination.minY
        return ImageWarp.warp(source: source, sourceWidth: Int(sourceRect.width), sourceHeight: Int(sourceRect.height),
                              destinationWidth: Int(destination.width), destinationHeight: Int(destination.height)) { local in
            let s = self.source(at: CGPoint(x: local.x + dx, y: local.y + dy))
            // The kernel subtracts the source origin in Float too.
            return CGPoint(x: CGFloat(s.x - sx), y: CGFloat(s.y - sy))
        }
    }
}
