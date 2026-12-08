import UIKit

// MARK: - The recipe (RENDER.md §3.2)
//
// A `RenderRequest` is one frame's pixels, owned outright. A **recipe** is the instruction for
// building one: everything the model has to be asked for, resolved on the main actor in O(layers)
// with no pixel work, and nothing else. Resolving it is pure and runs anywhere.
//
// The split is not new machinery. `renderSources` has been two passes since PERFORMANCE.md item
// 9(b) — pass 1 asks the model which layers contribute and from which cel, pass 2 rasterizes the
// survivors — and the seam between them is exactly where this cut goes. What is new is that the two
// halves are now two *values* with a suspension point available between them, and that pass 2 no
// longer reads a live model object at all.

/// One leaf's contribution to one frame, frozen: its identity, and the values its pixels come from.
///
/// **Nil `content` with a non-nil `version` is a real state and the reason these are two fields.**
/// §4.4's grading layer holds no pixels — the compositor reaches it by its `effect` — but it does
/// contribute something to the composite, so it carries a version while contributing no source.
/// `renderSources` argued that split before this type existed and the argument is unchanged; see
/// `CanvasManager.leafSnapshots`, which is pass 1 with its comments intact.
struct LeafSnapshot {

    /// What this leaf *is*, by model identity — `RenderRequest.contentVersions`' element.
    let version: LayerContentVersion

    /// Where its pixels come from, or nil for a leaf that contributes no pixels at this frame.
    let content: Content?

    enum Content {
        /// §4.5's value layer, as the colour it resolved to. Resolved on the main actor at mint
        /// time and carried as four numbers: `Color`'s resolution through a `UITraitCollection` is
        /// the one read in this whole path whose thread-safety nobody has established, and a memset
        /// is not worth establishing it for. The memset itself is canvas-sized and runs in
        /// `resolve()` with everything else.
        case solid(LayerRenderSource.SolidColor)
        /// An ordinary cel, flattened through `PixelOps.rasterize` — the same memo, the same key.
        case cel(PixelOps.FrozenCel)
    }
}

/// One frame's compositor input **before** any pixel exists: the resolved tree, the resolved mask
/// stacks, and one `LeafSnapshot` per layer. Minting one is O(layers) and touches no pixels;
/// `resolve()` turns it into the `RenderRequest` the compositor takes.
///
/// **Why the leaves are frozen values rather than a `Cel` apiece.** `renderSources`' own doc comment
/// used to argue that the snapshot must stay on the main actor because being synchronous is what
/// makes it *atomic* with respect to the artist's own edits: nothing can stamp a dab into one of
/// these textures between the first layer being read and the last. That argument was right about
/// atomicity and wrong about where it comes from — it is the **synchrony** that buys it, not the
/// actor. `Cel` is a struct, but `cel.vector` is a `VectorCanvas` class and `cel.raster` a
/// `RasterLayerTexture` class, so a `Cel` copy handed to a background queue still points at the live
/// canvas and the artist's next dab tears the frame. Freezing the values at mint time keeps exactly
/// the atomicity that comment defends while giving up the synchrony it defends it with, which is the
/// trade RENDER.md §3.2 asks for. `PixelOps.FrozenCel` is where the freeze actually happens.
struct FrameRecipe {

    /// The stack as `CanvasManager.renderTree(atFrame:)` derived it. A value type all the way down.
    let tree: [RenderNode]

    /// Parallel to `layers`, and the array `resolve()` walks. Nil where a layer contributes nothing
    /// at this frame — no block covering it, or hidden and not read for its alpha.
    let leaves: [LeafSnapshot?]

    let maskStacks: [MaskSource: [RenderNode]]

    /// The canvases whose memos this frame's vector leaves render through, each once.
    var leafCanvases: [VectorCanvas] {
        var seen = Set<ObjectIdentifier>()
        return leaves.compactMap { leaf -> VectorCanvas? in
            guard case .cel(let cel)? = leaf?.content, let canvas = cel.vector?.memoOwner,
                  seen.insert(ObjectIdentifier(canvas)).inserted else { return nil }
            return canvas
        }
    }
    let frame: Int
    /// The buffer this frame composites into — a `RenderSizing` already applied and rounded.
    let canvasSize: CGSize
    let background: RenderBackground?
    let quality: RenderQuality

    /// **Nil for a whole frame, and set for one horizontal strip of one** — RENDER.md §3.8, and the
    /// only field that makes `canvasSize` mean something other than "the frame".
    ///
    /// Ordinary whole-frame recipes leave this nil. Strip consumers and the stream display carry
    /// a window so sources retain the whole frame's coordinates. When it is set,
    /// `canvasSize` is the strip's own buffer and this says where that buffer sits in the frame —
    /// which is what `resolveSources` needs to draw a cel through a translated CTM, what both memo
    /// keys need so two strips of equal height cannot collide, and what the effect kernels need so a
    /// noise field does not restart at the seam.
    var window: StripWindow? = nil

    /// The frame's pixels. Pure, and safe on any thread: every value it reads was frozen at mint.
    ///
    /// **Every leaf at once, which is the thing RENDER.md §3.4 is about.** One canvas-sized image per
    /// visible leaf is 840 MB for a hundred leaves at 2048x1024, against a 192 MiB budget on the
    /// owner's iPad — so this is the whole-frame resolve that `composite(budgetBytes:)` replaces for
    /// anything that wants an image rather than a request. `SandwichRecipe` still needs a complete
    /// request; mask reads resolve only their dependency subset after the metadata cache lookup.
    func resolve() -> RenderRequest {
        let resolved = FrameRecipe.resolveSources(leaves, canvasSize: canvasSize, quality: quality,
                                                  window: window)
        return RenderRequest(tree: tree, sources: resolved.sources, contentVersions: resolved.versions,
                             maskStacks: maskStacks, frame: frame, canvasSize: canvasSize,
                             background: background, quality: quality, window: window,
                             sourceResolutionFailed: resolved.failed)
    }

    /// **This recipe restricted to one horizontal band of its own frame** — RENDER.md §3.8's strip,
    /// and the only place a `StripWindow` is ever minted.
    ///
    /// The same tree, the same leaves, the same mask stacks: a strip is not a *subset* of the
    /// document the way a chunk is, it is the whole document over fewer rows. That is why an
    /// ink-input effect needs nothing special at a strip boundary and everything special at a chunk
    /// boundary (§3.4 rule 3) — a chunk discards sources, a strip only windows them.
    ///
    /// Two things move. `canvasSize` becomes the band, so both backends allocate a band; and the
    /// paper's rect is **translated into the band's own coordinates**, where it may start above the
    /// buffer or end below it. Both backends already clamp it to the texture they are filling
    /// (`MetalCompositor.fillBackground`'s four `min`/`max`es, and `UIRectFill`'s own clipping), so a
    /// rect that hangs off the band fills exactly the intersection — which is the right answer and
    /// the reason this needs no clipping of its own.
    ///
    /// `rect` must be whole pixels inside the frame; `StripedCompositor.plan` is what guarantees it.
    func windowed(to rect: CGRect) -> FrameRecipe {
        FrameRecipe(
            tree: tree, leaves: leaves, maskStacks: maskStacks, frame: frame,
            canvasSize: rect.size,
            background: background.map {
                RenderBackground(color: $0.color,
                                 rect: $0.rect.offsetBy(dx: -rect.origin.x, dy: -rect.origin.y))
            },
            quality: quality,
            window: StripWindow(frameSize: window?.frameSize ?? canvasSize,
                                origin: CGPoint(x: (window?.origin.x ?? 0) + rect.minX,
                                                y: (window?.origin.y ?? 0) + rect.minY)))
    }

    /// This recipe with the tree's `hidden` nodes switched off (`RenderNode.hiding`) — the same leaves,
    /// mask stacks, paper and window.
    func hiding(_ hidden: Set<UUID>) -> FrameRecipe {
        FrameRecipe(tree: tree.hiding(hidden), leaves: leaves, maskStacks: maskStacks, frame: frame,
                    canvasSize: canvasSize, background: background, quality: quality, window: window)
    }

    /// **This recipe restricted to the rows that decide one pixel** — the band a single-pixel read
    /// (the eyedropper) composites instead of the frame.
    ///
    /// A pick wants one colour. Compositing the whole frame to read it costs a frame-sized
    /// destination plus a strip, which on a canvas the budget already cuts into strips is the most
    /// expensive thing the app does for the least answer. The band is the pixel's row grown by
    /// `StripedCompositor.apron` — the summed vertical kernel reach of every effect in the tree and its
    /// masks — and clipped to the frame, so a pixel under a blur reads the same neighbours it would in
    /// the whole frame. Full width, because §3.8's cut is horizontal. A row outside the frame is a
    /// caller's mistake and is clamped to the nearest, like `StripedCompositor.plan` clamps its strips.
    func windowed(aroundRow row: Int) -> FrameRecipe {
        let frame = window?.frameSize ?? canvasSize
        let apron = StripedCompositor.apron(of: tree, maskStacks: maskStacks,
                                            frameSize: (Int(frame.width.rounded()), Int(frame.height.rounded())))
        let rows = Int(canvasSize.height.rounded())
        let top = max(0, min(row, rows - 1) - apron)
        let bottom = min(rows, min(row, rows - 1) + apron + 1)
        return windowed(to: CGRect(x: 0, y: CGFloat(top), width: canvasSize.width,
                                   height: CGFloat(bottom - top)))
    }

    /// **This frame as an image, under a memory ceiling** — RENDER.md §3.4, and the way a whole frame
    /// becomes pixels. `resolve()` + `Compositor.composite` is the unchunked spelling and holds every
    /// leaf at once; this holds a chunk's worth.
    ///
    /// Identical output, byte for byte — `ChunkedCompositeLogicTests` is the pin — so a caller that
    /// only wants the picture has no reason to take the other path.
    func composite(budgetBytes: Int = CompositorBudget.textureBudgetBytes) -> CGImage? {
        StripedCompositor.composite(self, budgetBytes: budgetBytes)
    }

    /// Pass 2, unchanged in everything but where it runs: the survivors rasterized across every core
    /// via `PixelOps.parallelMap`, because two different cels share no mutable state.
    ///
    /// `parallelMap` returns in index order and runs inline below two jobs, so a one- or two-layer
    /// document behaves exactly as it did before the split that introduced it.
    ///
    /// **A value layer is not in the fan-out**, for the reason it was never in pass 2 either: it is a
    /// memset rather than a rasterize, so there is nothing to distribute.
    ///
    /// **`subset` is RENDER.md §3.4's "the only change to the snapshot".** Nil is every leaf, which is
    /// what `resolve()` wants. A chunk passes the leaves that chunk actually reads — its own, plus
    /// every leaf reachable from a mask it applies (§3.4 rule 4) — and the rest come back nil, which
    /// the compositor already treats as "contributes nothing" for a leaf that is not in its tree.
    ///
    /// **`versions` stays full whatever `subset` says, and that is not an oversight.**
    /// `MaskResolver`'s cache key is built from `contentVersions(readBy:)`, so a truncated array would
    /// mint a different key per chunk and re-resolve the same coverage once per chunk — and, worse,
    /// two chunks clipped by one mask would hold two `ResolvedMask` objects where the design says they
    /// share one. A version is eight bytes of identity; the pixels are what the subset is about.
    static func resolveSources(_ leaves: [LeafSnapshot?], canvasSize: CGSize, quality: RenderQuality,
                               subset: Set<Int>? = nil, window: StripWindow? = nil)
    -> (sources: [LayerRenderSource?], versions: [LayerContentVersion?], failed: Bool) {
        var sources = [LayerRenderSource?](repeating: nil, count: leaves.count)
        var versions = [LayerContentVersion?](repeating: nil, count: leaves.count)
        var rasterJobs: [(index: Int, cel: PixelOps.FrozenCel)] = []
        var failed = false
        for (index, leaf) in leaves.enumerated() {
            guard let leaf else { continue }
            versions[index] = leaf.version
            guard subset?.contains(index) ?? true else { continue }
            switch leaf.content {
            case nil:
                continue
            case .solid(let color):
                // **A value layer needs no window**, and that is worth stating rather than leaving
                // to be noticed: it is a memset of one colour over the whole buffer, so a band of it
                // is the same bytes as the band of the whole-frame fill it stands for. §4.5's layer
                // is the one leaf a strip costs nothing at all.
                if let image = LayerRenderSource.solid(color, canvasSize: canvasSize) {
                    sources[index] = LayerRenderSource(image: image)
                } else { failed = true }
            case .cel(let cel):
                rasterJobs.append((index, cel))
            }
        }
        let images = PixelOps.parallelMap(rasterJobs.count) { job in
            PixelOps.rasterize(rasterJobs[job].cel, canvasSize: canvasSize, quality: quality,
                               window: window)?.cgImage
        }
        for (job, image) in zip(rasterJobs, images) {
            guard let image else { failed = true; continue }
            sources[job.index] = LayerRenderSource(image: image)
        }
        return (sources, versions, failed)
    }
}

/// The requests §5.2's sandwich is assembled from, as a recipe — one set of leaves, the frame cut
/// into bands (`[RenderNode].cut(around:)`), and the paper that goes into the lowest of them.
///
/// **One `leaves` array for every band, and that sharing is the reason this is one type rather than
/// a recipe per band.** A leaf is indexed by `layers` index rather than by position in a tree, so the
/// same array answers every walk unchanged, and the flatten — which PERFORMANCE.md §11 measured at
/// 276 ms against an 84 ms composite and which is therefore the expensive half — is paid once.
///
/// **Three cuts, one recipe.** A stroke's (and an edit's live pair) is cut around the leaves whose
/// hosts draw themselves (`CanvasManager.liveHostRun`), which sit between `below` and `above` — or,
/// where the layers above them blend or grade, over one band that is the whole frame with those
/// leaves hidden (`LivePairCut.overHost`, TODO (160)); a transform edit's is cut around the runs of
/// leaves it moves (`CanvasManager.liveTransformRuns`), and every band is composited — the moving
/// ones into pictures Core Animation re-poses per update (TODO (125)).
struct SandwichRecipe {

    /// The whole tree, uncut — what `full` composites.
    let tree: [RenderNode]
    /// The frame cut into bands bottom-to-top — static, run, static, …, static. A stroke's cut has
    /// three: `below`, the active leaf, `above`.
    let bands: [[RenderNode]]

    /// Everything below the lowest run in evaluation order, and everything above the highest.
    var below: [RenderNode] { bands[0] }
    var above: [RenderNode] { bands[bands.count - 1] }

    let leaves: [LeafSnapshot?]
    let maskStacks: [MaskSource: [RenderNode]]
    let frame: Int
    let canvasSize: CGSize
    /// **The paper goes into `full` and `below`, and every other band composites onto
    /// transparency.** EFFECT_BACKDROP.md §6 step 3: a band above the lowest is drawn over
    /// everything beneath it, so a background in it would be an opaque sheet hiding the picture.
    let paper: RenderBackground?
    let quality: RenderQuality

    /// **The two halves the live canvas actually draws, each composited under the memory ceiling** —
    /// RENDER.md §2.12 and §3.8, and the entry point `CanvasView.startSandwichRebuild` calls.
    ///
    /// **Both or neither.** A `below` from this frame under an `above` from the last one is a
    /// coherent-looking picture that is wrong, so a decline on either half declines the pair. Nil
    /// therefore means "keep showing what you have", which is at most one edit stale and is what
    /// `finishSandwichRebuild` already does with it.
    ///
    /// ### Why this is the striped path and not `Compositor.composite(resolve().below)`
    ///
    /// Stage 5 deleted `CompositorBudget.affordableSize`, so nothing shrinks a composite below the
    /// knob any more (§2.12) — and the whole-frame path was made safe by `StripedCompositor`. **These
    /// two were left composing the frame whole**, which made them the only composites in the app a
    /// strip does not cover, and on exactly the documents §3.8 exists to serve:
    ///
    /// - `MetalCompositor.attempt` refuses a request whose walk does not fit the device's texture
    ///   budget, and `Compositor.composite` answers that refusal with `CoreGraphicsCompositor` — so a
    ///   grading document over the budget composited **both halves on the CPU reference, for the
    ///   duration of every stroke**. That is the path PERFORMANCE §11 measures at 203.3 ms, against a
    ///   41.6 ms frame, on the artist's own gesture. §2.13's bar is that the main thread never
    ///   freezes; this violated it on the machines that need it most.
    /// - And `resolve()` holds **every leaf of the document at once** (one canvas-sized image apiece,
    ///   840 MB for a hundred leaves at 2048x1024 against a 192 MiB budget), which is the thing §3.4
    ///   is about. Going through `ChunkedCompositor` costs the halves a chunk's worth instead.
    ///
    /// **A document that fits pays nothing for this.** `StripedCompositor.plan` answers one strip,
    /// `ChunkedCompositor.plan` answers one chunk, and what runs is one `Compositor.composite` per
    /// half over an unwindowed request — the same call the canvas made before, at the same size, with
    /// the same backend. The one difference is that each half now resolves **only the leaves its own
    /// half reads** (§3.4 rule 4's subset) rather than sharing one whole-document resolve with the
    /// other, and the two halves are disjoint, so that is less rasterization rather than more.
    ///
    /// **`held` is the pair the canvas holds** (`LivePairRepair`): a half no changed leaf reaches is the held
    /// one, a half whose change is bounded vector ink is the held one repaired over that window, and anything
    /// else is composited whole as above.
    func compositeHalves(budgetBytes: Int = CompositorBudget.textureBudgetBytes,
                         repairing held: LivePairRepair.Held? = nil) -> (below: CGImage, above: CGImage)? {
        guard let below = LivePairRepair.picture(ofBand: 0, of: self, held: held, budgetBytes: budgetBytes),
              JobContext.current?.token.isCancelled != true,
              let above = LivePairRepair.picture(ofBand: bands.count - 1, of: self, held: held,
                                                 budgetBytes: budgetBytes) else { return nil }
        return (below, above)
    }

    nonisolated final class CelBand {
        let backing: CGImage
        let ink: CGImage
        let opacity: CGFloat

        init(backing: CGImage, ink: CGImage, opacity: CGFloat) {
            self.backing = backing
            self.ink = ink
            self.opacity = opacity
        }
    }

    struct MovingBands {
        let images: [CGImage?]
        /// When present, replaces the sole moving band at index 1.
        let cel: CelBand?
    }

    /// The split is optional within this mint. Unsupported art or a refused split still gets the
    /// same key and cut through the ordinary striped preview.
    func compositeMovingBands(for edit: LiveTransformEdit,
                              budgetBytes: Int = CompositorBudget.textureBudgetBytes) -> MovingBands? {
        if let split = autoreleasepool(invoking: { compositeSplitCel(for: edit, budgetBytes: budgetBytes) }) {
            return split
        }
        return compositeBands(budgetBytes: budgetBytes).map { MovingBands(images: $0, cel: nil) }
    }

    private func compositeSplitCel(for edit: LiveTransformEdit, budgetBytes: Int) -> MovingBands? {
        guard case .cel(let id) = edit, bands.count == 3,
              let layer = Self.ordinaryCel(in: bands[1]), layer.id == id,
              leaves.indices.contains(layer.index), case .cel(let cel)? = leaves[layer.index]?.content,
              cel.display == nil, cel.pose?.isIdentity != false,
              cel.derived?.rendersPoseGeometry != false,
              cel.vector?.hasOnlyPaintGeometry == true,
              cel.bakedImage != nil || cel.strokesImage != nil else { return nil }
        // The two UIKit output pictures can use RGBA16. The posed geometry is rendered at
        // native size even at reduced preview detail, with up to two nested stroke buffers.
        // Raster sources already account for their own resident pixels and decode work.
        // The pictures are admitted where they are made (`PixelOps.drawImage`); the ink's stroke
        // buffers are held here while it is drawn.
        let outputBytes = CompositorBudget.textureBytes(for: canvasSize) * 4
        let inkWorkingBytes = CompositorBudget.textureBytes(for: cel.size) * 3
        let workingBytes = outputBytes + inkWorkingBytes
        guard outputBytes > 0, workingBytes <= budgetBytes,
              let working = MemoryBudget.shared.admit(inkWorkingBytes) else { return nil }
        defer { working.release() }
        guard let backing = PixelOps.rasterize(.backing, of: cel, canvasSize: canvasSize, quality: quality),
              let ink = PixelOps.rasterize(.ink, of: cel, canvasSize: canvasSize, quality: quality),
              let images = compositeBands(budgetBytes: budgetBytes - outputBytes, skipping: 1) else { return nil }
        return MovingBands(images: images, cel: CelBand(backing: backing, ink: ink,
                                                       opacity: CGFloat(layer.opacity)))
    }

    private static func ordinaryCel(in band: [RenderNode])
    -> (index: Int, id: UUID, opacity: Double)? {
        guard band.count == 1, let node = band.first, node.isVisible, node.blendMode == .normal,
              node.effect == nil, node.masks.isEmpty else { return nil }
        switch node.content {
        case .leaf(let index):
            return (index, node.id, node.opacity)
        case .node(.stack, let inputs):
            guard inputs.count == 1, let leaf = ordinaryCel(in: inputs[0]) else { return nil }
            return (leaf.index, leaf.id, node.opacity * leaf.opacity)
        case .node(.mix, _):
            return nil
        }
    }

    /// **Every band a transform edit draws, each composited under the memory ceiling** — the moving
    /// runs as well as the static bands between them, since nothing of the frame is drawn by a host
    /// while the edit is live (TODO (125)). `compositeHalves`' striped path, one band at a time.
    ///
    /// A band the cut left empty is nil rather than a canvas-sized transparent image — except the
    /// lowest, which carries the paper whatever it holds — and **all or none** otherwise, for
    /// `compositeHalves`' reason: a band from this mint beside one from the last is a
    /// coherent-looking picture that is wrong.
    /// `held`: `compositeHalves`'.
    func compositeBands(budgetBytes: Int = CompositorBudget.textureBudgetBytes,
                        skipping skippedIndex: Int? = nil, repairing held: LivePairRepair.Held? = nil) -> [CGImage?]? {
        var images: [CGImage?] = []
        for (index, band) in bands.enumerated() {
            guard index != skippedIndex, !band.isEmpty || index == 0 else {
                images.append(nil)
                continue
            }
            guard let image = LivePairRepair.picture(ofBand: index, of: self, held: held, budgetBytes: budgetBytes)
            else { return nil }
            images.append(image)
        }
        return images
    }

    /// Band `index` as an ordinary frame recipe — the paper in the lowest band only (`belowRecipe`, `aboveRecipe`).
    func bandRecipe(_ index: Int) -> FrameRecipe { frameRecipe(bands[index], background: index == 0 ? paper : nil) }

    /// The `below` half as an ordinary frame recipe — **the paper goes in here**, exactly as it does
    /// in `resolve()`'s `below`.
    var belowRecipe: FrameRecipe { frameRecipe(below, background: paper) }

    /// The `above` half. **`background: nil`, and that is load-bearing rather than tidy**
    /// (EFFECT_BACKDROP.md §6 step 3): `above` is drawn over the live stroke and over everything
    /// beneath it, so paper in it would be an opaque sheet hiding the whole picture.
    var aboveRecipe: FrameRecipe { frameRecipe(above, background: nil) }

    /// One half as a whole-frame recipe: the same leaves, the same mask stacks, the same size — only
    /// the tree and the paper differ. **`window` stays nil**, because a half is a whole frame as far
    /// as anything downstream is concerned; `StripedCompositor` is what mints a window, and only when
    /// the budget says the frame has to be cut.
    private func frameRecipe(_ half: [RenderNode], background: RenderBackground?) -> FrameRecipe {
        FrameRecipe(tree: half, leaves: leaves, maskStacks: maskStacks, frame: frame,
                    canvasSize: canvasSize, background: background, quality: quality)
    }

    /// The three requests, over one shared resolve of every leaf.
    ///
    /// **This is the *definition* of the cut, and nothing on the canvas composites it** —
    /// `compositeHalves` above is what the canvas takes. `below` and `above` are correct precisely
    /// when they recompose to `full`, and that invariant is what `SandwichLogicTests` measures; the
    /// shared `leaves` array is what makes the three one call rather than three.
    func resolve() -> SandwichRequests {
        // No window: this is the unstripped definition, and the size it composites at is the knob's.
        // `compositeHalves` is where a frame that does not fit gets cut into bands instead.
        let resolved = FrameRecipe.resolveSources(leaves, canvasSize: canvasSize, quality: quality)
        func request(_ tree: [RenderNode], background: RenderBackground?) -> RenderRequest {
            RenderRequest(tree: tree, sources: resolved.sources, contentVersions: resolved.versions,
                          maskStacks: maskStacks, frame: frame, canvasSize: canvasSize,
                          background: background, quality: quality, sourceResolutionFailed: resolved.failed)
        }
        return SandwichRequests(full: request(tree, background: paper),
                                below: request(below, background: paper),
                                above: request(above, background: nil))
    }
}
