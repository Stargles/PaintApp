import XCTest

/// **What the canvas holds at rest, by layer count** — SCHEDULER_DESIGN.md §6 S5's gate: the app's idle
/// footprint with eight layers within 10 MiB of five, and at most three layer pictures (`layers:` on
/// `canvas.host`: the merged picture under the active layer, the active layer's own, the merged picture
/// over it) whatever the count.
///
/// The footprint is the simulator's `phys_footprint`, sampled from the Mac (`SimFootprint`); run it with
/// `tools/sim-footprint-sampler.sh` writing the file `TEST_RUNNER_PLAYCHECK_FOOTPRINT_CSV` names. Without a
/// sampler the footprint half is skipped and the picture count is still asserted. Each test is its own
/// launch: the owner's 5000² scene shape (`OwnersScene`) at that many layers, baked, then ten seconds idle.
final class IdleLayerPicturesUITests: PaintUITestCase {

    func testFiveLayersAtRestHoldThreeLayerPictures() throws {
        try measureIdle(layers: 5)
    }

    func testEightLayersAtRestHoldThreeLayerPictures() throws {
        try measureIdle(layers: 8)
    }

    private func measureIdle(layers: Int) throws {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedPlainAnimation",
                                "-uiTestSeedAnimationShape", "\(layers)x\(OwnersScene.frames)",
                                "-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes),
                                "-uiTestContentsCensus"]
        XCTAssertTrue(launchIntoEditor(app, size: OwnersScene.canvasSize, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a 5000×5000 document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        waitForEveryFrameBaked(app)
        // At rest: nothing asked for, every answer landed.
        Thread.sleep(forTimeInterval: 3)
        var idle: [Double] = []
        let end = Date().addingTimeInterval(10)
        while Date() < end, let sample = SimFootprint.read(timeout: 3) { idle.append(sample.appMiB) }
        let pictures = readField(app, "layers:")
        let line = String(format: "IDLE layers=%d appIdleMax=%.0f appIdleMin=%.0f samples=%d", layers,
                          idle.max() ?? -1, idle.min() ?? -1, idle.count)
            + " layerPictures=\(pictures) budget=\(readField(app, "budget:")) r1late=\(readField(app, "r1late:"))"
            + " grants=\(readField(app, "grantsBy:"))"
        print(line)
        attachScreenshot(XCUIScreen.main, "idle-\(layers)-layers")
        let count = Int(pictures.split(separator: ",").first ?? "") ?? Int.max
        XCTAssertLessThanOrEqual(count, 3, "at rest the canvas holds the merged pictures and the active layer's, "
                                 + "whatever the layer count: \(line)")
    }
}
