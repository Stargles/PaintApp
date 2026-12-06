import XCTest

/// **`Film.paintfilm` on disk** (FILM_AND_SOUND.md §2.6, F5): save and load round-trip, a damaged film
/// fails loudly, every save keeps a version, delete is Recently Deleted, a film is never a folder tile, and
/// the id index finds a duplicated folder's own shots. Run against a per-test library root
/// (`ProjectBackupManager.rootDirectoryOverride`).
final class FilmStoreLogicTests: XCTestCase {
    private typealias F = FilmFixtures
    private var root: URL!
    private var projects: URL { ProjectBackupManager.projectsDirectory }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("film-store-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectBackupManager.rootDirectoryOverride = root
        ProjectBackupManager.trashRetentionInterval = 7 * 24 * 60 * 60
    }

    override func tearDownWithError() throws {
        ProjectBackupManager.rootDirectoryOverride = nil
        try? FileManager.default.removeItem(at: root)
        root = nil
    }

    // MARK: Fixtures

    private func folder(_ path: String) throws -> URL {
        let url = projects.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func writeShot(_ name: String, id: UUID = UUID(), in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("\(name).paintproj", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let manifest = ProjectManifest(id: id, name: name, canvasWidth: 64, canvasHeight: 64, fps: 12,
                                       layers: [], modifiedAt: Date())
        try JSONEncoder().encode(manifest).write(to: url.appendingPathComponent("manifest.json"))
        return url
    }

    private func soundFile(_ name: String, bytes: UInt8 = 7) throws -> URL {
        let url = root.appendingPathComponent("import-\(UUID().uuidString)-\(name)")
        try Data(repeating: bytes, count: 32).write(to: url)
        return url
    }

    /// A film with a shot, a gap and an attached sound, every field off its default.
    private func richFilm() throws -> FilmEdit {
        let a = F.clip(F.shot(10, fps: 12, hint: "Sub/A.paintproj"), in: 1, out: 8)
        var film = F.film([a, ShotClip(source: .gap(frames: 3))], rate: 24)
        film.delivery = DeliverySize(width: 3840, height: 2160, fit: .fill)
        film.sound[0].volume = -6
        film.sound[0].isSolo = true
        var s = F.sound(at: SourceTime(value: 7, timescale: 2), file: "bang.wav")
        s.gain = -3
        s.fadeIn = SourceTime(value: 1, timescale: 4)
        try film.insertSound(s, intoTrack: film.sound[0].id)
        try film.addSoundTrack(SoundTrack(name: "Music", isMuted: true))
        return film
    }

    private func editJSON(_ package: URL, _ edit: (inout [String: Any]) -> Void) throws {
        let url = package.appendingPathComponent(FilmStore.filmFileName)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        edit(&json)
        try JSONSerialization.data(withJSONObject: json).write(to: url)
    }

    // MARK: Save and load

    func testSaveAndLoadRoundTripTheFilmAndItsSound() throws {
        let scene = try folder("Scene")
        let package = FilmStore.packageURL(inFolder: scene)
        let film = try richFilm()
        try FilmStore.save(film, to: package, importing: ["bang.wav": try soundFile("bang.wav")], stash: .sessionStart)
        XCTAssertEqual(try FilmStore.load(from: package), film)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent("audio/bang.wav")), Data(repeating: 7, count: 32))
        XCTAssertEqual(FilmStore.filmID(at: package), film.id)

        var next = film
        next.name = "Scene, recut"
        try FilmStore.save(next, to: package, stash: .rolling)
        XCTAssertEqual(try FilmStore.load(from: package), next, "a sound already in the package is kept by the next save")

        try next.deleteSound(next.sound[0].clips[0].id)
        try FilmStore.save(next, to: package, stash: .rolling)
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.appendingPathComponent("audio/bang.wav").path),
                       "a sound no clip names is left out of the new package")
        XCTAssertEqual(try FilmStore.load(from: package), next)

        XCTAssertThrowsError(try FilmStore.save(try richFilm(), to: package, stash: .rolling)) {
            XCTAssertEqual($0 as? FilmStore.Failure, .missingSound("bang.wav"))
        }
        XCTAssertEqual(try FilmStore.load(from: package), next, "a refused save leaves the live film alone")
    }

    func testAFilmThatCannotBeReadFailsLoudly() throws {
        let package = FilmStore.packageURL(inFolder: try folder("Scene"))
        let film = try richFilm()
        try FilmStore.save(film, to: package, importing: ["bang.wav": try soundFile("bang.wav")], stash: .sessionStart)

        try editJSON(package) { $0["format"] = 2 }
        XCTAssertThrowsError(try FilmStore.load(from: package)) { XCTAssertEqual($0 as? FilmStore.Failure, .unknownFormat(2)) }
        try editJSON(package) { $0["format"] = FilmStore.format }
        XCTAssertNoThrow(try FilmStore.load(from: package))

        try editJSON(package) { json in
            var body = json["film"] as! [String: Any]
            body["picture"] = []
            json["film"] = body
        }
        XCTAssertThrowsError(try FilmStore.load(from: package), "a sound stuck to a clip that is not there") {
            guard case .invalid? = $0 as? FilmStore.Failure else { return XCTFail("\($0)") }
        }

        try FilmStore.save(film, to: package, stash: .rolling)
        try FileManager.default.removeItem(at: package.appendingPathComponent("audio/bang.wav"))
        XCTAssertThrowsError(try FilmStore.load(from: package)) { XCTAssertEqual($0 as? FilmStore.Failure, .missingSound("bang.wav")) }

        var hostile = F.film([F.clip(F.shot(3))])
        try hostile.insertSound(F.sound(at: .zero, file: "../escape.wav"), intoTrack: hostile.sound[0].id)
        XCTAssertThrowsError(try FilmStore.save(hostile, to: package, stash: .rolling)) {
            XCTAssertEqual($0 as? FilmStore.Failure, .invalid("sound file name \"../escape.wav\""))
        }
        try Data("{".utf8).write(to: package.appendingPathComponent(FilmStore.filmFileName))
        XCTAssertThrowsError(try FilmStore.load(from: package)) {
            guard case .unreadable? = $0 as? FilmStore.Failure else { return XCTFail("\($0)") }
        }
    }

    // MARK: Versions

    func testEachSaveKeepsAVersionThatRestores() throws {
        let package = FilmStore.packageURL(inFolder: try folder("Scene"))
        let first = F.film([F.clip(F.shot(10))])
        var second = first
        second.name = "Second"
        var third = first
        third.name = "Third"
        try FilmStore.save(first, to: package, stash: .sessionStart)
        try FilmStore.save(second, to: package, stash: .sessionStart)
        try FilmStore.save(third, to: package, stash: .rolling)

        let versions = FilmStore.versions(of: package)
        XCTAssertEqual(versions.count, 3)
        XCTAssertEqual(Set(versions.map(\.label)), ["Last saved state", "Before save", "Before last save"])
        XCTAssertEqual(versions.first?.isLatest, true)
        let byLabel = Dictionary(uniqueKeysWithValues: versions.map { ($0.label, $0.url) })
        XCTAssertEqual(try FilmStore.load(from: XCTUnwrap(byLabel["Last saved state"])), third)
        XCTAssertEqual(try FilmStore.load(from: XCTUnwrap(byLabel["Before last save"])), second)
        XCTAssertEqual(try FilmStore.load(from: XCTUnwrap(byLabel["Before save"])), first)

        try FilmStore.restoreVersion(at: XCTUnwrap(byLabel["Before save"]), to: package)
        XCTAssertEqual(try FilmStore.load(from: package), first)
        let replaced = try XCTUnwrap(FilmStore.trashedFilms().first)
        XCTAssertTrue(replaced.url.lastPathComponent.contains("__replaced__"))
        XCTAssertEqual(try FilmStore.load(from: replaced.url), third, "the film a restore replaced is in Recently Deleted")
    }

    // MARK: The gallery

    /// A film package is not a folder the artist made: no folder tile, no project count, no walk into it —
    /// and deleting its folder takes it to Recently Deleted with the shots.
    func testAFilmIsNeverAFolderAndGoesWithItsFolder() throws {
        let scene = try folder("Scene")
        try writeShot("Shot", in: scene)
        try FilmStore.save(F.film([F.clip(F.shot(4))]), to: FilmStore.packageURL(inFolder: scene), stash: .sessionStart)
        try FileManager.default.createDirectory(at: FilmStore.packageURL(inFolder: scene).appendingPathComponent("peaks/nested.paintproj"),
                                                withIntermediateDirectories: true)

        XCTAssertEqual(ProjectBackupManager.subfolders(of: scene), [])
        XCTAssertEqual(ProjectStore.listFolders(in: projects).map(\.name), ["Scene"])
        XCTAssertEqual(ProjectStore.listFolders(in: projects).first?.projectCount, 1, "nothing inside a film is a project")
        XCTAssertEqual(ProjectBackupManager.allProjectPackages().map(\.lastPathComponent), ["Shot.paintproj"])

        XCTAssertEqual(try ProjectStore.deleteFolder(at: scene), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scene.path))
        XCTAssertEqual(FilmStore.trashedFilms().map(\.origin), [["Scene"]])
    }

    func testADeletedFilmRestoresToItsFolderAndExpires() throws {
        let scene = try folder("Scene")
        let package = FilmStore.packageURL(inFolder: scene)
        let old = F.film([F.clip(F.shot(10))])
        try FilmStore.save(old, to: package, stash: .sessionStart)
        let trashed = try XCTUnwrap(FilmStore.moveToTrash(package))
        XCTAssertTrue(trashed.lastPathComponent.hasSuffix(".paintfilm"), "the trash entry keeps its package type")
        XCTAssertEqual(FilmStore.trashedFilms().map(\.origin), [["Scene"]])
        XCTAssertTrue(ProjectBackupManager.listTrash().isEmpty, "a film is not listed as a deleted project")

        let made = F.film([F.clip(F.shot(3))])
        try FilmStore.save(made, to: package, stash: .sessionStart)
        XCTAssertEqual(try FilmStore.restoreFromTrash(trashed), package)
        XCTAssertEqual(try FilmStore.load(from: package), old)
        XCTAssertEqual(try FilmStore.trashedFilms().map { try FilmStore.load(from: $0.url) }, [made],
                       "the film made meanwhile was moved aside, not overwritten")

        let backups = ProjectBackupManager.backupsRootDirectory
        FilmStore.purgeExpiredTrash(now: Date().addingTimeInterval(6 * 24 * 60 * 60))
        XCTAssertEqual(FilmStore.trashedFilms().count, 1, "not yet expired")
        FilmStore.purgeExpiredTrash(now: Date().addingTimeInterval(8 * 24 * 60 * 60))
        XCTAssertTrue(FilmStore.trashedFilms().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backups.appendingPathComponent(made.id.uuidString).path),
                       "an expired film's history goes with it")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backups.appendingPathComponent(old.id.uuidString).path),
                      "the live film's history stays")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProjectBackupManager.trashDirectory.appendingPathComponent("Scene").path))
    }

    // MARK: The id index

    /// **A folder duplicated in Files resolves to its own shots** (§2.6): both copies carry the same ids,
    /// and the path hint decides; a shot renamed inside the copy is found by id inside the copy.
    func testADuplicatedFolderResolvesToItsOwnShots() throws {
        let id = UUID(), farID = UUID()
        let scene = try folder("Scene"), copy = try folder("Scene copy"), other = try folder("Other")
        let original = try writeShot("Shot", id: id, in: scene)
        let duplicate = try writeShot("Shot", id: id, in: copy)
        let far = try writeShot("Far", id: farID, in: other)
        let sceneFilm = F.film([])
        try FilmStore.save(sceneFilm, to: FilmStore.packageURL(inFolder: scene), stash: .sessionStart)

        var index = LibraryIndex.build(under: projects)
        XCTAssertEqual(index.resolve(id: id, pathHint: "Shot.paintproj", from: scene), .found(original.standardizedFileURL))
        XCTAssertEqual(index.resolve(id: id, pathHint: "Shot.paintproj", from: copy), .found(duplicate.standardizedFileURL))
        XCTAssertEqual(index.resolve(id: id, pathHint: "Scene/Shot.paintproj", from: projects), .found(original.standardizedFileURL),
                       "from above both copies only the hint can tell them apart")
        XCTAssertEqual(index.resolve(id: farID, pathHint: "Far.paintproj", from: scene), .outsideFolder(far.standardizedFileURL))
        XCTAssertEqual(index.resolve(id: UUID(), pathHint: "Shot.paintproj", from: scene), .missing)
        XCTAssertEqual(index.resolve(id: sceneFilm.id, pathHint: "Scene/Film.paintfilm", from: projects),
                       .found(FilmStore.packageURL(inFolder: scene).standardizedFileURL), "an episode finds a scene's film")

        let renamed = copy.appendingPathComponent("Sub/Shot renamed.paintproj")
        try FileManager.default.createDirectory(at: renamed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: duplicate, to: renamed)
        index = LibraryIndex.build(under: projects)
        XCTAssertEqual(index.resolve(id: id, pathHint: "Shot.paintproj", from: copy),
                       .moved(renamed.standardizedFileURL, pathHint: "Sub/Shot renamed.paintproj"),
                       "found by id inside its own folder, never the original's")
    }
}
