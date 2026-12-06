import CoreGraphics
import Foundation

// Rigid first (docs/INTERPOLATION_V2.md §12 R8): before any line is matched, each piece of key A is laid
// onto key C as rigidly as it fits — turned and moved, never bent — so lines are matched where their
// positions relative to each other agree in both drawings.

extension Inbetween {

    enum PieceAlignment {

        /// Seeds tried per piece besides its reference: the key-C lines and pieces nearest its size.
        static let seedsPerPiece = 8

        /// Each piece of key A's rigid motion onto key C (rotation and translation; `scale` is 1).
        ///
        /// Pieces are fitted largest first. A piece drawn inside a larger one (an eye in a head, a
        /// highlight in a ball) starts from that one's motion and pays for leaving it; any other piece
        /// starts from where the whole drawing went, unturned. Each piece tries landing where that reference takes it and
        /// on every key-C line or piece of about its size (centre on centre), at every 15° of turn,
        /// slid by closest-point fitting onto key C's ink of its own colour. The fit with the least ink
        /// left off key C wins, plus a small price for leaving the reference, so two equally good
        /// landings are settled by where the rest went; colliding pieces are settled together.
        static func fit(linesA: [InkLine], pieces: Pieces, linesC: [InkLine], whole drawing: Similarity,
                        cell h: CGFloat, diag: CGFloat) -> [Similarity] {
            guard pieces.count > 0 else { return [] }
            // The whole drawing's fit gives where things went, not a turn: it is pulled round by
            // whatever moved most, so a piece not inside another starts from "not turned".
            let inkA = linesA.flatMap(\.footprint.pts), centreA = Inbetween.centroid(inkA)
            let whole = Similarity(angle: 0, scale: 1, translation: drawing.applied(to: centreA) - centreA)
            let ptsOf = (0..<pieces.count).map { pi in
                linesA.indices.filter { pieces.pieceOfLine[$0] == pi }.flatMap { linesA[$0].footprint.pts }
            }
            let colourOf = (0..<pieces.count).map { pi -> Int? in
                let cs = Set(linesA.indices.filter { pieces.pieceOfLine[$0] == pi }.map { linesA[$0].colour })
                return cs.count == 1 ? cs.first : nil
            }
            let allC = linesC.flatMap(\.footprint.pts)
            guard !allC.isEmpty else { return Array(repeating: whole, count: pieces.count) }
            var targets: [Int?: PointCloudIndex] = [nil: PointCloudIndex(allC)]
            // Key C's ink as the back check reads it: a few hundred points, scanned in a line (a grid
            // query over a piece the size of the page visits thousands of empty cells).
            func sample(_ ink: [CGPoint]) -> [CGPoint] {
                stride(from: 0, to: ink.count, by: max(1, ink.count / (4 * probeSize))).map { ink[$0] }
            }
            var samples: [Int?: [CGPoint]] = [nil: sample(allC)]
            for col in Set(linesC.map(\.colour)) where linesA.contains(where: { $0.colour == col }) {
                let ink = linesC.filter { $0.colour == col }.flatMap(\.footprint.pts)
                targets[col] = PointCloudIndex(ink); samples[col] = sample(ink)
            }
            // Landing places in key C: every line, and every piece of more than one line.
            let piecesC = Pieces(linesC, cell: h, diag: diag)
            var places: [Shape] = linesC.map { Shape($0.footprint.pts, colour: $0.colour) }
            for pc in 0..<piecesC.count {
                let ls = linesC.indices.filter { piecesC.pieceOfLine[$0] == pc }
                if ls.count > 1 { places.append(Shape(ls.flatMap { linesC[$0].footprint.pts }, colour: nil)) }
            }

            let shapes = ptsOf.map { Shape($0, colour: nil) }
            let linesOfC = linesC.map { Shape($0.footprint.pts, colour: $0.colour) }
            let order = shapes.indices.sorted { (shapes[$0].size, -$0) > (shapes[$1].size, -$1) }
            /// A chosen fit slid into place with all of the piece's ink (the scan compares a sample).
            func settle(_ pi: Int, _ s: Similarity) -> Similarity {
                slide(s, source: ptsOf[pi], target: targets[colourOf[pi]] ?? targets[nil]!, iterations: 20, settled: 0.05 * h)
            }
            var fitted = [Similarity?](repeating: nil, count: pieces.count)
            var options = [[Option]](repeating: [], count: pieces.count)
            var parent = [Int?](repeating: nil, count: pieces.count)
            for pi in order {
                let me = shapes[pi], src = ptsOf[pi]
                guard !src.isEmpty else { fitted[pi] = whole; continue }
                parent[pi] = order.lazy.filter { fitted[$0] != nil && shapes[$0].size > me.size
                    && shapes[$0].box.contains(me.centre) }
                    .min { shapes[$0].size < shapes[$1].size }
                let reference = parent[pi].map { fitted[$0]! } ?? whole
                let target = targets[colourOf[pi]] ?? targets[nil]!
                let backC = samples[colourOf[pi]] ?? samples[nil]!
                let cap = max(0.25 * me.size, 4 * h)
                /// The ink left off key C (mean distance to it, as a share of the piece's size), plus a
                /// price for leaving the reference.
                func score(_ s: Similarity, _ pts: Cloud, turnPrice: CGFloat) -> CGFloat {
                    // Both ways: the piece's ink onto key C, and key C's ink where the piece lands onto
                    // the piece (taken back into key A, where the piece's own index is). A short stroke
                    // turned sideways lies on some other ink well, but leaves the ink it should have
                    // explained bare.
                    var off: CGFloat = 0
                    for p in pts.points { off += min(target.nearest(to: s.applied(to: p)).map { $0.distanceSquared.squareRoot() } ?? cap, cap) }
                    let undo = s.inverse
                    var back: CGFloat = 0, n: CGFloat = 0
                    let at = s.applied(to: me.centre), r = 0.6 * me.size + 2 * h
                    let near = backC.filter { q in let d = q - at; return d.x * d.x + d.y * d.y <= r * r }
                    for k in stride(from: 0, to: near.count, by: max(1, near.count / max(pts.points.count, 1))) {
                        back += min(pts.index.nearest(to: undo.applied(to: near[k])).map { $0.distanceSquared.squareRoot() } ?? cap, cap); n += 1
                    }
                    let fit = (off / CGFloat(max(pts.points.count, 1)) + back / max(n, 1)) / 2 / max(me.size, 4 * h)
                    let moved = Inbetween.dist(s.applied(to: me.centre), reference.applied(to: me.centre)) / diag
                    var turn = abs(s.angle - reference.angle).truncatingRemainder(dividingBy: 2 * .pi)
                    if turn > .pi { turn = 2 * .pi - turn }
                    return fit + 0.1 * moved + turnPrice * turn / .pi
                }
                /// The key-C line of about the piece's size that the fit lays its centre on, if any.
                func landing(_ s: Similarity) -> Int? {
                    let at = s.applied(to: me.centre)
                    return linesOfC.indices.filter { k in
                        let r = linesOfC[k].size / max(me.size, 1e-6)
                        return r > 0.5 && r < 2 && Inbetween.dist(linesOfC[k].centre, at) < 0.5 * me.size
                    }.min { Inbetween.dist(linesOfC[$0].centre, at) < Inbetween.dist(linesOfC[$1].centre, at) }
                }
                // Where the piece's centre may land: where the reference takes it, and the centre of
                // every key-C line or piece of about its size.
                var landings = [reference.applied(to: me.centre)]
                landings += places.indices.filter { k in
                    let r = places[k].size / max(me.size, 1e-6)
                    return r > 0.5 && r < 2 && (places[k].colour == nil || colourOf[pi] == nil || places[k].colour == colourOf[pi])
                }.sorted { k, l in
                    (abs(log(places[k].size / me.size)), k) < (abs(log(places[l].size / me.size)), l)
                }.prefix(seedsPerPiece).map { places[$0].centre }
                // One landing for places that coincide (a line and the piece it is all of).
                landings = landings.enumerated().filter { k, p in
                    !landings.prefix(k).contains { Inbetween.dist($0, p) < 0.05 * me.size }
                }.map(\.element)
                let probe = Cloud(stride(from: 0, to: src.count, by: max(1, src.count / probeSize)).map { src[$0] })
                let sketch = Cloud(stride(from: 0, to: probe.points.count, by: max(1, probe.points.count / sketchSize)).map { probe.points[$0] })
                func placed(_ at: CGPoint, _ angle: CGFloat, _ pts: Cloud, iterations: Int) -> Similarity {
                    let r = Similarity(angle: angle, scale: 1, translation: .zero)
                    return slide(Similarity(angle: angle, scale: 1, translation: at - r.applied(to: me.centre)),
                                 source: pts.points, target: target, iterations: iterations, settled: 0.05 * h)
                }
                // The turn at each landing, scanned every 45° roughly (few points, few slides); the
                // landings that fit best are then placed finely. A turn has to earn its place: a round
                // shape fits any turn of itself, and its sketch noise or a small mark inside it would
                // otherwise spin the whole piece. It is kept only when it leaves less ink off key C than
                // no turn, by a stated share of the piece's size.
                let rough = landings.map { at -> (at: CGPoint, turn: Int, score: CGFloat) in
                    var best = (at: at, turn: 0, score: CGFloat.infinity), flat = CGFloat.infinity
                    for k in 0..<turnSteps {
                        let a = reference.angle + 2 * .pi * CGFloat(k) / CGFloat(turnSteps)
                        let sc = score(placed(at, a, sketch, iterations: 3), sketch, turnPrice: 0)
                        if k == 0 { flat = sc }
                        if sc < best.score { best = (at, k, sc) }
                    }
                    // A turn not even half way to earning its place roughly is not looked at finely.
                    if best.score + turnEvidence(2 * .pi * CGFloat(best.turn) / CGFloat(turnSteps)) / 2 >= flat { best.turn = 0 }
                    return best
                }
                var mine: [Option] = []
                for r in rough.sorted(by: { $0.score < $1.score }).prefix(finePlacements) {
                    let flat = placed(r.at, reference.angle, probe, iterations: 8)
                    let flatScore = score(flat, probe, turnPrice: 0)
                    var angle = reference.angle
                    if r.turn != 0 {
                        var turn = reference.angle + 2 * .pi * CGFloat(r.turn) / CGFloat(turnSteps)
                        var turnScore = score(placed(r.at, turn, probe, iterations: 8), probe, turnPrice: 0)
                        for step in [CGFloat.pi / 12, .pi / 24, .pi / 72] {
                            let centre = turn
                            for a in [centre - step, centre + step] {
                                let sc = score(placed(r.at, a, probe, iterations: 8), probe, turnPrice: 0)
                                if sc < turnScore { turn = a; turnScore = sc }
                            }
                        }
                        if turnScore + turnEvidence(turn - reference.angle) < flatScore { angle = turn }
                    }
                    let s = angle == reference.angle ? flat : placed(r.at, angle, probe, iterations: 8)
                    let o = Option(fit: s, score: angle == reference.angle ? flatScore : score(s, probe, turnPrice: 0.03), landing: landing(s))
                    // The best way onto each landing place.
                    if let k = mine.firstIndex(where: { $0.landing == o.landing }) {
                        if o.score < mine[k].score { mine[k] = o }
                    } else { mine.append(o) }
                }
                mine.sort { $0.score < $1.score }
                options[pi] = mine
                fitted[pi] = mine.first.map { settle(pi, $0.fit) } ?? whole
            }
            // The layout (R8): two pieces of key A never land on the same key-C line, and pieces drawn
            // inside one piece keep how they sit relative to each other. A head turning slides each eye
            // further than the gap between the eyes, so each eye alone lands on the nearer eye of key C
            // (both on the same one), or on the one nearer its own shape (the far eye narrows): the eyes
            // cross. Such pieces take, together, the combination of distinct landings with the least
            // total misfit and drift, plus what it changes in how they sit relative to each other.
            let chosen = options.map { $0.isEmpty ? nil : 0 as Int? }
            for group in groups(options, chosen, parent: parent, order: order) {
                var best: [Int]? = nil, bestTotal = CGFloat.infinity
                func walk(_ g: Int, _ picks: [Int], _ total: CGFloat, _ used: Set<Int>) {
                    if total >= bestTotal { return }
                    guard g < group.count else { bestTotal = total; best = picks; return }
                    let me = group[g], opts = options[me]
                    for (k, o) in opts.prefix(4).enumerated() {
                        if let l = o.landing, used.contains(l) { continue }
                        var layout: CGFloat = 0
                        for (h, other) in group.prefix(g).enumerated() {
                            let q = options[other][picks[h]].fit
                            let before = shapes[me].centre - shapes[other].centre
                            let after = o.fit.applied(to: shapes[me].centre) - q.applied(to: shapes[other].centre)
                            let turned = Similarity(angle: (o.fit.angle + q.angle) / 2, scale: 1, translation: .zero)
                            layout += Inbetween.dist(after, turned.applied(to: before)) / diag
                        }
                        walk(g + 1, picks + [k], total + o.score + layoutPrice * layout, o.landing.map { used.union([$0]) } ?? used)
                    }
                }
                walk(0, [], 0, [])
                if let best { for (g, k) in best.enumerated() { fitted[group[g]] = settle(group[g], options[group[g]][k].fit) } }
            }
            return fitted.map { $0 ?? whole }
        }

        /// One way a piece can lie on key C: the fit, its score, and the key-C line it lands on.
        struct Option {
            let fit: Similarity, score: CGFloat, landing: Int?
        }

        /// Pieces whose landings are chosen together: the pieces drawn inside one piece (a face's eyes,
        /// nose and mouth), and any others whose first choices land on the same key-C line, joined
        /// transitively; at most six a group, largest first (the rest keep their own best).
        static func groups(_ options: [[Option]], _ chosen: [Int?], parent: [Int?], order: [Int]) -> [[Int]] {
            var link = Array(options.indices)
            func find(_ x: Int) -> Int { link[x] == x ? x : find(link[x]) }
            func join(_ x: Int, _ y: Int) { let a = find(x), b = find(y); if a != b { link[a] = b } }
            var byLanding = [Int: Int](), byParent = [Int: Int]()
            for (pi, k) in chosen.enumerated() {
                guard let k else { continue }
                if let l = options[pi][k].landing { if let o = byLanding[l] { join(pi, o) } else { byLanding[l] = pi } }
                if let p = parent[pi] { if let o = byParent[p] { join(pi, o) } else { byParent[p] = pi } }
            }
            var out = [Int: [Int]]()
            for pi in order where chosen[pi] != nil { out[find(pi), default: []].append(pi) }
            return out.values.filter { $0.count > 1 }.map { Array($0.prefix(6)) }.sorted { $0[0] < $1[0] }
        }

        /// The price, per drawing size, of moving grouped pieces relative to each other.
        static let layoutPrice: CGFloat = 0.5

        /// Points of a piece, and of key C around where it lands, compared while scanning turns.
        static let probeSize = 120

        /// Points of a piece compared in the first, rough pass over the turns.
        static let sketchSize = 24

        /// Landing places placed finely, the best by the rough scan.
        static let finePlacements = 4

        /// Turns tried roughly per landing place (every 45°), each then refined to 2.5° (the refining
        /// reaches 25° either side, so no turn falls between the steps). Most of the fit's cost: 12 steps
        /// cost the ball's Generate 2.5 ms more and placed nothing differently.
        static let turnSteps = 8

        /// How much less ink a turn must leave off key C than no turn, as a share of the piece's size:
        /// 1.5 %, and 1.5 % more per quarter turn. Two keys rarely turn a part far in the picture's plane,
        /// and a shape that is nearly symmetric (a cube seen turning in depth) fits a quarter turn of
        /// itself almost as well as its true motion; a breakdown key settles a big turn. Measured on the
        /// bench scenes (1024–5000): a ball turned 52° gains about 3 % (at 1536² under the 3 % a steeper
        /// bar of 2.5 % per quarter asked, and lost its turn), false turns at most 0.8 %.
        static func turnEvidence(_ turn: CGFloat) -> CGFloat {
            var a = abs(turn).truncatingRemainder(dividingBy: 2 * .pi)
            if a > .pi { a = 2 * .pi - a }
            return 0.015 + 0.015 * a / (.pi / 2)
        }

        /// `start` moved, not turned, by closest-point fitting of `source` onto `target`.
        static func slide(_ start: Similarity, source: [CGPoint], target: PointCloudIndex, iterations: Int = 20,
                          settled: CGFloat = 1e-6) -> Similarity {
            var s = start
            for _ in 0..<iterations {
                var d = CGPoint.zero, n: CGFloat = 0
                for p in source {
                    let q = s.applied(to: p)
                    guard let hit = target.nearest(to: q) else { continue }
                    d = d + (hit.point - q); n += 1
                }
                guard n > 0 else { break }
                let step = d * (1 / n)
                s.translation = s.translation + step
                if Inbetween.len(step) < settled { break }
            }
            return s
        }

        /// Points and their index.
        struct Cloud {
            let points: [CGPoint], index: PointCloudIndex
            init(_ points: [CGPoint]) { self.points = points; index = PointCloudIndex(points) }
        }

        /// A set of ink points as a landing place: its centre, size and box.
        struct Shape {
            let centre: CGPoint, size: CGFloat, box: CGRect
            let colour: Int?

            init(_ pts: [CGPoint], colour: Int?) {
                self.colour = colour
                centre = Inbetween.centroid(pts)
                box = Inbetween.bounds(pts)
                size = max(box.width, box.height)
            }
        }
    }
}
