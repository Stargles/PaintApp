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
final class UndoHistory {
    struct Action {
        let label: HistoryActionLabel
        let cost: Int
        var prepareUndo: () -> Bool = { true }
        var prepareRedo: () -> Bool = { true }
        let undo: () -> Void
        let redo: () -> Void
    }

    /// One step and its charge in the memory manager.
    private struct Step {
        let action: Action
        let charge: MemoryBudget.Entry?
    }

    private var undoSteps: [Step] = []
    private var redoSteps: [Step] = []
    private let budget: MemoryBudget

    var undoStack: [Action] { undoSteps.map(\.action) }
    var redoStack: [Action] { redoSteps.map(\.action) }

    init(budget: MemoryBudget = .shared) {
        self.budget = budget
    }

    var canUndo: Bool { !undoSteps.isEmpty }
    var canRedo: Bool { !redoSteps.isEmpty }

    /// Approximate retained bytes across both stacks — what the steps are charged in the manager.
    var currentCost: Int {
        UndoCost.addingCost(undoSteps.reduce(0) { UndoCost.addingCost($0, $1.action.cost) },
                            redoSteps.reduce(0) { UndoCost.addingCost($0, $1.action.cost) })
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
        undoSteps.append(Step(action: action, charge: charge(action.cost, newest: true)))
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
        record(.init(label: last.label, cost: UndoCost.addingCost(last.cost, cost),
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
