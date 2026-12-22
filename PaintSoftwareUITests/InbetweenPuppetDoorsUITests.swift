import XCTest
import UIKit

/// Puppet on a live in-between, and the doors out of it: another layer picked with the pins up, and
/// the Gallery tapped while Done's bend is still being worked out. A new document seeded with two
/// source drawings whose in-between is a straight mouth; the bend makes it a smile.
final class InbetweenPuppetDoorsUITests: PaintUITestCase {
    private struct Scene {
        let app: XCUIApplication
        let canvas: XCUIElement
        let slider: XCUIElement
    }

    private func openSmile(_ extraArguments: [String] = []) throws -> Scene {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedInbetween", "smile"] + extraArguments
        XCTAssertTrue(launchIntoEditor(app, size: CGSize(width: 512, height: 512)), "new drawing")
        app.buttons["timeline.onionSkinToggle"].tap()
        app.buttons["interpolate.generate"].tap()
        let slider = app.sliders["interpolate.tSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "Generate made the in-between")
        return Scene(app: app, canvas: app.otherElements["canvas.host"], slider: slider)
    }

    /// Ink at the middle of the mouth where a smile has it (0.42) and not where the straight line is
    /// (0.35), or the other way round, once the canvas shows it.
    private func assertMouth(_ scene: Scene, smiling: Bool, _ what: String,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        let paper = paperRect(in: scene.canvas)
        let end = Date().addingTimeInterval(8)
        repeat {
            let probe = try inkProbe(scene.canvas)
            func ink(_ y: Double) -> Bool {
                stride(from: -0.018, through: 0.018, by: 0.002).contains { dy in
                    let p = onHost(paper, 0.50, y + dy)
                    return probe(p.dx, p.dy)
                }
            }
            if ink(0.42) == smiling && ink(0.35) != smiling { return }
        } while Date() < end
        attachScreenshot(XCUIScreen.main, "mouth-\(line)")
        XCTFail("\(what): expected the mouth \(smiling ? "smiling" : "straight")", file: file, line: line)
    }

    /// Four pins round the mouth and one dropped on it and dragged down in the same touch.
    private func bendTheMouth(_ scene: Scene) {
        let paper = paperRect(in: scene.canvas)
        func at(_ x: Double, _ y: Double) -> XCUICoordinate {
            scene.canvas.coordinate(withNormalizedOffset: onHost(paper, x, y))
        }
        scene.app.buttons["interpolate.puppet"].tap()
        XCTAssertTrue(scene.app.buttons["interpolate.applyPuppet"].waitForExistence(timeout: 5), "Puppet is open")
        at(0.435, 0.25).tap()
        at(0.565, 0.25).tap()
        at(0.42, 0.33).tap()
        at(0.58, 0.33).tap()
        at(0.50, 0.35).press(forDuration: 0.08, thenDragTo: at(0.50, 0.42))
    }

    /// E1: with the pins up and Done not pressed, the artist picks another layer in the timeline.
    /// Puppet is put down as it is on an ordinary drawing's Move: the pins and their card go, and the
    /// bend is on the in-between as one step.
    func testPickingAnotherLayerPutsPuppetDown() throws {
        let scene = try openSmile()
        let app = scene.app
        let names = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'timeline.layerName.'"))
        let inbetweenLayer = names.count - 1
        XCTAssertGreaterThanOrEqual(inbetweenLayer, 1, "PREMISE: the seeded in-between has a layer below it")
        bendTheMouth(scene)
        try assertMouth(scene, smiling: true, "the pins bent the live in-between")
        attachScreenshot(XCUIScreen.main, "pins-up")

        app.staticTexts["timeline.layerName.0"].tap()
        XCTAssertTrue(app.buttons["interpolate.applyPuppet"].waitForNonExistence(timeout: 5),
                      "Puppet's Done is gone once the artist is on another layer")
        XCTAssertFalse(app.sliders["sideToolbar.puppetStiffnessSlider"].exists, "Puppet's stiffness is gone")
        attachScreenshot(XCUIScreen.main, "another-layer")

        app.staticTexts["timeline.layerName.\(inbetweenLayer)"].tap()
        XCTAssertTrue(scene.slider.waitForExistence(timeout: 5), "back on the in-between")
        XCTAssertFalse(app.buttons["interpolate.applyPuppet"].exists, "the pins did not come back")
        try assertMouth(scene, smiling: true, "the bend landed on the in-between it was made on")
        attachScreenshot(XCUIScreen.main, "back-on-the-inbetween")
        app.buttons["sideToolbar.undoButton"].tap()
        try assertMouth(scene, smiling: false, "the bend was one step")
    }

    /// E5: Done, then the Gallery at once, while the lane is still working out the settled bend
    /// ("Applying bend…"). The save waits for it; reopened, the scene shows the smile.
    func testGalleryRightAfterDoneSavesTheSettledBend() throws {
        let scene = try openSmile(["-uiTestSlowPuppetMillis", "3000"])
        let app = scene.app
        let name = "Bend " + UUID().uuidString.prefix(8)
        let nameField = app.textFields["timeline.projectNameField"]
        nameField.tap()
        nameField.typeText(name + "\n")
        bendTheMouth(scene)
        app.buttons["interpolate.applyPuppet"].tap()
        attachScreenshot(XCUIScreen.main, "applying-bend")
        app.buttons["toolbar.galleryButton"].tap()
        let tile = app.staticTexts.matching(NSPredicate(format: "label == %@", name)).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 60), "the save waited for the bend, then the gallery opened")

        app.terminate(); app.launchArguments = []; app.launch()
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "the saved scene")
        tile.tap()
        XCTAssertTrue(scene.canvas.waitForExistence(timeout: 15), "the saved scene opens")
        app.buttons["timeline.interpolateButton"].tap()
        XCTAssertTrue(scene.slider.waitForExistence(timeout: 5), "Interpolate exposes the saved in-between")
        try assertMouth(scene, smiling: true, "the reopened scene keeps the bend Done asked for")
        attachScreenshot(XCUIScreen.main, "reopened")
    }

    /// A scene the previous build wrote — its in-between recipe and every version in Backups in the old
    /// format — met cold by this build after it has already run once: as a library copied in, synced or
    /// left by an older build is. It is listed, not damaged, nothing goes to Recently Deleted, and it
    /// opens with its in-between on the canvas.
    func testSceneFromThePreviousBuildOpensWithItsInbetween() throws {
        let scene = try openSmile()
        let app = scene.app
        let name = "Old " + UUID().uuidString.prefix(8)
        let nameField = app.textFields["timeline.projectNameField"]
        nameField.tap()
        nameField.typeText(name + "\n")
        try assertMouth(scene, smiling: false, "PREMISE: the generated in-between is on screen")
        attachScreenshot(XCUIScreen.main, "before-save")
        app.buttons["toolbar.galleryButton"].tap()
        let tile = app.staticTexts.matching(NSPredicate(format: "label == %@", name)).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 60), "saved")

        app.terminate(); app.launchArguments = ["-simulatePreviousRecipeFormat"]; app.launch()
        XCTAssertTrue(tile.waitForExistence(timeout: 15), "the old scene is listed")
        XCTAssertFalse(app.staticTexts["Damaged — tap to recover"].exists, "it is not taken for damaged")
        attachScreenshot(XCUIScreen.main, "gallery")
        app.buttons["gallery.recentlyDeletedButton"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5), "Recently Deleted is open")
        let trashed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "gallery.trashRestore."))
        XCTAssertEqual(trashed.count, 0, "nothing was replaced")
        attachScreenshot(XCUIScreen.main, "recently-deleted")
        app.buttons["Done"].tap()
        tile.tap()
        XCTAssertTrue(scene.canvas.waitForExistence(timeout: 15), "the old scene opens")
        app.buttons["timeline.interpolateButton"].tap()
        XCTAssertTrue(scene.slider.waitForExistence(timeout: 5), "with its in-between")
        try assertMouth(scene, smiling: false, "the in-between the previous build saved")
        attachScreenshot(XCUIScreen.main, "reopened")
    }
}
