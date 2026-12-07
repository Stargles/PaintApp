import XCTest
import CoreGraphics
import Metal
import UIKit

/// **The live lane** (LIQUIFY.md §3 rules 5–6, §9.2, L3): `LiquifyLive` keeps one map and one picture over the
/// screen at touch-down and updates them a tick at a time. These pin what makes it real time — a tick's work is its
/// own dabs', coalescing drops nothing, the memory is the screen's — and the risk §11 names: a map read once a tick
/// must still keep the grabbed ink under the pen over a long stroke.
final class LiquifyLiveLogicTests: XCTestCase {
    private func gesture(_ brush: Brush = BrushLibrary.roundSoft, size: CGFloat, points: [CGPoint],
                         selection: CGPath? = nil) -> LiquifyDeformation {
        LiquifyDeformation(brush: brush, size: size, power: 1, mode: .push, seed: 11,
                           samples: StrokeSamples(points.map { VectorSample(point: $0) }, channels: .pressureOnly),
                           selection: selection)
    }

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

    private func line(from a: CGPoint, to b: CGPoint, every spacing: CGFloat = 2) -> [CGPoint] {
        let count = Int(hypot(b.x - a.x, b.y - a.y) / spacing)
        return (0...count).map { i in
            let t = CGFloat(i) / CGFloat(count)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
    }

    /// A 3×3 opaque red dot on a clear grid, centred on grid texel `(x, y)`.
    private func dot(width: Int, height: Int, at x: Int, _ y: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for j in y - 1...y + 1 { for i in x - 1...x + 1 {
            let k = (j * width + i) * 4
            bytes[k] = 255; bytes[k + 3] = 255
        } }
        return bytes
    }

    private func centroid(_ bytes: [UInt8], width: Int, height: Int) -> CGPoint {
        var sx: CGFloat = 0, sy: CGFloat = 0, total: CGFloat = 0
        for y in 0..<height { for x in 0..<width {
            let a = CGFloat(bytes[(y * width + x) * 4 + 3])
            sx += a * (CGFloat(x) + 0.5); sy += a * (CGFloat(y) + 0.5); total += a
        } }
        return CGPoint(x: sx / total, y: sy / total)
    }

    private var engines: [(String, MetalWarpEngine?)] {
        var result: [(String, MetalWarpEngine?)] = [("cpu", nil)]
        if let gpu = MetalWarpEngine.shared { result.append(("gpu", gpu)) }
        return result
    }

    // MARK: Work per tick

    /// §9.2: the texels a tick's map update writes are its own dabs' footprints — constant along the stroke, never
    /// growing with it. Every offered dab is applied exactly once.
    func testWorkPerTickIsTheTicksOwnDabsNotTheStroke() throws {
        let region = CGRect(x: 0, y: 0, width: 1300, height: 300)
        let definition = gesture(BrushLibrary.roundHard, size: 40, points: line(from: CGPoint(x: 100, y: 150),
                                                                                to: CGPoint(x: 1200, y: 150)))
        let all = dabs(definition)
        XCTAssertGreaterThan(all.count, 60)
        for (name, engine) in engines {
            let live = try XCTUnwrap(LiquifyLive(region: region, scale: 1,
                picture: [UInt8](repeating: 128, count: 1300 * 300 * 4), bridge: nil, engine: engine))
            let field = emptyField(definition)
            var perTick: [Int] = []
            var index = 0
            while index < all.count {
                let from = index, next = min(all.count, index + 2)
                field.append(Array(all[from..<next]))
                index = next
                let before = live.texelUpdates
                live.offer(field)
                XCTAssertNotNil(live.advance(), name)
                let own = try XCTUnwrap(LiquifyDabs.footprints(of: field.slice(from..<next), in: live.space))
                    .reduce(0) { total, box in
                        let clipped = box.intersection(CGRect(x: 0, y: 0, width: live.width, height: live.height))
                        return total + (clipped.isNull ? 0 : Int(clipped.width * clipped.height))
                    }
                XCTAssertEqual(live.texelUpdates - before, field.slice(from..<next).isEmpty ? 0 : own, "\(name): a tick wrote past its own dabs")
                perTick.append(live.texelUpdates - before)
            }
            XCTAssertEqual(live.appliedCount, all.count, name)
            let full = perTick.dropLast().filter { $0 > 0 }
            let third = full.count / 3
            let early = try XCTUnwrap(full.prefix(third).max()), late = try XCTUnwrap(full.suffix(third).max())
            print("LIQUIFY LIVE \(name) ticks=\(perTick.count) earlyMaxTexels=\(early) lateMaxTexels=\(late)")
            XCTAssertLessThanOrEqual(Double(late), Double(early) * 1.05, "\(name): a late tick wrote more than an early one")
            XCTAssertLessThanOrEqual(late, 2 * 44 * 44 * 2, "\(name): a tick wrote more than its two dabs' boxes")
        }
    }

    // MARK: Coalescing

    /// A late tick leaves its dabs for the next, which applies them as one batch: offering five ticks' dabs and
    /// advancing once gives exactly the picture of offering them all at once, and no dab is lost or applied twice.
    func testCoalescedTicksApplyEveryDabOnceAsOneBatch() throws {
        let region = CGRect(x: 0, y: 0, width: 400, height: 300)
        let definition = gesture(size: 60, points: line(from: CGPoint(x: 100, y: 150), to: CGPoint(x: 300, y: 150)))
        let all = dabs(definition)
        let picture = dot(width: 400, height: 300, at: 100, 150)
        for (name, engine) in engines {
            let coalesced = try XCTUnwrap(LiquifyLive(region: region, scale: 1, picture: picture, bridge: nil, engine: engine))
            let once = try XCTUnwrap(LiquifyLive(region: region, scale: 1, picture: picture, bridge: nil, engine: engine))
            let a = emptyField(definition), b = emptyField(definition)
            let fifth = max(1, all.count / 5)
            var index = 0
            while index < all.count {
                let next = min(all.count, index + fifth)
                a.append(Array(all[index..<next]))
                coalesced.offer(a)
                index = next
            }
            b.append(all)
            once.offer(b)
            XCTAssertNotNil(coalesced.advance()); XCTAssertNotNil(once.advance())
            XCTAssertEqual(coalesced.appliedCount, all.count, name)
            XCTAssertEqual(coalesced.texelUpdates, once.texelUpdates, "\(name): a dab applied twice or dropped")
            XCTAssertEqual(coalesced.pictureBytes, once.pictureBytes, name)
            XCTAssertEqual(coalesced.advance(), .null, "\(name): nothing left to apply")
        }
    }

    // MARK: The pen texel over a long stroke (§11)

    /// The map is read once a tick, so every tick could blur the swept band a texel toward the pen (§8.1). A 100 %
    /// grab of a dot along 900 points, one dab a tick (the most reads a stroke can make), at half resolution over an
    /// offset region: after every tick the dot's centroid is within half a grid texel of the pen and its brightest
    /// texel still at least half opaque. MEASURED with `LiquifyLive.pinCore`: 6×10⁻¹⁴ texels, fully opaque; without
    /// it, 114 texels by tick 126 (the bilinear read wears the exact zone in a texel a tick).
    func testLiveGrabKeepsTheDotUnderThePenOverALongStroke() throws {
        for (name, run) in try dragDot(selection: nil) {
            XCTAssertLessThan(run.trail, 0.5, "\(name): the grabbed dot slipped off the pen")
            XCTAssertGreaterThanOrEqual(run.weakest, 128, "\(name): the grabbed dot faded under the pen")
        }
    }

    /// The lasso edge is a wall (owner, Dec 4, Q3): inside a selection whose wall the grab never reaches, the core is
    /// pinned exactly as without one — the dot stays under the pen.
    func testLiveGrabInsideASelectionKeepsTheDotUnderThePen() throws {
        let selection = CGPath(rect: CGRect(x: 60, y: 40, width: 1060, height: 270), transform: nil)
        for (name, run) in try dragDot(selection: selection) {
            XCTAssertLessThan(run.trail, 0.5, "\(name): the grabbed dot slipped off the pen inside the selection")
            XCTAssertGreaterThanOrEqual(run.weakest, 128, "\(name): the grabbed dot faded under the pen")
        }
    }

    /// …and where the pen drags the dot on past the wall, the wall holds: nothing reaches past the selection's edge,
    /// so the live picture outside the selection stays exactly as it was (clear) — the pinned core stops pinning when
    /// its sweep reaches the wall's ramp, so it never writes the grabbed dot outside. (What the field does with ink
    /// pushed into the wall is the batch's, L2's: it is squeezed into the 1-point ramp, which at this half-resolution
    /// grid leaves no texel of it — LIQUIFY.md §8.2.)
    func testLiveGrabStopsAtTheSelectionWall() throws {
        let wall: CGFloat = 600
        let selection = CGPath(rect: CGRect(x: 60, y: 40, width: wall - 60, height: 270), transform: nil)
        for (name, run) in try dragDot(selection: selection) {
            XCTAssertEqual(run.inkPastWall, 0, "\(name): ink crossed the lasso edge")
        }
    }

    /// §9.3: **the lift lands where the live picture showed** — the full-resolution replay of the same gesture
    /// (`CelPixelSnapshot.liquified`, a tile at a time) carries the dot to within one display texel of where the live
    /// lane drew it at lift, and under a selection none of the lift's ink reaches past the wall either (the item
    /// §8.2 left open: the live grid was checked, the full-resolution picture was not).
    func testTheLiftLandsWhereTheLivePictureShowedIt() throws {
        let wall = CGPath(rect: CGRect(x: 60, y: 40, width: 540, height: 270), transform: nil)
        for selection in [nil, wall] {
            let runs = try dragDot(selection: selection)
            let size = CGSize(width: 1200, height: 340)
            let definition = gesture(size: 120, points: line(from: CGPoint(x: 141, y: 171), to: CGPoint(x: 1041, y: 171)),
                                     selection: selection)
            // The live dot is 3×3 grid texels at half resolution around grid texel (50, 75): 6×6 canvas texels there.
            let image = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { ctx in
                UIColor.red.setFill(); ctx.fill(CGRect(x: 138, y: 168, width: 6, height: 6))
            }
            let snapshot = try XCTUnwrap(CelPixelSnapshot(capturing: nil, baked: image, size: size))
            for (name, run) in runs where name == (MetalWarpEngine.shared == nil ? "cpu" : "gpu") {
                guard case .moved(_, let lifted?) = snapshot.liquified(by: LiquifyField(definition), engine: MetalWarpEngine.shared) else {
                    return XCTFail("\(name): the lift moved the dot")
                }
                let bytes = try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(
                    try XCTUnwrap(lifted.resolveImage().get().cgImage), width: 1200, height: 340))
                let c = centroid(bytes, width: 1200, height: 340)
                var past = 0
                for y in 0..<340 { for x in 600..<1200 { past += Int(bytes[(y * 1200 + x) * 4 + 3]) } }
                print("LIQUIFY LIFT VS LIVE \(name) selection=\(selection != nil) live=\(run.lastDot) lift=\(c) alphaPast600=\(past)")
                if selection == nil {
                    XCTAssertLessThanOrEqual(hypot(c.x - run.lastDot.x, c.y - run.lastDot.y), 2,
                                             "\(name): the lift's dot is within one display texel of the live one")
                } else {
                    XCTAssertEqual(past, 0, "\(name): the lift's ink stays inside the lasso's wall")
                }
            }
        }
    }

    /// Drags a dot 900 points with a 120-point Round Soft push, one dab a tick, on the CPU reference and the GPU; for
    /// each, the dot's worst distance off the pen (grid texels), its weakest peak, where it ended (canvas points) and
    /// how much alpha lies right of x = 600 (canvas) in the final picture.
    private func dragDot(selection: CGPath?) throws
        -> [(String, (trail: CGFloat, weakest: Int, lastDot: CGPoint, inkPastWall: Int))] {
        let region = CGRect(x: 40, y: 20, width: 1100, height: 300)
        let scale: CGFloat = 0.5
        let start = CGPoint(x: 141, y: 171), end = CGPoint(x: 1041, y: 171)
        let definition = gesture(size: 120, points: line(from: start, to: end), selection: selection)
        let all = dabs(definition)
        let width = 550, height = 150
        func grid(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - region.minX) * scale, y: (p.y - region.minY) * scale) }
        let at = grid(start)
        let picture = dot(width: width, height: height, at: Int(at.x), Int(at.y))
        var runs: [(String, (trail: CGFloat, weakest: Int, lastDot: CGPoint, inkPastWall: Int))] = []
        for (name, engine) in engines {
            let live = try XCTUnwrap(LiquifyLive(region: region, scale: scale, picture: picture, bridge: nil, engine: engine))
            XCTAssertEqual(live.width, width); XCTAssertEqual(live.height, height)
            let field = emptyField(definition)
            var trail: CGFloat = 0, weakest = 255
            for dab in all {
                field.append([dab])
                live.offer(field)
                XCTAssertNotNil(live.advance())
                let last = try XCTUnwrap(field.steps.last)
                let pen = grid(CGPoint(x: last.center.x + last.travel.x, y: last.center.y + last.travel.y))
                let bytes = live.pictureBytes
                let c = centroid(bytes, width: width, height: height)
                var peak = UInt8(0)
                for k in stride(from: 3, to: bytes.count, by: 4) where bytes[k] > peak { peak = bytes[k] }
                weakest = min(weakest, Int(peak))
                trail = max(trail, hypot(c.x - pen.x, c.y - pen.y))
            }
            let bytes = live.pictureBytes
            let c = centroid(bytes, width: width, height: height)
            let wallTexel = Int(((600 - region.minX) * scale).rounded(.up))
            var past = 0
            for y in 0..<height { for x in wallTexel..<width { past += Int(bytes[(y * width + x) * 4 + 3]) } }
            let lastDot = CGPoint(x: c.x / scale + region.minX, y: c.y / scale + region.minY)
            print("LIQUIFY LIVE PEN \(name) selection=\(selection != nil) ticks=\(all.count) centroidOffPenTexels=\(trail) "
                  + "weakestPeakAlpha=\(weakest) lastDot=\(lastDot) alphaPast600=\(past)")
            runs.append((name, (trail, weakest, lastDot, past)))
        }
        return runs
    }

    // MARK: Memory follows the screen

    /// Rule 6: the live grid is the visible canvas at the screen's resolution, so its memory is read from the
    /// screen — the same for a 5000² and a 10000² canvas at fit, never more than the screen's pixels.
    func testLiveMemoryFollowsTheScreenNotTheCanvas() throws {
        let screens: [(String, CGSize)] = [("iPad 9", CGSize(width: 2160, height: 1620)),
                                           ("12.9-inch", CGSize(width: 2732, height: 2048)),
                                           ("phone", CGSize(width: 1170, height: 2532))]
        for (name, screen) in screens {
            var texels: [Int] = []
            for side in [5000.0, 10000.0] {
                let canvas = CGSize(width: side, height: side)
                let fit = min(screen.width / canvas.width, screen.height / canvas.height)
                let grid = try XCTUnwrap(LiquifyLive.grid(visible: CGRect(origin: .zero, size: canvas), canvas: canvas,
                                                          pixelsPerPoint: fit))
                let count = Int((grid.region.width * grid.scale).rounded(.up) * (grid.region.height * grid.scale).rounded(.up))
                XCTAssertLessThanOrEqual(count, Int(screen.width * screen.height) + Int(screen.width + screen.height) + 1, name)
                texels.append(count)
            }
            XCTAssertLessThanOrEqual(abs(texels[0] - texels[1]), Int(screen.width + screen.height) * 2,
                                     "\(name): the canvas size changed the live memory")
            print("LIQUIFY LIVE MEMORY \(name) MiB=\(LiquifyLive.liveBytes(texels: texels[0]) >> 20)")
        }
        // Zoomed in past the screen's resolution, the grid is the canvas's own: never more texels than points.
        let close = try XCTUnwrap(LiquifyLive.grid(visible: CGRect(x: 100, y: 100, width: 540, height: 405),
                                                   canvas: CGSize(width: 5000, height: 5000), pixelsPerPoint: 8))
        XCTAssertEqual(close.scale, 1)
    }
}
