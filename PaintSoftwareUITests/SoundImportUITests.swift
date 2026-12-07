import XCTest

/// **A shot's sound, from a cold start** — FILM_AND_SOUND.md §6's F4a gate.
///
/// The Files picker is system UI in another process (the photo picker's wall, `UITestSeeds.seedVideoIfRequested`),
/// so the file itself arrives through `-uiTestSeedSound`, which calls the verb Add → Import Sound calls on ten
/// seconds of silence. What a test can see is the door and the clock: the Add menu's *Import Sound* row opens
/// the picker, and while a document with sound plays, the sound device's presented samples (the play button's
/// accessibility value) advance — the clock the picture follows — and stop when play stops.
final class SoundImportUITests: PaintUITestCase {

    /// The play button's value while sound plays: `sound <presented samples>`, else `silent`.
    private func presentedSamples(_ play: XCUIElement) -> Int64? {
        guard let value = play.value as? String, value.hasPrefix("sound ") else { return nil }
        return Int64(value.dropFirst("sound ".count))
    }

    /// Polls until the play button reports presented samples, or nil after `timeout`.
    private func waitForPresentedSamples(_ play: XCUIElement, above floor: Int64 = -1, timeout: TimeInterval) -> Int64? {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if let samples = presentedSamples(play), samples > floor { return samples }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    /// **Add → Import Sound opens the iPad's Files picker** from a fresh document.
    func testImportSoundIsInTheAddMenuAndOpensTheFilesPicker() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app), "Gallery → New Canvas → Create must land in the editor")
        app.buttons["toolbar.addButton"].tap()
        let row = app.buttons["add.importSoundRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Import Sound is in the Add menu")
        XCTAssertTrue(app.buttons["add.insertVideoRow"].frame.maxY <= row.frame.minY + 1,
                      "Import Sound sits under Insert Video, beside the other media rows")
        attachScreenshot(app, "add-menu-import-sound")
        row.tap()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "the Files picker opened")
        attachScreenshot(app, "import-sound-files-picker")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5), "Cancel closes the picker")
    }

    /// **A document with sound plays it**: silent before play, the device's presented samples advancing while
    /// it plays, silent again once play stops.
    func testASeededSoundPlaysAndItsPresentedSamplesAdvance() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedSound"]
        XCTAssertTrue(launchIntoEditor(app), "Gallery → New Canvas → Create must land in the editor")
        let play = app.buttons["timeline.playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertEqual(play.value as? String, "silent", "no sound device runs before play")

        play.tap()
        let first = waitForPresentedSamples(play, timeout: 15)
        XCTAssertNotNil(first, "playing a document with sound starts the sound device (value: \(String(describing: play.value)))")
        let later = waitForPresentedSamples(play, above: first ?? .max, timeout: 10)
        XCTAssertNotNil(later, "the presented samples advance while it plays (first \(String(describing: first)))")
        attachScreenshot(app, "playing-with-sound")
        print("SOUND-IMPORT presented first=\(String(describing: first)) later=\(String(describing: later))")

        play.tap()
        let stopped = NSPredicate(format: "value == %@", "silent")
        let wait = XCTNSPredicateExpectation(predicate: stopped, object: play)
        XCTAssertEqual(XCTWaiter().wait(for: [wait], timeout: 5), .completed, "stopping play stops the sound device")
    }
}
