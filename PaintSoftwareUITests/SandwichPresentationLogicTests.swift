import XCTest
import SwiftUI

/// **What the live canvas shows between an edit and its bake** — `SandwichPresentation.next` and
/// `LivePairFit`, TODO (145), and what it shows while a transform is dragged, TODO (125).
///
/// The owner, 2026-10-01, with one vector layer under two transformation layers: *"I place a stroke,
/// then undo, then place a stroke and undo again. The first stroke briefly appears the second time I
/// undo. Also, the undos are latent. I'd estimate around 400ms."* Both halves of that are decisions
/// made here: the latency is how long the canvas stands on the previous bake after an edit, and one
/// way to flash an undone stroke is to step back from an edit's live picture onto a bake older than
/// it. `CanvasView.Coordinator` makes the choice on every pass in a file this target does not
/// compile, so the choice is a pure function and these are its pins; the coordinator's other half —
/// that the live pair's middle is minted with its halves — is `InkUnderTransformUITests`'.
@MainActor
final class SandwichPresentationLogicTests: XCTestCase {

    private static let all: [SandwichPresentation] = [.rest, .live, .moving, .midStroke]
    private static let fits: [LivePairFit] = [.none, .stale, .current, .regrouped]

    /// `SandwichPresentation.next` with every fact not under test at its quiet value: no transform
    /// edit, no bands held of this frame, no stream on the frame and nothing floating.
    private func next(_ current: SandwichPresentation, stroke: Bool = false, edit: Bool = false,
                      bake: Bool, pair: LivePairFit, bands: Bool = false,
                      stream: Bool = false, held: Bool = false) -> SandwichPresentation {
        SandwichPresentation.next(from: current,
                                  live: .init(stroke: stroke, transformEdit: edit, stream: stream, held: held),
                                  held: .init(bakeIsCurrent: bake, livePair: pair, bandsOfThisFrame: bands))
    }

    /// Distinct keys, cheaply: everything equal but the cut index.
    private func key(_ n: Int) -> SandwichKey {
        SandwichKey(tree: [], activeLayerIndex: n, drawnByHosts: [], contents: [], renderResolution: .full,
                    canvasBackgroundColor: .white, isCanvasBackgroundVisible: true)
    }

    private let layerA = UUID()
    private let layerB = UUID()

    func testAWholeLivePictureSurvivesSelectingAnotherLayerOnTheSameFrame() {
        let held = (key: key(0), cut: LivePairCut.overHost(frame: 3, layerIDs: [layerA], hiding: []))
        let fits = [3, 4].map { frame in
            LivePairFit(held: held, key: key(1), cut: .overHost(frame: frame, layerIDs: [layerB], hiding: []))
        }
        XCTAssertEqual(fits, [.stale, .none], "A selection keeps this frame up. A frame change does not")
    }

    func testOnlyTheHostThatOwnsItsBaseMayShowIt() {
        let visibility = [false, true].flatMap { moving in
            [false, true].map { inkOnly in
                SandwichPresentation.hidesHostBase(settingDown: moving, inkOnly: inkOnly)
            }
        }
        XCTAssertEqual(visibility, [false, true, true, true],
                       "A Move or the live picture owns the base, even when the other lets go")
    }

    func testAStrokeUnderThePenIsAlwaysDrawnLive() {
        for current in Self.all {
            for fit in Self.fits {
                for bake in [false, true] {
                    XCTAssertEqual(next(current, stroke: true, bake: bake, pair: fit),
                                   .midStroke, "from \(current), pair \(fit), bake current \(bake)")
                }
            }
        }
    }

    func testABakeForThisKeyIsTheWholePictureOnceNoStrokeIsDown() {
        for current in Self.all {
            for fit in Self.fits {
                XCTAssertEqual(next(current, bake: true, pair: fit),
                               .rest, "from \(current), pair \(fit)")
            }
        }
    }

    /// **The latency half.** An edit at rest moves the key; until its bake lands, the pair minted for
    /// it is the newest picture the canvas has, and it goes up.
    func testAnEditsOwnPairGoesUpBeforeItsBake() {
        XCTAssertEqual(next(.rest, bake: false, pair: .current), .live)
        XCTAssertEqual(next(.live, bake: false, pair: .current), .live)
    }

    /// **Trap 2, unchanged**: a lifted stroke stays on the mid-stroke presentation until its bake
    /// lands, through a pair landing for its key and through one that has not yet.
    func testALiftedStrokeStaysMidStrokeUntilItsBake() {
        for fit in [LivePairFit.stale, .current] {
            XCTAssertEqual(next(.midStroke, bake: false, pair: fit), .midStroke,
                           "pair \(fit)")
        }
    }

    /// **The flash half.** A live picture one edit behind is newer than any bake the canvas holds, so
    /// it is kept — and a stale pair is never *entered* from the bake, which is no older than it.
    func testAStalePairIsKeptButNeverEntered() {
        XCTAssertEqual(next(.live, bake: false, pair: .stale), .live)
        XCTAssertEqual(next(.rest, bake: false, pair: .stale), .rest)
    }

    /// A pair cut at another frame or another layer is not a picture of this one; §2.10's previous
    /// bake is.
    func testAPairCutElsewhereFallsBackToTheBake() {
        for current in Self.all {
            XCTAssertEqual(next(current, bake: false, pair: .none),
                           .rest, "from \(current)")
        }
    }

    /// **The owner's sequence, pass by pass**, as the coordinator feeds it: draw, lift, the bake
    /// lands, undo, the pair lands, undo again before the bake, the second pair lands, the bake lands.
    /// The property is the one the flash broke — once an edit's live picture is up, the canvas never
    /// steps back to a bake that predates it — and that the edit is shown a rebuild after it lands.
    func testTheOwnersDrawUndoDrawUndoNeverStepsBackToAnOlderBake() {
        var shown = SandwichPresentation.rest
        func pass(stroke: Bool = false, bake: Bool, pair: LivePairFit) -> SandwichPresentation {
            shown = next(shown, stroke: stroke, bake: bake, pair: pair)
            return shown
        }
        XCTAssertEqual(pass(stroke: true, bake: true, pair: .current), .midStroke, "pen down")
        XCTAssertEqual(pass(bake: false, pair: .stale), .midStroke, "lift: the key moves")
        XCTAssertEqual(pass(bake: false, pair: .current), .midStroke, "the stroke's pair lands")
        XCTAssertEqual(pass(bake: true, pair: .current), .rest, "its bake lands")
        XCTAssertEqual(pass(bake: false, pair: .stale), .rest,
                       "undo: the bake on screen is the newest picture until the undo's pair lands")
        XCTAssertEqual(pass(bake: false, pair: .current), .live, "the undo is on screen")
        XCTAssertEqual(pass(bake: false, pair: .stale), .live,
                       "a second undo before the first one's bake: the bake on hand is from before "
                       + "the FIRST undo, and stepping onto it would put the undone stroke back")
        XCTAssertEqual(pass(bake: false, pair: .current), .live, "the second undo is on screen")
        XCTAssertEqual(pass(bake: true, pair: .current), .rest, "and its bake lands")
    }

    /// **The ruled fast picture** (owner, 2026-10-01, TODO (125)): an edit's pair goes up before its
    /// bake on every document, including one where the pair is only §5.2's near picture — the
    /// active layer drawn plain, a blended layer above it composited onto transparency. There is no
    /// exactness fact left in the choice for a document to fail.
    func testAnEditsPairGoesUpWhetherOrNotItIsThePicture() {
        XCTAssertEqual(next(.rest, bake: false, pair: .current), .live)
        XCTAssertEqual(next(.live, bake: false, pair: .stale), .live)
        XCTAssertEqual(next(.live, bake: true, pair: .current), .rest, "and the exact bake replaces it")
    }

    // MARK: - A transform edit's bands (TODO (125))

    /// The finger is down on a transform: its bands are the picture once they are in hand, whatever
    /// the bake says — under the edit the key holds the moving leaves, so the bake for that key is
    /// the picture from *before* the drag, not its result.
    func testATransformEditIsDrawnByItsBandsOnceTheyAreInHand() {
        for current in Self.all where current != .midStroke {
            for bake in [false, true] {
                XCTAssertEqual(next(current, edit: true, bake: bake, pair: .current), .moving,
                               "from \(current), bake current \(bake)")
                XCTAssertEqual(next(current, edit: true, bake: bake, pair: .none), .rest,
                               "from \(current): no bands yet, so the picture already up stays")
            }
        }
    }

    /// A take flips the frame under the bands, and the rebuild that catches up is one in flight:
    /// stale bands are kept. They are never entered — the previous gesture's are not this one's.
    func testStaleBandsAreKeptButNeverEntered() {
        XCTAssertEqual(next(.moving, edit: true, bake: false, pair: .stale), .moving)
        for current in [SandwichPresentation.rest, .live] {
            XCTAssertEqual(next(current, edit: true, bake: false, pair: .stale), .rest, "from \(current)")
        }
    }

    /// A stroke under the pen still wins, edit or no edit.
    func testAStrokeBeatsATransformEdit() {
        XCTAssertEqual(next(.moving, stroke: true, edit: true, bake: false, pair: .current), .midStroke)
    }

    /// **Nothing stale after release**: the bands stay up until a picture of the result lands — the
    /// bake, or the live pair minted for it (whose landing replaces the bands, so the canvas then
    /// holds no bands) — and they are not held for a frame they were not minted at.
    func testBandsStayUpAfterReleaseUntilAPictureOfTheResultLands() {
        XCTAssertEqual(next(.moving, bake: false, pair: .none, bands: true), .moving,
                       "released: neither the bake nor the result's pair has landed")
        XCTAssertEqual(next(.moving, bake: true, pair: .none, bands: true), .rest, "the bake lands")
        XCTAssertEqual(next(.moving, bake: false, pair: .current), .live, "the result's pair lands first")
        XCTAssertEqual(next(.moving, bake: false, pair: .none, bands: false), .rest,
                       "a scrub after release: bands of another frame are not this frame's picture")
        XCTAssertEqual(next(.rest, bake: false, pair: .none, bands: true), .rest,
                       "and bands are never entered without an edit")
    }

    /// **The owner's drag, pass by pass**: touch down before the bands exist, the bands land, ticks
    /// re-pose them, the finger lifts, the result's pair lands, its bake lands. The property is the
    /// one the lag broke — from the bands' landing to the bake's, the canvas never stands on a
    /// picture from before the drag.
    func testTheOwnersDragIsOnItsBandsFromTheirLandingToTheBake() {
        var shown = SandwichPresentation.rest
        func pass(edit: Bool, bake: Bool, pair: LivePairFit, bands: Bool) -> SandwichPresentation {
            shown = next(shown, edit: edit, bake: bake, pair: pair, bands: bands)
            return shown
        }
        XCTAssertEqual(pass(edit: true, bake: true, pair: .none, bands: false), .rest, "touch down")
        XCTAssertEqual(pass(edit: true, bake: true, pair: .current, bands: true), .moving, "the bands land")
        XCTAssertEqual(pass(edit: true, bake: true, pair: .current, bands: true), .moving, "a tick")
        XCTAssertEqual(pass(edit: false, bake: false, pair: .none, bands: true), .moving,
                       "lift: the key moves, and the bake on hand is from before the drag")
        XCTAssertEqual(pass(edit: false, bake: false, pair: .current, bands: false), .live,
                       "the result's pair lands")
        XCTAssertEqual(pass(edit: false, bake: true, pair: .current, bands: false), .rest, "its bake lands")
    }

    // MARK: - A stream on the frame (TODO (112), TODO (162))

    /// **A stream reaches the screen through its layer's host and no other way**, so on a canvas the
    /// compositor draws, the pair — whose middle is that host — is the picture, and the bake, which
    /// no stream is in, is never the picture to wait for.
    func testAStreamOnTheFrameKeepsTheCanvasOnItsPairWhateverTheBakeSays() {
        for current in [SandwichPresentation.rest, .live, .midStroke] {
            for bake in [false, true] {
                XCTAssertEqual(next(current, bake: bake, pair: .current, stream: true), .live,
                               "from \(current), bake current \(bake)")
            }
        }
    }

    /// The pair keeps its two guards with a stream on the frame: a stale pair is kept where it is on screen
    /// and never entered from the bake, and no pair means the bake is the picture on hand.
    func testAStreamsStalePairIsKeptNeverEnteredAndNoPairFallsBackToTheBake() {
        for bake in [false, true] {
            XCTAssertEqual(next(.live, bake: bake, pair: .stale, stream: true), .live)
            XCTAssertEqual(next(.midStroke, bake: bake, pair: .stale, stream: true), .midStroke)
            XCTAssertEqual(next(.rest, bake: bake, pair: .stale, stream: true), .rest)
            for current in Self.all where current != .midStroke {
                XCTAssertEqual(next(current, bake: bake, pair: .none, stream: true), .rest,
                               "from \(current): no pair cut here, the bake is the picture on hand")
            }
        }
    }

    /// Trap 2 waits for a bake, and a stream's canvas does not rest on one: a lifted stroke leaves the
    /// mid-stroke presentation for the live one the moment its pair is current.
    func testAStrokeLiftedOverAStreamSettlesOnTheLivePairNotOnABake() {
        XCTAssertEqual(next(.midStroke, bake: false, pair: .stale, stream: true), .midStroke, "the key moved at lift")
        XCTAssertEqual(next(.midStroke, bake: false, pair: .current, stream: true), .live, "its pair landed")
        XCTAssertEqual(next(.midStroke, stroke: true, bake: true, pair: .current, stream: true), .midStroke,
                       "and a stroke under the pen still wins")
    }

    /// The owner's report, pass by pass: a canvas the compositor draws, a stream appearing on it. The
    /// first pass has no pair (the bake is the only picture), the pair lands and takes over, and the
    /// bake landing changes nothing — **no bake has the stream in it, so the pair is the picture for
    /// as long as the stream is on the frame** (TODO (162): *"a live stream does not require to be
    /// rendered because it is only used as reference"*). The bake is the picture again only once the
    /// stream has left the frame — hidden, or played past.
    func testAStreamIsLiveForAsLongAsItIsOnTheFrame() {
        var shown = SandwichPresentation.rest
        func pass(bake: Bool, pair: LivePairFit, stream: Bool) -> SandwichPresentation {
            shown = next(shown, bake: bake, pair: pair, stream: stream)
            return shown
        }
        XCTAssertEqual(pass(bake: false, pair: .none, stream: true), .rest, "engage: nothing minted yet")
        XCTAssertEqual(pass(bake: false, pair: .current, stream: true), .live, "the pair lands")
        XCTAssertEqual(pass(bake: true, pair: .current, stream: true), .live,
                       "the bake lands: the stream is not in it, so the pair stays")
        XCTAssertEqual(pass(bake: true, pair: .current, stream: true), .live, "and it stays however long it is on the frame")
        XCTAssertEqual(pass(bake: true, pair: .none, stream: false), .rest,
                       "hidden: the stream has left the frame, and the bake is the picture")
    }

    func testTheHostDrawsItselfExactlyInTheTwoLivePresentations() {
        XCTAssertFalse(SandwichPresentation.rest.activeHostDrawsItself)
        XCTAssertFalse(SandwichPresentation.moving.activeHostDrawsItself,
                       "every leaf is in a band while a transform edit is drawn")
        XCTAssertTrue(SandwichPresentation.live.activeHostDrawsItself)
        XCTAssertTrue(SandwichPresentation.midStroke.activeHostDrawsItself)
    }

    /// What `canvas.host`'s label publishes, which `LayerUITests`, `BakeWiringUITests` and
    /// `InkUnderTransformUITests` read by string.
    func testThePublishedNames() {
        XCTAssertEqual(Self.all.map(\.rawValue), ["rest", "live", "moving", "stroke"])
    }

    // MARK: - LivePairFit

    func testNoPairIsNoFit() {
        XCTAssertEqual(LivePairFit(held: nil, key: key(0), cut: LivePairCut.aroundHost(frame: 0, layerIDs: [layerA])),
                       .none)
    }

    /// Equal keys are byte-identical halves by `SandwichKey`'s sufficiency argument, which holds
    /// across frames — so a pair for this key fits whatever frame it was cut at.
    func testAPairForThisKeyIsCurrentWhereverItWasCut() {
        let held = (key: key(0), cut: LivePairCut.aroundHost(frame: 3, layerIDs: [layerA]))
        XCTAssertEqual(LivePairFit(held: held, key: key(0), cut: LivePairCut.aroundHost(frame: 3, layerIDs: [layerA])),
                       .current)
        XCTAssertEqual(LivePairFit(held: held, key: key(0), cut: LivePairCut.aroundHost(frame: 7, layerIDs: [layerA])),
                       .current)
    }

    func testAnOlderPairCutHereIsStale() {
        let held = (key: key(0), cut: LivePairCut.aroundHost(frame: 3, layerIDs: [layerA]))
        XCTAssertEqual(LivePairFit(held: held, key: key(1), cut: LivePairCut.aroundHost(frame: 3, layerIDs: [layerA])),
                       .stale)
    }

    func testAnOlderPairCutAtAnotherFrameDoesNotFitAndOneCutAroundOtherHostsIsRegrouped() {
        let held = (key: key(0), cut: LivePairCut.aroundHost(frame: 3, layerIDs: [layerA]))
        XCTAssertEqual(LivePairFit(held: held, key: key(1), cut: LivePairCut.aroundHost(frame: 4, layerIDs: [layerA])),
                       .none, "another frame")
        XCTAssertEqual(LivePairFit(held: held, key: key(1), cut: LivePairCut.aroundHost(frame: 3, layerIDs: [layerB])),
                       .regrouped, "other hosts between the halves, at this frame")
        XCTAssertEqual(LivePairFit(held: held, key: key(1),
                                   cut: LivePairCut.aroundHost(frame: 3, layerIDs: [layerA, layerB])),
                       .regrouped, "a stream joining the run")
        XCTAssertEqual(LivePairFit(held: held, key: key(1), cut: nil), .none, "no active layer")
    }

    /// **A layer switch under a stream keeps the live picture on screen** while the pair for the
    /// new cut is minted — the held pair names every host that draws, so it is a coherent picture of
    /// this frame — and **everything else treats a regrouped pair as no pair**: the bake is the
    /// picture on hand, exactly as before TODO (112).
    func testARegroupedPairIsKeptOnlyUnderAStreamAndOnlyWhereItIsAlreadyOnScreen() {
        for bake in [false, true] {
            XCTAssertEqual(next(.live, bake: bake, pair: .regrouped, stream: true), .live)
            XCTAssertEqual(next(.midStroke, bake: bake, pair: .regrouped, stream: true), .midStroke)
            XCTAssertEqual(next(.rest, bake: bake, pair: .regrouped, stream: true), .rest, "never entered from the bake")
            for current in Self.all {
                XCTAssertEqual(next(current, bake: bake, pair: .regrouped, stream: false),
                               next(current, bake: bake, pair: .none, stream: false),
                               "with no stream on the frame it is no pair: from \(current)")
            }
        }
    }

    // MARK: - LivePairFit across the two cuts

    /// **A pair is never bands and bands are never a pair**, even at one key: the middle of one is a
    /// host and of the other a picture.
    func testAPictureFitsOnlyACutOfItsOwnKind() {
        let runs = LivePairCut.aroundRuns([[layerA]])
        let host = LivePairCut.aroundHost(frame: 3, layerIDs: [layerA])
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: runs), key: key(0), cut: host), .none)
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: host), key: key(0), cut: runs), .none)
    }

    /// Bands fit bands around the same runs — at any frame, since they carry none — and no others.
    func testBandsFitOnlyTheirOwnRuns() {
        let held = (key: key(0), cut: LivePairCut.aroundRuns([[layerA, layerB]]))
        XCTAssertEqual(LivePairFit(held: held, key: key(0), cut: .aroundRuns([[layerA, layerB]])), .current)
        XCTAssertEqual(LivePairFit(held: held, key: key(1), cut: .aroundRuns([[layerA, layerB]])), .stale,
                       "a take's next frame")
        XCTAssertEqual(LivePairFit(held: held, key: key(0), cut: .aroundRuns([[layerA], [layerB]])), .none,
                       "the same leaves moving as two runs are another cut")
    }

    // MARK: - A floating piece (TODO (160))

    /// **A lifted piece is drawn by the hosts that carry it, and the bake of the lifted state has a
    /// hole where it is** — the owner's guide below a lasso move vanished because the canvas left the
    /// compositor for the whole float. It keeps the pair now, whatever the bake says, as a stream does.
    func testAFloatingPieceKeepsTheCanvasOnItsPairWhateverTheBakeSays() {
        for current in [SandwichPresentation.rest, .live] {
            for bake in [false, true] {
                XCTAssertEqual(next(current, bake: bake, pair: .current, held: true), .live,
                               "from \(current), bake current \(bake)")
            }
        }
        XCTAssertEqual(next(.live, bake: true, pair: .stale, held: true), .live,
                       "a nudge's commit moved the key: the pair on screen is kept while the next one mints")
        XCTAssertEqual(next(.rest, bake: true, pair: .stale, held: true), .rest,
                       "but a stale pair is still never entered")
    }

    /// One lasso move on an engaged canvas, pass by pass: the lift moves the key, the pair minted for
    /// it goes up, a bake of the hole state changes nothing, and the drop's bake is the picture once
    /// the piece is down.
    func testALassoMoveIsOnItsPairFromTheLiftToTheDropsBake() {
        var shown = SandwichPresentation.rest
        func pass(bake: Bool, pair: LivePairFit, held: Bool) -> SandwichPresentation {
            shown = next(shown, bake: bake, pair: pair, held: held)
            return shown
        }
        XCTAssertEqual(pass(bake: false, pair: .stale, held: true), .rest,
                       "the lift: the pair is a key behind, and a stale pair is never entered")
        XCTAssertEqual(pass(bake: false, pair: .current, held: true), .live, "its pair lands")
        XCTAssertEqual(pass(bake: true, pair: .current, held: true), .live,
                       "the bake of the lifted state lands: it has a hole where the piece is, so it is not the picture")
        XCTAssertEqual(pass(bake: false, pair: .stale, held: false), .live,
                       "the drop: the pair is kept while the bake of the result composites")
        XCTAssertEqual(pass(bake: true, pair: .stale, held: false), .rest, "and the bake is the picture again")
    }

    // MARK: - Over the hosts (TODO (160))

    /// **A pair cut over the hosts is never taken for one cut around them**, at one key or another:
    /// the one's picture holds what the other's upper half does, so showing either as the other draws
    /// a layer twice or not at all.
    func testAPictureOverTheHostsFitsOnlyAnotherOverThem() {
        let around = LivePairCut.aroundHost(frame: 3, layerIDs: [layerA])
        let over = LivePairCut.overHost(frame: 3, layerIDs: [layerA], hiding: [layerA])
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: around), key: key(0), cut: over), .none)
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: over), key: key(0), cut: around), .none)
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: over), key: key(0), cut: over), .current)
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: over), key: key(1), cut: over), .stale)
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: over), key: key(1),
                                   cut: .overHost(frame: 3, layerIDs: [layerA, layerB], hiding: [layerA])), .regrouped)
        // TODO 190: a picture that holds the host's leaf is not one that leaves it out — shown for it,
        // the host would draw the layer a second time, or not at all. The other way it stands in until the
        // pair that holds it lands (Dec 13–14, `testAPictureLeavingMoreOutStandsInForOneLeavingLessOut`).
        let holding = LivePairCut.overHost(frame: 3, layerIDs: [layerA], hiding: [])
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: over), key: key(0), cut: holding), .stale)
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: holding), key: key(0), cut: over), .none)
        XCTAssertEqual(holding.inkOnlyLayerIDs, [layerA], "its host draws only the ink no picture holds")
        XCTAssertEqual(over.inkOnlyLayerIDs, [], "its host draws its committed ink")
        XCTAssertEqual(LivePairCut.aroundHost(frame: 3, layerIDs: [layerA]).inkOnlyLayerIDs, [])
    }

    /// **A picture that leaves the hosts out stands in for one that keeps them in, until that one lands** — the
    /// owner, Dec 13–14: *"eraser + liquify, screen flickers … also flickers during move. Both happen when
    /// there is a layer above the current."* Under a layer that grades or blends, an eraser stroke, a Liquify
    /// edit or a lasso float leaves the active layer out of the picture and its host draws all of it; the
    /// moment the edit lands the cut wants the layer back in. Taken for no pair, the held picture gave way to
    /// the frame's previous bake — the picture from before the edit — until a new pair landed. It is a
    /// coherent picture of this frame (its hosts draw their committed ink, read off the pair held), one edit
    /// behind at most: kept while it is up, never entered, and remade (`isSameKind` still says no).
    /// Never the other way: a picture holding a leaf an eraser or a lift needs out would show the ink through.
    func testAPictureLeavingMoreOutStandsInForOneLeavingLessOut() {
        let leaving = LivePairCut.overHost(frame: 3, layerIDs: [layerA], hiding: [layerA])
        let holding = LivePairCut.overHost(frame: 3, layerIDs: [layerA], hiding: [])
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: leaving), key: key(1), cut: holding), .stale,
                       "the edit landed and moved the key: the picture on screen is kept while the next one mints")
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: leaving), key: key(0), cut: holding), .stale,
                       "at one key too — it is still not the cut wanted, so never current")
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: holding), key: key(1), cut: leaving), .none,
                       "a picture holding the leaf never stands in for one that must leave it out")
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: leaving), key: key(1),
                                   cut: .overHost(frame: 4, layerIDs: [layerA], hiding: [])), .none, "another frame")
        XCTAssertEqual(LivePairFit(held: (key: key(0), cut: leaving), key: key(1),
                                   cut: .overHost(frame: 3, layerIDs: [layerB], hiding: [])), .none, "other hosts")
        XCTAssertFalse(leaving.isSameKind(as: holding), "a pair for the cut wanted is still minted")

        // The three edits pass by pass: the live picture on screen through the landing, never the older bake.
        XCTAssertEqual(next(.live, bake: false, pair: .stale), .live, "Liquify's commit, the drop of a lasso move")
        XCTAssertEqual(next(.midStroke, bake: false, pair: .stale), .midStroke, "an eraser stroke's lift (trap 2)")
        XCTAssertEqual(next(.rest, bake: false, pair: .stale), .rest, "and never entered from the bake")
    }

    /// Both host cuts name the hosts that draw themselves and the frame they draw; bands name neither.
    func testBothHostCutsNameTheirHostsAndFrame() {
        XCTAssertEqual(LivePairCut.aroundHost(frame: 2, layerIDs: [layerA]).hostLayerIDs, [layerA])
        XCTAssertEqual(LivePairCut.overHost(frame: 2, layerIDs: [layerB], hiding: [layerB]).hostLayerIDs, [layerB])
        XCTAssertEqual(LivePairCut.overHost(frame: 2, layerIDs: [layerB], hiding: [layerB]).hostFrame, 2)
        XCTAssertNil(LivePairCut.aroundRuns([[layerA]]).hostLayerIDs)
        XCTAssertNil(LivePairCut.aroundRuns([[layerA]]).hostFrame)
    }

    /// **An edit cancels the pair it made stale** (SCHEDULER.md rule 4, TODO 190): a selection's pair, made
    /// under the bake where nobody sees it, ran to the end — 7 s of walks — while the hide after it waited.
    /// A step cancels it too; a transform edit's bands never are (a take flips the frame under each mint).
    func testALivePairIsStaleOnceTheCanvasHasLeftItsKeyOrFrame() {
        let cut = LivePairCut.aroundHost(frame: 3, layerIDs: [layerA])
        let pair = LivePairRebuild(frame: 3, key: key(0), cut: cut, isBands: false)
        let stale = { (frame: Int, key: SandwichKey?, wanted: LivePairCut?, live: Bool) in
            pair.isStale(atFrame: frame, key: key, wantedCut: wanted, somethingLiveShowsIt: live)
        }
        XCTAssertFalse(stale(3, key(0), cut, false), "the pair of the key the canvas is on is wanted")
        XCTAssertTrue(stale(3, key(1), cut, false), "an edit at rest moved the key: the pair is nobody's")
        XCTAssertFalse(stale(3, key(1), cut, true),
                       "a stroke moves the key with its own ink, and its touch-down's pair is the one it shows")
        XCTAssertTrue(stale(3, key(0), LivePairCut.aroundHost(frame: 3, layerIDs: [UUID()]), true),
                      "another layer selected: the cut it was made for is gone, live or not")
        XCTAssertTrue(stale(3, key(0), nil, false), "no cut wanted: nothing shows a pair")
        XCTAssertTrue(stale(4, key(0), LivePairCut.aroundHost(frame: 4, layerIDs: [layerA]), true), "a step left its frame")
        XCTAssertTrue(stale(3, nil, cut, false), "no key at all: nothing wants it")
        let bands = LivePairRebuild(frame: 3, key: key(0), cut: .aroundRuns([[layerA]]), isBands: true)
        XCTAssertFalse(bands.isStale(atFrame: 4, key: key(1), wantedCut: nil, somethingLiveShowsIt: false),
                       "a take's bands keep the newest they have")
    }

    /// **A pair the budget may take is never one the canvas asks for again at once** (TODO 190,
    /// `HideSceneUITests`' effect-off): the edit's pair landed at rest under the frame's previous bake, the
    /// budget took it 2 ms later as "hidden", and the next pass asked for it again because the bake did not
    /// hold the document yet — a second pair walking the layers the first had just walked (5–6 walks, ≤ 4
    /// asserted). Every state is checked both ways.
    func testAPairTheBudgetMayTakeIsNeverAskedForAgainAtOnce() {
        let presentations: [SandwichPresentation] = [.rest, .live, .midStroke, .moving]
        for presentation in presentations {
            for up in [false, true] {
                for live in [false, true] {
                    for holds in [false, true] {
                        let mayTake = LivePairAtRest.budgetMayTakeIt(presentation: presentation, bakedFrameIsUp: up,
                                                                    somethingLiveShowsIt: live,
                                                                    bakeHoldsTheDocument: holds)
                        let asked = LivePairAtRest.asksAgain(afterTheBudgetTookIt: true, bakeHoldsTheDocument: holds)
                        XCTAssertFalse(mayTake && asked, "\(presentation) bake up \(up) live \(live) bake holds \(holds): "
                                       + "the budget takes the pair and the next pass asks for it again")
                    }
                }
            }
        }
    }

    /// The pair an edit the bake has not caught up with lands at rest, under the frame's previous bake, the
    /// pass before it is shown: it is that edit's only picture, so it is kept. Under a bake of the document
    /// as it is, it is only hidden, and the bake may have it; a pair the budget took then is not asked for.
    func testThePairOverAStaleBakeIsKeptAndOverACurrentOneMayBeTaken() {
        XCTAssertFalse(LivePairAtRest.budgetMayTakeIt(presentation: .rest, bakedFrameIsUp: true,
                                                     somethingLiveShowsIt: false, bakeHoldsTheDocument: false),
                       "an edit's pair landing over the previous bake was taken before it was shown")
        XCTAssertTrue(LivePairAtRest.budgetMayTakeIt(presentation: .rest, bakedFrameIsUp: true,
                                                    somethingLiveShowsIt: false, bakeHoldsTheDocument: true),
                      "a pair hidden under the bake of the document as it is holds room the bake needs")
        XCTAssertFalse(LivePairAtRest.budgetMayTakeIt(presentation: .live, bakedFrameIsUp: true,
                                                     somethingLiveShowsIt: false, bakeHoldsTheDocument: true),
                       "a pair on screen is not taken")
        XCTAssertFalse(LivePairAtRest.budgetMayTakeIt(presentation: .rest, bakedFrameIsUp: true,
                                                     somethingLiveShowsIt: true, bakeHoldsTheDocument: true),
                       "a stroke, a stream or a held piece shows the pair")
        XCTAssertFalse(LivePairAtRest.asksAgain(afterTheBudgetTookIt: true, bakeHoldsTheDocument: true),
                       "taken under the bake of the document: not asked for until the bake has something to do")
        XCTAssertTrue(LivePairAtRest.asksAgain(afterTheBudgetTookIt: true, bakeHoldsTheDocument: false),
                      "an edit the bake has not caught up with is answered by its pair")
        XCTAssertTrue(LivePairAtRest.asksAgain(afterTheBudgetTookIt: false, bakeHoldsTheDocument: true))
    }
}
