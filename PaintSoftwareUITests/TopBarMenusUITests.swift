import XCTest

/// Cold-start reachability for the top-bar reorganisation asks that are not `AddMenu`'s own
/// (TODO (102), (143) and the split half of TODO (104); `AddMenu`'s TODO (103) has its own class), and
/// for what the Select and Move menus those icons open no longer say (TODO (137)).
final class TopBarMenusUITests: PaintUITestCase {

    /// TODO (104) — the owner: *"Move resize canvas, canvas padding, bake percise strokes, fingers
    /// can paint, render resolution to it."* Five named entries, all reachable from a fresh document,
    /// via the new Settings icon rather than Actions.
    func testSettingsMenuListsItsFiveEntries() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        app.buttons["toolbar.settingsButton"].tap()
        let identifiers = ["settings.resizeCanvasRow", "settings.paddingSlider", "settings.bakePrecisionRow",
                          "settings.fingersCanPaintToggle", "settings.renderResolutionPicker"]
        for identifier in identifiers {
            XCTAssertTrue(app.descendants(matching: .any)[identifier].waitForExistence(timeout: 5),
                          "\(identifier) is in the Settings menu")
        }
        // The recorder section rode along too (CLAUDE.md's "and whatever else in Actions is a
        // setting, e.g. Record My Actions") — `FlightRecorderUITests` covers its own behaviour; this
        // just confirms it is still reachable from here.
        XCTAssertTrue(app.buttons["recorder.toggle"].waitForExistence(timeout: 5),
                      "Record My Actions is in the Settings menu")

        attachScreenshot(app, "settings-menu")
    }

    /// TODO (104) — the owner: *"In actions should be cut, copy, paste, flip horizontal, flip
    /// vertical, export in that order."* Exactly those six, in that order, and none of the rows that
    /// moved out to Settings or Add.
    func testActionsMenuListsExactlySixEntriesInOrder() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        app.buttons["toolbar.actionsButton"].tap()
        let identifiers = ["actions.cutRow", "actions.copyRow", "actions.pasteRow",
                          "actions.flipHorizontalRow", "actions.flipVerticalRow", "actions.exportRow"]
        for identifier in identifiers {
            XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 5), "\(identifier) is in the Actions menu")
        }
        let frames = identifiers.map { app.buttons[$0].frame }
        for i in 1..<frames.count {
            XCTAssertLessThan(frames[i - 1].minY, frames[i].minY,
                              "\(identifiers[i - 1]) must be above \(identifiers[i]); the ask was \"in that order\"")
        }

        // And nothing that moved out is still here.
        for identifier in ["settings.resizeCanvasRow", "settings.paddingSlider", "settings.bakePrecisionRow",
                           "settings.fingersCanPaintToggle", "settings.renderResolutionPicker",
                           "add.insertPhotoRow", "add.addTextRow", "add.rectangleRow"] {
            XCTAssertFalse(app.descendants(matching: .any)[identifier].exists,
                           "\(identifier) moved out of Actions and must not still be reachable there")
        }

        attachScreenshot(app, "actions-menu-six-rows")
    }

    func testActionsFlipHorizontalMirrorsEditableVectorInk() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        let original = onHost(paper, 0.34, 0.40)
        let mirrored = onHost(paper, 0.66, 0.40)
        assertAboveTheDock(app, canvas, dy: Double(original.dy), "Both Flip probes")
        placeFromTheAddMenu(app, row: "add.rectangleRow", primedName: "rectangle",
                            from: original, to: onHost(paper, 0.39, 0.45))
        XCTAssertTrue(waitUntil(canvas, original, isInk))
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: mirrored)))
        app.buttons["toolbar.actionsButton"].tap()
        tapWhenHittable(app.buttons["actions.flipHorizontalRow"], "Horizontal Flip")
        if app.buttons["actions.flipHorizontalRow"].exists { app.buttons["toolbar.actionsButton"].tap() }
        XCTAssertTrue(waitUntil(canvas, mirrored, isInk), "The vector rectangle moves to its reflected position")
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: original)), "The old position is cleared")
        attachScreenshot(XCUIScreen.main, "horizontal-flip-mirrored-vector")
    }

    /// TODO (143) — the owner: *"rearrange the icons into this order from left to right: gallery,
    /// settings, actions, add, select, move. Then in the middle top should be the canvas name (to the
    /// right of all those icons)."* (It sat at the top left under TODO (102), above the canvas rather
    /// than at the bottom of the animation bar.)
    ///
    /// **It is an `InlineNameField`, edited where it stands** — see `TopToolbar.sceneNameField`.
    /// `ProjectStorageUITests.testRetitlingAProjectInTheEditorRenamesItsTileAndItStillOpens` is the
    /// existing coverage that the rename itself still works end to end.
    ///
    /// Asserted as the frames' x order on one row, so it cannot be satisfied by a constant and reds
    /// the moment two icons trade places; the name is also measured against the window's own middle,
    /// because "in the middle" is a claim about where it is, not about what it follows.
    func testTheTopBarReadsGallerySettingsActionsAddSelectMoveThenTheSceneNameInTheMiddle() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let leadingIcons = ["toolbar.galleryButton", "toolbar.settingsButton", "toolbar.actionsButton",
                            "toolbar.addButton", "toolbar.selectButton", "toolbar.moveButton"]
        var previous: (identifier: String, frame: CGRect)?
        for identifier in leadingIcons {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(identifier) is not in the top bar")
            if let previous {
                XCTAssertGreaterThan(button.frame.minX, previous.frame.maxX,
                                     "\(identifier) must be right of \(previous.identifier); the ask was \"in this order\"")
            }
            previous = (identifier, button.frame)
        }

        let nameField = app.textFields["timeline.projectNameField"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), "the scene name is in the top bar")
        XCTAssertEqual(nameField.value as? String, "Untitled", "PREMISE: a fresh document is named Untitled")
        let move = app.buttons["toolbar.moveButton"].frame
        XCTAssertGreaterThan(nameField.frame.minX, move.maxX,
                             "the scene name must be right of all six icons, the last of which is Move")
        let brush = app.buttons["toolbar.brushButton"].frame
        XCTAssertLessThan(nameField.frame.maxX, brush.minX,
                          "the scene name sits between the leading icons and the tool icons")

        // The bar spans the canvas area — from where the left rail ends to the window's right edge —
        // so that is the middle it is measured against, not the window's.
        let barLeft = app.otherElements["canvas.host"].frame.minX
        let barMiddle = (barLeft + app.windows.firstMatch.frame.maxX) / 2
        XCTAssertEqual(nameField.frame.midX, barMiddle, accuracy: 2,
                       "the scene name is at the bar's middle, not just somewhere right of the icons")
        XCTAssertEqual(nameField.frame.midY, move.midY, accuracy: 8,
                       "the scene name is on the icons' own row")
        XCTAssertLessThan(nameField.frame.minY, 100,
                          "the scene name must be in the top bar, not down by the timeline")

        attachScreenshot(app, "top-bar-order")
    }

    /// TODO (137) — the owner: *"In the selection menu, remove "what the loop catches", and "draw a
    /// selection on the canvas with the mode above...". Same issue, takes too much vertical space."*
    ///
    /// **Asserted as absence of the sentences an artist could read, and presence of what is left to
    /// carry the meaning**: the rule's own three segments are still there, and the line under them
    /// still says what the selected one does. A test that only checked the texts were gone would stay
    /// green against a menu whose picker had lost its explanation along with them.
    func testTheSelectMenuNoLongerHasItsLoopHeadingOrItsDrawASelectionHint() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        app.buttons["toolbar.selectButton"].tap()
        let picker = app.segmentedControls["selectPanel.membershipPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "the Select menu raised no membership picker")

        XCTAssertFalse(app.staticTexts["What the Loop Catches"].exists, "the picker's heading is still on screen")
        let hint = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'draw a selection'"))
        XCTAssertEqual(hint.count, 0, "the \"draw a selection\" hint is still on screen: \(hint.allElementsBoundByIndex.map(\.label))")

        for segment in ["Enclosed", "Cut", "Touching"] {
            XCTAssertTrue(picker.buttons[segment].exists, "the \(segment) segment must still name the rule")
        }
        let explanation = app.staticTexts["selectPanel.membershipCaption"]
        XCTAssertTrue(explanation.exists, "the line saying what the selected rule does is gone")
        XCTAssertFalse(explanation.label.isEmpty, "…and it is empty")

        attachScreenshot(app, "select-menu-without-hints")
    }

    /// TODO (137) — the owner: *"In the move menu, remove the text "strokes you move are stored
    /// exactly...", it takes up way too much space, especially vertical space."* The two switches it
    /// sat beside are still there and still the whole of that row.
    func testTheMoveMenuNoLongerHasItsStoredExactlyParagraph() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        // Something to move, so Move lifts a piece and raises its menu.
        dragOnCanvas(app, from: CGVector(dx: 0.35, dy: 0.40), to: CGVector(dx: 0.65, dy: 0.55))
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move raised no menu")

        let strokeWidth = app.switches["moveBar.keepStrokeWidthToggle"]
        let precision = app.switches["moveBar.keepFullPrecisionToggle"]
        XCTAssertTrue(strokeWidth.exists, "Keep Stroke Width is gone from the Move menu")
        XCTAssertTrue(precision.exists, "Keep Full Precision is gone from the Move menu")

        let paragraph = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'stored exactly' OR label CONTAINS[c] 'Bake Precise Strokes'"))
        XCTAssertEqual(paragraph.count, 0,
                       "the paragraph about stored strokes is still on screen: \(paragraph.allElementsBoundByIndex.map(\.label))")

        // The switches are the last thing in the menu: nothing sits to their right on the row, and
        // the dock's floor is only the card's own padding below them.
        let floor = app.otherElements["bottomDock.floor"]
        XCTAssertTrue(floor.waitForExistence(timeout: 5))
        XCTAssertLessThan(floor.frame.maxY - precision.frame.maxY, 40,
                          "something is stacked under the two switches, taking vertical space")

        attachScreenshot(app, "move-menu-without-paragraph")
    }

    /// **TODO (133) / (180) — the padding is drawn over the ink as a veil: the artwork's edge stays an
    /// edge, and ink drawn into the margin shows through it.** (133): *"Add the option to render canvas
    /// padding on top (not below), default on. This means that the canvas border wont get covered up by
    /// the drawings."* (180): *"the padding opacity is set to opaque so I cant see what I am drawing in
    /// the padding. What I want is it to be translucent but on top."*
    ///
    /// Driven from a fresh document the way the artist reaches it: Settings, the padding slider, close,
    /// draw one stroke from the margin across the artwork's edge, then read **pixels** — a stored flag
    /// would agree with a toggle that drew nothing. With the toggle on (its default) three things are
    /// read: the part of the stroke inside the artwork is bare ink; the part inside the margin is
    /// neither that ink nor the margin's plain grey but between them (an opaque cover reads the grey, a
    /// cover that is gone reads the ink); and a stretch of margin the stroke never touched reads the
    /// same grey it did before the stroke. Turned off, the stroke's margin part reads bare ink and the
    /// untouched margin the same grey again — the cover adds nothing to an empty margin, which is what
    /// "the same grey over the same grey" means and what keeps the backdrop under the paper opaque.
    func testPaddingOnTopVeilsInkDrawnIntoTheMarginAndTurningItOffShowsItBare() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // `canvas.host` fills the canvas column beneath the expanded timeline. The old portrait probe
        // at y=0.8 landed around 766 pt, in that covered area, and read the timeline's black pixels.
        // Collapse the public timeline control and wait for its measured frame before sampling or drawing.
        let timeline = app.otherElements["timeline.panel"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 5), "the fresh editor shows its timeline")
        let collapse = app.buttons["timeline.collapseButton"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 5), "the expanded timeline can be collapsed")
        collapse.tap()
        let collapseDeadline = Date().addingTimeInterval(5)
        while Date() < collapseDeadline, timeline.frame.height > 70 {
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertLessThan(timeline.frame.height, 70,
                          "the timeline is collapsed before the paper pixels are sampled")

        app.buttons["toolbar.settingsButton"].tap()
        let padding = app.sliders["settings.paddingSlider"]
        XCTAssertTrue(padding.waitForExistence(timeout: 5))
        padding.adjust(toNormalizedSliderPosition: 0.2)
        let toggle = app.switches["settings.paddingOnTopToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Padding On Top is in the Settings menu, with the padding")
        XCTAssertEqual(toggle.value as? String, "1", "…and it is on by default")
        app.buttons["toolbar.settingsButton"].tap()
        Thread.sleep(forTimeInterval: 1.0)

        // The visible canvas is the padded square the host letterboxes; at a 0.2 slider the margin is
        // about 8% of its width a side, so 2% is inside it and 20% is well inside the artwork. The
        // stroke runs along the middle row; the untouched margin is read well below it.
        let paper = paperRect(in: canvas)
        func red(atPaper fx: Double, _ fy: Double) -> Int {
            Int(rgbaPixel(of: canvas, at: onHost(paper, fx, fy))?.r ?? 255)
        }
        func darkest(_ fractions: [Double]) -> Int { fractions.map { red(atPaper: $0, 0.5) }.min() ?? 255 }
        let marginSamples = [0.04, 0.05, 0.06, 0.07]
        let artworkSamples = [0.14, 0.16, 0.18]
        let untouchedMargin = (fx: 0.05, fy: 0.8)

        assertAboveTheDock(app, canvas, dy: onHost(paper, untouchedMargin.fx, untouchedMargin.fy).dy,
                           "the untouched-margin baseline sample")
        assertAboveTheDock(app, canvas, dy: 0.5, "the stroke row")

        let plainGrey = red(atPaper: untouchedMargin.fx, untouchedMargin.fy)
        XCTAssertTrue((205...229).contains(plainGrey),
                      "PREMISE: an empty margin reads the margin's grey (217) with the cover up; it read \(plainGrey)")

        dragOnCanvas(app, from: CGVector(dx: onHost(paper, 0.02, 0.5).dx, dy: 0.5),
                     to: CGVector(dx: onHost(paper, 0.20, 0.5).dx, dy: 0.5))
        Thread.sleep(forTimeInterval: 1.0)

        let bareInk = darkest(artworkSamples)
        let veiledInk = darkest(marginSamples)
        attachScreenshot(app, "padding-on-top-on")
        XCTAssertLessThan(bareInk, 100,
                          "PREMISE: the stroke landed and is ink inside the artwork — without it the margin reads below prove nothing")
        XCTAssertGreaterThan(veiledInk, bareInk + 40, """
            With Padding On Top on, the stroke's part inside the margin is veiled, not bare. Its darkest \
            sampled pixel read \(veiledInk) against the artwork's \(bareInk) — a cover that is gone reads \
            the ink.
            """)
        XCTAssertLessThan(veiledInk, plainGrey - 40, """
            …and the ink shows through the veil: its darkest sampled pixel read \(veiledInk) against the \
            margin's plain \(plainGrey) — an opaque cover reads the grey and hides what is drawn there.
            """)
        XCTAssertEqual(red(atPaper: untouchedMargin.fx, untouchedMargin.fy), plainGrey, accuracy: 1,
                       "A stretch of margin the stroke never touched reads the same grey it did before it")

        app.buttons["toolbar.settingsButton"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.buttons["toolbar.settingsButton"].tap()
        Thread.sleep(forTimeInterval: 1.0)

        attachScreenshot(app, "padding-on-top-off")
        XCTAssertLessThan(darkest(marginSamples), 100, """
            With Padding On Top off, the same stroke shows over the margin as bare ink. Its darkest \
            sampled pixel there read \(darkest(marginSamples)).
            """)
        XCTAssertEqual(red(atPaper: untouchedMargin.fx, untouchedMargin.fy), plainGrey, accuracy: 1,
                       "With the cover down an empty margin reads the same grey as with it up — the backdrop is opaque, and the veil over it is the same grey")
    }

    /// **The performance HUD's switch is on no dropdown** — TODO (169), the owner's audit: it sat on the
    /// title corner of the leading dropdowns and covered the "A" of "Actions", at every window size. It is
    /// a child of the side rail now; each of the three menus that open at the leading edge is opened in
    /// turn, and none of what they show is under the switch, which stays tappable beside them. The row
    /// each menu leads with is what is read, because the dropdown's own frame is not exposed.
    func testThePerfHUDSwitchSitsOnNoneOfTheLeadingDropdowns() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))
        let hud = app.buttons["perfHUD.toggle"]
        XCTAssertTrue(hud.waitForExistence(timeout: 5), "the switch is on screen on a new document")

        let leadingMenus: [(button: String, shows: [XCUIElement], name: String)] = [
            ("toolbar.actionsButton", [app.staticTexts["Actions"], app.buttons["actions.cutRow"]], "Actions"),
            ("toolbar.addButton", [app.buttons["add.addTextRow"]], "Add"),
            ("toolbar.settingsButton", [app.descendants(matching: .any)["settings.resizeCanvasRow"]], "Settings"),
        ]
        for menu in leadingMenus {
            app.buttons[menu.button].tap()
            for shown in menu.shows {
                XCTAssertTrue(shown.waitForExistence(timeout: 5), "the \(menu.name) menu is up")
                XCTAssertFalse(hud.frame.intersects(shown.frame),
                               "the performance HUD's switch at \(hud.frame) is on top of the \(menu.name) menu's \(shown.frame)")
            }
            XCTAssertTrue(hud.isHittable, "the switch can be tapped with the \(menu.name) menu open")
            attachScreenshot(app, "perf-hud-switch-beside-\(menu.name)")
            app.buttons[menu.button].tap() // close it
        }
    }

    /// **The readout sits wholly over the canvas area, upright and in landscape (two tests)** — never over the side rail
    /// or its sliders (it is drawn right of the rail, and the switch is in the rail's head) and never off
    /// the window — one box behind every line. The screenshots are read by eye for the box.
    func testThePerfHUDReadoutSitsWhollyRightOfTheRailUpright() throws {
        try assertThePerfHUDReadoutSitsRightOfTheRail(.portrait, "upright")
    }

    func testThePerfHUDReadoutSitsWhollyRightOfTheRailInLandscape() throws {
        try assertThePerfHUDReadoutSitsRightOfTheRail(.landscapeLeft, "landscape")
    }

    /// One orientation per test, turned before the canvas is made (as the landscape tests do): a second
    /// launch in one test never turned. The screen's own shape is asserted, so a turn that does not land
    /// cannot pass as a landscape run.
    private func assertThePerfHUDReadoutSitsRightOfTheRail(_ orientation: UIDeviceOrientation, _ name: String) throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: orientation), "\(name): the editor opens")
        let window = app.windows.firstMatch.frame
        // The shape is read from the pixels on the glass: the window's own frame stays in portrait terms.
        let glass = XCUIScreen.main.screenshot().image.size
        XCTAssertEqual(glass.width > glass.height, orientation.isLandscape, "\(name): the screen is \(glass)")
        let toggle = app.buttons["perfHUD.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        let profile = app.staticTexts.matching(identifier: "perfHUD.profile")
        XCTAssertTrue(profile.matching(NSPredicate(format: "label BEGINSWITH %@", "disk ")).firstMatch
            .waitForExistence(timeout: 5), "\(name): the profiler's last line is up")
        let lines = app.staticTexts.matching(identifier: "perfHUD.stats").allElementsBoundByIndex + profile.allElementsBoundByIndex
        for line in lines {
            XCTAssertGreaterThan(line.frame.minX, toggle.frame.maxX,
                                 "\(name): the readout's \(line.label) at \(line.frame) is over the side rail")
            XCTAssertTrue(window.contains(line.frame), "\(name): \(line.label) at \(line.frame) is off the window \(window)")
        }
        attachScreenshot(XCUIScreen.main, "perf-hud-readout-\(name)")
    }

    /// The optional readout is off by default, updates while enabled, and belongs to the editor
    /// that showed it. Leaving for Gallery and reopening the saved scene creates a fresh, hidden HUD.
    func testPerfHUDUpdatesAndReturnsToDefaultOffAfterGalleryReopen() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))

        let toggle = app.buttons["perfHUD.toggle"]
        let stats = app.descendants(matching: .any)["perfHUD.stats"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Performance HUD: off", "new editor starts with the optional HUD hidden")
        XCTAssertFalse(stats.exists, "hidden HUD does not publish its readout")

        toggle.tap()
        XCTAssertEqual(toggle.label, "Performance HUD: on")
        XCTAssertTrue(stats.waitForExistence(timeout: 5), "the enabled HUD exposes its readout")
        let fps = app.staticTexts.matching(identifier: "perfHUD.stats")
            .matching(NSPredicate(format: "label ENDSWITH %@", " fps")).element
        let runningFPS = XCTNSPredicateExpectation(
            predicate: NSPredicate { object, _ in
                guard let label = (object as? XCUIElement)?.label else { return false }
                return (Double(label.replacingOccurrences(of: " fps", with: "")) ?? 0) > 0
            },
            object: fps)
        wait(for: [runningFPS], timeout: 5)
        XCTAssertGreaterThan(Double(fps.label.replacingOccurrences(of: " fps", with: "")) ?? 0, 0,
                             "the displayed frame-rate value updates while the HUD is enabled")
        // The profiler's lines: memory, budget, scheduler, bake and disk, sampled while the HUD shows.
        let profile = app.staticTexts.matching(identifier: "perfHUD.profile")
        for prefix in ["mem ", "budget ", "R1 late ", "bake ", "disk "] {
            XCTAssertTrue(profile.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
                .waitForExistence(timeout: 5), "the HUD's profiler shows its \(prefix)line")
        }
        attachScreenshot(XCUIScreen.main, "perf-hud-enabled-before-gallery")
        toggle.tap()
        XCTAssertFalse(profile.firstMatch.waitForExistence(timeout: 1), "the profiler is gone with the HUD")
        toggle.tap()
        XCTAssertTrue(profile.firstMatch.waitForExistence(timeout: 5), "and back when it is turned on again")

        let tile = saveEditorAndReturnToGallery(app)
        tile.tap()
        XCTAssertTrue(app.staticTexts["timeline.frameLabel"].waitForExistence(timeout: 10))

        let reopenedToggle = app.buttons["perfHUD.toggle"]
        let reopenedStats = app.descendants(matching: .any)["perfHUD.stats"]
        XCTAssertTrue(reopenedToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(reopenedToggle.label, "Performance HUD: off",
                       "the new editor starts hidden after returning from Gallery")
        XCTAssertFalse(reopenedStats.exists, "the previous editor's readout is no longer shown")
        attachScreenshot(XCUIScreen.main, "perf-hud-hidden-after-gallery-reopen")
    }
}
