import XCTest

/// **The perf HUD's profiler** (TODO 193): its readings come from the app, its clock runs only while the
/// HUD shows, and releasing it stops the clock.
@MainActor
final class PerfSamplerLogicTests: XCTestCase {

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
        func bump() { lock.lock(); value += 1; lock.unlock() }
    }

    /// Spins the main run loop for `seconds`, so timers and their main-queue hops can fire.
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private func spin(until done: () -> Bool, timeout: TimeInterval = 5) {
        let end = Date(timeIntervalSinceNow: timeout)
        while !done() && Date() < end { spin(0.01) }
    }

    // MARK: - What it reads

    func testAReadingHasTheFiguresTheAppAlreadyKeeps() {
        let sample = PerfSample.read(nil)
        XCTAssertGreaterThan(sample.footprint, 0, "the process's own footprint")
        XCTAssertEqual(sample.budgetTotal, MemoryBudget.shared.totalBytes, "the budget's ceiling, from the one budget")
        XCTAssertGreaterThan(sample.limit, 0, "the limit the process runs under")
        XCTAssertEqual(sample.thermal, ProcessInfo.processInfo.thermalState)
        XCTAssertEqual(sample.frames, 0, "with no baker there is no bar to read")
        XCTAssertEqual(sample.bakerState, "no baker")
    }

    func testTheReadoutNamesEachFigure() {
        var sample = PerfSample()
        sample.footprint = 412 << 20; sample.limit = 1536 << 20; sample.gpu = 230 << 20
        sample.budgetHeld = 220 << 20; sample.budgetTotal = 700 << 20; sample.refusals = 3
        sample.lateAnswers = 2; sample.lastAnswer = "stroke 3+12 ms"
        sample.frames = 120; sample.unbakedFrames = 4; sample.bakerState = "baking"
        sample.storeBytes = 85 << 20; sample.thermal = .fair
        XCTAssertEqual(sample.lines, [
            "mem 412 / 1536 MB, gpu 230",
            "budget 220 / 700 MB, refused 3",
            "R1 late 2, last stroke 3+12 ms",
            "bake baking, 4 / 120 frames unbaked",
            "disk 85 MB, heat fair",
        ])
    }

    // MARK: - When it runs

    func testASampleIsPublishedWhileRunningAndTheBakeInputIsAskedOnMain() {
        let reads = Counter(), asks = Counter()
        let sampler = PerfSampler(interval: 0.02) { _ in reads.bump(); return PerfSample(frames: 7) }
        sampler.bakeInput = { asks.bump(); XCTAssertTrue(Thread.isMainThread); return nil }
        XCTAssertNil(sampler.sample)
        sampler.start()
        spin(until: { sampler.sample != nil })
        XCTAssertEqual(sampler.sample?.frames, 7, "the reading is published")
        XCTAssertGreaterThan(reads.count, 0)
        XCTAssertGreaterThan(asks.count, 0)
        sampler.stop()
    }

    func testNothingRunsWhileItIsStoppedAndStopDropsTheReading() {
        let reads = Counter()
        let sampler = PerfSampler(interval: 0.02) { _ in reads.bump(); return PerfSample() }
        spin(0.2)
        XCTAssertEqual(reads.count, 0, "never started: nothing read")
        XCTAssertFalse(sampler.isRunning)

        sampler.start()
        XCTAssertTrue(sampler.isRunning)
        spin(until: { sampler.sample != nil })
        sampler.stop()
        XCTAssertFalse(sampler.isRunning)
        XCTAssertNil(sampler.sample, "a stopped profiler shows nothing")
        spin(0.1)  // a reading already in flight may finish, but must not publish
        XCTAssertNil(sampler.sample, "a reading in flight at stop is dropped")
        let settled = reads.count
        spin(0.3)
        XCTAssertEqual(reads.count, settled, "stopped: the clock no longer ticks")
    }

    func testTheHUDRunsTheSamplerOnlyWhileVisible() {
        let hud = PerfHUD()
        XCTAssertFalse(hud.sampler.isRunning, "hidden by default: no timer")
        hud.isVisible = true
        XCTAssertTrue(hud.sampler.isRunning)
        hud.isVisible = false
        XCTAssertFalse(hud.sampler.isRunning)
    }

    func testReleasingTheSamplerStopsItsClock() {
        let reads = Counter()
        weak var released: PerfSampler?
        autoreleasepool {
            var sampler: PerfSampler? = PerfSampler(interval: 0.02) { _ in reads.bump(); return PerfSample() }
            sampler?.start()
            released = sampler
            spin(until: { reads.count > 0 })
            sampler = nil
        }
        // A reading in flight holds the sampler until its hop to main has run; nothing holds it after.
        spin(until: { released == nil }, timeout: 2)
        XCTAssertNil(released, "the timer does not keep the sampler alive")
        spin(0.1)
        let settled = reads.count
        spin(0.3)
        XCTAssertEqual(reads.count, settled, "no tick after the owner is gone")
    }
}
