import XCTest

/// The crash catcher from the artist's side. A run killed **while the app is in the foreground** is what a
/// display-server Jetsam looks like from inside the process, so the test draws, kills the app there, and
/// reopens it: a small notice says so, and Settings → Recordings lists a `crash-` file. The twin test ends
/// the app the way iOS ordinarily does — backgrounded, then reclaimed — and expects nothing.
///
/// The catcher is armed by `-uiTestCrashWatch` on the simulator (every other UI test relaunches by killing
/// the app, and must not raise a report each time). The decision and the files are
/// `UncleanExitLogicTests`'; this is the cold-start proof that an artist actually sees it.
final class CrashCatcherUITests: PaintUITestCase {

    private func armedApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestCrashWatch")
        return app
    }

    private func recordingNames(_ app: XCUIApplication, prefix: String) -> [String] {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix))
            .allElementsBoundByIndex.map(\.label)
    }

    private func openRecordingsList(_ app: XCUIApplication) {
        app.buttons["toolbar.settingsButton"].tap()
        let disclosure = app.buttons["recorder.recordingsDisclosure"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        if disclosure.value as? String != "expanded" { disclosure.tap() }
    }

    func testKillingTheAppInTheForegroundLeavesACrashReportAndAFadingNotice() throws {
        let app = armedApp()
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = visiblePaperRect(app, in: canvas)
        drawLine(on: canvas, from: onHost(paper, 0.25, 0.30), to: onHost(paper, 0.60, 0.30))
        XCTAssertNotNil(waitForPixel(canvas, at: onHost(paper, 0.40, 0.30), matches: { self.isInk($0) }))
        // One persist interval plus slack: the ring reaches disk every 5 s while events keep arriving.
        Thread.sleep(forTimeInterval: 7)
        app.terminate()

        app.launch()
        let notice = app.staticTexts["recorder.flightNotice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "the reopen notice appears on the gallery")
        XCTAssertTrue(notice.label.contains("didn't close cleanly"), notice.label)
        attachScreenshot(app, "crash-notice-on-reopen")
        let faded = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: notice)
        wait(for: [faded], timeout: 12)

        XCTAssertTrue(openNewCanvas(app))
        openRecordingsList(app)
        XCTAssertFalse(recordingNames(app, prefix: "crash-").isEmpty, "Settings → Recordings lists the crash report")
        attachScreenshot(app, "crash-report-in-recordings")
    }

    /// **An ordinary end reports nothing, and neither does an unarmed run's kill.**
    ///
    /// Whatever an earlier run left is settled first, so both claims are about this test's own runs: the
    /// first armed launch consumes the last mark (a report it raises is the earlier run's, and the reports
    /// listed then are the baseline), and a background end leaves the mark `away`. Then an **unarmed** run
    /// is killed in the foreground — what every other UI test does on its way out — and the next armed
    /// launch must not call it a crash; then the ordinary end, backgrounded and reclaimed.
    func testAnOrdinaryBackgroundEndReportsNothing() throws {
        let app = armedApp()
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        XCTAssertTrue(app.otherElements["canvas.host"].waitForExistence(timeout: 5))
        openRecordingsList(app)
        let baseline = recordingNames(app, prefix: "crash-").count
        endInTheBackground(app)

        let unarmed = XCUIApplication()
        unarmed.launch()
        XCTAssertTrue(unarmed.buttons["gallery.newCanvasButton"].waitForExistence(timeout: 10))
        unarmed.terminate()

        app.launch()
        XCTAssertTrue(app.buttons["gallery.newCanvasButton"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["recorder.flightNotice"].waitForExistence(timeout: 5),
                       "a run without the catcher armed was killed in the foreground — that is another test's kill, not this run's crash")

        XCTAssertTrue(openNewCanvas(app))
        endInTheBackground(app)
        app.launch()
        XCTAssertTrue(app.buttons["gallery.newCanvasButton"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["recorder.flightNotice"].waitForExistence(timeout: 5),
                       "a normal background end is not a crash")
        XCTAssertTrue(openNewCanvas(app))
        openRecordingsList(app)
        XCTAssertEqual(recordingNames(app, prefix: "crash-").count, baseline,
                       "neither end added a crash report to Settings → Recordings")
    }

    /// Home, then reclaimed: the way iOS ordinarily ends an app.
    private func endInTheBackground(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        Thread.sleep(forTimeInterval: 1)   // the marker write is a background task; let it land
        app.terminate()
    }
}
