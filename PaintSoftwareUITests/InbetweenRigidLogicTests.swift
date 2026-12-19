import CoreGraphics
import XCTest

/// R8, rigid first (docs/INTERPOLATION_V2.md §12): on the bench scenes the owner's ruling is judged by
/// (`InbetweenBenchScenes`, the same keys `InbetweenPicturesBench` draws), a shape that only moved stays
/// closed and in one piece at every in-between, features keep where they sit relative to each other,
/// and a corner of a key is a corner mid-way. Pure value code: no app, no UI.
final class InbetweenRigidLogicTests: XCTestCase {

    private typealias Frame = [Inbetween.Engine.PlacedStroke]
    private let midTs: [CGFloat] = [0.25, 0.5, 0.75]
    private let canvases: [CGFloat] = [1024, 1536, 2048]

    private func engine(_ scene: String, _ size: CGFloat) -> (Inbetween.Engine, [Inbetween.Stroke]) {
        let keys = InbetweenBenchScenes.keys(scene, canvas: CGSize(width: size, height: size))!
        let a = keys[0].map { Inbetween.Stroke(points: $0) }, c = keys[1].map { Inbetween.Stroke(points: $0) }
        return (Inbetween.Engine(keyA: a, keyC: c), a)
    }

    /// The ink of stroke `index` (in either key) drawn at half strength or more.
    private func visible(_ f: Frame, index: Int) -> [CGPoint] {
        f.filter { $0.index == index }.flatMap { st in st.points.indices.filter { st.opacity[$0] >= 0.5 }.map { st.points[$0] } }
    }

    /// Around the centre of a closed outline's visible ink: the widest gap in it (degrees) and how far
    /// any of it strays from the mean radius (a share of it).
    private func closure(_ f: Frame, outline: Int) -> (gap: CGFloat, stray: CGFloat) {
        let pts = visible(f, index: outline)
        guard pts.count > 2 else { return (360, 1) }
        let c = Inbetween.centroid(pts)
        let r = pts.map { Inbetween.dist($0, c) }, mean = r.reduce(0, +) / CGFloat(r.count)
        let angles = pts.map { atan2($0.y - c.y, $0.x - c.x) }.sorted()
        var gap = angles.first! + 2 * .pi - angles.last!
        for (a, b) in zip(angles, angles.dropFirst()) { gap = max(gap, b - a) }
        return (gap * 180 / .pi, r.map { abs($0 / mean - 1) }.max()!)
    }

    // MARK: - Closed stays closed

    /// The owner's ball (Dec 5): "enclosed and has a coherent shape" in both keys, and mid-way "all
    /// garbled and the outline strokes dont even connect". Moved and redrawn, moved and turned, or
    /// squashed onto the ground, its outline has no gap wider than 6° at any in-between, and a ball that
    /// only moved stays round (within 15 % of its radius). origin/main: the outline was gone mid-way
    /// (2048 squash, 1024 moved and turned) or 8.8° open and 38 % out of round (1024 squash).
    func testTheBallsOutlineStaysClosedAndRound() {
        for size in canvases {
            for scene in ["ball", "ballMoved", "ballTurned"] {
                let (e, _) = engine(scene, size)
                for t in midTs {
                    let c = closure(e.frame(at: t), outline: 0)
                    XCTAssertLessThan(c.gap, 6, "\(scene) at \(Int(size)), t \(t): the outline opens \(c.gap)°")
                    if scene != "ball" {
                        XCTAssertLessThan(c.stray, 0.15, "\(scene) at \(Int(size)), t \(t): out of round by \(c.stray)")
                    }
                }
            }
        }
    }

    /// Rigid first: the outline of key A, wherever it is carried, keeps its shape up to a similarity,
    /// bending no more by t than its share of the bend it ends with at t = 1 (plus 0.5 % of its size).
    func testTheOutlineBendsOnlyAsMuchAsTheKeysDiffer() {
        func bend(_ placed: [CGPoint], _ key: [CGPoint]) -> CGFloat {
            let s = ARAPRegistration.similarity(from: key, to: placed, allowScale: true)
            let b = Inbetween.bounds(key)
            return zip(key, placed).map { Inbetween.dist(s.applied(to: $0), $1) }.reduce(0, +) / CGFloat(key.count) / max(b.width, b.height)
        }
        for size in canvases {
            for scene in ["ball", "ballMoved", "ballTurned"] {
                let (e, a) = engine(scene, size)
                func outline(_ t: CGFloat) -> [CGPoint] { e.frame(at: t).first { $0.fromA && $0.index == 0 }!.points }
                let atEnd = bend(outline(1), a[0].points)
                for t in midTs {
                    XCTAssertLessThan(bend(outline(t), a[0].points), t * atEnd + 0.005, "\(scene) at \(Int(size)), t \(t)")
                }
            }
        }
    }

    /// A ball that only moved is never drawn faint: R2's fade is for ink with no partner, so mid-way at
    /// least 90 % of the outline's length (the shorter key's) is drawn at full strength — key A's copy on
    /// one side of the wipe's seam, key C's on the other. Unpartnered, it would be drawn at 0.9 at ¼ and
    /// not at all at ½.
    func testABallThatOnlyMovedIsNeverFaint() {
        func length(_ p: [CGPoint]) -> CGFloat { zip(p, p.dropFirst()).map { Inbetween.dist($0, $1) }.reduce(0, +) }
        for size in canvases {
            for scene in ["ballMoved", "ballTurned"] {
                let (e, a) = engine(scene, size)
                let shorter = min(length(a[0].points), length(e.keyC[0].points))
                for t in midTs {
                    var full: CGFloat = 0
                    for st in e.frame(at: t) where st.index == 0 {
                        for k in st.points.indices.dropFirst() where min(st.opacity[k], st.opacity[k - 1]) >= 0.99 {
                            full += Inbetween.dist(st.points[k], st.points[k - 1])
                        }
                    }
                    XCTAssertGreaterThan(full, 0.9 * shorter, "\(scene) at \(Int(size)), t \(t): full strength along \(full) of \(shorter)")
                }
            }
        }
    }

    /// The pieces are aligned turned where the keys say so: `ballTurned` turns its ball 0.9 rad between
    /// the keys, and the ball's piece is laid onto key C turned within 0.15 rad of that; the ball that
    /// only moved is not turned at all.
    func testATurnedBallIsAlignedTurned() {
        for size in canvases {
            for (scene, turn) in [("ballTurned", InbetweenBenchScenes.ballTurn), ("ballMoved", 0)] as [(String, CGFloat)] {
                let (e, _) = engine(scene, size)
                let piece = e.pieces.pieceOfLine[e.lineOfStrokeA[0]]
                let sim = ARAPRegistration.similarityICP(source: e.linesA.flatMap(\.footprint.pts),
                                                         target: PointCloudIndex(e.linesC.flatMap(\.footprint.pts)),
                                                         restarts: 1, allowScale: false)
                let fit = Inbetween.PieceAlignment.fit(linesA: e.linesA, pieces: e.pieces, linesC: e.linesC, whole: sim,
                                                       cell: e.cell, diag: e.diag)[piece]
                XCTAssertEqual(fit.angle, turn, accuracy: 0.15, "\(scene) at \(Int(size))")
            }
        }
    }

    // MARK: - Layout

    /// A head turning slides its eyes further than the gap between them. Each eye of key A goes to the
    /// eye on its own side in key C, so the eyes never cross or meet (origin/main: they crossed, the gap
    /// going from +94 px to −56 px at 1024).
    func testTheEyesKeepTheirSides() {
        for size in canvases {
            let (e, a) = engine("face", size)
            let gap = Inbetween.centroid(a[2].points).x - Inbetween.centroid(a[1].points).x
            for t in midTs {
                let f = e.frame(at: t)
                func eye(_ i: Int) -> CGFloat { Inbetween.centroid(f.first { $0.fromA && $0.index == i }!.points).x }
                XCTAssertGreaterThan(eye(2) - eye(1), 0.5 * gap, "face at \(Int(size)), t \(t)")
            }
        }
    }

    /// As the elbow bends, the three fingers turn together. Measure the signed gap between
    /// visible fingertips across the hand, including the frames where the two drawings hand over.
    func testFingertipsKeepTheirOrderThroughTheTurn() throws {
        for size in canvases {
            let (e, _) = engine("arm", size)
            let canvas = CGSize(width: size, height: size)
            var narrowest = CGFloat.infinity
            for step in 0...100 {
                let t = CGFloat(step) / 100
                let pose = InbetweenBenchScenes.arm(bend: InbetweenBenchScenes.armBend * t, canvas: canvas)
                let across = (pose[4].last! - pose[2].last!) * 0.5
                let frame = e.frame(at: t)
                let tips = try (2...4).map { i in
                    try XCTUnwrap(frame.first { $0.index == i && $0.opacity.last! >= 0.5 }?.points.last,
                                  "Missing fingertip \(i) on \(size) at \(t)")
                }
                for (p, q) in zip(tips, tips.dropFirst()) {
                    narrowest = min(narrowest, Inbetween.dot(q - p, across) / Inbetween.dot(across, across))
                }
            }
            XCTAssertGreaterThan(narrowest, 0.5, "Fingertips should keep at least half their separation on \(size)")
        }
    }

    /// The hand is drawn separately from the forearm. The small space between them belongs
    /// there in both drawings. A partial match used to make the inside edge fade early, then
    /// jump from the wrist to the middle of the forearm during the handover.
    func testTheInsideOfTheWristKeepsTheSpaceToTheHand() {
        for size in canvases {
            let (e, _) = engine("arm", size)
            func distance(_ strokes: [Inbetween.Stroke]) -> CGFloat {
                Inbetween.dist(strokes[0].points.last!, strokes[4].points.first!)
            }
            let a = distance(e.keyA), c = distance(e.keyC)
            var smallest = CGFloat.infinity, largest = CGFloat.zero
            for step in 0...100 {
                let frame = e.frame(at: CGFloat(step) / 100)
                guard let wrist = frame.first(where: { $0.index == 0 && $0.opacity.last! >= 0.5 }),
                      let hand = frame.first(where: { $0.index == 4 && $0.opacity.first! >= 0.5 }) else {
                    XCTFail("A wrist or finger base disappeared at \(step)% on \(size)")
                    continue
                }
                let gap = Inbetween.dist(wrist.points.last!, hand.points.first!)
                smallest = min(gap, smallest)
                largest = max(gap, largest)
            }
            XCTAssertLessThanOrEqual(largest, max(a, c) + e.cell, "Wrist pulled away on \(size)")
            XCTAssertGreaterThanOrEqual(smallest, min(a, c) - e.cell, "Wrist gap closed up on \(size)")
        }
    }

    // MARK: - Corners

    /// A cube turning in depth: its edges get shorter or longer, but each is matched whole, corner to
    /// corner, so mid-way every corner is still joined. Every edge of key A is matched end to end, and at
    /// t = 0.5 no visible line ends further than 1 % of the canvas from other ink (origin/main: 2.7 %).
    func testACubesEdgesKeepTheirCorners() {
        for size in canvases {
            let (e, _) = engine("cube", size)
            for p in e.pairs {
                XCTAssertEqual(abs(p.a1 - p.a0), 1, accuracy: 0.01, "cube at \(Int(size)): edge a\(p.a) matched in part")
            }
            var runs: [[CGPoint]] = []
            for st in e.frame(at: 0.5) {
                var run: [CGPoint] = []
                for (p, o) in zip(st.points, st.opacity) {
                    if o >= 0.5 { run.append(p) } else if !run.isEmpty { runs.append(run); run = [] }
                }
                if !run.isEmpty { runs.append(run) }
            }
            var loosest: CGFloat = 0
            for (i, run) in runs.enumerated() where run.count > 1 {
                for end in [run.first!, run.last!] {
                    let others = runs.indices.filter { $0 != i }.flatMap { runs[$0] }
                    loosest = max(loosest, others.map { Inbetween.dist(end, $0) }.min() ?? .infinity)
                }
            }
            XCTAssertLessThan(loosest, 0.01 * size, "cube at \(Int(size)): a line ends \(loosest) px from any other")
        }
    }

    // MARK: - Keys

    /// At t = 0 each scene is key A exactly and key C is unseen; at t = 1 the reverse.
    func testTheBenchScenesKeysAreExact() {
        for scene in InbetweenBenchScenes.names {
            let (e, _) = engine(scene, 1024)
            for (t, fromA) in [(CGFloat(0), true), (1, false)] {
                for st in e.frame(at: t) {
                    // A held stroke's C copy never shows: A's stands for it, at both keys.
                    if !st.fromA && e.rideC[st.index] == .held { continue }
                    if st.fromA == fromA {
                        let key = (fromA ? e.keyA : e.keyC)[st.index].points
                        let off = zip(st.points, key).map { Inbetween.dist($0, $1) }.max() ?? 0
                        XCTAssertLessThan(off, 0.001, "\(scene) t \(t) stroke \(st.index)")
                        XCTAssertGreaterThan(st.opacity.min() ?? 1, 0.999, "\(scene) t \(t) stroke \(st.index)")
                    } else if !(st.fromA && e.rideA[st.index] == .held) {
                        XCTAssertLessThan(st.opacity.max() ?? 0, 0.001, "\(scene) t \(t): the other key shows")
                    }
                }
            }
        }
    }
}
