import XCTest
import CoreGraphics
import Metal
import simd
import UIKit

/// LIQUIFY.md §9.1 and the owner's Dec 4 rulings, proved on the field (vector, forward) and the map (raster, CPU
/// reference and GPU): at 100 % the ink under the pen at touch-down stays under the pen after every dab; lower power
/// is linear along the pen's path; no dab folds; the GPU map agrees with the CPU reference; Pinch, Expand and Twirl
/// pictures equal the exact per-pixel composition (what the deleted inverse solver computed); a lasso edge is a wall;
/// vector Liquify moves existing points only.
final class LiquifyGrabLogicTests: XCTestCase {
    private let side = 480

    /// A 300-point drag along a quarter circle, sampled every 2 points, starting on a texel centre.
    private func curve(length: CGFloat = 300, start: CGPoint = CGPoint(x: 120.5, y: 140.5)) -> [CGPoint] {
        let radius = length / (.pi / 2)
        let centre = CGPoint(x: start.x, y: start.y + radius)
        let count = Int(length / 2)
        return (0...count).map { i in
            let angle = -CGFloat.pi / 2 + CGFloat(i) / CGFloat(count) * .pi / 2
            return CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
        }
    }

    private func gesture(_ mode: LiquifyMode = .push, power: Double = 1, brush: Brush, size: CGFloat = 60,
                         points: [CGPoint], selection: CGPath? = nil) -> LiquifyDeformation {
        LiquifyDeformation(brush: brush, size: size, power: power, mode: mode, seed: 11,
                           samples: StrokeSamples(points.map { VectorSample(point: $0) }, channels: .pressureOnly),
                           selection: selection)
    }

    /// The gesture's dabs, each with the pen's site — what the live walk hands the field.
    private func dabs(_ gesture: LiquifyDeformation) -> [(BrushStamper.BakedDab, CGPoint)] {
        let collector = BrushStamper.CollectingDabTarget(tracksSites: true)
        var walk = BrushStamper.LiveWalk(seed: gesture.seed)
        for sample in gesture.path.samples {
            walk.stamp(to: sample, into: collector, brush: gesture.brush, color: .white, brushSize: gesture.size)
        }
        walk.finish(into: collector, brush: gesture.brush, color: .white, brushSize: gesture.size)
        return collector.drain()
    }

    private func emptyField(_ gesture: LiquifyDeformation) -> LiquifyField {
        LiquifyField(mode: gesture.mode, power: gesture.power, selection: gesture.selectionPath, texture: gesture.brush.texture)
    }

    /// The three tips §9.1 names, at their library spacing and scatter.
    private var tips: [(String, Brush)] {
        [("roundSoft", BrushLibrary.roundSoft), ("roundHard", BrushLibrary.roundHard), ("streaky", BrushLibrary.streaky)]
    }

    // MARK: The grab, vector

    func testVectorGrabKeepsTheTouchedPointUnderThePenAfterEveryDab() {
        for (name, brush) in tips {
            var scattered = brush
            scattered.dab.scatterAcross = 0.6; scattered.dab.scatterAlong = 0.6
            for (label, tip) in [(name, brush), (name + "+scatter", scattered)] {
                let definition = gesture(brush: tip, points: curve())
                let field = emptyField(definition)
                let touched = definition.path.samples.first!.point
                var worst: CGFloat = 0
                for (dab, site) in dabs(definition) {
                    field.append([(dab, site)])
                    let at = field.map(touched)
                    worst = max(worst, hypot(at.x - site.x, at.y - site.y))
                }
                print("LIQUIFY GRAB vector \(label) dabs=\(field.steps.count) worstDistanceFromPen=\(worst)")
                XCTAssertGreaterThan(field.steps.count, 50, "PREMISE: a real walk of many dabs")
                XCTAssertLessThan(worst, 0.5, "\(label): the touched point stays under the pen after every dab")
            }
        }
    }

    func testLowerPowerIsLinearAlongThePathNeverBackwardsAndZeroMovesNothing() {
        let path = curve()
        var lengths: [CGFloat] = [0]
        for (a, b) in zip(path, path.dropFirst()) { lengths.append(lengths.last! + hypot(b.x - a.x, b.y - a.y)) }
        /// Arc length along `path` of the point nearest `p`.
        func progress(_ p: CGPoint) -> CGFloat {
            var best = (CGFloat.infinity, CGFloat(0))
            for i in 0..<(path.count - 1) {
                let a = path[i], b = path[i + 1]
                let ab = CGPoint(x: b.x - a.x, y: b.y - a.y), ap = CGPoint(x: p.x - a.x, y: p.y - a.y)
                let t = max(0, min(1, (ab.x * ap.x + ab.y * ap.y) / (ab.x * ab.x + ab.y * ab.y)))
                let q = CGPoint(x: a.x + ab.x * t, y: a.y + ab.y * t)
                let d = hypot(p.x - q.x, p.y - q.y)
                if d < best.0 { best = (d, lengths[i] + (lengths[i + 1] - lengths[i]) * t) }
            }
            return best.1
        }
        var lags: [CGFloat] = []
        for power in [1.0, 0.6, 0.3] {
            let definition = gesture(power: power, brush: BrushLibrary.roundSoft, points: path)
            let field = emptyField(definition)
            let touched = path[0]
            var last: CGFloat = 0, backwards = 0
            var sites: [CGPoint] = []
            for (dab, site) in dabs(definition) {
                field.append([(dab, site)]); sites.append(site)
                let now = progress(field.map(touched))
                if now < last - 0.01 { backwards += 1 }
                last = now
            }
            var travelled: CGFloat = 0
            for (a, b) in zip(sites, sites.dropFirst()) { travelled += hypot(b.x - a.x, b.y - a.y) }
            let expected = CGFloat(power) * travelled
            print("LIQUIFY POWER \(power) progress=\(last) expected=\(expected) penTravel=\(travelled)")
            XCTAssertEqual(backwards, 0, "power \(power): the touched ink never moves backwards")
            XCTAssertEqual(last, expected, accuracy: 1, "power \(power): the touched ink moves \(power) of the pen's path")
            lags.append(travelled - last)
        }
        XCTAssertTrue(zip(lags, lags.dropFirst()).allSatisfy { $0 < $1 }, "lower power lags more: \(lags)")
        let none = LiquifyField(gesture(power: 0, brush: BrushLibrary.roundSoft, points: path))
        XCTAssertTrue(none.isEmpty)
        for point in path.prefix(40) { XCTAssertEqual(none.map(point), point, "power 0 moves nothing") }
    }

    /// Rule 3: every substep of every dab moves no two points closer than three quarters of their distance — its
    /// displacement's gradient (operator norm) is under `LiquifyField.contraction` for Push, 0.2 for the velocity
    /// modes — so every dab is invertible, its fixed-point inverse converges, and the forward map never folds.
    /// (A finite-difference Jacobian of the whole gesture is not the test: a hard grab compresses the ink ahead of it
    /// by e^(travel / ramp), so the composed map's determinant underflows to noise while every substep is exact.)
    func testEverySubstepIsANearIdentitySoNoDabFolds() {
        var fast = BrushLibrary.roundHard; fast.dab.spacing = 0.4
        var fastImage = BrushLibrary.streaky; fastImage.dab.spacing = 0.4
        var papered = BrushLibrary.roundSoft
        papered.texture = BrushTextureSettings(mask: .builtIn(.paperTooth), tileSize: 64, depth: 0.6)
        let selection = CGPath(ellipseIn: CGRect(x: 110, y: 110, width: 120, height: 90), transform: nil)
        let cases: [(String, Brush, CGPath?)] = [("roundHard", BrushLibrary.roundHard, nil), ("roundHardFast", fast, nil),
            ("streakyFast", fastImage, nil), ("testHard", TestBrushes.hardRound, nil), ("roundSoft", BrushLibrary.roundSoft, nil),
            ("paper", papered, nil), ("selection", BrushLibrary.roundSoft, selection)]
        for (name, brush, wall) in cases {
            for mode in LiquifyMode.allCases {
                let points = mode == .push ? curve(length: 160) : [CGPoint(x: 150, y: 150), CGPoint(x: 190, y: 160)]
                let field = LiquifyField(gesture(mode, brush: brush, points: points, selection: wall))
                let bound = mode == .push ? LiquifyField.contraction : 0.2
                var worst: CGFloat = 0
                let h: CGFloat = 0.01
                for step in field.steps {
                    let n = step.substeps
                    for substep in Set([0, n / 2, n - 1]) {
                        let share = mode == .push ? CGFloat(substep) / CGFloat(n) : 0
                        let box = step.box.offsetBy(dx: step.travel.x * share, dy: step.travel.y * share)
                        let spacing = max(0.75, step.radius / 10)
                        for y in stride(from: box.minY + 0.13, to: box.maxY, by: spacing) {
                            for x in stride(from: box.minX + 0.17, to: box.maxX, by: spacing) {
                                func d(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
                                    field.displacement(step, substep: substep, at: CGPoint(x: x + dx, y: y + dy))
                                }
                                let px = d(h, 0), mx = d(-h, 0), py = d(0, h), my = d(0, -h)
                                let a = (px.x - mx.x) / (2 * h), b = (py.x - my.x) / (2 * h)
                                let c = (px.y - mx.y) / (2 * h), e = (py.y - my.y) / (2 * h)
                                let half = (a * a + b * b + c * c + e * e) / 2, det = a * e - b * c
                                worst = max(worst, sqrt(half + sqrt(max(0, half * half - det * det))))
                            }
                        }
                    }
                }
                print("LIQUIFY SUBSTEP \(name) \(mode) dabs=\(field.steps.count) substeps=\(field.steps.map(\.substeps).max() ?? 0) worstGradient=\(worst) bound=\(bound)")
                XCTAssertLessThan(worst, 1, "\(name) \(mode): no substep folds")
                XCTAssertLessThanOrEqual(worst, bound * 1.05, "\(name) \(mode): every substep keeps its contraction bound")
            }
        }
    }

    // MARK: The grab, raster

    /// A transparent picture with one opaque 3×3 red dot centred on `centre` (a texel centre).
    private func dotPicture(at centre: CGPoint) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        for y in Int(centre.y) - 1...Int(centre.y) + 1 { for x in Int(centre.x) - 1...Int(centre.x) + 1 {
            let i = (y * side + x) * 4
            bytes[i] = 255; bytes[i + 3] = 255
        } }
        return bytes
    }

    private func centroid(_ bytes: [UInt8]) -> CGPoint {
        var sx: CGFloat = 0, sy: CGFloat = 0, total: CGFloat = 0
        for y in 0..<side { for x in 0..<side {
            let a = CGFloat(bytes[(y * side + x) * 4 + 3])
            sx += a * (CGFloat(x) + 0.5); sy += a * (CGFloat(y) + 0.5); total += a
        } }
        return CGPoint(x: sx / total, y: sy / total)
    }

    private var canvas: CGRect { CGRect(x: 0, y: 0, width: side, height: side) }

    func testRasterGrabCarriesTheDotWithThePenOnTheGPUAndTheCPUReference() throws {
        let path = curve()
        let touched = path[0]
        let picture = dotPicture(at: touched)
        for (name, brush) in tips where OracleSweep.includes(debug: name == "roundHard") {
            let definition = gesture(brush: brush, points: path)
            let all = dabs(definition)
            let field = emptyField(definition)
            var checked = 0, worstSource: CGFloat = 0, worstCentroid: CGFloat = 0
            for (index, dab) in all.enumerated() {
                field.append([dab])
                guard index % 12 == 11 || index == all.count - 1 else { continue }
                let pen = dab.1
                // The ink under the pen is the touched ink: the map's source at the pen's texel.
                let map = try XCTUnwrap(LiquifyDabs.makeMap(for: field, in: .identity))
                let gpu = try XCTUnwrap(LiquifyDabs.picture(picture, sourceRect: canvas, through: map, field: field,
                                                            space: .identity, destination: canvas))
                let texel = CGPoint(x: floor(pen.x) + 0.5, y: floor(pen.y) + 0.5)
                let source = map.source(at: texel)
                let expected = CGPoint(x: touched.x + texel.x - pen.x, y: touched.y + texel.y - pen.y)
                worstSource = max(worstSource, hypot(CGFloat(source.x) - expected.x, CGFloat(source.y) - expected.y))
                let alpha = gpu[(Int(pen.y) * side + Int(pen.x)) * 4 + 3]
                XCTAssertGreaterThan(alpha, 128, "\(name) dab \(index): the dot's ink is under the pen")
                if name == "roundHard" {
                    // A hard tip carries the whole dot rigidly in its flat core.
                    let at = centroid(gpu)
                    worstCentroid = max(worstCentroid, hypot(at.x - pen.x, at.y - pen.y))
                }
                checked += 1
            }
            let cpu = try XCTUnwrap(LiquifyDabs.referencePicture(picture, sourceRect: canvas, field: field,
                                                                  space: .identity, destination: canvas))
            let pen = all.last!.1
            XCTAssertGreaterThan(cpu[(Int(pen.y) * side + Int(pen.x)) * 4 + 3], 128, "\(name): CPU reference carries the dot too")
            print("LIQUIFY GRAB raster \(name) checks=\(checked) worstSourceDistance=\(worstSource) worstHardCentroid=\(worstCentroid)")
            XCTAssertLessThan(worstSource, 0.5, "\(name): the pixel under the pen comes from the touched pixel")
            if name == "roundHard" { XCTAssertLessThan(worstCentroid, 0.5, "the hard tip's dot centroid stays on the pen") }
        }
    }

    // MARK: GPU against the CPU reference

    /// A drawing-like source: soft rings, hard stripes and a transparent hole.
    private func drawing() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side { for x in 0..<side {
            let dx = CGFloat(x) - 220, dy = CGFloat(y) - 230
            let r = sqrt(dx * dx + dy * dy)
            guard r > 14 else { continue }
            let i = (y * side + x) * 4
            let ring = UInt8(127 + 120 * sin(r / 6))
            let stripe: UInt8 = (x / 9) % 2 == 0 ? 230 : 30
            bytes[i] = ring; bytes[i + 1] = stripe; bytes[i + 2] = UInt8((x + y) % 256); bytes[i + 3] = 255
        } }
        return bytes
    }

    private func gpuMap(_ field: LiquifyField, space: LiquifyDabs.Space = .identity) throws -> WarpMap {
        let engine = try XCTUnwrap(MetalWarpEngine.shared)
        let map = try XCTUnwrap(LiquifyDabs.makeMap(for: field, in: space))
        let commands = try XCTUnwrap(engine.queue.makeCommandBuffer())
        let grant = try XCTUnwrap(engine.encodeLiquifyDabs(field, in: space, into: map, commands: commands))
        commands.commit(); commands.waitUntilCompleted()
        grant.release()
        XCTAssertNil(commands.error)
        return map
    }

    private func levels(_ a: [UInt8], _ b: [UInt8]) -> (max: Int, over1: Int) {
        var worst = 0, over = 0
        for (x, y) in zip(a, b) { let d = abs(Int(x) - Int(y)); worst = max(worst, d); if d > 1 { over += 1 } }
        return (worst, over)
    }

    func testGPUMapAgreesWithTheCPUReferenceForEveryModeAndTip() throws {
        var papered = BrushLibrary.roundSoft
        papered.texture = BrushTextureSettings(mask: .builtIn(.paperTooth), tileSize: 64, depth: 0.6)
        let source = drawing()
        for (name, brush) in tips + [("paper", papered)] {
            for mode in LiquifyMode.allCases
            where OracleSweep.includes(debug: (name, mode) == ("roundHard", .push) || (name, mode) == ("paper", .twirl)) {
                let points = mode == .push ? curve(length: 120, start: CGPoint(x: 180.5, y: 200.5))
                    : [CGPoint(x: 220, y: 230), CGPoint(x: 236, y: 236)]
                let field = LiquifyField(gesture(mode, brush: brush, size: 80, points: points))
                let gpu = try gpuMap(field)
                let cpu = try XCTUnwrap(LiquifyDabs.makeMap(for: field, in: .identity))
                XCTAssertTrue(LiquifyDabs.referenceApply(field, in: .identity, to: cpu))
                // Where the gesture squeezes a band of ink into a texel the inverse is ill-conditioned, and Float and
                // double trace it to different points of the band: compared only where the map is calm.
                var worst: Float = 0, squeezedWorst: Float = 0
                func origin(_ x: Int, _ y: Int) -> SIMD2<Float> { cpu.displacement(x: x, y: y) + SIMD2<Float>(Float(x), Float(y)) }
                for y in Int(cpu.rect.minY)..<Int(cpu.rect.maxY) { for x in Int(cpu.rect.minX)..<Int(cpu.rect.maxX) {
                    let d = gpu.displacement(x: x, y: y) - cpu.displacement(x: x, y: y)
                    let here = origin(x, y)
                    let spread = [origin(x + 1, y), origin(x - 1, y), origin(x, y + 1), origin(x, y - 1)]
                        .map { simd_length($0 - here) }.max() ?? 0
                    if spread <= 2 { worst = max(worst, max(abs(d.x), abs(d.y))) }
                    else { squeezedWorst = max(squeezedWorst, max(abs(d.x), abs(d.y))) }
                } }
                let window = cpu.rect.intersection(canvas)
                let a = try XCTUnwrap(gpu.referenceWarp(source: source, sourceRect: canvas, destination: window))
                let b = try XCTUnwrap(cpu.referenceWarp(source: source, sourceRect: canvas, destination: window))
                let difference = levels(a, b)
                print("LIQUIFY AGREEMENT \(name) \(mode) dabs=\(field.steps.count) calmMapDifference=\(worst) squeezedMapDifference=\(squeezedWorst) maxLevels=\(difference.max) over1=\(difference.over1)")
                // A hard grab's calm texels border a band squeezed by e^(travel/ramp); Float there is ~0.07 px off
                // double (MEASURED, Round Hard, 2026-12-05). Elsewhere the two agree to 10⁻³ px.
                XCTAssertLessThan(worst, mode == .push ? 0.1 : 0.02, "\(name) \(mode): the GPU map is the CPU reference's in Float where it is calm")
                if mode != .push {
                    XCTAssertLessThanOrEqual(difference.max, 2, "\(name) \(mode): pictures through either map agree")
                }
            }
        }
    }

    /// What the deleted inverse solver computed: per destination pixel, every dab undone in reverse order — no map
    /// in between. Returns each texel's exact source.
    private func exactSources(_ field: LiquifyField) -> [CGPoint] {
        var sources = [CGPoint](repeating: .zero, count: side * side)
        for y in 0..<side { for x in 0..<side {
            var z = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
            for step in field.steps.reversed() where step.bounds.contains(z) {
                z = LiquifyDabs.inverse(step, of: field, at: z)
            }
            sources[y * side + x] = z
        } }
        return sources
    }

    /// The raster map is the inverse of the forward field (§3 rule 4), for the grab too. Pinch, Expand and Twirl
    /// keep today's per-dab velocities (§3 rule 2); what changed is how the picture is made — today each pixel was
    /// solved exactly, now the dabs compose into a map read bilinearly. The map's source
    /// is the exact one within a small fraction of a pixel wherever the gesture does not compress the picture; where
    /// it does (a hard edge squeezing a band of source into a texel) both are point samples of an aliased band and
    /// may differ by any amount. A picture difference in levels is that position error times the source's own edge
    /// steepness, so the test measures position, and reports the levels.
    func testMapsMatchTheExactPerPixelCompositionForEveryMode() throws {
        let source = drawing()
        for (name, brush) in [("roundSoft", BrushLibrary.roundSoft), ("roundHard", BrushLibrary.roundHard),
                              ("streaky", BrushLibrary.streaky)] {
            for mode in LiquifyMode.allCases
            where OracleSweep.includes(debug: (name, mode) == ("roundHard", .push) || (name, mode) == ("roundSoft", .twirl)) {
                let points = mode == .push ? curve(length: 120, start: CGPoint(x: 180.5, y: 200.5))
                    : (0..<30).map { CGPoint(x: 220 + CGFloat($0) * 0.6, y: 230 + CGFloat($0) * 0.3) }
                let field = LiquifyField(gesture(mode, brush: brush, size: 120, points: points))
                let map = try gpuMap(field)
                let exact = exactSources(field)
                func stretch(_ x: Int, _ y: Int) -> CGFloat {
                    let s = exact[y * side + x]
                    let r = exact[y * side + min(side - 1, x + 1)], d = exact[min(side - 1, y + 1) * side + x]
                    let l = exact[y * side + max(0, x - 1)], u = exact[max(0, y - 1) * side + x]
                    return [r, d, l, u].map { hypot($0.x - s.x, $0.y - s.y) }.max() ?? 0
                }
                var calm = 0, calmWorst: CGFloat = 0, calmTotal: CGFloat = 0, squeezed = 0, squeezedWorst: CGFloat = 0
                for y in 0..<side { for x in 0..<side {
                    let texel = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                    let s = exact[y * side + x]
                    guard s != texel || map.source(at: texel) != SIMD2<Float>(Float(texel.x), Float(texel.y)) else { continue }
                    let m = map.source(at: texel)
                    let error = hypot(CGFloat(m.x) - s.x, CGFloat(m.y) - s.y)
                    if stretch(x, y) <= 2 { calm += 1; calmWorst = max(calmWorst, error); calmTotal += error }
                    else { squeezed += 1; squeezedWorst = max(squeezedWorst, error) }
                } }
                let fresh = try XCTUnwrap(LiquifyDabs.makeMap(for: field, in: .identity))
                let picture = try XCTUnwrap(LiquifyDabs.picture(source, sourceRect: canvas, through: fresh, field: field,
                                                                space: .identity, destination: canvas))
                let exactPicture = try XCTUnwrap(ImageWarp.warp(source: source, sourceWidth: side, sourceHeight: side,
                    destinationWidth: side, destinationHeight: side) { point in
                    var z = point
                    for step in field.steps.reversed() where step.bounds.contains(z) { z = LiquifyDabs.inverse(step, of: field, at: z) }
                    return z
                })
                var calmLevels = 0, squeezedLevels = 0
                for y in 0..<side { for x in 0..<side {
                    let i = (y * side + x) * 4
                    var d = 0
                    for c in 0..<4 {
                        let got = Int(picture[i + c]), want = Int(exactPicture[i + c])
                        d = max(d, abs(got - want))
                    }
                    if stretch(x, y) <= 2 { calmLevels = max(calmLevels, d) } else { squeezedLevels = max(squeezedLevels, d) }
                } }
                print("LIQUIFY EXACT \(name) \(mode) dabs=\(field.steps.count) moved=\(calm + squeezed) calmWorstPx=\(calmWorst) calmMeanPx=\(calmTotal / CGFloat(max(1, calm))) squeezed=\(squeezed) squeezedWorstPx=\(squeezedWorst) calmMaxLevels=\(calmLevels) squeezedMaxLevels=\(squeezedLevels)")
                XCTAssertGreaterThan(calm, 1000, "PREMISE: the gesture really moves the picture")
                XCTAssertLessThan(calmWorst, 0.05, "\(name) \(mode): the map's source is the exact one where nothing is squeezed")
                if mode != .push {
                    XCTAssertLessThanOrEqual(calmLevels, 1, "\(name) \(mode): today's picture within one level where nothing is squeezed")
                }
            }
        }
    }

    // MARK: The selection is a wall

    func testSelectionEdgeIsAWallForVectorPointsAndBothRasterPaths() throws {
        let selection = CGMutablePath()
        selection.move(to: CGPoint(x: 90, y: 110))
        selection.addQuadCurve(to: CGPoint(x: 330, y: 110), control: CGPoint(x: 210, y: 60))
        selection.addLine(to: CGPoint(x: 330, y: 330)); selection.addLine(to: CGPoint(x: 90, y: 330)); selection.closeSubpath()
        func inside(_ p: CGPoint) -> Bool { selection.contains(p, using: VectorCanvas.lassoFillRule) }
        let source = drawing()
        for mode in LiquifyMode.allCases where OracleSweep.includes(debug: mode == .push || mode == .twirl) {
            // Drags straight through the edge, out of the selection and back.
            let points = mode == .push ? (0...100).map { CGPoint(x: 200 + CGFloat($0) * 0.5, y: 200 - CGFloat($0) * 1.6) }
                : [CGPoint(x: 210, y: 112), CGPoint(x: 214, y: 114)]
            let field = LiquifyField(gesture(mode, brush: BrushLibrary.roundSoft, size: 120, points: points, selection: selection))
            var escaped = 0, movedOutside = 0, movedInside = 0
            for y in stride(from: 40, to: 340, by: 3) { for x in stride(from: 80, to: 340, by: 3) {
                let p = CGPoint(x: CGFloat(x) + 0.25, y: CGFloat(y) + 0.25), q = field.map(p)
                if inside(p) { if !inside(q) { escaped += 1 }; if q != p { movedInside += 1 } }
                else if q != p { movedOutside += 1 }
            } }
            XCTAssertGreaterThan(movedInside, 20, "PREMISE: \(mode) moves points inside")
            XCTAssertEqual(movedOutside, 0, "\(mode): no point outside the selection moves")
            XCTAssertEqual(escaped, 0, "\(mode): no point inside is carried out")
            let map = try XCTUnwrap(LiquifyDabs.makeMap(for: field, in: .identity))
            let gpu = try XCTUnwrap(LiquifyDabs.picture(source, sourceRect: canvas, through: map, field: field,
                                                        space: .identity, destination: canvas))
            let cpu = try XCTUnwrap(LiquifyDabs.referencePicture(source, sourceRect: canvas, field: field,
                                                                  space: .identity, destination: canvas))
            for (path, picture) in [("gpu", gpu), ("cpu", cpu)] {
                var leaked = 0, changed = 0
                for y in 0..<side { for x in 0..<side {
                    let i = (y * side + x) * 4
                    let same = picture[i..<i + 4].elementsEqual(source[i..<i + 4])
                    if inside(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)) { if !same { changed += 1 } }
                    else if !same { leaked += 1 }
                } }
                print("LIQUIFY WALL \(mode) \(path) changedInside=\(changed) changedOutside=\(leaked)")
                XCTAssertGreaterThan(changed, 100, "PREMISE: \(mode) \(path) reshapes pixels inside")
                XCTAssertEqual(leaked, 0, "\(mode) \(path): every pixel outside the selection keeps its exact bytes")
            }
        }
    }

    // MARK: Liquify adds no data

    func testVectorLiquifyMovesExistingPointsOnlyAndAddsNothing() throws {
        let stroke = VectorStroke(brush: BrushLibrary.roundHard, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                  size: 6, opacity: 1,
                                  samples: StrokeSamples((0...40).map { VectorSample(point: CGPoint(x: 100 + CGFloat($0) * 6, y: 200)) },
                                                         channels: .pressureOnly))
        let sparse = VectorStroke(brush: BrushLibrary.roundHard, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                  size: 6, opacity: 1,
                                  samples: StrokeSamples([VectorSample(point: CGPoint(x: 120, y: 260)),
                                                          VectorSample(point: CGPoint(x: 320, y: 260))], channels: .pressureOnly))
        let blob = CGMutablePath()
        blob.move(to: CGPoint(x: 180, y: 150)); blob.addQuadCurve(to: CGPoint(x: 260, y: 150), control: CGPoint(x: 220, y: 110))
        blob.addLine(to: CGPoint(x: 260, y: 240)); blob.addLine(to: CGPoint(x: 180, y: 240)); blob.closeSubpath()
        let fill = VectorFillElement(path: blob, color: CodableColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        let before: [VectorElement] = [.stroke(stroke), .stroke(sparse), .fill(fill)]
        let field = LiquifyField(gesture(brush: BrushLibrary.roundSoft, size: 140,
                                         points: (0...40).map { CGPoint(x: 220, y: 200 + CGFloat($0)) }))
        let after = VectorWarp.mapping(before, through: field)
        XCTAssertEqual(after.count, before.count, "no element is added or removed")
        func elementCount(_ path: CGPath) -> Int { var n = 0; path.applyWithBlock { _ in n += 1 }; return n }
        for (old, new) in zip(before, after) {
            XCTAssertEqual(old.id, new.id)
            switch (old, new) {
            case (.stroke(let a), .stroke(let b)):
                XCTAssertEqual(b.samples.count, a.samples.count, "a stroke keeps exactly its points")
            case (.fill(let a), .fill(let b)):
                XCTAssertEqual(elementCount(try XCTUnwrap(b.cgPath)), elementCount(try XCTUnwrap(a.cgPath)),
                               "a fill keeps exactly its path's points")
            default: XCTFail("an element changed kind")
            }
        }
        guard case .stroke(let moved) = after[0], case .fill(let reshaped) = after[2] else { return XCTFail("kinds") }
        XCTAssertNotEqual(moved.samples.positions, stroke.samples.positions, "PREMISE: the stroke's points moved")
        XCTAssertNotEqual(reshaped.cgPath, fill.cgPath, "PREMISE: the fill's points moved")
        let untouched = VectorWarp.mapping(before, through: LiquifyField(gesture(brush: BrushLibrary.roundSoft, size: 20,
                                            points: [CGPoint(x: 40, y: 40), CGPoint(x: 50, y: 40)])))
        for (a, b) in zip(before, untouched) {
            XCTAssertTrue(a.hasSameGeometry(as: b), "ink the brush never reached is returned as it was")
        }
    }
}

/// The whole-picture forms these tests compare: the app's lift resamples a tile at a time
/// (`CelPixelSnapshot.liquified`); these resample one destination rectangle at once through the same map producers.
extension LiquifyDabs {
    /// **The picture on the GPU**: `field` filled into `map` (`fill`), then `bytes` (premultiplied RGBA8 over
    /// `sourceRect`) resampled through it over `destination` in one command buffer. Nil when the GPU path refuses.
    static func picture(_ bytes: [UInt8], sourceRect: CGRect, through map: WarpMap, field: LiquifyField,
                        space: Space, destination: CGRect, engine: MetalWarpEngine? = MetalWarpEngine.shared) -> [UInt8]? {
        let sw = Int(sourceRect.width), sh = Int(sourceRect.height)
        let width = Int(destination.width), height = Int(destination.height)
        guard let engine, engine.mapState != nil, fill(map, with: field, in: space, engine: engine) == .made,
              let input = engine.makeTexture(width: sw, height: sh, usage: [.shaderRead]),
              let output = engine.makeTexture(width: width, height: height, usage: [.shaderWrite]),
              let commands = engine.queue.makeCommandBuffer() else { return nil }
        bytes.withUnsafeBytes { raw in
            input.replace(region: MTLRegionMake2D(0, 0, sw, sh), mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: sw * 4)
        }
        guard engine.encodeWarpThroughMap(map, source: input, sourceOrigin: (Int(sourceRect.minX), Int(sourceRect.minY)),
                                          destination: destination, into: output, at: (0, 0), commands: commands) else {
            return nil
        }
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.error == nil else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            output.getBytes(raw.baseAddress!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        return pixels
    }

    /// **The picture on the CPU** — the oracle: the CPU producer into a fresh map, then `WarpMap.referenceWarp`.
    static func referencePicture(_ bytes: [UInt8], sourceRect: CGRect, field: LiquifyField,
                                 space: Space, destination: CGRect) -> [UInt8]? {
        guard let map = makeMap(for: field, in: space), referenceApply(field, in: space, to: map) else { return nil }
        return map.referenceWarp(source: bytes, sourceRect: sourceRect, destination: destination)
    }
}
