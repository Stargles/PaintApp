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

/// Something the artist drew *at* the in-between, stored where it can survive the slider moving.
///
/// The stroke's samples are in the **rest space of the recipe's lattice**, not the space it was
/// drawn in: `Lattice.carriedToRest` carries a stroke drawn at *t* back through the inverse map, and
/// from there it re-warps with everything else on every subsequent tick. Storing it as drawn would
/// strand it in place while the rest of the frame moved on.
///
/// Visibility lives on the stroke itself (`VectorStroke.visibilityThreshold`): a stroke that is
/// later split or copied has to take its own visibility with it, which a side table couldn't do
/// without being mirrored at every split/copy site.
struct LocalEdit: Identifiable, Codable {

    var id: UUID = UUID()

    /// The stroke, in rest space. Erasers included — an eraser is a stroke here as everywhere else,
    /// so it warps and fades with no eraser-specific code.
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
/// identity; editing the inbetween works because those edits live in keyframe space (`LocalEdit`).
///
/// It is a value type inside `Cel`, which is a value type inside `Layer.cels`, which
/// `CanvasManager.StructureSnapshot` copies wholesale — so undo covers everything here with no new
/// machinery. That placement is why the recipe is a struct and not a class.
///
/// ## What is deliberately *not* here
///
/// No embeddings, and no cell or vertex indices of any kind. A `LatticeEmbedding` is derivable from
/// geometry plus its lattice, and `Lattice.expanded(toContain:)` shifts every cell and vertex index
/// when the lattice grows. Persisting an index would mean either re-mapping it on every expansion
/// or version-stamping it to catch a stale one; re-deriving it on load costs a single pass and
/// cannot be silently wrong.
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

    /// The whole frame's lattice track: one lattice per entry in `references`, **in the same order**,
    /// or none. Reprojection registers it; a Generate recipe has none (its motion is the span's,
    /// `InbetweenSpan`). A track whose count does not match `references` is malformed (`isWellFormed`).
    var lattices: [Lattice]

    /// Strokes drawn at an in-between, stored in keyframe space. See `LocalEdit`.
    var localEdits: [LocalEdit]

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
        ContentFingerprint(t: t, mode: mode, spacing: spacing, lattices: lattices,
                           localEditIDs: localEdits.map(\.id))
    }

    struct ContentFingerprint: Equatable {
        let t: CGFloat
        let mode: InterpolationMode
        let spacing: SpacingCurve
        let lattices: [Lattice]
        let localEditIDs: [UUID]
    }


    init(references: [InterpolationReference] = [],
         t: CGFloat = 0,
         mode: InterpolationMode = .generate,
         lattices: [Lattice] = [],
         localEdits: [LocalEdit] = [],
         spacing: SpacingCurve = .linear) {
        self.references = references
        self.t = t
        self.mode = mode
        self.lattices = lattices
        self.localEdits = localEdits
        self.spacing = spacing
    }

    private enum CodingKeys: String, CodingKey {
        case references, t, mode, lattices, localEdits, spacing, geometryVersion
    }

    /// Current packages carry every recipe field; missing or unreadable metadata is damage.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try VectorGeometryCodingError.preserving {
            guard try c.decode(Int.self, forKey: .geometryVersion) == VectorCanvasData.currentGeometryVersion else {
                throw VectorGeometryCodingError.invalid("unsupported recipe geometry version")
            }
        }
        references = try c.decode([InterpolationReference].self, forKey: .references)
        t = try c.decode(CGFloat.self, forKey: .t)
        mode = try c.decode(InterpolationMode.self, forKey: .mode)
        lattices = try c.decode([Lattice].self, forKey: .lattices)
        var edits = try c.nestedUnkeyedContainer(forKey: .localEdits)
        localEdits = []
        while !edits.isAtEnd { localEdits.append(try LocalEdit(from: edits.superDecoder())) }
        spacing = try c.decode(SpacingCurve.self, forKey: .spacing)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(VectorCanvasData.currentGeometryVersion, forKey: .geometryVersion)
        try c.encode(references, forKey: .references); try c.encode(t, forKey: .t)
        try c.encode(mode, forKey: .mode); try c.encode(lattices, forKey: .lattices)
        try c.encode(spacing, forKey: .spacing)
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

    /// True when the recipe describes something evaluable: at least two keyframes, and a lattice
    /// track, if any, carrying one lattice per keyframe.
    ///
    /// Checked rather than assumed because a recipe can be malformed by editing *around* it —
    /// deleting a referenced cel, or adding a reference without re-registering — and the
    /// evaluator should be able to say "not yet" instead of indexing off the end of an array.
    var isWellFormed: Bool {
        guard references.count >= 2 else { return false }
        // A `.reproject` recipe with no track has no motion path to slide the cel's pose along, so
        // it would render sitting perfectly still and look like a broken slider.
        if mode == .reproject, lattices.isEmpty { return false }
        return lattices.isEmpty || lattices.count == references.count
    }
}
