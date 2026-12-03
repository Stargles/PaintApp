import XCTest
import CoreGraphics

/// **A vector undo step holds what the edit changed** — TODO 16. `VectorElementsDelta` is the whole of it:
/// the elements an edit removed and inserted, each where it was, applied to whatever the canvas holds.
/// These pin the two properties a step lives on: a press puts the list back **exactly** (ids, order and
/// content, in both directions, for every shape an edit takes), and a step's size follows the edit and
/// not the cel.
final class VectorElementsDeltaLogicTests: XCTestCase {

    private func stroke(_ index: Int, samples count: Int = 5) -> VectorStroke {
        var samples = StrokeSamples(channels: .pressureOnly)
        for step in 0..<count { samples.append(VectorSample(x: CGFloat(index) + CGFloat(step), y: CGFloat(index), pressure: 0.5)) }
        return VectorStroke(brush: Brush(name: "Delta", tip: .round, size: 4),
                            color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                            size: 4, opacity: 1, samples: samples)
    }

    private func list(_ count: Int) -> [VectorElement] { (0..<count).map { .stroke(stroke($0)) } }

    private func recoloured(_ element: VectorElement) -> VectorElement {
        guard case .stroke(var stroke) = element else { return element }
        stroke.color = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        return .stroke(stroke)
    }

    /// Exact: the same ids in the same order, each element the same value.
    private func assertSame(_ actual: [VectorElement], _ expected: [VectorElement], _ message: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.map(\.id), expected.map(\.id), "\(message): ids and order", file: file, line: line)
        XCTAssertTrue(actual == expected, "\(message): content",
                      file: file, line: line)
    }

    /// Both directions, from the lists a step is recorded between.
    @discardableResult
    private func assertRoundTrips(_ old: [VectorElement], _ new: [VectorElement], _ message: String,
                                  file: StaticString = #filePath, line: UInt = #line) -> VectorElementsDelta {
        let delta = VectorElementsDelta(from: old, to: new)
        assertSame(delta.applied(.redo, to: old), new, "\(message): redo", file: file, line: line)
        assertSame(delta.applied(.undo, to: new), old, "\(message): undo", file: file, line: line)
        return delta
    }

    func testAStrokeAddedIsOneInsertedElement() {
        let old = list(200)
        let delta = assertRoundTrips(old, old + [.stroke(stroke(900))], "append")
        XCTAssertEqual(delta.removed.count, 0)
        XCTAssertEqual(delta.inserted.count, 1, "the step holds the new stroke and none of the other 200")
    }

    func testAnEraseThatRemovedAndInsertedPiecesHoldsOnlyThose() {
        let old = list(200)
        var new = old
        let victim = new.remove(at: 80)
        let pieces = [VectorElement.stroke(stroke(901)), .stroke(stroke(902))]
        new.insert(contentsOf: pieces, at: 80)
        let delta = assertRoundTrips(old, new, "split: one stroke becomes two")
        XCTAssertEqual(delta.removed.map(\.id), [victim.id])
        XCTAssertEqual(delta.inserted.map(\.id), pieces.map(\.id), "the two pieces, in order, where the stroke stood")
    }

    func testARewriteUnderTheSameIdHoldsTheOldAndTheNewValue() {
        let old = list(200)
        var new = old
        for index in [3, 77, 150] { new[index] = recoloured(old[index]) }
        let delta = assertRoundTrips(old, new, "recolour")
        XCTAssertEqual(delta.removed.map(\.id), [3, 77, 150].map { old[$0].id })
        XCTAssertEqual(delta.inserted.map(\.id), delta.removed.map(\.id), "the same ids, new values")
    }

    func testAReorderHoldsOnlyTheElementThatMoved() {
        let old = list(100)
        var new = old
        let moved = new.remove(at: 2)
        new.append(moved)
        let delta = assertRoundTrips(old, new, "send to front")
        XCTAssertEqual(delta.removed.map(\.id), [moved.id])
        XCTAssertEqual(delta.inserted.map(\.id), [moved.id], "removed from one place, inserted at the other")
    }

    func testEveryShapeAnEditTakesRoundTripsExactly() {
        let old = list(60)
        assertRoundTrips([], [], "nothing to nothing")
        assertRoundTrips(old, old, "unchanged")
        assertRoundTrips([], old, "everything arrives")
        assertRoundTrips(old, [], "Clear: everything leaves")
        assertRoundTrips(old, Array(old.reversed()), "a full reverse")
        var scattered = old
        scattered.remove(at: 50); scattered.remove(at: 20); scattered.remove(at: 0)
        scattered.insert(.stroke(stroke(910)), at: 10)
        scattered.append(.stroke(stroke(911)))
        scattered[30] = recoloured(scattered[30])
        assertRoundTrips(old, scattered, "removals, an insertion, an append and a rewrite scattered")
        var swapped = old
        swapped.swapAt(5, 55)
        assertRoundTrips(old, swapped, "two elements trade places")
    }

    func testAnUnchangedListIsAnEmptyDelta() {
        let old = list(30)
        XCTAssertTrue(VectorElementsDelta(from: old, to: old).isEmpty)
        XCTAssertTrue(VectorElementsDelta(from: old, to: old.map { $0 }).isEmpty, "a copy of the list is the same list")
    }

    /// A step recorded against one list can meet another only if something wrote the cel outside the
    /// history. Dropping the hunk would lose ink; the end of the list keeps it.
    func testAHunkWhoseAnchorIsGoneIsKeptAtTheEndRatherThanLost() {
        let old = list(10)
        var new = old
        new.insert(.stroke(stroke(920)), at: 5)
        let delta = VectorElementsDelta(from: old, to: new)
        let without = Array(old.prefix(3))     // the anchor (old[4]) is not here
        let applied = delta.applied(.redo, to: without)
        XCTAssertEqual(applied.count, 4, "the inserted stroke survived")
        XCTAssertEqual(applied.last?.id, new[5].id)
    }

    func testAStepOnALongCelCostsTheEditNotTheCel() {
        func stepCost(cel count: Int) -> Int {
            let old = list(count)
            return VectorUndoCost.bytes(from: old, to: old + [.stroke(stroke(900, samples: 40))])
        }
        let small = stepCost(cel: 10), medium = stepCost(cel: 400), large = stepCost(cel: 4000)
        XCTAssertEqual(small, medium)
        XCTAssertEqual(medium, large, "adding one stroke costs the same on a cel of 10 as on a cel of 4,000")
        XCTAssertEqual(large, MemoryLayout<VectorElement>.stride + 40 * (16 + 8),
                       "one slot and the stroke's own samples and pressure, and nothing else")
    }

    /// TODO 16's closing figure: the largest single delta, over a 4,000-stroke cel of 60-sample strokes.
    /// MEASURED 2026-12-03: an erase that splits one stroke is 4,896 B; Clear is 8,448,000 B (~8 MiB), which is
    /// why a delta's elements spill (`ElementStorage`) rather than stay `.never`.
    func testTheLargestDeltaIsAClearAndItIsOverTheSpillFloor() {
        let old = (0..<4000).map { VectorElement.stroke(stroke($0, samples: 60)) }
        var erased = old
        erased.remove(at: 2000)
        erased.insert(contentsOf: [.stroke(stroke(5000, samples: 30)), .stroke(stroke(5001, samples: 30))], at: 2000)
        let erase = VectorUndoCost.bytes(from: old, to: erased), clear = VectorUndoCost.bytes(from: old, to: [])
        XCTAssertLessThan(erase, UndoHistory.spillFloor, "an erase stays in memory")
        XCTAssertGreaterThan(clear, 1 << 20, "a Clear is the step that must spill")
        XCTAssertGreaterThanOrEqual(clear, UndoHistory.spillFloor)
    }

    func testAnElementRunWrittenToDiskComesBackExactly() throws {
        var old = list(30)
        // Full-precision numbers a saved project would round, and every runtime-only field.
        var rich = VectorStroke(brush: Brush(name: "Rich", tip: .round, size: 4),
                                color: CodableColor(red: 0.123456789, green: 0.2, blue: 0.3, alpha: 0.77),
                                size: 4.123456789, opacity: 0.8123456789,
                                samples: StrokeSamples([VectorSample(x: 1.0000001, y: 2.3333333, pressure: 0.3712345, deltaTime: 0.0123, tiltAltitude: 0.77, tiltAzimuth: 3.1),
                                                        VectorSample(x: 9.7654321, y: 8.1234567, pressure: 0.6123456, deltaTime: 0.0234, tiltAltitude: 0.55, tiltAzimuth: 1.9)],
                                                       channels: [.pressure, .deltaTime, .tiltAltitude, .tiltAzimuth]))
        rich.precise = true
        rich.composite = .erase
        rich.motionGroupID = UUID(); rich.animationGroupID = UUID()
        rich.lattice = DabLattice(samples: StrokeSamples([VectorSample(x: 1.0000003, y: 2.2, pressure: 0.4123456)], channels: .pressureOnly),
                                  parameters: [0, 1.2345678, 2], precise: true)
        old.append(.stroke(rich))
        old.append(.text(VectorTextElement(id: UUID(), recipe: TextRecipe(string: "spill", typography: Typography(pointSize: 14)),
                                      frame: TextFrame(origin: CGPoint(x: 2, y: 3), size: CGSize(width: 24, height: 16), autoSize: false))))
        let new = Array(old[0..<10])
        let delta = VectorElementsDelta(from: old, to: new)
        let storage = delta.storage
        XCTAssertTrue(storage.spill())
        XCTAssertFalse(storage.isResident, "the elements left memory")
        XCTAssertGreaterThan(storage.diskBytes, 0)
        XCTAssertTrue(storage.load())
        let back = delta.applied(.undo, to: new)
        assertSame(back, old, "undo after a round trip through disk")
        XCTAssertEqual(storage.diskBytes, 0, "read back, it is memory again")
    }

    /// A step that costs more than the floor, written out past the newest steps and read back by Undo.
    func testABigStepIsWrittenOutPastTheNewestStepsAndUndoReadsItBack() {
        let budget = MemoryBudget(totalBytes: 1 << 30)
        budget.spiller = { $0() }
        let history = UndoHistory(budget: budget)
        let canvas = VectorCanvas(size: CGSize(width: 64, height: 64), elements: (0..<1500).map { .stroke(stroke($0, samples: 60)) })
        let old = canvas.elements
        let delta = VectorElementsDelta(from: old, to: [])
        let cost = VectorUndoCost.bytes(of: [delta])
        XCTAssertGreaterThan(cost, UndoHistory.spillFloor, "PREMISE: a step big enough to spill")
        canvas.restoreElements(.redo, of: delta, changedInk: nil)
        history.record(.init(label: .erase, cost: cost, spillables: VectorUndoCost.kept(of: [delta]),
                             undo: { canvas.restoreElements(.undo, of: delta, changedInk: nil) },
                             redo: { canvas.restoreElements(.redo, of: delta, changedInk: nil) }))
        let held = budget.heldBytes
        for _ in 0..<(UndoHistory.residentSteps + 1) {
            history.record(.init(label: .renameLayer, cost: 64, undo: {}, redo: {}))
        }
        XCTAssertFalse(delta.storage.isResident, "past the newest steps the elements went to disk")
        XCTAssertGreaterThan(held - budget.heldBytes, cost / 2, "and their bytes left the manager")
        XCTAssertGreaterThan(budget.spills, 0)
        for _ in 0..<(UndoHistory.residentSteps + 1) { history.undo() }
        history.undo()
        XCTAssertTrue(canvas.elements.count == old.count && zip(canvas.elements, old).allSatisfy { $0 == $1 },
                      "Undo read the strokes back from disk and put every one where it was")
        XCTAssertTrue(delta.storage.isResident)
    }

    func testARecolourSharesTheGeometryAndCostsTwoSlots() {
        let old = list(500)
        var new = old
        new[250] = recoloured(old[250])
        XCTAssertEqual(VectorUndoCost.bytes(from: old, to: new), 2 * MemoryLayout<VectorElement>.stride,
                       "the old and the new element share their sample buffers")
    }
}
