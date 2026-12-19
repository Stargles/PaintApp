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
        // The device's own data folder, wherever this runner's device lives: a parallel clone is under XCTestDevices, not
        // CoreSimulator/Devices (the full suite runs on clones), but the runner's own home is inside it either way.
        var dataRoots = ["Library/Developer/CoreSimulator/Devices/\(udid)/data"].map {
            URL(fileURLWithPath: home).appendingPathComponent($0)
        }
        if let range = NSHomeDirectory().range(of: "/data/Containers/") {
            dataRoots.append(URL(fileURLWithPath: String(NSHomeDirectory()[..<range.lowerBound]) + "/data"))
        }
        let found = dataRoots.flatMap { root -> [URL] in
            let containers = root.appendingPathComponent("Containers/Data/Application")
            return (try? FileManager.default.contentsOfDirectory(at: containers, includingPropertiesForKeys: nil)) ?? []
        }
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

    func testManualRecordingIncludesTheStrokeDrawnBeforeStartAndTheNextOne() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        addVectorLayer(app)
        dragOnCanvas(app, from: CGVector(dx: 0.35, dy: 0.30), to: CGVector(dx: 0.55, dy: 0.32))
        let began = Date().addingTimeInterval(-2)
        let settings = app.buttons["toolbar.settingsButton"]
        let toggle = app.buttons["recorder.toggle"]
        settings.tap()
        scrollSettings(app, to: toggle)
        XCTAssertTrue(app.staticTexts["recorder.disclosure"].label.contains("drawings, audio and video"),
                      "Before recording, the artist sees what the shared file will contain")
        attachScreenshot(app, "recording-content-disclosure")
        tapWhenHittable(toggle, "Record my actions")
        settings.tap()
        dragOnCanvas(app, from: CGVector(dx: 0.35, dy: 0.36), to: CGVector(dx: 0.55, dy: 0.38))
        attachScreenshot(app, "recording-two-strokes")
        settings.tap()
        scrollSettings(app, to: toggle)
        attachScreenshot(app, "recording-stop")
        tapWhenHittable(toggle, "Stop recording actions")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'recording-'"))
            .firstMatch.waitForExistence(timeout: 5))
        scrollSettings(app, to: app.buttons["recorder.share"].firstMatch)
        attachScreenshot(app, "recording-share")
        let rows = try XCTUnwrap(savedRecording(since: began))
        var drawing = Data()
        var counts = [Int]()
        for row in rows {
            if row["event"] as? String == "projectChunk",
               (row["path"] as? String)?.hasPrefix("drawings/") == true {
                drawing.append(try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(row["bytes"] as? String))))
            }
            if row["event"] as? String == "projectRevision", !drawing.isEmpty {
                let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: drawing) as? [String: Any])
                let elements = try XCTUnwrap(payload["elements"] as? [[String: Any]])
                counts.append(elements.filter { $0["kind"] as? String == "stroke" }.count)
                drawing.removeAll()
            }
        }
        XCTAssertEqual(counts, [1, 2])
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

        // A vector layer with two strokes, then a rectangle loop around them and Move: the element
        // counts, the loop, the Move, the bar and the undo steps (TODO 21b).
        app.buttons["toolbar.layersButton"].tap()
        addVectorLayer(app)
        dragOnCanvas(app, from: CGVector(dx: 0.35, dy: 0.30), to: CGVector(dx: 0.55, dy: 0.32))
        dragOnCanvas(app, from: CGVector(dx: 0.35, dy: 0.36), to: CGVector(dx: 0.55, dy: 0.38))
        app.buttons["toolbar.selectButton"].tap()
        let rectangle = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5), "PREMISE: the Select panel offers Rectangle")
        rectangle.tap()
        dragOnCanvas(app, from: CGVector(dx: 0.28, dy: 0.24), to: CGVector(dx: 0.64, dy: 0.44))
        XCTAssertTrue(app.buttons["selectPanel.deselectButton"].waitForExistence(timeout: 5), "PREMISE: a loop is up")
        app.buttons["toolbar.moveButton"].tap()
        attachScreenshot(app, "recorded-session-move")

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
        let chosen = try XCTUnwrap(selected.map { scenes[$0] })
        XCTAssertEqual(rows(chosen).last?["blendMode"] as? String, "multiply")
        XCTAssertEqual(rows(try XCTUnwrap(scenes.last)).count, 3, "the stack ends with the vector layer added")
        XCTAssertFalse(lines.filter { $0["event"] as? String == "celTable" }.isEmpty)
        XCTAssertFalse(lines.filter { $0["event"] as? String == "tools" }.isEmpty)
        XCTAssertFalse(lines.filter { $0["event"] as? String == "canvasState" }.isEmpty, "the canvas's presentation is on the record")

        func events(_ name: String) -> [[String: Any]] { lines.filter { $0["event"] as? String == name } }
        let counts = events("elements").compactMap { ($0["cels"] as? [[String: Any]])?.first?["strokes"] as? Int }
        XCTAssertTrue(counts.contains(2), "the vector cel's two strokes are counted: \(counts)")
        let bars = events("bakeBar")
        XCTAssertTrue(bars.contains { $0["baker"] as? String == "live" && ($0["frames"] as? Int ?? 0) > 0 }, "\(bars)")
        let selections = events("selection")
        XCTAssertTrue(selections.contains { ($0["takes"] as? [[String: Any]])?.first?["elements"] as? Int == 2 }, "the loop takes both strokes")
        XCTAssertTrue(selections.contains { $0["moveElements"] as? Int == 2 && ($0["moveBounds"] as? [Double])?.count == 4 },
                      "the Move holds both strokes, with its bounds")
        let undos = events("undo").compactMap { $0["undo"] as? [[String: Any]] }
        XCTAssertTrue(undos.contains { steps in steps.filter { $0["label"] as? String == "brushStroke" }.count == 2 },
                      "both strokes are undo steps: \(undos.last ?? [])")
    }

    /// The recorder rows are near the bottom. Scroll from the gutter outside the sliders.
    private func scrollSettings(_ app: XCUIApplication, to control: XCUIElement) {
        let menu = app.scrollViews.containing(.staticText, identifier: "Settings").firstMatch
        // XCUITest calls the clipped edge hittable, then taps the canvas at (69,478).
        // Leave the full row inside Settings before touching it.
        for _ in 0..<8 where menu.exists {
            let frame = menu.frame
            if control.exists, control.isHittable, control.frame.minY >= frame.minY + 4, control.frame.maxY <= frame.maxY - 4 { return }
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: frame.minX + 6, dy: frame.midY + frame.height * 0.35))
                .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: frame.minX + 6, dy: frame.midY - frame.height * 0.35)))
        }
    }
}
