import XCTest

/// **BRUSH.md §2.20 and §7.1 — can an artist actually reach the brushes menu, and does what they
/// pick change the ink?**
///
/// CLAUDE.md's "a feature is not finished because its model is correct" section is about three
/// features that shipped unusable behind a green model-level suite, and names the reason: *"not one
/// [test] asserted what is drawn, or whether an artist can reach the feature"*. This file is the
/// answer for this one. Every test starts from a **cold launch with no library file on disk**
/// (`-resetBrushLibrary`). Public controls supply the edits; the full photo-import method explicitly
/// requires one controlled picture staged in Photos by root before launch.
final class BrushMenuUITests: PaintUITestCase {

    /// A cold launch with the library file deleted, landing in a new document.
    ///
    /// The flag is what makes this a *cold start* rather than "whatever the last run left behind" —
    /// the store is a file in the app container and survives into the next launch exactly as
    /// `PaletteStore`'s defaults key does, which is why `-resetPalettes` exists beside it.
    @discardableResult
    private func launchCold(_ app: XCUIApplication) -> Bool {
        app.launchArguments = ["-resetBrushLibrary"]
        return launchIntoEditor(app)
    }

    /// Brush is the default tool, so one tap on its icon opens the menu — the second-tap grammar
    /// `TopToolbar.selectBrushToolAndTogglePanel` already used for the panel this replaced.
    private func openBrushMenu(_ app: XCUIApplication) {
        let library = app.scrollViews["brushPanel.groupList"]
        app.buttons["toolbar.brushButton"].tap()
        if library.waitForExistence(timeout: 3) { return }
        app.buttons["toolbar.brushButton"].tap()
        XCTAssertTrue(library.waitForExistence(timeout: 5), "The brushes menu should open")
    }

    // MARK: - Reachability

    /// **The cold-start reachability test.** From a device that has never held a library: the menu
    /// opens, it lists Basics, the brushes in it are rows, one tap selects and a second tap on the
    /// selected row opens the editor.
    func testFromAColdStartTheMenuOpensListsBasicsAndSelectsAndEdits() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchCold(app))
        openBrushMenu(app)

        // The group column, seeded.
        let basics = app.buttons["brushPanel.group.Basics"]
        XCTAssertTrue(basics.waitForExistence(timeout: 5), "A fresh library must show its seeded group")
        XCTAssertTrue(basics.isSelected, "…and it must be the open one, not merely present")

        // Its brushes, as rows.
        // **The names moved at §12 stage 9 and the *groups* did too.** §8.6's set is five groups;
        // Basics holds Round Soft, Opaque Round, Round Hard, Square and Messy Flat, and the Pen this
        // test used to tap is now Technical Pen — Fine over in Inking.
        let soft = app.buttons["brushPanel.brush.Round Soft"]
        let hard = app.buttons["brushPanel.brush.Round Hard"]
        XCTAssertTrue(soft.waitForExistence(timeout: 5))
        XCTAssertTrue(hard.exists, "Every brush in the open group gets a row")
        XCTAssertTrue(app.buttons["brushPanel.brush.Messy Flat"].exists,
                      "…all five of them, including the ones §12 stage 9 authored last")

        // **What is drawn, not only what is stored.** Round Soft is the default selection, so the
        // highlight must be on it — a menu whose model was right and whose highlight had gone would
        // make §2.20's second tap unguessable, and is exactly the defect a model assertion misses.
        XCTAssertTrue(soft.isSelected, "The selected brush's row must read as selected")
        XCTAssertFalse(hard.isSelected)

        // One tap selects.
        tapWhenHittable(hard, "Round Hard's row")
        XCTAssertTrue(hard.isSelected, "One tap moves the selection")
        XCTAssertFalse(soft.isSelected, "…and takes it off the old row")
        XCTAssertFalse(app.sliders["brushPanel.sizeSlider"].exists,
                       "A first tap selects and does not open the editor")

        // A second tap on the already-selected row opens the editor — §2.20.
        tapWhenHittable(hard, "Round Hard's row, a second time")
        XCTAssertTrue(app.sliders["brushPanel.sizeSlider"].waitForExistence(timeout: 5),
                      "A second tap on the selected brush must open the editor")
        XCTAssertTrue(app.otherElements["brushPanel.editorScreen"].exists,
                      "…and it is a screen rather than a page of the dropdown — BRUSH.md §2.24")
        XCTAssertTrue(app.buttons["brushPanel.output.spacing"].exists,
                      "…carrying every output as its own row, Spacing among them")

        // And back out to the menu, so the door swings both ways.
        tapWhenHittable(app.buttons["brushPanel.editorBack"], "The editor's back chevron")
        XCTAssertTrue(app.buttons["brushPanel.brush.Round Hard"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders["brushPanel.sizeSlider"].waitForNonExistence(timeout: 3))
    }

    /// **Picking a brush changes what is drawn.** The selection is only real if the ink moves: this
    /// draws the same gesture with Round Soft and with Technical Pen — Fine — 22 pt against 4 — and
    /// compares how much paper each covered.
    ///
    /// **It crosses a group to do it, which it could not before §12 stage 9.** The thin nib lives in
    /// Inking now, so the left column has to be used to reach it — which makes this the one test
    /// that drives §7.1's two columns *and* the ink in the same gesture.
    ///
    /// Measured on the canvas rather than on `selectedBrush`, because a menu that wrote the right
    /// value into a manager nothing consulted would satisfy every model assertion in the suite.
    func testPickingABrushChangesTheInkTheNextStrokeLaysDown() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        XCTAssertTrue(launchCold(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // A new scene keeps its own 5 pt size. Select the library's 22 pt preset explicitly;
        // tapping the already-selected Soft row would open its editor instead of selecting it.
        openBrushMenu(app)
        tapWhenHittable(app.buttons["brushPanel.group.Basics"], "The Basics group row")
        tapWhenHittable(app.buttons["brushPanel.brush.Round Hard"], "The other Basics brush")
        let soft = app.buttons["brushPanel.brush.Round Soft"]
        tapWhenHittable(soft, "The 22 pt Round Soft preset")
        XCTAssertTrue(soft.isSelected)
        app.buttons["toolbar.brushButton"].tap()
        XCTAssertTrue(app.scrollViews["brushPanel.groupList"].waitForNonExistence(timeout: 3))

        let paper = visiblePaperRect(app, in: canvas)
        let left = Double(paper.minX + paper.width * 0.35)
        let right = Double(paper.minX + paper.width * 0.65)
        let middle = (left + right) / 2
        let wideY = Double(paper.minY + paper.height * 0.25)
        let thinY = Double(paper.minY + paper.height * 0.60)
        assertAboveTheDock(app, canvas, dy: wideY, "the 22 pt brush stroke and width probe")
        assertAboveTheDock(app, canvas, dy: thinY, "the technical pen stroke and width probe")
        drawLine(on: canvas, from: CGVector(dx: left, dy: wideY), to: CGVector(dx: right, dy: wideY))

        openBrushMenu(app)
        tapWhenHittable(app.buttons["brushPanel.group.Inking"], "The Inking group row")
        let pen = app.buttons["brushPanel.brush.Technical Pen — Fine"]
        XCTAssertTrue(pen.waitForExistence(timeout: 5),
                      "The left column has to open Inking before its rows exist")
        tapWhenHittable(pen, "The technical pen's row")
        XCTAssertTrue(pen.isSelected)
        // Close the menu so it cannot swallow the stroke.
        app.buttons["toolbar.brushButton"].tap()
        XCTAssertTrue(app.scrollViews["brushPanel.groupList"].waitForNonExistence(timeout: 3))

        drawLine(on: canvas, from: CGVector(dx: left, dy: thinY), to: CGVector(dx: right, dy: thinY))

        // **Both strokes measured off one screenshot, in pixels.**
        //
        // Two earlier versions of this test sampled a ladder of normalized offsets and failed on their
        // own premise: at the default 2048² canvas the view zoom is 0.4668, so a 22 pt brush is about
        // 21 screenshot pixels wide and a 4 pt one about 4 — a real, large difference that is *under
        // one sample step* when the step is a fraction of the host's height. Counting the inked rows
        // of one column measures the thing directly and needs no threshold to be guessed.
        let widths = try inkedColumnHeights(of: canvas, dx: middle, bands: [wideY, thinY], halfBand: 0.03)
        attachScreenshot(XCUIScreen.main, "selected-22pt-soft-and-4pt-pen-owner-screen")
        XCTAssertGreaterThan(widths[0], 4, "PREMISE: the selected 22 pt brush marks the paper and has width")
        XCTAssertGreaterThan(widths[1], 0, "The technical pen should still draw a line")
        XCTAssertLessThan(widths[1], widths[0],
                          "Picking the technical pen must reach the ink — its stroke is visibly narrower than the selected 22 pt brush")
    }

    /// The public one-point endpoint must draw a visible body even when its native radial samples
    /// sit on the transparent rim. Partial red coverage counts: a one-point stroke need not contain
    /// an opaque screenshot pixel. The exact retained path/geometry is pinned in the logic suite.
    func testOnePointOpaqueRoundDrawsVisiblePartialRedBodyFromAColdStart() throws {
        let size = CGSize(width: 64, height: 64)
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, size: size, orientationBeforeCreatingCanvas: .landscapeLeft))
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height,
                             "The artist's drawing route is landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        openBrushMenu(app)
        tapWhenHittable(app.buttons["brushPanel.group.Basics"], "The public Basics group")
        let opaque = app.buttons["brushPanel.brush.Opaque Round"]
        XCTAssertTrue(opaque.waitForExistence(timeout: 5))
        if !opaque.isSelected { tapWhenHittable(opaque, "The ordinary opaque round brush") }
        XCTAssertTrue(opaque.isSelected)
        setBrushSize(app, normalized: 0) // The public editor's range starts at exactly one point.
        app.buttons["toolbar.brushButton"].tap()
        XCTAssertTrue(app.scrollViews["brushPanel.groupList"].waitForNonExistence(timeout: 5))
        setBrushColor(app, hex: "FF0000")
        waitForTheKeyboardToLeave(app)

        let paper = paperRect(in: canvas, canvasSize: size)
        let start = onHost(paper, 35.25 / 64, 27.0 / 64)
        let end = onHost(paper, 51.25 / 64, 27.0 / 64)
        let middle = onHost(paper, 43.25 / 64, 27.0 / 64)
        let exposed = visiblePaperRect(app, in: canvas, canvasSize: size)
        XCTAssertTrue(exposed.contains(CGPoint(x: start.dx, y: start.dy))
                      && exposed.contains(CGPoint(x: end.dx, y: end.dy)))
        assertBelowTheToolbar(app, canvas, dy: start.dy, "the one-point red stroke")
        assertAboveTheDock(app, canvas, dy: start.dy, "the one-point red stroke")
        XCTAssertTrue(waitUntil(canvas, middle, isWhitish), "PREMISE: the stroke starts on white paper")
        attachScreenshot(XCUIScreen.main, "cold-one-point-before-owner-landscape")

        drawLine(on: canvas, from: start, to: end)
        let visible = waitForPixel(canvas, at: middle) { pixel in
            Int(pixel.r) - max(Int(pixel.g), Int(pixel.b)) > 12
        }
        attachScreenshot(XCUIScreen.main, "cold-one-point-red-body-owner-landscape")
        XCTAssertNotNil(visible, "The one-point brush must leave visible partial red coverage after lift")

        let picture = try XCTUnwrap(ScreenshotPixels(canvas.screenshot().image))
        let left = onHost(paper, 37.25 / 64, 25.0 / 64)
        let right = onHost(paper, 49.25 / 64, 29.0 / 64)
        let first = max(0, Int(left.dx * Double(picture.width)))
        let last = min(picture.width - 1, Int(right.dx * Double(picture.width)))
        let low = max(0, Int(left.dy * Double(picture.height)))
        let high = min(picture.height - 1, Int(right.dy * Double(picture.height)))
        guard first <= last, low <= high else { return XCTFail("The exposed stroke body must contain screenshot pixels") }
        let redColumns = (first...last).count { column in
            (low...high).contains { row in
                let pixel = picture.pixel(normalizedX: (Double(column) + 0.5) / Double(picture.width),
                                          normalizedY: (Double(row) + 0.5) / Double(picture.height))
                return Int(pixel.r) - max(Int(pixel.g), Int(pixel.b)) > 12
            }
        }
        XCTAssertGreaterThan(Double(redColumns) / Double(last - first + 1), 0.9,
                             "Partial red ink must cover the stroke's interior body, rather than only its first dab")
    }

    /// **Groups: making one, and switching between them.** The `+` is the only door to a new group,
    /// and the left column is the only door back to an old one — §7.1's two columns doing the job
    /// they exist for.
    func testANewGroupIsMadeFromThePlusAndTheColumnsSwitchBetweenGroups() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchCold(app))
        openBrushMenu(app)

        tapWhenHittable(app.buttons["brushPanel.addButton"], "The + button")
        let newGroup = app.buttons["brushPanel.newGroup"]
        XCTAssertTrue(newGroup.waitForExistence(timeout: 5), "The + must offer New Group")
        tapWhenHittable(newGroup, "New Group")

        let made = app.buttons["brushPanel.group.New Group"]
        XCTAssertTrue(made.waitForExistence(timeout: 5), "The group must appear in the left column")
        XCTAssertTrue(made.isSelected, "…and open, so the artist can see it is empty")
        XCTAssertFalse(app.buttons["brushPanel.brush.Round Soft"].exists,
                       "An empty group shows no brushes — the right column follows the left")

        // And back.
        tapWhenHittable(app.buttons["brushPanel.group.Basics"], "The Basics group row")
        XCTAssertTrue(app.buttons["brushPanel.brush.Round Soft"].waitForExistence(timeout: 5),
                      "Tapping a group in the left column shows its brushes in the right")
    }

    /// **The importer's new home works from a cold start** — §2.21 and §7.1's `+`.
    ///
    /// This small check opens and cancels the picker. It pins the half that moved: the row that was
    /// below six sliders, below the fold, is now
    /// one tap from the first thing the menu shows, and it still raises the picker rather than being
    /// an inert label. The import *rule* — what a tip file must be, which brush stamps it, where it
    /// lands — is `CanvasManager.importCustomBrush`'s and is tested at the logic tier.
    func testTheTipImporterIsReachableFromThePlusOnAColdStart() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchCold(app))
        openBrushMenu(app)

        tapWhenHittable(app.buttons["brushPanel.addButton"], "The + button")
        let importItem = app.buttons["brushPanel.importCustomBrush"]
        XCTAssertTrue(importItem.waitForExistence(timeout: 5),
                      "Import Custom Brush must be on the +, not scrolled off the bottom of a panel")
        tapWhenHittable(importItem, "Import Custom Brush")

        // The system photo picker is a remote view; its Cancel button is what proves it presented.
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "Tapping it must actually raise the picker")
        cancel.tap()
    }

    /// **Needs the simulator's Photos library staged first**: `tools/stage-photo-tip.sh <udid>` adds
    /// photo-tip-vertical-bar-40x200.png as the newest Photos item. Without it the picker's first tile is
    /// one of the simulator's stock photos and the drawn mark is that photo's shape, not a tall bar —
    /// MEASURED: the stock tile read 184 wide by 119 tall, which fails the tall-narrow assertion below.
    /// Selecting the same real picker cell twice must make two selected presets and the same tip.
    func testAColdPhotoTipImportAndSamePhotoReimportSelectAndDrawTheirVerticalTip() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetBrushLibrary"]
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 256, height: 256),
                                      orientationBeforeCreatingCanvas: .landscapeLeft))
        XCTAssertEqual(app.windows.firstMatch.frame.size, CGSize(width: 1080, height: 810),
                       "PREMISE: the actual photo tip is drawn at the owner's landscape size")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        var dimensions: [(width: Double, height: Double)] = []
        openBrushMenu(app)
        tapWhenHittable(app.buttons["brushPanel.group.Texture"], "The group that receives an unnamed import")
        for index in 0..<2 {
            tapWhenHittable(app.buttons["brushPanel.addButton"], "The brush + button")
            tapWhenHittable(app.buttons["brushPanel.importCustomBrush"], "Import Custom Brush")
            let cancel = app.buttons["Cancel"]
            XCTAssertTrue(cancel.waitForExistence(timeout: 10), "The public system Photos picker must be presented")
            let picker = app.scrollViews["photosView_content_scroll_view"]
            let photos = picker.images.matching(identifier: "PXGGridLayout-Info")
            XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10),
                          "PREMISE: root staged the controlled newest photo in the real picker grid")
            let window: XCUIElement = app.windows.firstMatch
            let windowFrame: CGRect = window.frame
            let viewport: CGRect = picker.frame.intersection(windowFrame)
            XCTAssertFalse(viewport.isEmpty, "PREMISE: the actual picker viewport is on screen")
            var targetPhoto: XCUIElement?
            var targetFrame: CGRect = .null
            for photo in photos.allElementsBoundByIndex {
                let frame: CGRect = photo.frame
                guard !frame.isEmpty, viewport.contains(frame) else { continue }
                let earlierRow: Bool = frame.minY < targetFrame.minY
                let earlierColumn: Bool = frame.minY == targetFrame.minY && frame.minX < targetFrame.minX
                if targetFrame.isNull || earlierRow || earlierColumn {
                    targetPhoto = photo
                    targetFrame = frame
                }
            }
            let photo: XCUIElement = try XCTUnwrap(targetPhoto, "PREMISE: a complete real photo tile is visible inside the picker")
            let targetInfo: XCTAttachment = XCTAttachment(string: "asset: \(photo.label); frame: \(targetFrame); picker: \(viewport); window: \(windowFrame)")
            targetInfo.name = "photo-tip-import-\(index + 1)-observed-target-bounds"
            targetInfo.lifetime = .keepAlways; add(targetInfo)
            attachScreenshot(XCUIScreen.main, "photo-tip-import-\(index + 1)-picker-controlled-first-asset-owner-screen")
            // The remote asset's Image supplies bounds; the actual touch targets its visible tile.
            window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: targetFrame.midX - windowFrame.minX, dy: targetFrame.midY - windowFrame.minY)).tap()
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 10), "The selected photo returns to the public brush menu")

            let imported = app.buttons["brushPanel.brush.Custom \(index + 1)"]
            XCTAssertTrue(imported.waitForExistence(timeout: 20),
                          "Each completion, including the same photo again, must create its visible preset")
            guard imported.exists else { return }
            XCTAssertTrue(imported.isSelected, "The real imported preset must become the active brush")
            if index == 1 {
                XCTAssertFalse(app.buttons["brushPanel.brush.Custom 1"].isSelected,
                               "Reimport selects the new preset rather than leaving the first active")
            }
            XCTAssertFalse(app.staticTexts["brushPanel.importError"].exists)
            attachScreenshot(XCUIScreen.main, "photo-tip-import-\(index + 1)-selected-preset-owner-screen")
        }
        // Keep the same panel alive across both picker selections; a teardown must not reset the
        // item for the test. Draw both resulting presets afterwards through ordinary controls.
        for index in 0..<2 {
            openBrushLibrary(app)
            let imported = app.buttons["brushPanel.brush.Custom \(index + 1)"]
            XCTAssertTrue(imported.waitForExistence(timeout: 5))
            if !imported.isSelected { tapWhenHittable(imported, "The imported preset to draw") }
            XCTAssertTrue(imported.isSelected)
            // **The size the import gave it, not the slider's** (24 px on both): the probe window below is
            // about 119 points tall on the owner's landscape screen and a 256 px canvas draws one pixel as
            // about 3, so a tip over ~38 px loses its ends.
            app.buttons["toolbar.brushButton"].tap()
            XCTAssertTrue(app.scrollViews["brushPanel.groupList"].waitForNonExistence(timeout: 5))

            let paper = visiblePaperRect(app, in: canvas)
            let x = Double(paper.midX)
            // **Both tips at the same spot**, the first undone before the second: one canvas pixel is more
            // than the 3 points the two drawn sizes may differ by, and two spots round to different pixels.
            let y = Double(paper.midY)
            let halfWidth = Double(paper.width * 0.13), halfHeight = Double(paper.height * 0.13)
            assertAboveTheDock(app, canvas, dy: y + halfHeight, "the complete imported vertical tip")
            assertBelowTheToolbar(app, canvas, dy: y - halfHeight, "the complete imported vertical tip")
            let point = CGVector(dx: x, dy: y)
            XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, at: point)), "PREMISE: each imported tip lands on fresh white paper")
            canvas.coordinate(withNormalizedOffset: point).press(forDuration: 0.1)
            XCTAssertNotNil(waitForPixel(canvas, at: point) { self.isInk($0) }, "The imported photo brush must draw on the canvas")
            let window = CGRect(x: x - halfWidth, y: y - halfHeight, width: 2 * halfWidth, height: 2 * halfHeight)
            let probe = try settledProbe(canvas, window: window)
            let width = inkedWidth(probe, row: y, from: x - halfWidth, to: x + halfWidth) * Double(canvas.frame.width)
            let height = inkedHeight(probe, column: x, from: y - halfHeight, to: y + halfHeight) * Double(canvas.frame.height)
            XCTAssertGreaterThan(width, 2, "The controlled tip has actual painted width")
            XCTAssertGreaterThan(height, 20, "The controlled tip has actual painted height")
            XCTAssertLessThan(height, 2 * halfHeight * Double(canvas.frame.height) - 2,
                              "PREMISE: both ends of the tip are inside the probe window, or the height is the window's")
            XCTAssertGreaterThan(height, width * 3, "The drawn photo is the tall narrow staged tip, not a round/default brush")
            dimensions.append((width, height))
            attachScreenshot(XCUIScreen.main, "photo-tip-import-\(index + 1)-drawn-vertical-tip-owner-screen")
            if index == 0 {
                tapWhenHittable(app.buttons["sideToolbar.undoButton"], "Undo the first tip's mark")
                XCTAssertNotNil(waitForPixel(canvas, at: point) { self.isWhitish($0) }, "Undo takes the first mark off the paper")
            }
        }
        XCTAssertEqual(dimensions.count, 2)
        guard dimensions.count == 2 else { return }
        XCTAssertEqual(dimensions[0].width, dimensions[1].width, accuracy: 3,
                       "Importing the same real photo again keeps its drawn width")
        XCTAssertEqual(dimensions[0].height, dimensions[1].height, accuracy: 3,
                       "Importing the same real photo again keeps its drawn height")
    }

    /// **TODO (111) — a Favourites folder holding the owner's five**, from a cold start with nothing
    /// but taps: *"Add a brush favorites folder and favorite Rough Ink, Technical Pen - Fine, round
    /// soft, opaque round, and round hard."*
    ///
    /// The folder is the first row of the left column, opens to the five in the order the owner named
    /// them, and a row there is the real brush — selecting it highlights it, and the menu still opens
    /// on the group that owns the selected brush rather than on Favourites. The second half is the
    /// artist's way to add one of their own, which is what makes the folder a feature rather than a
    /// fixed list: press and hold a brush, and it is listed.
    func testFavouritesIsTheFirstFolderAndHoldsTheOwnersFiveInTheirOrder() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchCold(app))
        openBrushMenu(app)

        let favourites = app.buttons["brushPanel.group.Favourites"]
        let basics = app.buttons["brushPanel.group.Basics"]
        XCTAssertTrue(favourites.waitForExistence(timeout: 5), "A fresh library must show a Favourites folder")
        XCTAssertLessThan(favourites.frame.minY, basics.frame.minY, "…at the head of the left column")
        XCTAssertTrue(basics.isSelected, "The menu still opens on the group that owns the selected brush")

        tapWhenHittable(favourites, "The Favourites folder")
        XCTAssertTrue(favourites.isSelected)
        let names = ["Rough Ink", "Technical Pen — Fine", "Round Soft", "Opaque Round", "Round Hard"]
        var previousY = -CGFloat.infinity
        for name in names {
            let row = app.buttons["brushPanel.brush.\(name)"]
            XCTAssertTrue(row.waitForExistence(timeout: 5), "\(name) is a favourite")
            XCTAssertGreaterThan(row.frame.minY, previousY, "\(name) is listed after the one the owner named before it")
            previousY = row.frame.minY
        }
        XCTAssertFalse(app.buttons["brushPanel.brush.Square"].exists, "…and only those five")
        XCTAssertTrue(app.buttons["brushPanel.brush.Round Soft"].isSelected,
                      "Round Soft is the brush in hand, and its row in Favourites says so")
        attachScreenshot(XCUIScreen.main, "favourites-folder")

        // A favourite is the real brush: one tap selects it.
        tapWhenHittable(app.buttons["brushPanel.brush.Rough Ink"], "Rough Ink's favourite row")
        XCTAssertTrue(app.buttons["brushPanel.brush.Rough Ink"].isSelected)
        XCTAssertFalse(app.buttons["brushPanel.brush.Round Soft"].isSelected)

        // The artist's own: Square, from Basics, by press and hold.
        tapWhenHittable(basics, "The Basics group row")
        let square = app.buttons["brushPanel.brush.Square"]
        XCTAssertTrue(square.waitForExistence(timeout: 5))
        square.press(forDuration: 1.2)
        let add = app.buttons["Add to Favourites"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "Press and hold on a brush offers Add to Favourites")
        add.tap()

        tapWhenHittable(favourites, "The Favourites folder")
        XCTAssertTrue(app.buttons["brushPanel.brush.Square"].waitForExistence(timeout: 5),
                      "Square is listed once it has been favourited")
        XCTAssertGreaterThan(app.buttons["brushPanel.brush.Square"].frame.minY,
                             app.buttons["brushPanel.brush.Round Hard"].frame.minY, "…after the five, where it was added")
    }

    /// **The eraser shows the same library** — BRUSH.md §11, *the eraser is a brush*. It used to be
    /// offered the five built-ins with imports excluded; one library, two selections.
    func testTheEraserOpensTheSameLibraryWithItsOwnSelection() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchCold(app))

        // Pick Messy Flat for the *brush*, then switch to the eraser and check its own selection is
        // untouched — Round Hard, its own default.
        openBrushMenu(app)
        tapWhenHittable(app.buttons["brushPanel.brush.Messy Flat"], "Messy Flat's row")
        app.buttons["toolbar.brushButton"].tap()

        let eraser = app.buttons["toolbar.eraserButton"]
        eraser.tap()
        eraser.tap()
        XCTAssertTrue(app.scrollViews["eraserPanel.groupList"].waitForExistence(timeout: 5),
                      "The eraser opens the same two-column menu")
        XCTAssertTrue(app.buttons["eraserPanel.group.Basics"].exists)
        XCTAssertTrue(app.buttons["eraserPanel.brush.Round Hard"].isSelected,
                      "The eraser keeps its own selection over the shared library")
        XCTAssertFalse(app.buttons["eraserPanel.brush.Messy Flat"].isSelected,
                       "…and the brush's choice does not leak into it")
    }

    // MARK: - §7.1's `+`, which has two arms now

    /// **Create Manually mints a brush at the engine's neutral and drops the artist into its
    /// editor** — BRUSH.md §7.1, the owner: *"the create brush right now makes you import a brush,
    /// but this library feature opens up the possibility of just taking you straight to the edit menu
    /// of a default brush, and you being able to fully customize it, so new brush should be two
    /// options: create manually, and import brush."*
    ///
    /// **Two operands, because "a new brush appeared" is satisfied by copying whichever preset was
    /// selected.** Every shipped preset carries `size ← pressure` and `flow ← pressure` (§12 stage
    /// 7), so the editor opened on one shows a chain under Size and its collapsed row says *"+ 1
    /// input"*. A brush minted at the neutral shows neither. So this test reads that row on the
    /// **shipped** brush first and on the made one after — a copy would look identical to a correct
    /// implementation from either half alone.
    func testCreateManuallyMakesANeutralBrushAndOpensTheEditorOnIt() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchCold(app))

        // The operand: what the editor looks like on a shipped preset.
        openBrushEditor(app)
        let sizeRow = app.buttons["brushPanel.output.size"]
        XCTAssertTrue(sizeRow.waitForExistence(timeout: 5))
        XCTAssertTrue(sizeRow.label.contains("input"),
                      "PREMISE: a shipped preset drives Size from pressure, and the row says so")
        tapWhenHittable(sizeRow, "The Size row")
        XCTAssertTrue(app.sliders["brushPanel.gain.size.0"].waitForExistence(timeout: 5),
                      "PREMISE: …and that chain has a Gain — §2.33 renamed it")
        closeBrushEditor(app)

        // The `+`'s first arm.
        tapWhenHittable(app.buttons["brushPanel.addButton"], "The + button")
        let create = app.buttons["brushPanel.createManually"]
        XCTAssertTrue(create.waitForExistence(timeout: 5),
                      "The + must offer Create Manually beside Import Custom Brush — §7.1")
        tapWhenHittable(create, "Create Manually")

        XCTAssertTrue(app.otherElements["brushPanel.editorScreen"].waitForExistence(timeout: 5),
                      "It must take the artist straight to the edit menu, not merely add a row")
        attachScreenshot(XCUIScreen.main, "create-manually-lands-in-the-editor", lifetime: .deleteOnSuccess)
        XCTAssertEqual(app.buttons["brushPanel.tipPicker"].value as? String, "Round",
                       "…on a brush with the neutral tip")
        let madeRow = app.buttons["brushPanel.output.size"]
        XCTAssertTrue(madeRow.waitForExistence(timeout: 5))
        XCTAssertFalse(madeRow.label.contains("input"),
                       "A made brush carries no rows — a copy of the selected preset would carry two")
        tapWhenHittable(madeRow, "The Size row")
        XCTAssertTrue(app.buttons["brushPanel.addRow.size"].waitForExistence(timeout: 5),
                      "PREMISE: the row really did expand")
        XCTAssertFalse(app.sliders["brushPanel.gain.size.0"].exists,
                       "…and there is no chain under it to carry an Amount")

        // It is usable, not merely present: the pad beside it draws with it.
        let pad = app.otherElements["brushPanel.pad"]
        XCTAssertTrue(pad.waitForExistence(timeout: 5))
        app.buttons["brushPanel.padClear"].tap()
        pad.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.35))
            .press(forDuration: 0.1,
                   thenDragTo: pad.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.65)))
        // **By key, never by position.** The pad's report grew two fields at §2.31 and a
        // `split(",").last` here read `redraws=0/1` as the stroke's ink — reporting "a brush made
        // from the + does not paint" against an app that paints perfectly.
        var laid = 0
        for _ in 0..<20 {
            if let value = pad.value as? String,
               let field = value.split(separator: ",").first(where: { $0.hasPrefix("last=") }),
               let n = Int(field.dropFirst("last=".count)), n > 0 {
                laid = n
                break
            }
            usleep(150_000)
        }
        XCTAssertGreaterThan(laid, 0, "A brush made from the + must actually paint")

        // And it is in the library, selected, where the artist left it.
        tapWhenHittable(app.buttons["brushPanel.editorBack"], "The editor's Done chevron")
        let row = app.buttons["brushPanel.brush.New Brush"]
        XCTAssertTrue(row.waitForExistence(timeout: 5),
                      "The made brush must be a row in the open group")
        XCTAssertTrue(row.isSelected, "…and the selected one, or the editor was editing something else")
    }

    // MARK: - The container-identifier trap, as a rule the suite enforces

    /// **Every identifier this suite depends on resolves to exactly one element.**
    ///
    /// An `accessibilityIdentifier` on a SwiftUI *container* is **inherited by every descendant**
    /// rather than making an element of its own. Three separate agents have shipped that defect into
    /// this app — `StrokeSettingsPanel`'s group column, `BrushEditorScreen`'s root, and a module card
    /// — and each time it was found only by driving the screen, because the screen **works perfectly
    /// by hand**: a finger uses coordinates and never asks the accessibility tree. CLAUDE.md records
    /// it, BRUSH.md §7.1 and §7.2 both record it, and it happened again anyway.
    ///
    /// **The shape of the assertion is the whole point.** `exists` is true of an identifier held by
    /// two hundred elements, and so is a tap on `.firstMatch` — which is why every earlier version of
    /// this defect passed whatever tests were around it. Counting is what says it, and it says it for
    /// the identifier that was *given* the name as well as for the ones that inherited it: a
    /// container that swallows its children still resolves to more than one element itself.
    ///
    /// It walks three states, because the trap has bitten in three different kinds of place: the
    /// menu, the editor's root and columns, and one expanded output with a module card in it.
    func testEveryIdentifierTheSuiteDependsOnResolvesToExactlyOneElement() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchCold(app))

        // 1. The menu.
        openBrushMenu(app)
        // **Two of these named brushes that no longer exist, and this test had been red on `main`
        // since §12 stage 9 replaced the preset set.** `Soft Round` and `Pen` are legacy names; the
        // shipped library calls the first `Round Soft`, and `Pen` has no successor in this group
        // at all — the menu lists the **open group**, which is the selected brush's, so a second
        // name here has to be another Basics brush. A census that names a missing
        // element fails with the message it prints for exactly that — *"it is missing, so every test
        // that names it is asserting nothing"* — which is what it had been saying about itself.
        for id in ["brushPanel.groupList", "brushPanel.groupMenu", "brushPanel.addButton",
                   "brushPanel.group.Basics", "brushPanel.brush.Round Soft",
                   "brushPanel.brush.Round Hard"] {
            assertExactlyOne(app, id, "the brushes menu")
        }

        // 2. The editor: its root, its three columns' own controls, and §2.26's two pickers.
        openBrushEditor(app)
        XCTAssertTrue(app.otherElements["brushPanel.editorScreen"].waitForExistence(timeout: 5))
        for id in ["brushPanel.editorScreen", "brushPanel.editorBack", "brushPanel.editorCancel",
                   "brushPanel.outputList",
                   "brushPanel.tipPicker", "brushPanel.texturePicker",
                   "brushPanel.sizeSlider", "brushPanel.opacitySlider",
                   "brushPanel.pad", "brushPanel.padClear", "brushPanel.padZoom",
                   "brushPanel.output.size", "brushPanel.output.density"] {
            assertExactlyOne(app, id, "the editor screen")
        }

        // 3. One expanded output, which is where a chain and a module card live — the card was the
        // third place this defect was found.
        tapWhenHittable(app.buttons["brushPanel.output.size"], "The Size row")
        XCTAssertTrue(app.sliders["brushPanel.base.size"].waitForExistence(timeout: 5))
        // §2.33's three new elements are in this list on purpose: a value pill is a `TextField`
        // *inside* a row that also carries a slider, and the summation sentence is a `Text` drawn
        // once per output — both are exactly the shapes that have produced a duplicated identifier
        // on this screen before.
        for id in ["brushPanel.base.size", "brushPanel.base.size.field",
                   "brushPanel.gain.size.0", "brushPanel.gain.size.0.field",
                   "brushPanel.summed.size", "brushPanel.input.size.0",
                   "brushPanel.removeRow.size.0", "brushPanel.addRow.size",
                   "brushPanel.addModule.size.0", "brushPanel.module.size.0.0",
                   "brushPanel.moduleUp.size.0.0", "brushPanel.moduleDown.size.0.0",
                   "brushPanel.moduleRemove.size.0.0", "brushPanel.curve.size.0.0.graph"] {
            assertExactlyOne(app, id, "an expanded output's chain")
        }

        // 4. §2.25's two numbers, which only exist once a sheet is chosen.
        tapWhenHittable(app.buttons["brushPanel.texturePicker"], "The texture picker")
        tapWhenHittable(app.buttons["brushPanel.textureOption.paperGrain"], "Paper Grain")
        XCTAssertTrue(app.sliders["brushPanel.textureTile"].waitForExistence(timeout: 5))
        for id in ["brushPanel.textureTile", "brushPanel.textureDepth"] {
            assertExactlyOne(app, id, "a brush with a texture on it")
        }
    }

    /// The assertion the test above is made of. A count rather than `exists`, for the reason that
    /// test's own note gives.
    private func assertExactlyOne(_ app: XCUIApplication, _ identifier: String, _ state: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let matches = app.descendants(matching: .any).matching(identifier: identifier).count
        XCTAssertEqual(matches, 1,
                       "`\(identifier)` resolves to \(matches) elements in \(state). "
                       + (matches == 0
                          ? "It is missing, so every test that names it is asserting nothing."
                          : "More than one is the container-identifier trap: an identifier on a "
                            + "SwiftUI container is inherited by every descendant, so the controls "
                            + "underneath it become unaddressable while the screen still works by hand."),
                       file: file, line: line)
    }

    // MARK: - BRUSH.md §8.6 — the owner's own Rough Ink, reached and drawn with

    /// **The tune-and-extract loop's last step, driven rather than asserted.** §8.6's Rough Ink is
    /// now the brush the owner tuned on their iPad, and every other check of that claim is a model
    /// comparison against their bytes. This one starts from a device with no library file, walks the
    /// menu a finger's way to it, and draws.
    ///
    /// **The failure it exists to catch is the shape CLAUDE.md's "a feature is not finished" section
    /// describes**: their brush is a **3.4 pt** nib at spacing **0.01** where the shipped one was an
    /// 11 pt triangle at 0.045, and every other check of the extraction compares two `Brush` values —
    /// which are equal whether or not the numbers in them reach the ink.
    ///
    /// Roughness is a changing silhouette, not a particular width or standard deviation. Compare
    /// every pixel column inside the two strokes' end caps: the plain nib's profile is constant,
    /// while the owner's nib draws multiple nonzero widths at its own size with per-stroke randomness.
    func testTheOwnersRoughInkIsReachableFromAColdStartAndDrawsRough() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        XCTAssertTrue(launchCold(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // The 5 pt default, as the operand to compare theirs against — an assertion that their
        // stroke "has width" would pass on any brush at all.
        let defaultY = 0.30, roughY = 0.55
        drawLine(on: canvas, from: CGVector(dx: 0.30, dy: defaultY), to: CGVector(dx: 0.70, dy: defaultY))

        openBrushMenu(app)
        tapWhenHittable(app.buttons["brushPanel.group.Inking"], "The Inking group row")
        let rough = app.buttons["brushPanel.brush.Rough Ink"]
        XCTAssertTrue(rough.waitForExistence(timeout: 5),
                      "Rough Ink must still be a row in Inking — this pass changed its values, not "
                      + "its name or its group")
        tapWhenHittable(rough, "Rough Ink's row")
        XCTAssertTrue(rough.isSelected, "…and one tap selects it")
        app.buttons["toolbar.brushButton"].tap()
        XCTAssertTrue(app.scrollViews["brushPanel.groupList"].waitForNonExistence(timeout: 3))

        drawLine(on: canvas, from: CGVector(dx: 0.30, dy: roughY), to: CGVector(dx: 0.70, dy: roughY))
        attachScreenshot(XCUIScreen.main, "owner-rough-ink")

        let plain = try inkedRowCounts(of: canvas, band: defaultY, halfBand: 0.03)
        let roughProfile = try inkedRowCounts(of: canvas, band: roughY, halfBand: 0.03)

        XCTAssertGreaterThan(plain.reduce(0, +), 0, "PREMISE: the default brush marks the paper")
        XCTAssertGreaterThan(roughProfile.reduce(0, +), 0,
                             "The owner's Rough Ink has to reach the paper. Zero here is the whole "
                             + "point of driving it: a 3.4 pt nib whose dab size or density came "
                             + "across wrong lays nothing, and every model test still passes")

        XCTAssertEqual(Set(plain).count, 1,
                       "PREMISE: the plain nib draws a constant nonzero width — profile \(plain)")
        XCTAssertGreaterThan(Set(roughProfile.filter { $0 > 0 }).count, 1,
                             "Their Rough Ink must draw multiple nonzero widths: its scatter, angle "
                             + "jitter and density must reach the ink, not only the stored brush — "
                             + "profile \(roughProfile)")
    }

    /// Inked rows in every physical pixel column of the stroke's interior, from one screenshot.
    /// Reading the complete interval keeps narrow edge changes from falling between sparse probes.
    private func inkedRowCounts(of element: XCUIElement, band: Double, halfBand: Double,
                                fromDX: Double = 0.32, toDX: Double = 0.68) throws -> [Int] {
        let picture = try XCTUnwrap(ScreenshotPixels(element.screenshot().image))
        let width = picture.width, height = picture.height
        let low = max(Int((band - halfBand) * Double(height)), 0)
        let high = min(Int((band + halfBand) * Double(height)), height - 1)
        let first = min(max(Int(fromDX * Double(width)), 0), width - 1)
        let last = min(max(Int(toDX * Double(width)), 0), width - 1)
        return (first...last).map { column in
            let dx = (Double(column) + 0.5) / Double(width)
            return (low...high).count { row in
                let pixel = picture.pixel(normalizedX: dx, normalizedY: (Double(row) + 0.5) / Double(height))
                return !(pixel.r > 240 && pixel.g > 240 && pixel.b > 240)
            }
        }
    }
}
