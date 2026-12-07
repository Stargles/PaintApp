import XCTest
import QuartzCore

/// **A2's scheduler trace** (FIGURE_3D.md §10 A2): a 3 s one-finger orbit of a selected figure through the manager's
/// own path — the numbers on main, the session's `3D view` lane rendering the free view at the owner's display size
/// (1080 × 810 pt at 2 px a point), each landing swapping the picture — and what main and the scheduler did meanwhile.
/// Excluded from the filename-selected fast tier; opt in with `PAINTAPP_BENCH=1`
/// (`TEST_RUNNER_PAINTAPP_BENCH=1 xcodebuild test …`). Every figure prints; label them MEASURED with the machine.
///
/// The gate: **main's spans ≤ 4 ms** (SCHEDULER rule 1's share of a frame) — both each orbit call (main writing
/// numbers) and every run-loop span while the lane's pictures land; **no late frame** — no main span over a 60 Hz
/// frame and no late `3D view` answer; **stale renders cancelled > 0** — requests a newer one replaced before they
/// ran, plus jobs the scheduler cancelled (rule 4).
@MainActor
final class Scene3DOrbitBench: XCTestCase {
    private var bench: Bool { ProcessInfo.processInfo.environment["PAINTAPP_BENCH"] == "1" }

    /// Main's spans of work: the time between consecutive run-loop activities, leaving out sleeps and the bench's
    /// own code between nested runs (`PuppetBench.MainPasses`' measure).
    private final class MainPasses {
        private var observer: CFRunLoopObserver?
        private var last: (activity: CFRunLoopActivity, at: Double)?
        private(set) var passesMs: [Double] = []
        private(set) var passesAt: [Double] = []
        var startedAt = CACurrentMediaTime()
        var recording = false

        init() {
            observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, 0) { [weak self] _, activity in
                guard let self else { return }
                let now = CACurrentMediaTime()
                if self.recording, let last = self.last, last.activity != .beforeWaiting, last.activity != .exit {
                    self.passesMs.append((now - last.at) * 1000)
                    self.passesAt.append(last.at - self.startedAt)
                }
                self.last = (activity, now)
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        func stop() { if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) } }
        var maxMs: Double { passesMs.max() ?? 0 }
        func longOnes(_ ms: Double) -> [(ms: Double, at: Double)] {
            zip(passesMs, passesAt).filter { $0.0 > ms }.map { (ms: $0.0, at: $0.1) }
        }
        func over(_ ms: Double) -> Int { passesMs.filter { $0 > ms }.count }
    }

    func testAThreeSecondOrbit() throws {
        try XCTSkipUnless(bench, "opt in with PAINTAPP_BENCH=1")
        let canvas = CGSize(width: 1080, height: 810)
        let manager = CanvasManager()
        manager.canvasSize = canvas
        XCTAssertTrue(manager.addScene3DLayer())
        manager.scene3DViewport = Scene3DViewport(window: CGRect(origin: .zero, size: canvas), pixelsPerPoint: 2)
        manager.selectPanelChanged(isOpen: true)
        manager.scene3DTapped(at: CGPoint(x: canvas.width / 2, y: canvas.height / 2))
        var deadline = Date().addingTimeInterval(30)
        while manager.scene3DShown == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let session = try XCTUnwrap(manager.scene3DSession, "PREMISE: the figure is selected")
        while session.lane.isBusy { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

        let stats = Scheduler.shared.stats
        let landedBefore = session.lane.landedCount
        let passes = MainPasses()
        defer { passes.stop() }
        var callsMs: [Double] = []
        passes.startedAt = CACurrentMediaTime()
        passes.recording = true
        let b0 = CACurrentMediaTime()
        manager.beginScene3DOrbit()
        let beginMs = (CACurrentMediaTime() - b0) * 1000
        let start = CACurrentMediaTime()
        while CACurrentMediaTime() - start < 3 {
            let t0 = CACurrentMediaTime()
            manager.orbitScene3D(by: CGVector(dx: 2, dy: 0.3))      // a finger at 240 pt/s, one report a 120 Hz frame
            callsMs.append((CACurrentMediaTime() - t0) * 1000)
            RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 120))
        }
        let e0 = CACurrentMediaTime()
        manager.endScene3DOrbit()
        let endMs = (CACurrentMediaTime() - e0) * 1000
        deadline = Date().addingTimeInterval(10)
        while session.lane.isBusy, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        passes.recording = false

        let after = Scheduler.shared.stats
        let landed = session.lane.landedCount - landedBefore
        let superseded = session.lane.supersededCount
        let cancelled = after.cancelled - stats.cancelled
        let late = (after.lateByName["3D view"] ?? 0) - (stats.lateByName["3D view"] ?? 0)
        let report = String(format: "Scene3DOrbitBench: %d orbit calls, max %.2f ms; main spans %d, max %.2f ms, >4 ms %d, "
                            + ">16.7 ms %d; pictures landed %d (%.1f/s); stale dropped %d + scheduler-cancelled %d; "
                            + "late 3D answers %d; begin %.2f ms, end %.2f ms; spans >4 ms at %@", callsMs.count, callsMs.max() ?? 0, passes.passesMs.count,
                            passes.maxMs, passes.over(4), passes.over(1000.0 / 60), landed, Double(landed) / 3,
                            superseded, cancelled, late, beginMs, endMs,
                            passes.longOnes(4).map { String(format: "%.1f@%.2fs", $0.ms, $0.at) }.joined(separator: " ") as NSString)
        print(report)
        let attachment = XCTAttachment(string: report)
        attachment.lifetime = .keepAlways
        add(attachment)

        XCTAssertGreaterThan(landed, 0, "the free view was drawn while the finger moved")
        XCTAssertLessThanOrEqual(callsMs.max() ?? 0, 4, "main writes numbers only")
        XCTAssertLessThanOrEqual(passes.maxMs, 4, "main's spans stay inside its share of a frame")
        XCTAssertEqual(passes.over(1000.0 / 60), 0, "no late frame")
        XCTAssertEqual(late, 0, "no late answer")
        XCTAssertGreaterThan(superseded + cancelled, 0, "stale renders are dropped, not finished")
        manager.leaveScene3D(.deselect)
    }
}
