import Foundation

nonisolated extension Engine3D {
    /// The outline by the inverted hull (FIGURE_3D.md §5.5), shared by both backends so the CPU reference
    /// and the GPU push every vertex by the same pixels: the mesh drawn again, back faces only, each vertex
    /// moved outward **on the screen** by `lineWidthPixels × pixelsPerPoint` pixels. Only the band outside
    /// the part's own silhouette survives the depth test, so the line is the same weight at any camera
    /// distance or lens, and where a part passes in front of another its band lands on that one: the inner
    /// contour lines.
    enum Outline {
        /// Each vertex's move on the screen, in output pixels (y down), for a render of `width × height`
        /// pixels through `viewProjection`; zero for a vertex behind the eye. Every copy of one position
        /// moves alike, so a hard edge — a cube's, a cylinder's rim — opens no crack. Where faces with
        /// different normals meet, the move is mitred: along the mean of their directions on screen, long
        /// enough that each face's own edge moves the full width (faces turned almost to the camera, whose
        /// direction on screen means little, are left out; the mitre is capped).
        ///
        /// A move in pixels is the same for every window of one frame at one `pixelsPerPoint` (a window's
        /// off-centre projection only shifts the pixels), so a backend that cuts the window into tiles
        /// works these out once and applies them in each tile (`hull`'s arithmetic, per tile size).
        static func offsets(clip: [Vec4], positions: [Vec3], normals: [Vec3], viewProjection: Mat4,
                            pixels: Float, width: Int, height: Int) -> [Vec2] {
            let key = { (p: Vec3) in SIMD3<UInt32>((p.x + 0).bitPattern, (p.y + 0).bitPattern, (p.z + 0).bitPattern) }
            var faces = [SIMD3<UInt32>: [Vec3]]()
            for (p, n) in zip(positions, normals) where !(faces[key(p)]?.contains(n) ?? false) { faces[key(p), default: []].append(n) }
            let halfW = Float(width) / 2, halfH = Float(height) / 2
            var known = [SIMD3<UInt32>: Vec2]()
            return clip.indices.map { i in
                let c = clip[i]
                guard c.w > 0 else { return .zero }
                let k = key(positions[i])
                if let offset = known[k] { return offset }
                // Each normal's direction on screen, in pixels (y down): d(ndc)/ds along it.
                let directions = faces[k]!.map { n -> Vec2 in
                    let nc = viewProjection * Vec4(n.x, n.y, n.z, 0)
                    return Vec2((nc.x * c.w - c.x * nc.w) * halfW, -(nc.y * c.w - c.y * nc.w) * halfH)
                }
                let lengths = directions.map { ($0 * $0).sum().squareRoot() }
                let longest = lengths.max() ?? 0
                var offset = Vec2.zero
                if longest > 0, longest.isFinite {
                    let kept = zip(directions, lengths).filter { $0.1 >= 0.3 * longest }.map { $0.0 / $0.1 }
                    var mean = kept.reduce(Vec2.zero, +)
                    let meanLength = (mean * mean).sum().squareRoot()
                    mean = meanLength > 1e-6 ? mean / meanLength : kept[0]
                    let narrowest = kept.map { ($0 * mean).sum() }.min()!
                    offset = mean * (pixels / max(narrowest, 0.6))
                }
                known[k] = offset
                return offset
            }
        }

        /// The hull's clip-space vertices: each moved by its `offsets` pixels in a `width × height` render.
        static func hull(clip: [Vec4], offsets: [Vec2], width: Int, height: Int) -> [Vec4] {
            let halfW = Float(width) / 2, halfH = Float(height) / 2
            return zip(clip, offsets).map { c, offset in
                guard c.w > 0 else { return c }
                return Vec4(c.x + offset.x / halfW * c.w, c.y - offset.y / halfH * c.w, c.z, c.w)
            }
        }
    }
}
