import XCTest
import UIKit

/// SCHEDULER.md rules 1, 2 and 4 for the live vector eraser: the move path admits a display list and
/// returns; the window's picture is drawn on a background queue, latest wins, and only lift settles.
@MainActor
final class EraserOffMainLogicTests: XCTestCase {

    override func tearDown() {
        StrokeScratch.renderObserver = nil
        super.tearDown()
    }

    private func fixture() -> (StrokeScratch, VectorCanvas, VectorStroke) {
        let size = CGSize(width: 256, height: 256)
        let samples = StrokeSamples([VectorSample(x: 20, y: 128, pressure: 1),
                                     VectorSample(x: 230, y: 128, pressure: 1)], channels: .pressureOnly)
        let paint = VectorStroke(brush: TestBrushes.hardRound,
            color: CodableColor(red: 0.1, green: 0.3, blue: 0.95, alpha: 1), size: 16, opacity: 1,
            samples: samples, seed: 3)
        let canvas = VectorCanvas(size: size, elements: [.stroke(paint)])
        let ink = CelContentPicture.Ink.ordinary(source: canvas.freezeDisplay(referenceIDs: []),
                                                 elements: canvas.elements, rewriting: [])
        let scratch = StrokeScratch(canvasSize: size, role: .replacing(.fullResolution),
            celContent: StrokeScratch.CelContent(backing: nil, ink: ink, placement: .identity))
        return (scratch, canvas, paint)
    }

    func testMovePathNeverRendersOnMainAndLatestWins() {
        let (scratch, canvas, _) = fixture()
        var onMain = 0, total = 0
        StrokeScratch.renderObserver = { main in total += 1; if main { onMain += 1 } }
        let landed = expectation(description: "a render landed")
        landed.assertForOverFulfill = false
        scratch.onRenderLanded = { landed.fulfill() }

        for i in 0..<12 {
            let damage = CGRect(x: 20 + CGFloat(i) * 6, y: 100, width: 30, height: 60)
            XCTAssertTrue(scratch.replaceVectorDisplay(elements: canvas.elements, rewriting: [], damage: damage, revision: i))
        }
        XCTAssertEqual(onMain, 0, "the eraser's move path rendered a cel on the main thread")
        XCTAssertTrue(scratch.hasPendingRender, "a move must return before its picture exists")
        wait(for: [landed], timeout: 10)
        XCTAssertEqual(onMain, 0, "the window's picture must be drawn off the main thread")
        XCTAssertLessThan(total, 12, "newer moves must supersede pending renders, not queue behind them")
        XCTAssertNotNil(scratch.renderedCelContent, "the finished picture is swapped in")
    }

    func testSettleAtLiftMakesTheShownPictureTheNewest() {
        let (scratch, canvas, _) = fixture()
        XCTAssertTrue(scratch.replaceVectorDisplay(elements: canvas.elements, rewriting: [],
                                                   damage: CGRect(x: 40, y: 100, width: 60, height: 60), revision: 1))
        scratch.settleCelContent()
        XCTAssertFalse(scratch.hasPendingRender, "lift must leave no step pending")
        XCTAssertNotNil(scratch.renderedCelContent)
    }

    func testHeldPictureIsReplacedInPlaceWhenTheNewestRenderLands() {
        var held = UnlandedInk()
        let footprint = CGPath(rect: CGRect(x: 0, y: 0, width: 10, height: 10), transform: nil)
        held.hold(.init(id: 7, version: 3, windowRect: CGRect(x: 0, y: 0, width: 10, height: 10),
                        replacing: footprint, contents: .image(UIImage())))
        let newer = UIImage()
        XCTAssertTrue(held.replace(id: 7, window: CGRect(x: 0, y: 0, width: 20, height: 20),
                                   footprint: footprint, image: newer))
        XCTAssertEqual(held.pictures.count, 1)
        XCTAssertEqual(held.pictures[0].version, 3, "the swap must keep the picture's version")
        XCTAssertEqual(held.pictures[0].windowRect.width, 20)
        held.retire(upTo: 3)
        XCTAssertFalse(held.replace(id: 7, window: .zero, footprint: footprint, image: newer),
                       "a retired picture must not come back")
    }

    // MARK: - Mode 1 (`.subtractive` over a vector cel)

    /// The vector Mode 1 eraser's scratch as `StrokeCanvasView.beginVectorStroke` builds it: coverage
    /// punched out of the frozen cel, drawn as a cel picture.
    private func modeOneFixture() -> StrokeScratch {
        let size = CGSize(width: 256, height: 256)
        let samples = StrokeSamples([VectorSample(x: 20, y: 128, pressure: 1),
                                     VectorSample(x: 230, y: 128, pressure: 1)], channels: .pressureOnly)
        let paint = VectorStroke(brush: TestBrushes.hardRound,
            color: CodableColor(red: 0.1, green: 0.3, blue: 0.95, alpha: 1), size: 16, opacity: 1,
            samples: samples, seed: 3)
        let canvas = VectorCanvas(size: size, elements: [.stroke(paint)])
        let ink = CelContentPicture.Ink.ordinary(source: canvas.freezeDisplay(referenceIDs: []),
                                                 elements: canvas.elements, rewriting: [])
        let backdrop = CelContentPicture(size: size, window: CGRect(origin: .zero, size: size),
                                         backing: nil, patch: nil, ink: ink)
        return StrokeScratch(canvasSize: size, role: .subtractive(backdrop: backdrop), opacity: 1,
            celContent: StrokeScratch.CelContent(backing: nil, ink: ink, placement: .identity))
    }

    /// RGBA at a canvas point of a rendered window, read upright.
    private func rgba(_ shown: CelContentPicture.RenderedWindow, at point: CGPoint) -> [UInt8] {
        let image = shown.image
        let w = Int(image.size.width * image.scale), h = Int(image.size.height * image.scale)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            let cg = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            cg.translateBy(x: 0, y: CGFloat(h)); cg.scaleBy(x: image.scale, y: -image.scale)
            UIGraphicsPushContext(cg); image.draw(at: .zero); UIGraphicsPopContext()
        }
        let x = Int((point.x - shown.window.minX) * image.scale), y = Int((point.y - shown.window.minY) * image.scale)
        let o = (y * w + x) * 4
        return Array(bytes[o..<o + 4])
    }

    /// SCHEDULER rule 2: playcheck's census caught `CelContentPicture.rendered` asked on main ×12 in
    /// one Mode 1 stroke (`StrokeScratch.renderedCelContent` ← `showOverlays` ← `moveVectorStroke`).
    /// Every refresh between dabs must return without drawing; the picture that lands is the newest
    /// coverage punched out of the cel — erased under the dabs, the line intact beside them.
    func testModeOneEraserDrawsItsCelPictureOffMainAndShowsTheNewestErase() throws {
        let scratch = modeOneFixture()
        var onMain = 0, total = 0
        StrokeScratch.renderObserver = { main in total += 1; if main { onMain += 1 } }
        let landed = expectation(description: "a render landed")
        landed.assertForOverFulfill = false
        scratch.onRenderLanded = { landed.fulfill() }
        for i in 0..<12 {
            scratch.stampCircle(at: CGPoint(x: 90 + CGFloat(i) * 2, y: 128), radius: 12, color: .black,
                                alpha: 1, hardness: 1, blendMode: .normal)
            _ = scratch.renderedCelContent          // what every refresh asks
        }
        XCTAssertEqual(onMain, 0, "a Mode 1 refresh rendered the cel picture on the main thread")
        XCTAssertTrue(scratch.hasPendingRender, "a refresh must return before its picture exists")
        // Lift's ask: nothing new, so nothing more is minted, and the newest is still the one pending.
        scratch.requestCelContentIfStale()
        let deadline = Date().addingTimeInterval(10)
        while scratch.hasPendingRender, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        wait(for: [landed], timeout: 1)
        XCTAssertFalse(scratch.hasPendingRender, "the newest coverage's picture must land")
        XCTAssertEqual(onMain, 0, "the window's picture must be drawn off the main thread")
        XCTAssertLessThan(total, 12, "newer dabs must supersede pending renders, not queue behind them")
        let shown = try XCTUnwrap(scratch.renderedCelContent)
        XCTAssertEqual(rgba(shown, at: CGPoint(x: 112, y: 128))[3], 0, "the last dab's erase is shown")
        XCTAssertEqual(rgba(shown, at: CGPoint(x: 90, y: 128))[3], 0, "the first dab's erase is shown")
        let beside = rgba(shown, at: CGPoint(x: 150, y: 128))
        XCTAssertGreaterThan(beside[3], 250, "the line beside the erase must stay in the picture")
        XCTAssertGreaterThan(beside[2], beside[0], "and stay its own blue")
        XCTAssertTrue(shown.window.contains(CGPoint(x: 150, y: 128)), "probe inside the window")
        XCTAssertEqual(onMain, 0)
    }

    /// The window grows when a dab leaves it; the last finished picture must stay answered across the
    /// growth (it carries its own window) so the un-erased base never flashes back for a render.
    func testModeOneKeepsItsLastPictureAcrossWindowGrowth() throws {
        let scratch = modeOneFixture()
        let landed = expectation(description: "first render landed")
        landed.assertForOverFulfill = false
        scratch.onRenderLanded = { landed.fulfill() }
        scratch.stampCircle(at: CGPoint(x: 60, y: 128), radius: 10, color: .black, alpha: 1, hardness: 1, blendMode: .normal)
        _ = scratch.renderedCelContent
        wait(for: [landed], timeout: 10)
        let first = try XCTUnwrap(scratch.renderedCelContent)
        scratch.stampCircle(at: CGPoint(x: 240, y: 128), radius: 10, color: .black, alpha: 1, hardness: 1, blendMode: .normal)
        XCTAssertFalse(first.window.contains(CGPoint(x: 240, y: 128)), "the second dab must grow the window")
        let during = scratch.renderedCelContent
        XCTAssertNotNil(during, "growth must not blank the shown picture while the next renders")
        XCTAssertEqual(during?.window, first.window, "the shown picture is the last finished one")
    }
}
