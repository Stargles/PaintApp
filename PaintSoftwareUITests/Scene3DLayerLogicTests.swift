import XCTest
import UIKit

/// **The 3D layer, offloaded** — FIGURE_3D.md §10 A1: the payload and its manifest, the picture's identity, the
/// picture table's renders (one a hold; exactly the triggers of §4.3), the memory ledger after a job, and the
/// figure drawn through the ordinary leaf.
@MainActor
final class Scene3DLayerLogicTests: XCTestCase {

    private let canvas = CGSize(width: 96, height: 72)

    private func document(frames: Int = 48) -> CanvasManager {
        let manager = CanvasManager()
        manager.canvasSize = canvas
        XCTAssertTrue(manager.addScene3DLayer(), "PREMISE: a 3D layer is added")
        let index = manager.currentLayerIndex
        manager.layers[index].cels[0].frameCount = frames
        return manager
    }

    private func content(_ manager: CanvasManager, atFrame frame: Int) throws -> DerivedCelContent {
        let index = try XCTUnwrap(manager.layers.firstIndex { $0.kind == .scene3D })
        return try XCTUnwrap(manager.derivedCelContent(for: manager.layers[index].cels[0], atFrame: frame),
                             "a 3D layer's cel derives its picture")
    }

    /// Renders off the main thread, as every asker does (a frame read, the bake, a thumbnail).
    private func renderOffMain(_ content: DerivedCelContent) async -> UIImage? {
        await Task.detached { content.render(.full) }.value
    }

    private func key(_ request: Scene3DRenderJob.Request) throws -> Scene3DPictures.Key {
        try XCTUnwrap(CanvasManager.scene3DKey(request))
    }

    // MARK: - The payload and the package

    /// **The manifest carries the scene, and only on a 3D layer** (§2 ruling 13): a 3D layer round-trips equal;
    /// any other layer writes no `scene3D` key, so a pre-A1 manifest decodes and re-encodes byte for byte; a
    /// `"scene3D"` kind without its scene does not decode (failed loudly, never read as empty).
    func testTheManifestCarriesTheSceneOnlyOnA3DLayerAndFailsLoudlyWithoutIt() throws {
        let scene = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 96, height: 72))
        let layer = LayerManifest(id: UUID(), name: "3D 1", opacity: 1, isVisible: true, kind: .scene3D,
                                  scene3D: scene, cels: [])
        let decoded = try JSONDecoder().decode(LayerManifest.self, from: JSONEncoder().encode(layer))
        XCTAssertEqual(decoded.kind, .scene3D)
        XCTAssertEqual(decoded.scene3D, scene, "the scene round-trips whole")

        // A manifest as the build before A1 wrote it: no `scene3D` key anywhere.
        let preA1 = #"{"id":"6B1D4B57-8E4D-4B5A-9C59-2C7E0E3A1F11","name":"Layer 1","opacity":1,"isVisible":true,"kind":"vector","blendMode":"normal","hasCustomName":false,"cels":[]}"#
        let old = try JSONDecoder().decode(LayerManifest.self, from: Data(preA1.utf8))
        XCTAssertNil(old.scene3D)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let rewritten = String(decoding: try encoder.encode(old), as: UTF8.self)
        XCTAssertFalse(rewritten.contains("scene3D"), "a layer that is not 3D writes no scene key")
        let original = try JSONSerialization.jsonObject(with: Data(preA1.utf8)) as? NSDictionary
        let again = try JSONSerialization.jsonObject(with: Data(rewritten.utf8)) as? NSDictionary
        XCTAssertEqual(original, again, "a pre-A1 layer opens and saves unchanged")

        let damaged = #"{"id":"6B1D4B57-8E4D-4B5A-9C59-2C7E0E3A1F11","name":"3D 1","opacity":1,"isVisible":true,"kind":"scene3D","cels":[]}"#
        XCTAssertThrowsError(try JSONDecoder().decode(LayerManifest.self, from: Data(damaged.utf8)),
                             "a 3D layer without its scene is damaged, not empty")
    }

    /// **A saved package reopens with the 3D layer whole** — kind, scene, block — through `ProjectStore`.
    func testAPackageRoundTripsThe3DLayer() throws {
        let manager = document()
        let before = manager.layers.first { $0.kind == .scene3D }
        let url = ProjectStore.createNewProjectURL(name: "Scene3DRoundTrip")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = expectation(description: "saved")
        ProjectStore.save(manager, to: url) { _ in saved.fulfill() }
        wait(for: [saved], timeout: 30)
        let opened = try XCTUnwrap(ProjectStore.load(from: url), "the saved document opens")
        let after = try XCTUnwrap(opened.layers.first { $0.kind == .scene3D })
        XCTAssertEqual(after.layerScene3D, before?.layerScene3D)
        XCTAssertEqual(after.cels.map(\.frameCount), before?.cels.map(\.frameCount))
        XCTAssertEqual(after.name, "3D 1")
    }

    /// **A new figure is the owner's look** (§13 Q1/Q2): the smooth body, Shaded, no toon and no outline until
    /// switched on, and each switch reaches the material the parts are drawn in.
    func testANewFigureIsSmoothAndShadedWithToonAndOutlineAsSwitches() {
        var figure = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 96, height: 72)).figures[0]
        XCTAssertEqual(Scene3DFigure.look, .smooth)
        XCTAssertEqual(figure.meshID, Mannequin.meshID(.man, .smooth))
        XCTAssertEqual(figure.material.shading, .shaded)
        XCTAssertEqual(figure.material.lineWidthPixels, 0)
        figure.toon = true
        XCTAssertEqual(figure.material.shading, .toon)
        figure.outline = true
        figure.outlineWidth = 4
        XCTAssertEqual(figure.material.lineWidthPixels, 4)
        XCTAssertFalse(Scene3DFigure.defaultPose.isEmpty, "the standing pose and relaxed hands are numbers")
    }

    // MARK: - The identity

    /// **Each input names a new picture, and nothing else does** (§2 ruling 4) — the camera, the sun, the
    /// ambient, a joint, the placement, the body, each switch, the canvas size and the resolution. A canvas of
    /// another size cannot collide (the RENDER §3.8 size-keyed trap); the frame alone changes nothing (a hold).
    func testEveryInputIsInTheIdentityAndTheFrameIsNot() throws {
        let base = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 96, height: 72))
        let request = { (scene: Scene3DLayer, frame: Int, width: Float, ppp: Float) in
            Scene3DRenderJob.Request(scene: scene, frame: frame, canvas: Engine3D.CanvasSize(width: width, height: 72),
                                     pixelsPerPoint: ppp)
        }
        let original = try key(request(base, 0, 96, 1))
        XCTAssertEqual(try key(request(base, 47, 96, 1)), original, "a hold: one picture over every frame")
        var edits: [(String, Scene3DLayer)] = []
        var s = base; s.camera.yaw += 5; edits.append(("camera", s))
        s = base; s.camera.lens = 35; edits.append(("lens", s))
        s = base; s.sun.azimuth += 10; edits.append(("sun", s))
        s = base; s.ambient.strength += 0.1; edits.append(("ambient", s))
        s = base; s.figures[0].pose["elbowL", default: .zero].bend += 20; edits.append(("a joint", s))
        s = base; s.figures[0].placement.yaw = 30; edits.append(("placement", s))
        s = base; s.figures[0].body = .woman; edits.append(("body", s))
        s = base; s.figures[0].toon = true; edits.append(("toon", s))
        s = base; s.figures[0].outline = true; edits.append(("outline", s))
        s = base; s.figures[0].outline = true; s.figures[0].outlineWidth = 6
        let outlined = base.figures[0]
        edits.append(("outline width", s))
        var keys: Set<Scene3DPictures.Key> = [original]
        for (name, scene) in edits {
            XCTAssertTrue(keys.insert(try key(request(scene, 0, 96, 1))).inserted, "\(name) names a new picture")
        }
        XCTAssertNotEqual(try key(request(base, 0, 97, 1)), original, "a canvas one point wider is another picture")
        XCTAssertNotEqual(try key(request(base, 0, 96, 0.5)), original, "the knob at 50 % is another picture")
        XCTAssertEqual(try key(request(base, 0, 96, 0.5)).width, 48, "…of the knob's size")
        XCTAssertFalse(outlined.outline, "PREMISE: the base figure has no outline")
    }

    // MARK: - Renders

    /// **One render for a 48-frame hold** (§10 A1): every frame of the block asks for the same picture, and the
    /// table renders it once; the picture is the figure (opaque in the middle, clear at the corners).
    func testA48FrameHoldIsOneRenderAndTheFigureIsDrawn() async throws {
        let manager = document(frames: 48)
        let pictures = manager.scene3DPictures
        var images: [UIImage] = []
        for frame in [0, 1, 23, 47] {
            let image = await renderOffMain(try content(manager, atFrame: frame))
            images.append(try XCTUnwrap(image, "frame \(frame)"))
        }
        XCTAssertEqual(pictures.renders, 1, "a hold of 48 frames is one picture")
        XCTAssertEqual(Set(try (0..<48).map { try content(manager, atFrame: $0).identity }).count, 1)
        let bytes = try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(images[0].cgImage)))
        let width = Int(canvas.width), height = Int(canvas.height)
        XCTAssertEqual(images[0].cgImage?.width, width)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * width + x) * 4 + 3] }
        XCTAssertEqual(alpha(0, 0), 0, "the corner is clear")
        XCTAssertEqual(alpha(width - 1, height - 1), 0)
        let covered = (0..<(width * height)).filter { bytes[$0 * 4 + 3] > 200 }.count
        XCTAssertGreaterThan(covered, width * height / 40, "the figure covers part of the canvas")
        XCTAssertLessThan(covered, width * height / 2, "…and not all of it")
    }

    /// **The triggers of §4.3**: the knob, a canvas resize and a picture gone from disk each cause exactly one
    /// render; opacity, hiding, reordering and scrubbing within the block cause none.
    func testExactlyTheTriggersRenderAndNothingElseDoes() async throws {
        let manager = document(frames: 24)
        manager.addVectorLayer()
        let pictures = manager.scene3DPictures
        let index = { manager.layers.firstIndex { $0.kind == .scene3D }! }
        func ask(_ frame: Int = 0) async throws { _ = await renderOffMain(try content(manager, atFrame: frame)) }

        try await ask()
        XCTAssertEqual(pictures.renders, 1, "PREMISE: the first picture")

        manager.layers[index()].opacity = 0.4
        manager.layers[index()].isVisible = false
        manager.layers[index()].isVisible = true
        manager.layers.swapAt(0, 1)
        for frame in [3, 11, 23] { try await ask(frame) }
        XCTAssertEqual(pictures.renders, 1, "opacity, hide, reorder and scrub draw from the picture there is")

        manager.renderResolution = .half
        try await ask()
        XCTAssertEqual(pictures.renders, 2, "the knob: one render")
        manager.renderResolution = .full
        try await ask()
        XCTAssertEqual(pictures.renders, 2, "back at full, the full picture is still in the table")

        manager.canvasSize = CGSize(width: 120, height: 72)
        try await ask()
        XCTAssertEqual(pictures.renders, 3, "a canvas resize: one render")

        // The bake directory dumped: the table's files are gone, and the picture with them.
        let current = try key(try XCTUnwrap(manager.scene3DRequest(forLayerAt: index(), atFrame: 0)))
        pictures.removeAll()
        XCTAssertFalse(pictures.contains(current))
        try await ask()
        try await ask(5)
        XCTAssertEqual(pictures.renders, 4, "a picture gone from disk: one render")
    }

    /// **The engine's memory goes back to its pre-render ledger after a job** (§11): nothing in flight once the
    /// render returns, and once the table's tiles are written out they hold no memory either.
    func testTheLedgerReturnsToWhereItWasAfterAJob() throws {
        let budget = MemoryBudget(totalBytes: 512 << 20)
        budget.spiller = { $0() }   // the R3 spill, synchronously
        let files = DirectoryTileFiles(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("Scene3DLedger-\(UUID().uuidString)", isDirectory: true))
        defer { files.removeAll() }
        let pictures = Scene3DPictures(budget: budget, files: files, diskLimit: { 1 << 30 })
        let request = Scene3DRenderJob.Request(scene: .standingFigure(canvas: .init(width: 96, height: 72)), frame: 0,
                                               canvas: .init(width: 96, height: 72), pixelsPerPoint: 1)
        let before = (held: budget.heldBytes, inFlight: budget.inFlightBytes)
        let picture = pictures.picture(try key(request)) {
            try Scene3DRenderJob.run(request, budget: budget, as: .later, checkpoint: {})
        }
        XCTAssertNotNil(picture)
        XCTAssertEqual(budget.inFlightBytes, before.inFlight, "the job's peak went back")
        XCTAssertEqual(budget.heldBytes, before.held, "the picture's tiles were written out and let go")
        XCTAssertGreaterThan(pictures.counters.diskWrites, 0, "PREMISE: the picture is on disk")
        XCTAssertNotNil(pictures.storedPicture(try key(request)), "…and reads back from it")
        XCTAssertEqual(pictures.renders, 1)
    }

    /// **A stale job stops at its next checkpoint** (latest wins, SCHEDULER rule 4): a cancelled render stores
    /// nothing, and the next asker renders it.
    func testACancelledRenderStoresNothing() throws {
        let manager = document()
        let pictures = manager.scene3DPictures
        let request = try XCTUnwrap(manager.scene3DRequest(forLayerAt: manager.currentLayerIndex, atFrame: 0))
        let key = try key(request)
        XCTAssertNil(pictures.picture(key) { try Scene3DRenderJob.run(request, checkpoint: { throw JobCancelled() }) })
        XCTAssertFalse(pictures.contains(key))
        XCTAssertEqual(pictures.renders, 0)
        XCTAssertNotNil(pictures.picture(key) { try Scene3DRenderJob.run(request, checkpoint: {}) })
        XCTAssertEqual(pictures.renders, 1)
    }

    // MARK: - For the owner

    /// **The look, for the owner to confirm (§13 Q1/Q2)** — the default figure, Shaded, and the same figure with
    /// toon and outline on, rendered by the job the leaf draws from at a 1080 × 810 canvas, 2 px a point, on
    /// white paper. The switches have no control until A3, so this is where the second picture comes from.
    /// Kept as attachments; `xcrun xcresulttool export attachments` pulls them.
    func testTheOwnersLookSheet() throws {
        let size = Engine3D.CanvasSize(width: 1080, height: 810)
        var toon = Scene3DLayer.standingFigure(canvas: size)
        toon.figures[0].toon = true
        toon.figures[0].outline = true
        for (name, scene) in [("A1-3D-figure-shaded-render-1080x810", Scene3DLayer.standingFigure(canvas: size)),
                              ("A1-3D-figure-toon-outline-render-1080x810", toon)] {
            let request = Scene3DRenderJob.Request(scene: scene, frame: 0, canvas: size, pixelsPerPoint: 2)
            let picture = try Scene3DRenderJob.run(request, checkpoint: {})
            let figure = try XCTUnwrap(Scene3DPictures.image(width: picture.width, height: picture.height,
                                                             bytes: Data(picture.bytes)))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let paper = UIGraphicsImageRenderer(size: CGSize(width: picture.width, height: picture.height),
                                                format: format).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
                UIImage(cgImage: figure).draw(in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
            }
            let attachment = XCTAttachment(data: try XCTUnwrap(paper.pngData()), uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertGreaterThan(stride(from: 3, to: picture.bytes.count, by: 4).filter { picture.bytes[$0] > 0 }.count,
                                 1000, "\(name): the figure is drawn")
        }
    }

    // MARK: - The leaf

    /// **The figure reaches the composite through the ordinary leaf** — not elided for holding no pixels — and
    /// only inside its block (§2 ruling 5: the bar means "only here"). The main thread reads the table only.
    func testTheFigureIsCompositedInsideItsBlockOnly() async throws {
        let manager = document(frames: 10)
        let index = manager.currentLayerIndex
        manager.layers[index].cels[0].startFrame = 0
        _ = await renderOffMain(try content(manager, atFrame: 0))
        func coverage(_ frame: Int) throws -> Int {
            let image = try XCTUnwrap(manager.makeRenderRequest(atFrame: frame, includeBackground: false)
                .flatMap(Compositor.composite), "frame \(frame) composites")
            let bytes = try XCTUnwrap(CanvasFixture.rgbaBytes(image))
            return stride(from: 3, to: bytes.count, by: 4).filter { bytes[$0] > 200 }.count
        }
        XCTAssertGreaterThan(try coverage(5), 0, "inside the block the figure is drawn")
        manager.layers[index].isVisible = false
        XCTAssertEqual(try coverage(5), 0, "hidden, nothing")
        manager.layers[index].isVisible = true
        manager.addVectorLayer()   // a second layer, so the document runs past the 3D block
        manager.layers[manager.currentLayerIndex].cels[0].frameCount = 20
        XCTAssertEqual(try coverage(15), 0, "past the block, nothing")
    }

    /// **A brush on a 3D layer says why it does nothing** — the catch-all notice's text (§2 ruling 2).
    func testTheBrushNoticeNamesTheWayToTrace() {
        XCTAssertEqual(CanvasNotice(.scene3DNotDrawable).message,
                       "3D layers can't be drawn on — add a layer above to trace.")
    }
}
