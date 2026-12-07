import XCTest

/// **"Keep Baked Frames" in Settings** (SCHEDULER_DESIGN.md §7, owner rulings Q2 and FILM_AND_SOUND Q7): three options —
/// Off, Previews, All Frames — on *Previews* at a first launch, and the choice survives the app being quit and opened
/// again. (What each keeps, and where, is `KeptBakesLogicTests`' and `ShotPreviewLogicTests`' and has no screen.)
final class KeepBakedFramesUITests: PaintUITestCase {

    private func picker(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["toolbar.settingsButton"].tap()
        let picker = app.segmentedControls["settings.keptFramesPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "Settings lists Keep Baked Frames")
        return picker
    }

    private func selected(_ picker: XCUIElement) -> String? {
        ["Off", "Previews", "All Frames"].first { picker.buttons[$0].isSelected }
    }

    private func closeSettings(_ app: XCUIApplication) { app.buttons["toolbar.settingsButton"].tap() }

    private func relaunch(_ app: XCUIApplication) -> XCUIApplication {
        app.terminate()
        let again = XCUIApplication()   // no reset arguments: the setting is what the last run left
        again.launch()
        XCTAssertTrue(openNewCanvas(again), "setup: a new canvas after the relaunch")
        return again
    }

    func testKeepBakedFramesIsOnPreviewsAtFirstAndItsChoiceSurvivesARelaunch() throws {
        var app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        var row = picker(app)
        XCTAssertEqual(selected(row), "Previews", "default: previews on (Q7), full frames off (Q2)")
        row.buttons["All Frames"].tap()
        XCTAssertEqual(selected(row), "All Frames", "chosen")
        attachScreenshot(app, "keep-baked-frames-all")
        closeSettings(app)

        app = relaunch(app)
        row = picker(app)
        XCTAssertEqual(selected(row), "All Frames", "still All Frames after a relaunch")
        row.buttons["Off"].tap()
        XCTAssertEqual(selected(row), "Off", "turned off")
        closeSettings(app)

        app = relaunch(app)
        row = picker(app)
        XCTAssertEqual(selected(row), "Off", "still off after a relaunch")
        closeSettings(app)
    }
}
