import UIKit

// MARK: - Striped compositing (RENDER.md §3.8)
//
// **§2.12 is the ruling this file exists to satisfy**: *"If the user slides the slider to full, then
// the canvas should be set to full."* Nothing may answer a composite that does not fit by making it
// smaller. So when the native texture set exceeds the budget the frame is composited in **horizontal
// strips**, each with an **apron** equal to the summed vertical kernel reach of the effects in the
// tree, and the strips are written into one frame at the size that was asked for. The budget chooses
// the strip height instead of the resolution.
//
// ### How strips and chunks compose, which is the whole design
//
// They are two different cuts of the same walk and they **nest**, strips outside and chunks inside.
//
// - A **chunk** (§3.4, `ChunkedComposite.swift`) cuts by *node*. It carries the accumulator across
//   the cut as a synthetic leaf, so every chunk of a frame writes into **one buffer** and the cut
//   costs nothing but a readback.
// - A **strip** cuts by *space*. Every leaf is cropped to the strip, so a strip is a whole,
//   self-contained composite of the entire tree over fewer rows.
//
// The nesting is forced rather than chosen: a chunk hands its accumulator to the next chunk in the
// same buffer, so a chunk cannot span two strips. Strips must therefore be the outer loop, and each
// strip is composited by `ChunkedCompositor` exactly as a whole frame is.
//
// **And there is one budget account, not two.** A strip does not have its own arithmetic: it makes
// `CompositorBudget.textureBytes` smaller, which is the same term `ChunkedCompositor.chunkSources`
// divides the budget by. So a strip that still does not fit is chunked by the existing formula with
// no special case anywhere, and `ChunkedCompositor.affordableRows` — the height planner below asks
// for — is literally that formula solved for the height instead of for the leaf count.
//
// **Which cut runs first is not arbitrary either.** The node cut is free; the space cut costs an
// apron, and the apron is duplicated work in every strip. So the plan takes the *tallest* strip whose
// buffer still affords its indivisible source closures, and lets chunking absorb everything past that. A document that fits
// today takes one strip covering the whole frame, which is the unstripped path with no window, no
// crop and no apron — measurably the same code, not merely the same picture.
//
// ### What an ink-input effect needs at a strip boundary: nothing but the apron
//
// §3.4 rule 3 is the dangerous rule for chunks, because a chunk *discards sources* — Outline and
// Bloom re-walk `tree.split(atLeaf:).below` from the leaf sources to build a paper-free, ink-only
// input, and a chunk that no longer holds those sources cannot rebuild it. That is why the chunk
// driver carries a second, paper-free accumulator.
//
// **A strip discards no sources at all.** It windows every one of them, and it hands the whole tree
// to every strip. So the `.ink` re-walk inside a strip composites the same nodes from the same
// leaves over the strip's own window, which is exactly the window of what the whole-frame re-walk
// would have produced — and where the effect's kernel reaches past the strip, the apron is real
// composited pixels rather than a boundary. The rule needs no strip-specific machinery, and the
// chunk-boundary machinery keeps working unchanged *inside* a strip because a chunk boundary is
// still a chunk boundary there.
//
// ### The two things the apron cannot pay for
//
// 1. **An effect that reads absolute position rather than a neighbourhood.** `noiseValue` hashes the
//    pixel's coordinate and `screenValue` indexes a 4x4 dither screen by `gid.y & 3`, so a strip
//    would restart the grain and jump the screen's phase at every seam. No apron helps: it is not a
//    neighbourhood read. `EffectParams.originX/originY` carries the strip's own top-left into both
//    kernels, on both backends, and `Effect.readsAbsolutePosition` is the list a test holds them to.
// 2. **A memo keyed on size alone — and there are three of them.** `PixelOps.RasterizeKey`,
//    `MaskResolver.CacheKey` and `UploadCache.Key` in `MetalCompositor` all carry width and height
//    and nothing about *where* the buffer sits, so two strips of equal height would collide on one
//    entry and the second would be served the first's pixels. All three carry the window now.
//
//    This is the single most dangerous thing about strips: it is silent, it needs no unusual
//    document — bars at two heights and nothing else reaches it — and the picture it produces is one
//    band repeated down the canvas. **The third was found by running the pin on the second backend**,
//    which is the whole argument for `StripedCompositeMetalLogicTests` existing: the upload cache has
//    no CoreGraphics counterpart, so the CPU suite was green on every fixture in the file while the
//    GPU repeated a band.

/// **Which pixels of a frame one buffer holds** — RENDER.md §3.8, and the value that makes a strip
/// expressible without either compositor backend learning what a strip is.
///
/// A request whose `window` is nil composites the whole frame, which is every request anything but
/// the strip driver mints. A request whose window is set composites `size` pixels of a `frameSize`
/// frame starting at `origin`, and **everything downstream reads it as "the buffer is smaller",
/// which both backends already understand**: `canvasSize` is the strip, `background.rect` is the
/// paper translated into it, the sources are the leaves drawn through a translated CTM, and the
/// masks resolve from those. Neither backend gained a code path; they gained one uniform.
///
/// **Both `frameSize` and `origin` are in the key**, because either alone lets two different
/// windows hash together. A whole frame of 100x50 and the top strip of a 100x100 frame have the
/// same origin and the same buffer size and hold entirely different pixels — the cel is drawn at a
/// different scale in each.
struct StripWindow: Hashable {

    /// The whole frame's buffer — the space every leaf is drawn in, and the space `RenderResolution`
    /// and the artist's canvas already agreed on.
    let frameSize: CGSize

    /// This buffer's top-left inside it, in frame pixels. Always whole and never negative; `x` is
    /// always 0 today, because §3.8's cut is horizontal.
    let origin: CGPoint
}

/// One frame's pixels, built a strip at a time when the whole frame's textures do not fit.
enum StripedCompositor {

    // MARK: - The entry point

    /// This recipe as an image, at the size it asked for — never at a size chosen for it (§2.12).
    ///
    /// **The identity when the frame fits**, and that is a property of the code rather than of the
    /// output: `plan` answers one strip covering everything, `composite` sees it and hands the
    /// unwindowed recipe straight to `ChunkedCompositor`. No window, no apron, no crop, no
    /// reassembly. So every document that composited in one piece yesterday takes exactly the path
    /// it took yesterday.
    static func composite(_ recipe: FrameRecipe,
                          budgetBytes: Int = CompositorBudget.textureBudgetBytes) -> CGImage? {
        // An answer keeps its leaves' memos until it is made, or each strip's room evicts them and the
        // next strip walks them again (`VectorRenderCache.pinning`).
        guard JobClass.current == .answer else { return compositeStrips(recipe, budgetBytes: budgetBytes) }
        return VectorRenderCache.pinning(recipe.leafCanvases) { compositeStrips(recipe, budgetBytes: budgetBytes) }
    }

    /// **Whether a later job's strips draw their bands of each cel's whole picture** (true) or walk each
    /// cel into its own band (false). The bake's plan decides it (`FrameBaker.stripPlan`), since only the
    /// plan knows whether those pictures fit beside its strips; `PixelOps.rasterizeUncached` reads it.
    /// Carried across `PixelOps.parallelMap` with the job.
    @TaskLocal static var keepsWholePictures = true

    private static func compositeStrips(_ recipe: FrameRecipe, budgetBytes: Int,
                                        cuttingGradesToTheirInk: Bool = true) -> CGImage? {
        guard recipe.canvasSize.width > 0, recipe.canvasSize.height > 0 else { return nil }
        let strips = plan(for: recipe, budgetBytes: budgetBytes)
        guard strips.count > 1 else {
            return ChunkedCompositor.composite(recipe, budgetBytes: budgetBytes)
        }
        guard cuttingGradesToTheirInk, let graded = GradedRows(recipe, strips: strips) else {
            if let streamed = streamFlatStack(recipe) { return streamed }
            return assemble(strips, of: recipe, budgetBytes: budgetBytes)
        }
        // Everything but the grades' rows, with those grades hidden: there they change no pixel.
        let rest = graded.recipeWithoutTheGrades
        let bands = { graded.drawBands(budgetBytes: budgetBytes) }
        if let streamed = streamFlatStack(rest, finishing: bands) { return streamed }
        return assemble(strips, of: rest, budgetBytes: budgetBytes, finishing: bands)
    }

    // MARK: - A grade over its own ink's rows only

    /// **A vector layer's grade composited over the rows its ink covers, and nowhere else** — PERFORMANCE
    /// §39.3 win 5. Such a grade is mixed back through its own ink (`RenderNode.gradesOnlyWhereItsInkIs`),
    /// so off that ink the frame is the frame with the layer hidden — the same bytes, since the mix at no
    /// coverage is the backdrop on both backends and hiding keeps every container's buffer as it was. A
    /// grade still costs the whole frame otherwise: on the owner's scene (5000², five layers, HSV Shift on
    /// one whose ink is one stroke, ~1 % of the rows) a graded frame took 3.2–5.7 s against 0.2–0.6 s
    /// ungraded (MEASURED, Release simulator, `BakeCostBench`), and switching the effect re-baked every
    /// frame past the install gate's 30 s (`EffectSwitchSettleUITests`).
    ///
    /// The rows are read from the leaf's own picture, a strip of the plan at a time — the same band of it
    /// the strip's mask would resolve (`MaskResolver`'s `.ink` source is that picture's alpha), so it holds
    /// nothing a strip does not. Each run is grown by the tree's apron, since an effect above may read
    /// across it, and composited whole (the tree as it is, over that window) onto the rest with `.copy`.
    /// Not taken when the runs reach half the frame: there the rest is the cost.
    struct GradedRows {
        let recipe: FrameRecipe
        let recipeWithoutTheGrades: FrameRecipe
        /// Each run's core (the rows it writes) and its buffer (grown by the apron again, as a strip's).
        let bands: [PlannedStrip]

        init?(_ recipe: FrameRecipe, strips: [PlannedStrip]) {
            let graded = recipe.tree.leavesGradingOnlyTheirInk
            guard !graded.isEmpty else { return nil }
            let indices = Set(graded.compactMap { node -> Int? in
                guard case .leaf(let index) = node.content else { return nil }
                return index
            })
            var inked = IndexSet()
            for strip in strips {
                let window = recipe.windowed(to: strip.core)
                let resolved = FrameRecipe.resolveSources(window.leaves, canvasSize: window.canvasSize,
                                                          quality: window.quality, subset: indices, window: window.window)
                guard !resolved.failed else { return nil }
                for index in indices {
                    guard let image = resolved.sources[index]?.image else { continue }
                    guard let runs = CoreGraphicsCompositor.rowsHoldingAlpha(image) else { return nil }
                    for run in runs { inked.insert(integersIn: (run.lowerBound + Int(strip.core.minY))..<(run.upperBound + Int(strip.core.minY))) }
                }
            }
            let frame = CGRect(origin: .zero, size: recipe.canvasSize)
            let rows = Int(recipe.canvasSize.height.rounded())
            let apron = StripedCompositor.apron(of: recipe.tree, maskStacks: recipe.maskStacks,
                                                frameSize: (Int((recipe.window?.frameSize ?? recipe.canvasSize).width.rounded()),
                                                            Int((recipe.window?.frameSize ?? recipe.canvasSize).height.rounded())))
            var reached = IndexSet()
            for run in inked.rangeView {
                reached.insert(integersIn: max(0, run.lowerBound - apron)..<min(rows, run.upperBound + apron))
            }
            guard 2 * reached.count <= rows else { return nil }
            self.recipe = recipe
            recipeWithoutTheGrades = recipe.hiding(Set(graded.map(\.id)))
            bands = reached.rangeView.map { run in
                let core = CGRect(x: 0, y: CGFloat(run.lowerBound), width: recipe.canvasSize.width,
                                  height: CGFloat(run.count))
                return PlannedStrip(core: core, buffer: core.insetBy(dx: 0, dy: CGFloat(-apron)).intersection(frame))
            }
        }

        /// Each band, composited from the whole tree over its buffer and drawn over its core — into the
        /// frame being drawn. False when one declines: half a frame is not a frame.
        func drawBands(budgetBytes: Int) -> Bool {
            for band in bands {
                // SCHEDULER.md rules 3 and 4 between bands, as between strips.
                if JobClass.current == .later, !Scheduler.shared.parkWhileOutranked() { return false }
                if JobContext.current?.token.isCancelled == true { return false }
                let drawn = autoreleasepool {
                    StripedCompositor.compositeStrips(recipe.windowed(to: band.buffer), budgetBytes: budgetBytes,
                                                      cuttingGradesToTheirInk: false)
                        .map { StripedCompositor.draw($0, of: band) } ?? false
                }
                guard drawn else { return false }
            }
            return true
        }
    }

    // MARK: - The flat stack, streamed

    /// **A stack of plain source-over leaves needs neither strips nor chunks** — it needs the frame's
    /// own accumulator and one leaf at a time, which is exactly what a strip-and-chunk walk emulates
    /// at the price of a readback and a re-draw of the carried accumulator per chunk.
    ///
    /// MEASURED 2026-11-16, 5000² x 5 vector layers at an iPad 9's 183.7 MB: the budget plans 3 strips
    /// of 2013 rows and one source per chunk, so a frame was 15 chunk composites plus 15 band
    /// rasterizes, 5.9 s (CoreGraphics) to 7.3 s (automatic). Here each leaf's one full-frame picture
    /// (the memo the canvas already holds) is drawn into the single frame renderer and let go.
    ///
    /// **Same bytes**, because it is the same arithmetic as the chunked carry: both are source-over
    /// into one 8-bit premultiplied buffer in leaf order (`CoreGraphicsCompositor.draw`, the one
    /// primitive), and the chunk driver's accumulator readback is exact. The strip pins hold it to
    /// that. Applies only to what that holds for: unwindowed, every root node a leaf that blends
    /// `.normal` with no mask and no grade. Anything else — and any frame the process cannot hold two
    /// of (`hasHeadroom`, for the destination and a batch) — takes the strips. Not taken when a test forced `.metal`.
    ///
    /// Peak is the destination plus one leaf picture: ~2 frames, against the strip walk's frame plus
    /// a strip and its accumulators.
    /// A development seam: the strip suites turn this off so a flat fixture still exercises the strip
    /// machinery (the memo windows, the seams) that the stream deliberately never reaches. Main-thread
    /// test state, restored in `tearDown`.
    nonisolated(unsafe) static var streamsFlatStacks = true

    static func streamFlatStack(_ recipe: FrameRecipe, finishing: (() -> Bool)? = nil) -> CGImage? {
        guard streamsFlatStacks, recipe.window == nil, Compositor.backend != .metal else { return nil }
        // A hidden leaf draws nothing whatever it carries — a grade hidden over the rows its ink misses.
        for node in recipe.tree where node.isVisible {
            guard case .leaf = node.content, node.effect == nil, node.masks.isEmpty,
                  node.blendMode == .normal else { return nil }
        }
        let frame = CGRect(origin: .zero, size: recipe.canvasSize)
        let leafBytes = max(1, CompositorBudget.textureBytes(for: recipe.canvasSize))
        // **SCHEDULER.md rule 5: the whole peak, once, before anything is held** — the frame's own
        // picture plus a picture for every leaf not already standing (a cold vector cel's picture is kept
        // as its canvas's memo, so they add up). Asked part-way, the leaves were asked by a walk already
        // holding the frame, which could neither wait nor be refused cleanly (TODO (18), MEASURED pc5: a
        // 95 MiB layer picture granted past the budget `[holds]` on top of four held frames). R2/R3 that
        // are refused decline whole, holding nothing, and the strips take the frame.
        let coldLeaves = coldLeafCount(recipe)
        // **The leaves of one batch, not of the whole stack**: a leaf drawn in is let go of (or is a memo
        // the manager may take back), so the walk's peak is its frame and one batch — as many as the
        // machine has room for in this class, at least one (MEASURED pc6: asking every cold leaf at
        // once refused a bake its whole flat stack, 6 frames in 44 s against 1.1 s).
        // An answer takes what is free now, as the batches always did; R2/R3 what they may evict too.
        let room = JobClass.current == .answer ? MemoryBudget.shared.freeBytes : MemoryBudget.shared.roomForLaterWork
        let batch = min(3, coldLeaves, max(1, room / leafBytes - 1))
        return MemoryBudget.shared.withPeak(leafBytes * (1 + batch)) { admitted -> CGImage? in
            guard admitted else { return nil }
            return streamFlatStack(recipe, frame: frame, leafBytes: leafBytes, finishing: finishing)
        }
    }

    /// How many of the sources `recipe` resolves would make a picture — the leaves not standing, in a
    /// folder or read by a mask as much as at the root (`ChunkedCompositor.sourceIndices`). A standing
    /// picture is already held in the one budget, so only these are memory the composite is still to ask for.
    static func coldLeafCount(_ recipe: FrameRecipe) -> Int {
        ChunkedCompositor.sourceIndices(of: recipe.tree, maskStacks: recipe.maskStacks)
            .reduce(0) { $0 + (leafIsStanding(recipe.leaves[$1]) ? 0 : 1) }
    }

    /// Whether a leaf's picture is already made, so that resolving it allocates nothing: a vector-only cel
    /// whose canvas holds its picture (`PixelOps.rasterizeUncached` hands that memo back as it is).
    private static func leafIsStanding(_ leaf: LeafSnapshot?) -> Bool {
        guard let leaf else { return true }
        guard case .cel(let cel)? = leaf.content else { return leaf.content == nil }
        return cel.derived == nil && cel.display == nil && cel.bakedImage == nil && cel.strokesImage == nil
            && cel.pose == nil && (cel.vector?.hasStandingPicture ?? false)
    }

    private static func streamFlatStack(_ recipe: FrameRecipe, frame: CGRect, leafBytes: Int,
                                        finishing: (() -> Bool)?) -> CGImage? {
        // The frame's own picture and the leaves' are drawn from the peak admitted above.
        var declined = false
        let image = PixelOps.drawImage(size: frame.size) { _ in
                if let paper = recipe.background {
                    paper.color.setFill()
                    UIRectFill(paper.rect)
                }
                // **Three leaves resolve at a time**, across cores, because a cold vector cel is a full
                // walk (350-640 ms at 5000²) and one at a time leaves the other cores idle; a batch is
                // the most the headroom check above pays for beyond the destination.
                let visible = recipe.tree.compactMap { node -> (Int, Double)? in
                    guard node.isVisible, case .leaf(let index) = node.content else { return nil }
                    return (index, node.opacity)
                }
                // Up to three at a time, as many as the peak or the one budget has room for — at least one.
                var start = 0
                while start < visible.count, !declined {
                    // SCHEDULER.md rule 3: a touch outranks later work — a bake waits here, between
                    // leaves. An answer composited through this path is never held. Parked holding the
                    // frame while an answer waits for room, it gives the frame back (rule 5).
                    if JobClass.current == .later, !Scheduler.shared.parkWhileOutranked() { declined = true; break }
                    // Rule 4: a bake made stale while it waited stops here (`FrameBaker.cancelStaleBake`).
                    if JobContext.current?.token.isCancelled == true { declined = true; break }
                    let room = max(MemoryBudget.shared.peakRoom, MemoryBudget.shared.freeBytes)
                    let batchSize = min(3, max(1, room / leafBytes))
                    let batch = Array(visible[start..<min(start + batchSize, visible.count)])
                    start += batchSize
                    autoreleasepool {
                        let resolved = FrameRecipe.resolveSources(recipe.leaves, canvasSize: recipe.canvasSize,
                                                                  quality: recipe.quality,
                                                                  subset: Set(batch.map(\.0)))
                        if resolved.failed { declined = true; return }
                        for (index, opacity) in batch {
                            guard let source = resolved.sources[index] else { continue }
                            // `.normal` is a CoreGraphics mode: `CoreGraphicsCompositor.draw`'s own call. The
                            // leaf's picture is asked for the frame it covers (`PictureSource`).
                            let picture = ImagePictureSource(source.image)
                            picture.read(picture.whole, level: 0) { region in
                                UIImage(cgImage: region.image, scale: 1, orientation: .up)
                                    .draw(in: region.isWhole(of: picture) ? frame : region.placement(in: frame, of: picture),
                                          blendMode: .normal, alpha: CGFloat(opacity))
                            }
                        }
                    }
                }
                if !declined, let finishing, !finishing() { declined = true }
                return !declined
            }
        return declined ? nil : image?.cgImage
    }

    // MARK: - The apron

    /// **How many rows of context a strip needs above and below its own core** — §3.8's *"an apron
    /// equal to the summed kernel radius of the effects in the tree"*.
    ///
    /// **Summed rather than maxed, and that is not conservatism for its own sake.** Effects compose:
    /// an adjustment layer blurs the accumulator, and a second one above it blurs the result. A core
    /// pixel under the upper effect depends on rows within its radius of the *lower* effect's
    /// output, each of which depends on rows within the lower radius again — so a chain of effects
    /// reaches the sum of its radii, not the largest of them. Summing over every effect in the tree
    /// bounds every chain through it.
    ///
    /// **Mask stacks are in the sum too.** A mask's coverage is a composite of its own source stack
    /// (`MaskResolver.resolve`), and a graded node inside one convolves exactly as a node in the
    /// tree does. Rule 4 already puts a mask's *sources* inside the chunk width; this is the same
    /// relationship one dimension over.
    ///
    /// The radius per effect comes from `Effect.verticalKernelRadius(frameSize:)`, in
    /// `Effect.swift`, where that file's own rule puts it: a knob is interpreted exactly once, in
    /// Swift, and both backends consume the result. An apron derived from a radius read a second time
    /// is a seam a few pixels wide with nothing to report it.
    ///
    /// **`frameSize` is the whole frame's, in pixels**, and exists for two effects: the Computer
    /// Screen's curvature pulls a corner's source a *fraction of the frame* inward, and a Duplicate
    /// Offset's box is an affine of the frame coordinate whose vertical reach is largest at a corner
    /// — the width matters to the second, since a turned copy on a wide frame pulls further at the
    /// far corners. Every other effect ignores it.
    static func apron(of tree: [RenderNode], maskStacks: [MaskSource: [RenderNode]],
                      frameSize: (width: Int, height: Int)) -> Int {
        var total = summedKernelRadius(tree, frameSize: frameSize)
        for stack in maskStacks.values { total += summedKernelRadius(stack, frameSize: frameSize) }
        return total
    }

    private static func summedKernelRadius(_ nodes: [RenderNode],
                                           frameSize: (width: Int, height: Int)) -> Int {
        var total = 0
        for node in nodes {
            total += node.effect?.verticalKernelRadius(frameSize: frameSize) ?? 0
            guard case .node(_, let inputs) = node.content else { continue }
            for input in inputs { total += summedKernelRadius(input, frameSize: frameSize) }
        }
        return total
    }

    // MARK: - The plan (pure, and no pixel anywhere in it)

    /// One strip: the rows of the frame it is responsible for, and the buffer it composites into.
    struct PlannedStrip: Equatable {

        /// The rows this strip owns, in frame pixels. The cores of a plan tile the frame exactly —
        /// they abut, they do not overlap, and their union is the whole frame.
        let core: CGRect

        /// `core` grown by the apron and clipped to the frame — what actually gets composited, and
        /// what the strip's `canvasSize` is. Equal to `core` for a one-strip plan.
        let buffer: CGRect
    }

    /// **The strip heights, top to bottom.** One strip covering the whole frame whenever the frame
    /// fits, which is the case §2.12 is about and the case nearly every document is in.
    ///
    /// The height comes from `ChunkedCompositor.affordableRows`, which is `chunkSources` solved for
    /// the height rather than for the leaf count — **one account, read two ways**, so a strip and a
    /// chunk cannot disagree about what the budget is. The target is "one leaf still fits", not
    /// "every leaf fits": cutting by space costs an apron in every strip while cutting by node costs
    /// a readback, so the plan takes the tallest strip that lets chunking do the rest.
    ///
    /// **The apron is paid out of the strip's height, not added to it.** `affordableRows` bounds the
    /// *buffer*, and the buffer is core plus apron, so the core is what is left. That is why a
    /// document with a deep effect chain gets shorter strips rather than a budget overrun.
    ///
    /// Floored at one row, honestly: a core of one row with an apron on each side may still exceed
    /// the budget, and there is nothing below one row. That is the same floor `chunkSources` takes
    /// at one leaf, for the same reason.
    static func plan(for recipe: FrameRecipe,
                     budgetBytes: Int = CompositorBudget.textureBudgetBytes) -> [PlannedStrip] {
        plan(tree: recipe.tree, maskStacks: recipe.maskStacks, canvasSize: recipe.canvasSize,
             budgetBytes: budgetBytes, effectFrameSize: recipe.window?.frameSize)
    }

    /// The plan without a recipe — **pure, and no pixel anywhere in it**, which is what lets a test
    /// ask what an iPad 9 would do with a 4096² canvas while running on a Mac that would have to
    /// allocate 64 MiB a texture to find out. The same seam
    /// `CompositorBudget.textureBudgetBytes(physicalMemory:)` exists for.
    static func plan(tree: [RenderNode], maskStacks: [MaskSource: [RenderNode]],
                     canvasSize: CGSize,
                     budgetBytes: Int = CompositorBudget.textureBudgetBytes,
                     effectFrameSize: CGSize? = nil) -> [PlannedStrip] {
        let frame = CGRect(origin: .zero, size: canvasSize)
        let frameRows = Int(canvasSize.height.rounded())
        guard frameRows > 0, canvasSize.width > 0 else { return [] }

        let apron = apron(of: tree, maskStacks: maskStacks,
                          frameSize: (Int((effectFrameSize ?? canvasSize).width.rounded()),
                                      Int((effectFrameSize ?? canvasSize).height.rounded())))
        let bufferRows = ChunkedCompositor.affordableRows(width: canvasSize.width,
                                                          tree: tree, maskStacks: maskStacks,
                                                          budgetBytes: budgetBytes)
        // The whole frame in one piece — including the case where the apron alone would not fit,
        // because a frame that already fits needs no apron at all.
        guard bufferRows < frameRows else {
            return [PlannedStrip(core: frame, buffer: frame)]
        }
        let coreRows = max(1, bufferRows - 2 * apron)

        var strips: [PlannedStrip] = []
        var top = 0
        while top < frameRows {
            let height = min(coreRows, frameRows - top)
            let core = CGRect(x: 0, y: CGFloat(top), width: canvasSize.width,
                              height: CGFloat(height))
            strips.append(PlannedStrip(core: core,
                                       buffer: core.insetBy(dx: 0, dy: CGFloat(-apron)).intersection(frame)))
            top += height
        }
        return strips
    }

    // MARK: - The driver

    /// Composites every strip and writes them into one frame.
    ///
    /// **`.copy`, not source-over.** The cores tile the frame exactly, so each strip's pixels
    /// *replace* the band they own rather than compositing onto whatever the renderer started with.
    /// Source-over would be the identity here only because the renderer starts transparent, which is
    /// a coincidence rather than the contract; `mixBack` ends the same way for the same reason.
    ///
    /// **Each strip is drawn as it is produced, and that is the destination's half of the budget.**
    /// The obvious spelling — composite every strip into an array, then draw the array into one
    /// renderer — bounds the *walk* and not the *destination*: the peak is the frame plus every strip
    /// at once, which is about two frames, or roughly a gigabyte at 16383². Worse than it reads,
    /// because `CGImage.cropping` keeps a reference to the image it cropped, so the array holds each
    /// strip's whole buffer rather than its core. Producing inside the renderer's own closure takes
    /// the peak to the frame plus **one** strip, which is the least a driver that writes bands into
    /// one image can hold. What is left — the destination itself — is a whole frame by construction
    /// and is the separate "16383² cannot be composited at all" problem, not this one.
    ///
    /// `autoreleasepool` per strip because both backends hand back autoreleased `CGImage`s through
    /// `UIImage`, and a pool that only drained at the end of the loop would put every strip back on
    /// the heap that this shape exists to keep them off.
    private static func assemble(_ strips: [PlannedStrip], of recipe: FrameRecipe,
                                 budgetBytes: Int, finishing: (() -> Bool)? = nil) -> CGImage? {
        let frame = CGRect(origin: .zero, size: recipe.canvasSize)
        // A strip that declines is a frame that declines — half a frame is not a frame — and the
        // renderer's closure has no way to say so, so the failure is carried out in a flag and the
        // partial image is discarded.
        var declined = false

        let image = PixelOps.drawImage(size: frame.size) { _ in
                for strip in strips where !declined {
                    // SCHEDULER.md rule 3: a touch outranks later work — a bake waits here, between
                    // strips. An answer composited through this path is never held. Parked holding the
                    // frame while an answer waits for room, it gives the frame back (rule 5).
                    if JobClass.current == .later, !Scheduler.shared.parkWhileOutranked() { declined = true; break }
                    // Rule 4: a bake made stale while it waited stops here (`FrameBaker.cancelStaleBake`).
                    if JobContext.current?.token.isCancelled == true { declined = true; break }
                    autoreleasepool {
                        guard let composited = ChunkedCompositor.composite(recipe.windowed(to: strip.buffer),
                                                                           budgetBytes: budgetBytes),
                              draw(composited, of: strip) else {
                            declined = true
                            return
                        }
                    }
                }
                if !declined, let finishing, !finishing() { declined = true }
                return !declined
            }
        return declined ? nil : image?.cgImage
    }

    /// A strip's composite, drawn over its core in the frame being drawn. **The apron is context, never
    /// output**: it is composited so the core's kernels have real pixels to read, and then thrown away —
    /// cropped in the strip's own coordinates, which is the core offset by the buffer's origin.
    private static func draw(_ composited: CGImage, of strip: PlannedStrip) -> Bool {
        let inset = CGRect(x: 0, y: strip.core.minY - strip.buffer.minY,
                           width: strip.core.width, height: strip.core.height)
        guard let core = crop(composited, to: inset) else { return false }
        UIImage(cgImage: core, scale: 1, orientation: .up).draw(in: strip.core, blendMode: .copy, alpha: 1)
        return true
    }

    /// `CGImage.cropping(to:)` with the rounding stated rather than inherited.
    ///
    /// Every rect here is whole pixels by construction — the frame is `RenderRequest.wholePixels`,
    /// the strip heights are integers and the apron is a count of rows — so this is exact. It is
    /// spelled out anyway because a crop that silently moved by half a pixel would show up as a
    /// one-row seam, which is precisely the failure that is easiest to read as "the apron is too
    /// short" and spend a day on.
    private static func crop(_ image: CGImage, to rect: CGRect) -> CGImage? {
        image.cropping(to: CGRect(x: rect.origin.x.rounded(), y: rect.origin.y.rounded(),
                                  width: rect.width.rounded(), height: rect.height.rounded()))
    }
}
