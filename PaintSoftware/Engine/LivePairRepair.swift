import CoreGraphics
import Foundation

/// **The live pair held, repaired where an edit changed it, rather than composited again** — PERFORMANCE §44.1.
///
/// An Undo tapped at rest moves the key, so the pair held is stale, and the canvas never shows a stale pair from
/// rest: it waited for a whole new one. Where the layers above the active one grade (the owner's Test1: HSV over
/// the drawing) the pair is one picture of the whole frame (`LivePairCut.overHost`), so that was a whole-frame
/// composite — MEASURED 1.9–2.9 s at 5000² in Release for an Undo whose ink is a few hundred pixels across.
///
/// Each band of the new recipe is taken from the band held where it can be: **reused** when no leaf it reads
/// changed, **repaired** when the leaves that changed are vector ink whose change is bounded, composited whole
/// otherwise. The window is the exact diff of the two recipes' frozen elements
/// (`VectorCanvas.Frozen.changedInk`), framed as the bake frames ink (`PixelOps.FrozenCel.changedExtent`) and
/// grown by `FrameTileKeys`' rule — the ink itself where every effect reads only its own pixel, else whole rows
/// grown by the tree's apron. The window is composited by the bake's tile path (`FrameBaker.composite(_:core:…)`),
/// byte for byte the whole band's, over a copy of the held band (`LivePairRepairLogicTests` pins both backends).
nonisolated enum LivePairRepair {

    /// **What a live picture was minted from**, kept with its bands so the next mint can tell which still stand
    /// and where the others changed. Values only, and no pixels: a leaf's cel is kept only when it shows its
    /// vector tier alone, so a held picture never holds a layer's old raster.
    struct Basis {
        let bands: [[RenderNode]]
        let canvasSize: CGSize
        let paper: RenderBackground?
        let quality: RenderQuality
        let frame: Int
        let maskStacks: [MaskSource: [RenderNode]]
        let leaves: [Leaf?]

        struct Leaf {
            let version: LayerContentVersion
            /// The cel, when it shows its vector tier alone — what a change of it is bounded against.
            let ink: PixelOps.FrozenCel?
        }

        init(_ recipe: SandwichRecipe) {
            bands = recipe.bands
            canvasSize = recipe.canvasSize
            paper = recipe.paper
            quality = recipe.quality
            frame = recipe.frame
            maskStacks = recipe.maskStacks
            leaves = recipe.leaves.map { leaf in
                leaf.map { leaf in
                    guard case .cel(let cel)? = leaf.content, cel.derived == nil, cel.display == nil,
                          cel.bakedImage == nil, cel.strokesImage == nil, cel.vector != nil
                    else { return Leaf(version: leaf.version, ink: nil) }
                    return Leaf(version: leaf.version, ink: cel)
                }
            }
        }
    }

    /// The pair held: what it was minted from, and one picture per band (nil where none was made).
    struct Held {
        let basis: Basis
        let pictures: [CGImage?]
    }

    /// What one band of a new recipe takes from the band held.
    enum Plan: Equatable {
        /// No leaf the band reads changed: the held picture is the band.
        case reuse
        /// `core` (frame pixels) changed; composited over a copy of the held picture with `apron` rows of context.
        case repair(core: CGRect, apron: Int)
        /// The change cannot be bounded, or nothing is held to repair: the band is composited whole.
        case composite
    }

    /// **Band `index` of `recipe` against the band held.** Same band tree, mask stacks, size, paper, quality and
    /// frame — or the band is composited whole. A leaf whose identity (`LeafSnapshot.version`) is unchanged reads as
    /// before; a changed one must be drawn plainly by its own node (`FrameTileKeys.plainlyDrawnLeaves`), read by no
    /// mask (a mask carries a layer's ink across the frame, the owner's HSV vector layer graded through its own ink),
    /// and show its vector tier alone, both times. Every leaf a mask reads must be unchanged, so every mask is.
    static func plan(band index: Int, of recipe: SandwichRecipe, held: Basis) -> Plan {
        guard recipe.bands.indices.contains(index), held.bands.count == recipe.bands.count,
              held.bands[index] == recipe.bands[index], held.maskStacks == recipe.maskStacks,
              held.canvasSize == recipe.canvasSize, held.paper == recipe.paper, held.quality == recipe.quality,
              held.frame == recipe.frame, held.leaves.count == recipe.leaves.count else { return .composite }
        let band = recipe.bandRecipe(index)
        let plain = FrameTileKeys.plainlyDrawnLeaves(band)
        let masked = Set(recipe.maskStacks.values.flatMap(\.leafLayerIndices))
        var changed = CGRect.null
        for leaf in Set(recipe.bands[index].leafLayerIndices).union(masked) {
            switch (held.leaves[leaf], recipe.leaves[leaf]) {
            case (nil, nil):
                continue
            case let (before?, after?) where before.version == after.version:
                continue
            case let (before?, after?):
                guard plain.contains(leaf), !masked.contains(leaf), let older = before.ink, case .cel(let cel)? = after.content
                else { return .composite }
                switch cel.changedExtent(since: older, inFrameOf: recipe.canvasSize) {
                case .nothing: continue
                case .within(let ink): changed = changed.union(ink)
                case .unknown: return .composite
                }
            default:
                return .composite
            }
        }
        guard !changed.isNull else { return .reuse }
        let width = Int(recipe.canvasSize.width.rounded()), height = Int(recipe.canvasSize.height.rounded())
        let apron = StripedCompositor.apron(of: band.tree, maskStacks: band.maskStacks, frameSize: (width, height))
        let core = (FrameTileKeys.effects(band).allSatisfy(\.readsOnlyItsOwnPixel)
            ? changed
            : CGRect(x: 0, y: changed.minY - CGFloat(apron), width: CGFloat(width),
                     height: changed.height + 2 * CGFloat(apron)))
            .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        return core.isEmpty ? .reuse : .repair(core: core, apron: apron)
    }

    /// **Band `index` of `recipe` as a picture** — the band held, the band held repaired, or the band composited
    /// whole (`plan`). With nothing held it is exactly the whole composite the pair always made.
    static func picture(ofBand index: Int, of recipe: SandwichRecipe, held: Held?, budgetBytes: Int) -> CGImage? {
        let band = recipe.bandRecipe(index)
        guard let held, held.pictures.indices.contains(index), let base = held.pictures[index]
        else { return band.composite(budgetBytes: budgetBytes) }
        switch plan(band: index, of: recipe, held: held.basis) {
        case .reuse:
            note(\.reused)
            return base
        case .repair(let core, let apron):
            if let repaired = repair(band, of: base, core: core, apron: apron, budgetBytes: budgetBytes) {
                note(\.repaired)
                return repaired
            }
        case .composite:
            break
        }
        note(\.whole)
        return band.composite(budgetBytes: budgetBytes)
    }

    /// `core` of `band` composited over a copy of `base` — a new picture, 32-bit BGRA premultiplied first in
    /// device RGB (the bake's own pixels, `DecodedFrameRing.makeImage`), admitted by the one budget for as long
    /// as it lives. Its cels' windows are walked, never made whole (`StripedCompositor.keepsWholePictures`): a
    /// whole picture of the cel that changed is the cost this exists to avoid. Nil when refused or cancelled.
    static func repair(_ band: FrameRecipe, of base: CGImage, core: CGRect, apron: Int, budgetBytes: Int) -> CGImage? {
        let width = Int(band.canvasSize.width.rounded()), height = Int(band.canvasSize.height.rounded())
        let count = width * height * 4
        guard base.width == width, base.height == height, count > 0,
              let grant = MemoryBudget.shared.admit(count) else { return nil }
        guard let buffer = malloc(count) else { grant.release(); return nil }
        let made = copyBGRA(of: base, into: buffer, width: width, height: height)
            && StripedCompositor.$keepsWholePictures.withValue(false) {
                FrameBaker.composite(band, core: core, apron: apron, budgetBytes: budgetBytes, into: buffer, width: width)
            }
        guard made else { free(buffer); grant.release(); return nil }
        return PixelOps.image(adopting: buffer, grant: grant, width: width, height: height, bytesPerRow: width * 4,
                              space: PixelOps.deviceRGBColorSpace, bitmapInfo: bgra, shouldInterpolate: false)
    }

    private static let bgra = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                                           | CGBitmapInfo.byteOrder32Little.rawValue)

    /// `image`'s pixels as BGRA into `buffer`: its own bytes when it is already that layout (a picture this made,
    /// or a striped composite's), else drawn through a context in device RGB, as the bake converts a composite
    /// (`FrameBakeStore.bgraBytes`) — so a pixel copied here is the pixel the bake would have written.
    private static func copyBGRA(of image: CGImage, into buffer: UnsafeMutableRawPointer, width: Int, height: Int) -> Bool {
        let count = width * height * 4
        if image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.bytesPerRow == width * 4,
           image.bitmapInfo == bgra, let data = image.dataProvider?.data, CFDataGetLength(data) >= count,
           let bytes = CFDataGetBytePtr(data) {
            withExtendedLifetime(data) { _ = memcpy(buffer, bytes, count) }
            return true
        }
        guard let context = CGContext(data: buffer, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: PixelOps.deviceRGBColorSpace,
                                      bitmapInfo: bgra.rawValue) else { return false }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }

    // MARK: - Census

    /// Bands taken from the pair held since launch — `rp:` on `canvas.host`, read by `UndoAtRestUITests`.
    struct Counts { var reused = 0, repaired = 0, whole = 0 }
    static var counts: Counts { lock.lock(); defer { lock.unlock() }; return tally }
    nonisolated(unsafe) private static var tally = Counts()
    private static let lock = NSLock()
    private static func note(_ field: WritableKeyPath<Counts, Int>) {
        lock.lock(); tally[keyPath: field] += 1; lock.unlock()
    }
}
