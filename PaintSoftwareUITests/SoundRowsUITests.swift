import XCTest

/// **A shot's sound rows, from a cold start** — FILM_AND_SOUND.md §6's F4b gate: a sound imported into a new
/// document shows as a row below the layers with its waveform drawn, its head cropped by a drag on its edge,
/// its card (volume, fades) docked by a tap, and it plays.
///
/// The file arrives through `-uiTestSeedSound` — the verb Add → Import Sound calls, the Files picker being
/// another process (`SoundImportUITests`). On the owner's iPad: landscape, 1080×810.
final class SoundRowsUITests: PaintUITestCase {

    /// `start <frame> end <frame>[ waveform]`, the clip element's value.
    private func clipFrames(_ clip: XCUIElement) -> (start: Double, end: Double, waveform: Bool)? {
        guard let value = clip.value as? String else { return nil }
        let parts = value.split(separator: " ")
        guard parts.count >= 4, parts[0] == "start", parts[2] == "end",
              let start = Double(parts[1]), let end = Double(parts[3]) else { return nil }
        return (start, end, parts.count > 4 && parts[4] == "waveform")
    }

    private func waitFor(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    func testAnImportedSoundIsARowBelowTheLayersThatCropsDocksItsCardAndPlays() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedSound"]
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "Gallery → New Canvas → Create must land in the editor")

        // The row: named below the layers, never in the Layers panel.
        let name = app.staticTexts["timeline.soundName.Sound 1"]
        XCTAssertTrue(name.waitForExistence(timeout: 15), "the import's row is named on the timeline")
        let layerName = app.staticTexts["timeline.layerName.0"]
        XCTAssertTrue(layerName.exists)
        XCTAssertGreaterThan(name.frame.minY, layerName.frame.maxY, "the sound row is below the layers (12A)")

        let clip = app.descendants(matching: .any)["timeline.soundClip.0.0"]
        XCTAssertTrue(clip.waitForExistence(timeout: 10), "its clip is on the track")
        XCTAssertTrue(waitFor(15) { self.clipFrames(clip)?.waveform == true },
                      "the waveform is read off main and drawn (value: \(String(describing: clip.value)))")
        let before = try XCTUnwrap(clipFrames(clip))
        XCTAssertEqual(before.start, 0, accuracy: 0.001, "it landed on the playhead's frame")
        XCTAssertGreaterThanOrEqual(before.end - before.start, 10, "ten seconds is ten frames or more at any rate")

        // Crop the head: drag the clip's left edge right.
        let frame = clip.frame
        let head = clip.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 5, dy: frame.height / 2))
        head.press(forDuration: 0.05, thenDragTo: head.withOffset(CGVector(dx: 120, dy: 0)))
        XCTAssertTrue(waitFor(5) { (self.clipFrames(clip)?.start ?? 0) > 1 },
                      "a drag on the edge crops the head (value: \(String(describing: clip.value)))")
        let cropped = try XCTUnwrap(clipFrames(clip))
        XCTAssertEqual(cropped.end, before.end, accuracy: 0.001, "the tail stays where it was")
        XCTAssertEqual(cropped.start, cropped.start.rounded(), accuracy: 0.001, "the edge lands on a frame")

        // Pick it: its card docks.
        clip.tap()
        let volume = app.sliders["soundCard.volume"]
        XCTAssertTrue(volume.waitForExistence(timeout: 5), "a tap on the clip docks its volume and fades")
        XCTAssertTrue(app.sliders["soundCard.fadeIn"].exists)
        XCTAssertTrue(app.sliders["soundCard.fadeOut"].exists)
        XCTAssertTrue(clip.isSelected, "the clip reads as picked")
        attachScreenshot(app, "sound-row-cropped-card-docked")

        // Play: the sound device's presented samples advance.
        let play = app.buttons["timeline.playButton"]
        XCTAssertTrue(play.exists)
        play.tap()
        XCTAssertTrue(waitFor(15) { (play.value as? String)?.hasPrefix("sound ") == true },
                      "play sounds the cropped clip (value: \(String(describing: play.value)))")
        attachScreenshot(app, "sound-row-playing")
        play.tap()

        // Undo takes the crop back, one step.
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertTrue(waitFor(5) { (self.clipFrames(clip)?.start ?? -1) == 0 },
                      "one undo takes the crop back (value: \(String(describing: clip.value)))")
    }
}
