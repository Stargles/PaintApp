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
/// **Erasers and colour, in one order.** Both keys' elements are drawn in one order that keeps each
/// key's own (`InbetweenSpan.drawOrder`): what is one object in both keys — a held or still element, a
/// line drawn as one stroke matched only to its partner — has one place in it, so a line stays under
/// both keys' eraser strokes drawn after it, and over both keys' colour drawn before it, on every
/// frame, whichever key's trace is showing. Between two such places key A's ink comes first and key
/// C's after. At `t = 1` the frame is key C exactly. Erasers ride the lines they lie on and pair only
/// with erasers (`InbetweenSpan.eraserColour`).
///
/// ## Ink in neither key rides the span's motion (§4.3, §7 step 5)
///
/// An edit drawn at the in-between and a Reproject's own drawing are in neither key, so the engine
/// matched none of it. Each is stored as drawn, with the `t` it was born at — an edit at the `t` it was
/// drawn at (its visibility threshold), a Reproject's subject at key A, whose lines it is matched to —
/// and at any other `t` each element rides **rigidly with the matched sample nearest it**, from its
/// birth to `t`, through every span in between (`carried`, `Inbetween.ForeignCarrier`): the way the
/// engine carries key ink no match covers. At its birth it is exactly where it was drawn. No lattice
/// track, no inverse map, nothing stored but the ink. A drawing correction then moves its affected lines
/// before the wipe splits them into runs.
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
        var handover: StrokeHandover?
    }

    /// What to draw at one `t`: the in-between's one display list, with each element's strength, and
    /// the artist's own edits at the in-between, drawn over it at full strength (an `.erase` local edit
    /// reaches both keys' ink).
    struct Evaluation {
        /// Key A's elements then key C's (or a reprojection's subject), placed at `t`.
        var ink: [ShownInk]
        /// The artist's own edits at the in-between, carried from where they were drawn. Full strength.
        var localEdits: [VectorElement]
        /// The order `ink` is drawn in (`InbetweenSpan.drawOrder`); a reprojection's subject in its own.
        var order: [Int]

        init(ink: [ShownInk], localEdits: [VectorElement], order: [Int]? = nil) {
            self.ink = ink
            self.localEdits = localEdits
            self.order = order ?? Array(ink.indices)
        }

        /// The whole frame as ordinary elements — what is drawn and what Commit stores.
        var displayList: [VectorElement] { InterpolationEvaluator.displayList(ink, order: order) + localEdits }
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
                         spans: [InbetweenSpan?]? = nil,
                         guides: [[Inbetween.Guide]] = []) -> Evaluation? {
        guard recipe.isWellFormed else { return nil }
        let now = segment(of: recipe, at: t)
        func source(_ reference: InterpolationReference) -> [VectorElement] {
            reference.cels.flatMap { content($0) }
        }
        var built: [Int: InbetweenSpan] = [:]
        func span(_ index: Int) -> InbetweenSpan {
            if let spans, index < spans.count, let cached = spans[index] { return cached }
            if let made = built[index] { return made }
            let made = InbetweenSpan(keyA: source(recipe.references[index]),
                                     keyC: source(recipe.references[index + 1]),
                                     guides: index < guides.count ? guides[index] : [])
            built[index] = made
            return made
        }
        // One carrier per step, shared by every element that takes it (each carrier is two solves).
        var carriers: [CarryStep: Inbetween.ForeignCarrier?] = [:]
        func carried(_ element: VectorElement, bornAt birth: (index: Int, local: CGFloat)) -> VectorElement? {
            // Reference is in no picture the document keeps (`VectorElement.isReference`), on any frame.
            if case .stream = element { return nil }
            var element = element
            for step in carrySteps(from: birth, to: now) {
                let carrier: Inbetween.ForeignCarrier?
                if let memo = carriers[step] { carrier = memo } else {
                    carrier = span(step.segment).foreignCarrier(from: step.from, to: step.to)
                    carriers[step] = carrier
                }
                guard let carrier, let anchor = anchor(of: element) else { continue }
                guard let next = moved(element, by: carrier.motion(near: anchor)) else { return nil }
                element = next
            }
            return element
        }

        let shown: [ShownInk]
        var order: [Int]?
        if recipe.mode == .reproject {
            // Matched to key A's lines and riding their motion (§4.3): born at `t = 0`.
            shown = subject.compactMap { element in
                visible(element, at: t).flatMap { carried($0, bornAt: (0, 0)) }.map { ShownInk(element: $0, opacity: [1]) }
            }
        } else {
            shown = span(now.index).ink(at: now.local)
            order = span(now.index).drawOrder
        }
        // Weight 1 and no fade: a local edit is the artist's own content at this frame.
        let edits = recipe.localEdits.compactMap { edit -> VectorElement? in
            guard let visible = visible(edit.stroke, at: t) else { return nil }
            return carried(.stroke(visible), bornAt: segment(of: recipe, at: birth(of: edit.stroke)))
        }
        let evaluation = Evaluation(ink: shown, localEdits: edits, order: order)
        guard !recipe.correction.lines.isEmpty else { return evaluation }
        return DrawingCorrection.Frame(evaluation, segment: now.index,
            span: recipe.mode == .generate ? span(now.index) : nil).applying(recipe.correction)
    }

    // MARK: - Ink in neither key

    /// The `t` a local edit was born at: the `t` it was drawn at, which is its visibility threshold
    /// (`CanvasManager.recordLocalEdit`), or the earliest of its samples' thresholds; 0 for neither.
    static func birth(of stroke: VectorStroke) -> CGFloat {
        stroke.visibilityThreshold ?? stroke.sampleVisibilityThresholds?.values.min() ?? 0
    }

    /// One leg of foreign ink's ride: within one span, from one local `t` to another.
    struct CarryStep: Hashable {
        var segment: Int
        var from: CGFloat
        var to: CGFloat
    }

    /// The legs from `birth` to `now`, one per span crossed: within the birth span to its end, whole
    /// spans between, and into the span `now` is in. Each leg re-picks the nearest sample, in that
    /// span's lines, where the ink has got to. Empty at the ink's own birth.
    static func carrySteps(from birth: (index: Int, local: CGFloat),
                           to now: (index: Int, local: CGFloat)) -> [CarryStep] {
        var steps: [CarryStep] = []
        if birth.index == now.index {
            steps = [CarryStep(segment: now.index, from: birth.local, to: now.local)]
        } else if birth.index < now.index {
            steps.append(CarryStep(segment: birth.index, from: birth.local, to: 1))
            for k in (birth.index + 1)..<now.index { steps.append(CarryStep(segment: k, from: 0, to: 1)) }
            steps.append(CarryStep(segment: now.index, from: 0, to: now.local))
        } else {
            steps.append(CarryStep(segment: birth.index, from: birth.local, to: 0))
            for k in stride(from: birth.index - 1, to: now.index, by: -1) {
                steps.append(CarryStep(segment: k, from: 1, to: 0))
            }
            steps.append(CarryStep(segment: now.index, from: 1, to: now.local))
        }
        return steps.filter { $0.from != $0.to }
    }

    /// Where an element is, for picking the sample it rides: the centroid of the points that travel
    /// (`moved`), as the engine picks for a key stroke no match covers. Nil for what does not travel.
    private static func anchor(of element: VectorElement) -> CGPoint? {
        var points: [CGPoint] = []
        switch element {
        case .stroke(let stroke): points = stroke.samples.positions
        case .fill(let fill): _ = VectorGeometryMap.fill(fill) { points = $0; return $0 }
        case .image(let image): points = [image.transform.position]
        case .video, .text, .stream: return nil
        }
        return points.isEmpty ? nil : Inbetween.centroid(points)
    }

    /// `element` moved rigidly by `motion`, or nil for what no picture keeps.
    private static func moved(_ element: VectorElement, by motion: CGAffineTransform) -> VectorElement? {
        let map: ([CGPoint]) -> [CGPoint] = { $0.map { $0.applying(motion) } }
        switch element {
        case .stroke(let stroke):
            return .stroke(VectorGeometryMap.stroke(stroke, by: map))
        case .fill(let fill):
            return .fill(VectorGeometryMap.fill(fill, by: map))
        case .image(let image):
            return .image(moved(image, by: map))
        case .video, .text:
            // Passed through where drawn — a refusal, not an oversight. A video is not interpolatable
            // (VIDEO.md §4.2), and moving a text object's corners is the projective work `ADD_TEXT.md`
            // defers to stage 5.
            return element
        case .stream:
            // Reference is in no picture the document keeps (`VectorElement.isReference`).
            return nil
        }
    }

    /// `element` with its not-yet-visible samples removed (a stroke), or as it is (anything else).
    private static func visible(_ element: VectorElement, at t: CGFloat) -> VectorElement? {
        guard case .stroke(let stroke) = element else { return element }
        return visible(stroke, at: t).map { .stroke($0) }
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

    // MARK: - Moving one image

    /// A placed image, moved: only its centre travels (its turn is not applied to the bitmap). Moving
    /// the centre keeps it travelling with the motion, which is the part that shows. Worth revisiting
    /// if placed images turn out to matter inside an interpolated span.
    private static func moved(_ element: VectorImageElement, by map: ([CGPoint]) -> [CGPoint]) -> VectorImageElement {
        var result = element
        if let moved = map([element.transform.position]).first {
            result.transform.position = moved
        }
        return result
    }

    // MARK: - The display list

    /// Two complete traces of the same pen already placed by the motion solver.
    /// Walk the union of their arc-length samples once. Keeping both sets of corners
    /// makes the handover continuous even for sparse, unequally spaced points.
    struct StrokeHandover {
        let partner: Int
        let reversed: Bool
        let weight: CGFloat

        func samples(_ a: StrokeSamples, _ b: StrokeSamples) -> StrokeSamples {
            guard a.count > 1, b.count > 1 else { return a }
            let left = Inbetween.cumulativeArc(a.positions)
            let right = Inbetween.cumulativeArc(reversed ? Array(b.positions.reversed()) : b.positions)
            let l = left.last!, r = right.last!
            guard l > 0, r > 0 else { return a }

            func other(_ i: Int) -> VectorSample {
                guard reversed else { return b[i] }
                let j = b.count - 1 - i
                var sample = b[j]
                sample.deltaTime = i == 0 ? 0 : b[j + 1].deltaTime
                return sample
            }
            func mixed(_ p: VectorSample, _ q: VectorSample) -> VectorSample {
                var sample = VectorSample.lerp(p, q, weight)
                // Between two drawings these are independent time intervals.
                sample.deltaTime = p.deltaTime + (q.deltaTime - p.deltaTime) * weight
                return sample
            }
            // Build each channel once. Appending through the dynamic channel
            // subscript for every point copies arrays during a live Timing drag.
            var output = [VectorSample]()
            output.reserveCapacity(a.count + b.count)
            output.append(mixed(a[0], other(0)))
            var i = 1, j = 1, previous: CGFloat = 0
            while i < a.count && j < b.count {
                let u = left[i] / l, v = right[j] / r, next = min(u, v)
                if next > previous {
                    func sample(_ p: VectorSample, _ q: VectorSample, _ start: CGFloat, _ end: CGFloat) -> VectorSample {
                        var result = VectorSample.lerp(p, q, (next - start) / (end - start))
                        result.deltaTime = q.deltaTime * (next - previous) / (end - start)
                        return result
                    }
                    output.append(mixed(sample(a[i - 1], a[i], left[i - 1] / l, u),
                                        sample(other(j - 1), other(j), right[j - 1] / r, v)))
                }
                previous = next
                if u <= v { i += 1 }
                if v <= u { j += 1 }
            }
            var result = StrokeSamples(points: output.map(\.point))
            for channel in a.channels.union(b.channels).channels {
                result.setChannel(channel, to: output.map { $0[channel] })
            }
            return result
        }
    }

    /// Strengths as ordinary elements — the one place a per-sample opacity becomes something the
    /// renderer draws. A stroke at full strength passes through untouched (so the keys come back bit
    /// for bit), one at none is dropped, and one whose strength changes along it is cut into runs of
    /// equal strength (quantised to `opacityLevels`), each run joined to the next by one shared sample
    /// so the cut leaves no gap, carrying the run's strength as its opacity. Anything else carries one
    /// strength as its opacity; a placed image has none, so it shows from half strength up. An id the
    /// list already holds (key C copied from key A keeps its ids) or a run past the first gets a
    /// derived id, so the canvas never sees one id twice. `order` is the order `ink` is drawn in (an
    /// in-between's `InbetweenSpan.drawOrder`), the list's own when nil.
    static func displayList(_ ink: [ShownInk], order: [Int]? = nil) -> [VectorElement] {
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
        for index in order ?? Array(ink.indices) {
            let item = ink[index]
            if let handover = item.handover, var stroke = item.element.stroke,
               let other = ink[handover.partner].element.stroke {
                stroke.samples = handover.samples(stroke.samples, other.samples)
                add(.stroke(stroke), salt: 0)
                continue
            }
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
                       guides: [[Inbetween.Guide]] = [], resolution: CGFloat = 1) -> UIImage? {
        guard let evaluation = evaluate(recipe: recipe, at: t, content: content, subject: subject,
                                        spans: spans, guides: guides) else {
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
