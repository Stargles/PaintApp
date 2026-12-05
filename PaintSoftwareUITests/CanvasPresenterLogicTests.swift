import XCTest

/// **The screen never mixes pictures** (SCHEDULER.md rule 10): parts drawn in any order, at any time,
/// through any burst of steps, go up together or not at all — `CanvasPresenter`.
@MainActor
final class CanvasPresenterLogicTests: XCTestCase {

    /// One layer's picture: what it is asked to show (`wanted`), what is up (`shown`).
    private final class Part {
        var wanted = 0
        var shown = 0
        var drawing: Int?
    }

    private func land(_ part: Part, _ presenter: CanvasPresenter) {
        guard let drawn = part.drawing else { return }
        part.drawing = nil
        presenter.park(part, isCurrent: { part.wanted == drawn }, swap: { part.shown = drawn }, drop: {})
    }

    func testParkedPicturesGoUpTogetherWithWhatIsDoneAlongside() {
        let presenter = CanvasPresenter()
        let parts = [Part(), Part(), Part()]
        presenter.hold()
        var wholeTakenDown = false
        for part in parts { part.wanted = 1 }
        for (index, part) in parts.enumerated() {
            part.drawing = 1
            land(part, presenter)
            XCTAssertTrue(parts.allSatisfy { $0.shown == 0 }, "nothing goes up while the presenter holds (\(index))")
        }
        presenter.present(alongside: { wholeTakenDown = parts.allSatisfy { $0.shown == 0 } })
        XCTAssertTrue(wholeTakenDown, "what goes alongside runs in the same call, before the parts swap")
        XCTAssertEqual(parts.map(\.shown), [1, 1, 1])
        XCTAssertFalse(presenter.isHolding)
        XCTAssertEqual(presenter.setsPresented, 1)
    }

    func testAPictureParkedForAFrameTheStepsLeftIsDroppedNotShown() {
        let presenter = CanvasPresenter()
        let parts = [Part(), Part()]
        presenter.hold()
        for part in parts { part.wanted = 1; part.drawing = 1 }
        land(parts[0], presenter)
        for part in parts { part.wanted = 2 }     // a second step before the first set completed
        parts[0].drawing = 2
        land(parts[1], presenter)                 // frame 1's picture: no longer wanted
        land(parts[0], presenter)
        presenter.present()
        XCTAssertEqual(parts.map(\.shown), [2, 0], "part 1's frame-1 picture, the frame the burst left, is dropped")
    }
}
