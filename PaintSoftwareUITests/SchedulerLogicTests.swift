import XCTest

/// **SCHEDULER.md's rules, walked on a virtual executor** (SCHEDULER_DESIGN.md §2, "Testing"): the touch
/// flag, the lanes on several machines, latest-wins, cancellation and the answer deadline — and a
/// 2,000-step random storm that holds every rule at once.
final class SchedulerLogicTests: XCTestCase {

    private var executor: VirtualExecutor!
    private var scheduler: Scheduler!

    private func make(fast: Int = 2, efficient: Int = 4) {
        executor = VirtualExecutor()
        scheduler = Scheduler(executor: executor, machine: VirtualExecutor.Machine(fastCores: fast, efficientCores: efficient))
    }

    override func setUp() {
        super.setUp()
        make()
    }

    private func job(_ key: JobKey, _ jobClass: JobClass, visible: Bool = false,
                     work: @escaping (JobContext) throws -> Int = { _ in 1 }, land: @escaping (Int) -> Void = { _ in }) -> Job<Int> {
        Job(key: key, jobClass: jobClass, name: "\(key.owner)", visible: visible, work: work, land: land)
    }

    // MARK: - The touch flag (rule 3)

    func testTheFlagHoldsWhileATouchIsDownAndForTheSettleAfter() {
        var flag = TouchFlag()
        XCTAssertFalse(flag.isHeld(at: 0), "never touched: nothing held")
        flag.touches(1, at: 10)
        XCTAssertTrue(flag.isHeld(at: 15), "a touch held 5 s holds")
        flag.touches(0, at: 16)
        XCTAssertTrue(flag.isHeld(at: 16 + TouchFlag.settle - 0.05), "inside the settle")
        XCTAssertFalse(flag.isHeld(at: 16 + TouchFlag.settle + 0.05), "past the settle")
        XCTAssertEqual(flag.releases(after: 16), 16 + TouchFlag.settle)
    }

    func testAStrandedCountStopsHoldingAfterTenSeconds() {
        var flag = TouchFlag()
        flag.touches(2, at: 0)
        XCTAssertTrue(flag.isHeld(at: TouchFlag.stuckAfter - 0.5))
        XCTAssertFalse(flag.isHeld(at: TouchFlag.stuckAfter + 0.5), "a count unchanged for 10 s is a missed end")
    }

    // MARK: - The frame on screen's bake waits out a run of edits (rule 4 ahead of the work)

    func testALoneEditHoldsNoBake() {
        var cadence = EditCadence()
        XCTAssertNil(cadence.holdOff(at: 0), "no edit yet")
        cadence.edit(at: 10)
        XCTAssertNil(cadence.holdOff(at: 10), "the first edit is baked at once")
        cadence.edit(at: 10 + EditCadence.burst + 1)
        XCTAssertNil(cadence.holdOff(at: 10 + EditCadence.burst + 1), "edits further apart than a burst are lone edits")
    }

    func testARunOfEditsHoldsTheBakeUntilItHasBeenQuietForItsOwnCadence() {
        var cadence = EditCadence()
        // Undo taps 0.4 s apart: held for 1.5 × 0.4 s after the latest, then free.
        cadence.edit(at: 20)
        cadence.edit(at: 20.4)
        XCTAssertEqual(cadence.holdOff(at: 20.4) ?? -1, 0.6, accuracy: 1e-9)
        XCTAssertEqual(cadence.holdOff(at: 20.9) ?? -1, 0.1, accuracy: 1e-9)
        XCTAssertNil(cadence.holdOff(at: 21.01), "quiet for 1.5 gaps: the bake goes")
        // Strokes 1.9 s apart: the next lands inside the hold, so no bake is minted between them.
        cadence.edit(at: 30)
        cadence.edit(at: 31.9)
        XCTAssertNotNil(cadence.holdOff(at: 33.7), "the next stroke lands at 33.8, inside the hold")
        XCTAssertNil(cadence.holdOff(at: 31.9 + EditCadence.burst + 0.01), "the wait never passes `burst`")
    }

    // MARK: - The answer is never held by the touch that asked for it

    func testAnAnswerStartsWhileTheTouchThatAskedForItIsDown() {
        scheduler.touches(1)
        var landed = 0
        scheduler.submit(job(JobKey("frame"), .answer, land: { _ in landed += 1 }))
        XCTAssertEqual(executor.workers.count, 1, "R1 starts at once under a touch (a step's read waited 250–500 ms for its own tap)")
        executor.runWorker()
        executor.drainMain()
        XCTAssertEqual(landed, 1)
    }

    func testLaterWorkWaitsForTheTouchToSettleAndThenStartsOnItsOwn() {
        scheduler.touches(1)
        scheduler.submit(job(JobKey("bake"), .later))
        XCTAssertTrue(executor.workers.isEmpty, "R3 does not start under a touch")
        scheduler.touches(0)
        XCTAssertTrue(executor.workers.isEmpty, "nor in the settle after it")
        executor.advance(TouchFlag.settle + 0.01)
        XCTAssertEqual(executor.workers.map(\.jobClass), [.later], "the settle's end starts it with no other prompt")
    }

    func testUnderATouchOnlyVisibleSoonWorkRuns() {
        scheduler.touches(1)
        scheduler.submit(job(JobKey("prefetch"), .soon))
        scheduler.submit(job(JobKey("thumbnail on screen"), .soon, visible: true))
        XCTAssertEqual(executor.workers.count, 1, "the visible R2 job alone")
        scheduler.touches(0)
        executor.advance(TouchFlag.settle + 0.01)
        XCTAssertEqual(executor.workers.count, 2, "the other once the hand is off")
    }

    func testARunningLaterJobParksAtItsCheckpointUntilTheTouchSettles() {
        var passed = 0
        scheduler.submit(job(JobKey("bake"), .later, work: { context in
            try context.checkpoint(); passed += 1
            self.scheduler.touches(1)
            self.scheduler.touches(0)
            let parkedFrom = self.executor.now
            try context.checkpoint(); passed += 1
            XCTAssertGreaterThanOrEqual(self.executor.now - parkedFrom, TouchFlag.settle - Scheduler.parkInterval,
                                        "parked through the settle")
            return passed
        }))
        executor.runWorker()
        XCTAssertEqual(passed, 2)
    }

    /// **An answer outranks later work at its checkpoint** (TODO 190): a bake running when an answer is
    /// asked for parks at its next checkpoint until the answer has run, so the two never walk the same
    /// layers side by side — the owner's hide waited 8.45 s for a live pair the bake ran beside. Watched
    /// failing with `laterWorkIsOutranked` asking only the touch flag: the bake passed its checkpoint
    /// with the answer still unrun.
    func testARunningLaterJobParksWhileAnAnswerIsWaitingOrRunning() {
        var order: [String] = []
        scheduler.submit(job(JobKey("bake"), .later, work: { context in
            try context.checkpoint()
            order.append("bake leaf 1")
            self.scheduler.submit(self.job(JobKey("pair"), .answer, work: { _ in order.append("answer"); return 0 }))
            XCTAssertTrue(self.scheduler.laterWorkIsOutranked, "an answer in flight outranks the bake")
            try context.checkpoint()
            order.append("bake leaf 2")
            return 0
        }))
        executor.onPark = { [unowned self] in
            // The answer's worker runs while the bake is parked; its slot frees as it ends.
            if let index = self.executor.workers.firstIndex(where: { $0.jobClass == .answer }) {
                self.executor.runWorker(index)
            }
        }
        executor.runWorker()
        XCTAssertEqual(order, ["bake leaf 1", "answer", "bake leaf 2"], "the bake went on only once the answer had run")
        XCTAssertFalse(scheduler.laterWorkIsOutranked, "nothing outranks it once the answer is done")
    }

    // MARK: - Latest wins (rule 4)

    func testANewerJobOfTheSameKeyCancelsTheOneRunningAndOnlyTheNewerLands() {
        var landed: [Int] = []
        scheduler.submit(job(JobKey("frame"), .answer, work: { _ in 1 }, land: { landed.append($0) }))
        XCTAssertEqual(executor.workers.count, 1)
        scheduler.submit(job(JobKey("frame"), .answer, work: { _ in 2 }, land: { landed.append($0) }))
        XCTAssertEqual(executor.workers.count, 2, "the cancelled one is still running and the newer has a slot of its own")
        executor.runWorker()
        executor.runWorker()
        executor.drainMain()
        XCTAssertEqual(landed, [2], "the older's landing is dropped: a stale frame never reaches the screen")
        XCTAssertEqual(scheduler.stats.cancelled, 1)
    }

    func testAWaitingJobReplacedByANewerOneNeverStarts() {
        scheduler.touches(1)
        var ran: [Int] = []
        scheduler.submit(job(JobKey("prefetch"), .soon, work: { _ in ran.append(1); return 1 }))
        scheduler.submit(job(JobKey("prefetch"), .soon, work: { _ in ran.append(2); return 2 }))
        scheduler.touches(0)
        executor.advance(1)
        while !executor.workers.isEmpty { executor.runWorker() }
        XCTAssertEqual(ran, [2])
    }

    func testACancelledJobStopsAtItsNextCheckpoint() {
        var reached = 0
        let token = scheduler.submit(job(JobKey("walk"), .answer, work: { context in
            for _ in 0..<10 {
                try context.checkpoint()
                reached += 1
                if reached == 3 { self.scheduler.cancel(key: JobKey("walk")) }
            }
            return reached
        }, land: { _ in XCTFail("a cancelled job never lands") }))
        executor.runWorker()
        executor.drainMain()
        XCTAssertEqual(reached, 3)
        XCTAssertTrue(token.isCancelled)
    }

    // MARK: - The one fan-out inside a job (rule 6): `Scheduler.fanOut`

    func testFanOutRunsEveryIterationOnceOutsideAJobAndInline() {
        for count in [0, 1, 2, 37] {
            let hits = NSLock(); var seen = [Int]()
            let all = Scheduler.fanOut(iterations: count) { hits.lock(); seen.append($0); hits.unlock() }
            XCTAssertTrue(all, "nothing is cancelled outside a job")
            XCTAssertEqual(seen.sorted(), Array(0..<count), "each iteration once, \(count) of them")
        }
    }

    func testFanOutCarriesTheJobsClassAndContextToEveryThread() {
        var classes = Set<JobClass>(), contexts = 0
        let lock = NSLock()
        _ = scheduler.submit(job(JobKey("tiles"), .later, work: { _ in
            Scheduler.fanOut(iterations: 16) { _ in
                lock.lock(); classes.insert(JobClass.current); if JobContext.current != nil { contexts += 1 }; lock.unlock()
            }
            return 1
        }))
        executor.runWorker()
        XCTAssertEqual(classes, [.later], "memory asked for inside a tile is the job's, at the job's class")
        XCTAssertEqual(contexts, 16, "every tile sees the job, so a cancelled job's walks stop with it")
    }

    func testAFanOutInACancelledJobSkipsItsIterationsAndSaysSo() {
        var ran = 0, finished: Bool?
        let lock = NSLock()
        let token = scheduler.submit(job(JobKey("tiles"), .answer, work: { _ in
            self.scheduler.cancel(key: JobKey("tiles"))
            finished = Scheduler.fanOut(iterations: 16) { _ in lock.lock(); ran += 1; lock.unlock() }
            return 1
        }, land: { _ in XCTFail("a cancelled job never lands") }))
        executor.runWorker()
        XCTAssertTrue(token.isCancelled)
        XCTAssertEqual(ran, 0, "no tile starts once the job is cancelled")
        XCTAssertEqual(finished, false, "the caller learns its output is partial")
    }

    /// Nothing may get slower: the helper against the bare `concurrentPerform` it replaced, on the encode's own
    /// batch shape (one tile a lane), interleaved so load hits both alike. Prints; asserts the encode works.
    func testFanOutCostsNothingOverTheBareCallOnTheEncodesShape() throws {
        let width = 2048, height = 1024
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var seed: UInt32 = 7
        for i in 0..<bytes.count { seed = seed &* 1664525 &+ 1013904223; bytes[i] = i % 3 == 0 ? UInt8(seed >> 24) : 0 }
        func ms(_ body: () -> Void) -> Double {
            let t = CFAbsoluteTimeGetCurrent(); body(); return (CFAbsoluteTimeGetCurrent() - t) * 1000
        }
        var bare = [Double](), helper = [Double]()
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let spin: (Int) -> Void = { n in var x = UInt64(n + 1); for _ in 0..<200_000 { x = x &* 6364136223846793005 &+ 1 }; if x == 0 { print() } }
        for _ in 0..<5 {
            bare.append(ms { for _ in 0..<50 { DispatchQueue.concurrentPerform(iterations: cores, execute: spin) } })
            helper.append(ms { for _ in 0..<50 { Scheduler.fanOut(iterations: cores, spin) } })
        }
        var encoded = [Double](), file: Data?
        for _ in 0..<3 { encoded.append(ms { file = BakeFile.encode(bgra: bytes, width: width, height: height, digest: Data(count: 32)) }) }
        XCTAssertNotNil(file)
        print("FANOUT | 50 batches of \(cores) tiles, median ms: bare \(bare.sorted()[2]) helper \(helper.sorted()[2]) | BakeFile.encode 2048x1024 ms: \(encoded.map { Int($0) })")
    }

    // MARK: - R1 producers on the scheduler (S3a): LatestWins' lane and the serial group

    /// A latest-wins lane of `group` whose work appends its name to `ran` and whose landing to `landed`.
    @MainActor
    private func lane(_ name: String, group: AnyHashable? = nil) -> LatestWins {
        LatestWins(scheduler: scheduler, key: JobKey(name), name: name, group: group)
    }

    @MainActor
    private func ask(_ lane: LatestWins, _ name: String, ran: @escaping (String) -> Void,
                     landed: @escaping (String) -> Void) {
        lane.request { { ran(name); return { landed(name) } } }
    }

    private func settle() {
        while !executor.workers.isEmpty { executor.runWorker(); executor.drainMain() }
        executor.drainMain()
    }

    /// Latest wins on the scheduler: one job in flight per lane, the newest waiting request is the
    /// one made next, and the last request always lands.
    @MainActor
    func testALaneRunsOneJobAndTheNewestWaitingRequestIsTheOnlyOneMadeAfterIt() {
        let lane = lane("liquify")
        var ran: [String] = [], landed: [String] = []
        ask(lane, "first", ran: { ran.append($0) }, landed: { landed.append($0) })
        for index in 0..<5 { ask(lane, "request \(index)", ran: { ran.append($0) }, landed: { landed.append($0) }) }
        XCTAssertEqual(executor.workers.count, 1, "one job in flight, whatever was asked meanwhile")
        settle()
        XCTAssertEqual(landed, ["first", "request 4"], "the newest waiting request is the one made, and it lands unprompted")
        XCTAssertEqual(ran, ["first", "request 4"])
        XCTAssertFalse(lane.isBusy)
    }

    /// Cancelling a lane drops a job still waiting for a worker — it never starts — and the lane is
    /// free for the next request at once.
    @MainActor
    func testCancellingALaneStopsAJobStillWaitingForAWorkerAndFreesTheLane() {
        let blocker = lane("blocker", group: "shared")
        let waiting = lane("waiting", group: "shared")
        var ran: [String] = [], landed: [String] = []
        ask(blocker, "blocker", ran: { ran.append($0) }, landed: { landed.append($0) })
        ask(waiting, "stale", ran: { ran.append($0) }, landed: { landed.append($0) })
        waiting.cancel()
        XCTAssertFalse(waiting.isBusy, "a cancelled lane is not waiting for a landing that will never come")
        settle()
        XCTAssertEqual(ran, ["blocker"], "the cancelled job never started, though nothing replaced it")
        ask(waiting, "fresh", ran: { ran.append($0) }, landed: { landed.append($0) })
        settle()
        XCTAssertEqual(ran, ["blocker", "fresh"])
        XCTAssertEqual(landed, ["blocker", "fresh"])
    }

    /// A running job's landing is dropped by `cancel`, and the lane takes the next request at once.
    @MainActor
    func testCancellingARunningJobDropsItsLandingAndTheNextRequestStillLands() {
        let lane = lane("scratch")
        var landed: [String] = []
        ask(lane, "old", ran: { _ in }, landed: { landed.append($0) })
        lane.cancel()
        ask(lane, "new", ran: { _ in }, landed: { landed.append($0) })
        settle()
        XCTAssertEqual(landed, ["new"], "the cancelled job's picture never reaches the screen")
    }

    /// Lanes of one group take turns, in the order asked, whatever the cores — the shared serial queue
    /// they replace; lanes of different groups run beside each other.
    @MainActor
    func testLanesOfOneGroupTakeTurnsAndOthersRunBesideThem() {
        let first = lane("a", group: "render"), second = lane("b", group: "render"), other = lane("c", group: "preview")
        var order: [String] = []
        ask(first, "a", ran: { order.append("ran \($0)") }, landed: { _ in })
        ask(second, "b", ran: { order.append("ran \($0)") }, landed: { _ in })
        ask(other, "c", ran: { order.append("ran \($0)") }, landed: { _ in })
        XCTAssertEqual(executor.workers.count, 2, "a and c start; b waits for a's group")
        executor.runWorker(0)
        XCTAssertEqual(executor.workers.count, 2, "a finishing starts b (c is still running)")
        settle()
        XCTAssertEqual(order, ["ran a", "ran c", "ran b"])
    }

    /// The R1 lanes are never held by the touch that asked for them — a stroke's picture is the answer.
    @MainActor
    func testALaneRunsUnderATouch() {
        scheduler.touches(2)
        var landed = 0
        let shape = lane("shape")
        ask(shape, "preview", ran: { _ in }, landed: { _ in landed += 1 })
        XCTAssertEqual(executor.workers.count, 1, "the lane's job started under the touch")
        settle()
        XCTAssertEqual(landed, 1)
    }

    /// An answer past 100 ms is counted late under its own name, and still lands.
    func testALateAnswerIsCountedByName() {
        scheduler.submit(job(JobKey("layer render"), .answer))
        executor.advance(0.4)
        executor.runWorker()
        executor.drainMain()
        XCTAssertEqual(scheduler.stats.lateByName, ["layer render": 1])
    }

    /// `waitUntilIdle` returns once every job of the group has run — and only then.
    func testWaitingUntilAGroupIsIdleReturnsAfterItsJobsRan() {
        let real = Scheduler(executor: AppleExecutor(), machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4))
        let lock = NSLock()
        var ran: [Int] = []
        for index in 0..<4 {
            real.submit(Job(key: JobKey("fill", index), jobClass: .answer, name: "fill", group: "lane",
                            work: { _ in Thread.sleep(forTimeInterval: 0.02); lock.lock(); ran.append(index); lock.unlock(); return 0 },
                            land: { _ in }))
        }
        real.waitUntilIdle(group: "lane")
        lock.lock(); let seen = ran; lock.unlock()
        XCTAssertEqual(seen, [0, 1, 2, 3], "all four ran, one at a time, in the order asked, before the wait returned")
    }

    /// A job of the group still waiting for a slot keeps the wait going — not only a running one.
    func testWaitingUntilAGroupIsIdleAlsoWaitsForAJobNotYetStarted() {
        let real = Scheduler(executor: AppleExecutor(), machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4))
        let slots = LanePolicy.capacity(of: .answer, touchHeld: false, answersRunning: 0,
                                        machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4))
        let release = DispatchSemaphore(value: 0)
        for index in 0..<slots {
            real.submit(Job(key: JobKey("hog", index), jobClass: .answer, name: "hog",
                            work: { _ in release.wait(); return 0 }, land: { _ in }))
        }
        let lock = NSLock()
        var ran = false, returned = false
        real.submit(Job(key: JobKey("fill"), jobClass: .answer, name: "fill", group: "lane",
                        work: { _ in lock.lock(); ran = true; lock.unlock(); return 0 }, land: { _ in }))
        let waiter = expectation(description: "the wait returned")
        DispatchQueue.global().async {
            real.waitUntilIdle(group: "lane")
            lock.lock(); returned = true; let didRun = ran; lock.unlock()
            XCTAssertTrue(didRun, "the wait returned before the waiting job ran")
            waiter.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.15)
        lock.lock(); let early = returned; lock.unlock()
        XCTAssertFalse(early, "every slot is held, so the group's job has not started and the wait must not return")
        for _ in 0..<slots { release.signal() }
        wait(for: [waiter], timeout: 5)
    }

    /// The canvas edits' preparation (`prepareCanvasUpdate`) is an R1 job: it locks the document on
    /// main, prepares on a worker, and lands on main — never before the worker has run.
    @MainActor
    func testACanvasPreparationIsAnAnswerJobThatLandsOnMainAndUnlocksTheDocument() {
        let manager = CanvasFixture.manager()
        manager.canvasPreparations = LatestWins(scheduler: scheduler, key: JobKey("canvasPixels"), name: "canvas pixels")
        var prepared = 0, landed = 0
        XCTAssertTrue(manager.prepareCanvasUpdate { { prepared += 1; return { landed += 1 } } })
        XCTAssertTrue(manager.isUpdatingCanvas, "the document is locked from the moment the edit is asked for")
        XCTAssertEqual(executor.workers.count, 1)
        XCTAssertEqual(prepared + landed, 0, "nothing is prepared or landed on the calling thread")
        settle()
        XCTAssertEqual([prepared, landed], [1, 1])
        XCTAssertFalse(manager.isUpdatingCanvas, "the landing unlocks it")
    }

    /// A preparation cancelled before it lands (the document closing) never lands.
    @MainActor
    func testACancelledCanvasPreparationNeverLands() {
        let manager = CanvasFixture.manager()
        manager.canvasPreparations = LatestWins(scheduler: scheduler, key: JobKey("canvasPixels"), name: "canvas pixels")
        var landed = 0
        _ = manager.prepareCanvasUpdate { { { landed += 1 } } }
        manager.canvasPreparations?.cancel()
        settle()
        XCTAssertEqual(landed, 0)
    }

    // MARK: - Lanes by machine (rule 6)

    func testLanesFollowTheMachine() {
        for (fast, efficient) in [(1, 0), (2, 4), (4, 4), (8, 0)] {
            let machine = VirtualExecutor.Machine(fastCores: fast, efficientCores: efficient)
            XCTAssertEqual(LanePolicy.capacity(of: .answer, touchHeld: true, answersRunning: 0, machine: machine),
                           max(1, fast - 1) + (efficient + 1) / 2, "R1: every fast core but one and half the efficient ones, on \(fast)+\(efficient)")
            XCTAssertEqual(LanePolicy.capacity(of: .later, touchHeld: true, answersRunning: 0, machine: machine), 0)
            XCTAssertEqual(LanePolicy.capacity(of: .later, touchHeld: false, answersRunning: 1, machine: machine), 1)
            XCTAssertEqual(LanePolicy.capacity(of: .later, touchHeld: false, answersRunning: 0, machine: machine),
                           max(1, fast + efficient - 1), "idle: every core but one, on \(fast)+\(efficient)")
            XCTAssertEqual(LanePolicy.capacity(of: .soon, touchHeld: true, answersRunning: 0, machine: machine), 1)
            XCTAssertEqual(LanePolicy.capacity(of: .soon, touchHeld: false, answersRunning: 0, machine: machine), 2)
        }
    }

    func testIdleLaterWorkFillsAllButOneCore() {
        make(fast: 2, efficient: 4)
        for index in 0..<8 { scheduler.submit(job(JobKey("bake", index), .later)) }
        XCTAssertEqual(executor.workers.count, 5, "the minimum machine: one core left for the pencil")
    }

    // MARK: - The deadline (rule 8)

    func testALateAnswerIsCountedAndStillLands() {
        var landed = false
        scheduler.submit(job(JobKey("frame"), .answer, land: { _ in landed = true }))
        executor.advance(0.15)
        executor.runWorker()
        executor.drainMain()
        XCTAssertTrue(landed, "late is a count, never a refusal")
        XCTAssertEqual(scheduler.stats.lateAnswers, 1)
        XCTAssertEqual(scheduler.stats.lastAnswer?.waitedMs, 150)
    }

    // MARK: - The storm

    func testAStormOfJobsTouchesAndTimeHoldsEveryRule() {
        for machine in [(1, 0), (2, 4), (4, 4), (8, 0)] {
            make(fast: machine.0, efficient: machine.1)
            var random = SplitMix(seed: UInt64(machine.0 * 10 + machine.1))
            var touches = 0
            var landings: [Int: Int] = [:]
            var superseded = Set<Int>()
            var newestByKey: [JobKey: Int] = [:]
            var submitted = 0
            executor.onStart = { [unowned self] jobClass in
                if jobClass == .later { XCTAssertFalse(self.scheduler.touchHeld, "no R3 starts with a touch down") }
            }
            // A later job parks at its checkpoint while an answer waits or runs (TODO 190). On a machine
            // the answer runs on its own worker meanwhile; here workers run one at a time, so the parked
            // one runs the answers — without this the storm spun forever on the first parked bake.
            executor.onPark = { [unowned self] in
                if let index = self.executor.workers.firstIndex(where: { $0.jobClass == .answer }) {
                    self.executor.runWorker(index)
                    self.executor.drainMain()
                }
            }
            for _ in 0..<2000 {
                switch random.next() % 6 {
                case 0, 1:
                    let id = submitted
                    submitted += 1
                    let key = JobKey("k", Int(random.next() % 4))
                    if let older = newestByKey[key] { superseded.insert(older) }
                    newestByKey[key] = id
                    let jobClass = JobClass(rawValue: Int(random.next() % 3))!
                    scheduler.submit(Job(key: key, jobClass: jobClass, name: "storm", visible: random.next() % 2 == 0,
                                         work: { context in try context.checkpoint(); return id },
                                         land: { landed in
                                             XCTAssertFalse(superseded.contains(landed), "a cancelled job never lands")
                                             landings[landed, default: 0] += 1 }))
                case 2:
                    touches = touches == 0 ? Int(1 + random.next() % 2) : 0
                    scheduler.touches(touches)
                case 3:
                    executor.advance(Double(random.next() % 300) / 1000)
                default:
                    if !executor.workers.isEmpty { executor.runWorker(Int(random.next() % UInt64(executor.workers.count))) }
                    executor.drainMain()
                }
            }
            scheduler.touches(0)
            for _ in 0..<500 {
                executor.advance(0.5)
                while !executor.workers.isEmpty { executor.runWorker(); executor.drainMain() }
            }
            XCTAssertTrue(landings.values.allSatisfy { $0 == 1 }, "at most one landing per job")
            let unfinished = (0..<submitted).filter { landings[$0] == nil && !superseded.contains($0) }
            XCTAssertEqual(unfinished, [], "every job lands or is cancelled, on \(machine.0)+\(machine.1)")
        }
    }
}

/// A seeded generator, so a storm that fails fails the same way again.
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
