import CoreGraphics
import Foundation

/// One cel, addressed from anywhere in the document.
///
/// Carries a layer id as well as a cel id because a recipe's sources may span layers — lineart on
/// one, flats on another — so "which cel" is not answerable from the owning layer alone.
struct CelRef: Codable, Equatable, Hashable {
    var layerID: UUID
    var celID: UUID
}

/// One keyframe a recipe reads from: the cels that together make up the drawing at that point in
/// the motion.
///
/// A list rather than a single cel because a keyframe pose is often spread across layers, and
/// those layers must be interpolated *together* — a lineart arm and its flat colour have to ride one
/// motion or they drift apart.
struct InterpolationReference: Codable, Equatable {
    var cels: [CelRef]

    init(cels: [CelRef] = []) {
        self.cels = cels
    }

    init(layerID: UUID, celID: UUID) {
        self.cels = [CelRef(layerID: layerID, celID: celID)]
    }
}

/// Generate an in-between from the references, or re-pose a drawing this cel already has.
///
/// Two commands, never conflated. In `.generate` every element is derived from the references; in
/// `.reproject` the cel's own strokes are kept and only their pose slides along the A→C motion, so
/// the artist's linework is never replaced.
enum InterpolationMode: String, Codable {
    case generate
    case reproject
}

/// How `t` is remapped before it is used — the easing of the in-between.
///
/// Kept as data rather than a closure because it persists. `.sampled` is a curve read at evenly
/// spaced inputs.
struct SpacingCurve: Codable, Equatable {

    enum Kind: String, Codable {
        case linear
        case easeIn
        case easeOut
        case easeInOut
        /// `samples` is the curve, read at evenly spaced inputs.
        case sampled
    }

    var kind: Kind

    /// For `.sampled`: eased outputs at evenly spaced inputs — `samples[0]` is the value at `t = 0`,
    /// `samples[count - 1]` at `t = 1`, everything between linearly interpolated. Empty for every
    /// other kind; a `.sampled` curve with fewer than two entries falls back to linear rather than
    /// failing.
    var samples: [CGFloat]

    init(kind: Kind = .linear, samples: [CGFloat] = []) {
        self.kind = kind
        self.samples = samples
    }

    static let linear = SpacingCurve()

    /// `t` after easing, clamped to `0...1` on the way in.
    func eased(_ t: CGFloat) -> CGFloat {
        let x = min(max(t, 0), 1)
        switch kind {
        case .linear:
            return x
        case .easeIn:
            return x * x
        case .easeOut:
            return x * (2 - x)
        case .easeInOut:
            return x * x * (3 - 2 * x)
        case .sampled:
            guard samples.count >= 2 else { return x }
            let scaled = x * CGFloat(samples.count - 1)
            let i = min(Int(scaled.rounded(.down)), samples.count - 2)
            let f = scaled - CGFloat(i)
            return samples[i] + (samples[i + 1] - samples[i]) * f
        }
    }
}

/// **A guide: one stroke that sets an object's path and easing between two keys** (docs/INTERPOLATION_V2.md
/// §12 R4). The artist draws it in interpolate mode from the object in key A to where it lands in key C;
/// at Generate it attaches by geometry (`Inbetween.GuideAttachment`), never by stroke ids, so redrawing a
/// key keeps it working.
///
/// **It belongs to the span, not to one in-between** — keyed by the span's two keys, the same cels an
/// `InbetweenCache.Slot` names — so every in-between of the span follows it: easing by pen speed only
/// means something across several frames. Document-level (`CanvasManager.interpolationGuides`) for that
/// reason, as `AnimationGroup` is. The only authored data the engine reads (§4.3); it adds no ink.
///
/// **Never edited in place**: drawing one appends it, Clear Guides removes the span's. A guide whose key
/// is deleted names a span nothing reads and attaches to nothing.
struct InterpolationGuide: Codable, Equatable, Identifiable {
    var id: UUID
    /// The span: key A's cels and key C's cels, as a recipe's two adjacent references hold them.
    var keyA: [CelRef]
    var keyC: [CelRef]
    /// Canvas points as drawn.
    var points: [CGPoint]
    /// The stylus's timestamp at each point, in seconds from the first: where the pen went slowly, the
    /// object lingers (`Inbetween.Guide.arcFraction`).
    var times: [CGFloat]

    init(id: UUID = UUID(), keyA: [CelRef], keyC: [CelRef], points: [CGPoint], times: [CGFloat]) {
        self.id = id
        self.keyA = keyA
        self.keyC = keyC
        self.points = points
        self.times = times
    }

    /// Whether this guide shapes the span from `a` to `c`.
    func guides(from a: [CelRef], to c: [CelRef]) -> Bool { keyA == a && keyC == c }

    /// What the engine reads.
    var engineGuide: Inbetween.Guide { Inbetween.Guide(points: points, times: times) }
}

/// Something the artist drew *at* the in-between, stored where it can survive the slider moving.
///
/// The stroke is stored **as drawn**, at the `t` it was drawn at (its visibility threshold), and at any
/// other `t` it rides the span's motion from there: rigidly with the matched sample nearest it
/// (`InterpolationEvaluator.carried`, INTERPOLATION_V2 §4.3). Nothing but the ink is stored.
///
/// Visibility lives on the stroke itself (`VectorStroke.visibilityThreshold`): a stroke that is
/// later split or copied has to take its own visibility with it, which a side table couldn't do
/// without being mirrored at every split/copy site.
struct LocalEdit: Identifiable, Codable {

    var id: UUID = UUID()

    /// The stroke, as drawn. Erasers included — an eraser is a stroke here as everywhere else, so it
    /// rides and fades with no eraser-specific code.
    var stroke: VectorStroke

    init(id: UUID = UUID(), stroke: VectorStroke) {
        self.id = id
        self.stroke = stroke
    }
    private enum CodingKeys: String, CodingKey { case id, stroke }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        stroke = try VectorStroke(from: c.superDecoder(forKey: .stroke))
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try stroke.encode(to: c.superEncoder(forKey: .stroke))
    }

}

/// What makes a cel an **interpolated** cel: its content is computed from `references` at time `t`
/// rather than stored.
///
/// The load-bearing decision: an inbetween is *derived, never stored*. Sliding the frame in time is
/// a change to `t`; editing a keyframe updates the inbetween for free because the references are by
/// identity; editing the inbetween works because those edits ride the keys' motion (`LocalEdit`).
///
/// It is a value type inside `Cel`, which is a value type inside `Layer.cels`, which
/// `CanvasManager.StructureSnapshot` copies wholesale — so undo covers everything here with no new
/// machinery. That placement is why the recipe is a struct and not a class.
///
/// ## What is deliberately *not* here
///
/// No motion of any kind: no lattice, no correspondence, no solve. The motion is the span's
/// (`InbetweenSpan`), derived from the keys and thrown away when either changes (§4.3).
struct InterpolationRecipe: Codable {

    /// The keyframes this cel is derived from, **in time order**.
    ///
    /// A list, not a `(previous, next)` pair. Two entries is today's pairwise case; a future spline
    /// is four entries with no model change — do not collapse this back into two fields.
    var references: [InterpolationReference]

    /// Where in the span this cel sits: `0` at the first reference, `1` at the last. With today's
    /// two-element list this is exactly the artist's slider.
    ///
    /// Normalised across the *whole* span rather than indexed per segment, so adding a reference
    /// does not silently move existing cels. How a `t` between two interior references maps onto a
    /// segment is the evaluator's business (uniform today); a future spline mapping would change
    /// what an already-saved `t` means, so it's picked once.
    var t: CGFloat

    /// Generate from the references, or re-pose this cel's own drawing. See `InterpolationMode`.
    var mode: InterpolationMode

    /// Strokes drawn at an in-between, stored as drawn. See `LocalEdit`.
    var localEdits: [LocalEdit]

    /// A single drawing's Liquify and Puppet corrections. A line never stores its source drawing.
    var correction = DrawingCorrection()
    static let geometryVersion = 2

    /// Frame-wide easing.
    var spacing: SpacingCurve
    /// **What decides an in-between's picture, out of what this recipe stores** — the fingerprint
    /// `FrameBaker`'s dirty sweep compares, because a retime touches no cel and moves no tier
    /// object, so nothing else the sweep looks at can see one.
    ///
    /// **It mirrors `InterpolatedCelIdentity`'s recipe half exactly, and that is the point**: the
    /// identity is the maintained enumeration of what the evaluator reads, the bake key is minted
    /// from it, and a second list derived independently would be the "which field did I forget"
    /// hazard a content-addressed store punishes with a wrong picture and no report. Add a field to
    /// this recipe that reaches a pixel and it belongs in both, together.
    ///
    /// **Local edits by id, not by value**, for the identity's own stated reason — ids tell undo and
    /// redo of one edit apart from a different edit — and with the identity's own consequence: a
    /// local edit's stroke rewritten in place under the same id moves neither. That hole is the
    /// identity's rather than this fingerprint's, and closing it means giving `LocalEdit` a version.
    var contentFingerprint: ContentFingerprint {
        ContentFingerprint(t: t, mode: mode, spacing: spacing, localEditIDs: localEdits.map(\.id),
                           correctionID: correction.lines.isEmpty ? nil : correction.id)
    }

    struct ContentFingerprint: Equatable {
        let t: CGFloat
        let mode: InterpolationMode
        let spacing: SpacingCurve
        let localEditIDs: [UUID]
        let correctionID: UUID?
    }


    init(references: [InterpolationReference] = [],
         t: CGFloat = 0,
         mode: InterpolationMode = .generate,
         localEdits: [LocalEdit] = [],
         spacing: SpacingCurve = .linear) {
        self.references = references
        self.t = t
        self.mode = mode
        self.localEdits = localEdits
        self.spacing = spacing
    }

    private enum CodingKeys: String, CodingKey {
        case references, t, mode, localEdits, spacing, geometryVersion, correction
    }

    /// Current packages carry every recipe field; missing or unreadable metadata is damage.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try VectorGeometryCodingError.preserving {
            guard try c.decode(Int.self, forKey: .geometryVersion) == Self.geometryVersion else {
                throw VectorGeometryCodingError.invalid("unsupported recipe geometry version")
            }
        }
        references = try c.decode([InterpolationReference].self, forKey: .references)
        t = try c.decode(CGFloat.self, forKey: .t)
        mode = try c.decode(InterpolationMode.self, forKey: .mode)
        var edits = try c.nestedUnkeyedContainer(forKey: .localEdits)
        localEdits = []
        while !edits.isAtEnd { localEdits.append(try LocalEdit(from: edits.superDecoder())) }
        spacing = try c.decode(SpacingCurve.self, forKey: .spacing)
        correction = try c.decode(DrawingCorrection.self, forKey: .correction)
        guard correction.lines.allSatisfy(\.isValid),
              Set(correction.lines.map(\.address)).count == correction.lines.count else {
            throw VectorGeometryCodingError.invalid("damaged drawing correction")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.geometryVersion, forKey: .geometryVersion)
        try c.encode(references, forKey: .references); try c.encode(t, forKey: .t)
        try c.encode(mode, forKey: .mode)
        try c.encode(spacing, forKey: .spacing)
        try c.encode(correction, forKey: .correction)
        var edits = c.nestedUnkeyedContainer(forKey: .localEdits)
        for edit in localEdits { try edit.encode(to: edits.superEncoder()) }
    }

    /// Every cel any part of this recipe reads, deduplicated. What a "does this keyframe still
    /// exist" check and a re-evaluation dependency both want.
    var referencedCels: [CelRef] {
        var seen = Set<CelRef>()
        var result: [CelRef] = []
        for reference in references {
            for cel in reference.cels where seen.insert(cel).inserted {
                result.append(cel)
            }
        }
        return result
    }

    /// True when the recipe describes something evaluable: at least two keyframes.
    ///
    /// Checked rather than assumed because a recipe can be malformed by editing *around* it —
    /// deleting a referenced cel — and the evaluator should be able to say "not yet" instead of
    /// indexing off the end of an array.
    var isWellFormed: Bool { references.count >= 2 }
}
