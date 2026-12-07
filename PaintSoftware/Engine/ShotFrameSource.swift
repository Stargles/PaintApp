import CoreGraphics
import Foundation

/// **A closed shot's frames, read from its preview** (FILM_AND_SOUND.md §4.1, F6) — what the film's monitor and its
/// export walk ask for a shot that is not open. Made for one package; every read is **token-checked**: the package's
/// manifest is hashed again (`KeptBakes.token`) and the file's own header must carry that token, so a preview of an
/// older save, or one copied in from elsewhere, is never shown. A stale shot answers nil — the film shows the shot's
/// thumbnail with the amber bar (Q6A) and asks `ShotPreviewRenderer` for it.
///
/// Reading is the bake's own read path (a file read and an LZ4 decode per tile), off the main thread.
nonisolated struct ShotFrameSource {

    let package: URL
    let level: ShotPreviewLevel

    init(package: URL, level: ShotPreviewLevel = .monitor) {
        self.package = package
        self.level = level
    }

    /// Whether the package has a preview of every frame of what it is now.
    var status: ShotPreviews.Status { ShotPreviews.status(of: package, level: level) }

    /// **Frame `frame` of the shot, at the preview's level** — nil when the package has no preview for its current
    /// save, the frame is not in it, or the file does not decode. `PictureSource` over the pixels: readers ask for a
    /// rect at a level like any other picture.
    func frame(_ frame: Int) -> ShotFramePicture? {
        guard let token = KeptBakes.token(ofPackageAt: package) else { return nil }
        let url = ShotPreviews.frameURL(frame, in: ShotPreviews.setURL(package: package, token: token))
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let (header, decoded) = ShotPreviewFile.decode(data, token: token),
              header.level == level, let image = decoded.makeImage() else { return nil }
        return ShotFramePicture(width: header.width, height: header.height, level: header.level.pyramidLevel,
                                image: image, pixels: decoded)
    }
}

/// **One frame of a closed shot as a `PictureSource`** (VIEWPORT_RENDER §2.2, V2): level 0 is the shot's bake size;
/// the pixels held are one level of it. A read at that level or a coarser one is handed the whole held level (the
/// reader reduces the rest, `PictureRegion.levelsLeft`); a read finer than what is held answers nil — a preview is
/// never passed off as full detail (RENDER §2.12: export reads the full level, §4.5).
nonisolated struct ShotFramePicture: PictureSource {
    let width: Int
    let height: Int
    /// The level `image` is at.
    let level: Int
    let image: CGImage
    /// The decoded bytes `image` wraps (no copy) — the export walk and the film's ring read them directly.
    let pixels: DecodedFrame

    func read<T>(_ rect: PixelRect, level asked: Int, _ body: (PictureRegion) -> T) -> T? {
        guard asked >= level else { return nil }
        let extent = size(of: asked)
        guard rect.width > 0, rect.height > 0, rect.x < extent.width, rect.y < extent.height,
              rect.x + rect.width > 0, rect.y + rect.height > 0 else { return nil }
        return body(PictureRegion(image: image, level: level, rect: whole(at: level)))
    }
}
