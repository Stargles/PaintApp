# NOTES — TODO 32 step V2 (`PictureSource`), tmp/dec7-v2

## 1. Goal and done-bar
VIEWPORT_RENDER.md §4 V2: every reader of a canvas-sized picture asks for *rect R at level ℓ*; backed first by
today's `LayerPicture`/`CGImage`, **no behaviour change**; V3/V5 back it with `TileStore` without touching readers.
Plus the V1 leftovers. Done-bar: adapter logic tests mutation-killed; Debug + Release fast tier reconciled; UI
classes for the readers; byte-identical pictures main vs branch through every converted reader; window draw and a
one-tap edit timed A/B (CPU idle recorded); seam check, pbxproj dup-id [], plutil; doc V2 row + TODO 32 State.

## Protocol shape (Engine/PictureSource.swift)
```swift
nonisolated protocol PictureSource {
    var width: Int { get }   // level 0, pixels
    var height: Int { get }
    /// `body` gets pixels covering at least `rect` of level `level` (clamped to the level); the region's
    /// image is valid only inside `body`. Nil when nothing of `rect` is on the picture, or the picture
    /// moved on since it was handed out (a `LayerPicture` wrapper no longer current).
    func read<T>(_ rect: PixelRect, level: Int, _ body: (PictureRegion) -> T) -> T?
}
nonisolated struct PictureRegion {
    let image: CGImage    // the pixels
    let level: Int        // the level they are at: never coarser than asked; finer means the reader reduces the rest
    let rect: PixelRect   // which pixels of `level` the image holds (⊇ the asked rect ∩ the level)
}
extension PictureSource: levelSize(ℓ) = ceil(n / 2^ℓ) (TilePyramid's, CanvasFilter's), rect(of canvas rect),
  premultipliedBytes(rect) / premultipliedAlpha(rect) (CoreGraphicsCompositor's conversion, at the region's offset).
```
One adapter: `ImagePictureSource` over a `CGImage` — answers the whole image, level 0, rect = whole. `.whileCurrent(UIImage)`
adds `LayerPicture`'s fence + revision check (what `CanvasPictureView` did by hand). Region origin 0 → readers run the
exact arithmetic they ran before (byte-identical by construction; the harness checks).

## Readers converted
1. Window draw — `BakedFrameWindow.draw(source:…)`: R = the window's preimage bbox, ℓ = `CanvasFilter.level`; callers
   `CanvasPictureView.mint` (fence moves into the adapter) and `CanvasView.mintBakedFrame`. Clip (onion) too.
2. Strip source — `PixelOps.rasterizeUncached`, a strip's band of a vector cel's picture: R = the strip window.
3. `StripedCompositor.streamFlatStack` leaf draw: R = whole frame.
4. `MaskResolver`: `coverage(fromAlphaOf:)`, `apply(_:to:)`, and a source composite's alpha/bytes read.
5. Fill reference — `makeFillReference`'s RGBA copy of the window composite.
6. Eyedropper — `sampledColor`: R = the one pixel.
7. Thumbnails — `ThumbnailRenderer.render(image:)`: whole picture at the coarsest level ≥ the thumbnail.
Not converted: export (`FrameExportSession`) reads a bake store `DecodedFrame` (`cropped(to: cut)`), not a
LayerPicture/CGImage — it already asks for rect R at level 0; V6 replaces its source. Compositor internals
(`CoreGraphicsCompositor`/Metal sources) are V3's (`RasterizeKey`/`UploadCache.Key` → `TileKey`).

## Decisions
- V1 leftover (a): `BakeFile` already calls `TileCodec.pack`/`unpack` on main (192 era) — nothing to do.
- V1 leftover (b), one disk limit: `DiskLedger` — every holder of rebuildable disk bytes (bake roots, tile stores
  sharing it) registers; each holder's room = `BakeDiskLimit.bytes(free + all held) − what the others hold`.

## Next step
Implement Engine/PictureSource.swift, convert readers 1–7, logic tests, byte-identity harness.
