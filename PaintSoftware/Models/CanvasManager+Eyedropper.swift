import SwiftUI
import UIKit

// MARK: - Eyedropper (tap the canvas, take the colour under the tap)
//
// The tool the owner asked for on 2026-08-17: not a swatch that opens a picker, but a tool you
// select and then tap the canvas with. Its pure halves — which pixel a point names, and what colour
// a byte buffer holds there — live in `Engine/Eyedropper.swift`; this file is the three steps that
// need the document, split at the two thread boundaries the work actually has.

/// **What one pick reads, frozen on the main actor** — recipes tried in order, and the first that holds
/// a colour at the point answers. One recipe for the composite and for a recolour pair's `from` end;
/// one per visible pixel layer, topmost first, for `Eyedropper.Mode.layer`
/// (`CanvasManager.objectRecipes(under:in:)`). A value, so the composites it asks for can run off the
/// main thread against a document the artist is free to keep editing.
struct EyedropperProbe {
    let recipes: [FrameRecipe]
}

extension CanvasManager {

    /// **Where a pick lands.** The sidebar's eyedropper fills the brush swatch; the recolour panel's
    /// fills one end of one of its pairs (TODO (60)). Everything about the *tool* — arming it, the
    /// tap, the off-main-thread composite, the revert once the touch is up — is shared; what differs
    /// is the buffer sampled and the field written, and both are decided by this value.
    enum EyedropperDestination: Equatable {
        /// `brushColor`, sampled from the composite the artist is looking at.
        case brushColor
        case maskColour(target: MaskSource, index: Int)
        /// One end of `entry` on `target`'s recolour. **The `from` end samples what is UNDER the
        /// effect** — see `eyedropperProbe(for:atCanvasPoint:)` — because the picture on screen may already carry an
        /// earlier entry's replacement, and a mapping whose source no longer exists once the artist's
        /// own list is applied does nothing and cannot say why. The `to` end samples the screen.
        case recolorEntry(target: KeyframeTarget, index: Int, end: RecolorEnd)

        /// Which end of a recolour pair a pick fills.
        enum RecolorEnd: Equatable { case from, to }

        /// Whether this is a recolour pair's `from` end — the one pick that reads what is UNDER an
        /// effect, in either mode, because that is the colour the mapping has to name.
        var readsUnderTheEffect: Bool {
            if case .recolorEntry(_, _, .from) = self { return true }
            return false
        }

        /// **Whether the pick is being made *for* an open panel**, which is what decides that the
        /// canvas tap must not close it. A pick for the brush is momentary and the Select-panel
        /// exception in `DrawingView` is the whole story there; a pick for a recolour pair is one of
        /// several the artist is about to make from the same panel, and closing it on every one would
        /// cost a trip back into the layer options per colour.
        var picksIntoAnOpenPanel: Bool {
            switch self {
            case .brushColor: return false
            case .recolorEntry, .maskColour: return true
            }
        }
    }

    /// Selects the eyedropper for the brush swatch, remembering what to come back to.
    ///
    /// **Any in-progress move, shape or fill bakes first**, as switching tools from the top toolbar does
    /// — the eyedropper reads the canvas, and a still-adjustable fill sitting in its own transient tier
    /// is content the artist can see and would reasonably expect to pick from. **And only that**:
    /// `commitEditsInFlight`, not `commitAllInteractiveState`, because arming the eyedropper
    /// interrupts the tool beneath it rather than replacing it, and a Freehand lasso the artist has
    /// begun is still open when the pick hands the canvas back (TODO (187)).
    ///
    /// **Not `.eyedropper` itself**, if that is somehow already current: the memory has to survive a
    /// second tap on the sidebar button, or a double-tap would strand the artist in the tool with
    /// "previous" pointing at the tool they are already in.
    func selectEyedropper() {
        guard commitEditsInFlight() else { return }
        selectEyedropper(for: .brushColor)
    }

    /// Selects the eyedropper for `destination`. The one entry point; the sidebar's is the
    /// `.brushColor` spelling of it.
    ///
    /// Re-arming for a *different* destination while already in the tool retargets the pick and
    /// keeps the original "previous tool", so tapping the from-eyedropper and then the to-eyedropper
    /// before touching the canvas fills `to`, and the tool still hands back to what the artist was
    /// doing before either tap.
    func selectEyedropper(for destination: EyedropperDestination) {
        eyedropperDestination = destination
        enterMomentaryTool(.eyedropper)
    }

    /// Leaves the eyedropper for whatever was selected before it, defaulting to the pen if nothing
    /// was recorded. See `Tool.eyedropper` for why picking reverts at all — **for every
    /// destination**: a recolour pick returns to the *panel*, which is a matter of the panel staying
    /// open (`DrawingView`'s `interactionBegan` exception), not of the tool staying armed. Left
    /// armed, the artist's next canvas touch would re-pick into the same swatch instead of drawing.
    func leaveEyedropper() {
        leaveMomentaryTool()
        eyedropperDestination = .brushColor
    }

    // MARK: - The three steps

    /// Step 1, on the main actor: what the pick will read — by default the composite the artist is
    /// looking at — captured as a value. The rest of this note is about that composite; which picture a
    /// pick reads at all is `eyedropperProbe(for:atCanvasPoint:)`'s.
    ///
    /// **`includeBackground: true` is the whole "what does the artist see" decision in one argument.**
    /// Sampling without the paper would make a tap on an unpainted patch of a white canvas return
    /// "nothing here" — the artist can plainly see white, and the tool would be telling them there is
    /// no colour there. Gated on `isCanvasBackgroundVisible` inside `makeRenderRequest`, so hiding the
    /// paper does make those pixels genuinely empty, which is correct: that is what the artist sees
    /// then too.
    ///
    /// **That argument is scoped to the artwork rect, and outside it the opposite is ruled.** This
    /// comment used to open by saying the paper is a real `UIView` behind the layer stack and so "part
    /// of the picture but not part of any layer". That stopped being true when EFFECT_BACKDROP §6
    /// shipped (`2a0379d`): the paper is a `RenderBackground` filled into the composite by both
    /// backends, and it is only the *disengaged* live-canvas path that still paints `paperView`.
    /// The consequence for this function is that **a tap in the padding margin now returns nothing**,
    /// because `RenderBackground.rect` insets to the artwork rect and `Eyedropper.color` guards
    /// `a > 0`. **RULED 2026-08-27 (EFFECT_BACKDROP §8 item 8): nothing to pick is correct.** The
    /// margin does not export, does not thumbnail and is not part of the picture — it is an on-screen
    /// affordance — so there is genuinely nothing there to sample and saying so is honest. It reads
    /// like a regression and is not, which is why it is written here rather than left to be
    /// rediscovered. **Nothing tests this in either direction.**
    ///
    /// `quality: .full` and `RenderSizing.native` — the default, and **this is now the only live
    /// consumer that takes it**. `renderResolution` is skipped here on purpose, so an artist running
    /// a reduced live preview still samples the true colour rather than a downscaled approximation
    /// of it. Nothing else is skipped: since RENDER.md §3.8 there is no size cap anywhere to skip,
    /// and a native composite too big for the budget is stripped rather than shrunk. The live mask resolve used to share that
    /// exemption by accident and no longer does (`RenderSizing.liveComposite`).
    ///
    /// The thumbnail's bounding box is likewise not passed here, and must not be: a sampled colour is
    /// the artist's answer to "what colour is *that* pixel", and a reduced composite would blend the
    /// neighbours into it.
    ///
    /// **A recipe rather than a request, since RENDER.md stage 3.** The two halves this file is split
    /// at are exactly `FrameRecipe`'s: minting is O(layers) on the main actor and touches no pixel,
    /// and the flatten moves to `sampledColor` with the composite it feeds. So the main-thread cost of
    /// a pick stops being proportional to canvas area, and the composite that follows is chunked under
    /// the same memory ceiling everything else is.
    @MainActor
    func eyedropperProbe(atCanvasPoint point: CGPoint) -> EyedropperProbe? {
        eyedropperProbe(for: eyedropperDestination, atCanvasPoint: point)
    }

    /// Step 1 for a stated destination — `eyedropperProbe(atCanvasPoint:)` reads the armed one.
    ///
    /// **Which picture a pick reads is the destination's and the document's mode, decided here once.**
    ///
    /// - **A recolour pair's `from` end samples what is UNDER the effect** (TODO (60)), in either mode.
    ///   A recolour layer grades the layers below it, so the composite the artist is looking at may
    ///   already carry an earlier entry's replacement. Sampling that assigns a mapping whose source no
    ///   longer exists once their own list is applied — the entry does nothing, or chains off another
    ///   entry unpredictably, and neither failure says why. So the `from` end composites
    ///   **everything beneath the recolour node, with the recolour not applied**:
    ///   - For a value layer that is `split(atLeaf:).below` — the same cut the compositor's own `.ink`
    ///     sub-walk uses (`CoreGraphicsCompositor.gradedInkOverPaper`) — **with the paper**, because
    ///     the recolour's input is `.backdrop` and `accumulator == paper ⊕ split(atLeaf:).below` is
    ///     exactly the buffer the kernel is handed. So a from-colour picked off the paper matches the
    ///     paper, which is what the effect will then recolour.
    ///   - For a folder node it is the node's own assembled composite: its children over
    ///     **transparency**, at opacity 1 with no mask and no grade, because a node's grade mixes in
    ///     place over what its inputs assembled and that buffer never had the paper in it.
    /// - **Everything else follows `Eyedropper.Mode`** — the brush and a recolour pair's `to` end
    ///   alike (the owner, 2026-10-01: *"Recolour's to eyedropper follows the same Layer/Canvas
    ///   switch"*). `.composite` is the picture the artist is looking at; `.layer` is the object under
    ///   the point, in the colour it was painted — see `objectRecipes(under:in:)`.
    ///
    /// Sampled at native size, one pixel, off the same striped composite every other pick uses.
    @MainActor
    func eyedropperProbe(for destination: EyedropperDestination,
                         atCanvasPoint point: CGPoint) -> EyedropperProbe? {
        guard let full = makeFrameRecipe(atFrame: currentFrame, quality: .full, includeBackground: true)
        else { return nil }
        // **One pixel is read, so one band is composited.** Every branch below names the picture it
        // reads and `FrameRecipe.windowed(aroundRow:)` cuts it to the rows that decide that pixel —
        // not the frame, which on a canvas the budget already strips is the costliest thing a one-pixel
        // answer could ask for. Off the canvas there is no row and no recipe: "nothing to pick".
        guard let pixel = Eyedropper.pixel(at: point, canvasSize: full.canvasSize) else {
            return EyedropperProbe(recipes: [])
        }
        func banded(_ recipes: [FrameRecipe]) -> EyedropperProbe {
            EyedropperProbe(recipes: recipes.map { $0.windowed(aroundRow: pixel.y) })
        }
        if case .maskColour(let target, _) = destination {
            let mask = alphaMask(for: target) ?? AlphaMask()
            // Exactly the source subtrees used by the resolver, including hidden sources. Read one
            // source at a time, so overlap does not invent a mixed colour no source contains.
            return banded(mask.sources.reversed().compactMap { source in
                guard let stack = full.maskStacks[source] else { return nil }
                return FrameRecipe(tree: stack, leaves: full.leaves, maskStacks: full.maskStacks,
                                   frame: full.frame, canvasSize: full.canvasSize,
                                   background: nil, quality: full.quality)
            })
        }
        guard case .recolorEntry(let target, _, .from) = destination else {
            return banded(eyedropperMode == .layer ? Self.objectRecipes(under: point, in: full) : [full])
        }

        switch target {
        case .layer(let id):
            guard let index = layers.firstIndex(where: { $0.id == id }),
                  let below = full.tree.split(atLeaf: index)?.below else { return nil }
            return banded([FrameRecipe(
                tree: below, leaves: full.leaves, maskStacks: full.maskStacks,
                frame: full.frame, canvasSize: full.canvasSize,
                background: full.background, quality: full.quality)])
        case .folder(let id):
            guard let node = RenderNode.find(id, in: full.tree),
                  case .node(let op, let inputs) = node.content else { return nil }
            let ungraded = RenderNode(id: node.id, content: .node(op: op, inputs: inputs),
                                      opacity: 1, isVisible: true, blendMode: .normal,
                                      isIsolated: node.isIsolated, masks: [], effect: nil)
            return banded([FrameRecipe(
                tree: [ungraded], leaves: full.leaves, maskStacks: full.maskStacks,
                frame: full.frame, canvasSize: full.canvasSize,
                background: nil, quality: full.quality)])
        }
    }

    /// **The objects under a point, topmost first, each as its own layer's pixels** — what a pick reads
    /// in `Eyedropper.Mode.layer` (TODO (119), and its follow-up: the owner meant the layer *the
    /// picked object* is in, whichever layer is selected).
    ///
    /// One recipe per candidate and the first that holds a colour answers, because "the topmost
    /// content under the point" is a question about each layer alone: a composite of the stack mixes a
    /// soft or anti-aliased edge into whatever is beneath it, and the colour that was painted is not
    /// that mixture.
    ///
    /// **Each recipe is the cut TODO (60)'s `from` end makes for a node, taken for a leaf**:
    /// `RenderNode.asInkLeaf(forOwnMask: true)` — opacity 1, blend mode Normal, no masks, no effect —
    /// alone in its tree with no paper. So nothing above it reaches it (an adjustment layer, a Multiply
    /// layer, a folder's grade), and none of its own layer's blend, effect, opacity or clip changes
    /// what it reads — the colour is the artist's paint, not what a 30% layer or a mask made of it.
    ///
    /// **What counts as an object, and the order, are decisions and are written here:**
    ///
    /// - **Only a layer that holds pixels and does not grade with them** (`LeafSnapshot.Content.cel`,
    ///   no `effect`). A flat-colour value layer, an effect layer and a transformation layer hold none;
    ///   a vector layer in effect mode holds ink, but only as the mask its grade acts through. They are
    ///   what grades, tints and moves the objects, which is the *"effect or blend mode on top"* the
    ///   owner wants a pick to see through. A flat colour is still there to take in `.composite`.
    /// - **Only what is visible**: a layer with its eye off, or inside a folder with its eye off, is not
    ///   under the point (`RenderNode.visibleLeavesTopmostFirst`). A layer at 0% opacity is, because
    ///   its opacity is one of the things that stand aside.
    /// - **Topmost is the painter's order, folders included** — the order the compositor draws, read
    ///   from the top — not the selected layer's and not the layer panel's row index.
    /// - **Where it is shown.** The leaf snapshots carry a layer's pose, so an object a transformation
    ///   layer above it has moved is found where the artist sees it, not where it is stored.
    ///
    /// **Whole-frame recipes**: `eyedropperProbe(for:atCanvasPoint:)` cuts every pick to its band
    /// (`FrameRecipe.windowed(aroundRow:)`), and a probe per candidate layer over a whole canvas would
    /// be a full composite for every layer the point misses. Empty when the point is off the canvas.
    static func objectRecipes(under point: CGPoint, in full: FrameRecipe) -> [FrameRecipe] {
        guard Eyedropper.pixel(at: point, canvasSize: full.canvasSize) != nil else { return [] }
        return full.tree.visibleLeavesTopmostFirst.compactMap { node in
            guard node.effect == nil, case .leaf(let index) = node.content,
                  full.leaves.indices.contains(index), case .cel? = full.leaves[index]?.content
            else { return nil }
            return FrameRecipe(tree: [node.asInkLeaf(forOwnMask: true)], leaves: full.leaves,
                               maskStacks: full.maskStacks, frame: full.frame,
                               canvasSize: full.canvasSize, background: nil, quality: full.quality)
        }
    }

    /// Step 2, pure and safe from any thread — the same contract `Compositor.composite` states, and
    /// the reason the gesture can do this off the main thread while the test does it inline.
    ///
    /// The probe's recipes are tried in order and the first that holds a colour at the point answers;
    /// none answering is "nothing to pick".
    static func sampledColor(from probe: EyedropperProbe, atCanvasPoint point: CGPoint) -> Color? {
        for recipe in probe.recipes {
            if let color = sampledColor(from: recipe, atCanvasPoint: point) { return color }
        }
        return nil
    }

    /// One recipe's colour at `point`, which is in canvas space, top-left origin — what
    /// `location(in: container)` returns (see `Eyedropper`'s note on why there is no zoom arithmetic
    /// anywhere in this feature). **A windowed recipe is read at the point's place inside its window**:
    /// a one-row band's buffer starts at `window.origin`, not at the canvas's corner.
    ///
    /// **The point is mapped into the composited image's own grid rather than assumed equal to it.**
    /// Today they are equal for *this* caller — `eyedropperRequest` takes `RenderSizing.native` — so
    /// the two lines are a no-op. They are here because the failure they prevent is silent: were a
    /// scale ever applied upstream, an unmapped point would sample a real pixel at the wrong place,
    /// and a wrong colour looks exactly like a right one. Two of `RenderSizing`'s three cases do apply
    /// one, which makes that a live capability of the builder rather than a speculation about one;
    /// this function is correct either way because it maps.
    ///
    /// Nil means "nothing to pick": off the canvas, or a fully transparent pixel. `Eyedropper` decides
    /// which; this only carries the answer.
    private static func sampledColor(from recipe: FrameRecipe, atCanvasPoint point: CGPoint) -> Color? {
        let canvasSize = recipe.canvasSize
        guard canvasSize.width > 0, canvasSize.height > 0,
              let image = recipe.composite(),
              image.width > 0, image.height > 0 else { return nil }

        let imageSize = CGSize(width: image.width, height: image.height)
        let origin = recipe.window?.origin ?? .zero
        let mapped = CGPoint(x: (point.x - origin.x) * imageSize.width / canvasSize.width,
                             y: (point.y - origin.y) * imageSize.height / canvasSize.height)
        // **The one pixel under the point is what is read** (`PictureSource`), in
        // `CoreGraphicsCompositor`'s byte layout, even when the image came back from the Metal backend:
        // this is the app's one spelling of "redraw into device RGB, premultiplied last, row 0 at the
        // top", already shared with `MaskResolver` for that reason. Redrawing rather than reading the
        // `CGImage`'s own backing store is what makes the byte layout knowable — a
        // `UIGraphicsImageRenderer` image may arrive in a different component order, depth or range, and
        // `Eyedropper.color` would read it as a different colour.
        guard let pixel = Eyedropper.pixel(at: mapped, canvasSize: imageSize),
              let bytes = ImagePictureSource(image).premultipliedBytes(PixelRect(x: pixel.x, y: pixel.y, width: 1, height: 1)),
              let sample = Eyedropper.color(inPremultipliedRGBA: bytes, width: 1, height: 1, x: 0, y: 0)
        else { return nil }

        // **Opaque, and the sampled alpha is deliberately dropped.** The rail this tool sits on
        // already carries an Opacity slider, and `Color.resolvedUIColor(opacity:)` multiplies
        // `brushColor`'s own alpha by `brushOpacity` on every stroke — so carrying the sample's alpha
        // into the colour would give the artist two opacities in series and a brush that paints
        // fainter than the pixel it was taken from. The colour is the colour; how much of it to lay
        // down stays the slider's business.
        return Color(.sRGB, red: sample.r, green: sample.g, blue: sample.b, opacity: 1)
    }

    /// Step 3, on the main actor: apply the pick, or report that there was nothing to pick.
    ///
    /// **Reverts to the previous tool either way**, including on a miss. A tap that found nothing is
    /// still the artist having taken their one shot at picking; leaving them in the eyedropper so the
    /// *next* tap can also do nothing is not a kindness, and the notice already explains what
    /// happened. Returns whether a colour was taken, so callers (and tests) can tell the two apart.
    ///
    /// **`revertTool: false` hands the revert to the caller, and the live gesture is the one caller
    /// that needs it.** The colour and the tool change at different moments for a reason: the
    /// composite runs off the main thread, so the pick lands *while the picking touch is very often
    /// still down*, and reverting there puts a painting tool back under a finger that is already on
    /// the glass. `reconcileLayers` re-enables the active layer's host on the very next SwiftUI pass
    /// (`Tool.paintsOnCanvas`), so a second contact — a palm, a steadying finger — would hit-test
    /// into a live stroke view mid-pick and paint. That is the owner's bug arriving through a second
    /// door, and `CanvasView.handleEyedropperPress` closes it by holding the revert until the
    /// recognizer reports the touch gone. The colour is applied immediately either way: the rail's
    /// swatch updating the instant the pick resolves is the feedback that it worked.
    @MainActor
    @discardableResult
    func applyEyedropperResult(_ picked: Color?, revertTool: Bool = true) -> Bool {
        defer { if revertTool { leaveEyedropper() } }
        guard let picked else {
            raise(eyedropperMode == .layer && !eyedropperDestination.readsUnderTheEffect
                  ? .nothingPaintedThere : .nothingToPick)
            return false
        }
        switch eyedropperDestination {
        case .brushColor:
            brushColor = picked
            ActionRecorder.ifRecording { $0.model("brushColor", picked.hexString) }
            return true
        case .maskColour(let target, let index):
            guard var mask = alphaMask(for: target), mask.colours.indices.contains(index) else {
                raise(.nothingToPick)
                return false
            }
            mask.colours[index].from = picked.codable
            withMaskSessionUndo { setAlphaMask(mask, for: target) }
            return true
        case .recolorEntry(let target, let index, let end):
            return setRecolorEntryColor(of: target, index: index, end: end, to: picked)
        }
    }

    /// Writes a picked colour into one end of one recolour pair — **one undo step**, through the
    /// same `setStoredEffect` the settings bar's other rows write through. False if the target no
    /// longer holds a recolour or the entry is gone (the artist removed it while the pick was in
    /// flight), which is reported the way a miss is: nothing was assigned.
    @MainActor
    @discardableResult
    func setRecolorEntryColor(of target: KeyframeTarget, index: Int,
                              end: EyedropperDestination.RecolorEnd, to picked: Color) -> Bool {
        guard case .recolor(var recolor)? = storedEffect(of: target),
              recolor.entries.indices.contains(index) else {
            raise(.nothingToPick)
            return false
        }
        let components = picked.rgbaComponents
        let colour = CodableColor(red: components.r, green: components.g, blue: components.b, alpha: 1)
        switch end {
        case .from: recolor.entries[index].from = colour
        case .to:   recolor.entries[index].to = colour
        }
        setStoredEffect(of: target, to: .recolor(recolor))
        ActionRecorder.ifRecording { $0.model("recolorEntry.\(index).\(end)", picked.hexString) }
        return true
    }

    /// The three steps in a row, synchronously. **The gesture does not call this** — see
    /// `CanvasView.handleEyedropperPress`, which splits it across a queue hop so a 4K canvas does not
    /// composite the whole stack on the main thread mid-tap. This exists so a headless test can drive
    /// exactly the same three functions in one line without an expectation.
    @MainActor
    @discardableResult
    func pickColor(atCanvasPoint point: CGPoint) -> Bool {
        guard let probe = eyedropperProbe(atCanvasPoint: point) else {
            leaveEyedropper()
            return false
        }
        return applyEyedropperResult(Self.sampledColor(from: probe, atCanvasPoint: point))
    }
}
