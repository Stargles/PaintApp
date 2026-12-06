import Foundation

nonisolated extension Engine3D {
    /// The reference rasterizer (FIGURE_3D.md §2 ruling 8, §5.5): the test oracle the Metal backend is held
    /// to, and the fallback anywhere without it. Plain Swift, one thread, so the same scene gives the same
    /// bytes on every run and every toolchain.
    ///
    /// What it draws, for each `RenderScene.Draw`:
    /// - **the fill**: front faces only (counter-clockwise seen from the front), through a z-buffer, shaded
    ///   by the material's model (`shade`). A `lineOnly` fill writes depth and leaves the pixel clear, so it
    ///   hides what is behind it without drawing anything itself;
    /// - **the outline**, by the inverted hull: the mesh again, back faces only, each vertex pushed out on
    ///   the screen along its normal by `lineWidthPixels × pixelsPerPoint` pixels. Only the band outside
    ///   the part's own silhouette survives the depth test, so the line is the same weight at any camera
    ///   distance or lens, and where a part passes in front of another its band lands on that one: the
    ///   inner contour lines.
    ///
    /// Sampling: `.single` takes each pixel's centre (exact coverage, what the silhouette tests pin);
    /// `.four` takes Metal's standard 4× MSAA positions and shades each sample, then averages — the edges
    /// E4's 4× MSAA is held to.
    ///
    /// Colour: materials and lights are linear light; the picture is **sRGB-encoded, premultiplied** RGBA
    /// (the way the app stores pixels), transparent wherever nothing is drawn.
    struct CPURenderer: Renderer {
        enum Sampling: Int, Sendable {
            case single = 1
            case four = 4
        }

        var sampling: Sampling

        init(sampling: Sampling = .single) { self.sampling = sampling }

        /// Where each sample sits in its pixel, from the pixel's top-left corner.
        static func samplePositions(_ sampling: Sampling) -> [Vec2] {
            switch sampling {
            case .single: return [Vec2(0.5, 0.5)]
            case .four: return [Vec2(0.375, 0.125), Vec2(0.875, 0.375), Vec2(0.125, 0.625), Vec2(0.625, 0.875)]
            }
        }

        /// Toon tone boundaries on the sun's `N·L` (the light, mid and shadow tones of §5.5). Two tones split
        /// at `twoTone`; three at `threeTone` (light above the first, shadow below the second).
        static let twoTone: Float = 0.15
        static let threeTone: (light: Float, shadow: Float) = (0.55, 0.1)

        /// The picture of `window` (canvas points) at `pixelsPerPoint`: `round(window × pixelsPerPoint)`
        /// pixels, row 0 at the window's top. `cancel` is polled before each draw and every 1024 triangles;
        /// a cancelled render throws `CancellationError`.
        func render(_ scene: RenderScene, window: CanvasWindow, pixelsPerPoint: Float,
                    cancel: () -> Bool) throws -> RGBA8Image {
            let width = max(0, Int((window.width * pixelsPerPoint).rounded()))
            let height = max(0, Int((window.height * pixelsPerPoint).rounded()))
            var target = Target(width: width, height: height, samples: Self.samplePositions(sampling))
            guard width > 0, height > 0 else { return target.resolve() }

            let viewProjection = scene.camera.projectionMatrix(window: window, canvas: scene.canvas) * scene.camera.viewMatrix
            let lighting = Lighting(scene.lights)
            for draw in scene.draws {
                if cancel() { throw CancellationError() }
                let clip = draw.positions.map { viewProjection * Vec4($0.x, $0.y, $0.z, 1) }
                let material = draw.material
                try target.draw(clip: clip, normals: draw.normals, indices: draw.indices, keep: .front, cancel: cancel) { normal in
                    Self.shade(material, normal: normal, lighting: lighting)
                }
                let linePixels = material.lineWidthPixels * pixelsPerPoint
                guard linePixels > 0 else { continue }
                let hull = Self.hull(clip: clip, positions: draw.positions, normals: draw.normals,
                                     viewProjection: viewProjection, pixels: linePixels, width: width, height: height)
                let line = Vec4(material.line.r, material.line.g, material.line.b, 1)
                try target.draw(clip: hull, normals: draw.normals, indices: draw.indices, keep: .back, cancel: cancel) { _ in line }
            }
            return target.resolve()
        }

        /// A fill's colour, premultiplied linear, at a sample whose interpolated normal is `normal`.
        static func shade(_ material: Material, normal: Vec3, lighting: Lighting) -> Vec4 {
            let base = Vec3(material.base.r, material.base.g, material.base.b)
            switch material.shading {
            case .lineOnly:
                return .zero
            case .flat:
                return Vec4(base.x, base.y, base.z, 1)
            case .shaded:
                let n = normalize(normal)
                var light = lighting.ambient
                for sun in lighting.suns { light += max(0, dot(n, sun.direction)) * sun.radiance }
                let c = base * light
                return Vec4(c.x, c.y, c.z, 1)
            case .toon:
                let shadow = Vec3(material.shadow.r, material.shadow.g, material.shadow.b)
                let t = lighting.sunFacing(normalize(normal))
                let c: Vec3
                if material.toonBands >= 3 {
                    c = t > threeTone.light ? base : t > threeTone.shadow ? (base + shadow) / 2 : shadow
                } else {
                    c = t > twoTone ? base : shadow
                }
                return Vec4(c.x, c.y, c.z, 1)
            }
        }

        /// The scene's lights, summed: one ambient radiance and the suns.
        struct Lighting {
            var ambient: Vec3 = .zero
            var suns: [(direction: Vec3, radiance: Vec3)] = []

            init(_ lights: [RenderScene.Lighting]) {
                for light in lights {
                    switch light {
                    case .ambient(let c):
                        ambient += Vec3(c.r, c.g, c.b)
                    case .directional(let direction, let c):
                        suns.append((normalize(direction), Vec3(c.r, c.g, c.b)))
                    }
                }
            }

            /// How squarely the suns face `n`: `N·L` averaged by each sun's brightness, −1…1. With no sun a
            /// toon surface is all light tone (1).
            func sunFacing(_ n: Vec3) -> Float {
                var sum: Float = 0, weight: Float = 0
                for sun in suns {
                    let w = (sun.radiance * Vec3(0.2126, 0.7152, 0.0722)).sum()
                    sum += w * dot(n, sun.direction)
                    weight += w
                }
                return weight > 0 ? sum / weight : 1
            }
        }

        /// The inverted hull's vertices: each clip-space vertex moved on the screen by `pixels` outward.
        /// Every copy of one position moves alike, so a hard edge — a cube's, a cylinder's rim — opens no
        /// crack. Where faces with different normals meet, the move is mitred: along the mean of their
        /// directions on screen, long enough that each face's own edge moves the full width (faces turned
        /// almost to the camera, whose direction on screen means little, are left out; the mitre is capped).
        static func hull(clip: [Vec4], positions: [Vec3], normals: [Vec3], viewProjection: Mat4,
                         pixels: Float, width: Int, height: Int) -> [Vec4] {
            let key = { (p: Vec3) in SIMD3<UInt32>((p.x + 0).bitPattern, (p.y + 0).bitPattern, (p.z + 0).bitPattern) }
            var faces = [SIMD3<UInt32>: [Vec3]]()
            for (p, n) in zip(positions, normals) where !(faces[key(p)]?.contains(n) ?? false) { faces[key(p), default: []].append(n) }
            let halfW = Float(width) / 2, halfH = Float(height) / 2
            var offsets = [SIMD3<UInt32>: Vec2]()
            return clip.indices.map { i in
                let c = clip[i]
                guard c.w > 0 else { return c }
                let k = key(positions[i])
                let offset: Vec2
                if let known = offsets[k] {
                    offset = known
                } else {
                    // Each normal's direction on screen, in pixels (y down): d(ndc)/ds along it.
                    let directions = faces[k]!.map { n -> Vec2 in
                        let nc = viewProjection * Vec4(n.x, n.y, n.z, 0)
                        return Vec2((nc.x * c.w - c.x * nc.w) * halfW, -(nc.y * c.w - c.y * nc.w) * halfH)
                    }
                    let lengths = directions.map { ($0 * $0).sum().squareRoot() }
                    let longest = lengths.max() ?? 0
                    if longest > 0, longest.isFinite {
                        let kept = zip(directions, lengths).filter { $0.1 >= 0.3 * longest }.map { $0.0 / $0.1 }
                        var mean = kept.reduce(Vec2.zero, +)
                        let meanLength = (mean * mean).sum().squareRoot()
                        mean = meanLength > 1e-6 ? mean / meanLength : kept[0]
                        let narrowest = kept.map { ($0 * mean).sum() }.min()!
                        offset = mean * (pixels / max(narrowest, 0.6))
                    } else {
                        offset = .zero
                    }
                    offsets[k] = offset
                }
                return Vec4(c.x + offset.x / halfW * c.w, c.y - offset.y / halfH * c.w, c.z, c.w)
            }
        }

        enum Facing { case front, back }

        /// The sample buffers: depth and premultiplied linear colour per sample.
        struct Target {
            let width: Int, height: Int
            let samples: [Vec2]
            var depth: [Float]
            var color: [Vec4]

            init(width: Int, height: Int, samples: [Vec2]) {
                self.width = width; self.height = height; self.samples = samples
                let n = max(0, width * height * samples.count)
                depth = Array(repeating: .infinity, count: n)
                color = Array(repeating: .zero, count: n)
            }

            /// A clip-space vertex after the divide: pixel position (y down), 0…1 depth, 1/w, normal.
            private struct Vertex {
                var x: Float, y: Float, z: Float, invW: Float, normal: Vec3
            }

            /// Draws the triangles facing `keep`, each clipped to the near plane, depth-tested.
            mutating func draw(clip: [Vec4], normals: [Vec3], indices: [UInt32], keep: Facing,
                               cancel: () -> Bool, shade: (Vec3) -> Vec4) throws {
                var t = 0
                while t + 2 < indices.count {
                    if t % 3072 == 0, t > 0, cancel() { throw CancellationError() }
                    let i = (Int(indices[t]), Int(indices[t + 1]), Int(indices[t + 2]))
                    t += 3
                    let polygon = Self.clipNear([(clip[i.0], normals[i.0]), (clip[i.1], normals[i.1]), (clip[i.2], normals[i.2])])
                    guard polygon.count >= 3 else { continue }
                    let vertices = polygon.map { vertex($0.0, $0.1) }
                    for k in 1..<(vertices.count - 1) {
                        raster(vertices[0], vertices[k], vertices[k + 1], keep: keep, shade: shade)
                    }
                }
            }

            private func vertex(_ c: Vec4, _ n: Vec3) -> Vertex {
                let invW = 1 / c.w
                return Vertex(x: (c.x * invW + 1) / 2 * Float(width), y: (1 - c.y * invW) / 2 * Float(height),
                              z: c.z * invW, invW: invW, normal: n)
            }

            /// Sutherland–Hodgman against clip-space z ≥ 0 (the near plane; depth runs 0…1).
            private static func clipNear(_ polygon: [(Vec4, Vec3)]) -> [(Vec4, Vec3)] {
                if polygon.allSatisfy({ $0.0.z >= 0 }) { return polygon }
                var out = [(Vec4, Vec3)]()
                for k in polygon.indices {
                    let a = polygon[k], b = polygon[(k + 1) % polygon.count]
                    if a.0.z >= 0 { out.append(a) }
                    if (a.0.z >= 0) != (b.0.z >= 0) {
                        let s = a.0.z / (a.0.z - b.0.z)
                        out.append((a.0 + s * (b.0 - a.0), a.1 + s * (b.1 - a.1)))
                    }
                }
                return out
            }

            /// One triangle by edge functions at the sample positions. A sample exactly on an edge belongs
            /// to the triangle only on its top or left edges, so two triangles sharing an edge never both
            /// or neither draw it.
            private mutating func raster(_ v0: Vertex, _ v1: Vertex, _ v2: Vertex, keep: Facing, shade: (Vec3) -> Vec4) {
                let area = (v1.x - v0.x) * (v2.y - v0.y) - (v2.x - v0.x) * (v1.y - v0.y)
                // Counter-clockwise in y-up clip space is negative area on the y-down screen.
                guard area != 0, area.isFinite, (area < 0) == (keep == .front) else { return }
                let (a, b, c) = area > 0 ? (v0, v1, v2) : (v0, v2, v1)
                let inverseArea = 1 / abs(area)
                let minX = max(0, Int((min(a.x, b.x, c.x) - 1).rounded(.down)))
                let maxX = min(width - 1, Int((max(a.x, b.x, c.x) + 1).rounded(.up)))
                let minY = max(0, Int((min(a.y, b.y, c.y) - 1).rounded(.down)))
                let maxY = min(height - 1, Int((max(a.y, b.y, c.y) + 1).rounded(.up)))
                guard minX <= maxX, minY <= maxY else { return }

                func owns(_ p: Vertex, _ q: Vertex) -> Bool { let dy = q.y - p.y; return dy < 0 || (dy == 0 && q.x > p.x) }
                let ownsBC = owns(b, c), ownsCA = owns(c, a), ownsAB = owns(a, b)
                let s = samples.count
                for py in minY...maxY {
                    for px in minX...maxX {
                        for k in 0..<s {
                            let x = Float(px) + samples[k].x, y = Float(py) + samples[k].y
                            let e0 = (c.x - b.x) * (y - b.y) - (c.y - b.y) * (x - b.x)
                            let e1 = (a.x - c.x) * (y - c.y) - (a.y - c.y) * (x - c.x)
                            let e2 = (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)
                            guard e0 > 0 || (e0 == 0 && ownsBC), e1 > 0 || (e1 == 0 && ownsCA),
                                  e2 > 0 || (e2 == 0 && ownsAB) else { continue }
                            let w0 = e0 * inverseArea, w1 = e1 * inverseArea, w2 = e2 * inverseArea
                            let z = w0 * a.z + w1 * b.z + w2 * c.z
                            let index = (py * width + px) * s + k
                            guard z >= 0, z <= 1, z < depth[index] else { continue }
                            let p0 = w0 * a.invW, p1 = w1 * b.invW, p2 = w2 * c.invW
                            let normal = (p0 * a.normal + p1 * b.normal + p2 * c.normal) / (p0 + p1 + p2)
                            depth[index] = z
                            color[index] = shade(normal)
                        }
                    }
                }
            }

            /// Averages each pixel's samples and encodes them: sRGB, premultiplied, 8 bits.
            func resolve() -> RGBA8Image {
                var bytes = [UInt8](repeating: 0, count: width * height * 4)
                let s = samples.count
                for p in 0..<(width * height) {
                    var sum = Vec4.zero
                    for k in 0..<s { sum += color[p * s + k] }
                    let c = sum / Float(s)
                    guard c.w > 0 else { continue }
                    let alpha = min(c.w, 1)
                    for ch in 0..<3 {
                        bytes[p * 4 + ch] = Self.byte(Self.encode(c[ch] / c.w) * alpha)
                    }
                    bytes[p * 4 + 3] = Self.byte(alpha)
                }
                return RGBA8Image(width: width, height: height, bytes: bytes)
            }

            /// The sRGB transfer function, linear 0…1 in, encoded 0…1 out.
            static func encode(_ linear: Float) -> Float {
                let x = min(max(linear, 0), 1)
                return x <= 0.003_130_8 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
            }

            static func byte(_ v: Float) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        }
    }

    /// Colours given the way artists pick them — sRGB, 0…255 — turned into the engine's linear light.
    static func linearRGB(sRGB r: UInt8, _ g: UInt8, _ b: UInt8) -> RGB {
        func decode(_ v: UInt8) -> Float {
            let x = Float(v) / 255
            return x <= 0.040_45 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return RGB(r: decode(r), g: decode(g), b: decode(b))
    }
}
