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
/// memory the budget could not see (TODO (6), (9)(g)). A step states its facts and the manager decides.
/// **No step is ever let go for memory** (owner, TODO (9)(h), (13)): what its closures hold is charged as
/// an entry that **never comes back** and has no way to disk, so nothing takes it; its pictures are
/// written to disk when the manager wants their room. Only the disk limit below drops the oldest steps.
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
/// Past `spillLimitBytes` on disk, or past `recordLimitBytes` of step records in memory, the oldest
/// steps go, silently.
final class UndoHistory {
    struct Action {
        let label: HistoryActionLabel
        let cost: Int
        /// Picture versions the step keeps alive, which can go to disk and come back.
        var spillables: [any UndoSpillable] = []
        /// **The sound files this step can bring back** (FILM_AND_SOUND.md §6, F4b): a save keeps every file
        /// an undo or redo step still names in the package's `audio/`, so undoing a deleted clip after a save
        /// finds its file (`CanvasManager.soundFilesForSave`).
        var soundAssets: Set<SoundAssetID> = []
        /// The picture versions among `spillables`; they spill on their own through `RasterResidency`.
        nonisolated var pictures: [any UndoSpillable] { spillables.filter { !($0 is ElementStorage) } }
        /// The deltas' elements among `spillables`, which this history writes to disk itself.
        nonisolated var runs: [ElementStorage] { spillables.compactMap { $0 as? ElementStorage } }
        var prepareUndo: () -> Bool = { true }
        var prepareRedo: () -> Bool = { true }
        let undo: () -> Void
        let redo: () -> Void
    }

    /// One step and its charges in the memory manager: what its closures hold, and its pictures.
    fileprivate struct Step {
        let action: Action
        var canSpillCharge: Bool { !action.runs.isEmpty }
        let charge: MemoryBudget.Entry?
        let pictures: MemoryBudget.Entry?
        /// What the step's pictures weigh (a delta's elements are `runs`, charged in `charge` and spilled
        /// with it), read once: `Stack` adds or takes it as the step crosses the newest-steps boundary.
        let pictureBytes: Int

        init(action: Action, charge: MemoryBudget.Entry?, pictures: MemoryBudget.Entry?) {
            self.action = action
            self.charge = charge
            self.pictures = pictures
            pictureBytes = action.pictures.reduce(0) { UndoCost.addingCost($0, $1.spillableBytes) }
        }
        nonisolated var runs: [ElementStorage] { action.runs }
        /// What the step's elements keep on disk now.
        nonisolated var runBytes: Int { runs.reduce(0) { UndoCost.addingCost($0, $1.diskBytes) } }
    }

    /// A stack of steps and the picture bytes of those past its `residentSteps` newest, kept as it changes:
    /// it only grows or shrinks at its top or loses its bottom, so each change reads the one step that
    /// crossed the boundary — a press or a record walks a few steps, never the history.
    fileprivate struct Stack {
        private(set) var steps: [Step] = []
        private(set) var deepPictureBytes = 0

        mutating func push(_ step: Step) {
            steps.append(step)
            if steps.count > UndoHistory.residentSteps {
                deepPictureBytes += steps[steps.count - 1 - UndoHistory.residentSteps].pictureBytes
            }
        }

        mutating func pop() -> Step? {
            if steps.count > UndoHistory.residentSteps {
                deepPictureBytes -= steps[steps.count - 1 - UndoHistory.residentSteps].pictureBytes
            }
            return steps.popLast()
        }

        /// Drops the `count` oldest steps, all of them past the newest ones.
        mutating func dropOldest(_ count: Int) {
            deepPictureBytes -= steps.prefix(count).reduce(0) { $0 + $1.pictureBytes }
            steps.removeFirst(count)
        }

        mutating func removeAll() { steps.removeAll(); deepPictureBytes = 0 }
    }

    private var undos = Stack()
    private var redos = Stack()
    private var undoSteps: [Step] { undos.steps }
    private var redoSteps: [Step] { redos.steps }
    private let budget: MemoryBudget
    /// Where the deltas' elements go on disk; what its pages hold is the elements' share of `spilledBytes`.
    private let pages: UndoPages
    /// The most bytes of spilled pictures the history keeps on disk — read when a step spills.
    private let spillLimit: () -> Int

    var undoStack: [Action] { undoSteps.map(\.action) }
    /// Every sound file a step on either stack names — what a save keeps beside the ones the rows name.
    var soundAssetsNamed: Set<SoundAssetID> {
        (undoSteps + redoSteps).reduce(into: []) { $0.formUnion($1.action.soundAssets) }
    }
    var redoStack: [Action] { redoSteps.map(\.action) }

    /// A step as a recording holds it (TODO 21b): its kind and bytes, never its contents. `cost` is what
    /// the closures hold, `pictureBytes` the picture versions it keeps (in memory or on disk), `diskBytes`
    /// the deltas' elements written out.
    nonisolated struct RecordedStep {
        var label: String
        var cost: Int
        var pictureBytes: Int
        var diskBytes: Int
    }

    /// Both stacks, oldest first.
    nonisolated struct RecordedStacks {
        var undo: [RecordedStep]
        var redo: [RecordedStep]
    }

    /// Both stacks as they stand, taken without walking them (copy-on-write retains) so a recording's main
    /// thread share does not grow with the history; `rows()` is the walk, made off main. `@unchecked`: the
    /// walk reads only a step's label, cost and its pictures' own byte counts, each constant or locked.
    nonisolated struct StackSnapshot: @unchecked Sendable {
        fileprivate let undo: [Step]
        fileprivate let redo: [Step]

        func rows() -> RecordedStacks {
            func row(_ step: Step) -> RecordedStep {
                RecordedStep(label: String(describing: step.action.label), cost: step.action.cost,
                             pictureBytes: step.pictureBytes, diskBytes: step.runBytes)
            }
            return RecordedStacks(undo: undo.map(row), redo: redo.map(row))
        }
    }

    func stackSnapshot() -> StackSnapshot { StackSnapshot(undo: undoSteps, redo: redoSteps) }

    /// **How many steps of each stack keep their pictures in memory** — the owner's "about 5".
    /// Past these, a press reads its pictures back first: MEASURED 133–135 ms for a whole 5000² version
    /// on the Mac's iPad 9 simulator (`UndoSpillLogicTests.testUndoFromDiskLatencyAt5000`), against 0 from
    /// memory — not instant, so the newest five stay in memory. A stroke's patch is its own rectangle.
    static let residentSteps = 5

    init(budget: MemoryBudget = .shared, pages: UndoPages = .shared,
         spillLimit: @escaping () -> Int = UndoHistory.spillLimitBytes) {
        self.budget = budget
        self.pages = pages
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

    /// What the history keeps on disk, and what `spillLimit` bounds: the pictures of the steps past the
    /// resident ones (on disk once the manager has spilled them) and the pages the deltas' elements are
    /// written to. Kept as the stacks change, so a record never walks the history.
    var spilledBytes: Int {
        [undos.deepPictureBytes, redos.deepPictureBytes, pages.diskBytes].reduce(0, UndoCost.addingCost)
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

    /// **What a step keeps in memory however far back it is** — its closures, the handles to what it wrote
    /// out and its entry in the manager: a closure cannot be written to disk, so this stays while the step
    /// does. Not charged to the manager (its tests price undo exactly); bounded by `recordLimitBytes` instead. MEASURED Dec 9
    /// on the iPad 9 simulator: 810 B per one-stroke step, what emptying a 10k-step history gives back
    /// (`UndoHistoryDepthLogicTests.testAStepsRecordFitsRecordBytes`, which fails if a record outgrows this).
    static let recordBytes = 1_024

    /// **The most memory the steps' own records may hold** (TODO 10: nothing grows past a bound with the
    /// history): a sixteenth of the one budget, read from the machine — so the iPad 9's 888 MiB budget keeps
    /// about 56,000 one-stroke steps, a larger machine more. Past it the oldest steps go, silently, as past the
    /// disk limit (owner, TODO (13)). Unlimited depth would need steps whose closures are rebuilt from data on
    /// disk (MEMORY_AUDIT row 5, option B).
    var recordLimitBytes: Int { budget.totalBytes / 16 }

    /// What both stacks' records hold now, at `recordBytes` a step.
    var recordBytesHeld: Int { UndoCost.payloadBytes(count: undoSteps.count + redoSteps.count, stride: Self.recordBytes) }

    func record(_ action: Action) {
        redos.removeAll()
        guard Self.isTrustedCost(action) else {
            // A saturated (`Int.max`) or negative price is an overflowed or invalid one — not a large
            // real step. It cannot be charged, so it is not kept, and it takes the history it would
            // sit on with it rather than leave a step the manager cannot price.
            undos.removeAll()
            onStacksChanged?()
            return
        }
        stateCharge(undoSteps.last, .unlikely)
        undos.push(Step(action: action, charge: charge(action, newest: true),
                              pictures: pictures(of: action)))
        restatePictures()
        restateCharges()
        dropOldestPastTheDiskLimit()
        dropOldestPastTheRecordLimit()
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
        guard let last = undos.pop()?.action else { return false }
        record(.init(label: last.label, cost: UndoCost.addingCost(last.cost, cost), spillables: last.spillables,
                     soundAssets: last.soundAssets,
                     prepareUndo: last.prepareUndo, prepareRedo: last.prepareRedo,
                     undo: { undo(); last.undo() },
                     redo: { last.redo(); redo() }))
        return true
    }

    /// Reverts the most recent action and returns its label, or nil (and does nothing) if the
    /// stack is empty — the caller's signal for whether to raise an "Undid …" notice at all.
    @discardableResult
    func undo() -> HistoryActionLabel? {
        guard let step = undoSteps.last, step.runs.allSatisfy({ $0.load() }), step.action.prepareUndo() else { return nil }
        _ = undos.pop()
        step.action.undo()
        stateCharge(step, .unlikely)
        stateCharge(undoSteps.last, .now)
        redos.push(step)
        restatePictures()
        restateCharges()
        return step.action.label
    }

    /// Reapplies the most recently undone action and returns its label, or nil (and does nothing)
    /// if there is nothing to redo.
    @discardableResult
    func redo() -> HistoryActionLabel? {
        guard let step = redoSteps.last, step.runs.allSatisfy({ $0.load() }), step.action.prepareRedo() else { return nil }
        _ = redos.pop()
        step.action.redo()
        stateCharge(undoSteps.last, .unlikely)
        stateCharge(step, .now)
        undos.push(step)
        restatePictures()
        restateCharges()
        return step.action.label
    }

    func removeAll() {
        undos.removeAll()
        redos.removeAll()
    }

    /// Called whenever steps went without a press — the disk limit — so what mirrors `canUndo` can be
    /// refreshed. Nothing is said to the artist (owner, TODO (13)).
    var onStacksChanged: (() -> Void)?

    private static func isTrustedCost(_ action: Action) -> Bool { action.cost >= 0 && action.cost < Int.max }

    /// The step's charge. For most steps it never comes back and cannot be written out, so the manager
    /// counts it and never takes it. **A step that holds a delta's elements, whatever its size,** says how it
    /// spills (`ElementStorage`, into the shared `UndoPages`), and is written out once it falls past the newest
    /// steps (`restateCharges`) — memory never refuses, it spills (owner), and a million one-stroke steps must
    /// not stay a million steps' elements in memory (TODO 10, MEMORY_AUDIT row 5). Written, its bytes leave
    /// the manager.
    private func charge(_ action: Action, newest: Bool) -> MemoryBudget.Entry? {
        guard action.cost > 0 else { return nil }
        let runs = action.runs
        let spills = !runs.isEmpty
        let entry = budget.entry(Self.budgetName, nextUse: newest ? .now : .unlikely, comesBack: .never,
                                 spill: spills ? { runs.allSatisfy { $0.spill() } } : nil, evict: {})
        entry.update(bytes: action.cost)
        return entry
    }

    /// States a step's charge. A step that can spill is stated by `restateCharges` (a window of the newest
    /// steps), not by being the previous top, so it is left alone here.
    private func stateCharge(_ step: Step?, _ nextUse: MemoryBudget.NextUse) {
        guard let step, let charge = step.charge else { return }
        if step.canSpillCharge { return }
        charge.setNextUse(nextUse)
    }

    /// Like `restatePictures`, for the steps whose elements can go to disk: the `residentSteps` newest of
    /// each stack are wanted (charged again if they were written out and have been read back), the rest
    /// `.unlikely`, which is the manager's cue to write them.
    private func restateCharges() {
        for stack in [undoSteps, redoSteps] {
            for (depth, step) in stack.reversed().prefix(Self.residentSteps + 2).enumerated() where step.canSpillCharge {
                guard let charge = step.charge else { continue }
                if depth < Self.residentSteps {
                    charge.setNextUse(.soon(rank: depth))
                    if charge.bytes == 0, step.runs.allSatisfy(\.isResident) { charge.update(bytes: step.action.cost) }
                } else {
                    charge.setNextUse(.unlikely)
                }
            }
        }
    }

    /// A step's pictures, as one uncharged entry (`RasterResidency` counts their bytes): named so the
    /// manager knows what spilling them would free, and how — each `UndoSpillable` writes itself out.
    private func pictures(of action: Action) -> MemoryBudget.Entry? {
        let spillables = action.pictures
        guard !spillables.isEmpty else { return nil }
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
            let step = spilled[spilled.startIndex + drop]
            over -= UndoCost.addingCost(step.pictureBytes, step.runBytes)
            drop += 1
        }
        guard drop > 0 else { return }
        undos.dropOldest(drop)
        onStacksChanged?()
    }

    /// Drops the oldest undo steps while the records hold more than `recordLimitBytes` — never the newest
    /// steps of the stack — the records' bound, as the disk limit is the written
    /// steps' — so a million strokes keep the newest steps the limit allows, not a million records.
    private func dropOldestPastTheRecordLimit() {
        let over = (recordBytesHeld - recordLimitBytes + Self.recordBytes - 1) / Self.recordBytes
        guard over > 0 else { return }
        // Never the newest steps: a budget too small for even those keeps them, past the cap.
        let drop = min(over, undoSteps.count - Self.residentSteps)
        guard drop > 0 else { return }
        undos.dropOldest(drop)
        onStacksChanged?()
    }
}
