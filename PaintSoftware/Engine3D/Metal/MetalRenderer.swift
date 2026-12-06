import Foundation
import Metal

nonisolated extension Engine3D {
    /// **The GPU backend** (FIGURE_3D.md §2 ruling 8, §5.5, §7; E4): the same picture as the CPU reference
    /// (`CPURenderer`, the oracle the parity tests hold it to), drawn by Metal. Outside `Engine3D/Core` on
    /// purpose: the core stays Foundation-only and a port replaces only this folder.
    ///
    /// How a render runs:
    /// - **Offscreen, tiled.** The window's pixels are cut into square tiles whose edge is read from the
    ///   machine (`tileEdge`): the largest power of two whose working set fits 1/256 of its memory, within
    ///   the GPU's largest texture. 1024² on the 3 GB iPad 9.
    /// - **Each tile is a checkpoint** (SCHEDULER.md rule 3): `cancel` is polled before the geometry is
    ///   built and before every tile, and a cancelled render throws `CancellationError` there, holding
    ///   nothing more.
    /// - **MSAA colour and depth never leave the GPU** (`.memoryless`, on a GPU that keeps attachments in
    ///   tile memory): a tile costs only its resolved linear colour and its encoded bytes in memory.
    /// - **Read-back**: a kernel encodes each resolved tile to sRGB premultiplied bytes in a shared buffer
    ///   (the reference's `resolve`), copied into the picture's rows. Each GPU wait is the calling
    ///   thread's — a job's lane, never main (SCHEDULER.md rule 1).
    ///
    /// What it holds between renders: the device, a queue, five pipelines. Everything canvas- or
    /// tile-sized is made per render and counted in `peakBytes`, which the render job is admitted for
    /// (`render(_:window:pixelsPerPoint:budget:as:checkpoint:)`).
    final class MetalRenderer: Renderer, @unchecked Sendable {
        /// What the render could not do.
        enum Failure: Error, Equatable {
            /// The GPU reported an error for a tile's commands.
            case gpu(String)
            /// A buffer or texture could not be made.
            case allocation
        }

        let device: MTLDevice
        /// 4 where the GPU renders four samples, else 1.
        let sampleCount: Int
        /// Whether MSAA colour and depth live in tile memory only.
        let memoryless: Bool
        /// The tile's edge in pixels (`tileEdge`, unless a test asked for another).
        let tileEdge: Int

        private let queue: MTLCommandQueue
        private let fill: MTLRenderPipelineState
        private let hull: MTLRenderPipelineState
        private let encode: MTLComputePipelineState
        private let depth: MTLDepthStencilState

        /// The linear colour format samples are shaded and resolved in.
        static let colorFormat = MTLPixelFormat.rgba16Float
        static let depthFormat = MTLPixelFormat.depth32Float

        /// Nil without a GPU or the `e3d*` functions. `library` defaults to the one compiled with this class
        /// (the app's, or the test bundle's); a tool hands one built from `Engine3D.metal`'s source.
        /// `tileEdge` overrides the machine's (tests cut small frames into many tiles).
        init?(device: MTLDevice? = MTLCreateSystemDefaultDevice(), library: MTLLibrary? = nil,
              samples: Int = 4, tileEdge: Int? = nil) {
            guard let device, let queue = device.makeCommandQueue() else { return nil }
            let library = library ?? (try? device.makeDefaultLibrary(bundle: Bundle(for: MetalRenderer.self)))
                ?? device.makeDefaultLibrary()
            guard let library,
                  let fillVertex = library.makeFunction(name: "e3dFillVertex"),
                  let hullVertex = library.makeFunction(name: "e3dHullVertex"),
                  let fillFragment = library.makeFunction(name: "e3dFillFragment"),
                  let lineFragment = library.makeFunction(name: "e3dLineFragment"),
                  let encodeKernel = library.makeFunction(name: "e3dEncode") else { return nil }
            let sampleCount = samples > 1 && device.supportsTextureSampleCount(4) ? 4 : 1
            func pipeline(_ vertex: MTLFunction, _ fragment: MTLFunction) -> MTLRenderPipelineState? {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = vertex
                descriptor.fragmentFunction = fragment
                descriptor.colorAttachments[0].pixelFormat = Self.colorFormat
                descriptor.depthAttachmentPixelFormat = Self.depthFormat
                descriptor.rasterSampleCount = sampleCount
                return try? device.makeRenderPipelineState(descriptor: descriptor)
            }
            let depthDescriptor = MTLDepthStencilDescriptor()
            depthDescriptor.depthCompareFunction = .less
            depthDescriptor.isDepthWriteEnabled = true
            guard let fill = pipeline(fillVertex, fillFragment), let hull = pipeline(hullVertex, lineFragment),
                  let encode = try? device.makeComputePipelineState(function: encodeKernel),
                  let depth = device.makeDepthStencilState(descriptor: depthDescriptor) else { return nil }

            self.device = device
            self.queue = queue
            self.fill = fill
            self.hull = hull
            self.encode = encode
            self.depth = depth
            self.sampleCount = sampleCount
            // Every Apple-family GPU keeps render attachments in tile memory; another keeps them in memory.
            self.memoryless = device.supportsFamily(.apple1)
            self.tileEdge = tileEdge ?? Self.tileEdge(memoryBytes: ProcessInfo.processInfo.physicalMemory,
                                                      maxTextureDimension: Self.maxTextureDimension(device),
                                                      bytesPerPixel: Self.tileBytesPerPixel(samples: sampleCount, memoryless: memoryless))
        }

        // MARK: Limits, read from the machine

        /// The largest 2D texture the GPU makes (Metal's feature-set tables; it has no query).
        static func maxTextureDimension(_ device: MTLDevice) -> Int {
            device.supportsFamily(.apple3) || device.supportsFamily(.mac2) ? 16_384 : 8_192
        }

        /// A tile's bytes in memory, a pixel: its resolved linear colour (8) and encoded bytes (4), plus its
        /// MSAA colour and depth when the GPU cannot keep them in tile memory.
        static func tileBytesPerPixel(samples: Int, memoryless: Bool) -> Int {
            8 + 4 + (memoryless ? 0 : samples * (8 + 4))
        }

        /// **The tile's edge**: the largest power of two (64 at least) whose tile fits 1/256 of the machine's
        /// memory at `bytesPerPixel`, within its largest texture — 1024 on the iPad 9's 3 GB, larger on a
        /// larger machine, never assumed.
        static func tileEdge(memoryBytes: UInt64, maxTextureDimension: Int, bytesPerPixel: Int) -> Int {
            let pixels = Int(memoryBytes / 256) / max(1, bytesPerPixel)
            var edge = 64
            while edge * 2 <= maxTextureDimension, (edge * 2) * (edge * 2) <= pixels { edge *= 2 }
            return edge
        }

        // MARK: The plan

        /// One tile: its pixel rectangle in the picture.
        struct Tile: Equatable {
            var x: Int, y: Int, width: Int, height: Int
        }

        /// The picture's size for `window` at `pixelsPerPoint`, as the reference rounds it.
        static func pictureSize(window: CanvasWindow, pixelsPerPoint: Float) -> (width: Int, height: Int) {
            (max(0, Int((window.width * pixelsPerPoint).rounded())), max(0, Int((window.height * pixelsPerPoint).rounded())))
        }

        /// The tiles of a `width × height` picture, rows top-down, left to right.
        func tiles(width: Int, height: Int) -> [Tile] {
            stride(from: 0, to: height, by: tileEdge).flatMap { y in
                stride(from: 0, to: width, by: tileEdge).map { x in
                    Tile(x: x, y: y, width: min(tileEdge, width - x), height: min(tileEdge, height - y))
                }
            }
        }

        /// **The render's peak, in bytes** (SCHEDULER.md rule 5): the picture, the geometry on both sides of
        /// the bus (its GPU buffers and the clip positions and outline offsets worked out for them) and one
        /// tile's working set — the tiles run one after another and share it.
        func peakBytes(_ scene: RenderScene, window: CanvasWindow, pixelsPerPoint: Float) -> Int {
            let (width, height) = Self.pictureSize(window: window, pixelsPerPoint: pixelsPerPoint)
            guard width > 0, height > 0 else { return 0 }
            let vertices = scene.draws.reduce(0) { $0 + $1.positions.count }
            let indices = scene.draws.reduce(0) { $0 + $1.indices.count }
            let geometry = vertices * (12 + 12 + 8 + 16 + 8) + indices * 4
            let tile = min(tileEdge, width) * min(tileEdge, height)
                * Self.tileBytesPerPixel(samples: sampleCount, memoryless: memoryless)
            return width * height * 4 + geometry + tile
        }

        // MARK: Rendering

        func render(_ scene: RenderScene, window: CanvasWindow, pixelsPerPoint: Float,
                    cancel: () -> Bool) throws -> RGBA8Image {
            let (width, height) = Self.pictureSize(window: window, pixelsPerPoint: pixelsPerPoint)
            var picture = RGBA8Image(width: width, height: height, bytes: [UInt8](repeating: 0, count: width * height * 4))
            guard width > 0, height > 0 else { return picture }
            if cancel() { throw CancellationError() }

            let geometry = try Geometry(scene, window: window, pixelsPerPoint: pixelsPerPoint,
                                        width: width, height: height, device: device)
            let plan = tiles(width: width, height: height)
            let edgeW = min(tileEdge, width), edgeH = min(tileEdge, height)
            let targets = try TileTargets(width: edgeW, height: edgeH, samples: sampleCount, memoryless: memoryless, device: device)
            // A canvas point is `width / window.width` pixels across, exactly as the reference maps it.
            let pointsPerPixelX = window.width / Float(width), pointsPerPixelY = window.height / Float(height)

            for tile in plan {
                if cancel() { throw CancellationError() }
                let tileWindow = CanvasWindow(x: window.x + Float(tile.x) * pointsPerPixelX,
                                              y: window.y + Float(tile.y) * pointsPerPixelY,
                                              width: Float(tile.width) * pointsPerPixelX,
                                              height: Float(tile.height) * pointsPerPixelY)
                let viewProjection = scene.camera.projectionMatrix(window: tileWindow, canvas: scene.canvas) * scene.camera.viewMatrix
                try draw(tile, viewProjection: viewProjection, geometry: geometry, targets: targets)
                targets.staging.contents().withMemoryRebound(to: UInt8.self, capacity: tile.width * tile.height * 4) { rows in
                    picture.bytes.withUnsafeMutableBufferPointer { out in
                        for row in 0..<tile.height {
                            let from = rows + row * tile.width * 4
                            let to = out.baseAddress! + ((tile.y + row) * width + tile.x) * 4
                            to.update(from: from, count: tile.width * 4)
                        }
                    }
                }
            }
            return picture
        }

        /// One tile: every draw's fill, then its hull, in the scene's order (the reference's), resolved and
        /// encoded into `targets.staging`; waits for the GPU.
        private func draw(_ tile: Tile, viewProjection: Mat4, geometry: Geometry, targets: TileTargets) throws {
            guard let commands = queue.makeCommandBuffer() else { throw Failure.allocation }
            let pass = MTLRenderPassDescriptor()
            let color = pass.colorAttachments[0]!
            color.loadAction = .clear
            color.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            if let samples = targets.samples {
                color.texture = samples
                color.resolveTexture = targets.resolved
                color.storeAction = .multisampleResolve
            } else {
                color.texture = targets.resolved
                color.storeAction = .store
            }
            pass.depthAttachment.texture = targets.depth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.clearDepth = 1
            pass.depthAttachment.storeAction = .dontCare
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { throw Failure.allocation }
            encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(tile.width), height: Double(tile.height),
                                            znear: 0, zfar: 1))
            encoder.setDepthStencilState(depth)
            encoder.setFrontFacing(.counterClockwise)
            var uniforms = TileUniforms(viewProjection: viewProjection, width: tile.width, height: tile.height)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<TileUniforms>.stride, index: 2)
            encoder.setFragmentBytes(geometry.lights, length: geometry.lights.count * 4, index: 1)
            encoder.setFragmentBuffer(geometry.suns, offset: 0, index: 2)
            for part in geometry.parts {
                encoder.setVertexBuffer(geometry.positions, offset: part.vertexBase * 12, index: 0)
                encoder.setVertexBuffer(geometry.normals, offset: part.vertexBase * 12, index: 1)
                encoder.setFragmentBytes(part.material, length: part.material.count * 4, index: 0)
                encoder.setRenderPipelineState(fill)
                encoder.setCullMode(.back)
                encoder.drawIndexedPrimitives(type: .triangle, indexCount: part.indexCount, indexType: .uint32,
                                              indexBuffer: geometry.indices, indexBufferOffset: part.indexBase * 4)
                guard part.hasLine else { continue }
                encoder.setRenderPipelineState(hull)
                encoder.setCullMode(.front)
                encoder.setVertexBuffer(geometry.offsets, offset: part.vertexBase * 8, index: 3)
                encoder.drawIndexedPrimitives(type: .triangle, indexCount: part.indexCount, indexType: .uint32,
                                              indexBuffer: geometry.indices, indexBufferOffset: part.indexBase * 4)
            }
            encoder.endEncoding()

            guard let kernel = commands.makeComputeCommandEncoder() else { throw Failure.allocation }
            kernel.setComputePipelineState(encode)
            kernel.setTexture(targets.resolved, index: 0)
            kernel.setBuffer(targets.staging, offset: 0, index: 0)
            var size = SIMD2<UInt32>(UInt32(tile.width), UInt32(tile.height))
            kernel.setBytes(&size, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 1)
            let group = MTLSize(width: 16, height: 16, depth: 1)
            kernel.dispatchThreadgroups(MTLSize(width: (tile.width + 15) / 16, height: (tile.height + 15) / 16, depth: 1),
                                        threadsPerThreadgroup: group)
            kernel.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            if commands.status == .error { throw Failure.gpu(commands.error.map { "\($0)" } ?? "unknown") }
        }

        // MARK: What the shaders read

        /// `E3DTile`: the tile's view-projection and its half size in pixels.
        private struct TileUniforms {
            var viewProjection: (Vec4, Vec4, Vec4, Vec4)
            var halfSize: SIMD2<Float>

            init(viewProjection m: Mat4, width: Int, height: Int) {
                viewProjection = (m.c0, m.c1, m.c2, m.c3)
                halfSize = SIMD2(Float(width) / 2, Float(height) / 2)
            }
        }

        /// The scene's draws in three GPU buffers (packed positions and normals, outline offsets in pixels)
        /// and one index buffer, each draw at its own base; the materials and lights as the shaders' words.
        private struct Geometry {
            struct Part {
                var vertexBase: Int, indexBase: Int, indexCount: Int
                var material: [UInt32]
                var hasLine: Bool
            }

            var parts = [Part]()
            let positions: MTLBuffer, normals: MTLBuffer, offsets: MTLBuffer, indices: MTLBuffer
            let suns: MTLBuffer
            let lights: [UInt32]

            init(_ scene: RenderScene, window: CanvasWindow, pixelsPerPoint: Float, width: Int, height: Int,
                 device: MTLDevice) throws {
                // The outline's offsets are worked out once for the whole window (`Outline.offsets`) and
                // applied in each tile: a move in pixels is the same in every window of the frame.
                let viewProjection = scene.camera.projectionMatrix(window: window, canvas: scene.canvas) * scene.camera.viewMatrix
                var positions = [Float](), normals = [Float](), offsets = [Float](), indices = [UInt32]()
                for draw in scene.draws where !draw.indices.isEmpty {
                    let material = draw.material
                    let linePixels = material.lineWidthPixels * pixelsPerPoint
                    parts.append(Part(vertexBase: positions.count / 3, indexBase: indices.count, indexCount: draw.indices.count,
                                      material: Self.words(material), hasLine: linePixels > 0))
                    for p in draw.positions { positions += [p.x, p.y, p.z] }
                    for n in draw.normals { normals += [n.x, n.y, n.z] }
                    if linePixels > 0 {
                        let clip = draw.positions.map { viewProjection * Vec4($0.x, $0.y, $0.z, 1) }
                        for o in Outline.offsets(clip: clip, positions: draw.positions, normals: draw.normals,
                                                 viewProjection: viewProjection, pixels: linePixels, width: width, height: height) {
                            offsets += [o.x, o.y]
                        }
                    } else {
                        offsets += [Float](repeating: 0, count: draw.positions.count * 2)
                    }
                    indices += draw.indices
                }
                let lighting = CPURenderer.Lighting(scene.lights)
                var suns = [Float]()
                for sun in lighting.suns {
                    let weight = (sun.radiance * Vec3(0.2126, 0.7152, 0.0722)).sum()
                    suns += [sun.direction.x, sun.direction.y, sun.direction.z, 0,
                             sun.radiance.x, sun.radiance.y, sun.radiance.z, weight]
                }
                if suns.isEmpty { suns = [Float](repeating: 0, count: 8) }
                let a = lighting.ambient
                lights = [a.x.bitPattern, a.y.bitPattern, a.z.bitPattern, 0, UInt32(lighting.suns.count), 0, 0, 0]

                func buffer<T>(_ array: [T]) throws -> MTLBuffer {
                    let bytes = max(16, array.count * MemoryLayout<T>.stride)
                    let made = array.isEmpty ? device.makeBuffer(length: bytes, options: .storageModeShared)
                        : array.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
                    guard let made else { throw Failure.allocation }
                    return made
                }
                self.positions = try buffer(positions)
                self.normals = try buffer(normals)
                self.offsets = try buffer(offsets)
                self.indices = try buffer(indices)
                self.suns = try buffer(suns)
            }

            /// `E3DMaterial`'s 20 words.
            static func words(_ m: Material) -> [UInt32] {
                let shading: UInt32
                switch m.shading {
                case .toon: shading = 0
                case .flat: shading = 1
                case .shaded: shading = 2
                case .lineOnly: shading = 3
                }
                let floats: [Float] = [m.base.r, m.base.g, m.base.b, 0, m.shadow.r, m.shadow.g, m.shadow.b, 0,
                                       m.line.r, m.line.g, m.line.b, 0]
                return floats.map(\.bitPattern) + [shading, UInt32(clamping: m.toonBands), CPURenderer.twoTone.bitPattern,
                                                    CPURenderer.threeTone.light.bitPattern, CPURenderer.threeTone.shadow.bitPattern,
                                                    0, 0, 0]
            }
        }

        /// One tile's attachments, made once a render at its largest tile and reused by every tile.
        private struct TileTargets {
            /// The MSAA colour; nil when rendering one sample, straight into `resolved`.
            let samples: MTLTexture?
            let depth: MTLTexture
            let resolved: MTLTexture
            let staging: MTLBuffer

            init(width: Int, height: Int, samples count: Int, memoryless: Bool, device: MTLDevice) throws {
                func texture(_ format: MTLPixelFormat, samples: Int, kept: Bool) -> MTLTexture? {
                    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
                    if samples > 1 { d.textureType = .type2DMultisample; d.sampleCount = samples }
                    d.usage = kept ? [.renderTarget, .shaderRead] : .renderTarget
                    d.storageMode = kept ? .private : memoryless ? .memoryless : .private
                    return device.makeTexture(descriptor: d)
                }
                guard let depth = texture(MetalRenderer.depthFormat, samples: count, kept: false),
                      let resolved = texture(MetalRenderer.colorFormat, samples: 1, kept: true),
                      let staging = device.makeBuffer(length: width * height * 4, options: .storageModeShared) else {
                    throw Failure.allocation
                }
                if count > 1 {
                    guard let samples = texture(MetalRenderer.colorFormat, samples: count, kept: false) else { throw Failure.allocation }
                    self.samples = samples
                } else {
                    self.samples = nil
                }
                self.depth = depth
                self.resolved = resolved
                self.staging = staging
            }
        }
    }
}
