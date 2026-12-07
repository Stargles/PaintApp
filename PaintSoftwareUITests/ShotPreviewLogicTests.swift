import XCTest
import UIKit

/// **F6, shot previews** (FILM_AND_SOUND.md §4.1, the F6 row): a save writes every shot's preview at the monitor's
/// level unless Keep Baked Frames is Off (owner ruling Q7); a preview stands for its package only while its token is the
/// manifest's; `ShotFrameSource` reads a closed shot's frame and it is the shot's own bake at that level; a stale shot is
/// rendered headlessly by R3 once, and that render yields to the artist and is dropped when the shot changes again;
/// the bytes count against the one disk limit (`DiskLedger`).
@MainActor
final class ShotPreviewLogicTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        Compositor.backend = .coreGraphics
        MaskResolver.clearCache()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotPreviewLogicTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectBackupManager.rootDirectoryOverride = root
        FrameBakeStore.cachesDirectoryOverride = root.appendingPathComponent("Caches", isDirectory: true)
    }

    override func tearDownWithError() throws {
        ShotPreviewLedger.shared.replace([:])
        BakeDiskLimit.disk = AppleDisk()
        ProjectBackupManager.rootDirectoryOverride = nil
        FrameBakeStore.cachesDirectoryOverride = nil
        Compositor.backend = Compositor.defaultBackend
        MaskResolver.clearCache()
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    /// Four frames: a two-frame hold (0–1), then a picture each for 2 and 3 — three distinct bakes.
    private func shot() -> CanvasManager {
        let manager = CanvasFixture.manager()
        CanvasFixture.setCelLayout(manager, layerIndex: 0, [(start: 0, length: 2), (start: 2, length: 1), (start: 3, length: 1)])
        for (index, frame) in [0, 2, 3].enumerated() {
            CanvasFixture.setBakedContent(manager, layerIndex: 0, frame: frame,
                                          CanvasFixture.solidImage([.red, .green, .blue][index],
                                                                   rect: CGRect(x: 4 + 9 * index, y: 5, width: 17, height: 23)))
        }
        return manager
    }

    private func drain(_ baker: FrameBaker) {
        let idle = expectation(description: "the bake drains")
        var settled = false
        baker.onIdle = {
            guard !settled else { return }
            settled = true
            idle.fulfill()
        }
        baker.noteDocumentChanged()
        wait(for: [idle], timeout: 60)
        baker.onIdle = nil
    }

    @discardableResult
    private func saveAndWait(_ manager: CanvasManager, to url: URL) -> URL? {
        let finished = expectation(description: "save")
        var landed: URL?
        _ = ProjectStore.save(manager, to: url, intent: .artist) { url in
            landed = url
            finished.fulfill()
        }
        wait(for: [finished], timeout: 30)
        return landed
    }

    /// Spins the main run loop until `condition` holds (the R3 job lands on main), or fails at `timeout`.
    private func waitUntil(_ what: String, timeout: TimeInterval = 60, _ condition: @escaping () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertTrue(condition(), "timed out waiting: \(what)")
    }

    private func readyRecord(_ package: URL) -> ShotPreviews.SetRecord? {
        if case .ready(_, let record) = ShotPreviews.status(of: package) { return record }
        return nil
    }

    private func previewFolder(_ package: URL) -> URL { ShotPreviews.root(package: package) }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }

    /// A bare package (manifest only) — the token hashes any bytes.
    private func package(_ manifest: String) throws -> URL {
        let url = root.appendingPathComponent("Bare-\(UUID().uuidString).paintproj", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(manifest.utf8).write(to: url.appendingPathComponent("manifest.json"))
        return url
    }

    private func rewriteManifest(_ package: URL, _ text: String) throws {
        try Data(text.utf8).write(to: package.appendingPathComponent("manifest.json"))
    }

    /// Real bake files (8×8, a colour each) in a working store: `(frame, file)`.
    private func bakeFiles(_ colors: [UInt8]) -> [(frame: Int, source: URL)] {
        let store = FrameBakeStore(root: root.appendingPathComponent("work-\(UUID().uuidString)"), byteCeiling: 1 << 24)
        return colors.enumerated().map { index, color in
            let key = FrameBakeKey(rawDigest: Data(repeating: color, count: 32))
            var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
            for i in stride(from: 0, to: pixels.count, by: 4) { pixels[i] = color; pixels[i + 3] = 255 }
            if case .failure = store.store(pixels: (pixels, 8, 8), for: key) { XCTFail("the fixture bake must write") }
            return (index, store.url(for: key))
        }
    }

    // MARK: - Written on save

    /// **A save writes the preview of every frame with full frames off** — the default, *Previews* (owner ruling Q7) —
    /// and keeps no full frames; a hold is one picture cloned, counted once. **Off** writes none and drops the old one.
    func testASaveWritesThePreviewWithFullFramesOffAndOffWritesNone() throws {
        let manager = shot()
        XCTAssertEqual(manager.keptFrames, .previews, "the default")
        XCTAssertFalse(manager.keepsBakedFrames, "full frames off")
        drain(manager.frameBaker)
        let package = ProjectStore.createNewProjectURL(name: "Shot")
        XCTAssertNotNil(saveAndWait(manager, to: package))
        waitUntil("the preview lands") { self.readyRecord(package) != nil }
        let record = try XCTUnwrap(readyRecord(package))
        XCTAssertEqual(record.frames, [0, 1, 2, 3])
        XCTAssertEqual(record.frameCount, 4)
        XCTAssertEqual(record.level, ShotPreviewLevel.monitor.pyramidLevel)
        XCTAssertEqual(record.sources.count, 3, "three distinct pictures; the hold's second frame is a clone")
        let set = ShotPreviews.setURL(package: package, token: try XCTUnwrap(KeptBakes.token(ofPackageAt: package)))
        XCTAssertEqual(record.bytes, [0, 2, 3].map { size(ShotPreviews.frameURL($0, in: set)) }.reduce(0, +),
                       "a hold costs nothing")
        XCTAssertFalse(exists(package.appendingPathComponent(KeptBakes.folderName)), "full frames off: no kept bake")

        manager.keptFrames = .off
        XCTAssertNotNil(saveAndWait(manager, to: package))
        Scheduler.shared.waitUntilIdle(group: ShotPreviewWriter.group)
        XCTAssertFalse(exists(previewFolder(package)), "Off: the save writes no preview and the old one goes")
    }

    /// **The preview frame is the shot's own bake at that level**, byte for byte, and reads as a `PictureSource` at
    /// that level or any coarser one — never finer.
    func testAShotFrameIsTheShotsOwnBakeAtThatLevel() throws {
        let manager = shot()
        let baker = manager.frameBaker
        drain(baker)
        let package = ProjectStore.createNewProjectURL(name: "Shot")
        XCTAssertNotNil(saveAndWait(manager, to: package))
        waitUntil("the preview lands") { self.readyRecord(package) != nil }

        let store = FrameBakeStore(root: FrameBakeStore.defaultRoot(projectID: manager.projectID,
                                                                    renderResolution: manager.renderResolution))
        let source = ShotFrameSource(package: package)
        for frame in 0..<4 {
            let key = try XCTUnwrap(baker.keyByFrame[frame])
            let bake = try XCTUnwrap(store.loadDecoded(key, level: .half), "frame \(frame)'s bake at the half level")
            let picture = try XCTUnwrap(source.frame(frame), "frame \(frame) of the closed shot")
            XCTAssertEqual(picture.pixels.width, bake.width)
            XCTAssertEqual(picture.pixels.height, bake.height)
            XCTAssertEqual(picture.pixels.pixels, bake.pixels, "frame \(frame): the bake's own pixels at the monitor's level")
            XCTAssertEqual(picture.width, Int(CanvasFixture.canvasSize.width), "level 0 is the bake's own size")
            XCTAssertEqual(picture.read(picture.whole(at: 1), level: 1) { $0.level }, 1)
            XCTAssertEqual(picture.read(picture.whole(at: 2), level: 2) { $0.levelsLeft(toReach: 2) }, 1,
                           "a coarser ask is handed the held level, the reader halves the rest")
            XCTAssertNil(picture.read(picture.whole, level: 0) { $0.level }, "never passed off as full detail")
        }
        XCTAssertNil(source.frame(4), "past the shot's last frame")
    }

    /// **A token mismatch is stale and never shown**: once the manifest changes, the set is not this save's; a file
    /// filed under another token inside the current set is refused too.
    func testATokenMismatchIsStaleAndNeverShown() throws {
        let manager = shot()
        drain(manager.frameBaker)
        let package = ProjectStore.createNewProjectURL(name: "Shot")
        XCTAssertNotNil(saveAndWait(manager, to: package))
        waitUntil("the preview lands") { self.readyRecord(package) != nil }
        let source = ShotFrameSource(package: package)
        XCTAssertNotNil(source.frame(2))

        let manifestURL = package.appendingPathComponent("manifest.json")
        let manifest = try Data(contentsOf: manifestURL)
        try (manifest + Data(" ".utf8)).write(to: manifestURL)
        guard case .stale = ShotPreviews.status(of: package) else { return XCTFail("a changed manifest is another save") }
        XCTAssertNil(source.frame(2), "stale: never shown")

        try manifest.write(to: manifestURL)
        XCTAssertTrue(ShotPreviews.status(of: package).isReady, "the token is exactly the manifest")
        let token = try XCTUnwrap(KeptBakes.token(ofPackageAt: package))
        let file = ShotPreviews.frameURL(2, in: ShotPreviews.setURL(package: package, token: token))
        XCTAssertTrue(ShotPreviewFile.retoken(at: file, to: String(repeating: "0", count: 32)))
        XCTAssertNil(source.frame(2), "a file of another save, though in this save's set, is refused")
        XCTAssertNotNil(source.frame(3))
    }

    // MARK: - R3

    /// **A stale shot is re-rendered once by R3 and lands** — loaded without the editor, baked, written, let go —
    /// and its frames are the editor's own bake of that shot. Asked twice, or again once ready, it renders once.
    func testAStaleShotIsRenderedOnceByR3AndLands() throws {
        let manager = shot()
        let package = ProjectStore.createNewProjectURL(name: "Shot")
        XCTAssertNotNil(saveAndWait(manager, to: package))
        guard case .stale = ShotPreviews.status(of: package) else { return XCTFail("saved before any bake: stale") }

        let renderer = ShotPreviewRenderer()
        var landed: [URL] = []
        renderer.onLanded = { landed.append($0) }
        renderer.request(package)
        renderer.request(package)
        XCTAssertEqual(renderer.pendingCount, 1, "asked twice, queued once")
        waitUntil("the render lands", timeout: 120) { renderer.isIdle }
        XCTAssertEqual(renderer.rendered, 1)
        XCTAssertEqual(landed.count, 1)
        let record = try XCTUnwrap(readyRecord(package))
        XCTAssertEqual(record.frames, [0, 1, 2, 3])
        let headlessRoots = (try? FileManager.default.contentsOfDirectory(at: FrameBakeStore.bakesRootDirectory,
                                                                          includingPropertiesForKeys: nil)) ?? []
        XCTAssertTrue(headlessRoots.filter { $0.lastPathComponent.hasPrefix("headless-") }.isEmpty,
                      "the headless bake is let go")

        renderer.request(package)
        waitUntil("the second ask settles") { renderer.isIdle }
        XCTAssertEqual(renderer.rendered, 1, "ready: not rendered again")

        let baker = manager.frameBaker
        drain(baker)
        let store = FrameBakeStore(root: FrameBakeStore.defaultRoot(projectID: manager.projectID,
                                                                    renderResolution: manager.renderResolution))
        for frame in 0..<4 {
            let bake = try XCTUnwrap(store.loadDecoded(try XCTUnwrap(baker.keyByFrame[frame]), level: .half))
            XCTAssertEqual(ShotFrameSource(package: package).frame(frame)?.pixels.pixels, bake.pixels,
                           "frame \(frame): the headless render is the editor's bake")
        }
    }

    private final class FakeBaking: ShotPreviewBaking {
        var calls: [(package: URL, token: String, cancel: CancelToken, completion: (ShotBakeResult?) -> Void)] = []
        func bake(package: URL, token: String, cancel: CancelToken, completion: @escaping (ShotBakeResult?) -> Void) {
            calls.append((package, token, cancel, completion))
        }
    }

    private func virtualScheduler() -> (VirtualExecutor, Scheduler) {
        let executor = VirtualExecutor()
        return (executor, Scheduler(executor: executor, machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4)))
    }

    /// **R3 yields**: nothing of the render starts while a touch is down or just lifted, every job it runs is later
    /// work (the lane R1 and R2 outrank), and its work parks at its checkpoint while an answer is waiting or running.
    func testR3YieldsToTheTouchAndToAnswers() throws {
        let (executor, scheduler) = virtualScheduler()
        var classes: [JobClass] = []
        executor.onStart = { classes.append($0) }
        let pkg = try package("m1")
        let fake = FakeBaking()
        let renderer = ShotPreviewRenderer(scheduler: scheduler, baking: fake)

        scheduler.touches(1)
        renderer.request(pkg)
        XCTAssertEqual(classes, [], "no R3 starts under a finger")
        scheduler.touches(0)
        executor.advance(0.1)
        XCTAssertEqual(classes, [], "nor in the moment after it lifts")
        executor.advance(0.3)
        XCTAssertEqual(classes, [.later])

        var answerRan = false, parkedBeforeTheAnswer = 0
        scheduler.submit(Job(key: JobKey("test answer"), jobClass: .answer, name: "answer",
                             work: { _ in answerRan = true }, land: { _ in }))
        executor.onPark = {
            guard !answerRan else { return }
            parkedBeforeTheAnswer += 1
            if let index = executor.workers.firstIndex(where: { $0.jobClass == .answer }) { executor.runWorker(index) }
        }
        let r3 = try XCTUnwrap(executor.workers.firstIndex { $0.jobClass == .later })
        executor.runWorker(r3)
        XCTAssertTrue(answerRan)
        XCTAssertGreaterThan(parkedBeforeTheAnswer, 0, "the R3 check parked while the answer was running")
        executor.drainMain()
        XCTAssertEqual(fake.calls.count, 1, "and then went on")

        fake.calls[0].completion(ShotBakeResult(frames: bakeFiles([90]), frameCount: 1, release: {}))
        XCTAssertEqual(classes, [.later, .answer, .later], "the write is later work too")
        executor.runWorker(0)
        executor.drainMain()
        XCTAssertEqual(renderer.rendered, 1)
    }

    /// **A shot is queued once**: asked again while it waits behind another, it is not queued twice — one at a time,
    /// in the order asked.
    func testAShotIsQueuedOnceBehindAnother() throws {
        let (_, scheduler) = virtualScheduler()
        let renderer = ShotPreviewRenderer(scheduler: scheduler, baking: FakeBaking())
        let first = try package("a"), second = try package("b")
        renderer.request(first)
        renderer.request(second)
        renderer.request(second)
        renderer.request(first)
        XCTAssertEqual(renderer.pendingCount, 2, "one rendering, one queued")
    }

    /// **R3 is cancelled when the shot changes again**: a save of the shot cancels its running render, a bake that
    /// reports anyway is let go unwritten, and the next ask renders the new save. A change by any other route (the
    /// manifest rewritten under a render) is caught by the token check before the rename: nothing stale lands.
    func testR3IsCancelledWhenTheShotChangesAgain() throws {
        let (executor, scheduler) = virtualScheduler()
        let pkg = try package("m1")
        let fake = FakeBaking()
        let renderer = ShotPreviewRenderer(scheduler: scheduler, baking: fake)
        func step() { while !executor.workers.isEmpty { executor.runWorker(0) }; executor.drainMain() }

        renderer.request(pkg)
        step()
        XCTAssertEqual(fake.calls.count, 1)
        renderer.shotChanged(pkg)
        XCTAssertTrue(fake.calls[0].cancel.isCancelled, "the running bake is told to stop")
        XCTAssertEqual(renderer.cancelled, 1)
        var released = 0
        fake.calls[0].completion(ShotBakeResult(frames: bakeFiles([10]), frameCount: 1, release: { released += 1 }))
        XCTAssertEqual(released, 1, "let go")
        XCTAssertTrue(executor.workers.isEmpty, "never written")
        XCTAssertFalse(exists(previewFolder(pkg)))

        try rewriteManifest(pkg, "m2")
        renderer.request(pkg)
        step()
        XCTAssertEqual(fake.calls.count, 2)
        XCTAssertEqual(fake.calls[1].token, KeptBakes.token(ofPackageAt: pkg), "the new save's token")
        fake.calls[1].completion(ShotBakeResult(frames: bakeFiles([20]), frameCount: 1, release: { released += 1 }))
        try rewriteManifest(pkg, "m3")
        step()
        XCTAssertEqual(released, 2)
        XCTAssertEqual(renderer.rendered, 0, "saved again under the write: dropped before its rename")
        XCTAssertEqual(renderer.cancelled, 2)
        guard case .stale = ShotPreviews.status(of: pkg) else { return XCTFail("nothing stale landed") }

        renderer.request(pkg)
        step()
        fake.calls[2].completion(ShotBakeResult(frames: bakeFiles([30]), frameCount: 1, release: { released += 1 }))
        step()
        XCTAssertEqual(renderer.rendered, 1)
        XCTAssertTrue(ShotPreviews.status(of: pkg).isReady)
        XCTAssertEqual(released, 3)
    }

    // MARK: - The save's write, as later work (bar 7: a save's preview must not slow the next edit)

    private func snapshot(_ colors: [UInt8]) -> ShotPreviewSnapshot {
        ShotPreviewSnapshot(frames: bakeFiles(colors), frameCount: colors.count, level: .monitor)
    }

    /// **Latest wins (rule 4)**: a newer save of the shot supersedes the older save's write — one still waiting never
    /// starts, and one parked at its checkpoint stops there without cutting another picture. Only the newest lands.
    func testANewerSaveSupersedesTheWriteItHasNotFinished() throws {
        let (executor, scheduler) = virtualScheduler()
        let pkg = try package("m1")
        let token = try XCTUnwrap(KeptBakes.token(ofPackageAt: pkg))
        let shotID = UUID()
        func run() { while !executor.workers.isEmpty { executor.runWorker(0) }; executor.drainMain() }

        // Waiting: submitted behind a newer save before it ran.
        var before = ShotPreviewTally.shared.current
        let waiting = ShotPreviewWriter.submit(snapshot([10, 11]), package: pkg, token: token, projectID: shotID, scheduler: scheduler)
        ShotPreviewWriter.submit(snapshot([20]), package: pkg, token: token, projectID: shotID, scheduler: scheduler)
        XCTAssertTrue(waiting.isCancelled)
        run()
        var after = ShotPreviewTally.shared.current
        XCTAssertEqual(after.started - before.started, 1, "the superseded write never started")
        XCTAssertEqual(after.cut - before.cut, 1, "only the newest save's picture was cut")
        XCTAssertEqual(readyRecord(pkg)?.frameCount, 1, "the newest save's set landed")

        // Running: the older write is parked at its checkpoint (a finger down) when the newer save comes.
        before = ShotPreviewTally.shared.current
        let running = ShotPreviewWriter.submit(snapshot([30, 31, 32]), package: pkg, token: token, projectID: shotID,
                                               scheduler: scheduler)
        scheduler.touches(1)
        var superseded = false
        executor.onPark = {
            guard !superseded else { return }
            superseded = true
            ShotPreviewWriter.submit(self.snapshot([40]), package: pkg, token: token, projectID: shotID, scheduler: scheduler)
            scheduler.touches(0)
        }
        run()
        executor.onPark = nil
        after = ShotPreviewTally.shared.current
        XCTAssertTrue(superseded && running.isCancelled, "the newer save came while the older write was parked")
        XCTAssertEqual(after.started - before.started, 2)
        XCTAssertEqual(after.cut - before.cut, 1, "the older write stopped at its checkpoint: only the newest's picture was cut")
        XCTAssertEqual(after.landed - before.landed, 1)
        XCTAssertEqual(readyRecord(pkg)?.frames, [0])
    }

    /// **The save's write yields to an answer and holds nothing while it does (rules 3 and 5)**: an answer asked for
    /// while the write runs is waited for before the next picture is cut, and at every checkpoint the write holds no
    /// memory admission — so an answer short of room never waits on a parked preview write (each picture is admitted
    /// for the one small buffer it is streamed through, and let go before the next checkpoint).
    func testTheSavesWriteYieldsToAnAnswerAndHoldsNothingAtACheckpoint() throws {
        let (executor, scheduler) = virtualScheduler()
        let pkg = try package("m1")
        let token = try XCTUnwrap(KeptBakes.token(ofPackageAt: pkg))
        let before = ShotPreviewTally.shared.current
        ShotPreviewWriter.submit(snapshot([50, 51, 52]), package: pkg, token: token, projectID: UUID(), scheduler: scheduler)
        let write = try XCTUnwrap(executor.workers.firstIndex { $0.jobClass == .later })
        var answerRan = false, parks = 0, cutBeforeTheAnswer = -1
        scheduler.submit(Job(key: JobKey("test answer"), jobClass: .answer, name: "answer",
                             work: { _ in answerRan = true }, land: { _ in }))
        executor.onPark = {
            guard !answerRan else { return }
            parks += 1
            cutBeforeTheAnswer = ShotPreviewTally.shared.current.cut - before.cut
            if let index = executor.workers.firstIndex(where: { $0.jobClass == .answer }) { executor.runWorker(index) }
        }
        executor.runWorker(write)
        executor.onPark = nil
        executor.drainMain()
        XCTAssertTrue(answerRan)
        XCTAssertGreaterThan(parks, 0, "the write parked while the answer waited")
        XCTAssertEqual(cutBeforeTheAnswer, 0, "no picture was cut while the answer was waiting")
        XCTAssertEqual(ShotPreviewTally.shared.current.cut - before.cut, 3, "and then it went on")
        XCTAssertTrue(ShotPreviews.status(of: pkg).isReady)

        // Every checkpoint of a write, taken where the write's own memory would be charged.
        let other = try package("m2")
        let otherToken = try XCTUnwrap(KeptBakes.token(ofPackageAt: other))
        var checkpoints = 0, heldAtACheckpoint = 0
        let record = try ShotPreviewWriter.write(bakeFiles([60, 61, 62]), frameCount: 3, level: .monitor, package: other,
                                                 token: otherToken, checkpoint: {
            checkpoints += 1
            if WorkLedger.current?.peak != nil { heldAtACheckpoint += 1 }
        })
        XCTAssertEqual(record?.frames, [0, 1, 2])
        XCTAssertGreaterThanOrEqual(checkpoints, 4, "one before the write and one a picture")
        XCTAssertEqual(heldAtACheckpoint, 0, "no admission is held across a checkpoint")
    }

    /// **The streamed cut is the bake's level byte for byte** (`ShotPreviewFile.cut` against `make`), through a buffer
    /// far smaller than the level; past its limit it writes nothing.
    func testTheStreamedCutIsTheBakesLevelByteForByte() throws {
        let source = try XCTUnwrap(bakeFiles([77]).first).source
        let token = String(repeating: "ab", count: ShotPreviewFile.tokenBytes)
        let whole = try XCTUnwrap(ShotPreviewFile.make(fromBakeFileAt: source, level: .monitor, token: token))
        let out = root.appendingPathComponent("cut.pspv")
        let written = ShotPreviewFile.cut(fromBakeFileAt: source, to: out, level: .monitor, token: token, chunk: 7)
        XCTAssertEqual(written, whole.count)
        XCTAssertGreaterThan(whole.count - ShotPreviewFile.headerBytes, 7, "the payload took more than one buffer")
        XCTAssertEqual(try Data(contentsOf: out), whole)
        XCTAssertNil(ShotPreviewFile.cut(fromBakeFileAt: source, to: out, level: .monitor, token: token, limit: whole.count - 1))
        XCTAssertFalse(exists(out), "past its limit nothing is left")
    }

    // MARK: - Disk

    private struct FixedDisk: DiskSpace {
        let free: Int
        func freeBytes(at url: URL) -> Int? { free }
    }

    /// **Preview bytes are charged to the one disk limit** (`DiskLedger`): the set's distinct bytes (a hold counted
    /// once) are what the ledger holds, the room a write is given is the limit less every other holder, a set past its
    /// room is left partial, and the launch pass counts what survives and sweeps the rest.
    func testPreviewBytesAreChargedToTheDiskLedger() throws {
        let ledger = ShotPreviewLedger.shared
        ledger.replace([:])
        let heldBefore = DiskLedger.shared.heldBytes()
        let pkg = try package("m1")
        let token = try XCTUnwrap(KeptBakes.token(ofPackageAt: pkg))
        let files = bakeFiles([1, 2])
        let frames = [files[0], (frame: 1, source: files[0].source), (frame: 2, source: files[1].source)]
        let record = try XCTUnwrap(ShotPreviews.write(frames, frameCount: 3, package: pkg, token: token, room: .max / 2))
        let set = ShotPreviews.setURL(package: pkg, token: token)
        XCTAssertEqual(record.frames, [0, 1, 2])
        XCTAssertEqual(record.bytes, size(ShotPreviews.frameURL(0, in: set)) + size(ShotPreviews.frameURL(2, in: set)),
                       "the hold's clone is not counted")
        XCTAssertEqual(ledger.bytes(of: pkg), record.bytes)
        XCTAssertEqual(DiskLedger.shared.heldBytes() - heldBefore, record.bytes, "held in the one limit")

        BakeDiskLimit.disk = FixedDisk(free: 64 * 1024 * 1024 * 1024)
        let limit = try XCTUnwrap(BakeDiskLimit.sharedLimit(at: pkg))
        XCTAssertEqual(ledger.room(for: pkg), limit - DiskLedger.shared.heldBytes(excluding: ledger),
                       "its room: the limit less every other holder")
        BakeDiskLimit.disk = FixedDisk(free: 0)
        XCTAssertEqual(ledger.room(for: pkg), 0, "below the reserve, no room")

        let tight = try package("m2")
        let partial = try XCTUnwrap(ShotPreviews.write(frames, frameCount: 3, package: tight,
                                                       token: try XCTUnwrap(KeptBakes.token(ofPackageAt: tight)),
                                                       room: size(ShotPreviews.frameURL(0, in: set))))
        XCTAssertEqual(partial.frames, [0, 1], "past its room the set is partial")
        guard case .partial = ShotPreviews.status(of: tight) else { return XCTFail("partial is R3's to finish") }

        let stale = try package("m3")
        let staleToken = try XCTUnwrap(KeptBakes.token(ofPackageAt: stale))
        try ShotPreviews.write(frames, frameCount: 3, package: stale, token: staleToken, room: .max / 2)
        try rewriteManifest(stale, "m3 saved again")
        ledger.replace([:])
        ShotPreviews.launchPass(packages: [pkg, tight, stale], keeping: true, limit: .max / 2)
        XCTAssertFalse(exists(previewFolder(stale)), "a set no manifest asks for is swept")
        XCTAssertEqual(ledger.bytes(of: pkg), record.bytes, "counted at launch")
        XCTAssertEqual(ledger.totalBytes, record.bytes + partial.bytes)
        ShotPreviews.launchPass(packages: [pkg, tight], keeping: false, limit: .max / 2)
        XCTAssertFalse(exists(previewFolder(pkg)), "Off: every preview goes at launch")
        XCTAssertEqual(ledger.totalBytes, 0)
    }
}
