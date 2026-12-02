import XCTest
import UIKit

/// **On a nearly full iPad, what the artist does is still done, whole, and nothing is said** (TODO.md
/// queue (13), owner, Dec 2: *"Why would I ever want to be denied an action i made? … The memory manager
/// should automatically manage ALL of this. The fact that its giving errors at all is a failure."*).
///
/// A warp, a posed picture, a Move's piece: each asks `MemoryBudget` for its working memory in the
/// class of the job asking. An answer (R1 — the result of what the artist just did) is never refused:
/// the budget makes room and grants it (`MemoryBudget.makeRoomLocked`). Background work (R3) on the same
/// nearly full device is refused and asked again later, holding nothing. Neither raises a notice.
///
/// The seam is `MemoryBudget.shared.availableOverrideBytes` (the device valve's reading, imposed): on
/// the simulator the real reading is 0 and the valve is inert.
final class NearlyFullDeviceLogicTests: XCTestCase {

    override func tearDown() {
        MemoryBudget.shared.availableOverrideBytes = nil
        super.tearDown()
    }

    private func solid(_ side: Int) -> CGImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: PixelOps.transparentFormat())
            .image { context in
                UIColor.red.setFill()
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            }.cgImage!
    }

    @MainActor
    private func settle(_ seconds: TimeInterval = 0.2) {
        let settled = expectation(description: "anything owed to main has landed")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { settled.fulfill() }
        wait(for: [settled], timeout: seconds + 5)
    }

    private func plan(side: Int) throws -> ImageWarp.RasterPlan {
        try XCTUnwrap(ImageWarp.RasterPlan(sourceSize: CGSize(width: side, height: side),
            destination: CGRect(x: 0, y: 0, width: side, height: side),
            inverseTexelMap: Homography(CGAffineTransform.identity)))
    }

    /// A warp the artist asked for, with one byte left on the device, is made — and every pixel of it.
    @MainActor
    func testAWarpTheArtistAskedForIsMadeOnANearlyFullDevice() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        let image = solid(64)
        let plan = try plan(side: 64)
        MemoryBudget.shared.availableOverrideBytes = 1

        manager.notice = nil
        let warped = try XCTUnwrap(ImageWarp.rasterImage(plan: plan, source: { image.cropping(to: $0) }),
                                   "the warp is made")
        XCTAssertEqual(warped.width, 64)
        XCTAssertEqual(warped.height, 64)
        settle()
        XCTAssertNil(manager.notice, "and nothing is said — got \(manager.notice?.code ?? "nothing")")
        withExtendedLifetime(manager) {}
    }

    /// The control: the same warp as background work waits — refused now, holding nothing — and says
    /// nothing either. Without it the first test would pass against a budget that refused no one.
    @MainActor
    func testTheSameWarpAsBackgroundWorkWaitsAndSaysNothing() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        let image = solid(64)
        let plan = try plan(side: 64)
        MemoryBudget.shared.availableOverrideBytes = 1
        let held = MemoryBudget.shared.heldBytes

        manager.notice = nil
        let warped = JobClass.$outsideAJob.withValue(.later) {
            ImageWarp.rasterImage(plan: plan, source: { image.cropping(to: $0) })
        }
        XCTAssertNil(warped, "background work is refused on a nearly full device")
        XCTAssertEqual(MemoryBudget.shared.heldBytes, held, "and holds nothing")
        settle()
        XCTAssertNil(manager.notice, "and nothing is said — got \(manager.notice?.code ?? "nothing")")
        withExtendedLifetime(manager) {}
    }

    /// End to end: the shown picture a lasso Move needs from a posed cel (`PixelOps.rasterize(cel:pose:)`)
    /// is made on a nearly full device, the undo history is whole, and nothing is said.
    @MainActor
    func testAPosedCelPictureForAMoveIsMadeOnANearlyFullDevice() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        CanvasFixture.setBakedContent(manager, layerIndex: 0,
            CanvasFixture.solidImage(.red, rect: CGRect(origin: .zero, size: CanvasFixture.canvasSize)))
        let cel = manager.layers[0].cels[0]
        let size = CanvasFixture.canvasSize
        let pose = PoseMap(CGAffineTransform(translationX: 7, y: 3).rotated(by: 0.2))
        MemoryBudget.shared.availableOverrideBytes = 1
        let undoBefore = manager.history.undoStack.count

        manager.notice = nil
        XCTAssertNotNil(PixelOps.rasterize(cel: cel, canvasSize: size, memoize: false, pose: pose),
                        "the posed picture is made")
        settle()
        XCTAssertNil(manager.notice, "got \(manager.notice?.code ?? "nothing")")
        XCTAssertEqual(manager.history.undoStack.count, undoBefore, "and no undo step was let go for it")
        withExtendedLifetime(manager) {}
    }

    // MARK: - A recording on every error notice

    /// The trigger of every flight recording on disk, by file name.
    private func flightTriggers() -> [String: String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: ActionRecorder.directory,
                                                                  includingPropertiesForKeys: nil)) ?? []
        var triggers: [String: String] = [:]
        for url in files where url.lastPathComponent.hasPrefix("flight-") {
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let header = text.split(separator: "\n").first,
                  let range = header.range(of: "\"trigger\":\"") else { continue }
            triggers[url.lastPathComponent] = String(header[range.upperBound...].prefix { $0 != "\"" })
        }
        return triggers
    }

    /// **Every error notice saves the last 90 seconds** (owner, Dec 2: a recording every time any error
    /// notice appears), named for it in the file's trigger, one file for a burst; a notice that reports
    /// what an action did saves nothing.
    @MainActor
    func testAnErrorNoticeSavesAFlightRecordingNamedForItAndOthersDoNot() {
        let manager = CanvasFixture.manager(layerCount: 1)
        let before = flightTriggers()
        manager.raise(.historyUndo(.shakeSeed))
        settle(1.5)
        XCTAssertEqual(flightTriggers().count, before.count, "an undo's report saves nothing")
        manager.raise(.saveFailed)
        manager.raise(.drawingSourceUnavailable)
        settle(2.0)
        let new = flightTriggers().filter { before[$0.key] == nil }.map(\.value)
        XCTAssertEqual(new, ["notice:saveFailed,drawingSourceUnavailable"],
                       "one recording for the two error notices, naming both")
        for name in flightTriggers().keys where before[name] == nil {
            try? FileManager.default.removeItem(at: ActionRecorder.directory.appendingPathComponent(name))
        }
        withExtendedLifetime(manager) {}
    }
}
