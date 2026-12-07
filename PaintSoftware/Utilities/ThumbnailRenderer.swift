import UIKit

enum ThumbnailRenderer {
    static func render(_ raster: RasterLayerTexture, canvasSize: CGSize, thumbnailSize: CGSize) -> UIImage? {
        guard canvasSize.width > 0, canvasSize.height > 0 else {
            return UIImage()
        }
        let renderScale = max(min(thumbnailSize.width / canvasSize.width, thumbnailSize.height / canvasSize.height), 0.01)
        let size = CGSize(width: canvasSize.width * renderScale, height: canvasSize.height * renderScale)
        // `raster` is always at native resolution, so this is a downscale — made from the version's
        // own pixels or its file at thumbnail size (`RasterSource.thumbnailImage`), never by decoding
        // a canvas-sized picture and keeping it.
        guard let source = raster.snapshot() else {
            return UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { _ in }
        }
        guard case .success(let image) = source.thumbnailImage(size: size, format: PixelOps.transparentFormat())
        else { return nil }
        return image
    }

    /// Same downscaling as the drawing-based overload, for a cel that's been rendered to a single
    /// flattened image (see `PixelOps.rasterize`) because a select/move/fill/clear operation baked
    /// raster content into it.
    static func render(_ image: UIImage, canvasSize: CGSize, thumbnailSize: CGSize) -> UIImage {
        guard canvasSize.width > 0, canvasSize.height > 0 else {
            return UIImage()
        }
        let renderScale = max(min(thumbnailSize.width / canvasSize.width, thumbnailSize.height / canvasSize.height), 0.01)
        let size = CGSize(width: canvasSize.width * renderScale, height: canvasSize.height * renderScale)
        let renderer = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat())
        let tile = CGRect(origin: .zero, size: size)
        // The picture is asked for at the coarsest level still at least the tile's size (`PictureSource`);
        // what comes back is drawn into the tile, which shrinks the rest of the way.
        guard let cg = image.cgImage else { return renderer.image { _ in image.draw(in: tile) } }
        let picture = ImagePictureSource(cg)
        let level = thumbnailLevel(of: picture, for: size)
        return renderer.image { _ in
            picture.read(picture.whole(at: level), level: level) { region in
                if region.isWhole(of: picture) { image.draw(in: tile) }
                else { UIImage(cgImage: region.image, scale: 1, orientation: .up).draw(in: region.placement(in: tile, of: picture)) }
            }
        }
    }

    /// The coarsest level of `picture` whose pixels are still no fewer than `size`'s — the most a thumbnail needs.
    static func thumbnailLevel(of picture: PictureSource, for size: CGSize) -> Int {
        var level = 0
        while picture.size(of: level + 1).width >= Int(size.width.rounded(.up)),
              picture.size(of: level + 1).height >= Int(size.height.rounded(.up)), level < 30 { level += 1 }
        return level
    }
}
