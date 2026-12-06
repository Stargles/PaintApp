import CoreGraphics
import Foundation
import Metal

/// **The raster half of a Puppet session** (PUPPET_WARP.md §3.5) — the lifted picture and the one resample
/// that bends it. Lives on Puppet's lane with the rig; nothing here runs on main.
///
/// Every picture is resampled from the lifted picture, never from the previous bend: the bend's map
/// (`LatticeWarpMap`) goes from where a texel is now straight into the lifted pixels, through whatever
/// Freeform, Uniform or Distort already did (`toSource`, the piece's pose inverted), so the box's pose and
/// the bend are one resample with the Move's Lanczos3 filter.
nonisolated final class PuppetRasterBend {
    /// A bent picture covering `frame` in shown space. The `CGImage` is made where the picture is — the lane —
    /// so main only hands it on (SCHEDULER.md rule 2): a commit's picture is the piece at canvas resolution.
    struct Picture {
        /// Premultiplied RGBA8, `width × 4` bytes a row.
        let image: CGImage
        let frame: CGRect
        var width: Int { image.width }
        var height: Int { image.height }
        /// The bytes, read back out of the image — what a test compares.
        var pixels: [UInt8] { image.dataProvider?.data.map { [UInt8]($0 as Data) } ?? [] }

        init?(pixels: [UInt8], width: Int, height: Int, frame: CGRect) {
            let data = pixels.withUnsafeBytes { Data($0) } as CFData
            guard let provider = CGDataProvider(data: data),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { return nil }
            self.image = image
            self.frame = frame
        }
    }

    let width: Int, height: Int
    /// The lifted picture, premultiplied RGBA8.
    let pixels: [UInt8]
    /// Shown space → the lifted picture's texels, and back.
    let toSource: Homography
    let fromSource: Homography
    private let engine: MetalWarpEngine?
    private var sourceTexture: MTLTexture?

    /// `image` is the lifted picture; `shownQuad` the four corners it is shown on (the piece's `canvasQuad`).
    /// Nil for a picture that cannot be read or a quad no homography goes through.
    convenience init?(image: CGImage, shownQuad: Quad, engine: MetalWarpEngine? = MetalWarpEngine.shared) {
        let w = image.width, h = image.height
        guard w > 0, h > 0,
              let fromSource = Homography(rect: CGRect(x: 0, y: 0, width: w, height: h), to: shownQuad),
              let toSource = fromSource.inverse else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        self.init(pixels: bytes, width: w, height: h, fromSource: fromSource, toSource: toSource, engine: engine)
    }

    init(pixels: [UInt8], width: Int, height: Int, fromSource: Homography, toSource: Homography,
         engine: MetalWarpEngine? = MetalWarpEngine.shared) {
        self.pixels = pixels; self.width = width; self.height = height
        self.fromSource = fromSource; self.toSource = toSource
        self.engine = engine
    }

    /// Where the ink is, in shown space: one rectangle per `block`² block of texels holding any alpha — what the
    /// rig marks its active cells from (§3.2).
    func inkRects(block: Int = 4) -> [CGRect] {
        var rects: [CGRect] = []
        for by in stride(from: 0, to: height, by: block) {
            for bx in stride(from: 0, to: width, by: block) {
                var inked = false
                outer: for y in by..<min(by + block, height) {
                    for x in bx..<min(bx + block, width) where pixels[(y * width + x) * 4 + 3] != 0 {
                        inked = true; break outer
                    }
                }
                guard inked else { continue }
                let corners = [CGPoint(x: bx, y: by), CGPoint(x: min(bx + block, width), y: by),
                               CGPoint(x: min(bx + block, width), y: min(by + block, height)),
                               CGPoint(x: bx, y: min(by + block, height))].compactMap(fromSource.map)
                rects.append(corners.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) })
            }
        }
        return rects
    }

    /// The bytes one picture at `scale` may hold while it is made: the map (8 B a texel), the result texture and
    /// its readback (4 B each), over the bent piece's bounds. INFERRED ceiling, admitted before anything is made.
    static func pictureBytes(texels: Int) -> Int { texels * 16 }

    /// **The bent picture** at `scale` destination texels per shown point: the map, then one Lanczos3
    /// resample of the lifted picture on the GPU, waited for on the calling lane (never main). With no GPU,
    /// the CPU oracle samples bilinearly. Nil when memory is refused or nothing is inked.
    func picture(rest: Lattice, bent: Lattice, scale: CGFloat) -> Picture? {
        guard let map = LatticeWarpMap.make(rest: rest, bent: bent, scale: scale, toSource: toSource) else { return nil }
        let rect = map.rect
        let dw = Int(rect.width), dh = Int(rect.height)
        let frame = CGRect(x: rect.minX / scale, y: rect.minY / scale, width: rect.width / scale,
                           height: rect.height / scale)
        guard let grant = MemoryBudget.shared.admit(Self.pictureBytes(texels: dw * dh), as: .answer) else { return nil }
        defer { grant.release() }
        let sourceRect = CGRect(x: 0, y: 0, width: width, height: height)
        guard let engine, engine.mapState != nil else {
            return map.referenceWarp(source: pixels, sourceRect: sourceRect, destination: rect)
                .flatMap { Picture(pixels: $0, width: dw, height: dh, frame: frame) }
        }
        if sourceTexture == nil {
            guard let input = engine.makeTexture(width: width, height: height, usage: [.shaderRead]) else { return nil }
            pixels.withUnsafeBytes { raw in
                input.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                              withBytes: raw.baseAddress!, bytesPerRow: width * 4)
            }
            sourceTexture = input
        }
        guard let input = sourceTexture,
              let output = engine.makeTexture(width: dw, height: dh, usage: [.shaderWrite]),
              let commands = engine.queue.makeCommandBuffer(),
              engine.encodeWarpThroughMap(map, source: input, sourceOrigin: (0, 0), destination: rect,
                                          into: output, at: (0, 0), filter: .lanczos3, commands: commands)
        else { return nil }
        let done = DispatchSemaphore(value: 0)
        commands.addCompletedHandler { _ in done.signal() }
        commands.commit()
        done.wait()
        guard commands.error == nil else { return nil }
        var out = [UInt8](repeating: 0, count: dw * dh * 4)
        out.withUnsafeMutableBytes { raw in
            output.getBytes(raw.baseAddress!, bytesPerRow: dw * 4, from: MTLRegionMake2D(0, 0, dw, dh), mipmapLevel: 0)
        }
        return Picture(pixels: out, width: dw, height: dh, frame: frame)
    }
}
