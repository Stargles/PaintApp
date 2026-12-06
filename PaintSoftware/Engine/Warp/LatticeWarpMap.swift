import CoreGraphics
import Foundation

/// **Puppet's raster map producer** (PUPPET_WARP.md §3.5): the bent lattice written as a `WarpMap`, so the
/// lifted picture goes through Liquify's warp stage once (`warpThroughMap`, Lanczos3) — no second deformer.
///
/// For each destination texel the producer finds the bent active cell holding the texel's centre, solves that
/// cell's inverse bilinear (`Lattice.inverseBilinear`, the one `Lattice.warp` inverts) to the rest point, and
/// carries the rest point into the source picture's texels. So a pixel and a vector point of the same cel land
/// on the identical map: `LatticeWarp.map(rest)` is the texel's centre. Texels no bent active cell covers get
/// `WarpMap.noSource` (clear) — the piece's empty cells carry no ink and no bend.
///
/// Destination texels are shown-space points times `scale` (display resolution live, 1 at the commit); the
/// map's rect is the bent active cells' bounds at that scale.
nonisolated enum LatticeWarpMap {
    /// The map for `bent` (same topology as `rest`), or nil when there is no active cell or a tile was refused.
    /// `toSource` takes a shown-space point at rest into the source picture's texel coordinates.
    static func make(rest: Lattice, bent: Lattice, scale: CGFloat, toSource: Homography) -> WarpMap? {
        let rest = rest.restConfiguration
        let active = (rest.activeCells.isEmpty ? Array(0..<rest.cellCount) : Array(rest.activeCells)).sorted()
        struct Cell { let index: Int; let corners: (CGPoint, CGPoint, CGPoint, CGPoint); let box: CGRect }
        let cells: [Cell] = active.map { index in
            let col = index % rest.cols, row = index / rest.cols
            func vertex(_ c: Int, _ r: Int) -> CGPoint {
                let p = bent.vertices[rest.vertexIndex(col: c, row: r)]
                return CGPoint(x: p.x * scale, y: p.y * scale)
            }
            let corners = (vertex(col, row), vertex(col + 1, row), vertex(col + 1, row + 1), vertex(col, row + 1))
            let xs = [corners.0.x, corners.1.x, corners.2.x, corners.3.x]
            let ys = [corners.0.y, corners.1.y, corners.2.y, corners.3.y]
            let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            return Cell(index: index, corners: corners, box: box)
        }
        let bounds = cells.reduce(CGRect.null) { $0.union($1.box) }
        guard !bounds.isNull, bounds.width.isFinite, bounds.height.isFinite else { return nil }
        let rect = bounds.integral
        guard let map = WarpMap(rect: rect), map.writeDisplacements(over: rect, { _, _ in WarpMap.noSource })
        else { return nil }
        // Every tile is allocated by the fill above, so bands of rows write disjoint texels in parallel. A tile's
        // texels past the rect are clear too: the Lanczos filter reads a texel's neighbours for its footprint,
        // and a zero there would read as the identity.
        let tiles = map.tiles
        for tile in tiles.values { tile.displacements.update(repeating: WarpMap.noSource) }
        let minY = Int(rect.minY), height = Int(rect.height)
        let bandHeight = 32
        let bands = (height + bandHeight - 1) / bandHeight
        let finished = Scheduler.fanOut(iterations: bands) { band in
            let y0 = minY + band * bandHeight, y1 = min(minY + height, y0 + bandHeight)
            for cell in cells where cell.box.maxY > CGFloat(y0) && cell.box.minY < CGFloat(y1) {
                let col = cell.index % rest.cols, row = cell.index / rest.cols
                let (p00, p10, p11, p01) = cell.corners
                let xa = max(Int(rect.minX), Int((cell.box.minX - 0.5).rounded(.up)))
                let xb = min(Int(rect.maxX) - 1, Int((cell.box.maxX - 0.5).rounded(.down)))
                let ya = max(y0, Int((cell.box.minY - 0.5).rounded(.up)))
                let yb = min(y1 - 1, Int((cell.box.maxY - 0.5).rounded(.down)))
                guard xa <= xb, ya <= yb else { continue }
                for y in ya...yb {
                    for x in xa...xb {
                        let centre = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                        guard let (u, v) = Lattice.inverseBilinear(centre, p00: p00, p10: p10, p11: p11, p01: p01),
                              u >= -1e-6, u <= 1 + 1e-6, v >= -1e-6, v <= 1 + 1e-6 else { continue }
                        let restPoint = CGPoint(x: rest.restOrigin.x + (CGFloat(col) + u) * rest.restCellSize,
                                                y: rest.restOrigin.y + (CGFloat(row) + v) * rest.restCellSize)
                        guard let source = toSource.map(restPoint) else { continue }
                        let index = map.tileIndex(x: x, y: y)
                        guard let tile = tiles[index] else { continue }
                        // The base is the identity: the displacement is the source less the texel's centre.
                        tile.displacements[(y - tile.originY) * WarpMap.tileSide + (x - tile.originX)] =
                            SIMD2<Float>(Float(source.x - centre.x), Float(source.y - centre.y))
                    }
                }
            }
        }
        return finished ? map : nil
    }
}
