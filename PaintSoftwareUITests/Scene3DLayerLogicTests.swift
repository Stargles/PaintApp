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
        try XCTUnwrap(Scene3DPictures.key(of: request))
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

    // MARK: - A 3D layer is a layer type; its objects are added from inside it (ruling 27)

    /// **"3D Layer" makes an empty one, and Add → Figure fills it** (owner, Dec 7: *"lets have a 3D layer in the add
    /// layer type, and those only show up in the add menu there"*): the empty layer draws nothing and round-trips; a
    /// figure goes into the active 3D layer only, `fig1` at the origin where the shot looks, `fig2` beside it, each one
    /// undo step, the shot unmoved; with no 3D layer active there is nowhere to add one.
    ///
    /// Mutation: `addingFigure` reusing `fig1` fails "two figures, two ids"; no spacing fails "beside, not inside".
    func testA3DLayerStartsEmptyAndAddFigurePutsFiguresIntoIt() async throws {
        let manager = CanvasManager()
        manager.canvasSize = canvas
        XCTAssertFalse(manager.addScene3DFigure(), "no 3D layer active: nowhere to add a figure")
        XCTAssertTrue(manager.addScene3DLayer(standingFigure: false))
        let index = try XCTUnwrap(manager.layers.firstIndex { $0.kind == .scene3D })
        let id = manager.layers[index].id
        let empty = try XCTUnwrap(manager.layers[index].layerScene3D)
        XCTAssertEqual(empty.figures, [], "an empty 3D layer")
        XCTAssertEqual(manager.activeScene3DLayerID, id)
        let emptyImage = await renderOffMain(try content(manager, atFrame: 0))
        let image = try XCTUnwrap(emptyImage, "an empty layer still draws")
        let bytes = try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(image.cgImage)))
        XCTAssertFalse(stride(from: 3, to: bytes.count, by: 4).contains { bytes[$0] != 0 }, "…nothing")

        let url = ProjectStore.createNewProjectURL(name: "Scene3DEmptyRoundTrip")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = expectation(description: "saved")
        ProjectStore.save(manager, to: url) { _ in saved.fulfill() }
        await fulfillment(of: [saved], timeout: 30)
        let opened = try XCTUnwrap(ProjectStore.load(from: url), "the saved document opens")
        XCTAssertEqual(opened.layers.first { $0.kind == .scene3D }?.layerScene3D, empty, "the empty layer round-trips")

        let steps = manager.history.undoStack.count
        XCTAssertTrue(manager.addScene3DFigure())
        XCTAssertTrue(manager.addScene3DFigure())
        let two = try XCTUnwrap(manager.layers[index].layerScene3D)
        XCTAssertEqual(two.figures.map(\.id.rawValue), ["fig1", "fig2"], "two figures, two ids")
        XCTAssertEqual(two.figures[0].placement.position, .zero, "the first stands where the shot looks")
        XCTAssertEqual(two.figures[1].placement.position.x, Scene3DLayer.figureSpacing, accuracy: 1e-6,
                       "…the second beside it, not inside it")
        XCTAssertEqual(two.camera, empty.camera, "the shot does not move")
        XCTAssertEqual(manager.history.undoStack.count, steps + 2, "one undo step each")
        manager.undo()
        XCTAssertEqual(manager.layers[index].layerScene3D?.figures.count, 1, "undo takes the last one away")
        let drawnImage = await renderOffMain(try content(manager, atFrame: 0))
        let drawn = try XCTUnwrap(drawnImage)
        let pixels = try XCTUnwrap(CanvasFixture.rgbaBytes(try XCTUnwrap(drawn.cgImage)))
        XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 200 }, "the figure is drawn")

        XCTAssertTrue(manager.addLayer())
        XCTAssertNil(manager.activeScene3DLayerID, "a raster layer active: the Add menu offers no figure")
        XCTAssertFalse(manager.addScene3DFigure())
        XCTAssertEqual(manager.layers.first { $0.id == id }?.layerScene3D?.figures.count, 1)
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

    /// **The main thread names a 3D picture without posing the figure** (SCHEDULER rule 1): the add and every
    /// main-thread mint after it — a frame's content, a thumbnail flush, the main-thread read of a stored picture — reads numbers only. Posing
    /// to name it cost 0.5–4.9 ms a mint on the iPad 9 in Release, up to 18 ms in Debug (Dec 7). Counted, not
    /// timed, so load cannot move it.
    ///
    /// Mutation: minting the identity from `Scene3DPictures.key(of:)` on main (the engine's posed key) counts posings.
    func testTheMainThreadNamesAndReadsA3DPictureWithoutPosingIt() async throws {
        let posed = Scene3DRenderJob.Request.posedOnMain
        let manager = document(frames: 24)
        let index = try XCTUnwrap(manager.layers.firstIndex { $0.kind == .scene3D })
        _ = await renderOffMain(try content(manager, atFrame: 0))

        for frame in [0, 7, 23] { _ = try content(manager, atFrame: frame) }
        manager.scheduleThumbnailRegen(layerID: manager.layers[index].id, celID: manager.layers[index].cels[0].id)
        manager.flushPendingThumbnailRegensDeferred()
        let read = try content(manager, atFrame: 3).render(.full)

        XCTAssertEqual(Scene3DRenderJob.Request.posedOnMain, posed, "nothing posed on main")
        XCTAssertNotNil(read, "the main thread reads the stored picture by its numbers")
    }

    /// **The 3D identity's first use is paid off main when the editor opens** — the first `AnyHashable` of its type
    /// pays the runtime's conformance scan (441 ms on a loaded Debug simulator, 0.9 ms on the iPad 9 in Release,
    /// Dec 7), and a just-added layer's first mint is a main-thread one. Load-independent: it waits for the flag.
    ///
    /// Mutation: dropping `Scene3DPictures.warmRuntime()` from `CanvasManager.init` leaves the flag down.
    func testOpeningTheEditorWarmsThe3DIdentityOffMain() {
        Scene3DPictures.runtimeWarmed = false
        _ = CanvasManager()
        let deadline = Date().addingTimeInterval(20)
        while !Scene3DPictures.runtimeWarmed, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(Scene3DPictures.runtimeWarmed, "a worker named a 3D picture before any layer asked")
    }

    /// **An animated layer's first mint is paid off main when the editor opens** (A4) — the curves' evaluation, the
    /// request, the table's index and the derived identity each instantiate their types' metadata on first use: the
    /// first scrub's mint took 9.98 ms on the iPad 9 in Release (Dec 7). Load-independent: it waits for the flag.
    ///
    /// Mutation: dropping `warmAnimatedMint` from `Scene3DPictures.warmRuntime()` leaves the flag down.
    func testOpeningTheEditorWarmsAnAnimatedMintOffMain() {
        Scene3DPictures.animationWarmed = false
        _ = CanvasManager()
        let deadline = Date().addingTimeInterval(20)
        while !Scene3DPictures.animationWarmed, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(Scene3DPictures.animationWarmed, "a worker minted an animated 3D picture's numbers before any scrub")
    }

    /// **A document's first 3D mint touches no disk on main** (A4): the table is made lazily there, so it clears
    /// nothing itself — its spills go to a fresh folder of their own and what earlier tables left is swept off main
    /// (Q13 holds: nothing a previous table wrote is read). Clearing at init was 2.2 ms of the iPad 9's 9.98 ms cold mint.
    ///
    /// Mutation: putting `files.removeAll()` back in `Scene3DPictures.init` makes one removal at construction.
    func testMakingThePictureTableClearsNoDiskOnMain() {
        final class Files: TileFiles, @unchecked Sendable {
            var removals = 0
            func write(_ data: Data, name: String) -> Bool { true }
            func read(name: String) -> Data? { nil }
            func remove(name: String) {}
            func removeAll() { removals += 1 }
        }
        let files = Files()
        _ = Scene3DPictures(files: files, diskLimit: { 1 << 30 })
        XCTAssertEqual(files.removals, 0, "the table's construction deletes nothing")
    }

    /// **Earlier tables' spills are swept off main, and the new table's folder is its own** — Q13's "redrawn on
    /// open" without a delete on the thread that made the table.
    ///
    /// Mutation: dropping the sweep's `removeItem` leaves the stale folder.
    func testEarlierTablesSpillsAreSweptOffMain() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("Scene3DSweep-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: parent) }
        let stale = parent.appendingPathComponent("earlier", isDirectory: true)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try Data([1]).write(to: parent.appendingPathComponent("loose-tile"))
        let swept = Scene3DPictures.sweeps
        let folder = Scene3DPictures.folder(in: parent)
        XCTAssertEqual(folder.deletingLastPathComponent().standardizedFileURL, parent.standardizedFileURL)
        XCTAssertNotEqual(folder.lastPathComponent, "earlier")
        let deadline = Date().addingTimeInterval(20)
        while Scene3DPictures.sweeps == swept, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        XCTAssertEqual(left, [], "every earlier entry swept")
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

    /// **An asker never waits on a render of a lower class** (SCHEDULER.md rules 3 and 5): the bake's render (R3)
    /// parks at its checkpoints while an answer runs, so an answer (R1) that waited for it would hold it parked for
    /// ever — the reopened 3D document that drew nothing (the live pair asked for the picture the bake was
    /// rendering). The answer renders its own; an asker of the same or a lower class still waits for the one render.
    func testAnAnswerNeverWaitsOnTheBakesParkedRender() throws {
        let files = DirectoryTileFiles(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("Scene3DInversion-\(UUID().uuidString)", isDirectory: true))
        defer { files.removeAll() }
        let pictures = Scene3DPictures(budget: MemoryBudget(totalBytes: 512 << 20), files: files, diskLimit: { 1 << 30 })
        // A displayed document has a baker listening for pictures. Keep that listener live even when this
        // test runs alone. An answer must return while main is busy, including when it announces its picture.
        let manager = document()
        manager.scene3DPictures = pictures
        _ = manager.frameBaker
        defer { manager.frameBaker.close() }
        let size = Engine3D.CanvasSize(width: 96, height: 72)
        let request = Scene3DRenderJob.Request(scene: .standingFigure(canvas: size), frame: 0, canvas: size,
                                               pixelsPerPoint: 1)
        let key = try key(request)
        let releaseBake = DispatchSemaphore(value: 0)
        let bakeIsRendering = DispatchSemaphore(value: 0), bakeDone = expectation(description: "the bake's render")
        let answerDone = DispatchSemaphore(value: 0)
        let bakes = Locked<CGImage?>(nil), answers = Locked<CGImage?>(nil)

        // The bake: renders as R3 and parks at its checkpoint while an answer runs (`Scheduler.parkWhileOutranked`).
        DispatchQueue.global().async {
            var signalled = false
            bakes.value = JobClass.$outsideAJob.withValue(.later) {
                pictures.picture(key) {
                    try Scene3DRenderJob.run(request, as: .later, checkpoint: {
                        guard !signalled else { return }
                        signalled = true
                        bakeIsRendering.signal()
                        releaseBake.wait()
                    })
                }
            }
            bakeDone.fulfill()
        }
        XCTAssertEqual(bakeIsRendering.wait(timeout: .now() + 30), .success, "PREMISE: the bake's render is in flight")
        // The answer: the live pair's picture of the same identity, asked while the bake renders it.
        DispatchQueue.global().async {
            answers.value = pictures.picture(key) { try Scene3DRenderJob.run(request, checkpoint: {}) }
            answerDone.signal()
        }
        let answered = answerDone.wait(timeout: .now() + 20)
        XCTAssertEqual(answered, .success, "the answer does not wait on the render its own running parks")
        releaseBake.signal()                         // unstick a red run, so both threads end
        wait(for: [bakeDone], timeout: 30)
        if answered != .success { _ = answerDone.wait(timeout: .now() + 30) }
        XCTAssertNotNil(answers.value, "…and has its picture")
        XCTAssertNotNil(bakes.value, "the bake's render goes on once the answer is done")
        XCTAssertEqual(pictures.renders, 2, "the answer rendered its own: one render each")

        // The other way round is still one render: a later asker waits for an answer's render in flight.
        let other = Scene3DRenderJob.Request(scene: .standingFigure(canvas: size), frame: 0,
                                             canvas: Engine3D.CanvasSize(width: 80, height: 60), pixelsPerPoint: 1)
        let otherKey = try self.key(other)
        let answerIsRendering = DispatchSemaphore(value: 0), finish = Locked(false)
        let first = expectation(description: "the answer's render"), second = expectation(description: "the later asker")
        DispatchQueue.global().async {
            _ = pictures.picture(otherKey) {
                answerIsRendering.signal()
                while !finish.value { Thread.sleep(forTimeInterval: 0.001) }
                return try Scene3DRenderJob.run(other, checkpoint: {})
            }
            first.fulfill()
        }
        XCTAssertEqual(answerIsRendering.wait(timeout: .now() + 30), .success, "PREMISE: the answer's render is in flight")
        let waited = Locked<CGImage?>(nil)
        DispatchQueue.global().async {
            waited.value = JobClass.$outsideAJob.withValue(.later) {
                pictures.picture(otherKey) { XCTFail("a later asker renders what an answer is rendering"); throw JobCancelled() }
            }
            second.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.3)          // the later asker is at the table, waiting
        finish.value = true
        wait(for: [first, second], timeout: 30)
        XCTAssertNotNil(waited.value, "the later asker takes the answer's picture")
        XCTAssertEqual(pictures.renders, 3, "one render for the two askers")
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

/// A value two threads read and write, such as a picture one thread hands the test.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
