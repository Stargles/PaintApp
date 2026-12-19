import CoreGraphics
import XCTest

/// TODO 40's "matched lines" in-between engine (`Engine/Inbetween/`), against the owner's rulings
/// (docs/INTERPOLATION_V2.md §12) on the prototype's procedural scenes. Pure value code: no app, no UI.
final class InbetweenEngineLogicTests: XCTestCase {

    private typealias F = InbetweenSceneFixtures
    private typealias Frame = [Inbetween.Engine.PlacedStroke]

    /// 0, 0.05, … 1.
    private let fineTs: [CGFloat] = (0...20).map { CGFloat($0) / 20 }
    /// The hand-over sheet's in-betweens (§12 R1).
    private let midTs: [CGFloat] = [0.3, 0.4, 0.5, 0.6, 0.7]

    private func engine(_ s: F.Scene, guides: [Inbetween.Guide] = []) -> Inbetween.Engine {
        Inbetween.Engine(keyA: s.keyA, keyC: s.keyC, guides: guides)
    }

    private func recoloured(_ d: [Inbetween.Stroke], _ colour: Int) -> [Inbetween.Stroke] {
        d.map { Inbetween.Stroke(points: $0.points, colour: colour) }
    }

    private func line(_ from: CGPoint, _ to: CGPoint, colour: Int = F.ink, n: Int = 60) -> Inbetween.Stroke {
        Inbetween.Stroke(points: (0..<n).map { Inbetween.lerp(from, to, CGFloat($0) / CGFloat(n - 1)) }, colour: colour)
    }

    private var red: Int { F.linkColours[1] }
    private var blue: Int { F.linkColours[0] }

    // MARK: - Distance to the truth

    /// docs/interpolation-v2/scores.tsv, "L: matched lines" rows: mean px off over t = 0.2 … 0.8.
    /// The arm is 4.3 here against the prototype's 4.8: keys being exact (a stroke taken apart and put
    /// back in one frame) moved it closer to the truth. Rigid first (R8) took the ball 3.4 → 1.4 and the
    /// face 3.4 → 1.2; the sketchy cube, turning far in depth, 11.7 → 12.8 (its top edges trade partners
    /// on a near tie), the price of keeping a clean cube's corners joined.
    func testSceneScoresMatchTheRecordedOnes() {
        for (name, recorded) in [("thick", 2.4), ("arm", 4.3), ("ball", 1.4), ("face", 1.2), ("cube", 12.8)] as [(String, CGFloat)] {
            let s = F.scene(name)
            XCTAssertEqual(F.meanScore(engine(s).frame(at:), truth: s.truth), recorded, accuracy: 0.3, name)
        }
        let face = F.faceColoured()
        XCTAssertEqual(F.meanScore(engine(face).frame(at:), truth: face.truth), 1.2, accuracy: 0.3,
                       "face with each eye in its own colour")
    }

    /// The cube's two keys are two valid turns: the engine reads the shorter one, and a drawn middle
    /// key is how the artist says the longer (§12 R3). 4.2 against the prototype's 2.9: rigid first (R8)
    /// trades the top edges' partners on a near tie.
    func testCubeReadsAsTheShorterTurnAndAMiddleKeySaysOtherwise() {
        let cube = F.scene("cube")
        XCTAssertEqual(F.meanScore(engine(cube).frame(at:), truth: F.cubeLinesShortWay), 4.2, accuracy: 0.3)
        let mid = F.cubeMiddleKey()
        let first = Inbetween.Engine(keyA: cube.keyA, keyC: mid), second = Inbetween.Engine(keyA: mid, keyC: cube.keyC)
        let score = F.meanScore({ t in t < 0.5 ? first.frame(at: t * 2) : second.frame(at: (t - 0.5) * 2) }, truth: cube.truth)
        XCTAssertEqual(score, 5.5, accuracy: 0.3)
    }

    // MARK: - Keys

    /// At t = 0 the frame is key A as drawn and C's strokes are invisible; at t = 1 the reverse.
    private func assertKeysExact(_ e: Inbetween.Engine, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        for (t, shown, key) in [(CGFloat(0), true, e.keyA), (CGFloat(1), false, e.keyC)] {
            let frame = e.frame(at: t)
            XCTAssertEqual(frame.count, e.keyA.count + e.keyC.count, label, file: file, line: line)
            var off: CGFloat = 0, faintest: CGFloat = 1, ghost: CGFloat = 0
            var drawn = Set<Int>()
            for st in frame {
                if st.fromA == shown {
                    // A held stroke's C copy never shows: A's stands for it.
                    if st.opacity.allSatisfy({ $0 == 0 }) && e.rideC[st.index] == .held && !shown { continue }
                    drawn.insert(st.index)
                    XCTAssertEqual(st.points.count, key[st.index].points.count, label, file: file, line: line)
                    for (p, q) in zip(st.points, key[st.index].points) { off = max(off, Inbetween.dist(p, q)) }
                    faintest = min(faintest, st.opacity.min() ?? 1)
                } else if !(t == 1 && e.rideA[st.index] == .held) {
                    ghost = max(ghost, st.opacity.max() ?? 0)
                }
            }
            XCTAssertLessThan(off, 0.001, "\(label): ink off its key at t = \(t)", file: file, line: line)
            XCTAssertGreaterThan(faintest, 0.999, "\(label): key ink faint at t = \(t)", file: file, line: line)
            XCTAssertLessThan(ghost, 0.001, "\(label): the other key shows at t = \(t)", file: file, line: line)
            XCTAssertFalse(drawn.isEmpty, label, file: file, line: line)
        }
    }

    func testKeysAreReproducedExactly() {
        for name in ["cube", "ball", "arm", "face", "thick"] { assertKeysExact(engine(F.scene(name)), name) }
        assertKeysExact(engine(F.faceColoured()), "face, coloured")
        // Nothing at all matched: ink rides its piece's sheet.
        let ball = F.scene("ball"), arm = F.scene("arm")
        let unmatched = Inbetween.Engine(keyA: recoloured(ball.keyA, red), keyC: recoloured(arm.keyC, blue))
        XCTAssertTrue(unmatched.pairs.isEmpty, "no colour in common, so nothing can match")
        assertKeysExact(unmatched, "nothing matched")
        assertKeysExact(engine(ball, guides: [guide(timed: false)]), "ball with a guide")
    }

    // MARK: - Lines

    /// A new upright meets two rungs. One contact, a near-identical redraw
    /// and a densely retraced section should each keep the regular handover.
    func testOnlyANewStrokeCanGrowFromACrossing() {
        func upright(_ x: CGFloat, _ from: CGFloat, _ to: CGFloat) -> Inbetween.Stroke {
            line(CGPoint(x: x, y: from), CGPoint(x: x, y: to))
        }
        let bars = (0..<8).map { i in
            line(CGPoint(x: 0, y: i * 45), CGPoint(x: 200, y: i * 45))
        }
        func early(_ end: CGFloat, over background: [Inbetween.Stroke] = []) -> Bool {
            let engine = Inbetween.Engine(keyA: bars + background, keyC: bars + [upright(100, 0, end)])
            return engine.frame(at: 0.46).last!.opacity.contains { $0 > 0.95 }
        }
        XCTAssertTrue(early(60))
        XCTAssertFalse(early(20))
        XCTAssertFalse(early(90)) // Both ends already touch a rung.
        XCTAssertFalse(early(60, over: [upright(104, 5, 54)]))
        XCTAssertFalse(early(60, over: Array(repeating: upright(101, 12, 38), count: 32)))
    }


    func testTwentyFourOverlappingStrokesAreOneLine() {
        let s = F.scene("thick")
        XCTAssertEqual(s.keyA.count, 24)
        XCTAssertEqual(s.keyC.count, 24)
        let e = engine(s)
        XCTAssertEqual(e.linesA.count, 1)
        XCTAssertEqual(e.linesC.count, 1)
        XCTAssertEqual(e.pairs.count, 1)
    }

    func testABallRestingOnTheGroundStaysItsOwnLine() {
        let s = F.scene("ball")
        let e = engine(s)
        XCTAssertEqual(e.linesC.count, 3, "outline, highlight, ground")
        let onGround = s.keyC.indices.filter { s.keyC[$0].points.allSatisfy { abs($0.y - 342) < 10 } }
        XCTAssertFalse(onGround.isEmpty)
        let ground = Set(onGround.map { e.lineOfStrokeC[$0] })
        let rest = Set(s.keyC.indices.filter { !onGround.contains($0) }.map { e.lineOfStrokeC[$0] })
        XCTAssertEqual(ground.count, 1)
        XCTAssertTrue(ground.isDisjoint(with: rest), "the ball touching the ground joined its line")
    }

    // MARK: - Colour is the link (R3)

    func testStrokesOfTwoColoursNeverFormOneLine() {
        let a = line(CGPoint(x: 20, y: 100), CGPoint(x: 300, y: 100), colour: red)
        let b = line(CGPoint(x: 20, y: 101), CGPoint(x: 300, y: 101), colour: blue)
        let same = Inbetween.Stroke(points: b.points, colour: red)
        XCTAssertEqual(Inbetween.Engine(keyA: [a, same], keyC: [a, same]).linesA.count, 1, "premise: they overlap")
        XCTAssertEqual(Inbetween.Engine(keyA: [a, b], keyC: [a, b]).linesA.count, 2)
    }

    /// Two lines trade places between the keys. By position each would stay; by colour each crosses over.
    func testALineOnlyBecomesALineOfItsOwnColour() {
        let top = (CGPoint(x: 40, y: 100), CGPoint(x: 240, y: 110)), low = (CGPoint(x: 40, y: 200), CGPoint(x: 240, y: 210))
        let a = [line(top.0, top.1, colour: red), line(low.0, low.1, colour: blue)]
        let c = [line(low.0, low.1, colour: red), line(top.0, top.1, colour: blue)]
        let e = Inbetween.Engine(keyA: a, keyC: c)
        XCTAssertEqual(e.pairs.count, 2)
        for p in e.pairs { XCTAssertEqual(e.linesA[p.a].colour, e.linesC[p.c].colour) }
        let late = e.frame(at: 0.99)
        for st in late where st.fromA {
            let y = Inbetween.centroid(st.points).y
            XCTAssertEqual(y, st.index == 0 ? 205 : 105, accuracy: 12, "stroke \(st.index) did not follow its colour")
        }
    }

    func testAColourDrawnInOnlyOneKeyMatchesNothingAndFades() {
        let shared = line(CGPoint(x: 40, y: 100), CGPoint(x: 240, y: 100))
        let onlyA = line(CGPoint(x: 40, y: 200), CGPoint(x: 240, y: 200), colour: red)
        let onlyC = line(CGPoint(x: 40, y: 200), CGPoint(x: 240, y: 200), colour: blue)
        let moved = line(CGPoint(x: 40, y: 130), CGPoint(x: 240, y: 130))
        let e = Inbetween.Engine(keyA: [shared, onlyA], keyC: [moved, onlyC])
        XCTAssertEqual(e.pairs.count, 1)
        for p in e.pairs { XCTAssertEqual(e.linesA[p.a].colour, F.ink) }
        let mid = e.frame(at: 0.5)
        XCTAssertLessThan(mid[1].opacity.max()!, 0.01, "A's colour with no partner is gone by the middle")
        XCTAssertLessThan(mid[3].opacity.max()!, 0.01, "C's has not arrived yet")
    }

    func testADrawingInOneColourIsTheSameAsWithColourOff() {
        for name in ["face", "arm"] {
            let s = F.scene(name)
            let off = Inbetween.Engine(keyA: recoloured(s.keyA, 0), keyC: recoloured(s.keyC, 0))
            let one = Inbetween.Engine(keyA: recoloured(s.keyA, red), keyC: recoloured(s.keyC, red))
            // Accelerate's solver differs in the last digit run to run: equal to a tolerance, not bit for bit.
            XCTAssertEqual(off.pairs.map { [$0.a, $0.c] }, one.pairs.map { [$0.a, $0.c] }, name)
            XCTAssertEqual(off.pairs.map { [$0.a0, $0.a1, $0.c0, $0.c1] }, one.pairs.map { [$0.a0, $0.a1, $0.c0, $0.c1] }, name)
            for t in fineTs {
                var apart: CGFloat = 0
                for (p, q) in zip(off.frame(at: t), one.frame(at: t)) {
                    for (x, y) in zip(p.points, q.points) { apart = max(apart, Inbetween.dist(x, y)) }
                    for (x, y) in zip(p.opacity, q.opacity) { apart = max(apart, abs(x - y)) }
                }
                XCTAssertLessThan(apart, 1e-6, "\(name) at \(t)")
            }
        }
    }

    // MARK: - Still ink (R7)

    private func isTorso(_ st: Inbetween.Stroke) -> Bool { st.points.allSatisfy { $0.x < 88 } }

    /// The arm scene with key C's torso strokes replaced by copies of key A's.
    private func armWithCopiedTorso() -> F.Scene {
        var s = F.scene("arm")
        s.keyC = s.keyC.filter { !isTorso($0) } + s.keyA.filter(isTorso)
        var rng = F.RNG(5)
        rng.shuffle(&s.keyC)
        return s
    }

    func testACopiedStrokeIsDrawnUnmovedAtFullStrength() {
        let s = armWithCopiedTorso()
        let torso = s.keyA.indices.filter { isTorso(s.keyA[$0]) }
        XCTAssertFalse(torso.isEmpty)
        let e = engine(s)
        for t in fineTs {
            let frame = e.frame(at: t)
            for i in torso {
                XCTAssertTrue(frame[i].fromA)
                XCTAssertEqual(frame[i].points, s.keyA[i].points, "held stroke moved at \(t)")
                XCTAssertTrue(frame[i].opacity.allSatisfy { $0 == 1 }, "held stroke faded at \(t)")
            }
            for st in frame where !st.fromA && isTorso(s.keyC[st.index]) {
                XCTAssertTrue(st.opacity.allSatisfy { $0 == 0 }, "the held stroke's copy shows at \(t)")
            }
        }
    }

    /// Same place, different colour, is not "unchanged": holding it would show A's colour at key C.
    func testARecolouredStrokeIsNotHeld() {
        let a = line(CGPoint(x: 40, y: 100), CGPoint(x: 240, y: 100), colour: red)
        let e = Inbetween.Engine(keyA: [a], keyC: [Inbetween.Stroke(points: a.points, colour: blue)])
        let end = e.frame(at: 1)
        XCTAssertLessThan(end[0].opacity.max()!, 0.01, "key A's colour still shows at key C")
        XCTAssertGreaterThan(end[1].opacity.min()!, 0.99, "key C's stroke is missing at key C")
    }

    /// The torso is drawn afresh in the same place in key C: it must be pinned. How far any visible
    /// torso ink lies from where either key drew the torso (the prototype: 10 px unpinned, 2.9 pinned).
    func testAResketchedStillLineStraysUnderThreePixels() {
        let s = F.scene("arm")
        let e = engine(s)
        XCTAssertFalse(e.rigid.pinnedPairs.isEmpty, "nothing was pinned")
        let drawn = (s.keyA.filter(isTorso) + s.keyC.filter(isTorso)).flatMap { Inbetween.resample($0.points, step: 1) }
        let grid = Inbetween.Grid(drawn, cell: 8)
        var stray: CGFloat = 0, seen = 0
        for t in (1...9).map({ CGFloat($0) / 10 }) {
            for st in e.frame(at: t) where st.points.allSatisfy({ $0.x < 95 }) {
                for (i, p) in st.points.enumerated() where st.opacity[i] > 0.15 {
                    stray = max(stray, grid.nearest(p)!.distance)
                    seen += 1
                }
            }
        }
        XCTAssertGreaterThan(seen, 500, "premise: the torso is on screen")
        XCTAssertLessThan(stray, 3)
    }

    // MARK: - Turning

    /// **A line that is still at one end and turns at the other bends; it does not cross-fade** (TODO 40
    /// step 3's picture bench). The bench's arm: each side is one stroke from shoulder to wrist, the
    /// upper arm stays where it was and the forearm turns 80° about the elbow. R7's re-pairing found the
    /// still upper arm and cut the side's whole match down to it, so the forearm lost its partner: key
    /// A's straight forearm stayed put fading out, key C's bent one faded in where it ends (19.4 px from
    /// the truth; 99–146 px at its worst). The still stretch is pinned and the rest stays matched.
    func testAnArmStillAtTheShoulderBendsAtTheElbow() {
        let canvas = CGSize(width: 2048, height: 2048)
        let keys = InbetweenBenchScenes.keys("arm", canvas: canvas)!
        let e = Inbetween.Engine(keyA: keys[0].map { Inbetween.Stroke(points: $0, colour: F.ink) },
                                 keyC: keys[1].map { Inbetween.Stroke(points: $0, colour: F.ink) })
        let truth: (CGFloat) -> [[CGPoint]] = { t in
            InbetweenBenchScenes.arm(bend: InbetweenBenchScenes.armBend * t, canvas: canvas).map { Inbetween.resample($0, step: 4) }
        }
        let score = F.meanScore({ e.frame(at: $0) }, truth: truth)
        XCTAssertLessThan(score, 9, "the arm's in-betweens lie near the truth (19.4 px when the forearm cross-faded)")
        for t in [0.25, 0.5, 0.75] as [CGFloat] {
            let lines = truth(t).flatMap { $0 }
            var worst: CGFloat = 0
            for s in e.frame(at: t) {
                for (p, o) in zip(s.points, s.opacity) where o > 0.5 {
                    worst = max(worst, lines.map { Inbetween.dist($0, p) }.min()!)
                }
            }
            XCTAssertLessThan(worst, 60, "t \(t): no visible ink is left where a key drew the forearm (3 % of the canvas)")
        }
        assertKeysExact(e, "bench arm")
    }

    func testAStraightLineNeverFlipsEndForEnd() {
        // Drawn the opposite way round in key C.
        let a = line(CGPoint(x: 40, y: 100), CGPoint(x: 240, y: 100))
        let c = line(CGPoint(x: 250, y: 150), CGPoint(x: 50, y: 120))
        let e = Inbetween.Engine(keyA: [a], keyC: [c])
        for t in fineTs {
            let st = e.frame(at: t)[0]
            let d = Inbetween.unit(st.points.last! - st.points.first!)
            XCTAssertGreaterThan(d.x, 0, "turned past 90° at \(t)")
        }
    }

    // MARK: - Ink in neither key (§4.3, TODO 40 step 5)

    /// Ink in neither key — an edit drawn at an in-between, a Reproject's drawing — rides the matched
    /// sample nearest it in that sample's own frame: it travels **and turns** with the line it was drawn
    /// beside, and at the `t` it was born at it is exactly where it was drawn. An L turned a quarter
    /// turn about (200, 200) between the keys; a point just off its long side ends up just off the
    /// turned side, on the same side of it.
    func testForeignInkTravelsAndTurnsWithTheLineItWasDrawnBeside() throws {
        func turned(_ p: CGPoint) -> CGPoint { CGPoint(x: 400 - p.y, y: p.x) }
        let long: [CGPoint] = (0..<41).map { (k: Int) -> CGPoint in CGPoint(x: 150 + CGFloat(k) * 2.5, y: 200) }
        let short: [CGPoint] = (1..<17).map { (k: Int) -> CGPoint in CGPoint(x: 250, y: 200 + CGFloat(k) * 2.5) }
        let corner: [CGPoint] = long + short
        let e = Inbetween.Engine(keyA: [Inbetween.Stroke(points: corner, colour: F.ink)],
                                 keyC: [Inbetween.Stroke(points: corner.map(turned), colour: F.ink)])
        let drawn = CGPoint(x: 200, y: 190)

        let whole = try XCTUnwrap(e.foreignCarrier(from: 0, to: 1)).motion(near: drawn)
        let landed = drawn.applying(whole), expected = turned(drawn)
        XCTAssertEqual(landed.x, expected.x, accuracy: 0.5, "travels and turns with its line")
        XCTAssertEqual(landed.y, expected.y, accuracy: 0.5, "travels and turns with its line")

        for tau in [CGFloat(0), 0.4, 1] {
            let still = try XCTUnwrap(e.foreignCarrier(from: tau, to: tau)).motion(near: drawn)
            let at = drawn.applying(still)
            XCTAssertEqual(at.x, drawn.x, accuracy: 1e-6, "at its own t (\(tau)) it is where it was drawn")
            XCTAssertEqual(at.y, drawn.y, accuracy: 1e-6, "at its own t (\(tau)) it is where it was drawn")
        }
    }

    // MARK: - Hand-over and fades (R1, R2)

    /// Outgoing and incoming unmatched ink are never half-visible together, and matched ink is one
    /// key's at full strength everywhere except the wipe's seam.
    func testTheWipeAndTheFadesAreNeverBothMidWay() {
        for k in 0...200 {
            let t = CGFloat(k) / 200
            let h = Inbetween.Handover()
            XCTAssertEqual(min(h.unmatchedA(t), h.unmatchedC(t)), 0, "both keys' unmatched ink shows at \(t)")
        }
        for s in [F.faceColoured(), F.scene("cube")] {
            let e = engine(s)
            var unmatched = 0
            for t in fineTs {
                let frame = e.frame(at: t)
                let front = e.handover.wipeFront(t)
                var outgoing = false, incoming = false
                for st in frame {
                    let ride = st.fromA ? e.rideA[st.index] : e.rideC[st.index]
                    guard case .carried(let carries) = ride else { continue }
                    for (i, c) in carries.enumerated() {
                        let o = st.opacity[i]
                        if c.loose {
                            unmatched += 1
                            if o > 0.15 && o < 0.85 { if st.fromA { outgoing = true } else { incoming = true } }
                        } else if abs(front - c.u) >= e.handover.seam {
                            XCTAssertTrue(o < 0.001 || o > 0.999, "\(s.name): matched ink at \(o) away from the seam, t \(t)")
                        }
                    }
                }
                XCTAssertFalse(outgoing && incoming, "\(s.name) at \(t)")
            }
            XCTAssertGreaterThan(unmatched, 0, "\(s.name): premise: some ink has no partner")
        }
    }

    /// §12 R1's measure: of the ink that shows, the share drawn at half strength (a cross-fade: 100 %).
    func testLittleInkIsFaintMidWay() {
        for s in [F.scene("thick"), F.scene("arm"), F.scene("ball"), F.scene("face"), F.faceColoured()] {
            let e = engine(s)
            for t in midTs { XCTAssertLessThan(F.faintShare(e.frame(at: t)), 0.15, "\(s.name) at \(t)") }
        }
        // The cube's side faces fade (R2) either side of the middle; at the middle only the seam is faint.
        let cube = F.scene("cube")
        let firstHalf = Inbetween.Engine(keyA: cube.keyA, keyC: F.cubeMiddleKey())
        XCTAssertLessThan(F.faintShare(engine(cube).frame(at: 0.5)), 0.16, "cube")
        XCTAssertLessThan(F.faintShare(firstHalf.frame(at: 0.5)), 0.16, "cube, first half")
    }

    /// The wipe runs along each line: mid-way both keys' texture is on screen at full strength.
    func testTheHandOverRunsAlongEachLine() {
        let e = engine(F.scene("thick"))
        let mid = e.frame(at: 0.5)
        for fromA in [true, false] {
            let o = mid.filter { $0.fromA == fromA }.flatMap(\.opacity)
            XCTAssertTrue(o.contains { $0 > 0.999 }, "\(fromA ? "A" : "C") has no full-strength ink mid-way")
            XCTAssertTrue(o.contains { $0 < 0.001 }, "\(fromA ? "A" : "C") has all its ink mid-way")
        }
    }

    /// Key A's ink only ever leaves and key C's only ever arrives: nothing flickers while scrubbing.
    func testOpacityIsMonotoneInT() {
        for s in [F.scene("cube"), F.faceColoured(), F.scene("arm")] {
            let e = engine(s)
            var previous = e.frame(at: 0)
            for k in 1...100 {
                let now = e.frame(at: CGFloat(k) / 100)
                for (a, b) in zip(previous, now) {
                    for (o0, o1) in zip(a.opacity, b.opacity) {
                        if b.fromA {
                            XCTAssertLessThanOrEqual(o1, o0 + 1e-9, "\(s.name): A's ink came back at \(k)%")
                        } else {
                            XCTAssertGreaterThanOrEqual(o1, o0 - 1e-9, "\(s.name): C's ink left again at \(k)%")
                        }
                    }
                }
                previous = now
            }
        }
    }

    // MARK: - Guides (R4)

    private let ballA = CGPoint(x: 120, y: 110), ballC = CGPoint(x: 275, y: 300)

    /// An arc drawn by hand from the ball in key A to where it lands; its ends miss the ball's centre.
    private var guidePoints: [CGPoint] {
        let g0 = CGPoint(x: 128, y: 102), g1 = CGPoint(x: 268, y: 292), ctrl = CGPoint(x: 330, y: 20)
        return (0..<40).map { i in
            let u = CGFloat(i) / 39
            return g0 * ((1 - u) * (1 - u)) + ctrl * (2 * u * (1 - u)) + g1 * (u * u)
                + CGPoint(x: 1.5 * sin(u * 23), y: 1.5 * cos(u * 17))
        }
    }

    /// `timed`: the pen slowed towards the end (time ∝ s², so at t the object is √t of the way along).
    private func guide(timed: Bool) -> Inbetween.Guide {
        let arc = Inbetween.cumulativeArc(guidePoints)
        return Inbetween.Guide(points: guidePoints, times: timed ? arc.map { pow($0 / arc.last!, 2) } : nil)
    }

    /// Where the ball's centre belongs when it is `f` of the way along the guide, its ends snapped.
    private func ballCentre(_ f: CGFloat) -> CGPoint {
        let p = guidePoints, arc = Inbetween.cumulativeArc(p)
        return Inbetween.point(on: p, arc: arc, at: f * arc.last!) + Inbetween.lerp(ballA - p[0], ballC - p[p.count - 1], f)
    }

    private func isGround(_ st: Inbetween.Stroke) -> Bool { st.points.allSatisfy { abs($0.y - 342) < 10 } }

    func testAGuideTakesTheObjectAndWhatIsDrawnInsideIt() {
        let s = F.scene("ball")
        let e = engine(s, guides: [guide(timed: false)])
        XCTAssertEqual(e.guides.count, 1)
        let ground = Set(s.keyA.indices.filter { isGround(s.keyA[$0]) }.map { e.pieces.pieceOfLine[e.lineOfStrokeA[$0]] })
        let ball = Set(s.keyA.indices.filter { !isGround(s.keyA[$0]) }.map { e.pieces.pieceOfLine[e.lineOfStrokeA[$0]] })
        XCTAssertEqual(ball.count, 2, "premise: the highlight does not touch the outline")
        XCTAssertEqual(e.guides[0].pieces, ball)
        XCTAssertTrue(e.guides[0].pieces.isDisjoint(with: ground))
    }

    /// The ball's centre lies on its guide (snapped) at every t, it still squashes, and it scores
    /// against the arc as the unguided ball does against the straight path.
    func testTheGuidedObjectFollowsTheGuide() {
        let s = F.scene("ball")
        let e = engine(s, guides: [guide(timed: false)])
        let truth: (CGFloat) -> [[CGPoint]] = { F.ballLines($0, centre: self.ballCentre($0)) }
        XCTAssertLessThan(F.meanScore(e.frame(at:), truth: truth), 3.9)
        XCTAssertGreaterThan(F.meanScore(engine(s).frame(at:), truth: truth), 15, "premise: the arc is far from straight")
        for t in fineTs {
            var ink: [CGPoint] = []
            for st in e.frame(at: t) where !isGround((st.fromA ? s.keyA : s.keyC)[st.index]) {
                for (i, p) in st.points.enumerated() where st.opacity[i] > 0.5 { ink.append(p) }
            }
            let box = Inbetween.bounds(ink)
            XCTAssertLessThan(Inbetween.dist(CGPoint(x: box.midX, y: box.midY), ballCentre(t)), 6, "off the guide at \(t)")
        }
    }

    /// One offset per guided piece, nothing else: the guided strokes translate together, the ground is
    /// untouched, and both keys are as drawn.
    func testAGuideMovesOnlyWhatItHolds() {
        let s = F.scene("ball")
        let plain = engine(s), guided = engine(s, guides: [guide(timed: false)])
        for t in fineTs {
            var offsets: [CGPoint] = []
            for (p, g) in zip(plain.frame(at: t), guided.frame(at: t)) {
                XCTAssertEqual(p.opacity, g.opacity)
                if isGround((p.fromA ? s.keyA : s.keyC)[p.index]) {
                    XCTAssertEqual(p.points, g.points, "the ground moved at \(t)")
                } else {
                    offsets += zip(g.points, p.points).map { $0 - $1 }
                }
            }
            let spread = offsets.map { Inbetween.dist($0, offsets[0]) }.max()!
            XCTAssertLessThan(spread, 1e-6, "guided ink did not move as one at \(t)")
            if t == 0 || t == 1 { XCTAssertLessThan(Inbetween.len(offsets[0]), 1e-6, "a key moved") }
            if t == 0.5 { XCTAssertGreaterThan(Inbetween.len(offsets[0]), 30, "the guide did nothing") }
        }
    }

    func testThePensSpeedIsTheEasing() {
        let even = guide(timed: false), slowing = guide(timed: true)
        for t in fineTs {
            XCTAssertEqual(even.arcFraction(at: t), t)
            XCTAssertEqual(slowing.arcFraction(at: t), t.squareRoot(), accuracy: 0.02, "at \(t)")
        }
        // The ball is where the pen was; its shape is still t's.
        let s = F.scene("ball")
        let e = engine(s, guides: [slowing])
        let truth: (CGFloat) -> [[CGPoint]] = { F.ballLines($0, centre: self.ballCentre($0.squareRoot())) }
        XCTAssertLessThan(F.meanScore(e.frame(at:), truth: truth), 4.5)
    }

    func testAGuideWithNothingToHoldIsIgnored() {
        let s = F.scene("ball")
        XCTAssertTrue(engine(s, guides: [Inbetween.Guide(points: [ballA])]).guides.isEmpty, "one point is no guide")
        let unmatched = Inbetween.Engine(keyA: recoloured(s.keyA, red), keyC: recoloured(s.keyC, blue),
                                         guides: [guide(timed: false)])
        XCTAssertTrue(unmatched.guides.isEmpty)
    }

    // MARK: - Growth with the stroke count (the owner's "not scale much with stroke amount")

    /// **Generate at four times the strokes costs less than four times as much** (TODO 40, Dec 6: 1,000
    /// strokes a key took 7.3 s, quadratic in the lines matched and in the rigid graph's samples). The grid
    /// scene at 100 and 400 strokes a key, each built twice in turn, the least of each compared. Timed on
    /// this thread's CPU clock, not the wall's, and asserted only as a ratio of two sizes measured together,
    /// so a busy machine slows both alike; the bar is the strokes' own ratio — anything faster than linear
    /// fails. MEASURED Dec 6, least thread CPU: origin/main 563 → 6,325 ms (11.2×) and this engine 99 → 169
    /// ms (1.7×) at swiftc -O on the Mac; unoptimised, origin/main 14.5 → 169.1 s (11.7×), this engine
    /// 3.6 → 3.8 s (1.04×); in the Debug fast tier on the iPad simulator this engine 2.9 → 3.2 s (1.10×).
    func testGenerateGrowsNoFasterThanItsStrokes() {
        let small = F.gridScene(strokes: 100), large = F.gridScene(strokes: 400)
        func cpu() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
        var least = (small: Double.infinity, large: Double.infinity)
        for _ in 0..<2 {
            for (s, isLarge) in [(small, false), (large, true)] {
                let t0 = cpu()
                let e = Inbetween.Engine(keyA: s.keyA, keyC: s.keyC)
                let ms = cpu() - t0
                XCTAssertFalse(e.pairs.isEmpty)
                if isLarge { least.large = min(least.large, ms) } else { least.small = min(least.small, ms) }
            }
        }
        let ratio = least.large / least.small
        print(String(format: "InbetweenEngine growth: Generate %.1f ms at 100 strokes, %.1f ms at 400 (%.2f×)", least.small, least.large, ratio))
        XCTAssertLessThan(ratio, 4, String(format: "Generate at 400 strokes against 100: %.1f / %.1f ms", least.large, least.small))
    }

    // MARK: - Cost (printed, never asserted: TESTING.md)

    /// Generate (`init`) and one scrub step (`frame(at:)`) on the arm drawn with ~10, ~100 and ~1000
    /// strokes a key. Printed and attached to the result; best of three.
    func testBenchGenerateAndScrub() {
        var table = "strokes\tgenerate ms\tscrub ms/step\n"
        for n in [10, 100, 1000] {
            let s = F.scalingScene(strokes: n)
            var generate = Double.infinity, scrub = Double.infinity
            var made: Inbetween.Engine?
            for _ in 0..<3 {
                autoreleasepool {
                    let t0 = ProcessInfo.processInfo.systemUptime
                    made = Inbetween.Engine(keyA: s.keyA, keyC: s.keyC)
                    generate = min(generate, ProcessInfo.processInfo.systemUptime - t0)
                }
            }
            for _ in 0..<3 {
                autoreleasepool {
                    let t0 = ProcessInfo.processInfo.systemUptime
                    for k in 1...20 { _ = made!.frame(at: CGFloat(k) / 21) }
                    scrub = min(scrub, (ProcessInfo.processInfo.systemUptime - t0) / 20)
                }
            }
            XCTAssertFalse(made!.pairs.isEmpty)
            table += String(format: "%d\t%.1f\t%.3f\n", s.keyA.count, generate * 1000, scrub * 1000)
        }
        print("InbetweenEngine bench\n" + table)
        let attachment = XCTAttachment(string: table)
        attachment.name = "InbetweenEngine bench"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
