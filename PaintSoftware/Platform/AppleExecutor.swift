import Foundation
import QuartzCore

/// **The scheduler's workers and clock on Apple platforms** — the one file in the scheduler's seam
/// that may spell a dispatch queue or a thread (SCHEDULER_DESIGN.md §2, `tools/check-scheduling-seam.py`).
///
/// QoS by class: R1 `.userInitiated`, R2 and R3 `.utility`. `.userInteractive` is the main thread's
/// alone. The lanes' capacities are the scheduler's (`LanePolicy`), so the global queues here only
/// ever see as many jobs as the machine has room for.
final class AppleExecutor: Executor {
    var now: Double { CACurrentMediaTime() }

    func run(_ jobClass: JobClass, _ body: @escaping @Sendable () -> Void) {
        let qos: DispatchQoS.QoSClass
        switch jobClass {
        case .answer: qos = .userInitiated
        case .soon, .later: qos = .utility
        }
        DispatchQueue.global(qos: qos).async(execute: body)
    }

    func main(_ body: @escaping @Sendable () -> Void) {
        DispatchQueue.main.async(execute: body)
    }

    func main(after seconds: Double, _ body: @escaping @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: body)
    }

    func park(_ seconds: Double) {
        // A composite run on the main thread — a test, an export's synchronous path — passes straight
        // through: main never waits (rule 1).
        guard !Thread.isMainThread else { return }
        Thread.sleep(forTimeInterval: seconds)
    }
}

extension Scheduler {
    /// The app's scheduler.
    static let shared = Scheduler(executor: AppleExecutor(), machine: AppleMachine())
}

extension Scheduler {
    /// **The one sanctioned fan-out inside a job** — SCHEDULER.md rule 6: a job "fans out in tiles across
    /// the rest" of the cores, so a tiled walk of a canvas-sized buffer may run `body(0..<iterations)` on
    /// every core the machine has. `concurrentPerform` bounds the width by the cores, and the caller sizes
    /// the tiles by memory (rule 5) before it calls.
    ///
    /// What it adds over the bare call, and why the seam check forbids the bare call: the job's task-locals
    /// (`JobContext`, `WorkLedger`, the class) go with the work to every thread, so memory asked for inside
    /// an iteration is the job's and a cancelled job's walks stop; and each iteration begins at the job's
    /// checkpoint (rule 3) — cancelled, it is skipped; a later (R3) job parks there while a touch is down or
    /// an answer runs. Callers keep each iteration to ≤ 50 ms of work, so the checkpoint is reached in time.
    ///
    /// Returns false when any iteration was skipped (the job was cancelled): the caller's output is partial
    /// and must be dropped. Outside a job — a caller of its own — nothing is skipped and it returns true.
    /// Fewer than two iterations run inline.
    @discardableResult
    static func fanOut(iterations: Int, _ body: (Int) -> Void) -> Bool {
        guard iterations > 0 else { return true }
        let job = JobContext.current
        if iterations == 1 {
            if let job, (try? job.checkpoint()) == nil { return false }
            body(0)
            return true
        }
        let ledger = WorkLedger.current, jobClass = JobClass.current
        let skipped = FanOutSkips()
        DispatchQueue.concurrentPerform(iterations: iterations) { index in
            JobContext.$current.withValue(job) {
                WorkLedger.$current.withValue(ledger) {
                    JobClass.$outsideAJob.withValue(jobClass) {
                        if let job, (try? job.checkpoint()) == nil { skipped.mark(); return }
                        body(index)
                    }
                }
            }
        }
        return !skipped.any
    }
}

private final class FanOutSkips: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func mark() { lock.lock(); flag = true; lock.unlock() }
    var any: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
