import Foundation

/// **The real-time class of a piece of work** — SCHEDULER.md §2. R0 is the main thread and the
/// display, and is never a job.
enum JobClass: Int, CaseIterable, Comparable, Sendable {
    /// R1: the result of what the artist just did — a frame a step asks for, a stroke landing. Firm,
    /// 100 ms on the minimum machine; never held by the touch flag.
    case answer
    /// R2: on screen soon — prefetch for the next frame, thumbnails. Soft.
    case soon
    /// R3: nobody is looking yet — bakes, saves. Parked while a touch is down.
    case later

    static func < (a: JobClass, b: JobClass) -> Bool { a.rawValue < b.rawValue }

    /// The answer's deadline (rule 8: missing it is logged as late, never waited on).
    static let answerDeadline = 0.1
}

/// **The latest-wins identity of a job**: a job submitted under a key cancels the one before it under
/// the same key, waiting or running (rule 4).
struct JobKey: Hashable, @unchecked Sendable {
    let owner: String
    let subject: AnyHashable

    init(_ owner: String, _ subject: AnyHashable = 0) {
        self.owner = owner
        self.subject = subject
    }
}

/// A job's cancel switch: set by a newer job of the same key or by `Scheduler.cancel(key:)`, read by
/// the job at its checkpoints and by the scheduler before a landing.
final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    /// **Whose walks these are, for the counts a test reads** (`VectorCanvas.walkTally`): a canvas-sized
    /// walk is counted under the seam of the job it ran for, so a frame step's pair rebuild is told apart
    /// from the hosts' own renders. Nothing decides anything by it.
    enum Seam: Sendable { case unnamed, pairRebuild, bake }
    let seam: Seam

    init(seam: Seam = .unnamed) { self.seam = seam }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }
}

/// Thrown by `JobContext.checkpoint()` when the job was cancelled: the work stops there.
struct JobCancelled: Error {}

/// **One piece of work**: off-main `work`, and `land`, which runs on the main thread with its result
/// unless the job was cancelled first. `name` is what a trace calls it (rule 8).
struct Job<Result>: @unchecked Sendable {
    let key: JobKey
    let jobClass: JobClass
    let name: String
    /// Whether what it makes is on screen now — the only R2 work that runs while a touch is down.
    var visible = false
    /// Jobs of one group run one at a time, in the order they were submitted — what a serial queue
    /// shared by several owners gave (state one of them owns, or two canvas-sized pictures never held
    /// at once). Nil for a job that shares nothing. Until the memory manager admits work by its peak
    /// (SCHEDULER_DESIGN.md §6, S4) this is the only thing keeping two renders from piling up.
    var group: AnyHashable?
    let work: (JobContext) throws -> Result
    let land: (Result) -> Void
}

/// What a running job is handed.
struct JobContext: Sendable {
    /// **The job running on this thread**, for work deep in shared code that is not handed its
    /// context — a layer's walk reads it to stop when the job is cancelled and to know whose walk it is
    /// (`VectorCanvas.rasterize`). Nil outside a job: a caller of its own, such as the bake's worker.
    @TaskLocal static var current: JobContext?

    let token: CancelToken
    let jobClass: JobClass
    fileprivate unowned(unsafe) let scheduler: Scheduler

    init(token: CancelToken, jobClass: JobClass, scheduler: Scheduler) {
        self.token = token
        self.jobClass = jobClass
        self.scheduler = scheduler
    }

    /// **Where a job may stop.** Throws `JobCancelled` once it is cancelled; a later (R3) job parks
    /// here while a touch is down or just lifted (rule 3), or an answer is waiting or running
    /// (`Scheduler.parkWhileOutranked`). Call it at least every 10 ms of work.
    func checkpoint() throws {
        if token.isCancelled { throw JobCancelled() }
        if jobClass == .later { scheduler.parkWhileOutranked() }
        if token.isCancelled { throw JobCancelled() }
    }
}

extension JobClass {
    /// The class of work bound by a caller that is not yet a scheduler job — the bake's own worker
    /// (S6 moves it onto the scheduler) and the onion skin's queue (S7).
    @TaskLocal static var outsideAJob: JobClass?

    /// **The class of the work running on this thread** — the job's (`JobContext.current`), else what
    /// a worker bound with `outsideAJob`, else an answer (main, and a caller of its own). Read by the
    /// memory manager for allocations deep in shared code that cannot be told whose they are.
    static var current: JobClass { JobContext.current?.jobClass ?? outsideAJob ?? .answer }
}

/// **One piece of work, as the memory manager sees what it holds** — a scheduler job, a latest-wins
/// rebuild on a queue of its own, one frame of the bake. Memory granted while it runs is the work's
/// own until it ends; what it keeps past its end (a layer picture the canvas goes on drawing from) is
/// no longer *in flight*. An answer that holds nothing of its own work and finds nothing to evict waits
/// for what other work in flight hands back, rather than stacking past the budget (`MemoryBudget`'s
/// `makeRoomLocked`, TODO (18)); keyed by work, not by thread, because a pool thread outlives every job
/// it ran and the pictures those jobs kept would otherwise count as the thread's for ever.
final class WorkLedger: @unchecked Sendable {
    /// The work running on this thread — set by `Scheduler` around each job, by `run` around work of
    /// its own, and carried to the threads a walk fans out to (`PixelOps.parallelMap`).
    @TaskLocal static var current: WorkLedger?

    /// The class of the work — an answer waits only for answers and R2 work, never for a bake.
    let jobClass: JobClass
    /// The work this piece runs inside (a job's step inside the job), whose memory it also holds.
    let parent: WorkLedger?
    /// **The peak this work was admitted for** (SCHEDULER.md rule 5, `MemoryBudget.withPeak`): every ask
    /// inside it draws from this first. Read and written under that budget's lock only.
    var peak: MemoryBudget.Peak?
    private let lock = NSLock()
    private var ended = false
    private var onEnd: [@Sendable (WorkLedger) -> Void] = []

    init(jobClass: JobClass, parent: WorkLedger? = nil) {
        self.jobClass = jobClass
        self.parent = parent
    }

    /// Runs `body` as one piece of work of `jobClass`, inside the work running now if there is one.
    static func run<Result>(_ jobClass: JobClass = .current, _ body: () throws -> Result) rethrows -> Result {
        let ledger = WorkLedger(jobClass: jobClass, parent: current)
        defer { ledger.end() }
        return try $current.withValue(ledger, operation: body)
    }

    /// Whether the work is still running.
    var isOpen: Bool { lock.lock(); defer { lock.unlock() }; return !ended }

    /// Calls `observer` when the work ends; false, and never calls it, if it already has. A memory
    /// manager that granted inside it registers once, to stop counting what it kept as in flight.
    func whenEnded(_ observer: @escaping @Sendable (WorkLedger) -> Void) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !ended else { return false }
        onEnd.append(observer)
        return true
    }

    func end() {
        lock.lock()
        let observers = ended ? [] : onEnd
        ended = true
        onEnd = []
        lock.unlock()
        observers.forEach { $0(self) }
    }
}
