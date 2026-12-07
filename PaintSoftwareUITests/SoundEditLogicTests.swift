import XCTest

/// **The shot's sound rows, edited** — FILM_AND_SOUND.md §3.3 and §6's F4b: `SoundEdit`'s move, crop, split,
/// delete, volume and fades; `CanvasManager`'s verbs as one undo step each; F4a's hand-off rule (a deleted clip's
/// file stays in `audio/` while an undo step names it); and the waveform read.
@MainActor
final class SoundEditLogicTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sound-edit-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectBackupManager.rootDirectoryOverride = root
        SoundImport.directoryOverride = root.appendingPathComponent("SoundImports", isDirectory: true)
    }

    override func tearDownWithError() throws {
        ProjectBackupManager.rootDirectoryOverride = nil
        SoundImport.directoryOverride = nil
        try? FileManager.default.removeItem(at: root)
        root = nil
    }

    // MARK: - Fixtures

    private let fps = 24
    private let a = UUID(), b = UUID(), rowID = UUID()

    private func seconds(_ value: Int64, _ timescale: Int32 = 1) -> SourceTime { SourceTime(value: value, timescale: timescale) }
    private func frames(_ value: Int64) -> SourceTime { SourceTime(value: value, timescale: 1) }

    /// One row: clip `a` on frames 10–34 (one second of a 4 s file, from 1 s in), clip `b` on 50–74.
    private func row() -> [SoundTrack] {
        [SoundTrack(id: rowID, name: "Sound 1", clips: [
            SoundClip(id: a, asset: SoundAssetID("a.wav"), start: frames(10), sourceIn: seconds(1), sourceOut: seconds(2)),
            SoundClip(id: b, asset: SoundAssetID("b.wav"), start: frames(50), sourceIn: .zero, sourceOut: seconds(1))])]
    }

    private func clip(_ id: UUID, _ tracks: [SoundTrack]) throws -> SoundClip {
        try XCTUnwrap(SoundEdit.clip(id, in: tracks))
    }

    private func fixtureWAV() throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sound-sine440-1s", withExtension: "wav"))
    }

    private func silentManager() -> CanvasManager {
        let manager = CanvasFixture.manager()
        manager.sound = SoundTransport(makeOutput: { FakeSoundOutput(format: SoundFormat(sampleRate: 48_000, channels: 2),
                                                                     maximumFramesPerRender: 512) },
                                       decoder: FakeSoundDecoder(files: [:]),
                                       scheduler: Scheduler(executor: VirtualExecutor(),
                                                            machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4)))
        return manager
    }

    private func importAndWait(_ manager: CanvasManager, _ file: URL) {
        let landed = expectation(description: "import landed")
        manager.importSound(at: file) { XCTAssertTrue($0, "the fixture imports"); landed.fulfill() }
        wait(for: [landed], timeout: 30)
    }

    // MARK: - Move

    func testAMoveLandsOnTheFrameAndStopsAtFrameZeroAndAtTheNeighbour() throws {
        XCTAssertEqual(try clip(a, SoundEdit.moving(a, toStartFrame: 20, in: row(), fps: fps)).start, frames(20))
        XCTAssertEqual(try clip(a, SoundEdit.moving(a, toStartFrame: -5, in: row(), fps: fps)).start, .zero,
                       "never before frame 0")
        XCTAssertEqual(try clip(a, SoundEdit.moving(a, toStartFrame: 40, in: row(), fps: fps)).start, frames(26),
                       "it stops with its end on b's start (50 − 24)")
        XCTAssertEqual(try clip(b, SoundEdit.moving(b, toStartFrame: 0, in: row(), fps: fps)).start, frames(34),
                       "it stops with its start on a's end (10 + 24)")
        XCTAssertEqual(try clip(b, SoundEdit.moving(b, toStartFrame: 900, in: row(), fps: fps)).start, frames(900),
                       "nothing to the right of the last clip")
        let moved = SoundEdit.moving(a, toStartFrame: 20, in: row(), fps: fps)
        XCTAssertEqual(try clip(a, moved).sourceIn, seconds(1), "a move plays the same sound")
        XCTAssertEqual(try clip(a, moved).sourceOut, seconds(2))
    }

    // MARK: - Crop

    func testAHeadCropMovesTheInPointWithTheEdgeAndStopsAtTheFileTheNeighbourAndOneFrame() throws {
        let cropped = try clip(a, SoundEdit.croppingHead(a, toStartFrame: 16, in: row(), fps: fps))
        XCTAssertEqual(cropped.start, frames(16))
        XCTAssertEqual(cropped.sourceIn, seconds(5, 4), "six frames at 24 fps is a quarter second later in the file")
        XCTAssertEqual(cropped.sourceOut, seconds(2), "the tail stays put")

        let outward = try clip(a, SoundEdit.croppingHead(a, toStartFrame: 0, in: row(), fps: fps))
        XCTAssertEqual(outward.start, .zero, "pulled out to frame 0: the file has a second before the clip's in-point")
        XCTAssertEqual(outward.sourceIn, seconds(7, 12), "ten frames earlier in the file")

        var late = row()
        late[0].clips[0].start = frames(100)
        late[0].clips[0].sourceIn = seconds(1, 2)
        late[0].clips.remove(at: 1)
        let toFile = try clip(a, SoundEdit.croppingHead(a, toStartFrame: 0, in: late, fps: fps))
        XCTAssertEqual(toFile.start, frames(88), "it stops at the file's first sample, 12 frames back")
        XCTAssertEqual(toFile.sourceIn, .zero)

        let onB = try clip(b, SoundEdit.croppingHead(b, toStartFrame: 20, in: {
            var r = row(); r[0].clips[1].sourceIn = seconds(3); r[0].clips[1].sourceOut = seconds(4); return r }(), fps: fps))
        XCTAssertEqual(onB.start, frames(34), "it stops at a's end")

        let tight = try clip(a, SoundEdit.croppingHead(a, toStartFrame: 60, in: row(), fps: fps))
        XCTAssertEqual(tight.start, frames(33), "never shorter than one frame")
    }

    func testATailCropStopsAtTheNeighbourAndAtTheFileOnceItsLengthIsKnown() throws {
        let shorter = try clip(a, SoundEdit.croppingTail(a, toEndFrame: 22, in: row(), fps: fps, fileDuration: nil))
        XCTAssertEqual(shorter.sourceOut, seconds(3, 2), "twelve frames is half a second of the file")
        XCTAssertEqual(shorter.start, frames(10))

        XCTAssertEqual(try clip(a, SoundEdit.croppingTail(a, toEndFrame: 45, in: row(), fps: fps, fileDuration: nil)).sourceOut,
                       seconds(2), "with the file's length unknown a crop only shortens")
        XCTAssertEqual(try clip(a, SoundEdit.croppingTail(a, toEndFrame: 45, in: row(), fps: fps, fileDuration: seconds(4))).sourceOut,
                       seconds(59, 24), "out to frame 45: 35 frames of file from 1 s in")
        XCTAssertEqual(try clip(a, SoundEdit.croppingTail(a, toEndFrame: 90, in: row(), fps: fps, fileDuration: seconds(4))).sourceOut,
                       seconds(8, 3), "it stops on b's start (frame 50)")
        XCTAssertEqual(try clip(b, SoundEdit.croppingTail(b, toEndFrame: 900, in: row(), fps: fps, fileDuration: seconds(3, 2))).sourceOut,
                       seconds(3, 2), "and at the file's last sample")
        XCTAssertEqual(try clip(a, SoundEdit.croppingTail(a, toEndFrame: 0, in: row(), fps: fps, fileDuration: nil)).sourceOut,
                       seconds(25, 24), "never shorter than one frame")
    }

    func testACropShortensFadesThatNoLongerFit() throws {
        var tracks = row()
        tracks[0].clips[0].fadeIn = seconds(1, 2)
        tracks[0].clips[0].fadeOut = seconds(1, 2)
        let cropped = try clip(a, SoundEdit.croppingTail(a, toEndFrame: 22, in: tracks, fps: fps, fileDuration: nil))
        XCTAssertEqual(cropped.fadeIn, seconds(1, 2))
        XCTAssertEqual(cropped.fadeOut, .zero, "the fade in has the half second the clip has left")
    }

    // MARK: - Split and delete

    func testASplitPlaysExactlyWhatTheClipDidAndKeepsEachFadeOnItsOwnEnd() throws {
        var tracks = row()
        tracks[0].clips[0].fadeIn = seconds(1, 10)
        tracks[0].clips[0].fadeOut = seconds(1, 5)
        tracks[0].clips[0].gain = -3
        let whole = try clip(a, tracks)
        XCTAssertFalse(SoundEdit.canSplit(a, atFrame: 10, in: tracks, fps: fps), "not on the head")
        XCTAssertFalse(SoundEdit.canSplit(a, atFrame: 34, in: tracks, fps: fps), "not on the tail")
        XCTAssertTrue(SoundEdit.canSplit(a, atFrame: 22, in: tracks, fps: fps))

        let second = UUID()
        let split = SoundEdit.splitting(a, atFrame: 22, in: tracks, fps: fps, newID: second)
        XCTAssertEqual(split[0].clips.map(\.id), [a, second, b], "the new half follows the old one in the row")
        let head = try clip(a, split), tail = try clip(second, split)
        XCTAssertEqual(head.sourceOut, seconds(3, 2))
        XCTAssertEqual(tail.sourceIn, seconds(3, 2), "the two halves meet on one instant of the file")
        XCTAssertEqual(tail.start, frames(22))
        XCTAssertEqual(tail.sourceOut, whole.sourceOut)
        XCTAssertEqual([head.fadeIn, head.fadeOut, tail.fadeIn, tail.fadeOut], [seconds(1, 10), .zero, .zero, seconds(1, 5)])
        XCTAssertEqual(tail.gain, -3)
        XCTAssertEqual(tail.asset, whole.asset)

        let rate = 48_000
        let spans = [head, tail].map { $0.span(fps: fps, sampleRate: rate, trackGain: 1) }
        let original = whole.span(fps: fps, sampleRate: rate, trackGain: 1)
        XCTAssertEqual(spans[0].timelineStart, original.timelineStart)
        XCTAssertEqual(spans[0].timelineStart + spans[0].length, spans[1].timelineStart, "no gap and no overlap")
        XCTAssertEqual(spans[1].sourceStart, spans[0].sourceStart + spans[0].length, "every sample once")
        XCTAssertEqual(spans[0].length + spans[1].length, original.length)
        XCTAssertEqual(SoundEdit.splitting(a, atFrame: 10, in: tracks, fps: fps), tracks, "a refused split changes nothing")
    }

    func testDeletingARowsLastClipRemovesTheRow() {
        let once = SoundEdit.deleting(a, in: row())
        XCTAssertEqual(once.count, 1)
        XCTAssertEqual(once[0].clips.map(\.id), [b])
        XCTAssertEqual(SoundEdit.deleting(b, in: once), [], "no empty row is kept")
        XCTAssertEqual(SoundEdit.deleting(UUID(), in: row()), row())
    }

    // MARK: - Volume and fades

    func testVolumeAndFadesAreKeptInRange() throws {
        XCTAssertEqual(try clip(a, SoundEdit.settingGain(a, to: -6, in: row())).gain, -6)
        XCTAssertEqual(try clip(a, SoundEdit.settingGain(a, to: 30, in: row())).gain, SoundEdit.gainRange.upperBound)
        XCTAssertEqual(try clip(a, SoundEdit.settingGain(a, to: -99, in: row())).gain, SoundEdit.gainRange.lowerBound)
        let faded = try clip(a, SoundEdit.settingFades(a, fadeIn: 0.25, fadeOut: 0.5, in: row()))
        XCTAssertEqual([faded.fadeIn, faded.fadeOut], [seconds(1, 4), seconds(1, 2)])
        let long = try clip(a, SoundEdit.settingFades(a, fadeIn: 0.8, fadeOut: 0.8, in: row()))
        XCTAssertEqual([long.fadeIn, long.fadeOut], [seconds(4, 5), seconds(1, 5)], "together never longer than the clip")
    }

    // MARK: - The verbs, undo and selection

    func testADragIsOneUndoStepComputedFromWhereItBeganAndACancelPutsItBack() throws {
        let manager = silentManager()
        manager.soundTracks = row()
        let steps = manager.history.undoStack.count
        XCTAssertTrue(manager.beginSoundGesture())
        manager.moveSoundClip(a, toStartFrame: 12)
        manager.moveSoundClip(a, toStartFrame: 18)
        XCTAssertEqual(try clip(a, manager.soundTracks).start, frames(18), "absolute, not 12 + 18")
        manager.endSoundGesture(.moveSound)
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "one step for the whole drag")
        manager.undo()
        XCTAssertEqual(manager.soundTracks, row())
        manager.redo()
        XCTAssertEqual(try clip(a, manager.soundTracks).start, frames(18))

        XCTAssertTrue(manager.beginSoundGesture())
        manager.cropSoundClipTail(a, toEndFrame: 30)
        manager.endSoundGesture(.cropSound, cancelled: true)
        XCTAssertEqual(try clip(a, manager.soundTracks).sourceOut, seconds(2), "a cancelled crop changes nothing")
        XCTAssertEqual(manager.history.undoStack.count, steps + 1, "and records nothing")

        // Every verb takes an absolute frame, so only a step that loses something tells the baseline from the
        // last change: a crop that leaves a fade no room, dragged back out in the same gesture.
        var faded = row()
        faded[0].clips[0].fadeIn = seconds(1, 2)
        faded[0].clips[0].fadeOut = seconds(1, 2)
        manager.soundTracks = faded
        XCTAssertTrue(manager.beginSoundGesture())
        manager.cropSoundClipTail(a, toEndFrame: 22)
        XCTAssertEqual(try clip(a, manager.soundTracks).fadeOut, .zero, "PREMISE: half a second leaves the fade out no room")
        manager.cropSoundClipTail(a, toEndFrame: 34)
        XCTAssertEqual(try clip(a, manager.soundTracks).fadeOut, seconds(1, 2), "dragged back out, the fade is the one it began with")
        manager.endSoundGesture(.cropSound, cancelled: true)
    }

    func testSplitAndDeleteAreOneStepEachAndDeletingThePickedClipPutsItsCardAway() throws {
        let manager = silentManager()
        manager.soundTracks = row()
        let steps = manager.history.undoStack.count
        manager.selectSoundClip(a)
        XCTAssertEqual(manager.selectedSoundClipID, a)
        manager.selectSoundClip(UUID())
        XCTAssertNil(manager.selectedSoundClipID, "only a clip that is there can be picked")
        manager.selectSoundClip(a)

        XCTAssertTrue(manager.canSplitSoundClip(a, atFrame: 22))
        manager.splitSoundClip(a, atFrame: 22)
        XCTAssertEqual(manager.soundTracks[0].clips.count, 3)
        manager.deleteSoundClip(a)
        XCTAssertNil(manager.selectedSoundClipID, "its card goes with it")
        XCTAssertEqual(manager.soundTracks[0].clips.count, 2)
        XCTAssertEqual(manager.history.undoStack.count, steps + 2, "one step each")
        manager.undo()
        manager.undo()
        XCTAssertEqual(manager.soundTracks, row())
    }

    // MARK: - F4a's hand-off rule: a file an undo step names is kept

    func testADeletedClipsFileStaysInThePackageWhileItsDeleteCanBeUndone() throws {
        let manager = silentManager()
        let package = root.appendingPathComponent("Shot.paintproj")
        importAndWait(manager, try fixtureWAV())
        let asset = try XCTUnwrap(manager.soundTracks.first?.clips.first?.asset)
        let id = try XCTUnwrap(manager.soundTracks.first?.clips.first?.id)
        manager.deleteSoundClip(id)
        XCTAssertEqual(manager.soundTracks, [], "PREMISE: the clip is gone")
        XCTAssertEqual(manager.soundFilesForSave().keys.sorted { $0.fileName < $1.fileName }, [asset],
                       "the delete's undo step still names the file")
        try save(manager, to: package)
        let saved = package.appendingPathComponent("audio").appendingPathComponent(asset.fileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path), "the file is in the saved package")

        manager.undo()
        XCTAssertEqual(manager.soundTracks.first?.clips.first?.asset, asset)
        let found = try XCTUnwrap(manager.soundFileURL(asset), "the undone clip finds its file")
        XCTAssertTrue(FileManager.default.fileExists(atPath: found.path))

        let reopened = try XCTUnwrap(ProjectStore.load(from: package))
        XCTAssertEqual(reopened.soundTracks, [], "the package was saved with the clip deleted")
        XCTAssertEqual(reopened.soundFilesForSave(), [:], "with no step naming it, the next save lets the file go")
    }

    private func save(_ manager: CanvasManager, to url: URL) throws {
        let finished = expectation(description: "ProjectStore.save completion")
        let decision = ProjectStore.save(manager, to: url, intent: .artist) { _ in finished.fulfill() }
        if decision == .ask { finished.fulfill() }
        wait(for: [finished], timeout: 30)
    }

    // MARK: - Imports land on rows of their own (the gap F4a's mutations found)

    func testASecondImportLandsOnANewRowAndLeavesTheFirstAsItWas() throws {
        let manager = silentManager()
        manager.currentFrame = 3
        importAndWait(manager, try fixtureWAV())
        let first = manager.soundTracks
        XCTAssertEqual(first.count, 1, "PREMISE: the first import made a row")
        manager.currentFrame = 7
        importAndWait(manager, try fixtureWAV())
        XCTAssertEqual(manager.soundTracks.count, 2, "a second import makes a second row")
        XCTAssertEqual(manager.soundTracks[0], first[0], "the first row is untouched")
        XCTAssertEqual(manager.soundTracks.map(\.name), ["Sound 1", "Sound 2"])
        XCTAssertEqual(manager.soundTracks[1].clips.count, 1)
        XCTAssertEqual(manager.soundTracks[1].clips[0].start, frames(7))
        XCTAssertNotEqual(manager.soundTracks[1].clips[0].asset, first[0].clips[0].asset)
    }

    // MARK: - The waveform

    func testTheWaveformIsReadWholeWithTheFilesOwnLength() throws {
        let waveform = try SoundWaveform.read(try fixtureWAV(), decoder: AppleSoundDecoder(), checkpoint: {})
        XCTAssertEqual(waveform.duration, seconds(1))
        XCTAssertEqual(waveform.peaks.count, SoundWaveform.peaksPerSecond, "one column per 1/400 s")
        let loud = try XCTUnwrap(waveform.peak(fromSecond: 0.25, toSecond: 0.75))
        XCTAssertGreaterThan(loud.high, 0.1, "a sine reaches up")
        XCTAssertLessThan(loud.low, -0.1, "and down")
        XCTAssertNil(waveform.peak(fromSecond: 2, toSecond: 3), "nothing past the file")
    }

    func testAnImportedFilesWaveformArrivesOffMainAndLetsACropReachTheFilesEnd() throws {
        let manager = silentManager()
        importAndWait(manager, try fixtureWAV())
        let id = try XCTUnwrap(manager.soundTracks.first?.clips.first?.id)
        let asset = try XCTUnwrap(manager.soundTracks.first?.clips.first?.asset)
        let arrived = expectation(for: NSPredicate { _, _ in manager.soundWaveforms[asset] != nil }, evaluatedWith: nil)
        wait(for: [arrived], timeout: 30)
        XCTAssertEqual(manager.soundFileDuration(of: id), seconds(1))

        XCTAssertTrue(manager.beginSoundGesture())
        manager.cropSoundClipTail(id, toEndFrame: 12)
        manager.endSoundGesture(.cropSound)
        XCTAssertTrue(manager.beginSoundGesture())
        manager.cropSoundClipTail(id, toEndFrame: 200)
        manager.endSoundGesture(.cropSound)
        XCTAssertEqual(manager.soundTracks.first?.clips.first?.sourceOut, seconds(1), "out to the file's last sample")
    }
}
