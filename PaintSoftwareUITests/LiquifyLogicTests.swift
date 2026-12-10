import XCTest
import CoreGraphics
import UIKit

final class LiquifyLogicTests: XCTestCase {
    private let black = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)

    private func gesture(_ mode: LiquifyMode = .push, power: Double = 1,
                         brush: Brush = TestBrushes.hardRound,
                         points: [CGPoint] = [CGPoint(x: 64, y: 64), CGPoint(x: 104, y: 64)],
                         selection: CGPath? = nil) -> LiquifyDeformation {
        LiquifyDeformation(brush: brush, size: 100, power: power, mode: mode, seed: 42,
            samples: StrokeSamples(points.map { VectorSample(point: $0) }, channels: .pressureOnly), selection: selection)
    }

    /// Points every `spacing` along a straight line — real points for Liquify to move, which adds none.
    private func dense(_ a: CGPoint, _ b: CGPoint, every spacing: CGFloat = 4) -> [CGPoint] {
        let count = max(1, Int((hypot(b.x - a.x, b.y - a.y) / spacing).rounded(.up)))
        return (0...count).map { i in
            let t = CGFloat(i) / CGFloat(count)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
    }

    private func stroke(_ points: [CGPoint]) -> VectorStroke {
        VectorStroke(brush: TestBrushes.hardRound, color: black, size: 5, opacity: 1,
                     samples: StrokeSamples(points.map { VectorSample(point: $0) }, channels: .pressureOnly))
    }

    func testPushMovesAlongTheUnscatteredWalk() {
        let field = LiquifyField(gesture())
        let moved = field.map(CGPoint(x: 64, y: 64))
        XCTAssertGreaterThan(moved.x, 68, "the centre of ink must follow the horizontal push")
        XCTAssertEqual(moved.y, 64, accuracy: 0.00001, "the straight walk has no vertical movement")
    }

    func testScatterChangesFootprintWithoutChangingPushDirection() {
        var brush = TestBrushes.hardRound
        brush.dab.scatterAcross = 0.8; brush.dab.scatterAlong = 0.8
        let field = LiquifyField(gesture(brush: brush, points: [CGPoint(x: 20, y: 64), CGPoint(x: 180, y: 64)]))
        let moved = (0..<160).map { field.map(CGPoint(x: $0, y: 64)) }
        XCTAssertTrue(moved.enumerated().contains { $0.element.x > CGFloat($0.offset) + 0.1 }, "scattered brush must still push some ink")
        XCTAssertTrue(moved.allSatisfy { $0.y == 64 }, "scatter must not inject a random push vector")
    }

    func testPinchMovesTowardTheDabCentre() {
        let field = LiquifyField(gesture(.pinch, points: [CGPoint(x: 64, y: 64)]))
        XCTAssertLessThan(field.map(CGPoint(x: 80, y: 64)).x, 80)
    }

    func testExpandMovesAwayFromTheDabCentre() {
        let field = LiquifyField(gesture(.expand, points: [CGPoint(x: 64, y: 64)]))
        XCTAssertGreaterThan(field.map(CGPoint(x: 80, y: 64)).x, 80)
    }

    func testTwirlTurnsTheInkAroundTheCentre() {
        let field = LiquifyField(gesture(.twirl, points: [CGPoint(x: 64, y: 64)]))
        XCTAssertGreaterThan(field.map(CGPoint(x: 80, y: 64)).y, 65)
    }

    func testPowerAndFlowBothControlMovement() {
        var fullBrush = TestBrushes.hardRound; fullBrush.modulations = BrushModulations(); fullBrush.dab.flow = 1
        var faint = fullBrush; faint.dab.flow = 0.25
        let full = LiquifyField(gesture(.expand, brush: fullBrush, points: [CGPoint(x: 64, y: 64)])).map(CGPoint(x: 80, y: 64)).x - 80
        let power = LiquifyField(gesture(.expand, power: 0.25, brush: fullBrush, points: [CGPoint(x: 64, y: 64)])).map(CGPoint(x: 80, y: 64)).x - 80
        let flow = LiquifyField(gesture(.expand, brush: faint, points: [CGPoint(x: 64, y: 64)])).map(CGPoint(x: 80, y: 64)).x - 80
        XCTAssertGreaterThan(power, 0)
        XCTAssertLessThan(power, full)
        XCTAssertEqual(flow, power, accuracy: 0.005, "flow and power multiply the same movement field")
    }

    func testBrushTipHolesLeaveSomeInkStationary() {
        let field = LiquifyField(gesture(.expand, brush: BrushLibrary.streaky, points: [CGPoint(x: 64, y: 64)]))
        let points = (40..<89).flatMap { y in (40..<89).map { CGPoint(x: $0, y: y) } }
        let distances = points.map { p -> CGFloat in let q = field.map(p); return hypot(q.x - p.x, q.y - p.y) }
        XCTAssertTrue(distances.contains { $0 > 0.1 }, "a patterned tip must move ink under its opaque parts")
        XCTAssertTrue(distances.contains { $0 == 0 }, "a patterned tip's holes must leave ink still")
    }

    func testSelectionLimitsBothSourceAndDestination() {
        let selection = CGPath(rect: CGRect(x: 60, y: 50, width: 15, height: 30), transform: nil)
        let field = LiquifyField(gesture(.expand, points: [CGPoint(x: 64, y: 64)], selection: selection))
        XCTAssertEqual(field.map(CGPoint(x: 80, y: 64)), CGPoint(x: 80, y: 64), "outside ink stays put")
        XCTAssertGreaterThan(field.map(CGPoint(x: 70, y: 64)).x, 70, "inside ink still moves")
        XCTAssertLessThanOrEqual(field.map(CGPoint(x: 74.9, y: 64)).x, 75, "ink cannot move through the selection's edge")
    }

    func testTrueCurvedSelectionEdgeHasContinuousMovement() {
        let selection = CGMutablePath()
        selection.move(to: CGPoint(x: 10, y: 20))
        selection.addQuadCurve(to: CGPoint(x: 118, y: 20), control: CGPoint(x: 64, y: -20))
        selection.addLine(to: CGPoint(x: 118, y: 120)); selection.addLine(to: CGPoint(x: 10, y: 120)); selection.closeSubpath()
        let field = LiquifyField(gesture(.expand, points: [CGPoint(x: 64, y: 20)], selection: selection))
        let t: CGFloat = 0.371234, u = 1 - t
        let boundary = CGPoint(x: 10 + 108 * t, y: 20 * (u * u + t * t) - 40 * u * t)
        let inside = CGPoint(x: boundary.x, y: boundary.y + 0.000001)
        let outside = CGPoint(x: boundary.x, y: boundary.y - 0.000001)
        XCTAssertTrue(selection.contains(inside, using: VectorCanvas.lassoFillRule), "PREMISE: true curved interior")
        XCTAssertFalse(selection.contains(outside, using: VectorCanvas.lassoFillRule), "PREMISE: true curved exterior")
        let moved = field.map(inside), still = field.map(outside)
        XCTAssertTrue(selection.contains(moved, using: VectorCanvas.lassoFillRule), "the chord approximation cannot let ink escape the real selected region")
        XCTAssertLessThan(hypot(moved.x - still.x, moved.y - still.y), 0.0001, "movement must vanish continuously at the true curve")
    }

    func testFlattenerReportsCertifiedErrorsOnlyOnTheirOwnCurvedEdges() throws {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 10, y: 20))
        path.addQuadCurve(to: CGPoint(x: 118, y: 20), control: CGPoint(x: 64, y: -20))
        path.addLine(to: CGPoint(x: 118, y: 120))
        var edges: [(CGPoint, CGPoint, CGFloat)] = []
        XCTAssertNotNil(StrokeGeometry.flattened(path, closeSubpaths: true) { edges.append(($0, $1, $2)) })
        XCTAssertEqual(edges.count, 66, "the existing64 chord cap plus the straight and implicit closing edges")
        XCTAssertEqual(edges[0].2, 160 / (8 * 64 * 64), accuracy: 0.0000001, "the quadratic's constant second derivative gives its analytic error bound")
        XCTAssertEqual(edges[64].2, 0, "a distant straight edge must not inherit a curve's taper loss")
        XCTAssertEqual(edges[65].2, 0)
        for index in 0..<64 {
            let t = (CGFloat(index) + 0.5) / 64, u = 1 - t
            let exact = CGPoint(x: 10 + 108 * t, y: 20 * (u * u + t * t) - 40 * u * t)
            let actual = sqrt(StrokeGeometry.distanceSquared(from: exact, toSegment: edges[index].0, edges[index].1))
            XCTAssertLessThanOrEqual(actual, edges[index].2 + 0.0000001, "the emitted bound must cover the real curve, including between chord endpoints")
        }

        // Tiny and fractional curves keep the same chord floor, rounding and cap.
        for (length, expected) in [(CGFloat(0.2), 4), (4.2, 5), (63.2, 64), (80, 64)] {
            let curve = CGMutablePath()
            let end = CGPoint(x: length, y: 0)
            curve.move(to: .zero)
            curve.addQuadCurve(to: end, control: CGPoint(x: length / 2, y: 0))
            let flat = try XCTUnwrap(StrokeGeometry.flattened(curve))
            var points: [CGPoint] = []
            flat.applyWithBlock { element in
                if element.pointee.type == .moveToPoint || element.pointee.type == .addLineToPoint {
                    points.append(element.pointee.points[0])
                }
            }
            XCTAssertEqual(points.count, expected + 1, "One move plus the documented bounded chord count")
            XCTAssertEqual(points.last, curve.currentPoint, "Flattening preserves the ordinary curve endpoint")
        }
    }

    func testCurvedSelectionRasterPictureMovesInsideAndLeavesTransparentExteriorExact() throws {
        let side = 128, selection = CGMutablePath()
        selection.move(to: CGPoint(x: 12, y: 38))
        selection.addQuadCurve(to: CGPoint(x: 116, y: 38), control: CGPoint(x: 64, y: -8))
        selection.addLine(to: CGPoint(x: 116, y: 116)); selection.addLine(to: CGPoint(x: 12, y: 116)); selection.closeSubpath()
        var source = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side { for x in 0..<side where selection.contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5), using: VectorCanvas.lassoFillRule) {
            let i = (y * side + x) * 4
            source[i] = (x + y) / 6 % 2 == 0 ? 220 : 25; source[i + 1] = 100; source[i + 3] = 255
        } }
        func attach(_ bytes: [UInt8], _ name: String) throws {
            let image = try XCTUnwrap(CoreGraphicsCompositor.makeImage(fromPremultiplied: bytes, width: side, height: side))
            let attachment = XCTAttachment(image: UIImage(cgImage: image)); attachment.name = name
            attachment.lifetime = .keepAlways; add(attachment)
        }
        try attach(source, "liquify-curved-selection-source")
        for (name, brush) in [("hard", TestBrushes.hardRound), ("pattern", BrushLibrary.streaky)] {
            let field = LiquifyField(gesture(.expand, brush: brush, points: [CGPoint(x: 64, y: 48)], selection: selection))
            let full = CGRect(x: 0, y: 0, width: side, height: side)
            let map = try XCTUnwrap(LiquifyDabs.makeMap(for: field, in: .identity))
            let gpu = try XCTUnwrap(LiquifyDabs.picture(source, sourceRect: full, through: map, field: field,
                                                        space: .identity, destination: full))
            let cpu = try XCTUnwrap(LiquifyDabs.referencePicture(source, sourceRect: full, field: field,
                                                                  space: .identity, destination: full))
            for (path, result) in [("gpu", gpu), ("cpu", cpu)] {
            var changed = 0, leaked = 0
            for y in 0..<side { for x in 0..<side {
                let i = (y * side + x) * 4
                if selection.contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5), using: VectorCanvas.lassoFillRule) {
                    if result[i] != source[i] { changed += 1 }
                } else if Array(result[i..<i + 4]) != Array(source[i..<i + 4]) { leaked += 1 }
            } }
            print("LIQUIFY CURVED SELECTION \(name) \(path) changed=\(changed) exteriorChanged=\(leaked)")
            XCTAssertGreaterThan(changed, 50, "\(path): the opaque parts of either native tip must reshape many selected pixels")
            XCTAssertEqual(leaked, 0, "\(path): all exterior pixels, including transparent ones, retain their exact bytes")
            try attach(result, "liquify-curved-selection-\(name)-\(path)")
            }
        }
    }

    func testSparseLineMovesOnlyItsOwnPointsAndDistantStrokeStaysByteIdentical() throws {
        let line = stroke([CGPoint(x: 20, y: 64), CGPoint(x: 120, y: 64)])
        let distant = stroke([CGPoint(x: 20, y: 200), CGPoint(x: 120, y: 200)])
        let field = LiquifyField(gesture(points: [CGPoint(x: 30, y: 64), CGPoint(x: 30, y: 94)]))
        let result = VectorWarp.mapping([.stroke(line), .stroke(distant)], through: field)
        guard case .stroke(let bent) = result[0], case .stroke(let unchanged) = result[1] else { return XCTFail("stroke kinds must remain vector strokes") }
        XCTAssertEqual(bent.samples.count, line.samples.count, "Liquify moves existing points only and never adds one (owner, Dec 4)")
        XCTAssertGreaterThan(bent.samples.positions[0].y, 67, "the point under the brush moves with it")
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(unchanged), try encoder.encode(distant), "distant geometry and brush phase must remain identical")
    }

    private func rendered(_ stroke: VectorStroke, size: CGSize = CGSize(width: 192, height: 160)) throws -> [UInt8] {
        let image = try XCTUnwrap(VectorCanvas(size: size, elements: [.stroke(stroke)]).render())
        return try XCTUnwrap(CanvasFixture.rgbaBytes(XCTUnwrap(image.cgImage)))
    }

    func testWideTexturedAndScatteredInkUsesTheNormalBrushAtItsNewPoints() throws {
        var grained = BrushLibrary.streaky
        grained.texture = BrushTextureSettings(mask: .builtIn(.paperGrain), tileSize: 37, depth: 0.8)
        var scattered = TestBrushes.hardRound
        scattered.dab.scatterAcross = 0.6; scattered.dab.scatterAlong = 0.4
        let field = LiquifyField(gesture(points: [CGPoint(x: 70, y: 72), CGPoint(x: 104, y: 104)]))
        for brush in [TestBrushes.hardRound, grained, scattered] {
            let original = VectorStroke(brush: brush, color: black, size: 44, opacity: 0.63,
                samples: StrokeSamples(points: dense(CGPoint(x: 20, y: 72), CGPoint(x: 150, y: 72))), seed: 91)
            let moved = try XCTUnwrap(VectorWarp.mapping([.stroke(original)], through: field).first?.stroke)
            XCTAssertNotEqual(moved.samples, original.samples)
            XCTAssertEqual(moved.brush, original.brush)
            XCTAssertEqual(moved.size, original.size)
            XCTAssertEqual(moved.opacity, original.opacity)
            XCTAssertEqual(moved.seed, original.seed)
            XCTAssertNil(moved.placement, "point editing must not create a target-ink transform")
            XCTAssertNil(moved.restWalk)
            let ordinary = VectorStroke(brush: brush, color: original.color, size: original.size,
                opacity: original.opacity, samples: moved.samples, seed: original.seed)
            XCTAssertEqual(try rendered(moved), try rendered(ordinary),
                "Liquify must draw exactly like ordinary ink authored along those new points")
        }
    }

    func testLiquifiedCutPieceUpdatesItsAncestorAndRendersAsOrdinaryInk() throws {
        let parent = VectorStroke(brush: BrushLibrary.streaky, color: black, size: 20, opacity: 0.8,
            samples: StrokeSamples(points: dense(CGPoint(x: 12, y: 72), CGPoint(x: 180, y: 72))), seed: 19)
        let canvas = VectorCanvas(size: CGSize(width: 192, height: 160), elements: [.stroke(parent)])
        XCTAssertTrue(canvas.erase(alongPath: StrokeSamples(points: [CGPoint(x: 155, y: 72)]),
            brush: TestBrushes.hardRound, size: 12, mode: .cutPoints, seed: 0))
        let piece = try XCTUnwrap(canvas.elements.compactMap(\.stroke).first { $0.samples.positions.contains { $0.x < 40 } })
        let field = LiquifyField(gesture(points: [CGPoint(x: 70, y: 72), CGPoint(x: 70, y: 104)]))
        let moved = try XCTUnwrap(VectorWarp.mapping([.stroke(piece)], through: field).first?.stroke)
        XCTAssertNotEqual(moved.lattice?.samples, piece.lattice?.samples,
            "a cut piece is drawn from its ancestor, which must follow its edited points")
        XCTAssertNil(moved.placement)
        let ordinary = VectorStroke(brush: moved.brush, color: moved.color, size: moved.size,
            opacity: moved.opacity, samples: moved.samples, lattice: moved.lattice, seed: moved.seed)
        XCTAssertEqual(try rendered(moved), try rendered(ordinary))
        let restored = try JSONDecoder().decode(VectorStroke.self, from: JSONEncoder().encode(moved))
        let ordinaryForCodec = VectorStroke(id: moved.id, brush: moved.brush, color: moved.color,
            size: moved.size, opacity: moved.opacity, samples: moved.samples, precise: moved.precise,
            composite: moved.composite, lattice: moved.lattice, seed: moved.seed)
        // Float32 coordinates can be quantized on first save; use an ordinary stroke
        // through the same codec as the exact reference for reopened ink.
        let ordinaryReopened = try JSONDecoder().decode(VectorStroke.self,
            from: JSONEncoder().encode(ordinaryForCodec))
        XCTAssertTrue(restored.samples == ordinaryReopened.samples,
                      "the moved centreline must match an independent precise codec round trip")
        XCTAssertTrue(restored.lattice == ordinaryReopened.lattice,
                      "the moved parent dab walk must match an independent precise codec round trip")
        XCTAssertEqual(restored.seed, moved.seed, "the parent dab random field must survive save")
        XCTAssertEqual(restored.precise, ordinaryReopened.precise)
        XCTAssertEqual(restored.lattice?.precise, ordinaryReopened.lattice?.precise)
        XCTAssertEqual(restored.lattice?.parameters, ordinaryReopened.lattice?.parameters)
        XCTAssertTrue(try rendered(restored) == rendered(ordinaryReopened),
                      "a reopened cut piece renders like an independently saved ordinary stroke")
    }

    func testPointEditKeepsAnExistingProjectivePlacementAndRefreshesItsBakedSource() throws {
        let original = stroke([CGPoint(x: 20, y: 64), CGPoint(x: 120, y: 64)])
        let map = PoseMap(Homography(a: 1, b: 0, c: 0, d: 0, e: 1, f: 0, g: 0.001, h: 0, i: 1))
        let baked = try XCTUnwrap(VectorCanvas.baking(.stroke(original), through: map)?.stroke)
        guard case .retained? = baked.placement?.source else { return XCTFail("PREMISE: exact bake retains its original walk") }
        let field = LiquifyField(gesture(points: [CGPoint(x: 64, y: 64), CGPoint(x: 64, y: 94)]))
        let moved = try XCTUnwrap(VectorWarp.mapping([.stroke(baked)], through: field).first?.stroke)
        XCTAssertEqual(moved.placement?.map, baked.placement?.map, "Liquify introduces no new projective map")
        XCTAssertEqual(moved.placement?.restSize, baked.placement?.restSize)
        guard case .derived? = moved.placement?.source else { return XCTFail("the old retained geometry must not hide the new point positions") }
        XCTAssertNotEqual(moved.effectiveWalk?.samples, baked.effectiveWalk?.samples)
        let restored = try JSONDecoder().decode(VectorStroke.self, from: JSONEncoder().encode(moved))
        XCTAssertEqual(try rendered(restored), try rendered(moved))
    }

    func testNonlinearMappingCarriesEverySensorAndParentDabWalk() {
        let samples = StrokeSamples([
            VectorSample(x: 20, y: 64, pressure: 0.2, deltaTime: 0, tiltAltitude: 0.4, tiltAzimuth: 0.2),
            VectorSample(x: 120, y: 64, pressure: 0.8, deltaTime: 0.1, tiltAltitude: 1.1, tiltAzimuth: 1.4)
        ], channels: .captured)
        var ink = stroke(samples.positions)
        ink.samples = samples
        ink.lattice = DabLattice(samples: samples, parameters: [0, 1])
        let field = LiquifyField(gesture(points: [CGPoint(x: 64, y: 64), CGPoint(x: 64, y: 94)]))
        let moved = VectorGeometryMap.stroke(ink, densify: true) { $0.map(field.map) }
        XCTAssertEqual(moved.samples.channels, samples.channels)
        XCTAssertEqual(moved.samples.map(\.deltaTime).reduce(0, +), 0.1, accuracy: 0.00001)
        XCTAssertEqual(moved.samples.first?.pressure, 0.2)
        XCTAssertEqual(moved.samples.last?.tiltAltitude, 1.1)
        XCTAssertEqual(moved.lattice?.samples, moved.samples, "split strokes must move their parent walk together with the spine")
    }

    func testFaintNonlinearMovementAndParentWalkSurviveFirstSave() throws {
        var ink = stroke([CGPoint(x: 64, y: 64), CGPoint(x: 80, y: 64)])
        ink.lattice = DabLattice(samples: ink.samples, parameters: [0, 1])
        let distant = stroke([CGPoint(x: 64, y: 200), CGPoint(x: 80, y: 200)])
        let field = LiquifyField(gesture(power: 0.002))
        let result = VectorWarp.mapping([.stroke(ink), .stroke(distant)], through: field)
        guard case .stroke(let moved) = result[0], case .stroke(let untouched) = result[1] else { return XCTFail("expected strokes") }
        let shift = moved.samples.positions[0].x - ink.samples.positions[0].x
        XCTAssertGreaterThan(shift, 0)
        XCTAssertLessThan(shift, 0.125, "the fixture must expose ordinary quarter-point rounding")
        XCTAssertTrue(moved.precise)
        XCTAssertEqual(moved.lattice?.precise, true, "the spine and parent must use the same storage precision")
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let reopened = try JSONDecoder().decode(VectorStroke.self, from: encoder.encode(moved))
        XCTAssertEqual(reopened.samples.positions[0].x, moved.samples.positions[0].x, accuracy: 0.0001)
        XCTAssertEqual(reopened.lattice!.samples.positions[0].x, moved.lattice!.samples.positions[0].x, accuracy: 0.0001)
        XCTAssertFalse(untouched.precise)
        XCTAssertEqual(try encoder.encode(untouched), try encoder.encode(distant), "unreached ink retains its original storage")
    }

    func testTappedSetDoesNotMoveAnUntappedOverlappingStroke() {
        let a = stroke([CGPoint(x: 40, y: 64), CGPoint(x: 90, y: 64)])
        let b = stroke([CGPoint(x: 40, y: 64), CGPoint(x: 90, y: 64)])
        let field = LiquifyField(gesture(points: [CGPoint(x: 64, y: 64), CGPoint(x: 64, y: 94)]))
        let moved = VectorWarp.mapping([.stroke(a), .stroke(b)], through: field, selectedIDs: [a.id])
        guard case .stroke(let first) = moved[0], case .stroke(let second) = moved[1] else { return XCTFail("expected two strokes") }
        XCTAssertNotEqual(first.samples, a.samples)
        XCTAssertEqual(second.samples, b.samples)
    }

    func testBrushNearAStrokeBoundingBoxDoesNotRewriteUnreachedGeometry() throws {
        let corner = stroke([CGPoint(x: 20, y: 20), CGPoint(x: 20, y: 120), CGPoint(x: 120, y: 120)])
        let field = LiquifyField(gesture(.expand, points: [CGPoint(x: 100, y: 30)]))
        guard case .stroke(let unchanged) = VectorWarp.mapping([.stroke(corner)], through: field)[0] else { return XCTFail("expected ink") }
        XCTAssertEqual(unchanged.samples, corner.samples, "a bounding rectangle is not proof that the brush reached the ink")
    }

    func testPosedInkIsMovedWhereTheArtistSeesItAndStoredBackAtRest() throws {
        let ink = stroke([CGPoint(x: 20, y: 24), CGPoint(x: 80, y: 24)])
        let pose = PoseMap(CGAffineTransform(translationX: 20, y: 40))
        let field = LiquifyField(gesture(points: [CGPoint(x: 64, y: 64), CGPoint(x: 64, y: 94)]))
        guard case .stroke(let changed) = VectorWarp.mapping([.stroke(ink)], through: field, poses: [ink.id: pose])[0] else { return XCTFail("expected ink") }
        XCTAssertGreaterThan(changed.samples.positions.map(\.y).max() ?? 0, 27, "the displayed y64 line must move even though its rest line is at y24")
        XCTAssertLessThan(changed.samples.positions.map(\.y).max() ?? 100, 55, "the displayed pose must not be baked into stored geometry")
    }

    func testCompactSweepCostsGeometryRatherThanCanvasArea() throws {
        let sweep = gesture(points: [CGPoint(x: 0, y: 100), CGPoint(x: 4096, y: 100)])
        let field = LiquifyField(sweep)
        XCTAssertLessThan(try JSONEncoder().encode(sweep).count, 16000, "a 4096-point sweep must save a compact field definition")
        XCTAssertLessThan(field.retainedByteCount, 2 * 1024 * 1024, "a broad 4096-point sweep must never retain a canvas displacement grid")
    }

    func testComplete4096RowSweepHasAnExplicitActiveFieldBudget() throws {
        let points = (0..<42).flatMap { row -> [CGPoint] in
            let y = CGFloat(row * 100)
            return row.isMultiple(of: 2) ? [CGPoint(x: 0, y: y), CGPoint(x: 4096, y: y)] :
                [CGPoint(x: 4096, y: y), CGPoint(x: 0, y: y)]
        }
        let sweep = gesture(points: points), field = LiquifyField(sweep)
        let saved = try JSONEncoder().encode(sweep).count
        print("LIQUIFY ROW SWEEP dabs=\(field.steps.count) retained=\(field.retainedByteCount) saved=\(saved) hundredFields=\(field.retainedByteCount * 100)")
        XCTAssertLessThan(saved, 16000, "a complete canvas sweep persists sensor geometry, never a dense field")
        XCTAssertLessThan(field.retainedByteCount, 8 * 1024 * 1024, "one actively evaluated full-canvas field has a fixed working budget")
    }

    func testBrushBetweenTwoDistantPointsLeavesTheLineExactlyAsItWas() throws {
        let line = stroke([CGPoint(x: -5000, y: 64), CGPoint(x: 5000, y: 64)])
        let field = LiquifyField(gesture(points: [CGPoint(x: 64, y: 64), CGPoint(x: 64, y: 94)]))
        guard case .stroke(let kept) = VectorWarp.mapping([.stroke(line)], through: field)[0] else { return XCTFail("expected ink") }
        XCTAssertEqual(kept.samples, line.samples, "Liquify adds no points, so a line with none under the brush keeps its shape (owner, Dec 4)")
    }

    func testSubdivisionConservesMultipleSegmentTimeIntervals() {
        let original = StrokeSamples([VectorSample(x: 0, y: 0, deltaTime: 0),
                                     VectorSample(x: 20, y: 0, deltaTime: 0.02),
                                     VectorSample(x: 40, y: 0, deltaTime: 0.03)], channels: .captured)
        let divided = StrokeGeometry.subdivision(original, maxSpacing: 1, region: CGRect(x: 5, y: -2, width: 30, height: 4))
        XCTAssertEqual(divided.samples.map(\.deltaTime).reduce(0, +), 0.05, accuracy: 0.000001,
                       "each source interval is divided once, never subtracted from the next segment")
    }

    func testReplacementWindowContainsHardTipMovementAtTheEdge() {
        let field = LiquifyField(gesture(.expand, points: [CGPoint(x: 64, y: 64)]))
        let original = CGPoint(x: 113.5, y: 64)
        let moved = field.map(original)
        XCTAssertGreaterThan(moved.x, original.x, "a hard tip moves ink near its continuously faded edge")
        XCTAssertTrue(field.bounds.contains(original) && field.bounds.contains(moved),
                      "preview and commit must replace both original and moved ink")
    }

    func testLocalFillMovementPreservesDistantBezierCommandsExactly() throws {
        let path = CGMutablePath()
        path.addRect(CGRect(x: 20, y: 64, width: 100, height: 25))
        path.addEllipse(in: CGRect(x: 500, y: 500, width: 180, height: 120))
        let fill = VectorFillElement(path: path, color: black)
        let field = LiquifyField(gesture(points: [CGPoint(x: 64, y: 64), CGPoint(x: 64, y: 94)]))
        guard case .fill(let changed) = VectorWarp.mapping([.fill(fill)], through: field)[0] else { return XCTFail("expected fill") }
        XCTAssertNotEqual(changed.pathData, fill.pathData, "the local rectangular edge must move")
        func distantCommands(_ path: CGPath) -> ([Int], [CGPoint]) {
            var types: [Int] = [], points: [CGPoint] = [], distant = false
            path.applyWithBlock { raw in
                let item = raw.pointee
                if item.type == .moveToPoint { distant = item.points[0].x > 400 }
                if distant {
                    types.append(Int(item.type.rawValue))
                    for i in 0..<VectorGeometryMap.pointCount(of: item.type) { points.append(item.points[i]) }
                }
            }
            return (types, points)
        }
        let original = distantCommands(try XCTUnwrap(fill.cgPath)), result = distantCommands(try XCTUnwrap(changed.cgPath))
        XCTAssertEqual(result.0, original.0, "distant Beziers must remain curve commands, not flattened lines")
        XCTAssertEqual(result.1, original.1, "every distant control point must stay exact")
    }

    func testUnreachedCurveControlsStayExactWhenAnotherFillComponentMoves() throws {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 20, y: 200))
        path.addCurve(to: CGPoint(x: 108, y: 200), control1: CGPoint(x: 64, y: 100), control2: CGPoint(x: 64, y: 100))
        path.closeSubpath()
        path.addRect(CGRect(x: 60, y: 96, width: 8, height: 10))
        let fill = VectorFillElement(path: path, color: black)
        var brushGesture = gesture(points: [CGPoint(x: 64, y: 100), CGPoint(x: 64, y: 108)])
        brushGesture.size = 12
        let field = LiquifyField(brushGesture)
        guard case .fill(let changed) = VectorWarp.mapping([.fill(fill)], through: field)[0] else { return XCTFail("expected fill") }
        XCTAssertNotEqual(changed.pathData, fill.pathData, "the small rectangular component must reshape")
        func firstCurve(_ path: CGPath) -> [CGPoint] {
            var points: [CGPoint] = []
            path.applyWithBlock { raw in
                if raw.pointee.type == .addCurveToPoint && points.isEmpty { points = (0..<3).map { raw.pointee.points[$0] } }
            }
            return points
        }
        XCTAssertEqual(firstCurve(try XCTUnwrap(changed.cgPath)), firstCurve(try XCTUnwrap(fill.cgPath)),
            "control points in the brush cannot bend an actual curve that never enters it")
    }

    func testRepeatedStrongPatternedGesturesStayInsideTheirSelection() {
        let selection = CGPath(rect: CGRect(x: 48, y: 35, width: 44, height: 65), transform: nil)
        let fields = [LiquifyMode.push, .expand, .twirl].map {
            LiquifyField(gesture($0, brush: BrushLibrary.streaky, points: [CGPoint(x: 50, y: 64), CGPoint(x: 86, y: 64)], selection: selection))
        }
        for y in stride(from: CGFloat(34.5), through: 100.5, by: 3) {
            for x in stride(from: CGFloat(47.5), through: 92.5, by: 3) {
                let original = CGPoint(x: x, y: y)
                let shown = fields.reduce(original) { $1.map($0) }
                if !selection.contains(original) { XCTAssertEqual(shown, original, "outside pixels remain exact") }
                else { XCTAssertTrue(selection.contains(shown), "movement cannot leak through the selected edge") }
            }
        }
    }

    /// **The lift is the reference picture, a tile at a time** (LIQUIFY.md §8 L4). On a canvas wider than two map tiles,
    /// a gesture that carries ink across tile edges comes out of the tiled lift — CPU and GPU — as the whole-picture
    /// reference over the whole canvas (a tile reads its source from under other tiles, so none is written before all
    /// are made); a lift stops at the checkpoint between tiles; it is made on a nearly full device (TODO 13); and a
    /// gesture over nothing but transparent pixels moves none.
    func testTheTiledLiftIsTheReferencePictureAcrossTileEdges() throws {
        let width = 1300, height = 420
        let size = CGSize(width: width, height: height)
        let image = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { ctx in
            for y in stride(from: 0, to: height, by: 6) {
                for x in stride(from: 0, to: width, by: 6) {
                    UIColor(red: CGFloat((x * 7 + y) % 255) / 255,
                            green: CGFloat((x + y * 3) % 255) / 255, blue: 0.7, alpha: 1).setFill()
                    ctx.fill(CGRect(x: x, y: y, width: 6, height: 6))
                }
            }
        }
        let snapshot = try XCTUnwrap(CelPixelSnapshot(capturing: nil, baked: image, size: size))
        let source = try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(try XCTUnwrap(image.cgImage), width: width, height: height))
        let canvas = CGRect(origin: .zero, size: size)
        func bytes(_ picture: RasterSource) throws -> [UInt8] {
            try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(try XCTUnwrap(picture.resolveImage().get().cgImage),
                                                                    width: width, height: height))
        }
        defer { MemoryBudget.shared.availableOverrideBytes = nil }
        for mode in LiquifyMode.allCases where OracleSweep.includes(debug: mode == .twirl) {
            let points = mode == .push ? dense(CGPoint(x: 250, y: 200), CGPoint(x: 950, y: 230), every: 8)
                                       : dense(CGPoint(x: 300, y: 210), CGPoint(x: 900, y: 210), every: 10)
            let field = LiquifyField(gesture(mode, points: points))
            let map = try XCTUnwrap(LiquifyDabs.makeMap(for: field, in: .identity))
            XCTAssertGreaterThan(map.rect.width, CGFloat(WarpMap.tileSide), "PREMISE: \(mode) spans more than one map tile")
            let expected = try XCTUnwrap(LiquifyDabs.referencePicture(source, sourceRect: canvas, field: field,
                                                                       space: .identity, destination: canvas))
            XCTAssertNotEqual(expected, source, "PREMISE: \(mode) moves pixels")
            // The CPU producer is slow in Debug: the grab and one velocity mode are enough to pin the tiling.
            if mode == .push || mode == .twirl {
                guard case .moved(_, let cpu?) = snapshot.liquified(by: field, engine: nil) else { return XCTFail("\(mode): CPU lift moved") }
                XCTAssertEqual(try bytes(cpu), expected, "\(mode): the CPU lift is the whole-picture reference, tile by tile")
            }
            // On the GPU, tile by tile, it is the GPU's whole picture through the same map producer, exactly; against
            // the double-precision reference it differs only where a hard grab squeezes a band of source into a texel
            // (LIQUIFY.md §8.1: a point sample of an aliased band), so few texels and never the picture.
            guard case .moved(_, let gpu?) = snapshot.liquified(by: field) else { return XCTFail("\(mode): GPU lift moved") }
            let gpuBytes = try bytes(gpu)
            let whole = try XCTUnwrap(LiquifyDabs.makeMap(for: field, in: .identity))
            let wholeGPU = try XCTUnwrap(LiquifyDabs.picture(source, sourceRect: canvas, through: whole, field: field,
                                                             space: .identity, destination: canvas))
            XCTAssertEqual(gpuBytes, wholeGPU, "\(mode): the GPU lift, tile by tile, is the GPU's whole picture")
            let off = stride(from: 0, to: gpuBytes.count, by: 4).filter { k in
                (0..<4).contains { abs(Int(gpuBytes[k + $0]) - Int(expected[k + $0])) > 2 }
            }.count
            print("LIQUIFY TILED LIFT \(mode) mapTiles=\(whole.tiles.count) gpuTexelsOffReferenceBy>2=\(off) of \(width * height)")
            XCTAssertLessThan(off, width * height / 1000, "\(mode): the GPU lift agrees with the reference but at squeezed texels")
            var checks = 0
            guard case .cancelled = snapshot.liquified(by: field, isCancelled: { checks += 1; return checks > 2 }) else {
                return XCTFail("\(mode): a lift made stale between tiles stops there")
            }
            XCTAssertEqual(checks, 3, "\(mode): checked before the tiles, then between them, and stopped at the second tile")
            // An answer is never refused for memory (TODO 13, owner Dec 2): with one byte left it is still made.
            MemoryBudget.shared.availableOverrideBytes = 1
            guard case .moved(_, let nearlyFull?) = snapshot.liquified(by: field) else { return XCTFail("\(mode): made on a nearly full device") }
            XCTAssertEqual(try bytes(nearlyFull), gpuBytes)
            MemoryBudget.shared.availableOverrideBytes = nil
        }
        let clear = try XCTUnwrap(CelPixelSnapshot(capturing: nil, baked: UIGraphicsImageRenderer(size: size,
            format: PixelOps.transparentFormat()).image { _ in }, size: size))
        guard case .unchanged = clear.liquified(by: LiquifyField(gesture(.push))) else {
            return XCTFail("a gesture over transparent pixels moves none")
        }
    }

    func testLiquifyProfileIsIndependentAndRestoresWithTheScene() throws {
        var tools = SceneTools()
        tools.profiles.brush.size = 41; tools.profiles.brush.opacity = 0.8
        tools.profiles.eraser.size = 62; tools.profiles.eraser.opacity = 0.4
        let brush = tools.profiles.brush, eraser = tools.profiles.eraser
        tools.tool = .liquify; tools.liquifyMode = .twirl
        tools.profiles.liquify.size = 88; tools.profiles.liquify.opacity = 0.23
        let decoded = try JSONDecoder().decode(SceneTools.self, from: JSONEncoder().encode(tools))
        XCTAssertEqual(decoded.profiles.brush, brush)
        XCTAssertEqual(decoded.profiles.eraser, eraser)
        XCTAssertEqual(decoded, tools, "the selected tool, mode, size and power are per-scene settings")
    }

    // MARK: The lifecycle (LIQUIFY.md §5, L3): live ticks on their lane, the lift on its own, nothing resolved on main

    /// Waits on the main run loop until no Liquify stroke is held — its lift landed or was dropped.
    private func waitForLift(_ manager: CanvasManager) {
        let landed = NSPredicate { _, _ in manager.heldLiquify == nil }
        wait(for: [XCTNSPredicateExpectation(predicate: landed, object: nil)], timeout: 20)
    }

    /// Feeds `points` through the brush walk into `session`, as the stroke view does a sample at a time, and holds.
    private func drag(_ session: inout LiquifySession, _ manager: CanvasManager, through points: [CGPoint],
                      walk: inout BrushStamper.LiveWalk) {
        let collector = BrushStamper.CollectingDabTarget(tracksSites: true)
        for point in points {
            let sample = VectorSample(point: point)
            session.samples.append(sample)
            walk.stamp(to: sample, into: collector, brush: session.gesture.brush, color: .white, brushSize: session.gesture.size)
            session.include(collector.drain())
            manager.holdLiquify(&session)
        }
    }

    /// A vector cel holding one line and a Liquify push across it, held. With `gated`, the lift's lane is blocked
    /// until `gate` is signalled; `prior` puts one undoable step in the history first.
    @MainActor
    private func heldGesture(gated: Bool, prior: Bool = false) throws
        -> (manager: CanvasManager, canvas: VectorCanvas, ink: VectorStroke, session: LiquifySession, gate: DispatchSemaphore) {
        let manager = CanvasFixture.manager(); manager.addVectorLayer()
        let layer = manager.layers[1], canvas = try XCTUnwrap(layer.cels[0].vector)
        let ink = stroke([CGPoint(x: 10, y: 24), CGPoint(x: 50, y: 24)])
        canvas.addStroke(ink)
        manager.history.removeAll()
        if prior { manager.addVectorLayer() }
        let gate = DispatchSemaphore(value: 0)
        if gated {
            let queue = DispatchQueue(label: "LiquifyLogicTests.lift")
            manager.liquifyLift = LatestWins(queue: queue)
            queue.async { gate.wait() }
            addTeardownBlock { gate.signal() }
        }
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 50, opacity: 1)
        var session = try XCTUnwrap(manager.beginLiquify(layerID: layer.id, profile: profile, size: 50, seed: 7))
        session.samples = StrokeSamples([VectorSample(x: 32, y: 24), VectorSample(x: 32, y: 48)], channels: .pressureOnly)
        session.window = CGRect(x: 0, y: 0, width: 64, height: 64)
        manager.holdLiquify(&session)
        return (manager, canvas, ink, session, gate)
    }

    @MainActor
    func testTheLiftIsComputedOffMainAndLandsAsExactlyOneUndoStep() throws {
        let (manager, canvas, ink, session, gate) = try heldGesture(gated: true)
        XCTAssertEqual(canvas.elements.first?.stroke?.samples, ink.samples, "a held stroke must not write the cel")
        manager.commitLiquify(session)
        XCTAssertEqual(manager.heldLiquify?.lifting, true, "the lift is computing")
        XCTAssertEqual(canvas.elements.first?.stroke?.samples, ink.samples,
                       "main never computes the lift: the cel is untouched while its lane is blocked")
        XCTAssertTrue(manager.history.undoStack.isEmpty)
        gate.signal()
        waitForLift(manager)
        let changed = try XCTUnwrap(canvas.elements.first?.stroke?.samples)
        XCTAssertNotEqual(changed, ink.samples)
        XCTAssertEqual(manager.history.undo(), .liquify)
        XCTAssertEqual(canvas.elements.first?.stroke?.samples, ink.samples)
        XCTAssertNil(manager.history.undo(), "the whole stroke must be one undo step")
        XCTAssertEqual(manager.history.redo(), .liquify)
        XCTAssertEqual(canvas.elements.first?.stroke?.samples, changed)
    }

    @MainActor
    func testUndoDuringTheLiftTakesTheStrokeBackAndItsLateAnswerCannotLand() throws {
        let (manager, canvas, ink, session, gate) = try heldGesture(gated: true, prior: true)
        XCTAssertEqual(manager.history.undoStack.count, 1, "PREMISE: one step before the stroke")
        let layers = manager.layers.count
        manager.commitLiquify(session)
        manager.undo()
        XCTAssertNil(manager.heldLiquify, "Undo takes the lifting stroke back")
        XCTAssertEqual(manager.layers.count, layers, "and the press is spent: the step before the stroke stays")
        XCTAssertEqual(manager.history.undoStack.count, 1)
        gate.signal()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(canvas.elements.first?.stroke?.samples, ink.samples, "the late lift cannot resurrect the stroke")
        XCTAssertEqual(manager.history.undoStack.count, 1)
    }

    /// **A second Liquify during the lift is admitted and reads the landed ink** (owner, Dec 7, LIQUIFY.md §8.4); any
    /// other edit is still refused out loud, and the lift lands either way.
    @MainActor
    func testAnotherEditDuringTheLiftIsRefusedOutLoudAndTheLiftStillLands() throws {
        let (manager, canvas, ink, session, gate) = try heldGesture(gated: true)
        manager.commitLiquify(session)
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 50, opacity: 1)
        manager.notice = nil
        let next = try XCTUnwrap(manager.beginLiquify(layerID: session.layerID, profile: profile, size: 50, seed: 8),
                                 "a second Liquify starts at once")
        XCTAssertNil(next.source, "a new stroke never reads a cel whose lift has not landed")
        XCTAssertNil(manager.notice)
        XCTAssertFalse(manager.beginCanvasEdit())
        XCTAssertEqual(manager.notice?.code, "drawingSourceUnavailable", "any other edit's refusal is said")
        XCTAssertEqual(manager.heldLiquify?.lifting, true, "a refused edit leaves the lift alone")
        gate.signal()
        let bound = NSPredicate { _, _ in manager.waitingLiquifies[next.gesture.id]?.source != nil }
        wait(for: [XCTNSPredicateExpectation(predicate: bound, object: nil)], timeout: 20)
        XCTAssertEqual(manager.history.undoStack.count, 1, "the lift landed")
        let source = try XCTUnwrap(manager.waitingLiquifies[next.gesture.id]?.source)
        XCTAssertNotEqual(source.elementsBefore.first?.stroke?.samples, ink.samples)
        XCTAssertEqual(source.elementsBefore.first?.stroke?.samples, canvas.elements.first?.stroke?.samples,
                       "the second Liquify starts from the landed ink")
        XCTAssertEqual(manager.heldLiquify?.gesture, next.gesture.id, "and holds the canvas now")
        manager.cancelLiquify(next)
        XCTAssertNil(manager.heldLiquify)
        XCTAssertFalse(manager.liquifyLiftPending)
    }

    @MainActor
    func testACelChangedUnderTheLiftDropsItRatherThanReplacingNewInk() throws {
        let (manager, canvas, ink, session, gate) = try heldGesture(gated: true)
        manager.commitLiquify(session)
        let fresh = stroke([CGPoint(x: 4, y: 4), CGPoint(x: 20, y: 4)])
        canvas.addStroke(fresh) // An external writer bypassing the edit boundary.
        gate.signal()
        waitForLift(manager)
        XCTAssertEqual(canvas.elements.map(\.id), [ink.id, fresh.id])
        XCTAssertEqual(canvas.elements.first?.stroke?.samples, ink.samples)
        XCTAssertTrue(manager.history.undoStack.isEmpty)
    }

    @MainActor
    func testASaveDuringTheLiftIsRefusedAndTheLandedInkIsWhatIsSaved() throws {
        let (manager, canvas, ink, session, gate) = try heldGesture(gated: true)
        manager.commitLiquify(session)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".paintproj")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(ProjectStore.save(manager, to: url), .refused, "a save never waits for the lift on main")
        gate.signal()
        waitForLift(manager)
        let saved = expectation(description: "saved after the lift landed")
        ProjectStore.save(manager, to: url) { _ in saved.fulfill() }
        wait(for: [saved], timeout: 30)
        let reopened = try XCTUnwrap(ProjectStore.load(from: url))
        let savedCanvas = try XCTUnwrap(reopened.layers.first { $0.id == session.layerID }?.cels.first { $0.id == session.celID }?.vector)
        let written = try XCTUnwrap(savedCanvas.elements.first?.stroke?.samples)
        XCTAssertNotEqual(written, ink.samples)
        let current = try XCTUnwrap(canvas.elements.first?.stroke?.samples)
        XCTAssertEqual(written.positions[0].x, current.positions[0].x, accuracy: 0.0001)
        XCTAssertEqual(written.positions[0].y, current.positions[0].y, accuracy: 0.0001)
    }

    /// **A save asked for during the lift runs once it lands, and carries every edit** — the app leaving the
    /// foreground mid-lift (`ContentView.saveIfNeeded` waits through `whenLiquifyEnds`, as here): nothing is written
    /// while the lift computes, then one save holds the edit made before the stroke and the stroke itself.
    @MainActor
    func testASaveAskedForDuringTheLiftRunsWhenItLandsAndCarriesEveryEdit() throws {
        let (manager, canvas, ink, session, gate) = try heldGesture(gated: true, prior: true)
        let layerCount = manager.layers.count
        manager.commitLiquify(session)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".paintproj")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = expectation(description: "the waiting save ran and landed")
        var started = false
        XCTAssertTrue(manager.whenLiquifyEnds {
            started = true
            XCTAssertNotEqual(ProjectStore.save(manager, to: url) { _ in saved.fulfill() }, .refused)
        }, "a stroke is held, so the save waits")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(started, "the save waits while the lift computes")
        gate.signal()
        wait(for: [saved], timeout: 30)
        XCTAssertNil(manager.heldLiquify)
        let reopened = try XCTUnwrap(ProjectStore.load(from: url))
        XCTAssertEqual(reopened.layers.count, layerCount, "the edit made before the stroke was saved")
        let savedCanvas = try XCTUnwrap(reopened.layers.first { $0.id == session.layerID }?.cels.first { $0.id == session.celID }?.vector)
        let written = try XCTUnwrap(savedCanvas.elements.first?.stroke?.samples)
        XCTAssertNotEqual(written, ink.samples, "the stroke itself was saved")
        let current = try XCTUnwrap(canvas.elements.first?.stroke?.samples)
        XCTAssertEqual(written.positions.count, current.positions.count)
        for (w, c) in zip(written.positions, current.positions) {
            XCTAssertEqual(w.x, c.x, accuracy: 0.0001); XCTAssertEqual(w.y, c.y, accuracy: 0.0001)
        }
        XCTAssertFalse(manager.whenLiquifyEnds { XCTFail("nothing is held, so nothing waits") })
    }

    /// …and a stroke taken back by Undo during its lift still lets the waiting save run.
    @MainActor
    func testASaveWaitingOnALiftTakenBackStillRuns() throws {
        let (manager, _, _, session, _) = try heldGesture(gated: true)
        manager.commitLiquify(session)
        let ran = expectation(description: "the waiting save ran")
        XCTAssertTrue(manager.whenLiquifyEnds { ran.fulfill() })
        manager.undo()
        wait(for: [ran], timeout: 5)
    }

    /// The live lane: ticks offered while one is in flight are coalesced into the next — every dab applied once, none
    /// dropped — the shown picture is the screen-sized grid, and no tick writes the cel.
    @MainActor
    func testLiveTicksCoalesceIntoOneScreenSizedPictureAndNeverWriteTheCel() throws {
        let manager = CanvasFixture.manager(); manager.addVectorLayer()
        let layer = manager.layers[1], canvas = try XCTUnwrap(layer.cels[0].vector)
        let ink = stroke(dense(CGPoint(x: 10, y: 24), CGPoint(x: 50, y: 24), every: 2))
        canvas.addStroke(ink); manager.history.removeAll()
        let queue = DispatchQueue(label: "LiquifyLogicTests.live")
        let gate = DispatchSemaphore(value: 0)
        manager.liquifyPictures = LatestWins(queue: queue)
        queue.async { gate.wait() }
        defer { gate.signal() }
        let shown = expectation(description: "the first live picture lands")
        var pictures = 0
        manager.onHeldPictureMoved = { [weak manager] in
            guard manager?.liveCelContentEdits.first?.liquify != nil else { return }
            pictures += 1
            if pictures == 1 { shown.fulfill() }
        }
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 30, opacity: 1)
        var session = try XCTUnwrap(manager.beginLiquify(layerID: layer.id, profile: profile, size: 30, seed: 7,
            screen: (visible: CGRect(x: 0, y: 0, width: 64, height: 64), pixelsPerPoint: 0.5)))
        let live = try XCTUnwrap(session.live)
        XCTAssertEqual(live.scale, 0.5, "the grid is the screen's resolution, not the canvas's")
        var walk = BrushStamper.LiveWalk(seed: 7)
        drag(&session, manager, through: dense(CGPoint(x: 32, y: 20), CGPoint(x: 32, y: 34), every: 2), walk: &walk)
        drag(&session, manager, through: dense(CGPoint(x: 32, y: 36), CGPoint(x: 32, y: 48), every: 2), walk: &walk)
        XCTAssertTrue(manager.liveCelContentEdits.isEmpty, "no picture before a tick finishes")
        gate.signal()
        wait(for: [shown], timeout: 15)
        let frame = try XCTUnwrap(manager.liveCelContentEdits.first?.liquify)
        XCTAssertEqual(live.ticks, 1, "the ticks asked for while one was in flight ran as one")
        XCTAssertEqual(live.appliedCount, session.field.steps.count, "and it applied every dab offered")
        XCTAssertEqual(frame.picture.window, live.region)
        XCTAssertEqual(frame.surfaceWindow.size, CGSize(width: live.width, height: live.height),
                       "the presenter's surface is the grid")
        XCTAssertEqual(canvas.elements.first?.stroke?.samples, ink.samples, "a live tick never writes the cel")
        manager.commitLiquify(session)
        waitForLift(manager)
        XCTAssertEqual(manager.history.undoStack.map(\.label), [.liquify])
        XCTAssertNotEqual(canvas.elements.first?.stroke?.samples, ink.samples)
    }

    /// **The touch-down picture is the layer's own picture cut to the screen — never a walk of its ink** (owner, Dec 7,
    /// Test1: Liquify "updates about once every 2 s"). The first live picture waited on a walk of every stroke on
    /// screen (3,418 on his cel) for pixels the host was already showing. Where no picture stands, the walk still makes
    /// it, and the two are the same picture.
    @MainActor
    func testTheTouchDownPictureIsTheLayersOwnPictureNotAWalkOfItsInk() throws {
        func scene() throws -> (manager: CanvasManager, canvas: VectorCanvas, layer: UUID) {
            let manager = CanvasFixture.manager(); manager.addVectorLayer()
            let layer = manager.layers[1], canvas = try XCTUnwrap(layer.cels[0].vector)
            // Red, so a picture whose channels came out in the wrong order cannot match the walk.
            let red = CodableColor(red: 0.9, green: 0.1, blue: 0.2, alpha: 1)
            for row in 0..<10 {
                let y = CGFloat(6 + 5 * row)
                canvas.addStroke(VectorStroke(brush: TestBrushes.hardRound, color: red, size: 5, opacity: 1,
                    samples: StrokeSamples(dense(CGPoint(x: 4, y: y), CGPoint(x: 60, y: y + 2), every: 2)
                        .map { VectorSample(point: $0) }, channels: .pressureOnly)))
            }
            manager.history.removeAll()
            return (manager, canvas, layer.id)
        }
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 20, opacity: 1)
        func touchDown(_ manager: CanvasManager, _ layer: UUID) throws -> (pixels: [UInt8], walks: Int, standing: Bool) {
            let session = try XCTUnwrap(manager.beginLiquify(layerID: layer, profile: profile, size: 20, seed: 7,
                screen: (visible: CGRect(x: 10, y: 8, width: 40, height: 44), pixelsPerPoint: 1)))
            let live = try XCTUnwrap(session.live), source = try XCTUnwrap(session.source)
            let walks = WalkProbe.walks
            let pixels = try XCTUnwrap(session.touchDownPicture(for: live, from: source))
            return (pixels, WalkProbe.walks - walks, source.renderSource?.hasStandingPicture == true)
        }
        let shown = try scene()
        XCTAssertNotNil(shown.canvas.render(quality: .full), "PREMISE: the layer's picture, as the host shows it")
        let cut = try touchDown(shown.manager, shown.layer)
        XCTAssertTrue(cut.standing, "PREMISE: the gesture found the layer's picture standing")
        XCTAssertEqual(cut.walks, 0, "the touch-down picture walked the ink the host already shows")
        // Through the host's own filter, on every core (LIQUIFY.md §8.6): CoreGraphics' one-core cut of the 5000²
        // picture was most of the first live answer at the owner's fit, past R1's 100 ms.
        XCTAssertEqual(LiquifyTouchDownClock.route, "filter", "the standing picture is filtered onto the grid")
        let unshown = try scene()
        let walked = try touchDown(unshown.manager, unshown.layer)
        XCTAssertFalse(walked.standing, "PREMISE: no picture made, so the walk")
        XCTAssertGreaterThan(walked.walks, 0, "PREMISE: no picture made, so the walk")
        XCTAssertGreaterThan(walked.pixels.enumerated().filter { $0.offset % 4 == 3 && $0.element > 0 }.count, 200,
                             "PREMISE: ink on screen")
        XCTAssertEqual(cut.pixels.count, walked.pixels.count)
        let worst = zip(cut.pixels, walked.pixels).map { abs(Int($0) - Int($1)) }.max() ?? .max
        XCTAssertLessThanOrEqual(worst, 2, "the layer's picture cut to the screen is the picture the walk makes")
    }

    /// A stroke cancelled with its tick still on the lane, then a new stroke begun: the old tick's picture must not
    /// land in the new stroke (nor notify it). `endLiveEdit` cancels the lane and the landing checks the gesture.
    @MainActor
    func testCancellingTheHeldStrokeDropsItsQueuedTickBeforeItCanNotify() throws {
        let manager = CanvasFixture.manager(); manager.addVectorLayer()
        let layer = manager.layers[1], canvas = try XCTUnwrap(layer.cels[0].vector)
        let ink = stroke([CGPoint(x: 10, y: 24), CGPoint(x: 50, y: 24)])
        canvas.addStroke(ink); manager.history.removeAll()
        let queue = DispatchQueue(label: "LiquifyLogicTests.cancel")
        let gate = DispatchSemaphore(value: 0)
        manager.liquifyPictures = LatestWins(queue: queue)
        queue.async { gate.wait() }
        defer { gate.signal() }
        manager.onHeldPictureMoved = {}
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 30, opacity: 1)
        var session = try XCTUnwrap(manager.beginLiquify(layerID: layer.id, profile: profile, size: 30, seed: 7,
            screen: (visible: CGRect(x: 0, y: 0, width: 64, height: 64), pixelsPerPoint: 1)))
        var walk = BrushStamper.LiveWalk(seed: 7)
        drag(&session, manager, through: dense(CGPoint(x: 32, y: 20), CGPoint(x: 32, y: 48), every: 2), walk: &walk)
        manager.endLiveEdit()
        var next = try XCTUnwrap(manager.beginLiquify(layerID: layer.id, profile: profile, size: 30, seed: 8))
        var nextWalk = BrushStamper.LiveWalk(seed: 8)
        drag(&next, manager, through: dense(CGPoint(x: 20, y: 40), CGPoint(x: 24, y: 40), every: 2), walk: &nextWalk)
        XCTAssertEqual(manager.heldLiquify?.gesture, next.gesture.id)
        var late = 0
        manager.onHeldPictureMoved = { late += 1 }
        gate.signal()
        queue.sync {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(late, 0, "cancelled work must not notify a later scene")
        XCTAssertNil(manager.heldLiquify?.shown, "the cancelled stroke's picture landed in the next one")
        XCTAssertEqual(canvas.elements.first?.stroke?.samples, ink.samples)
        XCTAssertTrue(manager.history.undoStack.isEmpty)
    }
}
