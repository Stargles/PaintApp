import CoreGraphics
import Foundation

/// A correction belongs to **one** drawing. A line is addressed before the wipe splits it into
/// runs and before the display list rewrites duplicate ids. Its two sources can share an id.
/// Only the displacement along an affected line survives, never a brush, rig or full drawing.
nonisolated struct DrawingCorrection: Codable {
    var id = UUID()
    var lines: [Line] = []

    enum Source: Hashable, Codable { case drawing(Int), subject, local }

    struct Address: Hashable, Codable {
        let source: Source
        let element: UUID
    }

    struct Line: Codable {
        var address: Address
        let count: Int
        /// Positions along the line, and the displacement there. Linear between knots.
        var knots: [SIMD3<Float>]
        /// A distinctive curve can be identified even when it has been drawn again.
        var shape: [CGPoint]
        let colour: Int?

        var isValid: Bool {
            count > 0 && !knots.isEmpty && (shape.isEmpty || shape.count == 7)
                && shape.allSatisfy { $0.x.isFinite && $0.y.isFinite }
                && knots.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && (0...1).contains($0.x) }
                && zip(knots, knots.dropFirst()).allSatisfy { $0.x < $1.x }
        }

        /// Ordered by distance along the **source** stroke, so different pen spacing and a reversed
        /// redraw work. The endpoints of fills keep their order.
        static func fractions(_ source: VectorElement, count: Int) -> [Float] {
            if let stroke = source.stroke, stroke.samples.count == count {
                let arc = Inbetween.cumulativeArc(stroke.samples.positions)
                if let length = arc.last, length > 0 { return arc.map { Float($0 / length) } }
            }
            return (0..<count).map { Float($0) / Float(max(1, count - 1)) }
        }

        /// Keep endpoints and changes of slope. A translation needs just one displacement.
        static func compress(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
            var result: [SIMD3<Float>] = []
            for point in points {
                if result.last?.x == point.x { result.removeLast() }
                result.append(point)
            }
            guard result.count > 1 else { return result }
            // Replacing a chord is allowed only when the whole section stays within 1/32 canvas
            // point. Split near the middle on failure to bound even a jagged line to O(n log n).
            var keep = [result[0]]
            func visit(_ a: Int, _ b: Int) {
                let start = result[a], end = result[b]
                for i in (a + 1)..<b {
                    let sample = result[i]
                    let diff = sample - (start + (end - start) * ((sample.x - start.x) / (end.x - start.x)))
                    if max(abs(diff.y), abs(diff.z)) > 1 / 32 {
                        let mid = (a + b) / 2
                        visit(a, mid)
                        visit(mid, b)
                        return
                    }
                }
                keep.append(end)
            }
            visit(0, result.count - 1)
            if keep.count == 2, keep[0].y == keep[1].y, keep[0].z == keep[1].z { keep.removeLast() }
            return keep
        }

        func moved(_ element: VectorElement, source: VectorElement, reversed: Bool) -> VectorElement {
            let n = Self.points(element).count
            guard n > 0, n == count || !shape.isEmpty else { return element }
            let fractions = Self.fractions(source, count: n)
            var offsets: [CGPoint] = []
            offsets.reserveCapacity(n)
            var i = 0
            for j in 0..<n {
                let u = reversed ? 1 - fractions[n - 1 - j] : fractions[j]
                while i + 1 < knots.count, knots[i + 1].x <= u { i += 1 }
                var knot = knots[i]
                if i + 1 < knots.count {
                    let next = knots[i + 1]
                    knot += (next - knot) * max(0, (u - knot.x) / (next.x - knot.x))
                }
                offsets.append(CGPoint(x: CGFloat(knot.y), y: CGFloat(knot.z)))
            }
            if reversed { offsets.reverse() }
            var index = 0
            return Self.mapping(element) { points in
                points.map { p in
                    defer { index += 1 }
                    return p + offsets[index]
                }
            }
        }

        /// A piece of a cut stroke draws its parent's walk (`DabLattice`) only where it lies as drawn.
        /// Moved, it draws its own samples, as the engine draws it at every in-between
        /// (`InbetweenSpan.placedInk`), so a line is the same points at every Timing.
        static func mapping(_ element: VectorElement, _ map: ([CGPoint]) -> [CGPoint]) -> VectorElement {
            switch element {
            case .stroke(var s):
                s.lattice = nil
                return .stroke(VectorGeometryMap.stroke(s, by: map))
            case .fill(let f): return .fill(VectorGeometryMap.fill(f, by: map))
            default: return element
            }
        }

        static func points(_ element: VectorElement) -> [CGPoint] {
            if let s = element.stroke { return s.samples.positions }
            var positions: [CGPoint] = []
            _ = mapping(element) { positions += $0; return $0 }
            return positions
        }

        static func colour(_ stroke: VectorStroke) -> Int {
            stroke.composite == .erase ? InbetweenSpan.eraserColour :
                Inbetween.colourKey(red: stroke.color.red, green: stroke.color.green, blue: stroke.color.blue)
        }

        /// Translation independent. Dots, straight lines and short marks are too interchangeable to
        /// reassign after deletion. Keep them only by their original id.
        static func shape(_ stroke: VectorStroke) -> [CGPoint] {
            guard stroke.samples.count >= 3, stroke.lattice == nil else { return [] }
            let p = Inbetween.resample(stroke.samples.positions, count: 7)
            let length = Inbetween.arcLength(p)
            guard p.count == 7, length > 2 * stroke.size else { return [] }
            let chord = p[6] - p[0]
            guard p.indices.contains(where: { Inbetween.dist(p[$0], p[0] + chord * (CGFloat($0) / 6)) > length * 0.06 })
                else { return [] }
            let centre = Inbetween.centroid(p)
            return p.map { $0 - centre }
        }
    }

    /// One uncut frame. At most two referenced drawings and the visible local edits. An unedited
    /// drawing never constructs this table in the normal render path.
    struct Frame {
        typealias Evaluation = InterpolationEvaluator.Evaluation
        let original: Evaluation
        let sources: [(Source, [VectorElement])]

        private let excluded: Set<Int>
        private let span: InbetweenSpan?
        private let segment: Int
        // The serial tool lane holds one frame while the puppet moves. Only newly affected
        // lines need a uniqueness check on that fixed source. Render frames keep no such state.
        private final class BendChecks { var unique: [Address: Bool] = [:] }
        private let checks: BendChecks?
        /// The active tool holds one working drawing across ticks. Ordinary evaluation uses its
        /// renderer’s grant and retains no extra drawing between frames.
        var grant: MemoryBudget.Grant?

        init(_ frame: Evaluation, segment: Int, span: InbetweenSpan?, bendingAt t: CGFloat? = nil) {
            self.span = span
            self.segment = segment
            checks = t == nil ? nil : BendChecks()
            var frame = frame
            if let span, let t { excluded = span.prepareBend(&frame.ink, at: t) }
            else { excluded = [] }
            original = frame
            if let span {
                sources = [(.drawing(segment), span.keyA), (.drawing(segment + 1), span.keyC), (.local, frame.localEdits)]
            } else {
                sources = [(.subject, frame.ink.map(\.element)), (.local, frame.localEdits)]
            }
        }

        /// A silhouette is an identity clue only if it was distinctive on the original drawing
        /// and is still distinctive on the replacement. Two identical eyebrows becoming one
        /// cannot turn the surviving eyebrow into its deleted twin.
        struct Curves {
            // A match in either direction has the same horizontal and vertical reach to within
            // one sample's tolerance. Bin by these two distances from the centre. Only bins
            // needed by the edits are populated. A crowded bin must abstain, never truncate.
            private struct Bin: Hashable {
                let colour: Int
                let x, y: CGFloat
            }
            private static let tolerance: CGFloat = 0.035
            private static let capacity = 128
            private let step: CGFloat
            private var bins: [Bin: [(index: Int, points: [CGPoint])]] = [:]

            private func bin(_ points: [CGPoint], _ colour: Int) -> Bin {
                var x: CGFloat = 0, y: CGFloat = 0
                for p in points { x = max(x, abs(p.x)); y = max(y, abs(p.y)) }
                return Bin(colour: colour, x: floor(x / step), y: floor(y / step))
            }

            init(_ elements: [VectorElement], for lines: [Line]) {
                step = max(.ulpOfOne, (lines.map { Inbetween.arcLength($0.shape) }.max() ?? 0) * Self.tolerance)
                let colours = Set(lines.compactMap(\.colour))
                for line in lines {
                    if let colour = line.colour { bins[bin(line.shape, colour)] = [] }
                }
                for (i, element) in elements.enumerated() {
                    guard let stroke = element.stroke else { continue }
                    let colour = Line.colour(stroke)
                    guard colours.contains(colour) else { continue }
                    let shape = Line.shape(stroke)
                    guard !shape.isEmpty else { continue }
                    let key = bin(shape, colour)
                    for x in -1...1 {
                        for y in -1...1 {
                            let near = Bin(colour: colour, x: key.x + CGFloat(x), y: key.y + CGFloat(y))
                            if let count = bins[near]?.count, count <= Self.capacity { bins[near]?.append((i, shape)) }
                        }
                    }
                }
            }

            func unique(_ line: Line) -> (index: Int, reversed: Bool)? {
                let shape = line.shape
                guard !shape.isEmpty, let colour = line.colour,
                      let candidates = bins[bin(shape, colour)], candidates.count <= Self.capacity else { return nil }
                let limit = Inbetween.arcLength(shape) * Self.tolerance
                var hit: (Int, Bool)?
                for candidate in candidates {
                    for reverse in [false, true] where shape.indices.allSatisfy({
                        Inbetween.dist(candidate.points[$0], shape[reverse ? 6 - $0 : $0]) <= limit
                    }) {
                        if hit != nil { return nil }
                        hit = (candidate.index, reverse)
                    }
                }
                return hit
            }
        }

        typealias Matches = [Int: (line: Int, reversed: Bool)]

        /// Only drawing sources have stable positions through Timing. Local edits may appear
        /// or disappear and Reproject supplies its own subject, so resolve those separately.
        func matches(_ correction: DrawingCorrection) -> Matches {
            let lines = correction.lines
            func resolve(_ source: Source, _ elements: [VectorElement], start: Int, into result: inout Matches) {
                let indexes = lines.indices.filter { lines[$0].address.source == source }
                guard !indexes.isEmpty else { return }
                var ids: [UUID: [Int]] = [:]
                for i in indexes { ids[lines[i].address.element] = [] }
                for i in elements.indices { ids[elements[i].id]?.append(i) }
                var missing: [Int] = []
                for i in indexes {
                    let line = lines[i]
                    if let indices = ids[line.address.element], !indices.isEmpty {
                        if indices.count == 1 { result[start + indices[0]] = (i, false) }
                    } else if !line.shape.isEmpty, case .drawing = source { missing.append(i) }
                }
                guard !missing.isEmpty else { return }
                let curves = Curves(elements, for: missing.map { lines[$0] })
                var claims: [Int: [(Int, Bool)]] = [:]
                for i in missing {
                    guard let hit = curves.unique(lines[i]), result[start + hit.index] == nil else { continue }
                    claims[start + hit.index, default: []].append((i, hit.reversed))
                }
                for (i, hits) in claims where hits.count == 1 { result[i] = hits[0] }
            }
            var result: Matches = [:]
            if let span {
                result = span.matches(for: correction.id, segment: segment) {
                    var drawing: Matches = [:]
                    resolve(.drawing(segment), span.keyA, start: 0, into: &drawing)
                    resolve(.drawing(segment + 1), span.keyC, start: span.keyA.count, into: &drawing)
                    return drawing
                }
            } else {
                resolve(.subject, sources[0].1, start: 0, into: &result)
            }
            resolve(.local, original.localEdits, start: original.ink.count, into: &result)
            return result
        }

        func applying(_ correction: DrawingCorrection) -> Evaluation {
            applying(correction, matches: matches(correction))
        }

        private func applying(_ correction: DrawingCorrection, matches: Matches) -> Evaluation {
            var result = original
            for (index, match) in matches {
                let line = correction.lines[match.line]
                if index < result.ink.count {
                    let first = sources[0].1
                    let source = index < first.count ? first[index] : sources[1].1[index - first.count]
                    result.ink[index].element = line.moved(original.ink[index].element,
                        source: source, reversed: match.reversed)
                } else {
                    let i = index - result.ink.count, edit = original.localEdits[i]
                    result.localEdits[i] = line.moved(edit, source: edit, reversed: false)
                }
            }
            return result
        }

        /// Bend the uncut copies from both ends. Otherwise half the drawing straightens as Timing
        /// crosses the wipe. Repeated edits replace each line's total correction against the source.
        func correcting(_ previous: DrawingCorrection, through warp: PointWarp, pose: PoseMap? = nil,
                        presenting: ((Evaluation) -> Void)? = nil) -> DrawingCorrection? {
            guard !warp.isIdentity else { return nil }
            let matches = previous.lines.isEmpty ? [:] : matches(previous)
            var visible = applying(previous, matches: matches)
            let before = visible.ink.map(\.element) + visible.localEdits
            let poses = pose.map { pose in Dictionary(uniqueKeysWithValues: Set(before.map(\.id)).map { ($0, pose) }) } ?? [:]
            let after = VectorWarp.mapping(before, through: warp, poses: poses)
            var changed = Set<Address>(), updates: [Line] = []
            var index = 0
            for (source, elements) in sources {
                var seen = Set<UUID>(), duplicates = Set<UUID>()
                for element in elements where !seen.insert(element.id).inserted { duplicates.insert(element.id) }
                let firstUpdate = updates.count
                for element in elements {
                    defer { index += 1 }
                    guard !excluded.contains(index), !duplicates.contains(element.id),
                          !before[index].hasSameGeometry(as: after[index]) else { continue }
                    let base = index < original.ink.count ? original.ink[index].element : element
                    let p = Line.points(base), q = Line.points(after[index])
                    guard !p.isEmpty, p.count == q.count else { continue }
                    // Puppet can preview this same mapping, with no second walk through the lattice.
                    if presenting != nil {
                        if index < visible.ink.count { visible.ink[index].element = after[index] }
                        else { visible.localEdits[index - visible.ink.count] = after[index] }
                    }
                    let address = Address(source: source, element: element.id)
                    changed.insert(matches[index].map { previous.lines[$0.line].address } ?? address)
                    let fractions = Line.fractions(element, count: p.count)
                    let knots = Line.compress(p.indices.map { i in
                        let delta = q[i] - p[i]
                        return SIMD3(fractions[i], Float(delta.x), Float(delta.y))
                    })
                    if knots.allSatisfy({ $0.y == 0 && $0.z == 0 }) { continue }
                    updates.append(Line(address: address, count: p.count, knots: knots,
                                        shape: element.stroke.map(Line.shape) ?? [],
                                        colour: element.stroke.map(Line.colour)))
                }
                guard case .drawing = source else { continue }
                let unchecked = updates[firstUpdate...].filter { !$0.shape.isEmpty && checks?.unique[$0.address] == nil }
                let curves = unchecked.isEmpty ? nil : Curves(elements, for: unchecked)
                for i in firstUpdate..<updates.count where !updates[i].shape.isEmpty {
                    let address = updates[i].address
                    let unique = checks?.unique[address] ?? (curves?.unique(updates[i]) != nil)
                    checks?.unique[address] = unique
                    if !unique { updates[i].shape = [] }
                }
            }
            guard !changed.isEmpty else { return nil }
            presenting?(visible)
            return DrawingCorrection(lines: previous.lines.filter { !changed.contains($0.address) } + updates)
        }
    }

    var undoBytes: Int { lines.reduce(0) { $0 + 256 + 16 * $1.knots.count } }

    func mapped(by transform: CGAffineTransform) -> DrawingCorrection {
        guard !lines.isEmpty else { return self }
        var moved = self
        moved.id = UUID()
        var linear = transform
        linear.tx = 0
        linear.ty = 0
        for i in lines.indices {
            moved.lines[i].shape = lines[i].shape.map { $0.applying(linear) }
            moved.lines[i].knots = lines[i].knots.map {
                let p = CGPoint(x: CGFloat($0.y), y: CGFloat($0.z)).applying(linear)
                return SIMD3($0.x, Float(p.x), Float(p.y))
            }
        }
        return moved
    }
}

/// A long curve can have many knots. Like a precise brush stroke, save coordinates as little-endian
/// Float32. Do not persist SIMD3's padding or round-trip a screen coordinate through Float16.
extension DrawingCorrection.Line {
    private struct Record: Codable {
        let address: DrawingCorrection.Address
        let count: Int
        let colour: Int?
        let knots: Data
        let shape: Data
    }

    func encode(to encoder: Encoder) throws {
        func packed(_ coordinates: [Float]) -> Data {
            coordinates.map { $0.bitPattern.littleEndian }.withUnsafeBytes { Data($0) }
        }
        try Record(address: address, count: count, colour: colour,
                   knots: packed(knots.flatMap { [$0.x, $0.y, $0.z] }),
                   shape: packed(shape.flatMap { [Float($0.x), Float($0.y)] })).encode(to: encoder)
    }

    init(from decoder: Decoder) throws {
        let record = try Record(from: decoder)
        guard record.knots.count.isMultiple(of: 12), record.shape.isEmpty || record.shape.count == 56 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Incomplete drawing correction"))
        }
        func value(_ raw: UnsafeRawBufferPointer, _ offset: Int) -> Float {
            Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
        }
        address = record.address
        count = record.count
        colour = record.colour
        knots = record.knots.withUnsafeBytes { raw in
            stride(from: 0, to: raw.count, by: 12).map { SIMD3(value(raw, $0), value(raw, $0 + 4), value(raw, $0 + 8)) }
        }
        shape = record.shape.withUnsafeBytes { raw in
            stride(from: 0, to: raw.count, by: 8).map { CGPoint(x: CGFloat(value(raw, $0)), y: CGFloat(value(raw, $0 + 4))) }
        }
    }
}
