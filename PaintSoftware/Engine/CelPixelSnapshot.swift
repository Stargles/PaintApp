import CoreGraphics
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

    struct Patch {
        let image: UIImage
        let rect: CGRect
        let changed: Bool
    }

    /// **The cel's pixels moved by a Liquify gesture**, at full resolution (LIQUIFY.md §3 rule 4): the gesture's
    /// dabs build an inverse map (`LiquifyDabs`), and the original pixels are resampled through it once
    /// (`warpThroughMap`). `bridge` carries a pixel to the field's space. The patch covers exactly the pixels of
    /// `window` (in the field's space) — the rectangle the picture is presented in — and is nil when the gesture
    /// can move a pixel outside it (a partial picture is never shown) or the map cannot be made.
    ///
    /// The working memory is admitted as the answer it is (TODO 13: never refused, room is made). Synchronous: on
    /// the GPU it waits for its own command buffer, on the background lane that resolves the tick (LIQUIFY.md §8
    /// L2 keeps the per-tick shape; L3 makes the lane completion-based and incremental).
    func liquified(by field: LiquifyField, in window: CGRect, through bridge: PoseMap? = nil,
                   engine: MetalWarpEngine? = MetalWarpEngine.shared) -> Patch? {
        let canvas = CGRect(origin: .zero, size: size)
        guard let space = LiquifyDabs.Space(bridge: bridge), let held = space.pixelBounds(of: window),
              let map = LiquifyDabs.makeMap(for: field, in: space) else { return nil }
        let rect = held.integral.intersection(canvas)
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
        let reach = map.rect.intersection(canvas)
        guard reach.isNull || rect.contains(reach) else { return nil }
        let sourceRect = rect.insetBy(dx: -1, dy: -1).intersection(canvas)
        let sw = Int(sourceRect.width), sh = Int(sourceRect.height)
        let width = Int(rect.width), height = Int(rect.height)
        // The window's original pixels (as a picture and as bytes), the result and its readback.
        let workingBytes = sw * sh * 8 + width * height * 8
        guard let grant = MemoryBudget.shared.admit(workingBytes),
              case .success(let working) = residency.admitWorking(workingBytes) else { return nil }
        defer { withExtendedLifetime((grant, working)) {} }
        guard let source = replacementWindow(in: sourceRect), let cg = source.cgImage,
              let bytes = CoreGraphicsCompositor.premultipliedBytes(cg, width: sw, height: sh) else { return nil }
        let warped = LiquifyDabs.picture(bytes, sourceRect: sourceRect, through: map, field: field, space: space,
                                         destination: rect, engine: engine)
            ?? LiquifyDabs.referencePicture(bytes, sourceRect: sourceRect, field: field, space: space, destination: rect)
        guard let warped,
              case .success(let output) = RasterSurface.allocate(width: width, height: height, using: residency),
              case .success = output.replacePixels(with: warped),
              case .success(let image) = output.image() else { return nil }
        var changed = false
        let dx = Int(rect.minX - sourceRect.minX), dy = Int(rect.minY - sourceRect.minY)
        for y in 0..<height {
            let a = (y * width) * 4, b = ((y + dy) * sw + dx) * 4
            if !warped[a..<(a + width * 4)].elementsEqual(bytes[b..<(b + width * 4)]) { changed = true; break }
        }
        return Patch(image: image, rect: rect, changed: changed)
    }

    /// One canvas allocation at lift; every preview before it held only its window.
    func committing(_ patch: Patch) -> RasterSource? {
        guard let surface = render(in: CGRect(origin: .zero, size: size), applying: patch) else { return nil }
        return RasterSource.snapshot(of: surface, size: size)
    }

    func replacementWindow(in rect: CGRect, applying patch: Patch? = nil) -> UIImage? {
        guard let surface = render(in: rect, applying: patch),
              case .success(let image) = surface.image() else { return nil }
        return image
    }

    private func render(in rect: CGRect, applying patch: Patch?) -> RasterSurface? {
        // Resolve every required tier before drawing. An unavailable tier refuses the whole window;
        // nil input is logical absence and remains different from a failed read.
        let rasterImage: UIImage?
        let bakedImage: UIImage?
        do {
            rasterImage = try raster?.resolveImage().get()
            bakedImage = try baked?.resolveImage().get()
        } catch { return nil }
        guard case .success(let output) = RasterSurface.allocate(width: Int(rect.width), height: Int(rect.height),
                                                                  using: residency) else { return nil }
        guard case .success = output.mutate({ context in
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            let content = CGRect(origin: CGPoint(x: -rect.minX, y: -rect.minY), size: size)
            bakedImage?.draw(in: content)
            rasterImage?.draw(in: content)
            if let patch {
                let local = patch.rect.offsetBy(dx: -rect.minX, dy: -rect.minY)
                context.clear(local)
                patch.image.draw(in: local)
            }
        }) else { return nil }
        return output
    }
}
