import XCTest

/// **A touch that lands during a drag that takes a modifier is a hold; with no such drag, or with
/// nothing already down, it is not** — `ModifierHold`, TODO (168). The shield that makes a hold inert
/// is UIKit's and is driven by `HeldFingerUITests`; what this walks is the rule that decides, at every
/// touch-down, whether the touch landing is one.
@MainActor
final class ModifierHoldLogicTests: XCTestCase {

    /// A counter that reports whatever it is told.
    private final class StubCounter: ModifierHold.Counter {
        var activeCount = 0
        var fingerCount = 0
        func activeCount(including touch: UITouch?) -> Int { activeCount + (touch == nil ? 0 : 1) }
        var landings: [TimeInterval] = []
        func fingerLandings(excluding touch: UITouch?) -> [TimeInterval] { landings }
    }

    /// A drag that is live until the test says it is not.
    private final class StubDrag {
        var isLive = false
    }

    /// Held by the test, because the hold keeps its counter weakly.
    private let counter = StubCounter()
    private let hold = ModifierHold()

    override func setUp() {
        super.setUp()
        hold.counter = counter
    }

    func testATouchLandingDuringALiveDragBesideAnotherTouchIsAHold() {
        counter.activeCount = 1
        let drag = StubDrag()
        hold.register(drag) { _ in drag.isLive }
        drag.isLive = true
        XCTAssertTrue(hold.claimsLanding(.init(time: 0)), "the drag's own touch is down and a second lands: that is the hold")
    }

    /// A pan or a pinch lands its fingers a few milliseconds apart, and a tap lands alone.
    func testNothingIsAHoldWhileNoDragIsLive() {
        counter.activeCount = 1
        let drag = StubDrag()
        hold.register(drag) { _ in drag.isLive }
        XCTAssertFalse(hold.claimsLanding(.init(time: 0)), "a second finger with no drag under way keeps its ordinary meaning")
        drag.isLive = true
        XCTAssertTrue(hold.claimsLanding(.init(time: 0)))
        drag.isLive = false
        XCTAssertFalse(hold.claimsLanding(.init(time: 0)), "…and again once the drag has lifted: a new touch is not a hold")
    }

    /// A drag's own touch lands with the glass empty. A source that is stale — it never heard its touch
    /// end — must not make the whole screen deaf once everything has lifted.
    func testATouchOnAnEmptyGlassIsNeverAHold() {
        counter.activeCount = 0
        let drag = StubDrag()
        drag.isLive = true
        hold.register(drag) { _ in drag.isLive }
        XCTAssertFalse(hold.claimsLanding(.init(time: 0)), "a drag's own touch is never a hold, and a stale drag swallows nothing")
    }

    func testAnyOneLiveSourceMakesTheLandingAHold() {
        counter.activeCount = 1
        let graph = StubDrag(), canvas = StubDrag()
        hold.register(graph) { _ in graph.isLive }
        hold.register(canvas) { _ in canvas.isLive }
        XCTAssertFalse(hold.claimsLanding(.init(time: 0)))
        canvas.isLive = true
        XCTAssertTrue(hold.claimsLanding(.init(time: 0)), "the canvas's drag is enough")
        graph.isLive = true
        canvas.isLive = false
        XCTAssertTrue(hold.claimsLanding(.init(time: 0)), "…and so is the graph's, whichever of them it is")
    }

    func testARegistrationReplacesTheOwnersEarlierOne() {
        counter.activeCount = 1
        let owner = StubDrag()
        hold.register(owner) { _ in true }
        hold.register(owner) { _ in false }
        XCTAssertFalse(hold.claimsLanding(.init(time: 0)), "one source per owner: the second registration is the one asked")
    }

    func testASourceGoesWithItsOwner() {
        counter.activeCount = 1
        var owner: StubDrag? = StubDrag()
        hold.register(owner!) { _ in true }
        XCTAssertTrue(hold.claimsLanding(.init(time: 0)))
        owner = nil
        XCTAssertFalse(hold.claimsLanding(.init(time: 0)), "a coordinator that has gone declares no drag")
    }

    /// **A source is asked about the landing's own time** — a Move-box drag does not take a finger that
    /// came down together with its own (LASSO_MOVE.md §5.34, `PrecisionDrag.landsTogether`), so the
    /// same drag answers differently for a finger a moment later.
    func testASourceIsAskedAboutTheTimeTheTouchLands() {
        counter.activeCount = 1
        let drag = StubDrag()
        drag.isLive = true
        var asked: [TimeInterval] = []
        hold.register(drag) { landing in
            asked.append(landing.time)
            return drag.isLive && landing.time >= 10.25
        }
        XCTAssertFalse(hold.claimsLanding(.init(time: 10.1)), "a finger the drag does not take is not a hold")
        XCTAssertTrue(hold.claimsLanding(.init(time: 10.4)), "…and one it takes is")
        XCTAssertEqual(asked, [10.1, 10.4])
    }

    /// **Together counts only on the canvas** (LASSO_MOVE.md §5.34): a finger that comes down with a
    /// Move-box drag's own on the canvas is the second finger of a pan, not a hold; one that comes down
    /// with it on chrome — the Move bar's Rotate −90° button, a panel — is still an inert hold, or it
    /// would press what it landed on. Walked as `CanvasView` asks it: the landing's view against the
    /// canvas host, the rule `dragTakes`.
    func testAFingerLandingTogetherWithTheDragIsTheCanvassOnlyOnTheCanvas() {
        let window = UIView()
        let canvas = UIView(), chrome = UIView()
        let box = UIView(), button = UIView()
        window.addSubview(canvas); window.addSubview(chrome)
        canvas.addSubview(box); chrome.addSubview(button)

        counter.activeCount = 1
        let drag = StubDrag()
        drag.isLive = true
        let dragLanded: TimeInterval = 10
        hold.register(drag) { landing in
            let together = abs(landing.time - dragLanded) < PrecisionDrag.joinDelay
            return ModifierHold.dragTakes(live: drag.isLive, landsTogether: together,
                                          onCanvas: landing.lands(in: canvas))
        }
        XCTAssertFalse(hold.claimsLanding(.init(time: 10.05) { box }),
                       "together, on the Move box: the canvas's pan, not a hold")
        XCTAssertFalse(hold.claimsLanding(.init(time: 10.05) { canvas }), "…and on the canvas beside it")
        XCTAssertTrue(hold.claimsLanding(.init(time: 10.05) { button }),
                      "together, on the Move bar with the drag still held: an inert hold, it presses nothing")
        XCTAssertTrue(hold.claimsLanding(.init(time: 10.05) { nil }), "together, on nothing: a hold")
        XCTAssertTrue(hold.claimsLanding(.init(time: 10.4) { box }), "a quarter second later, on the canvas: precision")
        XCTAssertTrue(hold.claimsLanding(.init(time: 10.4) { button }), "…and on chrome, a hold")
        drag.isLive = false
        XCTAssertFalse(hold.claimsLanding(.init(time: 10.05) { button }), "no drag, no hold")
    }

    func testTheTogetherExemptionIsTheCanvassAlone() {
        XCTAssertTrue(ModifierHold.dragTakes(live: true, landsTogether: false, onCanvas: true))
        XCTAssertTrue(ModifierHold.dragTakes(live: true, landsTogether: false, onCanvas: false))
        XCTAssertTrue(ModifierHold.dragTakes(live: true, landsTogether: true, onCanvas: false))
        XCTAssertFalse(ModifierHold.dragTakes(live: true, landsTogether: true, onCanvas: true))
        XCTAssertFalse(ModifierHold.dragTakes(live: false, landsTogether: false, onCanvas: false))
    }

    func testTheLandingsAreTheCountersAndNoneWithoutAWindow() {
        counter.landings = [3, 4.5]
        XCTAssertEqual(hold.fingerLandings(excluding: nil), [3, 4.5])
        hold.counter = nil
        XCTAssertEqual(hold.fingerLandings(excluding: nil), [])
    }

    func testTheRuleIsAFunctionOfItsTwoInputs() {
        XCTAssertTrue(ModifierHold.claims(dragLive: true, touchesDown: 1))
        XCTAssertTrue(ModifierHold.claims(dragLive: true, touchesDown: 3))
        XCTAssertFalse(ModifierHold.claims(dragLive: false, touchesDown: 3))
        XCTAssertFalse(ModifierHold.claims(dragLive: true, touchesDown: 0))
    }

    func testTheCountIsTheCountersWithTheAskedTouchIncluded() {
        counter.activeCount = 2
        counter.fingerCount = 1
        XCTAssertEqual(hold.touchesDown(including: nil), 2)
        XCTAssertEqual(hold.fingers, 1)
        hold.counter = nil
        XCTAssertEqual(hold.touchesDown(including: nil), 0, "no window, no touches")
        XCTAssertEqual(hold.fingers, 0)
        XCTAssertFalse(hold.claimsLanding(.init(time: 0)), "…and so no hold")
    }
}
