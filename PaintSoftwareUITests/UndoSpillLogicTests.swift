import UIKit
import XCTest

/// **About five undo steps are memory, the rest are disk** (owner, Nov 29, TODO (9)(h)), and the memory
/// manager — not the history — decides when a step's pictures are written (`MemoryBudget.entry(spill:)`).
/// Each test reads the pixels a step brings back, not only what the history says it holds.
final class UndoSpillLogicTests: XCTestCase {

    private let side = 64

    /// A picture version of one flat colour, made through `owner` as every raster version is.
    private func version(_ owner: RasterResidency, _ colour: UIColor, side: Int? = nil) throws -> RasterSource {
        let side = side ?? self.side
        return try RasterSource.render(size: CGSize(width: side, height: side), using: owner) { context in
            context.setFillColor(colour.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }.get()
    }

    /// The red channel of `source`'s centre pixel, read from the pixels it resolves to now.
    private func red(of source: RasterSource) throws -> UInt8 {
        let image = try XCTUnwrap(try source.resolveImage().get().cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
        return pixel[0]
    }

    /// A budget whose spills run at once, on the package queue as the app's R3 job's checkpoint does.
    private func budget(_ bytes: Int = 1 << 30) -> MemoryBudget {
        let budget = MemoryBudget(totalBytes: bytes)
        budget.spiller = { write in ProjectStore.serializingPackageMutation { write() } }
        return budget
    }

    /// Eight steps, each keeping its own picture version: the five newest stay in memory, the three
    /// older are written out, and Undo back through all eight shows each step's own colour.
    func testStepsPastTheNewestFiveAreWrittenOutAndUndoReadsTheRightPixelsBack() throws {
        let owner = RasterResidency(budgetBytes: 1 << 30, makeRoom: { _ in true })
        let budget = budget()
        let history = UndoHistory(budget: budget, spillLimit: { .max })
        let reds: [UInt8] = [10, 40, 70, 100, 130, 160, 190, 220]
        var sources: [RasterSource] = []
        var shown: UInt8 = 0
        for (index, value) in reds.enumerated() {
            let source = try version(owner, UIColor(red: CGFloat(value) / 255, green: 0, blue: 0, alpha: 1))
            sources.append(source)
            let previous = shown
            history.record(.init(label: .brushStroke, cost: 0, spillables: [source],
                                 undo: { shown = previous }, redo: { shown = value }))
            shown = value
            XCTAssertEqual(history.undoStack.count, index + 1)
        }
        XCTAssertEqual(UndoHistory.residentSteps, 5)
        for (index, source) in sources.enumerated() {
            XCTAssertEqual(source.isResident, index >= reds.count - UndoHistory.residentSteps,
                           "step \(index): in memory only among the newest five")
        }
        XCTAssertEqual(budget.spills, reds.count - UndoHistory.residentSteps, "the manager wrote each older step once")
        XCTAssertEqual(budget.entryBytes(named: UndoHistory.picturesName), side * side * 4 * UndoHistory.residentSteps,
                       "a written step leaves the manager; the newest five are still named")
        XCTAssertEqual(history.spilledBytes, side * side * 4 * 3)
        // Undo the whole way down: each press's own picture comes back from wherever it is.
        for index in stride(from: reds.count - 1, through: 0, by: -1) {
            XCTAssertEqual(try red(of: sources[index]), reds[index], "step \(index)'s picture, read back")
            XCTAssertEqual(history.undo(), .brushStroke)
            XCTAssertEqual(shown, index == 0 ? 0 : reds[index - 1])
        }
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.redo(), .brushStroke)
        XCTAssertEqual(shown, reds[0])
    }

    /// **The history charges the manager nothing for pictures**: they are `RasterResidency`'s. Priced a
    /// second time here, as before, a 5000² raster stroke charged both its patches to an entry the
    /// manager could not take, and a few strokes refused every other grant.
    func testPicturesAreNotChargedTwiceSoUndoLeavesRoomForEveryoneElse() throws {
        let owner = RasterResidency(budgetBytes: 1 << 30, makeRoom: { _ in true })
        let picture = side * side * 4
        let budget = budget(picture * 4)
        let history = UndoHistory(budget: budget, spillLimit: { .max })
        for value in [CGFloat(0.2), 0.4, 0.6, 0.8] {
            let before = try version(owner, UIColor(red: value, green: 0, blue: 0, alpha: 1))
            let after = try version(owner, UIColor(red: value, green: 0.5, blue: 0, alpha: 1))
            history.record(.init(label: .brushStroke, cost: 64, spillables: [before, after], undo: {}, redo: {}))
        }
        XCTAssertEqual(history.currentPictureBytes, picture * 8)
        XCTAssertEqual(budget.heldBytes, 64 * 4, "only what the closures hold outright is charged here")
        XCTAssertNotNil(budget.admit(picture * 3, as: .later), "the history leaves background work its room")
        XCTAssertEqual(history.undoStack.count, 4, "and nothing was taken from the history for it")
    }

    /// **"If disk gets dangerously high, delete the oldest"**: past the disk limit the oldest steps go,
    /// silently (the `canUndo` mirror is refreshed), and the raster store's files go with their last reference.
    func testPastTheDiskLimitTheOldestStepsGoAndTheirFilesWithThem() throws {
        let owner = RasterResidency(budgetBytes: 1 << 30, makeRoom: { _ in true })
        let picture = side * side * 4
        let history = UndoHistory(budget: budget(), spillLimit: { picture * 2 })
        var refreshed = 0
        history.onStacksChanged = { refreshed += 1 }
        var oldest: URL?
        for index in 0..<9 {
            try autoreleasepool {
                let source = try version(owner, UIColor(red: CGFloat(index) / 10, green: 0, blue: 1, alpha: 1))
                history.record(.init(label: .brushStroke, cost: 0, spillables: [source], undo: {}, redo: {}))
                if index == 0 {
                    oldest = try ProjectStore.serializingPackageMutation { try source.checkpointForEviction().get().url }
                }
            }
        }
        XCTAssertEqual(history.undoStack.count, UndoHistory.residentSteps + 2, "two steps' pictures fit the limit")
        XCTAssertLessThanOrEqual(history.spilledBytes, picture * 2)
        XCTAssertEqual(refreshed, 2, "the canUndo mirror is refreshed each time steps go")
        let url = try XCTUnwrap(oldest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "the oldest step's file went with it")
        XCTAssertEqual(UndoHistory.spillLimit(freeBytes: 100 << 30), 4 << 30, "at most 4 GiB")
        XCTAssertEqual(UndoHistory.spillLimit(freeBytes: 10 << 30), 1 << 30, "a tenth of what is free")
        XCTAssertEqual(UndoHistory.spillLimit(freeBytes: 2 << 30), 0, "and never below 2 GiB free")
    }

    /// **The manager spills, the feature states facts**: an entry with a spill is written once it is
    /// stated `.unlikely`, leaves the manager, and is spilled again after it is wanted and charged again.
    func testAnEntryIsSpilledWhenItIsStatedUnlikelyAndAgainAfterItIsWanted() {
        let budget = budget()
        var writes = 0
        let entry = budget.entry("spillable", nextUse: .soon(rank: 0), comesBack: .never, charged: false,
                                 spill: { writes += 1; return true }, evict: {})
        entry.update(bytes: 1000)
        XCTAssertEqual(writes, 0, "wanted soon: kept")
        entry.setNextUse(.unlikely)
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(budget.entryBytes(named: "spillable"), 0, "written, it leaves the manager")
        entry.setNextUse(.soon(rank: 1))
        entry.update(bytes: 1000)
        XCTAssertEqual(writes, 1, "wanted again and charged again: kept")
        entry.setNextUse(.unlikely)
        XCTAssertEqual(writes, 2)
        let busy = budget.entry("busy", nextUse: .unlikely, comesBack: .never, charged: false,
                                spill: { false }, evict: {})
        busy.update(bytes: 1000)
        XCTAssertEqual(budget.entryBytes(named: "busy"), 1000, "a spill that could not write keeps the bytes")
    }

    /// **An answer short of room writes the artist's work out; it never drops it** (TODO.md queue (13)).
    /// Of two `.never` entries — undo pictures that can be written to disk, and an undo step's own record
    /// that cannot — the answer takes the first by writing it out and leaves the second, then is granted
    /// what is still short past the budget. Background work takes neither.
    func testAnAnswerWritesUndoOutAndNeverDropsWhatCannotBeWritten() {
        let budget = MemoryBudget(totalBytes: 100)
        budget.spiller = { $0() }
        var written = 0, dropped = false
        let pictures = budget.entry("pictures", nextUse: .soon(rank: 1), comesBack: .never,
                                    spill: { written += 1; return true },
                                    evict: { budget.spiller { written += 1 } })
        pictures.update(bytes: 40)
        let record = budget.entry("record", nextUse: .unlikely, comesBack: .never) { dropped = true }
        record.update(bytes: 40)
        XCTAssertNil(budget.admit(70, as: .later), "background work takes no undo")
        XCTAssertEqual(written, 0)
        let grant = budget.admit(70, as: .answer)
        XCTAssertNotNil(grant, "an answer is granted")
        XCTAssertEqual(written, 1, "the pictures were written out to make its room")
        XCTAssertFalse(dropped, "and the record that cannot be written was kept")
        XCTAssertEqual(budget.overdrafts, 1, "the 10 still short is granted past the budget")
        withExtendedLifetime((pictures, record, grant)) {}
    }

    /// **Settling past the budget and the system's pressure write undo out the same way** — the pictures
    /// go to disk, the record that cannot be written stays — so no path in the manager drops undo
    /// (TODO.md (13): the playcheck's `undoHistoryTrimmed` came from `settle` after a cache memo).
    func testSettleAndPressureWriteUndoOutAndNeverDropWhatCannotBeWritten() {
        for path in ["settle", "warning", "background"] {
            let budget = MemoryBudget(totalBytes: 50)
            budget.spiller = { $0() }
            var written = 0, dropped = false
            let pictures = budget.entry("pictures", nextUse: .soon(rank: 1), comesBack: .never,
                                        spill: { written += 1; return true },
                                        evict: { budget.spiller { written += 1 } })
            pictures.update(bytes: 40)
            let record = budget.entry("record", nextUse: .unlikely, comesBack: .never) { dropped = true }
            record.update(bytes: 40)
            switch path {
            case "settle": budget.settle()
            case "warning": budget.trim(for: .warning)
            default: budget.trim(for: .background)
            }
            XCTAssertEqual(written, 1, "\(path): the pictures were written out")
            XCTAssertFalse(dropped, "\(path): the record that cannot be written was kept")
            XCTAssertEqual(budget.entryBytes(named: "record"), 40, "\(path): and is still counted")
            withExtendedLifetime((pictures, record)) {}
        }
    }

    /// **Undo from disk against Undo from memory, at the owner's canvas** — a 5000² picture version read
    /// back after it was written out, against the same version still in memory. Printed, not asserted
    /// (no wall-clock assertions in the fast tier); four samples each.
    func testUndoFromDiskLatencyAt5000() throws {
        let owner = RasterResidency(budgetBytes: 1 << 30, makeRoom: { _ in true })
        var memory: [Double] = [], disk: [Double] = []
        for sample in 0..<4 {
            try autoreleasepool {
                let source = try version(owner, UIColor(red: 0.3, green: CGFloat(sample) / 4, blue: 0.1, alpha: 1), side: 5000)
                var start = CACurrentMediaTime()
                _ = try source.resolveImage().get()
                memory.append((CACurrentMediaTime() - start) * 1000)
                XCTAssertTrue(ProjectStore.serializingPackageMutation { source.spill() })
                XCTAssertFalse(source.isResident)
                start = CACurrentMediaTime()
                let image = try source.resolveImage().get()
                disk.append((CACurrentMediaTime() - start) * 1000)
                XCTAssertEqual(image.cgImage?.width, 5000)
                XCTAssertEqual(Int(try red(of: source)), 77, accuracy: 1, "the version read back is the one written")
            }
        }
        print(String(format: "UNDO-SPILL 5000² resolve: memory %@ ms; disk %@ ms",
                     memory.map { String(format: "%.1f", $0) }.joined(separator: ","),
                     disk.map { String(format: "%.1f", $0) }.joined(separator: ",")))
    }
}
