import Combine
import XCTest
import QuartzCore

/// **A2's scheduler trace** (FIGURE_3D.md §10 A2): a 3 s one-finger orbit of a selected figure through the manager's
/// own path — the numbers on main, the session's `3D view` lane rendering the free view at the owner's display size
/// (1080 × 810 pt at 2 px a point), each landing swapping the picture — and what main and the scheduler did meanwhile.
/// Excluded from the filename-selected fast tier. It runs wherever it is selected and prints every figure (label them
/// MEASURED with the machine and its idle %); the wall-clock assertions are opted into with `PAINTAPP_BENCH=1`
/// (`TEST_RUNNER_PAINTAPP_BENCH=1 xcodebuild test …`), so a loaded Mac never fails a run (TESTING.md).
///
/// **A3's pose drag** (`testAThreeSecondPoseDrag`) is the same trace for a joint dot: both feet pinned, the right hand's
/// dot dragged for 3 s at 120 Hz through `moveScene3DPoseDrag`, the lane solving and drawing each move, and the lift
/// one undo step. Its gate is the orbit's.
///
/// **The manager is observed before the session, as the editor's is.** The first read of a fresh `CanvasManager`'s
/// `objectWillChange` builds Combine's publisher by walking every stored property — 74–229 ms on main in a Debug
/// simulator (MEASURED, Dec 7). In the app SwiftUI reads it when the editor opens (`DrawingView` observes the
/// manager), long before a 3D tap; a bench that skipped it paid it inside the first orbit, which is what the
/// "cold first orbit" spans of 96–222 ms were. The setup prints the cost it pays.
///
/// The gate: **main's spans ≤ 4 ms** (SCHEDULER rule 1's share of a frame) — both each orbit call (main writing
/// numbers) and every run-loop span while the lane's pictures land; **no late frame** — no main span over a 60 Hz
/// frame and no late `3D view` answer; **stale renders cancelled > 0** — requests a newer one replaced before they
/// ran, plus jobs the scheduler cancelled (rule 4).

// MARK: - `PAINTAPP_STACKS=1`: main's stack in a long span

/// **Main's backtrace whenever a recorded span passes 15 ms** (`PAINTAPP_STACKS_MS` sets another threshold) — `sample` and `xctrace --attach` see no stacks in a
/// simulator test runner (Dec 7), so a watchdog thread signals main and the handler takes `backtrace()`. A
/// diagnosis aid, opt-in, never a gate; how the "cold first orbit" spans were found to be the runner's own
/// accessibility load (`UIAccessibilityLoader`, `AX…Glue accessibilityInitializeBundle`) on the main queue.
private enum MainStacks {
    nonisolated(unsafe) static var frames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 256)
    nonisolated(unsafe) static var count: Int32 = 0
    nonisolated(unsafe) static var taken = false
    nonisolated(unsafe) static var lastActivity: Double = 0
    nonisolated(unsafe) static var watching = false
    nonisolated(unsafe) static var stacks: [String] = []
    nonisolated(unsafe) static var installed = false
    static var wanted: Bool { ProcessInfo.processInfo.environment["PAINTAPP_STACKS"] == "1" }
    static let thresholdSeconds = (ProcessInfo.processInfo.environment["PAINTAPP_STACKS_MS"].flatMap(Double.init) ?? 15) / 1000

    static func install() {
        guard wanted, !installed else { return }
        installed = true
        let main = pthread_self()
        signal(SIGUSR1) { _ in
            MainStacks.count = backtrace(MainStacks.frames, 256)
            MainStacks.taken = true
        }
        Thread {
            var sampledAt: Double = -1
            while true {
                usleep(2000)
                guard watching else { continue }
                let now = CACurrentMediaTime(), last = lastActivity
                guard now - last > thresholdSeconds, sampledAt != last else { continue }
                sampledAt = last
                taken = false
                pthread_kill(main, SIGUSR1)
                var spins = 0
                while !taken, spins < 500 { usleep(100); spins += 1 }
                guard taken, let symbols = backtrace_symbols(frames, count) else { continue }
                let lines = (0..<Int(count)).map { String(cString: symbols[$0]!) }
                free(symbols)
                stacks.append(String(format: "stuck %.1f ms:\n", (now - last) * 1000) + lines.joined(separator: "\n"))
            }
        }.start()
    }
}

@MainActor
final class Scene3DOrbitBench: XCTestCase {
    /// Whether the wall-clock gate is asserted (the figures print either way).
    private var gated: Bool { ProcessInfo.processInfo.environment["PAINTAPP_BENCH"] == "1" }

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
                MainStacks.lastActivity = now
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
        try threeSeconds("orbit", begin: { $0.beginScene3DOrbit() },
                         tick: { manager, _ in manager.orbitScene3D(by: CGVector(dx: 2, dy: 0.3)) },
                         end: { $0.endScene3DOrbit() })
    }

    /// **A5a's roll** (owner, Dec 7: *"two fingers also roll the camera"*): a pair turning 90°/s while it spreads and
    /// slides, through `navigateScene3D` at 120 Hz — the same gate.
    func testAThreeSecondTwoFingerRoll() throws {
        let centre = CGPoint(x: 540, y: 405)
        try threeSeconds("roll", begin: { $0.beginScene3DNavigation() },
                         tick: { manager, i in
                             let t = CGFloat(i) / 120
                             manager.navigateScene3D(pan: CGVector(dx: 20 * t, dy: -10 * t), scale: 1 + 0.1 * t,
                                                     turn: .pi / 2 * t, around: centre)
                         },
                         end: { $0.endScene3DNavigation() })
    }

    /// **A5b's dolly zoom** (owner, Dec 7): the rail's control held and moved 40 pt/s, through `dollyZoomScene3D` at
    /// 120 Hz — the same gate, and nothing published while held.
    func testAThreeSecondDollyZoom() throws {
        try threeSeconds("dolly zoom", begin: { $0.beginScene3DDollyZoom() },
                         tick: { manager, i in manager.dollyZoomScene3D(by: CGFloat(i) / 3) },
                         end: { $0.endScene3DDollyZoom() })
    }

    /// Drag the white centre across the picture and settle one move on lift.
    func testAThreeSecondGizmoDrag() throws {
        var origin = CGPoint.zero
        var steps = 0
        try threeSeconds("gizmo", begin: { manager in
            guard let centre = manager.scene3DSession?.handles?.origin else {
                return XCTFail("Move must expose the object's handles before a drag")
            }
            origin = centre
            steps = manager.history.undoStack.count
            manager.beginScene3DGrab(.handle(.centre), at: origin)
        }, tick: { manager, i in
            manager.moveScene3DGrab(to: CGPoint(x: origin.x + CGFloat(i) / 2, y: origin.y))
        }, end: { manager in
            manager.endScene3DGrab()
            XCTAssertEqual(manager.history.undoStack.count, steps + 1, "a drag is one undo step")
        })
    }

    private func threeSeconds(_ name: String, begin: (CanvasManager) -> Void, tick: (CanvasManager, Int) -> Void,
                              end: (CanvasManager) -> Void) throws {
        let canvas = CGSize(width: 1080, height: 810)
        MainStacks.install()
        let manager = CanvasManager()
        // What the editor's SwiftUI does when it opens (see the type's comment): observe the manager.
        let observed = CACurrentMediaTime()
        let observer = manager.objectWillChange.sink { _ in }
        defer { observer.cancel() }
        print(String(format: "Scene3DOrbitBench: observing the manager first cost %.1f ms (the editor's open, not the orbit)",
                     (CACurrentMediaTime() - observed) * 1000))
        manager.canvasSize = canvas
        XCTAssertTrue(manager.addScene3DLayer())
        manager.scene3DViewport = Scene3DViewport(window: CGRect(origin: .zero, size: canvas), pixelsPerPoint: 2)
        // The select path and the settle after it are watched too (BUGS.md: a cold span before the first orbit).
        MainStacks.lastActivity = CACurrentMediaTime()
        MainStacks.watching = true
        manager.toggleMove()
        var deadline = Date().addingTimeInterval(30)
        while manager.scene3DShown == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let session = try XCTUnwrap(manager.scene3DSession, "PREMISE: the figure is selected")
        while session.lane.isBusy { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

        // **The app is open and quiet before the first orbit** — the owner adds a figure, selects it, then turns it.
        // A bench that orbits at once measures what is still settling (`PAINTAPP_STACKS`, Dec 7): the test runner's
        // own accessibility load on its main queue in its first seconds. Wait for 1 s with no span over 4 ms after
        // selecting, and say how long it took (the timeline's flush for the layer just added falls in it, and names
        // its picture from numbers: `testTheMainThreadNamesAndReadsA3DPictureWithoutPosingIt`).
        let settle = MainPasses()
        settle.recording = true
        let settleStart = CACurrentMediaTime()
        var quietSince = settleStart
        while CACurrentMediaTime() - quietSince < 1, CACurrentMediaTime() - settleStart < 20 {
            let seen = settle.passesMs.count
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            if settle.passesMs.dropFirst(seen).contains(where: { $0 > 4 }) { quietSince = CACurrentMediaTime() }
        }
        settle.stop()
        print(String(format: "Scene3DOrbitBench: main quiet after %.2f s (largest span before: %.1f ms)",
                     CACurrentMediaTime() - settleStart - 1, settle.maxMs))
        for stack in MainStacks.stacks { print("Scene3DOrbitBench: main's stack before the orbit, " + stack) }
        MainStacks.stacks.removeAll()
        let stats = Scheduler.shared.stats
        let landedBefore = session.lane.landedCount
        let passes = MainPasses()
        defer { passes.stop() }
        var callsMs: [Double] = []
        passes.startedAt = CACurrentMediaTime()
        passes.recording = true
        MainStacks.lastActivity = CACurrentMediaTime()
        MainStacks.watching = true
        let b0 = CACurrentMediaTime()
        begin(manager)
        let beginMs = (CACurrentMediaTime() - b0) * 1000
        let start = CACurrentMediaTime()
        var ticks = 0
        while CACurrentMediaTime() - start < 3 {
            ticks += 1
            let t0 = CACurrentMediaTime()
            tick(manager, ticks)      // the orbit: a finger at 240 pt/s, one report a 120 Hz frame
            callsMs.append((CACurrentMediaTime() - t0) * 1000)
            RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 120))
        }
        let e0 = CACurrentMediaTime()
        end(manager)
        let endMs = (CACurrentMediaTime() - e0) * 1000
        deadline = Date().addingTimeInterval(10)
        while session.lane.isBusy, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        passes.recording = false

        let after = Scheduler.shared.stats
        let landed = session.lane.landedCount - landedBefore
        let superseded = session.lane.supersededCount
        let cancelled = after.cancelled - stats.cancelled
        let late = (after.lateByName["3D view"] ?? 0) - (stats.lateByName["3D view"] ?? 0)
        let report = String(format: "Scene3DOrbitBench: %d \(name) calls, max %.2f ms; main spans %d, max %.2f ms, >4 ms %d, "
                            + ">16.7 ms %d; pictures landed %d (%.1f/s); stale dropped %d + scheduler-cancelled %d; "
                            + "late 3D answers %d; begin %.2f ms, end %.2f ms; spans >4 ms at %@", callsMs.count, callsMs.max() ?? 0, passes.passesMs.count,
                            passes.maxMs, passes.over(4), passes.over(1000.0 / 60), landed, Double(landed) / 3,
                            superseded, cancelled, late, beginMs, endMs,
                            passes.longOnes(4).map { String(format: "%.1f@%.2fs", $0.ms, $0.at) }.joined(separator: " ") as NSString)
        MainStacks.watching = false
        print(report + "; scenes posed on main this process \(Scene3DRenderJob.Request.posedOnMain)")
        for stack in MainStacks.stacks { print("Scene3DOrbitBench: main's stack, " + stack) }
        MainStacks.stacks.removeAll()
        let attachment = XCTAttachment(string: report)
        attachment.lifetime = .keepAlways
        add(attachment)

        XCTAssertGreaterThan(landed, 0, "the live picture was drawn while the finger moved")
        // As in the pose trace, a fast renderer can finish every frame before the next move.
        if landed < callsMs.count {
            XCTAssertGreaterThan(superseded + cancelled, 0, "stale renders are dropped, not finished")
        }
        if gated {
            XCTAssertLessThanOrEqual(callsMs.max() ?? 0, 4, "main writes numbers only")
            XCTAssertLessThanOrEqual(passes.maxMs, 4, "main's spans stay inside its share of a frame")
            XCTAssertEqual(passes.over(1000.0 / 60), 0, "no late frame")
            XCTAssertEqual(late, 0, "no late answer")
        }
        manager.leaveScene3D(.deselect)
    }

    /// **A3's trace** (FIGURE_3D.md §10 A3): a 3 s drag of the right hand's dot through the manager's own path — main
    /// writes the finger's point, the lane solves (IK) and draws at the owner's display size, the lift writes the
    /// figure once — with both feet pinned so every answer also re-solves the legs. The same gate as the orbit's.
    func testAThreeSecondPoseDrag() throws {
        let canvas = CGSize(width: 1080, height: 810)
        MainStacks.install()
        let manager = CanvasManager()
        let observer = manager.objectWillChange.sink { _ in }
        defer { observer.cancel() }
        manager.canvasSize = canvas
        XCTAssertTrue(manager.addScene3DLayer())
        manager.scene3DViewport = Scene3DViewport(window: CGRect(origin: .zero, size: canvas), pixelsPerPoint: 2)
        manager.toggleMove()
        var deadline = Date().addingTimeInterval(30)
        while manager.scene3DShown == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let session = try XCTUnwrap(manager.scene3DSession, "PREMISE: the figure is selected")
        manager.setScene3DMode(.pose)   // the dots are Pose's (§5.8)
        deadline = Date().addingTimeInterval(30)
        while session.dots.isEmpty || session.lane.isBusy, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        for foot in Content3D.Side.allCases {
            manager.selectScene3DJoint(Mannequin.J.ankle(foot))
            manager.toggleScene3DPin()
        }
        XCTAssertEqual(session.editor.pins.count, 2, "PREMISE: both feet pinned")
        let hand = Hand.wrist(.right)
        let start = try XCTUnwrap(session.dots.first { $0.joint == hand }?.point, "PREMISE: the hand's dot is drawn")
        let quiet = CACurrentMediaTime()
        while CACurrentMediaTime() - quiet < 1 { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

        let stats = Scheduler.shared.stats
        let landedBefore = session.lane.landedCount, supersededBefore = session.lane.supersededCount
        let steps = manager.history.undoStack.count
        let passes = MainPasses()
        defer { passes.stop() }
        var callsMs: [Double] = []
        passes.startedAt = CACurrentMediaTime()
        passes.recording = true
        MainStacks.lastActivity = CACurrentMediaTime()
        MainStacks.watching = true
        let b0 = CACurrentMediaTime()
        manager.beginScene3DPoseDrag(joint: hand, at: start)
        let beginMs = (CACurrentMediaTime() - b0) * 1000
        let began = CACurrentMediaTime()
        var finger = start
        while CACurrentMediaTime() - began < 3 {
            let t = CACurrentMediaTime() - began
            // Up and out in a loop, a finger at ~150 pt/s, one report a 120 Hz frame.
            finger = CGPoint(x: start.x - 120 * sin(t * 2), y: start.y - 160 * (1 - cos(t * 2)) / 2)
            let t0 = CACurrentMediaTime()
            manager.moveScene3DPoseDrag(to: finger)
            callsMs.append((CACurrentMediaTime() - t0) * 1000)
            RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 120))
        }
        let e0 = CACurrentMediaTime()
        manager.endScene3DPoseDrag()
        let endMs = (CACurrentMediaTime() - e0) * 1000
        deadline = Date().addingTimeInterval(10)
        while session.held != nil || session.lane.isBusy, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        passes.recording = false

        let after = Scheduler.shared.stats
        let landed = session.lane.landedCount - landedBefore
        let superseded = session.lane.supersededCount - supersededBefore
        let cancelled = after.cancelled - stats.cancelled
        let late = (after.lateByName["3D view"] ?? 0) - (stats.lateByName["3D view"] ?? 0)
        let report = String(format: "Scene3DOrbitBench pose drag: %d move calls, max %.2f ms; main spans %d, max %.2f ms, "
                            + ">4 ms %d, >16.7 ms %d; pictures landed %d (%.1f/s); stale dropped %d + scheduler-cancelled %d; "
                            + "late 3D answers %d; begin %.2f ms, end %.2f ms; undo steps %d; spans >4 ms at %@",
                            callsMs.count, callsMs.max() ?? 0, passes.passesMs.count, passes.maxMs, passes.over(4),
                            passes.over(1000.0 / 60), landed, Double(landed) / 3, superseded, cancelled, late, beginMs,
                            endMs, manager.history.undoStack.count - steps,
                            passes.longOnes(4).map { String(format: "%.1f@%.2fs", $0.ms, $0.at) }.joined(separator: " ") as NSString)
        MainStacks.watching = false
        print(report + "; scenes posed on main this process \(Scene3DRenderJob.Request.posedOnMain)")
        for stack in MainStacks.stacks { print("Scene3DOrbitBench: main's stack, " + stack) }
        MainStacks.stacks.removeAll()
        let attachment = XCTAttachment(string: report)
        attachment.lifetime = .keepAlways
        add(attachment)

        XCTAssertGreaterThan(landed, 0, "the figure was drawn while the finger moved")
        // A render is stale only when a newer move overtook it: on a quiet Mac every move's picture lands in time (327
        // pictures for 326 moves, Dec 10) and there is nothing to drop, which is the rule kept, not broken.
        if landed < callsMs.count {
            XCTAssertGreaterThan(superseded + cancelled, 0, "stale renders are dropped, not finished")
        }
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "the drag is one undo step")
        if gated {
            XCTAssertLessThanOrEqual(callsMs.max() ?? 0, 4, "main writes numbers only")
            XCTAssertLessThanOrEqual(passes.maxMs, 4, "main's spans stay inside its share of a frame")
            XCTAssertEqual(passes.over(1000.0 / 60), 0, "no late frame")
            XCTAssertEqual(late, 0, "no late answer")
        }
        manager.leaveScene3D(.deselect)
    }

    /// **A4's trace** (FIGURE_3D.md §10 A4): an animated figure scrubbed, then played. 48 frames on ones, keyed on the
    /// first and the last (the right elbow, the left knee and the camera's turn), so every frame is a new picture —
    /// the worst case. For 3 s a finger scrubs back and forth at 120 Hz; then Play runs 3 s. On each new frame main
    /// does what the canvas does — moves the playhead and mints the frame's recipe (`makeFrameRecipe`, which names
    /// the 3D picture from numbers) — and the composite, which renders the picture, runs off main, latest wins.
    /// The same gate as the orbit's: main's spans ≤ 4 ms.
    func testScrubbingAndPlayingAnAnimatedFigure() throws {
        let canvas = CGSize(width: 1080, height: 810)
        MainStacks.install()
        let manager = CanvasManager()
        let observer = manager.objectWillChange.sink { _ in }
        defer { observer.cancel() }
        manager.canvasSize = canvas
        // The editor's open composite, as the canvas mints it when the document appears (`CanvasView`'s sandwich
        // recipe: the same walk and leaves) — before any 3D layer. The walk's own first use in a process is paid
        // there, at open, not by the first scrub (8 ms of the 10 ms cold mint on the iPad 9, MEASURED Dec 7).
        _ = manager.makeFrameRecipe(atFrame: 0, includeBackground: true)
        XCTAssertTrue(manager.addScene3DLayer())
        let index = try XCTUnwrap(manager.layers.firstIndex { $0.kind == .scene3D })
        let frames = 48
        manager.layers[index].cels[0].frameCount = frames
        let layerID = manager.layers[index].id
        XCTAssertTrue(manager.addKeys(.layer(id: layerID), atFrame: 0))
        XCTAssertTrue(manager.addKeys(.layer(id: layerID), atFrame: frames - 1))
        manager.currentFrame = frames - 1
        var shown = try XCTUnwrap(manager.scene3DAtPlayhead(layerID: layerID))
        for (joint, bend) in [(Mannequin.J.elbow(.right), Float(120)), (Mannequin.J.knee(.left), Float(110))] {
            var angles = shown.figures[0].pose[joint] ?? .zero
            angles.bend = bend
            shown.figures[0].pose[joint] = angles
        }
        shown.camera.yaw += 50
        manager.writeScene3D(shown, layerID: layerID, label: .scene3DPose)
        let tracks = try XCTUnwrap(manager.layers[index].layerScene3D?.tracks)
        XCTAssertGreaterThanOrEqual(tracks.count, 3, "PREMISE: the figure is animated (\(tracks.keys.sorted()))")
        manager.currentFrame = 0

        // The canvas's composite, off main and latest-wins: one at a time, the newest frame asked for next.
        let composer = DispatchQueue(label: "bench.composite", qos: .userInitiated)
        var busy = false, waiting: FrameRecipe?, composites = 0
        func compose(_ recipe: FrameRecipe) {
            guard !busy else { waiting = recipe; return }
            busy = true
            composer.async {
                _ = recipe.composite()
                DispatchQueue.main.async {
                    busy = false
                    composites += 1
                    if let next = waiting { waiting = nil; compose(next) }
                }
            }
        }
        var shownFrame = -1, mintsMs: [Double] = [], playheadMs: [Double] = []
        func show(_ frame: Int) {
            guard frame != shownFrame else { return }
            shownFrame = frame
            let t0 = CACurrentMediaTime()
            if manager.currentFrame != frame { manager.currentFrame = frame }
            playheadMs.append((CACurrentMediaTime() - t0) * 1000)
            let recipe = manager.makeFrameRecipe(atFrame: frame, includeBackground: true)
            mintsMs.append((CACurrentMediaTime() - t0) * 1000)
            if let recipe { compose(recipe) }
        }
        // The editor is open well before a first scrub: its worker has warmed the animated mint (`warmAnimatedMint`).
        let warmBy = Date().addingTimeInterval(5)
        while !Scene3DPictures.animationWarmed, Date() < warmBy { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        show(0)
        let quiet = CACurrentMediaTime()
        while CACurrentMediaTime() - quiet < 1 || busy { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let rendersBefore = manager.scene3DPictures.renders, posedBefore = Scene3DRenderJob.Request.posedOnMain

        func report(_ name: String, _ passes: MainPasses, seconds: Double) -> String {
            String(format: "Scene3DOrbitBench %@: %d frames shown, mint max %.2f ms (>4 ms %d, at %@; the playhead's share max %.2f ms); main spans %d, max %.2f ms, >4 ms %d, "
                   + ">16.7 ms %d; composites %d; 3D pictures rendered %d; spans >4 ms at %@", name, mintsMs.count,
                   mintsMs.max() ?? 0, mintsMs.filter { $0 > 4 }.count,
                   mintsMs.enumerated().filter { $0.element > 4 }.map { String(format: "#%d %.1f", $0.offset, $0.element) }
                       .joined(separator: " ") as NSString, playheadMs.max() ?? 0, passes.passesMs.count, passes.maxMs, passes.over(4), passes.over(1000.0 / 60),
                   composites, manager.scene3DPictures.renders - rendersBefore,
                   passes.longOnes(4).map { String(format: "%.1f@%.2fs", $0.ms, $0.at) }.joined(separator: " ") as NSString)
        }

        // Scrub: a finger sweeping the 48 frames back and forth, ~1.5 sweeps a second, one report a 120 Hz frame.
        let scrub = MainPasses()
        scrub.startedAt = CACurrentMediaTime()
        scrub.recording = true
        MainStacks.lastActivity = CACurrentMediaTime()
        MainStacks.watching = true
        let began = CACurrentMediaTime()
        while CACurrentMediaTime() - began < 3 {
            let t = CACurrentMediaTime() - began
            let phase = (t * 0.75).truncatingRemainder(dividingBy: 1)
            show(Int((phase < 0.5 ? phase * 2 : 2 - phase * 2) * Double(frames - 1)))
            RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 120))
        }
        scrub.recording = false
        scrub.stop()
        let scrubReport = report("scrub", scrub, seconds: 3)
        let scrubMints = mintsMs
        while busy { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

        // Play: the playhead moves on the app's own clock; each frame it lands on is shown as the canvas would.
        mintsMs.removeAll()
        playheadMs.removeAll()
        let compositesBefore = composites
        let play = MainPasses()
        play.startedAt = CACurrentMediaTime()
        play.recording = true
        MainStacks.lastActivity = CACurrentMediaTime()
        manager.play()
        let playStart = CACurrentMediaTime()
        while CACurrentMediaTime() - playStart < 3 {
            show(manager.currentFrame)
            RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 120))
        }
        manager.stopPlayback()
        play.recording = false
        play.stop()
        MainStacks.watching = false
        let playReport = report("play", play, seconds: 3)
        print(scrubReport + "; scenes posed on main this process \(Scene3DRenderJob.Request.posedOnMain)")
        print(playReport)
        for stack in MainStacks.stacks { print("Scene3DOrbitBench: main's stack, " + stack) }
        MainStacks.stacks.removeAll()
        for text in [scrubReport, playReport] {
            let attachment = XCTAttachment(string: text)
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        while busy { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

        XCTAssertGreaterThan(scrubMints.count, 20, "the scrub showed many frames")
        XCTAssertGreaterThan(mintsMs.count, 5, "playing showed frames")
        XCTAssertGreaterThan(composites - compositesBefore, 0, "playing composited")
        XCTAssertEqual(Scene3DRenderJob.Request.posedOnMain, posedBefore, "no scene is posed on main")
        if gated {
            XCTAssertLessThanOrEqual(scrubMints.max() ?? 0, 4, "a scrubbed frame's mint fits main's share")
            XCTAssertLessThanOrEqual(scrub.maxMs, 4, "main's spans stay inside its share of a frame while scrubbing")
            XCTAssertLessThanOrEqual(play.maxMs, 4, "main's spans stay inside its share of a frame while playing")
        }
    }
}
