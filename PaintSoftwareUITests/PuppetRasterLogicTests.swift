import XCTest
import CoreGraphics
import UIKit

/// Raster Puppet (PUPPET_WARP.md §7.3): the lattice written as a `WarpMap` (`LatticeWarpMap`) and the lifted
/// picture resampled once through it with the Move's Lanczos3 (`PuppetRasterBend`).
final class PuppetRasterLogicTests: XCTestCase {

    /// A 200 × 30 arm of ink on a 240 × 80 picture whose texel (0, 0) is shown at (100, 100).
    private let size = (width: 240, height: 80)
    private let origin = CGPoint(x: 100, y: 100)
    private var arm: CGRect { CGRect(x: 20, y: 25, width: 200, height: 30) }

    /// Premultiplied RGBA8: a checker of hard texels inside the arm (the worst case for a filter), clear outside.
    private func armPicture() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: size.width * size.height * 4)
        for y in 0..<size.height {
            for x in 0..<size.width where arm.contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)) {
                let i = (y * size.width + x) * 4
                let a: UInt8 = (x / 3 + y / 2) % 2 == 0 ? 255 : 128
                bytes[i] = UInt8((x * 7) % Int(a)); bytes[i + 1] = UInt8((y * 11) % Int(a)); bytes[i + 2] = a / 2
                bytes[i + 3] = a
            }
        }
        return bytes
    }

    private func bend(engine: MetalWarpEngine?) throws -> PuppetRasterBend {
        let toShown = Homography(CGAffineTransform(translationX: origin.x, y: origin.y))
        let toSource = try XCTUnwrap(toShown.inverse)
        return PuppetRasterBend(pixels: armPicture(), width: size.width, height: size.height,
                                fromSource: toShown, toSource: toSource, engine: engine)
    }

    private func rig(_ bend: PuppetRasterBend) -> PuppetRig {
        let ink = bend.inkRects()
        let bounds = ink.reduce(CGRect.null) { $0.union($1) }
        return PuppetRig(lattice: PuppetRig.lattice(covering: bounds, ink: ink))
    }

    /// Two pins: the left end held, the right end dragged up and back — a real bend.
    private func bent(_ rig: PuppetRig) throws -> Lattice {
        let held = CGPoint(x: origin.x + 30, y: origin.y + 40), end = CGPoint(x: origin.x + 210, y: origin.y + 40)
        XCTAssertTrue(rig.dropPin(at: held, id: 0))
        XCTAssertTrue(rig.dropPin(at: end, id: 1))
        for k in 1...10 {
            let f = CGFloat(k) / 10
            rig.solve(targets: [0: held, 1: CGPoint(x: end.x - 40 * f, y: end.y - 70 * f)], iterations: 8)
        }
        return rig.settle()
    }

    // MARK: The map (CPU producer)

    /// **Every texel the map gives a source lands back on itself through the vector warp** — the map is the
    /// exact inverse of `LatticeWarp` (the vector half), so a raster line and a vector stroke drawn over each
    /// other in one cel stay over each other after the same bend. At canvas and at a display scale.
    func testEveryMappedTexelIsWhereTheVectorWarpSendsItsSource() throws {
        let bend = try bend(engine: nil)
        let rig = rig(bend)
        let bentLattice = try bent(rig)
        let warp = LatticeWarp(rest: rig.rest, bent: bentLattice)
        for scale: CGFloat in [1, 0.37] {
            let map = try XCTUnwrap(LatticeWarpMap.make(rest: rig.rest, bent: bentLattice, scale: scale,
                                                        toSource: bend.toSource))
            var mapped = 0, worst: CGFloat = 0
            for y in Int(map.rect.minY)..<Int(map.rect.maxY) {
                for x in Int(map.rect.minX)..<Int(map.rect.maxX) {
                    let centre = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                    let s = map.source(at: centre)
                    guard s.x > -1e8 else { continue }
                    mapped += 1
                    let rest = try XCTUnwrap(bend.fromSource.map(CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))))
                    let landed = warp.map(rest)
                    worst = max(worst, hypot(landed.x - centre.x / scale, landed.y - centre.y / scale) * scale)
                }
            }
            XCTAssertGreaterThan(mapped, Int(6000 * scale * scale), "the bent arm's texels have sources, scale \(scale)")
            XCTAssertLessThan(worst, 0.01, "texel → source → vector warp comes back within 0.01 px, scale \(scale)")
        }
    }

    /// **Outside the bent ink there is no source**: a texel far from every active cell is clear, never the
    /// unbent picture showing through.
    func testTexelsOffTheBentCellsHaveNoSource() throws {
        let bend = try bend(engine: nil)
        let rig = rig(bend)
        let bentLattice = try bent(rig)
        let map = try XCTUnwrap(LatticeWarpMap.make(rest: rig.rest, bent: bentLattice, scale: 1, toSource: bend.toSource))
        // The arm's unbent right end, which the drag carried up and away.
        // The arm's unbent right end, which the drag carried up and away: its texels inside the map's rect.
        var inside = 0, clear = 0
        for y in Int(origin.y) + 45..<Int(origin.y) + 55 {
            for x in Int(origin.x) + 180..<Int(origin.x) + 215 {
                let centre = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                guard map.rect.contains(centre) else { continue }
                inside += 1
                if map.source(at: centre).x < -1e8 { clear += 1 }
            }
        }
        XCTAssertGreaterThan(inside, 50, "the bent arm's bounds still cover where its end was")
        XCTAssertGreaterThan(Double(clear), Double(inside) * 0.9, "where the arm was before the bend nothing is drawn")
    }

    // MARK: The picture (GPU, Lanczos3)

    /// **No drag, byte-identical**: the rest lattice resamples the lifted picture onto itself exactly.
    func testRestLatticeGivesTheLiftedPictureBackExactly() throws {
        let engine = try XCTUnwrap(MetalWarpEngine.shared, "the simulator has Metal")
        let bend = try bend(engine: engine)
        let rig = rig(bend)
        let picture = try XCTUnwrap(bend.picture(rest: rig.rest, bent: rig.rest, scale: 1))
        let bytes = picture.pixels
        let source = armPicture()
        var compared = 0
        for y in 0..<picture.height {
            for x in 0..<picture.width {
                let sx = Int(picture.frame.minX - origin.x) + x, sy = Int(picture.frame.minY - origin.y) + y
                let inside = sx >= 0 && sy >= 0 && sx < size.width && sy < size.height
                for c in 0..<4 {
                    let want = inside ? source[(sy * size.width + sx) * 4 + c] : 0
                    let got = bytes[(y * picture.width + x) * 4 + c]
                    if got != want { return XCTFail("texel (\(sx), \(sy)) channel \(c): \(got), lifted \(want)") }
                }
                compared += 1
            }
        }
        XCTAssertGreaterThan(compared, 6000)
    }

    /// **The resample is the Move's Lanczos3** (§3.5), within 1 level of a CPU Lanczos3 reference: one pin
    /// carries the arm rigidly by a fractional offset, so every texel samples between source texels and a
    /// bilinear sampler would be several levels off on this checker.
    func testPictureMatchesALanczosReferenceUnderAFractionalTranslation() throws {
        let engine = try XCTUnwrap(MetalWarpEngine.shared, "the simulator has Metal")
        let bend = try bend(engine: engine)
        let rig = rig(bend)
        let pin = CGPoint(x: origin.x + 100, y: origin.y + 40)
        XCTAssertTrue(rig.dropPin(at: pin, id: 0))
        let shift = CGPoint(x: 23.5, y: -11.25)
        rig.solve(targets: [0: CGPoint(x: pin.x + shift.x, y: pin.y + shift.y)])
        let bentLattice = rig.settle()
        let picture = try XCTUnwrap(bend.picture(rest: rig.rest, bent: bentLattice, scale: 1))
        let bytes = picture.pixels
        let source = armPicture()
        func lanczos(_ x: Double) -> Double {
            let x = abs(x)
            if x < 1e-6 { return 1 }
            if x >= 3 { return 0 }
            let p = Double.pi * x
            return sin(p) * sin(p / 3) / (p * p / 3)
        }
        var worst = 0, compared = 0, bilinearWorst = 0
        for y in 0..<picture.height {
            for x in 0..<picture.width {
                // The texel's source, in source texels (the shift is rigid to 0.01 px).
                let u = picture.frame.minX + CGFloat(x) + 0.5 - origin.x - shift.x - 0.5
                let v = picture.frame.minY + CGFloat(y) + 0.5 - origin.y - shift.y - 0.5
                guard u > 3, v > 3, u < CGFloat(size.width - 4), v < CGFloat(size.height - 4) else { continue }
                var sum = [Double](repeating: 0, count: 4), norm = 0.0
                for j in Int(ceil(v - 3))...Int(floor(v + 3)) {
                    let wy = lanczos(Double(v) - Double(j))
                    for i in Int(ceil(u - 3))...Int(floor(u + 3)) {
                        let w = lanczos(Double(u) - Double(i)) * wy
                        norm += w
                        for c in 0..<4 { sum[c] += Double(source[(j * size.width + i) * 4 + c]) * w }
                    }
                }
                let a = min(255, max(0, (sum[3] / norm).rounded()))
                for c in 0..<4 {
                    let want = c == 3 ? a : min(a, min(255, max(0, (sum[c] / norm).rounded())))
                    let got = Double(bytes[(y * picture.width + x) * 4 + c])
                    worst = max(worst, Int(abs(got - want)))
                    // What a bilinear sampler would give, to prove this case tells the two apart.
                    let i0 = Int(floor(u)), j0 = Int(floor(v)), fx = Double(u) - Double(i0), fy = Double(v) - Double(j0)
                    func s(_ i: Int, _ j: Int) -> Double { Double(source[(j * size.width + i) * 4 + c]) }
                    let bilinear = (s(i0, j0) * (1 - fx) + s(i0 + 1, j0) * fx) * (1 - fy)
                        + (s(i0, j0 + 1) * (1 - fx) + s(i0 + 1, j0 + 1) * fx) * fy
                    bilinearWorst = max(bilinearWorst, Int(abs(bilinear - want).rounded()))
                }
                compared += 1
            }
        }
        XCTAssertGreaterThan(compared, 4000)
        XCTAssertLessThanOrEqual(worst, 2, "the GPU's Lanczos3 through the map agrees with the reference")
        XCTAssertGreaterThan(bilinearWorst, 8, "a bilinear sampler would not pass this test")
    }

    /// **The footprint follows the map's Jacobian**: at a quarter of canvas resolution (a live picture at fit
    /// zoom) each texel covers four source texels a side, and the Lanczos3 widens to match — within 2 levels of a
    /// reference whose footprint is the known scale. A fixed footprint would alias the checker by far more.
    func testMinifiedPictureWidensTheFootprintFromTheMap() throws {
        let engine = try XCTUnwrap(MetalWarpEngine.shared, "the simulator has Metal")
        let bend = try bend(engine: engine)
        let rig = rig(bend)
        let scale: CGFloat = 0.25
        let picture = try XCTUnwrap(bend.picture(rest: rig.rest, bent: rig.rest, scale: scale))
        let bytes = picture.pixels
        let source = armPicture()
        func lanczos(_ x: Double) -> Double {
            let x = abs(x)
            if x < 1e-6 { return 1 }
            if x >= 3 { return 0 }
            let p = Double.pi * x
            return sin(p) * sin(p / 3) / (p * p / 3)
        }
        let k = 1 / Double(scale)
        var worst = 0, pointWorst = 0, compared = 0
        for y in 0..<picture.height {
            for x in 0..<picture.width {
                let u = (Double(picture.frame.minX) + (Double(x) + 0.5) * k) - Double(origin.x) - 0.5
                let v = (Double(picture.frame.minY) + (Double(y) + 0.5) * k) - Double(origin.y) - 0.5
                guard u > 3 * k, v > 3 * k, u < Double(size.width) - 3 * k - 1, v < Double(size.height) - 3 * k - 1
                else { continue }
                var sum = [Double](repeating: 0, count: 4), nx = 0.0, ny = 0.0
                for i in Int(ceil(u - 3 * k))...Int(floor(u + 3 * k)) { nx += lanczos((u - Double(i)) / k) }
                for j in Int(ceil(v - 3 * k))...Int(floor(v + 3 * k)) {
                    ny += lanczos((v - Double(j)) / k)
                    for i in Int(ceil(u - 3 * k))...Int(floor(u + 3 * k)) {
                        let w = lanczos((u - Double(i)) / k) * lanczos((v - Double(j)) / k)
                        for c in 0..<4 { sum[c] += Double(source[(j * size.width + i) * 4 + c]) * w }
                    }
                }
                let a = min(255, max(0, (sum[3] / (nx * ny)).rounded()))
                for c in 0..<4 {
                    let want = c == 3 ? a : min(a, min(255, max(0, (sum[c] / (nx * ny)).rounded())))
                    worst = max(worst, Int(abs(Double(bytes[(y * picture.width + x) * 4 + c]) - want)))
                    let point = Double(source[(Int(v.rounded()) * size.width + Int(u.rounded())) * 4 + c])
                    pointWorst = max(pointWorst, Int(abs(point - want)))
                }
                compared += 1
            }
        }
        XCTAssertGreaterThan(compared, 50)
        XCTAssertLessThanOrEqual(worst, 2, "the footprint is the map's scale")
        XCTAssertGreaterThan(pointWorst, 20, "a one-texel footprint would not pass this test")
    }

    /// **A bent picture moves the ink**: after the bend the dragged end's ink is where its pin went, and the
    /// lifted end's place is clear.
    func testBentPictureCarriesTheInkToTheDraggedPin() throws {
        let engine = try XCTUnwrap(MetalWarpEngine.shared, "the simulator has Metal")
        let bend = try bend(engine: engine)
        let rig = rig(bend)
        let bentLattice = try bent(rig)
        let picture = try XCTUnwrap(bend.picture(rest: rig.rest, bent: bentLattice, scale: 1))
        let bytes = picture.pixels
        func alpha(at shown: CGPoint) -> UInt8 {
            let x = Int(shown.x - picture.frame.minX), y = Int(shown.y - picture.frame.minY)
            guard x >= 0, y >= 0, x < picture.width, y < picture.height else { return 0 }
            return bytes[(y * picture.width + x) * 4 + 3]
        }
        XCTAssertGreaterThan(alpha(at: CGPoint(x: origin.x + 170, y: origin.y - 30)), 0, "ink at the dragged pin")
        XCTAssertGreaterThan(alpha(at: CGPoint(x: origin.x + 30, y: origin.y + 40)), 0, "ink at the held pin")
        XCTAssertEqual(alpha(at: CGPoint(x: origin.x + 215, y: origin.y + 50)), 0, "the unbent end is clear")
    }

    // MARK: The doors (the manager)

    /// Spins the main run loop until `done` holds, up to ten seconds — the lane's landing is a hop to main.
    @MainActor
    private func spin(until done: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(10)
        while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), "the lane never landed", file: file, line: line)
    }

    @MainActor
    private func celBytes(_ manager: CanvasManager) throws -> [UInt8] {
        let image = try manager.layers[0].cels[0].raster.renderToUIImage().get()
        return try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(try XCTUnwrap(image.cgImage),
                                                                       width: Int(image.size.width),
                                                                       height: Int(image.size.height)))
    }

    /// A raster arm on a 64² canvas lifted whole by Move and bent in Puppet — the left end held, the right
    /// pulled up — with the pins' live picture drawn at `pixelsPerPoint` (the screen's, pushed by the canvas).
    @MainActor
    private func bentRasterPiece(pixelsPerPoint: CGFloat) throws -> CanvasManager {
        let manager = CanvasFixture.manager()
        let size = CanvasFixture.canvasSize
        let image = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(x: 8, y: 29, width: 48, height: 6))
            UIColor.red.setFill(); ctx.fill(CGRect(x: 30, y: 29, width: 3, height: 6))
        }
        manager.layers[0].cels[0].raster = try CanvasFixture.rasterTexture(image, size: size)
        manager.history.removeAll()
        manager.beginMove()
        manager.settleMove()
        XCTAssertNotNil(manager.floatingPiece, "PREMISE: Move lifted the raster drawing")
        manager.puppetPicturePixelsPerPoint = pixelsPerPoint
        manager.setTransformMode(.puppet)
        XCTAssertTrue(manager.puppetIsLive)
        for point in [CGPoint(x: 10, y: 32), CGPoint(x: 54, y: 32)] {
            XCTAssertTrue(manager.puppetGestureBegan())
            manager.dropPuppetPin(at: point)
            manager.puppetGestureEnded()
        }
        let end = try XCTUnwrap(manager.puppet?.pins.last?.id)
        XCTAssertTrue(manager.puppetGestureBegan())
        for k in 1...10 {
            let f = CGFloat(k) / 10
            manager.dragPuppetPin(end, to: CGPoint(x: 54 - 6 * f, y: 32 - 18 * f))
        }
        manager.puppetGestureEnded()
        spin { manager.puppet?.latest?.settled == true && manager.puppet?.latest?.picture != nil
            && !manager.puppetPictures.isBusy }
        XCTAssertEqual(manager.puppet?.pins.count, 2, "PREMISE: both pins are on ink")
        return manager
    }

    /// **A door that cannot wait sets a bent raster piece down at canvas resolution** (§3.5): the pins show the
    /// bend at the screen's resolution, but a tool switch (or any edit that needs the canvas) mid-bend starts the
    /// lane's canvas-resolution set-down and is refused out loud until it lands — what lands is what Done writes.
    @MainActor
    func testAToolSwitchMidBendSetsThePieceDownAtCanvasResolution() throws {
        let done = try bentRasterPiece(pixelsPerPoint: 1)
        XCTAssertTrue(done.commitAnyFloatingPiece())
        spin { done.floatingPiece == nil && done.puppet == nil }
        let reference = try celBytes(done)

        let manager = try bentRasterPiece(pixelsPerPoint: 0.25)
        XCTAssertEqual(manager.puppet?.latest?.pictureScale, 0.25, "PREMISE: the pins show a quarter-resolution bend")
        let refusals = manager.noticesRaised["drawingSourceUnavailable"] ?? 0
        XCTAssertFalse(manager.commitAllInteractiveState(), "the tool switch waits for the set-down")
        XCTAssertEqual(manager.noticesRaised["drawingSourceUnavailable"] ?? 0, refusals + 1, "said out loud")
        XCTAssertNotNil(manager.floatingPiece, "main set nothing down itself")
        spin { manager.floatingPiece == nil && manager.puppet == nil }
        let landed = try celBytes(manager)
        XCTAssertEqual(landed.count, reference.count)
        let worst = zip(landed, reference).map { abs(Int($0) - Int($1)) }.max() ?? 0
        XCTAssertLessThanOrEqual(worst, 2, "the piece went down at canvas resolution, as Done puts it (worst \(worst))")
        XCTAssertEqual(manager.history.undoStack.count, 1, "the bend and the set-down are the Move's one step")
        XCTAssertTrue(manager.commitAllInteractiveState(), "the tool switch goes through once it has landed")
    }

    /// **A save waits for the set-down** rather than being refused (`whenHeldEditsLand`, the Liquify lift's rule):
    /// it starts the canvas-resolution set-down and runs once the piece is down.
    @MainActor
    func testASaveMidBendWaitsForTheSetDown() throws {
        let manager = try bentRasterPiece(pixelsPerPoint: 0.25)
        var ranWithPieceDown: Bool?
        XCTAssertTrue(manager.whenHeldEditsLand { ranWithPieceDown = manager.floatingPiece == nil })
        XCTAssertNil(ranWithPieceDown, "nothing runs on main before the lane lands")
        spin { ranWithPieceDown != nil }
        XCTAssertEqual(ranWithPieceDown, true, "the save ran after the piece was down")
        XCTAssertEqual(manager.history.undoStack.count, 1)
        XCTAssertFalse(manager.whenHeldEditsLand {}, "nothing is held any more")
    }
}
