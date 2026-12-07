import XCTest

/// **A shot's own sound, saved and opened** — FILM_AND_SOUND.md §2.6 and §6's F4a: `ProjectManifest.soundTracks`,
/// the package's `audio/` folder (`ProjectPackageLayout.Role.sound`), and Add → Import Sound's verb
/// (`SoundImport`, `CanvasManager.importSound`).
///
/// The gate's two required checks are here: a package an older build wrote opens unchanged and saves with no
/// sound key and no `audio/` folder; and a sound round-trips with its file. The third, "a sound edit dirties no
/// frame", is `FrameBakerLogicTests.testASoundEditDirtiesNoFrame`, beside the bake's other dirtiness pins.
@MainActor
final class SoundDocumentLogicTests: XCTestCase {

    private var root: URL!
    private var imports: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sound-document-tests-\(UUID().uuidString)", isDirectory: true)
        imports = root.appendingPathComponent("SoundImports", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectBackupManager.rootDirectoryOverride = root
        SoundImport.directoryOverride = imports
    }

    override func tearDownWithError() throws {
        ProjectBackupManager.rootDirectoryOverride = nil
        SoundImport.directoryOverride = nil
        try? FileManager.default.removeItem(at: root)
        root = nil
    }

    // MARK: - Fixtures

    private func fixtureWAV() throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sound-sine440-1s", withExtension: "wav"),
                      "The fixture must be in the test bundle's resources (project.pbxproj)")
    }

    /// A manager whose transport plays nothing: a fake device and decoder, so a test that places sound hears
    /// none and starts no real device.
    private func silentManager() -> CanvasManager {
        let manager = CanvasFixture.manager()
        manager.sound = SoundTransport(makeOutput: { FakeSoundOutput(format: SoundFormat(sampleRate: 48_000, channels: 2),
                                                                     maximumFramesPerRender: 512) },
                                       decoder: FakeSoundDecoder(files: [:]),
                                       scheduler: Scheduler(executor: VirtualExecutor(),
                                                            machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4)))
        return manager
    }

    private func saveAndWait(_ manager: CanvasManager, to url: URL) -> SaveDecision {
        let finished = expectation(description: "ProjectStore.save completion")
        let decision = ProjectStore.save(manager, to: url, intent: .artist) { _ in finished.fulfill() }
        if decision == .ask { finished.fulfill() }
        wait(for: [finished], timeout: 30)
        return decision
    }

    private func manifestKeys(_ package: URL) throws -> Set<String> {
        let data = try Data(contentsOf: package.appendingPathComponent("manifest.json"))
        return Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
    }

    private func audioDirectory(_ package: URL) -> URL { package.appendingPathComponent("audio", isDirectory: true) }

    // MARK: - The manifest

    /// **Absent is "no sound", both ways**: a manifest with no sound writes no key (so every package without
    /// sound stays byte-for-byte the manifest it was), and a manifest with sound decodes to the same tracks.
    func testTheManifestWritesSoundOnlyWhenThereIsSomeAndReadsItBack() throws {
        var manifest = ProjectManifest(id: UUID(), name: "Shot", canvasWidth: 100, canvasHeight: 80, fps: 24, layers: [],
                                       modifiedAt: Date(timeIntervalSinceReferenceDate: 0))
        let silent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest)) as? [String: Any])
        XCTAssertNil(silent["soundTracks"], "no sound writes no key")

        manifest.soundTracks = [SoundTrack(name: "Sound 1", volume: -2, isSolo: true, clips: [
            SoundClip(asset: SoundAssetID("A_sound.wav"), start: SourceTime(value: 37, timescale: 1), sourceIn: .zero,
                      sourceOut: SourceTime(value: 3, timescale: 2), gain: -6,
                      fadeIn: SourceTime(value: 1, timescale: 10), fadeOut: .zero)])]
        let data = try JSONEncoder().encode(manifest)
        XCTAssertNotNil(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])["soundTracks"])
        XCTAssertEqual(try JSONDecoder().decode(ProjectManifest.self, from: data).soundTracks, manifest.soundTracks)
    }

    /// **A present key that is not a list of tracks is damage, not "no sound"** (AGENTS: never a default that
    /// reads unreadable data as empty).
    func testAMalformedSoundKeyIsRefusedRatherThanReadAsSilence() throws {
        let manifest = ProjectManifest(id: UUID(), name: "Shot", canvasWidth: 100, canvasHeight: 80, fps: 24, layers: [],
                                       modifiedAt: Date(timeIntervalSinceReferenceDate: 0))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest)) as? [String: Any])
        json["soundTracks"] = NSNull()
        let data = try JSONSerialization.data(withJSONObject: json)
        XCTAssertThrowsError(try JSONDecoder().decode(ProjectManifest.self, from: data))
    }

    // MARK: - The package

    /// **A package an older build wrote opens unchanged** — the AGENTS round-trip rule against
    /// `text-old-product-75365af5.paintproj`, the exact output of an earlier product: it opens with no sound,
    /// and a save writes no sound key and no `audio/` folder, and opens again the same.
    func testAPackageAnOlderBuildWroteOpensWithNoSoundAndSavesWithoutAnyNewKeyOrFolder() throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "text-old-product-75365af5", withExtension: "paintproj"))
        let package = ProjectStore.createNewProjectURL(name: "Older")
        try FileManager.default.copyItem(at: fixture, to: package)
        XCTAssertFalse(try manifestKeys(package).contains("soundTracks"), "PREMISE: the older build wrote no sound key")

        let opened = try XCTUnwrap(ProjectStore.load(from: package))
        XCTAssertEqual(opened.soundTracks, [])
        XCTAssertFalse(opened.loadDamage.isDamaged)
        let layers = opened.layers.map(\.id)
        let cels = opened.layers.map { $0.cels.map(\.id) }

        XCTAssertEqual(saveAndWait(opened, to: package), .write)
        XCTAssertFalse(try manifestKeys(package).contains("soundTracks"), "no sound, no key")
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioDirectory(package).path), "no sound, no folder")
        let again = try XCTUnwrap(ProjectStore.load(from: package))
        XCTAssertEqual(again.soundTracks, [])
        XCTAssertEqual(again.layers.map(\.id), layers)
        XCTAssertEqual(again.layers.map { $0.cels.map(\.id) }, cels)
    }

    /// **A sound round-trips with its file**: saved, the file is in `audio/` byte for byte and the manifest
    /// holds the track; opened, the clip reads its file from the package. A second save after the import's
    /// staged copy is gone still carries the file (copied out of the live package before the swap).
    func testASoundIsSavedWithItsFileInAudioAndOpensFromThePackage() throws {
        let manager = silentManager()
        let staged = try SoundImport.stage(try fixtureWAV(), decoder: AppleSoundDecoder())
        XCTAssertTrue(manager.placeImportedSound(staged, at: 4))
        let package = ProjectStore.createNewProjectURL(name: "WithSound")
        XCTAssertEqual(saveAndWait(manager, to: package), .write)

        let saved = audioDirectory(package).appendingPathComponent(staged.asset.fileName)
        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: try fixtureWAV()), "the file is copied whole")
        XCTAssertTrue(try manifestKeys(package).contains("soundTracks"))

        try FileManager.default.removeItem(at: staged.file)
        let opened = try XCTUnwrap(ProjectStore.load(from: package))
        XCTAssertEqual(opened.soundTracks, manager.soundTracks)
        XCTAssertEqual(opened.soundFileURL(staged.asset)?.standardizedFileURL.path, saved.standardizedFileURL.path,
                       "an opened clip reads its file from the package's audio/")

        XCTAssertEqual(saveAndWait(opened, to: package), .write)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path), "a second save keeps the file it holds")
        XCTAssertEqual(try XCTUnwrap(ProjectStore.load(from: package)).soundTracks, manager.soundTracks)
    }

    /// **A clip whose file is in neither place is kept, not dropped**: the save writes the track (the artist's
    /// placement survives) and no file; play then says the file is missing (F3's notice).
    func testAClipWhoseFileIsGoneIsKeptAndSavedWithoutAFile() throws {
        let manager = silentManager()
        let lost = SoundImport.Staged(asset: SoundAssetID("lost.wav"), file: root.appendingPathComponent("lost.wav"),
                                      duration: SourceTime(value: 1, timescale: 1))
        XCTAssertTrue(manager.placeImportedSound(lost, at: 0))
        XCTAssertEqual(manager.soundFilesForSave(), [:], "nothing to copy")
        let package = ProjectStore.createNewProjectURL(name: "Lost")
        XCTAssertEqual(saveAndWait(manager, to: package), .write)
        XCTAssertEqual(try XCTUnwrap(ProjectStore.load(from: package)).soundTracks, manager.soundTracks)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioDirectory(package).path))
    }

    // MARK: - Import

    /// **The file is copied whole and measured in its own samples.** The fixture is 44 100 frames at 44.1 kHz:
    /// read at the probe's 48 kHz it would count 48 000 and measure 1.088 s, so the second open at the file's
    /// own rate is what makes it exactly one second.
    func testAnImportIsStagedWholeAndMeasuredInTheFilesOwnSamples() throws {
        let picked = try fixtureWAV()
        let staged = try SoundImport.stage(picked, decoder: AppleSoundDecoder())
        XCTAssertEqual(staged.duration, SourceTime(value: 1, timescale: 1))
        XCTAssertEqual(staged.file.deletingLastPathComponent().standardizedFileURL.path, imports.standardizedFileURL.path)
        XCTAssertEqual(try Data(contentsOf: staged.file), try Data(contentsOf: picked))
        XCTAssertTrue(staged.asset.fileName.hasSuffix("_sound.wav"), staged.asset.fileName)
        XCTAssertNotEqual(try SoundImport.stage(picked, decoder: AppleSoundDecoder()).asset, staged.asset,
                          "two imports of one file never share a name")
    }

    /// The length is the file's own frames over its own rate, through the decoder seam: a decoder whose file is
    /// at 22 050 Hz reports 55 125 frames there — two and a half seconds — and three times that at the probe.
    func testTheLengthIsReadAtTheFilesOwnRate() throws {
        let file = root.appendingPathComponent("any.caf")
        let decoder = OwnRateDecoder(rate: 22_050, frames: 55_125)
        XCTAssertEqual(try SoundImport.duration(of: file, decoder: decoder), SourceTime(value: 5, timescale: 2))
        XCTAssertEqual(decoder.opened, [SoundImport.probeFormat, SoundFormat(sampleRate: 22_050, channels: 2)])
    }

    /// **A file that is not sound is refused and leaves nothing staged** — never imported as silence.
    func testAFileThatIsNotSoundIsRefusedAndLeavesNothingBehind() throws {
        let notSound = root.appendingPathComponent("notes.wav")
        try Data("not a sound".utf8).write(to: notSound)
        XCTAssertThrowsError(try SoundImport.stage(notSound, decoder: AppleSoundDecoder())) {
            XCTAssertEqual($0 as? SoundImport.Failure, .unreadable)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: imports.path), [])
        XCTAssertThrowsError(try SoundImport.duration(of: notSound, decoder: OwnRateDecoder(rate: 44_100, frames: 0))) {
            XCTAssertEqual($0 as? SoundImport.Failure, .empty)
        }
    }

    /// **Add → Import Sound, end to end through its verb**: the file lands on a track of its own starting on the
    /// frame the playhead was on, reads from its staged copy, and is one undo step.
    func testImportPlacesTheWholeFileAtThePlayheadOnATrackOfItsOwnAsOneUndoStep() throws {
        let manager = silentManager()
        CanvasFixture.setCelLayout(manager, layerIndex: 0, [(start: 0, length: 24)])
        manager.currentFrame = 5
        let existing = SoundTrack(name: "Sound 1", clips: [
            SoundClip(asset: SoundAssetID("other.wav"), start: .zero, sourceIn: .zero, sourceOut: SourceTime(value: 1, timescale: 1))])
        manager.soundTracks = [existing]

        let landed = expectation(description: "import landed")
        var result: Bool?
        manager.importSound(at: try fixtureWAV()) { result = $0; landed.fulfill() }
        wait(for: [landed], timeout: 30)
        XCTAssertEqual(result, true)

        XCTAssertEqual(manager.soundTracks.count, 2)
        XCTAssertEqual(manager.soundTracks[0], existing, "an import never lands on a track already there")
        let track = manager.soundTracks[1]
        XCTAssertEqual(track.name, "Sound 2")
        let clip = try XCTUnwrap(track.clips.first)
        XCTAssertEqual(track.clips.count, 1)
        XCTAssertEqual(clip.start, SourceTime(value: 5, timescale: 1), "it starts on the playhead's frame")
        XCTAssertEqual(clip.sourceIn, .zero)
        XCTAssertEqual(clip.sourceOut, SourceTime(value: 1, timescale: 1), "the whole file")
        XCTAssertEqual(manager.soundFileURL(clip.asset)?.deletingLastPathComponent().standardizedFileURL.path,
                       imports.standardizedFileURL.path, "unsaved, it reads from its staged copy")

        manager.undo()
        XCTAssertEqual(manager.soundTracks, [existing], "one undo takes the import back")
        manager.redo()
        XCTAssertEqual(manager.soundTracks.count, 2)
        XCTAssertEqual(manager.soundTracks[1].clips.first?.asset, clip.asset)
    }

    /// A refused import answers false and places nothing.
    func testARefusedImportAnswersFalseAndPlacesNothing() throws {
        let manager = silentManager()
        let notSound = root.appendingPathComponent("notes.mp3")
        try Data("not a sound".utf8).write(to: notSound)
        let landed = expectation(description: "import answered")
        var result: Bool?
        manager.importSound(at: notSound) { result = $0; landed.fulfill() }
        wait(for: [landed], timeout: 30)
        XCTAssertEqual(result, false)
        XCTAssertEqual(manager.soundTracks, [])
    }
}

/// A decoder over one file at `rate`: what it reports for any format is that file resampled, as
/// `AppleSoundDecoder` does, and it remembers every format it was asked to open at.
private final class OwnRateDecoder: SoundDecoder {
    let rate: Int
    let frames: Int64
    private(set) var opened: [SoundFormat] = []

    init(rate: Int, frames: Int64) {
        self.rate = rate
        self.frames = frames
    }

    func open(_ file: URL, as format: SoundFormat) throws -> any SoundSource {
        opened.append(format)
        return Source(sourceFormat: SoundFormat(sampleRate: rate, channels: 1), format: format,
                      frameCount: frames * Int64(format.sampleRate) / Int64(rate))
    }

    private final class Source: SoundSource {
        let sourceFormat: SoundFormat
        let format: SoundFormat
        let frameCount: Int64

        init(sourceFormat: SoundFormat, format: SoundFormat, frameCount: Int64) {
            self.sourceFormat = sourceFormat
            self.format = format
            self.frameCount = frameCount
        }

        func read(from start: Int64, count: Int, into samples: UnsafeMutablePointer<Float>) throws -> Int { 0 }
    }
}
