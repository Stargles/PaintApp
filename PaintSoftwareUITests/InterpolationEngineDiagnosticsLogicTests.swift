import XCTest
import CoreGraphics

/// The product owner's four failing test drawings, pinned as motion assertions.
///
/// Four two-keyframe drawings of one to three strokes that the engine gets wrong. This class is
/// the record of *what* it gets wrong, in numbers, and it is deliberately split in two halves:
///
/// - **The acceptance tests** (`testCase30…`; cases 27 and 29 went with the lattice engine's 1:1
///   correspondence in INTERPOLATION_V2 §7 step 4, and the new engine's bend is
///   `InbetweenEngineLogicTests`') describe the motion an animator would
///   accept. They are wrapped in `XCTExpectFailure`, so the suite stays green while the engine is
///   still wrong, and turns **red the moment one starts passing** — which is precisely when someone
///   should come back here, delete the wrapper, and claim the fix. Do not "fix" a red one by
///   loosening the threshold; the thresholds are derived from the target geometry, not from what the
///   engine currently produces.
/// - **The characterisation tests** pass *today*. They pin the measured root causes, so a later
///   change that alters the mechanism fails here first and loudly, rather than silently moving the
///   failure somewhere else.
///
/// Why motion and not pixels: the existing render tests would pass on all four broken outputs. A
/// stroke that spins 180° while travelling still lands on the target, still differs from keyframe A,
/// and still reproduces both endpoints exactly. Only the *path between* them is wrong, so only a
/// test that samples the path can see it.
final class InterpolationEngineDiagnosticsLogicTests: XCTestCase {

    // MARK: - Fixtures: the product owner's four drawings

    private func polyline(_ a: CGPoint, _ b: CGPoint, samples: Int = 24) -> [CGPoint] {
        (0...samples).map { i in
            let u = CGFloat(i) / CGFloat(samples)
            return CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)
        }
    }

    /// An open "C": an arc from +130° to −130°, so it opens toward +x.
    private func cShape(centre: CGPoint, radius: CGFloat, samples: Int = 48) -> [CGPoint] {
        (0...samples).map { i in
            let angle = (130 - 260 * CGFloat(i) / CGFloat(samples)) * .pi / 180
            return CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
        }
    }

    // MARK: - Motion measures
    //
    // Each of these describes something an animator would name while watching the in-between —
    // pass criteria that describe the motion, not the pixels.

    private func arcLength(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// Peak deviation from the polyline's own chord, divided by that chord — "how bent is it",
    /// scale-free, so a shape that grows does not read as a shape that curves.
    private func bendRatio(_ points: [CGPoint]) -> CGFloat {
        guard let a = points.first, let b = points.last else { return 0 }
        let cx = b.x - a.x, cy = b.y - a.y
        let chord = hypot(cx, cy)
        guard chord > 1e-9 else { return 0 }
        return points.map { abs(cx * (a.y - $0.y) - (a.x - $0.x) * cy) / chord }.max()! / chord
    }

    /// Cosine between the stroke's opening tangent now and at rest. Negative means the stroke has
    /// been turned back on itself — the "180° flip" in items 27 and 30, expressed as one number.
    private func openingTangentAgreement(_ warped: [CGPoint], rest: [CGPoint]) -> CGFloat {
        guard warped.count > 1, rest.count > 1 else { return 1 }
        let w = CGPoint(x: warped[1].x - warped[0].x, y: warped[1].y - warped[0].y)
        let r = CGPoint(x: rest[1].x - rest[0].x, y: rest[1].y - rest[0].y)
        let denominator = hypot(w.x, w.y) * hypot(r.x, r.y)
        guard denominator > 1e-12 else { return 1 }
        return (w.x * r.x + w.y * r.y) / denominator
    }

    // MARK: - Driving the registration the way Reproject's lattice track did (removed, TODO 40 step 5)

    /// Mirrors the removed `CanvasManager.latticeCellSize(covering:)` — roughly ten cells across the longer side.
    private func cellSize(covering points: [CGPoint]) -> CGFloat {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max()
        else { return 32 }
        return max(max(maxX - minX, maxY - minY) / 10, 8)
    }

    private struct Registration {
        var rest: Lattice
        var fitted: Lattice
        var embedding: LatticeEmbedding
        var source: [CGPoint]
        var result: ARAPRegistration.Result
    }

    /// The path the removed `registerReprojection` took: a rest lattice over keyframe A, fitted to
    /// keyframe C's point cloud.
    private func register(source: [CGPoint], target: [CGPoint]) -> Registration {
        let rest = Lattice(covering: source, targetCellSize: cellSize(covering: source), padding: 1)
        let result = ARAPRegistration.fit(lattice: rest, source: source,
                                          target: PointCloudIndex(target))
        return Registration(rest: rest, fitted: result.lattice,
                            embedding: rest.restConfiguration.embedInRest(source),
                            source: source, result: result)
    }

    /// Fraction of the target that has some part of the warped stroke within `tolerance` — the
    /// **coverage** metric §5 says any quality gate needs, since mean residual rewards piling the
    /// source up. Measured against the polyline's segments rather than its samples: a stroke that
    /// has been stretched five times over carries its samples 35 points apart, and sampling-based
    /// coverage would score continuous ink as a dotted line.
    private func inkCoverage(of target: [CGPoint], by warped: [CGPoint],
                             tolerance: CGFloat = 12) -> CGFloat {
        guard !target.isEmpty, warped.count > 1 else { return 0 }
        func distance(_ q: CGPoint) -> CGFloat {
            var best = CGFloat.infinity
            for (a, b) in zip(warped, warped.dropFirst()) {
                let dx = b.x - a.x, dy = b.y - a.y
                let squared = dx * dx + dy * dy
                let u = squared > 1e-12
                    ? max(0, min(1, ((q.x - a.x) * dx + (q.y - a.y) * dy) / squared)) : 0
                let ex = a.x + dx * u - q.x, ey = a.y + dy * u - q.y
                best = min(best, ex * ex + ey * ey)
            }
            return best.squareRoot()
        }
        return CGFloat(target.filter { distance($0) <= tolerance }.count) / CGFloat(target.count)
    }

    /// Where keyframe A's geometry sits at time `t`, through the same interpolator the evaluator uses.
    private func warp(_ registration: Registration, at t: CGFloat) -> [CGPoint] {
        guard let interpolator = ARAPInterpolation.Interpolator(
            from: registration.rest.restConfiguration, to: registration.fitted) else {
            XCTFail("A and C must share topology — the fit returns the same grid it was given")
            return registration.source
        }
        return interpolator.lattice(at: t).warp(registration.embedding)
    }

    // MARK: - Acceptance: the motion an animator would accept
    //
    // All four are expected failures today. See the class comment before touching a threshold.

    /// Two vertical lines becoming one between them.
    ///
    /// The animator's requirement is that the pair arrives *on* the single line and still spans it.
    /// Measured before the fix: the fit collapsed the source to scale 0.15, so at t = 1 the drawing
    /// covered 51 points of the target's 200 — a quarter-height smudge sitting on the middle of the
    /// line. **Fixed by `allowScale: false` + `icpRestarts: 1`.** Nothing about the *merge*
    /// was solved — it is the point-cloud path — but the collapse that made it unwatchable is gone: the span went from
    /// 51 to 194.6 of the target's 200. Honest merging of unmatched content still needs per-vertex
    /// visibility thresholds (`VECTOR_INTERPOLATION.md` §4 item 34), still unbuilt.
    func testCase30_TwoLinesMergeOntoTheSingleLineAndStillSpanIt() {
        let target = polyline(CGPoint(x: 400, y: 200), CGPoint(x: 400, y: 400))
        let registration = register(
            source: polyline(CGPoint(x: 300, y: 200), CGPoint(x: 300, y: 400))
                  + polyline(CGPoint(x: 500, y: 200), CGPoint(x: 500, y: 400)),
            target: target)

        let warped = warp(registration, at: 1)
        let ys = warped.map(\.y)
        let span = ys.max()! - ys.min()!
        let targetSpan = target.map(\.y).max()! - target.map(\.y).min()!
        XCTAssertGreaterThan(span, targetSpan * 0.8,
            "at t=1 the merged drawing spans \(span) of the target's \(targetSpan) — it has collapsed")
    }

    // Registration cost is deliberately **not** pinned here.
    //
    // A wall-clock assertion in this tier measures the wrong thing: tests build unoptimised, so a
    // 121-sample fit that takes 0.6s in an optimised build took **598 seconds** here. That is a
    // ten-minute test whose threshold says nothing about what an artist experiences, and it would
    // have made the "run this constantly" fast tier unusable.
    //
    // The cost curve is measured instead by `deploy/interp-registration-benchmark`, an optimised
    // standalone harness over the same engine sources. This is called out here so nobody adds the
    // slow version back.

    // MARK: - Characterisation: the measured root causes
    //
    // These pass today. They are the evidence behind the four above, and a tripwire on the mechanism.

    /// **The rotation hypothesis, made precise.** The original hypothesis guessed that "rotation is a
    /// lower minimum than deformation". It is sharper than that: for a straight-line source the
    /// point-cloud residual is *exactly invariant* under a 180° turn, because a line segment maps onto
    /// itself. There is no lower minimum to prefer — the two solutions tie, and the multi-start picks
    /// between them on floating-point noise. No rotation *penalty* can fix a tie; only a term that
    /// distinguishes the two ends of a stroke can.
    ///
    /// This still holds and always will — it is the reason `icpRestarts` is 1 (stop offering the
    /// flipped seed). Do not read a passing run here as "the flip is fixed": it says the flip is still
    /// free, and the engine simply never goes looking for it.
    func testA180DegreeFitScoresIdenticallyToTheUprightOneOnALine() {
        let source = polyline(CGPoint(x: 200, y: 200), CGPoint(x: 200, y: 320))
        let target = PointCloudIndex(cShape(centre: CGPoint(x: 480, y: 400), radius: 160))

        func residual(seededAt degrees: CGFloat) -> CGFloat {
            let seed = ARAPRegistration.bootstrap(source: source, target: target.points,
                                                  angle: degrees * .pi / 180)
            let fit = ARAPRegistration.similarityICP(source: source, target: target, initial: seed)
            return ARAPRegistration.meanDistance(source: source, target: target, under: fit)
        }

        XCTAssertEqual(residual(seededAt: 45), residual(seededAt: 135), accuracy: 1e-6,
                       "the upright and flipped fits are indistinguishable to the objective")
    }

    /// **Open question answered: it is not the cross-fade fallback.** The grow-and-fade could have
    /// been the evaluator degrading to a cross-fade. It is not — the ARAP solve runs and
    /// reports `refined`. The motion is wrong inside the warp path, which needs a different fix from
    /// a fallback that fired too eagerly.
    ///
    /// Locking the scale took the *grow* half away — the stroke used to triple in
    /// length, and now reaches 265 of its own 160 — but it left the failure that mattered: at the
    /// point-cloud tier it still barely bends. The lattice path never bends it; the new engine
    /// (INTERPOLATION_V2) matches lines instead.
    func testTheGrowAndFadeCaseNoLongerGrowsButStillWillNotBend() {
        let target = cShape(centre: CGPoint(x: 400, y: 400), radius: 200)
        let registration = register(
            source: polyline(CGPoint(x: 400, y: 320), CGPoint(x: 400, y: 480)),
            target: target)

        XCTAssertTrue(registration.result.refined,
                      "the elastic solve ran — this is the warp path, not the degenerate fallback")
        XCTAssertLessThan(arcLength(warp(registration, at: 1)),
                          arcLength(registration.source) * 2,
                          "the scale is locked, so it no longer buys its residual with growth")
        XCTAssertLessThan(bendRatio(warp(registration, at: 1)), 0.3,
                          "and the point cloud alone leaves it nearly straight")
    }

    /// **Mean residual is a lying metric, which is why nothing caught this earlier.** Fitted with a
    /// free scale, two vertical lines onto one between them score a mean residual of a few points —
    /// by that measure an excellent fit — while shrinking to a seventh of their size. Piling the
    /// source onto the middle of the target is precisely how you win on distance-to-nearest.
    ///
    /// The fit itself no longer does this (`allowScale: false`), so this drives the free-scale path
    /// directly. **Any future gate on registration quality has to measure coverage**, not
    /// distance-to-nearest — the deferred messy-lineart-matching and coverage-gated-rotation work
    /// (`VECTOR_INTERPOLATION.md` §4 items 36 and 37) will both need the same metric.
    func testMeanResidualStillLooksGoodOnAFitThatHasCollapsed() {
        let source = polyline(CGPoint(x: 300, y: 200), CGPoint(x: 300, y: 400))
                   + polyline(CGPoint(x: 500, y: 200), CGPoint(x: 500, y: 400))
        let target = PointCloudIndex(polyline(CGPoint(x: 400, y: 200), CGPoint(x: 400, y: 400)))

        let collapsed = ARAPRegistration.similarityICP(source: source, target: target,
                                                       allowScale: true)

        XCTAssertLessThan(collapsed.scale, 0.5, "the free fit shrinks the drawing to a fraction")
        XCTAssertLessThan(ARAPRegistration.meanDistance(source: source, target: target,
                                                        under: collapsed), 20,
                          "and the residual calls that a good fit anyway")
    }

    /// **Locking the scale *alone* is not the fix.** `ARAPRegistration.similarity`'s own comment
    /// warns that a free scale can collapse a partial match, and taking the warning on its own —
    /// without also dropping the multi-start — trades the collapse for a different wrong answer at
    /// more than triple the residual. `icpRestarts: 1` and `allowScale: false` are one decision about
    /// two flags, and this pins the half-fix so it cannot be applied by accident in either direction.
    func testLockingTheScaleAloneTradesTheCollapseForADifferentWrongAnswer() {
        let source = polyline(CGPoint(x: 300, y: 200), CGPoint(x: 300, y: 400))
                   + polyline(CGPoint(x: 500, y: 200), CGPoint(x: 500, y: 400))
        let target = PointCloudIndex(polyline(CGPoint(x: 400, y: 200), CGPoint(x: 400, y: 400)))

        // Explicitly eight restarts: this pins the *half*-fix — the old multi-start still in place,
        // only the scale locked — so it keeps meaning what it says after the defaults moved to one.
        let free = ARAPRegistration.similarityICP(source: source, target: target, restarts: 8,
                                                  allowScale: true)
        let rigid = ARAPRegistration.similarityICP(source: source, target: target, restarts: 8,
                                                   allowScale: false)

        XCTAssertLessThan(free.scale, 0.5, "the free fit collapses")
        XCTAssertGreaterThan(
            ARAPRegistration.meanDistance(source: source, target: target, under: rigid),
            ARAPRegistration.meanDistance(source: source, target: target, under: free) * 2,
            "and the rigid one is markedly worse by the same measure, rather than better")
    }
}
