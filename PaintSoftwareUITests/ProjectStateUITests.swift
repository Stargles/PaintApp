import XCTest

/// A project whose files have not arrived and one a newer version of the app saved, met cold in the
/// gallery: what each tile says, what a tap does, and that neither offers to restore anything.
final class ProjectStateUITests: PaintUITestCase {
    private let damaged = "Damaged — tap to recover"
    private let notAvailable = "Not available yet"
    private let needsNewer = "Needs a newer app version"

    private func name(_ app: XCUIApplication, _ name: String) {
        let field = app.textFields["timeline.projectNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name + "\n")
    }

    private func tile(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    /// A tap on the tile raises an alert that says why, and leaves the gallery as it was.
    private func tapExplains(_ app: XCUIApplication, _ name: String, title: String, message: String) {
        tile(app, name).tap()
        let alert = app.alerts[title]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "a tap on \(name) says why it does not open")
        // An alert's complete message can exceed XCTest's 128-character identifier limit.
        let labels = alert.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains(message), labels.joined(separator: " | "))
        XCTAssertEqual(alert.buttons.allElementsBoundByIndex.map(\.label), ["OK"], "nothing to choose but OK")
        attachScreenshot(XCUIScreen.main, "tap-\(name)")
        alert.buttons["OK"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
    }

    private func menuOffersNoRestore(_ app: XCUIApplication, _ name: String) {
        app.buttons["gallery.tileMenu.\(name)"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5), "\(name)'s menu is open")
        XCTAssertFalse(app.buttons["Restore from Backup"].exists, "\(name): no restore is offered")
        XCTAssertFalse(app.buttons["Versions…"].exists, "\(name): no older version is offered")
        attachScreenshot(XCUIScreen.main, "menu-\(name)")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(app.buttons["Delete"].waitForNonExistence(timeout: 5))
    }

    func testProjectsThatCannotOpenYetSaySoAndOfferNoRestore() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetGallery"]
        XCTAssertTrue(launchIntoEditor(app))
        dragOnCanvas(app, from: CGVector(dx: 0.3, dy: 0.3), to: CGVector(dx: 0.5, dy: 0.3))
        name(app, "Waiting")
        saveEditorAndReturnToGallery(app, named: "Waiting")
        XCTAssertTrue(openNewCanvas(app))
        dragOnCanvas(app, from: CGVector(dx: 0.3, dy: 0.3), to: CGVector(dx: 0.5, dy: 0.3))
        name(app, "Later")
        saveEditorAndReturnToGallery(app, named: "Later")

        app.terminate()
        app.launchArguments = ["-simulateProjectNotDownloaded", "Waiting", "-simulateNewerProject", "Later"]
        app.launch()
        XCTAssertTrue(tile(app, "Waiting").waitForExistence(timeout: 15), "the project that has not arrived is listed")
        XCTAssertTrue(tile(app, "Later").exists, "and so is the newer one")
        attachScreenshot(XCUIScreen.main, "gallery")
        XCTAssertFalse(app.staticTexts[damaged].exists, "neither is called damaged")
        XCTAssertTrue(app.staticTexts[notAvailable].exists)
        XCTAssertTrue(app.staticTexts[needsNewer].exists)

        tapExplains(app, "Waiting", title: "Not Available Yet",
                    message: "“Waiting” can’t be read right now. If it is in iCloud Drive, it may still be "
                        + "downloading. Nothing in it has changed. Tap it again in a little while.")
        tapExplains(app, "Later", title: "Needs a Newer Version of the App",
                    message: "“Later” was saved by a newer version of the app, so this version can’t open it. "
                        + "Nothing in it has changed. Update the app to open it.")
        menuOffersNoRestore(app, "Waiting")
        menuOffersNoRestore(app, "Later")

        app.buttons["gallery.recentlyDeletedButton"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5), "Recently Deleted is open")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "gallery.trashRestore.")).count, 0,
                       "nothing was replaced")
        app.buttons["Done"].tap()

        // The files arrive while the app is away; the same tap then opens the project.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(tile(app, "Waiting").waitForExistence(timeout: 10))
        tile(app, "Waiting").tap()
        XCTAssertTrue(app.staticTexts["timeline.frameLabel"].waitForExistence(timeout: 15), "it opens once it has arrived")
        openLayerPanel(app)
        XCTAssertEqual(readVectorMarker(app, layerIndex: 0)?.strokes, 1, "with the stroke it was saved with")
        app.buttons["toolbar.layersButton"].tap()
        saveEditorAndReturnToGallery(app, named: "Waiting")
        XCTAssertFalse(app.staticTexts[notAvailable].exists, "and its tile is a normal one")
        XCTAssertTrue(app.staticTexts[needsNewer].exists, "the newer one still waits for its version")
        attachScreenshot(XCUIScreen.main, "arrived")
    }

    func testVideoStillDownloadingWaitsThenDrawsItsFirstFrame() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetGallery", "-uiTestSeedVideo"]
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        func drawsClip() -> Bool {
            waitForPixel(canvas, at: CGVector(dx: 0.5, dy: 0.4)) { pixel in
                [pixel.r, pixel.g, pixel.b].allSatisfy { abs(Int($0) - 40) <= 18 }
            } != nil
        }
        XCTAssertTrue(drawsClip(), "The seed's grey first frame is drawn")
        name(app, "Footage")
        saveEditorAndReturnToGallery(app, named: "Footage")
        app.terminate()
        app.launchArguments = ["-simulateVideoNotDownloaded", "Footage"]
        app.launch()
        XCTAssertTrue(tile(app, "Footage").waitForExistence(timeout: 15))
        attachScreenshot(XCUIScreen.main, "pending-video")
        XCTAssertTrue(app.staticTexts[notAvailable].exists)
        tapExplains(app, "Footage", title: "Not Available Yet",
                    message: "“Footage” can’t be read right now. If it is in iCloud Drive, it may still be "
                        + "downloading. Nothing in it has changed. Tap it again in a little while.")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        app.activate()
        tile(app, "Footage").tap()
        XCTAssertTrue(app.staticTexts["timeline.frameLabel"].waitForExistence(timeout: 15))
        XCTAssertTrue(drawsClip(), "After download, the actual clip opens and draws")
        attachScreenshot(XCUIScreen.main, "arrived-video")
    }

    func testRecoveryAfterATrashNameCollisionKeepsTheLatestDrawing() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetGallery"]
        XCTAssertTrue(launchIntoEditor(app))
        dragOnCanvas(app, from: CGVector(dx: 0.3, dy: 0.3), to: CGVector(dx: 0.5, dy: 0.3))
        name(app, "Harbour")
        saveEditorAndReturnToGallery(app, named: "Harbour").tap()
        XCTAssertTrue(app.staticTexts["timeline.frameLabel"].waitForExistence(timeout: 15))
        dragOnCanvas(app, from: CGVector(dx: 0.3, dy: 0.4), to: CGVector(dx: 0.5, dy: 0.4))
        saveEditorAndReturnToGallery(app, named: "Harbour")
        app.buttons["gallery.tileMenu.Harbour"].tap()
        app.buttons["Delete"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(tile(app, "Harbour").waitForNonExistence(timeout: 10))
        XCTAssertTrue(openNewCanvas(app))
        dragOnCanvas(app, from: CGVector(dx: 0.4, dy: 0.3), to: CGVector(dx: 0.4, dy: 0.5))
        name(app, "Harbour")
        saveEditorAndReturnToGallery(app, named: "Harbour")
        app.terminate()
        app.launchArguments = ["-simulateMissingTrashedDrawing"]
        app.launch()
        app.buttons["gallery.recentlyDeletedButton"].tap()
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "gallery.trashRestore.")).firstMatch.tap()
        app.alerts["Restored"].buttons["OK"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(tile(app, "Harbour 2").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[damaged].exists)
        attachScreenshot(XCUIScreen.main, "collision")
        tile(app, "Harbour 2").tap()
        XCTAssertTrue(app.staticTexts[damaged].waitForNonExistence(timeout: 10))
        attachScreenshot(XCUIScreen.main, "recovered")
        func openAndCheck(_ title: String, strokes: Int) throws {
            XCTAssertTrue(tile(app, title).waitForExistence(timeout: 10), "Recovery keeps the distinct title " + title)
            tile(app, title).tap()
            XCTAssertTrue(app.staticTexts["timeline.frameLabel"].waitForExistence(timeout: 15))
            openLayerPanel(app)
            XCTAssertEqual(try XCTUnwrap(readVectorMarker(app, layerIndex: 0)?.strokes), strokes)
            app.buttons["toolbar.layersButton"].tap()
            saveEditorAndReturnToGallery(app, named: title)
        }
        try openAndCheck("Harbour 2", strokes: 2)
        try openAndCheck("Harbour", strokes: 1)
        app.terminate()
        app.launchArguments = []
        app.launch()
        try openAndCheck("Harbour 2", strokes: 2)
        try openAndCheck("Harbour", strokes: 1)
        attachScreenshot(XCUIScreen.main, "cold-after-recovery")
    }
}
