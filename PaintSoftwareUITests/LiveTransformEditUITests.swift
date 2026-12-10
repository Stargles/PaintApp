import XCTest

/// **A transform being dragged is drawn under the finger, from a cold start** — TODO (125), (136)
/// and (140), through each of the three ways an artist reaches one: a transformation layer's Move
/// box, a folder's Move, and a pose node in the graph editor.
///
/// **The drag is synchronous, so nothing can be looked at during it** (CLAUDE.md: an expectation
/// built before an XCUITest drag cannot fire while it runs). What the canvas did *during* the drag is
/// therefore read off a count it publishes — `moves:` on `canvas.host`, one per update the picture
/// followed — and what it shows *after* is read off the pixels while the result's bake is still
/// compositing (`-uiTestSlowBakeMillis`), so the picture on screen is the live one and not the bake.
final class LiveTransformEditUITests: PaintUITestCase {

    /// Long enough that every probe below lands before the result's bake does.
    private static let bakeDelay: TimeInterval = 4

    private let upperMoveInkRow = 0.25
    private let lowerMoveInkRow = 0.39

    private func selectMoveInkBrush(_ app: XCUIApplication) {
        openBrushLibrary(app)
        tapWhenHittable(app.buttons["brushPanel.group.Basics"], "The Basics brush group")
        let brush = app.buttons["brushPanel.brush.Opaque Round"]
        tapWhenHittable(brush, "The Opaque Round brush")
        XCTAssertTrue(brush.isSelected)
        app.buttons["toolbar.brushButton"].tap()
        XCTAssertTrue(app.scrollViews["brushPanel.groupList"].waitForNonExistence(timeout: 5))
    }

    /// The turned ends put the horizontal run inside the Folder Move box's outline.
    private func drawMoveInk(_ canvas: XCUIElement, paper: CGRect, row: Double) throws {
        let host = canvas.frame
        let points = [onHost(paper, 0.20, row - 0.035)]
            + (0...12).map { onHost(paper, 0.20 + 0.10 * Double($0) / 12, row) }
            + [onHost(paper, 0.30, row + 0.035)]
        try fingerStroke(through: points.map { logicalAppPoint(in: host, normalizedOffset: $0) },
                         interval: 0.04)
    }

    /// One window covers the original and translated spans and the rows around the ink scan.
    private func moveInkWindow(_ paper: CGRect, row: Double) -> CGRect {
        let topLeft = onHost(paper, 0.21, row - 0.015)
        return CGRect(x: topLeft.dx, y: topLeft.dy, width: 0.28 * paper.width, height: 0.03 * paper.height)
    }

    private func moves(_ app: XCUIApplication) -> Int {
        Int(readField(app, "moves:")) ?? -1
    }

    /// SwiftUI passes that have reached the canvas — `passes:`, one per `updateUIView`.
    private func passes(_ app: XCUIApplication) -> Int {
        Int(readField(app, "passes:")) ?? -1
    }

    /// How many pixels are ink in exactly one of two same-sized screenshots of the canvas — the mark
    /// moving shows up twice, where it left and where it went; the same picture is zero. `above` is a
    /// host fraction to count rows above only — the dock's top, so the timeline's own chrome (a node's
    /// ring, the bake bar) is not read as the picture.
    private func darkPixelsThatMoved(_ a: CGImage, _ b: CGImage, above: Double = 1) throws -> Int {
        func bytes(_ image: CGImage) throws -> [UInt8] {
            var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try XCTUnwrap(CGContext(data: &buffer, width: image.width, height: image.height,
                                                  bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return buffer
        }
        XCTAssertEqual(a.width, b.width, "PREMISE: one layout, two pictures")
        let x = try bytes(a), y = try bytes(b)
        var count = 0
        let end = min(x.count, y.count, a.width * 4 * Int(Double(a.height) * above))
        for pixel in stride(from: 0, to: end, by: 4) where (x[pixel] < 100) != (y[pixel] < 100) {
            count += 1
        }
        return count
    }

    // MARK: - (125) A transformation layer's Move

    /// **Cold start**: a mark, a transformation layer from the + menu, its Move row, and a drag. The
    /// canvas keeps the compositor under the box — it used to leave it for the flat row and
    /// re-rasterize every posed drawing per tick — re-poses the bands on every update, and shows the
    /// mark where the box put it while the bake of the result is still compositing.
    ///
    /// **And it does so without a SwiftUI pass per update** — TODO (164): the box holds its pose off the
    /// document until the lift (`CanvasManager.livePose`, the graph node's mechanism), so `passes:`
    /// stands still but for the touch-down and the lift, where it used to rise by one for every update.
    /// The lift is one undo step: one press of Undo puts the mark back where the drag found it.
    func testATransformLayersMoveIsDrawnUnderTheFingerOnEveryUpdate() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSlowBakeMillis", "\(Int(Self.bakeDelay * 1000))"]
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        let inkRow = upperMoveInkRow
        selectMoveInkBrush(app)
        try drawMoveInk(canvas, paper: paper, row: inkRow)
        openLayerPanel(app)
        addTransformLayerFromAddMenu(app)
        let row = app.staticTexts["layerPanel.row.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the transform layer's row is on the rail")
        row.tap()
        let moveRow = app.buttons["layerOptions.transformMove"]
        XCTAssertTrue(moveRow.waitForExistence(timeout: 5), "a transform layer's options carry its Move row")
        moveRow.tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move raised the box")

        let lifted = paperRect(in: canvas)
        let window = moveInkWindow(lifted, row: inkRow)
        XCTAssertTrue(visiblePaperRect(app, in: canvas).contains(window), "Both ink positions are above the Move dock")
        attachScreenshot(XCUIScreen.main, "transform-layer-before-the-drag")
        let before = moves(app)
        let passesBefore = passes(app)
        dragAcross(canvas, from: onHost(lifted, 0.5, inkRow), paperDX: 0.2, paper: lifted)
        let followed = moves(app) - before
        let raised = passes(app) - passesBefore
        let state = sandwichState(app)
        let probe = try inkProbe(canvas)
        attachScreenshot(XCUIScreen.main, "after-the-drag-before-its-bake")
        XCTContext.runActivity(named: "the picture followed \(followed) updates over \(raised) passes; "
                               + "canvas \(state)") { _ in }
        XCTAssertGreaterThan(followed, 10, "the picture should have followed the finger through the "
                             + "drag, update by update, not once at the end")
        XCTAssertLessThanOrEqual(raised, 4, "the drag raised \(raised) SwiftUI passes for \(followed) updates — "
                                 + "a tick that publishes the document is a pass over the whole editor; only "
                                 + "the touch-down and the lift may raise one")
        XCTAssertTrue(["moving", "live"].contains(state),
                      "the drag's own bands, or the pair minted for its result — the bake was held "
                      + "for \(Self.bakeDelay) s and cannot be what is on screen (canvas: \(state))")
        XCTAssertGreaterThan(inkColumnCount(probe, lifted, row: inkRow, span: 0.41...0.49), 50,
                             "the mark is drawn where the box carried it, before any bake of it")
        XCTAssertEqual(inkColumnCount(probe, lifted, row: inkRow, span: 0.21...0.29), 0,
                       "…and is gone from where it was")

        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 40, "the result's bake lands"))
        let settled = try settledProbe(canvas, window: window)
        XCTAssertGreaterThan(inkColumnCount(settled, lifted, row: inkRow, span: 0.41...0.49), 50,
                             "and the bake agrees with what the drag showed")

        app.buttons["sideToolbar.undoButton"].tap()
        // Read off the pixels until they settle back, since the canvas shows the undone drag through
        // its live pair and then its bake, and a state read could catch the last bake before either.
        var back = 0
        let deadline = Date().addingTimeInterval(40)
        while Date() < deadline, back <= 50 {
            back = inkColumnCount(try inkProbe(canvas), lifted, row: inkRow, span: 0.21...0.29)
            if back <= 50 { Thread.sleep(forTimeInterval: 0.5) }
        }
        attachScreenshot(XCUIScreen.main, "transform-layer-after-one-undo")
        XCTAssertGreaterThan(back, 50, "one press of Undo puts the mark back where the drag found it")
        XCTAssertEqual(inkColumnCount(try inkProbe(canvas), lifted, row: inkRow, span: 0.41...0.49), 0,
                       "…the whole drag, not part of it")
        XCTAssertTrue(app.buttons["moveBar.doneButton"].exists, "…with the box still up")
    }

    // MARK: - (136) A folder's Move

    /// **Cold start**: ink in two layers, both dragged into a new folder, the folder's Move row, a
    /// drag. A folder's Move draws its lifted ink as a picture under a Core Animation transform; the
    /// count says it followed every update, and the ink of both layers lands where the box went.
    func testAFoldersMoveIsDrawnUnderTheFingerOnEveryUpdate() throws {
        let app = XCUIApplication()
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        selectMoveInkBrush(app)
        try drawMoveInk(canvas, paper: paper, row: upperMoveInkRow)
        openLayerPanel(app)
        addVectorLayerFromOpenPanel(app)
        closeLayerRail(app)
        try drawMoveInk(canvas, paper: paper, row: lowerMoveInkRow)
        openLayerPanel(app)
        addFolderFromAddMenu(app)
        XCTAssertTrue(app.staticTexts["layerPanel.folder.Folder 1"].waitForExistence(timeout: 5))
        dragRow(layerCell(app, layerIndex: 1), onto: folderCell(app, named: "Folder 1"), dropDY: 0.5)
        dragRow(layerCell(app, layerIndex: 0), onto: folderCell(app, named: "Folder 1"), dropDY: 0.5)
        XCTAssertEqual(rowFolder(app, layerIndex: 0), "Folder 1", "PREMISE: the lower layer is in the folder")
        XCTAssertEqual(rowFolder(app, layerIndex: 1), "Folder 1", "PREMISE: the upper layer is in the folder")
        XCTAssertTrue(tapWhenHittable(app.buttons["layerPanel.folder.Folder 1.options"], "the folder's options"))
        let moveRow = app.buttons["layerOptions.folderMove"]
        XCTAssertTrue(moveRow.waitForExistence(timeout: 5))
        moveRow.tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5), "Move raised the box")

        let lifted = paperRect(in: canvas)
        let rows = [upperMoveInkRow, lowerMoveInkRow]
        let visible = visiblePaperRect(app, in: canvas)
        for row in rows {
            XCTAssertTrue(visible.contains(moveInkWindow(lifted, row: row)),
                          "Both ink positions on row \(row) are above the Move dock")
        }
        let box = try XCTUnwrap(settledMoveBox(app), "The folder Move box surrounds both marks")
        attachScreenshot(XCUIScreen.main, "folder-before-the-drag")
        let before = moves(app)
        dragAcross(canvas, from: CGVector(dx: box.midX, dy: box.midY), paperDX: 0.2, paper: lifted)
        let followed = moves(app) - before
        let probe = try inkProbe(canvas)
        attachScreenshot(XCUIScreen.main, "after-the-folder-drag")
        XCTContext.runActivity(named: "the picture followed \(followed) updates") { _ in }
        XCTAssertGreaterThan(followed, 10, "the folder's ink should have followed the finger, update by update")
        for row in rows {
            XCTAssertGreaterThan(inkColumnCount(probe, lifted, row: row, span: 0.41...0.49), 50,
                                 "the mark at \(row) went with the box — both layers are in the folder")
            XCTAssertEqual(inkColumnCount(probe, lifted, row: row, span: 0.21...0.29), 0,
                           "…and left where it was")
        }
    }

    // MARK: - (140) A pose node in the graph editor

    /// **Cold start** — `GraphEditorGestureUITests`' own road to a pose channel: a mark, a
    /// transformation layer, keyframe marks at 0 and 6, one Move at 6, the graph editor with only
    /// Rotation drawn. Dragging the node at the frame the playhead is on re-poses the bands on every
    /// update and turns the mark on screen before the bake of the result lands.
    ///
    /// **And it does so without a SwiftUI pass per update** — TODO (154), *"the graph editor adjusting
    /// move nodes is still very laggy"*. The drag holds its pose off the document until the lift
    /// (`CanvasManager.livePose`), so the canvas follows on `moves:` while `passes:` stands still but
    /// for the touch-down and the lift; it used to rise by one for every update. The lift is one
    /// undo step: one press of Undo puts the mark back where the drag found it.
    func testAGraphEditorPoseNodeDragIsDrawnUnderTheFingerOnEveryUpdate() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSlowBakeMillis", "\(Int(Self.bakeDelay * 1000))"]
        XCTAssertTrue(launchIntoEditor(app))
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let paper = paperRect(in: canvas)
        dragOnCanvas(app, from: onHost(paper, 0.55, 0.3), to: onHost(paper, 0.85, 0.3))
        openLayerPanel(app)
        addTransformLayerFromAddMenu(app)
        app.buttons["toolbar.layersButton"].tap()
        let block = app.otherElements["timeline.cel.1.0"]
        XCTAssertTrue(block.waitForExistence(timeout: 5), "the transformation layer has a track")
        let cel = try XCTUnwrap(readCel(app, layerIndex: 1, celIndex: 0))
        func mark(_ frame: Int) {
            let slot = block.coordinate(withNormalizedOffset:
                CGVector(dx: (Double(frame) + 0.5) / Double(cel.length), dy: 0.5))
            let add = app.buttons["timeline.menu.Add Keys"]
            slot.tap()
            if !add.waitForExistence(timeout: 2) {
                slot.tap()
                XCTAssertTrue(add.waitForExistence(timeout: 5), "no Add Keys on frame \(frame)'s menu")
            }
            add.tap()
        }
        mark(0)
        mark(6)
        openLayerPanel(app)
        app.staticTexts["layerPanel.row.1"].tap()
        let moveRow = app.buttons["layerOptions.transformMove"]
        XCTAssertTrue(moveRow.waitForExistence(timeout: 5))
        moveRow.tap()
        XCTAssertTrue(app.buttons["moveBar.doneButton"].waitForExistence(timeout: 5))
        app.buttons["moveBar.rotate45LeftButton"].tap()
        app.buttons["moveBar.doneButton"].tap()
        if app.buttons["layerPanel.addButton"].exists { app.buttons["toolbar.layersButton"].tap() }
        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        // TODO (139): a turn about the box's centre keys Rotation alone, so it is the one row drawn.
        XCTAssertEqual(band.value as? String, "containerPose.rotation:0,6", "PREMISE: one pose row, keyed at 0 and 6")
        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 40, "Setup: the Move's bake lands"))
        let turned = try XCTUnwrap(canvas.screenshot().image.uprightCGImage)

        let range = TimelineGraphBand.anchoredRange(
            reference: 0, minimumSpan: PoseComponents.Component.rotation.minimumAxisSpan, keyValues: [0, -45])
        let node = band.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: TimelineGraphBand.x(ofFrame: 6, pixelsPerFrame: TimelineKeyMarkers.basePixelsPerFrame),
            dy: TimelineGraphBand.y(ofValue: -45, in: range, bandHeight: band.frame.height)))
        let before = moves(app)
        let passesBefore = passes(app)
        node.press(forDuration: 0.6, thenDragTo: node.withOffset(CGVector(dx: 0, dy: -30)),
                   withVelocity: XCUIGestureVelocity(40), thenHoldForDuration: 0.3)
        let followed = moves(app) - before
        let raised = passes(app) - passesBefore
        let state = sandwichState(app)
        let after = try XCTUnwrap(canvas.screenshot().image.uprightCGImage)
        attachScreenshot(canvas, "after-the-node-drag-before-its-bake")
        XCTContext.runActivity(named: "the picture followed \(followed) updates over \(raised) passes; "
                               + "canvas \(state)") { _ in }
        XCTAssertGreaterThan(followed, 10, "the picture should have followed the node, update by update")
        XCTAssertLessThanOrEqual(raised, 4, "the drag raised \(raised) SwiftUI passes for \(followed) updates — "
                                 + "a tick that publishes the document is a pass over the whole editor; only "
                                 + "the touch-down and the lift may raise one")
        XCTAssertTrue(["moving", "live"].contains(state),
                      "the drag's own bands, or the pair minted for its result — not the held bake (\(state))")
        let changed = try darkPixelsThatMoved(turned, after)
        XCTAssertGreaterThan(changed, 200, "the mark turned on screen with the node, before the bake of the "
                             + "turn — \(changed) pixels of ink differ between the two screenshots")

        XCTAssertTrue(waitForSandwichState(app, "rest", timeout: 40, "the drag's bake lands"))
        let picture = dockTop(app, canvas)
        let landed = try XCTUnwrap(canvas.screenshot().image.uprightCGImage)
        XCTAssertGreaterThan(try darkPixelsThatMoved(turned, landed, above: picture), 200,
                             "the lift wrote the turn the drag showed — the bake carries it")
        app.buttons["sideToolbar.undoButton"].tap()
        // Read off the pixels until they settle back, since the canvas shows the undone turn through
        // its live pair and then its bake, and a state read could catch the last bake before either.
        var left = Int.max
        let deadline = Date().addingTimeInterval(40)
        while Date() < deadline, left >= 40 {
            left = try darkPixelsThatMoved(turned, try XCTUnwrap(canvas.screenshot().image.uprightCGImage),
                                           above: picture)
            if left >= 40 { Thread.sleep(forTimeInterval: 0.5) }
        }
        attachScreenshot(canvas, "after-one-undo")
        XCTAssertLessThan(left, 40, "one press of Undo puts the whole drag back — \(left) pixels of ink still "
                          + "differ from the picture before it")
    }

    func testACelPoseNodeMovesOnlyInkWhileTheFingerIsDown() throws {
        try driveMixedCelPoseDrag()
    }

    func testACelPoseNodePublishesOneStripedPreviewWhenTheSplitExceedsBudget() throws {
        let pictureBytes = 256 * 256 * 4
        try driveMixedCelPoseDrag(textureBudget: pictureBytes * 4)
    }

    private func driveMixedCelPoseDrag(textureBudget: Int? = nil) throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedEraserBacking", "-uiTestSlowBakeMillis",
                                "\(Int(Self.bakeDelay * 1000))"]
        if let textureBudget { app.launchArguments += ["-uiTestTextureBudgetBytes", String(textureBudget)] }
        let size = CGSize(width: 256, height: 256)
        XCTAssertTrue(launchIntoEditor(app, size: size, orientationBeforeCreatingCanvas: .landscapeLeft))
        app.buttons["timeline.graphEditorButton"].tap()
        let band = app.otherElements["timeline.graphBand"]
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        let channel = PoseChannelID.cel(.cel).parameterID(.x)
        XCTAssertEqual(band.value as? String, "\(channel)~0", "the seeded cel's X node is the only curve")
        let canvas = app.otherElements["canvas.host"]
        let paper = paperRect(in: canvas, canvasSize: size)
        let redRow = 56.0 / size.height
        let inkRow = 80.0 / size.height
        assertAboveTheDock(app, canvas, dy: onHost(paper, 0, inkRow).dy, "The mixed cel's ink")
        let canvasFrame = canvas.frame
        func point(x: Double, y: Double) -> CGPoint {
            logicalAppPoint(in: canvasFrame, normalizedOffset: onHost(paper, x / size.width, y))
        }
        let points = [point(x: 104, y: redRow), point(x: 72, y: inkRow), point(x: 204, y: inkRow),
                      point(x: 128, y: redRow)]
        func marks(_ pixels: [RGBA?]) -> [Bool] {
            guard pixels.count == points.count else { return [] }
            return [isRed(pixels[0]), isInk(pixels[1]), isInk(pixels[2]), isRed(pixels[3])]
        }
        let settled = [true, false, true, false]
        let expectedHeld = textureBudget == nil ? settled : [false, false, true, true]
        waitForSandwichState(app, "rest")
        XCTAssertEqual(marks(readScreenNow(points)), [true, true, false, false], "red backing and original black ink")
        attachScreenshot(app, "mixed-cel-before-graph-drag")
        let rebuildsBefore = try XCTUnwrap(Int(readField(app, "rebuilds:")))

        let rest = Double(size.width / 2)
        let initial = rest + 32
        let axis = TimelineGraphBand.anchoredRange(reference: rest,
            minimumSpan: PoseComponents.Component.x.minimumAxisSpan, keyValues: [initial])
        let bandHeight = band.frame.height
        func y(_ value: Double) -> CGFloat {
            TimelineGraphBand.y(ofValue: value, in: axis, bandHeight: bandHeight)
        }
        let node = band.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: TimelineGraphBand.x(ofFrame: 0, pixelsPerFrame: TimelineKeyMarkers.basePixelsPerFrame),
            dy: y(initial)))
        let destination = node.withOffset(CGVector(dx: 0, dy: y(initial + 24) - y(initial)))
        var firstMoved: (time: CFAbsoluteTime, screenshot: XCUIScreenshot)?
        let sampler = MidGestureSampler(points: points) { sample, screenshot in
            if firstMoved == nil, marks(sample.pixels) == expectedHeld {
                firstMoved = (sample.finished, screenshot)
            }
        }
        sampler.start()
        node.press(forDuration: 0.6, thenDragTo: destination,
                   withVelocity: XCUIGestureVelocity(40), thenHoldForDuration: 4)
        let returned = CFAbsoluteTimeGetCurrent()
        let held = sampler.stop().filter { $0.finished < returned - 2 }.map { marks($0.pixels) }
        XCTAssertTrue(held.contains(expectedHeld), "the held picture reached the new ink position: \(held)")
        if textureBudget == nil {
            XCTAssertTrue(held.allSatisfy { $0.first == true },
                          "the red backing must stay through every held sample: \(held)")
        }
        let witness = try XCTUnwrap(firstMoved, "capture both tiers at the new ink position")
        XCTAssertLessThan(witness.time, returned - 2, "capture the picture while the finger is still down")
        let attachment = XCTAttachment(screenshot: witness.screenshot)
        attachment.name = "mixed-cel-held-graph-drag"
        attachment.lifetime = .keepAlways
        add(attachment)
        waitForSandwichState(app, "rest")
        if textureBudget != nil {
            // Read at rest, once the lift's pass has run: the halves mirror the host pair at rest
            // (SCHEDULER_DESIGN.md §6 S5), so the new pose re-warms that pair once after the lift.
            // A stationary hold that re-minted the bands would make it three.
            let rebuildsAfter = try XCTUnwrap(Int(readField(app, "rebuilds:")))
            XCTAssertEqual(rebuildsAfter - rebuildsBefore, 2,
                           "the complete striped fallback lands in one rebuild, even during the stationary hold, "
                           + "and the pair at rest is re-cut once for the new pose")
        }
        XCTAssertEqual(marks(readScreenNow(points)), settled, "only black ink has moved after lift")
        attachScreenshot(app, "mixed-cel-settled-graph-result")
    }
}
