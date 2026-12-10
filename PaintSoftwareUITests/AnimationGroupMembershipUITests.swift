import XCTest

/// **Two animated groups made from nothing, and a drawing moved from one to the other** — TODO (21)'s
/// membership editing, driven the way the artist drives it.
///
/// `AnimationGroupMembershipLogicTests` owns the arithmetic: that the compensation is
/// `G_old(F) · G_new(F)⁻¹`, that the union does not move, that the undo step is one. Three things it
/// cannot say, and all three are what this file is for:
///
///  * that the control is **reachable from a cold start** — a new document, two groups made by
///    drawing and moving, and then an edit that needs nothing the artist cannot get to. The model
///    tests begin by constructing two animated groups in a fixture, which is precisely the shape that
///    let three unusable features ship in one pass;
///  * that the readout **resolves** rather than echoing. It is read as a *value* here, so a control
///    that had stopped asking the model would go red — where an `exists` assertion on a chip would
///    stay green against a feature deleted underneath it;
///  * that the change is **on the canvas**. The whole design is that nothing moves at the frame the
///    artist is standing on, so "it is where it was" and "it goes somewhere else now" are two
///    screenshots of the same document at two frames, and no model assertion can take them.
///
/// ## The two operands, and why there are four screenshots
///
/// The drawing's **inked bounding box**, in paper coordinates, read at the **mid** frame and at the
/// **far** frame, **before** the edit and **after** it. Mid-before against mid-after must be equal —
/// that is the owner's ruling. Far-before against far-after must differ — without it this test would
/// pass against an implementation that did nothing, which is the failure mode the whole file is
/// guarding.
///
/// The two groups move on **different axes** (Group 1 to the right, Group 2 downward) so that
/// far-after differs from far-before in *both* coordinates and in opposite senses: the drawing has
/// stopped travelling sideways and started travelling down. No arithmetic slip turns one into the
/// other.
///
/// A small class on purpose — CLAUDE.md's cost model distributes per test *class*, and the file is
/// named for the class so a triage selector built from either name resolves. Its second test reuses the
/// first one's fixture for the channel list's rename menu.
final class AnimationGroupMembershipUITests: PaintUITestCase {

    // MARK: - Reading the canvas

    /// **The inked bounding box inside `window`, in paper fractions** — the one geometry this file
    /// measures, and the operand every assertion below compares.
    ///
    /// A box rather than per-row extents (`AnimatedDistortUITests.inkedRows`' shape) because the thing
    /// being measured here is *where the drawing is*, not what shape it is: the mark is a fat diagonal
    /// bar and a pose translation moves its whole box.
    ///
    /// Nil when the window holds no ink, which is always a fixture failure and never a behaviour, so
    /// every caller unwraps it with a sentence.
    private func inkBox(_ probe: (Double, Double) -> Bool, _ paper: CGRect, _ window: CGRect)
        -> CGRect? {
        let steps = 180
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for iy in 0...steps {
            let py = Double(window.minY) + Double(window.height) * Double(iy) / Double(steps)
            for ix in 0...steps {
                let px = Double(window.minX) + Double(window.width) * Double(ix) / Double(steps)
                let host = onHost(paper, px, py)
                guard probe(host.dx, host.dy) else { continue }
                minX = min(minX, px); maxX = max(maxX, px)
                minY = min(minY, py); maxY = max(maxY, py)
            }
        }
        guard minX.isFinite, maxX >= minX else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The window D1 lives in at every point in this test, and D2 never enters — see the class doc.
    /// D2 sits at paper x 0.62…0.74 throughout and only ever moves downward, so a window stopping at
    /// 0.56 holds exactly one drawing however the edit goes.
    // From paper row 0.09: on a landscape iPad the paper reaches under the top toolbar (to ~0.075), whose black reads as ink.
    private var windowAroundD1: CGRect { CGRect(x: 0.03, y: 0.09, width: 0.53, height: 0.41) }

    // MARK: - Driving the app

    /// Moves the playhead by tapping the cel block, and raises its menu with a second tap —
    /// `AnimatedDistortUITests.markKeyframe` verbatim.
    private func markKeyframe(_ app: XCUIApplication, onCelAt dx: Double) {
        let cel = app.otherElements["timeline.cel.0.0"]
        XCTAssertTrue(cel.waitForExistence(timeout: 5), "no cel block to mark a keyframe on")
        let target = cel.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5))
        target.tap()
        target.tap()
        let add = app.buttons["timeline.menu.Add Keys"]
        XCTAssertTrue(add.waitForExistence(timeout: 5),
                      "the second tap on the cel block raises its menu, which offers Add Keys")
        add.tap()
    }

    private func scrub(_ app: XCUIApplication, toCelFraction dx: Double) {
        let cel = app.otherElements["timeline.cel.0.0"]
        XCTAssertTrue(cel.waitForExistence(timeout: 5), "no cel block to scrub along")
        cel.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).tap()
    }

    /// Engages the Select tool in rectangle mode and drags one loop.
    ///
    /// **The toolbar button is a *toggle*** (`TopToolbar`'s `toggle(.select)`), and a committed Move
    /// leaves the Select panel standing — so tapping it unconditionally closes the panel on every call
    /// after the first. That cost one run: the second selection failed to find Rectangle on a panel
    /// this helper had just put away. Asking whether the panel is already up is the whole fix, and it
    /// is what makes this safe to call four times.
    ///
    /// **The loop's start is checked against the top bar** (`assertBelowTheToolbar`): a start under it
    /// makes no selection at all, and the Move after it lifts the whole cel instead.
    private func selectRectangle(_ app: XCUIApplication, _ paper: CGRect,
                                 from: (Double, Double), to: (Double, Double)) {
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        if !rectangle.exists { app.buttons["toolbar.selectButton"].tap() }
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5), "the Select panel offers Rectangle")
        rectangle.tap()
        let start = onHost(paper, from.0, from.1)
        assertBelowTheToolbar(app, app.otherElements["canvas.host"], dy: Double(start.dy),
                              "the selection loop's start (paper row \(from.1))")
        dragOnCanvas(app, from: start, to: onHost(paper, to.0, to.1))
        let selected = expectation(for: NSPredicate(format: "isEnabled == true"),
                                   evaluatedWith: app.buttons["selectPanel.deselectButton"])
        wait(for: [selected], timeout: 5)
    }

    /// **The two fat marks the fixtures draw**, on the default vector layer so they lift as geometry
    /// and so each Move box is big enough to drag by its middle. D1 on the left is the drawing that
    /// changes group; D2 on the right exists only to carry the second group.
    ///
    /// **Every row is below the top bar and above the timeline on the owner's 810 pt iPad**, where the
    /// paper's top 7% is under the bar and everything below 52% is under the timeline: a mark or a
    /// loop at a row that clears both only on the 13-inch simulator is a mark the test cannot reach.
    private func drawTheTwoMarks(_ app: XCUIApplication, _ paper: CGRect) {
        setBrushSize(app, normalized: 0.75)
        dragOnCanvas(app, from: onHost(paper, 0.14, 0.16), to: onHost(paper, 0.26, 0.28))
        dragOnCanvas(app, from: onHost(paper, 0.62, 0.16), to: onHost(paper, 0.74, 0.28))
    }

    /// The loop that lifts D1 alone at the rest pose, and the one that lifts D2 alone.
    private let loopAroundD1 = (from: (0.08, 0.10), to: (0.32, 0.34))
    private let loopAroundD2 = (from: (0.56, 0.10), to: (0.80, 0.34))

    /// Lifts whatever is selected, drags it, and puts it down. The drag starts at the box's middle,
    /// which is why the marks below are fat diagonal bars rather than thin lines: every point of a
    /// box around a hairline is inside a grip's 22 pt reach
    /// (`ObjectTransformOverlayView.handleScreenReach`), so a thin mark's "translate" is a resize.
    private func moveSelection(_ app: XCUIApplication, _ paper: CGRect,
                               from: (Double, Double), by: (Double, Double)) {
        app.buttons["toolbar.moveButton"].tap()
        let done = app.buttons["moveBar.doneButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Move raised no box over the selection")
        dragOnCanvas(app, from: onHost(paper, from.0, from.1),
                     to: onHost(paper, from.0 + by.0, from.1 + by.1))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "Done must put the box down")
    }

    /// Puts every bottom-docked panel and every banner away, so a screenshot of `canvas.host` holds
    /// the drawing and nothing else.
    ///
    /// **This is not tidiness.** `XCUIElement.screenshot()` captures the screen region the element
    /// occupies, overlays included — so the Select panel's card, the selection's own outline and the
    /// notice pill all read as dark pixels to an ink probe, and the notice sits exactly over the top
    /// of the window this file measures.
    private func clearTheCanvasOfChrome(_ app: XCUIApplication) {
        if app.buttons["selectPanel.deselectButton"].exists {
            app.buttons["selectPanel.deselectButton"].tap()
        }
        let notice = app.staticTexts["canvasNotice"]
        if notice.exists {
            notice.tap()
            XCTAssertTrue(notice.waitForNonExistence(timeout: 5),
                          "the notice pill dismisses on tap, and it sits over the measured window")
        }
        // **The Select button again rather than the brush's**, because the brush's taps open a panel
        // of their own (`TopToolbar.selectBrushToolAndTogglePanel`) and this is trying to get *every*
        // card off the canvas. `toggle(.select)` on an open panel closes it.
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        if rectangle.exists { app.buttons["toolbar.selectButton"].tap() }
        XCTAssertTrue(rectangle.waitForNonExistence(timeout: 5),
                      "the Select panel has to come down — its card overlaps the measured window")
    }

    // MARK: - The whole journey

    /// **New document → two animated groups → a drawing moved between them → it is where it was, and
    /// it goes somewhere else now.**
    ///
    /// Every step is a gesture an artist makes, and the one thing the test knows that they would not
    /// is the accessibility identifier of each control.
    func testADrawingMovedBetweenTwoAnimatedGroupsStaysPutHereAndFollowsTheNewGroupThere() throws {
        let app = XCUIApplication()
        // The banner is read twice below and `CanvasNotice.duration` is 2.6 s, which is a race no
        // `waitForExistence` can win on a loaded machine — `UITestSeeds.noticeDurationOverride`
        // carries the measurement. Simulator-only, nil in any shipped build.
        app.launchArguments += ["-uiTestNoticeSeconds", "120"]
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)

        // **Two fat diagonal bars on the default vector layer**, so they lift as geometry rather than
        // as pixels and so each Move box is big enough to drag by its middle. D1 on the left is the
        // drawing that changes group; D2 on the right exists only to carry the second group, and it is
        // parked outside the measured window for the whole test.
        drawTheTwoMarks(app, paper)
        let drawn = try settledProbe(canvas, window: paper, timeout: 8)
        let rest = try XCTUnwrap(inkBox(drawn, paper, windowAroundD1),
                                 "setup: D1 is on the paper inside the measured window")
        attachScreenshot(canvas, "1-two-marks-drawn-at-frame-0")
        XCTAssertGreaterThan(rest.width, 0.05,
                             String(format: "setup: D1 is a real mark and not a dot — %.3f wide",
                                    rest.width))

        // Keyframe A: a bare mark at the first frame — KEYFRAMES §2.26's first step.
        markKeyframe(app, onCelAt: 0.04)
        XCTAssertTrue(app.otherElements["timeline.keyMarkers.0"].waitForExistence(timeout: 5),
                      "the mark is on the timeline where the artist can see it")

        // At the far end of the block, move each mark. Each Move mints a group of its own and parks a
        // held baseline (§2.27), which the second mark commits.
        scrub(app, toCelFraction: 0.95)
        selectRectangle(app, paper, from: loopAroundD1.from, to: loopAroundD1.to)
        moveSelection(app, paper, from: (0.20, 0.22), by: (0.25, 0))
        selectRectangle(app, paper, from: loopAroundD2.from, to: loopAroundD2.to)
        moveSelection(app, paper, from: (0.68, 0.22), by: (0, 0.25))

        // Keyframe B: the second mark commits both held poses and makes both pairs animations.
        markKeyframe(app, onCelAt: 0.95)

        // **The far frame before the edit.** D1 has travelled to the right and not downward.
        clearTheCanvasOfChrome(app)
        let farBefore = try XCTUnwrap(inkBox(try settledProbe(canvas, window: paper, timeout: 8), paper, windowAroundD1),
                                      "D1 is still inside the measured window at the far frame")
        attachScreenshot(canvas, "2-far-frame-before-the-edit")
        XCTAssertGreaterThan(farBefore.minX, rest.minX + 0.04, String(format: """
            setup: Group 1 carries D1 to the right by the far frame — rest x %.3f, far x %.3f. \
            Without travel here there is no animation for the edit to change.
            """, rest.minX, farBefore.minX))
        XCTAssertEqual(farBefore.minY, rest.minY, accuracy: 0.03, String(format:
            "setup: and it does not travel downward — rest y %.3f, far y %.3f",
            rest.minY, farBefore.minY))

        // **The mid frame before the edit** — an in-between, halfway along both channels.
        scrub(app, toCelFraction: 0.5)
        let midBefore = try XCTUnwrap(inkBox(try settledProbe(canvas, window: paper, timeout: 8), paper, windowAroundD1),
                                      "D1 is inside the measured window at the mid frame")
        attachScreenshot(canvas, "3-mid-frame-before-the-edit")
        XCTAssertGreaterThan(midBefore.minX, rest.minX + 0.01, String(format: """
            setup: the mid frame is genuinely in between — rest x %.3f, mid x %.3f, far x %.3f
            """, rest.minX, midBefore.minX, farBefore.minX))
        XCTAssertLessThan(midBefore.minX, farBefore.minX - 0.01,
                          "setup: …and it is not simply showing the far key's pose")

        // **The edit.** Lasso D1 where it *looks* on this frame — LASSO_MOVE §5.27 — and send it to
        // the other group.
        selectRectangle(app, paper,
                        from: (midBefore.minX - 0.05, midBefore.minY - 0.03),
                        to: (midBefore.maxX + 0.05, midBefore.maxY + 0.05))
        // **The band is up only while the graph editor is** — TODO (59), the owner: *"the animation
        // group section only really needs to be up when in graph editor."* So this is the artist's
        // own route to it, and asserting its absence first is what keeps that a fact rather than an
        // assumption about a control that happened to be on screen.
        let readout = app.staticTexts["selectPanel.animationGroupReadout"]
        XCTAssertFalse(readout.exists, "the band should not be up with the graph editor closed")
        app.buttons["timeline.graphEditorButton"].tap()
        XCTAssertTrue(readout.waitForExistence(timeout: 5),
                      "the Select panel has an Animation Group band once the graph editor is open")
        XCTAssertEqual(readout.value as? String, "Group 1", """
            The readout must resolve what the loop caught, not echo a placeholder — it read \
            "\(readout.value as? String ?? "nil")". The loop is around D1 where the first Move's \
            group is showing it.
            """)

        let secondGroup = app.buttons["selectPanel.animationGroup.1"]
        XCTAssertTrue(secondGroup.waitForExistence(timeout: 5),
                      "the second group the two Moves minted is offered as a destination")
        // The whole screen rather than the canvas: this is the one attachment that shows the control
        // itself, which is what a reviewer asking "where does an artist find this" wants to see.
        attachScreenshot(app, "3b-the-animation-group-band-with-the-loop-around-D1")
        secondGroup.tap()

        let banner = app.staticTexts["canvasNotice"]
        XCTAssertTrue(banner.waitForExistence(timeout: 5), """
            An edit whose whole visible effect is that nothing moved has to say what it did, or it \
            is indistinguishable from a control that does not work.
            """)
        XCTAssertEqual(banner.value as? String, "animationGroupMoved",
                       "…and it says a move between two groups rather than a join or a refusal")
        XCTAssertEqual(readout.value as? String, "Group 2", """
            …and the readout follows the edit rather than a stale memo — it read \
            "\(readout.value as? String ?? "nil")".
            """)

        // **(1) The ruling: the same frame, and D1 has not moved.**
        clearTheCanvasOfChrome(app)
        let midAfter = try XCTUnwrap(inkBox(try settledProbe(canvas, window: paper, timeout: 8), paper, windowAroundD1),
                                     "D1 is still inside the measured window after the edit")
        attachScreenshot(canvas, "4-mid-frame-after-the-edit")
        XCTAssertEqual(midAfter.minX, midBefore.minX, accuracy: 0.025, String(format: """
            D1 moved on the frame the artist is standing on — x was %.3f and is %.3f. \
            Changing animation group must preserve where the drawing looks here.
            """, midBefore.minX, midAfter.minX))
        XCTAssertEqual(midAfter.minY, midBefore.minY, accuracy: 0.025, String(format:
            "…and in y: was %.3f, is %.3f", midBefore.minY, midAfter.minY))

        // **(2) …and it follows the other group now.** Without this the test would pass against an
        // implementation that did nothing at all.
        scrub(app, toCelFraction: 0.95)
        let farAfter = try XCTUnwrap(inkBox(try settledProbe(canvas, window: paper, timeout: 8), paper, windowAroundD1),
                                     "D1 is still inside the measured window at the far frame")
        attachScreenshot(canvas, "5-far-frame-after-the-edit")
        XCTAssertGreaterThan(farAfter.minY, farBefore.minY + 0.03, String(format: """
            D1 does not travel downward at the far frame, so it is not following the group it was \
            moved into — y was %.3f before the edit and is %.3f after.
            """, farBefore.minY, farAfter.minY))
        XCTAssertLessThan(farAfter.minX, farBefore.minX - 0.03, String(format: """
            D1 is still travelling to the right at the far frame, so it is still following the group \
            it left — x was %.3f before the edit and is %.3f after.
            """, farBefore.minX, farAfter.minX))
    }

    /// Cold public route: make real text, animate that subset, select it where it is drawn, edit,
    /// then scrub back. The group readout and screenshot ink must both survive the edit.
    func testEditingGroupedTextKeepsItsDrawnPositionAndAnimationMembership() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 512, height: 512),
                                      orientationBeforeCreatingCanvas: .landscapeLeft))
        closeLayerRail(app)
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        _ = writeWords("Group", app, canvas)
        app.buttons["toolbar.brushButton"].tap()
        XCTAssertTrue(waitForTextState(app, "none"))
        waitForTheKeyboardToLeave(app)
        let paper = paperRect(in: canvas)
        // The bystander makes the text a subset, so Move mints an animation group, not a cel move.
        setBrushSize(app, normalized: 0.35)
        dragOnCanvas(app, from: onHost(paper, 0.10, 0.18), to: onHost(paper, 0.17, 0.26))
        let textWindow = CGRect(x: 0.27, y: 0.08, width: 0.71, height: 0.40)
        let rest = try XCTUnwrap(inkBox(try settledProbe(canvas, timeout: 8), paper, textWindow),
                                 "PREMISE: real text is drawn clear of the bystander")
        let bystanderWindow = CGRect(x: 0.03, y: 0.10, width: 0.23, height: 0.25)
        let bystander = try XCTUnwrap(inkBox(try settledProbe(canvas, timeout: 8), paper, bystanderWindow),
                                     "PREMISE: independent ungrouped ink is drawn beside the label")
        XCTAssertGreaterThan(rest.width, 0.12, "the text box is wide enough to translate between its grips")
        XCTAssertGreaterThan(rest.height * paper.height * canvas.frame.height, 50, "the box also clears the top/bottom grips")
        attachScreenshot(canvas, "grouped-text-1-original-at-rest")
        markKeyframe(app, onCelAt: 0.04)
        scrub(app, toCelFraction: 0.95)
        selectRectangle(app, paper, from: (rest.minX - 0.04, rest.minY - 0.035),
                        to: (rest.maxX + 0.04, rest.maxY + 0.04))
        moveSelection(app, paper, from: (rest.midX, rest.midY), by: (-0.22, 0))
        markKeyframe(app, onCelAt: 0.95)
        clearTheCanvasOfChrome(app)
        let farBefore = try XCTUnwrap(inkBox(try settledProbe(canvas, timeout: 8), paper, textWindow))
        XCTAssertLessThan(farBefore.minX, rest.minX - 0.10, "PREMISE: the group visibly carries the label")
        let bystanderAtFar = try XCTUnwrap(inkBox(try settledProbe(canvas, timeout: 8), paper, bystanderWindow))
        XCTAssertEqual(bystanderAtFar.minX, bystander.minX, accuracy: 0.025, "PREMISE: the partial Move leaves the ungrouped bystander in place")
        XCTAssertEqual(bystanderAtFar.minY, bystander.minY, accuracy: 0.025, "PREMISE: this is a group Move, not a whole-cel movement")
        attachScreenshot(canvas, "grouped-text-2-created-group-at-far-key")
        // The first group Move leaves its current geometry baked and its current key identity.
        // Edit at the other key, where the group must carry this independent drawn expectation.
        scrub(app, toCelFraction: 0.04)
        XCTAssertEqual(readFrameLabel(app)?.current, 1, "PREMISE: the nonidentity Edit frame is the first frame")
        let editBefore = try XCTUnwrap(inkBox(try settledProbe(canvas, timeout: 8), paper, textWindow))
        XCTAssertGreaterThan(editBefore.minX, farBefore.minX + 0.10,
                             "PREMISE: Edit is reached where the group carries the label away from its stored far-key geometry")
        let beforeEditHost = canvas.frame
        let beforeEditViewport = readTransform(app).split(separator: ",").compactMap { Double($0) }.filter(\.isFinite)
        XCTAssertEqual(beforeEditViewport.count, 4, "PREMISE: the pre-edit viewport exposes four finite values")
        guard beforeEditViewport.count == 4 else { return }
        let drawnBeforeEdit = CGRect(
            x: beforeEditHost.minX + (paper.minX + editBefore.minX * paper.width) * beforeEditHost.width,
            y: beforeEditHost.minY + (paper.minY + editBefore.minY * paper.height) * beforeEditHost.height,
            width: editBefore.width * paper.width * beforeEditHost.width,
            height: editBefore.height * paper.height * beforeEditHost.height)
        attachScreenshot(canvas, "grouped-text-3-nonidentity-group-before-edit")
        selectRectangle(app, paper, from: (editBefore.minX - 0.04, editBefore.minY - 0.035),
                        to: (editBefore.maxX + 0.04, editBefore.maxY + 0.04))
        app.buttons["timeline.graphEditorButton"].tap()
        let readout = app.staticTexts["selectPanel.animationGroupReadout"]
        XCTAssertTrue(readout.waitForExistence(timeout: 5))
        XCTAssertEqual(readout.value as? String, "Group 1")
        let edit = app.buttons["selectPanel.editTextButton"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertEqual(readFrameLabel(app)?.current, 1, "PREMISE: Edit Text opens at that same nonidentity group frame")
        edit.tap()
        XCTAssertTrue(waitForTextState(app, "box", "editing"))
        let values = readField(app, "textbox:").split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(values.count, 4, "the actual overlay exposes its drawn box")
        guard values.count == 4 else { return }
        let host = canvas.frame
        let editingViewport = readTransform(app).split(separator: ",").compactMap { Double($0) }.filter(\.isFinite)
        XCTAssertEqual(editingViewport.count, 4, "PREMISE: the editing viewport exposes four finite values")
        guard editingViewport.count == 4 else { return }
        XCTAssertEqual(editingViewport[0], beforeEditViewport[0], "The Text follow pans without changing scale")
        XCTAssertEqual(editingViewport[1], beforeEditViewport[1], "The Text follow pans without changing rotation")
        XCTAssertEqual(host, beforeEditHost, "The Text panel leaves the canvas host in place")
        let overlay = CGRect(x: host.minX + CGFloat(values[0]) * host.width, y: host.minY + CGFloat(values[1]) * host.height,
                             width: CGFloat(values[2]) * host.width, height: CGFloat(values[3]) * host.height)
        // The Text panel can pan the whole canvas clear of itself. Move the independently captured
        // pre-edit ink by that global pan; the current box and its own glyphs are not the expectation.
        let drawn = drawnBeforeEdit.offsetBy(dx: CGFloat(editingViewport[2] - beforeEditViewport[2]),
                                             dy: CGFloat(editingViewport[3] - beforeEditViewport[3]))
        attachScreenshot(XCUIScreen.main, "grouped-text-4-editor-over-the-drawn-label")
        XCTAssertTrue(overlay.insetBy(dx: -3, dy: -3).contains(drawn),
                      "Edit Text's box covers the label where the group draws it, not at rest")
        let caret = CGPoint(x: overlay.maxX - 0.12 * overlay.width, y: overlay.midY)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: caret.x, dy: caret.y)).tap()
        typeIntoTextBox("o", app, at: caret)
        app.buttons["toolbar.brushButton"].tap()
        XCTAssertTrue(waitForTextState(app, "none"))
        waitForTheKeyboardToLeave(app)
        let editedAtEdit = try XCTUnwrap(inkBox(try settledProbe(canvas, timeout: 8), paper, textWindow))
        XCTAssertEqual(editedAtEdit.minX, editBefore.minX, accuracy: 0.025, "typing keeps the label's shown anchor")
        XCTAssertGreaterThan(editedAtEdit.width, editBefore.width + 0.005, "the inserted letter is visibly drawn")
        attachScreenshot(canvas, "grouped-text-5-edited-label-still-in-place")
        selectRectangle(app, paper, from: (editedAtEdit.minX - 0.04, editedAtEdit.minY - 0.035),
                        to: (editedAtEdit.maxX + 0.04, editedAtEdit.maxY + 0.04))
        XCTAssertTrue(readout.waitForExistence(timeout: 5))
        XCTAssertEqual(readout.value as? String, "Group 1", "editing words preserves the existing group")
        clearTheCanvasOfChrome(app)
        scrub(app, toCelFraction: 0.95)
        let atOtherFrame = try XCTUnwrap(inkBox(try settledProbe(canvas, timeout: 8), paper, textWindow))
        XCTAssertLessThan(atOtherFrame.minX, editedAtEdit.minX - 0.10, "the edited label still follows its animated group")
        XCTAssertEqual(atOtherFrame.width, editedAtEdit.width, accuracy: 0.025, "scrubbing carries the edited letters intact")
        attachScreenshot(canvas, "grouped-text-6-edited-label-follows-the-other-key")
    }

    // MARK: - The channel list's rename menu

    /// A brand-new document taken to the graph editor's channel list with one animation group in it: two
    /// marks, a keyframe, a Move of the first mark alone (a Move that carried every drawing on the cel would
    /// be the whole cel's own Move, which is no group), a second keyframe, and the list opened. Answers the
    /// group's header row and its id. `withTheSelectPanelUp` leaves the Select panel standing under the
    /// list — the artist's own state when they are about to move a drawing into a group.
    private func openTheChannelListOnAMintedGroup(_ app: XCUIApplication, withTheSelectPanelUp: Bool = false)
        -> (header: XCUIElement, groupID: String) {
        XCTAssertTrue(launchIntoEditor(app), "setup: a brand-new document")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)

        drawTheTwoMarks(app, paper)
        markKeyframe(app, onCelAt: 0.04)
        scrub(app, toCelFraction: 0.95)
        selectRectangle(app, paper, from: loopAroundD1.from, to: loopAroundD1.to)
        moveSelection(app, paper, from: (0.20, 0.22), by: (0.25, 0))
        markKeyframe(app, onCelAt: 0.95)
        clearTheCanvasOfChrome(app)
        if withTheSelectPanelUp {
            app.buttons["toolbar.selectButton"].tap()
            XCTAssertTrue(app.buttons["selectPanel.mode.rectangle"].waitForExistence(timeout: 5),
                          "setup: the Select panel is up")
        }

        app.buttons["timeline.graphEditorButton"].tap()
        let channels = app.buttons["timeline.graphChannelsButton"]
        XCTAssertTrue(channels.waitForExistence(timeout: 5), "PREMISE: the graph band is open")
        channels.tap()
        // The list opens with the whole cel's own Move, which is no animation group and has no menu;
        // the group the Move minted is the one named "Group 1".
        let header = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'timeline.graphChannels.reveal.' AND label CONTAINS 'Group 1'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5), "PREMISE: the Move minted Group 1, and the list names it")
        let groupID = header.identifier.replacingOccurrences(of: "timeline.graphChannels.reveal.", with: "")
        return (header, groupID)
    }

    /// **Pressing and holding a group in the graph editor's channel list raises Rename Group**, and the
    /// menu is the app's own, hung off a row of a list that is itself a menu.
    ///
    /// The group exists only because a Move on vector ink minted it, so the fixture is the first half
    /// of the journey above — two marks, a keyframe, a Move, a second keyframe — and the rest is the
    /// channel list. A touch on the list's own fold chevron then closes the rename menu **and folds the
    /// group** while the list stays up: the nesting rule (`Placement.parent`) and "still acts" in one
    /// touch, since the chevron is outside the menu and inside the list.
    func testPressingAndHoldingAGroupInTheChannelListRenamesItAndATouchInTheListClosesTheMenu() throws {
        let app = XCUIApplication()
        let (header, groupID) = openTheChannelListOnAMintedGroup(app)
        header.press(forDuration: 1.0)
        let menu = canvasMenu(app, "graphGroupMenu")
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "pressing and holding the group raises the app's own menu")
        XCTAssertTrue(app.descendants(matching: .any)["timeline.anchoredMenu.graphChannelList"].exists,
                      "…over the channel list, which stays up")
        attachScreenshot(app, "graph-group-rename-menu")

        // A touch inside the list and outside the menu: the chevron.
        let fold = app.buttons["timeline.graphChannels.fold.\(groupID)"]
        XCTAssertEqual(fold.value as? String, "expanded", "PREMISE")
        fold.tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5), "a touch in the list closes the rename menu")
        XCTAssertEqual(fold.value as? String, "collapsed", "…and the touch still folded the group")
        XCTAssertTrue(header.exists, "…and the list it was raised from is still up")

        // And the menu does what it says.
        header.press(forDuration: 1.0)
        let rename = app.buttons["timeline.graphChannels.rename.\(groupID)"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "Rename Group is offered")
        rename.tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5), "picking the row closes the menu")
        // The name is edited where it is shown (`InlineNameField`): the header's name becomes a field with the
        // whole name selected, so typing replaces it.
        let field = app.textFields["timeline.graphChannels.nameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "…and the group's name is a field in its header")
        XCTAssertFalse(app.alerts.firstMatch.exists, "…with no alert")
        XCTAssertEqual(field.value as? String, "Group 1", "the field starts on the current name")
        attachScreenshot(app, "animation-group-being-renamed")
        field.typeText("Wing\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Return ended the edit")
        let renamedRow = app.descendants(matching: .any)["timeline.graphChannels.reveal.\(groupID)"]
        let renamed = expectation(for: NSPredicate(format: "label CONTAINS 'Wing'"), evaluatedWith: renamedRow)
        wait(for: [renamed], timeout: 5)
    }

    /// **The channel list is drawn over the Select panel, not under it.** The list hangs from the timeline's
    /// own bar and rises over the canvas, where the Select panel's card stands — and the Animation Group band
    /// that makes the two a pair (moving a drawing into a group) is in that card only while the graph editor
    /// is open. A card drawn after the timeline covered the list: its rows were on screen and a touch on
    /// them landed on the card's buttons.
    ///
    /// Read as **hittability** of the group's header row, the first thing the artist presses: the row can
    /// be seen, and be drawn, and still not be the thing a finger reaches. **This can go red only where the
    /// card reaches the row** — the owner's 9th-generation iPad, whose window is the narrower one; on the
    /// 13-inch simulator the card stops short of the row and the assertion cannot fail.
    ///
    /// What the artist does next: presses and holds the group, and Rename Group is offered.
    func testTheChannelListStandsAboveTheSelectPanelsCard() throws {
        let app = XCUIApplication()
        let (header, groupID) = openTheChannelListOnAMintedGroup(app, withTheSelectPanelUp: true)
        let card = app.descendants(matching: .any)["bottomDock.card"].firstMatch
        XCTAssertTrue(card.exists, "PREMISE: the Select panel's card is up")
        XCTAssertTrue(card.frame.intersects(header.frame),
                      "PREMISE: the group's row (\(header.frame)) is within the card's reach (\(card.frame))")
        attachScreenshot(app, "channel-list-over-the-select-panel")
        XCTAssertTrue(header.isHittable, "the group's row is under the Select panel's card: a touch on it lands on the card")
        header.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["timeline.graphChannels.rename.\(groupID)"].waitForExistence(timeout: 5),
                      "pressing and holding the group offers Rename Group")
    }

    /// **A group renamed in the channel list is brought above the keyboard, inside the list** — the list hangs
    /// over the timeline at the foot of the screen, which is where the keyboard is drawn, so a name typed there
    /// would be typed blind. In landscape, the owner's orientation, from the fixture above: press and hold the
    /// group, Rename Group. The list scrolls to the field and the screen does not move: the scene's name above
    /// and the canvas stand where they stood.
    ///
    /// What the artist does next: types the name where it is on screen, and Return shows it in the list.
    func testAGroupBeingRenamedStandsAboveTheKeyboardAndNothingElseMoves() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        let (header, groupID) = openTheChannelListOnAMintedGroup(app)
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height, "PREMISE: the app is in landscape (\(window))")
        let landmarks = ["timeline.projectNameField", "toolbar.brushButton", "canvas.host"]
        func frames() -> [CGRect] { landmarks.map { app.descendants(matching: .any)[$0].frame } }
        let before = frames()

        header.press(forDuration: 1.0)
        let rename = app.buttons["timeline.graphChannels.rename.\(groupID)"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "Rename Group is offered")
        rename.tap()
        let field = app.textFields["timeline.graphChannels.nameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the group's name is a field in its header")
        let keyboard = app.keyboards.firstMatch
        try XCTSkipUnless(keyboard.waitForExistence(timeout: 5),
                          "a hardware keyboard is connected to this simulator, so no software keyboard rises")
        Thread.sleep(forTimeInterval: 1.0)   // the keyboard settles and the list scrolls
        attachScreenshot(app, "animation-group-renamed-above-the-keyboard")
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY,
                                 "the name being typed (bottom \(field.frame.maxY)) is above the keyboard (top \(keyboard.frame.minY))")
        XCTAssertTrue(window.contains(field.frame), "…and on the screen (\(field.frame) in \(window))")
        XCTAssertEqual(frames(), before, "nothing on screen moved for the keyboard: the list scrolled, the screen did not")

        field.typeText("Wing\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Return ended the edit")
        let renamed = expectation(for: NSPredicate(format: "label CONTAINS 'Wing'"),
                                  evaluatedWith: app.descendants(matching: .any)["timeline.graphChannels.reveal.\(groupID)"])
        wait(for: [renamed], timeout: 5)
    }
}
