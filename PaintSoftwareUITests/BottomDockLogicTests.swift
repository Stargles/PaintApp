import SwiftUI
import XCTest

/// **The two rules the bottom dock's geometry is** — TODO item (49). `OptionsPanelUITests` is what
/// says the panels on screen obey them; this is what says the rules are rules.
///
/// **Every assertion here is a relationship, never a constant.** `bottomInset(clearing: 250) == 258`
/// would pass against any implementation that happened to add the same number I just typed and is
/// exactly the vacuous pin CLAUDE.md's "a green assertion is only as good as its two operands"
/// section is about. What is asserted instead is that the dock moves **one-for-one** with the
/// timeline, that it is always strictly above it, and that the width gives its margins back before
/// it gives up any width and then stops.
final class BottomDockLogicTests: XCTestCase {

    // MARK: - Riding the timeline

    /// The whole of the owner's second half: *"make it move with the timeline expansion … the menu
    /// should follow it up to always be on top of the timeline."* One-for-one, at every height —
    /// which is false for the 100pt constant this replaced, false for any fraction of the height,
    /// and false for a clamp.
    /// **The 3D bar is up whenever a 3D session is live** (FIGURE_3D.md §5.8: the session is the Move tool's, whatever
    /// panel is open), in the Select panel's place; the Select panel otherwise while it is open; the Move bar's rule
    /// still wins over both. At the owner's 1080 pt the card is the full preferred width, which the bar's one row
    /// (name, two camera buttons, Done) fits.
    ///
    /// Mutation: answering `.selectPanel` whatever the selection leaves the Select panel up over a selected figure;
    /// gating the bar on the Select panel hides it on a Move.
    func testTheThreeDBarTakesTheSelectPanelsPlaceWhileAFigureIsSelected() {
        for open in [false, true] {
            for floating in [false, true] {
                for selected in [false, true] {
                    let place = BottomDock.selectPlace(selectPanelOpen: open, pieceFloating: floating,
                                                       scene3DSelected: selected)
                    let expected: BottomDock.SelectPlace? = floating ? nil
                        : selected ? .scene3DBar : open ? .selectPanel : nil
                    XCTAssertEqual(place, expected, "open \(open) floating \(floating) selected \(selected)")
                }
            }
        }
        XCTAssertEqual(BottomDock.width(in: 1080), BottomDock.preferredWidth,
                       "the owner's landscape iPad gives the bar its whole row")
    }

    func testTheDockMovesOneForOneWithTheTimeline() {
        for (low, high) in [(48.0, 130.0), (130.0, 250.0), (250.0, 700.0), (0.0, 1.0)] {
            let rise = BottomDock.bottomInset(clearing: high) - BottomDock.bottomInset(clearing: low)
            XCTAssertEqual(rise, high - low, accuracy: 1e-9,
                           "a timeline that grew by \(high - low) moved the dock by \(rise)")
        }
    }

    /// Strictly above, not merely level: the dock's own bottom edge has to clear the timeline's top
    /// edge or the two are drawn on the same line.
    func testTheDockClearsTheTimelineAtEveryHeight() {
        for height in [0.0, 48.0, 130.0, 250.0, 512.0, 1024.0] {
            XCTAssertGreaterThan(BottomDock.bottomInset(clearing: height), height,
                                 "the dock is inside the timeline at height \(height)")
        }
    }

    /// The default document's numbers, as the one worked example — and stated as the defect it
    /// fixes rather than as an expected value. The dock used to sit at a hard 100 against a
    /// timeline 250 tall, i.e. 150 points *under* it.
    func testTheDefaultTimelineNoLongerSwallowsTheDock() {
        let collapsed = BottomDock.bottomInset(clearing: 48)
        let resting = BottomDock.bottomInset(clearing: 250)
        XCTAssertLessThan(collapsed, 100, "a collapsed timeline should let the dock sit lower than the old constant")
        XCTAssertGreaterThan(resting, 100, "a resting timeline used to be 150 points taller than the dock's inset")
    }

    /// A timeline reporting nothing yet — the first frame, before any layout pass — must not push
    /// the dock off the bottom of the screen.
    func testAnUnmeasuredTimelineStillLeavesTheGap() {
        XCTAssertEqual(BottomDock.bottomInset(clearing: 0), BottomDock.timelineGap, accuracy: 1e-9)
        XCTAssertEqual(BottomDock.bottomInset(clearing: -40), BottomDock.timelineGap, accuracy: 1e-9,
                       "a negative report is a measurement bug, not an instruction to overhang")
    }

    // MARK: - The width

    /// Never wider than the room it is given, never narrower than a panel can lay out in, and never
    /// wider than it wants to be. The three together are the function; each alone is satisfied by a
    /// constant.
    func testTheWidthStaysInsideItsThreeBounds() {
        for available in stride(from: 320.0, through: 1600.0, by: 20.0) {
            let width = BottomDock.width(in: available)
            XCTAssertGreaterThanOrEqual(width, BottomDock.minimumWidth, "at \(available)")
            XCTAssertLessThanOrEqual(width, BottomDock.preferredWidth, "at \(available)")
            if width > BottomDock.minimumWidth {
                XCTAssertLessThanOrEqual(width + 2 * BottomDock.sideMargin, available,
                                         "the card and its margins overflow the canvas at \(available)")
            }
        }
    }

    /// It gives the margins back before it gives up any width, and only then starts shrinking —
    /// which is what makes the middle regime a regime rather than a cliff between two constants.
    func testTheWidthNeverShrinksAsTheRoomGrows() {
        var previous = BottomDock.width(in: 300)
        for available in stride(from: 300.0, through: 1600.0, by: 10.0) {
            let width = BottomDock.width(in: available)
            XCTAssertGreaterThanOrEqual(width, previous, "the card got narrower going from \(available - 10) to \(available)")
            previous = width
        }
    }

    /// Both ends of the middle regime, so the assertion above cannot be satisfied by a function that
    /// is flat everywhere: below the knee the width tracks the room, above it the width is the
    /// preference.
    func testTheWidthTracksTheRoomBelowTheKneeAndStopsAboveIt() {
        let knee = BottomDock.preferredWidth + 2 * BottomDock.sideMargin
        XCTAssertEqual(BottomDock.width(in: knee), BottomDock.preferredWidth, accuracy: 1e-9)
        XCTAssertEqual(BottomDock.width(in: knee + 400), BottomDock.preferredWidth, accuracy: 1e-9)
        let cramped = knee - 200
        XCTAssertEqual(BottomDock.width(in: cramped), cramped - 2 * BottomDock.sideMargin, accuracy: 1e-9)
        XCTAssertLessThan(BottomDock.width(in: cramped), BottomDock.preferredWidth)
    }

    /// The floor is a floor: below it the card stops shrinking and overhangs its margins rather than
    /// clipping its own controls.
    func testTheWidthStopsAtTheFloor() {
        let floorRoom = BottomDock.minimumWidth + 2 * BottomDock.sideMargin
        XCTAssertEqual(BottomDock.width(in: floorRoom), BottomDock.minimumWidth, accuracy: 1e-9)
        XCTAssertEqual(BottomDock.width(in: floorRoom - 300), BottomDock.minimumWidth, accuracy: 1e-9)
    }

    /// **The card's leading edge is never left of its margin, whatever room it is given** — the owner's
    /// iPad in portrait, with the layer rail and its options panel open, gave it 146 points to a 360-point
    /// minimum and the centred card started 107 points off the window. The room is swept from nothing to
    /// wider than any iPad; no room gets a card that starts outside it.
    func testTheCardNeverStartsLeftOfItsMargin() {
        for room in stride(from: 0.0, through: 1600.0, by: 10.0) {
            let card = BottomDock.width(in: room)
            XCTAssertGreaterThanOrEqual(BottomDock.leadingInset(cardWidth: card, in: room), BottomDock.sideMargin,
                                        "at \(room) the card starts left of its margin")
        }
    }

    /// And the margin is only a floor: a card with room to spare is still centred in it, which is what the
    /// dock did before and what a lone card on a wide canvas is for.
    func testACardThatFitsStaysCentredInItsRoom() {
        for room in [800.0, 1024.0, 1312.0] {
            let card = BottomDock.width(in: room)
            let inset = BottomDock.leadingInset(cardWidth: card, in: room)
            XCTAssertEqual(inset, room - card - inset, accuracy: 1e-9, "at \(room) the two sides differ")
        }
    }

    /// The frames a dock reports, in the canvas area: the 13-inch iPad Pro upright (1032 wide, 956 after the
    /// side toolbar) at the effect bar's own size, with the layer options open beside the rail.
    private let optionsPanel = CGRect(x: 333, y: 56, width: 240, height: 322)
    private let rail = CGRect(x: 583, y: 56, width: 440, height: 1250)

    private func standsAbove(card: CGRect, rails: [CGRect]) -> Bool {
        BottomDock.standsAbove(.init(card: card, rails: rails))
    }

    /// **Nothing to meet is nothing to stand above** — no rail on screen, or no card — which is what leaves the
    /// dock under the timeline's menus nearly always: the Select panel's card on the owner's 1080 window hid half
    /// of the graph editor's channel list when it stood over them (`52dc221`).
    func testACardWithNoRailToMeetStandsAboveNothing() {
        let card = CGRect(x: 72, y: 824, width: 360, height: 149)
        XCTAssertFalse(standsAbove(card: card, rails: []), "no rail is on screen")
        XCTAssertFalse(standsAbove(card: .null, rails: [rail, optionsPanel]), "no card is on screen")
        XCTAssertFalse(BottomDock.standsAbove(BottomDockOverlapKey.defaultValue), "nothing has reported")
    }

    /// **A card beside the rail does not stand above it, and touching is not meeting.** The card at the margin
    /// with the room the rail leaves it, ending exactly where the options panel begins.
    func testACardBesideTheRailStandsAboveNothing() {
        let card = CGRect(x: 16, y: 824, width: 317, height: 149)
        XCTAssertEqual(card.maxX, optionsPanel.minX, "the fixture ends where the panel begins")
        XCTAssertFalse(standsAbove(card: card, rails: [rail, optionsPanel]))
    }

    /// **The Move bar at its full width runs over the rail and stands above it** — the card whose Done sat under
    /// the rail and took no touch (`GraphEditorGestureUITests`), now a case of the rule and not of its own.
    func testTheMoveBarOverTheRailStandsAboveIt() {
        let moveBar = CGRect(x: 98, y: 840, width: 760, height: 120)
        XCTAssertTrue(standsAbove(card: moveBar, rails: [rail, optionsPanel]))
        XCTAssertTrue(standsAbove(card: moveBar, rails: [rail]), "the rail alone is enough")
        XCTAssertFalse(standsAbove(card: moveBar, rails: [optionsPanel]),
                       "the options panel alone ends 460 points above the bar: they do not meet")
    }

    /// **An effect bar that shares the options panel's columns and not its rows stands above nothing** — the
    /// owner's 9th-generation iPad upright, where the bar is 300 points under the panel: lifting it anyway put
    /// it over the timeline's menus (the onion panel's Resolution picker, in a drive).
    func testAnEffectBarUnderTheOptionsPanelsRowsStandsAboveNothing() {
        let panel = CGRect(x: 213, y: 56, width: 240, height: 322)
        let bar = CGRect(x: 72, y: 673, width: 360, height: 149)
        XCTAssertGreaterThan(bar.maxX, panel.minX, "the bar runs on across the panel's columns")
        XCTAssertFalse(standsAbove(card: bar, rails: [CGRect(x: 463, y: 56, width: 337, height: 950), panel]))
    }

    /// And once the artist drags the timeline up and the bar rides into the panel's rows, it stands above it.
    func testAnEffectBarRaisedIntoTheOptionsPanelsRowsStandsAboveIt() {
        let bar = CGRect(x: 72, y: 174, width: 360, height: 149)
        XCTAssertTrue(standsAbove(card: bar, rails: [rail, optionsPanel]))
    }

    /// **The reports add up the way the dock is drawn**: cards stack into one rectangle, every rail is kept.
    func testTheReportedFramesReduceToTheCardsUnionAndEveryRail() {
        var value = BottomDockOverlapKey.defaultValue
        BottomDockOverlapKey.reduce(value: &value, nextValue: { .init(card: CGRect(x: 72, y: 600, width: 360, height: 100)) })
        BottomDockOverlapKey.reduce(value: &value, nextValue: { .init(rails: [rail]) })
        BottomDockOverlapKey.reduce(value: &value, nextValue: { .init(card: CGRect(x: 72, y: 710, width: 360, height: 100)) })
        BottomDockOverlapKey.reduce(value: &value, nextValue: { .init(rails: [optionsPanel]) })
        XCTAssertEqual(value.card, CGRect(x: 72, y: 600, width: 360, height: 210))
        XCTAssertEqual(value.rails, [rail, optionsPanel])
    }

    /// **The flatness cost the sliders nothing** — the claim `BottomDock.inlineSliderTravel` and
    /// `EffectSettingsBar.sliderRow` both make, and the reason `preferredWidth` is 760 rather than
    /// something rounder.
    ///
    /// The 532 is not a restatement of anything under test: it is what the **two-line** row gave at
    /// the bar's old 560 width, a fact about the layout that was replaced. Widen the label column or
    /// narrow the card and this reds, which is the whole point of it.
    func testFoldingTheSliderRowOntoOneLineCostItNoTravel() {
        XCTAssertGreaterThanOrEqual(BottomDock.inlineSliderTravel, 532,
                                    String(format: "a one-line row leaves %.0f points of travel where "
                                           + "the two-line row at 560 wide left 532",
                                           BottomDock.inlineSliderTravel))
    }

    /// And the travel is a real division of the card, not a number that happens to be large: the two
    /// columns and the padding either side account for the rest of it exactly.
    func testTheSliderRowsColumnsAccountForTheWholeCard() {
        let parts = BottomDock.inlineSliderTravel
            + BottomDock.sliderLabelWidth + BottomDock.sliderReadoutWidth
            + 2 * BottomDock.rowSpacing + 2 * BottomDock.rowHorizontalPadding
        XCTAssertEqual(parts, BottomDock.preferredWidth, accuracy: 1e-9)
    }

    // MARK: - What the canvas is covered by

    /// **The strip of the canvas the artist cannot see**: the timeline, plus the docked card and the
    /// gap that keeps the two apart — so what the canvas draws for the artist to read (the angle pill)
    /// clears both. With nothing docked it is the timeline alone, which is where the Move bar's box
    /// stood before it was up.
    func testTheCoveredStripIsTheTimelineAndTheDockedCardWithTheGapBetween() {
        XCTAssertEqual(BottomDock.coveredBottom(timeline: 250, card: 0), 250, accuracy: 1e-9,
                       "no card: the timeline alone")
        XCTAssertEqual(BottomDock.coveredBottom(timeline: 250, card: 120), 250 + BottomDock.timelineGap + 120,
                       accuracy: 1e-9, "a card rides on the timeline and its gap")
        XCTAssertEqual(BottomDock.coveredBottom(timeline: -4, card: 0), 0, accuracy: 1e-9, "never negative")
    }

    /// **A card over the keyboard stands on it, not under it** (the Text card on a landscape iPad, where the software
    /// keyboard is half the screen and the Size slider was beneath it): the dock's inset is the larger of the
    /// timeline's and the keyboard's cover plus the gap, and the canvas is told it is covered up to the card's top.
    func testTheDockStandsOverTheKeyboardWhileOneCoversTheAreaAndDropsBackWhenItGoes() {
        XCTAssertEqual(BottomDock.dockInset(clearing: 250), BottomDock.bottomInset(clearing: 250), accuracy: 1e-9,
                       "no keyboard: the timeline's inset, as before")
        XCTAssertEqual(BottomDock.dockInset(clearing: 250, keyboardCovers: 0), BottomDock.bottomInset(clearing: 250),
                       accuracy: 1e-9, "a keyboard that is away covers nothing")
        XCTAssertEqual(BottomDock.dockInset(clearing: 250, keyboardCovers: 408), 408 + BottomDock.timelineGap,
                       accuracy: 1e-9, "a keyboard taller than the timeline lifts the card onto itself")
        XCTAssertEqual(BottomDock.dockInset(clearing: 250, keyboardCovers: 120), BottomDock.bottomInset(clearing: 250),
                       accuracy: 1e-9, "a keyboard lower than the timeline's top lifts nothing")
        XCTAssertEqual(BottomDock.coveredBottom(timeline: 250, card: 260, keyboard: 408),
                       408 + BottomDock.timelineGap + 260, accuracy: 1e-9,
                       "the canvas keeps its box clear of the card, which is above the keyboard")
        XCTAssertEqual(BottomDock.coveredBottom(timeline: 250, card: 0, keyboard: 408), 250, accuracy: 1e-9,
                       "no card, no lift: the keyboard is the text tool's own concern then")
    }

    /// Cards on screen at once add up — they stack in the dock's column.
    func testTheCardHeightPreferenceSumsTheCardsOnScreen() {
        var value = BottomDockCardHeightKey.defaultValue
        BottomDockCardHeightKey.reduce(value: &value) { 120 }
        BottomDockCardHeightKey.reduce(value: &value) { 80 }
        XCTAssertEqual(value, 200, accuracy: 1e-9)
        XCTAssertEqual(BottomDockCardHeightKey.defaultValue, 0, accuracy: 1e-9, "no card is zero, not a guess")
    }

    // MARK: - The preference that carries the anchor

    /// `reduce` takes the **largest** report, not the last: a `reduce` that overwrote would hand the
    /// dock whichever report SwiftUI happened to visit last.
    func testTheTimelineHeightPreferenceKeepsTheLargestReport() {
        var value = TimelineOccupiedHeightKey.defaultValue
        TimelineOccupiedHeightKey.reduce(value: &value) { 250 }
        TimelineOccupiedHeightKey.reduce(value: &value) { 44 }
        XCTAssertEqual(value, 250, accuracy: 1e-9)
        TimelineOccupiedHeightKey.reduce(value: &value) { 700 }
        XCTAssertEqual(value, 700, accuracy: 1e-9)
    }

    func testAnUnreportedTimelineIsZeroRatherThanSomeGuess() {
        XCTAssertEqual(TimelineOccupiedHeightKey.defaultValue, 0, accuracy: 1e-9)
    }
}
