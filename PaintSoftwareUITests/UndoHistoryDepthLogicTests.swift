import XCTest
import CoreGraphics
import Darwin

/// **Undo memory does not grow with the history** — TODO 10, MEMORY_AUDIT row 5 (owner, Dec 9: *"the user can
/// enter in a million strokes"*). Every step past the newest few writes its elements to disk whatever its size,
/// into shared page files (`UndoPages`), and a press reads them back. These grow the history and read what the
/// memory manager is charged, put each list back exactly across the spill boundary, and time a press from disk.
final class UndoHistoryDepthLogicTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("UndoHistoryDepth-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func stroke(_ index: Int, samples count: Int = 20) -> VectorStroke {
        var samples = StrokeSamples(channels: .pressureOnly)
        for step in 0..<count {
            samples.append(VectorSample(x: CGFloat(index % 500) + CGFloat(step) * 0.37, y: CGFloat(index / 500) + 0.123456,
                                        pressure: 0.25 + CGFloat(step % 7) / 10))
        }
        return VectorStroke(brush: Brush(name: "Depth", tip: .round, size: 4),
                            color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                            size: 4, opacity: 1, samples: samples)
    }

    /// A budget whose spills run at once.
    private func budget() -> MemoryBudget {
        let budget = MemoryBudget(totalBytes: 1 << 30)
        budget.spiller = { $0() }
        return budget
    }

    /// Records `old → new` on `canvas` the way `registerVectorElementsUndo` does.
    @discardableResult
    private func record(_ history: UndoHistory, _ canvas: VectorCanvas, to new: [VectorElement],
                        pages: UndoPages) -> VectorElementsDelta {
        let delta = VectorElementsDelta(from: canvas.elements, to: new, pages: pages)
        canvas.restoreElements(.redo, of: delta, changedInk: nil)
        history.record(.init(label: .brushStroke, cost: VectorUndoCost.bytes(of: [delta]),
                             spillables: VectorUndoCost.kept(of: [delta]),
                             undo: { canvas.restoreElements(.undo, of: delta, changedInk: nil) },
                             redo: { canvas.restoreElements(.redo, of: delta, changedInk: nil) }))
        return delta
    }

    /// One stroke added, as a step that touches no canvas — so what grows is the history and nothing else.
    private func recordStroke(_ history: UndoHistory, _ index: Int, pages: UndoPages) {
        let delta = VectorElementsDelta(from: [], to: [.stroke(stroke(index))], pages: pages)
        history.record(.init(label: .brushStroke, cost: VectorUndoCost.bytes(of: [delta]),
                             spillables: VectorUndoCost.kept(of: [delta]),
                             undo: { _ = delta.applied(.undo, to: []) }, redo: { _ = delta.applied(.redo, to: []) }))
    }

    private func heapInUse() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return stats.size_in_use
    }

    /// **1k → 10k → 100k one-stroke steps: what undo holds in memory stops growing.** The manager is charged
    /// for the newest steps only (every older step's elements are on disk, in a few shared pages), and the
    /// steps' own records stop at `stepLimit` — here 5,000, from a budget sized for it — so the heap holds
    /// the same from 10k to 100k steps.
    func testResidentUndoBytesStayFlatAsTheHistoryGrows() {
        let budget = MemoryBudget(totalBytes: 5_000 * 16 * UndoHistory.recordBytes)
        budget.spiller = { $0() }
        let pages = UndoPages(directory: directory)
        let history = UndoHistory(budget: budget, pages: pages, spillLimit: { .max })
        XCTAssertEqual(history.stepLimit, 5_000)
        let stepCost = VectorUndoCost.bytes(of: [VectorElementsDelta(from: [], to: [.stroke(stroke(0))], pages: pages)])
        var charged: [Int] = [], heap: [Int] = [], disk: [Int] = [], steps: [Int] = []
        var recorded = 0
        let heapBefore = heapInUse()
        for target in [1_000, 10_000, 100_000] {
            autoreleasepool {
                while recorded < target { recordStroke(history, recorded, pages: pages); recorded += 1 }
            }
            charged.append(budget.entryBytes(named: UndoHistory.budgetName))
            heap.append(heapInUse() - heapBefore)
            disk.append(pages.diskBytes)
            steps.append(history.undoStack.count)
        }
        print("UNDO-DEPTH steps recorded 1k/10k/100k: kept \(steps); charged \(charged) B; heap growth \(heap) B; "
              + "pages \(pages.pageFiles.count), on disk \(disk) B; step cost \(stepCost) B")
        XCTAssertEqual(steps, [1_000, 5_000, 5_000], "every step up to the limit, then the newest 5,000")
        XCTAssertEqual(charged[0], UndoHistory.residentSteps * stepCost, "only the newest steps are charged")
        XCTAssertEqual(charged[1], charged[0], "flat from 1k to 10k steps")
        XCTAssertEqual(charged[2], charged[0], "flat from 1k to 100k steps")
        XCTAssertLessThan(heap[2] - heap[1], 8 << 20,
                          "the heap holds the same from 10k to 100k steps (90k records would be ~150 MB)")
        XCTAssertLessThanOrEqual(disk[2], disk[1] + disk[1] / 10, "and so does the disk")
        XCTAssertLessThanOrEqual(pages.pageFiles.count, 3, "the elements share pages: not a file per step")
    }

    /// DIAGNOSTIC (temporary): what each stage of making a one-stroke step leaves on the heap, 10k times over.
    func testDiagnosticWhatEachStageLeaves() {
        let pages = UndoPages(directory: directory)
        func perIteration(_ name: String, _ body: (Int) -> Void) {
            let before = heapInUse()
            autoreleasepool { for index in 0..<10_000 { body(index) } }
            print("UNDO-DIAG \(name): \((heapInUse() - before) / 10_000) B per iteration")
        }
        perIteration("nothing") { _ in }
        perIteration("stroke") { _ = stroke($0) }
        perIteration("delta") { _ = VectorElementsDelta(from: [], to: [.stroke(stroke($0))], pages: pages) }
        perIteration("delta+cost") { _ = VectorUndoCost.bytes(of: [VectorElementsDelta(from: [], to: [.stroke(stroke($0))], pages: pages)]) }
        perIteration("delta+kept") { _ = VectorUndoCost.kept(of: [VectorElementsDelta(from: [], to: [.stroke(stroke($0))], pages: pages)]) }
        perIteration("delta+spill") { _ = VectorElementsDelta(from: [], to: [.stroke(stroke($0))], pages: pages).storage.spill() }
        perIteration("delta+spill+load") {
            let delta = VectorElementsDelta(from: [], to: [.stroke(stroke($0))], pages: pages)
            _ = delta.storage.spill(); _ = delta.storage.load()
        }
        let budget = budget()
        perIteration("history of 11, recorded through") { index in
            let history = UndoHistory(budget: budget, pages: pages, spillLimit: { .max })
            recordStroke(history, index, pages: pages)
        }
        let history = UndoHistory(budget: MemoryBudget(totalBytes: 11 * 16 * UndoHistory.recordBytes), pages: pages,
                                  spillLimit: { .max })
        perIteration("one history capped at 11") { recordStroke(history, $0, pages: pages) }
        history.removeAll()
        perIteration("after removeAll, nothing") { _ in }
    }

    /// **`recordBytes` is what a step's record really takes** — 1k → 10k steps under the limit, the heap's
    /// growth per step, which `stepLimit` divides the budget by. Red if a record outgrows the constant.
    func testAStepsRecordFitsRecordBytes() {
        let budget = budget()
        let pages = UndoPages(directory: directory)
        let history = UndoHistory(budget: budget, pages: pages, spillLimit: { .max })
        var recorded = 0, heap: [Int] = []
        for target in [1_000, 10_000] {
            autoreleasepool {
                while recorded < target { recordStroke(history, recorded, pages: pages); recorded += 1 }
            }
            heap.append(heapInUse())
        }
        XCTAssertEqual(history.undoStack.count, 10_000, "PREMISE: under the limit")
        let perStep = (heap[1] - heap[0]) / 9_000
        print("UNDO-DEPTH a one-stroke step's record: \(perStep) B (recordBytes \(UndoHistory.recordBytes))")
        XCTAssertLessThanOrEqual(perStep, UndoHistory.recordBytes)
    }

    /// **Undo and Redo across the spill boundary put each list back exactly** — adds, an erase that splits
    /// a stroke, and a new stroke after undoing (the redo stack goes), every press compared with the list
    /// that stood there.
    func testUndoAndRedoAcrossTheSpillBoundaryPutEveryListBack() {
        let pages = UndoPages(directory: directory)
        let history = UndoHistory(budget: budget(), pages: pages, spillLimit: { .max })
        let canvas = VectorCanvas(size: CGSize(width: 64, height: 64), elements: [])
        var lists: [[VectorElement]] = [[]]
        var deltas: [VectorElementsDelta] = []
        for index in 0..<40 {
            var new = canvas.elements
            if index % 7 == 6, new.count > 3 {
                // An erase through the middle: one stroke out, its two halves in.
                new.remove(at: new.count / 2)
                new.insert(contentsOf: [.stroke(stroke(1000 + index, samples: 8)), .stroke(stroke(2000 + index, samples: 9))],
                           at: new.count / 2)
            } else {
                new.append(.stroke(stroke(index)))
            }
            deltas.append(record(history, canvas, to: new, pages: pages))
            lists.append(canvas.elements)
        }
        for (index, delta) in deltas.enumerated() {
            XCTAssertEqual(delta.storage.isResident, index >= deltas.count - UndoHistory.residentSteps,
                           "step \(index): only the newest steps' elements are in memory")
        }
        func assertShows(_ expected: [VectorElement], _ message: String) {
            XCTAssertEqual(canvas.elements.map(\.id), expected.map(\.id), "\(message): ids and order")
            XCTAssertTrue(canvas.elements == expected, "\(message): content")
        }
        for index in stride(from: 39, through: 0, by: -1) {
            XCTAssertEqual(history.undo(), .brushStroke)
            assertShows(lists[index], "undo to \(index)")
        }
        XCTAssertFalse(history.canUndo)
        for index in 1...40 {
            XCTAssertEqual(history.redo(), .brushStroke)
            assertShows(lists[index], "redo to \(index)")
        }
        for index in stride(from: 39, through: 20, by: -1) {
            history.undo()
            assertShows(lists[index], "undo again to \(index)")
        }
        record(history, canvas, to: canvas.elements + [.stroke(stroke(9999))], pages: pages)
        XCTAssertFalse(history.canRedo, "a new stroke ends the redo stack")
        history.undo()
        assertShows(lists[20], "the new stroke undone")
        for index in stride(from: 19, through: 0, by: -1) {
            history.undo()
            assertShows(lists[index], "and on down to \(index)")
        }
    }

    /// **A step read back and written out again costs no second write**, and the pages go with the steps:
    /// emptied, the history leaves no page file behind.
    func testPagesAreWrittenOnceAndGoWithTheirSteps() {
        let pages = UndoPages(directory: directory)
        autoreleasepool {
            let history = UndoHistory(budget: budget(), pages: pages, spillLimit: { .max })
            for index in 0..<200 { recordStroke(history, index, pages: pages) }
            // One trip down and back first: the newest five are written the first time they fall deep.
            for _ in 0..<50 { history.undo() }
            for _ in 0..<50 { history.redo() }
            let written = pages.diskBytes
            XCTAssertGreaterThan(written, 0)
            for _ in 0..<50 { history.undo() }
            for _ in 0..<50 { history.redo() }
            XCTAssertEqual(pages.diskBytes, written, "read back and written out again: the same bytes, not a copy")
            history.removeAll()
        }
        XCTAssertEqual(pages.diskBytes, 0, "every payload went with its step")
        XCTAssertEqual(pages.pageFiles.count, 1, "only the page still being filled is left")
    }

    /// **The disk limit counts the elements' pages too, and drops the oldest steps past it** — never the
    /// newest, and only as many as it must.
    func testPastTheDiskLimitTheOldestStepsGoAndThePagesShrink() {
        let pages = UndoPages(directory: directory)
        let probe = UndoHistory(budget: budget(), pages: pages, spillLimit: { .max })
        for index in 0..<(UndoHistory.residentSteps + 101) { recordStroke(probe, index, pages: pages) }
        let perStep = pages.diskBytes / 101
        probe.removeAll()
        XCTAssertGreaterThan(perStep, 0, "PREMISE: a stroke's elements take room on disk")

        let limit = perStep * 50
        let history = UndoHistory(budget: budget(), pages: pages, spillLimit: { limit })
        var trimmed = 0
        history.onStacksChanged = { trimmed += 1 }
        for index in 0..<500 { recordStroke(history, index, pages: pages) }
        XCTAssertLessThanOrEqual(history.spilledBytes, limit)
        XCTAssertLessThanOrEqual(pages.diskBytes, limit)
        XCTAssertGreaterThan(history.undoStack.count, UndoHistory.residentSteps + 40, "about fifty spilled steps kept")
        XCTAssertLessThan(history.undoStack.count, 500, "the oldest went")
        XCTAssertGreaterThan(trimmed, 0)
    }

    /// **A press that reads its step back from disk** — one-stroke steps, a thousand presses past the newest
    /// few, each timed. Printed, not asserted (no wall-clock assertions in the fast tier).
    func testUndoAndRedoFromDiskLatency() {
        let pages = UndoPages(directory: directory)
        let history = UndoHistory(budget: budget(), pages: pages, spillLimit: { .max })
        for index in 0..<2_000 { recordStroke(history, index, pages: pages) }
        var undo: [Double] = [], redo: [Double] = []
        for _ in 0..<1_000 {
            let start = CACurrentMediaTime()
            XCTAssertNotNil(history.undo())
            undo.append((CACurrentMediaTime() - start) * 1000)
        }
        for _ in 0..<1_000 {
            let start = CACurrentMediaTime()
            XCTAssertNotNil(history.redo())
            redo.append((CACurrentMediaTime() - start) * 1000)
        }
        func line(_ values: [Double]) -> String {
            let sorted = values.sorted()
            return String(format: "median %.3f ms, p99 %.3f ms, max %.3f ms",
                          sorted[sorted.count / 2], sorted[sorted.count * 99 / 100], sorted.last!)
        }
        print("UNDO-DEPTH one-stroke step from disk: undo \(line(undo)); redo \(line(redo))")
    }
}
