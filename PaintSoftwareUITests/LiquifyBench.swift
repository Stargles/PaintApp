import XCTest
import CoreGraphics
import UIKit
import QuartzCore

/// Explicit Liquify benchmarks and evidence pictures; excluded from the filename-selected fast tier. Opt in with
/// `PAINTAPP_BENCH=1` in the runner's environment (`TEST_RUNNER_PAINTAPP_BENCH=1 xcodebuild test-without-building …`).
/// Every figure prints whether or not an assertion fails; read them with the Mac's CPU idle recorded alongside.
final class LiquifyBench: XCTestCase {
    private var bench: Bool { ProcessInfo.processInfo.environment["PAINTAPP_BENCH"] == "1" }

    /// A picture with structure a reshape visibly bends: a grid, discs and a diagonal band.
    private func picture(_ size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { ctx in
            let cg = ctx.cgContext
            UIColor(white: 0.97, alpha: 1).setFill(); cg.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.15, green: 0.2, blue: 0.45, alpha: 1).setStroke()
            cg.setLineWidth(max(2, size.width / 540))
            let step = size.width / 24
            for x in stride(from: CGFloat(0), through: size.width, by: step) { cg.move(to: CGPoint(x: x, y: 0)); cg.addLine(to: CGPoint(x: x, y: size.height)) }
            for y in stride(from: CGFloat(0), through: size.height, by: step) { cg.move(to: CGPoint(x: 0, y: y)); cg.addLine(to: CGPoint(x: size.width, y: y)) }
            cg.strokePath()
            UIColor(red: 0.85, green: 0.25, blue: 0.2, alpha: 1).setFill()
            for (fx, fy) in [(0.3, 0.5), (0.5, 0.5), (0.7, 0.5)] as [(CGFloat, CGFloat)] {
                let r = size.width * 0.06
                cg.fillEllipse(in: CGRect(x: size.width * fx - r, y: size.height * fy - r, width: 2 * r, height: 2 * r))
            }
            UIColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 0.8).setFill()
            cg.move(to: CGPoint(x: 0, y: size.height * 0.8)); cg.addLine(to: CGPoint(x: size.width * 0.2, y: size.height))
            cg.addLine(to: CGPoint(x: size.width, y: size.height * 0.2)); cg.addLine(to: CGPoint(x: size.width * 0.8, y: 0))
            cg.closePath(); cg.fillPath()
        }
    }

    private func deformation(_ mode: LiquifyMode, power: Double = 1, size: CGFloat, points: [CGPoint]) -> LiquifyDeformation {
        LiquifyDeformation(brush: BrushLibrary.roundSoft, size: size, power: power, mode: mode, seed: 5,
                           samples: StrokeSamples(points.map { VectorSample(point: $0) }, channels: .pressureOnly))
    }

    private func line(from a: CGPoint, to b: CGPoint, every spacing: CGFloat = 3) -> [CGPoint] {
        let count = max(1, Int(hypot(b.x - a.x, b.y - a.y) / spacing))
        return (0...count).map { i in
            let t = CGFloat(i) / CGFloat(count)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
    }

    private func png(_ image: UIImage, _ name: String) {
        if let directory = ProcessInfo.processInfo.environment["PAINTAPP_EVIDENCE_DIR"], let data = image.pngData() {
            try? data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
        let attachment = XCTAttachment(image: image); attachment.name = name
        attachment.lifetime = .keepAlways; add(attachment)
    }

    /// **The lift's cost against the canvas's size** (LIQUIFY.md §5, §8.3; owner, Dec 7: *"why does liquify latency scale
    /// with canvas size?"*): the same gestures lifted on a 2048² and a 5000² cel, the sizes interleaved, timed through
    /// `CelPixelSnapshot.liquified(by:)`, the production call the lift's lane makes. Two strokes: §6's ordinary one (a
    /// 100-point Round Soft grab dragged 1,000 points) and §8.1's long one (300 points over 1,500), at a quarter, half
    /// and all of its dabs — every one inside 2048², so the two sizes move the same pixels. Also the checkpoints: a lift
    /// cancelled at once (the map alone) and after its first tile. `processFirstMs` is the first lift this process made
    /// at all, after the engine the app builds at launch — run the test alone for it to be the first lift after launch.
    func testTiledLiftCostByCanvasSize() throws {
        try XCTSkipUnless(bench, "explicit lift timing at 2048² and 5000²")
        // What the app does at launch (`MetalWarpEngine.warmUp`), timed on its own: the pipelines' compile, which the
        // first lift of a process paid before (LIQUIFY.md §8.4). Run the test alone for it to be the process's first.
        let engineStart = CACurrentMediaTime()
        XCTAssertNotNil(MetalWarpEngine.shared)
        print(String(format: "LIQUIFY ENGINE buildMs=%.1f", (CACurrentMediaTime() - engineStart) * 1000))
        var processFirst: Double?
        let strokes = [("ordinary", deformation(.push, size: 100, points: line(from: CGPoint(x: 600, y: 900), to: CGPoint(x: 1600, y: 1100)))),
                       ("long", deformation(.push, size: 300, points: line(from: CGPoint(x: 250, y: 1000), to: CGPoint(x: 1750, y: 1000))))]
        let snapshots = try [2048, 5000].map { side -> (Int, CelPixelSnapshot) in
            let size = CGSize(width: side, height: side)
            return (side, try XCTUnwrap(CelPixelSnapshot(capturing: nil, baked: picture(size), size: size)))
        }
        for round in 1...2 {
            for (name, definition) in strokes {
                // The gesture's dabs with the pen's sites, as the live walk hands them to the session's field.
                let collector = BrushStamper.CollectingDabTarget(tracksSites: true)
                var walk = BrushStamper.LiveWalk(seed: definition.seed)
                for sample in definition.path.samples {
                    walk.stamp(to: sample, into: collector, brush: definition.brush, color: .white, brushSize: definition.size)
                }
                walk.finish(into: collector, brush: definition.brush, color: .white, brushSize: definition.size)
                let all = collector.drain()
                for fraction in name == "ordinary" ? [1.0] : [0.25, 0.5, 1.0] {
                    let count = max(1, Int(Double(all.count) * fraction))
                    let field = LiquifyField(mode: .push, power: 1, selection: nil, texture: definition.brush.texture)
                    field.append(Array(all.prefix(count)))
                    let tiles = try XCTUnwrap(LiquifyDabs.makeMap(for: field, in: .identity)).rect
                    for (side, snapshot) in snapshots {
                        var takes: [Double] = []
                        for _ in 0..<5 {
                            try autoreleasepool {
                                let start = CACurrentMediaTime()
                                guard case .moved = snapshot.liquified(by: field) else { return XCTFail("\(name): the lift moved pixels") }
                                takes.append(CACurrentMediaTime() - start)
                                if processFirst == nil { processFirst = takes[0] }
                            }
                        }
                        var mapOnly = 0.0
                        autoreleasepool {
                            let start = CACurrentMediaTime()
                            let outcome = snapshot.liquified(by: field, isCancelled: { true })
                            mapOnly = CACurrentMediaTime() - start
                            if case .cancelled = outcome {} else { XCTFail("\(name): a lift cancelled at once answers cancelled") }
                        }
                        var checks = 0, stopped = 0.0
                        autoreleasepool {
                            let start = CACurrentMediaTime()
                            let outcome = snapshot.liquified(by: field, isCancelled: { checks += 1; return checks > 2 })
                            stopped = CACurrentMediaTime() - start
                            if case .cancelled = outcome {} else { XCTFail("\(name): a cancelled lift answers cancelled") }
                        }
                        let warm = takes.dropFirst().sorted()
                        print(String(format: "LIQUIFY LIFT round=%d canvas=%d %@ dabs=%d/%d mapRect=%dx%d processFirstMs=%.1f firstMs=%.1f warmMedianMs=%.1f warmRangeMs=%.1f...%.1f cancelledAtOnceMs=%.1f cancelledAfterFirstTileMs=%.1f",
                                     round, side, name, count, all.count, Int(tiles.width), Int(tiles.height),
                                     (processFirst ?? 0) * 1000, takes[0] * 1000, warm[warm.count / 2] * 1000,
                                     warm.first! * 1000, warm.last! * 1000, mapOnly * 1000, stopped * 1000))
                    }
                }
            }
        }
    }

    /// **L3's live tick at 5000²** (LIQUIFY.md §5, §9.2): the long stroke of `testTiledLiftCostByCanvasSize` — Round
    /// Soft 300, a 100 % grab over 1,500 px — through `LiquifyLive` on the iPad 9's landscape screen at fit (1620² grid,
    /// 0.324 texels a point), two dabs a tick. A tick is what the live lane does: the touch side's offer, the batch
    /// into the map, the dirty rectangle's resample and readback, and the image the presenter is handed. Two passes,
    /// each reporting its first, middle and last third, so a cost that grows with the stroke shows as a rising row.
    func testLiveTickAt5000Squared() throws {
        try XCTSkipUnless(bench, "explicit 5000² live tick timing")
        let size = CGSize(width: 5000, height: 5000)
        let definition = deformation(.push, size: 300, points: line(from: CGPoint(x: 1800, y: 2500), to: CGPoint(x: 3300, y: 2500)))
        let collector = BrushStamper.CollectingDabTarget(tracksSites: true)
        var walk = BrushStamper.LiveWalk(seed: definition.seed)
        for sample in definition.path.samples {
            walk.stamp(to: sample, into: collector, brush: definition.brush, color: .white, brushSize: definition.size)
        }
        walk.finish(into: collector, brush: definition.brush, color: .white, brushSize: definition.size)
        let all = collector.drain()
        let grid = try XCTUnwrap(LiquifyLive.grid(visible: CGRect(origin: .zero, size: size), canvas: size,
                                                  pixelsPerPoint: 1620 / 5000))
        let side = Int((grid.region.width * grid.scale).rounded(.up))
        var source = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side { for x in 0..<side where (x / 20 + y / 20) % 2 == 0 {
            let i = (y * side + x) * 4
            source[i] = 40; source[i + 1] = 60; source[i + 2] = 160; source[i + 3] = 255
        } }
        for pass in ["A", "B"] {
            let live = try XCTUnwrap(LiquifyLive(region: grid.region, scale: grid.scale, picture: source, bridge: nil))
            let field = LiquifyField(mode: .push, power: 1, selection: nil, texture: definition.brush.texture)
            var ticks: [Double] = []
            var index = 0
            while index < all.count {
                let next = min(all.count, index + 2)
                try autoreleasepool {
                    let start = CACurrentMediaTime()
                    field.append(Array(all[index..<next]))
                    live.offer(field)
                    XCTAssertNotNil(live.advance())
                    _ = try XCTUnwrap(live.image())
                    ticks.append(CACurrentMediaTime() - start)
                }
                index = next
            }
            XCTAssertEqual(live.appliedCount, all.count)
            let third = ticks.count / 3
            func median(_ part: ArraySlice<Double>) -> Double { let s = part.sorted(); return s[s.count / 2] * 1000 }
            print(String(format: "LIQUIFY LIVE TICK 5000 pass=%@ grid=%dx%d dabs=%d ticks=%d firstTickMs=%.1f medianMs first/middle/last third=%.2f/%.2f/%.2f maxAfterFirstMs=%.2f",
                         pass, live.width, live.height, all.count, ticks.count, ticks[0] * 1000,
                         median(ticks.dropFirst().prefix(third)), median(ticks.dropFirst(third).prefix(third)),
                         median(ticks.suffix(third)), (ticks.dropFirst().max() ?? 0) * 1000))
        }
    }

    /// **The live lane through the app's own path at 5000²** (LIQUIFY.md §8.2, L3): the manager's session, the
    /// scheduler's `liquify picture` lane and its landing, and the lift on its own lane — the stroke of
    /// `testLiveTickAt5000Squared` (Round Soft 300, a 100 % grab over 1,500 points) fed a sample at a time at 120 Hz on
    /// a 5000² raster cel seen whole on the iPad 9's screen. A picture's lane time is the scheduler's own measure
    /// (`Scheduler.stats.lastAnswer`, whole ms); main's time is each `holdLiquify` and the `commitLiquify` call.
    @MainActor
    func testLiveTickThroughTheManagerAt5000Squared() throws {
        try XCTSkipUnless(bench, "explicit 5000² in-app live tick timing")
        let size = CGSize(width: 5000, height: 5000)
        let image = picture(size)
        for pass in ["A", "B"] {
            try autoreleasepool {
                let manager = CanvasFixture.manager()
                manager.canvasSize = size
                manager.layers[0].cels[0].raster = try CanvasFixture.rasterTexture(image, size: size, strokeCount: 1)
                manager.history.removeAll()
                var ticks: [Int] = []
                manager.onHeldPictureMoved = { [weak manager] in
                    guard manager?.liveCelContentEdits.first?.liquify != nil,
                          let last = Scheduler.shared.stats.lastAnswer, last.name == "liquify picture" else { return }
                    ticks.append(last.ranMs)
                }
                let profile = ToolProfile(preset: BrushLibrary.roundSoft, size: 300, opacity: 1)
                var session = try XCTUnwrap(manager.beginLiquify(layerID: manager.layers[0].id, profile: profile, size: 300,
                    seed: 5, screen: (visible: CGRect(origin: .zero, size: size), pixelsPerPoint: 1620 / 5000)))
                let live = try XCTUnwrap(session.live)
                var walk = BrushStamper.LiveWalk(seed: 5)
                let collector = BrushStamper.CollectingDabTarget(tracksSites: true)
                var mainMs: [Double] = [], walkMs: [Double] = []
                for point in line(from: CGPoint(x: 1800, y: 2500), to: CGPoint(x: 3300, y: 2500)) {
                    let sample = VectorSample(point: point)
                    let walkStart = CACurrentMediaTime()
                    session.samples.append(sample)
                    walk.stamp(to: sample, into: collector, brush: profile.preset, color: .white, brushSize: 300)
                    session.include(collector.drain())
                    let start = CACurrentMediaTime()
                    manager.holdLiquify(&session)
                    mainMs.append((CACurrentMediaTime() - start) * 1000)
                    walkMs.append((start - walkStart) * 1000)
                    RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 120))
                }
                walk.finish(into: collector, brush: profile.preset, color: .white, brushSize: 300)
                session.include(collector.drain())
                manager.holdLiquify(&session)
                let caughtUp = NSPredicate { _, _ in live.appliedCount == session.field.steps.count }
                wait(for: [XCTNSPredicateExpectation(predicate: caughtUp, object: nil)], timeout: 30)
                // The landing's own callback, not a predicate's poll (which wakes about once a second).
                let landed = expectation(description: "the lift lands")
                var landedAt = 0.0
                manager.onHeldPictureMoved = { [weak manager] in
                    guard manager?.heldLiquify == nil, landedAt == 0 else { return }
                    landedAt = CACurrentMediaTime(); landed.fulfill()
                }
                let liftStart = CACurrentMediaTime()
                manager.commitLiquify(session)
                let commitMainMs = (CACurrentMediaTime() - liftStart) * 1000
                wait(for: [landed], timeout: 60)
                let liftWallMs = (landedAt - liftStart) * 1000
                let lift = Scheduler.shared.stats.lastAnswer
                XCTAssertEqual(manager.history.undoStack.map(\.label), [.liquify], "the lift lands as one undo step")
                let steady = Array(ticks.dropFirst())
                let third = max(1, steady.count / 3)
                func mean(_ part: ArraySlice<Int>) -> Double { part.isEmpty ? 0 : Double(part.reduce(0, +)) / Double(part.count) }
                func median(_ part: ArraySlice<Int>) -> Int { let s = part.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
                let sortedMain = mainMs.sorted(), sortedWalk = walkMs.sorted()
                let slowest = mainMs.firstIndex(of: sortedMain.last ?? 0) ?? -1
                print(String(format: "LIQUIFY APP TICK 5000 pass=%@ grid=%dx%d dabs=%d samples=%d pictures=%d firstTickMs=%d "
                             + "laneMs median first/middle/last third=%d/%d/%d mean=%.2f/%.2f/%.2f max=%d "
                             + "mainHoldMs median=%.3f max=%.3f (sample %d) over2ms=%d walkMs median=%.3f max=%.3f "
                             + "commitMainMs=%.3f liftLaneMs=%d liftWallMs=%.1f",
                             pass, live.width, live.height, session.field.steps.count, mainMs.count, ticks.count, ticks.first ?? -1,
                             median(steady.prefix(third)), median(steady.dropFirst(third).prefix(third)), median(steady.suffix(third)),
                             mean(steady.prefix(third)), mean(steady.dropFirst(third).prefix(third)), mean(steady.suffix(third)),
                             steady.max() ?? -1, sortedMain[sortedMain.count / 2], sortedMain.last ?? 0, slowest,
                             mainMs.filter { $0 > 2 }.count, sortedWalk[sortedWalk.count / 2], sortedWalk.last ?? 0, commitMainMs,
                             lift?.name == "liquify lift" ? lift!.ranMs : -1, liftWallMs))
                if pass == "A", let result = try? manager.layers[0].cels[0].raster.renderToUIImage().get() {
                    png(image, "app-5000-before"); png(result, "app-5000-after")
                }
            }
        }
    }

    /// **The first live answer, piece by piece**, on playcheck's shape: a vector layer at 5000² whose picture stands,
    /// seen whole at the owner's fit (1,400² grid). The touch-down picture, the admission, the first tick (textures,
    /// upload, map, resample) and the image the presenter is handed — the first `liquify picture` answer is their sum,
    /// and R1's deadline is 100 ms (`JobClass.answerDeadline`).
    @MainActor
    func testTheFirstLiveAnswerByPieceAt5000Squared() throws {
        try XCTSkipUnless(bench, "explicit 5000² first-answer timing")
        let size = CGSize(width: 5000, height: 5000)
        for pass in 1...4 {
            try autoreleasepool {
                let manager = CanvasFixture.manager()
                manager.canvasSize = size
                manager.addVectorLayer()
                let layer = manager.layers[1], canvas = try XCTUnwrap(layer.cels[0].vector)
                for row in 0..<60 {
                    let y = CGFloat(200 + 75 * row)
                    canvas.addStroke(VectorStroke(brush: BrushLibrary.roundSoft, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 18, opacity: 1,
                        samples: StrokeSamples(line(from: CGPoint(x: 300, y: y), to: CGPoint(x: 4700, y: y + 40), every: 6)
                            .map { VectorSample(point: $0) }, channels: .pressureOnly)))
                }
                XCTAssertNotNil(canvas.render(quality: .full), "PREMISE: the layer's picture stands")
                manager.history.removeAll()
                let profile = ToolProfile(preset: BrushLibrary.roundSoft, size: 120, opacity: 1)
                var session = try XCTUnwrap(manager.beginLiquify(layerID: layer.id, profile: profile, size: 120, seed: 5,
                    screen: (visible: CGRect(origin: .zero, size: size), pixelsPerPoint: 1400 / 5000)))
                let live = try XCTUnwrap(session.live), source = try XCTUnwrap(session.source)
                var walk = BrushStamper.LiveWalk(seed: 5)
                let collector = BrushStamper.CollectingDabTarget(tracksSites: true)
                for point in line(from: CGPoint(x: 2500, y: 2500), to: CGPoint(x: 2530, y: 2500)) {
                    let sample = VectorSample(point: point)
                    session.samples.append(sample)
                    walk.stamp(to: sample, into: collector, brush: profile.preset, color: .white, brushSize: 120)
                }
                session.include(collector.drain())
                var t = CACurrentMediaTime()
                func lap() -> Double { let now = CACurrentMediaTime(); defer { t = now }; return (now - t) * 1000 }
                let pixels = try XCTUnwrap(session.touchDownPicture(for: live, from: source)); let touchDown = lap()
                XCTAssertTrue(live.prepare(picture: pixels)); let prepare = lap()
                live.offer(session.field); _ = try XCTUnwrap(live.advance()); let tick = lap()
                _ = try XCTUnwrap(live.image()); let image = lap()
                print(String(format: "LIQUIFY FIRST ANSWER pass=%d grid=%dx%d route=%@ touchDownMs=%.1f prepareMs=%.1f "
                             + "firstTickMs=%.1f imageMs=%.1f sumMs=%.1f", pass, live.width, live.height,
                             LiquifyTouchDownClock.route, touchDown, prepare, tick, image, touchDown + prepare + tick + image))
                manager.endLiveEdit()
            }
        }
    }

    /// **Before/after pictures** at the iPad 9's landscape canvas (1080 × 810 pt): a 100 % grab, a 50 % grab, Pinch
    /// and Twirl, through the production commit. Written to `PAINTAPP_EVIDENCE_DIR` when set, and attached.
    func testEvidencePicturesAtIPad9Landscape() throws {
        try XCTSkipUnless(bench, "explicit evidence pictures")
        let size = CGSize(width: 1080, height: 810)
        let before = picture(size)
        png(before, "before")
        let snapshot = try XCTUnwrap(CelPixelSnapshot(capturing: nil, baked: before, size: size))
        let disc = CGPoint(x: 540, y: 405)
        let cases: [(String, LiquifyDeformation)] = [
            ("grab-100", deformation(.push, size: 160, points: line(from: disc, to: CGPoint(x: 700, y: 250)))),
            ("grab-50", deformation(.push, power: 0.5, size: 160, points: line(from: disc, to: CGPoint(x: 700, y: 250)))),
            ("pinch", deformation(.pinch, size: 220, points: Array(repeating: CGPoint(x: 324, y: 405), count: 40))),
            ("twirl", deformation(.twirl, size: 260, points: Array(repeating: CGPoint(x: 756, y: 405), count: 40)))]
        for (name, definition) in cases {
            let field = LiquifyField(definition)
            guard case .moved(_, let source?) = snapshot.liquified(by: field) else { return XCTFail("\(name): moved nothing") }
            let image = try source.resolveImage().get()
            png(image, "after-" + name)
            print("LIQUIFY EVIDENCE \(name) dabs=\(field.steps.count)")
        }
    }

    /// Cost of the current point-only vector path (`LiquifyField.mapping`), separate from the
    /// raster inverse benchmark above. Geometry and rendering are prepared outside the timed loop;
    /// each warm take maps the same canonical vector strokes through one immutable field.
    func testPointOnlyVectorLiquifyCostsCanonicalStrokeMapping() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PAINTAPP_BENCH"] == "1",
                          "explicit point-only vector sizing run")
        let size = CGSize(width: 1024, height: 512)
        let brush = TestBrushes.hardRound
        let color = CodableColor(red: 0.12, green: 0.34, blue: 0.78, alpha: 1)
        let strokes: [VectorStroke] = (0..<80).map { row in
            let y = CGFloat(120 + row * 7)
            let points = (0..<32).map { step in
                CGPoint(x: CGFloat(250 + step * 15), y: y)
            }
            return VectorStroke(brush: brush, color: color, size: 5, opacity: 0.85,
                                samples: StrokeSamples(points: points), seed: UInt64(row + 1))
        }
        // This distant stroke is a real unaffected control: it is rendered in both pictures but
        // lies outside the field's support.
        let control = VectorStroke(brush: brush, color: color, size: 5, opacity: 0.85,
            samples: StrokeSamples(points: [CGPoint(x: 840, y: 80), CGPoint(x: 930, y: 80)]), seed: 991)
        let original: [VectorElement] = (strokes + [control]).map(VectorElement.stroke)
        let definition = LiquifyDeformation(brush: brush, size: 80, power: 1, mode: .push, seed: 42,
            samples: StrokeSamples(points: [CGPoint(x: 240, y: 256), CGPoint(x: 780, y: 256)]))
        let field = LiquifyField(definition)
        XCTAssertFalse(field.isEmpty, "PREMISE: the point-only fixture has a nonempty push field")
        XCTAssertEqual(strokes.reduce(0) { $0 + $1.samples.positions.count }, 2560,
                       "PREMISE: the cost fixture contains 2,560 stored stroke points")

        let warm = VectorWarp.mapping(original, through: field)
        XCTAssertEqual(warm.count, original.count)
        var takes: [Double] = []
        var mapped = warm
        for _ in 0..<4 {
            let start = CACurrentMediaTime()
            mapped = VectorWarp.mapping(original, through: field)
            takes.append(CACurrentMediaTime() - start)
        }

        let changed = zip(original, mapped).filter { !$0.0.hasSameGeometry(as: $0.1) }
        XCTAssertGreaterThan(changed.count, 0, "PREMISE: the canonical stroke geometry crosses the push field")
        XCTAssertTrue(mapped.last?.hasSameGeometry(as: original.last ?? .stroke(control)) == true,
                      "the distant control stroke keeps its exact source geometry")
        for (before, after) in zip(original, mapped) {
            guard case let .stroke(old) = before, case let .stroke(new) = after else {
                XCTFail("point-only mapping must leave element kinds intact"); continue
            }
            XCTAssertEqual(new.id, old.id)
            XCTAssertEqual(new.brushRef, old.brushRef, "Liquify changes points, not the brush/material")
            XCTAssertEqual(new.color, old.color)
            XCTAssertEqual(new.size, old.size, "the rendered stroke width is unchanged")
            XCTAssertEqual(new.opacity, old.opacity)
        }

        let beforeImage = try XCTUnwrap(VectorCanvas(size: size, elements: original).render()?.cgImage)
        let afterImage = try XCTUnwrap(VectorCanvas(size: size, elements: mapped).render()?.cgImage)
        let before = try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(beforeImage, width: beforeImage.width,
                                                                              height: beforeImage.height))
        let after = try XCTUnwrap(CoreGraphicsCompositor.premultipliedBytes(afterImage, width: afterImage.width,
                                                                             height: afterImage.height))
        XCTAssertNotEqual(before, after, "the mapped point changes reach the normal vector renderer")
        let controlRect = CGRect(x: 830, y: 70, width: 110, height: 20)
        var controlDifferences = 0, controlInkPixels = 0
        for y in Int(controlRect.minY)..<Int(controlRect.maxY) {
            for x in Int(controlRect.minX)..<Int(controlRect.maxX) {
                let offset = (y * beforeImage.width + x) * 4
                if before[offset + 3] != 0 { controlInkPixels += 1 }
                if !before[offset..<(offset + 4)].elementsEqual(after[offset..<(offset + 4)]) {
                    controlDifferences += 1
                }
            }
        }
        XCTAssertGreaterThan(controlInkPixels, 0, "PREMISE: the unchanged control stroke is visible in the source picture")
        XCTAssertEqual(controlDifferences, 0, "pixels on the unaffected control stroke remain byte-exact")
        let sorted = takes.sorted()
        print(String(format: "LIQUIFY VECTOR POINTS strokes=%d storedPoints=2560 fieldSteps=%d fieldBytes=%d changedStrokes=%d warmMsMedian=%.3f rangeMs=%.3f...%.3f",
            original.count, field.steps.count, field.retainedByteCount, changed.count,
            sorted[sorted.count / 2] * 1000, sorted.first! * 1000, sorted.last! * 1000))
        for (name, image) in [("before", beforeImage), ("after", afterImage)] {
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            attachment.name = "liquify-vector-points-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }


}
