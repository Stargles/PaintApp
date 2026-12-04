import XCTest

/// **The artist's own bug report holds the layer stack** (TODO 21). From a brand-new document: Record My
/// Actions, add a layer, change its blend mode, change the selection, stop — then read the file the app
/// saved and find, in order, the stack the recording began with, the stack with the new layer, the stack
/// with its blend mode and the stack with the other layer active.
///
/// What the file holds, property for property, is `SceneRecordingLogicTests`' business; this is the
/// cold-start proof that the artist's own route — the Settings toggle, the layer panel, the options
/// panel — writes it, and that the written file is where the next worker will look.
final class SceneRecordingUITests: PaintUITestCase {

    /// The newest `recording-…jsonl` the app wrote since `date`, read from the simulator's own disk — the
    /// app and this runner share the host's file system, and the container's name is not known to the test.
    private func savedRecording(since date: Date) -> [[String: Any]]? {
        let environment = ProcessInfo.processInfo.environment
        guard let home = environment["SIMULATOR_HOST_HOME"], let udid = environment["SIMULATOR_UDID"] else { return nil }
        let containers = URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Developer/CoreSimulator/Devices/\(udid)/data/Containers/Data/Application")
        let found = ((try? FileManager.default.contentsOfDirectory(at: containers, includingPropertiesForKeys: nil)) ?? [])
            .flatMap { container -> [URL] in
                let folder = container.appendingPathComponent("Documents/Recordings")
                return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                    .filter { $0.lastPathComponent.hasPrefix("recording-") }
            }
            .filter { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) >= date }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard let url = found.last, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    func testARecordedSessionThatAddsALayerChangesABlendModeAndTheSelectionHoldsEachStack() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let began = Date().addingTimeInterval(-2)

        let settings = app.buttons["toolbar.settingsButton"]
        settings.tap()
        let toggle = app.buttons["recorder.toggle"]
        scrollSettings(app, to: toggle)
        tapWhenHittable(toggle, "Record my actions")
        XCTAssertEqual(toggle.label, "Stop recording actions")
        settings.tap()

        openLayerPanel(app)
        addValueLayerFromAddMenu(app)
        let upper = app.staticTexts["layerPanel.row.1"]
        XCTAssertTrue(upper.waitForExistence(timeout: 5), "PREMISE: the value layer landed")
        upper.tap()
        let blend = app.buttons["layerOptions.blendModeButton"]
        XCTAssertTrue(blend.waitForExistence(timeout: 5), "PREMISE: the options panel's Blend Mode row")
        blend.tap()
        app.buttons["layerOptions.blendMode.multiply"].tap()
        XCTAssertEqual(blend.value as? String, "multiply", "PREMISE: the blend mode changed on screen")
        let lower = app.staticTexts["layerPanel.row.0"]
        lower.tap()
        attachScreenshot(app, "recorded-session-layers")

        settings.tap()
        scrollSettings(app, to: toggle)
        tapWhenHittable(toggle, "Stop recording actions")
        XCTAssertEqual(toggle.label, "Record my actions")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'recording-'"))
            .firstMatch.waitForExistence(timeout: 5))

        let lines = try XCTUnwrap(savedRecording(since: began), "the saved recording is readable from the simulator's disk")
        let header = try XCTUnwrap(lines.first { $0["event"] as? String == "header" })
        let git = try XCTUnwrap(header["git"] as? String)
        XCTAssertFalse(git.isEmpty || git.hasPrefix("unavailable"), "the header names the commit the build is from: \(git)")
        XCTAssertNotNil(header["appLimitMiB"], "…and the memory limit the app runs under")
        let scenes = lines.filter { $0["event"] as? String == "scene" }
        func rows(_ scene: [String: Any]) -> [[String: Any]] { scene["layers"] as? [[String: Any]] ?? [] }
        XCTAssertEqual(scenes.first.map { rows($0).count }, 1, "the stack the recording began with: one layer")
        // Each step of the session is a snapshot of its own, in order — not only the stack it ended on.
        func index(after start: Int, _ match: ([String: Any]) -> Bool) -> Int? {
            scenes.indices.first { $0 > start && match(scenes[$0]) }
        }
        let added = index(after: 0) { rows($0).count == 2 && rows($0)[1]["blendMode"] as? String == "normal" && $0["currentLayerIndex"] as? Int == 1 }
        XCTAssertNotNil(added, "the stack with the added layer, active: \(scenes.map { rows($0).map { $0["blendMode"] ?? "" } })")
        let blended = index(after: added ?? 0) { rows($0).count == 2 && rows($0)[1]["blendMode"] as? String == "multiply" && $0["currentLayerIndex"] as? Int == 1 }
        XCTAssertNotNil(blended, "the stack with the changed blend mode, before the selection moved")
        let selected = index(after: blended ?? 0) { $0["currentLayerIndex"] as? Int == 0 && rows($0)[0]["active"] as? Bool == true }
        XCTAssertNotNil(selected, "the stack with the selection moved to the lower layer")
        let last = try XCTUnwrap(scenes.last)
        XCTAssertEqual(last["currentLayerIndex"] as? Int, 0, "the selection ends on the lower layer")
        XCTAssertEqual(rows(last).first?["active"] as? Bool, true)
        XCTAssertEqual(rows(last).last?["blendMode"] as? String, "multiply")
        XCTAssertFalse(lines.filter { $0["event"] as? String == "celTable" }.isEmpty)
        XCTAssertFalse(lines.filter { $0["event"] as? String == "tools" }.isEmpty)
        XCTAssertFalse(lines.filter { $0["event"] as? String == "canvasState" }.isEmpty, "the canvas's presentation is on the record")
    }

    /// The recorder rows are near the bottom. Scroll from the gutter outside the sliders.
    private func scrollSettings(_ app: XCUIApplication, to control: XCUIElement) {
        let menu = app.scrollViews.containing(.staticText, identifier: "Settings").firstMatch
        for _ in 0..<8 where !control.isHittable && menu.exists {
            let frame = menu.frame
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: frame.minX + 6, dy: frame.midY + frame.height * 0.35))
                .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: frame.minX + 6, dy: frame.midY - frame.height * 0.35)))
        }
    }
}
