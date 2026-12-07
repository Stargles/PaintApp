import XCTest
import CoreGraphics
import UIKit
import QuartzCore

/// **Puppet's P5 gates** (PUPPET_WARP.md §7.5): a pin drag through the app's own path at the owner's 5000² scene —
/// the manager's session, the scheduler's `puppet bend` lane and its landing — for a raster piece and for a vector
/// one. Excluded from the filename-selected fast tier; opt in with `PAINTAPP_BENCH=1` in the runner's environment
/// (`TEST_RUNNER_PAINTAPP_BENCH=1 xcodebuild test …`). Every figure prints; read them with the Mac's CPU idle
/// recorded alongside, and label them MEASURED with the machine they ran on.
///
/// What is timed: **main** — each `dragPuppetPin` call (one frame of a 120 Hz drag), the commit call, and the
/// longest main run-loop pass while the lane's answers land (`MainPasses`, the landing closures' own work);
/// **off main** — each `puppet bend` job's run time (the scheduler's measure, whole ms), the session's first job
/// (pixels read, mesh built — entering Puppet), and the commit's job (settled solve + the canvas-resolution
/// picture); and the wall time from the commit to the piece being down.
final class PuppetBench: XCTestCase {
    private var bench: Bool { ProcessInfo.processInfo.environment["PAINTAPP_BENCH"] == "1" }
    private let size = CGSize(width: 5000, height: 5000)
    /// The arm both scenes bend: 3000 × 300 pt across the middle, held at its left end, pulled up at its right.
    private let arm = CGRect(x: 1000, y: 2350, width: 3000, height: 300)
    private var held: CGPoint { CGPoint(x: arm.minX + 100, y: arm.midY) }
    private var end: CGPoint { CGPoint(x: arm.maxX - 100, y: arm.midY) }
    private var target: CGPoint { CGPoint(x: arm.maxX - 500, y: arm.midY - 1000) }
    /// The iPad 9 shows a 5000² canvas whole at about 1620 device pixels across.
    private let screenPixelsPerPoint: CGFloat = 1620 / 5000

    /// **Main's spans of work** while recording: the time between two consecutive run-loop activities, leaving out a
    /// sleep (`beforeWaiting` → `afterWaiting`) and the bench's own code between two nested runs (`exit` → `entry`).
    /// A landing closure, a set-down, a timer — each is inside one span.
    private final class MainPasses {
        private var observer: CFRunLoopObserver?
        private var last: (activity: CFRunLoopActivity, at: Double)?
        private(set) var passesMs: [Double] = []
        var recording = false

        init() {
            observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, 0) { [weak self] _, activity in
                guard let self else { return }
                let now = CACurrentMediaTime()
                if self.recording, let last = self.last, last.activity != .beforeWaiting, last.activity != .exit {
                    self.passesMs.append((now - last.at) * 1000)
                }
                self.last = (activity, now)
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        func stop() { if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) } }
        func reset() { passesMs = []; last = nil }
        var maxMs: Double { passesMs.max() ?? 0 }
        func over(_ ms: Double) -> Int { passesMs.filter { $0 > ms }.count }
    }

    /// What the lane answered while a block ran: each `puppet bend` job's run time, and the cancelled count.
    private struct Lane {
        var ranMs: [Int] = []
        var landedBefore = Scheduler.shared.stats.landed
        let cancelledBefore = Scheduler.shared.stats.cancelled
        let lateBefore = Scheduler.shared.stats.lateByName["puppet bend"] ?? 0

        mutating func note() {
            let stats = Scheduler.shared.stats
            guard stats.landed != landedBefore else { return }
            landedBefore = stats.landed
            if let last = stats.lastAnswer, last.name == "puppet bend" { ranMs.append(last.ranMs) }
        }
        var cancelled: Int { Scheduler.shared.stats.cancelled - cancelledBefore }
        var late: Int { (Scheduler.shared.stats.lateByName["puppet bend"] ?? 0) - lateBefore }
    }

    @MainActor
    private func spin(_ lane: inout Lane, timeout: TimeInterval = 60, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !done(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
            lane.note()
        }
        XCTAssertTrue(done(), "the lane never landed")
    }

    @MainActor
    private func tapPin(_ manager: CanvasManager, at point: CGPoint) {
        XCTAssertTrue(manager.puppetGestureBegan())
        manager.dropPuppetPin(at: point)
        manager.puppetGestureEnded()
    }

    /// The pins, the 3 s drag at 120 Hz and the commit, timed; prints one line.
    @MainActor
    private func bendAndCommit(_ manager: CanvasManager, kind: String, pass: String, isDown: () -> Bool) throws {
        let passes = MainPasses()
        defer { passes.stop() }
        var enter = Lane()
        tapPin(manager, at: held)
        spin(&enter) { manager.puppet?.latest != nil && !manager.puppetPictures.isBusy }
        let enterMs = enter.ranMs.first ?? -1
        tapPin(manager, at: end)
        spin(&enter) { manager.puppet?.pins.count == 2 && !manager.puppetPictures.isBusy }
        XCTAssertEqual(manager.puppet?.pins.count, 2, "both pins on ink")
        let pin = try XCTUnwrap(manager.puppet?.pins.last?.id)

        var drag = Lane()
        passes.reset(); passes.recording = true
        XCTAssertTrue(manager.puppetGestureBegan())
        var mainMs: [Double] = []
        let frames = 360
        for k in 1...frames {
            let f = CGFloat(k) / CGFloat(frames)
            let point = CGPoint(x: end.x + (target.x - end.x) * f, y: end.y + (target.y - end.y) * f)
            let start = CACurrentMediaTime()
            manager.dragPuppetPin(pin, to: point)
            mainMs.append((CACurrentMediaTime() - start) * 1000)
            let next = Date().addingTimeInterval(1.0 / 120)
            while Date() < next { RunLoop.main.run(until: next); drag.note() }
        }
        manager.puppetGestureEnded()
        spin(&drag) { manager.puppet?.latest?.settled == true && !manager.puppetPictures.isBusy }
        passes.recording = false
        let dragPassMax = passes.maxMs, dragPassesOver4 = passes.over(4)

        if let work = manager.puppet?.work, let rig = work.rig, let raster = work.raster {
            // The raster tick's two halves, each five times on this thread: the CPU map producer and the whole
            // picture (map + GPU Lanczos resample + readback), at the screen's scale and at the commit's.
            for scale in [screenPixelsPerPoint, 1] {
                var mapMs: [Double] = [], pictureMs: [Double] = []
                var texels = 0
                for _ in 0..<5 {
                    let t0 = CACurrentMediaTime()
                    let map = LatticeWarpMap.make(rest: rig.rest, bent: rig.current, scale: scale, toSource: raster.toSource)
                    let t1 = CACurrentMediaTime()
                    _ = raster.picture(rest: rig.rest, bent: rig.current, scale: scale)
                    let t2 = CACurrentMediaTime()
                    mapMs.append((t1 - t0) * 1000); pictureMs.append((t2 - t1) * 1000)
                    texels = map.map { Int($0.rect.width * $0.rect.height) } ?? 0
                }
                print(String(format: "PUPPET raster 5000 pass=%@ tick split scale=%.3f texels=%d mapMs median=%.2f pictureMs median=%.2f",
                             pass, scale, texels, mapMs.sorted()[2], pictureMs.sorted()[2]))
            }
        }

        var commit = Lane()
        passes.reset(); passes.recording = true
        let commitStart = CACurrentMediaTime()
        manager.commitPuppet()
        let commitMainMs = (CACurrentMediaTime() - commitStart) * 1000
        spin(&commit) { isDown() }
        let commitWallMs = (CACurrentMediaTime() - commitStart) * 1000
        passes.recording = false
        XCTAssertEqual(manager.history.undoStack.count, 1, "the bend is one step")

        let sortedMain = mainMs.sorted(), lane = drag.ranMs.sorted()
        func pct(_ a: [Int], _ p: Double) -> Int { a.isEmpty ? -1 : a[min(a.count - 1, Int(Double(a.count) * p))] }
        print(String(format: "PUPPET %@ 5000 pass=%@ enterLaneMs=%d drag: calls=%d mainMs median=%.3f max=%.3f "
                     + "answers=%d laneMs median=%d p90=%d max=%d cancelled=%d late=%d mainPassMaxMs=%.2f passesOver4ms=%d | "
                     + "commit: mainMs=%.3f laneMs=%@ wallMs=%.1f mainPassMaxMs=%.2f",
                     kind, pass, enterMs, mainMs.count, sortedMain[sortedMain.count / 2], sortedMain.last ?? 0,
                     lane.count, pct(lane, 0.5), pct(lane, 0.9), lane.last ?? -1, drag.cancelled, drag.late,
                     dragPassMax, dragPassesOver4, commitMainMs,
                     commit.ranMs.map(String.init).joined(separator: "+"), commitWallMs, passes.maxMs))
    }

    /// **Raster Puppet at 5000²**: a raster cel holding the arm (stripes, so every block is ink), lifted whole by
    /// Move; the live picture at the iPad 9's screen resolution; the commit at canvas resolution, set down as the
    /// Move's one step.
    @MainActor
    func testRasterPinDragThroughTheManagerAt5000Squared() throws {
        try XCTSkipUnless(bench, "explicit 5000² raster Puppet timing")
        let image = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { ctx in
            UIColor(red: 0.15, green: 0.2, blue: 0.45, alpha: 1).setFill()
            ctx.fill(arm)
            UIColor(red: 0.9, green: 0.4, blue: 0.2, alpha: 1).setFill()
            for x in stride(from: arm.minX, to: arm.maxX, by: 60) { ctx.fill(CGRect(x: x, y: arm.minY, width: 20, height: arm.height)) }
        }
        for pass in ["A", "B"] {
            try autoreleasepool {
                let manager = CanvasFixture.manager()
                manager.canvasSize = size
                manager.layers[0].cels[0].raster = try CanvasFixture.rasterTexture(image, size: size, strokeCount: 1)
                manager.history.removeAll()
                let liftStart = CACurrentMediaTime()
                manager.beginMove()
                let liftMainMs = (CACurrentMediaTime() - liftStart) * 1000
                manager.settleMove()
                let piece = try XCTUnwrap(manager.floatingPiece, "Move lifted the raster drawing")
                print(String(format: "PUPPET raster 5000 pass=%@ moveLiftMainMs=%.1f piece=%.0fx%.0f",
                             pass, liftMainMs, piece.baseSize.width, piece.baseSize.height))
                manager.puppetPicturePixelsPerPoint = screenPixelsPerPoint
                manager.setTransformMode(.puppet)
                XCTAssertTrue(manager.puppetIsLive)
                try bendAndCommit(manager, kind: "raster", pass: pass) { manager.floatingPiece == nil }
            }
        }
    }

    /// **Vector Puppet at 5000²**: a vector layer whose arm is 300 hatching strokes of 61 samples (18,300 points),
    /// lifted whole; each lane answer maps every point and is held in the cel's live window.
    @MainActor
    func testVectorPinDragThroughTheManagerAt5000Squared() throws {
        try XCTSkipUnless(bench, "explicit 5000² vector Puppet timing")
        for pass in ["A", "B"] {
            try autoreleasepool {
                let manager = CanvasFixture.manager()
                manager.canvasSize = size
                manager.addVectorLayer()
                let vector = try XCTUnwrap(manager.layers[manager.currentLayerIndex].cels[0].vector)
                for i in 0..<300 {
                    let x = arm.minX + CGFloat(i) * arm.width / 300
                    let samples = (0...60).map { j in
                        VectorSample(x: x + CGFloat(j) * 0.5, y: arm.minY + CGFloat(j) * arm.height / 60, pressure: 1)
                    }
                    vector.addStroke(VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                                                  color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 12,
                                                  opacity: 1, samples: StrokeSamples(samples, channels: .pressureOnly),
                                                  composite: .paint))
                }
                manager.history.removeAll()
                let liftStart = CACurrentMediaTime()
                XCTAssertTrue(manager.beginVectorWholeCelMove())
                let liftMainMs = (CACurrentMediaTime() - liftStart) * 1000
                print(String(format: "PUPPET vector 5000 pass=%@ moveLiftMainMs=%.1f strokes=300 points=18300", pass, liftMainMs))
                manager.setTransformMode(.puppet)
                XCTAssertTrue(manager.puppetIsLive)
                try bendAndCommit(manager, kind: "vector", pass: pass) { manager.puppet == nil && manager.vectorFloat == nil }
            }
        }
    }
}
