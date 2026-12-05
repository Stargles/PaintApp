import UIKit
import CoreGraphics

/// Turns an `InterpolationRecipe` into pixels (TODO 40 step 3, docs/INTERPOLATION_V2.md §4).
///
/// ## One display list, with a strength per sample
///
/// A Generate in-between is **one** drawing: key A's strokes and key C's strokes ride the same matched
/// lines (`InbetweenSpan`, `Inbetween.Engine`), and each sample carries how strongly it shows — the
/// wipe that hands A's texture over to C's along each line (R1), the staggered fade of ink with no
/// partner (R2), held ink at full strength (R7). The old engine's two isolated sets cross-faded at
/// (1−t)/t are gone, and with them the double image they drew wherever the two fits disagreed (§1
/// cause 4). `displayList(_:)` turns the strengths into ordinary elements: a stroke at full strength
/// passes through, one at none is dropped, and a stroke whose strength changes along it (only inside
/// the wipe's seam or a fade) is cut into runs of equal strength.
///
/// **Erasers, in one list.** Key A's elements come first and key C's after, so an A eraser reaches
/// only A's ink, as it did. A C eraser also reaches A's ink beneath it, at its own strength, which is
/// C's side of the wipe: it bites once C's texture is showing there, and at `t = 1` the frame is key C
/// exactly. Erasers ride the lines they lie on and pair only with erasers (`InbetweenSpan.eraserColour`).
///
/// ## What still runs on a lattice, until step 5
///
/// Reprojection and local edits ride the recipe's one whole-frame lattice track (`recipe.lattices`,
/// one lattice per reference): a Reproject recipe registers it, a Generate recipe has none, so its
/// local edits stay where they were drawn. Step 5 of §7 re-bases local edits on the span's motion and
/// removes the track. Liquify is not allowed on an in-between (LIQUIFY.md §1).
///
/// No span is cached here: the caller passes the spans it holds (`InbetweenCache`) or the evaluator
/// builds the one it needs, synchronously, which is right for a test and wrong for the app's main thread.
enum InterpolationEvaluator {

    // MARK: - Inputs

    /// Resolves one of the recipe's references to the display list that cel holds.
    ///
    /// A closure rather than a reference to `CanvasManager`, so the evaluator stays testable without
    /// a document and cannot reach for state it has no business reading.
    typealias ContentProvider = (CelRef) -> [VectorElement]

    // MARK: - Output

    /// One element of an in-between and how strongly it shows: one opacity per sample for a stroke the
    /// engine placed, one value for the whole element otherwise. 1 is full strength, 0 not shown.
    struct ShownInk {
        var element: VectorElement
        var opacity: [CGFloat]
    }

    /// What to draw at one `t`: the in-between's one display list, with each element's strength, and
    /// the artist's own edits at the in-between, drawn over it at full strength (an `.erase` local edit
    /// reaches both keys' ink).
    struct Evaluation {
        /// Key A's elements then key C's (or a reprojection's subject), placed at `t`.
        var ink: [ShownInk]
        /// The artist's own edits at the in-between, warped from rest space. Full strength.
        var localEdits: [VectorElement]

        /// The whole frame as ordinary elements — what is drawn and what Commit stores.
        var displayList: [VectorElement] { InterpolationEvaluator.displayList(ink) + localEdits }
    }

    // MARK: - Evaluation

    /// Which pair of references `t` sits between, and where between them (uniform segments over the
    /// eased `t`: each of the `count − 1` gaps takes an equal share of `0…1`).
    static func segment(of recipe: InterpolationRecipe, at t: CGFloat) -> (index: Int, local: CGFloat) {
        let span = CGFloat(recipe.references.count - 1)
        let frameT = recipe.spacing.eased(t)
        let index = min(max(Int((frameT * span).rounded(.down)), 0), recipe.references.count - 2)
        return (index, min(max(frameT * span - CGFloat(index), 0), 1))
    }

    /// The display list for `recipe` at `t`, or nil when the recipe is not evaluable.
    ///
    /// `t` is the raw slider position, normalised across the **whole** reference span. It is a
    /// parameter rather than `recipe.t` so a scrub evaluates without mutating the document.
    ///
    /// `spans` are the recipe's segments' spans, one per gap between references, as the caller holds
    /// them; nil (or a nil entry) builds the one needed here, synchronously. `subject` is the target
    /// cel's own display list, read only in `.reproject`.
    static func evaluate(recipe: InterpolationRecipe,
                         at t: CGFloat,
                         content: ContentProvider,
                         subject: [VectorElement] = [],
                         spans: [InbetweenSpan?]? = nil) -> Evaluation? {
        guard recipe.isWellFormed else { return nil }
        let (index, local) = segment(of: recipe, at: t)
        let warp = trackWarp(recipe.lattices, segment: index, local: local)

        let shown: [ShownInk]
        if recipe.mode == .reproject {
            shown = subject.compactMap { element in
                warped(element, at: t, by: warp).map { ShownInk(element: $0, opacity: [1]) }
            }
        } else {
            func source(_ reference: InterpolationReference) -> [VectorElement] {
                reference.cels.flatMap { content($0) }
            }
            let resolved: InbetweenSpan
            if let spans, index < spans.count, let cached = spans[index] { resolved = cached }
            else {
                resolved = InbetweenSpan(keyA: source(recipe.references[index]),
                                         keyC: source(recipe.references[index + 1]))
            }
            shown = resolved.ink(at: local)
        }
        // Weight 1 and no fade: a local edit is the artist's own content at this frame.
        let edits = recipe.localEdits.compactMap { edit -> VectorElement? in
            guard let visible = visible(edit.stroke, at: t) else { return nil }
            return .stroke(VectorGeometryMap.stroke(visible) { warp?.mapFromRest($0) ?? $0 })
        }
        return Evaluation(ink: shown, localEdits: edits)
    }

    /// The whole frame's lattice track at `local` within `segment`, or nil when the recipe has none.
    /// A topology mismatch has no meaningful in-between; `Interpolator.init` is failable for that
    /// reason and the honest fallback is "do not move", not an invented blend.
    private static func trackWarp(_ lattices: [Lattice], segment: Int, local: CGFloat) -> TrackWarp? {
        guard segment + 1 < lattices.count else { return nil }
        let from = lattices[segment], to = lattices[segment + 1]
        let current = ARAPInterpolation.Interpolator(from: from, to: to, options: ARAPInterpolation.Options())?
            .lattice(at: local) ?? from
        return TrackWarp(current: current)
    }

    // MARK: - Editing at an in-between

    /// Everything the document needs in order to store one stroke drawn *at* `t`.
    ///
    /// A plan rather than a mutation because the two halves live in different places — the geometry
    /// goes into the recipe's `localEdits` and the grown lattices back into its track — and only
    /// `CanvasManager` may write either, inside one undo bracket.
    struct LocalEditPlan {
        /// The stroke's points, carried back to the track's rest space. This is what to store.
        var restPoints: [CGPoint]

        /// `recipe.lattices` grown by whole rings so the stroke falls inside, or **nil** when no
        /// growth was needed — the common case, and the nil tells the caller it has nothing to write.
        var grownLattices: [Lattice]?
    }

    /// Where a stroke drawn at `t` has to be stored, and whether the track had to grow to hold it.
    ///
    /// Nil for an empty stroke or a recipe that cannot be evaluated — same "not yet" contract as
    /// `evaluate`. With no track (every Generate recipe) rest space and the frame coincide and the
    /// stroke stores verbatim.
    static func planLocalEdit(recipe: InterpolationRecipe, at t: CGFloat, points: [CGPoint],
                              maxRings: Int = 8) -> LocalEditPlan? {
        guard !points.isEmpty, recipe.isWellFormed else { return nil }
        let (segment, local) = segment(of: recipe, at: t)
        var lattices = recipe.lattices
        guard var warp = trackWarp(lattices, segment: segment, local: local) else {
            return LocalEditPlan(restPoints: points, grownLattices: nil)
        }
        // Grow a ring at a time and re-interpolate, rather than growing the interpolated lattice
        // directly: what ends up in the document is the *stored* track, and a ring added to each key's
        // lattice is not quite a ring added to their in-between.
        var rings = 0
        while rings < max(0, maxRings), !warp.current.embedInCurrent(points).allInside() {
            lattices = lattices.map { $0.addingRing() }
            guard let grown = trackWarp(lattices, segment: segment, local: local) else { break }
            warp = grown
            rings += 1
        }
        return LocalEditPlan(restPoints: warp.mapToRest(points), grownLattices: rings > 0 ? lattices : nil)
    }

    // MARK: - Warping by the track

    /// The track's lattice at this `t` — content stored in its rest space (a local edit, a reprojected
    /// cel) is warped by it.
    private struct TrackWarp {
        let current: Lattice

        func mapFromRest(_ points: [CGPoint]) -> [CGPoint] {
            current.warp(current.embedInRest(points))
        }

        /// The exact inverse of `mapFromRest`: where content sitting at the in-between *now* has to
        /// be stored so that re-warping puts it back here (`embedInCurrent` solves the same bilinear
        /// cell coordinates `embedInRest` assigns).
        func mapToRest(_ points: [CGPoint]) -> [CGPoint] {
            current.warpToRest(current.embedInCurrent(points))
        }
    }

    private static func warped(_ element: VectorElement, at t: CGFloat, by warp: TrackWarp?) -> VectorElement? {
        switch element {
        case .stroke(let stroke):
            guard let visible = visible(stroke, at: t) else { return nil }
            return .stroke(VectorGeometryMap.stroke(visible) { warp?.mapFromRest($0) ?? $0 })
        case .fill(let fill):
            return .fill(warped(fill) { warp?.mapFromRest($0) ?? $0 })
        case .image(let image):
            return .image(warped(image) { warp?.mapFromRest($0) ?? $0 })
        case .video, .text:
            // Passed through unwarped — a refusal, not an oversight. A video is not interpolatable
            // (VIDEO.md §4.2), and a text object's corners through a lattice is the projective work
            // `ADD_TEXT.md` defers to stage 5.
            return element
        case .stream:
            // Reference is in no picture the document keeps (`VectorElement.isReference`).
            return nil
        }
    }

    // MARK: - Visibility

    /// `stroke` with every sample that is not yet visible at `t` removed, or nil if none survive.
    ///
    /// The rule is one rule: a sample is visible when `t >= τ`, where τ is its own entry in
    /// `sampleVisibilityThresholds`, or the whole-stroke `visibilityThreshold`, or — for the
    /// overwhelmingly common stroke that carries neither — always. That subsumes the whole-stroke
    /// gate: if every sample falls back to a τ above `t`, nothing survives and the stroke is dropped.
    ///
    /// Note that content which exists at one keyframe and not the other needs **no** threshold. It
    /// lives in one set only, and that set's weight fades it. τ is for edits drawn at the in-between,
    /// which is why the comparison is one-sided.
    ///
    /// Surviving samples are re-joined in order, so a stroke whose visible samples are not contiguous
    /// shortcuts straight across the gap. Thresholds are expected to be monotone along a stroke,
    /// which is what "vanishing progressively along its length" means; a non-monotone set is not
    /// something any producer here creates.
    private static func visible(_ stroke: VectorStroke, at t: CGFloat) -> VectorStroke? {
        guard stroke.visibilityThreshold != nil || stroke.sampleVisibilityThresholds != nil else {
            return stroke
        }
        let perSample = stroke.sampleVisibilityThresholds ?? [:]
        let kept = stroke.samples.indices.filter { index in
            guard let threshold = perSample[index] ?? stroke.visibilityThreshold else { return true }
            return t >= threshold
        }
        guard !kept.isEmpty else { return nil }

        var trimmed = stroke
        trimmed.visibilityThreshold = nil
        trimmed.sampleVisibilityThresholds = nil
        guard kept.count < stroke.samples.count else { return trimmed }

        trimmed.samples = stroke.samples.replacingSamples(kept.map { stroke.samples[$0] })
        if var placement = trimmed.placement {
            placement.source = placement.source.remapped(onto: kept.map { CGFloat($0) })
            trimmed.placement = placement
        }
        // A piece's `parameters` are aligned with its own samples, so they trim at the same indices.
        // The parent walk in `lattice.samples` is untouched — trimming narrows the piece's `range`,
        // which is exactly the effect wanted: fewer of the parent's dabs are drawn.
        if var lattice = trimmed.lattice, lattice.parameters.count == stroke.samples.count {
            lattice.parameters = kept.map { lattice.parameters[$0] }
            trimmed.lattice = lattice
        }
        return trimmed
    }

    // MARK: - Warping one element

    /// A fill warped by the track's lattice.
    ///
    /// Warps the Bézier's control points directly — a warped Bézier is not the Bézier through the
    /// warped control points, but at the lattice scales this feature uses the difference is far below
    /// a pixel, and subdividing every curve to fix it would cost more than the entire warp.
    ///
    /// A gradient fill's two points go through the lattice with the path, so the ramp follows the
    /// shape it fills.
    ///
    /// The id is carried across (`reshaped` keeps everything that is not geometry). Nothing in
    /// rendering reads a fill's id, but keeping it stable is what lets a future matcher recognise the
    /// same fill at two keyframes (e.g. to lerp colour between corresponded fills).
    private static func warped(_ fill: VectorFillElement,
                               by map: ([CGPoint]) -> [CGPoint]) -> VectorFillElement {
        VectorGeometryMap.fill(fill, by: map)
    }

    /// A placed image, moved.
    ///
    /// Only its centre travels: the payload is a bitmap drawn through one affine transform, so it
    /// cannot follow a lattice's local deformation without a mesh draw. Moving the centre keeps it
    /// travelling with the motion, which is the part that shows; leaving it behind while the drawing
    /// around it moved would be the visible failure. Worth revisiting if placed images turn out to
    /// matter inside an interpolated span.
    private static func warped(_ element: VectorImageElement, by map: ([CGPoint]) -> [CGPoint]) -> VectorImageElement {
        var result = element
        if let moved = map([element.transform.position]).first {
            result.transform.position = moved
        }
        return result
    }

    // MARK: - The display list

    /// Strengths as ordinary elements — the one place a per-sample opacity becomes something the
    /// renderer draws. A stroke at full strength passes through untouched (so the keys come back bit
    /// for bit), one at none is dropped, and one whose strength changes along it is cut into runs of
    /// equal strength (quantised to `opacityLevels`), each run joined to the next by one shared sample
    /// so the cut leaves no gap, carrying the run's strength as its opacity. Anything else carries one
    /// strength as its opacity; a placed image has none, so it shows from half strength up. An id the
    /// list already holds (key C copied from key A keeps its ids) or a run past the first gets a
    /// derived id, so the canvas never sees one id twice.
    static func displayList(_ ink: [ShownInk]) -> [VectorElement] {
        var result: [VectorElement] = []
        result.reserveCapacity(ink.count)
        var seen = Set<UUID>()
        func add(_ element: VectorElement, salt: UInt16) {
            var element = element
            if !seen.insert(element.id).inserted || salt != 0 {
                element = element.withID(derivedID(element.id, salt: salt == 0 ? 0xFFFF : salt))
                seen.insert(element.id)
            }
            result.append(element)
        }
        for item in ink {
            guard case .stroke(let stroke) = item.element, item.opacity.count > 1,
                  item.opacity.count == stroke.samples.count else {
                if let element = faded(item.element, by: item.opacity.first ?? 1) { add(element, salt: 0) }
                continue
            }
            let levels = item.opacity.map { (min(max($0, 0), 1) * opacityLevels).rounded() }
            if levels.allSatisfy({ $0 == opacityLevels }) { add(item.element, salt: 0); continue }
            if levels.allSatisfy({ $0 == 0 }) { continue }
            var piece: UInt16 = 0
            var start = 0
            while start < levels.count {
                var end = start
                while end + 1 < levels.count, levels[end + 1] == levels[start] { end += 1 }
                if levels[start] > 0 {
                    let last = min(end + 1, levels.count - 1)
                    var run = stroke
                    run.samples = stroke.samples.replacingSamples((start...last).map { stroke.samples[$0] })
                    if var placement = run.placement {
                        placement.source = placement.source.remapped(onto: (start...last).map { CGFloat($0) })
                        run.placement = placement
                    }
                    run.sampleVisibilityThresholds = nil
                    run.opacity *= Double(levels[start] / opacityLevels)
                    add(.stroke(run), salt: piece)
                    piece += 1
                }
                start = end + 1
            }
        }
        return result
    }

    /// How finely a stroke's strength along its length is drawn: a stroke is cut where its strength
    /// crosses a sixteenth.
    static let opacityLevels: CGFloat = 16

    /// A stable id for a run of a cut stroke (or a repeated id): the same element and salt give the
    /// same id on every evaluation, so a frame's elements keep their ids from one scrub tick to the next.
    static func derivedID(_ id: UUID, salt: UInt16) -> UUID {
        var bytes = id.uuid
        bytes.13 ^= 0xA5
        bytes.14 ^= UInt8(salt >> 8)
        bytes.15 ^= UInt8(salt & 0xFF)
        return UUID(uuid: bytes)
    }

    /// One element carrying `weight` as its own opacity, or nil when it does not show. Both guards
    /// are what make the keys exact: at 0 nothing, at 1 the element untouched rather than multiplied
    /// by a 1.0.
    private static func faded(_ element: VectorElement, by weight: CGFloat) -> VectorElement? {
        guard weight > 0 else { return nil }
        guard weight < 1 else { return element }
        switch element {
        case .stroke(var stroke):
            stroke.opacity *= Double(weight)
            return .stroke(stroke)
        case .fill(var fill):
            fill.opacity *= Double(weight)
            return .fill(fill)
        case .text(var text):
            // Text has an opacity to fade: a scalar on the recipe, folded into the glyph colour.
            text.recipe.opacity *= Double(weight)
            return .text(text)
        case .image, .video, .stream:
            // No opacity to scale: shown from half strength up, so it is in one key's frames or the other's.
            return weight >= 0.5 ? element : nil
        }
    }

    // MARK: - Compositing

    /// The frame drawn: the one display list, local edits last, in one render.
    static func composite(_ evaluation: Evaluation, size: CGSize,
                          quality: RenderQuality = .full, resolution: CGFloat = 1) -> UIImage? {
        VectorCanvas(size: size, elements: evaluation.displayList).render(quality: quality, resolution: resolution)
    }

    // MARK: - Commit

    /// The single display list that **replaces** an evaluation when the artist commits it: the frame
    /// exactly as drawn (`displayList`). At `t = 0` and `t = 1` it is the key's own elements, bit for
    /// bit; at an interior `t` a stroke inside the wipe's seam is stored as its runs.
    static func flattened(_ evaluation: Evaluation) -> [VectorElement] {
        evaluation.displayList
    }

    /// Evaluate and composite in one call. Nil for a recipe that is not evaluable, same contract as
    /// `evaluate`.
    static func render(recipe: InterpolationRecipe, at t: CGFloat, size: CGSize,
                       content: ContentProvider, subject: [VectorElement] = [],
                       quality: RenderQuality = .full, spans: [InbetweenSpan?]? = nil,
                       resolution: CGFloat = 1) -> UIImage? {
        guard let evaluation = evaluate(recipe: recipe, at: t, content: content, subject: subject,
                                        spans: spans) else {
            return nil
        }
        return composite(evaluation, size: size, quality: quality, resolution: resolution)
    }
}

extension VectorElement {
    /// The same element under another id — a run of a cut stroke, or key C's copy of an id key A holds.
    func withID(_ id: UUID) -> VectorElement {
        switch self {
        case .stroke(var e): e.id = id; return .stroke(e)
        case .fill(var e): e.id = id; return .fill(e)
        case .image(var e): e.id = id; return .image(e)
        case .text(var e): e.id = id; return .text(e)
        case .video(var e): e.id = id; return .video(e)
        case .stream(var e): e.id = id; return .stream(e)
        }
    }
}
