import Foundation

/// A pixel rectangle inside one level.
nonisolated struct TileRect: Equatable, Sendable {
    let x: Int
    let y: Int
    let width: Int
    let height: Int
}

/// A tile's place in a level's grid.
nonisolated struct TileCoordinate: Hashable, Sendable {
    let column: Int
    let row: Int
}

/// **The geometry of a picture's pyramid** — VIEWPORT_RENDER.md §2.1, pure arithmetic with no pixels in it.
///
/// Level 0 is the picture; level ℓ is level ℓ−1 box-filtered 2×2, an odd last row or column averaged with
/// the transparency past the picture — **the one filter the bake's half level already is**
/// (`canvas_filter_halve`, which `reduce` calls: one resampler, never a second). Sizes round up, so
/// level ℓ is `ceil(size / 2^ℓ)`. **Levels stop at the first level no larger than the screen** (both
/// sides), because a coarser one is never read; a picture already no larger than the screen is level 0
/// alone. The screen is the window's pixel size,
/// read from the machine by the caller, never assumed here.
///
/// A tile is `Tile.side` (256) and tile boundaries are even, so **a coarse tile's source is exactly its four
/// children one level down** (`children`) — no tile ever reads a neighbour, which is what lets the pyramid
/// be derived tile by tile as each leaves its producer.
nonisolated struct TilePyramid: Equatable, Sendable {

    let width: Int
    let height: Int
    let levelCount: Int

    init(width: Int, height: Int, screenWidth: Int, screenHeight: Int) {
        precondition(width > 0 && height > 0 && screenWidth > 0 && screenHeight > 0, "a picture and a screen have pixels")
        self.width = width
        self.height = height
        var level = 0
        while Self.extent(width, at: level) > screenWidth || Self.extent(height, at: level) > screenHeight { level += 1 }
        levelCount = level + 1
    }

    /// `ceil(extent / 2^level)` — the same as halving, rounding up, `level` times.
    private static func extent(_ extent: Int, at level: Int) -> Int { (extent + (1 << level) - 1) >> level }

    func size(of level: Int) -> (width: Int, height: Int) {
        precondition((0..<levelCount).contains(level), "no level \(level) in a pyramid of \(levelCount)")
        return (Self.extent(width, at: level), Self.extent(height, at: level))
    }

    func columns(of level: Int) -> Int { (size(of: level).width + Tile.side - 1) / Tile.side }
    func rows(of level: Int) -> Int { (size(of: level).height + Tile.side - 1) / Tile.side }
    func tileCount(of level: Int) -> Int { columns(of: level) * rows(of: level) }

    /// Where a tile sits in its level and how big it is — edge tiles are smaller.
    func tileRect(_ tile: TileCoordinate, of level: Int) -> TileRect {
        let whole = size(of: level)
        precondition(tile.column >= 0 && tile.column < columns(of: level) && tile.row >= 0 && tile.row < rows(of: level),
                     "no tile \(tile) in level \(level)")
        let x = tile.column * Tile.side, y = tile.row * Tile.side
        return TileRect(x: x, y: y, width: min(Tile.side, whole.width - x), height: min(Tile.side, whole.height - y))
    }

    /// The tiles of `level` that `rect` (pixels of that level) touches, row by row, left to right. A rect
    /// partly or wholly outside the level is clipped to it.
    func tiles(touching rect: TileRect, of level: Int) -> [TileCoordinate] {
        let whole = size(of: level)
        let left = max(rect.x, 0), top = max(rect.y, 0)
        let right = min(rect.x + rect.width, whole.width), bottom = min(rect.y + rect.height, whole.height)
        guard right > left, bottom > top else { return [] }
        var tiles: [TileCoordinate] = []
        for row in (top / Tile.side)...((bottom - 1) / Tile.side) {
            for column in (left / Tile.side)...((right - 1) / Tile.side) {
                tiles.append(TileCoordinate(column: column, row: row))
            }
        }
        return tiles
    }

    /// The tiles of `level − 1` a tile of `level` is made from — top-left, top-right, bottom-left,
    /// bottom-right, only those the picture has.
    func children(of tile: TileCoordinate, at level: Int) -> [TileCoordinate] {
        precondition(level >= 1 && level < levelCount, "level 0 is made by a producer, not from children")
        let below = level - 1
        var children: [TileCoordinate] = []
        for row in (2 * tile.row)...(2 * tile.row + 1) where row < rows(of: below) {
            for column in (2 * tile.column)...(2 * tile.column + 1) where column < columns(of: below) {
                children.append(TileCoordinate(column: column, row: row))
            }
        }
        return children
    }

    /// **One tile of `level` (≥ 1), box-filtered from its children.** `child` answers a tile of the level
    /// below, nil for a transparent one (an `.empty` directory entry; a `.solid` one is made with
    /// `Tile(solid:)`). Nil back for a child whose size is not the grid's. The children are laid into one
    /// contiguous block first and filtered once, so a seam between two children is filtered exactly as a
    /// pixel pair inside one picture would be — the whole-picture `canvas_filter_halve`, byte for byte
    /// (`TilePyramidLogicTests`).
    func reduce(_ tile: TileCoordinate, at level: Int, child: (TileCoordinate) -> Tile?) -> Tile? {
        let target = tileRect(tile, of: level)
        let source = size(of: level - 1)
        let blockWidth = min(2 * target.width, source.width - 2 * target.x)
        let blockHeight = min(2 * target.height, source.height - 2 * target.y)
        var block = [UInt8](repeating: 0, count: blockWidth * blockHeight * Tile.bytesPerPixel)
        for coordinate in children(of: tile, at: level) {
            guard let pixels = child(coordinate) else { continue }
            let rect = tileRect(coordinate, of: level - 1)
            guard pixels.width == rect.width, pixels.height == rect.height else { return nil }
            let inset = (x: rect.x - 2 * target.x, y: rect.y - 2 * target.y)
            let rowBytes = pixels.width * Tile.bytesPerPixel
            pixels.bytes.withUnsafeBufferPointer { from in
                block.withUnsafeMutableBufferPointer { into in
                    for row in 0..<pixels.height {
                        memcpy(into.baseAddress! + ((inset.y + row) * blockWidth + inset.x) * Tile.bytesPerPixel,
                               from.baseAddress! + row * rowBytes, rowBytes)
                    }
                }
            }
        }
        var reduced = [UInt8](repeating: 0, count: target.width * target.height * Tile.bytesPerPixel)
        block.withUnsafeBufferPointer { from in
            reduced.withUnsafeMutableBufferPointer { into in
                canvas_filter_halve(from.baseAddress!, blockWidth * Tile.bytesPerPixel, Int32(blockWidth), Int32(blockHeight),
                                    into.baseAddress!, target.width * Tile.bytesPerPixel)
            }
        }
        return Tile(width: target.width, height: target.height, bytes: reduced)
    }
}
