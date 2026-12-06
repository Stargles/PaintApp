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
            var grids: [Int?: Grid] = [nil: Grid(allC, cell: 4 * h)]
            for col in Set(linesC.map(\.colour)) where linesA.contains(where: { $0.colour == col }) {
                let ink = linesC.filter { $0.colour == col }.flatMap(\.footprint.pts)
                targets[col] = PointCloudIndex(ink); grids[col] = Grid(ink, cell: 4 * h)
            }
            let gridC = { (colour: Int?) -> Grid in grids[colour] ?? grids[nil]! }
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
            var fitted = [Similarity?](repeating: nil, count: pieces.count)
            var options = [[Option]](repeating: [], count: pieces.count)
            for pi in order {
                let me = shapes[pi], src = ptsOf[pi]
                guard !src.isEmpty else { fitted[pi] = whole; continue }
                let reference = order.lazy.filter { fitted[$0] != nil && shapes[$0].size > me.size
                    && shapes[$0].box.contains(me.centre) }
                    .min { shapes[$0].size < shapes[$1].size }.map { fitted[$0]! } ?? whole
                let target = targets[colourOf[pi]] ?? targets[nil]!
                let cap = max(0.25 * me.size, 4 * h)
                /// The ink left off key C (mean distance to it, as a share of the piece's size), plus a
                /// price for leaving the reference.
                func score(_ s: Similarity, _ pts: [CGPoint], turnPrice: CGFloat) -> CGFloat {
                    // Both ways: the piece's ink onto key C, and key C's ink where the piece lands onto
                    // the piece. A short stroke turned sideways lies on some other ink well, but leaves
                    // the ink it should have explained bare.
                    var off: CGFloat = 0
                    let mapped = pts.map(s.applied(to:))
                    for p in mapped { off += min(target.nearest(to: p).map { $0.distanceSquared.squareRoot() } ?? cap, cap) }
                    let mine = Grid(mapped, cell: max(cap / 2, 2 * h))
                    var back: CGFloat = 0, n: CGFloat = 0
                    for k in gridC(colourOf[pi]).within(s.applied(to: me.centre), 0.6 * me.size + 2 * h) {
                        back += min(mine.nearest(gridC(colourOf[pi]).points[k])?.distance ?? cap, cap); n += 1
                    }
                    let fit = (off / CGFloat(max(pts.count, 1)) + back / max(n, 1)) / 2 / max(me.size, 4 * h)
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
                let probe = stride(from: 0, to: src.count, by: max(1, src.count / 120)).map { src[$0] }
                var mine: [Option] = []
                for at in landings {
                    // The turn, scanned every 15° from the reference's and slid into place at each. A turn
                    // has to earn its place: a round shape fits any turn of itself, and its sketch noise
                    // or a small mark inside it would otherwise spin the whole piece. It is kept only when
                    // it leaves less ink off key C than no turn, by a stated share of the piece's size.
                    func placed(_ angle: CGFloat, _ pts: [CGPoint], iterations: Int) -> Similarity {
                        let r = Similarity(angle: angle, scale: 1, translation: .zero)
                        return slide(Similarity(angle: angle, scale: 1, translation: at - r.applied(to: me.centre)),
                                     source: pts, target: target, iterations: iterations)
                    }
                    let flat = placed(reference.angle, probe, iterations: 8)
                    var turn = flat, turnScore = score(flat, probe, turnPrice: 0)
                    for k in 1..<turnSteps {
                        let a = reference.angle + 2 * .pi * CGFloat(k) / CGFloat(turnSteps)
                        let f = placed(a, probe, iterations: 8), sc = score(f, probe, turnPrice: 0)
                        if sc < turnScore { turn = f; turnScore = sc }
                    }
                    var angle = reference.angle
                    if turnScore + turnEvidence(turn.angle - reference.angle) < score(flat, probe, turnPrice: 0) {
                        angle = turn.angle
                        for k in -3...3 where k != 0 {
                            let a = turn.angle + CGFloat(k) * .pi / 72
                            let f = placed(a, probe, iterations: 8), sc = score(f, probe, turnPrice: 0)
                            if sc < turnScore { angle = a; turnScore = sc }
                        }
                    }
                    let s = placed(angle, src, iterations: 20)
                    let o = Option(fit: s, score: score(s, src, turnPrice: 0.03), landing: landing(s))
                    // The best way onto each landing place.
                    if let k = mine.firstIndex(where: { $0.landing == o.landing }) {
                        if o.score < mine[k].score { mine[k] = o }
                    } else { mine.append(o) }
                }
                mine.sort { $0.score < $1.score }
                options[pi] = mine
                fitted[pi] = mine.first?.fit ?? whole
            }
            // The layout (R8): two pieces of key A never land on the same key-C line. A head turning
            // slides each eye further than the gap between the eyes, so each eye alone lands on the
            // nearer eye of key C — both on the same one. Pieces that collide take, together, the
            // combination of distinct landings with the least total misfit and drift, plus what it
            // changes in how they sit relative to each other (the eyes must not cross).
            var chosen = options.map { $0.isEmpty ? nil : 0 as Int? }
            for group in collisions(options, chosen) {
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
                if let best { for (g, k) in best.enumerated() { chosen[group[g]] = k; fitted[group[g]] = options[group[g]][k].fit } }
            }
            return fitted.map { $0 ?? whole }
        }

        /// One way a piece can lie on key C: the fit, its score, and the key-C line it lands on.
        struct Option {
            let fit: Similarity, score: CGFloat, landing: Int?
        }

        /// Groups of pieces whose chosen landings collide (each piece's first option), joined
        /// transitively, at most six pieces a group (the rest keep their own best).
        static func collisions(_ options: [[Option]], _ chosen: [Int?]) -> [[Int]] {
            var byLanding = [Int: [Int]]()
            for (pi, k) in chosen.enumerated() {
                if let k, let l = options[pi][k].landing { byLanding[l, default: []].append(pi) }
            }
            return byLanding.sorted { $0.key < $1.key }.map(\.value).filter { $0.count > 1 }.map { Array($0.prefix(6)) }
        }

        /// The price, per drawing size, of moving colliding pieces relative to each other.
        static let layoutPrice: CGFloat = 0.5

        /// Turns tried per landing place (every 15°).
        static let turnSteps = 24

        /// How much less ink a turn must leave off key C than no turn, as a share of the piece's size:
        /// 3 %, and 2.5 % more per quarter turn. Two keys rarely turn a part far in the picture's plane,
        /// and a shape that is nearly symmetric (a cube seen turning in depth) fits a quarter turn of
        /// itself almost as well as its true motion; a breakdown key settles a big turn.
        static func turnEvidence(_ turn: CGFloat) -> CGFloat {
            var a = abs(turn).truncatingRemainder(dividingBy: 2 * .pi)
            if a > .pi { a = 2 * .pi - a }
            return 0.03 + 0.025 * a / (.pi / 2)
        }

        /// `start` moved, not turned, by closest-point fitting of `source` onto `target`.
        static func slide(_ start: Similarity, source: [CGPoint], target: PointCloudIndex, iterations: Int = 20) -> Similarity {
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
                if Inbetween.len(step) < 1e-6 { break }
            }
            return s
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
