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
/// ## What still runs on lattices, until steps 4–5
///
/// Reprojection, local edits and Liquify at an in-between still read `recipe.groups`' lattices; a
/// Generate recipe no longer has any, so its local edits stay where they were drawn. Steps 4–5 of §7
/// remove the groups and re-base the three on the span's motion.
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

    struct Options {
        var arap = ARAPInterpolation.Options()

        /// Motion groups to leave out of the evaluation — solo/mute, for the lattice paths that still
        /// read groups (reprojection, local edits; step 4 removes both). A view filter, never document
        /// state.
        var hiddenGroups: Set<UUID> = []

        init() {}
    }

    // MARK: - Output

    /// One element of an in-between and how strongly it shows: one opacity per sample for a stroke the
    /// engine placed, one value for the whole element otherwise. 1 is full strength, 0 not shown.
    struct ShownInk {
        var element: VectorElement
        var opacity: [CGFloat]
        /// Which cel's ink it is, for a Liquify capture (`LiquifyDeformation.CaptureResolver`).
        var membership: LiquifyDeformation.Membership?

        init(element: VectorElement, opacity: [CGFloat], membership: LiquifyDeformation.Membership? = nil) {
            self.element = element
            self.opacity = opacity
            self.membership = membership
        }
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
    /// cel's own display list, read only in `.reproject`. `guides` are the old guide registry, read
    /// only by the lattice paths (step 4 removes them).
    static func evaluate(recipe: InterpolationRecipe,
                         at t: CGFloat,
                         content: ContentProvider,
                         subject: [VectorElement] = [],
                         guides: [GuideStroke] = [],
                         options: Options = Options(),
                         spans: [InbetweenSpan?]? = nil,
                         didApplyDeformation: ((Int, LiquifyField) -> Void)? = nil) -> Evaluation? {
        guard recipe.isWellFormed else { return nil }
        let (index, local) = segment(of: recipe, at: t)
        let span = CGFloat(recipe.references.count - 1)

        let warps = groupWarps(recipe: recipe, at: t, segment: index, span: span, guides: guides, options: options)
        let fallbackID = recipe.groups.first?.groupID
        let fallback = fallbackID.flatMap { warps[$0] }
        let packets = inkPackets(recipe: recipe, at: t, content: content, subject: subject)
        let members = (packets.forward + packets.backward + packets.local).map(\.membership)

        var shown: [ShownInk]
        if recipe.mode == .reproject {
            shown = packets.forward.compactMap { item in
                guard let element = warped([item.element], at: t, warps: warps,
                    fallback: fallback, fallbackID: fallbackID, options: options).first else { return nil }
                return ShownInk(element: element, opacity: [1], membership: item.membership)
            }
        } else {
            let keyA = packets.forward.map(\.element), keyC = packets.backward.map(\.element)
            let resolved: InbetweenSpan
            if let spans, index < spans.count, let cached = spans[index] { resolved = cached }
            else { resolved = InbetweenSpan(keyA: keyA, keyC: keyC) }
            shown = resolved.ink(at: local)
            // Each element's cel, for a Liquify capture: by position when the span was built from this
            // very content (always, in the app: the cache is keyed by the keys' versions).
            let sources = packets.forward + packets.backward
            if sources.count == shown.count {
                for i in shown.indices where sources[i].element.id == shown[i].element.id {
                    shown[i].membership = sources[i].membership
                }
            }
        }
        var localInk = recipe.localEdits.compactMap { edit -> ShownInk? in
            guard let element = warpedLocalEdits([edit], at: t, warps: warps, fallback: fallback,
                fallbackID: fallbackID, hidden: options.hiddenGroups).first else { return nil }
            return ShownInk(element: element, opacity: [1], membership: .init(id: .init(kind: .local, elementID: edit.id),
                groupID: logicalGroup(edit.groupID, recipe: recipe)))
        }
        // Stream one field through both collections; no scene-wide retained field cache.
        for (index, gesture) in recipe.deformations.enumerated() {
            let field = LiquifyField(gesture)
            let resolver = LiquifyDeformation.CaptureResolver(captures: gesture.captures, members: members)
            shown = deformedShown(shown, gesture: gesture, field: field, resolver: resolver, warps: warps, fallback: fallback)
            localInk = deformedShown(localInk, gesture: gesture, field: field, resolver: resolver, warps: warps, fallback: fallback)
            didApplyDeformation?(index, field)
        }
        return Evaluation(ink: shown, localEdits: localInk.map(\.element))
    }

    private struct Ink {
        var element: VectorElement
        var membership: LiquifyDeformation.Membership
    }
    private static func logicalGroup(_ tag: UUID?, recipe: InterpolationRecipe) -> UUID? {
        if let tag, recipe.groups.contains(where: { $0.groupID == tag }) { return tag }
        return recipe.groups.first?.groupID
    }
    /// Only the active source pair and this cel's own edits enter the occurrence registry.
    private static func inkPackets(recipe: InterpolationRecipe, at t: CGFloat, content: ContentProvider,
                                   subject: [VectorElement]) -> (forward: [Ink], backward: [Ink], local: [Ink]) {
        func packet(_ element: VectorElement, id: LiquifyDeformation.InkID, group: UUID? = nil) -> Ink {
            Ink(element: element, membership: .init(id: id,
                groupID: logicalGroup(group ?? element.stroke?.motionGroupID, recipe: recipe)))
        }
        let local = recipe.localEdits.map { packet(.stroke($0.stroke), id: .init(kind: .local, elementID: $0.id), group: $0.groupID) }
        if recipe.mode == .reproject {
            return (subject.map { packet($0, id: .init(kind: .subject, elementID: $0.id)) }, [], local)
        }
        let span = CGFloat(recipe.references.count - 1)
        let index = min(max(Int((recipe.spacing.eased(t) * span).rounded(.down)), 0), recipe.references.count - 2)
        func source(_ reference: InterpolationReference) -> [Ink] {
            reference.cels.flatMap { ref in content(ref).map { packet($0, id: .init(kind: .source, elementID: $0.id, reference: ref)) } }
        }
        return (source(recipe.references[index]), source(recipe.references[index + 1]), local)
    }

    /// One warp per motion group binding, evaluated at `t`.
    ///
    /// A group's own `spacing` retimes its **motion** — where its lattice sits between the two
    /// keyframes — and nothing else. The cross-fade weight stays frame-wide, because the two sets are
    /// composited as whole canvases and a canvas has one alpha. With no per-group override, which is
    /// every recipe today, the two coincide exactly.
    private static func groupWarps(recipe: InterpolationRecipe, at t: CGFloat, segment: Int,
                                   span: CGFloat, guides: [GuideStroke],
                                   options: Options) -> [UUID: GroupWarp] {
        var warps: [UUID: GroupWarp] = [:]
        for binding in recipe.groups {
            warps[binding.groupID] = groupWarp(binding: binding, lattices: binding.lattices,
                                               recipe: recipe, at: t, segment: segment, span: span,
                                               guideSet: GuideSet(binding: binding, recipe: recipe,
                                                                  guides: guides),
                                               options: options)
        }
        return warps
    }

    /// One binding's warp at `t`, over a supplied lattice array rather than the binding's own.
    ///
    /// The array is a parameter because `planLocalEdit` has to ask the same question of a *grown*
    /// set of lattices before it knows whether to keep them — see `LocalEditPlan`. Every other
    /// caller passes `binding.lattices` and gets exactly what it always got.
    private static func groupWarp(binding: MotionGroupBinding, lattices: [Lattice],
                                  recipe: InterpolationRecipe, at t: CGFloat, segment: Int,
                                  span: CGFloat, guideSet: GuideSet = .none,
                                  options: Options) -> GroupWarp {
        // Precedence: an explicit per-group curve, then this group's guide, then the frame's own.
        //
        // The explicit override has to win: the spacing chart retimes a frame by *writing*
        // `binding.spacing`, and a guide's derived timing that outranked it would make dragging a
        // dot appear to do nothing. So the order is most-specific-explicit, then derived, then the
        // frame default.
        let groupT = (binding.spacing ?? guideSet.spacing ?? recipe.spacing).eased(t)
        let u = min(max(groupT * span - CGFloat(segment), 0), 1)
        let from = lattices[segment]
        let to = lattices[segment + 1]
        // A topology mismatch has no meaningful in-between; `Interpolator.init` is failable for
        // that reason and the honest fallback is "do not move", not an invented blend.
        let interpolated = ARAPInterpolation.Interpolator(from: from, to: to, options: options.arap)?
            .lattice(at: u) ?? from
        // The trajectory constraint, applied **after** the interpolation and as a rigid translation
        // of the whole group.
        //
        // Rigid because that is precisely what a guide says and no more: the ARAP solve already owns
        // how the group rotates and deforms between its two poses, and a guide is a statement about
        // the *path its anchor travels*, which is a displacement. Pulling individual vertices toward
        // the guide instead would re-open the deformation question the solve just answered.
        //
        // Read at the same eased `u` as the pose, so a retimed group travels the guide's arc with
        // its own retiming rather than the two signals disagreeing about where it is.
        let offset = guideSet.deviation(atArcFraction: u)
        let current = (offset.dx == 0 && offset.dy == 0)
            ? interpolated
            : interpolated.withVertices(interpolated.vertices.map {
                CGPoint(x: $0.x + offset.dx, y: $0.y + offset.dy)
            })
        return GroupWarp(from: from, to: to, current: current)
    }

    // MARK: - Editing at an in-between

    /// Everything the document needs in order to store one stroke drawn *at* `t`.
    ///
    /// A plan rather than a mutation because the two halves live in different places: the geometry
    /// goes into the recipe's `localEdits` and the grown lattices go back into a *binding*, and only
    /// `CanvasManager` may write either — inside one undo bracket. Keeping the arithmetic here keeps
    /// it testable without a document, which is the same rule the rest of this file follows.
    struct LocalEditPlan {
        /// The stroke's points, carried back to the group's rest space. This is what to store.
        var restPoints: [CGPoint]

        /// Which binding carries the edit — an index into `recipe.groups`. Nil when the recipe has
        /// no bindings at all, which is the legal degenerate "warp nothing" case: there is no
        /// lattice, so `restPoints` is the input unchanged.
        var bindingIndex: Int?

        /// The id to record on the `LocalEdit`, so the evaluator re-warps it with the same group.
        var groupID: UUID?

        /// `binding.lattices` grown by whole rings so the stroke falls inside, or **nil** when no
        /// growth was needed — which is the overwhelmingly common case, and the nil is what tells
        /// the caller it has nothing to write back.
        var grownLattices: [Lattice]?
    }

    /// Where a stroke drawn at `t` has to be stored, and whether the lattice had to grow to hold it.
    ///
    /// Nil for an empty stroke or a recipe that cannot be evaluated — same "not yet" contract as
    /// `evaluate`, and the caller should decline to record rather than store geometry it cannot
    /// warp back.
    ///
    /// `points` are in the space the evaluator works in, which is the space the reference cels'
    /// display lists are in. See `CanvasManager.recordLocalEdit(canvasSpaceStroke:…)` for why that
    /// is canvas space in practice and what it costs.
    static func planLocalEdit(recipe: InterpolationRecipe, at t: CGFloat, points: [CGPoint],
                              guides: [GuideStroke] = [],
                              options: Options = Options(),
                              maxRings: Int = 8) -> LocalEditPlan? {
        guard !points.isEmpty, recipe.isWellFormed else { return nil }

        let count = recipe.references.count
        let span = CGFloat(count - 1)
        let frameT = recipe.spacing.eased(t)
        let segment = min(max(Int((frameT * span).rounded(.down)), 0), count - 2)

        // No bindings: the recipe warps nothing, so rest space and the frame coincide and the
        // stroke stores verbatim. Recording it is still right — the artist drew it, and it renders
        // at full strength from τ onward exactly like any other local edit.
        guard !recipe.groups.isEmpty else {
            return LocalEditPlan(restPoints: points, bindingIndex: nil, groupID: nil, grownLattices: nil)
        }

        let index = bindingCarrying(points, recipe: recipe, at: t, segment: segment, span: span,
                                    guides: guides, options: options)
        let binding = recipe.groups[index]
        // Resolved once rather than inside the growth loop: the rules do not depend on the lattices,
        // and re-resolving would re-parse every guide's samples on each added ring.
        let guideSet = GuideSet(binding: binding, recipe: recipe, guides: guides)

        // Grow a ring at a time and re-interpolate, rather than growing the interpolated lattice
        // directly. What has to end up in the document is the *stored* `from`/`to`, and a ring added
        // to each of them does not produce quite the same grid as a ring added to their in-between —
        // so the only way to be sure the stroke lands inside what will actually be re-evaluated is
        // to re-evaluate. `Lattice.expanded(toContain:)` loops for the same reason: a deformed
        // lattice gives no closed form for "how many rings would reach this point".
        var lattices = binding.lattices
        var warp = groupWarp(binding: binding, lattices: lattices, recipe: recipe, at: t,
                             segment: segment, span: span, guideSet: guideSet, options: options)
        var rings = 0
        while rings < max(0, maxRings), !warp.current.embedInCurrent(points).allInside() {
            lattices = lattices.map { $0.addingRing() }
            warp = groupWarp(binding: binding, lattices: lattices, recipe: recipe, at: t,
                             segment: segment, span: span, guideSet: guideSet, options: options)
            rings += 1
        }

        return LocalEditPlan(restPoints: warp.mapToRest(points),
                             bindingIndex: index,
                             groupID: binding.groupID,
                             grownLattices: rings > 0 ? lattices : nil)
    }

    /// Which binding a stroke drawn at `t` belongs to.
    ///
    /// Containment in the group's lattice at `t`, which is the only signal available that does not
    /// require evaluating the frame: a stroke drawn over the arm falls inside the arm's grid. Ties —
    /// and they are common, because each group's lattice is padded past its own content — go to the
    /// group whose lattice is *centred* nearest the stroke, which is the one it is most plausibly
    /// part of.
    ///
    /// Falls back to binding **0** when nothing contains it, the same rule untagged content follows
    /// everywhere else. Note the fallback is nearly unreachable in practice: the expansion loop above
    /// grows whichever binding is chosen until the stroke does fit, so "outside every lattice" only
    /// decides *which* group grows, never whether one does.
    private static func bindingCarrying(_ points: [CGPoint], recipe: InterpolationRecipe,
                                        at t: CGFloat, segment: Int, span: CGFloat,
                                        guides: [GuideStroke], options: Options) -> Int {
        let centroid = CGPoint(x: points.reduce(0) { $0 + $1.x } / CGFloat(points.count),
                               y: points.reduce(0) { $0 + $1.y } / CGFloat(points.count))
        var best: (index: Int, distance: CGFloat)?
        for (index, binding) in recipe.groups.enumerated() {
            // The guided lattice, not the unguided one: a group swung out along its arc is *where
            // the artist sees it*, and that is what a stroke drawn on it has to be tested against.
            let warp = groupWarp(binding: binding, lattices: binding.lattices, recipe: recipe,
                                 at: t, segment: segment, span: span,
                                 guideSet: GuideSet(binding: binding, recipe: recipe,
                                                    guides: guides),
                                 options: options)
            guard warp.current.containsInCurrent(centroid) else { continue }
            let centre = warp.current.currentBounds
            let distance = hypot(centre.midX - centroid.x, centre.midY - centroid.y)
            if best == nil || distance < best!.distance { best = (index, distance) }
        }
        return best?.index ?? 0
    }

    // MARK: - Warping one set

    /// One motion group's lattice at this `t` — content stored in its rest space (a local edit, a
    /// reprojected cel) is warped by it.
    private struct GroupWarp {
        let from: Lattice
        let to: Lattice
        let current: Lattice

        func mapFromRest(_ points: [CGPoint]) -> [CGPoint] {
            current.warp(current.embedInRest(points))
        }

        /// The exact inverse of `mapFromRest`: where content sitting at the in-between *now* has to
        /// be stored so that re-warping puts it back here.
        ///
        /// This is the inverse map and the whole reason editing at an in-between works. It is an
        /// inverse in the strict sense rather than an approximation — `embedInCurrent`
        /// solves the same bilinear cell coordinates `embedInRest` assigns, and `warpToRest`
        /// evaluates them against the rest vertices that `warp` evaluates against the current ones.
        func mapToRest(_ points: [CGPoint]) -> [CGPoint] {
            current.warpToRest(current.embedInCurrent(points))
        }
    }

    private static func warped(_ elements: [VectorElement], at t: CGFloat,
                               warps: [UUID: GroupWarp],
                               fallback: GroupWarp?, fallbackID: UUID?,
                               options: Options) -> [VectorElement] {
        return elements.compactMap { element in
            // Hidden by the group the element *would move as*: its own tag when it has one, and the
            // recipe's first binding when it does not. A fill or a placed image never has one
            // (see `VECTOR_INTERPOLATION.md` §4 item 11), so it is always the fallback that decides
            // for them.
            let hidden = { (tag: UUID?) in
                (tag ?? fallbackID).map(options.hiddenGroups.contains) == true
            }
            switch element {
            case .stroke(let stroke):
                guard !hidden(stroke.motionGroupID) else { return nil }
                let warp = stroke.motionGroupID.flatMap { warps[$0] } ?? fallback
                guard let visible = visible(stroke, at: t) else { return nil }
                return .stroke(VectorGeometryMap.stroke(visible) { warp?.mapFromRest($0) ?? $0 })
            case .fill(let fill):
                guard !hidden(nil) else { return nil }
                return .fill(warped(fill) { fallback?.mapFromRest($0) ?? $0 })
            case .image(let image):
                guard !hidden(nil) else { return nil }
                return .image(warped(image) { fallback?.mapFromRest($0) ?? $0 })
            case .video:
                // **Passed through unwarped — a refusal, not an oversight.** VIDEO.md §4.2: a video
                // is not interpolatable. Warping it would have to mean one of two things and neither
                // is available here: bending the *frame* through the lattice, which a rectangle of
                // decoded pixels cannot express (that is the placed image's own deferred Distort),
                // or interpolating the *footage*, which is a decoder's job and not a lattice's.
                // Hidden with the group like a fill or an image, so a hidden frame hides it.
                guard !hidden(nil) else { return nil }
                return element
            case .stream:
                // Reference is in no picture the document keeps (`VectorElement.isReference`): left
                // out of an in-between, which is such a picture.
                return nil
            case .text:
                // Passed through unwarped. A text object's geometry is a layout box plus the four
                // points its corners map to (`TextFrame`), and warping the box's *corners* through
                // the group warp is the projective work `ADD_TEXT.md` defers to stage 5 — a lattice
                // map would bow the interior, which is §2's argument against bilinear verbatim.
                // Hidden with the group like a fill or an image, so a hidden frame hides it.
                guard !hidden(nil) else { return nil }
                return element
            }
        }
    }

    private static func warpedLocalEdits(_ edits: [LocalEdit], at t: CGFloat,
                                         warps: [UUID: GroupWarp],
                                         fallback: GroupWarp?, fallbackID: UUID?,
                                         hidden: Set<UUID>) -> [VectorElement] {
        return edits.compactMap { edit in
            guard (edit.groupID ?? fallbackID).map(hidden.contains) != true else { return nil }
            guard let visible = visible(edit.stroke, at: t) else { return nil }
            let warp = edit.groupID.flatMap { warps[$0] } ?? fallback
            // Weight 1 and no thickness fade: a local edit is the artist's own content at this
            // frame, not a keyframe's content being faded in or out.
            return .stroke(VectorGeometryMap.stroke(visible) { warp?.mapFromRest($0) ?? $0 })
        }
    }

    /// Apply one captured brush field to ink already shown through its current group pose.
    /// Typed objects stay on interpolation's normal path; only ink geometry enters the field.
    private static func deformedShown(_ elements: [ShownInk], gesture: LiquifyDeformation,
                                      field: LiquifyField, resolver: LiquifyDeformation.CaptureResolver,
                                      warps: [UUID: GroupWarp], fallback: GroupWarp?) -> [ShownInk] {
        elements.map { ink in
            var ink = ink
            let element = ink.element
            guard let membership = ink.membership else { return ink }
            let groupID = membership.groupID
            guard let capture = resolver.capture(for: membership.id, groupID: groupID) else { return ink }
            let warp = groupID.flatMap { warps[$0] } ?? fallback
            guard let restBounds = gesture.restBounds(capture: capture, using: field) else { return ink }
            let corners = [CGPoint(x: restBounds.minX, y: restBounds.minY), CGPoint(x: restBounds.maxX, y: restBounds.minY),
                           CGPoint(x: restBounds.maxX, y: restBounds.maxY), CGPoint(x: restBounds.minX, y: restBounds.maxY)]
            let shown = warp?.mapFromRest(corners) ?? corners
            let region = shown.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: CGSize(width: 0.001, height: 0.001))) }.insetBy(dx: -2, dy: -2)
            func move(_ points: [CGPoint]) -> [CGPoint] {
                let rest = warp?.mapToRest(points) ?? points
                let moved = gesture.mapRest(rest, capture: capture, using: field)
                return zip(points.indices, zip(rest, moved)).map { index, pair in
                    guard pair.0 != pair.1 else { return points[index] }
                    return warp?.mapFromRest([pair.1]).first ?? pair.1
                }
            }
            switch element {
            case .stroke(let stroke):
                let moved = VectorGeometryMap.stroke(stroke, densify: true, region: region, by: move)
                ink.element = .stroke(moved)
                // Densifying changes the sample count; a strength per sample no longer lines up, so the
                // stroke takes its mean (Liquify at an in-between is re-based in step 5).
                if ink.opacity.count > 1, moved.samples.count != ink.opacity.count {
                    ink.opacity = [ink.opacity.reduce(0, +) / CGFloat(ink.opacity.count)]
                }
            case .fill(let fill):
                guard fill.cgPath?.boundingBoxOfPath.intersects(region) == true else { return ink }
                ink.element = .fill(VectorGeometryMap.fill(fill, densify: true, region: region, by: move))
            case .image, .video, .stream, .text: return ink
            }
            return ink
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

    /// A fill warped by its group's lattice.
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

    static func liquifyCaptures(recipe: InterpolationRecipe, content: ContentProvider = { _ in [] },
                                subject: [VectorElement] = [], guides: [GuideStroke] = []) -> [LiquifyDeformation.Capture] {
        let span = CGFloat(recipe.references.count - 1)
        guard span >= 1 else { return [] }
        let index = min(max(Int((recipe.spacing.eased(recipe.t) * span).rounded(.down)), 0), recipe.references.count - 2)
        let warps = groupWarps(recipe: recipe, at: recipe.t, segment: index, span: span, guides: guides, options: Options())
        let packets = inkPackets(recipe: recipe, at: recipe.t, content: content, subject: subject)
        let ink = (packets.forward + packets.backward + packets.local).filter {
            switch $0.element { case .stroke, .fill: return true; case .image, .video, .stream, .text: return false }
        }
        let identity = Lattice(cols: 1, rows: 1, restOrigin: .zero, restCellSize: 1)
        if recipe.groups.isEmpty {
            return [.init(groupID: nil, lattice: identity, inkIDs: Set(ink.map { $0.membership.id }))]
        }
        return recipe.groups.compactMap { binding in
            warps[binding.groupID].map { .init(groupID: binding.groupID, lattice: $0.current,
                inkIDs: Set(ink.filter { $0.membership.groupID == binding.groupID }.map { $0.membership.id })) }
        }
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

    /// The frame drawn into `window` of a canvas of `size`.
    static func composite(_ evaluation: Evaluation, size: CGSize, window requested: CGRect,
                          quality: RenderQuality = .full) -> UIImage? {
        let bounds = CGRect(origin: .zero, size: size)
        let window = requested.integral.intersection(bounds)
        let frozen = VectorCanvas(size: size, elements: evaluation.displayList).freeze(quality: quality)
        var completed = false
        let image = UIGraphicsImageRenderer(size: window.size, format: PixelOps.transparentFormat(scale: 1)).image { ctx in
            completed = frozen.draw(into: ctx.cgContext,
                frameRect: bounds.offsetBy(dx: -window.minX, dy: -window.minY), quality: quality) != nil
        }
        return completed ? image : nil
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
                       guides: [GuideStroke] = [],
                       quality: RenderQuality = .full,
                       options: Options = Options(), spans: [InbetweenSpan?]? = nil,
                       resolution: CGFloat = 1) -> UIImage? {
        guard let evaluation = evaluate(recipe: recipe, at: t, content: content, subject: subject,
                                        guides: guides, options: options, spans: spans) else {
            return nil
        }
        return composite(evaluation, size: size, quality: quality, resolution: resolution)
    }
}

private extension VectorElement {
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
