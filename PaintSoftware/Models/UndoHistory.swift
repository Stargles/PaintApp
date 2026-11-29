import Foundation

/// **What an undo step retains, priced in bytes** — the arithmetic every recorder prices its step with.
/// What the history may hold is not decided here: each step is an entry in the one memory manager
/// (`UndoHistory`, `MemoryBudget`), so undo shares the app's one number instead of keeping a cap of its
/// own beside it (SCHEDULER_DESIGN.md §3, S4).
enum UndoCost {

    /// Invalid/overflowed retained-byte arithmetic must refuse/trim conservatively, never wrap into
    /// a cheap action. These prices are nonnegative payloads, not signed coordinate arithmetic.
    nonisolated static func addingCost(_ lhs: Int, _ rhs: Int) -> Int {
        guard lhs >= 0, rhs >= 0 else { return Int.max }
        let (bytes, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int.max : bytes
    }

    nonisolated static func payloadBytes(count: Int, stride: Int) -> Int {
        guard count >= 0, stride >= 0 else { return Int.max }
        let (bytes, overflow) = count.multipliedReportingOverflow(by: stride)
        return overflow ? Int.max : bytes
    }
}

/// **Something an undo step keeps alive that can be written to disk and read back** — a picture
/// version (`RasterSource`). `spill` writes it out and lets its memory go, answering false when it
/// could not (busy, or the write failed) so it is kept; reading it back is the owner's own business on
/// the next use.
protocol UndoSpillable: AnyObject {
    var spillableBytes: Int { get }
    func spill() -> Bool
}

/// A single global undo/redo stack shared by every mutating action in the app (strokes, fills,
/// layer/folder structure, animation timeline edits, ...). Callers describe *what changed* as an
/// `undo`/`redo` closure pair plus the bytes it retains, and hand it to `record(_:)` — this class owns
/// all the undo/redo stack bookkeeping so that logic exists in exactly one place.
///
/// **Every step is an entry in the one memory manager** (`MemoryBudget`, SCHEDULER_DESIGN.md §3), not
/// a share of a cap of its own: the 192 MiB `physical / 16` cap it used to keep beside the budget was
/// memory the budget could not see (TODO (6), (9)(g)). A step states its facts and the manager decides:
/// it **never comes back** once let go (it is the artist's work), so R2 and R3 can never take it and it
/// goes after every picture that can be made again; and **the newest undo step is in use now**, so
/// nothing takes it — one oversized step at a 5000² canvas stays undoable whatever it costs
/// (docs/AUDIT-2026-11-16.md finding 3). When the manager lets a step go, that step and every step
/// older on its stack go with it (a history cannot skip one), on the main actor, and the artist is
/// told once (`onStepsDropped`).
///
/// **About five steps are memory, the rest are disk** (owner, Nov 29, TODO (9)(h): *"Undo: about 5
/// steps in memory, the rest offloaded to disk; if disk gets dangerously high, delete the oldest"*).
/// What a step keeps comes in two kinds, stated apart:
/// - `cost` — bytes its closures hold outright (element lists, structure snapshots). Charged to the
///   manager as the step's entry.
/// - `spillables` — the picture versions it keeps alive (`RasterSource`s): owned and counted by
///   `RasterResidency`, which can write them to the project's raster store and read them back. Charged
///   once, there — never a second time here, which is what filled the budget with undo before
///   (a 5000² raster stroke priced its two patches into a `.never` entry the manager could not take).
///   A step past the `residentSteps` newest of its stack states its spillables `.unlikely`, and the
///   manager writes them out (`MemoryBudget.entry(spill:)`); Undo back to it reads them in.
/// Past `spillLimitBytes` on disk the oldest steps go, as a memory warning's trim does.
final class UndoHistory {
    struct Action {
        let label: HistoryActionLabel
        let cost: Int
        /// Picture versions the step keeps alive, which can go to disk and come back.
        var spillables: [any UndoSpillable] = []
        var prepareUndo: () -> Bool = { true }
        var prepareRedo: () -> Bool = { true }
        let undo: () -> Void
        let redo: () -> Void
    }

    /// One step and its charges in the memory manager: what its closures hold, and its pictures.
    private struct Step {
        let action: Action
        let charge: MemoryBudget.Entry?
        let pictures: MemoryBudget.Entry?
        var pictureBytes: Int { action.spillables.reduce(0) { UndoCost.addingCost($0, $1.spillableBytes) } }
    }

    private var undoSteps: [Step] = []
    private var redoSteps: [Step] = []
    private let budget: MemoryBudget
    /// The most bytes of spilled pictures the history keeps on disk — read when a step spills.
    private let spillLimit: () -> Int

    var undoStack: [Action] { undoSteps.map(\.action) }
    var redoStack: [Action] { redoSteps.map(\.action) }

    /// **How many steps of each stack keep their pictures in memory** — the owner's "about 5".
    /// Past these, a press reads its pictures back first: MEASURED 133–135 ms for a whole 5000² version
    /// on the Mac's iPad 9 simulator (`UndoSpillLogicTests.testUndoFromDiskLatencyAt5000`), against 0 from
    /// memory — not instant, so the newest five stay in memory. A stroke's patch is its own rectangle.
    static let residentSteps = 5

    init(budget: MemoryBudget = .shared, spillLimit: @escaping () -> Int = UndoHistory.spillLimitBytes) {
        self.budget = budget
        self.spillLimit = spillLimit
    }

    /// **"If disk gets dangerously high, delete the oldest"** — SCHEDULER_DESIGN.md §3's one disk limit,
    /// `min(4 GiB, 10% of free disk)`, always leaving 2 GiB free. Read from the volume, so a larger
    /// device keeps more history; 0 when it cannot be read, which keeps only what memory holds.
    static func spillLimitBytes() -> Int {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
        let free = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage.map(Int.init) ?? 0
        return spillLimit(freeBytes: free)
    }

    static func spillLimit(freeBytes: Int) -> Int {
        max(0, min(4 << 30, freeBytes / 10, freeBytes - (2 << 30)))
    }

    /// Bytes of pictures that steps past the resident ones keep — on disk once the manager has spilled
    /// them, and what `spillLimit` bounds.
    var spilledBytes: Int {
        [undoSteps, redoSteps].reduce(0) { sum, stack in
            stack.dropLast(Self.residentSteps).reduce(sum) { UndoCost.addingCost($0, $1.pictureBytes) }
        }
    }

    var canUndo: Bool { !undoSteps.isEmpty }
    var canRedo: Bool { !redoSteps.isEmpty }

    /// Approximate retained bytes across both stacks — what the steps are charged in the manager.
    var currentCost: Int {
        UndoCost.addingCost(undoSteps.reduce(0) { UndoCost.addingCost($0, $1.action.cost) },
                            redoSteps.reduce(0) { UndoCost.addingCost($0, $1.action.cost) })
    }

    /// Bytes of picture versions both stacks keep alive — `RasterResidency`'s, in memory or on disk.
    var currentPictureBytes: Int {
        (undoSteps + redoSteps).reduce(0) { UndoCost.addingCost($0, $1.pictureBytes) }
    }

    /// The most one step may retain: all of the one budget. A step priced above it could never be held,
    /// so work that builds one (a fill mend) refuses before it starts rather than after.
    var largestStepBytes: Int { budget.totalBytes }

    /// The manager's name for undo steps.
    static let budgetName = "UndoHistory"

    func record(_ action: Action) {
        redoSteps.removeAll()
        guard Self.isTrustedCost(action) else {
            // A saturated (`Int.max`) or negative price is an overflowed or invalid one — not a large
            // real step. It cannot be charged, so it is not kept, and it takes the history it would
            // sit on with it rather than leave a step the manager cannot price.
            dropped(undoSteps.count + 1)
            undoSteps.removeAll()
            return
        }
        undoSteps.last?.charge?.setNextUse(.unlikely)
        undoSteps.append(Step(action: action, charge: charge(action.cost, newest: true),
                              pictures: pictures(of: action)))
        restatePictures()
        dropOldestPastTheDiskLimit()
    }

    /// **Folds another pair of closures into the step already on top of the stack**, so a change made
    /// *after* that step was recorded but belonging to the same artist action is taken back by the
    /// same single press.
    ///
    /// **Why this exists rather than a second `record`.** Some writers only learn what they owe after
    /// the step that carries it has been recorded: a vector Move records one step per nudge, and the
    /// pose baseline §2.27 holds is written at the *commit*, after the last nudge's step is already
    /// here. Recording it separately would cost the artist two presses to undo one Move, which
    /// LASSO_MOVE.md §5.5 rules out; leaving it unrecorded is worse, because the geometry then comes
    /// back and a phantom baseline stays behind to seed an animation the artist undid.
    ///
    /// **Order is LIFO on the way back and chronological on the way forward**: the extension happened
    /// after the step, so undo runs the extension first and redo runs it last. Both directions
    /// therefore see the document in the state the original closures were written against.
    ///
    /// The redo stack is deliberately left alone — `record` has just cleared it, and an extension is
    /// not a new action.
    ///
    /// - Returns: false when there is no step to extend, which is the caller's signal that it must
    ///   record one of its own or do nothing.
    @discardableResult
    func extendLast(cost: Int = 0, undo: @escaping () -> Void, redo: @escaping () -> Void) -> Bool {
        guard let last = undoSteps.popLast()?.action else { return false }
        record(.init(label: last.label, cost: UndoCost.addingCost(last.cost, cost), spillables: last.spillables,
                     prepareUndo: last.prepareUndo, prepareRedo: last.prepareRedo,
                     undo: { undo(); last.undo() },
                     redo: { last.redo(); redo() }))
        return true
    }

    /// Reverts the most recent action and returns its label, or nil (and does nothing) if the
    /// stack is empty — the caller's signal for whether to raise an "Undid …" notice at all.
    @discardableResult
    func undo() -> HistoryActionLabel? {
        guard let step = undoSteps.last, step.action.prepareUndo() else { return nil }
        undoSteps.removeLast()
        step.action.undo()
        step.charge?.setNextUse(.unlikely)
        undoSteps.last?.charge?.setNextUse(.now)
        redoSteps.append(step)
        restatePictures()
        return step.action.label
    }

    /// Reapplies the most recently undone action and returns its label, or nil (and does nothing)
    /// if there is nothing to redo.
    @discardableResult
    func redo() -> HistoryActionLabel? {
        guard let step = redoSteps.last, step.action.prepareRedo() else { return nil }
        redoSteps.removeLast()
        step.action.redo()
        undoSteps.last?.charge?.setNextUse(.unlikely)
        step.charge?.setNextUse(.now)
        undoSteps.append(step)
        restatePictures()
        return step.action.label
    }

    func removeAll() {
        undoSteps.removeAll()
        redoSteps.removeAll()
        dropNoticeArmed = true
    }

    /// Called (once per history, until `removeAll`) the first time the manager lets steps go, with
    /// how many went. Dropping on every later record would raise a notice on every stroke at a canvas
    /// where each step is most of the budget, so the history says it once and stays quiet.
    var onStepsDropped: ((Int) -> Void)?
    /// Called whenever the manager has let steps go, so what mirrors `canUndo` can be refreshed.
    var onStacksChanged: (() -> Void)?
    private var dropNoticeArmed = true

    private static func isTrustedCost(_ action: Action) -> Bool { action.cost >= 0 && action.cost < Int.max }

    /// The step's charge: never comes back, in use now while it is the newest undo step.
    private func charge(_ bytes: Int, newest: Bool) -> MemoryBudget.Entry? {
        guard bytes > 0 else { return nil }
        let owner = MemoryBudget.EntryRef()
        let entry = budget.entry(Self.budgetName, nextUse: newest ? .now : .unlikely, comesBack: .never) { [weak self] in
            // The manager evicts on whichever thread asked for room; the stacks are the main actor's.
            guard Thread.isMainThread else {
                DispatchQueue.main.async { [weak self] in self?.letGo(owner.entry) }
                return
            }
            MainActor.assumeIsolated { self?.letGo(owner.entry) }
        }
        owner.entry = entry
        entry.update(bytes: bytes)
        return entry
    }

    /// A step's pictures, as one uncharged entry (`RasterResidency` counts their bytes): named so the
    /// manager knows what spilling them would free, and how — each `UndoSpillable` writes itself out.
    private func pictures(of action: Action) -> MemoryBudget.Entry? {
        guard !action.spillables.isEmpty else { return nil }
        let spillables = action.spillables
        let write = { spillables.allSatisfy { $0.spill() } }
        // Taken for room, it is written out (as R3, off the asker's thread) rather than lost: the pictures
        // are the artist's work, and disk is where they go when memory is wanted.
        let budget = budget
        let entry = budget.entry(Self.picturesName, nextUse: .soon(rank: 0), comesBack: .never, charged: false,
                                 spill: write, evict: { budget.spiller { _ = write() } })
        entry.update(bytes: spillables.reduce(0) { UndoCost.addingCost($0, $1.spillableBytes) })
        return entry
    }

    /// The manager's name for undo steps' pictures.
    static let picturesName = "UndoHistory pictures"

    /// **States which steps' pictures are wanted**: the `residentSteps` newest of each stack, nearest
    /// first, and `.unlikely` past them — which is the manager's cue to write them out. Only the steps
    /// at the boundary move on a press, so this walks a few steps, not the history.
    private func restatePictures() {
        for stack in [undoSteps, redoSteps] {
            for (depth, step) in stack.reversed().prefix(Self.residentSteps + 2).enumerated() {
                guard let pictures = step.pictures else { continue }
                if depth < Self.residentSteps {
                    // Wanted again (an Undo back into the window): stated first, then named again, so the
                    // manager can write it out again the next time it falls past.
                    pictures.setNextUse(.soon(rank: depth))
                    if pictures.bytes == 0 { pictures.update(bytes: step.pictureBytes) }
                } else {
                    pictures.setNextUse(.unlikely)
                }
            }
        }
    }

    /// Drops the oldest undo steps while what the history keeps on disk is past `spillLimit`.
    private func dropOldestPastTheDiskLimit() {
        guard spilledBytes > 0 else { return }
        let limit = spillLimit()
        var drop = 0
        var over = spilledBytes - limit
        let spilled = undoSteps.dropLast(Self.residentSteps)
        while over > 0, drop < spilled.count {
            over -= spilled[spilled.startIndex + drop].pictureBytes
            drop += 1
        }
        guard drop > 0 else { return }
        undoSteps.removeFirst(drop)
        dropped(drop)
    }

    /// The manager let `entry` go: its step and every older step on the same stack go with it.
    private func letGo(_ entry: MemoryBudget.Entry?) {
        guard let entry else { return }
        if let index = undoSteps.firstIndex(where: { $0.charge === entry }) {
            undoSteps.removeFirst(index + 1)
            dropped(index + 1)
        } else if let index = redoSteps.firstIndex(where: { $0.charge === entry }) {
            redoSteps.removeFirst(index + 1)
            dropped(index + 1)
        }
    }

    private func dropped(_ count: Int) {
        guard count > 0 else { return }
        onStacksChanged?()
        if dropNoticeArmed {
            dropNoticeArmed = false
            onStepsDropped?(count)
        }
    }
}
