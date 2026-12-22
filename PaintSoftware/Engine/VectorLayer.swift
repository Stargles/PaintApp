import UIKit
import CoreGraphics
import os

extension CodableColor {
    /// The stored components as a `UIColor`. One definition rather than the same four-argument
    /// initialiser repeated at every call site.
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: alpha) }

    /// The components of `color` — the inverse of `uiColor`, and one definition rather than the
    /// `getRed` dance at every site that stores a picked colour.
    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
    }
}

/// Whether a `VectorStroke` *adds* ink or *removes* it. A mode on `VectorStroke` rather than its
/// own element type, so an eraser gets interpolation, liquify and point decimation for free.
enum StrokeComposite: String, Codable {
    case paint
    case erase
}

/// A brush stroke stored as geometry (input samples + brush/color/size), not baked pixels. Pixels
/// are produced on demand by re-stamping the brush along these samples (`VectorCanvas.render` →
/// `BrushStamper`), so a stroke can be moved/scaled and re-rasterized with no quality loss.
struct VectorStroke: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    /// **The brush this stroke was drawn with, by reference** — BRUSH.md §2.9 and §5.4. Four bytes
    /// where a `Brush` by value was 333–386 on the wire and ~150–160 resident, and §6 grows the gap.
    ///
    /// Assign through `brush` below to set it from a value; assign this directly to re-point a stroke
    /// at a brush it is already sharing with another, which is what §2.10's apply-to-existing verb
    /// does and what makes that verb an index write rather than a per-stroke `Brush` rewrite.
    var brushRef: BrushRef
    var color: CodableColor
    var size: CGFloat
    var opacity: Double
    /// **Struct-of-arrays** — BRUSH.md §5.5. Positions plus one parallel array per channel the stroke
    /// carries, and an absent channel is an empty array that costs nothing. Every operation that
    /// produces a new run from this one carries the channel set with it, which is why a lasso split,
    /// a layer transform and an in-between no longer drop a channel each time one is added.
    var samples: StrokeSamples
    /// Whether `samples` is **stored** at full precision rather than on the quarter-pixel grid —
    /// TODO item (14), and the owner's *"when the option is turned on, it gets stored as doubles"*.
    ///
    /// **Not its own persisted key.** It is *derived* from the wire form on decode (a run declared
    /// float32 → precise) and *drives* the wire form on encode; `VectorSample.decodeRun` and
    /// `VectorSample.packed(_:for:precise:)` are the two ends of that. A key of its own would be a
    /// second copy of a fact the run already states, and the two could disagree — the argument
    /// `Lattice`'s persistence extension makes about derivable data.
    ///
    /// In memory this changes nothing: `samples` was three `CGFloat` before item (8), still is, and a
    /// Move has always been exact within one sitting. What the flag buys is the *round trip* — a
    /// stroke shrunk to 2% and stored comes back **8.57 pt** out on the quarter-pixel grid and
    /// **5.0e-5 pt** out on this one (MEASURED; `PackedSampleRun.Precision.float32` carries the table).
    /// It costs **1.72x** the bytes a sample until the artist bakes it
    /// (`CanvasManager.bakePreciseStrokes`).
    var precise: Bool = false
    /// `.erase` routes this stroke through `BrushStamper.stampStroke(..., isEraser: true)` — same
    /// pipeline as paint, composited `.destinationOut`, punching a hole in everything beneath it.
    ///
    /// Decoding uses the explicit `init(from:)` below: synthesized `Decodable` ignores property
    /// defaults and throws on a missing key, which would break projects saved before this field existed.
    var composite: StrokeComposite = .paint

    /// The lattice a piece's dabs belong to, if this stroke is a piece cut from another. Nil for a
    /// stroke drawn as itself. `samples` stays this stroke's geometric truth; the lattice answers
    /// only "where did the dabs go". See `DabLattice`.
    var lattice: DabLattice?

    /// **The random field this stroke's dabs are drawn from** — BRUSH.md §4, and the first of the two
    /// fields that ruling puts on a stroke.
    ///
    /// Per-stroke, never per-sample, and **inherited on split rather than regenerated**: every cutter
    /// here derives a piece by copying the stroke and replacing what the cut changed, so the seed
    /// travels by default and losing it takes a deliberate act. That is the whole of the owner's
    /// constraint — *"the randomness seed does not reset for half of the brushstroke"*. It is a field
    /// rather than something derived from `id` precisely because a split mints a fresh id on each
    /// piece; deriving it from the id was the defect.
    ///
    /// Minted per stroke, and independent of `id`, so a duplicate keeps its ink.
    var seed: UInt64 = DabRandom.freshSeed()

    /// The field this stroke's dabs are drawn from, as `BrushStamper` wants it.
    var dabRandom: DabRandom { DabRandom(seed: seed) }

    /// The **animation** group this stroke belongs to — KEYFRAMES.md §2.11 and §3.4: which elements a
    /// *pose channel* moves together over the frames one cel spans. A field, not a side table, so it
    /// survives copy/duplicate/split/undo automatically and a cut piece keeps its parent's tag.
    ///
    /// **A field rather than a list of ids on the track, and §3.4 makes that structural rather than
    /// tidy**: element ids do not survive a lasso lift — the split mints fresh UUIDs on both pieces —
    /// and an image's id is re-minted on every load (`VectorCanvasData.localElements`). A channel
    /// keyed to raw ids would be orphaned the moment the artist re-lassoed or reopened the document.
    var animationGroupID: UUID? = nil

    /// The interpolation parameter below which this stroke is not drawn — the τ threshold. Set on a
    /// stroke that appears at an in-between or exists at only one keyframe. Nil means always visible.
    var visibilityThreshold: CGFloat? = nil

    /// Per-sample overrides of `visibilityThreshold`, keyed by index into `samples`. Absent unless a
    /// stroke needs to vanish progressively along its length instead of all at once.
    var sampleVisibilityThresholds: [Int: CGFloat]? = nil

    /// Transient pose memo; reconstructed from tracks rather than persisted.
    var restWalk: StrokeRestWalk? = nil

    /// A committed projective placement; exact animation bakes retain their original dab walk.
    var placement: StrokePlacement? = nil

    /// The brush `brushRef` names. A `BrushPool` entry is never mutated, so this is a read of a value
    /// that cannot change underneath a caller holding it; the setter interns, which is where a brush
    /// the process has not seen before gets its ref.
    ///
    /// **An accessor rather than a rename at ~25 call sites**, and that is a design decision rather
    /// than an economy: what those sites want is the brush, and none of them wants to know that the
    /// stroke stores a reference. `stroke.brush.blendMode` reads the same as it did, and a mutating
    /// `stroke.brush.size = 6` still means *"give me the brush that is this one with a different
    /// size"* — get, modify, intern — which is the only thing it could honestly mean once entries are
    /// immutable.
    var brush: Brush {
        get { BrushPool.brush(brushRef) }
        set { brushRef = BrushPool.intern(newValue) }
    }

    /// Spelled out because declaring `brushRef` as the stored property and `brush` as an accessor
    /// suppresses nothing on its own — but `init(from:)` in the extension below does, and every
    /// construction site here builds a stroke from a `Brush` value rather than from a ref. Same
    /// parameter order and same defaults as the memberwise initialiser this replaces, so the four
    /// sites that mint a stroke are unchanged.
    init(id: UUID = UUID(), brush: Brush, color: CodableColor, size: CGFloat, opacity: Double,
         samples: StrokeSamples, precise: Bool = false, composite: StrokeComposite = .paint,
         lattice: DabLattice? = nil, seed: UInt64 = DabRandom.freshSeed(),
         animationGroupID: UUID? = nil,
         visibilityThreshold: CGFloat? = nil, sampleVisibilityThresholds: [Int: CGFloat]? = nil,
         restWalk: StrokeRestWalk? = nil, placement: StrokePlacement? = nil) {
        self.id = id
        self.brushRef = BrushPool.intern(brush)
        self.color = color
        self.size = size
        self.opacity = opacity
        self.samples = samples
        self.precise = precise
        self.composite = composite
        self.lattice = lattice
        self.seed = seed
        self.animationGroupID = animationGroupID
        self.visibilityThreshold = visibilityThreshold
        self.sampleVisibilityThresholds = sampleVisibilityThresholds
        self.restWalk = restWalk
        self.placement = placement
    }

    var uiColor: UIColor { color.uiColor }

    /// Saturating a coordinate at the storage boundary is ink the artist drew and will not get back,
    /// so it is said out loud exactly once, on the save that loses it. `encode(to:)` is the only user.
    static let log = Logger(subsystem: "Starg.PaintSoftware", category: "SampleCoding")

    /// Spelled out so `init(from:)` below can name the keys without suppressing the synthesized
    /// memberwise initialiser every construction site here uses.
    enum CodingKeys: String, CodingKey {
        case id, brush, color, size, opacity, samples, composite, lattice, seed
        case animationGroupID, visibilityThreshold, sampleVisibilityThresholds
        case placement
    }
}

/// How a stroke cut out of another one reproduces the original's dabs instead of starting a lattice of
/// its own. `BrushStamper.stampStroke` anchors its dab lattice at `samples[0]`, so re-stamping a
/// sub-run alone would re-phase every dab; instead a piece stores the **parent's** samples plus, per
/// own sample, the parameter it sits at in the parent's domain, and rendering walks the parent whole,
/// drawing only the dabs inside `range`. `parameters` maps into the parent's domain via linear
/// interpolation (`parentParameter(of:)`), which lets a piece be cut again.
///
/// **Dab *geometry* only.** It used to carry the parent's id as well, so the dab RNG could be
/// re-seeded off it; BRUSH.md §4 moved that onto `VectorStroke.seed`, which a piece inherits simply
/// by being a copy of its parent. The walk replayed here is what puts a piece's dabs in the same
/// *places*; the stroke's own seed is what gives them the same *randomness*.
struct DabLattice: Codable, Equatable {
    /// The parent stroke's samples, whole — the walk that defines the lattice.
    var samples: StrokeSamples
    /// Parameter in the parent's domain for each of the owning stroke's own samples, ascending.
    var parameters: [CGFloat]
    /// `VectorStroke.precise` for *this* walk — same field, same derivation, same reason. A piece's
    /// lattice is its parent's whole walk and is mapped by the very transform the piece's own samples
    /// are, so a precise piece whose lattice stayed quantised would come back with its dabs on a
    /// coarser grid than its own centre line. The invariant that keeps the two in step is stated and
    /// enforced at the one site that sets either — `VectorStroke.markedPrecise()`.
    var precise: Bool = false

    /// The parent parameters this piece shows. Nil-return keeps the renderer honest on a decoded
    /// file rather than crashing, even though empty `parameters` shouldn't occur for a real stroke.
    var range: ClosedRange<CGFloat>? {
        guard let low = parameters.first, let high = parameters.last, high >= low else { return nil }
        return low...high
    }

    /// Hand-written for one reason: `samples` is persisted as a packed quarter-pixel run like every
    /// other run of samples (TODO item (8)), and a synthesized coder would write the parent's whole
    /// walk back out as `{"x":…,"y":…,"pressure":…}` objects — the larger half of a cut-heavy cel.
    /// Declared in an extension below so this stays a memberwise-initialisable struct.
    enum CodingKeys: String, CodingKey { case samples, parameters }

    /// `parameter`, in the owning stroke's own domain, mapped into the parent's. Linear between
    /// neighbouring entries — exact, since a piece's segment lies inside one parent segment.
    func parentParameter(of parameter: CGFloat) -> CGFloat {
        guard parameters.count > 1 else { return parameters.first ?? parameter }
        let clamped = min(max(parameter, 0), CGFloat(parameters.count - 1))
        let i = min(Int(clamped.rounded(.down)), parameters.count - 2)
        let f = clamped - CGFloat(i)
        return parameters[i] + (parameters[i + 1] - parameters[i]) * f
    }
}

/// **The walk a posed stroke's dabs are actually laid on** — KEYFRAMES.md §4.2, and the reason a
/// posed frame's ink no longer boils.
///
/// A posed stroke is a throwaway copy whose `samples`, `lattice` and `size` have all been mapped
/// into destination space, and until this existed that copy was what `BrushStamper` walked: the dab
/// spacing and the square brush's sub-lattice were both re-derived per frame at the posed geometry.
/// This carries the **pre-image** of that copy — the artist's own numbers — so the
/// walk happens once, where the stroke was drawn, and the pose touches nothing but each finished
/// dab's centre and radius.
///
/// **Why the posed copy keeps its posed geometry anyway, rather than staying at rest and carrying
/// only the map.** `samples` is what `strokePolyline` draws at `.preview` quality and what every
/// bounds and index reader believes; a stroke whose stored points disagree with where its ink lands
/// is a trap for every later reader, and §4.2 itself says `resolveSources` *"hands the posed display
/// list"* on. So the display list is posed and the rest walk rides beside it. The duplication is a
/// retain, not a copy — `StrokeSamples`' arrays are copy-on-write and these are the same arrays the
/// unposed element already holds.
struct StrokeRestWalk: Equatable {
    /// The stroke's own samples, unposed.
    var samples: StrokeSamples
    /// The stroke's own lattice, unposed — a cut piece still replays its parent's whole walk, and
    /// that walk is in rest space too.
    var lattice: DabLattice?
    /// `VectorStroke.size` before the pose's area root was multiplied into it.
    var size: CGFloat
    /// Rest → posed. Carries a `Homography` rather than a `CGAffineTransform` precisely so stage 5b
    /// changes the pose that is built here and not one line of what consumes it.
    var pose: BrushStamper.DabPose
}

extension VectorMendSupport {
    /// Minted only beside the actual frozen reference draw, after every image stage is admitted.
    struct Input {
        let stroke: VectorStroke
        let transform: CGAffineTransform
        fileprivate init(stroke: VectorStroke, transform: CGAffineTransform) {
            self.stroke = stroke; self.transform = transform
        }
    }

    struct Reference {
        let width: Int, height: Int
        private enum Geometry {
            case recipe(inputs: [Input], unknown: [CGRect], work: Int)
            case packet(Packet)
        }
        private let geometryValue: Geometry
        var constructionWork: Int {
            if case .recipe(_, _, let work) = geometryValue { return work }
            return 0
        }
        var preparedPacket: Packet? {
            if case .packet(let packet) = geometryValue { return packet }
            return nil
        }

        /// Only the narrow, admitted geometry recipe survives the draw. The frozen canvas's
        /// memo, source, footprint dictionary and suppression set are not packet owners.
        var retainedBytes: Int {
            func array<T>(_ values: [T]) -> Int {
                values.capacity == 0 ? 0 : UndoCost.addingCost(32,
                    UndoCost.payloadBytes(count: values.capacity, stride: MemoryLayout<T>.stride))
            }
            switch geometryValue {
            case .recipe(let inputs, let unknown, _): return UndoCost.addingCost(array(inputs), array(unknown))
            case .packet(let packet): return packet.retainedBytes
            }
        }
        private init(width: Int, height: Int, inputs: [Input], unknown: [CGRect], constructionWork: Int = 0) {
            self.width = width; self.height = height
            geometryValue = .recipe(inputs: inputs, unknown: unknown, work: constructionWork)
        }
        private init(packet: Packet) {
            width = packet.width; height = packet.height; geometryValue = .packet(packet)
        }
        static func completed(_ packet: Packet) -> Reference { Reference(packet: packet) }
        func geometry() -> ([Input], [CGRect])? {
            if case .recipe(let inputs, let unknown, _) = geometryValue { return (inputs, unknown) }
            return nil
        }
        static func unavailable(width: Int, height: Int) -> Reference {
            Reference(packet: Packet(width: width, height: height, patches: [], contacts: [], canonicalCoverage: []))
        }
        /// One transient aggregate collector for the actual chosen reference list. Its two arrays
        /// are admitted before either allocates; no per-reference slices or merge copies survive.
        struct Builder {
            private let width: Int, height: Int, maximum: Int
            private var inputs: [Input] = []
            private var unknown: [CGRect] = []
            private var meter: Meter
            init(width: Int, height: Int, maximumRecords: Int, admission: Admission) throws(Failure) {
                self.width = width; self.height = height; maximum = maximumRecords
                meter = Meter(admission: admission)
                try meter.retainArray(Input.self, count: maximumRecords)
                try meter.retainArray(CGRect.self, count: maximumRecords)
                try meter.visit(maximumRecords)
                guard MemoryBudget.shared.makeRoom(for: meter.bytes) else { throw .exceedsBudget }
                inputs.reserveCapacity(maximumRecords); unknown.reserveCapacity(maximumRecords)
                try meter.checkCapacity(inputs, chargedCount: maximumRecords)
                try meter.checkCapacity(unknown, chargedCount: maximumRecords)
            }
            /// Actual worker-only pixel proof work joins this same construction allowance.
            mutating func consumeWork(_ count: Int) throws(Failure) { try meter.visit(count) }

            mutating func appendUnknown(_ rect: CGRect) throws(Failure) {
                guard unknown.count < maximum else { throw .exceedsBudget }
                guard rect.minX.isFinite, rect.minY.isFinite,
                      rect.maxX.isFinite, rect.maxY.isFinite else { throw .invalidWindow }
                unknown.append(rect)
            }
            fileprivate mutating func append(_ canvas: VectorCanvas.Frozen,
                                              transform: CGAffineTransform?, excludingElement: UUID? = nil) throws(Failure) {
                // The exact empty-list fast path is transparent at any pose, even its1×1 memo.
                guard !canvas.elements.isEmpty else { return }
                let window = CGRect(x: 0, y: 0, width: width, height: height)
                guard let transform else { try appendUnknown(window); return }
                for element in canvas.elements where !canvas.suppressed.contains(element.id) {
                    if let excludingElement, element.id == excludingElement { continue }
                    var footprint = canvas.known[element.id]
                    if footprint == nil && element.stroke == nil {
                        switch element {
                        case .fill(let fill):
                            // Serialized input/work admission, not a claim about the opaque
                            // unarchiver's native allocation peak. The bound retains no path.
                            let inputBytes = fill.pathData.count
                            try meter.visit(inputBytes)
                            try meter.retain(inputBytes, stride: 1)
                            guard MemoryBudget.shared.makeRoom(for: inputBytes) else { throw .exceedsBudget }
                            footprint = autoreleasepool {
                                VectorCanvas.derivedFootprint(of: element, lowestResolution: 1)
                            }
                            meter.bytes -= inputBytes
                        case .text(let text) where text.frame.autoSize:
                            break // Glyph layout has no admitted work bound here.
                        default:
                            try meter.visit(1)
                            footprint = VectorCanvas.derivedFootprint(of: element, lowestResolution: 1)
                        }
                    }
                    let known = footprint.flatMap { bounds -> CGRect? in
                        let mapped = bounds.applying(transform)
                        guard mapped.minX.isFinite, mapped.minY.isFinite,
                              mapped.maxX.isFinite, mapped.maxY.isFinite else { return nil }
                        return mapped.integral
                    }
                    if let known, !known.intersects(window) { continue }
                    if case .stroke(let stroke) = element {
                        if stroke.opacity > 0 {
                            guard inputs.count < maximum else { throw .exceedsBudget }
                            inputs.append(Input(stroke: stroke, transform: transform))
                        }
                    } else { try appendUnknown(known ?? window) }
                }
            }
            func finish() -> Reference {
                Reference(width: width, height: height, inputs: inputs, unknown: unknown, constructionWork: meter.work)
            }
        }
        func resolve(meter: inout Meter) throws(Failure) -> ([Input], [Span]) {
            guard let (inputs, unknown) = geometry() else { throw .invalidWindow }
            let window = CGRect(x: 0, y: 0, width: width, height: height)
            var rows = 0
            for rect in unknown {
                try meter.visit(1)
                guard rect.minX.isFinite, rect.minY.isFinite,
                      rect.maxX.isFinite, rect.maxY.isFinite else { throw .invalidWindow }
                let clipped = rect.integral.intersection(window)
                if !clipped.isNull && !clipped.isEmpty {
                    let (total, overflow) = rows.addingReportingOverflow(Int(clipped.height))
                    guard !overflow else { throw .exceedsBudget }
                    rows = total
                }
            }
            try meter.retainArray(Span.self, count: rows)
            try meter.visit(rows)
            var spans: [Span] = []; spans.reserveCapacity(rows)
            for rect in unknown {
                let clipped = rect.integral.intersection(window)
                guard !clipped.isNull, !clipped.isEmpty else { continue }
                for y in Int(clipped.minY)..<Int(clipped.maxY) {
                    spans.append(Span(start: UInt32(y * width + Int(clipped.minX)), count: UInt32(clipped.width)))
                }
            }
            try meter.checkCapacity(spans, chargedCount: rows)
            return (inputs, spans)
        }

    }
}

/// One resolved native walk for rendering and derived current-reference geometry. This is a
/// transient recipe: no stroke fields or persistence change, and no second sample/lattice selection.
struct VectorStrokeRenderWalk {
    private let stroke: VectorStroke
    let samples: StrokeSamples
    let size: CGFloat
    let pose: BrushStamper.DabPose?
    let visibleRange: ClosedRange<CGFloat>?

    init(_ stroke: VectorStroke) {
        self.stroke = stroke
        let rest = stroke.effectiveWalk
        // A missing range may not expose an ancestor's whole walk.
        let lattice = (rest?.lattice ?? stroke.lattice).flatMap { $0.range == nil ? nil : $0 }
        // A brush reads its sensor channels many times along a single walk.
        samples = (lattice?.samples ?? rest?.samples ?? stroke.samples).expanded
        size = rest?.size ?? stroke.size
        pose = rest?.pose
        visibleRange = lattice?.range
    }

    func stamp(into target: DabTarget, isEraser: Bool) {
        let sink: DabTarget = pose.map { BrushStamper.PosedDabTarget(target, pose: $0) } ?? target
        BrushStamper.stampStroke(into: sink, samples: samples, brush: stroke.brush,
                                 color: stroke.uiColor, brushSize: size,
                                 brushOpacity: stroke.opacity, isEraser: isEraser,
                                 random: stroke.dabRandom, visibleRange: visibleRange)
    }

    /// The same emitted geometry that paints the stroke. A nil point keeps bounds-only consumers
    /// free of hit tests and local hulls. Texture holes and spacing gaps retain stroke-body picking;
    /// a walk whose density/flow gates emit nothing has no selectable body.
    func geometry(at point: CGPoint? = nil, slop: CGFloat = 0) -> (bounds: CGRect, hit: Bool) {
        let target = BoundsDabTarget(point: point, slop: slop)
        stamp(into: target, isEraser: stroke.composite == .erase)
        return (target.bounds, target.hit)
    }

    /// **Where the stroke paints and the side of its largest dab** — the dab walk's geometry, with no pixels. A
    /// tile walk widens its patch by the largest dab (`VectorCanvas.walkTiles`), so no dab that touches the tile is
    /// cut by the patch's edge.
    func reach() -> (bounds: CGRect, largestDab: CGFloat) {
        let target = BoundsDabTarget(point: nil, slop: 0)
        stamp(into: target, isEraser: stroke.composite == .erase)
        return (target.bounds, target.largestDab)
    }
}

/// Retains only one preceding support, never a whole walk or a global stroke hull.
private nonisolated final class BoundsDabTarget: DabTarget {
    private enum Support { case circle(CGPoint, CGFloat), image(Quad) }
    private let point: CGPoint?
    private let slop: CGFloat
    private var previous: Support?
    private(set) var bounds = CGRect.null
    private(set) var hit = false
    /// The longest side of any dab's box so far.
    private(set) var largestDab: CGFloat = 0

    init(point: CGPoint?, slop: CGFloat) { self.point = point; self.slop = max(0, slop) }
    func dabDiscontinuity() { previous = nil }
    func beginStroke() { previous = nil }
    func endStroke() { previous = nil }
    func beginStrokeGroup(opacity: CGFloat, blendMode: CGBlendMode, texture: BrushTextureSettings?) { previous = nil }
    func endStrokeGroup() { previous = nil }

    func stampCircle(at center: CGPoint, radius: CGFloat, color: UIColor,
                     alpha: CGFloat, hardness: CGFloat, blendMode: CGBlendMode) {
        let dab = dabCircleBounds(at: center, radius: radius)
        bounds = bounds.union(dab)
        largestDab = max(largestDab, dab.width, dab.height)
        guard let point, !hit else { return }
        let capsule: StrokeGeometry.Capsule
        if case .circle(let before, let r)? = previous {
            capsule = .init(a: before, b: center, ra: r + slop, rb: radius + slop)
        } else {
            capsule = .init(dabAt: center, radius: radius + slop)
        }
        hit = capsule.contains(point)
        previous = .circle(center, radius)
    }

    func stampImage(_ texture: BrushTextureRef, at center: CGPoint, diameter: CGFloat,
                    angle: CGFloat, color: UIColor, alpha: CGFloat, blendMode: CGBlendMode) {
        let dab = dabImageBounds(at: center, diameter: diameter, angle: angle)
        bounds = bounds.union(dab)
        largestDab = max(largestDab, dab.width, dab.height)
        guard let point, !hit else { return }
        let quad = dabImageQuad(at: center, diameter: diameter, angle: angle)
        let previous = self.previous
        self.previous = .image(quad)
        var local = quad.boundingBox
        if case .image(let before)? = previous { local = local.union(before.boundingBox) }
        let minX = local.minX, maxX = local.maxX, minY = local.minY, maxY = local.maxY
        var certain = minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite
        // Check the actual vertices too: uncertain/rounded bounds must fall through, never
        // decide membership. Save the current support even when its local query is rejected.
        for index in 0..<4 {
            let p = quad[index]
            certain = certain && p.x.isFinite && p.y.isFinite
                && p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
            if case .image(let before)? = previous {
                let p = before[index]
                certain = certain && p.x.isFinite && p.y.isFinite
                    && p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
            }
            if !certain { break }
        }
        if certain && (point.x < minX - slop || point.x > maxX + slop
                       || point.y < minY - slop || point.y > maxY + slop) { return }
        let polygon: [CGPoint]
        if case .image(let before)? = previous {
            polygon = StrokeGeometry.hull(of: before.points + quad.points)
        } else {
            polygon = quad.points
        }
        hit = StrokeGeometry.contains(point, inConvex: polygon, slop: slop)
    }
}

extension DabLattice {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let run = try VectorSample.decodeRun(from: c, forKey: .samples)
        samples = run.samples
        // Derived from the run's own shape, exactly as a stroke's is — see `precise`.
        precise = run.precise
        parameters = try c.decode([CGFloat].self, forKey: .parameters)
    }

    /// A lattice's clamp count is deliberately not logged: it is the *parent's* walk, so a piece that
    /// saturates has already said so through the stroke it was cut from.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(VectorSample.packed(samples, for: encoder, precise: precise), forKey: .samples)
        try c.encode(parameters, forKey: .parameters)
    }
}

extension VectorStroke {
    /// Native walk for a transient pose or a committed placement. A derived homography pulls back
    /// the live geometry; a retained source preserves native spacing, sensors and parent identity.
    var effectiveWalk: StrokeRestWalk? {
        if let restWalk { return restWalk }
        guard let placement, let inverse = placement.map.inverse else { return nil }
        let rest: StrokeSamples
        var nativeLattice: DabLattice?
        switch placement.source {
        case .derived:
            guard let pulled = samples.mapped(through: inverse) else { return nil }
            rest = pulled
            if var lattice {
                guard let walked = lattice.samples.mapped(through: inverse) else { return nil }
                lattice.samples = walked; nativeLattice = lattice
            }
        case .retained(let own, let ancestor, _):
            rest = own
            nativeLattice = ancestor
            if var live = lattice {
                // A trimmed baked stroke still uses its live ancestor range.
                guard let walked = ancestor?.samples ?? live.samples.mapped(through: inverse) else { return nil }
                live.samples = walked; nativeLattice = live
            }
        }
        return StrokeRestWalk(samples: rest, lattice: nativeLattice, size: placement.restSize,
                              pose: BrushStamper.DabPose(placement.map))
    }

    /// This stroke marked as stored at full precision — **and the lattice it walks with it**.
    ///
    /// **The one site that sets either flag, so the invariant is stated once and cannot be half-kept.**
    /// A piece's `lattice.samples` is the parent's whole walk, and `VectorCanvas.mapping` maps it by
    /// the very transform it maps `samples` by (see `drawn(_:through:widthScale:)`), so the two are
    /// one geometry with one provenance. Marking the stroke and leaving the lattice quantised would
    /// store a centre line the artist can regrow exactly and a dab walk they cannot — the piece would
    /// come back with its dabs re-phased against its own spine, which is precisely the failure
    /// `DabLattice` exists to prevent.
    ///
    /// Idempotent, and cheap on a stroke that is already precise: nothing here touches `samples`.
    func markedPrecise() -> VectorStroke {
        var copy = self
        copy.precise = true
        copy.lattice?.precise = true
        if var placement = copy.placement { placement.source = placement.source.markedPrecise(); copy.placement = placement }
        return copy
    }
}

/// `init(from:)`/`encode(to:)` live in an extension so declaring them doesn't suppress the
/// memberwise initialiser every call site here builds with.
extension VectorStroke {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        placement = try VectorGeometryCodingError.preserving {
            guard c.contains(.placement) else { throw VectorGeometryCodingError.invalid("missing stroke placement") }
            return try c.decode(StrokePlacement?.self, forKey: .placement)
        }
        id = try c.decode(UUID.self, forKey: .id)
        // A number, redeemed against whatever table this decode was given — BRUSH.md §5.4. A file's
        // number is meaningless without its document's `BrushTable`, and `BrushPool.resolve` is where
        // that is said out loud rather than assumed.
        brushRef = try BrushPool.resolve(try c.decode(BrushRef.self, forKey: .brush), in: decoder)
        color = try c.decode(CodableColor.self, forKey: .color)
        size = try c.decode(CGFloat.self, forKey: .size)
        opacity = try c.decode(Double.self, forKey: .opacity)
        let run = try VectorSample.decodeRun(from: c, forKey: .samples)
        samples = run.samples
        // Derived, never read from a key of its own — see `precise`.
        precise = run.precise
        // Absent key → `.paint`, so legacy files load.
        composite = try c.decodeIfPresent(StrokeComposite.self, forKey: .composite) ?? .paint
        // Absent is the normal case; only a stroke cut out of another one carries a lattice.
        lattice = try c.decodeIfPresent(DabLattice.self, forKey: .lattice)
        // A document written before BRUSH.md §4 has no seed, and `seed(for: id)` is not a fallback —
        // it is the value that stroke's dabs were *actually* drawn with, so its ink does not move on
        // the first load after this change. The one exception is a cut piece saved by the old engine,
        // whose parent's seed lived on its lattice: that piece re-rolls once, which §2.14's expendable
        // documents make an acceptable price for not keeping a second definition of the seed alive.
        seed = try c.decodeIfPresent(UInt64.self, forKey: .seed) ?? DabRandom.seed(for: id)
        animationGroupID = try c.decodeIfPresent(UUID.self, forKey: .animationGroupID)
        visibilityThreshold = try c.decodeIfPresent(CGFloat.self, forKey: .visibilityThreshold)
        sampleVisibilityThresholds = try c.decodeIfPresent([Int: CGFloat].self,
                                                           forKey: .sampleVisibilityThresholds)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(brushRef, forKey: .brush)
        try c.encode(color, forKey: .color)
        try c.encode(size, forKey: .size)
        try c.encode(opacity, forKey: .opacity)
        // TODO item (8): quarter-pixel fixed point, five bytes a sample — or item (14)'s float32
        // layout when this stroke is marked precise, at nine. `packed` reads the quantisation origin
        // off the encoder and writes it into the payload, so a decoder needs no context; see
        // `PackedSampleRun`.
        let packed = VectorSample.packed(samples, for: encoder, precise: precise)
        if packed.clampedCount > 0 {
            VectorStroke.log.error("""
                \(packed.clampedCount, privacy: .public) of \(samples.count, privacy: .public) samples on \
                stroke \(id.uuidString, privacy: .public) are outside the storable range about \
                (\(packed.origin.x, privacy: .public), \(packed.origin.y, privacy: .public)) and saturate — \
                that ink is flattened onto the boundary. See BUGS.md's unclamped zoom.
                """)
        }
        if packed.nonFiniteCount > 0 {
            VectorStroke.log.error("""
                \(packed.nonFiniteCount, privacy: .public) of \(samples.count, privacy: .public) samples on \
                stroke \(id.uuidString, privacy: .public) have a coordinate that is not a number and are \
                stored at the origin — a defect upstream of storage, and it is reported in both layouts \
                because a precise stroke has no clamp to notice it instead.
                """)
        }
        try c.encode(packed, forKey: .samples)
        try c.encode(composite, forKey: .composite)
        // Written only when present, so an ordinary stroke's payload stays byte-for-byte unchanged.
        try c.encodeIfPresent(lattice, forKey: .lattice)
        // Always: the seed is minted, not derived, so nothing else on the wire says what it was.
        try c.encode(seed, forKey: .seed)
        try c.encodeIfPresent(animationGroupID, forKey: .animationGroupID)
        try c.encodeIfPresent(visibilityThreshold, forKey: .visibilityThreshold)
        try c.encodeIfPresent(sampleVisibilityThresholds, forKey: .sampleVisibilityThresholds)
        try c.encode(placement, forKey: .placement)
    }
}

/// **What a fill is painted with** — one flat colour, or a linear gradient between two colours.
///
/// A property of the *element*, which is what makes a gradient an object on a vector layer rather than
/// a setting of the layer: it is laid down, selected, moved, cut by the eraser, warped by an
/// interpolation and animated by a channel exactly as a flat fill is, because every one of those
/// already carries `VectorFillElement` through its geometry and the paint travels with it
/// (`mapped(by:)`).
enum FillPaint: Equatable {
    case solid(CodableColor)
    case linearGradient(LinearGradientPaint)

    /// The paint carried through a geometric map — the same one that carried the fill's path.
    ///
    /// A flat colour has no geometry and is returned as it is. A gradient's two points go through the
    /// map: the endpoint approximation used for a projective or lattice map, which is right at both
    /// ends and a little off in between. `transformed(by:)` carries an affine's complete linear colour
    /// field instead; mapping just the endpoints would change its interior under a Freeform stretch.
    ///
    /// Nil when a point cannot be mapped (a homography sending it through infinity), which the caller
    /// treats as it treats an unmappable path.
    func mapped(by map: (CGPoint) -> CGPoint?) -> FillPaint? {
        switch self {
        case .solid:
            return self
        case .linearGradient(var gradient):
            guard let from = map(gradient.from), let to = map(gradient.to) else { return nil }
            gradient.from = from
            gradient.to = to
            return .linearGradient(gradient)
        }
    }

    /// An affine carries the ramp's level lines as well as its ends. Their normal is A⁻ᵀ(to−from),
    /// so project the pushed span onto that direction; two points still represent the same field.
    func transformed(by t: CGAffineTransform) -> FillPaint {
        guard case .linearGradient(let source) = self else { return self }
        var gradient = source
        gradient.from = source.from.applying(t)
        gradient.to = source.to.applying(t)
        let mapped = FillPaint.linearGradient(gradient)
        let determinant = t.a * t.d - t.b * t.c
        guard source.from != source.to, determinant.isFinite, determinant != 0,
              !(t.a == t.d && t.b == -t.c),
              !(t.a == -t.d && t.b == t.c) else { return mapped }
        let dx = source.to.x - source.from.x, dy = source.to.y - source.from.y
        let qx = t.d * dx - t.b * dy, qy = t.a * dy - t.c * dx
        let length = hypot(qx, qy)
        guard length.isFinite, length > 0 else { return mapped }
        let nx = qx / length, ny = qy / length
        let extent = nx * (t.a * dx + t.c * dy) + ny * (t.b * dx + t.d * dy)
        let end = CGPoint(x: gradient.from.x + nx * extent, y: gradient.from.y + ny * extent)
        guard extent.isFinite, extent != 0, end.x.isFinite, end.y.isFinite,
              end != gradient.from else { return mapped }
        gradient.to = end
        return .linearGradient(gradient)
    }
}

/// A linear gradient: `start` at `from`, `end` at `to`, held beyond both, blended along the line
/// between them **in Oklab** (`ColorMath.mixOklab`, the mix the gradient map uses), so the middle is the
/// colour a person would call halfway rather than the muddy one a straight line through gamma-encoded
/// channels gives. **The two points are in the space of the fill's own path** — local space on a vector
/// canvas — so the gradient is placed on the drawing, not on the screen.
struct LinearGradientPaint: Codable, Equatable {
    var start: CodableColor
    var end: CodableColor
    var from: CGPoint
    var to: CGPoint

    /// Black to white — a gradient the artist can see the instant it lands. A mid-tone pair would read
    /// as a flat field until the ends were edited apart.
    static let defaultStart = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
    static let defaultEnd = CodableColor(red: 1, green: 1, blue: 1, alpha: 1)

    /// **The gradient a newly placed object starts as**: the default black-to-white ramp between two
    /// points. The one spelling of it, so the object Add lays down and the live picture of it while the
    /// pen is still dragging it out cannot start as different ramps.
    static func fresh(from: CGPoint, to: CGPoint) -> LinearGradientPaint {
        LinearGradientPaint(start: defaultStart, end: defaultEnd, from: from, to: to)
    }

    /// How many evenly spaced stops the Oklab ramp is handed to Core Graphics as — 256 intervals, one
    /// per 8-bit step of the ramp's length. Core Graphics can only interpolate in a straight line
    /// through the components it is given, so the curve has to be sampled finely enough that the
    /// straight lines hide inside it. MEASURED over eleven stop pairs against the exact mix at 4001
    /// positions: 17 stops are 23/255 away, 65 are 8, 129 are 4 and **257 are 2**; 513 are 1, which is
    /// only the two answers rounding to different bytes. Two is the most nobody can see, for half the
    /// work of the last step.
    static let rampStopCount = 257

    /// Where each of the `rampStopCount` stops sits along the ramp, 0 to 1.
    static let rampLocations: [CGFloat] = (0..<rampStopCount).map { CGFloat($0) / CGFloat(rampStopCount - 1) }

    /// The ramp as the flat RGBA component list `CGGradient` takes: the colour of each stop through
    /// Oklab and the alpha straight between the two ends, which is how the two-stop sRGB gradient this
    /// replaced treated it. Exactly `start` at the first stop and `end` at the last, because the
    /// Oklab round trip is byte-exact.
    var rampComponents: [CGFloat] {
        var components: [CGFloat] = []
        components.reserveCapacity(Self.rampStopCount * 4)
        for location in Self.rampLocations {
            let t = Double(location)
            let colour = ColorMath.mixOklab((r: start.red, g: start.green, b: start.blue),
                                            (r: end.red, g: end.green, b: end.blue), t)
            components += [CGFloat(colour.r), CGFloat(colour.g), CGFloat(colour.b),
                           CGFloat(start.alpha + (end.alpha - start.alpha) * t)]
        }
        return components
    }

    /// The direction of `from → to`, in radians. `0` runs left to right and a positive turn is
    /// clockwise in canvas (Y-down) space, the convention `ShapeGeometry.rotation` uses, so the number
    /// the panel shows means what it would mean on a shape. A collapsed gradient reads 0.
    var angle: CGFloat {
        let dx = to.x - from.x, dy = to.y - from.y
        return dx == 0 && dy == 0 ? 0 : atan2(dy, dx)
    }

    /// **Edge to edge of `rect` at any angle**, the way a CSS `linear-gradient` runs: every corner is
    /// projected onto the direction, and the two extreme projections are where the ramp starts and
    /// ends, so turning the direction never crops the gradient into a corner of itself. The line
    /// passes through the rect's centre.
    static func spanning(_ rect: CGRect, angle: CGFloat,
                         start: CodableColor = defaultStart, end: CodableColor = defaultEnd) -> LinearGradientPaint {
        let dx = cos(angle), dy = sin(angle)
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let reach = (abs(rect.width * dx) + abs(rect.height * dy)) / 2
        return LinearGradientPaint(start: start, end: end,
                                   from: CGPoint(x: centre.x - dx * reach, y: centre.y - dy * reach),
                                   to: CGPoint(x: centre.x + dx * reach, y: centre.y + dy * reach))
    }

    /// This gradient turned to `angle` and re-spanned over `rect`, colours kept. What the panel's angle
    /// slider writes: the stored form is two points, and a direction only means something against the
    /// extent it runs across.
    func turned(to angle: CGFloat, over rect: CGRect) -> LinearGradientPaint {
        Self.spanning(rect, angle: angle, start: start, end: end)
    }
}

/// A filled region stored as a vector path on a vector layer: the fill tool's output on a `.vector`
/// layer (a closed, possibly multi-loop contour with holes, archived as `UIBezierPath` data), and what
/// Add → Rectangle, Ellipse and Linear Gradient lay down. Painted with one flat colour or a gradient
/// (`FillPaint`).
struct VectorFillElement: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    /// Archiver data for the fill path (supports multi-subpath via UIBezierPath's NSSecureCoding).
    var pathData: Data
    var paint: FillPaint
    /// Additional opacity multiplier on top of the paint's own alpha (matches `VectorStroke.opacity`).
    var opacity: Double
    /// When true the path is rendered with the even-odd fill rule (used for clear-selection holes).
    var evenOddFill: Bool = false

    /// The animation group this element belongs to — KEYFRAMES.md §2.11 and §3.4. See
    /// `VectorStroke.animationGroupID`, which carries the argument; §3.4 rules it onto **every**
    /// element kind rather than only strokes, since a fill or a placed image is as movable as a line.
    /// Optional, so the synthesized decoder reads a file written before it existed.
    var animationGroupID: UUID? = nil

    init(path: CGPath, paint: FillPaint, opacity: Double = 1.0, evenOddFill: Bool = false) {
        self.pathData = Self.archived(path)
        self.paint = paint
        self.opacity = opacity
        self.evenOddFill = evenOddFill
    }

    /// A flat-colour fill, which is nearly every fill there is.
    init(path: CGPath, color: CodableColor, opacity: Double = 1.0, evenOddFill: Bool = false) {
        self.init(path: path, paint: .solid(color), opacity: opacity, evenOddFill: evenOddFill)
    }

    nonisolated var cgPath: CGPath? {
        Self.decodePath(pathData)
    }

    nonisolated static func decodePath(_ data: Data) -> CGPath? {
        guard let bezier = try? NSKeyedUnarchiver.unarchivedObject(ofClass: UIBezierPath.self, from: data) else { return nil }
        return bezier.cgPath
    }

    /// The flat colour, or nil when this fill is a gradient. The one door the colour-only controls
    /// (Change Colour) reach a fill through, so a gradient is out of their reach by the type rather
    /// than by a check somebody has to remember.
    var solidColor: CodableColor? {
        if case .solid(let color) = paint { return color }
        return nil
    }

    var gradient: LinearGradientPaint? {
        if case .linearGradient(let gradient) = paint { return gradient }
        return nil
    }

    /// **This fill with its geometry replaced and everything else kept** — id, opacity, rule and
    /// animation group, and the paint too unless a new one is handed in. It is what every site that
    /// rebuilds a fill from a mapped or cut `CGPath` calls, because restating the other fields by hand
    /// is how `animationGroupID` was dropped twice (KEYFRAMES.md §3.4).
    ///
    /// A cut half passes no paint: it is the same picture through a smaller window, so its gradient
    /// does not move. A fill carried through a map passes the paint carried through the same map.
    func reshaped(to path: CGPath, paint newPaint: FillPaint? = nil) -> VectorFillElement {
        var result = self
        result.pathData = Self.archived(path)
        if let newPaint { result.paint = newPaint }
        return result
    }

    private static func archived(_ path: CGPath) -> Data {
        (try? NSKeyedArchiver.archivedData(withRootObject: UIBezierPath(cgPath: path), requiringSecureCoding: true)) ?? Data()
    }

    // The wire form keeps what every earlier file wrote: a flat fill is a `color`, and a gradient is a
    // `gradient` with no `color` beside it. A document written before gradients decodes unchanged, and
    // a flat fill's payload is byte-for-byte what it was.
    private enum CodingKeys: String, CodingKey {
        case id, pathData, color, gradient, opacity, evenOddFill, animationGroupID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        pathData = try c.decode(Data.self, forKey: .pathData)
        if let gradient = try c.decodeIfPresent(LinearGradientPaint.self, forKey: .gradient) {
            paint = .linearGradient(gradient)
        } else {
            paint = .solid(try c.decode(CodableColor.self, forKey: .color))
        }
        opacity = try c.decode(Double.self, forKey: .opacity)
        evenOddFill = try c.decode(Bool.self, forKey: .evenOddFill)
        animationGroupID = try c.decodeIfPresent(UUID.self, forKey: .animationGroupID)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(pathData, forKey: .pathData)
        switch paint {
        case .solid(let color): try c.encode(color, forKey: .color)
        case .linearGradient(let gradient): try c.encode(gradient, forKey: .gradient)
        }
        try c.encode(opacity, forKey: .opacity)
        try c.encode(evenOddFill, forKey: .evenOddFill)
        try c.encodeIfPresent(animationGroupID, forKey: .animationGroupID)
    }
}

/// **A rectangle of pixels placed on a vector layer by a general affine** — the "placement group"
/// VIDEO.md §4.1 names, factored out when the video element became the second thing to hold it.
///
/// The four stored values plus the natural size are everything `placement`, `VectorCanvas.quad(of:)`,
/// `VectorCanvas.bounds(of:)` and `VectorCanvas.placed(_:through:)` read, so those four are written
/// once here rather than once per kind. That matters more than the lines it saves: they are the
/// **same** geometry, and two copies of `placement` that drifted by a sign would put a video's
/// membership quad somewhere its own picture is not.
///
/// It is deliberately not a requirement that the payload be *renderable* — a placed image carries its
/// pixels and a video carries a file name — because none of the four functions above touches pixels.
protocol PlacedRectangle {
    /// The picture's own pixel size, before any of the placement is applied. It is the rect
    /// `placement` maps: `CGRect(x: -width / 2, y: -height / 2, width: width, height: height)`.
    var naturalSize: CGSize { get }

    /// **The source's own pixels, counted** — what "one image pixel is one canvas pixel" is measured
    /// against. `naturalSize` is the size the placement maps, so it is the same number everywhere
    /// except a picture whose `UIImage.scale` is not 1, where it is the size in *points* and holds
    /// `scale` times too few pixels across.
    var pixelSize: CGSize { get }

    var transform: LayerTransform { get set }

    /// **How much wider than tall the placement is** — `ObjectTransformFrame.aspect`'s number, stored.
    /// 1 is a picture nobody has stretched, and the *area* factor stays in `transform.scale`, which is
    /// the geometric mean of the two axis scales. `ObjectTransformFrame.axisScales(scale:aspect:)` is
    /// the one place the pair is turned back into two axis scales, here as on the box.
    var aspect: CGFloat { get set }

    /// **The axis a stretch was made about** — LASSO_MOVE.md §5.20's second angle, stored. 0 for a
    /// placement nobody has stretched off-axis, where the map reduces to `R(rotation)·S` exactly.
    ///
    /// With `transform`'s four numbers and `aspect` this is six, which §5.20's own arithmetic says
    /// *is* a general affine — so nothing is left for a later stage to invent. (Distort is a
    /// homography and needs eight; it is stage 5 and is not reachable from here.)
    var stretchAxis: CGFloat { get set }

    /// **Whether the picture is reflected.** The seventh value, and it is a `Bool` rather than a
    /// seventh number because the six above are the SVD `R·S·R` with both scales positive, which
    /// covers exactly the affines whose determinant is positive. The other component of the group is
    /// that set composed with one reflection, so one bit is the whole of it.
    ///
    /// It flips the picture in **its own** space, before everything else (`placement` below), which is
    /// what makes Mirror-then-Mirror-back the original: `CanvasManager.applyToVectorFloat` maps the
    /// *lift's* element every nudge, so two presses hand this arm a delta with the reflection folded
    /// in twice, i.e. no reflection at all.
    ///
    /// Which axis it flips is free: `diag(-1, 1)` and `diag(1, -1)` differ by a half turn, and the
    /// half turn lands in `transform.rotation` when the pose is decomposed.
    var mirrored: Bool { get set }
}

extension PlacedRectangle {
    /// A video's and a stream's size *is* their pixels — see `VectorVideoElement.naturalSize`. A
    /// picture overrides this, because it carries a scale.
    var pixelSize: CGSize { naturalSize }

    /// **The one place the four fields become a matrix**, so the render, the membership quad and the
    /// lasso's own map cannot come to disagree about where the picture is. It maps the picture's
    /// centred rect — `CGRect(x: -size.width / 2, y: -size.height / 2, ...)` — into layer-local space.
    ///
    /// Built from `VectorCanvas.affine(from:aspect:stretchAxis:pivot:)` with a zero pivot, which is
    /// the same builder the Move box's pose goes through, and which spells `aspect == 1` and
    /// `stretchAxis == 0` as their shorter expressions rather than computing them — so an unstretched
    /// placement produces bit-for-bit the `translate · rotate · scale` `VectorImageElement` had
    /// before LASSO_MOVE.md §3 stage 3c.
    var placement: CGAffineTransform {
        let base = VectorCanvas.affine(from: transform, aspect: aspect, stretchAxis: stretchAxis,
                                       pivot: .zero)
        return mirrored ? Self.sourceFlip.concatenating(base) : base
    }

    /// **The picture's four corners in layer-local space** — `naturalSize`'s centred rectangle mapped
    /// by `placement`, in the order `CGPath(rect:)` walks it. The one place a placed rectangle's
    /// outline is derived, so the membership quad (`VectorCanvas.quad(of:)`) and the Move box
    /// (`MoveBoxInk`) read the rectangle the artist can see and cannot come to disagree about it.
    var corners: [CGPoint] {
        let half = CGSize(width: naturalSize.width / 2, height: naturalSize.height / 2)
        let t = placement
        return [CGPoint(x: -half.width, y: -half.height), CGPoint(x: half.width, y: -half.height),
                CGPoint(x: half.width, y: half.height), CGPoint(x: -half.width, y: half.height)]
            .map { $0.applying(t) }
    }

    /// The reflection `mirrored` means, in the picture's own space. See that field for why the axis is
    /// arbitrary.
    static var sourceFlip: CGAffineTransform { CGAffineTransform(scaleX: -1, y: 1) }
}

/// An imported image placed on a vector layer, movable/scalable/rotatable via its own transform.
/// `source` is runtime-only; persistence stores a file name + the transform (see `ProjectStore`).
///
/// **Its placement is a general affine as of LASSO_MOVE.md §3 stage 3c**, and the three fields that
/// make it one sit *beside* `transform` rather than inside it. `LayerTransform` is position, one
/// scale and one rotation — a similarity — and that is exactly what
/// `VectorCanvas.mapping(_:throughSimilarity:)` asserts it is handed and what the Move box's own pose
/// is; `ObjectTransformFrame` already holds `aspect` and `stretchAxis` beside a `LayerTransform` for
/// that reason, and this is the same split applied to the document rather than to the box. Widening
/// `LayerTransform` itself would give the box two homes for one number.
struct VectorImageElement: Identifiable, PlacedRectangle, Equatable {
    var id: UUID = UUID()
    var source: RasterSource
    var transform: LayerTransform
    var aspect: CGFloat = 1
    var stretchAxis: CGFloat = 0
    var mirrored: Bool = false

    /// Set once the element has been persisted, so save can reuse the same file.
    var fileName: String?

    /// The animation group this element belongs to — KEYFRAMES.md §2.11 and §3.4. See
    /// `VectorStroke.animationGroupID`, which carries the argument; §3.4 rules it onto **every**
    /// element kind rather than only strokes, since a fill or a placed image is as movable as a line.
    /// Optional, so the synthesized decoder reads a file written before it existed.
    var animationGroupID: UUID? = nil

    /// Presentation and raw layout are immutable metadata, never a pixel acquisition.
    var naturalSize: CGSize { source.size }
    var pixelSize: CGSize { CGSize(width: source.size.width * source.descriptor.scale, height: source.size.height * source.descriptor.scale) }

}

/// **An exact instant on a video's own clock** — VIDEO.md §4.1's *"as exact rationals"*, and §6's
/// audio seam depends on it being exact rather than on it being convenient.
///
/// A crop stored in *document frames* would move under a speed change and under a document
/// frame-rate change, and VIDEO.md §2.5 changes the block's length on purpose — so the two would
/// interact and the artist's crop would drift. A crop stored in `Double` seconds would drift a
/// different way: 1/30 s is not representable, and a clip cut at frame 900 and re-cut there a
/// hundred saves later would not land on the same source frame. The same argument produced
/// `AppleMovieWriter`'s `CMTime(value: index, timescale: fps)` on the export side
/// (`Platform/AppleMovieWriter.swift`), which this mirrors deliberately: the two ends of the app should
/// disagree about nothing.
///
/// **Normalised on construction, so `==` means what it says.** `2/4` and `1/2` are the same instant,
/// and a synthesized `Equatable` over the raw pair would call them different while `seconds` called
/// them equal — which is exactly the kind of two-answers-for-one-question a round-trip test cannot
/// see. Reducing by the gcd makes one representative per instant, and reducing costs one loop at a
/// construction that happens a handful of times per import.
///
/// Not `CMTime`: that type is not `Codable`, so it would need this struct as its DTO anyway, and
/// keeping CoreMedia out of `VectorLayer.swift` keeps the whole model compiling in the test target
/// without a framework the logic tier has no use for. Stage 3's reader converts at the boundary.
nonisolated struct SourceTime: Codable, Equatable {
    /// The numerator: how many `1 / timescale` units from the start of the source.
    let value: Int64
    /// The denominator, and always positive — a non-positive one is a division by zero waiting in
    /// `seconds`, so `init` traps on it and `init(from:)` rejects the file instead (see there).
    let timescale: Int32

    init(value: Int64, timescale: Int32) {
        precondition(timescale > 0,
                     "A source time's timescale is a denominator: \(timescale) is not a clock.")
        let divisor = Int64(Self.gcd(UInt128(value.magnitude), UInt128(timescale)))
        self.value = value / divisor
        self.timescale = Int32(Int64(timescale) / divisor)
    }

    /// The zero instant, i.e. the head of the source. `0/1` after normalisation, so every way of
    /// spelling zero compares equal to it.
    static let zero = SourceTime(value: 0, timescale: 1)

    /// The instant in seconds. Lossy by construction — this is for display and for handing to a
    /// decoder that wants a `Double`, never for storing back.
    var seconds: Double { Double(value) / Double(timescale) }

    /// `gcd(0, t) == t`, so a zero value normalises to `0/1` rather than dividing by zero, and the
    /// result is never 0 because `timescale > 0`. Taken over magnitudes so `Int64.min` cannot trap
    /// the way `abs` would.
    static func gcd(_ a: UInt128, _ b: UInt128) -> UInt128 {
        var a = a, b = b
        while b != 0 { (a, b) = (b, a % b) }
        return a
    }

    private enum CodingKeys: String, CodingKey { case value, timescale }

    /// **A file's timescale is untrusted input, and a bad one throws rather than trapping.** In the
    /// app a non-positive timescale is a programmer error and `init` says so; on disk it is a damaged
    /// or hostile file, and throwing here routes it through `VectorCanvasData.LossySlot` — which
    /// costs that one element and counts it as malformed, exactly like any other unreadable payload.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let value = try c.decode(Int64.self, forKey: .value)
        let timescale = try c.decode(Int32.self, forKey: .timescale)
        guard timescale > 0 else {
            throw DecodingError.dataCorruptedError(
                forKey: .timescale, in: c,
                debugDescription: "A source time's timescale must be positive; \(timescale) is not.")
        }
        self.init(value: value, timescale: timescale)
    }
}

/// **An imported video placed on a vector layer** — VIDEO.md §4.1, and the fifth `VectorElement`.
///
/// Geometrically it is `VectorImageElement`: a rectangle of pixels under a general affine, which is
/// why both conform to `PlacedRectangle` and why every geometry arm in this file treats the two the
/// same. What it adds is a **time axis** — the source binding below — and that is the whole of the
/// difference.
///
/// **`assetURL` is the runtime resource and `assetFileName` is the persisted one**, the same split
/// `VectorImageElement` draws between `image` and `fileName`. A video's payload is a file rather
/// than a decoded picture, so what a load resolves is a path: `VectorCanvasData.VideoRef` stores the
/// name and `ProjectStore` turns it back into a URL inside the package, dropping the element and
/// counting the loss when the file is not there — the same degradation a missing PNG already gets.
///
/// **No decoded frame and no frame map here.** VIDEO.md stage 2 is the model; §4.3's
/// `documentFrame → sourceTime` map and the `AVAssetReader` behind it are stage 3, and they read
/// these fields rather than adding any.
struct VectorVideoElement: Identifiable, PlacedRectangle, Equatable {
    var id: UUID = UUID()

    /// **Where the bytes are right now.** Runtime-only and never persisted — `assetFileName` is what
    /// a file records, and the package it names moves (`ProjectStore.writeAtomically` stages a new
    /// package and swaps), so an absolute path is only ever true of the load that produced it.
    var assetURL: URL

    /// The copied source's name inside the project package. VIDEO.md §6 rules that the file is copied
    /// **whole** — every track, audio included — because audio cannot be recovered from a
    /// re-encoded video-only asset once the original is gone.
    var assetFileName: String

    /// **The source's own pixel dimensions.** Stored rather than read from the asset, because a
    /// placement has to be expressible with no decoder present: `placement` maps a rect of this size,
    /// and stage 2 renders, hit-tests and lasso-tests a video without opening the file at all.
    ///
    /// (VIDEO.md §4.1 lists neither this nor anything like it. It is the one field the survey missed:
    /// an image gets its size free with its pixels and a video does not, so without it the element
    /// cannot say where its own rectangle is.)
    var naturalSize: CGSize

    /// **The crop, in source time** — VIDEO.md §2.2's edge drag writes these two, and §4.1 explains
    /// at length why they are not document frames.
    var sourceStart: SourceTime
    var sourceEnd: SourceTime

    /// How fast the footage runs against the document's clock — VIDEO.md §2.5, and §4.3's frame map
    /// is the one place it is read. A **property of the element rather than of the crop** (§6), so
    /// audio can later read the same field and decide independently about pitch.
    var speed: Double = 1

    var transform: LayerTransform
    var aspect: CGFloat = 1
    var stretchAxis: CGFloat = 0
    var mirrored: Bool = false

    /// The animation group this element belongs to — KEYFRAMES.md §3.4 rules it onto **every** element
    /// kind, and a video is as movable as a placed photo.
    var animationGroupID: UUID? = nil

    /// **The document's own fps at the instant this video was inserted** — TODO (105), the owner:
    /// *"When the fps is set to 12fps instead of 24 and it has an inserted video, then that video
    /// should play twice as slow, not the same speed regardless of what fps you set."*
    ///
    /// §4.3's frame map used to read the document's *live, current* fps as its `documentFPS`
    /// denominator, at every call site, every time. Since a document frame is itself reached by a
    /// playback clock advancing at that same live fps, `elapsed / documentFPS` is `elapsed`'s own
    /// wall-clock seconds **by construction** — the map always answered "the same real-world instant
    /// this many seconds in", whatever the artist set the scene's fps to. That is exactly the bug: a
    /// video's presented speed must instead come from a rate fixed at the moment it was mapped in, so
    /// that lowering the scene's fps later stretches the same document-frame span over more wall-clock
    /// time without moving the video any further into its own footage — the owner's "twice as slow".
    ///
    /// Nil for a video this build inserted before this field existed, or for one a document with no
    /// video ever wrote at all (VIDEO.md's own header: no build has shipped one yet) — `resolvedFrameRate`
    /// is where "no stored rate" becomes 24, once, rather than a `?? 24` repeated at every reader.
    var mappedFrameRate: Int? = nil

    /// `mappedFrameRate`, with the one fallback TODO (105) names for a video that predates the field.
    /// Every §4.3 call site reads this — never `mappedFrameRate` and never a document's live fps —
    /// so a crop drag, an Adjust Speed choice and a played/baked frame all agree about which rate this
    /// element's footage is mapped at.
    var resolvedFrameRate: Int { Self.resolvedFrameRate(mappedFrameRate) }

    static func resolvedFrameRate(_ stored: Int?) -> Int { stored ?? 24 }

    /// **The source frame this element is showing right now** — stage 3, and runtime-only in
    /// `assetURL`'s exact sense: it is never persisted, never compared and never carried by a copy
    /// that outlives one render.
    ///
    /// **The frame is a slot on the element rather than a `.image` substituted for it, and that is
    /// the whole reason a video keeps its own draw arm.** Swapping in a `VectorImageElement` would
    /// have been shorter, and it would have moved the picture: an image draws at `image.size` while a
    /// video's placement maps `naturalSize`, so a decoded buffer that disagreed with the stored size
    /// by a pixel would land somewhere the lasso's own quad is not. Here `draw(video:into:)` fills
    /// the *identical* rect whether the frame arrived or not — see there — so what the artist
    /// lassoes stays what the artist can see, and the stage-2 placeholder is simply the
    /// not-decoded-yet state rather than a separate code path.
    ///
    /// Nil everywhere but inside `CanvasManager.videoCelContent`'s render thunk, which resolves it
    /// per frame from `VideoFrameSource` and throws the whole element copy away afterwards.
    var displayFrame: UIImage? = nil
}

/// **A live picture of a computer's screen placed on a vector layer** — STREAM.md §5.1, and the
/// sixth `VectorElement`.
///
/// Geometrically it is `VectorVideoElement` again: a rectangle of pixels under a general affine,
/// conforming to `PlacedRectangle` so the Move box, the lasso's membership rules and every geometry
/// arm in this file treat it exactly as they treat a placed photo or a video. What it adds is a
/// **source that is a network address rather than a file**, and a picture that changes without any
/// edit having been made — which is the whole of what makes it different, and the reason
/// `VectorCanvas.setStreamFrame(id:image:index:)` exists beside the ordinary mutation seams.
///
/// **`displayFrame` is runtime-only and never persisted**, in `VectorVideoElement.displayFrame`'s
/// exact sense: the newest decoded frame the coordinator has handed this element, drawn by
/// `draw(stream:into:)` into the identical rect the placeholder fills, so what the artist lassoes is
/// what the artist can see whether or not the laptop has sent anything yet. The persisted twin is
/// `VectorCanvasData.StreamRef`.
///
/// **`isFrozen` is STREAM.md §5.4's Freeze** — a viewing state persisted with the document and never
/// an undo step, written through `VectorCanvas.setStreamFrozen(id:_:)`; the coordinator's tick skips
/// a frozen element and the picture it holds is what Convert to Drawing bakes. **`lastFrameFileName` is
/// §5.6's last picture**: the name of the JPEG the last *save* wrote beside the placed images, from
/// which `displayFrame` is loaded on the next open so the layer looks as it last did before the
/// laptop answers. Both were carried by stage 1 unused, so a document it wrote reads back without a
/// migration.
struct VectorStreamElement: Identifiable, PlacedRectangle, Equatable {
    var id: UUID = UUID()

    /// **The laptop's reported picture size**, updated on every STATUS. `placement` maps a rect of
    /// this size, so a stream with no frame yet still has a rectangle to draw, hit-test and lasso.
    var naturalSize: CGSize

    /// Where the streamer is — a MagicDNS name or a Tailscale IP, and the `paintstream/1` port.
    /// Together they name the `ScreenStreamClient` this element reads from; two elements with the
    /// same pair share one connection (STREAM.md §6).
    var host: String
    var port: UInt16

    /// What the laptop said it is sending — the source's `name` from STATUS, for the stage-2 bar.
    var sourceLabel: String

    /// STREAM.md §5.4. See the type's header.
    var isFrozen: Bool = false
    /// Display-only compositing at this element’s layer, persisted per stream.
    var rendersInPlace: Bool = false

    /// STREAM.md §5.6 — the JPEG the last save wrote for this element, or nil for one never saved
    /// with a picture. **Written by the save alone**, never by a freeze, a bake or a disconnect:
    /// `ProjectStore` stages a whole package on every save and swaps it in by rename, so a file
    /// written outside a save is in no package the next load reads. The events those sections name
    /// all leave the picture in `displayFrame`, which is what the save encodes.
    var lastFrameFileName: String? = nil

    var transform: LayerTransform
    var aspect: CGFloat = 1
    var stretchAxis: CGFloat = 0
    var mirrored: Bool = false

    /// KEYFRAMES.md §3.4 rules the group tag onto every element kind; a stream is as movable as a
    /// placed photo.
    var animationGroupID: UUID? = nil

    /// **The newest frame the coordinator has delivered**, or nil before the first one arrives and
    /// on every load. Never encoded, never compared, and written through
    /// `VectorCanvas.setStreamFrame(id:image:index:)` rather than through `elements =`, because a
    /// frame arriving is not an edit — see that method for what it does and does not invalidate.
    /// **Shared by every copy of this element** — see `StreamPicture` for why a picture stored in
    /// the value itself was a leak.
    var picture = StreamPicture()
    var displayFrame: UIImage? { picture.frame }
}

/// **The picture a stream shows, held by reference so every copy of the element shows the one
/// newest frame.**
///
/// `VectorStreamElement` is a value, copied into every undo step that snapshots its list, into the
/// neighbours a split makes, into a lasso move's float. A frame stored *in* the value went with
/// each copy — and the frame is a wrap of one of VideoToolbox's pool buffers
/// (`H264StreamDecoder.latestImage`), not a copy of its pixels, so every undo step recorded while
/// the laptop streamed pinned one 1080p buffer for the life of the stack, unbudgeted
/// (`VectorElement.byteCost` counts a stream as an address, correctly: the stack does not own the
/// picture). Through a shared box every copy pins one buffer between them, an undo puts back a list
/// whose stream shows the newest picture rather than the one from before the edit, and a split's
/// two halves cannot disagree about what the laptop is showing. **A freeze detaches the box**
/// (`VectorCanvas.setStreamFrozen`), so a frozen element's picture stops while its neighbours' go
/// on; Convert to Drawing copies the pixels (`CanvasManager.streamSnapshot`), so a placed image pins
/// nothing either.
///
/// `index` is the decoder's frame index the picture came with — 0 for a picture the load put back
/// — and is what `VectorCanvas.setStreamFrame` compares to tell a new frame from one it has already
/// been told about. Locked, because the walk reads `frame` off the main thread while the tick
/// writes it on the main actor.
nonisolated final class StreamPicture {
    private let lock = NSLock()
    private var _frame: UIImage?
    private var _index = 0

    init(frame: UIImage? = nil, index: Int = 0) {
        _frame = frame
        _index = index
    }

    var frame: UIImage? {
        lock.lock(); defer { lock.unlock() }
        return _frame
    }

    var index: Int {
        lock.lock(); defer { lock.unlock() }
        return _index
    }

    func set(_ frame: UIImage?, index: Int) {
        lock.lock(); defer { lock.unlock() }
        _frame = frame
        _index = index
    }
}

/// A stream's picture is the one shared box: two elements show the same picture only when they hold the same
/// one, and a freeze detaches it — so identity is what equality means here, and a frame arriving is not an edit.
extension StreamPicture: Equatable {
    static func == (lhs: StreamPicture, rhs: StreamPicture) -> Bool { lhs === rhs }
}

/// One entry in a `VectorCanvas`'s display list, drawn back to front. Not three parallel arrays,
/// because z-position is what an eraser needs: an `.erase` stroke lowers the alpha of everything
/// beneath it in this list.
///
/// Not `Codable`: `.image`'s payload holds a runtime `UIImage`. Persistence has its own ordered
/// representation that stores images by file name — see `VectorCanvasData.ElementData`.
enum VectorElement: Identifiable, Equatable {
    case stroke(VectorStroke)
    case fill(VectorFillElement)
    case image(VectorImageElement)
    /// A live text object — `ADD_TEXT.md` stage 3. **The only case whose payload is already its own
    /// persisted form**: it holds no runtime resource, so unlike `.image` it needs none of the
    /// `ImageRef` / `<project>/images/` machinery, and `VectorCanvasData.ElementData.text` stores the
    /// very same value inline.
    case text(VectorTextElement)
    /// An imported video — VIDEO.md stage 2. **Geometrically a placed image with a time axis**: it
    /// shares `PlacedRectangle` with `.image`, so every arm in this file that is about *where the
    /// rectangle is* treats the two alike, and the arms that are about *ink* — the vector eraser's
    /// split, interpolation's warp, a recolour — refuse it in as many words. Its payload holds a file
    /// name rather than pixels, so it needs `ProjectStore`'s asset machinery the way `.image` does.
    case video(VectorVideoElement)
    /// A live screen stream — STREAM.md §5.1. **A placed rectangle wherever an arm is about the
    /// rectangle, and refused wherever `.video` is refused**: the lasso never splits it, Change
    /// Colour skips it, interpolation passes it through unwarped, and it contributes no
    /// registration points. Its payload holds an address rather than a file, so unlike `.video` it
    /// needs none of `ProjectStore`'s asset machinery — there is nothing to copy into the package.
    case stream(VectorStreamElement)

    var id: UUID {
        switch self {
        case .stroke(let stroke): return stroke.id
        case .fill(let fill): return fill.id
        case .image(let image): return image.id
        case .text(let text): return text.id
        case .video(let video): return video.id
        case .stream(let stream): return stream.id
        }
    }

    var stroke: VectorStroke? {
        if case .stroke(let stroke) = self { return stroke }
        return nil
    }

    var fill: VectorFillElement? {
        if case .fill(let fill) = self { return fill }
        return nil
    }

    var image: VectorImageElement? {
        if case .image(let image) = self { return image }
        return nil
    }

    var text: VectorTextElement? {
        if case .text(let text) = self { return text }
        return nil
    }

    var video: VectorVideoElement? {
        if case .video(let video) = self { return video }
        return nil
    }

    var stream: VectorStreamElement? {
        if case .stream(let stream) = self { return stream }
        return nil
    }

    /// **Whether this element is reference — shown on the canvas and in no picture the document
    /// keeps** (STREAM.md §2.13). Only a live screen stream is: its pixels belong to the computer,
    /// they change without an edit, and the owner ruled them out of the bake. Every render the
    /// document keeps draws `[VectorElement].withoutReference`; the layer's host draws all of it.
    var isReference: Bool {
        if case .stream = self { return true }
        return false
    }

    /// **A copy of this element fit to live in a different cel** — a fresh `id`, and no group tags.
    ///
    /// **Element ids are unique within a cel, not within a document**, so copying a display list from
    /// one cel into another without minting new ones can put two elements with one id in a single
    /// list. Everything that resolves an element by id — the eraser's split, a lasso's membership
    /// set, a text re-edit, `suppressedElementIDs` — then finds whichever comes first.
    ///
    /// **The group tag goes for a second reason and it is the quieter one.** `animationGroupID` says
    /// which elements a transform channel carries, and names a group belonging to the cel the element
    /// came *from*. Kept, it would silently enrol the incoming ink in whatever the destination cel's groups of the same
    /// id happen to be, or leave a tag pointing at a group that no longer exists anywhere. Untagged is
    /// what a drawing that has just arrived actually is.
    func adoptedByAnotherCel() -> VectorElement {
        switch self {
        case .stroke(var stroke):
            stroke.id = UUID(); stroke.animationGroupID = nil
            return .stroke(stroke)
        case .fill(var fill):
            fill.id = UUID(); fill.animationGroupID = nil
            return .fill(fill)
        case .image(var image):
            image.id = UUID(); image.animationGroupID = nil
            return .image(image)
        case .text(var text):
            text.id = UUID(); text.animationGroupID = nil
            return .text(text)
        case .video(var video):
            video.id = UUID(); video.animationGroupID = nil
            return .video(video)
        case .stream(var stream):
            stream.id = UUID(); stream.animationGroupID = nil
            return .stream(stream)
        }
    }

    /// **This element under a fresh id and nothing else changed** — KEYFRAMES.md §6's rule that a
    /// bake mints ids *"unlike every existing copy path"*, for the ink a bake carries across as well
    /// as for the picture it converts.
    ///
    /// **Not `adoptedByAnotherCel()`, and the difference is the group tags.** That one is for a
    /// drawing that has *arrived* in a cel it was not drawn in, so its tags would name a stranger's
    /// groups; a baked element stays in the cel its animation lived on, and its `animationGroupID`
    /// still says which of the artist's groups it belongs to — the same reason `bakeVideoToCels`
    /// carries the tag onto the image it writes. What the two share is the id: a bake writes one
    /// display list into *n* cels, and elements aliasing one id across them is exactly what §6 warns
    /// against.
    func reidentified() -> VectorElement {
        switch self {
        case .stroke(var value): value.id = UUID(); return .stroke(value)
        case .fill(var value): value.id = UUID(); return .fill(value)
        case .image(var value): value.id = UUID(); return .image(value)
        case .text(var value): value.id = UUID(); return .text(value)
        case .video(var value): value.id = UUID(); return .video(value)
        case .stream(var value): value.id = UUID(); return .stream(value)
        }
    }

    /// **The element with each of its colours taken through `transform`, or nil when it has none** —
    /// the one place that says which fields of which kind *are* colours, so a recolour (the Select
    /// panel's Colour) and a Bake cannot disagree about it, and a new element kind has to decide here.
    ///
    /// - A **paint stroke** has one: its ink. An **erase stroke** has none — `.destinationOut` reads
    ///   only alpha, so recolouring one changes no pixel.
    /// - A **flat fill** has one. A **gradient fill** has two, `start` then `end`, and keeps its ramp.
    /// - **Text** has one: its recipe's.
    /// - A placed **image**, a **video** and a **stream** have none: a picture is pixels or a file, not a
    ///   colour field (a Bake takes an image's pixels through their own route).
    ///
    /// The whole `CodableColor` goes through `transform`, alpha included; a caller that means to keep
    /// the element's own alpha says so in its closure.
    func mappingColours(_ transform: (CodableColor) -> CodableColor) -> VectorElement? {
        switch self {
        case .stroke(var stroke):
            guard stroke.composite == .paint else { return nil }
            stroke.color = transform(stroke.color)
            return .stroke(stroke)
        case .fill(var fill):
            switch fill.paint {
            case .solid(let colour):
                fill.paint = .solid(transform(colour))
            case .linearGradient(var gradient):
                gradient.start = transform(gradient.start)
                gradient.end = transform(gradient.end)
                fill.paint = .linearGradient(gradient)
            }
            return .fill(fill)
        case .text(var text):
            text.recipe.color = transform(text.recipe.color)
            return .text(text)
        case .image, .video, .stream:
            return nil
        }
    }

    /// Every colour `mappingColours` reaches, in the order it reaches them — empty exactly where it
    /// answers nil. Read through the same switch rather than a second one, so the colours an element is
    /// read as and the colours it is rewritten through cannot come apart.
    var colours: [CodableColor] {
        var found: [CodableColor] = []
        _ = mappingColours { found.append($0); return $0 }
        return found
    }

    /// The element's placement when it *has* one — the three kinds that are a rectangle of pixels
    /// under an affine, and nil for the three that are ink.
    ///
    /// It exists so `VectorCanvas`'s geometry arms can say "a placed rectangle" once instead of
    /// spelling `.image`, `.video` and `.stream` three times each; every one of them was a literal
    /// duplicate before, and a duplicate is how the kinds come to disagree about where a picture is.
    var placedRectangle: (any PlacedRectangle)? {
        switch self {
        case .image(let image): return image
        case .video(let video): return video
        case .stream(let stream): return stream
        case .stroke, .fill, .text: return nil
        }
    }
}

/// **What an undo step's element edit retains, priced in bytes** — the step holds a
/// `VectorElementsDelta`, so what it costs is the elements the edit removed and the ones it inserted:
/// their slots in the two arrays, plus the geometry buffers one side owns and the other does not.
/// Never the cel's other elements, which the step does not hold.
enum VectorUndoCost {
    /// One edit, priced without recording it — the pre-flight a fill mend and the clipboard make.
    static func bytes(from: [VectorElement], to: [VectorElement]) -> Int {
        bytes(of: [VectorElementsDelta(from: from, to: to)])
    }

    /// Several canvases changed by one action may share a retained ancestor. Price that payload
    /// once across the action while preserving the measured per-array slot cost.
    static func bytes(of deltas: [VectorElementsDelta]) -> Int {
        let removed = deltas.map(\.removed), inserted = deltas.map(\.inserted)
        // The snapshots keep every backing owner alive while operation-local borrow keys are used.
        // These keys never leave this call, enter an undo closure, or dereference a borrowed address.
        return withExtendedLifetime((removed, inserted)) {
            let before = Payloads(removed), after = Payloads(inserted)
            let slots = (removed + inserted).reduce(0) {
                UndoCost.addingCost($0, UndoCost.payloadBytes(count: $1.count, stride: MemoryLayout<VectorElement>.stride))
            }
            let gone = before.owned.reduce(0) { UndoCost.addingCost($0, after.owned[$1.key] == nil ? $1.value : 0) }
            let arrived = after.owned.reduce(0) { UndoCost.addingCost($0, before.owned[$1.key] == nil ? $1.value : 0) }
            return [slots, gone, arrived, before.unshared, after.unshared].reduce(0, UndoCost.addingCost)
        }
    }

    /// The step's `spillables`: the placed pictures one side holds and the other does not, **and the
    /// deltas' elements themselves**, which `UndoHistory` writes to disk past the newest steps.
    static func kept(of deltas: [VectorElementsDelta]) -> [any UndoSpillable] {
        let pictures = RasterUndoCost.kept(from: RasterUndoCost.sources(elements: deltas.map(\.removed)),
                                           to: RasterUndoCost.sources(elements: deltas.map(\.inserted)))
        return pictures + deltas.map(\.storage).filter(\.canSpill).map { $0 as any UndoSpillable }
    }

    private enum Identity: Hashable {
        case buffer(address: UInt, bytes: Int)
    }

    /// Payload bytes, not allocator capacity/object headers. There is one visit per stored buffer,
    /// independent of sample count; no numeric equality, packing, path decode or effective walk.
    private struct Payloads {
        var owned: [Identity: Int] = [:]
        // Small inline values and opaque/noncontiguous storage have no provable heap identity.
        // Conservatively charge their logical payload per snapshot rather than inventing sharing.
        var unshared = 0

        init(_ lists: [[VectorElement]]) {
            for elements in lists {
                for element in elements {
                    switch element {
                    case .stroke(let stroke):
                        include(stroke.samples)
                        include(stroke.lattice)
                        if let rest = stroke.restWalk { include(rest.samples); include(rest.lattice) }
                        if let placement = stroke.placement,
                           case .retained(let samples, let lattice, _) = placement.source {
                            include(samples)
                            include(lattice)
                        }
                        if let thresholds = stroke.sampleVisibilityThresholds {
                            unshared = UndoCost.addingCost(unshared, UndoCost.payloadBytes(count: thresholds.count, stride: MemoryLayout<(Int, CGFloat)>.stride))
                        }
                    case .fill(let fill): include(fill.pathData)
                    case .text(let text): include(text.recipe.string)
                    case .image, .video, .stream: break // Immutable sources are priced together across all tiers.
                    }
                }
            }
        }

        private mutating func include(_ samples: StrokeSamples) {
            if let bytes = samples.packedBytes { include(bytes); return }
            include(samples.positions)
            for channel in samples.storedChannels { include(samples.storedValues(channel)) }
        }

        private mutating func include(_ lattice: DabLattice?) {
            guard let lattice else { return }
            include(lattice.samples)
            include(lattice.parameters)
        }

        private mutating func include<T>(_ array: [T]) {
            guard !array.isEmpty else { return }
            let visited: Void? = array.withContiguousStorageIfAvailable { buffer in
                include(buffer.baseAddress.map { UnsafeRawPointer($0) }, bytes: UndoCost.payloadBytes(count: buffer.count, stride: MemoryLayout<T>.stride))
            }
            if visited == nil { unshared = UndoCost.addingCost(unshared, UndoCost.payloadBytes(count: array.count, stride: MemoryLayout<T>.stride)) }
        }

        private mutating func include(_ data: Data) {
            // Any inline representation must fit inside the value itself. Its borrow may point at
            // reused stack scratch, so even byte-identical small values never get an address key.
            guard data.count > MemoryLayout<Data>.size else { unshared = UndoCost.addingCost(unshared, data.count); return }
            data.withUnsafeBytes { buffer in include(buffer.baseAddress, bytes: buffer.count) }
        }

        private mutating func include(_ string: String) {
            let count = string.utf8.count
            guard count > MemoryLayout<String>.size else { unshared = UndoCost.addingCost(unshared, count); return }
            let visited: Void? = string.utf8.withContiguousStorageIfAvailable { buffer in
                include(buffer.baseAddress.map { UnsafeRawPointer($0) }, bytes: buffer.count)
            }
            if visited == nil { unshared = UndoCost.addingCost(unshared, count) }
        }

        private mutating func include(_ address: UnsafeRawPointer?, bytes: Int) {
            guard let address, bytes > 0 else { return }
            owned[.buffer(address: UInt(bitPattern: address), bytes: bytes)] = bytes
        }
    }
}

/// **Which of three rules decides what a lasso move carries** — how much of a drawing travels when
/// the loop covers only part of it.
///
/// The owner, 2026-08-28: *"There should be an option of three where instead of cutting the lines
/// outside the selection, it moves all the lines including the ones partially inside the selection,
/// or only the ones fully inside. The third option is the current behaviour."* (TODO item (20).)
///
/// **Ordered by how much travels, with the default in the middle**, which is what lets the picker
/// read as a dial rather than as three unrelated buttons: `enclosed` takes the least, `cutting`
/// takes exactly what is inside, `touching` takes the most. `.cutting` is the default and is
/// bit-for-bit the behaviour that shipped, so nothing changes until the artist touches the picker.
///
/// **The two new modes are cheaper and safer than the one that ships**, which inverts the usual
/// expectation: neither cuts anything, so there is no bisection, no boundary dab, no fresh ids, no
/// lattice re-keying and — the one that matters — no interpolation-tier demotion, since the stroke
/// count is unchanged. `VectorCanvas.liftWholeCel` is the working proof that a float which splits
/// nothing shares every nudge, bake and teardown path with one that does.
///
/// **Not saved across launches, deliberately** (owner's ask, 2026-08-28): this is per-drawing intent.
/// Storing it would make *last used* the default, which is not what was asked for. It lives on
/// `CanvasManager.selectionMembership` for the length of a session and nowhere else.
enum LassoMembership: String, CaseIterable, Identifiable {
    /// **Enclosed** — only what lies *entirely* inside the loop travels, whole and uncut. A stroke
    /// that pokes out anywhere is left where it is.
    ///
    /// This is the one mode that can catch nothing on a loop full of ink, which is why
    /// `CanvasManager.beginVectorLassoMove` says so rather than failing silently: LASSO_MOVE.md
    /// §5.9's silent empty lasso was over blank paper, where the artist can see the reason.
    case enclosed
    /// **Cut** — the shipped rule, and the default. A stroke crossing the loop is cut in two at the
    /// boundary and the inside piece travels (LASSO_MOVE.md §5.1–5.2); a fill loses the chunk that
    /// was inside; and text and a placed image, which cannot be cut, keep the **centre** rule that
    /// has always been the cut rule rounded to the nearest whole object.
    case cutting
    /// **Touching** — anything the loop touches at all travels, whole and uncut, ink outside the
    /// loop included. This is `VectorCanvas.elementIDs(insideLocalPath:)`'s existing predicate, the
    /// one item (19)'s Change Colour already uses, with images and text answered by their own quad
    /// rather than their centre.
    case touching

    var id: String { rawValue }

    /// The segment's label. Three words the artist can hold in their head, not the internal names.
    var displayName: String {
        switch self {
        case .enclosed: return "Enclosed"
        case .cutting:  return "Cut"
        case .touching: return "Touching"
        }
    }

    /// Whether this mode cuts geometry at the boundary. Only `.cutting` does, and that is the whole
    /// difference in the engine: the other two classify and lift, and change no element at all.
    var cutsAtTheBoundary: Bool { self == .cutting }
}

/// How much fidelity a render is asked for. `.preview` stamps one stroked `CGPath` per stroke instead
/// of hundreds of dabs — ~100x cheaper, which is what makes scrubbing usable — at the cost of per-dab
/// pressure ramping, scatter, rotation jitter, and dab alpha build-up. Shape, position, colour,
/// blend mode and the eraser's punch are preserved.
enum RenderQuality {
    case full
    case preview
}

/// The ordered vector content of one cel on a `.vector` layer, in canonical canvas coordinates.
/// A class because it is a persistent mutable buffer the
/// drawing surface stamps into; renders on demand to a canvas-native `UIImage` displayed with
/// nearest-neighbor magnification, so it stays pixelated when zoomed even though the source is
/// resolution-independent.
nonisolated final class VectorCanvas {
    /// Stable owner identity for cache keys after an ephemeral staged owner has been released.
    let residencyID = UUID()

    /// A canvas that is gone leaves no leaf tiles behind (`VectorLeafTiles.forget`) — file deletes, so R3's.
    deinit {
        if let cachedIndex { StrokeWindow.shared.drop(cachedIndex) }
        let canvas = residencyID
        guard VectorLeafTiles.shared.holdsTiles(of: canvas) else { return }
        Scheduler.shared.submit(Job(key: JobKey("VectorLeafTiles.forget", canvas), jobClass: .later, name: "leaf tiles gone",
                                    work: { _ in VectorLeafTiles.shared.forget(canvas: canvas) }, land: { _ in }))
    }
    let size: CGSize

    /// Guards `_elements` and `cachedImage`. Live drawing mutates this canvas on the main
    /// thread, but `render()` is also reached from a background queue (the interactive fill's
    /// reference composite), which would otherwise race the array read.
    ///
    /// **It guards the bookkeeping and never the pixels, and that distinction is the whole of why an
    /// undo is not a lag spike.** This lock used to be held across `renderLocked` — an
    /// O(canvas-pixel) rasterize — so `restoreElements(_:changedInk:)`, which undo and redo reach
    /// synchronously *on the main thread*, blocked for as long as a background render happened to be
    /// running. MEASURED on the owner's iPad 9 at 6000×6000: an undo tap 110–220 ms after the finger
    /// left the glass, against 10–20 ms for taps that raced nothing. Every acquisition below is now
    /// O(element count) at worst, and a render's pixels are drawn with this one released — see
    /// `rasterize(quality:requestedResolution:requiring:)`.
    ///
    /// Non-reentrant: every private/`static` helper below is only called from a method already
    /// holding this lock. The stored-property accessors are the public seam that locks.
    private let lock = NSLock()

    /// **The native walk in flight, and who it is for** — what replaced a lock held across the walk
    /// (SCHEDULER_DESIGN.md §2, "no lock across a walk").
    ///
    /// Two threads want a vector cel's pixels at pen-up — `StrokeCanvasView.startVectorRender` and the
    /// compositor's snapshot (`Frozen`) — and they must not both walk it: twice the dabs, and two
    /// writers of one picture. So one native walk runs at a time per canvas, and a second request
    /// **joins** it: it waits for that walk, then finds the memo. But a lock across the walk also made
    /// an answer (R1, an Undo's repair) wait behind a bake's walk of the same cel (R3) for up to 640 ms.
    /// So a request of a **higher class pre-empts**: it cancels the walk in flight at its next
    /// checkpoint and walks itself, and the pre-empted caller joins it in turn. Guarded by `walkGate`,
    /// which nothing holds across a walk and which is never taken under `lock`.
    private let walkGate = NSCondition()
    private var walkInFlight: (token: CancelToken, jobClass: JobClass)?
    /// Callers waiting for the turn, by class.
    private var walkWaiters: [JobClass: Int] = [:]
    /// Walks a higher class cancelled to walk itself — the count "R1 waits behind R3: 0" is read off.
    /// Guarded by `walkGate`.
    private(set) var walksPreempted = 0
    /// The turn, for a diagnostic: the class walking (`-` for none), whether a cancel was asked, and the
    /// waiters by class.
    var walkTurnField: String {
        walkGate.lock(); defer { walkGate.unlock() }
        let walking = walkInFlight.map { "\($0.jobClass)\($0.token.isCancelled ? "x" : "")" } ?? "-"
        let waiting = walkWaiters.filter { $0.value > 0 }.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "+")
        return walking + "/" + (waiting.isEmpty ? "-" : waiting)
    }
    /// Whether a native walk is in flight — a test's view of the turn.
    var hasWalkInFlight: Bool {
        walkGate.lock(); defer { walkGate.unlock() }
        return walkInFlight != nil
    }

    /// The one z-ordered display list, drawn back to front. See `VectorElement` for why not three
    /// parallel arrays, and `renderLocalContent()` for how it is walked.
    private var _elements: [VectorElement]
    /// Backing store for `suppressedElementIDs`/`editingElementID`; see there.
    private var _suppressedElementIDs: Set<UUID> = []

    /// The display list itself. Kind-filtered accessors below expose its individual object types.
    var elements: [VectorElement] {
        get { lock.lock(); defer { lock.unlock() }; return _elements }
        set {
            lock.lock()
            defer { lock.unlock() }
            _elements = newValue
            // These four setters deliberately do not invalidate — callers follow with
            // `bumpVersion()` — but they *do* move the list, and a base whose prefix claim has
            // quietly stopped being true is the one failure mode that draws a wrong picture rather
            // than a stale one. Dropping it here costs a store and needs no caller to remember.
            dropIncrementalBase()
        }
    }

    // MARK: - Kind-filtered compatibility accessors
    //
    // Getters filter the display list; setters splice **positionally** — the i-th element of that kind
    // is replaced where it already sits — so a get→set round trip is the identity even for a kind that
    // is interleaved with others, which fills and text both are (`addFill`, `upsertText`). See
    // `splicing` for the two ragged cases. Setters do not invalidate — callers follow with
    // `bumpVersion()`.

    var strokes: [VectorStroke] {
        get { lock.lock(); defer { lock.unlock() }; return _elements.compactMap(\.stroke) }
        set {
            lock.lock()
            defer { lock.unlock() }
            _elements = Self.splicing(_elements, kind: .stroke, with: newValue.map { .stroke($0) })
            dropIncrementalBase()
        }
    }

    var fills: [VectorFillElement] {
        get { lock.lock(); defer { lock.unlock() }; return _elements.compactMap(\.fill) }
        set {
            lock.lock()
            defer { lock.unlock() }
            _elements = Self.splicing(_elements, kind: .fill, with: newValue.map { .fill($0) })
            dropIncrementalBase()
        }
    }

    /// The layer's pictures, back to front. Structural edits restore the ordered `elements` list.
    var images: [VectorImageElement] {
        lock.lock(); defer { lock.unlock() }; return _elements.compactMap(\.image)
    }

    /// The layer's text objects, back to front.
    ///
    /// The setter obeys the same splice contract as strokes and fills above. `commitInteractiveText` does
    /// **not** use it: it upserts through `upsertText(_:)` and undoes by swapping the whole `elements`
    /// array (`registerVectorElementsUndo`), which is what a *shorter* or *longer* list needs — the
    /// positional splice can only preserve the z-positions of elements that already exist. Every fill
    /// mutation goes the same way, for the same reason.
    var texts: [VectorTextElement] {
        get { lock.lock(); defer { lock.unlock() }; return _elements.compactMap(\.text) }
        set {
            lock.lock()
            defer { lock.unlock() }
            _elements = Self.splicing(_elements, kind: .text, with: newValue.map { .text($0) })
            dropIncrementalBase()
        }
    }

    /// The layer's videos, back to front. Read-only like images: there is no verb yet
    /// that replaces a video element in place, and a setter with no caller would be a splice contract
    /// nothing tests. `ProjectStore`'s save reads it to copy each asset into the package.
    var videos: [VectorVideoElement] {
        lock.lock(); defer { lock.unlock() }; return _elements.compactMap(\.video)
    }

    /// **Whether this cel has anything for VIDEO.md §4.3's map to do**, memoized against
    /// `contentVersion`.
    ///
    /// It exists for `CanvasManager.derivedCelContent`'s stated contract — *"returns nil on a field
    /// test before doing any work"*, because that accessor is reached for every cel of every
    /// rasterize including in documents that have never imported anything. A `contains` over the
    /// display list is cheap but it is O(elements), and paying it per cel per rasterize forever is
    /// exactly the cost that contract exists to refuse.
    ///
    /// A changed list always advances the version, making a stale answer a miss.
    var holdsVideo: Bool {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedVideoFlag, cached.version == contentVersion { return cached.value }
        let value = _elements.contains { if case .video = $0 { return true } else { return false } }
        cachedVideoFlag = (contentVersion, value)
        return value
    }

    /// The layer's stream elements, back to front. Read-only for `videos`' reason: the one verb that
    /// changes a stream in place is `setStreamFrame(id:image:index:)`, which is not a splice.
    var streams: [VectorStreamElement] {
        lock.lock(); defer { lock.unlock() }; return _elements.compactMap(\.stream)
    }

    /// **Whether this cel has anything for `ScreenStreamCoordinator` to feed**, memoized against
    /// `contentVersion` exactly as `holdsVideo` is and for the same reason: the coordinator's sync
    /// walks every cel of the document on every canvas pass, and a `contains` per cel per pass
    /// forever is the cost `derivedCelContent`'s contract refuses.
    var holdsStream: Bool {
        lock.lock()
        defer { lock.unlock() }
        return holdsStreamLocked
    }

    /// `holdsStream`'s body for a caller that already holds `lock`.
    private var holdsStreamLocked: Bool {
        if let cached = cachedStreamFlag, cached.version == contentVersion { return cached.value }
        let value = _elements.contains(where: \.isReference)
        cachedStreamFlag = (contentVersion, value)
        return value
    }

    /// **Puts a decoded frame on one stream element and invalidates the picture — and only the
    /// picture.** STREAM.md §5.3's tick comes through here rather than through `elements =`, because
    /// a frame arriving is not an edit and must not be charged as one.
    ///
    /// Three things are distinct about it, and each is a decision:
    ///
    /// - **`version` moves; `documentVersion` does not.** `version` is the display's staleness key
    ///   and the render memo's, and the picture really is stale, so the memo re-walks on its next
    ///   read. `documentVersion` is what `LayerContentVersion` reads, and it stays put so
    ///   `FrameBaker.syncDirty` sees no change — a tick that moved it would dirty every frame the
    ///   stream cel spans and re-bake them to disk thirty times a second. Nothing moves it later
    ///   either: the bake never draws the frame (`freeze(quality:)`), so there is nothing for it to
    ///   catch up with. See `documentVersion`.
    ///   (The layer host tells the two apart too, and does not redraw its base for a frame while a
    ///   `WindowSurfaceView` presents the element — TODO (97).)
    /// - **The damage is the element's own rectangle**, declared as `.region`, so the re-walk is
    ///   TODO (41)'s bounded repair rather than a whole-cel walk: everything under and over the
    ///   stream inside its footprint is redrawn in z-order, and nothing outside it is touched.
    /// - **A suppressed element invalidates nothing.** While the Move box floats it, the walk skips
    ///   it, so the memo's picture is still exactly right; the frame is written so the commit draws
    ///   the newest one, and the float's own surface presents it meanwhile.
    ///
    /// `index` is the decoder's frame index: the element's shared `StreamPicture` is written when
    /// the frame is not the one it holds (a split's two cels share one box, and the second to be
    /// told finds it written), and **this canvas** invalidates only when it has not been told about
    /// that index before — a box another canvas already moved still leaves *this* memo stale, which
    /// is TODO (96) reached through the box. Returns whether this canvas's picture changed; false
    /// for an id that is not a stream here or a frame it already had.
    @discardableResult
    func setStreamFrame(id: UUID, image: UIImage, index: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let element = _elements.first(where: { $0.id == id }), let stream = element.stream,
              streamFrameIndexes[id] != index else { return false }
        streamFrameIndexes[id] = index
        if stream.picture.frame !== image { stream.picture.set(image, index: index) }
        guard !_suppressedElementIDs.contains(id) else { return true }
        let footprint = Self.placedFootprint(of: stream, slack: 1)
        // An element entirely off the canvas paints no pixel, and a null region is the claim that
        // says so (`invalidateRenderOnly`): `version` moves, every memo stays.
        let damage: Damage = footprint.isNull ? .everything
            : .region(footprint.intersection(CGRect(origin: .zero, size: size)))
        invalidateRenderOnly(damage, changesDocument: false)
        return true
    }

    /// The decoder frame index each stream element on this canvas was last invalidated for — the
    /// memo's own knowledge, distinct from the shared box's. Never persisted; a reopened or split
    /// canvas starts empty and is told again on the next tick, which costs one region bookkeeping.
    private var streamFrameIndexes: [UUID: Int] = [:]

    /// **Sets one stream element's `isFrozen`** — STREAM.md §5.4. A freeze is a viewing state, not an
    /// edit: the picture on the cel is exactly the picture that was there, so no pixel is stale and
    /// nothing is invalidated. The flag is persisted with the document and read by
    /// `ScreenStreamCoordinator.tick`, which skips a frozen element.
    ///
    /// **A freeze gives the element a `StreamPicture` of its own**, holding the frame it froze on:
    /// the box is shared with every other copy of the element — the cel on the far side of a Bake
    /// Frame, most often — and those go on receiving frames, which a frozen picture must not.
    ///
    /// Returns whether the element was found and the flag actually changed.
    @discardableResult
    func setStreamFrozen(id: UUID, _ frozen: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let index = _elements.firstIndex(where: { $0.id == id }),
              case .stream(var stream) = _elements[index], stream.isFrozen != frozen else { return false }
        stream.isFrozen = frozen
        if frozen { stream.picture = StreamPicture(frame: stream.picture.frame, index: stream.picture.index) }
        _elements[index] = .stream(stream)
        return true
    }

    /// A saved viewing choice, addressed by cel by the caller. It dirties no frame bake.
    @discardableResult
    func setStreamInPlace(id: UUID, _ inPlace: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let index = _elements.firstIndex(where: { $0.id == id }),
              case .stream(var stream) = _elements[index], stream.rendersInPlace != inPlace else { return false }
        stream.rendersInPlace = inPlace
        _elements[index] = .stream(stream)
        return true
    }

    /// The elements skipped by the flatten while something else is drawing them: the one text object
    /// whose editor is open, or the set a lasso move has lifted into a floating piece.
    ///
    /// **The committed elements are never lifted out of `_elements`** — `ADD_TEXT.md` §1 and §2 both
    /// argue that at length. Lifting makes the persisted source of truth momentarily not contain an
    /// object the artist already committed, on the one device whose `Compositor` header documents
    /// jetsam killing the process rather than `makeTexture` failing gracefully, and it also removes
    /// the object from thumbnails, the layer panel and other cels mid-edit. It buys nothing either,
    /// because the `strokes`/`fills`/`images` setters splice without invalidating and callers follow
    /// with `bumpVersion()`, so a lift costs a version bump exactly like this flag does.
    ///
    /// Transient: not persisted, and not carried by `makeCopy()`/`resized(to:offset:)`. Assigning it
    /// invalidates, which is precisely the **two `invalidate()` calls per session** §4 rule 4 allows —
    /// one as the session opens, one as it commits — and no more, because nothing else during a
    /// session touches this canvas at all.
    ///
    /// **A set rather than one id, because the lasso move suppresses many at once.** A float holds a
    /// whole region's worth of split pieces, and the alternative — the raster path's canvas-sized
    /// `remainderPreview` (`SelectionModels.swift`) — is a full bitmap per lift where this is a
    /// `Set<UUID>`. A leaked entry is artwork that is in the saved document, counts toward every
    /// bound, and renders nowhere, so every teardown path clears it and
    /// `LassoMoveLogicTests.testEveryTeardownPathLeavesNothingSuppressedAndNothingDropped` enumerates
    /// them.
    var suppressedElementIDs: Set<UUID> {
        get { lock.lock(); defer { lock.unlock() }; return _suppressedElementIDs }
        set {
            lock.lock()
            defer { lock.unlock() }
            guard _suppressedElementIDs != newValue else { return }
            let damage = liftDamage(from: _elements, to: _elements,
                                    suppressing: newValue, replacing: _suppressedElementIDs)
            _suppressedElementIDs = newValue
            // `.everything` unless this is a lift whose footprints are all measured (`liftDamage`):
            // suppression changes which elements the walk *includes*, and the one it hides sits
            // wherever it always sat rather than at the end.
            invalidate(damage ?? .everything, repairingUnderSuppression: damage != nil)
        }
    }

    /// **A lasso Move's lift as one locked change: the split list and the suppression together.**
    ///
    /// The picture the lift needs is the layer *with the lifted ink gone* — a hole. Declaring the
    /// lift `.everything` made that a whole-cel walk on the main thread at touch-down (MEASURED, see
    /// `VectorMoveStallBench`: seconds at 5000²). The hole differs from the picture already on screen
    /// only where the lifted ink was, so this declares that rectangle (`liftDamage`) and the next
    /// render repairs it over the standing memo, at a cost that follows the lifted piece rather than
    /// the cel. Falls back to `.everything` whenever a footprint is unmeasured.
    func installLift(elements newElements: [VectorElement], suppressing ids: Set<UUID>) {
        lock.lock()
        defer { lock.unlock() }
        let damage = liftDamage(from: _elements, to: newElements,
                                suppressing: ids, replacing: _suppressedElementIDs)
        _elements = newElements
        dropIncrementalBase()
        _suppressedElementIDs = ids
        invalidate(damage ?? .everything, repairingUnderSuppression: damage != nil)
    }

    /// The rectangle a lift changes, or nil when it cannot be bounded and the caller must declare
    /// `.everything`. Caller must hold `lock`.
    ///
    /// Only a lift qualifies — a suppression that *grows* from what was showing — because a lift
    /// removes ink whose footprint the last render measured and has not changed since. Un-suppressing
    /// is not: a drag rewrites those elements in place, so their stored footprints describe where the
    /// ink *was* and a rectangle drawn from them would repair the wrong place. A victim of a cut
    /// (present before, absent after) contributes its footprint; its fragments, which have none yet,
    /// stay inside it, and a fragment that strays is caught by the render's escape check.
    private func liftDamage(from old: [VectorElement], to new: [VectorElement],
                            suppressing newSet: Set<UUID>, replacing oldSet: Set<UUID>) -> Damage? {
        guard cachedImage != nil, oldSet.isSubset(of: newSet) else { return nil }
        let oldIDs = Set(old.map(\.id)), newIDs = Set(new.map(\.id))
        let victims = oldIDs.subtracting(newIDs)
        var union = CGRect.null
        for id in victims.union(newSet.subtracting(oldSet).intersection(oldIDs)) {
            guard let rect = paintedBounds[id] else { return nil }
            union = union.union(rect)
        }
        // A fresh id that no victim accounts for is ink this cannot bound.
        if !newIDs.subtracting(oldIDs).isEmpty && victims.isEmpty { return nil }
        return union.isNull ? nil : .region(union)
    }

    /// The text editor's half of `suppressedElementIDs`, kept as a one-element view over it so
    /// `CanvasManager+Text`'s assignments read as they always did. Setting it replaces the whole set,
    /// which is correct because a text edit session and a lasso move cannot be open at once —
    /// `beginVectorLassoMove` calls `commitAllInteractiveState()` first, and the text overlay's own
    /// session commits there.
    var editingElementID: UUID? {
        get { suppressedElementIDs.first }
        set { suppressedElementIDs = newValue.map { [$0] } ?? [] }
    }

    private(set) var version: Int = 0

    /// **`version` minus the live stream frames** — bumped by every invalidation `version` is, except
    /// a stream frame arriving through `setStreamFrame(id:image:index:)`.
    ///
    /// The version of the *document's* picture. A stream is reference (STREAM.md §2.13): no render
    /// the document keeps — the frame bake, the frame store, an export, a thumbnail, the compositor's
    /// halves — ever draws one (`freeze(quality:)`), so a frame arriving changes nothing any of them
    /// holds, and nothing keyed on this moves for it. `LayerContentVersion` reads this rather than
    /// `version`, and so do the two derived identities a vector cel can mint (`PosedCelIdentity`,
    /// `VideoCelIdentity`): a stream cel spans from its frame to the end of the scene, and a key that
    /// moved per frame would mark that whole span dirty and re-composite it to disk at the tick rate.
    ///
    /// Identical to `version` on every canvas that has never held a stream, so nothing keyed on it
    /// behaves differently for the documents that exist today.
    private(set) var documentVersion: Int = 0

    /// Bumped by changes to the display list and its suppression, excluding live stream pixels.
    private(set) var contentVersion: Int = 0

    private var cachedImage: UIImage?

    /// **The leaf tiles of the layer picture this canvas last made or repaired** (VIEWPORT_RENDER §2.3, V3):
    /// which picture, which revision of the content it holds (`version`), and the stamp each of its level-0 tiles
    /// carries in `VectorLeafTiles`. Kept when the memo is let go — the tiles outlive it on disk — so a render at
    /// `version` assembles the picture from them instead of walking (`assembleFromLeafTiles`). Moved only by the
    /// picture's own writes: a new picture stamps every tile, a repair in place the tiles under its patch.
    private var leafStamps: LeafStamps?

    fileprivate struct LeafStamps {
        let picture: ObjectIdentifier
        let revision: VectorLeafTiles.Revision
        var stamps: VectorLeafTiles.Stamps
        var version: Int
    }

    /// **The standing picture an append can be drawn on top of, and the number of elements it is a
    /// picture of.**
    ///
    /// Non-nil exactly when `image` is the `.full` local-content render of
    /// `_elements[0..<prefixCount]` with nothing suppressed. Every
    /// invalidation that cannot promise that drops it (see `applyToIncrementalBase`), so its being
    /// present *is* the claim — there is no second flag to fall out of step with it.
    ///
    /// **It costs no memory.** The walk and `cachedImage` share the same image object; the only window in which this is held
    /// alone is between an append and the render that consumes it, which is a bitmap the shipped
    /// path was about to allocate anyway. `hasCachedImage` counts it for exactly that reason —
    /// eviction must not read "no cache" off a cel holding 8 MB.
    private var incrementalBase: (image: UIImage, prefixCount: Int)?

    /// How many elements the invalidations since `incrementalBase` was taken have *declared* they
    /// appended. Cross-checked against the list's real length before the fast path is taken, so a
    /// mutation site that miscounts costs a full re-walk instead of drawing the wrong picture.
    private var appendedSinceBase = 0

    /// **The standing picture a *region* re-walk repairs, and the rectangle it has to repair.**
    ///
    /// `incrementalBase`'s counterpart for the edits that are not appends — TODO (41). Where that
    /// one is "a picture of the first *k* elements, draw the rest on top", this one is "a picture of
    /// the *old* list, clear this rectangle and redraw what falls inside it". Non-nil exactly when
    /// `image` is a `.full` render with nothing suppressed,
    /// and `region` is the union of every rectangle declared damaged since it was taken.
    ///
    /// It costs no memory for the same reason `incrementalBase` does not: it holds the object `cachedImage` was
    /// already holding, and only outlives it between the edit and the render that consumes it.
    private var regionBase: (image: UIImage, region: CGRect)?
    /// The suppression `regionBase` may be repaired under — set only by a lift (`liftDamage`), whose
    /// base is the picture *before* the ink was hidden. Nil for every other base, which must be
    /// repaired against an unsuppressed list.
    private var regionBaseSuppression: Set<UUID>?

    /// **The display list the native picture's pixels show**, by storage: `_elements` as it was when
    /// the picture was last drawn or repaired in place, with nothing suppressed — nil when it was drawn
    /// with something hidden. A picture is a function of its list, so this is what makes the pixels an
    /// in-place repair replaces mean something afterwards: they are the picture of *this* list
    /// (`KeptPixels.restores`). Compared by `sameList`: identical values, never merely equal ones.
    private var pictureList: [VectorElement]?
    /// **The measured footprints of `pictureList`'s elements** — `paintedBounds` as it stood for that
    /// list. A kept patch carries the ones of the list it restores, so a copy-back puts the promises back
    /// with the pixels (`KeptPixels.footprints`): without them the next edit of that list could not be
    /// bounded and would walk the cel whole.
    private var pictureFootprints: [UUID: CGRect] = [:]

    /// **The pixels in-place repairs replaced, newest last** — SCHEDULER_DESIGN.md §3.1, "Undo". Each
    /// turns a picture of `over` into a picture of `restores` by being copied back, so the Undo of the
    /// edit that replaced them (and that Undo's Redo, whose pixels the copy-back keeps in turn) costs a
    /// rectangle's copy and no walk. **A cache, not the step**: the Undo itself is a list swap
    /// (`restoreElements`), and a mismatch or an eviction falls back to the repair walk. Held to one
    /// picture's bytes and `keptLimit` patches a canvas, admitted by the one budget (each patch holds
    /// its grant) and evicted through `keptEntry` like any other cache.
    private var keptPixels: [KeptPixels] = []
    /// The patch the next native render copies back instead of walking — set by `restoreElements` when
    /// the list it puts back is one a kept patch restores, cleared by any other invalidation.
    private var pendingKept: KeptPixels?
    /// The one budget's handle on `keptPixels` (uncharged: each patch holds its own grant).
    private var keptEntry: MemoryBudget.Entry?
    /// The most patches a canvas keeps — about an Undo storm's depth on one cel.
    static let keptLimit = 16

    /// One kept patch: the pixels that make a picture of `over` a picture of `restores`.
    private struct KeptPixels {
        let patch: PixelPatch
        let restores: [VectorElement]
        let over: [VectorElement]
        /// The measured footprints of `restores`' elements, as they stood while it was the picture.
        let footprints: [UUID: CGRect]
    }

    /// Whether two lists are the same list: one storage, or element for element the same values. An undo
    /// step holds a delta, not the list it restores, so the list it rebuilds is a new storage that is
    /// nevertheless the one a kept patch was cut against. One storage check when they are one storage.
    private static func sameList(_ a: [VectorElement], _ b: [VectorElement]) -> Bool { a == b }

    /// Whether `image` is a wrapper of `picture`.
    private static func wraps(_ image: UIImage?, _ picture: LayerPicture) -> Bool {
        LayerPicture.of(image)?.picture === picture
    }

    /// Drops every kept patch — the budget's eviction, and a test's.
    func dropKeptPixels() {
        lock.lock()
        keptPixels = []
        pendingKept = nil
        lock.unlock()
        keptEntry?.update(bytes: 0)
    }

    /// Bytes of kept patches — a test's and the budget's view.
    var keptPixelBytes: Int {
        lock.lock(); defer { lock.unlock() }
        return keptPixels.reduce(0) { $0 + $1.patch.byteCount }
    }

    /// Keeps `kept`, newest last, inside the canvas's share. Caller holds `lock`; answers the bytes now
    /// kept, for the budget's entry (updated outside the lock).
    private func keepLocked(_ kept: KeptPixels, pictureBytes: Int) -> Int {
        keptPixels.append(kept)
        var total = keptPixels.reduce(0) { $0 + $1.patch.byteCount }
        while keptPixels.count > Self.keptLimit || total > pictureBytes, !keptPixels.isEmpty {
            total -= keptPixels.removeFirst().patch.byteCount
        }
        return total
    }

    /// **The three above again, at one reduced resolution** — what `render(quality:resolution:)`
    /// memoizes and repairs, kept apart from the native trio because it is a different picture.
    ///
    /// **It exists because the alternative was MEASURED and is a 50x regression** (PERFORMANCE.md
    /// §11.11c). A reduced walk that adopts no base is O(every dab on the cel): 1.40 ms for the
    /// owner's four strokes on a 6000² canvas, and **59.2 ms for a thousand strokes on a 2048×1024
    /// one**, against 3.5 ms for the resample it replaced. With this slot the cost is the same
    /// O(what changed) the native render has had since TODO (41), which is what makes a thumbnail
    /// independent of *both* the canvas's area and the cel's density rather than trading one for the
    /// other.
    ///
    /// **One resolution, and a request at another replaces it.** Two consumers ask below native — the
    /// cel thumbnail, at a box fixed by `celThumbnailRasterBound`, and the onion skin at its own — and
    /// they are almost never the same cel, since an onion skin shows the frames the artist is *not*
    /// editing. A mismatch costs one full walk and takes the slot; it can never draw the wrong
    /// picture, because `resolution` is compared before anything in here is read.
    ///
    /// **Charged and evicted exactly like the native memo.** `cachedImageBytesLocked` counts it,
    /// `dropCachedImage()` frees it, and `render(quality:resolution:)` tells `VectorRenderCache`. It
    /// has to be: at ~0.9 MiB a slot, a document of the 300-1000 cels the owner actually draws would
    /// otherwise hold hundreds of megabytes of thumbnails nobody is looking at.
    private var reducedRender: ReducedRender?

    /// `cachedImage`, `incrementalBase` and `regionBase` for one below-native resolution. A value
    /// type so that "this canvas holds no reduced picture" is one `nil` rather than four.
    private struct ReducedRender {
        /// Raster pixels per canvas point. Compared for equality, never rounded towards: a picture at
        /// another scale is a different picture and this slot holds one.
        let resolution: CGFloat
        var image: UIImage?
        var incrementalBase: (image: UIImage, prefixCount: Int)?
        var appendedSinceBase = 0
        var regionBase: (image: UIImage, region: CGRect)?

        init(resolution: CGFloat) { self.resolution = resolution }

        /// True once every picture has been invalidated away, which is when the slot should go —
        /// otherwise a canvas would keep an empty box alive and `VectorRenderCache` would keep an
        /// entry for it.
        var isEmpty: Bool { image == nil && incrementalBase == nil && regionBase == nil }
    }

    /// **The bounds of each stroke's emitted dab geometry** — the bound a region re-walk skips on.
    ///
    /// BRUSH.md §12 stage 8 refuted deriving a bound from the brush, because `ResponseCurve` does
    /// not clamp. What is exact is the union of the rectangles the dabs are handed. The drawing walk
    /// records that union as `CGContextDabTarget.lastGroupBounds`; the bounds-only `paintedBounds(of:)`
    /// path uses the same stroke walk when To Cross creates fresh fragments, without allocating pixels.
    ///
    /// **An entry is a promise that the element has not changed since**, which is what makes it safe
    /// to skip on: `.everything` clears the table wholesale, and a region site forgets the ids it
    /// rewrites (`forgetPaintedBounds`). An element with no entry is therefore new-or-changed, is
    /// always drawn, and has its own footprint checked against the clip — see `renderLocalContent`'s
    /// `escapedClip`.
    ///
    /// Keyed by element id rather than by position because a region edit is a *splice*: one stroke
    /// becomes two pieces and every index after it moves.
    private var paintedBounds: [UUID: CGRect] = [:]

    /// **What a stroke painted the last time it was in the display list, kept after it left** — the
    /// bound a *redo* uses, and the only way a returning stroke can be bounded at all.
    ///
    /// A redone append is the commonest press in the app and was the last whole-cel walk left on the
    /// drawing path: `restoreDamage` can measure what *departs*, because it is still in the list with
    /// a footprint, and what *arrives* has to be bounded by the caller. An append's caller has no
    /// rectangle — `addStroke` declares `.appended`, so `StrokeCanvasView.foldGestureDamage` drops the
    /// gesture's rectangle — and BRUSH.md §12 stage 8 refuted deriving one from the brush. But the
    /// ink coming back *has* been drawn: immediately before, by the walk that measured it. This is
    /// that measurement, kept across the round trip.
    ///
    /// **It is a hint, not a promise, and the distinction is the whole safety argument.** A
    /// `paintedBounds` entry says "this element is in the list and has not changed", which is why a
    /// walk may *skip* on it. An entry here says only "this rectangle is where that id last painted",
    /// and it is spent on one thing: sizing the damage rectangle. The arriving element still has no
    /// `paintedBounds` entry, so `renderLocalContent` draws it, measures it, and widens the clip if it
    /// escaped — a stale rectangle therefore costs a retry and cannot draw a wrong picture. That is
    /// also why `.everything` does not clear this table while it does clear `paintedBounds`: a promise
    /// that no longer holds must go, a hint that has gone stale need not.
    ///
    /// **Only strokes are ever in here**, because only strokes are ever in `paintedBounds` — a fill,
    /// an image, a text object and a video are always drawn and never measured, so they cannot escape
    /// a clip either and must not be bounded by a hint. `inkOfArrivals(in:standing:)` reads
    /// this table in its **stroke arm and nowhere else**, so that invariant is structural rather than
    /// asserted: a non-stroke arrival is bounded by `derivedFootprint(of:)`, off its own stored
    /// geometry, and never by a rectangle left behind under its id.
    ///
    /// That used to be spelled as an `element.stroke` guard on a single lookup, and the guard was
    /// MEASURED load-bearing by a two-mutation experiment: dropping it alone left the suite green,
    /// because nothing puts a non-stroke in the table, and dropping it *together with* a fallback
    /// rectangle for unmeasured departures reddened a test. The split arms make the same statement in
    /// a way no single mutation can undo — TODO (41).
    ///
    /// **Entries live until their id comes back or the table is dropped whole.** Keeping only the last
    /// restore's would make exactly the first redo of a run cheap and leave the rest at `.everything`,
    /// which is the owner's own case — *"undoing and redoing while there are a lot of strokes"* is a
    /// run of presses, not one. The cap below is what stops that being unbounded.
    private var vacatedInk: [UUID: CGRect] = [:]

    /// When `vacatedInk` is dropped whole rather than grown — **the point past which it is provably
    /// holding rectangles no undo step can ever ask for.**
    ///
    /// The prune keeps the table sized by what is *out* of the display list, which is what an artist
    /// can still redo — but not quite: the memory manager lets old steps go, and an entry whose step
    /// has been evicted is unreachable and stays. This is where that leak is cut.
    ///
    /// **The bound is arithmetic over what a step costs.** `VectorUndoCost.bytes(from:to:)` charges a
    /// step at least `max(from.count, to.count) × MemoryLayout<VectorElement>.stride`, and a step can
    /// name at most `from.count + to.count ≤ 2 × max(…)` ids — so a history, which is charged in the
    /// one memory budget and can never hold more than all of it, can name at most `2 × budget /
    /// stride` element ids at once, and past that the surplus is dead by arithmetic.
    ///
    /// **A stride rather than a literal, which is the correction.** This read `budget / 512` while the
    /// two undo registrars charged a flat 512 bytes an element: one guess in two places. RENDER.md §5
    /// stage 7 measured the real per-element figure at **576** — the stride today — so the guess was
    /// wrong in both. Reading the stride is what stops that recurring the next time an element kind
    /// gains a field. On the iPad 9's 888 MiB it is ~3.2M entries, which at 48 bytes each (a `UUID` and a
    /// `CGRect`) is a fraction of the bytes the history is holding for the same ids. Dropping the
    /// table is free by construction anyway: an entry is a hint, and the walk re-measures what it
    /// bounds.
    private static var vacatedInkLimit: Int { 2 * MemoryBudget.deviceTotalBytes / MemoryLayout<VectorElement>.stride }

    /// The `.preview` render, memoized separately from `cachedImage` — releasing the slider renders
    /// `.full` and must not discard `.preview`, and starting a drag must not discard `.full`.
    private var cachedPreviewImage: UIImage?

    /// Dabs stamped by the most recent `render(quality:)` call that actually rasterized (i.e. missed
    /// both caches) — 0 whenever that call resolved from `cachedImage`/`cachedPreviewImage`. `.full`
    /// stamps one dab per `stampSpacing` interval via `BrushStamper`; `.preview` never touches
    /// `DabTarget` at all, since `strokePolyline` draws one stroked `CGPath` per stroke instead — see
    /// `draw(stroke:into:target:isEraser:quality:)`. Test seam for
    /// `testPreviewIsSubstantiallyCheaperThanFull`, which asserts on this countable difference instead
    /// of wall-clock time.
    private(set) var lastRenderDabCount: Int = 0

    /// **How many renders repaired a rectangle instead of walking the list whole**, and how many of
    /// those were thrown away because a replacement painted outside the rectangle its site declared
    /// — TODO (41)'s two countable properties, in `rasterizations`' idiom and for its reason. "Cost
    /// scales with the area touched" is a claim about the algorithm; the milliseconds are the
    /// machine's business. `regionRepairsAbandoned` is the one to watch: a repair that escapes costs
    /// a wasted walk *and* the full one, so a rising count is the fast path making things worse.
    private(set) var regionRepairs = 0
    /// Repairs that had to widen their rectangle by a measured escape and go round a second time.
    private(set) var regionRepairsWidened = 0
    private(set) var regionRepairsAbandoned = 0
    /// **Renders that copied kept pixels back instead of walking** — an Undo or Redo served from
    /// `keptPixels`. The S3b gate's "walks per Undo 0 while kept pixels hold", counted.
    private(set) var keptRestores = 0
    /// **Renders that repaired the picture in place**, and the rectangle the last one wrote — the S3b
    /// gate's "copies per landed edit 0", counted, and the seam a test reads to say the repair was the
    /// damage's size and not the canvas's.
    private(set) var inPlaceWrites = 0
    private(set) var lastInPlaceRect: CGRect = .null

    /// The clip of the most recent region repair, or `.null` — the seam a test reads to say the
    /// bound actually bound rather than merely ran.
    private(set) var lastRepairedRegion: CGRect = .null

    /// How many elements this canvas is holding a measured footprint for, in the same idiom and for
    /// the same reason as the counters above.
    ///
    /// **What it exists to pin is `restoreElements`' forget, which is about memory rather than about
    /// pixels and is therefore invisible to every picture assertion.** An id that leaves the display
    /// list is never consulted again by the walk, so keeping its entry draws nothing wrong — it just
    /// accumulates, one rectangle per stroke ever erased, for the length of an editing session.
    /// MEASURED by mutation: dropping the forget leaves every other test in `UndoRepairLogicTests`
    /// green, and `testARoundTripDoesNotGrowTheMeasuredFootprints` — the one that reads this — red.
    var measuredFootprintCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return paintedBounds.count
    }

    /// How many remembered rectangles `vacatedInk` is holding — the same kind of seam as
    /// `measuredFootprintCount`, for the same invisible-to-a-picture reason, and about the table
    /// whose whole risk is that it grows.
    var rememberedInkCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return vacatedInk.count
    }

    /// How many canvas-sized rasterizations this canvas has actually performed — `render()` calls that
    /// missed both memos, plus every `renderIsolated(ids:)`, which is never memoized.
    ///
    /// A countable test seam: **the lasso
    /// move's cost model is a claim about the design, not about the machine.** "Three renders for the
    /// whole move, however many times the artist nudges it" is countable; the milliseconds it takes
    /// are the laptop's business and would assert nothing about whether the latch is working.
    ///
    /// **It counts *canvas-sized* walks specifically, and that is now load-bearing rather than
    /// descriptive.** A reduced-resolution walk is counted next door, so "this consumer never asks
    /// for a canvas-sized picture" is a countable property — see `reducedRasterizations`.
    private(set) var rasterizations: Int = 0

    /// **`rasterizations` for every canvas in the process at once** — the same seam asked of a
    /// consumer that cannot hold the canvases.
    ///
    /// It exists because the question the owner's playback report is about is asked of the *canvas
    /// view*, which has no list of cels: "did this frame flip rasterize anything?" is a property of
    /// the whole document and the flip is over before anyone could enumerate it. `CanvasView`
    /// publishes this as `rasterizes:` beside `derived:` and `rebuilds:`, so an XCUITest can assert
    /// that playing a scene costs **no** canvas-sized vector walk at all — which is the number the
    /// owner's requirement is written in, and one no duration can stand in for.
    ///
    /// Monotonic for the life of the process and never reset: a test reads it either side of the
    /// thing it is timing. Locked separately from `lock`, which is per instance.
    static var totalRasterizations: Int {
        totalRasterizationLock.lock()
        defer { totalRasterizationLock.unlock() }
        return totalRasterizationCount
    }

    private static let totalRasterizationLock = NSLock()
    private static var totalRasterizationCount = 0

    /// Bumped beside every `rasterizations += 1`, and only there. A lock per canvas-sized walk is
    /// free against the walk.
    fileprivate static func countRasterization() {
        let seam = JobContext.current?.token.seam
        totalRasterizationLock.lock()
        totalRasterizationCount += 1
        if seam == .pairRebuild { pairRebuildWalks.completed += 1 }
        if seam == .bake { bakeWalkCount += 1 }
        totalRasterizationLock.unlock()
    }

    /// **`rasterizes:` by whose walk it was** — the live pair's rebuilds (started, completed), the bake's
    /// (completed) — so a test can tell a host's own render from the pair rebuilt beside it
    /// (`PlaybackSurfaceUITests`, TODO (18)). Monotonic, like `totalRasterizations`.
    static var walkTally: (total: Int, pairStarted: Int, pairCompleted: Int, bake: Int) {
        totalRasterizationLock.lock()
        defer { totalRasterizationLock.unlock() }
        return (totalRasterizationCount, pairRebuildWalks.started, pairRebuildWalks.completed, bakeWalkCount)
    }
    private static var pairRebuildWalks = (started: 0, completed: 0)
    private static var bakeWalkCount = 0

    /// A pair rebuild's walk is about to start.
    fileprivate static func notePairWalkStarting() {
        guard JobContext.current?.token.seam == .pairRebuild else { return }
        totalRasterizationLock.lock()
        pairRebuildWalks.started += 1
        totalRasterizationLock.unlock()
    }

    /// How many rasterizations this canvas has performed **below its own resolution** — a walk into a
    /// raster of fewer pixels than the canvas has points (`render(quality:resolution:)`).
    ///
    /// `rasterizations`' counterpart, and the pair is the assertion `ThumbnailRenderLogicTests`
    /// actually makes: a thumbnail is a 480-point box over a document that may be 6000 points wide,
    /// so **the number that must not move is `rasterizations`**. A duration would say the same thing
    /// on this machine and nothing at all on the owner's.
    private(set) var reducedRasterizations: Int = 0

    /// How many stream windows `drawStreamWindow` has drawn — the count a live stream is charged
    /// per frame, and the one that must move *instead of* `rasterizations` while frames flow.
    private(set) var streamWindowDraws: Int = 0

    /// The grid belongs to the current drawing's gesture window.
    private weak var cachedIndex: StrokeSpatialIndex?

    /// Backing store for `holdsVideo`; see there for why it is keyed by version rather than cleared.
    private var cachedVideoFlag: (version: Int, value: Bool)?
    /// Backing store for `holdsStream`, keyed the same way.
    private var cachedStreamFlag: (version: Int, value: Bool)?

    init(size: CGSize, elements: [VectorElement]) {
        self.size = CGSize(width: max(size.width, 1), height: max(size.height, 1))
        self._elements = elements
    }

    /// Three-array convenience, kept because most construction sites (tests, the display-list-free
    /// load path) already say it this way. Builds fills, then images, then strokes.
    convenience init(size: CGSize, strokes: [VectorStroke] = [], fills: [VectorFillElement] = [],
                     images: [VectorImageElement] = []) {
        self.init(size: size,
                  elements: fills.map { .fill($0) } + images.map { .image($0) } + strokes.map { .stroke($0) })
    }

    static func empty(size: CGSize) -> VectorCanvas { VectorCanvas(size: size) }

    var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _elements.isEmpty
    }

    func makeCopy() -> VectorCanvas {
        lock.lock()
        defer { lock.unlock() }
        return VectorCanvas(size: size, elements: _elements)
    }

    /// A new canvas sized to `newSize` with this canvas's whole extent re-placed into `content` (a
    /// rectangle in the *new* canvas's point space), used by every canvas resize.
    ///
    /// **A rectangle rather than the `offset: CGPoint` this took until CANVAS_RESIZE.md stage 1.** The
    /// rect is required to be a *uniform* placement — `content.size` is `k` times this canvas's size
    /// on both axes — because the map it builds is handed to `mapping(_:throughSimilarity:)`, whose
    /// whole contract is that one scalar `k` stands for both axis widths (a per-axis stretch has no
    /// correct `stroke.size`; CANVAS_RESIZE.md §3). Stage 1 only ever passes `k == 1`.
    ///
    /// Placement is baked into each element so the next render stamps geometry at its new size.
    func resized(to newSize: CGSize, placing content: CGRect) -> VectorCanvas {
        let k = size.width > 0 ? content.width / size.width : 1
        assert(size.height <= 0 || abs(content.height / size.height - k) < 1e-9,
               "resized(to:placing:) takes a uniform placement — `mapping(_:throughSimilarity:)` asserts a similarity, and a per-axis stretch has no correct stroke size (CANVAS_RESIZE.md §3)")
        // `.scaledBy` after `translationX:` means *scale first, then translate* — the order §2 pins,
        // and the other one reads identically and is wrong.
        let placement = CGAffineTransform(translationX: content.minX, y: content.minY).scaledBy(x: k, y: k)
        return mapped(to: newSize, throughSimilarity: placement)
    }

    func mapped(to newSize: CGSize, throughSimilarity map: CGAffineTransform) -> VectorCanvas {
        let elements = self.elements
        let moved = map.isIdentity ? elements : elements.map { Self.mapping($0, throughSimilarity: map) }
        return VectorCanvas(size: newSize, elements: moved)
    }

    // MARK: - Display-list ordering
    //
    // All `static`, so a method holding the non-reentrant `lock` can call them without re-entering it.

    /// **`.text` sits below `.stroke` here, and that ordering is load-bearing rather than
    /// alphabetical.** `insertionIndex` puts a new element after every element of the same or lower
    /// kind, so keeping `.stroke` the highest is what makes a new brush stroke land at the very end
    /// of the list — above any `.erase` punch, which `eraseHybrid` *appends* rather than inserting.
    /// Number text above strokes and a stroke drawn after an erase would be inserted *underneath*
    /// that punch and get eaten by an erase that happened before it existed.
    ///
    /// It does not mean text draws under strokes: `upsertText` appends a brand-new text object to the
    /// end of the list (see there), so text and strokes stack in the order the artist made them. The
    /// rawValue governs *insertion arithmetic*, not z-order.
    ///
    /// **`.fill` is in the same position as `.text`: numbered low, but appended.** `addFill` appends
    /// too, since LASSO_FILL.md §2a — a fill covers everything already on the layer. The rawValue
    /// still decides where a fill goes when something *reconstructs* the list without knowing the
    /// original z-position (the `fills` setter on an empty bucket, `init(size:strokes:fills:images:)`
    /// on a legacy project), and "under the strokes" is the right answer there because that is where
    /// those documents' fills were.
    ///
    /// **`.video` is numbered beside `.image`**, which is where a placed rectangle of pixels belongs,
    /// and the renumbering below changes no existing relative order. Nothing inserts a video through
    /// `insertionIndex` yet — VIDEO.md stage 4's import creates the layer *and* the element — but a
    /// video that ever is inserted should land exactly where a photo would.
    private enum Kind: Int {
        case fill = 0
        case image = 1
        case video = 2
        /// Beside `.video`, for the same reason `.video` sits beside `.image`: a placed rectangle
        /// of pixels, whichever clock its pixels move on.
        case stream = 3
        case text = 4
        case stroke = 5
    }

    private static func kind(of element: VectorElement) -> Kind {
        switch element {
        case .fill: return .fill
        case .image: return .image
        case .video: return .video
        case .stream: return .stream
        case .text: return .text
        case .stroke: return .stroke
        }
    }

    /// Where a newly added element of `kind` belongs: before the first element of a higher kind.
    /// Reproduces the legacy images→strokes z-order while the list stays capable of arbitrary
    /// z-position, which the eraser needs.
    ///
    /// **It no longer assumes the list is kind-sorted, because it is not** — `upsertText` and (since
    /// LASSO_FILL.md §2a) `addFill` both append past this. Its two remaining callers are unaffected by
    /// that: `.stroke` is the highest kind, so a stroke appends whatever else is in the list, and an
    /// image goes below the first stroke, which is where an image has always gone. Read it as "below
    /// the first higher-kind element", not as an index into a sorted list.
    private static func insertionIndex(forKind kind: Kind, in elements: [VectorElement]) -> Int {
        elements.firstIndex { Self.kind(of: $0).rawValue > kind.rawValue } ?? elements.count
    }

    /// What inserting one element at `index` did to `elements`, **read off the list afterwards**
    /// rather than argued from the kind order.
    ///
    /// The three insert sites all go through `insertionIndex(forKind:in:)`, whose answer is the end
    /// of the list for a stroke and not for an image; deriving the declaration from where the
    /// element actually landed means neither a new `Kind` nor a renumbering of the existing ones can
    /// turn a correct call site into a wrong `Damage`.
    private static func damage(ofInsertAt index: Int, into elements: [VectorElement]) -> Damage {
        index == elements.count - 1 ? .appended(count: 1) : .everything
    }

    /// The `strokes`/`fills`/`texts` setter contract — see the comment above those accessors.
    ///
    /// **Positional, not bucketed, and that is what makes it safe now that fills are appended.** The
    /// old version gathered every element of `kind` back at the index the *first* one occupied, which
    /// round-tripped exactly only while each kind sat in one contiguous run. `addFill` appends
    /// (LASSO_FILL.md §2a), so fills are interleaved with strokes by construction and that assumption
    /// is gone: a get→set through `fills` would have dragged a fill the artist put on top back under
    /// the line art. Replacing the i-th element of the kind with the i-th replacement, where it
    /// already sits, is the identity for *any* arrangement.
    ///
    /// The two ragged cases keep the old behaviour, because there is no position to preserve: extra
    /// replacements go after the last one written, or — when the bucket was empty — at
    /// `insertionIndex`, which is what puts a restored fill back under the strokes on a legacy
    /// document. A shorter list drops the trailing slots.
    private static func splicing(_ elements: [VectorElement], kind: Kind,
                                 with replacements: [VectorElement]) -> [VectorElement] {
        var result: [VectorElement] = []
        result.reserveCapacity(max(elements.count, replacements.count))
        var next = 0
        var afterLastReplaced: Int?
        for element in elements {
            guard Self.kind(of: element) == kind else { result.append(element); continue }
            guard next < replacements.count else { continue }   // the new list is shorter
            result.append(replacements[next])
            next += 1
            afterLastReplaced = result.count
        }
        if next < replacements.count {
            result.insert(contentsOf: replacements[next...],
                          at: afterLastReplaced ?? Self.insertionIndex(forKind: kind, in: result))
        }
        return result
    }

    /// **What an edit changed, in the only terms the render path can act on.**
    ///
    /// Every mutation below knows exactly what it did. Until 2026-09-04 all of them said the same
    /// undifferentiated thing, so the render could only assume the worst — which is why committing
    /// one stroke to a cel already holding a thousand re-stamped all 236,000 of its dabs and put the
    /// artist's own mark 0.74 s behind their pen (PERFORMANCE.md §11.1, §11.4). This type is the
    /// difference, and `planRender` is what spends it.
    ///
    /// **`.everything` is the default and a case has to earn its way out of it.** A mutation that is
    /// not certain what it changed says `.everything` and pays the full walk; a mutation that
    /// declares *less* than it changed draws the wrong picture and says nothing. So the rule for
    /// anything added here later is slow-and-correct, never fast-and-wrong — and
    /// `applyToIncrementalBase` cross-checks the element count against what was declared, so a site
    /// that miscounts costs a re-walk rather than an artifact.
    ///
    /// **And the rectangle, which this type was shaped for and now has** — TODO (41). A
    /// middle-of-list edit rewrites elements in place, so it is neither `.everything` nor a suffix;
    /// what it *can* say is where on the canvas it happened. The prediction that adding it would
    /// need no second visit to the mutation sites held: the sites that declare one below gained a
    /// rectangle, not a rewrite.
    enum Damage: Equatable {
        /// Nothing may be assumed about the display list: the next render walks it whole.
        case everything
        /// The last `count` elements were **appended to the end** of the list, and nothing already
        /// in it moved, changed, or went away.
        case appended(count: Int)
        /// **Every pixel where the new list draws differently from the old one is inside `rect`** —
        /// which is a stronger claim than "the edit happened there" and is the one the render acts
        /// on. Elements outside it are untouched *and* their ink is untouched.
        ///
        /// A site declares this from bounds of the ink leaving and arriving. Existing strokes use
        /// their `paintedBounds`; To Cross fragments retain a subset of the departing stroke's dab
        /// walk, while seeding measured bounds under each fresh id for later edits. Other sites may
        /// leave arrivals unknown, in which case the render's escape check widens the repair or falls
        /// back to a full walk. A bounds entry is never inferred from brush size.
        ///
        /// **`.null` is the strongest claim of all — no pixel differs — and every memo survives it**
        /// (`invalidateRenderOnly`). Only `restoreDamage` answers it, and only for a swap that adds,
        /// removes and rewrites nothing the walk draws.
        case region(CGRect)
    }

    /// What the most recent invalidation declared. A test seam in `rasterizations`' idiom: what each
    /// mutation site *says* is a countable property, and `IncrementalAppendLogicTests` pins all
    /// sixteen of them against it without rendering a pixel.
    private(set) var lastDamage: Damage = .everything

    /// Caller must hold `lock`.
    private func invalidate(_ damage: Damage, restoringAppendPrefix: Bool = false,
                            repairingUnderSuppression: Bool = false) {
        contentVersion += 1
        invalidateRenderOnly(damage, restoringAppendPrefix: restoringAppendPrefix,
                             repairingUnderSuppression: repairingUnderSuppression)
    }

    /// Drops the memoized renders and moves the display's staleness key, **without** claiming the
    /// stored geometry changed. A live stream frame reaches this directly; authored changes reach it
    /// through `invalidate`. Caller must hold `lock`.
    ///
    /// `changesDocument` is false for exactly one caller — a stream frame arriving, which changes no
    /// picture the document keeps and so leaves `documentVersion` still; see that property.
    private func invalidateRenderOnly(_ damage: Damage, changesDocument: Bool = true,
                                      restoringAppendPrefix: Bool = false,
                                      repairingUnderSuppression: Bool = false) {
        if let cachedIndex {
            StrokeWindow.shared.drop(cachedIndex)
            self.cachedIndex = nil
        }
        version += 1
        if changesDocument { documentVersion += 1 }
        if case .region(let rect) = damage, rect.isNull {
            // **A null rectangle is a proof that no pixel of any picture this canvas holds has
            // changed, and every memo stays** — TODO (41)'s last box. `restoreDamage` answers it for
            // a swap that adds, removes and rewrites nothing the walk draws: a second identical
            // restore, or a rewrite of elements that are all suppressed, which is every lasso-move
            // nudge while the float's latch is armed (the lifted pieces are drawn by the latch, not
            // by this canvas, and the picture here is of everything else). Until this arm existed
            // that nudge paid a whole-cel walk to produce the picture it already had, and a null
            // region fell through `repairClip`'s refusal to the same full walk — the trap
            // PERFORMANCE.md §11.11 records in the bench. `version` still moves, because consumers
            // key their own memos on it and re-reading a memo that is standing costs them nothing.
            // The picture is a picture of the new list just as much: its pixels did not move.
            if pictureList != nil, _suppressedElementIDs.isEmpty { pictureList = _elements }
            lastDamage = damage
            return
        }
        // Any other change puts more than the kept patch's pixels in question.
        pendingKept = nil
        if restoringAppendPrefix, let base = incrementalBase, base.prefixCount == _elements.count {
            // The held base already depicts the restored list. Make it current so the host can
            // replace the pending append's overlay without waiting for a new rasterize.
            cachedImage = base.image
            regionBase = nil
            appendedSinceBase = 0
        } else {
            // The region re-walk starts from the image about to be invalidated.
            applyToRegionBase(damage, repairingUnderSuppression: repairingUnderSuppression)
            cachedImage = nil
            applyToIncrementalBase(damage)
        }
        cachedPreviewImage = nil
        lastDamage = damage
        applyToReducedRender(damage, restoringAppendPrefix: restoringAppendPrefix)
        // The memo is gone but a base may have survived it, and a base is a canvas-sized bitmap. The
        // registry has to be told the new figure rather than simply forgetting this canvas, or a cel
        // between an append and the render that consumes it would be charged nothing while holding
        // 8 MB. `noteBytes` never evicts, which is what makes it safe to call under this lock.
        VectorRenderCache.noteBytes(self, cachedImageBytesLocked())
    }

    /// Carries `damage` onto `regionBase` and `paintedBounds`. Caller must hold `lock`.
    ///
    /// The two non-region cases are the conservative half and are why this is safe: `.everything`
    /// cannot say anything about any element, so it drops the base *and* every measured footprint;
    /// an append leaves existing elements alone but is served by `incrementalBase`, which is
    /// strictly cheaper, so it keeps the footprints and drops the base rather than trying to hold
    /// both stories at once.
    private func applyToRegionBase(_ damage: Damage, repairingUnderSuppression: Bool = false) {
        // Valid only for the suppression a lift declared it for; every other path clears the claim.
        regionBaseSuppression = repairingUnderSuppression ? _suppressedElementIDs : nil
        switch damage {
        case .everything:
            regionBase = nil
            // An entry is a promise that the element it names has not changed. A wholesale
            // `elements =` — undo, redo, a loaded document — can reuse an id for different content,
            // so no promise survives it.
            paintedBounds.removeAll(keepingCapacity: true)
        case .appended:
            regionBase = nil
        case .region(let rect):
            let rect = rect.standardized
            // A suppressed element is absent from the standing picture, so it cannot be a repair base.
            guard _suppressedElementIDs.isEmpty || repairingUnderSuppression,
                  !rect.isNull, !rect.isInfinite else { regionBase = nil; return }
            if let standing = regionBase {
                regionBase = (standing.image, standing.region.union(rect))
            } else if let standing = cachedImage {
                regionBase = (standing, rect)
            } else {
                // Nothing memoized to repair — the next render walks the list whole and takes a
                // fresh base off the end of it.
                regionBase = nil
            }
        }
    }

    /// Forgets the bounds of old IDs, which is how a region site says *"these elements are not the
    /// ones I measured"*. A site may install bounds for fresh IDs only after the same stroke walk
    /// establishes them. Caller must hold `lock`.
    ///
    /// Every site that declares `.region` must call this for elements it removes or rewrites. A fresh
    /// ID stays absent unless the site measured it with the same dab walk. Forgetting too much costs a
    /// redraw; forgetting too little draws the wrong picture, so sites remove old promises during the
    /// same locked mutation that changes the list.
    private func forgetPaintedBounds<S: Sequence>(_ ids: S) where S.Element == UUID {
        for id in ids { paintedBounds.removeValue(forKey: id) }
    }

    /// The departing-ink bounds for a stroke replacement, or `.everything` if any victim has not
    /// been measured. A To Cross fragment replays a subset of the victim's measured dab walk, so its
    /// output stays inside that departing footprint. Caller must hold `lock`.
    private func regionDamage(replacing strokes: [VectorStroke]) -> Damage {
        guard let union = paintedBounds(of: strokes.lazy.map(\.id)) else { return .everything }
        return .region(union)
    }

    /// Records `stroke`'s footprint from the bounds-only walk (`paintedBounds(of:)`, the drawing walk's
    /// geometry without a canvas image) when no render has measured it yet. A stroke the walk cannot
    /// measure stays absent, so an edit of it still widens to `.everything` through
    /// `regionDamage(replacing:)`. Caller must hold `lock`.
    private func measurePaintedBounds(of stroke: VectorStroke) {
        guard paintedBounds[stroke.id] == nil else { return }
        let bounds = Self.paintedBounds(of: [.stroke(stroke)])
        guard !bounds.isNull, !bounds.isInfinite, bounds.width > 0, bounds.height > 0,
              bounds.minX.isFinite, bounds.minY.isFinite, bounds.maxX.isFinite, bounds.maxY.isFinite
        else { return }
        paintedBounds[stroke.id] = bounds
    }

    /// The union of what `ids` last painted, or nil if any of them has no measured footprint — in
    /// which case the caller cannot bound its own damage and must declare `.everything`.
    /// Caller must hold `lock`.
    private func paintedBounds<S: Sequence>(of ids: S) -> CGRect? where S.Element == UUID {
        var union = CGRect.null
        for id in ids {
            guard let rect = paintedBounds[id] else { return nil }
            union = union.union(rect)
        }
        return union.isNull ? nil : union
    }

    /// Carries `damage` onto `incrementalBase`. Caller must hold `lock`.
    ///
    /// **The count check is the guard against a site that declares less than it did.** A declaration
    /// is a promise about elements this method cannot see — that the prefix did not move — and the
    /// one part of it that *is* checkable in O(1) is the arithmetic: a run of appends must leave the
    /// list exactly as long as the base plus everything declared since. A site that removes one
    /// element and appends two fails it and pays the full walk.
    private func applyToIncrementalBase(_ damage: Damage) {
        switch damage {
        case .everything, .region:
            // A region edit is a splice — a stroke becomes two pieces — so the list length moves and
            // the prefix claim is dead. `regionBase` is the base that survives it.
            dropIncrementalBase()
        case .appended(let count):
            guard let base = incrementalBase else { return }
            appendedSinceBase += count
            if count < 0 || base.prefixCount + appendedSinceBase != _elements.count {
                dropIncrementalBase()
            }
        }
    }

    /// Caller must hold `lock`.
    private func dropIncrementalBase() {
        incrementalBase = nil
        appendedSinceBase = 0
    }

    /// **`applyToRegionBase` and `applyToIncrementalBase` again, over `reducedRender`.**
    /// Caller must hold `lock`.
    ///
    /// Deliberately a third method rather than a generalisation of the two above, and the reason is
    /// that the two above are *not* symmetrical with each other: `applyToRegionBase` runs **before**
    /// `cachedImage` is cleared, because the picture it promotes to a base is the one about to be
    /// cleared, while `applyToIncrementalBase` runs after and reads no memo at all. Folding the
    /// native pair and this one into one shape would mean either passing that ordering in as a
    /// parameter or losing it — and losing it is a wrong picture, not a slow one. Here the ordering
    /// is local and visible: `regionBase` first, `image = nil` second.
    ///
    /// The conditions are the native ones verbatim, for the reasons stated there: a base is only a
    /// base with nothing suppressed, an append keeps the footprints and
    /// drops the region base, and a `.region` that cannot be bounded drops it too.
    private func applyToReducedRender(_ damage: Damage, restoringAppendPrefix: Bool) {
        guard var slot = reducedRender else { return }
        if restoringAppendPrefix, let base = slot.incrementalBase, base.prefixCount == _elements.count {
            slot.image = base.image
            slot.regionBase = nil
            slot.appendedSinceBase = 0
            reducedRender = slot
            return
        }
        switch damage {
        case .everything, .appended:
            slot.regionBase = nil
        case .region(let rect):
            let rect = rect.standardized
            if !_suppressedElementIDs.isEmpty
                || rect.isNull || rect.isInfinite {
                slot.regionBase = nil
            } else if let standing = slot.regionBase {
                slot.regionBase = (standing.image, standing.region.union(rect))
            } else if let standing = slot.image {
                slot.regionBase = (standing, rect)
            } else {
                slot.regionBase = nil
            }
        }
        // **After the promotion above**, which is this method's one ordering constraint.
        slot.image = nil
        switch damage {
        case .everything, .region:
            slot.incrementalBase = nil
            slot.appendedSinceBase = 0
        case .appended(let count):
            if let base = slot.incrementalBase {
                slot.appendedSinceBase += count
                if count < 0 || base.prefixCount + slot.appendedSinceBase != _elements.count {
                    slot.incrementalBase = nil
                    slot.appendedSinceBase = 0
                }
            }
        }
        reducedRender = slot.isEmpty ? nil : slot
    }

    /// Invalidates the render cache after a direct mutation of `strokes`/`fills`/`images`/`elements`
    /// (e.g. a loaded document, or a snapshot put back by a caller that cannot say where it
    /// happened). **`.everything`, and for those callers it has to be**: a wholesale `elements =`
    /// carries no claim about what moved. `restoreElements(_:changedInk:)` is the seam for a caller
    /// that *can* say, and is what undo and redo come through.
    func bumpVersion() {
        lock.lock()
        defer { lock.unlock() }
        invalidate(.everything)
    }

    /// **The seam an undo and a redo come through** — a wholesale list swap that says where it
    /// happened, so putting an eraser cut back costs the rectangle rather than the cel.
    ///
    /// `elements = snapshot` followed by `bumpVersion()` was the only way to restore a list, and it
    /// declares `.everything`, so **undoing a cut paid the whole-cel re-walk the cut itself had just
    /// avoided** — TODO (41) bounded the eraser's forward edit and left its undo at 745 ms a press at
    /// 1,000 strokes. The caller does know: an undo restores exactly what one edit replaced, and the
    /// rectangle that bounded the edit bounds its undo too, because it bounds the difference between
    /// the two lists whichever way you read it.
    ///
    /// **Neither half needs a rectangle from the caller when the elements have been drawn before.**
    /// What leaves the list is in the list right now with its footprint measured by the last walk, so
    /// an *undone append* — nothing arrives, one stroke departs — is bounded with `changedInk` nil.
    /// What comes back was measured too, on the walk before it left, and `vacatedInk` is where that
    /// measurement is kept: a *redone append* is therefore bounded with `changedInk` nil as well.
    /// Between them that is the whole of the brush stroke's round trip, which is the commonest pair
    /// of presses in the app and the one the owner reported.
    ///
    /// - Parameters:
    ///   - newValue: the list to put back.
    ///   - changedInk: a rectangle containing the ink of every element `newValue` carries that the
    ///     standing list does not, or nil when the caller cannot prove one. For an undo or a redo
    ///     this is what the *forward* edit declared. Ignored when nothing arrives, and needed only
    ///     for ink this canvas has never walked — an element returning from a previous restore is
    ///     bounded by `vacatedInk` instead.
    ///
    /// **A caller must not rewrite an element in place under its own id through this form.** The
    /// footprints dropped here are chosen by id difference, so an element that stays under its own id
    /// keeps its measured footprint — right when its content is unchanged, and a skipped element
    /// drawing the wrong picture when it is not. Every gesture that reaches this form adds and
    /// removes: `piece(of:samples:parameters:)` mints a fresh id per cut piece and an append is a
    /// new stroke.
    /// `UndoRepairLogicTests.testACutMintsFreshIdsRatherThanRewritingInPlace` is what says so, and
    /// the survivor-order check below is what catches the other way a same-id list can differ. A
    /// caller that *does* rewrite under an id says which ids through
    /// `restoreElements(_:changedInk:rewriting:)`, which is this method with that one extra fact.
    func restoreElements(_ newValue: [VectorElement], changedInk: CGRect?) {
        restoreElements(newValue, changedInk: changedInk, rewriting: [])
    }

    /// **The seam a same-id rewrite comes through** — TODO (41)'s last box, and the prerequisite
    /// TODO (42) names: a slider over a selection is one of these per tick.
    ///
    /// A recolour, an Apply Brush, a text retype, a video's crop, an animation-group retag with its
    /// compensation and every lasso-move nudge all put an element back **at its own index under its
    /// own id with different content**. The id-difference analysis above sees no departure and no
    /// arrival for such an element, so until this existed every one of them declared `.everything`
    /// and paid the whole-cel walk — ~142 ms at the owner's density, 745 ms at 1,000 strokes.
    ///
    /// **What a rewrite's damage is, and where each half comes from.** The picture standing on the
    /// canvas holds the element's *old* ink, and the next picture must hold its *new* ink; the damage
    /// is the union of the two. The old half is read here, *before* the splice, off the same tables a
    /// departure is read from — `paintedBounds` for a stroke (a measurement), `derivedFootprint` for
    /// anything else (a containment proof) — so it is exactly as trustworthy as a departure's. The new
    /// half is `derivedFootprint` of the new value for a non-stroke, which is a proof again, and for a
    /// stroke it is a **hint**: the old measurement when nothing that places a dab changed (a colour,
    /// an opacity, a tag), and otherwise `strokeInkHint(of:)`, the centre line's box padded by the
    /// new brush's reach. A hint is enough for a stroke and would not be for anything else, for the
    /// reason `vacatedInk`'s doc gives: the rewritten element loses its `paintedBounds` entry here, so
    /// `renderLocalContent` draws it, measures it, and widens the clip if it escaped. A stroke's
    /// under-declared new half costs a second clipped walk and cannot draw a wrong picture; a
    /// non-stroke's is never under-declared because it is never estimated.
    ///
    /// **Neither half is captured and reused.** An undo of a rewrite is another rewrite through this
    /// same method, and it reads the departing half off the canvas *at the press* rather than off a
    /// rectangle the forward edit remembered — because if the forward edit's hint was too small and
    /// the render widened past it, a remembered rectangle would under-declare the ink now standing,
    /// outside the clip, where nothing can notice. Reading the live measurement is what makes the
    /// undo of a hint-bounded rewrite exact.
    ///
    /// **A rewritten stroke with no measured footprint contributes nothing to the old half, and that
    /// is an argument rather than a shortcut.** An entry is only ever removed by `.everything`, which
    /// drops every base a repair could start from, or by a region site that declared a rectangle
    /// containing the element's ink — which every base then carries in its pending region. So a stroke
    /// with no entry has its old ink either in no base at all or inside a region the next repair
    /// already redraws; in neither case is there anything to declare. This is the case TODO (42)'s
    /// slider lives in: its second tick arrives before the first tick's render has measured anything,
    /// and `.everything` there would be a full walk on every tick but the first.
    /// `UndoRepairLogicTests.testASecondRewriteBeforeTheFirstHasRenderedIsStillBounded` pins it and
    /// the mutation that reddens it is in `applyToRegionBase`: taking `rect` instead of
    /// `standing.region.union(rect)`.
    ///
    /// - Parameters:
    ///   - newValue: the list to put back.
    ///   - changedInk: a rectangle containing the ink of every element `newValue` carries that the
    ///     standing list does not — new ids and rewritten ids alike — or nil when the caller cannot
    ///     prove one, which every rewrite site passes.
    ///   - rewritten: the ids the caller **may** have rewritten under their own id. Over-declaring
    ///     costs the footprint of an element that did not change and can never draw a wrong picture;
    ///     an id in this set that is in only one of the two lists is an ordinary add or remove. A
    ///     selection's whole membership is a correct answer.
    func restoreElements(_ newValue: [VectorElement], changedInk: CGRect?,
                         rewriting rewritten: Set<UUID>) {
        lock.lock()
        defer { lock.unlock() }
        // A render may still be working on the appended tail. Each slot independently retains the
        // pre-append picture, and its prefix count certifies exactly which list it depicts.
        let restoresAppendPrefix = rewritten.isEmpty && newValue.count < _elements.count
            && (incrementalBase?.prefixCount == newValue.count
                || reducedRender?.incrementalBase?.prefixCount == newValue.count)
            && _elements.prefix(newValue.count).lazy.map(\.id).elementsEqual(newValue.lazy.map(\.id))
        let change = replacement(by: newValue, rewriting: rewritten)
        let damage = restoreDamage(to: newValue, departed: change.departed, rewrites: change.rewrites,
                                   changedInk: changedInk)
        // **Undo from kept pixels**: the standing picture is a picture of the standing list, and a patch
        // an in-place repair kept turns it into a picture of the list coming back — so the next render
        // copies the patch in and walks nothing. Read before the swap, because it is the standing list
        // the patch has to be over.
        let kept = restoresAppendPrefix ? nil : keptPatchLocked(restoring: newValue)
        _elements = newValue
        // No `dropIncrementalBase()` here, though the `elements` setter has one: `restoreDamage`
        // returns only `.everything` or `.region` and `applyToIncrementalBase` drops the base for
        // both, so the call was unobservable. MEASURED by mutation — deleting it left all thirteen
        // of `UndoRepairLogicTests` green, which is what a line that cannot be reddened means.
        //
        // **Before the forget, which is the only ordering constraint here**: the footprints being
        // handed to `vacatedInk` are the ones about to be removed.
        rememberVacatedInk(departed: change.departed, arriving: change.arriving)
        forgetPaintedBounds(change.departed.lazy.map(\.id))
        // A rewritten element's entry was a promise it has not changed, and it has. Forgotten rather
        // than moved to `vacatedInk`: the id is still in the list, and the next walk measures it.
        forgetPaintedBounds(change.rewrites.lazy.map(\.new.id))
        invalidate(damage, restoringAppendPrefix: restoresAppendPrefix)
        if let kept {
            // The two pictures differ only inside the patch, so it is the whole of the repair whatever
            // `restoreDamage` could prove: a claim as strong as a measured region, and cheaper.
            regionBase = (kept.memo, kept.patch.patch.canvasRect)
            regionBaseSuppression = nil
            pendingKept = kept.patch
        }
    }

    /// The kept patch that turns the standing picture into a picture of `newValue`, with that picture's
    /// wrapper — nil unless the memo stands, shows the standing list with nothing hidden, and a patch
    /// was kept over exactly that list for exactly this one. Caller must hold `lock`.
    private func keptPatchLocked(restoring newValue: [VectorElement]) -> (patch: KeptPixels, memo: UIImage)? {
        guard let memo = cachedImage, LayerPicture.of(memo) != nil, _suppressedElementIDs.isEmpty,
              let shown = pictureList, Self.sameList(shown, _elements),
              let patch = keptPixels.last(where: { Self.sameList($0.over, _elements) && Self.sameList($0.restores, newValue) })
        else { return nil }
        return (patch, memo)
    }

    /// **How a list that replaces the standing one differs from it by id** — what left, and the
    /// standing/new pair of each element the caller may have rewritten under its own id. Taken
    /// before any splice, because afterwards the list no longer holds what left it and a rewritten
    /// element's old value is gone. Caller must hold `lock`.
    private func replacement(by newValue: [VectorElement], rewriting rewritten: Set<UUID>)
        -> (arriving: Set<UUID>, departed: [VectorElement],
            rewrites: [(old: VectorElement, new: VectorElement)]) {
        let arriving = Set(newValue.lazy.map(\.id))
        var departed: [VectorElement] = []
        var standingRewritten: [UUID: VectorElement] = [:]
        standingRewritten.reserveCapacity(rewritten.count)
        for element in _elements {
            if !arriving.contains(element.id) {
                departed.append(element)
            } else if rewritten.contains(element.id) {
                standingRewritten[element.id] = element
            }
        }
        var rewrites: [(old: VectorElement, new: VectorElement)] = []
        rewrites.reserveCapacity(standingRewritten.count)
        if !standingRewritten.isEmpty {
            for element in newValue {
                guard let old = standingRewritten[element.id] else { continue }
                rewrites.append((old, element))
            }
        }
        return (arriving, departed, rewrites)
    }

    /// Moves the departing elements' measured footprints into `vacatedInk`, and takes out the ids
    /// that have just come back. Caller must hold `lock`.
    ///
    /// An id in the list again is `paintedBounds`' business: it will have a real measurement after
    /// the next walk, and a hint left here would be a second answer to a question that now has a
    /// first one. Dropping it is also what keeps the table's size a function of what is *out* of the
    /// list rather than of how long the session has been running.
    ///
    /// **Walks the table rather than the arrivals**, which is the difference between a few lookups and
    /// one per element in the document. `arriving` is the whole new list — thousands of ids on the
    /// canvas this exists for — and `vacatedInk` holds one entry per stroke currently undone, which is
    /// a handful. MEASURED: the press span is 2 µs an element before this method exists at all
    /// (PERFORMANCE.md §11.11), so a second pass over the list would be a measurable share of it.
    private func rememberVacatedInk(departed: [VectorElement], arriving: Set<UUID>) {
        guard !departed.isEmpty || !vacatedInk.isEmpty else { return }
        for id in vacatedInk.keys where arriving.contains(id) { vacatedInk.removeValue(forKey: id) }
        for element in departed {
            guard let rect = paintedBounds[element.id] else { continue }
            vacatedInk[element.id] = rect
        }
        if vacatedInk.count > Self.vacatedInkLimit { vacatedInk.removeAll(keepingCapacity: false) }
    }

    /// The union of what the elements `newValue` carries and the standing list does not will paint,
    /// or nil when any one of them cannot be bounded — in which case the caller cannot bound the half
    /// of a restore it did not measure. Caller must hold `lock`.
    ///
    /// **Two different arguments, one per kind, and the split is structural rather than stylistic.**
    /// A stroke's extent is a dab walk, which BRUSH.md §12 stage 8 refuted deriving from the brush, so
    /// the only rectangle that can be had for one is the *measurement* `vacatedInk` kept while its id
    /// was out of the list. Everything else is drawn from stored geometry that this element carries
    /// with it, so its rectangle is derived rather than remembered — `derivedFootprint(of:)`, whose
    /// doc carries the containment proof for each kind.
    ///
    /// **`vacatedInk` is read in the stroke arm and nowhere else**, which is what keeps the invariant
    /// its doc comment argues for: a hint the escape check can correct is spent only on the kind the
    /// escape check watches. A fill's rectangle never goes through that table at all.
    ///
    /// **No extra margin is needed on the stroke arm.** The restored element is the same
    /// `VectorStroke` value that left, restored from a snapshot, so its dabs land where the walk that
    /// measured this rectangle put them. To Cross fragments likewise keep the departing stroke's
    /// dab lattice and seed and only select a subrange of its walk; the departing bounds already
    /// cover their ink, and the cut seeds measured bounds for their fresh ids. MEASURED —
    /// `UndoRepairBench`'s `repairsWidened` stays 0 across every stroke count, which is the operand
    /// that would move if this were an estimate rather than a measurement.
    ///
    /// **A stroke this canvas has never walked is bounded by `strokeInkHint(of:)` since TODO (41)'s
    /// last box**, and the safety argument is `vacatedInk`'s own, one step further: the arriving
    /// stroke has no `paintedBounds` entry, so the repair draws it, measures it, and widens the clip
    /// if it escaped. The hint is spent on sizing the rectangle and on nothing else, so a bad one
    /// costs a second clipped walk rather than a picture. The case that needed it is a recolour under
    /// Cut: the pieces a straddling stroke is split into arrive under fresh ids that nothing has ever
    /// measured, and before this arm every such recolour fell to the whole-cel walk however small the
    /// loop was.
    private func inkOfArrivals(in newValue: [VectorElement], standing: Set<UUID>) -> CGRect? {
        var union = CGRect.null
        let floor = lowestRepairResolution
        for element in newValue where !standing.contains(element.id) {
            if let stroke = element.stroke {
                guard let rect = vacatedInk[stroke.id] ?? Self.strokeInkHint(of: stroke) else { return nil }
                union = union.union(rect)
                continue
            }
            guard let rect = Self.derivedFootprint(of: element, lowestResolution: floor) else { return nil }
            union = union.union(rect)
        }
        return union.isNull ? nil : union
    }

    /// **Where a stroke's ink will probably land, read off its geometry and its brush — a hint for
    /// sizing a repair rectangle, never a bound.** TODO (41)'s last box.
    ///
    /// BRUSH.md §12 stage 8 refuted a box derived from the brush as a *bound*: `ResponseCurve` does
    /// not clamp, so no number read off the brush limits what a dab paints. What is asked of this is
    /// weaker and is safe for a different reason: every caller spends it only on an element that has
    /// no `paintedBounds` entry, which `renderLocalContent` therefore draws, measures and escape-checks
    /// (`LocalContent.escaped`). A hint that is too small costs one more clipped walk; a hint that is
    /// too large costs a slightly bigger repair. Neither is a wrong picture.
    ///
    /// The terms are the ones the engine already agrees on. The centre line's box is
    /// `StrokeGeometry.bounds(of:padding:)`, which the residue collector and the spatial index read;
    /// the reach is `StrokeGeometry.stampRadius(forPressure:brush:size:)` at full pressure, which is
    /// `BrushStamper.stampDab`'s own radius (`maxPaintReach` reads it for the same purpose); and the
    /// scatter is `BrushStamper.applyScatter`'s amplitude, `2 × radius × amount` on each of two axes,
    /// which is the furthest a dab centre is ever moved off the line. A brush whose size row is
    /// driven by something other than pressure — velocity, a random field — can exceed this at full
    /// pressure, and the escape check is what answers that; `BrushModulations.isPressureOnly` is the
    /// same limit stated for the eraser, which cannot retry and so refuses instead.
    ///
    /// The width used is `size`, which for a distorted stroke is the footprint envelope rather than
    /// the artist's width — `StrokePlacement.restSize`'s doc says why that is the right number for a
    /// bounds reader.
    private static func strokeInkHint(of stroke: VectorStroke) -> CGRect? {
        let values = stroke.brush.dabValues(atPressure: 1)
        let radius = Swift.max(stroke.size * CGFloat(values.size), 0.5) / 2
        let scatter = 2 * radius * CGFloat(abs(values.scatterAcross) + abs(values.scatterAlong))
        return StrokeGeometry.bounds(of: stroke.samples, padding: radius + scatter)
    }

    /// **The new half of a rewritten stroke's damage** — see `restoreElements(_:changedInk:rewriting:)`.
    ///
    /// The old measurement is exact for the new value when nothing that places or sizes a dab has
    /// changed — the same samples, the same lattice, the same distort, the same size and the same
    /// brush — which is a recolour, an opacity change, a tag, a visibility threshold. The comparisons
    /// are cheap by construction: a rewrite copies the struct and replaces one field, so the sample
    /// arrays share storage and `==` answers off the buffer identity without walking them.
    /// Anything else is `strokeInkHint(of:)` on the new value, which is the only place the *new*
    /// brush's reach enters — the mutation `UndoRepairLogicTests` names is padding by the old one.
    private static func rewrittenInk(of new: VectorStroke, replacing old: VectorStroke,
                                     measured: CGRect?) -> CGRect? {
        if let measured, new.samples == old.samples, new.lattice == old.lattice,
           new.placement == old.placement, new.size == old.size, new.brushRef == old.brushRef {
            return measured
        }
        return strokeInkHint(of: new)
    }

    /// **The smallest raster resolution a region declared right now can be repaired at.** Native, or
    /// the reduced slot's if one is standing — and nothing lower, because a request at any other
    /// resolution replaces the slot with a full walk (`reducedRender`'s doc), which has no base to
    /// repair and so never reads the rectangle. Caller must hold `lock`.
    ///
    /// Exists for `derivedFootprint(of:lowestResolution:)`'s text arm, whose one inexact term is a
    /// *device*-pixel quantity: the rasteriser's overshoot past a glyph outline is the same number of
    /// pixels at any scale, so in canvas points it is that number divided by the resolution, and the
    /// rectangle handed to both bases has to be padded for the smaller of the two.
    private var lowestRepairResolution: CGFloat {
        min(1, reducedRender?.resolution ?? 1)
    }

    /// **Where a non-stroke element's ink provably lies, read off its own stored geometry** — or nil
    /// when no rectangle can be proven and the caller must fall back to `.everything`. TODO (41).
    ///
    /// **The bar here is higher than for anything `paintedBounds` holds, and it is worth saying why
    /// before the per-kind arguments.** A stroke's rectangle is corrected in flight: `renderLocalContent`
    /// draws every element it has no measurement for, measures it, and widens the clip if it escaped
    /// (`LocalContent.escaped`). That check watches *strokes only* — the walk takes no measurement of a
    /// fill, an image, a text object or a video — and it could not help a **departure** in any case,
    /// because what a departure leaves behind is stale pixels *outside* the clip, where by construction
    /// nothing draws and so nothing can notice. So a rectangle here that is too small is a corrupted
    /// picture with no retry behind it, where one that is too large is only slow. Every arm below is
    /// therefore a containment argument, and the one arm that has none refuses.
    ///
    /// * **A fill** is `cg.addPath(path); cg.fillPath()` and nothing else. Antialiasing is per-pixel
    ///   coverage *of the path*, so a pixel the path does not reach gets none: the ink is inside
    ///   `boundingBoxOfPath`. The one point of slack is `addFill(path:)`'s, for its
    ///   measured reason — the stored path is float32, so 20.3 comes back 20.299999237.
    /// * **A placed image and a video** are both `concatenate(placement)` then a draw confined to
    ///   `CGRect(-natural/2, natural/2)`, which is exactly the rectangle `quad(of:)` maps — the shared
    ///   function, so the bound and the picture cannot drift apart. The source rect is inflated by one
    ///   *local* unit before mapping, which covers the one thing that reaches outside it: the video
    ///   placeholder's border is stroked at `max(2/scale, 0.5)` local units about a line inset
    ///   `1/scale`, so when the floor bites (`scale > 4`) its outer edge stands `0.25 - 1/scale < 0.25`
    ///   local units proud of the rect. A decoded frame and a placed image stand none.
    /// * **A text object whose box clips is bounded by the box.** `draw(text:into:)` has
    ///   three arms — an affine concatenate, a warp, and a translated bounding-box draw — and all
    ///   three pass `clip: !frame.autoSize` down to `TextLayout.draw`, which turns it into a
    ///   `CGContext.clip` on the box. A hard clip is a proof: with it the ink is inside the box quad,
    ///   whose hull is `frame.boundingBox`.
    /// * **A pristine (`autoSize`) text object is bounded by a measurement of its glyph ink**, and
    ///   the measurement is the whole of what closed TODO (41)'s second box. Its box was grown by
    ///   `CTFramesetterSuggestFrameSizeWithConstraints`, a *typographic* extent that glyph ink runs
    ///   past by however much a font's italic overhang, swashes or accents care to, so the box is not
    ///   a bound and neither is `TextMeasure.inkBounds`, which builds one from line boxes.
    ///   `TextMeasure.glyphOutlineBounds(of:)` is `CTLineGetImageBounds` — the outline CoreGraphics
    ///   rasterises from — on the same `CTFrame` the flatten draws, carried through the same map. It
    ///   is exact about the outline (its doc carries the measurement) and inexact about one thing:
    ///   the rasteriser widens hairline features to about a pixel, so ink lands a fraction past the
    ///   outline. That is `TextMeasure.glyphRasterOvershoot`, a *device*-pixel figure, and it is why
    ///   this function takes `lowestResolution`: a repair of this rectangle can run at native or at
    ///   the standing reduced slot's resolution, and a pixel of overshoot at resolution `r` is `1/r`
    ///   canvas points. `TextInkFootprintLogicTests` is the pixel sweep that says the padded
    ///   rectangle holds — every non-transparent pixel, every face the app exposes, both
    ///   resolutions — and reddens one pixel smaller.
    ///
    /// **A `.null` answer is a real answer and not a refusal**: an element the walk's own guards make
    /// draw nothing paints nowhere, so it contributes nothing to a union. The empty-string and
    /// zero-box tests below are `draw(text:into:)`'s own, spelled the same way round — and a
    /// text object whose every line has empty image bounds (a string of spaces) is the same case
    /// one level down.
    ///
    /// Strokes answer nil, which is not a limitation but the rule: see `inkOfArrivals(in:standing:)`.
    fileprivate static func derivedFootprint(of element: VectorElement, lowestResolution: CGFloat) -> CGRect? {
        // The float32/antialias slack `addFill(path:)` measured, in canvas points.
        let slack: CGFloat = 1
        switch element {
        case .stroke:
            return nil
        case .fill(let fill):
            guard let path = fill.cgPath else { return .null }
            return path.boundingBoxOfPath.insetBy(dx: -slack, dy: -slack)
        case .image(let image):
            return placedFootprint(of: image, slack: slack)
        case .video(let video):
            return placedFootprint(of: video, slack: slack)
        case .stream(let stream):
            return placedFootprint(of: stream, slack: slack)
        case .text(let text):
            let box = text.frame.boundingBox
            guard !text.recipe.string.isEmpty, box.width > 0, box.height > 0 else { return .null }
            guard text.frame.autoSize else { return box.insetBy(dx: -slack, dy: -slack) }
            let outline = TextMeasure.glyphOutlineBounds(of: text)
            guard !outline.isNull else { return .null }
            // A resolution that is not positive is not a resolution; refusing is the honest answer
            // rather than a pad of infinity or a division by zero.
            guard lowestResolution > 0 else { return nil }
            let pad = TextMeasure.glyphRasterOvershoot / lowestResolution
            return outline.insetBy(dx: -pad, dy: -pad)
        }
    }

    /// `quad(of:)`'s rectangle, grown by one local unit before it is mapped and by `slack` after —
    /// see `derivedFootprint(of:)` for what each of the two covers.
    private static func placedFootprint(of element: some PlacedRectangle, slack: CGFloat) -> CGRect {
        let size = element.naturalSize
        guard size.width > 0, size.height > 0 else { return .null }
        var t = element.placement
        let source = CGRect(x: -size.width / 2, y: -size.height / 2,
                            width: size.width, height: size.height).insetBy(dx: -1, dy: -1)
        let mapped = CGPath(rect: source, transform: &t).boundingBoxOfPath
        guard !mapped.isNull, !mapped.isInfinite else { return .null }
        return mapped.insetBy(dx: -slack, dy: -slack)
    }

    /// The tightest damage a restore to `newValue` can prove. Caller must hold `lock`.
    ///
    /// Three things make it `.everything`: the survivors are re-ordered, something arrives that
    /// neither the caller nor `inkOfArrivals(in:standing:)` can bound, or a stroke departs that was
    /// never measured, which is `regionDamage(replacing:)`'s own answer.
    ///
    /// **A departing fill, image, video or text object used to be a fourth and is not any more** —
    /// TODO (41). The reason it was is that `renderLocalContent` measures no footprint for those
    /// kinds, and the reason that stopped mattering is that it does not have to: their extent is
    /// stored geometry rather than a dab walk, so `derivedFootprint(of:lowestResolution:)` reads it
    /// off the element itself — for a pristine text box, by measuring the glyph outlines the element's
    /// recipe lays out. Each arm's containment proof is in that function's doc.
    ///
    /// **The union on the last line is the one thing here that reads as redundant and is not**, so
    /// the experiment is recorded rather than the argument. Reasoning about one stroke says it *is*
    /// redundant, and correctly: a cut through a stroke's middle leaves a piece either side, and the
    /// box of the two pieces contains the parent's — the gap between them is inside it by
    /// construction — so `vacated` already bounds everything that arrives. Twelve tests agreed;
    /// `return .region(vacated)` left every one of them green.
    ///
    /// **What that reasoning misses is that the two halves are unions over different sets.** A
    /// gesture crosses several strokes (PERFORMANCE.md §11.10's cross-eraser drag is nothing else)
    /// and one list swap puts all of them back together. A stroke *deleted* outright leaves no piece,
    /// so `vacated` says nothing about where it was; a stroke *split* elsewhere in the same gesture
    /// leaves pieces, so `departing` is non-empty and this line — not the `guard` above it — is the
    /// one taken. Only the caller's rectangle covers the deletion. MEASURED by mutation:
    /// `UndoRepairLogicTests.testUndoingAGestureThatSplitOneStrokeAndDeletedAnotherFarAwayNeedsBothHalves`
    /// goes from `regionRepairsWidened` 0 to 1 without it — the escape check keeps the picture right
    /// and the press pays two walks, which is the bug TODO (41) exists to remove.
    ///
    /// **A rewrite is a departure and an arrival under one id, and it is bounded by exactly those two
    /// arguments** — `restoreElements(_:changedInk:rewriting:)` carries the whole of it. The one
    /// asymmetry with a departure by id is stated there: a rewritten *stroke* with no measurement
    /// contributes nothing to the old half, where a departing stroke with none says `.everything`
    /// (`regionDamage(replacing:)`). Both are correct; the departing rule is merely the conservative
    /// one and was written first, and TODO (42)'s per-tick rewrite is what made the sharper argument
    /// worth making.
    private func restoreDamage(to newValue: [VectorElement], departed: [VectorElement],
                               rewrites: [(old: VectorElement, new: VectorElement)],
                               changedInk: CGRect?) -> Damage {
        var departing: [VectorStroke] = []
        departing.reserveCapacity(departed.count)
        // The two halves of a departure are bounded by two different arguments — a stroke by the
        // measurement the last walk took of it, everything else by the geometry it stores — so they
        // are accumulated separately and unioned at the end. `departed` is filtered out of
        // `_elements`, so these are the values standing on the canvas right now: the geometry read
        // here is the geometry the standing picture was drawn from.
        var derivedDeparted = CGRect.null
        let floor = lowestRepairResolution
        for element in departed {
            if let stroke = element.stroke {
                departing.append(stroke)
                continue
            }
            guard let rect = Self.derivedFootprint(of: element, lowestResolution: floor) else { return .everything }
            derivedDeparted = derivedDeparted.union(rect)
        }
        // The rewritten elements' two halves, read off the same two tables and by the same two
        // arguments. `old` is the value standing on the canvas — the one the picture was drawn from
        // — and `new` is the one the next picture must show.
        var rewrittenInk = CGRect.null
        for (old, new) in rewrites {
            // **A suppressed element is in no picture this canvas holds, before or after.** Every
            // memo and base was walked under the standing suppression set — changing that set is
            // `.everything` — so rewriting an element the walk skips changes no pixel anywhere, and
            // it contributes nothing to either half. This is the lasso-move nudge with the latch
            // armed: the lifted pieces are what move, the latch draws them, and this canvas's own
            // picture is of everything else. When the float commits, un-suppressing them is the
            // `.everything` that draws the new geometry.
            if _suppressedElementIDs.contains(new.id) { continue }
            if let oldStroke = old.stroke, let newStroke = new.stroke {
                let measured = paintedBounds[oldStroke.id]
                if let measured { rewrittenInk = rewrittenInk.union(measured) }
                guard let arriving = Self.rewrittenInk(of: newStroke, replacing: oldStroke,
                                                       measured: measured) else { return .everything }
                rewrittenInk = rewrittenInk.union(arriving)
                continue
            }
            // A kind change under one id — a stroke replaced by a fill, say — is not something any
            // site does, and it takes the conservative answer rather than a per-kind cross product.
            guard old.stroke == nil, new.stroke == nil else { return .everything }
            guard let was = Self.derivedFootprint(of: old, lowestResolution: floor),
                  let will = Self.derivedFootprint(of: new, lowestResolution: floor) else { return .everything }
            rewrittenInk = rewrittenInk.union(was).union(will)
        }
        // **Two lists holding the same ids in a different order draw different pixels**, and neither
        // an arrival nor a departure says so — z-position is what a display list means. Comparing the
        // survivors in order is what closes that, and it is the one difference the id sets are blind
        // to. A rewritten element is a survivor here: it keeps its index, and this is what checks it.
        let standing = Set(_elements.lazy.map(\.id))
        let departedIDs = Set(departed.lazy.map(\.id))
        guard _elements.lazy.map(\.id).filter({ !departedIDs.contains($0) })
            .elementsEqual(newValue.lazy.map(\.id).filter(standing.contains)) else { return .everything }

        let arrivingInk: CGRect
        if !newValue.contains(where: { !standing.contains($0.id) }) {
            // Nothing arrives by id, so what departs and what is rewritten is the whole of the
            // difference.
            arrivingInk = .null
        } else if let changedInk {
            arrivingInk = changedInk
        } else if let derived = inkOfArrivals(in: newValue, standing: standing) {
            // **The caller has no rectangle and the arrivals can supply one between them.** A redone
            // append is this case: the gesture declared `.appended`, so `foldGestureDamage` handed
            // both closures a nil, and the ink coming back is ink this canvas measured on the walk
            // that first drew it. See `vacatedInk` for why a stale answer there costs a retry rather
            // than a picture, and `derivedFootprint(of:)` for why a fill needs no such retry.
            arrivingInk = derived
        } else {
            return .everything
        }
        var vacated = derivedDeparted.union(rewrittenInk)
        if !departing.isEmpty {
            guard case .region(let measured) = regionDamage(replacing: departing) else { return .everything }
            vacated = vacated.union(measured)
        }
        return .region(vacated.union(arrivingInk))
    }

    /// True when a rendered image of either quality is memoized — what cache eviction counts. A cel
    /// holding only a `.preview` render is just as much of a claim on memory.
    var hasCachedImage: Bool {
        lock.lock()
        defer { lock.unlock() }
        // `incrementalBase` is counted because between an append and the render that consumes it,
        // it is the *only* reference to a canvas-sized bitmap. Leaving it out would let eviction
        // read "nothing cached" off a cel holding 8 MB at 2048×1024. `regionBase` is the same claim
        // for the same window, one edit shape along.
        // `reducedRender` is counted for the same reason: it is a bitmap this canvas is holding, and
        // although one is ~0.9 MiB rather than 64, a document of the 300-1000 cels the owner draws
        // holds one per cel that has been thumbnailed.
        return cachedImage != nil || cachedPreviewImage != nil
            || incrementalBase != nil || regionBase != nil || reducedRender != nil
    }

    /// **Bytes of memoized render this canvas is holding** — what `VectorRenderCache` charges it.
    ///
    /// `hasCachedImage`'s question asked in bytes, and it has to be bytes rather than a count for the
    /// same reason the cache does: a canvas can hold **two** canvas-sized pictures at once (`.full`
    /// and `.preview`), so counting canvases understates a document mid-slider-drag by a factor of
    /// two. `incrementalBase` and `regionBase` are deliberately *not* added on top — at the identity
    /// transform each is the very object `cachedImage` holds (see their doc comments), so adding them
    /// would charge one bitmap three times.
    ///
    /// Measured off the `CGImage` rather than from `size`, so a memo at a reduced render size is
    /// charged what it is rather than what the canvas would be.
    var cachedImageBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return cachedImageBytesLocked()
    }

    /// `cachedImageBytes` for the callers that already hold the lock. Caller must hold `lock`.
    private func cachedImageBytesLocked() -> Int {
        func bytes(_ image: UIImage?) -> Int {
            guard let cg = image?.cgImage else { return 0 }
            return cg.bytesPerRow * cg.height
        }
        var total = bytes(cachedImage) + bytes(cachedPreviewImage)
        // The one window in which a base is the *only* reference to a bitmap: between an append or a
        // region edit and the render that consumes it. `hasCachedImage` counts these for exactly this
        // reason, and leaving them out would let the budget read 0 bytes off a cel holding 8 MB.
        if cachedImage == nil {
            if let incrementalBase { total += bytes(incrementalBase.image) }
            else if let regionBase { total += bytes(regionBase.image) }
        }
        // The reduced slot, by the same rule one resolution down: its memo and its two bases are one
        // object while the memo is standing, and only a base survives an invalidation alone.
        if let slot = reducedRender {
            total += bytes(slot.image)
            if slot.image == nil {
                if let base = slot.incrementalBase { total += bytes(base.image) }
                else if let base = slot.regionBase { total += bytes(base.image) }
            }
        }
        return total
    }

    /// Whether this canvas holds a picture at full resolution — its memo of either quality, or a base an
    /// edit repairs (each canvas-sized) — as opposed to only its reduced slot. What
    /// `VectorRenderCache.letGo` asks before letting a canvas's pictures go.
    var holdsFullResolutionPicture: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cachedImage != nil || cachedPreviewImage != nil || incrementalBase != nil || regionBase != nil
    }

    /// Frees the memoized render without touching the content. Deliberately not `invalidate()`:
    /// `version` means "the content changed", and bumping it would make version-keyed consumers
    /// believe an edit happened when nothing did. See `CanvasManager.evictDistantVectorRenderCaches`.
    func dropCachedImage() {
        // Before the lock: `VectorRenderCache` takes its own lock and never a canvas's, so the
        // ordering rule (canvas → cache, never cache → canvas) holds either way, and doing it first
        // means a canvas is out of the registry for the whole window in which it holds nothing.
        VectorRenderCache.noteDropped(self)
        lock.lock()
        defer { lock.unlock() }
        cachedImage = nil
        cachedPreviewImage = nil
        // Eviction frees pixels; a base kept here would be pixels it did not free.
        dropIncrementalBase()
        regionBase = nil
        reducedRender = nil
        // The picture is gone; the kept patches stay, because they are true of any picture of their
        // lists — the next walk draws the same pixels.
        pictureList = nil
        pictureFootprints = [:]
        pendingKept = nil
        // The measured footprints are a few dozen bytes an element and are what makes the *next*
        // region edit cheap, so eviction keeps them: they are not pixels, and they stay true —
        // nothing about the display list changed here.
    }

    // MARK: - Mutation

    func addStroke(_ stroke: VectorStroke) {
        lock.lock()
        defer { lock.unlock() }
        let index = Self.insertionIndex(forKind: .stroke, in: _elements)
        _elements.insert(.stroke(stroke), at: index)
        // `.stroke` is the highest kind, so this is always the end of the list — but the declaration
        // is *derived* from where the element actually landed rather than asserted from that
        // argument, so a kind numbered above `.stroke` later cannot turn it into a lie.
        invalidate(Self.damage(ofInsertAt: index, into: _elements))
    }

    @discardableResult
    func addImage(_ element: VectorImageElement) -> VectorImageElement {
        lock.lock()
        defer { lock.unlock() }
        // An image goes *below* the first stroke, so on a cel with any line art on it this is a
        // middle insert and declares `.everything`. It is an append on a cel that holds only images
        // and fills, which is what an import onto a fresh layer is.
        let index = Self.insertionIndex(forKind: .image, in: _elements)
        _elements.insert(.image(element), at: index)
        invalidate(Self.damage(ofInsertAt: index, into: _elements))
        return element
    }

    /// Puts a fill **on top of everything already on this canvas** — appended to the end of the
    /// display list, not inserted at `Kind.fill`'s index.
    ///
    /// **This is LASSO_FILL.md §2a, and it is the owner's ruling of 2026-08-21: *"Cover
    /// everything."*** Inserting by kind put every fill below every stroke, so a second fill could
    /// not cover the first (the reported bug) and no fill could ever cover the layer's own line art
    /// (which the owner had provisionally accepted, then overruled after testing). `upsertText`
    /// already appends past the kind order for the same reason — a new object goes above what is
    /// there — so this is that precedent, not a new one.
    ///
    /// **What appending costs, and why it is paid.** The display list is no longer sorted by kind, so
    /// the kind-filtered `fills` setter can no longer reconstruct z-positions from a bucket. Two
    /// things answer that: `splicing` is positional (see there), and every fill mutation registers
    /// undo through `CanvasManager.registerVectorElementsUndo`, which swaps the whole array and has
    /// nothing to reconstruct. Do not reintroduce a fills-bucket undo on top of this.
    func addFill(_ element: VectorFillElement) {
        lock.lock()
        defer { lock.unlock() }
        _elements.append(.fill(element))
        invalidate(.appended(count: 1))
    }

    /// Puts a text object into the display list: **replaced at its own index when one with that id is
    /// already there, appended to the end when it is new.**
    ///
    /// The replace-in-place half is what makes re-editing safe. A text object that has been retyped,
    /// restyled or moved is the same object at the same z-position; removing and re-adding it would
    /// bring it to the front, so an edit to the label *behind* a drawing would silently pull it in
    /// front of it. `VectorTextPersistenceLogicTests` pins that.
    ///
    /// The append half is why `Kind.text` is numbered below `.stroke` rather than above it — see
    /// `Kind`. A brand-new object goes on top of what is already there, which is what every editor
    /// does and what the artist just placed; text and strokes therefore stack chronologically.
    ///
    /// Frames use the same canonical coordinates as every other stored element. Input under an active
    /// pose is pulled back by `CanvasManager.inLayerSpace` before insertion.
    func upsertText(_ element: VectorTextElement) {
        lock.lock()
        defer { lock.unlock() }
        // A brand-new object appends; re-editing one replaces it at its own z-position, which is a
        // middle-of-list edit however small the retype was.
        invalidate(upsertTextLocked(element) ? .appended(count: 1) : .everything)
    }

    /// Drops a text object by id. What an edit session that ends with an empty string does to the
    /// element it re-opened — deleting every character is how an artist removes a label, and leaving
    /// an empty box behind would leave an invisible object they cannot select to get rid of.
    @discardableResult
    func removeText(id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard removeTextLocked(id: id) else { return false }
        invalidate(.everything)
        return true
    }

    /// **The commit half of an edit session, and the session's second and last `invalidate()`.**
    ///
    /// Un-suppressing the element being edited and applying what the artist typed are one event, not
    /// two, so they are one mutation here — `ADD_TEXT.md` §4 rule 4 allows exactly two invalidations
    /// per session (open and commit) and doing this in two calls would spend three. Every bump
    /// cascades into `RasterizeKey`, `LayerContentVersion`, `SandwichKey` and both upload caches,
    /// each costing a fresh canvas-sized flatten and an LRU eviction.
    ///
    /// `element == nil` deletes the object the session opened — the artist emptied the box. Returns
    /// whether the display list actually changed, so an unchanged re-edit or an empty new box
    /// registers no undo step; both still finish through the same suppression owner.
    @discardableResult
    func commitTextEdit(editingID: UUID?, element: VectorTextElement?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var listChanged = false
        var appended = false
        if let element {
            if _elements.first(where: { $0.id == element.id })?.text != element {
                appended = upsertTextLocked(element)
                listChanged = true
            }
        } else if let editingID, removeTextLocked(id: editingID) {
            listChanged = true
        }
        let wasSuppressing = !_suppressedElementIDs.isEmpty
        _suppressedElementIDs = []
        // Un-suppressing is not an append: the element coming back into the walk is at the
        // z-position it has always occupied, so the picture the memo holds is missing something in
        // the *middle*. Only a session that placed a brand-new object with nothing suppressed —
        // which is the commit of a box opened on empty paper — is a pure append.
        if listChanged || wasSuppressing {
            invalidate(appended && !wasSuppressing ? .appended(count: 1) : .everything)
        }
        return listChanged
    }

    /// Caller must hold `lock`. See `upsertText(_:)` for the replace-in-place / append rule.
    /// Returns whether the element was **appended** rather than replaced in place, which is the
    /// difference between the two `Damage` cases its callers declare.
    @discardableResult
    private func upsertTextLocked(_ element: VectorTextElement) -> Bool {
        if let index = _elements.firstIndex(where: { $0.id == element.id }) {
            _elements[index] = .text(element)
            return false
        }
        _elements.append(.text(element))
        return true
    }

    /// Caller must hold `lock`.
    private func removeTextLocked(id: UUID) -> Bool {
        guard let index = _elements.firstIndex(where: { $0.id == id && $0.text != nil }) else { return false }
        _elements.remove(at: index)
        return true
    }

    /// What `addFill(path:paint:...)` put on the canvas: the new element's id, and the
    /// rectangle that contains its ink.
    struct AddedFill {
        let id: UUID
        let ink: CGRect
    }

    /// Builds a fill in canonical coordinates, on top of everything already here.
    /// - Returns: its id and the rectangle its undo step declares as changed ink.
    ///
    ///   It is exact rather than an estimate, which is what separates a fill from a stroke: `draw
    ///   (fill:into:)` adds this very path and fills it, and a fill's antialiasing is per-pixel
    ///   coverage of the path — a pixel the path does not reach has none — so nothing lands outside
    ///   `boundingBoxOfPath` at all. A stroke's extent is a dab walk and is *measured*
    ///   (`paintedBounds`) for BRUSH.md §12 stage 8's reason; a fill's is its geometry.
    ///
    ///   **The inset is not an antialiasing margin, which is what it was written as.** MEASURED by
    ///   mutation: dropping it reddens `testAddingAFillReportsWhereItLandedSoItsRedoCanBeBounded` on
    ///   its *containment* assertion, not its picture — the box measured here is of the **stored**
    ///   path, whose coordinates are float32, so it comes back a fraction *smaller* than the rect the
    ///   caller asked to fill (20.3 stores as 20.299999237). One point of slack covers that with room
    ///   to spare, and costs nothing: `repairClip` rounds the clip out to integral regardless.
    ///
    @discardableResult
    func addFill(path: CGPath, paint: FillPaint, opacity: Double = 1.0, evenOddFill: Bool = false) -> AddedFill {
        let fill = VectorFillElement(path: path, paint: paint,
                                     opacity: opacity, evenOddFill: evenOddFill)
        addFill(fill)
        guard let placed = fill.cgPath else { return AddedFill(id: fill.id, ink: .null) }
        return AddedFill(id: fill.id, ink: placed.boundingBoxOfPath.insetBy(dx: -1, dy: -1))
    }

    /// `addFill(path:paint:...)` with a flat colour, returning only where the fill landed —
    /// what every caller that has no use for the new element's id asks for.
    @discardableResult
    func addFill(path: CGPath, color: CodableColor, opacity: Double = 1.0, evenOddFill: Bool = false) -> CGRect {
        addFill(path: path, paint: .solid(color), opacity: opacity, evenOddFill: evenOddFill).ink
    }

    /// Places content around its fixed `pivot` at the Move box's position, scale and rotation.
    static func affine(from t: LayerTransform, pivot: CGPoint) -> CGAffineTransform {
        affine(from: t, aspect: 1, stretchAxis: 0, pivot: pivot)
    }

    /// The same, for a box the Move bar's **Freeform** has stretched: `aspect` is how much wider than
    /// tall the box is, and the two axis scales it implies come from
    /// `ObjectTransformFrame.axisScales(scale:aspect:)` rather than being spelled again here — the box
    /// and the geometry it maps must not be able to disagree about which axis is which.
    /// `aspect == 1` returns `affine(from:pivot:)` bit for bit, so no existing caller changes by
    /// going through here.
    ///
    /// **This is the only affine in the lasso move that is not a similarity**, and every consumer of
    /// it has to know: `mapping(_:throughSimilarity:)` asserts against exactly that shape, and the
    /// stretched arm is `mapping(_:throughStretch:)`.
    ///
    /// **`stretchAxis` is the axis the stretch was made about** — LASSO_MOVE.md §5.20, Move stage 3b
    /// phase 2 — and it puts a rotation on the **other** side of the scale: `R(ρ+φ)·S·R(−φ)`. That is
    /// the singular value decomposition of a general 2×2, so with the position this expression is
    /// exactly a general affine and has nothing left to be extended by.
    ///
    /// **Two poses reduce to the shorter expression, and both reductions are written out rather than
    /// computed.** `φ == 0` is the pose of every document nobody has stretched off-axis; `aspect == 1`
    /// is every pose that has not been stretched at all, where `S` is a scalar and commutes with the
    /// rotation, so `R(ρ+φ)·s·R(−φ)` *is* `s·R(ρ)`. Computing either would round-trip two more
    /// `sin`/`cos` pairs and leave a similarity that is only nearly one — and "nearly" is not good
    /// enough twice over: `CanvasManager.applyToVectorFloat` dispatches on `aspect != 1` **exactly**,
    /// and `mapping(_:throughSimilarity:)` asserts the shape it is handed. So the branch is
    /// correctness, not speed.
    static func affine(from t: LayerTransform, aspect: CGFloat, stretchAxis: CGFloat,
                       pivot: CGPoint) -> CGAffineTransform {
        let s = ObjectTransformFrame.axisScales(scale: t.scale, aspect: aspect)
        let placed = CGAffineTransform.identity
            .translatedBy(x: t.position.x, y: t.position.y)
        let linear: CGAffineTransform
        if stretchAxis == 0 || aspect == 1 {
            linear = placed.rotated(by: t.rotation).scaledBy(x: s.x, y: s.y)
        } else {
            linear = placed.rotated(by: t.rotation + stretchAxis)
                .scaledBy(x: s.x, y: s.y)
                .rotated(by: -stretchAxis)
        }
        return linear.translatedBy(x: -pivot.x, y: -pivot.y)
    }

    // MARK: - Erasing
    //
    // The adapter between a canonical gesture and `VectorEraser`'s pure geometry: ask the spatial
    // index which strokes are candidates, delegate the "which spans
    // go away" decision to `VectorEraser`/`StrokeGeometry`, splice survivors back at their z-position.

    /// Removes stroke geometry along an eraser gesture, according to `mode`. Returns true if anything
    /// changed.
    ///
    /// Surviving pieces are spliced back in place, keeping their parent's z-position. A piece mints a
    /// fresh id, inherits its parent's `seed` and replays its parent's walk (`DabLattice`), so its
    /// dabs are the parent's dabs — BRUSH.md §4 and TODO (85).
    ///
    /// `.erase` strokes are skipped: cutting a span out of one would *restore* the ink beneath it.
    /// Mode1's retained punch keeps the pen-down `seed`; the geometry-only modes do not read it.
    @discardableResult
    func erase(alongPath samples: StrokeSamples, brush: Brush, size: CGFloat,
               opacity: Double = 1, mode: VectorEraserMode, seed: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !samples.isEmpty else { return false }
        // Mode 1 can leave a punch over a fill or placed image, so unlike Modes 2/3 it has work to
        // do on a layer with no strokes at all.
        guard mode == .erase || _elements.contains(where: { $0.stroke != nil }) else { return false }

        guard let sweep = VectorEraser.Sweep(samples: samples, brush: brush,
                                             size: size) else { return false }

        let changed: Bool
        // `.everything` unless Mode 1 says otherwise: Modes 2 and 3 both *replace* strokes with the
        // pieces they cut them into, which is a middle-of-list edit wherever the artist swept.
        var damage: Damage = .everything
        switch mode {
        case .erase:
            (changed, damage) = eraseHybrid(sweep: sweep, samples: samples, brush: brush,
                                            size: size, opacity: opacity, seed: seed)
        case .cutPoints:
            (changed, damage) = cutAlongFootprint(sweep: sweep)
        case .cutToIntersection:
            // Whole-gesture form, resolved once against the first sample, against the gesture's whole
            // swept footprint. It is not what ships: `StrokeCanvasView.endVectorStroke` skips Mode 3
            // here because the live gesture driver has already committed per sample through
            // `cutToIntersection(atCanvasPoint:…)`, since Mode 3 cuts on touch-down and re-resolves
            // per crossing. Kept — and routed through the *same* private resolve as the live path, so
            // it cannot drift into a second, differently-behaving Mode 3.
            let resolved = cutToIntersection(sweep: sweep, near: samples[0].point,
                                             suppressing: [])
            changed = resolved.outcome == .cut
            damage = resolved.damage
        case .wholeStroke:
            (changed, damage) = removeTouchedStrokes(sweep: sweep)
        }
        if changed { invalidate(damage) }
        return changed
    }

    /// Mode 3 resolved against a **single** eraser position: the driver calls this once per touch
    /// sample, so a drag across three lines cuts three spans.
    ///
    /// `suppressing` is the driver's per-stroke latch: after a cut the eraser is still sitting on the
    /// pieces it just made, so cutting again on the next sample would walk down the line deleting span
    /// after span from one stationary finger. `VectorEraser.IntersectionDriver` holds the ids and this
    /// returns the set now under the tip — the cut's own fresh pieces included — for it to hold next.
    /// Passing every id on the layer therefore runs the same search as a pure, non-mutating query.
    ///
    /// Only this layer knows the ids, which is why the driver takes them back as a value rather than
    /// asking a question it cannot phrase.
    ///
    /// **Takes no pressure, deliberately.** Modes 1 and 2 lay down a hole and that hole *is* ink, so
    /// it should breathe with the pencil like any other stroke. Mode 3's footprint is not ink — it is
    /// a *selection*, and the owner asked for it in so many words: *"the eraser brush size should be
    /// the radius around which everything is erased"* (2026-08-18). A radius that shrank with a light
    /// touch would erase a different amount each pass with nothing on screen to explain why, and would
    /// make `StrokeCanvasView.updateEraserFootprint(at:)`'s ring — drawn at full size — a promise the
    /// cut does not keep. `StrokeInput` reports pressure 1 for a finger but `force /
    /// maximumPossibleForce` for a pencil (StrokeInput.swift:36), so this was invisible in the
    /// simulator and would have shown up only on the owner's own iPad. Pinning at 1 also matches the
    /// `forPressure: 1` the width-aware tolerances below already use.
    @discardableResult
    func cutToIntersection(atCanvasPoint canvasPoint: CGPoint, brush: Brush,
                           size: CGFloat, suppressing: Set<UUID> = [])
        -> (outcome: VectorEraser.CutOutcome, underTip: Set<UUID>) {
        lock.lock()
        defer { lock.unlock() }
        guard _elements.contains(where: { $0.stroke != nil }) else { return (.missed, []) }

        let localSamples = StrokeSamples(points: [canvasPoint])
        // A one-sample sweep is the single dab stamped so far: `capsuleChain` yields one zero-length
        // capsule for it, so the footprint test below is the nib itself.
        guard let sweep = VectorEraser.Sweep(samples: localSamples, brush: brush,
                                             size: size) else { return (.missed, []) }

        let resolved = cutToIntersection(sweep: sweep, near: localSamples[0].point, suppressing: suppressing)
        // A cut splices pieces in at the parent's z-position, which is a middle-of-list edit — and
        // since TODO (41) that is a *rectangle*, which matters here more than anywhere else in the
        // app: this method runs once per touch sample, so the drag pays whatever a cut costs forty
        // times over (PERFORMANCE.md §11.10).
        if resolved.outcome == .cut { invalidate(resolved.damage) }
        return (resolved.outcome, resolved.underTip)
    }

    // MARK: - Mode 1 — the hybrid
    //
    // Rules documented on `VectorEraser`'s Mode 1 section; this is the adapter onto the display list.
    // Three steps, in order: (1) delete every stroke the eraser covers end to end; (2) split every
    // stroke it covers full-width over a stretch, inset by the stroke's own half-width, into pieces
    // that keep rendering on the parent's dab lattice; (3) punch, always, matching raster-layer erasing
    // exactly (soft edge, partial-width shave, opacity below 1 — none of which geometry alone can do).
    // Steps 1–2 only remove ink step 3 would remove anyway, so they're pixel-invisible; they exist to
    // keep the list from growing forever.

    /// Caller must hold `lock`.
    ///
    /// **Returns the damage as well as whether anything changed, because this method does two very
    /// different things and only one of them is an append.** Steps 1 and 2 delete and split strokes
    /// in the middle of the list; step 3 appends one `.erase` element to the end. A gesture that
    /// only punches is therefore exactly as incremental as a paint stroke — which is the common
    /// eraser gesture, since steps 1 and 2 only fire for a hard brush at full opacity and pressure.
    private func eraseHybrid(sweep: VectorEraser.Sweep, samples localSamples: StrokeSamples,
                             brush: Brush, size: CGFloat,
                             opacity: Double, seed: UInt64) -> (changed: Bool, damage: Damage) {
        var changed = false
        var damage: Damage = .appended(count: 0)

        // The lightest dab in the gesture: pressure interpolates linearly between samples, so the
        // minimum over samples is the minimum over every dab stamped.
        let minPressure = localSamples.map(\.pressure).min() ?? 1
        if VectorEraser.supportsCleanCut(brush: brush, opacity: opacity, minPressure: minPressure) {
            let erasers = VectorEraser.cleanCutCapsules(sweep.capsules, brush: brush, size: size)
            if !erasers.isEmpty {
                if removeFullyErasedStrokes(sweep: sweep, erasers: erasers) {
                    changed = true
                    damage = .everything
                    // Bumps `version` so downstream rebuilds its index against the *survivors* —
                    // otherwise the split and residue query below address stale element indices.
                    invalidate(.everything)
                }
                if splitCleanlyErasedStrokes(sweep: sweep, erasers: erasers) {
                    changed = true
                    damage = .everything
                    invalidate(.everything)
                }
            }
        }

        // TODO (81): a gesture whose footprint touches no ink of anything beneath it is not kept —
        // nothing lands and, since `changed` stays false, no undo step is recorded. Asked *after*
        // the two passes above, of what they left: the stroke they deleted is not beneath the punch
        // any more.
        if inkTouched(by: sweep) {
            // The eraser *is* a stroke, composited `.destinationOut` at render. Appended last, so it
            // punches everything already in the list and nothing drawn after it. Colour is arbitrary —
            // `.destinationOut` reads only the stamp's alpha coverage.
            let punch = VectorStroke(brush: brush,
                                     color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                     size: size, opacity: opacity, samples: localSamples,
                                     composite: .erase, seed: seed)
            _elements.append(.stroke(punch))
            changed = true
            if case .appended(let count) = damage { damage = .appended(count: count + 1) }
        }

        // Collecting a punch that no longer covers anything removes an element from wherever it sat.
        if collectResidueGarbage() {
            changed = true
            damage = .everything
        }
        return (changed, damage)
    }

    /// Drops every candidate paint stroke the eraser covers **completely**. Caller must hold `lock`.
    /// Whole strokes only, load-bearing: deleting a fully-covered stroke is pixel-neutral, but cutting
    /// a *piece* out of one re-stamps the remainder and re-anchors its dab lattice and pressure ramp at
    /// the cut.
    private func removeFullyErasedStrokes(sweep: VectorEraser.Sweep,
                                          erasers: [StrokeGeometry.Capsule]) -> Bool {
        // The index holds centrelines, so a stroke whose centreline sits outside the sweep's box can
        // still have ink inside it. Grow the query by the widest half-width on the layer.
        let reach = maxPaintReach()
        let candidates = strokeCandidates(near: sweep.bounds.insetBy(dx: -reach, dy: -reach))
        guard !candidates.isEmpty else { return false }

        var changed = false
        var result: [VectorElement] = []
        result.reserveCapacity(_elements.count)
        for (index, element) in _elements.enumerated() {
            guard candidates.contains(index), let stroke = element.stroke,
                  stroke.composite == .paint,
                  // A scattering stroke throws dabs off its centreline, so the capsule chain the
                  // coverage test uses does not bound its ink.
                  VectorEraser.supportsSplitting(strokeBrush: stroke.brush),
                  VectorEraser.isEntirelyCovered(stroke.samples, brush: stroke.brush, size: stroke.size,
                                                 by: erasers, sweep: sweep) else {
                result.append(element)
                continue
            }
            changed = true
        }
        if changed { _elements = result }
        return changed
    }

    /// Cuts every candidate paint stroke at the spans the eraser covers **full width at full alpha**,
    /// inset by the stroke's own half-width. Caller must hold `lock`.
    ///
    /// Exactness (zero tolerance in the parity tests) needs both: `splitPreservingLattice` renders
    /// pieces on the parent's dab lattice so a cut doesn't re-anchor/re-scatter the remaining ink, and
    /// `VectorEraser.conservativeCuts` insets the cut so the round-cap ink it loses stays a subset of
    /// the covered span. A span too short to survive its own two insets disappears — the punch handles
    /// it alone.
    private func splitCleanlyErasedStrokes(sweep: VectorEraser.Sweep,
                                           erasers: [StrokeGeometry.Capsule]) -> Bool {
        // Same widened query as the deletion pass: the index holds centrelines, and the coverage
        // test asks about a stroke's whole width.
        let reach = maxPaintReach()
        let candidates = strokeCandidates(near: sweep.bounds.insetBy(dx: -reach, dy: -reach))
        guard !candidates.isEmpty else { return false }

        var changed = false
        var result: [VectorElement] = []
        result.reserveCapacity(_elements.count)
        for (index, element) in _elements.enumerated() {
            guard candidates.contains(index), let stroke = element.stroke,
                  stroke.composite == .paint,
                  // A lone dab has no length to cut; `isEntirelyCovered` in the deletion pass above
                  // is the only way a single-sample stroke goes.
                  stroke.samples.count > 1,
                  // As in the deletion pass: a scattering stroke's ink isn't bounded by the capsule
                  // chain the coverage test measures.
                  VectorEraser.supportsSplitting(strokeBrush: stroke.brush) else {
                result.append(element)
                continue
            }
            let clean = VectorEraser.cleanCutRanges(in: stroke.samples, brush: stroke.brush,
                                                    size: stroke.size, by: erasers, sweep: sweep)
            let inset = VectorEraser.conservativeCuts(clean, in: stroke.samples, brush: stroke.brush,
                                                      size: stroke.size, by: erasers)
            let cuts = Self.effectiveCuts(inset, in: stroke.samples)
            guard !cuts.isEmpty else {
                result.append(element)
                continue
            }
            changed = true
            for piece in Self.splitPreservingLattice(stroke, removing: cuts) {
                result.append(.stroke(piece))
            }
        }
        if changed { _elements = result }
        return changed
    }

    /// `stroke` cut into pieces that keep rendering on the same dab lattice the original did. Static,
    /// so it cannot re-enter `lock`.
    ///
    /// A piece's `samples` are its own geometry (interpolated at the cut); its `lattice` says where in
    /// the parent's walk those samples came from. Cutting a piece again composes: the new run's
    /// parameters are mapped back through the piece's own lattice, so the grandchild points at the
    /// original ancestor's samples directly.
    private static func splitPreservingLattice(_ stroke: VectorStroke,
                                               removing cuts: [ClosedRange<CGFloat>]) -> [VectorStroke] {
        StrokeGeometry.splitStrokeRuns(stroke.samples, removing: cuts)
            .map { piece(of: stroke, samples: $0.samples, parameters: $0.parameters) }
    }

    /// The canonical Mode 2 splice: the exact lattice-preserving pieces the commit and live display
    /// both use, with every piece wholly touched by the sweep removed by the same stub rule.
    private static func cutPieces(of stroke: VectorStroke, cuts: [ClosedRange<CGFloat>],
                                  touched: [ClosedRange<CGFloat>]) -> [VectorStroke] {
        StrokeGeometry.splitStrokeRuns(stroke.samples, removing: cuts)
            .filter { !VectorEraser.isTouchedThroughout($0.parameters, touched: touched) }
            .map { piece(of: stroke, samples: $0.samples, parameters: $0.parameters) }
    }

    private static func canvasDamage(of elements: [VectorElement],
                                     size: CGSize) -> CGRect {
        let local = paintedBounds(of: elements)
        guard !local.isNull, !local.isEmpty else { return .null }
        return local.integral
            .intersection(CGRect(origin: .zero, size: size))
    }

    /// One piece of a split stroke: its own geometry, rendering on its parent's dab lattice.
    ///
    /// Shared by every cutter — the eraser's cutting modes and the lasso move — so a piece cut one
    /// way is bit-identical to a piece cut the other way from the same run, and so the two cannot
    /// come to disagree about what a child inherits. Static, so it cannot re-enter `lock`.
    ///
    /// **The eraser's Modes 2 and 3 used to make a piece that left the lattice** — it walked its own
    /// samples from its first sample, with the field shifted by how far along the parent it began —
    /// and that is TODO (85): the walk re-anchored at the cut, so every dab past it landed somewhere
    /// new and, at a wavelength of zero, drew a fresh value there. Half the stroke's ink changed on a
    /// cut. There is no walk of a sub-run that reproduces the parent's dabs — the curve through the
    /// piece's own knots is not the parent's curve near the cut — so a piece replays the parent's
    /// walk whole and draws only its own range, whichever cutter made it.
    ///
    /// `parameters` are positions in **this stroke's** domain; they are mapped back through the
    /// stroke's own lattice, so a grandchild points at the original ancestor's samples directly
    /// rather than at a chain.
    private static func piece(of stroke: VectorStroke, samples: [VectorSample],
                              parameters: [CGFloat]) -> VectorStroke {
        var piece = stroke
        // Fresh id: two pieces cannot share one. Nothing about the ink hangs off the id any more —
        // BRUSH.md §4 — so `seed` travels by being copied above.
        piece.id = UUID()
        // `replacingSamples` keeps the parent's channel set: a cut run comes back as `VectorSample`s,
        // which carry every channel, and the *set* is the parent's. Assigning a bare array here is
        // what would silently demote a tilted stroke to a pressure-only one.
        piece.samples = stroke.samples.replacingSamples(samples)
        let mapped = stroke.lattice.map { parameters.map($0.parentParameter(of:)) } ?? parameters
        piece.lattice = DabLattice(samples: stroke.lattice?.samples ?? stroke.samples,
                                   parameters: mapped, precise: stroke.lattice?.precise ?? stroke.precise)
        if var placement = stroke.placement {
            placement.source = placement.source.remapped(onto: parameters)
            piece.placement = placement
        }
        piece.sampleVisibilityThresholds = remapped(stroke.sampleVisibilityThresholds, onto: parameters)
        return piece
    }

    /// `sampleVisibilityThresholds` — an `[Int: CGFloat]` keyed by index into the *parent's* samples —
    /// re-keyed onto a piece's own indices.
    ///
    /// A cut renumbers samples, so carrying the dictionary across unchanged points every threshold at
    /// a different sample than the one it was recorded for. Latent rather than live today (nothing in
    /// the app populates it; the interpolation tests do), which is exactly why it is worth one
    /// function here instead of a corrupted in-between later. A boundary sample sits at a fractional
    /// parameter and so inherits nothing — it is a new sample, not one of the parent's.
    static func remapped(_ thresholds: [Int: CGFloat]?, onto parameters: [CGFloat]) -> [Int: CGFloat]? {
        guard let thresholds, !thresholds.isEmpty else { return thresholds }
        var result: [Int: CGFloat] = [:]
        for (index, parameter) in parameters.enumerated() {
            let rounded = Int(parameter.rounded())
            guard abs(parameter - CGFloat(rounded)) < 1e-9, let value = thresholds[rounded] else { continue }
            result[index] = value
        }
        return result.isEmpty ? nil : result
    }

    /// **Whether an eraser gesture's footprint touches the ink of anything in this cel** — TODO
    /// (81)'s predicate, the one place "the eraser erased nothing" is decided. Mode 1 asks it before
    /// retaining a punch, and the universal eraser (TODO (82)) asks each layer's `erase` — whose
    /// answer for Mode 1 is this — before counting that layer as one the gesture landed on.
    ///
    /// Read-only: no element changes and `version` does not move. Canvas-space input, exactly as
    /// `erase(alongPath:)` takes it.
    func eraserTouchesInk(alongPath samples: StrokeSamples, brush: Brush, size: CGFloat) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let sweep = VectorEraser.Sweep(samples: samples, brush: brush, size: size) else { return false }
        return inkTouched(by: sweep)
    }

    /// `eraserTouchesInk` in local space, against the display list as it stands. Caller must hold
    /// `lock`.
    ///
    /// Every content kind is tested against the ink it actually draws, not a bounding box: a stroke
    /// by its capsule chain at its own pressures (`VectorEraser.touchesInk`), a fill by the region
    /// its path encloses under its own fill rule, a placed image, video or stream by the quad its
    /// placement maps its rectangle to, and a text object by its ink bounds — the one box left, and
    /// it is the glyph outlines' rather than the frame's. A punch grazing the empty corner of a
    /// diagonal fill's box used to be retained on the strength of that box. `.erase` elements are
    /// not content: a punch is not a backdrop for another.
    private func inkTouched(by sweep: VectorEraser.Sweep) -> Bool {
        for element in _elements {
            switch element {
            case .stroke:
                continue
            case .fill(let fill):
                if let path = fill.cgPath, sweep.touches(region: path, evenOdd: fill.evenOddFill) { return true }
            case .image(let image):
                if sweep.touches(region: Self.quad(of: image)) { return true }
            case .video(let video):
                if sweep.touches(region: Self.quad(of: video)) { return true }
            case .stream(let stream):
                if sweep.touches(region: Self.quad(of: stream)) { return true }
            case .text(let text):
                if let ink = TextMeasure.inkBounds(of: text), sweep.touches(region: CGPath(rect: ink, transform: nil)) {
                    return true
                }
            }
        }
        return !touchedStrokeIndices(by: sweep).isEmpty
    }

    /// The display-list indices, ascending, of the paint strokes whose ink `sweep` touches —
    /// `VectorEraser.touchesInk` over the index's candidates. Caller must hold `lock`.
    ///
    /// The index holds centrelines, so the query is grown by the widest half-width on the layer —
    /// a stroke whose centreline sits outside the sweep's box can still have ink inside it.
    private func touchedStrokeIndices(by sweep: VectorEraser.Sweep) -> [Int] {
        let reach = maxPaintReach()
        guard reach > 0 else { return [] }
        var touched: [Int] = []
        for i in strokeCandidates(near: sweep.bounds.insetBy(dx: -reach, dy: -reach)) {
            guard let stroke = _elements[i].stroke, stroke.composite == .paint,
                  VectorEraser.touchesInk(of: stroke.samples, brush: stroke.brush, size: stroke.size,
                                          sweep: sweep) else { continue }
            touched.append(i)
        }
        return touched.sorted()
    }

    /// Mode 4: every paint stroke whose ink the footprint touches is deleted whole. Caller must hold
    /// `lock`. **Returns the damage as well** — the union of what the deleted strokes last painted,
    /// which is the whole of where the picture changes, since nothing takes their place.
    private func removeTouchedStrokes(sweep: VectorEraser.Sweep) -> (changed: Bool, damage: Damage) {
        let doomed = touchedStrokeIndices(by: sweep)
        guard !doomed.isEmpty else { return (false, .everything) }
        let removed = doomed.compactMap { _elements[$0].stroke }
        let damage = regionDamage(replacing: removed)
        let gone = Set(doomed)
        _elements = _elements.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        forgetPaintedBounds(removed.map(\.id))
        return (true, damage)
    }

    /// Garbage collection: a retained `.erase` element is dropped once nothing *beneath it* (not
    /// anywhere — elements added after the punch were never affected by it) in the display list still
    /// reaches its bounding box. Caller must hold `lock`. Run on commit rather than per frame, since a
    /// stale punch renders as an invisible hole in nothing in the meantime. Each content box is
    /// derived once; each punch may scan every preceding box, so `p` punches and `n` content boxes
    /// require up to `O(p · n)` box-intersection checks.
    private func collectResidueGarbage() -> Bool {
        guard _elements.contains(where: { $0.stroke?.composite == .erase }) else { return false }
        let reach = maxPaintReach()
        var kept: [VectorElement] = []
        kept.reserveCapacity(_elements.count)
        // Boxes of content already passed over, i.e. everything *beneath* the punch under
        // consideration. `.erase` elements contribute nothing — a punch is not content for another.
        var boxesBeneath: [CGRect] = []
        boxesBeneath.reserveCapacity(_elements.count)
        var dropped = false
        for element in _elements {
            guard let stroke = element.stroke, stroke.composite == .erase else {
                kept.append(element)
                if let box = Self.contentBounds(of: element) { boxesBeneath.append(box) }
                continue
            }
            let punchReach = StrokeGeometry.stampRadius(forPressure: 1, brush: stroke.brush, size: stroke.size)
            guard let box = StrokeGeometry.bounds(of: stroke.samples, padding: punchReach + reach) else {
                dropped = true
                continue
            }
            if boxesBeneath.contains(where: { $0.intersects(box) }) {
                kept.append(element)
            } else {
                dropped = true
            }
        }
        if dropped { _elements = kept }
        return dropped
    }

    /// An element's local-space bounding box as a *backdrop* — what a punch above it can be keeping
    /// alive. Nil for anything that is not content (an `.erase` element punches ink, it never is any).
    private static func contentBounds(of element: VectorElement) -> CGRect? {
        switch element {
        case .stroke(let stroke):
            guard stroke.composite == .paint else { return nil }
            return StrokeGeometry.bounds(of: stroke.samples)
        case .fill(let fill):
            return fill.cgPath?.boundingBoxOfPath
        case .image(let image):
            return bounds(of: image)
        case .video(let video):
            // Its whole rectangle, always. A video has no analogue of the text arm's "ink, not the
            // box" — every pixel of the frame is content, including the black ones.
            return bounds(of: video)
        case .stream(let stream):
            return bounds(of: stream)
        case .text(let text):
            // Ink, not the box: an empty or whitespace-only object is not a backdrop, and a punch
            // kept alive by a box with nothing in it is a hole in nothing that never gets collected.
            return TextMeasure.inkBounds(of: text)
        }
    }

    /// A placed rectangle's local-space bounding box, taken as the circumscribing circle of its
    /// scaled size so the answer is rotation-independent — conservative, and rotation is stored as a
    /// free angle rather than a quadrant.
    ///
    /// **The radius takes the larger of the two axis scales**, which keeps it independent of
    /// `stretchAxis` as well: the operator norm of `R·S·R` is `max(sx, sy)`, so no corner of the
    /// stretched rectangle can reach further than this whatever axis the stretch was made about. At
    /// `aspect == 1` the two scales are one number and this is the expression it was before stage 3c.
    private static func bounds(of element: some PlacedRectangle) -> CGRect {
        let size = element.naturalSize
        let axes = ObjectTransformFrame.axisScales(scale: element.transform.scale,
                                                   aspect: element.aspect)
        let radius = hypot(size.width, size.height) / 2 * max(abs(axes.x), abs(axes.y))
        return CGRect(x: element.transform.position.x - radius, y: element.transform.position.y - radius,
                      width: radius * 2, height: radius * 2)
    }

    /// The widest half-width any paint stroke on the layer renders at, i.e. how far ink can extend
    /// beyond a centreline the spatial index stores. Caller must hold `lock`.
    private func maxPaintReach() -> CGFloat {
        var reach: CGFloat = 0
        for element in _elements {
            guard let stroke = element.stroke, stroke.composite == .paint else { continue }
            reach = max(reach, StrokeGeometry.stampRadius(forPressure: 1, brush: stroke.brush,
                                                          size: stroke.size))
        }
        return reach
    }

    /// Mode 2: every paint stroke loses the spans its geometry shares with the eraser's footprint.
    /// Caller must hold `lock`.
    /// **Returns the damage as well as whether anything changed** — TODO (41), and Mode 3's
    /// arrangement for Mode 3's reason: the union of what the strokes it replaced last painted is
    /// the region where the two pictures can differ, and it is measured rather than derived.
    private func cutAlongFootprint(sweep: VectorEraser.Sweep) -> (changed: Bool, damage: Damage) {
        let candidates = strokeCandidates(near: sweep.bounds)
        guard !candidates.isEmpty else { return (false, .everything) }

        var changed = false
        var replaced: [VectorStroke] = []
        var result: [VectorElement] = []
        result.reserveCapacity(_elements.count)
        for (index, element) in _elements.enumerated() {
            guard candidates.contains(index), let stroke = element.stroke,
                  stroke.composite == .paint else {
                // Fills and images are untouched by a geometric eraser.
                result.append(element)
                continue
            }
            let cuts = Self.effectiveCuts(VectorEraser.cutRanges(in: stroke.samples, sweep: sweep),
                                          in: stroke.samples)
            guard !cuts.isEmpty else { result.append(element); continue }
            changed = true
            replaced.append(stroke)
            let touched = VectorEraser.touchedSpans(in: stroke.samples, brush: stroke.brush,
                                                    size: stroke.size, sweep: sweep)
            result.append(contentsOf: Self.cutPieces(of: stroke, cuts: cuts, touched: touched)
                .map(VectorElement.stroke))
        }
        guard changed else { return (false, .everything) }
        let damage = regionDamage(replacing: replaced)
        _elements = result
        forgetPaintedBounds(replaced.map(\.id))
        return (true, damage)
    }

    // MARK: - Lasso move
    //
    // LASSO_MOVE.md. A lasso move splits the display list **once**, at lift, and from that moment the
    // piece that travels is real geometry rather than a preview: every later nudge maps it and lands
    // as one undo step. What the artist drags is a Core Animation transform on a latched bitmap, so
    // the whole move costs three canvas renders — the hole, the float, and the bake — however many
    // times they nudge it.

    /// Which side of the loop a point is on. **Winding, matching `PixelOps.maskedPiece`'s `clip()`**,
    /// so a lasso means the same region on a vector layer as it does on a raster one. The loop is
    /// normalized before it gets here (`CanvasManager.beginVectorLassoMove`), which makes the two
    /// rules agree on it anyway; this is the rule the *fills* are also cut with when a fill does not
    /// carry `evenOddFill`.
    static let lassoFillRule: CGPathFillRule = .winding

    /// **A placed image's four corners as a closed path, in local space** — mapped exactly the way
    /// `draw(image:into:)` maps them, so the quad this returns is the rectangle the artist can see.
    ///
    /// Not `bounds(of:)`, which is the *circumscribing disc* of the scaled size: that is deliberately
    /// rotation-independent and therefore loose, which is right for a punch-overlap test and wrong
    /// for a membership rule the artist is going to check against the picture. And **not the four
    /// corners tested one at a time** — four corners inside a crescent-shaped loop does not mean the
    /// rectangle is inside it.
    /// **A mirrored placement reverses this rectangle's winding, and that changes no answer.** The two
    /// `CGPath` booleans the membership rules run it through normalise the fill rule (LASSO_MOVE.md
    /// §1's measured table), and under `.winding` a rectangle traversed either way has a winding
    /// number of ±1 and is filled.
    static func quad(of element: some PlacedRectangle) -> CGPath {
        closedPath(through: element.corners)
    }

    /// **A text box's four corners as a closed path.** `TextFrame.corners` *is* the frame — already
    /// turned, stretched or mirrored by whatever has been done to it — so this is exact for every
    /// pose a box can reach, where `boundingBox` is its axis-aligned hull and therefore loose the
    /// moment the box is not upright.
    static func quad(of frame: TextFrame) -> CGPath {
        closedPath(through: frame.corners)
    }

    private static func closedPath(through corners: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: corners)
        path.closeSubpath()
        return path
    }

    /// **Does `loop` catch `element` under `membership`?** The one place the per-kind membership rule
    /// is decided, for all three modes and all four kinds — so `splitForLassoMove`,
    /// `elementIDs(insideLocalPath:membership:)` and every mode of the Move picker cannot come to
    /// disagree about what "inside" means.
    ///
    /// `loopBounds` is `loop.boundingBoxOfPath` hoisted out by the caller: it is an `O(n)` walk of a
    /// path that can carry 1,500 points, and asking for it per element would put that walk inside the
    /// display-list loop.
    ///
    /// **Strokes are answered by the centre line in all three modes** (LASSO_MOVE.md §5.4), and the
    /// consequence under `.enclosed` is visible and benign: a thick stroke whose spine is enclosed
    /// travels whole even where its ink pokes out. The alternative — an outline-based Enclosed —
    /// fails the other way, leaving such a stroke behind *silently*, and ink membership has no
    /// primitive in this codebase anyway (§1, and §3 stage 4 keeps it on the board as a named
    /// deferred option).
    ///
    /// **`samples.contains` / `samples.allSatisfy`, not `membershipRuns`, and that is exact rather
    /// than an approximation.** `StrokeGeometry.membershipRuns` decides membership by
    /// `inside(sample.point)` alone and bisects only where two consecutive samples disagree, so a run
    /// marked inside exists exactly when some stored sample is inside, and every sample is inside
    /// exactly when no run is marked outside. Skipping it skips ~40 bisections per crossing for an
    /// answer that is the same bit.
    ///
    /// **Text and a placed image follow the mode in Touching and Enclosed and keep the centre in
    /// Cut** (owner, 2026-08-28), so each of the two new modes has one sentence true of every kind
    /// while Cut keeps what it has always been: the cut rule rounded for kinds that cannot be cut.
    /// Both are asked with the *same two `CGPath` booleans the fill arm uses*, on the element's own
    /// quad.
    ///
    /// **An area rule catches nothing with no area, and that is right rather than an edge case.**
    /// `.enclosed` asks for an intersection as well as an empty remainder, because a degenerate quad
    /// — an empty text box, a zero-size image — subtracts to nothing wherever it sits, and would
    /// otherwise report itself enclosed by a loop on the other side of the canvas. It draws nothing,
    /// so neither area mode carries it; `.cutting` still answers it by its centre.
    static func caught(_ element: VectorElement, by loop: CGPath, bounds loopBounds: CGRect,
                       using rule: CGPathFillRule, membership: LassoMembership) -> Bool {
        /// Both area rules, on one closed path: "the loop reaches it" and "the loop covers all of
        /// it". The `subtracting` runs first under `.enclosed` because it is the cheap reject.
        func area(_ path: CGPath, using pathRule: CGPathFillRule) -> Bool {
            switch membership {
            case .enclosed:
                guard path.subtracting(loop, using: pathRule).isEmpty else { return false }
                return !path.intersection(loop, using: pathRule).isEmpty
            case .cutting, .touching:
                return !path.intersection(loop, using: pathRule).isEmpty
            }
        }

        switch element {
        case .stroke(let stroke):
            guard !stroke.samples.isEmpty else { return false }
            switch membership {
            case .enclosed:
                return stroke.samples.allSatisfy { loop.contains($0.point, using: rule) }
            case .cutting, .touching:
                return stroke.samples.contains { loop.contains($0.point, using: rule) }
            }

        case .fill(let fill):
            // Each fill asked with **its own** rule, as the split cuts it: a clear-selection hole is
            // stored `evenOddFill`, and testing it as a winding path would report the very hole it
            // exists to make as solid ink the loop had caught.
            guard let path = fill.cgPath, path.boundingBoxOfPath.intersects(loopBounds) else {
                return false
            }
            return area(path, using: fill.evenOddFill ? .evenOdd : .winding)

        case .image(let image):
            guard membership != .cutting else {
                return loop.contains(image.transform.position, using: rule)
            }
            let quad = Self.quad(of: image)
            guard quad.boundingBoxOfPath.intersects(loopBounds) else { return false }
            return area(quad, using: .winding)

        case .video(let video):
            // **The placed-image rule verbatim, and that is a decision rather than a copy.**
            // VIDEO.md §4.2 warns that several arms are refusals and §9 leaves this one open; the
            // reason it is not a refusal is that a lasso never *cuts* a placed rectangle in any mode
            // — LASSO_MOVE.md §5.23-24 already settled that a photo travels whole, by its centre
            // under Cut and by its own quad under Touching and Enclosed. Answering "not caught" here
            // would instead make a Move that lassoes the whole canvas silently leave the video
            // behind, which is the one outcome the artist cannot see the reason for.
            guard membership != .cutting else {
                return loop.contains(video.transform.position, using: rule)
            }
            let quad = Self.quad(of: video)
            guard quad.boundingBoxOfPath.intersects(loopBounds) else { return false }
            return area(quad, using: .winding)

        case .stream(let stream):
            // The placed-rectangle rule again — by its centre under Cut, by its own quad under
            // Touching and Enclosed — for the video arm's reason above.
            guard membership != .cutting else {
                return loop.contains(stream.transform.position, using: rule)
            }
            let quad = Self.quad(of: stream)
            guard quad.boundingBoxOfPath.intersects(loopBounds) else { return false }
            return area(quad, using: .winding)

        case .text(let text):
            guard membership != .cutting else {
                let box = text.frame.boundingBox
                return loop.contains(CGPoint(x: box.midX, y: box.midY), using: rule)
            }
            let quad = Self.quad(of: text.frame)
            guard quad.boundingBoxOfPath.intersects(loopBounds) else { return false }
            return area(quad, using: .winding)
        }
    }

    /// Every element `loops` catches under `membership`, **cutting nothing**. Caller must hold `lock`.
    ///
    /// The shared body of `elementIDs(insideLocalPath:membership:)` and of `splitForLassoMove`'s two
    /// non-cutting arms, so the picker's Touching cannot drift from the recolour's answer for the
    /// kinds where the two agree.
    private func caughtIDs(insideLoops loops: LassoLoops,
                           strokeCandidates: Set<Int>, membership: LassoMembership) -> Set<UUID> {
        let rule = Self.lassoFillRule
        var insideIDs: Set<UUID> = []
        for (index, element) in _elements.enumerated() {
            // `strokeCandidates(near:)` covers centrelines only, so fills, images and text take a linear scan
            // against their own bounds inside `caught` — the same limitation, and the same shape, as
            // `splitForLassoMove`'s cutting arm.
            if element.stroke != nil, !strokeCandidates.contains(index) { continue }
            let loop = loops.path(for: element.id)
            if Self.caught(element, by: loop, bounds: loops.bounds(for: element.id),
                           using: rule, membership: membership) {
                insideIDs.insert(element.id)
            }
        }
        return insideIDs
    }

    /// The display list split along `loop`, so that everything inside it can move on its own.
    ///
    /// Returns the new list, the ids of the elements that are inside — the ones a float carries — and
    /// whether an isolated render of those ids composited over the rest can differ from a render of
    /// the whole list (see `mayDiverge` below). **Nil when the loop catches nothing**, which is
    /// LASSO_MOVE.md §5's ruling that an empty lasso plus Move does nothing; answering it here rather
    /// than at the call site is what stops a caller inventing a fallback to moving the whole cel.
    ///
    /// `loop` is in this canvas's **local** space, and must already be normalized — see
    /// the input pose pull-back for the first and `CGPath.normalized(using:)` for the second. Neither
    /// is optional: a shown loop must be pulled back through the element's active pose; and Core
    /// Graphics leaves `intersection`/`subtracting` **undefined** for a non-simple path, which a raw
    /// lasso becomes the moment the artist loops back over their own line.
    ///
    /// **Membership is by the centre line, and that is not something this function does — it is what
    /// `StrokeGeometry.membershipRuns` already does.** The walk tests stored sample positions, which
    /// are the spine, and lands each crossing on the segment between two of them; nothing in it
    /// consults `size` or `pressure`. So applying LASSO_MOVE.md §5.4 means *not* adding a width term,
    /// and its consequence — a 40 pt stroke whose spine lies outside the loop does not move, even
    /// though its ink is inside — is the owner's ruling of 2026-08-21 rather than a defect.
    ///
    /// **An eraser mark is an ordinary element here** (owner, 2026-08-22): it takes the same
    /// containment test and the same split as a paint stroke, so a hole wholly inside the loop travels
    /// with the ink and a hole outside it stays. That is simpler than a special case and it is this
    /// app's own "the eraser is a stroke" decision applied once more. Its consequence is that a float
    /// made only of punches renders blank while it is dragged and lands when it bakes — see
    /// `renderIsolated(ids:)`.
    ///
    /// **`membership` is a parameter on this function rather than a sibling beside it** (TODO item
    /// (20)). A sibling would duplicate the broad phase, `lassoFillRule`, the linear scan for the
    /// three kinds the index does not hold, the `insideIDs.isEmpty` contract below and the
    /// `mayDiverge` call — five things that have to agree for the three modes to feel like one
    /// feature. It defaults to `.cutting`, so every call site and every test written before the modes
    /// existed compiles and passes untouched, which is the regression proof that Cut is unchanged.
    ///
    /// **The two new modes return `_elements` verbatim and cut nothing.** They are the classifier
    /// above, and the tuple is `liftWholeCel`'s shape: same lift, same nudges, same bake, same
    /// teardown. `mayDiverge` is still asked and is still needed — under `.enclosed` it fires *more*
    /// often rather than less, because fewer moved ids means more unmoved punches sitting above the
    /// lowest moved index.
    /// The same, for a cel whose ink is stored where it is shown — one loop for every element.
    ///
    /// **Kept as the plain spelling rather than folded into the caller**, because it is the honest
    /// signature for every path that is not posed: the fill tool, the recolour, Clear, and every test
    /// written before a cel could show its drawing somewhere other than where it stores it.
    func splitForLassoMove(insideLocalPath loop: CGPath, membership: LassoMembership = .cutting)
        -> (elements: [VectorElement], insideIDs: Set<UUID>, mayDiverge: Bool)? {
        splitForLassoMove(insideLoops: LassoLoops(loop), membership: membership)
    }

    func splitForLassoMove(insideLoops loops: LassoLoops, membership: LassoMembership = .cutting)
        -> (elements: [VectorElement], insideIDs: Set<UUID>, mayDiverge: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        guard !_elements.isEmpty else { return nil }
        let box = loops.searchBounds
        guard !box.isNull, !box.isEmpty else { return nil }
        // The same broad phase `cutAlongFootprint` uses, and with the same limitation: the index holds
        // strokes only, so fills, images and text take a linear scan against their own bounds below.
        // **The union box, not the drawn loop's** — a posed element is tested against its own pulled-back
        // loop, and rejecting it here against a box that loop does not sit in would lose it before it
        // was asked (`LassoLoops`).
        let strokeCandidates = self.strokeCandidates(near: box)
        let rule = Self.lassoFillRule

        guard membership.cutsAtTheBoundary else {
            let insideIDs = caughtIDs(insideLoops: loops,
                                      strokeCandidates: strokeCandidates, membership: membership)
            guard !insideIDs.isEmpty else { return nil }
            return (_elements, insideIDs, Self.mayDiverge(_elements, movedIDs: insideIDs))
        }

        var result: [VectorElement] = []
        result.reserveCapacity(_elements.count + 2)
        var insideIDs: Set<UUID> = []

        for (index, element) in _elements.enumerated() {
            // The loop in *this* element's own stored space — the drawn one for every element of an
            // ordinary cel, and the pulled-back one for ink a pose channel is showing elsewhere.
            let loop = loops.path(for: element.id)
            let box = loops.bounds(for: element.id)
            switch element {
            case .stroke(let stroke):
                guard strokeCandidates.contains(index), !stroke.samples.isEmpty else {
                    result.append(element)
                    continue
                }
                let runs = StrokeGeometry.membershipRuns(stroke.samples) { loop.contains($0, using: rule) }
                // **The fast path, and it is the common case.** One run back means the stroke is
                // wholly in or wholly out, and it travels or stays *untouched* — same id, same
                // lattice, same dab phase. That is what stops a lasso re-rolling a scattering brush's
                // pattern just by picking it up.
                guard runs.count > 1 else {
                    if runs.first?.isInside == true { insideIDs.insert(stroke.id) }
                    result.append(element)
                    continue
                }
                // Both halves replace the parent **at the parent's index**, outside first
                // (LASSO_MOVE.md §5.2): appending instead would hoist a moved half above every
                // `.erase` punch in the list, and a punch masks only what is beneath it.
                for run in runs where !run.isInside {
                    result.append(.stroke(Self.piece(of: stroke, samples: run.samples, parameters: run.parameters)))
                }
                for run in runs where run.isInside {
                    let piece = Self.piece(of: stroke, samples: run.samples, parameters: run.parameters)
                    insideIDs.insert(piece.id)
                    result.append(.stroke(piece))
                }

            case .fill(let fill):
                guard let path = fill.cgPath, path.boundingBoxOfPath.intersects(box) else {
                    result.append(element)
                    continue
                }
                // Each fill is cut with **its own** rule, carried through to both halves — a hole
                // punched by an older build of Clear is stored `evenOddFill` and cutting it as a
                // winding path would fill in the very hole it exists to make. The concatenate-two-
                // paths-and-lean-on-even-odd trick that made those holes is deliberately not used
                // (it was `CanvasManager.clipPath`, deleted 2026-08-28 when Clear moved onto this
                // function): it is not a set operation and cannot answer whether a half is empty.
                let fillRule: CGPathFillRule = fill.evenOddFill ? .evenOdd : .winding
                let insidePart = path.intersection(loop, using: fillRule)
                guard !insidePart.isEmpty else { result.append(element); continue }
                let outsidePart = path.subtracting(loop, using: fillRule)
                guard !outsidePart.isEmpty else {
                    insideIDs.insert(fill.id)
                    result.append(element)
                    continue
                }
                // Both halves mint fresh ids, exactly as a split stroke's do: keeping the parent's on
                // one of them would make "which is the original" a coin flip the first time a lasso
                // cuts one fill into three.
                // `reshaped(to:)` copies the parent whole, so each half keeps its paint — a gradient
                // keeps its two points, because a cut piece is the same picture through a smaller
                // window — and its animation group (§3.4: membership is a field on the element, and
                // a half that lost it would drop out of the channel that was moving it and stop
                // animating, silently). Only the id is the half's own.
                var insideFill = fill.reshaped(to: insidePart)
                var outsideFill = fill.reshaped(to: outsidePart)
                insideFill.id = UUID()
                outsideFill.id = UUID()
                insideIDs.insert(insideFill.id)
                result.append(.fill(outsideFill))
                result.append(.fill(insideFill))

            case .image(let image):
                // A centre point rather than a centre line, which is the same principle for a kind
                // that has no spine.
                if loop.contains(image.transform.position, using: rule) { insideIDs.insert(image.id) }
                result.append(element)

            case .video(let video):
                // **Whole, by its centre, and never split.** Cutting a video at the loop would mean
                // two elements over one asset with two different crops of the *same* frames, which
                // is not what a lasso means anywhere else in the app — VIDEO.md §7 reserves the only
                // legitimate cut of a video for Split Drawing, which cuts it in *time*.
                if loop.contains(video.transform.position, using: rule) { insideIDs.insert(video.id) }
                result.append(element)

            case .stream(let stream):
                // Whole, by its centre, never split — the video arm's ruling. There is no time axis
                // to cut it on either; a stream is cut only by Convert to Drawing (STREAM.md §5.5), which
                // turns one frame of it into a placed image.
                if loop.contains(stream.transform.position, using: rule) { insideIDs.insert(stream.id) }
                result.append(element)

            case .text(let text):
                // **Text moves whole** (LASSO_MOVE.md §5.3) — a lasso never cuts a letterform, the
                // same ruling `ADD_TEXT.md` §5.4 settled for the eraser.
                let boundingBox = text.frame.boundingBox
                if loop.contains(CGPoint(x: boundingBox.midX, y: boundingBox.midY), using: rule) {
                    insideIDs.insert(text.id)
                }
                result.append(element)
            }
        }

        guard !insideIDs.isEmpty else { return nil }
        return (result, insideIDs, Self.mayDiverge(result, movedIDs: insideIDs))
    }

    /// Which elements the loop catches — **without cutting anything**. The seam for an edit that
    /// changes an element's *appearance* rather than its geometry, of which Change Colour
    /// (`CanvasManager.recolorSelection`) is the first.
    ///
    /// `loop` carries `splitForLassoMove`'s two mandatory preconditions unchanged: local space
    /// through its active pose and normalized (`CGPath.normalized(using:)`). Same broad phase,
    /// same `lassoFillRule`, same centre-line and centre-point rules — the whole point is that
    /// "what did the lasso catch" has one answer in this file, whatever the caller then does with it.
    ///
    /// **A sibling rather than a parameter on `splitForLassoMove`, because that function's *cutting*
    /// arm cannot answer this question.** That arm inserts a stroke's id only when the stroke is
    /// wholly inside; a straddling stroke is cut, and only the fresh inside piece enters the set.
    /// That is right for a move under Cut — only what is inside travels (LASSO_MOVE.md §5.1) — and
    /// wrong for a recolour, which the owner ruled splits nothing: *"It's alright if part of the
    /// stroke is outside the selection"* (2026-08-28). An element this returns is recoloured
    /// **whole**, ink outside the loop included. The two functions now share their body through
    /// `caughtIDs`, and `splitForLassoMove`'s two non-cutting arms *are* this predicate.
    ///
    /// **For a stroke the predicate collapses to "any stored sample inside", and that is not an
    /// approximation of the move's rule — it is bit-for-bit the same rule.**
    /// `StrokeGeometry.membershipRuns` decides membership by `inside(sample.point)` alone and only
    /// ever looks for a crossing where two *consecutive samples* disagree, so a run marked inside
    /// exists exactly when some stored sample is inside. Early-exit on the first; nothing here needs
    /// a crossing bisected, since no cut is made.
    ///
    /// **This answers containment, not eligibility, and the distinction is load-bearing rather than
    /// tidy.** Every kind is answered for, images and `.erase` strokes included; which kinds a given
    /// edit may then *touch* is that edit's business and belongs at the call site.
    ///
    /// `recolorSelection` skips placed images (`VectorImageElement` has no colour field) and `.erase`
    /// strokes (`.destinationOut` reads only alpha, so recolouring one changes no pixel). **A lasso
    /// move rules the exact opposite for the same two kinds** — LASSO_MOVE.md §5.7, verbatim: *"If
    /// the hole is fully inside, it moves it"* — because a hole has a position even though it has no
    /// colour. Bake either edit's kind filter in here and the other one silently inherits a rule its
    /// owner ruled against; for Move that failure is invisible, because the ink simply does not
    /// travel and nothing goes red.
    ///
    /// That was not hypothetical, and it has arrived. Move's three membership modes (TODO item (20))
    /// are `membership` below, and `.touching` is this predicate for strokes and fills exactly.
    ///
    /// **`membership` defaults to `.cutting`, which is the recolour's rule and not a coincidence.**
    /// Under `.cutting` a placed image and a text box are answered by their **centre** — a third rule,
    /// neither "touching" nor "wholly enclosed" — and that is what the owner ruled on 2026-08-28 for
    /// both the recolour and Move's Cut mode: it is the cut rule rounded for kinds that cannot be
    /// cut. The two new modes answer those kinds by their own quad instead, so that each of them has
    /// one sentence true of every kind. See `caught(_:by:bounds:using:membership:)`.
    ///
    /// `LassoMoveLogicTests.testContainmentAnswersForEveryKindIncludingTheOnesARecolourSkips` pins
    /// this: it asserts an eraser and a photo inside the loop come back in the set, so moving the
    /// recolour's skip down into this function fails a test *today* rather than at the moment Move
    /// reuses it.
    /// The same, on a cel whose ink is stored where it is shown.
    func elementIDs(insideLocalPath loop: CGPath,
                    membership: LassoMembership = .cutting) -> Set<UUID> {
        elementIDs(insideLoops: LassoLoops(loop), membership: membership)
    }

    func elementIDs(insideLoops loops: LassoLoops,
                    membership: LassoMembership = .cutting) -> Set<UUID> {
        lock.lock()
        defer { lock.unlock() }
        guard !_elements.isEmpty else { return [] }
        let box = loops.searchBounds
        guard !box.isNull, !box.isEmpty else { return [] }
        // `strokeCandidates(near:)` covers centrelines only, so fills, images and text take a linear scan
        // against their own bounds — the same limitation, and the same shape, as `splitForLassoMove`.
        let strokeCandidates = self.strokeCandidates(near: box)
        return caughtIDs(insideLoops: loops,
                         strokeCandidates: strokeCandidates, membership: membership)
    }

    /// `splitForLassoMove`'s answer for **Move with no selection**: the whole cel travels, and
    /// nothing is cut. Same tuple, so `CanvasManager.beginVectorWholeCelMove` builds the identical
    /// `VectorFloat` the lasso builds and every nudge, undo, bake and teardown path is shared.
    ///
    /// Nil on an empty cel, for `splitForLassoMove`'s reason: answering it here rather than at the
    /// call site is what stops a caller inventing a float with nothing in it.
    ///
    /// **Every element id, with no containment test and no split — and the two obvious alternatives
    /// are both wrong.**
    ///
    ///   * *"The whole canvas was lassoed"*, taken literally as `splitForLassoMove(insideLocalPath:
    ///     canvasRect)`, would run `StrokeGeometry.membershipRuns` against the canvas edge: every
    ///     stroke crossing that edge would become **two permanent strokes with fresh ids**, and
    ///     everything wholly outside the canvas would be left behind. Off-canvas content is real
    ///     here — a stroke drawn past the edge, or content that a previous shrink put out there —
    ///     and abandoning it is exactly the artwork loss this whole change exists to end.
    /// So the answer is the identity: the moved set is the whole display list, which is what "move
    /// the whole cel" means, and it is the one reading under which no element can be dropped.
    ///
    /// **`mayDiverge` is over-conservative here, deliberately left as it is.** With every id moving,
    /// an isolated render of the moved set *is* a render of the whole list, so the latch could stand
    /// for the float's whole life — but `mayDiverge` answers yes for any cel holding an `.erase`
    /// stroke or a non-normal blend mode, so such a cel drops its latch at every gesture end and
    /// re-renders. That is correct (it shows the truth) and merely costs one render per gesture;
    /// reading the extra renders later as a bug is the mistake this paragraph exists to prevent.
    func liftWholeCel() -> (elements: [VectorElement], insideIDs: Set<UUID>, mayDiverge: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        guard !_elements.isEmpty else { return nil }
        let allIDs = Set(_elements.map(\.id))
        return (_elements, allIDs, Self.mayDiverge(_elements, movedIDs: allIDs))
    }

    /// **A lift of the elements one animation group owns** — KEYFRAMES.md §11.7's navigator, which
    /// raises the Move box over the drawing a channel row names.
    ///
    /// `liftWholeCel()` with the moved set narrowed, and **nothing else**: membership here is a
    /// field on the element (`animationGroupID`) rather than a region, so no stroke is cut, no id is
    /// minted and `elements` is not rewritten — the caller assigns the suppression and that is the
    /// whole of the lift, exactly as it is on the whole-cel arm. That is what makes this cheap enough
    /// to be a menu tap.
    ///
    /// Nil when the group owns nothing on this cel, so a stale channel raises no empty box.
    ///
    /// **`mayDiverge` is asked against the narrowed set and is far more likely to answer yes here**,
    /// which is correct and is the point of asking: a subset genuinely can render differently in
    /// isolation, and the float then drops its latch at each gesture end and shows the truth.
    func lift(elementIDs ids: Set<UUID>) -> (elements: [VectorElement], insideIDs: Set<UUID>,
                                             mayDiverge: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        let present = Set(_elements.map(\.id)).intersection(ids)
        guard !present.isEmpty else { return nil }
        return (_elements, present, Self.mayDiverge(_elements, movedIDs: present))
    }

    /// Whether "render the moved ids alone, composite over the rest" can differ from "render the whole
    /// list" — i.e. whether the latched float is an approximation rather than the truth.
    ///
    /// Three ways it can be, and each is a case where an element's pixels depend on what is beneath it
    /// in the *same* display list, which Core Animation's source-over of two bitmaps cannot reproduce:
    /// a moved eraser mark has nothing under it in the float and so draws nothing at all; a moved
    /// stroke with a blend mode blends against the float's own transparency instead of the artwork;
    /// and a punch that stays behind, sitting above the lowest moved element, no longer has that
    /// element beneath it to bite.
    ///
    /// The common case is false, and the caller keeps its latch across every nudge for three renders
    /// in the whole move. When it is true the latch is dropped at each gesture end and the layer
    /// re-rendered, so what the artist is looking at between drags is always the truth.
    private static func mayDiverge(_ elements: [VectorElement], movedIDs: Set<UUID>) -> Bool {
        var lowestMoved = Int.max
        for (index, element) in elements.enumerated() where movedIDs.contains(element.id) {
            lowestMoved = min(lowestMoved, index)
            guard let stroke = element.stroke else { continue }
            if stroke.composite == .erase || stroke.brush.stroke.blendMode != .normal { return true }
        }
        guard lowestMoved < elements.count else { return false }
        for index in (lowestMoved + 1)..<elements.count {
            let element = elements[index]
            if element.stroke?.composite == .erase, !movedIDs.contains(element.id) { return true }
        }
        return false
    }

    /// One element moved by `t`, in this canvas's local space.
    ///
    /// **One function for every kind, so no call site can carry one half of an element and not the
    /// other.** The half that is easiest to miss is a stroke's `DabLattice`: `stamp` draws from
    /// `lattice?.samples ?? stroke.samples`, so mapping `samples` alone moves the geometry and not one
    /// pixel of the ink. The eraser's Modes 2 and 3 dodge that by dropping the lattice, and that
    /// escape is not available here — a lasso removes no geometry, and dropping the lattice would
    /// re-phase every dab and visibly re-roll a scattering brush the instant the artist nudged.
    ///
    /// **`t` must be a similarity** — translate · rotate · uniform scale. That is what the lasso
    /// float's box can express (`LayerTransform` is position + one scale + one rotation) and it is
    /// the whole reason a scale is cheap here: a point map alone cannot carry `VectorStroke.size`,
    /// `LayerTransform.scale`/`rotation` or a text frame's point size, and each of those is picked
    /// out of `t` below rather than being left behind. A non-uniform or projective `t` would make
    /// `hypot(t.a, t.b)` a plausible lie — one number standing in for two different axis scales — so
    /// the shape is asserted rather than hoped for. Freeform and Distort do not widen this function;
    /// they need a different one — Freeform's is `mapping(_:throughStretch:)` below, which shares the
    /// stroke and fill arms with this one through `drawn(_:through:widthScale:)` and differs only in
    /// where the ink's width scale comes from.
    ///
    /// **A *reflection* passes that assert, and is deliberately allowed — for all four kinds as of
    /// LASSO_MOVE.md §3 stage 3c.** The Move menu's Mirror folds one into `t` (`VectorFloat.mirror`),
    /// and the shape test above cannot see it: a reflection has equal axis norms and perpendicular
    /// axes, so `k` is still the true scale and strokes, fills and text follow the map exactly. What a
    /// reflection does break is `theta`, which `atan2(t.b, t.a)` reads as an *angle* — meaningless for
    /// a map that turns the plane over. Only the `.image` arm reads `theta`, and it now branches on
    /// the determinant and composes-and-decomposes the pose instead, which is what `VectorImageElement`
    /// gaining a stored `mirrored` bit bought.
    ///
    /// ## Why scaling one scalar is exact, and where it stops being
    ///
    /// Multiplying `stroke.size` by the similarity's own factor is not an approximation. It is exact,
    /// dab for dab: `BrushStamper.stampSpacing` is linear in brush size and `advance` walks in
    /// geometric distance, so a path *k*× longer walked with *k*× spacing takes the identical number
    /// of steps at the identical parameters. And the random field is addressed in brush widths, so
    /// `spacing / brushSize` is the *same Double* before and after the scale and every dab draws what
    /// it drew; identical parameters ⇒ `visibleRange` selects the identical dabs of a cut piece's
    /// parent walk. Measured across 264 similarity cases (k ∈ [0.25, 8], θ ∈ [0, 2.1]): worst
    /// dab displacement 1.3e-13 pt, worst parameter error 8.9e-16.
    /// `LassoMoveLogicTests.testAScaledPieceLandsEveryDabWhereTheSimilarityPutsIt` pins it.
    ///
    /// Three floors break the similarity, and they are inherited knowingly rather than fixed:
    ///
    ///  * **`stampSpacing`'s 1 pt floor** (`BrushStamper.stampSpacing`). Below
    ///    `brushSize * the spacing output == 1` the spacing stops scaling with the size, so the scaled
    ///    stroke gets a different dab count. That binds at ordinary sizes, not only at hairlines —
    ///    under 20 pt for Hard Round, under 33 pt for the Pen. It costs no ink: dab diameter still
    ///    scales, so the stroke is the right weight and still solid. It re-rolls the dab RNG, which is
    ///    invisible on every brush whose `scatter` and angle jitter are zero — which is all five
    ///    built-ins. `testTheSpacingFloorIsTheOnePlaceAScaleChangesTheDabCount` pins the boundary.
    ///  * **`stampDab`'s 0.5 pt diameter floor** and `stampApproximateSquare`'s 1 pt dab/step floors,
    ///    for the same reason at heavy shrink.
    ///
    /// Under rotation the dabs are exact too, with one cosmetic caveat: per-dab rotation jitter and
    /// scatter offsets are drawn in absolute angles, so a square-tipped or scattering brush keeps its
    /// dab *orientation* when the piece turns. Statistically identical, and invisible on a round dab.
    static func mapping(_ element: VectorElement, throughSimilarity t: CGAffineTransform) -> VectorElement {
        guard !t.isIdentity else { return element }
        // Both axes of a similarity share this column length.
        let k = hypot(t.a, t.b)
        let theta = atan2(t.b, t.a)
        assert(abs(k - hypot(t.c, t.d)) <= 1e-6 * max(1, k)
               && abs(t.a * t.c + t.b * t.d) <= 1e-6 * max(1, k * k),
               "mapping(_:throughSimilarity:) was handed \(t), which scales or shears its two axes "
               + "differently. `k` would be one number standing in for two, and every width below "
               + "would be wrong in a way the live preview cannot show.")
        switch element {
        case .stroke, .fill:
            return drawn(element, through: t, widthScale: k) ?? element
        case .image(var image):
            // **An orientation-preserving similarity moves the three fields it names and leaves the
            // stored shape alone, whatever that shape is** — and that is arithmetic rather than a
            // special case for unstretched photos. The placement's linear part is
            // `F^m · R(−φ) · S · R(ρ+φ)`; post-multiplying by `k·R(θ)` gives
            // `F^m · R(−φ) · (kS) · R(ρ+θ+φ)`, because a scalar commutes with everything and the two
            // rotations on the right add. So `aspect`, `stretchAxis` and `mirrored` come through
            // untouched and these are the same three lines this arm had before stage 3c, bit for bit,
            // including the `!= 1` / `!= 0` guards that keep a pure translation from multiplying a
            // stored number by a 1.0 that rounding might not be.
            guard t.a * t.d - t.b * t.c > 0 else {
                // A **reflection** — the Move bar's Mirror. `theta` is meaningless for a map that
                // turns the plane over (that is what this arm used to assert about), so the pose is
                // composed and re-decomposed instead.
                return .image(placed(image, through: t))
            }
            image.transform.position = image.transform.position.applying(t)
            if k != 1 { image.transform.scale *= k }
            if theta != 0 { image.transform.rotation += theta }
            return .image(image)
        case .video(var video):
            // The `.image` arm's arithmetic, on the same six fields, because a video *is* a placed
            // rectangle here — the reflection composes and re-decomposes, and a similarity moves
            // three numbers and leaves the stored shape alone. This is the arm a canvas resize
            // (CANVAS_RESIZE.md) and a whole-cel move both go through, so refusing it would leave a
            // video at coordinates the rest of the document no longer uses.
            guard t.a * t.d - t.b * t.c > 0 else { return .video(placed(video, through: t)) }
            video.transform.position = video.transform.position.applying(t)
            if k != 1 { video.transform.scale *= k }
            if theta != 0 { video.transform.rotation += theta }
            return .video(video)
        case .stream(var stream):
            // The same six-field arithmetic: a stream is a placed rectangle here too.
            guard t.a * t.d - t.b * t.c > 0 else { return .stream(placed(stream, through: t)) }
            stream.transform.position = stream.transform.position.applying(t)
            if k != 1 { stream.transform.scale *= k }
            if theta != 0 { stream.transform.rotation += theta }
            return .stream(stream)
        case .text(let text):
            // **A reflection is safe here, and that is what makes Mirror available on text** — the
            // assert this arm used to carry was policy rather than a real limit, and the owner ruled
            // it out on 2026-08-27 (LASSO_MOVE.md §5.18). Three separate things have to be true and
            // each is:
            //
            //  * `corners` are mapped **point for point** below, so a negative determinant simply
            //    reverses their winding. `TextFrame.affineTransform` is the ratio of those corners to
            //    `size`, so it comes back with a negative determinant of its own — which it already
            //    permits (`abs(det) > 1e-9`) — and every path that draws text concatenates exactly
            //    that matrix. The glyphs come out reflected: the words read backwards, in the order
            //    they were laid out, which is the ruling verbatim.
            //  * `k = hypot(t.a, t.b)` is still the true scale of a reflected similarity: a reflection
            //    preserves length, so the box and the point size follow it correctly.
            //  * `theta` is **not read by this arm at all**. It is what makes the `.image` case above
            //    assert — a `LayerTransform` has only an angle to put a reflection in, and a half turn
            //    is not a mirror — and a text frame has four free corners instead, so there is nothing
            //    here for the sign to corrupt.
            return .text(Self.mapped(text, through: t, uniformScale: k))
        }
    }

    /// **The text arm of both public mappings**, differing only in where the uniform scale comes from
    /// — `hypot(t.a, t.b)` for a similarity, `sqrt(|det t|)` for a stretch, which are the same number
    /// wherever the two overlap. Shared for `drawn(_:through:widthScale:)`'s reason: the half the two
    /// agree about must not be able to drift.
    ///
    /// **`corners` follow `t` whole; `size` and all typography lengths follow its *uniform* part.** For a
    /// similarity those are one statement, and the invariant `TextFrame.Basis` documents —
    /// `basis.width == size.width` — comes through untouched. For a stretch they are two, and the
    /// difference between them is exactly the residual aspect: the layout box is scaled uniformly, so
    /// CoreText wraps the same words onto the same lines, and `TextFrame.affineTransform` carries the
    /// per-axis distortion into the glyphs at draw time. That is the owner's ruling of 2026-08-27 —
    /// *"Same words, same line breaks, wider or taller glyphs"* — and it is also what makes the stretch
    /// arm **reduce to the similarity arm exactly** at `aspect == 1`, rather than drawing the same
    /// pixels out of a different stored document (LASSO_MOVE.md §5.18).
    ///
    /// **Scaling `size` and `pointSize` at all is not optional**, and the reason is worth keeping:
    /// mapping the corners alone would draw correctly, since the frame's own map is the ratio of the
    /// corners to `size` — but `TextFrameDrag` and `TextFrame.resized(to:)` read `basis.width` as a
    /// *layout* extent and write it back into `size`, so the first handle drag or the first keystroke
    /// into a still-`autoSize` box would snap the type back to the size it had before the move. Under
    /// a stretch the residual breaks that equality on purpose, and `TextFrame.needsBoxSpaceSizing` is
    /// what discharges it: both of those functions ask it and route through the frame's own map
    /// instead of through its basis.
    private static func mapped(_ text: VectorTextElement, through t: CGAffineTransform,
                               uniformScale k: CGFloat) -> VectorTextElement {
        var text = text
        text.frame.corners = text.frame.corners.map { $0.applying(t) }
        if k != 1 {
            text.frame.size = CGSize(width: text.frame.size.width * k,
                                     height: text.frame.size.height * k)
            // Stored unclamped; the existing typography bounds are applied at render, so a
            // piece shrunk past a floor and dragged back recovers its authored spacing too.
            text.recipe.typography = text.recipe.typography.scaled(by: k)
        }
        return text
    }

    /// **One element moved by a non-uniform `t` — the Move bar's Freeform.**
    ///
    /// `mapping(_:throughSimilarity:)` asserts its two axes scale alike, and its own doc says why:
    /// `hypot(t.a, t.b)` would be one number standing in for two. This is the other function that
    /// sentence promises, and it differs in exactly one place — where the ink's width comes from.
    ///
    /// ## The ink keeps its shape; the path stretches. Owner's ruling, 2026-08-26
    ///
    /// *"There should be an option on if the ink should be scaled/deformed or should stay the same
    /// when distorted"*, **defaulting to ink-keeps-its-shape** — one toggle over Freeform and Distort
    /// together. That default is what this function is: the centre line goes wherever `t` puts it, and
    /// the dab stays **round**. A 3:1 horizontal stretch gives a stroke whose spine is three times as
    /// long and whose ink is still a circle, not an ellipse.
    ///
    /// It is also the reason this stage needs **no renderer change at all**. The deforming half is a
    /// `saveGState`/`concatenate`/`restoreGState` around `DabGradientCache.stamp`, whose
    /// `drawRadialGradient` already draws an exact ellipse under a non-uniform CTM — but it needs the
    /// residue *stored on the stroke*, and therefore a `Codable` field, a decode default and a second
    /// implementation in both `DabTarget`s. None of that is here, and none of it is owed until the
    /// toggle ships.
    ///
    /// ## Which of the two scales the round dab takes
    ///
    /// **`sqrt(|det t|)` — the geometric mean of the two axis scales**, not one axis, not neither.
    /// Three things follow and each is the reason:
    ///
    ///  * **It agrees with Uniform where the two overlap.** For a similarity `sqrt(|det|) == k`
    ///    exactly, so a Freeform drag along the box's own diagonal produces the identical document a
    ///    Uniform drag would have. Taking "the ink never scales in Freeform" instead — the literal
    ///    reading of the owner's earlier *"default being no scaling"*, which was said of **Distort**,
    ///    where there is no global scale to speak of — would put a discontinuity exactly there: the
    ///    same visible gesture would thicken the ink in one mode and not the other.
    ///  * **It is the only choice that is symmetric in the two axes.** Picking `|t.a|` would make a
    ///    3:1 stretch and a 1:3 stretch produce different ink weights for the same shape turned
    ///    ninety degrees.
    ///  * **It composes.** `sqrt(|det|)` is multiplicative, so stretching 2:1 and then 1:2 leaves the
    ///    width exactly where it started rather than drifting by a factor per gesture.
    ///
    /// The stroke's own dab walk still pays `mapping(_:throughSimilarity:)`'s three floors, and one
    /// more besides: under a *non*-uniform map the walk is no longer similar to itself, so the dab
    /// count and phase genuinely do change. Nothing is lost by it — the weight and the path are both
    /// right — but the exactness claim the similarity carries does **not** extend here, and no test
    /// should be written as though it did.
    ///
    /// ## Text stretches, and so does a placed image
    ///
    /// **Text distorts its letterforms and does not re-flow** — the owner's ruling of 2026-08-27,
    /// verbatim in LASSO_MOVE.md §5.18: *"Same words, same line breaks, wider or taller glyphs."* A
    /// `TextFrame` already stores four free corners, so a stretch costs it no new field and no decode
    /// migration; `mapped(_:through:uniformScale:)` is where the split between the box and the residual
    /// aspect is written down, and it is what makes this arm reduce to the similarity arm exactly at
    /// `aspect == 1`.
    ///
    /// A **placed image** is a rectangle of pixels drawn through one matrix, so a per-axis stretch is
    /// simply what that matrix now is — there is no "keep the ink round" question to answer, and no
    /// analogue of the box/residual split text needs. What it cost was a **stored shape**: three
    /// fields beside `VectorImageElement.transform` (§3 stage 3c), which is the last thing either of
    /// this feature's two refusals named. `placed(_:through:)` is the arm, and it is shared with the
    /// reflection case of `mapping(_:throughSimilarity:)` because the two are one problem — compose
    /// the pose, read it back out.
    static func mapping(_ element: VectorElement, throughStretch t: CGAffineTransform) -> VectorElement {
        guard !t.isIdentity else { return element }
        let k = sqrt(abs(t.a * t.d - t.b * t.c))
        switch element {
        case .stroke, .fill:
            return drawn(element, through: t, widthScale: k) ?? element
        case .text(let text):
            // `sqrt(|det t|)` is the uniform part, and it is the *same* choice §5.17 made for a
            // stroke's width — for a similarity it is `hypot(t.a, t.b)` to the last bit, which is what
            // makes a diagonal Freeform drag on a text box produce the identical document a Uniform
            // drag would. Everything `t` carries beyond it — the per-axis residue, and the shear a
            // non-uniform map leaves on a box the artist had rotated — lands in `corners`, where
            // `TextFrame.affineTransform` reads it as the glyphs' own distortion.
            return .text(mapped(text, through: t, uniformScale: k))
        case .image(let image):
            // The one kind that goes through the *whole* map rather than through a width scale: a
            // placed image is a rectangle of pixels, so a per-axis stretch is simply what its own
            // placement now is. `sqrt(|det t|)` above is not read here — it lands in `scale` by
            // construction, since `placed` splits the composed pose's two axis scales into their
            // geometric mean and their ratio.
            return .image(placed(image, through: t))
        case .video(let video):
            // Same arm, same reason: a video is a rectangle of pixels, so a per-axis stretch is
            // simply what its own placement now is. It is the frame that stretches, not the footage
            // — nothing here reaches the source, and stage 3's decode is unaffected by any of it.
            return .video(placed(video, through: t))
        case .stream(let stream):
            return .stream(placed(stream, through: t))
        }
    }

    /// **`mapping(_:throughStretch:)` for a *keyed* pose** — KEYFRAMES.md §4.2, and the one seam
    /// stage 4 adds to the model layer.
    ///
    /// Geometrically it *is* `mapping(_:throughStretch:)` and delegates to it, so a posed cel's
    /// display list is exactly the list stage 5 shipped: same samples, same `sqrt(|det|)` width,
    /// same text and image arms, same reduction to the similarity case. What it adds is one field on
    /// the stroke arm — the walk the dabs are laid on, in rest space — which `stamp` reads and
    /// nothing else does.
    ///
    /// **Why this is a second function rather than a flag on the first.** `mapping(_:throughStretch:)`
    /// serves the lasso float's *commit* as well, where the map is baked into the artist's own
    /// geometry and is over: attaching a rest walk there would leave a permanent stroke claiming it
    /// is a posed copy of somewhere else, and its next render would draw its dabs back at the
    /// pre-move position. A pose is a view of a stroke; a commit is a new stroke. Two call sites,
    /// two functions.
    ///
    /// **Only strokes carry a walk, because only strokes have one.** A fill is a `CGPath` and a
    /// placed image is a rectangle of pixels — both are drawn through the map directly with no dab
    /// lattice to re-phase. Text is already four corners.
    /// **The walk a pose should leave on a stroke it has just moved** — the artist's own numbers,
    /// and the whole map from them to where the ink now lands.
    ///
    /// **It composes rather than overwrites, and that is load-bearing since a Distort can be
    /// committed into the document.** A stroke that already carries a walk is one whose stored
    /// `samples` are *already* an image of the artist's: its walk holds the pre-image and the map
    /// that got there. Writing a fresh walk from the stroke's own posed samples would claim the
    /// posed spine as the artist's and re-lay the dabs on it — which is precisely the re-walk §4.2
    /// exists to remove — and would throw away the committed distort's per-dab width along with it.
    /// So the pre-image comes from the walk when there is one, and the new map is applied on the
    /// left of the old.
    ///
    /// **Exactly the pre-composition expression for a stroke with no walk**, to the bit: the
    /// composition is with `Homography.identity`, whose product leaves every entry as `x·1 + y·0 +
    /// z·0`, and `DabPose(_ : CGAffineTransform)` is defined as `DabPose(Homography(transform))`.
    private static func composedWalk(over rest: VectorStroke, under map: Homography) -> StrokeRestWalk {
        guard let existing = rest.effectiveWalk else {
            return StrokeRestWalk(samples: rest.samples, lattice: rest.lattice,
                                  size: rest.size, pose: BrushStamper.DabPose(map))
        }
        return StrokeRestWalk(samples: existing.samples, lattice: existing.lattice,
                              size: existing.size,
                              pose: BrushStamper.DabPose(map * existing.pose.map))
    }

    static func posing(_ element: VectorElement, through t: CGAffineTransform) -> VectorElement {
        guard !t.isIdentity else { return element }
        let moved = mapping(element, throughStretch: t)
        guard case .stroke(let rest) = element, case .stroke(var posed) = moved else { return moved }
        posed.restWalk = Self.composedWalk(over: rest, under: Homography(t))
        return .stroke(posed)
    }

    /// **One element carried through a *projective* map** — the entry point TODO item (12)'s ink arm
    /// needed and `posing(_:through:)` above could not be, since a `CGAffineTransform` cannot hold a
    /// homography at all.
    ///
    /// **The affine case is delegated, not re-implemented.** `Homography.affine()`'s default
    /// tolerance is exact zero, which makes this a decision rather than a threshold — a homography
    /// built from a `CGAffineTransform`, and one solved for a quad inside `init(boxSize:to:)`'s own
    /// parallelogram tolerance, both have `g == h == 0` exactly. So a Distort dragged back to a
    /// parallelogram is bit-for-bit the Freeform document it would have been, and every existing
    /// caller's arithmetic is untouched.
    ///
    /// ## What each kind does, and the two that decline
    ///
    ///  * **A stroke** gets its spine and its lattice mapped point for point and a rest walk that
    ///    carries the homography, so `BrushStamper.PosedDabTarget` asks `localScale` and `rotation`
    ///    **per dab**. That is the whole of what KEYFRAMES.md §8 measured as missing when it wrote
    ///    that a single scalar for `VectorStroke.size` is wrong by 15%–315% across one quad: there is
    ///    no single scalar in this path.
    ///  * **A fill** is a `CGPath`, and a projective image of a cubic is not a cubic — so the path is
    ///    **flattened first** and then mapped, which `Homography.mapped(_:)`'s own doc asks of a
    ///    caller with real curves.
    ///  * **Text** is four free corners, so mapping them is exact: a homography is determined by four
    ///    correspondences, which makes the box→corners map of the mapped quad *identically* this map
    ///    composed with the box→corners map of the original.
    ///  * **A placed image and a video decline**, and the caller must say so out loud. Their whole
    ///    placement is six numbers and a mirror bit where a homography needs eight; there is nowhere
    ///    for the projective residue to live and no amount of composing invents one.
    ///
    /// Nil is therefore two different things and both mean "do not write this": a kind that cannot
    /// hold the map, and geometry that lands on the vanishing line where it has no image.
    static func posing(_ element: VectorElement, through map: Homography) -> VectorElement? {
        // **No affine short-circuit of its own, deliberately** — `mapping` below owns that decision and
        // a second copy here was measurably dead: disabling it changed no test, because every call
        // fell through to the identical guard one function down. The affine arm still ends at
        // `mapping(_:throughStretch:)` either way, and the walk this attaches is the same one, so what
        // the duplicate bought was a second place for the tolerance to drift.
        guard var moved = mapping(element, through: map) else { return nil }
        guard case .stroke(let rest) = element, case .stroke(var posed) = moved else { return moved }
        // The memo. `effectiveWalk` would rebuild exactly this from `distort` — one inverse and two
        // array maps — and a pose is re-resolved every frame, so the pose path keeps the answer it
        // already has. `mapping` below deliberately does not: a committed stroke is read far more
        // often than it is written, and the memo would be a second copy of the artist's samples in
        // memory for every distorted stroke in the document.
        posed.restWalk = Self.composedWalk(over: rest, under: map)
        moved = .stroke(posed)
        return moved
    }

    /// **`posing`'s two arms behind one argument** — KEYFRAMES.md §8 stage 5b's currency, so a reader
    /// of a transform channel asks once instead of switching at every call site.
    ///
    /// **The affine arm is the *affine* overload and not the homography one taking its short-circuit**,
    /// which is a deliberate two lines rather than one. The two agree today — `mapping(_:through:)`
    /// delegates an affine map to `mapping(_:throughStretch:)` and `Homography(t).affine()` returns `t`
    /// bit for bit — but routing every stage-5 document through the projective entry point would make
    /// that agreement load-bearing for every existing picture, and it is an agreement between two
    /// functions in different files that nothing pins. Sending `.affine` to the affine overload means
    /// a stage-5 document does not reach the projective code at all.
    ///
    /// Nil only on the projective arm, and only for a placed image or a video — see that overload.
    static func posing(_ element: VectorElement, through map: PoseMap) -> VectorElement? {
        switch map {
        case .affine(let t): return posing(element, through: t)
        case .projective(let h): return posing(element, through: h)
        }
    }

    /// **`mapping`'s two arms behind one argument** — `posing(_:through: PoseMap)`'s commit form, and
    /// what writes geometry the artist made in canvas points into a layer the canvas shows through a
    /// pose: mapped through the pose's inverse, it lands where it was drawn (TODO (124)). Nil only
    /// on the projective arm, for the kinds a homography cannot carry.
    static func mapping(_ element: VectorElement, through map: PoseMap) -> VectorElement? {
        switch map {
        case .affine(let t): return mapping(element, throughStretch: t)
        case .projective(let h): return mapping(element, through: h)
        }
    }

    /// **`posing(_:through:)`'s *persisted* form** — the same picture, written so that it survives a
    /// save. KEYFRAMES.md §6's bake writes this into the artist's own cels.
    ///
    /// **Why neither existing commit path will do, and it is the byte pin that rules both out.** A
    /// bake's whole promise is that the frame it writes is the frame the animation rendered, and
    /// what the animation rendered is `posing`: the dab walk run in *rest* space and each finished
    /// dab carried through the pose (§4.2). `posing` records that as a transient `restWalk`, which is
    /// off the wire by construction — so a cel that stored `posing`'s output would draw the animated
    /// frame until the document was saved and a re-walked one after it was reopened, and the
    /// difference is the very re-phase §4.2 exists to remove (a *translation* re-phases 110 dabs to
    /// 111, measured there). The affine commit, `mapping(_:throughStretch:)`, is what a Move writes
    /// and it stores no walk at all: the ink re-walks in posed space from the first render, which is
    /// §4.2's finding 4 — *"still re-samples under a committed Move"* — and is wrong here for the
    /// same reason.
    ///
    /// **The projective commit already is the persisted form, and it does not care that the map is
    /// affine.** `distorted(_:through:)` stores the posed spine and `StrokePlacement` — the map and the
    /// rest width — and `effectiveWalk` rebuilds the rest walk from them on every read, so
    /// `stamp` runs the identical `PosedDabTarget` path a pose runs. `mapping(_:through: Homography)`
    /// short-circuits an affine map away from that arm, which is right for a Distort dragged back to
    /// a parallelogram (§8 stage 5b: a stage-5 document must not reach the projective code) and
    /// wrong for a bake, whose map is affine in the ordinary case and must persist regardless. So
    /// this is the one caller that takes the projective arm for an affine map, on purpose.
    ///
    /// **What is *not* bit-exact, said out loud.** `effectiveWalk` recovers the rest spine by pulling
    /// the stored posed samples back through the map's inverse, so the walk runs on samples that are
    /// a floating-point round trip away from the artist's own. The pose, the rest width and the
    /// lattice are the same values `posing` carries. `PoseBakeLogicTests` pins the rendered frames
    /// byte for byte against the animated ones on both compositor backends; that is a measurement
    /// on real strokes, and it is the pin, not a proof about every stroke there could be.
    ///
    /// **Every other kind goes through `posing` unchanged**, because for them it *is* the persisted
    /// form: a fill is a `CGPath` and a placed image is six numbers, both mapped in place with no
    /// walk to lose; text is four corners. And a placed image or a video under a keystone declines
    /// there, so this answers nil for exactly the elements `posed(_:through:inheriting:)` leaves at
    /// rest — the caller keeps them at rest too, which is what the animated frame showed.
    ///
    /// **A stroke whose composed map has no usable local scale** — a singular pose, reachable only
    /// through a composition of two channels that is singular without either being so — cannot carry
    /// a `distort`, and falls back to the affine commit with the transient walk stripped: the ink is
    /// where the pose put it and, at a scale of zero, draws nothing either way.
    static func baking(_ element: VectorElement, through map: PoseMap) -> VectorElement? {
        guard case .stroke(let stroke) = element else { return posing(element, through: map) }
        if let committed = distorted(stroke, through: map.homography, keepingRest: true) {
            return .stroke(committed)
        }
        guard case .stroke(var fallback)? = posing(element, through: map) else { return nil }
        fallback.restWalk = nil
        return .stroke(fallback)
    }

    /// **`posing(_:through:)`'s commit form** — the same geometry, written into the artist's own
    /// stroke rather than into a throwaway copy of it.
    ///
    /// The pair is `mapping`/`posing` one currency wider, and the split is the one the affine pair
    /// already states: *a pose is a view of a stroke; a commit is a new stroke.* What differs here is
    /// only the memo — both write `VectorStroke.placement`, because with the map persisted the pre-image
    /// is derivable and there is nothing for the two to disagree about.
    ///
    /// **`distort` composes rather than replaces**, through `composedWalk`, so a second Distort on an
    /// already-keystoned stroke is the product of the two maps over the artist's original samples and
    /// not a keystone of a keystone's picture.
    static func mapping(_ element: VectorElement, through map: Homography) -> VectorElement? {
        if let affine = map.affine() { return mapping(element, throughStretch: affine) }
        switch element {
        case .stroke(let stroke):
            return distorted(stroke, through: map).map(VectorElement.stroke)
        case .fill(let fill):
            return distorted(fill, through: map).map(VectorElement.fill)
        case .text(let text):
            return distorted(text, through: map).map(VectorElement.text)
        case .image, .video, .stream:
            return nil
        }
    }

    /// The stroke arm of `posing(_:through:)`'s projective case.
    ///
    /// **`size` is the *bounds* currency here and not the ink's**, which is the one place this arm
    /// reads differently from every affine one in this file. Under an affine the two are the same
    /// number — `sqrt(|det|)` does not vary with position, so the scalar the stroke stores *is* the
    /// per-dab area root everywhere. Under a homography they part company, and the split is that the
    /// **dabs** take their radius from the rest walk's pose per dab (`DabPose.applied(to:)`) while
    /// this scalar is left for the readers that only want a footprint: `MoveBoxInk`, `localBounds`,
    /// the spatial index and the eraser's candidacy test, plus `strokePolyline`'s preview tier.
    ///
    /// So it is the **maximum** local scale over the stroke's own samples rather than the value at
    /// any one of them. A footprint reader must never under-estimate — an under-estimate is ink
    /// outside the damage rectangle, which is a stale pixel nothing repairs — and the mean or the
    /// midpoint linearisation are both under-estimates somewhere on a keystone by construction.
    private static func distorted(_ stroke: VectorStroke, through map: Homography,
                                  keepingRest: Bool = false) -> VectorStroke? {
        guard let moved = stroke.samples.mapped(through: map) else { return nil }
        let walk = Self.composedWalk(over: stroke, under: map)
        var out = stroke
        out.samples = moved
        out.restWalk = nil
        if var lattice = stroke.lattice {
            guard let walked = lattice.samples.mapped(through: map) else { return nil }
            lattice.samples = walked
            out.lattice = lattice
        }
        // **The envelope is taken over the artist's own samples through the *whole* composed map**,
        // not over this stroke's current samples through this one map. The two agree on a first
        // Distort and part company on a second: composing envelopes multiplies two maxima that are
        // attained at different places, which over-states the footprint a little more with every
        // keystone. Asked of the composition once, it is the true maximum however many there have
        // been.
        var widest: CGFloat = 0
        for point in walk.samples.positions {
            guard let scale = walk.pose.map.localScale(at: point) else { return nil }
            widest = max(widest, scale)
        }
        guard widest > 0 else { return nil }
        out.size = walk.size * widest
        // `walk.samples`/`walk.lattice` are the artist's own spine and lattice whatever the stroke
        // already carried: `composedWalk` reads them off an existing walk rather than off `samples`.
        out.placement = StrokePlacement(map: walk.pose.map, restSize: walk.size,
            source: keepingRest ? .retained(samples: walk.samples, lattice: walk.lattice, precise: stroke.precise) : .derived)
        return out
    }

    /// The fill arm — **flattened, then mapped**.
    ///
    /// A cubic's projective image is a rational cubic, so carrying the four control points through
    /// and calling the result a cubic is wrong in the middle of every curved segment and right only
    /// at its ends. `Homography.mapped(_:)` does exactly that and says so; it is correct for its own
    /// caller, whose paths are lasso outlines made of straight segments. A *fill* can be a real curve
    /// — `LASSO_FILL` walls a region against stroke outlines, which are round-capped — so the curves
    /// are subdivided into chords first and the chords are what the map carries. A chord's image
    /// under a homography **is** a chord, so after the flatten nothing is approximated by the map;
    /// what is approximated is the flatten, and that error is bounded by the step below and is
    /// measured in source-space points before any magnification.
    private static func distorted(_ fill: VectorFillElement, through map: Homography) -> VectorFillElement? {
        guard let path = fill.cgPath,
              let flattened = StrokeGeometry.flattened(path),
              let moved = map.mapped(flattened) else { return nil }
        guard let paint = fill.paint.mapped(by: { map.map($0) }) else { return nil }
        // Identity, not geometry — `drawn(_:through:widthScale:)`'s reason, restated: a nudge moves
        // an element, it does not mint a new one, and the float tracks its pieces by id.
        // `reshaped` keeps the id and the animation group, which are the same kind of thing.
        return fill.reshaped(to: moved, paint: paint)
    }

    /// The text arm. **Exact, and that is a theorem rather than a tolerance**: a homography is
    /// determined by four corner correspondences, so `Homography(boxSize:to:)` of the mapped corners
    /// is identically this map composed with the same solve of the original corners — which is the
    /// matrix `TextFrame.affineTransform`'s projective sibling builds at draw time.
    ///
    /// **`size` and `pointSize` are left alone**, unlike the affine arm's uniform part, and the
    /// difference is not an omission. Those two are the *layout* extent CoreText wraps into; the
    /// affine arm scales them so that a later handle drag reading `basis.width` does not snap the
    /// type back. A projective map has no uniform part to scale them by — that is the whole content
    /// of the 15%–315% measurement one kind over — and the corners carry the entire distortion, so
    /// the words wrap identically and the glyphs foreshorten. `autoSize` goes false for
    /// `TextFrameDrag.distortedFrame`'s reason: a box whose corners were placed by hand is a box
    /// whose size is authoritative.
    private static func distorted(_ text: VectorTextElement, through map: Homography) -> VectorTextElement? {
        var moved = text
        var corners: [CGPoint] = []
        for corner in text.frame.corners {
            guard let image = map.map(corner) else { return nil }
            corners.append(image)
        }
        moved.frame.corners = corners
        moved.frame.mode = .projective
        moved.frame.autoSize = false
        return moved
    }

    /// **A placed image moved by any invertible affine** — the arm both public mappings hand their
    /// hard cases to, and the whole of LASSO_MOVE.md §3 stage 3c.
    ///
    /// Compose, then read the answer back out: the new placement is the old one followed by `t`, and
    /// `ObjectTransformFrame.decompose` is the closed-form 2×2 SVD that turns that product into the
    /// four fields the element stores. **The form already *is* the SVD, so nothing is approximated
    /// and nothing is dropped** — the same sentence `ObjectTransformDrag.stretched` earns for the
    /// box, one level down.
    ///
    /// **The reflection comes off first, because the SVD cannot carry it.** `decompose` refuses a
    /// negative determinant (`guard y > 0`), which is correct: `R·S·R` with two positive scales spans
    /// exactly the orientation-preserving affines. So the sign is peeled into `mirrored` — toggled
    /// when `t` turns the plane over — and the residue, which now has a positive determinant, is what
    /// is decomposed. That is one bit plus six numbers for a group with two components of six
    /// dimensions each, which is exactly the right size.
    ///
    /// `preferringAxisNear` is handed the element's *current* axis for the reason the drag hands it
    /// the pose it started from: the two branches a quarter turn apart describe the same matrix, and
    /// asking for the one already stored means a delta that changes the placement by nothing changes
    /// the stored numbers by nothing.
    ///
    /// **A degenerate product returns the element unmoved rather than writing NaN.** `decompose`
    /// answers nil only for a singular or non-finite map — `sqrt(aspect)` would then be NaN and the
    /// picture would vanish with nothing on screen to explain it. Refusing one nudge is the same
    /// choice `ObjectTransformDrag` makes, and the artist can see it and drag again.
    private static func placed<Element: PlacedRectangle>(_ element: Element,
                                                         through t: CGAffineTransform) -> Element {
        var element = element
        let mirrored = element.mirrored != (t.a * t.d - t.b * t.c < 0)
        var composed = element.placement.concatenating(t)
        if mirrored { composed = Element.sourceFlip.concatenating(composed) }
        guard let pose = ObjectTransformFrame.decompose(composed,
                                                        preferringAxisNear: element.stretchAxis)
        else { return element }
        element.transform.position = element.transform.position.applying(t)
        element.transform.rotation = pose.rotation
        element.transform.scale = sqrt(pose.x * pose.y)
        element.aspect = pose.x / pose.y
        element.stretchAxis = pose.stretchAxis
        element.mirrored = mirrored
        return element
    }

    /// The two kinds that follow **any** affine — a polyline of points carrying one scalar width, and
    /// a `CGPath`. Nil for the two whose own placement is a stored pose or four ordered corners, which
    /// each caller answers for itself because the currency differs: a text box splits the map into a
    /// uniform part its layout follows and a residual its glyphs carry, and a placed image composes
    /// the map into its own placement and re-decomposes it.
    ///
    /// Shared by both public mappings so the half they agree about cannot drift — the same discipline
    /// `mapping(_:throughSimilarity:)`'s own header states for the kinds. `widthScale` is the one
    /// number they disagree about, and each derives it where the argument for it is written down.
    private static func drawn(_ element: VectorElement, through t: CGAffineTransform,
                              widthScale k: CGFloat) -> VectorElement? {
        var transform = t
        switch element {
        case .stroke(var stroke):
            // One `transformed(by:)` for the stroke and one for its lattice — channel-generic, so a
            // lasso resize or a canvas resize carries tilt and Δt and turns the azimuth with the ink.
            stroke.samples = stroke.samples.transformed(by: t)
            if var lattice = stroke.lattice {
                lattice.samples = lattice.samples.transformed(by: t)
                stroke.lattice = lattice
            }
            // The scalar `BrushStamper` actually stamps with. Guarded on `k != 1` so a pure
            // translation leaves the stored number bit-identical rather than multiplied by a 1.0 that
            // rounding might not be.
            if k != 1 { stroke.size *= k }
            // **A committed Distort composes on the left and is not re-derived** — the one line that
            // keeps a keystoned stroke editable by every later tool. `samples` above are the *image*
            // of the artist's own geometry under `distort.map`, and this affine has just moved them,
            // so the map from the artist's geometry to where the ink now is is `t · map`.
            //
            // **`restSize` is deliberately *not* scaled by `k`, and scaling it double-counts.** It is
            // the width in the artist's own space, and the whole of the scaling now lives in the map:
            // `BrushStamper` walks at `restSize` and each dab is then multiplied by
            // `localScale(at:)` of the composed map, which already carries this `k`. Multiplying here
            // as well made a 1.3× Move stamp 1.3× wide dabs on a walk that was itself 1.3× coarser —
            // MEASURED at 8.63 pt against the 6.64 pt the same map applied in one step produces, and
            // a dab count of 274 against 357, which is what
            // `testAnAffineAfterACommittedKeystoneComposesRatherThanStranding` was written to catch.
            // Untouched on the overwhelming majority of strokes, which carry no distort at all.
            if var distort = stroke.placement {
                distort.map = Homography(t) * distort.map
                stroke.placement = distort
            }
            return .stroke(stroke)
        case .fill(let fill):
            // A `CGPath` carries the whole affine, scale and rotation included, so a fill needs no
            // currency of its own. (`copy(using:)` works in single precision — a mapped coordinate is
            // right to about 1e-6 of its magnitude, not to 1e-9.)
            guard let path = fill.cgPath, let moved = path.copy(using: &transform) else { return nil }
            // **`reshaped` keeps the id and the animation group**: a nudge moves an element, it does
            // not mint a new one, and the float tracks its pieces by id. The group is the field this
            // arm dropped until 2026-09-06 — every lasso nudge and canvas resize silently un-tagged a
            // fill, which stopped travelling with its group at the first Move (KEYFRAMES.md §3.4).
            // The paint carries its colour field through the same affine as the path.
            return .fill(fill.reshaped(to: moved, paint: fill.paint.transformed(by: t)))
        case .image, .text, .video, .stream:
            // The kinds whose placement is a stored pose or four ordered corners. Each caller answers
            // for them itself, because the currency differs — see the header.
            return nil
        }
    }

    /// **Whether a homography would leave this element behind** — the predicate
    /// `CanvasManager.distortUnavailableReason` asks before it lets a Distort corner move at all, and
    /// the exact complement of the two kinds `posing(_:through:)`'s projective case answers nil for.
    ///
    /// A placed image and a video are a rectangle of pixels drawn through a `LayerTransform` plus a
    /// stored shape — six numbers and a mirror bit, where a homography needs eight. Composing one
    /// into that placement and reading it back out, which is what `placed(_:through:)` does for every
    /// affine, has nothing to read the projective row into. A stroke, a fill and a text box each
    /// survive one; see the three arms.
    ///
    /// **Asked of the element rather than baked into the map's return value**, because the refusal
    /// has to reach the artist *before* the gesture: the caption under the mode picker is what says
    /// so, and a nil that only appeared once a corner had been dragged would be the silent refusal
    /// CLAUDE.md's own section is about.
    static func refusesDistort(_ element: VectorElement) -> Bool {
        switch element {
        case .stroke, .fill, .text: return false
        case .image, .video, .stream: return true
        }
    }

    /// Whether `mapping(_:throughSimilarity:)` would actually **carry** this element, or silently
    /// hand back the one it was given.
    ///
    /// **The nil that `mapping` swallows is a partial resize.** `drawn(_:through:widthScale:)`
    /// returns nil for a `.fill` whose archived `pathData` will not unarchive, and `mapping`'s
    /// `?? element` then keeps the element **unmapped** — which is right for a lasso nudge (one
    /// stubborn fill stays put; the artist can see it and try again) and is data corruption for a
    /// canvas resize, where that fill is left at coordinates the rest of the document no longer uses.
    /// CANVAS_RESIZE.md §5 rule 11 refuses the whole operation instead, and this is the predicate
    /// `CanvasManager.planResize(to:mode:)` asks before it writes anything.
    ///
    /// **A decode, not a render, and only one kind can fail it.** `.stroke` is a point array and one
    /// scalar; `.text` is four corners and a point size; `.image` is a `LayerTransform` — none of the
    /// three decodes anything on this path, and an `.image` whose `UIImage` has no `cgImage` is not a
    /// failure *here* either: this map moves its transform and never touches its pixels, and both
    /// raster primitives draw through `UIImage.draw(in:)`, which needs no `cgImage`. (CANVAS_RESIZE.md
    /// §2 lists `image.cgImage == nil` among the resize's failure modes; on the shipped code it is
    /// not one, and refusing a resize for it would decline a document nothing else declines.)
    /// `.fill` is the whole of it, and it fails exactly when `NSKeyedUnarchiver` cannot read the
    /// path — a damaged file, or an archive that failed at birth, which `VectorFillElement.init`'s
    /// `?? Data()` can produce.
    ///
    /// The map itself is not a parameter because it cannot change the answer: `CGPath.copy(using:)`
    /// succeeds for every invertible affine once there is a path to copy, and a resize's map always
    /// is one (`k > 0`). The unarchive is deterministic, so an element this admits is one the
    /// mutation pass will carry.
    nonisolated static func canBeMapped(_ element: VectorElement) -> Bool {
        switch element {
        // `.video` joins the three that decode nothing on this path: it is a `LayerTransform`, four
        // more numbers and a file name, and the map moves the numbers without ever opening the file.
        case .stroke, .text, .image, .video, .stream: return true
        case .fill(let fill): return fill.cgPath != nil
        }
    }

    /// A frozen ordered display list and the bounded region changed by one live eraser update.
    struct EraserPreview {
        let elements: [VectorElement]
        let rewriting: Set<UUID>
        let damage: CGRect
    }

    /// What a Mode 2 drag has established about one stroke so far, carried by the caller across
    /// touch samples and merged into by `cutPreviewElements` — both halves in the stroke's own domain.
    ///
    /// **Two lists rather than one**, because the stub rule reads a different span from the cut.
    /// `cuts` is where the gesture has crossed the centreline; `touched` is where it has met the
    /// ink at all, which is wider by the stroke's half-width and grows on samples that cut nothing.
    /// A piece the cut leaves is a stub when `touched` covers it whole (`VectorEraser.isTouchedThroughout`),
    /// and a graze that cut nothing can be what closes that cover.
    struct CutPreviewProgress: Equatable {
        var cuts: [ClosedRange<CGFloat>] = []
        var touched: [ClosedRange<CGFloat>] = []
    }

    func cutPreviewElements(alongPath samples: StrokeSamples, brush: Brush, size: CGFloat,
                            accumulating accumulated: inout [UUID: CutPreviewProgress]) -> EraserPreview? {
        lock.lock()
        defer { lock.unlock() }
        guard !samples.isEmpty, _elements.contains(where: { $0.stroke != nil }) else { return nil }
        guard let sweep = VectorEraser.Sweep(samples: samples, brush: brush, size: size) else {
            return nil
        }
        let candidates = strokeCandidates(near: sweep.bounds)
        guard !candidates.isEmpty else { return nil }
        let domainEnd: (VectorStroke) -> CGFloat = { CGFloat(Swift.max($0.samples.count - 1, 0)) }
        var changedStrokes: [VectorStroke] = []
        var reach: CGFloat = 0
        for index in candidates.sorted() {
            guard let stroke = _elements[index].stroke, stroke.composite == .paint else { continue }
            let increment = Self.effectiveCuts(VectorEraser.cutRanges(in: stroke.samples, sweep: sweep),
                                               in: stroke.samples)
            var progress = accumulated[stroke.id] ?? CutPreviewProgress()
            let old = progress
            progress.cuts = StrokeGeometry.mergedCuts(progress.cuts + increment,
                                                       clampedTo: 0...domainEnd(stroke))
            progress.touched = StrokeGeometry.mergedCuts(
                progress.touched + VectorEraser.touchedSpans(in: stroke.samples, brush: stroke.brush,
                                                             size: stroke.size, sweep: sweep),
                clampedTo: 0...domainEnd(stroke))
            guard progress != old else { continue }
            accumulated[stroke.id] = progress
            changedStrokes.append(stroke)
            reach = max(reach, StrokeGeometry.stampRadius(forPressure: 1, brush: stroke.brush,
                                                          size: stroke.size))
        }
        guard !changedStrokes.isEmpty else { return nil }
        let changedIDs = Set(accumulated.compactMap { $0.value.cuts.isEmpty ? nil : $0.key })
        var result: [VectorElement] = []
        result.reserveCapacity(_elements.count)
        for element in _elements {
            guard let stroke = element.stroke, changedIDs.contains(stroke.id),
                  let progress = accumulated[stroke.id], !progress.cuts.isEmpty else {
                result.append(element)
                continue
            }
            let pieces = Self.cutPieces(of: stroke, cuts: progress.cuts, touched: progress.touched)
            result.append(contentsOf: pieces.map(VectorElement.stroke))
        }
        let damage = sweep.bounds.insetBy(dx: -reach, dy: -reach).integral
            .intersection(CGRect(origin: .zero, size: self.size))
        guard !damage.isNull, !damage.isEmpty else { return nil }
        return EraserPreview(elements: result, rewriting: changedIDs, damage: damage)
    }

    func wholeStrokePreviewElements(alongPath samples: StrokeSamples, brush: Brush, size: CGFloat,
                                    accumulating doomed: inout Set<UUID>) -> EraserPreview? {
        lock.lock()
        defer { lock.unlock() }
        guard !samples.isEmpty, _elements.contains(where: { $0.stroke != nil }) else { return nil }
        guard let sweep = VectorEraser.Sweep(samples: samples, brush: brush,
                                             size: size) else { return nil }
        let newlyDoomed = touchedStrokeIndices(by: sweep).reduce(into: [UUID]()) { ids, index in
            let element = _elements[index]
            if element.stroke?.composite == .paint, doomed.insert(element.id).inserted { ids.append(element.id) }
        }
        guard !newlyDoomed.isEmpty else { return nil }
        let rewriting = doomed
        let old = _elements.filter { rewriting.contains($0.id) }
        let result = _elements.filter { !doomed.contains($0.id) }
        let damage = Self.canvasDamage(of: old, size: self.size)
        guard !damage.isNull, !damage.isEmpty else { return nil }
        return EraserPreview(elements: result, rewriting: rewriting, damage: damage)
    }

    /// Mode 3: **every** stroke whose centreline passes under the eraser's footprint loses the span
    /// between its own neighbouring crossings. Caller must hold `lock`. Returns the ids under the tip
    /// alongside the outcome, so the driver can suppress them next sample; passing every id on the
    /// layer in `suppressing` makes this a pure, non-mutating query.
    ///
    /// One footprint, many victims, is the owner's ruling of 2026-08-18 — *"the eraser brush size
    /// should be the radius around which everything is erased… if I erase the section where two lines
    /// intersect, it should erase both of them"*. It was one victim until then, chosen as the nearest
    /// centreline, and the size only gated reachability.
    ///
    /// **Assumption, stated because the owner has not been asked yet**: a stroke is taken when its
    /// *centreline* passes under the footprint, not merely when its ink does. That makes the circle the
    /// user sees exactly the rule, at the cost of a thick line being left alone when the eraser clips
    /// only its edge.
    ///
    /// Every victim is bracketed against the **pristine** display list and the splices applied
    /// afterwards, in descending index. Two lines that cross each other and are both taken in one tap
    /// must each see the other's original geometry, or whichever went second would compute its bracket
    /// against a stroke that no longer crosses it and be deleted whole.
    ///
    /// **Returns the damage as well**, so the callers can declare a rectangle instead of
    /// `.everything` — TODO (41). The old side comes from measured bounds of what the victims last
    /// painted. Each To Cross fragment retains its parent's dab lattice and seed and selects a narrower
    /// visible range, so its emitted dabs stay inside that measured footprint. Fresh ids are seeded
    /// with their own measured bounds for subsequent edits. An unmeasured departing victim still
    /// makes this edit conservative with `.everything` damage.
    private func cutToIntersection(sweep: VectorEraser.Sweep, near hitPoint: CGPoint,
                                   suppressing: Set<UUID>)
        -> (outcome: VectorEraser.CutOutcome, underTip: Set<UUID>, damage: Damage) {
        let candidates = strokeCandidates(near: sweep.bounds)
        guard !candidates.isEmpty else { return (.missed, [], .everything) }

        // Everything the eraser came down on: every candidate whose centreline the footprint actually
        // reaches (a near miss cuts nothing).
        var victims: [(index: Int, stroke: VectorStroke, parameter: CGFloat)] = []
        var underTip: Set<UUID> = []
        for elementIndex in candidates.sorted() {
            guard let stroke = _elements[elementIndex].stroke, stroke.composite == .paint,
                  !stroke.samples.isEmpty else { continue }
            guard let hit = StrokeGeometry.closestPoint(onPolyline: stroke.samples, to: hitPoint),
                  sweep.contains(hit.point) else { continue }
            underTip.insert(stroke.id)
            guard !suppressing.contains(stroke.id) else { continue }
            victims.append((elementIndex, stroke, hit.parameter))
        }
        guard !underTip.isEmpty else { return (.missed, [], .everything) }
        // Past this point the tip *is* over ink, so every remaining exit says `.unchanged` rather than
        // `.missed` — the driver must stay latched until the finger leaves those strokes.
        guard !victims.isEmpty else { return (.unchanged, underTip, .everything) }

        // INFERRED, not measured: this is the one place the change costs more per touch sample. Each
        // victim runs the same per-stroke work the single target used to — a spatial-index query and
        // an O(segments × segments) intersection test against each neighbour — so a wide eraser over
        // n strokes is n times the old cost. The index bounds `others` per victim and n is the number
        // of centrelines inside one nib, so it is small in practice; if a drag ever stutters in a
        // dense drawing, this loop is where to look first.
        var splices: [(index: Int, pieces: [VectorElement])] = []
        for victim in victims {
            // Everything that could cross it, with a width-aware tolerance per pair: lines whose ink
            // visibly touches read as crossed even when the centrelines miss.
            let targetReach = StrokeGeometry.stampRadius(forPressure: 1, brush: victim.stroke.brush,
                                                         size: victim.stroke.size)
            guard let targetBounds = StrokeGeometry.bounds(of: victim.stroke.samples,
                                                           padding: targetReach) else { continue }
            var others: [(points: [CGPoint], tolerance: CGFloat)] = []
            for elementIndex in strokeCandidates(near: targetBounds).sorted()
            where elementIndex != victim.index {
                guard let other = _elements[elementIndex].stroke, other.composite == .paint,
                      other.samples.count > 1 else { continue }
                let reach = StrokeGeometry.stampRadius(forPressure: 1, brush: other.brush, size: other.size)
                others.append((other.samples.map(\.point), targetReach + reach))
            }

            let cuts = Self.effectiveCuts(VectorEraser.cutToIntersection(in: victim.stroke.samples,
                                                                         at: victim.parameter,
                                                                         others: others, footprint: sweep),
                                          in: victim.stroke.samples)
            guard !cuts.isEmpty else { continue }

            var pieces: [VectorElement] = []
            for run in StrokeGeometry.splitStrokeRuns(victim.stroke.samples, removing: cuts) {
                let stroke = Self.piece(of: victim.stroke, samples: run.samples,
                                        parameters: run.parameters)
                pieces.append(.stroke(stroke))

                // The fragment has a new id. The canvas lock remains held through the splice and
                // invalidation, so the fresh ID cannot be observed before its element is in the list.
                measurePaintedBounds(of: stroke)
            }
            splices.append((victim.index, pieces))
        }
        guard !splices.isEmpty else { return (.unchanged, underTip, .everything) }

        // The ids about to stop existing, and what they last put on the canvas. Taken *before* the
        // splice, because afterwards the list no longer holds them. **A victim no render has walked
        // yet is measured here** rather than widening the cut to `.everything`: this runs once per
        // touch sample, and one unmeasured stroke used to make the rest of a To Cross drag unbounded
        // — the live window gave up and the whole layer re-rendered under the pen (owner, Nov 18).
        let replaced = splices.compactMap { _elements[$0.index].stroke }
        for stroke in replaced { measurePaintedBounds(of: stroke) }
        let damage = regionDamage(replacing: replaced)

        // Descending, so an earlier splice cannot invalidate a later index.
        for splice in splices.sorted(by: { $0.index > $1.index }) {
            if let replaced = _elements[splice.index].stroke { underTip.remove(replaced.id) }
            for piece in splice.pieces { if let stroke = piece.stroke { underTip.insert(stroke.id) } }
            _elements.replaceSubrange(splice.index...splice.index, with: splice.pieces)
        }
        // The old ids are gone; forget their promises. Fresh piece bounds were installed while the
        // canvas lock still hid their IDs, and unknown pieces made this mutation `.everything` above.
        forgetPaintedBounds(replaced.map(\.id))
        return (.cut, underTip, damage)
    }

    /// `cuts` reduced to what actually removes something, so a graze that merely touches a stroke's
    /// geometry doesn't churn it (rebuild with a fresh id and re-rolled dab pattern) without deleting
    /// anything. Ranges are merged/clamped to the run's domain first; then zero-width ranges are
    /// dropped, since on a multi-sample run they only arise from a repeated sample or boundary graze. A
    /// single-sample run is exempt — its whole domain *is* `0...0`, and removing that is how a lone dab
    /// gets erased.
    private static func effectiveCuts(_ cuts: [ClosedRange<CGFloat>],
                                      in samples: some SampleRun) -> [ClosedRange<CGFloat>] {
        guard !samples.isEmpty else { return [] }
        let domainEnd = CGFloat(samples.count - 1)
        let merged = StrokeGeometry.mergedCuts(cuts, clampedTo: 0...domainEnd)
        guard samples.count > 1 else { return merged }
        return merged.filter { $0.upperBound - $0.lowerBound > StrokeGeometry.epsilon }
    }

    /// A universal To Cross gesture can query every visible drawing on every
    /// sample. Hold recently used grids together, never all visited drawings.
    /// Budget eviction and replacement only release references, never acquire
    /// another canvas's lock. Queries retain their own index while using it.
    private nonisolated final class StrokeWindow: @unchecked Sendable {
        static let shared = StrokeWindow()
        private let lock = NSLock()
        private typealias Grid = (index: StrokeSpatialIndex, entry: MemoryBudget.Entry, bytes: Int)
        private var held: [Grid] = []
        private var total = 0
        // Also bound the work under this lock when grids are tiny.
        private let maxEntries = 32

        func keep(_ index: StrokeSpatialIndex, bytes: Int, limit: Int) {
            let charge = MemoryBudget.shared.entry(VectorCanvas.strokeIndexName, nextUse: .unlikely,
                                                    comesBack: .rebuild(ms: 0)) { [weak index] in
                if let index { StrokeWindow.shared.drop(index) }
            }
            var retired: [Grid] = []
            lock.lock()
            while !held.isEmpty, total + bytes > limit || held.count >= maxEntries {
                let old = held.removeFirst()
                total -= old.bytes
                retired.append(old)
            }
            held.append((index, charge, bytes))
            total += bytes
            charge.update(bytes: bytes)
            lock.unlock()
            withExtendedLifetime(retired) {}
        }

        func touch(_ index: StrokeSpatialIndex) {
            lock.lock()
            defer { lock.unlock() }
            guard held.last?.index !== index, let i = held.lastIndex(where: { $0.index === index }) else { return }
            let grid = held.remove(at: i)
            held.append(grid)
            grid.entry.touch()
        }

        func drop(_ index: StrokeSpatialIndex) {
            lock.lock()
            guard let i = held.firstIndex(where: { $0.index === index }) else { lock.unlock(); return }
            let old = held.remove(at: i)
            total -= old.bytes
            lock.unlock()
            withExtendedLifetime(old) {}
        }
    }

    /// Count cold lookups, including any that run without a table.
    private(set) var strokeIndexMisses = 0
    static let strokeIndexName = "vector stroke grid"

    /// Residency on this drawing, independent of what the shared budget charged.
    var strokeIndexBytes: Int {
        lock.lock(); defer { lock.unlock() }
        return cachedIndex?.storageBytes ?? 0
    }

    /// Caller holds this canvas's lock. A table is optional: take only spare memory, at most
    /// the shared window, and walk the same cell ranges directly if the drawing needs more.
    /// How many cells a drawing's lines cross depends on their length, not their number.
    /// One cell membership can require a ref, a stamp, a bucket and dictionary space.
    /// Reserve for that sparse case, then keep only the cost of the actual buffers.
    private func makeStrokeIndex() -> StrokeSpatialIndex? {
        let budget = MemoryBudget.shared
        strokeIndexMisses += 1
        let sparseCellBytes = 192
        let window = budget.totalBytes / 64
        let limit = min(window, budget.freeBytes)
        var room = limit / sparseCellBytes
        guard room > 0, let grant = budget.admitFromFree(limit) else { return nil }
        let index = StrokeSpatialIndex()
        for (i, element) in _elements.enumerated() {
            guard let stroke = element.stroke else { continue }
            guard index.insertLine(stroke.samples.positions, elementIndex: i, room: &room) else { return nil }
        }
        let bytes = index.storageBytes
        guard bytes > 0, bytes <= limit else { return nil }
        grant.release()
        StrokeWindow.shared.keep(index, bytes: bytes, limit: window)
        cachedIndex = index
        return index
    }

    private func strokeCandidates(near rect: CGRect) -> Set<Int> {
        let cached = cachedIndex
        if let cached { StrokeWindow.shared.touch(cached) }
        if let index = cached ?? makeStrokeIndex() {
            return Set(index.segments(near: rect).map(\.elementIndex))
        }
        let grid = StrokeSpatialIndex()
        var candidates = Set<Int>()
        for (i, element) in _elements.enumerated() {
            if let stroke = element.stroke, grid.visitsCells(stroke.samples.positions, near: rect) {
                candidates.insert(i)
            }
        }
        return candidates
    }

    // MARK: - Hit testing

    /// The **topmost** paint stroke whose ink covers `point`, or nil for a tap on bare canvas. Erasers,
    /// fills and placed images are skipped.
    func topmostStroke(atCanvasPoint point: CGPoint, slop: CGFloat = VectorHitTest.fingertip) -> VectorStroke? {
        topmostElement(atCanvasPoint: point, slop: slop) { $0.stroke != nil }?.stroke
    }

    /// The **topmost** text object whose box covers `point`, or nil for a tap on bare canvas. What
    /// the text tool's placement tap asks before it makes a new box, so tapping an existing label
    /// re-opens it instead of starting a fresh one on top of it.
    ///
    /// **The box is hit, not the glyphs.** Tapping the hole in an "O" is tapping the text — an artist
    /// aims at the word, and a glyph-exact test would make a light script face nearly untappable and
    /// would need a full CoreText layout per candidate per tap. Every editor tests the box.
    ///
    /// **And it is the box through `H⁻¹`, not the box's bounding rectangle.** `TextFrame` is a layout
    /// box plus the four canvas points its corners map to; the inverse of that map sends `point` back
    /// into box-local space, where the test is `0…width × 0…height`. Containment in the *quad* is the
    /// same predicate written without the matrix — a homography maps the box onto the quad and takes
    /// straight lines to straight lines, so "inside the box" and "inside the quad" are one statement.
    /// Testing `frame.boundingBox` instead would claim the empty corners of a rotated box, and
    /// `TextHitTestLogicTests` pins exactly that difference (`TextFrame.contains(_:slop:)` is the
    /// predicate, shared with the live editor's own hit test so the two cannot disagree about where
    /// the text is).
    ///
    /// `slop` widens the target by a fingertip, measured to the quad's edges rather than to a
    /// rectangle's, so a rotated box is no harder to hit than an upright one.
    func topmostText(atCanvasPoint point: CGPoint, slop: CGFloat = VectorHitTest.fingertip,
                     posedBy poses: [UUID: PoseMap] = [:]) -> VectorTextElement? {
        topmostElement(atCanvasPoint: point, slop: slop, posedBy: poses) { $0.text != nil }?.text
    }

    /// The topmost element `accepts` whose drawn shape covers the canvas-space `point` — the one
    /// question every tap above asks, answered by `VectorHitTest` against the stored or posed list.
    ///
    private func topmostElement(atCanvasPoint point: CGPoint, slop: CGFloat,
                                posedBy poses: [UUID: PoseMap] = [:], accepting accepts: (VectorElement) -> Bool) -> VectorElement? {
        lock.lock()
        defer { lock.unlock() }
        guard !poses.isEmpty else {
            return VectorHitTest.topmost(in: _elements, at: point, slop: slop, accepting: accepts)
        }
        // Hit the same shown quads the render poses, then return the stored identity so an edit
        // cannot bake its pose.
        let shown = _elements.filter(accepts).map { Self.posed($0, by: poses[$0.id]) ?? $0 }
        guard let hit = VectorHitTest.topmost(in: shown, at: point, slop: slop) else { return nil }
        return _elements.first { $0.id == hit.id }
    }

    // MARK: - Rendering

    /// What an empty canvas renders to instead of a canvas-sized sheet of transparent pixels. Every
    /// `render()` caller draws the result into a rect it already knows (the canvas bounds, or a
    /// texture's own size), so a 1×1 stretched over that rect is pixel-for-pixel the same nothing.
    private static let transparentPixel: UIImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1),
                                format: PixelOps.transparentFormat()).image { _ in }
    }()

    /// Rasterizes all content to a canvas-native `UIImage` (cached by `version`, one slot per
    /// quality). Strokes are stamped via `BrushStamper`; images drawn with their transforms; then the
    /// content walk produces the image directly.
    ///
    /// `quality` changes only how a *stroke* is put down — see `RenderQuality`. The isolation rules
    /// that make an eraser correct are identical for both.
    func render(quality: RenderQuality = .full) -> UIImage? {
        // A refused bitmap is not an empty drawing. Only planRender's
        // genuinely empty list produces the shared transparent pixel.
        guard let image = rasterize(quality: quality) else { return nil }
        // **After the unlock, never inside it.** `VectorRenderCache` may evict *other* canvases,
        // which takes their locks; doing that while holding this one is the only way this pair could
        // deadlock, and the ordering rule that prevents it is written down there.
        VectorRenderCache.noteRendered(self)
        return image
    }

    /// `render(quality:)`, but **only while this canvas is still at `version`** — nil the moment the
    /// artist has moved on.
    ///
    /// This is what lets a bake share the display path's rasterize instead of doubling it, and it is
    /// the reason `Frozen` below carries a live reference alongside its frozen values. The two paths
    /// that want a vector cel's pixels at pen-up are `StrokeCanvasView.refreshDisplay` and the
    /// compositor's snapshot; both memoize into `cachedImage`, so today's synchronous ordering makes
    /// the second a cache read. Freezing the *values* and rendering them somewhere else would give a
    /// correct picture and stamp every dab of the cel a second time — the pessimisation this method
    /// exists to refuse. When the version has moved, the caller falls back to the values it froze,
    /// which is the whole atomicity guarantee and is the rare branch rather than the hot one.
    ///
    /// **The image is of `version` whether or not the canvas is still there when the walk ends**, and
    /// that is the guarantee rather than a weakening of one: the inputs are read in one `lock`
    /// acquisition (`planRender`), so nothing this returns is a mixture of two versions. Nil means
    /// the canvas had *already* moved on when the request arrived — the cheap answer a superseded
    /// request wants. A canvas that moves on *during* the walk still gets its picture back, and only
    /// the memo is refused (`install`); `StrokeCanvasView.finishVectorRender` tests staleness again
    /// on the main thread before it shows anything, and `Frozen` wants exactly this image.
    func render(quality: RenderQuality, ifStillAtVersion version: Int) -> UIImage? {
        render(quality: quality, requiring: .display(version))
    }

    enum RenderRequirement {
        case display(Int)
        /// The host's separate stream window owns any reference-only pixel changes.
        case document(Int)
    }

    func render(quality: RenderQuality, requiring revision: RenderRequirement) -> UIImage? {
        guard let image = rasterize(quality: quality, requiring: revision) else { return nil }
        VectorRenderCache.noteRendered(self)   // outside the lock — see `render(quality:)`
        return image
    }

    /// **The same picture at fewer pixels** — `resolution` in raster pixels per canvas point, clamped
    /// to native. The walk is the walk: same elements, same order, same isolation, same dab centres
    /// and radii *in points*. Only the raster they land in is smaller, which is what
    /// `renderLocalContent` spends it on (`UIGraphicsImageRendererFormat.scale`).
    ///
    /// **Why this exists at all: a consumer that is going to draw the answer into a small buffer was
    /// paying for the canvas twice.** A cel thumbnail is a 480-point box; on the owner's 6000×6000
    /// document `render(quality:)` handed it a 36-megapixel image, which it then resampled down —
    /// and that resample is **MEASURED at 34.1–35.1 ms, flat in stroke count**, on the main thread,
    /// 400 ms after every stroke and every undo (PERFORMANCE.md §11.11c). Nothing about a 480-point thumbnail wants a
    /// 6000-point intermediate: the other three tiers a flatten draws are `UIImage`s that resample as
    /// they are drawn, and the vector tier is the only one that is a *drawing* and can therefore
    /// simply be drawn smaller.
    ///
    /// **It never reads a canvas-sized picture, and that is the rule the whole thing turns on.**
    /// `cachedImage`, `incrementalBase` and `regionBase` are all canvas-sized, so drawing any of them
    /// down is exactly the resample this method exists to remove: a warm native memo is not a cheaper
    /// answer here, it is the expensive one. It reads and writes `reducedRender` instead — the same
    /// memo-plus-two-bases at its own resolution — so a thumbnail after a stroke costs the stroke and
    /// a thumbnail after an undo costs the rectangle, exactly as the native render has since TODO
    /// (41).
    ///
    /// **A slot of its own was measured into existence rather than designed in.** The first version
    /// of this kept no state and walked the whole visible list every time, on the argument that a
    /// canvas-sized base is not worth resampling. That is right about the *base* and wrong about the
    /// consequence: MEASURED in Release at **1.40 ms** for the owner's four strokes on a 6000²
    /// canvas and **59.2 ms** for a thousand strokes on a 2048×1024 one, against 3.5 ms for the
    /// resample it replaced — a 17x regression in Release and 50x in Debug, on a document the owner
    /// plausibly has. PERFORMANCE.md §11.11c
    /// carries both tables, and the second one is why this is not "walk it small".
    func render(quality: RenderQuality = .full, resolution: CGFloat) -> UIImage? {
        // No clamp here: `rasterize` holds the one, so that this method, `planRender`, `walk` and
        // `install` cannot come to disagree about whether a request is native. A `resolution` of 1 or
        // more arrives at exactly what `render(quality:)` does.
        //
        // `rasterize` answers nil for a version that has moved, and there is none to have moved here,
        // or for a bitmap the host refused — the same guard `render(quality:)` documents.
        guard let image = rasterize(quality: quality, requestedResolution: resolution) else { return nil }
        // **After the unlock**, and for `render(quality:)`'s reason. It is told because this *does*
        // memoize now: a slot is ~0.9 MiB and a document of 300-1000 cels would otherwise accumulate
        // one per cel with nothing to evict them.
        VectorRenderCache.noteRendered(self)
        return image
    }

    /// `render(quality:resolution:)`, but **only while this canvas is still at `version`** — see
    /// `render(quality:ifStillAtVersion:)`, whose contract this shares in full.
    func render(quality: RenderQuality, resolution: CGFloat, ifStillAtVersion version: Int) -> UIImage? {
        guard let image = rasterize(quality: quality, requestedResolution: resolution,
                                    requiring: .display(version)) else { return nil }
        VectorRenderCache.noteRendered(self)   // outside the lock — see `render(quality:resolution:)`
        return image
    }

    /// What `render(quality:)` would hand back **without rasterizing anything** — the question
    /// `StrokeCanvasView.refreshDisplay` has to ask before it decides whether to block.
    ///
    /// Three answers rather than an optional, because "there is nothing to draw" and "there is
    /// something to draw and it is not rendered yet" are different instructions to a display: the
    /// first is free and final, the second is a dispatch. `.ready` also covers the empty canvas's
    /// shared 1×1, which `render()` returns without memoizing — see there.
    enum CachedRender {
        /// Nothing to draw, decided without touching a pixel.
        case empty(version: Int)
        /// The memoized render at `version`.
        case ready(UIImage, version: Int)
        /// Non-empty, not memoized: rasterizing is the only way to get `version`'s pixels.
        case needsRasterize(version: Int)

        /// What goes in a display's base slot for the two answers that have one now — nil for an
        /// empty canvas, which is an intentional empty display rather than a pending render.
        var image: UIImage? {
            if case .ready(let image, _) = self { return image }
            return nil
        }

        var version: Int {
            switch self {
            case .empty(let version), .ready(_, let version), .needsRasterize(let version):
                return version
            }
        }
    }

    func cachedRender(quality: RenderQuality = .full) -> CachedRender {
        lock.lock()
        guard !_elements.isEmpty else { lock.unlock(); return .empty(version: version) }
        let memo = quality == .full ? cachedImage : cachedPreviewImage
        let answer: CachedRender = memo.map { .ready($0, version: version) }
            ?? .needsRasterize(version: version)
        lock.unlock()
        // A memo read is a use, and `VectorRenderCache` evicts by use order — without this a cel the
        // artist keeps coming back to would age out behind cels rendered once and never looked at
        // again. Outside the lock, for `render(quality:)`'s reason, though this one takes no other
        // canvas's lock.
        if memo != nil { VectorRenderCache.noteUsed(self) }
        return answer
    }

    /// One canvas's render inputs, read under a **single** lock acquisition — what a `LeafSnapshot`
    /// carries so a composite can rasterize a vector tier off the main actor without the artist's
    /// next dab tearing the frame.
    ///
    /// **Reading the version and the elements under two acquisitions is the defect this type
    /// closes**: the key would then name a version the pixels are not.
    ///
    /// `RenderPlan` is the same idea turned inward — the render path's own inputs, read the same way
    /// so the same walk can run with the lock released. The two are deliberately separate types:
    /// this one is what a *caller* holds so it can rebuild the picture on a canvas nobody else can
    /// reach, and that one is what *this* canvas's own render carries, incremental bases included.
    struct Frozen {
        /// The canvas these values came from, so `render` can share its memo while it is still at
        /// `version` — see `VectorCanvas.render(quality:ifStillAtVersion:)`. **Nil for a canvas that
        /// holds reference** (`VectorElement.isReference`): its memo is the host's picture, with the
        /// reference drawn in, and these values are the document's, without it.
        fileprivate let source: VectorCanvas?
        /// `source.version` at the instant of the read.
        let version: Int
        /// `source`'s memo at `version`, when it had one. Present is the common case at rest and the
        /// end of the story — there is nothing left to rasterize.
        ///
        /// **Weak: a frozen copy does not keep the memo from the one budget.** Held strongly, a memo the
        /// budget evicted while a bake's recipe held it freed nothing, so the admission evicted the next
        /// layer's, and the next — every layer's memo in turn, none of them freed — and the following bake
        /// walked them all again (TODO (18), MEASURED in `RapidUndoSurfaceUITests`: four evictions per bake,
        /// grants unmoved). Let go, an evicted memo is gone and this copy renders as the canvas would.
        fileprivate weak var memoized: UIImage?
        /// `memoized` while it is still these values' picture: a layer picture is repaired in place, so
        /// the memo stands only while its revision does (`LayerPicture.isCurrent`).
        fileprivate var standing: UIImage? {
            guard let memoized, LayerPicture.isCurrent(memoized) else { return nil }
            return memoized
        }
        /// Whether these values' picture is already made — a render that costs nothing.
        var hasStandingPicture: Bool { standing != nil }
        /// These values' picture when it is already made and shows every element (the memo the host shows), else nil —
        /// never a render. A repaired-in-place memo can be written after this answers: a reader that must have these
        /// values' pixels asks `LayerPicture.isCurrent` again after it has drawn them.
        var standingPicture: UIImage? { suppressed.isEmpty ? standing : nil }
        /// The canvas whose memo these values render through, for an answer to keep that memo while it
        /// runs (`VectorRenderCache.pinning`). Nil for a canvas that holds reference.
        var memoOwner: VectorCanvas? { source }

        // The values themselves. Copy-on-write, so freezing them is a retain rather than a copy —
        // which is the reason `Cel`'s two *class* tiers are the problem and its arrays are not.
        fileprivate let size: CGSize
        fileprivate let elements: [VectorElement]
        fileprivate let suppressed: Set<UUID>
        fileprivate var known: [UUID: CGRect] = [:]
        /// The leaf tiles these values' picture is cut into (`VectorLeafTiles`): the canvas's stamps when they are of
        /// `version`, else every tile stamped `version`. Nil for values no canvas memoizes (a stream's).
        fileprivate var leaf: (revision: VectorLeafTiles.Revision, stamps: VectorLeafTiles.Stamps)?

        var hasOnlyPaintGeometry: Bool {
            !elements.isEmpty && elements.allSatisfy { element in
                switch element {
                case .stroke, .fill: return true
                case .image, .text, .video, .stream: return false
                }
            }
        }

        /// **Where these values paint, in the canvas's own points** — what a bake asks to learn which of a
        /// frame's tiles this cel reaches (`FrameTileKeys`). The bound the live repair trusts
        /// (`inkBounds(of:known:)`): a stroke by its measured footprint or its dab walk's geometry, anything
        /// else by the footprint that proves containment; `.unknown` when one element cannot be bounded.
        var paintedExtent: PaintedExtent {
            guard !elements.isEmpty else { return .nothing }
            return VectorCanvas.inkBounds(of: elements, known: known).map(PaintedExtent.within) ?? .unknown
        }

        /// **Where these values paint differently from `older`'s**, in the canvas's own points — an exact diff
        /// of the two element lists by id, for the live pair to repair only that window (`LivePairRepair`):
        /// an element that left is bounded where it was (`older`'s footprints), one that arrived where it is,
        /// one rewritten in both. `.nothing` when the lists paint the same; `.unknown` when the change cannot
        /// be bounded: another size or suppression, a repeated id, an element `inkBounds` cannot bound, or
        /// two unchanged elements that changed places (their overlap would change with no element changed).
        func changedInk(since older: Frozen) -> PaintedExtent {
            guard size == older.size, suppressed == older.suppressed else { return .unknown }
            var before: [UUID: Int] = [:]
            before.reserveCapacity(older.elements.count)
            for (index, element) in older.elements.enumerated() where before.updateValue(index, forKey: element.id) != nil {
                return .unknown
            }
            var departed = Set(before.keys)
            var gone: [VectorElement] = [], came: [VectorElement] = []
            var lastKept = -1
            for element in elements {
                guard let index = before[element.id] else { came.append(element); continue }
                guard departed.remove(element.id) != nil else { return .unknown }
                if older.elements[index] == element {
                    guard index > lastKept else { return .unknown }
                    lastKept = index
                } else {
                    gone.append(older.elements[index])
                    came.append(element)
                }
            }
            gone += older.elements.filter { departed.contains($0.id) }
            var changed = CGRect.null
            for (list, footprints) in [(gone, older.known), (came, known)] where !list.isEmpty {
                guard let bounds = VectorCanvas.inkBounds(of: list, known: footprints) else { return .unknown }
                changed = changed.union(bounds)
            }
            return changed.isNull ? .nothing : .within(changed)
        }

        /// A held replacement reuses untouched footprints while invalidating only rewritten ink.
        /// Stream frames cross the worker boundary by value, exactly as live display freezing does.
        func replacingDisplayElements(_ replacement: [VectorElement], rewriting: Set<UUID>,
                                      referenceIDs: Set<UUID>) -> Frozen {
            let captured = replacement.compactMap { element -> VectorElement? in
                guard case .stream(var stream) = element else { return element }
                guard referenceIDs.contains(stream.id) else { return nil }
                stream.picture = StreamPicture(frame: stream.picture.frame, index: stream.picture.index)
                return .stream(stream)
            }
            var bounds = known
            for id in rewriting { bounds[id] = nil }
            return Frozen(source: nil, version: version, memoized: nil, size: size, elements: captured,
                          suppressed: suppressed, known: bounds)
        }

        /// The pixels these frozen values render to, safe to call from any thread.
        ///
        /// Three answers in the order they get cheaper to be wrong about: the memo the canvas already
        /// had, the memo it is about to have (still at `version`, so its render *is* these values and
        /// the two paths share one rasterize), and — only once the artist has moved on — a canvas
        /// built from the frozen values, which nothing else can reach and which is therefore the
        /// atomicity guarantee this whole type exists for.
        func render(quality: RenderQuality) -> UIImage? {
            if let standing { return standing }
            if let shared = source?.render(quality: quality, ifStillAtVersion: version) { return shared }
            return detached().render(quality: quality)
        }

        /// **The pixels these frozen values render to, at no more resolution than a buffer of
        /// `destination` points can show** — see `VectorCanvas.render(quality:resolution:)` for what
        /// that buys and why it declines the memo.
        ///
        /// `destination` is the rect this image is about to be *drawn into*, in the caller's own
        /// points, so the ratio against this canvas's own `size` is the stretch the draw would apply.
        /// A caller drawing 1:1 or larger passes the identity through untouched, which is every
        /// native flatten and therefore every export, every parity test and the live canvas at the
        /// resolution the artist chose.
        ///
        /// **The arithmetic lives here rather than at the call site because `size` is this type's**,
        /// and a caller computing the ratio would need it exposed — see `PixelOps.rasterizeUncached`,
        /// which knows the buffer it is filling and nothing about the canvas underneath it.
        func render(quality: RenderQuality, fittingInto destination: CGSize) -> UIImage? {
            // **A branch rather than a clamp**, and the clamp is `VectorCanvas.rasterize`'s alone —
            // spelled three times it could not be reddened by any mutation, which is the shape
            // CLAUDE.md warns about. What is decided *here* is whether `memoized` may be used, and
            // that is a real fork with a test either side of it: at native or above, the memo is the
            // answer; below it, the memo is the cost.
            //
            // **Its boundary is genuinely arbitrary and `<= 1` would be just as correct** — MEASURED
            // by mutation, which reddened nothing. At exactly native the memo *is* the native render,
            // so taking it and re-deriving it are the same picture; only the strict inequality's
            // *direction* is load-bearing, and relaxing that (to `== 1`) reddens nine tests.
            let resolution = Self.resolution(of: size, filling: destination)
            guard resolution < 1 else { return render(quality: quality) }
            // **`memoized` is deliberately skipped**, unlike `render(quality:)` above: it is a
            // canvas-sized picture, and resampling one is the cost this overload exists to remove.
            if let shared = source?.render(quality: quality, resolution: resolution,
                                           ifStillAtVersion: version) { return shared }
            return detached().render(quality: quality, resolution: resolution)
        }

        /// Draws frozen geometry directly into the caller's window. No canvas-sized intermediate.
        @discardableResult
        func draw(into cg: CGContext, frameRect: CGRect, quality: RenderQuality) -> Int? {
            guard size.width > 0, size.height > 0 else { return nil }
            if let drawn = drawLeafTiles(into: cg, frameRect: frameRect, quality: quality) { return drawn }
            cg.saveGState()
            cg.translateBy(x: frameRect.minX, y: frameRect.minY)
            cg.scaleBy(x: frameRect.width / size.width, y: frameRect.height / size.height)
            let walked = VectorCanvas.drawLocalContent(into: cg,
                elements: VectorCanvas.visible(elements, suppressing: suppressed),
                quality: quality, clippedTo: cg.boundingBoxOfClipPath, known: known)
            cg.restoreGState()
            return walked?.dabCount
        }

        var fillReferenceRecordCount: Int { elements.count }
        /// The sampled route reserves the native image before drawing any tiles.
        var fillReferenceImageBytes: Int {
            guard !elements.isEmpty else { return 0 }
            let pixels = size.width * size.height
            guard pixels.isFinite, pixels > 0, pixels < CGFloat(Int.max / 4) else { return Int.max }
            // One native RGBA image plane; sampled stages account for their own buffers.
            return Int(pixels) * 4
        }

        func fillReferenceSnapshot(excludingElement: UUID?) -> Frozen {
            guard let excludingElement else { return self }
            let retained = elements.filter { $0.id != excludingElement }
            return replacingDisplayElements(retained, rewriting: [excludingElement],
                referenceIDs: Set(retained.lazy.filter(\.isReference).map(\.id)))
        }

        /// This is only an uncommitted geometry promise. The factory must validate and draw this
        /// same snapshot's actual native image before publishing any packet made from it.
        func stageFillReference(into support: inout VectorMendSupport.Reference.Builder?, nativeSize: CGSize,
                                excludingElement: UUID?) {
            let mapping: CGAffineTransform? = size == nativeSize ? .identity : nil
            do throws(VectorMendSupport.Failure) {
                try support?.append(self, transform: mapping, excludingElement: excludingElement)
            }
            catch { support = nil }
        }

        /// Mint native support only after a successful draw on the actual pixel grid.
        func drawFillReference(into cg: CGContext, frameRect: CGRect, width: Int, height: Int,
                               excludingElement: UUID?, support: inout VectorMendSupport.Reference.Builder?,
                               sampling: ImageWarp.RasterScaleSupport? = nil,
                               maximumWorkingBytes: Int = CompositorBudget.textureBudgetBytes,
                               isCurrent: () -> Bool = { true }) -> Frozen? {
            let snapshot = fillReferenceSnapshot(excludingElement: excludingElement)
            let ctm = cg.ctm
            let destination = CGRect(x: 0, y: 0, width: width, height: height)
            let nativeContext = ctm.a == 1 && ctm.b == 0 && ctm.c == 0 && ctm.d == -1
                && ctm.tx == 0 && ctm.ty == CGFloat(height)
                && cg.boundingBoxOfClipPath == destination
            var native = nativeContext && size.width.isFinite && size.height.isFinite
                && size.width > 0 && size.height > 0
                && size.width.rounded() == size.width && size.height.rounded() == size.height
                && frameRect.size == size && frameRect.minX.rounded() == frameRect.minX
                && frameRect.minY.rounded() == frameRect.minY
            if let sampling {
                guard isCurrent(), nativeContext, sampling.sourceSize == snapshot.size,
                      sampling.destination == destination else { return nil }
                if !snapshot.elements.isEmpty {
                    // A captured document memo is borrowed. Otherwise the existing detached
                    // renderer owns one request image; filling must not install native images
                    // into every selected live canvas while their scaled pictures are consumed.
                    guard let image = snapshot.standing ?? snapshot.detached().render(quality: .full),
                          let pixels = image.cgImage,
                          image.scale == 1, image.imageOrientation == .up, image.size == snapshot.size,
                          pixels.width == Int(snapshot.size.width), pixels.height == Int(snapshot.size.height),
                          isCurrent() else { return nil }
                    cg.saveGState(); cg.interpolationQuality = .none
                    let drawn = ImageWarp.drawRaster(sourceSize: snapshot.size, destination: sampling.destination,
                        inverseTexelMap: sampling.inverseTexelMap, maximumWorkingBytes: maximumWorkingBytes,
                        isCurrent: isCurrent, source: { pixels.cropping(to: $0) }, consume: { image, rect in
                            UIImage(cgImage: image, scale: 1, orientation: .up).draw(in: rect)
                        })
                    cg.restoreGState()
                    guard drawn, isCurrent() else { return nil }
                }
                // Geometry was prepared by the private factory stage; an uncommitted image
                // route must never mint a separate lazy native recipe for this resampled grid.
                return snapshot
            } else if excludingElement != nil {
                guard snapshot.draw(into: cg, frameRect: frameRect, quality: .full) != nil else { return nil }
            } else if snapshot.source == nil, native, frameRect != destination, frameRect.contains(destination),
                      snapshot.hasOnlyCapturedStreamFrames {
                // The ordinary Fill freeze detaches stream-bearing cels. Reproduce their
                // isolated tier on the same pixel grid, retaining the existing rasterizer for
                // artwork whose sampling can depend on the full clip.
                guard snapshot.drawIsolatedFillWindow(destination, frameRect: frameRect) else { return nil }
            } else {
                guard let image = snapshot.render(quality: .full), let pixels = image.cgImage else { return nil }
                native = native && image.scale == 1 && image.imageOrientation == .up && image.size == size
                    && pixels.width == Int(size.width) && pixels.height == Int(size.height)
                image.draw(in: frameRect)
            }
            let mapping = native ? CGAffineTransform(translationX: frameRect.minX, y: frameRect.minY) : nil
            do throws(VectorMendSupport.Failure) { try support?.append(snapshot, transform: mapping) }
            catch { support = nil } // A refused certificate never discards the ordinary reference picture.
            return snapshot
        }

        private var hasOnlyCapturedStreamFrames: Bool {
            // The placeholder uses antialiased vector geometry, just like ordinary artwork.
            var hasFrame = false
            for element in elements where !suppressed.contains(element.id) {
                guard element.stream?.displayFrame != nil else { return false }
                hasFrame = true
            }
            return hasFrame
        }

        private func drawIsolatedFillWindow(_ window: CGRect, frameRect: CGRect) -> Bool {
            let renderer = UIGraphicsImageRenderer(size: window.size, format: PixelOps.transparentFormat())
            var drawn = false
            let image = renderer.image { context in
                drawn = draw(into: context.cgContext, frameRect: frameRect, quality: .full) != nil
            }
            guard drawn, let pixels = image.cgImage, image.scale == 1, image.imageOrientation == .up,
                  CGFloat(pixels.width) == window.width, CGFloat(pixels.height) == window.height else {
                return false
            }
            image.draw(in: window)
            return true
        }

        func appendFillWalls(to strokes: inout [(path: CGPath, colour: UIColor)]) {
            StrokeWallMask.appendWalls(elements: elements, suppressed: suppressed, to: &strokes)
        }

        /// How many raster pixels per canvas point a buffer of `destination` points can show. Not
        /// clamped — the caller above is the one place that decides a request may only ask for less.
        ///
        /// The `min` of the two ratios rather than either alone, so an anisotropic destination (a
        /// square thumbnail box over a 2:1 canvas) is sized by the axis that binds — the same `min`
        /// `renderSize(fitting:within:)` and `ThumbnailRenderer` already take, so the three agree by
        /// construction rather than by three authors happening to match.
        ///
        /// 1 for a degenerate size, so a zero-width canvas takes the native path it has always taken
        /// rather than a scale of zero or infinity.
        static func resolution(of size: CGSize, filling destination: CGSize) -> CGFloat {
            guard size.width > 0, size.height > 0,
                  destination.width > 0, destination.height > 0 else { return 1 }
            return min(destination.width / size.width, destination.height / size.height)
        }

        /// A canvas nobody else can reach, holding exactly these values — the atomicity guarantee
        /// this whole type exists for.
        ///
        /// Built on demand rather than at freeze time so a mint over a hundred leaves allocates
        /// nothing: it is reached only by a resolve the artist has raced.
        private func detached() -> VectorCanvas {
            let detached = VectorCanvas(size: size, elements: elements)
            // Assigned rather than passed to the initialiser because it is transient state (see
            // `suppressedElementIDs`) and the setter is the one place that knows to invalidate; on a
            // canvas nobody has rendered yet that invalidation costs a counter.
            if !suppressed.isEmpty { detached.suppressedElementIDs = suppressed }
            return detached
        }
    }

    /// Freezes this canvas's render inputs. See `Frozen`.
    ///
    /// `quality` picks which memo is looked at, so a request that will rasterize at `.preview` does
    /// not freeze a `.full` image it is never going to draw.
    ///
    /// **This is the document's picture, and it leaves reference out** (STREAM.md §2.13). Every
    /// render the document keeps — the frame bake and its store, an export, a thumbnail, an onion
    /// skin, the compositor's halves — reaches a vector cel through here, so a screen stream is in
    /// none of them and the single place that says so is this one. A canvas holding reference does
    /// not share its memo (the host's picture has the reference drawn in) and renders its values
    /// again without it; a canvas holding none is untouched, which is every canvas of every document
    /// that has no stream.
    func freeze(quality: RenderQuality) -> Frozen {
        lock.lock()
        defer { lock.unlock() }
        guard holdsStreamLocked else {
            return Frozen(source: self, version: version,
                          memoized: quality == .full ? cachedImage : cachedPreviewImage,
                          size: size, elements: _elements,
                          suppressed: _suppressedElementIDs, known: paintedBounds,
                          leaf: leafLocked(quality: quality))
        }
        return Frozen(source: nil, version: version, memoized: nil,
                      size: size, elements: _elements.withoutReference,
                      suppressed: _suppressedElementIDs, known: paintedBounds)
    }

    /// Fill references are display values (including a captured stream frame). Reuse the ordinary
    /// memo only when no stream frame must be frozen; saved-fill exclusion happens on this value.
    func freezeFillReference() -> Frozen {
        lock.lock(); defer { lock.unlock() }
        let frozen = Frozen(source: holdsStreamLocked ? nil : self, version: version,
                            memoized: holdsStreamLocked ? nil : cachedImage, size: size, elements: _elements,
                            suppressed: _suppressedElementIDs, known: paintedBounds)
        guard holdsStreamLocked else { return frozen }
        return frozen.replacingDisplayElements(_elements, rewriting: [],
            referenceIDs: Set(_elements.lazy.filter(\.isReference).map(\.id)))
    }

    /// The live display's explicit exception to reference-free freezing. Each stream frame is
    /// captured by value, so a decoder tick cannot change a recipe already drawing off-main.
    func freezeDisplay(referenceIDs: Set<UUID>,
                       replacing elements: [VectorElement]? = nil,
                       rewriting rewritten: Set<UUID>? = nil,
                       unsuppressing shownIDs: Set<UUID> = []) -> Frozen {
        lock.lock(); defer { lock.unlock() }
        let frozen = Frozen(source: nil, version: version, memoized: nil, size: size, elements: _elements,
                            suppressed: _suppressedElementIDs.subtracting(shownIDs),
                            known: paintedBounds)
        return frozen.replacingDisplayElements(elements ?? _elements,
            rewriting: rewritten ?? (elements.map { Set($0.map(\.id)) } ?? []), referenceIDs: referenceIDs)
    }

    /// **What one rasterize reads, taken under a single `lock` acquisition** — everything `walk`
    /// needs and nothing it can mutate. `Frozen`'s idea, carried to the render path's own inputs: the
    /// incremental bases and the footprint table are read here for the same reason the elements are,
    /// so that the walk is a function of values rather than of a canvas another thread is drawing on.
    private struct RenderPlan {
        let quality: RenderQuality
        let size: CGSize
        /// **Raster pixels per canvas point**, 1 for every render that is not
        /// `render(quality:resolution:)`'s. It reaches the `UIGraphicsImageRenderer` format
        /// the walk builds; nothing about the drawing itself is scaled, because the drawing is in
        /// points and the points do not move.
        let resolution: CGFloat
        /// The two fields the install has to find unchanged, alongside `version` — because the
        /// class's own design lets each of them move without bumping it (see `install`).
        let suppressed: Set<UUID>
        let elementCount: Int
        let version: Int
        /// `paintedBounds` at the instant of the read. The walk's skip test reads this and writes
        /// nothing, which is what makes two concurrent walks harmless to each other.
        let known: [UUID: CGRect]
        /// `_elements` itself — the list the picture shows once this render lands (`pictureList`).
        let elements: [VectorElement]
        /// `pictureList` at the read: the list the base picture shows, which the pixels an in-place
        /// repair replaces are a picture of (`KeptPixels.restores`).
        let shownList: [VectorElement]?
        let work: Work

        /// The three shapes a walk comes in. The choosing used to be inline in one long method;
        /// naming them is what lets it happen under the lock and the drawing happen outside it.
        enum Work {
            /// **Only the elements the artist has just added, over the picture of the ones they had
            /// before** — see `appendableBase(quality:)` for when that is the same picture. This is
            /// what takes a pen-up from O(everything on the layer) to O(the new mark).
            case append(base: UIImage, tail: [VectorElement])
            /// **The whole visible list again, clipped to what the edit touched** — TODO (41). Every
            /// element is still walked, so the isolation rules see exactly the list they would have
            /// seen; what is skipped is the *stamping* of elements whose measured footprint misses
            /// the clip, which is drawing that the clip would have thrown away anyway. That
            /// equivalence is the whole safety argument and it is structural rather than empirical.
            case repair(base: UIImage, region: CGRect, visible: [VectorElement])
            /// The whole visible list, unclipped. The suppressed elements are skipped, not removed —
            /// see `suppressedElementIDs`.
            case full(visible: [VectorElement])
            /// **No walk: pixels an earlier repair replaced, copied back** — an Undo or a Redo whose
            /// list a kept patch restores (`restoreElements`, `keptPixels`).
            case patch(base: UIImage, kept: KeptPixels)

            /// The picture this work starts from, when it starts from one.
            var base: UIImage? {
                switch self {
                case .append(let base, _), .repair(let base, _, _), .patch(let base, _): return base
                case .full: return nil
                }
            }
        }
    }

    /// What one rasterize produced and learned. The picture is the caller's answer whether or not the
    /// install below accepts it; everything else is for the install to write back.
    private struct RenderResult {
        /// The content walk's image, returned and memoized without another canvas-sized pass — nil when
        /// the walk repaired the base in place instead (`inPlace`).
        var image: UIImage?
        /// **A repair to copy into the base picture itself** — the damage, walked into a buffer of its
        /// own (`commitInPlace`). Nil for a walk that made a new picture.
        var inPlace: (picture: LayerPicture, patch: PixelPatch)?
        let measured: [UUID: CGRect]
        let dabCount: Int
        /// `.null` unless this was a repair, in which case it is the clip finally walked.
        let repairedRegion: CGRect
        let repairs: Int
        let repairsWidened: Int
        let repairsAbandoned: Int
    }

    /// What a render is: either an answer already in hand, or a walk to run with no lock held.
    private enum RenderStep {
        case memo(UIImage)
        case walk(RenderPlan)
        /// `render(quality:ifStillAtVersion:)` only — the canvas has moved on.
        case superseded
    }

    /// Step 1 of a render: decide, under `lock`, what the walk has to do. O(element count) — the
    /// append predicate's backward scan is the worst of it — and never O(canvas pixel).
    ///
    /// **A reduced-resolution request is served from `reducedRender` and never from the native trio**,
    /// which is the plan's one asymmetry. `cachedImage`, `incrementalBase` and `regionBase` are all
    /// canvas-sized, so handing one to a walk that is filling a 480-point raster means resampling 36
    /// megapixels to save stamping some dabs — the cost `render(quality:resolution:)` exists to
    /// remove. Everything past that choice is the same three-way decision for both, which is why
    /// `appendableBase` and `repairableBase` take the slot rather than being written twice.
    ///
    /// Caller must hold `lock`.
    private func planRender(quality: RenderQuality, resolution: CGFloat,
                            requiring required: RenderRequirement?) -> RenderStep {
        if let required, !matches(required) { return .superseded }
        // An empty canvas is now the steady state of a freshly added layer, and it is reached
        // eagerly: `StrokeCanvasView.vectorCanvas`'s `didSet` renders on assignment. Without this,
        // every empty vector layer would retain 16.8 MB of transparent pixels at 2048², 64 MB at
        // 4000², for nothing.
        //
        // Nothing is memoized here on purpose: there is no allocation to amortize, and caching would
        // make `hasCachedImage` report a claim on memory that was never made, so eviction would
        // spend its budget on canvases that cost nothing.
        // The 1×1 an empty canvas answers with is stretched over whatever rect the caller draws it
        // into, so it is the same nothing at any resolution — see `transparentPixel`.
        guard !_elements.isEmpty else { return .memo(Self.transparentPixel) }
        let native = resolution >= 1
        // **The slot this render's memo and bases come from** — the native trio, or the one
        // `reducedRender` holds when it is at this very resolution. Nil for a reduced request at a
        // resolution nothing has drawn yet, which is the only case that must walk the list whole.
        let slot = native ? nil : reducedRender.flatMap { $0.resolution == resolution ? $0 : nil }
        if native {
            switch quality {
            case .full: if let cachedImage { return .memo(cachedImage) }
            case .preview: if let cachedPreviewImage { return .memo(cachedPreviewImage) }
            }
        } else if quality == .full, let image = slot?.image {
            return .memo(image)
        }
        let work: RenderPlan.Work
        if native, quality == .full, let kept = pendingKept, let base = regionBase,
           base.region == kept.patch.canvasRect, _suppressedElementIDs.isEmpty,
           let shown = pictureList, Self.sameList(shown, kept.over) {
            work = .patch(base: base.image, kept: kept)
        } else if let base = appendableBase(quality: quality, in: slot, native: native) {
            work = .append(base: base.image, tail: Array(_elements[base.prefixCount...]))
        } else if let base = repairableBase(quality: quality, in: slot, native: native) {
            work = .repair(base: base.image, region: base.region,
                           visible: Self.visible(_elements, suppressing: _suppressedElementIDs))
        } else {
            work = .full(visible: Self.visible(_elements, suppressing: _suppressedElementIDs))
        }
        return .walk(RenderPlan(quality: quality, size: size, resolution: resolution,
                                suppressed: _suppressedElementIDs, elementCount: _elements.count,
                                version: version, known: paintedBounds, elements: _elements,
                                shownList: native ? pictureList : nil, work: work))
    }

    /// Step 2 of a render: **the pixels, with no lock held.** Pure — every input is a value or an
    /// immutable `UIImage`, and everything it learns comes back in the return value; the one picture
    /// it may read in place is its own base, which no other walk can be writing (`walkInFlight`).
    /// Nil when the host refused a bitmap the walk needed — see `renderLocalContent` — or when
    /// `cancelled` answered true at a checkpoint.
    ///
    /// **A native picture is repaired in place** (SCHEDULER_DESIGN.md §3.1): an append or a region
    /// repair walks only its damage, into a damage-sized patch (`inPlace`), which `commitInPlace` then
    /// copies into the base. Where the damage is more than `inPlaceShare` of the picture, or the base is
    /// not a `LayerPicture`, the walk makes a new picture over a copy of the base, as every repair did
    /// before — the rare edit the size of the canvas.
    private static func walk(_ plan: RenderPlan, cancelled: @escaping () -> Bool) -> RenderResult? {
        let quality = plan.quality
        let content: LocalContent
        var repairedRegion = CGRect.null
        var repairs = 0, widened = 0, abandoned = 0
        /// Every footprint this render measured, across however many walks it took — see the repair
        /// arm.
        var measured: [UUID: CGRect] = [:]
        /// Native `.full` pictures are layer pictures, repaired in place from here on.
        let asPicture = plan.resolution >= 1 && quality == .full

        let resolution = plan.resolution
        switch plan.work {
        case .patch(let base, let kept):
            guard let picture = inPlacePicture(base, plan) else {
                return walk(RenderPlan(quality: quality, size: plan.size, resolution: resolution, suppressed: plan.suppressed,
                                       elementCount: plan.elementCount, version: plan.version, known: plan.known,
                                       elements: plan.elements, shownList: nil, work: .full(visible: plan.elements)),
                            cancelled: cancelled)
            }
            return RenderResult(image: nil, inPlace: (picture, kept.patch), measured: [:], dabCount: 0,
                                repairedRegion: kept.patch.canvasRect, repairs: 1, repairsWidened: 0, repairsAbandoned: 0)
        case .append(let base, let tail):
            if let picture = inPlacePicture(base, plan) {
                switch appendInPlace(tail, onto: picture, plan: plan, cancelled: cancelled) {
                case .patch(let patch, let walked, _):
                    return RenderResult(image: nil, inPlace: (picture, patch), measured: walked.measured,
                                        dabCount: walked.dabCount, repairedRegion: .null,
                                        repairs: 0, repairsWidened: 0, repairsAbandoned: 0)
                case .stopped: return nil
                case .declined: break
                }
            }
            guard let appended = renderLocalContent(size: plan.size, resolution: resolution, elements: tail,
                                                    quality: quality, over: base, known: plan.known,
                                                    asPicture: asPicture, cancelled: cancelled) else { return nil }
            content = appended
            measured = content.measured
        case .repair(let base, let region, let visible):
            repairs = 1
            if let picture = inPlacePicture(base, plan) {
                switch repairInPlace(visible, onto: picture, region: region, plan: plan, cancelled: cancelled) {
                case .patch(let patch, let walked, let wasWidened):
                    return RenderResult(image: nil, inPlace: (picture, patch), measured: walked.measured,
                                        dabCount: walked.dabCount, repairedRegion: patch.canvasRect,
                                        repairs: 1, repairsWidened: wasWidened ? 1 : 0, repairsAbandoned: 0)
                case .stopped: return nil
                case .declined: break
                }
            }
            var clip = region
            // **Every walk's measurements, not just the last one's** — a footprint is true of the
            // stroke whichever walk took it, and a clipped walk measures a set the next one can
            // legitimately skip. Keeping only the final walk's would quietly forget those, which
            // costs a redraw later rather than a wrong picture, but is not what this path did.
            guard var repaired = renderLocalContent(size: plan.size, resolution: resolution,
                                                    elements: visible, quality: quality,
                                                    over: base, clippedTo: clip, known: plan.known,
                                                    asPicture: asPicture, cancelled: cancelled) else { return nil }
            measured.merge(repaired.measured) { _, new in new }
            if !repaired.escaped.isNull, let wider = Self.repairClip(clip.union(repaired.escaped),
                                                                     in: plan.size,
                                                                     resolution: resolution) {
                // **A replacement painted outside the rectangle its site declared — by a fraction of
                // a point.** MEASURED: 0.09 to 0.6 pt, on every one of them. A cut piece re-anchors
                // its dab walk (`detachedPiece`), so its dabs sit at different arc lengths along the
                // *same* centreline as its parent's and one near an end can reach a little past the
                // union of its parent's circles. That is inherent to splitting a stroke and no
                // rectangle derived from the old list can predict it.
                //
                // So widen by what actually escaped and go round once. The retry cannot escape
                // again: the pieces are measured now — the discarded walk's `measured` is handed to
                // this one as its `known`, which is what that hand-off is for — so they are inside
                // the clip by construction, and the widened clip is still exactly the region where
                // the two pictures can differ, since it is the parents' ink plus the replacements'
                // ink and nothing else.
                widened = 1
                clip = wider
                guard let widenedRepair = renderLocalContent(size: plan.size, resolution: resolution,
                                                             elements: visible, quality: quality,
                                                             over: base, clippedTo: clip,
                                                             known: plan.known.merging(measured) { _, new in new },
                                                             asPicture: asPicture, cancelled: cancelled)
                else { return nil }
                repaired = widenedRepair
                measured.merge(repaired.measured) { _, new in new }
            }
            repairedRegion = clip
            if !repaired.escaped.isNull {
                abandoned = 1
                // Slow-and-correct. `Damage.region` names this as the failure it is shaped to have:
                // a site that under-declares costs a re-walk rather than an artifact.
                guard let whole = renderLocalContent(size: plan.size, resolution: resolution,
                                                     elements: visible, quality: quality,
                                                     known: plan.known.merging(measured) { _, new in new },
                                                     asPicture: asPicture, cancelled: cancelled)
                else { return nil }
                content = whole
                measured.merge(content.measured) { _, new in new }
            } else {
                content = repaired
            }
        case .full(let visible):
            guard let whole = renderLocalContent(size: plan.size, resolution: resolution,
                                                 elements: visible, quality: quality, known: plan.known,
                                                 asPicture: asPicture, cancelled: cancelled)
            else { return nil }
            content = whole
            measured = content.measured
        }

        return RenderResult(image: content.image, measured: measured,
                            dabCount: content.dabCount, repairedRegion: repairedRegion,
                            repairs: repairs, repairsWidened: widened, repairsAbandoned: abandoned)
    }

    /// **The most of a picture an in-place repair may cover: a quarter.** Above it the walk makes a new
    /// picture over a copy of the base instead: an in-place repair holds its damage twice beside the
    /// picture (the patch it walked, and the pixels it replaces), and past a quarter that costs more
    /// memory than the copy it saves — and it is the edit the size of the canvas, which is rare.
    static let inPlaceShare = 4

    /// How long a write waits for the readers in flight before it makes a new picture instead — a
    /// window draw is ≤ 20 ms on the minimum machine; anything holding the bytes longer is not one.
    static let writeWait: TimeInterval = 0.1

    /// The picture behind `base` when this plan may repair it in place: a native `.full` picture.
    /// **What a walk of `plan` holds at its highest** (SCHEDULER.md rule 5) — one whole picture, unless
    /// the base is repaired in place, where the damage-sized patch is measured by the walk and asked then
    /// (holding nothing else of the walk's). A repair that escapes its clip draws a second picture over
    /// the first and asks past this; that is rare and is counted (`overdrafts:` `pastPeak`).
    private static func peakBytes(of plan: RenderPlan) -> Int {
        if case .full = plan.work {} else if let base = plan.work.base, inPlacePicture(base, plan) != nil { return 0 }
        let width = Int((plan.size.width * plan.resolution).rounded(.up))
        let height = Int((plan.size.height * plan.resolution).rounded(.up))
        return max(0, width) * 4 * max(0, height)
    }

    private static func inPlacePicture(_ base: UIImage, _ plan: RenderPlan) -> LayerPicture? {
        guard plan.resolution >= 1, plan.quality == .full,
              let picture = LayerPicture.of(base)?.picture else { return nil }
        return picture
    }

    /// What an in-place walk came to.
    private enum InPlaceWalk {
        /// The damage, walked: copy it in (`commitInPlace`). `widened` when it went round twice.
        case patch(PixelPatch, Walk, widened: Bool)
        /// Cancelled or refused: the render stops.
        case stopped
        /// Not repairable in place (too large, unbounded, or escaped twice): the copying path runs.
        case declined
    }

    /// **The appended tail drawn over the base's own pixels where it lands**, into a patch: the patch
    /// starts as a copy of the base there (`copy(into:)` — this walk is the picture's one writer), and
    /// the tail is drawn over it clipped to its ink. An element that paints outside the rectangle is
    /// measured doing so and the rectangle widens once, as a repair's does.
    private static func appendInPlace(_ tail: [VectorElement], onto picture: LayerPicture, plan: RenderPlan,
                                      cancelled: @escaping () -> Bool) -> InPlaceWalk {
        guard let ink = inkBounds(of: tail, known: plan.known),
              var clip = repairClip(ink, in: plan.size, resolution: 1) else { return .declined }
        for attempt in 0..<2 {
            guard let rect = picture.pixelRect(of: clip), rect.byteCount * inPlaceShare <= picture.byteCount
            else { return .declined }
            guard let patch = PixelPatch(rect: rect, scale: picture.scale) else { return .stopped }
            picture.copy(into: patch)
            var walked: Walk?
            _ = patch.draw { cg in
                cg.clip(to: clip)
                walked = drawLocalContent(into: cg, elements: tail, quality: .full, clippedTo: clip,
                                          known: plan.known, cancelled: cancelled)
                return true
            }
            guard let walked else { return .stopped }
            if walked.escaped.isNull { return .patch(patch, walked, widened: attempt > 0) }
            guard let wider = repairClip(clip.union(walked.escaped), in: plan.size, resolution: 1) else { return .declined }
            clip = wider
        }
        return .declined
    }

    /// **The region repair into a patch of its own**: the patch starts transparent — the clip cleared,
    /// as the copying repair clears it — and the visible list is walked into it from the bottom of the
    /// stack, clipped to the region, skipping what its measured footprint keeps out. Widens once on a
    /// measured escape; a second escape is the copying path's to resolve (it walks whole).
    private static func repairInPlace(_ visible: [VectorElement], onto picture: LayerPicture, region: CGRect,
                                      plan: RenderPlan, cancelled: @escaping () -> Bool) -> InPlaceWalk {
        var clip = region
        var known = plan.known
        /// Every walk's measurements, the discarded first one's included — the copying arm's rule.
        var measured: [UUID: CGRect] = [:]
        for attempt in 0..<2 {
            guard let rect = picture.pixelRect(of: clip), rect.byteCount * inPlaceShare <= picture.byteCount
            else { return .declined }
            guard let patch = PixelPatch(rect: rect, scale: picture.scale) else { return .stopped }
            var walked: Walk?
            _ = patch.draw { cg in
                cg.clip(to: clip)
                walked = drawLocalContent(into: cg, elements: visible, quality: .full, clippedTo: clip,
                                          known: known, cancelled: cancelled)
                return true
            }
            guard var walked else { return .stopped }
            measured.merge(walked.measured) { _, new in new }
            if walked.escaped.isNull {
                walked.measured = measured
                return .patch(patch, walked, widened: attempt > 0)
            }
            guard attempt == 0, let wider = repairClip(clip.union(walked.escaped), in: plan.size, resolution: 1)
            else { return .declined }
            clip = wider
            known = known.merging(walked.measured) { _, new in new }
        }
        return .declined
    }

    /// **Where a tail of new elements will paint**, or nil when one of them cannot be bounded — a
    /// stroke by its measured footprint or, unmeasured, its dab walk's geometry (`paintedBounds(of:)`,
    /// the walk without the pixels); anything else by `derivedFootprint`, which proves containment.
    private static func inkBounds(of tail: [VectorElement], known: [UUID: CGRect]) -> CGRect? {
        var union = CGRect.null
        for element in tail {
            if case .stroke(let stroke) = element {
                union = union.union(known[stroke.id] ?? paintedBounds(of: [element]))
            } else {
                guard let footprint = derivedFootprint(of: element, lowestResolution: 1) else { return nil }
                union = union.union(footprint)
            }
        }
        return union.isNull || union.isInfinite ? nil : union
    }

    /// Step 3 of a render: put the result in the caches — **only if the inputs the walk read are
    /// still the inputs**. O(1) plus the footprints the walk measured.
    ///
    /// **The gate is `render(quality:ifStillAtVersion:)`'s, extended to the remaining fields that move
    /// without moving `version`.** `elements` has a plain setter whose contract is
    /// "the caller follows with `bumpVersion()`", and until that call lands the version says nothing
    /// about the list; `suppressedElementIDs` does invalidate, but comparing it is one empty-set
    /// compare and makes the guard readable without chasing which setters bump what. Refusing costs
    /// the memo — the next render walks again — and can never install a picture of one list under
    /// another list's version, which is the only way this could draw something wrong.
    ///
    /// The statistics are recorded either way, because they are facts about a walk that happened.
    ///
    /// Caller must hold `lock`.
    private func install(_ result: RenderResult, image: UIImage, from plan: RenderPlan) {
        // Counted apart, because "this consumer never asked for a canvas-sized picture" is the
        // property `rasterizations` is now read for — see `reducedRasterizations`.
        guard plan.resolution >= 1 else {
            reducedRasterizations += 1
            lastRenderDabCount = result.dabCount
            installReduced(result, image: image, from: plan)
            // **The native caches are not touched, and that is the load-bearing half.** A reduced
            // picture is not what `cachedImage` promises, and an incremental base built from one
            // would silently serve a native render a picture at a twelfth of its resolution.
            return
        }
        countWalkLocked(result, plan)
        guard version == plan.version, _elements.count == plan.elementCount,
              _suppressedElementIDs == plan.suppressed else { return }
        for (id, rect) in result.measured { paintedBounds[id] = rect }
        switch plan.quality {
        case .full:
            memoizeLocked(image, plan: plan, footprints: plan.known.merging(result.measured) { _, new in new })
            stampNewPictureLocked(image, plan: plan)
        case .preview:
            cachedPreviewImage = image
        }
    }

    /// The facts a native walk established, recorded whether or not its picture is installed. Caller
    /// must hold `lock`.
    private func countWalkLocked(_ result: RenderResult, _ plan: RenderPlan) {
        rasterizations += 1
        Self.countRasterization()
        regionRepairs += result.repairs
        regionRepairsWidened += result.repairsWidened
        regionRepairsAbandoned += result.repairsAbandoned
        if case .patch = plan.work { keptRestores += 1 }
        lastRenderDabCount = result.dabCount
        if !result.repairedRegion.isNull { lastRepairedRegion = result.repairedRegion }
    }

    /// **An in-place repair, copied in** — the third step of a render that repaired its base
    /// (`RenderResult.inPlace`).
    ///
    /// With the picture to itself (`LayerPicture.exclusively`: the readers in flight finish first, new
    /// ones wait), the pixels the patch replaces are kept, the patch is written, and — under `lock`,
    /// for the bookkeeping alone — the write is accepted or rolled back:
    ///
    /// - **the canvas is still at the plan's version**: the picture is the memo, as any render's is;
    /// - **it moved on meanwhile**: the picture still stands for what the bases say, because the write
    ///   changed only the patch's rectangle — a region base widens by it, an append base moves its
    ///   prefix past the tail it drew — and it is handed back as the plan's picture, an intermediate
    ///   frame (`DeferredVectorRender.landing`);
    /// - **it moved on to a memo of this very picture** (an Undo of the append being drawn, which takes
    ///   the base as it stood): the picture is spoken for as it was, so the write is undone from the
    ///   kept pixels and nil is answered.
    ///
    /// The kept pixels then go with the step: they make the picture of the new list a picture of the old
    /// one again (`keptPixels`), so that list's Undo copies them back instead of walking. `lock` is held
    /// for pointer swaps only; the copies are made with the picture held, never the canvas.
    private func commitInPlace(_ result: RenderResult, plan: RenderPlan, picture: LayerPicture,
                               patch: PixelPatch) -> UIImage? {
        guard let replaced = PixelPatch(rect: patch.rect, scale: picture.scale) else { return nil }
        var answer: UIImage?
        var keptBytes: Int?
        let wrote = picture.exclusively(timeout: Self.writeWait) {
            picture.copy(into: replaced)
            picture.write(patch)
            lock.lock()
            defer { lock.unlock() }
            let shownFootprints = pictureFootprints
            guard let image = acceptInPlaceLocked(result, plan: plan, picture: picture, patch: patch) else {
                picture.write(replaced)
                return
            }
            answer = image
            if case .patch(_, let used) = plan.work { keptPixels.removeAll { $0.patch === used.patch } }
            if let shown = plan.shownList, plan.suppressed.isEmpty {
                keptBytes = keepLocked(KeptPixels(patch: replaced, restores: shown, over: plan.elements,
                                                  footprints: shownFootprints),
                                       pictureBytes: picture.byteCount)
            }
        }
        if let keptBytes { keptBudgetEntry().update(bytes: keptBytes) }
        if wrote { return answer }
        // Something held the bytes past `writeWait`: a new picture, the base with the patch over it.
        guard let base = plan.work.base, let copy = LayerPicture.draw(size: plan.size, { _ in
            base.draw(at: .zero)
            // Copied, not composited: a patch's transparent pixels are ink taken away.
            UIImage(cgImage: patch.cgImage, scale: picture.scale, orientation: .up)
                .draw(in: patch.canvasRect, blendMode: .copy, alpha: 1)
            return true
        }) else { return nil }
        let image = copy.image
        lock.lock()
        install(result, image: image, from: plan)
        lock.unlock()
        return image
    }

    /// The bookkeeping of an in-place write — see `commitInPlace`. The picture's new wrapper, or nil to
    /// roll the write back. Caller must hold `lock` and the picture (`exclusively`).
    private func acceptInPlaceLocked(_ result: RenderResult, plan: RenderPlan, picture: LayerPicture,
                                     patch: PixelPatch) -> UIImage? {
        let current = version == plan.version && _elements.count == plan.elementCount
            && _suppressedElementIDs == plan.suppressed
        countWalkLocked(result, plan)
        if !current, Self.wraps(cachedImage, picture) { return nil }
        let image = picture.revise()
        stampRepairLocked(image, picture: picture, patch: patch.rect, plan: plan)
        inPlaceWrites += 1
        lastInPlaceRect = patch.canvasRect
        pictureList = plan.suppressed.isEmpty ? plan.elements : nil
        // A copy-back brings the restored list's promises with its pixels; a walk brings what it measured.
        if case .patch(_, let used) = plan.work {
            pictureFootprints = used.footprints
        } else {
            pictureFootprints = plan.known.merging(result.measured) { _, new in new }
        }
        if current {
            if case .patch(_, let used) = plan.work {
                paintedBounds = used.footprints
            } else {
                for (id, rect) in result.measured { paintedBounds[id] = rect }
            }
            cachedImage = image
            if plan.suppressed.isEmpty {
                incrementalBase = (image, plan.elementCount)
                appendedSinceBase = 0
            } else {
                dropIncrementalBase()
            }
            regionBase = nil
            return image
        }
        if let base = regionBase, Self.wraps(base.image, picture) {
            regionBase = (image, base.region.union(patch.canvasRect))
        }
        if let base = incrementalBase, Self.wraps(base.image, picture) {
            if case .append(_, let tail) = plan.work, base.prefixCount + tail.count == plan.elementCount,
               appendedSinceBase >= tail.count {
                incrementalBase = (image, plan.elementCount)
                appendedSinceBase -= tail.count
            } else {
                dropIncrementalBase()
            }
        }
        return image
    }

    /// The budget's handle on this canvas's kept patches, made on first use.
    private func keptBudgetEntry() -> MemoryBudget.Entry {
        lock.lock()
        defer { lock.unlock() }
        if let keptEntry { return keptEntry }
        let entry = MemoryBudget.shared.entry("vector undo pixels", nextUse: .unlikely,
                                                comesBack: .rebuild(ms: VectorRenderCache.rebuildMs), charged: false) { [weak self] in
            self?.dropKeptPixels()
        }
        keptEntry = entry
        return entry
    }

    /// `install`'s reduced half — the same three writes into `reducedRender` behind the same gate.
    /// Caller must hold `lock`.
    ///
    /// **The gate is not an optimisation here either**: a picture of one display list installed under
    /// another list's version is a thumbnail showing ink the artist has already undone, and the
    /// timeline is where they would see it.
    ///
    /// `.preview` is not memoized at a reduced resolution and nothing asks for it — a thumbnail is
    /// `.full` and so is the onion skin. A `.preview` reduced walk therefore costs a full walk every
    /// time, which is honest rather than surprising: the slot holds one picture and giving it a
    /// second quality would double a cel's thumbnail memory for a caller that does not exist.
    private func installReduced(_ result: RenderResult, image: UIImage, from plan: RenderPlan) {
        guard plan.quality == .full else { return }
        guard version == plan.version, _elements.count == plan.elementCount,
              _suppressedElementIDs == plan.suppressed else { return }
        // **Written from a reduced walk as well as a native one, and that is correct rather than
        // convenient**: `CGContextDabTarget.lastGroupBounds` is accumulated from the dabs' geometry
        // in *points*, before any clip or device transform is consulted, so a footprint measured at
        // a twelfth of the resolution is the same rectangle a native walk would have measured. It is
        // also what lets a reduced repair skip anything at all on a cel the display has not walked.
        for (id, rect) in result.measured { paintedBounds[id] = rect }
        var slot = reducedRender.flatMap { $0.resolution == plan.resolution ? $0 : nil }
            ?? ReducedRender(resolution: plan.resolution)
        slot.image = image
        if plan.suppressed.isEmpty {
            // One object, exactly as the native trio holds one — see `install`'s note on why the
            // base and the memo being the same image is what makes it free.
            slot.incrementalBase = (image, plan.elementCount)
            slot.appendedSinceBase = 0
        } else {
            slot.incrementalBase = nil
            slot.appendedSinceBase = 0
        }
        slot.regionBase = nil
        reducedRender = slot
    }

    /// Plan, walk and install — the whole of a render, with the pixels outside `lock`. Returns nil
    /// when `required` names a version the canvas has already left, when the bitmap was refused, or
    /// when the job asking was cancelled (`JobContext.current`) — its walk stops at the next element.
    ///
    /// **One native walk at a time per canvas, and no lock across it** (`walkInFlight`): a request
    /// meeting a walk in flight joins it — waits, then finds the memo it installed — unless it is of a
    /// higher class, in which case it cancels that walk and walks itself; the cancelled caller then
    /// joins it. So two threads asking for one picture still stamp it once, and an answer never waits
    /// behind a bake's walk of the same cel. The caller's class is its job's, or its memory lane's
    /// outside a job (the bake's worker).
    ///
    /// Reduced-resolution work takes no turn: `planRender` and `installReduced` read and update the
    /// matching reduced slot under `lock`, its pictures are its own, and the version, element-count and
    /// suppression checks still fence installation.
    private func rasterize(quality: RenderQuality, requestedResolution: CGFloat = 1,
                           requiring required: RenderRequirement? = nil) -> UIImage? {
        // **The one clamp: a request may only ask for *less*.** `RenderRequest.renderSize(fitting:within:)`'
        // rule and for its reason — rendering above native invents no detail and costs more than the
        // native render it replaces. It is here rather than at the three entry points above because
        // `planRender`, `walk` and `install` each branch on `resolution >= 1` and one of them
        // disagreeing with another is not a slow picture but a wrong one: `walk` would fill a
        // four-times-native raster and `install` would memoize it as `cachedImage`.
        let resolution = min(requestedResolution, 1)
        // A cheap look before the turn, so a superseded request still costs one `lock` acquisition
        // and no wait — the property `startVectorRender`'s doc comment depends on for a fast drag.
        // The plan below re-asks under the lock that matters; this is an optimisation, not the test.
        if let required {
            lock.lock()
            let moved = !matches(required)
            lock.unlock()
            if moved { return nil }
        }
        let job = JobContext.current
        let stopped: () -> Bool = { job?.token.isCancelled ?? false }
        guard resolution >= 1 else {
            lock.lock()
            let step = planRender(quality: quality, resolution: resolution, requiring: required)
            lock.unlock()
            switch step {
            case .superseded: return nil
            case .memo(let image): return image
            case .walk(let plan):
                return MemoryBudget.shared.withPeak(Self.peakBytes(of: plan)) { admitted -> UIImage? in
                    guard admitted, let result = Self.walk(plan, cancelled: stopped), let image = result.image
                    else { return nil }
                    lock.lock()
                    install(result, image: image, from: plan)
                    lock.unlock()
                    return image
                }
            }
        }
        let jobClass = JobClass.current
        while true {
            guard let turn = enterWalk(as: jobClass, stopped: stopped) else { return nil }
            lock.lock()
            let step = planRender(quality: quality, resolution: resolution, requiring: required)
            let leaf: LeafStamps? = if case .walk(let plan) = step { leafTilesLocked(for: plan) } else { nil }
            lock.unlock()
            let answer: UIImage?
            switch step {
            case .superseded:
                answer = nil
            case .memo(let image):
                answer = image
            case .walk(let plan):
                // SCHEDULER.md rule 5: the walk's peak is asked once, before it holds anything, and the
                // picture it installs has landed when it returns (`MemoryBudget.withPeak`).
                answer = MemoryBudget.shared.withPeak(Self.peakBytes(of: plan)) { admitted -> UIImage? in
                    guard admitted else { return nil }
                    // **A revision is walked once** (VIEWPORT_RENDER §2.3): its tiles, kept on disk when the memo
                    // was let go, come back as a decode.
                    if let leaf, let assembled = assembleFromLeafTiles(leaf, plan: plan) { return assembled }
                    Self.notePairWalkStarting()
                    guard let result = Self.walk(plan, cancelled: { turn.isCancelled || stopped() })
                    else { return nil }
                    if let repair = result.inPlace {
                        return commitInPlace(result, plan: plan, picture: repair.picture, patch: repair.patch)
                    } else if let image = result.image {
                        lock.lock()
                        install(result, image: image, from: plan)
                        lock.unlock()
                        return image
                    }
                    return nil
                }
            }
            leaveWalk(turn)
            // Pre-empted by a higher class: join the walk that took over, then find its memo.
            if answer == nil, turn.isCancelled, !stopped() { continue }
            return answer
        }
    }

    /// **Takes this canvas's native walk turn** — see `rasterize`. Waits (never on main in practice: a
    /// main-thread caller is answered from the memo) for the walk in flight, cancelling it first when
    /// `jobClass` outranks it. Nil when the caller's own job is cancelled while it waits.
    private func enterWalk(as jobClass: JobClass, stopped: () -> Bool) -> CancelToken? {
        walkGate.lock()
        defer { walkGate.unlock() }
        walkWaiters[jobClass, default: 0] += 1
        defer { walkWaiters[jobClass, default: 1] -= 1 }
        // A waiter that outranks this one goes first, or the walk it cancelled would take the turn back.
        while walkInFlight != nil || walkWaiters.contains(where: { $0.key < jobClass && $0.value > 0 }) {
            if let walk = walkInFlight, jobClass < walk.jobClass, !walk.token.isCancelled {
                walk.token.cancel()
                walksPreempted += 1
            }
            if stopped() { return nil }
            walkGate.wait(until: Date().addingTimeInterval(0.02))
        }
        let token = CancelToken()
        walkInFlight = (token, jobClass)
        return token
    }

    private func leaveWalk(_ token: CancelToken) {
        walkGate.lock()
        if walkInFlight?.token === token { walkInFlight = nil }
        walkGate.broadcast()
        walkGate.unlock()
    }

    /// Called with `lock` held, including when the render plan actually captures its inputs.
    private func matches(_ requirement: RenderRequirement) -> Bool {
        switch requirement {
        case .display(let expected): version == expected
        case .document(let expected): documentVersion == expected
        }
    }

    /// **The picture this render may repair in place, and the rectangle to repair** — nil when it
    /// must walk the list whole. `appendableBase(quality:)`'s counterpart for the edits that are
    /// not appends.
    ///
    /// There is deliberately no equivalent of `appendPreservesTheWalk` here, and its absence is the
    /// point. That predicate exists because cutting the list in two can change how a *paint run* is
    /// isolated, so the two halves stop composing. A region render does not cut the list at all: it
    /// walks every element, in order, with the same run scan, and merely declines to stamp the ones
    /// whose ink cannot reach the clip. Under a clip, drawing an element outside it and skipping it
    /// are the same operation — so there is no case to exclude, including a run of non-`.normal`
    /// strokes straddling the rectangle's edge.
    ///
    /// As with append, only full-quality pictures with nothing suppressed are reusable bases.
    ///
    /// Caller must hold `lock`.
    /// **`native` picks which trio is asked, and everything below it is identical for both.** The
    /// conditions are properties of the *display list*, not of the raster, so a
    /// reduced repair is legitimate exactly where a native one is — which is why this takes the slot
    /// rather than growing a second copy of the predicate. `slot` is nil for a native render and for
    /// a reduced one at a resolution nothing has drawn yet; both mean "no base".
    private func repairableBase(quality: RenderQuality, in slot: ReducedRender?,
                                native: Bool) -> (image: UIImage, region: CGRect)? {
        guard let base = native ? regionBase : slot?.regionBase else { return nil }
        guard quality == .full,
              _suppressedElementIDs.isEmpty || (native && regionBaseSuppression == _suppressedElementIDs),
              !base.region.isNull, !base.region.isEmpty else { return nil }
        guard let clip = Self.repairClip(base.region, in: size,
                                         resolution: native ? 1 : (slot?.resolution ?? 1)) else { return nil }
        return (base.image, clip)
    }

    /// `rect` conditioned into a usable clip, or nil when repairing it is not worth it.
    ///
    /// **Snapped out to whole raster pixels, for `CGContextDabTarget.endStrokeGroup`'s measured
    /// reason**: a clip on a fractional rectangle is antialiased, so the outermost row of the repair
    /// would land at partial coverage — MEASURED there at alpha 193 where 255 was drawn, which is ink
    /// lost at a seam rather than a rounding difference. Rounded *out*, so the clip still contains
    /// everything the caller declared.
    ///
    /// **A repair that covers the canvas is a full walk with extra bookkeeping**, and saying so is
    /// the honest half of this feature's guarantee: cost scales with the area touched, not with
    /// nothing. A lasso dragged the width of the canvas has a canvas-sized rectangle and pays for
    /// it, and taking the slow path outright is cheaper than taking it through a clip and a skip
    /// test that rejects nothing.
    private static func repairClip(_ rect: CGRect, in size: CGSize, resolution: CGFloat) -> CGRect? {
        // **Whole *device* pixels, which at the native resolution is `rect.integral` and below it is
        // not.** The rule the paragraph above states is about the raster: a clip that falls between
        // pixels is antialiased, and here that lands on the boundary of a `clear` cutting through the
        // standing base — so the outermost row would be part-cleared and part-redrawn, which is ink
        // lost at a seam rather than a rounding difference. One device pixel is `1 / resolution`
        // points, so snapping outward to a multiple of that is the same statement in the coordinates
        // that actually matter, and it reduces to `.integral` exactly when `resolution` is 1.
        let step = resolution >= 1 ? 1 : 1 / resolution
        let minX = (rect.minX / step).rounded(.down) * step
        let minY = (rect.minY / step).rounded(.down) * step
        let clip = CGRect(x: minX, y: minY,
                          width: (rect.maxX / step).rounded(.up) * step - minX,
                          height: (rect.maxY / step).rounded(.up) * step - minY)
        guard clip.width > 0, clip.height > 0,
              clip.width * clip.height < size.width * size.height else { return nil }
        return clip
    }

    /// **The picture this render may append to, or nil when it must walk the list whole.**
    ///
    /// This is the correctness half of the incremental append and the reason the whole thing is
    /// worth doing carefully: the display list is **not associative**, so drawing the new elements
    /// over the standing picture is not always the same picture as re-walking, and taking the fast
    /// path where it is not would corrupt the artwork silently. Every condition below is a case
    /// where it *is* provably the same, and everything else falls back.
    ///
    /// - `.full` only. `.preview` strokes one `CGPath` per stroke instead of stamping dabs
    ///   (`strokePolyline`), has its own memo, and is not on the pen-up path this exists for.
    /// - **Nothing suppressed**, so `prefixCount` counts the same elements the base was drawn from.
    ///
    /// Suppression is also checked when `install` takes a base, keeping each owner's contract local.
    ///
    /// and then `appendPreservesTheWalk(after:)`, which is the interesting one.
    ///
    /// Caller must hold `lock`.
    /// `native` picks which trio is asked — see `repairableBase(quality:in:native:)`, which says why
    /// one predicate serves both.
    private func appendableBase(quality: RenderQuality, in slot: ReducedRender?,
                                native: Bool) -> (image: UIImage, prefixCount: Int)? {
        guard let base = native ? incrementalBase : slot?.incrementalBase,
              let appended = native ? appendedSinceBase : slot?.appendedSinceBase else { return nil }
        guard quality == .full, _suppressedElementIDs.isEmpty,
              base.prefixCount < _elements.count,
              base.prefixCount + appended == _elements.count,
              appendPreservesTheWalk(after: base.prefixCount) else { return nil }
        return base
    }

    /// **Whether drawing `_elements[prefixCount...]` over a picture of `_elements[0..<prefixCount]`
    /// gives the same pixels as walking the whole list.**
    ///
    /// `renderLocalContent`'s walk looks at exactly one thing outside the element it is drawing: the
    /// **paint run**, a maximal stretch of consecutive `.paint` strokes, which is wrapped in a single
    /// transparency layer when any stroke in it carries a non-`.normal` blend mode (rule 2 there).
    /// That is the only coupling between an element and its neighbours, so it is the only thing that
    /// can be broken by cutting the list in two — and it breaks in **both** directions:
    ///
    /// * an appended paint stroke joins the run the prefix ends with, so if that merged run needs
    ///   isolating, the re-walk puts the prefix's own strokes *inside* a transparency layer with it
    ///   while the base has them already flattened. Different pictures.
    /// * and it breaks even when the *prefix* is innocent, because a single non-`.normal` stroke
    ///   anywhere in the merged run isolates the whole of it, the earlier strokes included.
    ///
    /// So an appended paint stroke is safe exactly when the whole merged run is `.normal` —
    /// source-over, which is associative, which is `renderLocalContent`'s own rule 2. The five brushes
    /// the app ships with are all `.normal`, so this is the answer very nearly always — but **not by
    /// construction**, and this comment claimed otherwise until the brush editor shipped: `stroke.blendMode`
    /// is a per-brush setting an artist can change, so the check is load-bearing rather than a formality.
    ///
    /// **An appended element that is *not* a paint stroke needs no condition at all, and that
    /// includes the eraser.** A fill, image, video, text object or `.erase` stroke *ends* a paint
    /// run rather than joining one (rule 1), so the prefix's last run is closed — its transparency
    /// layer composited down — before the new element is drawn, in the full walk exactly as in the
    /// base. `.erase` then composites `destinationOut` against the accumulated context (rule 3), and
    /// the accumulated context is the base, byte for byte:
    /// `IncrementalAppendLogicTests.testAnAppendedEraserOverAnIsolatedRunIsByteIdentical` is that
    /// claim run rather than argued.
    ///
    /// Cost is O(the merged run), not O(n): the backward scan stops at the first element that is not
    /// a `.paint` stroke. On a cel that is nothing but paint strokes it *is* O(n) — one enum
    /// discriminant and one blend-mode compare per element, against the 3.16 µs a dab the walk it
    /// replaces would spend (PERFORMANCE.md §11.2).
    ///
    /// Caller must hold `lock`.
    private func appendPreservesTheWalk(after prefixCount: Int) -> Bool {
        Self.splitPreservesTheWalk(_elements, after: prefixCount)
    }

    /// **Whether one display list drawn in two halves gives the same pixels as walking it whole** —
    /// the question above, asked of a list nobody has to own.
    ///
    /// A merge of two vector cels asks it backwards from an append: it *has* the two halves and wants
    /// to know whether concatenating them draws the same picture as compositing their two renders
    /// (`CanvasManager.vectorMergeIsExact`). That is the same cut at the same index, so it is the same
    /// predicate — spelled once, over the elements, rather than derived a second time from the
    /// compositing rules and left to drift out of step with `renderLocalContent`.
    ///
    /// **Conservative in one direction and it is worth naming.** When the prefix ends in something
    /// that is *not* a paint stroke — a fill, an image, a text object, an eraser — the run at the seam
    /// begins at `prefixCount` either way, so a non-`.normal` stroke in the tail's leading run is
    /// harmless; the forward scan rejects it all the same. A caller told "no" there loses a fast path
    /// or falls back to pixels, which is the safe direction, and tightening it would change the
    /// incremental append this predicate also answers for.
    static func splitPreservesTheWalk(_ elements: [VectorElement], after prefixCount: Int) -> Bool {
        guard prefixCount > 0, prefixCount < elements.count else { return false }
        // Nothing but a `.paint` stroke at the head of the tail can join the prefix's last run.
        guard Self.paintStroke(at: prefixCount, in: elements) != nil else { return true }
        var index = prefixCount
        while let stroke = Self.paintStroke(at: index, in: elements) {
            if stroke.brush.stroke.blendMode != .normal { return false }
            index += 1
        }
        index = prefixCount - 1
        while index >= 0, let stroke = Self.paintStroke(at: index, in: elements) {
            if stroke.brush.stroke.blendMode != .normal { return false }
            index -= 1
        }
        return true
    }

    /// `_elements` minus the suppressed ones. A free identity return when nothing is suppressed,
    /// which is every render outside a text edit or a lasso move.
    private static func visible(_ elements: [VectorElement], suppressing ids: Set<UUID>) -> [VectorElement] {
        ids.isEmpty ? elements : elements.filter { !ids.contains($0.id) }
    }

    /// **Only** the elements named by `ids`, drawn through the same walk and the same isolation rules
    /// the whole layer uses, in canvas space — the picture a lasso move's floating piece shows while
    /// the artist drags it, exactly complementary to what `render()` shows with the same ids
    /// suppressed.
    ///
    /// Nil when nothing matches or the required native render refuses. A valid isolated piece,
    /// including eraser-only geometry, returns an image even when all its pixels are transparent.
    ///
    /// **A float of nothing but eraser marks legitimately renders blank, and that is not a failure.**
    /// A punch has no ink of its own — it lowers the alpha of what is beneath it *in the same display
    /// list* (rule 3 above) — so drawn alone into a transparent bitmap it draws nothing. The hole it
    /// makes reappears where it lands, when the move bakes. Nothing here or in
    /// `CanvasManager.beginVectorLassoMove` may read a blank image as "the lasso caught nothing".
    ///
    /// **Deliberately not memoized**, for `render()`'s own stated reason: it is called once per latch,
    /// and caching it would make `hasCachedImage` report a claim on memory the canvas is not making,
    /// so eviction would spend its budget on an image nothing is holding.
    /// **`posedBy` is the pose each id is *shown* through**, empty for an ordinary cel and non-empty
    /// only while a float has been lifted from a cel a transform channel is carrying (KEYFRAMES.md
    /// stage 5). The float's own geometry is stored at rest like everything else — `applyToVectorFloat`
    /// writes `rest · P·D·P⁻¹` so that the layer's *own* render, which poses what it draws, lands the
    /// piece where the artist dropped it. This bitmap bypasses that render, so it has to apply the same
    /// pose itself or the latched piece would be drawn at the rest position while the hole it came out
    /// of is at the posed one.
    func renderIsolated(ids: Set<UUID>, posedBy: [UUID: PoseMap] = [:]) -> UIImage? {
        // A walk into a picture of its own, read under one `lock` acquisition and drawn outside it.
        lock.lock()
        var isolated = _elements.filter { ids.contains($0.id) }
        if !posedBy.isEmpty {
            isolated = isolated.map { element in
                guard let pose = posedBy[element.id], !pose.isIdentity else { return element }
                return Self.posing(element, through: pose) ?? element
            }
        }
        guard !isolated.isEmpty else { lock.unlock(); return nil }
        rasterizations += 1
        Self.countRasterization()
        let size = size
        let contentVersionAtPlan = contentVersion
        lock.unlock()

        guard let walked = Self.renderLocalContent(size: size, elements: isolated) else { return nil }
        lock.lock()
        lastRenderDabCount = walked.dabCount
        // **A footprint measured through a pose is not a footprint of the stored geometry**, so only
        // an unposed walk may write the table. Every other caller of `renderLocalContent` measures
        // the elements exactly as the list holds them and writes what it learned; this one can be
        // asked for a piece as a transform channel *shows* it, and an entry taken there would let a
        // later region repair skip a stroke by a rectangle that is not where the stroke is. The
        // version gate is `install`'s, for `install`'s reason.
        if posedBy.isEmpty, contentVersion == contentVersionAtPlan {
            for (id, rect) in walked.measured { paintedBounds[id] = rect }
        }
        lock.unlock()

        return walked.image
    }

    // MARK: - A live stream's window (STREAM.md §5.3, TODO (97))

    /// **The rectangle a live stream frame is presented in** — the element's footprint on this
    /// canvas, integral and clamped to the canvas, in canonical canvas coordinates. Through `posedBy` when the Move box shows
    /// the element posed rather than where it is stored. Nil for an id that is not a stream on this
    /// canvas, or one whose rectangle is entirely off the canvas.
    func streamWindow(id: UUID, posedBy: PoseMap? = nil) -> CGRect? {
        lock.lock()
        defer { lock.unlock() }
        guard let element = _elements.first(where: { $0.id == id }),
              let stream = Self.posed(element, by: posedBy)?.stream else { return nil }
        return Self.window(of: stream, in: size)
    }

    /// Every visible moving reference has a front window at its current placement. A later
    /// eraser can make that front transparent over the native base, so it needs the exact base.
    func streamFramesAreCovered(by presentedWindows: [UUID: CGRect]) -> Bool {
        guard !presentedWindows.isEmpty else { return false }
        lock.lock(); defer { lock.unlock() }
        var coveredStream = false
        var erasedAbove = false
        for element in _elements.reversed() where !_suppressedElementIDs.contains(element.id) {
            if element.stroke?.composite == .erase { erasedAbove = true }
            guard let stream = element.stream, !stream.isFrozen,
                  let window = Self.window(of: stream, in: size) else { continue }
            guard !erasedAbove, presentedWindows[stream.id] == window else { return false }
            coveredStream = true
        }
        return coveredStream
    }

    /// **Draws one stream element's window into `cg`, the caller's own context** — the pixels
    /// `render()` would put in `streamWindow(id:)`, produced by the same walk with the same rules
    /// (z-order, erasers, blend runs) and *without* a canvas-sized renderer. That is the whole of
    /// TODO (97)'s fix at the engine: a frame used to be presented by invalidating the memo and
    /// re-rasterizing the canvas, so every frame was a canvas-sized allocation, a canvas-sized blit
    /// and a canvas-sized image handed to the render server, thirty times a second.
    ///
    /// The walk is clipped to the element's **quad**, not its bounding box, so the surface this
    /// lands on composites over the layer's own picture without drawing any ink twice: inside the
    /// quad the frame is opaque and covers the base; outside it the surface stays transparent and
    /// the base shows through. The memo is not touched — the window is a *display* of the element's
    /// current `displayFrame` and the ink around it, not a picture the canvas keeps.
    ///
    /// `cg` is a UIKit context (flipped, current) whose origin is the window's own top-left corner;
    /// `WindowSurfaceView` makes one over an `IOSurface`. `isolating` is the Move box's case — the
    /// lifted ids alone, posed as the float shows them — and takes the float's list exactly as
    /// `renderIsolated` does. Returns the window drawn, so the caller can tell a surface sized for a
    /// different rectangle to try again, or nil when the id is not a stream here.
    @discardableResult
    func drawStreamWindow(id: UUID, into cg: CGContext, isolating ids: Set<UUID>? = nil,
                          posedBy: [UUID: PoseMap] = [:]) -> CGRect? {
        lock.lock()
        let listed: [VectorElement]
        let known: [UUID: CGRect]
        if let ids {
            listed = _elements.filter { ids.contains($0.id) }.compactMap { Self.posed($0, by: posedBy[$0.id]) }
            // A footprint measured on the stored geometry says nothing about a posed one — the same
            // refusal `renderIsolated` makes, and the list is the lifted ids alone anyway.
            known = [:]
        } else {
            listed = _elements.filter { !_suppressedElementIDs.contains($0.id) }
            known = paintedBounds
        }
        guard let stream = listed.first(where: { $0.id == id })?.stream,
              let window = Self.window(of: stream, in: size) else { lock.unlock(); return nil }
        streamWindowDraws += 1
        lock.unlock()

        cg.saveGState()
        cg.translateBy(x: -window.minX, y: -window.minY)
        cg.clip(to: window)
        cg.addPath(Self.quad(of: stream))
        cg.clip()
        cg.clear(window)
        let walked = Self.drawLocalContent(into: cg, elements: listed, quality: .full,
                                  clippedTo: window, known: known)
        cg.restoreGState()
        return walked == nil ? nil : window
    }

    // MARK: - A live element edit's window (TODO (173))

    /// **The rectangle of this canvas that a held edit shows in place of the canvas's own picture**
    /// — where the display list `newValue` draws differently from the standing one, which is
    /// `restoreDamage`'s answer for the same swap, read without making the swap. The whole canvas
    /// when the damage cannot be bounded (a derivation it has no footprint for); empty when no pixel differs.
    ///
    /// **Integral, and rounded out**, for `repairClip`'s measured reason: a clip that falls between
    /// pixels is antialiased, so the window's outermost row would be part-cleared and part-drawn.
    ///
    /// Measurement reads stored geometry only, including each placed source's immutable size.
    /// Pixel admission belongs to the actual draw and cannot turn measurement into a refusal.
    ///
    /// A hold is told the ids it may rewrite exactly as `restoreElements(_:changedInk:rewriting:)` is,
    /// and for the same reason: an element standing under its own id keeps its measured footprint,
    /// which is a promise it has not changed.
    func editWindow(replacingWith newValue: [VectorElement], rewriting rewritten: Set<UUID>) -> CGRect {
        lock.lock()
        defer { lock.unlock() }
        let change = replacement(by: newValue, rewriting: rewritten)
        let damage = restoreDamage(to: newValue, departed: change.departed, rewrites: change.rewrites,
                                   changedInk: nil)
        let whole = CGRect(origin: .zero, size: size)
        guard case .region(let rect) = damage else { return whole }
        if rect.isNull { return .zero }
        return Self.repairClip(rect, in: size, resolution: 1)?.intersection(whole) ?? whole
    }

    /// **Draws `elements` into `window` of `cg` — the picture a held edit shows over the base, which
    /// has its hole there.** The pixels `render()` would put in `window` if the canvas held
    /// `elements`, produced by the same walk (z-order, erasers, blend runs) and *without* a
    /// canvas-sized renderer: the display of a live edit is a window the size of the edit, drawn into
    /// a persistent surface (`WindowSurfaceView`), so a slider's tick allocates and hands Core
    /// Animation nothing new — the canvas's own picture, memo and version are not touched, which is
    /// also why a tick is not a document change.
    ///
    /// `rewritten` are the ids whose content is not what the standing list holds under them: their
    /// measured footprints are the old content's, so they are never used to skip one.
    ///
    /// `cg` is a UIKit context (flipped, current) whose origin is the window's own top-left corner,
    /// as `drawStreamWindow` takes one. Returns the window drawn, for `present`'s check that the
    /// surface it drew into is the one the window was read for.
    @discardableResult
    func drawEditWindow(of elements: [VectorElement], in window: CGRect, into cg: CGContext,
                        rewriting rewritten: Set<UUID>) -> CGRect? {
        lock.lock()
        var known = paintedBounds
        let suppressed = _suppressedElementIDs
        lock.unlock()
        for id in rewritten { known[id] = nil }
        let listed = suppressed.isEmpty ? elements : elements.filter { !suppressed.contains($0.id) }

        cg.saveGState()
        cg.translateBy(x: -window.minX, y: -window.minY)
        cg.clip(to: window)
        cg.clear(window)
        let walked = Self.drawLocalContent(into: cg, elements: listed, quality: .full,
                                           clippedTo: window, known: known)
        cg.restoreGState()
        return walked == nil ? nil : window
    }

    /// `element` as `pose` shows it, or as stored when there is no pose to apply. Nil where
    /// `posing` is — a placed rectangle under a projective map — so a Distort float of a stream has
    /// no window and keeps the picture it was lifted with, rather than a live one at the wrong place.
    private static func posed(_ element: VectorElement, by pose: PoseMap?) -> VectorElement? {
        guard let pose, !pose.isIdentity else { return element }
        return posing(element, through: pose)
    }

    /// The integral, canvas-clamped footprint a stream is presented in. Nil when nothing of it is
    /// on the canvas.
    private static func window(of stream: VectorStreamElement, in size: CGSize) -> CGRect? {
        let footprint = placedFootprint(of: stream, slack: 1)
        guard !footprint.isNull else { return nil }
        let window = footprint.integral.intersection(CGRect(origin: .zero, size: size))
        return window.isEmpty ? nil : window
    }

    /// The ordered content stamped at the requested raster resolution.
    /// Strokes stamp straight into this renderer's own context via `CGContextDabTarget` rather than a
    /// throwaway `RasterLayerTexture`, avoiding an extra canvas-sized `CGContext`+`CGImage` per
    /// invalidation.
    ///
    /// **`static`, and taking `known` rather than reading `paintedBounds`, is what lets this run with
    /// no lock held.** It is the O(canvas-pixel) half of a render and it touches no shared mutable
    /// state at all: every input is a value (or an immutable `UIImage`), and the two things the walk
    /// used to write back — the footprints it measured and the dab count — come out in the return
    /// value for the caller to install under the lock. See `lock` for why the pixels must not be
    /// under it.
    ///
    /// **The isolation-group rule.** Strokes can be interleaved with fills, images and erasers, so
    /// blend-mode isolation is scoped explicitly:
    ///
    /// 1. A *paint run* is a maximal stretch of consecutive `.paint` stroke elements; any fill, image,
    ///    or `.erase` stroke ends it.
    /// 2. If any stroke in a run has a non-`.normal` blend mode, the whole run is wrapped in one
    ///    transparency layer so its strokes blend against each other but not what's beneath them. An
    ///    all-`.normal` run opens no layer — source-over is associative, so drawing straight into the
    ///    context is identical, and it's the common case.
    /// 3. An `.erase` stroke is never inside *this* transparency layer: it lowers the alpha of
    ///    everything accumulated beneath it, and punching inside the paint run's group would only eat
    ///    that group's own pixels. It does open one of its own — BRUSH.md §2.11's stroke group, where
    ///    its dabs accumulate removal *coverage* which is then punched out against the context in a
    ///    single `.destinationOut` composite. That is the same distinction one level down: a punch
    ///    inside a group eats the group, so the group is coverage and the punch is the merge.
    ///
    /// `insertionIndex(forKind:in:)` keeps fills/images ahead of strokes, so ordinary content has
    /// exactly one paint run. `quality` doesn't reach this logic — only `Self.draw(stroke:…)` branches
    /// on it — since the isolation rules must hold for a preview too.
    ///
    /// **`elements` is a parameter rather than `_elements` filtered in here, and that is deliberate.**
    /// Two callers want different subsets — the display wants everything except what is suppressed,
    /// a lasso move's floating piece wants only the suppressed ones — and giving the second its own
    /// renderer would fork the three rules above, so that the float and the layer it was lifted out
    /// of could come to disagree about isolation. One walk, two lists.
    ///
    /// **`over` is the standing picture the walk starts from** — non-nil only on the incremental
    /// append, where `elements` is the newly added tail rather than the whole list. It is drawn 1:1
    /// into this renderer's own context before the walk, so the walk lands on exactly the pixels it
    /// would have accumulated by drawing the prefix itself. Which appends may do this is
    /// `appendPreservesTheWalk(after:)`, not this method: one walk, and it does not know or care how
    /// its context got its first pixels.
    ///
    /// **`clippedTo` is the region repair** — TODO (41). Non-nil only from `repairableBase`, where
    /// `base` is a picture of the list *before* the edit and `elements` is the list after it. The
    /// rectangle is cleared and the walk runs inside it, so:
    ///
    /// * every pixel outside it keeps the base's, which is correct because the site declared that
    ///   nothing outside it draws differently;
    /// * every pixel inside it is redrawn **from the bottom of the stack**, which is what an
    ///   `.erase` element needs — a punch composites `destinationOut` against everything beneath it,
    ///   so a repair that started at the edit would punch against nothing;
    /// * and an element whose measured footprint (`paintedBounds`) cannot reach the rectangle is not
    ///   stamped, because under this clip stamping it and skipping it are the same operation. That
    ///   is what makes the cost the area's rather than the layer's, and it is an argument about the
    ///   clip rather than about brushes, so it survives whatever a brush does with scatter or size.
    ///
    /// The walk is otherwise untouched — same order, same run scan, same isolation decisions, same
    /// per-stroke group — which is why a straddling stroke or a straddling blend-mode run needs no
    /// special case.
    ///
    /// **`resolution` is raster pixels per canvas point and reaches only the format** — 1 for every
    /// caller but `render(quality:resolution:)`. Nothing about the walk below is scaled by it: the
    /// dab centres, the radii, the clip and the measured footprints are all in *points* and stay
    /// where they are, and `UIGraphicsImageRenderer` puts the scale in the context's device transform
    /// instead. So a reduced walk stamps the same dabs at the same places into a smaller raster,
    /// which is what "draw this smaller" means and is not the same as scaling the drawing.
    ///
    /// **What it does change is where the coverage is resolved**, and that difference is real and
    /// bounded rather than absent: source-over of overlapping dabs is not linear, so accumulating at
    /// 480 points and then having nothing left to average is not identical to accumulating at 6000
    /// and averaging down. MEASURED on a finished 120-point tile, worst channel difference **17 of
    /// 255** on the owner's document shape and **65 of 255** on a dense small canvas, over 0.2–11% of
    /// the tile's pixels (PERFORMANCE.md §11.11c). It reads as very slightly bolder ink, because
    /// repeated partial coverage composites darker than its own average.
    /// **Nil when the host would not give this walk its bitmap** — TODO (86)'s trap. On a 3 GB iPad
    /// a canvas-sized `UIGraphicsImageRenderer` can fail to get its context, and UIKit then does not
    /// run the drawing block at all (MEASURED on the simulator with a row CoreGraphics refuses:
    /// `ran=false`, an empty image, `cgImage == nil`); `walked` stayed an implicitly unwrapped nil
    /// and this function trapped in `walk`, which is the `EXC_BREAKPOINT` the owner's iPad logged
    /// four times at 6000² under `VectorCanvas.rasterize`. A refused bitmap is now a refused render:
    /// nothing is installed and the picture already shown stays. The budget never refuses an answer
    /// (`MemoryBudget.makeRoomLocked`), so for the render of what the artist just did this is the host
    /// itself failing, not the memory manager; background work is asked again later.
    private static func renderLocalContent(size: CGSize, resolution: CGFloat = 1,
                                           elements: [VectorElement], quality: RenderQuality = .full,
                                           over base: UIImage? = nil,
                                           clippedTo clip: CGRect? = nil,
                                           known knownBounds: [UUID: CGRect] = [:],
                                           asPicture: Bool = false,
                                           cancelled: @escaping () -> Bool = { false }) -> LocalContent? {
        // The filtered list can be empty when its only element is held by an editor.
        guard !elements.isEmpty || base != nil else {
            return LocalContent(image: Self.transparentPixel, escaped: .null, measured: [:],
                                dabCount: 0)
        }
        // Hoisted so the walk's findings can be read once the (synchronous) renderer closure below
        // has finished drawing — and nil afterwards exactly when it never ran.
        var walked: Walk?
        // Into the buffer the picture wraps, admitted by the one budget — no second copy at the end. A
        // native picture is a `LayerPicture`, so the next edit can repair it in place.
        let draw: (CGContext) -> Bool = { cg in
            // 1:1 into a context of the same size, format and scale, over transparent black — so
            // every destination pixel is `0`, source-over leaves the source exactly as it was, and
            // this is a copy rather than a composite. `renderLocalContent` is the only place that
            // has to be true and `IncrementalAppendLogicTests` is where it is checked byte for byte.
            //
            // `planRender` supplies a base only from the matching resolution: the native trio
            // or the reduced slot. The base therefore shares this context's pixel grid and copies
            // without resampling at either resolution.
            base?.draw(at: .zero)
            if let clip {
                // The clip goes on before anything else so it governs the clear, the walk and every
                // transparency layer the walk opens; the base above is deliberately drawn *whole*,
                // since it is the picture outside the clip as well as inside it.
                cg.clip(to: clip)
                cg.clear(clip)
            }
            walked = drawLocalContent(into: cg, elements: elements, quality: quality,
                                      clippedTo: clip, known: knownBounds, cancelled: cancelled)
            return walked != nil
        }
        let image = asPicture ? LayerPicture.draw(size: size, scale: resolution, draw)?.image
            : PixelOps.drawImage(size: size, scale: resolution, draw)
        guard let walked, let image, image.cgImage != nil else { return nil }
        return LocalContent(image: image, escaped: walked.escaped, measured: walked.measured,
                            dabCount: walked.dabCount)
    }

    /// What one walk learned — the footprints it measured, where it painted outside its clip
    /// (`.null` when it did not), and the dabs it stamped. `LocalContent` is this plus the picture.
    private struct Walk {
        var escaped: CGRect
        var measured: [UUID: CGRect]
        var dabCount: Int
    }

    /// **The walk itself, into a context the caller owns** — `renderLocalContent`'s body, so that a
    /// picture of part of the list can be drawn somewhere other than a fresh canvas-sized renderer.
    /// `drawStreamWindow` is the second caller: a live stream frame is presented by redrawing the
    /// element's own window into a persistent surface, and a walk that could only ever produce a
    /// new canvas-sized image is what made every frame a canvas-sized allocation and a canvas-sized
    /// upload to the render server (TODO (97)).
    ///
    /// The context is expected to be a UIKit one — flipped, and current (`UIGraphicsPushContext`)
    /// — because the placed-picture arms draw with `UIImage.draw(in:)`. `UIGraphicsImageRenderer`
    /// gives that for free; a raw `CGContext` has to be set up that way first.
    ///
    /// **`cancelled` is the walk's checkpoint** (SCHEDULER.md rule 4): asked before each element, so a
    /// render nobody wants any more — a frame the artist stepped off, a repair an Undo superseded, a
    /// bake an answer pre-empted — stops within one element's dabs instead of running to the end. A
    /// stopped walk answers nil, and what it drew is the caller's to throw away.
    private static func drawLocalContent(into cg: CGContext, elements: [VectorElement],
                                         quality: RenderQuality, clippedTo clip: CGRect?,
                                         known knownBounds: [UUID: CGRect],
                                         cancelled: () -> Bool = { false }) -> Walk? {
        WalkProbe.record()
        // One target — and so one `DabGradientCache` — for the whole walk: a per-run target would
        // throw away the cache's hit rate at every fill or eraser.
        let target = CGContextDabTarget(cg)
        // Measured footprints from this walk, handed back for the caller to apply to `paintedBounds`
        // — never during, because the skip test below reads the *previous* walk's answer (`known`)
        // and must not see this one's.
        var measured: [UUID: CGRect] = [:]
        var escaped = CGRect.null

        /// One stroke, stamped or skipped, with its footprint measured either way.
        ///
        /// The three rules, in order: an element the previous walk measured as unable to reach
        /// the clip is skipped; anything else is drawn; and anything drawn that the previous
        /// walk had *no* measurement for is new-or-changed, so the base cannot be trusted where
        /// it paints and its footprint has to be inside the clip.
        func drawStroke(_ stroke: VectorStroke, isEraser: Bool) {
            let known = quality == .full ? knownBounds[stroke.id] : nil
            if let clip, let known, !known.intersects(clip) { return }
            Self.draw(stroke: stroke, into: cg, target: target, isEraser: isEraser,
                      quality: quality)
            guard quality == .full else { return }
            let painted = target.lastGroupBounds
            guard !painted.isNull else { return }
            measured[stroke.id] = painted
            if let clip, known == nil, !clip.contains(painted) { escaped = escaped.union(painted) }
        }

        var index = 0
        while index < elements.count {
            if cancelled() { return nil }
            switch elements[index] {
            case .fill(let fill):
                // Fills, images, video and text are always drawn: they carry no measured
                // footprint, they are a handful per cel where strokes are thousands, and under
                // the clip each is one bounded draw. Adding a bound for them would buy a few
                // microseconds and cost a second thing that can be wrong.
                Self.draw(fill: fill, into: cg)
                index += 1
            case .image(let element):
                guard Self.draw(image: element, into: cg) else { return nil }
                index += 1
            case .video(let element):
                // Ends a paint run exactly as an image does (rule 1 above).
                Self.draw(video: element, into: cg)
                index += 1
            case .stream(let element):
                Self.draw(stream: element, into: cg)
                index += 1
            case .text(let element):
                // Ends a paint run exactly as a fill or an image does (rule 1 above): a stroke
                // before it and a stroke after it must not blend against each other through it.
                Self.draw(text: element, into: cg)
                index += 1
            case .stroke(let stroke) where stroke.composite == .erase:
                // Never inside a transparency layer — see rule 3 on `renderLocalContent`.
                drawStroke(stroke, isEraser: true)
                index += 1
            case .stroke:
                // Scan the maximal run of consecutive `.paint` strokes, deciding up front whether
                // it needs isolating (rules 1 and 2). **The scan is over the whole run whether or
                // not its members will be stamped**, so a clipped walk isolates exactly what an
                // unclipped one would.
                var end = index
                var needsIsolation = false
                while let stroke = Self.paintStroke(at: end, in: elements) {
                    if stroke.brush.stroke.blendMode != .normal { needsIsolation = true }
                    end += 1
                }
                if needsIsolation { cg.beginTransparencyLayer(auxiliaryInfo: nil) }
                var stopped = false
                for i in index..<end {
                    // A cel of nothing but paint strokes is one run: the checkpoint is per stroke.
                    if cancelled() { stopped = true; break }
                    guard let stroke = Self.paintStroke(at: i, in: elements) else { continue }
                    drawStroke(stroke, isEraser: false)
                }
                if needsIsolation { cg.endTransparencyLayer() }
                if stopped { return nil }
                index = end
            }
        }
        return Walk(escaped: escaped, measured: measured, dabCount: target.dabCount)
    }

    /// One walk's output: the picture, **where it went outside its clip** (`.null` when it did not),
    /// and the two things the walk learned that outlive it — the footprints it measured and the dabs
    /// it stamped.
    ///
    /// Only an element the previous walk had never measured can escape, because only that element's
    /// pixels are unaccounted for in the base. The rectangle rather than a flag is what lets the
    /// caller widen and retry instead of giving up: the escape is *measured*, so the widened clip is
    /// exactly right rather than a guess, and the second attempt cannot escape again.
    ///
    /// **`measured` is right even when the picture is discarded**, and that is the whole reason a
    /// retry works. A footprint is a property of the stroke's dabs, not of the context they were
    /// drawn into — `CGContextDabTarget.lastGroupBounds` is accumulated from geometry before the clip
    /// is consulted — so a measurement taken through a clip that threw the pixels away is still true
    /// of the stroke. The retry therefore knows exactly what escaped it the first time, by being
    /// handed these back as its `known`.
    private struct LocalContent {
        let image: UIImage
        let escaped: CGRect
        let measured: [UUID: CGRect]
        let dabCount: Int
    }

    // The per-kind drawing helpers are `static`, taking only their inputs, so they cannot re-enter
    // the caller's non-reentrant `lock`.

    /// The `.paint` stroke at `index`, or nil if out of range or another kind — the run terminator
    /// for `renderLocalContent`'s scan.
    private static func paintStroke(at index: Int, in elements: [VectorElement]) -> VectorStroke? {
        guard index < elements.count, let stroke = elements[index].stroke,
              stroke.composite == .paint else { return nil }
        return stroke
    }

    private static func draw(fill: VectorFillElement, into cg: CGContext) {
        guard let path = fill.cgPath else { return }
        cg.setAlpha(fill.opacity)
        switch fill.paint {
        case .solid(let color):
            cg.setFillColor(color.uiColor.cgColor)
            cg.addPath(path)
            if fill.evenOddFill {
                cg.fillPath(using: .evenOdd)
            } else {
                cg.fillPath()
            }
        case .linearGradient(let gradient):
            drawGradient(gradient, clippedTo: path, evenOdd: fill.evenOddFill, into: cg)
        }
        // Reset here rather than after a whole block of fills: in an interleaved list a leftover
        // global alpha would dim whatever element came next.
        cg.setAlpha(1.0)
    }

    /// A gradient fill: the path is the clip and the ramp is drawn through it, held past both ends so
    /// a fill larger than the line between its two points is painted to its edge in the end colours.
    ///
    /// **The two compositors never see this**, which is what makes a gradient identical under Core
    /// Graphics and Metal by construction: it is rasterised here, once, into the cel's picture, and
    /// both backends then composite those same pixels. `GradientObjectLogicTests` pins that rather
    /// than assuming it.
    ///
    /// The ramp is `LinearGradientPaint.rampComponents` — Oklab, sampled — drawn through Core Graphics'
    /// own straight-line interpolation between the samples. Rejected: a `CGShading` over a `CGFunction`
    /// that evaluates the exact mix per sample, which is exact but puts a Swift callback in the middle
    /// of every pixel row of a rasterisation, for a difference of 2/255 at the worst point of the
    /// worst ramp measured.
    ///
    /// A collapsed gradient (`from == to`) has no direction to ramp along and is painted in its end
    /// colour — a CSS gradient's answer for a zero-length line — rather than leaving `CGGradient` to
    /// decide what an empty span means.
    private static func drawGradient(_ gradient: LinearGradientPaint, clippedTo path: CGPath,
                                     evenOdd: Bool, into cg: CGContext) {
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.addPath(path)
        cg.clip(using: evenOdd ? .evenOdd : .winding)
        guard gradient.from != gradient.to else {
            cg.setFillColor(gradient.end.uiColor.cgColor)
            cg.fill(path.boundingBoxOfPath)
            return
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ramp = CGGradient(colorSpace: space, colorComponents: gradient.rampComponents,
                                    locations: LinearGradientPaint.rampLocations,
                                    count: LinearGradientPaint.rampStopCount) else { return }
        cg.drawLinearGradient(ramp, start: gradient.from, end: gradient.to,
                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// Draws a text element's glyphs into the layer's local space.
    ///
    /// **It routes to `TextLayout.draw`, which is the same routine the raster bake and the live
    /// on-canvas overlay both draw through** — `ADD_TEXT.md` §2's closing warning is that sharing a
    /// *transform* does not make two rasterizers agree, and stage 1's own report says the overlay's
    /// `UITextView` draws no glyphs at all for exactly this reason. Adding a second rasterizer here
    /// would put TextKit on screen and CoreText in the artwork; there is one, and this is it.
    ///
    /// **Stage 4 draws through `TextFrame.affineTransform`**, so a rotated or independently-scaled
    /// box flattens turned rather than through its bounding box — one concatenated matrix, no
    /// bitmap, no resampling, and byte-identical to stage 3 for an upright frame because there that
    /// matrix *is* the translate stage 3 wrote.
    ///
    /// **Stage 5 filled in the middle branch**: a `.projective` frame goes through
    /// `TextLayout.drawWarped`, which rasterises the glyphs at box size and carries them onto the
    /// quad with the `warpHomography` kernel. The bounding-box draw is still here and still the last
    /// resort, but it now means only "this quad has collapsed", not "this quad has perspective".
    /// Routing through `TextLayout` rather than warping here is stage 3's rasterizer rule one level
    /// up: there is one place text turns into pixels, and the bake and the flatten share it.
    ///
    /// **Known and not fixed: the `.projective` arm runs per *invalidation*, not per commit.**
    /// ADD_TEXT.md §4 rule 7 sizes the warp as "one canvas-sized cost, once, at bake", and that is
    /// true of the raster bake. It is not true here. A vector cel holding warped text re-runs a
    /// supersampled CoreText pass and a synchronous GPU round-trip (`MetalWarpEngine.warp` ends in
    /// `waitUntilCompleted`) on every flatten — a timeline tick, a thumbnail regen, an onion-skin
    /// pass. Rule 4 keeps the *bumps* down to two per text session, so this is bounded by how often
    /// something else invalidates the layer rather than by typing; the affine arm above has no such
    /// cost because it resamples nothing.
    ///
    /// A memo keyed on frame + recipe is the obvious fix and was **deliberately not taken here**:
    /// `TextRecipe` and `TextFrame` are `Equatable` but not `Hashable`, so it is a conformance
    /// spread across four types rather than a cache line, and the entry it would hold is a
    /// destination-sized bitmap in the budget §4 rule 6 describes as "a cliff, not a slope" — where
    /// an over-budget composite is declined *silently* and drops the whole upload cache
    /// process-wide. That is a trade the owner should make, not one to slip in beside a bug fix.
    /// [BUGS.md](BUGS.md) carries it.
    private static func draw(text element: VectorTextElement, into cg: CGContext) {
        let frame = element.frame
        let box = frame.boundingBox
        guard !element.recipe.string.isEmpty, box.width > 0, box.height > 0 else { return }
        let font = FontLibrary.shared.resolve(element.recipe.font,
                                              size: element.recipe.typography.clamped.pointSize).font
        cg.saveGState()
        if let transform = frame.affineTransform {
            cg.concatenate(transform)
            TextLayout.draw(element.recipe, font: font, boxSize: frame.size,
                            clip: !frame.autoSize, into: cg)
        } else if TextLayout.drawWarped(element.recipe, frame: frame,
                                        clip: cg.boundingBoxOfClipPath) {
            // Nothing more: the warp drew itself, in the layer's own local coordinates — and inside
            // the context's own clip, which is the memory bound. This static has no canvas size to
            // pass and does not need one: `boundingBoxOfClipPath` is the flatten's own bounds here
            // (`renderLocalContent` builds the context at `size` and concatenates nothing before
            // this call), and it is the honest question anyway — a texel CoreGraphics is about to
            // discard is one the warp should never have allocated.
        } else {
            cg.translateBy(x: box.minX, y: box.minY)
            TextLayout.draw(element.recipe, font: font, boxSize: box.size,
                            clip: !frame.autoSize, into: cg)
        }
        cg.restoreGState()
    }

    private static func draw(image element: VectorImageElement, into cg: CGContext) -> Bool {
        guard case .success(let image) = element.source.resolveImage() else { return false }
        cg.saveGState()
        // `placement` rather than a translate/rotate/scale sequence spelled again here: a stretched or
        // mirrored placement has two more terms and a sign, and the quad the membership rules test
        // against is built from the same property. At `aspect == 1`, `stretchAxis == 0` and
        // `mirrored == false` it is the identical matrix the three calls used to build.
        cg.concatenate(element.placement)
        let imgSize = element.naturalSize
        image.draw(in: CGRect(x: -imgSize.width / 2, y: -imgSize.height / 2,
                                      width: imgSize.width, height: imgSize.height))
        cg.restoreGState()
        return true
    }

    /// **The decoded source frame, or the stage-2 placeholder when there is not one yet.**
    ///
    /// The rect is the same either way and that is the point: `placement` applied to `naturalSize`,
    /// the identical map `draw(image:into:)` uses and the identical rect `quad(of:)` tests, so what
    /// the artist lassoes is what the artist can see whether the decoder has caught up or not. Stage
    /// 3 added the first branch and moved nothing.
    ///
    /// **`UIImage.draw(in:)` rather than `CGContext.draw`**, which is the same call the placed-image
    /// arm makes two functions up: it takes UIKit's flipped current context into account, and a
    /// `CGContext.draw` here would put every video frame in upside down while the photo beside it
    /// stayed the right way up.
    ///
    /// Drawn in *local* coordinates under the placement, so it turns, stretches and mirrors with the
    /// element rather than sitting axis-aligned beside it. The border is stroked at a width that is
    /// pulled back through the placement's own scale, so a scaled-down video still shows a visible
    /// edge instead of a hairline that vanishes.
    private static func draw(video element: VectorVideoElement, into cg: CGContext) {
        let size = element.naturalSize
        guard size.width > 0, size.height > 0 else { return }
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2,
                          width: size.width, height: size.height)
        if let frame = element.displayFrame {
            cg.saveGState()
            cg.concatenate(element.placement)
            frame.draw(in: rect)
            cg.restoreGState()
            return
        }
        cg.saveGState()
        cg.concatenate(element.placement)
        cg.setFillColor(UIColor(white: 0.35, alpha: 0.55).cgColor)
        cg.fill(rect)
        // `hypot(a, b)` is the placement's scale along the x axis, i.e. how many device points one
        // local unit becomes; dividing by it makes the stroke a constant width on screen. Floored so
        // a degenerate placement cannot ask for a zero or negative line width.
        let scale = max(hypot(element.placement.a, element.placement.b), 1e-6)
        cg.setStrokeColor(UIColor(white: 0.85, alpha: 0.9).cgColor)
        cg.setLineWidth(max(2 / scale, 0.5))
        cg.stroke(rect.insetBy(dx: 1 / scale, dy: 1 / scale))
        // A play triangle centred in the rect, sized off the shorter side so it stays inside a very
        // wide or very tall frame.
        let reach = min(rect.width, rect.height) * 0.18
        let glyph = CGMutablePath()
        glyph.move(to: CGPoint(x: -reach * 0.6, y: -reach))
        glyph.addLine(to: CGPoint(x: reach, y: 0))
        glyph.addLine(to: CGPoint(x: -reach * 0.6, y: reach))
        glyph.closeSubpath()
        // Its own colour: the fill above is the same grey as the panel, so re-using it would draw the
        // triangle invisibly.
        cg.setFillColor(UIColor(white: 0.85, alpha: 0.9).cgColor)
        cg.addPath(glyph)
        cg.fillPath()
        cg.restoreGState()
    }

    /// **The newest frame the laptop sent, or a placeholder in the same rect** — `draw(video:into:)`
    /// for a stream, and RENDER §2.10's "never a hole" for a source that may not have answered yet.
    ///
    /// The rect is `placement` applied to `naturalSize` either way, which is the rect `quad(of:)`
    /// tests, so a lasso catches the picture where the artist sees it. The frame is drawn with
    /// `UIImage.draw(in:)` for the video arm's reason (UIKit's flipped context). The placeholder is
    /// a grey panel with a "screen" glyph — a rectangle outline with a short stand under it — drawn
    /// with plain `CGContext` calls so it costs no symbol lookup and reads as "a screen goes here".
    private static func draw(stream element: VectorStreamElement, into cg: CGContext) {
        let size = element.naturalSize
        guard size.width > 0, size.height > 0 else { return }
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2,
                          width: size.width, height: size.height)
        if let frame = element.displayFrame {
            cg.saveGState()
            cg.concatenate(element.placement)
            frame.draw(in: rect)
            cg.restoreGState()
            return
        }
        cg.saveGState()
        cg.concatenate(element.placement)
        cg.setFillColor(UIColor(white: 0.35, alpha: 0.55).cgColor)
        cg.fill(rect)
        let scale = max(hypot(element.placement.a, element.placement.b), 1e-6)
        cg.setStrokeColor(UIColor(white: 0.85, alpha: 0.9).cgColor)
        cg.setLineWidth(max(2 / scale, 0.5))
        cg.stroke(rect.insetBy(dx: 1 / scale, dy: 1 / scale))
        // The glyph: a screen outline sized off the shorter side, with a stand beneath it.
        let reach = min(rect.width, rect.height) * 0.18
        let screen = CGRect(x: -reach * 1.4, y: -reach, width: reach * 2.8, height: reach * 1.7)
        cg.setLineWidth(max(reach * 0.12, 0.5))
        cg.stroke(screen)
        let stand = CGMutablePath()
        stand.move(to: CGPoint(x: 0, y: screen.maxY))
        stand.addLine(to: CGPoint(x: 0, y: screen.maxY + reach * 0.45))
        stand.move(to: CGPoint(x: -reach * 0.6, y: screen.maxY + reach * 0.45))
        stand.addLine(to: CGPoint(x: reach * 0.6, y: screen.maxY + reach * 0.45))
        cg.addPath(stand)
        cg.strokePath()
        cg.restoreGState()
    }

    /// Replays one stored stroke. Its dabs come from `VectorStroke.dabRandom`, a hash of the stroke's
    /// own stored seed and each dab's arc length, so a scattering or jittering brush lands the same
    /// ink across invalidations and save/load — see `DabRandom`.
    ///
    /// The one place a stroke's `lattice` is read: a piece is stamped by replaying its **parent's**
    /// walk, drawing only the dabs in the piece's range — see `DabLattice`.
    /// `target` is the dab sink for `.full`; `cg` is the context `.preview` strokes into — the same
    /// context `target` wraps, so both qualities land under the same transparency layer.
    private static func draw(stroke: VectorStroke, into cg: CGContext, target: DabTarget,
                             isEraser: Bool, quality: RenderQuality) {
        switch quality {
        case .full: stamp(stroke: stroke, into: target, isEraser: isEraser)
        case .preview: strokePolyline(stroke: stroke, into: cg, isEraser: isEraser)
        }
    }

    /// One stroked `CGPath` in place of the stroke's hundreds of dabs — the `.preview` tier.
    ///
    /// Uses the stroke's **own** samples even for a piece carrying a `DabLattice`: the lattice exists
    /// to reproduce the parent's dab *phase*, and there are no dabs here.
    ///
    /// Width is taken once, at the mean pressure, rather than ramped per dab — a varying width would
    /// need one stroked path per segment, giving back most of the cost this tier saves.
    ///
    /// **Opacity is the stroke's own, and since BRUSH.md §12 stage 8 the two tiers agree about it.**
    /// This tier was accidentally already §2.11: one `strokePath` call cannot double-darken where the
    /// path crosses itself, so a 40% stroke read 40% at the crossing here while the `.full` tier read
    /// 64%. It used to multiply in the matrix's per-dab `opacity` output on top, which no longer
    /// exists — the flow a stamp lays down is a statement about *stamps*, and this tier draws none.
    /// The eraser arm punches at the stroke's opacity for the same reason; it punched at full
    /// coverage whatever the eraser was set to, which the `.full` tier never did.
    private static func strokePolyline(stroke: VectorStroke, into cg: CGContext, isEraser: Bool) {
        guard let first = stroke.samples.first else { return }
        let meanPressure = Double(stroke.samples.reduce(0) { $0 + $1.pressure })
            / Double(stroke.samples.count)
        // The matrix at the mean pressure with every other sensor at its neutral — the same
        // approximation this tier already makes of the pressure ramp, one level up. §6's other
        // sensors would each need a walk this tier exists not to do.
        let meanValues = stroke.brush.dabValues(atPressure: CGFloat(meanPressure))
        let width = max(stroke.size * CGFloat(meanValues.size), 0.5)

        let path = CGMutablePath()
        path.move(to: first.point)
        for sample in stroke.samples.dropFirst() {
            path.addLine(to: sample.point)
        }
        // A one-sample stroke is a dot: a zero-length path under a round cap draws the cap, which is
        // the same disc a single dab would have left.
        if stroke.samples.count == 1 {
            path.addLine(to: first.point)
        }

        cg.saveGState()
        cg.setLineWidth(width)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        cg.setAlpha(CGFloat(stroke.opacity))
        if isEraser {
            // `.destinationOut` with an opaque stroke colour punches at the stroke's own opacity,
            // matching the eraser dab path where `color` is ignored and only coverage counts.
            cg.setBlendMode(.destinationOut)
            cg.setStrokeColor(UIColor.black.cgColor)
        } else {
            cg.setBlendMode(stroke.brush.stroke.blendMode.cgBlendMode)
            cg.setStrokeColor(stroke.uiColor.cgColor)
        }
        cg.addPath(path)
        cg.strokePath()
        cg.restoreGState()
    }

    /// Exact painted footprint from the ordinary brush walk, retaining only its bounds. Point
    /// edits can rephase dabs across a whole stroke, so their preview covers this before/after union.
    static func paintedBounds(of elements: [VectorElement]) -> CGRect {
        var bounds = CGRect.null
        for element in elements {
            switch element {
            case .stroke(let stroke):
                bounds = bounds.union(VectorStrokeRenderWalk(stroke).geometry().bounds)
            case .fill(let fill):
                if let path = fill.cgPath { bounds = bounds.union(path.boundingBoxOfPath) }
            case .image, .text, .video, .stream: break
            }
        }
        return bounds
    }

    /// **Two walks, and which one runs is the whole of KEYFRAMES.md §4.2.**
    ///
    /// Without a `restWalk` this is the shipped path unchanged, to the byte: an unposed stroke pays
    /// nothing for this stage, which is every stroke in every document that has never been keyframed.
    ///
    /// With one, the *same* call is made against the stroke's own unposed samples, size and lattice,
    /// into a `PosedDabTarget` that maps each finished dab. Everything that made a posed frame boil
    /// lives inside that call and is now invariant across frames by construction: `stampSpacing` is
    /// computed from the rest size, so its 1 pt floor cannot re-phase the walk under an animated
    /// scale (§8 measures that floor re-phasing a *Uniform* shrink on 19 of 24 frames);
    /// `stampApproximateSquare` builds its sub-lattice from the rest diameter against its own 1 pt
    /// floors; and the random field is addressed at the rest walk's arc lengths, so a posed dab draws
    /// what the artist's own dab drew.
    private static func stamp(stroke: VectorStroke, into target: DabTarget, isEraser: Bool) {
        VectorStrokeRenderWalk(stroke).stamp(into: target, isEraser: isEraser)
    }
}

// MARK: - Persistence payload

/// Codable snapshot of a `VectorCanvas` for saving as JSON alongside the project. Stores the
/// **ordered display list** so a saved project keeps its z-order rather than being re-flattened into
/// three kind-buckets. Images are stored by file name only (PNGs written separately by
/// `ProjectStore`, since `UIImage` isn't `Codable`); strokes and fills are stored inline.
struct VectorCanvasData: Codable {
    static let currentGeometryVersion = 1

    /// Validate address-bearing media fields while their owning vector slot is still intact.
    /// Metadata-only package readers call the same routine so they retain the decoder's error order.
    static func validateResourceAddress(from decoder: Decoder) throws {
        guard let package = decoder.userInfo[ProjectPackageLayout.packageURLUserInfoKey] as? URL else { return }
        enum Key: String, CodingKey { case kind, image, video, stream, fileName, lastFrameFileName }
        guard let slot = try? decoder.container(keyedBy: Key.self),
              let kind = try? slot.decode(String.self, forKey: .kind) else { return }
        let reference: (payload: Key, name: Key, role: ProjectPackageLayout.Role)
        switch kind {
        case "image": reference = (.image, .fileName, .placedImage)
        case "video": reference = (.video, .fileName, .video)
        case "stream": reference = (.stream, .lastFrameFileName, .placedImage)
        default: return
        }
        guard let fields = try? slot.nestedContainer(keyedBy: Key.self, forKey: reference.payload),
              let fileName = try? fields.decode(String.self, forKey: reference.name) else { return }
        _ = try ProjectPackageLayout.existingURL(named: fileName, role: reference.role, in: package)
    }

    /// **The three stage-3c keys are optional, and that is the smaller code rather than a migration.**
    /// A `VectorImageElement`'s stored shape (`aspect`, `stretchAxis`, `mirrored`) is absent from the
    /// payload for a placement a similarity can hold — which is every image nobody has stretched or
    /// mirrored — so an unstretched photo writes exactly the bytes it wrote before the fields existed
    /// and reads back identically. Spelling them non-optional would have needed a hand-written
    /// `init(from:)` with `decodeIfPresent` (`VectorStroke`'s pattern) *and* a hand-written `encode`
    /// to keep the default off disk; optional gets both from the synthesized conformance.
    ///
    /// This is the same idea `VectorCanvasData.transform` already applies one level up: absent means
    /// the identity, and writing the identity out would only add bytes and a version gap.
    struct ImageRef: Codable {
        var fileName: String
        var x: Double
        var y: Double
        /// The affine coefficient for the paired PNG's scale-1 natural-size coordinates.
        var scale: Double
        var rotation: Double
        /// Absent means 1 — `VectorImageElement.aspect`.
        var aspect: Double?
        /// Absent means 0 — `VectorImageElement.stretchAxis`.
        var stretchAxis: Double?
        /// Absent means false — `VectorImageElement.mirrored`.
        var mirrored: Bool?
        /// Absent means untagged — `VectorImageElement.animationGroupID`. **The one element kind
        /// whose membership needs a key of its own**, because a placed image's persisted form is this
        /// DTO rather than the element itself; the other three ride their own `Codable`.
        var animationGroupID: UUID?
    }

    /// The persisted form of a `VectorVideoElement` — VIDEO.md §4.1's fields, and nothing runtime.
    ///
    /// **Every key is non-optional here, which is the opposite of `ImageRef` above, and deliberately
    /// so.** `ImageRef`'s three optional keys buy backwards compatibility with files written before
    /// LASSO_MOVE.md stage 3c existed. No build has ever written a video element, so there is no
    /// older file to be compatible with, and "absent means the default" would only be a second way to
    /// spell a value the first way already spells — which is a divergence a round-trip test cannot
    /// see and a mutation of the encoder can hide behind. `animationGroupID` stays optional because
    /// nil is a *value* there (untagged) rather than an absent key.
    ///
    /// `assetURL` is not here: a path into a package is true only of the load that produced it, and
    /// `ProjectStore` re-derives it from `fileName` on the way back in.
    struct VideoRef: Codable {
        var fileName: String
        /// `VectorVideoElement.naturalSize`, split so the payload stays plain JSON numbers rather
        /// than a `CGSize`'s own encoding.
        var width: Double
        var height: Double
        var sourceStart: SourceTime
        var sourceEnd: SourceTime
        var speed: Double
        var x: Double
        var y: Double
        var scale: Double
        var rotation: Double
        var aspect: Double
        var stretchAxis: Double
        var mirrored: Bool
        /// Absent means untagged — `VectorVideoElement.animationGroupID`.
        var animationGroupID: UUID?
        /// `VectorVideoElement.mappedFrameRate` — TODO (105). Absent means "no stored rate", the same
        /// shape `animationGroupID` already uses, and `VectorVideoElement.resolvedFrameRate` is the
        /// one place that reads as 24.
        var mappedFrameRate: Int?
        private enum CodingKeys: String, CodingKey {
            case fileName, width, height, sourceStart, sourceEnd, speed, x, y, scale, rotation
            case aspect, stretchAxis, mirrored, animationGroupID, mappedFrameRate
        }
    }

    /// The persisted form of a `VectorStreamElement` — STREAM.md §5.1's fields, and nothing runtime.
    ///
    /// Every key but the two that mean "untagged" and "never written" is non-optional. The decoder
    /// knows only the current format.
    /// `lastFrameFileName` is optional because nil is a *value* there — stage 2 writes it on freeze,
    /// bake, disconnect and save, and a document stage 1 wrote has never had one.
    struct StreamRef: Codable {
        var host: String
        var port: UInt16
        var sourceLabel: String
        var isFrozen: Bool
        var rendersInPlace: Bool
        var lastFrameFileName: String?
        /// `VectorStreamElement.naturalSize`, split as `VideoRef` splits it.
        var width: Double
        var height: Double
        var x: Double
        var y: Double
        var scale: Double
        var rotation: Double
        var aspect: Double
        var stretchAxis: Double
        var mirrored: Bool
        var animationGroupID: UUID?
    }

    /// The persisted form of one `VectorElement`. Written with an explicit `kind` discriminator rather
    /// than Swift's synthesized enum encoding, so the on-disk shape is human-readable and extensible.
    ///
    /// **The discriminator is read in two steps — raw `String` first, then looked up — and that split
    /// is the point.** A well-formed `kind` this build has no case for is a *newer file in an older
    /// build*: expected, benign, and nothing is wrong with the document. A missing, non-string, or
    /// structurally broken element is a defect. Decoding them both as an anonymous `DecodingError`
    /// makes the two indistinguishable, so `Failure.unknownKind` carries the first out separately and
    /// `VectorCanvasData.DecodeReport` counts them apart.
    enum ElementData: Codable {
        case stroke(VectorStroke)
        case fill(VectorFillElement)
        case image(ImageRef)
        /// **No sidecar and no `TextRef`.** `VectorTextElement` is the first vector element whose
        /// runtime and persisted forms are the same type — it holds no runtime resource, so it needs
        /// none of the `ImageRef` / `<project>/images/` machinery `.image` forces on `ProjectStore`,
        /// and the whole object rides inline in the cel's own `drawings/<celID>.json` (TODO (57)).
        ///
        /// The `"text"` discriminator is the fourth case the two-step decode above was built for. An
        /// older build meeting it loses **this element** and keeps the rest of the cel; before the
        /// per-element decode landed (`ADD_TEXT.md` stage 2) it would have swallowed the error and
        /// degraded the whole cel to `.empty`, discarding every stroke, fill and image on it.
        case text(VectorTextElement)
        /// **VIDEO.md stage 2, and the `"video"` discriminator was a test fixture until it landed.**
        /// `VectorCanvasDataLogicTests` and `SaveDamageGateLogicTests` both used the literal
        /// `"video"` as their example of a kind nothing implements — the same job `"text"` did before
        /// `ADD_TEXT.md` stage 3 took it away. Both files moved to a new sentinel when this case was
        /// added, and both now assert mechanically that the sentinel they picked is not a kind this
        /// build writes, so the third time it happens the test says so instead of quietly asserting
        /// that a shipped feature is missing.
        case video(VideoRef)
        /// STREAM.md stage 1. The `"stream"` discriminator; an older build meeting it loses this
        /// element and keeps the rest of the cel, exactly as `"video"` before it.
        case stream(StreamRef)

        /// The one decode failure worth naming. Everything else stays a `DecodingError` and is
        /// classified as malformed — see `VectorCanvasData.DecodeReport`.
        enum Failure: Error, Equatable {
            /// A `kind` string this build has no case for, e.g. an element written by a later version.
            case unknownKind(String)
        }

        private enum Kind: String, Codable { case stroke, fill, image, text, video, stream }
        private enum CodingKeys: String, CodingKey { case kind, stroke, fill, image, text, video, stream }

        init(from decoder: Decoder) throws {
            try VectorCanvasData.validateResourceAddress(from: decoder)
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // Decoded as `String`, not as `Kind`: `Kind`'s synthesized decoder answers the same
            // `dataCorrupted` for "no such case" as for "not a string at all", and those are the two
            // cases this whole design exists to tell apart.
            let raw = try c.decode(String.self, forKey: .kind)
            guard let kind = Kind(rawValue: raw) else { throw Failure.unknownKind(raw) }
            switch kind {
            case .stroke: self = .stroke(try VectorStroke(from: c.superDecoder(forKey: .stroke)))
            case .fill: self = .fill(try VectorFillElement(from: c.superDecoder(forKey: .fill)))
            case .image: self = .image(try c.decode(ImageRef.self, forKey: .image))
            case .text: self = .text(try c.decode(VectorTextElement.self, forKey: .text))
            case .video: self = .video(try c.decode(VideoRef.self, forKey: .video))
            case .stream: self = .stream(try c.decode(StreamRef.self, forKey: .stream))
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .stroke(let stroke):
                try c.encode(Kind.stroke, forKey: .kind)
                try stroke.encode(to: c.superEncoder(forKey: .stroke))
            case .fill(let fill):
                try c.encode(Kind.fill, forKey: .kind)
                try fill.encode(to: c.superEncoder(forKey: .fill))
            case .image(let ref):
                try c.encode(Kind.image, forKey: .kind)
                try c.encode(ref, forKey: .image)
            case .text(let text):
                try c.encode(Kind.text, forKey: .kind)
                try c.encode(text, forKey: .text)
            case .video(let ref):
                try c.encode(Kind.video, forKey: .kind)
                try c.encode(ref, forKey: .video)
            case .stream(let ref):
                try c.encode(Kind.stream, forKey: .kind)
                try c.encode(ref, forKey: .stream)
            }
        }
    }

    var elements: [ElementData]
    /// Overall transform as [a, b, c, d, tx, ty]; missing/short → identity.
    var transform: [Double]

    /// What `init(from:)` had to skip, and why. Empty for a payload built in memory.
    ///
    /// Decoding this payload is **per element**: one unreadable entry costs that entry and nothing
    /// else. It used to cost the cel — `ProjectStore`'s load wrapped the whole decode in `try?` and
    /// fell back to `VectorCanvas.empty`, so a single field it could not read discarded every stroke,
    /// fill, image and erase element the artist had drawn, silently, and the next save wrote the loss
    /// to disk. That is the failure mode this type is now shaped to make impossible.
    ///
    /// Not `Codable` and deliberately absent from `CodingKeys`: it describes *this decode*, not the
    /// document. Re-encoding a payload that dropped elements writes only the survivors, which is the
    /// honest thing to write — the report exists so the load path can say out loud that it happened
    /// before that point is reached.
    struct DecodeReport: Equatable {
        /// Discriminators this build has no case for, in file order. A project saved by a newer build
        /// and opened by an older one lands here; it is the expected, benign case, and the element
        /// belongs to a feature that does not exist in this binary.
        var unknownKinds: [String] = []
        /// Entries whose kind this build knows but whose payload would not decode: a damaged
        /// element rather than a kind the app does not implement.
        var malformedCount: Int = 0
        /// What each malformed entry *was*, in file order, for the ones whose discriminator was itself
        /// still readable — `"stroke"`, `"fill"`, `"image"`, `"text"`, `"video"`.
        ///
        /// **Shorter than `malformedCount` whenever an entry was broken at the discriminator**, which
        /// is why the two are separate rather than one array with a count. The count is the number the
        /// artist is owed; this is only how much of it can be named.
        ///
        /// It exists so the save prompt can say "2 brush strokes and 1 fill on the Ink layer" rather
        /// than "3 elements failed to decode" — the artist judges the sentence, not the decoder.
        var malformedKinds: [String] = []

        var droppedCount: Int { unknownKinds.count + malformedCount }
        var isClean: Bool { droppedCount == 0 }
    }

    var decodeReport = DecodeReport()

    /// One slot of the persisted `elements` array, decoded so a failure is a *value* rather than a
    /// thrown error.
    ///
    /// Ordinary malformed entries are classified after their decoder has advanced into a slot's
    /// super-decoder. Authoritative placement failures escape: dropping those entries would silently lose ink.
    private struct LossySlot: Decodable {
        enum Outcome {
            case decoded(ElementData)
            case unknownKind(String)
            /// The discriminator, when it was readable — see `DecodeReport.malformedKinds`. Nil when
            /// the entry was broken at the `kind` key itself, or is not an object at all.
            case malformed(String?)
        }
        let outcome: Outcome

        /// Just the discriminator, re-read on its own after a failed decode. A second, one-key pass
        /// over the same slot rather than a value threaded out of the first: `ElementData.init(from:)`
        /// throws from wherever it got to, and the *payload* it was decoding is what failed, so the
        /// `kind` beside it is usually still perfectly good. Reading it costs one `String` on a path
        /// that is already the failure path.
        private enum KindProbe: String, CodingKey { case kind }

        init(from decoder: Decoder) throws {
            do {
                outcome = .decoded(try ElementData(from: decoder))
            } catch let error as ProjectPackageLayout.AddressError {
                throw error
            } catch let error as VectorGeometryCodingError {
                throw error
            } catch let error as VideoFrameMap.CodingError {
                throw error
            } catch ElementData.Failure.unknownKind(let raw) {
                outcome = .unknownKind(raw)
            } catch {
                let kind = try? decoder.container(keyedBy: KindProbe.self).decode(String.self, forKey: .kind)
                outcome = .malformed(kind)
            }
        }
    }

    /// Kind-filtered reads of the display list, mirroring `VectorCanvas`'s compatibility accessors.
    /// Read-only: a caller that needs the order should use `elements(resolvingImages:)`.
    var strokes: [VectorStroke] {
        elements.compactMap { if case .stroke(let stroke) = $0 { return stroke } else { return nil } }
    }
    var fills: [VectorFillElement] {
        elements.compactMap { if case .fill(let fill) = $0 { return fill } else { return nil } }
    }
    var images: [ImageRef] {
        elements.compactMap { if case .image(let ref) = $0 { return ref } else { return nil } }
    }
    var texts: [VectorTextElement] {
        elements.compactMap { if case .text(let text) = $0 { return text } else { return nil } }
    }
    var videos: [VideoRef] {
        elements.compactMap { if case .video(let ref) = $0 { return ref } else { return nil } }
    }
    var streams: [StreamRef] {
        elements.compactMap { if case .stream(let ref) = $0 { return ref } else { return nil } }
    }

    private enum CodingKeys: String, CodingKey {
        case elements, geometryVersion
        /// An advisory carried affine; canvasSpaceElements bakes it into current geometry.
        case transform
    }

    init(elements: [ElementData], transform: [Double]) {
        self.elements = elements
        self.transform = transform
    }

    /// Writes canonical geometry and omits the advisory file transform key. File normalization
    /// belongs to `canvasSpaceElements`, before a runtime canvas is constructed.
    ///
    /// `streamFrameFileNames` is the save's own map of which stream elements it wrote a last-frame
    /// JPEG for (STREAM.md §5.6) — the file name lands in `StreamRef.lastFrameFileName`, and an
    /// element the save wrote nothing for keeps whatever name it was loaded with.
    init(from canvas: VectorCanvas, imageFileNames: [UUID: String],
         streamFrameFileNames: [UUID: String] = [:]) {
        elements = canvas.elements.compactMap { element in
            switch element {
            case .stroke(let stroke): return .stroke(stroke)
            case .fill(let fill): return .fill(fill)
            case .text(let text): return .text(text)
            case .image(let el):
                // An image whose PNG was never written has no name to reference, so it is dropped
                // rather than persisted as a dangling ref.
                guard let name = el.fileName ?? imageFileNames[el.id] else { return nil }
                // The paired PNG reloads as scale 1; express placement in those point units so its
                // larger decoded natural size does not enlarge the picture on the next open.
                return .image(ImageRef(fileName: name, x: el.transform.position.x, y: el.transform.position.y,
                                       scale: Double(el.transform.scale / el.source.descriptor.scale),
                                       rotation: el.transform.rotation,
                                       aspect: el.aspect == 1 ? nil : Double(el.aspect),
                                       stretchAxis: el.stretchAxis == 0 ? nil : Double(el.stretchAxis),
                                       mirrored: el.mirrored ? true : nil,
                                       animationGroupID: el.animationGroupID))
            case .video(let el):
                // **Nothing is dropped here, unlike an image.** A photo's bytes live in a `UIImage`
                // and its file name is minted at the first save, so an image the save could not write
                // has no name to reference; a video's file name is the element's own non-optional
                // field, because a video *is* its file and there is no state in which it has one and
                // not the other.
                return .video(VideoRef(fileName: el.assetFileName,
                                       width: Double(el.naturalSize.width),
                                       height: Double(el.naturalSize.height),
                                       sourceStart: el.sourceStart, sourceEnd: el.sourceEnd,
                                       speed: el.speed,
                                       x: el.transform.position.x, y: el.transform.position.y,
                                       scale: el.transform.scale, rotation: el.transform.rotation,
                                       aspect: Double(el.aspect),
                                       stretchAxis: Double(el.stretchAxis),
                                       mirrored: el.mirrored,
                                       animationGroupID: el.animationGroupID,
                                       mappedFrameRate: el.mappedFrameRate))
            case .stream(let el):
                // Nothing dropped and nothing resolved: the payload is an address, and
                // `displayFrame` is runtime-only.
                return .stream(StreamRef(host: el.host, port: el.port, sourceLabel: el.sourceLabel,
                                         isFrozen: el.isFrozen, rendersInPlace: el.rendersInPlace,
                                         lastFrameFileName: streamFrameFileNames[el.id] ?? el.lastFrameFileName,
                                         width: Double(el.naturalSize.width),
                                         height: Double(el.naturalSize.height),
                                         x: el.transform.position.x, y: el.transform.position.y,
                                         scale: el.transform.scale, rotation: el.transform.rotation,
                                         aspect: Double(el.aspect),
                                         stretchAxis: Double(el.stretchAxis),
                                         mirrored: el.mirrored,
                                         animationGroupID: el.animationGroupID))
            }
        }
        transform = []
    }

    /// **The rule: a broken *element* costs that element; a broken *payload* still throws.**
    ///
    /// The two ordinary damage cases need to stay apart — "this file is not a vector
    /// payload at all" is unsalvageable and worth shouting about, while "this file has an entry I
    /// cannot read" costs one entry and the rest of the drawing is fine. The current container and
    /// geometry owner remain strict; ordinary damaged entries are reported individually.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try VectorGeometryCodingError.preserving {
            guard try c.decode(Int.self, forKey: .geometryVersion) == Self.currentGeometryVersion else {
                throw VectorGeometryCodingError.invalid("unsupported vector geometry version")
            }
        }
        // A missing or unreadable transform costs the transform, not the drawing. `affineTransform`
        // below has always answered `.identity` for anything that is not six numbers and its comment
        // has always said so; it was this line, requiring the key, that could still throw the cel away
        // over it.
        transform = (try? c.decode([Double].self, forKey: .transform)) ?? []

        var slots = try c.nestedUnkeyedContainer(forKey: .elements)
        var decoded: [ElementData] = []
        decoded.reserveCapacity(slots.count ?? 0)
        var report = DecodeReport()
        while !slots.isAtEnd {
            let slot = try LossySlot(from: slots.superDecoder())
            switch slot.outcome {
            case .decoded(let element): decoded.append(element)
            case .unknownKind(let raw): report.unknownKinds.append(raw)
            case .malformed(let kind):
                report.malformedCount += 1
                if let kind { report.malformedKinds.append(kind) }
            }
        }
        elements = decoded
        decodeReport = report
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.currentGeometryVersion, forKey: .geometryVersion)
        var slots = c.nestedUnkeyedContainer(forKey: .elements)
        for element in elements { try element.encode(to: slots.superEncoder()) }
    }

    /// Rebuilds the ordered display list **in canvas coordinates**, turning each `ImageRef` back into
    /// a `VectorImageElement` via `resolveImage`. A ref whose PNG can't be loaded is dropped — the
    /// same `compactMap` behaviour the load path had before, just kept here so ordering logic lives
    /// in one place.
    ///
    /// Normalizes the advisory file affine into canonical elements once, before constructing a
    /// runtime canvas. This boundary preserves accepted file geometry; current saves omit the key.
    /// It follows per-element decoding, so the same ordered survivors are normalized together.
    ///
    /// **`resolvingVideos` has no default value, and that is on purpose.** A default of "resolve
    /// nothing" would compile at every existing call site and silently drop every video element that
    /// reached it — the exact shape of failure this whole type was rebuilt to make impossible. A
    /// caller with no project directory to resolve against says so by passing `{ _ in nil }`, which
    /// is a decision on the page rather than an omission.
    ///
    /// **`resolvingStreamFrames` does have a default, and the asymmetry is deliberate.** A stream
    /// element exists whether or not its last-frame JPEG does (STREAM.md §5.6) — a resolver that
    /// answers nil leaves the element on its placeholder until the laptop answers, and drops
    /// nothing. So a caller with no package directory loses no element by omitting it, which is not
    /// true of the two above.
    func canvasSpaceElements(resolvingImages resolveImage: (ImageRef) throws -> RasterSource?,
                             resolvingVideos resolveVideo: (VideoRef) throws -> URL?,
                             resolvingStreamFrames resolveStreamFrame: (StreamRef) throws -> UIImage? = { _ in nil })
        rethrows -> [VectorElement] {
        let stored = affineTransform
        let rebuilt = try localElements(resolvingImages: resolveImage, resolvingVideos: resolveVideo,
                                    resolvingStreamFrames: resolveStreamFrame)
        guard !stored.isIdentity else { return rebuilt }
        return rebuilt.map { VectorCanvas.mapping($0, throughSimilarity: stored) }
    }

    /// The display list as the file literally holds it, before `affineTransform` is baked in. Private
    /// to the accessor above — nothing outside this type has any business with layer-local geometry.
    private func localElements(resolvingImages resolveImage: (ImageRef) throws -> RasterSource?,
                               resolvingVideos resolveVideo: (VideoRef) throws -> URL?,
                               resolvingStreamFrames resolveStreamFrame: (StreamRef) throws -> UIImage?) rethrows -> [VectorElement] {
        try elements.compactMap { data in
            switch data {
            case .stroke(let stroke): return .stroke(stroke)
            case .fill(let fill): return .fill(fill)
            case .text(let text): return .text(text)
            case .image(let ref):
                guard let image = try resolveImage(ref) else { return nil }
                return .image(VectorImageElement(source: image,
                                                 transform: LayerTransform(position: CGPoint(x: ref.x, y: ref.y),
                                                                           scale: ref.scale, rotation: ref.rotation),
                                                 aspect: CGFloat(ref.aspect ?? 1),
                                                 stretchAxis: CGFloat(ref.stretchAxis ?? 0),
                                                 mirrored: ref.mirrored ?? false,
                                                 fileName: ref.fileName,
                                                 animationGroupID: ref.animationGroupID))
            case .video(let ref):
                // A video whose asset is not in the package is dropped exactly as a placed image
                // whose PNG is missing is — the resolver is the only thing that knows a package
                // directory, and `ProjectStore` counts the loss where it answers nil.
                guard let url = try resolveVideo(ref) else { return nil }
                return .video(VectorVideoElement(
                    assetURL: url, assetFileName: ref.fileName,
                    naturalSize: CGSize(width: ref.width, height: ref.height),
                    sourceStart: ref.sourceStart, sourceEnd: ref.sourceEnd, speed: ref.speed,
                    transform: LayerTransform(position: CGPoint(x: ref.x, y: ref.y),
                                              scale: ref.scale, rotation: ref.rotation),
                    aspect: CGFloat(ref.aspect), stretchAxis: CGFloat(ref.stretchAxis),
                    mirrored: ref.mirrored, animationGroupID: ref.animationGroupID,
                    mappedFrameRate: ref.mappedFrameRate))
            case .stream(let ref):
                // The element needs no file to exist — a resolver answering nil drops nothing. What
                // it answers is STREAM.md §5.6's last picture: the JPEG the last save wrote, so the
                // cel opens looking as it last did rather than on the placeholder, and the
                // coordinator's client reconnects behind it. `UIImage(contentsOfFile:)` decodes on
                // first draw, so the load itself pays a file open and nothing else.
                var element = VectorStreamElement(
                    naturalSize: CGSize(width: ref.width, height: ref.height),
                    host: ref.host, port: ref.port, sourceLabel: ref.sourceLabel,
                    isFrozen: ref.isFrozen, rendersInPlace: ref.rendersInPlace, lastFrameFileName: ref.lastFrameFileName,
                    transform: LayerTransform(position: CGPoint(x: ref.x, y: ref.y),
                                              scale: ref.scale, rotation: ref.rotation),
                    aspect: CGFloat(ref.aspect), stretchAxis: CGFloat(ref.stretchAxis),
                    mirrored: ref.mirrored, animationGroupID: ref.animationGroupID)
                if ref.lastFrameFileName != nil { element.picture = StreamPicture(frame: try resolveStreamFrame(ref)) }
                return .stream(element)
            }
        }
    }

    /// What the *file* said, which since TODO item (12) stage 3 is only ever something an older
    /// build wrote — `canvasSpaceElements(resolvingImages:)` bakes it and nothing writes it back.
    /// Six numbers or nothing: a missing, short or unreadable key is identity, which it has answered
    /// since long before it was load-bearing.
    var affineTransform: CGAffineTransform {
        guard transform.count == 6 else { return .identity }
        return CGAffineTransform(a: CGFloat(transform[0]), b: CGFloat(transform[1]), c: CGFloat(transform[2]),
                                 d: CGFloat(transform[3]), tx: CGFloat(transform[4]), ty: CGFloat(transform[5]))
    }
}

// MARK: - The lasso loop, per element

/// **The lasso loop expressed in the space each element is actually *stored* in.**
///
/// A lasso is drawn over what the artist can see. On an ordinary cel that is also where the ink is
/// stored, so one path answers for every element and this type is a wrapper around it that costs
/// nothing. On a cel a pose channel is carrying (KEYFRAMES.md stage 5), the two spaces come apart:
/// `VectorCanvas.elements` holds the drawing at **rest** and the artist is looking at
/// `CanvasManager.posed(_:through:)`'s derived display list, so a loop tested against the stored
/// geometry answers about ink that is somewhere else on screen. That was silently-wrong selection —
/// see `CanvasManager.lassoLoops(for:atFrame:from:)`, which is the only thing that builds a
/// non-empty `perElement`.
///
/// **Pulling the loop back per element is exactly equivalent to testing the posed geometry, and it
/// is that rather than an approximation.** Every containment and boolean test this feeds —
/// `CGPath.contains`, `intersection`, `subtracting` — commutes with an invertible affine, so
/// `posed(e) ∩ loop` is non-empty exactly when `e ∩ loop·P⁻¹` is. Doing it on the loop is what keeps
/// the split working on stored geometry: a stroke cut in posed space would have to be mapped back
/// sample by sample, and a fill's cut path with it.
///
/// **The bounds are per element too, and the search bounds are the union.** `caught` uses a loop's
/// bounding box as a cheap reject and `splitForLassoMove` uses one to pick stroke candidates out of
/// the index; both have to be the box of the loop that element is actually tested against, and the
/// broad phase has to be a superset of all of them or a posed element would be rejected before it was
/// ever asked.
struct LassoLoops {

    /// The loop as drawn, mapped into the canvas's local space — what every element not named in
    /// `paths` is tested against, which on a resting cel is all of them.
    let loop: CGPath

    /// The union of every distinct loop's bounding box. The broad phase's box, and equal to
    /// `loop.boundingBoxOfPath` when nothing is posed.
    let searchBounds: CGRect

    private let paths: [UUID: CGPath]
    private let boundsByID: [UUID: CGRect]

    /// **The elements this loop answers for, or nil when it answers for all of them** — a Tap
    /// selection's (`Selection.elements`). Every other element is tested against nothing, which every
    /// membership rule reads as "not inside", so the objects the artist tapped are the whole of what the
    /// selection catches and the strokes and fills lying under or inside their outlines are not.
    private let only: Set<UUID>?

    /// The base loop's own box, kept apart from `searchBounds` so an un-posed element on a posed cel
    /// is rejected against the loop it is actually tested with rather than against the union.
    private let loopBounds: CGRect

    /// `perElement` names only the elements whose stored space differs from the drawn one; an empty
    /// dictionary is the ordinary cel and makes every accessor below a dictionary miss.
    init(_ loop: CGPath, perElement: [UUID: CGPath] = [:], only: Set<UUID>? = nil) {
        self.loop = loop
        self.paths = perElement
        self.only = only
        let base = loop.boundingBoxOfPath
        self.loopBounds = base
        // Memoized on the *path object*, because `CanvasManager.lassoLoops` shares one `CGPath`
        // between every element carried by the same pose — so a five-hundred-element cel under one
        // cel channel measures one bounding box rather than five hundred.
        var memo: [ObjectIdentifier: CGRect] = [:]
        var byID: [UUID: CGRect] = [:]
        var union = base
        for (id, path) in perElement {
            let key = ObjectIdentifier(path)
            let box: CGRect
            if let cached = memo[key] {
                box = cached
            } else {
                box = path.boundingBoxOfPath
                memo[key] = box
            }
            byID[id] = box
            union = union.isNull ? box : (box.isNull ? union : union.union(box))
        }
        self.boundsByID = byID
        // The elements a loop answers for are the only ones the broad phase has to find.
        self.searchBounds = only.map { ids in
            ids.reduce(CGRect.null) { $0.union(byID[$1] ?? base) }
        } ?? union
    }

    /// The loop `id` is tested against — nothing at all for an element this loop does not answer for.
    func path(for id: UUID) -> CGPath {
        guard answers(for: id) else { return Self.nothing }
        return paths[id] ?? loop
    }

    /// That loop's bounding box — null for an element this loop does not answer for, which no box
    /// intersects.
    func bounds(for id: UUID) -> CGRect {
        guard answers(for: id) else { return .null }
        return boundsByID[id] ?? loopBounds
    }

    private func answers(for id: UUID) -> Bool { only?.contains(id) ?? true }

    private static let nothing: CGPath = CGMutablePath()
}

extension Array where Element == VectorElement {
    /// **This display list as the document's picture draws it** — a screen stream is reference
    /// (`VectorElement.isReference`) and is left out. The same list, in the same z-order, otherwise.
    var withoutReference: [VectorElement] {
        contains(where: \.isReference) ? filter { !$0.isReference } : self
    }
}

extension VectorCanvasData.VideoRef {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fileName = try c.decode(String.self, forKey: .fileName)
        width = try c.decode(Double.self, forKey: .width)
        height = try c.decode(Double.self, forKey: .height)
        sourceStart = try c.decode(SourceTime.self, forKey: .sourceStart)
        sourceEnd = try c.decode(SourceTime.self, forKey: .sourceEnd)
        speed = try c.decode(Double.self, forKey: .speed)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        scale = try c.decode(Double.self, forKey: .scale)
        rotation = try c.decode(Double.self, forKey: .rotation)
        aspect = try c.decode(Double.self, forKey: .aspect)
        stretchAxis = try c.decode(Double.self, forKey: .stretchAxis)
        mirrored = try c.decode(Bool.self, forKey: .mirrored)
        animationGroupID = try c.decodeIfPresent(UUID.self, forKey: .animationGroupID)
        mappedFrameRate = try c.decodeIfPresent(Int.self, forKey: .mappedFrameRate)
        try VideoFrameMap.validate(sourceStart: sourceStart, sourceEnd: sourceEnd,
            speed: speed, documentFPS: VectorVideoElement.resolvedFrameRate(mappedFrameRate))
    }

    /// Package preflight reads the same timing fields without constructing a canvas or any pixels.
    static func validateTiming(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try VideoFrameMap.validate(sourceStart: c.decode(SourceTime.self, forKey: .sourceStart),
            sourceEnd: c.decode(SourceTime.self, forKey: .sourceEnd),
            speed: c.decode(Double.self, forKey: .speed),
            documentFPS: VectorVideoElement.resolvedFrameRate(c.decodeIfPresent(Int.self, forKey: .mappedFrameRate)))
    }
}


/// Counts every walk of a vector display list into a context — the instrument behind "how many times
/// did that frame bake re-walk each cel", which is a number rather than a timing so it is stable on a
/// loaded machine. One locked increment per walk; a walk is milliseconds.
enum WalkProbe {
    private static let lock = NSLock()
    private static var count = 0
    static func reset() { lock.lock(); count = 0; lock.unlock() }
    static var walks: Int { lock.lock(); defer { lock.unlock() }; return count }
    fileprivate static func record() { lock.lock(); count += 1; lock.unlock() }
}

// MARK: - Leaf tiles (VIEWPORT_RENDER.md §2.3, step V3)

extension VectorCanvas {

    /// **`image` is the native `.full` memo of `plan`** — `install`'s writes, shared with a picture assembled from
    /// leaf tiles. Caller holds `lock`.
    private func memoizeLocked(_ image: UIImage, plan: RenderPlan, footprints: [UUID: CGRect]) {
        cachedImage = image
        if plan.resolution >= 1 {
            pictureList = plan.suppressed.isEmpty ? plan.elements : nil
            pictureFootprints = footprints
        }
        // The base shares the memo's image; a suppressed list cannot seed ordinary appends.
        if plan.suppressed.isEmpty {
            incrementalBase = (image, plan.elementCount)
            appendedSinceBase = 0
        } else {
            dropIncrementalBase()
        }
        // The damage this render just repaired is repaired. Held as `cachedImage` from here, so
        // the *next* region edit adopts it there rather than keeping a second reference alive.
        regionBase = nil
    }

    /// The tile grid a native picture of this canvas at `quality` is cut into. Caller holds `lock`.
    private func leafRevisionLocked(quality: RenderQuality, suppressed: Set<UUID>) -> VectorLeafTiles.Revision {
        VectorLeafTiles.Revision(canvas: residencyID, quality: quality, suppressed: suppressed,
                                 width: Int(size.width.rounded(.up)), height: Int(size.height.rounded(.up)))
    }

    /// **A new native picture of `plan`**: every tile carries its version, and R3 writes the tiles the store does
    /// not hold yet. Caller holds `lock`.
    private func stampNewPictureLocked(_ image: UIImage, plan: RenderPlan) {
        let revision = leafRevisionLocked(quality: .full, suppressed: plan.suppressed)
        guard plan.resolution >= 1, let picture = LayerPicture.of(image)?.picture,
              picture.width == revision.width, picture.height == revision.height else { leafStamps = nil; return }
        leafStamps = LeafStamps(picture: ObjectIdentifier(picture), revision: revision,
                                stamps: VectorLeafTiles.Stamps(all: plan.version), version: plan.version)
        scheduleLeafTileWrites(image)
    }

    /// **`picture` was repaired in place over `patch`** and now holds `plan`'s content: only the tiles under the
    /// patch move. A picture whose stamps this canvas does not hold (or holds for another suppression) loses
    /// them — the next new picture stamps it again. Caller holds `lock`.
    private func stampRepairLocked(_ image: UIImage, picture: LayerPicture, patch: PixelRect, plan: RenderPlan) {
        guard var leaf = leafStamps, leaf.picture == ObjectIdentifier(picture), plan.resolution >= 1,
              leaf.revision == leafRevisionLocked(quality: .full, suppressed: plan.suppressed)
        else { leafStamps = nil; return }
        leaf.stamps.move(patch, to: plan.version, in: leaf.revision)
        leaf.version = plan.version
        leafStamps = leaf
        scheduleLeafTileWrites(image)
    }

    /// The stamps a render of `plan` may assemble its picture from: a whole native `.full` walk of the very
    /// revision the stamps hold. Caller holds `lock`.
    private func leafTilesLocked(for plan: RenderPlan) -> LeafStamps? {
        guard case .full = plan.work, plan.quality == .full, plan.resolution >= 1, let leaf = leafStamps,
              leaf.version == plan.version, leaf.revision == leafRevisionLocked(quality: .full, suppressed: plan.suppressed)
        else { return nil }
        return leaf
    }

    /// What a frozen copy reads its tiles by: the held stamps when they are of the current version, else every
    /// tile stamped with it (a tile walked from these values names exactly them). Caller holds `lock`.
    private func leafLocked(quality: RenderQuality) -> (revision: VectorLeafTiles.Revision, stamps: VectorLeafTiles.Stamps) {
        let revision = leafRevisionLocked(quality: quality, suppressed: _suppressedElementIDs)
        if let leaf = leafStamps, leaf.version == version, leaf.revision == revision { return (revision, leaf.stamps) }
        return (revision, VectorLeafTiles.Stamps(all: version))
    }

    /// **The picture of `plan` made from its leaf tiles** — a decode for each tile on disk, no walk. Nil when one
    /// is missing (dropped from disk, a damaged file): the caller walks. Installed as the memo when the canvas is
    /// still at `plan`, with the same stamps.
    private func assembleFromLeafTiles(_ leaf: LeafStamps, plan: RenderPlan) -> UIImage? {
        let tiles = VectorLeafTiles.shared
        let revision = leaf.revision
        guard tiles.holdsEveryTile(of: revision, stamps: leaf.stamps),
              let picture = LayerPicture.draw(size: plan.size, { _ in true }),
              picture.width == revision.width, picture.height == revision.height else { return nil }
        var complete = true
        picture.fill { pixels, bytesPerRow in
            for row in 0..<revision.rows where complete {
                for column in 0..<revision.columns {
                    let stamp = leaf.stamps.stamp(column: column, row: row, columns: revision.columns)
                    guard let content = tiles.tile(revision, stamp: stamp, column: column, row: row, walk: nil)
                    else { complete = false; break }
                    content.copy(into: pixels, bytesPerRow: bytesPerRow, at: revision.rect(column: column, row: row))
                }
            }
        }
        guard complete else { return nil }
        tiles.noteAssembled()
        let image = picture.image
        lock.lock()
        if version == plan.version, _elements.count == plan.elementCount, _suppressedElementIDs == plan.suppressed {
            memoizeLocked(image, plan: plan, footprints: plan.known)
            leafStamps = LeafStamps(picture: ObjectIdentifier(picture), revision: revision, stamps: leaf.stamps,
                                    version: leaf.version)
        }
        lock.unlock()
        return image
    }

    /// **R3 cuts the stamped picture's tiles the store does not hold into it, straight to disk** — once per
    /// stamp, so a stroke writes the few tiles under it and a new picture writes all of them. Latest wins per
    /// canvas; a tile already held is skipped, so a newer job finishes what a cancelled one left. Reads the
    /// picture a tile at a time under its fence and stops the moment it has been written since: the job of the
    /// newer revision is queued behind it. Caller holds `lock` (only a submit happens here).
    ///
    /// **Only for a canvas a host shows or an answer holds** (`VectorRenderCache.isPinned`): those are the pictures a
    /// one-tap edit's pair reads after the budget let them go. A bake walks every cel of every frame once and stores
    /// the frame, so writing their tiles too would spend R3 and the disk the bakes share on pictures nobody reads
    /// again; a canvas shown later writes its tiles when it is pinned (`writeLeafTilesIfShown`).
    private func scheduleLeafTileWrites(_ image: UIImage) {
        guard let leaf = leafStamps, let held = LayerPicture.of(image), VectorRenderCache.isPinned(self) else { return }
        weak var picture = held.picture
        let shown = held.revision
        let revision = leaf.revision, stamps = leaf.stamps
        VectorLeafTiles.shared.noteCutQueued()
        Scheduler.shared.submit(Job(key: JobKey("VectorLeafTiles.write", residencyID), jobClass: .later,
                                    name: "leaf tiles", work: { context in
            let tiles = VectorLeafTiles.shared
            for row in 0..<revision.rows {
                for column in 0..<revision.columns {
                    try context.checkpoint()
                    let key = revision.key(stamp: stamps.stamp(column: column, row: row, columns: revision.columns),
                                           column: column, row: row)
                    guard tiles.store.state(of: key) == nil else { continue }
                    guard let source = picture else { return }
                    let rect = revision.rect(column: column, row: row)
                    var bytes = [UInt8](repeating: 0, count: rect.byteCount)
                    let current = bytes.withUnsafeMutableBytes { buffer in
                        source.read { now -> Bool in
                            guard now == shown else { return false }
                            source.copy(rect, into: buffer.baseAddress!, bytesPerRow: rect.width * 4)
                            return true
                        }
                    }
                    guard current, let tile = Tile(width: rect.width, height: rect.height, bytes: bytes) else { return }
                    tiles.write(tile, revision, stamp: stamps.stamp(column: column, row: row, columns: revision.columns),
                                column: column, row: row)
                }
            }
        }, land: { _ in }))
    }

    /// **A host has started showing this canvas** (`VectorRenderCache.pin`): the tiles of the picture it holds are
    /// written now if they were not when it was made (the bake made it, unshown).
    func writeLeafTilesIfShown() {
        lock.lock()
        defer { lock.unlock() }
        guard let memo = cachedImage, let leaf = leafStamps, let held = LayerPicture.of(memo),
              ObjectIdentifier(held.picture) == leaf.picture else { return }
        scheduleLeafTileWrites(memo)
    }

    /// Whether the store holds every tile of the picture this canvas last stamped — what a test waits on for R3.
    var holdsEveryLeafTile: Bool {
        lock.lock()
        let leaf = leafStamps
        lock.unlock()
        guard let leaf else { return false }
        return VectorLeafTiles.shared.holdsEveryTile(of: leaf.revision, stamps: leaf.stamps)
    }

    /// **Where each stroke of `visible` paints, and its largest dab** (`VectorStrokeRenderWalk.reach`) — what lets a
    /// tile walk skip every stroke that misses the tile and widen its patch past every dab that touches it. One
    /// geometry walk a stroke, kept per revision by the store (`VectorLeafTiles.reaches`).
    fileprivate static func tileWalkReach(_ visible: [VectorElement]) -> [UUID: VectorLeafTiles.Reach] {
        var reach: [UUID: VectorLeafTiles.Reach] = [:]
        for element in visible {
            if case .stroke(let stroke) = element {
                let walked = VectorStrokeRenderWalk(stroke).reach()
                reach[stroke.id] = VectorLeafTiles.Reach(bounds: walked.bounds, largestDab: walked.largestDab, whole: false)
            } else if let footprint = derivedFootprint(of: element, lowestResolution: 1) {
                reach[element.id] = VectorLeafTiles.Reach(bounds: footprint, largestDab: 0, whole: true)
            }
        }
        return reach
    }

    /// **A run of level-0 tiles walked as one** (§2.3), the whole walk's pixels byte for byte: the display list stamped
    /// into one patch over the run — the whole picture's context moved by whole pixels (`PixelPatch.draw`) — every
    /// stroke whose ink misses the patch skipped, and the patch cut into the run's tiles. A run is consecutive tiles of
    /// one tile row. **Measured, and why a cold band is not walked here** (a 5000² cel of 2,000 strokes, Debug, own
    /// simulator, 21–40 % idle): a whole cold draw walked tile by tile took 12–17 s against one walk's 3 s, since each
    /// tile walks again every stroke that crosses it; a tile row walked as one patch is a picture-sized ask, which
    /// the budget refuses a striped bake (`BakeStripWalkLogicTests`: 32 refusals). So `drawLeafTiles` walks only the
    /// few tiles a held cel is missing, one at a time.
    ///
    /// **The patch is the run widened by the largest dab that touches it**, clamped to the picture, and only the
    /// tiles are kept. CoreGraphics evaluates a radial gradient's rows from where the clip or the bitmap's edge cuts
    /// it, so a gradient dab cut at the patch's edge comes out up to two channel steps from the same dab drawn whole
    /// (the step the strip walk's "within two channel steps" was; MEASURED, swiftc on this Mac: a band whose edge
    /// cuts no dab is exact, one that cuts a dab is not). Widened, every dab that reaches the run is drawn whole,
    /// exactly as in the whole picture, whose own edges are the canvas's. **A path fill is the same** (MEASURED there:
    /// an ellipse whose far side the clip cuts changes two pixels at its near edge), so a fill, image, text or video
    /// that touches the run widens the patch to its whole box — while that box is within a tile of the run. A
    /// larger one is drawn cut at the patch's edge and may differ from the whole picture by a channel step at a few
    /// of its edge pixels: **the one step left, named** (VIEWPORT_RENDER §2.3).
    fileprivate static func walkTiles(_ visible: [VectorElement], reach: [UUID: VectorLeafTiles.Reach], run: [PixelRect],
                                      canvas: (width: Int, height: Int), quality: RenderQuality) -> (tiles: [Tile], dabs: Int)? {
        guard let first = run.first, let last = run.last else { return ([], 0) }
        let span = CGRect(x: first.x, y: first.y, width: last.x + last.width - first.x, height: first.height)
        var largest: CGFloat = 0
        var whole = span
        let widest = span.insetBy(dx: -CGFloat(Tile.side), dy: -CGFloat(Tile.side))
        for element in visible {
            guard let ink = reach[element.id], !ink.bounds.isNull, ink.bounds.intersects(span) else { continue }
            largest = max(largest, ink.largestDab)
            // A fill's (an image's, text's) whole box, while it is within a tile of the run: past that the element
            // is drawn cut, which is exact for most shapes and within a channel step for the rest (named above).
            if ink.whole, widest.contains(ink.bounds.integral) { whole = whole.union(ink.bounds.integral) }
        }
        let margin = Int(largest.rounded(.up)) + 2
        let minX = max(0, min(Int(span.minX) - margin, Int(whole.minX))), minY = max(0, min(Int(span.minY) - margin, Int(whole.minY)))
        let maxX = min(canvas.width, max(Int(span.maxX) + margin, Int(whole.maxX)))
        let maxY = min(canvas.height, max(Int(span.maxY) + margin, Int(whole.maxY)))
        let wide = PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        guard let patch = PixelPatch(rect: wide, scale: 1) else { return nil }
        let clip = CGRect(x: wide.x, y: wide.y, width: wide.width, height: wide.height)
        // Measured footprints are what the walk skips by: a stroke whose dabs all miss the patch.
        let known = reach.mapValues(\.bounds)
        var dabs: Int?
        _ = patch.draw { cg in
            cg.clip(to: clip)
            dabs = drawLocalContent(into: cg, elements: visible, quality: quality, clippedTo: clip, known: known)?.dabCount
            return dabs != nil
        }
        guard let dabs else { return nil }
        var tiles: [Tile] = []
        for rect in run {
            var bytes = [UInt8](repeating: 0, count: rect.byteCount)
            bytes.withUnsafeMutableBytes { out in
                for row in 0..<rect.height {
                    memcpy(out.baseAddress! + row * rect.width * 4,
                           patch.bytes + (rect.y - wide.y + row) * patch.bytesPerRow + (rect.x - wide.x) * 4, rect.width * 4)
                }
            }
            guard let tile = Tile(width: rect.width, height: rect.height, bytes: bytes) else { return nil }
            tiles.append(tile)
        }
        return (tiles, dabs)
    }

    fileprivate static func image(of tile: Tile) -> CGImage? {
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let provider = CGDataProvider(data: Data(tile.bytes) as CFData) else { return nil }
        return CGImage(width: tile.width, height: tile.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: tile.width * 4, space: PixelOps.sRGBColorSpace, bitmapInfo: CGBitmapInfo(rawValue: info),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

extension VectorCanvas.Frozen {

    /// **A band of these values' picture from leaf tiles** (VIEWPORT_RENDER §2.3) — what a strip with no room for
    /// the whole picture draws: the tiles under the clip, read from the store or walked once and kept there, so a
    /// strip reads its apron's tiles instead of walking them again, and the band is the whole picture's pixels.
    /// Nil, with nothing drawn, when the frame is not the picture 1:1 or a tile was refused — the caller walks the
    /// band.
    fileprivate func drawLeafTiles(into cg: CGContext, frameRect: CGRect, quality: RenderQuality) -> Int? {
        let ctm = cg.ctm
        guard VectorLeafTiles.drawsThroughTiles, let leaf, leaf.revision.quality == quality, frameRect.size == size,
              frameRect.minX == frameRect.minX.rounded(), frameRect.minY == frameRect.minY.rounded(),
              ctm.b == 0, ctm.c == 0, abs(ctm.a) == 1, abs(ctm.d) == 1 else { return nil }
        let revision = leaf.revision
        let clip = cg.boundingBoxOfClipPath.offsetBy(dx: -frameRect.minX, dy: -frameRect.minY).integral
        guard !clip.isNull, !clip.isInfinite else { return nil }
        let band = PixelRect(x: Int(clip.minX), y: Int(clip.minY), width: Int(clip.width), height: Int(clip.height))
        let tiles = VectorLeafTiles.shared
        let touched = revision.tiles(touching: band)
        func stamp(_ column: Int, _ row: Int) -> Int { leaf.stamps.stamp(column: column, row: row, columns: revision.columns) }
        let missing = touched.filter { !tiles.holds(revision, stamp: stamp($0.column, $0.row), column: $0.column, row: $0.row) }
        // **Tiles only where they are held** — a shown cel's, cut from its picture (`scheduleLeafTileWrites`), less
        // the few a repair restamped under its patch. A band missing more than a quarter of its tiles is walked as
        // before tiles: walking tiles cold costs 4–5 band walks for the same pixels, since each tile walks again
        // every stroke that crosses it, and a run walked as one patch is a picture-sized ask a tight budget
        // refuses (MEASURED in the doc comment of `walkTiles`). A quarter walked tile by tile is about one band walk.
        if missing.count * 4 > touched.count { return nil }
        let visible = VectorCanvas.visible(elements, suppressing: suppressed)
        var reachTable: [UUID: VectorLeafTiles.Reach]?
        func reach() -> [UUID: VectorLeafTiles.Reach] {
            if let reachTable { return reachTable }
            let made = tiles.reaches(revision, version: version) { VectorCanvas.tileWalkReach(visible) }
            reachTable = made
            return made
        }
        let canvas = (revision.width, revision.height)
        var dabs = 0  // what this draw stamped: a tile already held costs none
        var pieces: [(Tile, PixelRect)] = []
        for (column, row) in touched {
            let rect = revision.rect(column: column, row: row)
            guard let content = tiles.tile(revision, stamp: stamp(column, row), column: column, row: row, walk: {
                guard let alone = VectorCanvas.walkTiles(visible, reach: reach(), run: [rect], canvas: canvas,
                                                         quality: quality) else { return nil }
                dabs += alone.dabs
                return alone.tiles.first
            }) else { return nil }
            switch content {
            case .empty: continue
            case .solid(let pixel): pieces.append((Tile(solid: pixel, width: rect.width, height: rect.height), rect))
            case .pixels(let tile): pieces.append((tile, rect))
            }
        }
        var images: [(CGImage, PixelRect)] = []
        for (tile, rect) in pieces {
            guard let image = VectorCanvas.image(of: tile) else { return nil }
            images.append((image, rect))
        }
        for (image, rect) in images {
            UIImage(cgImage: image, scale: 1, orientation: .up)
                .draw(in: CGRect(x: frameRect.minX + CGFloat(rect.x), y: frameRect.minY + CGFloat(rect.y),
                                 width: CGFloat(rect.width), height: CGFloat(rect.height)))
        }
        return dabs
    }
}
