import XCTest

/// What the app makes of a project it cannot open, and what every path that could replace it then does:
/// one whose files cannot be read yet and one a newer version of the app saved are left exactly as they
/// are, whichever path meets them; a damaged one is recovered from its backup.
@MainActor
final class ProjectStateLogicTests: XCTestCase {
    private var root: URL!
    private var savedSettings: AppSettings!
    private var suite: String!
    private var refused: [URL] = []
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("project-state-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectBackupManager.rootDirectoryOverride = root
        savedSettings = ProjectBackupManager.settings
        suite = "project-state-\(UUID())"
        ProjectBackupManager.settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    override func tearDownWithError() throws {
        for url in refused { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
        ProjectBackupManager.settings = savedSettings
        UserDefaults().removePersistentDomain(forName: suite)
        ProjectBackupManager.rootDirectoryOverride = nil
        try fm.removeItem(at: root)
    }

    // MARK: - Fixtures

    private func stroke(y: CGFloat) -> VectorStroke {
        VectorStroke(brush: TestBrushes.hardRound, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                     size: 4, opacity: 1, samples: [VectorSample(x: 8, y: y), VectorSample(x: 48, y: y)])
    }

    private func save(_ manager: CanvasManager, to url: URL) {
        let saved = expectation(description: "saved")
        ProjectStore.save(manager, to: url) { landed in
            XCTAssertNotNil(landed)
            saved.fulfill()
        }
        wait(for: [saved], timeout: 30)
    }

    /// A scene with a drawing and an in-between, saved twice: two strokes in the project and in `latest`,
    /// one stroke in the version before. Either is what a wrong recovery would put over it.
    private func scene(_ name: String) throws -> (url: URL, id: UUID) {
        let m = CanvasFixture.manager(layerCount: 1)
        m.projectName = name
        m.layers[0].cels[0].vector = VectorCanvas(size: CanvasFixture.canvasSize, elements: [.stroke(stroke(y: 12))])
        m.layers[0].cels[0].interpolation = InterpolationRecipe(references: [
            InterpolationReference(layerID: m.layers[0].id, celID: UUID()),
            InterpolationReference(layerID: m.layers[0].id, celID: UUID())], t: 0.25)
        let url = ProjectStore.createNewProjectURL(name: name)
        save(m, to: url)
        m.layers[0].cels[0].vector?.addStroke(stroke(y: 40))
        save(m, to: url)
        XCTAssertEqual(ProjectBackupManager.listBackups(forProjectAt: url).filter(\.isValid).count, 2,
                       "PREMISE: \(name) has two versions a recovery could put over it")
        XCTAssertEqual(tile(url), "ready", "PREMISE: \(name) is a normal tile")
        return (url, m.projectID)
    }

    private func manifest(_ package: URL) -> URL { package.appendingPathComponent("manifest.json") }
    private func drawing(_ package: URL) throws -> URL {
        try XCTUnwrap(ProjectRecipeMetadata.reader(in: package).vectorURLs.first)
    }
    private func recipe(_ package: URL) throws -> URL {
        try XCTUnwrap(ProjectRecipeMetadata.reader(in: package).urls.first)
    }

    private func edit(_ file: URL, _ change: (inout [String: Any]) -> Void) throws {
        var fields = try ProjectRecipeMetadata.object(at: file)
        change(&fields)
        try JSONSerialization.data(withJSONObject: fields).write(to: file, options: .atomic)
    }

    private func refuse(_ url: URL, _ mode: Int) throws {
        refused.append(url)
        try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    private func placeholder(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).icloud")
    }

    // MARK: - What is observed

    /// The state the gallery's tile is drawn from.
    private func tile(_ url: URL) -> String {
        let listed = ProjectStore.listProjects(in: url.deletingLastPathComponent())
            .first { $0.url.lastPathComponent == url.lastPathComponent }
        guard let listed else { return "not listed" }
        return "\(listed.state)"
    }

    /// What the Versions sheet says of each kept version, by file name.
    private func versions(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: ProjectBackupManager.listBackups(forProjectAt: url)
            .map { ($0.url.lastPathComponent, "\($0.state)") })
    }

    private var trashed: [String] {
        ProjectBackupManager.allProjectPackages(in: ProjectBackupManager.trashDirectory).map(\.lastPathComponent)
    }

    /// Every entry of a package, empty folders included, as the file it is: another file put in its place,
    /// or the same one rewritten, moved or removed, reads differently. Contents are not opened, so a file
    /// the system refuses is compared too.
    private func entries(_ package: URL) -> [String: String] {
        var result: [String: String] = [:]
        for relative in [""] + (fm.enumerator(atPath: package.path)?.compactMap { $0 as? String } ?? []) {
            var info = stat()
            guard lstat(package.path + "/" + relative, &info) == 0 else { continue }
            let isFile = info.st_mode & S_IFMT == S_IFREG
            result[relative] = "\(info.st_ino)" + (isFile
                ? " \(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)" : "")
        }
        return result
    }

    private func bytes(_ package: URL) -> [String: Data] {
        entries(package).keys.reduce(into: [:]) { $0[$1] = try? Data(contentsOf: package.appendingPathComponent($1)) }
    }

    /// Every way the app reaches a project to put another version in its place: two launches, the gallery
    /// tap's recovery, and each version in its Versions sheet.
    private func tryEveryReplacement(of url: URL, id: UUID, _ what: String) {
        XCTAssertFalse(ProjectBackupManager.restoreNewestValidBackup(forProjectAt: url), "\(what): a tap restores nothing")
        for version in ProjectBackupManager.allProjectPackages(in: ProjectBackupManager.backupsDirectory(projectID: id)) {
            XCTAssertFalse(ProjectBackupManager.restoreBackup(at: version, toProjectAt: url),
                           "\(what): \(version.lastPathComponent) is not put over it")
        }
        for _ in 0..<2 { ProjectBackupManager.runStartupMaintenance() }
    }

    // MARK: - Not available yet

    func testProjectThatCannotBeReadYetIsLeftAloneAndBecomesNormalOnceItCan() throws {
        typealias Hide = (URL) throws -> (() throws -> Void)
        func notDownloaded(_ file: @escaping (URL) throws -> URL) -> Hide {
            { package in
                let file = try file(package), placeholder = self.placeholder(for: file)
                try self.fm.moveItem(at: file, to: placeholder)
                return { try self.fm.moveItem(at: placeholder, to: file) }
            }
        }
        func refusedRead(_ item: @escaping (URL) throws -> URL, _ mode: Int) -> Hide {
            { package in
                let item = try item(package)
                try self.refuse(item, 0o000)
                return { try self.fm.setAttributes([.posixPermissions: mode], ofItemAtPath: item.path) }
            }
        }
        let cases: [(String, Hide)] = [
            ("Manifest away", notDownloaded(manifest)), ("Drawing away", notDownloaded(drawing)),
            ("Recipe away", notDownloaded(recipe)), ("Manifest refused", refusedRead(manifest, 0o644)),
            ("Drawing refused", refusedRead(drawing, 0o644)), ("Package refused", refusedRead({ $0 }, 0o755))]
        for (name, hide) in cases {
            let project = try scene(name)
            let arrive = try hide(project.url)
            let before = entries(project.url)
            XCTAssertEqual(tile(project.url), "notAvailableYet", "\(name): the tile")
            tryEveryReplacement(of: project.url, id: project.id, name)
            XCTAssertEqual(entries(project.url), before, "\(name): untouched")
            XCTAssertEqual(trashed, [], "\(name): nothing went to Trash")
            guard entries(project.url) == before else { continue }
            XCTAssertEqual(tile(project.url), "notAvailableYet", "\(name): still not available")
            try arrive()
            XCTAssertEqual(tile(project.url), "ready", "\(name): normal once its files can be read")
            XCTAssertEqual(ProjectStore.load(from: project.url)?.layers[0].cels[0].vector?.strokes.count, 2, "\(name) opens")
        }
    }

    // MARK: - Saved by a newer version of the app

    private func newer(_ current: Int) -> Int { current + 1 }

    func testNewerProjectIsLeftAloneWhicheverPathReachesIt() throws {
        let recipeVersion = newer(InterpolationRecipe.geometryVersion)
        let geometryVersion = newer(VectorCanvasData.currentGeometryVersion)
        let cases: [(String, (URL) throws -> Void)] = [
            ("Newer manifest", { try self.edit(self.manifest($0)) { $0["geometryVersion"] = geometryVersion } }),
            ("Newer drawing", { try self.edit(self.drawing($0)) { $0["geometryVersion"] = geometryVersion } }),
            ("Newer recipe", { try self.edit(self.recipe($0)) { $0["geometryVersion"] = recipeVersion } }),
            // What a new format really does: it holds what this build has never seen.
            ("Reshaped manifest", { try self.edit(self.manifest($0)) {
                $0["geometryVersion"] = geometryVersion; $0["editorState"] = ["layout": "new"] } }),
            ("Manifest that lists its files another way", { try self.edit(self.manifest($0)) {
                $0["geometryVersion"] = geometryVersion; $0["layers"] = ["packed": "new"] } }),
            ("Manifest that keeps its files elsewhere", { try self.edit(self.manifest($0)) {
                $0["geometryVersion"] = geometryVersion
                $0["brushTableFileName"] = "../shared/brushes.json"
                var layers = $0["layers"] as! [[String: Any]], cels = layers[0]["cels"] as! [[String: Any]]
                cels[0]["vectorFileName"] = "../shared/drawing.json"
                layers[0]["cels"] = cels; $0["layers"] = layers } }),
            ("Reshaped drawing", { try self.edit(self.drawing($0)) {
                $0["geometryVersion"] = geometryVersion; $0["elements"] = ["packed": "new"] } }),
            ("Reshaped recipe", { try self.edit(self.recipe($0)) {
                $0["geometryVersion"] = recipeVersion; $0["spacing"] = ["curve": "new"]; $0["correction"] = nil } })]
        for (name, saveInNewerFormat) in cases {
            let project = try scene(name)
            try saveInNewerFormat(project.url)
            try fm.createDirectory(at: project.url.appendingPathComponent("videos"), withIntermediateDirectories: true)
            let before = entries(project.url)
            XCTAssertEqual(tile(project.url), "needsNewerApp", "\(name): the tile")
            tryEveryReplacement(of: project.url, id: project.id, name)
            XCTAssertEqual(entries(project.url), before, "\(name): untouched")
            XCTAssertEqual(trashed, [], "\(name): nothing went to Trash")
            XCTAssertNil(ProjectStore.load(from: project.url), "\(name) does not open here")
            XCTAssertEqual(ProjectBackupManager.settings.lastAppSignature, ProjectBackupManager.currentAppSignature,
                           "\(name) does not hold the update unfinished")
        }
    }

    /// The artist deletes a newer project and puts it back, once where it was and once beside another of
    /// its name: it comes back byte for byte, and its last saved state in Backups stays the one this
    /// version can open.
    func testNewerProjectComesBackFromRecentlyDeletedAsItWas() throws {
        let project = try scene("Boat")
        try edit(manifest(project.url)) { $0["geometryVersion"] = newer(VectorCanvasData.currentGeometryVersion) }
        let before = bytes(project.url)
        let latest = ProjectBackupManager.latestSnapshotURL(directory: ProjectBackupManager.backupsDirectory(projectID: project.id))
        let latestBefore = bytes(latest)

        let first = try XCTUnwrap(ProjectBackupManager.moveToTrash(project.url, tag: "deleted"))
        let back = try XCTUnwrap(ProjectBackupManager.restoreFromTrash(first))
        XCTAssertEqual(back.url.lastPathComponent, "Boat.paintproj")
        XCTAssertEqual(bytes(back.url), before)

        // Another tag, so the second entry is another file name however soon it follows the first.
        let second = try XCTUnwrap(ProjectBackupManager.moveToTrash(back.url, tag: "again"))
        _ = try scene("Boat")
        let beside = try XCTUnwrap(ProjectBackupManager.restoreFromTrash(second))
        XCTAssertEqual(beside.url.lastPathComponent, "Boat 2.paintproj")
        ProjectBackupManager.runStartupMaintenance()
        XCTAssertEqual(tile(beside.url), "needsNewerApp")
        XCTAssertEqual(bytes(beside.url), before, "its name on disk changed and nothing in it")
        XCTAssertEqual(bytes(latest), latestBefore, "the last state this version can open is still kept")
    }

    /// A version in Backups that a newer app saved, or that has not downloaded, is named for what it is
    /// and is not what a damaged project is recovered from.
    func testVersionThisBuildCannotOpenIsNamedAndPassedOver() throws {
        for (name, state) in [("Later", "needsNewerApp"), ("Away", "notAvailableYet")] {
            let project = try scene(name)
            let latest = ProjectBackupManager.latestSnapshotURL(directory: ProjectBackupManager.backupsDirectory(projectID: project.id))
            if state == "needsNewerApp" {
                try edit(recipe(latest)) { $0["geometryVersion"] = newer(InterpolationRecipe.geometryVersion) }
            } else {
                try fm.moveItem(at: drawing(latest), to: placeholder(for: drawing(latest)))
            }
            XCTAssertEqual(versions(project.url),
                           ["latest.paintproj": state, ProjectBackupManager.rollingSlotName: "ready"])
            XCTAssertFalse(ProjectBackupManager.restoreBackup(at: latest, toProjectAt: project.url))
            try fm.removeItem(at: drawing(project.url))
            XCTAssertTrue(ProjectBackupManager.restoreNewestValidBackup(forProjectAt: project.url))
            XCTAssertEqual(ProjectStore.load(from: project.url)?.layers[0].cels[0].vector?.strokes.count, 1,
                           "\(name): recovered from the version before")
        }
    }

    // MARK: - Damaged

    /// A newer number does not excuse a file that is missing or cut short, and only a higher number is
    /// newer: each of these is damaged and is recovered from its backup at launch, as ever.
    func testDamagedProjectIsRecoveredWhateverItsVersion() throws {
        let geometryVersion = newer(VectorCanvasData.currentGeometryVersion)
        let recipeVersion = newer(InterpolationRecipe.geometryVersion)
        func truncate(_ file: URL) throws {
            let data = try Data(contentsOf: file)
            try data.prefix(data.count / 2).write(to: file, options: .atomic)
        }
        let cases: [(String, (URL) throws -> Void)] = [
            ("Drawing gone", { try self.fm.removeItem(at: self.drawing($0)) }),
            ("Newer manifest, drawing gone", { package in
                let drawing = try self.drawing(package)
                try self.edit(self.manifest(package)) { $0["geometryVersion"] = geometryVersion }
                try self.fm.removeItem(at: drawing)
            }),
            ("Newer manifest, drawing cut short", { package in
                try truncate(self.drawing(package))
                try self.edit(self.manifest(package)) { $0["geometryVersion"] = geometryVersion }
            }),
            ("Newer recipe, drawing gone", { package in
                try self.edit(self.recipe(package)) { $0["geometryVersion"] = recipeVersion }
                try self.fm.removeItem(at: self.drawing(package))
            }),
            ("Newer recipe, drawing unreadable", { package in
                try self.edit(self.recipe(package)) { $0["geometryVersion"] = recipeVersion }
                try self.edit(self.drawing(package)) { $0["elements"] = "none" }
            }),
            ("Newer recipe cut short", { package in
                let recipe = try self.recipe(package)
                try self.edit(recipe) { $0["geometryVersion"] = recipeVersion }
                try truncate(recipe)
            }),
            ("Manifest cut short", { try truncate(self.manifest($0)) }),
            ("Manifest older", { try self.edit(self.manifest($0)) { $0["geometryVersion"] = 0 } }),
            ("Manifest version not a number", { try self.edit(self.manifest($0)) { $0["geometryVersion"] = "2" } })]
        for (name, damage) in cases {
            let project = try scene(name)
            try damage(project.url)
            let damaged = bytes(project.url)
            XCTAssertEqual(tile(project.url), "damaged", "\(name): the tile")
            ProjectBackupManager.runStartupMaintenance()
            XCTAssertEqual(tile(project.url), "ready", "\(name): recovered")
            XCTAssertEqual(ProjectStore.load(from: project.url)?.layers[0].cels[0].vector?.strokes.count, 2, "\(name): from its last save")
            let kept = try XCTUnwrap(ProjectBackupManager.listTrash().first { $0.displayName == name }, "\(name) is kept in Trash")
            XCTAssertEqual(bytes(kept.url), damaged)
        }
    }

    // MARK: - Choosing another folder for the library

    /// Moving the library copies each project and then removes the original. Where a file has not
    /// downloaded, the copy would be of iCloud's placeholder, so the original stays where it is — a
    /// project, one inside a folder, and one of which nothing has arrived — and the artist is told.
    func testLibraryMoveLeavesWhatHasNotDownloadedWhereItIs() throws {
        let there = try scene("There"), away = try scene("Away"), filed = try scene("Filed")
        let folder = try ProjectStore.createFolder(named: "Scene 3", in: ProjectStore.projectsDirectory)
        let inFolder = try XCTUnwrap(ProjectStore.moveProject(at: filed.url, into: folder))
        for package in [away.url, inFolder] {
            let file = try drawing(package)
            try fm.moveItem(at: file, to: placeholder(for: file))
        }
        let whole = placeholder(for: ProjectBackupManager.projectsDirectory.appendingPathComponent("Whole.paintproj"))
        try Data("placeholder".utf8).write(to: whole)
        let before = [away.url, folder].map(entries)
        let destination = root.appendingPathComponent("Chosen")

        let report = ProjectLibraryMigration.migrate(from: root, to: destination)

        XCTAssertEqual([away.url, folder].map(entries), before, "what has not downloaded is where it was")
        XCTAssertTrue(fm.fileExists(atPath: whole.path))
        XCTAssertEqual(Set(report.failed), ["Projects/Away.paintproj", "Projects/Scene 3", "Projects/.Whole.paintproj.icloud"])
        XCTAssertFalse(fm.fileExists(atPath: there.url.path), "what has downloaded moved")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: destination.appendingPathComponent("Projects").path), ["There.paintproj"])
    }

    func testRestoringADamagedProjectBesideItsNamesakeKeepsTheIntactLatest() throws {
        let project = try scene("Harbour")
        let latest = ProjectBackupManager.latestSnapshotURL(directory: ProjectBackupManager.backupsDirectory(projectID: project.id))
        let good = bytes(latest)
        XCTAssertEqual(good, bytes(project.url))
        try fm.removeItem(at: drawing(project.url))
        let damaged = bytes(project.url)
        let deleted = try XCTUnwrap(ProjectBackupManager.moveToTrash(project.url, tag: "deleted"))
        let other = try scene("Harbour")
        let otherBytes = bytes(other.url)
        let back = try XCTUnwrap(ProjectBackupManager.restoreFromTrash(deleted))
        XCTAssertEqual(back.url.lastPathComponent, "Harbour 2.paintproj")
        XCTAssertEqual(bytes(back.url), damaged, "Filing a damaged project leaves its contents alone")
        XCTAssertEqual(bytes(latest), good, "A collision must not replace an intact backup with a damaged project")
        XCTAssertTrue(ProjectBackupManager.restoreNewestValidBackup(forProjectAt: back.url))
        XCTAssertEqual(bytes(latest), good, "The restore point itself must remain byte for byte intact")
        var expected = good
        var fields = try ProjectRecipeMetadata.object(at: manifest(latest))
        fields["name"] = "Harbour 2"
        expected["manifest.json"] = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        XCTAssertEqual(bytes(back.url), expected, "Only the landed title changes")
        let reopened = try XCTUnwrap(ProjectStore.load(from: back.url))
        XCTAssertEqual(reopened.projectName, "Harbour 2")
        XCTAssertEqual(reopened.layers[0].cels[0].vector?.strokes.count, 2)
        save(reopened, to: back.url)
        ProjectBackupManager.runStartupMaintenance()
        XCTAssertEqual(Set(ProjectStore.listProjects(in: ProjectStore.projectsDirectory).map(\.name)), ["Harbour", "Harbour 2"])
        let after = try XCTUnwrap(ProjectStore.load(from: back.url))
        XCTAssertEqual(after.projectName, "Harbour 2")
        XCTAssertEqual(after.layers[0].cels[0].vector?.strokes.count, 2)
        XCTAssertEqual(ProjectStore.load(from: latest)?.layers[0].cels[0].vector?.strokes.count, 2)
        XCTAssertEqual(bytes(other.url), otherBytes, "The namesake is untouched")
    }

    func testVideoStillDownloadingBlocksBothOpenPathsAndBackupReplacement() async throws {
        let asset = root.appendingPathComponent("clip.mp4")
        try Data("A stored video asset".utf8).write(to: asset)
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.projectName = "Footage"
        manager.layers[0].cels[0].vector = VectorCanvas(size: CanvasFixture.canvasSize, elements: [
            .stroke(stroke(y: 12)), .video(VectorVideoElement(
                assetURL: asset, assetFileName: asset.lastPathComponent, naturalSize: CGSize(width: 16, height: 16),
                sourceStart: .zero, sourceEnd: SourceTime(value: 1, timescale: 1), speed: 1,
                transform: LayerTransform(position: CGPoint(x: 24, y: 24), scale: 1, rotation: 0), mappedFrameRate: 24))])
        let url = ProjectStore.createNewProjectURL(name: manager.projectName)
        let written = await withCheckedContinuation { continuation in
            ProjectStore.save(manager, to: url) { continuation.resume(returning: $0 != nil) }
        }
        XCTAssertTrue(written)
        let latest = ProjectBackupManager.latestSnapshotURL(directory: ProjectBackupManager.backupsDirectory(projectID: manager.projectID))
        let original = bytes(url)
        XCTAssertEqual(bytes(latest), original)
        let clip = url.appendingPathComponent("videos/clip.mp4")
        try fm.moveItem(at: clip, to: placeholder(for: clip))
        let pending = bytes(url)
        XCTAssertEqual(tile(url), "notAvailableYet")
        XCTAssertNil(ProjectStore.load(from: url), "Opening now would discard the waiting clip")
        let background = await ProjectStore.loadInBackground(from: url)
        XCTAssertNil(background, "Gallery must wait too")
        ProjectBackupManager.runStartupMaintenance()
        XCTAssertEqual(bytes(url), pending)
        // The second copy below exercises refusal in the other direction too.
        XCTAssertFalse(ProjectBackupManager.restoreBackup(at: latest, toProjectAt: url))
        XCTAssertEqual(bytes(url), pending, "The pending original must stay in place")
        if bytes(url) == pending {
            try fm.moveItem(at: placeholder(for: clip), to: clip)
        }
        XCTAssertEqual(tile(url), "ready")
        XCTAssertEqual(ProjectStore.load(from: url)?.layers[0].cels[0].vector?.videos.count, 1)
        let backupClip = latest.appendingPathComponent("videos/clip.mp4")
        try fm.moveItem(at: backupClip, to: placeholder(for: backupClip))
        XCTAssertEqual(versions(url)[latest.lastPathComponent], "notAvailableYet")
        XCTAssertFalse(ProjectBackupManager.restoreBackup(at: latest, toProjectAt: url))
        XCTAssertEqual(bytes(url), original)
    }
}
