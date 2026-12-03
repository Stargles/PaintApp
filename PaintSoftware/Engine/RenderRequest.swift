import UIKit
import SwiftUI

// MARK: - The compositor's input
//
// Everything the compositor needs to produce one frame, captured as immutable values. See
// LAYER_COMPOSITING.md §9.1 point 3, which is the reason this type exists at all:
//
//     "A pure, snapshot-driven entry point: composite(RenderRequest) -> Texture, where the request
//      carries an immutable tree snapshot, the frame, the canvas size, and a quality. No @Published
//      reads, no UIKit view access, no live RasterLayerTexture/VectorCanvas reads."
//
// The temptation is to hand the compositor `[Layer]` and let it pull pixels as it walks — which is
// what `CanvasManager+Fill.swift`'s `compositeReferenceRGBA` does, capturing `(layer, cel)` tuples
// and calling `cel.raster.renderToUIImage()` from the fill lane. That works only because
// `RasterLayerTexture` and `VectorCanvas` each hold an `NSLock`, so it is thread-*safe* without
// being a snapshot: the bytes it reads are whatever the user had drawn by the time the lock was
// taken, which for a boundary reference is fine and for a rendered frame is a torn image. §9.1 is
// explicit that the compositor does not get to make that trade, and `ProjectStore.SaveSnapshot`
// (ProjectStore.swift:126) is the pattern that already got this right in this codebase — resolve on
// main, hand the other side values it owns outright.
//
// Doing it this way costs one main-thread render per visible leaf per request, and those renders are
// memoized by `version` on both texture types, so for a stack nobody has drawn on since the last
// request it is a cache read apiece. That is the price of §9.2's background renderer being a thread
// rather than a rewrite.

/// One leaf's pixels for one frame: already composited down to a single image, and owned outright.
///
/// The flattening (baked → live strokes → vector → the live fill preview on top) is
/// `PixelOps.rasterize(cel:)`'s job and stays there — it sits *below* the compositor (§2) and has
/// ~10 other callers. What this type adds
/// is the ownership guarantee: by the time a `RenderRequest` exists, every leaf is a `CGImage` that
/// no live object can mutate.
struct LayerRenderSource {

    /// Canvas-sized, scale 1 — the invariant everything in `PixelOps` already renders at and
    /// `opaqueContentBounds` already documents. `CGImage` rather than `UIImage` because the two
    /// consumers that matter both want it: Metal uploads from a `CGImage`, and a byte-identical
    /// comparison has no business guessing at a `UIImage`'s scale or orientation.
    let image: CGImage

    // **There is deliberately no `contentVersion` here, and the reason is a measurement.**
    //
    // §9.1 point 1 asks for propagating content versions so cached composites can key on them, and
    // this type first carried one as `ObjectIdentifier(image)` — safe against ABA, because whoever
    // cached it retained the image. It was also useless: `PixelOps.rasterize` builds a fresh
    // `UIImage` on every call, so `makeRenderRequest` mints new `CGImage`s for every leaf on every
    // request and an identity key cannot hit, ever. `MetalCompositor`'s upload cache was measured at
    // a zero hit rate and removed.
    //
    // A key that *would* hit has to come from the model rather than from the rendered result — the
    // cel's ID with `RasterLayerTexture.version`, `VectorCanvas.version`, and the identity of
    // `bakedImage`, plus the request's quality, since `.preview` and `.full` are
    // different pixels. That is real work with an ABA hazard to handle, and it belongs with the cache
    // that needs it. §5.2's sandwich is that cache, and it caches *composites* of everything above
    // and below the active layer rather than one texture per layer — which is both the thing §5.3
    // asks for and a far better ratio than caching leaves.
    //
    // Phase 6 is the second cache to need that key (`MaskResolver`), so the request carries it as
    // `contentVersions` — beside the pixels rather than inside this type, because it is indexed the
    // same way and a mask keys on the versions of a *set* of layers rather than of one.
}

extension LayerRenderSource {

    /// A `PaletteColor` already collapsed to numbers — what a value layer contributes, resolved.
    ///
    /// **It is a separate type because the resolution and the memset run in different places now.**
    /// `Color.rgbaComponents` goes through `UIColor(_:).resolvedColor(with:)` and a
    /// `UITraitCollection`, which is the one read on this whole path whose thread-safety no doc
    /// comment in this codebase establishes; `renderSources` kept the value layer in its main-actor
    /// pass for exactly that reason. Filling a canvas-sized buffer with four known numbers needs no
    /// such argument, and it is the half that is proportional to canvas area. So the resolve stays on
    /// the main actor at mint time (`LeafSnapshot.Content.solid`) and the fill moves with everything
    /// else.
    struct SolidColor: Hashable {
        let r: Double, g: Double, b: Double, a: Double

        init(_ color: PaletteColor) {
            let c = color.color.rgbaComponents
            (r, g, b, a) = (c.r, c.g, c.b, c.a)
        }
    }

    /// One flat colour across the whole canvas — §4.5's value layer, resolved into a source the
    /// compositor cannot tell apart from a layer somebody painted flat.
    ///
    /// **Built from bytes rather than drawn through a `UIGraphicsImageRenderer`, so the colour *is*
    /// the bytes.** Both backends normalise a source through a device-RGB premultiplied context on the
    /// way in — `CoreGraphicsCompositor.premultipliedBytes` and `MetalCompositor.upload`, which is the
    /// pair whose agreeing on this conversion is half of why the backends can be compared byte for
    /// byte at all — so a buffer already in exactly that layout passes through both unchanged, and the
    /// two agree by construction rather than to within whatever a renderer's colour space and
    /// preferred range happen to round to.
    ///
    /// Premultiplied, and `.toNearestOrEven` for the same reason every other byte path in this engine
    /// uses it: it is the rule Metal's float→unorm8 conversion follows, so a fill below full alpha
    /// lands on the byte the compositor would have produced rather than one step off it.
    ///
    /// Returns nil only for a degenerate canvas size, which is the answer the guard in
    /// `makeRenderRequest` already gives for the same input.
    static func solid(_ color: SolidColor, canvasSize: CGSize) -> CGImage? {
        let width = Int(canvasSize.width.rounded()), height = Int(canvasSize.height.rounded())
        guard width > 0, height > 0 else { return nil }

        let c = color
        func byte(_ value: Double) -> UInt8 {
            UInt8((min(max(value, 0), 1) * 255).rounded(.toNearestOrEven))
        }
        let texel = (r: byte(c.r * c.a), g: byte(c.g * c.a), b: byte(c.b * c.a), a: byte(c.a))

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for offset in stride(from: 0, to: bytes.count, by: 4) {
            bytes[offset] = texel.r
            bytes[offset + 1] = texel.g
            bytes[offset + 2] = texel.b
            bytes[offset + 3] = texel.a
        }
        return CoreGraphicsCompositor.makeImage(fromPremultiplied: bytes, width: width, height: height)
    }
}

/// One layer's pixels at one frame, **by model identity rather than by rendered result** — the key
/// every cache downstream of a snapshot is allowed to use.
///
/// Deliberately the same identity `PixelOps.RasterizeKey` is built from, because it is the same
/// question: that memo is what makes taking a snapshot cheap, and a second key that moved when it did
/// not would re-render for nothing. The two `UIImage` tiers are compared by object identity because
/// that is how they change — a fill or a bake replaces them wholesale rather than drawing into them.
///
/// **Identity *and* version, for both tiers, and the identity is the load-bearing half.** A version
/// alone is monotonic only within one object's lifetime, while a cel id outlives any number of them:
/// reopening a project rebuilds every `RasterLayerTexture` with its counter back at 0 under the same
/// cel id, so a version-only key can match an entry cached before the last edit and serve pre-edit
/// pixels. Undo can swap in a texture object the same way. This is the mistake §9.1's original
/// `contentVersion` made from the other end — keying on the rendered `CGImage` that
/// `PixelOps.rasterize` mints fresh every call, measured at a zero hit rate and deleted in phase 2.
///
/// Lifted out of `CanvasView.Coordinator` in phase 6, where it was `SandwichKey`'s private business
/// until `MaskResolver` needed exactly the same answer. Two spellings of it would be two things to
/// keep right.
///
/// **`valueFill` and `effect` are the two components that do not come from a cel, and §4.5/§4.4 are
/// why.** A value layer's pixels are not in its cel — in flat-colour mode the *colour* is its content
/// and in effect mode the *grade* is — so a document whose only change is one of those would leave
/// every component above unmoved, and the caches keyed on this would go on serving the old picture: a
/// mask reading that layer as a source would resolve to a stale coverage. Nil for every other kind, so
/// no existing key moved when either field arrived.
///
/// **`effect` is here even though it is elided from `sources`, and that pairing is the whole point.**
/// `leafSnapshots` records no pixels for a grading layer (it has none) but still records a version for
/// it, because "what does this leaf contribute" and "what does this leaf draw" stopped being the same
/// question when §4.4's wrapper became a mode of an ordinary layer. See that function.
///
/// **This does not make it the live canvas's invalidation mechanism, and it was never needed as one.**
/// The tempting reading of the phase-9 gap is that an effect slider would fail to repaint the canvas
/// because the grade is not in a cache key — but `CanvasView.SandwichKey` carries the whole derived
/// `[RenderNode]`, `RenderNode` is `Equatable`, and `RenderNode.effect` holds the grade verbatim for
/// both of §4.4's wrappers. So the sandwich already moves on a grade change, from the tree half of its
/// key, and it moves for a *folder's* grade too — which nothing indexed by layer could ever cover.
/// This field is for the cache that has no tree in its key: `MaskResolver`'s.
///
/// **Hashed by hand, and only to skip `effect`.** `Effect` is `Equatable` but not `Hashable`, and
/// making it so means conforming it plus its thirteen payload structs, `CurvePoint`, `GradientStop`
/// and `CodableColor` — seventeen declarations in a file this change has no other business in — to buy
/// nothing but bucket spread. Hashing is allowed to collide; **equality** is what decides a cache hit,
/// and equality is synthesized and does include `effect`. Two versions differing only in their grade
/// therefore land in one bucket and are then told apart correctly, which is the contract.
struct LayerContentVersion: Hashable {
    let celID: UUID
    let raster: UUID
    let rasterVersion: Int
    let vector: UUID?
    let vectorVersion: Int
    let bakedImage: UUID?
    let valueFill: ValueFill?
    let effect: Effect?
    /// **The `ContentProvider` seam's half of this key** — the identity of whatever the cel *shows*
    /// rather than stores (`DerivedCelContent`). KEYFRAMES §4.5 names this and `PixelOps.RasterizeKey`
    /// as the pair that both need it, and explains why forgetting either is invisible: `SandwichKey`
    /// compares the whole `[RenderNode]`, so the composite rebuilds dutifully — from the stale
    /// flatten underneath. Nil for a cel with no derivation, which is every cel in a document using
    /// neither animation system.
    let derived: AnyHashable?
    /// **KEYFRAMES §4.4's container pose, as `PoseMap.encoded`** — the transformation layer above
    /// this leaf, or the folder around it, resolved at this frame. Six numbers for an affine pose and
    /// nine for a keystone (§8 stage 5b), and the count is itself the tag.
    ///
    /// **Not implied by `derived`, which is the whole reason it is a field of its own.** A *vector*
    /// cel folds the same pose into `PosedCelIdentity.inherited`, so for that tier this is redundant;
    /// a cel whose ink is in the **raster** tier has no derivation at all — `posedCelContent` answers
    /// nil without a `vector` — and is posed by `PixelOps.FrozenCel.pose` through the CTM instead
    /// (§2.12's two currencies). Without this field that leaf's version is identical at every frame
    /// of a move, and §4.5's failure arrives in its exact described form: `SandwichKey` compares the
    /// whole tree, so the composite rebuilds dutifully from the un-posed flatten.
    ///
    /// Nil for every leaf under no transformation layer, which is every leaf of every document that
    /// has not used the feature — so an untouched document's keys are the keys it had.
    let pose: [CGFloat]?

    init(cel: Cel, valueFill: ValueFill? = nil, effect: Effect? = nil, derived: AnyHashable? = nil,
         pose: PoseMap? = nil) {
        celID = cel.id
        self.valueFill = valueFill
        self.effect = effect
        self.derived = derived
        self.pose = pose.map(\.encoded)
        raster = cel.raster.residencyID
        rasterVersion = cel.raster.version
        vector = cel.vector?.residencyID
        // -1 rather than 0 for "no vector tier at all", so acquiring an empty one is a change.
        // `documentVersion`, not `version`: this key reaches `FrameBakeKey` and `FrameBaker`'s cel
        // stamps, and a live stream frame must not re-bake a cel's span per tick — see
        // `VectorCanvas.documentVersion`.
        vectorVersion = cel.vector?.documentVersion ?? -1
        bakedImage = cel.bakedImage?.residencyID
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(celID)
        hasher.combine(raster)
        hasher.combine(rasterVersion)
        hasher.combine(vector)
        hasher.combine(vectorVersion)
        hasher.combine(bakedImage)
        hasher.combine(valueFill)
        hasher.combine(derived)
        hasher.combine(pose)
    }
}

/// How large the **live canvas's** composites are rendered, as a fraction of the canvas.
///
/// **A different axis from `RenderQuality`, and the two are deliberately not merged.** Quality is
/// about how a *stroke* is put down — `.preview` stamps one `CGPath` where `.full` stamps hundreds of
/// dabs — and it changes what a layer's own pixels look like at full size. This changes how many
/// pixels there are. An artist choosing between them is choosing between "slightly different mark"
/// and "same picture, softer", which are not the same trade and should not share a control.
///
/// **It reaches only `makeSandwichRecipe`, and that containment is the whole safety argument.**
/// Everything else that composites goes through `makeRenderRequest` and is untouched: the project
/// thumbnail, the saved package, `MaskResolver`'s source stacks. So this setting cannot degrade
/// anything that is written to disk or looked at later — the only thing it can make smaller is the
/// image on screen right now, which is regenerated from scratch on the next rebuild.
///
/// **And it only bites on documents that engage the compositor at all** (`isSandwichEngaged` →
/// `needsCompositorOnCanvas`). A stack with no blend modes, masks, effects or nodes stays on Core
/// Animation's row of layer hosts at native resolution and this setting does nothing to it. That is
/// the right shape for a performance knob: it is inert exactly where there was no problem, and it
/// applies exactly to the documents that made the artist reach for it.
enum RenderResolution: String, CaseIterable, Identifiable {
    case full
    case threeQuarter
    case half

    var id: String { rawValue }

    var scale: CGFloat {
        switch self {
        case .full:         return 1
        case .threeQuarter: return 0.75
        case .half:         return 0.5
        }
    }

    /// What the artist reads. Percentages rather than names like "Draft", because the number is the
    /// thing they can reason about — half resolution is visibly half, and a word would have to be
    /// learned.
    var title: String {
        switch self {
        case .full:         return "Full"
        case .threeQuarter: return "75%"
        case .half:         return "50%"
        }
    }

    /// The canvas size a composite at this resolution is rendered into.
    ///
    /// **Rounded to whole pixels here rather than left to the backends**, because they do not all
    /// round in the same place: `Compositor` takes `Int(width.rounded())` while `PixelOps.rasterize`
    /// hands the fractional size to a `UIGraphicsImageRenderer`. An odd canvas at 75% would then
    /// produce a source one pixel wider than the composite reading it, which on the GPU is a
    /// full-canvas dispatch over a texture of the wrong size — a garbage frame, not a soft one. One
    /// rounding, upstream of both, removes the question.
    ///
    /// `max(1, …)` because a degenerate canvas must stay degenerate in the same direction the rest of
    /// the pipeline already guards for, rather than becoming a zero-sized texture allocation.
    ///
    /// **`.full` used to be exempted from the rounding by a `guard`, which contradicted every word
    /// above, and the contradiction is measurable.** MEASURED 2026-08-27
    /// (`CompositorParityLogicTests.testBothBackendsAllocateTheSameBufferForAFractionalCanvas`): on a
    /// canvas of 80.2, Metal allocates `Int(80.2.rounded()) = 80` and CoreGraphics'
    /// `UIGraphicsImageRenderer` allocates **81** — UIKit *ceils* a fractional bounds where this
    /// codebase rounds. Two backends, two different buffers, and every per-pixel comparison between
    /// them is then comparing byte arrays of different lengths. `RenderRequest.wholePixels` is what
    /// actually closes that on both request builders; this line is here so the type stops making a
    /// claim its own implementation broke.
    func renderSize(for canvasSize: CGSize) -> CGSize {
        CGSize(width: max(1, (canvasSize.width * scale).rounded()),
               height: max(1, (canvasSize.height * scale).rounded()))
    }
}

/// The canvas backdrop, when the request wants one drawn under the stack.
///
/// Optional because the two consumers disagree and both are right: the **project thumbnail**
/// composites the stack alone onto transparency, while everything the artist is actually looking at
/// wants the paper. That difference has to be expressible rather than assumed, which is why this is a
/// request-level choice and not a property the compositor reads for itself.
/// Visibility is carried by the request's `background` being nil, not by a flag in here — this type
/// exists only when there is something to draw.
///
/// The doc here used to say the live canvas was the consumer that did *not* want one, because it
/// painted its own `paperView` behind the whole stack. That is what BUGS.md's *"Every effect and
/// blend mode is masked to the layer's own ink"* turned out to be: a view behind the composite is a
/// thing no compositor pass can read, so an adjustment layer graded a transparent sheet.
struct RenderBackground: Equatable {
    let color: UIColor

    /// **Which pixels of this request's own buffer the paper covers** — `canvasSize` inset by
    /// `canvasPadding` on every side, scaled into this request's own `canvasSize` and then derived
    /// from the **whole-pixel buffer both backends allocate** (`RenderRequest.wholePixels`), so both
    /// fill exactly the same integers and no rounding can separate them.
    ///
    /// **That last clause is a correction, and the old wording was the bug.** This field used to be
    /// built by rounding the *inset* and leaving the resulting *width* alone, which on a fractional
    /// canvas is not the same thing at all: padding 8.4 on a canvas of 80.8 gave `(8, 8, 64.8, 64.8)`
    /// — an integral origin and a fractional extent. Metal truncated `Int(64.8)` to 64 and left the
    /// last column at its transparent pre-clear; CoreGraphics antialiased that column to 0.8 coverage
    /// and wrote `255 × 0.8`. MEASURED: **max channel delta 204** on column 72 and row 72
    /// (`CompositorParityLogicTests.testTheGPUAndCPUAgreeOnThePaperUnderAFractionalCanvasPadding`).
    /// A fractional canvas is reachable — `setCanvasPadding` folded a continuous slider value into
    /// `canvasSize`, and `ProjectStore` still decodes the two independently for a project saved
    /// before that was rounded at the source.
    ///
    /// **The decision this field records (EFFECT_BACKDROP.md §6 step 3's open question): the paper is
    /// the artwork rect, and the padding margin is not paper.** `CanvasManager.canvasSize` includes
    /// `canvasPadding`, so a fill across the whole buffer — which is what shipped, unnoticed, because
    /// the eyedropper was the only caller — paints canvas colour over a margin the artist is being
    /// shown in light grey. That was invisible while nothing composited a background onto the screen
    /// and stops being invisible the moment the live canvas does: the same document's margin would
    /// read grey with no effect layer in it and paper-coloured with one, because only the second
    /// engages the sandwich. Insetting keeps the margin exactly what it is today in both cases, and
    /// leaves `paddingBackdrop`'s grey showing through a composite that is still transparent there.
    ///
    /// The margin is also not part of the picture anywhere else: a thumbnailed composite — and an
    /// export that includes its padding (TODO (127)) — leaves it transparent, and the grey is a
    /// live-canvas affordance drawn by a view. Filling it would have made the paper mean one thing on
    /// screen and another in the file.
    ///
    /// **Symmetric on all four sides, which is what keeps it out of the flip.** CoreGraphics fills in
    /// UIKit's y-down space and Metal writes in texture space; a rect inset equally everywhere is the
    /// same rect in both, so this field cannot become the kind of parity bug an asymmetric one would.
    let rect: CGRect
}

/// One frame's worth of compositor input.
struct RenderRequest {

    /// The stack as `CanvasManager.renderTree(atFrame:)` derived it — bottom-to-top, folders as 1-input nodes.
    /// A value type all the way down, so it needs no defensive copy.
    let tree: [RenderNode]

    /// Resolved pixels, **indexed by `layers` index** so a `.leaf(layerIndex:)` is a direct subscript.
    /// Parallel to `layers` rather than a dictionary because it is dense and the tree's leaves are
    /// exactly its indices — a dictionary would buy nothing and cost a hash per leaf.
    ///
    /// `nil` means "this leaf contributes nothing at this frame", which covers both a layer with no
    /// cel covering `frame` and a layer that is hidden. Rendering a hidden layer's pixels would be
    /// work nothing reads.
    ///
    /// **Phase 6 made that elision narrower, exactly as this note predicted.** §6.6 is that a mask
    /// ignores its source's visibility — a hidden layer still masks — so `leafSnapshots` now
    /// snapshots a hidden layer that is somebody's mask source. The nil case is unchanged and still
    /// means "contributes nothing at this frame".
    let sources: [LayerRenderSource?]
    /// A required leaf declined its private render. This is distinct from a genuinely empty leaf.
    let sourceResolutionFailed: Bool

    /// Parallel to `sources`: what each leaf *is*, by model identity, for the caches downstream of
    /// this request that key on content rather than on the image object.
    ///
    /// Nil where the leaf contributes nothing at this frame — no block covering it, or hidden and not
    /// read for its alpha. **Not** nil merely because `sources` is, which is what this used to say:
    /// a grading leaf (§4.4) holds no pixels and still has content, so it carries a version while its
    /// source stays nil. See `leafSnapshots`, which argues the split.
    let contentVersions: [LayerContentVersion?]

    /// The stack each mask source resolves to (§6.2), keyed by source.
    ///
    /// **Derived from the whole document rather than from `tree`, and that is the point.** A
    /// sandwich half is a pruned tree, so a masked layer in the `below` half can easily be clipped by
    /// a source that lives in `above` — resolving masks out of `tree` would silently drop it. All
    /// three sandwich requests therefore share one of these, built once from the full tree.
    ///
    /// Every node in these stacks has its visibility forced on, which is §6.6's "a hidden source
    /// still contributes its alpha" expressed where the compositor cannot forget it.
    let maskStacks: [MaskSource: [RenderNode]]

    let frame: Int
    let canvasSize: CGSize

    /// Nil when the stack composites onto transparency — see `RenderBackground`.
    let background: RenderBackground?

    /// `.preview` lets vector leaves resolve from `VectorCanvas`'s cheaper cache, the same knob the
    /// interpolation slider already turns. Reused rather than redefined: §9.1 asks the request to
    /// carry "a quality" and the app already has exactly one notion of what that means.
    let quality: RenderQuality

    /// **Nil for an ordinary whole-frame composite; set when this request is one chunk of a chunked
    /// frame** (RENDER.md §3.4). It changes exactly two things about the walk and nothing else.
    let continuation: ChunkContinuation?

    /// **Nil for a whole frame; set when this request is one horizontal strip of one** (RENDER.md
    /// §3.8). It changes exactly *one* thing about the walk, and it is not a code path.
    ///
    /// Every other consequence of a strip is already expressed as "the buffer is smaller", which
    /// both backends understood before strips existed: `canvasSize` is the band, `background.rect` is
    /// the paper translated into it and clamped by the fill, `sources` are the leaves drawn through a
    /// translated CTM, and masks resolve from those. The one thing a smaller buffer cannot say is
    /// **where it is**, and two effect kernels need to know: `noiseValue` hashes the pixel's
    /// coordinate and `screenValue` indexes a dither screen by `gid.y & 3`. Both read
    /// `EffectParams.originX/originY`, which is this — see `effectOrigin`.
    ///
    /// It is also in `MaskResolver.CacheKey`, for `PixelOps.RasterizeKey`'s reason: a key that
    /// carries only the buffer's size lets two equal-height strips collide on one entry.
    let window: StripWindow?

    /// **Where this request's buffer sits in the frame, as the effect kernels want it** — zero for
    /// every whole-frame composite, which is all of them but a strip.
    ///
    /// Stamped into every pass rather than bound separately so that a pass stays a kind and a
    /// parameter block (`EffectPass`), and so that the two backends read one field instead of each
    /// inventing a binding. Rounded and clamped at zero because it indexes an unsigned coordinate:
    /// `StripedCompositor.plan` only ever produces whole, non-negative origins, and a value that
    /// somehow is not should shift a grain rather than wrap a `UInt32`.
    var effectOrigin: (x: UInt32, y: UInt32) {
        guard let window else { return (0, 0) }
        return (UInt32(max(0, window.origin.x.rounded())), UInt32(max(0, window.origin.y.rounded())))
    }

    /// **How big the whole frame is, as the effect kernels want it** — the window's `frameSize` for a
    /// strip, and this request's own `canvasSize` for everything else, which is the buffer the
    /// kernels are already dispatched over. `EffectParams.frameWidth/frameHeight`'s source, and the
    /// other half of `effectOrigin`: a Computer Screen's curvature and vignette are about the frame's
    /// centre, which a strip cannot locate from its offset alone. Rounded the way `wholePixels` and
    /// `effectOrigin` round.
    var effectFrameSize: (width: UInt32, height: UInt32) {
        let size = window?.frameSize ?? canvasSize
        return (UInt32(max(0, size.width.rounded())), UInt32(max(0, size.height.rounded())))
    }

    /// One chunk's link to the chunks before it.
    ///
    /// The accumulator crosses a chunk boundary as a **synthetic leaf** appended past the end of the
    /// real `sources` array — §3.4's own wording, and the reason neither backend needs a new
    /// compositing mode. This names the two indices a continuation walk has to know about.
    ///
    /// **What it changes, and why each is unavoidable.**
    ///
    /// 1. **The background is not filled again.** `background` still carries the frame's paper —
    ///    it has to, because rule 3 below lays it back down — but the accumulator leaf already holds
    ///    it, and filling a translucent paper twice is a different picture. So the fill at the top of
    ///    the walk is skipped, and `paperInBackdrop` stays `background != nil` exactly as before,
    ///    which is what keeps `.ink` effects live across a cut.
    /// 2. **An `.ink` effect's re-walk starts from the paper-free twin.** `Effect.Input.ink` re-walks
    ///    `tree.split(atLeaf:).below` to build an input whose alpha still means coverage
    ///    (EFFECT_BACKDROP.md §3). In a chunk that cut lands on the accumulator leaf, which has the
    ///    paper in it — so the driver carries a **second accumulator without paper** alongside the
    ///    first (§3.4 rule 3 / EFFECT_BACKDROP §3 option C) and both backends substitute one leaf for
    ///    the other in the cut before compositing it.
    struct ChunkContinuation: Equatable {

        /// Index in `sources` of the leaf holding everything already composited — the paper too,
        /// where the frame has paper.
        let accumulatorIndex: Int

        /// Index of that leaf's paper-free twin, or nil where no node in this chunk can ask for one.
        ///
        /// **The invariant, which the driver owns and a mutation test pins:** this is non-nil for
        /// every chunk that holds a root-level `.ink`-input effect leaf while the frame has paper.
        /// Past the last such chunk it is nil, because carrying a second accumulator nothing reads is
        /// a whole extra composite per chunk. A nil here is read as "no substitution", which is the
        /// pre-chunking behaviour and correct exactly while that invariant holds.
        let inkOnlyIndex: Int?
    }

    init(tree: [RenderNode], sources: [LayerRenderSource?], contentVersions: [LayerContentVersion?],
         maskStacks: [MaskSource: [RenderNode]], frame: Int, canvasSize: CGSize,
         background: RenderBackground?, quality: RenderQuality,
         continuation: ChunkContinuation? = nil, window: StripWindow? = nil,
         sourceResolutionFailed: Bool = false) {
        self.tree = tree
        self.sources = sources
        self.sourceResolutionFailed = sourceResolutionFailed
        self.contentVersions = contentVersions
        self.maskStacks = maskStacks
        self.frame = frame
        self.canvasSize = canvasSize
        self.background = background
        self.quality = quality
        self.continuation = continuation
        self.window = window
    }

    /// The canvas size a composite should use to fill a `bound`-sized box, aspect preserved and
    /// **never larger than the canvas itself**.
    ///
    /// This is the rule behind `RenderSizing.fitting`, and it takes a bounding box
    /// rather than an exact size on purpose: the caller that wants a small composite knows the box it
    /// is filling (a 320×320 gallery tile) and has no business also computing which of the two
    /// dimensions binds. Getting that arithmetic wrong is silent — a request whose `canvasSize` has
    /// the wrong aspect composites a stretched picture that still looks like a picture — so it is
    /// written once, here, and it is deliberately the same `min` of the two ratios that
    /// `ThumbnailRenderer.render` uses to size the tile. The thumbnail's composite and its downscale
    /// therefore agree by construction rather than by two authors happening to match.
    ///
    /// **Clamped at 1× because a hint may only ask for less.** Compositing above native invents no
    /// detail and costs more than the native render it replaces, so a caller passing a box larger
    /// than the canvas gets the canvas.
    ///
    /// Rounding to whole pixels happens here for `RenderResolution.renderSize`'s reason, which
    /// applies identically: the backends round in different places, so an odd canvas scaled anywhere
    /// but upstream of both yields a source a pixel wider than the composite reading it.
    static func renderSize(fitting canvasSize: CGSize, within bound: CGSize) -> CGSize {
        guard canvasSize.width > 0, canvasSize.height > 0,
              bound.width > 0, bound.height > 0 else { return canvasSize }
        let scale = min(bound.width / canvasSize.width, bound.height / canvasSize.height, 1)
        guard scale < 1 else { return canvasSize }
        return CGSize(width: max(1, (canvasSize.width * scale).rounded()),
                      height: max(1, (canvasSize.height * scale).rounded()))
    }

    /// The buffer a request of this size actually gets, in whole pixels — **the one rounding both
    /// backends are held to**, applied where a `renderSize` is finalised rather than left to either
    /// of them.
    ///
    /// **The two do not round the same way, and that is measured rather than assumed.**
    /// `CompositorMetalEngine.attempt` allocates `Int(width.rounded())`; `CoreGraphicsCompositor`
    /// hands the size to a `UIGraphicsImageRenderer`, and UIKit **ceils** it. MEASURED 2026-08-27 on
    /// the iOS 26.5 simulator (`CompositorParityLogicTests.testBothBackendsAllocateTheSameBufferForA`
    /// `FractionalCanvas`): a canvas of 80.2 is 80 px on the GPU and **81 px** on the CPU. At that
    /// point the two composites are images of different dimensions and no per-pixel comparison
    /// between them means anything — `CanvasFixture.rgbaBytes` reads back different byte counts and
    /// the parity suite's `maxChannelDelta` degenerates to `.max`. It is not a paper problem and no
    /// amount of rounding `RenderBackground.rect` reaches it.
    ///
    /// **Every path that finalises a size has to pass through here, which is why this is not folded
    /// into `RenderResolution.renderSize`.** That one is bypassed twice: `RenderSizing.native` sets
    /// `renderSize = canvasSize` outright (the eyedropper, every parity test), and
    /// `renderSize(fitting:within:)` returns `canvasSize` verbatim whenever the box is larger than the
    /// canvas. Deleting the `.full` guard alone would have fixed neither.
    ///
    /// `max(1, …)` for `RenderResolution.renderSize`'s reason: a degenerate canvas stays degenerate
    /// in the direction the rest of the pipeline already guards for, rather than becoming a
    /// zero-sized allocation.
    static func wholePixels(_ size: CGSize) -> CGSize {
        CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
    }
}

extension Array where Element == RenderNode {

    /// The cut an `.ink` effect is about to composite, with a chunk's accumulator leaf swapped for
    /// its paper-free twin — **RENDER.md §3.4 rule 3, written once for both backends.**
    ///
    /// The identity for an ordinary whole-frame request (no continuation) and for a continuation with
    /// no ink twin, which is what makes it safe to call at the fork unconditionally rather than
    /// behind a branch each backend would have to spell for itself.
    func substitutingChunkAccumulator(of request: RenderRequest) -> [RenderNode] {
        guard let carry = request.continuation, let ink = carry.inkOnlyIndex else { return self }
        return substituting(leaf: carry.accumulatorIndex, with: ink)
    }
}

/// The three requests §5.2's sandwich is assembled from, over one set of resolved leaves —
/// `SandwichRecipe.resolve()`'s answer.
///
/// **`full` is not a spare.** The settled scope for phase 5b is that at rest the canvas shows one
/// image — `composite(full)`, exact for every mode and every nesting, with every layer host hidden —
/// and that the two halves appear only for the duration of a dab. So `full` is the picture the artist
/// looks at almost all of the time, and `below`/`above` are the ones that have to be *fast*, not the
/// ones that have to be right.
struct SandwichRequests {

    /// The whole tree, exactly as `makeRenderRequest` would have built it.
    ///
    /// **Nothing in the app composites this any more** — RENDER.md §3.6 stage 4d moved the rest
    /// picture onto `FrameBaker`, which is now its only producer (§2.15 allows exactly one). It is
    /// still here because it is not a *second* producer, it is the **definition** of the other two:
    /// `below` and `above` are correct precisely when they recompose to it, and that invariant is
    /// what `SandwichLogicTests` measures the mid-stroke approximation's deltas against. Composite it
    /// in a test; do not composite it on the canvas.
    let full: RenderRequest

    /// Everything strictly below the active layer in evaluation order.
    let below: RenderRequest

    /// Everything strictly above it. Drawn source-over onto the live stroke, which is why a blend
    /// mode up here degrades to normal mid-stroke: a texture composited onto transparency has no
    /// backdrop left to blend against. Accepted for this phase, and it snaps correct on lift because
    /// lift is when the canvas goes back to `full`.
    let above: RenderRequest
}

// MARK: - Building one

/// **How a request picks the buffer it composites into.** Four answers, named, because two of them
/// are not expressible as a bounding box and the difference between them is a cache key.
enum RenderSizing {

    /// The canvas itself, in whole pixels — no `RenderResolution`, no `CompositorBudget` cap.
    ///
    /// The eyedropper is what this is for: a sampled colour is the artist's answer to "what colour is
    /// *that* pixel", and a reduced composite would blend the neighbours into it. Every parity test
    /// composites here too, because it is the one sizing with no `RenderResolution` in it and those
    /// tests compare down the byte.
    case native

    /// Exactly what `makeSandwichRecipe` composites the live canvas at.
    ///
    /// **The live mask resolve must ask for this and not `.native`.** `MaskResolver.CacheKey` carries
    /// width and height and so does `PixelOps.RasterizeKey`, so a mask resolved at a different size is
    /// a second `ResolvedMask` built over a second whole set of canvas-sized flattens — two disjoint
    /// working sets evicting each other inside one budget, on the one document (a masked one) that can
    /// least afford it.
    case liveComposite

    /// **What a drag preview is drawn at: `liveComposite`, at half detail on a big scene** — the
    /// owner's one exception to RENDER.md §2.12, ruled 2026-10-12 (`DragPreviewDetail`). At half
    /// detail every length the tree's effects measure in the buffer's own pixels is halved with it
    /// (`[RenderNode].drawingPixelLengths(at:)`), so the preview is the picture the lift will land,
    /// softer, rather than one whose blur is twice as wide. Only the held frame asks for it; the bake
    /// and everything else the canvas shows stay at `liveComposite`.
    case dragPreview

    /// Fitted inside a bounding box.
    ///
    /// **Why this exists.** The project thumbnail composited the entire canvas to make a 320×320
    /// gallery tile: 2,097,152 pixels rendered to fill 51,200 at the owner's 2048×1024, and 16.8M at
    /// 4096². That is main-actor work inside every save, and until the scene-phase gate landed it was
    /// three of them per app switch. `makeSandwichRecipe` has had the machinery to render smaller
    /// since the live preview grew a resolution setting; this is that pattern at a second call site.
    ///
    /// A box rather than a size: `RenderRequest.renderSize(fitting:within:)` fits the canvas's aspect
    /// inside it and refuses to go above native. A caller asking for something large is bounded by
    /// the same thing every other consumer now is — `StripedCompositor` cuts the frame into strips
    /// rather than the picture into fewer pixels (RENDER.md §2.12, §3.8).
    case fitting(CGSize)
}

/// **How much detail a drag preview is drawn at** — the owner's ruling of 2026-10-12 on PERFORMANCE.md
/// §30, and the one exception to RENDER.md §2.12 ("the knob is the truth"): *lower detail only on big
/// scenes.* A preview that redraws the whole frame under the finger (the held frame, `RenderSizing
/// .dragPreview`) is drawn at **half detail a side** — the Render Resolution knob's 50% — while the
/// finger is down when the picture the knob asks for is larger than `halfDetailAbovePixels`, and at
/// full detail at or below it. The lift is always full detail: what lands is the bake, at the knob.
///
/// **Measured on what the knob asks for, not on the canvas**, because the cost is the pixels
/// composited: a 4096² scene with the knob at 50% already composites 2048², at the threshold, and is
/// drawn at that, not at a quarter of it.
enum DragPreviewDetail {

    /// **Twice the owner's usual 2048×1024**, about 4 million pixels: above it a drag preview is drawn
    /// at half detail. At 2048×1024 the whole frame redraws on every tick at full detail; at 4096² it
    /// managed about one a second (PERFORMANCE.md §30).
    static let halfDetailAbovePixels: CGFloat = 2 * 2048 * 1024

    /// The fraction of `liveSize` a side the preview is drawn at: one half above the threshold, one at
    /// or below it.
    static func detail(forLiveSize liveSize: CGSize) -> CGFloat {
        liveSize.width * liveSize.height > halfDetailAbovePixels ? 0.5 : 1
    }

    /// The preview's buffer, in whole pixels: `liveSize` itself at full detail.
    static func size(ofLiveSize liveSize: CGSize) -> CGSize {
        let detail = detail(forLiveSize: liveSize)
        guard detail < 1 else { return liveSize }
        return RenderRequest.wholePixels(CGSize(width: liveSize.width * detail, height: liveSize.height * detail))
    }
}

extension CanvasManager {

    /// **The size the live canvas composites at**: the artist's `RenderResolution`, in whole pixels.
    ///
    /// **The knob, and nothing else — RENDER.md §2.12.** *"If the user slides the slider to full,
    /// then the canvas should be set to full."* Nothing here may answer smaller than the artist
    /// asked for; a frame whose textures do not fit the device's budget is composited in horizontal
    /// strips at full size (`StripedCompositor`, §3.8), never at a reduced one.
    ///
    /// One function rather than two copies, because two callers have to agree on it *exactly* and one
    /// pixel of drift is a cache miss rather than a soft picture — see `RenderSizing.liveComposite`.
    ///
    /// `wholePixels` because the backends round in different places — see `RenderRequest.wholePixels`
    /// for the 80.2-is-80-or-81 measurement it closes.
    @MainActor
    func liveCompositeSize(of tree: [RenderNode], canvasSize: CGSize) -> CGSize {
        RenderRequest.wholePixels(renderResolution.renderSize(for: canvasSize))
    }

    /// The metadata `CanvasView.Coordinator.resolveLiveMask` asks for before resolving coverage.
    ///
    /// Here rather than in the coordinator for `isSandwichEngaged`'s reason: a `UIViewRepresentable`
    /// coordinator is not reachable headlessly, and the one decision made here — **which size** — is
    /// precisely the one that has to be pinned, because getting it wrong is silent. It costs no
    /// picture and no correctness; it costs a second `ResolvedMask` and a second set of canvas-sized
    /// flattens inside a shared budget. See `RenderSizing.liveComposite`.
    ///
    /// **This one stays synchronous, and RENDER.md §3.1's fourth row is therefore still on the main
    /// thread on a masked document.** Both callers need the answer in the same turn they ask for it:
    /// `liveMaskStrokeBegan` installs the coverage as a `CALayer.mask` at the first touch of a stroke
    /// — a dab published before it lands is ink outside the mask — and `updateOnionSkin` compares the
    /// resolved `CGImage` inside its own cache key, so a deferred answer would mean a key that says
    /// "no mask" for one pass and rebuilds the ghost on the next. Neither is mechanical to defer and
    /// deferring either changes behaviour rather than only timing.
    ///
    /// Minting captures O(layers) of identities. `MaskResolver` checks its existing metadata cache
    /// before resolving any pixels, then flattens only the mask's transitive source dependencies on
    /// a miss. A cold dependency can still cost canvas-sized synchronous work at first touch.
    @MainActor
    func liveMaskRecipe(atFrame frame: Int, preparing cels: [UUID: Cel] = [:]) -> FrameRecipe? {
        makeFrameRecipe(atFrame: frame, includeBackground: false, sizing: .liveComposite, preparing: cels)
    }

    /// Captures the current stack at `frame` as a `FrameRecipe` — everything the model has to be
    /// asked for, and no pixel.
    ///
    /// `@MainActor` for the same reason `ProjectStore.SaveSnapshot.init` is (ProjectStore.swift:185):
    /// this is the half that reads published state, and it is deliberately the *only* half that may.
    /// Everything downstream of the value it returns is pure — which as of RENDER.md stage 2 means
    /// "runs on whatever queue the caller likes" rather than merely "reads no `@Published`".
    ///
    /// `sizing` picks the buffer — see `RenderSizing`, which carries the argument for each of the
    /// three. `.native` is the default and what every parity test and the eyedropper take.
    ///
    /// `held` is what the finger holds (`liveEdit`), resolved in place of the document — the canvas's
    /// held frame, a grade, a channel or a flat colour under the finger (TODO (179)). **Only that live
    /// picture passes it**:
    /// the baker never does, so a bake is always the document's.
    ///
    /// `resolvedWalk` lets an edit use the exact displayed context it already accepted. A
    /// selected-source projection can require its hidden leaf without changing visibility in the
    /// document or forcing an escaped grade on. Masks still resolve from the complete walk.
    @MainActor
    func makeFrameRecipe(atFrame frame: Int,
                         quality: RenderQuality = .full,
                         includeBackground: Bool,
                         sizing: RenderSizing = .native,
                         holding held: HeldEdit? = nil,
                         liveDisplay: [UUID: PixelOps.CelDisplay] = [:],
                         preparing cels: [UUID: Cel] = [:],
                         resolving resolvedWalk: RenderWalk? = nil,
                         including requiredLayerIndices: Set<Int> = []) -> FrameRecipe? {
        guard let canvasSize, canvasSize.width > 0, canvasSize.height > 0 else { return nil }

        let walk = resolvedWalk ?? renderTreeAndPoses(atFrame: frame, holding: held)
        let (poses, frames) = (walk.poses, walk.frames)
        var tree = walk.tree
        let renderSize: CGSize
        switch sizing {
        case .native:
            renderSize = RenderRequest.wholePixels(canvasSize)
        case .liveComposite:
            renderSize = liveCompositeSize(of: tree, canvasSize: canvasSize)
        case .dragPreview:
            let live = liveCompositeSize(of: tree, canvasSize: canvasSize)
            let detail = DragPreviewDetail.detail(forLiveSize: live)
            renderSize = DragPreviewDetail.size(ofLiveSize: live)
            if detail < 1 { tree = tree.drawingPixelLengths(at: Double(detail)) }
        case .fitting(let bound):
            // The box, and no cap. `renderSize(fitting:within:)` never goes above native and the
            // only caller asks for a 320x320 gallery tile, so the cap this used to take was inert at
            // every size it has ever been called with — and §2.12 rules it out at the sizes it was
            // not. A box larger than the budget is `StripedCompositor`'s problem now, exactly as a
            // native composite is.
            renderSize = RenderRequest.wholePixels(RenderRequest.renderSize(fitting: canvasSize, within: bound))
        }

        let maskStacks = maskSourceStacks(of: tree)
        return FrameRecipe(
            tree: tree,
            leaves: leafSnapshots(atFrame: frame, quality: quality, poses: poses, frames: frames,
                                  alsoIncluding: maskedLayerIndices(in: maskStacks).union(requiredLayerIndices), holding: held,
                                  liveDisplay: liveDisplay, celOverrides: cels),
            maskStacks: maskStacks,
            frame: frame,
            canvasSize: renderSize,
            background: includeBackground ? canvasBackground(renderedInto: renderSize) : nil,
            quality: quality
        )
    }

    /// The same stack, resolved to pixels here and now.
    ///
    /// **Its callers are legitimately synchronous and are not the path stage 2 supersedes**: the
    /// eyedropper answers "what colour is *that* pixel" for a tap that has already happened, the
    /// project thumbnail is inside a save, and the parity suites compare byte arrays. None of them is
    /// on the stroke path, and none of them has anywhere to put a suspension. What did move is the
    /// live canvas, which no longer comes through here at all — see `makeSandwichRecipe`.
    @MainActor
    func makeRenderRequest(atFrame frame: Int,
                           quality: RenderQuality = .full,
                           includeBackground: Bool,
                           sizing: RenderSizing = .native) -> RenderRequest? {
        makeFrameRecipe(atFrame: frame, quality: quality,
                        includeBackground: includeBackground, sizing: sizing)?.resolve()
    }

    /// The paper as a request carries it, or nil when the artist has turned it off.
    ///
    /// One builder for every caller, which is the point: `makeRenderRequest` and
    /// `makeSandwichRecipe` both need it, and the padding arithmetic is exactly the kind of thing
    /// that is written twice and then drifts. `renderedInto` is the request's own buffer size, which
    /// may be smaller than the canvas (`RenderResolution`, the thumbnail's bounding box), so the
    /// inset is scaled with it rather than applied in canvas pixels. A strip's own window is applied
    /// after this, by `FrameRecipe.windowed(to:)`, which translates the rect it returns.
    ///
    /// **The whole rect is whole pixels, not merely the inset**, so the two backends receive integers
    /// rather than an arithmetic problem. `CompositorParityLogicTests` is this subsystem's gate and a
    /// fill whose edge each backend rounded for itself is precisely the shape of failure it exists to
    /// catch — which is what it caught: rounding the inset and not the extent left a 0.8-px column
    /// that Metal truncated away and CoreGraphics antialiased, MEASURED at delta 204. See
    /// `RenderBackground.rect`.
    ///
    /// Derived from `RenderRequest.wholePixels(renderSize)` rather than from `renderSize` itself.
    /// Both callers already pass a whole-pixel size, so this is the identity for them; it is spelled
    /// out anyway because the rect's correctness is a property of *the buffer the backends allocate*
    /// and not of what the caller happened to hand over, and a future caller getting that wrong
    /// should be harmless rather than a parity bug.
    @MainActor
    func canvasBackground(renderedInto renderSize: CGSize) -> RenderBackground? {
        guard isCanvasBackgroundVisible, let rect = artworkPixelRect(renderedInto: renderSize) else { return nil }
        return RenderBackground(color: PixelOps.uiColor(from: canvasBackgroundColor), rect: rect)
    }

    /// **Which pixels of a `renderSize`-sized render of the whole canvas are the artwork** — the
    /// paper's rect, and the rect an export without its padding is cut to (TODO (127)). One
    /// derivation for both, because an export that cut at a pixel the paper did not stop at would
    /// carry a sliver of margin, or lose a column of artwork, with nothing to say so.
    ///
    /// Nil before a canvas exists. Whole pixels, derived from `RenderRequest.wholePixels(renderSize)`
    /// — see `canvasBackground`, which was this function's body before the export needed it too.
    @MainActor
    func artworkPixelRect(renderedInto renderSize: CGSize) -> CGRect? {
        guard let canvasSize, canvasSize.width > 0, canvasSize.height > 0,
              renderSize.width > 0, renderSize.height > 0 else { return nil }
        let buffer = RenderRequest.wholePixels(renderSize)
        // `min(…, half)` for the degenerate document a hand-written or pre-2026-08-27 manifest can
        // carry: `ProjectStore` decodes `canvasSize` and `canvasPadding` as two independent Doubles
        // with no cross-check, so an inset wider than half the buffer is expressible even though
        // `setCanvasPadding` cannot reach it (the canvas grows with the padding). Clamping is what
        // keeps the rect from acquiring a negative width, or an origin past the end of the texture —
        // `compositeFill` writes `gid + origin` with no bounds test, and an out-of-range
        // `texture2d::write` is undefined in Metal rather than merely wrong.
        let insetX = min((canvasPadding * buffer.width / canvasSize.width).rounded(),
                         (buffer.width / 2).rounded(.down))
        let insetY = min((canvasPadding * buffer.height / canvasSize.height).rounded(),
                         (buffer.height / 2).rounded(.down))
        // One inset per axis, rounded to nearest and applied to both sides — so the rect stays
        // *exactly* symmetric and the "symmetric on all four sides, which is what keeps it out of the
        // flip" claim below survives verbatim. Asymmetric rounding would also have been safe (both
        // backends index rows y-down from the top, which `testTheGPUMatchesTheCPUReferenceExactly`
        // already proves on vertically asymmetric content) but it buys nothing: the residual against
        // the true artwork rect is ≤0.5 px per edge either way.
        return CGRect(x: insetX, y: insetY,
                      width: max(0, buffer.width - 2 * insetX),
                      height: max(0, buffer.height - 2 * insetY))
    }

    /// **What an export delivers of a `renderSize`-sized render of the whole canvas** (TODO (127)): the
    /// whole buffer when the artist asked for the padding, otherwise the artwork rect. The one answer
    /// to "how big will this export be", read by the export driver to cut each frame and by the sheet
    /// to say the pixel size before anything runs.
    @MainActor
    func exportRect(renderedInto renderSize: CGSize, includingPadding: Bool) -> CGRect {
        if !includingPadding, let artwork = artworkPixelRect(renderedInto: renderSize) { return artwork }
        return CGRect(origin: .zero, size: RenderRequest.wholePixels(renderSize))
    }

    /// The recipe §5.2's sandwich is assembled from, cut at the active layer — the stroke's cut, and
    /// an edit's live pair — or nil when there is no canvas to composite into or `activeLayerIndex`
    /// is not a leaf of the tree. `makeSandwichRecipe(atFrame:runs:)` with one run of one leaf.
    ///
    /// **There is no synchronous spelling of this and that is deliberate.** `CanvasView` mints here
    /// and resolves inside `sandwichQueue.async`; a wrapper that did both on the main actor would be
    /// test-only API for a path the app no longer takes, which RENDER.md §2.15 calls a peculiarity.
    /// A test that wants the pixels says `makeSandwichRecipe(…)?.resolve()`, which is what the app
    /// does with a queue hop in the middle.
    ///
    /// **All three requests share one `leaves` array, and that sharing is the reason this is one
    /// call rather than three.** A leaf is indexed by `layers` index rather than by position in a
    /// tree, so the same array answers all three walks unchanged, and `PixelOps.rasterize` is
    /// memoized on cel version — so the flatten, which §11 measured at 276 ms against an 84 ms
    /// composite and is therefore the expensive half, is paid once for the three instead of three
    /// times.
    ///
    /// **The paper goes into `full` and `below`, and `above` keeps `background: nil`.**
    /// EFFECT_BACKDROP.md §6 step 3, which is the fix for BUGS.md's *"Every effect and blend mode is
    /// masked to the layer's own ink"*: all three used to be nil, because the live canvas painted its
    /// own `paperView` behind the whole stack, and a compositor pass cannot read a view behind
    /// itself. So every adjustment layer graded an accumulator that was transparent wherever the
    /// artist had not painted, every kernel correctly short-circuited on alpha 0, and the effect read
    /// as masked to the ink. The kernels were right and the input was wrong.
    ///
    /// **`above` stays nil, and that clause of the old doc comment is still exactly true**: `above`
    /// is drawn over the live stroke and over everything beneath it, so a background in it would be
    /// an opaque sheet hiding the whole picture. It is the one half of the sandwich that composites
    /// onto transparency by design.
    ///
    /// **`paperView` stops painting while the composite carries the paper**, or a translucent canvas
    /// colour would be applied twice — an opaque one hides that mistake and a translucent one does
    /// not. `CanvasView.updatePaper` owns that half, gated on the composite actually being on screen
    /// rather than on the sandwich merely being engaged (there is a window between the two: see the
    /// "do not blank the hosts until the first composite has landed" trap in `updateSandwich`).
    @MainActor
    func makeSandwichRecipe(atFrame frame: Int,
                            activeLayerIndex: Int,
                            quality: RenderQuality = .full) -> SandwichRecipe? {
        makeSandwichRecipe(atFrame: frame, runs: [[activeLayerIndex]], quality: quality)
    }

    /// The recipe cut around `runs` (`[RenderNode].cut(around:)`) — a transform edit's moving leaves
    /// (TODO (125)), or the stroke's one active leaf. Nil when there is no canvas, or the runs are
    /// not contiguous spans of this frame's leaf order.
    @MainActor
    func makeSandwichRecipe(atFrame frame: Int,
                            runs: [[Int]],
                            quality: RenderQuality = .full) -> SandwichRecipe? {
        makeSandwichRecipe(atFrame: frame, quality: quality) { $0.cut(around: runs) }
    }

    /// **The recipe for hosts drawn over the rest of the frame** (`LivePairCut.overHost`, TODO (160)):
    /// one band, the whole tree with `run`'s leaves hidden (`[RenderNode].hidingLeaves`), carrying the
    /// paper as the lowest band always does. Nil when there is no canvas or a leaf of `run` is not in
    /// this frame's tree — never a picture with a host's ink in it as well as over it. An empty `run`
    /// is the whole frame: only effect hosts draw over it (`liveMaskHosts`), and their leaves stay in.
    @MainActor
    func makeSandwichRecipe(atFrame frame: Int,
                            over run: [Int],
                            quality: RenderQuality = .full) -> SandwichRecipe? {
        makeSandwichRecipe(atFrame: frame, quality: quality) { tree in
            guard Set(tree.leafLayerIndices).isSuperset(of: run) else { return nil }
            return [tree.hidingLeaves(Set(run))]
        }
    }

    /// The recipe whose bands `cutting` makes of this frame's tree — the one body behind both cuts.
    @MainActor
    private func makeSandwichRecipe(atFrame frame: Int, quality: RenderQuality,
                                    cutting: ([RenderNode]) -> [[RenderNode]]?) -> SandwichRecipe? {
        guard let canvasSize, canvasSize.width > 0, canvasSize.height > 0 else { return nil }
        let (tree, poses, frames) = renderTreeAndPoses(atFrame: frame)
        guard let bands = cutting(tree) else { return nil }

        // **`renderResolution` is applied here and nowhere else**, which is what makes it a live-canvas
        // setting rather than a document one — see the type. One size for the whole request: the
        // sources are rasterized into it, the masks resolve at it, and both backends size their
        // buffers from it, so nothing downstream has to know a scale was applied at all. The view
        // stretches the result back over the canvas (`makeSandwichView`'s `.scaleToFill`).
        //
        // **One size for all three halves, and it is forced rather than chosen.** The tempting design
        // is to render `full` natively and only reduce `below`/`above` — the artist would then see a
        // sharp picture at rest and a soft one only while a stroke is down, which is strictly the
        // nicer behaviour. It is not available here: the three requests share one `leaves` array, and
        // that sharing is the reason this is one call instead of three (see this function's note — the
        // flatten is the expensive half at 276 ms against an 84 ms composite). Two sizes means two
        // flattens, which costs more than the reduced composites save. So a reduced setting is soft
        // at rest as well as mid-stroke, and making it otherwise is a change to how the leaves are
        // frozen rather than a change to this line.
        //
        // **And it is capped by nothing — RENDER.md §2.12.** The knob is the truth, so a document
        // whose textures do not fit the device gets cut in space rather than in resolution:
        // `StripedCompositor` composites it in horizontal bands at the size that was asked for.
        //
        // **The arithmetic itself lives in `liveCompositeSize`**, because the live mask resolve has to
        // land on the same number down to the pixel — see `RenderSizing.liveComposite`.
        let renderSize = liveCompositeSize(of: tree, canvasSize: canvasSize)

        // From the *whole* tree, not from either half — see `RenderRequest.maskStacks`.
        let maskStacks = maskSourceStacks(of: tree)
        return SandwichRecipe(
            tree: tree, bands: bands,
            leaves: leafSnapshots(atFrame: frame, quality: quality, poses: poses, frames: frames,
                                  alsoIncluding: maskedLayerIndices(in: maskStacks)),
            maskStacks: maskStacks, frame: frame, canvasSize: renderSize,
            paper: canvasBackground(renderedInto: renderSize), quality: quality)
    }

    /// **Whether the live canvas shows `makeSandwichRecipe`' composite or Core Animation's flat row
    /// of layer hosts** — §5.2's engagement predicate, and the containment for the whole compositor
    /// phase.
    ///
    /// It lives here rather than in `CanvasView.Coordinator` for `SandwichRequests`' reason: a
    /// `UIViewRepresentable` coordinator is not reachable headlessly, and every input to this answer
    /// is document state. The coordinator calls it and owns nothing but the call.
    ///
    /// **`needsCompositorOnCanvas` is the first clause and is nothing but the containment**: false
    /// for every document that could exist before phase 5a, and false is what keeps the live canvas
    /// on today's exact code path — one host per layer, `effectiveOpacity(ofLayer:)` folded in, no
    /// compositor and no cached images. A document with no blend modes, effects, masks or nodes
    /// anywhere cannot regress no matter what the rest of this does.
    ///
    /// **A floating piece is carried, not refused** (TODO (160)). Three pieces are drawn in no cel:
    /// a raster Move's lifted pixels (`FloatingPieceOverlayView`, over `piece.remainderPreview` in the
    /// source host while the cel still holds the un-lifted content), a lasso's or a folder's lifted
    /// ink (`StrokeCanvasView.floatView`, a bitmap under a Core Animation transform over a host whose
    /// canvas suppresses `insideIDs`), and a Duplicate's copy (the overlay alone). None of them is in
    /// any composite, so the canvas draws the hosts that carry them itself: `liveHostRun` cuts the
    /// live pair around them, every layer below and above stays in the two halves, and
    /// `SandwichPresentation.Live.held` keeps the canvas on that pair for as long as the piece is up
    /// — the bake of the lifted state has a hole where the piece is. This used to be a clause that
    /// took the compositor away for the whole move, which dropped every blend mode, effect and mask
    /// on the canvas and made every host repaint itself at the lift: the owner's guide layers
    /// *"disappear if I try to lasso move"*.
    ///
    /// ## The fourth clause is a live transform edit, added 2026-10-02
    ///
    /// `LiveTransformEdit.movesBands`: while a pose is being dragged, the canvas draws it as bands
    /// re-posed by Core Animation, which only the compositor's path can do. A transformation layer
    /// still at rest — the first drag of a new one — poses nothing yet, so `hasContainerPoseInForce`
    /// alone would leave its first drag on the flat row.
    ///
    /// ## The in-between clause, and why it is gone (2026-08-29)
    ///
    /// A third clause used to sit beside those two: engagement was refused whenever **any** layer's
    /// active cel carried an interpolation recipe, because an in-between's pixels came from
    /// `interpolatedImage(forCel:)` through `setInterpolationImage` while the cel itself was empty, so
    /// a composite dropped the in-between entirely. KEYFRAMES.md §10 recorded the price: *"blend modes,
    /// effects and masks fall back to Core Animation for that frame"*, and an effect parameter
    /// animated near an interpolated cel was authored against a path where effects are off.
    ///
    /// `leafSnapshots` hands every flatten its `DerivedCelContent` now (VECTOR_INTERPOLATION item 18),
    /// so the composite contains in-betweens and the clause has nothing left to protect. **Removing
    /// it was not free, and the part that was not free is not in this function**: `SandwichKey`'s
    /// content versions have to carry the derivation too, or the canvas engages on an in-between and
    /// then freezes on the first one it composited — `t` lives on the `Cel` and moves no version
    /// number anything else in that key can see. `contentVersion(ofLayer:atFrame:)` below is the
    /// answer, and it is the same failure KEYFRAMES §4.5 calls invisible, reached from a third door.
    ///
    /// **A third thing drawn outside every cel, found while removing that clause and deliberately not
    /// given a clause of its own.** The tinted motion-group overlay goes on a layer host through
    /// `setInterpolationImage` (`CanvasView.updateMotionGroupOverlay`), so an engaged sandwich blanks
    /// it — it is in no cel and therefore in no composite, the lasso float's failure in a milder
    /// costume. That was **already true on every keyframe frame** of any document the compositor is
    /// engaged for, so it is a pre-existing gap rather than this change's; what this change does is
    /// widen it to the in-between frames of a multi-layer document in Interpolate mode, where one
    /// layer's recipe used to disengage the canvas on the others' behalf. Left alone on purpose: it
    /// is an authoring tint rather than the artwork, and refusing the compositor whenever the overlay
    /// is on would trade the artist's blend modes for a debugging aid. The place to fix it is
    /// `updateMotionGroupOverlay` drawing into an overlay view of its own, as the guides already do
    /// (`GuideOverlayView`'s own note says why it refused this seam).
    ///
    /// **`isScrubbingInterpolation` replaces it, and it is a gesture clause rather than a frame one.**
    /// A drag of the in-between — the Timing slider, a guide's handle, a spacing dot — moves its
    /// derivation on every tick (held since TODO (179), `HeldInterpolation`), so with the compositor on
    /// every tick would be a new key: one full-quality ARAP evaluation and three canvas-sized composites
    /// per tick, against a drag the artist expects to track their finger. MEASURED at the owner's 2048x1024 canvas
    /// (`PerfBaselineTests.testWhatEngagingTheCompositorOnAnInBetweenCosts`, PERFORMANCE.md §7): ~100 ms
    /// a rebuild in a Debug simulator, so a slider held down runs many ticks behind the finger. **The
    /// exact multiple is not known and the clause does not need it** — §7 records why that figure
    /// shrinks by an unknown factor in Release (its evaluation half is Swift and its composite half is
    /// framework code, and only the first carries the Debug penalty). The clause needs only that a
    /// rebuild is far above a touch interval, which it is by any reading. The drag is also
    /// the one moment the artist is looking at the in-between rather than at the picture around it. So
    /// the compositor comes off for the *drag* and is back the instant it commits — which is what the
    /// two clauses above already do for the two other gestures that draw outside a cel, rather than a
    /// new idea.
    ///
    /// **This is a responsiveness argument and deliberately not a frame-rate one**, which matters
    /// because the frame-rate argument is no longer available: the owner ruled on 2026-08-29
    /// (KEYFRAMES §2.25, TODO (29)) that **the live per-frame cost of a derived frame is not held to
    /// the 24 fps budget** — the background prebake is what must play at 24 fps. That ruling is what
    /// lets this function engage on in-betweens at all, and a reader who takes it to mean "latency on
    /// this path never matters" would delete this clause. It is about a *gesture tracking a finger*,
    /// which no prebake can help with, because the frame being asked for does not exist until the
    /// finger asks for it.
    ///
    /// ## The second clause is `hasContainerPoseInForce`, added 2026-09-06
    ///
    /// `needsCompositorOnCanvas` is a property of the tree and **the tree carries no pose**, by
    /// design — see that property below for the whole argument, and PERFORMANCE.md §14 for the
    /// 71.9 ms a frame it was costing.
    ///
    /// ## The third clause is `isPlaying`, added 2026-09-09
    ///
    /// The two clauses above are both about *correctness* — a picture Core Animation's flat row
    /// cannot draw at all. This one is about *capacity*, and it is the owner's report of 2026-09-08:
    /// a plain two-frame document of ordinary Normal-mode layers, fully baked, played at **~5 fps**
    /// on their iPad 9 and crashed the app after six seconds.
    ///
    /// **The flat row costs one canvas-sized vector render per layer per distinct frame, and that
    /// working set is unbounded in the layer and frame count while the memo that holds it is
    /// bounded by the device.** `VectorRenderCache.budgetBytes` is `CompositorBudget
    /// .textureBudgetBytes` — 183.7 MB on a 3 GB iPad 9 — and one 4096² render is 67.1 MB, so the
    /// memo holds **two**. Three layers over two frames need six. Every frame flip therefore evicts
    /// what the next flip is about to ask for, and it never converges: the renders never stop, the
    /// eviction frees nothing (the host's image view still holds the picture), and the app dies.
    /// The composite path costs **one decode of one file** for the same flip, whatever is on the
    /// canvas — which is the owner's own model of what playback should cost and RENDER.md §2.2's
    /// *"the baker replaces live compositing"*.
    ///
    /// **Asked of playback rather than of the arithmetic**, and that is a decision rather than a
    /// shortcut. A predicate that engaged whenever `layers × canvasBytes > budget` would swap the
    /// canvas between two rendering paths as the artist added a layer or moved the resolution knob,
    /// and it would be wrong in both directions on a document that holds — the flat row is fine at
    /// rest at any size, because a render is made once and then kept by the view that shows it. It
    /// is only ever the **frame flip** that makes the working set larger than the memo, and
    /// `isPlaying` is exactly "the frames are flipping".
    ///
    /// **A miss leaves the previous picture up, which is §2.10 and is why this cannot freeze an
    /// unbaked scene.** `updateSandwich`'s trap 1 returns *before* blanking any host while
    /// `sandwichFull` is nil, so a document with no bake on disk plays on the flat row exactly as it
    /// does today; the composite takes over on the pass the first frame lands. Past that a frame the
    /// baker has not reached yet shows the frame before it, which is the ruling.
    ///
    /// **A frame step is a flip too, until it settles** (`framesAreFlipping`, 2026-11-18). The
    /// owner's Test1 at 5000² made the same arithmetic visible without playback: each step handed
    /// five hosts a cel to rasterize, a second each on the iPad 9, and the canvas waited for them. A
    /// step now shows the bake, and the hosts render again only once the playhead has been still for
    /// `CanvasManager.frameStepSettleSeconds`, and take over from the bake as one set
    /// (`CanvasPresenter`, SCHEDULER.md rule 10). A frame with no bake yet is §2.10's miss: the
    /// picture before it stays up until the new one is whole (owner Q1, 2026-11-25).
    @MainActor
    func sandwichEngagesOnCanvas(tree: [RenderNode]) -> Bool {
        guard tree.needsCompositorOnCanvas || hasContainerPoseInForce || framesAreFlipping
                || liveTransformEdit?.movesBands == true else { return false }
        return !isScrubbingInterpolation
    }

    /// **The leaves whose own hosts draw the engaged canvas's picture** — the live pair's middle
    /// (`LivePairCut.aroundHost`, `.overHost`), everything else being in the composite:
    ///
    /// - the active layer, so a stroke lands on a host that is already drawing — **unless it is an
    ///   effect layer** (`Layer.isAnEffectLayer`): a Guide's lines exist only in the composite, so a
    ///   middle cut around its leaf leaves them out — the grid blinking for as long as one of its
    ///   sliders is held — and no host can draw them; a graded vector layer's ink is only its grade's
    ///   mask, and a host drawing it would lay the ink over the picture plain (TODO (17)). Its edits
    ///   are shown by the bake, from the previous picture; a graded vector layer's stroke preview is
    ///   drawn over the whole frame by its host (`liveMaskHosts`), never cut around its leaf;
    /// - every other layer `liveHostsBesidesTheActive` names — streams, floating pieces and an
    ///   adjustable fill, which are in no composite.
    ///
    /// Every leaf between the lowest and the highest of them draws too: the pair has one middle, and a
    /// run that is one span of the leaf order is what `[RenderNode].cut(around:)` can cut. Those
    /// between layers are drawn plain, as the active layer is (`SandwichPresentation.live`); with no
    /// stream and nothing floating this is the active layer alone, or nothing when that is an effect
    /// layer. Empty when none of them is a leaf.
    @MainActor
    func liveHostRun(tree: [RenderNode]) -> [Int] {
        var hosts = Set(liveHostsBesidesTheActive().filter { !layers[$0].isAnEffectLayer })
        if layers.indices.contains(currentLayerIndex), !layers[currentLayerIndex].isAnEffectLayer {
            hosts.insert(currentLayerIndex)
        }
        let order = tree.leafLayerIndices
        let positions = order.indices.filter { hosts.contains(order[$0]) }
        guard let first = positions.first, let last = positions.last else { return [] }
        return Array(order[first ... last])
    }

    /// **The effect layers whose hosts draw ink that is not in the picture yet** — TODO (17), the owner's
    /// Dec 3 ruling: *"when you draw the stroke it appears in its original color, then when it bakes it
    /// bakes to the hsv"*. A graded vector layer that is active, or that a live fill or floating piece
    /// is on, draws through its host only what the live-stroke and pre-bake previews hold (the stroke
    /// in flight, a lifted stroke or a committed fill whose bake has not landed —
    /// `StrokeCanvasView.inkIsOnlyAMask`), never its committed ink. Its leaf stays in the composite,
    /// grading with the committed mask, and the host draws over that one picture
    /// (`LivePairCut.overHost` with nothing of these hidden). Leaves of this frame's tree only.
    @MainActor
    func liveMaskHosts(tree: [RenderNode]) -> [Int] {
        var hosts = Set(liveHostsBesidesTheActive())
        if layers.indices.contains(currentLayerIndex) { hosts.insert(currentLayerIndex) }
        return tree.leafLayerIndices.filter { hosts.contains($0) && layers[$0].isAnEffectLayer
            && layers[$0].kind.holdsPixels }
    }

    /// **The layers whose hosts draw themselves whichever layer is active**, ascending: every stream
    /// on the frame (`streamLayerIndices`) — reference, in no picture the document keeps — and every
    /// host drawing what no cel holds yet (`heldHostLayerIndices`, TODO (160), (157)).
    /// What `liveHostRun` cuts around beside the active layer, and what `SandwichKey.drawnByHosts`
    /// carries, so a pair minted for one cut is never taken for another's.
    @MainActor
    func liveHostsBesidesTheActive(atFrame frame: Int? = nil, walk: RenderWalk? = nil) -> [Int] {
        Set(onTopStreamLayerIndices(atFrame: frame, walk: walk)).union(heldHostLayerIndices).sorted()
    }

    /// **The layers whose hosts draw what the document does not hold yet** — every part of a lasso's
    /// or a folder's float on the glass, a raster Move's source, whose host shows the hole
    /// (`piece.remainderPreview`) the cel does not have, and the layer an adjustable fill lands on,
    /// whose host shows its preview (`liveFill`, TODO (157)), and the layer a live element edit is
    /// on (every taken layer, for a spanning edit), whose host shows the edited window over the base (`liveCelContentEdits`, TODO (173)). A
    /// Duplicate's copy is drawn by the overlay over everything, and a transformation layer's or an
    /// effect's box holds no pixels — the composite itself moves under those — so none of the three
    /// names a host.
    @MainActor
    var heldHostLayerIndices: [Int] {
        var ids = vectorFloat?.parts.filter(\.isShown).map(\.layerID) ?? []
        if let piece = floatingPiece, piece.kind == .move { ids.append(piece.sourceLayerID) }
        ids += liveEdit?.hostLayerIDs ?? []
        return ids.compactMap { id in layers.firstIndex { $0.id == id } }
    }

    /// **Whether the live hosts are drawn between two halves or over one picture** — TODO (160)'s
    /// choice between `LivePairCut.aroundHost` and `.overHost`.
    ///
    /// Between the halves, the upper half is composited onto transparency. Source-over is
    /// associative, so where nothing in the band above the hosts blends, grades, masks or buffers
    /// (`needsCompositorOnCanvas`, asked of that band — a part-group carries a faded or blended
    /// ancestor's properties, so that case is caught too) the three are the exact picture, and a
    /// stroke or a lifted piece sits at its true place in the stack, under every layer above it.
    ///
    /// Where something in it does, the upper half over transparency is not the picture: an effect
    /// above grades nothing — the drawing Guide draws its lines only over what it sits on — and a
    /// blend mode blends against nothing, so the layers above changed or vanished for the length of
    /// every stroke, lasso move and edit (the owner's *"if i also have my drawing guide over the
    /// drawing and draw, it again disappears"*). Re-compositing them on every dab is what the owner
    /// ruled out, so there the rest of the frame is composited once and the hosts draw over it.
    ///
    /// `run` is `liveHostRun(tree:)`, handed in because every caller has just asked for it.
    @MainActor
    func liveHostsSitBetweenTheHalves(_ run: [Int], in tree: [RenderNode]) -> Bool {
        guard !run.isEmpty, let bands = tree.cut(around: [run]), let above = bands.last else { return true }
        return !above.needsCompositorOnCanvas
    }

    /// **Whether a transformation layer anywhere in this document moves anything**
    /// — KEYFRAMES §4.4's container pose, asked of the whole document and without a frame.
    ///
    /// ## Why the engagement predicate has to ask this separately
    ///
    /// **A posed leaf is the mask clause's argument reached through KEYFRAMES §4.4**: Core Animation
    /// draws a flat row of hosts and has no way to move one sibling by a transformation layer above
    /// it, so a document with a container pose left on that path shows the pose nowhere — except by
    /// the one thing that path does do, which is `CanvasView.updateInterpolationPreviews`
    /// rasterizing the posed ink into the host's own slot. That is a **canvas-sized main-thread
    /// render per distinct pose**, and a keyframed move mints a distinct pose at every frame: TODO
    /// (53), MEASURED at **71.9 ms a frame** on the owner's own `AnimationTest` against **3.7 ms** to
    /// read the same frame back off the bake (PERFORMANCE.md §14). Engaging is what puts the baked
    /// frame on screen instead, which is RENDER.md §2.2 — *"the baker replaces live compositing"*.
    ///
    /// **It cannot live in `needsCompositorOnCanvas` because the tree carries no pose**, by design:
    /// `renderTreeAndPoses` emits the map alongside the nodes precisely so that a pose never reaches
    /// the compositor, where the only thing that could be done with one is resample (§2.3's *"crisp
    /// lines, not a bitmap magnify"*). So the question is asked of the document here.
    ///
    /// **Asked without a frame** — `LayerPose.movesItsContents`, which carries the argument: a
    /// predicate that answered per frame would swap the canvas between two rendering paths as the
    /// playhead crossed the first key of a move.
    ///
    /// **A cel's *own* pose channel is deliberately not in here, and it reaches the same defect.**
    /// `Cel.transformTracks` produces the identical derivation, so a document whose only unusual
    /// feature is a keyed cel channel still rasterizes a posed picture per tick — MEASURED at 73.6 ms
    /// a frame, PERFORMANCE.md §14.6. It is left out because that is the graph editor's own authoring
    /// case, where the consequence of engaging is a *drag* showing a stale composite rather than
    /// tracking the finger, and nobody has measured that drag. Widening this predicate is the fix;
    /// measuring the drag is what has to come first.
    ///
    /// **Through `containerPoseMovesContents`, not `LayerPose.movesItsContents` alone**, since
    /// TRANSFORM_LAYER.md §5.3: a Rotate layer with an untouched box and a non-zero speed moves
    /// everything beneath it, and the predicate has to read the speed's *track* to stay
    /// frame-invariant.
    @MainActor
    var hasContainerPoseInForce: Bool {
        layers.contains(where: \.containerPoseMovesContents)
    }

    /// One layer's `LayerContentVersion` at `frame`, resolving its derivation — what
    /// `CanvasView.makeSandwichKey` keys the live composite on.
    ///
    /// **It exists so that there is one field list rather than two.** `leafSnapshots` builds this
    /// value too, and `SandwichKey` is documented as its mirror; a mirror that is short a field is
    /// exactly the failure KEYFRAMES §4.5 calls invisible, because `SandwichKey` also compares the
    /// whole node tree and so rebuilds dutifully from a stale leaf. Both callers now go through
    /// `Self.contentVersion(of:celIndex:atFrame:derived:)`, so a field can only be added to both.
    ///
    /// The two differ in exactly one thing and it is not a field: `leafSnapshots` has already resolved
    /// a `DerivedCelContent` for its own pass 2 and passes it in, while this resolves one and keeps
    /// only the identity. That costs a derivation resolve per layer per pass — a nil optional test for
    /// every cel that stores what it shows, which is every cel in a document using neither animation
    /// system, and it is only reached at all on a document that engages the compositor.
    ///
    /// **`poses` is §4.4's per-leaf container map and `frames` §5.5's per-leaf source frames, and
    /// passing them is an optimisation rather than a correctness choice** — omit them and this
    /// resolves both itself from one walk, which is right and costs a tree walk.
    /// `CanvasView.makeSandwichKey` calls this once per layer, so it resolves the maps once outside
    /// its loop and hands them in; a caller asking about one layer can leave them off.
    ///
    /// **The version is the source frame's, whole** — TRANSFORM_LAYER.md §5.5's *"a repeated frame's
    /// tree and leaf versions are the source frame's, so it is the source frame's file"*: the cel,
    /// the derivation and the effect are all looked up at `frames[index]`, which is what makes
    /// `FrameBakeKey(s + p + k) == FrameBakeKey(s + k)` true with no field added to the key.
    @MainActor
    func contentVersion(ofLayer index: Int, atFrame frame: Int,
                        poses: [Int: PoseMap]? = nil, frames: [Int: Int]? = nil) -> LayerContentVersion? {
        guard layers.indices.contains(index) else { return nil }
        let (resolvedPoses, resolvedFrames): ([Int: PoseMap], [Int: Int])
        if let poses, let frames {
            (resolvedPoses, resolvedFrames) = (poses, frames)
        } else {
            let walk = renderTreeAndPoses(atFrame: frame)
            (resolvedPoses, resolvedFrames) = (poses ?? walk.poses, frames ?? walk.frames)
        }
        let leafFrame = resolvedFrames[index] ?? frame
        guard let celIndex = activeCelIndex(inLayer: index, atFrame: leafFrame) else { return nil }
        let layer = layers[index]
        let pose = resolvedPoses[index]
        return Self.contentVersion(of: layer, celIndex: celIndex, atFrame: leafFrame,
                                   derived: derivedCelContent(for: layer.cels[celIndex], atFrame: leafFrame,
                                                              inheriting: pose),
                                   pose: pose)
    }

    /// **`SandwichKey` for this frame** — everything `makeSandwichRecipe` would evaluate, as one
    /// comparable value, so that "does the live canvas have to composite again?" is answered by the
    /// same document walk that would answer "what does it composite?".
    ///
    /// **It lives beside the recipe rather than in the coordinator for `contentVersion`'s reason one
    /// level up.** That accessor exists so the key and `leafSnapshots` cannot be short different
    /// *fields*; this exists so the key and the recipe cannot be built from different *frames* or
    /// different trees. `CanvasView.Coordinator.makeSandwichKey` is the only caller in the app and
    /// does nothing but supply `held` — its latches, which are coordinator state and cannot move here.
    ///
    /// **`held` is the content versions the coordinator holds rather than reads**, by layer index —
    /// the active layer's under a live dab or an open text edit, and every moving leaf's under a live
    /// transform edit (TODO (125)). An entry holding `nil` is a real answer and not an absence: a
    /// layer with no cel at this frame has a nil version, and an edit opened on one keeps holding it.
    ///
    /// `frame` is spent here and is deliberately not a field of the result; `SandwichKey`'s own doc
    /// carries that argument, which is TODO (54)'s fix.
    /// **`tree` is an optimisation and not a second answer** — `reconcileLayers` has already derived
    /// it for this frame and hands it back rather than paying a second `renderTreeAndPoses` walk on
    /// every SwiftUI pass. Omitting it resolves the same tree here.
    @MainActor
    func sandwichKey(atFrame frame: Int, activeLayerIndex: Int,
                     holding held: [Int: LayerContentVersion?] = [:],
                     tree: [RenderNode]? = nil) -> SandwichKey {
        // §4.4's per-leaf container poses and §5.5's source frames, resolved once for the whole
        // map: `contentVersion` resolves them itself when they are not handed in, and asking inside
        // the loop would make a tree walk quadratic in the layer count on the path RENDER §2 is
        // most protective of. The tree comes off the same walk when the caller has not handed one in.
        let walk = renderTreeAndPoses(atFrame: frame)
        let contents = layers.indices.map { index -> LayerContentVersion? in
            if let content = held[index] { return content }
            return contentVersion(ofLayer: index, atFrame: frame, poses: walk.poses, frames: walk.frames)
        }
        return SandwichKey(tree: tree ?? walk.tree,
                           activeLayerIndex: activeLayerIndex,
                           drawnByHosts: liveHostsBesidesTheActive(atFrame: frame, walk: walk),
                           contents: contents,
                           renderResolution: renderResolution,
                           canvasBackgroundColor: canvasBackgroundColor,
                           isCanvasBackgroundVisible: isCanvasBackgroundVisible)
    }

    /// The field list itself, over a `Layer` the caller already holds. Static and value-only so that
    /// `leafSnapshots` — which reads a `Layer` by value precisely so nothing downstream reads off
    /// `self` — can use it without reaching back into the document.
    static func contentVersion(of layer: Layer, celIndex: Int, atFrame frame: Int,
                               derived: DerivedCelContent?,
                               pose: PoseMap? = nil) -> LayerContentVersion {
        LayerContentVersion(cel: layer.cels[celIndex],
                            valueFill: layer.valueFill,
                            effect: layer.layerEffect(atFrame: frame),
                            derived: derived?.identity,
                            pose: pose)
    }

    /// One `LeafSnapshot` per `layers` index, or nil where a layer contributes nothing at this
    /// frame — **`FrameRecipe`'s pass 1**, and the last main-actor read on the whole render path.
    ///
    /// Factored out of `makeRenderRequest` rather than copied into `makeSandwichRecipe`, because a
    /// second copy of the elision rule is a second thing to update — which phase 6 proved by
    /// changing it: `alsoIncluding` is §6.6's "a mask ignores its source's visibility", and a hidden
    /// layer that clips something has to be rasterized after all.
    ///
    /// **This used to be half of a function called `renderSources`, and the other half is now
    /// `FrameRecipe.resolveSources`.** That function had been two passes since PERFORMANCE.md item
    /// 9(b) — pass 1 asks the model which layers contribute and from which cel (`@Published` reads,
    /// no pixels); pass 2 rasterizes the survivors across every core — and RENDER.md §3.2 cuts
    /// exactly there. The fan-out was worth **78.2 ms → ~22 ms** for six layers at 2048×1024,
    /// memo-cold, on a playback tick (both MEASURED 2026-08-20; PERFORMANCE.md item 4b carries the
    /// table and the three unchanged composites that calibrate the two runs). What is left here is
    /// O(layers) of array and dictionary work with no pixel in it.
    ///
    /// **The argument that kept pass 2 on the main actor, and why it does not survive the cut.** It
    /// was that the snapshot being synchronous is what makes it *atomic* with respect to the artist's
    /// own edits: nothing can stamp a dab into one of these textures between the first layer being
    /// read and the last. That is true, and it is an argument for the **synchrony** rather than for
    /// the actor — the atomicity comes from nothing else running in between, not from which thread is
    /// running. Freezing each leaf's values here buys the same guarantee without it: a
    /// `PixelOps.FrozenCel` is what the cel was at this instant, and the artist's next dab reaches
    /// the live tiers rather than the frozen ones. See `FrameRecipe`, and `PixelOps.FrozenCel`, where
    /// the freeze is.
    ///
    /// **A value layer's colour is resolved here** — `resolvedColor(atFrame:)` and then
    /// `LayerRenderSource.SolidColor`, which is where that type's own note argues why the resolve
    /// stays on the main actor and the canvas-sized fill does not. `held` is a colour its picker holds
    /// (`HeldValueFill`, TODO (179)), read in place of the document's: the held frame's one read of it.
    ///
    /// **`frames` is TRANSFORM_LAYER.md §5.5's per-leaf source frame**, and every "at this frame"
    /// read below — the cel, the derivation, the version, the grade test, the flat colour — asks
    /// `frames[index] ?? frame` and never `frame`. That is the whole of how a Repeat layer reaches
    /// the pixels: the tree was already resolved at the carried frame by `renderNodes`, and this is
    /// the other half of the same walk's answer.
    @MainActor
    private func leafSnapshots(atFrame frame: Int, quality: RenderQuality,
                               poses: [Int: PoseMap] = [:],
                               frames: [Int: Int] = [:],
                               alsoIncluding includedLayerIndices: Set<Int> = [],
                               holding held: HeldEdit? = nil,
                               liveDisplay: [UUID: PixelOps.CelDisplay] = [:],
                               celOverrides: [UUID: Cel] = [:]) -> [LeafSnapshot?] {
        var leaves = [LeafSnapshot?](repeating: nil, count: layers.count)
        // **`derived` is resolved here rather than in `resolve()`, and that placement is
        // load-bearing.** Resolving a `CelContentProvider` reads the document (`layers`, the guide
        // registry, the mode flags) and `resolve()` runs on a background queue and on
        // `PixelOps.parallelMap`'s workers. What crosses the seam is a `DerivedCelContent` whose
        // closure captures only values — its own doc comment states that contract.
        let provider = celContentProvider(atFrame: frame, holding: held, preparing: celOverrides)
        for index in layers.indices {
            let layer = layers[index]
            let leafFrame = frames[index] ?? frame
            // The visibility check is an elision, not the compositing rule — `RenderNode.isVisible`
            // carries the flag and the compositor is what honours it. Skipping the render here only
            // avoids rasterizing pixels that would then be multiplied by zero, which is precisely
            // not true of a hidden mask source: its alpha is read even though it never draws.
            //
            // **A layer that is grading is elided outright (§4.4, phase 9a)**, and unlike the
            // visibility case there is nothing conditional about it: it holds no pixels at all, so
            // rasterizing its blank cel would mint a canvas-sized transparent image per frame for a
            // leaf the compositor reaches by its `effect` and never by its source. Nor is it an
            // exception to the mask rule above — a grading layer named as a mask source contributes
            // no alpha either way, because it has none to contribute.
            //
            // **Asked as `layerEffect == nil`, not as a kind test, and the kind test is what this
            // replaced.** §4.4's wrapper stopped being `LayerKind.compositing` and became the
            // effect *mode* of a `.value` layer, so "does this layer hold pixels" is no longer a
            // question the kind can answer on its own: the other mode of the same kind resolves to a
            // solid below and must not be elided. Reading the same accessor the tree's leaf
            // derivation reads (`RenderTree.renderNodes`) is what keeps the two in step — the leaf is
            // elided here exactly when the compositor is going to reach it by its grade instead.
            //
            // **And asked *at the frame*, which is what keeps that promise once a grade can be
            // animated.** The tree derivation takes the frame now and resolves its leaf through
            // `layerEffect(atFrame:)`; this is the same accessor only if it is asked the same
            // question. Today both answer identically at every frame, so the argument buys nothing
            // visible — but a layer that grades at one frame and is a flat colour at another has to
            // be elided at the first and rasterized at the second, and the version of this line
            // without the frame would silently elide it at both.
            //
            // **The two guards below used to be one, and splitting them is phase 9's correction.**
            // `versions` was documented as "nil wherever `sources` is nil, and for the same reason",
            // which held for as long as a leaf's contribution *was* its pixels. It stopped holding
            // the moment a grading layer became an ordinary leaf: such a leaf contributes a real
            // thing to the composite — its grade — while contributing no pixels at all, so the one
            // guard was answering "does this draw?" for a field that asks "what is this?". Left
            // coupled, a grading leaf carried no version, and `MaskResolver`'s cache — whose key is
            // these versions and, unlike `CanvasView.SandwichKey`, contains no tree — would go on
            // serving the coverage it resolved before the grade changed. That is visible wherever the
            // grade reshapes alpha (outline, blur, bloom, Sobel, sharpen: `reshapesCoverage`) inside a
            // folder somebody is using as a mask source.
            //
            // What stays shared is the pair above it: no block at this frame, or hidden and not
            // wanted for its alpha, means the leaf contributes nothing of *either* sort, and nil for
            // both is exactly right.
            guard layer.isVisible || includedLayerIndices.contains(index),
                  let celIndex = activeCelIndex(inLayer: index, atFrame: leafFrame)
            else { continue }
            let cel = celOverrides[layer.cels[celIndex].id] ?? layer.cels[celIndex]
            // §4.4's container pose for this leaf, resolved by `renderNodes` and handed in. It
            // reaches the derivation (which re-poses vector objects) *and* the frozen cel (which
            // resamples the raster tiers) *and* the version — §2.12's two currencies and §4.5's two
            // keys, all off this one value.
            let pose = poses[index]
            // The derivation is bound to the leaf's own frame: a cel's pose keys are cel-local, so
            // under a Repeat they ride for free (§5.5), and §3.4.1's group compensation is read at
            // the source frame (§7).
            let derived = (leafFrame == frame ? provider : provider.at(leafFrame))
                .content(for: cel, inheriting: pose)
            let display = liveDisplay[layer.id]
            let version = LayerContentVersion(cel: cel, valueFill: layer.valueFill,
                effect: layer.layerEffect(atFrame: leafFrame),
                derived: display.map { AnyHashable($0.identity) } ?? derived?.identity, pose: pose)
            // **A transformation layer is elided exactly as a grading one is**, and for the identical
            // reason: §4.4's transform mode holds no pixels, so rasterizing its blank cel would mint
            // a canvas-sized transparent image per frame for a leaf whose whole contribution is
            // already spent — in `renderNodes`, on the leaves beneath it.
            //
            // **A vector layer that grades is *not* elided, since TODO (92)** — its pixels are the
            // ink mask its grade acts through (`MaskSource.ink`), rasterized here exactly as a
            // hidden mask source's are, and the compositor still reaches the leaf by its grade and
            // never by its source. So the elision is "holds no pixels and is not a flat colour"
            // (`LayerKind.holdsPixels`, then `valueFill` below), and the frame-resolved grade no
            // longer decides it: a grading vector leaf is rasterized at every frame it grades.
            guard layer.kind.holdsPixels || layer.valueFill != nil else {
                leaves[index] = LeafSnapshot(version: version, content: nil)
                continue
            }

            // **§4.5's value layer, resolved here, and this line's *placement* is the one
            // architectural decision that feature exists to get right.** This function already takes
            // the frame and already exists to turn "one layer" into "one layer's pixels at one
            // frame", so a value layer becomes an ordinary `LayerRenderSource` and **the compositor
            // never learns that value layers exist** — neither backend has a leaf case for a colour,
            // neither `RenderNode` nor `RenderRequest` carries one, and a fill is indistinguishable
            // downstream from a layer somebody painted flat.
            //
            // The owner wants keyframed values eventually and explicitly does not want them built
            // now. Doing the read here is what makes that a one-function change later: a keyframe
            // phase adds a track inside `ValueFill`, `resolvedColor(atFrame:)` starts reading it, and
            // this call site is already passing the frame. Resolving anywhere further in (in
            // `Compositor.draw`, or by giving `RenderNode` a colour field) puts the constant
            // somewhere the frame is not in scope, which is precisely the seam this buys.
            //
            // A value layer's cel is blank and unrendered — kept, like an effect layer's, so that
            // every cel-lifecycle path in the app goes on working rather than the timeline learning
            // about a layer without cels. It still gates: the `activeCelIndex` guard above is what
            // decides whether this layer contributes at this frame at all, so deleting a value
            // layer's block at frame *n* removes its colour at *n*, which is what every other layer
            // does and what the timeline shows.
            if let stored = layer.valueFill {
                let fill = held?.valueFill.flatMap { $0.layerID == layer.id ? $0.fill : nil } ?? stored
                let colour = LayerRenderSource.SolidColor(fill.resolvedColor(atFrame: leafFrame))
                leaves[index] = LeafSnapshot(version: version, content: .solid(colour))
                continue
            }
            leaves[index] = LeafSnapshot(
                version: version,
                content: .cel(PixelOps.FrozenCel(cel: cel, derived: derived,
                                                 pose: pose, quality: quality, display: display)))
        }
        return leaves
    }

    // MARK: - Mask sources (§6.2)

    /// Every mask source named anywhere in `tree`, resolved to the stack that produces its alpha.
    ///
    /// A `.layer` source becomes a one-node stack and a `.folder` source the folder's whole node, so
    /// the union in `MaskResolver` is a composite of ordinary render nodes rather than a second
    /// notion of what a subtree means. Visibility is forced on throughout (§6.6) — including inside a
    /// folder source, so that a mask shape parked in a hidden group behaves like a mask shape parked
    /// on a hidden layer, and toggling an eye can never silently change where paint may land.
    ///
    /// A source naming something that is not in the tree is simply absent from the result, which the
    /// resolver treats as contributing no alpha. That covers a stale id the same way
    /// `resolvedContainer(ofFolder:)` covers a missing parent: by carrying on.
    func maskSourceStacks(of tree: [RenderNode]) -> [MaskSource: [RenderNode]] {
        var wanted: Set<MaskSource> = []
        collectMaskSources(in: tree, into: &wanted)
        guard !wanted.isEmpty else { return [:] }

        var stacks: [MaskSource: [RenderNode]] = [:]
        for source in wanted {
            guard let node = RenderNode.find(source.id, in: tree) else { continue }
            // **A grading leaf that holds pixels is read as its ink** (TODO (92)) — its own ink
            // source and any other node's clip naming it alike, since a grading node has no source
            // to composite and would otherwise resolve to nothing. `asInkLeaf` says what comes off
            // and what stays; the two readings differ only in the declared masks.
            let gradesInk = node.effect != nil && {
                if case .leaf(let layerIndex) = node.content { return layers[layerIndex].kind.holdsPixels }
                return false
            }()
            if source.isAmount {
                // Only while the node is visible: a hidden grading node is never composited and its
                // mask never read, and building the stack would rasterize a hidden layer for
                // nothing every frame.
                if gradesInk, node.isVisible { stacks[source] = [node.asInkLeaf(forOwnMask: true)] }
                continue
            }
            stacks[source] = [gradesInk ? node.asInkLeaf(forOwnMask: false) : node.ignoringVisibility]
        }
        return stacks
    }

    private func collectMaskSources(in nodes: [RenderNode], into wanted: inout Set<MaskSource>) {
        for node in nodes {
            for mask in node.masks { wanted.formUnion(mask.sources) }
            if case .node(_, let inputs) = node.content {
                for input in inputs { collectMaskSources(in: input, into: &wanted) }
            }
        }
    }

    /// The `layers` indices those stacks read pixels from — what the snapshot has to rasterize even
    /// where the layer is hidden.
    private func maskedLayerIndices(in stacks: [MaskSource: [RenderNode]]) -> Set<Int> {
        Set(stacks.values.flatMap(\.leafLayerIndices))
    }
}
