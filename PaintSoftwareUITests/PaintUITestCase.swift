import XCTest

/// Test-runner messages for explicitly staged storage UI tests. The external observer owns all
/// app-container changes; only nonce-bound requests and observations live in the runner sandbox.
struct ExternalUIStage {
    let nonce: String
    private let context: String?
    private let directory: URL

    init(nonce: String, directoryPrefix: String, context: String? = nil) throws {
        self.nonce = nonce
        self.context = context
        let files = FileManager.default
        directory = try XCTUnwrap(files.urls(for: .documentDirectory, in: .userDomainMask).first)
            .appendingPathComponent("\(directoryPrefix)-\(nonce)", isDirectory: true)
        XCTAssertFalse(files.fileExists(atPath: directory.path), "PREMISE: no stale runner acknowledgements")
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    private func payload(for phase: String) -> Data {
        Data("\(nonce)|\(phase)\(context.map { "|" + $0 } ?? "")\n".utf8)
    }

    func announce(_ phase: String) throws {
        let url = directory.appendingPathComponent("\(phase).txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "PREMISE: each runner phase is published once")
        try payload(for: phase).write(to: url, options: .atomic)
    }

    func awaitMessage(_ name: String, app: XCUIApplication? = nil) throws -> (data: Data?, foreground: Bool) {
        let url = directory.appendingPathComponent(name)
        let deadline = Date().addingTimeInterval(30)
        var foreground = true
        while Date() < deadline {
            if let app { foreground = foreground && app.state == .runningForeground }
            if FileManager.default.fileExists(atPath: url.path) {
                return (try Data(contentsOf: url), foreground)
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return (nil, foreground)
    }

    func awaitAcknowledgement(_ phase: String, app: XCUIApplication) throws -> (arrived: Bool, foreground: Bool) {
        let result = try awaitMessage("\(phase).ack", app: app)
        return (result.data == payload(for: phase), result.foreground)
    }
}

/// Shared setup and helpers for the XCUITest suites. Split out of the original
/// single PaintSoftwareUITests class so the ~60 UI tests live in several classes:
/// XCTest parallelises by class, so one class meant one worker and no speedup.
///
/// Helpers are internal rather than private only because subclasses now live in
/// other files; they are otherwise unchanged.
class PaintUITestCase: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
        // **Every test starts in the suite's orientation, whatever the simulator was left in** — the
        // owner's iPad held landscape (1080 × 810) unless `PAINT_TEST_ORIENTATION` says otherwise. The
        // pixel probes read a screenshot's displayed coordinate system. A test cannot be trusted to put
        // the device back itself: with `continueAfterFailure` off, a failed assertion raises and Swift
        // runs no `defer` through it. A test that needs another orientation sets it and leaves the
        // restoring to this line.
        XCUIDevice.shared.orientation = try Self.suiteOrientation()
    }

    /// **The orientation every UI test starts in (owner, Dec 9: the ship suite runs the way he holds the
    /// iPad).** `PAINT_TEST_ORIENTATION` in the runner's environment — `landscape` (the default, and what
    /// `tools/sim-ship-test.sh full` files) or `portrait`; `xcodebuild` hands the runner
    /// `TEST_RUNNER_PAINT_TEST_ORIENTATION` under that name. Anything else fails the test rather than
    /// running it in an orientation nobody asked for.
    static func suiteOrientation() throws -> UIDeviceOrientation {
        switch ProcessInfo.processInfo.environment["PAINT_TEST_ORIENTATION"] ?? "" {
        case "", "landscape": return .landscapeLeft
        case "portrait": return .portrait
        case let other:
            throw NSError(domain: "PaintUITestCase", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "PAINT_TEST_ORIENTATION=\(other): expected landscape or portrait"])
        }
    }

    /// Whether this test has launched the app through `launchIntoEditor` yet — XCTest makes a fresh
    /// instance per test method, so this is per test. See `launchIntoEditor` for what it gates.
    private var hasLaunchedIntoEditor = false

    /// "off" / "rest" / "live" / "stroke" — which rendering path the live canvas is on, published on
    /// `canvas.host`'s label from `SandwichPresentation`.
    ///
    /// The label carries a second, space-separated field (`entries:`) that `midStrokeEntries` reads;
    /// only the first token is the state.
    ///
    /// **Here rather than in one suite** since RENDER.md stage 4d: "rest" now means *the bake for
    /// this frame has landed*, so it is the answer two suites ask for rather than one.
    func sandwichState(_ app: XCUIApplication) -> String {
        let label = app.otherElements["canvas.host"].label
        guard let first = label.split(separator: " ").first, first.hasPrefix("sandwich:") else {
            return "?(\(label))"
        }
        return String(first.dropFirst("sandwich:".count))
    }

    /// Waits until the canvas reports `state`, and asserts it got there.
    ///
    /// **Every assertion that the canvas is at "rest" is a wait since RENDER.md stage 4d**, and the
    /// reason is the same one `waitForPixel` already gives for pixels: the picture at rest is now the
    /// **baked** frame, produced by `FrameBaker` on a `.utility` queue and read back off disk, so
    /// lift no longer snaps the canvas back inside the same turn. §2.13 rules that acceptable in the
    /// owner's own words — *"a canvas that shows the previous composite for a split second after
    /// pen-up is acceptable, provided the main thread never freezes"* — and MEASURED on the iOS 26.5
    /// simulator at the app's default 2048² canvas it is **0.40 s after a stroke and 0.024 s after a
    /// frame step**. An instant `XCTAssertEqual` against "rest" is therefore a race that reads as a
    /// broken renderer; it fails with "stroke", which is exactly what a bake that never arrived also
    /// looks like.
    ///
    /// **"off" is not waited for and must not be**: disengaging is synchronous (it is a branch in
    /// `updateSandwich`, not a composite), so a wait there would hide a canvas that took a moment to
    /// give up the compositor.
    @discardableResult
    func waitForSandwichState(_ app: XCUIApplication, _ state: String,
                              timeout: TimeInterval = 20,
                              _ message: String = "",
                              file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if sandwichState(app) == state { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTFail("The canvas never reached \"\(state)\" (it is \"\(sandwichState(app))\"). \(message)",
                file: file, line: line)
        return false
    }

    /// **Waits until the bake of what the canvas holds now is the picture on screen** (`baked:1`). Since
    /// S5 every document rests on the bake, so `sandwich:rest` is reached at once — over the previous whole
    /// picture until this one lands — and a premise that "the bake landed" has to wait for this instead.
    @discardableResult
    func waitForTheBakeOnScreen(_ app: XCUIApplication, timeout: TimeInterval = 30, _ message: String = "",
                                file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if readField(app, "baked:") == "1" { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTFail("The bake of the canvas's content never reached the screen (\(app.otherElements["canvas.host"].label.prefix(240))). \(message)",
                file: file, line: line)
        return false
    }

    /// Picks `item` in the layer's Blend Mode menu and closes the panel — `setBlendMode`'s path, for an item that opens an effect's bar (TODO (18)), with
    /// the close found by `firstMatch` because an effect opens its own bar with a close of the same name.
    func pickLayerBlendMode(_ app: XCUIApplication, layerIndex: Int, _ item: String) {
        openLayerPanel(app)
        let row = app.staticTexts["layerPanel.row.\(layerIndex)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "setup: layer row \(layerIndex)")
        row.tap()
        row.tap()
        let menu = app.buttons["layerOptions.blendModeButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "setup: the Blend Mode menu")
        menu.tap()
        let entry = app.buttons["layerOptions.blendMode.\(item)"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "setup: the menu lists \(item)")
        entry.tap()
        let close = app.buttons["layerOptions.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "setup: the options close")
        close.tap()
        app.buttons["toolbar.layersButton"].tap()
    }

    /// Sets the active layer's blend mode through the options panel, leaving the panel closed.
    ///
    /// Shared for `sandwichState`'s reason: a blending leaf is the cheapest document Core Animation
    /// cannot draw, so it is how any suite gets the compositor — and now the bake — onto the canvas.
    func setBlendMode(_ app: XCUIApplication, layerIndex: Int, to mode: String) {
        openLayerPanel(app)
        let row = app.staticTexts["layerPanel.row.\(layerIndex)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap() // select
        row.tap() // open options
        app.buttons["layerOptions.blendModeButton"].tap()
        let item = app.buttons["layerOptions.blendMode.\(mode)"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        app.buttons["layerOptions.close"].tap()
        app.buttons["toolbar.layersButton"].tap()
    }

    // MARK: - The timeline's baked-frame bar

    /// `timeline.bakeBar` — its accessibility value is `TimelineBakeBar.encode`'s string, and `""` is a
    /// scene whose every frame is baked.
    func bakeBar(_ app: XCUIApplication) -> XCUIElement {
        app.otherElements["timeline.bakeBar"]
    }

    func bakeBarValue(_ app: XCUIApplication) -> String {
        bakeBar(app).value as? String ?? "?"
    }

    /// Polls until the bar's value satisfies `predicate`, and returns the value that satisfied it.
    ///
    /// A deadline rather than an instant read, for `waitForSandwichState`'s reason: the bar clears
    /// on `FrameBaker`'s frame-finished callback, which arrives when a `.utility` worker has written
    /// a file, and it is throttled to ten updates a second on top of that
    /// (`TimelineBakeBar.refreshInterval`). No sleep in the loop — the window this is hunting is a
    /// few hundred milliseconds and an XCUITest query already costs tens of them.
    @discardableResult
    func waitForBakeBar(_ app: XCUIApplication, timeout: TimeInterval = 30,
                        where predicate: (String) -> Bool) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let value = bakeBarValue(app)
            if predicate(value) { return value }
        }
        return nil
    }

    /// Gallery -> New Canvas -> Create Canvas (default 2048x2048, or `size`), landing in the editor.
    /// Also serves as the regression test for the launch-time freeze: if that bug ever
    /// comes back, `waitForExistence` below times out and the test fails.
    @discardableResult
    func launchIntoEditor(_ app: XCUIApplication, size: CGSize? = nil,
                          orientationBeforeCreatingCanvas: UIDeviceOrientation? = nil) -> Bool {
        // The app-wide preferences outlive a launch — Fingers Can Paint, Render Resolution, the gallery
        // folder (`AppSettings`) — and a test that opens a new document wants the defaults, not
        // whatever the last test left. A scene's own tools start at the defaults in every new one.
        if !app.launchArguments.contains("-resetEditorPreferences") {
            app.launchArguments.append("-resetEditorPreferences")
        }
        // **And so does the brush library, which is a file the brush editor writes** — `setBrushSize`
        // does, from fourteen suites — and whose edited default the next launch adopts
        // (`CanvasManager.adoptLibrarySelections`). Without this, every later test on the simulator
        // draws with the last editor test's brush: MEASURED 2026-09-25, `ColorWheelsUITests`' 0.9
        // size turned three unrelated tests red that each pass alone. Only a test's *first* launch:
        // relaunching inside one test is how `BrushEditorUITests` proves an edit outlives the process.
        if !hasLaunchedIntoEditor && !app.launchArguments.contains("-resetBrushLibrary") {
            app.launchArguments.append("-resetBrushLibrary")
        }
        hasLaunchedIntoEditor = true
        app.launch()
        // A fresh canvas captures its initial viewport centre. Orient the launched gallery first
        // when a caller needs a centred landscape canvas, rather than turning an existing drawing.
        if let orientationBeforeCreatingCanvas {
            rotateDevice(app, to: orientationBeforeCreatingCanvas)
        }
        return openNewCanvas(app, size: size)
    }

    /// Gallery -> New Canvas -> Create Canvas, landing in the editor: the half of `launchIntoEditor`
    /// after the launch, for a test that relaunches under launch arguments of its own. `size` is typed
    /// into the picker's fields; nil keeps its default.
    @discardableResult
    func openNewCanvas(_ app: XCUIApplication, size: CGSize? = nil) -> Bool {
        let newCanvas = app.buttons["gallery.newCanvasButton"]
        // XCTest delays its first poll even when the control is already present.
        // Check once now, keeping the full wait for a slow launch or transition.
        guard newCanvas.exists || newCanvas.waitForExistence(timeout: 10) else { return false }
        newCanvas.tap()

        let createButton = app.buttons["sizePicker.createButton"]
        guard createButton.exists || createButton.waitForExistence(timeout: 10) else { return false }
        if let size {
            setField(app.textFields["sizePicker.widthField"], to: String(Int(size.width)))
            setField(app.textFields["sizePicker.heightField"], to: String(Int(size.height)))
            // On the owner's iPad the number pad floats over the sheet, and the first tap outside it only puts it away:
            // Create's tap was spent so and the editor never opened (Release, Dec 8). Put it away on a plain label first.
            app.staticTexts["Presets"].tap()
        }
        createButton.tap()

        let frameLabel = app.staticTexts["timeline.frameLabel"]
        return frameLabel.exists || frameLabel.waitForExistence(timeout: 10)
    }

    /// Types `value` into `field` in place of what it holds. Cleared one `delete` at a time: the size
    /// picker's and the resize sheet's fields raise a number pad, and the stream's address field a
    /// keyboard, and neither has a select-all.
    ///
    /// The tap is repeated until the field holds the keyboard focus: on the owner's iPad (Release, Dec 8) the tap on the
    /// size picker's height field, made right after typing the width, left the focus on the width field, and typing then
    /// failed with "Neither element nor any descendant has keyboard focus" — a simulator, with its hardware keyboard, never
    /// showed it.
    func setField(_ field: XCUIElement, to value: String) {
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<3 {
            field.tap()
            if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: field)], timeout: 2) == .completed { break }
        }
        let currentLength = (field.value as? String)?.count ?? 0
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentLength) + value)
    }

    /// Opens the Fill panel and answers whether it came up. The tool's button selects the tool on a first
    /// tap and opens the panel on the second, and a launch that restored the Fill tool opens it on the
    /// first — so the second tap is made only if the panel is not up after the first.
    @discardableResult
    func openFillPanel(_ app: XCUIApplication) -> Bool {
        let fillButton = app.buttons["toolbar.fillButton"]
        guard fillButton.waitForExistence(timeout: 5) else { return false }
        let panel = app.sliders["fillPanel.edgeOverlapSlider"]
        fillButton.tap()
        if panel.waitForExistence(timeout: 2) { return true }
        fillButton.tap()
        return panel.waitForExistence(timeout: 5)
    }

    /// Brings a control of the open fill panel into view. The panel is a scroll view of its own that
    /// holds more than its height, and **a swipe has to start on it** — one aimed at "the first scroll
    /// view" lands on the canvas, where a drag is the fill tool's own Gap Closing gesture.
    ///
    /// **Anchored on the scroll view's own frame, and in its left gutter.** The frame stays put while
    /// the rows move, where a row's frame (the title's, which an earlier version offset from) scrolls
    /// off the top and carries the swipe's start with it — onto a slider, which a drag moves rather
    /// than scrolls. The gutter holds no control at all, so the swipe scrolls whatever is under it.
    func scrollFillPanel(_ app: XCUIApplication, to control: XCUIElement,
                         file: StaticString = #filePath, line: UInt = #line) {
        let panel = app.scrollViews.containing(.staticText, identifier: "Fill").firstMatch
        var drags = 0
        // Accessibility can report a clipped row as hittable even when its track is below the
        // viewport. A coordinate drag there dismisses the panel instead of moving the control.
        while panel.exists && drags < 8 {
            if control.exists && control.isHittable && panel.frame.contains(control.frame) { break }
            let frame = panel.frame
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: frame.minX + 6, dy: frame.midY + frame.height * 0.35))
            let to = origin.withOffset(CGVector(dx: frame.minX + 6, dy: frame.midY - frame.height * 0.35))
            from.press(forDuration: 0.1, thenDragTo: to)
            drags += 1
        }
        XCTAssertTrue(panel.exists && control.exists && control.isHittable && panel.frame.contains(control.frame),
                      "The fill control must be wholly inside its panel before a gesture", file: file, line: line)
    }

    /// One space-separated field of `canvas.host`'s accessibility label, with its `prefix` removed, or
    /// `?(label)` when it is not there. XCUITest can read neither a recognizer's state nor a view's
    /// transform, so `CanvasView.Coordinator.publishCanvasState` writes what a test needs to ask —
    /// `xform:`, `text:`, `shape:`, `sandwich:` — onto that one label.
    func readField(_ app: XCUIApplication, _ prefix: String) -> String {
        let label = app.otherElements["canvas.host"].label
        guard let field = label.split(separator: " ").first(where: { $0.hasPrefix(prefix) }) else {
            return "?(\(label))"
        }
        return String(field.dropFirst(prefix.count))
    }

    // MARK: - The text tool

    /// The `text:` field of `canvas.host`'s label — "none" / "box" / "editing". See
    /// `CanvasView.publishCanvasState`.
    func readTextState(_ app: XCUIApplication) -> String {
        readField(app, "text:")
    }

    /// Polls `text:` rather than reading it once: placing a box is a SwiftUI state change and the
    /// label is republished on the pass that follows it, so a single read straight after the tap can
    /// legitimately still say "none".
    func waitForTextState(_ app: XCUIApplication, _ accepted: String...) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if accepted.contains(readTextState(app)) { return true }
        } while Date() < deadline
        return false
    }

    /// **`app.typeText` cannot reach the editor**, for the reason `CanvasTransformFreezeUITests`
    /// records: `canvas.host` is an accessibility element in its own right and hides its subtree,
    /// so XCUITest sees nothing with keyboard focus and refuses to synthesise the keystrokes. What it
    /// *can* reach is the software keyboard, which is a window of its own — so the string is typed
    /// key by key when the keyboard is up, and pasted through the edit menu (another window of its
    /// own) when a hardware keyboard is connected and no software keyboard appears.
    func typeIntoTextBox(_ string: String, _ app: XCUIApplication, at insideTheBox: CGPoint) {
        if app.keyboards.firstMatch.waitForExistence(timeout: 3) {
            for character in string {
                // The keyboard shows whichever case its shift state has, and auto-capitalisation
                // shifts it for the first letter; either case draws the same glyph shapes for this
                // test's purpose, so take the key that is there.
                let exact = app.keys[String(character)]
                let other = app.keys[character.isUppercase ? String(character).lowercased()
                                                            : String(character).uppercased()]
                let key = exact.waitForExistence(timeout: 2) ? exact : other
                XCTAssertTrue(key.waitForExistence(timeout: 3), "the software keyboard has a \(character) key")
                key.tap()
            }
            return
        }
        UIPasteboard.general.string = string
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: insideTheBox.x, dy: insideTheBox.y))
            .press(forDuration: 1.0)
        let paste = app.menuItems["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5),
                      "no software keyboard and no Paste menu — nothing this test can reach types into the box")
        paste.tap()
    }


    /// The `xform:` field — "scale,rotation,dx,dy" — which moves exactly when the canvas does.
    func readTransform(_ app: XCUIApplication) -> String {
        readField(app, "xform:")
    }

    /// **Interpolate mode on from the timeline with no key drawing picked, then the onion skin off and on**
    /// — what the owner did before *"onion skin does not work"* (Dec 9). `InterpolateModeOnionSkinUITests`
    /// and the install gate (`PlaycheckGateUITests`) both drive it; the caller then reads the ghost's pixels.
    func enterInterpolateModeAndRetoggleTheOnionSkin(_ app: XCUIApplication) {
        let interpolate = app.buttons["timeline.interpolateButton"]
        XCTAssertTrue(interpolate.waitForExistence(timeout: 5), "setup: the timeline's interpolate button")
        interpolate.tap()
        XCTAssertTrue(app.buttons["interpolate.setReference"].waitForExistence(timeout: 5),
                      "setup: the interpolate bar is up")
        let toggle = app.buttons["timeline.onionSkinToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "setup: the timeline's onion-skin toggle")
        XCTAssertEqual(toggle.value as? String, "on", "setup: the onion skin is on")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "off", "setup: the toggle turns the onion skin off")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "on", "setup: …and on again")
    }

    /// On frame 3 of OwnersScene, pick drawings 1 and 3. Drawing 2 is a neighbour and drawing 1
    /// is out of range. Check both rows in the same picture so neither a stale frame nor blank
    /// paper can pass. The seed gives every drawing on every layer a distinct row.
    func checkOnionAfterPickingKeyDrawings(_ app: XCUIApplication, _ canvas: XCUIElement, paper: CGRect) {
        let pick = app.buttons["interpolate.setReference"]
        XCTAssertEqual(readFrameLabel(app)?.current, 3, "start on the third drawing")
        pick.tap()
        app.buttons["timeline.stepBackButton"].tap()
        app.buttons["timeline.stepBackButton"].tap()
        XCTAssertEqual(readFrameLabel(app)?.current, 1, "pick the first drawing too")
        pick.tap()
        app.buttons["timeline.stepForwardButton"].tap()
        app.buttons["timeline.stepForwardButton"].tap()
        XCTAssertEqual(readFrameLabel(app)?.current, 3, "return to the third drawing")
        for index in [0, 2] {
            XCTAssertTrue(readCelIsReference(app, layerIndex: 0, celIndex: index),
                          "drawing \(index + 1) is marked as a key drawing")
        }

        let ordinary = NSPredicate { _, _ in
            guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return false }
            func rowHasInk(_ frame: Int) -> Bool {
                let y = OwnersScene.row(layer: 0, frame: frame)
                for x in stride(from: 0.4, through: 0.6, by: 0.05) {
                    let point = self.onHost(paper, x, y)
                    let pixel = pixels.pixel(normalizedX: point.dx, normalizedY: point.dy)
                    if !self.isWhitish(pixel) { return true }
                }
                return false
            }
            return rowHasInk(2) && rowHasInk(1) && !rowHasInk(0)
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ordinary, object: nil)], timeout: 15)
        attachScreenshot(XCUIScreen.main, "onion-in-interpolate-mode-two-drawings-picked")
        XCTAssertEqual(result, .completed, "on drawing 3 the onion skin shows drawing 2 and leaves drawing 1 hidden")
    }

    /// Interpolate mode off from its options: the button's second tap opens them, Exit Interpolate Mode.
    func leaveInterpolateMode(_ app: XCUIApplication) {
        app.buttons["timeline.interpolateButton"].tap()
        let exit = app.buttons["interpolate.exitMode"]
        XCTAssertTrue(exit.waitForExistence(timeout: 5), "the interpolate options offer Exit Interpolate Mode")
        exit.tap()
        XCTAssertTrue(app.buttons["interpolate.setReference"].waitForNonExistence(timeout: 5),
                      "out of interpolate mode, its bar leaves the dock")
    }

    /// Parses the "Frame N/M" label into (current, total), both 1-based as displayed.
    func readFrameLabel(_ app: XCUIApplication) -> (current: Int, total: Int)? {
        let label = app.staticTexts["timeline.frameLabel"]
        guard label.waitForExistence(timeout: 5) else { return nil }
        let text = label.label
        let parts = text.replacingOccurrences(of: "Frame ", with: "").split(separator: "/")
        guard parts.count == 2, let current = Int(parts[0]), let total = Int(parts[1]) else { return nil }
        return (current, total)
    }

    /// Parses a cel block's accessibilityValue, formatted as "startFrame,frameCount" with an
    /// optional trailing ",ref" while the block is an interpolation reference.
    ///
    /// The suffix is tolerated rather than required: every timeline test predates it and reads a
    /// two-part value, and interpolate mode is the only thing that ever adds a third.
    func readCel(_ app: XCUIApplication, layerIndex: Int, celIndex: Int) -> (start: Int, length: Int)? {
        let cel = app.otherElements["timeline.cel.\(layerIndex).\(celIndex)"]
        guard cel.waitForExistence(timeout: 5), let value = cel.value as? String else { return nil }
        let parts = value.split(separator: ",")
        guard parts.count >= 2, let start = Int(parts[0]), let length = Int(parts[1]) else { return nil }
        return (start, length)
    }

    /// Whether a cel block is currently flagged as an interpolation reference — the yellow
    /// highlight, which is not otherwise reachable from XCUITest.
    func readCelIsReference(_ app: XCUIApplication, layerIndex: Int, celIndex: Int) -> Bool {
        let cel = app.otherElements["timeline.cel.\(layerIndex).\(celIndex)"]
        guard cel.waitForExistence(timeout: 5), let value = cel.value as? String else { return false }
        return value.hasSuffix(",ref")
    }

    /// **Cuts a drawing in two at `frame` (0-based) through the cel block's menu**: one tap on the frame
    /// selects it and moves the playhead, a second on the same spot opens the menu, Split Drawing cuts.
    /// The second half starts as a copy of the first and the playhead is left on its first frame.
    func splitDrawing(_ app: XCUIApplication, layerIndex: Int = 0, celIndex: Int = 0, atFrame frame: Int) {
        func block() -> (element: XCUIElement, offset: CGVector)? {
            let element = app.otherElements["timeline.cel.\(layerIndex).\(celIndex)"]
            guard element.waitForExistence(timeout: 5), let value = element.value as? String else { return nil }
            let parts = value.split(separator: ",")
            guard parts.count >= 2, let start = Int(parts[0]), let length = Int(parts[1]), length > 0 else { return nil }
            return (element, CGVector(dx: (Double(frame - start) + 0.5) / Double(length), dy: 0.5))
        }
        guard let first = block() else { return XCTFail("no block at timeline.cel.\(layerIndex).\(celIndex)") }
        first.element.coordinate(withNormalizedOffset: first.offset).tap()
        XCTAssertEqual(readFrameLabel(app)?.current, frame + 1, "the tap moved the playhead to frame \(frame + 1)")
        guard let second = block() else { return XCTFail("the block vanished after the first tap") }
        second.element.coordinate(withNormalizedOffset: second.offset).tap()
        let split = app.buttons["timeline.menu.Split Drawing"]
        XCTAssertTrue(split.waitForExistence(timeout: 5), "the second tap opens the block's menu")
        split.tap()
    }

    /// Reads a layer panel row's accessibilityValue, which is the stroke count of that
    /// layer's cel at the current frame (see LayerRow.strokeCount).
    func readLayerStrokeCount(_ app: XCUIApplication, layerIndex: Int) -> Int? {
        let row = app.staticTexts["layerPanel.row.\(layerIndex)"]
        guard row.waitForExistence(timeout: 5), let value = row.value as? String else { return nil }
        return Int(value)
    }

    /// Whether a layer's active cel still has a separate `Cel.bakedImage` tier (see
    /// `LayerRow.hasBakedImage`) — expected `false` for every settled (non-transient) cel: Fill,
    /// Clear, Move, Duplicate, Rasterize, and Merge all land their result in `Cel.raster` directly
    /// (the tier the eraser stamps into), never leaving content in `bakedImage` — see
    /// `CanvasManager.registerUndoableCelChange`'s doc comment. This marker exists as a regression
    /// guard for exactly that "ghost layer" bug, not as the tool's normal success signal (use
    /// `readLayerStrokeCount` for that).
    func readHasBakedImage(_ app: XCUIApplication, layerIndex: Int) -> Bool? {
        let marker = app.otherElements["layerPanel.row.\(layerIndex).hasBaked"]
        guard marker.waitForExistence(timeout: 5), let value = marker.value as? String else { return nil }
        return value == "1"
    }

    /// **Whether a timeline block is drawing a picture, and a wait rather than a read.**
    ///
    /// `CelBlockView.setThumbnail` writes "1" or "0" into the block's tile element, which is the only
    /// way to ask this from XCUITest: the view is hidden when the tile is nil and a hidden view still
    /// resolves, so `exists` reports the same thing either way (MEASURED — an assertion built on it
    /// passed with the whole install deleted).
    ///
    /// A wait because a tile is 400 ms behind the edit that dirtied it by construction
    /// (`CanvasManager`'s debounce) and is then rendered off the main thread.
    func tileState(_ app: XCUIApplication, layerIndex: Int, celIndex: Int) -> String? {
        app.images["timeline.cel.\(layerIndex).\(celIndex).tile"].value as? String
    }

    func waitForTile(_ app: XCUIApplication, layerIndex: Int, celIndex: Int,
                     timeout: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if tileState(app, layerIndex: layerIndex, celIndex: celIndex) == "1" { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    /// Drags a straight line on the canvas between two normalized offsets of `canvas.host` — used to
    /// draw a rectangle selection (Select tool, Rectangle mode) or to draw a stroke.
    func dragOnCanvas(_ app: XCUIApplication, from: CGVector, to: CGVector) {
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let start = canvas.coordinate(withNormalizedOffset: from)
        let end = canvas.coordinate(withNormalizedOffset: to)
        start.press(forDuration: 0.15, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    /// **The artist's whole gesture for an Add-menu object** (TODO (149)): tap Add, tap `row` — which
    /// primes the object and closes the menu — then press on the canvas at `from` and drag to `to`, the
    /// pen that places it and sizes it. `primedName` is what the Add icon announces while it is primed
    /// (`PrimedObject.name`); both ends of the gesture assert it, so a fixture that reached the canvas
    /// without priming, or left the object primed after placing it, fails here and not three assertions
    /// later. Offsets are normalised in `canvas.host`, as `dragOnCanvas`'s are.
    func placeFromTheAddMenu(_ app: XCUIApplication, row: String, primedName: String,
                             from: CGVector, to: CGVector) {
        app.buttons["toolbar.addButton"].tap()
        let button = app.buttons[row]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the Add menu lists \(row)")
        XCTAssertTrue(button.isEnabled, "\(row) is available on a fresh document")
        button.tap()
        XCTAssertTrue(button.waitForNonExistence(timeout: 5), "choosing \(row) closes the Add menu")
        XCTAssertEqual(primedObjectName(app), primedName, "\(row) primed the pen, and the Add icon says so")
        dragOnCanvas(app, from: from, to: to)
        XCTAssertEqual(primedObjectName(app), "", "the lift placed it, so nothing is primed any more")
    }

    /// What the Add icon announces: the name of the object primed for the pen, or "" when none is.
    func primedObjectName(_ app: XCUIApplication) -> String {
        app.buttons["toolbar.addButton"].value as? String ?? ""
    }

    /// Drags the element with the given accessibility identifier by `totalDelta` points in one
    /// motion. XCUITest's synthetic drags can undershoot their intended distance by a
    /// timing-dependent amount (a harness quirk — verified by direct instrumentation that the
    /// app's pan recognizer receives and applies every touch-moved event it's sent), so callers
    /// should request more distance than the minimum needed and assert with a tolerance.
    func performDrag(_ app: XCUIApplication, identifier: String, totalDelta: CGFloat) {
        let element = app.otherElements[identifier]
        guard element.waitForExistence(timeout: 5) else { return }
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: totalDelta, dy: 0))
        start.press(forDuration: 0.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    /// A single straight-line PencilKit stroke between two normalized points on `element`.
    func drawLine(on element: XCUIElement, from: CGVector, to: CGVector) {
        let start = element.coordinate(withNormalizedOffset: from)
        let end = element.coordinate(withNormalizedOffset: to)
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// One pixel as `rgbaPixel` reads it.
    typealias RGBA = ScreenshotPixels.RGBA

    /// Rasterizes `element`'s own on-screen content (not the whole app screenshot) into a flat RGBA8
    /// buffer, top-left origin, so individual pixels can be inspected by fraction-of-element position.
    /// Goes through an explicit CGContext (rather than trusting the screenshot's native byte order) for
    /// the same reason FloodFillEngine does: it removes any ambiguity about pixel format.
    func rgbaPixel(of element: XCUIElement, dx: Double, dy: Double) -> RGBA? {
        ScreenshotPixels(element.screenshot().image)?.pixel(normalizedX: dx, normalizedY: dy)
    }

    func rgbaPixel(of element: XCUIElement, at point: CGVector) -> RGBA? {
        rgbaPixel(of: element, dx: point.dx, dy: point.dy)
    }

    func isWhitish(_ pixel: RGBA?) -> Bool {
        guard let pixel else { return false }
        return pixel.r > 240 && pixel.g > 240 && pixel.b > 240
    }

    /// Dark: the pixel a stroke leaves on white paper, and not the black letterbox margin's absence of one.
    func isInk(_ pixel: RGBA?) -> Bool {
        guard let pixel else { return false }
        return pixel.r < 100 && pixel.g < 100 && pixel.b < 100
    }

    func isRed(_ pixel: RGBA?) -> Bool {
        guard let pixel else { return false }
        return pixel.r > 150 && pixel.g < 100 && pixel.b < 100
    }

    func isBlue(_ pixel: RGBA?) -> Bool {
        guard let pixel else { return false }
        return pixel.b > 150 && pixel.r < 100 && pixel.g < 100
    }

    /// Polls the pixel at `point` on `canvas` until `matches` accepts it, and returns that pixel — **nil
    /// when the deadline passes, never the last reading**. Every render the editor does after a gesture
    /// or a model change lands off the main thread a moment later, so a read of what the canvas shows is
    /// a wait, never an instant look; and `XCTAssertNotNil(waitForPixel(…))` asserts that the canvas
    /// *came to show it*. (A copy that handed back whatever it last read made ten such assertions that
    /// could not go red.) A caller that prints the reading on failure takes a fresh `probe` in its message.
    @discardableResult
    func waitForPixel(_ canvas: XCUIElement, at point: CGVector, timeout: TimeInterval = 10,
                      matches: (RGBA) -> Bool) -> RGBA? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let pixel = rgbaPixel(of: canvas, at: point), matches(pixel) { return pixel }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return nil
    }

    /// `waitForPixel`, as the yes/no a plain assertion wants.
    func waitUntil(_ canvas: XCUIElement, _ point: CGVector, _ test: (RGBA?) -> Bool,
                   timeout: TimeInterval = 10) -> Bool {
        waitForPixel(canvas, at: point, timeout: timeout) { test($0) } != nil
    }

    /// One canvas pixel as whole numbers, with `==` so `settled` can compare two reads. A fixture that
    /// asks something of a colour in particular (how blue, which red) adds it in a `private extension`.
    struct RGB: Equatable, CustomStringConvertible {
        let r: Int, g: Int, b: Int
        var sum: Int { r + g + b }
        var description: String { "(r: \(r), g: \(g), b: \(b))" }
        /// The drawing Guide's default colour (TODO (88)), over paper or over ink: markedly more blue
        /// than red.
        var isGuideBlue: Bool { b > r + 60 }
    }

    /// The pixel at `dx`, `dy` of `canvas`; black where there is no screenshot to read.
    func probe(_ canvas: XCUIElement, dx: Double, dy: Double) -> RGB {
        let p = rgbaPixel(of: canvas, dx: dx, dy: dy)
        return RGB(r: Int(p?.r ?? 0), g: Int(p?.g ?? 0), b: Int(p?.b ?? 0))
    }

    /// `probe` at a normalized point of the host.
    func probe(_ canvas: XCUIElement, at point: CGVector) -> RGB {
        probe(canvas, dx: point.dx, dy: point.dy)
    }

    /// Reads until two consecutive reads agree, so a probe taken while the render is still landing off
    /// the main thread is not the number the test reasons about (`settledProbe` is the same wait for a
    /// whole region's fingerprint).
    func settled<T: Equatable>(timeout: TimeInterval = 4, _ read: () throws -> T) rethrows -> T {
        var last: T?
        let deadline = Date().addingTimeInterval(timeout)
        var current = try read()
        while Date() < deadline {
            if current == last { return current }
            last = current
            usleep(150_000)
            current = try read()
        }
        return current
    }

    /// The fill runs off-main-thread (see CanvasManager.beginInteractiveFill), so polls the given point on
    /// `element` until it's no longer whitish (i.e. the fill landed) or `timeout` elapses.
    @discardableResult
    func waitUntilFilled(_ element: XCUIElement, dx: Double, dy: Double, timeout: TimeInterval = 15) -> Bool {
        waitUntil(element, CGVector(dx: dx, dy: dy), { !isWhitish($0) }, timeout: timeout)
    }

    /// A point safely inside the paper, inset a further 10% of it from the top-left corner — clear of
    /// the letterbox margin (which reads solid black, so a normalized probe like (0.05, 0.05) can land
    /// in it) and, for this test suite's shapes, all drawn no closer than 30% from any edge, of any
    /// drawn lineart, while still being far from the canvas center.
    func safeOutsideCornerPoint(_ canvas: XCUIElement) -> CGVector {
        onHost(paperRect(in: canvas), 0.1, 0.1)
    }

    // MARK: - Where the paper can be seen

    /// **The top edge, in `canvas.host` fractions, of whatever stands over the lower paper right now** —
    /// the timeline panel, and the docked card riding on it when one is up (`bottomDock.card`).
    ///
    /// The canvas extends *beneath* both (`BottomDock.coveredBottom`), so a host fraction below this is
    /// the chrome's pixel, not the picture's: a probe there reads a dark card and calls it "the effect
    /// did nothing". The panel opens 375 pt tall on a portrait iPad (`TimelinePanelSize`) and a settings card
    /// stands up to ~300 pt above it, so there the middle of the host is under the card.
    func dockTop(_ app: XCUIApplication, _ canvas: XCUIElement) -> Double {
        dockTop(app, hostFrame: canvas.frame)
    }

    func dockTop(_ app: XCUIApplication, hostFrame host: CGRect) -> Double {
        let panel = app.otherElements["timeline.panel"]
        var top = panel.exists ? panel.frame.minY : host.maxY
        let card = app.descendants(matching: .any)["bottomDock.card"].firstMatch
        if card.exists { top = min(top, card.frame.minY) }
        return Double((top - host.minY) / host.height)
    }

    /// The part of the paper no chrome covers: `paperRect`, between the measured toolbar's bottom
    /// and the timeline panel (or a docked card). In host fractions, like `paperRect`.
    ///
    /// **This is where a touch or a probe goes; `paperRect` is where the document is.** Choose where to put
    /// ink and where to tap from this, measured *after* the chrome the test will stand up is up; convert
    /// between host and canvas coordinates against `paperRect`, whose extent they are in.
    func visiblePaperRect(_ app: XCUIApplication, in canvas: XCUIElement,
                          canvasSize: CGSize = CGSize(width: 2048, height: 2048)) -> CGRect {
        let paper = paperRect(in: canvas, canvasSize: canvasSize)
        let top = min(paper.maxY, max(paper.minY, CGFloat(toolbarBottom(app, canvas))))
        let bottom = min(paper.maxY, CGFloat(dockTop(app, canvas)))
        return CGRect(x: paper.minX, y: top, width: paper.width, height: max(0, bottom - top))
    }

    /// A point in the host above whatever stands over its lower part, `x` of the way across and `y` of
    /// the way down from the host's top edge to the dock's (`dockTop`, measured now) — for a gesture that
    /// is about the canvas as a whole and not the paper, such as a pan or a pinch, and must not land on
    /// the timeline or a docked card. The rails stand at the sides, so keep `x` clear of them.
    func aboveTheDock(_ app: XCUIApplication, _ canvas: XCUIElement, x: Double, y: Double) -> CGVector {
        CGVector(dx: x, dy: dockTop(app, canvas) * y)
    }

    /// **The host row to put ink on when a docked card will stand over the picture while it is read** —
    /// a quarter of the way down the paper, which is above any card the dock builds
    /// (`BottomDock.maxScrollHeight` caps its scrolling region) on this device. Call
    /// `assertAboveTheDock` once the card is up: that is what makes the row *measured* rather than
    /// believed, and what turns a future taller card into a message instead of a vacuous probe.
    func rowAboveTheDock(_ canvas: XCUIElement) -> Double {
        let paper = paperRect(in: canvas)
        return Double(paper.minY + paper.height * 0.25)
    }

    /// Fails, naming `what`, when host row `dy` is under the timeline or a docked card.
    func assertAboveTheDock(_ app: XCUIApplication, _ canvas: XCUIElement, dy: Double, _ what: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        let top = dockTop(app, canvas)
        XCTAssertLessThan(dy, top, "\(what): host row \(dy) is under the dock, whose top edge is at \(top) — "
                          + "a pixel read there is the card's or the timeline's, not the picture's", file: file, line: line)
    }

    /// The host row (a fraction of the host's height) the top bar stands down to. The square paper is
    /// centred on a host that runs the whole height of the window, so the bar covers the paper's own top
    /// — 7% of it on the owner's 810 pt iPad, 5% on the 13-inch simulator.
    func toolbarBottom(_ app: XCUIApplication, _ canvas: XCUIElement) -> Double {
        toolbarBottom(app, hostFrame: canvas.frame)
    }

    func toolbarBottom(_ app: XCUIApplication, hostFrame host: CGRect) -> Double {
        let bar = app.buttons["toolbar.galleryButton"].frame
        // The bar is its buttons plus 8 pt of padding (`TopToolbar`), and a touch inside the buttons'
        // own frames never reaches the canvas.
        return Double((bar.maxY + 8 - host.minY) / host.height)
    }

    /// Fails, naming `what`, when host row `dy` is under the top bar, where a touch lands on a toolbar
    /// button — or on the bar — and not on the paper.
    ///
    /// **A fraction of the paper that clears the bar on one window does not clear it on another**, and a
    /// drag that starts under it fails nowhere near where it started: no selection is made, and the
    /// step after it acts on something else.
    func assertBelowTheToolbar(_ app: XCUIApplication, _ canvas: XCUIElement, dy: Double, _ what: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let bottom = toolbarBottom(app, canvas)
        XCTAssertGreaterThan(dy, bottom, "\(what): host row \(dy) is under the top bar, which stands down to "
                             + "\(bottom) — a touch there reaches a toolbar button and not the canvas",
                             file: file, line: line)
    }

    /// Swipes to delete a layer panel row at the given absolute layer index, tapping the
    /// "Delete" action revealed by the swipe.
    func swipeDeleteLayerRow(_ app: XCUIApplication, layerIndex: Int) {
        revealSwipeActions(app, layerIndex: layerIndex)
        let deleteButton = app.buttons["Delete"]
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5))
        deleteButton.tap()
    }

    /// Shared body for the off-center containment tests: draws a closed square at `squareRect` (all
    /// coordinates fractions of the **visible** paper, `visiblePaperRect` — the timeline covers the
    /// paper's lower part, so a fraction of the whole host puts a lower square's edge under the panel),
    /// fills at `insideProbe`, and asserts the interior fills while `outsideProbe` (a point well outside
    /// the square, still on real canvas content) stays blank.
    func runOffCenterFillContainmentTest(
        squareRect: (minX: Double, maxX: Double, minY: Double, maxY: Double),
        insideProbe: (dx: Double, dy: Double),
        outsideProbe: (dx: Double, dy: Double)
    ) throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        let paper = visiblePaperRect(app, in: canvas)
        func at(_ dx: Double, _ dy: Double) -> CGVector {
            CGVector(dx: Double(paper.minX) + Double(paper.width) * dx, dy: Double(paper.minY) + Double(paper.height) * dy)
        }
        let x0 = squareRect.minX, x1 = squareRect.maxX, y0 = squareRect.minY, y1 = squareRect.maxY
        assertAboveTheDock(app, canvas, dy: at(x0, y1).dy, "The square's bottom edge")
        drawLine(on: canvas, from: at(x0, y0), to: at(x1, y0)) // top
        drawLine(on: canvas, from: at(x1, y0), to: at(x1, y1)) // right
        drawLine(on: canvas, from: at(x1, y1), to: at(x0, y1)) // bottom
        drawLine(on: canvas, from: at(x0, y1), to: at(x0, y0)) // left

        let inside = at(insideProbe.dx, insideProbe.dy), outside = at(outsideProbe.dx, outsideProbe.dy)
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, dx: inside.dx, dy: inside.dy)), "Square's interior should still be blank paper before filling")

        let fillButton = app.buttons["toolbar.fillButton"]
        XCTAssertTrue(fillButton.waitForExistence(timeout: 5))
        fillButton.tap() // First tap selects the fill tool; its menu stays closed.

        canvas.coordinate(withNormalizedOffset: inside).tap()

        XCTAssertTrue(waitUntilFilled(canvas, dx: inside.dx, dy: inside.dy), "Tapping inside the off-center square should color its interior")

        // The discriminator: a point in the opposite quadrant, far outside the drawn square. If the fill
        // read the reference mirrored, the seed landed in open space and the fill leaked out here.
        XCTAssertTrue(isWhitish(rgbaPixel(of: canvas, dx: outside.dx, dy: outside.dy)), "Fill of an off-center square must stay contained — leaking here means the reference was rasterized mirrored")
    }

    /// Shared body for the fill tool's sideways drag — TODO (186): **it adjusts Gap Closing and nothing
    /// else, and rightward lowers it.** Selects the fill tool (a single tap, which also switches the left
    /// rail's sliders to gap-closing / threshold / edge-overlap); optionally opens the panel and nudges
    /// `panelSliderID` — moving another slider used to make its setting the drag's — then closes it;
    /// reads the rail's Gap Closing and Threshold (left-rail sliders are reliable to *read*), press-drags
    /// horizontally on the canvas from `from` to `to`, and checks Gap Closing moved the way
    /// `expectRaised` says while Threshold stood still.
    func runInteractiveFillDragTest(nudgingPanelSlider panelSliderID: String? = nil,
                                    from: CGVector, to: CGVector, expectRaised: Bool, what: String) throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app))

        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        let fillButton = app.buttons["toolbar.fillButton"]
        XCTAssertTrue(fillButton.waitForExistence(timeout: 5))
        fillButton.tap() // Selects the fill tool; the left rail's sliders become gap-closing / threshold / edge-overlap.

        if let panelSliderID {
            // The panel's horizontal sliders are reliable to `adjust`, unlike the rotated left-rail ones;
            // closed again so the canvas drag isn't intercepted by the panel.
            fillButton.tap() // Open the Fill panel.
            let panelSlider = app.sliders[panelSliderID]
            XCTAssertTrue(panelSlider.waitForExistence(timeout: 5))
            panelSlider.adjust(toNormalizedSliderPosition: 0.1)
            fillButton.tap() // Close the Fill panel.
        }

        let gap = app.sliders["sideToolbar.gapClosingSlider"]
        let threshold = app.sliders["sideToolbar.thresholdSlider"]
        XCTAssertTrue(gap.waitForExistence(timeout: 5))
        let gapBefore = sliderNumericValue(gap)
        let thresholdBefore = sliderNumericValue(threshold)

        // Press on the canvas and drag horizontally. Both endpoints sit on the left/center of the canvas,
        // clear of the 300pt trailing settings panel, so the drag lands on the fill gesture not the panel.
        let start = canvas.coordinate(withNormalizedOffset: from)
        let end = canvas.coordinate(withNormalizedOffset: to)
        start.press(forDuration: 0.3, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)

        let gapAfter = sliderNumericValue(gap)
        if expectRaised {
            XCTAssertGreaterThan(gapAfter, gapBefore, "\(what) (Gap Closing \(gapBefore) -> \(gapAfter))")
        } else {
            XCTAssertLessThan(gapAfter, gapBefore, "\(what) (Gap Closing \(gapBefore) -> \(gapAfter))")
        }
        XCTAssertEqual(sliderNumericValue(threshold), thresholdBefore,
                       "The drag moves Gap Closing and no other slider (Threshold \(thresholdBefore))")
        attachScreenshot(app, "fill-drag-\(expectRaised ? "left" : "right")")
    }

    /// **A mark on a frame, put there the only way an artist can: tap the frame's column of the block,
    /// then Add Keys on the menu it raises.** A frame's column is a fraction of the block, which reaches
    /// past its right edge for a frame the block does not cover — the only handle a test has on an empty
    /// slot (`testAnEmptySlotCanStillBeGivenAKeyframe`'s technique).
    ///
    /// **One tap or two, decided by what happened rather than assumed.** `handleTapOnCel` and
    /// `handleTapOnGap` are a two-stage contract: a tap on a frame that is *not* already selected only
    /// selects it, and the menu comes up on the next one. So a frame the playhead is already sitting on —
    /// frame 0 on a fresh document — needs a single tap, and tapping twice there opens the menu and
    /// dismisses it again, which is indistinguishable from the menu never having opened.
    func addKeysMark(_ app: XCUIApplication, on block: XCUIElement, ofLength length: Int, atFrame frame: Int) {
        let slot = block.coordinate(withNormalizedOffset:
            CGVector(dx: (Double(frame) + 0.5) / Double(length), dy: 0.5))
        let add = app.buttons["timeline.menu.Add Keys"]
        slot.tap()
        if !add.waitForExistence(timeout: 2) {
            slot.tap()
            XCTAssertTrue(add.waitForExistence(timeout: 5),
                          "No Add Keys on frame \(frame)'s menu — the artist's only way in")
        }
        add.tap()
    }

    /// These sliders surface their raw value to accessibility (e.g. "8", "40", "2", "6") rather than a
    /// percentage; parse whichever form appears so tests can compare positions on the same slider.
    func sliderNumericValue(_ slider: XCUIElement) -> Double {
        guard let text = slider.value as? String,
              let value = Double(text.replacingOccurrences(of: "%", with: "")) else { return -1 }
        return value
    }

    /// **Puts `slider` within `tolerance` of `position` by taking hold of its thumb and moving it the
    /// distance still to go, and fails naming where it ended if it will not get there.**
    /// `adjust(toNormalizedSliderPosition:)` is a synthetic drag whose endpoint is not the test's to
    /// decide: asked for the middle of a Hue slider it ended at 0.62 in a serial run and 0.66 under four
    /// clones — a yellow where the test wanted a red, in two consecutive full runs — and asked again it
    /// stood where it was. Either end of a track clamps it and cannot miss; any position between can.
    /// A thumb the finger holds goes where the finger goes, so each try measures the error and moves the
    /// thumb that far from where it reports itself. **It converges to a few hundredths and then stops
    /// answering a correction that small** (a 0.06 one moved it nowhere), which is why the caller says how
    /// near it needs the slider rather than being given a default it cannot always keep.
    /// Endpoint requests travel to the slider's frame edge, beyond the inset thumb-centre position,
    /// so the control actually clamps. Use tolerance zero when the exact endpoint is the premise.
    func adjustSlider(_ slider: XCUIElement, to position: CGFloat, tolerance: CGFloat, attempts: Int = 4,
                      file: StaticString = #filePath, line: UInt = #line) {
        // The thumb travels between the inset ends of the visible track. The side rail rotates its
        // sliders -90 degrees, so larger values travel upward; panel sliders still travel rightward.
        let thumbInset: CGFloat = 18
        let frame = slider.frame
        func point(_ p: CGFloat) -> XCUICoordinate {
            let offset = frame.height > frame.width
                ? CGVector(dx: frame.width / 2, dy: frame.height - thumbInset - p * (frame.height - 2 * thumbInset))
                : CGVector(dx: thumbInset + p * (frame.width - 2 * thumbInset), dy: frame.height / 2)
            return slider.coordinate(withNormalizedOffset: .zero).withOffset(offset)
        }
        var reached: [CGFloat] = []
        for _ in 0..<attempts {
            let current = slider.normalizedSliderPosition
            if abs(current - position) <= tolerance { return }
            reached.append(current)
            var destination = point(position)
            if position == 0 || position == 1 {
                let toEdge = frame.height > frame.width
                    ? CGVector(dx: 0, dy: position == 0 ? thumbInset : -thumbInset)
                    : CGVector(dx: position == 0 ? -thumbInset : thumbInset, dy: 0)
                destination = destination.withOffset(toEdge)
            }
            point(current).press(forDuration: 0.1, thenDragTo: destination, withVelocity: .slow,
                                 thenHoldForDuration: 0.1)
        }
        let last = slider.normalizedSliderPosition
        if abs(last - position) <= tolerance { return }
        // A short slider (the layer rows' 90 pt opacity) answers no correction smaller than about 10 pt
        // and answers a longer one by less than the finger travelled, so the thumb above is never walked
        // to a position in between. A drag that starts from the same place does answer the same way
        // each time, though, so the travel is searched for from there instead (MEASURED on the iPad 9:
        // 27 pt reads 0.33 three times in a row, 40 pt reads 0.46).
        if frame.width > frame.height, position > 0, position < 1 {
            let reachedFromTheStart = slideFromTheStart(slider, to: position, tolerance: tolerance, thumbInset: thumbInset)
            if abs(reachedFromTheStart - position) <= tolerance { return }
            reached.append(reachedFromTheStart)
        }
        XCTFail("The slider \(frame) will not stand within \(tolerance) of \(position): it went \(reached) and ended at \(slider.normalizedSliderPosition)",
                file: file, line: line)
    }

    /// Takes a horizontal slider's thumb to its start, then drags it the finger travel that reads
    /// `position`, found by a secant search over the travel — each probe begins from the same clamped
    /// start, so each is repeatable. Returns where the thumb ended.
    private func slideFromTheStart(_ slider: XCUIElement, to position: CGFloat, tolerance: CGFloat,
                                   thumbInset: CGFloat) -> CGFloat {
        let frame = slider.frame
        let thumbCentreAtStart: CGFloat = 14
        func atX(_ x: CGFloat) -> XCUICoordinate {
            slider.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: frame.height / 2))
        }
        func probe(travel: CGFloat) -> CGFloat {
            for _ in 0..<2 where slider.normalizedSliderPosition > 0.001 {
                let thumb = thumbCentreAtStart + slider.normalizedSliderPosition * (frame.width - 2 * thumbCentreAtStart)
                atX(thumb).press(forDuration: 0.1, thenDragTo: atX(-thumbInset - thumbCentreAtStart),
                                 withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            atX(thumbCentreAtStart).press(forDuration: 0.1, thenDragTo: atX(thumbCentreAtStart + travel),
                                          withVelocity: .slow, thenHoldForDuration: 0.1)
            return slider.normalizedSliderPosition
        }
        let longest = frame.width - thumbCentreAtStart
        func quantised(_ travel: CGFloat) -> CGFloat { (min(max(travel, 14), longest) * 2).rounded() / 2 }
        var tried: [(travel: CGFloat, value: CGFloat)] = []
        var travel = quantised(40 + (position - 0.46) / 0.0099)
        var value: CGFloat = 0
        // 24 probes, not 10: one 2x pixel of travel (0.5 pt) moves the 90 pt opacity slider by about 0.008, so a
        // ±0.005 window holds at most one travel and the search can need a walk of several half points to it (Dec 9,
        // the owner's iPad, 9b68c93d: FadingAndMerging ended 10 probes at 0.566 once and landed the next run).
        defer {
            if abs(value - position) > tolerance {
                print("slideFromTheStart: missed \(position)±\(tolerance); probes (travel pt → value): "
                      + tried.map { String(format: "%.1f→%.4f", $0.travel, $0.value) }.joined(separator: " "))
            }
        }
        for _ in 0..<24 {
            value = probe(travel: travel)
            if abs(value - position) <= tolerance { return value }
            tried.append((travel, value))
            let below = tried.filter { $0.value < position }.max { $0.travel < $1.travel }
            let above = tried.filter { $0.value > position }.min { $0.travel < $1.travel }
            var next: CGFloat
            if let below, let above, above.value > below.value {
                // The answer lies between two probes: interpolate between them.
                next = below.travel + (above.travel - below.travel) * (position - below.value) / (above.value - below.value)
            } else if value == 0 {
                // Below the dead zone nothing is read, so there is no slope to follow: widen the travel.
                next = travel + 8
            } else {
                next = travel + (position - value) / 0.0099
            }
            next = quantised(next)
            // Never re-send a travel already probed: step half a point toward the target instead.
            while tried.contains(where: { $0.travel == next }) {
                next = quantised(next + (position > value ? 0.5 : -0.5))
                if next == travel || next >= longest || next <= 14 { break }
            }
            travel = next
        }
        return value
    }

    /// Polls the given point until it reads (or stops reading) whitish, since fill/undo re-render off the
    /// main thread. Returns whether the target state was reached before `timeout`.
    @discardableResult
    func waitUntilBlank(_ element: XCUIElement, dx: Double, dy: Double, timeout: TimeInterval = 10) -> Bool {
        waitUntil(element, CGVector(dx: dx, dy: dy), isWhitish, timeout: timeout)
    }

    /// Drags the element with the given accessibility identifier's own drag gesture from one
    /// normalized offset to another in one motion — used for the color panel's custom SV
    /// square/hue bar, which are plain SwiftUI views (not native sliders), so
    /// `adjust(toNormalizedSliderPosition:)` doesn't apply to them.
    func dragWithinElement(_ element: XCUIElement, from: CGVector, to: CGVector) {
        let start = element.coordinate(withNormalizedOffset: from)
        let end = element.coordinate(withNormalizedOffset: to)
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// Reads a layer row's ".vector" marker, formatted "isVector,paintStrokes,erasePunches" (see
    /// `LayerRowModel`). `strokes` counts `.paint` strokes only: Mode 1 commits by *appending* an
    /// `.erase` punch, so against a single combined total "the stroke was
    /// cut in two" and "a punch was added over it" are the same number, and the distinction is the
    /// entire thing the vector-eraser tests are checking.
    func readVectorMarker(_ app: XCUIApplication, layerIndex: Int) -> (isVector: Bool, strokes: Int, erases: Int)? {
        let marker = app.otherElements["layerPanel.row.\(layerIndex).vector"]
        guard marker.waitForExistence(timeout: 5), let value = marker.value as? String else { return nil }
        let parts = value.split(separator: ",")
        guard parts.count == 3, let v = Int(parts[0]), let n = Int(parts[1]), let e = Int(parts[2]) else { return nil }
        return (v == 1, n, e)
    }

    /// Adds a vector layer through the layer panel's add menu (a long-press opens the kind menu) and
    /// closes the panel again, leaving the new layer active at array index 1.
    func addVectorLayer(_ app: XCUIApplication) {
        app.buttons["toolbar.layersButton"].tap()
        let addButton = app.buttons["layerPanel.addButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.press(forDuration: 1.2)
        let vectorItem = app.buttons["Vector Layer"]
        XCTAssertTrue(vectorItem.waitForExistence(timeout: 5), "The add menu should offer a Vector Layer option")
        vectorItem.tap()
        app.buttons["toolbar.layersButton"].tap()
    }

    /// The mirror of `addVectorLayer`, for the tests that are about the **raster tier itself** — the
    /// "ghost layer" guards, the shape-bake path, the eraser reaching committed pixels. Vector is the
    /// default kind now (PLAN §8), so raster has to be asked for by name; rewriting those tests to
    /// read the vector marker instead would quietly retarget what they guard.
    func addRasterLayer(_ app: XCUIApplication) {
        app.buttons["toolbar.layersButton"].tap()
        let addButton = app.buttons["layerPanel.addButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.press(forDuration: 1.2)
        let rasterItem = app.buttons["Raster Layer"]
        XCTAssertTrue(rasterItem.waitForExistence(timeout: 5), "The add menu should offer a Raster Layer option")
        rasterItem.tap()
        app.buttons["toolbar.layersButton"].tap()
    }

    /// **A filled block on a raster layer, lifted into the raster Move box** — the setup
    /// `DistortUITests` made its own and every raster-box test since has repeated. A rectangle is
    /// selected over the right of the canvas and filled, then Move lifts it. Answers the block's
    /// measured top-left in the host's unit square, which is what the box's own geometry is read from:
    /// the box has no published frame, but the piece it carries is drawn where the box is.
    func liftAFilledBlockIntoTheRasterMoveBox(_ app: XCUIApplication, on canvas: XCUIElement) throws -> CGPoint {
        addRasterLayer(app)
        app.buttons["toolbar.selectButton"].tap()
        let rectangleMode = app.buttons["selectPanel.mode.rectangle"]
        XCTAssertTrue(rectangleMode.waitForExistence(timeout: 5))
        rectangleMode.tap()
        dragOnCanvas(app, from: CGVector(dx: 0.55, dy: 0.22), to: CGVector(dx: 0.80, dy: 0.40))
        let fillButton = app.buttons["selectPanel.fillButton"]
        XCTAssertTrue(fillButton.waitForExistence(timeout: 5))
        fillButton.tap()
        let filled = try inkTopLeft(try settledProbe(canvas),
                                    in: CGRect(x: 0.50, y: 0.19, width: 0.36, height: 0.27))
        app.buttons["toolbar.moveButton"].tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5),
                      "Move lifts the filled block")
        return filled
    }

    /// Opens the layer panel, reads the vector marker, and closes it again — the panel overlays the
    /// canvas, so tests that alternate between drawing and counting need it shut in between.
    func vectorMarkerViaPanel(_ app: XCUIApplication, layerIndex: Int) -> (isVector: Bool, strokes: Int, erases: Int)? {
        app.buttons["toolbar.layersButton"].tap()
        let marker = readVectorMarker(app, layerIndex: layerIndex)
        app.buttons["toolbar.layersButton"].tap()
        return marker
    }

    /// Clears the hex field and types a new value, submitting with Return. Factored out because the
    /// clear-then-type dance (XCUIElement has no select-all-and-replace) is easy to get subtly wrong.
    func setHexField(_ app: XCUIApplication, _ hexField: XCUIElement, to value: String) {
        hexField.tap()
        if let currentValue = hexField.value as? String {
            hexField.typeText(String(repeating: "\u{8}", count: currentValue.count))
        }
        hexField.typeText(value)
        app.keyboards.buttons["Return"].tap()
    }

    /// Opens the colour panel and waits for its default (Square) tab to actually be up — `colorPanel.
    /// svSquare`'s existence, not just `toolbar.colorButton`'s tap — before returning. **Not optional**:
    /// the panel slides in (`DrawingView`'s `.move(edge: .top)` transition), and a tab bar tap fired
    /// before that settles can land on a button whose on-screen position is still mid-animation, tapping
    /// nothing.
    func openColorPanel(_ app: XCUIApplication) {
        let colorButton = app.buttons["toolbar.colorButton"]
        XCTAssertTrue(colorButton.waitForExistence(timeout: 5), "The toolbar's colour button")
        colorButton.tap()
        XCTAssertTrue(app.otherElements["colorPanel.svSquare"].waitForExistence(timeout: 5),
                      "The colour panel's default tab should be up before it is touched")
    }

    /// Closes the colour panel through the toolbar's colour button and waits for it to be gone —
    /// **not optional**: the panel is a dropdown over the right of the canvas, and the next stroke runs
    /// straight under it, so an unconfirmed close puts the drag on the hue bar instead of the paper and
    /// repaints the brush a colour nothing asked for. `tab` is whatever element of the tab the test was
    /// just using (the default is the Square tab's), for a tab that does not have a square to wait on.
    func closeColorPanel(_ app: XCUIApplication, whileShowing tab: XCUIElement? = nil) {
        app.buttons["toolbar.colorButton"].tap()
        XCTAssertTrue((tab ?? app.otherElements["colorPanel.svSquare"]).waitForNonExistence(timeout: 5),
                      "The colour panel must be closed before the canvas is touched")
    }

    /// Sets the brush colour through the toolbar's colour panel and closes it again, confirmed gone
    /// before returning (`closeColorPanel`).
    func setBrushColor(_ app: XCUIApplication, hex: String) {
        let colorButton = app.buttons["toolbar.colorButton"]
        XCTAssertTrue(colorButton.waitForExistence(timeout: 5), "The toolbar's colour button")
        colorButton.tap()
        let hexField = app.textFields["colorPanel.hexField"]
        XCTAssertTrue(hexField.waitForExistence(timeout: 5), "The colour panel's hex field")
        setHexField(app, hexField, to: hex)
        closeColorPanel(app)
    }

    /// Back to black through the SV square rather than the hex field: the field needs the keyboard, and
    /// a second visit to it mid-test is a focus race the pick has nothing to do with. Bottom-left of the
    /// square is saturation 0, brightness 0 — black, whatever the hue happens to be.
    func returnTheBrushToBlack(_ app: XCUIApplication) {
        openColorPanel(app)
        dragWithinElement(app.otherElements["colorPanel.svSquare"],
                          from: CGVector(dx: 0.5, dy: 0.5), to: CGVector(dx: 0.0, dy: 1.0))
        closeColorPanel(app)
    }

    func brushIsSelected(_ app: XCUIApplication) -> Bool {
        app.buttons["toolbar.brushButton"].isSelected
    }

    func openLayerPanel(_ app: XCUIApplication) {
        let layersButton = app.buttons["toolbar.layersButton"]
        XCTAssertTrue(layersButton.waitForExistence(timeout: 5))
        layersButton.tap()
        // The rail slides in from the right: a tap on its first row while it is still moving is lost (BUGS.md, "StreamLive: a
        // layer-row tap is lost"), most under a loaded Mac. Return once the row has stopped.
        let row = app.staticTexts["layerPanel.row.0"]
        if row.waitForExistence(timeout: 2) {
            var last = row.frame
            for _ in 0..<20 {
                Thread.sleep(forTimeInterval: 0.15)
                let now = row.frame
                if now == last { break }
                last = now
            }
        }
    }

    /// **Pose on the 3D bar** (FIGURE_3D.md §5.8 item 2): the joint dots are Pose's; Move and Rotate, the default,
    /// shows the gizmo.
    func enter3DPoseMode(_ app: XCUIApplication) {
        let pose = app.buttons["scene3D.mode.pose"]
        XCTAssertTrue(pose.waitForExistence(timeout: 10), "the 3D bar offers Pose")
        pose.tap()
        XCTAssertTrue(app.buttons["scene3D.poseMenu"].waitForExistence(timeout: 5), "Pose shows the pose presets")
    }

    /// **A 3D layer with one figure, the way the artist makes it** (FIGURE_3D.md §2 ruling 27): Layers → + → 3D Layer
    /// (an empty one), the rail shut, then Add → Figure, which the Add menu offers only while a 3D layer is active.
    func addA3DLayerWithAFigure(_ app: XCUIApplication) {
        openLayerPanel(app)
        let add = app.buttons["layerPanel.addButton"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "PREMISE: the layer rail's + button")
        add.tap()
        let layer = app.buttons["layerPanel.add3DButton"]
        XCTAssertTrue(layer.waitForExistence(timeout: 5), "3D Layer is one of the layer types")
        layer.tap()
        closeLayerRail(app)
        app.buttons["toolbar.addButton"].tap()
        let figure = app.buttons["add.figureRow"]
        XCTAssertTrue(figure.waitForExistence(timeout: 5), "Figure is in the Add menu while a 3D layer is active")
        figure.tap()
    }

    /// Shuts the layer rail, and the options panel hanging off it, leaving the canvas clear.
    ///
    /// **An effect layer's settings bar is on screen *with* the rail since TODO (118)** — it is there
    /// because the layer is selected, and the rail is how another is — where it used to stand the rail
    /// down for as long as it was up. A test that reads the artwork's pixels or taps the canvas shuts
    /// the rail itself, and the bar surviving that is the point rather than a convenience.
    func closeLayerRail(_ app: XCUIApplication) {
        let layersButton = app.buttons["toolbar.layersButton"]
        if layersButton.isSelected { layersButton.tap() }
    }

    /// Adds a vector layer through the panel's "+" menu, with the panel **already open** — the
    /// replacement for the bare `addButton.tap()` that used to do this in one gesture.
    ///
    /// **The "+" no longer adds anything by itself.** It carried a `primaryAction` that made a plain
    /// tap mean `addVectorLayer`, which left the list of kinds reachable only by press-and-hold; the
    /// owner's complaint was that the button spawned a kind they had not asked for behind an
    /// affordance nothing advertised. With the closure gone, SwiftUI's default `Menu` behaviour
    /// applies and *any* tap opens the list, so every add is now two taps: the "+", then the kind.
    ///
    /// Vector because that is the kind the primaryAction used to pick, so every caller that was
    /// written against the one-tap shortcut keeps the document it was written for. Callers that want
    /// another kind have a helper per kind below.
    ///
    /// The long-pressing helpers below were not rewritten to tap: a long press opens the menu now as
    /// it did before (it is only the *tap* whose meaning changed), so leaving them alone keeps this
    /// commit's diff to the sites whose behaviour actually moved.
    func addVectorLayerFromOpenPanel(_ app: XCUIApplication) {
        let addButton = app.buttons["layerPanel.addButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()
        let item = app.buttons["layerPanel.addVectorButton"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The add menu should offer a Vector Layer option")
        item.tap()
    }

    /// The panel's "+" is a plain Menu, so a press-and-hold opens it and the Folder item can be
    /// tapped. (A plain tap opens it too, since the `primaryAction` that used to claim the tap for
    /// `addVectorLayer` is gone — see `addVectorLayerFromOpenPanel`.)
    func addFolderFromAddMenu(_ app: XCUIApplication) {
        let addButton = app.buttons["layerPanel.addButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.press(forDuration: 1.0)
        let folderItem = app.buttons["layerPanel.addFolderButton"]
        XCTAssertTrue(folderItem.waitForExistence(timeout: 5))
        folderItem.tap()
    }

    /// Same menu, one item further down: §4.3's compositor node arrives from the "+" the way a
    /// folder does, because it *is* one — a folder whose children are its input slots.
    func addMixNodeFromAddMenu(_ app: XCUIApplication) {
        let addButton = app.buttons["layerPanel.addButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.press(forDuration: 1.0)
        let nodeItem = app.buttons["layerPanel.addMixNodeButton"]
        XCTAssertTrue(nodeItem.waitForExistence(timeout: 5))
        nodeItem.tap()
    }

    /// §4.4's effect layer — a leaf that grades the backdrop beneath it and holds no pixels of its
    /// own — **created the only way it can be now: as a value layer, then flipped into effect mode.**
    ///
    /// There is no "Effect Layer" item in the add menu any more, and this helper's two-step shape is
    /// the point rather than an inconvenience worked around. The effect layer stopped being a
    /// `LayerKind` of its own and became a *mode* of `.value`, told apart by whether `Layer.effect` is
    /// present; a menu entry for it would have been a second way to create one kind, differing only
    /// in which mode it arrived in, and an artist who picked the wrong one would have had to delete
    /// the layer and start again rather than flip the picker already sitting in its options.
    ///
    /// So the route is: add the value layer, open its options, and pick a grade from the Mode row.
    /// **Brightness / Contrast** by default because it is what the retired menu item created — the
    /// identity instance, so a document built by this helper is the same document the old one built;
    /// `slug` is another grade's `effectMenuSlug`.
    ///
    /// Leaves the layer's options panel **open**, exactly as the picker leaves it. Callers that want
    /// the canvas clear should close the panel, which is what the row-based helpers above also expect.
    func addEffectLayerFromAddMenu(_ app: XCUIApplication, slug: String = "brightnesscontrast") {
        addValueLayerFromAddMenu(app)

        // The new layer is active the moment it lands, so one tap on its row opens options rather
        // than merely selecting it — the same two-meanings-of-a-tap the value-layer test relies on.
        let row = app.staticTexts["layerPanel.row.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The add menu should have created a second layer")
        row.tap()

        // One row, not two: a value layer's grades live in its Blend Mode menu below the blends
        // (`LayerPanel.blendOrEffectRow`), which is the owner's merge of the old Mode row into this
        // one. The identifiers are the blend row's for that reason.
        let modeButton = app.buttons["layerOptions.blendModeButton"]
        XCTAssertTrue(modeButton.waitForExistence(timeout: 5),
                      "A value layer's options should offer the Blend Mode row that chooses between its two modes")
        modeButton.tap()

        // `effectMenuSlug(.brightnessContrast(…))` — "Brightness / Contrast" lower-cased with the
        // punctuation stripped. Quoting the slug rather than the label for the reason the slug exists:
        // it survives a rewording of the visible name.
        let item = app.buttons["layerOptions.blendMode.\(slug)"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The Blend Mode menu should list the effect catalogue")
        item.tap()
    }

    /// **The drawing Guide (TODO (88)), added the way an artist adds one** — `+` → Value Layer, its row →
    /// Blend Mode → Guide — with Line Width and Opacity at their ends so its blue reads unambiguously in
    /// a probe (`isGuideBlue`). The value layer lands above the active one, at `layerIndex`, and is left
    /// active with its settings bar up and the layer rail shut.
    func addDrawingGuide(_ app: XCUIApplication, landingAt layerIndex: Int) {
        if !app.buttons["layerPanel.addButton"].exists { openLayerPanel(app) }
        addValueLayerFromAddMenu(app)
        let row = app.staticTexts["layerPanel.row.\(layerIndex)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the value layer landed at \(layerIndex)")
        row.tap()
        let menu = app.buttons["layerOptions.blendModeButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "the value layer's options are up")
        menu.tap()
        let guide = app.buttons["layerOptions.blendMode.guide"]
        // A tap that lands while the options are still sliding in opens nothing (Dec 14: twice in six runs,
        // the options up and the menu shut); a menu that did open is never tapped shut again.
        if !guide.waitForExistence(timeout: 2) { menu.tap() }
        XCTAssertTrue(guide.waitForExistence(timeout: 5), "the Blend Mode menu lists Guide")
        guide.tap()
        closeLayerRail(app)
        let lineWidth = app.sliders["effectSettings.lineWidth"]
        XCTAssertTrue(lineWidth.waitForExistence(timeout: 5), "the Guide's bar is up with its Line Width")
        lineWidth.adjust(toNormalizedSliderPosition: 1)
        app.sliders["effectSettings.opacity"].adjust(toNormalizedSliderPosition: 1)
    }

    /// `RGB.isGuideBlue`, of one pixel as `rgbaPixel` and `MidGestureSampler` read it.
    func isGuideBlue(_ pixel: RGBA?) -> Bool {
        pixel.map { RGB(r: Int($0.r), g: Int($0.g), b: Int($0.b)).isGuideBlue } ?? false
    }

    /// Same menu again, for §4.5's value layer — one flat colour across the canvas.
    func addValueLayerFromAddMenu(_ app: XCUIApplication) {
        let addButton = app.buttons["layerPanel.addButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5), "The layer panel's + button must be on screen")
        addButton.press(forDuration: 1.0)
        let item = app.buttons["layerPanel.addValueButton"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The + menu should list Value Layer")
        item.tap()
    }

    /// Same menu again, for the transformation layer — TRANSFORM_LAYER.md §2 ruling 2's kind of its
    /// own. Until 2026-09-11 a transformation layer was reached by adding a value layer and picking
    /// Transform from its Blend Mode row; that entry is gone, and this is the whole of the route now.
    func addTransformLayerFromAddMenu(_ app: XCUIApplication) {
        let addButton = app.buttons["layerPanel.addButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5), "The layer panel's + button must be on screen")
        addButton.press(forDuration: 1.0)
        let item = app.buttons["layerPanel.addTransformButton"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The + menu should list Transform Layer")
        item.tap()
    }

    /// Returns to the gallery (saving the project) and waits for its tile to appear.
    ///
    /// **`toolbar.galleryButton`, not `square.grid.2x2`.** This read the *implicit* identifier
    /// SwiftUI derives from `Image(systemName:)` until 2026-09-07, when `ed7c8f4` gave the gallery
    /// button the explicit identifier its seven toolbar neighbours already carried — and an explicit
    /// identifier replaces the implicit one, so this lookup silently stopped matching anything. Two
    /// `GalleryRecoveryUITests` and `EraserAndPersistenceUITests`' save/reload round trip went red
    /// together, all three of them here at line 563 and none of them anywhere near the persistence
    /// code they exist to guard. Never reach a control by a glyph name: it is not an identifier the
    /// app promises, and depending on the *absence* of one makes adding one a breaking change.
    @discardableResult
    func saveEditorAndReturnToGallery(_ app: XCUIApplication, named name: String = "Untitled") -> XCUIElement {
        let galleryButton = app.buttons["toolbar.galleryButton"]
        XCTAssertTrue(galleryButton.waitForExistence(timeout: 5),
                      "The editor's toolbar should carry the route back to the gallery")
        galleryButton.tap()
        let tile = app.staticTexts.matching(NSPredicate(format: "label == %@", name)).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "The saved project should show up in the gallery")
        return tile
    }

    func layerCell(_ app: XCUIApplication, layerIndex: Int) -> XCUIElement {
        app.tables["layerPanel.list"].cells.containing(.staticText, identifier: "layerPanel.row.\(layerIndex)").element
    }

    func folderCell(_ app: XCUIApplication, named name: String) -> XCUIElement {
        app.tables["layerPanel.list"].cells.containing(.staticText, identifier: "layerPanel.folder.\(name)").element
    }

    /// Which folder a layer row reports belonging to ("" when top level).
    func rowFolder(_ app: XCUIApplication, layerIndex: Int) -> String {
        app.otherElements["layerPanel.row.\(layerIndex).folder"].value as? String ?? "?"
    }

    /// Drags a row leftward to expose its swipe actions. A plain `swipeLeft()` is a fast flick that
    /// the table sometimes misses, so this drags deliberately instead.
    func revealSwipeActions(_ app: XCUIApplication, layerIndex: Int) {
        let row = app.staticTexts["layerPanel.row.\(layerIndex)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let cell = layerCell(app, layerIndex: layerIndex)
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        let start = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
        start.press(forDuration: 0.05,
                    thenDragTo: start.withOffset(CGVector(dx: -200, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Press and hold past the 0.5s lift, then drag. `dropDY` picks the band of the destination row:
    /// 0.5 lands *on* it (into a folder / group with a layer), 0.95 lands below it.
    func dragRow(_ source: XCUIElement, onto target: XCUIElement, dropDY: CGFloat) {
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.9,
                   thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: dropDY)),
                   withVelocity: .slow, thenHoldForDuration: 0.6)
    }

    /// Draws a line, then keeps reporting subthreshold samples for 1.5 seconds before lifting.
    /// A public thenHoldForDuration emits no stationary moves, so it cannot advance ShapeHoldClock.
    /// The existing multi-segment synthesizer expresses both parts of this single touch. Its 0.5 pt
    /// screen jitter stays below the production 2 canvas-point movement threshold at the asserted
    /// scale, while 50 ms samples span the 0.8 s hold and its 0.1 s timer ticks. Ink alone is not proof
    /// that this worked: every caller must actually reach the exposed adjustable-shape state.
    func drawAndHoldShape(on canvas: XCUIElement, from: CGVector, to: CGVector) throws {
        let transform = canvas.label.split(separator: " ").first { $0.hasPrefix("xform:") }
        let scaleText = transform?.dropFirst("xform:".count).split(separator: ",").first
        let scale = try XCTUnwrap(scaleText.flatMap { Double($0) })
        XCTAssertGreaterThan(scale, 0.25, "PREMISE: 0.5 screen-point hold samples stay below 2 canvas points")
        // The logical app-frame point, not `XCUICoordinate.screenPoint`: `fingerStroke` maps app-frame points
        // into the device's portrait space itself, and `screenPoint` is already there when the window is
        // rotated — mapped twice, a landscape line came out turned a quarter of a turn (vertical, near the
        // dock) and never made the shape the test held.
        let host = canvas.frame
        let start = logicalAppPoint(in: host, normalizedOffset: from)
        let end = logicalAppPoint(in: host, normalizedOffset: to)
        var points = (0...20).map { index in
            let fraction = CGFloat(index) / 20
            return CGPoint(x: start.x + (end.x - start.x) * fraction,
                           y: start.y + (end.y - start.y) * fraction)
        }
        for index in 1...30 {
            points.append(CGPoint(x: end.x + (index.isMultiple(of: 2) ? 0 : 0.5), y: end.y))
        }
        try fingerStroke(through: points, interval: 0.05)
        let adjustable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            canvas.label.split(separator: " ").contains("shape:adjustable")
        }, object: canvas)
        XCTAssertEqual(XCTWaiter.wait(for: [adjustable], timeout: 5), .completed,
                       "PREMISE: the held line is an actual adjustable shape, not freehand ink: \(canvas.label)")
    }

    /// Bakes a shape sitting in the adjustable state, without drawing anything.
    ///
    /// Switching tools is a canvas edit, so it commits whatever is transient — and unlike touching
    /// the canvas it adds no ink of its own. Touching the canvas *also* commits the shape (that is
    /// the point of `testDrawingOverAPendingShapeCommitsItAndDrawsInOneTouch`), but it commits it
    /// and then draws the stroke the touch asked for, so it is no use to a caller that wants to
    /// count exactly what the shape itself laid down.
    func commitPendingShape(on app: XCUIApplication) {
        app.buttons["toolbar.eraserButton"].tap()
        app.buttons["toolbar.brushButton"].tap()
    }

    // MARK: - The brushes menu and the brush editor

    /// Taps a brush row once it is actually hittable.
    ///
    /// **The wait is the assertion, not a sleep.** A row's preview stroke is rendered off the main
    /// thread and written into the row when it arrives (`BrushPreviewRow`), so for the first tens of
    /// milliseconds after the menu opens the list is being rebuilt under XCUITest's snapshot and a
    /// tap resolves no hit point at all — `Computed hit point {-1, -1}`, on a row whose frame is
    /// right there in the tree. A finger is unaffected; the harness is not. Asserting the row
    /// *becomes* hittable says the thing worth saying — the artist can reach this row — and says it
    /// without a fixed delay.
    @discardableResult
    func tapWhenHittable(_ element: XCUIElement, _ message: String = "") -> Bool {
        let what = message.isEmpty ? "Element" : message
        guard element.waitForExistence(timeout: 5) else {
            XCTFail("\(what): never appeared")
            return false
        }
        #if targetEnvironment(simulator)
        guard element.wait(for: \.isHittable, toEqual: true, timeout: 5) else {
            XCTFail("\(what): appeared but never became tappable")
            return false
        }
        element.tap()
        return true
        #else
        // **On the owner's iPad, XCUITest's hittability is not the artist's reach, so it is never asked.** The suite
        // runs portrait (`setUpWithError`) on an iPad held in landscape, and there XCUITest never reports a brush
        // menu's row hittable — on screen, unobstructed, its group list beside it hittable — or fails outright to
        // determine a brush editor item's hittability ("Activation point invalid"), while a touch at the centre of
        // either reaches it (Dec 9, 9b68c93d: AnimationGroupMembership ×5, BlendModes ×1, BrushEditor; the same rows
        // are hittable in landscape on the iPad and in both orientations on an iPad 9 simulator). So on a device the
        // element is touched at its centre once it is enabled, its centre lies in the window and its frame has held
        // still for 0.2 s (a list still being rebuilt moves its rows), and the caller's assertion on what the touch
        // did is the proof that the artist reaches it.
        let window = XCUIApplication().windows.firstMatch.frame
        func ready(_ frame: CGRect) -> Bool { element.isEnabled && window.contains(CGPoint(x: frame.midX, y: frame.midY)) }
        let deadline = Date().addingTimeInterval(5)
        var frame = element.frame
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            let now = element.frame
            if now == frame, ready(now) { break }
            frame = now
        }
        guard ready(element.frame) else {
            XCTFail("\(what): appeared but never became tappable (\(element.frame), window \(window))")
            return false
        }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
        #endif
    }

    /// Opens a stroke tool's **brushes menu** — the two-column library, BRUSH.md §7.1.
    ///
    /// The toolbar button is select-then-toggle (`TopToolbar.selectBrushToolAndTogglePanel`), so
    /// reaching the menu from an arbitrary starting tool takes one tap to select and one to open, and
    /// only one if that tool was already active. Probing for the menu itself is what makes this work
    /// from either state.
    func openBrushLibrary(_ app: XCUIApplication, tool: String = "brush") {
        let prefix = "\(tool)Panel"
        let library = app.scrollViews["\(prefix).groupList"]
        let button = app.buttons["toolbar.\(tool)Button"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        if library.waitForExistence(timeout: 3) { return }
        button.tap()
        XCTAssertTrue(library.waitForExistence(timeout: 5), "The \(tool) library should open")
    }

    /// Opens the **brush editor** — where every brush parameter lives as of BRUSH.md §2.20, and where
    /// this suite's Size / Opacity / Stabilization / Spacing sliders moved to.
    ///
    /// The gesture is §2.20's: one tap selects a brush, a second tap on the *already selected* one
    /// opens the editor. The selected row is found by its `.isSelected` trait rather than by name, so
    /// a caller need not know which brush the document happens to have picked.
    func openBrushEditor(_ app: XCUIApplication, tool: String = "brush") {
        let prefix = "\(tool)Panel"
        let sizeSlider = app.sliders["\(prefix).sizeSlider"]
        if sizeSlider.exists { return }
        openBrushLibrary(app, tool: tool)

        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "\(prefix).brush."))
        guard let selected = rows.allElementsBoundByIndex.first(where: { $0.isSelected }) else {
            XCTFail("Exactly one brush row must read as selected — that highlight is what makes §2.20's second tap unambiguous")
            return
        }
        tapWhenHittable(selected, "The selected brush's row")
        XCTAssertTrue(sizeSlider.waitForExistence(timeout: 5),
                      "A second tap on the selected brush should open the editor")
    }

    /// Sets a stroke tool's diameter through the editor's Size slider (range 1...200 — see
    /// `BrushEditorScreen`), and **closes the editor again**, leaving the brushes menu open.
    ///
    /// **The close is not tidiness; it is what BRUSH.md §2.24 forces.** The editor covers the whole
    /// screen now, so a caller that set a size and then drew on `canvas.host` — which is what every
    /// caller of this does — would be drawing on the editor. Leaving the *menu* open preserves what
    /// those callers rely on next: the first canvas touch dismisses it (`CanvasManager
    /// .interactionBegan`), which is the behaviour they assert.
    func setBrushSize(_ app: XCUIApplication, tool: String = "brush", normalized: CGFloat) {
        let prefix = "\(tool)Panel"
        openBrushEditor(app, tool: tool)
        let slider = app.sliders["\(prefix).sizeSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: normalized)
        closeBrushEditor(app, tool: tool)
    }

    /// Closes the full-screen editor with its Done chevron, back to the brushes menu.
    func closeBrushEditor(_ app: XCUIApplication, tool: String = "brush") {
        let prefix = "\(tool)Panel"
        guard app.sliders["\(prefix).sizeSlider"].exists else { return }
        tapWhenHittable(app.buttons["\(prefix).editorBack"], "The editor's Done chevron")
        XCTAssertTrue(app.sliders["\(prefix).sizeSlider"].waitForNonExistence(timeout: 5),
                      "Done must take the editor down")
    }

    // MARK: - The eraser panel's vector mode

    /// Opens the eraser's brushes menu — the panel that carries the vector mode picker.
    func openEraserPanel(_ app: XCUIApplication) {
        openBrushLibrary(app, tool: "eraser")
    }

    /// Closes the eraser's panel (and the editor behind it, whichever of the two was showing), leaving
    /// the canvas unobstructed.
    func closeEraserPanel(_ app: XCUIApplication) {
        app.buttons["toolbar.eraserButton"].tap()
        XCTAssertTrue(app.scrollViews["eraserPanel.groupList"].waitForNonExistence(timeout: 5),
                      "The eraser panel should close, leaving the canvas unobstructed")
        XCTAssertTrue(app.sliders["eraserPanel.sizeSlider"].waitForNonExistence(timeout: 5),
                      "…and so should the editor behind it, whichever of the two was showing")
    }

    /// The segmented control that picks the vector eraser's mode; present in the eraser panel on a
    /// vector layer only.
    func vectorEraserModePicker(_ app: XCUIApplication) -> XCUIElement {
        app.segmentedControls["eraserPanel.vectorModePicker"]
    }

    /// What the last finished vector gesture did while the pen was down, from `canvas.host`'s value
    /// (`StrokeCanvasView.lastVectorGestureTrace`): the live picture's role and how many frames of it
    /// reached the screen, whole-layer base renders started, how many times the picture went back to
    /// an older revision of the cel, and the eraser ring's on-screen diameter in points.
    struct VectorGestureTrace {
        let role: String
        let frames: Int, baseRenders: Int, regressions: Int, ringDiameter: Int
    }

    func gestureTrace(_ canvas: XCUIElement) -> VectorGestureTrace? {
        guard let value = canvas.value as? String else { return nil }
        let parts = value.split(separator: ",").map(String.init)
        let numbers = parts.dropFirst().compactMap { Int($0) }
        guard parts.count == 5, numbers.count == 4 else { return nil }
        return VectorGestureTrace(role: parts[0], frames: numbers[0], baseRenders: numbers[1],
                                  regressions: numbers[2], ringDiameter: numbers[3])
    }

    /// Taps the named segment of the mode picker in the (open) eraser panel.
    func pickVectorEraserMode(_ app: XCUIApplication, _ segment: String) {
        let picker = vectorEraserModePicker(app)
        XCTAssertTrue(picker.waitForExistence(timeout: 5),
                      "The vector mode picker should be present on a vector layer")
        let button = picker.buttons[segment]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "The picker should offer a '\(segment)' segment")
        button.tap()
        XCTAssertTrue(button.isSelected, "Tapping '\(segment)' should select it")
    }

    /// Opens the eraser panel, taps the named segment, and closes the panel again — leaving the
    /// eraser selected and the canvas clear to draw on. **A new document's eraser is on Cut**
    /// (`VectorEraserMode.default`), so a test that needs any other mode has to pick it.
    func selectVectorEraserMode(_ app: XCUIApplication, _ segment: String) {
        openEraserPanel(app)
        pickVectorEraserMode(app, segment)
        closeEraserPanel(app)
    }

    // MARK: - The Move box on the glass

    /// The Move box as `x,y,w,h` in `canvas.host`'s unit square — `CanvasView.Coordinator
    /// .publishCanvasState`'s `movebox:` field, in the units `inkProbe` reads the canvas in — or nil
    /// while no box is up.
    func moveBox(_ app: XCUIApplication) -> CGRect? {
        let parts = readField(app, "movebox:").split(separator: ",").compactMap { Double($0) }
        guard parts.count == 4 else { return nil }
        return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
    }

    /// The box once it has stopped moving — **three reads 0.3 s apart that agree**. The box is up
    /// before the canvas has been fitted to its host, and after a drag it is published on the pass
    /// that follows, so a single read can be a real box in the wrong place.
    func settledMoveBox(_ app: XCUIApplication, timeout: TimeInterval = 10) -> CGRect? {
        let deadline = Date().addingTimeInterval(timeout)
        var agreeing = 0
        var last: CGRect?
        while Date() < deadline {
            let now = moveBox(app)
            agreeing = (now != nil && now == last) ? agreeing + 1 : 0
            last = now
            if agreeing >= 3 { return now }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return nil
    }

    // MARK: - The paper on the glass

    /// The fresh, untransformed paper's rect in the host's unit square, aspect-fitted and centred.
    /// Pass the same size used to create a non-square document; the default matches the ordinary
    /// 2048×2048 launch. **Measure against this rather than against the host** whenever "on the paper"
    /// is the subject — a normalized offset off it makes every assertion vacuous.
    func paperRect(in canvas: XCUIElement,
                   canvasSize: CGSize = CGSize(width: 2048, height: 2048)) -> CGRect {
        let frame = canvas.frame
        let scale = min(frame.width / canvasSize.width, frame.height / canvasSize.height)
        let size = CGSize(width: canvasSize.width * scale, height: canvasSize.height * scale)
        return CGRect(x: (frame.width - size.width) / 2, y: (frame.height - size.height) / 2,
                      width: size.width, height: size.height).applying(
                        CGAffineTransform(scaleX: 1 / frame.width, y: 1 / frame.height))
    }

    /// A point given in fractions of the **paper** (which may be negative — off it), as host fractions.
    func onHost(_ paper: CGRect, _ x: Double, _ y: Double) -> CGVector {
        CGVector(dx: paper.minX + paper.width * x, dy: paper.minY + paper.height * y)
    }

    /// How many of 201 evenly spaced paper columns along one row, over `span` of the paper's width,
    /// read as ink.
    func inkColumnCount(_ probe: (Double, Double) -> Bool, _ paper: CGRect, row: Double,
                        span: ClosedRange<Double>) -> Int {
        (0...200).map { span.lowerBound + (span.upperBound - span.lowerBound) * Double($0) / 200 }
            .filter { probe(paper.minX + paper.width * $0, paper.minY + paper.height * row) }.count
    }

    /// A drag that starts on `from`, holds still long enough for a drag-start to be armed, and travels
    /// `paperDX` of the paper's width at a finger's pace — dozens of touch-moves.
    func dragAcross(_ canvas: XCUIElement, from: CGVector, paperDX: Double, paper: CGRect) {
        let start = canvas.coordinate(withNormalizedOffset: from)
        let points = paper.width * canvas.frame.width * paperDX
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: points, dy: 0)),
                    withVelocity: XCUIGestureVelocity(240), thenHoldForDuration: 0.3)
    }

    // MARK: - Reading ink off the canvas

    /// One screenshot of the canvas, as a colour probe in the element's displayed coordinate system.
    /// A scan retains one shared raw buffer instead of taking another screenshot per pixel.
    func pixelProbe(_ canvas: XCUIElement) throws -> (Double, Double) -> RGBA {
        let pixels = try XCTUnwrap(ScreenshotPixels(canvas.screenshot().image))
        return { pixels.pixel(normalizedX: $0, normalizedY: $1) }
    }

    /// Counts nonwhite pixel rows in one displayed column inside each normalized band.
    /// Reads one screenshot; callers choose bands inside the white paper.
    func inkedColumnHeights(of element: XCUIElement, dx: Double,
                            bands: [Double], halfBand: Double) throws -> [Int] {
        let picture = try XCTUnwrap(ScreenshotPixels(element.screenshot().image))
        let height = picture.height
        return bands.map { centre in
            let low = max(Int((centre - halfBand) * Double(height)), 0)
            let high = min(Int((centre + halfBand) * Double(height)), height - 1)
            return (low...high).count { row in
                let pixel = picture.pixel(normalizedX: dx, normalizedY: (Double(row) + 0.5) / Double(height))
                return !(pixel.r > 240 && pixel.g > 240 && pixel.b > 240)
            }
        }
    }

    /// One screenshot of the canvas, as an "is there ink at this normalized point" probe.
    ///
    /// **Ink is *dark*, not merely "not white", and that distinction cost `DistortUITests` two runs.** The
    /// canvas is letterboxed inside a black `canvas.host`, so a not-white test answers `true` for
    /// every pixel of the margin — which made `inkTopLeft` return the search window's own corner, put
    /// every subsequent gesture off the paper entirely, and read exactly like an overlay that was
    /// ignoring touches. Both operands of a probe have to be the two things you meant to compare.
    func inkProbe(_ canvas: XCUIElement) throws -> (Double, Double) -> Bool {
        let pixel = try pixelProbe(canvas)
        return { self.isInk(pixel($0, $1)) }
    }

    /// A probe taken once the canvas has stopped changing — **two consecutive readings that agree**,
    /// or the last one at the deadline.
    ///
    /// **"The canvas at rest" is becoming an *eventual* state rather than an immediate one.** The
    /// bake-wiring work serves the resting canvas from a baked frame that arrives after the gesture
    /// (MEASURED 0.40 s after a stroke, 0.024 s after a frame step), so a screenshot taken on the
    /// line after `Done` can catch the frame before the commit landed. Waiting for *stability* rather
    /// than for the answer is what keeps that from turning into a test that passes by retrying until
    /// it likes what it sees: the assertions below still run once, against whatever settled.
    ///
    /// `window` is the region of the host, in normalized units, that the fingerprint samples — the
    /// part of the picture the caller is about to measure. The default is `DistortUITests`' right
    /// half; a test whose ink lives elsewhere names its own.
    func settledProbe(_ canvas: XCUIElement,
                      window: CGRect = CGRect(x: 0.45, y: 0.15, width: 0.45, height: 0.40),
                      timeout: TimeInterval = 6) throws -> (Double, Double) -> Bool {
        // A coarse fingerprint of the region the piece lives in — cheap to compare, and it changes
        // whenever the artwork under it does.
        func fingerprint(_ probe: (Double, Double) -> Bool) -> [Bool] {
            (0..<24).flatMap { yi in (0..<24).map { xi in
                probe(window.minX + window.width * Double(xi) / 24,
                      window.minY + window.height * Double(yi) / 24)
            } }
        }
        var probe = try inkProbe(canvas)
        var previous = fingerprint(probe)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let next = try inkProbe(canvas)
            let current = fingerprint(next)
            probe = next
            if current == previous { return probe }
            previous = current
        }
        return probe
    }

    /// How wide the ink is along one row, in normalized units, over a window known to contain it.
    func inkedWidth(_ probe: (Double, Double) -> Bool, row dy: Double,
                            from x0: Double = 0.50, to x1: Double = 0.90) -> Double {
        let steps = 300
        let hits = (0...steps).filter { probe(x0 + (x1 - x0) * Double($0) / Double(steps), dy) }.count
        return (x1 - x0) * Double(hits) / Double(steps)
    }

    /// The top-left corner of the inked block, measured rather than assumed.
    ///
    /// **XCUITest's synthetic drags undershoot by a timing-dependent amount** (`performDrag`'s own
    /// note), so the selection rectangle a test asks for is not the one it gets — and the corner grip
    /// is `TransformHandleView`'s fixed 24×24 in *canvas* points inside a container scaled to the
    /// screen, i.e. under ten screen points across at the default canvas size. That is BUGS.md's
    /// shrink-with-zoom entry arriving on a second tool, exactly as LASSO_MOVE.md §6 predicts, and it
    /// leaves no margin for aiming at a coordinate the drag never reached. Measuring the block that
    /// actually landed removes the whole class of miss, and needs no accessibility affordance —
    /// `canvas.host` is an accessibility element in its own right, which hides every descendant, so a
    /// grip inside it cannot be addressed by identifier at all (`Coordinator.publishCanvasState`'s
    /// own note records the same wall for the text editor).
    func inkTopLeft(_ probe: (Double, Double) -> Bool,
                            in window: CGRect) throws -> CGPoint {
        var minX = 1.0, minY = 1.0
        let steps = 300
        for xi in 0...steps {
            for yi in 0...steps where yi % 3 == 0 {
                let x = window.minX + window.width * Double(xi) / Double(steps)
                let y = window.minY + window.height * Double(yi) / Double(steps)
                guard probe(x, y) else { continue }
                minX = min(minX, x)
                minY = min(minY, y)
            }
        }
        guard minX < 1, minY < 1 else { throw XCTSkip("no ink found in \(window)") }
        return CGPoint(x: minX, y: minY)
    }


    /// How tall the ink is down one column, in normalized units — `inkedWidth`'s transpose, and the
    /// measurement a horizontal line's *thickness* needs.
    func inkedHeight(_ probe: (Double, Double) -> Bool, column dx: Double,
                             from y0: Double = 0.05, to y1: Double = 0.55) -> Double {
        let steps = 500
        let hits = (0...steps).filter { probe(dx, y0 + (y1 - y0) * Double($0) / Double(steps)) }.count
        return (y1 - y0) * Double(hits) / Double(steps)
    }

    /// Unfolds the Select panel's edit band — Colour, Brush, Size, Opacity — which since TODO (90)
    /// sits behind the action row's Edit icon rather than taking a row of its own. A selection must
    /// already be up: the icon is disabled without one, like every other tab in that row.
    func openSelectionEditBand(_ app: XCUIApplication) {
        let edit = app.buttons["selectPanel.editDisclosure"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "the Select panel's action row carries the Edit icon")
        XCTAssertTrue(edit.isEnabled, "a selection is up, so the Edit icon is live")
        if edit.value as? String != "expanded" { edit.tap() }
        XCTAssertEqual(edit.value as? String, "expanded", "pressing Edit unfolds the band")
    }

    /// **The worst difference of any one channel of any one pixel between two buffers** — what "the
    /// canvas did not change" means in 8-bit: 0 is identical, and a held picture handing over to the
    /// base that replaces it should read single digits, not tens.
    func worstChannelDifference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        XCTAssertFalse(a.isEmpty, "Setup: the screenshot has pixels")
        XCTAssertEqual(a.count, b.count, "Setup: two shots of one element are the same size")
        var worst = 0
        for i in 0..<min(a.count, b.count) { worst = max(worst, abs(Int(a[i]) - Int(b[i]))) }
        return worst
    }

    /// Keeps a screenshot in the test's result bundle, so a run can be looked at and not only read — the
    /// bar for a visible feature is that someone saw it. `subject` is the app, one element of it (the
    /// canvas) or `XCUIScreen.main`; `lifetime` is `.keepAlways` unless a suite that attaches a great many
    /// asks to keep only the failures'.
    func attachScreenshot(_ subject: XCUIScreenshotProviding, _ name: String,
                          lifetime: XCTAttachment.Lifetime = .keepAlways) {
        let shot = XCTAttachment(screenshot: subject.screenshot())
        shot.name = name
        shot.lifetime = lifetime
        add(shot)
    }

    // MARK: - Measuring in screen points (shared by the text editor's UI tests)
    //
    // **Everything is in absolute screen points, converted to `canvas.host`'s normalised space only at
    // the instant of a reading.** The canvas pans to keep a box clear of the keyboard, so a normalised
    // coordinate read before the pan is a different screen point after it — which is how this test's
    // first drafts aimed a drag 100 pt above the words and measured the Text panel's card as ink.
    // Points are the one currency that does not move.

    /// `rect` (screen points) as a window of `canvas.host`'s own frame *now*.
    func canvasWindow(_ rect: CGRect, in canvas: XCUIElement) -> CGRect {
        let frame = canvas.frame
        return CGRect(x: (rect.minX - frame.minX) / frame.width, y: (rect.minY - frame.minY) / frame.height,
                      width: rect.width / frame.width, height: rect.height / frame.height)
    }

    /// What the words look like inside `rect`: where the ink starts, where it ends, and how much of it
    /// there is — all in screen points, off one settled screenshot.
    func inkReading(_ canvas: XCUIElement, in rect: CGRect) throws -> (topLeft: CGPoint, right: CGFloat, ink: Int) {
        let frame = canvas.frame
        let win = canvasWindow(rect, in: canvas)
        let probe = try settledProbe(canvas, window: win)
        let tl = try inkTopLeft(probe, in: win)
        var right = win.minX, ink = 0
        let columns = 320, rows = 120
        for xi in 0..<columns {
            let x = win.minX + win.width * Double(xi) / Double(columns)
            for yi in 0..<rows where probe(x, win.minY + win.height * Double(yi) / Double(rows)) {
                right = max(right, x)
                ink += 1
            }
        }
        return (CGPoint(x: frame.minX + tl.x * frame.width, y: frame.minY + tl.y * frame.height),
                frame.minX + right * frame.width, ink)
    }

    /// A drag between two screen points — `dragOnCanvas`'s press-and-drag, aimed in points.
    func dragInPoints(_ app: XCUIApplication, from: CGPoint, to: CGPoint) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: from.x, dy: from.y))
            .press(forDuration: 0.15, thenDragTo: origin.withOffset(CGVector(dx: to.x, dy: to.y)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    /// **A tap synthesised while the keyboard is still leaving can land on the keyboard.** It slides away
    /// over the bottom of the screen — over the side toolbar's undo button among much else — and
    /// XCUITest reads a button's frame and then taps a point, so a press on anything down there during the
    /// slide is a press on the keyboard. Wait for it to be gone, and a moment more for the slide's last
    /// frames, before pressing anything. (Nothing is laid out around the keyboard — `ContentView` — so
    /// there is no layout to wait for.)
    func waitForTheKeyboardToLeave(_ app: XCUIApplication) {
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 15),
                      "the keyboard did not go away within 15 s")
        Thread.sleep(forTimeInterval: 0.6)
    }

    // MARK: - Writing words

    /// **Where the first words go, and why it is high.** The docked Text panel and the keyboard cover the
    /// lower part of the paper, so a box placed there is panned up to clear them, and a pixel probe aimed
    /// at the spot it was placed reads the panel's dark card instead of the words. Placed this high it
    /// needs no pan at all.
    static let wordsOffset = CGVector(dx: 0.55, dy: 0.16)

    /// The high words window within the supplied rectangle, in that rectangle's coordinate units.
    func wordsWindow(in host: CGRect) -> CGRect {
        // To 0.87 of the host in landscape, where the paper ends at ~0.89 and the black beyond it reads as ink.
        CGRect(x: host.minX + 0.45 * host.width, y: host.minY + 0.145 * host.height,
               width: (host.width > host.height ? 0.42 : 0.54) * host.width, height: 0.09 * host.height)
    }

    /// **The paper the Text card leaves visible while the keyboard is up, from the toolbar to the card's own top edge** —
    /// the words' window when they are read with the keyboard still up. On a landscape iPad the card stands on the
    /// keyboard (about host row 0.17) and the box being typed into is panned above it, so the fixed `wordsWindow` is
    /// under the card. Read after the keyboard has gone, the card is back on the dock and the same call answers the
    /// old window (its bottom is held to `wordsWindow`'s). Measure it when it is read: it moves with the keyboard.
    func wordsStrip(_ app: XCUIApplication, in canvas: XCUIElement) -> CGRect {
        let host = canvas.frame
        let top = toolbarBottom(app, canvas) + 0.01
        // 0.035 above the card (28 pt): its shadow is cast up over the paper and reads as "not white" for ~20 pt.
        let bottom = min(dockTop(app, canvas) - 0.035, 0.235)
        return CGRect(x: host.minX + 0.45 * host.width, y: host.minY + top * host.height,
                      width: (host.width > host.height ? 0.42 : 0.54) * host.width,
                      height: max(0.02, bottom - top) * host.height)
    }

    /// Add → Add Text, a tap at the supplied host offset (default `wordsOffset`) and `string` typed
    /// into the box — the box left open, the keyboard up. Returns its top-left in screen points.
    func writeWords(_ string: String, _ app: XCUIApplication, _ canvas: XCUIElement,
                    at requestedOffset: CGVector? = nil) -> CGPoint {
        let offset = requestedOffset ?? Self.wordsOffset
        let host = canvas.frame
        app.buttons["toolbar.addButton"].tap()
        let addText = app.buttons["add.addTextRow"]
        XCTAssertTrue(addText.waitForExistence(timeout: 5), "PREMISE: the Add menu lists Add Text")
        addText.tap()
        XCTAssertTrue(app.buttons["textPanel.fontButton"].waitForExistence(timeout: 5), "PREMISE: the text panel is up")
        let topLeft = CGPoint(x: host.minX + offset.dx * host.width, y: host.minY + offset.dy * host.height)
        canvas.coordinate(withNormalizedOffset: offset).tap()
        XCTAssertTrue(waitForTextState(app, "editing"), "PREMISE: a live text box (text:\(readTextState(app)))")
        typeIntoTextBox(string, app, at: CGPoint(x: topLeft.x + 0.01 * host.width, y: topLeft.y + 0.01 * host.height))
        return topLeft
    }

    // MARK: - Turning the device

    /// Turns the device and waits until the app is laid out for it, answering the window's frame. Every
    /// test starts in `suiteOrientation()` (`setUpWithError`); a test that needs a particular one sets
    /// `XCUIDevice.shared.orientation` before it launches, and one that turns mid-test uses this.
    @discardableResult
    func rotateDevice(_ app: XCUIApplication, to orientation: UIDeviceOrientation) -> CGRect {
        XCUIDevice.shared.orientation = orientation
        let wantsLandscape = orientation.isLandscape
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            let window = app.windows.firstMatch.frame
            if (window.width > window.height) == wantsLandscape { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return app.windows.firstMatch.frame
    }

    // MARK: - The timeline's size

    /// Drags the timeline's grab handle up by `points` — down for a negative number — and answers how far
    /// the timeline's own top edge actually travelled, which is not `points`, because XCUITest's
    /// synthetic drags undershoot (`performDrag`'s note) and because the height is clamped.
    @discardableResult
    func dragTimelineGrabHandle(_ app: XCUIApplication, by points: CGFloat) -> CGFloat {
        let handle = app.buttons["timeline.collapseButton"]
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let before = handle.frame.minY
        // An empty stretch of the top bar, between the left group of buttons and the transport: the whole
        // bar is the grab handle, and a drag that begins on a button presses it — beside the collapse
        // chevron that opens the frame-rate panel, at the bar's centre it starts playback.
        let panel = app.otherElements["timeline.panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: window.frame.width * 0.32, dy: panel.frame.minY + 34))
        start.press(forDuration: 0.2,
                    thenDragTo: start.withOffset(CGVector(dx: 0, dy: -points)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        // The bar re-lays out as the handle lets go (a short panel is rebuilt around its smaller height), so the
        // chevron is waited for rather than read at once.
        XCTAssertTrue(handle.waitForExistence(timeout: 5), "the collapse chevron is back after the drag")
        return before - handle.frame.minY
    }

    // MARK: - Staggered multi-touch

    /// **Two fingers, each travelling from where it lands to its own end point** — a pinch, a drag, or
    /// both at once, which is the one shape XCUITest's public `pinch` cannot make (it holds the
    /// centroid still).
    ///
    /// Both touches go through the event synthesiser XCUITest's own gestures are built on
    /// (`XCPointerEventPath`, `XCSynthesizedEventRecord` in XCUIAutomation), reached by selector
    /// because it is not public API; a missing class or selector is an `XCTSkip` naming it rather than
    /// a crash. `a` lands first and `b` lands `stagger` seconds later, in a separate touch event —
    /// XCUITest's public multi-touch gestures deliver both touches in a *single* `touchesBegan`
    /// (`CanvasTransformFreezeUITests`' header has the measurement), so every recognizer that asks
    /// "is this touch one of a batch?" answers yes and the first finger is never seen alone. The
    /// owner's recordings say a real hand never does that: `recording-20260923-200911` puts its two
    /// fingers down 10–20 ms apart, in two events, on every gesture in the file.
    ///
    /// - Parameters:
    ///   - from, to: points in the app's logical frame space. The conversion below maps them to the
    ///     portrait event coordinates expected by the private pointer-event API exactly once.
    ///   - stagger: how long after `a` the second finger lands.
    ///   - duration: how long the travel takes, after the second finger is down.
    ///   - steps: how many intermediate positions each finger reports on the way.
    func twoFingerGesture(from: (a: CGPoint, b: CGPoint), to: (a: CGPoint, b: CGPoint),
                          stagger: TimeInterval = 0.02, duration: TimeInterval = 0.6,
                          steps: Int = 12) throws {
        let lifts = stagger + duration + 0.02
        try fingersGesture([
            GestureFinger(from: from.a, to: to.a, lands: 0, travels: stagger...(stagger + duration), lifts: lifts),
            GestureFinger(from: from.b, to: to.b, lands: stagger, travels: stagger...(stagger + duration), lifts: lifts)
        ], steps: steps)
    }

    /// One finger of a `fingersGesture`: where it lands and when, the stretch of time it travels over, and
    /// when it lifts. A finger that stays where it landed passes nil for `to`.
    struct GestureFinger {
        let from: CGPoint
        var to: CGPoint?
        let lands: TimeInterval
        var travels: ClosedRange<TimeInterval> = 0...0
        let lifts: TimeInterval
    }

    /// **Any number of fingers, each on its own clock** — the taps and joinings a hand makes, whose fingers
    /// land and lift in events of their own. See `twoFingerGesture` for how they are synthesised. Give the
    /// fingers in the order they land and lift the last of them first: the synthesiser matches the
    /// contacts of one event to the last's by their place in the list, so an earlier finger that lifts
    /// before a later one hands it its own place — and the later one jumps there. It cannot put a third down
    /// beside two already there without doing the same.
    func fingersGesture(_ fingers: [GestureFinger], steps: Int = 12) throws {
        let screenToPortrait = SynthesizedTouch.screenToPortrait()
        let paths: [AnyObject] = try fingers.map { finger in
            let path = try SynthesizedTouch.path(at: finger.from.applying(screenToPortrait), offset: finger.lands)
            if let to = finger.to {
                for step in 1...steps {
                    let t = Double(step) / Double(steps)
                    let point = CGPoint(x: finger.from.x + (to.x - finger.from.x) * t, y: finger.from.y + (to.y - finger.from.y) * t)
                    try SynthesizedTouch.move(path, to: point.applying(screenToPortrait),
                                              at: finger.travels.lowerBound + (finger.travels.upperBound - finger.travels.lowerBound) * t)
                }
            }
            try SynthesizedTouch.lift(path, at: finger.lifts)
            return path
        }
        try SynthesizedTouch.synthesize(paths, named: "\(fingers.count)-finger gesture")
    }

    /// One sample of a `fingersAlong` track: where the finger is, `at` seconds into the gesture.
    struct FingerSample {
        let at: TimeInterval
        let point: CGPoint
    }

    /// **Fingers that each follow a path of their own**, in app points — the first sample is where the
    /// finger lands, the last where it lifts: the turn-then-hold that a `GestureFinger`'s one straight
    /// segment cannot make. The synthesiser and its ordering rule are `fingersGesture`'s.
    func fingersAlong(_ tracks: [[FingerSample]]) throws {
        let screenToPortrait = SynthesizedTouch.screenToPortrait()
        let paths: [AnyObject] = try tracks.map { track in
            let first = try XCTUnwrap(track.first, "a finger track needs at least the sample it lands at")
            let path = try SynthesizedTouch.path(at: first.point.applying(screenToPortrait), offset: first.at)
            for sample in track.dropFirst() {
                try SynthesizedTouch.move(path, to: sample.point.applying(screenToPortrait), at: sample.at)
            }
            try SynthesizedTouch.lift(path, at: (track.last?.at ?? first.at) + 0.01)
            return path
        }
        try SynthesizedTouch.synthesize(paths, named: "\(tracks.count)-finger track")
    }

    /// **A pinch in the upper-left of `element`, where no docked panel and no rail's menu reaches.**
    /// `XCUIElement.pinch` straddles the element's middle, and the canvas element is the whole window:
    /// with a tall panel docked above the timeline (Text, the colour wheels, an effect's settings) or the
    /// layer rail's menus open, the middle of it is *theirs*, one of the two fingers lands on one of
    /// them, and the canvas never sees a pinch. A test that is about the canvas moving while such a panel
    /// is up pinches where none is — halfway up the space above the dock (`aboveTheDock`), left of the
    /// rail. Both fingers land in one event, as `pinch` lands them.
    func pinchAboveTheDock(_ app: XCUIApplication, _ element: XCUIElement, scale: CGFloat) throws {
        let frame = element.frame
        let dock = dockTop(app, hostFrame: frame)
        let centre = logicalAppPoint(in: frame, normalizedOffset: CGVector(dx: 0.16, dy: dock * 0.5))
        let spread: CGFloat = 40
        try twoFingerGesture(from: (CGPoint(x: centre.x - spread, y: centre.y), CGPoint(x: centre.x + spread, y: centre.y)),
                             to: (CGPoint(x: centre.x - spread * scale, y: centre.y),
                                  CGPoint(x: centre.x + spread * scale, y: centre.y)),
                             stagger: 0, duration: 0.5)
    }

    /// Returns a logical app-frame point using the same measured frame used by geometry assertions.
    /// Avoids mixing a separately-read element frame with `XCUICoordinate.screenPoint` during rotation.
    func logicalAppPoint(in frame: CGRect, normalizedOffset: CGVector) -> CGPoint {
        CGPoint(x: frame.minX + frame.width * normalizedOffset.dx,
                y: frame.minY + frame.height * normalizedOffset.dy)
    }

    /// **A two-finger pan in the currently exposed canvas band**, with the two fingers landing in
    /// separate touch events `stagger` seconds apart. Both starts and their translated endpoints stay
    /// between the toolbar and the timeline/docked card, so the whole gesture reaches the canvas.
    func panAboveTheDock(_ app: XCUIApplication, _ canvas: XCUIElement, stagger: TimeInterval,
                         delta: CGVector = CGVector(dx: 60, dy: 40)) throws {
        let host = canvas.frame
        guard host.width > 0, host.height > 0 else {
            XCTFail("PREMISE: canvas host has no measurable frame: \(host)")
            return
        }
        let toolbar = app.buttons["toolbar.galleryButton"].frame
        let timeline = app.otherElements["timeline.panel"]
        let card = app.descendants(matching: .any)["bottomDock.card"].firstMatch
        let toolbarEdge = toolbarBottom(app, hostFrame: host)
        let dockEdge = dockTop(app, hostFrame: host)
        let margin = 8.0 / Double(host.height)
        let exposedLow = toolbarEdge + margin
        let exposedHigh = dockEdge - margin
        let deltaY = Double(delta.dy / host.height)
        let startLow = max(exposedLow, exposedLow - deltaY)
        let startHigh = min(exposedHigh, exposedHigh - deltaY)
        let measuredFrames = "window=\(app.windows.firstMatch.frame), host=\(host), toolbar=\(toolbar), "
            + "timeline=\(timeline.exists ? timeline.frame : .zero), card=\(card.exists ? card.frame : .zero), "
            + "toolbarBottom=\(toolbarEdge), dockTop=\(dockEdge), exposed=\(exposedLow)...\(exposedHigh), "
            + "startBand=\(startLow)...\(startHigh), delta=\(delta)"
        guard startLow < startHigh else {
            let attachment = XCTAttachment(string: measuredFrames)
            attachment.name = "Measured canvas pan corridor"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("PREMISE: no exposed canvas corridor can contain this pan; \(measuredFrames)")
            return
        }

        let rowA = startLow + (startHigh - startLow) * 0.25
        let rowB = startLow + (startHigh - startLow) * 0.5
        let start = (a: logicalAppPoint(in: host, normalizedOffset: CGVector(dx: 0.10, dy: rowA)),
                     b: logicalAppPoint(in: host, normalizedOffset: CGVector(dx: 0.22, dy: rowB)))
        func end(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + delta.dx, y: point.y + delta.dy) }
        func hostRow(_ point: CGPoint) -> Double { Double((point.y - host.minY) / host.height) }
        let finish = (a: end(start.a), b: end(start.b))
        let rows = [hostRow(start.a), hostRow(start.b), hostRow(finish.a), hostRow(finish.b)]
        let geometry = measuredFrames + "\nappStart=\(start), appFinish=\(finish), hostRows=\(rows)"
        let attachment = XCTAttachment(string: geometry)
        attachment.name = "Measured canvas pan corridor in app space"
        attachment.lifetime = .keepAlways
        add(attachment)
        let allClear = rows.allSatisfy { $0 >= exposedLow && $0 <= exposedHigh }
        XCTAssertTrue(allClear, "PREMISE: every pan start/end must clear toolbar and dock by 8pt; "
                      + "rows=\(rows), points=\(start)/\(finish); \(geometry)")
        guard allClear else { return }
        try twoFingerGesture(from: start, to: finish, stagger: stagger, duration: 0.4, steps: 8)
    }

    /// **One finger drags while a second lands on the glass beside it** — the shape of TODO (146)'s
    /// gesture with a finger standing in for the pen, since XCUITest cannot synthesise a Pencil.
    ///
    /// The dragging finger sits still until 0.6 s and then travels `delta` over `travel` seconds. The
    /// second finger lands (`holdLandsAt`) *after the drag has begun* and *before it has moved* — the
    /// order in which a hand presses to steady a pen — and, by default, past `PrecisionDrag.joinDelay`:
    /// sooner and the two came down together, which on a Move box is a canvas gesture (LASSO_MOVE.md
    /// §5.34). It rests, drifting by `holdDrift` over the same
    /// stretch as a resting finger does and as a two-finger pan is made of, so a drag that is meant to
    /// own the canvas is tested against both. `holding` nil is the control: the same drag with nothing
    /// beside it.
    ///
    /// **The second finger lifts first, and that is not tidiness.** The synthesiser builds each event as
    /// an array of positions indexed by finger, so a finger that lifts while an earlier-indexed one is
    /// still down shifts the survivor into the lifted one's slot, and UIKit sees one touch jump across
    /// the screen rather than one end and one continue — MEASURED here: the dragging touch's location
    /// leapt to the other finger's the moment the first lifted, and the box followed it. A real hand
    /// does not do that; the synthesiser does. For the same reason a finger that lands *before* the
    /// dragging one cannot be driven faithfully — the touch the overlay is handed is replaced mid-drag.
    ///
    /// - Parameters:
    ///   - from: where the dragging finger lands, normalised within `element`.
    ///   - holding: where the second lands, normalised within `element`; nil for none.
    ///   - holdLandsAt: when it lands, in seconds from the dragging finger's touch-down. The drag moves
    ///     from 0.6 s to 1.6 s, so a value past 0.6 lands the second finger in the middle of it.
    func dragWithAFingerHeldBeside(_ element: XCUIElement, from: CGVector, delta: CGVector,
                                   holding: CGVector?, holdDrift: CGVector = .zero,
                                   holdLandsAt: TimeInterval = PrecisionDrag.joinDelay + 0.15,
                                   travel: TimeInterval = 1.0) throws {
        let begin = 0.6, steps = 20
        let screenToPortrait = SynthesizedTouch.screenToPortrait()
        // Logical window points, from the frame the geometry assertions read: `XCUICoordinate.screenPoint`
        // is already the rotated portrait point once the device is landscape, which `screenToPortrait`
        // would then rotate a second time (and `delta` is a logical offset either way).
        let frame = element.frame
        func logical(_ offset: CGVector) -> CGPoint {
            logicalAppPoint(in: frame, normalizedOffset: offset)
        }
        let origin = logical(from)
        let dragging = try SynthesizedTouch.path(at: origin.applying(screenToPortrait), offset: 0)
        for step in 1...steps {
            let t = Double(step) / Double(steps)
            try SynthesizedTouch.move(dragging, to: CGPoint(x: origin.x + delta.dx * t, y: origin.y + delta.dy * t)
                                        .applying(screenToPortrait), at: begin + travel * t)
        }
        let heldLifts = begin + travel + 0.05
        guard let holding else {
            try SynthesizedTouch.lift(dragging, at: heldLifts)
            try SynthesizedTouch.synthesize([dragging], named: "one-finger drag")
            return
        }
        let rest = logical(holding)
        let held = try SynthesizedTouch.path(at: rest.applying(screenToPortrait), offset: holdLandsAt)
        for step in 1...steps {
            let t = Double(step) / Double(steps)
            // A finger that lands during the travel moves only after it lands: the synthesiser refuses a
            // path whose offsets go backwards.
            try SynthesizedTouch.move(held, to: CGPoint(x: rest.x + holdDrift.dx * t, y: rest.y + holdDrift.dy * t)
                                        .applying(screenToPortrait), at: max(begin + travel * t, holdLandsAt + 0.001 * Double(step)))
        }
        try SynthesizedTouch.lift(held, at: heldLifts)
        try SynthesizedTouch.lift(dragging, at: heldLifts + 0.2)
        try SynthesizedTouch.synthesize([dragging, held], named: "drag with a finger held beside")
    }

    /// **One finger through `points`, in order** — the stroke shapes the public drag cannot make: a pen
    /// that lands and wanders before it commits to a direction, one that lifts with a hook. Each point
    /// is reported `interval` seconds after the one before, by the synthesiser the gestures above use,
    /// and the call returns once the finger has lifted.
    func fingerStroke(through points: [CGPoint], interval: TimeInterval = 0.02) throws {
        guard let first = points.first else { return }
        let screenToPortrait = SynthesizedTouch.screenToPortrait()
        let path = try SynthesizedTouch.path(at: first.applying(screenToPortrait), offset: 0)
        for (index, point) in points.enumerated().dropFirst() {
            try SynthesizedTouch.move(path, to: point.applying(screenToPortrait), at: Double(index) * interval)
        }
        try SynthesizedTouch.lift(path, at: Double(points.count) * interval)
        try SynthesizedTouch.synthesize([path], named: "one-finger stroke")
    }

    /// **How much of a patch of bare paper the Select tool's exterior hatch covers**, as a fraction of
    /// the pixels read: about a seventh where the diagonal stripes are drawn and none where they are
    /// not. `x` and `y` are paper fractions. Keep the patch off ink, and a dozen points inside any
    /// outline, where the ants and their blue shadow are drawn.
    func hatchedFraction(_ probe: (Double, Double) -> RGBA, canvas: XCUIElement, paper: CGRect,
                         x: ClosedRange<Double>, y: ClosedRange<Double>) -> Double {
        let frame = canvas.frame
        let stepX = 0.7 / Double(frame.width), stepY = 0.7 / Double(frame.height)
        let left = paper.minX + paper.width * x.lowerBound, right = paper.minX + paper.width * x.upperBound
        let top = paper.minY + paper.height * y.lowerBound, bottom = paper.minY + paper.height * y.upperBound
        var read = 0, hatched = 0
        var py = top
        while py <= bottom {
            var px = left
            while px <= right {
                let pixel = probe(px, py)
                if min(pixel.r, pixel.g, pixel.b) < 235 { hatched += 1 }
                read += 1
                px += stepX
            }
            py += stepY
        }
        return read == 0 ? 0 : Double(hatched) / Double(read)
    }

    /// **`hatchedFraction` once the overlay has caught up** — read every quarter second, for up to five,
    /// until `holds` accepts it, and the last reading returned either way. The overlay redraws on the
    /// pass that follows the model, so a single read taken straight after a tap is a read of the
    /// picture before it. The strip is the default just under a loop's top edge, clear of the lines
    /// the Select tests draw.
    func settledHatch(_ canvas: XCUIElement, paper: CGRect, x: ClosedRange<Double>,
                      y: ClosedRange<Double> = 0.135...0.155, until holds: (Double) -> Bool) throws -> Double {
        var fraction = 0.0
        let deadline = Date().addingTimeInterval(5)
        repeat {
            fraction = hatchedFraction(try pixelProbe(canvas), canvas: canvas, paper: paper, x: x, y: y)
            if holds(fraction) { break }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return fraction
    }

    /// What `settledHatch` reads for a strip the hatch is not over, and for one it is: about a seventh of
    /// the pixels where the diagonal stripes are drawn, none where they are not.
    func isHatchClean(_ fraction: Double) -> Bool { fraction < 0.02 }
    func isHatched(_ fraction: Double) -> Bool { fraction > 0.05 }

    /// **A freehand loop round the rectangle between two offsets of `canvas.host`, in one stroke that
    /// ends where it began** — what Freehand selection closes on lift (TODO (184)). A straight drag,
    /// which is all `dragOnCanvas` can draw, lifts away from where it landed and leaves the lasso open.
    func drawFreehandLoop(_ app: XCUIApplication, from: CGVector, to: CGVector) throws {
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "the canvas is there to draw on")
        let frame = canvas.frame
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: frame.minX + frame.width * x, y: frame.minY + frame.height * y)
        }
        let corners = [at(from.dx, from.dy), at(to.dx, from.dy), at(to.dx, to.dy), at(from.dx, to.dy), at(from.dx, from.dy)]
        var points: [CGPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for step in 0..<10 {
                let t = CGFloat(step) / 10
                points.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        points.append(corners[0])
        try fingerStroke(through: points)
    }

    /// **Closes whatever presentation is open with a touch that does nothing else** — the middle of an
    /// empty stretch of the editor's chrome (`emptyToolbarPoint`), measured from it as it is laid out.
    ///
    /// Every presentation over the canvas is an `AnchoredMenu`, and the touch that closes one goes on
    /// to do what it was aimed at (`AnchoredMenuRouter`), so a tap on a tool button would close the
    /// menu *and* switch the tool, and a tap on the canvas would draw.
    ///
    /// **Measured rather than a fixed point, because "empty" is a fact about the layout and
    /// SwiftUI hit-tests a finger with a radius.** This tapped the window's top centre until TODO
    /// (102)-(104) widened the bar's leading group, which left the Move icon's edge 20 pt from that
    /// point — inside the radius. Every "tap away" became a Move: the lift stood the effect bar down
    /// (`bottomDock`), and the tests calling this lost a swatch or a Close button a mile from the bar.
    /// The clearance assertion turns the next layout change that crowds the gap into a sentence.
    func tapAway(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        guard let gap = emptyToolbarPoint(app, file: file, line: line) else { return }
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: gap.x, dy: gap.y)).tap()
    }

    /// **A point in an empty stretch of the editor's toolbars, in window points** — where a finger can
    /// rest, or a tap can land, without pressing anything. `tapAway` taps it; a drag that wants a second
    /// finger held down somewhere harmless rests one there.
    ///
    /// **The top bar's widest gap, and where that bar has none a finger can use, a gap of the side rail's.**
    /// Upright on an 810 pt iPad the top bar is twelve 40 pt icons and the scene's name, 23 pt apart at the
    /// widest; the rail has two stretches of more than 200 pt, above the Size slider and below the
    /// eyedropper. A spot under an open menu or the keyboard is passed over — a touch there is theirs.
    func emptyToolbarPoint(_ app: XCUIApplication, file: StaticString = #filePath,
                           line: UInt = #line) -> CGPoint? {
        guard let tree = try? app.snapshot() else {
            XCTFail("emptyToolbarPoint: could not snapshot the app to find the toolbars", file: file, line: line)
            return nil
        }
        func flattened(_ node: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
            [node] + node.children.flatMap(flattened)
        }
        let nodes = flattened(tree)
        guard let anchor = nodes.first(where: { $0.identifier == "toolbar.galleryButton" })?.frame else {
            XCTFail("emptyToolbarPoint: no `toolbar.galleryButton` on screen, so there is no top toolbar", file: file, line: line)
            return nil
        }
        /// The stretches between neighbours of `frames`, which run along `axis` — widest first, each as
        /// its middle and how far that is from either neighbour.
        func gaps(between frames: [CGRect], along axis: KeyPath<CGRect, CGFloat>,
                  to end: KeyPath<CGRect, CGFloat>) -> [(middle: CGFloat, clearance: CGFloat)] {
            let sorted = frames.sorted { $0[keyPath: axis] < $1[keyPath: axis] }
            return zip(sorted, sorted.dropFirst())
                .map { (middle: ($0[keyPath: end] + $1[keyPath: axis]) / 2, clearance: ($1[keyPath: axis] - $0[keyPath: end]) / 2) }
                .sorted { $0.clearance > $1.clearance }
        }
        // Buttons and the scene's name field: the name sits in the middle of the bar, so a gap measured
        // without it would be the one it stands in.
        let bar = gaps(between: nodes.filter { ($0.elementType == .button || $0.elementType == .textField)
                           && $0.frame.midY > anchor.minY && $0.frame.midY < anchor.maxY }.map(\.frame),
                       along: \.minX, to: \.maxX)
            .map { (point: CGPoint(x: $0.middle, y: anchor.midY), clearance: $0.clearance) }
        // The rail is what stands left of the top bar.
        let railControls = nodes.filter { ($0.elementType == .button || $0.elementType == .slider)
            && $0.frame.width > 0 && $0.frame.maxX <= anchor.minX }.map(\.frame)
        let rail = gaps(between: railControls, along: \.minY, to: \.maxY)
            .map { (point: CGPoint(x: anchor.minX / 2, y: $0.middle), clearance: $0.clearance) }

        let covers = nodes.filter { $0.elementType == .keyboard || $0.identifier.hasPrefix("canvasPresentation.") }
            .map(\.frame)
        let candidates = bar.prefix(1) + rail
        if let found = candidates.first(where: { spot in
            spot.clearance >= Self.tapAwayClearance && !covers.contains { $0.contains(spot.point) }
        }) { return found.point }
        XCTFail("""
            emptyToolbarPoint: neither toolbar has an uncovered gap a finger can use — (spot, clearance) \
            \(candidates.map { "(\($0.point), \($0.clearance))" }.joined(separator: " ")), under \(covers); \
            a touch on any of them would press something
            """, file: file, line: line)
        return nil
    }

    /// **A menu `CanvasPresentationHost` draws, by the case it carries** — `layerBlendMenu`,
    /// `brushRowMenu`, … (`CanvasPresentation`'s raw values). Queried across every element type,
    /// because what XCUITest calls an accessibility container is SwiftUI's business and not something
    /// a test should be pinning. It is how a test asserts a menu is **on screen** rather than that a
    /// flag is set: a menu whose rows exist but whose card does not has been presented some other way.
    func canvasMenu(_ app: XCUIApplication, _ presentation: String) -> XCUIElement {
        app.descendants(matching: .any)["canvasPresentation.\(presentation)"].firstMatch
    }

    // MARK: - Sampling the screen while a gesture is in flight

    /// **Reads screen pixels from a background thread while the test's main thread is blocked inside a
    /// synchronous gesture** — `press(forDuration:thenDragTo:…)` or the event synthesiser.
    /// `XCUIScreen.main.screenshot()` is what makes that possible: it asks the device for its
    /// framebuffer rather than resolving any element, so it does not contend with the gesture being
    /// synthesised. Points are in screen coordinates.
    ///
    /// Each screenshot is drawn into one buffer and every point read from it, so a sample of hundreds
    /// of points — a patch over a region, to find a thin line in — costs one decode, not one per point.
    ///
    /// **Only samples that finished well before the gesture call returned are mid-gesture**: the call
    /// returns some time after the lift (MEASURED at ~0.6 s on this simulator), so a caller that holds
    /// the finger still for a few seconds at the end and keeps the samples finished two seconds before
    /// the return has samples that can only have been taken with the finger down.
    final class MidGestureSampler {
        typealias Sample = (finished: CFAbsoluteTime, pixels: [RGBA?])
        private let points: [CGPoint]
        private let interval: TimeInterval
        private let capture: ((Sample, XCUIScreenshot) -> Void)?
        private var stopped = false
        private var samples: [Sample] = []
        private let lock = NSLock()
        private let group = DispatchGroup()

        init(points: [CGPoint], interval: TimeInterval = 0.2,
             capture: ((Sample, XCUIScreenshot) -> Void)? = nil) {
            self.points = points
            self.interval = interval
            self.capture = capture
        }

        func start() {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                defer { group.leave() }
                while true {
                    lock.lock(); let done = stopped; lock.unlock()
                    if done { return }
                    let screenshot = XCUIScreen.main.screenshot()
                    let finished = CFAbsoluteTimeGetCurrent()
                    let sample = (finished, Self.pixels(in: screenshot.image, at: points))
                    lock.lock(); samples.append(sample); lock.unlock()
                    capture?(sample, screenshot)
                    Thread.sleep(forTimeInterval: interval)
                }
            }
        }

        func stop() -> [Sample] {
            lock.lock(); stopped = true; lock.unlock()
            group.wait()
            return samples
        }

        /// The newest sample taken so far — for a caller that waits on what the screen shows while the
        /// sampler keeps running, rather than for a count of reads.
        var latest: Sample? {
            lock.lock(); defer { lock.unlock() }
            return samples.last
        }

        private static func pixels(in image: UIImage, at points: [CGPoint]) -> [RGBA?] {
            guard let pixels = ScreenshotPixels(image) else { return points.map { _ in nil } }
            return points.map { pixels.pixel(at: $0) }
        }

    }

    /// Screen points along a row of the paper, `x` and `y` in paper fractions — every point and a half,
    /// dense enough that a grid's verticals cannot fall between two probes.
    func paperRow(_ canvas: XCUIElement, _ paper: CGRect, x: ClosedRange<Double>, y: Double) -> [CGPoint] {
        let frame = canvas.frame
        let width = Double(frame.width * paper.width) * (x.upperBound - x.lowerBound)
        let columns = max(2, Int(width / 1.5))
        return (0...columns).map { column in
            let px = x.lowerBound + (x.upperBound - x.lowerBound) * Double(column) / Double(columns)
            return CGPoint(x: frame.minX + frame.width * (paper.minX + paper.width * px),
                           y: frame.minY + frame.height * (paper.minY + paper.height * y))
        }
    }

    /// Five rows of `paperRow` — a patch, so a row that happens to lie along one of a grid's horizontals
    /// cannot read the line's colour end to end and pass for a grid.
    func paperPatch(_ canvas: XCUIElement, _ paper: CGRect, x: ClosedRange<Double>,
                    y: ClosedRange<Double>) -> [CGPoint] {
        stride(from: y.lowerBound, through: y.upperBound, by: (y.upperBound - y.lowerBound) / 4)
            .flatMap { paperRow(canvas, paper, x: x, y: $0) }
    }

    /// The screen read once, at `points`, now — the sampler's own read, for a moment with no gesture.
    func readScreenNow(_ points: [CGPoint]) -> [RGBA?] {
        let sampler = MidGestureSampler(points: points, interval: 0)
        sampler.start()
        Thread.sleep(forTimeInterval: 0.3)
        return sampler.stop().last?.pixels ?? []
    }

    /// **Runs `gesture` — which must hold the finger or pen still at its end, for longer than the
    /// reading it wants taken there — while the screen is read at `points`**, and returns the samples
    /// taken with the touch certainly down (`MidGestureSampler` says why two seconds before the gesture
    /// returns is the margin). Fails, naming `what`, when none finished in that window. The sample
    /// times are attached.
    func samplesDuring(_ points: [CGPoint], _ what: String, _ gesture: () -> Void) -> [MidGestureSampler.Sample] {
        let sampler = MidGestureSampler(points: points)
        sampler.start()
        gesture()
        let returned = CFAbsoluteTimeGetCurrent()
        let taken = sampler.stop()
        let trace = XCTAttachment(string: taken.map { String(format: "%+.2fs", $0.finished - returned) }
            .joined(separator: "\n"))
        trace.name = "\(what): sample times relative to the gesture returning"
        trace.lifetime = .keepAlways
        add(trace)
        let held = taken.filter { $0.finished < returned - 2.0 }
        XCTAssertFalse(held.isEmpty, "\(what): no sample finished with the touch still down (\(taken.count) taken)")
        return held
    }

    /// How far `tapAway`'s touch must land from any top-toolbar icon: a touch 20 pt off the Move
    /// icon's edge MEASURED as a Move press, so the margin is the 44 pt minimum touch target.
    private static let tapAwayClearance: CGFloat = 44
}

// MARK: - The owner's Test1 scene and what the render server is handed

/// **Test1's shape, as the owner draws on it**: 5000², five ordinary vector layers, each with a
/// distinct cel on each of six frames (`UITestSeeds.seedPlainAnimationIfRequested`, `5x6`) — layer
/// `L`'s stroke on frame `F` is the paper row `0.2 + rowStep * (L * 6 + F)`, which is how a
/// screenshot says which frame is up. Opened at his 1080×810 landscape window under the iPad 9's memo
/// budget (`-uiTestTextureBudgetBytes`; the simulator otherwise reads the Mac's memory) with
/// `LayerContentsCensus` counting what the render server is handed.
enum OwnersScene {
    static let canvasSize = CGSize(width: 5000, height: 5000)
    static let layers = 5, frames = 6
    /// 3 GB / 16, `CompositorBudget.textureBudgetBytes` on the owner's iPad 9.
    static let iPad9BudgetBytes = 201_326_592
    static let rowStep = min(0.1, 0.6 / Double(layers * frames - 1))
    static func row(layer: Int, frame: Int) -> Double { 0.2 + rowStep * Double(layer * frames + frame) }
}

/// **The real memory of the simulator's render server and of the app**, as `phys_footprint` — the
/// number jetsam kills on — sampled once a second from the Mac by `tools/sim-footprint-sampler.sh`,
/// which `tools/playcheck.sh` starts and points the test at (`TEST_RUNNER_PLAYCHECK_FOOTPRINT_CSV`). An
/// XCUITest cannot read another process's memory, but it can read the file the Mac writes. The peaks
/// are the kernel's own high-water marks, so a spike between two samples is still counted.
struct SimFootprint {
    let backboarddMiB: Double, backboarddPeakMiB: Double
    let appMiB: Double, appPeakMiB: Double

    static let environmentKey = "PLAYCHECK_FOOTPRINT_CSV"

    /// The first sample taken after this call — so it covers everything before it — or nil when there
    /// is no sampler or none arrives within `timeout`.
    static func read(timeout: TimeInterval = 10) -> SimFootprint? {
        guard let path = ProcessInfo.processInfo.environment[environmentKey] else { return nil }
        let asked = Date().timeIntervalSince1970
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let text = try? String(contentsOfFile: path, encoding: .utf8),
               let last = text.split(separator: "\n").last {
                let fields = last.split(separator: ",", omittingEmptySubsequences: false).map { Double($0) }
                if fields.count == 5, let epoch = fields[0], epoch > asked,
                   let server = fields[1], let serverPeak = fields[2], let app = fields[3], let appPeak = fields[4] {
                    return SimFootprint(backboarddMiB: server, backboarddPeakMiB: serverPeak, appMiB: app, appPeakMiB: appPeak)
                }
            }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return nil
    }
}

extension PaintUITestCase {

    /// Launches into the owner's scene (`OwnersScene`), its onion skin as a new document has it.
    /// Returns once the editor is up — not once it is baked (`waitForEveryFrameBaked`), so a caller
    /// can count what entering the document hands the render server.
    func launchOwnersScene(_ extra: [String] = [], size: CGSize = OwnersScene.canvasSize) -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments += ["-resetGallery", "-uiTestSeedPlainAnimation",
                                "-uiTestSeedAnimationShape", "\(OwnersScene.layers)x\(OwnersScene.frames)",
                                "-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes),
                                "-uiTestContentsCensus"] + extra
        XCTAssertTrue(launchIntoEditor(app, size: size, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "setup: a \(Int(size.width))×\(Int(size.height)) document in landscape")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "setup: the canvas")
        XCTAssertEqual(readFrameLabel(app)?.total, OwnersScene.frames,
                       "PREMISE: the seed laid \(OwnersScene.frames) frames down")
        return (app, canvas)
    }

    /// **Quick translucent strokes on the owner's scene, and what the ink probe saw** (TODO 14): the
    /// brush half-opaque and thin, `count` vertical strokes laid one straight after another in the
    /// paper's side margins (clear of the scene's rows, 0.15–0.85 across), with no wait between them —
    /// the owner's *"brief flickering when i lay down multiple brushstrokes"*. The app must have been
    /// launched with `-uiTestInkProbe`. Returns the probe's strokes watched and dips (a committed frame
    /// in which a lifted stroke's ink was gone, drawn twice, or spilled onto the paper past its end)
    /// after every stroke has settled, and the canvas's state for a message.
    func layQuickTranslucentStrokes(_ app: XCUIApplication, _ canvas: XCUIElement,
                                    count: Int = 6) -> (watched: Int, dips: Int, state: String) {
        openBrushEditor(app)
        let size = app.sliders["brushPanel.sizeSlider"], opacity = app.sliders["brushPanel.opacitySlider"]
        XCTAssertTrue(size.waitForExistence(timeout: 5), "setup: the brush editor's size slider")
        size.adjust(toNormalizedSliderPosition: 0.1)
        opacity.adjust(toNormalizedSliderPosition: 0.5)
        closeBrushEditor(app)
        app.buttons["toolbar.brushButton"].tap()
        let paper = paperRect(in: canvas, canvasSize: OwnersScene.canvasSize)
        let columns = [0.02, 0.06, 0.10, 0.90, 0.94, 0.98]
        for index in 0..<count {
            let x = columns[index % columns.count]
            drawLine(on: canvas, from: onHost(paper, x, 0.3), to: onHost(paper, x, 0.6))
        }
        // The probe watches each stroke for `InkContinuityProbe.settleSeconds` (3 s) after its lift.
        Thread.sleep(forTimeInterval: 5)
        let counts = readField(app, "ink:").split(separator: ",").compactMap { Int($0) }
        attachScreenshot(XCUIScreen.main, "quick-translucent-strokes")
        return (counts.first ?? 0, counts.count == 2 ? counts[1] : -1, canvas.label)
    }

    /// Waits for every frame's bake: the owner's report is a baked scene.
    func waitForEveryFrameBaked(_ app: XCUIApplication, timeout: TimeInterval = 300) {
        let baked = NSPredicate { _, _ in self.bakeBarValue(app) == "" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: baked, object: nil)], timeout: timeout),
                       .completed, "PREMISE: all \(OwnersScene.frames) frames baked; bar reads \(bakeBarValue(app)); "
                       + "budget \(readField(app, "budget:")) grantsBy \(readField(app, "grantsBy:"))")
    }

    /// `handedMiB:` — every picture's bytes the render server has been handed so far
    /// (`LayerContentsCensus`, `-uiTestContentsCensus`).
    func handedMiB(_ app: XCUIApplication) -> Int {
        let value = Int(readField(app, "handedMiB:"))
        XCTAssertNotNil(value, "PREMISE: -uiTestContentsCensus publishes handedMiB: on canvas.host")
        return value ?? Int.max
    }

    /// Which frame each visible layer's ink in the owner's scene says is on screen, read `x` of the
    /// way across the paper: one entry per layer whose rows are above the dock, `F` when exactly that
    /// frame's row is inked, `-` otherwise.
    func framesShown(_ app: XCUIApplication, _ canvas: XCUIElement, x: Double = 0.5) -> [String] {
        let paper = paperRect(in: canvas, canvasSize: OwnersScene.canvasSize)
        let visible = visiblePaperRect(app, in: canvas, canvasSize: OwnersScene.canvasSize)
        guard let pixels = ScreenshotPixels(canvas.screenshot().image) else { return [] }
        return (0..<OwnersScene.layers).compactMap { layer -> String? in
            let rows = (0..<OwnersScene.frames).map { onHost(paper, x, OwnersScene.row(layer: layer, frame: $0)) }
            guard rows.allSatisfy({ $0.dy > visible.minY && $0.dy < visible.maxY }) else { return nil }
            let inked = rows.indices.filter { isInk(pixels.pixel(normalizedX: rows[$0].dx, normalizedY: rows[$0].dy)) }
            return inked.count == 1 ? String(inked[0]) : "-"
        }
    }
}

/// The selector-level plumbing behind `twoFingerGesture`. Every object here is created through
/// `alloc`/`init…` read off the runtime and handed back `Unmanaged` so ARC makes no assumption about
/// ownership it cannot see; the few objects it leaks per gesture are a test process's to lose.
private enum SynthesizedTouch {
    /// Public XCUI gestures archive portrait events. XCUIScreen owns the actual display's logical
    /// point size; the test runner's UIScreen can describe a different-sized window. Capture that
    /// geometry once per rotated gesture, before constructing its paths.
    static func screenToPortrait() -> CGAffineTransform {
        let orientation = XCUIDevice.shared.orientation
        guard orientation.isLandscape || orientation == .portraitUpsideDown else { return .identity }
        let screen = XCUIScreen.main.screenshot().image.size
        let width = min(screen.width, screen.height), height = max(screen.width, screen.height)
        switch orientation {
        case .landscapeLeft:
            return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: width, ty: 0)
        case .landscapeRight:
            return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: height)
        case .portraitUpsideDown:
            return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        default:
            return .identity
        }
    }

    static func path(at point: CGPoint, offset: Double) throws -> AnyObject {
        let object = try allocate("XCPointerEventPath")
        let selector = NSSelectorFromString("initForTouchAtPoint:offset:")
        typealias Init = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<AnyObject>
        return unsafeBitCast(try implementation(object, selector), to: Init.self)(object, selector, point, offset)
            .takeUnretainedValue()
    }

    static func move(_ path: AnyObject, to point: CGPoint, at offset: Double) throws {
        let selector = NSSelectorFromString("moveToPoint:atOffset:")
        typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        unsafeBitCast(try implementation(path, selector), to: Move.self)(path, selector, point, offset)
    }

    static func lift(_ path: AnyObject, at offset: Double) throws {
        let selector = NSSelectorFromString("liftUpAtOffset:")
        typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
        unsafeBitCast(try implementation(path, selector), to: Lift.self)(path, selector, offset)
    }

    /// One record carrying every path, synthesised synchronously: the call returns once the last
    /// touch has lifted, so the caller reads the app's state after the whole gesture.
    static func synthesize(_ paths: [AnyObject], named name: String) throws {
        let record = try allocate("XCSynthesizedEventRecord")
        let initSelector = NSSelectorFromString("initWithName:interfaceOrientation:")
        typealias Init = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<AnyObject>
        let made = unsafeBitCast(try implementation(record, initSelector), to: Init.self)(
            record, initSelector, name as NSString, 1).takeUnretainedValue()

        let addSelector = NSSelectorFromString("addPointerEventPath:")
        typealias Add = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        let add = unsafeBitCast(try implementation(made, addSelector), to: Add.self)
        for path in paths { add(made, addSelector, path) }

        let runSelector = NSSelectorFromString("synthesizeWithError:")
        typealias Run = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<Unmanaged<NSError>?>?) -> Bool
        var error: Unmanaged<NSError>?
        guard unsafeBitCast(try implementation(made, runSelector), to: Run.self)(made, runSelector, &error) else {
            XCTFail("the event synthesiser refused the gesture: \(error?.takeUnretainedValue().localizedDescription ?? "no error given")")
            return
        }
    }

    private static func allocate(_ className: String) throws -> AnyObject {
        guard let cls = NSClassFromString(className),
              let method = class_getClassMethod(cls, NSSelectorFromString("alloc")) else {
            throw XCTSkip("\(className) is not available in this XCUIAutomation")
        }
        typealias Alloc = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>
        return unsafeBitCast(method_getImplementation(method), to: Alloc.self)(cls, NSSelectorFromString("alloc"))
            .takeUnretainedValue()
    }

    private static func implementation(_ object: AnyObject, _ selector: Selector) throws -> IMP {
        guard let cls = object_getClass(object), class_respondsToSelector(cls, selector),
              let imp = class_getMethodImplementation(cls, selector) else {
            throw XCTSkip("\(String(describing: object_getClass(object))) does not answer \(selector)")
        }
        return imp
    }
}

/// Screenshot bytes sampled in their displayed coordinate system. UIImage stores orientation
/// separately from its CGImage; one raw raster supports all readers without another bitmap.
struct ScreenshotPixels {
    typealias RGBA = (r: UInt8, g: UInt8, b: UInt8, a: UInt8)
    let width: Int
    let height: Int
    let scale: CGFloat
    private let rawWidth: Int
    private let rawHeight: Int
    private let orientation: UIImage.Orientation
    private let bytes: [UInt8]

    init?(_ image: UIImage) {
        guard let source = image.cgImage, source.width > 0, source.height > 0, image.scale > 0 else { return nil }
        let swapsAxes: Bool
        switch image.imageOrientation {
        case .up, .down, .upMirrored, .downMirrored: swapsAxes = false
        case .left, .right, .leftMirrored, .rightMirrored: swapsAxes = true
        @unknown default: return nil
        }
        var buffer = [UInt8](repeating: 0, count: source.width * source.height * 4)
        guard let context = CGContext(data: &buffer, width: source.width, height: source.height,
            bitsPerComponent: 8, bytesPerRow: source.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        rawWidth = source.width; rawHeight = source.height
        width = swapsAxes ? source.height : source.width
        height = swapsAxes ? source.width : source.height
        scale = image.scale; orientation = image.imageOrientation; bytes = buffer
    }

    /// Element-relative callers retain their established edge clamping.
    func pixel(normalizedX: Double, normalizedY: Double) -> RGBA {
        read(column: min(max(Int(normalizedX * Double(width)), 0), width - 1),
             row: min(max(Int(normalizedY * Double(height)), 0), height - 1))
    }

    /// Whole-screen samples are already in screen points; off-screen probes remain absent.
    func pixel(at point: CGPoint) -> RGBA? {
        let column = Int(point.x * scale), row = Int(point.y * scale)
        guard column >= 0, row >= 0, column < width, row < height else { return nil }
        return read(column: column, row: row)
    }

    /// Display-oriented integer coordinates for scanning one captured screenshot.
    func read(column x: Int, row y: Int) -> RGBA {
        let raw: (x: Int, y: Int)
        switch orientation {
        case .up: raw = (x, y)
        case .down: raw = (rawWidth - 1 - x, rawHeight - 1 - y)
        case .left: raw = (rawWidth - 1 - y, x)
        case .right: raw = (y, rawHeight - 1 - x)
        case .upMirrored: raw = (rawWidth - 1 - x, y)
        case .downMirrored: raw = (x, rawHeight - 1 - y)
        case .leftMirrored: raw = (y, x)
        case .rightMirrored: raw = (rawWidth - 1 - y, rawHeight - 1 - x)
        @unknown default: preconditionFailure("Orientation was validated at capture")
        }
        let offset = (raw.y * rawWidth + raw.x) * 4
        return (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
    }
}

extension UIImage {
    /// **The screenshot's pixels the way the screen shows them.** A screenshot taken with the device in
    /// landscape is stored unrotated and carries the turn in `imageOrientation`, so a reader that takes
    /// `cgImage` raw (and `canvas.frame`'s portrait-shaped scale) reads the picture sideways — a probe at
    /// host fraction (x, y) lands on another pixel. Read through `ScreenshotPixels` where a point is wanted;
    /// where a whole bitmap is wanted, this is the raw bitmap turned upright. Same object when already up.
    var uprightCGImage: CGImage? {
        guard let raw = cgImage else { return nil }
        if imageOrientation == .up { return raw }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }
}
