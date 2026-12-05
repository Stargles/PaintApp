import CoreGraphics
import UIKit

/// **One Liquify gesture as a sequence of small invertible maps** (LIQUIFY.md §3), indexed in 64-point bins so a
/// point asks only the dabs that can reach it. Native tip masks are shared by reference, so a 4096² sweep has no
/// displacement grid and no per-dab bitmap.
///
/// - **Push is a grab** (rule 1). Dab *k* moves the point at `center` by exactly `travel`: displacement
///   `w(x − center) · travel`, with `w` the tip normalised so its centre is exactly 1. `center` is where the
///   *follower* was and `travel` its move. The follower walks the pen's path (the brush's sites, never the scatter —
///   rule 2) at `power` × the pen's arc length, so at 100 % it is the pen and the ink under the pen at touch-down
///   stays under it, and at 50 % the touched ink travels half way along the pen's path (owner, Dec 4: *"lower power
///   is linear"*). A field centred on the pen cannot do that: ink lagging the pen slips out of a bounded tip.
/// - **Pinch, Expand, Twirl** keep their velocity fields and walk unchanged.
/// - **Every dab stays invertible** (rule 3): a dab whose displacement gradient could exceed `contraction` is split
///   into substeps, each moving the centre its share of `travel`. Composition of invertible maps is invertible, so
///   vector points never fold and the raster map (`LiquifyDabs`) inverts every substep by fixed-point iteration.
/// - **A selection is a wall** (owner, Dec 4, Q3): displacement falls to zero within one point of its edge and is
///   zero outside, so nothing outside changes.
nonisolated final class LiquifyField {
    enum PreparedTip {
        case round(hardness: CGFloat)
        /// `centre` is the coverage a grab normalises by: the mask's middle, or its peak when the middle is empty.
        case image(mask: Int?, cosine: CGFloat, sine: CGFloat, centre: CGFloat)
    }
    struct Step {
        /// Push: where the follower was before this dab. Otherwise the dab's centre.
        let center: CGPoint
        let radius: CGFloat
        /// The dab's flow. Pinch, Expand and Twirl scale by it; a grab's centre is exactly 1 whatever the flow.
        let alpha: CGFloat
        let tip: PreparedTip
        /// Push: the follower's move this dab, carried by the substeps in equal shares. Zero otherwise.
        let travel: CGPoint
        /// The tip's box at `center`.
        let box: CGRect
        /// Every point any substep can move: `box`, and for Push `box` swept along `travel`.
        let bounds: CGRect
        let substeps: Int
    }
    /// The largest displacement gradient one Push substep may have: its map then moves no two points closer than
    /// three quarters of their distance — invertible, with a fixed-point inverse that quarters its error each pass.
    static let contraction: CGFloat = 0.25
    private struct Bin: Hashable { let x: Int; let y: Int }
    private let binSide: CGFloat = 64
    private var bins: [Bin: [Int]] = [:]
    private(set) var steps: [Step] = []
    private(set) var bounds: CGRect = .null
    let mode: LiquifyMode
    let power: CGFloat
    let selection: CGPath?
    /// **The narrowest flat core a grab may have, in field units** — zero but for the live lane's slices. A map read
    /// once a tick keeps the grabbed ink rigid only where its bilinear read stays inside the core; at display
    /// resolution the 2-point floor can be one texel, and the ink then slips off the pen a little more every tick
    /// (MEASURED, `LiquifyLiveLogicTests`). The live map asks for four of its texels, so the core it pins (`LiquifyLive.pinCore`) holds a bilinear read's blur; the lift's field keeps 0.
    private(set) var minimumCore: CGFloat = 0
    private(set) var masks: [AlphaMask] = []
    private var maskIndices: [BrushTextureRef: Int] = [:]
    private(set) var paper: (mask: Int, side: CGFloat, depth: CGFloat)?
    private var selectionEdges: [BoundarySegment] = []
    private var selectionBins: [Bin: [Int]] = [:]
    private var follower = Follower()

    init(mode: LiquifyMode, power: Double, selection: CGPath?, texture: BrushTextureSettings?) {
        self.mode = mode; self.power = CGFloat(min(1, max(0, power)))
        self.selection = selection
        if let texture, let index = maskIndex(texture.mask) {
            paper = (index, max(BrushTextureSettings.minimumTileSize, texture.tileSize.rounded()), CGFloat(texture.depth))
        }
        indexSelectionBoundary()
    }

    convenience init(_ gesture: LiquifyDeformation) {
        self.init(mode: gesture.mode, power: gesture.power, selection: gesture.selectionPath,
                  texture: gesture.brush.texture)
        let collector = BrushStamper.CollectingDabTarget(tracksSites: true)
        var walk = BrushStamper.LiveWalk(seed: gesture.seed)
        for sample in gesture.path.samples {
            walk.stamp(to: sample, into: collector, brush: gesture.brush, color: .white, brushSize: gesture.size)
        }
        walk.finish(into: collector, brush: gesture.brush, color: .white, brushSize: gesture.size)
        append(collector.drain())
    }

    /// The pen's path as the brush sited it, and the point `power` of the way along it.
    private struct Follower {
        var last: CGPoint?
        var path: [CGPoint] = []
        var lengths: [CGFloat] = []
        var segment = 0

        mutating func advance(to site: CGPoint, power: CGFloat) -> (from: CGPoint, to: CGPoint) {
            guard let last else {
                self.last = site; path = [site]; lengths = [0]
                return (site, site)
            }
            // At full power the follower is the pen: no path is kept.
            if power >= 1 { self.last = site; return (last, site) }
            let previous = path[path.count - 1]
            path.append(site)
            lengths.append(lengths[lengths.count - 1] + hypot(site.x - previous.x, site.y - previous.y))
            let to: CGPoint
            do {
                let target = power * lengths[lengths.count - 1]
                while segment + 2 < path.count, lengths[segment + 1] <= target { segment += 1 }
                let span = lengths[segment + 1] - lengths[segment]
                let t = span > 0 ? min(1, max(0, (target - lengths[segment]) / span)) : 0
                let a = path[segment], b = path[segment + 1]
                to = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
            self.last = to
            return (last, to)
        }
    }

    /// Appends dabs as the brush walk produced them, each with the site on the pen's path it was placed at.
    func append(_ dabs: [(BrushStamper.BakedDab, CGPoint)]) {
        for (dab, site) in dabs {
            var center = dab.center, travel = CGPoint.zero
            if mode == .push {
                let move = follower.advance(to: site, power: power)
                center = move.from
                travel = CGPoint(x: move.to.x - move.from.x, y: move.to.y - move.from.y)
            }
            let box: CGRect, tip: PreparedTip
            switch dab.tip {
            case .round(let hardness):
                box = CGRect(x: center.x - dab.radius, y: center.y - dab.radius,
                             width: dab.radius * 2, height: dab.radius * 2)
                tip = .round(hardness: min(hardness, max(0, 1 - 1 / dab.radius)))
            case .image(let ref, let angle):
                box = dabImageBounds(at: center, diameter: dab.radius * 2, angle: angle)
                let mask = maskIndex(ref)
                let middle = mask.map { masks[$0].sample(x: 0.5, y: 0.5) } ?? 0
                let normaliser = middle >= 1 / 255 ? middle : (mask.map { masks[$0].peak } ?? 0)
                tip = .image(mask: mask, cosine: cos(angle), sine: sin(angle), centre: normaliser)
            }
            let reach = box.union(box.offsetBy(dx: travel.x, dy: travel.y))
            include(Step(center: center, radius: dab.radius, alpha: dab.alpha, tip: tip, travel: travel,
                         box: box, bounds: reach,
                         substeps: substepCount(radius: dab.radius, alpha: dab.alpha, tip: tip, travel: travel)))
        }
    }

    /// **The dabs `range` of this gesture as a field of their own** — what the live lane applies to its map in one
    /// tick (LIQUIFY.md §3 rule 5: work per tick is bounded by the new dabs, not the stroke). Masks, paper and the
    /// selection's wall are shared; the follower is not (a slice only replays dabs already placed).
    func slice(_ range: Range<Int>, minimumCore: CGFloat = 0) -> LiquifyField {
        let part = LiquifyField(copying: self)
        part.minimumCore = max(self.minimumCore, minimumCore)
        for index in range where steps.indices.contains(index) { part.include(steps[index]) }
        return part
    }

    private init(copying other: LiquifyField) {
        mode = other.mode; power = other.power; selection = other.selection
        masks = other.masks; maskIndices = other.maskIndices; paper = other.paper
        selectionEdges = other.selectionEdges; selectionBins = other.selectionBins
    }

    private func include(_ step: Step) {
        let index = steps.count
        steps.append(step)
        bounds = bounds.isNull ? step.bounds : bounds.union(step.bounds)
        let apron = step.bounds.insetBy(dx: -1, dy: -1)
        let loX = Int(floor(apron.minX / binSide)), hiX = Int(floor(apron.maxX / binSide))
        let loY = Int(floor(apron.minY / binSide)), hiY = Int(floor(apron.maxY / binSide))
        for y in loY...hiY { for x in loX...hiX { bins[Bin(x: x, y: y), default: []].append(index) } }
    }

    var isEmpty: Bool { power == 0 || steps.isEmpty || (mode == .push && steps.allSatisfy { $0.travel == .zero }) }
    var retainedByteCount: Int {
        steps.count * MemoryLayout<Step>.stride + bins.values.reduce(0) { $0 + $1.count * 8 }
            + selectionEdges.count * MemoryLayout<BoundarySegment>.stride + selectionBins.values.reduce(0) { $0 + $1.count * 8 }
            + masks.reduce(0) { $0 + $1.bytes.count } + follower.path.count * (MemoryLayout<CGPoint>.stride + 8)
    }

    func intersects(_ points: [CGPoint]) -> Bool {
        let region = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: CGSize(width: 0.001, height: 0.001))) }
        return !bounds.isNull && region.intersects(bounds)
    }

    private func permits(_ point: CGPoint) -> Bool {
        selection?.contains(point, using: VectorCanvas.lassoFillRule) ?? true
    }

    /// **The forward map**: every dab in order, each substep moving the point by its displacement there. A step is
    /// searched at the already-moved point, so a grab carries the point across bins.
    func map(_ point: CGPoint) -> CGPoint {
        guard permits(point) else { return point }
        var result = point, next = 0
        while let i = candidate(at: result, limit: next) {
            let step = steps[i]
            for substep in 0..<step.substeps {
                let d = displacement(step, substep: substep, at: result)
                if d == .zero, mode != .push { break }
                result.x += d.x; result.y += d.y
            }
            next = i + 1
        }
        return result
    }

    /// **What substep `substep` of `step` moves the point at `point` by** — the one per-dab function the vector
    /// forward map and the raster map's CPU reference evaluate, and the `liquifyDab` kernel evaluates in Float.
    func displacement(_ step: Step, substep: Int, at point: CGPoint) -> CGPoint {
        let n = CGFloat(step.substeps)
        if mode == .push {
            let share = CGFloat(substep) / n
            let center = CGPoint(x: step.center.x + step.travel.x * share, y: step.center.y + step.travel.y * share)
            guard step.box.offsetBy(dx: step.travel.x * share, dy: step.travel.y * share).contains(point),
                  permits(point) else { return .zero }
            let w = grabWeight(step, radial: CGPoint(x: point.x - center.x, y: point.y - center.y), at: point)
                * selectionCoverage(point)
            return CGPoint(x: step.travel.x * w / n, y: step.travel.y * w / n)
        }
        guard step.box.contains(point), permits(point) else { return .zero }
        let radial = CGPoint(x: point.x - step.center.x, y: point.y - step.center.y)
        let strength = coverage(step, radial: radial, at: point) * power * selectionCoverage(point)
        guard strength > 0 else { return .zero }
        let raw: CGPoint
        switch mode {
        case .push: return .zero
        case .pinch: raw = CGPoint(x: -radial.x * 0.08, y: -radial.y * 0.08)
        case .expand: raw = CGPoint(x: radial.x * 0.08, y: radial.y * 0.08)
        case .twirl: raw = CGPoint(x: -radial.y * 0.08, y: radial.x * 0.08)
        }
        let length = hypot(raw.x, raw.y)
        let scale = length > 0 ? min(1, step.radius * 0.08 / length) * strength / n : 0
        return CGPoint(x: raw.x * scale, y: raw.y * scale)
    }

    private func bin(_ point: CGPoint) -> Bin {
        Bin(x: Int(floor(point.x / binSide)), y: Int(floor(point.y / binSide)))
    }

    /// The first step at index ≥ `limit` indexed in `point`'s bin. Every step is indexed over all it can move.
    private func candidate(at point: CGPoint, limit: Int) -> Int? {
        guard let candidates = bins[bin(point)] else { return nil }
        var lo = 0, hi = candidates.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if candidates[mid] < limit { lo = mid + 1 } else { hi = mid }
        }
        return lo < candidates.count ? candidates[lo] : nil
    }

    private func maskIndex(_ reference: BrushTextureRef) -> Int? {
        if let index = maskIndices[reference] { return index }
        guard let image = BrushTextureStore.mask(for: reference), let mask = AlphaMask(image) else { return nil }
        let index = masks.count
        masks.append(mask); maskIndices[reference] = index
        return index
    }

    /// Substeps keep each one's displacement gradient under its bound, from a bound on every factor's gradient:
    /// the tip, the paper grain and the one-point selection ramp.
    private func substepCount(radius: CGFloat, alpha: CGFloat, tip: PreparedTip, travel: CGPoint) -> Int {
        let tipGradient: CGFloat
        switch tip {
        case .round(let hardness):
            tipGradient = 1 / max(radius * (1 - hardness), min(1, radius)) + (mode == .push ? 1 / Self.grabCore(radius: radius) : 0)
        case .image(let mask, _, _, let centre):
            let shape = (mask.map { masks[$0].gradientBound } ?? 0) / (2 * radius) + 1
            tipGradient = mode == .push ? (centre > 0 ? shape / centre : 0) + 1 / Self.grabCore(radius: radius) : shape
        }
        let paperGradient = paper.map { $0.depth * masks[$0.mask].gradientBound / $0.side } ?? 0
        let depth = paper?.depth ?? 0
        let boundaryGradient: CGFloat = selection == nil ? 0 : 1
        if mode == .push {
            let gradient = hypot(travel.x, travel.y) * (tipGradient * (1 + 2 * depth) + paperGradient + boundaryGradient)
            return max(1, Int(ceil(gradient / Self.contraction)))
        }
        let velocityGradient = power * alpha * (0.16 + radius * 0.08 * (tipGradient + paperGradient + boundaryGradient))
        return max(1, Int(ceil(velocityGradient / 0.2)))
    }

    private struct BoundarySegment { let a: CGPoint; let b: CGPoint; let error: CGFloat }
    private func indexSelectionBoundary() {
        guard let selection else { return }
        _ = StrokeGeometry.flattened(selection, closeSubpaths: true) { [self] current, point, error in
            guard current != point else { return }
            let index = selectionEdges.count
            selectionEdges.append(BoundarySegment(a: current, b: point, error: error))
            let apron = 1 + error
            let box = CGRect(x: min(current.x, point.x), y: min(current.y, point.y),
                             width: abs(current.x - point.x), height: abs(current.y - point.y)).insetBy(dx: -apron, dy: -apron)
            for y in Int(floor(box.minY / binSide))...Int(floor(box.maxY / binSide)) {
                for x in Int(floor(box.minX / binSide))...Int(floor(box.maxX / binSide)) {
                    selectionBins[Bin(x: x, y: y), default: []].append(index)
                }
            }
        }
    }

    /// The selection's edges as flattened, each with its certified flattening error — what the raster producer
    /// rasterises its wall from.
    var selectionSegments: [(a: CGPoint, b: CGPoint, error: CGFloat)] { selectionEdges.map { ($0.a, $0.b, $0.error) } }

    /// **Whether the disc of `radius` about `center` lies inside the selection, clear of the wall's one-point ramp** —
    /// where a dab moves points exactly as it would with no selection. True with no selection.
    func isClearOfWall(_ center: CGPoint, radius: CGFloat) -> Bool {
        guard selection != nil else { return true }
        guard permits(center) else { return false }
        return selectionEdges.allSatisfy { edge in
            sqrt(StrokeGeometry.distanceSquared(from: center, toSegment: edge.a, edge.b)) - edge.error >= radius + 1
        }
    }

    private func selectionCoverage(_ point: CGPoint) -> CGFloat {
        guard selection != nil, let nearby = selectionBins[bin(point)] else { return 1 }
        let distance = nearby.reduce(CGFloat(1)) { value, index in
            let edge = selectionEdges[index]
            return min(value, max(0, sqrt(StrokeGeometry.distanceSquared(from: point, toSegment: edge.a, edge.b)) - edge.error))
        }
        return distance
    }

    /// The tip's coverage at `radial` from its centre, before flow and grain.
    func tipCoverage(_ tip: PreparedTip, radius: CGFloat, radial: CGPoint) -> CGFloat {
        switch tip {
        case .round(let hardness):
            return DabGradientCache.coverage(distanceFraction: hypot(radial.x, radial.y) / radius, hardness: hardness)
        case .image(let index, let cosine, let sine, _):
            let x = cosine * radial.x + sine * radial.y
            let y = -sine * radial.x + cosine * radial.y
            let u = x / (radius * 2) + 0.5, v = y / (radius * 2) + 0.5
            let edge = min(1, max(0, min(min(u, 1 - u), min(v, 1 - v)) * radius * 2))
            return (index.map { masks[$0].sample(x: u, y: v) } ?? 0) * edge
        }
    }

    /// The paper's grain at `point`: 1 where the paper takes the full effect.
    func grain(at point: CGPoint) -> CGFloat {
        guard let paper else { return 1 }
        let x = point.x / paper.side - floor(point.x / paper.side)
        let y = point.y / paper.side - floor(point.y / paper.side)
        return 1 - paper.depth * (1 - masks[paper.mask].sample(x: x, y: y, repeating: true))
    }

    /// A grab's weight: exactly 1 over a flat core of `grabCore` around the centre, blended to the tip over the
    /// next `grabCore`, the grain shaping only the surroundings. An image tip is first normalised by its middle.
    ///
    /// The core is flat because a weight that peaks in a point (a soft round tip's linear cone, a pattern's
    /// middle) is unstable under a grab: a point a hair off the centre moves a little slower than the pen, falls
    /// further off, slower still — its lag grows by a factor `e` every `core`-width of travel, so the texel under
    /// the pen ends up reading ink from far ahead of it (MEASURED: 44 px for Round Soft, 265 px for Streaky over a
    /// 300 px drag, before the core). Inside a flat core every point moves exactly with the pen.
    private func grabWeight(_ step: Step, radial: CGPoint, at point: CGPoint) -> CGFloat {
        var tip = tipCoverage(step.tip, radius: step.radius, radial: radial)
        if case .image(_, _, _, let centre) = step.tip { tip = centre > 0 ? min(1, tip / centre) : 0 }
        let flat = core(radius: step.radius)
        tip += (1 - tip) * min(1, max(0, 2 - hypot(radial.x, radial.y) / flat))
        guard tip > 0 else { return 0 }
        return tip * (1 - (1 - grain(at: point)) * (1 - tip))
    }

    /// The radius of a grab's flat core — where its weight is exactly 1 — and of the blend beyond it.
    static func grabCore(radius: CGFloat) -> CGFloat { max(2, radius * 0.1) }
    /// This field's grab core: `grabCore`, or wider when a map coarser than the field reads it (`minimumCore`).
    func core(radius: CGFloat) -> CGFloat { max(Self.grabCore(radius: radius), minimumCore) }

    private func coverage(_ step: Step, radial: CGPoint, at point: CGPoint) -> CGFloat {
        tipCoverage(step.tip, radius: step.radius, radial: radial) * step.alpha * grain(at: point)
    }

    struct AlphaMask {
        let width: Int; let height: Int
        let bytes: [UInt8]
        let gradientBound: CGFloat
        /// The strongest coverage anywhere in the mask.
        let peak: CGFloat
        init?(_ image: CGImage) {
            width = image.width; height = image.height
            guard let rgba = CoreGraphicsCompositor.premultipliedBytes(image, width: width, height: height) else { return nil }
            let alpha = stride(from: 3, to: rgba.count, by: 4).map { rgba[$0] }
            bytes = alpha
            peak = CGFloat(alpha.max() ?? 0) / 255
            var dx = 0, dy = 0
            for y in 0..<height { for x in 0..<width {
                let value = Int(alpha[y * width + x])
                dx = max(dx, abs(value - Int(alpha[y * width + (x + 1) % width])))
                dy = max(dy, abs(value - Int(alpha[((y + 1) % height) * width + x])))
                if x == 0 || x == width - 1 { dx = max(dx, value) }
                if y == 0 || y == height - 1 { dy = max(dy, value) }
            } }
            gradientBound = CGFloat(dx * width + dy * height) / 255
        }
        func sample(x: CGFloat, y: CGFloat, repeating: Bool = false) -> CGFloat {
            guard x >= 0, y >= 0, x <= 1, y <= 1 else { return 0 }
            let px = x * CGFloat(width) - 0.5, py = y * CGFloat(height) - 0.5
            let ix = Int(floor(px)), iy = Int(floor(py)), fx = px - CGFloat(ix), fy = py - CGFloat(iy)
            func read(_ x: Int, _ y: Int) -> CGFloat {
                if repeating {
                    let wrappedX = (x % width + width) % width, wrappedY = (y % height + height) % height
                    return CGFloat(bytes[wrappedY * width + wrappedX]) / 255
                }
                guard x >= 0, x < width, y >= 0, y < height else { return 0 }
                return CGFloat(bytes[y * width + x]) / 255
            }
            return (read(ix, iy) * (1 - fx) + read(ix + 1, iy) * fx) * (1 - fy) +
                (read(ix, iy + 1) * (1 - fx) + read(ix + 1, iy + 1) * fx) * fy
        }
    }
}

/// Vector ink moves through the field by `VectorWarp.mapping`, the one vector deform path Liquify shares with
/// Puppet (LIQUIFY.md §4). Points outside `bounds` never move: every substep's displacement is zero outside its box.
extension LiquifyField: PointWarp {
    var changedBounds: CGRect { bounds }
    var isIdentity: Bool { isEmpty }
}
