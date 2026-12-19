import CoreGraphics
import XCTest

/// **The owner's own key drawings, interpolated** (TODO 40, his Dec 9 recordings 191748 and 191913:
/// `InbetweenBenchScenes.ownerKeys`). He scrubbed to the middle and saw lines drawn in both keys gone —
/// the neck and collar in 191748 — and stray lines where neither key has ink. Judged here the way he
/// looked, on the drawing at each in-between:
/// - **vanished**: of key A's ink that key C also has within 30 px (drawn in both keys, so it should be on
///   every in-between), the share with no ink at half strength or more within 30 px;
/// - **stray**: of the ink at half strength or more, the share farther than 60 px from both keys' ink.
/// A drawing can pass those broad checks even with breaks or zigzags. The local tests below guard
/// the lips, hair and collar through the texture hand-over.
/// Pure value code: no app, no UI.
final class InbetweenOwnerScenesLogicTests: XCTestCase {

    private let ts: [CGFloat] = [0.25, 0.4, 0.5, 0.6, 0.75]

    /// Polylines resampled every `step` px, so a measure reads the ink, not where the pen sampled it.
    private func dense(_ lines: [[CGPoint]], step: CGFloat = 4) -> [CGPoint] {
        var out: [CGPoint] = []
        for l in lines {
            guard let first = l.first else { continue }
            out.append(first)
            for (p, q) in zip(l, l.dropFirst()) {
                let n = max(1, Int(ceil(Inbetween.dist(p, q) / step)))
                for k in 1...n { out.append(p + (q - p) * (CGFloat(k) / CGFloat(n))) }
            }
        }
        return out
    }

    /// The runs of a placed stroke drawn at half strength or more.
    private func visibleRuns(_ frame: [Inbetween.Engine.PlacedStroke]) -> [[CGPoint]] {
        var runs: [[CGPoint]] = []
        for st in frame {
            var run: [CGPoint] = []
            for (p, o) in zip(st.points, st.opacity) {
                if o >= 0.5 { run.append(p) } else if !run.isEmpty { runs.append(run); run = [] }
            }
            if !run.isEmpty { runs.append(run) }
        }
        return runs
    }

    private func measures(_ scene: String) -> [(t: CGFloat, vanished: CGFloat, stray: CGFloat)] {
        let keys = InbetweenBenchScenes.ownerKeys(scene)!
        let a = keys[0].map { Inbetween.Stroke(points: $0) }, c = keys[1].map { Inbetween.Stroke(points: $0) }
        let engine = Inbetween.Engine(keyA: a, keyC: c)
        let inkA = dense(keys[0]), inkC = dense(keys[1])
        let gridC = Inbetween.Grid(inkC, cell: 30), gridKeys = Inbetween.Grid(inkA + inkC, cell: 60)
        let both = inkA.filter { !gridC.within($0, 30).isEmpty }
        return ts.map { t in
            let vis = dense(visibleRuns(engine.frame(at: t)))
            let gridV = Inbetween.Grid(vis, cell: 30)
            let vanished = both.filter { gridV.within($0, 30).isEmpty }.count
            let stray = vis.filter { gridKeys.within($0, 60).isEmpty }.count
            return (t, CGFloat(vanished) / CGFloat(max(both.count, 1)), CGFloat(stray) / CGFloat(max(vis.count, 1)))
        }
    }

    private func assertDrawn(_ scene: String, vanished bound: CGFloat = 0.045, file: StaticString = #filePath, line: UInt = #line) {
        for m in measures(scene) {
            print(String(format: "%@ t %.2f vanished %.1f%% stray %.1f%%", scene, m.t, 100 * m.vanished, 100 * m.stray))
            XCTAssertLessThan(m.vanished, bound, "\(scene), t \(m.t): \(Int(100 * m.vanished)) % of the ink both keys draw is gone",
                              file: file, line: line)
            XCTAssertLessThan(m.stray, 0.01, "\(scene), t \(m.t): \(Int(100 * m.stray)) % of the drawn ink is where neither key has any",
                              file: file, line: line)
        }
    }

    /// 191748: the body held, the head nearly so. The neck diagonal and collar are drawn in both keys.
    func testRecording191748KeepsTheInkBothKeysDrawAndAddsNoStrayLines() {
        assertDrawn("owner191748")
    }

    /// 191913: the head moves 60–140 px. The face and the arm's outline are drawn in both keys.
    func testRecording191913KeepsTheInkBothKeysDrawAndAddsNoStrayLines() {
        assertDrawn("owner191913")
    }

    /// His head turn ("Hard Interpolation Test 1", Dec 9): a benchmark he does not expect to pass whole.
    func testTheHeadTurnBenchmarkDrawsNoStrayLines() {
        assertDrawn("ownerHeadTurn")
    }

    /// Follow what is visible, including both copies when the wipe crosses a feature.
    /// The two pupils are only 12–15 px across. A jump of half their width is very visible.
    /// The second drawing changes the number of strokes along the jaw, so follow the outline
    /// where it crosses a horizontal scan line, independent of pen direction or stroke breaks.
    func testHeadTurnMovesContinuouslyThroughTheWipe() {
        let keys = InbetweenBenchScenes.ownerKeys("ownerHeadTurn")!
        let drawings = keys.map { key in key.map { Inbetween.Stroke(points: $0) } }
        let engine = Inbetween.Engine(keyA: drawings[0], keyC: drawings[1])
        var paths = [[CGPoint]]()
        var stretch: CGFloat = 1
        for k in 0...100 {
            let frame = engine.frame(at: CGFloat(k) / 100)
            // A straight edge near the far eye stretched into a hook three times
            // its original length when its middle followed a distant match.
            for stroke in [frame[121], frame[keys[0].count + 45], frame[keys[0].count + 56]] {
                let source = keys[stroke.fromA ? 0 : 1][stroke.index]
                for run in visibleRuns([stroke]) {
                    stretch = max(stretch, Inbetween.arcLength(run) / Inbetween.arcLength(source))
                }
            }
            func ink(_ a: [Int], _ c: [Int]) -> [[CGPoint]] {
                visibleRuns(a.map { frame[$0] } + c.map { frame[keys[0].count + $0] })
            }
            func centre(_ i: Int, _ j: Int) -> CGPoint {
                let bounds = ink([i], [j]).joined().reduce(CGRect.null) {
                    $0.union(CGRect(origin: $1, size: .zero))
                }
                return bounds.isNull ? CGPoint(x: CGFloat.infinity, y: 0) : CGPoint(x: bounds.midX, y: bounds.midY)
            }
            func crossing(_ a: [Int], _ c: [Int], at y: CGFloat) -> CGPoint {
                var x = CGFloat.infinity
                for run in ink(a, c) {
                    for (p, q) in zip(run, run.dropFirst()) where min(p.y, q.y) <= y && y < max(p.y, q.y) {
                        x = min(x, p.x + (y - p.y) * (q.x - p.x) / (q.y - p.y))
                    }
                }
                return CGPoint(x: x, y: y)
            }
            paths.append([centre(18, 25), centre(64, 126), centre(65, 49), centre(126, 122), centre(45, 53),
                          crossing([122, 123], [128, 129], at: 500),
                          crossing([3, 4], [3, 4], at: 730), crossing([3, 4], [3, 4], at: 570)])
        }
        XCTAssertLessThan(stretch, 1.5, "A short edge by the eye or fringe was pulled into a hook")
        let labels = ["near pupil", "far pupil", "brow", "neck", "fringe", "nose", "jaw", "cheek"]
        for (i, label) in labels.enumerated() {
            let track = paths.map { $0[i] }
            let jumps = zip(track, track.dropFirst()).map { Inbetween.dist($0, $1) }
            let drift = track.enumerated().map { k, p in
                Inbetween.dist(p, Inbetween.lerp(track.first!, track.last!, CGFloat(k) / 100))
            }
            XCTAssertLessThan(jumps.max()!, 6, "\(label) jumped between consecutive slider positions")
            XCTAssertLessThan(drift.max()!, 8, "\(label) wandered off course")
        }
    }

    /// The new strand crosses the upper fringe before reaching the eyebrow.
    /// Wiping by x alone revealed its entire 200 px length in one Timing step.
    func testHeadTurnRevealsTheFringeFromTheUpperCrossing() {
        let keys = InbetweenBenchScenes.ownerKeys("ownerHeadTurn")!
        let ink = keys.map { $0.map { Inbetween.Stroke(points: $0) } }
        for first in [0, 1] {
            let engine = Inbetween.Engine(keyA: ink[first], keyC: ink[1 - first])
            var previous: CGFloat = 0, peak: CGFloat = 0
            for step in 40...60 {
                let t = CGFloat(first == 0 ? step : 100 - step) / 100
                let strand = engine.frame(at: t)[(first == 0 ? ink[0].count : 0) + 55]
                let runs = visibleRuns([strand])
                let length = runs.reduce(CGFloat.zero) { $0 + Inbetween.arcLength($1) }
                peak = max(peak, abs(length - previous))
                previous = length
                if step == 46 {
                    let dark = zip(strand.points, strand.opacity).compactMap { $1 > 0.95 ? $0.y : nil }
                    XCTAssertTrue(dark.contains { $0 < 250 } && dark.contains { $0 > 265 } &&
                                  dark.allSatisfy { $0 < 340 }, "The upper fringe must lead, order \(first)")
                }
            }
            XCTAssertLessThan(peak, 50, "A quarter of the strand jumped in one Timing step, order \(first)")
        }
    }

    /// One drawing has a point of hair on the left, the other a new one at the temple.
    /// Each is two pen strokes. The first lost only one side, while the second jumped
    /// from almost invisible to black in one slider step. Follow both sides, including
    /// sparsely sampled stretches, through the whole turn and the reverse solve.
    func testHeadTurnFadesBothEdgesOfNewHairTogether() {
        let keys = InbetweenBenchScenes.ownerKeys("ownerHeadTurn")!
        let ink = keys.map { $0.map { Inbetween.Stroke(points: $0) } }
        for reverse in [false, true] {
            let a = reverse ? 1 : 0
            let engine = Inbetween.Engine(keyA: ink[a], keyC: ink[1 - a])
            let edges = [[90, 91], [67, 69]]
            for step in 0...100 {
                let t = CGFloat(step) / 100
                let frame = engine.frame(at: t)
                for drawing in edges.indices {
                    let expected = drawing == a ? engine.handover.unmatchedA(t) : engine.handover.unmatchedC(t)
                    for index in edges[drawing] {
                        let stroke = frame[(drawing == a ? 0 : ink[a].count) + index]
                        XCTAssertTrue(stroke.opacity.allSatisfy { abs($0 - expected) < 1e-5 },
                                      "Hair edge \(index) at \(step)%, reverse \(reverse)")
                    }
                }
            }
        }
    }

    /// A new point beside a held edge should arrive together even if the pen
    /// paused on one side. A retrace, separate tips and a side shared for most
    /// of its length must not turn an existing contour into a new point.
    func testAPointRequiresTwoDistinctUnsharedSides() {
        func line(_ x: Int, _ y: Int, _ u: Int, _ v: Int) -> [CGPoint] {
            [CGPoint(x: x, y: y), CGPoint(x: u, y: v)]
        }
        let background = [line(0, 0, 200, 0)]
        let left = line(38, 0, 50, 16)
        let right = line(50, 16, 62, 0)
        let trace = line(51, 16, 39, 0)
        let shared = line(50, 16, 76, 0) + line(76, 0, 175, 0)
        let field = Inbetween.CurveRegistration.Field([], cell: 3, inA: true)
        let paper = Inbetween.Footprint(background, cell: 3)
        func fades(_ lines: [[CGPoint]]) -> [Bool] {
            let rides = field.rides(lines.map { Inbetween.Stroke(points: $0) },
                                    midpoints: lines, opposite: background,
                                    source: Inbetween.Footprint(lines, cell: 3), target: paper,
                                    destination: paper, held: [], bounds: Inbetween.bounds(paper.pts),
                                    pieces: lines.map { _ in 0 })
            return rides.map { ride in
                guard case .mapped(_, let phase, _) = ride else { return false }
                return phase.allSatisfy { $0 < 0 }
            }
        }
        XCTAssertEqual(fades([left, right]), [true, true])
        XCTAssertEqual(fades([Array(repeating: left[0], count: 40) + left, right]), [true, true])
        XCTAssertEqual(fades([left, trace]), [false, false])
        XCTAssertEqual(fades([left, shared]), [false, false])
        // The two tips sit near a third mark, but are separate from each other.
        let separate = [left, line(54, 16, 66, 0), line(52, 16, 52, 15)]
        XCTAssertEqual(Array(fades(separate).prefix(2)), [false, false])
    }

    /// Independent landmarks traced on both drawings. Compare the *visible* polylines in both directions
    /// so neither a gap nor a spike can hide behind a good whole-page average. End order can reverse.
    private func checkCurves(_ scene: String, _ curves: [(Int, Int)], tolerance: CGFloat,
                             file: StaticString = #filePath, line: UInt = #line) {
        let keys = InbetweenBenchScenes.ownerKeys(scene)!
        let drawings = keys.map { key in key.map { Inbetween.Stroke(points: $0) } }
        let engine = Inbetween.Engine(keyA: drawings[0], keyC: drawings[1])
        for t in ts {
            let frame = engine.frame(at: t)
            for (i, j) in curves {
                let a = Inbetween.resample(keys[0][i], step: 1)
                var c = Inbetween.resample(keys[1][j], count: a.count)
                if Inbetween.dist(a[0], c.last!) < Inbetween.dist(a[0], c[0]) { c.reverse() }
                let expected = zip(a, c).map { Inbetween.lerp($0, $1, t) }
                let drawn = dense(visibleRuns([frame[i], frame[keys[0].count + j]]), step: 1)
                func gap(_ source: [CGPoint], _ target: [CGPoint]) -> CGFloat {
                    let grid = Inbetween.Grid(target, cell: tolerance)
                    return source.map { grid.nearest($0)?.distance ?? .infinity }.max() ?? 0
                }
                let error = max(gap(expected, drawn), gap(drawn, expected))
                XCTAssertLessThan(error, tolerance, "\(scene) strokes \(i) → \(j), t \(t)", file: file, line: line)
            }
        }
    }

    func testMovedHairKeepsBothEdgesOfEveryPoint() {
        // 13 lines were moved as a unit, with less than a quarter-pixel of rounding.
        checkCurves("owner191748", (73...85).map { ($0, $0 + 32) }, tolerance: 2)
    }

    func testRedrawnLipAndHairStayWhole() {
        checkCurves("owner191913", [(14, 12), (136, 115), (137, 116), (138, 126), (139, 127)], tolerance: 9)
    }

    /// A shared edge should move as it does on either side of the wipe. In the second
    /// profile the lower lip travelled up by less than a pixel per step, then went
    /// backwards by nearly three as the other drawing took over. Follow the actual
    /// ink across the interior of each mark, including both copies at the seam.
    func testRedrawnContoursDoNotJumpWhenTheWipeReachesThem() {
        func check(_ scene: String, _ a: Int, _ c: Int, _ columns: ClosedRange<Int>,
                   limit: CGFloat, line: UInt = #line) {
            let keys = InbetweenBenchScenes.ownerKeys(scene)!
            let ink = keys.map { $0.map { Inbetween.Stroke(points: $0) } }
            let engine = Inbetween.Engine(keyA: ink[0], keyC: ink[1])
            var previous = [[CGFloat]]()
            var jump: CGFloat = 0
            for step in 40...60 {
                let frame = engine.frame(at: CGFloat(step) / 100)
                let runs = visibleRuns([frame[a], frame[keys[0].count + c]])
                let crossings = columns.map { column -> [CGFloat] in
                    let x = CGFloat(column)
                    var ys = [CGFloat]()
                    for run in runs {
                        for (p, q) in zip(run, run.dropFirst()) where min(p.x, q.x) <= x && x < max(p.x, q.x) {
                            ys.append(p.y + (q.y - p.y) * (x - p.x) / (q.x - p.x))
                        }
                    }
                    return ys
                }
                for (before, after) in zip(previous, crossings) {
                    if before.isEmpty || after.isEmpty { jump = .infinity }
                    for y in before {
                        for z in after { jump = max(jump, abs(y - z)) }
                    }
                }
                previous = crossings
            }
            XCTAssertLessThan(jump, limit, "\(scene) strokes \(a) → \(c) disappeared or jumped", line: line)
        }
        check("owner191748", 56, 41, 1490...1560, limit: 2) // upper lip
        check("owner191913", 14, 12, 1450...1600, limit: 2) // lower lip
        check("owner191913", 31, 20, 1556...1568, limit: 3.5) // shared tooth
        check("ownerHeadTurn", 32, 30, 740...780, limit: 1.5) // far upper eyelid
    }

    /// The first profile adds teeth along a diagonal that both drawings already
    /// supply. Those details should arrive over the staggered fade window, even
    /// though the mouth itself is close enough to pass the ordinary proximity check.
    func testNewTeethFadeInOverTheExistingLip() {
        let keys = InbetweenBenchScenes.ownerKeys("owner191748")!
        let ink = keys.map { $0.map { Inbetween.Stroke(points: $0) } }
        let engine = Inbetween.Engine(keyA: ink[0], keyC: ink[1])
        for t: CGFloat in [0.56, 0.60, 0.675, 0.75, 0.80] {
            let frame = engine.frame(at: t)
            let expected = Inbetween.Handover().unmatchedC(t)
            for i in [72, 73, 74, 81, 82, 83, 88, 89] {
                let ink = frame[keys[0].count + i]
                XCTAssertTrue(ink.opacity.allSatisfy { abs($0 - expected) < 1e-5 },
                              "New detail \(i) jumped to full strength at \(t)")
            }
        }
    }

    /// Eight edges make a registered drawing. Only one has a row of hatching,
    /// and the hatching appears in just one drawing. Try both time directions.
    func testDetailOnAnOtherwiseSharedEdgeFadesInBothDirections() {
        func line(_ x: Int, _ y: Int, _ width: Int, _ height: Int = 0) -> Inbetween.Stroke {
            let start = CGPoint(x: x, y: y)
            let end = CGPoint(x: x + width, y: y + height)
            return Inbetween.Stroke(points: Inbetween.resample([start, end], step: 1))
        }
        let edges = (0..<8).map { line(20, 40 * $0, 150 - 5 * $0) }
        let hatching = (0..<5).map { line(80 + 2 * $0, 40, 0, 5) }
        // A little nick remains beside them in both drawings.
        let plain = edges + [line(76, 40, 0, 5)]
        let detailed = edges + [line(77, 40, 0, 5)] + hatching
        for adding in [false, true] {
            let engine = Inbetween.Engine(keyA: adding ? plain : detailed, keyC: adding ? detailed : plain)
            let frame = engine.frame(at: adding ? 0.675 : 0.325)
            let nick = frame[adding ? plain.count + edges.count : edges.count]
            XCTAssertTrue(nick.opacity.allSatisfy { $0 == 1 }, "The shared nick should stay solid")
            let marks = frame.filter { $0.fromA != adding && $0.index >= plain.count }
            XCTAssertTrue(marks.count == hatching.count && marks.allSatisfy {
                $0.opacity.allSatisfy { abs($0 - 0.5) < 1e-5 }
            }, "The hatching should be half visible midway through its fade")
        }
    }

    /// The shoulder slopes continuously down to the collar. The two drawings use different numbers
    /// of strokes to draw that edge. Look for a hole in the line as the wipe passes through it.
    func testCollarEdgeStaysConnectedAcrossTheWipe() {
        let keys = InbetweenBenchScenes.ownerKeys("owner191913")!
        let drawings = keys.map { key in key.map { Inbetween.Stroke(points: $0) } }
        let engine = Inbetween.Engine(keyA: drawings[0], keyC: drawings[1])
        for t: CGFloat in [0.49, 0.50, 0.51] {
            let edge = engine.frame(at: t).filter { $0.fromA ? $0.index == 75 : [68, 69].contains($0.index) }
            let xs = dense(visibleRuns(edge)).map(\.x).filter { (690...980).contains($0) }.sorted()
            let span = [CGFloat(690)] + xs + [CGFloat(980)]
            let widest = zip(span, span.dropFirst()).map { $1 - $0 }.max()!
            XCTAssertLessThan(widest, 12, "A gap opened across the shoulder at t \(t)")
        }
    }
}
