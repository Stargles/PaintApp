import XCTest

/// **The graph editor band exists, and is laid out where it says it is** — KEYFRAMES.md §11.3,
/// stage D2. D3's gestures are `GraphEditorGestureUITests`, further down this same file.
///
/// Deliberately its own class rather than a few methods added to `TimelineAndUndoUITests` or
/// `LayerPanelUITests`. `xcodebuild` distributes parallel work per test **class**, so a class is
/// indivisible and the longest one sets the whole suite's critical path (CLAUDE.md's cost model).
/// Tests hung off one of the heavy classes cost the suite their whole runtime; the same tests in a
/// class of their own cost it nothing, because a spare clone runs them beside the long one. The class
/// this sentence used to name as the 515 s floor, `LayerPanelUITests`, was split into three on
/// 2026-08-29 for exactly that reason — so re-take the table rather than quoting a number from here.
///
/// **The same argument then applied to this class and it was split in two on 2026-08-30**, D3 having
/// taken it from ~40 s to a MEASURED 271 s over ten tests and made it the suite's second-longest.
/// The seam is what a test is *about*: here, that the band opens, closes, follows the selected layer
/// and stays in register with the pinned name column; there, what a finger does to a curve once it
/// is drawn. Balanced on seconds and not on tests — 7 tests / 133 s here against 3 / 136 s there.
///
/// **What is left for this tier and what is not.** Everything the band *draws* — the axis, the
/// clipping, the colours, the sampling density — is `TimelineGraphBandLogicTests`, run headlessly
/// against `TimelineGraphBand`, because XCUITest can see neither a `CGContext` nor a colour. This
/// file exists to prove the one thing the logic tier cannot: that the wiring from a real finger on a
/// real button through `CanvasManager`, `TimelineRowLayout`, `TimelineLayoutKey` and the UIKit
/// coordinator puts a band on the screen and takes it away again.
final class GraphEditorUITests: PaintUITestCase {

    /// The band opens on the selected layer, is visible, and closes.
    ///
    /// It is asserted on a *fresh* document, which animates nothing — so the band comes up reading
    /// `"empty"`, and that is the state being pinned rather than a shortcoming of the fixture. A
    /// band that opened on a layer with no animation and came up blank would leave the artist
    /// looking for a curve that was never there; saying `empty` is the answer, and it is also what
    /// makes this test independent of the several minutes of gestures it would take to author a
    /// curve through the settings bar.
    func testTheGraphEditorButtonOpensAndClosesTheBand() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let button = app.buttons["timeline.graphEditorButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 5),
                      "The keyframe button became the graph editor toggle — §11.3, ask 3's tail")

        let band = app.otherElements["timeline.graphBand"]
        XCTAssertFalse(band.exists, "Closed until it is asked for")

        button.tap()
        XCTAssertTrue(band.waitForExistence(timeout: 5),
                      "A tap opens the band under the selected layer")
        XCTAssertEqual(band.value as? String, "empty",
                       "A band on a layer that animates nothing says so rather than coming up blank")

        button.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: band)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed,
                       "The same button closes it — it is a toggle, not a one-way door")
    }

    /// **The band grows the row it opens under, and the pinned name column takes the same growth.**
    ///
    /// This is the failure `TimelineRowLayout` exists to make impossible and the one thing about it
    /// no logic test can see: the two columns are laid out by two different files, one SwiftUI and
    /// one UIKit, and a band only one of them knows about shifts every track down while the names
    /// stay put — so a name labels the layer above the one it belongs to.
    ///
    /// **Measured on the row *cells*, which is what XCUITest can actually see.** A SwiftUI `Text`
    /// carrying an accessibility identifier inside a row that also carries `.contentShape` and a
    /// gesture reports the **cell's** frame, not the glyph's — which is why the assertions below are
    /// about tops and heights rather than about centres. So the name being pinned to the *top* of an
    /// expanded cell rather than floating down beside the middle of the curves is **not assertable
    /// from this tier at all**, and was checked by eye instead; what is assertable, and is the
    /// failure that actually loses the artist their place, is that the two columns agree about where
    /// each row starts and which one grew.
    func testOpeningTheBandKeepsEveryNameLinedUpWithItsTrack() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        // A second layer, so there is a row *below* the expanded one to be pushed down. It lands on
        // top of the stack and selected, so the band opens on row 0 and layer 0 is the row beneath.
        addVectorLayer(app)

        let openName = app.staticTexts["timeline.layerName.1"]
        let openTrack = app.otherElements["timeline.cel.1.0"]
        let lowerName = app.staticTexts["timeline.layerName.0"]
        let lowerTrack = app.otherElements["timeline.cel.0.0"]
        for element in [openName, openTrack, lowerName, lowerTrack] {
            XCTAssertTrue(element.waitForExistence(timeout: 5))
        }

        /// The two columns share one origin (`TimelineRowLayout.verticalInset` above row 0), and the cel
        /// block is inset 2 pt inside its row. 6 pt of tolerance covers that without admitting a row's
        /// worth of drift.
        func startsTogether(_ name: XCUIElement, _ track: XCUIElement, _ what: String) {
            XCTAssertEqual(name.frame.minY, track.frame.minY, accuracy: 6,
                           "\(what): name at \(name.frame.minY), track at \(track.frame.minY)")
        }
        startsTogether(openName, openTrack, "Fixture: the two columns start in register")
        startsTogether(lowerName, lowerTrack, "Fixture: and so does the row below")
        XCTAssertEqual(openName.frame.height, lowerName.frame.height, accuracy: 1,
                       "Fixture: every row is the same height until the band opens")
        let before = lowerTrack.frame.minY

        app.buttons["timeline.graphEditorButton"].tap()
        XCTAssertTrue(app.otherElements["timeline.graphBand"].waitForExistence(timeout: 5))

        XCTAssertEqual(openName.frame.height - lowerName.frame.height, TimelineGraphBand.height,
                       accuracy: 1,
                       "The name column took the band's height, on the row the band opened under")
        XCTAssertEqual(lowerTrack.frame.minY - before, TimelineGraphBand.height, accuracy: 2,
                       "…and the track pushed the row below down by exactly the same amount")
        startsTogether(openName, openTrack,
                       "The expanded row's blocks stay at the top of it, under its name")
        startsTogether(lowerName, lowerTrack,
                       "…and the row below is still in register — one TimelineRowLayout, two columns")
    }

    /// **The channel list is a control of the editor, so it comes and goes with it** —
    /// KEYFRAMES.md §11.5, stage D4.
    ///
    /// The one thing about D4 no logic test can see, and the reason it is here rather than only in
    /// `TimelineGraphChannelListLogicTests`: the list hangs off a **second** button rather than off
    /// the graph editor's own, because a control that both toggles and raises a menu has no good
    /// gesture for its second tap. That is a fact about two SwiftUI views in a file this target does
    /// not compile, so what is assertable is exactly this — the second button does not exist until
    /// the band does, and it goes away with it.
    ///
    /// **Asserted on a fresh document, which animates nothing**, so the popup comes up saying so.
    /// That is the state being pinned rather than a shortcoming of the fixture: authoring a curve
    /// through the settings bar costs minutes of gestures, and everything the boxes *do* once there
    /// is one is pinned headlessly against `CanvasManager` in the fast tier.
    func testTheChannelListButtonExistsOnlyWhileTheBandIsOpen() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let editor = app.buttons["timeline.graphEditorButton"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let channels = app.buttons["timeline.graphChannelsButton"]
        XCTAssertFalse(channels.exists,
                       "There is no graph editor yet, so there is no option in one")

        editor.tap()
        XCTAssertTrue(channels.waitForExistence(timeout: 5),
                      "Opening the band puts its channel list button beside the toggle")

        channels.tap()
        let empty = app.staticTexts["timeline.graphChannels.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 5),
                      "A popup that came up holding nothing says so rather than being blank")

        // The popover has to come down before the toggle can be tapped again: a tap outside a
        // `.popover` is spent dismissing it and does not reach what it landed on, which is the whole
        // reason `CanvasPresentation` exists.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        let popupGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                  object: empty)
        XCTAssertEqual(XCTWaiter().wait(for: [popupGone], timeout: 5), .completed)

        editor.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: channels)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed,
                       "Closing the band takes the option with it — it is not a timeline control")
    }

    /// **TODO (155) — the owner: *"When in the graph editor, I cant tell which coloured line is which."*** Cold
    /// from a fresh document, driven the artist's way: a transformation layer, two marks, a Move dragged
    /// across and down at the second (which keys X and Y), the graph editor opened on it. The name column
    /// beside the band names the two curves, **in the colours they are drawn in**.
    ///
    /// What is read is what is drawn: the legend's lines by identifier and label, where they sit (in the
    /// name column, inside the band's own strip, under the layer's name), and the colours — a pixel of each
    /// line's dot, and how many pixels of exactly that colour the band itself holds, which is the curve the
    /// line names. Then a channel is switched off in the channel list and its line leaves the legend with
    /// its curve. What the artist does next: reads the legend, and knows which line to grab.
    func testTheLegendNamesTheCurvesInTheColoursTheyAreDrawnIn() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        openLayerPanel(app)
        addTransformLayerFromAddMenu(app)
        app.buttons["toolbar.layersButton"].tap() // the rail covers the timeline block taps below
        let block = app.otherElements["timeline.cel.1.0"]
        XCTAssertTrue(block.waitForExistence(timeout: 5), "The transformation layer should have a track")
        let cel = try XCTUnwrap(readCel(app, layerIndex: 1, celIndex: 0))
        addKeysMark(app, on: block, ofLength: cel.length, atFrame: 0)
        addKeysMark(app, on: block, ofLength: cel.length, atFrame: 6)

        openLayerPanel(app)
        app.staticTexts["layerPanel.row.1"].tap() // still selected: opens the transform layer's options
        let moveRow = app.buttons["layerOptions.transformMove"]
        XCTAssertTrue(moveRow.waitForExistence(timeout: 5))
        moveRow.tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move raised the box")
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: 120, dy: 80)),
                    withVelocity: XCUIGestureVelocity(240), thenHoldForDuration: 0.3)
        app.buttons["moveBar.doneButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForNonExistence(timeout: 5), "The box should have committed")
        if app.buttons["layerPanel.addButton"].exists { app.buttons["toolbar.layersButton"].tap() }

        let band = app.otherElements["timeline.graphBand"]
        XCTAssertFalse(band.exists, "PREMISE: the graph editor is closed")
        for entry in [PoseChannelID.container.parameterID(.x), PoseChannelID.container.parameterID(.y)] {
            XCTAssertFalse(app.descendants(matching: .any)["timeline.graphLegend.\(entry)"].exists,
                           "…and so is its legend: nothing is named while nothing is drawn")
        }
        tapWhenHittable(app.buttons["timeline.graphEditorButton"], "the graph editor button")
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        let xID = PoseChannelID.container.parameterID(.x), yID = PoseChannelID.container.parameterID(.y)
        XCTAssertEqual(band.value as? String, "\(xID):0,6|\(yID):0,6", "PREMISE: a Move across and down draws X and Y")

        let x = app.descendants(matching: .any)["timeline.graphLegend.\(xID)"]
        let y = app.descendants(matching: .any)["timeline.graphLegend.\(yID)"]
        XCTAssertTrue(x.waitForExistence(timeout: 5), "the legend names X beside the band")
        XCTAssertTrue(y.waitForExistence(timeout: 5), "…and Y")
        XCTAssertEqual(x.label, "X")
        XCTAssertEqual(y.label, "Y")
        attachScreenshot(app, "graph-legend-x-and-y")

        // Where they sit: in the name column, left of the band, inside the strip the band occupies, and
        // one under the other — the blank space under the layer's name.
        let bandFrame = band.frame
        for line in [x, y] {
            XCTAssertLessThanOrEqual(line.frame.maxX, bandFrame.minX + 1,
                                     "\(line.label)'s line is in the name column, left of the band (\(line.frame) vs \(bandFrame))")
            XCTAssertGreaterThanOrEqual(line.frame.minY, bandFrame.minY - 1, "…and no higher than the band")
            XCTAssertLessThanOrEqual(line.frame.maxY, bandFrame.maxY + 1, "…and no lower")
        }
        XCTAssertLessThan(x.frame.minY, y.frame.minY, "X is listed above Y, the band's own order")

        // The colours: each line's dot is the colour of exactly one curve in the band, and the two differ.
        let window = app.windows.firstMatch
        let windowFrame = window.frame // read once: every `.frame` is a query of the app
        let probe = try pixelProbe(window)
        func colour(at point: CGPoint) -> RGBA {
            probe(Double((point.x - windowFrame.minX) / windowFrame.width),
                  Double((point.y - windowFrame.minY) / windowFrame.height))
        }
        func distance(_ a: RGBA, _ b: RGBA) -> Double {
            let dr = Double(a.0) - Double(b.0), dg = Double(a.1) - Double(b.1), db = Double(a.2) - Double(b.2)
            return (dr * dr + dg * dg + db * db).squareRoot()
        }
        func bandPixels(matching wanted: RGBA) -> Int {
            var count = 0
            for px in stride(from: bandFrame.minX, to: bandFrame.maxX, by: 0.5) {
                for py in stride(from: bandFrame.minY, to: bandFrame.maxY, by: 0.5)
                where distance(colour(at: CGPoint(x: px, y: py)), wanted) < 14 { count += 1 }
            }
            return count
        }
        // The dot is the first thing in the line: 8 pt wide, a little in from the line's own left edge.
        let xDot = colour(at: CGPoint(x: x.frame.minX + 4, y: x.frame.midY))
        let yDot = colour(at: CGPoint(x: y.frame.minX + 4, y: y.frame.midY))
        XCTAssertGreaterThan(distance(xDot, yDot), 60, "X and Y are told apart by colour (\(xDot) vs \(yDot))")
        XCTAssertGreaterThan(bandPixels(matching: xDot), 25, "the band draws a curve in X's legend colour \(xDot)")
        XCTAssertGreaterThan(bandPixels(matching: yDot), 25, "…and one in Y's legend colour \(yDot)")

        // It follows what is shown: Y switched off in the channel list leaves the legend with its curve.
        app.buttons["timeline.graphChannelsButton"].tap()
        let yBox = app.buttons["timeline.graphChannels.\(yID)"]
        XCTAssertTrue(yBox.waitForExistence(timeout: 5), "Y is a row of the channel list")
        yBox.tap()
        app.buttons["timeline.graphChannelsButton"].tap()
        XCTAssertTrue(y.waitForNonExistence(timeout: 5), "Y's curve is off the band, so its line is off the legend")
        XCTAssertTrue(x.exists, "…and X's stays")
        attachScreenshot(app, "graph-legend-y-switched-off")
    }

    /// **What D2's repurposed button had to leave behind, and did not.**
    ///
    /// §2.22's keyframe button became the graph editor toggle on the reasoning that Add / Remove /
    /// Clear Keys had moved to the cel menu. True, and incomplete: they had moved to the
    /// `.block` arm of `timelineMenuContent` only, and §2.4 and §2.26 put marks on the *layer* in
    /// absolute document frames — `TimelineKeyMarkers` says they "exist perfectly well at frames the
    /// layer has no cel at", which is why the marker band spans the whole track. So a layer whose one
    /// block covers frames 0–9 had no gesture anywhere in the app that could give it a mark at
    /// frame 20. This is the test that a slot with no drawing on it is still a place a keyframe can
    /// go, and it lives here rather than with the other keyframe UI tests because it is D2's debt.
    func testAnEmptySlotCanStillBeGivenAKeyframe() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let block = app.otherElements["timeline.cel.0.0"]
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        let cel = try XCTUnwrap(readCel(app, layerIndex: 0, celIndex: 0),
                                "Could not read the starting block")
        let markers = app.otherElements["timeline.keyMarkers.0"]
        XCTAssertFalse(markers.exists, "PREMISE: an untouched document has no marks and hides the band")

        // Two frames past the block's own right edge — an offset outside the element's bounds is the
        // only handle a test has on an empty slot. Two taps for the reason a block's menu needs two:
        // the first selects the frame, the second raises the menu on the frame already selected.
        let slot = block.coordinate(withNormalizedOffset:
            CGVector(dx: (Double(cel.length) + 2.0) / Double(cel.length), dy: 0.5))
        slot.tap()
        slot.tap()

        XCTAssertTrue(app.buttons["Add Drawing"].waitForExistence(timeout: 5),
                      "PREMISE: this is the empty slot's menu, not a block's")
        let add = app.buttons["timeline.menu.Add Keys"]
        XCTAssertTrue(add.exists, "A frame with no drawing on it is still a frame a mark can sit at")
        add.tap()

        XCTAssertTrue(markers.waitForExistence(timeout: 5),
                      "…and the mark landed: the marker band spans the track, cels or no cels")
    }

    // MARK: - Nothing reflows under a moving finger

    /// **The defect this stage's second pass existed to fix, in the form that changes the document.**
    ///
    /// Picking a block up selects the layer it came from (`beginBlockDrag` writes
    /// `currentLayerIndex`), and the band is part of its row's *height* — so with the band open on a
    /// row above, that write used to move the grabbed row 96 pt up **inside the touch**. The finger
    /// does not move with it, so `layerIndex(atY:)` resolves it against the rows' new positions and
    /// the drop lands one row further down than the finger is: the artist re-times a block and it
    /// changes layer instead. Not a cosmetic detachment, and not recoverable by looking, because the
    /// ghost is drawn at the wrong place too.
    ///
    /// **Only XCUITest can see this.** The whole failure lives in the ordering of a
    /// `currentLayerIndex` write, a `relayout()` and a `layerIndex(atY:)` inside
    /// `TimelineTrackView.swift`, which is not compiled into this target at all; the logic tier can
    /// pin that the band is held (`TimelineGraphBandLogicTests`) but not that the coordinator asks
    /// for the held value at the moment it matters.
    func testABandOnAnotherRowDoesNotDropABlockOnTheWrongLayer() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        // Three rows, so the row below the grabbed one is a real drop target rather than the end of
        // the stack that `layerIndex(atY:)` clamps back to. Top to bottom: layer 2, layer 1, layer 0.
        addVectorLayer(app)
        addVectorLayer(app)

        let grabbed = app.otherElements["timeline.cel.1.0"]
        XCTAssertTrue(grabbed.waitForExistence(timeout: 5))
        let cel = try XCTUnwrap(readCel(app, layerIndex: 1, celIndex: 0))
        XCTAssertEqual(cel.start, 0, "PREMISE: it starts at 0")
        XCTAssertFalse(app.otherElements["timeline.cel.0.1"].exists,
                       "PREMISE: the bottom layer has exactly one block")

        app.buttons["timeline.graphEditorButton"].tap()
        XCTAssertTrue(app.otherElements["timeline.graphBand"].waitForExistence(timeout: 5),
                      "PREMISE: the band is open on layer 2 — the row above the one being grabbed")

        // **Absolute screen coordinates, not the element.** An `XCUIElement` is re-resolved at every
        // touch, so a drag expressed against the block would follow the block as the track reflowed
        // and hide the very thing being tested. A finger does not do that.
        //
        // A frame's width is measured rather than assumed: the block spans its cel's whole length
        // and is inset 2 pt inside it, so one frame is `(width + 4) / length` whatever the timeline's
        // zoom happens to be. Two frames, so the far end of the drag is still comfortably on screen.
        let block = grabbed.frame
        let frameWidth = (block.width + 4) / CGFloat(cel.length)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let down = origin.withOffset(CGVector(dx: block.midX, dy: block.midY))
        let across = origin.withOffset(CGVector(dx: block.midX + 2 * frameWidth, dy: block.midY))
        down.press(forDuration: 0.9, thenDragTo: across)

        XCTAssertEqual(readCel(app, layerIndex: 1, celIndex: 0)?.start, 2,
                       "The block re-timed two frames along the layer it was picked up from "
                       + "(block \(block), \(cel.length) frames, one frame \(frameWidth) pt)")
        XCTAssertEqual(readCel(app, layerIndex: 0, celIndex: 0)?.start, 0,
                       "…and the layer below is untouched")
        XCTAssertFalse(app.otherElements["timeline.cel.0.1"].exists,
                       "…in particular it did not receive the block, which is what the reflow did")
    }

    /// **What a tap inside the band does: nothing, deliberately.**
    ///
    /// The band is a sibling of the row pool with `isUserInteractionEnabled = false`, and the row
    /// view above it is sized to its *block* half — so the band's own rectangle is covered by no row
    /// and a touch there falls through to the scroll view, which pans and nothing else. That is the
    /// right answer for D2: §11.4 claims this area for curve gestures, and a stage that wired it to
    /// the row underneath would be building something D3 has to take out again.
    ///
    /// **It is worth a test because the failure is silent and plausible.** Sizing the row view to
    /// the full expanded height — the obvious simplification, and the one §11.2 warns about — would
    /// make the band read as that row's cel body: a tap in it would select a frame, and a second one
    /// would raise a block menu over the curves.
    func testATapInsideTheBandDoesNothing() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        addVectorLayer(app)

        let block = app.otherElements["timeline.cel.1.0"]
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        app.buttons["timeline.graphEditorButton"].tap()
        XCTAssertTrue(app.otherElements["timeline.graphBand"].waitForExistence(timeout: 5))

        let frameBefore = readFrameLabel(app)?.current
        let rect = block.frame
        // Half a band below the block's bottom edge: inside the curves, well clear of both the
        // blocks above and the row below.
        let inBand = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: rect.midX, dy: rect.maxY + TimelineGraphBand.height / 2))
        inBand.tap()
        inBand.tap()

        XCTAssertFalse(app.buttons["Add Drawing"].waitForExistence(timeout: 1),
                       "Two taps in the band must not raise an empty slot's menu")
        XCTAssertFalse(app.buttons["Extend to End"].exists,
                       "…nor a block's")
        XCTAssertEqual(readFrameLabel(app)?.current, frameBefore,
                       "…nor move the playhead")
        XCTAssertEqual(readCel(app, layerIndex: 1, celIndex: 0)?.start, 0,
                       "…nor touch the block above it")
    }

    /// **The two-stage tap survives the band moving to the layer it tapped — and the row travels.**
    ///
    /// Both halves are the point. The armed state is a *cel identity* (`handleTapOnCel` compares the
    /// tapped layer and frame against `currentLayerIndex` and `currentFrame`), not a screen position,
    /// so the menu still opens on the second tap after the reflow. But the reflow is real and is
    /// exactly one band: with the band open above it, the row the artist tapped is 96 pt higher when
    /// they go to tap it again, and the point they first touched is now inside the band. That is
    /// inherent to the owner's ruling that the band follows the selected layer — the band is part of
    /// a row's height, so a band arriving above a row moves it — and this test states the cost rather
    /// than hiding it. The fixture assertion in the middle is what stops the last tap being a tap on
    /// a row that never moved.
    func testTheTwoStageTapSurvivesTheBandMovingToTheLayerItTapped() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        addVectorLayer(app)                 // layer 1 lands on top and selected; layer 0 is below it

        let lower = app.otherElements["timeline.cel.0.0"]
        XCTAssertTrue(lower.waitForExistence(timeout: 5))
        app.buttons["timeline.graphEditorButton"].tap()
        XCTAssertTrue(app.otherElements["timeline.graphBand"].waitForExistence(timeout: 5),
                      "PREMISE: the band is open on layer 1, the row above the one being tapped")

        let before = lower.frame.minY
        lower.tap()                         // stage one: select that layer and frame

        var travelled: CGFloat = 0
        let deadline = Date().addingTimeInterval(5)
        repeat { travelled = before - lower.frame.minY } while travelled < TimelineGraphBand.height - 2
            && Date() < deadline
        XCTAssertEqual(travelled, TimelineGraphBand.height, accuracy: 2,
                       "The band left the row above and opened here, so this row rose by one band")

        lower.tap()                         // stage two, on the row where it now is
        XCTAssertTrue(app.buttons["Extend to End"].waitForExistence(timeout: 5),
                      "The arm is a cel identity, so the second tap still reaches the block's menu")
    }

    /// **Keyframing a layer's opacity from a cold start** — the owner's ask of 2026-09-09, driven end
    /// to end on a brand-new document with no fixture state built behind the artist's back.
    ///
    /// **This is a reachability test before it is a correctness one.** Three features shipped in one
    /// pass that could not be used at all, and the common cause was that every test constructed the
    /// post-state and asserted on it. So this starts where an artist starts — a new document, one
    /// layer, nothing animated — and the only inputs are taps and a slider drag.
    ///
    /// **The load-bearing assertion is the slider's own value at two different playhead positions.**
    /// `exists` on a control proves nothing here (a hidden view still resolves, which is how a test
    /// passed with a whole feature deleted), and neither would the stored number: `.seedAndKey`
    /// leaves the stored base alone, so a build whose panel read the base would show **the same
    /// value at both frames**. Reading 100 % at frame 0 and the dragged value at frame 8 is a claim
    /// only a panel resolving at the playhead can satisfy — §2.23's dead-control argument, made
    /// visible.
    func testKeyframingALayersOpacityFromAColdStart() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let block = app.otherElements["timeline.cel.0.0"]
        XCTAssertTrue(block.waitForExistence(timeout: 5), "A new document has one layer with a block")
        let cel = try XCTUnwrap(readCel(app, layerIndex: 0, celIndex: 0))
        XCTAssertGreaterThan(cel.length, 8, "PREMISE: the starting block is long enough for two marks")

        /// One frame's column of that block, for the taps further down that are not a mark.
        func slot(_ frame: Int) -> XCUICoordinate {
            block.coordinate(withNormalizedOffset:
                CGVector(dx: (Double(frame) + 0.5) / Double(cel.length), dy: 0.5))
        }
        func mark(_ frame: Int) { addKeysMark(app, on: block, ofLength: cel.length, atFrame: frame) }

        // Step 1 and 2: the artist marks A and then B, exactly as §2.26 describes.
        mark(0)
        mark(8)
        XCTAssertEqual(app.otherElements["timeline.keyMarkers.0"].value as? String, "0p|8p",
                       "PREMISE: two primed frames carrying no channel, which is what puts the drag in seedAndKey")

        // Step 3: standing on B, they drag the layer's opacity down. This is the whole gesture — no
        // mode, no second control, and no effect layer anywhere in the document.
        openLayerPanel(app)
        let slider = app.sliders["layerPanel.row.0.opacity"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "The layer row carries the opacity slider")
        XCTAssertEqual(sliderNumericValue(slider), 100, accuracy: 1, "A fresh layer is fully opaque")
        slider.adjust(toNormalizedSliderPosition: 0.25)
        let faded = sliderNumericValue(slider)
        XCTAssertLessThan(faded, 90, "The drag really moved the control")
        app.buttons["toolbar.layersButton"].tap()

        // The timeline still shows both keyframes — now carried by the curve's own keys rather than
        // by marks, which is §2.28's union answering with one voice.
        XCTAssertEqual(app.otherElements["timeline.keyMarkers.0"].value as? String, "0|8",
                       "Both frames are still keyframes, now because the channel keys on them")

        // Step 4: they scrub, and the panel tells them what the canvas is showing.
        // `readFrameLabel` reports the label, and the label is **one-based** —
        // `Text("Frame \(currentFrame + 1)/…")` — while every model frame here is zero-based. A is
        // frame 0 and reads as 1.
        slot(0).tap()
        XCTAssertEqual(readFrameLabel(app)?.current, 1, "The playhead moved to A (frame 0)")
        openLayerPanel(app)
        XCTAssertEqual(sliderNumericValue(app.sliders["layerPanel.row.0.opacity"]), 100, accuracy: 2,
                       "At A the slider shows the value the curve holds there, which is the value the "
                       + "artist moved away from")
        app.buttons["toolbar.layersButton"].tap()

        slot(8).tap()
        XCTAssertEqual(readFrameLabel(app)?.current, 9, "…and back to B (frame 8)")
        openLayerPanel(app)
        XCTAssertEqual(sliderNumericValue(app.sliders["layerPanel.row.0.opacity"]), faded, accuracy: 2,
                       "At B it shows the faded value — a panel reading the stored base would have "
                       + "shown the same number at both frames, since seedAndKey never wrote it")
        app.buttons["toolbar.layersButton"].tap()

        // Step 5: and the animation is in the graph editor, where they can shape it.
        app.buttons["timeline.graphEditorButton"].tap()
        XCTAssertTrue(app.otherElements["timeline.graphBand"].waitForExistence(timeout: 5),
                      "The band opens on the layer the artist animated")
        app.buttons["timeline.graphChannelsButton"].tap()
        let row = app.buttons["timeline.graphChannels.opacity"]
        XCTAssertTrue(row.waitForExistence(timeout: 5),
                      "The opacity channel is listed — a model that animated correctly and offered no "
                      + "row would be the unreachable-feature failure this test exists for")
        XCTAssertEqual(row.value as? String, "on",
                       "…and it is an animation rather than a flat curve wearing a row, which would "
                       + "read \"on,flat\"")
    }
}

/// **Stage D3's gestures through a real finger** — KEYFRAMES.md §11.4.
///
/// **Split out of `GraphEditorUITests` on 2026-08-30, and the reason is the whole of CLAUDE.md's
/// cost model rather than tidiness.** `xcodebuild` distributes parallel work per test *class*, so a
/// class is indivisible and the longest one sets the suite's critical path. D3 took that class from
/// ~40 s to a MEASURED **271 s over ten tests**, which made it the suite's second-longest — behind
/// `SelectionAndMoveUITests` at 327 s and ahead of everything else. Two classes of ~135 s each
/// distribute onto two clones and the floor falls back under `PerfBaselineTests`.
///
/// **The seam is the band's existence against the band's gestures**, and the balance is on measured
/// seconds rather than on test count: three tests here against seven there, 136 s against 133 s.
/// That asymmetry is the point — the three gesture tests each spend ~45 s, and nearly all of it is
/// `authorAnAnimatedBrightnessCurve` rather than the gesture, because the graph editor edits curves
/// and cannot be the thing that makes the first one. A split on test count would have put 3 s of
/// work in one class and 268 in the other. It is `LayerPanelUITests`' lesson, where one test was a
/// seventh of the class.
///
/// Everything these gestures *decide* is `TimelineGraphBandLogicTests`, headless and free: the hit
/// radius, the neighbour clamp, the two axes, the tap predicate and the undo arithmetic. What only
/// this tier can see is that a touch on a `UIView` inside a horizontally scrolling `UIScrollView`
/// reaches the band at all — without `scrollView.panGestureRecognizer.require(toFail:)` every drag
/// here is eaten by the scroll view and the band is a picture, which is exactly what D2 shipped.
final class GraphEditorGestureUITests: PaintUITestCase {

    /// The artist focuses a node, carries it through several ticks, then returns a later value drag
    /// to its start. Focus is the actual handle drawing's reference; the slider and next Undo expose
    /// the landed curve and whether a returned drag incorrectly left a history entry.
    func testFocusedNodeKeepsItsHandlesAcrossTicksAndAReturnedDragLeavesNoEdit() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(launchIntoEditor(app))
        let window = app.windows.firstMatch
        XCTAssertGreaterThan(window.frame.width, window.frame.height, "PREMISE: the actual graph window is landscape")
        let authored = try authorAnAnimatedBrightnessCurve(app, from: 0, to: 6)
        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        let id = "brightnessContrast.brightness"
        let original = "\(id):0,6"
        XCTAssertEqual(band.value as? String, original)
        let ppf = TimelineKeyMarkers.basePixelsPerFrame
        let nodeOffset = CGVector(
            dx: TimelineGraphBand.x(ofFrame: 0, pixelsPerFrame: ppf),
            dy: TimelineGraphBand.y(ofValue: authored.start, in: 0...2, bandHeight: band.frame.height))
        let point = band.coordinate(withNormalizedOffset: .zero).withOffset(nodeOffset)
        point.tap()
        let startFocus = TimelineGraphBand.encodeGesture(
            focus: .init(parameterID: id, frame: 0), readout: nil, selectedCount: 1)
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", startFocus),
                                                           object: band)], timeout: 5)
        XCTAssertEqual(band.label, startFocus, "The first tap exposes the focused node's handles")

        let bandFrame = band.frame
        let origin = CGPoint(x: bandFrame.minX + nodeOffset.dx, y: bandFrame.minY + nodeOffset.dy)
        let continuedPath = [origin,
            CGPoint(x: origin.x + ppf, y: origin.y),
            CGPoint(x: origin.x + ppf * 2, y: origin.y),
            CGPoint(x: origin.x + ppf * 3, y: origin.y)]
        let visibleBand = bandFrame.intersection(window.frame)
        XCTAssertTrue(continuedPath.allSatisfy { visibleBand.contains($0) },
                      "PREMISE: every continuation point is inside the visible graph band")
        try fingerStroke(through: continuedPath, interval: 0.25)
        let landed = TimelineGraphBand.encodeGesture(
            focus: .init(parameterID: id, frame: 3), readout: nil, selectedCount: 1)
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", landed),
                                                           object: band)], timeout: 5)
        XCTAssertEqual(band.label, landed, "The focused handles follow the node through every tick")
        XCTAssertEqual(band.value as? String, "\(id):3,6", "The other node stays where the artist left it")
        attachScreenshot(XCUIScreen.main, "graph-drag-1-focused-handles-after-continuation")

        app.buttons["sideToolbar.undoButton"].tap()
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", original),
                                                           object: band)], timeout: 5)
        XCTAssertEqual(band.value as? String, original, "One Undo restores the continued node drag")
        let block = app.otherElements["timeline.cel.1.0"]
        let cel = try XCTUnwrap(readCel(app, layerIndex: 1, celIndex: 0))
        block.coordinate(withNormalizedOffset: CGVector(dx: 0.5 / Double(cel.length), dy: 0.5)).tap()
        XCTAssertEqual(readFrameLabel(app)?.current, 1, "The playhead observes the node about to move")
        let returnOffset = CGVector(
            dx: TimelineGraphBand.x(ofFrame: 0, pixelsPerFrame: ppf),
            dy: TimelineGraphBand.y(ofValue: authored.start, in: 0...2, bandHeight: band.frame.height))
        let returnedPoint = band.coordinate(withNormalizedOffset: .zero).withOffset(returnOffset)
        returnedPoint.tap()
        let returnFrame = band.frame
        let returnOrigin = CGPoint(x: returnFrame.minX + returnOffset.dx, y: returnFrame.minY + returnOffset.dy)
        let returnedPath = [returnOrigin,
            CGPoint(x: returnOrigin.x, y: returnOrigin.y + 20),
            CGPoint(x: returnOrigin.x, y: returnOrigin.y + 35),
            CGPoint(x: returnOrigin.x, y: returnOrigin.y + 20), returnOrigin]
        let visibleReturnBand = returnFrame.intersection(window.frame)
        XCTAssertTrue(returnedPath.allSatisfy { visibleReturnBand.contains($0) },
                      "PREMISE: every return point is inside the visible graph band")
        try fingerStroke(through: returnedPath, interval: 0.25)
        let slider = app.sliders["effectSettings.brightness"]
        let restored = NSPredicate { _, _ in
            guard let text = slider.value as? String, let value = Double(text) else { return false }
            return abs(value - authored.start) < 0.01
        }
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: restored, object: nil)], timeout: 5)
        let returnedValue = try XCTUnwrap(Double(try XCTUnwrap(slider.value as? String)))
        XCTAssertLessThan(abs(returnedValue - authored.start), 0.01,
                          "The actual slider returns to the value the node had at touch-down")
        XCTAssertEqual(band.value as? String, original)
        XCTAssertEqual(band.label, startFocus, "Returning keeps the original focused handles")
        attachScreenshot(XCUIScreen.main, "graph-drag-2-returned-to-the-original-value")

        // The preceding authoring step is the slider that created the curve. A returned drag must
        // not consume this Undo with an empty step of its own.
        app.buttons["sideToolbar.undoButton"].tap()
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "empty"),
                                                           object: band)], timeout: 5)
        XCTAssertEqual(band.value as? String, "empty", "Undo reaches authoring without an empty returned-drag step")
        attachScreenshot(XCUIScreen.main, "graph-drag-3-undo-reaches-the-preceding-authoring-step")
    }

    /// **A key travels under a finger, and the keyframe travels with it.**
    ///
    /// **The assertion that a moved key moves its keyframe is the one this feature could get wrong
    /// invisibly**, and until 2026-09-03 it got it half wrong on purpose: §2.28 left the artist's
    /// mark behind on the frame the key vacated, and the band drew a hollow diamond there with no
    /// node under it. The owner reported that three times, and the rule now is theirs — a node on the
    /// graph editor and an indicator on the cel are the same thing, in both directions. So the marker
    /// band a row up follows the curve edit exactly, and the frame the key left carries nothing.
    func testDraggingAKeyMovesItAndTheKeyframeUnderneathItFollows() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let authored = try authorAnAnimatedBrightnessCurve(app, from: 0, to: 6)

        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        XCTAssertEqual(band.value as? String, "brightnessContrast.brightness:0,6",
                       "PREMISE: the band is drawing the curve the settings bar just authored")
        let markers = app.otherElements["timeline.keyMarkers.1"]
        XCTAssertEqual(markers.value as? String, "0|6",
                       "PREMISE: two keyframes, both carrying a node on the channel")

        // The key at frame 0 holds Brightness / Contrast's default of 1.0, which is the middle of its
        // 0…2 `uiRange` — so its y is computable without knowing what the slider drag produced at the
        // other key. Both mappings come from `TimelineGraphBand` rather than from literals.
        let bandFrame = band.frame
        let key = band.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: TimelineGraphBand.x(ofFrame: 0, pixelsPerFrame: TimelineKeyMarkers.basePixelsPerFrame),
            dy: TimelineGraphBand.y(ofValue: authored.start, in: 0...2, bandHeight: bandFrame.height)))
        // Three frames right at the default zoom. Well short of the neighbour at 6, so the clamp is
        // not what this test is measuring, and XCUITest's synthetic drags undershoot by a
        // timing-dependent amount — hence the assertion below is a range.
        key.press(forDuration: 0.2,
                  thenDragTo: key.withOffset(CGVector(dx: TimelineKeyMarkers.basePixelsPerFrame * 3, dy: 0)),
                  withVelocity: .slow, thenHoldForDuration: 0.3)

        let moved = try XCTUnwrap(band.value as? String)
        let landed = try XCTUnwrap(Int(moved.split(separator: ":")[1].split(separator: ",")[0]),
                                   "Could not read the moved key's frame out of \(moved)")
        XCTAssertTrue((1...5).contains(landed),
                      "The key should have travelled toward frame 3 and stopped short of its neighbour: \(moved)")
        XCTAssertEqual(moved, "brightnessContrast.brightness:\(landed),6",
                       "…and the key at 6 did not move")
        XCTAssertEqual(markers.value as? String, "\(landed)|6", """
            The keyframe did not follow the key. A node on the graph editor and an indicator on the \
            cel are one thing — so moving a key moves the diamond, and the frame it left has neither.
            """)

        app.buttons["sideToolbar.undoButton"].tap()
        let back = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "brightnessContrast.brightness:0,6"),
            object: band)
        XCTAssertEqual(XCTWaiter().wait(for: [back], timeout: 5), .completed, """
            One drag is one press of Undo. The drag writes the whole curve on every `.changed` tick, \
            and `setEffectParameterTrack` records a step per call — the gesture bracket is what \
            collapses them, and without it this needs one press per tick.
            """)
        XCTAssertEqual(markers.value as? String, "0|6", "…and the union came back with it")
    }

    /// **A tap on empty graph adds a key; a tap on a node focuses it and the second tap on that node
    /// deletes it from the menu** — TODO (38)(b), which replaced §11.4's inherited tap-to-remove.
    ///
    /// **This test asserted the old behaviour and is the record of it**: it used to tap the same
    /// point twice and expect the second tap to take the key away, captioned *"a second tap, now on
    /// the key it just made, takes it away again"*. That was a correct pin on a destructive default
    /// the owner has since removed, not a bug — so the shape is kept and only the middle stage is
    /// new. Deletion is still one press of Undo, and it still has to be, because it is still a bare
    /// `setEffectParameterTrack` with no bracket around it.
    func testATapAddsAKeyToTheCurveItLandsOnAndTheNodeMenuRemovesOne() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let authored = try authorAnAnimatedBrightnessCurve(app, from: 0, to: 6)

        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        XCTAssertEqual(band.value as? String, "brightnessContrast.brightness:0,6")

        // Frame 3 is the middle of the only segment, so the line there is halfway between the two
        // keys' values whatever the tangents do with the ends — an aim well inside `hitRadius` of the
        // curve and nowhere near either key's own column.
        let bandFrame = band.frame
        let onTheLine = band.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: TimelineGraphBand.x(ofFrame: 3, pixelsPerFrame: TimelineKeyMarkers.basePixelsPerFrame),
            dy: TimelineGraphBand.y(ofValue: (authored.start + authored.end) / 2, in: 0...2,
                                    bandHeight: bandFrame.height)))
        onTheLine.tap()

        let added = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "brightnessContrast.brightness:0,3,6"),
            object: band)
        XCTAssertEqual(XCTWaiter().wait(for: [added], timeout: 5), .completed,
                       "A tap near a curve adds a key to it, at the tapped frame — got \(band.value ?? "nil")")
        XCTAssertEqual(app.otherElements["timeline.keyMarkers.1"].value as? String, "0|3|6",
                       "…and the new key is a keyframe, with no mark written for it")

        // **The new key is at frame 3 and the tap landed on the line, not on the dot** — the added
        // key takes the tapped *value*, so the dot is under the finger and the same point is now a
        // node. That is what makes the next two taps the two stages of (38)(b) at one location.
        onTheLine.tap()
        // `selectedCount: 1` because a tap on a node makes it the standing selection as well as the
        // focus (`beginGraphBandTouch`), which TODO (59)'s third field in `encodeGesture` is what
        // first made visible from here.
        let focused = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@",
                                   TimelineGraphBand.encodeGesture(
                                       focus: .init(parameterID: "brightnessContrast.brightness",
                                                    frame: 3),
                                       readout: nil, selectedCount: 1)),
            object: band)
        XCTAssertEqual(XCTWaiter().wait(for: [focused], timeout: 5), .completed, """
            A single tap on a node used to delete it. It focuses it now — which is what puts its two \
            bezier handles on the band — and the curve is untouched: got \(band.label).
            """)
        XCTAssertEqual(band.value as? String, "brightnessContrast.brightness:0,3,6",
                       "…and the tap that focused it wrote nothing at all")

        // The second tap on the node already focused raises its menu, where Delete now lives.
        onTheLine.tap()
        let delete = app.buttons["timeline.menu.Delete Key"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5),
                      "The second tap on a focused node raises its menu, the way a cel's second tap does")
        delete.tap()

        let removed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "brightnessContrast.brightness:0,6"),
            object: band)
        XCTAssertEqual(XCTWaiter().wait(for: [removed], timeout: 5), .completed,
                       "…and Delete takes the node away")

        // **And that removal is recoverable, which is not a free consequence of removing it.** A
        // tap's write is a bare `setEffectParameterTrack`, and that records a step only while no
        // gesture bracket is open — so the coordinator has to close the touch's drag *before* the
        // write rather than after it in a `defer`. Get that ordering wrong and the key is deleted
        // from the document with nothing on the undo stack; the app looks correct and one press of
        // Undo takes back the wrong edit, or none.
        app.buttons["sideToolbar.undoButton"].tap()
        let back = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "brightnessContrast.brightness:0,3,6"),
            object: band)
        XCTAssertEqual(XCTWaiter().wait(for: [back], timeout: 5), .completed, """
            One press of Undo brings a tapped-away key back. If this fails having removed the key, \
            the removal was written inside an open gesture bracket and recorded nothing.
            """)
        XCTAssertEqual(app.otherElements["timeline.keyMarkers.1"].value as? String, "0|3|6",
                       "…and the union came back with it")
    }

    /// **TODO (21), driven on a real pose channel: the same tap-to-add and node-menu-delete a grade
    /// has, now reachable on a transformation layer's Move too.**
    ///
    /// Cold-start reachability first: nothing here is a fixture the test builds by hand — the layer
    /// is turned into a transformation layer through its own options row, the pose is created the
    /// only way an artist can create one (a Move, at two keyframes), and the graph editor is opened
    /// on it, exactly as `testATransformLayerOffersAMoveRowThatPosesTheInkBeneathIt` proves the *entry*
    /// to Move itself is reachable. This test picks up from there and drives the two gestures that
    /// used to be refused past that entry.
    ///
    /// **Rotate 45°, not a drag**, so the one component that moves does so by an exact, known amount
    /// (`FixedAngleRotation`) — the tap coordinates below are computed through
    /// `TimelineGraphBand.anchoredRange`/`y(ofValue:)`, the band's own formulas, rather than guessed,
    /// and an exact input is what makes that computation exact instead of approximate. Since TODO
    /// (139) the turn keys Rotation alone, so the one node this test taps is the only one drawn at
    /// that frame without any row having to be hidden first.
    func testGraphEditorPoseNodeDeleteAndTapToAddOnATransformationLayer() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        openLayerPanel(app)
        addTransformLayerFromAddMenu(app)
        app.buttons["toolbar.layersButton"].tap() // rail covers the timeline block taps below

        // Two marks, then one Move at the second — `KeyframeControl.write`'s `.seedAndKey` arm,
        // `authorAnAnimatedBrightnessCurve`'s own technique applied to a pose instead of a slider.
        let block = app.otherElements["timeline.cel.1.0"]
        XCTAssertTrue(block.waitForExistence(timeout: 5), "The transformation layer should have a track")
        let cel = try XCTUnwrap(readCel(app, layerIndex: 1, celIndex: 0))
        func mark(_ frame: Int) { addKeysMark(app, on: block, ofLength: cel.length, atFrame: frame) }
        mark(0)
        mark(6)

        openLayerPanel(app)
        app.staticTexts["layerPanel.row.1"].tap() // still selected: opens the transform layer's options
        let moveRow = app.buttons["layerOptions.transformMove"]
        XCTAssertTrue(moveRow.waitForExistence(timeout: 5))
        moveRow.tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5),
                     "Tapping Move should raise the box, exactly as it does beneath a value layer")
        app.buttons["moveBar.rotate45LeftButton"].tap()
        // **The rail is still open, and the Move bar — which cannot narrow — stands over it**: Done is the
        // control at the bar's right end, where the rail is, and a tap there that lands on the rail
        // commits nothing.
        let done = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(done.isHittable, "Done is on top of the open layer rail, not under it")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "The box should have committed")

        if app.buttons["layerPanel.addButton"].exists { app.buttons["toolbar.layersButton"].tap() }
        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))

        // **TODO (139): a turn keys Rotation and nothing else**, so the channel list holds exactly one
        // row for this Move — no flat X, Y, Scale or Skew rows to hide first, which is what the
        // channel list's filter used to be the artist's answer to.
        app.buttons["timeline.graphChannelsButton"].tap()
        let rotationRow = app.buttons["timeline.graphChannels.containerPose.rotation"]
        XCTAssertTrue(rotationRow.waitForExistence(timeout: 5), "The turn is listed as a Rotation row")
        for untouched in ["x", "y", "scaleX", "scaleY", "skew", "perspectiveX", "perspectiveY"] {
            XCTAssertFalse(app.buttons["timeline.graphChannels.containerPose.\(untouched)"].exists,
                           "A turn keys no \(untouched), so it draws no \(untouched) row")
        }
        app.buttons["timeline.graphChannelsButton"].tap()

        XCTAssertEqual(band.value as? String, "containerPose.rotation:0,6",
                      "A Move reaches the graph editor as the one curve it changed")
        attachScreenshot(app, "pose-band-before-add-or-delete")

        // The axis a pure rotation is drawn on: reference is rest (0°, box-independent), and the one
        // key away from it is -45°, `TimelineGraphBand.anchoredRange`'s own formula computed with the
        // same inputs the band used rather than guessed.
        let range = TimelineGraphBand.anchoredRange(
            reference: 0, minimumSpan: PoseComponents.Component.rotation.minimumAxisSpan,
            keyValues: [0, -45])
        let bandHeight = band.frame.height
        func point(frame: Int, value: Double) -> XCUICoordinate {
            band.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: TimelineGraphBand.x(ofFrame: frame, pixelsPerFrame: TimelineKeyMarkers.basePixelsPerFrame),
                dy: TimelineGraphBand.y(ofValue: value, in: range, bandHeight: bandHeight)))
        }
        func waitForBandValue(_ value: String, timeout: TimeInterval = 5) -> XCTWaiter.Result {
            // A fresh `XCTNSPredicateExpectation` every call: one can only be waited on once.
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", value), object: band)], timeout: timeout)
        }

        // **Tap-to-add first, while the two authored keys still differ** — frame 3 is the temporal
        // midpoint of the fixture's only segment, so (whatever the segment's own tangents do with the
        // ends) the line there reads the arithmetic mean of the two keys' values, exactly the
        // reasoning `authorAnAnimatedBrightnessCurve`'s own midpoint tap uses for a grade.
        let midpoint = point(frame: 3, value: -22.5)
        midpoint.tap()
        XCTAssertEqual(waitForBandValue("containerPose.rotation:0,3,6"), .completed, """
            TODO (21): tapping a pose curve's line should add a key at the tapped frame — got \
            \(band.value ?? "nil")
            """)
        XCTAssertEqual(app.otherElements["timeline.keyMarkers.1"].value as? String, "0|3|6",
                      "…and the new key is a keyframe, with no bare mark written for it")
        attachScreenshot(app, "pose-band-after-tap-to-add")

        // **The node just added takes the same two-stage tap and the same menu a Move-authored one
        // does** — focus first, menu second, exactly as `restNode` would show at frame 0 or 6.
        midpoint.tap()
        let focused = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@",
                                   TimelineGraphBand.encodeGesture(
                                       focus: .init(parameterID: "containerPose.rotation", frame: 3),
                                       readout: nil, selectedCount: 1)),
            object: band)
        XCTAssertEqual(XCTWaiter().wait(for: [focused], timeout: 5), .completed,
                      "A tap on a pose node focuses it first, exactly as a grade's does — got \(band.label)")

        midpoint.tap()
        let deleteButton = app.buttons["timeline.menu.Delete Key"]
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5),
                     "TODO (21): a pose node's second tap now raises the menu a grade's always could")
        attachScreenshot(app, "pose-node-menu-with-delete-keyframe")
        deleteButton.tap()
        XCTAssertEqual(waitForBandValue("containerPose.rotation:0,6"), .completed,
                      "Delete should remove Rotation's key at frame 3 — got \(band.value ?? "nil")")
        attachScreenshot(app, "pose-band-after-delete")

        // **Recoverable, both ways** — one press of Undo brings the tapped-away node back, and Redo
        // takes it away again, the same guarantee `testATapAddsAKeyToTheCurveItLandsOnAndTheNodeMenu\
        // RemovesOne` already pins for a grade.
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertEqual(waitForBandValue("containerPose.rotation:0,3,6"), .completed,
                      "One press of Undo must bring a tapped-away pose node back")
        app.buttons["sideToolbar.redoButton"].tap()
        XCTAssertEqual(waitForBandValue("containerPose.rotation:0,6"), .completed,
                      "…and Redo should take it away again")

        // **The deleted node is gone from the *picture*, not only from the track.** Every assertion
        // above reads the band's value, which is the list of frames it draws — a node left drawn at
        // its old y with no key behind it would not show up in any of them. So tap the same point
        // one more time: with nothing within `hitRadius` of it the tap resolves to the *line* and
        // adds a key, and with a stale node still drawn there it would resolve to that node and
        // focus it instead. This is CLAUDE.md's own graph-editor lesson — a correct value drawn in
        // the wrong place — asked of delete rather than of a drag.
        midpoint.tap()
        XCTAssertEqual(waitForBandValue("containerPose.rotation:0,3,6"), .completed, """
            After a delete the band must draw no node at that frame: this tap should have landed on \
            the line and added one back, and instead resolved to something still drawn there — got \
            \(band.value ?? "nil")
            """)
    }

    /// **Ask 6, through a finger: a rubber band in empty space picks keys up, and grabbing any member
    /// of that set then moves the whole of it.**
    ///
    /// Two gestures, and the second is the one no logic test can see — the standing selection has to
    /// survive the first drag ending, the layout passes in between, and the second drag's touch-down
    /// resolving to a key that is already in it. What the fast tier covers is which keys a rect
    /// encloses and where the group lands; what this covers is that the band's own drag-in-empty-space
    /// exists at all, which it does not without `require(toFail:)` — the enclosing scroll view eats it.
    func testAMarqueeSelectsKeysAndDraggingOneOfThemMovesThemTogether() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let authored = try authorAnAnimatedBrightnessCurve(app, from: 0, to: 6)

        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        XCTAssertEqual(band.value as? String, "brightnessContrast.brightness:0,6")

        let height = band.frame.height
        let origin = band.coordinate(withNormalizedOffset: .zero)
        let ppf = TimelineKeyMarkers.basePixelsPerFrame
        func point(_ dx: CGFloat, _ dy: CGFloat) -> XCUICoordinate {
            origin.withOffset(CGVector(dx: dx, dy: dy))
        }
        // A box round both keys' columns, begun in a corner further than `hitRadius` from either dot
        // — otherwise the touch is a grab and there is no marquee to test.
        let corner = point(2, height - 4)
        corner.press(forDuration: 0.2,
                     thenDragTo: point(TimelineGraphBand.x(ofFrame: 6, pixelsPerFrame: ppf) + 14, 4),
                     withVelocity: .slow, thenHoldForDuration: 0.3)

        // Now take the pair by the key at frame 0 and carry both two frames right.
        let key = point(TimelineGraphBand.x(ofFrame: 0, pixelsPerFrame: ppf),
                        TimelineGraphBand.y(ofValue: authored.start, in: 0...2, bandHeight: height))
        key.press(forDuration: 0.2, thenDragTo: key.withOffset(CGVector(dx: ppf * 2, dy: 0)),
                  withVelocity: .slow, thenHoldForDuration: 0.3)

        let moved = try XCTUnwrap(band.value as? String)
        let frames = moved.split(separator: ":")[1].split(separator: ",").compactMap { Int($0) }
        XCTAssertEqual(frames.count, 2, "Both keys should still be there: \(moved)")
        XCTAssertTrue((1...3).contains(frames[0]),
                      "The pair should have travelled toward frame 2: \(moved)")
        XCTAssertEqual(frames[1] - frames[0], 6, """
            The selection moved as a rigid body, so its two keys keep the six frames between them —             got \(moved). A per-key clamp, or a marquee that only picked up the key under the             finger, is what this looks like when it is wrong.
            """)

        app.buttons["sideToolbar.undoButton"].tap()
        let back = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "brightnessContrast.brightness:0,6"),
            object: band)
        XCTAssertEqual(XCTWaiter().wait(for: [back], timeout: 5), .completed,
                       "A marquee move of two keys is still one press of Undo")
    }

    /// **A single tap draws a node's two bezier handles; dragging one reshapes the curve and moves
    /// nothing** — TODO (38)(b), end to end through a real finger.
    ///
    /// **What only this tier can see** is that the two-stage tap and the handle grab arbitrate
    /// correctly against everything else on the band: the scroll view's pan, the row recognisers, the
    /// pinch and the playhead. The fast tier pins which object a point resolves to; this pins that a
    /// touch reaches the band at all.
    ///
    /// **The assertion that the drag reached the document is the node menu's own Reset Curve.** A
    /// handle drag retimes nothing and moves no value, so the band's accessibility value — a list of
    /// frames — is *identical* before and after, which is itself half of what is being pinned. What
    /// changes is the key's tangent mode, and `Reset Curve` appears exactly when a node carries an
    /// authored one. So the item's arrival is the drag having landed, and its departure after the
    /// reset is the round trip.
    func testTappingANodeDrawsItsHandlesAndDraggingOneReshapesTheCurve() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let authored = try authorAnAnimatedBrightnessCurve(app, from: 0, to: 6)

        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        XCTAssertEqual(band.value as? String, "brightnessContrast.brightness:0,6")
        XCTAssertEqual(band.label, TimelineGraphBand.encodeGesture(focus: nil, readout: nil),
                       "PREMISE: a band opens with nothing focused, so every node's first tap focuses")

        let ppf = TimelineKeyMarkers.basePixelsPerFrame
        let height = band.frame.height
        let origin = band.coordinate(withNormalizedOffset: .zero)
        // Frame 0's key holds the grade's default of 1.0, the middle of Brightness's 0…2 `uiRange`.
        let keyY = TimelineGraphBand.y(ofValue: authored.start, in: 0...2, bandHeight: height)
        let key = origin.withOffset(CGVector(dx: TimelineGraphBand.x(ofFrame: 0, pixelsPerFrame: ppf),
                                             dy: keyY))
        key.tap()

        let node = TimelineGraphBand.KeyRef(parameterID: "brightnessContrast.brightness", frame: 0)
        let focused = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@",
                                   TimelineGraphBand.encodeGesture(focus: node, readout: nil,
                                                                   selectedCount: 1)),
            object: band)
        XCTAssertEqual(XCTWaiter().wait(for: [focused], timeout: 5), .completed, """
            A single tap on a node used to delete it and now focuses it, which is what draws its \
            handles: got \(band.label).
            """)
        XCTAssertEqual(band.value as? String, "brightnessContrast.brightness:0,6",
                       "…and wrote nothing while doing it")

        // **The outgoing handle of the first key of a two-key curve is computable without the model.**
        // `.autoClamped` gives the first key a flat tangent (`AnimationCurve` decision 2), and a
        // handle a third of the segment long — so the dot is two frames to the right at the key's own
        // y, which is 60 pt at the default zoom and well clear of `handleHitRadius`.
        let handle = key.withOffset(CGVector(dx: ppf * 2, dy: 0))
        handle.press(forDuration: 0.2, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: 22)),
                     withVelocity: .slow, thenHoldForDuration: 0.3)

        XCTAssertEqual(band.value as? String, "brightnessContrast.brightness:0,6", """
            A handle drag shapes the curve and must not retime or revalue the node it belongs to. \
            A frame in this list moving means the grab resolved to the key rather than to its handle.
            """)

        key.tap()
        let reset = app.buttons["timeline.menu.Reset Curve"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5), """
            The second tap on the focused node raises its menu, and Reset Curve is on it exactly when \
            the node carries an authored tangent — so its absence here is the handle drag not having \
            reached the document.
            """)
        XCTAssertTrue(app.buttons["timeline.menu.Delete Key"].exists,
                      "…and Delete is on the same menu, which is where the owner asked for it")
        reset.tap()

        key.tap()
        XCTAssertTrue(app.buttons["timeline.menu.Delete Key"].waitForExistence(timeout: 5),
                      "PREMISE: the menu came up again")
        XCTAssertFalse(app.buttons["timeline.menu.Reset Curve"].exists,
                       "Reset Curve is gone, because the node is back on its derived tangents")
    }

    // **There is deliberately no UI test for (38)(d)'s readout, and the attempt is worth recording.**
    //
    // The readout exists only while a finger is down. XCUITest has no asynchronous drag, so an
    // accessibility read taken after `press(…thenDragTo:…)` returns is a read of the state after the
    // lift, when the number is already gone. The obvious way round — build an `XCTNSPredicateExpectation`
    // *before* the drag, on the theory that it evaluates from the moment it is created, and collect it
    // afterwards — was written and MEASURED on 2026-09-03: it **times out** on the affirmative case.
    //
    // That is the important half. The negative case ("a sideways drag shows no number") was written as
    // an *inverted* expectation over the same predicate, and it passed — but it would have passed
    // whatever the app did, because the predicate is never evaluated while the number is on screen. A
    // green test measuring nothing, in the fifth costume CLAUDE.md's catalogue lists. Both were deleted
    // rather than left in.
    //
    // The rule is `TimelineGraphBand.readout(forNodeAt:movedTo:in:)`, and the fast tier pins all of it:
    // the string, the gate, and where the label sits.

}

/// **A finger beside a graph-editor drag, and a finger scrolling past it** — TODO (166) and (167),
/// through real fingers on the band.
///
/// **A third class beside the other two, for their reason**: the gesture class is indivisible, and
/// each test here spends its ~45 s on authoring a curve (`authorAnAnimatedBrightnessCurve`) rather than
/// on the gesture. Everything these gestures *decide* is `AxisLockLogicTests` and
/// `TimelineGraphBandLogicTests`; what only this tier sees is that a second touch reaches the lock
/// wherever it lands — the toolbar, or the band itself — and does not add a key when it lifts, and that a
/// touch the band declines reaches the scroll view.
///
/// **What cannot be driven, and is said so:** the pen. XCUITest synthesises fingers only, so a finger
/// stands in for the dragging pen in the first test, and pencil-only mode — the mode in which a finger
/// on empty band means nothing to the band — is switched on for the second by the launch argument that
/// sets the preference for one process without writing it back.
final class GraphEditorFingerUITests: PaintUITestCase {

    private let brightnessID = "brightnessContrast.brightness"

    /// The brightness the settings bar's slider shows at the playhead — the second operand every
    /// assertion about a *value* is made on, since the band's own accessibility value names frames alone.
    private func sliderBrightness(_ app: XCUIApplication) -> Double? {
        (app.sliders["effectSettings.brightness"].value as? String).flatMap(Double.init)
    }

    private func waitForBand(_ band: XCUIElement, _ value: String, _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value),
                                                object: band)
        XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: 5), .completed,
                       "\(message) — the band reads \(band.value as? String ?? "nothing")",
                       file: file, line: line)
    }

    /// **A second finger held down anywhere keeps a node drag to one axis, and lifting it frees the
    /// drag** — TODO (166). One curve, authored once: keys at frames 0 and 6, the playhead on 6, so the
    /// slider reads the later key's value (or, with that key moved earlier, still its value: a curve
    /// holds its last key). Each drag is undone before the next.
    ///
    /// 1. **The control**: the diagonal drag with nothing beside it retimes the key *and* revalues it,
    ///    which is what makes the assertions after it about the lock and not about a drag that
    ///    happened to be straight.
    /// 2. **Held to time, by a finger resting in the toolbar** — nowhere near the timeline. It lands
    ///    before the drag moves, so the axis is read from the way the drag first goes.
    /// 3. **Held to value, by a finger resting on the band itself**, landing in the middle of the drag
    ///    and so landing on the view the band's own recogniser is attached to — on the curve, where a
    ///    finger that lifted as a tap would add a key. The key must still be carried by the dragging
    ///    finger's whole travel, and the band must come out with the keys it went in with.
    func testASecondFingerHeldBesideAKeyDragKeepsItToOneAxis() throws {
        let app = XCUIApplication()
        // The owner's landscape window: upright, the 9th-generation iPad's top toolbar has no empty
        // stretch wide enough to rest a finger in (its widest gap is 23 pt), and landscape is how the
        // owner draws.
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        XCTAssertEqual(app.windows.firstMatch.frame.size, CGSize(width: 1080, height: 810),
                       "PREMISE: the held-finger drag is driven at the owner's landscape size")
        let authored = try authorAnAnimatedBrightnessCurve(app, from: 0, to: 6)

        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        let start = "\(brightnessID):0,6"
        XCTAssertEqual(band.value as? String, start, "PREMISE: the band draws the curve just authored")
        XCTAssertEqual(try XCTUnwrap(sliderBrightness(app)), authored.end, accuracy: 0.03,
                       "PREMISE: the playhead is on the later key, so the slider reads its value")

        let window = app.windows.firstMatch
        func normalized(_ point: CGPoint) -> CGVector {
            CGVector(dx: (point.x - window.frame.minX) / window.frame.width,
                     dy: (point.y - window.frame.minY) / window.frame.height)
        }
        let ppf = TimelineKeyMarkers.basePixelsPerFrame
        let height = band.frame.height
        // Window points read from the band's own frame: `XCUICoordinate.screenPoint` is the rotated
        // portrait point once the device is landscape, and `normalized` wants the window's.
        let bandOrigin = band.frame.origin
        let key = CGPoint(x: bandOrigin.x + TimelineGraphBand.x(ofFrame: 6, pixelsPerFrame: ppf),
                          y: bandOrigin.y + TimelineGraphBand.y(ofValue: authored.end, in: 0...2, bandHeight: height))
        // Towards the middle of the band, wherever the key sits, so a value drag has room.
        let towardsMiddle: CGFloat = authored.end > 1 ? 1 : -1

        func drag(by delta: CGVector, holding: CGPoint?, landsAt: TimeInterval = 0.1) throws {
            try dragWithAFingerHeldBeside(window, from: normalized(key), delta: delta,
                                          holding: holding.map(normalized), holdLandsAt: landsAt)
        }
        func undo() {
            app.buttons["sideToolbar.undoButton"].tap()
            waitForBand(band, start, "one press of Undo puts the drag back")
        }

        // 1. The control: three frames earlier and thirty points toward the middle, nothing beside it.
        let diagonal = CGVector(dx: -ppf * 3, dy: 30 * towardsMiddle)
        try drag(by: diagonal, holding: nil)
        waitForBand(band, "\(brightnessID):0,3", "PREMISE: the free drag retimes the key")
        let freeValue = try XCTUnwrap(sliderBrightness(app))
        XCTAssertGreaterThan(abs(freeValue - authored.end), 0.2,
                             "PREMISE: …and revalues it (\(freeValue) against \(authored.end))")
        undo()

        // 2. Held to time by a finger in the toolbar's empty stretch.
        let toolbar = try XCTUnwrap(emptyToolbarPoint(app))
        try drag(by: diagonal, holding: toolbar)
        waitForBand(band, "\(brightnessID):0,3", "held to time, the key still follows the finger's time")
        attachScreenshot(XCUIScreen.main, "after-the-drag-held-to-time")
        XCTAssertEqual(try XCTUnwrap(sliderBrightness(app)), authored.end, accuracy: 0.03,
                       "…and keeps the value it was grabbed with: the second finger held it to time")
        undo()

        // 3. Held to value by a finger resting on the band, landing mid-drag — on the curve itself, two
        // frames in, where a finger that lifted as a tap would add a key.
        let onTheCurve = CGPoint(x: bandOrigin.x + TimelineGraphBand.x(ofFrame: 2, pixelsPerFrame: ppf),
                                 y: bandOrigin.y + TimelineGraphBand.y(ofValue: authored.start, in: 0...2, bandHeight: height))
        try drag(by: CGVector(dx: -ppf, dy: 50 * towardsMiddle), holding: onTheCurve, landsAt: 0.8)
        let heldValue = try XCTUnwrap(sliderBrightness(app))
        XCTAssertEqual(band.value as? String, start,
                       "held to value, the key keeps its frame — and the finger that rested on the curve "
                       + "added no key when it lifted")
        // The value of the point fifty points below (or above) where the key was grabbed — the whole of
        // the finger's travel. A recogniser that were offered the resting finger would read the pair's
        // centroid and carry the key half as far, which only this operand tells from the lock.
        let expected = TimelineGraphBand.value(
            atY: TimelineGraphBand.y(ofValue: authored.end, in: 0...2, bandHeight: height) + 50 * towardsMiddle,
            in: 0...2, bandHeight: height)
        XCTAssertEqual(heldValue, expected, accuracy: 0.05,
                       "…and its value followed the dragging finger the whole way, not the pair's centre")
        undo()
    }

    /// **A finger that held a node drag to an axis does nothing when it lifts, wherever it rests** —
    /// TODO (168). One drag is made three times with the second finger resting somewhere a finger that
    /// lifted as a tap would act, and each time the key still goes where the finger took it (it was a
    /// hold) and nothing else happened:
    ///
    ///  1. **On another layer's cel row** — a tap there moves the playhead (and selects the layer, which
    ///     takes the band away from the key the drag is carrying).
    ///  2. **On the canvas** — a finger there is told the active layer has no drawing surface. (The
    ///     paint layer's own dab, which is what the owner saw, cannot be reached from here: the band
    ///     belongs to the layer it grades. Both are the touch-down of the same recogniser.)
    ///  3. **On a toolbar button** — the layers button, whose tap opens the layer panel.
    ///
    /// The control is each of those taps with no drag under way, which must still do what it does:
    /// only a finger that actually served as a hold is swallowed.
    func testAFingerHeldBesideAKeyDragDoesNothingWhenItLiftsWhereverItRests() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let authored = try authorAnAnimatedBrightnessCurve(app, from: 0, to: 6)

        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        let start = "\(brightnessID):0,6"
        XCTAssertEqual(band.value as? String, start, "PREMISE: the band draws the curve just authored")
        let playhead = try XCTUnwrap(readFrameLabel(app)?.current)

        let window = app.windows.firstMatch
        func normalized(_ point: CGPoint) -> CGVector {
            CGVector(dx: (point.x - window.frame.minX) / window.frame.width,
                     dy: (point.y - window.frame.minY) / window.frame.height)
        }
        let ppf = TimelineKeyMarkers.basePixelsPerFrame
        let height = band.frame.height
        // In the window's own (logical) points, from the band's frame: `XCUICoordinate.screenPoint` is the rotated
        // portrait point once the device is landscape, and `normalized(_:)` below reads window points.
        let key = CGPoint(x: band.frame.minX + TimelineGraphBand.x(ofFrame: 6, pixelsPerFrame: ppf),
                          y: band.frame.minY + TimelineGraphBand.y(ofValue: authored.end, in: 0...2, bandHeight: height))

        // Where the second finger rests, and what a tap there does.
        let row = app.otherElements["timeline.cel.0.0"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "PREMISE: the picture layer's cel is on the timeline")
        let onTheRow = CGPoint(x: row.frame.minX + ppf * (playhead < 4 ? 8.5 : 1.5), y: row.frame.midY)
        XCTAssertTrue(row.frame.contains(onTheRow), "PREMISE: the resting point is on the cel block")
        let canvas = app.otherElements["canvas.host"]
        let onTheCanvas = CGPoint(x: canvas.frame.midX, y: canvas.frame.minY + canvas.frame.height * 0.25)
        let layersButton = app.buttons["toolbar.layersButton"]
        let onTheButton = CGPoint(x: layersButton.frame.midX, y: layersButton.frame.midY)
        let noSurface = app.staticTexts["This layer has no drawing surface."]
        let layerPanel = app.buttons["layerPanel.addButton"]

        /// The drag with the second finger resting at `holding`, which lands mid-drag and lifts first.
        func drag(holding: CGPoint) throws {
            try dragWithAFingerHeldBeside(window, from: normalized(key), delta: CGVector(dx: -ppf * 3, dy: 0),
                                          holding: normalized(holding), holdLandsAt: 0.8)
        }
        func assertNothingElseHappened(_ place: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(band.value as? String, "\(brightnessID):0,3",
                           "held on \(place), the key still went where the finger took it — on the layer it began on",
                           file: file, line: line)
            XCTAssertEqual(readFrameLabel(app)?.current, playhead,
                           "the finger held on \(place) moved the playhead when it lifted", file: file, line: line)
            XCTAssertFalse(noSurface.exists, "the finger held on \(place) was told the layer has no drawing surface",
                           file: file, line: line)
            XCTAssertFalse(layerPanel.exists, "the finger held on \(place) opened the layer panel when it lifted",
                           file: file, line: line)
        }
        func undo() {
            app.buttons["sideToolbar.undoButton"].tap()
            waitForBand(band, start, "one press of Undo puts the drag back")
        }

        try drag(holding: onTheRow)
        attachScreenshot(XCUIScreen.main, "after-the-held-finger-lifted-off-a-cel-row")
        assertNothingElseHappened("a cel row")
        undo()

        try drag(holding: onTheCanvas)
        attachScreenshot(XCUIScreen.main, "after-the-held-finger-lifted-off-the-canvas")
        assertNothingElseHappened("the canvas")
        undo()

        try drag(holding: onTheButton)
        attachScreenshot(XCUIScreen.main, "after-the-held-finger-lifted-off-a-toolbar-button")
        assertNothingElseHappened("a toolbar button")
        undo()

        // The controls: with no drag under way each of those is the tap it always was.
        window.coordinate(withNormalizedOffset: normalized(onTheCanvas)).tap()
        XCTAssertTrue(noSurface.waitForExistence(timeout: 3),
                      "PREMISE: a finger tapped on the canvas with nothing held is told the layer has no drawing surface")
        window.coordinate(withNormalizedOffset: normalized(onTheButton)).tap()
        XCTAssertTrue(layerPanel.waitForExistence(timeout: 3),
                      "PREMISE: a finger tapped on the layers button with nothing held opens the layer panel")
        window.coordinate(withNormalizedOffset: normalized(onTheButton)).tap()
        window.coordinate(withNormalizedOffset: normalized(onTheRow)).tap()
        XCTAssertNotEqual(readFrameLabel(app)?.current, playhead,
                          "PREMISE: a finger tapped on that row with nothing held moves the playhead")
    }

    /// **A finger drag on empty band scrolls the timeline; one that starts on a node moves it and the
    /// timeline stands still; a tap on empty band still adds a key** — TODO (167). In pencil-only mode,
    /// which is where a finger has nothing to do on empty band but scroll.
    func testAFingerDragOnEmptyBandScrollsTheTimelineAndOneOnANodeMovesIt() throws {
        let app = XCUIApplication()
        // `AppSettings`' key for `pencilOnlyDrawing`. As an argument it sets the preference for this
        // process alone — the stored value is never written, so no later test inherits it.
        app.launchArguments += ["-paintapp.pencilOnlyDrawing", "YES"]
        XCTAssertTrue(launchIntoEditor(app))
        let authored = try authorAnAnimatedBrightnessCurve(app, from: 0, to: 6)

        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        let start = "\(brightnessID):0,6"
        XCTAssertEqual(band.value as? String, start, "PREMISE: the band draws the curve just authored")
        let block = app.otherElements["timeline.cel.1.0"]
        let ppf = TimelineKeyMarkers.basePixelsPerFrame
        let height = band.frame.height
        let origin = band.coordinate(withNormalizedOffset: .zero)
        func inBand(frame: CGFloat, y: CGFloat) -> XCUICoordinate {
            origin.withOffset(CGVector(dx: frame * ppf, dy: y))
        }

        // 1. A tap on empty band still adds a key to the curve it aimed at. The point is two frames in
        // and level with the first key, near the line and clear of both nodes.
        inBand(frame: 2, y: TimelineGraphBand.y(ofValue: authored.start, in: 0...2, bandHeight: height)).tap()
        waitForBand(band, "\(brightnessID):0,2,6", "a finger tap on empty band in pencil-only mode adds a key")
        app.buttons["sideToolbar.undoButton"].tap()
        waitForBand(band, start, "…and is one press of Undo")

        // 2. A finger dragged left across empty band scrolls the timeline with it.
        let blockBefore = block.frame.minX
        let from = inBand(frame: 14, y: height / 2)
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: -150, dy: 0)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        let scrolled = blockBefore - block.frame.minX
        XCTAssertGreaterThan(scrolled, 100,
                             "a finger drag on empty band scrolls the timeline (it moved \(scrolled) pt)")
        XCTAssertEqual(band.value as? String, start, "…and touched no key")
        XCTAssertEqual(band.label, TimelineGraphBand.encodeGesture(focus: nil, readout: nil),
                       "…nor drew a rubber band")
        attachScreenshot(XCUIScreen.main, "after-the-finger-scrolled-the-band")

        // 3. A drag that starts on a node moves it, and the timeline does not scroll.
        let resting = block.frame.minX
        // `origin` resolves the band where it is now, scrolled or not.
        let node = inBand(frame: 6, y: TimelineGraphBand.y(ofValue: authored.end, in: 0...2, bandHeight: height))
        node.press(forDuration: 0.2, thenDragTo: node.withOffset(CGVector(dx: ppf * 2, dy: 0)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        waitForBand(band, "\(brightnessID):0,8", "a finger drag that starts on a node moves it")
        XCTAssertEqual(block.frame.minX, resting, accuracy: 1,
                       "…and the timeline stood still under it")
        attachScreenshot(XCUIScreen.main, "after-the-node-drag-on-the-scrolled-band")
    }
}

/// **The fixture both graph-editor classes share**, on `PaintUITestCase` rather than on either of
/// them because the split of 2026-08-30 left it needed on both sides — a layout test authors a curve
/// for the band to draw and a gesture test authors one to edit. `fileprivate`, so it stays this
/// file's business and does not become a third thing to keep in step.
private extension PaintUITestCase {

    /// The two values `authorAnAnimatedBrightnessCurve` left on the track.
    struct AuthoredCurve {
        /// The grade's stored default, keyed onto the earlier mark by the seed arm.
        let start: Double
        /// What the slider drag left, keyed onto the later one.
        let end: Double
    }

    /// **A layer with one genuinely animated effect channel, authored the only way the app can author
    /// one: two keyframe marks and one slider drag.**
    ///
    /// This is the `.seedAndKey` arm of `KeyframeControl.write` — marks at both frames, the playhead
    /// on the later one, and a channel with no curve yet — so one drag puts the *old* value on the
    /// mark below and the new one under the finger, which is two keys of different values and
    /// therefore an animation by `AnimationCurve.isAnimated`, the predicate the band's channel list
    /// uses. There is no shorter route: the graph editor needs a curve to edit and cannot be the thing
    /// that creates the first one.
    ///
    /// - Returns: the two values the two keys hold, read off the slider rather than assumed, so a
    ///   test can compute where on the band each of them is drawn.
    func authorAnAnimatedBrightnessCurve(_ app: XCUIApplication,
                                         from: Int, to: Int) throws -> AuthoredCurve {
        openLayerPanel(app)
        addEffectLayerFromAddMenu(app)
        // The helper leaves the layer's options open inside the rail, and the rail covers the
        // timeline — so the panel is toggled shut before any of the taps below.
        app.buttons["toolbar.layersButton"].tap()

        let block = app.otherElements["timeline.cel.1.0"]
        XCTAssertTrue(block.waitForExistence(timeout: 5), "The effect layer should have a track")
        let cel = try XCTUnwrap(readCel(app, layerIndex: 1, celIndex: 0))
        func mark(_ frame: Int) { addKeysMark(app, on: block, ofLength: cel.length, atFrame: frame) }
        mark(from)
        mark(to)
        XCTAssertEqual(app.otherElements["timeline.keyMarkers.1"].value as? String,
                       "\(from)p|\(to)p",
                       "PREMISE: two primed frames carrying no channel, which is what puts the next slider edit in seedAndKey")

        // The effect layer is current, so its bar has been up since the grade was picked: the rail
        // is shut and there is nothing to reopen.
        let slider = app.sliders["effectSettings.brightness"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        let before = try XCTUnwrap(Double(try XCTUnwrap(slider.value as? String)))
        // Far from the middle, so the new value cannot land on the old one and leave a flat curve —
        // which `AnimationCurve.isAnimated` would refuse to call an animation and the band would not
        // draw at all.
        slider.adjust(toNormalizedSliderPosition: 0.9)
        let after = try XCTUnwrap(Double(try XCTUnwrap(slider.value as? String)))
        XCTAssertNotEqual(after, before, accuracy: 0.05,
                          "The slider did not move, so no key was written")

        return AuthoredCurve(start: before, end: after)
    }
}
