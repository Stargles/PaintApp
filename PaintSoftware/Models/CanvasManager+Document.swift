import SwiftUI
import UIKit

// MARK: - Document
//
// Whole-canvas operations: resizing the canvas, the drawable padding margin around the artwork, and
// mirroring the canvas. All of them rewrite every cel's buffers in place and so are deliberately not
// undoable. Extracted from CanvasManager.swift as an extension — all state still lives on the class
// itself (see that file's header), so every view binding is unchanged.

/// Which of CANVAS_RESIZE.md §5's three answers a resize gives, and the only thing that differs
/// between them is which ratio `k` is.
///
/// **One value rather than two booleans**, because two of the four states a `(scaleContent, fill)`
/// pair can express do not mean anything: a crop/expand has no Fit-or-Fill question to answer, so
/// `(false, true)` and `(false, false)` are the same resize under two names, and a dialog with two
/// switches can reach a state the model cannot mean. §4 stage 2's "no second code path" is the same
/// statement from the other end.
enum CanvasResizeMode: Equatable, CaseIterable {

    /// `k = 1`. The artwork keeps its own size and the canvas grows around it or crops into it. §5
    /// rule 1's default, because it is the non-destructive one.
    case cropExpand

    /// `k = min(Nw/Ow, Nh/Oh)`. The whole drawing lands inside the new shape; the leftover on the
    /// axis that did not bind is real paper at the document's own background colour, never a painted
    /// band. The owner's *"just scaling the stuff so it fits"*, and the default under scale.
    case scaleToFit

    /// `k = max(Nw/Ow, Nh/Oh)`. The new shape is covered and the overflow hangs off the edges.
    /// **Owner-accepted 2026-08-28** (§6 Q4). Not a second feature and not a rule 11 refusal case:
    /// the map is the one formula with a different choice of ratio, `mapping(_:throughSimilarity:)`
    /// takes it unchanged because it is still a single uniform scale, and nothing is unmappable.
    ///
    /// What it does cost is a second instance of the vector/raster asymmetry (§2): an element that
    /// overflows is *kept*, exactly as any off-canvas element already is, while every raster tier is
    /// cropped destructively, because a raster tier is a buffer of exactly the canvas extent and the
    /// overflow has nowhere to live.
    case scaleToFill

    var scalesContent: Bool { self != .cropExpand }

    /// The mode whose map undoes this one's — **and Fit's inverse is Fill, not Fit**.
    ///
    /// `k = min(rx, ry)` going out, so coming back wants `1/k = max(1/rx, 1/ry)`, which is Fill's
    /// rule on the reversed ratios. Deriving the inverse from `scale != 1` instead (what this file
    /// did while only crop/expand could run) picks Fit both ways and lands a round trip on
    /// `min(1/rx, 1/ry)`, which is `1/max(rx, ry)` — the wrong factor on every aspect change.
    /// Pinned by `CanvasResizeLogicTests.testAScaleOutAndBackReturnsEverySampleToWhereItStarted`.
    var inverted: CanvasResizeMode {
        switch self {
        case .cropExpand: return .cropExpand
        case .scaleToFit: return .scaleToFill
        case .scaleToFill: return .scaleToFit
        }
    }
}

/// CANVAS_RESIZE.md §2's single resize map `M`, computed once and applied to every tier.
///
/// **One map, expressed once.** Not "a draw rect for the raster and a scale factor for the vector":
/// those are the same geometry written twice, and two expressions of one geometry are how they come
/// to disagree. `RasterLayerTexture.flippedImage`'s doc comment sets the precedent for the flip, in
/// as many words — the three raster tiers move *in exact lockstep* or content lands on the wrong
/// side of the canvas relative to the rest.
///
/// A struct rather than four locals inside the resize so the arithmetic is reachable from a headless
/// test without building a document (`CanvasResizeLogicTests`), and so the inverse — which stage 3's
/// undo runs backwards — has one home rather than being re-derived at the point of use.
///
/// ## `k` is the ratio of the **artwork** rects, not of the buffers, and that is a correction
///
/// `oldSize`/`newSize` are **buffer** extents (`CanvasManager.canvasSize`, padding included), because
/// every buffer this map places is a buffer. But the factor is taken over the *artwork* rects —
/// `extent − 2 × padding` — and the placement lands the old artwork rect exactly on the new one.
///
/// At `k == 1` the distinction is invisible and this file said so until stage 2: padding is
/// symmetric, so `(Nw − 2p) − (Ow − 2p) == Nw − Ow` and centring in either space gives the same
/// offset. Under scale the two disagree, and the buffer reading is the wrong one. On a document with
/// 10 pt of padding, growing the artwork from 100 to 200 gives a buffer ratio of `220/120 = 1.833`
/// where the artist typed a number meaning 2: their drawing would come out 183 pt wide, inside a
/// margin that had silently grown to 18.33. That is exactly the "two Actions controls fighting over
/// one number" §6 Q3 rejected, arriving through the scale arm instead of through the fields.
///
/// The consequence, stated rather than hidden: with padding, a Fit places `k × oldBuffer`, which is
/// *larger* than the new buffer by `2p(k − 1)`. Ink the artist drew out in the old margin can
/// therefore overflow even under Fit — the same crop Fill applies to everything, applied to the
/// margin only. §5 rule 9 is what chooses this: the padding is a working margin in canvas points and
/// never scales, so it is the artwork that has to land where the artist asked.
struct CanvasResizeMap: Equatable {

    let oldSize: CGSize
    let newSize: CGSize

    /// The margin `canvasSize` already includes on every side, held because the artwork ratio above
    /// needs it. Unchanged by the resize (§5 rule 9); `setCanvasPadding` is the one caller that moves
    /// it, and it is always `.cropExpand`, where the value cancels out of the arithmetic entirely.
    let padding: CGFloat

    let mode: CanvasResizeMode

    /// The letterbox factor: `min` under Fit, `max` under Fill, exactly `1` under crop/expand.
    let scale: CGFloat

    /// Where the old canvas's origin lands in the new one. Centred, matching `setCanvasPadding`'s
    /// long-standing placement, and because a drawing on a canvas being grown belongs in the middle
    /// of the larger one.
    let offset: CGPoint

    /// - Parameters:
    ///   - oldSize: the buffer extent the document has now.
    ///   - newSize: the buffer extent it is becoming.
    ///   - padding: `CanvasManager.canvasPadding`, which both extents already include.
    ///   - mode: see `CanvasResizeMode`.
    init(from oldSize: CGSize, to newSize: CGSize, padding: CGFloat = 0, mode: CanvasResizeMode) {
        // **Deliberately unclamped, and a clamp here is a real bug rather than defensiveness.** At
        // `k == 1` the two artwork terms appear only as a difference, which is the buffer difference
        // whatever `p` is — including a `p` larger than half the canvas, which `setCanvasPadding`'s
        // own range permits on a small document. Clamping each to zero first would make that
        // difference zero and place the content at the origin instead of centred.
        let oldArtwork = CGSize(width: oldSize.width - 2 * padding, height: oldSize.height - 2 * padding)
        let newArtwork = CGSize(width: newSize.width - 2 * padding, height: newSize.height - 2 * padding)

        var k: CGFloat = 1
        if mode.scalesContent,
           oldArtwork.width > 0, oldArtwork.height > 0, newArtwork.width > 0, newArtwork.height > 0 {
            let rx = newArtwork.width / oldArtwork.width
            let ry = newArtwork.height / oldArtwork.height
            k = mode == .scaleToFill ? max(rx, ry) : min(rx, ry)
        }

        // The old artwork rect starts at `(p, p)` in the old buffer and the new one starts at `(p, p)`
        // in the new buffer, so the centring happens *inside* the artwork: `M(p) = p + slack/2`, and
        // `d = M(p) − k·p`.
        var dx = padding + (newArtwork.width - k * oldArtwork.width) / 2 - k * padding
        var dy = padding + (newArtwork.height - k * oldArtwork.height) / 2 - k * padding
        // **Whole points when `k == 1`, and deliberately not when it isn't.** A bitmap drawn at a
        // half-point offset is filtered, so a crop/expand that did not round would be a lossy
        // operation pretending not to be. Under scale the draw is a resample anyway, and rounding
        // there would put the raster tier half a point from the vector tier on the same cel — the one
        // thing that must not happen. §5 rule 4.
        if k == 1 { dx.round(); dy.round() }
        self.oldSize = oldSize
        self.newSize = newSize
        self.padding = padding
        self.mode = mode
        self.scale = k
        self.offset = CGPoint(x: dx, y: dy)
    }

    /// Where the old canvas's whole extent lands in the new one — the `placing:` rect every raster
    /// and vector primitive draws into.
    var contentRect: CGRect {
        CGRect(x: offset.x, y: offset.y, width: scale * oldSize.width, height: scale * oldSize.height)
    }

    /// `M` itself: a point `p` of the old canvas maps to `k·p + d`.
    ///
    /// `.scaledBy` *after* `translationX:` is the spelling that means **scale first, then
    /// translate**; the other order reads identically and is wrong.
    var transform: CGAffineTransform {
        CGAffineTransform(translationX: offset.x, y: offset.y).scaledBy(x: scale, y: scale)
    }

    func apply(_ point: CGPoint) -> CGPoint { point.applying(transform) }

    /// The resize that undoes this one.
    ///
    /// At `k == 1` this is **exactly** the identity when composed: `Double.rounded()` rounds half away
    /// from zero, which is symmetric about zero, so `((Ow − Nw)/2).rounded() == −((Nw − Ow)/2).rounded()`
    /// even when the difference is odd. Pinned by
    /// `CanvasResizeLogicTests.testCropExpandOutAndBackIsExactlyTheIdentity`. Under scale the geometry
    /// returns to within float noise and the *pixels* do not — CANVAS_RESIZE.md §2's permanent
    /// vector/raster asymmetry, which stage 3's undo has to announce rather than hide.
    ///
    /// **The mode flips**, for the reason `CanvasResizeMode.inverted` gives: Fit out is Fill back.
    var inverse: CanvasResizeMap {
        CanvasResizeMap(from: newSize, to: oldSize, padding: padding, mode: mode.inverted)
    }

    /// Whether `inverse` would bring the **raster** tiers back bit-exact — CANVAS_RESIZE.md §2's
    /// permanent vector/raster asymmetry, asked of one particular resize rather than of the mode.
    ///
    /// The vector tier is never in question: geometry through a similarity is exact both ways, to the
    /// 1.3e-13 pt `mapping(_:throughSimilarity:)`'s own doc measures. The raster tier loses in two
    /// ways, and **crop/expand reaches the second**, which is why this is not simply `scale != 1`:
    ///
    ///  * a scale **resamples** — `draw(in:)` filters, a downscale discards pixels and the inverse
    ///    upscale invents them;
    ///  * any placement whose content rect leaves the new buffer **crops**, and a crop is
    ///    irreversible whatever the factor. Growing a canvas is exactly reversible and shrinking one
    ///    is not, under the very same mode.
    ///
    /// This is the predicate §5 rule 10's notice fires on, together with "and there were pixels
    /// there to lose": a document whose raster tiers are all blank — which is what the owner's own
    /// packages measure as (PERFORMANCE.md item 14) — has an exactly invertible resize and must not
    /// be told otherwise.
    var losesRasterFidelity: Bool {
        if scale != 1 { return true }
        return !CGRect(origin: .zero, size: newSize).contains(contentRect)
    }
}

/// Reflection across the centre of the artwork and its symmetric padding.
private struct CanvasReflection {
    let horizontal: Bool
    let size: CGSize

    var transform: CGAffineTransform {
        horizontal
            ? CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: size.width, ty: 0)
            : CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
    }

    func pose(_ pose: PoseQuad) -> PoseQuad {
        let reflected = pose.corners.mapped(by: transform)
        let corners = horizontal
            ? Quad(reflected.p1, reflected.p0, reflected.p3, reflected.p2)
            : Quad(reflected.p3, reflected.p2, reflected.p1, reflected.p0)
        return PoseQuad(box: pose.box.applying(transform), corners: corners)
    }

    func track(_ track: TransformTrack) -> TransformTrack {
        var reflected = track
        reflected.box = track.box.applying(transform)
        let position: PoseComponents.Component = horizontal ? .x : .y
        let perspective: PoseComponents.Component = horizontal ? .perspectiveX : .perspectiveY
        let extent = Double(horizontal ? size.width : size.height)
        reflected.setCurve(track.curves[position]?.mappingValues(scale: -1, offset: extent), for: position)
        for component in [.rotation, .skew, perspective] {
            reflected.setCurve(track.curves[component]?.mappingValues(scale: -1, offset: 0), for: component)
        }
        return reflected
    }

    /// Reverse the reflected axis of the implicit, positive-step rest grid. An interpolation
    /// lattice's output shares document coordinates, while a Liquify capture outputs into the
    /// frozen space of the original brush field.
    func lattice(_ lattice: Lattice, mapVertices: Bool) -> Lattice {
        func reversedIndex(_ index: Int, columns: Int, rows: Int) -> Int {
            let column = index % columns
            let row = index / columns
            return horizontal ? row * columns + (columns - 1 - column) : (rows - 1 - row) * columns + column
        }

        let farCorner = lattice.vertexIndex(col: horizontal ? lattice.cols : 0,
                                           row: horizontal ? 0 : lattice.rows)
        let map = transform
        let vertices = lattice.vertices.indices.map { index in
            let source = lattice.vertices[reversedIndex(index, columns: lattice.cols + 1, rows: lattice.rows + 1)]
            return mapVertices ? source.applying(map) : source
        }
        let activeCells = Set(lattice.activeCells.map {
            reversedIndex($0, columns: lattice.cols, rows: lattice.rows)
        })
        return Lattice(cols: lattice.cols, rows: lattice.rows,
                       restOrigin: lattice.restVertex(at: farCorner).applying(map),
                       restCellSize: lattice.restCellSize, vertices: vertices, activeCells: activeCells)
    }

    func recipe(_ recipe: InterpolationRecipe) -> InterpolationRecipe {
        var reflected = recipe
        for index in reflected.groups.indices {
            reflected.groups[index].lattices = reflected.groups[index].lattices.map { lattice($0, mapVertices: true) }
        }
        for index in reflected.deformations.indices {
            let captures = reflected.deformations[index].captures
            reflected.deformations[index].captures = captures.map { original in
                var capture = original
                capture.lattice = lattice(capture.lattice, mapVertices: false)
                return capture
            }
        }
        for index in reflected.localEdits.indices {
            let edit = reflected.localEdits[index]
            if case .stroke(let stroke) = VectorCanvas.mapping(.stroke(edit.stroke), throughSimilarity: transform) {
                reflected.localEdits[index].stroke = stroke
            }
        }
        return reflected
    }

    func reflectPose(in layer: inout Layer) {
        guard var layerPose = layer.transform else { return }
        layerPose.pose = pose(layerPose.pose)
        layerPose.track = track(layerPose.track)
        layerPose.baseline = layerPose.baseline.map(pose)
        layer.transform = layerPose

        // Rotation changes handedness. Shake uses signed amplitudes with the same noise seed.
        layer.rotateSpeed.negate()
        layer.shakeRotation.negate()
        if horizontal { layer.shakeX.negate() } else { layer.shakeY.negate() }
        for channel in [TargetChannel.rotateSpeed, .shakeRotation, horizontal ? .shakeX : .shakeY] {
            layer.channelTracks[channel.id] = layer.channelTracks[channel.id]?.mappingValues(scale: -1, offset: 0)
            layer.channelBaselines[channel.id] = layer.channelBaselines[channel.id].map { -$0 }
        }
    }
}

extension InterpolationRecipe {

    /// This recipe with every piece of geometry it owns carried through `M` — CANVAS_RESIZE.md §1's
    /// interpolation rows, in both arms.
    ///
    /// An in-between's *content* is derived and so there is nothing here to redraw. What there is, is
    /// the space it is derived **through**: a `Lattice`'s `restOrigin` and `vertices` are canvas
    /// points, and a lattice left behind while the keyframes it interpolates moved would re-pose the
    /// drawing relative to a grid that no longer sits over it.
    ///
    /// **`LocalEdit.stroke` moves too, and moves exactly once.** Its samples are in the lattice's
    /// *rest* space (`Lattice.carriedToRest`), which is a grid laid out in canvas coordinates — so
    /// moving the grid without moving the stroke would slide the stroke into different cells. Putting
    /// both through the same `M` is what "it moves with the lattice" means. The trap §1 names is the
    /// other error: mapping it a second time in canvas space, on top of the lattice it already rode
    /// through. It goes through `mapping(_:throughSimilarity:)` and not through a bare point map for
    /// the reason that function exists — under a scale the stroke's *width* has to travel with its
    /// samples, and a rest-space stroke is re-stamped by the evaluator exactly like any other.
    ///
    /// **`restCellSize` is the one scalar the scale arm added, and it is a length**: the rest grid is
    /// `cols × rows` cells of that size laid out from `restOrigin`, so leaving it behind while the
    /// vertices scaled would make `embedInRest`'s closed form disagree with the vertex array it is
    /// meant to describe. `cols`, `rows`, `activeCells`, `t`, `spacing`, `guideIDs` and `references`
    /// carry no canvas geometry — cell topology, normalised time and identities — and are untouched.
    func mapped(through map: CanvasResizeMap) -> InterpolationRecipe {
        let t = map.transform
        guard !t.isIdentity else { return self }
        let k = map.scale
        var moved = self
        moved.groups = groups.map { binding in
            var binding = binding
            binding.lattices = binding.lattices.map { lattice in
                Lattice(cols: lattice.cols, rows: lattice.rows,
                        restOrigin: lattice.restOrigin.applying(t),
                        restCellSize: lattice.restCellSize * k,
                        vertices: lattice.vertices.map { $0.applying(t) },
                        activeCells: lattice.activeCells)
            }
            return binding
        }
        // Keep the native brush field and capture vertices untouched. Moving only the rest
        // grid conjugates the captured point field through the resize, preserving selection taper.
        moved.deformations = deformations.map { deformation in
            var deformation = deformation
            deformation.captures = deformation.captures.map { capture in
                var capture = capture
                let lattice = capture.lattice
                capture.lattice = Lattice(cols: lattice.cols, rows: lattice.rows,
                    restOrigin: map.apply(lattice.restOrigin), restCellSize: lattice.restCellSize * k,
                    vertices: lattice.vertices, activeCells: lattice.activeCells)
                return capture
            }
            return deformation
        }
        moved.localEdits = localEdits.map { edit in
            var edit = edit
            if case .stroke(let stroke) = VectorCanvas.mapping(.stroke(edit.stroke), throughSimilarity: t) {
                edit.stroke = stroke
            }
            return edit
        }
        return moved
    }
}

/// Whether a scale would move any stroke in the document **across** `BrushStamper.stampSpacing`'s
/// 1 pt floor — the one sentence CANVAS_RESIZE.md §2 asks the dialog to say, and the one place the
/// spec does anything at all about the floor.
///
/// The floor is absolute in canvas points and does not scale: below
/// `size × the spacing output == 1` the dab spacing stops tracking the brush size, so the scaled stroke
/// gets a different dab count for the same ink. Three of the five built-ins are already inside it at
/// their shipping default size (Hard Round below 20 pt, Pencil below 25, Pen below 33.3), so this is
/// the ordinary case rather than a hairline one, and it binds on an upscale as much as on a shrink.
/// The engine is deliberately not changed — §2 sets out the three fixes and rejects all of them —
/// so what is owed is that the artist is told once, at the moment they choose.
///
/// **A sorted list of thresholds rather than a boolean per candidate scale**, because the dialog asks
/// this on every keystroke and the document is 300–1000 cels: the walk happens once when the sheet
/// opens and each answer after that is a binary search. A stroke with threshold `s` crosses at factor
/// `k` exactly when `(s < 1) != (s·k < 1)`, which rearranges to `s ∈ [min(1, 1/k), max(1, 1/k))` —
/// one half-open interval, whichever side of 1 the scale is on.
struct SpacingFloorSurvey: Equatable {

    /// `size × the spacing output` for every re-stamped stroke in the document, ascending.
    let thresholds: [CGFloat]

    init(thresholds: [CGFloat]) { self.thresholds = thresholds.sorted() }

    func isCrossed(byScaling k: CGFloat) -> Bool {
        guard k > 0, k != 1, !thresholds.isEmpty else { return false }
        let lower = min(1, 1 / k)
        let upper = max(1, 1 / k)
        var lo = 0, hi = thresholds.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if thresholds[mid] < lower { lo = mid + 1 } else { hi = mid }
        }
        return lo < thresholds.count && thresholds[lo] < upper
    }
}

/// What a canvas resize refused to carry — CANVAS_RESIZE.md §5 rule 11, in the artist's terms.
///
/// **A refusal, not a report of damage already done.** The rule is *never a partial resize*: a
/// document with one element the map cannot carry comes out with that element sitting at its old
/// coordinates while everything else moved, which is a silent corruption of the drawing rather than
/// an error. So the whole operation declines and says what stopped it, in the style
/// `VectorCanvasData.DecodeReport` already established for the load path.
struct CanvasResizeRefusal: Equatable {

    /// One entry per element the map could not carry, in document order — the element's kind, the
    /// same vocabulary `DecodeReport.malformedKinds` uses (`"fill"`, `"stroke"`, `"image"`,
    /// `"text"`).
    let kinds: [String]

    var count: Int { kinds.count }

    /// "3 fills", or "2 fills and 1 image" — grouped in first-seen order and pluralised, because the
    /// artist judges the sentence and "3 elements failed" is not one.
    var phrase: String {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for kind in kinds {
            if counts[kind] == nil { order.append(kind) }
            counts[kind, default: 0] += 1
        }
        let parts = order.map { kind -> String in
            let n = counts[kind] ?? 0
            return "\(n) \(kind)\(n == 1 ? "" : "s")"
        }
        guard let last = parts.last else { return "nothing" }
        guard parts.count > 1 else { return last }
        return parts.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// One pre-flight walk of the document: whether the resize may run at all, and how long its walk
/// will block for.
///
/// **Both answers come from the same walk because both are the same walk.** The validation §2 asks
/// for is a decode of every fill's archived path; the cost estimate needs to know which cels carry
/// raster pixels; each is a pass over every cel of every layer and there is no reason to make two.
///
/// It is taken *after* `commitAllInteractiveState()` and before anything is written, so what it
/// audits is exactly the display list the mutation will walk.
struct CanvasResizeAudit: Equatable {

    /// Cels whose two raster tiers are both empty — no backing bitmap, no `bakedImage`.
    /// `RasterLayerTexture.resized(to:placing:)` early-outs on these and allocates
    /// nothing, so their whole cost is the vector arm.
    var blankCels: Int = 0

    /// Cels carrying at least one raster tier with pixels in it. These pay a canvas-sized redraw
    /// (two or three of them, where the fill and baked tiers are also present).
    var inkedCels: Int = 0

    /// The kinds of every element `VectorCanvas.canBeMapped` refused, in document order. Empty is
    /// the ordinary case and the only one that may proceed.
    var unmappableKinds: [String] = []

    var celCount: Int { blankCels + inkedCels }

    var canProceed: Bool { unmappableKinds.isEmpty }

    var refusal: CanvasResizeRefusal { CanvasResizeRefusal(kinds: unmappableKinds) }

    // MARK: The cost model

    // **MEASURED 2026-08-28**, `PerfBaselineTests.testWhereACanvasResizeSpendsItsTimeOnAVectorDocument`
    // — 4 layers × 8 cels at 2048×1024 ↔ 1024×512, cels carrying 190 strokes × 46 samples (the
    // owner's own measured density), best of three, **Debug, simulator, 57.3% idle**. CANVAS_RESIZE.md
    // §2's split carries the table and its provenance.
    //
    // **These are ceilings and that is the direction to be wrong in.** Debug on a simulator is slower
    // than Release on the device, so the estimate over-predicts, so the busy state is shown slightly
    // more often than it is strictly needed. The other error — a freeze the artist was not told
    // about — is the one §5 rule 15 explicitly refuses to license.

    /// A cel whose raster tiers are blank: the vector walk and nothing else. 97% of this is
    /// `drawn`'s per-stroke array churn (§2), not the similarity arithmetic.
    static let blankCelSeconds: Double = 0.0009
    /// A cel with raster content, placed at its own size — a copy, no filtering.
    static let inkedCropCelSeconds: Double = 0.0044
    /// The same cel resampled into a rect of a different size. Twice the crop, and **not because of
    /// `interpolationQuality`**: forcing `.default` in both primitives measured 2.28×, no cheaper.
    static let inkedScaleCelSeconds: Double = 0.0088

    /// Historical per-cel estimate used to announce known expensive geometry/landing work before
    /// it starts. Raster preparation now also includes durable off-main PNG work; this estimate is
    /// not a bound on that worker's duration.
    func predictedSeconds(scaling: Bool) -> Double {
        Double(blankCels) * Self.blankCelSeconds
            + Double(inkedCels) * (scaling ? Self.inkedScaleCelSeconds : Self.inkedCropCelSeconds)
    }

    /// Known costly work is announced immediately; otherwise the presenter waits this long before
    /// announcing an operation that is still preparing. The safety lock never waits for this.
    static let announceAboveSeconds: Double = 0.2

    func needsAnnouncing(scaling: Bool) -> Bool {
        predictedSeconds(scaling: scaling) >= Self.announceAboveSeconds
    }
}

/// A resize decided but not yet performed: the one map, and what the pre-flight walk found.
///
/// Split from the mutation so the *decision* — refuse, announce, or just do it — is made once, from
/// one walk, and so the announced path can put its spinner on screen between the two halves without
/// auditing the document twice.
struct CanvasResizePlan: Equatable {
    let map: CanvasResizeMap
    let audit: CanvasResizeAudit
    /// Preserved literally through the resize (§5 rule 9); carried here so the undo step's inverse
    /// walk restores the value the document had rather than whichever one is live when it runs.
    let padding: CGFloat
}

/// Immutable inputs for the existing whole-canvas operations. Source handles pin versions without
/// decoding them; the background walk never reads mutable cels, layers or vector canvases.
struct CanvasPixelTransformInput {
    struct CelInput {
        let layerID: UUID
        let celID: UUID
        let startFrame: Int
        let frameCount: Int
        let identity: CelContentIdentity
        let raster: RasterSource?
        let baked: RasterSource?
        let strokeCount: Int
    }
    enum Operation {
        case resize(size: CGSize, content: CGRect)
        case flip(horizontal: Bool)
    }
    struct CelOutput {
        let layerID: UUID
        let celID: UUID
        let raster: RasterSource?
        let baked: RasterSource?
        let strokeCount: Int
    }
    struct Prepared {
        let input: CanvasPixelTransformInput
        let cels: [CelOutput]
    }
    let projectID: UUID
    let size: CGSize?
    let layerIDs: [UUID]
    let cels: [CelInput]

    init(_ manager: CanvasManager) {
        projectID = manager.projectID
        size = manager.canvasSize
        layerIDs = manager.layers.map(\.id)
        cels = manager.layers.flatMap { layer in
            layer.cels.map { cel in
                CelInput(layerID: layer.id, celID: cel.id, startFrame: cel.startFrame, frameCount: cel.frameCount,
                         identity: CelContentIdentity(cel), raster: cel.raster.snapshot(), baked: cel.bakedImage,
                         strokeCount: cel.raster.strokeCount)
            }
        }
    }

    func stillMatches(_ manager: CanvasManager) -> Bool {
        guard projectID == manager.projectID, size == manager.canvasSize,
              layerIDs == manager.layers.map(\.id) else { return false }
        let current = manager.layers.flatMap { layer in layer.cels.map { (layer.id, $0) } }
        return current.count == cels.count && zip(cels, current).allSatisfy { old, new in
            old.layerID == new.0 && old.celID == new.1.id && old.startFrame == new.1.startFrame
                && old.frameCount == new.1.frameCount && old.identity == CelContentIdentity(new.1)
        }
    }

    func prepare(_ operation: Operation) -> Result<Prepared, RasterResidency.Failure> {
        ProjectStore.serializingPackageMutation {
            var outputs: [CelOutput] = []
            for cel in cels {
                let result: Result<CelOutput, RasterResidency.Failure> = autoreleasepool {
                    func transform(_ source: RasterSource?) throws(RasterResidency.Failure) -> RasterSource? {
                        guard let source else { return nil }
                        let changed: RasterSource
                        switch operation {
                        case .resize(let size, let content): changed = try source.resized(to: size, placing: content).get()
                        case .flip(let horizontal): changed = try source.flipped(horizontal: horizontal).get()
                        }
                        // One output at a time on the existing serializer, never a 1000-image walk.
                        _ = try changed.prepareForSave().get()
                        _ = changed.releaseResidentPixels()
                        return changed
                    }
                    do throws(RasterResidency.Failure) {
                        return .success(CelOutput(layerID: cel.layerID, celID: cel.celID,
                            raster: try transform(cel.raster), baked: try transform(cel.baked), strokeCount: cel.strokeCount))
                    } catch { return .failure(error) }
                }
                switch result {
                case .success(let output): outputs.append(output)
                case .failure(let error): return .failure(error)
                }
            }
            return .success(Prepared(input: self, cels: outputs))
        }
    }
}

extension CanvasManager {

    // MARK: - Resize (CANVAS_RESIZE.md stages 1, 2 and 3)

    /// What one resize step charges against `UndoHistory`'s byte budget.
    ///
    /// **A flat number, and that is a correction to CANVAS_RESIZE.md §2 rather than a shortcut.**
    /// That section sizes this step as `4096` flat *plus* `Σ elements.count × 512` for the vector
    /// arms, on the stated ground that "the closures retain the old `VectorCanvas` objects, whose
    /// real cost is the elements", and warns that at 800 cels × 1000 elements the ~410 MiB would
    /// evict the very step that recorded it. Neither is true of the step this file records: its undo
    /// is the **inverse resize, recomputed**, not a restoration of captured state, so the two
    /// closures capture a `CanvasResizeMap` (six scalars), one `CGFloat`, and a weak `self` — no
    /// canvas, no element array, no pixels. The retained cost is O(1) in the document, and the term
    /// §2 was worried about is not owed at all.
    ///
    /// `4096` rather than the true few hundred bytes: it is the flat structural charge every other
    /// non-pixel step in the app already uses (`CanvasManager+Undo`, `CanvasManager+LassoMove`), and
    /// making the cheapest step in the app cheaper still buys nothing.
    static let resizeUndoCostBytes = 4096

    /// The artwork rect the artist is looking at: `canvasSize` inset by `canvasPadding` on every side.
    ///
    /// Nil before a canvas exists. **This is the number the resize dialog shows and takes**, per §5
    /// rule 9 (owner-confirmed 2026-08-28): the padding is a working margin the artist set with a
    /// *separate* control, so it is preserved literally in canvas points and never scales, and the
    /// typed width/height therefore mean the artwork. The alternative — the typed number being the
    /// buffer, with padding eating into it — makes the two Actions controls fight over one number in
    /// a way neither of them shows.
    var artworkSize: CGSize? {
        artworkRect?.size
    }

    /// The artwork rect in canvas coordinates: the paper, inset from the buffer's edge by the padding.
    /// **Not `CGRect(origin: .zero, size: artworkSize)`**, which is the same size in the wrong place
    /// whenever there is padding — the origin is the padding, on both axes. Nil before a canvas exists.
    var artworkRect: CGRect? {
        guard let canvasSize else { return nil }
        let width = max(1, canvasSize.width - 2 * canvasPadding)
        let height = max(1, canvasSize.height - 2 * canvasPadding)
        return CGRect(x: (canvasSize.width - width) / 2, y: (canvasSize.height - height) / 2,
                      width: width, height: height)
    }

    /// What `resizeCanvas(to:)` will accept for an artwork dimension, given the padding already on
    /// this document.
    ///
    /// **Not simply `1...maxCanvasExtent`, and the difference is the padding.** `canvasSize` includes
    /// the margin, and `maxCanvasExtent` bounds `canvasSize` — so on a document with 1024 pt of
    /// padding the largest *artwork* that fits is `maxCanvasExtent` − 2048 (4200 − 2048 today).
    /// `CanvasSizePickerView` needs no such inset because it creates a document with no padding at
    /// all. Clamping rather than refusing, for the same reason the padding slider clamps: the artist
    /// gets the largest thing that fits, not an error.
    var resizableArtworkExtentRange: ClosedRange<CGFloat> {
        1...max(1, Self.maxCanvasExtent - 2 * canvasPadding)
    }

    /// Every stroke in the document reduced to the one number the dab-spacing floor is about — one
    /// walk, taken when the resize sheet opens, so the sentence it feeds costs a binary search per
    /// keystroke instead of a document walk. See `SpacingFloorSurvey`.
    ///
    /// **Vector strokes only, and `LocalEdit`s among them.** The floor is about *re-stamping*, and a
    /// raster tier is resampled rather than re-stamped: its pixels are already ink and go through
    /// `draw(in:)` whatever the brush was. A `LocalEdit`'s stroke lives in a lattice's rest space and
    /// is re-stamped by the evaluator exactly like any other, so it counts.
    var spacingFloorSurvey: SpacingFloorSurvey {
        var thresholds: [CGFloat] = []
        for layer in layers {
            for cel in layer.cels {
                if let vector = cel.vector {
                    for element in vector.elements {
                        guard case .stroke(let stroke) = element else { continue }
                        thresholds.append(stroke.size * CGFloat(stroke.brush.dab.spacing))
                    }
                }
                for edit in cel.interpolation?.localEdits ?? [] {
                    thresholds.append(edit.stroke.size * CGFloat(edit.stroke.brush.dab.spacing))
                }
            }
        }
        return SpacingFloorSurvey(thresholds: thresholds)
    }

    /// Resizes the whole document to an arbitrary artwork rectangle — the Actions menu's "Resize
    /// Canvas". CANVAS_RESIZE.md stages 1 and 2.
    ///
    /// **Exactly `setCanvasPadding`'s contract with an arbitrary rectangle instead of a symmetric
    /// margin**, and literally the same loop: both entry points call `performCanvasResize` below.
    /// Every content tier of every cel of every layer moves, plus document-level guides; transient
    /// state is baked and discarded; `history` is cleared and this is not undoable; it runs
    /// synchronously on the main actor. Undo, off-main work and a busy modal are stage 3 and are
    /// deliberately absent rather than forgotten.
    ///
    /// `newArtworkSize` is the **artwork** rect (see `artworkSize`); the buffer becomes
    /// `newArtworkSize + 2 × canvasPadding`, and `canvasPadding` itself does not move — under either
    /// mode, which is what makes the scale factor an artwork ratio (see `CanvasResizeMap`).
    ///
    /// - Parameter mode: crop/expand (the default and the non-destructive one), or Fit or Fill.
    /// - Returns: whether the document changed.
    @discardableResult
    func resizeCanvas(to newArtworkSize: CGSize, mode: CanvasResizeMode = .cropExpand) -> Bool {
        guard let plan = planResize(to: newArtworkSize, mode: mode) else { return false }
        return commitResize(plan)
    }

    /// The Resize button's entry point. Raster pixels are prepared durably off-main, then all
    /// document changes land synchronously inside LatestWins. Preparation locks edits and saves
    /// immediately, while DrawingView delays progress for short jobs. The audit announces known
    /// expensive geometry/landing work early, including native-only documents.
    func resizeCanvasAnnouncingProgress(to newArtworkSize: CGSize, mode: CanvasResizeMode = .cropExpand) {
        guard !isUpdatingCanvas, let plan = planResize(to: newArtworkSize, mode: mode) else { return }
        guard plan.audit.canProceed else {
            raise(.resizeRefused(plan.audit.refusal))
            return
        }
        let announceImmediately = plan.audit.needsAnnouncing(scaling: plan.map.mode.scalesContent)
        if plan.audit.inkedCels > 0 {
            prepareCanvasPixels(.resize(size: plan.map.newSize, content: plan.map.contentRect),
                                announceImmediately: announceImmediately) { [weak self] prepared in
                guard let self else { return }
                _ = self.commitResize(plan, preparedPixels: prepared)
            }
        } else {
            // Native-only geometry has no PNG work. A small walk finishes in this actor turn.
            guard announceImmediately else { commitResize(plan); return }
            let id = UUID()
            canvasUpdatePhase = .announced(id)
            Task { @MainActor [weak self] in
                await Task.yield()
                guard let self, self.canvasUpdatePhase.operationID == id else { return }
                defer { self.canvasUpdatePhase = .idle }
                self.commitResize(plan)
            }
        }
    }

    /// Decides a resize without performing any of it: the one map, and one walk of the document for
    /// the two questions that have to be answered before anything is written.
    ///
    /// Nil when there is no canvas, or when the clamped size is the one the document already has —
    /// both of which are "nothing to do" rather than a refusal.
    ///
    /// **`commitAllInteractiveState()` runs here, before the audit, and it is the one thing this
    /// function mutates.** A pending fill or text session is artwork the artist has already made; it
    /// has to be in the display list before the display list is validated, or a refusal could be
    /// decided against a document that is one bake short of the one the mutation would walk. What a
    /// *refusal* therefore leaves behind is that bake and nothing else — no cel buffer, no
    /// `canvasSize`, no `canvasPadding`, no history entry, not even the selection, which
    /// `commitResize` clears only once the audit has passed. The same bake happens on every save
    /// (`ContentView.saveIfNeeded`), so it is not a change the artist can read as a loss.
    func planResize(to newArtworkSize: CGSize, mode: CanvasResizeMode = .cropExpand) -> CanvasResizePlan? {
        guard let oldSize = canvasSize else { return nil }
        let range = resizableArtworkExtentRange
        let clampedArtwork = CGSize(
            width: min(max(newArtworkSize.width.rounded(), range.lowerBound), range.upperBound),
            height: min(max(newArtworkSize.height.rounded(), range.lowerBound), range.upperBound))
        let newSize = CGSize(width: clampedArtwork.width + 2 * canvasPadding,
                             height: clampedArtwork.height + 2 * canvasPadding)
        guard newSize != oldSize else { return nil }

        guard commitAllInteractiveState() else { return nil }
        let map = CanvasResizeMap(from: oldSize, to: newSize, padding: canvasPadding, mode: mode)
        return CanvasResizePlan(map: map, audit: auditDocumentForResize(), padding: canvasPadding)
    }

    /// Performs a planned resize, or refuses it — CANVAS_RESIZE.md §5 rules 10 and 11.
    ///
    /// The refusal is checked here as well as in `resizeCanvasAnnouncingProgress` because this is the
    /// function `resizeCanvas(to:mode:)` reaches, and rule 11 is a property of the operation rather
    /// than of the dialog that raised it.
    @discardableResult
    func commitResize(_ plan: CanvasResizePlan,
                      preparedPixels: CanvasPixelTransformInput.Prepared? = nil) -> Bool {
        guard plan.audit.canProceed else {
            raise(.resizeRefused(plan.audit.refusal))
            return false
        }
        let changed = applyCanvasResize(plan.map, padding: plan.padding, history: .clearThenRecord,
                                        preparedPixels: preparedPixels)
        // **Said when the resize happens, not when undo is pressed** (§5 rule 10, §6 Q2). Both halves
        // are required: a resize that resamples nothing, or a document with no raster pixels to lose,
        // is exactly invertible and must not be told it is lossy — which is the ordinary case on the
        // owner's own packages, whose raster tiers PERFORMANCE.md item 14 measured as empty.
        if changed, plan.audit.inkedCels > 0, plan.map.losesRasterFidelity {
            raise(.resizeResampled)
        }
        return changed
    }

    /// The pre-flight walk: which cels carry raster pixels, and which elements the map cannot carry.
    ///
    /// One pass for both because they are the same pass. The decode is `VectorCanvas.canBeMapped`'s
    /// — a `NSKeyedUnarchiver` per fill and nothing else — which is what makes §2's "a decode, not a
    /// render, and therefore cheap" true: no context is allocated and no pixel is touched.
    private func auditDocumentForResize() -> CanvasResizeAudit {
        var audit = CanvasResizeAudit()
        for layer in layers {
            for cel in layer.cels {
                if cel.raster.hasContent || cel.bakedImage != nil {
                    audit.inkedCels += 1
                } else {
                    audit.blankCels += 1
                }
                guard let vector = cel.vector else { continue }
                for element in vector.elements where !VectorCanvas.canBeMapped(element) {
                    audit.unmappableKinds.append(Self.kindName(of: element))
                }
            }
        }
        return audit
    }

    /// The artist-facing noun for an element kind — the same five words
    /// `VectorCanvasData.DecodeReport.malformedKinds` writes, so a resize refusal and a load report
    /// name the same thing the same way.
    private static func kindName(of element: VectorElement) -> String {
        switch element {
        case .stroke: return "stroke"
        case .fill: return "fill"
        case .image: return "image"
        case .text: return "text"
        case .video: return "video"
        case .stream: return "stream"
        }
    }

    /// Sets the light-grey drawable margin around the artwork, resizing every layer/cel buffer so the
    /// existing artwork stays centred. Growing the margin shifts content outward; shrinking crops
    /// whatever falls outside the new bounds. Not undoable — buffer dimensions change, so the active
    /// layer's stroke-undo stack is cleared (inactive layers' stacks clear on next activation, see
    /// `updateActiveLayerAndTool`).
    ///
    /// **The artwork does not change size here; the buffer does.** That is why this cannot be written
    /// as a call to `resizeCanvas(to:)` — the two controls move different numbers — and why both go
    /// through `performCanvasResize` instead. Before CANVAS_RESIZE.md stage 1 this held the walk
    /// itself, and the three defects the walk had (guides left behind, a stale clipboard, and a
    /// full-document thumbnail regen) were this function's as much as the resize's; sharing the loop
    /// is what fixes them here for free.
    func setCanvasPadding(_ newPadding: CGFloat) {
        guard let oldSize = canvasSize else { return }
        // **Rounded, because `SettingsMenu`'s slider has no `step:` and this value is folded into
        // `canvasSize` two lines down** — so a padding of 8.4 made the whole *canvas* 80.8 px wide,
        // and a fractional canvas is a document the two compositor backends size differently:
        // Metal rounds, UIKit's `UIGraphicsImageRenderer` ceils (MEASURED 2026-08-27, 80.2 → 80 vs
        // 81, `CompositorParityLogicTests.testBothBackendsAllocateTheSameBufferForAFractionalCanvas`).
        // The artist loses nothing: the slider's own readout is already `Int(…rounded()) px` and
        // `CanvasManager+Fill` already rounds this before using it as a rect. This does not replace
        // `RenderRequest.wholePixels` — `ProjectStore` restores `canvasSize` and `canvasPadding` as
        // two independently decoded Doubles, so a project saved before today still loads fractional —
        // it makes the class unreachable through the UI, which is where it came from.
        let clamped = min(max(newPadding, canvasPaddingRange.lowerBound),
                          canvasPaddingRange.upperBound).rounded()
        let delta = clamped - canvasPadding
        guard delta != 0 else { return }

        let newSize = CGSize(width: oldSize.width + 2 * delta, height: oldSize.height + 2 * delta)
        // **`canvasPadding`, not `clamped`, in the map.** The margin cancels out of
        // `CanvasResizeMap`'s arithmetic entirely under `.cropExpand`, which is the only mode this
        // caller uses; the *new* value is what `canvasPadding` becomes once the walk is done.
        let map = CanvasResizeMap(from: oldSize, to: newSize, padding: canvasPadding, mode: .cropExpand)
        // `.clear`, not `.clearThenRecord`: the padding slider's contract is unchanged by
        // CANVAS_RESIZE.md stage 3, which is about "Resize Canvas". Making this undoable is not free
        // — the slider moves the *padding* as well as the buffer, so its inverse is a second value
        // this step would have to carry — and nothing has asked for it.
        applyCanvasResize(map, padding: clamped, history: .clear)
    }

    /// What a resize does to the undo stack. CANVAS_RESIZE.md §5 rule 10.
    private enum ResizeHistory {
        /// Clear every entry below, then record the resize as one step whose undo is the inverse
        /// resize. Depth 1 afterwards, which is strictly better than the 0 this path used to leave.
        case clearThenRecord
        /// Clear and record nothing — `setCanvasPadding`'s and `flipCanvas`'s long-standing contract.
        case clear
        /// Leave the stack exactly as it is: the inverse walk that an undo or a redo of a resize
        /// runs is *inside* a step, and clearing the stack it is standing on would delete itself.
        case leaveAlone
    }

    /// The one walk. Every canvas resize in the app goes through here.
    ///
    /// - Parameters:
    ///   - map: the resize, already decided — including which way round. An undo runs this same
    ///     function with `map.inverse`, which is the whole of §5 rule 10's "undo runs the inverse
    ///     resize" and the reason this takes a map rather than a target size: the inverse's factor
    ///     and mode are `CanvasResizeMap`'s to derive (Fit out is Fill back), not the caller's to
    ///     re-invent at the point of use.
    ///   - newPadding: what `canvasPadding` becomes — unchanged by `resizeCanvas`, moved by
    ///     `setCanvasPadding`.
    ///   - policy: see `ResizeHistory`.
    @discardableResult
    private func applyCanvasResize(_ map: CanvasResizeMap, padding newPadding: CGFloat,
                                   history policy: ResizeHistory,
                                   preparedPixels: CanvasPixelTransformInput.Prepared? = nil) -> Bool {
        guard let oldSize = canvasSize else { return false }
        assert(oldSize == map.oldSize,
               "applyCanvasResize was handed a map from \(map.oldSize) while the document is "
               + "\(oldSize). A resize step's inverse is only the inverse of the document it was "
               + "recorded against.")
        guard oldSize == map.oldSize else { return false }
        let newSize = map.newSize
        guard newSize != oldSize else {
            canvasPadding = newPadding
            return false
        }

        // Every transient buffer here is canvas-sized, so all of them have to be baked before the
        // size changes underneath them (a shape/fill preview rendered at the old size would land
        // mis-scaled once it eventually committed). Already done by `planResize` on the "Resize
        // Canvas" path, where the audit has to see the baked display list; a second call finds
        // nothing pending and is a no-op.
        guard commitAllInteractiveState() else { return false }
        let prepared: CanvasPixelTransformInput.Prepared
        if let preparedPixels { prepared = preparedPixels }
        else {
            switch CanvasPixelTransformInput(self).prepare(.resize(size: newSize, content: map.contentRect)) {
            case .success(let pixels): prepared = pixels
            case .failure: raise(.drawingSourceUnavailable); return false
            }
        }
        guard prepared.input.stillMatches(self) else { raise(.drawingSourceUnavailable); return false }
        let placement = map.contentRect
        var resizedLayers = layers
        let replacements = Dictionary(uniqueKeysWithValues: prepared.cels.map { ($0.celID, $0) })
        for layerIndex in resizedLayers.indices {
            resizedLayers[layerIndex].rebaseContainerPose(through: map)
            for celIndex in resizedLayers[layerIndex].cels.indices {
                let original = resizedLayers[layerIndex].cels[celIndex]
                guard let pixels = replacements[original.id], pixels.layerID == resizedLayers[layerIndex].id else {
                    raise(.drawingSourceUnavailable); return false
                }
                resizedLayers[layerIndex].cels[celIndex].raster = RasterLayerTexture(size: newSize,
                    source: pixels.raster, strokeCount: pixels.strokeCount, residency: original.raster.residency)
                resizedLayers[layerIndex].cels[celIndex].bakedImage = pixels.baked
                if let vector = original.vector {
                    resizedLayers[layerIndex].cels[celIndex].vector = vector.resized(to: newSize, placing: placement)
                }
                if let recipe = original.interpolation {
                    resizedLayers[layerIndex].cels[celIndex].interpolation = recipe.mapped(through: map)
                }
                resizedLayers[layerIndex].cels[celIndex].rebasePoseCoordinates(through: map)
            }
        }
        // This is the first live mutation. Every pixel output is durable and every identity still
        // matches; a late-cel failure above leaves size, vectors, history and all earlier cels intact.
        selection = nil
        layers = resizedLayers
        for layerIndex in layers.indices {
            for celIndex in layers[layerIndex].cels.indices { clearThumbnail(layerIndex: layerIndex, celIndex: celIndex) }
        }

        // **Document-level geometry, missed by this walk until CANVAS_RESIZE.md stage 1.** A guide's
        // `TimedSample.x/y` are absolute canvas points, so every use of the padding slider left every
        // interpolation guide `delta` points off the artwork it was drawn over. `pressure` and `time`
        // are unit-free and untouched.
        for guideIndex in guideStrokes.indices {
            for sampleIndex in guideStrokes[guideIndex].samples.indices {
                let moved = map.apply(guideStrokes[guideIndex].samples[sampleIndex].point)
                guideStrokes[guideIndex].samples[sampleIndex].x = moved.x
                guideStrokes[guideIndex].samples[sampleIndex].y = moved.y
            }
        }

        // **The timeline clipboard is a canvas-sized payload and nothing else clears it.** `pasteCel`
        // does no size check, so a copy-resize-paste installed a cel whose `RasterLayerTexture.size`
        // was the *old* canvas's. Cleared rather than resized: a clipboard is a transient, and §5
        // rule 8 puts it with the interactive state that is baked and discarded above.
        copiedCel = nil

        canvasSize = newSize
        canvasPadding = newPadding

        switch policy {
        case .clear:
            history.removeAll()
        case .clearThenRecord:
            // **The clear comes first, and it is not optional** (§5 rule 10). Every entry below a
            // resize holds canvas-coordinate pixel patches at the old dimensions —
            // `StrokeCanvasView` stores cropped before/after `UIImage`s keyed to
            // `RasterLayerTexture.strokeDirtyRect`, `SelectionModels` stores whole-cel images — so
            // restoring any of them after a resize puts pixels of the wrong size in the wrong place.
            history.removeAll()
            let padding = newPadding
            var undoPixels: CanvasPixelTransformInput.Prepared?
            var redoPixels: CanvasPixelTransformInput.Prepared?
            recordUndo(label: .resizeCanvas, cost: Self.resizeUndoCostBytes,
                       prepareUndo: { [weak self] in
                           guard let self else { return false }
                           switch CanvasPixelTransformInput(self).prepare(.resize(size: map.oldSize, content: map.inverse.contentRect)) {
                           case .success(let pixels): undoPixels = pixels; return true
                           case .failure: self.raise(.drawingSourceUnavailable); return false
                           }
                       }, prepareRedo: { [weak self] in
                           guard let self else { return false }
                           switch CanvasPixelTransformInput(self).prepare(.resize(size: map.newSize, content: map.contentRect)) {
                           case .success(let pixels): redoPixels = pixels; return true
                           case .failure: self.raise(.drawingSourceUnavailable); return false
                           }
                       },
                       undo: { [weak self] in
                           if let undoPixels { self?.applyCanvasResize(map.inverse, padding: padding, history: .leaveAlone,
                                                                       preparedPixels: undoPixels) }
                           undoPixels = nil
                       },
                       redo: { [weak self] in
                           if let redoPixels { self?.applyCanvasResize(map, padding: padding, history: .leaveAlone,
                                                                       preparedPixels: redoPixels) }
                           redoPixels = nil
                       })
        case .leaveAlone:
            break
        }
        refreshUndoRedoState()
        // **`startThumbnailBackfill()`, never `regenerateAllThumbnails()`** — §2. The deferred
        // `.utility` pass PERFORMANCE.md item 9(c) already shipped, which batches by layer, walks
        // layer *ids* not indices and version-checks each install. The synchronous regen was 22% of
        // this operation's wall clock (MEASURED 2026-08-27) for a picture nothing is waiting on.
        startThumbnailBackfill()
        return true
    }

    func flipCanvasAnnouncingProgress(horizontal: Bool) {
        guard !isUpdatingCanvas, canvasSize != nil, commitAllInteractiveState() else { return }
        prepareCanvasPixels(.flip(horizontal: horizontal)) { [weak self] prepared in
            self?.flipCanvas(horizontal: horizontal, preparedPixels: prepared)
        }
    }

    func flipCanvas(horizontal: Bool, preparedPixels: CanvasPixelTransformInput.Prepared? = nil) {
        guard let canvasSize, commitAllInteractiveState() else { return }
        let audit = auditDocumentForResize()
        guard audit.canProceed else { raise(.flipRefused(audit.refusal)); return }
        let prepared: CanvasPixelTransformInput.Prepared
        if let preparedPixels { prepared = preparedPixels }
        else {
            switch CanvasPixelTransformInput(self).prepare(.flip(horizontal: horizontal)) {
            case .success(let pixels): prepared = pixels
            case .failure: raise(.drawingSourceUnavailable); return
            }
        }
        guard prepared.input.stillMatches(self) else { raise(.drawingSourceUnavailable); return }
        let reflection = CanvasReflection(horizontal: horizontal, size: canvasSize)
        var flipped = layers
        var hasContent = audit.inkedCels > 0 || !guideStrokes.isEmpty
        let replacements = Dictionary(uniqueKeysWithValues: prepared.cels.map { ($0.celID, $0) })
        for layerIndex in flipped.indices {
            for celIndex in flipped[layerIndex].cels.indices {
                var cel = flipped[layerIndex].cels[celIndex]
                guard let pixels = replacements[cel.id], pixels.layerID == flipped[layerIndex].id else {
                    raise(.drawingSourceUnavailable); return
                }
                cel.raster = RasterLayerTexture(size: canvasSize, source: pixels.raster,
                                               strokeCount: pixels.strokeCount, residency: cel.raster.residency)
                cel.bakedImage = pixels.baked
                if let vector = cel.vector, !vector.isEmpty {
                    hasContent = true
                    cel.vector = vector.mapped(to: canvasSize, throughSimilarity: reflection.transform)
                }
                if let recipe = cel.interpolation {
                    hasContent = true
                    cel.interpolation = reflection.recipe(recipe)
                }
                cel.transformTracks = cel.transformTracks.mapValues(reflection.track)
                cel.pendingPoseBaselines = cel.pendingPoseBaselines.mapValues(reflection.pose)
                flipped[layerIndex].cels[celIndex] = cel
            }
            reflection.reflectPose(in: &flipped[layerIndex])
        }
        guard hasContent else { return }
        let map = reflection.transform
        let flippedGuides = guideStrokes.map { original in
            var guide = original
            for index in guide.samples.indices {
                let point = guide.samples[index].point.applying(map)
                guide.samples[index].x = point.x
                guide.samples[index].y = point.y
            }
            return guide
        }

        selection = nil
        copiedCel = nil
        layers = flipped
        guideStrokes = flippedGuides
        for layerIndex in layers.indices {
            for celIndex in layers[layerIndex].cels.indices { clearThumbnail(layerIndex: layerIndex, celIndex: celIndex) }
        }
        history.removeAll()
        refreshUndoRedoState()
        startThumbnailBackfill()
    }

    /// LatestWins already owns cancellation/generation for document jobs. Freeze on main, prepare
    /// only source handles off-main, and reject stale identities before the atomic landing.
    @discardableResult
    func prepareCanvasUpdate(announceImmediately: Bool = false,
                             _ mint: @escaping () -> LatestWins.Work?) -> Bool {
        guard !isUpdatingCanvas else { return false }
        let id = UUID()
        canvasUpdatePhase = announceImmediately ? .announced(id) : .preparing(id)
        MainActor.assumeIsolated {
            if canvasPreparations == nil {
                canvasPreparations = LatestWins(scheduler: .shared, key: JobKey("canvasPixels", ObjectIdentifier(self)),
                                                name: "canvas pixels")
            }
            canvasPreparations?.request { [weak self] in
                guard let self, self.canvasUpdatePhase.operationID == id else { return nil }
                guard let work = mint() else { self.canvasUpdatePhase = .idle; return nil }
                return { [weak self] in
                    let landing = work()
                    return { [weak self] in
                        guard let self, self.canvasUpdatePhase.operationID == id else { return }
                        defer { self.canvasUpdatePhase = .idle }
                        landing()
                    }
                }
            }
        }
        return true
    }

    private func prepareCanvasPixels(_ operation: CanvasPixelTransformInput.Operation,
                                     announceImmediately: Bool = false,
                                     landing: @escaping (CanvasPixelTransformInput.Prepared) -> Void) {
        prepareCanvasUpdate(announceImmediately: announceImmediately) { [weak self] in
            guard let self else { return nil }
            let input = CanvasPixelTransformInput(self)
            return { [weak self] in
                let result = input.prepare(operation)
                return { [weak self] in
                    guard let self else { return }
                    guard input.stillMatches(self) else { self.raise(.drawingSourceUnavailable); return }
                    switch result {
                    case .success(let prepared): landing(prepared)
                    case .failure: self.raise(.drawingSourceUnavailable)
                    }
                }
            }
        }
    }



}

private extension Layer {
    mutating func rebaseContainerPose(through map: CanvasResizeMap) {
        guard let transform else { return }
        self.transform = transform.rebased(through: map)

        // The Shake distances are canvas lengths. Its angle, timing and noise pattern use other units.
        let scale = Double(map.scale)
        guard scale != 1 else { return }
        for channel in [TargetChannel.shakeX, .shakeY] {
            self[keyPath: channel.layerPath] *= scale
            channelTracks[channel.id] = channelTracks[channel.id]?.mappingValues(scale: scale, offset: 0)
            channelBaselines[channel.id] = channelBaselines[channel.id].map { $0 * scale }
        }
    }
}

// MARK: - Baking full-precision strokes back onto the grid (TODO item (14))
//
// The owner: *"then there is an item in actions to bake any strokes stored as doubles on the canvas
// as 16bit integers."* **On the canvas** is their word and it is the scope: every layer, every cel,
// not the one the artist happens to be standing on — the precise strokes a Move made are spread
// wherever they moved things, and an artist who wants their file back to size wants all of them.
//
// **Unlike `setCanvasPadding` and `flipCanvas` above, this one is undoable**, and it has to be: those
// two rewrite every cel's *buffers*, which is why they clear the history instead. This rewrites
// geometry, which is what `registerVectorElementsUndo` already swaps whole for a fill, a text commit
// and every Move nudge. So it follows that path rather than `withStructureUndo` — which would not
// work here anyway: a `StructureSnapshot` copies the `Layer` structs, and `Cel.vector` is a *class
// reference*, so the snapshot and the document share the very array this walk mutates.

extension CanvasManager {

    /// How many strokes in the document are stored at full precision — what the Actions row counts,
    /// and what greys it out at zero.
    ///
    /// Computed rather than cached: a Move writes the flag inside an undo step, so a cached count
    /// would need invalidating from `applyToVectorFloat`, from both directions of every undo of one,
    /// and from a project load. The walk is over value-type arrays with no rasterization anywhere in
    /// it, and it runs when the Actions panel lays out.
    var preciseStrokeCount: Int {
        layers.reduce(0) { total, layer in
            total + layer.cels.reduce(0) { $0 + ($1.vector?.strokes.filter(\.precise).count ?? 0) }
        }
    }

    /// Snaps every precise stroke in the document onto the quarter-pixel grid and clears the flags —
    /// **one undo step**, whatever it touched.
    ///
    /// The snap is `PackedSampleRun` itself, about the same origin `ProjectStore.writeCel` encodes
    /// about (the centre of the canvas), so what the artist gets is exactly the geometry the next save
    /// would have written had the stroke never been marked. Doing it through the codec rather than by
    /// rounding here is what keeps the two from drifting: there is one definition of "on the grid",
    /// and pressure is 8 bits on that grid too.
    ///
    /// `commitAllInteractiveState()` first, for the reason `flipCanvas` states: a float still under
    /// the artist's finger holds geometry this walk would otherwise bake at the wrong pose — and, on
    /// this path specifically, a float whose strokes this very session marked precise.
    @discardableResult
    func bakePreciseStrokes() -> Int {
        guard commitAllInteractiveState() else { return 0 }

        struct Edit {
            let canvas: VectorCanvas
            let layerID: UUID
            let celID: UUID
            /// What the bake changed, not the lists either side of it (TODO 16).
            let delta: VectorElementsDelta
        }

        var edits: [Edit] = []
        var baked = 0
        for layer in layers {
            for cel in layer.cels {
                guard let vector = cel.vector else { continue }
                let before = vector.elements
                var touched = 0
                let after = before.map { element -> VectorElement in
                    guard case .stroke(var stroke) = element, stroke.precise else { return element }
                    touched += 1
                    // `vector.size` rather than `canvasSize` only where the document has none: the
                    // encoder measures from the *document* canvas's centre, and a per-canvas centre
                    // would put the bake on a different grid from the save.
                    let extent = canvasSize ?? vector.size
                    let centre = CGPoint(x: extent.width / 2, y: extent.height / 2)
                    stroke.samples = PackedSampleRun(stroke.samples, about: centre).samples
                    if var lattice = stroke.lattice {
                        lattice.samples = PackedSampleRun(lattice.samples, about: centre).samples
                        lattice.precise = false
                        stroke.lattice = lattice
                    }
                    if var placement = stroke.placement,
                       case .retained(let native, var ancestor, _) = placement.source {
                        let snapped = PackedSampleRun(native, about: centre).samples
                        if var lattice = ancestor {
                            lattice.samples = PackedSampleRun(lattice.samples, about: centre).samples
                            lattice.precise = false; ancestor = lattice
                        }
                        placement.source = .retained(samples: snapped, lattice: ancestor, precise: false)
                        stroke.placement = placement
                    }
                    stroke.precise = false
                    return .stroke(stroke)
                }
                guard touched > 0 else { continue }
                baked += touched
                edits.append(Edit(canvas: vector, layerID: layer.id, celID: cel.id,
                                  delta: VectorElementsDelta(from: before, to: after)))
                vector.elements = after
                vector.bumpVersion()
                celContentChangedOutsideStroke(layerID: layer.id, celID: cel.id)
            }
        }
        guard !edits.isEmpty else { return 0 }

        // One `recordUndo` over every cel it touched — the whole point of collecting `edits` first
        // rather than registering per cel, which would cost the artist one press per cel to take back
        // a single menu tap.
        let deltas = edits.map(\.delta)
        recordUndo(label: .bakePrecision, cost: VectorUndoCost.bytes(of: deltas), spillables: VectorUndoCost.kept(of: deltas),
                   undo: { [weak self] in
            for edit in edits {
                edit.canvas.elements = edit.delta.applied(.undo, to: edit.canvas.elements)
                edit.canvas.bumpVersion()
                self?.celContentChangedOutsideStroke(layerID: edit.layerID, celID: edit.celID)
            }
        }, redo: { [weak self] in
            for edit in edits {
                edit.canvas.elements = edit.delta.applied(.redo, to: edit.canvas.elements)
                edit.canvas.bumpVersion()
                self?.celContentChangedOutsideStroke(layerID: edit.layerID, celID: edit.celID)
            }
        })
        return baked
    }
}

// MARK: - Deferred thumbnail backfill (PERFORMANCE.md item 9(c))
//
// **What a project open used to do last, and now does after.** `ProjectStore.load` finished by
// calling `regenerateAllThumbnails()` — a second full walk of every cel, guaranteed cache-cold
// because every texture the decode had just built was a new object identity at version 0. MEASURED
// 2026-08-20 at **96.3 ms of a 303.6 ms open**, a third of the wait, on the main actor, between the
// artist's tap and the canvas appearing.
//
// None of it is needed to *show* the artwork. A thumbnail is a 120-point picture of a cel in the
// timeline; the canvas draws from the cel itself. So the open no longer waits on it: the cels arrive
// with `thumbnail == nil`, which the timeline already renders as an empty bordered block
// (`TimelineTrackView`'s cell hides its image view when there is none) and the layer panel as a white
// square — the placeholder was already there, nothing had ever left it on screen long enough to
// matter.
//
// **The failure mode this is arranged around is a *stale* thumbnail, not a missing one.** Missing is
// loud: an empty timeline that never fills in is the first thing anyone would report. Stale is quiet
// — a thumbnail of the drawing as it was before a stroke, indefinitely, on a cel that looks fine on
// the canvas. So every install re-resolves its layer and cel **by id** and compares a
// `LayerContentVersion` captured *before* the render against the live one, and skips on any
// difference. A skipped cel is not lost: `strokeEnded` schedules its own debounced regen, so the
// artist's own edit is what repaints it, which is the path that was always going to repaint it
// anyway.
extension CanvasManager {

    /// Where the deferred renders run. Concurrent, because `PixelOps.parallelMap` fans out on
    /// whatever thread it lands on; `.utility`, because nothing waits for this — by the time it runs
    /// the artist is looking at their canvas, and it should lose to the touch path rather than
    /// compete with it.
    static let thumbnailBackfillQueue = DispatchQueue(
        label: "com.paintapp.CanvasManager.thumbnailBackfill", qos: .utility, attributes: .concurrent)

    /// Bound captured cels, returned pictures and the work a cancelled document still owes.
    static let thumbnailBackfillBatchSize = 8

    /// Starts filling in every missing cel thumbnail and returns immediately.
    ///
    /// Cancels any pass already running: two loads in a row would otherwise have two passes writing
    /// the same cels, and the second document's is the one worth having.
    func startThumbnailBackfill() {
        thumbnailBackfillTask?.cancel()
        thumbnailBackfillTask = Task { @MainActor [weak self] in
            await self?.backfillMissingThumbnails()
        }
    }

    /// Renders missing thumbnails in bounded batches off the main actor. A layer may own a thousand
    /// cels; only ids survive between batches, and close can discard at most one batch's owed work.
    ///
    /// **The loop walks layer *ids*, not indices, and that is not fastidiousness.** It suspends once
    /// per batch, and `layers` is a `@Published` array the artist can add to, delete from or reorder
    /// across any of those suspensions. An index loop would then silently skip a layer — leaving it on
    /// its placeholder until something else happened to repaint it, which is a bug nobody could trace
    /// back to here.
    @MainActor
    func backfillMissingThumbnails() async {
        guard let canvasSize else { return }
        for layerID in layers.map(\.id) {
            if Task.isCancelled { return }
            guard let layerIndex = layers.firstIndex(where: { $0.id == layerID }) else { continue }
            let celIDs = layers[layerIndex].cels.filter { $0.thumbnail == nil }.map(\.id)
            for start in stride(from: 0, to: celIDs.count, by: Self.thumbnailBackfillBatchSize) {
                if Task.isCancelled { return }
                guard let layerIndex = layers.firstIndex(where: { $0.id == layerID }) else { break }
                // The version is captured **here, before the render**, and that placement is the whole
                // guard. `Cel.raster` is a class, so a `LayerContentVersion` built from a captured `Cel`
                // at install time would read the *live* counter through the same object and compare equal
                // to itself no matter what the artist drew in between.
                let end = min(start + Self.thumbnailBackfillBatchSize, celIDs.count)
                let jobs = ThumbnailBatch(entries: celIDs[start..<end].compactMap { id in
                        guard let cel = layers[layerIndex].cels.first(where: { $0.id == id }),
                              cel.thumbnail == nil else { return nil }
                        let derived = derivedCelContent(for: cel, atFrame: cel.startFrame)
                        return ThumbnailBatch.Entry(
                            cel: cel,
                            version: LayerContentVersion(cel: cel, derived: derived?.identity),
                            derived: derived)
                    })
                guard !jobs.entries.isEmpty else { continue }

                let rendered: ThumbnailImages = await withCheckedContinuation { continuation in
                    Self.thumbnailBackfillQueue.async {
                        let images = PixelOps.parallelMap(jobs.entries.count) {
                            CanvasManager.celThumbnailImage(for: jobs.entries[$0].cel, canvasSize: canvasSize,
                                                            derived: jobs.entries[$0].derived)
                        }
                        continuation.resume(returning: ThumbnailImages(images: images))
                    }
                }
                // Counted where the renders were paid for, not where they land: a batch whose layer
                // vanished mid-flight still cost the rasterizes, and `thumbnailRegenerationCount` means
                // cost rather than effect (see `CanvasManager.recordThumbnailRenders`).
                recordThumbnailRenders(rendered.images.count)
                if Task.isCancelled { return }
                install(rendered.images, from: jobs, layerID: layerID)
            }
        }
    }

    /// Puts a batch on its cels, skipping any that moved, vanished, or changed while it rendered.
    @MainActor
    private func install(_ images: [UIImage?], from batch: ThumbnailBatch, layerID: UUID) {
        guard let layerIndex = layers.firstIndex(where: { $0.id == layerID }) else { return }
        for (entry, image) in zip(batch.entries, images) {
            guard let image else { continue }
            guard let celIndex = layers[layerIndex].cels.firstIndex(where: { $0.id == entry.cel.id })
            else { continue }
            let live = layers[layerIndex].cels[celIndex]
            // Already filled in by a debounced regen that beat this pass, or edited since the capture
            // — either way this image is not the newest answer and must not overwrite one that is.
            guard live.thumbnail == nil else { continue }
            let derived = derivedCelContent(for: live, atFrame: live.startFrame)
            guard LayerContentVersion(cel: live, derived: derived?.identity) == entry.version else { continue }
            installThumbnail(image, layerIndex: layerIndex, celIndex: celIndex)
        }
    }

    /// The cels one layer's batch is about, with the content version each was captured at.
    ///
    /// `@unchecked Sendable` for the reason `ProjectStore.Transfer`'s doc comment gives, with one
    /// difference worth naming: these `Cel`s are **not** unshared — their `RasterLayerTexture` and
    /// `VectorCanvas` are the live ones the artist may be drawing into. What makes that safe is not
    /// exclusivity but the locks those two types already hold for exactly this case (see
    /// `PixelOps.parallelMap`), and what makes it *correct* is the version comparison in `install`:
    /// a texture that moved under the render produces a thumbnail that is then discarded.
    private struct ThumbnailBatch: @unchecked Sendable {
        struct Entry {
            let cel: Cel
            let version: LayerContentVersion
            /// The `ContentProvider` seam's answer for this cel, resolved on the main actor with the
            /// version above and carried across because `DerivedCelContent.render` is pure and this
            /// batch is rendered off the actor. Nil for a cel that shows what it stores.
            let derived: DerivedCelContent?
        }
        let entries: [Entry]
    }

    /// One layer's rendered thumbnails, on their way back to the main actor.
    private struct ThumbnailImages: @unchecked Sendable {
        let images: [UIImage?]
    }
}

// MARK: - The debounced regen's pixels, off the main actor (PERFORMANCE.md §18)
//
// **The cel thumbnail was the fifth renderer in the app and the last one still drawing on the main
// thread.** RENDER.md §2.2 rules that the main thread never composites, and §17 counted four
// renderers with queues of their own — `FrameBaker.workQueue`, the sandwich halves on
// `sandwichQueue`, the vector base as an R1 job (`StrokeCanvasView.vectorRenders`), and the onion skin on
// `CanvasView.Coordinator.onionQueue`. Nobody had counted this one, so it kept an exemption it was
// never granted.
//
// MEASURED on the owner's iPad 9 in Release through `PlaybackProbe`'s edit mode, per edit, on the
// main thread: **25.4 ms at 2048² with one stroke on the cel and 73.7 ms at forty**, against
// 76.7 ms and 115.4 ms of total main-thread busy. It was both the largest single term of an edit
// and **the only one that grew with what the artist had drawn**, which is the half of the owner's
// bar — *"no matter how many strokes"* — that nothing else in the table threatened.
//
// **The cut is the one `startOnionRebuild`/`finishOnionRebuild` already makes**, and the one the
// backfill above makes: resolve the job on the main actor (indices, `derivedCelContent`,
// `canvasSize`), produce the pixels anywhere, install only if the content the render was taken
// against still stands. `celThumbnailImage` is `static` and documents itself as *"Pure, and
// reachable from any thread"*; the backfill has been calling it off the actor since PERFORMANCE.md
// item 9(c), so this is an existing seam being used a second time rather than a new one being cut.
//
// **And the landing raises no SwiftUI pass either, which is §18.6 rather than §18.2.** Moving the
// pixels off the main thread left `installThumbnail` writing `@Published layers`, so the flush still
// republished the document 400 ms after every edit and the editor rebuilt its whole view graph —
// MEASURED at ~43 ms of main-thread busy on the owner's iPad, against a fraction of a millisecond of
// actual install. The tile is a `ThumbnailTile` reference cell now, so nothing below this line
// touches a published property; what tells the timeline and the layer rail is
// `CanvasManager.thumbnailInstalled`.
//
// **What is *not* deferred, deliberately.** `flushPendingThumbnailRegens()` keeps its synchronous
// contract — it is the escape hatch for a caller that needs `Cel.thumbnail` current *now* — and
// `regenerateAllThumbnails()` is a whole-project fan-out that has its own argument for staying
// where it is. Only the debounced sink moved, and the debounce is by construction already 400 ms
// late, so nothing that reads a thumbnail can tell the difference between "400 ms" and "400 ms plus
// one render".
extension CanvasManager {

    /// Where a debounced regen's pixels are drawn.
    ///
    /// **Serial, where the backfill's queue is concurrent**, and the difference is what the two are
    /// for. The backfill is a whole project's worth of tiles that nobody is waiting for, so it fans
    /// out. This is one or two tiles the artist is about to look at, arriving in a burst that is
    /// nearly always a single cel: fanning out would buy nothing and would put a second thumbnail
    /// render on a core the compositor wants. Serial also means two flushes cannot interleave their
    /// installs.
    ///
    /// **`.utility`: a thumbnail is SCHEDULER.md's R2** — on screen, allowed to lag. At
    /// `.userInitiated` it ran beside the stroke's own landing render (R1) at the same priority: the
    /// owner's November 17 recording has its flatten at up to 794 ms of a 5000² cel while they drew.
    private static let thumbnailRegenQueue = DispatchQueue(
        label: "com.paintapp.CanvasManager.thumbnailRegen", qos: .utility)

    /// The debounced sink's flush: resolve on the main actor, render off it, install back on it.
    ///
    /// The `thumbnailFlush` span stays on the main-actor half alone, which is the point of the row —
    /// it is what an edit still pays on the thread the artist is drawing on. `thumbnailRender`,
    /// `thumbnailFlatten` and `thumbnailDownsample` are recorded where they now run, and
    /// `PlaybackTrace` reports each span's `onMainCount` separately from its count, so the report says
    /// whether the work moved or merely shrank.
    func flushPendingThumbnailRegensDeferred() {
        let jobs = PlaybackTrace.span(.thumbnailFlush) { takePendingThumbnailRegenJobs() }
        guard !jobs.entries.isEmpty, let canvasSize else { return }
        Self.thumbnailRegenQueue.async { [weak self] in
            let images = ThumbnailImages(images: jobs.entries.map { entry in
                PlaybackTrace.span(.thumbnailRender) {
                    CanvasManager.celThumbnailImage(for: entry.cel, canvasSize: canvasSize,
                                                    derived: entry.derived)
                }
            })
            Task { @MainActor in
                PlaybackTrace.span(.renderLanded) {
                    self?.installRegeneratedThumbnails(images.images, from: jobs)
                }
            }
        }
    }

    /// Empties the pending queue and turns each location into a job that can cross a thread.
    ///
    /// **The version is captured here, before the render**, for the reason `backfillMissingThumbnails`
    /// spells out at length: `Cel.raster` is a class, so a version built from a captured `Cel` at
    /// install time reads the *live* counter through the same object and compares equal to itself
    /// however much the artist drew in between.
    ///
    /// Not `@MainActor`-annotated, matching every other method on this class: `CanvasManager` is
    /// main-thread-by-convention rather than actor-isolated, and what guarantees the thread here is
    /// the caller — the debounced sink runs on `RunLoop.main`, and the landing goes through
    /// `Task { @MainActor }`. Same shape as `CanvasView.Coordinator.finishOnionRebuild`.
    private func takePendingThumbnailRegenJobs() -> ThumbnailRegenBatch {
        let pending = takePendingThumbnailRegens()
        guard !pending.isEmpty else { return ThumbnailRegenBatch(entries: []) }
        var entries: [ThumbnailRegenBatch.Entry] = []
        for location in pending {
            guard let layerIndex = layers.firstIndex(where: { $0.id == location.layerID }),
                  let celIndex = layers[layerIndex].cels
                      .firstIndex(where: { $0.id == location.celID }) else { continue }
            let cel = layers[layerIndex].cels[celIndex]
            // A cel's thumbnail is the picture at the frame that cel *starts* on — the same answer
            // `regenerateThumbnail` gives, and the frame `CelBlockView` draws the tile against.
            let derived = derivedCelContent(for: cel, atFrame: cel.startFrame)
            entries.append(ThumbnailRegenBatch.Entry(
                layerID: location.layerID, cel: cel, derived: derived,
                version: LayerContentVersion(cel: cel, derived: derived?.identity)))
        }
        // Counted where the renders are asked for rather than where they land, which is
        // `recordThumbnailRenders`'s stated meaning: a job whose cel vanishes mid-flight still cost
        // the rasterize.
        recordThumbnailRenders(entries.count)
        return ThumbnailRegenBatch(entries: entries)
    }

    /// Puts a finished batch on its cels — **only where the content it was rendered from still
    /// stands**, and re-queues the ones where it does not.
    ///
    /// **The re-queue is the half the backfill does not need and this path does.** A backfilled tile
    /// that is skipped leaves a cel showing its placeholder until the artist's own next edit repaints
    /// it, which is harmless because that edit was always going to. Here the cel already carries a
    /// tile, and dropping the render would leave the *previous* drawing on the timeline with nothing
    /// scheduled to correct it — the quiet failure mode this whole section is arranged around.
    /// Re-scheduling cannot spin: the debounce is 400 ms wide and a job only comes back if the cel
    /// genuinely changed while it rendered, which is the same condition that would have scheduled one
    /// anyway.
    ///
    /// Reached only from the `Task { @MainActor }` in `flushPendingThumbnailRegensDeferred`, which is
    /// what puts it on the main thread; see `takePendingThumbnailRegenJobs` for why that is a
    /// convention here rather than an annotation.
    private func installRegeneratedThumbnails(_ images: [UIImage?], from batch: ThumbnailRegenBatch) {
        for (entry, image) in zip(batch.entries, images) {
            guard let layerIndex = layers.firstIndex(where: { $0.id == entry.layerID }),
                  let celIndex = layers[layerIndex].cels
                      .firstIndex(where: { $0.id == entry.cel.id }) else { continue }
            let live = layers[layerIndex].cels[celIndex]
            let derived = derivedCelContent(for: live, atFrame: live.startFrame)
            guard LayerContentVersion(cel: live, derived: derived?.identity) == entry.version else {
                scheduleThumbnailRegen(layerID: entry.layerID, celID: entry.cel.id)
                continue
            }
            guard let image else { continue }
            PlaybackTrace.span(.thumbnailInstall, value: layers[layerIndex].cels.count) {
                installThumbnail(image, layerIndex: layerIndex, celIndex: celIndex)
            }
        }
    }

    /// One flush's worth of cels, with the content version each was captured at.
    ///
    /// `@unchecked Sendable` for `ThumbnailBatch`'s reason and with its one caveat: these `Cel`s point
    /// at the *live* `RasterLayerTexture` and `VectorCanvas`, so what makes the render safe is those
    /// types' own locks (see `PixelOps.parallelMap`) and what makes it *correct* is the version
    /// comparison in `installRegeneratedThumbnails`.
    private struct ThumbnailRegenBatch: @unchecked Sendable {
        struct Entry {
            /// The layer is carried as well as the cel because one flush can span layers — the
            /// backfill's batch is one layer by construction and this one is not.
            let layerID: UUID
            let cel: Cel
            let derived: DerivedCelContent?
            let version: LayerContentVersion
        }
        let entries: [Entry]
    }
}
